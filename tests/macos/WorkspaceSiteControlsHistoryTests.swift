import AppKit
import Foundation
import SQLite3

private enum SiteControlsMockSDK {
	struct PermissionKey: Hashable {
		let profile: ri_handle
		let origin: String
		let type: UInt32
	}

	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 500
	static var permissionResponses: [(UInt64, ri_permission_decision)] = []
	static var pendingRequests: [UInt64: (profile: ri_handle, origin: String, type: ri_permission_type)] = [:]
	static var contentSettings: [PermissionKey: ri_site_permission_setting] = [:]
	static var permissionQueryCount = 0
	static var clearedSiteDataCalls: [(ri_handle, String)] = []
	static var deletedHistoryURLs: [(ri_handle, String)] = []
	static var clearedHistoryProfiles: [ri_handle] = []
	static var zoomCalls: [(ri_handle, Double)] = []
	static var evaluatedScripts: [(ri_handle, UInt64, String)] = []
	static var createdTabURLs: [String] = []

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 500
		permissionResponses.removeAll()
		pendingRequests.removeAll()
		contentSettings.removeAll()
		permissionQueryCount = 0
		clearedSiteDataCalls.removeAll()
		deletedHistoryURLs.removeAll()
		clearedHistoryProfiles.removeAll()
		zoomCalls.removeAll()
		evaluatedScripts.removeAll()
		createdTabURLs.removeAll()
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitNavigationStarted(profile: ri_handle, tab: ri_handle, url: String) {
		url.withCString { cURL in
			let textPtr = strdup("")
			defer { free(textPtr) }
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAVIGATION_STARTED
			event.profile = profile
			event.tab = tab
			event.code = 0
			event.url = cURL
			event.text = UnsafePointer(textPtr)
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitNavigationFinished(
		profile: ri_handle,
		tab: ri_handle,
		url: String,
		code: Int32 = 0,
		title: String? = nil
	) {
		url.withCString { cURL in
			let textPtr = strdup(title ?? "")
			defer { free(textPtr) }
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAVIGATION_FINISHED
			event.profile = profile
			event.tab = tab
			event.code = code
			event.url = cURL
			event.text = UnsafePointer(textPtr)
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitTitleChanged(profile: ri_handle, tab: ri_handle, url: String = "", title: String) {
		url.withCString { cURL in
			title.withCString { cTitle in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_TITLE_CHANGED
				event.profile = profile
				event.tab = tab
				event.url = cURL
				event.text = cTitle
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}
	}

	static func emitPermissionRequested(
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		type: ri_permission_type,
		origin: String
	) {
		let normalized = URLCleaner.normalizedOrigin(for: origin) ?? origin.lowercased()
		pendingRequests[requestID] = (profile: profile, origin: normalized, type: type)
		origin.withCString { cOrigin in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_PERMISSION_REQUESTED
			event.profile = profile
			event.tab = tab
			event.request_id = requestID
			event.code = Int32(type.rawValue)
			event.url = cOrigin
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { cb, ctx in
			SiteControlsMockSDK.callback = cb
			SiteControlsMockSDK.context = ctx
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = SiteControlsMockSDK.nextHandle
			SiteControlsMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = SiteControlsMockSDK.nextHandle
			SiteControlsMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = SiteControlsMockSDK.nextHandle
			SiteControlsMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.tab_create = { _, urlPtr, outTab in
			let handle = SiteControlsMockSDK.nextHandle
			SiteControlsMockSDK.nextHandle += 1
			if let urlPtr {
				SiteControlsMockSDK.createdTabURLs.append(String(cString: urlPtr))
			}
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_set_zoom = { handle, factor in
			SiteControlsMockSDK.zoomCalls.append((handle, factor))
			return RI_OK
		}
		api.tab_evaluate_javascript = { handle, requestID, scriptPtr in
			let script = scriptPtr.map { String(cString: $0) } ?? ""
			SiteControlsMockSDK.evaluatedScripts.append((handle, requestID, script))
			return RI_OK
		}
		api.tab_respond_permission = { requestID, decision in
			SiteControlsMockSDK.permissionResponses.append((requestID, decision))
			if let pending = SiteControlsMockSDK.pendingRequests.removeValue(forKey: requestID) {
				let key = PermissionKey(profile: pending.profile, origin: pending.origin, type: pending.type.rawValue)
				switch decision {
				case RI_PERMISSION_ALLOW_PERSISTENT:
					SiteControlsMockSDK.contentSettings[key] = RI_SITE_PERMISSION_ALLOW
				case RI_PERMISSION_DENY:
					SiteControlsMockSDK.contentSettings[key] = RI_SITE_PERMISSION_BLOCK
				default:
					break
				}
			}
			return RI_OK
		}
		api.profile_get_site_permission = { profile, originPtr, permType, outSetting in
			guard let originPtr, let outSetting else { return RI_INVALID_ARGUMENT }
			SiteControlsMockSDK.permissionQueryCount += 1
			let raw = String(cString: originPtr)
			guard let normalized = URLCleaner.normalizedOrigin(for: raw) else { return RI_INVALID_ARGUMENT }
			let key = PermissionKey(profile: profile, origin: normalized, type: permType.rawValue)
			outSetting.pointee = SiteControlsMockSDK.contentSettings[key] ?? RI_SITE_PERMISSION_ASK
			return RI_OK
		}
		api.profile_set_site_permission = { profile, originPtr, permType, setting in
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let raw = String(cString: originPtr)
			guard let normalized = URLCleaner.normalizedOrigin(for: raw) else { return RI_INVALID_ARGUMENT }
			let key = PermissionKey(profile: profile, origin: normalized, type: permType.rawValue)
			if setting == RI_SITE_PERMISSION_ASK {
				SiteControlsMockSDK.contentSettings.removeValue(forKey: key)
			} else {
				SiteControlsMockSDK.contentSettings[key] = setting
			}
			return RI_OK
		}
		api.profile_clear_site_data = { profile, originPtr in
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let raw = String(cString: originPtr)
			guard let normalized = URLCleaner.normalizedOrigin(for: raw) else { return RI_INVALID_ARGUMENT }
			SiteControlsMockSDK.clearedSiteDataCalls.append((profile, normalized))
			SiteControlsMockSDK.contentSettings = SiteControlsMockSDK.contentSettings.filter {
				!($0.key.profile == profile && $0.key.origin == normalized)
			}
			return RI_OK
		}
		api.profile_delete_history_url = { profile, urlPtr in
			guard let urlPtr else { return RI_INVALID_ARGUMENT }
			SiteControlsMockSDK.deletedHistoryURLs.append((profile, String(cString: urlPtr)))
			return RI_OK
		}
		api.profile_clear_history = { profile in
			SiteControlsMockSDK.clearedHistoryProfiles.append(profile)
			return RI_OK
		}
		return api
	}
}

enum WorkspaceSiteControlsHistoryTests {
	static func runAll() {
		testURLCleaner()
		testV3ToV4MigrationAndStoreCRUD()
		testCoordinatorHistoryRecordingTitleUpdateAndCommands()
		testHistoryNavigationGuardsAndURLScopedTitles()
		testPermissionsClearSiteDataAndBoosts()
		testSidebarViewModelHelpersAndForwarding()
	}

	private static func makeTempDir() -> URL {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-site-controls-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	// MARK: - 1. URLCleaner

	static func testURLCleaner() {
		// Strips all tracking params without leaving trailing '?'.
		precondition(
			URLCleaner.clean("https://example.com/article?utm_source=hn&utm_medium=social&fbclid=abc123")
				== "https://example.com/article",
			"stripping all query items must omit trailing question mark"
		)

		// Preserves fragment when all query items are stripped.
		precondition(
			URLCleaner.clean("https://example.com/article?UTM_CAMPAIGN=spring&gclid=xyz#section-2")
				== "https://example.com/article#section-2",
			"stripping all query items must preserve fragment"
		)

		// Preserves functional params, paths, ports, and fragments while removing all known tracking names.
		let exactTracking = [
			"fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid",
			"mc_cid", "mc_eid", "igshid", "si", "ref_src", "ref_url",
			"spm", "_hsenc", "_hsmi", "yclid", "oly_enc_id", "oly_anon_id",
			"vero_id", "mkt_tok"
		]
		for param in exactTracking {
			let dirty = "https://shop.example:8443/items/42?q=shoes%20blue&\(param)=track99&page=2#reviews"
			let cleaned = URLCleaner.clean(dirty)
			precondition(
				cleaned == "https://shop.example:8443/items/42?q=shoes%20blue&page=2#reviews",
				"URLCleaner must strip '\(param)' while preserving port, path, functional params, and fragment; got \(cleaned)"
			)
		}

		// Case-insensitive parameter matching and HTTP support.
		precondition(
			URLCleaner.clean("http://news.example/story?FBCLID=1&utm_term=test&id=9")
				== "http://news.example/story?id=9",
			"URLCleaner must match tracking names case-insensitively on HTTP URLs"
		)

		// Non-HTTP(S) URLs remain untouched.
		let untouchedCases = [
			"",
			"about:blank",
			"file:///Users/alice/report.html?utm_source=local",
			"chrome://settings?si=123",
			"devtools://devtools/bundled/inspector.html?utm_medium=x",
			"mailto:user@example.com?utm_source=app"
		]
		for raw in untouchedCases {
			precondition(URLCleaner.clean(raw) == raw, "non-HTTP(S) URL must remain unchanged: \(raw)")
		}

		// Origin normalization checks.
		precondition(URLCleaner.normalizedOrigin(for: "https://Example.COM:443/path?a=1#b") == "https://example.com")
		precondition(URLCleaner.normalizedOrigin(for: "http://Example.COM:80/path") == "http://example.com")
		precondition(URLCleaner.normalizedOrigin(for: "https://Example.COM:8443/path") == "https://example.com:8443")
		precondition(URLCleaner.normalizedOrigin(for: "file:///tmp/index.html") == nil)
		precondition(URLCleaner.normalizedOrigin(for: "about:blank") == nil)
	}

	// MARK: - 2. Schema Migration v3 -> v4 & Store CRUD

	static func testV3ToV4MigrationAndStoreCRUD() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profileID = UUID()
		let otherProfileID = UUID()
		let spaceID = UUID()
		let itemID = UUID()
		let boostID = UUID()
		let downloadID = UUID()
		let epoch = Date(timeIntervalSince1970: 1_760_000_000).timeIntervalSinceReferenceDate

		// Seed a schema v3 database directly via raw SQLite.
		var rawDB: OpaquePointer?
		precondition(sqlite3_open_v2(dbURL.path, &rawDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK && rawDB != nil)
		let v3DDL = """
		PRAGMA foreign_keys = ON;
		CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);
		CREATE TABLE workspace_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
		CREATE TABLE profiles (id TEXT PRIMARY KEY, engine_key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at REAL NOT NULL);
		CREATE TABLE spaces (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, name TEXT NOT NULL, icon_name TEXT NOT NULL, theme_json TEXT NOT NULL, sort_order INTEGER NOT NULL, active_item_id TEXT, created_at REAL NOT NULL);
		CREATE TABLE sidebar_items (
			id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
			space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE, parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE,
			section TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL, custom_title TEXT, anchor_url TEXT, current_url TEXT,
			icon_name TEXT, color_tint_hex TEXT, is_collapsed INTEGER NOT NULL DEFAULT 0, is_unread INTEGER NOT NULL DEFAULT 0,
			badge_text TEXT, sort_order INTEGER NOT NULL, created_at REAL NOT NULL, last_active_at REAL,
			saved_scroll_x REAL, saved_scroll_y REAL, is_sleeping INTEGER NOT NULL DEFAULT 0
		);
		CREATE TABLE archives (
			id TEXT PRIMARY KEY, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
			space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL, url TEXT NOT NULL, title TEXT NOT NULL,
			reason TEXT NOT NULL, original_parent_folder_id TEXT, original_sort_order INTEGER, archived_at REAL NOT NULL,
			original_section TEXT NOT NULL DEFAULT 'today', original_folder_title TEXT
		);
		CREATE TABLE imported_boosts (
			id TEXT PRIMARY KEY, profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE,
			host_pattern TEXT NOT NULL, name TEXT NOT NULL, css TEXT, js TEXT, is_enabled INTEGER NOT NULL DEFAULT 1, created_at REAL NOT NULL
		);
		CREATE TABLE downloads (
			id TEXT PRIMARY KEY, sdk_download_id INTEGER, profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
			file_name TEXT NOT NULL, target_path TEXT NOT NULL, mime_type TEXT NOT NULL, received_bytes INTEGER NOT NULL,
			total_bytes INTEGER NOT NULL, state TEXT NOT NULL, is_paused INTEGER NOT NULL DEFAULT 0, started_at REAL NOT NULL, updated_at REAL NOT NULL
		);
		INSERT INTO profiles (id, engine_key, name, sort_order, created_at) VALUES ('\(profileID.uuidString)', 'default', 'Default', 0, \(epoch));
		INSERT INTO profiles (id, engine_key, name, sort_order, created_at) VALUES ('\(otherProfileID.uuidString)', 'work', 'Work', 1, \(epoch));
		INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES ('\(spaceID.uuidString)', '\(profileID.uuidString)', 'Personal', 'sparkles', '{"colors":[],"intensityFactor":0.7,"isVibrant":true,"noiseFactor":0.04,"style":"default"}', 0, '\(itemID.uuidString)', \(epoch));
		INSERT INTO sidebar_items (id, profile_id, space_id, section, kind, title, current_url, sort_order, created_at)
			VALUES ('\(itemID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Docs', 'https://docs.example/guide', 0, \(epoch));
		INSERT INTO imported_boosts (id, profile_id, host_pattern, name, css, js, is_enabled, created_at)
			VALUES ('\(boostID.uuidString)', '\(profileID.uuidString)', '*.example', 'Reader Clean', 'body { margin: 0; }', NULL, 1, \(epoch));
		INSERT INTO downloads (id, sdk_download_id, profile_id, file_name, target_path, mime_type, received_bytes, total_bytes, state, is_paused, started_at, updated_at)
			VALUES ('\(downloadID.uuidString)', 11, '\(profileID.uuidString)', 'archive.zip', '/tmp/archive.zip', 'application/zip', 100, 100, 'completed', 0, \(epoch), \(epoch));
		INSERT INTO schema_migrations (version, applied_at) VALUES (1, \(epoch));
		INSERT INTO schema_migrations (version, applied_at) VALUES (2, \(epoch));
		INSERT INTO schema_migrations (version, applied_at) VALUES (3, \(epoch));
		"""
		var errPtr: UnsafeMutablePointer<CChar>?
		let rc = sqlite3_exec(rawDB, v3DDL, nil, nil, &errPtr)
		precondition(rc == SQLITE_OK, "v3 seed failed: \(errPtr.map { String(cString: $0) } ?? "")")
		sqlite3_close_v2(rawDB)

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			let migrated = try store.loadSnapshot()
			precondition(migrated.profiles.count == 2 && migrated.items.count == 1 && migrated.boosts.count == 1 && migrated.downloads.count == 1,
			             "v3 -> v4 migration must preserve all v3 records")

			// History CRUD
			let t1 = Date(timeIntervalSince1970: 1_760_000_100)
			let t2 = Date(timeIntervalSince1970: 1_760_000_200)
			let t3 = Date(timeIntervalSince1970: 1_760_000_300)
			try store.recordHistoryVisit(profileID: profileID, url: "https://Example.COM:443/docs", title: "", visitedAt: t1)
			try store.recordHistoryVisit(profileID: profileID, url: "https://Example.COM:443/docs", title: "Example Docs", visitedAt: t2)
			try store.recordHistoryVisit(profileID: profileID, url: "https://Example.COM:443/docs", title: "", visitedAt: t3)
			try store.recordHistoryVisit(profileID: profileID, url: "https://example.com:8443/admin", title: "Admin Port", visitedAt: t2)
			try store.recordHistoryVisit(profileID: profileID, url: "https://example.com.evil.org/phish", title: "Evil", visitedAt: t2)
			try store.recordHistoryVisit(profileID: otherProfileID, url: "https://example.com/docs", title: "Other Profile", visitedAt: t3)

			let allProfileHistory = try store.searchHistory(profileID: profileID, query: "")
			precondition(allProfileHistory.count == 3)
			precondition(allProfileHistory[0].url == "https://Example.COM:443/docs")
			precondition(allProfileHistory[0].visitCount == 3, "repeat visits must increment visit_count")
			precondition(allProfileHistory[0].title == "Example Docs", "empty title on later visit must preserve existing title")

			try store.updateHistoryTitle(profileID: profileID, url: "https://example.com:8443/admin", title: "Admin Console")
			let adminSearch = try store.searchHistory(profileID: profileID, query: "console")
			precondition(adminSearch.count == 1 && adminSearch[0].title == "Admin Console")

			// deleteOriginHistory must match normalized scheme + host + port without touching different port, sibling domain, or other profile.
			try store.deleteOriginHistory(profileID: profileID, origin: "https://example.com")
			let remainingAfterOriginDelete = try store.searchHistory(profileID: profileID, query: "")
			precondition(remainingAfterOriginDelete.count == 2)
			precondition(remainingAfterOriginDelete.contains { $0.url == "https://example.com:8443/admin" })
			precondition(remainingAfterOriginDelete.contains { $0.url == "https://example.com.evil.org/phish" })
			let otherProfileHistoryCount = try store.searchHistory(profileID: otherProfileID, query: "").count
			precondition(otherProfileHistoryCount == 1)

			try store.deleteHistoryEntry(id: remainingAfterOriginDelete[0].id)
			let afterSingleDeleteCount = try store.searchHistory(profileID: profileID, query: "").count
			precondition(afterSingleDeleteCount == 1)
			try store.clearHistory(profileID: profileID)
			let afterClearIsEmpty = try store.searchHistory(profileID: profileID, query: "").isEmpty
			let otherAfterClearCount = try store.searchHistory(profileID: otherProfileID, query: "").count
			precondition(afterClearIsEmpty)
			precondition(otherAfterClearCount == 1)

			// Site permissions CRUD
			try store.upsertSitePermission(
				profileID: profileID,
				origin: "https://App.Example:443/path",
				permissionType: Int32(RI_PERMISSION_GEOLOCATION.rawValue),
				decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue),
				updatedAt: t1
			)
			try store.upsertSitePermission(
				profileID: profileID,
				origin: "https://app.example",
				permissionType: Int32(RI_PERMISSION_NOTIFICATIONS.rawValue),
				decision: Int32(RI_PERMISSION_DENY.rawValue),
				updatedAt: t2
			)
			try store.upsertSitePermission(
				profileID: profileID,
				origin: "https://other.example",
				permissionType: Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue),
				decision: Int32(RI_PERMISSION_DENY.rawValue),
				updatedAt: t2
			)
			let appPerms = try store.listSitePermissions(profileID: profileID, origin: "https://app.example")
			precondition(appPerms.count == 2 && appPerms.allSatisfy { $0.origin == "https://app.example" })
			precondition(appPerms[0].id == "\(profileID.uuidString):https://app.example:\(appPerms[0].permissionType)")

			try store.deleteSitePermission(
				profileID: profileID,
				origin: "https://app.example",
				permissionType: Int32(RI_PERMISSION_GEOLOCATION.rawValue)
			)
			let remainingAppPerms = try store.listSitePermissions(profileID: profileID, origin: "https://app.example")
			precondition(remainingAppPerms.count == 1)

			try store.deleteOriginPermissions(profileID: profileID, origin: "https://app.example")
			let clearedAppPerms = try store.listSitePermissions(profileID: profileID, origin: "https://app.example")
			let remainingProfilePerms = try store.listSitePermissions(profileID: profileID)
			precondition(clearedAppPerms.isEmpty)
			precondition(remainingProfilePerms.count == 1)

			// Boost toggle persistence
			try store.setBoostEnabled(boostID: boostID, isEnabled: false)
			store.close()

			let reopened = try WorkspaceStore(databaseURL: dbURL)
			let reloaded = try reopened.loadSnapshot()
			precondition(reloaded.boosts.first(where: { $0.id == boostID })?.isEnabled == false,
			             "imported_boosts.is_enabled must persist across store reopen")
			reopened.close()

			var verifyDB: OpaquePointer?
			precondition(sqlite3_open_v2(dbURL.path, &verifyDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK && verifyDB != nil)
			defer { sqlite3_close_v2(verifyDB) }
			var stmt: OpaquePointer?
			precondition(sqlite3_prepare_v2(verifyDB, "SELECT MAX(version) FROM schema_migrations;", -1, &stmt, nil) == SQLITE_OK && stmt != nil)
			defer { sqlite3_finalize(stmt) }
			precondition(sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int64(stmt, 0) == Int64(WorkspaceStore.currentSchemaVersion),
			             "schema_migrations must be upgraded to version \(WorkspaceStore.currentSchemaVersion)")
		} catch {
			preconditionFailure("testV3ToV4MigrationAndStoreCRUD failed: \(error)")
		}
	}

	// MARK: - 3. Coordinator History Recording, Title Updates & Commands

	static func testCoordinatorHistoryRecordingTitleUpdateAndCommands() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		var virtualNow = Date(timeIntervalSince1970: 1_760_001_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: virtualNow)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0, createdAt: virtualNow)
		let tab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "New Tab",
			currentURL: "about:blank",
			sortOrder: 0,
			createdAt: virtualNow,
			lastActiveAt: virtualNow
		)
		space.activeItemID = tab.id

		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [tab], boosts: [], setActiveSpaceID: space.id)

		SiteControlsMockSDK.reset()
		var api = SiteControlsMockSDK.makeAPI()
		var copiedStrings: [String] = []

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				now: { virtualNow },
				copyTextToPasteboard: { copiedStrings.append($0) }
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			SiteControlsMockSDK.emitProfileReady(profile: profileHandle)
			let tabHandle = coordinator.liveHandle(for: tab.id)!

			// Internal schemes must not be recorded in history.
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: "about:blank")
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: "chrome://settings")
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: "devtools://devtools/bundled/inspector.html")
			precondition(try! store.searchHistory(profileID: profile.id, query: "").isEmpty,
			             "about:blank, chrome:, and devtools: must not be recorded in history")

			// Real HTTP(S) navigation records history and increments visitCount.
			let dirtyURL = "https://news.example:8443/story?utm_source=digest&id=42&fbclid=xyz#comments"
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: dirtyURL)
			SiteControlsMockSDK.emitTitleChanged(profile: profileHandle, tab: tabHandle, url: dirtyURL, title: "Breaking Story")

