import AppKit

// MARK: - Drag Preview Value Types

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

// MARK: - Pure Static Geometry, Scale & Surface Style Helpers

extension DragPreviewOverlay {
	static func criticallyDampedProgress(elapsed: TimeInterval, response: TimeInterval) -> CGFloat {
		guard elapsed > 0 else { return 0 }
		let omega = (2.0 * Double.pi) / max(0.001, response)
		let wt = omega * elapsed
		return CGFloat(min(1.0, max(0.0, 1.0 - (1.0 + wt) * exp(-wt))))
	}

	static func pixelAlignedOrigin(
		forCenter center: NSPoint,
		panelSize: NSSize = panelSize,
		backingScaleFactor: CGFloat
	) -> NSPoint {
		let scale = max(1.0, backingScaleFactor)
		let rawX = center.x - panelSize.width * 0.5
		let rawY = center.y - panelSize.height * 0.5
		return NSPoint(x: (rawX * scale).rounded() / scale, y: (rawY * scale).rounded() / scale)
	}

	static func resolvedGrabOffsetInScreen(
		rawGrabOffset: CGSize,
		sourceSize: NSSize,
		cardMetrics: SidebarDragPreviewMetrics,
		cardScale: CGFloat
	) -> CGSize {
		let effectiveW = max(1, cardMetrics.width * cardScale)
		let effectiveH = max(1, cardMetrics.height * cardScale)
		let scaleX = min(1.0, effectiveW / max(1, sourceSize.width))
		let scaleY = min(1.0, effectiveH / max(1, sourceSize.height))
		let maxX = max(0, effectiveW * 0.5)
		let maxY = max(0, effectiveH * 0.5)
		return CGSize(
			width: max(-maxX, min(maxX, rawGrabOffset.width * scaleX)),
			height: max(-maxY, min(maxY, rawGrabOffset.height * scaleY))
		)
	}

	static func resolvedScale(
		for scaleContext: SidebarDragPreviewScaleContext,
		isLifted: Bool = true
	) -> CGFloat {
		_ = (scaleContext, isLifted)
		return 1.0
	}

