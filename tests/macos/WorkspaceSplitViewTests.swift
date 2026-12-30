import AppKit
import Foundation
import SQLite3

enum WorkspaceSplitViewTests {
	static func runAll() {
		testSchemaV5MigrationAndNoAirTrafficRules()
		testLegacyV5SplitGroupsMigrationToSchemaV6()
		testSplitGroupCRUDMaxFourPanesAndRatios()
		testArcImporterSplitViewIntoCleanSchemaV5()
		testStageMultiPaneLayoutDividerDragAndClose()
		testSidebarSplitDragTargetAndNewSplitCommand()
		testSplitUndoRedoAndSQLiteFailureRollback()
		testLinkPeekNavigationPolicyRoutingAndHostPolicy()
		testLinkPeekPopupsContextMenuNonSidebarEventsAndPromotions()
		testLinkPeekDismissalCmdWAndProfileCloseTeardown()
		testChallengerAndReviewerRegressions()
		testSplitReloadPreservesSiblingsPeekShadowAndNarrowDropBand()
		testVerticalSplitLayoutDividerDragAndPerPaneToolbarActions()
		testSplitPaneToolbarVisibilityMenusThemeHookAndPerPaneBezel()
		testPageThemeColorEventsQuerySplitSyncAndClearOnNavigationClose()
	}

	private static var nextPopupHandle: ri_handle = 90_000

	@discardableResult
	private static func emitPopup(
		host: TestSDKHost,
		profile: ri_handle,
		sourceTab: ri_handle,
		dispositionCode: Int32,
		url: String
	) -> ri_handle {
		let handle = nextPopupHandle
		nextPopupHandle += 1
		host.registerLiveTab(handle, profile: profile)
		host.emit(
			RI_POPUP_CREATED,
			profile: profile,
			tab: sourceTab,
			relatedTab: handle,
			code: dispositionCode,
			url: url
		)
		return handle
	}

	private static func emitNavState(
		host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		canBack: Bool,
		canForward: Bool,
		isLoading: Bool
	) {
		var code: UInt32 = 0
		if canBack { code |= UInt32(RI_NAV_CAN_GO_BACK) }
		if canForward { code |= UInt32(RI_NAV_CAN_GO_FORWARD) }
		if isLoading { code |= UInt32(RI_NAV_IS_LOADING) }
		host.emit(
			RI_NAV_STATE_CHANGED,
			profile: profile,
			tab: tab,
			code: Int32(bitPattern: code)
		)
	}

	private static func makeThemeColor(
		hasColor: Bool,
		r: UInt8 = 0,
		g: UInt8 = 0,
		b: UInt8 = 0,
		a: UInt8 = 0
	) -> ri_theme_color {
		var color = ri_theme_color()
		color.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
		color.has_color = hasColor ? 1 : 0
		color.r = r
		color.g = g
		color.b = b
		color.a = a
		return color
	}

	private static func emitThemeColor(
		host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		hasColor: Bool,
		r: UInt8 = 0,
		g: UInt8 = 0,
		b: UInt8 = 0,
		a: UInt8 = 0
	) {
		var color = makeThemeColor(hasColor: hasColor, r: r, g: g, b: b, a: a)
		withUnsafePointer(to: &color) { colorPtr in
			host.emitEvent { event in
				event.type = RI_THEME_COLOR_CHANGED
				event.profile = profile
				event.tab = tab
				event.theme_color = colorPtr
			}
		}
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-split-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func makeKeyEvent(_ chars: String, _ flags: NSEvent.ModifierFlags, _ keyCode: UInt16) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: flags,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: chars,
			charactersIgnoringModifiers: chars,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	private static func makeStoreFixture() -> (WorkspaceStore, ProfileRecord, SpaceRecord, [SidebarItemRecord]) {
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.setActiveSpace(id: space.id)
		let items = (0..<5).map { idx in
			SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				kind: .tab,
				title: "Tab \(idx + 1)",
				currentURL: "https://example\(idx + 1).com/",
				sortOrder: idx
			)
		}
		for item in items {
			try! store.insertItem(item)
		}
		return (store, profile, space, items)
	}

	// MARK: - 1. Schema v5 Migration (Zero air_traffic_rules)

	static func testSchemaV5MigrationAndNoAirTrafficRules() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("v4.sqlite")

