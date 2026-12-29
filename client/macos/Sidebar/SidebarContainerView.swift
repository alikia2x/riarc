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
	static let trafficLightHostTopInset: CGFloat = SidebarHeaderView.topPadding
	static let trafficLightHostWidth: CGFloat = 60
	static let trafficLightHostHeight: CGFloat = SidebarHeaderView.toolbarRowHeight
	static let dragStartThreshold: CGFloat = 4.0
	static let floatingSurfaceCornerRadius: CGFloat = 10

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
	let spaceBarView = SpaceBarView()
	let dragPreviewController = DragPreviewPanelController()
	var onDragSessionChanged: ((UUID?, UUID?) -> Void)?
	var onSpaceSwipeActiveChanged: ((Bool) -> Void)?
	private let content: NSHostingView<SidebarView>

	let surface = NSVisualEffectView()
	let shade = NSView()
	private let spaceHeaderDropBandView = SpaceHeaderDropBandView()
	let themeLayer = CAGradientLayer()
	let noiseLayer = CALayer()
	private var activeTheme: SpaceTheme = .default
	private weak var trackingHost: NSView?
	private var tracking: NSTrackingArea?
	private var sidebarHoverTrackingArea: NSTrackingArea?
	private var appResignActiveObserver: NSObjectProtocol?
	private var windowResignKeyObserver: NSObjectProtocol?
	private var windowBecomeKeyObserver: NSObjectProtocol?
	private var pointer = SidebarPointerTracker()
	private struct CachedSwipeBandImage {
		let spaceID: UUID
		let width: Int
		let height: Int
		let scaleHundredths: Int
		let appearanceName: String
		let revision: UInt64
		let image: CGImage
	}

	private var swipeController = InteractiveSpaceSwipeController()
	private let swipeClipLayer = CALayer()
	private let swipeOutgoingLayer = CALayer()
	private let swipeIncomingLayer = CALayer()
	private let swipeContentMaskLayer = CAShapeLayer()
	private var swipeAnimationGeneration: UInt64 = 0
	private var isAnimatingSwipeTransition = false
	private var swipePreviewDirection: SpaceSwipeDirection?
	private(set) var swipePreviewTargetSpaceID: UUID?
	private var swipePreviewIncomingImage: CGImage?
	private var swipeCacheRevision: UInt64 = 0
	private var adjacentSwipeImageCache: [UUID: CachedSwipeBandImage] = [:]
	private var swipeWarmupWorkItem: DispatchWorkItem?
	private var lastShadowPathBounds: NSRect = .zero
	private var lastShadowPathDocked: Bool?
	private var lastAppliedThemeForChrome: SpaceTheme?
	private var lastAppliedDockedForChrome: Bool?
	private var lastAppliedAppearanceNameForChrome: NSAppearance.Name?
	private(set) var liveSwipeTranslationX: CGFloat = 0

	var isSwipeIncomingLayerVisible: Bool {
		!swipeIncomingLayer.isHidden
	}
	private var scrollMonitor: Any?
	private var lastMonitoredScrollTimestamp: TimeInterval?
	private var middleClickMonitor: Any?
	private var lastMonitoredMiddleClickTimestamp: TimeInterval?
	private var dragEventMonitor: Any?
	private var pendingDrag: PendingNativeDrag?
	private var activeNativeDragItemID: UUID?
	private var isActiveNativeDraggingSession = false
	private var dragStyleCancellable: AnyCancellable?
	private var spaceHeaderDropCancellable: AnyCancellable?
	private var presentation = SidebarPresentation()
	private var hideTimer: Timer?
	private var presented = true
	var isPointInAuxiliaryOverlay: ((NSPoint) -> Bool)?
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
		shade.autoresizingMask = [.width, .height]
		surface.autoresizingMask = [.width, .height]
		shade.layer?.cornerRadius = Self.floatingSurfaceCornerRadius
		shade.layer?.cornerCurve = .continuous
		shade.layer?.masksToBounds = true
		let nonAnimatedFrameActions: [String: CAAction] = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		themeLayer.actions = nonAnimatedFrameActions
		noiseLayer.actions = nonAnimatedFrameActions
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
		spaceBarView.bind(model: model)
		addSubview(spaceBarView)
		addSubview(trafficLightHost)

		let nonAnimatedSwipeActions: [String: CAAction] = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull(),
			"transform": NSNull(),
			"contents": NSNull(),
			"hidden": NSNull()
		]
		swipeClipLayer.masksToBounds = true
		swipeClipLayer.isHidden = true
		swipeClipLayer.actions = nonAnimatedSwipeActions
		swipeOutgoingLayer.actions = nonAnimatedSwipeActions
		swipeIncomingLayer.actions = nonAnimatedSwipeActions
		swipeOutgoingLayer.contentsGravity = .resize
		swipeIncomingLayer.contentsGravity = .resize
		swipeClipLayer.addSublayer(swipeOutgoingLayer)
		swipeClipLayer.addSublayer(swipeIncomingLayer)
		layer?.addSublayer(swipeClipLayer)

		model.onSpaceHeaderFrameChanged = { [weak self] _ in
			self?.updateSpaceHeaderDropBand(animated: false)
		}
		model.onWillCommitDrop = { [weak self] itemID in
			self?.prepareForCommittedDrop(itemID: itemID)
		}
		model.onDragCommitted = { [weak self] event in
			self?.handleCommittedDrop(event)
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

		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func update(_ snapshot: SidebarSnapshot) {
		swipeCacheRevision &+= 1
		if adjacentSwipeImageCache.count > 2 {
			adjacentSwipeImageCache.removeAll()
		}
		if model.previewedTheme == nil && activeTheme != snapshot.activeTheme {
			applyTheme(snapshot.activeTheme, animated: snapshot.animated)
		}
		model.update(snapshot)
		spaceBarView.syncFromModel()
		scheduleAdjacentSwipeWarmup()
	}

	func applyTheme(_ theme: SpaceTheme, animated: Bool) {
		activeTheme = theme
		swipeCacheRevision &+= 1
		let targetEffectAppearance = BrowserAppearance.visualEffectAppearance(for: theme)
		if surface.appearance?.name != targetEffectAppearance?.name {
			surface.appearance = targetEffectAppearance
		}
		if content.appearance?.name != targetEffectAppearance?.name {
			content.appearance = targetEffectAppearance
		}
		spaceBarView.updateTheme(theme, effectiveAppearance: targetEffectAppearance ?? effectiveAppearance)
		let backdropTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: animated)
		syncFloatingBorderAndShadow(for: theme)
		lastAppliedThemeForChrome = theme
		lastAppliedDockedForChrome = presentation.effectiveStageDocked
		lastAppliedAppearanceNameForChrome = effectiveAppearance.name
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		swipeCacheRevision &+= 1
		adjacentSwipeImageCache.removeAll()
		updateAppearance()
	}

	private func updateAppearance() {
		// Docked content (pinned sidebar or open Library) reveals the window's shared backdrop;
		// floating content uses translucent within-window glass with the same Space tint.
		let usesDockedSurface = presentation.effectiveStageDocked
		if surface.isHidden != usesDockedSurface { surface.isHidden = usesDockedSurface }
		if shade.isHidden != usesDockedSurface { shade.isHidden = usesDockedSurface }
		let targetEffectAppearance = BrowserAppearance.visualEffectAppearance(for: activeTheme)
		if surface.appearance?.name != targetEffectAppearance?.name {
			surface.appearance = targetEffectAppearance
		}
		if content.appearance?.name != targetEffectAppearance?.name {
			content.appearance = targetEffectAppearance
		}
		spaceBarView.updateTheme(activeTheme, effectiveAppearance: targetEffectAppearance ?? effectiveAppearance)
		let backdropTint = BrowserAppearance.backdropTintColor(for: activeTheme, effectiveAppearance: effectiveAppearance)
		shade.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(activeTheme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(resolved, gradientLayer: themeLayer, noiseLayer: noiseLayer, animated: false)
		syncFloatingBorderAndShadow(for: activeTheme)
		lastAppliedThemeForChrome = activeTheme
		lastAppliedDockedForChrome = usesDockedSurface
		lastAppliedAppearanceNameForChrome = effectiveAppearance.name
	}

	private func syncFloatingBorderAndShadow(for theme: SpaceTheme) {
		let usesDockedSurface = presentation.effectiveStageDocked
		let usesLightInk = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		let colors = BrowserColors(isDark: usesLightInk)
		shade.layer?.borderColor = (usesLightInk
			? NSColor(white: 1.0, alpha: 0.14)
			: NSColor(white: 1.0, alpha: 0.30)).cgColor
		shade.layer?.borderWidth = usesDockedSurface ? 0 : (usesLightInk ? 0.5 : 1.0)
		layer?.borderWidth = 0
		layer?.shadowOpacity = usesDockedSurface ? 0 : colors.floatingShadowOpacity
		trafficLightHost.updateTheme(theme, effectiveAppearance: effectiveAppearance)
		spaceBarView.updateTheme(theme, effectiveAppearance: BrowserAppearance.visualEffectAppearance(for: theme) ?? effectiveAppearance)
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

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let sidebarHoverTrackingArea {
			removeTrackingArea(sidebarHoverTrackingArea)
		}
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		sidebarHoverTrackingArea = area
	}

	func installEdgeTracking(in host: NSView) {
		if let tracking { trackingHost?.removeTrackingArea(tracking) }
		trackingHost = host
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self
		)
		host.addTrackingArea(area)
		tracking = area
	}

	private func installHoverLifecycleObservers(for window: NSWindow) {
		removeHoverLifecycleObservers()
		appResignActiveObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.model.setSidebarHovered(false)
		}
		windowResignKeyObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			if let win = self.window, win.isVisible {
				let pt = win.mouseLocationOutsideOfEventStream
				if !self.isPointInsideSidebarChrome(inWindow: pt) {
					self.model.setSidebarHovered(false)
				}
			} else {
				self.model.setSidebarHovered(false)
			}
		}
		windowBecomeKeyObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didBecomeKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			self?.syncSidebarHoverFromCurrentMouseLocation()
		}
	}

	private func removeHoverLifecycleObservers() {
		if let appResignActiveObserver {
			NotificationCenter.default.removeObserver(appResignActiveObserver)
			self.appResignActiveObserver = nil
		}
		if let windowResignKeyObserver {
			NotificationCenter.default.removeObserver(windowResignKeyObserver)
			self.windowResignKeyObserver = nil
		}
		if let windowBecomeKeyObserver {
			NotificationCenter.default.removeObserver(windowBecomeKeyObserver)
			self.windowBecomeKeyObserver = nil
		}
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			ArcTooltipController.shared.hideImmediately()
			removeHoverLifecycleObservers()
			removeScrollMonitor()
			removeMiddleClickMonitor()
			removeDragEventMonitor()
			cancelLiveSpaceSwipe(resetController: true)
			model.setSidebarHovered(false)
			pendingDrag = nil
			model.setLandingHiddenItemID(nil)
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
		if let window {
			installHoverLifecycleObservers(for: window)
			installScrollMonitor()
			installMiddleClickMonitor()
			installDragEventMonitor()
			syncSidebarHoverFromCurrentMouseLocation()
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

		isActiveNativeDraggingSession = true
		content.layoutSubtreeIfNeeded()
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

	func prepareForCommittedDrop(itemID: UUID) {
		guard activeNativeDragItemID == itemID,
		      dragPreviewController.isVisible,
		      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
			return
		}
		model.setLandingHiddenItemID(itemID)
	}

	func handleCommittedDrop(_ event: SidebarCommittedDropEvent) {
		guard activeNativeDragItemID != nil || dragPreviewController.isVisible else {
			model.setLandingHiddenItemID(nil)
			return
		}

		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		let updatedDescriptor = model.dragPreviewDescriptor(for: event.itemID, isDark: isDark)

		let shouldSyncCursor = isActiveNativeDraggingSession
		isActiveNativeDraggingSession = false
		dragStyleCancellable?.cancel()
		dragStyleCancellable = nil
		pendingDrag = nil
		activeNativeDragItemID = nil
		onDragSessionChanged?(nil, nil)
		layoutDelegate?.sidebarDragInteractionChanged(false)

		guard dragPreviewController.isVisible else {
			model.setLandingHiddenItemID(nil)
			return
		}

		if shouldSyncCursor {
			dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
		}

		content.layoutSubtreeIfNeeded()
		window?.layoutIfNeeded()

		guard let landingTarget = resolveLandingTarget(for: event) else {
			model.setLandingHiddenItemID(nil)
			dragPreviewController.endPreview(committed: true)
			return
		}

		switch landingTarget.mode {
		case .landOnItem(let targetItemID, _, _, _):
			if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
				model.setLandingHiddenItemID(nil)
				dragPreviewController.landPreview(to: landingTarget, updatedDescriptor: updatedDescriptor)
			} else {
				model.setLandingHiddenItemID(targetItemID)
				dragPreviewController.landPreview(
					to: landingTarget,
					updatedDescriptor: updatedDescriptor
				) { [weak self] in
					self?.model.setLandingHiddenItemID(nil)
				}
			}
		case .absorbIntoAnchor:
			model.setLandingHiddenItemID(nil)
			dragPreviewController.landPreview(to: landingTarget, updatedDescriptor: updatedDescriptor)
		}
	}

	struct PostDropSectionMetrics: Equatable {
		let favoritesOriginY: CGFloat
		let spaceHeaderFrame: CGRect?
		let tabListOriginY: CGFloat
		let tabListViewportBottomY: CGFloat
	}

	static func postDropSectionMetrics(
		snapshot: SidebarSnapshot,
		sidebarWidth: CGFloat,
		sidebarHeight: CGFloat
	) -> PostDropSectionMetrics {
		let clampedWidth = max(1, sidebarWidth)
		let favoritesOriginY = SidebarHeaderView.height
		let favoritesHeight: CGFloat
		if snapshot.favorites.isEmpty {
			favoritesHeight = 0
		} else {
			let gridWidth = max(1, clampedWidth - SidebarFavoritesGridView.horizontalPadding * 2)
			favoritesHeight = SidebarFavoritesGridView.gridHeight(
				for: snapshot.favorites.count,
				containerWidth: gridWidth
			) + SidebarFavoritesGridView.bottomPadding
		}
		let spaceHeaderOriginY = favoritesOriginY + favoritesHeight
		let spaceHeaderHeight: CGFloat = snapshot.activeSpace != nil ? SidebarSpaceHeaderView.rowHeight : 0
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let spaceHeaderFrame: CGRect? = snapshot.activeSpace != nil
			? CGRect(x: outerPad, y: spaceHeaderOriginY, width: max(1, clampedWidth - outerPad * 2), height: spaceHeaderHeight)
			: nil
		let tabListOriginY = spaceHeaderOriginY + spaceHeaderHeight + 2
		let tabListViewportBottomY = max(tabListOriginY, sidebarHeight - 36)
		return PostDropSectionMetrics(
			favoritesOriginY: favoritesOriginY,
			spaceHeaderFrame: spaceHeaderFrame,
			tabListOriginY: tabListOriginY,
			tabListViewportBottomY: tabListViewportBottomY
		)
	}

	func resolveLandingTarget(for event: SidebarCommittedDropEvent) -> DragPreviewLandingTarget? {
		guard let window, window.isVisible else { return nil }
		let metrics = Self.postDropSectionMetrics(
			snapshot: model.snapshot,
			sidebarWidth: bounds.width,
			sidebarHeight: bounds.height
		)
		let currentStyle = dragPreviewController.currentStyle

		// 1. Cross-space drop onto an inactive Space switcher icon absorbs into that icon.
		if case .sidebar(.spaceSwitcher(let targetSpaceID)) = event.kind,
		   targetSpaceID != model.snapshot.activeSpaceID {
			if let target = resolveSpaceSwitcherAnchorTarget(
				spaceID: targetSpaceID,
				style: currentStyle
			) {
				return target
			}
		}

		// 2. Drop directly into a collapsed folder absorbs into that folder row.
		if case .sidebar(.intoFolder(let folderID)) = event.kind,
		   let folder = model.node(for: folderID),
		   folder.kind == .folder,
		   folder.isCollapsed {
			if let target = resolveFolderAnchorTarget(
				folderID: folderID,
				metrics: metrics,
				style: dragPreviewController.currentStyle == .folderPill ? .folderPill : .tabPill
			) {
				return target
			}
		}

		// 3. Visible landed item inside the presented sidebar (Favorite, Tab, Folder, or Split segment).
		if presented, let visibleTarget = resolveVisibleItemLandingTarget(for: event.itemID, metrics: metrics) {
			return visibleTarget
		}

		// 4. Item landed in a collapsed ancestor folder (e.g. moved into collapsed subfolder).
		if presented,
		   let collapsedFolderID = model.collapsedAncestorFolderID(for: event.itemID),
		   let target = resolveFolderAnchorTarget(
		   	folderID: collapsedFolderID,
		   	metrics: metrics,
		   	style: currentStyle == .folderPill ? .folderPill : .tabPill
		   ) {
			return target
		}

		// 5. Stage split drop while sidebar is hidden or split row is off-screen.
		if case .stageSplit(let fallbackScreenRect) = event.kind,
		   let stageRect = fallbackScreenRect,
		   stageRect.width > 0,
		   stageRect.height > 0 {
			let pillMetrics = DragPreviewPanelController.metrics(
				for: .splitHalf,
				sidebarWidth: bounds.width,
				favoriteCount: model.favorites.count,
				isDraggedFavorite: false
			)
			let centeredRect = NSRect(
				x: stageRect.midX - pillMetrics.width / 2,
				y: stageRect.midY - pillMetrics.height / 2,
				width: pillMetrics.width,
				height: pillMetrics.height
			)
			return DragPreviewLandingTarget(
				frameInScreen: centeredRect,
				mode: .absorbIntoAnchor(
					style: .splitHalf,
					cornerRadius: pillMetrics.cornerRadius,
					targetScale: 0.86
				)
			)
		}

		// 6. Pinning via Space header when pinned section is collapsed or index 0 is off-screen.
		if presented,
		   case .sidebar(.spaceHeader) = event.kind,
		   let headerRect = metrics.spaceHeaderFrame ?? model.spaceHeaderFrameInSidebar,
		   let screenRect = screenRect(fromSidebarRootRect: headerRect) {
			let style: SidebarDragPreviewStyle = currentStyle == .folderPill ? .folderPill : .tabPill
			return DragPreviewLandingTarget(
				frameInScreen: screenRect,
				mode: .absorbIntoAnchor(
					style: style,
					cornerRadius: SidebarAppearance.rowRadius,
					targetScale: 0.58
				)
			)
		}

		// 7. Item moved into another Space (not visible in active Space).
		if presented,
		   let targetSpaceID = model.snapshot.workspaceItems.first(where: { $0.id == event.itemID })?.spaceID,
		   targetSpaceID != model.snapshot.activeSpaceID,
		   let target = resolveSpaceSwitcherAnchorTarget(spaceID: targetSpaceID, style: currentStyle) {
			return target
		}

		// 8. Item landed in the active Space's tab list, but scrolled off-screen: glide cleanly to the nearest scroll edge.
		if presented,
		   let layout = SidebarTabListView.resolvedItemLayout(
		   	for: event.itemID,
		   	in: model,
		   	sidebarWidth: bounds.width
		   ) {
			let rawTop = metrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY
			let clampedTop: CGFloat
			if rawTop < metrics.tabListOriginY {
				clampedTop = metrics.tabListOriginY + 2
			} else {
				clampedTop = max(
					metrics.tabListOriginY + 2,
					metrics.tabListViewportBottomY - layout.rectInTabListContent.height - 2
				)
			}
			let edgeRect = CGRect(
				x: layout.rectInTabListContent.minX,
				y: clampedTop,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			if let screenRect = screenRect(fromSidebarRootRect: edgeRect) {
				return DragPreviewLandingTarget(
					frameInScreen: screenRect,
					mode: .absorbIntoAnchor(
						style: layout.style,
						cornerRadius: layout.cornerRadius,
						targetScale: 0.74
					)
				)
			}
		}

		// 9. Pinned section collapsed fallback for pinned items.
		if presented,
		   model.snapshot.isPinnedSectionCollapsed,
		   let headerRect = metrics.spaceHeaderFrame ?? model.spaceHeaderFrameInSidebar,
		   let screenRect = screenRect(fromSidebarRootRect: headerRect) {
			let style: SidebarDragPreviewStyle = currentStyle == .folderPill ? .folderPill : .tabPill
			return DragPreviewLandingTarget(
				frameInScreen: screenRect,
				mode: .absorbIntoAnchor(
					style: style,
					cornerRadius: SidebarAppearance.rowRadius,
					targetScale: 0.58
				)
			)
		}

		return nil
	}

	func resolveVisibleItemLandingTarget(
		for itemID: UUID,
		metrics: PostDropSectionMetrics? = nil
	) -> DragPreviewLandingTarget? {
		guard presented, let window, window.isVisible else { return nil }
		let resolvedMetrics = metrics ?? Self.postDropSectionMetrics(
			snapshot: model.snapshot,
			sidebarWidth: bounds.width,
			sidebarHeight: bounds.height
		)

		let isHighlightedActive = model.snapshot.activeItemID == itemID
			&& model.snapshot.commandBarFocusTarget != .newTab

		// Favorites grid (1–4 cols, exact slot calculation immune to spring reflow).
		if let favIndex = model.favorites.firstIndex(where: { $0.id == itemID }) {
			let gridWidth = max(1, bounds.width - SidebarFavoritesGridView.horizontalPadding * 2)
			let slots = SidebarFavoritesGridView.slotFrames(
				count: model.favorites.count,
				containerWidth: gridWidth
			)
			if favIndex < slots.count {
				let slot = slots[favIndex]
				let rectInRoot = CGRect(
					x: SidebarFavoritesGridView.horizontalPadding + slot.minX,
					y: resolvedMetrics.favoritesOriginY + slot.minY,
					width: slot.width,
					height: slot.height
				)
				if let screenRect = screenRect(fromSidebarRootRect: rectInRoot) {
					return DragPreviewLandingTarget(
						frameInScreen: screenRect,
						mode: .landOnItem(
							itemID: itemID,
							style: .favoriteTile,
							cornerRadius: SidebarAppearance.favoriteTileRadius,
							depth: 0
						),
						restingChrome: .favoriteTile(isActive: isHighlightedActive)
					)
				}
			}
		}

		// Pinned & Today list (tab rows, folder rows, split segments).
		if let layout = SidebarTabListView.resolvedItemLayout(
			for: itemID,
			in: model,
			sidebarWidth: bounds.width
		) {
			let rectInRoot = CGRect(
				x: layout.rectInTabListContent.minX,
				y: resolvedMetrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			let isWithinViewport = rectInRoot.midY >= resolvedMetrics.tabListOriginY - 8
				&& rectInRoot.midY <= resolvedMetrics.tabListViewportBottomY + 8
			if isWithinViewport, let screenRect = screenRect(fromSidebarRootRect: rectInRoot) {
				let restingChrome: DragPreviewLandingChrome = {
					switch layout.style {
					case .folderPill:
						return .transparentRow
					case .tabPill, .splitHalf:
						return isHighlightedActive ? .activeTabRow : .transparentRow
					case .favoriteTile:
						return .favoriteTile(isActive: isHighlightedActive)
					}
				}()
				return DragPreviewLandingTarget(
					frameInScreen: screenRect,
					mode: .landOnItem(
						itemID: itemID,
						style: layout.style,
						cornerRadius: layout.cornerRadius,
						depth: layout.depth
					),
					restingChrome: restingChrome
				)
			}
		}

		return nil
	}

	private func resolveFolderAnchorTarget(
		folderID: UUID,
		metrics: PostDropSectionMetrics,
		style: SidebarDragPreviewStyle
	) -> DragPreviewLandingTarget? {
		guard presented else { return nil }
		let rectInRoot: CGRect?
		if let layout = SidebarTabListView.resolvedItemLayout(
			for: folderID,
			in: model,
			sidebarWidth: bounds.width
		) {
			let candidate = CGRect(
				x: layout.rectInTabListContent.minX,
				y: metrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			if candidate.midY >= metrics.tabListOriginY - 8 && candidate.midY <= metrics.tabListViewportBottomY + 8 {
				rectInRoot = candidate
			} else {
				rectInRoot = nil
			}
		} else {
			rectInRoot = model.folderRowFramesInSidebar[folderID]
		}
		guard let rectInRoot, let screenRect = screenRect(fromSidebarRootRect: rectInRoot) else {
			return nil
		}
		return DragPreviewLandingTarget(
			frameInScreen: screenRect,
			mode: .absorbIntoAnchor(
				style: style,
				cornerRadius: SidebarAppearance.rowRadius,
				targetScale: 0.58
			)
		)
	}

	private func resolveSpaceSwitcherAnchorTarget(
		spaceID: UUID,
		style: SidebarDragPreviewStyle
	) -> DragPreviewLandingTarget? {
		guard presented else { return nil }
		let rawRect = model.spaceSwitcherButtonFramesInSidebar[spaceID]
			?? CGRect(x: max(12, bounds.midX - 12), y: max(0, bounds.height - 30), width: 24, height: 24)
		let minVisibleX: CGFloat = 38
		let maxVisibleX: CGFloat = max(minVisibleX, bounds.width - 38 - rawRect.width)
		let clampedRect = CGRect(
			x: min(maxVisibleX, max(minVisibleX, rawRect.minX)),
			y: rawRect.minY,
			width: rawRect.width,
			height: rawRect.height
		)
		guard let screenRect = screenRect(fromSidebarRootRect: clampedRect) else { return nil }
		return DragPreviewLandingTarget(
			frameInScreen: screenRect,
			mode: .absorbIntoAnchor(
				style: style,
				cornerRadius: 7,
				targetScale: style == .favoriteTile ? 0.36 : 0.28
			)
		)
	}

	func screenRect(fromSidebarRootRect rect: CGRect) -> NSRect? {
		guard let window, rect.width > 0, rect.height > 0 else { return nil }
		let localRect = NSRect(
			x: rect.minX,
			y: bounds.height - rect.maxY,
			width: rect.width,
			height: rect.height
		)
		let inWindow = convert(localRect, to: nil)
		return window.convertToScreen(inWindow)
	}

	func completeNativeDragSession(committed: Bool, hideImmediately: Bool = false) {
		isActiveNativeDraggingSession = false
		if hideImmediately {
			dragStyleCancellable?.cancel()
			dragStyleCancellable = nil
			pendingDrag = nil
			activeNativeDragItemID = nil
			onDragSessionChanged?(nil, nil)
			layoutDelegate?.sidebarDragInteractionChanged(false)
			model.setLandingHiddenItemID(nil)
			dragPreviewController.hideImmediately()
			model.finishDrag()
			return
		}

		// Idempotent guard: if landing already started on drop commit, AppKit's late
		// draggingSession(_:endedAt:) teardown must not disturb or restart the flight.
		guard let draggedItemID = activeNativeDragItemID else {
			if model.hasActiveDrag {
				model.finishDrag()
			}
			return
		}

		let sourceVisibleInActiveSpace = !committed && model.isDraggedSourceVisibleInActiveSpace
		dragStyleCancellable?.cancel()
		dragStyleCancellable = nil
		pendingDrag = nil
		activeNativeDragItemID = nil
		onDragSessionChanged?(nil, nil)
		layoutDelegate?.sidebarDragInteractionChanged(false)
		model.finishDrag()

		if committed {
			model.setLandingHiddenItemID(nil)
			dragPreviewController.endPreview(committed: true)
			return
		}

		if sourceVisibleInActiveSpace,
		   let snapBackTarget = resolveVisibleItemLandingTarget(for: draggedItemID) {
			if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
				model.setLandingHiddenItemID(nil)
				dragPreviewController.landPreview(to: snapBackTarget)
			} else {
				model.setLandingHiddenItemID(draggedItemID)
				dragPreviewController.landPreview(to: snapBackTarget) { [weak self] in
					self?.model.setLandingHiddenItemID(nil)
				}
			}
			return
		}

		model.setLandingHiddenItemID(nil)
		dragPreviewController.endPreview(
			committed: false,
			fadeInPlaceOnCancel: !sourceVisibleInActiveSpace
		)
	}

	func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
		context == .withinApplication ? .move : []
	}

	func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
		guard activeNativeDragItemID != nil else { return }
		dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
	}

	func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
		guard activeNativeDragItemID != nil else { return }
		dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
	}

	func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
		let committed = !operation.isEmpty || model.lastDragDidCommit
		if !committed && activeNativeDragItemID != nil && dragPreviewController.isVisible {
			dragPreviewController.updateCursorPosition(NSEvent.mouseLocation)
		}
		completeNativeDragSession(committed: committed)
	}

	private func findDragSourceTarget(at locationInWindow: NSPoint, in view: NSView) -> SidebarMiddleClickTargetView? {
		guard !view.isHidden else { return nil }
		for subview in view.subviews.reversed() {
			if let found = findDragSourceTarget(at: locationInWindow, in: subview) {
				return found
			}
		}
		if let target = view as? SidebarMiddleClickTargetView, target.isDraggable, target.isLiveSidebarItem {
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
			if self.isPointInAuxiliaryOverlay?(event.locationInWindow) == true {
				return event
			}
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

	var isHorizontalSpaceSwipeActive: Bool {
		swipeController.isTrackingHorizontal || isAnimatingSwipeTransition
	}

	@discardableResult
	func processScrollSwipe(_ event: NSEvent) -> Bool {
		processScrollSwipe(
			deltaX: event.scrollingDeltaX,
			deltaY: event.scrollingDeltaY,
			phase: event.phase,
			momentumPhase: event.momentumPhase,
			timestamp: event.timestamp,
			hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas
		)
	}

	@discardableResult
	func processScrollSwipe(
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase = [],
		timestamp: TimeInterval,
		hasPreciseScrollingDeltas: Bool = true
	) -> Bool {
		guard !model.isLibraryPresented,
		      !model.isCreatingSpace,
		      !model.hasActiveDrag,
		      hasPreciseScrollingDeltas else {
			if isHorizontalSpaceSwipeActive {
				cancelLiveSpaceSwipe(resetController: true)
			}
			return false
		}

		let spaces = model.snapshot.spaces
		guard spaces.count > 1 else {
			if isHorizontalSpaceSwipeActive {
				cancelLiveSpaceSwipe(resetController: true)
			}
			return false
		}

		let currentIndex = model.snapshot.activeSpaceID.flatMap { activeID in
			spaces.firstIndex(where: { $0.id == activeID })
		} ?? 0
		let canSwipePrevious = currentIndex > 0
		let canSwipeNext = currentIndex + 1 < spaces.count
		let viewportWidth = max(1, bounds.width)

		let output = swipeController.process(
			deltaX: deltaX,
			deltaY: deltaY,
			phase: phase,
			momentumPhase: momentumPhase,
			timestamp: timestamp,
			viewportWidth: viewportWidth,
			canSwipePrevious: canSwipePrevious,
			canSwipeNext: canSwipeNext
		)

		switch output {
		case .ignored:
			return false
		case .consumedIdle:
			return true
		case .tracking(let offsetX):
			applyLiveSwipeTracking(offsetX: offsetX)
			return true
		case .snapBack(let fromOffsetX, let velocityX):
			animateSwipeSnapBack(fromOffsetX: fromOffsetX, velocityX: velocityX)
			return true
		case .commit(let direction, let fromOffsetX, let velocityX):
			let targetIndex = (direction == .next) ? (currentIndex + 1) : (currentIndex - 1)
			guard spaces.indices.contains(targetIndex) else {
				animateSwipeSnapBack(fromOffsetX: fromOffsetX, velocityX: velocityX)
				return true
			}
			commitLiveSwipe(
				toSpaceID: spaces[targetIndex].id,
				direction: direction,
				fromOffsetX: fromOffsetX,
				velocityX: velocityX
			)
			return true
		}
	}

	private func swipeViewportBandRect(includingFavorites: Bool = true) -> NSRect {
		let miniPlayerReserve: CGFloat = (model.miniPlayerItem != nil) ? SidebarMiniPlayerView.restingSlotHeight : 0
		let bottom = SidebarSpaceSwitcherView.height + miniPlayerReserve
		let favoritesReserve: CGFloat
		if !includingFavorites && !model.favorites.isEmpty {
			let contentWidth = max(1, bounds.width - SidebarFavoritesGridView.horizontalPadding * 2)
			favoritesReserve = SidebarFavoritesGridView.gridHeight(
				for: model.favorites.count,
				containerWidth: contentWidth
			) + SidebarFavoritesGridView.bottomPadding
		} else {
			favoritesReserve = 0
		}
		let top = max(bottom, bounds.height - SidebarHeaderView.height - favoritesReserve)
		return NSRect(x: 0, y: bottom, width: bounds.width, height: max(0, top - bottom))
	}

	private func shouldIncludeFavoritesInSwipeBand(for targetSpace: SidebarSpaceItem?) -> Bool {
		guard let targetSpace,
		      let currentProfileID = model.snapshot.activeProfile?.id ?? model.snapshot.activeSpace?.profileID else {
			return true
		}
		return targetSpace.profileID != currentProfileID
	}

	private func scheduleAdjacentSwipeWarmup() {
		swipeWarmupWorkItem?.cancel()
		guard window?.isVisible == true,
		      NSApp?.activationPolicy() != .prohibited,
		      !model.isLibraryPresented,
		      !model.isCreatingSpace,
		      model.snapshot.spaces.count > 1,
		      bounds.width > 1,
		      bounds.height > 1 else {
			return
		}
		let revision = swipeCacheRevision
		let item = DispatchWorkItem { [weak self] in
			guard let self,
			      self.swipeCacheRevision == revision,
			      !self.isHorizontalSpaceSwipeActive,
			      self.window?.isVisible == true,
			      self.presented else {
				return
			}
			for direction in [SpaceSwipeDirection.next, SpaceSwipeDirection.previous] {
				if let space = self.adjacentSpace(for: direction) {
					_ = self.captureAdjacentSpaceBandImage(for: space)
				}
			}
		}
		swipeWarmupWorkItem = item
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
	}

	private var allowsLiveSwipeLayerAnimation: Bool {
		let band = swipeViewportBandRect()
		return window?.isVisible == true
			&& NSApp?.activationPolicy() != .prohibited
			&& !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
			&& band.width > 1
			&& band.height > 1
	}

	private func captureViewportBandImage(band: NSRect? = nil) -> CGImage? {
		let resolvedBand = band ?? swipeViewportBandRect()
		guard resolvedBand.width > 1, resolvedBand.height > 1 else { return nil }
		if content.needsLayout {
			content.layoutSubtreeIfNeeded()
		}
		guard let rep = content.bitmapImageRepForCachingDisplay(in: resolvedBand) else { return nil }
		content.cacheDisplay(in: resolvedBand, to: rep)
		return rep.cgImage
	}

	private func applyContentViewportMask(hidingBand band: NSRect) {
		guard let contentLayer = content.layer else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		swipeContentMaskLayer.frame = contentLayer.bounds
		let path = CGMutablePath()
		// Keep bottom Space switcher and top header visible while Space body glides.
		if band.minY > 0 {
			path.addRect(CGRect(x: 0, y: 0, width: contentLayer.bounds.width, height: band.minY))
		}
		if contentLayer.bounds.height > band.maxY {
			path.addRect(CGRect(
				x: 0,
				y: band.maxY,
				width: contentLayer.bounds.width,
				height: contentLayer.bounds.height - band.maxY
			))
		}
		swipeContentMaskLayer.path = path
		swipeContentMaskLayer.fillColor = NSColor.black.cgColor
		if contentLayer.mask !== swipeContentMaskLayer {
			contentLayer.mask = swipeContentMaskLayer
		}
		CATransaction.commit()
	}

	private func adjacentSpace(for direction: SpaceSwipeDirection) -> SidebarSpaceItem? {
		let spaces = model.snapshot.spaces
		guard spaces.count > 1 else { return nil }
		let currentIndex = model.snapshot.activeSpaceID.flatMap { activeID in
			spaces.firstIndex(where: { $0.id == activeID })
		} ?? 0
		let targetIndex = (direction == .next) ? (currentIndex + 1) : (currentIndex - 1)
		guard spaces.indices.contains(targetIndex) else { return nil }
		return spaces[targetIndex]
	}

	private func buildAdjacentSpaceTreeNodes(
		for targetSpace: SidebarSpaceItem,
		section: SidebarSection
	) -> [SidebarTreeNode] {
		let sectionItems = model.snapshot.workspaceItems
			.filter {
				$0.profileID == targetSpace.profileID
					&& $0.spaceID == targetSpace.id
					&& $0.section == section
			}
			.sorted(by: WorkspaceSessionState.sortComparator)
		let childrenByParent = Dictionary(grouping: sectionItems, by: \.parentFolderID)
		var visited: Set<UUID> = []

		func buildNodes(parentID: UUID?, depth: Int) -> [SidebarTreeNode] {
			guard let children = childrenByParent[parentID] else { return [] }
			var result: [SidebarTreeNode] = []
			for item in children {
				guard visited.insert(item.id).inserted else { continue }
				let childNodes = item.kind == .folder ? buildNodes(parentID: item.id, depth: depth + 1) : []
				let urlForIcon = item.effectiveURL ?? item.anchorURL ?? ""
				let favicon = (item.kind == .tab && !urlForIcon.isEmpty) ? model.cachedFavicon(forURL: urlForIcon) : nil
				result.append(
					SidebarTreeNode(
						id: item.id,
						kind: item.kind,
						title: item.displayTitle,
						customTitle: item.customTitle,
						urlString: item.effectiveURL,
						anchorURL: item.anchorURL,
						favicon: favicon,
						iconName: item.iconName,
						colorTintHex: item.colorTintHex,
						isCollapsed: item.isCollapsed,
						isLive: false,
						isAwayFromAnchor: item.isAwayFromAnchor,
						isSleeping: item.kind == .tab && item.isSleeping,
						isAudible: false,
						isMuted: item.isMuted,
						recoveryState: .healthy,
						depth: depth,
						section: section,
						splitGroupID: item.splitGroupID,
						splitOrder: item.splitOrder,
						createdAt: item.createdAt,
						lastActiveAt: item.lastActiveAt,
						children: childNodes
					)
				)
			}
			return result
		}

		return buildNodes(parentID: nil, depth: 0)
	}

	private func buildAdjacentSpaceSnapshot(for targetSpace: SidebarSpaceItem) -> SidebarSnapshot {
		let previewData: SpaceCardPreviewData? = (model.delegate is SidebarSpacesDataProvider)
			? model.spaceCardPreviews().first(where: { $0.space.id == targetSpace.id })
			: nil
		let favorites: [SidebarFavoriteItem]
		if targetSpace.profileID == model.snapshot.activeProfile?.id {
			favorites = model.snapshot.favorites
		} else {
			favorites = model.snapshot.workspaceItems
				.filter {
					$0.profileID == targetSpace.profileID
						&& $0.section == .favorite
						&& $0.spaceID == nil
						&& $0.parentFolderID == nil
						&& $0.kind == .tab
				}
				.sorted(by: WorkspaceSessionState.sortComparator)
				.map { item in
					let urlForIcon = item.effectiveURL ?? item.anchorURL ?? ""
					let favicon = urlForIcon.isEmpty ? nil : model.cachedFavicon(forURL: urlForIcon)
					return SidebarFavoriteItem(
						id: item.id,
						title: item.displayTitle,
						urlString: item.effectiveURL ?? "",
						anchorURL: item.anchorURL,
						favicon: favicon,
						iconName: item.iconName,
						isLive: false,
						isAwayFromAnchor: item.isAwayFromAnchor,
						isUnread: item.isUnread,
						badgeText: item.badgeText,
						isSleeping: item.isSleeping,
						isAudible: false,
						isMuted: item.isMuted,
						recoveryState: .healthy
					)
				}
		}

		let pinnedNodes = previewData?.pinnedNodes ?? buildAdjacentSpaceTreeNodes(for: targetSpace, section: .pinned)
		let todayNodes = previewData?.todayNodes ?? buildAdjacentSpaceTreeNodes(for: targetSpace, section: .today)
		let targetProfile = model.snapshot.profiles.first(where: { $0.id == targetSpace.profileID })
		let targetSpaceRecord = SpaceRecord(
			id: targetSpace.id,
			profileID: targetSpace.profileID,
			name: targetSpace.name,
			iconName: targetSpace.iconName,
			theme: targetSpace.theme,
			sortOrder: 0
		)
		var snapshot = model.snapshot
		snapshot.activeItemID = previewData?.activeItemID
		snapshot.activeSelectedItemIDs = previewData?.activeItemID.map { [$0] } ?? []
		snapshot.activeSpace = targetSpaceRecord
		snapshot.activeProfile = targetProfile ?? snapshot.activeProfile
		snapshot.activeSpaceID = targetSpace.id
		snapshot.activeTheme = targetSpace.theme
		snapshot.favorites = favorites
		snapshot.pinnedNodes = pinnedNodes
		snapshot.todayNodes = todayNodes
		snapshot.animated = false
		return snapshot
	}

	func captureAdjacentSpaceBandImage(for targetSpace: SidebarSpaceItem) -> CGImage? {
		let includeFavorites = shouldIncludeFavoritesInSwipeBand(for: targetSpace)
		let band = swipeViewportBandRect(includingFavorites: includeFavorites)
		guard band.width > 1, band.height > 1 else { return nil }
		let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
		let scaleHundredths = Int((scale * 100).rounded())
		let widthKey = Int(ceil(band.width))
		let heightKey = Int(ceil(band.height))
		let appearanceName = effectiveAppearance.name.rawValue
		if let cached = adjacentSwipeImageCache[targetSpace.id],
		   cached.width == widthKey,
		   cached.height == heightKey,
		   cached.scaleHundredths == scaleHundredths,
		   cached.appearanceName == appearanceName,
		   cached.revision == swipeCacheRevision {
			return cached.image
		}

		let previewModel = SidebarViewModel(frozenSnapshot: buildAdjacentSpaceSnapshot(for: targetSpace))
		previewModel.delegate = actionDelegate
		let previewView = VStack(spacing: 0) {
			if includeFavorites {
				FavoritesCollectionViewHost(model: previewModel, availableWidth: band.width)
			}
			SpaceHeaderViewHost(model: previewModel, isOutgoingTransition: true)
			SidebarTabListView(model: previewModel)
				.padding(.top, 2)
		}
		.frame(width: band.width, height: band.height, alignment: .top)
		.clipped()

		let hosting = NSHostingView(rootView: previewView)
		hosting.frame = NSRect(origin: .zero, size: band.size)
		hosting.appearance = BrowserAppearance.visualEffectAppearance(for: targetSpace.theme)
			?? content.appearance
			?? effectiveAppearance
		if #available(macOS 13.0, *) { hosting.sizingOptions = [] }
		if #available(macOS 13.3, *) { hosting.safeAreaRegions = [] }
		hosting.layoutSubtreeIfNeeded()

		let pixelWidth = max(1, Int(ceil(band.width * scale)))
		let pixelHeight = max(1, Int(ceil(band.height * scale)))
		let bitmapRep: NSBitmapImageRep?
		if let scaledRep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: pixelWidth,
			pixelsHigh: pixelHeight,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		) {
			scaledRep.size = hosting.bounds.size
			bitmapRep = scaledRep
		} else {
			bitmapRep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds)
		}
		guard let rep = bitmapRep else { return nil }
		hosting.cacheDisplay(in: hosting.bounds, to: rep)
		guard let image = rep.cgImage else { return nil }

		if adjacentSwipeImageCache.count >= 2 && adjacentSwipeImageCache[targetSpace.id] == nil {
			adjacentSwipeImageCache.removeAll(keepingCapacity: true)
		}
		adjacentSwipeImageCache[targetSpace.id] = CachedSwipeBandImage(
			spaceID: targetSpace.id,
			width: widthKey,
			height: heightKey,
			scaleHundredths: scaleHundredths,
			appearanceName: appearanceName,
			revision: swipeCacheRevision,
			image: image
		)
		return image
	}

	private func applyLiveSwipeTracking(offsetX: CGFloat) {
		if isAnimatingSwipeTransition {
			swipeAnimationGeneration &+= 1
			isAnimatingSwipeTransition = false
			swipeOutgoingLayer.removeAllAnimations()
			swipeIncomingLayer.removeAllAnimations()
		}
		liveSwipeTranslationX = offsetX
		onSpaceSwipeActiveChanged?(true)

		let direction: SpaceSwipeDirection? = (offsetX < 0) ? .next : (offsetX > 0 ? .previous : nil)
		let targetSpace = direction.flatMap { adjacentSpace(for: $0) }
		let directionChanged = (direction != swipePreviewDirection) || (targetSpace?.id != swipePreviewTargetSpaceID)
		if directionChanged {
			swipePreviewDirection = direction
			swipePreviewTargetSpaceID = targetSpace?.id
			swipePreviewIncomingImage = nil
		}

		guard allowsLiveSwipeLayerAnimation else { return }
		let includeFavorites = shouldIncludeFavoritesInSwipeBand(for: targetSpace)
		let band = swipeViewportBandRect(includingFavorites: includeFavorites)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if swipeClipLayer.isHidden || (directionChanged && swipeClipLayer.frame != band) {
			swipeClipLayer.frame = band
			swipeOutgoingLayer.frame = CGRect(origin: .zero, size: band.size)
			swipeOutgoingLayer.contentsScale = window?.backingScaleFactor ?? 2.0
			swipeOutgoingLayer.contents = captureViewportBandImage(band: band)
			applyContentViewportMask(hidingBand: band)
			swipeClipLayer.isHidden = false
		}
		swipeOutgoingLayer.transform = CATransform3DMakeTranslation(offsetX, 0, 0)

		if let direction, let targetSpace {
			if swipePreviewIncomingImage == nil {
				swipePreviewIncomingImage = captureAdjacentSpaceBandImage(for: targetSpace)
				swipeIncomingLayer.frame = CGRect(origin: .zero, size: band.size)
				swipeIncomingLayer.contentsScale = window?.backingScaleFactor ?? 2.0
				swipeIncomingLayer.contents = swipePreviewIncomingImage
			}
			let incomingOffsetX = offsetX + ((direction == .next) ? band.width : -band.width)
			swipeIncomingLayer.transform = CATransform3DMakeTranslation(incomingOffsetX, 0, 0)
			swipeIncomingLayer.isHidden = (swipePreviewIncomingImage == nil)
		} else {
			swipeIncomingLayer.isHidden = true
			swipeIncomingLayer.contents = nil
		}
		CATransaction.commit()
	}

	private func animateSwipeSnapBack(fromOffsetX: CGFloat, velocityX: CGFloat) {
		guard allowsLiveSwipeLayerAnimation, !swipeClipLayer.isHidden else {
			cancelLiveSpaceSwipe(resetController: false)
			return
		}
		swipeAnimationGeneration &+= 1
		let generation = swipeAnimationGeneration
		isAnimatingSwipeTransition = true
		liveSwipeTranslationX = 0

		let bandWidth = max(1, swipeClipLayer.frame.width > 1 ? swipeClipLayer.frame.width : swipeViewportBandRect().width)
		let outgoingSpring = SidebarSpaceSlideViewport.snapSpringAnimation(
			from: fromOffsetX,
			to: 0,
			initialVelocityPointsPerSecond: velocityX
		)
		let animateIncoming = !swipeIncomingLayer.isHidden && swipePreviewDirection != nil
		let incomingTargetX: CGFloat = (swipePreviewDirection == .next) ? bandWidth : -bandWidth
		let incomingStartX: CGFloat = fromOffsetX + incomingTargetX
		let incomingSpring = animateIncoming
			? SidebarSpaceSlideViewport.snapSpringAnimation(
				from: incomingStartX,
				to: incomingTargetX,
				initialVelocityPointsPerSecond: velocityX
			)
			: nil

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.swipeAnimationGeneration == generation else { return }
			self.finishLiveSwipeVisualCleanup()
		}
		CATransaction.setDisableActions(true)
		swipeOutgoingLayer.transform = CATransform3DIdentity
		if let incomingTarget = animateIncoming ? CATransform3DMakeTranslation(incomingTargetX, 0, 0) : nil {
			swipeIncomingLayer.transform = incomingTarget
		}
		CATransaction.setDisableActions(false)
		swipeOutgoingLayer.add(outgoingSpring, forKey: "spaceSwipeSnapBack")
		if let incomingSpring {
			swipeIncomingLayer.add(incomingSpring, forKey: "spaceSwipeIncomingSnapBack")
		}
		CATransaction.commit()
	}

	private func commitLiveSwipe(
		toSpaceID targetSpaceID: UUID,
		direction: SpaceSwipeDirection,
		fromOffsetX: CGFloat,
		velocityX: CGFloat
	) {
		let shouldAnimate = allowsLiveSwipeLayerAnimation && !swipeClipLayer.isHidden
		let band = swipeClipLayer.frame.width > 1 ? swipeClipLayer.frame : swipeViewportBandRect()
		let width = max(1, band.width)
		let cachedIncomingImage = (swipePreviewTargetSpaceID == targetSpaceID) ? swipePreviewIncomingImage : nil

		// Synchronize Space switch through SidebarActionDelegate.
		model.selectSpace(targetSpaceID)

		guard shouldAnimate else {
			cancelLiveSpaceSwipe(resetController: false)
			return
		}

		// Cancel SwiftUI's secondary from-0 slide so the incoming Space glides seamlessly
		// from the finger's exact release position with zero visual jump or double-slide.
		model.clearActiveSpaceSlide()
		let incomingImage: CGImage?
		if let cachedIncomingImage {
			incomingImage = cachedIncomingImage
		} else {
			content.layer?.mask = nil
			content.layoutSubtreeIfNeeded()
			incomingImage = captureViewportBandImage(band: band)
			applyContentViewportMask(hidingBand: band)
		}

		swipeAnimationGeneration &+= 1
		let generation = swipeAnimationGeneration
		isAnimatingSwipeTransition = true
		liveSwipeTranslationX = 0

		let outgoingTargetX: CGFloat = (direction == .next) ? -width : width
		let incomingStartX: CGFloat = fromOffsetX + ((direction == .next) ? width : -width)

		let outgoingSpring = SidebarSpaceSlideViewport.snapSpringAnimation(
			from: fromOffsetX,
			to: outgoingTargetX,
			initialVelocityPointsPerSecond: velocityX
		)
		let incomingSpring = SidebarSpaceSlideViewport.snapSpringAnimation(
			from: incomingStartX,
			to: 0,
			initialVelocityPointsPerSecond: velocityX
		)

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.swipeAnimationGeneration == generation else { return }
			self.finishLiveSwipeVisualCleanup()
		}
		CATransaction.setDisableActions(true)
		swipeIncomingLayer.frame = CGRect(origin: .zero, size: band.size)
		swipeIncomingLayer.contentsScale = window?.backingScaleFactor ?? 2.0
		swipeIncomingLayer.contents = incomingImage
		swipeIncomingLayer.isHidden = false
		swipeOutgoingLayer.transform = CATransform3DMakeTranslation(outgoingTargetX, 0, 0)
		swipeIncomingLayer.transform = CATransform3DIdentity
		CATransaction.setDisableActions(false)
		swipeOutgoingLayer.add(outgoingSpring, forKey: "spaceSwipeCommitOutgoing")
		swipeIncomingLayer.add(incomingSpring, forKey: "spaceSwipeCommitIncoming")
		CATransaction.commit()
	}

	private func finishLiveSwipeVisualCleanup() {
		let wasActive = isAnimatingSwipeTransition || abs(liveSwipeTranslationX) > 0.01 || !swipeClipLayer.isHidden
		isAnimatingSwipeTransition = false
		liveSwipeTranslationX = 0
		swipePreviewDirection = nil
		swipePreviewTargetSpaceID = nil
		swipePreviewIncomingImage = nil
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		swipeOutgoingLayer.removeAllAnimations()
		swipeIncomingLayer.removeAllAnimations()
		swipeOutgoingLayer.transform = CATransform3DIdentity
		swipeIncomingLayer.transform = CATransform3DIdentity
		swipeOutgoingLayer.contents = nil
		swipeIncomingLayer.contents = nil
		swipeIncomingLayer.isHidden = true
		swipeClipLayer.isHidden = true
		content.layer?.mask = nil
		CATransaction.commit()
		if wasActive {
			onSpaceSwipeActiveChanged?(false)
		}
	}

	func cancelLiveSpaceSwipe(resetController: Bool = true) {
		swipeAnimationGeneration &+= 1
		if resetController {
			swipeController.reset()
		}
		finishLiveSwipeVisualCleanup()
	}

	private func updateSidebarShadowPathIfNeeded() {
		let docked = presentation.effectiveStageDocked
		if lastShadowPathDocked == docked && lastShadowPathBounds == bounds {
			return
		}
		lastShadowPathDocked = docked
		lastShadowPathBounds = bounds
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer?.shadowPath = docked
			? nil
			: CGPath(
				roundedRect: bounds,
				cornerWidth: Self.floatingSurfaceCornerRadius,
				cornerHeight: Self.floatingSurfaceCornerRadius,
				transform: nil
			)
		CATransaction.commit()
	}

	override func layout() {
		super.layout()
		if surface.frame != bounds { surface.frame = bounds }
		if shade.frame != bounds { shade.frame = bounds }
		let shadeBounds = shade.bounds
		if themeLayer.frame != shadeBounds || noiseLayer.frame != shadeBounds {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			if themeLayer.frame != shadeBounds { themeLayer.frame = shadeBounds }
			if noiseLayer.frame != shadeBounds { noiseLayer.frame = shadeBounds }
			CATransaction.commit()
		}
		updateSidebarShadowPathIfNeeded()
		if content.frame != bounds { content.frame = bounds }
		let spaceBarFrame = NSRect(x: 0, y: 0, width: bounds.width, height: SpaceBarView.height)
		if spaceBarView.frame != spaceBarFrame {
			spaceBarView.frame = spaceBarFrame
		}
		spaceBarView.layoutSubtreeIfNeeded()
		layoutSpaceHeaderDropBand()
		let trafficLightFrame = NSRect(
			x: Self.trafficLightHostOriginX,
			y: bounds.height - Self.trafficLightHostTopInset - Self.trafficLightHostHeight,
			width: Self.trafficLightHostWidth,
			height: Self.trafficLightHostHeight
		)
		if trafficLightHost.frame != trafficLightFrame {
			trafficLightHost.frame = trafficLightFrame
		}
	}

	func apply(_ state: SidebarPresentation, animated: Bool, driveDockingSlideExternally: Bool = false) {
		let floatingTransition = !presentation.effectiveStageDocked && !state.effectiveStageDocked
		let closedLibrary = presentation.libraryPresented && !state.libraryPresented
		if presentation.pinned != state.pinned {
			pointer.reset()
			pointerInsideSidebar = nil
			lastPointerLocationInHost = nil
		}
		let surfaceModeChanged = presentation.effectiveStageDocked != state.effectiveStageDocked
		let appearanceChanged = lastAppliedDockedForChrome != state.effectiveStageDocked
			|| lastAppliedThemeForChrome != activeTheme
			|| lastAppliedAppearanceNameForChrome != effectiveAppearance.name
		presentation = state
		if closedLibrary, let lastPoint = lastPointerLocationInHost {
			let targetMaxX = state.width + (state.effectiveStageDocked ? 0 : ArcLayoutContainerView.floatingSidebarInset)
			pointerInsideSidebar = lastPoint.x <= targetMaxX + 16
		}
		if model.isSidebarPinned != state.pinned {
			model.isSidebarPinned = state.pinned
		}
		if surfaceModeChanged || appearanceChanged {
			if state.effectiveStageDocked {
				layer?.cornerRadius = 0
				layer?.borderWidth = 0
				layer?.shadowOpacity = 0
			} else {
				layer?.cornerRadius = Self.floatingSurfaceCornerRadius
				layer?.cornerCurve = .continuous
				layer?.borderWidth = 0
				layer?.shadowColor = NSColor.black.cgColor
				layer?.shadowRadius = 18
				layer?.shadowOffset = CGSize(width: 4, height: -2)
			}
			updateSidebarShadowPathIfNeeded()
			updateAppearance()
			if surfaceModeChanged {
				needsLayout = true
			}
			layoutSpaceHeaderDropBand()
		} else {
			updateSidebarShadowPathIfNeeded()
		}

		if presented != state.visible {
			presented = state.visible
			trafficLightHost.setSidebarPresented(presented)
			if driveDockingSlideExternally {
				layer?.removeAnimation(forKey: "sidebarSlide")
			} else {
				slide(animated: animated, floating: floatingTransition)
			}
			if presented {
				syncSidebarHoverFromCurrentMouseLocation()
			} else {
				model.setSidebarHovered(false)
			}
		} else {
			trafficLightHost.setSidebarPresented(presented)
		}
		if state.pinned || state.interacting || state.editingInlineURLBar || state.libraryPresented || !state.hasActiveTab || !state.visible {
			hideTimer?.invalidate()
			hideTimer = nil
		}
	}

	func setDockingTranslationX(_ translationX: CGFloat) {
		guard let layer else { return }
		layer.removeAnimation(forKey: "sidebarSlide")
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.setValue(translationX, forKeyPath: "transform.translation.x")
		CATransaction.commit()
	}

	func finalizeDockingSlide() {
		guard let layer else { return }
		let target: CGFloat = presented ? 0 : -bounds.width - 16
		layer.removeAnimation(forKey: "sidebarSlide")
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.setValue(target, forKeyPath: "transform.translation.x")
		CATransaction.commit()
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

	static func floatingSidebarSlideSpringAnimation(from: CGFloat, to: CGFloat) -> CASpringAnimation {
		let spring = CASpringAnimation(keyPath: "transform.translation.x")
		spring.mass = 1.0
		spring.stiffness = 2400.0
		spring.damping = 2.0 * sqrt(spring.mass * spring.stiffness)
		spring.fromValue = from
		spring.toValue = to
		spring.duration = spring.settlingDuration
		return spring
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
				slide = Self.floatingSidebarSlideSpringAnimation(from: from, to: target)
			} else {
				slide = CABasicAnimation(keyPath: "transform.translation.x")
				slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
				slide.duration = 0.28
				slide.fromValue = from
				slide.toValue = target
			}
			layer.add(slide, forKey: "sidebarSlide")
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard presented else { return nil }
		return super.hitTest(point)
	}

	func isPointInsideSidebarChrome(inWindow locationInWindow: NSPoint) -> Bool {
		guard presented, !isHidden else { return false }
		if isPointInAuxiliaryOverlay?(locationInWindow) == true {
			return true
		}
		let localPoint = convert(locationInWindow, from: nil)
		return bounds.contains(localPoint)
	}

	func updateSidebarHover(locationInWindow: NSPoint?) {
		guard let locationInWindow else {
			model.setSidebarHovered(false)
			return
		}
		model.setSidebarHovered(isPointInsideSidebarChrome(inWindow: locationInWindow))
	}

	func syncSidebarHoverFromCurrentMouseLocation() {
		guard presented, !isHidden, let window, window.isVisible else {
			model.setSidebarHovered(false)
			return
		}
		updateSidebarHover(locationInWindow: window.mouseLocationOutsideOfEventStream)
	}

	override func mouseEntered(with event: NSEvent) {
		if event.type == .mouseEntered, event.trackingArea === sidebarHoverTrackingArea {
			updateSidebarHover(locationInWindow: event.locationInWindow)
			return
		}
		updatePointer(event)
	}

	override func mouseMoved(with event: NSEvent) {
		updatePointer(event)
	}

	override func mouseExited(with event: NSEvent) {
		if event.type == .mouseExited, event.trackingArea === sidebarHoverTrackingArea {
			let inAux = presented && (isPointInAuxiliaryOverlay?(event.locationInWindow) == true)
			model.setSidebarHovered(inAux)
			return
		}
		pointer.reset()
		pointerInsideSidebar = false
		lastPointerLocationInHost = nil
		model.setSidebarHovered(false)
		if !isMouseInsideSidebar() {
			scheduleHide()
		}
	}

	private var activeHoverMaxX: CGFloat {
		if presentation.libraryPresented {
			return frame.maxX
		}
		return presentation.width + (presentation.effectiveStageDocked ? 0 : ArcLayoutContainerView.floatingSidebarInset)
	}

	func recordPointerLocation(inWindow locationInWindow: NSPoint) {
		guard let host = trackingHost else { return }
		let point = host.convert(locationInWindow, from: nil)
		lastPointerLocationInHost = point
		pointerInsideSidebar = point.x <= activeHoverMaxX + 16
	}

	func shouldRetainHover(forTargetSidebarWidth targetWidth: CGFloat) -> Bool {
		let targetMaxX = max(0, targetWidth) + (presentation.pinned ? 0 : ArcLayoutContainerView.floatingSidebarInset)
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
		updateSidebarHover(locationInWindow: event.locationInWindow)
		guard let host = trackingHost else { return }
		let point = host.convert(event.locationInWindow, from: nil)
		lastPointerLocationInHost = point
		let inside = point.x <= activeHoverMaxX + 16 || (isPointInAuxiliaryOverlay?(event.locationInWindow) == true)
		pointerInsideSidebar = inside
		let reveal = pointer.shouldReveal(
			x: point.x,
			y: point.y,
			containerHeight: host.bounds.height,
			timestamp: event.timestamp
		)

		if presentation.pinned {
			return
		}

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
		hideTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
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
		swipeWarmupWorkItem?.cancel()
		removeHoverLifecycleObservers()
		removeScrollMonitor()
		removeMiddleClickMonitor()
		removeDragEventMonitor()
		dragStyleCancellable?.cancel()
		spaceHeaderDropCancellable?.cancel()
		dragPreviewController.hideImmediately()
		hideTimer?.invalidate()
		if let sidebarHoverTrackingArea { removeTrackingArea(sidebarHoverTrackingArea) }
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