			virtualNow = virtualNow.addingTimeInterval(30)
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: dirtyURL)

			// file:// navigation is recorded.
			virtualNow = virtualNow.addingTimeInterval(15)
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: "file:///tmp/notes.html")

			let storedHistory = try! store.searchHistory(profileID: profile.id, query: "")
			precondition(storedHistory.count == 2)
			let storyEntry = storedHistory.first { $0.url == dirtyURL }!
			precondition(storyEntry.title == "Breaking Story")
			precondition(storyEntry.visitCount == 2)
			precondition(coordinator.sidebarView.model.snapshot.historyEntries.count == 2)

			// Navigate back to dirtyURL so Copy Clean URL operates on it.
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: tabHandle, url: dirtyURL)

			let initialCopiedToken = coordinator.sidebarView.model.snapshot.copiedCleanURLToken
			coordinator.perform(.copyCleanURL)
			precondition(copiedStrings == ["https://news.example:8443/story?id=42#comments"],
			             "Cmd+Shift+C must copy cleaned URL without tracking params")
			precondition(coordinator.sidebarView.model.snapshot.copiedCleanURLToken == initialCopiedToken + 1)
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView
			precondition(layout.isToastVisible && layout.activeToastMessage == "Copied Current URL",
			             "copyCleanURL must show floating Copied Current URL toast")
			layout.dismissToast()
			precondition(!layout.isToastVisible)

			// .showHistory increments presentation token and selects Library History tab.
			let initialHistoryToken = coordinator.sidebarView.model.snapshot.historyPresentationToken
			coordinator.perform(.showHistory)
			precondition(coordinator.sidebarView.model.snapshot.historyPresentationToken == initialHistoryToken + 1)
			precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .history,
			             "Cmd+Y must open Library to History tab")

			// Opening a history URL creates and attaches a new tab.
			let countBeforeOpen = SiteControlsMockSDK.createdTabURLs.count
			coordinator.openHistoryURL(dirtyURL)
			precondition(SiteControlsMockSDK.createdTabURLs.count == countBeforeOpen + 1)
			precondition(SiteControlsMockSDK.createdTabURLs.last == dirtyURL)

			// Deleting single entry & clearing history updates Chromium HistoryService, store, and snapshot.
			coordinator.deleteHistoryEntry(storyEntry.id)
			precondition(
				SiteControlsMockSDK.deletedHistoryURLs.contains { $0.0 == profileHandle && $0.1 == dirtyURL },
				"deleteHistoryEntry must forward deleted URL to Chromium HistoryService"
			)
			precondition(try! store.searchHistory(profileID: profile.id, query: "").count == 1)
			coordinator.clearHistory()
			precondition(
				SiteControlsMockSDK.clearedHistoryProfiles.contains(profileHandle),
				"clearHistory must invoke Chromium HistoryService / BrowsingDataRemover clear"
			)
			precondition(try! store.searchHistory(profileID: profile.id, query: "").isEmpty)
			precondition(coordinator.sidebarView.model.snapshot.historyEntries.isEmpty)
		}
	}

	static func testHistoryNavigationGuardsAndURLScopedTitles() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		var virtualNow = Date(timeIntervalSince1970: 1_760_001_500)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: virtualNow)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0, createdAt: virtualNow)
		let todayTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "New Tab",
			currentURL: "about:blank",
			sortOrder: 0,
			createdAt: virtualNow,
			lastActiveAt: virtualNow
		)
		let pinnedTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Anchor Docs",
			anchorURL: "https://anchor.example/docs",
			currentURL: nil,
			sortOrder: 1,
			createdAt: virtualNow,
			lastActiveAt: virtualNow
		)
		space.activeItemID = todayTab.id

		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [todayTab, pinnedTab], boosts: [], setActiveSpaceID: space.id)
		try! store.recordHistoryVisit(
			profileID: profile.id,
			url: "https://anchor.example/docs",
			title: "Anchor Docs",
			visitedAt: virtualNow
		)

		SiteControlsMockSDK.reset()
		var api = SiteControlsMockSDK.makeAPI()

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false, now: { virtualNow })
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			SiteControlsMockSDK.emitProfileReady(profile: profileHandle)
			let todayHandle = coordinator.liveHandle(for: todayTab.id)!

			// 1. Failed navigation (event.code != 0) must not be recorded in history_entries.
			let failedURL = "https://unreachable.example/missing"
			SiteControlsMockSDK.emitNavigationStarted(profile: profileHandle, tab: todayHandle, url: failedURL)
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: todayHandle, url: failedURL, code: -105)
			let afterFailure = try! store.searchHistory(profileID: profile.id, query: "")
			precondition(
				!afterFailure.contains { $0.url == failedURL },
				"failed navigation with non-zero event.code must not be recorded in history"
			)

			// 2. Real Chromium sequence: TitleWasSet fires before DidStopLoading (which sends empty event.text).
			let urlA = "https://site-a.example/one"
			let urlB = "https://site-b.example/two"
			SiteControlsMockSDK.emitNavigationStarted(profile: profileHandle, tab: todayHandle, url: urlA)
			SiteControlsMockSDK.emitTitleChanged(profile: profileHandle, tab: todayHandle, url: urlA, title: "Page A")
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: todayHandle, url: urlA, code: 0)

			virtualNow = virtualNow.addingTimeInterval(10)
			SiteControlsMockSDK.emitNavigationStarted(profile: profileHandle, tab: todayHandle, url: urlB)
			SiteControlsMockSDK.emitTitleChanged(profile: profileHandle, tab: todayHandle, url: urlB, title: "Page B")
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: todayHandle, url: urlB, code: 0)

			let afterB = try! store.searchHistory(profileID: profile.id, query: "")
			let entryB = afterB.first { $0.url == urlB }!
			precondition(
				entryB.title == "Page B",
				"RI_NAVIGATION_FINISHED with empty event.text must resolve title observed for urlB; got '\(entryB.title)'"
			)

			// 3. Navigating to urlC without RI_TITLE_CHANGED must not inherit Page B's title.
			let urlC = "https://site-c.example/three"
			virtualNow = virtualNow.addingTimeInterval(10)
			SiteControlsMockSDK.emitNavigationStarted(profile: profileHandle, tab: todayHandle, url: urlC)
			SiteControlsMockSDK.emitNavigationFinished(profile: profileHandle, tab: todayHandle, url: urlC, code: 0)

			let afterC = try! store.searchHistory(profileID: profile.id, query: "")
			let entryC = afterC.first { $0.url == urlC }!
			precondition(
				entryC.title == "site-c.example",
				"navigation to urlC without RI_TITLE_CHANGED must use host fallback instead of stale Page B title; got '\(entryC.title)'"
			)

			// Late RI_TITLE_CHANGED for urlC updates urlC's history title.
			SiteControlsMockSDK.emitTitleChanged(profile: profileHandle, tab: todayHandle, url: urlC, title: "Page C")
			let entryCAfterTitle = try! store.searchHistory(profileID: profile.id, query: "").first { $0.url == urlC }!
			precondition(entryCAfterTitle.title == "Page C")

			// 4. Transient RI_TITLE_CHANGED with about:blank on a pinned tab must not overwrite anchorURL history or item title.
			coordinator.activateItem(pinnedTab.id)
			let pinnedHandle = coordinator.liveHandle(for: pinnedTab.id)!
			SiteControlsMockSDK.emitTitleChanged(profile: profileHandle, tab: pinnedHandle, url: "about:blank", title: "about:blank")

			let pinnedItemAfterBlank = coordinator.snapshot.items.first { $0.id == pinnedTab.id }!
			precondition(
				pinnedItemAfterBlank.title == "Anchor Docs",
				"transient about:blank title must not overwrite pinned tab title"
			)
			let anchorEntry = try! store.searchHistory(profileID: profile.id, query: "").first {
				$0.url == "https://anchor.example/docs"
			}!
			precondition(
				anchorEntry.title == "Anchor Docs",
				"transient about:blank RI_TITLE_CHANGED must not overwrite pinned tab anchorURL history entry; got '\(anchorEntry.title)'"
			)
		}
	}

	// MARK: - 4. Permissions, Clear Site Data & Boost Toggles

	static func testPermissionsClearSiteDataAndBoosts() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let nowDate = Date(timeIntervalSince1970: 1_760_002_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: nowDate)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0, createdAt: nowDate)
		let appTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "App",
			currentURL: "https://app.example/dashboard",
			sortOrder: 0,
			createdAt: nowDate,
			lastActiveAt: nowDate
		)
		let otherTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Other",
			currentURL: "https://other.example/home",
			sortOrder: 1,
			createdAt: nowDate,
			lastActiveAt: nowDate
		)
		space.activeItemID = appTab.id

		let matchingBoost = ImportedBoostRecord(
			profileID: profile.id,
			hostPattern: "*.example",
			name: "Dark Accent",
			css: "body { color: white; }",
			isEnabled: true,
			createdAt: nowDate
		)
		let unrelatedBoost = ImportedBoostRecord(
			profileID: profile.id,
			hostPattern: "unrelated.org",
			name: "Unrelated",
			css: "body {}",
			isEnabled: true,
			createdAt: nowDate
		)

		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.applyImport(
			profiles: [profile],
			spaces: [space],
			items: [appTab, otherTab],
			boosts: [matchingBoost, unrelatedBoost],
			setActiveSpaceID: space.id
		)
		try! store.recordHistoryVisit(profileID: profile.id, url: "https://app.example/dashboard", title: "App", visitedAt: nowDate)
		try! store.recordHistoryVisit(profileID: profile.id, url: "https://other.example/home", title: "Other", visitedAt: nowDate)

		SiteControlsMockSDK.reset()
		var api = SiteControlsMockSDK.makeAPI()

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false, now: { nowDate })
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			SiteControlsMockSDK.emitProfileReady(profile: profileHandle)
			let appHandle = coordinator.liveHandle(for: appTab.id)!

			// Instantiate otherTab as live too.
			coordinator.activateItem(otherTab.id)
			let otherHandle = coordinator.liveHandle(for: otherTab.id)!
			coordinator.activateItem(appTab.id)

			// Verify active site snapshot state.
			let initialSnapshot = coordinator.sidebarView.model.snapshot
			precondition(initialSnapshot.activeSiteOrigin == "https://app.example")
			precondition(initialSnapshot.activeSiteBoosts.map(\.id) == [matchingBoost.id])

			// Persist ALLOW_PERSISTENT and DENY on respondToPermission, skip ALLOW_ONCE.
			SiteControlsMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: appHandle,
				requestID: 9001,
				type: RI_PERMISSION_GEOLOCATION,
				origin: "https://App.Example:443/dashboard"
			)
			coordinator.respondToPermission(requestID: 9001, decision: RI_PERMISSION_ALLOW_PERSISTENT)

			SiteControlsMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: appHandle,
				requestID: 9002,
				type: RI_PERMISSION_NOTIFICATIONS,
				origin: "https://app.example"
			)
			coordinator.respondToPermission(requestID: 9002, decision: RI_PERMISSION_ALLOW_ONCE)

			SiteControlsMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: appHandle,
				requestID: 9003,
				type: RI_PERMISSION_AUDIO_CAPTURE,
				origin: "https://app.example"
			)
			coordinator.respondToPermission(requestID: 9003, decision: RI_PERMISSION_DENY)

			// Chromium HostContentSettingsMap is the source of truth for site permissions (no SQLite split-brain).
			let storedPerms = try! store.listSitePermissions(profileID: profile.id, origin: "https://app.example")
			precondition(storedPerms.isEmpty, "runtime site permissions must live in Chromium HostContentSettingsMap, not SQLite")
			precondition(coordinator.sidebarView.model.snapshot.activeSitePermissions.count == 2)

			// Repeated refresh() ticks for the same (profile, origin) must use the cached permissions without polling Chromium.
			let queryCountBeforeRefresh = SiteControlsMockSDK.permissionQueryCount
			coordinator.refresh()
			coordinator.refresh()
			precondition(
				SiteControlsMockSDK.permissionQueryCount == queryCountBeforeRefresh,
				"refresh() must not re-poll profile_get_site_permission when profile and origin are unchanged"
			)

			// Opening Site Controls refreshes permissions from Chromium HostContentSettingsMap.
			coordinator.sidebarRefreshSiteControls()
			precondition(
				SiteControlsMockSDK.permissionQueryCount == queryCountBeforeRefresh + 4,
				"opening Site Controls must re-query the 4 managed permissions from Chromium"
			)

			// Site Controls edits write directly to Chromium HostContentSettingsMap.
			coordinator.setSitePermission(
				origin: "https://app.example",
				permissionType: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue),
				decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
			)
			precondition(coordinator.sidebarView.model.snapshot.activeSitePermissions.count == 3)
			coordinator.resetSitePermission(
				origin: "https://app.example",
				permissionType: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue)
			)
			precondition(coordinator.sidebarView.model.snapshot.activeSitePermissions.count == 2)

			// Clearing a file:// URL must be a no-op and never wipe local file history.
			_ = try! store.recordHistoryVisit(profileID: profile.id, url: "file:///tmp/notes.html", title: "Notes")
			SiteControlsMockSDK.clearedSiteDataCalls.removeAll()
			coordinator.clearSiteData(origin: "file:///tmp/notes.html")
			precondition(
				SiteControlsMockSDK.clearedSiteDataCalls.isEmpty,
				"clearSiteData must ignore file:// origins"
			)
			let historyWithFile = try! store.searchHistory(profileID: profile.id, query: "notes")
			precondition(
				historyWithFile.map(\.url) == ["file:///tmp/notes.html"],
				"clearSiteData on file:// must never delete file:// history entries"
			)
			try! store.deleteHistoryEntry(id: historyWithFile[0].id)

			// Zoom appTab to 1.5 before clearing site data.
			coordinator.setZoomActiveTab(1.5)
			precondition(coordinator.runtimeState(for: appTab.id)?.zoomFactor == 1.5)
			SiteControlsMockSDK.zoomCalls.removeAll()
			SiteControlsMockSDK.evaluatedScripts.removeAll()
			SiteControlsMockSDK.clearedSiteDataCalls.removeAll()

			// Clear site data for https://app.example via Chromium BrowsingDataRemover (no JS storage hack).
			coordinator.clearSiteData(origin: "https://app.example")

			precondition(
				SiteControlsMockSDK.clearedSiteDataCalls.contains { $0.0 == profileHandle && $0.1 == "https://app.example" },
				"clearSiteData must invoke Chromium profile_clear_site_data (BrowsingDataRemover)"
			)
			let remainingHistory = try! store.searchHistory(profileID: profile.id, query: "")
			precondition(remainingHistory.map(\.url) == ["https://other.example/home"],
			             "clearSiteData must clear origin history while preserving other origins")
			precondition(coordinator.sidebarView.model.snapshot.activeSitePermissions.isEmpty,
			             "clearSiteData must clear Chromium HostContentSettingsMap origin permissions")
			precondition(coordinator.runtimeState(for: appTab.id)?.zoomFactor == 1.0,
			             "clearSiteData must reset zoomFactor to 1.0 on matching live tabs")
			precondition(SiteControlsMockSDK.zoomCalls.contains { $0.0 == appHandle && abs($0.1 - 1.0) < 0.001 })
			precondition(!SiteControlsMockSDK.zoomCalls.contains { $0.0 == otherHandle })
			precondition(
				SiteControlsMockSDK.evaluatedScripts.isEmpty,
				"clearSiteData must use Chromium BrowsingDataRemover instead of JS localStorage.clear()"
			)

			// Toggle boost via SidebarViewModel and verify SQLite persistence across reopen.
			coordinator.sidebarView.model.toggleBoost(matchingBoost.id)
			precondition(coordinator.sidebarView.model.snapshot.activeSiteBoosts.first?.isEnabled == false)
		}

		let reopened = try! WorkspaceStore(databaseURL: dbURL)
		let reloaded = try! reopened.loadSnapshot()
		precondition(reloaded.boosts.first(where: { $0.id == matchingBoost.id })?.isEnabled == false,
		             "toggled boost state must persist across store reopen")
		reopened.close()
	}

	// MARK: - 5. SidebarViewModel Helpers & Forwarding

	static func testSidebarViewModelHelpersAndForwarding() {
		let profileID = UUID()
		let b1 = ImportedBoostRecord(profileID: profileID, hostPattern: "*.github.com", name: "GitHub Clean")
		let b2 = ImportedBoostRecord(profileID: profileID, hostPattern: "docs.swift.org", name: "Swift Docs")
		let b3 = ImportedBoostRecord(profileID: profileID, hostPattern: "github.com", name: "GitHub Exact")

		let gistMatches = SidebarViewModel.matchingBoosts(forHost: "gist.github.com", in: [b1, b2, b3])
		precondition(gistMatches.map(\.id) == [b1.id], "*.github.com must match subdomain gist.github.com")

		let apexMatches = SidebarViewModel.matchingBoosts(forHost: "github.com", in: [b1, b2, b3])
		precondition(apexMatches.map(\.id) == [b1.id, b3.id], "*.github.com and exact github.com must both match github.com")

		precondition(SidebarViewModel.matchingBoosts(forHost: "notgithub.com", in: [b1, b2, b3]).isEmpty)
		precondition(SidebarViewModel.matchingBoosts(forHost: nil, in: [b1, b2, b3]).isEmpty)

		let h1 = HistoryEntryRecord(profileID: profileID, url: "https://swift.org/blog", title: "Swift Blog")
		let h2 = HistoryEntryRecord(profileID: profileID, url: "https://example.org", title: "Example")
		precondition(SidebarViewModel.filteredHistory([h1, h2], matching: "").count == 2)
		precondition(SidebarViewModel.filteredHistory([h1, h2], matching: "blog").map(\.id) == [h1.id])
		precondition(SidebarViewModel.filteredHistory([h1, h2], matching: "EXAMPLE").map(\.id) == [h2.id])

		let model = SidebarViewModel()
		let delegate = MockSidebarActionDelegate()
		model.delegate = delegate

		model.copyCleanURL()
		model.setSitePermission(origin: "https://example.com", permissionType: 1, decision: 2)
		model.resetSitePermission(origin: "https://example.com", permissionType: 1)
		model.clearSiteData(origin: "https://example.com")
		model.toggleBoost(b1.id)
		model.openHistoryURL(h1.url)
		model.deleteHistoryEntry(h1.id)
		model.clearHistory()
		model.zoomIn()
		model.zoomOut()
		model.resetZoom()
		model.find()
		model.print()
		model.toggleDevTools()
		let spaceID = UUID()
		model.togglePinnedSectionCollapsed(spaceID)
		model.previewTheme(.ocean)
		model.previewTheme(nil)

		precondition(delegate.copyCleanURLCount == 1)
		precondition(delegate.setPermissions.count == 1 && delegate.setPermissions[0] == ("https://example.com", 1, 2))
		precondition(delegate.resetPermissions.count == 1 && delegate.resetPermissions[0] == ("https://example.com", 1))
		precondition(delegate.clearedSiteDataOrigins == ["https://example.com"])
		precondition(delegate.toggledBoostIDs == [b1.id])
		precondition(delegate.openedHistoryURLs == [h1.url])
		precondition(delegate.deletedHistoryIDs == [h1.id])
		precondition(delegate.clearedHistoryCount == 1)
		precondition(delegate.zoomInCount == 1 && delegate.zoomOutCount == 1 && delegate.resetZoomCount == 1)
		precondition(delegate.findCount == 1 && delegate.printCount == 1 && delegate.toggleDevToolsCount == 1)
		precondition(delegate.toggledPinnedCollapseSpaceIDs == [spaceID])
		precondition(delegate.previewedThemes == [.ocean, nil])
	}
}
