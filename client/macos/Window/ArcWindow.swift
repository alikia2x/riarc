import AppKit
import SwiftUI

enum TitlebarDoubleClickAction: String, Equatable {
	case maximize = "Maximize"
	case fill = "Fill"
	case zoom = "Zoom"
	case minimize = "Minimize"
	case doNothing = "None"
}

enum WindowTitlebarDoubleClick {
	static let userDefaultsKey = "AppleActionOnDoubleClick"

	static var actionProvider: () -> TitlebarDoubleClickAction = {
		resolveAction(from: UserDefaults.standard.string(forKey: userDefaultsKey))
	}

	static func resolveAction(from rawValue: String?) -> TitlebarDoubleClickAction {
		guard let normalized = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !normalized.isEmpty else {
			return .maximize
		}
		switch normalized.lowercased() {
		case "maximize":
			return .maximize
		case "fill":
			return .fill
		case "zoom":
			return .zoom
		case "minimize":
			return .minimize
		case "none":
			return .doNothing
		default:
			return .maximize
		}
	}

	static func canPerformAction(on window: NSWindow) -> Bool {
		if window.styleMask.contains(.fullScreen) {
			return false
		}
		if let layout = window.contentView as? ArcLayoutContainerView, layout.isHTML5FullScreen {
			return false
		}
		if ArcModalPresenter.isPresented(in: window) {
			return false
		}
		return true
	}

	@discardableResult
	static func perform(on window: NSWindow, action: TitlebarDoubleClickAction? = nil) -> Bool {
		guard canPerformAction(on: window) else {
			return false
		}
		let resolvedAction = action ?? actionProvider()
		switch resolvedAction {
		case .maximize, .fill, .zoom:
			guard window.styleMask.contains(.resizable),
			      window.standardWindowButton(.zoomButton)?.isEnabled != false else {
				return false
			}
			window.performZoom(nil)
			return true
		case .minimize:
			guard window.styleMask.contains(.miniaturizable),
			      window.standardWindowButton(.miniaturizeButton)?.isEnabled != false else {
				return false
			}
			window.performMiniaturize(nil)
			return true
		case .doNothing:
			return false
		}
	}
}

struct WindowTitlebarDragHandler {
	static let doubleClickMoveTolerance: CGFloat = 4.0

	private var doubleClickMouseDownLocation: NSPoint?

	mutating func mouseDown(
		with event: NSEvent,
		in window: NSWindow,
		onSingleClick: (() -> Void)? = nil
	) {
		doubleClickMouseDownLocation = nil
		guard event.type == .leftMouseDown,
		      event.buttonNumber == 0,
		      !event.modifierFlags.contains(.control) else {
			return
		}
		onSingleClick?()
		guard WindowTitlebarDoubleClick.canPerformAction(on: window) else {
			return
		}
		if event.clickCount == 1 {
			if window.isMovable && window.isVisible && NSApp?.activationPolicy() != .prohibited {
				window.performDrag(with: event)
			}
		} else if event.clickCount == 2 {
			doubleClickMouseDownLocation = event.locationInWindow
		}
	}

	@discardableResult
	mutating func mouseUp(with event: NSEvent, in window: NSWindow) -> Bool {
		defer { doubleClickMouseDownLocation = nil }
		guard event.type == .leftMouseUp,
		      event.buttonNumber == 0,
		      event.clickCount == 2,
		      let downLocation = doubleClickMouseDownLocation else {
			return false
		}
		let dx = event.locationInWindow.x - downLocation.x
		let dy = event.locationInWindow.y - downLocation.y
		guard hypot(dx, dy) <= Self.doubleClickMoveTolerance else {
			return false
		}
		return WindowTitlebarDoubleClick.perform(on: window)
	}
}

final class WindowTitlebarDragView: NSView {
	var onMouseDown: (() -> Void)?
	private var dragHandler = WindowTitlebarDragHandler()

	override var mouseDownCanMoveWindow: Bool { true }

	override func mouseDown(with event: NSEvent) {
		guard let window else {
			super.mouseDown(with: event)
			return
		}
		dragHandler.mouseDown(with: event, in: window, onSingleClick: onMouseDown)
	}

	override func mouseUp(with event: NSEvent) {
		guard let window else {
			super.mouseUp(with: event)
			return
		}
		_ = dragHandler.mouseUp(with: event, in: window)
	}
}

