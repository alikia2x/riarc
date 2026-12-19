import AppKit
import Foundation

private enum PersistenceMockSDK {
	struct SearchEngineCall: Equatable {
		let profile: ri_handle
		let shortName: String
		let keyword: String
		let searchURL: String
		let setAsDefault: Int32
	}

	static var nextHandle: ri_handle = 100
	static var eventCallback: ri_event_callback?
	static var eventContext: UnsafeMutableRawPointer?
	static var quitCount = 0
	static var mutedStateByTab: [ri_handle: Int32] = [:]
	static var mutedCalls: [(tab: ri_handle, muted: Int32)] = []
	static var searchEngineCalls: [SearchEngineCall] = []

	static func reset() {
		nextHandle = 100
		eventCallback = nil
		eventContext = nil
		quitCount = 0
		mutedStateByTab.removeAll()
		mutedCalls.removeAll()
		searchEngineCalls.removeAll()
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.api_version = RI_API_VERSION_2
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.set_event_callback = { callback, context in
			PersistenceMockSDK.eventCallback = callback
			PersistenceMockSDK.eventContext = context
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			guard let outHandle else { return RI_INVALID_ARGUMENT }
			let handle = PersistenceMockSDK.nextHandle
			PersistenceMockSDK.nextHandle += 1
			outHandle.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.tab_create = { _, _, outHandle in
			guard let outHandle else { return RI_INVALID_ARGUMENT }
			let handle = PersistenceMockSDK.nextHandle
			PersistenceMockSDK.nextHandle += 1
			outHandle.pointee = handle
			return RI_OK
		}
		api.tab_navigate = { _, _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		api.tab_is_muted = { tab, outMuted in
			guard let outMuted else { return RI_INVALID_ARGUMENT }
			outMuted.pointee = PersistenceMockSDK.mutedStateByTab[tab] ?? 0
			return RI_OK
		}
		api.tab_set_muted = { tab, muted in
			PersistenceMockSDK.mutedStateByTab[tab] = muted
			PersistenceMockSDK.mutedCalls.append((tab: tab, muted: muted))
			return RI_OK
		}
		api.request_quit = {
			PersistenceMockSDK.quitCount += 1
			return RI_OK
		}
		api.omnibar_open = { _, _, _, outHandle in
			guard let outHandle else { return RI_INVALID_ARGUMENT }
			let handle = PersistenceMockSDK.nextHandle
			PersistenceMockSDK.nextHandle += 1
			outHandle.pointee = handle
			return RI_OK
		}
		api.omnibar_query = { _, _, _, _, _ in RI_OK }
		api.omnibar_accept = { _, _, _, _, _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_close = { _ in RI_OK }
		api.profile_import_search_engines = { profile, requestID, entries, count, cb, ctx in
			if let entries, count > 0 {
				for index in 0..<count {
					let entry = entries[index]
					PersistenceMockSDK.searchEngineCalls.append(
						PersistenceMockSDK.SearchEngineCall(
							profile: profile,
							shortName: entry.short_name.map { String(cString: $0) } ?? "",
							keyword: entry.keyword.map { String(cString: $0) } ?? "",
							searchURL: entry.search_url.map { String(cString: $0) } ?? "",
							setAsDefault: entry.set_as_default
						)
					)
				}
			}
			var result = ri_import_result()
			result.struct_size = UInt32(MemoryLayout<ri_import_result>.size)
			result.profile = profile
			result.request_id = requestID
			result.status = RI_OK
			result.imported_count = UInt32(count)
			withUnsafePointer(to: &result) { cb?(ctx, $0) }
			return RI_OK
		}
		return api
	}

	static func emitProfileReady(_ profile: ri_handle) {
		var event = ri_event()
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
	}
}

enum StatePersistenceTests {
	static func runAll() {
		testSidebarWidthAndCollapsedRoundTrip()
		testWindowFrameZoomAndStayOnTopRoundTrip()
		testDisconnectedScreenFrameResolution()
		testTabMutePersistsAcrossSleepWakeAndRestart()
		testDeveloperModePerOriginPersistence()
		testSearchEnginePersistenceAndSync()
		testSearchEngineSyncRequestIDIsolationAndRetry()
		testWindowZoomedStateSurvivesInitialOrderingAndDebounces()
		testHeadlessStandardDefaultsIsolationAllPrefKeys()
		testWindowCloseHonorsWarnBeforeQuitting()
		testStructuralClipboardAndAutosaveIsolation()
	}

	private static func withIsolatedDefaults(_ body: (String, UserDefaults) -> Void) {
		let suiteName = "com.riarc.tests.persistence.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		defer { defaults.removePersistentDomain(forName: suiteName) }
		body(suiteName, defaults)
	}

	private static func withTempDatabase(_ body: (URL) -> Void) {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-persistence-test-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }
		body(dir.appendingPathComponent("workspace.sqlite3"))
	}

	private static func seedWorkspace(at databaseURL: URL, activeTabURL: String? = "https://example.com/start") throws -> (ProfileRecord, SpaceRecord, SidebarItemRecord?) {
		let store = try WorkspaceStore(databaseURL: databaseURL)
		defer { store.close() }
		try store.bootstrapIfNeeded()
		let snap = try store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]
		guard let activeTabURL else {
			return (profile, space, nil)
		}
		let tab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Start",
			currentURL: activeTabURL,
			sortOrder: 0
		)
		try store.insertItem(tab)
		try store.setActiveItem(spaceID: space.id, itemID: tab.id)
		return (profile, space, tab)
	}

