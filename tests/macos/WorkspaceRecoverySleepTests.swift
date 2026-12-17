import AppKit
import Foundation

enum WorkspaceRecoverySleepTests {
	static func runAll() {
		testAudioStateMonitoringUpdatesExemption()
		testIdleBackgroundTabSleepAndScrollRestoration()
		testCrashRecoveryAndTabSwitching()
		testHangRecoveryWaitAndLateResult()
		testTimedOutSleepProbeLateCompletionDoesNotEvictNewerProbe()
		testCrashedBackgroundTabIsNeverPutToSleep()
		testResetItemToAnchorOnSleepingTabClearsSavedScroll()
		testNonFiniteAndNegativeScrollValuesHandledSafely()
		testSynchronousHeartbeatAndFailedReloadPreserveRecoveryState()
		testIntentionalClosingHandlesBoundedAndConsumed()
		testManualTabSleepContextActionAndCustomizableShortcut()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-recovery-sleep-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	// MARK: - Test 1: Audio Monitoring

	static func testAudioStateMonitoringUpdatesExemption() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Tab A",
			currentURL: "https://a.example/",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Tab B",
			currentURL: "https://b.example/",
			sortOrder: 1
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)

			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)
			let handleB = coordinator.liveHandle(for: tabB.id)!

			RecoveryMockSDK.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleB, booleanFlag: 1)
			precondition(coordinator.tabExemptions[tabB.id]?.isPlayingAudio == true,
			             "RI_AUDIO_STATE_CHANGED(1) must mark isPlayingAudio = true")

			RecoveryMockSDK.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleB, booleanFlag: 0)
			precondition(coordinator.tabExemptions[tabB.id]?.isPlayingAudio != true,
			             "RI_AUDIO_STATE_CHANGED(0) must clear isPlayingAudio")

			RecoveryMockSDK.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleB, booleanFlag: 1)
			precondition(coordinator.tabExemptions[tabB.id]?.isPlayingAudio == true)
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleB,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			precondition(coordinator.tabExemptions[tabB.id]?.isPlayingAudio != true,
			             "renderer termination must clear isPlayingAudio")
		}
	}

	// MARK: - Test 2: Idle Background Tab Sleep & Scroll Restoration

	static func testIdleBackgroundTabSleepAndScrollRestoration() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
		var virtualNow = baseDate

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0, createdAt: baseDate)

		let activeTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Active", currentURL: "https://active.example/", sortOrder: 0,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let audioTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Audio", currentURL: "https://audio.example/", sortOrder: 1,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let downloadTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Download", currentURL: "https://download.example/", sortOrder: 2,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let pipTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "PiP", currentURL: "https://pip.example/", sortOrder: 3,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let draftTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Draft", currentURL: "https://draft.example/", sortOrder: 4,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let idleTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab,
			title: "Idle Article", anchorURL: "https://idle.example/article", currentURL: "https://idle.example/article",
			sortOrder: 0, createdAt: baseDate, lastActiveAt: baseDate
		)
		let nonInteractiveTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Blank", currentURL: "about:blank", sortOrder: 5,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let freshTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Fresh", currentURL: "https://fresh.example/", sortOrder: 6,
			createdAt: baseDate, lastActiveAt: baseDate
		)

		let seedStore = try! WorkspaceStore(databaseURL: dbURL)
		try! seedStore.createProfile(profile)
		try! seedStore.createSpace(space)
		for item in [activeTab, audioTab, downloadTab, pipTab, draftTab, idleTab, nonInteractiveTab, freshTab] {
			try! seedStore.insertItem(item)
		}
		try! seedStore.setActiveSpace(id: space.id)
		seedStore.close()

		let store = try! WorkspaceStore(databaseURL: dbURL)
		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)

			// Instantiate background tabs at baseDate.
			for item in [audioTab, downloadTab, pipTab, draftTab, idleTab, nonInteractiveTab] {
				coordinator.activateItem(item.id)
			}
			coordinator.activateItem(activeTab.id)

			// Activate freshTab at +25 minutes so it is only 10 minutes idle at +35 minutes.
			virtualNow = baseDate.addingTimeInterval(25 * 60)
			coordinator.activateItem(freshTab.id)
			coordinator.activateItem(activeTab.id)

			let audioHandle = coordinator.liveHandle(for: audioTab.id)!
			let pipHandle = coordinator.liveHandle(for: pipTab.id)!
			let draftHandle = coordinator.liveHandle(for: draftTab.id)!
			let idleHandle = coordinator.liveHandle(for: idleTab.id)!
			let blankHandle = coordinator.liveHandle(for: nonInteractiveTab.id)!

			RecoveryMockSDK.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: audioHandle, booleanFlag: 1)
			coordinator.setTabExemption(TabExemptionFlags(hasActiveDownload: true), for: downloadTab.id)
			coordinator.setTabSleepSchedule(.thirtyMinutes)

			RecoveryMockSDK.evaluatedScripts.removeAll()
			RecoveryMockSDK.closedTabs.removeAll()

			// Advance to +35 minutes (past the 30-minute sleep threshold for baseDate tabs, under for freshTab).
			virtualNow = baseDate.addingTimeInterval(35 * 60)
			coordinator.runTabSleepSweep()

			// Non-interactive about:blank tab falls back directly to sleeping without a JS probe.
			precondition(RecoveryMockSDK.closedTabs.contains(blankHandle),
			             "non-interactive about:blank tab must sleep via fallback")
			precondition(coordinator.liveHandle(for: nonInteractiveTab.id) == nil)
			precondition(coordinator.snapshot.items.first(where: { $0.id == nonInteractiveTab.id })?.isSleeping == true)

			let probedHandles = Set(RecoveryMockSDK.evaluatedScripts.map(\.tab))
			precondition(probedHandles == Set([pipHandle, draftHandle, idleHandle]),
			             "only eligible idle interactive background tabs must be probed, got \(probedHandles)")

			// Reply to probes: PiP and Draft are protected; Idle returns scroll position.
			for call in RecoveryMockSDK.evaluatedScripts {
				if call.tab == pipHandle {
					RecoveryMockSDK.emitScriptResult(
						tab: pipHandle,
						profile: profileHandle,
						requestID: call.requestID,
						text: #"{"scrollX":0,"scrollY":50,"hasPiP":true,"hasUnsavedDraft":false}"#
					)
				} else if call.tab == draftHandle {
					RecoveryMockSDK.emitScriptResult(
						tab: draftHandle,
						profile: profileHandle,
						requestID: call.requestID,
						text: #"{"scrollX":0,"scrollY":80,"hasPiP":false,"hasUnsavedDraft":true}"#
					)
				} else if call.tab == idleHandle {
					RecoveryMockSDK.emitScriptResult(
						tab: idleHandle,
						profile: profileHandle,
						requestID: call.requestID,
						text: #"{"scrollX":18,"scrollY":640,"hasPiP":false,"hasUnsavedDraft":false}"#
					)
				}
			}

			precondition(coordinator.liveHandle(for: pipTab.id) == pipHandle, "PiP tab must stay live")
			precondition(coordinator.liveHandle(for: draftTab.id) == draftHandle, "unsaved draft tab must stay live")
			precondition(coordinator.liveHandle(for: audioTab.id) == audioHandle, "audible tab must stay live")
			precondition(coordinator.liveHandle(for: downloadTab.id) != nil, "download tab must stay live")
			precondition(coordinator.liveHandle(for: freshTab.id) != nil, "fresh tab must stay live")
			precondition(coordinator.liveHandle(for: activeTab.id) != nil, "active tab must stay live")

			precondition(RecoveryMockSDK.closedTabs.contains(idleHandle), "sleeping tab must close its WebContents")
			precondition(coordinator.liveHandle(for: idleTab.id) == nil, "sleeping tab must release live handle")
			precondition(coordinator.stageRecoveryModel.state == .healthy,
			             "intentional sleep close must not show crash recovery card")

			let sleepingItem = coordinator.snapshot.items.first(where: { $0.id == idleTab.id })!
			precondition(sleepingItem.isSleeping, "sleeping sidebar row must stay intact with isSleeping = true")
			precondition(sleepingItem.savedScrollPosition == SavedScrollPosition(x: 18, y: 640),
			             "sleeping tab must persist scroll position")

			let verifyStore1 = try! WorkspaceStore(databaseURL: dbURL)
			let persistedSleep = try! verifyStore1.loadSnapshot().items.first(where: { $0.id == idleTab.id })!
			verifyStore1.close()
			precondition(persistedSleep.isSleeping && persistedSleep.savedScrollPosition == SavedScrollPosition(x: 18, y: 640),
			             "sleep state and scroll position must persist in SQLite")

			// Wake the sleeping tab.
			RecoveryMockSDK.createdTabs.removeAll()
			RecoveryMockSDK.navigations.removeAll()
			RecoveryMockSDK.evaluatedScripts.removeAll()

			coordinator.activateItem(idleTab.id)
			let wokenHandle = coordinator.liveHandle(for: idleTab.id)!
			precondition(RecoveryMockSDK.createdTabs.count == 1, "waking sleeping tab must call tab_create")
			precondition(
				RecoveryMockSDK.navigations.contains(where: { $0.tab == wokenHandle && $0.url == "https://idle.example/article" }),
				"waking sleeping tab must call tab_navigate with saved URL"
			)
			let wakingItem = coordinator.snapshot.items.first(where: { $0.id == idleTab.id })!
			precondition(!wakingItem.isSleeping, "waking tab must clear isSleeping")

			// Intermediate about:blank finish must wait for the target URL finish.
			RecoveryMockSDK.emit(
				RI_NAVIGATION_FINISHED,
				profile: profileHandle,
				tab: wokenHandle,
				url: "about:blank"
			)
			precondition(RecoveryMockSDK.evaluatedScripts.isEmpty,
			             "intermediate about:blank finish must not fire scroll restoration prematurely")

			RecoveryMockSDK.emit(
				RI_NAVIGATION_FINISHED,
				profile: profileHandle,
				tab: wokenHandle,
				url: "https://idle.example/article"
			)
			precondition(
				RecoveryMockSDK.evaluatedScripts.contains(where: {
					$0.tab == wokenHandle && $0.script.contains("window.scrollTo(18.0, 640.0)")
				}),
				"RI_NAVIGATION_FINISHED on woken tab must restore scroll via window.scrollTo"
			)
			let restoredItem = coordinator.snapshot.items.first(where: { $0.id == idleTab.id })!
			precondition(restoredItem.savedScrollPosition == nil, "scroll restoration must clear in-memory savedScrollPosition")

			let verifyStore2 = try! WorkspaceStore(databaseURL: dbURL)
			let persistedWoken = try! verifyStore2.loadSnapshot().items.first(where: { $0.id == idleTab.id })!
			verifyStore2.close()
			precondition(!persistedWoken.isSleeping && persistedWoken.savedScrollPosition == nil,
			             "scroll restoration must clear savedScrollPosition in SQLite")
		}
	}

	// MARK: - Test 3: Crash Recovery & Tab Switching

	static func testCrashRecoveryAndTabSwitching() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Tab A", currentURL: "https://a.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Tab B", currentURL: "https://b.example/", sortOrder: 1
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)

			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!

			coordinator.stageView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
			coordinator.stageView.layoutSubtreeIfNeeded()

			// Normal termination must be ignored.
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleA,
				code: Int32(RI_RENDERER_EXIT_NORMAL.rawValue)
			)
			precondition(coordinator.recoveryState(for: tabA.id) == .healthy)
			precondition(coordinator.stageRecoveryModel.state == .healthy)
			precondition(coordinator.stageView.overlayHostView.hitTest(NSPoint(x: 100, y: 100)) == nil)

			// Background OOM termination must not display card while Tab A is active.
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleB,
				code: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)
			)
			precondition(coordinator.recoveryState(for: tabB.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)))
			precondition(coordinator.stageRecoveryModel.state == .healthy,
			             "background tab crash must not show overlay on active healthy tab")

			// Switching to crashed Tab B displays the OOM recovery card.
			coordinator.activateItem(tabB.id)
			precondition(coordinator.stageRecoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)))
			precondition(!coordinator.stageView.overlayHostView.isHidden)
			precondition(coordinator.stageView.overlayHostView.hitTest(NSPoint(x: 100, y: 100)) != nil,
			             "presented recovery overlay must accept mouse events")

			// Switching back to healthy Tab A immediately hides the card.
			coordinator.activateItem(tabA.id)
			precondition(coordinator.stageRecoveryModel.state == .healthy)
			precondition(coordinator.stageView.overlayHostView.isHidden)
			precondition(coordinator.stageView.overlayHostView.hitTest(NSPoint(x: 100, y: 100)) == nil)

			// Crash active Tab A, then Reload Tab via overlay button.
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleA,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			precondition(coordinator.stageRecoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
			coordinator.stageRecoveryModel.onReload?()
			precondition(coordinator.recoveryState(for: tabA.id) == .healthy)
			precondition(coordinator.stageRecoveryModel.state == .healthy)
			precondition(RecoveryMockSDK.reloadedTabs.contains(handleA),
			             "Reload Tab on live crashed handle must call tab_reload")

			// If tab_reload fails, Reload Tab recreates WebContents and attaches it to webHostView.
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleA,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			RecoveryMockSDK.failNextReload = true
			RecoveryMockSDK.createdTabs.removeAll()
			coordinator.stageRecoveryModel.onReload?()
			let newHandleA = coordinator.liveHandle(for: tabA.id)!
			precondition(newHandleA != handleA && RecoveryMockSDK.createdTabs.contains(newHandleA),
			             "failed reload on dead handle must recreate WebContents")
			precondition(RecoveryMockSDK.attachedParents[newHandleA] === coordinator.stageView.webHostView.pageHostView,
			             "recreated WebContents must attach to stage.webHostView.pageHostView")
			precondition(coordinator.stageRecoveryModel.state == .healthy)

			// Crash active Tab A again and close via recovery card Close Tab button.
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: newHandleA,
				code: Int32(RI_RENDERER_EXIT_KILLED.rawValue)
			)
			precondition(coordinator.stageRecoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_KILLED.rawValue)))
			coordinator.stageRecoveryModel.onClose?()
			precondition(coordinator.liveHandle(for: tabA.id) == nil, "Close Tab on recovery card must close the crashed tab")
			precondition(coordinator.stageRecoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)),
			             "closing Tab A must auto-select remaining crashed Tab B and show its card")
			coordinator.stageRecoveryModel.onClose?()
			precondition(coordinator.liveHandle(for: tabB.id) == nil)
			precondition(coordinator.stageRecoveryModel.state == .healthy,
			             "closing the last crashed tab must dismiss the recovery card")
		}
	}

	// MARK: - Test 4: Native Chromium Hang Recovery, Responsive & Wait

	static func testHangRecoveryWaitAndLateResult() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Slow Tab", currentURL: "https://slow.example/", sortOrder: 0
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				now: { baseDate }
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			RecoveryMockSDK.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: handleA, url: "https://slow.example/")

			// Native hang detection must never poll with JS heartbeats.
			precondition(RecoveryMockSDK.evaluatedScripts.isEmpty,
			             "hang detection must use Chromium RendererUnresponsive callbacks, not JS polling")
			precondition(coordinator.stageRecoveryModel.state == .healthy)

			// Chromium RendererUnresponsive -> .unresponsive overlay shown.
			RecoveryMockSDK.emit(RI_RENDERER_UNRESPONSIVE, profile: profileHandle, tab: handleA, url: "https://slow.example/")
			precondition(coordinator.recoveryState(for: tabA.id) == .unresponsive)
			precondition(coordinator.stageRecoveryModel.state == .unresponsive)
			precondition(coordinator.stageRecoveryModel.isUnresponsive)

			// Chromium RendererResponsive -> auto-dismisses .unresponsive.
			RecoveryMockSDK.emit(RI_RENDERER_RESPONSIVE, profile: profileHandle, tab: handleA, url: "https://slow.example/")
			precondition(coordinator.recoveryState(for: tabA.id) == .healthy,
			             "RI_RENDERER_RESPONSIVE must auto-dismiss .unresponsive")
			precondition(coordinator.stageRecoveryModel.state == .healthy)

			// Second hang followed by clicking Wait restarts Chromium's native hang monitor.
			RecoveryMockSDK.emit(RI_RENDERER_UNRESPONSIVE, profile: profileHandle, tab: handleA, url: "https://slow.example/")
			precondition(coordinator.stageRecoveryModel.state == .unresponsive)

			coordinator.stageRecoveryModel.onWait?()
			precondition(coordinator.recoveryState(for: tabA.id) == .healthy)
			precondition(coordinator.stageRecoveryModel.state == .healthy)
			precondition(RecoveryMockSDK.waitedTabs == [handleA],
			             "clicking Wait must invoke tab_wait_for_renderer on Chromium")
			precondition(RecoveryMockSDK.evaluatedScripts.isEmpty,
			             "clicking Wait must not inject JS polling scripts")

			// Re-triggering RendererUnresponsive re-shows overlay, and navigation clears it.
			RecoveryMockSDK.emit(RI_RENDERER_UNRESPONSIVE, profile: profileHandle, tab: handleA, url: "https://slow.example/")
			precondition(coordinator.stageRecoveryModel.state == .unresponsive)
			RecoveryMockSDK.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: handleA, url: "https://slow.example/next")
			precondition(coordinator.recoveryState(for: tabA.id) == .healthy)
			precondition(coordinator.stageRecoveryModel.state == .healthy)
		}
	}

	// MARK: - Test 5: Stale Timed-Out Sleep Probe Does Not Evict Newer Probe

	static func testTimedOutSleepProbeLateCompletionDoesNotEvictNewerProbe() {
		// Part A: Coordinator + JavaScriptRequestTracker cancels timed-out request and ignores late RI_SCRIPT_RESULT.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
		var virtualNow = baseDate

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0, createdAt: baseDate)
		let activeTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Active", currentURL: "https://active.example/", sortOrder: 0,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let idleTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Idle", currentURL: "https://idle.example/", sortOrder: 1,
			createdAt: baseDate, lastActiveAt: baseDate
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(activeTab)
		try! store.insertItem(idleTab)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)
			coordinator.activateItem(idleTab.id)
			coordinator.activateItem(activeTab.id)
			let idleHandle = coordinator.liveHandle(for: idleTab.id)!

			coordinator.setTabSleepSchedule(.thirtyMinutes)
			RecoveryMockSDK.evaluatedScripts.removeAll()
			RecoveryMockSDK.closedTabs.removeAll()

			// Sweep 1 at +35 minutes dispatches probe 1.
			virtualNow = baseDate.addingTimeInterval(35 * 60)
			coordinator.runTabSleepSweep()
			precondition(RecoveryMockSDK.evaluatedScripts.count == 1)
			let firstProbeID = RecoveryMockSDK.evaluatedScripts[0].requestID

			// Sweep 2 at +35m + 6s expires probe 1, cancels it, and dispatches probe 2.
			virtualNow = baseDate.addingTimeInterval(35 * 60 + 6)
			coordinator.runTabSleepSweep()
			precondition(RecoveryMockSDK.evaluatedScripts.count == 2)
			let secondProbeID = RecoveryMockSDK.evaluatedScripts[1].requestID
			precondition(secondProbeID != firstProbeID)

			// Late result for probe 1 must neither sleep the tab nor evict probe 2.
			RecoveryMockSDK.emitScriptResult(
				tab: idleHandle,
				profile: profileHandle,
				requestID: firstProbeID,
				text: #"{"scrollX":10,"scrollY":20,"hasPiP":false,"hasUnsavedDraft":false}"#
			)
			precondition(!RecoveryMockSDK.closedTabs.contains(idleHandle),
			             "late result for timed-out probe must not put tab to sleep")
			precondition(coordinator.liveHandle(for: idleTab.id) == idleHandle)

			// Result for probe 2 still succeeds because probe 1 did not evict it.
			RecoveryMockSDK.emitScriptResult(
				tab: idleHandle,
				profile: profileHandle,
				requestID: secondProbeID,
				text: #"{"scrollX":42,"scrollY":84,"hasPiP":false,"hasUnsavedDraft":false}"#
			)
			precondition(RecoveryMockSDK.closedTabs.contains(idleHandle),
			             "second probe must remain intact and put tab to sleep")
			let slept = coordinator.snapshot.items.first(where: { $0.id == idleTab.id })!
			precondition(slept.isSleeping && slept.savedScrollPosition == SavedScrollPosition(x: 42, y: 84))
		}

		// Part B: Direct TabSleepManager check where delegate delivers stale closure without tracker filtering.
		let delegate = StaleProbeMockDelegate(now: { virtualNow })
		virtualNow = baseDate
		let item = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Idle", currentURL: "https://idle.example/", sortOrder: 0,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		delegate.items = [item]
		delegate.tabHandles = [item.id: 77]

		let manager = TabSleepManager(now: { virtualNow }, sweepIntervalSeconds: 30, probeTimeoutSeconds: 5)
		manager.delegate = delegate

		virtualNow = baseDate.addingTimeInterval(35 * 60)
		manager.runSweep()
		precondition(delegate.dispatchedProbes.count == 1)
		let probe1 = delegate.dispatchedProbes[0]

		virtualNow = baseDate.addingTimeInterval(35 * 60 + 6)
		manager.runSweep()
		precondition(delegate.cancelledRequestIDs == [probe1.requestID],
		             "timed-out probe must cancel its script request via delegate")
		precondition(delegate.dispatchedProbes.count == 2)
		let probe2 = delegate.dispatchedProbes[1]

		// Invoke probe 1's completion late with valid payload; probe 2 must NOT be evicted or satisfied.
		probe1.completion(.succeeded(#"{"scrollX":1,"scrollY":2,"hasPiP":false,"hasUnsavedDraft":false}"#))
		precondition(delegate.committedSleeps.isEmpty,
		             "late completion of stale probe must not trigger sleep")

		probe2.completion(.succeeded(#"{"scrollX":50,"scrollY":99,"hasPiP":false,"hasUnsavedDraft":false}"#))
		precondition(delegate.committedSleeps.count == 1,
		             "newer in-flight probe must not be evicted by stale probe completion")
		precondition(delegate.committedSleeps[0].savedScroll == SavedScrollPosition(x: 50, y: 99))
	}

	// MARK: - Test 6: Crashed Background Tab Sleep Eligibility

	static func testCrashedBackgroundTabIsNeverPutToSleep() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
		var virtualNow = baseDate

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0, createdAt: baseDate)
		let activeTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Active", currentURL: "https://active.example/", sortOrder: 0,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let crashedInteractiveTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Crashed Interactive", currentURL: "https://crashed.example/", sortOrder: 1,
			createdAt: baseDate, lastActiveAt: baseDate
		)
		let crashedBlankTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Crashed Blank", currentURL: "about:blank", sortOrder: 2,
			createdAt: baseDate, lastActiveAt: baseDate
		)

		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(activeTab)
		try! store.insertItem(crashedInteractiveTab)
		try! store.insertItem(crashedBlankTab)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)
			coordinator.activateItem(crashedInteractiveTab.id)
			coordinator.activateItem(crashedBlankTab.id)
			coordinator.activateItem(activeTab.id)

			let crashedHandle = coordinator.liveHandle(for: crashedInteractiveTab.id)!
			let crashedBlankHandle = coordinator.liveHandle(for: crashedBlankTab.id)!

			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: crashedHandle,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: crashedBlankHandle,
				code: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)
			)

			coordinator.setTabSleepSchedule(.thirtyMinutes)
			RecoveryMockSDK.evaluatedScripts.removeAll()
			RecoveryMockSDK.closedTabs.removeAll()

			virtualNow = baseDate.addingTimeInterval(45 * 60)
			coordinator.runTabSleepSweep()

			precondition(RecoveryMockSDK.evaluatedScripts.isEmpty,
			             "crashed background tabs must not be probed for sleep")
			precondition(!RecoveryMockSDK.closedTabs.contains(crashedHandle),
			             "tab_close must not be called for crashed background interactive tab")
			precondition(!RecoveryMockSDK.closedTabs.contains(crashedBlankHandle),
			             "tab_close must not be called for crashed background about:blank tab")
			precondition(coordinator.recoveryState(for: crashedInteractiveTab.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)),
			             "crashed recovery state must be preserved")
			precondition(coordinator.recoveryState(for: crashedBlankTab.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)),
			             "OOM recovery state on about:blank tab must be preserved")
			precondition(coordinator.snapshot.items.first(where: { $0.id == crashedInteractiveTab.id })?.isSleeping == false)
			precondition(coordinator.snapshot.items.first(where: { $0.id == crashedBlankTab.id })?.isSleeping == false)
		}
	}

	// MARK: - Test 7: Reset To Anchor On Sleeping Tab

	static func testResetItemToAnchorOnSleepingTabClearsSavedScroll() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let sleepingPinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Pinned Article",
			anchorURL: "https://anchor.example/",
			currentURL: "https://drifted.example/deep-page",
			sortOrder: 0,
			savedScrollX: 45,
			savedScrollY: 920,
			isSleeping: true
		)

		let seedStore = try! WorkspaceStore(databaseURL: dbURL)
		try! seedStore.createProfile(profile)
		try! seedStore.createSpace(space)
		try! seedStore.insertItem(sleepingPinned)
		try! seedStore.setActiveSpace(id: space.id)
		seedStore.close()

		let store = try! WorkspaceStore(databaseURL: dbURL)
		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)

			RecoveryMockSDK.createdTabs.removeAll()
			RecoveryMockSDK.evaluatedScripts.removeAll()

			coordinator.resetItemToAnchor(sleepingPinned.id)
			let handle = coordinator.liveHandle(for: sleepingPinned.id)!

			let resetItem = coordinator.snapshot.items.first(where: { $0.id == sleepingPinned.id })!
			precondition(!resetItem.isSleeping, "resetItemToAnchor must clear isSleeping")
			precondition(resetItem.savedScrollPosition == nil,
			             "resetItemToAnchor on sleeping tab must clear savedScrollPosition")

			RecoveryMockSDK.emit(
				RI_NAVIGATION_FINISHED,
				profile: profileHandle,
				tab: handle,
				url: "https://anchor.example/"
			)
			precondition(
				!RecoveryMockSDK.evaluatedScripts.contains(where: { $0.script.contains("window.scrollTo") }),
				"waking onto anchorURL after resetItemToAnchor must not inject prior URL scroll offset"
			)

			let verifyStore = try! WorkspaceStore(databaseURL: dbURL)
			let persisted = try! verifyStore.loadSnapshot().items.first(where: { $0.id == sleepingPinned.id })!
			verifyStore.close()
			precondition(!persisted.isSleeping && persisted.savedScrollPosition == nil,
			             "resetItemToAnchor must clear sleeping and savedScrollPosition in SQLite")
		}
	}

	// MARK: - Test 8: Non-Finite & Negative Scroll Values

	static func testNonFiniteAndNegativeScrollValuesHandledSafely() {
		precondition(BrowserSessionCoordinator.scrollRestoreScript(for: SavedScrollPosition(x: .nan, y: 10)) == nil,
		             "NaN scrollX must be ignored")
		precondition(BrowserSessionCoordinator.scrollRestoreScript(for: SavedScrollPosition(x: 10, y: .nan)) == nil,
		             "NaN scrollY must be ignored")
		precondition(BrowserSessionCoordinator.scrollRestoreScript(for: SavedScrollPosition(x: .infinity, y: 10)) == nil,
		             "Infinity scrollX must be ignored")
		precondition(BrowserSessionCoordinator.scrollRestoreScript(for: SavedScrollPosition(x: 10, y: -.infinity)) == nil,
		             "-Infinity scrollY must be ignored")
		precondition(BrowserSessionCoordinator.scrollRestoreScript(for: SavedScrollPosition(x: -25, y: 40)) == "window.scrollTo(0.0, 40.0);",
		             "negative scroll coordinates must clamp to 0")

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let infScrollTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Infinity Scroll",
			currentURL: "https://inf.example/",
			sortOrder: 0,
			savedScrollX: .infinity,
			savedScrollY: 120,
			isSleeping: true
		)
		let negScrollTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Negative Scroll",
			currentURL: "https://neg.example/",
			sortOrder: 1,
			savedScrollX: -12,
			savedScrollY: -3,
			isSleeping: true
		)

		let seedStore = try! WorkspaceStore(databaseURL: dbURL)
		try! seedStore.createProfile(profile)
		try! seedStore.createSpace(space)
		try! seedStore.insertItem(infScrollTab)
		try! seedStore.insertItem(negScrollTab)
		try! seedStore.setActiveSpace(id: space.id)
		seedStore.close()

		let store = try! WorkspaceStore(databaseURL: dbURL)
		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)

			RecoveryMockSDK.evaluatedScripts.removeAll()
			coordinator.activateItem(infScrollTab.id)
			let infHandle = coordinator.liveHandle(for: infScrollTab.id)!
			RecoveryMockSDK.emit(
				RI_NAVIGATION_FINISHED,
				profile: profileHandle,
				tab: infHandle,
				url: "https://inf.example/"
			)
			precondition(
				!RecoveryMockSDK.evaluatedScripts.contains(where: { $0.tab == infHandle && $0.script.contains("window.scrollTo") }),
				"non-finite scroll position must not invoke window.scrollTo"
			)
			let wokenInf = coordinator.snapshot.items.first(where: { $0.id == infScrollTab.id })!
			precondition(!wokenInf.isSleeping && wokenInf.savedScrollPosition == nil)

			RecoveryMockSDK.evaluatedScripts.removeAll()
			coordinator.activateItem(negScrollTab.id)
			let negHandle = coordinator.liveHandle(for: negScrollTab.id)!
			RecoveryMockSDK.emit(
				RI_NAVIGATION_FINISHED,
				profile: profileHandle,
				tab: negHandle,
				url: "https://neg.example/"
			)
			precondition(
				RecoveryMockSDK.evaluatedScripts.contains(where: {
					$0.tab == negHandle && $0.script == "window.scrollTo(0.0, 0.0);"
				}),
				"negative scroll coordinates must clamp to 0.0 during restoration"
			)
		}
	}

	// MARK: - Test 9: Crash Precedence & Failed Reload

	static func testSynchronousHeartbeatAndFailedReloadPreserveRecoveryState() {
		let targetID = UUID()
		let monitor = TabRecoveryMonitor()
		let spyDelegate = RecoveryMonitorSpyDelegate()
		monitor.delegate = spyDelegate

		// Crashed state takes precedence over unresponsive/responsive events.
		monitor.markCrashed(itemID: targetID, reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
		monitor.markUnresponsive(itemID: targetID)
		precondition(monitor.state(for: targetID) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
		monitor.markResponsive(itemID: targetID)
		precondition(monitor.state(for: targetID) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
		monitor.waitForUnresponsiveTab(itemID: targetID)
		precondition(spyDelegate.waitedItemIDs.isEmpty)

		// Unresponsive -> Wait triggers delegate callback once.
		monitor.clearState(for: targetID)
		monitor.markUnresponsive(itemID: targetID)
		precondition(monitor.state(for: targetID) == .unresponsive)
		monitor.waitForUnresponsiveTab(itemID: targetID)
		precondition(monitor.state(for: targetID) == .healthy)
		precondition(spyDelegate.waitedItemIDs == [targetID])

		// Failed reloadItem (both tab_reload and fallback tab_create fail) must preserve .crashed state.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Tab A", currentURL: "https://a.example/", sortOrder: 0
		)
		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.insertItem(tabA)
		try! store.setActiveSpace(id: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			RecoveryMockSDK.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleA,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			precondition(coordinator.recoveryState(for: tabA.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))

			RecoveryMockSDK.failNextReload = true
			RecoveryMockSDK.failNextCreate = true
			coordinator.reloadItem(tabA.id)

			precondition(coordinator.recoveryState(for: tabA.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)),
			             "failed reload and failed tab recreation must preserve crashed state")
			precondition(coordinator.stageRecoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
		}
	}

	// MARK: - Test 10: Intentional Close Tracking Bounded & Consumed

	static func testIntentionalClosingHandlesBoundedAndConsumed() {
		let sessionState = WorkspaceSessionState()
		sessionState.tabRuntime.markIntentionalClose(42)
		precondition(sessionState.tabRuntime.intentionalClosingHandles.contains(42))
		precondition(sessionState.tabRuntime.consumeIntentionalClose(42))
		precondition(!sessionState.tabRuntime.intentionalClosingHandles.contains(42))
		precondition(!sessionState.tabRuntime.consumeIntentionalClose(42))

		for handle in ri_handle(100)...ri_handle(500) {
			sessionState.tabRuntime.markIntentionalClose(handle)
		}
		precondition(sessionState.tabRuntime.intentionalClosingHandles.count == 256,
		             "intentionalClosingHandles must remain bounded at 256")
		precondition(!sessionState.tabRuntime.intentionalClosingHandles.contains(100),
		             "oldest handles must be pruned once cap is exceeded")
		precondition(sessionState.tabRuntime.intentionalClosingHandles.contains(500),
		             "most recent handles must be retained")
	}

	// MARK: - Test 11: Manual Tab Sleep (Context Menu Action & Customizable Shortcut)

	static func testManualTabSleepContextActionAndCustomizableShortcut() {
		let suiteName = "org.riarc.tests.manualsleep.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let descriptor = BrowserPreferences.defaultShortcutDescriptors.first { $0.id == "sleepTab" }
		precondition(descriptor != nil && descriptor?.command == .sleepTab && descriptor?.isCustomizable == true)
		precondition(prefs.effectiveBinding(forCommandID: "sleepTab") == .unassigned)

		let customSleepBinding = ShortcutBinding(keyEquivalent: "z", modifiers: [.control, .option])
		prefs.setCustomShortcut(customSleepBinding, for: "sleepTab")
		precondition(prefs.effectiveBinding(forCommandID: "sleepTab") == customSleepBinding)

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Tab A",
			currentURL: "https://a.example/",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Tab B",
			anchorURL: "https://b.example/",
			currentURL: "https://b.example/docs",
			sortOrder: 0
		)
		let store = try! WorkspaceStore(databaseURL: tempDir.appendingPathComponent("manual-sleep.sqlite"))
		try! store.applyImport(profiles: [profile], spaces: [space], items: [tabA, tabB], setActiveSpaceID: space.id)

		RecoveryMockSDK.reset()
		var api = RecoveryMockSDK.makeAPI()
		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }

			let menuController = MainMenuController.install(with: coordinator, preferences: prefs)
			let tabsMenu = menuController.mainMenu.items.compactMap(\.submenu).first { $0.title == "Tabs" }!
			let sleepMenuItem = tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .sleepTab }!
			precondition(sleepMenuItem.title == "Sleep Tab")
			precondition(
				sleepMenuItem.keyEquivalent == "z" && sleepMenuItem.keyEquivalentModifierMask == [.control, .option],
				"Tabs -> Sleep Tab menu item must reflect customized shortcut"
			)

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			RecoveryMockSDK.emit(RI_PROFILE_READY, profile: profileHandle)
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)

			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!
			precondition(coordinator.canPerform(.sleepTab))

			// 1. Sleeping background tab via sidebar action puts only that tab to sleep without changing active tab.
			coordinator.sidebarView.model.sleepItem(tabB.id)
			precondition(RecoveryMockSDK.closedTabs.contains(handleB))
			precondition(coordinator.liveHandle(for: tabB.id) == nil)
			precondition(coordinator.snapshot.items.first(where: { $0.id == tabB.id })?.isSleeping == true)
			precondition(coordinator.activeItem?.id == tabA.id && coordinator.liveHandle(for: tabA.id) == handleA)

			// Calling sleepItem again on an already-sleeping tab is a safe no-op.
			precondition(!coordinator.sleepItem(tabB.id))

			// Waking Tab B restores live handle and clears isSleeping while preserving currentURL.
			coordinator.activateItem(tabB.id)
			let wokenHandleB = coordinator.liveHandle(for: tabB.id)!
			precondition(coordinator.snapshot.items.first(where: { $0.id == tabB.id })?.isSleeping == false)
			precondition(coordinator.activeItem?.id == tabB.id)

			// 2. Triggering custom keyboard shortcut on ArcWindow sleeps the active tab and switches to the next live tab (Tab A).
			let sleepKeyEvent = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [.control, .option],
				timestamp: 0,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				characters: "z",
				charactersIgnoringModifiers: "z",
				isARepeat: false,
				keyCode: 6
			)!
			precondition(coordinator.window.performKeyEquivalent(with: sleepKeyEvent))
			precondition(RecoveryMockSDK.closedTabs.contains(wokenHandleB))
			precondition(coordinator.liveHandle(for: tabB.id) == nil)
			precondition(coordinator.snapshot.items.first(where: { $0.id == tabB.id })?.isSleeping == true)
			precondition(coordinator.activeItem?.id == tabA.id,
			             "sleeping the active tab must switch focus to the next live tab")

			// 3. Sleeping the last remaining live tab detaches the stage cleanly and disables .sleepTab until woken.
			coordinator.perform(.sleepTab)
			precondition(RecoveryMockSDK.closedTabs.contains(handleA))
			precondition(coordinator.liveHandle(for: tabA.id) == nil)
			precondition(coordinator.snapshot.items.first(where: { $0.id == tabA.id })?.isSleeping == true)
			precondition(coordinator.activeItem == nil)
			precondition(!coordinator.canPerform(.sleepTab))
		}
	}
}

