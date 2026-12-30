import AppKit
import Foundation
import SQLite3
import SwiftUI

enum LibraryAndSettingsInvariantTests {
	private static var capturedEvalScripts: [String] = []
	private static var capturedNavDecisions: [ri_navigation_policy_decision] = []
	private static var capturedClearedHistoryProfiles: [ri_handle] = []

	private final class MockSettingsActionDelegate: SettingsActionDelegate {
		var profiles: [ProfileRecord]
		var spaces: [SpaceRecord]
		var openedInternalURLs: [(url: String, profileID: UUID?)] = []

		init(profiles: [ProfileRecord], spaces: [SpaceRecord]) {
			self.profiles = profiles
			self.spaces = spaces
		}

		func settingsCurrentProfiles() -> [ProfileRecord] { profiles }
		func settingsCurrentSpaces() -> [SpaceRecord] { spaces }
		func settingsOpenInternalURL(_ urlString: String, inProfileID profileID: UUID?) {
			openedInternalURLs.append((urlString, profileID))
		}
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suite = "org.riarc.tests.libsettings.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return (defaults, suite)
	}

	private static func runAsync(_ body: @escaping @MainActor () async -> Void) {
		var done = false
		Task { @MainActor in
			await body()
			done = true
		}
		let deadline = Date().addingTimeInterval(10.0)
		while !done && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
		precondition(done, "async test block timed out")
	}

	static func runAll() {
		testP0_1_SpacesBoardHonorsViewColorSchemeInLightMode()
		testP0_2_ImportCategoryExclusionAcrossAllNonArcImporters()
		testP1_1_PerProfileSearchArchiveDownloadAndResetButton()
		testP1_1_LittleArcAutoArchiveOptionClickRestoreWindowAndAutoPiP()
		testP1_2_ResetAllPreferencesClearsDownloadLocationAndPrompt()
		testP1_4_and_P1_5_FullHistoryDarkModeOnLightSpaceAndSafeArea()
		testP1_7_SettingsWindowHeightPreventsClipping()
		testP1_9_ExtensionPopupDismissesOnAppDeactivate()
		testP1_10_ProfilesSearchSettingsOpensProfileScopedURL()
		testP1_11_HistoryProfileSwitchingAndClearTargetsSelectedProfile()
		testP1_12_AppUpdaterReportsUnconfiguredFeedHonestly()
		testP1_13_LibraryMediaHidePersistsAcrossReloads()
		print("LibraryAndSettingsInvariantTests: all assertions passed")
	}

	// MARK: - P0-1: Spaces Board Light Mode Color Scheme

	static func testP0_1_SpacesBoardHonorsViewColorSchemeInLightMode() {
		let prevAppearance = NSApp.appearance
		NSApp.appearance = NSAppearance(named: .darkAqua)
		defer { NSApp.appearance = prevAppearance }

		let lightColors = SidebarAppearance.adaptiveColors(for: .default, systemColorScheme: .light)
		precondition(!lightColors.isDark, ".default theme in Light colorScheme must resolve light BrowserColors")

		let profile = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", theme: .default, sortOrder: 0)
		let spaceItem = SidebarSpaceItem(
			id: space.id,
			profileID: profile.id,
			profileName: profile.name,
			name: space.name,
			iconName: space.iconName,
			theme: space.theme,
			isActive: true
		)
		let todayNode = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Example",
			urlString: "https://example.com",
			isLive: true,
			depth: 0,
			section: .today
		)
		let model = SidebarViewModel()
		var snapshot = SidebarSnapshot()
		snapshot.profiles = [profile]
		snapshot.activeProfile = profile
		snapshot.activeSpace = space
		snapshot.activeSpaceID = space.id
		snapshot.activeTheme = space.theme
		snapshot.spaces = [spaceItem]
		snapshot.todayNodes = [todayNode]
		model.update(snapshot)

		var presented = true
		let rootView = SidebarSpacesCardSwitcherView(
			model: model,
			isPresented: Binding(get: { presented }, set: { presented = $0 })
		)
		.environment(\.colorScheme, .light)
		.frame(width: 600, height: 420)
		.background(Color(white: 0.96))

		let window = NSWindow(
			contentRect: NSRect(x: -20000, y: -20000, width: 600, height: 420),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.appearance = NSAppearance(named: .aqua)
		let hosting = NSHostingView(rootView: rootView)
		hosting.frame = NSRect(origin: .zero, size: NSSize(width: 600, height: 420))
		window.contentView = hosting
		hosting.layoutSubtreeIfNeeded()

		guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
			preconditionFailure("failed to create bitmap representation for Spaces Board")
		}
		hosting.cacheDisplay(in: hosting.bounds, to: rep)

