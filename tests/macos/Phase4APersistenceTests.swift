import AppKit
import Foundation
import SQLite3

enum Phase4APersistenceTests {
	private enum SyntheticError: Error {
		case expectedRollback
	}

	static func runAll() {
		testSQLiteDatabaseNestedStatementsSavepointAndConsistentBackupRetention()
		testSchemaV11ToV12MigrationBackupAndWindowSessionsCRUD()
		testFaviconDecodeWorkerDedicatedReadOnlySQLiteAndAsyncServiceWiring()
		testOpaqueHandleTypesAndUIContracts()
	}

	private static func makeTempDir(_ suffix: String) -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-phase4a-\(suffix)-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func makePNG(width: Int = 32, height: Int = 32, color: NSColor) -> Data {
		let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: width,
			pixelsHigh: height,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		color.setFill()
		NSRect(x: 0, y: 0, width: width, height: height).fill()
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])!
	}

	private static func runAsyncBlock(_ body: @escaping () async -> Void) {
		final class CompletionBox: @unchecked Sendable {
			var done = false
		}
		let box = CompletionBox()
		Task {
			await body()
			await MainActor.run { box.done = true }
		}
		let deadline = Date().addingTimeInterval(5.0)
		while !box.done && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
		precondition(box.done, "Async test block timed out")
	}

	// MARK: - 1. SQLiteDatabase: Scoped withStatement, SAVEPOINT Rollback, Online Backup & 2-Backup Retention

	private static func testSQLiteDatabaseNestedStatementsSavepointAndConsistentBackupRetention() {
		let tempDir = makeTempDir("sqlite-db")
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let db = try! SQLiteDatabase(databaseURL: dbURL)
		defer { db.close() }

		precondition(try! db.queryJournalMode() == "wal", "Disk SQLiteDatabase must run in WAL mode")
		precondition(try! db.queryBusyTimeout() == 2000, "SQLiteDatabase busy_timeout must be 2000ms")
		precondition(try! db.querySingleInt("PRAGMA foreign_keys;") == 1, "PRAGMA foreign_keys must be ON")

		try! db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, label TEXT NOT NULL);")
		try! db.execute("INSERT INTO items (id, label) VALUES (1, 'alpha'), (2, 'beta');")

		// Nested scoped withStatement queries must execute cleanly with zero statement-cache interference.
		var joinedLabels: [String] = []
		try! db.withStatement("SELECT id FROM items ORDER BY id ASC;") { outer in
			while sqlite3_step(outer) == SQLITE_ROW {
				let id = db.columnInt(outer, index: 0)!
				let label: String = try db.withStatement("SELECT label FROM items WHERE id = ?;") { inner in
					db.bindInt(inner, index: 1, value: id)
					precondition(sqlite3_step(inner) == SQLITE_ROW)
					return db.columnString(inner, index: 0)!
				}
				joinedLabels.append("\(id):\(label)")
			}
		}
		precondition(joinedLabels == ["1:alpha", "2:beta"])

		// Nested SAVEPOINT rollback must revert only the inner scope while outer commits cleanly.
		try! db.withTransaction {
			try db.execute("INSERT INTO items (id, label) VALUES (3, 'outer-kept');")
			do {
				try db.withTransaction {
					try db.execute("INSERT INTO items (id, label) VALUES (4, 'inner-rolled-back');")
					throw SyntheticError.expectedRollback
				}
				preconditionFailure("Inner transaction must propagate thrown error")
			} catch SyntheticError.expectedRollback {
				// Expected rollback to sp_1.
			}
			try db.execute("INSERT INTO items (id, label) VALUES (5, 'outer-after-savepoint');")
		}
		precondition(try! db.querySingleInt("SELECT COUNT(*) FROM items;") == 4)
		precondition(try! db.querySingleInt("SELECT COUNT(*) FROM items WHERE id = 4;") == 0)

		// Online backup via sqlite3_backup_init must capture WAL-committed rows and retain last 2 .bak files.
		let bak1 = tempDir.appendingPathComponent("workspace.sqlite.1.bak")
		let bak2 = tempDir.appendingPathComponent("workspace.sqlite.2.bak")
		let bak3 = tempDir.appendingPathComponent("workspace.sqlite.3.bak")
		try! db.createConsistentBackup(to: bak1, retainLast: 2)
		try! db.execute("INSERT INTO items (id, label) VALUES (6, 'post-bak1');")
		try! db.createConsistentBackup(to: bak2, retainLast: 2)
		try! db.execute("INSERT INTO items (id, label) VALUES (7, 'post-bak2');")
		try! db.createConsistentBackup(to: bak3, retainLast: 2)

		let remainingBaks = try! FileManager.default
			.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "bak" }
			.map(\.lastPathComponent)
			.sorted()
		precondition(
			remainingBaks == ["workspace.sqlite.2.bak", "workspace.sqlite.3.bak"],
			"Backup retention must retain only the last 2 .bak files, got \(remainingBaks)"
		)

		// Open latest .bak read-only and verify integrity + row count.
		var verifyHandle: OpaquePointer?
		precondition(sqlite3_open_v2(bak3.path, &verifyHandle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
		defer { sqlite3_close_v2(verifyHandle) }
		var stmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyHandle, "SELECT COUNT(*) FROM items;", -1, &stmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int64(stmt, 0) == 6)
		sqlite3_finalize(stmt)

		// :memory: databases must skip automatic pre-migration backups.
		let memDB = try! SQLiteDatabase.inMemory()
		defer { memDB.close() }
		precondition(try! memDB.createPreMigrationBackup(fromVersion: 11, toVersion: 12) == nil)
	}

	// MARK: - 2. Schema v11 -> v12 Lossless Migration & window_sessions CRUD

	private static func testSchemaV11ToV12MigrationBackupAndWindowSessionsCRUD() {
		let tempDir = makeTempDir("v11-v12")
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 1)
		let tab1 = SidebarItemRecord(
			profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab,
			title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0
		)
		let tab2 = SidebarItemRecord(
			profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab,
			title: "Beta", currentURL: "https://beta.example/", sortOrder: 0
		)

		// Seed a v11 database by rolling back v12 metadata and dropping window_sessions.
		do {
			let seed = try! WorkspaceStore(databaseURL: dbURL)
			try! seed.applyImport(
				profiles: [profile], spaces: [space1, space2], items: [tab1, tab2], setActiveSpaceID: space1.id
			)
			try! seed.execute("DROP TABLE IF EXISTS window_sessions;")
			try! seed.execute("DELETE FROM schema_migrations WHERE version >= 12;")
			seed.close()
		}

		// Reopening must create a pre-migration .bak and migrate losslessly from v11 -> v12.
		let store = try! WorkspaceStore(databaseURL: dbURL)
		defer { store.close() }

		let schemaVersion = try! store.querySingleInt("SELECT MAX(version) FROM schema_migrations;")
		precondition(schemaVersion == 12, "Database must migrate from v11 to v12")

		let preMigrationBackups = try! FileManager.default
			.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "bak" && $0.lastPathComponent.contains("v11-to-v12") }
		precondition(preMigrationBackups.count == 1, "v11 -> v12 migration on disk must create a pre-migration .bak")

		let snapshot = try! store.loadSnapshot()
		precondition(snapshot.profiles.count == 1 && snapshot.spaces.count == 2 && snapshot.items.count == 2)

		// Verify WindowViewportState -> WindowSessionRecord CRUD & active_item_by_space_json round-trip.
		let win1ID = WindowID()
		let win2ID = WindowID()
		let viewport1 = WindowViewportState(
			windowID: win1ID,
			activeSpaceID: space1.id,
			activeItemBySpace: [space1.id: tab1.id, space2.id: tab2.id]
		)
		let viewport2 = WindowViewportState(
			windowID: win2ID,
			activeSpaceID: space2.id,
			activeItemBySpace: [space2.id: tab2.id]
		)

		var record1 = WindowSessionRecord(
			viewport: viewport1,
			frameDescriptor: "{{100, 120}, {1440, 900}}",
			sidebarWidth: 248.0,
			isSidebarPinned: true,
			zOrder: 0,
			updatedAt: 1_735_000_100
		)
		let record2 = WindowSessionRecord(
			viewport: viewport2,
			frameDescriptor: "{{300, 160}, {1280, 820}}",
			sidebarWidth: 220.0,
			isSidebarPinned: false,
			zOrder: 1,
			updatedAt: 1_735_000_200
		)

		try! store.saveWindowSession(record1)
		try! store.saveWindowSession(record2)

		let loaded = try! store.loadWindowSessions()
		precondition(loaded == [record1, record2], "loadWindowSessions must preserve zOrder and activeItemBySpace JSON")

		let restoredViewport = loaded[0].makeViewportState()
		precondition(restoredViewport.windowID == win1ID)
		precondition(restoredViewport.activeSpaceID == space1.id)
		precondition(restoredViewport.activeItemBySpace == [space1.id: tab1.id, space2.id: tab2.id])

		// Update record1 via upsert and verify isolation from record2.
		record1.activeSpaceID = space2.id
		record1.sidebarWidth = 280.0
		record1.activeItemBySpace[space1.id] = tab2.id
		try! store.saveWindowSession(record1)
		precondition(try! store.loadWindowSession(id: win1ID.rawValue) == record1)
		precondition(try! store.loadWindowSession(id: win2ID.rawValue) == record2)

		// Delete record1 cleanly and verify idempotent second delete.
		precondition(try! store.deleteWindowSession(id: win1ID.rawValue) == true)
		precondition(try! store.deleteWindowSession(id: win1ID.rawValue) == false)
		precondition(try! store.loadWindowSessions() == [record2])
	}

	// MARK: - 3. FaviconDecodeWorker: Dedicated Read-Only SQLite & Async Service Wiring (Impl BLOCKER-9)

	private static func testFaviconDecodeWorkerDedicatedReadOnlySQLiteAndAsyncServiceWiring() {
		let tempDir = makeTempDir("favicon-worker")
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")
		let chromiumFaviconsURL = tempDir
			.appendingPathComponent("Riarc-default", isDirectory: true)
			.appendingPathComponent("Favicons", isDirectory: false)
		seedChromiumFaviconsDB(
			at: chromiumFaviconsURL,
			entries: [
				("https://postboot.example/docs", "https://postboot.example/icon.png", makePNG(color: .systemBlue)),
				("https://origin-only.example/home", "https://origin-only.example/icon.png", makePNG(color: .systemGreen))
			]
		)

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab,
			title: "PostBoot", anchorURL: "https://postboot.example/anchor", currentURL: "https://postboot.example/docs", sortOrder: 0
		)
		let seedStore = try! WorkspaceStore(databaseURL: dbURL)
		try! seedStore.applyImport(profiles: [profile], spaces: [space], items: [tab], setActiveSpaceID: space.id)
		seedStore.close()

		let worker = FaviconDecodeWorker()
		var readOnlyOK = false
		var batch = ChromiumFaviconLookupBatch()
		var decoded: DecodedFaviconPayload?
		var connectionCount = 0
		var decodeCount = 0

		runAsyncBlock {
			readOnlyOK = await worker.verifyReadOnlyConnection(at: chromiumFaviconsURL)
			batch = await worker.readChromiumFaviconsPostBoot(
				from: chromiumFaviconsURL,
				pageKeys: ["https://postboot.example/docs"],
				originKeys: ["https://origin-only.example"],
				useSnapshot: true
			)
			decoded = await worker.decodeFavicon(makePNG(color: .systemPurple), reencodePNG: true)
			connectionCount = await worker.openedReadOnlyConnectionCount
			decodeCount = await worker.decodeCount
		}

		precondition(readOnlyOK, "FaviconDecodeWorker must open a dedicated SQLITE_OPEN_READONLY connection")
		precondition(connectionCount >= 2, "Worker must track dedicated read-only SQLite connections")
		precondition(batch.pageEntries.count == 1 && batch.pageEntries[0].pageKey == "https://postboot.example/docs")
		precondition(batch.originEntries.count == 1 && batch.originEntries[0].originKey == "https://origin-only.example")
		precondition(decoded != nil && decoded!.pixelsWide == 32 && decoded!.pointSize.width == 16 && decodeCount == 1)

		// Wire into FaviconService: verify async post-boot hydration and async RI_FAVICON_CHANGED decode.
		let host = TestSDKHost()
		let suiteName = "com.riarc.tests.phase4a.favicons.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		host.withAPI { api in
			let store = try! WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }
			let core = AppCore(api: api, store: store, preferences: prefs, showWindow: false)
			defer { core.shutdown() }
			try! core.workspaceController.loadInitialWorkspace()

			var hydratedCount = -1
			runAsyncBlock {
				hydratedCount = await core.faviconService.hydratePostBootChromiumFaviconsAsync(
					forProfileID: profile.id,
					pageURLs: ["https://postboot.example/docs", "https://origin-only.example/other"]
				).value
			}
			precondition(hydratedCount == 2, "Post-boot async hydration must populate page and origin fallbacks")
			precondition(core.faviconService.cachedFavicon(for: "https://postboot.example/docs", profileID: profile.id) != nil)

			core.tabLifecycleService.registerLiveTab(LiveTabRuntimeState(itemID: tab.id, profileID: profile.id, handle: 501))
			let liveEvent = EngineEvent(
				type: RI_FAVICON_CHANGED, profile: 1, tab: 501,
				url: "https://postboot.example/live.png",
				hasFaviconFields: true,
				faviconPNG: makePNG(color: .systemOrange),
				pageURL: "https://postboot.example/docs"
			)
			var asyncOutcome: FaviconIngestionOutcome?
			runAsyncBlock {
				let task = core.faviconService.ingestFaviconChangedAsync(
					liveEvent, itemID: tab.id, currentItem: tab, tabLifecycleService: core.tabLifecycleService
				) { outcome in
					asyncOutcome = outcome
				}
				await task.value
			}
			precondition(asyncOutcome?.image != nil)
			precondition(core.state.tabRuntime.runtime(forItemID: tab.id)?.liveFavicon != nil)
			precondition(core.faviconService.cachedFavicon(for: "https://postboot.example/anchor", profileID: profile.id) != nil)
		}
	}

	// MARK: - 4. Opaque Engine Handle Value Semantics

	private static func testOpaqueHandleTypesAndUIContracts() {
		let tab: EngineTabHandle = 42
		let profile = EngineProfileHandle(rawValue: 7)
		let popup: EnginePopupHandle = 99
		precondition(tab.isValid && tab.rawValue == 42 && !EngineTabHandle.invalid.isValid)
		precondition(profile.isValid && profile.rawValue == 7 && !EngineProfileHandle.invalid.isValid)
		precondition(popup.isValid && popup.rawValue == 99 && !EnginePopupHandle.invalid.isValid)

		let cmd = BrowserCommand.reload(tab)
		precondition(cmd == .reload(42))

		let descriptor = StagePaneDescriptor(
			itemID: UUID(), title: "Pane", urlString: "https://example.com", isFocused: true, tabHandle: tab
		)
		precondition(descriptor.tabHandle == tab)
	}

	private static func seedChromiumFaviconsDB(
		at url: URL,
		entries: [(pageURL: String, iconURL: String, pngData: Data)]
	) {
		try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		var db: OpaquePointer?
		precondition(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK)
		defer { sqlite3_close_v2(db) }
		let schema = """
		CREATE TABLE favicons (id INTEGER PRIMARY KEY, url TEXT NOT NULL);
		CREATE TABLE favicon_bitmaps (id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, image_data BLOB);
		CREATE TABLE icon_mapping (id INTEGER PRIMARY KEY, page_url TEXT NOT NULL, icon_id INTEGER NOT NULL);
		"""
		precondition(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		for (index, entry) in entries.enumerated() {
			let iconID = Int64(index + 1)
			var s1: OpaquePointer?
			precondition(sqlite3_prepare_v2(db, "INSERT INTO favicons (id, url) VALUES (?, ?);", -1, &s1, nil) == SQLITE_OK)
			sqlite3_bind_int64(s1, 1, iconID); sqlite3_bind_text(s1, 2, entry.iconURL, -1, transient)
			precondition(sqlite3_step(s1) == SQLITE_DONE); sqlite3_finalize(s1)

			var s2: OpaquePointer?
			precondition(sqlite3_prepare_v2(db, "INSERT INTO favicon_bitmaps (icon_id, width, height, image_data) VALUES (?, 32, 32, ?);", -1, &s2, nil) == SQLITE_OK)
			sqlite3_bind_int64(s2, 1, iconID)
			_ = entry.pngData.withUnsafeBytes { sqlite3_bind_blob(s2, 2, $0.baseAddress, Int32($0.count), transient) }
			precondition(sqlite3_step(s2) == SQLITE_DONE); sqlite3_finalize(s2)

			var s3: OpaquePointer?
			precondition(sqlite3_prepare_v2(db, "INSERT INTO icon_mapping (page_url, icon_id) VALUES (?, ?);", -1, &s3, nil) == SQLITE_OK)
			sqlite3_bind_text(s3, 1, entry.pageURL, -1, transient); sqlite3_bind_int64(s3, 2, iconID)
			precondition(sqlite3_step(s3) == SQLITE_DONE); sqlite3_finalize(s3)
		}
	}
}
