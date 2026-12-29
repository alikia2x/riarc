import AppKit
import SQLite3

/// Decoded favicon cache shared by live tabs, the sidebar, the address field,
/// and command-bar candidates. Persists decoded icon bytes in a bounded local
/// SQLite cache per profile and can pre-hydrate synchronously from both that
/// cache and Chromium's `Favicons` database before the first sidebar paint.
final class FaviconStore {
	private static let missLifetime: TimeInterval = 30
	private static let imageCostLimit = 8 * 1024 * 1024
	private static let diskCacheFilename = "favicons.sqlite"
	private static let maxPersistedIcons = 1024

	private struct PendingRequest {
		let pageKey: String
		var completions: [(allowOriginFallback: Bool, handler: (NSImage?) -> Void)]
	}

	private let api: UnsafePointer<ri_api_v2>
	private var profile: ri_handle
	private var session: ri_handle = 0
	private let diskCache: FaviconDiskCache?
	private let chromiumFaviconsDBURL: URL?
	private let images = NSCache<NSString, NSImage>()
	private let pages = NSCache<NSString, NSString>()
	private let originIcons = NSCache<NSString, NSString>()
	private let fingerprints = NSCache<NSString, NSNumber>()
	private let misses = NSCache<NSString, NSDate>()
	private var pageKeysByOrigin: [String: Set<String>] = [:]
	private var nextRequest: UInt64 = 1
	private var pending: [UInt64: PendingRequest] = [:]

	init(
		api: UnsafePointer<ri_api_v2>,
		profile: ri_handle,
		diskCacheDirectory: URL? = nil,
		chromiumProfileDirectory: URL? = nil
	) {
		self.api = api
		self.profile = profile
		self.diskCache = diskCacheDirectory.map {
			FaviconDiskCache(
				databaseURL: $0.appendingPathComponent(Self.diskCacheFilename, isDirectory: false),
				maxIcons: Self.maxPersistedIcons
			)
		}
		self.chromiumFaviconsDBURL = chromiumProfileDirectory?.appendingPathComponent("Favicons", isDirectory: false)
		images.totalCostLimit = Self.imageCostLimit
		images.countLimit = 512
		fingerprints.countLimit = 512
		pages.countLimit = 2048
		originIcons.countLimit = 1024
		misses.countLimit = 1024
	}

	deinit { close() }

	var isSupported: Bool { session != 0 }

	func attachProfile(_ profileHandle: ri_handle) {
		guard profileHandle != 0 else { return }
		if profile != profileHandle {
			if session != 0 {
				if SDKBridge.apiStructHasField(api, \.favicon_close) {
					_ = api.pointee.favicon_close?(session)
				}
				session = 0
			}
			profile = profileHandle
		}
	}

	func open() {
		guard session == 0,
		      profile != 0,
		      SDKBridge.apiStructHasField(api, \.favicon_open),
		      let open = api.pointee.favicon_open else { return }
		var handle: ri_handle = 0
		let status = open(profile, receiveFaviconResult,
		                  Unmanaged.passUnretained(self).toOpaque(), &handle)
		guard status == RI_OK else {
			NSLog("RiArc: favicon_open failed (%d)", status.rawValue)
			return
		}
		session = handle
	}

	func close() {
		if session != 0 {
			if SDKBridge.apiStructHasField(api, \.favicon_close) {
				_ = api.pointee.favicon_close?(session)
			}
			session = 0
		}
		diskCache?.close()
		pending.removeAll()
		images.removeAllObjects()
		fingerprints.removeAllObjects()
		pages.removeAllObjects()
		originIcons.removeAllObjects()
		misses.removeAllObjects()
		pageKeysByOrigin.removeAll()
	}

	/// Waits for all queued background disk cache writes to complete.
	func flushDiskCache() {
		diskCache?.flush()
	}

