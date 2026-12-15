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
	@Published var initialCardOffset: CGSize = .zero
	@Published var cardScale: CGFloat = 1.0
	@Published var cardOpacity: Double = 0.0
	@Published var isLifted: Bool = false
	@Published var isLanding: Bool = false
	@Published var landingAnimationDuration: TimeInterval = 0.24
	@Published var landingCardOffset: CGSize = .zero
	@Published var landingMetricsOverride: SidebarDragPreviewMetrics? = nil
	@Published var landingDepth: Int = 0
	@Published var landingChrome: DragPreviewLandingChrome = .floatingCard

	var activeCardOffset: CGSize {
		if isLanding {
			return landingCardOffset
		}
		switch style {
		case .favoriteTile:
			guard style == initialStyle, scaleContext == .compactDropZone else {
				return .zero
			}
			return CGSize(
				width: initialCardOffset.width * cardScale,
				height: initialCardOffset.height * cardScale
			)
		case .splitHalf:
			return .zero
		case .tabPill, .folderPill:
			guard style == initialStyle else {
				return .zero
			}
			switch scaleContext {
			case .standard:
				return initialCardOffset
			case .compactDropZone:
				return CGSize(
					width: initialCardOffset.width * cardScale,
					height: initialCardOffset.height * cardScale
				)
			case .intoFolder, .morphedTile, .splitTarget:
				return .zero
			}
		}
	}
}

final class DragPreviewPanelController {
	static let panelSize = NSSize(width: 480, height: 148)

	private let model = DragPreviewModel()
	private var panel: DragPreviewPanel?
	private var hostingView: NSHostingView<DragPreviewCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var dismissGeneration: UInt64 = 0
	private var sourceFrameInScreen: NSRect = .zero
	private var initialCardOffset: CGSize = .zero
	private var pendingLandingCompletion: (() -> Void)?
	var landingDuration: TimeInterval = 0.24
	var absorbDuration: TimeInterval = 0.20
	private(set) var isVisible = false
	private(set) var isLanding = false
	private(set) var activeLandingTarget: DragPreviewLandingTarget?
	private(set) var landingTargetPanelFrameInScreen: NSRect = .zero

	var isPanelOrderedFront: Bool {
		panel?.isVisible ?? false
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

	var currentCardOffset: CGSize {
		model.activeCardOffset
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
			let defaultWidth = min(max(148, clampedSidebarWidth - 20), 236)
			let resolvedWidth: CGFloat
			if let sourceWidth, sourceWidth >= 100 {
				resolvedWidth = min(max(148, sourceWidth), 268)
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
			let maxPreviewWidth: CGFloat = favoriteCount == 0 ? 72 : gridWidth
			return SidebarDragPreviewMetrics(
				width: max(48, min(maxPreviewWidth, rawTileWidth)),
				height: SidebarAppearance.favoriteTileHeight,
				cornerRadius: SidebarAppearance.favoriteTileRadius
			)
		case .splitHalf:
			return SidebarDragPreviewMetrics(
				width: max(100, min(152, (clampedSidebarWidth - 22) / 2)),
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
		dismissGeneration &+= 1
		isLanding = false
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()
		self.sourceFrameInScreen = sourceFrameInScreen

		let maxHorizontalOffset = (Self.panelSize.width - 60) / 2
		let maxVerticalOffset = (Self.panelSize.height - 44) / 2
		let rawDX = sourceFrameInScreen.midX - grabPointInScreen.x
		// AppKit screen Y increases upward; SwiftUI view Y increases downward.
		let rawDY = grabPointInScreen.y - sourceFrameInScreen.midY
		let clampedOffset = CGSize(
			width: max(-maxHorizontalOffset, min(maxHorizontalOffset, rawDX)),
			height: max(-maxVerticalOffset, min(maxVerticalOffset, rawDY))
		)
		self.initialCardOffset = clampedOffset

		let panel = ensurePanel()
		let targetOrigin = panelOrigin(forCursorInScreen: currentCursorInScreen)
		let targetFrame = NSRect(origin: targetOrigin, size: Self.panelSize)
		cancelInFlightPanelAnimations(for: panel, frame: targetFrame, alpha: 1.0)

		if attachedParentWindow !== parentWindow {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			parentWindow.addChildWindow(panel, ordered: .above)
			attachedParentWindow = parentWindow
		}

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let targetScale = Self.resolvedScale(for: initialScaleContext, isLifted: true)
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
			model.initialCardOffset = clampedOffset
			model.isLanding = false
			model.landingAnimationDuration = landingDuration
			model.landingCardOffset = .zero
			model.landingMetricsOverride = nil
			model.landingDepth = 0
			model.landingChrome = .floatingCard
			model.isLifted = false
			model.cardScale = reduceMotion ? targetScale : 0.99
			model.cardOpacity = reduceMotion ? 0.96 : 0.92
		}

		panel.setFrame(targetFrame, display: false)
		panel.alphaValue = 1.0
		panel.orderFront(nil)
		isVisible = true

		if reduceMotion {
			model.isLifted = true
		} else {
			let liftGeneration = dismissGeneration
			DispatchQueue.main.async { [weak self] in
				guard let self, self.isVisible, self.dismissGeneration == liftGeneration else { return }
				withAnimation(.spring(response: 0.20, dampingFraction: 0.82)) {
					self.model.isLifted = true
					self.model.cardScale = Self.resolvedScale(for: self.model.scaleContext, isLifted: true)
					self.model.cardOpacity = 0.96
				}
			}
		}
	}

	func updateCursorPosition(_ screenPoint: NSPoint) {
		guard isVisible, let panel else { return }
		panel.setFrameOrigin(panelOrigin(forCursorInScreen: screenPoint))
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
			withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
				apply()
			}
		}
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

		let currentOffset = model.activeCardOffset
		let duration: TimeInterval
		let targetStyle: SidebarDragPreviewStyle
		let targetScaleContext: SidebarDragPreviewScaleContext
		let targetScale: CGFloat
		let targetMetrics: SidebarDragPreviewMetrics?
		let targetDepth: Int
		let targetPanelAlpha: CGFloat
		let targetCardOpacity: Double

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

		case let .absorbIntoAnchor(style, _, absorbScale):
			duration = max(0.02, absorbDuration)
			targetStyle = style
			targetScaleContext = .compactDropZone
			targetScale = max(0.15, min(1.0, absorbScale))
			targetMetrics = nil
			targetDepth = 0
			targetPanelAlpha = 0.0
			targetCardOpacity = 0.0
		}