		// Sample center of the single centered card — must be bright Light surface, not pitch-black #242429.
		let sampleX = Int(rep.pixelsWide / 2)
		let sampleY = Int(rep.pixelsHigh / 2)
		guard let color = rep.colorAt(x: sampleX, y: sampleY)?.usingColorSpace(.sRGB) else {
			preconditionFailure("failed to sample Spaces Board card pixel")
		}
		let luminance = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
		precondition(
			luminance > 0.75,
			"Spaces Board .default card in Light Mode rendered dark (luminance=\(luminance), rgba=\(color))"
		)
	}

	// MARK: - P0-2: Import Category Exclusion

	static func testP0_2_ImportCategoryExclusionAcrossAllNonArcImporters() {
		let tempRoot = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-p0-2-import-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempRoot) }

		// 1. Chrome / Chromium family
		let chromeDir = tempRoot.appendingPathComponent("Chrome/Default", isDirectory: true)
		try! FileManager.default.createDirectory(at: chromeDir, withIntermediateDirectories: true)
		let chromeBookmarks: [String: Any] = [
			"roots": [
				"bookmark_bar": [
					"type": "folder",
					"name": "Bookmarks Bar",
					"children": [
						["id": "1", "type": "url", "name": "Top Site", "url": "https://top.example.com"],
						[
							"id": "2",
							"type": "folder",
							"name": "Work Folder",
							"children": [
								["id": "3", "type": "url", "name": "Nested Site", "url": "https://nested.example.com"]
							]
						]
					]
				]
			]
		]
		let chromeData = try! JSONSerialization.data(withJSONObject: chromeBookmarks)
		try! chromeData.write(to: chromeDir.appendingPathComponent("Bookmarks"))
		let chromeProfile = DiscoveredBrowserProfile(
			sourceBrowser: .chrome,
			sourceKey: "Default",
			directoryBasename: "Default",
			displayName: "Default",
			profileDirectoryURL: chromeDir,
			userDataRootURL: tempRoot.appendingPathComponent("Chrome"),
			availableCategories: [.pinnedTabs, .folders],
			isDefault: true
		)

		let chromeTabsOnly = try! ChromeImporter.buildBundle(
			browser: .chrome,
			profiles: [chromeProfile],
			selectedCategories: [.pinnedTabs],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(chromeTabsOnly.items.filter { $0.kind == .folder }.isEmpty, "Chrome [.pinnedTabs] must exclude folders")
		precondition(chromeTabsOnly.items.filter { $0.kind == .tab }.count == 2, "Chrome [.pinnedTabs] must keep flattened tabs")
		precondition(chromeTabsOnly.items.allSatisfy { $0.parentFolderID == nil }, "Chrome flattened tabs must reparent to nil")

		let chromeFoldersOnly = try! ChromeImporter.buildBundle(
			browser: .chrome,
			profiles: [chromeProfile],
			selectedCategories: [.folders],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(chromeFoldersOnly.items.filter { $0.kind == .tab }.isEmpty, "Chrome [.folders] must exclude pinned tabs")
		precondition(chromeFoldersOnly.items.filter { $0.kind == .folder }.count == 1, "Chrome [.folders] must keep folder")

		let chromeWithSpacesAndTabsNoFolders = try! ChromeImporter.buildBundle(
			browser: .chrome,
			profiles: [chromeProfile],
			selectedCategories: [.spacesAndTabs, .pinnedTabs],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(chromeWithSpacesAndTabsNoFolders.items.filter { $0.kind == .folder }.isEmpty,
		             "Chrome [.spacesAndTabs, .pinnedTabs] must exclude folders")
		precondition(chromeWithSpacesAndTabsNoFolders.items.filter { $0.kind == .tab }.count == 2,
		             "Chrome [.spacesAndTabs, .pinnedTabs] must keep flattened tabs")

		let chromeHistoryOnly = try! ChromeImporter.buildBundle(
			browser: .chrome,
			profiles: [chromeProfile],
			selectedCategories: [.history],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(chromeHistoryOnly.items.isEmpty && chromeHistoryOnly.spaces.isEmpty,
		             "Chrome [.history] must not import bookmarks or folders")

		// Verify live ImportEngine preview reflects exclusions too.
		let engine = ImportEngine()
		let chromeBrowser = DiscoveredBrowser(
			kind: .chrome,
			rootURL: tempRoot.appendingPathComponent("Chrome"),
			accessStatus: .accessible,
			profiles: [chromeProfile]
		)
		runAsync {
			let previewNoFolders = try! await engine.preview(
				request: ImportRequest(
					browser: chromeBrowser,
					selectedProfileIDs: [chromeProfile.id],
					selectedCategories: [.pinnedTabs]
				)
			)
			precondition(previewNoFolders.counts.folders == 0, "Chrome preview without .folders must report 0 folders")
			precondition(previewNoFolders.counts.pinnedTabs == 2, "Chrome preview without .folders must report 2 pinned tabs")

			let previewFoldersOnly = try! await engine.preview(
				request: ImportRequest(
					browser: chromeBrowser,
					selectedProfileIDs: [chromeProfile.id],
					selectedCategories: [.folders]
				)
			)
			precondition(previewFoldersOnly.counts.folders == 1, "Chrome preview [.folders] must report 1 folder")
			precondition(previewFoldersOnly.counts.pinnedTabs == 0, "Chrome preview [.folders] must report 0 pinned tabs")
		}

		// 2. Firefox (places.sqlite)
		let ffDir = tempRoot.appendingPathComponent("Firefox", isDirectory: true)
		try! FileManager.default.createDirectory(at: ffDir, withIntermediateDirectories: true)
		let placesURL = ffDir.appendingPathComponent("places.sqlite")
		var db: OpaquePointer?
		precondition(sqlite3_open(placesURL.path, &db) == SQLITE_OK)
		let ffSQL = """
		CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_date INTEGER);
		CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, dateAdded INTEGER, lastModified INTEGER);
		INSERT INTO moz_places VALUES (1, 'https://ff-top.example.com', 'FF Top', 1, 0);
		INSERT INTO moz_places VALUES (2, 'https://ff-nested.example.com', 'FF Nested', 1, 0);
		INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 0);
		INSERT INTO moz_bookmarks VALUES (2, 2, NULL, 1, 0, 'toolbar', 0, 0);
		INSERT INTO moz_bookmarks VALUES (3, 1, 1, 2, 0, 'FF Top', 0, 0);
		INSERT INTO moz_bookmarks VALUES (4, 2, NULL, 2, 1, 'FF Folder', 0, 0);
		INSERT INTO moz_bookmarks VALUES (5, 1, 2, 4, 0, 'FF Nested', 0, 0);
		"""
		precondition(sqlite3_exec(db, ffSQL, nil, nil, nil) == SQLITE_OK)
		sqlite3_close(db)

		let ffProfile = DiscoveredBrowserProfile(
			sourceBrowser: .firefox,
			sourceKey: "default-release",
			directoryBasename: "default-release",
			displayName: "default-release",
			profileDirectoryURL: ffDir,
			userDataRootURL: ffDir,
			availableCategories: [.pinnedTabs, .folders],
			isDefault: true
		)
		let ffTabsOnly = try! FirefoxImporter.buildBundle(
			from: [ffProfile],
			selectedCategories: [.pinnedTabs],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(ffTabsOnly.items.filter { $0.kind == .folder }.isEmpty, "Firefox [.pinnedTabs] must exclude folders")
		precondition(ffTabsOnly.items.filter { $0.kind == .tab }.count == 2, "Firefox [.pinnedTabs] must keep 2 tabs")
		precondition(ffTabsOnly.items.allSatisfy { $0.parentFolderID == nil }, "Firefox flattened tabs must reparent to nil")

		let ffFoldersOnly = try! FirefoxImporter.buildBundle(
			from: [ffProfile],
			selectedCategories: [.folders],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0
		)
		precondition(ffFoldersOnly.items.filter { $0.kind == .tab }.isEmpty, "Firefox [.folders] must exclude tabs")
		precondition(ffFoldersOnly.items.filter { $0.kind == .folder }.count == 1, "Firefox [.folders] must keep 1 folder")

		// 3. Safari (Bookmarks.plist with Favorites + Folder + Nested Bookmark)
		let safariDir = tempRoot.appendingPathComponent("Safari", isDirectory: true)
		try! FileManager.default.createDirectory(at: safariDir, withIntermediateDirectories: true)
		let safariPlist: [String: Any] = [
			"WebBookmarkType": "WebBookmarkTypeList",
			"Children": [
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "Favorites",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://fav.example.com",
							"URIDictionary": ["title": "Fav Site"]
						]
					]
				],
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "Docs Folder",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://docs.example.com",
							"URIDictionary": ["title": "Docs Leaf"]
						]
					]
				]
			]
		]
		let plistData = try! PropertyListSerialization.data(fromPropertyList: safariPlist, format: .xml, options: 0)
		try! plistData.write(to: safariDir.appendingPathComponent("Bookmarks.plist"))
		let safariProfile = DiscoveredBrowserProfile(
			sourceBrowser: .safari,
			sourceKey: "default",
			directoryBasename: "Default",
			displayName: "Personal",
			profileDirectoryURL: safariDir,
			userDataRootURL: safariDir,
			availableCategories: [.favorites, .pinnedTabs, .folders],
			isDefault: true
		)

		let safariNoFavorites = try! SafariImporter.buildDirectBundle(
			from: safariDir,
			profiles: [safariProfile],
			selectedCategories: [.pinnedTabs, .folders],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0,
			mapBookmarksBarToPinned: false
		)
		precondition(safariNoFavorites.items.filter { $0.section == .favorite }.isEmpty,
		             "Safari excluding .favorites must omit favorite items")
		precondition(safariNoFavorites.items.filter { $0.kind == .folder }.count == 1)
		precondition(safariNoFavorites.items.filter { $0.section == .pinned && $0.kind == .tab }.count == 1)

		let safariFavoritesOnly = try! SafariImporter.buildDirectBundle(
			from: safariDir,
			profiles: [safariProfile],
			selectedCategories: [.favorites],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0,
			mapBookmarksBarToPinned: false
		)
		precondition(safariFavoritesOnly.items.count == 1 && safariFavoritesOnly.items[0].section == .favorite,
		             "Safari [.favorites] must keep only favorites")

		let safariTabsOnly = try! SafariImporter.buildDirectBundle(
			from: safariDir,
			profiles: [safariProfile],
			selectedCategories: [.pinnedTabs],
			resolver: ProfileImportResolver(existingProfileKeys: [], existingProfiles: []),
			baseSortOrder: 0,
			mapBookmarksBarToPinned: true
		)
		precondition(safariTabsOnly.items.filter { $0.kind == .folder }.isEmpty, "Safari [.pinnedTabs] must exclude folders")
		precondition(safariTabsOnly.items.filter { $0.kind == .tab }.count == 2)
		precondition(safariTabsOnly.items.allSatisfy { $0.parentFolderID == nil })

		// 4. HTML Bookmarks
		let html = """
		<!DOCTYPE NETSCAPE-Bookmark-file-1>
		<DL><p>
		  <DT><A HREF="https://root.example.com">Root</A>
		  <DT><H3>Reading</H3>
		  <DL><p>
		    <DT><A HREF="https://article.example.com">Article</A>
		  </DL><p>
		</DL><p>
		"""
		let targetProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let htmlTabsOnly = HTMLBookmarksImporter.buildBundle(
			fromHTML: html,
			sourceBrowser: ImportBrowserKind.htmlBookmarks.rawValue,
			sourceProfile: "bookmarks.html",
			targetProfile: targetProfile,
			selectedCategories: [.pinnedTabs]
		)
		precondition(htmlTabsOnly.items.filter { $0.kind == .folder }.isEmpty, "HTML [.pinnedTabs] must exclude folders")
		precondition(htmlTabsOnly.items.filter { $0.kind == .tab }.count == 2)
		precondition(htmlTabsOnly.items.allSatisfy { $0.parentFolderID == nil })

		let htmlFoldersOnly = HTMLBookmarksImporter.buildBundle(
			fromHTML: html,
			sourceBrowser: ImportBrowserKind.htmlBookmarks.rawValue,
			sourceProfile: "bookmarks.html",
			targetProfile: targetProfile,
			selectedCategories: [.folders]
		)
		precondition(htmlFoldersOnly.items.filter { $0.kind == .tab }.isEmpty, "HTML [.folders] must exclude tabs")
		precondition(htmlFoldersOnly.items.filter { $0.kind == .folder }.count == 1)
	}

	// MARK: - P1-1: Per-Profile Search, Auto-Archive, Download Location & Reset Fix

	static func testP1_1_PerProfileSearchArchiveDownloadAndResetButton() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let pDefault = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let pWork = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)

		// Per-profile Search Engine (including custom URL)
		prefs.searchEnginePreset = .google
		prefs.setSearchEnginePreset(.duckDuckGo, forProfileID: pWork.id)
		precondition(prefs.searchEnginePreset(forProfileID: pDefault.id) == .google)
		precondition(prefs.searchEnginePreset(forProfileID: pWork.id) == .duckDuckGo)
		precondition(prefs.searchEngineSyncSpec(forProfileID: pDefault.id).keyword == "google.com")
		precondition(prefs.searchEngineSyncSpec(forProfileID: pWork.id).keyword == "duckduckgo.com")
		precondition(prefs.usesCustomSearchURLRouting(forProfileID: pWork.id))
		precondition(prefs.searchURL(for: "swift", profileID: pWork.id) == "https://duckduckgo.com/?q=swift")
		precondition(
			OmnibarRanking.fallbackNavigationURL(for: "swift", preferences: prefs, profileID: pWork.id)
				== "https://duckduckgo.com/?q=swift"
		)
		precondition(
			BrowserSessionCoordinator.resolveLittleArcInput("swift", preferences: prefs, profileID: pWork.id)
				== "https://duckduckgo.com/?q=swift"
		)

		prefs.setSearchEnginePreset(.custom, forProfileID: pWork.id)
		prefs.setCustomSearchEngineURL("https://search.work.example/?q=%s", forProfileID: pWork.id)
		precondition(prefs.isCustomSearchEngineURLValid(forProfileID: pWork.id))
		precondition(prefs.searchURL(for: "docs", profileID: pWork.id) == "https://search.work.example/?q=docs")

		// Per-profile Download Location + Reset button visibility bug
		prefs.downloadDirectoryPath = "/tmp/GlobalDownloads"
		precondition(!prefs.hasCustomDownloadDirectory(forProfileID: pWork.id),
		             "profile inheriting global download path must NOT report a custom override")
		precondition(prefs.downloadDirectoryPath(forProfileID: pWork.id) == "/tmp/GlobalDownloads")
		precondition(prefs.downloadPrefsSyncSpec(forProfileID: pWork.id).directory == "/tmp/GlobalDownloads")

		prefs.setDownloadDirectoryPath("/tmp/WorkDownloads", forProfileID: pWork.id)
		precondition(prefs.hasCustomDownloadDirectory(forProfileID: pWork.id))
		precondition(prefs.downloadPrefsSyncSpec(forProfileID: pWork.id).directory == "/tmp/WorkDownloads")
		precondition(prefs.downloadPrefsSyncSpec(forProfileID: pDefault.id).directory == "/tmp/GlobalDownloads")

		prefs.setDownloadDirectoryPath("", forProfileID: pWork.id)
		precondition(!prefs.hasCustomDownloadDirectory(forProfileID: pWork.id))
		precondition(prefs.downloadPrefsSyncSpec(forProfileID: pWork.id).directory == "/tmp/GlobalDownloads")

		// Per-profile Auto-Archive Schedule
		let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
		let staleTime = baseTime.addingTimeInterval(-15 * 3600) // 15h old (> 12h, < 24h)
		let sDefault = SpaceRecord(profileID: pDefault.id, name: "Personal", sortOrder: 0)
		let sWork = SpaceRecord(profileID: pWork.id, name: "Work", sortOrder: 1)
		let tDefault = SidebarItemRecord(
			profileID: pDefault.id,
			spaceID: sDefault.id,
			section: .today,
			kind: .tab,
			title: "Personal Tab",
			currentURL: "https://personal.example.com",
			sortOrder: 0,
			createdAt: staleTime,
			lastActiveAt: staleTime
		)
		let tWork = SidebarItemRecord(
			profileID: pWork.id,
			spaceID: sWork.id,
			section: .today,
			kind: .tab,
			title: "Work Tab",
			currentURL: "https://work.example.com",
			sortOrder: 0,
			createdAt: staleTime,
			lastActiveAt: staleTime
		)
		prefs.setAutoArchiveSchedule(.twelveHours, forProfileID: pDefault.id)
		prefs.setAutoArchiveSchedule(.thirtyDays, forProfileID: pWork.id)

		let snapshot = WorkspaceSnapshot(
			profiles: [pDefault, pWork],
			spaces: [sDefault, sWork],
			items: [tDefault, tWork],
			activeSpaceID: sDefault.id,
			autoArchiveSchedule: .twelveHours
		)
		let staleIDs = AutoArchiveEvaluator.staleTodayTabIDs(
			snapshot: snapshot,
			scheduleForProfile: { prefs.autoArchiveSchedule(forProfileID: $0, fallback: snapshot.autoArchiveSchedule) },
			exemptionsByItemID: [:],
			now: baseTime
		)
		precondition(staleIDs == [tDefault.id],
		             "Per-profile auto-archive must archive Personal (12h) tab while keeping Work (30d) tab")
	}

	// MARK: - P1-1: Little Arc Auto-Archive, Option-Click, Restore Window & Auto PiP

	static func testP1_1_LittleArcAutoArchiveOptionClickRestoreWindowAndAutoPiP() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// 1. Restore Windows From Previous Session = false ignores saved frame descriptor.
		prefs.setWindowFrameDescriptor("120,140,1040,680")
		prefs.restoreWindowsFromPreviousSession = false
		let host = TestSDKHost(initialHandle: 700)
		capturedEvalScripts = []
		capturedNavDecisions = []

		host.withAPI(customize: { api in
			api.tab_evaluate_javascript = { _, _, scriptPtr in
				if let scriptPtr {
					LibraryAndSettingsInvariantTests.capturedEvalScripts.append(String(cString: scriptPtr))
				}
				return RI_OK
			}
			api.tab_respond_navigation_policy = { _, decision in
				LibraryAndSettingsInvariantTests.capturedNavDecisions.append(decision)
				return RI_OK
			}
		}) { ptr in
			let store = try! WorkspaceStore.inMemory()
			var clock = Date(timeIntervalSince1970: 1_750_000_000)
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				now: { clock }
			)
			defer { coordinator.stop() }
			precondition(coordinator.window.frame.size != NSSize(width: 1040, height: 680),
			             "restoreWindowsFromPreviousSession=false must not restore previous session window frame")

			let profileHandle = host.openedProfiles.first!.handle
			host.emitProfileReady(profileHandle)

			// 2. Option-Click opens Little Arc when enabled.
			let handleA = host.emitPopupCreated(profile: profileHandle, url: "https://a.example.com")
			let tabA = coordinator.state.item(forHandle: handleA)!
			prefs.optionClickOpensLittleArc = true
			coordinator.currentModifierFlagsProvider = { [.option] }
			let navReq = EngineEvent(
				type: RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: handleA,
				requestID: 42,
				url: "https://option-target.example.com"
			)
			coordinator.handleNavigationPolicyRequest(navReq)
			precondition(capturedNavDecisions.last == RI_NAV_DECISION_CANCEL,
			             "Option-click link with optionClickOpensLittleArc=true must cancel in-tab nav")
			precondition(coordinator.littleArcWindows.count == 1,
			             "Option-click link must open a Little Arc window")

			// 3. Archive Little Arcs After sweeps stale Little Arc windows.
			prefs.littleArcAutoArchiveSchedule = .twelveHours
			clock = clock.addingTimeInterval(13 * 3600)
			let archived = coordinator.runLittleArcAutoArchiveSweep(now: clock)
			precondition(archived.count == 1, "Stale Little Arc window must be archived after schedule threshold")
			precondition(archived[0].url == "https://option-target.example.com")
			precondition(coordinator.littleArcWindows.isEmpty, "Archived Little Arc window must be closed")

			// 4. Auto PiP when leaving audible video tab.
			coordinator.currentModifierFlagsProvider = { [] }
			let handleB = host.emitPopupCreated(profile: profileHandle, url: "https://b.example.com")
			let tabB = coordinator.state.item(forHandle: handleB)!
			coordinator.activateItem(tabA.id)
			coordinator.state.tabRuntime.mutateRuntime(forItemID: tabA.id) { $0.isAudible = true }
			capturedEvalScripts.removeAll()

			prefs.autoPiPOnLeaveVideoTab = false
			coordinator.activateItem(tabB.id)
			precondition(capturedEvalScripts.isEmpty, "autoPiPOnLeaveVideoTab=false must not request PiP on tab switch")

			coordinator.activateItem(tabA.id)
			prefs.autoPiPOnLeaveVideoTab = true
			coordinator.activateItem(tabB.id)
			precondition(
				capturedEvalScripts.contains(where: { $0.contains("requestPictureInPicture") }),
				"autoPiPOnLeaveVideoTab=true must request PiP when leaving an audible video tab"
			)
		}
	}

	// MARK: - P1-2: Reset All Preferences

	static func testP1_2_ResetAllPreferencesClearsDownloadLocationAndPrompt() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let pID = UUID()
		prefs.downloadDirectoryPath = "/tmp/CustomDownloads"
		prefs.promptForDownload = true
		prefs.setCustomSearchEngineURL("https://custom.example/?q=%s", forProfileID: pID)

		prefs.resetAllPreferences()
		precondition(prefs.downloadDirectoryPath.isEmpty, "resetAllPreferences must clear downloadDirectoryPath")
		precondition(!prefs.promptForDownload, "resetAllPreferences must reset promptForDownload to false")
		precondition(prefs.customSearchEngineURL(forProfileID: pID).isEmpty,
		             "resetAllPreferences must clear per-profile custom search URLs")

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.downloadDirectoryPath.isEmpty, "reloaded downloadDirectoryPath must stay cleared")
		precondition(!reloaded.promptForDownload, "reloaded promptForDownload must stay false")
	}

	// MARK: - P1-4 & P1-5: Full History Dark Mode on Light Space + Safe Area Regions

	static func testP1_4_and_P1_5_FullHistoryDarkModeOnLightSpaceAndSafeArea() {
		let profile = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let lightPastel = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.96, green: 0.84, blue: 0.90, alpha: 1.0)],
			intensityFactor: 0.7,
			noiseFactor: 0.0,
			isVibrant: false
		)
		let space = SpaceRecord(profileID: profile.id, name: "Pastel", theme: lightPastel, sortOrder: 0)
		let sidebarModel = SidebarViewModel()
		var snapshot = SidebarSnapshot()
		snapshot.profiles = [profile]
		snapshot.activeProfile = profile
		snapshot.activeSpace = space
		snapshot.activeSpaceID = space.id
		snapshot.activeTheme = lightPastel
		sidebarModel.update(snapshot)
		let historyModel = SidebarHistoryViewModel()
		let filterState = HistoryBrowserFilterState()

		let fullView = StageFullHistoryView(
			sidebarModel: sidebarModel,
			historyModel: historyModel,
			filterState: filterState
		)
		.environment(\.colorScheme, .dark)
		.frame(width: 960, height: 660)

		let window = NSWindow(
			contentRect: NSRect(x: -20000, y: -20000, width: 960, height: 660),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.appearance = NSAppearance(named: .darkAqua)
		let hosting = NSHostingView(rootView: fullView)
		hosting.frame = NSRect(origin: .zero, size: NSSize(width: 960, height: 660))
		window.contentView = hosting
		hosting.layoutSubtreeIfNeeded()

		guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds),
		      let color = { () -> NSColor? in
		      	hosting.cacheDisplay(in: hosting.bounds, to: rep)
		      	return rep.colorAt(x: Int(rep.pixelsWide * 3 / 4), y: Int(rep.pixelsHigh / 2))?.usingColorSpace(.sRGB)
		      }() else {
			preconditionFailure("failed to render StageFullHistoryView")
		}
		let luminance = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
		precondition(
			luminance < 0.25,
			"Full History in Dark Mode on a light Space theme must render dark neutral canvas (luminance=\(luminance))"
		)

		// Verify StageFullHistoryWindowController clears safeAreaRegions.
		StageFullHistoryWindowController.shared.present(
			sidebarModel: sidebarModel,
			historyModel: historyModel,
			filterState: filterState
		)
		defer { StageFullHistoryWindowController.shared.resetForTesting() }
		if #available(macOS 13.0, *) {
			let hc = StageFullHistoryWindowController.shared.window?.contentViewController as? NSHostingController<StageFullHistoryView>
			precondition(hc != nil && hc!.safeAreaRegions == [],
			             "StageFullHistoryWindowController hostingController must clear safeAreaRegions")
		}
	}

	// MARK: - P1-7: Settings Window Height

	static func testP1_7_SettingsWindowHeightPreventsClipping() {
		precondition(SettingsWindowController.fixedContentSize.height >= 740,
		             "Settings fixedContentSize must be tall enough to prevent clipping General/Links panes")
	}

	// MARK: - P1-9: Extension Popup Dismisses on App Deactivate

	static func testP1_9_ExtensionPopupDismissesOnAppDeactivate() {
		let parentWindow = NSWindow(
			contentRect: NSRect(x: -20000, y: -20000, width: 800, height: 600),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		let host = TestSDKHost()
		host.withAPI { api in
			let bridge = SDKBridge(api: api)
			let popupController = ExtensionPopupPanelController(sdkBridge: bridge, showWindow: false)
			defer { popupController.resetForTesting() }

			let event = SDKExtensionPopupEvent(
				popupHandle: 9201,
				profileHandle: 101,
				tabHandle: 201,
				extensionID: "ext-deactivate-test",
				url: "chrome-extension://ext-deactivate-test/popup.html",
				width: 320,
				height: 240
			)
			popupController.present(
				event: event,
				anchorScreenRect: NSRect(x: 240, y: 500, width: 28, height: 28),
				parentWindow: parentWindow,
				isDarkAppearance: false
			)
			precondition(popupController.isPresented)
			precondition(popupController.panel?.hidesOnDeactivate == true,
			             "Extension popup panel must hide on deactivate")

			NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
			precondition(!popupController.isPresented,
			             "Extension popup must dismiss when application resigns active (Cmd+Tab)")
		}
	}

	// MARK: - P1-10: Profiles Search Settings Link

	static func testP1_10_ProfilesSearchSettingsOpensProfileScopedURL() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let pAssigned = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let pUnassigned = ProfileRecord(engineKey: "sandbox", name: "Sandbox", sortOrder: 1)
		let s1 = SpaceRecord(profileID: pAssigned.id, name: "Home", sortOrder: 0)

		let delegate = MockSettingsActionDelegate(profiles: [pAssigned, pUnassigned], spaces: [s1])
		let vm = SettingsViewModel(preferences: prefs)
		vm.actionDelegate = delegate
		vm.reloadFromDelegate()
		vm.selectTab(.profiles)

		precondition(vm.canOpenInternalURL(for: pAssigned.id))
		precondition(!vm.canOpenInternalURL(for: pUnassigned.id))

		vm.openInternalURL(.searchEngines, profileID: pUnassigned.id)
		precondition(delegate.openedInternalURLs.isEmpty,
		             "Unassigned 0-Space profile must not open Search Settings internal URL")

		vm.openInternalURL(.searchEngines, profileID: pAssigned.id)
		precondition(delegate.openedInternalURLs.count == 1)
		precondition(delegate.openedInternalURLs[0].url == "chrome://settings/searchEngines")
		precondition(delegate.openedInternalURLs[0].profileID == pAssigned.id)
		precondition(vm.selectedTab == .profiles,
		             "Opening profile Search Settings must not bounce user back to General tab")
	}

	// MARK: - P1-11: History Profile Switching & Clear History

	static func testP1_11_HistoryProfileSwitchingAndClearTargetsSelectedProfile() {
		let host = TestSDKHost(initialHandle: 800)
		capturedClearedHistoryProfiles = []
		host.withAPI(customize: { api in
			api.profile_clear_history = { profileHandle in
				LibraryAndSettingsInvariantTests.capturedClearedHistoryProfiles.append(profileHandle)
				return RI_OK
			}
		}) { ptr in
			let store = try! WorkspaceStore.inMemory()
			let p1 = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
			let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
			let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
			let s2 = SpaceRecord(profileID: p2.id, name: "Work", sortOrder: 1)
			try! store.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [], setActiveSpaceID: s1.id)

			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let h1 = host.openedProfiles.first { $0.key == "default" }!.handle
			host.emitProfileReady(h1)

			coordinator.historyViewModel.selectProfile(p2.id)
			if let h2 = host.openedProfiles.first(where: { $0.key == "work" })?.handle {
				host.emitProfileReady(h2)
			}
			coordinator.syncHistorySessionsAndViewModel(force: true)
			precondition(coordinator.historyViewModel.activeProfileID == p2.id,
			             "History profile picker must switch historyViewModel.activeProfileID to selected profile")

			coordinator.clearHistory()
			let h2 = host.openedProfiles.first(where: { $0.key == "work" })!.handle
			precondition(capturedClearedHistoryProfiles.last == h2,
			             "Clearing history must target the profile selected in History")
		}
	}

	// MARK: - P1-12: AppUpdater Unconfigured Feed Reporting

	static func testP1_12_AppUpdaterReportsUnconfiguredFeedHonestly() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let config = AppUpdaterConfiguration(feedURLByChannel: [:])
		let updater = AppUpdaterController(
			preferences: prefs,
			versionInfo: AppVersionInfo(appVersion: "1.0.0", buildVersion: "100"),
			configuration: config
		)

		runAsync {
			await updater.performCheckForUpdates(userInitiated: false)
		}
		precondition(updater.state == .idle, "Background check without feed URL must remain .idle")

		runAsync {
			await updater.performCheckForUpdates(userInitiated: true)
		}
		guard case let .failed(message) = updater.state else {
			preconditionFailure("User-initiated update check without feed URL must report .failed, got \(updater.state)")
		}
		precondition(message.lowercased().contains("not configured"),
		             "Unconfigured update check must explain update checks are not configured")
	}

	// MARK: - P1-13: Library Media Hide Persistence

	static func testP1_13_LibraryMediaHidePersistsAcrossReloads() {
		let (defaults, suite) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }

		let path = "/Users/example/Desktop/Screenshot 2026-12-30.png"
		let store1 = LibraryMediaHideStore(userDefaults: defaults)
		precondition(!store1.isHidden(filePath: path))
		store1.hide(filePath: path)
		precondition(store1.isHidden(filePath: path))

		let reloaded = LibraryMediaHideStore(userDefaults: defaults)
		precondition(reloaded.isHidden(filePath: path),
		             "Hidden media path must persist across LibraryMediaHideStore reloads")
		let item = LocalMediaItem(
			id: path,
			fileName: "Screenshot 2026-12-30.png",
			filePath: path,
			kind: .screenshot,
			modifiedAt: Date()
		)
		precondition(reloaded.filterVisible([item]).isEmpty,
		             "Reloaded hide store must filter out hidden media item")
	}
}
