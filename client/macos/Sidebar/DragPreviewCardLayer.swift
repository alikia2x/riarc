import AppKit
import QuartzCore

// MARK: - Fixed-Frame Child NSPanel & Pure CALayer Canvas

final class DragPreviewOverlayPanel: NSPanel {
	private(set) var setFrameOriginCallCount = 0

	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

	override func setFrameOrigin(_ point: NSPoint) {
		setFrameOriginCallCount += 1
		super.setFrameOrigin(point)
	}

	func resetSetFrameOriginCount() { setFrameOriginCallCount = 0 }

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

final class DragPreviewCanvasView: NSView {
	let cardLayer = DragPreviewCardLayer()

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.addSublayer(cardLayer)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Pure CALayer Drag Preview Card (Zero NSHostingView)

final class DragPreviewCardLayer: CALayer {
	private struct IconRenderKey: Equatable {
		let iconName: String?
		let isFolder: Bool
		let isFolderOpen: Bool
		let folderTintHex: String?
		let isFavoriteTile: Bool
		let isCompact: Bool
		let hasFavicon: Bool
		let usesRestingInactiveInk: Bool
		let isDark: Bool
		let scaleHundredths: Int
	}

	private struct TitleRenderKey: Equatable {
		let title: String
		let isFolder: Bool
		let isCompact: Bool
		let usesRestingInactiveInk: Bool
		let isDark: Bool
		let widthPx: Int
		let scaleHundredths: Int
	}

	private let contentMaskLayer = CALayer()
	private let iconLayer = CALayer()
	private let titleLayer = CALayer()
	private var cachedIconKey: IconRenderKey?
	private var cachedTitleKey: TitleRenderKey?
	private weak var cachedFaviconRef: NSImage?

	override init() {
		super.init()
		configureLayers()
	}

	override init(layer: Any) { super.init(layer: layer) }
	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	private func configureLayers() {
		let noActions: [String: CAAction] = [
			"bounds": NSNull(), "position": NSNull(), "frame": NSNull(),
			"transform": NSNull(), "opacity": NSNull(), "cornerRadius": NSNull(),
			"backgroundColor": NSNull(), "borderColor": NSNull(), "borderWidth": NSNull(),
			"shadowOpacity": NSNull(), "shadowRadius": NSNull(), "shadowOffset": NSNull(),
			"shadowPath": NSNull(), "contents": NSNull(), "hidden": NSNull()
		]
		actions = noActions
		cornerCurve = .continuous
		masksToBounds = false
		shadowColor = NSColor.black.cgColor

		contentMaskLayer.actions = noActions
		contentMaskLayer.masksToBounds = true
		contentMaskLayer.cornerCurve = .continuous
		addSublayer(contentMaskLayer)

		iconLayer.actions = noActions
		iconLayer.contentsGravity = .resizeAspect
		contentMaskLayer.addSublayer(iconLayer)

		titleLayer.actions = noActions
		titleLayer.contentsGravity = .left
		contentMaskLayer.addSublayer(titleLayer)
	}

	func resetCachedContents() {
		cachedIconKey = nil
		cachedTitleKey = nil
		cachedFaviconRef = nil
		iconLayer.contents = nil
		titleLayer.contents = nil
	}

