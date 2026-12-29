import AppKit
import Foundation

enum Phase3CMultiWindowTests {
	static func runAll() {
		testTwoWindowsIndependentSpacesAndDeterministicEventWindowRouter()
		testAtomicAdoptTabWarmPoolDevToolsModalTransferAndAutoReclaim()
		testSameSpaceSplitGroupAdoptionAndSingleVsAllBringHereReclaim()
		testProcessScopedUndockedDevToolsAndPopupSurviveWindowAClose()
		testProfileSwitchEvictsWarmPoolEnforcesSingleHostAndAllowsProfileClose()
		testHTTPAuthNotifyFalseTransferAndMultiWindowUniversalUndoAndRouting()
	}

	// MARK: - 1. Independent Spaces + EventWindowRouter Deterministic Priority

	private static func testTwoWindowsIndependentSpacesAndDeterministicEventWindowRouter() {
		try! TestBrowserHarness.run { harness in
			let defaultProfile = harness.state.snapshot.profiles[0]
			let space1 = harness.state.snapshot.spaces[0]
			let space2 = try harness.createSpace(in: defaultProfile.id, name: "Work")
			let space3 = try harness.createSpace(in: defaultProfile.id, name: "Background Space")
			let profileHandle = harness.openProfileAndMarkReady(defaultProfile.id)

			let tab1 = try harness.createTab(in: space1.id, title: "Tab 1", url: "https://one.example/")
			let tab2 = try harness.createTab(in: space2.id, title: "Tab 2", url: "https://two.example/")
			let tab3 = try harness.createTab(in: space3.id, title: "Tab 3", url: "https://three.example/")
			let bgTabInSpace2 = try harness.createTab(in: space2.id, title: "BG Space 2", url: "https://two-bg.example/")

			let winA = harness.openWindow(spaceID: space1.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space2.id, makeActive: false)
			winA.selectItem(tab1.item.id)
			winB.selectItem(tab2.item.id)

			// Independent Spaces & independent per-Space active items.
			precondition(winA.activeSpaceID == space1.id && winB.activeSpaceID == space2.id)
			precondition(winA.activeItemID == tab1.item.id && winB.activeItemID == tab2.item.id)

			// Priority 1: Attached window owning `tab != 0`.
			let route1 = harness.eventWindowRouter.route(
				tabHandle: tab2.handle!,
				profileHandle: profileHandle,
				eventType: RI_JS_DIALOG_REQUESTED
			)
			precondition(route1 == EventWindowRoute(windowID: winB.id, reason: .attachedTabOwner, shouldRevealTab: false))

			// Priority 2: Unattached background tab in Space 2 -> routes to Window B displaying Space 2 with `shouldRevealTab == true`.
			let route2 = harness.eventWindowRouter.route(
				tabHandle: bgTabInSpace2.handle!,
				profileHandle: profileHandle,
				eventType: RI_AUTH_REQUESTED
			)
			precondition(route2 == EventWindowRoute(windowID: winB.id, reason: .displayingTabSpace, shouldRevealTab: true))

			// Priority 3: Unattached tab in Space 3 (not displayed by any window) -> routes to active SdkBrowserHost (Window A).
			harness.windowManager.markWindowActive(winA.id)
			let route3 = harness.eventWindowRouter.route(
				tabHandle: tab3.handle!,
				profileHandle: profileHandle,
				eventType: RI_PERMISSION_REQUESTED
			)
			precondition(route3 == EventWindowRoute(windowID: winA.id, reason: .activeProfileHost, shouldRevealTab: true))

			// `tab == 0` MV3 service worker popup & extension prompt route to active profile host.
			let mv3PopupRoute = harness.eventWindowRouter.route(
				tabHandle: 0,
				profileHandle: profileHandle,
				eventType: RI_POPUP_CREATED
			)
			precondition(mv3PopupRoute == EventWindowRoute(windowID: winA.id, reason: .activeProfileHost, shouldRevealTab: false))

			let extPromptRoute = harness.eventWindowRouter.route(
				tabHandle: 0,
				profileHandle: profileHandle,
				eventType: RI_EXTENSION_PROMPT_REQUESTED
			)
			precondition(extPromptRoute == EventWindowRoute(windowID: winA.id, reason: .activeProfileHost, shouldRevealTab: false))

			// Priority 4: Unknown profile (`profile == 0`) falls back to most recently active window.
			harness.windowManager.markWindowActive(winB.id)
			let fallbackRoute = harness.eventWindowRouter.route(
				tabHandle: 0,
				profileHandle: 0,
				eventType: RI_POPUP_CREATED
			)
			precondition(fallbackRoute == EventWindowRoute(windowID: winB.id, reason: .mostRecentlyActiveWindow, shouldRevealTab: false))
		}
	}

