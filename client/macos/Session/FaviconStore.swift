import AppKit

/// Decoded favicon cache shared by live tabs, the address field, and command-bar
/// candidates. Chromium owns the on-disk favicon database; this store keeps
/// decoded images and the page-to-icon associations used by the native UI.
final class FaviconStore {
	private static let missLifetime: TimeInterval = 30
	private static let imageCostLimit = 8 * 1024 * 1024

	private struct PendingRequest {
		let pageKey: String
		var completions: [(allowOriginFallback: Bool, handler: (NSImage?) -> Void)]
	}

	private let api: UnsafePointer<ri_api_v2>
	private let profile: ri_handle
	private var session: ri_handle = 0
	private let images = NSCache<NSString, NSImage>()
	private let pages = NSCache<NSString, NSString>()
	private let originIcons = NSCache<NSString, NSString>()
	private let fingerprints = NSCache<NSString, NSNumber>()
	private let misses = NSCache<NSString, NSDate>()
	private var pageKeysByOrigin: [String: Set<String>] = [:]
	private var nextRequest: UInt64 = 1
	private var pending: [UInt64: PendingRequest] = [:]

	init(api: UnsafePointer<ri_api_v2>, profile: ri_handle) {
		self.api = api
		self.profile = profile
		images.totalCostLimit = Self.imageCostLimit
		images.countLimit = 512
		fingerprints.countLimit = 512
		pages.countLimit = 2048
		originIcons.countLimit = 1024
		misses.countLimit = 1024
	}

	deinit { close() }

	var isSupported: Bool { session != 0 }

	func open() {
		guard session == 0,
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
		pending.removeAll()
		images.removeAllObjects()
		fingerprints.removeAllObjects()
		pages.removeAllObjects()
		originIcons.removeAllObjects()
		misses.removeAllObjects()
		pageKeysByOrigin.removeAll()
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
			}
			return nil
		}
		let iconKey = iconURL.flatMap(Self.canonicalURL) ?? pageKey
		let fingerprint = NSNumber(value: Self.fingerprint(data))
		if let iconKey,
		   let cached = images.object(forKey: iconKey as NSString),
		   fingerprints.object(forKey: iconKey as NSString)?.uint64Value == fingerprint.uint64Value {
			if let pageKey {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				misses.removeObject(forKey: pageKey as NSString)
				if let origin = Self.originKey(for: pageKey) {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
			return cached
		}
		guard let image = Self.decode(data) else { return nil }
		if let iconKey {
			images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
			fingerprints.setObject(fingerprint, forKey: iconKey as NSString)
			if let pageKey {
				pages.setObject(iconKey as NSString, forKey: pageKey as NSString)
				trackPageKey(pageKey)
				if let origin = Self.originKey(for: pageKey) {
					originIcons.setObject(iconKey as NSString, forKey: origin as NSString)
				}
			}
		}
		if let pageKey { misses.removeObject(forKey: pageKey as NSString) }
		return image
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
		if let origin = Self.originKey(for: targetKey) {
			originIcons.setObject(iconKey, forKey: origin as NSString)
		}
	}

	func clear(pageURL: String?) {
		guard let pageKey = pageURL.flatMap({ Self.canonicalURL($0) }) else { return }
		pages.removeObject(forKey: pageKey as NSString)
		untrackPageKey(pageKey)
		misses.removeObject(forKey: pageKey as NSString)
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
}

private let receiveFaviconResult: ri_favicon_callback = { context, result in
	guard let context, let result else { return }
	Unmanaged<FaviconStore>.fromOpaque(context).takeUnretainedValue().receive(result.pointee)
}
