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
		testCookieScopingExpiredTombstoneAndHistoryTransition()
		testSDKOnlySecondaryProfileArcWithoutSidebarNewSpaceAndRollback()
		testBridgeInvalidationAndInFlightCancellation()
		testAutofillOnlyEncryptedCardKeychainRequestAndNotice()
		testTopologicalFolderDedupAndInBatchArchiveDedup()
		testLargeFaviconBatchNonRecursive()
		testMultiProfileFailurePreservationAndAutofillSDKTally()
		testSafariArchiveEmptyDeflateAndAggregateCap()
		testFirefoxSpacesAndTabsAndNoFormHistorySynthesis()
		testExtensionUpdateURLStrictValidation()
		testSQLiteSnapshotPermissionsAndErrorPropagation()
		testRealMacOSArcSplitLayoutAndArchiveSplitSchema()
		testBlockedChromiumAndFirefoxSurfacePermissionRequired()
		testMergeModeRespectsTargetProfileAndDanglingArchiveSpace()
		testCoordinatorImportSwitchesSpaceAndRefreshesSidebarAndArchives()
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
		let arcUserData = arcRoot.appendingPathComponent("User Data", isDirectory: true)
		try! writeJSON(["profile": ["info_cache": ["Default": ["name": "Arc Personal"], "Profile 2": ["name": "Arc Engineering"]]]], to: arcUserData.appendingPathComponent("Local State"))
		try! writeJSON(["sidebar": ["containers": [["global": [:]], ["spaces": [], "items": []]]]], to: arcRoot.appendingPathComponent("StorableSidebar.json"))
		try! FileManager.default.createDirectory(at: arcUserData.appendingPathComponent("Profile 2"), withIntermediateDirectories: true)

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
		precondition(payload.cookies[0].domain == ".mozilla.org", "Domain cookie must preserve leading dot")
		precondition(payload.autofillAddresses.isEmpty, "Unrelated formhistory.sqlite rows must not be synthesized into a merged address")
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

	// MARK: - 14. Cookie Scoping, Expired Tombstones & Per-Visit History Transitions

	private enum TransitionCapture {
		static var transitions: [ri_history_visit_transition] = []
	}

	static func testCookieScopingExpiredTombstoneAndHistoryTransition() {
		let dir = makeTempDir("riarc-cookie-history")
		defer { try? FileManager.default.removeItem(at: dir) }

		let profileDir = dir.appendingPathComponent("Default", isDirectory: true)
		let nowSec = Int64(Date().timeIntervalSince1970)
		let futureWebKit = (nowSec + 86_400) * 1_000_000 + ImportTimeConverter.webkitToUnixEpochMicros
		let preEpochWebKit: Int64 = 1_000_000 // Positive WebKit time, well before Unix epoch (1970)
		let creationWebKit = (nowSec - 10_000) * 1_000_000 + ImportTimeConverter.webkitToUnixEpochMicros

		createSQLiteDB(at: profileDir.appendingPathComponent("Network/Cookies")) { db in
			execSQL(db, "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);")
			execSQL(db, "INSERT INTO meta VALUES ('version', '24');")
			execSQL(db, "CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT, encrypted_value BLOB, path TEXT, creation_utc INTEGER, expires_utc INTEGER, last_access_utc INTEGER, is_secure INTEGER, is_httponly INTEGER, samesite INTEGER, top_frame_site_key TEXT, has_cross_site_ancestor INTEGER, source_scheme INTEGER);")
			// Host-only cookie (no leading dot) -> domain must be ""
			execSQL(db, "INSERT INTO cookies VALUES ('app.example.com', 'sid', 'h1', X'', '/', \(creationWebKit), \(futureWebKit), \(creationWebKit), 1, 1, 1, '', 0, 2);")
			// Domain cookie (leading dot) -> domain must preserve ".example.com"
			execSQL(db, "INSERT INTO cookies VALUES ('.example.com', 'pref', 'd1', X'', '/', \(creationWebKit), \(futureWebKit), \(creationWebKit), 1, 0, 2, '', 0, 2);")
			// __Host- cookie (no leading dot, secure, path "/") -> domain must be ""
			execSQL(db, "INSERT INTO cookies VALUES ('secure.example.com', '__Host-csrf', 'tok', X'', '/', \(creationWebKit), 0, \(creationWebKit), 1, 1, 2, '', 0, 2);")
			// Expired tombstone (positive WebKit timestamp <= Unix epoch) -> must be skipped, NOT turned into 0 (session)
			execSQL(db, "INSERT INTO cookies VALUES ('stale.example.com', 'dead', 'x', X'', '/', \(creationWebKit), \(preEpochWebKit), \(creationWebKit), 0, 0, 1, '', 0, 1);")
		}

		let mockKeychain = MockKeychainProvider()
		mockKeychain.secretsByService["Chrome Safe Storage"] = "chrome-secret"
		let keyCache = ChromiumKeyCache(provider: mockKeychain)
		defer { keyCache.zeroize() }

		let cookieRes = ChromiumDataImporter.readCookies(in: profileDir, browser: .chrome, keyCache: keyCache)
		guard case let .success(read) = cookieRes else {
			preconditionFailure("Expected cookie read success")
		}
		precondition(read.entries.count == 3, "Expired tombstone cookie must be skipped (expected 3 live cookies, got \(read.entries.count))")
		let hostOnly = read.entries.first(where: { $0.name == "sid" })!
		precondition(hostOnly.domain == "", "Host-only Chromium cookie must pass empty domain, got '\(hostOnly.domain)'")
		let domainCookie = read.entries.first(where: { $0.name == "pref" })!
		precondition(domainCookie.domain == ".example.com", "Domain Chromium cookie must preserve leading dot")
		let __hostCookie = read.entries.first(where: { $0.name == "__Host-csrf" })!
		precondition(__hostCookie.domain == "" && __hostCookie.expiryTimeUS == 0 && __hostCookie.secure && __hostCookie.path == "/")

		// Firefox cookie scoping (host-only vs domain vs __Host-)
		let ffCookies = dir.appendingPathComponent("cookies.sqlite")
		createSQLiteDB(at: ffCookies) { db in
			execSQL(db, "CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, path TEXT, creationTime INTEGER, expiry INTEGER, lastAccessed INTEGER, isSecure INTEGER, isHttpOnly INTEGER, sameSite INTEGER);")
			let futureSec = nowSec + 86_400
			execSQL(db, "INSERT INTO moz_cookies VALUES ('host.example.org', 'a', '1', '/', \(nowSec), \(futureSec), \(nowSec), 1, 0, 1);")
			execSQL(db, "INSERT INTO moz_cookies VALUES ('.example.org', 'b', '2', '/', \(nowSec), \(futureSec), \(nowSec), 1, 0, 1);")
			execSQL(db, "INSERT INTO moz_cookies VALUES ('host.example.org', '__Host-c', '3', '/', \(nowSec), 0, \(nowSec), 1, 1, 2);")
		}
		let ffRead = try! FirefoxImporter.readCookies(cookiesURL: ffCookies)
		precondition(ffRead.count == 3)
		precondition(ffRead.first(where: { $0.name == "a" })!.domain == "", "Firefox host-only cookie must pass empty domain")
		precondition(ffRead.first(where: { $0.name == "b" })!.domain == ".example.org", "Firefox domain cookie must preserve leading dot")
		precondition(ffRead.first(where: { $0.name == "__Host-c" })!.domain == "")

		// Chromium per-visit history transition (LINK=0 vs TYPED=1, ignoring cumulative typed_count on link visits)
		createSQLiteDB(at: profileDir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://mix.example/', 'Mix', 2, 1, 0, \(futureWebKit));")
			// 0x30000000 = CHAIN_START | CHAIN_END | LINK (0)
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(creationWebKit), \(0x30000000));")
			// 0x30000001 = CHAIN_START | CHAIN_END | TYPED (1)
			execSQL(db, "INSERT INTO visits VALUES (2, 1, \(creationWebKit + 1_000_000), \(0x30000001));")
		}
		let histEntries = try! ChromiumDataImporter.readHistory(in: profileDir)
		precondition(histEntries.count == 2)
		precondition(histEntries.first(where: { $0.transition == .link }) != nil)
		precondition(histEntries.first(where: { $0.transition == .typed }) != nil)

		TransitionCapture.transitions.removeAll()
		var api = ImportEngineMockSDK.makeAPI()
		api.profile_import_history = { profile, reqID, entries, count, cb, ctx in
			if let entries {
				for i in 0..<count {
					TransitionCapture.transitions.append(entries[i].transition)
				}
			}
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(count),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}
		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			var gotOK = false
			let st = bridge.importHistory(profile: 1, requestID: 42, entries: histEntries) { res in
				gotOK = res.status == RI_OK && res.importedCount == 2
			}
			precondition(st == RI_OK && gotOK)
			precondition(TransitionCapture.transitions.contains(RI_HISTORY_VISIT_LINK))
			precondition(TransitionCapture.transitions.contains(RI_HISTORY_VISIT_TYPED))
		}
	}

	// MARK: - 15. SDK-Only Secondary Profile, Arc Without Sidebar, .intoNewSpace Retargeting & Rollback

	private final class FailingWorkspaceHost: ImportHostAdapter {
		var existingProfiles: [ProfileRecord]
		var existingSpaces: [SpaceRecord] = []
		var existingItems: [SidebarItemRecord] = []
		let sdkBridge: SDKBridge
		var acquireCalls = 0
		var shouldFailApply: Bool

		init(existingProfiles: [ProfileRecord], sdkBridge: SDKBridge, shouldFailApply: Bool) {
			self.existingProfiles = existingProfiles
			self.sdkBridge = sdkBridge
			self.shouldFailApply = shouldFailApply
		}

		func loadExistingProvenance(sourceBrowser: String) throws -> [ImportProvenanceRecord] { [] }

		func applyImportedWorkspaceBundle(_ bundle: ImportBundle, activateSpaceID: UUID?) throws {
			if shouldFailApply {
				throw WorkspaceStoreError.invalidInput("Simulated SQLite rollback")
			}
			existingProfiles.append(contentsOf: bundle.profiles)
		}

		func acquireBackgroundProfile(_ profileID: UUID, cancellation: ImportCancellationToken) async -> (handle: ri_handle, openedForImport: Bool)? {
			acquireCalls += 1
			return (handle: 777, openedForImport: false)
		}

		func releaseBackgroundProfile(_ profileID: UUID) {}
	}

	static func testSDKOnlySecondaryProfileArcWithoutSidebarNewSpaceAndRollback() {
		let dir = makeTempDir("riarc-sdk-only-profile")
		defer { try? FileManager.default.removeItem(at: dir) }

		// Arc root WITHOUT StorableSidebar.json, containing only secondary Profile 2 History.
		let arcRoot = dir.appendingPathComponent("ArcNoSidebar", isDirectory: true)
		let p2Dir = arcRoot.appendingPathComponent("Profile 2", isDirectory: true)
		try! writeJSON(["profile": ["info_cache": ["Profile 2": ["name": "Work Arc"]]]], to: arcRoot.appendingPathComponent("Local State"))
		let nowWebKit = Int64(Date().timeIntervalSince1970 * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
		createSQLiteDB(at: p2Dir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://arc-sdk-only.example/', 'Arc History', 1, 0, 0, \(nowWebKit));")
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(nowWebKit), 0);")
		}

		let discovered = BrowserDiscovery.discoverArc(rootURL: arcRoot, cancellation: nil)!
		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! ArcImporter.buildBundle(
			from: arcRoot,
			profiles: discovered.profiles,
			selectedCategories: [.history],
			resolver: resolver,
			baseSortOrder: 0
		)
		precondition(bundle.profiles.count == 1 && bundle.profiles[0].name == "Work Arc",
		             "SDK-only Arc import without sidebar JSON must preserve newly created secondary profile")
		precondition(bundle.profilePayloads.count == 1 && bundle.profilePayloads[0].targetProfileID == bundle.profiles[0].id)
		precondition(bundle.profilePayloads[0].history.count == 1)

		// .intoNewSpace without explicit targetProfileID must retarget ALL SDK payloads to the single persisted profile.
		let pA = ProfileRecord(engineKey: "default", name: "Main", sortOrder: 0)
		let pB = ProfileRecord(engineKey: "secondary", name: "Side", sortOrder: 1)
		let spA = SpaceRecord(profileID: pA.id, name: "Space A", sortOrder: 0)
		var multi = ImportBundle()
		multi.profiles = [pA, pB]
		multi.spaces = [spA]
		multi.profilePayloads = [
			ImportProfilePayload(
				sourceProfileKey: "Default",
				sourceProfileDisplayName: "Main",
				targetProfileID: pA.id,
				history: [ImportedHistoryEntry(url: "https://a.example/", visitTimeUS: 1_700_000_000_000_000)]
			),
			ImportProfilePayload(
				sourceProfileKey: "Profile 2",
				sourceProfileDisplayName: "Side",
				targetProfileID: pB.id,
				history: [ImportedHistoryEntry(url: "https://b.example/", visitTimeUS: 1_700_000_000_000_000)]
			)
		]
		let retargeted = ImportDeduplicator.apply(
			bundle: multi,
			browser: .arc,
			mode: .intoNewSpace(name: "Unified"),
			targetProfileID: nil,
			context: ImportDeduplicator.Context()
		).bundle
		precondition(retargeted.profiles.count == 1 && retargeted.profiles[0].id == pA.id)
		precondition(retargeted.profilePayloads.allSatisfy { $0.targetProfileID == pA.id },
		             ".intoNewSpace must retarget all SDK payloads to the single persisted profile")

		// Workspace persistence rollback must abort SDK imports for unpersisted profiles.
		ImportEngineMockSDK.reset()
		var api = ImportEngineMockSDK.makeAPI()
		let engine = ImportEngine(keychainProvider: MockKeychainProvider())
		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			let host = MainActor.assumeIsolated {
				FailingWorkspaceHost(existingProfiles: [], sdkBridge: bridge, shouldFailApply: true)
			}
			let req = ImportRequest(browser: discovered, selectedCategories: [.history])
			var res: ImportResult?
			runAsync {
				res = await engine.execute(request: req, host: host)
			}
			let acquireCount = MainActor.assumeIsolated { host.acquireCalls }
			precondition(acquireCount == 0, "SDK import must not open or write to an unpersisted rolled-back profile")
			precondition(ImportEngineMockSDK.historyBatches.isEmpty, "No SDK history calls allowed after workspace rollback")
			precondition(res != nil && res!.totalFailed > 0 && res!.createdProfileIDs.isEmpty)
			if case .failed? = res?.categoryStatuses[.history] {
				// expected
			} else {
				preconditionFailure("Expected .failed status for rolled-back SDK profile import, got \(String(describing: res?.categoryStatuses[.history]))")
			}
		}
	}

	// MARK: - 16. Bridge Invalidation & In-Flight Continuation Cancellation

	private enum HangingImportMock {
		static var capturedCallback: ri_import_callback?
		static var capturedContext: UnsafeMutableRawPointer?
		static var capturedRequestID: UInt64 = 0
		static var submittedInFlight = false
		static var cancelToken: ImportCancellationToken?
	}

	static func testBridgeInvalidationAndInFlightCancellation() {
		HangingImportMock.capturedCallback = nil
		HangingImportMock.capturedContext = nil
		HangingImportMock.capturedRequestID = 0

		var api = ImportEngineMockSDK.makeAPI()
		api.profile_import_history = { _, reqID, _, _, cb, ctx in
			HangingImportMock.capturedCallback = cb
			HangingImportMock.capturedContext = ctx
			HangingImportMock.capturedRequestID = reqID
			return RI_OK // Intentionally never fires callback synchronously or asynchronously!
		}

		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			var completionCount = 0
			var lastStatus: ri_status?
			let entries = [ImportedHistoryEntry(url: "https://hang.example/", visitTimeUS: 1_700_000_000_000_000)]

			let st = bridge.importHistory(profile: 10, requestID: 99, entries: entries) { res in
				completionCount += 1
				lastStatus = res.status
			}
			precondition(st == RI_OK && bridge.hasPendingImports)

			// Invalidating the bridge must resolve every pending import continuation with RI_CANCELLED once.
			bridge.invalidate()
			precondition(!bridge.hasPendingImports)
			precondition(completionCount == 1 && lastStatus == RI_CANCELLED)

			// Late callback firing after invalidation must be a harmless no-op (no double completion).
			var lateResult = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: 10,
				request_id: 99,
				status: RI_OK,
				imported_count: 1,
				skipped_count: 0,
				failed_count: 0
			)
			HangingImportMock.capturedCallback?(HangingImportMock.capturedContext, &lateResult)
			precondition(completionCount == 1, "Late SDK callback after invalidate must not double-resolve")

			// New imports after invalidation must reject immediately with RI_NOT_READY.
			let postSt = bridge.importHistory(profile: 10, requestID: 100, entries: entries) { _ in
				completionCount += 1
			}
			precondition(postSt == RI_NOT_READY && completionCount == 1)
		}

		// Prompt in-flight chunk cancellation via ImportCancellationToken inside ImportEngine.execute.
		let dir = makeTempDir("riarc-inflight-cancel")
		defer { try? FileManager.default.removeItem(at: dir) }
		let profileDir = dir.appendingPathComponent("Default", isDirectory: true)
		let nowWebKit = Int64(Date().timeIntervalSince1970 * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
		createSQLiteDB(at: profileDir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://inflight.example/', 'Inflight', 1, 0, 0, \(nowWebKit));")
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(nowWebKit), 0);")
		}
		let chrome = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: dir, displayName: "Google Chrome", cancellation: nil)!
		let engine = ImportEngine(keychainProvider: MockKeychainProvider())
		let cancelToken = ImportCancellationToken()
		HangingImportMock.submittedInFlight = false
		HangingImportMock.cancelToken = cancelToken
		var hangAPI = ImportEngineMockSDK.makeAPI()
		hangAPI.profile_import_history = { _, _, _, _, _, _ in
			HangingImportMock.submittedInFlight = true
			let token = HangingImportMock.cancelToken
			DispatchQueue.global().async {
				token?.cancel()
			}
			return RI_OK // Never calls callback; must resolve promptly via cancelToken.cancel()
		}

		withUnsafePointer(to: &hangAPI) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			let host = MainActor.assumeIsolated {
				FailingWorkspaceHost(existingProfiles: [], sdkBridge: bridge, shouldFailApply: false)
			}
			var res: ImportResult?
			runAsync {
				res = await engine.execute(request: ImportRequest(browser: chrome, selectedCategories: [.history]), host: host, cancellation: cancelToken)
			}
			precondition(HangingImportMock.submittedInFlight, "Chunk should have been submitted before cancellation")
			precondition(res?.cancelled == true, "In-flight hanging chunk must cancel promptly")
			precondition(!bridge.hasPendingImports, "Pending import must be cleaned up on cancellation")
		}
	}

	// MARK: - 17. Autofill-Only Encrypted Payment Card Keychain Request & Notice

	static func testAutofillOnlyEncryptedCardKeychainRequestAndNotice() {
		let dir = makeTempDir("riarc-autofill-keychain")
		defer { try? FileManager.default.removeItem(at: dir) }

		let pDir = dir.appendingPathComponent("Default", isDirectory: true)
		let encCard = encryptChromiumV10(Array("4111222233334444".utf8), password: "chrome-card-secret")
		createSQLiteDB(at: pDir.appendingPathComponent("Web Data")) { db in
			execSQL(db, "CREATE TABLE credit_cards (name_on_card TEXT, expiration_month INTEGER, expiration_year INTEGER, card_number_encrypted BLOB, nickname TEXT);")
			bindBlobAndRun(db, sql: "INSERT INTO credit_cards VALUES ('Grace Hopper', 10, 2030, ?, 'Corp');", blobs: [encCard])
		}

		let chrome = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: dir, displayName: "Google Chrome", cancellation: nil)!
		let mockKeychain = MockKeychainProvider()
		mockKeychain.secretsByService["Chrome Safe Storage"] = "chrome-card-secret"
		let engine = ImportEngine(keychainProvider: mockKeychain)
		let autofillOnlyReq = ImportRequest(browser: chrome, selectedCategories: [.autofill])

		// Preview must NOT hit Keychain, yet must report requiresKeychainAuthorization = true.
		var preview: ImportPreviewSummary?
		runAsync {
			preview = try? await engine.preview(request: autofillOnlyReq)
		}
		precondition(mockKeychain.callCountsByService.isEmpty, "Preview must never touch Keychain")
		precondition(preview?.requiresKeychainAuthorization == true,
		             "Autofill-only preview with encrypted cards must report requiresKeychainAuthorization = true")

		// Execute with Autofill-only MUST request Keychain and decrypt the payment card.
		ImportEngineMockSDK.reset()
		var api = ImportEngineMockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			let host = MainActor.assumeIsolated {
				FailingWorkspaceHost(existingProfiles: [], sdkBridge: bridge, shouldFailApply: false)
			}
			var res: ImportResult?
			runAsync {
				res = await engine.execute(request: autofillOnlyReq, host: host)
			}
			precondition(mockKeychain.callCountsByService["Chrome Safe Storage"] == 1,
			             "Autofill-only execute with encrypted cards must request Keychain once")
			precondition(res?.counts.autofillCards == 1)
			let importedDigits = ImportEngineMockSDK.autofillBatches.flatMap { $0 }.map(\.cardDigits)
			precondition(importedDigits == ["4111222233334444"])
		}
	}

	// MARK: - 18. Topological Folder Deduplication & In-Batch Archive Deduplication

	static func testTopologicalFolderDedupAndInBatchArchiveDedup() {
		let profile = ProfileRecord(engineKey: "default", name: "Default")
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let existingParent = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Parent")
		let existingChild = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: existingParent.id, section: .pinned, kind: .folder, title: "Child")

		// Incoming bundle deliberately places CHILD folder BEFORE PARENT folder!
		let inParent = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Parent")
		let inChild = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: inParent.id, section: .pinned, kind: .folder, title: "Child")
		let inTab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: inChild.id, section: .pinned, kind: .tab, title: "Deep Tab", anchorURL: "https://deep.example/")

		let arch1 = ArchiveRecord(profileID: profile.id, spaceID: space.id, url: "https://dup-arch.example/page/", title: "Arch 1", reason: .autoArchived, originalSection: .today)
		let arch2 = ArchiveRecord(profileID: profile.id, spaceID: space.id, url: "https://dup-arch.example/page#section", title: "Arch 2", reason: .autoArchived, originalSection: .today)

		var raw = ImportBundle()
		raw.spaces = [space]
		raw.items = [inChild, inParent, inTab] // child before parent!
		raw.archives = [arch1, arch2]

		let context = ImportDeduplicator.Context(
			existingProfiles: [profile],
			existingSpaces: [space],
			existingItems: [existingParent, existingChild],
			existingProvenance: [],
			baseSpaceSortOrder: 1
		)
		let dedup = ImportDeduplicator.apply(bundle: raw, browser: .chrome, mode: .mergeSkipDuplicates, targetProfileID: profile.id, context: context)
		precondition(dedup.bundle.items.filter { $0.kind == .folder }.isEmpty,
		             "Child-before-parent folders must be topologically sorted and deduplicated into existing folders")
		let survivingTab = dedup.bundle.items.first(where: { $0.kind == .tab })!
		precondition(survivingTab.parentFolderID == existingChild.id,
		             "Tab inside deduplicated nested folder must reparent to existing child folder")
		precondition(dedup.bundle.archives.count == 1,
		             "Duplicate archived tabs within the same import batch must be deduplicated")
	}

	// MARK: - 19. Non-Recursive Large Favicon Batch (> 1,000 Entries)

	private enum FaviconBatchVerify {
		static var expectedCount = 0
		static var receivedCount = 0
		static var lastByteMatches = false
	}

	static func testLargeFaviconBatchNonRecursive() {
		let count = 1_500
		let entries = (0..<count).map { i in
			ImportedFaviconEntry(
				pageURL: "https://fav\(i).example/",
				iconURL: "https://fav\(i).example/favicon.ico",
				imageBytes: Data([UInt8(i & 0xFF), 0x50, 0x4E, 0x47])
			)
		}

		FaviconBatchVerify.expectedCount = count
		FaviconBatchVerify.receivedCount = 0
		FaviconBatchVerify.lastByteMatches = false
		var api = ImportEngineMockSDK.makeAPI()
		api.profile_import_favicons = { profile, reqID, cEntries, entryCount, cb, ctx in
			FaviconBatchVerify.receivedCount = entryCount
			if let cEntries, entryCount > 0 {
				let last = cEntries[entryCount - 1]
				if let bytes = last.image_bytes, last.image_bytes_size == 4 {
					FaviconBatchVerify.lastByteMatches = bytes[0] == UInt8((FaviconBatchVerify.expectedCount - 1) & 0xFF) && bytes[3] == 0x47
				}
			}
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: UInt32(entryCount),
				skipped_count: 0,
				failed_count: 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			var gotResult: SDKImportBatchResult?
			let st = bridge.importFavicons(profile: 1, requestID: 7, entries: entries) { res in
				gotResult = res
			}
			precondition(st == RI_OK)
			precondition(gotResult?.importedCount == count)
			precondition(FaviconBatchVerify.receivedCount == count && FaviconBatchVerify.lastByteMatches)
		}
	}

	// MARK: - 20. Multi-Profile Failure Status Preservation & Accurate Autofill SDK Result Tally

	private enum MultiProfileAutofillMock {
		static var historyCallIndex = 0
	}

	static func testMultiProfileFailurePreservationAndAutofillSDKTally() {
		let dir = makeTempDir("riarc-multi-profile-merge")
		defer { try? FileManager.default.removeItem(at: dir) }

		let nowWebKit = Int64(Date().timeIntervalSince1970 * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
		for name in ["Default", "Profile 1"] {
			let pDir = dir.appendingPathComponent(name, isDirectory: true)
			createSQLiteDB(at: pDir.appendingPathComponent("History")) { db in
				execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
				execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
				execSQL(db, "INSERT INTO urls VALUES (1, 'https://\(name.replacingOccurrences(of: " ", with: "")).example/', '\(name)', 1, 0, 0, \(nowWebKit));")
				execSQL(db, "INSERT INTO visits VALUES (1, 1, \(nowWebKit), 0);")
			}
		}
		let dDir = dir.appendingPathComponent("Default", isDirectory: true)
		createSQLiteDB(at: dDir.appendingPathComponent("Web Data")) { db in
			execSQL(db, "CREATE TABLE addresses (guid TEXT PRIMARY KEY);")
			execSQL(db, "CREATE TABLE address_type_tokens (guid TEXT, type INTEGER, value TEXT);")
			execSQL(db, "INSERT INTO addresses VALUES ('a1'), ('a2');")
			execSQL(db, "INSERT INTO address_type_tokens VALUES ('a1', 7, 'Alice'), ('a2', 7, 'Bob');")
			execSQL(db, "CREATE TABLE credit_cards (name_on_card TEXT, expiration_month INTEGER, expiration_year INTEGER, card_number_encrypted BLOB, nickname TEXT);")
			bindBlobAndRun(db, sql: "INSERT INTO credit_cards VALUES ('Alice', 1, 2030, ?, 'C1');", blobs: [Data("4111111111111111".utf8)])
			bindBlobAndRun(db, sql: "INSERT INTO credit_cards VALUES ('Bob', 2, 2030, ?, 'C2');", blobs: [Data("4222222222222222".utf8)])
		}

		let chrome = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: dir, displayName: "Google Chrome", cancellation: nil)!
		precondition(chrome.profiles.count == 2)

		MultiProfileAutofillMock.historyCallIndex = 0
		var api = ImportEngineMockSDK.makeAPI()
		api.profile_import_history = { profile, reqID, _, count, cb, ctx in
			defer { MultiProfileAutofillMock.historyCallIndex += 1 }
			// First profile fails completely; second profile succeeds.
			let status = MultiProfileAutofillMock.historyCallIndex == 0 ? RI_FAILED : RI_OK
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: status,
				imported_count: status == RI_OK ? UInt32(count) : 0,
				skipped_count: 0,
				failed_count: status == RI_OK ? 0 : UInt32(count)
			)
			cb?(ctx, &res)
			return RI_OK
		}
		api.profile_import_autofill = { profile, reqID, addrs, addrCount, cards, cardCount, cb, ctx in
			// Simulate SDK importing only 1 of 2 addresses (1 skipped) and 0 of 2 cards (2 failed).
			var res = ri_import_result(
				struct_size: UInt32(MemoryLayout<ri_import_result>.size),
				profile: profile,
				request_id: reqID,
				status: RI_OK,
				imported_count: addrCount > 0 ? 1 : 0,
				skipped_count: addrCount > 0 ? 1 : 0,
				failed_count: cardCount > 0 ? UInt32(cardCount) : 0
			)
			cb?(ctx, &res)
			return RI_OK
		}

		let engine = ImportEngine(keychainProvider: MockKeychainProvider())
		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)
			defer { bridge.invalidate() }
			let host = MainActor.assumeIsolated {
				FailingWorkspaceHost(existingProfiles: [], sdkBridge: bridge, shouldFailApply: false)
			}
			var res: ImportResult?
			runAsync {
				res = await engine.execute(request: ImportRequest(browser: chrome, selectedCategories: [.history, .autofill]), host: host)
			}
			guard let res else { preconditionFailure("Expected import result") }
			if case .failed? = res.categoryStatuses[.history] {
				// expected: profile 1 failure must NOT be overwritten by profile 2 success
			} else {
				preconditionFailure("Earlier profile .failed status must be preserved across multi-profile merge, got \(String(describing: res.categoryStatuses[.history]))")
			}
			precondition(res.counts.autofillAddresses == 1, "Expected SDK-returned 1 address imported, got \(res.counts.autofillAddresses)")
			precondition(res.counts.autofillCards == 0, "Expected SDK-returned 0 cards imported, got \(res.counts.autofillCards)")
			precondition(res.totalFailed >= 3, "Expected >= 3 failed items (1 history + 2 cards), got \(res.totalFailed)")
		}
	}

	// MARK: - 21. Safari Archive Empty Raw-Deflate & Aggregate Uncompressed Cap

	static func testSafariArchiveEmptyDeflateAndAggregateCap() {
		// RFC 1951 canonical empty raw-deflate stream: [0x03, 0x00].
		var zip = Data()
		let name = Data("empty.txt".utf8)
		let emptyRawDeflate = Data([0x03, 0x00])
		func appendU16(_ v: UInt16) { zip.append(UInt8(v & 0xFF)); zip.append(UInt8((v >> 8) & 0xFF)) }
		func appendU32(_ v: UInt32) {
			zip.append(UInt8(v & 0xFF)); zip.append(UInt8((v >> 8) & 0xFF))
			zip.append(UInt8((v >> 16) & 0xFF)); zip.append(UInt8((v >> 24) & 0xFF))
		}
		appendU32(0x04034b50); appendU16(20); appendU16(0); appendU16(8); appendU16(0); appendU16(0); appendU32(0)
		appendU32(UInt32(emptyRawDeflate.count)); appendU32(0); appendU16(UInt16(name.count)); appendU16(0)
		zip.append(name); zip.append(emptyRawDeflate)
		let cdOffset = UInt32(zip.count)
		appendU32(0x02014b50); appendU16(20); appendU16(20); appendU16(0); appendU16(8); appendU16(0); appendU16(0); appendU32(0)
		appendU32(UInt32(emptyRawDeflate.count)); appendU32(0); appendU16(UInt16(name.count)); appendU16(0); appendU16(0); appendU16(0); appendU16(0); appendU32(0); appendU32(0)
		zip.append(name)
		let cdSize = UInt32(zip.count) - cdOffset
		appendU32(0x06054b50); appendU16(0); appendU16(0); appendU16(1); appendU16(1); appendU32(cdSize); appendU32(cdOffset); appendU16(0)

		let extracted = try! SafariArchiveReader.readAllEntries(from: zip)
		precondition(extracted["empty.txt"] == Data(), "Valid empty raw-deflate stream must decompress to empty Data")

		// Enforce aggregate uncompressed size cap across multiple entries.
		let twoEntryZip = buildTestZip(entries: [
			("a.txt", Data(repeating: 0x41, count: 600), true),
			("b.txt", Data(repeating: 0x42, count: 600), true)
		])
		do {
			_ = try SafariArchiveReader.readAllEntries(from: twoEntryZip, maxTotalUncompressedBytes: 1_000)
			preconditionFailure("Aggregate uncompressed cap must reject archive totaling 1200 > 1000 bytes")
		} catch SafariArchiveError.archiveTooLarge(1_000) {
			// expected
		} catch {
			preconditionFailure("Expected SafariArchiveError.archiveTooLarge(1000), got \(error)")
		}
	}

	// MARK: - 22. Firefox .spacesAndTabs Bookmark Selection & No Bogus Form History Synthesis

	static func testFirefoxSpacesAndTabsAndNoFormHistorySynthesis() {
		let root = makeTempDir("riarc-ff-spaces")
		defer { try? FileManager.default.removeItem(at: root) }

		let pDir = root.appendingPathComponent("Profiles/main", isDirectory: true)
		let visitUS = Int64(Date().timeIntervalSince1970 * 1_000_000)
		createSQLiteDB(at: pDir.appendingPathComponent("places.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, hidden INTEGER, last_visit_date INTEGER);")
			execSQL(db, "CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, dateAdded INTEGER, lastModified INTEGER);")
			execSQL(db, "INSERT INTO moz_places VALUES (1, 'https://ff-sp.example/', 'FF', 1, 0, 0, \(visitUS));")
			execSQL(db, "INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 0), (3, 2, NULL, 1, 0, 'toolbar', 0, 0), (10, 1, 1, 3, 0, 'FF', \(visitUS), \(visitUS));")
		}
		createSQLiteDB(at: pDir.appendingPathComponent("formhistory.sqlite")) { db in
			execSQL(db, "CREATE TABLE moz_formhistory (fieldname TEXT, value TEXT, timesUsed INTEGER, lastUsed INTEGER);")
			execSQL(db, "INSERT INTO moz_formhistory VALUES ('email', 'a@b.com', 10, \(visitUS)), ('city', 'Paris', 9, \(visitUS));")
		}
		try! "[Profile0]\nName=Main\nIsRelative=1\nPath=Profiles/main\nDefault=1\n"
			.write(to: root.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)

		let discovered = BrowserDiscovery.discoverFirefox(rootURL: root, cancellation: nil)!
		precondition(!discovered.profiles[0].availableCategories.contains(.autofill),
		             "formhistory.sqlite alone must not advertise structured Autofill import")

		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! FirefoxImporter.buildBundle(
			from: discovered.profiles,
			selectedCategories: [.spacesAndTabs],
			resolver: resolver,
			baseSortOrder: 0
		)
		precondition(bundle.items.contains(where: { $0.anchorURL == "https://ff-sp.example/" }),
		             "Selecting .spacesAndTabs must read Firefox bookmarks")
		precondition(FirefoxImporter.readAutofill(in: pDir).addresses.isEmpty)

		// Structured autofill-profiles.json IS imported cleanly.
		try! writeJSON([
			"addresses": [["name": "Ada", "email": "ada@example.org", "address-level2": "London"]]
		], to: pDir.appendingPathComponent("autofill-profiles.json"))
		let structured = FirefoxImporter.readAutofill(in: pDir)
		precondition(structured.addresses.count == 1 && structured.addresses[0].fullName == "Ada")
	}

	// MARK: - 23. Strict Chrome Web Store Extension Update URL Validation

	static func testExtensionUpdateURLStrictValidation() {
		let dir = makeTempDir("riarc-ext-urls")
		defer { try? FileManager.default.removeItem(at: dir) }

		let validID = String(repeating: "a", count: 32)
		let httpID = String(repeating: "b", count: 32)
		let spoofHostID = String(repeating: "c", count: 32)
		let portID = String(repeating: "d", count: 32)
		let userInfoID = String(repeating: "e", count: 32)
		let customID = String(repeating: "f", count: 32)

		try! writeJSON([
			"extensions": [
				"settings": [
					validID: ["from_webstore": true, "manifest": ["name": "Valid", "update_url": "https://clients2.google.com/service/update2/crx"]],
					httpID: ["from_webstore": false, "manifest": ["name": "HTTP", "update_url": "http://clients2.google.com/service/update2/crx"]],
					spoofHostID: ["from_webstore": false, "manifest": ["name": "Spoof", "update_url": "https://evil.example/?u=clients2.google.com/service/update2/crx"]],
					portID: ["from_webstore": false, "manifest": ["name": "Port", "update_url": "https://clients2.google.com:8443/service/update2/crx"]],
					userInfoID: ["from_webstore": false, "manifest": ["name": "User", "update_url": "https://user@clients2.google.com/service/update2/crx"]],
					customID: ["from_webstore": false, "manifest": ["name": "Custom", "update_url": "https://extensions.example/update.xml"]]
				]
			]
		], to: dir.appendingPathComponent("Preferences"))

		let exts = ChromiumDataImporter.readExtensions(in: dir)
		precondition(exts.count == 1 && exts[0].extensionID == validID,
		             "Only exact HTTPS Chrome Web Store update URL may pass client parsing, got \(exts.map(\.extensionID))")
	}

	// MARK: - 24. SQLite Snapshot 0o700 Permissions & Non-Swallowed Cancellation / Read Errors

	static func testSQLiteSnapshotPermissionsAndErrorPropagation() {
		let dir = makeTempDir("riarc-snapshot-perm")
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbURL = dir.appendingPathComponent("perm.sqlite")
		createSQLiteDB(at: dbURL) { db in
			execSQL(db, "CREATE TABLE t (x INTEGER); INSERT INTO t VALUES (1);")
		}
		try! SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
			let attrs = try! FileManager.default.attributesOfItem(atPath: reader.snapshotDirectoryURL.path)
			let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
			precondition(perms == 0o700, "Snapshot temp dir must have owner-only 0o700 permissions, got \(String(perms, radix: 8))")
		}

		// Corrupt History SQLite file must produce a failure/warning instead of a silent empty array in ArcImporter.
		let corruptProfileDir = dir.appendingPathComponent("Default", isDirectory: true)
		try! FileManager.default.createDirectory(at: corruptProfileDir, withIntermediateDirectories: true)
		try! Data("NOT A SQLITE DATABASE".utf8).write(to: corruptProfileDir.appendingPathComponent("History"))
		let fakeProfile = DiscoveredBrowserProfile(
			sourceBrowser: .chrome,
			sourceKey: "Default",
			directoryBasename: "Default",
			displayName: "Default",
			profileDirectoryURL: corruptProfileDir,
			userDataRootURL: dir,
			availableCategories: [.history],
			isDefault: true
		)
		let payload = try! ArcImporter.readChromiumSDKPayload(
			for: fakeProfile,
			targetProfileID: UUID(),
			browser: .chrome,
			selectedCategories: [.history],
			keyCache: nil,
			allowKeychain: false,
			cancellation: nil
		)
		if case .failed? = payload.categoryFailures[.history] {
			// expected
		} else {
			preconditionFailure("Corrupt History DB must record .failed category status, got \(String(describing: payload.categoryFailures[.history]))")
		}
		precondition(!payload.warnings.isEmpty, "Corrupt History DB must record warning message")

		// Cancellation must be rethrown (not swallowed as empty array).
		let cancelled = ImportCancellationToken()
		cancelled.cancel()
		do {
			_ = try ArcImporter.readChromiumSDKPayload(
				for: fakeProfile,
				targetProfileID: UUID(),
				browser: .chrome,
				selectedCategories: [.history],
				keyCache: nil,
				allowKeychain: false,
				cancellation: cancelled
			)
			preconditionFailure("Cancelled read must rethrow CancellationError")
		} catch is CancellationError {
			// expected
		} catch {
			preconditionFailure("Expected CancellationError, got \(error)")
		}
	}

	// MARK: - 25. Real macOS Arc Split Layout, Archive source.space._0, and splitView itemWidthFactors

	static func testRealMacOSArcSplitLayoutAndArchiveSplitSchema() {
		let home = makeTempDir("riarc-arc-split-layout")
		defer { try? FileManager.default.removeItem(at: home) }

		let arcRoot = home.appendingPathComponent("Library/Application Support/Arc", isDirectory: true)
		let arcUserData = arcRoot.appendingPathComponent("User Data", isDirectory: true)
		let defaultDir = arcUserData.appendingPathComponent("Default", isDirectory: true)
		let profile2Dir = arcUserData.appendingPathComponent("Profile 2", isDirectory: true)
		try! FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
		try! FileManager.default.createDirectory(at: profile2Dir, withIntermediateDirectories: true)

		try! writeJSON(
			["profile": ["info_cache": ["Default": ["name": "Personal Arc"], "Profile 2": ["name": "Work Arc"]]]],
			to: arcUserData.appendingPathComponent("Local State")
		)
		try! writeJSON(["roots": ["bookmark_bar": ["children": []]]], to: defaultDir.appendingPathComponent("Bookmarks"))
		let nowWebKit = Int64(Date().timeIntervalSince1970 * 1_000_000) + ImportTimeConverter.webkitToUnixEpochMicros
		createSQLiteDB(at: defaultDir.appendingPathComponent("History")) { db in
			execSQL(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, hidden INTEGER, last_visit_time INTEGER);")
			execSQL(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);")
			execSQL(db, "INSERT INTO urls VALUES (1, 'https://history.example/', 'History Page', 1, 0, 0, \(nowWebKit));")
			execSQL(db, "INSERT INTO visits VALUES (1, 1, \(nowWebKit), 0);")
		}

		let sidebar: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [String: Any]()],
					[
						"topAppsContainerIDs": [["default": true], "top-def"],
						"spaces": [
							"sp-1",
							[
								"id": "sp-1",
								"title": "Main",
								"profile": ["default": true],
								"containerIDs": ["pinned", "pin-1", "unpinned", "unpin-1"]
							],
							"sp-2",
							[
								"id": "sp-2",
								"title": "Work",
								"profile": ["custom": ["_0": ["directoryBasename": "Profile 2"]]],
								"containerIDs": ["pinned", "pin-2", "unpinned", "unpin-2"]
							]
						],
						"items": [
							"top-def",
							["id": "top-def", "childrenIds": ["fav-1"], "data": ["itemContainer": [String: Any]()]],
							"fav-1",
							["id": "fav-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://fav.example/", "savedTitle": "Fav"]]],
							"pin-1",
							["id": "pin-1", "childrenIds": ["sv-1"], "data": ["itemContainer": [String: Any]()]],
							"sv-1",
							[
								"id": "sv-1",
								"childrenIds": ["sv-a", "sv-b"],
								"data": [
									"splitView": [
										"layoutOrientation": "vertical",
										"itemWidthFactors": ["sv-b", 0.7, "sv-a", 0.3]
									]
								]
							],
							"sv-a",
							["id": "sv-a", "childrenIds": [], "data": ["tab": ["savedURL": "https://a.example/", "savedTitle": "A"]]],
							"sv-b",
							["id": "sv-b", "childrenIds": [], "data": ["tab": ["savedURL": "https://b.example/", "savedTitle": "B"]]],
							"unpin-1",
							["id": "unpin-1", "childrenIds": ["t-1"], "data": ["itemContainer": [String: Any]()]],
							"t-1",
							["id": "t-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://today.example/", "savedTitle": "Today"]]],
							"pin-2",
							["id": "pin-2", "childrenIds": ["p-2"], "data": ["itemContainer": [String: Any]()]],
							"p-2",
							["id": "p-2", "childrenIds": [], "data": ["tab": ["savedURL": "https://work.example/", "savedTitle": "Work Tab"]]],
							"unpin-2",
							["id": "unpin-2", "childrenIds": [], "data": ["itemContainer": [String: Any]()]]
						]
					]
				]
			]
		]
		try! writeJSON(sidebar, to: arcRoot.appendingPathComponent("StorableSidebar.json"))

		let archive: [String: Any] = [
			"version": 1,
			"items": [
				"arch-1",
				[
					"archivedAt": 800000000.0,
					"reason": "manual",
					"source": ["space": ["_0": "sp-1"]],
					"sidebarItem": [
						"id": "arch-1",
						"data": ["tab": ["savedURL": "https://archived.example/", "savedTitle": "Archived Item"]]
					]
				]
			]
		]
		try! writeJSON(archive, to: arcRoot.appendingPathComponent("StorableArchiveItems.json"))

		let discovered = BrowserDiscovery.discoverInstalledBrowsers(homeDirectory: home)
		guard let arc = discovered.first(where: { $0.kind == .arc }) else {
			preconditionFailure("Expected Arc to be discovered at ~/Library/Application Support/Arc")
		}
		precondition(arc.rootURL.standardizedFileURL == arcRoot.standardizedFileURL)
		let defaultProfile = arc.profiles.first(where: { $0.directoryBasename == "Default" })!
		precondition(defaultProfile.displayName == "Personal Arc")
		precondition(defaultProfile.availableCategories.contains(.spacesAndTabs))
		precondition(defaultProfile.availableCategories.contains(.archivedTabs))
		precondition(defaultProfile.availableCategories.contains(.history))

		// Selecting Arc/User Data directly as a custom folder must still locate parent StorableSidebar.json.
		let viaUserData = BrowserDiscovery.discoverCustomSource(at: arcUserData)
		precondition(viaUserData.kind == .arc)
		precondition(viaUserData.rootURL.standardizedFileURL == arcRoot.standardizedFileURL)
		precondition(viaUserData.availableCategories.contains(.spacesAndTabs))

		let resolver = ProfileImportResolver(existingProfileKeys: [], existingProfiles: [])
		let bundle = try! ArcImporter.buildBundle(
			from: arc.rootURL,
			profiles: arc.profiles,
			selectedCategories: [.spacesAndTabs, .favorites, .pinnedTabs, .folders, .todayTabs, .splitViews, .archivedTabs, .history],
			resolver: resolver,
			baseSortOrder: 0
		)
		precondition(bundle.spaces.count == 2)
		precondition(bundle.profiles.contains(where: { $0.name == "Personal Arc" }))
		precondition(bundle.profiles.contains(where: { $0.name == "Work Arc" }))
		precondition(bundle.splitGroups.count == 1)
		precondition(bundle.splitGroups[0].orientation == .vertical)
		// Ratios must align with child order [sv-a, sv-b] => [0.3, 0.7] even though itemWidthFactors listed sv-b first.
		precondition(abs(bundle.splitGroups[0].ratios[0] - 0.3) < 0.01)
		precondition(abs(bundle.splitGroups[0].ratios[1] - 0.7) < 0.01)

		precondition(bundle.archives.count == 1)
		let mainSpaceID = bundle.spaces.first(where: { $0.name == "Main" })!.id
		precondition(bundle.archives[0].spaceID == mainSpaceID, "Archive source.space._0 must map to imported spaceID")
		precondition(bundle.archives[0].reason == .closed, "Archive reason 'manual' must map to .closed")
		precondition(bundle.profilePayloads.first(where: { $0.sourceProfileKey == "default" })?.history.count == 1)
	}

	// MARK: - 26. Permission-Denied Chrome/Firefox/Arc Surface .fullDiskAccessRequired

	static func testBlockedChromiumAndFirefoxSurfacePermissionRequired() {
		guard geteuid() != 0 else { return }
		let root = makeTempDir("riarc-blocked-browsers")
		let chromeDir = root.appendingPathComponent("Chrome", isDirectory: true)
		let firefoxDir = root.appendingPathComponent("Firefox", isDirectory: true)
		let arcDir = root.appendingPathComponent("Arc", isDirectory: true)
		for dir in [chromeDir, firefoxDir, arcDir] {
			try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
			try! FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
		}
		defer {
			for dir in [chromeDir, firefoxDir, arcDir] {
				try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
			}
			try? FileManager.default.removeItem(at: root)
		}

		let chrome = BrowserDiscovery.discoverChromiumFamily(kind: .chrome, rootURL: chromeDir, displayName: "Google Chrome", cancellation: nil)
		precondition(chrome?.accessStatus == .fullDiskAccessRequired, "Unreadable Chrome directory must surface .fullDiskAccessRequired")

		let firefox = BrowserDiscovery.discoverFirefox(rootURL: firefoxDir, cancellation: nil)
		precondition(firefox?.accessStatus == .fullDiskAccessRequired, "Unreadable Firefox directory must surface .fullDiskAccessRequired")

		let arc = BrowserDiscovery.discoverArc(rootURL: arcDir, cancellation: nil)
		precondition(arc?.accessStatus == .fullDiskAccessRequired, "Unreadable Arc directory must surface .fullDiskAccessRequired")
	}

	// MARK: - 27. Merge Mode Respects Explicit Target Profile & Guards Dangling Archive SpaceID

	static func testMergeModeRespectsTargetProfileAndDanglingArchiveSpace() {
		let targetProfile = ProfileRecord(engineKey: "default", name: "My Profile", sortOrder: 0)
		let otherProfile = ProfileRecord(engineKey: "Profile-2", name: "Secondary", sortOrder: 1)
		let importedSpace = SpaceRecord(profileID: otherProfile.id, name: "Work", sortOrder: 0)
		let importedTab = SidebarItemRecord(
			profileID: otherProfile.id,
			spaceID: importedSpace.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/",
			sortOrder: 0
		)
		let danglingArchive = ArchiveRecord(
			profileID: otherProfile.id,
			spaceID: UUID(),
			url: "https://old.example/",
			title: "Old",
			reason: .autoArchived,
			originalSection: .today
		)
		var bundle = ImportBundle()
		bundle.profiles = [otherProfile]
		bundle.spaces = [importedSpace]
		bundle.items = [importedTab]
		bundle.archives = [danglingArchive]
		bundle.profilePayloads = [
			ImportProfilePayload(
				sourceProfileKey: "Profile 2",
				sourceProfileDisplayName: "Secondary",
				targetProfileID: otherProfile.id,
				history: [ImportedHistoryEntry(url: "https://hist.example/", visitTimeUS: 1_700_000_000_000_000)]
			)
		]

		let dedup = ImportDeduplicator.apply(
			bundle: bundle,
			browser: .arc,
			mode: .mergeSkipDuplicates,
			targetProfileID: targetProfile.id,
			context: ImportDeduplicator.Context(existingProfiles: [targetProfile])
		)
		precondition(dedup.bundle.profiles.isEmpty, "Existing target profile must not be duplicated")
		precondition(dedup.bundle.spaces.allSatisfy { $0.profileID == targetProfile.id })
		precondition(dedup.bundle.items.allSatisfy { $0.profileID == targetProfile.id })
		precondition(dedup.bundle.archives.allSatisfy { $0.profileID == targetProfile.id })
		precondition(dedup.bundle.archives[0].spaceID == nil, "Dangling archive spaceID must be cleared to prevent FK rollback")
		precondition(dedup.bundle.profilePayloads.allSatisfy { $0.targetProfileID == targetProfile.id })
		precondition(dedup.bundle.activeSpaceID == importedSpace.id, "activeSpaceID must fall back to first kept space")

		// Passing an explicit targetProfileID not yet in existingProfiles must preserve the profile record for persistence.
		let newTargetID = UUID()
		let dedupNewTarget = ImportDeduplicator.apply(
			bundle: bundle,
			browser: .arc,
			mode: .mergeSkipDuplicates,
			targetProfileID: newTargetID,
			context: ImportDeduplicator.Context(existingProfiles: [])
		)
		precondition(dedupNewTarget.bundle.profiles.count == 1 && dedupNewTarget.bundle.profiles[0].id == newTargetID,
		             "Synthesized target profile record must be kept when targetProfileID is not yet in existingProfiles")
		precondition(dedupNewTarget.bundle.spaces.allSatisfy { $0.profileID == newTargetID })
		precondition(dedupNewTarget.bundle.profilePayloads.allSatisfy { $0.targetProfileID == newTargetID })

		let dedupNewSpace = ImportDeduplicator.apply(
			bundle: bundle,
			browser: .arc,
			mode: .intoNewSpace(name: "Fresh"),
			targetProfileID: newTargetID,
			context: ImportDeduplicator.Context(existingProfiles: [])
		)
		precondition(dedupNewSpace.bundle.profiles.count == 1 && dedupNewSpace.bundle.profiles[0].id == newTargetID,
		             ".intoNewSpace must keep synthesized target profile record when targetProfileID is not yet in existingProfiles")
	}

	// MARK: - 28. Coordinator Import Switches Active Space/Profile & Refreshes Sidebar/Archives

	static func testCoordinatorImportSwitchesSpaceAndRefreshesSidebarAndArchives() {
		let temp = makeTempDir("riarc-coord-import-visible")
		defer { try? FileManager.default.removeItem(at: temp) }

		let store = try! WorkspaceStore(databaseURL: temp.appendingPathComponent("workspace.db"))
		let initialProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let initialSpace = SpaceRecord(profileID: initialProfile.id, name: "Empty", sortOrder: 0)
		try! store.createProfile(initialProfile)
		try! store.createSpace(initialSpace)

		let importedProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let importedSpace = SpaceRecord(profileID: importedProfile.id, name: "Imported Work", sortOrder: 1)
		let importedTab = SidebarItemRecord(
			profileID: importedProfile.id,
			spaceID: importedSpace.id,
			section: .pinned,
			kind: .tab,
			title: "Imported Tab",
			anchorURL: "https://imported.example/",
			sortOrder: 0
		)
		let importedArchive = ArchiveRecord(
			profileID: importedProfile.id,
			spaceID: importedSpace.id,
			url: "https://archived.example/",
			title: "Archived Tab",
			reason: .closed,
			originalSection: .today
		)
		var bundle = ImportBundle()
		bundle.profiles = [importedProfile]
		bundle.spaces = [importedSpace]
		bundle.items = [importedTab]
		bundle.archives = [importedArchive]
		bundle.activeSpaceID = importedSpace.id

		ImportEngineMockSDK.reset()
		var api = ImportEngineMockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = MainActor.assumeIsolated {
				BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			}
			defer { MainActor.assumeIsolated { coordinator.stop() } }

			MainActor.assumeIsolated {
				try! coordinator.applyImportedWorkspaceBundle(bundle, activateSpaceID: importedSpace.id)
				precondition(coordinator.state.activeSpace?.id == importedSpace.id, "Import must switch to imported Space")
				precondition(coordinator.state.activeProfile?.id == importedProfile.id, "Import must switch to imported Profile")
				let sidebarItems = coordinator.layout.sidebar.model.pinnedNodes
				precondition(sidebarItems.contains(where: { $0.id == importedTab.id }), "Sidebar must immediately display imported pinned tab")
				precondition(coordinator.layout.sidebar.model.snapshot.spaces.contains(where: { $0.id == importedSpace.id }), "Sidebar must immediately list imported space")
				precondition(coordinator.layout.sidebar.model.snapshot.recentArchives.contains(where: { $0.id == importedArchive.id }), "Sidebar archives must immediately contain imported archive")
				precondition(coordinator.state.streams.archives.contains(where: { $0.id == importedArchive.id }), "Archive stream must immediately contain imported archive")
			}
		}
	}
}
