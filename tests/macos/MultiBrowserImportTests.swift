import CommonCrypto
import Compression
import CryptoKit
import Foundation
import SQLite3

// MARK: - Mock Keychain Provider (Zero Real macOS Keychain Prompts)

private final class MockKeychainProvider: KeychainSecretProvider {
	var secretsByService: [String: String] = [:]
	var deniedServices: Set<String> = []
	private(set) var callCountsByService: [String: Int] = [:]
	var onLookup: ((String, String) -> Void)?

	func fetchSecret(service: String, account: String) -> KeychainSecretResult {
		callCountsByService[service, default: 0] += 1
		onLookup?(service, account)
		if deniedServices.contains(service) {
			return .denied("Simulated denial for \(service)")
		}
		if let secret = secretsByService[service] {
			return .secret(SecureKeyBuffer(Array(secret.utf8)))
		}
		return .notFound
	}
}

// MARK: - Mock SDK for All 7 Import C ABI v2 Batch Functions + Background Profile Lifecycle

private enum ImportEngineMockSDK {
	static var nextHandle: ri_handle = 500
	static var openedProfiles: [ri_handle: String] = [:]
	static var closedProfiles: [ri_handle] = []
	static var createdTabs: [String] = []
	static var mutedTabs: [(ri_handle, Int32)] = []
	static var historyBatches: [[(url: String, title: String, timeUS: Int64)]] = []
	static var faviconBatches: [[(pageURL: String, bytesSize: Int)]] = []
	static var extensionBatches: [[(id: String, pinned: Int32, index: Int32)]] = []
	static var passwordBatches: [[(origin: String, user: String, pass: String, note: String)]] = []
	static var cookieBatches: [[(url: String, name: String, value: String, domain: String, partition: String)]] = []
	static var searchEngineBatches: [[(name: String, keyword: String, url: String, isDefault: Int32)]] = []
	static var autofillBatches: [[(fullName: String, email: String, cardDigits: String)]] = []
	static var eventCallback: ri_event_callback?
	static var eventContext: UnsafeMutableRawPointer?
	static var autoReadyDelayMS: Int?

	static func reset() {
		nextHandle = 500
		openedProfiles.removeAll()
		closedProfiles.removeAll()
		createdTabs.removeAll()
		mutedTabs.removeAll()
		historyBatches.removeAll()
		faviconBatches.removeAll()
		extensionBatches.removeAll()
		passwordBatches.removeAll()
		cookieBatches.removeAll()
		searchEngineBatches.removeAll()
		autofillBatches.removeAll()
		eventCallback = nil
		eventContext = nil
		autoReadyDelayMS = nil
	}

