import AppKit
import SwiftUI

struct SidebarDragPreviewMetrics: Equatable {
	let width: CGFloat
	let height: CGFloat
	let cornerRadius: CGFloat
}

enum DragPreviewLandingMode: Equatable {
	case landOnItem(
		itemID: UUID,
		style: SidebarDragPreviewStyle,
		cornerRadius: CGFloat,
		depth: Int = 0
	)
	case absorbIntoAnchor(
		style: SidebarDragPreviewStyle,
		cornerRadius: CGFloat,
		targetScale: CGFloat
	)
}

enum DragPreviewLandingChrome: Equatable {
	case floatingCard
	case transparentRow
	case activeTabRow
	case favoriteTile(isActive: Bool)
}

struct DragPreviewSurfaceAppearance: Equatable {
	let fillColor: NSColor
	let borderColor: NSColor
	let borderWidth: CGFloat
	let shadowOpacity: Double
	let shadowRadius: CGFloat
	let shadowY: CGFloat
}

struct DragPreviewLandingTarget: Equatable {
	let frameInScreen: NSRect
	let mode: DragPreviewLandingMode
	let restingChrome: DragPreviewLandingChrome

	init(
		frameInScreen: NSRect,
		mode: DragPreviewLandingMode,
		restingChrome: DragPreviewLandingChrome = .floatingCard
	) {
		self.frameInScreen = frameInScreen
		self.mode = mode
		self.restingChrome = restingChrome
	}
}

struct DragPreviewItemDescriptor {
	let favicon: NSImage?
	let iconName: String?
	let title: String
	let isFolder: Bool
	let isFolderOpen: Bool
	let folderTintHex: String?
	let isFavorite: Bool
	let activeTheme: SpaceTheme
	let isDark: Bool
}

private final class DragPreviewPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

final class DragPreviewModel: ObservableObject {
	@Published var previewSessionToken: UInt64 = 0
	@Published var descriptor: DragPreviewItemDescriptor?
	@Published var style: SidebarDragPreviewStyle = .tabPill
	@Published var initialStyle: SidebarDragPreviewStyle = .tabPill
	@Published var scaleContext: SidebarDragPreviewScaleContext = .standard
	@Published var sidebarWidth: CGFloat = 240
	@Published var sourceWidth: CGFloat = 216
	@Published var favoriteCount: Int = 0
	@Published var cardScale: CGFloat = 1.0
	@Published var cardOpacity: Double = 0.0
	@Published var isLifted: Bool = false
	@Published var isLanding: Bool = false
	@Published var landingMetricsOverride: SidebarDragPreviewMetrics? = nil
	@Published var landingDepth: Int = 0
	@Published var landingChrome: DragPreviewLandingChrome = .floatingCard
}

final class DragPreviewPanelController {
	static let shadowPadding: CGFloat = 40
	static let panelSize = NSSize(width: 528, height: 148)
	private static let frameTickInterval: TimeInterval = 1.0 / 120.0

	private let model = DragPreviewModel()
	private var panel: DragPreviewPanel?
	private var hostingView: NSHostingView<DragPreviewCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var dismissGeneration: UInt64 = 0
	private var sourceFrameInScreen: NSRect = .zero
	private var rawGrabOffsetInScreen: CGSize = .zero
	private var lastCursorInScreen: NSPoint = .zero
	private var motionTimer: Timer?
	private var pendingLandingCompletion: (() -> Void)?
	var landingDuration: TimeInterval = 0.22
	var absorbDuration: TimeInterval = 0.18
	private(set) var isVisible = false
	private var panelOrderedFront = false
	private(set) var isLanding = false
	private(set) var activeLandingTarget: DragPreviewLandingTarget?
	private(set) var landingTargetPanelFrameInScreen: NSRect = .zero
	private(set) var currentGrabOffsetInScreen: CGSize = .zero
	private(set) var targetGrabOffsetInScreen: CGSize = .zero

	var isPanelOrderedFront: Bool {
		panelOrderedFront && (NSApp.activationPolicy() == .prohibited || (panel?.isVisible ?? false))
	}

	var currentMetricsOverride: SidebarDragPreviewMetrics? {
		model.landingMetricsOverride
	}

	var currentStyle: SidebarDragPreviewStyle {
		model.style
	}

	var currentScaleContext: SidebarDragPreviewScaleContext {
		model.scaleContext
	}

	var currentCardScale: CGFloat {
		model.cardScale
	}

	var cardOffsetInPanel: CGSize {
		.zero
	}

	var currentLandingChrome: DragPreviewLandingChrome {
		model.landingChrome
	}

	var panelAlphaValue: CGFloat {
		panel?.alphaValue ?? 0
	}

	var panelFrameInScreen: NSRect {
		panel?.frame ?? .zero
	}

	static func criticallyDampedProgress(elapsed: TimeInterval, response: TimeInterval) -> CGFloat {
		guard elapsed > 0 else { return 0 }
		let clampedResponse = max(0.001, response)
		let omega = (2.0 * Double.pi) / clampedResponse
		let wt = omega * elapsed
		let progress = 1.0 - (1.0 + wt) * exp(-wt)
		return CGFloat(min(1.0, max(0.0, progress)))
	}

