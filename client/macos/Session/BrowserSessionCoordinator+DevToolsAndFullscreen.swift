import AppKit

extension BrowserSessionCoordinator: DevToolsWindowDelegate {
	// MARK: - Native DevTools Hosting

	var hasDevToolsHostingAPI: Bool {
		sdkBridge.hasDevToolsHostingAPI
	}

	func stageWebHostView(forTab handle: ri_handle) -> StageWebHostView? {
		if handle == state.activePeekTabHandle {
			return layout.stage.peekHostView
		}
		guard state.tabRuntime.isAttached(handle) else {
			return nil
		}
		if let hostID = state.tabRuntime.attachedHostViewID(forHandle: handle) {
			if ObjectIdentifier(layout.stage.webHostView) == hostID {
				return layout.stage.webHostView
			}
			for pane in layout.stage.paneViews where ObjectIdentifier(pane.webHostView) == hostID {
				return pane.webHostView
			}
		}
		if let itemID = state.tabRuntime.itemID(forHandle: handle) {
			return layout.stage.webHostView(for: itemID)
		}
		return nil
	}

	func urlStringForTab(_ handle: ri_handle) -> String? {
		if let peek = state.activePeek, peek.handle == handle {
			return state.tabRuntime.peekProvisionalURL ?? peek.url
		}
		if let provisional = state.tabRuntime.provisionalURL(forHandle: handle), !provisional.isEmpty {
			return provisional
		}
		if let item = state.item(forHandle: handle) {
			return item.effectiveURL
		}
		return nil
	}

	func updateUndockedDevToolsTitle(forTab handle: ri_handle, url: String?) {
		guard let controller = state.tabRuntime.undockedDevToolsWindows[handle] else { return }
		controller.updateTitle(forURL: url ?? urlStringForTab(handle))
	}

	func syncDevToolsExemption(forTab handle: ri_handle, isOpen: Bool) {
		guard let itemID = state.tabRuntime.itemID(forHandle: handle) else { return }
		var flags = tabExemptions[itemID] ?? TabExemptionFlags()
		if flags.hasOpenDevTools != isOpen {
			flags.hasOpenDevTools = isOpen
			setTabExemption(flags, for: itemID)
		}
	}

	func handleDevToolsStateChanged(_ event: EngineEvent) {
		guard event.tab != 0 else { return }
		let resolved: SDKDevToolsState
		if let eventState = event.devtools {
			resolved = eventState
		} else if sdkBridge.hasDevToolsHostingAPI, let queried = sdkBridge.devToolsState(forTab: event.tab) {
			resolved = queried
		} else {
			resolved = SDKDevToolsState(
				isOpen: event.booleanFlag != 0,
				isDocked: false,
				dockSide: .undocked
			)
		}

		if resolved.isOpen {
			state.tabRuntime.setDevToolsState(resolved, forHandle: event.tab)
			state.tabRuntime.setLegacyDevToolsOpen(true, forHandle: event.tab)
		} else {
			state.tabRuntime.setDevToolsState(nil, forHandle: event.tab)
			state.tabRuntime.setActiveDevToolsPanel(nil, forHandle: event.tab)
			state.tabRuntime.setLegacyDevToolsOpen(false, forHandle: event.tab)
		}
		syncDevToolsExemption(forTab: event.tab, isOpen: resolved.isOpen)
		reconcileDevToolsHosting(forTab: event.tab, state: resolved, activateRequested: false)
		updateMainMenuValidation()
		refresh()
	}

	func handleDevToolsActivateRequested(_ event: EngineEvent) {
		guard event.tab != 0 else { return }
		let resolved: SDKDevToolsState?
		if let eventState = event.devtools {
			resolved = eventState
		} else if let cached = state.tabRuntime.devToolsState(forHandle: event.tab) {
			resolved = cached
		} else if sdkBridge.hasDevToolsHostingAPI {
			resolved = sdkBridge.devToolsState(forTab: event.tab)
		} else {
			resolved = nil
		}

		guard let dtState = resolved, dtState.isOpen else { return }
		state.tabRuntime.setDevToolsState(dtState, forHandle: event.tab)
		syncDevToolsExemption(forTab: event.tab, isOpen: true)

		if dtState.isDocked,
		   event.tab != state.activePeekTabHandle,
		   !state.tabRuntime.isAttached(event.tab),
		   let itemID = state.tabRuntime.itemID(forHandle: event.tab) {
			activateItem(itemID)
		}
		reconcileDevToolsHosting(forTab: event.tab, state: dtState, activateRequested: true)
		updateMainMenuValidation()
		refresh()
	}

