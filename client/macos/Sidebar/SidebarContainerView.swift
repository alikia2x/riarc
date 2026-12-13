import AppKit
import SwiftUI

protocol SidebarLayoutDelegate: AnyObject {
	func sidebarResize(to width: CGFloat)
	func sidebarHoverChanged(_ visible: Bool)
	func sidebarResizeInteractionChanged(_ resizing: Bool)
}

final class SidebarContainerView: NSView {
	weak var layoutDelegate: SidebarLayoutDelegate?
	weak var actionDelegate: SidebarActionDelegate? {
		didSet { model.delegate = actionDelegate }
	}
	let model: SidebarViewModel
	let trafficLightHost = TrafficLightHostView()
	private let content: NSHostingView<SidebarView>

	private let surface = NSVisualEffectView()
	private let shade = NSView()
	private let themeLayer = CAGradientLayer()
	private let noiseLayer = CALayer()
	private var activeTheme: SpaceTheme = .default
	private let resizeHandle = SidebarResizeHandle()
	private weak var trackingHost: NSView?
	private var tracking: NSTrackingArea?
	private var pointer = SidebarPointerTracker()
	private var swipeRecognizer = SpaceSwipeRecognizer()
	private var scrollMonitor: Any?
	private var lastMonitoredScrollTimestamp: TimeInterval?
	private var presentation = SidebarPresentation()
	private var hideTimer: Timer?
	private var presented = true
	var isPointInAuxiliaryOverlay: ((NSPoint) -> Bool)?
	private var pointerInsideSidebar: Bool?

	override init(frame: NSRect) {
		let model = SidebarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarView(model: model))
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = false

		surface.material = .underWindowBackground
		surface.blendingMode = .behindWindow
		surface.state = .active
		surface.wantsLayer = true
		surface.layer?.cornerRadius = 12
		surface.layer?.masksToBounds = true
		addSubview(surface)

		shade.wantsLayer = true
		shade.layer?.cornerRadius = 12
		shade.layer?.masksToBounds = true
		themeLayer.isHidden = true
		noiseLayer.isHidden = true
		noiseLayer.backgroundColor = BrowserAppearance.noisePatternCGColor
		shade.layer?.addSublayer(themeLayer)
		shade.layer?.addSublayer(noiseLayer)
		addSubview(shade)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		// AppKit owns the full sidebar frame; SwiftUI must not add a titlebar inset.
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		addSubview(content)
		addSubview(trafficLightHost)
		addSubview(resizeHandle)

		trafficLightHost.onMetricsChanged = { [weak self] clusterRect in
			guard let self else { return }
			self.model.updateTrafficLightMetrics(
				clusterRectInSidebar: clusterRect,
				sidebarHeight: self.bounds.height
			)
		}

		resizeHandle.onBegin = { [weak self] in
			self?.layoutDelegate?.sidebarResizeInteractionChanged(true)
		}
		resizeHandle.onResize = { [weak self] width in
			self?.layoutDelegate?.sidebarResize(to: width + ArcLayoutContainerView.stageInset)
		}
		resizeHandle.onEnd = { [weak self] in
			self?.layoutDelegate?.sidebarResizeInteractionChanged(false)
		}
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func update(_ snapshot: SidebarSnapshot) {
		if model.previewedTheme == nil && activeTheme != snapshot.activeTheme {
			applyTheme(snapshot.activeTheme, animated: snapshot.animated)
		}
		model.update(snapshot)
	}