private final class StaleProbeMockDelegate: TabSleepDelegate {
	struct DispatchedProbe {
		let itemID: UUID
		let tabHandle: ri_handle
		let requestID: UInt64
		let completion: (ScriptEvaluationOutcome) -> Void
	}

	private let now: () -> Date
	private var nextRequestID: UInt64 = 100
	var items: [SidebarItemRecord] = []
	var tabHandles: [UUID: ri_handle] = [:]
	var dispatchedProbes: [DispatchedProbe] = []
	var cancelledRequestIDs: [UInt64] = []
	var committedSleeps: [(itemID: UUID, tabHandle: ri_handle, savedScroll: SavedScrollPosition?)] = []

	init(now: @escaping () -> Date) {
		self.now = now
	}

	func sleepEvaluationSnapshot() -> TabSleepEvaluationSnapshot {
		TabSleepEvaluationSnapshot(
			schedule: .thirtyMinutes,
			activeItemID: nil,
			activeAttachedHandle: nil,
			items: items,
			tabHandles: tabHandles,
			loadingItemIDs: [],
			exemptions: [:]
		)
	}

	func dispatchSleepProbe(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> SleepProbeDispatchResult {
		let requestID = nextRequestID
		nextRequestID += 1
		dispatchedProbes.append(DispatchedProbe(
			itemID: itemID,
			tabHandle: tabHandle,
			requestID: requestID,
			completion: completion
		))
		return .dispatched(requestID: requestID)
	}

	func cancelScriptRequest(_ requestID: UInt64) {
		cancelledRequestIDs.append(requestID)
	}

	func commitTabSleep(itemID: UUID, tabHandle: ri_handle, savedScroll: SavedScrollPosition?) {
		committedSleeps.append((itemID, tabHandle, savedScroll))
		tabHandles.removeValue(forKey: itemID)
	}
}

private final class RecoveryMonitorSpyDelegate: TabRecoveryMonitorDelegate {
	var waitedItemIDs: [UUID] = []

