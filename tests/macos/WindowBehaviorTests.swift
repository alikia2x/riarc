import AppKit
import Foundation

enum WindowBehaviorTests {
	private final class TrackingActionWindow: NSWindow {
		var performZoomCount = 0
		var performMiniaturizeCount = 0
		var performCloseCount = 0
		var simulatedZoomed = false
		var simulatedFullScreen = false

		override var styleMask: NSWindow.StyleMask {
			get {
				var mask = super.styleMask
				if simulatedFullScreen {
					mask.insert(.fullScreen)
				}
				return mask
			}
			set {
				super.styleMask = newValue
			}
		}

		override var isZoomed: Bool {
			simulatedZoomed
		}

		override func performZoom(_ sender: Any?) {
			performZoomCount += 1
			simulatedZoomed.toggle()
		}

		override func performMiniaturize(_ sender: Any?) {
			performMiniaturizeCount += 1
		}

		override func performClose(_ sender: Any?) {
			performCloseCount += 1
		}
	}

	private enum MockWindowSDK {
		static var eventCallback: ri_event_callback?
		static var eventContext: UnsafeMutableRawPointer?
		static var nextProfileHandle: ri_handle = 100
		static var nextTabHandle: ri_handle = 500
		static var createdTabs: [ri_handle: String] = [:]
		static var closedTabs: [ri_handle] = []
		static var quitCount = 0

		static func reset() {
			eventCallback = nil
			eventContext = nil
			nextProfileHandle = 100
			nextTabHandle = 500
			createdTabs = [:]
			closedTabs = []
			quitCount = 0
		}

		static func makeAPI() -> ri_api_v2 {
			var api = ri_api_v2()
			api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
			api.api_version = RI_API_VERSION_2
			api.set_event_callback = { callback, context in
				MockWindowSDK.eventCallback = callback
				MockWindowSDK.eventContext = context
				return RI_OK
			}
			api.profile_open = { _, outHandle in
				MockWindowSDK.nextProfileHandle += 1
				outHandle?.pointee = MockWindowSDK.nextProfileHandle
				return RI_OK
			}
			api.profile_close = { _ in RI_OK }
			api.tab_create = { _, cURL, outHandle in
				MockWindowSDK.nextTabHandle += 1
				let handle = MockWindowSDK.nextTabHandle
				MockWindowSDK.createdTabs[handle] = cURL.map { String(cString: $0) } ?? ""
				outHandle?.pointee = handle
				return RI_OK
			}
			api.tab_close = { handle in
				MockWindowSDK.closedTabs.append(handle)
				MockWindowSDK.createdTabs.removeValue(forKey: handle)
				return RI_OK
			}
			api.tab_attach = { _, _ in RI_OK }
			api.tab_detach = { _ in RI_OK }
			api.tab_set_visible = { _, _ in RI_OK }
			api.tab_focus = { _ in RI_OK }
			api.tab_resign_focus = { _ in RI_OK }
			api.tab_navigate = { handle, cURL in
				MockWindowSDK.createdTabs[handle] = cURL.map { String(cString: $0) } ?? ""
				return RI_OK
			}
			api.request_quit = {
				MockWindowSDK.quitCount += 1
				return RI_OK
			}
			return api
		}

		static func emitProfileReady(profile: ri_handle) {
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_PROFILE_READY
			event.profile = profile
			event.code = Int32(RI_OK.rawValue)
			withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
		}

		static func emitPopup(profile: ri_handle, url: String) -> ri_handle {
			nextTabHandle += 1
			let handle = nextTabHandle
			createdTabs[handle] = url
			url.withCString { cURL in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_POPUP_CREATED
				event.profile = profile
				event.tab = 0
				event.related_tab = handle
				event.url = cURL
				withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
			}
			return handle
		}
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "com.riarc.tests.windowbehavior.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (defaults, suiteName)
	}

	private static func makeMouseEvent(
		_ type: NSEvent.EventType,
		at point: NSPoint,
		in window: NSWindow,
		clickCount: Int = 1,
		modifierFlags: NSEvent.ModifierFlags = []
	) -> NSEvent {
		NSEvent.mouseEvent(
			with: type,
			location: point,
			modifierFlags: modifierFlags,
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 0,
			clickCount: clickCount,
			pressure: type == .leftMouseDown ? 1.0 : 0.0
		)!
	}