	// MARK: - 2. Atomic adoptTab: Warm Pool, Docked DevTools, notify:false Modals, Destination-First Sync, Auto-Reclaim

	private static func testAtomicAdoptTabWarmPoolDevToolsModalTransferAndAutoReclaim() {
		try! TestBrowserHarness.run { harness in
			let profileID = harness.state.snapshot.profiles[0].id
			let space = harness.state.snapshot.spaces[0]
			let profileHandle = harness.openProfileAndMarkReady(profileID)

			let tabA = try harness.createTab(in: space.id, title: "Alpha", url: "https://alpha.example/")
			let tabB = try harness.createTab(in: space.id, title: "Beta", url: "https://beta.example/")
			let tabC = try harness.createTab(in: space.id, title: "Gamma", url: "https://gamma.example/")
			let handleA = tabA.handle!
			let handleB = tabB.handle!

			let winA = harness.openWindow(spaceID: space.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space.id, makeActive: false)
			let winAHostHandle = harness.windowTabPartitioner.windowHandle(for: winA.id, profileID: profileID)!
			let winBHostHandle = harness.windowTabPartitioner.windowHandle(for: winB.id, profileID: profileID)!

			// Put `tabB` into Window A's warm pool by selecting `tabB` then switching Window A to `tabA`.
			winA.selectItem(tabB.item.id)
			winA.selectItem(tabA.item.id)
			let opaqueHandleB = EngineTabHandle(rawValue: handleB)
			precondition(winA.stageReconciler.isWarmPooled(opaqueHandleB), "tabB must be in Window A's warm pool")

			// Adopting warm-pooled `tabB` into Window B strips it from Window A's warm pool and calls `tab_detach`.
			harness.host.resetRecordedCalls()
			let warmAdopt = harness.windowManager.adoptTab(tabB.item.id, into: winB.id)
			precondition(warmAdopt.succeeded && warmAdopt.didDetachFromWarmPool)
			precondition(!winA.stageReconciler.isWarmPooled(opaqueHandleB), "tabB must be stripped from Window A warm pool")
			precondition(harness.host.detachCalls.contains(handleB), "hidden warm-pool subview must call tab_detach")

			// Now set up docked DevTools + HTML5 fullscreen + context menu + JS Dialog on `tabA` in Window A.
			let dockedState = SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .right,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: 0, y: 0, width: 520, height: 700)
			)
			let opaqueHandleA = EngineTabHandle(rawValue: handleA)
			harness.state.tabRuntime.setDevToolsState(dockedState, forHandle: handleA)
			winA.stageReconciler.syncDockedDevTools(forTab: opaqueHandleA, state: dockedState, in: winA.layout.stage.webHostView)
			precondition(winA.layout.stage.webHostView.devtoolsState == dockedState)

			winA.stageReconciler.setHTML5FullScreen(active: true, forTab: opaqueHandleA, targetItemID: tabA.item.id, layout: winA.layout)
			var cancelledContextMenus: [EngineTabHandle] = []
			winA.onCancelContextMenuForTab = { cancelledContextMenus.append($0) }

			// Present an active JS dialog on `tabA` in Window A.
			let jsEvent = EngineEvent(
				type: RI_JS_DIALOG_REQUESTED,
				profile: profileHandle,
				tab: handleA,
				requestID: 901,
				url: "https://alpha.example/",
				jsDialog: SDKJsDialog(type: .alert, origin: "https://alpha.example/", message: "Keep alive")
			)
			harness.appCore.webPlatformModalController.handleJsDialogRequested(jsEvent, in: winA.window)
			precondition(harness.appCore.webPlatformModalController.activeJsDialogModalRequestID == 901)
			precondition(ArcModalPresenter.isPresented(in: winA.window))

			// Execute atomic `adoptTab(tabA -> winB)`.
			harness.host.resetRecordedCalls()
			let adoptResult = harness.windowManager.adoptTab(tabA.item.id, into: winB.id)
			precondition(adoptResult.succeeded && adoptResult.didTransferDockedDevTools)
			precondition(adoptResult.transferredModal == TransferredWebPlatformModal(entry: .jsDialog(901), tabHandle: handleA))

