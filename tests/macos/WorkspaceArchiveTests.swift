import AppKit
import Foundation
import SQLite3

enum WorkspaceArchiveTests {
	static func runAll() {
		testV1ToV2MigrationAndSettingsPersistence()
		testAutoArchiveEvaluatorAndVirtualClockSweep()
		testClearTodayTabs()
		testTidyTodayTabs()
		testRestoreArchivedTabSearchAndReopenLastClosed()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-archive-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	// MARK: - Test 1: v1 -> v2 Migration & Settings

	static func testV1ToV2MigrationAndSettingsPersistence() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profileID = UUID()
		let spaceID = UUID()
		let pinnedID = UUID()
		let todayID = UUID()
		let archiveID = UUID()
		let nowEpoch = Date(timeIntervalSince1970: 1_750_000_000).timeIntervalSinceReferenceDate

		// Build a v1 SQLite database directly without v2 columns.
		var rawDB: OpaquePointer?
		let openRC = sqlite3_open_v2(
			dbURL.path,
			&rawDB,
			SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
			nil
		)
		precondition(openRC == SQLITE_OK && rawDB != nil, "must create v1 test SQLite database")
		do {
			defer { sqlite3_close_v2(rawDB) }
			let v1SQL = """
			PRAGMA foreign_keys = ON;
			CREATE TABLE schema_migrations (
				version INTEGER PRIMARY KEY,
				applied_at REAL NOT NULL
			);
			CREATE TABLE workspace_meta (
				key TEXT PRIMARY KEY,
				value TEXT NOT NULL
			);
			CREATE TABLE profiles (
				id TEXT PRIMARY KEY,
				engine_key TEXT NOT NULL UNIQUE,
				name TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				created_at REAL NOT NULL
			);
			CREATE TABLE spaces (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				name TEXT NOT NULL,
				icon_name TEXT NOT NULL,
				theme_json TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				active_item_id TEXT,
				created_at REAL NOT NULL
			);
			CREATE TABLE sidebar_items (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
				parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE,
				section TEXT NOT NULL,
				kind TEXT NOT NULL,
				title TEXT NOT NULL,
				custom_title TEXT,
				anchor_url TEXT,
				current_url TEXT,
				icon_name TEXT,
				color_tint_hex TEXT,
				is_collapsed INTEGER NOT NULL DEFAULT 0,
				is_unread INTEGER NOT NULL DEFAULT 0,
				badge_text TEXT,
				sort_order INTEGER NOT NULL,
				created_at REAL NOT NULL,
				last_active_at REAL
			);
			CREATE TABLE archives (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL,
				url TEXT NOT NULL,
				title TEXT NOT NULL,
				reason TEXT NOT NULL,
				original_parent_folder_id TEXT,
				original_sort_order INTEGER,
				archived_at REAL NOT NULL
			);
			CREATE TABLE imported_boosts (
				id TEXT PRIMARY KEY,
				profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE,
				host_pattern TEXT NOT NULL,
				name TEXT NOT NULL,
				css TEXT,
				js TEXT,
				is_enabled INTEGER NOT NULL DEFAULT 1,
				created_at REAL NOT NULL
			);
			INSERT INTO schema_migrations (version, applied_at) VALUES (1, \(nowEpoch));
			INSERT INTO profiles (id, engine_key, name, sort_order, created_at)
			VALUES ('\(profileID.uuidString)', 'default', 'Default', 0, \(nowEpoch));
			INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES ('\(spaceID.uuidString)', '\(profileID.uuidString)', 'Personal', 'sparkles', '{"colors":[],"intensityFactor":0.7,"isVibrant":true,"noiseFactor":0.04,"style":"default"}', 0, '\(pinnedID.uuidString)', \(nowEpoch));
			INSERT INTO sidebar_items (id, profile_id, space_id, parent_folder_id, section, kind, title, anchor_url, current_url, is_collapsed, is_unread, sort_order, created_at, last_active_at)
			VALUES ('\(pinnedID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', NULL, 'pinned', 'tab', 'Docs', 'https://docs.example/', 'https://docs.example/', 0, 0, 0, \(nowEpoch), \(nowEpoch));
			INSERT INTO sidebar_items (id, profile_id, space_id, parent_folder_id, section, kind, title, anchor_url, current_url, is_collapsed, is_unread, sort_order, created_at, last_active_at)
			VALUES ('\(todayID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', NULL, 'today', 'tab', 'Scratch', NULL, 'https://scratch.example/', 0, 0, 0, \(nowEpoch), \(nowEpoch));
			INSERT INTO archives (id, profile_id, space_id, url, title, reason, original_parent_folder_id, original_sort_order, archived_at)
			VALUES ('\(archiveID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'https://old.example/', 'Old Tab', 'closed', NULL, 2, \(nowEpoch));
			INSERT INTO workspace_meta (key, value) VALUES ('active_space_id', '\(spaceID.uuidString)');
			"""
			var errMsg: UnsafeMutablePointer<CChar>?
			let execRC = sqlite3_exec(rawDB, v1SQL, nil, nil, &errMsg)
			if execRC != SQLITE_OK {
				let msg = errMsg.map { String(cString: $0) } ?? "unknown"
				sqlite3_free(errMsg)
				preconditionFailure("Failed to seed v1 database: \(msg)")
			}
		}

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			let snapshot = try store.loadSnapshot()

			precondition(snapshot.profiles.count == 1 && snapshot.profiles[0].id == profileID)
			precondition(snapshot.spaces.count == 1 && snapshot.spaces[0].id == spaceID)
			precondition(snapshot.activeSpaceID == spaceID)
			precondition(snapshot.items.count == 2)
			precondition(snapshot.archives.count == 1)

			let migratedPinned = snapshot.items.first { $0.id == pinnedID }!
			precondition(!migratedPinned.isSleeping && migratedPinned.savedScrollX == nil && migratedPinned.savedScrollY == nil)

			let migratedArchive = snapshot.archives[0]
			precondition(migratedArchive.id == archiveID)
			precondition(migratedArchive.originalSection == .today && migratedArchive.originalFolderTitle == nil)
			precondition(migratedArchive.originalSortOrder == 2)

			precondition(snapshot.autoArchiveSchedule == .twelveHours)
			precondition(snapshot.tabSleepSchedule == .thirtyMinutes)

			try store.setAutoArchiveSchedule(.sevenDays)
			try store.setTabSleepSchedule(.oneHour)
			try store.setTabSleeping(itemID: pinnedID, isSleeping: true, savedScroll: SavedScrollPosition(x: 16.5, y: 420.25))
			store.close()

			// Reopen to verify idempotent v2 opening and persistence of v2 fields and meta.
			let reopened = try WorkspaceStore(databaseURL: dbURL)
			let reloaded = try reopened.loadSnapshot()
			precondition(reloaded.autoArchiveSchedule == .sevenDays)
			precondition(reloaded.tabSleepSchedule == .oneHour)
			let sleepingPinned = reloaded.items.first { $0.id == pinnedID }!
			precondition(sleepingPinned.isSleeping)
			precondition(sleepingPinned.savedScrollPosition == SavedScrollPosition(x: 16.5, y: 420.25))

			try reopened.setTabSleeping(itemID: pinnedID, isSleeping: false, savedScroll: nil)
			let awakePinned = try reopened.loadSnapshot().items.first { $0.id == pinnedID }!
			precondition(!awakePinned.isSleeping && awakePinned.savedScrollPosition == nil)
			reopened.close()

			// Inspect schema_migrations and column info directly.
			var verifyDB: OpaquePointer?
			precondition(sqlite3_open_v2(dbURL.path, &verifyDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK && verifyDB != nil)
			defer { sqlite3_close_v2(verifyDB) }
			precondition(querySchemaVersion(verifyDB!) == 2, "schema_migrations must be upgraded to version 2")
			let archiveCols = queryTableColumns(verifyDB!, table: "archives")
			precondition(archiveCols.contains("original_section") && archiveCols.contains("original_folder_title"))
			let itemCols = queryTableColumns(verifyDB!, table: "sidebar_items")
			precondition(itemCols.contains("saved_scroll_x") && itemCols.contains("saved_scroll_y") && itemCols.contains("is_sleeping"))
		} catch {
			preconditionFailure("testV1ToV2MigrationAndSettingsPersistence failed: \(error)")
		}
	}

