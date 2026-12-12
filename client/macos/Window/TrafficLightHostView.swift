import AppKit

final class TrafficLightHostView: NSView {
	private var buttons: [NSButton] = []
	private weak var browserWindow: NSWindow?
	private var groupTrackingArea: NSTrackingArea?
	private var windowObservers: [NSObjectProtocol] = []
	private var flagsMonitor: Any?
	private(set) var isGroupHovered = false

	func install(in window: NSWindow) {
		guard browserWindow !== window || buttons.isEmpty else { return }
		removeWindowObservers()
		buttons.forEach { $0.removeFromSuperview() }
		buttons.removeAll()
		browserWindow = window
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		for kind in kinds {
			// The titlebar retains layout ownership of its buttons even after reparenting.
			// Use independently created native controls so it cannot reposition this group.
			window.standardWindowButton(kind)?.isHidden = true
			guard let button = NSWindow.standardWindowButton(kind, for: window.styleMask) else { continue }
			button.refusesFirstResponder = true
			button.focusRingType = .none
			button.target = window
			switch kind {
			case .closeButton: button.action = #selector(NSWindow.performClose(_:))
			case .miniaturizeButton: button.action = #selector(NSWindow.performMiniaturize(_:))
			default:
				button.target = self
				button.action = #selector(zoom(_:))
			}
			addSubview(button)
			button.autoresizingMask = []
			buttons.append(button)
		}
		installWindowObservers(for: window)
		positionButtons()
		updateTrackingAreas()
	}

	// AppKit's native window button cells query their superview via `_mouseInGroup:`
	// to synchronize close/minimize/zoom glyph hover across all three buttons.
	@objc func _mouseInGroup(_ button: NSButton) -> Bool {
		isGroupHovered
	}

	func setGroupHovered(_ hovered: Bool) {
		guard isGroupHovered != hovered else { return }
		isGroupHovered = hovered
		refreshButtons()
		if hovered {
			installFlagsMonitorIfNeeded()
		} else {
			removeFlagsMonitor()
		}
	}

	@objc private func zoom(_ sender: NSButton) {
		if NSEvent.modifierFlags.contains(.option) {
			browserWindow?.performZoom(sender)
		} else {
			browserWindow?.toggleFullScreen(sender)
		}
	}

	override func layout() {
		super.layout()
		positionButtons()
		updateTrackingAreas()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let groupTrackingArea {
			removeTrackingArea(groupTrackingArea)
		}
		let rect = clusterBounds
		var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
		if let window {
			let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
			if rect.contains(localPoint) {
				options.insert(.assumeInside)
			}
		}
		let area = NSTrackingArea(rect: rect, options: options, owner: self, userInfo: nil)
		addTrackingArea(area)
		groupTrackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		setGroupHovered(true)
	}

	override func mouseExited(with event: NSEvent) {
		setGroupHovered(false)
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			setGroupHovered(false)
			removeFlagsMonitor()
		}
	}

	private var clusterBounds: NSRect {
		let union = buttons.reduce(NSRect.null) { $0.union($1.frame) }
		return union.isNull ? bounds : union
	}

	private func positionButtons() {
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(NSPoint(x: CGFloat(index) * 20, y: ((bounds.height - button.frame.height) / 2).rounded()))
		}
	}

	private static let mouseEnteredOrExitedSelector = NSSelectorFromString("mouseEnteredOrExited")
	private static let flagsChangedSelector = NSSelectorFromString("flagsChanged")

	private func refreshButtons(flagsChanged: Bool = false) {
		for button in buttons {
			if flagsChanged && button.responds(to: Self.flagsChangedSelector) {
				button.perform(Self.flagsChangedSelector)
			}
			if button.responds(to: Self.mouseEnteredOrExitedSelector) {
				button.perform(Self.mouseEnteredOrExitedSelector)
			}
			button.needsDisplay = true
			button.setNeedsDisplay(button.bounds)
		}
	}

	private func installWindowObservers(for window: NSWindow) {
		let center = NotificationCenter.default
		let names: [Notification.Name] = [
			NSWindow.didBecomeKeyNotification,
			NSWindow.didResignKeyNotification,
			NSWindow.didBecomeMainNotification,
			NSWindow.didResignMainNotification
		]
		windowObservers = names.map { name in
			center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
				guard let self else { return }
				if let currentWindow = self.window {
					let localPoint = self.convert(currentWindow.mouseLocationOutsideOfEventStream, from: nil)
					if !self.clusterBounds.contains(localPoint) {
						self.setGroupHovered(false)
					}
				}
				self.refreshButtons()
			}
		}
	}

	private func removeWindowObservers() {
		windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
		windowObservers.removeAll()
	}

	private func installFlagsMonitorIfNeeded() {
		guard flagsMonitor == nil else { return }
		flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
			guard let self, self.isGroupHovered else { return event }
			self.refreshButtons(flagsChanged: true)
			return event
		}
	}

	private func removeFlagsMonitor() {
		if let flagsMonitor {
			NSEvent.removeMonitor(flagsMonitor)
			self.flagsMonitor = nil
		}
	}

	deinit {
		removeWindowObservers()
		removeFlagsMonitor()
		if let groupTrackingArea {
			removeTrackingArea(groupTrackingArea)
		}
	}
}