			// Verify Step 2: fullscreen exited & context menu cancelled.
			precondition(harness.host.exitedFullscreenTabs.contains(handleA))
			precondition(cancelledContextMenus == [opaqueHandleA])

			// Verify Step 3: Window A's StageWebHostView explicitly reset to `.closed` (full bounds restored),
			// while Window B re-attached docked DevTools with DIP `inspectedBounds` framing!
			precondition(winA.layout.stage.webHostView.devtoolsState == .closed, "Window A must reset DevTools state to .closed")
			precondition(
				winA.layout.stage.webHostView.inspectedPageFrame == winA.layout.stage.webHostView.bounds,
				"Window A placeholder must not remain shrunk to stale inspectedBounds"
			)
			precondition(winB.layout.stage.webHostView.devtoolsState == dockedState, "Window B must re-attach docked DevTools")
			precondition(
				winB.layout.stage.webHostView.inspectedPageFrame.width == 520,
				"Window B must preserve docked DevTools DIP inspectedBounds framing"
			)
			let expectedWinBDevToolsID = ObjectIdentifier(winB.layout.stage.webHostView.devtoolsHostView)
			precondition(
				harness.host.devtoolsAttachCalls.contains { $0.tab == handleA && $0.parentViewID == expectedWinBDevToolsID },
				"Window B must call tab_attach_devtools onto its devtoolsHostView"
			)

			// Verify Step 4: ZERO `onCancel` / `tab_respond_js_dialog(accept: false)` fired; modal now presented in Window B!
			precondition(harness.host.jsDialogResponses.isEmpty, "notify: false modal transfer must NEVER fire onCancel")
			precondition(harness.appCore.webPlatformModalController.activeJsDialogModalRequestID == 901)
			precondition(!ArcModalPresenter.isPresented(in: winA.window))
			precondition(ArcModalPresenter.isPresented(in: winB.window))

			// Verify Step 5: Window A shows yielded placeholder & does NOT re-attach `tabA` on resize/reconcile!
			precondition(winA.viewport.isPaneYielded(tabA.item.id))
			precondition(winA.stageReconciler.isShowingYieldedPlaceholder(for: tabA.item.id))
			harness.host.resetRecordedCalls()
			winA.reconcileStage(focusActiveTab: false)
			precondition(!harness.host.attachCalls.contains(handleA), "reconcile in Window A must never re-attach a yielded tab")
			precondition(harness.windowManager.attachedWindowID(forTabHandle: opaqueHandleA) == winB.id)

			// Verify Step 7: Destination-first `window_sync_tabs` (Window B synced strictly BEFORE Window A)!
			harness.host.resetRecordedCalls()
			_ = harness.windowManager.adoptTab(tabA.item.id, into: winA.id)
			precondition(harness.host.windowSyncCalls.count >= 2)
			precondition(harness.host.windowSyncCalls[0].window == winAHostHandle, "destination Window A must sync FIRST")
			precondition(harness.host.windowSyncCalls[1].window == winBHostHandle, "source Window B must sync SECOND")

			// Re-adopt `tabA` back to Window B, then switch Window B away to `tabC` -> Window A must auto-reclaim `tabA`!
			_ = harness.windowManager.adoptTab(tabA.item.id, into: winB.id)
			precondition(winA.viewport.isPaneYielded(tabA.item.id))
			winB.selectItem(tabC.item.id)
			precondition(!winA.viewport.isPaneYielded(tabA.item.id), "switching Window B away from tabA must auto-reclaim it in Window A")
			precondition(!winA.stageReconciler.isShowingYieldedPlaceholder(for: tabA.item.id))
			precondition(harness.windowManager.attachedWindowID(forTabHandle: opaqueHandleA) == winA.id)