	func reconcileDevToolsHosting(
		forTab tab: ri_handle,
		state dtState: SDKDevToolsState,
		activateRequested: Bool
	) {
		let inspectMode = state.tabRuntime.isPendingInspectDevTools(forHandle: tab)

		if !dtState.isOpen {
			state.tabRuntime.setPendingInspectDevTools(false, forHandle: tab)
			if let controller = state.tabRuntime.undockedDevToolsWindows.removeValue(forKey: tab) {
				controller.dismissProgrammatically()
			}
			let hadDockedHost = state.tabRuntime.attachedDockedDevToolsHostID(forHandle: tab)
			state.tabRuntime.setAttachedDockedDevToolsHostID(nil, forHandle: tab)
			if sdkBridge.hasDevToolsHostingAPI {
				_ = sdkBridge.attachDevTools(forTab: tab, to: nil)
			}
			if let hostView = stageWebHostView(forTab: tab) {
				hostView.applyDevToolsState(.closed)
			} else if let hadDockedHost {
				for candidate in layout.stage.allStageWebHostViews where ObjectIdentifier(candidate) == hadDockedHost {
					candidate.applyDevToolsState(.closed)
				}
			}
			return
		}

		if dtState.isDocked {
			if let controller = state.tabRuntime.undockedDevToolsWindows.removeValue(forKey: tab) {
				controller.dismissProgrammatically()
			}
			guard let hostView = stageWebHostView(forTab: tab) else {
				if state.tabRuntime.attachedDockedDevToolsHostID(forHandle: tab) != nil {
					state.tabRuntime.setAttachedDockedDevToolsHostID(nil, forHandle: tab)
					if sdkBridge.hasDevToolsHostingAPI {
						_ = sdkBridge.setDevToolsVisible(false, forTab: tab)
						_ = sdkBridge.attachDevTools(forTab: tab, to: nil)
					}
				}
				return
			}

			hostView.applyDevToolsState(dtState)
			if sdkBridge.hasDevToolsHostingAPI {
				let hostID = ObjectIdentifier(hostView)
				if state.tabRuntime.attachedDockedDevToolsHostID(forHandle: tab) != hostID {
					_ = sdkBridge.attachDevTools(forTab: tab, to: hostView.devtoolsHostView)
					state.tabRuntime.setAttachedDockedDevToolsHostID(hostID, forHandle: tab)
				}
				_ = sdkBridge.setDevToolsVisible(true, forTab: tab)
			}

			if inspectMode {
				state.tabRuntime.setPendingInspectDevTools(false, forHandle: tab)
				if showWindow && !window.isKeyWindow {
					window.makeKeyAndOrderFront(nil)
				}
				_ = api.pointee.tab_focus?(tab)
			} else if activateRequested {
				if showWindow && !window.isKeyWindow {
					window.makeKeyAndOrderFront(nil)
				}
				if sdkBridge.hasDevToolsHostingAPI {
					_ = sdkBridge.focusDevTools(forTab: tab)
				}
			}
			return
		}

		// Undocked DevTools (with optional Device Mode toolbox inside the tab's host view).
		if let previousHostID = state.tabRuntime.attachedDockedDevToolsHostID(forHandle: tab) {
			state.tabRuntime.setAttachedDockedDevToolsHostID(nil, forHandle: tab)
			if stageWebHostView(forTab: tab).map({ ObjectIdentifier($0) }) != previousHostID {
				for candidate in layout.stage.allStageWebHostViews where ObjectIdentifier(candidate) == previousHostID {
					candidate.applyDevToolsState(.closed)
				}
			}
		}

		if let hostView = stageWebHostView(forTab: tab) {
			hostView.applyDevToolsState(dtState)
		}

		guard sdkBridge.hasDevToolsHostingAPI else {
			state.tabRuntime.setPendingInspectDevTools(false, forHandle: tab)
			return
		}

		let isNewlyCreated: Bool
		let controller: DevToolsWindowController
		if let existing = state.tabRuntime.undockedDevToolsWindows[tab] {
			controller = existing
			isNewlyCreated = false
			controller.updateTitle(forURL: urlStringForTab(tab))
		} else {
			let created = DevToolsWindowController(
				tabHandle: EngineTabHandle(rawValue: tab),
				urlString: urlStringForTab(tab),
				preferences: preferences,
				showWindow: showWindow
			)
			created.delegate = self
			created.onDetachDevToolsView = { [weak self] in
				guard let self else { return }
				_ = self.sdkBridge.setDevToolsVisible(false, forTab: tab)
				_ = self.sdkBridge.attachDevTools(forTab: tab, to: nil)
			}
			state.tabRuntime.undockedDevToolsWindows[tab] = created
			controller = created
			isNewlyCreated = true
			_ = sdkBridge.attachDevTools(forTab: tab, to: controller.devtoolsHostView)
		}

		_ = sdkBridge.setDevToolsVisible(true, forTab: tab)

		if inspectMode {
			state.tabRuntime.setPendingInspectDevTools(false, forHandle: tab)
			controller.present(activate: false, keepBrowserWindowKey: true)
			if showWindow {
				window.makeKeyAndOrderFront(nil)
			}
			_ = api.pointee.tab_focus?(tab)
		} else if activateRequested || isNewlyCreated {
			controller.present(activate: true, keepBrowserWindowKey: false)
			_ = sdkBridge.focusDevTools(forTab: tab)
		} else {
			controller.present(activate: false, keepBrowserWindowKey: false)
		}
	}

