import AppKit
import QuartzCore

typealias DragPreviewPanelController = DragPreviewOverlay

// MARK: - DragPreviewOverlay (Single Fixed-Frame Child NSPanel + DisplayLink CALayer)

final class DragPreviewOverlay: NSObject {
	static let shadowPadding: CGFloat = 40
	static let panelSize = NSSize(width: 528, height: 148)
	static let fallbackTickInterval: TimeInterval = 1.0 / 120.0

	enum TrackKind {
		case morph(startGrab: CGSize, targetGrab: CGSize)
		case flight(startCenter: NSPoint, targetCenter: NSPoint, completion: () -> Void)
	}

	struct AnimationTrack {
		let startTime: TimeInterval
		let response: TimeInterval
		let startBox: SidebarDragPreviewMetrics
		let targetBox: SidebarDragPreviewMetrics
		let startScale: CGFloat
		let targetScale: CGFloat
		let startOpacity: CGFloat
		let targetOpacity: CGFloat
		let startTitleOpacity: CGFloat
		let targetTitleOpacity: CGFloat
		let generation: UInt64
		let kind: TrackKind
	}

	var panel: DragPreviewOverlayPanel?
	var canvasView: DragPreviewCanvasView?
	weak var attachedParentWindow: NSWindow?
	var displayLink: CADisplayLink?
	var fallbackTimer: Timer?
	var dismissGeneration: UInt64 = 0

	var descriptor: DragPreviewItemDescriptor?
	var sidebarWidth: CGFloat = 240
	var sourceWidth: CGFloat = 216
	var favoriteCount: Int = 0
	var initialStyle: SidebarDragPreviewStyle = .tabPill
	var sourceFrameInScreen: NSRect = .zero
	var rawGrabOffsetInScreen: CGSize = .zero
	var lastCursorInScreen: NSPoint = .zero
	var pendingLandingCompletion: (() -> Void)?

	var currentBox = SidebarDragPreviewMetrics(
		width: 216,
		height: SidebarAppearance.rowHeight,
		cornerRadius: SidebarAppearance.rowRadius
	)
	var currentOpacity: CGFloat = 0.0
	var currentTitleOpacity: CGFloat = 1.0
	var isLifted = false
	var landingDepth = 0
	var activeTrack: AnimationTrack?

	var landingDuration: TimeInterval = 0.22
	var absorbDuration: TimeInterval = 0.18

	var isVisible = false
	var panelOrderedFront = false
	var isLanding = false
	var activeLandingTarget: DragPreviewLandingTarget?
	var landingTargetPanelFrameInScreen: NSRect = .zero
	var currentGrabOffsetInScreen: CGSize = .zero
	var targetGrabOffsetInScreen: CGSize = .zero
	var currentStyle: SidebarDragPreviewStyle = .tabPill
	var currentScaleContext: SidebarDragPreviewScaleContext = .standard
	var currentCardScale: CGFloat = 1.0
	var currentMetricsOverride: SidebarDragPreviewMetrics?
	var currentLandingChrome: DragPreviewLandingChrome = .floatingCard
	var cardCenterInScreen: NSPoint = .zero

	var isPanelOrderedFront: Bool {
		panelOrderedFront && (NSApp.activationPolicy() == .prohibited || (panel?.isVisible ?? false))
	}
	var cardOffsetInPanel: CGSize { .zero }
	var usesNSHostingView: Bool { false }
	var panelSetFrameOriginCount: Int { panel?.setFrameOriginCallCount ?? 0 }
	var panelIgnoresMouseEvents: Bool { panel?.ignoresMouseEvents ?? false }
	var panelHasShadow: Bool { panel?.hasShadow ?? true }
	var overlayPanelFrameInScreen: NSRect { panel?.frame ?? .zero }
	var cardLayerPositionInOverlay: CGPoint { canvasView?.cardLayer.position ?? .zero }

	var panelAlphaValue: CGFloat {
		guard panel != nil else { return 0 }
		return min(1.0, max(0.0, currentOpacity > 0.90 ? 1.0 : currentOpacity))
	}

	var panelFrameInScreen: NSRect {
		guard panel != nil else { return .zero }
		let origin = Self.pixelAlignedOrigin(forCenter: cardCenterInScreen, backingScaleFactor: currentBackingScaleFactor)
		return NSRect(origin: origin, size: Self.panelSize)
	}

	func testPanelConstrainedFrameRect(_ rect: NSRect) -> NSRect {
		ensurePanel(initialFrame: rect).constrainFrameRect(rect, to: NSScreen.main)
	}