	static func testSidebarWidthAndCollapsedRoundTrip() {
		withIsolatedDefaults { suiteName, defaults in
			withTempDatabase { dbURL in
				let (profile, _, _) = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					// 1. Resize programmatically (clamping low/high/NaN) and drag-resize in docked mode.
					let prefs1 = BrowserPreferences(userDefaults: defaults)
					let store1 = try! WorkspaceStore(databaseURL: dbURL)
					let c1 = BrowserSessionCoordinator(api: ptr, store: store1, showWindow: false, preferences: prefs1)
					let profileHandle1 = c1.profileHandle(for: profile.id)!
					PersistenceMockSDK.emitProfileReady(profileHandle1)
					precondition(c1.layout.presentation.pinned == true)
					precondition(c1.layout.presentation.width == SidebarPresentation.defaultWidth)

					c1.layout.sidebarResize(to: 120)
					precondition(prefs1.sidebarWidth == SidebarPresentation.minimumWidth)
					c1.layout.sidebarResize(to: 900)
					precondition(prefs1.sidebarWidth == SidebarPresentation.maximumWidth)
					c1.layout.sidebarResize(to: .nan)
					precondition(prefs1.sidebarWidth == SidebarPresentation.defaultWidth)

					// Simulated drag commits only when drag ends.
					c1.layout.sidebarResizeHandle.onBegin?()
					c1.layout.sidebarResizeHandle.onResizeDelta?(65)
					precondition(prefs1.sidebarWidth == SidebarPresentation.defaultWidth,
					             "Active drag must not commit sidebar width before drag ends")
					c1.layout.sidebarResizeHandle.onEnd?()
					precondition(prefs1.sidebarWidth == SidebarPresentation.defaultWidth + 65)

					// Collapse sidebar (docked -> floating).
					c1.perform(.toggleSidebar)
					precondition(c1.layout.presentation.pinned == false)
					precondition(prefs1.sidebarPinned == false)
					c1.stop()

					// 2. Restart in floating/collapsed mode: both width and collapsed state restore.
					let reloadedDefaults = UserDefaults(suiteName: suiteName)!
					let prefs2 = BrowserPreferences(userDefaults: reloadedDefaults)
					let store2 = try! WorkspaceStore(databaseURL: dbURL)
					let c2 = BrowserSessionCoordinator(api: ptr, store: store2, showWindow: false, preferences: prefs2)
					let profileHandle2 = c2.profileHandle(for: profile.id)!
					PersistenceMockSDK.emitProfileReady(profileHandle2)
					precondition(c2.layout.presentation.pinned == false, "Collapsed/floating state must persist across restart")
					precondition(c2.layout.presentation.visible == false, "Floating sidebar with active tab must start collapsed")
					precondition(c2.layout.presentation.width == SidebarPresentation.defaultWidth + 65)

					// Resize while in floating mode, then expand again.
					c2.layout.sidebarResize(to: 312)
					precondition(prefs2.sidebarWidth == 312)
					c2.perform(.toggleSidebar)
					precondition(c2.layout.presentation.pinned == true)
					c2.stop()

					// 3. Restart in docked/expanded mode with floating-resized width.
					let prefs3 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
					let store3 = try! WorkspaceStore(databaseURL: dbURL)
					let c3 = BrowserSessionCoordinator(api: ptr, store: store3, showWindow: false, preferences: prefs3)
					precondition(c3.layout.presentation.pinned == true, "Expanded/docked state must persist across restart")
					precondition(c3.layout.presentation.width == 312, "Width set in floating mode must persist into docked mode")
					c3.stop()
				}
			}
		}
	}

	static func testWindowFrameZoomAndStayOnTopRoundTrip() {
		withIsolatedDefaults { suiteName, defaults in
			withTempDatabase { dbURL in
				_ = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					let prefs1 = BrowserPreferences(userDefaults: defaults)
					let store1 = try! WorkspaceStore(databaseURL: dbURL)
					let c1 = BrowserSessionCoordinator(api: ptr, store: store1, showWindow: false, preferences: prefs1)
					let screenFrame = (c1.window.screen ?? NSScreen.main)?.visibleFrame
						?? NSRect(x: 0, y: 0, width: 1440, height: 900)
					let targetOrigin = NSPoint(x: screenFrame.minX + 80, y: screenFrame.minY + 60)
					let targetSize = NSSize(
						width: min(960, max(c1.window.minSize.width, screenFrame.width - 160)),
						height: min(680, max(c1.window.minSize.height, screenFrame.height - 120))
					)
					let targetFrame = NSRect(origin: targetOrigin, size: targetSize)
					c1.window.setFrame(targetFrame, display: false)
					c1.persistCurrentWindowState()
					let savedUnzoomed = prefs1.windowFrameDescriptor
					precondition(savedUnzoomed != nil)

					// Toggle Stay On Top through MainMenuController.
					let stayOnTopItem = c1.mainMenuController!.windowMenu.items.first { $0.title == "Stay On Top" }!
					c1.mainMenuController!.toggleStayOnTop(stayOnTopItem)
					precondition(c1.window.level == .floating)
					precondition(prefs1.windowStayOnTop == true)
					c1.stop()

					// Restart: verify frame and Stay-On-Top level restore.
					let prefs2 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
					let store2 = try! WorkspaceStore(databaseURL: dbURL)
					let c2 = BrowserSessionCoordinator(api: ptr, store: store2, showWindow: false, preferences: prefs2)
					precondition(c2.window.level == .floating, "Stay On Top window level must persist across restart")
					let stayOnTopItem2 = c2.mainMenuController!.windowMenu.items.first { $0.title == "Stay On Top" }!
					precondition(c2.mainMenuController!.validateMenuItem(stayOnTopItem2) && stayOnTopItem2.state == .on)
					let restoredFrame = c2.window.frame
					precondition(abs(restoredFrame.origin.x - targetFrame.origin.x) <= 1.0)
					precondition(abs(restoredFrame.origin.y - targetFrame.origin.y) <= 1.0)
					precondition(abs(restoredFrame.size.width - targetFrame.size.width) <= 1.0)
					precondition(abs(restoredFrame.size.height - targetFrame.size.height) <= 1.0)

					// Simulate zoomed state without clobbering unzoomed frame descriptor.
					if let targetScreen = c2.window.screen ?? NSScreen.main {
						prefs2.setWindowZoomed(true)
						c2.lastUnzoomedWindowFrameDescriptor = savedUnzoomed
						c2.window.setFrame(targetScreen.visibleFrame, display: false)
						c2.stop()

						let prefs3 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
						precondition(prefs3.windowZoomed == true)
						precondition(prefs3.windowFrameDescriptor == savedUnzoomed,
						             "Zoomed state must preserve unzoomed restore frame descriptor")
						let store3 = try! WorkspaceStore(databaseURL: dbURL)
						let c3 = BrowserSessionCoordinator(api: ptr, store: store3, showWindow: false, preferences: prefs3)
						precondition(c3.window.frame == targetScreen.visibleFrame,
						             "Zoomed window state must restore to screen visibleFrame")
						precondition(c3.lastUnzoomedWindowFrameDescriptor == savedUnzoomed)
						c3.setWindowStayOnTop(false)
						precondition(c3.window.level == .normal)
						precondition(prefs3.windowStayOnTop == false)
						c3.stop()
					} else {
						c2.stop()
					}
				}
			}
		}
	}

	static func testDisconnectedScreenFrameResolution() {
		let primary = NSRect(x: 0, y: 25, width: 1440, height: 875)
		let minSize = NSSize(width: 620, height: 420)

		// Frame on a disconnected external monitor recenters onto primary.
		let offscreen = WindowFramePersistence.resolvedFrame(
			from: "2200 100 1000 700 1440 0 1920 1080",
			minSize: minSize,
			screens: [primary]
		)!
		precondition(abs(offscreen.midX - primary.midX) <= 1.0)
		precondition(abs(offscreen.midY - primary.midY) <= 1.0)
		precondition(offscreen.width == 1000 && offscreen.height == 700)

		// Oversized frame clamps to primary visibleFrame.
		let oversized = WindowFramePersistence.resolvedFrame(
			from: "0 0 3000 2000",
			minSize: minSize,
			screens: [primary]
		)!
		precondition(oversized.width == primary.width && oversized.height == primary.height)

		// Undersized frame enforces minSize.
		let tiny = WindowFramePersistence.resolvedFrame(
			from: "100 100 200 150",
			minSize: minSize,
			screens: [primary]
		)!
		precondition(tiny.width == minSize.width && tiny.height == minSize.height)
	}

	static func testTabMutePersistsAcrossSleepWakeAndRestart() {
		withIsolatedDefaults { _, defaults in
			withTempDatabase { dbURL in
				let (profile, _, maybeTab) = try! seedWorkspace(at: dbURL, activeTabURL: "https://audio.example/stream")
				let tab = maybeTab!
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					// 1. Mute active tab -> persists to SQLite.
					let c1 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: BrowserPreferences(userDefaults: defaults)
					)
					PersistenceMockSDK.emitProfileReady(c1.profileHandle(for: profile.id)!)
					let handle1 = c1.liveHandle(for: tab.id)!
					c1.toggleMuteItem(tab.id)
					precondition(c1.state.item(for: tab.id)?.isMuted == true)
					precondition(c1.runtimeState(for: tab.id)?.isMuted == true)

					// Sleep tab -> muted state stays visible and persisted.
					c1.commitTabSleep(itemID: tab.id, tabHandle: handle1, savedScroll: nil)
					precondition(c1.liveHandle(for: tab.id) == nil)
					let sleepingNode = c1.sidebarView.model.node(for: tab.id)!
					precondition(sleepingNode.isMuted == true, "Muted state must remain visible while tab is sleeping")
					c1.stop()

					// 2. Restart -> muted sleeping tab loads muted and applies mute to Chromium on wake.
					PersistenceMockSDK.mutedCalls.removeAll()
					let c2 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: BrowserPreferences(userDefaults: defaults)
					)
					precondition(c2.state.item(for: tab.id)?.isMuted == true)
					precondition(c2.sidebarView.model.node(for: tab.id)?.isMuted == true)
					PersistenceMockSDK.emitProfileReady(c2.profileHandle(for: profile.id)!)
					let handle2 = c2.liveHandle(for: tab.id)!
					precondition(PersistenceMockSDK.mutedCalls.contains { $0.tab == handle2 && $0.muted == 1 },
					             "Waking a muted tab after restart must apply mute to the SDK tab handle")
					precondition(c2.runtimeState(for: tab.id)?.isMuted == true)

					// Unmute -> persists false across restart.
					c2.toggleMuteItem(tab.id)
					precondition(c2.state.item(for: tab.id)?.isMuted == false)
					c2.stop()

					let verifyStore = try! WorkspaceStore(databaseURL: dbURL)
					defer { verifyStore.close() }
					let reloaded = try! verifyStore.loadSnapshot().items.first { $0.id == tab.id }!
					precondition(reloaded.isMuted == false)
				}
			}
		}
	}

	static func testDeveloperModePerOriginPersistence() {
		withIsolatedDefaults { suiteName, defaults in
			withTempDatabase { dbURL in
				let (profile, space, maybeTabA) = try! seedWorkspace(at: dbURL, activeTabURL: "https://dev.example/page-a")
				let tabA = maybeTabA!
				let tabSameOrigin = SidebarItemRecord(
					profileID: profile.id,
					spaceID: space.id,
					section: .today,
					kind: .tab,
					title: "Dev B",
					currentURL: "https://dev.example/page-b",
					sortOrder: 1
				)
				let tabOtherOrigin = SidebarItemRecord(
					profileID: profile.id,
					spaceID: space.id,
					section: .today,
					kind: .tab,
					title: "Other",
					currentURL: "https://other.example/",
					sortOrder: 2
				)
				let blankTab = SidebarItemRecord(
					profileID: profile.id,
					spaceID: space.id,
					section: .today,
					kind: .tab,
					title: "Blank",
					currentURL: "about:blank",
					sortOrder: 3
				)
				let setupStore = try! WorkspaceStore(databaseURL: dbURL)
				try! setupStore.insertItem(tabSameOrigin)
				try! setupStore.insertItem(tabOtherOrigin)
				try! setupStore.insertItem(blankTab)
				setupStore.close()

				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					let prefs1 = BrowserPreferences(userDefaults: defaults)
					let c1 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs1
					)
					PersistenceMockSDK.emitProfileReady(c1.profileHandle(for: profile.id)!)
					c1.toggleDeveloperModeForActiveScope()
					precondition(c1.isDeveloperModeEnabledForActiveTab() == true)
					precondition(prefs1.developerModeEnabledOrigins == ["https://dev.example"])

					// Blank tab toggle stays session-only.
					c1.activateItem(blankTab.id)
					c1.toggleDeveloperModeForActiveScope()
					precondition(c1.isDeveloperModeEnabledForActiveTab() == true)
					precondition(prefs1.developerModeEnabledOrigins == ["https://dev.example"])
					c1.stop()

					// Restart: origin persistence survives teardown reset().
					let prefs2 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
					let c2 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs2
					)
					PersistenceMockSDK.emitProfileReady(c2.profileHandle(for: profile.id)!)
					c2.activateItem(tabSameOrigin.id)
					precondition(c2.isDeveloperModeEnabledForActiveTab() == true,
					             "Developer Mode must persist per-origin across restart")
					c2.activateItem(tabOtherOrigin.id)
					precondition(c2.isDeveloperModeEnabledForActiveTab() == false)
					c2.activateItem(blankTab.id)
					precondition(c2.isDeveloperModeEnabledForActiveTab() == false,
					             "Tab-scoped non-origin Developer Mode must not persist across restart")

					// Disable on origin and confirm persistence after restart.
					c2.activateItem(tabA.id)
					c2.toggleDeveloperModeForActiveScope()
					precondition(prefs2.developerModeEnabledOrigins.isEmpty)
					c2.stop()

					let prefs3 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
					precondition(prefs3.developerModeEnabledOrigins.isEmpty)
				}
			}
		}
	}

	static func testSearchEnginePersistenceAndSync() {
		withIsolatedDefaults { suiteName, defaults in
			withTempDatabase { dbURL in
				let (profile, _, _) = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					let prefs1 = BrowserPreferences(userDefaults: defaults)
					prefs1.searchEnginePreset = .duckDuckGo
					let c1 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs1
					)
					let profileHandle1 = c1.profileHandle(for: profile.id)!
					PersistenceMockSDK.emitProfileReady(profileHandle1)
					precondition(PersistenceMockSDK.searchEngineCalls.count == 1)
					precondition(
						PersistenceMockSDK.searchEngineCalls[0] == PersistenceMockSDK.SearchEngineCall(
							profile: profileHandle1,
							shortName: "DuckDuckGo",
							keyword: "duckduckgo.com",
							searchURL: "https://duckduckgo.com/?q={searchTerms}",
							setAsDefault: 1
						)
					)

					// Unrelated preference change must not re-sync search engine.
					prefs1.showFullURLInToolbar.toggle()
					precondition(PersistenceMockSDK.searchEngineCalls.count == 1)

					// Changing preset syncs immediately.
					prefs1.searchEnginePreset = .kagi
					precondition(PersistenceMockSDK.searchEngineCalls.count == 2)
					precondition(PersistenceMockSDK.searchEngineCalls[1].keyword == "kagi.com")
					precondition(PersistenceMockSDK.searchEngineCalls[1].setAsDefault == 1)

					// Two custom URLs on the same host receive distinct keywords.
					prefs1.customSearchEngineURL = "https://search.example/v1?q=%s"
					prefs1.searchEnginePreset = .custom
					let customCall1 = PersistenceMockSDK.searchEngineCalls.last!
					precondition(customCall1.searchURL == "https://search.example/v1?q={searchTerms}")
					prefs1.customSearchEngineURL = "https://search.example/v2?q=%s"
					let customCall2 = PersistenceMockSDK.searchEngineCalls.last!
					precondition(customCall2.searchURL == "https://search.example/v2?q={searchTerms}")
					precondition(customCall1.keyword != customCall2.keyword)
					c1.stop()

					// Restart re-syncs persisted custom search engine on profile ready.
					PersistenceMockSDK.searchEngineCalls.removeAll()
					let prefs2 = BrowserPreferences(userDefaults: UserDefaults(suiteName: suiteName)!)
					precondition(prefs2.searchEnginePreset == .custom)
					precondition(prefs2.customSearchEngineURL == "https://search.example/v2?q=%s")
					let c2 = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs2
					)
					let profileHandle2 = c2.profileHandle(for: profile.id)!
					PersistenceMockSDK.emitProfileReady(profileHandle2)
					precondition(PersistenceMockSDK.searchEngineCalls.count == 1)
					precondition(PersistenceMockSDK.searchEngineCalls[0].searchURL == "https://search.example/v2?q={searchTerms}")
					precondition(PersistenceMockSDK.searchEngineCalls[0].setAsDefault == 1)
					c2.stop()
				}
			}
		}
	}

	static func testSearchEngineSyncRequestIDIsolationAndRetry() {
		withIsolatedDefaults { _, defaults in
			withTempDatabase { dbURL in
				let (profile, _, _) = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				DeferredSearchSyncMock.reset()
				api.profile_import_search_engines = { profile, requestID, entries, count, cb, ctx in
					if let entries, count > 0 {
						for index in 0..<count {
							let entry = entries[index]
							PersistenceMockSDK.searchEngineCalls.append(
								PersistenceMockSDK.SearchEngineCall(
									profile: profile,
									shortName: entry.short_name.map { String(cString: $0) } ?? "",
									keyword: entry.keyword.map { String(cString: $0) } ?? "",
									searchURL: entry.search_url.map { String(cString: $0) } ?? "",
									setAsDefault: entry.set_as_default
								)
							)
						}
					}
					DeferredSearchSyncMock.searchCalls.append(
						DeferredSearchSyncMock.Call(profile: profile, requestID: requestID, callback: cb, context: ctx)
					)
					return RI_OK
				}
				api.profile_import_history = { profile, requestID, _, _, cb, ctx in
					DeferredSearchSyncMock.historyCalls.append(
						DeferredSearchSyncMock.Call(profile: profile, requestID: requestID, callback: cb, context: ctx)
					)
					return RI_OK
				}

				withUnsafePointer(to: &api) { ptr in
					let prefs = BrowserPreferences(userDefaults: defaults)
					prefs.searchEnginePreset = .duckDuckGo
					let c = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs
					)
					let profileHandle = c.profileHandle(for: profile.id)!
					PersistenceMockSDK.emitProfileReady(profileHandle)

					precondition(DeferredSearchSyncMock.searchCalls.count == 1)
					let firstSync = DeferredSearchSyncMock.searchCalls[0]
					precondition(firstSync.requestID >= (UInt64(1) << 63),
					             "Search engine sync must allocate request IDs in disjoint range")

					// Submit a browser import reusing the exact same numeric requestID.
					var importResultStatus: ri_status?
					let historyEntry = ImportedHistoryEntry(
						url: "https://example.com",
						title: "Example",
						visitTimeUS: 0,
						visitCount: 1,
						typedCount: 0,
						hidden: false,
						transition: .link
					)
					_ = c.sdkBridge.importHistory(
						profile: profileHandle,
						requestID: firstSync.requestID,
						entries: [historyEntry]
					) { result in
						importResultStatus = result.status
					}
					precondition(DeferredSearchSyncMock.historyCalls.count == 1)

					// Cancelling the browser import must NOT cancel the search engine sync.
					c.sdkBridge.cancelPendingImport(requestID: firstSync.requestID)
					precondition(importResultStatus == RI_CANCELLED,
					             "Browser import with requestID must cancel")
					precondition(c.lastSyncedSearchEngineByProfileID[profile.id] == nil,
					             "Search engine sync must not record success before async completion")

					// Failure completion leaves sync retryable for the same spec.
					DeferredSearchSyncMock.complete(firstSync, status: RI_FAILED)
					precondition(c.lastSyncedSearchEngineByProfileID[profile.id] == nil,
					             "Failed search engine sync must not record last synced spec")

					c.syncSearchEngineToProfile(profileID: profile.id, profileHandle: profileHandle)
					precondition(DeferredSearchSyncMock.searchCalls.count == 2,
					             "Failed search engine sync must allow subsequent retry")
					let secondSync = DeferredSearchSyncMock.searchCalls[1]

					// Cancelled completion also leaves sync retryable.
					DeferredSearchSyncMock.complete(secondSync, status: RI_CANCELLED)
					precondition(c.lastSyncedSearchEngineByProfileID[profile.id] == nil,
					             "Cancelled search engine sync must not record last synced spec")

					c.syncSearchEngineToProfile(profileID: profile.id, profileHandle: profileHandle)
					precondition(DeferredSearchSyncMock.searchCalls.count == 3,
					             "Cancelled search engine sync must allow subsequent retry")
					let thirdSync = DeferredSearchSyncMock.searchCalls[2]

					// Successful completion records spec and deduplicates future calls.
					DeferredSearchSyncMock.complete(thirdSync, status: RI_OK)
					precondition(c.lastSyncedSearchEngineByProfileID[profile.id] == prefs.searchEngineSyncSpec,
					             "OK search engine sync completion must record last synced spec")
					c.syncSearchEngineToProfile(profileID: profile.id, profileHandle: profileHandle)
					precondition(DeferredSearchSyncMock.searchCalls.count == 3,
					             "Succeeded search engine sync must deduplicate identical spec")

					c.stop()
				}
			}
		}
	}

	static func testWindowZoomedStateSurvivesInitialOrderingAndDebounces() {
		withIsolatedDefaults { _, defaults in
			withTempDatabase { dbURL in
				_ = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					let prefs = BrowserPreferences(userDefaults: defaults)
					let unzoomed = "200 200 900 640 0 0 1440 900 "
					prefs.setWindowFrameDescriptor(unzoomed)
					prefs.setWindowZoomed(true)

					let c = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs
					)
					precondition(prefs.windowZoomed == true,
					             "windowZoomed must survive startup restoration without being clobbered")
					if let targetScreen = c.window.screen ?? NSScreen.main {
						precondition(c.window.frame == targetScreen.visibleFrame,
						             "windowZoomed startup must restore window to screen visibleFrame")
					}

					// Guard against AppKit move/resize notifications firing during restoration.
					c.isRestoringWindowState = true
					c.window.setFrame(NSRect(x: 120, y: 120, width: 760, height: 520), display: false)
					c.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: c.window))
					c.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: c.window))
					c.persistCurrentWindowState()
					precondition(prefs.windowZoomed == true,
					             "move/resize notifications during restoration must not overwrite windowZoomed")
					c.isRestoringWindowState = false

					// Continuous move/resize does not write synchronously before live resize end / flush.
					let screenFrame = (c.window.screen ?? NSScreen.main)?.visibleFrame
						?? NSRect(x: 0, y: 0, width: 1440, height: 900)
					let dragFrame = NSRect(
						x: screenFrame.minX + 100,
						y: screenFrame.minY + 80,
						width: min(820, max(c.window.minSize.width, screenFrame.width - 200)),
						height: min(560, max(c.window.minSize.height, screenFrame.height - 160))
					)
					let beforeDragDescriptor = prefs.windowFrameDescriptor
					c.window.setFrame(dragFrame, display: false)
					c.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: c.window))
					c.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: c.window))
					precondition(prefs.windowFrameDescriptor == beforeDragDescriptor,
					             "windowDidMove/windowDidResize must debounce instead of writing UserDefaults synchronously")

					c.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: c.window))
					let expectedDescriptor = c.window.frameDescriptor.trimmingCharacters(in: .whitespacesAndNewlines)
					precondition(prefs.windowFrameDescriptor == expectedDescriptor,
					             "windowDidEndLiveResize must flush updated window frame descriptor")

					c.stop()
				}
			}
		}
	}

	static func testHeadlessStandardDefaultsIsolationAllPrefKeys() {
		func snapshotAllRiArcPrefKeys() -> [String: String] {
			var result: [String: String] = [:]
			for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("riarc.pref.") {
				result[key] = String(describing: value)
			}
			return result
		}

		let before = snapshotAllRiArcPrefKeys()
		let shared = BrowserPreferences.shared
		let prevWarn = shared.warnBeforeQuitting
		let prevPreset = shared.searchEnginePreset
		let prevCustomURL = shared.customSearchEngineURL
		let prevOrigins = shared.developerModeEnabledOrigins
		let prevLibraryTab = shared.selectedLibraryTabRawValue
		let prevSidebarWidth = shared.sidebarWidth
		let prevZoomed = shared.windowZoomed
		defer {
			shared.warnBeforeQuitting = prevWarn
			shared.searchEnginePreset = prevPreset
			shared.customSearchEngineURL = prevCustomURL
			for origin in shared.developerModeEnabledOrigins.subtracting(prevOrigins) {
				shared.setDeveloperModeEnabled(false, forOrigin: origin)
			}
			shared.selectedLibraryTabRawValue = prevLibraryTab
			shared.setSidebarWidth(prevSidebarWidth)
			shared.setWindowZoomed(prevZoomed)
			shared.resetShortcut(for: "reload")
		}

		shared.warnBeforeQuitting = !prevWarn
		shared.searchEnginePreset = .kagi
		shared.customSearchEngineURL = "https://isolation.example/?q=%s"
		shared.selectedLibraryTabRawValue = "history"
		shared.setDeveloperModeEnabled(true, forOrigin: "https://isolation.example")
		shared.setSidebarWidth(310)
		shared.setWindowZoomed(!prevZoomed)
		shared.setCustomShortcut(ShortcutBinding(keyEquivalent: "r", modifiers: [.command, .option]), for: "reload")
		shared.setConflictPriority(.preferWebsite, for: "reload")
		shared.resetShortcut(for: "reload")
		shared.resetAllShortcuts()
		shared.resetAllPreferences()

		let after = snapshotAllRiArcPrefKeys()
		precondition(after == before,
		             "BrowserPreferences.shared must never write any riarc.pref.* key to UserDefaults.standard in headless tests")
	}

	static func testWindowCloseHonorsWarnBeforeQuitting() {
		withIsolatedDefaults { _, defaults in
			withTempDatabase { dbURL in
				_ = try! seedWorkspace(at: dbURL)
				PersistenceMockSDK.reset()
				var api = PersistenceMockSDK.makeAPI()

				withUnsafePointer(to: &api) { ptr in
					let prefs = BrowserPreferences(userDefaults: defaults)
					prefs.warnBeforeQuitting = true
					let c = BrowserSessionCoordinator(
						api: ptr,
						store: try! WorkspaceStore(databaseURL: dbURL),
						showWindow: false,
						preferences: prefs
					)
					let shouldClose1 = c.windowShouldClose(c.window)
					precondition(shouldClose1 == false)
					precondition(PersistenceMockSDK.quitCount == 0,
					             "Closing window with warnBeforeQuitting enabled must not quit silently")
					precondition(ArcModalPresenter.activeModalID(in: c.window) == .quitConfirmation,
					             "Closing window with warnBeforeQuitting enabled must present quit confirmation modal")

					ArcModalPresenter.dismiss(in: c.window, notify: false)
					prefs.warnBeforeQuitting = false
					let shouldClose2 = c.windowShouldClose(c.window)
					precondition(shouldClose2 == false)
					precondition(PersistenceMockSDK.quitCount == 1,
					             "Closing window with warnBeforeQuitting disabled must quit immediately")
					c.stop()
				}
			}
		}
	}

	static func testStructuralClipboardAndAutosaveIsolation() {
		precondition(SystemClipboardClient.isDirectSystemPasteboardForbidden == true,
		             "Automated tests must forbid direct SystemClipboardClient() construction")
		let initialPasteboardCount = NSPasteboard.general.changeCount
		withTempDatabase { dbURL in
			let (profile, _, _) = try! seedWorkspace(at: dbURL, activeTabURL: "https://isolated.example/page")
			PersistenceMockSDK.reset()
			var api = PersistenceMockSDK.makeAPI()

			withUnsafePointer(to: &api) { ptr in
				// Default-initialized coordinator (no clipboard argument) must receive IsolatedTestClipboard.
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: try! WorkspaceStore(databaseURL: dbURL),
					showWindow: false
				)
				precondition(coordinator.window.frameAutosaveName == "")
				guard let isolated = coordinator.clipboard as? IsolatedTestClipboard else {
					preconditionFailure("Default-initialized BrowserSessionCoordinator in tests must use IsolatedTestClipboard")
				}
				PersistenceMockSDK.emitProfileReady(coordinator.profileHandle(for: profile.id)!)
				coordinator.copyCleanURLForActiveTab()
				precondition(isolated.string == "https://isolated.example/page")
				precondition(NSPasteboard.general.changeCount == initialPasteboardCount,
				             "Default-initialized coordinator must never mutate NSPasteboard.general")
				coordinator.stop()

				// Default-initialized capture controller also gets an isolated clipboard.
				let captureController = DeveloperModeAndCaptureController()
				let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
				captureController.copyPNGToPasteboard(samplePNG)
				captureController.releasePendingProvidersIfNeeded()
				precondition(NSPasteboard.general.changeCount == initialPasteboardCount,
				             "Default-initialized DeveloperModeAndCaptureController must never mutate NSPasteboard.general")
			}
		}
	}
}

private enum DeferredSearchSyncMock {
	struct Call {
		let profile: ri_handle
		let requestID: UInt64
		let callback: ri_import_callback?
		let context: UnsafeMutableRawPointer?
	}

	static var searchCalls: [Call] = []
	static var historyCalls: [Call] = []

	static func reset() {
		searchCalls.removeAll()
		historyCalls.removeAll()
	}

	static func complete(_ call: Call, status: ri_status) {
		var result = ri_import_result()
		result.struct_size = UInt32(MemoryLayout<ri_import_result>.size)
		result.profile = call.profile
		result.request_id = call.requestID
		result.status = status
		result.imported_count = (status == RI_OK) ? 1 : 0
		withUnsafePointer(to: &result) { ptr in
			call.callback?(call.context, ptr)
		}
	}
}

private extension DeveloperModeAndCaptureController {
	func releasePendingProvidersIfNeeded() {
		reset()
	}
}
