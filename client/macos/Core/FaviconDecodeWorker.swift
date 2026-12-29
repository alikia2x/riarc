import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers

private let faviconWorkerSQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Off-main decoded favicon payload ready for instant main-thread `NSImage` wrapping.
struct DecodedFaviconPayload: @unchecked Sendable {
	let cgImage: CGImage
	let normalizedPNGData: Data
	let pixelsWide: Int
	let pixelsHigh: Int
	let pointSize: CGSize
	let fingerprint: UInt64

	func makeNSImage() -> NSImage {
		let image = NSImage(cgImage: cgImage, size: pointSize)
		image.isTemplate = false
		return image
	}
}

struct ChromiumFaviconLookupEntry: Equatable, Sendable {
	let pageKey: String?
	let originKey: String?
	let iconURL: String?
	let pngData: Data
}

struct ChromiumFaviconLookupBatch: Equatable, Sendable {
	var pageEntries: [ChromiumFaviconLookupEntry] = []
	var originEntries: [ChromiumFaviconLookupEntry] = []
}

/// Off-main actor for post-boot Chromium `Favicons` DB reads and async
/// `RI_FAVICON_CHANGED` `CGImageSource` decoding/re-encoding (`Impl BLOCKER-9`).
///
/// Opens its own dedicated read-only SQLite connection (`SQLITE_OPEN_READONLY` +
/// `PRAGMA query_only = ON`) and never shares `@MainActor`'s `SQLITE_OPEN_NOMUTEX`
/// database handle.
actor FaviconDecodeWorker {
	static let logicalIconSize: CGFloat = FaviconStore.logicalIconSize

	private(set) var openedReadOnlyConnectionCount: Int = 0
	private(set) var decodeCount: Int = 0

	// MARK: - Off-Main CGImageSource Decode & PNG Normalization

	func decodeFavicon(_ data: Data, reencodePNG: Bool = true) -> DecodedFaviconPayload? {
		guard !data.isEmpty,
		      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
		      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
		      cgImage.width > 0, cgImage.height > 0 else { return nil }

		let maxDim = CGFloat(max(cgImage.width, cgImage.height))
		let scale: CGFloat = maxDim > Self.logicalIconSize ? maxDim / Self.logicalIconSize : 1.0
		let pointSize = CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
		let outputPNG = (reencodePNG ? Self.encodePNG(cgImage) : nil) ?? data

		decodeCount += 1
		return DecodedFaviconPayload(
			cgImage: cgImage,
			normalizedPNGData: outputPNG,
			pixelsWide: cgImage.width,
			pixelsHigh: cgImage.height,
			pointSize: pointSize,
			fingerprint: Self.fingerprint(outputPNG)
		)
	}

	// MARK: - Dedicated Read-Only SQLite Connection (Post-Boot Chromium Favicons)

	func verifyReadOnlyConnection(at databaseURL: URL) -> Bool {
		guard let db = openDedicatedReadOnlyConnection(at: databaseURL) else { return false }
		defer { sqlite3_close_v2(db) }
		return sqlite3_db_readonly(db, "main") == 1
	}

	func readChromiumFaviconsPostBoot(
		from databaseURL: URL,
		pageKeys: [String],
		originKeys: [String],
		useSnapshot: Bool = true
	) -> ChromiumFaviconLookupBatch {
		guard (!pageKeys.isEmpty || !originKeys.isEmpty),
		      FileManager.default.fileExists(atPath: databaseURL.path) else {
			return ChromiumFaviconLookupBatch()
		}
		if useSnapshot {
			guard let reader = try? SQLiteSnapshotReader(sourceURL: databaseURL) else {
				return ChromiumFaviconLookupBatch()
			}
			defer { reader.closeAndCleanup() }
			return queryWithDedicatedReadOnlyConnection(at: reader.snapshotDatabaseURL, pageKeys: pageKeys, originKeys: originKeys)
		}
		return queryWithDedicatedReadOnlyConnection(at: databaseURL, pageKeys: pageKeys, originKeys: originKeys)
	}

	private func openDedicatedReadOnlyConnection(at url: URL) -> OpaquePointer? {
		var db: OpaquePointer?
		guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let opened = db else {
			if let db { sqlite3_close_v2(db) }
			return nil
		}
		sqlite3_busy_timeout(opened, 200)
		_ = sqlite3_exec(opened, "PRAGMA query_only = ON;", nil, nil, nil)
		openedReadOnlyConnectionCount += 1
		return opened
	}

	private func queryWithDedicatedReadOnlyConnection(
		at url: URL,
		pageKeys: [String],
		originKeys: [String]
	) -> ChromiumFaviconLookupBatch {
		guard let db = openDedicatedReadOnlyConnection(at: url) else { return ChromiumFaviconLookupBatch() }
		defer { sqlite3_close_v2(db) }
		guard Self.sqliteHasTables(db, names: ["icon_mapping", "favicon_bitmaps"]) else { return ChromiumFaviconLookupBatch() }
		let hasFavicons = Self.sqliteHasTables(db, names: ["favicons"])

		var pageIconIDs: [String: (iconID: Int64, iconURL: String?)] = [:]
		var originIconIDs: [String: (iconID: Int64, iconURL: String?)] = [:]
		var neededIconIDs: Set<Int64> = []

		var seenLookup: Set<String> = []
		let lookupURLs = (pageKeys + originKeys.map { $0 + "/" }).filter { seenLookup.insert($0).inserted }
		let pageKeySet = Set(pageKeys)
		let originKeySet = Set(originKeys)
		let chunkSize = 400

		for start in stride(from: 0, to: lookupURLs.count, by: chunkSize) {
			let chunk = Array(lookupURLs[start..<min(start + chunkSize, lookupURLs.count)])
			let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
			let sql = hasFavicons
				? "SELECT m.page_url, m.icon_id, f.url FROM icon_mapping m LEFT JOIN favicons f ON f.id = m.icon_id WHERE m.page_url IN (\(placeholders));"
				: "SELECT page_url, icon_id, NULL FROM icon_mapping WHERE page_url IN (\(placeholders));"
			var stmt: OpaquePointer?
			guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
			defer { sqlite3_finalize(stmt) }
			for (idx, item) in chunk.enumerated() { sqlite3_bind_text(stmt, Int32(idx + 1), item, -1, faviconWorkerSQLiteTransient) }
			while sqlite3_step(stmt) == SQLITE_ROW {
				guard let ptr = sqlite3_column_text(stmt, 0) else { continue }
				let canonical = FaviconStore.canonicalURL(String(cString: ptr)) ?? String(cString: ptr)
				let iconID = sqlite3_column_int64(stmt, 1)
				let iconURL = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
				if pageKeySet.contains(canonical), pageIconIDs[canonical] == nil {
					pageIconIDs[canonical] = (iconID, iconURL)
					neededIconIDs.insert(iconID)
				}
				if let origin = FaviconStore.originKey(for: canonical), originKeySet.contains(origin), originIconIDs[origin] == nil {
					originIconIDs[origin] = (iconID, iconURL)
					neededIconIDs.insert(iconID)
				}
			}
		}

		let remainingOrigins = originKeys.filter { originIconIDs[$0] == nil }
		if !remainingOrigins.isEmpty {
			let sql = hasFavicons
				? "SELECT m.icon_id, f.url FROM icon_mapping m LEFT JOIN favicons f ON f.id = m.icon_id WHERE m.page_url >= ? AND m.page_url < ? LIMIT 1;"
				: "SELECT icon_id, NULL FROM icon_mapping WHERE page_url >= ? AND page_url < ? LIMIT 1;"
			var stmt: OpaquePointer?
			if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
				defer { sqlite3_finalize(stmt) }
				for origin in remainingOrigins {
					sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
					sqlite3_bind_text(stmt, 1, origin + "/", -1, faviconWorkerSQLiteTransient)
					sqlite3_bind_text(stmt, 2, origin + "0", -1, faviconWorkerSQLiteTransient)
					if sqlite3_step(stmt) == SQLITE_ROW {
						let iconID = sqlite3_column_int64(stmt, 0)
						originIconIDs[origin] = (iconID, sqlite3_column_text(stmt, 1).map { String(cString: $0) })
						neededIconIDs.insert(iconID)
					}
				}
			}
		}

		guard !neededIconIDs.isEmpty else { return ChromiumFaviconLookupBatch() }
		var bestBitmap: [Int64: (width: Int32, data: Data)] = [:]
		let iconIDs = Array(neededIconIDs)
		for start in stride(from: 0, to: iconIDs.count, by: chunkSize) {
			let chunk = Array(iconIDs[start..<min(start + chunkSize, iconIDs.count)])
			let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
			let sql = "SELECT icon_id, width, image_data FROM favicon_bitmaps WHERE icon_id IN (\(placeholders)) AND image_data IS NOT NULL AND LENGTH(image_data) > 0;"
			var stmt: OpaquePointer?
			guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
			defer { sqlite3_finalize(stmt) }
			for (idx, id) in chunk.enumerated() { sqlite3_bind_int64(stmt, Int32(idx + 1), id) }
			while sqlite3_step(stmt) == SQLITE_ROW {
				let id = sqlite3_column_int64(stmt, 0)
				let width = sqlite3_column_int(stmt, 1)
				let byteCount = Int(sqlite3_column_bytes(stmt, 2))
				guard width <= 256, byteCount > 0, let blob = sqlite3_column_blob(stmt, 2) else { continue }
				let data = Data(bytes: blob, count: byteCount)
				if let cur = bestBitmap[id] {
					if abs(width - 32) < abs(cur.width - 32) || (abs(width - 32) == abs(cur.width - 32) && width > cur.width) {
						bestBitmap[id] = (width, data)
					}
				} else {
					bestBitmap[id] = (width, data)
				}
			}
		}

		var batch = ChromiumFaviconLookupBatch()
		for (key, match) in pageIconIDs {
			if let bmp = bestBitmap[match.iconID] {
				batch.pageEntries.append(ChromiumFaviconLookupEntry(pageKey: key, originKey: nil, iconURL: match.iconURL, pngData: bmp.data))
			}
		}
		for (origin, match) in originIconIDs {
			if let bmp = bestBitmap[match.iconID] {
				batch.originEntries.append(ChromiumFaviconLookupEntry(pageKey: nil, originKey: origin, iconURL: match.iconURL, pngData: bmp.data))
			}
		}
		return batch
	}

	private static func encodePNG(_ cgImage: CGImage) -> Data? {
		let data = NSMutableData()
		guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
		CGImageDestinationAddImage(dest, cgImage, nil)
		return CGImageDestinationFinalize(dest) ? (data as Data) : nil
	}

	private static func fingerprint(_ data: Data) -> UInt64 {
		data.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
	}

	private static func sqliteHasTables(_ db: OpaquePointer, names: [String]) -> Bool {
		guard !names.isEmpty else { return true }
		let placeholders = Array(repeating: "?", count: names.count).joined(separator: ",")
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN (\(placeholders));", -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
		defer { sqlite3_finalize(stmt) }
		for (idx, name) in names.enumerated() { sqlite3_bind_text(stmt, Int32(idx + 1), name, -1, faviconWorkerSQLiteTransient) }
		return sqlite3_step(stmt) == SQLITE_ROW && Int(sqlite3_column_int64(stmt, 0)) == names.count
	}
}