	static func criticallyDampedSwiftUIAnimation(response: TimeInterval) -> Animation {
		let clamped = max(0.02, response)
		if #available(macOS 14.0, *) {
			return .spring(duration: clamped, bounce: 0.0)
		}
		return .spring(response: clamped, dampingFraction: 1.0)
	}

	static func pixelAlignedOrigin(
		forCenter center: NSPoint,
		panelSize: NSSize = panelSize,
		backingScaleFactor: CGFloat
	) -> NSPoint {
		let scale = max(1.0, backingScaleFactor)
		let rawX = center.x - panelSize.width / 2
		let rawY = center.y - panelSize.height / 2
		return NSPoint(
			x: (rawX * scale).rounded() / scale,
			y: (rawY * scale).rounded() / scale
		)
	}

	static func resolvedGrabOffsetInScreen(
		rawGrabOffset: CGSize,
		sourceSize: NSSize,
		cardMetrics: SidebarDragPreviewMetrics,
		cardScale: CGFloat
	) -> CGSize {
		let effectiveWidth = max(1, cardMetrics.width * cardScale)
		let effectiveHeight = max(1, cardMetrics.height * cardScale)
		let baseWidth = max(1, sourceSize.width)
		let baseHeight = max(1, sourceSize.height)
		let scaleX = min(1.0, effectiveWidth / baseWidth)
		let scaleY = min(1.0, effectiveHeight / baseHeight)
		let scaledX = rawGrabOffset.width * scaleX
		let scaledY = rawGrabOffset.height * scaleY
		let maxOffsetX = max(0, effectiveWidth / 2)
		let maxOffsetY = max(0, effectiveHeight / 2)
		return CGSize(
			width: max(-maxOffsetX, min(maxOffsetX, scaledX)),
			height: max(-maxOffsetY, min(maxOffsetY, scaledY))
		)
	}

	static func resolvedScale(
		for scaleContext: SidebarDragPreviewScaleContext,
		isLifted: Bool = true
	) -> CGFloat {
		switch scaleContext {
		case .standard:
			return isLifted ? 0.94 : 0.98
		case .compactDropZone:
			return 0.64
		case .intoFolder:
			return 0.74
		case .morphedTile:
			return 1.0
		case .splitTarget:
			return 0.92
		}
	}

	static func metrics(
		for style: SidebarDragPreviewStyle,
		sidebarWidth: CGFloat,
		sourceWidth: CGFloat? = nil,
		favoriteCount: Int,
		isDraggedFavorite: Bool
	) -> SidebarDragPreviewMetrics {
		let clampedSidebarWidth = max(160, sidebarWidth)
		switch style {
		case .tabPill, .folderPill:
			let maxPillWidth = Self.panelSize.width - Self.shadowPadding * 2
			let defaultWidth = min(max(148, clampedSidebarWidth - SidebarAppearance.outerHorizontalPadding * 2), maxPillWidth)
			let resolvedWidth: CGFloat
			if let sourceWidth, sourceWidth >= 100 {
				resolvedWidth = min(max(148, sourceWidth), maxPillWidth)
			} else {
				resolvedWidth = defaultWidth
			}
			return SidebarDragPreviewMetrics(
				width: resolvedWidth,
				height: SidebarAppearance.rowHeight,
				cornerRadius: SidebarAppearance.rowRadius
			)
		case .favoriteTile:
			let gridWidth = max(1, clampedSidebarWidth - SidebarFavoritesGridView.horizontalPadding * 2)
			let slotCount = max(1, favoriteCount + (isDraggedFavorite ? 0 : 1))
			let columns = favoriteCount == 0
				? SidebarFavoritesGridView.columnCount(for: gridWidth)
				: SidebarFavoritesGridView.columnCount(for: slotCount, containerWidth: gridWidth)
			let spacing = SidebarAppearance.favoriteGridSpacing
			let rawTileWidth = (gridWidth - CGFloat(max(0, columns - 1)) * spacing) / CGFloat(max(1, columns))
			let maxShadowSafeWidth = Self.panelSize.width - Self.shadowPadding * 2
			let maxPreviewWidth: CGFloat = favoriteCount == 0 ? 72 : min(gridWidth, maxShadowSafeWidth)
			return SidebarDragPreviewMetrics(
				width: max(48, min(maxPreviewWidth, rawTileWidth)),
				height: SidebarAppearance.favoriteTileHeight,
				cornerRadius: SidebarAppearance.favoriteTileRadius
			)
		case .splitHalf:
			return SidebarDragPreviewMetrics(
				width: max(100, min(152, (clampedSidebarWidth - (SidebarAppearance.outerHorizontalPadding * 2 + 10)) / 2)),
				height: SidebarAppearance.rowHeight - 2,
				cornerRadius: max(6, SidebarAppearance.rowRadius - 2)
			)
		}
	}

	static func resolvedFillColor(
		for style: SidebarDragPreviewStyle,
		theme: SpaceTheme,
		isDark: Bool
	) -> NSColor {
		let baseWhite: CGFloat
		let alpha: CGFloat
		switch style {
		case .favoriteTile:
			baseWhite = isDark ? 0.34 : 1.0
			alpha = isDark ? 0.92 : 0.96
		case .splitHalf:
			baseWhite = isDark ? 0.23 : 1.0
			alpha = isDark ? 0.92 : 0.96
		case .tabPill, .folderPill:
			baseWhite = isDark ? 0.22 : 1.0
			alpha = isDark ? 0.92 : 0.96
		}
		if theme.style != .default, let primary = theme.colors.first {
			let weight: CGFloat = isDark ? 0.24 : 0.08
			let r = min(1, max(0, baseWhite * (1 - weight) + CGFloat(primary.red) * weight))
			let g = min(1, max(0, baseWhite * (1 - weight) + CGFloat(primary.green) * weight))
			let b = min(1, max(0, baseWhite * (1 - weight) + CGFloat(primary.blue) * weight))
			return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
		}
		return NSColor(srgbRed: baseWhite, green: baseWhite, blue: baseWhite, alpha: alpha)
	}

	static func resolvedBorderColor(
		for style: SidebarDragPreviewStyle,
		isDark: Bool
	) -> NSColor {
		switch style {
		case .favoriteTile:
			return isDark
				? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.22)
				: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.10)
		case .splitHalf:
			return isDark
				? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.18)
				: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.10)
		case .tabPill, .folderPill:
			return isDark
				? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
				: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.09)
		}
	}

	static func borderWidth(for style: SidebarDragPreviewStyle) -> CGFloat {
		switch style {
		case .favoriteTile, .splitHalf, .tabPill, .folderPill:
			return 0.85
		}
	}

	static func resolvedSurfaceAppearance(
		style: SidebarDragPreviewStyle,
		scaleContext: SidebarDragPreviewScaleContext,
		isLifted: Bool,
		isLanding: Bool,
		landingChrome: DragPreviewLandingChrome,
		theme: SpaceTheme,
		isDark: Bool
	) -> DragPreviewSurfaceAppearance {
		let colors = BrowserColors(isDark: isDark)
		let floatingFill = resolvedFillColor(for: style, theme: theme, isDark: isDark)
		let floatingBorder = resolvedBorderColor(for: style, isDark: isDark)

		if isLanding {
			switch landingChrome {
			case .transparentRow:
				return DragPreviewSurfaceAppearance(
					fillColor: floatingFill.withAlphaComponent(0),
					borderColor: floatingBorder.withAlphaComponent(0),
					borderWidth: 0,
					shadowOpacity: 0,
					shadowRadius: 0,
					shadowY: 0
				)
			case .activeTabRow:
				let hasShadow = (style == .tabPill)
				return DragPreviewSurfaceAppearance(
					fillColor: colors.activeTabFill,
					borderColor: floatingBorder.withAlphaComponent(0),
					borderWidth: 0,
					shadowOpacity: hasShadow ? (isDark ? 0.24 : 0.08) : 0,
					shadowRadius: hasShadow ? 4 : 0,
					shadowY: hasShadow ? 1 : 0
				)
			case .favoriteTile(let isActive):
				let fill: NSColor = isActive
					? (isDark ? colors.activeTabFill : NSColor(white: 1.0, alpha: 0.96))
					: colors.location
				let border: NSColor = isActive
					? (isDark ? NSColor(white: 1.0, alpha: 0.20) : NSColor(white: 0.0, alpha: 0.10))
					: floatingBorder.withAlphaComponent(0)
				return DragPreviewSurfaceAppearance(
					fillColor: fill,
					borderColor: border,
					borderWidth: isActive ? 0.75 : 0,
					shadowOpacity: 0,
					shadowRadius: 0,
					shadowY: 0
				)
			case .floatingCard:
				break
			}
		}

		let isCompactScaled = scaleContext == .compactDropZone || scaleContext == .intoFolder
		let shadowOpacity: Double = isLifted
			? (isDark ? (isCompactScaled ? 0.34 : 0.42) : (isCompactScaled ? 0.14 : 0.18))
			: (isLanding ? (isDark ? 0.14 : 0.06) : (isDark ? 0.24 : 0.10))
		let shadowRadius: CGFloat = isLifted
			? (style == .favoriteTile ? 14 : (isCompactScaled ? 9 : 12))
			: (isLanding ? 3 : 6)
		let shadowY: CGFloat = isLifted ? (isCompactScaled ? 4 : 6) : (isLanding ? 1 : 2)
		return DragPreviewSurfaceAppearance(
			fillColor: floatingFill,
			borderColor: floatingBorder,
			borderWidth: borderWidth(for: style),
			shadowOpacity: shadowOpacity,
			shadowRadius: shadowRadius,
			shadowY: shadowY
		)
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
		stopMotionTimer()
		dismissGeneration &+= 1
		isLanding = false
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()
		self.sourceFrameInScreen = sourceFrameInScreen
		self.lastCursorInScreen = currentCursorInScreen

		let maxSourceOffsetX = max(0, sourceFrameInScreen.width / 2)
		let maxSourceOffsetY = max(0, sourceFrameInScreen.height / 2)
		let rawDX = sourceFrameInScreen.midX - grabPointInScreen.x
		let rawDY = sourceFrameInScreen.midY - grabPointInScreen.y
		let clampedRawOffset = CGSize(
			width: max(-maxSourceOffsetX, min(maxSourceOffsetX, rawDX)),
			height: max(-maxSourceOffsetY, min(maxSourceOffsetY, rawDY))
		)
		self.rawGrabOffsetInScreen = clampedRawOffset

		let panel = ensurePanel()
		if attachedParentWindow !== parentWindow {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			parentWindow.addChildWindow(panel, ordered: .above)
			attachedParentWindow = parentWindow
		}

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let targetScale = Self.resolvedScale(for: initialScaleContext, isLifted: true)
		let initialMetrics = Self.metrics(
			for: initialStyle,
			sidebarWidth: sidebarWidth,
			sourceWidth: sourceFrameInScreen.width,
			favoriteCount: favoriteCount,
			isDraggedFavorite: descriptor.isFavorite
		)
		let liftedGrabOffset = Self.resolvedGrabOffsetInScreen(
			rawGrabOffset: clampedRawOffset,
			sourceSize: sourceFrameInScreen.size,
			cardMetrics: initialMetrics,
			cardScale: targetScale
		)
		self.currentGrabOffsetInScreen = clampedRawOffset
		self.targetGrabOffsetInScreen = reduceMotion ? liftedGrabOffset : clampedRawOffset
		if reduceMotion {
			self.currentGrabOffsetInScreen = liftedGrabOffset
		}

		let targetOrigin = panelOrigin(
			forCursorInScreen: currentCursorInScreen,
			grabOffset: self.currentGrabOffsetInScreen
		)
		let targetFrame = NSRect(origin: targetOrigin, size: Self.panelSize)
		cancelInFlightPanelAnimations(for: panel, frame: targetFrame, alpha: 1.0)

		var instant = Transaction()
		instant.disablesAnimations = true
		withTransaction(instant) {
			model.previewSessionToken &+= 1
			model.descriptor = descriptor
			model.sidebarWidth = sidebarWidth
			model.sourceWidth = sourceFrameInScreen.width
			model.favoriteCount = favoriteCount
			model.initialStyle = initialStyle
			model.style = initialStyle
			model.scaleContext = initialScaleContext
			model.isLanding = false
			model.landingMetricsOverride = nil
			model.landingDepth = 0
			model.landingChrome = .floatingCard
			model.isLifted = reduceMotion
			model.cardScale = reduceMotion ? targetScale : 1.0
			model.cardOpacity = reduceMotion ? 0.96 : 0.92
		}

		panel.setFrame(targetFrame, display: false)
		panel.alphaValue = 1.0
		panelOrderedFront = true
		if NSApp.activationPolicy() != .prohibited {
			panel.orderFront(nil)
		}
		isVisible = true

		if !reduceMotion {
			let liftGeneration = dismissGeneration
			DispatchQueue.main.async { [weak self] in
				guard let self, self.isVisible, self.dismissGeneration == liftGeneration else { return }
				let resolvedScale = Self.resolvedScale(for: self.model.scaleContext, isLifted: true)
				withAnimation(Self.criticallyDampedSwiftUIAnimation(response: 0.20)) {
					self.model.isLifted = true
					self.model.cardScale = resolvedScale
					self.model.cardOpacity = 0.96
				}
				self.updateTargetGrabOffset(forScale: resolvedScale, response: 0.20, generation: liftGeneration)
			}
		}
	}

	func updateCursorPosition(_ screenPoint: NSPoint) {
		guard isVisible, let panel else { return }
		lastCursorInScreen = screenPoint
		panel.setFrameOrigin(
			panelOrigin(
				forCursorInScreen: screenPoint,
				grabOffset: currentGrabOffsetInScreen
			)
		)
	}

	func updateStyle(
		_ style: SidebarDragPreviewStyle,
		scaleContext: SidebarDragPreviewScaleContext? = nil,
		favoriteCount: Int
	) {
		guard isVisible else { return }
		let resolvedScaleContext = scaleContext ?? Self.defaultScaleContext(for: style)
		let targetScale = Self.resolvedScale(for: resolvedScaleContext, isLifted: true)
		let countChanged = model.favoriteCount != favoriteCount
		let styleChanged = model.style != style
		let scaleContextChanged = model.scaleContext != resolvedScaleContext
		let scaleChanged = abs(model.cardScale - targetScale) > 0.001
		guard countChanged || styleChanged || scaleContextChanged || scaleChanged else { return }

		let apply = {
			self.model.favoriteCount = favoriteCount
			self.model.style = style
			self.model.scaleContext = resolvedScaleContext
			self.model.cardScale = targetScale
		}
		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			apply()
		} else {
			withAnimation(Self.criticallyDampedSwiftUIAnimation(response: 0.22)) {
				apply()
			}
		}
		updateTargetGrabOffset(forScale: targetScale, response: 0.22, generation: dismissGeneration)
	}

	private func updateTargetGrabOffset(forScale cardScale: CGFloat, response: TimeInterval, generation: UInt64) {
		guard isVisible, let descriptor = model.descriptor else { return }
		let metrics = Self.metrics(
			for: model.style,
			sidebarWidth: model.sidebarWidth,
			sourceWidth: model.sourceWidth,
			favoriteCount: model.favoriteCount,
			isDraggedFavorite: descriptor.isFavorite
		)
		let nextOffset = Self.resolvedGrabOffsetInScreen(
			rawGrabOffset: rawGrabOffsetInScreen,
			sourceSize: sourceFrameInScreen.size,
			cardMetrics: metrics,
			cardScale: cardScale
		)
		targetGrabOffsetInScreen = nextOffset

		let dx = nextOffset.width - currentGrabOffsetInScreen.width
		let dy = nextOffset.height - currentGrabOffsetInScreen.height
		if hypot(dx, dy) < 0.25 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			stopMotionTimer()
			currentGrabOffsetInScreen = nextOffset
			if let panel {
				panel.setFrameOrigin(panelOrigin(forCursorInScreen: lastCursorInScreen, grabOffset: nextOffset))
			}
			return
		}

		stopMotionTimer()
		let startOffset = currentGrabOffsetInScreen
		let startTime = CACurrentMediaTime()
		let clampedResponse = max(0.02, response)
		let maxDuration = clampedResponse * 1.8
		let timer = Timer(timeInterval: Self.frameTickInterval, repeats: true) { [weak self] _ in
			guard let self, self.isVisible, self.dismissGeneration == generation, let panel = self.panel else {
				self?.stopMotionTimer()
				return
			}
			let elapsed = CACurrentMediaTime() - startTime
			let progress = Self.criticallyDampedProgress(elapsed: elapsed, response: clampedResponse)
			let updated = CGSize(
				width: startOffset.width + (nextOffset.width - startOffset.width) * progress,
				height: startOffset.height + (nextOffset.height - startOffset.height) * progress
			)
			self.currentGrabOffsetInScreen = updated
			panel.setFrameOrigin(self.panelOrigin(forCursorInScreen: self.lastCursorInScreen, grabOffset: updated))

			let remaining = hypot(nextOffset.width - updated.width, nextOffset.height - updated.height)
			if elapsed >= maxDuration || (progress >= 0.996 && remaining <= 0.25) {
				self.stopMotionTimer()
				self.currentGrabOffsetInScreen = nextOffset
				panel.setFrameOrigin(self.panelOrigin(forCursorInScreen: self.lastCursorInScreen, grabOffset: nextOffset))
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		motionTimer = timer
	}

	private static func defaultScaleContext(for style: SidebarDragPreviewStyle) -> SidebarDragPreviewScaleContext {
		switch style {
		case .favoriteTile:
			return .morphedTile
		case .splitHalf:
			return .splitTarget
		case .tabPill, .folderPill:
			return .standard
		}
	}

	func landPreview(
		to target: DragPreviewLandingTarget,
		updatedDescriptor: DragPreviewItemDescriptor? = nil,
		completion: (() -> Void)? = nil
	) {
		stopMotionTimer()
		flushPendingLandingCompletion()
		guard isVisible, let panel else {
			isVisible = false
			isLanding = false
			activeLandingTarget = nil
			landingTargetPanelFrameInScreen = .zero
			completion?()
			detachAndOrderOut()
			return
		}
		isVisible = false
		dismissGeneration &+= 1
		let generation = dismissGeneration
		activeLandingTarget = target

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		if reduceMotion {
			isLanding = false
			landingTargetPanelFrameInScreen = .zero
			completion?()
			detachAndOrderOut()
			return
		}

		let duration: TimeInterval
		let targetStyle: SidebarDragPreviewStyle
		let targetScaleContext: SidebarDragPreviewScaleContext
		let targetScale: CGFloat
		let targetMetrics: SidebarDragPreviewMetrics?
		let targetDepth: Int
		let targetPanelAlpha: CGFloat
		let targetCardOpacity: Double
		let defersPanelOrderOut: Bool

		switch target.mode {
		case let .landOnItem(_, style, cornerRadius, depth):
			duration = max(0.02, landingDuration)
			targetStyle = style
			targetScaleContext = Self.defaultScaleContext(for: style)
			targetScale = 1.0
			targetMetrics = SidebarDragPreviewMetrics(
				width: max(24, min(Self.panelSize.width - 24, target.frameInScreen.width)),
				height: max(24, min(Self.panelSize.height - 16, target.frameInScreen.height)),
				cornerRadius: cornerRadius
			)
			targetDepth = max(0, depth)
			targetPanelAlpha = 1.0
			targetCardOpacity = 1.0
			defersPanelOrderOut = true

		case let .absorbIntoAnchor(style, _, absorbScale):
			duration = max(0.02, absorbDuration)
			targetStyle = style
			targetScaleContext = .compactDropZone
			targetScale = max(0.15, min(1.0, absorbScale))
			targetMetrics = nil
			targetDepth = 0
			targetPanelAlpha = 0.0
			targetCardOpacity = 0.0
			defersPanelOrderOut = false
		}

		let startCenter = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
		let targetCenter = NSPoint(x: target.frameInScreen.midX, y: target.frameInScreen.midY)
		let targetOrigin = Self.pixelAlignedOrigin(
			forCenter: targetCenter,
			backingScaleFactor: currentBackingScaleFactor
		)
		let targetPanelFrame = NSRect(origin: targetOrigin, size: Self.panelSize)

		isLanding = true
		pendingLandingCompletion = completion
		landingTargetPanelFrameInScreen = targetPanelFrame

		if let updatedDescriptor {
			model.descriptor = updatedDescriptor
		}

		withAnimation(Self.criticallyDampedSwiftUIAnimation(response: duration)) {
			model.isLanding = true
			model.style = targetStyle
			model.scaleContext = targetScaleContext
			model.cardScale = targetScale
			model.landingMetricsOverride = targetMetrics
			model.landingDepth = targetDepth
			model.landingChrome = target.restingChrome
			model.isLifted = false
			model.cardOpacity = targetCardOpacity
		}

		let finishLanding: () -> Void = { [weak self] in
			guard let self, self.dismissGeneration == generation else { return }
			let finish = self.pendingLandingCompletion
			self.pendingLandingCompletion = nil
			finish?()
			if defersPanelOrderOut {
				self.attachedParentWindow?.contentView?.layoutSubtreeIfNeeded()
				self.attachedParentWindow?.layoutIfNeeded()
				DispatchQueue.main.async { [weak self] in
					guard let self, self.dismissGeneration == generation else { return }
					self.isLanding = false
					self.detachAndOrderOut()
				}
			} else {
				self.isLanding = false
				self.detachAndOrderOut()
			}
		}

		runStraightLineSpringFlight(
			panel: panel,
			startCenter: startCenter,
			targetCenter: targetCenter,
			targetOrigin: targetOrigin,
			targetAlpha: targetPanelAlpha,
			response: duration,
			generation: generation,
			completion: finishLanding
		)
	}

	func endPreview(committed: Bool, fadeInPlaceOnCancel: Bool = false, completion: (() -> Void)? = nil) {
		stopMotionTimer()
		flushPendingLandingCompletion()
		guard isVisible, let panel else {
			isLanding = false
			activeLandingTarget = nil
			landingTargetPanelFrameInScreen = .zero
			completion?()
			hideImmediately()
			return
		}
		isVisible = false
		dismissGeneration &+= 1
		let generation = dismissGeneration
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

		if reduceMotion {
			isLanding = false
			completion?()
			hideImmediately()
			return
		}

		if committed {
			let duration = min(0.12, max(0.02, absorbDuration * 0.6))
			isLanding = true
			pendingLandingCompletion = completion
			withAnimation(.easeOut(duration: duration)) {
				model.isLanding = true
				model.isLifted = false
				model.cardScale = model.cardScale * 0.90
				model.cardOpacity = 0.0
			}
			DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.01) { [weak self] in
				guard let self, self.dismissGeneration == generation else { return }
				self.isLanding = false
				let finish = self.pendingLandingCompletion
				self.pendingLandingCompletion = nil
				finish?()
				self.detachAndOrderOut()
			}
			return
		}

		if fadeInPlaceOnCancel {
			let duration = min(0.14, max(0.02, absorbDuration * 0.7))
			isLanding = true
			pendingLandingCompletion = completion
			withAnimation(.easeOut(duration: duration)) {
				model.isLanding = true
				model.isLifted = false
				model.cardOpacity = 0.0
			}
			DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.01) { [weak self] in
				guard let self, self.dismissGeneration == generation else { return }
				self.isLanding = false
				let finish = self.pendingLandingCompletion
				self.pendingLandingCompletion = nil
				finish?()
				self.detachAndOrderOut()
			}
			return
		}

		// Cancelled drag fallback when live source target wasn't resolved: glide straight back to source frame.
		let duration = max(0.02, landingDuration)
		let targetStyle = model.initialStyle
		let targetScaleContext = Self.defaultScaleContext(for: targetStyle)
		let startCenter = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
		let targetCenter = NSPoint(x: sourceFrameInScreen.midX, y: sourceFrameInScreen.midY)
		let targetOrigin = Self.pixelAlignedOrigin(
			forCenter: targetCenter,
			backingScaleFactor: currentBackingScaleFactor
		)
		let targetFrame = NSRect(origin: targetOrigin, size: Self.panelSize)

		isLanding = true
		pendingLandingCompletion = completion
		landingTargetPanelFrameInScreen = targetFrame

		withAnimation(Self.criticallyDampedSwiftUIAnimation(response: duration)) {
			model.isLanding = true
			model.style = targetStyle
			model.scaleContext = targetScaleContext
			model.isLifted = false
			model.cardScale = 1.0
		}

		runStraightLineSpringFlight(
			panel: panel,
			startCenter: startCenter,
			targetCenter: targetCenter,
			targetOrigin: targetOrigin,
			targetAlpha: 0.0,
			response: duration,
			generation: generation
		) { [weak self] in
			guard let self, self.dismissGeneration == generation else { return }
			self.isLanding = false
			let finish = self.pendingLandingCompletion
			self.pendingLandingCompletion = nil
			finish?()
			self.detachAndOrderOut()
		}
	}

	func hideImmediately() {
		stopMotionTimer()
		dismissGeneration &+= 1
		isVisible = false
		isLanding = false
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()
		detachAndOrderOut()
	}

	private func runStraightLineSpringFlight(
		panel: NSPanel,
		startCenter: NSPoint,
		targetCenter: NSPoint,
		targetOrigin: NSPoint,
		targetAlpha: CGFloat,
		response: TimeInterval,
		generation: UInt64,
		completion: @escaping () -> Void
	) {
		stopMotionTimer()
		let startTime = CACurrentMediaTime()
		let startAlpha = panel.alphaValue
		let alphaChanged = abs(startAlpha - targetAlpha) > 0.001
		let totalDistance = hypot(targetCenter.x - startCenter.x, targetCenter.y - startCenter.y)
		let clampedResponse = max(0.02, response)
		let maxDuration = clampedResponse * 1.8

		let timer = Timer(timeInterval: Self.frameTickInterval, repeats: true) { [weak self] _ in
			guard let self, self.dismissGeneration == generation, let livePanel = self.panel else {
				self?.stopMotionTimer()
				return
			}
			let elapsed = CACurrentMediaTime() - startTime
			let progress = Self.criticallyDampedProgress(elapsed: elapsed, response: clampedResponse)
			let center = NSPoint(
				x: startCenter.x + (targetCenter.x - startCenter.x) * progress,
				y: startCenter.y + (targetCenter.y - startCenter.y) * progress
			)
			let origin = Self.pixelAlignedOrigin(
				forCenter: center,
				backingScaleFactor: self.currentBackingScaleFactor
			)
			livePanel.setFrameOrigin(origin)
			if alphaChanged {
				livePanel.alphaValue = startAlpha + (targetAlpha - startAlpha) * progress
			}

			let remainingDistance = totalDistance * (1.0 - progress)
			let alphaSettled = !alphaChanged || abs(livePanel.alphaValue - targetAlpha) <= 0.01
			if elapsed >= maxDuration || (progress >= 0.996 && remainingDistance <= 0.25 && alphaSettled) {
				self.stopMotionTimer()
				livePanel.setFrameOrigin(targetOrigin)
				if alphaChanged {
					livePanel.alphaValue = targetAlpha
				}
				completion()
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		motionTimer = timer
	}

	private func stopMotionTimer() {
		motionTimer?.invalidate()
		motionTimer = nil
	}

	private var currentBackingScaleFactor: CGFloat {
		if let scale = panel?.backingScaleFactor, scale > 0 {
			return scale
		}
		if let scale = attachedParentWindow?.backingScaleFactor, scale > 0 {
			return scale
		}
		return max(1.0, NSScreen.main?.backingScaleFactor ?? 2.0)
	}

	private func flushPendingLandingCompletion() {
		guard let finish = pendingLandingCompletion else { return }
		pendingLandingCompletion = nil
		finish()
	}

	private func cancelInFlightPanelAnimations(
		for panel: NSPanel,
		frame: NSRect? = nil,
		alpha: CGFloat? = nil
	) {
		stopMotionTimer()
		let resolvedFrame = frame ?? panel.frame
		let resolvedAlpha = alpha ?? panel.alphaValue
		panel.contentView?.layer?.removeAllAnimations()
		panel.setFrame(resolvedFrame, display: false)
		panel.alphaValue = resolvedAlpha
	}

	private func detachAndOrderOut() {
		stopMotionTimer()
		guard let panel else { return }
		cancelInFlightPanelAnimations(for: panel, alpha: 1.0)
		if let parent = attachedParentWindow {
			parent.removeChildWindow(panel)
			attachedParentWindow = nil
		}
		panelOrderedFront = false
		panel.orderOut(nil)
		panel.alphaValue = 1.0
		currentGrabOffsetInScreen = .zero
		targetGrabOffsetInScreen = .zero
		rawGrabOffsetInScreen = .zero
		var instant = Transaction()
		instant.disablesAnimations = true
		withTransaction(instant) {
			model.isLanding = false
			model.landingMetricsOverride = nil
			model.landingDepth = 0
			model.landingChrome = .floatingCard
			model.cardOpacity = 0.0
			model.descriptor = nil
		}
	}

	private func panelOrigin(forCursorInScreen screenPoint: NSPoint, grabOffset: CGSize) -> NSPoint {
		let center = NSPoint(
			x: screenPoint.x + grabOffset.width,
			y: screenPoint.y + grabOffset.height
		)
		return Self.pixelAlignedOrigin(
			forCenter: center,
			backingScaleFactor: currentBackingScaleFactor
		)
	}

	private func ensurePanel() -> DragPreviewPanel {
		if let panel {
			return panel
		}
		let newPanel = DragPreviewPanel(
			contentRect: NSRect(origin: .zero, size: Self.panelSize),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		newPanel.isOpaque = false
		newPanel.backgroundColor = .clear
		newPanel.hasShadow = false
		newPanel.ignoresMouseEvents = true
		newPanel.isReleasedWhenClosed = false
		newPanel.hidesOnDeactivate = false
		newPanel.animationBehavior = .none
		newPanel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

		let host = NSHostingView(rootView: DragPreviewCardView(model: model))
		if #available(macOS 13.0, *) { host.sizingOptions = [] }
		if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
		host.wantsLayer = true
		if #available(macOS 14.0, *) {
			host.clipsToBounds = false
		}
		host.layer?.backgroundColor = NSColor.clear.cgColor
		host.layer?.masksToBounds = false
		host.frame = NSRect(origin: .zero, size: Self.panelSize)
		host.autoresizingMask = [.width, .height]
		newPanel.contentView = host

		self.panel = newPanel
		self.hostingView = host
		return newPanel
	}

	deinit {
		pendingLandingCompletion = nil
		detachAndOrderOut()
	}
}

private struct DragPreviewCardView: View {
	@ObservedObject var model: DragPreviewModel

	var body: some View {
		ZStack {
			if let descriptor = model.descriptor {
				let colors = BrowserColors(isDark: descriptor.isDark)
				let box = model.landingMetricsOverride ?? DragPreviewPanelController.metrics(
					for: model.style,
					sidebarWidth: model.sidebarWidth,
					sourceWidth: model.sourceWidth,
					favoriteCount: model.favoriteCount,
					isDraggedFavorite: descriptor.isFavorite
				)

				cardBody(descriptor: descriptor, colors: colors, box: box)
					.scaleEffect(model.cardScale)
					.opacity(model.cardOpacity)
					.id(model.previewSessionToken)
			}
		}
		.frame(
			width: DragPreviewPanelController.panelSize.width,
			height: DragPreviewPanelController.panelSize.height
		)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	@ViewBuilder
	private func cardBody(
		descriptor: DragPreviewItemDescriptor,
		colors: BrowserColors,
		box: SidebarDragPreviewMetrics
	) -> some View {
		let surface = DragPreviewPanelController.resolvedSurfaceAppearance(
			style: model.style,
			scaleContext: model.scaleContext,
			isLifted: model.isLifted,
			isLanding: model.isLanding,
			landingChrome: model.landingChrome,
			theme: descriptor.activeTheme,
			isDark: colors.isDark
		)

		ZStack {
			if descriptor.isFolder {
				folderPillContent(descriptor: descriptor, colors: colors)
			} else {
				tabAndFavoriteMorphContent(
					descriptor: descriptor,
					colors: colors,
					box: box,
					style: model.style
				)
			}
		}
		.frame(width: box.width, height: box.height)
		.background(
			RoundedRectangle(cornerRadius: box.cornerRadius, style: .continuous)
				.fill(Color(nsColor: surface.fillColor))
		)
		.overlay(
			RoundedRectangle(cornerRadius: box.cornerRadius, style: .continuous)
				.strokeBorder(
					Color(nsColor: surface.borderColor),
					lineWidth: surface.borderWidth
				)
		)
		.shadow(
			color: Color.black.opacity(surface.shadowOpacity),
			radius: surface.shadowRadius,
			x: 0,
			y: surface.shadowY
		)
	}

	@ViewBuilder
	private func tabAndFavoriteMorphContent(
		descriptor: DragPreviewItemDescriptor,
		colors: BrowserColors,
		box: SidebarDragPreviewMetrics,
		style: SidebarDragPreviewStyle
	) -> some View {
		let isFavoriteTile = style == .favoriteTile
		let isCompact = style == .splitHalf
		let usesRestingInactiveInk = model.isLanding && model.landingChrome == .transparentRow
		let iconTint = usesRestingInactiveInk
			? colors.tabIcon
			: (colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
		let inkColor = Color(
			nsColor: usesRestingInactiveInk
				? colors.text
				: (colors.isDark ? colors.activeTabText : colors.text)
		)
		let leadingPadding: CGFloat = isCompact
			? 7
			: (10 + CGFloat(max(0, model.landingDepth)) * SidebarAppearance.folderIndentWidth)
		let trailingPadding: CGFloat = isCompact ? 7 : 10
		let iconSize: CGFloat = isFavoriteTile ? SidebarAppearance.favoriteIconSize : 16
		let iconCenterX: CGFloat = isFavoriteTile ? (box.width / 2) : (leadingPadding + 8)
		let titleLeading: CGFloat = leadingPadding + 16 + (isCompact ? 5 : 9)

		ZStack(alignment: .leading) {
			morphingTabIconView(
				descriptor: descriptor,
				isFavoriteTile: isFavoriteTile,
				isCompact: isCompact,
				iconTint: iconTint,
				inkColor: inkColor
			)
			.frame(width: iconSize, height: iconSize)
			.position(x: iconCenterX, y: box.height / 2)

			Text(descriptor.title.isEmpty ? "New Tab" : descriptor.title)
				.font(.system(size: isCompact ? 12.5 : 13, weight: .medium))
				.foregroundColor(inkColor)
				.lineLimit(1)
				.truncationMode(.tail)
				.frame(
					width: max(0, box.width - titleLeading - trailingPadding),
					alignment: .leading
				)
				.offset(x: titleLeading)
				.opacity(isFavoriteTile ? 0 : 1)
				.scaleEffect(isFavoriteTile ? 0.86 : 1.0, anchor: .leading)
		}
		.frame(width: box.width, height: box.height)
		.clipped()
	}

	@ViewBuilder
	private func morphingTabIconView(
		descriptor: DragPreviewItemDescriptor,
		isFavoriteTile: Bool,
		isCompact: Bool,
		iconTint: NSColor,
		inkColor: Color
	) -> some View {
		if let customIcon = descriptor.iconName, !customIcon.isEmpty {
			SidebarSpaceIconView(
				iconName: customIcon,
				size: isFavoriteTile ? 17 : (isCompact ? 13 : 13.5),
				weight: .medium,
				color: isFavoriteTile ? inkColor : Color(nsColor: iconTint)
			)
		} else if let favicon = descriptor.favicon {
			Image(nsImage: favicon)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.clipShape(RoundedRectangle(cornerRadius: isFavoriteTile ? 4.5 : 4, style: .continuous))
		} else {
			let monogram = descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines)
				.first.map { String($0).uppercased() } ?? "•"
			ZStack {
				Image(systemName: "globe")
					.font(.system(size: 13.5))
					.foregroundColor(Color(nsColor: iconTint))
					.opacity(isFavoriteTile ? 0 : 1)
				Text(monogram)
					.font(.system(size: 14, weight: .semibold, design: .rounded))
					.foregroundColor(inkColor)
					.opacity(isFavoriteTile ? 1 : 0)
			}
		}
	}

	@ViewBuilder
	private func folderPillContent(descriptor: DragPreviewItemDescriptor, colors: BrowserColors) -> some View {
		let customTint = SidebarAppearance.color(fromHex: descriptor.folderTintHex)
		let iconTint = customTint ?? (colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
		let textColor = Color(nsColor: colors.isDark ? colors.activeTabText : colors.text)

		HStack(spacing: 9) {
			if let customIcon = descriptor.iconName, !customIcon.isEmpty, customIcon != "folder" {
				SidebarSpaceIconView(
					iconName: customIcon,
					size: 14,
					weight: .regular,
					color: Color(nsColor: iconTint)
				)
				.frame(width: 17, height: 16)
			} else {
				ArcFolderIconView(
					isOpen: descriptor.isFolderOpen,
					colors: colors,
					tintColor: customTint
				)
			}

			Text(descriptor.title.isEmpty ? "Folder" : descriptor.title)
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(textColor)
				.lineLimit(1)
				.truncationMode(.tail)

			Spacer(minLength: 0)
		}
		.padding(.leading, 10 + CGFloat(max(0, model.landingDepth)) * SidebarAppearance.folderIndentWidth)
		.padding(.trailing, 8)
	}
}
