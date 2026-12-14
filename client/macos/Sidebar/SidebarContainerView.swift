import AppKit
import Combine
import SwiftUI

protocol SidebarLayoutDelegate: AnyObject {
	func sidebarResize(to width: CGFloat)
	func sidebarHoverChanged(_ visible: Bool)
	func sidebarResizeInteractionChanged(_ resizing: Bool)
	func sidebarDragInteractionChanged(_ dragging: Bool)
}

final class SidebarContainerView: NSView, NSDraggingSource {
	static let trafficLightHostOriginX: CGFloat = 14
	static let trafficLightHostTopInset: CGFloat = 10
	static let trafficLightHostWidth: CGFloat = 60
	static let trafficLightHostHeight: CGFloat = 24
	static let dragStartThreshold: CGFloat = 4.0
	static let floatingSurfaceCornerRadius: CGFloat = 12

	private static let floatingSurfaceMask: NSImage = {
		let radius = floatingSurfaceCornerRadius
		let edge = radius * 2 + 4
		let size = NSSize(width: edge, height: edge)
		let image = NSImage(size: size, flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
			return true
		}
		let cap = radius + 1
		image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
		image.resizingMode = .stretch
		return image
	}()

	private struct PendingNativeDrag {
		let itemID: UUID
		let mouseDownLocationInWindow: NSPoint
		let sourceFrameInWindow: NSRect
	}

	weak var layoutDelegate: SidebarLayoutDelegate?
	weak var actionDelegate: SidebarActionDelegate? {
		didSet { model.delegate = actionDelegate }
	}
	let model: SidebarViewModel
	let trafficLightHost = TrafficLightHostView()
	let dragPreviewController = DragPreviewPanelController()
	var onDragSessionChanged: ((UUID?, UUID?) -> Void)?
	private let content: NSHostingView<SidebarView>

	let surface = NSVisualEffectView()
	let shade = NSView()
	private let spaceHeaderDropBandView = SpaceHeaderDropBandView()
	let themeLayer = CAGradientLayer()
	let noiseLayer = CALayer()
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
	private var dragEventMonitor: Any?
	private var pendingDrag: PendingNativeDrag?
	private var activeNativeDragItemID: UUID?
	private var dragStyleCancellable: AnyCancellable?
	private var spaceHeaderDropCancellable: AnyCancellable?
	private var presentation = SidebarPresentation()
	private var hideTimer: Timer?
	private var presented = true
	var isPointInAuxiliaryOverlay: ((NSPoint) -> Bool)?
	var onLeftEdgePointerChanged: ((NSPoint?, Bool) -> Void)?
	private var pointerInsideSidebar: Bool?
	private var lastPointerLocationInHost: NSPoint?

	var isSpaceHeaderDropBandVisible: Bool {
		!spaceHeaderDropBandView.isHidden && spaceHeaderDropBandView.alphaValue > 0.01
	}

	var spaceHeaderDropBandFrame: NSRect {
		spaceHeaderDropBandView.frame
	}

	static func spaceHeaderDropBandFrame(
		headerFrameFromTop: CGRect,
		sidebarBounds: NSRect,
		sidebarFrameInSuperview: NSRect,
		stageMinXInSuperview: CGFloat?,
		isPinned: Bool
	) -> NSRect {
		let leftBleed: CGFloat
		let rightBleed: CGFloat
		if isPinned, let stageMinX = stageMinXInSuperview {
			leftBleed = max(0, sidebarFrameInSuperview.minX)
			rightBleed = max(0, stageMinX - sidebarFrameInSuperview.maxX)
		} else {
			leftBleed = 0
			rightBleed = 0
		}
		return NSRect(
			x: -leftBleed,
			y: sidebarBounds.height - headerFrameFromTop.maxY,
			width: sidebarBounds.width + leftBleed + rightBleed,
			height: headerFrameFromTop.height
		)
	}

	override init(frame: NSRect) {
		let model = SidebarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarView(model: model))
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false

		surface.material = .hudWindow
		surface.blendingMode = .withinWindow
		surface.state = .active
		surface.maskImage = Self.floatingSurfaceMask
		addSubview(surface)

