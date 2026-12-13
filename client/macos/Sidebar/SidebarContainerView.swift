import AppKit
import Combine
import SwiftUI

protocol SidebarLayoutDelegate: AnyObject {
	func sidebarResize(to width: CGFloat)
	func sidebarHoverChanged(_ visible: Bool)
	func sidebarResizeInteractionChanged(_ resizing: Bool)
}

final class SidebarContainerView: NSView {
	static let trafficLightHostOriginX: CGFloat = 14
	static let trafficLightHostTopInset: CGFloat = 10
	static let trafficLightHostWidth: CGFloat = 60
	static let trafficLightHostHeight: CGFloat = 24

	weak var layoutDelegate: SidebarLayoutDelegate?
	weak var actionDelegate: SidebarActionDelegate? {
		didSet { model.delegate = actionDelegate }
	}
	let model: SidebarViewModel
	let trafficLightHost = TrafficLightHostView()
	private let content: NSHostingView<SidebarView>
	private var dragOverlayView: SidebarPassthroughHostingView<SidebarMorphingDragOverlayView>?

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
	private var middleClickMonitor: Any?
	private var lastMonitoredMiddleClickTimestamp: TimeInterval?
	private var libraryKeyMonitor: Any?
	private var dragStateCancellable: AnyCancellable?
	private var dragPointerTimer: Timer?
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

		dragStateCancellable = model.$draggedItemID.sink { [weak self] draggedID in
			self?.syncDragPointerTracking(for: draggedID)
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
			removeMiddleClickMonitor()
			removeLibraryKeyMonitor()
			stopDragPointerTracking()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		window?.acceptsMouseMovedEvents = true
		if window != nil {
			installScrollMonitor()
			installMiddleClickMonitor()
			installLibraryKeyMonitor()
			if let draggedID = model.draggedItemID, model.hasActiveDrag && model.isDraggedItemTab {
				syncDragPointerTracking(for: draggedID)
			}
		}
	}

	private func isTabItem(_ id: UUID) -> Bool {
		if model.favorite(for: id) != nil { return true }
		return model.node(for: id)?.kind == .tab
	}

	private func ensureDragOverlayView() -> SidebarPassthroughHostingView<SidebarMorphingDragOverlayView> {
		if let dragOverlayView {
			return dragOverlayView
		}
		let overlay = SidebarPassthroughHostingView(rootView: SidebarMorphingDragOverlayView(model: model))
		if #available(macOS 13.0, *) { overlay.sizingOptions = [] }
		if #available(macOS 13.3, *) { overlay.safeAreaRegions = [] }
		overlay.wantsLayer = true
		overlay.layer?.masksToBounds = false
		overlay.layer?.backgroundColor = NSColor.clear.cgColor
		overlay.frame = bounds
		addSubview(overlay)
		dragOverlayView = overlay
		return overlay
	}