	private static func querySchemaVersion(_ db: OpaquePointer) -> Int {
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, "SELECT MAX(version) FROM schema_migrations;", -1, &stmt, nil) == SQLITE_OK,
		      let stmt else {
			return 0
		}
		defer { sqlite3_finalize(stmt) }
		guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
		return Int(sqlite3_column_int64(stmt, 0))
	}

	private static func queryTableColumns(_ db: OpaquePointer, table: String) -> Set<String> {
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK,
		      let stmt else {
			return []
		}
		defer { sqlite3_finalize(stmt) }
		var cols: Set<String> = []
		while sqlite3_step(stmt) == SQLITE_ROW {
			if let cStr = sqlite3_column_text(stmt, 1) {
				cols.insert(String(cString: cStr))
			}
		}
		return cols
	}

	// MARK: - Test 2: Auto-Archive Evaluator & Virtual Clock Sweep

	static func testAutoArchiveEvaluatorAndVirtualClockSweep() {
		let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0, createdAt: baseDate)

		let fav = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let pinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let todayFolder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .folder,
			title: "Research",
			sortOrder: 0,
			createdAt: baseDate
		)
		let staleActive = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Active Tab",
			currentURL: "https://active.example/",
			sortOrder: 1,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let staleAudio = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Call Tab",
			currentURL: "https://meet.example/",
			sortOrder: 2,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let staleDownload = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Download Tab",
			currentURL: "https://files.example/",
			sortOrder: 3,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let stalePiP = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "PiP Tab",
			currentURL: "https://video.example/",
			sortOrder: 4,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let staleDraft = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Draft Tab",
			currentURL: "https://compose.example/",
			sortOrder: 5,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let staleUnprotectedLive = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Old Live Tab",
			currentURL: "https://old-live.example/",
			sortOrder: 6,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let staleUnprotectedDormant = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Old Dormant Tab",
			currentURL: "https://old-dormant.example/",
			sortOrder: 7,
			createdAt: baseDate,
			lastActiveAt: nil
		)
		let freshTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Fresh Tab",
			currentURL: "https://fresh.example/",
			sortOrder: 8,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(2 * 3600)
		)

		let evalSnapshot = WorkspaceSnapshot(
			profiles: [profile],
			spaces: [space],
			items: [
				fav, pinned, todayFolder,
				staleActive, staleAudio, staleDownload, stalePiP, staleDraft,
				staleUnprotectedLive, staleUnprotectedDormant, freshTab
			]
		)
		let exemptions: [UUID: TabExemptionFlags] = [
			staleActive.id: TabExemptionFlags(isActiveTab: true),
			staleAudio.id: TabExemptionFlags(isPlayingAudio: true),
			staleDownload.id: TabExemptionFlags(hasActiveDownload: true),
			stalePiP.id: TabExemptionFlags(isPictureInPicture: true),
			staleDraft.id: TabExemptionFlags(hasUnsavedDraft: true)
		]

		let sweepTime = baseDate.addingTimeInterval(13 * 3600)
		precondition(
			AutoArchiveEvaluator.staleTodayTabIDs(
				snapshot: evalSnapshot,
				schedule: .never,
				exemptionsByItemID: exemptions,
				now: sweepTime
			).isEmpty,
			".never schedule must never mark any tab for auto-archive"
		)

		let evaluated = AutoArchiveEvaluator.staleTodayTabIDs(
			snapshot: evalSnapshot,
			schedule: .twelveHours,
			exemptionsByItemID: exemptions,
			now: sweepTime
		)
		precondition(
			evaluated == [staleUnprotectedLive.id, staleUnprotectedDormant.id],
			"evaluator must select only stale unprotected Today tabs, got \(evaluated)"
		)

		// Now verify end-to-end sweep in BrowserSessionCoordinator with virtual clock.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		var virtualNow = baseDate
		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			var seededSpace = space
			seededSpace.activeItemID = staleActive.id
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [seededSpace],
				items: [
					fav, pinned, todayFolder,
					staleActive, staleAudio, staleDownload, stalePiP, staleDraft,
					staleUnprotectedLive, staleUnprotectedDormant, freshTab
				],
				boosts: [],
				setActiveSpaceID: seededSpace.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					now: { virtualNow }
				)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				// Activate staleUnprotectedLive first so it owns a live handle, then switch to staleActive.
				coordinator.activateItem(staleUnprotectedLive.id)
				let oldLiveHandle = coordinator.liveHandle(for: staleUnprotectedLive.id)!
				coordinator.activateItem(staleActive.id)

				// Reset oldLive's lastActiveAt back to baseDate in SQLite and verify activating staleActive refreshed its timestamp.
				virtualNow = baseDate.addingTimeInterval(300)
				coordinator.activateItem(staleActive.id)
				precondition(coordinator.activeItem?.lastActiveAt == virtualNow)
				precondition(coordinator.tabExemptions[staleActive.id]?.isActiveTab == true)

				coordinator.setTabExemption(TabExemptionFlags(isPlayingAudio: true), for: staleAudio.id)
				coordinator.setTabExemption(TabExemptionFlags(hasActiveDownload: true), for: staleDownload.id)
				coordinator.setTabExemption(TabExemptionFlags(isPictureInPicture: true), for: stalePiP.id)
				coordinator.setTabExemption(TabExemptionFlags(hasUnsavedDraft: true), for: staleDraft.id)
				coordinator.setAutoArchiveSchedule(.twelveHours)

				// Advance clock 13 hours after baseDate: freshTab (created/active at +2h -> age 11h) and staleActive (+300s -> age <13h? Wait: +13h - 300s = 12.9h, still active & exempt!)
				virtualNow = baseDate.addingTimeInterval(13 * 3600)
				let archived = coordinator.runAutoArchiveSweep()
				let archivedTitles = Set(archived.map(\.title))
				precondition(
					archivedTitles == ["Old Live Tab", "Old Dormant Tab"],
					"sweep must archive only the two stale unprotected Today tabs, got \(archivedTitles)"
				)
				precondition(archived.allSatisfy { $0.reason == .autoArchived })
				precondition(ArchiveMockSDK.closedTabs.contains(oldLiveHandle), "live stale Today tab must call tab_close")
				precondition(coordinator.liveHandle(for: staleUnprotectedLive.id) == nil)
				precondition(coordinator.activeItem?.id == staleActive.id)

				let remainingIDs = Set(coordinator.snapshot.items.map(\.id))
				precondition(remainingIDs.contains(fav.id))
				precondition(remainingIDs.contains(pinned.id))
				precondition(remainingIDs.contains(todayFolder.id))
				precondition(remainingIDs.contains(staleActive.id))
				precondition(remainingIDs.contains(staleAudio.id))
				precondition(remainingIDs.contains(staleDownload.id))
				precondition(remainingIDs.contains(stalePiP.id))
				precondition(remainingIDs.contains(staleDraft.id))
				precondition(remainingIDs.contains(freshTab.id))
			}
		} catch {
			preconditionFailure("testAutoArchiveEvaluatorAndVirtualClockSweep failed: \(error)")
		}
	}

	// MARK: - Test 3: Clear Today Tabs

	static func testClearTodayTabs() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Space 1", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Space 2", sortOrder: 1)

		let fav = SidebarItemRecord(profileID: profile.id, section: .favorite, kind: .tab, title: "Fav", anchorURL: "https://fav.example/", sortOrder: 0)
		let pinned = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .pinned, kind: .tab, title: "Pinned", anchorURL: "https://pin.example/", sortOrder: 0)
		let activeToday = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Active Today", currentURL: "https://active.example/", sortOrder: 0)
		let audioToday = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Audio Today", currentURL: "https://audio.example/", sortOrder: 1)
		let clearableLive = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Clearable Live", currentURL: "https://clear-live.example/", sortOrder: 2)
		let clearableDormant = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Clearable Dormant", currentURL: "https://clear-dormant.example/", sortOrder: 3)

		// Background space 2 has a clearable live tab as its activeItemID and no protected tabs.
		let space2Clearable = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "S2 Tab", currentURL: "https://s2.example/", sortOrder: 0)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [fav, pinned, activeToday, audioToday, clearableLive, clearableDormant, space2Clearable],
				boosts: [],
				setActiveSpaceID: space1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(space2Clearable.id)
				let s2Handle = coordinator.liveHandle(for: space2Clearable.id)!

				coordinator.activateItem(clearableLive.id)
				let clearableLiveHandle = coordinator.liveHandle(for: clearableLive.id)!

				coordinator.activateItem(audioToday.id)
				let audioHandle = coordinator.liveHandle(for: audioToday.id)!
				coordinator.setTabExemption(TabExemptionFlags(isPlayingAudio: true), for: audioToday.id)

				coordinator.activateItem(activeToday.id)
				let activeTodayHandle = coordinator.liveHandle(for: activeToday.id)!

				let cleared = coordinator.clearTodayTabs(in: space1.id)
				precondition(Set(cleared.map(\.title)) == ["Active Today", "Clearable Live", "Clearable Dormant"])
				precondition(cleared.allSatisfy { $0.reason == .cleared })
				precondition(ArchiveMockSDK.closedTabs.contains(activeTodayHandle))
				precondition(ArchiveMockSDK.closedTabs.contains(clearableLiveHandle))
				precondition(coordinator.activeItem?.id == audioToday.id, "clearing active Today tab must select next remaining live tab")
				precondition(ArchiveMockSDK.attachedHandle == audioHandle)

				let surviving = Set(coordinator.snapshot.items.map(\.id))
				precondition(surviving.contains(fav.id) && surviving.contains(pinned.id))
				precondition(surviving.contains(audioToday.id))
				precondition(!surviving.contains(activeToday.id) && !surviving.contains(clearableLive.id) && !surviving.contains(clearableDormant.id))

				// Clearing space 2 (where space2Clearable is activeItemID and currently attached, with no other live tabs) closes it, detaches stage, and clears activeItemID.
				coordinator.switchToSpace(space2.id)
				precondition(ArchiveMockSDK.attachedHandle == s2Handle)
				let clearedS2 = coordinator.clearTodayTabs(in: space2.id)
				precondition(clearedS2.count == 1 && clearedS2[0].title == "S2 Tab")
				precondition(ArchiveMockSDK.closedTabs.contains(s2Handle))
				precondition(ArchiveMockSDK.attachedHandle == nil)
				precondition(coordinator.activeSpace?.activeItemID == nil)
			}
		} catch {
			preconditionFailure("testClearTodayTabs failed: \(error)")
		}
	}

	// MARK: - Test 4: Tidy Today Tabs

	static func testTidyTodayTabs() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)

		let fav = SidebarItemRecord(profileID: profile.id, section: .favorite, kind: .tab, title: "GitHub Fav", anchorURL: "https://github.com/fav", sortOrder: 0)
		let pinned = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "StackOverflow Pin", anchorURL: "https://stackoverflow.com/pin", sortOrder: 0)
		let existingFolder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .folder, title: "Existing Folder", sortOrder: 0)
		let nestedTab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: existingFolder.id, section: .today, kind: .tab, title: "Nested GH", currentURL: "https://github.com/nested", sortOrder: 0)

		let dev1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Repo", currentURL: "https://github.com/org/repo", sortOrder: 1)
		let dev2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Q&A", currentURL: "https://stackoverflow.com/questions/42", sortOrder: 2)
		let doc1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Tokio Docs", currentURL: "https://docs.rs/tokio", sortOrder: 3)
		let doc2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "MDN", currentURL: "https://developer.mozilla.org/en-US/docs/Web", sortOrder: 4)
		let host1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Orders", currentURL: "https://www.portal.acme.example/orders", sortOrder: 5)
		let host2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Billing", currentURL: "https://portal.acme.example/billing", sortOrder: 6)
		let singleton = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Random Note", currentURL: "https://notes.unique.example/page", sortOrder: 7)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [fav, pinned, existingFolder, nestedTab, dev1, dev2, doc1, doc2, host1, host2, singleton],
				boosts: [],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let result = coordinator.tidyTodayTabs()!
				precondition(result.createdFolderIDs.count == 3, "expected 3 created Tidy folders, got \(result.createdFolderIDs.count)")
				precondition(result.originalLocations.count == 6, "expected 6 moved tabs recorded for undo")

				let items = coordinator.snapshot.items
				let docsFolder = items.first { $0.kind == .folder && $0.title == "Documentation" }!
				let devFolder = items.first { $0.kind == .folder && $0.title == "Development" }!
				let hostFolder = items.first { $0.kind == .folder && $0.title == "portal.acme.example" }!

				precondition([docsFolder, devFolder, hostFolder].allSatisfy { $0.section == .today && $0.parentFolderID == nil })
				precondition(docsFolder.sortOrder == 0 && devFolder.sortOrder == 1 && hostFolder.sortOrder == 2)

				let reloadedDoc1 = items.first { $0.id == doc1.id }!
				let reloadedDoc2 = items.first { $0.id == doc2.id }!
				precondition(reloadedDoc1.parentFolderID == docsFolder.id && reloadedDoc2.parentFolderID == docsFolder.id)
				precondition(reloadedDoc1.sortOrder == 0 && reloadedDoc2.sortOrder == 1)

				let reloadedDev1 = items.first { $0.id == dev1.id }!
				let reloadedDev2 = items.first { $0.id == dev2.id }!
				precondition(reloadedDev1.parentFolderID == devFolder.id && reloadedDev2.parentFolderID == devFolder.id)

				let reloadedHost1 = items.first { $0.id == host1.id }!
				let reloadedHost2 = items.first { $0.id == host2.id }!
				precondition(reloadedHost1.parentFolderID == hostFolder.id && reloadedHost2.parentFolderID == hostFolder.id)

				let reloadedSingleton = items.first { $0.id == singleton.id }!
				precondition(reloadedSingleton.parentFolderID == nil, "uncategorized singleton must stay ungrouped at Today root")

				let reloadedExistingFolder = items.first { $0.id == existingFolder.id }!
				let reloadedNestedTab = items.first { $0.id == nestedTab.id }!
				precondition(reloadedExistingFolder.parentFolderID == nil && reloadedExistingFolder.sortOrder == 3)
				precondition(reloadedNestedTab.parentFolderID == existingFolder.id)

				let reloadedFav = items.first { $0.id == fav.id }!
				let reloadedPinned = items.first { $0.id == pinned.id }!
				precondition(reloadedFav.section == .favorite && reloadedFav.parentFolderID == nil)
				precondition(reloadedPinned.section == .pinned && reloadedPinned.parentFolderID == nil)
			}

			// Reopen from disk to confirm SQLite persistence.
			let verifyStore = try WorkspaceStore(databaseURL: dbURL)
			defer { verifyStore.close() }
			let persisted = try verifyStore.loadSnapshot()
			precondition(persisted.items.filter { $0.section == .today && $0.kind == .folder }.count == 4)
		} catch {
			preconditionFailure("testTidyTodayTabs failed: \(error)")
		}
	}

	// MARK: - Test 5: Restore Archived Tab, Search & Reopen Last Closed

	static func testRestoreArchivedTabSearchAndReopenLastClosed() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Space 1", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Space 2", sortOrder: 1)

		let todayFolder = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .folder, title: "Sprint", sortOrder: 0)
		let folderTab0 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, parentFolderID: todayFolder.id, section: .today, kind: .tab, title: "Tab Zero", currentURL: "https://zero.example/", sortOrder: 0)
		let folderTab1 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, parentFolderID: todayFolder.id, section: .today, kind: .tab, title: "Target Tab", currentURL: "https://target.example/issue", sortOrder: 1)
		let folderTab2 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, parentFolderID: todayFolder.id, section: .today, kind: .tab, title: "Tab Two", currentURL: "https://two.example/", sortOrder: 2)
		let rootTabA = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Root Alpha", currentURL: "https://alpha.example/", sortOrder: 1)
		let rootTabB = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Root Beta", currentURL: "https://beta.example/", sortOrder: 2)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [todayFolder, folderTab0, folderTab1, folderTab2, rootTabA, rootTabB],
				boosts: [],
				setActiveSpaceID: space1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				// Close middle tab inside folder (at sortOrder 1).
				coordinator.closeItem(folderTab1.id)
				let archivesAfterClose = coordinator.searchArchives(query: "", limit: 20)
				precondition(archivesAfterClose.count == 1)
				let archivedMiddle = archivesAfterClose[0]
				precondition(archivedMiddle.originalSection == .today)
				precondition(archivedMiddle.originalParentFolderID == todayFolder.id)
				precondition(archivedMiddle.originalFolderTitle == "Sprint")
				precondition(archivedMiddle.originalSortOrder == 1)

				// Switch to Space 2, then restore archivedMiddle -> switches back to Space 1, restores into folder at index 1, opens live.
				coordinator.switchToSpace(space2.id)
				precondition(coordinator.activeSpace?.id == space2.id)

				let restoredMiddle = coordinator.restoreArchivedTab(archivedMiddle.id)!
				precondition(coordinator.activeSpace?.id == space1.id, "restoring archive must switch to its original space")
				precondition(restoredMiddle.parentFolderID == todayFolder.id)
				precondition(restoredMiddle.sortOrder == 1)
				precondition(restoredMiddle.currentURL == "https://target.example/issue")
				precondition(coordinator.liveHandle(for: restoredMiddle.id) != nil, "restored tab must lazily open")
				precondition(ArchiveMockSDK.attachedHandle == coordinator.liveHandle(for: restoredMiddle.id))

				let folderChildren = coordinator.snapshot.items
					.filter { $0.parentFolderID == todayFolder.id }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(folderChildren.map(\.title) == ["Tab Zero", "Target Tab", "Tab Two"])
				precondition(folderChildren.map(\.sortOrder) == [0, 1, 2])
				precondition(coordinator.searchArchives(query: "", limit: 20).isEmpty, "restoring must consume the ArchiveRecord")

				// Close restoredMiddle, delete its original folder, and verify restore falls back cleanly to Today root.
				coordinator.closeItem(restoredMiddle.id)
				let archivedWithoutFolder = coordinator.searchArchives(query: "TARGET", limit: 10)
				precondition(archivedWithoutFolder.count == 1, "searchArchives must match case-insensitively on title/url")
				precondition(coordinator.searchArchives(query: "issue", limit: 10).count == 1)
				precondition(coordinator.searchArchives(query: "nonexistent", limit: 10).isEmpty)

				coordinator.deleteFolder(todayFolder.id)
				let restoredToRoot = coordinator.restoreArchivedTab(archivedWithoutFolder[0].id)!
				precondition(restoredToRoot.spaceID == space1.id && restoredToRoot.parentFolderID == nil)

				// Close rootTabA then rootTabB, then verify reopenLastClosedTab reopens rootTabB first, then rootTabA.
				coordinator.closeItem(rootTabA.id)
				coordinator.closeItem(rootTabB.id)
				let reopenedB = coordinator.reopenLastClosedTab()!
				precondition(reopenedB.title == "Root Beta" && reopenedB.currentURL == "https://beta.example/")
				let reopenedA = coordinator.reopenLastClosedTab()!
				precondition(reopenedA.title == "Root Alpha" && reopenedA.currentURL == "https://alpha.example/")

				// Test Space-deleted fallback + deleteArchive + clearArchives directly via WorkspaceStore.
				let s2Tab = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "S2 Orphan", currentURL: "https://s2-orphan.example/", sortOrder: 0)
				try store.insertItem(s2Tab)
				let s2Archive = try store.archiveAndDeleteTodayItem(itemID: s2Tab.id, reason: .closed)
				try coordinator.deleteSpace(space2.id)
				let fallbackRestored = try store.restoreArchivedItem(archiveID: s2Archive.id)
				precondition(fallbackRestored.spaceID == space1.id && fallbackRestored.parentFolderID == nil)

				// Remaining archives from deleteFolder(todayFolder) -> test deleteArchive & clearArchives.
				let remainingArchives = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(remainingArchives.count == 2)
				try store.deleteArchive(archiveID: remainingArchives[0].id)
				let afterDelete = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(afterDelete.count == 1)
				try store.clearArchives(profileID: profile.id)
				let afterClear = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(afterClear.isEmpty)
			}
		} catch {
			preconditionFailure("testRestoreArchivedTabSearchAndReopenLastClosed failed: \(error)")
		}
	}
}