	func syncDevToolsHostingForStageIfNeeded() {
		if !state.tabRuntime.hasAnyDevToolsState
			&& layout.stage.webHostView.devtoolsState == .closed
			&& layout.stage.peekHostView.devtoolsState == .closed
			&& !layout.stage.paneViews.contains(where: { $0.webHostView.devtoolsState != .closed }) {
			return
		}
		syncDevToolsHostingForStage()
	}

	func syncDevToolsHostingForStage() {
		// 1. Detach docked DevTools whose tab is no longer attached or moved to a different host view.
		for (tabHandle, attachedHostID) in state.tabRuntime.allAttachedDockedDevToolsEntries {
			let dtState = state.tabRuntime.devToolsState(forHandle: tabHandle)
			let currentHost = stageWebHostView(forTab: tabHandle)
			let stillDockedInSameHost = (dtState?.isOpen == true)
				&& (dtState?.isDocked == true)
				&& currentHost.map({ ObjectIdentifier($0) }) == attachedHostID
			if !stillDockedInSameHost {
				state.tabRuntime.setAttachedDockedDevToolsHostID(nil, forHandle: tabHandle)
				if sdkBridge.hasDevToolsHostingAPI {
					_ = sdkBridge.setDevToolsVisible(false, forTab: tabHandle)
					_ = sdkBridge.attachDevTools(forTab: tabHandle, to: nil)
				}
			}
		}

		// 2. Collect StageWebHostViews that currently host a tab needing composite DevTools layout.
		var activeCompositeHostIDs: Set<ObjectIdentifier> = []
		var attachedTabs = Array(state.tabRuntime.attachedHandles)
		if let peekHandle = state.activePeekTabHandle {
			attachedTabs.append(peekHandle)
		}
		for handle in attachedTabs {
			if let dtState = state.tabRuntime.devToolsState(forHandle: handle),
			   dtState.needsCompositeLayout,
			   let hostView = stageWebHostView(forTab: handle) {
				activeCompositeHostIDs.insert(ObjectIdentifier(hostView))
			}
		}

		// 3. Reset all other StageWebHostViews to closed DevTools layout.
		for hostView in layout.stage.allStageWebHostViews where !activeCompositeHostIDs.contains(ObjectIdentifier(hostView)) {
			hostView.applyDevToolsState(.closed)
		}

		// 4. Re-attach / sync composite DevTools layout for currently visible tabs.
		for handle in attachedTabs {
			if let dtState = state.tabRuntime.devToolsState(forHandle: handle), dtState.isOpen {
				reconcileDevToolsHosting(forTab: handle, state: dtState, activateRequested: false)
			}
		}
	}