		shade.wantsLayer = true
		shade.layer?.cornerRadius = Self.floatingSurfaceCornerRadius
		shade.layer?.masksToBounds = true
		themeLayer.isHidden = true
		noiseLayer.isHidden = true
		noiseLayer.backgroundColor = BrowserAppearance.noisePatternCGColor
		shade.layer?.addSublayer(themeLayer)
		shade.layer?.addSublayer(noiseLayer)
		addSubview(shade)

		spaceHeaderDropBandView.isHidden = true
		spaceHeaderDropBandView.alphaValue = 0
		addSubview(spaceHeaderDropBandView)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		// AppKit owns the full sidebar frame; SwiftUI must not add a titlebar inset.
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		addSubview(content)
		addSubview(trafficLightHost)
		addSubview(resizeHandle)

		model.onSpaceHeaderFrameChanged = { [weak self] _ in
			self?.updateSpaceHeaderDropBand(animated: false)
		}
		spaceHeaderDropCancellable = Publishers.CombineLatest3(
			model.$dropTarget,
			model.$isCreatingSpace,
			model.$isLibraryPresented
		)
		.sink { [weak self] dropTarget, isCreatingSpace, isLibraryPresented in
			self?.updateSpaceHeaderDropBand(
				isDropTarget: dropTarget == .spaceHeader && !isCreatingSpace && !isLibraryPresented,
				animated: true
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
		let targetEffectAppearance = BrowserAppearance.visualEffectAppearance(for: theme)
		if surface.appearance?.name != targetEffectAppearance?.name {
			surface.appearance = targetEffectAppearance
		}
		let backdropTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: animated)
		syncFloatingBorderAndShadow(for: theme)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		// Docked content (pinned sidebar or open Library) reveals the window's shared backdrop;
		// floating content uses translucent within-window glass with the same Space tint.
		let usesDockedSurface = presentation.effectiveStageDocked
		surface.isHidden = usesDockedSurface
		shade.isHidden = usesDockedSurface
		let targetEffectAppearance = BrowserAppearance.visualEffectAppearance(for: activeTheme)
		if surface.appearance?.name != targetEffectAppearance?.name {
			surface.appearance = targetEffectAppearance
		}
		let backdropTint = BrowserAppearance.backdropTintColor(for: activeTheme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(activeTheme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: false)
		syncFloatingBorderAndShadow(for: activeTheme)
	}

	private func syncFloatingBorderAndShadow(for theme: SpaceTheme) {
		let usesDockedSurface = presentation.effectiveStageDocked
		let usesLightInk = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		let colors = BrowserColors(isDark: usesLightInk)
		shade.layer?.borderColor = colors.border.cgColor
		shade.layer?.borderWidth = usesDockedSurface ? 0 : 0.5
		layer?.borderWidth = 0
		layer?.shadowOpacity = usesDockedSurface ? 0 : colors.floatingShadowOpacity
		updateSpaceHeaderDropBandColor()
	}

	private func updateSpaceHeaderDropBandColor() {
		let theme = model.previewedTheme ?? activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		let fill = isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.13)
		spaceHeaderDropBandView.layer?.backgroundColor = fill.cgColor
	}

	private func layoutSpaceHeaderDropBand() {
		guard let headerFrame = model.spaceHeaderFrameInSidebar, headerFrame.height > 0 else {
			return
		}
		let stageMinX = (superview as? ArcLayoutContainerView)?.stage.frame.minX
		let resolved = Self.spaceHeaderDropBandFrame(
			headerFrameFromTop: headerFrame,
			sidebarBounds: bounds,
			sidebarFrameInSuperview: frame,
			stageMinXInSuperview: stageMinX,
			isPinned: presentation.pinned
		)
		if spaceHeaderDropBandView.frame != resolved {
			spaceHeaderDropBandView.frame = resolved
		}
	}

