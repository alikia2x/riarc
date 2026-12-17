import AppKit
import Foundation

enum WorkspaceBrowserParityTests {
	static func runAll() {
		testEngineFirstTabAndSpaceSwitchAndThemeCache()
		testStopLoadingAndLoadProgressClamping()
		testAudioStateAndBackgroundMuteToggle()
		testFindInPageAndEscapeDismissal()
		testZoomStepsAndZoomEvents()
		testPermissionQueueTabSwitchAndSequentialMediaPrompts()
		testPrintAndDevToolsControls()
		testStageOverlayHitTestingPassThrough()
		testSwitchRollbackAndFailedDormantActivationCleanup()
		testFindBarRecoveryPrecedenceAndTabSwitchFocus()
		testNavigationPolicyResponses()
		testPermissionDismissCapabilityAndDenyFallback()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-parity-tests-\(UUID().uuidString)", isDirectory: true)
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

	// MARK: - 1. Engine-First Switch & Theme Cache

	static func testEngineFirstTabAndSpaceSwitchAndThemeCache() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var spaceA = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
		var spaceB = SpaceRecord(profileID: profile.id, name: "Play", theme: .sunset, sortOrder: 1)

		let tabA1 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab,
			title: "A1", currentURL: "https://a1.example/", sortOrder: 0
		)
		let tabA2 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab,
			title: "A2", currentURL: "https://a2.example/", sortOrder: 1
		)
		let tabB1 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceB.id, section: .today, kind: .tab,
			title: "B1", currentURL: "https://b1.example/", sortOrder: 0
		)
		spaceA.activeItemID = tabA1.id
		spaceB.activeItemID = tabB1.id

		let seed = try! WorkspaceStore(databaseURL: dbURL)
		try! seed.applyImport(
			profiles: [profile],
			spaces: [spaceA, spaceB],
			items: [tabA1, tabA2, tabB1],
			setActiveSpaceID: spaceA.id
		)
		seed.close()

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		let store = try! WorkspaceStore(databaseURL: dbURL)

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			// Instantiate tabA2 and tabB1 so all three tabs have live handles.
			coordinator.activateItem(tabA2.id)
			coordinator.switchToSpace(spaceB.id)
			coordinator.switchToSpace(spaceA.id)
			coordinator.activateItem(tabA1.id)

			let handleA1 = coordinator.liveHandle(for: tabA1.id)!
			let handleA2 = coordinator.liveHandle(for: tabA2.id)!
			let handleB1 = coordinator.liveHandle(for: tabB1.id)!

			// Verify same-space live tab switch: warm web-view pooling hides handleA1 without
			// detaching, zero synchronous SQLite writes block the switch frame, and flushing
			// persists activeItemID = tabA2 to SQLite.
			var timeline: [String] = []
			ParityMockSDK.onCall = { timeline.append("sdk:\($0)") }
			store.onWrite = { timeline.append("sqlite:\($0)") }
			let resolvedThemeA = BrowserAppearance.resolveTheme(spaceA.theme, effectiveAppearance: layout.effectiveAppearance)
			let resolvedThemeB = BrowserAppearance.resolveTheme(spaceB.theme, effectiveAppearance: layout.effectiveAppearance)
			let expectedColorsA = resolvedThemeA.gradientColors.map(\.cgColor)
			let expectedColorsB = resolvedThemeB.gradientColors.map(\.cgColor)

			coordinator.activateItem(tabA2.id)

			precondition(layout.activeTheme == spaceA.theme, "same-space switch must retain space A theme")
			precondition(
				!layout.themeGradientLayer.isHidden
					&& (layout.themeGradientLayer.colors as? [CGColor]) == expectedColorsA,
				"same-space switch must keep rendered window gradient colors for space A"
			)
			precondition(layout.presentation.hasActiveTab, "active live tab must keep presentation active")
			precondition(!layout.stage.webHostView.isHidden, "stage webHostView must stay visible")
			precondition(coordinator.activeItem?.id == tabA2.id, "active item must become tabA2")
			precondition(
				!timeline.contains(where: { $0.hasPrefix("sqlite:") }),
				"live tab switch must not block the interactive frame with synchronous SQLite writes: \(timeline)"
			)
			precondition(
				!timeline.contains("sdk:tab_detach(\(handleA1))"),
				"same-space live tab switch must keep handleA1 warm-pooled instead of calling tab_detach: \(timeline)"
			)
			precondition(coordinator.state.tabRuntime.isWarmPooled(handleA1), "outgoing live handle must enter warm pool")

			let expectedEngineOps = [
				"sdk:tab_attach(\(handleA2))",
				"sdk:tab_set_visible(\(handleA2),1)",
				"sdk:tab_focus(\(handleA2))",
				"sdk:tab_set_visible(\(handleA1),0)"
			]
			for op in expectedEngineOps {
				precondition(timeline.contains(op), "expected \(op) in timeline: \(timeline)")
			}

			coordinator.flushPendingActivationPersistence()
			precondition(
				try! store.loadSnapshot().spaces.first(where: { $0.id == spaceA.id })?.activeItemID == tabA2.id,
				"flushing pending activation state must persist activeItemID = tabA2 to SQLite"
			)

			// Verify cross-space live switch: warm web-view pooling keeps handleA2 attached-but-hidden,
			// avoids synchronous SQLite stalls during switch, and updates window theme to space B.
			timeline.removeAll()
			coordinator.switchToSpace(spaceB.id)

			precondition(
				layout.activeTheme == spaceB.theme,
				"switching to a space with a different theme must update activeTheme"
			)
			precondition(
				!layout.themeGradientLayer.isHidden
					&& (layout.themeGradientLayer.colors as? [CGColor]) == expectedColorsB
					&& expectedColorsA != expectedColorsB,
				"switching to space B must update rendered gradient colors on window"
			)
			precondition(coordinator.activeSpace?.id == spaceB.id && coordinator.activeItem?.id == tabB1.id)
			precondition(
				!timeline.contains(where: { $0.hasPrefix("sqlite:") }),
				"live space switch must not stall the interactive frame with synchronous SQLite writes: \(timeline)"
			)
			precondition(
				!timeline.contains("sdk:tab_detach(\(handleA2))"),
				"cross-space live switch must keep handleA2 warm-pooled instead of detaching: \(timeline)"
			)
			let expectedSpaceEngineOps = [
				"sdk:tab_attach(\(handleB1))",
				"sdk:tab_set_visible(\(handleB1),1)",
				"sdk:tab_focus(\(handleB1))",
				"sdk:tab_set_visible(\(handleA2),0)"
			]
			for op in expectedSpaceEngineOps {
				precondition(timeline.contains(op), "expected \(op) in space switch timeline: \(timeline)")
			}

			coordinator.flushPendingActivationPersistence()
			let persistedAfterSwitch = try! store.loadSnapshot()
			precondition(
				persistedAfterSwitch.activeSpaceID == spaceB.id
					&& persistedAfterSwitch.spaces.first(where: { $0.id == spaceB.id })?.activeItemID == tabB1.id,
				"flushing pending activation state must persist activeSpaceID = spaceB to SQLite"
			)
			precondition(timeline.contains("sqlite:setActiveSpace"), "flushing space switch must persist active space")

			ParityMockSDK.onCall = nil
			store.onWrite = nil
		}
	}

	// MARK: - 2. Stop & Load Progress

	static func testStopLoadingAndLoadProgressClamping() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Loading", currentURL: "https://loading.example/", sortOrder: 0
		)
		space.activeItemID = tab.id

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tab)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			let handle = coordinator.liveHandle(for: tab.id)!
			ParityMockSDK.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: handle, url: "https://loading.example/next")
			precondition(coordinator.runtimeState(for: tab.id)?.isLoading == true)

			ParityMockSDK.emitProgress(profile: profileHandle, tab: handle, progress: -0.5)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.0)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 0.0)

			ParityMockSDK.emitProgress(profile: profileHandle, tab: handle, progress: 0.42)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.42)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 0.42)

			ParityMockSDK.emitProgress(profile: profileHandle, tab: handle, progress: 1.8)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 1.0)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 1.0)

			ParityMockSDK.emitProgress(profile: profileHandle, tab: handle, progress: Double.nan)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.0)

			coordinator.perform(.stop())
			precondition(ParityMockSDK.stoppedTabs == [handle], "stop command must invoke tab_stop")

			ParityMockSDK.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: handle, url: "https://loading.example/next")
			precondition(coordinator.runtimeState(for: tab.id)?.isLoading == false)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.0)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 0.0)
		}
	}

	// MARK: - 3. Audio State & Mute Toggle

	static func testAudioStateAndBackgroundMuteToggle() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let fav = SidebarItemRecord(
			profileID: profile.id, spaceID: nil, section: .favorite, kind: .tab,
			title: "Music", anchorURL: "https://music.example/", sortOrder: 0
		)
		let foreground = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Docs", currentURL: "https://docs.example/", sortOrder: 0
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(fav)
		try! store.insertItem(foreground)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.activateItem(fav.id)
			let favHandle = coordinator.liveHandle(for: fav.id)!
			coordinator.activateItem(foreground.id)
			precondition(coordinator.activeItem?.id == foreground.id)

			ParityMockSDK.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: favHandle, booleanFlag: 1)
			precondition(coordinator.tabExemptions[fav.id]?.isPlayingAudio == true)
			precondition(coordinator.runtimeState(for: fav.id)?.isAudible == true)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isAudible == true)

			// Toggling mute on background favorite must not change activeItemID.
			coordinator.sidebarView.model.toggleMute(fav.id)
			precondition(coordinator.activeItem?.id == foreground.id, "toggling mute must not switch active tab")
			precondition(ParityMockSDK.mutedCalls.count == 1 && ParityMockSDK.mutedCalls[0] == (favHandle, true))
			precondition(coordinator.runtimeState(for: fav.id)?.isMuted == true)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isMuted == true)

			// Second toggle unmutes.
			coordinator.toggleMuteItem(fav.id)
			precondition(ParityMockSDK.mutedCalls.count == 2 && ParityMockSDK.mutedCalls[1] == (favHandle, false))
			precondition(coordinator.runtimeState(for: fav.id)?.isMuted == false)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isMuted == false)

			// Opt+Cmd+M is unassigned; toggleMuteTab remains accessible via audio button, context menu, and Tab menu.
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let fgHandle = coordinator.liveHandle(for: foreground.id)!
			precondition(BrowserCommand(event: makeKeyEvent("m", [.command, .option], 46)) == nil)
			_ = window.performKeyEquivalent(with: makeKeyEvent("m", [.command, .option], 46))
			precondition(ParityMockSDK.mutedCalls.count == 2)
			coordinator.perform(.toggleMuteTab)
			precondition(ParityMockSDK.mutedCalls.last?.0 == fgHandle && ParityMockSDK.mutedCalls.last?.1 == true)
		}
	}

	// MARK: - 4. Find in Page

	static func testFindInPageAndEscapeDismissal() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "A", currentURL: "https://a.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "B", currentURL: "https://b.example/", sortOrder: 1
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			// Cmd+F opens find bar.
			precondition(window.performKeyEquivalent(with: makeKeyEvent("f", .command, 3)))
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == true)
			precondition(coordinator.stageFindModel.isPresented)

			coordinator.findInActiveTab(query: "arc", forward: true, matchCase: false, findNext: false)
			precondition(ParityMockSDK.findCalls.last?.tab == handleA)
			precondition(ParityMockSDK.findCalls.last?.query == "arc")
			precondition(ParityMockSDK.findCalls.last?.forward == true)
			precondition(ParityMockSDK.findCalls.last?.findNext == false)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isSearching == true)

			ParityMockSDK.emitFindResult(profile: profileHandle, tab: handleA, requestID: 1, matches: 5, ordinal: 2, finalUpdate: true)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.numberOfMatches == 5)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.activeMatchOrdinal == 2)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isSearching == false)
			precondition(coordinator.stageFindModel.findState.activeMatchOrdinal == 2)

			// Cmd+G / Cmd+Shift+G advance find next / previous.
			precondition(window.performKeyEquivalent(with: makeKeyEvent("g", .command, 5)))
			precondition(ParityMockSDK.findCalls.last?.forward == true && ParityMockSDK.findCalls.last?.findNext == true)
			precondition(window.performKeyEquivalent(with: makeKeyEvent("G", [.command, .shift], 5)))
			precondition(ParityMockSDK.findCalls.last?.forward == false && ParityMockSDK.findCalls.last?.findNext == true)

			// Per-tab find bar visibility: switching to tabB hides find bar, switching back restores it.
			coordinator.activateItem(tabB.id)
			precondition(!coordinator.stageFindModel.isPresented)
			coordinator.activateItem(tabA.id)
			precondition(coordinator.stageFindModel.isPresented)

			// Esc dismisses find bar, calls tab_stop_find, and restores tab_focus.
			let focusCountBeforeEsc = ParityMockSDK.focusedTabs.count
			precondition(window.performKeyEquivalent(with: makeKeyEvent("\u{1B}", [], 53)))
			precondition(ParityMockSDK.stopFindCalls.count == 1 && ParityMockSDK.stopFindCalls[0] == (handleA, true))
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == false)
			precondition(!coordinator.stageFindModel.isPresented)
			precondition(ParityMockSDK.focusedTabs.count == focusCountBeforeEsc + 1 && ParityMockSDK.focusedTabs.last == handleA)
		}
	}

	// MARK: - 5. Zoom

	static func testZoomStepsAndZoomEvents() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Zoom", currentURL: "https://zoom.example/", sortOrder: 0
		)
		space.activeItemID = tab.id

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tab)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)
			let handle = coordinator.liveHandle(for: tab.id)!

			coordinator.zoomInActiveTab()
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.1)
			precondition(ParityMockSDK.zoomLevels[handle] == 1.1)

			precondition(window.performKeyEquivalent(with: makeKeyEvent("=", .command, 24)))
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.25)

			precondition(window.performKeyEquivalent(with: makeKeyEvent("-", .command, 27)))
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.1)

			coordinator.zoomOutActiveTab()
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.0)

			coordinator.zoomInActiveTab()
			coordinator.zoomInActiveTab()
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.25)
			precondition(window.performKeyEquivalent(with: makeKeyEvent("0", .command, 29)))
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.0)

			ParityMockSDK.emitZoomChanged(profile: profileHandle, tab: handle, factor: 1.75)
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.75)
			precondition(coordinator.sidebarView.model.snapshot.zoomFactor == 1.75)

			ParityMockSDK.emitZoomChanged(profile: profileHandle, tab: handle, factor: Double.nan)
			ParityMockSDK.emitZoomChanged(profile: profileHandle, tab: handle, factor: -1.0)
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.75, "invalid zoom events must be ignored")
		}
	}

	// MARK: - 6. Permissions

	static func testPermissionQueueTabSwitchAndSequentialMediaPrompts() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Meet", currentURL: "https://meet.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Other", currentURL: "https://other.example/", sortOrder: 1
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			// Emit sequential audio + video prompts triggered when audio is answered.
			ParityMockSDK.onPermissionRespond = { requestID, decision in
				if requestID == 7001 && decision == RI_PERMISSION_ALLOW_ONCE {
					ParityMockSDK.emitPermissionRequested(
						profile: profileHandle,
						tab: handleA,
						requestID: 7002,
						type: RI_PERMISSION_VIDEO_CAPTURE,
						origin: "https://meet.example/"
					)
				}
			}

			ParityMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: handleA,
				requestID: 7001,
				type: RI_PERMISSION_AUDIO_CAPTURE,
				origin: "https://meet.example/"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7001)
			precondition(coordinator.stagePermissionModel.prompt?.permissionType == Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue))

			// Switching to tabB hides the permission banner; switching back restores it.
			coordinator.activateItem(tabB.id)
			precondition(coordinator.stagePermissionModel.prompt == nil)
			coordinator.activateItem(tabA.id)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7001)

			// Respond Allow Once to audio -> pops 7001 and presents sequential video prompt 7002.
			coordinator.respondToPermission(requestID: 7001, decision: RI_PERMISSION_ALLOW_ONCE)
			precondition(ParityMockSDK.permissionResponses.count == 1 && ParityMockSDK.permissionResponses[0] == (7001, RI_PERMISSION_ALLOW_ONCE))
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7002)
			precondition(coordinator.stagePermissionModel.prompt?.permissionType == Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue))

			// Respond Always Allow to video -> pops 7002 and hides banner.
			coordinator.respondToPermission(requestID: 7002, decision: RI_PERMISSION_ALLOW_PERSISTENT)
			precondition(ParityMockSDK.permissionResponses.count == 2 && ParityMockSDK.permissionResponses[1] == (7002, RI_PERMISSION_ALLOW_PERSISTENT))
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Renderer crash auto-discards pending prompts.
			ParityMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: handleA,
				requestID: 7003,
				type: RI_PERMISSION_GEOLOCATION,
				origin: "https://meet.example/"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7003)
			ParityMockSDK.emit(RI_RENDERER_TERMINATED, profile: profileHandle, tab: handleA, code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			precondition(coordinator.runtimeState(for: tabA.id)?.pendingPermissions.isEmpty == true)
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Navigating clears stale pending permissions and hides the permission banner.
			coordinator.reloadItem(tabA.id, ignoreCache: false)
			let reloadedHandleA = coordinator.liveHandle(for: tabA.id)!
			ParityMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: reloadedHandleA,
				requestID: 7004,
				type: RI_PERMISSION_NOTIFICATIONS,
				origin: "https://meet.example/"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7004)
			ParityMockSDK.emit(
				RI_NAVIGATION_STARTED,
				profile: profileHandle,
				tab: reloadedHandleA,
				url: "https://other.example/page"
			)
			precondition(coordinator.runtimeState(for: tabA.id)?.pendingPermissions.isEmpty == true)
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Engine returning RI_INVALID_HANDLE for an already-cancelled prompt discards it cleanly.
			ParityMockSDK.emitPermissionRequested(
				profile: profileHandle,
				tab: reloadedHandleA,
				requestID: 7005,
				type: RI_PERMISSION_GEOLOCATION,
				origin: "https://other.example/page"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7005)
			ParityMockSDK.permissionRespondStatus = RI_INVALID_HANDLE
			coordinator.respondToPermission(requestID: 7005, decision: RI_PERMISSION_ALLOW_ONCE)
			ParityMockSDK.permissionRespondStatus = RI_OK
			precondition(coordinator.runtimeState(for: tabA.id)?.pendingPermissions.isEmpty == true)
			precondition(coordinator.stagePermissionModel.prompt == nil)
		}
	}

	// MARK: - 7. Print & DevTools

	static func testPrintAndDevToolsControls() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Inspect", currentURL: "https://inspect.example/", sortOrder: 0
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tab)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.activateItem(tab.id)
			let handle = coordinator.liveHandle(for: tab.id)!

			precondition(window.performKeyEquivalent(with: makeKeyEvent("p", .command, 35)))
			precondition(ParityMockSDK.editCommands.count == 1 && ParityMockSDK.editCommands[0] == (handle, "Print"))

			precondition(window.performKeyEquivalent(with: makeKeyEvent("i", [.command, .option], 34)))
			precondition(ParityMockSDK.devToolsShown.count == 1 && ParityMockSDK.devToolsShown[0] == (handle, 1))
			precondition(coordinator.isDevToolsOpen(for: handle))

			precondition(window.performKeyEquivalent(with: makeKeyEvent("i", [.command, .option], 34)))
			precondition(ParityMockSDK.devToolsClosed == [handle])
			precondition(!coordinator.isDevToolsOpen(for: handle))

			coordinator.inspectElementInActiveTab(x: 42, y: 84)
			precondition(ParityMockSDK.inspectedPoints.count == 1 && ParityMockSDK.inspectedPoints[0] == (handle, 42, 84))
			precondition(coordinator.isDevToolsOpen(for: handle))
			coordinator.toggleDevToolsForActiveTab()
			precondition(ParityMockSDK.devToolsClosed == [handle, handle])

			// Context menu Inspect and SDK DevTools close lifecycle events refresh menu state via tab_is_devtools_open.
			let previousMainMenu = NSApp.mainMenu
			defer { NSApp.mainMenu = previousMainMenu }
			MainMenuController.install(with: coordinator)
			let toggleDevToolsItem = NSApp.mainMenu!.items
				.compactMap(\.submenu)
				.flatMap { menu -> [NSMenuItem] in
					menu.items + menu.items.compactMap(\.submenu).flatMap(\.items)
				}
				.first { ($0.representedObject as? BrowserCommand) == .toggleDevTools }!

			coordinator.executeContextMenuAction(
				tabHandle: handle,
				requestID: 901,
				action: RI_CONTEXT_ACTION_INSPECT
			)
			precondition(ParityMockSDK.contextMenuExecutions.last.map { $0 == (handle, 901, RI_CONTEXT_ACTION_INSPECT) } == true)
			precondition(coordinator.isDevToolsOpen(for: handle))
			precondition(toggleDevToolsItem.state == .on, "Toggle Developer Tools menu item must reflect open DevTools state")

			// Simulate user closing the DevToolsWindow via its close button (SDK emits RI_DEVTOOLS_STATE_CHANGED false).
			ParityMockSDK.simulateDevToolsClosed(profile: profileHandle, tab: handle)
			precondition(!coordinator.isDevToolsOpen(for: handle), "isDevToolsOpen must reflect tab_is_devtools_open == 0 after close")
			precondition(toggleDevToolsItem.state == .off, "SDK DevTools close event must update menu item state to .off")
			precondition(coordinator.validateMenuItem(toggleDevToolsItem) && toggleDevToolsItem.state == .off)

			// Re-toggling after manual DevTools close opens DevTools again rather than calling tab_close_devtools.
			let closedCountBeforeReopen = ParityMockSDK.devToolsClosed.count
			coordinator.toggleDevToolsForActiveTab()
			precondition(ParityMockSDK.devToolsClosed.count == closedCountBeforeReopen)
			precondition(coordinator.isDevToolsOpen(for: handle))
			ParityMockSDK.simulateDevToolsClosed(profile: profileHandle, tab: handle)
			precondition(!coordinator.isDevToolsOpen(for: handle))
		}
	}

	// MARK: - 8. Stage Overlay Hit-Testing Pass-Through

	static func testStageOverlayHitTestingPassThrough() {
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		stage.layoutSubtreeIfNeeded()

		let webCenterPoint = NSPoint(x: 300, y: 300)
		precondition(stage.overlayHostView.hitTest(webCenterPoint) == nil,
		             "hidden overlay host must return nil from hitTest")
		precondition(stage.hitTest(webCenterPoint) === stage.webHostView,
		             "stage hitTest with no overlays must hit webHostView")

		stage.setFindState(TabFindState(isVisible: true, query: "hello", matchCase: false, numberOfMatches: 1, activeMatchOrdinal: 1))
		stage.layoutSubtreeIfNeeded()

		let findPoint = NSPoint(x: stage.bounds.maxX - 60, y: stage.bounds.maxY - 30)
		let findHit = stage.hitTest(findPoint)
		precondition(findHit != nil && findHit!.isDescendant(of: stage.overlayHostView),
		             "click inside visible Find Bar must hit overlayHostView")
		precondition(stage.hitTest(webCenterPoint) === stage.webHostView,
		             "click outside visible Find Bar must pass through to webHostView")

		stage.setFindState(TabFindState())
		let notifPrompt = PendingPermissionPrompt(
			requestID: 42,
			tabHandle: 2,
			permissionType: Int32(RI_PERMISSION_NOTIFICATIONS.rawValue),
			origin: "https://davidwalsh.name/"
		)
		precondition(
			StagePermissionBannerModel.promptQuestion(for: notifPrompt) == "Allow davidwalsh.name to send you notifications?",
			"permission popover question must match Arc phrasing"
		)
		let audioPrompt = PendingPermissionPrompt(
			requestID: 43,
			tabHandle: 2,
			permissionType: Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue),
			origin: "https://meet.example/"
		)
		precondition(
			StagePermissionBannerModel.promptQuestion(for: audioPrompt) == "Allow meet.example to use your microphone?"
		)
		let videoPrompt = PendingPermissionPrompt(
			requestID: 44,
			tabHandle: 2,
			permissionType: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue),
			origin: "https://meet.example/"
		)
		precondition(
			StagePermissionBannerModel.promptQuestion(for: videoPrompt) == "Allow meet.example to use your camera?"
		)
		let geoPrompt = PendingPermissionPrompt(
			requestID: 45,
			tabHandle: 2,
			permissionType: Int32(RI_PERMISSION_GEOLOCATION.rawValue),
			origin: "https://maps.example/"
		)
		precondition(
			StagePermissionBannerModel.promptQuestion(for: geoPrompt) == "Allow maps.example to use your location?"
		)

		stage.setPermissionPrompt(audioPrompt)
		stage.layoutSubtreeIfNeeded()
		precondition(stage.permissionModel.prompt == audioPrompt)
		precondition(stage.overlayHostView.isHidden,
		             "anchored permission popover must not mount a blocking floating banner inside overlayHostView")
		precondition(stage.hitTest(webCenterPoint) === stage.webHostView,
		             "click over stage when only anchored permission popover is pending must pass through to webHostView")

		// Anchored permission popover resolves Site Controls anchor in sidebar vs split pane vs collapsed fallback.
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		container.layoutSubtreeIfNeeded()
		let fakeSidebarAnchor = NSView(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
		container.sidebar.addSubview(fakeSidebarAnchor)
		container.sidebar.model.siteControlsAnchorView = fakeSidebarAnchor
		let singleAnchor = container.resolvePermissionPopoverAnchor()
		precondition(singleAnchor.view === fakeSidebarAnchor,
		             "single-tab mode with visible sidebar must anchor permission popover to sidebar Site Controls")

		// Split View anchors to the requesting pane's Site Controls icon.
		let paneA = UUID()
		let paneB = UUID()
		container.stage.setSplitPanes(
			[
				StagePaneDescriptor(itemID: paneA, title: "Left", urlString: "https://left.example/", isFocused: true),
				StagePaneDescriptor(itemID: paneB, title: "Right", urlString: "https://right.example/", isFocused: false),
			],
			ratios: [0.5, 0.5],
			orientation: .horizontal,
			theme: .default
		)
		container.layoutSubtreeIfNeeded()
		let fakePaneBAnchor = NSView(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
		container.stage.paneView(for: paneB)!.addSubview(fakePaneBAnchor)
		container.stage.paneView(for: paneB)!.headerModel.siteControlsAnchorView = fakePaneBAnchor
		container.stage.setPermissionPrompt(notifPrompt, requestingItemID: paneB)
		precondition(container.stage.paneView(for: paneB)!.headerModel.showsSiteControlsButton,
		             "requesting split pane must expose Site Controls anchor even while unfocused")
		let splitAnchor = container.resolvePermissionPopoverAnchor(requestingItemID: paneB)
		precondition(splitAnchor.view === fakePaneBAnchor,
		             "Split View permission popover must anchor under the requesting pane's Site Controls icon")
		precondition(
			StagePermissionPopoverController.preferredEdgeBelow(for: fakeSidebarAnchor) == .minY,
			"non-flipped AppKit anchor must open popover below on .minY"
		)

		// Peek permission prompt over Split View must anchor to the Peek sheet, NOT a background split pane.
		container.stage.setPeekPresented(
			true,
			url: "https://peek.example/",
			title: "Peek Site",
			isLoading: false,
			loadProgress: 1.0,
			canGoBack: false,
			canGoForward: false,
			favicon: nil,
			canOpenInSplit: true
		)
		container.layoutSubtreeIfNeeded()
		let peekAnchor = container.resolvePermissionPopoverAnchor(requestingItemID: nil)
		precondition(peekAnchor.view === container.stage.peekContainerView.cardClipView,
		             "Peek permission prompt over Split View must anchor to Peek cardClipView, not a background split pane")
		container.stage.setPeekPresented(false)

		// Window-scoped key handling, adaptive Light/Dark appearance, and zero-thrash split repositioning.
		let offscreenHostWindow = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 480),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let hostContainer = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
		let anchorButton = NSView(frame: NSRect(x: 200, y: 420, width: 24, height: 22))
		hostContainer.addSubview(anchorButton)
		offscreenHostWindow.contentView = hostContainer
		offscreenHostWindow.orderBack(nil)
		defer { offscreenHostWindow.orderOut(nil) }

		let permModel = StagePermissionBannerModel()
		permModel.prompt = notifPrompt
		var capturedDecisions: [(UInt64, ri_permission_decision)] = []
		permModel.onRespond = { reqID, decision in
			capturedDecisions.append((reqID, decision))
		}
		let popoverController = StagePermissionPopoverController()
		defer { popoverController.dismiss() }

		popoverController.sync(
			prompt: notifPrompt,
			model: permModel,
			anchorView: anchorButton,
			anchorRect: NSRect(x: 0, y: 0, width: 24, height: 22)
		)
		precondition(popoverController.isPopoverShown, "permission popover must open on visible offscreen window")
		precondition(popoverController.popoverAppearance == nil,
		             "permission popover must adapt to system Light/Dark appearance instead of hardcoded .darkAqua")
		precondition(popoverController.showCount == 1)

		// Repositioning on the same anchor view (e.g. split divider drag / resize) must NOT close/reopen the popover.
		popoverController.sync(
			prompt: notifPrompt,
			model: permModel,
			anchorView: anchorButton,
			anchorRect: NSRect(x: 4, y: 0, width: 24, height: 22)
		)
		precondition(popoverController.isPopoverShown && popoverController.showCount == 1,
		             "repositioning permission popover on same anchor must update positioningRect without close/reopen thrash")

		// Key events targeting the main browser window (e.g. Chromium web inputs) must NOT be intercepted!
		let mainWindowReturn = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: offscreenHostWindow.windowNumber,
			context: nil,
			characters: "\r",
			charactersIgnoringModifiers: "\r",
			isARepeat: false,
			keyCode: 36
		)!
		precondition(popoverController.handleKeyEvent(mainWindowReturn) === mainWindowReturn,
		             "Return key in main browser window must pass through untouched to Chromium")
		precondition(capturedDecisions.isEmpty, "main window Return must not respond to permission popover")

		let mainWindowTab = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: offscreenHostWindow.windowNumber,
			context: nil,
			characters: "\t",
			charactersIgnoringModifiers: "\t",
			isARepeat: false,
			keyCode: 48
		)!
		precondition(popoverController.handleKeyEvent(mainWindowTab) === mainWindowTab,
		             "Tab key in main browser window must pass through untouched")
		precondition(permModel.focusedButton == .notNow)

		// Key events targeting the popover's own window ARE handled.
		if let popWin = popoverController.popoverWindow {
			let popTab = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [],
				timestamp: 0,
				windowNumber: popWin.windowNumber,
				context: nil,
				characters: "\t",
				charactersIgnoringModifiers: "\t",
				isARepeat: false,
				keyCode: 48
			)!
			precondition(popoverController.handleKeyEvent(popTab) == nil,
			             "Tab key inside popover window must toggle focused button")
			precondition(permModel.focusedButton == .allow)

			let popReturn = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [],
				timestamp: 0,
				windowNumber: popWin.windowNumber,
				context: nil,
				characters: "\r",
				charactersIgnoringModifiers: "\r",
				isARepeat: false,
				keyCode: 36
			)!
			precondition(popoverController.handleKeyEvent(popReturn) == nil,
			             "Return key inside popover window must submit focused button")
			precondition(capturedDecisions.count == 1 && capturedDecisions[0].1 == RI_PERMISSION_ALLOW_PERSISTENT)
		}

		// Recovery overlay + Find Bar hitTest precedence inside overlayHostView.
		stage.setRecoveryState(.crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
		stage.layoutSubtreeIfNeeded()

		let recoveryHit = stage.hitTest(webCenterPoint)
		precondition(recoveryHit != nil && recoveryHit!.isDescendant(of: stage.overlayHostView),
		             "recovery overlay must capture clicks outside interactive cards")

		stage.setFindState(TabFindState(isVisible: true, query: "hello", matchCase: false, numberOfMatches: 1, activeMatchOrdinal: 1))
		stage.layoutSubtreeIfNeeded()

		let frontFindHit = stage.hitTest(findPoint)
		precondition(frontFindHit != nil && frontFindHit!.isDescendant(of: stage.overlayHostView) && !frontFindHit!.isDescendant(of: recoveryHit!),
		             "find bar must take hitTest precedence over recovery overlay")
	}

	// MARK: - 9. Switch Rollback & Dormant Activation Failure Cleanup

	static func testSwitchRollbackAndFailedDormantActivationCleanup() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var spaceA = SpaceRecord(profileID: profile.id, name: "Space A", sortOrder: 0)
		var spaceB = SpaceRecord(profileID: profile.id, name: "Space B", sortOrder: 1)

		let tabA1 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab,
			title: "A1", currentURL: "https://a1.example/", sortOrder: 0
		)
		let tabA2 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab,
			title: "A2", currentURL: "https://a2.example/", sortOrder: 1
		)
		let dormantTab = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .pinned, kind: .tab,
			title: "Dormant", anchorURL: "https://dormant.example/", sortOrder: 0
		)
		let tabB1 = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceB.id, section: .today, kind: .tab,
			title: "B1", currentURL: "https://b1.example/", sortOrder: 0
		)
		spaceA.activeItemID = tabA1.id
		spaceB.activeItemID = tabB1.id

		let db1URL = tempDir.appendingPathComponent("workspace1.sqlite")
		let seed1 = try! WorkspaceStore(databaseURL: db1URL)
		try! seed1.applyImport(
			profiles: [profile],
			spaces: [spaceA, spaceB],
			items: [tabA1, tabA2, dormantTab, tabB1],
			setActiveSpaceID: spaceA.id
		)
		seed1.close()

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		let store1 = try! WorkspaceStore(databaseURL: db1URL)
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store1, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.activateItem(tabA2.id)
			coordinator.switchToSpace(spaceB.id)
			coordinator.switchToSpace(spaceA.id)
			coordinator.activateItem(tabA1.id)

			let handleA1 = coordinator.liveHandle(for: tabA1.id)!
			let handleA2 = coordinator.liveHandle(for: tabA2.id)!
			let handleB1 = coordinator.liveHandle(for: tabB1.id)!
			precondition(ParityMockSDK.attachedHandle == handleA1)

			// 1) Dormant tab activation failure must detach previous handle so stale content is not left on stage.
			var timeline: [String] = []
			ParityMockSDK.onCall = { timeline.append($0) }
			ParityMockSDK.tabCreateStatus = RI_FAILED
			coordinator.activateItem(dormantTab.id)
			ParityMockSDK.tabCreateStatus = RI_OK

			precondition(coordinator.activeItem?.id == dormantTab.id)
			precondition(coordinator.liveHandle(for: dormantTab.id) == nil)
			precondition(ParityMockSDK.attachedHandle == nil,
			             "failed dormant instantiation must detach previous handle from stage")
			precondition(timeline.contains("tab_set_visible(\(handleA1),0)"))
			precondition(timeline.contains("tab_detach(\(handleA1))"))

			// Re-attach tabA1 and verify debounced persistence handles closed store gracefully on flush.
			coordinator.activateItem(tabA1.id)
			precondition(ParityMockSDK.attachedHandle == handleA1)
			timeline.removeAll()
			store1.close()
			coordinator.activateItem(tabA2.id)
			precondition(coordinator.activeItem?.id == tabA2.id,
			             "optimistic live tab switch must remain responsive even if background SQLite store is unavailable")
			precondition(ParityMockSDK.attachedHandle == handleA2)
			coordinator.flushPendingActivationPersistence()
			precondition(!coordinator.pendingActivationPersistence.isEmpty,
			             "failed debounced flush must retain pending coalesced activation updates instead of dropping them")
			precondition(coordinator.pendingActivationPersistence.activeItemIDBySpaceID[spaceA.id] == tabA2.id,
			             "retained activation batch must preserve pending active item for Space A")
			_ = handleB1
		}

		// 2) Cross-space switch remains responsive optimistically and handles closed store cleanly on flush.
		let db2URL = tempDir.appendingPathComponent("workspace2.sqlite")
		let seed2 = try! WorkspaceStore(databaseURL: db2URL)
		try! seed2.applyImport(
			profiles: [profile],
			spaces: [spaceA, spaceB],
			items: [tabA1, tabB1],
			setActiveSpaceID: spaceA.id
		)
		seed2.close()

		ParityMockSDK.reset()
		let store2 = try! WorkspaceStore(databaseURL: db2URL)
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store2, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.switchToSpace(spaceB.id)
			coordinator.switchToSpace(spaceA.id)
			let handleA1 = coordinator.liveHandle(for: tabA1.id)!
			let handleB1 = coordinator.liveHandle(for: tabB1.id)!
			precondition(ParityMockSDK.attachedHandle == handleA1)

			store2.close()
			coordinator.switchToSpace(spaceB.id)
			precondition(coordinator.activeSpace?.id == spaceB.id)
			precondition(ParityMockSDK.attachedHandle == handleB1)
			coordinator.flushPendingActivationPersistence()
			precondition(!coordinator.pendingActivationPersistence.isEmpty,
			             "failed cross-space activation flush must retain pending activeSpaceID")
			precondition(coordinator.pendingActivationPersistence.activeSpaceID == spaceB.id)
		}
	}

	// MARK: - 10. Find Bar Crash Precedence & Focus Preservation Across Tab Switches

	static func testFindBarRecoveryPrecedenceAndTabSwitchFocus() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "A", currentURL: "https://a.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "B", currentURL: "https://b.example/", sortOrder: 1
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)

			let previousMainMenu = NSApp.mainMenu
			defer { NSApp.mainMenu = previousMainMenu }
			MainMenuController.install(with: coordinator)
			let findMenuItem = NSApp.mainMenu!.items
				.compactMap(\.submenu)
				.flatMap { menu -> [NSMenuItem] in
					menu.items + menu.items.compactMap(\.submenu).flatMap(\.items)
				}
				.first { ($0.representedObject as? BrowserCommand) == .find }!

			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			final class FocusableWebStubView: NSView {
				override var acceptsFirstResponder: Bool { true }
			}
			let webStub = FocusableWebStubView(frame: coordinator.stageView.webHostView.bounds)
			coordinator.stageView.webHostView.addSubview(webStub)

			// Open Find Bar on tabA, then simulate user clicking back into the web view.
			coordinator.openFindBar()
			coordinator.stageView.layoutSubtreeIfNeeded()
			_ = RunLoop.main.run(mode: .default, before: .distantPast)
			precondition(coordinator.stageFindModel.isPresented)
			precondition(!coordinator.stageFindModel.pendingFocusRequest)

			precondition(window.makeFirstResponder(webStub))
			precondition(window.firstResponder === webStub)

			// Switching to tabB and back to tabA must restore Find Bar visibility without stealing focus.
			coordinator.activateItem(tabB.id)
			precondition(!coordinator.stageFindModel.isPresented)
			precondition(!coordinator.stageFindModel.pendingFocusRequest)

			coordinator.activateItem(tabA.id)
			coordinator.stageView.layoutSubtreeIfNeeded()
			_ = RunLoop.main.run(mode: .default, before: .distantPast)
			precondition(coordinator.stageFindModel.isPresented)
			precondition(!coordinator.stageFindModel.pendingFocusRequest)
			precondition(window.firstResponder === webStub,
			             "switching back to a tab with an already-open Find Bar must not steal first responder from the web view")

			// Crashing tabA dismisses Find Bar and disables .find command / openFindBar().
			precondition(coordinator.validateMenuItem(findMenuItem))
			ParityMockSDK.emit(RI_RENDERER_TERMINATED, profile: profileHandle, tab: handleA, code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			precondition(coordinator.recoveryState(for: tabA.id) != .healthy)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == false)
			precondition(!coordinator.stageFindModel.isPresented)
			precondition(!coordinator.validateMenuItem(findMenuItem),
			             "find menu item must be disabled when active tab is crashed")
			coordinator.openFindBar()
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == false)
			precondition(!coordinator.stageFindModel.isPresented)
		}
	}

	// MARK: - 11. Navigation Policy Responses

	static func testNavigationPolicyResponses() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Page", currentURL: "https://example.com/", sortOrder: 0
		)
		space.activeItemID = tab.id

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tab)
		try! store.setActiveSpace(id: space.id)

		ParityMockSDK.reset()
		var api = ParityMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			ParityMockSDK.emitProfileReady(profile: profileHandle)
			let handle = coordinator.liveHandle(for: tab.id)!

			ParityMockSDK.emitNavigationPolicyRequest(
				profile: profileHandle,
				tab: handle,
				requestID: 501,
				url: "https://example.com/next"
			)
			ParityMockSDK.emitNavigationPolicyRequest(
				profile: profileHandle,
				tab: 9999,
				requestID: 502,
				url: "https://unknown.example/"
			)
			coordinator.closeItem(tab.id)
			ParityMockSDK.emitNavigationPolicyRequest(
				profile: profileHandle,
				tab: handle,
				requestID: 503,
				url: "https://example.com/after-close"
			)

			precondition(ParityMockSDK.navigationPolicyResponses.count == 3)
			precondition(
				ParityMockSDK.navigationPolicyResponses[0] == (501, RI_NAV_DECISION_ALLOW),
				"active known tab navigation policy must respond RI_NAV_DECISION_ALLOW"
			)
			precondition(
				ParityMockSDK.navigationPolicyResponses[1] == (502, RI_NAV_DECISION_CANCEL),
				"unknown tab navigation policy must respond RI_NAV_DECISION_CANCEL"
			)
			precondition(
				ParityMockSDK.navigationPolicyResponses[2] == (503, RI_NAV_DECISION_CANCEL),
				"closed tab navigation policy must respond RI_NAV_DECISION_CANCEL"
			)
		}
	}

	static func testPermissionDismissCapabilityAndDenyFallback() {
		func runScenario(capabilities: UInt64, expectedNotNowDecision: ri_permission_decision) {
			let tempDir = makeTempDir()
			defer { try? FileManager.default.removeItem(at: tempDir) }

			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
			let tab = SidebarItemRecord(
				profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
				title: "Permissions", currentURL: "https://perm.example/", sortOrder: 0
			)
			let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
			try! store.createProfile(profile)
			try! store.createSpace(space)
			try! store.insertItem(tab)
			try! store.setActiveSpace(id: space.id)

			ParityMockSDK.reset()
			ParityMockSDK.reportedCapabilities = capabilities
			var api = ParityMockSDK.makeAPI()
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				ParityMockSDK.emitProfileReady(profile: profileHandle)
				coordinator.activateItem(tab.id)
				let handle = coordinator.liveHandle(for: tab.id)!

				let supportsDismiss = (capabilities & UInt64(RI_CAP_PERMISSION_DISMISS)) != 0
				precondition(coordinator.hasPermissionDismissAPI == supportsDismiss)

				ParityMockSDK.emitPermissionRequested(
					profile: profileHandle,
					tab: handle,
					requestID: 8101,
					type: RI_PERMISSION_NOTIFICATIONS,
					origin: "https://perm.example/"
				)
				precondition(coordinator.stagePermissionModel.prompt?.requestID == 8101)

				// "Not Now" invokes RI_PERMISSION_DISMISS when capability is present,
				// falling back to RI_PERMISSION_DENY only when the capability bit is absent.
				coordinator.stagePermissionModel.respondNotNow(for: 8101)
				precondition(
					ParityMockSDK.permissionResponses.count == 1
						&& ParityMockSDK.permissionResponses[0] == (8101, expectedNotNowDecision),
					"Not Now must send \(expectedNotNowDecision.rawValue), got \(ParityMockSDK.permissionResponses)"
				)
				precondition(coordinator.stagePermissionModel.prompt == nil)

				// "Allow" always invokes RI_PERMISSION_ALLOW_PERSISTENT.
				ParityMockSDK.emitPermissionRequested(
					profile: profileHandle,
					tab: handle,
					requestID: 8102,
					type: RI_PERMISSION_GEOLOCATION,
					origin: "https://perm.example/"
				)
				coordinator.stagePermissionModel.respondAllow(for: 8102)
				precondition(
					ParityMockSDK.permissionResponses.count == 2
						&& ParityMockSDK.permissionResponses[1] == (8102, RI_PERMISSION_ALLOW_PERSISTENT)
				)
			}
		}

		runScenario(
			capabilities: UInt64(RI_CAP_FAVICON | RI_CAP_PERMISSION_DISMISS),
			expectedNotNowDecision: RI_PERMISSION_DISMISS
		)
		runScenario(
			capabilities: UInt64(RI_CAP_FAVICON),
			expectedNotNowDecision: RI_PERMISSION_DENY
		)
	}
}