			// Re-adopt `tabA` to Window B, then CLOSE Window B -> Window A must auto-reclaim `tabA`!
			_ = harness.windowManager.adoptTab(tabA.item.id, into: winB.id)
			precondition(winA.viewport.isPaneYielded(tabA.item.id))
			harness.windowManager.closeWindow(winB.id)
			precondition(!winA.viewport.isPaneYielded(tabA.item.id), "closing Window B must auto-reclaim tabA in Window A")
			precondition(harness.windowManager.attachedWindowID(forTabHandle: opaqueHandleA) == winA.id)
		}
	}

	// MARK: - 3. Same-Space Split Group Adoption & Single-Pane vs All-Panes "Bring Here" (Impl TIGHTEN-4)

	private static func testSameSpaceSplitGroupAdoptionAndSingleVsAllBringHereReclaim() {
		try! TestBrowserHarness.run { harness in
			let space = harness.state.snapshot.spaces[0]
			let pane1 = try harness.createTab(in: space.id, title: "Left", url: "https://left.example/")
			let pane2 = try harness.createTab(in: space.id, title: "Right", url: "https://right.example/")
			let group = try harness.createSplitGroup(memberItemIDs: [pane1.item.id, pane2.item.id])

			let winA = harness.openWindow(spaceID: space.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space.id, makeActive: false)

			let pane1Handle = EngineTabHandle(rawValue: pane1.handle!)
			let pane2Handle = EngineTabHandle(rawValue: pane2.handle!)

			// Window A displays the 2-pane Split Group.
			winA.selectItem(pane1.item.id)
			precondition(winA.stageReconciler.isAttached(pane1Handle))
			precondition(winA.stageReconciler.isAttached(pane2Handle))
			precondition(winA.viewport.focusedSplitPaneItemID == pane1.item.id)

			// Window B selects the same Split Group -> adopts ALL panes atomically!
			winB.selectItem(pane2.item.id)
			precondition(winB.stageReconciler.isAttached(pane1Handle) && winB.stageReconciler.isAttached(pane2Handle))
			precondition(winB.viewport.focusedSplitPaneItemID == pane2.item.id)
			precondition(winA.viewport.isPaneYielded(pane1.item.id) && winA.viewport.isPaneYielded(pane2.item.id))
			precondition(winA.stageReconciler.isShowingYieldedPlaceholder(for: pane1.item.id))
			precondition(winA.stageReconciler.isShowingYieldedPlaceholder(for: pane2.item.id))
			precondition(winA.stageReconciler.yieldedPlaceholderView(for: pane1.item.id)?.showsBringAllButton == true)

			// Clicking "Bring Here" on pane 1 in Window A reclaims ONLY pane 1, leaving pane 2 live in Window B!
			winA.stageReconciler.yieldedPlaceholderView(for: pane1.item.id)?.triggerBringHere()
			precondition(!winA.viewport.isPaneYielded(pane1.item.id) && winA.viewport.isPaneYielded(pane2.item.id))
			precondition(winA.viewport.focusedSplitPaneItemID == pane1.item.id)
			precondition(harness.windowManager.attachedWindowID(forTabHandle: pane1Handle) == winA.id)
			precondition(harness.windowManager.attachedWindowID(forTabHandle: pane2Handle) == winB.id)
			precondition(winB.viewport.isPaneYielded(pane1.item.id) && !winB.viewport.isPaneYielded(pane2.item.id))
			precondition(winB.stageReconciler.isShowingYieldedPlaceholder(for: pane1.item.id))
			precondition(!winB.stageReconciler.isShowingYieldedPlaceholder(for: pane2.item.id))

			// Clicking "Bring All Panes Here" in Window A reclaims the entire Split Group `G` atomically!
			winA.stageReconciler.yieldedPlaceholderView(for: pane2.item.id)?.triggerBringAllPanesHere()
			precondition(winA.viewport.yieldedPaneItemIDs.isEmpty)
			precondition(harness.windowManager.attachedWindowID(forTabHandle: pane1Handle) == winA.id)
			precondition(harness.windowManager.attachedWindowID(forTabHandle: pane2Handle) == winA.id)
			precondition(winB.viewport.isPaneYielded(pane1.item.id) && winB.viewport.isPaneYielded(pane2.item.id))
			precondition(group.id == pane1.item.splitGroupID || winA.activeSplitGroup?.id == group.id)
		}
	}

	// MARK: - 4. Process-Scoped Undocked DevTools & Standalone Popup Survive Window A Close

	private static func testProcessScopedUndockedDevToolsAndPopupSurviveWindowAClose() {
		try! TestBrowserHarness.run { harness in
			let profileID = harness.state.snapshot.profiles[0].id
			let space = harness.state.snapshot.spaces[0]
			let tab = try harness.createTab(in: space.id, title: "Inspected", url: "https://inspect.example/")
			let handle = tab.handle!

			let winA = harness.openWindow(spaceID: space.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space.id, makeActive: false)
			winA.selectItem(tab.item.id)

			let opaqueHandle = EngineTabHandle(rawValue: handle)
			let popupHandle = EngineTabHandle(rawValue: handle + 999)

			// Register process-scoped undocked DevTools and a standalone popup for `handle` in WindowManager.
			let devToolsController = DevToolsWindowController(
				tabHandle: opaqueHandle,
				urlString: "https://inspect.example/",
				preferences: harness.preferences,
				showWindow: false
			)
			let popupController = StandalonePopupWindowController(
				tabHandle: popupHandle,
				profileID: profileID,
				urlString: "https://popup.example/",
				title: "Auth Popup",
				showWindow: false
			)
			harness.windowManager.registerUndockedDevTools(devToolsController, forTab: opaqueHandle)
			harness.windowManager.registerStandalonePopup(popupController, forTab: popupHandle)

			// Window B adopts `tab`, then Window A closes.
			let adoptResult = harness.windowManager.adoptTab(tab.item.id, into: winB.id)
			precondition(adoptResult.succeeded)
			harness.windowManager.closeWindow(winA.id)

			// Process-scoped undocked DevTools and standalone popup MUST survive Window A closing!
			precondition(harness.windowManager.undockedDevTools(forTab: opaqueHandle) === devToolsController)
			precondition(!devToolsController.isClosingProgrammatically, "closing Window A must never close Window B's undocked DevTools")
			precondition(harness.windowManager.standalonePopup(forTab: popupHandle) === popupController)
			precondition(!popupController.isClosingProgrammatically, "closing Window A must never close standalone popups")
			precondition(harness.windowManager.attachedWindowID(forTabHandle: opaqueHandle) == winB.id)
		}
	}

	// MARK: - 5. Profile Switch Warm Pool Eviction, At-Most-1 Host, & profile_close Cleanup

	private static func testProfileSwitchEvictsWarmPoolEnforcesSingleHostAndAllowsProfileClose() {
		try! TestBrowserHarness.run { harness in
			let profile1 = harness.state.snapshot.profiles[0]
			let space1 = harness.state.snapshot.spaces[0]
			let p1Handle = harness.openProfileAndMarkReady(profile1.id)

			let p2 = try harness.createProfile(name: "Personal", engineKey: "personal-p2")
			let p2Handle = p2.handle!

			let tab1A = try harness.createTab(in: space1.id, title: "P1-A", url: "https://p1a.example/")
			let tab1B = try harness.createTab(in: space1.id, title: "P1-B", url: "https://p1b.example/")
			let tab2A = try harness.createTab(in: p2.space.id, title: "P2-A", url: "https://p2a.example/")

			let winA = harness.openWindow(spaceID: space1.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space1.id, makeActive: false)

			let tab1BOpaque = EngineTabHandle(rawValue: tab1B.handle!)

			// Put `tab1B` into Window A's warm pool while active on Profile 1.
			winA.selectItem(tab1B.item.id)
			winA.selectItem(tab1A.item.id)
			precondition(winA.stageReconciler.isWarmPooled(tab1BOpaque))
			precondition(harness.windowTabPartitioner.registeredHostCount(for: winA.id) == 1)

			// Switch Window A to Profile 2's Space:
			// Must evict Profile 1 warm pool, failover-sync Profile 1 to Window B, unregister P1 host, register P2 host.
			let winBHostHandle = harness.windowTabPartitioner.windowHandle(for: winB.id, profileID: profile1.id)!
			harness.host.resetRecordedCalls()
			winA.switchToSpace(p2.space.id)
			precondition(!winA.stageReconciler.isWarmPooled(tab1BOpaque), "profile switch must evict old profile warm pool")
			precondition(harness.host.detachCalls.contains(tab1B.handle!), "evicted warm-pool handle must call tab_detach")
			precondition(harness.windowTabPartitioner.registeredHostCount(for: winA.id) == 1, "at most 1 windowHandle per WindowSession")
			precondition(harness.windowTabPartitioner.windowHandle(for: winA.id, profileID: profile1.id) == nil)
			precondition(harness.windowTabPartitioner.windowHandle(for: winA.id, profileID: p2.profile.id) != nil)
			precondition(harness.host.windowSyncCalls.contains { $0.window == winBHostHandle }, "Profile 1 tabs must failover-sync to Window B")
			precondition(harness.host.unregisteredWindows.count == 1)

			// Prepare Profile 2 for close: closes tabs, evicts warm pool, unregisters window hosts -> profile_close returns RI_OK!
			winA.selectItem(tab2A.item.id)
			harness.windowManager.prepareForProfileClose(profileID: p2.profile.id, profileHandle: EngineProfileHandle(rawValue: p2Handle))
			precondition(harness.windowTabPartitioner.registeredWindowIDs(forProfile: p2.profile.id).isEmpty)
			_ = harness.appCore.api.pointee.tab_close?(tab2A.handle!)
			harness.state.tabRuntime.removeLiveRuntime(forItemID: tab2A.item.id)
			let closeStatus = harness.appCore.api.pointee.profile_close?(p2Handle) ?? RI_FAILED
			precondition(closeStatus == RI_OK, "profile_close must return RI_OK (never RI_BUSY), got \(closeStatus.rawValue)")
			_ = harness.state.profileRuntime.removeProfile(p2.profile.id)
			precondition(harness.host.openProfiles.contains(p1Handle) && !harness.host.openProfiles.contains(p2Handle))
		}
	}

	// MARK: - 6. HTTP Auth notify:false Transfer, Multi-Window Universal Undo & AppWindowRouting

	private static func testHTTPAuthNotifyFalseTransferAndMultiWindowUniversalUndoAndRouting() {
		try! TestBrowserHarness.run { harness in
			let profileID = harness.state.snapshot.profiles[0].id
			let space1 = harness.state.snapshot.spaces[0]
			let space2 = try harness.createSpace(in: profileID, name: "Design")
			let profileHandle = harness.openProfileAndMarkReady(profileID)

			let tab1 = try harness.createTab(in: space1.id, title: "Protected", url: "https://auth.example/")
			let tab2 = try harness.createTab(in: space2.id, title: "Design Home", url: "https://design.example/")
			let winA = harness.openWindow(spaceID: space1.id, makeActive: true)
			let winB = harness.openWindow(spaceID: space2.id, makeActive: false)
			winA.selectItem(tab1.item.id)
			winB.selectItem(tab2.item.id)

			// HTTP Auth prompt transfer with `notify: false` must never fire `tab_respond_auth(accept: false)`.
			let authEvent = EngineEvent(
				type: RI_AUTH_REQUESTED,
				profile: profileHandle,
				tab: tab1.handle!,
				requestID: 955,
				url: "https://auth.example/",
				authChallenge: SDKAuthChallenge(
					host: "auth.example", port: 443, realm: "Protected", scheme: "Basic", isProxy: false
				)
			)
			harness.appCore.webPlatformModalController.handleAuthRequested(authEvent, in: winA.window)
			precondition(harness.appCore.webPlatformModalController.activeAuthModalRequestID == 955)

			harness.host.resetRecordedCalls()
			let authTransfer = harness.windowManager.adoptTab(tab1.item.id, into: winB.id)
			precondition(authTransfer.succeeded)
			precondition(authTransfer.transferredModal == TransferredWebPlatformModal(entry: .auth(955), tabHandle: tab1.handle!))
			precondition(harness.host.authResponses.isEmpty, "HTTP Auth transfer must NOT fire onCancel / respondAuth(accept: false)")
			precondition(ArcModalPresenter.isPresented(in: winB.window))

			// Multi-window Universal Undo: undo originating in Window A leaves sibling Window B's Space undisturbed!
			winB.switchToSpace(space2.id)
			let undoDelta = WorkspaceDelta(
				kind: .undoApplied(actionName: "Close Tab"),
				originatingWindowID: winA.id,
				activeSpaceChanged: true,
				changedProfileIDs: [],
				changedSpaceIDs: [space1.id],
				changedItemIDs: [tab1.item.id],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: "Close Tab"
			)
			harness.appCore.workspaceController.emitDelta(undoDelta)
			precondition(winB.activeSpaceID == space2.id, "Undo originating in Window A must NOT hijack Window B's active Space")

			// AppWindowRouting surface on AppCore (zero Core <-> UI cycle).
			var openedURL: String?
			var quitRequested = false
			harness.windowManager.onOpenURL = { url, _ in openedURL = url }
			harness.windowManager.onRequestQuitConfirmation = { quitRequested = true }
			harness.appCore.windowRouter?.openURL("https://riarc.app/", inWindow: winA.id)
			harness.appCore.windowRouter?.requestQuitConfirmation()
			let spawnedWindowID = harness.appCore.windowRouter?.newWindow(spaceID: space2.id)
			precondition(openedURL == "https://riarc.app/" && quitRequested)
			precondition(spawnedWindowID != nil && harness.windowManager.session(for: spawnedWindowID!)?.activeSpaceID == space2.id)
		}
	}
}
