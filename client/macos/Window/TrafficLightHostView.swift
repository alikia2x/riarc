import AppKit

private final class TrafficLightRestingVeilView: NSView {
	private var dotLayers: [CALayer] = []

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not supported")
	}

	// Never intercept pointer events so native window controls own 100% of hit-testing.
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	func sync(
		with buttons: [NSButton],
		style: BrowserAppearance.TrafficLightRestingStyle,
		backingScale: CGFloat
	) {
		guard let hostLayer = layer else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)

		while dotLayers.count < buttons.count {
			let dot = CALayer()
			dot.masksToBounds = true
			hostLayer.addSublayer(dot)
			dotLayers.append(dot)
		}
		while dotLayers.count > buttons.count {
			dotLayers.removeLast().removeFromSuperlayer()
		}

		let resolvedScale = max(1.0, backingScale)
		let fillColor = style.coreFillColor.cgColor
		let strokeColor = style.coreStrokeColor.cgColor

		for (index, button) in buttons.enumerated() {
			let dot = dotLayers[index]
			let nativeCircleDiameter = min(14.0, max(12.0, min(button.frame.width, button.frame.height)))
			dot.frame = NSRect(
				x: button.frame.midX - nativeCircleDiameter / 2.0,
				y: button.frame.midY - nativeCircleDiameter / 2.0,
				width: nativeCircleDiameter,
				height: nativeCircleDiameter
			)
			dot.cornerRadius = nativeCircleDiameter / 2.0
			dot.contentsScale = resolvedScale
			dot.backgroundColor = fillColor
			dot.borderColor = strokeColor
			dot.borderWidth = 0.5
		}

		CATransaction.commit()
	}
}