	/// Applies all layer geometry and chrome synchronously inside the caller's
	/// single `CATransaction.setDisableActions(true)` block.
	func applyFrame(
		centerInOverlay: CGPoint,
		box: SidebarDragPreviewMetrics,
		style: SidebarDragPreviewStyle,
		scale: CGFloat,
		opacity: CGFloat,
		titleOpacity: CGFloat,
		landingDepth: Int,
		usesRestingInactiveInk: Bool,
		surface: DragPreviewSurfaceAppearance,
		descriptor: DragPreviewItemDescriptor,
		backingScale: CGFloat
	) {
		let safeScale = max(1.0, backingScale)
		let cardBounds = CGRect(x: 0, y: 0, width: max(1, box.width), height: max(1, box.height))
		let radius = min(box.cornerRadius, min(cardBounds.width, cardBounds.height) * 0.5)

		contentsScale = safeScale
		contentMaskLayer.contentsScale = safeScale
		iconLayer.contentsScale = safeScale
		titleLayer.contentsScale = safeScale

		bounds = cardBounds
		position = centerInOverlay
		cornerRadius = radius
		transform = CATransform3DMakeScale(scale, scale, 1.0)
		self.opacity = Float(min(1, max(0, opacity)))

		backgroundColor = BrowserAppearance.resolveSRGB(surface.fillColor).cgColor
		borderColor = BrowserAppearance.resolveSRGB(surface.borderColor).cgColor
		borderWidth = surface.borderWidth
		shadowOpacity = Float(max(0, surface.shadowOpacity))
		shadowRadius = surface.shadowRadius
		shadowOffset = CGSize(width: 0, height: -surface.shadowY)
		shadowPath = CGPath(roundedRect: cardBounds, cornerWidth: radius, cornerHeight: radius, transform: nil)

		contentMaskLayer.frame = cardBounds
		contentMaskLayer.cornerRadius = radius

		let colors = BrowserColors(isDark: descriptor.isDark)
		let isFavoriteTile = (style == .favoriteTile)
		let isCompact = (style == .splitHalf)
		let scaleKey = Int((safeScale * 100).rounded())

		let leadingPadding: CGFloat = isCompact ? 7 : (10 + CGFloat(max(0, landingDepth)) * SidebarAppearance.folderIndentWidth)
		let trailingPadding: CGFloat = isCompact ? 7 : (descriptor.isFolder ? 8 : 10)
		let iconSize: CGFloat = descriptor.isFolder ? 16 : (isFavoriteTile ? SidebarAppearance.favoriteIconSize : 16)
		let iconCenterX: CGFloat = (isFavoriteTile && !descriptor.isFolder) ? (cardBounds.width * 0.5) : (leadingPadding + iconSize * 0.5)
		iconLayer.frame = CGRect(x: iconCenterX - iconSize * 0.5, y: (cardBounds.height - iconSize) * 0.5, width: iconSize, height: iconSize)

		let iconKey = IconRenderKey(
			iconName: descriptor.iconName, isFolder: descriptor.isFolder, isFolderOpen: descriptor.isFolderOpen,
			folderTintHex: descriptor.folderTintHex, isFavoriteTile: isFavoriteTile, isCompact: isCompact,
			hasFavicon: descriptor.favicon != nil, usesRestingInactiveInk: usesRestingInactiveInk,
			isDark: descriptor.isDark, scaleHundredths: scaleKey
		)
		if cachedIconKey != iconKey || cachedFaviconRef !== descriptor.favicon {
			cachedIconKey = iconKey
			cachedFaviconRef = descriptor.favicon
			iconLayer.contents = renderIconImage(
				descriptor: descriptor, colors: colors, isFavoriteTile: isFavoriteTile,
				usesRestingInactiveInk: usesRestingInactiveInk, pointSize: iconSize, scale: safeScale
			)
		}

		let titleLeading = leadingPadding + 16 + (isCompact ? 5 : 9)
		let titleWidth = max(0, cardBounds.width - titleLeading - trailingPadding)
		let titleHeight: CGFloat = 18
		titleLayer.frame = CGRect(x: titleLeading, y: (cardBounds.height - titleHeight) * 0.5, width: titleWidth, height: titleHeight)

		let effectiveTitleAlpha = descriptor.isFolder ? 1.0 : min(1, max(0, titleOpacity))
		titleLayer.opacity = Float(effectiveTitleAlpha)
		titleLayer.isHidden = effectiveTitleAlpha <= 0.01 || titleWidth < 4

		if !titleLayer.isHidden {
			let resolvedTitle = descriptor.title.isEmpty ? (descriptor.isFolder ? "Folder" : "New Tab") : descriptor.title
			let titleKey = TitleRenderKey(
				title: resolvedTitle, isFolder: descriptor.isFolder, isCompact: isCompact,
				usesRestingInactiveInk: usesRestingInactiveInk, isDark: descriptor.isDark,
				widthPx: Int(ceil(titleWidth * safeScale)), scaleHundredths: scaleKey
			)
			if cachedTitleKey != titleKey {
				cachedTitleKey = titleKey
				titleLayer.contents = renderTitleImage(
					text: resolvedTitle, isFolder: descriptor.isFolder, isCompact: isCompact,
					usesRestingInactiveInk: usesRestingInactiveInk, colors: colors,
					size: CGSize(width: titleWidth, height: titleHeight), scale: safeScale
				)
			}
		}
	}

	private func makeFlippedBitmap(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
		let pxW = max(1, Int(ceil(size.width * scale)))
		let pxH = max(1, Int(ceil(size.height * scale)))
		guard let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
			bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
			colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		) else { return nil }
		rep.size = size
		NSGraphicsContext.saveGraphicsState()
		defer { NSGraphicsContext.restoreGraphicsState() }
		guard let baseCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
		let cgCtx = baseCtx.cgContext
		cgCtx.translateBy(x: 0, y: size.height)
		cgCtx.scaleBy(x: 1, y: -1)
		NSGraphicsContext.current = NSGraphicsContext(cgContext: cgCtx, flipped: true)
		draw(cgCtx)
		return rep.cgImage
	}

