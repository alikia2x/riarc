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
		testCommandBarArchiveSearchMergeDeduplicationAndRestore()
		testCoordinatorDeleteArchiveClearArchivesAndProfileIsolation()
		testCommandBarPreOmnibarSubmitRaceAndExplicitSelection()
		testCommandBarExplicitArchivePreservedAcrossSixOmnibarCandidatesAndResetOnEviction()
		testArchiveDateGroupingAndFullHeightLibrarySpacesSwitcher()
		testLibrarySpacesBoardGeometryCrossSpaceMoveArchiveVisibilityAndFilterParity()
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
			precondition(querySchemaVersion(verifyDB!) >= 2, "schema_migrations must be upgraded to at least version 2")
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
				precondition(coordinator.liveHandle(for: audioToday.id) != nil)
				coordinator.setTabExemption(TabExemptionFlags(isPlayingAudio: true), for: audioToday.id)

				coordinator.activateItem(activeToday.id)
				let activeTodayHandle = coordinator.liveHandle(for: activeToday.id)!

				// When a Today tab is active/selected, Clear archives only unselected clearable Today tabs
				// while keeping the active Today tab and exempt audio Today tab open.
				precondition(coordinator.canPerform(.clearTodayTabs))
				let cleared = coordinator.clearTodayTabs(in: space1.id)
				precondition(Set(cleared.map(\.title)) == ["Clearable Live", "Clearable Dormant"],
				             "clearing while a Today tab is active must archive only unselected clearable Today tabs")
				precondition(cleared.allSatisfy { $0.reason == .cleared })
				precondition(!ArchiveMockSDK.closedTabs.contains(activeTodayHandle),
				             "active Today tab must remain open during Clear unselected Today tabs")
				precondition(ArchiveMockSDK.closedTabs.contains(clearableLiveHandle))
				precondition(coordinator.activeItem?.id == activeToday.id && ArchiveMockSDK.attachedHandle == activeTodayHandle)
				precondition(!coordinator.canPerform(.clearTodayTabs),
				             "Clear must become disabled once only active and protected Today tabs remain")

				let surviving = Set(coordinator.snapshot.items.map(\.id))
				precondition(surviving.contains(fav.id) && surviving.contains(pinned.id))
				precondition(surviving.contains(activeToday.id) && surviving.contains(audioToday.id))
				precondition(!surviving.contains(clearableLive.id) && !surviving.contains(clearableDormant.id))

				// Switching to a Pinned tab makes all non-exempt Today tabs clearable ("Clear Today tabs").
				coordinator.activateItem(pinned.id)
				precondition(coordinator.canPerform(.clearTodayTabs))
				let clearedAfterPin = coordinator.clearTodayTabs(in: space1.id)
				precondition(clearedAfterPin.map(\.title) == ["Active Today"])
				precondition(ArchiveMockSDK.closedTabs.contains(activeTodayHandle))
				precondition(coordinator.snapshot.items.contains(where: { $0.id == audioToday.id }))
				precondition(!coordinator.snapshot.items.contains(where: { $0.id == activeToday.id }))

				// In space 2 where space2Clearable is the sole active Today tab, Clear archives it and Undo restores it.
				coordinator.switchToSpace(space2.id)
				precondition(ArchiveMockSDK.attachedHandle == s2Handle)
				precondition(coordinator.canPerform(.clearTodayTabs),
				             "sole active Today tab must keep Clear Today tabs enabled")
				let clearedS2WhileActive = coordinator.clearTodayTabs(in: space2.id)
				precondition(clearedS2WhileActive.count == 1 && clearedS2WhileActive[0].title == "S2 Tab")
				precondition(ArchiveMockSDK.closedTabs.contains(s2Handle))
				precondition(coordinator.activeSpace?.activeItemID == nil)
				precondition(!coordinator.canPerform(.clearTodayTabs),
				             "Clear must disable once 0 Today tabs remain")
				precondition(coordinator.undoWorkspaceAction(),
				             "Undo must restore the cleared sole active Today tab")
				precondition(coordinator.activeSpace?.activeItemID == space2Clearable.id)
				let s2RestoredHandle = coordinator.liveHandle(for: space2Clearable.id)!

				// Clearing inactive space 2 from space 1 archives space 2's Today tab cleanly.
				coordinator.switchToSpace(space1.id)
				let clearedInactiveS2 = coordinator.clearTodayTabs(in: space2.id)
				precondition(clearedInactiveS2.count == 1 && clearedInactiveS2[0].title == "S2 Tab")
				precondition(ArchiveMockSDK.closedTabs.contains(s2RestoredHandle))
				precondition(coordinator.snapshot.spaces.first(where: { $0.id == space2.id })?.activeItemID == nil)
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

	// MARK: - Test 6: Command Bar Archive Search, Merge, Deduplication & Restore

	static func testCommandBarArchiveSearchMergeDeduplicationAndRestore() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Reading", sortOrder: 1)

		let tabDup = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Example Docs Duplicate",
			currentURL: "https://Example.com:443/docs#section",
			sortOrder: 0
		)
		let tabUnique = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space2.id,
			section: .today,
			kind: .tab,
			title: "Example Archive Notes",
			currentURL: "https://archive.example/notes",
			sortOrder: 0
		)
		let tabLocalOnly = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space2.id,
			section: .today,
			kind: .tab,
			title: "Offline Cookbook",
			currentURL: "https://cookbook.local/recipes",
			sortOrder: 1
		)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [tabDup, tabUnique, tabLocalOnly],
				setActiveSpaceID: space1.id
			)
			_ = try seedStore.archiveAndDeleteTodayItem(itemID: tabDup.id, reason: .closed)
			let uniqueArchive = try seedStore.archiveAndDeleteTodayItem(itemID: tabUnique.id, reason: .cleared)
			let localOnlyArchive = try seedStore.archiveAndDeleteTodayItem(itemID: tabLocalOnly.id, reason: .autoArchived)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let commandBar = layout.commandBar
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

				// 1. Query preserves previous suggestions while Chromium omnibar is pending (no archive-only collapse).
				// When omnibar responds with 0 candidates (done=1), the local archive match appears and is selectable.
				coordinator.perform(.newTab)
				precondition(!commandBar.isHidden)
				let zeroQueryCount = commandBar.model.snapshot.suggestions.count
				precondition(zeroQueryCount > 1)
				commandBar.model.text = "cookbook"
				commandBar.model.textChanged("cookbook")
				precondition(ArchiveMockSDK.omnibarQueries.count == 2) // initial show("") + "cookbook"
				let cookbookQueryID = ArchiveMockSDK.omnibarQueries.last!.requestID

				precondition(commandBar.model.snapshot.pending,
				             "typed query with active omnibar must stay pending instead of collapsing to archive-only rows")
				precondition(commandBar.model.snapshot.suggestions.count == zeroQueryCount,
				             "previous visible suggestions must be preserved until Chromium responds")

				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: cookbookQueryID,
					generation: 1,
					candidates: [],
					done: true
				)
				precondition(commandBar.model.snapshot.suggestions.count == 1)
				precondition(commandBar.model.snapshot.suggestions[0].kind == .archive)
				precondition(commandBar.model.snapshot.suggestions[0].title == "Offline Cookbook")
				precondition(!commandBar.model.snapshot.pending)

				// 2. Query matching both a normalized-duplicate URL and a unique archive URL, merged with omnibar candidates.
				commandBar.model.text = "example"
				commandBar.model.textChanged("example")
				let exampleQueryID = ArchiveMockSDK.omnibarQueries.last!.requestID

				// Initial partial omnibar response reveals matching archives; user explicitly selects Example Archive Notes.
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: exampleQueryID,
					generation: 1,
					candidates: [
						(id: 1, url: "https://example.com/docs", contents: "example.com/docs", description: "Example Docs Live", fillIntoEdit: "https://example.com/docs", isDefault: true, isSearch: false)
					],
					done: false
				)
				let preMergeUniqueIdx = commandBar.model.snapshot.suggestions.firstIndex { $0.title == "Example Archive Notes" }!
				commandBar.model.select(preMergeUniqueIdx)
				precondition(commandBar.hasExplicitSelection)

				// Omnibar responds with 5 candidates including canonical https://example.com/docs (duplicates tabDup) and 1 search suggestion.
				// Total must be capped at 6: 5 omnibar + 1 non-duplicate archive = 6, skipping the duplicate archive.
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: exampleQueryID,
					generation: 2,
					candidates: [
						(id: 1, url: "https://example.com/docs", contents: "example.com/docs", description: "Example Docs Live", fillIntoEdit: "https://example.com/docs", isDefault: true, isSearch: false),
						(id: 2, url: "https://search.example/?q=example", contents: "example", description: "Search", fillIntoEdit: "example", isDefault: false, isSearch: true),
						(id: 3, url: "https://one.example/", contents: "one.example", description: "One", fillIntoEdit: "https://one.example/", isDefault: false, isSearch: false),
						(id: 4, url: "https://two.example/", contents: "two.example", description: "Two", fillIntoEdit: "https://two.example/", isDefault: false, isSearch: false),
						(id: 5, url: "https://three.example/", contents: "three.example", description: "Three", fillIntoEdit: "https://three.example/", isDefault: false, isSearch: false)
					],
					done: true
				)

				let merged = commandBar.model.snapshot.suggestions
				precondition(merged.count == 6, "merged suggestions must cap at 6, got \(merged.count)")
				precondition(merged[0].kind == .web && merged[0].title == "Example Docs Live")
				precondition(merged[1].kind == .search)
				precondition(merged[5].kind == .archive && merged[5].title == "Example Archive Notes",
				             "non-duplicate archive must trail omnibar candidates")
				precondition(!merged.contains { $0.title == "Example Docs Duplicate" },
				             "normalized duplicate URL must not appear twice")
				precondition(commandBar.selectedSuggestion == 5,
				             "explicit selection must follow the selected archive entry across omnibar update")

				// 3. Submitting the selected .archive suggestion must restore the tab without calling omnibar_accept.
				commandBar.model.submit()
				precondition(ArchiveMockSDK.omnibarAcceptCalls.isEmpty,
				             "submitting an archive suggestion must NOT call omnibar_accept")
				precondition(commandBar.isHidden, "submitting an archive suggestion must dismiss command bar")
				precondition(coordinator.activeSpace?.id == space2.id,
				             "restoring archive must switch to its original space")
				precondition(coordinator.activeItem?.title == "Example Archive Notes")
				precondition(coordinator.activeItem?.currentURL == "https://archive.example/notes")
				precondition(coordinator.liveHandle(for: coordinator.activeItem!.id) != nil)
				precondition(coordinator.searchArchives(query: "", limit: 20).allSatisfy { $0.id != uniqueArchive.id },
				             "restored archive record must be consumed")

				// 4. Submitting an .omnibar suggestion calls omnibar_accept normally; local-only archive remains restorable.
				precondition(coordinator.searchArchives(query: "cookbook", limit: 10).map(\.id) == [localOnlyArchive.id])
				coordinator.perform(.newTab)
				commandBar.model.text = "one"
				commandBar.model.textChanged("one")
				let oneQueryID = ArchiveMockSDK.omnibarQueries.last!.requestID
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: oneQueryID,
					generation: 1,
					candidates: [
						(id: 42, url: "https://one.example/", contents: "one.example", description: "One", fillIntoEdit: "https://one.example/", isDefault: true, isSearch: false)
					],
					done: true
				)
				commandBar.model.select(0)
				commandBar.model.submit()
				precondition(ArchiveMockSDK.omnibarAcceptCalls.count == 1)
				precondition(ArchiveMockSDK.omnibarAcceptCalls[0].candidateID == 42)
				precondition(commandBar.isHidden)
			}
		} catch {
			preconditionFailure("testCommandBarArchiveSearchMergeDeduplicationAndRestore failed: \(error)")
		}
	}

	// MARK: - Test 7: Coordinator Delete/Clear Archives & Profile Cleanup

	static func testCoordinatorDeleteArchiveClearArchivesAndProfileIsolation() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profileA = ProfileRecord(engineKey: "alpha", name: "Alpha", sortOrder: 0)
		let profileB = ProfileRecord(engineKey: "beta", name: "Beta", sortOrder: 1)
		let spaceA = SpaceRecord(profileID: profileA.id, name: "Work", sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profileB.id, name: "Personal", sortOrder: 0)

		let tabA1 = SidebarItemRecord(
			profileID: profileA.id,
			spaceID: spaceA.id,
			section: .today,
			kind: .tab,
			title: "Alpha One",
			currentURL: "https://alpha1.example/",
			sortOrder: 0
		)
		let tabA2 = SidebarItemRecord(
			profileID: profileA.id,
			spaceID: spaceA.id,
			section: .today,
			kind: .tab,
			title: "Alpha Two",
			currentURL: "https://alpha2.example/",
			sortOrder: 1
		)
		let tabB1 = SidebarItemRecord(
			profileID: profileB.id,
			spaceID: spaceB.id,
			section: .today,
			kind: .tab,
			title: "Beta One",
			currentURL: "https://beta1.example/",
			sortOrder: 0
		)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profileA, profileB],
				spaces: [spaceA, spaceB],
				items: [tabA1, tabA2, tabB1],
				setActiveSpaceID: spaceA.id
			)
			let archiveA1 = try seedStore.archiveAndDeleteTodayItem(itemID: tabA1.id, reason: .closed)
			let archiveA2 = try seedStore.archiveAndDeleteTodayItem(itemID: tabA2.id, reason: .closed)
			let archiveB1 = try seedStore.archiveAndDeleteTodayItem(itemID: tabB1.id, reason: .closed)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				let profileAHandle = coordinator.profileHandle(for: profileA.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileAHandle)

				// Initial recentArchives reflects only active profile A.
				let initialIDs = Set(coordinator.sidebarView.model.snapshot.recentArchives.map(\.id))
				precondition(initialIDs == Set([archiveA1.id, archiveA2.id]),
				             "recentArchives must only contain active profile archives")

				// Deleting a single archive refreshes SidebarSnapshot.recentArchives immediately and leaves profile B intact.
				coordinator.deleteArchive(archiveA1.id)
				precondition(coordinator.sidebarView.model.snapshot.recentArchives.map(\.id) == [archiveA2.id],
				             "deleteArchive must immediately refresh SidebarSnapshot.recentArchives")
				let profileBAfterDelete = try store.listArchives(profileID: profileB.id)
				precondition(profileBAfterDelete.map(\.id) == [archiveB1.id])

				// Clearing archives removes remaining profile A archives without touching profile B.
				coordinator.clearArchives()
				precondition(coordinator.sidebarView.model.snapshot.recentArchives.isEmpty,
				             "clearArchives must immediately empty SidebarSnapshot.recentArchives")
				let profileBAfterClear = try store.listArchives(profileID: profileB.id)
				precondition(profileBAfterClear.map(\.id) == [archiveB1.id],
				             "clearArchives must not affect other profiles")

				// Switching to profile B shows profile B's archive.
				coordinator.switchToSpace(spaceB.id)
				let profileBHandle = coordinator.profileHandle(for: profileB.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileBHandle)
				precondition(coordinator.sidebarView.model.snapshot.recentArchives.map(\.id) == [archiveB1.id])

				// Deleting profile B while Command Bar is active cancels omnibar and resets Command Bar state.
				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let commandBar = layout.commandBar
				coordinator.perform(.newTab)
				commandBar.model.text = "beta"
				commandBar.model.textChanged("beta")
				precondition(!commandBar.isHidden && !commandBar.model.snapshot.suggestions.isEmpty)

				let cancelCountBefore = ArchiveMockSDK.omnibarCancelCount
				try coordinator.deleteProfile(profileB.id)
				precondition(ArchiveMockSDK.omnibarCancelCount == cancelCountBefore + 1,
				             "deleteProfile must cancel active omnibar before closing handle")
				precondition(commandBar.isHidden, "deleteProfile must dismiss active command bar")
				precondition(commandBar.model.snapshot.suggestions.isEmpty && commandBar.model.text.isEmpty,
				             "deleteProfile must reset CommandBarViewModel state")

				// stop() while Command Bar is open must also reset and dismiss cleanly.
				coordinator.perform(.newTab)
				commandBar.model.text = "after"
				commandBar.model.textChanged("after")
				precondition(!commandBar.isHidden)
				coordinator.stop()
				precondition(commandBar.isHidden && commandBar.model.snapshot.suggestions.isEmpty && commandBar.model.text.isEmpty,
				             "stop() must dismiss and reset CommandBarViewModel state")
			}
		} catch {
			preconditionFailure("testCoordinatorDeleteArchiveClearArchivesAndProfileIsolation failed: \(error)")
		}
	}

	// MARK: - Test 8: Pre-Omnibar Return Race vs Explicit Selection

	static func testCommandBarPreOmnibarSubmitRaceAndExplicitSelection() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabCookbook = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Cookbook Notes",
			currentURL: "https://cookbook.example/notes",
			sortOrder: 0
		)
		let tabZero = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Zero Result Archive",
			currentURL: "https://zero.example/tab",
			sortOrder: 1
		)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tabCookbook, tabZero],
				setActiveSpaceID: space.id
			)
			_ = try seedStore.archiveAndDeleteTodayItem(itemID: tabCookbook.id, reason: .closed)
			_ = try seedStore.archiveAndDeleteTodayItem(itemID: tabZero.id, reason: .closed)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let commandBar = layout.commandBar
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

				// 1. Pre-omnibar Return WITHOUT explicit selection must wait for omnibar rather than restoring archive.
				coordinator.perform(.newTab)
				commandBar.model.text = "cookbook"
				commandBar.model.textChanged("cookbook")
				let q1 = ArchiveMockSDK.omnibarQueries.last!.requestID
				precondition(commandBar.model.snapshot.pending)
				precondition(!commandBar.hasExplicitSelection)

				commandBar.model.submit()
				precondition(!commandBar.isHidden,
				             "pre-omnibar Return without explicit selection must wait for omnibar snapshot")
				precondition(coordinator.displayedItems.isEmpty,
				             "pre-omnibar Return must not restore archive prematurely")
				precondition(ArchiveMockSDK.omnibarAcceptCalls.isEmpty)

				// Empty done=0 intermediate snapshot must keep waiting.
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q1,
					generation: 1,
					candidates: [],
					done: false
				)
				precondition(!commandBar.isHidden && coordinator.displayedItems.isEmpty)

				// Omnibar responds with default candidate -> pendingSubmit submits omnibar candidate, not archive.
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q1,
					generation: 2,
					candidates: [
						(id: 77, url: "https://search.example/?q=cookbook", contents: "cookbook", description: "Search", fillIntoEdit: "cookbook", isDefault: true, isSearch: true)
					],
					done: true
				)
				precondition(commandBar.isHidden)
				precondition(ArchiveMockSDK.omnibarAcceptCalls.count == 1)
				precondition(ArchiveMockSDK.omnibarAcceptCalls[0].candidateID == 77)
				precondition(coordinator.searchArchives(query: "cookbook", limit: 10).count == 1,
				             "archive must remain unconsumed when pendingSubmit resolves to omnibar candidate")

				// 2. Explicit selection on .archive during an in-flight (done=false) omnibar update restores immediately.
				coordinator.perform(.newTab)
				commandBar.model.text = "cookbook"
				commandBar.model.textChanged("cookbook")
				let q2 = ArchiveMockSDK.omnibarQueries.last!.requestID
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q2,
					generation: 1,
					candidates: [
						(id: 78, url: "https://search.example/?q=cookbook", contents: "cookbook", description: "Search", fillIntoEdit: "cookbook", isDefault: true, isSearch: true)
					],
					done: false
				)
				let cookbookArchiveIdx = commandBar.model.snapshot.suggestions.firstIndex { $0.kind == .archive }!
				commandBar.model.select(cookbookArchiveIdx)
				precondition(commandBar.hasExplicitSelection)
				commandBar.model.submit()

				precondition(commandBar.isHidden, "explicit selection on archive must submit immediately")
				precondition(ArchiveMockSDK.omnibarAcceptCalls.count == 1,
				             "restoring explicitly selected archive must not call omnibar_accept")
				precondition(coordinator.activeItem?.title == "Cookbook Notes")
				precondition(coordinator.searchArchives(query: "cookbook", limit: 10).isEmpty)

				// 3. Pre-omnibar Return without explicit selection resolves to archive when omnibar finishes with 0 candidates.
				coordinator.perform(.newTab)
				commandBar.model.text = "zero"
				commandBar.model.textChanged("zero")
				let q3 = ArchiveMockSDK.omnibarQueries.last!.requestID
				commandBar.model.submit()
				precondition(!commandBar.isHidden && coordinator.activeItem?.title != "Zero Result Archive")

				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q3,
					generation: 1,
					candidates: [],
					done: true
				)
				precondition(commandBar.isHidden)
				precondition(coordinator.activeItem?.title == "Zero Result Archive")
				precondition(coordinator.searchArchives(query: "zero", limit: 10).isEmpty)
			}
		} catch {
			preconditionFailure("testCommandBarPreOmnibarSubmitRaceAndExplicitSelection failed: \(error)")
		}
	}

	// MARK: - Test 9: Six-Candidate Arrival Preserves Explicit Archive & Resets Stale Selection

	static func testCommandBarExplicitArchivePreservedAcrossSixOmnibarCandidatesAndResetOnEviction() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let alphaTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Alpha Archive",
			currentURL: "https://alpha.archive.example/page",
			sortOrder: 0
		)
		let betaTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Beta Archive",
			currentURL: "https://beta.archive.example/page",
			sortOrder: 1
		)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [alphaTab, betaTab],
				setActiveSpaceID: space.id
			)
			_ = try seedStore.archiveAndDeleteTodayItem(itemID: alphaTab.id, reason: .closed)
			_ = try seedStore.archiveAndDeleteTodayItem(itemID: betaTab.id, reason: .closed)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: profileHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let commandBar = layout.commandBar
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

				// 1. Explicitly select the 2nd archive match ("Beta Archive"), then receive 6 distinct omnibar candidates.
				coordinator.perform(.newTab)
				commandBar.model.text = "archive"
				commandBar.model.textChanged("archive")
				let q1 = ArchiveMockSDK.omnibarQueries.last!.requestID
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q1,
					generation: 1,
					candidates: [
						(1, "https://one.example/", "one.example", "One", "https://one.example/", true, false)
					],
					done: false
				)
				let betaIdx = commandBar.model.snapshot.suggestions.firstIndex { $0.title == "Beta Archive" }!
				commandBar.model.select(betaIdx)
				precondition(commandBar.hasExplicitSelection)

				let sixDistinctCandidates: [(id: UInt64, url: String, contents: String, description: String, fillIntoEdit: String, isDefault: Bool, isSearch: Bool)] = [
					(1, "https://one.example/", "one.example", "One", "https://one.example/", true, false),
					(2, "https://two.example/", "two.example", "Two", "https://two.example/", false, false),
					(3, "https://three.example/", "three.example", "Three", "https://three.example/", false, false),
					(4, "https://four.example/", "four.example", "Four", "https://four.example/", false, false),
					(5, "https://five.example/", "five.example", "Five", "https://five.example/", false, false),
					(6, "https://six.example/", "six.example", "Six", "https://six.example/", false, false)
				]
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q1,
					generation: 2,
					candidates: sixDistinctCandidates,
					done: true
				)

				let merged = commandBar.model.snapshot.suggestions
				precondition(merged.count == 6)
				precondition(merged[5].kind == .archive && merged[5].title == "Beta Archive",
				             "explicitly selected archive must keep a reserved slot even when 6 omnibar candidates arrive")
				precondition(commandBar.selectedSuggestion == 5 && commandBar.hasExplicitSelection)

				// Submitting restores Beta Archive without calling omnibar_accept.
				commandBar.model.submit()
				precondition(ArchiveMockSDK.omnibarAcceptCalls.isEmpty)
				precondition(coordinator.activeItem?.title == "Beta Archive")

				// 2. Explicitly select Alpha Archive, then receive an omnibar candidate with the SAME canonical URL (deduplicating Alpha Archive out).
				// Selection falls back to index 0, so explicitSelection MUST reset to false.
				coordinator.perform(.newTab)
				commandBar.model.text = "alpha"
				commandBar.model.textChanged("alpha")
				let q2 = ArchiveMockSDK.omnibarQueries.last!.requestID
				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q2,
					generation: 1,
					candidates: [
						(11, "https://other.example/", "other.example", "Other", "https://other.example/", true, false)
					],
					done: false
				)
				let alphaIdx = commandBar.model.snapshot.suggestions.firstIndex { $0.title == "Alpha Archive" }!
				commandBar.model.select(alphaIdx)
				precondition(commandBar.hasExplicitSelection)

				ArchiveMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: q2,
					generation: 2,
					candidates: [
						(10, "https://alpha.archive.example/page", "alpha.archive.example/page", "Alpha Live", "https://alpha.archive.example/page", true, false),
						(11, "https://other.example/", "other.example", "Other", "https://other.example/", false, false)
					],
					done: true
				)

				precondition(commandBar.model.snapshot.suggestions[0].kind == .web)
				precondition(commandBar.selectedSuggestion == 0)
				precondition(!commandBar.hasExplicitSelection,
				             "explicitSelection must reset to false when the previously selected entry is replaced by fallback index 0")

				// Direct CommandBarViewModel.update(..., preserveExplicitSelection: false) also clears explicitSelection.
				commandBar.model.select(1)
				precondition(commandBar.hasExplicitSelection)
				commandBar.updateSuggestions(
					[CommandBarSuggestion(title: "Fallback", detail: "example.com", isSearch: false)],
					selectedIndex: 0,
					preserveExplicitSelection: false
				)
				precondition(!commandBar.hasExplicitSelection && commandBar.selectedSuggestion == 0)
			}
		} catch {
			preconditionFailure("testCommandBarExplicitArchivePreservedAcrossSixOmnibarCandidatesAndResetOnEviction failed: \(error)")
		}
	}

	// MARK: - Test 10: Date-Grouped Archives, Full-Height Library Expansion & Spaces Card Switcher

	static func testArchiveDateGroupingAndFullHeightLibrarySpacesSwitcher() {
		var utcCalendar = Calendar(identifier: .gregorian)
		utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let referenceNow = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 15, minute: 0))!
		let yesterday = utcCalendar.date(byAdding: .day, value: -1, to: referenceNow)!
		let earlierThisYear = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 11, minute: 0))!
		let priorYear = utcCalendar.date(from: DateComponents(year: 2025, month: 11, day: 5, hour: 9, minute: 30))!

		let profileID = UUID()
		let a1 = ArchiveRecord(profileID: profileID, url: "https://today.example", title: "Today", reason: .closed, archivedAt: referenceNow)
		let a2 = ArchiveRecord(profileID: profileID, url: "https://yesterday.example", title: "Yesterday", reason: .autoArchived, archivedAt: yesterday)
		let a3 = ArchiveRecord(profileID: profileID, url: "https://earlier.example", title: "Earlier", reason: .cleared, archivedAt: earlierThisYear)
		let a4 = ArchiveRecord(profileID: profileID, url: "https://prior.example", title: "Prior", reason: .closed, archivedAt: priorYear)

		let sections = SidebarRecentArchivesView.groupByDate([a1, a2, a3, a4], relativeTo: referenceNow, calendar: utcCalendar)
		precondition(
			sections.map(\.title) == ["Today", "Yesterday", "Thursday, Dec 10", "Nov 5, 2025"],
			"archived tabs must group cleanly by date; got \(sections.map(\.title))"
		)
		precondition(sections[0].archives.map(\.id) == [a1.id])

		// Library left icon rail exposes Media, Downloads, Spaces, Archived Tabs (History stays accessible via Cmd+Y).
		precondition(SidebarLibraryTab.railTabs == [.media, .downloads, .spaces, .archives],
		             "Library icon rail must expose Media, Downloads, Spaces, and Archived Tabs")
		precondition(SidebarLibraryTab.railTabs.map(\.title) == ["Media", "Downloads", "Spaces", "Archived Tabs"])
		precondition(SidebarLibraryTab.allCases.contains(.history), "History tab must remain accessible via Cmd+Y/menu")

		// Archived Tabs clean display URL and inline filter logic (Auto-Closed / Manually Closed + Space chips).
		precondition(SidebarRecentArchivesView.cleanDisplayURL(for: "https://www.deepseek.com/en/harness") == "deepseek.com/en/harness")
		precondition(SidebarRecentArchivesView.cleanDisplayURL(for: "file:///tmp/test.png") == "file:///tmp/test.png")
		let filterSpaceA = UUID()
		let filterSpaceB = UUID()
		let archAutoA = ArchiveRecord(profileID: profileID, spaceID: filterSpaceA, url: "https://a.example", title: "Auto A", reason: .autoArchived, archivedAt: referenceNow)
		let archManualA = ArchiveRecord(profileID: profileID, spaceID: filterSpaceA, url: "https://b.example", title: "Manual A", reason: .closed, archivedAt: referenceNow)
		let archManualB = ArchiveRecord(profileID: profileID, spaceID: filterSpaceB, url: "https://c.example", title: "Manual B", reason: .cleared, archivedAt: referenceNow)
		precondition(
			SidebarRecentArchivesView.filteredArchives([archAutoA, archManualA, archManualB], matching: "", closeKinds: [.autoClosed], spaceIDs: []).map(\.id) == [archAutoA.id]
		)
		precondition(
			SidebarRecentArchivesView.filteredArchives([archAutoA, archManualA, archManualB], matching: "", closeKinds: [.manuallyClosed], spaceIDs: [filterSpaceB]).map(\.id) == [archManualB.id]
		)

		// SidebarPresentation uses compact drawer (~340pt) for Downloads/Archives/Media and near full-window (containerWidth - 48pt) for Spaces.
		var presentation = SidebarPresentation()
		precondition(presentation.effectiveWidth(containerWidth: 1200) == presentation.width)
		presentation.pinned = false
		presentation.hasActiveTab = true
		precondition(!presentation.visible)
		presentation.setLibraryPresented(true, expandsFullWindow: false)
		precondition(presentation.visible, "presenting Library must keep floating sidebar visible")
		precondition(presentation.effectiveStageDocked, "presenting Library from unpinned sidebar must push stage right")
		precondition(
			presentation.effectiveWidth(containerWidth: 1200) == SidebarPresentation.libraryCompactWidth,
			"Compact Library tabs must expand sidebar to ~340pt"
		)
		precondition(
			presentation.effectiveWidth(containerWidth: 500) == 320,
			"Compact Library width must leave stage visible in narrow windows"
		)
		presentation.setLibraryPresented(true, expandsFullWindow: true)
		precondition(
			presentation.effectiveWidth(containerWidth: 1200) == 1200 - SidebarPresentation.libraryStagePeekSliverWidth,
			"Spaces Library tab must expand to containerWidth - 48pt stage peek sliver"
		)

		// End-to-end coordinator check: Spaces card switcher exposes all spaces' pinned folders/tabs & Today tabs,
		// dynamic width transitions, unpinned round-trip, persisted selectedLibraryTab, Space reorder, and peek indicator.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: referenceNow)
		var space1 = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "sparkles", theme: .ocean, sortOrder: 0, createdAt: referenceNow)
		var space2 = SpaceRecord(profileID: profile.id, name: "Fun", iconName: "leaf", theme: .forest, sortOrder: 1, createdAt: referenceNow)

		let s1Folder = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .pinned, kind: .folder, title: "Docs", sortOrder: 0, createdAt: referenceNow)
		let s1PinnedTab = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, parentFolderID: s1Folder.id, section: .pinned, kind: .tab, title: "Spec", anchorURL: "https://spec.example/", sortOrder: 0, createdAt: referenceNow)
		let s1TodayTab = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Whiteboard", currentURL: "https://board.example/", sortOrder: 0, createdAt: referenceNow)
		let s2PinnedTab = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .pinned, kind: .tab, title: "Music", anchorURL: "https://music.example/", sortOrder: 0, createdAt: referenceNow)
		let s2TodayTab = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "Video", currentURL: "https://video.example/", sortOrder: 0, createdAt: referenceNow)
		space1.activeItemID = s1TodayTab.id
		space2.activeItemID = s2TodayTab.id

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()
		let prefSuite = "riarc.test.library.\(UUID().uuidString)"
		let testDefaults = UserDefaults(suiteName: prefSuite)!
		defer { testDefaults.removePersistentDomain(forName: prefSuite) }
		let testPrefs = BrowserPreferences(userDefaults: testDefaults)

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [s1Folder, s1PinnedTab, s1TodayTab, s2PinnedTab, s2TodayTab],
				setActiveSpaceID: space1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					preferences: testPrefs,
					now: { referenceNow }
				)
				defer { coordinator.stop() }

				let layout = coordinator.layout
				layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
				layout.layoutSubtreeIfNeeded()
				let normalSidebarWidth = layout.sidebar.frame.width
				let normalStageWidth = layout.stage.frame.width
				let trafficBefore = layout.sidebar.trafficLightHost.frame

				// Manage Spaces action opens Library directly to .spaces and expands near full-window with clickable stage peek sliver.
				let menuActions = SidebarSpaceMenuActions(
					onChangeIcon: {},
					onRename: {},
					onEditTheme: {},
					onSelectProfile: { _ in },
					onNewProfile: {},
					onNewFolder: {},
					onExportIntoSpace: { _ in },
					onManageSpaces: { layout.sidebar.model.openLibrary(tab: .spaces) },
					onDeleteSpace: {}
				)
				menuActions.onManageSpaces?()
				layout.layoutSubtreeIfNeeded()

				precondition(layout.sidebar.model.isLibraryPresented && layout.sidebar.model.selectedLibraryTab == .spaces,
				             "Manage Spaces action must open Library directly to Spaces tab")
				precondition(testPrefs.selectedLibraryTabRawValue == "spaces",
				             "selecting Spaces tab must persist selectedLibraryTab")
				precondition(layout.sidebar.frame.width > 1000,
				             "Spaces tab must expand near full-window width")
				precondition(layout.isLibraryStageDismissOverlayVisible,
				             "Spaces tab must expose clickable stage peek sliver overlay")
				precondition(layout.stage.frame.width < normalStageWidth,
				             "expanding Library must narrow content stage beside it")
				precondition(layout.sidebar.trafficLightHost.frame == trafficBefore,
				             "expanding Library must preserve trafficLightHost.frame geometry untouched")

				// Switching from Spaces to Downloads contracts Library smoothly to compact drawer (~340pt) and hides peek dismiss overlay.
				layout.sidebar.model.selectedLibraryTab = .downloads
				layout.layoutSubtreeIfNeeded()
				precondition(abs(layout.sidebar.frame.width - SidebarPresentation.libraryCompactWidth) < 1.0,
				             "Downloads tab must use compact drawer width")
				precondition(!layout.isLibraryStageDismissOverlayVisible,
				             "compact Library tab must not show full-window stage dismiss overlay")
				precondition(testPrefs.selectedLibraryTabRawValue == "downloads")

				// Verify Spaces card switcher receives live preview data for BOTH active and inactive spaces.
				let previews = layout.sidebar.model.spaceCardPreviews()
				precondition(previews.count == 2)
				precondition(previews[0].space.id == space1.id && previews[0].space.theme == .ocean)
				precondition(previews[0].pinnedNodes.map(\.id) == [s1Folder.id])
				precondition(previews[0].pinnedNodes[0].children.map(\.id) == [s1PinnedTab.id])
				precondition(previews[0].todayNodes.map(\.id) == [s1TodayTab.id])
				precondition(previews[0].activeItemID == s1TodayTab.id)

				precondition(previews[1].space.id == space2.id && previews[1].space.theme == .forest)
				precondition(previews[1].pinnedNodes.map(\.id) == [s2PinnedTab.id])
				precondition(previews[1].todayNodes.map(\.id) == [s2TodayTab.id])
				precondition(previews[1].activeItemID == s2TodayTab.id)

				// Compound Split View row grouping helper combines split siblings into one row.
				let splitGroupID = UUID()
				let splitRows = SpaceCardDisplayRow.buildRows(from: [
					SidebarTreeNode(id: UUID(), kind: .tab, title: "Left", section: .today, splitGroupID: splitGroupID, splitOrder: 0),
					SidebarTreeNode(id: UUID(), kind: .tab, title: "Right", section: .today, splitGroupID: splitGroupID, splitOrder: 1)
				])
				precondition(splitRows.count == 1, "split siblings must collapse into a single compound row")

				// Drag-to-reorder Spaces persists via WorkspaceStore.reorderSpaces.
				layout.sidebar.model.reorderSpaces([space2.id, space1.id])
				precondition(
					layout.sidebar.model.spaceCardPreviews().map(\.id) == [space2.id, space1.id],
					"reordering Spaces must persist new order immediately"
				)

				// Per-space Clear Today button clears the target inactive space's Today tabs without touching active space.
				layout.sidebar.model.clearTodayTabs(inSpace: space2.id)
				let afterClearPreviews = layout.sidebar.model.spaceCardPreviews()
				let space2Preview = afterClearPreviews.first { $0.id == space2.id }!
				let space1Preview = afterClearPreviews.first { $0.id == space1.id }!
				precondition(space2Preview.todayNodes.isEmpty, "per-space Clear must archive target space's Today tabs")
				precondition(space1Preview.todayNodes.count == 1, "per-space Clear must leave other spaces untouched")

				// Exiting Library restores original sidebar and stage widths.
				layout.sidebar.model.closeLibrary()
				layout.layoutSubtreeIfNeeded()
				precondition(!layout.sidebar.model.isLibraryPresented)
				precondition(abs(layout.sidebar.frame.width - normalSidebarWidth) < 0.5,
				             "closing Library must restore normal sidebar width")
				precondition(abs(layout.stage.frame.width - normalStageWidth) < 0.5,
				             "closing Library must restore normal stage width")

				// Unpinned floating sidebar -> open Library pushes stage right -> close Library restores unpinned state & full stage!
				coordinator.perform(.toggleSidebar)
				layout.stepDockingTransition(progress: 1.0)
				layout.layoutSubtreeIfNeeded()
				precondition(!layout.presentation.pinned && !layout.sidebar.model.isSidebarPinned,
				             "unpinning sidebar must sync model.isSidebarPinned = false")
				let unpinnedStageMinX = layout.stage.frame.minX
				let unpinnedStageWidth = layout.stage.frame.width
				precondition(abs(unpinnedStageMinX - ArcLayoutContainerView.stageInset) < 0.5,
				             "unpinned hidden sidebar must expand stage to full width")

				layout.sidebar.model.toggleLibrary()
				layout.layoutSubtreeIfNeeded()
				precondition(layout.sidebar.model.isLibraryPresented && layout.sidebar.model.selectedLibraryTab == .downloads,
				             "reopening Library via toggleLibrary must restore persisted selectedLibraryTab")
				precondition(!layout.presentation.pinned, "opening Library from unpinned sidebar must preserve unpinned state")
				precondition(layout.stage.frame.minX > unpinnedStageMinX + 200,
				             "opening Library from unpinned sidebar must push stage right")
				precondition(layout.sidebarResizeHandle.isHidden,
				             "opening Library must hide sidebarResizeHandle")

				// Verify smooth animated width transition from compact Downloads (340pt) to full-window Spaces (1152pt),
				// and confirm window resize dynamically tracks the 48pt peek sliver once animationDidEnd clears libraryAnimation.
				let animContainer = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
				var animPres = SidebarPresentation()
				animPres.setLibraryPresented(true, expandsFullWindow: false)
				animContainer.apply(animPres, animated: false)
				let compactAnimWidth = animContainer.sidebar.frame.width
				animPres.setLibraryPresented(true, expandsFullWindow: true)
				animContainer.apply(animPres, animated: true)
				animContainer.stepLibraryTransition(progress: 0.5)
				let midTransitionWidth = animContainer.sidebar.frame.width
				animContainer.stepLibraryTransition(progress: 1.0)
				let finalSpacesWidth = animContainer.sidebar.frame.width
				precondition(midTransitionWidth > compactAnimWidth && midTransitionWidth < finalSpacesWidth,
				             "switching Library tabs must smoothly interpolate width between compact (\(compactAnimWidth)) and Spaces (\(finalSpacesWidth)), got \(midTransitionWidth)")
				precondition(!animContainer.isLibraryTransitionAnimating,
				             "completing Library transition via animationDidEnd must clear active libraryAnimation")

				animContainer.frame = NSRect(x: 0, y: 0, width: 1440, height: 760)
				animContainer.layoutSubtreeIfNeeded()
				let expectedResizedSpacesWidth = 1440 - SidebarPresentation.libraryStagePeekSliverWidth
				precondition(abs(animContainer.sidebar.frame.width - expectedResizedSpacesWidth) < 1.0,
				             "window resize after animated Library transition must update width dynamically to preserve 48pt peek sliver; expected \(expectedResizedSpacesWidth), got \(animContainer.sidebar.frame.width)")

				// Unpinned Spaces Carousel dismissal must evaluate hover retention against the post-dismiss
				// target sidebar width (280pt), NOT the pre-dismiss full-window carousel width (1152pt).
				let unpinnedContainer = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
				var unpinnedPres = SidebarPresentation()
				unpinnedPres.hasActiveTab = true
				unpinnedPres.togglePinned()
				unpinnedPres.setHovered(true)
				unpinnedContainer.apply(unpinnedPres, animated: false)
				unpinnedContainer.sidebar.model.openLibrary(tab: .spaces)
				unpinnedContainer.layoutSubtreeIfNeeded()
				precondition(unpinnedContainer.presentation.libraryPresented && unpinnedContainer.presentation.libraryExpandsFullWindow)

				// Pointer at x = 600 (inside 1152pt carousel, outside 280pt sidebar) -> dismissing clears hover!
				unpinnedContainer.sidebar.recordPointerLocation(inWindow: NSPoint(x: 600, y: 380))
				unpinnedContainer.sidebar.model.closeLibrary()
				unpinnedContainer.layoutSubtreeIfNeeded()
				precondition(!unpinnedContainer.presentation.hovered && !unpinnedContainer.presentation.visible,
				             "closing unpinned Spaces Carousel with pointer at x=600 must clear hover and hide sidebar")

				// Pointer at x = 120 (inside 280pt sidebar) -> dismissing retains hover!
				unpinnedPres = unpinnedContainer.presentation
				unpinnedPres.setHovered(true)
				unpinnedContainer.apply(unpinnedPres, animated: false)
				unpinnedContainer.sidebar.model.openLibrary(tab: .spaces)
				unpinnedContainer.layoutSubtreeIfNeeded()
				unpinnedContainer.sidebar.recordPointerLocation(inWindow: NSPoint(x: 120, y: 380))
				unpinnedContainer.sidebar.model.closeLibrary()
				unpinnedContainer.layoutSubtreeIfNeeded()
				precondition(unpinnedContainer.presentation.hovered && unpinnedContainer.presentation.visible,
				             "closing unpinned Spaces Carousel with pointer at x=120 inside target sidebar width must retain hover")

				// Localized macOS screenshot prefixes classify properly as .screenshot.
				precondition(LocalMediaScanner.classifyMediaKind(fileName: "\u{622A}\u{5C4F}2026-12-15 04.00.00.png", pathExtension: "png") == .screenshot)
				precondition(LocalMediaScanner.classifyMediaKind(fileName: "\u{30B9}\u{30AF}\u{30EA}\u{30FC}\u{30F3}\u{30B7}\u{30E7}\u{30C3}\u{30C8} 2026-12-15.png", pathExtension: "png") == .screenshot)
				precondition(LocalMediaScanner.classifyMediaKind(fileName: "Bildschirmfoto 2026-12-15.png", pathExtension: "png") == .screenshot)
				precondition(LocalMediaScanner.classifyMediaKind(fileName: "Capture d\u{2019}\u{00E9}cran 2026-12-15.png", pathExtension: "png") == .screenshot)
				precondition(LocalMediaScanner.classifyMediaKind(fileName: "CustomSnap 2026.png", pathExtension: "png", customScreenshotPrefix: "CustomSnap") == .screenshot)

				// Toggling a folder in an inactive Space card does not switch active space.
				let activeSpaceBeforeFolderToggle = coordinator.activeSpace?.id
				let inactiveSpaceID = (activeSpaceBeforeFolderToggle == space1.id) ? space2.id : space1.id
				let inactiveFolder = SidebarItemRecord(
					profileID: profile.id,
					spaceID: inactiveSpaceID,
					section: .pinned,
					kind: .folder,
					title: "Inactive Folder",
					isCollapsed: true,
					sortOrder: 5
				)
				try! store.insertItem(inactiveFolder)
				try! coordinator.reloadSnapshot()
				layout.sidebar.model.toggleFolderCollapsed(inactiveFolder.id)
				precondition(coordinator.activeSpace?.id == activeSpaceBeforeFolderToggle,
				             "expanding/collapsing a folder preview inside an inactive space card must not switch active space")
				precondition(coordinator.state.item(for: inactiveFolder.id)?.isCollapsed == false,
				             "folder collapsed state must toggle in inactive space")

				layout.sidebar.model.closeLibrary()
				layout.layoutSubtreeIfNeeded()
				precondition(!layout.sidebar.model.isLibraryPresented)
				precondition(!layout.presentation.pinned && !layout.presentation.visible,
				             "closing Library opened from unpinned sidebar must restore unpinned hidden state")
				precondition(abs(layout.stage.frame.minX - unpinnedStageMinX) < 0.5,
				             "closing Library opened from unpinned sidebar must restore stage leading edge")
				precondition(abs(layout.stage.frame.width - unpinnedStageWidth) < 0.5,
				             "closing Library opened from unpinned sidebar must restore full stage width")
			}
		} catch {
			preconditionFailure("testArchiveDateGroupingAndFullHeightLibrarySpacesSwitcher failed: \(error)")
		}
	}
	// MARK: - Test 11: Library Spaces Board Geometry, Cross-Space Move, Archive Visibility & Filter Parity

	static func testLibrarySpacesBoardGeometryCrossSpaceMoveArchiveVisibilityAndFilterParity() {
		// 1. SpaceBoardLayoutMetrics: centering when cards + trailing '+' button fit vs horizontal scroll on overflow.
		let wideViewport = CGSize(width: 1400, height: 820)
		let centered = SpaceBoardLayoutMetrics.solve(cardCount: 3, viewportSize: wideViewport)
		let expectedThreeCardsWidth = 3 * SidebarSpacesCardSwitcherView.cardWidth + 2 * SidebarSpacesCardSwitcherView.cardSpacing
		let expectedThreeGroupWidth = expectedThreeCardsWidth
			+ SidebarSpacesCardSwitcherView.newSpaceButtonLeadingGap
			+ SidebarSpacesCardSwitcherView.newSpaceButtonDiameter
		precondition(centered.isCentered,
		             "board with 3 cards and trailing New Space button must center inside wide viewport")
		precondition(abs(centered.groupWidth - expectedThreeGroupWidth) < 0.01,
		             "groupWidth must include all Space cards, gaps, and trailing circular New Space button")
		precondition(abs((centered.horizontalPadding * 2 + centered.groupWidth) - wideViewport.width) < 0.01,
		             "centered board must distribute equal leading and trailing margins around cards + New Space button")
		precondition(abs(centered.cardHeight - (wideViewport.height - (SidebarSpacesCardSwitcherView.topShadowPadding + SidebarSpacesCardSwitcherView.bottomShadowPadding))) < 0.01,
		             "cardHeight must fill viewport height minus top and bottom board margins")

		let overflowViewport = CGSize(width: 1100, height: 820)
		let overflowing = SpaceBoardLayoutMetrics.solve(cardCount: 7, viewportSize: overflowViewport)
		precondition(!overflowing.isCentered,
		             "board with 7 cards must switch to left-aligned horizontal scrolling when overflowing viewport")
		precondition(overflowing.horizontalPadding == SidebarSpacesCardSwitcherView.horizontalShadowPadding,
		             "overflowing board must preserve exact leading/trailing horizontal padding")
		precondition(overflowing.contentWidth > overflowViewport.width,
		             "overflowing board contentWidth must exceed viewport width for horizontal scrolling")

		let emptyBoard = SpaceBoardLayoutMetrics.solve(cardCount: 0, viewportSize: wideViewport)
		precondition(emptyBoard.isCentered && emptyBoard.groupWidth == SidebarSpacesCardSwitcherView.newSpaceButtonDiameter,
		             "empty board must center the trailing circular New Space button")

		// 2. SpaceCardDropPlanner: cross-space tab/folder drops, folder nesting, and no-op rejection.
		let spaceA = UUID()
		let spaceB = UUID()
		let folderA = UUID()
		let folderB = UUID()
		let tab1 = UUID()

		let encoded = SpaceCardDropPlanner.encodePayload(itemID: tab1)
		precondition(SpaceCardDropPlanner.decodeItemID(from: encoded) == tab1,
		             "SpaceCardDropPlanner payload encode/decode must round-trip item UUID")
		precondition(SpaceCardDropPlanner.decodeItemID(from: "unrelated-text") == nil)

		let todayDrag = SpaceCardDropPlanner.DragPayload(
			itemID: tab1,
			sourceSpaceID: spaceA,
			sourceSection: .today,
			sourceParentFolderID: nil,
			kind: .tab
		)
		precondition(SpaceCardDropPlanner.resolveMove(payload: todayDrag, destination: .today(spaceID: spaceA)) == nil,
		             "dropping a Today tab back into its own Space Today zone must be a no-op")
		precondition(
			SpaceCardDropPlanner.resolveMove(payload: todayDrag, destination: .today(spaceID: spaceB))
				== SpaceCardDropPlanner.ResolvedMove(itemID: tab1, targetSpaceID: spaceB, section: .today, parentFolderID: nil),
			"dragging a Today tab onto another Space card must move it into that Space's Today section"
		)
		precondition(
			SpaceCardDropPlanner.resolveMove(payload: todayDrag, destination: .pinned(spaceID: spaceB))
				== SpaceCardDropPlanner.ResolvedMove(itemID: tab1, targetSpaceID: spaceB, section: .pinned, parentFolderID: nil),
			"dragging a Today tab onto another Space's Pinned zone must pin it in that Space"
		)
		precondition(
			SpaceCardDropPlanner.resolveMove(payload: todayDrag, destination: .folder(spaceID: spaceB, folderID: folderB))
				== SpaceCardDropPlanner.ResolvedMove(itemID: tab1, targetSpaceID: spaceB, section: .pinned, parentFolderID: folderB),
			"dragging a tab onto a Folder row inside another Space must move it into that folder"
		)

		let pinnedFolderDrag = SpaceCardDropPlanner.DragPayload(
			itemID: folderA,
			sourceSpaceID: spaceA,
			sourceSection: .pinned,
			sourceParentFolderID: nil,
			kind: .folder
		)
		precondition(SpaceCardDropPlanner.resolveMove(payload: pinnedFolderDrag, destination: .folder(spaceID: spaceA, folderID: folderA)) == nil,
		             "dropping a folder onto itself must be rejected")
		precondition(
			SpaceCardDropPlanner.resolveMove(payload: pinnedFolderDrag, destination: .today(spaceID: spaceB))
				== SpaceCardDropPlanner.ResolvedMove(itemID: folderA, targetSpaceID: spaceB, section: .pinned, parentFolderID: nil),
			"dragging a pinned folder onto another Space card must land in the destination Space's Pinned section"
		)

		// 3. Unified Library header metrics & filter parity across Downloads, Archived Tabs, Media, and History.
		precondition(LibrarySearchFilterBarMetrics.headerControlHeight == 36,
		             "Library search and Filter controls must match Downloads' 36pt height")
		precondition(LibrarySearchFilterBarMetrics.headerCornerRadius == 10,
		             "Library search and Filter controls must share 10pt corner radius")
		precondition(LibrarySearchFilterBarMetrics.outerPadding == 12,
		             "Library panels must share 12pt outer padding")
		precondition(LibrarySearchFilterBarMetrics.drawerAnimation(reduceMotion: true) == nil,
		             "Library filter drawer must suppress animation under Reduce Motion")
		precondition(LibrarySearchFilterBarMetrics.drawerAnimation(reduceMotion: false) != nil,
		             "Library filter drawer must animate expand/collapse when Reduce Motion is off")

		// HistoryTimeRangeFilter bucketing parity.
		var utcCalendar = Calendar(identifier: .gregorian)
		utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let refDate = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 14))!
		let todayEntry = HistoryStreamItem(url: "https://today.example", title: "Today", visitedAt: refDate, visitTimeMicroseconds: 1, visitCount: 1, fallbackRecordID: nil)
		let yesterdayEntry = HistoryStreamItem(url: "https://yesterday.example", title: "Yesterday", visitedAt: utcCalendar.date(byAdding: .day, value: -1, to: refDate)!, visitTimeMicroseconds: 2, visitCount: 1, fallbackRecordID: nil)
		let weekEntry = HistoryStreamItem(url: "https://week.example", title: "Week", visitedAt: utcCalendar.date(byAdding: .day, value: -4, to: refDate)!, visitTimeMicroseconds: 3, visitCount: 1, fallbackRecordID: nil)
		let olderEntry = HistoryStreamItem(url: "https://older.example", title: "Older", visitedAt: utcCalendar.date(byAdding: .day, value: -14, to: refDate)!, visitTimeMicroseconds: 4, visitCount: 1, fallbackRecordID: nil)
		let historySections = SidebarHistoryViewModel.groupByDay([todayEntry, yesterdayEntry, weekEntry, olderEntry], relativeTo: refDate, calendar: utcCalendar)
		let todayOnly = SidebarHistoryView.filteredSections(historySections, timeRanges: [.today], relativeTo: refDate, calendar: utcCalendar)
		precondition(todayOnly.flatMap(\.entries).map(\.url) == ["https://today.example"])
		let yesterdayAndOlder = SidebarHistoryView.filteredSections(historySections, timeRanges: [.yesterday, .older], relativeTo: refDate, calendar: utcCalendar)
		precondition(yesterdayAndOlder.flatMap(\.entries).map(\.url) == ["https://yesterday.example", "https://older.example"])

		// Active-profile Space filter parity for Archived Tabs.
		let profile1ID = UUID()
		let profile2ID = UUID()
		let sP1 = SidebarSpaceItem(id: UUID(), profileID: profile1ID, profileName: "Default", name: "Explore", iconName: "", theme: .default, isActive: true)
		let sP2 = SidebarSpaceItem(id: UUID(), profileID: profile2ID, profileName: "Work", name: "English", iconName: "", theme: .default, isActive: false)
		precondition(SidebarRecentArchivesView.filterableSpaces(from: [sP1, sP2], activeProfileID: profile1ID).map(\.id) == [sP1.id],
		             "Archived Tabs Space filter must only expose Spaces belonging to the active profile")

		// Space card appearance: Profile pill ink contrast across light/dark/colored cards,
		// solid paintbrush icon, dashed icon hover frame, and flat non-white resting tab rows.
		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let pastelLavender = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.92, green: 0.84, blue: 0.96, alpha: 1.0)],
			intensityFactor: 0.75,
			noiseFactor: 0.0,
			isVibrant: false,
			appearance: "light"
		)
		let darkBurgundy = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.24, green: 0.10, blue: 0.14, alpha: 1.0)],
			intensityFactor: 0.85,
			noiseFactor: 0.0,
			isVibrant: false,
			appearance: "dark"
		)

		let lightDefaultPill = SpaceCardAppearance.profilePillStyle(
			for: .default,
			effectiveAppearance: lightAppearance,
			isHovered: false
		)
		let pastelPill = SpaceCardAppearance.profilePillStyle(
			for: pastelLavender,
			effectiveAppearance: darkAppearance,
			isHovered: false
		)
		let darkPill = SpaceCardAppearance.profilePillStyle(
			for: darkBurgundy,
			effectiveAppearance: lightAppearance,
			isHovered: false
		)
		precondition(!lightDefaultPill.isDarkCard && !pastelPill.isDarkCard && darkPill.isDarkCard,
		             "Space card Profile pill polarity must track each card's own resolved surface luminance")
		let lightTextLum = (lightDefaultPill.text.usingColorSpace(.sRGB) ?? lightDefaultPill.text).brightnessComponent
		let pastelTextLum = (pastelPill.text.usingColorSpace(.sRGB) ?? pastelPill.text).brightnessComponent
		let darkTextLum = (darkPill.text.usingColorSpace(.sRGB) ?? darkPill.text).brightnessComponent
		precondition(lightTextLum < 0.2 && pastelTextLum < 0.2,
		             "light and pastel Space card Profile pills must use dark readable ink (never white-on-light)")
		precondition(darkTextLum > 0.8,
		             "dark Space card Profile pill must use light readable ink")
		precondition(SpaceCardAppearance.themeButtonSymbolName == "paintbrush.pointed.fill",
		             "Space card theme trigger must use solid Arc paintbrush symbol")
		precondition(!SpaceCardAppearance.showsDashedIconFrame(isHeaderHovered: false, isIconHovered: false, isIconPickerPresented: false))
		precondition(SpaceCardAppearance.showsDashedIconFrame(isHeaderHovered: true, isIconHovered: false, isIconPickerPresented: false))
		precondition(SpaceCardAppearance.showsDashedIconFrame(isHeaderHovered: false, isIconHovered: true, isIconPickerPresented: false))
		precondition(SpaceCardAppearance.showsDashedIconFrame(isHeaderHovered: false, isIconHovered: false, isIconPickerPresented: true))

		for isDark in [false, true] {
			let cardColors = BrowserColors(isDark: isDark)
			let restingFill = SpaceCardAppearance.rowFillNSColor(isHovered: false, isDropTarget: false, colors: cardColors)
			let hoverFill = SpaceCardAppearance.rowFillNSColor(isHovered: true, isDropTarget: false, colors: cardColors)
			let dropFill = SpaceCardAppearance.rowFillNSColor(isHovered: false, isDropTarget: true, colors: cardColors)
			precondition(restingFill == .clear && restingFill != cardColors.activeTabFill,
			             "Library Space card rows must stay flat at rest without a white active-tab card")
			precondition(hoverFill == cardColors.hover && dropFill == cardColors.selected)
		}

		// 4. End-to-end coordinator regression:
		//    - Cross-space tab move updates Space card previews
		//    - deleteFolder immediately refreshes recentArchives
		//    - deleteSpace archives all tabs inside the deleted Space & undo removes those archives
		//    - Switching selectedLibraryTab to .archives refreshes external SQLite archives
		//    - Trailing New Space button flow (beginCreateSpace) closes Library and enters Space creation
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let sp1 = SpaceRecord(profileID: profile.id, name: "Explore", sortOrder: 0)
		let sp2 = SpaceRecord(profileID: profile.id, name: "Fun", sortOrder: 1)
		let sp3 = SpaceRecord(profileID: profile.id, name: "Temporary", sortOrder: 2)
		let todayFolder = SidebarItemRecord(profileID: profile.id, spaceID: sp1.id, section: .today, kind: .folder, title: "Cluster", sortOrder: 0)
		let folderChildTab = SidebarItemRecord(profileID: profile.id, spaceID: sp1.id, parentFolderID: todayFolder.id, section: .today, kind: .tab, title: "Folder Child", currentURL: "https://folder-child.example/", sortOrder: 0)
		let movableTab = SidebarItemRecord(profileID: profile.id, spaceID: sp1.id, section: .today, kind: .tab, title: "Move Me", currentURL: "https://move-me.example/", sortOrder: 1)
		let sp3Pinned = SidebarItemRecord(profileID: profile.id, spaceID: sp3.id, section: .pinned, kind: .tab, title: "Space3 Pin", anchorURL: "https://sp3-pin.example/", sortOrder: 0)
		let sp3Today = SidebarItemRecord(profileID: profile.id, spaceID: sp3.id, section: .today, kind: .tab, title: "Space3 Today", currentURL: "https://sp3-today.example/", sortOrder: 0)

		ArchiveMockSDK.reset()
		var api = ArchiveMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [sp1, sp2, sp3],
				items: [todayFolder, folderChildTab, movableTab, sp3Pinned, sp3Today],
				setActiveSpaceID: sp1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				let pHandle = coordinator.profileHandle(for: profile.id)!
				ArchiveMockSDK.emitProfileReady(profile: pHandle)

				// 4a. Cross-space move from Space 1 -> Space 2 updates allSpaceCardPreviews.
				coordinator.sidebarView.model.moveItem(movableTab.id, toSpace: sp2.id, section: .today, parentFolderID: nil)
				let previewsAfterMove = coordinator.allSpaceCardPreviews()
				let sp1Preview = previewsAfterMove.first(where: { $0.id == sp1.id })!
				let sp2Preview = previewsAfterMove.first(where: { $0.id == sp2.id })!
				precondition(!sp1Preview.todayNodes.contains(where: { $0.id == movableTab.id }),
				             "moved tab must leave source Space card")
				precondition(sp2Preview.todayNodes.contains(where: { $0.id == movableTab.id }),
				             "moved tab must appear inside destination Space card")

				// 4b. deleteFolder must immediately surface archived Today descendants in recentArchives.
				coordinator.deleteFolder(todayFolder.id)
				precondition(
					coordinator.sidebarView.model.snapshot.recentArchives.contains(where: { $0.url == "https://folder-child.example/" }),
					"deleteFolder must refresh SidebarSnapshot.recentArchives immediately"
				)

				// 4c. deleteSpace must archive all tabs inside the deleted Space (both Pinned and Today),
				//     and Undo Delete Space must restore the Space and remove those archive entries.
				try coordinator.deleteSpace(sp3.id)
				let archivesAfterDeleteSpace = coordinator.sidebarView.model.snapshot.recentArchives
				precondition(
					archivesAfterDeleteSpace.contains(where: { $0.url == "https://sp3-pin.example/" })
						&& archivesAfterDeleteSpace.contains(where: { $0.url == "https://sp3-today.example/" }),
					"deleteSpace must archive both pinned and today tabs from the deleted Space into recentArchives"
				)
				precondition(coordinator.undoWorkspaceAction(), "undoing deleteSpace must succeed")
				let archivesAfterUndoDeleteSpace = coordinator.sidebarView.model.snapshot.recentArchives
				precondition(
					!archivesAfterUndoDeleteSpace.contains(where: { $0.url == "https://sp3-pin.example/" })
						&& !archivesAfterUndoDeleteSpace.contains(where: { $0.url == "https://sp3-today.example/" }),
					"undoing deleteSpace must remove the archive entries created by deleting that Space"
				)
				precondition(coordinator.snapshot.spaces.contains(where: { $0.id == sp3.id }),
				             "undoing deleteSpace must restore the deleted Space")

				// 4d. Switching selectedLibraryTab to .archives while Library is open refreshes external SQLite archives.
				coordinator.sidebarView.model.openLibrary(tab: .spaces)
				precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .spaces)
				let externalRecord = ArchiveRecord(
					profileID: profile.id,
					spaceID: sp1.id,
					url: "https://external-archive.example/",
					title: "External Archive",
					reason: .closed
				)
				try store.insertArchiveRow(externalRecord)
				coordinator.sidebarView.model.selectedLibraryTab = .archives
				precondition(
					coordinator.sidebarView.model.snapshot.recentArchives.contains(where: { $0.id == externalRecord.id }),
					"switching Library rail tab to .archives must refresh archives from SQLite"
				)

				// 4e. Trailing New Space '+' button flow (beginCreateSpace) dismisses Library and opens Create Space.
				coordinator.sidebarView.model.selectedLibraryTab = .spaces
				coordinator.sidebarView.model.beginCreateSpace()
				precondition(!coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.isCreatingSpace,
				             "clicking New Space from Library Spaces board must close Library and open Space creation")

				_ = coordinator
			}
		} catch {
			preconditionFailure("testLibrarySpacesBoardGeometryCrossSpaceMoveArchiveVisibilityAndFilterParity failed: \(error)")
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
	static var omnibarCallbacks: [ri_handle: (ri_omnibar_callback, UnsafeMutableRawPointer?)] = [:]
	static var omnibarQueries: [(session: ri_handle, requestID: UInt64, text: String)] = []
	static var omnibarCancelCount = 0
	static var omnibarAcceptCalls: [(session: ri_handle, generation: UInt64, candidateID: UInt64)] = []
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
		omnibarCallbacks.removeAll()
		omnibarQueries.removeAll()
		omnibarCancelCount = 0
		omnibarAcceptCalls.removeAll()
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

	static func emitOmnibarSnapshot(
		session: ri_handle,
		requestID: UInt64,
		generation: UInt64,
		candidates: [(id: UInt64, url: String, contents: String, description: String, fillIntoEdit: String, isDefault: Bool, isSearch: Bool)],
		done: Bool
	) {
		guard let (cb, ctx) = omnibarCallbacks[session] else { return }
		var cStrings: [UnsafeMutablePointer<CChar>] = []
		defer { cStrings.forEach { free($0) } }
		func dup(_ s: String) -> UnsafePointer<CChar> {
			let ptr = strdup(s)!
			cStrings.append(ptr)
			return UnsafePointer(ptr)
		}
		let rawCandidates = candidates.map { item -> ri_omnibar_candidate in
			var c = ri_omnibar_candidate()
			c.candidate_id = item.id
			c.url = dup(item.url)
			c.contents = dup(item.contents)
			c.description = dup(item.description)
			c.fill_into_edit = dup(item.fillIntoEdit)
			c.is_default = item.isDefault ? 1 : 0
			c.is_search = item.isSearch ? 1 : 0
			return c
		}
		rawCandidates.withUnsafeBufferPointer { buffer in
			var snapshot = ri_omnibar_snapshot()
			snapshot.session = session
			snapshot.request_id = requestID
			snapshot.generation = generation
			snapshot.candidates = buffer.baseAddress
			snapshot.count = buffer.count
			snapshot.done = done ? 1 : 0
			snapshot.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
			snapshot.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
			withUnsafePointer(to: &snapshot) { ptr in
				cb(ctx, ptr)
			}
		}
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
		api.omnibar_open = { profile, callback, context, outSession in
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.omnibarProfiles[handle] = profile
			if let callback {
				ArchiveMockSDK.omnibarCallbacks[handle] = (callback, context)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { handle in
			ArchiveMockSDK.omnibarProfiles.removeValue(forKey: handle)
			ArchiveMockSDK.omnibarCallbacks.removeValue(forKey: handle)
			return RI_OK
		}
		api.omnibar_query = { session, requestID, text, _, _ in
			let query = text.map { String(cString: $0) } ?? ""
			ArchiveMockSDK.omnibarQueries.append((session: session, requestID: requestID, text: query))
			return RI_OK
		}
		api.omnibar_cancel = { _ in
			ArchiveMockSDK.omnibarCancelCount += 1
			return RI_OK
		}
		api.omnibar_accept = { session, generation, candidateID, targetTab, outTab in
			ArchiveMockSDK.omnibarAcceptCalls.append((session: session, generation: generation, candidateID: candidateID))
			if targetTab != 0 {
				outTab?.pointee = targetTab
				return RI_OK
			}
			let handle = ArchiveMockSDK.nextHandle
			ArchiveMockSDK.nextHandle += 1
			ArchiveMockSDK.liveTabs.insert(handle)
			ArchiveMockSDK.tabProfiles[handle] = ArchiveMockSDK.omnibarProfiles[session]
			outTab?.pointee = handle
			return RI_OK
		}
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