final class TrafficLightHostView: NSView {
	static var buttonSpacing: CGFloat {
		if #available(macOS 26.0, *) {
			return 23
		}
		return 20
	}
	static let revealTransitionDuration: TimeInterval = 0.14

	private static let buttonTypes: [NSWindow.ButtonType] = [
		.closeButton,
		.miniaturizeButton,
		.zoomButton
	]
	private static let mouseEnteredOrExitedSelector = NSSelectorFromString("mouseEnteredOrExited")
	private static let flagsChangedSelector = NSSelectorFromString("flagsChanged")

	private var buttons: [NSButton] = []
	private let restingVeilView = TrafficLightRestingVeilView()
	private var titlebarDragHandler = WindowTitlebarDragHandler()
	private weak var browserWindow: NSWindow?
	private var groupTrackingArea: NSTrackingArea?
	private var windowObservers: [NSObjectProtocol] = []
	private var flagsMonitor: Any?
	private var interactionEventMonitor: Any?
	private var isTransitioningFullScreen = false
	private var activeTheme: SpaceTheme = .default
	private(set) var restingStyle: BrowserAppearance.TrafficLightRestingStyle = BrowserAppearance.trafficLightRestingStyle(
		for: .default,
		effectiveAppearance: nil
	)
	private(set) var isSidebarPresented = true
	private(set) var isGroupHovered = false
	private(set) var isTrackingButton = false
	private(set) var isSystemInteractionActive = false

	var managedButtons: [NSButton] {
		buttons
	}

	var isWindowInactive: Bool {
		guard let window = browserWindow, window.isVisible else { return false }
		return !window.isKeyWindow && !window.isMainWindow
	}

	var shouldRevealNativeTrafficLights: Bool {
		isGroupHovered || isTrackingButton || isSystemInteractionActive
	}

	var isMutedAtRest: Bool {
		isSidebarPresented && !isHidden && !shouldRevealNativeTrafficLights && !isWindowInactive
	}

	var restingVeilAlpha: CGFloat {
		restingVeilView.alphaValue
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		addSubview(restingVeilView)
		restingStyle = BrowserAppearance.trafficLightRestingStyle(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not supported")
	}

	func install(in window: NSWindow) {
		if browserWindow === window && !buttons.isEmpty {
			syncVisibility()
			positionButtons()
			syncRestingVeilGeometry()
			applyVisualState(animated: false)
			updateTrackingAreas()
			return
		}
		removeWindowObservers()
		buttons.forEach { $0.removeFromSuperview() }
		buttons.removeAll()
		browserWindow = window
		for kind in Self.buttonTypes {
			// The titlebar retains layout ownership of its buttons even after reparenting.
			// Use independently created native controls so it cannot reposition this group.
			window.standardWindowButton(kind)?.isHidden = true
			guard let button = NSWindow.standardWindowButton(kind, for: window.styleMask) else { continue }
			button.refusesFirstResponder = true
			button.focusRingType = .none
			button.target = window
			switch kind {
			case .closeButton:
				button.action = #selector(NSWindow.performClose(_:))
			case .miniaturizeButton:
				button.action = #selector(NSWindow.performMiniaturize(_:))
			default:
				button.target = self
				button.action = #selector(zoom(_:))
			}
			addSubview(button, positioned: .below, relativeTo: restingVeilView)
			button.autoresizingMask = []
			buttons.append(button)
		}
		installWindowObservers(for: window)
		syncVisibility()
		positionButtons()
		syncRestingVeilGeometry()
		applyVisualState(animated: false)
		updateTrackingAreas()
	}

	func updateTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) {
		activeTheme = theme
		let resolvedAppearance = effectiveAppearance ?? self.effectiveAppearance
		let nextStyle = BrowserAppearance.trafficLightRestingStyle(
			for: theme,
			effectiveAppearance: resolvedAppearance
		)
		let styleChanged = nextStyle != restingStyle
		restingStyle = nextStyle
		syncRestingVeilGeometry()
		if styleChanged {
			applyVisualState(animated: false)
		}
	}

	func setSidebarPresented(_ presented: Bool) {
		isSidebarPresented = presented
		if !presented {
			resetTransientInteractionState(animated: false)
		}
		syncVisibility()
		applyVisualState(animated: false)
		if presented {
			updateTrackingAreas()
			refreshButtons()
		}
	}

	func endFullScreenTransition() {
		isTransitioningFullScreen = false
		syncVisibility()
		applyVisualState(animated: false)
	}

	// AppKit's native window button cells query their superview via `_mouseInGroup:`
	// to synchronize close/minimize/zoom glyph hover across all three buttons.
	@objc func _mouseInGroup(_ button: NSButton) -> Bool {
		shouldRevealNativeTrafficLights
	}

	func setGroupHovered(_ hovered: Bool) {
		guard isGroupHovered != hovered else { return }
		isGroupHovered = hovered
		updateInteractionMonitors()
		refreshButtons()
		applyVisualState(animated: true)
	}

	func setButtonTracking(_ tracking: Bool) {
		guard isTrackingButton != tracking else { return }
		isTrackingButton = tracking
		updateInteractionMonitors()
		refreshButtons()
		applyVisualState(animated: true)
	}

	func setSystemInteractionActive(_ active: Bool) {
		guard isSystemInteractionActive != active else { return }
		isSystemInteractionActive = active
		updateInteractionMonitors()
		refreshButtons()
		applyVisualState(animated: true)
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
		restingVeilView.frame = bounds
		syncVisibility()
		positionButtons()
		syncRestingVeilGeometry()
		applyVisualState(animated: false)
		updateTrackingAreas()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateTheme(activeTheme, effectiveAppearance: effectiveAppearance)
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		syncRestingVeilGeometry()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let groupTrackingArea {
			removeTrackingArea(groupTrackingArea)
		}
		let rect = clusterBounds
		var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
		if let window, isSidebarPresented, !isHidden {
			let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
			if rect.contains(localPoint) {
				options.insert(.assumeInside)
			}
		}
		let area = NSTrackingArea(rect: rect, options: options, owner: self, userInfo: nil)
		addTrackingArea(area)
		groupTrackingArea = area
	}

	override var mouseDownCanMoveWindow: Bool { true }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden, isSidebarPresented else { return nil }
		let localPoint = convert(point, from: superview)
		guard bounds.contains(localPoint) else { return nil }
		for button in buttons where !button.isHidden && button.frame.contains(localPoint) {
			return button
		}
		return self
	}

	override func mouseDown(with event: NSEvent) {
		guard let window else {
			super.mouseDown(with: event)
			return
		}
		titlebarDragHandler.mouseDown(with: event, in: window)
	}

	override func mouseUp(with event: NSEvent) {
		guard let window else {
			super.mouseUp(with: event)
			return
		}
		_ = titlebarDragHandler.mouseUp(with: event, in: window)
	}

	override func mouseEntered(with event: NSEvent) {
		guard isSidebarPresented, !isHidden else { return }
		setGroupHovered(true)
	}

	override func mouseExited(with event: NSEvent) {
		setGroupHovered(false)
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			resetTransientInteractionState(animated: false)
		}
	}

	private var clusterBounds: NSRect {
		let union = buttons.reduce(NSRect.null) { $0.union($1.frame) }
		return union.isNull ? bounds : union
	}

	private func positionButtons() {
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(
				NSPoint(
					x: CGFloat(index) * Self.buttonSpacing,
					y: ((bounds.height - button.frame.height) / 2).rounded()
				)
			)
		}
	}

	private func syncRestingVeilGeometry() {
		restingVeilView.frame = bounds
		let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
		restingVeilView.sync(with: buttons, style: restingStyle, backingScale: scale)
	}

	private func applyVisualState(animated: Bool) {
		let muted = isMutedAtRest
		let targetButtonAlpha: CGFloat = muted ? restingStyle.nativeButtonAlpha : 1.0
		let targetVeilAlpha: CGFloat = muted ? 1.0 : 0.0
		let shouldAnimate = animated
			&& window?.isVisible == true
			&& !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

		if shouldAnimate {
			NSAnimationContext.runAnimationGroup { context in
				context.duration = Self.revealTransitionDuration
				context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
				restingVeilView.animator().alphaValue = targetVeilAlpha
				for button in buttons {
					button.animator().alphaValue = targetButtonAlpha
				}
			}
		} else {
			restingVeilView.alphaValue = targetVeilAlpha
			for button in buttons {
				button.alphaValue = targetButtonAlpha
			}
		}
	}

	private func resetTransientInteractionState(animated: Bool) {
		let changed = isGroupHovered || isTrackingButton || isSystemInteractionActive
		isGroupHovered = false
		isTrackingButton = false
		isSystemInteractionActive = false
		updateInteractionMonitors()
		if changed {
			refreshButtons()
			applyVisualState(animated: animated)
		}
	}

	private func syncHoverFromCurrentPointerLocation() {
		guard let currentWindow = window, isSidebarPresented, !isHidden else {
			setGroupHovered(false)
			return
		}
		let localPoint = convert(currentWindow.mouseLocationOutsideOfEventStream, from: nil)
		setGroupHovered(clusterBounds.contains(localPoint))
	}

	private func syncVisibility() {
		guard let window = browserWindow else { return }
		let inFullScreen = window.styleMask.contains(.fullScreen) || isTransitioningFullScreen
		for kind in Self.buttonTypes {
			if let titlebarButton = window.standardWindowButton(kind), titlebarButton.isHidden != !inFullScreen {
				titlebarButton.isHidden = !inFullScreen
			}
		}
		if isHidden != inFullScreen {
			isHidden = inFullScreen
		}
		if inFullScreen {
			resetTransientInteractionState(animated: false)
		}
	}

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
		var created: [NSObjectProtocol] = []

		let focusNames: [Notification.Name] = [
			NSWindow.didBecomeKeyNotification,
			NSWindow.didResignKeyNotification,
			NSWindow.didBecomeMainNotification,
			NSWindow.didResignMainNotification
		]
		for name in focusNames {
			created.append(
				center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
					guard let self else { return }
					self.syncVisibility()
					if let currentWindow = self.window {
						let localPoint = self.convert(currentWindow.mouseLocationOutsideOfEventStream, from: nil)
						if !self.clusterBounds.contains(localPoint) {
							self.setGroupHovered(false)
						}
					}
					self.refreshButtons()
					self.applyVisualState(animated: false)
				}
			)
		}

		let layoutNames: [Notification.Name] = [
			NSWindow.didResizeNotification,
			NSWindow.didEndLiveResizeNotification
		]
		for name in layoutNames {
			created.append(
				center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
					self?.syncVisibility()
				}
			)
		}

		created.append(
			center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				guard let self else { return }
				self.isTransitioningFullScreen = true
				self.syncVisibility()
				self.applyVisualState(animated: false)
			}
		)

		created.append(
			center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				self?.endFullScreenTransition()
			}
		)

		created.append(
			center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				guard let self else { return }
				self.isTransitioningFullScreen = true
				self.syncVisibility()
				self.applyVisualState(animated: false)
			}
		)

		created.append(
			center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				guard let self else { return }
				self.endFullScreenTransition()
				DispatchQueue.main.async { [weak self] in
					self?.syncVisibility()
					self?.applyVisualState(animated: false)
				}
			}
		)

		created.append(
			center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
				guard let self, self.isGroupHovered || self.isTrackingButton else { return }
				self.setSystemInteractionActive(true)
			}
		)

		created.append(
			center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
				guard let self, self.isSystemInteractionActive else { return }
				self.setSystemInteractionActive(false)
				self.syncHoverFromCurrentPointerLocation()
			}
		)

		created.append(
			center.addObserver(forName: NSPopover.willShowNotification, object: nil, queue: .main) { [weak self] _ in
				guard let self, self.isGroupHovered || self.isTrackingButton else { return }
				self.setSystemInteractionActive(true)
			}
		)

		created.append(
			center.addObserver(forName: NSPopover.didCloseNotification, object: nil, queue: .main) { [weak self] _ in
				guard let self, self.isSystemInteractionActive else { return }
				self.setSystemInteractionActive(false)
				self.syncHoverFromCurrentPointerLocation()
			}
		)

		windowObservers = created
	}

	private func removeWindowObservers() {
		windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
		windowObservers.removeAll()
	}

	private func updateInteractionMonitors() {
		if shouldRevealNativeTrafficLights {
			installFlagsMonitorIfNeeded()
			installInteractionEventMonitorIfNeeded()
		} else {
			removeFlagsMonitor()
			removeInteractionEventMonitor()
		}
	}

	private func installFlagsMonitorIfNeeded() {
		guard flagsMonitor == nil else { return }
		flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
			guard let self, self.shouldRevealNativeTrafficLights else { return event }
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

	private func installInteractionEventMonitorIfNeeded() {
		guard interactionEventMonitor == nil else { return }
		interactionEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
			guard let self else { return event }
			switch event.type {
			case .leftMouseDown:
				if event.window === self.browserWindow, self.isSidebarPresented, !self.isHidden {
					let localPoint = self.convert(event.locationInWindow, from: nil)
					if self.clusterBounds.contains(localPoint) {
						self.setButtonTracking(true)
					}
				}
			case .leftMouseUp:
				if self.isTrackingButton {
					self.setButtonTracking(false)
					self.syncHoverFromCurrentPointerLocation()
				}
			default:
				break
			}
			return event
		}
	}

	private func removeInteractionEventMonitor() {
		if let interactionEventMonitor {
			NSEvent.removeMonitor(interactionEventMonitor)
			self.interactionEventMonitor = nil
		}
	}

	deinit {
		removeWindowObservers()
		removeFlagsMonitor()
		removeInteractionEventMonitor()
		if let groupTrackingArea {
			removeTrackingArea(groupTrackingArea)
		}
	}
}