		var rawDB: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &rawDB) == SQLITE_OK && rawDB != nil)
		let v4SQL = """
		PRAGMA foreign_keys = ON;
		CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);
		INSERT INTO schema_migrations (version, applied_at) VALUES (1, 1.0), (2, 1.0), (3, 1.0), (4, 1.0);
		CREATE TABLE workspace_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
		CREATE TABLE profiles (id TEXT PRIMARY KEY, engine_key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at REAL NOT NULL);
		CREATE TABLE spaces (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, name TEXT NOT NULL, icon_name TEXT NOT NULL, theme_json TEXT NOT NULL, sort_order INTEGER NOT NULL, active_item_id TEXT, created_at REAL NOT NULL);
		CREATE TABLE sidebar_items (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE, parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE, section TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL, custom_title TEXT, anchor_url TEXT, current_url TEXT, icon_name TEXT, color_tint_hex TEXT, is_collapsed INTEGER NOT NULL DEFAULT 0, is_unread INTEGER NOT NULL DEFAULT 0, badge_text TEXT, sort_order INTEGER NOT NULL, created_at REAL NOT NULL, last_active_at REAL, saved_scroll_x REAL, saved_scroll_y REAL, is_sleeping INTEGER NOT NULL DEFAULT 0);
		CREATE TABLE archives (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL, url TEXT NOT NULL, title TEXT NOT NULL, reason TEXT NOT NULL, original_parent_folder_id TEXT, original_sort_order INTEGER, archived_at REAL NOT NULL, original_section TEXT NOT NULL DEFAULT 'today', original_folder_title TEXT);
		CREATE TABLE imported_boosts (id TEXT PRIMARY KEY, profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE, host_pattern TEXT NOT NULL, name TEXT NOT NULL, css TEXT, js TEXT, is_enabled INTEGER NOT NULL DEFAULT 1, created_at REAL NOT NULL);
		CREATE TABLE downloads (id TEXT PRIMARY KEY, sdk_download_id INTEGER, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, file_name TEXT NOT NULL, target_path TEXT NOT NULL, mime_type TEXT NOT NULL, received_bytes INTEGER NOT NULL, total_bytes INTEGER NOT NULL, state TEXT NOT NULL, is_paused INTEGER NOT NULL DEFAULT 0, started_at REAL NOT NULL, updated_at REAL NOT NULL);
		CREATE TABLE history_entries (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, url TEXT NOT NULL, title TEXT NOT NULL, visit_count INTEGER NOT NULL DEFAULT 1, last_visited_at REAL NOT NULL, UNIQUE(profile_id, url));
		CREATE TABLE site_permissions (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, origin TEXT NOT NULL, permission_type INTEGER NOT NULL, decision INTEGER NOT NULL, updated_at REAL NOT NULL, PRIMARY KEY(profile_id, origin, permission_type));
		"""
		precondition(sqlite3_exec(rawDB, v4SQL, nil, nil, nil) == SQLITE_OK)
		sqlite3_close(rawDB)

		let store = try! WorkspaceStore(databaseURL: dbURL)
		let snapshot = try! store.loadSnapshot()
		precondition(snapshot.splitGroups.isEmpty)

		var verifyDB: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &verifyDB) == SQLITE_OK && verifyDB != nil)
		defer { sqlite3_close(verifyDB) }

		var versionStmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyDB, "SELECT MAX(version) FROM schema_migrations;", -1, &versionStmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(versionStmt) == SQLITE_ROW && sqlite3_column_int64(versionStmt, 0) == Int64(WorkspaceStore.currentSchemaVersion),
		             "schema_migrations must advance cleanly from v4 to v\(WorkspaceStore.currentSchemaVersion)")
		sqlite3_finalize(versionStmt)

		var splitTableStmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyDB, "SELECT name FROM sqlite_master WHERE type='table' AND name='split_groups';", -1, &splitTableStmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(splitTableStmt) == SQLITE_ROW, "split_groups table must exist in Schema v6")
		sqlite3_finalize(splitTableStmt)

		var airTrafficStmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyDB, "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE '%air_traffic%';", -1, &airTrafficStmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(airTrafficStmt) == SQLITE_DONE, "Schema v6 must contain zero air_traffic_rules tables")
		sqlite3_finalize(airTrafficStmt)
	}

	static func testLegacyV5SplitGroupsMigrationToSchemaV6() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("legacy-v5.sqlite")

		let profileID = UUID()
		let spaceID = UUID()
		let legacyGroupID = UUID()
		let tab1ID = UUID()
		let tab2ID = UUID()
		let tab3ID = UUID()
		let themeJSON = #"{"style":"default","colors":[],"isVibrant":true,"noiseFactor":0,"intensityFactor":0.5}"#

		var rawDB: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &rawDB) == SQLITE_OK && rawDB != nil)
		let legacyV5SQL = """
		PRAGMA foreign_keys = ON;
		CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);
		INSERT INTO schema_migrations (version, applied_at) VALUES (1, 1.0), (2, 1.0), (3, 1.0), (4, 1.0), (5, 1.0);
		CREATE TABLE workspace_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
		CREATE TABLE profiles (id TEXT PRIMARY KEY, engine_key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at REAL NOT NULL);
		CREATE TABLE spaces (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, name TEXT NOT NULL, icon_name TEXT NOT NULL, theme_json TEXT NOT NULL, sort_order INTEGER NOT NULL, active_item_id TEXT, created_at REAL NOT NULL);
		CREATE TABLE split_groups (id TEXT PRIMARY KEY, space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE, ratios_json TEXT NOT NULL, created_at REAL NOT NULL);
		CREATE TABLE sidebar_items (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE, parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE, section TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL, custom_title TEXT, anchor_url TEXT, current_url TEXT, icon_name TEXT, color_tint_hex TEXT, is_collapsed INTEGER NOT NULL DEFAULT 0, is_unread INTEGER NOT NULL DEFAULT 0, badge_text TEXT, sort_order INTEGER NOT NULL, created_at REAL NOT NULL, last_active_at REAL, saved_scroll_x REAL, saved_scroll_y REAL, is_sleeping INTEGER NOT NULL DEFAULT 0, split_group_id TEXT REFERENCES split_groups(id) ON DELETE SET NULL, split_order INTEGER);
		CREATE TABLE archives (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL, url TEXT NOT NULL, title TEXT NOT NULL, reason TEXT NOT NULL, original_parent_folder_id TEXT, original_sort_order INTEGER, archived_at REAL NOT NULL, original_section TEXT NOT NULL DEFAULT 'today', original_folder_title TEXT);
		CREATE TABLE imported_boosts (id TEXT PRIMARY KEY, profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE, host_pattern TEXT NOT NULL, name TEXT NOT NULL, css TEXT, js TEXT, is_enabled INTEGER NOT NULL DEFAULT 1, created_at REAL NOT NULL);
		CREATE TABLE downloads (id TEXT PRIMARY KEY, sdk_download_id INTEGER, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, file_name TEXT NOT NULL, target_path TEXT NOT NULL, mime_type TEXT NOT NULL, received_bytes INTEGER NOT NULL, total_bytes INTEGER NOT NULL, state TEXT NOT NULL, is_paused INTEGER NOT NULL DEFAULT 0, started_at REAL NOT NULL, updated_at REAL NOT NULL);
		CREATE TABLE history_entries (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, url TEXT NOT NULL, title TEXT NOT NULL, visit_count INTEGER NOT NULL DEFAULT 1, last_visited_at REAL NOT NULL, UNIQUE(profile_id, url));
		CREATE TABLE site_permissions (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, origin TEXT NOT NULL, permission_type INTEGER NOT NULL, decision INTEGER NOT NULL, updated_at REAL NOT NULL, PRIMARY KEY(profile_id, origin, permission_type));
		CREATE INDEX idx_sidebar_items_split_group ON sidebar_items(split_group_id, split_order);
		INSERT INTO profiles (id, engine_key, name, sort_order, created_at) VALUES ('\(profileID.uuidString)', 'default', 'Default', 0, 10.0);
		INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at) VALUES ('\(spaceID.uuidString)', '\(profileID.uuidString)', 'Personal', 'sparkles', '\(themeJSON)', 0, '\(tab1ID.uuidString)', 10.0);
		INSERT INTO workspace_meta (key, value) VALUES ('active_space_id', '\(spaceID.uuidString)');
		INSERT INTO split_groups (id, space_id, ratios_json, created_at) VALUES ('\(legacyGroupID.uuidString)', '\(spaceID.uuidString)', '[0.4,0.6]', 15.0);
		INSERT INTO sidebar_items (id, profile_id, space_id, section, kind, title, current_url, sort_order, created_at, split_group_id, split_order) VALUES
			('\(tab1ID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Left Pane', 'https://left.example/', 0, 12.0, '\(legacyGroupID.uuidString)', 0),
			('\(tab2ID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Right Pane', 'https://right.example/', 1, 13.0, '\(legacyGroupID.uuidString)', 1),
			('\(tab3ID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Standalone', 'https://solo.example/', 2, 14.0, NULL, NULL);
		"""
		precondition(sqlite3_exec(rawDB, legacyV5SQL, nil, nil, nil) == SQLITE_OK)
		sqlite3_close(rawDB)

		let store = try! WorkspaceStore(databaseURL: dbURL)
		let snapshot = try! store.loadSnapshot()
		precondition(snapshot.profiles.count == 1 && snapshot.profiles[0].id == profileID,
		             "legacy v5 migration must preserve profile records")
		precondition(snapshot.spaces.count == 1 && snapshot.spaces[0].id == spaceID,
		             "legacy v5 migration must preserve space records")
		precondition(snapshot.activeSpaceID == spaceID,
		             "legacy v5 migration must preserve active_space_id")
		precondition(snapshot.items.count == 3, "legacy v5 migration must preserve all sidebar items")
		precondition(snapshot.splitGroups.count == 1, "legacy v5 migration must preserve legacy split group rows")
		let migratedGroup = snapshot.splitGroups[0]
		precondition(migratedGroup.id == legacyGroupID, "migrated split group must keep its original UUID")
		precondition(migratedGroup.profileID == profileID, "migrated split group must backfill profile_id from spaces")
		precondition(migratedGroup.spaceID == spaceID, "migrated split group must preserve space_id")
		precondition(migratedGroup.ratios == [0.4, 0.6], "migrated split group must preserve ratios")
		let migratedTab1 = snapshot.items.first { $0.id == tab1ID }!
		let migratedTab2 = snapshot.items.first { $0.id == tab2ID }!
		precondition(migratedTab1.splitGroupID == legacyGroupID && migratedTab1.splitOrder == 0)
		precondition(migratedTab2.splitGroupID == legacyGroupID && migratedTab2.splitOrder == 1)

		// Verify foreign_keys remains ON and new split operations work on the migrated DB.
		let fkEnabled = try! store.querySingleInt("PRAGMA foreign_keys;")
		precondition(fkEnabled == 1, "PRAGMA foreign_keys must remain enabled after v6 migration")
		_ = try! store.addItemToSplitGroup(groupID: legacyGroupID, itemID: tab3ID)
		store.close()

		// Reopen to verify idempotency and final schema version 6.
		let reopened = try! WorkspaceStore(databaseURL: dbURL)
		let reloaded = try! reopened.loadSnapshot()
		precondition(reloaded.splitGroups.count == 1 && reloaded.items.filter { $0.splitGroupID == legacyGroupID }.count == 3)
		reopened.close()

		var verifyDB: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &verifyDB) == SQLITE_OK && verifyDB != nil)
		defer { sqlite3_close(verifyDB) }

		var versionStmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyDB, "SELECT MAX(version) FROM schema_migrations;", -1, &versionStmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(versionStmt) == SQLITE_ROW && sqlite3_column_int64(versionStmt, 0) == Int64(WorkspaceStore.currentSchemaVersion),
		             "legacy v5 database must record schema_migrations version \(WorkspaceStore.currentSchemaVersion)")
		sqlite3_finalize(versionStmt)

		var fkCheckStmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(verifyDB, "PRAGMA foreign_key_check;", -1, &fkCheckStmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(fkCheckStmt) == SQLITE_DONE, "migrated v6 database must have zero foreign key violations")
		sqlite3_finalize(fkCheckStmt)
	}

	// MARK: - 2. Split Group CRUD, Max 4 Panes & Normalized Ratios

	static func testSplitGroupCRUDMaxFourPanesAndRatios() {
		let (store, _, _, items) = makeStoreFixture()
		let created = try! store.createSplitGroup(itemIDs: [items[0].id, items[1].id], ratios: [3, 1])
		precondition(created.ratios.count == 2)
		precondition(abs(created.ratios[0] - 0.75) < 0.001 && abs(created.ratios[1] - 0.25) < 0.001,
		             "split ratios must normalize to sum 1.0")

		let added2 = try! store.addItemToSplitGroup(groupID: created.id, itemID: items[2].id)
		let added3 = try! store.addItemToSplitGroup(groupID: created.id, itemID: items[3].id)
		precondition(added2.ratios.count == 3 && added3.ratios.count == 4)

		var rejectedFifth = false
		do {
			_ = try store.addItemToSplitGroup(groupID: created.id, itemID: items[4].id)
		} catch {
			rejectedFifth = true
		}
		precondition(rejectedFifth, "split groups must enforce max 4 panes")

		let customRatios = try! store.updateSplitRatios(groupID: created.id, ratios: [0.4, 0.2, 0.2, 0.2])
		precondition(abs(customRatios.ratios.reduce(0, +) - 1.0) < 0.001)

		try! store.removeItemFromSplitGroup(itemID: items[3].id)
		try! store.removeItemFromSplitGroup(itemID: items[2].id)
		var snapshot = try! store.loadSnapshot()
		precondition(snapshot.splitGroups.count == 1)

		try! store.removeItemFromSplitGroup(itemID: items[1].id)
		snapshot = try! store.loadSnapshot()
		precondition(snapshot.splitGroups.isEmpty, "removing second-to-last pane must auto-dissolve split group")
		precondition(snapshot.items.allSatisfy { $0.splitGroupID == nil && $0.splitOrder == nil })
	}

	// MARK: - 3. Arc Importer Split View JSON -> Schema v5

	static func testArcImporterSplitViewIntoCleanSchemaV5() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let sidebarJSON = tempDir.appendingPathComponent("StorableSidebar.json")
		let payload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [String: Any]()],
					[
						"spaces": [
							"space-1",
							[
								"id": "space-1",
								"title": "Design",
								"profile": ["default": true],
								"containerIDs": ["pinned", "pinned-1", "unpinned", "today-1"],
								"customInfo": [
									"iconType": ["icon": "sparkles"]
								]
							]
						],
						"items": [
							"pinned-1",
							[
								"id": "pinned-1",
								"parentID": NSNull(),
								"childrenIds": ["split-1"],
								"data": ["itemContainer": [String: Any]()]
							],
							"split-1",
							[
								"id": "split-1",
								"title": "Split Docs",
								"parentID": "pinned-1",
								"childrenIds": ["split-child-1", "split-child-2", "split-child-3"],
								"data": [
									"splitView": [
										"ratios": [0.5, 0.25, 0.25]
									]
								]
							],
							"split-child-1",
							[
								"id": "split-child-1",
								"parentID": "split-1",
								"childrenIds": [],
								"data": ["tab": ["savedTitle": "Docs A", "savedURL": "https://docs.example/a"]]
							],
							"split-child-2",
							[
								"id": "split-child-2",
								"parentID": "split-1",
								"childrenIds": [],
								"data": ["tab": ["savedTitle": "Docs B", "savedURL": "https://docs.example/b"]]
							],
							"split-child-3",
							[
								"id": "split-child-3",
								"parentID": "split-1",
								"childrenIds": [],
								"data": ["tab": ["savedTitle": "Docs C", "savedURL": "https://docs.example/c"]]
							]
						]
					]
				]
			]
		]
		let data = try! JSONSerialization.data(withJSONObject: payload)
		try! data.write(to: sidebarJSON)

		let plan = try! WorkspaceImporter.buildPlan(
			from: sidebarJSON,
			source: .arc,
			existingProfileKeys: [],
			existingProfiles: []
		)
		precondition(plan.splitGroups.count == 1 && plan.summary.splitGroupsCount == 1,
		             "ArcImporter must translate splitView JSON containers into Schema v5 SplitGroupRecord")
		let group = plan.splitGroups[0]
		let members = plan.items.filter { $0.splitGroupID == group.id }.sorted { ($0.splitOrder ?? 0) < ($1.splitOrder ?? 0) }
		precondition(members.count == 3 && members.map(\.title) == ["Docs A", "Docs B", "Docs C"])
		precondition(abs(group.ratios[0] - 0.5) < 0.001)

		let store = try! WorkspaceStore.inMemory()
		try! store.applyImport(
			profiles: plan.profiles,
			spaces: plan.spaces,
			items: plan.items,
			splitGroups: plan.splitGroups,
			setActiveSpaceID: plan.activeSpaceID
		)
		let snapshot = try! store.loadSnapshot()
		precondition(snapshot.splitGroups.count == 1)
	}

	// MARK: - 4. Stage Multi-Pane Layout, Hit Testing & Divider Drag

	static func testStageMultiPaneLayoutDividerDragAndClose() {
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
		stage.layoutSubtreeIfNeeded()
		let idA = UUID()
		let idB = UUID()
		let idC = UUID()

		var committedRatios: [Double]?
		var focusedPane: UUID?
		var closedPane: UUID?
		var backPane: UUID?
		var forwardPane: UUID?
		var reloadPane: UUID?
		var editURLPane: UUID?
		var copyLinkPane: UUID?
		stage.onCommitSplitRatios = { committedRatios = $0 }
		stage.onFocusPane = { focusedPane = $0 }
		stage.onClosePane = { closedPane = $0 }
		stage.onBackPane = { backPane = $0 }
		stage.onForwardPane = { forwardPane = $0 }
		stage.onReloadPane = { reloadPane = $0 }
		stage.onEditURLPane = { editURLPane = $0 }
		stage.onCopyLinkPane = { copyLinkPane = $0 }

		let descriptors = [
			StagePaneDescriptor(
				itemID: idA,
				title: "Alpha",
				urlString: "https://alpha.example/docs",
				isFocused: true,
				canGoBack: true,
				canGoForward: false,
				isLoading: false
			),
			StagePaneDescriptor(
				itemID: idB,
				title: "Beta",
				urlString: "https://beta.example/",
				isFocused: false,
				canGoBack: false,
				canGoForward: true,
				isLoading: true
			),
			StagePaneDescriptor(itemID: idC, title: "Gamma", urlString: "https://gamma.example/", isFocused: false),
		]
		stage.setSplitPanes(descriptors, ratios: [0.5, 0.25, 0.25], orientation: .horizontal, theme: .ocean)
		stage.layoutSubtreeIfNeeded()

		precondition(stage.paneViews.count == 3 && stage.splitDividerViews.count == 2)
		precondition(stage.splitOrientation == .horizontal)
		precondition(stage.webHostView.isHidden && !stage.splitContainerView.isHidden)

		let pane0Frame = stage.paneViews[0].frame
		let pane1Frame = stage.paneViews[1].frame
		let pane2Frame = stage.paneViews[2].frame
		precondition(pane0Frame.width > pane1Frame.width && abs(pane1Frame.width - pane2Frame.width) < 2.0,
		             "split pane frames must reflect [0.5, 0.25, 0.25] ratios")
		precondition(stage.paneViews[0].wantsLayer && stage.paneViews[0].layer?.cornerRadius == ContentStageView.cornerRadius,
		             "split panes must use concentric ContentStageView corner rounding (6pt)")
		for pane in stage.paneViews {
			precondition(pane.isToolbarVisible, "split panes must display persistent docked mini URL toolbar")
			precondition(abs(pane.headerHostingView.frame.height - StagePaneView.toolbarHeight) < 0.5,
			             "mini URL toolbar must have docked ~29pt height")
			precondition(abs(pane.webHostView.frame.maxY - pane.headerHostingView.frame.minY) < 0.5,
			             "webHostView must dock cleanly below the persistent mini URL toolbar without overlap")
		}
		precondition(stage.paneViews[0].headerModel.canGoBack && !stage.paneViews[0].headerModel.canGoForward && !stage.paneViews[0].headerModel.isLoading)
		precondition(!stage.paneViews[1].headerModel.canGoBack && stage.paneViews[1].headerModel.canGoForward && stage.paneViews[1].headerModel.isLoading)
		precondition(stage.paneViews[0].headerModel.displayLabel == "alpha.example/docs")

		let dividerMid = NSPoint(x: stage.splitDividerViews[0].frame.midX, y: stage.splitDividerViews[0].frame.midY)
		precondition(stage.hitTest(dividerMid) === stage.splitDividerViews[0], "divider view must hit-test for ratio dragging")
		precondition(stage.splitDividerViews[0].orientation == .horizontal)

		stage.splitDividerViews[0].onDragDelta?(90)
		stage.splitDividerViews[0].onDragFinished?()
		stage.layoutSubtreeIfNeeded()
		precondition(committedRatios != nil && committedRatios![0] > 0.5 && committedRatios![1] < 0.25)

		stage.paneViews[1].headerModel.onFocus?()
		precondition(focusedPane == idB)
		stage.paneViews[0].headerModel.onBack?()
		precondition(backPane == idA)
		stage.paneViews[1].headerModel.onForward?()
		precondition(forwardPane == idB)
		stage.paneViews[1].headerModel.onReload?()
		precondition(reloadPane == idB)
		stage.paneViews[1].headerModel.onEditURL?()
		precondition(editURLPane == idB)
		stage.paneViews[0].headerModel.onCopyLink?()
		precondition(copyLinkPane == idA)
		stage.paneViews[2].headerModel.onClose?()
		precondition(closedPane == idC)
	}

	// MARK: - 5. Sidebar Drag-to-Split Target & New Split (+) Action

	static func testSidebarSplitDragTargetAndNewSplitCommand() {
		let (_, profile, space, items) = makeStoreFixture()
		let nodes = items.map {
			SidebarTreeNode(id: $0.id, kind: .tab, title: $0.title, isLive: false, section: .today)
		}
		let model = SidebarViewModel()
		model.update(
			SidebarSnapshot(
				activeItemID: items[0].id,
				activeSpace: space,
				spaces: [SidebarSpaceItem(id: space.id, profileID: profile.id, profileName: profile.name, name: space.name, iconName: space.iconName, theme: space.theme, isActive: true)],
				profiles: [profile],
				activeSpaceID: space.id,
				todayNodes: nodes,
				animated: false
			)
		)
		_ = model.beginDrag(items[0].id)
		precondition(model.target(for: items[1].id, verticalFraction: 0.5) == .splitWith(items[1].id),
		             "center band on tab row must target drag-to-split")
		precondition(model.target(for: items[1].id, verticalFraction: 0.15) == .before(items[1].id))
		precondition(model.target(for: items[1].id, verticalFraction: 0.85) == .after(items[1].id))
		model.finishDrag()

		let fourGroupID = UUID()
		let fullNodes = (0..<4).map { idx in
			SidebarTreeNode(
				id: items[idx].id,
				kind: .tab,
				title: items[idx].title,
				isLive: false,
				section: .today,
				splitGroupID: fourGroupID,
				splitOrder: idx
			)
		} + [
			SidebarTreeNode(id: items[4].id, kind: .tab, title: items[4].title, isLive: false, section: .today)
		]
		model.update(
			SidebarSnapshot(
				activeItemID: items[0].id,
				activeSpace: space,
				spaces: [SidebarSpaceItem(id: space.id, profileID: profile.id, profileName: profile.name, name: space.name, iconName: space.iconName, theme: space.theme, isActive: true)],
				profiles: [profile],
				activeSpaceID: space.id,
				todayNodes: fullNodes,
				animated: false
			)
		)
		_ = model.beginDrag(items[4].id)
		precondition(!model.canDrop(items[4].id, at: .splitWith(items[0].id)),
		             "drag-to-split must reject adding a 5th pane to a 4-pane group")
		model.finishDrag()

		let newSplitEvent = makeKeyEvent("=", [.control, .shift], 24)
		precondition(BrowserCommand(event: newSplitEvent) == .newSplit)
		precondition(BrowserCommand.newSplit.title == "New Split")

		let host = TestSDKHost()
		host.withAPI { ptr in
			let (store, splitProfile, _, _) = makeStoreFixture()
			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			host.emitProfileReady(session.profileHandle(for: splitProfile.id)!)

			let viewMenu = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "View" }
			precondition(viewMenu?.items.contains(where: { ($0.representedObject as? BrowserCommand) == .newSplit && $0.title == "Add Split View" }) == true,
			             "View menu must include Add Split View command")
			precondition(session.sidebarView.model.snapshot.canCreateSplit)
			session.sidebarView.model.perform(.newSplit)
			precondition(session.snapshot.splitGroups.count == 1,
			             "performing .newSplit from sidebar model (+ popover New Split) must create a split view group")
			precondition(session.stageView.paneViews.count == 2)
		}
	}

	// MARK: - 6. Full Split Undo/Redo & SQLite Write Failure Rollback

	static func testSplitUndoRedoAndSQLiteFailureRollback() {
		let host = TestSDKHost()
		host.withAPI { ptr in
			let (store, profile, _, items) = makeStoreFixture()
			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			host.emitProfileReady(session.profileHandle(for: profile.id)!)

			session.activateItem(items[0].id)
			let group = session.splitItems([items[0].id, items[1].id])!
			precondition(session.stageView.paneViews.count == 2)
			precondition(session.liveHandle(for: items[1].id) != nil)

			// Close one pane in the split -> dissolves split group -> Undo restores both item and split group.
			session.closeItem(items[1].id)
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.stageView.paneViews.isEmpty)

			precondition(session.undoWorkspaceAction())
			precondition(session.snapshot.splitGroups.count == 1 && session.snapshot.splitGroups[0].id == group.id,
			             "undo closing a split pane must restore the split group")
			precondition(session.stageView.paneViews.count == 2)

			precondition(session.redoWorkspaceAction())
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.undoWorkspaceAction())
			precondition(session.snapshot.splitGroups.count == 1)

			// Active Today split group keeps both split panes open while clearing unselected Today tabs;
			// once only the active split group remains, Clear archives both split panes and Undo restores them.
			let clearedWhileSplitActive = session.clearTodayTabs()
			precondition(clearedWhileSplitActive.count == 3 &&
			             Set(clearedWhileSplitActive.map(\.url)) == Set([items[2], items[3], items[4]].compactMap(\.effectiveURL)))
			precondition(session.snapshot.splitGroups.count == 1 && session.stageView.paneViews.count == 2,
			             "Clear while a Today split group is active must preserve both active split panes")
			precondition(session.canPerform(.clearTodayTabs),
			             "Clear must remain available when only the active split panes exist in Today")
			let clearedRemainingSplit = session.clearTodayTabs()
			precondition(clearedRemainingSplit.count == 2 && session.snapshot.splitGroups.isEmpty,
			             "Clear when only the active Today split panes remain must archive both panes")
			precondition(!session.canPerform(.clearTodayTabs))
			precondition(session.undoWorkspaceAction(),
			             "Undo after clearing the sole active Today split group must restore both panes and split group")
			precondition(session.snapshot.splitGroups.count == 1 && session.stageView.paneViews.count == 2)
			precondition(session.undoWorkspaceAction())
			precondition(session.snapshot.items.contains(where: { $0.id == items[2].id }))

			// When another tab is active, Clear archives the unselected Today tabs including the split group -> Undo restores split group.
			session.activateItem(items[2].id)
			let clearedUnselectedSplit = session.clearTodayTabs()
			precondition(clearedUnselectedSplit.count == 4)
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.undoWorkspaceAction())
			precondition(session.snapshot.splitGroups.count == 1)
			session.activateItem(items[0].id)

			// Switching between split group and single item updates optimistically without synchronous
			// SQLite stalls, and flushing coalesces pending activation state cleanly.
			session.activateItem(items[2].id)
			session.activateItem(items[0].id)
			precondition(session.stageView.paneViews.count == 2)

			var syncWrites = 0
			store.onWrite = { _ in syncWrites += 1 }
			session.activateItem(items[2].id)
			precondition(syncWrites == 0, "switching from split group to single tab must not stall on SQLite")
			precondition(session.activeItem?.id == items[2].id)
			precondition(!session.stageView.isSplitMode)

			// Switching back to split group restores both split panes cleanly.
			session.activateItem(items[0].id)
			precondition(syncWrites == 0)
			precondition(session.activeItem?.id == items[0].id)
			precondition(session.stageView.paneViews.count == 2)
			let handle0 = session.liveHandle(for: items[0].id)!
			let handle1 = session.liveHandle(for: items[1].id)!
			precondition(host.attachedTabs.contains(handle0) && host.attachedTabs.contains(handle1),
			             "returning to split group must attach both split handles via tab_attach")
			store.onWrite = nil
			session.flushPendingActivationPersistence()
			let activeSpaceID = session.activeSpace!.id
			precondition(try! store.loadSnapshot().spaces.first(where: { $0.id == activeSpaceID })?.activeItemID == items[0].id)
		}
	}

	// MARK: - 7. Link Peek Navigation Policy Routing & Host Policy

	static func testLinkPeekNavigationPolicyRoutingAndHostPolicy() {
		let host = TestSDKHost()
		SplitPSLOverride.reset()
		host.withAPI(customize: { SplitPSLOverride.install(on: &$0) }) { ptr in
			let store = try! WorkspaceStore.inMemory()
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
			let pinned = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: "GitHub",
				anchorURL: "https://www.github.com/riarc",
				currentURL: "https://www.github.com/riarc",
				sortOrder: 0
			)
			let today = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				kind: .tab,
				title: "Today",
				currentURL: "https://news.ycombinator.com/",
				sortOrder: 0
			)
			try! store.createProfile(profile)
			try! store.createSpace(space)
			try! store.setActiveSpace(id: space.id)
			try! store.insertItem(pinned)
			try! store.insertItem(today)

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			let profileHandle = session.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			session.activateItem(pinned.id)
			let pinnedHandle = session.liveHandle(for: pinned.id)!

			// Same registrable parent domain (gist.github.com) stays in-tab via SDK PSL comparison.
			SplitPSLOverride.queries.removeAll()
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: pinnedHandle,
				code: 0,
				requestID: 101,
				url: "https://gist.github.com/user/123",
				booleanFlag: true
			)
			precondition(!SplitPSLOverride.queries.isEmpty,
			             "Link Peek host policy must delegate PSL comparison to SDK url_same_registrable_domain")
			precondition(host.navigationPolicyResponses.last?.decision == RI_NAV_DECISION_ALLOW,
			             "same registrable domain on pinned tab must stay in-tab")
			precondition(session.state.activePeek == nil)

			// Private Public Suffix List entries (e.g. a.github.io vs b.github.io) must be treated as distinct sites.
			let pagesPinned = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: "Pages",
				anchorURL: "https://alice.github.io/docs",
				currentURL: "https://alice.github.io/docs",
				sortOrder: 2
			)
			precondition(
				session.shouldRouteToPeekOnNavigationPolicy(
					targetURL: "https://bob.github.io/site",
					sourceItem: pagesPinned
				),
				"private PSL domains alice.github.io and bob.github.io must route to Peek"
			)
			precondition(
				!session.shouldRouteToPeekOnNavigationPolicy(
					targetURL: "https://sub.alice.github.io/page",
					sourceItem: pagesPinned
				),
				"subdomain under same private PSL site alice.github.io must stay in-tab"
			)

			// External host on pinned tab routes to Peek and responds RI_NAV_DECISION_OPEN_IN_PEEK.
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: pinnedHandle,
				code: 0,
				requestID: 102,
				url: "https://developer.apple.com/documentation",
				booleanFlag: true
			)
			precondition(host.navigationPolicyResponses.last?.decision == RI_NAV_DECISION_OPEN_IN_PEEK,
			             "external host link click from pinned tab must respond OPEN_IN_PEEK")
			precondition(session.state.activePeek?.url == "https://developer.apple.com/documentation")
			precondition(!session.stageView.peekContainerView.isHidden)

			// Unknown tab handle must be cancelled cleanly.
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: 9999,
				code: 0,
				requestID: 103,
				url: "https://example.com/",
				booleanFlag: true
			)
			precondition(host.navigationPolicyResponses.last?.decision == RI_NAV_DECISION_CANCEL)

			// Today tab external navigation stays in-tab.
			session.activateItem(today.id)
			precondition(session.state.activePeek == nil, "activating another item must dismiss Peek")
			let todayHandle = session.liveHandle(for: today.id)!
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: todayHandle,
				code: 0,
				requestID: 104,
				url: "https://example.org/article",
				booleanFlag: true
			)
			precondition(host.navigationPolicyResponses.last?.decision == RI_NAV_DECISION_ALLOW)
			precondition(session.state.activePeek == nil)
		}
	}

	// MARK: - 8. Link Peek Popups, Context Menu, Non-Sidebar Events & Live Promotion

	static func testLinkPeekPopupsContextMenuNonSidebarEventsAndPromotions() {
		let host = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities & ~SDKBridge.capabilityNavigationLifecycle)
		host.withAPI { ptr in
			let store = try! WorkspaceStore.inMemory()
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
			let fav = SidebarItemRecord(
				profileID: profile.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Linear",
				anchorURL: "https://linear.app/",
				currentURL: "https://linear.app/",
				sortOrder: 0
			)
			let pinned = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: "Docs",
				anchorURL: "https://developer.apple.com/",
				currentURL: "https://developer.apple.com/",
				sortOrder: 0
			)
			try! store.createProfile(profile)
			try! store.createSpace(space)
			try! store.setActiveSpace(id: space.id)
			try! store.insertItem(fav)
			try! store.insertItem(pinned)

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			let profileHandle = session.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			session.activateItem(fav.id)
			let favHandle = session.liveHandle(for: fav.id)!

			// 1. Shift-click (NEW_WINDOW = 3) opens popup in Peek instead of Today tabs.
			let shiftPopup = emitPopup(
				host: host,
				profile: profileHandle,
				sourceTab: favHandle,
				dispositionCode: 3,
				url: "https://docs.swift.org/"
			)
			precondition(session.state.activePeek?.handle == shiftPopup)
			precondition(!session.stageView.peekModel.canOpenInSplit,
			             "Open in Split must be hidden/disabled when active item is a Favorite")
			precondition(session.snapshot.items.count == 2, "Shift-click Peek must not create a Today sidebar item yet")

			// 2. Non-sidebar Peek ri_handle receives URL/title/nav-state/permission events and context menu.
			host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: shiftPopup, url: "https://docs.swift.org/swift-book")
			host.emitTitleChanged(profile: profileHandle, tab: shiftPopup, title: "The Swift Book")
			emitNavState(host: host, profile: profileHandle, tab: shiftPopup, canBack: true, canForward: false, isLoading: false)
			precondition(session.stageView.peekModel.urlString == "https://docs.swift.org/swift-book")
			precondition(session.stageView.peekModel.title == "The Swift Book")
			precondition(session.stageView.peekModel.canGoBack)

			precondition(session.isEligibleContextMenuTab(shiftPopup),
			             "active Peek ri_handle must be eligible for context menu presentation")
			precondition(!session.isEligibleContextMenuTab(9999),
			             "unknown tab handle must not be eligible for context menu presentation")
			precondition(session.contextMenuAnchorHostView(for: shiftPopup) === session.stageView.peekHostView,
			             "context menu on active Peek ri_handle must anchor to peekHostView")

			// 3. Expand to Tab promotes live Peek ri_handle without creating another tab_create handle.
			let createsBeforeExpand = host.createdTabs.count
			let promotedToday = session.promotePeekToTodayTab()!
			precondition(host.createdTabs.count == createsBeforeExpand,
			             "Expand to Tab must reuse the live Peek ri_handle without reload")
			precondition(session.liveHandle(for: promotedToday.id) == shiftPopup)
			precondition(session.activeItem?.id == promotedToday.id)
			precondition(session.state.activePeek == nil && session.stageView.peekContainerView.isHidden)

			// 4. target="_blank" (code = 0) external link from Pinned opens in Peek, and Open in Split promotes live.
			session.activateItem(pinned.id)
			let pinnedHandle = session.liveHandle(for: pinned.id)!
			let blankPopup = emitPopup(
				host: host,
				profile: profileHandle,
				sourceTab: pinnedHandle,
				dispositionCode: 0,
				url: "https://example.net/issue"
			)
			precondition(session.state.activePeek?.handle == blankPopup)
			precondition(session.stageView.peekModel.canOpenInSplit)

			let createsBeforeSplit = host.createdTabs.count
			let splitItem = session.promotePeekToSplit()!
			precondition(host.createdTabs.count == createsBeforeSplit,
			             "Open in Split must reuse the live Peek ri_handle without reload")
			precondition(session.liveHandle(for: splitItem.id) == blankPopup)
			precondition(session.snapshot.splitGroups.count == 1)
			precondition(session.stageView.paneViews.count == 2)

			// 5. Context menu "Peek Link" adopts outTab into Peek without creating a Today tab.
			let peekLinkURL = "https://peeked-via-menu.example/"
			peekLinkURL.withCString { cLink in
				var data = ri_context_menu_data()
				data.x = 120
				data.y = 140
				data.link_url = cLink
				let receiver = ContextMenuReceiver()
				let menu = session.buildContextMenu(data: data, receiver: receiver)
				let peekItem = menu.items.first { ($0.representedObject as? String) == "peekLink" }!
				precondition(peekItem.title == "Peek Link")
				_ = peekItem.target?.perform(peekItem.action, with: peekItem)
				precondition(receiver.selectedOpenInPeek && receiver.selectedAction == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB)

				var executedAction: ri_context_menu_action?
				host.onTabContextMenuExecute = { call, outTab in
					executedAction = call.action
					if call.action == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB {
						host.registerLiveTab(777, profile: profileHandle)
						outTab?.pointee = 777
					}
					return RI_OK
				}
				let itemCountBeforeMenuPeek = session.snapshot.items.count
				session.executeContextMenuAction(
					tabHandle: favHandle,
					requestID: 502,
					action: receiver.selectedAction,
					linkURL: peekLinkURL,
					openInPeek: receiver.selectedOpenInPeek
				)
				precondition(executedAction == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB)
				precondition(session.state.activePeek?.handle == 777)
				precondition(session.snapshot.items.count == itemCountBeforeMenuPeek,
				             "Peek Link context menu action must not create a Today sidebar item")
			}
		}
	}

	// MARK: - 9. Peek Dismissal, Cmd+W Priority, Space Switch & RI_BUSY-Free Profile Close

	static func testLinkPeekDismissalCmdWAndProfileCloseTeardown() {
		let host = TestSDKHost()
		host.withAPI { ptr in
			let (store, profile, _, items) = makeStoreFixture()
			let space2 = SpaceRecord(profileID: profile.id, name: "Personal", theme: .sunset, sortOrder: 1)
			try! store.createSpace(space2)

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			let profileHandle = session.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			session.activateItem(items[0].id)
			let handle0 = session.liveHandle(for: items[0].id)!
			let peek1 = emitPopup(host: host, profile: profileHandle, sourceTab: handle0, dispositionCode: 3, url: "https://peek1.example/")
			precondition(session.state.activePeek?.handle == peek1)

			// Cmd+W dismisses Peek first, preserving the underlying active tab.
			session.perform(.closeTab())
			precondition(session.state.activePeek == nil)
			precondition(!host.liveTabs.contains(peek1), "dismissing Peek must close its ri_handle")
			precondition(session.activeItem?.id == items[0].id && session.liveHandle(for: items[0].id) == handle0)

			// Switching space dismisses active Peek cleanly.
			let peek2 = emitPopup(host: host, profile: profileHandle, sourceTab: handle0, dispositionCode: 3, url: "https://peek2.example/")
			session.switchToSpace(space2.id)
			precondition(session.state.activePeek == nil && !host.liveTabs.contains(peek2))

			// Stopping session with active Peek closes Peek handle BEFORE profile_close (no RI_BUSY).
			session.switchToSpace(session.snapshot.spaces[0].id)
			let peek3 = emitPopup(host: host, profile: profileHandle, sourceTab: handle0, dispositionCode: 3, url: "https://peek3.example/")
			precondition(session.state.activePeek?.handle == peek3)

			session.stop()
			precondition(host.closedProfiles.contains(profileHandle) && host.liveTabs.isEmpty,
			             "stop() must close active Peek handle before profile_close to prevent RI_BUSY")
		}
	}

	// MARK: - 10. Gate 2 Challenger & Reviewer Permanent Regression Tests

	static func testChallengerAndReviewerRegressions() {
		// A. BUG 1 & BUG 5: Disallow Favorite cross-section split groups, hide Open in Split, and guarantee deleteSpace+undo integrity.
		let hostA = TestSDKHost()
		hostA.withAPI { ptr in
			let store = try! WorkspaceStore.inMemory()
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space1 = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
			let space2 = SpaceRecord(profileID: profile.id, name: "Play", theme: .sunset, sortOrder: 1)
			let fav = SidebarItemRecord(
				profileID: profile.id, spaceID: nil, section: .favorite, kind: .tab,
				title: "Fav", anchorURL: "https://fav.example/", currentURL: "https://fav.example/", sortOrder: 0
			)
			let today1 = SidebarItemRecord(
				profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab,
				title: "Today 1", currentURL: "https://t1.example/", sortOrder: 0
			)
			try! store.createProfile(profile)
			try! store.createSpace(space1)
			try! store.createSpace(space2)
			try! store.setActiveSpace(id: space1.id)
			try! store.insertItem(fav)
			try! store.insertItem(today1)

			var favRejectedByStore = false
			do {
				_ = try store.createSplitGroup(itemIDs: [fav.id, today1.id])
			} catch {
				favRejectedByStore = true
			}
			precondition(favRejectedByStore, "WorkspaceStore must reject Favorite items in createSplitGroup")

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			let profileHandle = session.profileHandle(for: profile.id)!
			hostA.emitProfileReady(profileHandle)

			session.activateItem(fav.id)
			precondition(!session.sidebarView.model.snapshot.canCreateSplit)
			precondition(!session.canPerform(.newSplit))
			precondition(session.createNewSplitPane() == nil, "createNewSplitPane must disallow Favorite splits")
			precondition(session.splitItems([fav.id, today1.id]) == nil)

			_ = session.sidebarView.model.beginDrag(fav.id)
			precondition(!session.sidebarView.model.canDrop(fav.id, at: .splitWith(today1.id)),
			             "Sidebar must reject drag-to-split from Favorite onto Today tab")
			session.sidebarView.model.finishDrag()

			let favHandle = session.liveHandle(for: fav.id)!
			let peekOnFav = emitPopup(host: hostA, profile: profileHandle, sourceTab: favHandle, dispositionCode: 3, url: "https://ext.example/")
			precondition(!session.stageView.peekModel.canOpenInSplit)
			let promoted = session.promotePeekToSplit()!
			precondition(promoted.section == .today && promoted.spaceID == space1.id,
			             "promotePeekToSplit on Favorite must fall back cleanly to Today tab without creating cross-section split")
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.liveHandle(for: promoted.id) == peekOnFav && session.state.activePeek == nil)

			// Verify deleteSpace + undo preserves valid >=2 member split groups (zero 1-member split_groups).
			let s1Extra = SidebarItemRecord(
				profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab,
				title: "Extra", currentURL: "https://extra.example/", sortOrder: 1
			)
			try! store.insertItem(s1Extra)
			try! session.reloadSnapshot()
			_ = session.splitItems([promoted.id, s1Extra.id])
			try! session.deleteSpace(space1.id)
			precondition(session.undoWorkspaceAction())
			let restoredSnap = try! store.loadSnapshot()
			for g in restoredSnap.splitGroups {
				let count = restoredSnap.items.filter { $0.splitGroupID == g.id }.count
				precondition(count >= 2, "deleteSpace + undo must never leave a 1-member split_groups row")
			}
		}

		// B. BUG 2: redoTidyTabs() detaches split groups cleanly.
		let hostB = TestSDKHost()
		hostB.withAPI { ptr in
			let store = try! WorkspaceStore.inMemory()
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
			let tabs = [
				SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://github.com/a", sortOrder: 0),
				SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://gitlab.com/b", sortOrder: 1),
				SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "C", currentURL: "https://developer.apple.com/c", sortOrder: 2),
				SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "D", currentURL: "https://docs.rs/d", sortOrder: 3),
			]
			try! store.createProfile(profile)
			try! store.createSpace(space)
			try! store.setActiveSpace(id: space.id)
			for t in tabs { try! store.insertItem(t) }

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			hostB.emitProfileReady(session.profileHandle(for: profile.id)!)
			_ = session.splitItems([tabs[0].id, tabs[2].id])
			precondition(session.snapshot.splitGroups.count == 1)

			_ = session.tidyTodayTabs()
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.undoWorkspaceAction())
			precondition(session.snapshot.splitGroups.count == 1)
			precondition(session.redoWorkspaceAction())
			precondition(session.snapshot.splitGroups.isEmpty, "redoTidyTabs must detach split groups cleanly")
			precondition(session.snapshot.items.allSatisfy { $0.splitGroupID == nil })
		}

		// C. BUG 3, Review #4 (addedItemToSplit undo/redo), BUG 7 client guard, & StageSplitDividerView hover tint retention.
		let hostC = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities & ~SDKBridge.capabilityNavigationLifecycle)
		hostC.withAPI { ptr in
			let store = try! WorkspaceStore.inMemory()
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
			let p1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "P1", anchorURL: "https://p1.example/", sortOrder: 0)
			let p2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "P2", anchorURL: "https://p2.example/", sortOrder: 1)
			let p3 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "P3", anchorURL: "https://p3.example/", sortOrder: 2)
			try! store.createProfile(profile)
			try! store.createSpace(space)
			try! store.setActiveSpace(id: space.id)
			for p in [p1, p2, p3] { try! store.insertItem(p) }

			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			let profileHandle = session.profileHandle(for: profile.id)!
			hostC.emitProfileReady(profileHandle)

			session.activateItem(p1.id)
			_ = session.splitItems([p1.id, p2.id])
			precondition(session.stageView.paneViews.count == 2)

			// StageSplitDividerView stays hidden at rest and reveals only on hover/drag.
			let divider = session.stageView.splitDividerViews[0]
			let dividerPill = divider.layer?.sublayers?.first
			precondition(dividerPill?.isHidden == true,
			             "StageSplitDividerView pill must stay hidden at rest")
			let dummyEvent = NSEvent.enterExitEvent(
				with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
				windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
			)!
			divider.mouseEntered(with: dummyEvent)
			precondition(dividerPill?.isHidden == false,
			             "StageSplitDividerView pill must appear when hovered")
			divider.mouseExited(with: dummyEvent)
			precondition(dividerPill?.isHidden == true,
			             "StageSplitDividerView pill must hide again after mouse exit")

			// Focused and unfocused split panes share the same subtle 0.5pt stage border without a thick colored focus ring.
			let paneBorders = session.stageView.paneViews.compactMap { $0.subviews.last?.layer?.borderWidth }
			precondition(paneBorders.count == 2 && paneBorders.allSatisfy { abs($0 - 0.5) < 0.01 },
			             "all split panes must use uniform 0.5pt subtle border width regardless of focus state")

			// BUG 7 client guard: aborted RI_NAVIGATION_FINISHED (-3) does not overwrite currentURL.
			let p2Handle = session.liveHandle(for: p2.id)!
			hostC.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: p2Handle, code: -3, url: "https://aborted-external.example/")
			precondition(session.snapshot.items.first(where: { $0.id == p2.id })?.currentURL != "https://aborted-external.example/",
			             "aborted navigation (netError == -3) must not overwrite currentURL")

			// Review #4: adding 3rd pane supports undo -> 2 panes, redo -> 3 panes.
			session.addItemToSplit(p3.id, with: p1.id)
			precondition(session.stageView.paneViews.count == 3)
			precondition(session.undoWorkspaceAction())
			precondition(session.stageView.paneViews.count == 2)
			precondition(session.redoWorkspaceAction())
			precondition(session.stageView.paneViews.count == 3)

			// BUG 3: Unloading live Pinned split pane removes it from split without re-creating handle.
			let createsBeforeUnload = hostC.createdTabs.count
			session.activateItem(p1.id)
			session.perform(.closeTab())
			precondition(session.liveHandle(for: p1.id) == nil, "unloaded Pinned split pane must stay unloaded")
			precondition(hostC.createdTabs.count == createsBeforeUnload,
			             "unloading Pinned split pane must not re-create its handle")
			precondition(session.stageView.paneViews.count == 2)

			precondition(session.undoWorkspaceAction())
			precondition(session.stageView.paneViews.count == 3,
			             "undo unloading Pinned split pane must restore it into the split group")
		}

		// D. BUG 6 & Review #2: Atomic SQLite transactions across activateItem, createNewSplitPane, promotePeekToTodayTab, promotePeekToSplit.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		// D1. Coalesced activation flush failure on 2nd updateLastActiveAt rolls back SQLite active_item_id atomically.
		let db1URL = tempDir.appendingPathComponent("atomic-activate.sqlite")
		let seed1 = try! WorkspaceStore(databaseURL: db1URL)
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let s1 = SpaceRecord(profileID: p1.id, name: "Work", theme: .ocean, sortOrder: 0)
		let t1 = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "T1", currentURL: "https://t1.example/", sortOrder: 0)
		let t2 = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "T2", currentURL: "https://t2.example/", sortOrder: 1)
		try! seed1.applyImport(profiles: [p1], spaces: [s1], items: [t1, t2], setActiveSpaceID: s1.id)
		seed1.close()

		let hostD1 = TestSDKHost()
		let store1 = try! WorkspaceStore(databaseURL: db1URL)
		hostD1.withAPI { ptr in
			let session = BrowserSessionCoordinator(api: ptr, store: store1, showWindow: false)
			hostD1.emitProfileReady(session.profileHandle(for: p1.id)!)
			session.activateItem(t1.id)
			session.flushPendingActivationPersistence()

			var updateCount = 0
			store1.onWrite = { op in
				if op == "updateLastActiveAt" {
					updateCount += 1
					if updateCount == 2 {
						store1.close()
					}
				}
			}
			session.activateItem(t2.id)
			session.flushPendingActivationPersistence()
			store1.onWrite = nil
			session.stop()
		}
		let verify1 = try! WorkspaceStore(databaseURL: db1URL)
		let persistedActive1 = try! verify1.loadSnapshot().spaces.first(where: { $0.id == s1.id })?.activeItemID
		verify1.close()
		precondition(persistedActive1 == t1.id,
		             "failed 2nd updateLastActiveAt in coalesced activation flush must roll back setActiveItem atomically in SQLite")

		// D2. createNewSplitPane SQLite failure rolls back split_groups + items + created handles.
		let db2URL = tempDir.appendingPathComponent("atomic-split.sqlite")
		let seed2 = try! WorkspaceStore(databaseURL: db2URL)
		try! seed2.applyImport(profiles: [p1], spaces: [s1], items: [t1, t2], setActiveSpaceID: s1.id)
		seed2.close()

		let hostD2 = TestSDKHost()
		let store2 = try! WorkspaceStore(databaseURL: db2URL)
		hostD2.withAPI { ptr in
			let session = BrowserSessionCoordinator(api: ptr, store: store2, showWindow: false)
			hostD2.emitProfileReady(session.profileHandle(for: p1.id)!)
			session.activateItem(t1.id)
			let liveBefore = hostD2.liveTabs

			store2.onWrite = { op in
				if op == "setActiveItem" {
					store2.close()
				}
			}
			precondition(session.createNewSplitPane() == nil)
			store2.onWrite = nil
			precondition(session.snapshot.splitGroups.isEmpty)
			precondition(session.stageView.paneViews.isEmpty)
			precondition(hostD2.liveTabs == liveBefore, "failed createNewSplitPane must close newly created handles")
			session.stop()
		}
		let verify2 = try! WorkspaceStore(databaseURL: db2URL)
		let snap2 = try! verify2.loadSnapshot()
		verify2.close()
		precondition(snap2.splitGroups.isEmpty && snap2.items.count == 2,
		             "failed createNewSplitPane must roll back SQLite split_groups and new item atomically")

		// D3. promotePeekToTodayTab & promotePeekToSplit SQLite failures preserve activePeek with zero leaked handles.
		let db3URL = tempDir.appendingPathComponent("atomic-peek.sqlite")
		let seed3 = try! WorkspaceStore(databaseURL: db3URL)
		try! seed3.applyImport(profiles: [p1], spaces: [s1], items: [t1], setActiveSpaceID: s1.id)
		seed3.close()

		let hostD3 = TestSDKHost()
		let store3 = try! WorkspaceStore(databaseURL: db3URL)
		hostD3.withAPI { ptr in
			let session = BrowserSessionCoordinator(api: ptr, store: store3, showWindow: false)
			let profileHandle = session.profileHandle(for: p1.id)!
			hostD3.emitProfileReady(profileHandle)
			session.activateItem(t1.id)
			let t1Handle = session.liveHandle(for: t1.id)!
			let peekHandle = emitPopup(host: hostD3, profile: profileHandle, sourceTab: t1Handle, dispositionCode: 3, url: "https://peek-fail.example/")

			store3.onWrite = { op in
				if op == "setActiveItem" {
					store3.close()
				}
			}
			precondition(session.promotePeekToSplit() == nil)
			store3.onWrite = nil
			precondition(session.state.activePeek?.handle == peekHandle,
			             "failed promotePeekToSplit must keep activePeek intact without leaking peekHandle")

			session.stop()
			precondition(hostD3.closedProfiles.contains(profileHandle) && hostD3.liveTabs.isEmpty,
			             "stop() must still close activePeek handle after failed promotion")
		}
		let verify3 = try! WorkspaceStore(databaseURL: db3URL)
		let snap3 = try! verify3.loadSnapshot()
		verify3.close()
		precondition(snap3.splitGroups.isEmpty && snap3.items.count == 1)

		// D4. promotePeekToTodayTab SQLite failure preserves activePeek with zero leaked handles.
		let db4URL = tempDir.appendingPathComponent("atomic-peek-today.sqlite")
		let seed4 = try! WorkspaceStore(databaseURL: db4URL)
		try! seed4.applyImport(profiles: [p1], spaces: [s1], items: [t1], setActiveSpaceID: s1.id)
		seed4.close()

		let hostD4 = TestSDKHost()
		let store4 = try! WorkspaceStore(databaseURL: db4URL)
		hostD4.withAPI { ptr in
			let session = BrowserSessionCoordinator(api: ptr, store: store4, showWindow: false)
			let profileHandle = session.profileHandle(for: p1.id)!
			hostD4.emitProfileReady(profileHandle)
			session.activateItem(t1.id)
			let t1Handle = session.liveHandle(for: t1.id)!
			let peekHandle = emitPopup(host: hostD4, profile: profileHandle, sourceTab: t1Handle, dispositionCode: 3, url: "https://peek-today-fail.example/")

			store4.onWrite = { op in
				if op == "setActiveItem" {
					store4.close()
				}
			}
			precondition(session.promotePeekToTodayTab() == nil)
			store4.onWrite = nil
			precondition(session.state.activePeek?.handle == peekHandle,
			             "failed promotePeekToTodayTab must keep activePeek intact without leaking peekHandle")

			session.stop()
			precondition(hostD4.closedProfiles.contains(profileHandle) && hostD4.liveTabs.isEmpty)
		}
		let verify4 = try! WorkspaceStore(databaseURL: db4URL)
		let snap4 = try! verify4.loadSnapshot()
		verify4.close()
		precondition(snap4.items.count == 1)
	}

	static func testSplitReloadPreservesSiblingsPeekShadowAndNarrowDropBand() {
		// 1. StagePeekContainerView separates shadow container from clipping container.
		let peekContainer = StagePeekContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		peekContainer.model.isPresented = true
		peekContainer.syncVisibilityAndLayout()
		precondition(peekContainer.cardView.layer?.masksToBounds == false,
		             "outer Peek card shadow container must not clip its drop shadow")
		precondition(peekContainer.cardClipView.layer?.masksToBounds == true,
		             "inner Peek card clip container must clip rounded corners")
		precondition(peekContainer.cardView.layer?.shadowPath != nil)

		// 2. Sidebar split-drop band is narrowed to middle 0.38...0.62 so reordering is effortless.
		let (_, _, _, items) = makeStoreFixture()
		let model = SidebarViewModel()
		let nodes = items.prefix(2).map {
			SidebarTreeNode(id: $0.id, kind: .tab, title: $0.title, urlString: $0.currentURL, isLive: true, section: .today)
		}
		var snap = SidebarSnapshot()
		snap.todayNodes = nodes
		model.update(snap)
		_ = model.beginDrag(items[0].id)
		precondition(model.target(for: items[1].id, verticalFraction: 0.30) == .before(items[1].id),
		             "upper third (0.30) must reorder before rather than split")
		precondition(model.target(for: items[1].id, verticalFraction: 0.50) == .splitWith(items[1].id),
		             "center band (0.50) must offer split drop")
		precondition(model.target(for: items[1].id, verticalFraction: 0.70) == .after(items[1].id),
		             "lower third (0.70) must reorder after rather than split")

		// 3. reloadItem recreating a crashed/unloaded handle inside a Split View preserves sibling panes.
		let host = TestSDKHost()
		SplitReloadFailureOverride.reset()
		SplitReloadFailureOverride.failNextReload = true
		host.withAPI(customize: { SplitReloadFailureOverride.install(on: &$0) }) { ptr in
			let (store, profile, _, splitItemsList) = makeStoreFixture()
			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			host.emitProfileReady(session.profileHandle(for: profile.id)!)

			session.activateItem(splitItemsList[0].id)
			_ = session.splitItems([splitItemsList[0].id, splitItemsList[1].id])
			precondition(session.stageView.paneViews.count == 2)
			let siblingHandle = session.liveHandle(for: splitItemsList[1].id)!
			precondition(session.state.attachedHandles.contains(siblingHandle))

			// Reloading pane 0 when tab_reload fails recreates handle 0 via syncStageForActiveSelection
			// without detaching sibling pane 1.
			session.reloadItem(splitItemsList[0].id)
			precondition(session.stageView.paneViews.count == 2,
			             "reloading a split pane must preserve both panes in the stage")
			precondition(session.state.attachedHandles.contains(siblingHandle),
			             "reloading one split pane must not detach sibling panes")
			precondition(session.liveHandle(for: splitItemsList[0].id) != nil)
		}
	}

	static func testVerticalSplitLayoutDividerDragAndPerPaneToolbarActions() {
		// 1. Vertical layout geometry, horizontal divider pill, and Y-axis drag ratio update.
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
		stage.layoutSubtreeIfNeeded()
		let idA = UUID()
		let idB = UUID()
		let idC = UUID()

		var committedRatios: [Double]?
		stage.onCommitSplitRatios = { committedRatios = $0 }

		let descriptors = [
			StagePaneDescriptor(itemID: idA, title: "Top", urlString: "https://top.example/", isFocused: true),
			StagePaneDescriptor(itemID: idB, title: "Mid", urlString: "https://mid.example/", isFocused: false),
			StagePaneDescriptor(itemID: idC, title: "Bot", urlString: "https://bot.example/", isFocused: false),
		]
		stage.setSplitPanes(descriptors, ratios: [0.5, 0.25, 0.25], orientation: .vertical, theme: .ocean)
		stage.layoutSubtreeIfNeeded()

		precondition(stage.splitOrientation == .vertical)
		precondition(stage.paneViews.count == 3 && stage.splitDividerViews.count == 2)
		let topFrame = stage.paneViews[0].frame
		let midFrame = stage.paneViews[1].frame
		let botFrame = stage.paneViews[2].frame
		precondition(abs(topFrame.width - 900) < 0.5 && abs(midFrame.width - 900) < 0.5 && abs(botFrame.width - 900) < 0.5,
		             "vertical split panes must span full stage width")
		precondition(topFrame.minY > midFrame.minY && midFrame.minY > botFrame.minY,
		             "vertical split panes must stack top-to-bottom in AppKit coordinates")
		precondition(topFrame.height > midFrame.height && abs(midFrame.height - botFrame.height) < 2.0,
		             "vertical split pane heights must reflect [0.5, 0.25, 0.25] ratios")

		let divider0 = stage.splitDividerViews[0]
		precondition(divider0.orientation == .vertical)
		precondition(abs(divider0.frame.width - 900) < 0.5 && abs(divider0.frame.height - StageSplitDividerView.dividerWidth) < 0.5,
		             "vertical split divider must be horizontal full-width bar")
		let pillFrame = divider0.layer?.sublayers?.first?.frame ?? .zero
		precondition(pillFrame.width > pillFrame.height, "vertical split divider pill must be horizontal")

		let dividerMid = NSPoint(x: divider0.frame.midX, y: divider0.frame.midY)
		precondition(stage.hitTest(dividerMid) === divider0, "vertical divider must hit-test for dragging")

		divider0.onDragDelta?(60)
		divider0.onDragFinished?()
		stage.layoutSubtreeIfNeeded()
		precondition(committedRatios != nil && committedRatios![0] > 0.5 && committedRatios![1] < 0.25,
		             "dragging vertical divider downward must grow top pane and shrink lower pane")

		// 2. Context menu share URL helper and orientation title switching.
		let menuNodes = [
			SidebarTreeNode(id: idA, kind: .tab, title: "Top", urlString: "https://top.example/page", section: .today),
			SidebarTreeNode(id: idB, kind: .tab, title: "Blank", urlString: "about:blank", section: .today),
			SidebarTreeNode(id: idC, kind: .tab, title: "Bot", urlString: "https://bot.example/run", section: .today),
		]
		let sharedURLs = SidebarSplitShareHelper.shareableURLs(for: menuNodes)
		precondition(sharedURLs.map(\.absoluteString) == ["https://top.example/page", "https://bot.example/run"],
		             "Share Split View must collect all valid http/https pane URLs in order")
		precondition(SidebarSplitGroupContextMenuContent.orientationMenuTitle(for: .horizontal) == "Convert to Vertical Split View")
		precondition(SidebarSplitGroupContextMenuContent.orientationMenuTitle(for: .vertical) == "Convert to Horizontal Split View")

		// 3. Coordinator per-pane nav state propagation, toolbar actions, and orientation toggle.
		let host = TestSDKHost()
		host.withAPI { ptr in
			let (store, profile, _, items) = makeStoreFixture()
			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			let profileHandle = session.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			session.activateItem(items[0].id)
			let group = session.splitItems([items[0].id, items[1].id])!
			precondition(session.stageView.splitOrientation == .horizontal)
			precondition(session.sidebarView.model.splitOrientation(for: group.id) == .horizontal)

			let h0 = session.liveHandle(for: items[0].id)!
			let h1 = session.liveHandle(for: items[1].id)!
			emitNavState(host: host, profile: profileHandle, tab: h0, canBack: true, canForward: false, isLoading: false)
			emitNavState(host: host, profile: profileHandle, tab: h1, canBack: false, canForward: true, isLoading: true)

			let pane0 = session.stageView.paneView(for: items[0].id)!
			let pane1 = session.stageView.paneView(for: items[1].id)!
			precondition(pane0.headerModel.canGoBack && !pane0.headerModel.canGoForward && !pane0.headerModel.isLoading)
			precondition(!pane1.headerModel.canGoBack && pane1.headerModel.canGoForward && pane1.headerModel.isLoading)

			pane0.headerModel.onBack?()
			precondition(host.backTabs == [h0], "pane Back button must invoke tab_back on that pane's handle")
			pane1.headerModel.onForward?()
			precondition(host.forwardTabs == [h1], "pane Forward button must invoke tab_forward on that pane's handle")
			precondition(session.activeItem?.id == items[1].id, "interacting with pane 1 toolbar must focus pane 1")
			pane1.headerModel.onReload?()
			precondition(host.stoppedTabs == [h1], "Reload button while loading must invoke tab_stop")
			pane0.headerModel.onReload?()
			precondition(host.reloadedCalls.map(\.tab) == [h0], "Reload button while idle must invoke tab_reload")

			pane1.headerModel.onEditURL?()
			precondition(session.activeItem?.id == items[1].id, "clicking pane URL must focus that pane")
			precondition(session.isAnyOmnibarOpen, "clicking pane URL must open URL editing")

			// Toggle orientation via sidebar model -> updates stage, sidebar snapshot, and store.
			session.sidebarView.model.toggleSplitOrientation(group.id)
			precondition(session.stageView.splitOrientation == .vertical)
			precondition(session.sidebarView.model.splitOrientation(for: group.id) == .vertical)
			precondition(session.snapshot.splitGroups.first(where: { $0.id == group.id })?.orientation == .vertical)
		}
	}

	static func testSplitPaneToolbarVisibilityMenusThemeHookAndPerPaneBezel() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		container.layoutSubtreeIfNeeded()

		let leftID = UUID()
		let rightID = UUID()
		let descriptors = [
			StagePaneDescriptor(
				itemID: leftID,
				title: "Google",
				urlString: "https://www.google.com/search?q=notifications",
				isFocused: true,
				canGoBack: true,
				canGoForward: false,
				isLoading: false,
				pageThemeColor: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
			),
			StagePaneDescriptor(
				itemID: rightID,
				title: "David Walsh Blog",
				urlString: "https://davidwalsh.name/demo/notifications-api.php",
				isFocused: false,
				canGoBack: false,
				canGoForward: false,
				isLoading: true,
				pageThemeColor: NSColor(srgbRed: 0.99, green: 0.99, blue: 0.99, alpha: 1.0)
			),
		]
		container.stage.setSplitPanes(descriptors, ratios: [0.5, 0.5], orientation: .horizontal, theme: .default)
		container.layoutSubtreeIfNeeded()

		let leftPane = container.stage.paneView(for: leftID)!
		let rightPane = container.stage.paneView(for: rightID)!

		// 1. Leftmost pane shows sidebar.left toggle ONLY when sidebar is collapsed.
		var presentation = container.presentation
		presentation.pinned = true
		container.apply(presentation, animated: false)
		precondition(!leftPane.headerModel.showsSidebarToggle && !rightPane.headerModel.showsSidebarToggle,
		             "sidebar toggle must be hidden on split panes when sidebar is expanded")

		presentation.pinned = false
		container.apply(presentation, animated: false)
		precondition(leftPane.headerModel.showsSidebarToggle && !rightPane.headerModel.showsSidebarToggle,
		             "sidebar toggle must appear only on leftmost pane when sidebar is collapsed")

		// 2. Focused Split View pane shows Reload, Site Controls, and Split View Options;
		//    unfocused panes hide them until hovered or Site Controls / Split Options is open.
		precondition(leftPane.headerModel.showsReloadButton &&
		             leftPane.headerModel.showsSiteControlsButton &&
		             leftPane.headerModel.showsSplitOptionsButton,
		             "focused Split View top bar must show Reload, Site Controls, and Split View Options")
		precondition(!rightPane.headerModel.showsReloadButton &&
		             !rightPane.headerModel.showsSiteControlsButton &&
		             !rightPane.headerModel.showsSplitOptionsButton,
		             "unhovered secondary split pane must hide Reload, Site Controls, and Split View Options")
		rightPane.headerModel.isHeaderHovered = true
		precondition(rightPane.headerModel.showsReloadButton &&
		             rightPane.headerModel.showsSiteControlsButton &&
		             rightPane.headerModel.showsSplitOptionsButton,
		             "hovering unfocused Split View top bar must reveal Reload, Site Controls, and Split View Options")
		rightPane.headerModel.isHeaderHovered = false
		rightPane.headerModel.isSiteControlsPresented = true
		precondition(rightPane.headerModel.showsReloadButton &&
		             rightPane.headerModel.showsSiteControlsButton &&
		             rightPane.headerModel.showsSplitOptionsButton,
		             "open Site Controls popover must keep Split View top bar controls visible")
		rightPane.headerModel.isSiteControlsPresented = false
		rightPane.headerModel.isSplitOptionsMenuOpen = true
		precondition(rightPane.headerModel.showsSplitOptionsButton &&
		             rightPane.headerModel.showsSiteControlsButton,
		             "open Split View Options menu must keep Split View top bar controls visible")
		rightPane.headerModel.isSplitOptionsMenuOpen = false

		// 3. Bold host + dimmed path split preserves displayLabel.
		let leftParts = leftPane.headerModel.displayURLParts
		precondition(leftParts.host == "google.com" && leftParts.pathAndQuery == "/search?q=notifications")
		precondition(leftPane.headerModel.displayLabel == "google.com/search?q=notifications")
		let rightParts = rightPane.headerModel.displayURLParts
		precondition(rightParts.host == "davidwalsh.name" && rightParts.pathAndQuery == "/demo/notifications-api.php")

		// 4. Per-pane background/ink theme hook adapts light vs dark surfaces independently.
		precondition(leftPane.headerModel.resolvedHeaderTheme.isDarkSurface,
		             "dark page theme color must resolve dark header surface with light ink")
		precondition(!rightPane.headerModel.resolvedHeaderTheme.isDarkSurface,
		             "light page theme color must resolve light header surface with dark ink")

		// 5. 4-group Split View Options menu (titles, separators, enablement, orientation flip).
		let horizontalMenu = StagePaneSplitOptionsMenuBuilder.buildMenu(
			configuration: leftPane.headerModel.splitOptionsConfiguration,
			onMoveBackward: {},
			onMoveForward: {},
			onAddTrailingSplit: {},
			onAddLeadingSplit: {},
			onSeparateTab: {},
			onToggleOrientation: {},
			onShareSplitView: {}
		)
		let horizontalTitles = horizontalMenu.items.map { $0.isSeparatorItem ? "---" : $0.title }
		precondition(horizontalTitles == [
			"Move Left",
			"Move Right",
			"---",
			"Add Right Split",
			"Add Left Split",
			"---",
			"Separate Tab from Split",
			"Convert to Vertical Split View",
			"---",
			"Share Split View…"
		], "horizontal Split View Options menu must have exact 4-group Arc layout")
		precondition(!horizontalMenu.items[0].isEnabled && horizontalMenu.items[1].isEnabled,
		             "pane 0 must disable Move Left and enable Move Right")

		let rightMenu = StagePaneSplitOptionsMenuBuilder.buildMenu(
			configuration: StagePaneSplitOptionsConfiguration(
				paneIndex: 1,
				paneCount: 2,
				orientation: .vertical,
				canAddSplit: true,
				canShareSplitView: true
			),
			onMoveBackward: {},
			onMoveForward: {},
			onAddTrailingSplit: {},
			onAddLeadingSplit: {},
			onSeparateTab: {},
			onToggleOrientation: {},
			onShareSplitView: {}
		)
		let verticalTitles = rightMenu.items.map { $0.isSeparatorItem ? "---" : $0.title }
		precondition(verticalTitles == [
			"Move Up",
			"Move Down",
			"---",
			"Add Bottom Split",
			"Add Top Split",
			"---",
			"Separate Tab from Split",
			"Convert to Horizontal Split View",
			"---",
			"Share Split View…"
		], "vertical Split View Options menu must flip labels and convert title")
		precondition(rightMenu.items[0].isEnabled && !rightMenu.items[1].isEnabled,
		             "last pane must enable Move Up and disable Move Down")

		// 6. Per-pane top-bezel loading indicator lifecycle in Split View.
		container.updateSplitPaneLoadingStates([leftID: false, rightID: true], animated: false)
		container.layoutSubtreeIfNeeded()
		precondition(container.usesPerPaneBezelProgress && container.bezelProgressView.isHidden)
		precondition(container.paneBezelProgressViews[leftID]!.isHidden && !container.paneBezelProgressViews[rightID]!.isHidden,
		             "only the loading split pane must show a top-bezel loading indicator")
		container.stage.setSplitPanes([], ratios: [], orientation: .horizontal, theme: .default)
		container.layoutSubtreeIfNeeded()
		precondition(container.paneBezelProgressViews.isEmpty)

		// 7. SidebarSnapshot.isActiveTabInSplitView hides sidebar nav buttons during Split View.
		let (store, profile, space, items) = makeStoreFixture()
		let host = TestSDKHost()
		host.withAPI { ptr in
			let session = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { session.stop() }
			host.emitProfileReady(session.profileHandle(for: profile.id)!)
			session.activateItem(items[0].id)
			precondition(!session.sidebarView.model.snapshot.isActiveTabInSplitView)
			_ = session.splitItems([items[0].id, items[1].id])
			precondition(session.sidebarView.model.snapshot.isActiveTabInSplitView,
			             "SidebarSnapshot must flag isActiveTabInSplitView so SidebarHeaderView hides redundant nav controls")
			precondition(session.state.activeSpace?.id == space.id)
		}
	}

	static func testPageThemeColorEventsQuerySplitSyncAndClearOnNavigationClose() {
		let (store, profile, space, _) = makeStoreFixture()
		let pinnedDark = SidebarItemRecord(
			profileID: space.profileID,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Dark Docs",
			anchorURL: "https://dark.example/",
			currentURL: "https://dark.example/",
			sortOrder: 0
		)
		let pinnedLight = SidebarItemRecord(
			profileID: space.profileID,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Light Blog",
			anchorURL: "https://light.example/",
			currentURL: "https://light.example/",
			sortOrder: 1
		)
		try! store.insertItem(pinnedDark)
		try! store.insertItem(pinnedLight)
		_ = try! store.createSplitGroup(itemIDs: [pinnedDark.id, pinnedLight.id], ratios: [0.5, 0.5])
		try! store.setActiveItem(spaceID: space.id, itemID: pinnedDark.id)

		let host = TestSDKHost(capabilities: UInt64(RI_CAP_FAVICON | RI_CAP_THEME_COLOR))
		host.onTabGetThemeColor = { handle, outColor in
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			var color = ri_theme_color()
			color.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
			if let configured = host.themeColorByTab[handle] {
				color = configured
				color.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
			} else if host.createdTabs.first?.handle == handle {
				color.has_color = 1; color.r = 20; color.g = 22; color.b = 28; color.a = 255
			} else if host.createdTabs.count >= 2 && host.createdTabs[1].handle == handle {
				color.has_color = 1; color.r = 250; color.g = 250; color.b = 252; color.a = 255
			}
			outColor.pointee = color
			return RI_OK
		}

		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			precondition(coordinator.hasThemeColorAPI)
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			let darkHandle = coordinator.liveHandle(for: pinnedDark.id)!
			let lightHandle = coordinator.liveHandle(for: pinnedLight.id)!
			precondition(
				darkHandle != lightHandle
					&& host.createdTabs.count >= 2
					&& darkHandle == host.createdTabs[0].handle
					&& lightHandle == host.createdTabs[1].handle
			)

			// 1. Initial split attach queries tab_get_theme_color and syncs into WorkspaceSessionState + StagePaneView.
			precondition(coordinator.pageThemeColor(for: pinnedDark.id) != nil,
			             "split attach must query and store dark pageThemeColor in WorkspaceSessionState")
			precondition(coordinator.pageThemeColor(for: pinnedLight.id) != nil,
			             "split attach must query and store light pageThemeColor in WorkspaceSessionState")
			let darkPane = coordinator.stageView.paneView(for: pinnedDark.id)!
			let lightPane = coordinator.stageView.paneView(for: pinnedLight.id)!
			precondition(darkPane.headerModel.resolvedHeaderTheme.isDarkSurface,
			             "dark page theme color must adapt left split pane top bar to dark surface")
			precondition(!lightPane.headerModel.resolvedHeaderTheme.isDarkSurface,
			             "light page theme color must adapt right split pane top bar to light surface")

			// 2. Live RI_THEME_COLOR_CHANGED dynamically flips pane polarity independently.
			emitThemeColor(host: host, profile: profileHandle, tab: darkHandle, hasColor: true, r: 248, g: 249, b: 250, a: 255)
			emitThemeColor(host: host, profile: profileHandle, tab: lightHandle, hasColor: true, r: 16, g: 18, b: 24, a: 255)
			precondition(!darkPane.headerModel.resolvedHeaderTheme.isDarkSurface,
			             "RI_THEME_COLOR_CHANGED with light color must flip pane header to light surface")
			precondition(lightPane.headerModel.resolvedHeaderTheme.isDarkSurface,
			             "RI_THEME_COLOR_CHANGED with dark color must flip pane header to dark surface")

			// 3. SPA same-document navigation preserves pageThemeColor across RI_NAVIGATION_STARTED;
			//    RI_NAVIGATION_FINISHED queries tab_get_theme_color and updates/clears accordingly;
			//    RI_RENDERER_TERMINATED clears pageThemeColor.
			let retainedColorBeforeSPA = coordinator.pageThemeColor(for: pinnedLight.id)
			precondition(retainedColorBeforeSPA != nil)
			host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: lightHandle, url: "https://light.example/spa-route")
			precondition(coordinator.pageThemeColor(for: pinnedLight.id) == retainedColorBeforeSPA,
			             "RI_NAVIGATION_STARTED must preserve pageThemeColor during SPA navigation")
			precondition(lightPane.headerModel.pageThemeColor == retainedColorBeforeSPA,
			             "RI_NAVIGATION_STARTED must preserve StagePaneView pageThemeColor")

			// Same-document SPA finish with unchanged tab_get_theme_color keeps themed surface.
			host.themeColorByTab[lightHandle] = makeThemeColor(hasColor: true, r: 16, g: 18, b: 24, a: 255)
			host.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: lightHandle, url: "https://light.example/spa-route")
			precondition(coordinator.pageThemeColor(for: pinnedLight.id) != nil && lightPane.headerModel.resolvedHeaderTheme.isDarkSurface,
			             "SPA RI_NAVIGATION_FINISHED must retain theme color from tab_get_theme_color")

			// Cross-document finish to an unthemed page clears pageThemeColor via tab_get_theme_color.
			host.themeColorByTab[lightHandle] = makeThemeColor(hasColor: false)
			host.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: lightHandle, url: "https://plain.example/")
			precondition(coordinator.pageThemeColor(for: pinnedLight.id) == nil,
			             "RI_NAVIGATION_FINISHED on unthemed document must clear pageThemeColor")
			precondition(lightPane.headerModel.pageThemeColor == nil,
			             "RI_NAVIGATION_FINISHED on unthemed document must clear StagePaneView pageThemeColor")

			// Semi-transparent <meta name="theme-color"> composites over default surface instead of forcing alpha: 1.0,
			// and active vs. inactive themed headers maintain distinct contrast.
			let semiTransparentBlack = NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.2)
			let compositedOnLight = StagePaneHeaderTheme.forPageThemeColor(
				semiTransparentBlack,
				isFocused: true,
				fallbackColors: BrowserColors(isDark: false)
			)
			precondition(!compositedOnLight.isDarkSurface,
			             "rgba(0,0,0,0.2) composited on light surface must remain a light surface, not forced opaque black")

			let themedDark = NSColor(srgbRed: 0.10, green: 0.14, blue: 0.22, alpha: 1.0)
			let activeThemedDark = StagePaneHeaderTheme.forPageThemeColor(themedDark, isFocused: true)
			let inactiveThemedDark = StagePaneHeaderTheme.forPageThemeColor(themedDark, isFocused: false)
			precondition(activeThemedDark.backgroundColor != inactiveThemedDark.backgroundColor,
			             "focused and unfocused themed dark pane headers must preserve distinct background contrast")
			precondition(activeThemedDark.borderColor != inactiveThemedDark.borderColor,
			             "focused and unfocused themed dark pane headers must preserve distinct border contrast")

			let themedLight = NSColor(srgbRed: 0.96, green: 0.94, blue: 0.90, alpha: 1.0)
			let activeThemedLight = StagePaneHeaderTheme.forPageThemeColor(themedLight, isFocused: true)
			let inactiveThemedLight = StagePaneHeaderTheme.forPageThemeColor(themedLight, isFocused: false)
			precondition(activeThemedLight.backgroundColor != inactiveThemedLight.backgroundColor,
			             "focused and unfocused themed light pane headers must preserve distinct background contrast")

			// 4. Renderer termination and tab unloading clear pageThemeColor.
			emitThemeColor(host: host, profile: profileHandle, tab: darkHandle, hasColor: true, r: 18, g: 20, b: 24, a: 255)
			precondition(coordinator.pageThemeColor(for: pinnedDark.id) != nil)
			host.emit(RI_RENDERER_TERMINATED, profile: profileHandle, tab: darkHandle, code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			precondition(coordinator.pageThemeColor(for: pinnedDark.id) == nil,
			             "RI_RENDERER_TERMINATED must clear pageThemeColor")
			precondition(darkPane.headerModel.pageThemeColor == nil,
			             "RI_RENDERER_TERMINATED must clear StagePaneView pageThemeColor")

			emitThemeColor(host: host, profile: profileHandle, tab: darkHandle, hasColor: true, r: 18, g: 20, b: 24, a: 255)
			precondition(coordinator.pageThemeColor(for: pinnedDark.id) != nil)
			coordinator.closeLiveHandleOnly(for: pinnedDark.id)
			precondition(coordinator.pageThemeColor(for: pinnedDark.id) == nil,
			             "closing/unloading a tab must clear pageThemeColor from WorkspaceSessionState")
			precondition(darkPane.headerModel.pageThemeColor == nil,
			             "closing/unloading a pinned split tab must clear StagePaneView pageThemeColor")

			// 5. Split View Cmd+T centers on the window while Cmd+L centers on the active split pane.
			coordinator.perform(.newTab)
			precondition(coordinator.layout.commandBarTargetPaneItemID == nil,
			             "Cmd+T in horizontal Split View must not lock to a single split pane")
			precondition(coordinator.layout.commandBar.targetHorizontalBounds == nil,
			             "Cmd+T in horizontal Split View must center on the window")
			coordinator.commandBarDismiss()

			coordinator.perform(.editLocation)
			precondition(coordinator.layout.commandBarTargetPaneItemID == coordinator.activeItem?.id,
			             "Cmd+L in horizontal Split View must target the active split pane")
			precondition(coordinator.layout.commandBar.targetHorizontalBounds != nil,
			             "Cmd+L in horizontal Split View must center over the active split pane")
			coordinator.commandBarDismiss()
		}

		// 6. Cross-profile stage split drop preserves pinned anchorURL and atomically supports Undo/Redo.
		testCrossProfileStageSplitDropPreservesAnchorAndUndo()
	}

	static func testCrossProfileStageSplitDropPreservesAnchorAndUndo() {
		let store = try! WorkspaceStore.inMemory()
		let profile1 = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 0)
		let profile2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let space1 = SpaceRecord(profileID: profile1.id, name: "Home", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile2.id, name: "Work", sortOrder: 1)
		try! store.createProfile(profile1)
		try! store.createProfile(profile2)
		try! store.createSpace(space1)
		try! store.createSpace(space2)
		try! store.setActiveSpace(id: space2.id)

		let sourceToday = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Draft Doc",
			anchorURL: nil,
			currentURL: "https://docs.personal.example/draft",
			sortOrder: 0
		)
		let targetPinned = SidebarItemRecord(
			profileID: profile2.id,
			spaceID: space2.id,
			section: .pinned,
			kind: .tab,
			title: "Work Board",
			anchorURL: "https://board.work.example/",
			currentURL: "https://board.work.example/",
			sortOrder: 0
		)
		try! store.insertItem(sourceToday)
		try! store.insertItem(targetPinned)
		try! store.setActiveItem(spaceID: space1.id, itemID: sourceToday.id)
		try! store.setActiveItem(spaceID: space2.id, itemID: targetPinned.id)

		let host = TestSDKHost()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			if let p2Handle = coordinator.profileHandle(for: profile2.id) {
				host.emitProfileReady(p2Handle)
			}

			// Drop Profile 1 Today tab onto Profile 2 Pinned tab as a split pane.
			coordinator.addItemToSplit(sourceToday.id, with: targetPinned.id, atSlotIndex: 1)
			let moved = coordinator.state.item(for: sourceToday.id)!
			precondition(moved.profileID == profile2.id && moved.spaceID == space2.id && moved.section == .pinned,
			             "cross-profile stage split drop must move dragged tab into target profile/space/pinned section")
			precondition(moved.anchorURL == "https://docs.personal.example/draft",
			             "cross-profile stage split drop onto Pinned target must assign pinned anchorURL via performItemMove")
			precondition(moved.splitGroupID != nil && moved.splitGroupID == coordinator.state.item(for: targetPinned.id)?.splitGroupID,
			             "cross-profile stage split drop must join target split group")

			// Single Undo dissolves split AND returns item to Profile 1 / Space 1 / Today with anchorURL == nil.
			precondition(coordinator.undoWorkspaceAction(), "cross-profile stage split drop must be undoable")
			let undone = coordinator.state.item(for: sourceToday.id)!
			precondition(undone.splitGroupID == nil && coordinator.state.item(for: targetPinned.id)?.splitGroupID == nil,
			             "undo must dissolve the split group")
			precondition(undone.profileID == profile1.id && undone.spaceID == space1.id && undone.section == .today,
			             "undo must restore item to original profile, space, and Today section")
			precondition(undone.anchorURL == nil,
			             "undo must restore original nil anchorURL")

			// Single Redo moves item back to Profile 2 / Space 2 / Pinned with anchorURL and re-joins split group.
			precondition(coordinator.redoWorkspaceAction(), "cross-profile stage split drop must be redoable")
			let redone = coordinator.state.item(for: sourceToday.id)!
			precondition(redone.profileID == profile2.id && redone.spaceID == space2.id && redone.section == .pinned,
			             "redo must move item back to target profile, space, and Pinned section")
			precondition(redone.anchorURL == "https://docs.personal.example/draft",
			             "redo must restore pinned anchorURL")
			precondition(redone.splitGroupID != nil && redone.splitGroupID == coordinator.state.item(for: targetPinned.id)?.splitGroupID,
			             "redo must restore the split group")
		}
	}
}