	func requestWaitForUnresponsiveTab(itemID: UUID) {
		waitedItemIDs.append(itemID)
	}

	func recoveryStateDidChange(for itemID: UUID) {}
}

private enum RecoveryMockSDK {
	struct ScriptCall {
		let tab: ri_handle
		let requestID: UInt64
		let script: String
	}

	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 10
	static var liveTabs: Set<ri_handle> = []
	static var createdTabs: [ri_handle] = []
	static var closedTabs: [ri_handle] = []
	static var reloadedTabs: [ri_handle] = []
	static var waitedTabs: [ri_handle] = []
	static var navigations: [(tab: ri_handle, url: String)] = []
	static var attachedParents: [ri_handle: NSView] = [:]
	static var evaluatedScripts: [ScriptCall] = []
	static var failNextReload = false
	static var failNextCreate = false

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 10
		liveTabs.removeAll()
		createdTabs.removeAll()
		closedTabs.removeAll()
		reloadedTabs.removeAll()
		waitedTabs.removeAll()
		navigations.removeAll()
		attachedParents.removeAll()
		evaluatedScripts.removeAll()
		failNextReload = false
		failNextCreate = false
	}

	static func emit(
		_ type: ri_event_type,
		profile: ri_handle = 1,
		tab: ri_handle = 0,
		code: Int32 = Int32(RI_OK.rawValue),
		booleanFlag: Int32 = 0,
		url: String? = nil
	) {
		let deliver: (UnsafePointer<CChar>?) -> Void = { urlPtr in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = type
			event.profile = profile
			event.tab = tab
			event.code = code
			event.boolean_flag = booleanFlag
			event.url = urlPtr
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
		if let url {
			url.withCString { deliver($0) }
		} else {
			deliver(nil)
		}
	}

	static func emitScriptResult(tab: ri_handle, profile: ri_handle, requestID: UInt64, code: Int32 = 0, text: String) {
		text.withCString { textPtr in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_SCRIPT_RESULT
			event.profile = profile
			event.tab = tab
			event.request_id = requestID
			event.code = code
			event.text = textPtr
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.get_info = { info in
			guard let info else { return RI_INVALID_ARGUMENT }
			info.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			info.pointee.api_version = RI_API_VERSION_2
			info.pointee.capabilities = UInt64(RI_CAP_NATIVE_VIEW | RI_CAP_JAVASCRIPT | RI_CAP_FAVICON | RI_CAP_AUDIO_MONITOR)
			return RI_OK
		}
		api.set_event_callback = { callback, context in
			RecoveryMockSDK.callback = callback
			RecoveryMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			outProfile?.pointee = 1
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			outSession?.pointee = 99
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.tab_create = { _, _, outTab in
			if RecoveryMockSDK.failNextCreate {
				RecoveryMockSDK.failNextCreate = false
				return RI_FAILED
			}
			let handle = RecoveryMockSDK.nextHandle
			RecoveryMockSDK.nextHandle += 1
			RecoveryMockSDK.liveTabs.insert(handle)
			RecoveryMockSDK.createdTabs.append(handle)
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			precondition(RecoveryMockSDK.liveTabs.contains(handle), "tab_close must target live handle")
			RecoveryMockSDK.liveTabs.remove(handle)
			RecoveryMockSDK.closedTabs.append(handle)
			return RI_OK
		}
		api.tab_attach = { handle, viewPtr in
			if let viewPtr {
				let view = Unmanaged<NSView>.fromOpaque(viewPtr).takeUnretainedValue()
				RecoveryMockSDK.attachedParents[handle] = view
			}
			return RI_OK
		}
		api.tab_detach = { _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_navigate = { handle, urlPtr in
			let url = urlPtr.map { String(cString: $0) } ?? ""
			RecoveryMockSDK.navigations.append((handle, url))
			return RI_OK
		}
		api.tab_reload = { handle, _ in
			if RecoveryMockSDK.failNextReload {
				RecoveryMockSDK.failNextReload = false
				return RI_FAILED
			}
			RecoveryMockSDK.reloadedTabs.append(handle)
			return RI_OK
		}
		api.tab_wait_for_renderer = { handle in
			RecoveryMockSDK.waitedTabs.append(handle)
			return RI_OK
		}
		api.tab_evaluate_javascript = { handle, requestID, scriptPtr in
			let script = scriptPtr.map { String(cString: $0) } ?? ""
			RecoveryMockSDK.evaluatedScripts.append(ScriptCall(tab: handle, requestID: requestID, script: script))
			return RI_OK
		}
		return api
	}
}