struct WindowTitlebarDragArea: NSViewRepresentable {
	var onMouseDown: (() -> Void)? = nil

	func makeNSView(context: Context) -> WindowTitlebarDragView {
		let view = WindowTitlebarDragView(frame: .zero)
		view.onMouseDown = onMouseDown
		return view
	}

	func updateNSView(_ nsView: WindowTitlebarDragView, context: Context) {
		nsView.onMouseDown = onMouseDown
	}
}

enum WindowEditableTextFocusCoordinator {
	@discardableResult
	static func resignEditableTextFocusIfNeeded(for event: NSEvent, in window: NSWindow) -> Bool {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			break
		default:
			return false
		}
		guard let textView = window.firstResponder as? NSTextView, textView.isEditable else {
			return false
		}
		let owningControl: NSView = (textView.delegate as? NSView) ?? textView
		guard owningControl.window === window else {
			return false
		}
		let controlRectInWindow = owningControl.convert(owningControl.bounds, to: nil)
		if controlRectInWindow.contains(event.locationInWindow) {
			return false
		}

		if event.type == .leftMouseDown,
		   let spaceHeader = nearestAncestor(of: owningControl, as: SpaceHeaderView.self),
		   spaceHeader.isRenaming,
		   owningControl === spaceHeader.inlineRenameField,
		   !spaceHeader.leadingGlyphView.isHidden {
			let pointInPill = spaceHeader.pillView.convert(event.locationInWindow, from: nil)
			let iconHitRect = spaceHeader.leadingGlyphView.frame.insetBy(dx: -4, dy: -4)
			if iconHitRect.contains(pointInPill) {
				return false
			}
		}

		if let layout = window.contentView as? ArcLayoutContainerView,
		   layout.overlayController.shouldExemptEditableTextResign(
			owningControl: owningControl,
			windowPoint: event.locationInWindow,
			stage: layout.stage
		   ) {
			return false
		}

		if ArcModalPresenter.isPresented(in: window),
		   let hitView = window.contentView?.hitTest(event.locationInWindow),
		   hasAncestor(of: hitView, matching: { $0 === owningControl || $0 is NSButton }) {
			return false
		}

		return window.makeFirstResponder(nil)
	}

	private static func nearestAncestor<T: NSView>(of view: NSView, as type: T.Type) -> T? {
		var cursor: NSView? = view
		while let current = cursor {
			if let match = current as? T {
				return match
			}
			cursor = current.superview
		}
		return nil
	}

	private static func hasAncestor(of view: NSView, matching predicate: (NSView) -> Bool) -> Bool {
		var cursor: NSView? = view
		while let current = cursor {
			if predicate(current) {
				return true
			}
			cursor = current.superview
		}
		return false
	}
}

enum WindowFrameAutosave {
	static let mainWindowName = "RiArcBrowserWindow"
	static let devToolsWindowName = "RiArcDevToolsWindow"
	static let settingsWindowName = "RiArcSettingsWindow"

	static var autosaveEnabledProvider: () -> Bool = {
		NSApp?.activationPolicy() != .prohibited
	}

	static var isAutosaveEnabled: Bool {
		autosaveEnabledProvider()
	}

	@discardableResult
	static func apply(to window: NSWindow, name: String) -> Bool {
		guard isAutosaveEnabled else {
			return false
		}
		window.setFrameAutosaveName(name)
		return window.setFrameUsingName(name)
	}
}

enum WindowFramePersistence {
	private static let minimumVisibleOverlap: CGFloat = 64

	static func parseFrameRect(from descriptor: String) -> NSRect? {
		let tokens = descriptor
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.split(whereSeparator: \.isWhitespace)
		guard tokens.count >= 4,
		      let x = Double(tokens[0]),
		      let y = Double(tokens[1]),
		      let width = Double(tokens[2]),
		      let height = Double(tokens[3]),
		      x.isFinite, y.isFinite, width.isFinite, height.isFinite,
		      width > 0, height > 0 else {
			return nil
		}
		return NSRect(x: x, y: y, width: width, height: height)
	}