	func applyTheme(_ theme: SpaceTheme, animated: Bool) {
		activeTheme = theme
		let backdropTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: animated)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		// Docked content reveals the window's shared backdrop; floating
		// content uses the same material and tint as the window itself.
		surface.isHidden = presentation.pinned
		shade.isHidden = presentation.pinned
		let backdropTint = BrowserAppearance.backdropTintColor(for: activeTheme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(activeTheme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: false)
		shade.layer?.borderColor = colors.border.cgColor
		shade.layer?.borderWidth = presentation.pinned ? 0 : 0.5
		layer?.borderWidth = 0
		layer?.shadowOpacity = presentation.pinned ? 0 : colors.floatingShadowOpacity
	}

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

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			removeScrollMonitor()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		window?.acceptsMouseMovedEvents = true
		if window != nil {
			installScrollMonitor()
		}
	}

	private func installScrollMonitor() {
		guard scrollMonitor == nil else { return }
		scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
			guard let self,
			      let targetWindow = self.window,
			      event.window === targetWindow,
			      self.presented else {
				return event
			}
			let localPoint = self.convert(event.locationInWindow, from: nil)
			guard self.bounds.contains(localPoint) else { return event }
			self.lastMonitoredScrollTimestamp = event.timestamp
			if self.processScrollSwipe(event) {
				return nil
			}
			return event
		}
	}

	private func removeScrollMonitor() {
		if let scrollMonitor {
			NSEvent.removeMonitor(scrollMonitor)
			self.scrollMonitor = nil
		}
	}

	override func scrollWheel(with event: NSEvent) {
		if lastMonitoredScrollTimestamp != event.timestamp {
			if processScrollSwipe(event) {
				return
			}
		}
		super.scrollWheel(with: event)
	}

	@discardableResult
	func processScrollSwipe(_ event: NSEvent) -> Bool {
		guard event.hasPreciseScrollingDeltas else { return false }
		guard let direction = swipeRecognizer.process(
			deltaX: event.scrollingDeltaX,
			deltaY: event.scrollingDeltaY,
			phase: event.phase,
			momentumPhase: event.momentumPhase,
			timestamp: event.timestamp
		) else {
			return false
		}
		model.perform(direction == .next ? .selectNextSpace : .selectPreviousSpace)
		return true
	}

	override func layout() {
		super.layout()
		let inset = ArcLayoutContainerView.stageInset
		let floatingBackdropFrame = NSRect(
			x: -inset,
			y: -inset,
			width: bounds.width + inset,
			height: bounds.height + inset
		)
		let backdropFrame = presentation.pinned ? bounds : floatingBackdropFrame
		surface.frame = backdropFrame
		shade.frame = backdropFrame
		themeLayer.frame = shade.bounds
		noiseLayer.frame = shade.bounds
		content.frame = bounds
		if window != nil {
			trafficLightHost.syncVisibilityAndMetrics()
		} else {
			trafficLightHost.frame = NSRect(x: 1, y: bounds.height - 23, width: 60, height: 14)
		}
		resizeHandle.frame = NSRect(x: bounds.width - 4, y: 0, width: 8, height: bounds.height)
	}

	func apply(_ state: SidebarPresentation, animated: Bool) {
		let floatingTransition = !presentation.pinned && !state.pinned
		if presentation.pinned != state.pinned {
			pointer.reset()
			pointerInsideSidebar = nil
		}
		let pinnedChanged = presentation.pinned != state.pinned
		presentation = state
		if state.pinned {
			layer?.cornerRadius = 10
			layer?.borderWidth = 0
			layer?.shadowOpacity = 0
		} else {
			layer?.cornerRadius = 12
			layer?.borderWidth = 0
			layer?.shadowColor = NSColor.black.cgColor
			layer?.shadowRadius = 18
			layer?.shadowOffset = CGSize(width: 4, height: -2)
		}
		if pinnedChanged {
			needsLayout = true
		}
		updateAppearance()

		if presented != state.visible {
			presented = state.visible
			trafficLightHost.setSidebarPresented(presented)
			slide(animated: animated, floating: floatingTransition)
		} else {
			trafficLightHost.setSidebarPresented(presented)
		}
		if state.pinned || state.interacting || state.editingInlineURLBar || !state.hasActiveTab || !state.visible {
			hideTimer?.invalidate()
			hideTimer = nil
		}
	}

	var urlBarAnchorFrameInSuperview: NSRect {
		let localMaxY = bounds.height - model.headerURLBarTopOffset
		let localRect = NSRect(x: 8, y: localMaxY - 34, width: max(0, bounds.width - 16), height: 34)
		return convert(localRect, to: superview)
	}

	func updatePresentationGeometry() {
		if !presented {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer?.setValue(-bounds.width - 16, forKeyPath: "transform.translation.x")
			CATransaction.commit()
		}
	}

	private func slide(animated: Bool, floating: Bool) {
		guard let layer else { return }
		let target: CGFloat = presented ? 0 : -bounds.width - 16
		let from = (layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat)
			?? (layer.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0

		layer.removeAnimation(forKey: "sidebarSlide")
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.setValue(target, forKeyPath: "transform.translation.x")
		CATransaction.commit()

		if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			let slide: CABasicAnimation
			if floating {
				let spring = CASpringAnimation(keyPath: "transform.translation.x")
				spring.mass = 1
				spring.stiffness = 2400
				spring.damping = 78
				spring.duration = 0.22
				spring.timingFunction = CAMediaTimingFunction(name: .linear)
				slide = spring
			} else {
				slide = CABasicAnimation(keyPath: "transform.translation.x")
				slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
				slide.duration = 0.28
			}
			slide.fromValue = from
			slide.toValue = target
			layer.add(slide, forKey: "sidebarSlide")
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard presented else { return nil }
		if let hit = super.hitTest(point) {
			return hit
		}
		if !presentation.pinned, surface.frame.contains(point) {
			return surface
		}
		return nil
	}

	override func mouseEntered(with event: NSEvent) { updatePointer(event) }
	override func mouseMoved(with event: NSEvent) { updatePointer(event) }
	override func mouseExited(with event: NSEvent) {
		pointer.reset()
		pointerInsideSidebar = false
		if !isMouseInsideSidebar() {
			scheduleHide()
		}
	}

	func recordPointerLocation(inWindow locationInWindow: NSPoint) {
		guard let host = trackingHost else { return }
		let point = host.convert(locationInWindow, from: nil)
		pointerInsideSidebar = point.x <= frame.maxX + 16
	}

	func shouldRetainHoverAfterInlineURLBar() -> Bool {
		if pointerInsideSidebar == false { return false }
		if let window, window.isVisible {
			return isMouseInsideSidebar()
		}
		return pointerInsideSidebar ?? true
	}

	private func isMouseInsideSidebar() -> Bool {
		guard let window, window.isVisible, let host = trackingHost else { return false }
		let pointInWindow = window.mouseLocationOutsideOfEventStream
		if isPointInAuxiliaryOverlay?(pointInWindow) == true {
			return true
		}
		let pointInHost = host.convert(pointInWindow, from: nil)
		return frame.insetBy(dx: -12, dy: -12).contains(pointInHost)
	}

	private func updatePointer(_ event: NSEvent) {
		guard let host = trackingHost else { return }
		let point = host.convert(event.locationInWindow, from: nil)
		let inside = point.x <= frame.maxX + 16 || (isPointInAuxiliaryOverlay?(event.locationInWindow) == true)
		pointerInsideSidebar = inside
		let reveal = pointer.shouldReveal(x: point.x, timestamp: event.timestamp)

		if presentation.pinned { return }

		if inside {
			hideTimer?.invalidate()
			hideTimer = nil
			if reveal && !presentation.visible {
				layoutDelegate?.sidebarHoverChanged(true)
			}
		} else if presentation.hovered && !presentation.interacting && !presentation.editingInlineURLBar {
			scheduleHide()
		}
	}

	private func scheduleHide() {
		guard !presentation.pinned,
		      !presentation.interacting,
		      !presentation.editingInlineURLBar,
		      presentation.hasActiveTab,
		      presentation.hovered,
		      hideTimer?.isValid != true else { return }
		hideTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
			guard let self,
			      !self.presentation.pinned,
			      !self.presentation.interacting,
			      !self.presentation.editingInlineURLBar,
			      !self.isMouseInsideSidebar() else { return }
			self.layoutDelegate?.sidebarHoverChanged(false)
		}
	}

	deinit {
		removeScrollMonitor()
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
		guard let superview else { return }
		start = (event.locationInWindow.x, superview.bounds.width)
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