	private func updateSpaceHeaderDropBand(isDropTarget: Bool? = nil, animated: Bool) {
		let active = isDropTarget ?? (model.dropTarget == .spaceHeader && !model.isCreatingSpace && !model.isLibraryPresented)
		updateSpaceHeaderDropBandColor()
		layoutSpaceHeaderDropBand()
		let shouldShow = active && (model.spaceHeaderFrameInSidebar?.height ?? 0) > 0
		let allowAnimation = animated
			&& window?.isVisible == true
			&& !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

		if shouldShow {
			spaceHeaderDropBandView.isHidden = false
			if allowAnimation {
				NSAnimationContext.runAnimationGroup { context in
					context.duration = 0.12
					context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
					spaceHeaderDropBandView.animator().alphaValue = 1.0
				}
			} else {
				spaceHeaderDropBandView.alphaValue = 1.0
			}
		} else {
			if allowAnimation {
				NSAnimationContext.runAnimationGroup({ context in
					context.duration = 0.12
					context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
					spaceHeaderDropBandView.animator().alphaValue = 0.0
				}, completionHandler: { [weak self] in
					DispatchQueue.main.async {
						guard let self, self.model.dropTarget != .spaceHeader else { return }
						self.spaceHeaderDropBandView.isHidden = true
					}
				})
			} else {
				spaceHeaderDropBandView.alphaValue = 0.0
				spaceHeaderDropBandView.isHidden = true
			}
		}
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
			ArcTooltipController.shared.hideImmediately()
			removeScrollMonitor()
			removeMiddleClickMonitor()
			removeDragEventMonitor()
			pendingDrag = nil
			if activeNativeDragItemID != nil {
				completeNativeDragSession(committed: false, hideImmediately: true)
			} else {
				dragPreviewController.hideImmediately()
			}
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		window?.acceptsMouseMovedEvents = true
		if window != nil {
			installScrollMonitor()
			installMiddleClickMonitor()
			installDragEventMonitor()
		}
	}

	// MARK: - Native AppKit Drag Source