	private static func makeKeyEvent(
		_ characters: String,
		modifiers: NSEvent.ModifierFlags,
		keyCode: UInt16,
		windowNumber: Int = 0
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: windowNumber,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	static func runAll() {
		testDoubleClickActionResolution()
		testTopBezelAndDragHandlerBehavior()
		testArcWindowZoomToggleAndPersistence()
		testSettingsAndDevToolsDoubleClickContracts()
		testCmdWClosesWindowWhenEmptyAndPreservesPrecedence()
		testCmdWOnAuxiliaryWindows()
		testStartupWindowRestorationFrameAtPresentationAndUnzoom()
		print("WindowBehaviorTests passed.")
	}

	private static func testDoubleClickActionResolution() {
		precondition(WindowTitlebarDoubleClick.resolveAction(from: nil) == .maximize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "") == .maximize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "   ") == .maximize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "Maximize") == .maximize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "maximize") == .maximize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "Fill") == .fill)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "Zoom") == .zoom)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "Minimize") == .minimize)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "None") == .doNothing)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "none") == .doNothing)
		precondition(WindowTitlebarDoubleClick.resolveAction(from: "UnexpectedValue") == .maximize)
	}

	private static func testTopBezelAndDragHandlerBehavior() {
		let originalProvider = WindowTitlebarDoubleClick.actionProvider
		defer { WindowTitlebarDoubleClick.actionProvider = originalProvider }

		let window = TrackingActionWindow(
			contentRect: NSRect(x: 100, y: 100, width: 1200, height: 800),
			styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		window.contentView = layout
		var presentation = SidebarPresentation()
		presentation.pinned = true
		presentation.resize(to: 240)
		layout.apply(presentation, animated: false)
		layout.layoutSubtreeIfNeeded()

		let topBezelPoint = NSPoint(x: 700, y: layout.bounds.height - 4)
		let stageInteriorPoint = NSPoint(x: 700, y: 400)
		let dockedSidebarTopPoint = NSPoint(x: 120, y: layout.bounds.height - 3)
		let sidebarTabListPoint = NSPoint(x: 120, y: 400)

		precondition(layout.isPointInTitlebarDragRegion(topBezelPoint),
		             "top bezel strip over stage must be a titlebar drag region")
		precondition(layout.isPointInTitlebarDragRegion(dockedSidebarTopPoint),
		             "top padding strip of docked sidebar must be a titlebar drag region")
		precondition(!layout.isPointInTitlebarDragRegion(stageInteriorPoint),
		             "stage interior must not be a titlebar drag region")
		precondition(!layout.isPointInTitlebarDragRegion(sidebarTabListPoint),
		             "sidebar tab list area must not be a titlebar drag region")

		// Maximize action on double-click toggles zoom; single-click and dragged double-click do not.
		WindowTitlebarDoubleClick.actionProvider = { .maximize }
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 1))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 1))
		precondition(window.performZoomCount == 0, "single-click on top bezel must not zoom window")

		// Control-click must not zoom.
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2, modifierFlags: .control))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2, modifierFlags: .control))
		precondition(window.performZoomCount == 0, "control double-click must not zoom window")

		// Double-click moved past drag tolerance must not zoom.
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: NSPoint(x: topBezelPoint.x + 12, y: topBezelPoint.y), in: window, clickCount: 2))
		precondition(window.performZoomCount == 0, "dragged double-click must not zoom window")

		// Clean double-click triggers zoom twice (toggle on and back off).
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
		precondition(window.performZoomCount == 1 && window.simulatedZoomed,
		             "double-clicking top bezel with Maximize must zoom window")
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
		precondition(window.performZoomCount == 2 && !window.simulatedZoomed,
		             "double-clicking top bezel again must restore window")

		// Minimize action.
		WindowTitlebarDoubleClick.actionProvider = { .minimize }
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
		precondition(window.performMiniaturizeCount == 1 && window.performZoomCount == 2,
		             "double-clicking top bezel with Minimize must call performMiniaturize")

		// None action.
		WindowTitlebarDoubleClick.actionProvider = { .doNothing }
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
		precondition(window.performMiniaturizeCount == 1 && window.performZoomCount == 2,
		             "double-clicking top bezel with None must do nothing")

		// Blocked while HTML5 fullscreen or Command Bar is open or modal is presented.
		WindowTitlebarDoubleClick.actionProvider = { .maximize }
		layout.setHTML5FullScreen(true)
		precondition(!layout.isPointInTitlebarDragRegion(topBezelPoint))
		layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
		layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
		precondition(window.performZoomCount == 2, "HTML5 fullscreen must block titlebar double-click")
		layout.setHTML5FullScreen(false)

		layout.commandBar.show(newTab: true, value: "", theme: .default)
		precondition(!layout.isPointInTitlebarDragRegion(topBezelPoint))
		layout.commandBar.dismiss()

		// Floating sidebar leaves top 8pt strip above sidebar draggable.
		presentation.pinned = false
		presentation.setHovered(true)
		layout.apply(presentation, animated: false)
		layout.layoutSubtreeIfNeeded()
		let aboveFloatingSidebar = NSPoint(x: 120, y: layout.bounds.height - 3)
		precondition(layout.isPointInTitlebarDragRegion(aboveFloatingSidebar),
		             "top bezel strip above floating sidebar must be draggable")
	}

	private static func testArcWindowZoomToggleAndPersistence() {
		let originalProvider = WindowTitlebarDoubleClick.actionProvider
		defer { WindowTitlebarDoubleClick.actionProvider = originalProvider }
		WindowTitlebarDoubleClick.actionProvider = { .maximize }

		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		MockWindowSDK.reset()
		var api = MockWindowSDK.makeAPI()
		let store = try! WorkspaceStore.inMemory()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }

			let window = coordinator.window
			let layout = coordinator.layout
			let initialFrame = NSRect(x: 140, y: 180, width: 1000, height: 680)
			window.setFrame(initialFrame, display: false)
			coordinator.persistCurrentWindowState()
			let initialDescriptor = window.frameDescriptor
			precondition(!window.isZoomed && !prefs.windowZoomed)

			// Move window and immediately zoom before debounce fires: windowShouldZoom must capture the moved frame.
			let movedFrame = NSRect(x: 220, y: 210, width: 960, height: 640)
			window.setFrame(movedFrame, display: false)
			let movedDescriptor = window.frameDescriptor.trimmingCharacters(in: .whitespacesAndNewlines)
			precondition(movedDescriptor != initialDescriptor)
			layout.layoutSubtreeIfNeeded()

			let topBezelPoint = NSPoint(x: layout.bounds.midX, y: layout.bounds.height - 4)
			layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
			layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
			precondition(window.isZoomed, "double-clicking ArcWindow top bezel must zoom window")
			if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
				precondition(window.frame == visibleFrame,
				             "zoomed ArcWindow frame must match screen visibleFrame (got \(window.frame), expected \(visibleFrame))")
			}
			coordinator.persistCurrentWindowState()
			precondition(prefs.windowZoomed, "zoomed state must persist to isolated preferences")
			precondition(prefs.windowFrameDescriptor == movedDescriptor,
			             "zooming must preserve the latest unzoomed frame descriptor before zoom")

			// Double-clicking again on the zoomed window's top bezel restores the moved frame cleanly and clears windowZoomed.
			let zoomedTopBezelPoint = NSPoint(x: layout.bounds.midX, y: layout.bounds.height - 4)
			layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: zoomedTopBezelPoint, in: window, clickCount: 2))
			layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: zoomedTopBezelPoint, in: window, clickCount: 2))
			precondition(!window.isZoomed, "second double-click must restore unzoomed ArcWindow")
			precondition(window.frame == movedFrame,
			             "restored frame must match pre-zoom frame (got \(window.frame), expected \(movedFrame))")
			coordinator.persistCurrentWindowState()
			precondition(!prefs.windowZoomed, "unzoomed state must persist to isolated preferences")
			precondition(prefs.windowFrameDescriptor == movedDescriptor)
		}
	}

	private static func testSettingsAndDevToolsDoubleClickContracts() {
		let originalProvider = WindowTitlebarDoubleClick.actionProvider
		defer { WindowTitlebarDoubleClick.actionProvider = originalProvider }

		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// Settings window is non-resizable with disabled zoom button: Maximize is rejected, Minimize is allowed.
		let settings = SettingsWindowController(preferences: prefs)
		let settingsWindow = settings.window!
		precondition(!settingsWindow.styleMask.contains(.resizable))
		precondition(!settingsWindow.styleMask.contains(.fullSizeContentView))
		precondition(!WindowTitlebarDoubleClick.perform(on: settingsWindow, action: .maximize))
		precondition(!WindowTitlebarDoubleClick.perform(on: settingsWindow, action: .doNothing))
		precondition(settingsWindow.styleMask.contains(.miniaturizable)
		             && settingsWindow.standardWindowButton(.miniaturizeButton)?.isEnabled != false)

		// DevTools window uses native titlebar (no fullSizeContentView) and supports resizable zoom.
		let devTools = DevToolsWindowController(tabHandle: 77, urlString: "https://example.com", preferences: prefs, showWindow: false)
		let devToolsWindow = devTools.window!
		precondition(!devToolsWindow.styleMask.contains(.fullSizeContentView))
		precondition(devToolsWindow.styleMask.contains(.resizable))
		precondition(!devToolsWindow.isZoomed)
		precondition(WindowTitlebarDoubleClick.perform(on: devToolsWindow, action: .maximize))
		precondition(devToolsWindow.isZoomed)
		precondition(WindowTitlebarDoubleClick.perform(on: devToolsWindow, action: .maximize))
		precondition(!devToolsWindow.isZoomed)
		devTools.dismissProgrammatically()
	}

	private static func testCmdWClosesWindowWhenEmptyAndPreservesPrecedence() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)
		prefs.warnBeforeQuitting = false

		MockWindowSDK.reset()
		var api = MockWindowSDK.makeAPI()
		let store = try! WorkspaceStore.inMemory()
		let closeMenuItem = NSMenuItem(
			title: "Archive Tab",
			action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
			keyEquivalent: "w"
		)
		closeMenuItem.representedObject = BrowserCommand.closeTab()

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
			MockWindowSDK.emitProfileReady(profile: profileHandle)
			let cmdW = makeKeyEvent("w", modifiers: .command, keyCode: 13, windowNumber: coordinator.window.windowNumber)

			// 1. Empty Space: Cmd+W validates as "Close Window" and closes via standard window close path.
			precondition(coordinator.activeItem == nil && coordinator.state.activeAttachedHandle == nil)
			precondition(coordinator.canPerform(.closeTab()))
			precondition(coordinator.validateMenuItem(closeMenuItem))
			precondition(closeMenuItem.title == "Close Window")
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(MockWindowSDK.quitCount == 1,
			             "Cmd+W on empty Space with warnBeforeQuitting=false must follow window close path")

			// 1b. With warnBeforeQuitting=true, Cmd+W presents the quit confirmation modal instead of quitting.
			prefs.warnBeforeQuitting = true
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(MockWindowSDK.quitCount == 1)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation,
			             "Cmd+W on empty Space with warnBeforeQuitting=true must present quit confirmation modal")
			ArcModalPresenter.dismiss(in: coordinator.window, notify: false)
			prefs.warnBeforeQuitting = false

			// 2. Active Today tab: Cmd+W closes tab first; second Cmd+W closes window.
			let tab1 = MockWindowSDK.emitPopup(profile: profileHandle, url: "https://one.example/")
			precondition(coordinator.state.activeAttachedHandle == tab1)
			precondition(coordinator.validateMenuItem(closeMenuItem) && closeMenuItem.title == "Archive Tab")

			// 2a. Command Bar takes precedence over active tab.
			coordinator.perform(.editLocation)
			precondition(!coordinator.layout.commandBar.isHidden)
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(coordinator.layout.commandBar.isHidden && coordinator.state.activeAttachedHandle == tab1 && MockWindowSDK.quitCount == 1,
			             "Cmd+W must dismiss Command Bar before closing tab or window")

			// 2b. Peek takes precedence over active tab.
			var peekHandle: ri_handle = 0
			_ = "https://peek.example/".withCString { ptr.pointee.tab_create?(profileHandle, $0, &peekHandle) }
			coordinator.presentPeek(
				handle: peekHandle,
				profileID: coordinator.activeProfile!.id,
				sourceItemID: coordinator.activeItem?.id,
				url: "https://peek.example/",
				title: "Peek"
			)
			precondition(peekHandle != 0 && coordinator.state.activePeek != nil)
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(coordinator.state.activePeek == nil && coordinator.state.activeAttachedHandle == tab1 && MockWindowSDK.quitCount == 1,
			             "Cmd+W must dismiss Peek before closing tab or window")

			// 2c. Closing the only Today tab archives it without closing the window.
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(coordinator.state.activeAttachedHandle == nil && MockWindowSDK.quitCount == 1,
			             "Cmd+W with an active Today tab must close that tab first")

			// 2d. Pressing Cmd+W again when no tab remains open closes the window.
			precondition(coordinator.validateMenuItem(closeMenuItem) && closeMenuItem.title == "Close Window")
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(MockWindowSDK.quitCount == 2,
			             "second Cmd+W after closing last tab must close the browser window")

			// 3. Loaded Pinned tab: first Cmd+W unloads to dormant; second Cmd+W closes window.
			let pinnedTab = MockWindowSDK.emitPopup(profile: profileHandle, url: "https://pinned.example/")
			let pinnedItemID = coordinator.activeItem!.id
			coordinator.pinItem(pinnedItemID)
			precondition(coordinator.state.activeAttachedHandle == pinnedTab)
			precondition(coordinator.validateMenuItem(closeMenuItem) && closeMenuItem.title == "Close Tab")

			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(coordinator.state.activeAttachedHandle == nil && MockWindowSDK.quitCount == 2,
			             "Cmd+W on loaded Pinned tab must unload it first without closing window")
			precondition(coordinator.snapshot.items.contains { $0.id == pinnedItemID },
			             "unloading Pinned tab must keep sidebar item")

			precondition(coordinator.validateMenuItem(closeMenuItem) && closeMenuItem.title == "Close Window")
			precondition(coordinator.window.performKeyEquivalent(with: cmdW))
			precondition(MockWindowSDK.quitCount == 3,
			             "Cmd+W with only dormant Pinned tab and no open tab must close the browser window")
		}
	}

	private static func testCmdWOnAuxiliaryWindows() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// DevToolsWindow Cmd+W closes DevTools window.
		final class DevToolsCloseDelegate: DevToolsWindowDelegate {
			var closeRequests = 0
			func devToolsWindowDidRequestClose(_ controller: DevToolsWindowController) { closeRequests += 1 }
			func devToolsWindow(_ controller: DevToolsWindowController, performCommand command: BrowserCommand) -> Bool { false }
		}
		let dtController = DevToolsWindowController(tabHandle: 11, urlString: "https://example.com", preferences: prefs, showWindow: false)
		let dtDelegate = DevToolsCloseDelegate()
		dtController.delegate = dtDelegate
		let dtCmdW = makeKeyEvent("w", modifiers: .command, keyCode: 13, windowNumber: dtController.window!.windowNumber)
		precondition(dtController.window!.performKeyEquivalent(with: dtCmdW))
		precondition(dtDelegate.closeRequests == 1, "Cmd+W on DevToolsWindow must close DevTools")
		dtController.dismissProgrammatically()

		// StandalonePopupWindow Cmd+W closes popup window.
		final class PopupCloseDelegate: StandalonePopupWindowDelegate {
			var closeRequests = 0
			func standalonePopupWindowDidRequestClose(_ controller: StandalonePopupWindowController) { closeRequests += 1 }
			func standalonePopupWindow(_ controller: StandalonePopupWindowController, didRespondToPermission requestID: UInt64, decision: ri_permission_decision) {}
		}
		let popupController = StandalonePopupWindowController(tabHandle: 12, profileID: UUID(), urlString: "https://popup.example/", showWindow: false)
		let popupDelegate = PopupCloseDelegate()
		popupController.delegate = popupDelegate
		let popupCmdW = makeKeyEvent("w", modifiers: .command, keyCode: 13, windowNumber: popupController.window!.windowNumber)
		precondition(popupController.window!.performKeyEquivalent(with: popupCmdW))
		precondition(popupDelegate.closeRequests == 1, "Cmd+W on StandalonePopupWindow must close popup")
		popupController.dismissProgrammatically()
	}

	private static func testStartupWindowRestorationFrameAtPresentationAndUnzoom() {
		let originalProvider = WindowTitlebarDoubleClick.actionProvider
		defer { WindowTitlebarDoubleClick.actionProvider = originalProvider }
		WindowTitlebarDoubleClick.actionProvider = { .maximize }

		// Multi-screen target screen selection for zoomed startup.
		let primaryScreen = NSRect(x: 0, y: 25, width: 1440, height: 875)
		let secondaryScreen = NSRect(x: 1440, y: 0, width: 1920, height: 1055)
		let secondaryUnzoomed = NSRect(x: 1600, y: 120, width: 1000, height: 700)
		precondition(
			WindowFramePersistence.targetScreenFrame(for: secondaryUnzoomed, screens: [primaryScreen, secondaryScreen]) == secondaryScreen,
			"zoomed startup must pick the screen containing the saved unzoomed frame"
		)
		let disconnectedUnzoomed = NSRect(x: 4000, y: 120, width: 1000, height: 700)
		precondition(
			WindowFramePersistence.targetScreenFrame(for: disconnectedUnzoomed, screens: [primaryScreen, secondaryScreen]) == primaryScreen,
			"zoomed startup for an offscreen saved frame must fall back to the primary screen"
		)

		let screens = NSScreen.screens.map(\.visibleFrame)
		guard let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
			return
		}
		let savedUnzoomedFrame = NSRect(
			x: visibleFrame.minX + 90,
			y: visibleFrame.minY + 70,
			width: min(920, max(620, visibleFrame.width - 180)),
			height: min(640, max(420, visibleFrame.height - 140))
		)
		let expectedUnzoomedFrame = WindowFramePersistence.resolvedFrame(
			from: savedUnzoomedFrame,
			minSize: NSSize(width: 620, height: 420),
			screens: screens
		)
		let savedDescriptor = "\(Int(savedUnzoomedFrame.origin.x)) \(Int(savedUnzoomedFrame.origin.y)) \(Int(savedUnzoomedFrame.width)) \(Int(savedUnzoomedFrame.height))"

		// 1. Zoomed startup: window is already at screen visibleFrame before makeKeyAndOrderFront,
		//    and unzooming via titlebar double-click restores the saved unzoomed frame.
		do {
			let (defaults, suiteName) = makeIsolatedDefaults()
			defer { defaults.removePersistentDomain(forName: suiteName) }
			let prefs = BrowserPreferences(userDefaults: defaults)
			prefs.setWindowFrameDescriptor(savedDescriptor)
			prefs.setWindowZoomed(true)

			MockWindowSDK.reset()
			var api = MockWindowSDK.makeAPI()
			let store = try! WorkspaceStore.inMemory()
			withUnsafePointer(to: &api) { ptr in
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: true,
					preferences: prefs
				)
				defer { coordinator.stop() }

				let window = coordinator.window
				let layout = coordinator.layout
				let expectedZoomedFrame = WindowFramePersistence.targetScreenFrame(
					for: expectedUnzoomedFrame,
					screens: screens
				) ?? visibleFrame

				precondition(window.frameAtPresentation == expectedZoomedFrame,
				             "zoomed startup must present window already at final zoomed frame (got \(String(describing: window.frameAtPresentation)), expected \(expectedZoomedFrame))")
				precondition(window.frame == expectedZoomedFrame,
				             "zoomed startup window frame must match screen visibleFrame")
				precondition(layout.bounds.size == expectedZoomedFrame.size,
				             "zoomed startup layout must already match zoomed frame size")
				precondition(window.isZoomed, "zoomed startup window must report isZoomed")
				precondition(coordinator.lastUnzoomedWindowFrameDescriptor == savedDescriptor,
				             "zoomed startup must preserve lastUnzoomedWindowFrameDescriptor")
				precondition(prefs.windowZoomed && prefs.windowFrameDescriptor == savedDescriptor,
				             "zoomed startup must not clobber persisted zoom or unzoomed frame prefs")

				// First titlebar double-click unzooms directly to the saved unzoomed frame.
				let topBezelPoint = NSPoint(x: layout.bounds.midX, y: layout.bounds.height - 4)
				layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: topBezelPoint, in: window, clickCount: 2))
				layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: topBezelPoint, in: window, clickCount: 2))
				precondition(!window.isZoomed, "titlebar double-click after zoomed startup must unzoom window")
				precondition(window.frame == expectedUnzoomedFrame,
				             "unzooming after zoomed startup must restore saved unzoomed frame (got \(window.frame), expected \(expectedUnzoomedFrame))")
				coordinator.persistCurrentWindowState()
				precondition(!prefs.windowZoomed, "persisting after unzoom must clear windowZoomed")

				// Re-zooming and unzooming again continues to round-trip cleanly.
				layout.layoutSubtreeIfNeeded()
				let unzoomedTopBezel = NSPoint(x: layout.bounds.midX, y: layout.bounds.height - 4)
				layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: unzoomedTopBezel, in: window, clickCount: 2))
				layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: unzoomedTopBezel, in: window, clickCount: 2))
				precondition(window.isZoomed && window.frame == expectedZoomedFrame,
				             "re-zooming after restored unzoom must return to visibleFrame")

				layout.layoutSubtreeIfNeeded()
				let reZoomedTopBezel = NSPoint(x: layout.bounds.midX, y: layout.bounds.height - 4)
				layout.mouseDown(with: makeMouseEvent(.leftMouseDown, at: reZoomedTopBezel, in: window, clickCount: 2))
				layout.mouseUp(with: makeMouseEvent(.leftMouseUp, at: reZoomedTopBezel, in: window, clickCount: 2))
				precondition(!window.isZoomed && window.frame == expectedUnzoomedFrame,
				             "unzooming a second time must still restore the unzoomed frame")
			}
		}

		// 2. Zoomed startup with no saved frame descriptor still presents zoomed and unzooms cleanly.
		do {
			let (defaults, suiteName) = makeIsolatedDefaults()
			defer { defaults.removePersistentDomain(forName: suiteName) }
			let prefs = BrowserPreferences(userDefaults: defaults)
			prefs.setWindowZoomed(true)

			MockWindowSDK.reset()
			var api = MockWindowSDK.makeAPI()
			let store = try! WorkspaceStore.inMemory()
			withUnsafePointer(to: &api) { ptr in
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: true,
					preferences: prefs
				)
				defer { coordinator.stop() }

				let window = coordinator.window
				let expectedZoomedFrame = (window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? visibleFrame
				precondition(window.frameAtPresentation == expectedZoomedFrame,
				             "zoomed startup without saved descriptor must present at screen visibleFrame")
				precondition(window.isZoomed)

				window.performZoom(nil)
				precondition(!window.isZoomed, "unzooming without saved descriptor must restore default unzoomed frame")
				precondition(window.frame != expectedZoomedFrame)
			}
		}

		// 3. Unzoomed startup: window is already at the saved unzoomed frame at presentation time.
		do {
			let (defaults, suiteName) = makeIsolatedDefaults()
			defer { defaults.removePersistentDomain(forName: suiteName) }
			let prefs = BrowserPreferences(userDefaults: defaults)
			prefs.setWindowFrameDescriptor(savedDescriptor)
			prefs.setWindowZoomed(false)

			MockWindowSDK.reset()
			var api = MockWindowSDK.makeAPI()
			let store = try! WorkspaceStore.inMemory()
			withUnsafePointer(to: &api) { ptr in
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: true,
					preferences: prefs
				)
				defer { coordinator.stop() }

				let window = coordinator.window
				precondition(window.frameAtPresentation == expectedUnzoomedFrame,
				             "unzoomed startup must present window at saved unzoomed frame (got \(String(describing: window.frameAtPresentation)), expected \(expectedUnzoomedFrame))")
				precondition(window.frame == expectedUnzoomedFrame)
				precondition(!window.isZoomed)
			}
		}
	}
}
