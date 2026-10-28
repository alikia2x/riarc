import AppKit

protocol SidebarLayoutDelegate: AnyObject {
	func sidebarResize(to width: CGFloat)
	func sidebarHoverChanged(_ visible: Bool)
	func sidebarResizeInteractionChanged(_ resizing: Bool)
}

final class SidebarContainerView: NSView {
	weak var layoutDelegate: SidebarLayoutDelegate?
	let header = SidebarHeaderView()
	let tabs = SidebarTabListView()

	private let surface = NSVisualEffectView()
	private let shade = NSView()
	private let resizeHandle = SidebarResizeHandle()
	private weak var trackingHost: NSView?
	private var tracking: NSTrackingArea?
	private var pointer = SidebarPointerTracker()
	private var presentation = SidebarPresentation()
	private var hideTimer: Timer?
	private var presented = true

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = false

		surface.material = .hudWindow
		surface.blendingMode = .withinWindow
		surface.state = .active
		surface.wantsLayer = true
		surface.layer?.cornerRadius = 12
		surface.layer?.masksToBounds = true
		addSubview(surface)

		shade.wantsLayer = true
		shade.layer?.backgroundColor = NSColor(white: 0.14, alpha: 0.75).cgColor
		shade.layer?.cornerRadius = 12
		addSubview(shade)

		addSubview(header)
		addSubview(tabs)
		addSubview(resizeHandle)

		resizeHandle.onBegin = { [weak self] in
			self?.layoutDelegate?.sidebarResizeInteractionChanged(true)
		}
		resizeHandle.onResize = { [weak self] width in
			self?.layoutDelegate?.sidebarResize(to: width + 6)
		}
		resizeHandle.onEnd = { [weak self] in
			self?.layoutDelegate?.sidebarResizeInteractionChanged(false)
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func installEdgeTracking(in host: NSView) {
		if let tracking { trackingHost?.removeTrackingArea(tracking) }
		trackingHost = host
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self
		)
		host.addTrackingArea(area)
		tracking = area
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		window?.acceptsMouseMovedEvents = true
	}

	override func layout() {
		super.layout()
		surface.frame = bounds
		shade.frame = bounds
		header.frame = NSRect(x: 0, y: bounds.height - 84, width: bounds.width, height: 84)
		tabs.frame = NSRect(x: 0, y: 8, width: bounds.width, height: max(0, bounds.height - 100))
		resizeHandle.frame = NSRect(x: bounds.width - 4, y: 0, width: 8, height: bounds.height)
	}

	func apply(_ state: SidebarPresentation, animated: Bool) {
		presentation = state
		if state.pinned {
			layer?.cornerRadius = 10
			layer?.borderWidth = 0
			layer?.shadowOpacity = 0
			shade.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.40).cgColor
			surface.material = .underWindowBackground
		} else {
			layer?.cornerRadius = 12
			layer?.borderWidth = 0.5
			layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
			layer?.shadowColor = NSColor.black.cgColor
			layer?.shadowOpacity = 0.42
			layer?.shadowRadius = 18
			layer?.shadowOffset = CGSize(width: 4, height: -2)
			shade.layer?.backgroundColor = NSColor(white: 0.14, alpha: 0.88).cgColor
			surface.material = .hudWindow
		}

		if presented != state.visible {
			presented = state.visible
			slide(animated: animated)
		}
		if state.pinned || state.interacting || !state.hasActiveTab {
			hideTimer?.invalidate()
			hideTimer = nil
		}
	}

	func updatePresentationGeometry() {
		if !presented {
			layer?.setValue(-bounds.width - 16, forKeyPath: "transform.translation.x")
		}
	}

	private func slide(animated: Bool) {
		guard let layer else { return }
		let target: CGFloat = presented ? 0 : -bounds.width - 16
		let from = (layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat)
			?? (layer.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0

		layer.removeAnimation(forKey: "sidebarSlide")
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.setValue(target, forKeyPath: "transform.translation.x")
		CATransaction.commit()

		if animated {
			let spring = CASpringAnimation(keyPath: "transform.translation.x")
			spring.fromValue = from
			spring.toValue = target
			spring.mass = 1.0
			spring.stiffness = 450
			spring.damping = 38
			spring.duration = spring.settlingDuration
			layer.add(spring, forKey: "sidebarSlide")
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard presented else { return nil }
		return super.hitTest(point)
	}

	override func mouseEntered(with event: NSEvent) { updatePointer(event) }
	override func mouseMoved(with event: NSEvent) { updatePointer(event) }
	override func mouseExited(with event: NSEvent) {
		pointer.reset()
		if !isMouseInsideSidebar() {
			scheduleHide()
		}
	}

	private func isMouseInsideSidebar() -> Bool {
		guard let window, let host = trackingHost else { return false }
		let pointInWindow = window.mouseLocationOutsideOfEventStream
		let pointInHost = host.convert(pointInWindow, from: nil)
		return frame.insetBy(dx: -12, dy: -12).contains(pointInHost)
	}

	private func updatePointer(_ event: NSEvent) {
		guard let host = trackingHost else { return }
		let point = host.convert(event.locationInWindow, from: nil)
		let reveal = pointer.shouldReveal(x: point.x, timestamp: event.timestamp)

		if presentation.pinned { return }

		if point.x <= frame.maxX + 16 {
			hideTimer?.invalidate()
			hideTimer = nil
			if reveal && !presentation.visible {
				layoutDelegate?.sidebarHoverChanged(true)
			}
		} else if presentation.hovered {
			scheduleHide()
		}
	}

	private func scheduleHide() {
		guard !presentation.pinned, !presentation.interacting, presentation.hasActiveTab, presentation.hovered, hideTimer?.isValid != true else { return }
		hideTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
			guard let self, !self.isMouseInsideSidebar() else { return }
			self.layoutDelegate?.sidebarHoverChanged(false)
		}
	}

	deinit {
		hideTimer?.invalidate()
		if let tracking { trackingHost?.removeTrackingArea(tracking) }
	}
}

private final class SidebarResizeHandle: NSView {
	var onBegin: (() -> Void)?
	var onResize: ((CGFloat) -> Void)?
	var onEnd: (() -> Void)?
	private var start: (x: CGFloat, width: CGFloat)?

	override func resetCursorRects() {
		addCursorRect(bounds, cursor: .resizeLeftRight)
	}

	override func mouseDown(with event: NSEvent) {
		start = (event.locationInWindow.x, superview!.bounds.width)
		onBegin?()
	}

	override func mouseDragged(with event: NSEvent) {
		if let start {
			onResize?(start.width + event.locationInWindow.x - start.x)
		}
	}

	override func mouseUp(with event: NSEvent) {
		start = nil
		onEnd?()
	}
}