private enum SplitPSLOverride {
	static var queries: [(String, String)] = []

	static func reset() {
		queries.removeAll()
	}

	static func install(on api: inout ri_api_v2) {
		api.url_same_registrable_domain = { urlAPtr, urlBPtr, outSame in
			guard let urlAPtr, let urlBPtr, let outSame else { return RI_INVALID_ARGUMENT }
			let urlA = String(cString: urlAPtr)
			let urlB = String(cString: urlBPtr)
			SplitPSLOverride.queries.append((urlA, urlB))
			guard let hostA = URLComponents(string: urlA)?.host?.lowercased(), !hostA.isEmpty,
			      let hostB = URLComponents(string: urlB)?.host?.lowercased(), !hostB.isEmpty else {
				outSame.pointee = 0
				return RI_OK
			}
			let registrable: (String) -> String = { host in
				let parts = host.split(separator: ".").map(String.init)
				guard parts.count >= 2 else { return host }
				let lastTwo = "\(parts[parts.count - 2]).\(parts[parts.count - 1])"
				if ["co.uk", "github.io"].contains(lastTwo), parts.count >= 3 {
					return parts.suffix(3).joined(separator: ".")
				}
				return lastTwo
			}
			outSame.pointee = (hostA == hostB || registrable(hostA) == registrable(hostB)) ? 1 : 0
			return RI_OK
		}
	}
}

private enum SplitReloadFailureOverride {
	static var failNextReload = false
	static var baseReload: (@convention(c) (ri_handle, Int32) -> ri_status)?

	static func reset() {
		failNextReload = false
		baseReload = nil
	}

	static func install(on api: inout ri_api_v2) {
		baseReload = api.tab_reload
		api.tab_reload = { handle, ignoreCache in
			if SplitReloadFailureOverride.failNextReload {
				SplitReloadFailureOverride.failNextReload = false
				return RI_FAILED
			}
			return SplitReloadFailureOverride.baseReload?(handle, ignoreCache) ?? RI_OK
		}
	}
}