	private func installDragEventMonitor() {
		guard dragEventMonitor == nil else { return }
		dragEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
			guard let self,
			      let targetWindow = self.window,
			      event.window === targetWindow else {
				return event
			}
			switch event.type {
			case .leftMouseDown:
				self.handleDragMouseDown(event)
				return event
			case .leftMouseDragged:
				return self.handleDragMouseDragged(event)
			case .leftMouseUp:
				self.pendingDrag = nil
				return event
			default:
				return event
			}
		}
	}

	private func removeDragEventMonitor() {
		if let dragEventMonitor {
			NSEvent.removeMonitor(dragEventMonitor)
			self.dragEventMonitor = nil
		}
	}

	var hasPendingNativeDrag: Bool {
		pendingDrag != nil
	}

	func handleDragMouseDown(_ event: NSEvent) {
		pendingDrag = nil
		guard presented,
		      !model.isCreatingSpace,
		      !model.isLibraryPresented,
		      event.clickCount == 1,
		      !event.modifierFlags.contains(.control),
		      activeNativeDragItemID == nil else {
			return
		}
		if window?.firstResponder is NSTextView {
			return
		}
		let localPoint = convert(event.locationInWindow, from: nil)
		guard bounds.contains(localPoint) else { return }
		if isPointInAuxiliaryOverlay?(event.locationInWindow) == true {
			return
		}
		if !resizeHandle.isHidden && resizeHandle.frame.contains(localPoint) {
			return
		}
		if trafficLightHost.frame.contains(localPoint) {
			return
		}
		guard let contentView = window?.contentView else {
			return
		}
		let pointInContentSuperview = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
		guard let hit = contentView.hitTest(pointInContentSuperview),
		      hit.isDescendant(of: self),
		      !(hit is NSScroller) else {
			return
		}
		if findNoDragRegion(at: event.locationInWindow, in: content) != nil {
			return
		}
		guard let target = findDragSourceTarget(at: event.locationInWindow, in: content) else {
			return
		}
		let sourceFrameInWindow = target.convert(target.bounds, to: nil)
		pendingDrag = PendingNativeDrag(
			itemID: target.itemID,
			mouseDownLocationInWindow: event.locationInWindow,
			sourceFrameInWindow: sourceFrameInWindow
		)
	}

	private func handleDragMouseDragged(_ event: NSEvent) -> NSEvent? {
		guard let pending = pendingDrag else { return event }
		let dx = event.locationInWindow.x - pending.mouseDownLocationInWindow.x
		let dy = event.locationInWindow.y - pending.mouseDownLocationInWindow.y
		guard hypot(dx, dy) >= Self.dragStartThreshold else {
			return event
		}
		pendingDrag = nil
		return startNativeDragSession(pending: pending, dragEvent: event) ? nil : event
	}

	private func startNativeDragSession(pending: PendingNativeDrag, dragEvent: NSEvent) -> Bool {
		guard window != nil,
		      model.containsItem(pending.itemID),
		      let token = beginProgrammaticNativeDrag(
		      	itemID: pending.itemID,
		      	sourceFrameInWindow: pending.sourceFrameInWindow,
		      	grabPointInWindow: pending.mouseDownLocationInWindow,
		      	currentCursorInScreen: NSEvent.mouseLocation
		      ) else {
			return false
		}

		let pbItem = NSPasteboardItem()
		pbItem.setData(
			Data(token.uuidString.utf8),
			forType: NSPasteboard.PasteboardType(SidebarViewModel.dragType.identifier)
		)
		let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
		let localCursor = convert(dragEvent.locationInWindow, from: nil)
		let transparentImage = NSImage(size: NSSize(width: 1, height: 1))
		draggingItem.setDraggingFrame(
			NSRect(origin: localCursor, size: NSSize(width: 1, height: 1)),
			contents: transparentImage
		)

		let session = beginDraggingSession(with: [draggingItem], event: dragEvent, source: self)
		session.animatesToStartingPositionsOnCancelOrFail = false
		session.draggingFormation = .none
		return true
	}

	@discardableResult
	func beginProgrammaticNativeDrag(
		itemID: UUID,
		sourceFrameInWindow: NSRect,
		grabPointInWindow: NSPoint,
		currentCursorInScreen: NSPoint? = nil
	) -> UUID? {
		guard let token = model.beginNativeDrag(itemID) else { return nil }
		ArcTooltipController.shared.hideImmediately()
		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		guard let descriptor = model.dragPreviewDescriptor(for: itemID, isDark: isDark) else {
			model.finishDrag()
			return nil
		}

		activeNativeDragItemID = itemID
		layoutDelegate?.sidebarDragInteractionChanged(true)
		onDragSessionChanged?(itemID, token)

		if let window, window.isVisible {
			let sourceFrameInScreen = window.convertToScreen(sourceFrameInWindow)
			let grabPointInScreen = window.convertPoint(toScreen: grabPointInWindow)
			let cursorInScreen = currentCursorInScreen ?? grabPointInScreen
			dragPreviewController.beginPreview(
				in: window,
				descriptor: descriptor,
				initialStyle: model.activeDragPreviewStyle,
				initialScaleContext: model.activeDragPreviewScaleContext,
				sidebarWidth: bounds.width,
				favoriteCount: model.favorites.count,
				sourceFrameInScreen: sourceFrameInScreen,
				grabPointInScreen: grabPointInScreen,
				currentCursorInScreen: cursorInScreen
			)
		}

		dragStyleCancellable?.cancel()
		dragStyleCancellable = Publishers.CombineLatest4(
			model.$dropTarget,
			model.$isFavoritesZoneRevealed,
			model.$isDraggingOverStage,
			model.$isDraggingOverSpaceSwitcher
		)
		.dropFirst()
		.sink { [weak self] dropTarget, isFavoritesZoneRevealed, isDraggingOverStage, isDraggingOverSpaceSwitcher in
			guard let self, self.activeNativeDragItemID != nil else { return }
			let style = self.model.dragPreviewStyle(
				dropTarget: dropTarget,
				isFavoritesZoneRevealed: isFavoritesZoneRevealed,
				isDraggingOverStage: isDraggingOverStage,
				isDraggingOverSpaceSwitcher: isDraggingOverSpaceSwitcher
			)
			let scaleContext = self.model.dragPreviewScaleContext(
				style: style,
				dropTarget: dropTarget,
				isFavoritesZoneRevealed: isFavoritesZoneRevealed,
				isDraggingOverStage: isDraggingOverStage,
				isDraggingOverSpaceSwitcher: isDraggingOverSpaceSwitcher
			)
			self.dragPreviewController.updateStyle(
				style,
				scaleContext: scaleContext,
				favoriteCount: self.model.favorites.count
			)
		}
		return token
	}

	func completeNativeDragSession(committed: Bool, hideImmediately: Bool = false) {
		let fadeInPlaceOnCancel = !committed && !model.isDraggedSourceVisibleInActiveSpace
		dragStyleCancellable?.cancel()
		dragStyleCancellable = nil
		pendingDrag = nil
		activeNativeDragItemID = nil
		onDragSessionChanged?(nil, nil)
		layoutDelegate?.sidebarDragInteractionChanged(false)
		if hideImmediately {
			dragPreviewController.hideImmediately()
		} else {
			dragPreviewController.endPreview(committed: committed, fadeInPlaceOnCancel: fadeInPlaceOnCancel)
		}
		model.finishDrag()
	}

	func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
		context == .withinApplication ? .move : []
	}

	func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
		dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
	}

	func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
		dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
	}

	func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
		let committed = !operation.isEmpty || model.lastDragDidCommit
		completeNativeDragSession(committed: committed)
	}

	private func findDragSourceTarget(at locationInWindow: NSPoint, in view: NSView) -> SidebarMiddleClickTargetView? {
		guard !view.isHidden else { return nil }
		for subview in view.subviews.reversed() {
			if let found = findDragSourceTarget(at: locationInWindow, in: subview) {
				return found
			}
		}
		if let target = view as? SidebarMiddleClickTargetView, target.isDraggable {
			let localPoint = target.convert(locationInWindow, from: nil)
			let hitRect = target.bounds.intersection(target.visibleRect)
			if !hitRect.isNull && hitRect.contains(localPoint) {
				return target
			}
		}
		return nil
	}

	private func findNoDragRegion(at locationInWindow: NSPoint, in view: NSView) -> SidebarNoDragRegionView? {
		guard !view.isHidden else { return nil }
		if let region = view as? SidebarNoDragRegionView {
			let localPoint = region.convert(locationInWindow, from: nil)
			let hitRect = region.bounds.intersection(region.visibleRect)
			if !hitRect.isNull && hitRect.contains(localPoint) {
				return region
			}
		}
		for subview in view.subviews.reversed() {
			if let found = findNoDragRegion(at: locationInWindow, in: subview) {
				return found
			}
		}
		return nil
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
		if let target = view as? SidebarMiddleClickTargetView, target.supportsMiddleClick {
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
		layoutSpaceHeaderDropBand()
		trafficLightHost.frame = NSRect(
			x: Self.trafficLightHostOriginX,
			y: bounds.height - Self.trafficLightHostTopInset - Self.trafficLightHostHeight,
			width: Self.trafficLightHostWidth,
			height: Self.trafficLightHostHeight
		)
		resizeHandle.frame = NSRect(x: bounds.width - 4, y: 0, width: 8, height: bounds.height)
		layer?.shadowPath = presentation.effectiveStageDocked
			? nil
			: CGPath(
				roundedRect: bounds,
				cornerWidth: Self.floatingSurfaceCornerRadius,
				cornerHeight: Self.floatingSurfaceCornerRadius,
				transform: nil
			)
	}

	func apply(_ state: SidebarPresentation, animated: Bool) {
		let floatingTransition = !presentation.effectiveStageDocked && !state.effectiveStageDocked
		let closedLibrary = presentation.libraryPresented && !state.libraryPresented
		if presentation.pinned != state.pinned {
			pointer.reset()
			pointerInsideSidebar = nil
			lastPointerLocationInHost = nil
		}
		let surfaceModeChanged = presentation.effectiveStageDocked != state.effectiveStageDocked
		presentation = state
		if closedLibrary, let lastPoint = lastPointerLocationInHost {
			pointerInsideSidebar = lastPoint.x <= state.width + 16
		}
		if model.isSidebarPinned != state.pinned {
			model.isSidebarPinned = state.pinned
		}
		resizeHandle.isHidden = state.libraryPresented
		if state.effectiveStageDocked {
			layer?.cornerRadius = 0
			layer?.borderWidth = 0
			layer?.shadowOpacity = 0
			layer?.shadowPath = nil
		} else {
			layer?.cornerRadius = Self.floatingSurfaceCornerRadius
			layer?.borderWidth = 0
			layer?.shadowColor = NSColor.black.cgColor
			layer?.shadowRadius = 18
			layer?.shadowOffset = CGSize(width: 4, height: -2)
			layer?.shadowPath = CGPath(
				roundedRect: bounds,
				cornerWidth: Self.floatingSurfaceCornerRadius,
				cornerHeight: Self.floatingSurfaceCornerRadius,
				transform: nil
			)
		}
		if surfaceModeChanged {
			needsLayout = true
		}
		updateAppearance()
		layoutSpaceHeaderDropBand()

		if presented != state.visible {
			presented = state.visible
			trafficLightHost.setSidebarPresented(presented)
			slide(animated: animated, floating: floatingTransition)
		} else {
			trafficLightHost.setSidebarPresented(presented)
		}
		if state.pinned || state.libraryPresented || state.visible {
			onLeftEdgePointerChanged?(nil, false)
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
		lastPointerLocationInHost = nil
		onLeftEdgePointerChanged?(nil, false)
		if !isMouseInsideSidebar() {
			scheduleHide()
		}
	}

	private var activeHoverMaxX: CGFloat {
		presentation.libraryPresented ? frame.maxX : presentation.width
	}

	func recordPointerLocation(inWindow locationInWindow: NSPoint) {
		guard let host = trackingHost else { return }
		let point = host.convert(locationInWindow, from: nil)
		lastPointerLocationInHost = point
		pointerInsideSidebar = point.x <= activeHoverMaxX + 16
	}

	func shouldRetainHover(forTargetSidebarWidth targetWidth: CGFloat) -> Bool {
		let targetMaxX = max(0, targetWidth)
		if let window, window.isVisible, let host = trackingHost {
			let pointInWindow = window.mouseLocationOutsideOfEventStream
			if isPointInAuxiliaryOverlay?(pointInWindow) == true {
				return true
			}
			let pointInHost = host.convert(pointInWindow, from: nil)
			return host.bounds.contains(pointInHost) && pointInHost.x <= targetMaxX + 12
		}
		if let lastPoint = lastPointerLocationInHost {
			return lastPoint.x <= targetMaxX + 12
		}
		return false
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
		let effectiveRect = NSRect(
			x: frame.minX,
			y: frame.minY,
			width: max(0, activeHoverMaxX - frame.minX),
			height: frame.height
		)
		return effectiveRect.insetBy(dx: -12, dy: -12).contains(pointInHost)
	}

	private func updatePointer(_ event: NSEvent) {
		guard let host = trackingHost else { return }
		let point = host.convert(event.locationInWindow, from: nil)
		lastPointerLocationInHost = point
		let inside = point.x <= activeHoverMaxX + 16 || (isPointInAuxiliaryOverlay?(event.locationInWindow) == true)
		pointerInsideSidebar = inside
		let reveal = pointer.shouldReveal(x: point.x, timestamp: event.timestamp)

		if presentation.pinned {
			onLeftEdgePointerChanged?(nil, false)
			return
		}

		let nearLeftEdge = !presentation.libraryPresented && !presentation.visible && point.x >= 0 && point.x <= 64
		onLeftEdgePointerChanged?(nearLeftEdge ? point : nil, nearLeftEdge)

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
		removeDragEventMonitor()
		dragStyleCancellable?.cancel()
		spaceHeaderDropCancellable?.cancel()
		dragPreviewController.hideImmediately()
		hideTimer?.invalidate()
		if let tracking { trackingHost?.removeTrackingArea(tracking) }
	}
}

private final class SpaceHeaderDropBandView: NSView {
	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = true
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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
