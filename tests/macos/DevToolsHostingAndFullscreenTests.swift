import AppKit
import Foundation

enum DevToolsHostingAndFullscreenTests {
	static func runAll() {
		testDevToolsCompositeLayoutAndOverlayAlignment()
		testUndockedDevToolsWindowInspectFocusAndShortcutRouting()
		testDevToolsLifecycleAcrossTabSwitchSplitPeekAndExemptions()
		testHTML5FullScreenPresentationAndRestoration()
		testArchiveTodayBatchCleansUpUndockedDevToolsAndFullscreen()
		testHTML5FullScreenMidTransitionRaceAndPeekDOMExit()
		testExitFullscreenCABIGatingAndJSFallback()
		testCaptureCancellationAndLiveTokenUAFSafety()
	}

	private final class FocusableStubView: NSView {
		override var acceptsFirstResponder: Bool { true }
	}

	private static let devToolsCapabilities: UInt64 =
		UInt64(RI_CAP_NATIVE_VIEW)
		| UInt64(RI_CAP_DEVTOOLS)
		| UInt64(RI_CAP_DEVTOOLS_PANELS)
		| UInt64(RI_CAP_DEVTOOLS_HOSTING)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_SECURITY_INFO)
		| UInt64(RI_CAP_NAVIGATION_STACK)

	private static func makeHost() -> TestSDKHost {
		TestSDKHost(capabilities: devToolsCapabilities, initialHandle: 100)
	}

	private static func makeCDevToolsState(
		isOpen: Bool,
		isDocked: Bool,
		dockSide: ri_devtools_dock_side,
		hasToolbox: Bool = false,
		hasInspectedBounds: Bool = false,
		hideInspectedContents: Bool = false,
		x: Int32 = 0,
		y: Int32 = 0,
		width: Int32 = 0,
		height: Int32 = 0
	) -> ri_devtools_state {
		var state = ri_devtools_state()
		state.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
		state.is_open = isOpen ? 1 : 0
		state.is_docked = isDocked ? 1 : 0
		state.dock_side = dockSide
		state.has_toolbox = hasToolbox ? 1 : 0
		state.has_inspected_bounds = hasInspectedBounds ? 1 : 0
		state.hide_inspected_contents = hideInspectedContents ? 1 : 0
		state.inspected_x = x
		state.inspected_y = y
		state.inspected_width = width
		state.inspected_height = height
		return state
	}

	private static func emitDevToolsState(
		on host: TestSDKHost,
		type: ri_event_type = RI_DEVTOOLS_STATE_CHANGED,
		profile: ri_handle,
		tab: ri_handle,
		state: ri_devtools_state
	) {
		host.devToolsStateByTab[tab] = state
		if state.is_open != 0 {
			host.devToolsOpenTabs.insert(tab)
		} else {
			host.devToolsOpenTabs.remove(tab)
		}
		var mutableState = state
		withUnsafePointer(to: &mutableState) { dtPtr in
			host.emitEvent { event in
				event.type = type
				event.profile = profile
				event.tab = tab
				event.boolean_flag = (type == RI_DEVTOOLS_ACTIVATE_REQUESTED) ? state.is_docked : state.is_open
				event.devtools = dtPtr
			}
		}
	}

	private static func emitFullscreen(on host: TestSDKHost, profile: ri_handle, tab: ri_handle, entering: Bool) {
		host.emit(RI_FULLSCREEN_CHANGED, profile: profile, tab: tab, booleanFlag: entering)
	}

	private static func emitNavigation(on host: TestSDKHost, profile: ri_handle, tab: ri_handle, url: String) {
		host.emit(RI_NAVIGATION_FINISHED, profile: profile, tab: tab, code: 0, url: url)
	}

	private static func makeKeyEvent(_ chars: String, _ modifiers: NSEvent.ModifierFlags, _ keyCode: UInt16) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: chars,
			charactersIgnoringModifiers: chars,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	// MARK: - 1. Composite Layout & Overlay Alignment

	private static func testDevToolsCompositeLayoutAndOverlayAlignment() {
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
		stage.layoutSubtreeIfNeeded()
		let host = stage.webHostView

		// Closed: full bounds, devtoolsHostView hidden.
		precondition(host.devtoolsHostView.isHidden)
		precondition(host.pageHostView.frame == NSRect(x: 0, y: 0, width: 1000, height: 800))
		precondition(stage.overlayHostView.frame == NSRect(x: 0, y: 0, width: 1000, height: 800))

		// Docked Right (360pt DevTools on right, page on left 640x800).
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .right,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: 0, y: 0, width: 640, height: 800)
			)
		)
		precondition(!host.devtoolsHostView.isHidden)
		precondition(host.devtoolsHostView.frame == NSRect(x: 0, y: 0, width: 1000, height: 800))
		precondition(host.pageHostView.frame == NSRect(x: 0, y: 0, width: 640, height: 800))
		precondition(stage.overlayHostView.frame == NSRect(x: 0, y: 0, width: 640, height: 800),
		             "Find/overlay host must align to inspected page frame when DevTools is docked Right")

		// Capture overlay must align to pageHostView.frame too.
		stage.setCaptureOverlayActive(true)
		precondition(stage.captureOverlayView.frame == NSRect(x: 0, y: 0, width: 640, height: 800),
		             "Capture overlay must align to inspected page frame when DevTools is docked Right")
		precondition(stage.captureOverlayView.targetViewportViewProvider?() === host.pageHostView)
		stage.setCaptureOverlayActive(false)

		// Docked Left (300pt DevTools on left, page on right 700x800).
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .left,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: 300, y: 0, width: 700, height: 800)
			)
		)
		precondition(host.pageHostView.frame == NSRect(x: 300, y: 0, width: 700, height: 800))
		precondition(stage.overlayHostView.frame == NSRect(x: 300, y: 0, width: 700, height: 800))

		// Docked Bottom (260pt DevTools at bottom, page on top 1000x540 -> AppKit y=260).
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .bottom,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: 0, y: 0, width: 1000, height: 540)
			)
		)
		precondition(host.pageHostView.frame == NSRect(x: 0, y: 260, width: 1000, height: 540),
		             "Bottom-docked DevTools must flip top-left DIP Y to AppKit bottom-left Y")
		precondition(stage.overlayHostView.frame == NSRect(x: 0, y: 260, width: 1000, height: 540))

		// Out-of-bounds clamping (negative origin & oversized dimensions).
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .right,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: -40, y: 50, width: 1400, height: 900)
			)
		)
		precondition(host.pageHostView.frame == NSRect(x: 0, y: 0, width: 1000, height: 750),
		             "Out-of-bounds inspected DIP rect must clamp strictly inside container bounds")

		// hide_inspected_contents flips z-order so devtoolsHostView sits above pageHostView.
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .right,
				hasInspectedBounds: true,
				hideInspectedContents: true,
				inspectedBounds: .zero
			)
		)
		let dtIdxHidden = host.subviews.firstIndex(where: { $0 === host.devtoolsHostView })!
		let pageIdxHidden = host.subviews.firstIndex(where: { $0 === host.pageHostView })!
		precondition(dtIdxHidden > pageIdxHidden, "hide_inspected_contents must place devtoolsHostView above pageHostView")

		// Restoring normal docked state puts pageHostView back above devtoolsHostView.
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: .right,
				hasInspectedBounds: true,
				hideInspectedContents: false,
				inspectedBounds: CGRect(x: 0, y: 0, width: 640, height: 800)
			)
		)
		let dtIdxNormal = host.subviews.firstIndex(where: { $0 === host.devtoolsHostView })!
		let pageIdxNormal = host.subviews.firstIndex(where: { $0 === host.pageHostView })!
		precondition(pageIdxNormal > dtIdxNormal, "Normal docked DevTools must place pageHostView above devtoolsHostView")

		// Undocked + Device Mode toolbox with two siblings (toolbox below, inspected page above).
		let toolboxStub = NSView(frame: .zero)
		toolboxStub.autoresizingMask = [.width, .height]
		let pageStub = NSView(frame: .zero)
		pageStub.autoresizingMask = [.width, .height]
		host.pageHostView.addSubview(toolboxStub)
		host.pageHostView.addSubview(pageStub)
		host.applyDevToolsState(
			SDKDevToolsState(
				isOpen: true,
				isDocked: false,
				dockSide: .undocked,
				hasToolbox: true,
				hasInspectedBounds: true,
				inspectedBounds: CGRect(x: 120, y: 60, width: 390, height: 600)
			)
		)
		precondition(host.devtoolsHostView.isHidden)
		precondition(toolboxStub.frame == NSRect(x: 0, y: 0, width: 1000, height: 800),
		             "Device Mode toolbox sibling must fill StageWebHostView bounds")
		precondition(pageStub.frame == NSRect(x: 120, y: 140, width: 390, height: 600),
		             "Inspected page subview under Device Mode toolbox must match flipped inspected bounds")
		precondition(host.inspectedPageFrame == NSRect(x: 120, y: 140, width: 390, height: 600))
		precondition(host.activePageViewportView === pageStub)
	}

	// MARK: - 2. Undocked Window, Inspect Mode & Shortcut/Undo Routing

	private static func testUndockedDevToolsWindowInspectFocusAndShortcutRouting() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let profile = try! store.loadSnapshot().profiles[0]
		let space = try! store.loadSnapshot().spaces[0]
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "App",
			currentURL: "https://example.com/app",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Docs",
			currentURL: "https://example.com/docs",
			sortOrder: 1
		)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			// Close tabB so workspace undo stack is non-empty (verifies Cmd+Z doesn't pop workspace undo when DevTools is focused).
			coordinator.closeItem(tabB.id)
			precondition(coordinator.undoStack.canUndo)

			// 1. Undocked DevTools via Inspect (Opt+Cmd+C) must keep ArcWindow key & focus page.
			host.resetRecordedCalls()
			coordinator.perform(.inspectElement)
			precondition(host.devtoolsActionCalls.last?.action == RI_DEVTOOLS_ACTION_INSPECT)
			emitDevToolsState(
				on: host,
				profile: profileHandle,
				tab: handleA,
				state: makeCDevToolsState(isOpen: true, isDocked: false, dockSide: RI_DEVTOOLS_DOCK_UNDOCKED)
			)
			let undockedController = coordinator.undockedDevToolsWindows[handleA]!
			precondition(undockedController.window?.minSize == NSSize(width: 400, height: 400))
			precondition(DevToolsWindowController.frameAutosaveName == "RiArcDevToolsWindow")
			precondition(undockedController.window?.frameAutosaveName == "",
			             "Headless tests must not bind NSWindow frameAutosaveName to UserDefaults.standard")
			precondition(undockedController.window?.title == "DevTools - https://example.com/app")
			precondition(!undockedController.lastPresentedKeyWindow,
			             "Opt+Cmd+C Inspect with undocked DevTools must keep ArcWindow key")
			precondition(host.focusedTabs.contains(handleA),
			             "Opt+Cmd+C Inspect must keep focus on the inspected page")
			precondition(host.devtoolsFocusedTabs.isEmpty)

			// Title updates on navigation.
			emitNavigation(on: host, profile: profileHandle, tab: handleA, url: "https://example.com/settings")
			precondition(undockedController.window?.title == "DevTools - https://example.com/settings")

			// Normal activation brings undocked DevTools key and focuses DevTools.
			emitDevToolsState(
				on: host,
				type: RI_DEVTOOLS_ACTIVATE_REQUESTED,
				profile: profileHandle,
				tab: handleA,
				state: makeCDevToolsState(isOpen: true, isDocked: false, dockSide: RI_DEVTOOLS_DOCK_UNDOCKED)
			)
			precondition(undockedController.lastPresentedKeyWindow)
			precondition(host.devtoolsFocusedTabs.contains(handleA))

			// While undocked DevTools window is key:
			// - Main menu Undo/Redo routes to tab_devtools_execute_edit_command instead of workspace undoStack.
			// - Main menu webpage Find/Print/Back/Forward/Zoom validate as false and do not hijack.
			let mainMenu = NSApp.mainMenu!
			coordinator.keyWindowProvider = { undockedController.window }
			host.resetRecordedCalls()
			precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
			precondition(host.devtoolsEditCommands.last == TestSDKHost.EditCommandCall(tab: handleA, command: "Undo"),
			             "Cmd+Z while undocked DevTools is key must dispatch DevTools Undo edit command")
			precondition(coordinator.undoStack.canUndo, "DevTools Cmd+Z must not consume RiArc workspace undo stack")

			precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)))
			precondition(host.devtoolsEditCommands.last == TestSDKHost.EditCommandCall(tab: handleA, command: "Redo"),
			             "Cmd+Shift+Z while undocked DevTools is key must dispatch DevTools Redo edit command")

			let devWindow = undockedController.devToolsWindow!
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("f", .command, 3)),
			             "Cmd+F in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("p", .command, 35)),
			             "Cmd+P in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("P", [.command, .shift], 35)),
			             "Shift+Cmd+P in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("[", .command, 33)),
			             "Cmd+[ in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("]", .command, 30)),
			             "Cmd+] in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("=", .command, 24)),
			             "Cmd++ in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("-", .command, 27)),
			             "Cmd+- in undocked DevTools must reach DevTools WebContents")
			precondition(!devWindow.performKeyEquivalent(with: makeKeyEvent("0", .command, 29)),
			             "Cmd+0 in undocked DevTools must reach DevTools WebContents")

			// Cmd+R in undocked DevTools reloads inspected tab.
			host.resetRecordedCalls()
			precondition(devWindow.performKeyEquivalent(with: makeKeyEvent("r", .command, 15)))
			precondition(host.reloadedCalls.last == TestSDKHost.ReloadCall(tab: handleA, ignoreCache: false))

			// Cmd+W on undocked DevTools calls tab_close_devtools.
			host.resetRecordedCalls()
			precondition(devWindow.performKeyEquivalent(with: makeKeyEvent("w", .command, 13)))
			precondition(host.devtoolsClosedTabs == [handleA], "Cmd+W on undocked DevTools must call tab_close_devtools")

			// 2. Docked DevTools firstResponder shortcut & Escape routing in ArcWindow.
			coordinator.keyWindowProvider = { coordinator.window }
			emitDevToolsState(
				on: host,
				profile: profileHandle,
				tab: handleA,
				state: makeCDevToolsState(
					isOpen: true,
					isDocked: true,
					dockSide: RI_DEVTOOLS_DOCK_RIGHT,
					hasInspectedBounds: true,
					x: 0,
					y: 0,
					width: 600,
					height: 700
				)
			)
			let dtStub = FocusableStubView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
			coordinator.stageView.webHostView.devtoolsHostView.addSubview(dtStub)
			defer {
				coordinator.window.makeFirstResponder(nil)
				dtStub.removeFromSuperview()
			}
			precondition(coordinator.window.makeFirstResponder(dtStub))
			precondition(coordinator.stageView.webHostView.isDevToolsFirstResponder)

			for (chars, mods, code) in [
				("f", NSEvent.ModifierFlags.command, UInt16(3)),
				("p", .command, 35),
				("P", [.command, .shift], 35),
				("[", .command, 33),
				("]", .command, 30),
				("=", .command, 24),
				("-", .command, 27),
				("0", .command, 29),
				("z", .command, 6),
				("Z", [.command, .shift], 6),
			] {
				precondition(!coordinator.window.performKeyEquivalent(with: makeKeyEvent(chars, mods, code)),
				             "Shortcut '\(chars)' must yield to focused docked DevTools instead of being hijacked by RiArc")
			}
			precondition(!coordinator.handleEscapeKey(), "Escape must reach focused docked DevTools")

			// Main menu fallback for Cmd+Z while docked DevTools is focused runs DevTools Undo, not workspace undo.
			host.resetRecordedCalls()
			precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
			precondition(host.devtoolsEditCommands.last == TestSDKHost.EditCommandCall(tab: handleA, command: "Undo"))
			precondition(coordinator.undoStack.canUndo)
		}
	}

	// MARK: - 3. Lifecycle Across Tab Switch, Split View, Peek & Exemptions

	private static func testDevToolsLifecycleAcrossTabSwitchSplitPeekAndExemptions() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]
		let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
		var virtualNow = baseDate

		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Tab A",
			currentURL: "https://a.example/",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Tab B",
			currentURL: "https://b.example/",
			sortOrder: 1,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			// Open docked DevTools on Tab A.
			let dockedState = makeCDevToolsState(
				isOpen: true,
				isDocked: true,
				dockSide: RI_DEVTOOLS_DOCK_RIGHT,
				hasInspectedBounds: true,
				x: 0,
				y: 0,
				width: 500,
				height: 600
			)
			emitDevToolsState(on: host, profile: profileHandle, tab: handleA, state: dockedState)
			precondition(coordinator.tabExemptions[tabA.id]?.hasOpenDevTools == true)
			precondition(coordinator.tabExemptions[tabA.id]?.isProtected == true)
			precondition(host.devtoolsAttachCalls.last?.parentViewID == ObjectIdentifier(coordinator.stageView.webHostView.devtoolsHostView))

			// Switch to Tab B: Tab A's docked DevTools must detach and stage must reset.
			host.resetRecordedCalls()
			coordinator.activateItem(tabB.id)
			precondition(host.devtoolsAttachCalls.contains(where: { $0.tab == handleA && $0.parentViewID == nil }),
			             "Switching away from Tab A must detach Tab A's docked DevTools")
			precondition(!coordinator.stageView.webHostView.devtoolsState.isOpen)

			// Verify Tab A (now inactive) is protected from AutoArchive AND TabSleep by hasOpenDevTools!
			virtualNow = baseDate.addingTimeInterval(24 * 3600)
			let stale = AutoArchiveEvaluator.staleTodayTabIDs(
				snapshot: coordinator.snapshot,
				schedule: .twelveHours,
				exemptionsByItemID: coordinator.effectiveExemptions(),
				now: virtualNow
			)
			precondition(!stale.contains(tabA.id), "Tab with open DevTools must be exempt from auto-archive")
			coordinator.setTabSleepSchedule(.fifteenMinutes)
			coordinator.tabSleepManager.runSweep()
			precondition(coordinator.liveHandle(for: tabA.id) == handleA,
			             "Tab with open DevTools must be exempt from tab sleep")

			// Switch back to Tab A: docked DevTools must re-attach automatically.
			host.resetRecordedCalls()
			coordinator.activateItem(tabA.id)
			precondition(host.devtoolsAttachCalls.last?.tab == handleA)
			precondition(host.devtoolsAttachCalls.last?.parentViewID == ObjectIdentifier(coordinator.stageView.webHostView.devtoolsHostView))
			precondition(coordinator.stageView.webHostView.devtoolsState.isDocked)

			// Split View: split Tab A and Tab B -> Tab A's DevTools re-attaches to Pane A's devtoolsHostView!
			host.resetRecordedCalls()
			_ = coordinator.splitItems([tabA.id, tabB.id])
			let paneA = coordinator.stageView.paneView(for: tabA.id)!
			precondition(host.devtoolsAttachCalls.contains(where: { $0.tab == handleA && $0.parentViewID == ObjectIdentifier(paneA.webHostView.devtoolsHostView) }),
			             "Split View must re-attach Tab A's docked DevTools to Pane A's devtoolsHostView")
			precondition(paneA.webHostView.devtoolsState.isDocked)

			// Peek: open Peek with docked DevTools -> attaches to peekHostView.devtoolsHostView;
			// promoting Peek to Today tab transfers DevTools cleanly.
			precondition(coordinator.openURLInPeek(url: "https://peek.example/", profileID: profile.id, sourceItemID: tabA.id))
			let peekHandle = coordinator.state.activePeekTabHandle!
			host.resetRecordedCalls()
			emitDevToolsState(on: host, profile: profileHandle, tab: peekHandle, state: dockedState)
			precondition(host.devtoolsAttachCalls.last?.parentViewID == ObjectIdentifier(coordinator.stageView.peekHostView.devtoolsHostView))
			let promoted = coordinator.promotePeekToTodayTab()!
			precondition(coordinator.tabExemptions[promoted.id]?.hasOpenDevTools == true)

			// Closing Tab A clears hasOpenDevTools exemption cleanly.
			coordinator.closeItem(tabA.id)
			precondition(coordinator.tabExemptions[tabA.id]?.hasOpenDevTools != true)
		}
	}

	// MARK: - 4. HTML5 Fullscreen Presentation & Restoration

	private static func testHTML5FullScreenPresentationAndRestoration() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Video", currentURL: "https://video.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Notes", currentURL: "https://notes.example/", sortOrder: 1)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			let normalStageFrame = coordinator.layout.stage.frame
			precondition(normalStageFrame.minX > 0 && normalStageFrame.width < 1200)
			precondition(coordinator.layout.stage.layer?.cornerRadius == ContentStageView.cornerRadius)
			precondition(!coordinator.layout.sidebar.isHidden)

			// Enter HTML5 fullscreen on Tab A.
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: true)
			precondition(coordinator.layout.isHTML5FullScreen)
			precondition(coordinator.layout.stage.frame == coordinator.layout.bounds,
			             "HTML5 fullscreen must expand stage edge-to-edge")
			precondition(coordinator.layout.stage.layer?.cornerRadius == 0)
			precondition(coordinator.layout.sidebar.isHidden)
			precondition(!coordinator.handleEscapeKey(), "Escape must reach Chromium to exit HTML5 fullscreen")

			// Exit HTML5 fullscreen on Tab A.
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: false)
			precondition(!coordinator.layout.isHTML5FullScreen)
			precondition(coordinator.layout.stage.frame == normalStageFrame,
			             "Exiting HTML5 fullscreen must restore normal inset stage frame")
			precondition(coordinator.layout.stage.layer?.cornerRadius == ContentStageView.cornerRadius)
			precondition(!coordinator.layout.sidebar.isHidden)

			// Split View HTML5 fullscreen hides sibling pane & header, then restores cleanly.
			_ = coordinator.splitItems([tabA.id, tabB.id])
			coordinator.layout.layoutSubtreeIfNeeded()
			let paneA = coordinator.stageView.paneView(for: tabA.id)!
			let paneB = coordinator.stageView.paneView(for: tabB.id)!
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: true)
			precondition(!paneA.isHidden && paneB.isHidden)
			precondition(paneA.headerHostingView.isHidden)
			precondition(paneA.frame == coordinator.layout.bounds)
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: false)
			precondition(!paneA.isHidden && !paneB.isHidden && !paneA.headerHostingView.isHidden)

			// Closing a tab while in HTML5 fullscreen restores normal layout automatically.
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: true)
			precondition(coordinator.layout.isHTML5FullScreen)
			coordinator.closeItem(tabA.id)
			precondition(!coordinator.layout.isHTML5FullScreen, "Closing fullscreen tab must exit HTML5 fullscreen")
		}
	}

	// MARK: - 4b. archiveTodayBatch Teardown & Fullscreen Transition Races

	private static func testArchiveTodayBatchCleansUpUndockedDevToolsAndFullscreen() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]

		let tabTop = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Docs", currentURL: "https://docs.example/", sortOrder: 0)
		let tabBelow = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Video", currentURL: "https://video.example/", sortOrder: 1)
		let tabInactive = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Inspector", currentURL: "https://inspect.example/", sortOrder: 2)
		try! store.insertItem(tabTop)
		try! store.insertItem(tabBelow)
		try! store.insertItem(tabInactive)
		try! store.setActiveItem(spaceID: space.id, itemID: tabTop.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			// 1. Open undocked DevTools on tabInactive, switch back to tabTop, then clearTodayTabs().
			coordinator.activateItem(tabInactive.id)
			let handleInactive = coordinator.liveHandle(for: tabInactive.id)!
			emitDevToolsState(
				on: host,
				profile: profileHandle,
				tab: handleInactive,
				state: makeCDevToolsState(isOpen: true, isDocked: false, dockSide: RI_DEVTOOLS_DOCK_UNDOCKED)
			)
			precondition(coordinator.undockedDevToolsWindows[handleInactive] != nil)

			// 2. Activate tabBelow, open undocked DevTools AND enter HTML5 fullscreen on it, then archiveTabsBelow(tabTop.id).
			coordinator.activateItem(tabBelow.id)
			let handleBelow = coordinator.liveHandle(for: tabBelow.id)!
			emitDevToolsState(
				on: host,
				profile: profileHandle,
				tab: handleBelow,
				state: makeCDevToolsState(isOpen: true, isDocked: false, dockSide: RI_DEVTOOLS_DOCK_UNDOCKED)
			)
			precondition(coordinator.undockedDevToolsWindows[handleBelow] != nil)
			emitFullscreen(on: host, profile: profileHandle, tab: handleBelow, entering: true)
			precondition(coordinator.state.tabRuntime.fullscreenTabHandle == handleBelow)
			precondition(coordinator.layout.isHTML5FullScreen)

			// archiveTabsBelow routes directly through archiveTodayBatch -> unified teardown cleans up DevTools & fullscreen!
			let archived = coordinator.archiveTabsBelow(tabTop.id)
			precondition(archived.count == 2)
			precondition(
				coordinator.undockedDevToolsWindows.isEmpty,
				"archiveTodayBatch must dismiss undocked DevTools windows without orphaning them"
			)
			precondition(
				coordinator.state.tabRuntime.devToolsState(forHandle: handleBelow) == nil
					&& coordinator.state.tabRuntime.devToolsState(forHandle: handleInactive) == nil,
				"archiveTodayBatch must clear DevTools state for archived tabs"
			)
			precondition(
				coordinator.state.tabRuntime.fullscreenTabHandle == nil && !coordinator.layout.isHTML5FullScreen,
				"archiveTodayBatch must exit HTML5 fullscreen when archiving the fullscreen tab"
			)
		}
	}

	private static func testHTML5FullScreenMidTransitionRaceAndPeekDOMExit() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Video", currentURL: "https://video.example/", sortOrder: 0)
		try! store.insertItem(tabA)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			var simulatedNativeFullScreen = false
			var toggleCallCount = 0
			coordinator.isWindowInNativeFullScreenProvider = { simulatedNativeFullScreen }
			coordinator.onToggleWindowFullScreen = { _ in
				toggleCallCount += 1
			}

			// 1. Mid-transition exit race: HTML5 fullscreen enters -> macOS starts entering -> HTML5 exits before didEnter.
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: true)
			precondition(toggleCallCount == 1)
			precondition(coordinator.state.tabRuntime.windowFullScreenTransition == .entering)
			coordinator.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification, object: coordinator.window))

			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: false)
			precondition(!coordinator.layout.isHTML5FullScreen)
			precondition(coordinator.state.tabRuntime.fullscreenTabHandle == nil)
			precondition(
				coordinator.state.tabRuntime.pendingExitWindowFullScreenAfterEnter,
				"Exiting HTML5 fullscreen mid-enter must queue native fullscreen exit until didEnter completes"
			)
			precondition(toggleCallCount == 1, "Must not call toggleFullScreen mid-transition")

			// macOS finishes entering fullscreen -> coordinator must immediately trigger exit so window is never stranded!
			simulatedNativeFullScreen = true
			coordinator.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: coordinator.window))
			precondition(toggleCallCount == 2, "windowDidEnterFullScreen must immediately exit native fullscreen for deferred exit")
			precondition(coordinator.state.tabRuntime.windowFullScreenTransition == .exiting)
			precondition(!coordinator.state.tabRuntime.pendingExitWindowFullScreenAfterEnter)

			coordinator.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: coordinator.window))
			simulatedNativeFullScreen = false
			coordinator.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: coordinator.window))
			precondition(coordinator.state.tabRuntime.windowFullScreenTransition == .idle)

			// 2. Mid-exit re-enter race: HTML5 enters while macOS is exiting -> defers enter until didExit completes.
			toggleCallCount = 0
			simulatedNativeFullScreen = true
			coordinator.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: coordinator.window))
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: true)
			precondition(toggleCallCount == 0, "Must not toggle fullscreen mid-exit")
			precondition(coordinator.state.tabRuntime.pendingEnterWindowFullScreenAfterExit)
			simulatedNativeFullScreen = false
			coordinator.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: coordinator.window))
			precondition(toggleCallCount == 1, "windowDidExitFullScreen must enter native fullscreen for deferred HTML5 enter")
			precondition(coordinator.state.tabRuntime.fullscreenTabHandle == handleA)
			simulatedNativeFullScreen = true
			coordinator.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: coordinator.window))
			emitFullscreen(on: host, profile: profileHandle, tab: handleA, entering: false)
			simulatedNativeFullScreen = false
			coordinator.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: coordinator.window))

			// 3. Peek tab HTML5 fullscreen: exiting macOS window fullscreen must also exit DOM fullscreen on Peek tab!
			precondition(coordinator.openURLInPeek(url: "https://peek-video.example/", profileID: profile.id, sourceItemID: tabA.id))
			let peekHandle = coordinator.state.activePeekTabHandle!
			host.resetRecordedCalls()
			emitFullscreen(on: host, profile: profileHandle, tab: peekHandle, entering: true)
			precondition(coordinator.state.tabRuntime.fullscreenTabHandle == peekHandle && coordinator.layout.isHTML5FullScreen)
			simulatedNativeFullScreen = true
			coordinator.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: coordinator.window))

			// User exits macOS fullscreen directly via green button / menu -> windowDidExitFullScreen fires.
			simulatedNativeFullScreen = false
			coordinator.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: coordinator.window))
			precondition(!coordinator.layout.isHTML5FullScreen && coordinator.state.tabRuntime.fullscreenTabHandle == nil)
			precondition(
				host.exitedFullscreenTabs == [peekHandle],
				"Exiting macOS fullscreen while a Peek tab is in HTML5 fullscreen must invoke tab_exit_fullscreen on the Peek tab"
			)
			precondition(
				host.evaluateJavaScriptCalls.isEmpty,
				"When tab_exit_fullscreen is available, coordinator must not fall back to JS evaluation"
			)
		}
	}

	private static func testExitFullscreenCABIGatingAndJSFallback() {
		// 1. SDKBridge struct-size gating and invalidation behavior for tab_exit_fullscreen.
		let fullHost = makeHost()
		fullHost.registerLiveTab(55)
		fullHost.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(bridge.hasExitFullscreenAPI)
			precondition(bridge.exitFullscreen(forTab: 55) == RI_OK)
			precondition(fullHost.exitedFullscreenTabs == [55])
			bridge.invalidate()
			precondition(bridge.exitFullscreen(forTab: 55) == RI_NOT_READY)
			precondition(fullHost.exitedFullscreenTabs == [55])
		}

		// Older SDK binary with struct_size ending before tab_exit_fullscreen must report unavailable.
		let exitFullscreenOffset = MemoryLayout<ri_api_v2>.offset(of: \.tab_exit_fullscreen)!
		let truncatedHost = makeHost()
		truncatedHost.registerLiveTab(55)
		truncatedHost.withAPI(customize: { $0.struct_size = UInt32(exitFullscreenOffset) }) { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(!bridge.hasExitFullscreenAPI)
			precondition(bridge.exitFullscreen(forTab: 55) == RI_UNSUPPORTED)
			precondition(truncatedHost.exitedFullscreenTabs.isEmpty)
		}

		// Full struct_size with NULL tab_exit_fullscreen pointer must also report unavailable.
		let nullFnHost = makeHost()
		nullFnHost.registerLiveTab(55)
		nullFnHost.withAPI(customize: { $0.tab_exit_fullscreen = nil }) { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(!bridge.hasExitFullscreenAPI)
			precondition(bridge.exitFullscreen(forTab: 55) == RI_UNSUPPORTED)
			precondition(nullFnHost.exitedFullscreenTabs.isEmpty)
		}

		// 2. Coordinator fallback: when tab_exit_fullscreen is absent from struct_size, exiting macOS
		//    fullscreen falls back to document.exitFullscreen() via JS evaluation.
		let legacyHost = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Video",
			currentURL: "https://video.example/",
			sortOrder: 0
		)
		try! store.insertItem(tabA)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		legacyHost.withAPI(customize: { $0.struct_size = UInt32(exitFullscreenOffset) }) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			legacyHost.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			var simulatedNativeFullScreen = false
			coordinator.isWindowInNativeFullScreenProvider = { simulatedNativeFullScreen }
			coordinator.onToggleWindowFullScreen = { _ in }

			emitFullscreen(on: legacyHost, profile: profileHandle, tab: handleA, entering: true)
			simulatedNativeFullScreen = true
			coordinator.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: coordinator.window))

			legacyHost.resetRecordedCalls()
			simulatedNativeFullScreen = false
			coordinator.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: coordinator.window))

			precondition(!coordinator.layout.isHTML5FullScreen && coordinator.state.tabRuntime.fullscreenTabHandle == nil)
			precondition(legacyHost.exitedFullscreenTabs.isEmpty)
			precondition(
				legacyHost.evaluateJavaScriptCalls.contains { $0.tab == handleA && $0.script.contains("exitFullscreen") },
				"When tab_exit_fullscreen is unavailable in struct_size, exiting macOS fullscreen must fall back to document.exitFullscreen() via JS"
			)
		}
	}

	// MARK: - 5. Capture Cancellation & Live-Token Box UAF Safety

	private static func testCaptureCancellationAndLiveTokenUAFSafety() {
		let host = makeHost()
		host.registerLiveTab(42)
		host.registerLiveTab(77)
		host.withAPI { ptr in
			// 1. Explicit cancellation calls tab_cancel_capture and drops any late C callback.
			let bridge1 = SDKBridge(api: ptr)
			var results1: [SDKCaptureResult] = []
			let started1 = bridge1.capturePage(tab: 42, options: .fullPage) { results1.append($0) }
			precondition(started1.status == RI_OK && bridge1.hasPendingCaptures)
			let savedPending1 = host.pendingCaptureCallbacks.last!

			bridge1.cancelPendingCaptures(forTab: 42)
			precondition(!bridge1.hasPendingCaptures)
			precondition(host.cancelCaptureCalls.contains(where: { $0 == TestSDKHost.CancelCaptureCall(tab: 42, requestID: started1.requestID) }),
			             "cancelPendingCaptures must call tab_cancel_capture")
			precondition(results1.count == 1 && results1[0].status == RI_CANCELLED)

			// Late C callback after cancellation must be safely ignored.
			host.completeCapture(savedPending1, status: RI_OK)
			precondition(results1.count == 1, "Late callback after cancellation must not fire completion again")

			// 2. Deallocating SDKBridge while capture is in-flight calls tab_cancel_capture and does not UAF on late callback.
			host.resetRecordedCalls()
			var lateCallbackAfterDeinitFired = false
			var savedPending2: TestSDKHost.PendingCaptureCallback!
			do {
				let ephemeralBridge = SDKBridge(api: ptr)
				let started2 = ephemeralBridge.capturePage(tab: 77, options: .viewport()) { _ in
					lateCallbackAfterDeinitFired = true
				}
				precondition(started2.status == RI_OK)
				savedPending2 = host.pendingCaptureCallbacks.last!
			}
			// ephemeralBridge is now deallocated!
			precondition(host.cancelCaptureCalls.contains(where: { $0 == TestSDKHost.CancelCaptureCall(tab: 77, requestID: savedPending2.requestID) }),
			             "SDKBridge.deinit must cancel in-flight captures via tab_cancel_capture")
			host.completeCapture(savedPending2, status: RI_OK)
			precondition(!lateCallbackAfterDeinitFired,
			             "Late C capture callback after SDKBridge deinit must safely no-op without UAF")
		}
	}
}
