import AppKit

/// Decoded favicon cache shared by live tabs, the address field, and command-bar
/// candidates. Chromium owns the on-disk favicon database; this store keeps
/// decoded images and the page-to-icon associations used by the native UI.
final class FaviconStore {
	private static let missLifetime: TimeInterval = 30
	private static let imageCostLimit = 8 * 1024 * 1024

	private struct PendingRequest {
		let pageKey: String
		var completions: [(NSImage?) -> Void]
	}

	private let api: UnsafePointer<ri_api_v2>
	private let profile: ri_handle
	private var session: ri_handle = 0
	private let images = NSCache<NSString, NSImage>()
	private let pages = NSCache<NSString, NSString>()
	private let fingerprints = NSCache<NSString, NSNumber>()
	private let misses = NSCache<NSString, NSDate>()
	private var nextRequest: UInt64 = 1
	private var pending: [UInt64: PendingRequest] = [:]

	init(api: UnsafePointer<ri_api_v2>, profile: ri_handle) {
		self.api = api
		self.profile = profile
		images.totalCostLimit = Self.imageCostLimit
		images.countLimit = 512
		fingerprints.countLimit = 512
		pages.countLimit = 2048
		misses.countLimit = 1024
	}

	deinit { close() }

	var isSupported: Bool { session != 0 }

	func open() {
		guard session == 0, let open = api.pointee.favicon_open else { return }
		var handle: ri_handle = 0
		let status = open(profile, receiveFaviconResult,
		                  Unmanaged.passUnretained(self).toOpaque(), &handle)
		guard status == RI_OK else {
			NSLog("Riarc: favicon_open failed (%d)", status.rawValue)
			return
		}
		session = handle
	}

	func close() {
		if session != 0 {
			_ = api.pointee.favicon_close?(session)
			session = 0
		}
		pending.removeAll()
		images.removeAllObjects()
		fingerprints.removeAllObjects()
		pages.removeAllObjects()
		misses.removeAllObjects()
	}

	/// Returns a decoded image from the profile cache without starting a query.
	func image(forPageURL pageURL: String) -> NSImage? {
		guard let pageKey = Self.canonicalURL(pageURL) else { return nil }
		return image(forPageKey: pageKey)
	}

	/// Stores bytes delivered by `RI_FAVICON_CHANGED`. An empty payload clears
	/// the page association while leaving other pages that share the icon alone.
	@discardableResult
	func ingest(_ data: Data, pageURL: String?, iconURL: String?) -> NSImage? {
		let pageKey = pageURL.flatMap { Self.canonicalURL($0) }
		guard !data.isEmpty else {
			if let pageKey { pages.removeObject(forKey: pageKey as NSString) }
			return nil
		}
		let iconKey = iconURL.flatMap(Self.canonicalURL) ?? pageKey
		let fingerprint = NSNumber(value: Self.fingerprint(data))
		if let iconKey,
		   let cached = images.object(forKey: iconKey as NSString),
		   fingerprints.object(forKey: iconKey as NSString)?.uint64Value == fingerprint.uint64Value {
			if let pageKey { pages.setObject(iconKey as NSString, forKey: pageKey as NSString) }
			return cached
		}
		guard let image = Self.decode(data) else { return nil }
		if let iconKey {
			images.setObject(image, forKey: iconKey as NSString, cost: Self.cost(image))
			fingerprints.setObject(fingerprint, forKey: iconKey as NSString)
			if let pageKey { pages.setObject(iconKey as NSString, forKey: pageKey as NSString) }
		}
		if let pageKey { misses.removeObject(forKey: pageKey as NSString) }
		return image
	}

	func clear(pageURL: String?) {
		guard let pageKey = pageURL.flatMap({ Self.canonicalURL($0) }) else { return }
		pages.removeObject(forKey: pageKey as NSString)
		misses.removeObject(forKey: pageKey as NSString)
	}

	/// Resolves the cached icon for a page, querying Chromium's on-disk database
	/// on a miss. Concurrent callers for the same page share one request.
	func requestImage(forPageURL pageURL: String, completion: @escaping (NSImage?) -> Void) {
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
				completion(nil)
				return
			}
			misses.removeObject(forKey: pageKey as NSString)
		}
		if let request = pending.first(where: { $0.value.pageKey == pageKey }) {
			pending[request.key]?.completions.append(completion)
			return
		}
		guard session != 0, let query = api.pointee.favicon_query else {
			completion(nil)
			return
		}
		let request = nextRequest
		nextRequest += 1
		pending[request] = PendingRequest(pageKey: pageKey, completions: [completion])
		let status = pageKey.withCString { query(session, request, $0) }
		if status != RI_OK {
			let failed = pending.removeValue(forKey: request)
			failed?.completions.forEach { $0(nil) }
		}
	}

	private func image(forPageKey pageKey: String) -> NSImage? {
		guard let iconKey = pages.object(forKey: pageKey as NSString) else { return nil }
		return images.object(forKey: iconKey)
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
		if image == nil {
			misses.setObject(NSDate(), forKey: request.pageKey as NSString)
		}
		request.completions.forEach { $0(image) }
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

	private static func decode(_ data: Data) -> NSImage? {
		guard let representation = NSBitmapImageRep(data: data) else { return nil }
		let size = NSSize(width: representation.pixelsWide, height: representation.pixelsHigh)
		guard size.width > 0, size.height > 0 else { return nil }
		representation.size = size
		let image = NSImage(size: size)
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