	private func renderIconImage(
		descriptor: DragPreviewItemDescriptor,
		colors: BrowserColors,
		isFavoriteTile: Bool,
		usesRestingInactiveInk: Bool,
		pointSize: CGFloat,
		scale: CGFloat
	) -> CGImage? {
		makeFlippedBitmap(size: CGSize(width: pointSize, height: pointSize), scale: scale) { cgCtx in
			let rect = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
			if descriptor.isFolder {
				let customTint = SidebarAppearance.color(fromHex: descriptor.folderTintHex)
				let iconTint = customTint ?? (colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
				if let custom = descriptor.iconName?.trimmingCharacters(in: .whitespacesAndNewlines),
				   !custom.isEmpty, custom != "folder" {
					SidebarRowGlyphDrawing.drawIcon(customIconName: custom, favicon: nil, tint: iconTint, in: rect, ctx: cgCtx)
				} else if let img = NSImage(systemSymbolName: descriptor.isFolderOpen ? "folder.fill" : "folder", accessibilityDescription: nil) {
					SidebarRowGlyphDrawing.drawTintedSymbol(img, pointSize: 13.5, weight: .medium, color: BrowserAppearance.resolveSRGB(iconTint), in: rect)
				}
				return
			}
			let iconTint = usesRestingInactiveInk ? colors.tabIcon : (colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
			let inkColor = usesRestingInactiveInk ? colors.text : (colors.isDark ? colors.activeTabText : colors.text)
			if let custom = descriptor.iconName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
				SidebarRowGlyphDrawing.drawIcon(customIconName: custom, favicon: nil, tint: isFavoriteTile ? inkColor : iconTint, in: rect, ctx: cgCtx)
			} else if let favicon = descriptor.favicon {
				let radius: CGFloat = isFavoriteTile ? 4.5 : 4.0
				cgCtx.saveGState()
				cgCtx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
				cgCtx.clip()
				let fit = SidebarRowGlyphDrawing.aspectFitRect(for: favicon.size, inside: rect)
				let adaptMonochrome = FavoriteFaviconColorAnalyzer
					.monochromeTone(for: favicon)
					.needsTemplateAdaptation(isDarkSurface: colors.isDark)
				if adaptMonochrome {
					cgCtx.beginTransparencyLayer(in: fit, auxiliaryInfo: nil)
					favicon.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
					cgCtx.setBlendMode(.sourceAtop)
					cgCtx.setFillColor(BrowserAppearance.resolveSRGB(inkColor).cgColor)
					cgCtx.fill(fit)
					cgCtx.endTransparencyLayer()
				} else {
					favicon.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
				}
				cgCtx.restoreGState()
			} else if let globe = NSImage(systemSymbolName: SidebarFavicon.restingFallbackSymbol, accessibilityDescription: nil) {
				let symSize = isFavoriteTile ? SidebarFavicon.favoriteRestingSymbolSize : SidebarFavicon.tabRestingSymbolSize
				SidebarRowGlyphDrawing.drawTintedSymbol(
					globe, pointSize: symSize, weight: .regular,
					color: BrowserAppearance.resolveSRGB(iconTint).withAlphaComponent(SidebarFavicon.restingFallbackOpacity),
					in: rect
				)
			}
		}
	}

	private func renderTitleImage(
		text: String,
		isFolder: Bool,
		isCompact: Bool,
		usesRestingInactiveInk: Bool,
		colors: BrowserColors,
		size: CGSize,
		scale: CGFloat
	) -> CGImage? {
		makeFlippedBitmap(size: size, scale: scale) { _ in
			let font: NSFont = isFolder
				? .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .bold)
				: .systemFont(ofSize: isCompact ? 12.5 : 13.0, weight: .medium)
			let ink: NSColor = usesRestingInactiveInk ? colors.text : (colors.isDark ? colors.activeTabText : colors.text)
			let paragraph = NSMutableParagraphStyle()
			paragraph.lineBreakMode = .byTruncatingTail
			let attributed = NSAttributedString(
				string: text,
				attributes: [.font: font, .foregroundColor: BrowserAppearance.resolveSRGB(ink), .paragraphStyle: paragraph]
			)
			let measured = attributed.size()
			let drawRect = NSRect(x: 0, y: max(0, (size.height - measured.height) * 0.5), width: size.width, height: ceil(measured.height))
			attributed.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
		}
	}
}