	func cleanupDevToolsForClosedTab(_ handle: ri_handle, itemID: UUID?) {
		let previousHostID = state.tabRuntime.attachedDockedDevToolsHostID(forHandle: handle)
		state.tabRuntime.setDevToolsState(nil, forHandle: handle)
		state.tabRuntime.setLegacyDevToolsOpen(nil, forHandle: handle)
		state.tabRuntime.setActiveDevToolsPanel(nil, forHandle: handle)
		state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
		state.tabRuntime.setAttachedDockedDevToolsHostID(nil, forHandle: handle)
		if let controller = state.tabRuntime.undockedDevToolsWindows.removeValue(forKey: handle) {
			controller.dismissProgrammatically()
		}
		if let itemID, var flags = tabExemptions[itemID], flags.hasOpenDevTools {
			flags.hasOpenDevTools = false
			setTabExemption(flags, for: itemID)
		}
		if let hostView = stageWebHostView(forTab: handle) {
			hostView.applyDevToolsState(.closed)
		} else if let previousHostID {
			for candidate in layout.stage.allStageWebHostViews where ObjectIdentifier(candidate) == previousHostID {
				candidate.applyDevToolsState(.closed)
			}
		}
		exitHTML5FullScreenIfNeeded(forTab: handle)
	}

	func closeAllUndockedDevToolsWindows() {
		let controllers = Array(state.tabRuntime.undockedDevToolsWindows.values)
		state.tabRuntime.undockedDevToolsWindows.removeAll()
		for controller in controllers {
			controller.dismissProgrammatically()
		}
		state.tabRuntime.clearAllDevToolsState()
		for hostView in layout.stage.allStageWebHostViews {
			hostView.applyDevToolsState(.closed)
		}
	}

	// MARK: - DevTools Focus & Shortcut Routing

	func focusedDockedDevToolsTabHandle() -> ri_handle? {
		if layout.stage.peekModel.isPresented,
		   layout.stage.peekHostView.isDevToolsFirstResponder,
		   let peekHandle = state.activePeekTabHandle {
			return peekHandle
		}
		if layout.stage.isSplitMode {
			for pane in layout.stage.paneViews where pane.webHostView.isDevToolsFirstResponder {
				return state.tabRuntime.handle(forItemID: pane.itemID)
			}
		}
		if layout.stage.webHostView.isDevToolsFirstResponder {
			return state.activeAttachedHandle
		}
		return nil
	}

	func focusedUndockedDevToolsTabHandle() -> ri_handle? {
		guard let devWindow = keyWindowProvider() as? DevToolsWindow,
		      let controller = devWindow.devToolsController,
		      state.tabRuntime.undockedDevToolsWindows[controller.tabHandle.rawValue] === controller else {
			return nil
		}
		return controller.tabHandle.rawValue
	}

	func focusedDevToolsTabHandle() -> ri_handle? {
		if let undocked = focusedUndockedDevToolsTabHandle() {
			return undocked
		}
		let keyWin = keyWindowProvider()
		if keyWin == nil || keyWin === window {
			return focusedDockedDevToolsTabHandle()
		}
		return nil
	}

	func isDockedDevToolsFirstResponderInMainWindow() -> Bool {
		focusedDockedDevToolsTabHandle() != nil
	}

	static func isDevToolsOwnedCommand(_ command: BrowserCommand) -> Bool {
		switch command {
		case .find, .findNext, .findPrevious, .print,
		     .back, .forward,
		     .zoomIn, .zoomOut, .resetZoom,
		     .undoWorkspace, .redoWorkspace:
			return true
		default:
			return false
		}
	}

	// MARK: - DevToolsWindowDelegate

	func devToolsWindowDidRequestClose(_ controller: DevToolsWindowController) {
		let handle = controller.tabHandle.rawValue
		if state.tabRuntime.undockedDevToolsWindows[handle] === controller {
			state.tabRuntime.undockedDevToolsWindows.removeValue(forKey: handle)
		}
		state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
		let status = api.pointee.tab_close_devtools?(handle) ?? RI_UNSUPPORTED
		if status != RI_INVALID_HANDLE && status != RI_UNSUPPORTED {
			report(status, operation: "close devtools from undocked window")
		}
		if !sdkBridge.hasDevToolsHostingAPI {
			state.tabRuntime.setDevToolsState(nil, forHandle: handle)
			state.tabRuntime.setActiveDevToolsPanel(nil, forHandle: handle)
			syncDevToolsExemption(forTab: handle, isOpen: false)
		}
		updateMainMenuValidation()
	}