	func beginPreview(
		in parentWindow: NSWindow,
		descriptor: DragPreviewItemDescriptor,
		initialStyle: SidebarDragPreviewStyle,
		initialScaleContext: SidebarDragPreviewScaleContext = .standard,
		sidebarWidth: CGFloat,
		favoriteCount: Int,
		sourceFrameInScreen: NSRect,
		grabPointInScreen: NSPoint,
		currentCursorInScreen: NSPoint
	) {
		stopAnimationDrivers()
		dismissGeneration &+= 1
		isLanding = false
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()

		self.descriptor = descriptor
		self.sidebarWidth = sidebarWidth
		self.sourceWidth = sourceFrameInScreen.width
		self.favoriteCount = favoriteCount
		self.initialStyle = initialStyle
		self.sourceFrameInScreen = sourceFrameInScreen
		self.lastCursorInScreen = currentCursorInScreen

		let maxDX = max(0, sourceFrameInScreen.width * 0.5)
		let maxDY = max(0, sourceFrameInScreen.height * 0.5)
		let clampedRaw = CGSize(
			width: max(-maxDX, min(maxDX, sourceFrameInScreen.midX - grabPointInScreen.x)),
			height: max(-maxDY, min(maxDY, sourceFrameInScreen.midY - grabPointInScreen.y))
		)
		rawGrabOffsetInScreen = clampedRaw

		let overlayFrame = Self.resolvedOverlayFrame(
			for: parentWindow,
			sourceFrameInScreen: sourceFrameInScreen,
			currentCursorInScreen: currentCursorInScreen
		)
		let overlayPanel = ensurePanel(initialFrame: overlayFrame)
		if overlayPanel.frame != overlayFrame { overlayPanel.setFrame(overlayFrame, display: false) }
		overlayPanel.resetSetFrameOriginCount()
		if attachedParentWindow !== parentWindow {
			attachedParentWindow?.removeChildWindow(overlayPanel)
			parentWindow.addChildWindow(overlayPanel, ordered: .above)
			attachedParentWindow = parentWindow
		}

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let targetScale = Self.resolvedScale(for: initialScaleContext, isLifted: true)
		let initialBox = Self.metrics(
			for: initialStyle,
			sidebarWidth: sidebarWidth,
			sourceWidth: sourceFrameInScreen.width,
			favoriteCount: favoriteCount,
			isDraggedFavorite: descriptor.isFavorite
		)
		let liftedGrab = Self.resolvedGrabOffsetInScreen(
			rawGrabOffset: clampedRaw,
			sourceSize: sourceFrameInScreen.size,
			cardMetrics: initialBox,
			cardScale: targetScale
		)

		currentStyle = initialStyle
		currentScaleContext = initialScaleContext
		currentMetricsOverride = nil
		landingDepth = 0
		currentLandingChrome = .floatingCard
		currentBox = initialBox
		currentCardScale = targetScale
		currentOpacity = 0.96
		currentTitleOpacity = (initialStyle == .favoriteTile && !descriptor.isFolder) ? 0.0 : 1.0
		isLifted = true
		currentGrabOffsetInScreen = reduceMotion ? liftedGrab : clampedRaw
		targetGrabOffsetInScreen = reduceMotion ? liftedGrab : clampedRaw
		cardCenterInScreen = resolvedCardCenter(cursor: currentCursorInScreen, grabOffset: currentGrabOffsetInScreen)

		canvasView?.cardLayer.resetCachedContents()
		commitCardLayer()

		overlayPanel.alphaValue = 1.0
		panelOrderedFront = true
		if NSApp.activationPolicy() != .prohibited { overlayPanel.orderFront(nil) }
		isVisible = true

		if !reduceMotion && hypot(liftedGrab.width - clampedRaw.width, liftedGrab.height - clampedRaw.height) > 0.25 {
			startTrack(
				response: 0.20, targetBox: initialBox, targetScale: targetScale,
				targetOpacity: 0.96, targetTitleOpacity: currentTitleOpacity,
				generation: dismissGeneration,
				kind: .morph(startGrab: currentGrabOffsetInScreen, targetGrab: liftedGrab)
			)
		}
	}

	func updateCursorPosition(_ screenPoint: NSPoint) {
		guard isVisible, panel != nil else { return }
		lastCursorInScreen = screenPoint
		adaptOverlayPanelToCursorScreenIfNeeded(screenPoint)
		cardCenterInScreen = resolvedCardCenter(cursor: screenPoint, grabOffset: currentGrabOffsetInScreen)
		commitCardLayer()
	}