private enum ParityMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 10
	static var liveTabs: Set<ri_handle> = []
	static var attachedHandle: ri_handle?
	static var focusedTabs: [ri_handle] = []
	static var stoppedTabs: [ri_handle] = []
	static var mutedTabs: [ri_handle: Bool] = [:]
	static var mutedCalls: [(ri_handle, Bool)] = []
	static var findCalls: [(tab: ri_handle, query: String, forward: Bool, matchCase: Bool, findNext: Bool)] = []
	static var stopFindCalls: [(ri_handle, Bool)] = []
	static var zoomLevels: [ri_handle: Double] = [:]
	static var permissionResponses: [(UInt64, ri_permission_decision)] = []
	static var navigationPolicyResponses: [(UInt64, ri_navigation_policy_decision)] = []
	static var editCommands: [(ri_handle, String)] = []
	static var devToolsShown: [(ri_handle, Int32)] = []
	static var devToolsClosed: [ri_handle] = []
	static var devToolsOpenTabSet: Set<ri_handle> = []
	static var inspectedPoints: [(ri_handle, Int32, Int32)] = []
	static var permissionRespondStatus: ri_status = RI_OK
	static var tabCreateStatus: ri_status = RI_OK
	static var contextMenuExecutions: [(ri_handle, UInt64, ri_context_menu_action)] = []
	static var onCall: ((String) -> Void)?
	static var onPermissionRespond: ((UInt64, ri_permission_decision) -> Void)?
	static var reportedCapabilities: UInt64? = nil

	static func simulateDevToolsClosed(profile: ri_handle, tab: ri_handle) {
		devToolsOpenTabSet.remove(tab)
		emit(RI_DEVTOOLS_STATE_CHANGED, profile: profile, tab: tab, booleanFlag: 0)
	}

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 10
		liveTabs.removeAll()
		attachedHandle = nil
		focusedTabs.removeAll()
		stoppedTabs.removeAll()
		mutedTabs.removeAll()
		mutedCalls.removeAll()
		findCalls.removeAll()
		stopFindCalls.removeAll()
		zoomLevels.removeAll()
		permissionResponses.removeAll()
		navigationPolicyResponses.removeAll()
		editCommands.removeAll()
		devToolsShown.removeAll()
		devToolsClosed.removeAll()
		devToolsOpenTabSet.removeAll()
		inspectedPoints.removeAll()
		permissionRespondStatus = RI_OK
		tabCreateStatus = RI_OK
		contextMenuExecutions.removeAll()
		onCall = nil
		onPermissionRespond = nil
		reportedCapabilities = nil
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emit(
		_ type: ri_event_type,
		profile: ri_handle,
		tab: ri_handle,
		code: Int32 = 0,
		booleanFlag: Int32 = 0,
		url: String? = nil
	) {
		let send: (UnsafePointer<CChar>?) -> Void = { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = type
			event.profile = profile
			event.tab = tab
			event.code = code
			event.boolean_flag = booleanFlag
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
		if let url {
			url.withCString { send($0) }
		} else {
			send(nil)
		}
	}

	static func emitProgress(profile: ri_handle, tab: ri_handle, progress: Double) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_LOAD_PROGRESS_CHANGED
		event.profile = profile
		event.tab = tab
		event.progress = progress
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitZoomChanged(profile: ri_handle, tab: ri_handle, factor: Double) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_ZOOM_CHANGED
		event.profile = profile
		event.tab = tab
		event.progress = factor
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitFindResult(
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		matches: Int32,
		ordinal: Int32,
		finalUpdate: Bool
	) {
		var data = ri_find_data(
			request_id: requestID,
			number_of_matches: matches,
			active_match_ordinal: ordinal,
			final_update: finalUpdate ? 1 : 0
		)
		withUnsafePointer(to: &data) { dataPtr in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_FIND_RESULT
			event.profile = profile
			event.tab = tab
			event.request_id = requestID
			event.find_result = dataPtr
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitNavigationPolicyRequest(
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		url: String
	) {
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAVIGATION_POLICY_REQUESTED
			event.profile = profile
			event.tab = tab
			event.request_id = requestID
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitPermissionRequested(
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		type: ri_permission_type,
		origin: String
	) {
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

		if ParityMockSDK.reportedCapabilities != nil {
			api.get_info = { outInfo in
				guard let outInfo, Int(outInfo.pointee.struct_size) >= MemoryLayout<ri_sdk_info>.size else {
					return RI_INVALID_ARGUMENT
				}
				outInfo.pointee.api_version = RI_API_VERSION_2
				outInfo.pointee.capabilities = ParityMockSDK.reportedCapabilities ?? 0
				return RI_OK
			}
		}

		api.set_event_callback = { cb, ctx in
			ParityMockSDK.callback = cb
			ParityMockSDK.context = ctx
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = ParityMockSDK.nextHandle
			ParityMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = ParityMockSDK.nextHandle
			ParityMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = ParityMockSDK.nextHandle
			ParityMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }

		api.tab_create = { _, _, outTab in
			guard ParityMockSDK.tabCreateStatus == RI_OK else {
				outTab?.pointee = 0
				return ParityMockSDK.tabCreateStatus
			}
			let handle = ParityMockSDK.nextHandle
			ParityMockSDK.nextHandle += 1
			ParityMockSDK.liveTabs.insert(handle)
			ParityMockSDK.zoomLevels[handle] = 1.0
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			ParityMockSDK.liveTabs.remove(handle)
			if ParityMockSDK.attachedHandle == handle { ParityMockSDK.attachedHandle = nil }
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			ParityMockSDK.attachedHandle = handle
			ParityMockSDK.onCall?("tab_attach(\(handle))")
			return RI_OK
		}
		api.tab_detach = { handle in
			if ParityMockSDK.attachedHandle == handle { ParityMockSDK.attachedHandle = nil }
			ParityMockSDK.onCall?("tab_detach(\(handle))")
			return RI_OK
		}
		api.tab_set_visible = { handle, visible in
			ParityMockSDK.onCall?("tab_set_visible(\(handle),\(visible))")
			return RI_OK
		}
		api.tab_focus = { handle in
			ParityMockSDK.focusedTabs.append(handle)
			ParityMockSDK.onCall?("tab_focus(\(handle))")
			return RI_OK
		}
		api.tab_stop = { handle in
			ParityMockSDK.stoppedTabs.append(handle)
			return RI_OK
		}
		api.tab_set_muted = { handle, muted in
			let isMuted = muted != 0
			ParityMockSDK.mutedTabs[handle] = isMuted
			ParityMockSDK.mutedCalls.append((handle, isMuted))
			return RI_OK
		}
		api.tab_is_muted = { handle, outMuted in
			outMuted?.pointee = (ParityMockSDK.mutedTabs[handle] == true) ? 1 : 0
			return RI_OK
		}
		api.tab_find = { handle, queryPtr, forward, matchCase, findNext in
			let query = queryPtr.map { String(cString: $0) } ?? ""
			ParityMockSDK.findCalls.append((handle, query, forward != 0, matchCase != 0, findNext != 0))
			return RI_OK
		}
		api.tab_stop_find = { handle, clear in
			ParityMockSDK.stopFindCalls.append((handle, clear != 0))
			return RI_OK
		}
		api.tab_set_zoom = { handle, factor in
			ParityMockSDK.zoomLevels[handle] = factor
			return RI_OK
		}
		api.tab_get_zoom = { handle, outFactor in
			outFactor?.pointee = ParityMockSDK.zoomLevels[handle] ?? 1.0
			return RI_OK
		}
		api.tab_respond_permission = { requestID, decision in
			ParityMockSDK.permissionResponses.append((requestID, decision))
			ParityMockSDK.onPermissionRespond?(requestID, decision)
			return ParityMockSDK.permissionRespondStatus
		}
		api.tab_respond_navigation_policy = { requestID, decision in
			ParityMockSDK.navigationPolicyResponses.append((requestID, decision))
			return RI_OK
		}
		api.tab_execute_edit_command = { handle, cmdPtr in
			let cmd = cmdPtr.map { String(cString: $0) } ?? ""
			ParityMockSDK.editCommands.append((handle, cmd))
			return RI_OK
		}
		api.tab_show_devtools = { handle, detached in
			ParityMockSDK.devToolsShown.append((handle, detached))
			ParityMockSDK.devToolsOpenTabSet.insert(handle)
			ParityMockSDK.emit(RI_DEVTOOLS_STATE_CHANGED, profile: 1, tab: handle, booleanFlag: 1)
			return RI_OK
		}
		api.tab_close_devtools = { handle in
			ParityMockSDK.devToolsClosed.append(handle)
			ParityMockSDK.devToolsOpenTabSet.remove(handle)
			ParityMockSDK.emit(RI_DEVTOOLS_STATE_CHANGED, profile: 1, tab: handle, booleanFlag: 0)
			return RI_OK
		}
		api.tab_inspect_element_at = { handle, x, y in
			ParityMockSDK.inspectedPoints.append((handle, x, y))
			ParityMockSDK.devToolsOpenTabSet.insert(handle)
			ParityMockSDK.emit(RI_DEVTOOLS_STATE_CHANGED, profile: 1, tab: handle, booleanFlag: 1)
			return RI_OK
		}
		api.tab_is_devtools_open = { handle, outOpen in
			outOpen?.pointee = ParityMockSDK.devToolsOpenTabSet.contains(handle) ? 1 : 0
			return RI_OK
		}
		api.tab_context_menu_execute = { handle, requestID, action, _, outTab in
			ParityMockSDK.contextMenuExecutions.append((handle, requestID, action))
			if action == RI_CONTEXT_ACTION_INSPECT {
				outTab?.pointee = handle
				ParityMockSDK.devToolsOpenTabSet.insert(handle)
				ParityMockSDK.emit(RI_DEVTOOLS_STATE_CHANGED, profile: 1, tab: handle, booleanFlag: 1)
			}
			return RI_OK
		}
		return api
	}
}