	func devToolsWindow(_ controller: DevToolsWindowController, performCommand command: BrowserCommand) -> Bool {
		let handle = controller.tabHandle.rawValue
		switch command {
		case .toggleDevTools:
			_ = api.pointee.tab_close_devtools?(handle)
			updateMainMenuValidation()
			return true
		case .toggleConsole:
			state.tabRuntime.setActiveDevToolsPanel(.console, forHandle: handle)
			if hasDevToolsPanelsAPI {
				_ = sdkBridge.performDevToolsAction(.showConsole, forTab: handle)
			}
			refresh()
			return true
		case .inspectElement:
			state.tabRuntime.setActiveDevToolsPanel(.inspect, forHandle: handle)
			state.tabRuntime.setPendingInspectDevTools(true, forHandle: handle)
			if hasDevToolsPanelsAPI {
				_ = sdkBridge.performDevToolsAction(.inspect, forTab: handle)
			}
			if showWindow {
				window.makeKeyAndOrderFront(nil)
			}
			_ = api.pointee.tab_focus?(handle)
			refresh()
			return true
		case .reload:
			_ = api.pointee.tab_reload?(handle, 0)
			return true
		case .reloadIgnoringCache:
			_ = api.pointee.tab_reload?(handle, 1)
			return true
		case .quit:
			perform(.quit)
			return true
		default:
			return false
		}
	}

	// MARK: - HTML5 Fullscreen

	private func isWindowInNativeFullScreen() -> Bool {
		if let provider = isWindowInNativeFullScreenProvider {
			return provider()
		}
		return window.styleMask.contains(.fullScreen)
	}

	@discardableResult
	private func requestWindowFullScreenToggle(entering: Bool) -> Bool {
		if let customToggle = onToggleWindowFullScreen {
			state.tabRuntime.windowFullScreenTransition = entering ? .entering : .exiting
			customToggle(window)
			return true
		}
		guard showWindow && window.isVisible else { return false }
		state.tabRuntime.windowFullScreenTransition = entering ? .entering : .exiting
		window.toggleFullScreen(nil)
		return true
	}

	func handleFullscreenChanged(_ event: EngineEvent) {
		guard event.tab != 0 else { return }
		let entering = (event.booleanFlag != 0)
		if entering {
			enterHTML5FullScreen(forTab: event.tab)
		} else {
			exitHTML5FullScreen(forTab: event.tab)
		}
	}

	func enterHTML5FullScreen(forTab handle: ri_handle) {
		let isPeek = (handle == state.activePeekTabHandle)
		let isAttached = state.tabRuntime.isAttached(handle) || state.activeAttachedHandle == handle
		guard isPeek || isAttached else { return }

		let alreadyInHTML5 = (state.tabRuntime.fullscreenTabHandle != nil)
		let isNativeFullScreen = isWindowInNativeFullScreen()
		if !alreadyInHTML5 {
			state.tabRuntime.savedSidebarPresentationBeforeFullScreen = layout.presentation
			state.tabRuntime.wasWindowFullScreenBeforeHTML5 =
				isNativeFullScreen
				&& state.tabRuntime.windowFullScreenTransition != .exiting
				&& !state.tabRuntime.pendingExitWindowFullScreenAfterEnter
		}
		state.tabRuntime.fullscreenTabHandle = handle
		state.tabRuntime.pendingExitWindowFullScreenAfterEnter = false

		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		cancelContextMenu()

		let targetItemID = isPeek ? nil : state.tabRuntime.itemID(forHandle: handle)
		layout.setHTML5FullScreen(true, targetItemID: targetItemID)

		switch state.tabRuntime.windowFullScreenTransition {
		case .entering:
			break
		case .exiting:
			state.tabRuntime.pendingEnterWindowFullScreenAfterExit = true
		case .idle:
			if !isNativeFullScreen {
				requestWindowFullScreenToggle(entering: true)
			}
		}
	}

