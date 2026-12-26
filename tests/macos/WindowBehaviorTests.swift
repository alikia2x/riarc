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

	private static func pumpMainRunLoop() {
		RunLoop.main.run(until: Date().addingTimeInterval(0.05))
	}

	static func runAll() {
		testDoubleClickActionResolution()
		testTopBezelAndDragHandlerBehavior()
		testArcWindowZoomToggleAndPersistence()
		testSidebarAndSplitHeaderDragAreasAndHitTesting()
		testSettingsAndDevToolsDoubleClickContracts()
		testCmdWClosesWindowWhenEmptyAndPreservesPrecedence()
		testCmdWOnAuxiliaryWindows()
		testWindowCornerMaskAndBorderInvariants()
		testWindowResizeAndZoomSyncsAllVisibleViewsAndLayers()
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

	private static func testSidebarAndSplitHeaderDragAreasAndHitTesting() {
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
		presentation.resize(to: 260)
		layout.apply(presentation, animated: false)
		layout.sidebar.trafficLightHost.install(in: window)
		layout.layoutSubtreeIfNeeded()
		pumpMainRunLoop()
		layout.layoutSubtreeIfNeeded()

		// 1. Native traffic light buttons own their own hit rects.
		let trafficHost = layout.sidebar.trafficLightHost
		precondition(trafficHost.managedButtons.count == 3)
		for button in trafficHost.managedButtons {
			let centerInWindow = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
			let hit = layout.hitTest(centerInWindow)
			precondition(hit === button,
			             "traffic light button must receive its own hit test (got \(String(describing: hit)))")
		}

		// Empty gap between traffic light buttons hits trafficLightHost and triggers double-click action.
		let gapX = (trafficHost.managedButtons[0].frame.maxX + trafficHost.managedButtons[1].frame.minX) * 0.5
		let gapPointInWindow = trafficHost.convert(NSPoint(x: gapX, y: trafficHost.bounds.midY), to: nil)
		let gapHit = layout.hitTest(gapPointInWindow)
		precondition(gapHit === trafficHost && trafficHost.mouseDownCanMoveWindow,
		             "empty space between traffic lights must support window drag")
		WindowTitlebarDoubleClick.actionProvider = { .maximize }
		trafficHost.mouseDown(with: makeMouseEvent(.leftMouseDown, at: gapPointInWindow, in: window, clickCount: 2))
		trafficHost.mouseUp(with: makeMouseEvent(.leftMouseUp, at: gapPointInWindow, in: window, clickCount: 2))
		precondition(window.performZoomCount == 1,
		             "double-clicking empty space beside traffic lights must zoom window")

		// 2. Sidebar header empty spacer hits WindowTitlebarDragView; sidebar toggle button does not.
		let sidebarToolbarMidY = layout.bounds.height - SidebarHeaderView.topPadding - SidebarHeaderView.toolbarRowHeight * 0.5
		let sidebarToggleCenterX = SidebarHeaderView.toolbarHorizontalPadding
			+ SidebarHeaderView.trafficLightClearanceWidth
			+ SidebarHeaderView.toolbarButtonSize * 0.5
		let sidebarToggleHit = layout.hitTest(NSPoint(x: sidebarToggleCenterX, y: sidebarToolbarMidY))
		precondition(!(sidebarToggleHit is WindowTitlebarDragView),
		             "sidebar toggle button must not be shadowed by WindowTitlebarDragView")

		let sidebarSpacerX: CGFloat = 128
		let sidebarSpacerHit = layout.hitTest(NSPoint(x: sidebarSpacerX, y: sidebarToolbarMidY))
		guard let sidebarDragView = sidebarSpacerHit as? WindowTitlebarDragView else {
			fatalError("expected WindowTitlebarDragView in sidebar header empty space, got \(String(describing: sidebarSpacerHit))")
		}
		precondition(sidebarDragView.mouseDownCanMoveWindow)
		WindowTitlebarDoubleClick.actionProvider = { .minimize }
		sidebarDragView.mouseDown(with: makeMouseEvent(.leftMouseDown, at: NSPoint(x: sidebarSpacerX, y: sidebarToolbarMidY), in: window, clickCount: 2))
		sidebarDragView.mouseUp(with: makeMouseEvent(.leftMouseUp, at: NSPoint(x: sidebarSpacerX, y: sidebarToolbarMidY), in: window, clickCount: 2))
		precondition(window.performMiniaturizeCount == 1,
		             "double-clicking sidebar header empty space with Minimize must miniaturize window")

		// 3. Split View top bar empty spacer hits WindowTitlebarDragView; close button does not.
		let pane1 = StagePaneDescriptor(itemID: UUID(), title: "One", urlString: "https://one.example", isFocused: true)
		let pane2 = StagePaneDescriptor(itemID: UUID(), title: "Two", urlString: "https://two.example", isFocused: false)
		layout.stage.setSplitPanes([pane1, pane2], ratios: [0.5, 0.5], theme: .default)
		layout.layoutSubtreeIfNeeded()
		pumpMainRunLoop()
		layout.layoutSubtreeIfNeeded()

		let paneView = layout.stage.paneViews[0]
		var focusCount = 0
		paneView.headerModel.onFocus = { focusCount += 1 }
		let paneFrameInLayout = layout.stage.paneFrame(for: pane1.itemID, in: layout)!
		let paneBarMidY = paneFrameInLayout.maxY - StagePaneView.toolbarHeight * 0.5

		// Empty area between leading controls and centered URL pill.
		let splitLeftSpacerX = paneFrameInLayout.minX + 125
		let splitLeftHit = layout.hitTest(NSPoint(x: splitLeftSpacerX, y: paneBarMidY))
		guard let splitDragView = splitLeftHit as? WindowTitlebarDragView else {
			fatalError("expected WindowTitlebarDragView in Split View top bar empty space, got \(String(describing: splitLeftHit))")
		}
		precondition(splitDragView.mouseDownCanMoveWindow)

		// Single-click focuses pane without zooming/minimizing.
		WindowTitlebarDoubleClick.actionProvider = { .maximize }
		let splitPt = NSPoint(x: splitLeftSpacerX, y: paneBarMidY)
		splitDragView.mouseDown(with: makeMouseEvent(.leftMouseDown, at: splitPt, in: window, clickCount: 1))
		splitDragView.mouseUp(with: makeMouseEvent(.leftMouseUp, at: splitPt, in: window, clickCount: 1))
		precondition(focusCount == 1 && window.performZoomCount == 1,
		             "single-click on Split View top bar empty space must focus pane without zooming")

		// Double-click respects Maximize, Minimize, and None.
		splitDragView.mouseDown(with: makeMouseEvent(.leftMouseDown, at: splitPt, in: window, clickCount: 2))
		splitDragView.mouseUp(with: makeMouseEvent(.leftMouseUp, at: splitPt, in: window, clickCount: 2))
		precondition(window.performZoomCount == 2,
		             "double-clicking Split View top bar empty space with Maximize must zoom window")

		WindowTitlebarDoubleClick.actionProvider = { .doNothing }
		splitDragView.mouseDown(with: makeMouseEvent(.leftMouseDown, at: splitPt, in: window, clickCount: 2))
		splitDragView.mouseUp(with: makeMouseEvent(.leftMouseUp, at: splitPt, in: window, clickCount: 2))
		precondition(window.performZoomCount == 2 && window.performMiniaturizeCount == 1,
		             "double-clicking Split View top bar empty space with None must do nothing")

		// Close button on the trailing edge of Split View top bar is not shadowed.
		let splitCloseX = paneFrameInLayout.maxX - StagePaneView.headerHorizontalPadding - StagePaneView.toolbarButtonSize * 0.5
		let splitCloseHit = layout.hitTest(NSPoint(x: splitCloseX, y: paneBarMidY))
		precondition(!(splitCloseHit is WindowTitlebarDragView),
		             "Split View close button must not be shadowed by WindowTitlebarDragView")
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

	private static func sampleMaskAlphaCorners(of mask: NSImage, size: NSSize) -> (tl: CGFloat, tr: CGFloat, bl: CGFloat, br: CGFloat, center: CGFloat, edges: [CGFloat]) {
		let w = Int(size.width)
		let h = Int(size.height)
		let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: w,
			pixelsHigh: h,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		NSColor.clear.setFill()
		NSRect(x: 0, y: 0, width: w, height: h).fill()
		mask.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
		NSGraphicsContext.restoreGraphicsState()
		func alpha(_ x: Int, _ y: Int) -> CGFloat {
			rep.colorAt(x: x, y: y)?.alphaComponent ?? -1
		}
		return (
			tl: alpha(0, 0),
			tr: alpha(w - 1, 0),
			bl: alpha(0, h - 1),
			br: alpha(w - 1, h - 1),
			center: alpha(w / 2, h / 2),
			edges: [alpha(w / 2, 0), alpha(w / 2, h - 1), alpha(0, h / 2), alpha(w - 1, h / 2)]
		)
	}

	private static func testWindowCornerMaskAndBorderInvariants() {
		// Verify continuous 9-slice mask cap insets and all 4 corner alphas across OS radii and scales.
		for radius in [ArcLayoutContainerView.windowCornerRadius, ArcLayoutContainerView.modernWindowCornerRadius] {
			let expectedCap = ArcLayoutContainerView.windowCornerMaskCapInset(for: radius)
			for scale: CGFloat in [1.0, 2.0] {
				let mask = ArcLayoutContainerView.makeWindowCornerMaskImage(cornerRadius: radius, scale: scale)
				precondition(mask.resizingMode == .stretch, "window corner mask must be stretchable")
				precondition(mask.capInsets.top == expectedCap &&
				             mask.capInsets.left == expectedCap &&
				             mask.capInsets.bottom == expectedCap &&
				             mask.capInsets.right == expectedCap,
				             "window corner mask capInsets must cover the full continuous curve")
				guard let rep = mask.representations.first as? NSBitmapImageRep else {
					fatalError("expected NSBitmapImageRep backing for window corner mask")
				}
				let expectedPixels = Int((mask.size.width * scale).rounded(.up))
				precondition(rep.pixelsWide == expectedPixels && rep.pixelsHigh == expectedPixels,
				             "window corner mask backing resolution must match scale factor \(scale)")
				let sampled = sampleMaskAlphaCorners(of: mask, size: NSSize(width: 400, height: 300))
				precondition(sampled.tl == 0 && sampled.tr == 0 && sampled.bl == 0 && sampled.br == 0,
				             "all four outer corners of window mask must be transparent (got \(sampled))")
				precondition(sampled.center == 1 && sampled.edges.allSatisfy { $0 == 1 },
				             "window mask center and edge midpoints must be opaque (got \(sampled))")
			}
		}

		let window = ArcWindow()
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
		window.contentView = container
		var docked = SidebarPresentation()
		docked.pinned = true
		docked.resize(to: 240)
		container.apply(docked, animated: false)
		container.applyTheme(.ocean, animated: false)
		container.layoutSubtreeIfNeeded()

		// Window transparency, shadow, and titlebar style invariants.
		precondition(!window.isOpaque && window.backgroundColor == .clear && window.hasShadow,
		             "ArcWindow must remain transparent with native drop shadow")
		precondition(window.titlebarAppearsTransparent && window.titleVisibility == .hidden &&
		             window.styleMask.contains(.fullSizeContentView),
		             "ArcWindow must keep transparent full-size content titlebar")

		let expectedRadius = ArcLayoutContainerView.resolvedWindowCornerRadius(
			hostCornerRadius: container.superview?.layer?.cornerRadius
		)

		func assertRoundedChrome(label: String, expectBorderVisible: Bool) {
			precondition(container.layer?.cornerRadius == 0 && container.layer?.masksToBounds == false,
			             "\(label): root container must stay unclipped so behind-window vibrancy uses maskImage")
			precondition(container.background.material == .sidebar &&
			             container.background.blendingMode == .behindWindow &&
			             container.background.state == .followsWindowActiveState &&
			             (container.background.layer?.cornerRadius ?? 0) == 0,
			             "\(label): backdrop vibrancy invariants violated")
			guard let mask = container.background.maskImage else {
				fatalError("\(label): backdrop NSVisualEffectView must have a window corner maskImage")
			}
			precondition(mask.resizingMode == .stretch)
			let sampled = sampleMaskAlphaCorners(of: mask, size: NSSize(width: 200, height: 150))
			precondition(sampled.tl == 0 && sampled.tr == 0 && sampled.bl == 0 && sampled.br == 0 && sampled.center == 1,
			             "\(label): backdrop maskImage must clear all four outer corners")
			precondition(container.tint.layer?.cornerRadius == expectedRadius &&
			             container.tint.layer?.cornerCurve == .continuous &&
			             container.tint.layer?.masksToBounds == true,
			             "\(label): tint layer must clip tint/gradient/noise to continuous window radius")
			precondition(container.windowBorderView.frame == container.bounds &&
			             container.windowBorderView.layer?.cornerRadius == expectedRadius &&
			             container.windowBorderView.layer?.cornerCurve == .continuous &&
			             container.windowBorderView.layer?.borderWidth == ArcLayoutContainerView.windowBorderWidth &&
			             container.windowBorderView.layer?.masksToBounds == false &&
			             container.windowBorderView.isHidden == !expectBorderVisible,
			             "\(label): window border invariants violated")
		}

		// 1. Unzoomed state.
		assertRoundedChrome(label: "unzoomed", expectBorderVisible: true)

		// 2. Zoomed / filled state.
		if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
			window.setFrame(visibleFrame, display: false)
			container.layoutSubtreeIfNeeded()
			precondition(window.isZoomed, "window filled to screen visibleFrame must report isZoomed")
			assertRoundedChrome(label: "zoomed", expectBorderVisible: true)
		}

		// 3. Windowed HTML5 fullscreen hides border while preserving corner mask/clipping.
		container.setHTML5FullScreen(true)
		container.layoutSubtreeIfNeeded()
		assertRoundedChrome(label: "windowed HTML5 fullscreen", expectBorderVisible: false)
		container.setHTML5FullScreen(false)
		container.layoutSubtreeIfNeeded()
		assertRoundedChrome(label: "post HTML5 fullscreen", expectBorderVisible: true)

		// 4. Native fullscreen clears corner mask, tint clipping, and border.
		let fullScreenWindow = TrackingActionWindow(
			contentRect: NSRect(x: 100, y: 100, width: 1280, height: 820),
			styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		let fullScreenContainer = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
		fullScreenWindow.contentView = fullScreenContainer
		fullScreenContainer.layoutSubtreeIfNeeded()
		precondition(fullScreenContainer.background.maskImage != nil && !fullScreenContainer.windowBorderView.isHidden)

		fullScreenWindow.simulatedFullScreen = true
		fullScreenContainer.syncWindowCornerChrome()
		fullScreenContainer.layoutSubtreeIfNeeded()
		precondition(fullScreenContainer.background.maskImage == nil,
		             "native fullscreen must clear backdrop corner maskImage")
		precondition(fullScreenContainer.tint.layer?.cornerRadius == 0 && fullScreenContainer.tint.layer?.masksToBounds == false,
		             "native fullscreen must disable tint corner clipping")
		precondition(fullScreenContainer.windowBorderView.layer?.cornerRadius == 0 && fullScreenContainer.windowBorderView.isHidden,
		             "native fullscreen must hide window border and clear corner radius")

		// 5. Exiting native fullscreen restores rounded mask, tint clipping, and border.
		fullScreenWindow.simulatedFullScreen = false
		fullScreenContainer.syncWindowCornerChrome()
		fullScreenContainer.layoutSubtreeIfNeeded()
		precondition(fullScreenContainer.background.maskImage != nil &&
		             fullScreenContainer.tint.layer?.cornerRadius == expectedRadius &&
		             fullScreenContainer.tint.layer?.masksToBounds == true &&
		             fullScreenContainer.windowBorderView.layer?.cornerRadius == expectedRadius &&
		             !fullScreenContainer.windowBorderView.isHidden,
		             "exiting native fullscreen must restore rounded mask, tint clipping, and window border")
	}

	private static func testWindowResizeAndZoomSyncsAllVisibleViewsAndLayers() {
		let initialSize = NSSize(width: 1000, height: 700)
		let zoomedSize = NSSize(width: 1512, height: 940)

		func verifyResizeScenario(label: String, attachMockWebView: Bool, pinnedSidebar: Bool) {
			let window = TrackingActionWindow(
				contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: initialSize),
				styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
				backing: .buffered,
				defer: false
			)
			let container = ArcLayoutContainerView(frame: NSRect(origin: .zero, size: initialSize))
			window.contentView = container

			// Activate a solid dark theme with noise so themeGradientLayer and themeNoiseLayer are visible.
			let darkTheme = SpaceTheme(
				style: .solid,
				colors: [ThemeColorRGBA(red: 0.10, green: 0.10, blue: 0.11, alpha: 1.0)],
				intensityFactor: 1.0,
				noiseFactor: 0.05,
				isVibrant: true,
				appearance: "dark"
			)
			var presentation = container.presentation
			presentation.pinned = pinnedSidebar
			presentation.hovered = !pinnedSidebar
			container.apply(presentation, animated: false)
			container.applyTheme(darkTheme, animated: false)

			var mockWebView: NSView?
			if attachMockWebView {
				let pageView = NSView(frame: container.stage.webHostView.pageHostView.bounds)
				pageView.wantsLayer = true
				pageView.autoresizingMask = [.width, .height]
				container.stage.webHostView.pageHostView.addSubview(pageView)
				container.stage.setHasAttachedWebView(true)
				mockWebView = pageView
			}

			container.layoutSubtreeIfNeeded()
			CATransaction.flush()

			// Sanity check initial geometry.
			precondition(container.bounds.size == initialSize, "\(label): initial bounds mismatch")
			precondition(container.tint.frame.size == initialSize, "\(label): initial tint frame mismatch")
			precondition(container.themeGradientLayer.frame.size == initialSize, "\(label): initial gradient frame mismatch")
			precondition(container.themeNoiseLayer.frame.size == initialSize, "\(label): initial noise frame mismatch")

			// Resize/zoom to larger frame and force display + layout pass.
			window.setContentSize(zoomedSize)
			window.displayIfNeeded()
			container.layoutSubtreeIfNeeded()

			let expectedBounds = NSRect(origin: .zero, size: zoomedSize)
			precondition(container.bounds == expectedBounds, "\(label): zoomed container bounds mismatch")
			precondition(container.background.frame == expectedBounds, "\(label): background stuck at \(container.background.frame)")
			precondition(container.tint.frame == expectedBounds, "\(label): tint stuck at \(container.tint.frame)")
			precondition(container.windowBorderView.frame == expectedBounds, "\(label): windowBorderView stuck at \(container.windowBorderView.frame)")
			precondition(container.themeGradientLayer.frame == expectedBounds,
			             "\(label): themeGradientLayer stuck at \(container.themeGradientLayer.frame)")
			precondition(container.themeNoiseLayer.frame == expectedBounds,
			             "\(label): themeNoiseLayer stuck at \(container.themeNoiseLayer.frame)")

			for (name, layer) in [
				("themeGradientLayer", container.themeGradientLayer),
				("themeNoiseLayer", container.themeNoiseLayer),
				("sidebar.themeLayer", container.sidebar.themeLayer),
				("sidebar.noiseLayer", container.sidebar.noiseLayer),
				("stage.emptyBackdropGradient", container.stage.emptyBackdropGradient)
			] {
				let keys = Set(layer.animationKeys() ?? [])
				let geometryKeys = keys.intersection(["bounds", "position", "frame"])
				precondition(geometryKeys.isEmpty,
				             "\(label): \(name) must not carry implicit geometry animation keys after resize (got \(geometryKeys))")
			}

			// Verify stage and stage chrome views fill the zoomed stage rect.
			let expectedStageWidth = zoomedSize.width - container.stage.frame.minX - ArcLayoutContainerView.stageInset
			let expectedStageHeight = zoomedSize.height - ArcLayoutContainerView.stageInset - ArcLayoutContainerView.topStageInset
			precondition(abs(container.stage.frame.width - expectedStageWidth) < 0.5 &&
			             abs(container.stage.frame.height - expectedStageHeight) < 0.5,
			             "\(label): stage frame \(container.stage.frame) did not expand to zoomed size")
			precondition(container.stageShadowView.frame == container.stage.frame, "\(label): stageShadowView mismatch")
			precondition(container.stageBorderView.frame == container.stage.frame, "\(label): stageBorderView mismatch")

			if attachMockWebView, let mockWebView {
				precondition(container.stage.webHostView.frame == container.stage.bounds,
				             "\(label): webHostView must fill zoomed stage bounds")
				precondition(mockWebView.frame == container.stage.webHostView.pageHostView.bounds,
				             "\(label): active webview must fill zoomed pageHostView bounds")
			} else {
				precondition(container.stage.emptyBackdropGradient.frame == container.stage.bounds,
				             "\(label): emptyBackdropGradient must fill zoomed stage bounds")
			}

			// Verify floating sidebar backdrop layers match shade bounds without animation.
			if !pinnedSidebar {
				precondition(container.sidebar.themeLayer.frame == container.sidebar.shade.bounds,
				             "\(label): floating sidebar themeLayer must match shade bounds")
				precondition(container.sidebar.noiseLayer.frame == container.sidebar.shade.bounds,
				             "\(label): floating sidebar noiseLayer must match shade bounds")
			} else {
				precondition(container.sidebar.frame.height == zoomedSize.height,
				             "\(label): docked sidebar must span full zoomed window height")
			}

			// Assert no full-bleed subview or backdrop sublayer retains the stale pre-zoom size.
			let fullBleedViews: [(String, NSView)] = [
				("background", container.background),
				("tint", container.tint),
				("windowBorderView", container.windowBorderView),
				("folderPreviewOverlay", container.folderPreviewOverlay),
				("inlineURLBar", container.inlineURLBar),
				("commandBar", container.commandBar),
				("tabSwitcherHUD", container.tabSwitcherHUD)
			]
			for (name, view) in fullBleedViews {
				precondition(view.frame.size == zoomedSize,
				             "\(label): \(name) retained stale frame \(view.frame.size) instead of \(zoomedSize)")
				if let layer = view.layer {
					precondition(layer.frame.size == zoomedSize,
					             "\(label): \(name).layer retained stale frame \(layer.frame.size) instead of \(zoomedSize)")
				}
			}
		}

		verifyResizeScenario(label: "empty-stage-docked", attachMockWebView: false, pinnedSidebar: true)
		verifyResizeScenario(label: "active-tab-docked", attachMockWebView: true, pinnedSidebar: true)
		verifyResizeScenario(label: "empty-stage-floating", attachMockWebView: false, pinnedSidebar: false)
		verifyResizeScenario(label: "active-tab-floating", attachMockWebView: true, pinnedSidebar: false)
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