		// Keep offset unchanged during landing when the card fits cleanly inside the panel
		// so AppKit's frame animation drives pure 1:1 translation with zero cross-framework skew.
		let cardFitsWithCurrentOffset: Bool = {
			guard case .landOnItem = target.mode,
			      targetStyle == model.style,
			      let targetMetrics else {
				return false
			}
			let marginX: CGFloat = 20
			let marginY: CGFloat = 16
			return abs(currentOffset.width) + targetMetrics.width / 2 + marginX <= Self.panelSize.width / 2
				&& abs(currentOffset.height) + targetMetrics.height / 2 + marginY <= Self.panelSize.height / 2
		}()
		let targetOffset: CGSize = cardFitsWithCurrentOffset ? currentOffset : .zero

		let targetPanelCenterX = target.frameInScreen.midX - targetOffset.width
		let targetPanelCenterY = target.frameInScreen.midY + targetOffset.height
		let targetPanelFrame = NSRect(
			x: (targetPanelCenterX - Self.panelSize.width / 2).rounded(),
			y: (targetPanelCenterY - Self.panelSize.height / 2).rounded(),
			width: Self.panelSize.width,
			height: Self.panelSize.height
		)

		isLanding = true
		pendingLandingCompletion = completion
		landingTargetPanelFrameInScreen = targetPanelFrame

		if let updatedDescriptor {
			model.descriptor = updatedDescriptor
		}
		var seedLanding = Transaction()
		seedLanding.disablesAnimations = true
		withTransaction(seedLanding) {
			model.landingCardOffset = currentOffset
			model.landingAnimationDuration = duration
			model.landingChrome = .floatingCard
			model.isLanding = true
		}

		withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)) {
			model.landingCardOffset = targetOffset
			model.style = targetStyle
			model.scaleContext = targetScaleContext
			model.cardScale = targetScale
			model.landingMetricsOverride = targetMetrics
			model.landingDepth = targetDepth
			model.landingChrome = target.restingChrome
			model.isLifted = false
			model.cardOpacity = targetCardOpacity
		}

		let defersPanelOrderOut: Bool
		switch target.mode {
		case .landOnItem:
			defersPanelOrderOut = true
		case .absorbIntoAnchor:
			defersPanelOrderOut = false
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

		let frameChanged = abs(panel.frame.origin.x - targetPanelFrame.origin.x) >= 0.5
			|| abs(panel.frame.origin.y - targetPanelFrame.origin.y) >= 0.5
			|| abs(panel.frame.width - targetPanelFrame.width) >= 0.5
			|| abs(panel.frame.height - targetPanelFrame.height) >= 0.5
		let alphaChanged = targetPanelAlpha < 0.999

		if frameChanged || alphaChanged {
			NSAnimationContext.runAnimationGroup({ context in
				context.duration = duration
				context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
				if frameChanged {
					panel.animator().setFrame(targetPanelFrame, display: true)
				}
				if alphaChanged {
					panel.animator().alphaValue = targetPanelAlpha
				}
			}, completionHandler: {
				DispatchQueue.main.async(execute: finishLanding)
			})
		} else {
			DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finishLanding)
		}
	}

	func endPreview(committed: Bool, fadeInPlaceOnCancel: Bool = false, completion: (() -> Void)? = nil) {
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
				model.landingAnimationDuration = duration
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
				model.landingAnimationDuration = duration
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

		// Cancelled drag fallback when live source target wasn't resolved: glide smoothly back to source frame.
		let duration = max(0.02, landingDuration)
		let currentOffset = model.activeCardOffset
		let targetStyle = model.initialStyle
		let targetScaleContext = Self.defaultScaleContext(for: targetStyle)
		let targetOffset: CGSize = (targetStyle == .tabPill || targetStyle == .folderPill) ? initialCardOffset : .zero
		let targetCenterX = sourceFrameInScreen.midX - targetOffset.width
		let targetCenterY = sourceFrameInScreen.midY + targetOffset.height
		let targetOrigin = NSPoint(
			x: (targetCenterX - Self.panelSize.width / 2).rounded(),
			y: (targetCenterY - Self.panelSize.height / 2).rounded()
		)
		let targetFrame = NSRect(origin: targetOrigin, size: Self.panelSize)

		isLanding = true
		pendingLandingCompletion = completion
		landingTargetPanelFrameInScreen = targetFrame

		var seedLanding = Transaction()
		seedLanding.disablesAnimations = true
		withTransaction(seedLanding) {
			model.landingCardOffset = currentOffset
			model.landingAnimationDuration = duration
			model.isLanding = true
		}

		withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)) {
			model.landingCardOffset = targetOffset
			model.style = targetStyle
			model.scaleContext = targetScaleContext
			model.isLifted = false
			model.cardScale = 1.0
		}

		NSAnimationContext.runAnimationGroup({ context in
			context.duration = duration
			context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
			panel.animator().setFrame(targetFrame, display: true)
			panel.animator().alphaValue = 0.0
		}, completionHandler: { [weak self] in
			DispatchQueue.main.async {
				guard let self, self.dismissGeneration == generation else { return }
				self.isLanding = false
				let finish = self.pendingLandingCompletion
				self.pendingLandingCompletion = nil
				finish?()
				self.detachAndOrderOut()
			}
		})
	}

	func hideImmediately() {
		dismissGeneration &+= 1
		isVisible = false
		isLanding = false
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		flushPendingLandingCompletion()
		detachAndOrderOut()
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
		let resolvedFrame = frame ?? panel.frame
		let resolvedAlpha = alpha ?? panel.alphaValue
		NSAnimationContext.runAnimationGroup { context in
			context.duration = 0
			context.allowsImplicitAnimation = false
			panel.animator().setFrame(resolvedFrame, display: false)
			panel.animator().alphaValue = resolvedAlpha
		}
		panel.contentView?.layer?.removeAllAnimations()
		panel.setFrame(resolvedFrame, display: false)
		panel.alphaValue = resolvedAlpha
	}

	private func detachAndOrderOut() {
		guard let panel else { return }
		cancelInFlightPanelAnimations(for: panel, alpha: 1.0)
		if let parent = attachedParentWindow {
			parent.removeChildWindow(panel)
			attachedParentWindow = nil
		}
		panel.orderOut(nil)
		panel.alphaValue = 1.0
		var instant = Transaction()
		instant.disablesAnimations = true
		withTransaction(instant) {
			model.isLanding = false
			model.landingMetricsOverride = nil
			model.landingCardOffset = .zero
			model.landingDepth = 0
			model.landingChrome = .floatingCard
			model.cardOpacity = 0.0
			model.descriptor = nil
		}
	}

	private func panelOrigin(forCursorInScreen screenPoint: NSPoint) -> NSPoint {
		NSPoint(
			x: (screenPoint.x - Self.panelSize.width / 2).rounded(),
			y: (screenPoint.y - Self.panelSize.height / 2).rounded()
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
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var morphAnimationKey: String {
		let metricsTag = model.landingMetricsOverride.map {
			"\(Int($0.width.rounded()))x\(Int($0.height.rounded()))r\(Int($0.cornerRadius.rounded()))"
		} ?? "auto"
		return "\(model.style)|\(model.scaleContext)|\(model.favoriteCount)|\(model.isLanding)|\(metricsTag)|\(model.landingDepth)|\(model.landingChrome)"
	}

	private var morphAnimation: Animation? {
		guard !reduceMotion else { return nil }
		if model.isLanding {
			return .timingCurve(0.22, 1.0, 0.36, 1.0, duration: max(0.02, model.landingAnimationDuration))
		}
		return .spring(response: 0.24, dampingFraction: 0.82)
	}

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
					.offset(model.activeCardOffset)
					.animation(morphAnimation, value: morphAnimationKey)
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
		let iconSize: CGFloat = isFavoriteTile ? 19 : 16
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