	func exitHTML5FullScreen(forTab handle: ri_handle? = nil) {
		guard let currentFullscreenTab = state.tabRuntime.fullscreenTabHandle else { return }
		if let handle, handle != currentFullscreenTab {
			return
		}
		let shouldExitWindowFullScreen = !state.tabRuntime.wasWindowFullScreenBeforeHTML5
		let savedPresentation = state.tabRuntime.savedSidebarPresentationBeforeFullScreen

		state.tabRuntime.fullscreenTabHandle = nil
		state.tabRuntime.savedSidebarPresentationBeforeFullScreen = nil
		state.tabRuntime.wasWindowFullScreenBeforeHTML5 = false
		state.tabRuntime.pendingEnterWindowFullScreenAfterExit = false

		layout.setHTML5FullScreen(false, targetItemID: nil)
		if let savedPresentation {
			layout.apply(savedPresentation, animated: false)
		}

		guard shouldExitWindowFullScreen else { return }
		switch state.tabRuntime.windowFullScreenTransition {
		case .entering:
			state.tabRuntime.pendingExitWindowFullScreenAfterEnter = true
		case .exiting:
			break
		case .idle:
			if isWindowInNativeFullScreen() {
				requestWindowFullScreenToggle(entering: false)
			}
		}
	}

	func exitHTML5FullScreenIfNeeded(forTab handle: ri_handle) {
		if state.tabRuntime.fullscreenTabHandle == handle {
			exitHTML5FullScreen(forTab: handle)
		}
	}

	private func exitDOMFullscreenIfLive(forTab handle: ri_handle) {
		let isPeek = (handle == state.activePeekTabHandle)
		let itemID = state.tabRuntime.itemID(forHandle: handle)
		guard isPeek || itemID != nil else { return }
		if sdkBridge.exitFullscreen(forTab: handle) != RI_UNSUPPORTED {
			return
		}
		_ = evaluateJavaScript(
			tabHandle: handle,
			itemID: itemID,
			script: "if (document.fullscreenElement && document.exitFullscreen) { document.exitFullscreen().catch(function(){}); }"
		) { _ in }
	}

	func windowWillEnterFullScreen(_ notification: Notification) {
		state.tabRuntime.windowFullScreenTransition = .entering
	}

	func windowDidEnterFullScreen(_ notification: Notification) {
		layout.sidebar.trafficLightHost.endFullScreenTransition()
		layout.syncWindowCornerChrome()
		state.tabRuntime.windowFullScreenTransition = .idle
		if state.tabRuntime.pendingExitWindowFullScreenAfterEnter {
			state.tabRuntime.pendingExitWindowFullScreenAfterEnter = false
			if state.tabRuntime.fullscreenTabHandle == nil && isWindowInNativeFullScreen() {
				requestWindowFullScreenToggle(entering: false)
			}
		}
	}

	func windowWillExitFullScreen(_ notification: Notification) {
		state.tabRuntime.windowFullScreenTransition = .exiting
	}

	func windowDidExitFullScreen(_ notification: Notification) {
		layout.sidebar.trafficLightHost.endFullScreenTransition()
		layout.syncWindowCornerChrome()
		state.tabRuntime.windowFullScreenTransition = .idle
		if state.tabRuntime.pendingEnterWindowFullScreenAfterExit {
			state.tabRuntime.pendingEnterWindowFullScreenAfterExit = false
			if state.tabRuntime.fullscreenTabHandle != nil && !isWindowInNativeFullScreen() {
				requestWindowFullScreenToggle(entering: true)
			}
			return
		}
		guard let fsHandle = state.tabRuntime.fullscreenTabHandle else { return }
		exitHTML5FullScreen(forTab: fsHandle)
		exitDOMFullscreenIfLive(forTab: fsHandle)
	}

	func windowDidFailToEnterFullScreen(_ window: NSWindow) {
		layout.sidebar.trafficLightHost.endFullScreenTransition()
		layout.resetNativeFullScreenTransitionOverride()
		state.tabRuntime.windowFullScreenTransition = .idle
		state.tabRuntime.pendingExitWindowFullScreenAfterEnter = false
	}

	func windowDidFailToExitFullScreen(_ window: NSWindow) {
		layout.sidebar.trafficLightHost.endFullScreenTransition()
		layout.resetNativeFullScreenTransitionOverride()
		state.tabRuntime.windowFullScreenTransition = .idle
		state.tabRuntime.pendingEnterWindowFullScreenAfterExit = false
	}
}