	static func resolvedFrame(
		from descriptor: String,
		minSize: NSSize,
		screens: [NSRect]
	) -> NSRect? {
		guard let parsed = parseFrameRect(from: descriptor) else {
			return nil
		}
		return resolvedFrame(from: parsed, minSize: minSize, screens: screens)
	}

	static func resolvedFrame(
		from rect: NSRect,
		minSize: NSSize,
		screens: [NSRect]
	) -> NSRect {
		var width = max(rect.width, minSize.width)
		var height = max(rect.height, minSize.height)
		guard !screens.isEmpty else {
			return NSRect(x: rect.origin.x, y: rect.origin.y, width: width, height: height)
		}

		let rawRect = NSRect(x: rect.origin.x, y: rect.origin.y, width: width, height: height)
		let matchingScreen = matchingScreenFrame(for: rawRect, in: screens)

		let targetScreen = matchingScreen ?? screens[0]
		width = min(width, targetScreen.width)
		height = min(height, targetScreen.height)
		width = max(width, min(minSize.width, targetScreen.width))
		height = max(height, min(minSize.height, targetScreen.height))

		if matchingScreen != nil {
			let clampedX = min(max(rawRect.origin.x, targetScreen.minX), targetScreen.maxX - width)
			let clampedY = min(max(rawRect.origin.y, targetScreen.minY), targetScreen.maxY - height)
			return NSRect(x: clampedX, y: clampedY, width: width, height: height)
		}

		let centeredX = targetScreen.midX - width * 0.5
		let centeredY = targetScreen.midY - height * 0.5
		return NSRect(x: centeredX, y: centeredY, width: width, height: height)
	}

	static func targetScreenFrame(
		for frame: NSRect?,
		screens: [NSRect]
	) -> NSRect? {
		guard !screens.isEmpty else { return nil }
		guard let frame else { return screens[0] }
		return matchingScreenFrame(for: frame, in: screens) ?? screens[0]
	}

	private static func matchingScreenFrame(for rect: NSRect, in screens: [NSRect]) -> NSRect? {
		screens.first { visible in
			let intersection = rect.intersection(visible)
			return !intersection.isNull
				&& intersection.width >= min(minimumVisibleOverlap, visible.width)
				&& intersection.height >= min(minimumVisibleOverlap, visible.height)
		}
	}
}

final class ArcWindow: NSWindow {
	weak var commandDelegate: WindowCommandDelegate?
	var preferences: BrowserPreferences = .shared
	var pendingUnzoomedRestoreFrame: NSRect?
	private(set) var frameAtPresentation: NSRect?
	private var ownedPanelKeyObserver: NSObjectProtocol?

	var hasKeyOwnedPanel: Bool {
		AnchoredPanelPresenter.hasKeyOwnedPanel(for: self)
	}

	init() {
		super.init(
			contentRect: NSRect(origin: .zero, size: DesignTokens.Window.defaultSize),
			styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		title = "RiArc"
		titlebarAppearsTransparent = true
		titleVisibility = .hidden
		isOpaque = false
		backgroundColor = .clear
		hasShadow = true
		isReleasedWhenClosed = false
		minSize = DesignTokens.Window.minSize
		collectionBehavior = [.fullScreenPrimary]
		ownedPanelKeyObserver = NotificationCenter.default.addObserver(
			forName: AnchoredPanelPresenter.ownedPanelKeyStateDidChangeNotification,
			object: self,
			queue: .main
		) { [weak self] _ in
			self?.syncActiveChromeVibrancyState()
		}
		center()
	}

	deinit {
		if let ownedPanelKeyObserver {
			NotificationCenter.default.removeObserver(ownedPanelKeyObserver)
		}
	}

	func syncActiveChromeVibrancyState() {
		guard let layout = contentView as? ArcLayoutContainerView else { return }
		let targetState: NSVisualEffectView.State = hasKeyOwnedPanel ? .active : .followsWindowActiveState
		if layout.background.state != targetState {
			layout.background.state = targetState
		}
	}

	override func becomeKey() {
		super.becomeKey()
		syncActiveChromeVibrancyState()
	}

	override func resignKey() {
		super.resignKey()
		syncActiveChromeVibrancyState()
	}

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}