	private func adaptOverlayPanelToCursorScreenIfNeeded(_ screenPoint: NSPoint) {
		guard let panel,
		      NSScreen.screens.count > 1,
		      let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }) else {
			return
		}
		let needsScreenMove = !panel.frame.contains(screenPoint)
			|| (panel.screen != nil && panel.screen !== targetScreen)
		guard needsScreenMove else { return }
		let previousScale = panel.backingScaleFactor
		let targetFrame = targetScreen.frame.integral
		if panel.frame != targetFrame {
			panel.setFrame(targetFrame, display: false)
		}
		if abs(targetScreen.backingScaleFactor - previousScale) > 0.01 {
			canvasView?.cardLayer.resetCachedContents()
		}
	}

	func updateStyle(
		_ style: SidebarDragPreviewStyle,
		scaleContext: SidebarDragPreviewScaleContext? = nil,
		favoriteCount: Int
	) {
		guard isVisible, let descriptor else { return }
		let resolvedContext = scaleContext ?? Self.defaultScaleContext(for: style)
		let targetScale = Self.resolvedScale(for: resolvedContext, isLifted: true)
		let changed = (self.favoriteCount != favoriteCount) || (currentStyle != style)
			|| (currentScaleContext != resolvedContext) || abs(currentCardScale - targetScale) > 0.001
		guard changed else { return }

		self.favoriteCount = favoriteCount
		currentStyle = style
		currentScaleContext = resolvedContext
		let targetBox = Self.metrics(
			for: style, sidebarWidth: sidebarWidth, sourceWidth: sourceWidth,
			favoriteCount: favoriteCount, isDraggedFavorite: descriptor.isFavorite
		)
		let targetGrab = Self.resolvedGrabOffsetInScreen(
			rawGrabOffset: rawGrabOffsetInScreen, sourceSize: sourceFrameInScreen.size,
			cardMetrics: targetBox, cardScale: targetScale
		)
		let targetTitleAlpha: CGFloat = (style == .favoriteTile && !descriptor.isFolder) ? 0.0 : 1.0
		targetGrabOffsetInScreen = targetGrab

		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			stopAnimationDrivers()
			currentBox = targetBox; currentGrabOffsetInScreen = targetGrab
			currentCardScale = targetScale; currentTitleOpacity = targetTitleAlpha
			cardCenterInScreen = resolvedCardCenter(cursor: lastCursorInScreen, grabOffset: targetGrab)
			commitCardLayer()
		} else {
			startTrack(
				response: 0.22, targetBox: targetBox, targetScale: targetScale,
				targetOpacity: currentOpacity, targetTitleOpacity: targetTitleAlpha,
				generation: dismissGeneration,
				kind: .morph(startGrab: currentGrabOffsetInScreen, targetGrab: targetGrab)
			)
		}
	}

	func hideImmediately() {
		stopAnimationDrivers()
		dismissGeneration &+= 1
		isVisible = false; isLanding = false; activeLandingTarget = nil; landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()
		detachAndOrderOut()
	}

	static func defaultScaleContext(for style: SidebarDragPreviewStyle) -> SidebarDragPreviewScaleContext {
		switch style {
		case .favoriteTile: return .morphedTile
		case .splitHalf: return .splitTarget
		case .tabPill, .folderPill: return .standard
		}
	}

	func resolvedCardCenter(cursor: NSPoint, grabOffset: CGSize) -> NSPoint {
		pixelAlignedPoint(NSPoint(x: cursor.x + grabOffset.width, y: cursor.y + grabOffset.height))
	}

	func pixelAlignedPoint(_ point: NSPoint) -> NSPoint {
		let s = currentBackingScaleFactor
		return NSPoint(x: (point.x * s).rounded() / s, y: (point.y * s).rounded() / s)
	}

	var currentBackingScaleFactor: CGFloat {
		if let cursorScreen = NSScreen.screens.first(where: { $0.frame.contains(lastCursorInScreen) }),
		   cursorScreen.backingScaleFactor > 0 {
			return cursorScreen.backingScaleFactor
		}
		if let s = panel?.backingScaleFactor, s > 0 { return s }
		if let s = attachedParentWindow?.backingScaleFactor, s > 0 { return s }
		return max(1.0, NSScreen.main?.backingScaleFactor ?? 2.0)
	}

	func flushPendingLandingCompletion() {
		guard let finish = pendingLandingCompletion else { return }
		pendingLandingCompletion = nil; finish()
	}

	func detachAndOrderOut() {
		stopAnimationDrivers()
		guard let panel else { return }
		if let parent = attachedParentWindow { parent.removeChildWindow(panel); attachedParentWindow = nil }
		panelOrderedFront = false
		panel.orderOut(nil)
		currentOpacity = 0.0; currentGrabOffsetInScreen = .zero; targetGrabOffsetInScreen = .zero
		rawGrabOffsetInScreen = .zero; currentMetricsOverride = nil; landingDepth = 0
		currentLandingChrome = .floatingCard; descriptor = nil
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		canvasView?.cardLayer.opacity = 0
		canvasView?.cardLayer.resetCachedContents()
		CATransaction.commit()
	}

	func ensurePanel(initialFrame: NSRect) -> DragPreviewOverlayPanel {
		if let panel { return panel }
		let newPanel = DragPreviewOverlayPanel(
			contentRect: initialFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
		)
		newPanel.isOpaque = false; newPanel.backgroundColor = .clear; newPanel.hasShadow = false
		newPanel.ignoresMouseEvents = true; newPanel.isReleasedWhenClosed = false
		newPanel.hidesOnDeactivate = false; newPanel.animationBehavior = .none
		newPanel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllSpaces]
		let canvas = DragPreviewCanvasView(frame: NSRect(origin: .zero, size: initialFrame.size))
		canvas.autoresizingMask = [.width, .height]
		newPanel.contentView = canvas
		self.panel = newPanel; self.canvasView = canvas
		return newPanel
	}

	deinit {
		pendingLandingCompletion = nil
		detachAndOrderOut()
	}
}