	/// Synchronously loads cached favicons for the given page URLs into memory
	/// from RiArc's local disk cache first, then from Chromium's persisted
	/// `Favicons` database for any remaining misses. Intended for cold startup
	/// before the first sidebar paint.
	@discardableResult
	func preloadSynchronously(forPageURLs rawURLs: [String]) -> Int {
		var pageKeys: [String] = []
		var seenPages: Set<String> = []
		var originKeys: [String] = []
		var seenOrigins: Set<String> = []

		for raw in rawURLs {
			guard !raw.isEmpty, raw != "about:blank",
			      let pageKey = Self.canonicalURL(raw),
			      seenPages.insert(pageKey).inserted else { continue }
			pageKeys.append(pageKey)
			if let origin = Self.originKey(for: pageKey),
			   seenOrigins.insert(origin).inserted {
				originKeys.append(origin)
			}
		}
		guard !pageKeys.isEmpty else { return 0 }

		if let loaded = diskCache?.loadSynchronously(pageKeys: pageKeys, originKeys: originKeys) {
			var decodedIcons: Set<String> = []
			for (iconKey, record) in loaded.iconsByKey {
				if images.object(forKey: iconKey as NSString) != nil {
					decodedIcons.insert(iconKey)
					continue
				}
				guard let image = Self.decode(record.data) else { continue }
				images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
				fingerprints.setObject(NSNumber(value: record.fingerprint), forKey: iconKey as NSString)
				decodedIcons.insert(iconKey)
			}
			for (pageKey, iconKey) in loaded.pageToIcon where decodedIcons.contains(iconKey) {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				misses.removeObject(forKey: pageKey as NSString)
				if let origin = Self.originKey(for: pageKey),
				   originIcons.object(forKey: origin as NSString) == nil {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
			for (originKey, iconKey) in loaded.originToIcon where decodedIcons.contains(iconKey) {
				originIcons.setObject(iconKey as NSString, forKey: originKey as NSString)
			}
		}

		let missingPages = pageKeys.filter { image(forPageKey: $0) == nil }
		let missingOrigins = originKeys.filter { originIcons.object(forKey: $0 as NSString) == nil }

		if !missingPages.isEmpty,
		   let chromiumDBURL = chromiumFaviconsDBURL,
		   FileManager.default.fileExists(atPath: chromiumDBURL.path) {
			let imported = Self.readChromiumFavicons(
				from: chromiumDBURL,
				pageKeys: missingPages,
				originKeys: missingOrigins
			)
			for entry in imported.pageEntries {
				_ = ingest(entry.data, pageURL: entry.pageKey, iconURL: entry.iconURL)
			}
			for entry in imported.originEntries {
				guard originIcons.object(forKey: entry.originKey as NSString) == nil else { continue }
				let iconKey = entry.iconURL.flatMap(Self.canonicalURL) ?? (entry.originKey + "/")
				let fingerprintValue = Self.fingerprint(entry.data)
				let cachedImage: NSImage?
				if let existing = images.object(forKey: iconKey as NSString),
				   fingerprints.object(forKey: iconKey as NSString)?.uint64Value == fingerprintValue {
					cachedImage = existing
				} else if let decoded = Self.decode(entry.data) {
					images.setObject(decoded, forKey: iconKey as NSString, cost: Self.cost(decoded))
					fingerprints.setObject(NSNumber(value: fingerprintValue), forKey: iconKey as NSString)
					cachedImage = decoded
				} else {
					cachedImage = nil
				}
				guard cachedImage != nil else { continue }
				originIcons.setObject(iconKey as NSString, forKey: entry.originKey as NSString)
				diskCache?.store(
					iconKey: iconKey,
					fingerprint: fingerprintValue,
					pngData: entry.data,
					pageKey: nil,
					originKey: entry.originKey
				)
			}
		}

		var hydratedCount = 0
		for pageKey in pageKeys {
			if image(forPageKey: pageKey) != nil || originFallbackImage(forPageKey: pageKey) != nil {
				hydratedCount += 1
			}
		}
		return hydratedCount
	}

	/// Clears all in-memory decoded images, page/origin associations, and in-flight
	/// lookups while keeping the underlying Chromium favicon session open.
	func clearAllCachedAssociations() {
		let cancelled = Array(pending.values)
		pending.removeAll()
		images.removeAllObjects()
		fingerprints.removeAllObjects()
		pages.removeAllObjects()
		originIcons.removeAllObjects()
		misses.removeAllObjects()
		pageKeysByOrigin.removeAll()
		diskCache?.clearAll()
		for request in cancelled {
			request.completions.forEach { $0.handler(nil) }
		}
	}

	/// Clears all cached page and origin icon associations for a single origin.
	func clearOrigin(_ origin: String) {
		guard let normalizedOrigin = Self.originKey(for: origin) else { return }
		originIcons.removeObject(forKey: normalizedOrigin as NSString)
		if let trackedKeys = pageKeysByOrigin.removeValue(forKey: normalizedOrigin) {
			for pageKey in trackedKeys {
				pages.removeObject(forKey: pageKey as NSString)
				misses.removeObject(forKey: pageKey as NSString)
			}
		}
		if let rootURL = Self.originRootURL(for: normalizedOrigin) {
			pages.removeObject(forKey: rootURL as NSString)
			misses.removeObject(forKey: rootURL as NSString)
		}
		diskCache?.deleteOrigin(normalizedOrigin)
		let matchingRequestIDs = pending.compactMap { entry -> UInt64? in
			Self.originKey(for: entry.value.pageKey) == normalizedOrigin ? entry.key : nil
		}
		for requestID in matchingRequestIDs {
			if let cancelled = pending.removeValue(forKey: requestID) {
				cancelled.completions.forEach { $0.handler(nil) }
			}
		}
	}

	/// Returns a decoded image from the profile cache without starting a query.
	func image(forPageURL pageURL: String) -> NSImage? {
		image(forPageURL: pageURL, allowOriginFallback: false)
	}

	func image(forPageURL pageURL: String, allowOriginFallback: Bool) -> NSImage? {
		guard let pageKey = Self.canonicalURL(pageURL) else { return nil }
		if let exact = image(forPageKey: pageKey) {
			return exact
		}
		guard allowOriginFallback else { return nil }
		return originFallbackImage(forPageKey: pageKey)
	}

	/// Stores bytes delivered by `RI_FAVICON_CHANGED`. An empty payload clears
	/// the page association while leaving other pages that share the icon alone.
	@discardableResult
	func ingest(_ data: Data, pageURL: String?, iconURL: String?) -> NSImage? {
		let pageKey = pageURL.flatMap { Self.canonicalURL($0) }
		guard !data.isEmpty else {
			if let pageKey {
				pages.removeObject(forKey: pageKey as NSString)
				untrackPageKey(pageKey)
				diskCache?.deletePage(pageKey)
			}
			return nil
		}
		let iconKey = iconURL.flatMap(Self.canonicalURL) ?? pageKey
		let fingerprintValue = Self.fingerprint(data)
		let fingerprint = NSNumber(value: fingerprintValue)
		let origin = pageKey.flatMap(Self.originKey(for:))
		if let iconKey,
		   let cached = images.object(forKey: iconKey as NSString),
		   fingerprints.object(forKey: iconKey as NSString)?.uint64Value == fingerprintValue {
			if let pageKey {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				misses.removeObject(forKey: pageKey as NSString)
				if let origin {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
			diskCache?.store(
				iconKey: iconKey,
				fingerprint: fingerprintValue,
				pngData: data,
				pageKey: pageKey,
				originKey: origin
			)
			return cached
		}
		guard let image = Self.decode(data) else { return nil }
		if let iconKey {
			images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
			fingerprints.setObject(fingerprint, forKey: iconKey as NSString)
			if let pageKey {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				if let origin {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
			diskCache?.store(
				iconKey: iconKey,
				fingerprint: fingerprintValue,
				pngData: data,
				pageKey: pageKey,
				originKey: origin
			)
		}
		if let pageKey { misses.removeObject(forKey: pageKey as NSString) }
		return image
	}

	/// Stores a pre-decoded `NSImage` (produced off-main by `FaviconDecodeWorker`)
	/// without repeating PNG decoding on the main thread, while keeping synchronous
	/// `ingest(_:pageURL:iconURL:)` intact for cold-boot and test callers.
	@discardableResult
	func ingestDecoded(
		_ image: NSImage,
		pngData: Data,
		pageURL: String?,
		iconURL: String?
	) -> NSImage {
		let pageKey = pageURL.flatMap { Self.canonicalURL($0) }
		let iconKey = iconURL.flatMap(Self.canonicalURL) ?? pageKey
		let fingerprintValue = Self.fingerprint(pngData)
		let origin = pageKey.flatMap(Self.originKey(for:))
		if let iconKey {
			images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
			fingerprints.setObject(NSNumber(value: fingerprintValue), forKey: iconKey as NSString)
			if let pageKey {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				if let origin {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
			diskCache?.store(
				iconKey: iconKey,
				fingerprint: fingerprintValue,
				pngData: pngData,
				pageKey: pageKey,
				originKey: origin
			)
		}
		if let pageKey { misses.removeObject(forKey: pageKey as NSString) }
		return image
	}

	/// Stores a pre-decoded origin-level fallback icon produced off-main.
	func ingestDecodedOriginFallback(
		_ image: NSImage,
		pngData: Data,
		originKey: String,
		iconURL: String?
	) {
		guard originIcons.object(forKey: originKey as NSString) == nil else { return }
		let iconKey = iconURL.flatMap(Self.canonicalURL) ?? (originKey + "/")
		let fingerprintValue = Self.fingerprint(pngData)
		images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
		fingerprints.setObject(NSNumber(value: fingerprintValue), forKey: iconKey as NSString)
		originIcons.setObject(iconKey as NSString, forKey: originKey as NSString)
		diskCache?.store(
			iconKey: iconKey,
			fingerprint: fingerprintValue,
			pngData: pngData,
			pageKey: nil,
			originKey: originKey
		)
	}

	/// Associates an alias URL (such as a Pinned/Favorite tab's anchor URL on the
	/// same origin) with the already-cached icon of `sourcePageURL`.
	func associate(pageURL: String, withIconFrom sourcePageURL: String) {
		guard let targetKey = Self.canonicalURL(pageURL),
		      let sourceKey = Self.canonicalURL(sourcePageURL),
		      let iconKey = pages.object(forKey: sourceKey as NSString) else { return }
		pages.setObject(iconKey, forKey: targetKey as NSString)
		trackPageKey(targetKey)
		misses.removeObject(forKey: targetKey as NSString)
		let origin = Self.originKey(for: targetKey)
		if let origin {
			originIcons.setObject(iconKey, forKey: origin as NSString)
		}
		diskCache?.associate(pageKey: targetKey, originKey: origin, iconKey: iconKey as String)
	}

	func clear(pageURL: String?) {
		guard let pageKey = pageURL.flatMap({ Self.canonicalURL($0) }) else { return }
		pages.removeObject(forKey: pageKey as NSString)
		untrackPageKey(pageKey)
		misses.removeObject(forKey: pageKey as NSString)
		diskCache?.deletePage(pageKey)
	}

	private func trackPageKey(_ pageKey: String) {
		guard let origin = Self.originKey(for: pageKey) else { return }
		pageKeysByOrigin[origin, default: []].insert(pageKey)
	}

	private func untrackPageKey(_ pageKey: String) {
		guard let origin = Self.originKey(for: pageKey) else { return }
		pageKeysByOrigin[origin]?.remove(pageKey)
		if pageKeysByOrigin[origin]?.isEmpty == true {
			pageKeysByOrigin.removeValue(forKey: origin)
		}
	}

	/// Resolves the cached icon for a page, querying Chromium's on-disk database
	/// on a miss. Concurrent callers for the same page share one request.
	func requestImage(
		forPageURL pageURL: String,
		allowOriginFallback: Bool = false,
		completion: @escaping (NSImage?) -> Void
	) {
		guard let pageKey = Self.canonicalURL(pageURL) else {
			completion(nil)
			return
		}
		if let image = image(forPageKey: pageKey) {
			completion(image)
			return
		}
		if let miss = misses.object(forKey: pageKey as NSString) {
			if Date().timeIntervalSince(miss as Date) < Self.missLifetime {
				if allowOriginFallback {
					resolveOriginFallback(forPageKey: pageKey, completion: completion)
				} else {
					completion(nil)
				}
				return
			}
			misses.removeObject(forKey: pageKey as NSString)
		}
		if let request = pending.first(where: { $0.value.pageKey == pageKey }) {
			pending[request.key]?.completions.append((allowOriginFallback, completion))
			return
		}
		guard session != 0,
		      SDKBridge.apiStructHasField(api, \.favicon_query),
		      let query = api.pointee.favicon_query else {
			if allowOriginFallback {
				completion(originFallbackImage(forPageKey: pageKey))
			} else {
				completion(nil)
			}
			return
		}
		let request = nextRequest
		nextRequest += 1
		pending[request] = PendingRequest(pageKey: pageKey, completions: [(allowOriginFallback, completion)])
		let status = pageKey.withCString { query(session, request, $0) }
		if status != RI_OK {
			let failed = pending.removeValue(forKey: request)
			failed?.completions.forEach { entry in
				if entry.allowOriginFallback {
					entry.handler(originFallbackImage(forPageKey: pageKey))
				} else {
					entry.handler(nil)
				}
			}
		}
	}

	private func image(forPageKey pageKey: String) -> NSImage? {
		guard let iconKey = pages.object(forKey: pageKey as NSString) else { return nil }
		return images.object(forKey: iconKey)
	}

	private func originFallbackImage(forPageKey pageKey: String) -> NSImage? {
		guard let origin = Self.originKey(for: pageKey),
		      let iconKey = originIcons.object(forKey: origin as NSString) else {
			return nil
		}
		return images.object(forKey: iconKey)
	}

	private func resolveOriginFallback(forPageKey pageKey: String, completion: @escaping (NSImage?) -> Void) {
		if let cached = originFallbackImage(forPageKey: pageKey) {
			completion(cached)
			return
		}
		guard let originRoot = Self.originRootURL(for: pageKey), originRoot != pageKey else {
			completion(nil)
			return
		}
		requestImage(forPageURL: originRoot, allowOriginFallback: false, completion: completion)
	}

	fileprivate func receive(_ result: ri_favicon_result) {
		guard result.struct_size >= MemoryLayout<ri_favicon_result>.size,
		      result.session == session,
		      let request = pending.removeValue(forKey: result.request_id) else { return }
		var image: NSImage?
		if result.found != 0, let png = result.png, result.png_size > 0 {
			let iconURL = result.icon_url.map { String(cString: $0) }
			image = ingest(Data(bytes: png, count: result.png_size),
			               pageURL: request.pageKey, iconURL: iconURL)
		}
		if let image {
			request.completions.forEach { $0.handler(image) }
			return
		}
		misses.setObject(NSDate(), forKey: request.pageKey as NSString)
		for entry in request.completions {
			if entry.allowOriginFallback {
				resolveOriginFallback(forPageKey: request.pageKey, completion: entry.handler)
			} else {
				entry.handler(nil)
			}
		}
	}

	static func originKey(for value: String) -> String? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      let host = components.host?.lowercased(),
		      !host.isEmpty else {
			return nil
		}
		if let port = components.port,
		   !((scheme == "http" && port == 80) || (scheme == "https" && port == 443)) {
			return "\(scheme)://\(host):\(port)"
		}
		return "\(scheme)://\(host)"
	}

	static func originRootURL(for value: String) -> String? {
		originKey(for: value).map { $0 + "/" }
	}

	static func canonicalURL(_ value: String) -> String? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		guard var components = URLComponents(string: trimmed), components.scheme != nil else {
			return trimmed
		}
		components.fragment = nil
		components.scheme = components.scheme?.lowercased()
		components.host = components.host?.lowercased()
		if components.host != nil && components.path.isEmpty {
			components.path = "/"
		}
		if (components.scheme == "http" && components.port == 80)
			|| (components.scheme == "https" && components.port == 443) {
			components.port = nil
		}
		return components.url?.absoluteString ?? trimmed
	}

	static let logicalIconSize: CGFloat = 16

	static func decode(_ data: Data) -> NSImage? {
		guard let representation = NSBitmapImageRep(data: data) else { return nil }
		let pixelsWide = representation.pixelsWide
		let pixelsHigh = representation.pixelsHigh
		guard pixelsWide > 0, pixelsHigh > 0 else { return nil }
		let maxPixelDimension = CGFloat(max(pixelsWide, pixelsHigh))
		let backingScale: CGFloat = maxPixelDimension > logicalIconSize
			? maxPixelDimension / logicalIconSize
			: 1.0
		let pointSize = NSSize(
			width: CGFloat(pixelsWide) / backingScale,
			height: CGFloat(pixelsHigh) / backingScale
		)
		representation.size = pointSize
		let image = NSImage(size: pointSize)
		image.addRepresentation(representation)
		return image
	}

	private static func fingerprint(_ data: Data) -> UInt64 {
		var hash: UInt64 = 14_695_981_039_346_656_037
		for byte in data {
			hash ^= UInt64(byte)
			hash = hash &* 1_099_511_628_211
		}
		return hash
	}

	private static func cost(_ image: NSImage) -> Int {
		let pixels = image.representations.reduce(0) {
			$0 + max(0, $1.pixelsWide) * max(0, $1.pixelsHigh)
		}
		return max(1, pixels * 4)
	}

	// MARK: - Chromium Favicons SQLite Read-Only Preload

	private struct ChromiumPageIconEntry {
		let pageKey: String
		let iconURL: String?
		let data: Data
	}

	private struct ChromiumOriginIconEntry {
		let originKey: String
		let iconURL: String?
		let data: Data
	}

	private struct ChromiumPreloadResult {
		var pageEntries: [ChromiumPageIconEntry] = []
		var originEntries: [ChromiumOriginIconEntry] = []
	}

	private static func readChromiumFavicons(
		from databaseURL: URL,
		pageKeys: [String],
		originKeys: [String]
	) -> ChromiumPreloadResult {
		var result = ChromiumPreloadResult()
		var db: OpaquePointer?
		let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
		guard sqlite3_open_v2(databaseURL.path, &db, flags, nil) == SQLITE_OK, let db else {
			if let db { sqlite3_close_v2(db) }
			return result
		}
		defer { sqlite3_close_v2(db) }
		sqlite3_busy_timeout(db, 100)

		guard sqliteHasTables(db, names: ["icon_mapping", "favicon_bitmaps"]) else {
			return result
		}
		let hasFaviconsTable = sqliteHasTables(db, names: ["favicons"])

		var pageIconIDs: [String: (iconID: Int64, iconURL: String?)] = [:]
		var originIconIDs: [String: (iconID: Int64, iconURL: String?)] = [:]
		var neededIconIDs: Set<Int64> = []

		var lookupURLs: [String] = []
		var seenLookup: Set<String> = []
		for pageKey in pageKeys where seenLookup.insert(pageKey).inserted {
			lookupURLs.append(pageKey)
		}
		for originKey in originKeys {
			let root = originKey + "/"
			if seenLookup.insert(root).inserted {
				lookupURLs.append(root)
			}
		}

		let pageKeySet = Set(pageKeys)
		let originKeySet = Set(originKeys)
		let chunkSize = 400
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

		for start in stride(from: 0, to: lookupURLs.count, by: chunkSize) {
			let chunk = Array(lookupURLs[start..<min(start + chunkSize, lookupURLs.count)])
			let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
			let sql = hasFaviconsTable
				? "SELECT m.page_url, m.icon_id, f.url FROM icon_mapping m LEFT JOIN favicons f ON f.id = m.icon_id WHERE m.page_url IN (\(placeholders));"
				: "SELECT page_url, icon_id, NULL FROM icon_mapping WHERE page_url IN (\(placeholders));"
			var stmt: OpaquePointer?
			guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
			defer { sqlite3_finalize(stmt) }
			for (idx, url) in chunk.enumerated() {
				sqlite3_bind_text(stmt, Int32(idx + 1), url, -1, transient)
			}
			while sqlite3_step(stmt) == SQLITE_ROW {
				guard let pageURLPtr = sqlite3_column_text(stmt, 0) else { continue }
				let rawPageURL = String(cString: pageURLPtr)
				let canonical = Self.canonicalURL(rawPageURL) ?? rawPageURL
				let iconID = sqlite3_column_int64(stmt, 1)
				let iconURL = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
				if pageKeySet.contains(canonical) && pageIconIDs[canonical] == nil {
					pageIconIDs[canonical] = (iconID, iconURL)
					neededIconIDs.insert(iconID)
				}
				if let origin = Self.originKey(for: canonical),
				   originKeySet.contains(origin),
				   originIconIDs[origin] == nil {
					originIconIDs[origin] = (iconID, iconURL)
					neededIconIDs.insert(iconID)
				}
			}
		}

		let remainingOrigins = originKeys.filter { originIconIDs[$0] == nil }
		if !remainingOrigins.isEmpty {
			let sql = hasFaviconsTable
				? "SELECT m.icon_id, f.url FROM icon_mapping m LEFT JOIN favicons f ON f.id = m.icon_id WHERE m.page_url >= ? AND m.page_url < ? LIMIT 1;"
				: "SELECT icon_id, NULL FROM icon_mapping WHERE page_url >= ? AND page_url < ? LIMIT 1;"
			var stmt: OpaquePointer?
			if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
				defer { sqlite3_finalize(stmt) }
				for origin in remainingOrigins {
					sqlite3_reset(stmt)
					sqlite3_clear_bindings(stmt)
					let lower = origin + "/"
					let upper = origin + "0"
					sqlite3_bind_text(stmt, 1, lower, -1, transient)
					sqlite3_bind_text(stmt, 2, upper, -1, transient)
					if sqlite3_step(stmt) == SQLITE_ROW {
						let iconID = sqlite3_column_int64(stmt, 0)
						let iconURL = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
						originIconIDs[origin] = (iconID, iconURL)
						neededIconIDs.insert(iconID)
					}
				}
			}
		}

		guard !neededIconIDs.isEmpty else { return result }

		var bestBitmapByIconID: [Int64: (width: Int32, data: Data)] = [:]
		let iconIDList = Array(neededIconIDs)
		for start in stride(from: 0, to: iconIDList.count, by: chunkSize) {
			let chunk = Array(iconIDList[start..<min(start + chunkSize, iconIDList.count)])
			let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
			let sql = "SELECT icon_id, width, image_data FROM favicon_bitmaps WHERE icon_id IN (\(placeholders)) AND image_data IS NOT NULL AND LENGTH(image_data) > 0;"
			var stmt: OpaquePointer?
			guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
			defer { sqlite3_finalize(stmt) }
			for (idx, iconID) in chunk.enumerated() {
				sqlite3_bind_int64(stmt, Int32(idx + 1), iconID)
			}
			while sqlite3_step(stmt) == SQLITE_ROW {
				let iconID = sqlite3_column_int64(stmt, 0)
				let width = sqlite3_column_int(stmt, 1)
				guard width <= 256,
				      let blobPtr = sqlite3_column_blob(stmt, 2) else { continue }
				let byteCount = Int(sqlite3_column_bytes(stmt, 2))
				guard byteCount > 0 else { continue }
				let data = Data(bytes: blobPtr, count: byteCount)
				if let existing = bestBitmapByIconID[iconID] {
					let existingScore = abs(existing.width - 32)
					let newScore = abs(width - 32)
					if newScore < existingScore || (newScore == existingScore && width > existing.width) {
						bestBitmapByIconID[iconID] = (width, data)
					}
				} else {
					bestBitmapByIconID[iconID] = (width, data)
				}
			}
		}

		for (pageKey, match) in pageIconIDs {
			guard let bitmap = bestBitmapByIconID[match.iconID] else { continue }
			result.pageEntries.append(
				ChromiumPageIconEntry(pageKey: pageKey, iconURL: match.iconURL, data: bitmap.data)
			)
		}
		for (originKey, match) in originIconIDs {
			guard let bitmap = bestBitmapByIconID[match.iconID] else { continue }
			result.originEntries.append(
				ChromiumOriginIconEntry(originKey: originKey, iconURL: match.iconURL, data: bitmap.data)
			)
		}
		return result
	}

	private static func sqliteHasTables(_ db: OpaquePointer, names: [String]) -> Bool {
		guard !names.isEmpty else { return true }
		let placeholders = Array(repeating: "?", count: names.count).joined(separator: ",")
		let sql = "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN (\(placeholders));"
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
		defer { sqlite3_finalize(stmt) }
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		for (idx, name) in names.enumerated() {
			sqlite3_bind_text(stmt, Int32(idx + 1), name, -1, transient)
		}
		guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
		return Int(sqlite3_column_int64(stmt, 0)) == names.count
	}
}

/// Profile-scoped SQLite WAL disk cache for decoded favicon bytes and
/// page/origin associations. All writes execute asynchronously on a private
/// serial queue so normal browsing never blocks the main thread; startup
/// pre-hydration reads synchronously before the first sidebar paint.
private final class FaviconDiskCache {
	struct IconRecord {
		let fingerprint: UInt64
		let data: Data
	}

	struct PreloadBatch {
		var iconsByKey: [String: IconRecord] = [:]
		var pageToIcon: [String: String] = [:]
		var originToIcon: [String: String] = [:]
	}

	private let databaseURL: URL
	private let maxIcons: Int
	private let queue = DispatchQueue(label: "com.riarc.favicon-disk-cache", qos: .utility)
	private var db: OpaquePointer?
	private var isClosed = false
	private var writesSincePrune = 0

	init(databaseURL: URL, maxIcons: Int) {
		self.databaseURL = databaseURL
		self.maxIcons = maxIcons
	}

	deinit {
		close()
	}

	func loadSynchronously(pageKeys: [String], originKeys: [String]) -> PreloadBatch {
		queue.sync {
			guard !isClosed,
			      FileManager.default.fileExists(atPath: databaseURL.path),
			      let db = openDatabaseIfNeeded(createIfMissing: false) else {
				return PreloadBatch()
			}
			var batch = PreloadBatch()
			var neededIconKeys: Set<String> = []
			let chunkSize = 400
			let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

			for start in stride(from: 0, to: pageKeys.count, by: chunkSize) {
				let chunk = Array(pageKeys[start..<min(start + chunkSize, pageKeys.count)])
				let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
				let sql = "SELECT page_key, icon_key FROM page_icons WHERE page_key IN (\(placeholders));"
				var stmt: OpaquePointer?
				guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
				defer { sqlite3_finalize(stmt) }
				for (idx, key) in chunk.enumerated() {
					sqlite3_bind_text(stmt, Int32(idx + 1), key, -1, transient)
				}
				while sqlite3_step(stmt) == SQLITE_ROW {
					guard let pagePtr = sqlite3_column_text(stmt, 0),
					      let iconPtr = sqlite3_column_text(stmt, 1) else { continue }
					let pageKey = String(cString: pagePtr)
					let iconKey = String(cString: iconPtr)
					batch.pageToIcon[pageKey] = iconKey
					neededIconKeys.insert(iconKey)
				}
			}

			for start in stride(from: 0, to: originKeys.count, by: chunkSize) {
				let chunk = Array(originKeys[start..<min(start + chunkSize, originKeys.count)])
				let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
				let sql = "SELECT origin_key, icon_key FROM origin_icons WHERE origin_key IN (\(placeholders));"
				var stmt: OpaquePointer?
				guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
				defer { sqlite3_finalize(stmt) }
				for (idx, key) in chunk.enumerated() {
					sqlite3_bind_text(stmt, Int32(idx + 1), key, -1, transient)
				}
				while sqlite3_step(stmt) == SQLITE_ROW {
					guard let originPtr = sqlite3_column_text(stmt, 0),
					      let iconPtr = sqlite3_column_text(stmt, 1) else { continue }
					let originKey = String(cString: originPtr)
					let iconKey = String(cString: iconPtr)
					batch.originToIcon[originKey] = iconKey
					neededIconKeys.insert(iconKey)
				}
			}

			let iconKeyList = Array(neededIconKeys)
			for start in stride(from: 0, to: iconKeyList.count, by: chunkSize) {
				let chunk = Array(iconKeyList[start..<min(start + chunkSize, iconKeyList.count)])
				let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
				let sql = "SELECT icon_key, fingerprint, png_data FROM icons WHERE icon_key IN (\(placeholders));"
				var stmt: OpaquePointer?
				guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
				defer { sqlite3_finalize(stmt) }
				for (idx, key) in chunk.enumerated() {
					sqlite3_bind_text(stmt, Int32(idx + 1), key, -1, transient)
				}
				while sqlite3_step(stmt) == SQLITE_ROW {
					guard let keyPtr = sqlite3_column_text(stmt, 0),
					      let blobPtr = sqlite3_column_blob(stmt, 2) else { continue }
					let byteCount = Int(sqlite3_column_bytes(stmt, 2))
					guard byteCount > 0 else { continue }
					let iconKey = String(cString: keyPtr)
					let fingerprint = UInt64(bitPattern: sqlite3_column_int64(stmt, 1))
					let data = Data(bytes: blobPtr, count: byteCount)
					batch.iconsByKey[iconKey] = IconRecord(fingerprint: fingerprint, data: data)
				}
			}
			return batch
		}
	}

	func store(
		iconKey: String,
		fingerprint: UInt64,
		pngData: Data,
		pageKey: String?,
		originKey: String?
	) {
		queue.async { [weak self] in
			guard let self, !self.isClosed,
			      let db = self.openDatabaseIfNeeded(createIfMissing: true) else { return }
			let now = Date().timeIntervalSince1970
			let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

			sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)

			var iconStmt: OpaquePointer?
			if sqlite3_prepare_v2(
				db,
				"INSERT OR REPLACE INTO icons (icon_key, fingerprint, png_data, updated_at) VALUES (?, ?, ?, ?);",
				-1, &iconStmt, nil
			) == SQLITE_OK, let iconStmt {
				sqlite3_bind_text(iconStmt, 1, iconKey, -1, transient)
				sqlite3_bind_int64(iconStmt, 2, Int64(bitPattern: fingerprint))
				_ = pngData.withUnsafeBytes { rawBuf in
					sqlite3_bind_blob(iconStmt, 3, rawBuf.baseAddress, Int32(rawBuf.count), transient)
				}
				sqlite3_bind_double(iconStmt, 4, now)
				sqlite3_step(iconStmt)
				sqlite3_finalize(iconStmt)
			}

			if let pageKey {
				var pageStmt: OpaquePointer?
				if sqlite3_prepare_v2(
					db,
					"INSERT OR REPLACE INTO page_icons (page_key, origin_key, icon_key, updated_at) VALUES (?, ?, ?, ?);",
					-1, &pageStmt, nil
				) == SQLITE_OK, let pageStmt {
					sqlite3_bind_text(pageStmt, 1, pageKey, -1, transient)
					if let originKey {
						sqlite3_bind_text(pageStmt, 2, originKey, -1, transient)
					} else {
						sqlite3_bind_null(pageStmt, 2)
					}
					sqlite3_bind_text(pageStmt, 3, iconKey, -1, transient)
					sqlite3_bind_double(pageStmt, 4, now)
					sqlite3_step(pageStmt)
					sqlite3_finalize(pageStmt)
				}
			}

			if let originKey {
				var originStmt: OpaquePointer?
				if sqlite3_prepare_v2(
					db,
					"INSERT OR REPLACE INTO origin_icons (origin_key, icon_key, updated_at) VALUES (?, ?, ?);",
					-1, &originStmt, nil
				) == SQLITE_OK, let originStmt {
					sqlite3_bind_text(originStmt, 1, originKey, -1, transient)
					sqlite3_bind_text(originStmt, 2, iconKey, -1, transient)
					sqlite3_bind_double(originStmt, 3, now)
					sqlite3_step(originStmt)
					sqlite3_finalize(originStmt)
				}
			}

			self.writesSincePrune += 1
			if self.writesSincePrune >= 64 {
				self.writesSincePrune = 0
				self.pruneIfNeeded(db)
			}

			sqlite3_exec(db, "COMMIT;", nil, nil, nil)
		}
	}

	func associate(pageKey: String, originKey: String?, iconKey: String) {
		queue.async { [weak self] in
			guard let self, !self.isClosed,
			      let db = self.openDatabaseIfNeeded(createIfMissing: true) else { return }
			let now = Date().timeIntervalSince1970
			let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

			sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)

			var pageStmt: OpaquePointer?
			if sqlite3_prepare_v2(
				db,
				"INSERT OR REPLACE INTO page_icons (page_key, origin_key, icon_key, updated_at) VALUES (?, ?, ?, ?);",
				-1, &pageStmt, nil
			) == SQLITE_OK, let pageStmt {
				sqlite3_bind_text(pageStmt, 1, pageKey, -1, transient)
				if let originKey {
					sqlite3_bind_text(pageStmt, 2, originKey, -1, transient)
				} else {
					sqlite3_bind_null(pageStmt, 2)
				}
				sqlite3_bind_text(pageStmt, 3, iconKey, -1, transient)
				sqlite3_bind_double(pageStmt, 4, now)
				sqlite3_step(pageStmt)
				sqlite3_finalize(pageStmt)
			}

			if let originKey {
				var originStmt: OpaquePointer?
				if sqlite3_prepare_v2(
					db,
					"INSERT OR REPLACE INTO origin_icons (origin_key, icon_key, updated_at) VALUES (?, ?, ?);",
					-1, &originStmt, nil
				) == SQLITE_OK, let originStmt {
					sqlite3_bind_text(originStmt, 1, originKey, -1, transient)
					sqlite3_bind_text(originStmt, 2, iconKey, -1, transient)
					sqlite3_bind_double(originStmt, 3, now)
					sqlite3_step(originStmt)
					sqlite3_finalize(originStmt)
				}
			}

			sqlite3_exec(db, "COMMIT;", nil, nil, nil)
		}
	}

	func deletePage(_ pageKey: String) {
		queue.async { [weak self] in
			guard let self, !self.isClosed,
			      FileManager.default.fileExists(atPath: self.databaseURL.path),
			      let db = self.openDatabaseIfNeeded(createIfMissing: false) else { return }
			let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
			var stmt: OpaquePointer?
			if sqlite3_prepare_v2(db, "DELETE FROM page_icons WHERE page_key = ?;", -1, &stmt, nil) == SQLITE_OK,
			   let stmt {
				sqlite3_bind_text(stmt, 1, pageKey, -1, transient)
				sqlite3_step(stmt)
				sqlite3_finalize(stmt)
			}
		}
	}

	func deleteOrigin(_ originKey: String) {
		queue.async { [weak self] in
			guard let self, !self.isClosed,
			      FileManager.default.fileExists(atPath: self.databaseURL.path),
			      let db = self.openDatabaseIfNeeded(createIfMissing: false) else { return }
			let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
			sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)

			var stmt: OpaquePointer?
			if sqlite3_prepare_v2(db, "DELETE FROM page_icons WHERE origin_key = ?;", -1, &stmt, nil) == SQLITE_OK,
			   let stmt {
				sqlite3_bind_text(stmt, 1, originKey, -1, transient)
				sqlite3_step(stmt)
				sqlite3_finalize(stmt)
			}

			var originStmt: OpaquePointer?
			if sqlite3_prepare_v2(db, "DELETE FROM origin_icons WHERE origin_key = ?;", -1, &originStmt, nil) == SQLITE_OK,
			   let originStmt {
				sqlite3_bind_text(originStmt, 1, originKey, -1, transient)
				sqlite3_step(originStmt)
				sqlite3_finalize(originStmt)
			}

			sqlite3_exec(
				db,
				"""
				DELETE FROM icons
				WHERE icon_key NOT IN (SELECT icon_key FROM page_icons)
				  AND icon_key NOT IN (SELECT icon_key FROM origin_icons);
				""",
				nil, nil, nil
			)

			sqlite3_exec(db, "COMMIT;", nil, nil, nil)
		}
	}

	func clearAll() {
		queue.async { [weak self] in
			guard let self, !self.isClosed,
			      FileManager.default.fileExists(atPath: self.databaseURL.path),
			      let db = self.openDatabaseIfNeeded(createIfMissing: false) else { return }
			sqlite3_exec(db, "BEGIN IMMEDIATE; DELETE FROM page_icons; DELETE FROM origin_icons; DELETE FROM icons; COMMIT;", nil, nil, nil)
		}
	}

	func flush() {
		queue.sync {}
	}

	func close() {
		queue.sync {
			isClosed = true
			if let db {
				sqlite3_close_v2(db)
				self.db = nil
			}
		}
	}

	private func openDatabaseIfNeeded(createIfMissing: Bool) -> OpaquePointer? {
		if let db { return db }
		if !createIfMissing && !FileManager.default.fileExists(atPath: databaseURL.path) {
			return nil
		}
		if createIfMissing {
			let parent = databaseURL.deletingLastPathComponent()
			try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
		}
		var handle: OpaquePointer?
		let flags = (createIfMissing ? (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) : SQLITE_OPEN_READWRITE)
			| SQLITE_OPEN_NOMUTEX
		guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
			if let handle { sqlite3_close_v2(handle) }
			return nil
		}
		sqlite3_busy_timeout(opened, 500)
		sqlite3_exec(opened, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;", nil, nil, nil)
		let schema = """
		CREATE TABLE IF NOT EXISTS icons (
			icon_key TEXT PRIMARY KEY,
			fingerprint INTEGER NOT NULL,
			png_data BLOB NOT NULL,
			updated_at REAL NOT NULL
		);
		CREATE TABLE IF NOT EXISTS page_icons (
			page_key TEXT PRIMARY KEY,
			origin_key TEXT,
			icon_key TEXT NOT NULL,
			updated_at REAL NOT NULL
		);
		CREATE INDEX IF NOT EXISTS idx_page_icons_origin ON page_icons(origin_key);
		CREATE TABLE IF NOT EXISTS origin_icons (
			origin_key TEXT PRIMARY KEY,
			icon_key TEXT NOT NULL,
			updated_at REAL NOT NULL
		);
		"""
		guard sqlite3_exec(opened, schema, nil, nil, nil) == SQLITE_OK else {
			sqlite3_close_v2(opened)
			return nil
		}
		self.db = opened
		return opened
	}

	private func pruneIfNeeded(_ db: OpaquePointer) {
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM icons;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
			return
		}
		let count: Int = sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
		sqlite3_finalize(stmt)
		guard count > maxIcons else { return }
		let excess = count - maxIcons
		let sql = """
		DELETE FROM icons WHERE icon_key IN (
			SELECT icon_key FROM icons ORDER BY updated_at ASC LIMIT \(excess)
		);
		DELETE FROM page_icons WHERE icon_key NOT IN (SELECT icon_key FROM icons);
		DELETE FROM origin_icons WHERE icon_key NOT IN (SELECT icon_key FROM icons);
		"""
		sqlite3_exec(db, sql, nil, nil, nil)
	}
}

private let receiveFaviconResult: ri_favicon_callback = { context, result in
	guard let context, let result else { return }
	Unmanaged<FaviconStore>.fromOpaque(context).takeUnretainedValue().receive(result.pointee)
}