	static func metrics(
		for style: SidebarDragPreviewStyle,
		sidebarWidth: CGFloat,
		sourceWidth: CGFloat? = nil,
		favoriteCount: Int,
		isDraggedFavorite: Bool
	) -> SidebarDragPreviewMetrics {
		let clampedWidth = max(160, sidebarWidth)
		let maxSafeWidth = Self.panelSize.width - Self.shadowPadding * 2
		switch style {
		case .tabPill, .folderPill:
			let defaultWidth = min(max(148, clampedWidth - SidebarAppearance.outerHorizontalPadding * 2), maxSafeWidth)
			let width = (sourceWidth ?? 0) >= 100 ? min(max(148, sourceWidth!), maxSafeWidth) : defaultWidth
			return SidebarDragPreviewMetrics(
				width: width,
				height: SidebarAppearance.rowHeight,
				cornerRadius: SidebarAppearance.rowRadius
			)
		case .favoriteTile:
			let gridWidth = max(1, clampedWidth - FavoritesCollectionView.horizontalPadding * 2)
			let slotCount = max(1, favoriteCount + (isDraggedFavorite ? 0 : 1))
			let columns = favoriteCount == 0
				? FavoritesCollectionView.columnCount(for: gridWidth)
				: FavoritesCollectionView.columnCount(for: slotCount, containerWidth: gridWidth)
			let spacing = SidebarAppearance.favoriteGridSpacing
			let rawWidth = (gridWidth - CGFloat(max(0, columns - 1)) * spacing) / CGFloat(max(1, columns))
			let maxPreviewWidth: CGFloat = favoriteCount == 0 ? 72 : min(gridWidth, maxSafeWidth)
			return SidebarDragPreviewMetrics(
				width: max(48, min(maxPreviewWidth, rawWidth)),
				height: SidebarAppearance.favoriteTileHeight,
				cornerRadius: SidebarAppearance.favoriteTileRadius
			)
		case .splitHalf:
			return SidebarDragPreviewMetrics(
				width: max(100, min(152, (clampedWidth - (SidebarAppearance.outerHorizontalPadding * 2 + 10)) * 0.5)),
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
		switch style {
		case .favoriteTile: baseWhite = isDark ? 0.34 : 1.0
		case .splitHalf: baseWhite = isDark ? 0.23 : 1.0
		case .tabPill, .folderPill: baseWhite = isDark ? 0.22 : 1.0
		}
		let alpha: CGFloat = isDark ? 0.92 : 0.96
		if theme.style != .default, let primary = theme.colors.first {
			let w: CGFloat = isDark ? 0.24 : 0.08
			let r = min(1, max(0, baseWhite * (1 - w) + CGFloat(primary.red) * w))
			let g = min(1, max(0, baseWhite * (1 - w) + CGFloat(primary.green) * w))
			let b = min(1, max(0, baseWhite * (1 - w) + CGFloat(primary.blue) * w))
			return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
		}
		return NSColor(srgbRed: baseWhite, green: baseWhite, blue: baseWhite, alpha: alpha)
	}

	static func resolvedBorderColor(for style: SidebarDragPreviewStyle, isDark: Bool) -> NSColor {
		switch style {
		case .favoriteTile:
			return isDark ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22) : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
		case .splitHalf:
			return isDark ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18) : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
		case .tabPill, .folderPill:
			return isDark ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16) : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09)
		}
	}

	static func borderWidth(for style: SidebarDragPreviewStyle) -> CGFloat {
		_ = style
		return 0.85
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
		_ = scaleContext
		let colors = BrowserColors(isDark: isDark)
		let floatingFill = resolvedFillColor(for: style, theme: theme, isDark: isDark)
		let floatingBorder = resolvedBorderColor(for: style, isDark: isDark)
		if isLanding {
			switch landingChrome {
			case .transparentRow:
				return DragPreviewSurfaceAppearance(
					fillColor: floatingFill.withAlphaComponent(0),
					borderColor: floatingBorder.withAlphaComponent(0),
					borderWidth: 0, shadowOpacity: 0, shadowRadius: 0, shadowY: 0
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
				let fill: NSColor = isActive ? (isDark ? colors.activeTabFill : NSColor(white: 1.0, alpha: 0.96)) : colors.location
				let border: NSColor = isActive
					? (isDark ? NSColor(white: 1.0, alpha: 0.20) : NSColor(white: 0.0, alpha: 0.10))
					: floatingBorder.withAlphaComponent(0)
				return DragPreviewSurfaceAppearance(
					fillColor: fill, borderColor: border,
					borderWidth: isActive ? 0.75 : 0,
					shadowOpacity: 0, shadowRadius: 0, shadowY: 0
				)
			case .floatingCard:
				break
			}
		}
		let shadowOpacity: Double = isLifted ? (isDark ? 0.40 : 0.17) : (isLanding ? (isDark ? 0.14 : 0.06) : (isDark ? 0.24 : 0.10))
		let shadowRadius: CGFloat = isLifted ? (style == .favoriteTile ? 14 : 12) : (isLanding ? 3 : 6)
		let shadowY: CGFloat = isLifted ? 6 : (isLanding ? 1 : 2)
		return DragPreviewSurfaceAppearance(
			fillColor: floatingFill,
			borderColor: floatingBorder,
			borderWidth: borderWidth(for: style),
			shadowOpacity: shadowOpacity,
			shadowRadius: shadowRadius,
			shadowY: shadowY
		)
	}

	static func screenContaining(point: NSPoint, fallbackScreen: NSScreen?) -> NSScreen? {
		if let match = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
			return match
		}
		return fallbackScreen ?? NSScreen.main
	}

	static func resolvedOverlayFrame(
		for parentWindow: NSWindow,
		sourceFrameInScreen: NSRect,
		currentCursorInScreen: NSPoint
	) -> NSRect {
		var frame = screenContaining(point: currentCursorInScreen, fallbackScreen: parentWindow.screen)?.frame
			?? parentWindow.frame.insetBy(dx: -300, dy: -200)
		let expandedParent = parentWindow.frame.insetBy(dx: -300, dy: -200)
		if !frame.contains(parentWindow.frame) {
			frame = frame.union(expandedParent)
		}
		let sourceSpan = sourceFrameInScreen.insetBy(dx: -300, dy: -200)
		let cursorSpan = NSRect(x: currentCursorInScreen.x - 400, y: currentCursorInScreen.y - 300, width: 800, height: 600)
		if !frame.contains(sourceFrameInScreen) { frame = frame.union(sourceSpan) }
		if !frame.contains(currentCursorInScreen) { frame = frame.union(cursorSpan) }
		return frame.integral
	}
}