private enum ArchiveMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 100
	static var attachedHandle: ri_handle?
	static var closedTabs: [ri_handle] = []
	static var liveTabs: Set<ri_handle> = []
	static var openProfileHandles: Set<ri_handle> = []
	static var tabProfiles: [ri_handle: ri_handle] = [:]
	static var omnibarProfiles: [ri_handle: ri_handle] = [:]
	static var faviconProfiles: [ri_handle: ri_handle] = [:]

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 100
		attachedHandle = nil
		closedTabs.removeAll()
		liveTabs.removeAll()
		openProfileHandles.removeAll()
		tabProfiles.removeAll()
		omnibarProfiles.removeAll()
		faviconProfiles.removeAll()
	}

	static func emitProfileReady(profile: ri_handle, code: Int32 = Int32(RI_OK.rawValue)) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = code
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { callback, context in
			ArchiveMockSDK.callback = callback
			ArchiveMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.openProfileHandles.insert(handle)
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { handle in
			ArchiveMockSDK.openProfileHandles.remove(handle)
			return RI_OK
		}
		api.omnibar_open = { profile, _, _, outSession in
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.omnibarProfiles[handle] = profile
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { handle in
			ArchiveMockSDK.omnibarProfiles.removeValue(forKey: handle)
			return RI_OK
		}
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { profile, _, _, outSession in
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.faviconProfiles[handle] = profile
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { handle in
			ArchiveMockSDK.faviconProfiles.removeValue(forKey: handle)
			return RI_OK
		}
		api.favicon_query = { _, _, _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.tab_create = { profile, _, outTab in
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.liveTabs.insert(handle)
			ArchiveMockSDK.tabProfiles[handle] = profile
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			precondition(ArchiveMockSDK.liveTabs.contains(handle), "must not close non-live tab \(handle)")
			ArchiveMockSDK.liveTabs.remove(handle)
			ArchiveMockSDK.tabProfiles.removeValue(forKey: handle)
			ArchiveMockSDK.closedTabs.append(handle)
			if ArchiveMockSDK.attachedHandle == handle {
				ArchiveMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			precondition(ArchiveMockSDK.liveTabs.contains(handle), "must not attach non-live tab \(handle)")
			ArchiveMockSDK.attachedHandle = handle
			return RI_OK
		}
		api.tab_detach = { handle in
			precondition(ArchiveMockSDK.liveTabs.contains(handle), "must not detach non-live tab \(handle)")
			if ArchiveMockSDK.attachedHandle == handle {
				ArchiveMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_focus = { _ in RI_OK }
		return api
	}
}