	override func orderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFront(sender)
	}

	override func orderBack(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderBack(sender)
	}

	override func orderFrontRegardless() {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFrontRegardless()
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		if frameAtPresentation == nil {
			frameAtPresentation = frame
		}
		if NSApp.activationPolicy() == .prohibited { return }
		super.makeKeyAndOrderFront(sender)
	}

	override func zoom(_ sender: Any?) {
		if isZoomed, let restoreFrame = pendingUnzoomedRestoreFrame {
			let resolvedTarget = WindowFramePersistence.resolvedFrame(
				from: restoreFrame,
				minSize: minSize,
				screens: NSScreen.screens.map(\.visibleFrame)
			)
			if delegate?.windowShouldZoom?(self, toFrame: resolvedTarget) == false {
				return
			}
			pendingUnzoomedRestoreFrame = nil
			let shouldAnimate = isVisible && NSApp?.activationPolicy() != .prohibited
			setFrame(resolvedTarget, display: true, animate: shouldAnimate)
			return
		}
		if !isZoomed {
			pendingUnzoomedRestoreFrame = nil
		}
		super.zoom(sender)
	}

	override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.addChildWindow(childWin, ordered: place)
	}

	func placeTrafficLights(in sidebar: SidebarContainerView) {
		sidebar.trafficLightHost.install(in: self)
	}

	override func sendEvent(_ event: NSEvent) {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(for: event, in: self)
		case .flagsChanged:
			if !hasActiveMarkedText(in: event.window ?? self),
			   commandDelegate?.handleTabSwitcherEvent(event) == true {
				return
			}
		case .keyDown:
			// Never swallow Esc, Enter, Delete, or browser shortcuts during active CJK IME composition.
			let hasMarkedText = hasActiveMarkedText(in: event.window ?? self)
			if !hasMarkedText {
				if commandDelegate?.handleTabSwitcherEvent(event) == true {
					return
				}
				if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
					if event.keyCode == 53, commandDelegate?.handleEscapeKey() == true {
						return
					}
					if (event.keyCode == 36 || event.keyCode == 76),
					   ArcModalPresenter.isPresented(in: self),
					   (firstResponder as? NSText)?.isEditable != true,
					   ArcModalPresenter.confirmActiveModal(in: self) {
						return
					}
				}
			}
		default:
			break
		}
		super.sendEvent(event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if hasActiveMarkedText(in: event.window ?? self) {
			return super.performKeyEquivalent(with: event)
		}
		if event.type == .keyDown, commandDelegate?.handleTabSwitcherEvent(event) == true {
			return true
		}
		if event.type == .keyDown,
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
		   commandDelegate?.handleEscapeKey() == true {
			return true
		}
		if ArcModalPresenter.isPresented(in: self) {
			if event.type == .keyDown,
			   (event.keyCode == 36 || event.keyCode == 76),
			   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
			   (firstResponder as? NSText)?.isEditable != true,
			   ArcModalPresenter.confirmActiveModal(in: self) {
				return true
			}
			if let command = preferences.resolvedCommand(for: event) ?? BrowserCommand(event: event) {
				if (command == .undoWorkspace || command == .redoWorkspace),
				   let text = firstResponder as? NSText, text.isEditable {
					return super.performKeyEquivalent(with: event)
				}
				if command == .quit,
				   ArcModalPresenter.activeModalID(in: self) != .quitConfirmation,
				   commandDelegate?.canPerform(.quit) == true {
					commandDelegate?.perform(.quit)
					return true
				}
				return true
			}
			return super.performKeyEquivalent(with: event)
		}
		if let command = preferences.resolvedCommand(for: event) {
			if (command == .undoWorkspace || command == .redoWorkspace || command == .toggleDeveloperMode),
			   let text = firstResponder as? NSText, text.isEditable {
				return super.performKeyEquivalent(with: event)
			}
			if commandDelegate?.shouldRouteKeyEquivalentToWebView(command) == true {
				return super.performKeyEquivalent(with: event)
			}
			guard commandDelegate?.canPerform(command) == true else {
				return super.performKeyEquivalent(with: event)
			}
			commandDelegate?.perform(command)
			return true
		}
		if event.type == .keyDown, commandDelegate?.handleExtensionShortcutEvent(event) == true {
			return true
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		if hasActiveMarkedText(in: self) {
			super.cancelOperation(sender)
			return
		}
		if commandDelegate?.handleEscapeKey() == true {
			return
		}
		super.cancelOperation(sender)
	}
}