	static func emitProfileReady(profile: ri_handle, code: Int32 = Int32(RI_OK.rawValue)) {
		guard let cb = eventCallback else { return }
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = code
		cb(eventContext, &event)
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.capabilities = (UInt64(1) << 36) | (UInt64(1) << 37)
			return RI_OK
		}
		api.set_event_callback = { cb, ctx in
			ImportEngineMockSDK.eventCallback = cb
			ImportEngineMockSDK.eventContext = ctx
			return RI_OK
		}
		api.profile_open = { keyPtr, outHandle in
			guard let keyPtr, let outHandle else { return RI_INVALID_ARGUMENT }
			let key = String(cString: keyPtr)
			let handle = ImportEngineMockSDK.nextHandle
			ImportEngineMockSDK.nextHandle += 1
			ImportEngineMockSDK.openedProfiles[handle] = key
			outHandle.pointee = handle
			if let delay = ImportEngineMockSDK.autoReadyDelayMS {
				DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
					ImportEngineMockSDK.emitProfileReady(profile: handle)
				}
			}
			return RI_OK
		}
		api.profile_close = { handle in
			ImportEngineMockSDK.closedProfiles.append(handle)
			return RI_OK
		}
		api.tab_create = { _, urlPtr, outTab in
			let url = urlPtr.map { String(cString: $0) } ?? ""
			ImportEngineMockSDK.createdTabs.append(url)
			let handle = ImportEngineMockSDK.nextHandle
			ImportEngineMockSDK.nextHandle += 1
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_set_muted = { tab, muted in
			ImportEngineMockSDK.mutedTabs.append((tab, muted))
			return RI_OK
		}
		api.tab_is_muted = { _, outMuted in
			outMuted?.pointee = 0
			return RI_OK
		}

		api.profile_import_history = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, String, Int64)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((
						e.url.map { String(cString: $0) } ?? "",
						e.title.map { String(cString: $0) } ?? "",
						e.visit_time_us
					))
				}
			}
			ImportEngineMockSDK.historyBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_favicons = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, Int)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((e.page_url.map { String(cString: $0) } ?? "", e.image_bytes_size))
				}
			}
			ImportEngineMockSDK.faviconBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_extensions = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, Int32, Int32)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((e.extension_id.map { String(cString: $0) } ?? "", e.pinned, e.pinned_index))
				}
			}
			ImportEngineMockSDK.extensionBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_passwords = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, String, String, String)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((
						e.origin_url.map { String(cString: $0) } ?? "",
						e.username.map { String(cString: $0) } ?? "",
						e.password.map { String(cString: $0) } ?? "",
						e.note.map { String(cString: $0) } ?? ""
					))
				}
			}
			ImportEngineMockSDK.passwordBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_cookies = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, String, String, String, String)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((
						e.url.map { String(cString: $0) } ?? "",
						e.name.map { String(cString: $0) } ?? "",
						e.value.map { String(cString: $0) } ?? "",
						e.domain.map { String(cString: $0) } ?? "",
						e.partition_top_level_site.map { String(cString: $0) } ?? ""
					))
				}
			}
			ImportEngineMockSDK.cookieBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_search_engines = { profile, reqID, entries, count, cb, ctx in
			var batch: [(String, String, String, Int32)] = []
			if let entries, count > 0 {
				for i in 0..<count {
					let e = entries[i]
					batch.append((
						e.short_name.map { String(cString: $0) } ?? "",
						e.keyword.map { String(cString: $0) } ?? "",
						e.search_url.map { String(cString: $0) } ?? "",
						e.set_as_default
					))
				}
			}
			ImportEngineMockSDK.searchEngineBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		api.profile_import_autofill = { profile, reqID, addresses, addrCount, cards, cardCount, cb, ctx in
			var batch: [(String, String, String)] = []
			if let addresses, addrCount > 0 {
				for i in 0..<addrCount {
					let a = addresses[i]
					batch.append((
						a.full_name.map { String(cString: $0) } ?? "",
						a.email_address.map { String(cString: $0) } ?? "",
						""
					))
				}
			}
			if let cards, cardCount > 0 {
				for i in 0..<cardCount {
					let c = cards[i]
					batch.append((
						c.name_on_card.map { String(cString: $0) } ?? "",
						"",
						c.card_number.map { String(cString: $0) } ?? ""
					))
				}
			}
			ImportEngineMockSDK.autofillBatches.append(batch)
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(batch.count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		return api
	}
}

// MARK: - Test Suite

enum MultiBrowserImportTests {
	static func runAll() {
		testDiscoveryZeroKeychainAndAllBrowsers()
		testWALSnapshotCopyAndGuaranteedCleanup()
		testChromiumCryptoAndV24CookieHostHashStripping()
		testKeychainCachingZeroizationAndFailureIsolation()
		testArcFullMetadataIconsOrientationCollapsedActiveMutedAndArchive()
		testChromiumFullDataParserAndHistoryBeyond90Days()
		testSafariDirectDefaultPinnedModernProfilesAndFDABlocked()
		testSafariExportZipStoreDeflateAndTraversalRejection()
		testFirefoxMultiProfileParser()
		testHTMLBookmarksParserWithEntitiesAndFavicons()
		testProvenanceDeduplicationAndNewSpaceMode()
		testEndToEndUndoPreservationDormantMutedWakeAndBackgroundProfileLifecycle()
		testChunkedSDKDispatchAndCancellation()
	}

	// MARK: - Helpers

	private static func makeTempDir(_ prefix: String = "riarc-multi-import") -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func writeJSON(_ obj: Any, to url: URL) throws {
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted])
		try data.write(to: url)
	}

	private static func createSQLiteDB(at url: URL, setup: (OpaquePointer) -> Void) {
		try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		var db: OpaquePointer?
		precondition(sqlite3_open(url.path, &db) == SQLITE_OK, "Failed to create test sqlite DB at \(url.path)")
		setup(db!)
		sqlite3_close(db)
	}

	private static func execSQL(_ db: OpaquePointer, _ sql: String) {
		var err: UnsafeMutablePointer<CChar>?
		let rc = sqlite3_exec(db, sql, nil, nil, &err)
		if rc != SQLITE_OK {
			let msg = err.map { String(cString: $0) } ?? "unknown error"
			if let err { sqlite3_free(err) }
			preconditionFailure("SQL failed (\(rc)): \(msg)\nSQL: \(sql)")
		}
	}

	private static func bindBlobAndRun(_ db: OpaquePointer, sql: String, blobs: [Data]) {
		var stmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK)
		defer { sqlite3_finalize(stmt) }
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		for (idx, blob) in blobs.enumerated() {
			blob.withUnsafeBytes { ptr in
				_ = sqlite3_bind_blob(stmt, Int32(idx + 1), ptr.baseAddress, Int32(ptr.count), transient)
			}
		}
		precondition(sqlite3_step(stmt) == SQLITE_DONE)
	}

	private static func encryptChromiumV10(_ plaintext: [UInt8], password: String) -> Data {
		let secret = SecureKeyBuffer(Array(password.utf8))
		let key = try! ChromiumCrypto.deriveKey(from: secret)
		var out = [UInt8](repeating: 0, count: plaintext.count + kCCBlockSizeAES128)
		var outLen: size_t = 0
		let status = key.withUnsafeBytes { keyPtr in
			ChromiumCrypto.iv.withUnsafeBufferPointer { ivPtr in
				plaintext.withUnsafeBufferPointer { ptPtr in
					CCCrypt(
						CCOperation(kCCEncrypt),
						CCAlgorithm(kCCAlgorithmAES),
						CCOptions(kCCOptionPKCS7Padding),
						keyPtr.baseAddress,
						ChromiumCrypto.keyLength,
						ivPtr.baseAddress,
						ptPtr.baseAddress,
						plaintext.count,
						&out,
						out.count,
						&outLen
					)
				}
			}
		}
		precondition(status == kCCSuccess)
		var result = Data(ChromiumCrypto.v10Prefix)
		result.append(contentsOf: out.prefix(outLen))
		return result
	}

	private static func buildTestZip(entries: [(name: String, data: Data, deflate: Bool)]) -> Data {
		var archive = Data()
		var centralDirectory = Data()

		func appendU16(_ d: inout Data, _ v: UInt16) {
			d.append(UInt8(v & 0xFF))
			d.append(UInt8((v >> 8) & 0xFF))
		}
		func appendU32(_ d: inout Data, _ v: UInt32) {
			d.append(UInt8(v & 0xFF))
			d.append(UInt8((v >> 8) & 0xFF))
			d.append(UInt8((v >> 16) & 0xFF))
			d.append(UInt8((v >> 24) & 0xFF))
		}

		for entry in entries {
			let payload: Data
			let method: UInt16
			if entry.deflate {
				var dst = [UInt8](repeating: 0, count: max(entry.data.count * 2, 1024))
				let written = entry.data.withUnsafeBytes { srcPtr -> Int in
					compression_encode_buffer(
						&dst,
						dst.count,
						srcPtr.bindMemory(to: UInt8.self).baseAddress!,
						entry.data.count,
						nil,
						COMPRESSION_ZLIB
					)
				}
				precondition(written > 0, "Failed to deflate test zip entry")
				payload = Data(dst.prefix(written))
				method = 8
			} else {
				payload = entry.data
				method = 0
			}

			let nameBytes = Array(entry.name.utf8)
			let localOffset = UInt32(archive.count)

			appendU32(&archive, 0x04034b50)
			appendU16(&archive, 20)
			appendU16(&archive, 0)
			appendU16(&archive, method)
			appendU16(&archive, 0)
			appendU16(&archive, 0)
			appendU32(&archive, 0)
			appendU32(&archive, UInt32(payload.count))
			appendU32(&archive, UInt32(entry.data.count))
			appendU16(&archive, UInt16(nameBytes.count))
			appendU16(&archive, 0)
			archive.append(contentsOf: nameBytes)
			archive.append(payload)

			appendU32(&centralDirectory, 0x02014b50)
			appendU16(&centralDirectory, 20)
			appendU16(&centralDirectory, 20)
			appendU16(&centralDirectory, 0)
			appendU16(&centralDirectory, method)
			appendU16(&centralDirectory, 0)
			appendU16(&centralDirectory, 0)
			appendU32(&centralDirectory, 0)
			appendU32(&centralDirectory, UInt32(payload.count))
			appendU32(&centralDirectory, UInt32(entry.data.count))
			appendU16(&centralDirectory, UInt16(nameBytes.count))
			appendU16(&centralDirectory, 0)
			appendU16(&centralDirectory, 0)
			appendU16(&centralDirectory, 0)
			appendU16(&centralDirectory, 0)
			appendU32(&centralDirectory, 0)
			appendU32(&centralDirectory, localOffset)
			centralDirectory.append(contentsOf: nameBytes)
		}

		let cdOffset = UInt32(archive.count)
		archive.append(centralDirectory)
		appendU32(&archive, 0x06054b50)
		appendU16(&archive, 0)
		appendU16(&archive, 0)
		appendU16(&archive, UInt16(entries.count))
		appendU16(&archive, UInt16(entries.count))
		appendU32(&archive, UInt32(centralDirectory.count))
		appendU32(&archive, cdOffset)
		appendU16(&archive, 0)
		return archive
	}

	private static func runAsync(_ body: @escaping () async -> Void) {
		let semaphore = DispatchSemaphore(value: 0)
		Task {
			await body()
			semaphore.signal()
		}
		while semaphore.wait(timeout: .now()) == .timedOut {
			RunLoop.main.run(until: Date().addingTimeInterval(0.005))
		}
	}

	// MARK: - 1. Auto-Discovery & Zero Keychain Guarantee

	static func testDiscoveryZeroKeychainAndAllBrowsers() {
		let home = makeTempDir("riarc-disc-home")
		defer { try? FileManager.default.removeItem(at: home) }

		let chromiumKinds: [ImportBrowserKind] = [.chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi]
		for kind in chromiumKinds {
			let root = home.appendingPathComponent(kind.defaultRelativePath!, isDirectory: true)
			let bookmarks = ["roots": ["bookmark_bar": ["children": []]]]
			try! writeJSON(bookmarks, to: root.appendingPathComponent("Default/Bookmarks"))
			try! writeJSON(["profile": ["info_cache": ["Default": ["name": "\(kind.displayName) Main"], "Profile 1": ["name": "Work"]]]], to: root.appendingPathComponent("Local State"))
			try! writeJSON(bookmarks, to: root.appendingPathComponent("Profile 1/Bookmarks"))
		}

		let arcRoot = home.appendingPathComponent(ImportBrowserKind.arc.defaultRelativePath!, isDirectory: true)
		try! writeJSON(["profile": ["info_cache": ["Default": ["name": "Arc Personal"], "Profile 2": ["name": "Arc Engineering"]]]], to: arcRoot.appendingPathComponent("Local State"))
		try! writeJSON(["sidebar": ["containers": [["global": [:]], ["spaces": [], "items": []]]]], to: arcRoot.appendingPathComponent("StorableSidebar.json"))
		try! FileManager.default.createDirectory(at: arcRoot.appendingPathComponent("Profile 2"), withIntermediateDirectories: true)

		let firefoxRoot = home.appendingPathComponent(ImportBrowserKind.firefox.defaultRelativePath!, isDirectory: true)
		let ffProfile = firefoxRoot.appendingPathComponent("Profiles/abc.default-release", isDirectory: true)
		createSQLiteDB(at: ffProfile.appendingPathComponent("places.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, hidden INTEGER, last_visit_date INTEGER);")
			execSQL(db, "CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, dateAdded INTEGER, lastModified INTEGER);")
		}
		try! "[Profile0]\nName=Main FF\nIsRelative=1\nPath=Profiles/abc.default-release\nDefault=1\n"
			.write(to: firefoxRoot.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)

		let safariRoot = home.appendingPathComponent("Library/Safari", isDirectory: true)
		try! FileManager.default.createDirectory(at: safariRoot, withIntermediateDirectories: true)
		let plistData = try! PropertyListSerialization.data(fromPropertyList: ["Children": []], format: .xml, options: 0)
		try! plistData.write(to: safariRoot.appendingPathComponent("Bookmarks.plist"))

		let mockKeychain = MockKeychainProvider()
		let engine = ImportEngine(keychainProvider: mockKeychain)

		var found: [DiscoveredBrowser] = []
		runAsync {
			found = await engine.discoverInstalledBrowsers(homeDirectory: home)
		}

		precondition(mockKeychain.callCountsByService.isEmpty, "Discovery must NEVER trigger macOS Keychain access")
		let foundKinds = Set(found.map(\.kind))
		for kind in chromiumKinds + [.arc, .firefox, .safari] {
			precondition(foundKinds.contains(kind), "Expected to discover \(kind.displayName)")
		}
		let arc = found.first(where: { $0.kind == .arc })!
		precondition(arc.profiles.first(where: { $0.directoryBasename == "Default" })?.displayName == "Arc Personal")

		// Also verify preview does zero Keychain lookups even with Passwords + Cookies selected.
		let chrome = found.first(where: { $0.kind == .chrome })!
		let req = ImportRequest(browser: chrome, selectedCategories: ImportCategory.allCategories)
		var preview: ImportPreviewSummary?
		runAsync {
			preview = try? await engine.preview(request: req)
		}
		precondition(preview != nil)
		precondition(mockKeychain.callCountsByService.isEmpty, "Preview must NEVER trigger macOS Keychain access")
	}

	// MARK: - 2. WAL-Safe Snapshot Copying & Cleanup

	static func testWALSnapshotCopyAndGuaranteedCleanup() {
		let dir = makeTempDir("riarc-wal")
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbURL = dir.appendingPathComponent("live.sqlite")
		var db: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
		execSQL(db!, "PRAGMA journal_mode = WAL;")
		execSQL(db!, "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT);")
		execSQL(db!, "INSERT INTO notes (body) VALUES ('committed-wal-row');")
		// Intentionally keep connection OPEN so row lives in -wal sidecar!

		var snapshotDir: URL?
		var rows: [String] = []
		try! SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
			snapshotDir = reader.snapshotDirectoryURL
			precondition(reader.snapshotDatabaseURL != dbURL, "Must never open live DB in place")
			precondition(FileManager.default.fileExists(atPath: reader.snapshotDatabaseURL.path))
			try reader.query("SELECT body FROM notes;") { stmt in
				rows.append(SQLiteSnapshotReader.string(stmt, index: 0) ?? "")
			}
		}
		sqlite3_close(db)

		precondition(rows == ["committed-wal-row"], "Snapshot must include committed WAL sidecar frames")
		precondition(snapshotDir.map { !FileManager.default.fileExists(atPath: $0.path) } == true,
		             "Temporary snapshot directory must be cleaned up after reading")

		// Verify cleanup even on thrown error.
		enum DummyError: Error { case boom }
		var errorSnapshotDir: URL?
		do {
			try SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
				errorSnapshotDir = reader.snapshotDirectoryURL
				throw DummyError.boom
			}
			preconditionFailure("Expected thrown error")
		} catch DummyError.boom {
			precondition(errorSnapshotDir.map { !FileManager.default.fileExists(atPath: $0.path) } == true,
			             "Temporary snapshot directory must be cleaned up even on error")
		} catch {
			preconditionFailure("Unexpected error: \(error)")
		}
	}

	// MARK: - 3. Chromium Crypto & v24 Cookie Host SHA-256 Prefix Stripping

	static func testChromiumCryptoAndV24CookieHostHashStripping() {
		let secret = SecureKeyBuffer(Array("test-safe-storage-secret".utf8))
		let derivedKey = try! ChromiumCrypto.deriveKey(from: secret)
		precondition(derivedKey.count == 16)

		// Plain password decryption
		let encPass = encryptChromiumV10(Array("hunter2-super-secret".utf8), password: "test-safe-storage-secret")
		let decPass = try! ChromiumCrypto.decryptString(encPass, key: derivedKey)
		precondition(decPass == "hunter2-super-secret")

		// v24 cookie with valid 32-byte host SHA-256 prefix
		let host = ".example.com"
		let hostHash = Array(SHA256.hash(data: Data(host.utf8)))
		let v24Plain = hostHash + Array("clean_session_token=abc123".utf8)
		let v24Blob = encryptChromiumV10(v24Plain, password: "test-safe-storage-secret")
		let stripped = try! ChromiumCrypto.decryptCookieValue(v24Blob, hostKey: host, dbMetaVersion: 24, key: derivedKey)
		precondition(stripped == "clean_session_token=abc123", "Must strip exact 32-byte host SHA-256 prefix")

		// v24 cookie with WRONG host must fail strictly
		do {
			_ = try ChromiumCrypto.decryptCookieValue(v24Blob, hostKey: ".evil.com", dbMetaVersion: 24, key: derivedKey)
			preconditionFailure("Mismatched host SHA-256 prefix must fail")
		} catch ChromiumCryptoError.hostHashMismatch {
			// expected
		} catch {
			preconditionFailure("Unexpected error: \(error)")
		}

		// Legacy pre-v24 cookie without prefix
		let legacyBlob = encryptChromiumV10(Array("legacy-val".utf8), password: "test-safe-storage-secret")
		let legacyVal = try! ChromiumCrypto.decryptCookieValue(legacyBlob, hostKey: host, dbMetaVersion: 20, key: derivedKey)
		precondition(legacyVal == "legacy-val")

		// Verify zeroize wipes memory
		derivedKey.zeroize()
		precondition(derivedKey.isZeroized)
		precondition(derivedKey.count == 0)
	}

	// MARK: - 4. Single Keychain Prompt per Browser & Failure Isolation

	static func testKeychainCachingZeroizationAndFailureIsolation() {
		let dir = makeTempDir("riarc-kc-cache")
		defer { try? FileManager.default.removeItem(at: dir) }

		let p1 = dir.appendingPathComponent("Default", isDirectory: true)
		let p2 = dir.appendingPathComponent("Profile 1", isDirectory: true)
		for p in [p1, p2] {
			createSQLiteDB(at: p.appendingPathComponent("Login Data")) { db in
				execSQL(db, "CREATE TABLE logins (origin_url TEXT, signon_realm TEXT, action_url TEXT, username_element TEXT, username_value TEXT, password_element TEXT, password_value BLOB, date_created INTEGER, date_last_used INTEGER, blacklisted_by_user INTEGER);")
				let enc = encryptChromiumV10(Array("pw123".utf8), password: "chrome-secret")
				bindBlobAndRun(db, sql: "INSERT INTO logins VALUES ('https://site.example/login','https://site.example/','https://site.example/auth','u','alice','p',?,13350000000000000,13350000000000000,0);", blobs: [enc])
			}
			createSQLiteDB(at: p.appendingPathComponent("Network/Cookies")) { db in
				execSQL(db, "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT); INSERT INTO meta VALUES ('version','24');")
				execSQL(db, "CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT, encrypted_value BLOB, path TEXT, creation_utc INTEGER, expires_utc INTEGER, last_access_utc INTEGER, is_secure INTEGER, is_httponly INTEGER, samesite INTEGER, top_frame_site_key TEXT, has_cross_site_ancestor INTEGER, source_scheme INTEGER);")
				let hash = Array(SHA256.hash(data: Data(".site.example".utf8)))
				let enc = encryptChromiumV10(hash + Array("tok=xyz".utf8), password: "chrome-secret")
				bindBlobAndRun(db, sql: "INSERT INTO cookies VALUES ('.site.example','sid','',?,'/',13350000000000000,13900000000000000,13350000000000000,1,1,1,'',0,2);", blobs: [enc])
			}
		}

		let mockKC = MockKeychainProvider()
		mockKC.secretsByService["Chrome Safe Storage"] = "chrome-secret"
		let cache = ChromiumKeyCache(provider: mockKC)

		let r1 = ChromiumDataImporter.readPasswords(in: p1, browser: .chrome, keyCache: cache)
		let r2 = ChromiumDataImporter.readPasswords(in: p2, browser: .chrome, keyCache: cache)
		let c1 = ChromiumDataImporter.readCookies(in: p1, browser: .chrome, keyCache: cache)
		let c2 = ChromiumDataImporter.readCookies(in: p2, browser: .chrome, keyCache: cache)

		precondition(mockKC.callCountsByService["Chrome Safe Storage"] == 1,
		             "Keychain must be queried AT MOST ONCE per browser across all profiles and categories")
		if case let .success(res1) = r1, case let .success(res2) = r2 {
			precondition(res1.entries.first?.password == "pw123" && res2.entries.first?.password == "pw123")
		} else { preconditionFailure("Expected passwords to decrypt") }
		if case let .success(ck1) = c1, case let .success(ck2) = c2 {
			precondition(ck1.entries.first?.value == "tok=xyz" && ck2.entries.first?.value == "tok=xyz")
		} else { preconditionFailure("Expected cookies to decrypt and strip v24 prefix") }

		cache.zeroize()

		// Verify denial isolation inside ImportEngine.execute.
		let deniedKC = MockKeychainProvider()
		deniedKC.deniedServices.insert("Chrome Safe Storage")
		try! writeJSON(["roots": ["bookmark_bar": ["children": [["type": "url", "name": "Home", "url": "https://home.example/"]]]]], to: p1.appendingPathComponent("Bookmarks"))
		let chromeBrowser = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: dir, displayName: "Google Chrome", cancellation: nil)!
		let engine = ImportEngine(keychainProvider: deniedKC)

		let dbURL = dir.appendingPathComponent("ws.sqlite")
		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.bootstrapIfNeeded()
		ImportEngineMockSDK.reset()
		var api = ImportEngineMockSDK.makeAPI()

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let req = ImportRequest(
				browser: chromeBrowser,
				selectedCategories: [.pinnedTabs, .passwords, .cookies]
			)
			var result: ImportResult?
			runAsync {
				result = await engine.execute(request: req, host: coordinator)
			}
			guard let res = result else { preconditionFailure("Expected import result") }
			if case .keychainDenied = res.categoryStatuses[.passwords] {} else {
				preconditionFailure("Expected .passwords status to be .keychainDenied, got \(String(describing: res.categoryStatuses[.passwords]))")
			}
			if case .keychainDenied = res.categoryStatuses[.cookies] {} else {
				preconditionFailure("Expected .cookies status to be .keychainDenied, got \(String(describing: res.categoryStatuses[.cookies]))")
			}
			if case let .completed(imported, _, _) = res.categoryStatuses[.pinnedTabs] {
				precondition(imported == 1, "Bookmarks must still complete cleanly when Keychain is denied")
			} else {
				preconditionFailure("Expected .pinnedTabs to complete despite Keychain denial")
			}
		}
	}

	// MARK: - 5. Arc Full Import (Display Names, Orientation, Collapsed Pinned, Active Tab, Mute, Legacy Emoji, Archive)

	static func testArcFullMetadataIconsOrientationCollapsedActiveMutedAndArchive() {
		let dir = makeTempDir("riarc-arc-full")
		defer { try? FileManager.default.removeItem(at: dir) }

		try! writeJSON(["profile": ["info_cache": ["Default": ["name": "Personal Real"], "Profile 2": ["name": "Work Real"]]]], to: dir.appendingPathComponent("Local State"))
		try! FileManager.default.createDirectory(at: dir.appendingPathComponent("Profile 2"), withIntermediateDirectories: true)

		let sidebar: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [:]],
					[
						"topAppsContainerIDs": [],
						"spaces": [
							"space-1",
							[
								"id": "space-1",
								"title": "Design",
								"profile": ["custom": ["_0": ["directoryBasename": "Profile 2"]]],
								"containerIDs": ["pinned", "pin-1", "unpinned", "today-1"],
								"customInfo": ["iconType": ["emoji": 11036]] // U+2B1C white large square
							],
							"space-2",
							[
								"id": "space-2",
								"title": "Code",
								"profile": ["default": true],
								"containerIDs": ["pinned", "pin-2", "unpinned", "today-2"],
								"customInfo": ["iconType": ["icon": "campfire"]]
							]
						],
						"items": [
							"pin-1", ["id": "pin-1", "data": ["itemContainer": [:]], "childrenIds": ["split-1", "folder-col"]],
							"today-1", ["id": "today-1", "data": ["itemContainer": [:]], "childrenIds": ["tab-active"]],
							"pin-2", ["id": "pin-2", "data": ["itemContainer": [:]], "childrenIds": []],
							"today-2", ["id": "today-2", "data": ["itemContainer": [:]], "childrenIds": []],
							"split-1", [
								"id": "split-1",
								"data": ["splitView": ["orientation": "vertical", "ratios": [0.3, 0.7]]],
								"childrenIds": ["tab-s1", "tab-s2"]
							],
							"tab-s1", ["id": "tab-s1", "data": ["tab": ["savedURL": "https://a.example/", "savedTitle": "Pane A", "savedMuteStatus": "muted", "timeLastActiveAt": 700_000_000.0]]],
							"tab-s2", ["id": "tab-s2", "data": ["tab": ["savedURL": "https://b.example/", "savedTitle": "Pane B"]]],
							"folder-col", ["id": "folder-col", "title": "Collapsed Folder", "data": ["list": [:]], "childrenIds": []],
							"tab-active", ["id": "tab-active", "data": ["tab": ["savedURL": "https://active.example/", "savedTitle": "Active Tab"]]]
						]
					]
				]
			]
		]
		try! writeJSON(sidebar, to: dir.appendingPathComponent("StorableSidebar.json"))

		let windows: [String: Any] = [
			"lastFocusedSpaceID": "space-1",
			"windows": [
				[
					"focusedSpaceID": "space-1",
					"spacesWithCollapsedPinnedSections": ["space-1"],
					"expandedItems": ["folder-col", ["collapsed": [String: Any]()]],
					"itemLastActiveDates": ["tab-active", 800_000_000.0],
					"contents": [
						"splitViewState": ["focusedContentID": "content-1"],
						"windowContentSidebarItemMap": ["keysToValues": ["content-1", "tab-active"]]
					]
				]
			]
		]
		try! writeJSON(windows, to: dir.appendingPathComponent("StorableWindows.json"))

		let archiveItems: [String: Any] = [
			"items": [
				["id": "arch-1", "url": "https://old.example/", "title": "Archived Page", "archivedAt": 750_000_000.0]
			]
		]
		try! writeJSON(archiveItems, to: dir.appendingPathComponent("StorableArchiveItems.json"))

		let browser = BrowserDiscovery.discoverArc(rootURL: dir, cancellation: nil)!
		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! ArcImporter.buildBundle(
			from: dir,
			profiles: browser.profiles,
			selectedCategories: ImportCategory.allCategories,
			resolver: resolver,
			baseSortOrder: 0
		)

		precondition(bundle.profiles.contains(where: { $0.name == "Work Real" }), "Must use real profile display name from Local State")
		precondition(bundle.spaces.count == 2)
		let designSpace = bundle.spaces.first(where: { $0.name == "Design" })!
		let codeSpace = bundle.spaces.first(where: { $0.name == "Code" })!
		precondition(designSpace.iconName == "\u{2B1C}", "Legacy integer emoji code must decode to Unicode scalar")
		precondition(codeSpace.iconName == "arc.campfire", "Custom Arc icon must map to arc.campfire")
		precondition(bundle.collapsedPinnedSpaceIDs.contains(designSpace.id), "Collapsed pinned section must be preserved")
		precondition(bundle.splitGroups.count == 1)
		precondition(bundle.splitGroups[0].orientation == .vertical, "Split view orientation must be preserved")
		precondition(abs(bundle.splitGroups[0].ratios[0] - 0.3) < 0.01 && abs(bundle.splitGroups[0].ratios[1] - 0.7) < 0.01)

		let paneA = bundle.items.first(where: { $0.title == "Pane A" })!
		precondition(paneA.isMuted == true, "Mute status must be imported")
		let collapsedFolder = bundle.items.first(where: { $0.title == "Collapsed Folder" })!
		precondition(collapsedFolder.isCollapsed == true, "Folder marked collapsed in expandedItems must stay collapsed")

		let activeTab = bundle.items.first(where: { $0.title == "Active Tab" })!
		precondition(bundle.activeItemIDBySpaceID[designSpace.id] == activeTab.id, "Active tab state must be restored")
		precondition(activeTab.lastActiveAt == Date(timeIntervalSinceReferenceDate: 800_000_000.0), "Window last-active timestamp must be applied")
		precondition(bundle.archives.count == 1 && bundle.archives[0].url == "https://old.example/", "Archived tabs must be imported")
	}

	// MARK: - 6. Chromium Full Data Parser (History > 90 days, Favicons, Extensions, Search Engines, Autofill)

	static func testChromiumFullDataParserAndHistoryBeyond90Days() {
		let dir = makeTempDir("riarc-chrome-data")
		defer { try? FileManager.default.removeItem(at: dir) }

		// 3-year-old history timestamp (well beyond Chromium's old 90-day cutoff!)
		let threeYearsAgoUnixMicros = Int64((Date().timeIntervalSince1970 - 3 * 365 * 86400) * 1_000_000)
		let threeYearsAgoWebKit = threeYearsAgoUnixMicros + ImportTimeConverter.webkitToUnixEpochMicros

		createSQLiteDB(at: dir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://ancient.example/page', 'Ancient Page', 4, 2, 0, \(threeYearsAgoWebKit));")
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(threeYearsAgoWebKit));")
		}

		createSQLiteDB(at: dir.appendingPathComponent("Favicons")) { db in
			execSQL(db, "CREATE TABLE favicons (id INTEGER PRIMARY KEY, url TEXT);")
			execSQL(db, "CREATE TABLE favicon_bitmaps (icon_id INTEGER, width INTEGER, image_data BLOB);")
			execSQL(db, "CREATE TABLE icon_mapping (page_url TEXT, icon_id INTEGER);")
			execSQL(db, "INSERT INTO favicons VALUES (10, 'https://ancient.example/favicon.ico');")
			execSQL(db, "INSERT INTO icon_mapping VALUES ('https://ancient.example/page', 10);")
			bindBlobAndRun(db, sql: "INSERT INTO favicon_bitmaps VALUES (10, 32, ?);", blobs: [Data([0x89, 0x50, 0x4E, 0x47])])
		}

		let extID = String(repeating: "a", count: 32)
		try! writeJSON([
			"extensions": [
				"pinned_extensions": [extID],
				"settings": [
					extID: [
						"from_webstore": true,
						"manifest": ["name": "Sample Ext", "update_url": "https://clients2.google.com/service/update2/crx"]
					]
				]
			],
			"default_search_provider_data": [
				"template_url_data": ["keyword": "kagi", "url": "https://kagi.com/search?q={searchTerms}"]
			]
		], to: dir.appendingPathComponent("Preferences"))

		createSQLiteDB(at: dir.appendingPathComponent("Web Data")) { db in
			execSQL(db, "CREATE TABLE keywords (short_name TEXT, keyword TEXT, url TEXT, suggestions_url TEXT, favicon_url TEXT, is_active INTEGER);")
			execSQL(db, "INSERT INTO keywords VALUES ('Kagi', 'kagi', 'https://kagi.com/search?q={searchTerms}', '', '', 1);")
			execSQL(db, "CREATE TABLE addresses (guid TEXT PRIMARY KEY);")
			execSQL(db, "CREATE TABLE address_type_tokens (guid TEXT, type INTEGER, value TEXT);")
			execSQL(db, "INSERT INTO addresses VALUES ('addr-1');")
			execSQL(db, "INSERT INTO address_type_tokens VALUES ('addr-1', 7, 'Ada Lovelace'), ('addr-1', 9, 'ada@example.org'), ('addr-1', 33, 'London'), ('addr-1', 36, 'GB');")
			execSQL(db, "CREATE TABLE credit_cards (name_on_card TEXT, expiration_month INTEGER, expiration_year INTEGER, card_number_encrypted BLOB, nickname TEXT);")
			bindBlobAndRun(db, sql: "INSERT INTO credit_cards VALUES ('Ada Lovelace', 12, 2030, ?, 'Primary');", blobs: [Data("4242424242424242".utf8)])
		}

		let history = try! ChromiumDataImporter.readHistory(in: dir)
		precondition(history.count == 1)
		precondition(abs(history[0].visitTimeUS - threeYearsAgoUnixMicros) < 1_000, "History timestamps >90 days old must be preserved")

		let favicons = try! ChromiumDataImporter.readFavicons(in: dir)
		precondition(favicons.count == 1 && favicons[0].imageBytes.count == 4)

		let exts = ChromiumDataImporter.readExtensions(in: dir)
		precondition(exts.count == 1 && exts[0].extensionID == extID && exts[0].isPinned && exts[0].pinnedIndex == 0)

		let engines = ChromiumDataImporter.readSearchEngines(in: dir)
		precondition(engines.count == 1 && engines[0].keyword == "kagi" && engines[0].setAsDefault)

		let af = ChromiumDataImporter.readAutofill(in: dir, browser: .chrome, keyCache: nil, allowKeychainForCards: false)
		precondition(af.addresses.count == 1 && af.addresses[0].fullName == "Ada Lovelace" && af.addresses[0].emailAddress == "ada@example.org")
		precondition(af.cards.count == 1 && af.cards[0].cardNumber == "4242424242424242")
	}

	// MARK: - 7. Safari Direct (BookmarksBar -> Pinned, Modern Profiles, FDA Block)

	static func testSafariDirectDefaultPinnedModernProfilesAndFDABlocked() {
		let dir = makeTempDir("riarc-safari-direct")
		defer { try? FileManager.default.removeItem(at: dir) }

		let plistPayload: [String: Any] = [
			"WebBookmarkType": "WebBookmarkTypeList",
			"Title": "",
			"Children": [
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "BookmarksBar",
					"Children": [
						["WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": "u1", "URLString": "https://bar.example/", "URIDictionary": ["title": "Bar Link"]]
					]
				],
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "Work Profile",
					"ProfileIdentifier": "work-safari-uuid",
					"Children": [
						["WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": "u2", "URLString": "https://work.example/", "URIDictionary": ["title": "Work Link"]]
					]
				]
			]
		]
		let data = try! PropertyListSerialization.data(fromPropertyList: plistPayload, format: .xml, options: 0)
		try! data.write(to: dir.appendingPathComponent("Bookmarks.plist"))

		createSQLiteDB(at: dir.appendingPathComponent("History.db")) { db in
			execSQL(db, "CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER);")
			execSQL(db, "CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, title TEXT, visit_time REAL);")
			execSQL(db, "INSERT INTO history_items VALUES (1, 'https://safari-hist.example/', 3);")
			execSQL(db, "INSERT INTO history_visits VALUES (1, 1, 'Safari Hist', 750000000.0);")
		}

		let discovered = BrowserDiscovery.discoverSafari(rootURL: dir)
		precondition(discovered.accessStatus == .accessible)
		precondition(discovered.profiles.count == 2, "Must discover default + modern Safari Profile")

		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! SafariImporter.buildDirectBundle(
			from: dir,
			profiles: discovered.profiles,
			selectedCategories: [.pinnedTabs, .folders, .favorites, .history],
			resolver: resolver,
			baseSortOrder: 0
		)

		precondition(bundle.items.filter { $0.section == .favorite }.isEmpty,
		             "Safari BookmarksBar must map to Pinned items by default, NOT Favorites")
		precondition(bundle.items.contains(where: { $0.section == .pinned && $0.anchorURL == "https://bar.example/" }))
		precondition(bundle.items.contains(where: { $0.section == .pinned && $0.anchorURL == "https://work.example/" }))
		precondition(bundle.profilePayloads.first?.history.count == 1)

		// Test permission denied (0o000) reports typed blocked state (if not running as root).
		if geteuid() != 0 {
			let blockedDir = makeTempDir("riarc-safari-fda")
			defer {
				try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: blockedDir.appendingPathComponent("Bookmarks.plist").path)
				try? FileManager.default.removeItem(at: blockedDir)
			}
			let plistURL = blockedDir.appendingPathComponent("Bookmarks.plist")
			try! data.write(to: plistURL)
			try! FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: plistURL.path)
			let status = BrowserDiscovery.probeSafariDirectoryAccess(blockedDir)
			precondition(status == .fullDiskAccessRequired, "Unreadable Safari Bookmarks.plist must report .fullDiskAccessRequired, got \(status)")
		}
	}

	// MARK: - 8. Safari Export `.zip` Archive

	static func testSafariExportZipStoreDeflateAndTraversalRejection() {
		let dir = makeTempDir("riarc-safari-zip")
		defer { try? FileManager.default.removeItem(at: dir) }

		let bookmarksHTML = "<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><DT><A HREF=\"https://export.example/\">Exported Site</A></DL>"
		let historyJSON = try! JSONSerialization.data(withJSONObject: [
			"history": [["url": "https://exp-hist.example/", "title": "Exp Hist", "time_usec": 1_700_000_000_000_000, "visit_count": 2]]
		])
		let cardsJSON = try! JSONSerialization.data(withJSONObject: [
			"payment_cards": [["card_holder_name": "Grace Hopper", "card_number": "4111111111111111", "expiration_month": 5, "expiration_year": 2029]]
		])
		let extJSON = try! JSONSerialization.data(withJSONObject: [
			"extensions": [["name": "Safari Blocker"]]
		])

		let zipData = buildTestZip(entries: [
			("Bookmarks.html", Data(bookmarksHTML.utf8), true), // DEFLATE
			("History.json", historyJSON, false),                // STORE
			("PaymentCards.json", cardsJSON, true),
			("Extensions.json", extJSON, false)
		])
		let zipURL = dir.appendingPathComponent("SafariExport.zip")
		try! zipData.write(to: zipURL)

		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! SafariImporter.buildExportZipBundle(
			from: zipURL,
			selectedCategories: ImportCategory.allCategories,
			resolver: resolver,
			baseSortOrder: 0
		)
		precondition(bundle.items.contains(where: { $0.anchorURL == "https://export.example/" }))
		precondition(bundle.profilePayloads.first?.history.count == 1)
		precondition(bundle.profilePayloads.first?.autofillCards.count == 1)
		precondition(bundle.warnings.contains(where: { $0.contains("Safari Blocker") }))

		// Reject path traversal
		let badZip = buildTestZip(entries: [("../evil.txt", Data("nope".utf8), false)])
		do {
			_ = try SafariArchiveReader.readAllEntries(from: badZip)
			preconditionFailure("Zip reader must reject ../ path traversal")
		} catch SafariArchiveError.invalidArchive {
			// expected
		} catch {
			preconditionFailure("Unexpected error: \(error)")
		}
	}

	// MARK: - 9. Firefox Multi-Profile Parser

	static func testFirefoxMultiProfileParser() {
		let root = makeTempDir("riarc-firefox")
		defer { try? FileManager.default.removeItem(at: root) }

		let pDir = root.appendingPathComponent("Profiles/default-release", isDirectory: true)
		let oldVisitUS = Int64((Date().timeIntervalSince1970 - 400 * 86400) * 1_000_000)

		createSQLiteDB(at: pDir.appendingPathComponent("places.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, hidden INTEGER, last_visit_date INTEGER);")
			execSQL(db, "CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, place_id INTEGER, visit_date INTEGER);")
			execSQL(db, "CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, dateAdded INTEGER, lastModified INTEGER);")
			execSQL(db, "INSERT INTO moz_places VALUES (1, 'https://mozilla.org/', 'Mozilla', 5, 1, 0, \(oldVisitUS));")
			execSQL(db, "INSERT INTO moz_historyvisits VALUES (1, 1, \(oldVisitUS));")
			execSQL(db, "INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 0), (3, 2, NULL, 1, 0, 'toolbar', 0, 0), (10, 1, 1, 3, 0, 'Mozilla', \(oldVisitUS), \(oldVisitUS));")
		}
		createSQLiteDB(at: pDir.appendingPathComponent("favicons.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_pages_w_icons (id INTEGER PRIMARY KEY, page_url TEXT);")
			execSQL(db, "CREATE TABLE moz_icons (id INTEGER PRIMARY KEY, icon_url TEXT, width INTEGER, data BLOB);")
			execSQL(db, "CREATE TABLE moz_icons_to_pages (page_id INTEGER, icon_id INTEGER);")
			execSQL(db, "INSERT INTO moz_pages_w_icons VALUES (1, 'https://mozilla.org/');")
			execSQL(db, "INSERT INTO moz_icons_to_pages VALUES (1, 1);")
			bindBlobAndRun(db, sql: "INSERT INTO moz_icons VALUES (1, 'https://mozilla.org/fav.ico', 32, ?);", blobs: [Data([1, 2, 3, 4])])
		}
		createSQLiteDB(at: pDir.appendingPathComponent("cookies.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, path TEXT, creationTime INTEGER, expiry INTEGER, lastAccessed INTEGER, isSecure INTEGER, isHttpOnly INTEGER, sameSite INTEGER);")
			let futureSec = Int64(Date().timeIntervalSince1970) + 86400
			execSQL(db, "INSERT INTO moz_cookies VALUES ('.mozilla.org', 'lang', 'en-US', '/', \(oldVisitUS), \(futureSec), \(oldVisitUS), 1, 0, 1);")
		}
		createSQLiteDB(at: pDir.appendingPathComponent("formhistory.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_formhistory (fieldname TEXT, value TEXT, timesUsed INTEGER, lastUsed INTEGER);")
			execSQL(db, "INSERT INTO moz_formhistory VALUES ('email', 'ff@example.org', 5, \(oldVisitUS)), ('name', 'Fox User', 3, \(oldVisitUS));")
		}
		try! "[Profile0]\nName=Main\nIsRelative=1\nPath=Profiles/default-release\nDefault=1\n"
			.write(to: root.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)

		let discovered = BrowserDiscovery.discoverFirefox(rootURL: root, cancellation: nil)!
		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! FirefoxImporter.buildBundle(
			from: discovered.profiles,
			selectedCategories: ImportCategory.allCategories,
			resolver: resolver,
			baseSortOrder: 0
		)
		precondition(bundle.items.contains(where: { $0.anchorURL == "https://mozilla.org/" && $0.section == .pinned }))
		let payload = bundle.profilePayloads[0]
		precondition(payload.history.count == 1 && payload.history[0].visitTimeUS == oldVisitUS)
		precondition(payload.favicons.count == 1)
		precondition(payload.cookies.count == 1 && payload.cookies[0].value == "en-US")
		precondition(payload.autofillAddresses.count == 1 && payload.autofillAddresses[0].emailAddress == "ff@example.org")
	}

	// MARK: - 10. Netscape Bookmarks HTML Parser

	static func testHTMLBookmarksParserWithEntitiesAndFavicons() {
		let html = """
		<!DOCTYPE NETSCAPE-Bookmark-file-1>
		<DL><p>
			<DT><H3 ADD_DATE="1700000000">Dev &amp; Docs</H3>
			<DL><p>
				<DT><A HREF="https://docs.example/?a=1&amp;b=2" ADD_DATE="1700000001" ICON="data:image/png;base64,iVBORw0KGgo=">Swift &lt;Docs&gt;</A>
			</DL><p>
		</DL><p>
		"""
		let profile = ProfileRecord(engineKey: "default", name: "Default")
		let bundle = HTMLBookmarksImporter.buildBundle(
			fromHTML: html,
			sourceBrowser: ImportBrowserKind.htmlBookmarks.rawValue,
			sourceProfile: "bookmarks.html",
			targetProfile: profile,
			spaceName: "Imported"
		)
		precondition(bundle.items.contains(where: { $0.kind == .folder && $0.title == "Dev & Docs" }))
		let leaf = bundle.items.first(where: { $0.kind == .tab })!
		precondition(leaf.anchorURL == "https://docs.example/?a=1&b=2")
		precondition(leaf.title == "Swift <Docs>")
		precondition(bundle.profilePayloads.first?.favicons.count == 1)
	}

	// MARK: - 11. Provenance Deduplication & "Import into New Space"

	static func testProvenanceDeduplicationAndNewSpaceMode() {
		let profile = ProfileRecord(engineKey: "default", name: "Default")
		let existingSpace = SpaceRecord(profileID: profile.id, name: "Chrome", sortOrder: 0)
		let existingTab = SidebarItemRecord(profileID: profile.id, spaceID: existingSpace.id, section: .pinned, kind: .tab, title: "Example", anchorURL: "https://example.com/path/")

		let dupTab = SidebarItemRecord(profileID: profile.id, spaceID: existingSpace.id, section: .pinned, kind: .tab, title: "Example Dup", anchorURL: "https://example.com/path#frag")
		let freshTab = SidebarItemRecord(profileID: profile.id, spaceID: existingSpace.id, section: .pinned, kind: .tab, title: "Fresh", anchorURL: "https://fresh.example/")

		var raw = ImportBundle()
		raw.spaces = [existingSpace]
		raw.items = [dupTab, freshTab]
		raw.provenance = [
			ImportProvenanceRecord(sourceBrowser: "chrome", sourceProfile: "Default", sourceItemID: "guid-dup", normalizedURL: ImportURLNormalizer.canonicalKey(dupTab.anchorURL), entityKind: .pinnedTab, targetID: dupTab.id.uuidString, profileID: profile.id),
			ImportProvenanceRecord(sourceBrowser: "chrome", sourceProfile: "Default", sourceItemID: "guid-fresh", normalizedURL: ImportURLNormalizer.canonicalKey(freshTab.anchorURL), entityKind: .pinnedTab, targetID: freshTab.id.uuidString, profileID: profile.id)
		]

		let context = ImportDeduplicator.Context(
			existingProfiles: [profile],
			existingSpaces: [existingSpace],
			existingItems: [existingTab],
			existingProvenance: [],
			baseSpaceSortOrder: 1
		)

		let merged = ImportDeduplicator.apply(bundle: raw, browser: .chrome, mode: .mergeSkipDuplicates, targetProfileID: profile.id, context: context)
		precondition(merged.bundle.items.count == 1 && merged.bundle.items[0].title == "Fresh",
		             "Normalized URL fallback must skip trailing-slash/fragment duplicate")
		precondition(merged.skippedCount >= 2) // existing space + dup tab

		// "Import into new Space" keeps both items in a brand new space.
		let newSpaceResult = ImportDeduplicator.apply(bundle: raw, browser: .chrome, mode: .intoNewSpace(name: "Fresh Import"), targetProfileID: profile.id, context: context)
		precondition(newSpaceResult.bundle.spaces.count == 1 && newSpaceResult.bundle.spaces[0].name == "Fresh Import")
		precondition(newSpaceResult.bundle.items.count == 2)
		precondition(newSpaceResult.bundle.items.allSatisfy { $0.spaceID == newSpaceResult.bundle.spaces[0].id })
	}

	// MARK: - 12. End-to-End: Universal Undo Preservation, Dormant Muted Wake, & Background Profile Lifecycle

	static func testEndToEndUndoPreservationDormantMutedWakeAndBackgroundProfileLifecycle() {
		let dir = makeTempDir("riarc-e2e-import")
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbURL = dir.appendingPathComponent("ws.sqlite")
		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.bootstrapIfNeeded()

		let arcDir = dir.appendingPathComponent("ArcData", isDirectory: true)
		try! writeJSON(["profile": ["info_cache": ["Profile 2": ["name": "Side Profile"]]]], to: arcDir.appendingPathComponent("Local State"))
		let p2Dir = arcDir.appendingPathComponent("Profile 2", isDirectory: true)
		try! FileManager.default.createDirectory(at: p2Dir, withIntermediateDirectories: true)

		let oldVisitWebKit = Int64((Date().timeIntervalSince1970 - 180 * 86400) * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
		createSQLiteDB(at: p2Dir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://old-arc.example/', 'Old Arc Visit', 2, 0, 0, \(oldVisitWebKit));")
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(oldVisitWebKit));")
		}

		let sidebar: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [:]],
					[
						"topAppsContainerIDs": [],
						"spaces": [
							"arc-sp",
							[
								"id": "arc-sp",
								"title": "Arc Space",
								"profile": ["custom": ["_0": ["directoryBasename": "Profile 2"]]],
								"containerIDs": ["pinned", "pin-arc", "unpinned", "today-arc"]
							]
						],
						"items": [
							"pin-arc", ["id": "pin-arc", "data": ["itemContainer": [:]], "childrenIds": ["muted-tab"]],
							"today-arc", ["id": "today-arc", "data": ["itemContainer": [:]], "childrenIds": []],
							"muted-tab", ["id": "muted-tab", "data": ["tab": ["savedURL": "https://muted.example/", "savedTitle": "Muted Tab", "savedMuteStatus": "muted"]]]
						]
					]
				]
			]
		]
		try! writeJSON(sidebar, to: arcDir.appendingPathComponent("StorableSidebar.json"))

		ImportEngineMockSDK.reset()
		ImportEngineMockSDK.autoReadyDelayMS = 10
		var api = ImportEngineMockSDK.makeAPI()

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let defaultProfile = coordinator.snapshot.profiles[0]
			ImportEngineMockSDK.emitProfileReady(profile: coordinator.profileHandle(for: defaultProfile.id)!)

			// Record a real undoable action BEFORE import.
			let preSpace = try! coordinator.createSpace(profileID: defaultProfile.id, name: "Before Import Space")
			precondition(coordinator.undoStack.canUndo, "Undo stack must contain pre-import action")

			let discovered = BrowserDiscovery.discoverArc(rootURL: arcDir, cancellation: nil)!
			let engine = ImportEngine(keychainProvider: MockKeychainProvider())
			let req = ImportRequest(browser: discovered, selectedCategories: [.spacesAndTabs, .pinnedTabs, .history])

			var result: ImportResult?
			runAsync {
				result = await engine.execute(request: req, host: coordinator)
			}

			guard let res = result else { preconditionFailure("Expected import result") }
			precondition(!res.cancelled && res.totalFailed == 0)

			// 1. Universal Undo MUST be preserved.
			precondition(coordinator.undoStack.canUndo, "Import must NEVER wipe Universal Undo history")
			precondition(coordinator.undoWorkspaceAction(), "Pre-import undo action must remain undoable")
			precondition(!coordinator.snapshot.spaces.contains(where: { $0.id == preSpace.id }))

			// 2. Dormant tab guarantee: ZERO tabs created during import.
			precondition(ImportEngineMockSDK.createdTabs.isEmpty, "Imported tabs must remain dormant during import")

			// 3. Background profile opened for SDK writes and closed afterward because it is inactive!
			let importedProfileHandle = ImportEngineMockSDK.openedProfiles.first(where: { $0.value == "Profile-2" })?.key
			precondition(importedProfileHandle != nil, "Inactive target profile must be opened in background for SDK writes")
			precondition(ImportEngineMockSDK.closedProfiles.contains(importedProfileHandle!),
			             "Background-opened inactive profile must be closed cleanly after import completes")
			precondition(ImportEngineMockSDK.historyBatches.flatMap { $0 }.contains(where: { $0.url == "https://old-arc.example/" }))

			// 4. Repeat import skips duplicates via persistent import_provenance.
			var secondResult: ImportResult?
			runAsync {
				secondResult = await engine.execute(request: req, host: coordinator)
			}
			precondition(secondResult!.duplicateItemsSkipped >= 2, "Repeat import must skip previously imported space & tab")

			// 5. Waking a muted imported tab applies tab_set_muted(handle, 1).
			let mutedTab = coordinator.snapshot.items.first(where: { $0.title == "Muted Tab" })!
			precondition(mutedTab.isMuted == true)
			ImportEngineMockSDK.autoReadyDelayMS = nil
			coordinator.switchToSpace(mutedTab.spaceID!)
			if let reopenedHandle = coordinator.profileHandle(for: mutedTab.profileID) {
				ImportEngineMockSDK.emitProfileReady(profile: reopenedHandle)
			}
			let liveHandle = coordinator.ensureLiveHandle(for: mutedTab)
			precondition(liveHandle != nil)
			precondition(ImportEngineMockSDK.mutedTabs.contains(where: { $0.0 == liveHandle && $0.1 == 1 }),
			             "Waking a muted imported tab must invoke tab_set_muted(handle, 1)")
		}
	}

	// MARK: - 13. Chunked SDK Dispatch & Cancellation

	static func testChunkedSDKDispatchAndCancellation() {
		let dir = makeTempDir("riarc-chunk-cancel")
		defer { try? FileManager.default.removeItem(at: dir) }

		let profileDir = dir.appendingPathComponent("Default", isDirectory: true)
		createSQLiteDB(at: profileDir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);")
			let base = Int64(Date().timeIntervalSince1970 * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
			for i in 1...5 {
				execSQL(db, "INSERT INTO urls VALUES (\(i), 'https://chunk\(i).example/', 'Chunk \(i)', 1, 0, 0, \(base - Int64(i * 1000)));")
				execSQL(db, "INSERT INTO visits VALUES (\(i), \(i), \(base - Int64(i * 1000)));")
			}
		}

		let chrome = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: dir, displayName: "Google Chrome", cancellation: nil)!
		let dbURL = dir.appendingPathComponent("ws.sqlite")
		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.bootstrapIfNeeded()

		ImportEngineMockSDK.reset()
		var api = ImportEngineMockSDK.makeAPI()
		var chunkSizes = ImportEngine.ChunkSizes()
		chunkSizes.history = 2
		let engine = ImportEngine(keychainProvider: MockKeychainProvider(), chunkSizes: chunkSizes)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			ImportEngineMockSDK.emitProfileReady(profile: coordinator.profileHandle(for: coordinator.snapshot.profiles[0].id)!)

			let req = ImportRequest(browser: chrome, selectedCategories: [.history])
			var result: ImportResult?
			runAsync {
				result = await engine.execute(request: req, host: coordinator)
			}
			precondition(result?.cancelled == false)
			precondition(ImportEngineMockSDK.historyBatches.count == 3, "5 entries with chunkSize=2 must dispatch 3 chunks (2, 2, 1)")

			// Pre-cancelled run dispatches zero batches and reports cancelled.
			ImportEngineMockSDK.reset()
			let token = ImportCancellationToken()
			token.cancel()
			var cancelledResult: ImportResult?
			runAsync {
				cancelledResult = await engine.execute(request: req, host: coordinator, cancellation: token)
			}
			precondition(cancelledResult?.cancelled == true)
			precondition(ImportEngineMockSDK.historyBatches.isEmpty, "Cancelled import must not dispatch SDK batches")
		}
	}
}
