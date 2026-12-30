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

	private static func emitProgress(host: TestSDKHost, profile: ri_handle, tab: ri_handle, progress: Double) {
		host.emitEvent { event in
			event.type = RI_LOAD_PROGRESS_CHANGED
			event.profile = profile
			event.tab = tab
			event.progress = progress
		}
	}

	private static func emitZoomChanged(host: TestSDKHost, profile: ri_handle, tab: ri_handle, factor: Double) {
		host.emitEvent { event in
			event.type = RI_ZOOM_CHANGED
			event.profile = profile
			event.tab = tab
			event.progress = factor
		}
	}

	private static func emitFindResult(
		host: TestSDKHost,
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
			host.emitEvent { event in
				event.type = RI_FIND_RESULT
				event.profile = profile
				event.tab = tab
				event.request_id = requestID
				event.find_result = dataPtr
			}
		}
	}

	private static func emitPermissionRequested(
		host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		type: ri_permission_type,
		origin: String
	) {
		host.emit(
			RI_PERMISSION_REQUESTED,
			profile: profile,
			tab: tab,
			code: Int32(type.rawValue),
			requestID: requestID,
			url: origin
		)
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

		let host = TestSDKHost()
		let store = try! WorkspaceStore(databaseURL: dbURL)

		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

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
			var sqliteWrites: [String] = []
			host.resetRecordedCalls()
			store.onWrite = { sqliteWrites.append($0) }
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
				sqliteWrites.isEmpty,
				"live tab switch must not block the interactive frame with synchronous SQLite writes: \(sqliteWrites)"
			)
			precondition(
				!host.detachCalls.contains(handleA1),
				"same-space live tab switch must keep handleA1 warm-pooled instead of calling tab_detach: \(host.detachCalls)"
			)
			precondition(coordinator.state.tabRuntime.isWarmPooled(handleA1), "outgoing live handle must enter warm pool")

			precondition(host.attachCalls.contains(handleA2), "expected tab_attach(\(handleA2))")
			precondition(host.visibilityCalls.contains(.init(tab: handleA2, visible: true)), "expected tab_set_visible(\(handleA2),1)")
			precondition(host.focusedTabs.contains(handleA2), "expected tab_focus(\(handleA2))")
			precondition(host.visibilityCalls.contains(.init(tab: handleA1, visible: false)), "expected tab_set_visible(\(handleA1),0)")

			coordinator.flushPendingActivationPersistence()
			precondition(
				try! store.loadSnapshot().spaces.first(where: { $0.id == spaceA.id })?.activeItemID == tabA2.id,
				"flushing pending activation state must persist activeItemID = tabA2 to SQLite"
			)

			// Verify cross-space live switch: warm web-view pooling keeps handleA2 attached-but-hidden,
			// avoids synchronous SQLite stalls during switch, and updates window theme to space B.
			sqliteWrites.removeAll()
			host.resetRecordedCalls()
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
				sqliteWrites.isEmpty,
				"live space switch must not stall the interactive frame with synchronous SQLite writes: \(sqliteWrites)"
			)
			precondition(
				!host.detachCalls.contains(handleA2),
				"cross-space live switch must keep handleA2 warm-pooled instead of detaching: \(host.detachCalls)"
			)
			precondition(host.attachCalls.contains(handleB1), "expected tab_attach(\(handleB1))")
			precondition(host.visibilityCalls.contains(.init(tab: handleB1, visible: true)), "expected tab_set_visible(\(handleB1),1)")
			precondition(host.focusedTabs.contains(handleB1), "expected tab_focus(\(handleB1))")
			precondition(host.visibilityCalls.contains(.init(tab: handleA2, visible: false)), "expected tab_set_visible(\(handleA2),0)")

			coordinator.flushPendingActivationPersistence()
			let persistedAfterSwitch = try! store.loadSnapshot()
			precondition(
				persistedAfterSwitch.activeSpaceID == spaceB.id
					&& persistedAfterSwitch.spaces.first(where: { $0.id == spaceB.id })?.activeItemID == tabB1.id,
				"flushing pending activation state must persist activeSpaceID = spaceB to SQLite"
			)
			precondition(sqliteWrites.contains("setActiveSpace"), "flushing space switch must persist active space")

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

		let host = TestSDKHost()
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			let handle = coordinator.liveHandle(for: tab.id)!
			host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: handle, url: "https://loading.example/next")
			precondition(coordinator.runtimeState(for: tab.id)?.isLoading == true)

			emitProgress(host: host, profile: profileHandle, tab: handle, progress: -0.5)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.0)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 0.0)

			emitProgress(host: host, profile: profileHandle, tab: handle, progress: 0.42)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.42)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 0.42)

			emitProgress(host: host, profile: profileHandle, tab: handle, progress: 1.8)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 1.0)
			precondition(coordinator.sidebarView.model.snapshot.loadProgress == 1.0)

			emitProgress(host: host, profile: profileHandle, tab: handle, progress: Double.nan)
			precondition(coordinator.runtimeState(for: tab.id)?.loadProgress == 0.0)

			coordinator.perform(.stop())
			precondition(host.stoppedTabs == [handle], "stop command must invoke tab_stop")

			host.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: handle, url: "https://loading.example/next")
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

		let host = TestSDKHost()
		ParityMuteSpy.reset()
		host.withAPI(customize: { ParityMuteSpy.install(on: &$0) }) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			coordinator.activateItem(fav.id)
			let favHandle = coordinator.liveHandle(for: fav.id)!
			coordinator.activateItem(foreground.id)
			precondition(coordinator.activeItem?.id == foreground.id)

			host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: favHandle, booleanFlag: true)
			precondition(coordinator.tabExemptions[fav.id]?.isPlayingAudio == true)
			precondition(coordinator.runtimeState(for: fav.id)?.isAudible == true)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isAudible == true)

			// Toggling mute on background favorite must not change activeItemID.
			coordinator.sidebarView.model.toggleMute(fav.id)
			precondition(coordinator.activeItem?.id == foreground.id, "toggling mute must not switch active tab")
			precondition(ParityMuteSpy.calls.count == 1 && ParityMuteSpy.calls[0] == (favHandle, true))
			precondition(coordinator.runtimeState(for: fav.id)?.isMuted == true)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isMuted == true)

			// Second toggle unmutes.
			coordinator.toggleMuteItem(fav.id)
			precondition(ParityMuteSpy.calls.count == 2 && ParityMuteSpy.calls[1] == (favHandle, false))
			precondition(coordinator.runtimeState(for: fav.id)?.isMuted == false)
			precondition(coordinator.sidebarView.model.snapshot.favorites.first?.isMuted == false)

			// Opt+Cmd+M is unassigned; toggleMuteTab remains accessible via audio button, context menu, and Tab menu.
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let fgHandle = coordinator.liveHandle(for: foreground.id)!
			precondition(BrowserCommand(event: makeKeyEvent("m", [.command, .option], 46)) == nil)
			_ = window.performKeyEquivalent(with: makeKeyEvent("m", [.command, .option], 46))
			precondition(ParityMuteSpy.calls.count == 2)
			coordinator.perform(.toggleMuteTab)
			precondition(ParityMuteSpy.calls.last?.0 == fgHandle && ParityMuteSpy.calls.last?.1 == true)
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

		let host = TestSDKHost()
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			// Cmd+F opens find bar.
			precondition(window.performKeyEquivalent(with: makeKeyEvent("f", .command, 3)))
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == true)
			precondition(coordinator.stageFindModel.isPresented)

			coordinator.findInActiveTab(query: "arc", forward: true, matchCase: false, findNext: false)
			precondition(host.findCalls.last?.tab == handleA)
			precondition(host.findCalls.last?.query == "arc")
			precondition(host.findCalls.last?.forward == true)
			precondition(host.findCalls.last?.findNext == false)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isSearching == true)

			emitFindResult(host: host, profile: profileHandle, tab: handleA, requestID: 1, matches: 5, ordinal: 2, finalUpdate: true)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.numberOfMatches == 5)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.activeMatchOrdinal == 2)
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isSearching == false)
			precondition(coordinator.stageFindModel.findState.activeMatchOrdinal == 2)

			// Cmd+G / Cmd+Shift+G advance find next / previous.
			precondition(window.performKeyEquivalent(with: makeKeyEvent("g", .command, 5)))
			precondition(host.findCalls.last?.forward == true && host.findCalls.last?.findNext == true)
			precondition(window.performKeyEquivalent(with: makeKeyEvent("G", [.command, .shift], 5)))
			precondition(host.findCalls.last?.forward == false && host.findCalls.last?.findNext == true)

			// Per-tab find bar visibility: switching to tabB hides find bar, switching back restores it.
			coordinator.activateItem(tabB.id)
			precondition(!coordinator.stageFindModel.isPresented)
			coordinator.activateItem(tabA.id)
			precondition(coordinator.stageFindModel.isPresented)

			// Esc dismisses find bar, calls tab_stop_find, and restores tab_focus.
			let focusCountBeforeEsc = host.focusedTabs.count
			precondition(window.performKeyEquivalent(with: makeKeyEvent("\u{1B}", [], 53)))
			precondition(host.stopFindCalls == [TestSDKHost.StopFindCall(tab: handleA, clearSelection: true)])
			precondition(coordinator.runtimeState(for: tabA.id)?.findState.isVisible == false)
			precondition(!coordinator.stageFindModel.isPresented)
			precondition(host.focusedTabs.count == focusCountBeforeEsc + 1 && host.focusedTabs.last == handleA)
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

		let host = TestSDKHost()
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handle = coordinator.liveHandle(for: tab.id)!

			coordinator.zoomInActiveTab()
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.1)
			precondition(host.zoomByTab[handle] == 1.1)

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

			emitZoomChanged(host: host, profile: profileHandle, tab: handle, factor: 1.75)
			precondition(coordinator.runtimeState(for: tab.id)?.zoomFactor == 1.75)
			precondition(coordinator.sidebarView.model.snapshot.zoomFactor == 1.75)

			emitZoomChanged(host: host, profile: profileHandle, tab: handle, factor: Double.nan)
			emitZoomChanged(host: host, profile: profileHandle, tab: handle, factor: -1.0)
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

		let host = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities & ~SDKBridge.capabilityNavigationLifecycle)
		ParityPermissionOverride.reset()
		host.withAPI(customize: { ParityPermissionOverride.install(on: &$0) }) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			// Emit sequential audio + video prompts triggered when audio is answered.
			ParityPermissionOverride.onRespond = { requestID, decision in
				if requestID == 7001 && decision == RI_PERMISSION_ALLOW_ONCE {
					emitPermissionRequested(
						host: host,
						profile: profileHandle,
						tab: handleA,
						requestID: 7002,
						type: RI_PERMISSION_VIDEO_CAPTURE,
						origin: "https://meet.example/"
					)
				}
			}

			emitPermissionRequested(
				host: host,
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
			precondition(host.permissionResponses == [.init(requestID: 7001, decision: RI_PERMISSION_ALLOW_ONCE)])
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7002)
			precondition(coordinator.stagePermissionModel.prompt?.permissionType == Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue))

			// Respond Always Allow to video -> pops 7002 and hides banner.
			coordinator.respondToPermission(requestID: 7002, decision: RI_PERMISSION_ALLOW_PERSISTENT)
			precondition(
				host.permissionResponses.count == 2
					&& host.permissionResponses[1] == .init(requestID: 7002, decision: RI_PERMISSION_ALLOW_PERSISTENT)
			)
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Renderer crash auto-discards pending prompts.
			emitPermissionRequested(
				host: host,
				profile: profileHandle,
				tab: handleA,
				requestID: 7003,
				type: RI_PERMISSION_GEOLOCATION,
				origin: "https://meet.example/"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7003)
			host.emit(RI_RENDERER_TERMINATED, profile: profileHandle, tab: handleA, code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			precondition(coordinator.runtimeState(for: tabA.id)?.pendingPermissions.isEmpty == true)
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Navigating clears stale pending permissions and hides the permission banner.
			coordinator.reloadItem(tabA.id, ignoreCache: false)
			let reloadedHandleA = coordinator.liveHandle(for: tabA.id)!
			emitPermissionRequested(
				host: host,
				profile: profileHandle,
				tab: reloadedHandleA,
				requestID: 7004,
				type: RI_PERMISSION_NOTIFICATIONS,
				origin: "https://meet.example/"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7004)
			host.emit(
				RI_NAVIGATION_STARTED,
				profile: profileHandle,
				tab: reloadedHandleA,
				url: "https://other.example/page"
			)
			precondition(coordinator.runtimeState(for: tabA.id)?.pendingPermissions.isEmpty == true)
			precondition(coordinator.stagePermissionModel.prompt == nil)

			// Engine returning RI_INVALID_HANDLE for an already-cancelled prompt discards it cleanly.
			emitPermissionRequested(
				host: host,
				profile: profileHandle,
				tab: reloadedHandleA,
				requestID: 7005,
				type: RI_PERMISSION_GEOLOCATION,
				origin: "https://other.example/page"
			)
			precondition(coordinator.stagePermissionModel.prompt?.requestID == 7005)
			ParityPermissionOverride.respondStatus = RI_INVALID_HANDLE
			coordinator.respondToPermission(requestID: 7005, decision: RI_PERMISSION_ALLOW_ONCE)
			ParityPermissionOverride.respondStatus = RI_OK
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

		let host = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities & ~UInt64(RI_CAP_DEVTOOLS_HOSTING))
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			coordinator.activateItem(tab.id)
			let handle = coordinator.liveHandle(for: tab.id)!

			precondition(window.performKeyEquivalent(with: makeKeyEvent("p", .command, 35)))
			precondition(host.editCommands == [.init(tab: handle, command: "Print")])

			precondition(window.performKeyEquivalent(with: makeKeyEvent("i", [.command, .option], 34)))
			precondition(host.showDevToolsCalls == [.init(tab: handle, detached: true)])
			precondition(coordinator.isDevToolsOpen(for: handle))

			precondition(window.performKeyEquivalent(with: makeKeyEvent("i", [.command, .option], 34)))
			precondition(host.devtoolsClosedTabs == [handle])
			precondition(!coordinator.isDevToolsOpen(for: handle))

			coordinator.inspectElementInActiveTab(x: 42, y: 84)
			precondition(host.inspectElementCalls == [.init(tab: handle, x: 42, y: 84)])
			precondition(coordinator.isDevToolsOpen(for: handle))
			coordinator.toggleDevToolsForActiveTab()
			precondition(host.devtoolsClosedTabs == [handle, handle])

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

			var contextMenuExecutions: [(ri_handle, UInt64, ri_context_menu_action)] = []
			host.onTabContextMenuExecute = { call, outTab in
				contextMenuExecutions.append((call.tab, call.requestID, call.action))
				if call.action == RI_CONTEXT_ACTION_INSPECT {
					outTab?.pointee = call.tab
					host.devToolsOpenTabs.insert(call.tab)
					host.emit(RI_DEVTOOLS_STATE_CHANGED, profile: profileHandle, tab: call.tab, booleanFlag: true)
				}
				return RI_OK
			}

			coordinator.executeContextMenuAction(
				tabHandle: handle,
				requestID: 901,
				action: RI_CONTEXT_ACTION_INSPECT
			)
			precondition(contextMenuExecutions.last.map { $0 == (handle, 901, RI_CONTEXT_ACTION_INSPECT) } == true)
			precondition(coordinator.isDevToolsOpen(for: handle))
			precondition(toggleDevToolsItem.state == .on, "Toggle Developer Tools menu item must reflect open DevTools state")

			// Simulate user closing the DevToolsWindow via its close button (SDK emits RI_DEVTOOLS_STATE_CHANGED false).
			host.devToolsOpenTabs.remove(handle)
			host.emit(RI_DEVTOOLS_STATE_CHANGED, profile: profileHandle, tab: handle, booleanFlag: false)
			precondition(!coordinator.isDevToolsOpen(for: handle), "isDevToolsOpen must reflect tab_is_devtools_open == 0 after close")
			precondition(toggleDevToolsItem.state == .off, "SDK DevTools close event must update menu item state to .off")
			precondition(coordinator.validateMenuItem(toggleDevToolsItem) && toggleDevToolsItem.state == .off)

			// Re-toggling after manual DevTools close opens DevTools again rather than calling tab_close_devtools.
			let closedCountBeforeReopen = host.devtoolsClosedTabs.count
			coordinator.toggleDevToolsForActiveTab()
			precondition(host.devtoolsClosedTabs.count == closedCountBeforeReopen)
			precondition(coordinator.isDevToolsOpen(for: handle))
			host.devToolsOpenTabs.remove(handle)
			host.emit(RI_DEVTOOLS_STATE_CHANGED, profile: profileHandle, tab: handle, booleanFlag: false)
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

		let host1 = TestSDKHost()
		ParityTabCreateOverride.reset()
		let store1 = try! WorkspaceStore(databaseURL: db1URL)
		host1.withAPI(customize: { ParityTabCreateOverride.install(on: &$0) }) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store1, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host1.emitProfileReady(profileHandle)

			coordinator.activateItem(tabA2.id)
			coordinator.switchToSpace(spaceB.id)
			coordinator.switchToSpace(spaceA.id)
			coordinator.activateItem(tabA1.id)

			let handleA1 = coordinator.liveHandle(for: tabA1.id)!
			let handleA2 = coordinator.liveHandle(for: tabA2.id)!
			let handleB1 = coordinator.liveHandle(for: tabB1.id)!
			precondition(host1.attachedTabs.contains(handleA1) && host1.attachCalls.last == handleA1)

			// 1) Dormant tab activation failure must detach previous handle so stale content is not left on stage.
			host1.resetRecordedCalls()
			ParityTabCreateOverride.status = RI_FAILED
			coordinator.activateItem(dormantTab.id)
			ParityTabCreateOverride.status = RI_OK

			precondition(coordinator.activeItem?.id == dormantTab.id)
			precondition(coordinator.liveHandle(for: dormantTab.id) == nil)
			precondition(host1.attachedTabs.isEmpty,
			             "failed dormant instantiation must detach previous handle from stage")
			precondition(host1.visibilityCalls.contains(.init(tab: handleA1, visible: false)))
			precondition(host1.detachCalls.contains(handleA1))

			// Re-attach tabA1 and verify debounced persistence handles closed store gracefully on flush.
			coordinator.activateItem(tabA1.id)
			precondition(host1.attachedTabs.contains(handleA1) && host1.attachCalls.last == handleA1)
			host1.resetRecordedCalls()
			store1.close()
			coordinator.activateItem(tabA2.id)
			precondition(coordinator.activeItem?.id == tabA2.id,
			             "optimistic live tab switch must remain responsive even if background SQLite store is unavailable")
			precondition(host1.attachedTabs.contains(handleA2) && host1.attachCalls.last == handleA2)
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

		let host2 = TestSDKHost()
		let store2 = try! WorkspaceStore(databaseURL: db2URL)
		host2.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store2, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host2.emitProfileReady(profileHandle)

			coordinator.switchToSpace(spaceB.id)
			coordinator.switchToSpace(spaceA.id)
			let handleA1 = coordinator.liveHandle(for: tabA1.id)!
			let handleB1 = coordinator.liveHandle(for: tabB1.id)!
			precondition(host2.attachedTabs.contains(handleA1) && host2.attachCalls.last == handleA1)

			store2.close()
			coordinator.switchToSpace(spaceB.id)
			precondition(coordinator.activeSpace?.id == spaceB.id)
			precondition(host2.attachedTabs.contains(handleB1) && host2.attachCalls.last == handleB1)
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

		let host = TestSDKHost()
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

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
			host.emit(RI_RENDERER_TERMINATED, profile: profileHandle, tab: handleA, code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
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

		let host = TestSDKHost()
		host.withAPI { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handle = coordinator.liveHandle(for: tab.id)!

			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: handle,
				requestID: 501,
				url: "https://example.com/next"
			)
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: 9999,
				requestID: 502,
				url: "https://unknown.example/"
			)
			coordinator.closeItem(tab.id)
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: handle,
				requestID: 503,
				url: "https://example.com/after-close"
			)

			precondition(host.navigationPolicyResponses.count == 3)
			precondition(
				host.navigationPolicyResponses[0] == .init(requestID: 501, decision: RI_NAV_DECISION_ALLOW),
				"active known tab navigation policy must respond RI_NAV_DECISION_ALLOW"
			)
			precondition(
				host.navigationPolicyResponses[1] == .init(requestID: 502, decision: RI_NAV_DECISION_CANCEL),
				"unknown tab navigation policy must respond RI_NAV_DECISION_CANCEL"
			)
			precondition(
				host.navigationPolicyResponses[2] == .init(requestID: 503, decision: RI_NAV_DECISION_CANCEL),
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

			let host = TestSDKHost(capabilities: capabilities)
			host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				host.emitProfileReady(profileHandle)
				coordinator.activateItem(tab.id)
				let handle = coordinator.liveHandle(for: tab.id)!

				let supportsDismiss = (capabilities & UInt64(RI_CAP_PERMISSION_DISMISS)) != 0
				precondition(coordinator.hasPermissionDismissAPI == supportsDismiss)

				emitPermissionRequested(
					host: host,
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
					host.permissionResponses == [.init(requestID: 8101, decision: expectedNotNowDecision)],
					"Not Now must send \(expectedNotNowDecision.rawValue), got \(host.permissionResponses)"
				)
				precondition(coordinator.stagePermissionModel.prompt == nil)

				// "Allow" always invokes RI_PERMISSION_ALLOW_PERSISTENT.
				emitPermissionRequested(
					host: host,
					profile: profileHandle,
					tab: handle,
					requestID: 8102,
					type: RI_PERMISSION_GEOLOCATION,
					origin: "https://perm.example/"
				)
				coordinator.stagePermissionModel.respondAllow(for: 8102)
				precondition(
					host.permissionResponses.count == 2
						&& host.permissionResponses[1] == .init(requestID: 8102, decision: RI_PERMISSION_ALLOW_PERSISTENT)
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

private enum ParityMuteSpy {
	static var calls: [(ri_handle, Bool)] = []
	static var baseSetMuted: (@convention(c) (ri_handle, Int32) -> ri_status)?

	static func reset() {
		calls.removeAll()
		baseSetMuted = nil
	}

	static func install(on api: inout ri_api_v2) {
		baseSetMuted = api.tab_set_muted
		api.tab_set_muted = { handle, muted in
			ParityMuteSpy.calls.append((handle, muted != 0))
			return ParityMuteSpy.baseSetMuted?(handle, muted) ?? RI_OK
		}
	}
}

private enum ParityPermissionOverride {
	static var respondStatus: ri_status = RI_OK
	static var onRespond: ((UInt64, ri_permission_decision) -> Void)?
	static var baseRespond: (@convention(c) (UInt64, ri_permission_decision) -> ri_status)?

	static func reset() {
		respondStatus = RI_OK
		onRespond = nil
		baseRespond = nil
	}

	static func install(on api: inout ri_api_v2) {
		baseRespond = api.tab_respond_permission
		api.tab_respond_permission = { requestID, decision in
			_ = ParityPermissionOverride.baseRespond?(requestID, decision)
			ParityPermissionOverride.onRespond?(requestID, decision)
			return ParityPermissionOverride.respondStatus
		}
	}
}

private enum ParityTabCreateOverride {
	static var status: ri_status = RI_OK
	static var baseCreate: (@convention(c) (ri_handle, UnsafePointer<CChar>?, UnsafeMutablePointer<ri_handle>?) -> ri_status)?

	static func reset() {
		status = RI_OK
		baseCreate = nil
	}

	static func install(on api: inout ri_api_v2) {
		baseCreate = api.tab_create
		api.tab_create = { profile, urlPtr, outTab in
			guard ParityTabCreateOverride.status == RI_OK else {
				outTab?.pointee = 0
				return ParityTabCreateOverride.status
			}
			return ParityTabCreateOverride.baseCreate?(profile, urlPtr, outTab) ?? RI_OK
		}
	}
}