	private func syncDragPointerTracking(for draggedID: UUID?) {
		guard let draggedID, isTabItem(draggedID), let window, window.isVisible else {
			stopDragPointerTracking()
			model.updateDragPointerInSidebar(nil)
			return
		}
		let overlay = ensureDragOverlayView()
		overlay.frame = bounds
		overlay.isHidden = false
		updateDragPointerFromWindow(expectedDraggedID: draggedID)
		guard dragPointerTimer == nil else { return }
		let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
			self?.updateDragPointerFromWindow(expectedDraggedID: nil)
		}
		RunLoop.main.add(timer, forMode: .common)
		dragPointerTimer = timer
	}

	private func stopDragPointerTracking() {
		dragPointerTimer?.invalidate()
		dragPointerTimer = nil
		dragOverlayView?.isHidden = true
	}

	private func updateDragPointerFromWindow(expectedDraggedID: UUID?) {
		let isActiveTabDrag = expectedDraggedID != nil || (model.hasActiveDrag && model.isDraggedItemTab)
		guard isActiveTabDrag else {
			stopDragPointerTracking()
			model.updateDragPointerInSidebar(nil)
			return
		}
		guard let window else { return }
		let pointInWindow = window.mouseLocationOutsideOfEventStream
		let local = convert(pointInWindow, from: nil)
		model.updateDragPointerInSidebar(CGPoint(x: local.x, y: bounds.height - local.y))
	}

	private func installMiddleClickMonitor() {
		guard middleClickMonitor == nil else { return }
		middleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
			guard let self,
			      event.buttonNumber == 2,
			      let targetWindow = self.window,
			      event.window === targetWindow,
			      self.presented else {
				return event
			}
			self.lastMonitoredMiddleClickTimestamp = event.timestamp
			if self.handleMiddleClick(with: event) {
				return nil
			}
			return event
		}
	}

	private func removeMiddleClickMonitor() {
		if let middleClickMonitor {
			NSEvent.removeMonitor(middleClickMonitor)
			self.middleClickMonitor = nil
		}
	}

	private func installLibraryKeyMonitor() {
		guard libraryKeyMonitor == nil else { return }
		libraryKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self,
			      event.keyCode == 53,
			      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
			      let targetWindow = self.window,
			      event.window === targetWindow,
			      self.model.isLibraryPresented else {
				return event
			}
			if targetWindow.firstResponder is NSTextView {
				return event
			}
			self.model.closeLibrary()
			return nil
		}
	}

	private func removeLibraryKeyMonitor() {
		if let libraryKeyMonitor {
			NSEvent.removeMonitor(libraryKeyMonitor)
			self.libraryKeyMonitor = nil
		}
	}

	override func otherMouseDown(with event: NSEvent) {
		if event.buttonNumber == 2 && lastMonitoredMiddleClickTimestamp != event.timestamp {
			if handleMiddleClick(with: event) {
				return
			}
		}
		super.otherMouseDown(with: event)
	}

	@discardableResult
	func handleMiddleClick(with event: NSEvent) -> Bool {
		handleMiddleClick(atLocationInWindow: event.locationInWindow, buttonNumber: event.buttonNumber)
	}

	@discardableResult
	func handleMiddleClick(atLocationInWindow locationInWindow: NSPoint, buttonNumber: Int) -> Bool {
		guard buttonNumber == 2,
		      presented,
		      !model.isCreatingSpace,
		      !model.isLibraryPresented else {
			return false
		}
		let localPoint = convert(locationInWindow, from: nil)
		guard bounds.contains(localPoint) else { return false }
		if isPointInAuxiliaryOverlay?(locationInWindow) == true {
			return false
		}
		guard let target = findMiddleClickTarget(at: locationInWindow, in: content) else {
			return false
		}
		target.onMiddleClick()
		return true
	}

	private func findMiddleClickTarget(at locationInWindow: NSPoint, in view: NSView) -> SidebarMiddleClickTargetView? {
		guard !view.isHidden else { return nil }
		if let target = view as? SidebarMiddleClickTargetView {
			let localPoint = target.convert(locationInWindow, from: nil)
			let hitRect = target.bounds.intersection(target.visibleRect)
			if !hitRect.isNull && hitRect.contains(localPoint) {
				return target
			}
		}
		for subview in view.subviews.reversed() {
			if let found = findMiddleClickTarget(at: locationInWindow, in: subview) {
				return found
			}
		}
		return nil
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
		guard !model.isLibraryPresented else { return false }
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
		surface.frame = bounds
		shade.frame = bounds
		themeLayer.frame = shade.bounds
		noiseLayer.frame = shade.bounds
		content.frame = bounds
		trafficLightHost.frame = NSRect(
			x: Self.trafficLightHostOriginX,
			y: bounds.height - Self.trafficLightHostTopInset - Self.trafficLightHostHeight,
			width: Self.trafficLightHostWidth,
			height: Self.trafficLightHostHeight
		)
		resizeHandle.frame = NSRect(x: bounds.width - 4, y: 0, width: 8, height: bounds.height)
		dragOverlayView?.frame = bounds
	}

	func apply(_ state: SidebarPresentation, animated: Bool) {
		let floatingTransition = !presentation.pinned && !state.pinned
		if presentation.pinned != state.pinned {
			pointer.reset()
			pointerInsideSidebar = nil
		}
		let pinnedChanged = presentation.pinned != state.pinned
		presentation = state
		resizeHandle.isHidden = state.libraryPresented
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
		if state.pinned || state.interacting || state.editingInlineURLBar || state.libraryPresented || !state.hasActiveTab || !state.visible {
			hideTimer?.invalidate()
			hideTimer = nil
		}
	}

	var urlBarAnchorFrameInSuperview: NSRect {
		let localMaxY = bounds.height - SidebarHeaderView.urlBarTopOffset
		let localRect = NSRect(
			x: SidebarHeaderView.urlBarHorizontalPadding,
			y: localMaxY - SidebarHeaderView.urlBarHeight,
			width: max(0, bounds.width - SidebarHeaderView.urlBarHorizontalPadding * 2),
			height: SidebarHeaderView.urlBarHeight
		)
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
		return super.hitTest(point)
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
		} else if presentation.hovered && !presentation.interacting && !presentation.editingInlineURLBar && !presentation.libraryPresented {
			scheduleHide()
		}
	}

	private func scheduleHide() {
		guard !presentation.pinned,
		      !presentation.interacting,
		      !presentation.editingInlineURLBar,
		      !presentation.libraryPresented,
		      presentation.hasActiveTab,
		      presentation.hovered,
		      hideTimer?.isValid != true else { return }
		hideTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
			guard let self,
			      !self.presentation.pinned,
			      !self.presentation.interacting,
			      !self.presentation.editingInlineURLBar,
			      !self.presentation.libraryPresented,
			      !self.isMouseInsideSidebar() else { return }
			self.layoutDelegate?.sidebarHoverChanged(false)
		}
	}

	deinit {
		removeScrollMonitor()
		removeMiddleClickMonitor()
		removeLibraryKeyMonitor()
		stopDragPointerTracking()
		dragStateCancellable?.cancel()
		hideTimer?.invalidate()
		if let tracking { trackingHost?.removeTrackingArea(tracking) }
	}
}

private final class SidebarPassthroughHostingView<Content: View>: NSHostingView<Content> {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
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
