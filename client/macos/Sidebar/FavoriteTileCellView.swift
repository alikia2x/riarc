import AppKit
import QuartzCore

// MARK: - Pure-AppKit Favorite Tile Cell View

final class FavoriteTileCellView: NSView {
	let itemID: UUID
	private(set) var item: SidebarFavoriteItem?
	private(set) var isPlaceholderSlot: Bool = false
	private(set) var isActive: Bool = false
	private(set) var isHighlightedActive: Bool = false
	private(set) var isDraggedElsewhere: Bool = false
	private(set) var isHiddenForLanding: Bool = false
	private(set) var isHovered: Bool = false
	private(set) var isLiveSidebarItem: Bool = true
	private(set) var colors: BrowserColors = BrowserColors(isDark: false)

	var onToggleMute: ((UUID) -> Void)?
	var onMiddleClick: ((UUID) -> Void)?

	private let contentCanvas = FavoriteTileCanvasView()
	private let borderOverlayView = PassThroughLayerView()
	private let borderGradientLayer = CAGradientLayer()
	private let borderMaskLayer = CAShapeLayer()
	private let placeholderBorderLayer = CAShapeLayer()
	private let middleClickTarget: SidebarMiddleClickTargetView
	private let muteNoDragRegion = SidebarNoDragRegionView(frame: .zero)
	private let muteButton = NSButton(frame: .zero)

	override var isFlipped: Bool { true }
	override var acceptsFirstResponder: Bool { false }

	init(itemID: UUID) {
		self.itemID = itemID
		self.middleClickTarget = SidebarMiddleClickTargetView(
			itemID: itemID,
			supportsMiddleClick: true,
			isDraggable: true,
			isLiveSidebarItem: true,
			onMiddleClick: {}
		)
		super.init(frame: .zero)
		wantsLayer = true
		layer?.masksToBounds = false

		let nonAnimated: [String: CAAction] = [
			"bounds": NSNull(), "position": NSNull(), "frame": NSNull(),
			"path": NSNull(), "shadowPath": NSNull(), "colors": NSNull(), "hidden": NSNull()
		]
		layer?.actions = nonAnimated

		contentCanvas.wantsLayer = true
		contentCanvas.layer?.cornerRadius = SidebarAppearance.favoriteTileRadius
		contentCanvas.layer?.cornerCurve = .continuous
		contentCanvas.layer?.masksToBounds = true
		contentCanvas.layer?.actions = nonAnimated
		addSubview(contentCanvas)

		borderOverlayView.wantsLayer = true
		borderOverlayView.layer?.masksToBounds = false
		borderOverlayView.layer?.actions = nonAnimated
		addSubview(borderOverlayView)

		borderGradientLayer.type = .conic
		borderGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
		borderGradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
		borderGradientLayer.actions = nonAnimated
		borderGradientLayer.isHidden = true
		borderMaskLayer.fillColor = nil
		borderMaskLayer.strokeColor = NSColor.black.cgColor
		borderMaskLayer.actions = nonAnimated
		borderGradientLayer.mask = borderMaskLayer
		borderOverlayView.layer?.addSublayer(borderGradientLayer)

		placeholderBorderLayer.fillColor = nil
		placeholderBorderLayer.lineWidth = 0.75
		placeholderBorderLayer.actions = nonAnimated
		placeholderBorderLayer.isHidden = true
		borderOverlayView.layer?.addSublayer(placeholderBorderLayer)

		middleClickTarget.onMiddleClick = { [weak self] in
			guard let self else { return }
			self.onMiddleClick?(self.itemID)
		}
		addSubview(middleClickTarget)

		muteButton.isBordered = false
		muteButton.title = ""
		muteButton.imagePosition = .imageOnly
		muteButton.bezelStyle = .regularSquare
		muteButton.focusRingType = .none
		muteButton.wantsLayer = true
		muteButton.layer?.cornerRadius = 9
		muteButton.layer?.masksToBounds = true
		muteButton.target = self
		muteButton.action = #selector(handleMuteClicked)
		muteButton.isHidden = true
		muteNoDragRegion.isHidden = true
		addSubview(muteNoDragRegion)
		addSubview(muteButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	@objc private func handleMuteClicked() {
		onToggleMute?(itemID)
	}

	func configure(
		item: SidebarFavoriteItem?,
		isPlaceholderSlot: Bool,
		colors: BrowserColors,
		isActive: Bool,
		isHighlightedActive: Bool,
		isDraggedElsewhere: Bool,
		isHiddenForLanding: Bool,
		isHovered: Bool,
		isDraggable: Bool,
		isLiveSidebarItem: Bool,
		animated: Bool
	) {
		self.item = item
		self.isPlaceholderSlot = isPlaceholderSlot
		self.colors = colors
		self.isActive = isActive
		self.isHighlightedActive = isHighlightedActive
		self.isDraggedElsewhere = isDraggedElsewhere
		self.isHiddenForLanding = isHiddenForLanding
		self.isHovered = isHovered
		self.isLiveSidebarItem = isLiveSidebarItem

		middleClickTarget.supportsMiddleClick = !isPlaceholderSlot && item != nil
		middleClickTarget.isDraggable = !isPlaceholderSlot && isDraggable && item != nil
		middleClickTarget.isLiveSidebarItem = isLiveSidebarItem

		let showMute = !isPlaceholderSlot && (item?.isAudible == true || item?.isMuted == true)
		muteButton.isHidden = !showMute
		muteNoDragRegion.isHidden = !showMute
		if showMute, let item {
			let symbol = item.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
			let img = NSImage(systemSymbolName: symbol, accessibilityDescription: item.isMuted ? "Unmute Tab" : "Mute Tab")
			let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium)
			muteButton.image = img?.withSymbolConfiguration(cfg)
			muteButton.contentTintColor = item.isMuted ? colors.mutedText : colors.secondaryText
			muteButton.layer?.backgroundColor = colors.stage.withAlphaComponent(0.82).cgColor
			muteButton.setAccessibilityLabel(item.isMuted ? "Unmute Tab" : "Mute Tab")
		}

		updateAccessibility()
		applyVisualState(animated: animated)
	}

	func setHovered(_ hovered: Bool, animated: Bool) {
		guard isHovered != hovered else { return }
		isHovered = hovered
		applyVisualState(animated: animated)
	}

	func isPointInMuteButton(_ pointInCell: NSPoint) -> Bool {
		!muteButton.isHidden && muteButton.frame.contains(pointInCell)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let local = convert(point, from: superview)
		if !muteButton.isHidden && muteButton.frame.contains(local) {
			return muteButton
		}
		return nil
	}

	override func layout() {
		super.layout()
		contentCanvas.frame = bounds
		borderOverlayView.frame = bounds
		middleClickTarget.frame = bounds
		let muteSize: CGFloat = 18
		let muteFrame = NSRect(
			x: max(0, bounds.width - muteSize - 3),
			y: max(0, bounds.height - muteSize - 3),
			width: muteSize,
			height: muteSize
		)
		muteButton.frame = muteFrame
		muteNoDragRegion.frame = muteFrame
		updateBorderAndShadowGeometry()
	}

	private var activeAccentPalette: FavoriteTileAccentPalette {
		guard !isPlaceholderSlot,
		      isHighlightedActive,
		      item?.iconName?.isEmpty != false,
		      let favicon = item?.favicon else {
			return .neutral
		}
		return FavoriteFaviconColorAnalyzer.palette(for: favicon)
	}

	private var resolvedFillColor: NSColor {
		if isPlaceholderSlot {
			return colors.isDark
				? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.08)
				: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.055)
		}
		if isDraggedElsewhere {
			return colors.isDark ? NSColor(white: 1.0, alpha: 0.05) : NSColor(white: 0.0, alpha: 0.04)
		}
		if isHighlightedActive {
			if activeAccentPalette.isChromatic {
				return colors.isDark ? NSColor(white: 1.0, alpha: 0.28) : NSColor(white: 1.0, alpha: 0.93)
			}
			return colors.isDark ? colors.activeTabFill : NSColor(white: 1.0, alpha: 0.96)
		}
		return isHovered ? colors.locationHover : colors.location
	}

	private func applyVisualState(animated: Bool) {
		let palette = activeAccentPalette
		contentCanvas.item = isPlaceholderSlot ? nil : item
		contentCanvas.isPlaceholderSlot = isPlaceholderSlot
		contentCanvas.colors = colors
		contentCanvas.isHighlightedActive = isHighlightedActive
		contentCanvas.fillColor = resolvedFillColor
		contentCanvas.accentPalette = palette
		contentCanvas.needsDisplay = true

		let targetAlpha: CGFloat = isHiddenForLanding ? 0.0 : (isDraggedElsewhere ? 0.30 : 1.0)
		if animated && !isHiddenForLanding && !DesignTokens.Motion.reduceMotion && abs(alphaValue - targetAlpha) > 0.01 {
			NSAnimationContext.runAnimationGroup { ctx in
				ctx.duration = SidebarAppearance.hoverTransitionDuration
				ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
				self.animator().alphaValue = targetAlpha
			}
		} else {
			alphaValue = targetAlpha
		}
		updateBorderAndShadowGeometry()
	}

	private func updateBorderAndShadowGeometry() {
		let radius = SidebarAppearance.favoriteTileRadius
		let palette = activeAccentPalette

		if isPlaceholderSlot {
			borderGradientLayer.isHidden = true
			placeholderBorderLayer.isHidden = false
			placeholderBorderLayer.frame = bounds
			let inset = bounds.insetBy(dx: 0.375, dy: 0.375)
			placeholderBorderLayer.path = CGPath(roundedRect: inset, cornerWidth: max(0, radius - 0.375), cornerHeight: max(0, radius - 0.375), transform: nil)
			placeholderBorderLayer.strokeColor = (colors.isDark ? NSColor(white: 1.0, alpha: 0.14) : NSColor(white: 0.0, alpha: 0.08)).cgColor
			layer?.shadowOpacity = 0
		} else if isHighlightedActive {
			placeholderBorderLayer.isHidden = true
			borderGradientLayer.isHidden = false
			borderGradientLayer.frame = bounds
			borderGradientLayer.colors = palette.resolvedBorderCGColors(isDarkSurface: colors.isDark)
			let lineWidth: CGFloat = palette.isChromatic ? 1.85 : 1.25
			let inset = bounds.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
			let innerRadius = max(0, radius - lineWidth * 0.5)
			borderMaskLayer.frame = bounds
			borderMaskLayer.lineWidth = lineWidth
			borderMaskLayer.path = CGPath(roundedRect: inset, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)
			layer?.shadowColor = NSColor.black.cgColor
			layer?.shadowOpacity = colors.isDark ? 0.26 : 0.09
			layer?.shadowRadius = 5.0
			layer?.shadowOffset = CGSize(width: 0, height: -1.5)
			layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
		} else {
			placeholderBorderLayer.isHidden = true
			borderGradientLayer.isHidden = true
			layer?.shadowOpacity = 0
		}
	}

	private func updateAccessibility() {
		setAccessibilityElement(!isPlaceholderSlot)
		setAccessibilityRole(.button)
		guard let item, !isPlaceholderSlot else {
			setAccessibilityLabel("")
			setAccessibilitySelected(false)
			return
		}
		let label: String
		if !item.title.isEmpty {
			label = item.title
		} else if let url = URL(string: item.urlString), let host = url.host, !host.isEmpty {
			label = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		} else {
			label = item.urlString
		}
		setAccessibilityLabel(label)
		setAccessibilitySelected(isActive)
	}
}

private final class PassThroughLayerView: NSView {
	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Favorite Tile Content Canvas (Fill, Chromatic Tint & Centered Icon)

private final class FavoriteTileCanvasView: NSView {
	var item: SidebarFavoriteItem?
	var isPlaceholderSlot: Bool = false
	var colors: BrowserColors = BrowserColors(isDark: false)
	var isHighlightedActive: Bool = false
	var fillColor: NSColor = .clear
	var accentPalette: FavoriteTileAccentPalette = .neutral

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		ctx.saveGState()
		ctx.setFillColor(BrowserAppearance.resolveSRGB(fillColor).cgColor)
		ctx.fill(bounds)

		if !isPlaceholderSlot && isHighlightedActive,
		   let corners = accentPalette.resolvedInteriorCornerNSColors(isDarkSurface: colors.isDark) {
			drawLinear(from: corners.topLeading, to: corners.bottomTrailing, start: .zero, end: CGPoint(x: bounds.width, y: bounds.height), in: ctx)
			drawLinear(from: corners.topTrailing, to: corners.bottomLeading, start: CGPoint(x: bounds.width, y: 0), end: CGPoint(x: 0, y: bounds.height), in: ctx)
			drawLinear(from: NSColor(white: 1.0, alpha: colors.isDark ? 0.10 : 0.16), to: NSColor(white: 1.0, alpha: 0.0), start: CGPoint(x: bounds.midX, y: 0), end: CGPoint(x: bounds.midX, y: bounds.height), in: ctx)
		}
		ctx.restoreGState()

		guard !isPlaceholderSlot, let item else { return }
		drawCenteredIcon(for: item, in: ctx)
	}

	private func drawLinear(from startColor: NSColor, to endColor: NSColor, start: CGPoint, end: CGPoint, in ctx: CGContext) {
		let cgColors = [BrowserAppearance.resolveSRGB(startColor).cgColor, BrowserAppearance.resolveSRGB(endColor).cgColor] as CFArray
		guard let space = CGColorSpace(name: CGColorSpace.sRGB),
		      let gradient = CGGradient(colorsSpace: space, colors: cgColors, locations: [0.0, 1.0]) else { return }
		ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
	}

	private func drawCenteredIcon(for item: SidebarFavoriteItem, in ctx: CGContext) {
		let iconSize = SidebarAppearance.favoriteIconSize
		let iconRect = NSRect(
			x: ((bounds.width - iconSize) * 0.5).rounded(.toNearestOrAwayFromZero),
			y: ((bounds.height - iconSize) * 0.5).rounded(.toNearestOrAwayFromZero),
			width: iconSize,
			height: iconSize
		)
		let inkColor = isHighlightedActive ? colors.activeTabText : colors.text

		if let customIcon = item.iconName, !customIcon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			let icon = WorkspaceIconCodec.decode(customIcon).canonical
			let fill = BrowserAppearance.resolveSRGB(inkColor)
			switch icon {
			case .none:
				break
			case .custom(let custom):
				custom.draw(in: ctx, rect: iconRect, fillColor: fill.cgColor)
			case .symbol(let symbolName):
				if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: .symbol(symbolName)) {
					ArcSpaceIconGlyphRenderer.draw(icon: .symbol(symbolName), in: ctx, rect: iconRect, fillColor: fill.cgColor)
				} else if let symbolImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
					drawTintedSymbol(symbolImage, pointSize: 16, weight: .medium, color: fill, in: iconRect)
				} else {
					drawEmoji(symbolName, fontSize: 14.5, in: bounds)
				}
			case .emoji(let emojiText):
				drawEmoji(emojiText, fontSize: 14.5, in: bounds)
			case .raw(let rawText):
				if let symbolImage = NSImage(systemSymbolName: rawText, accessibilityDescription: nil) {
					drawTintedSymbol(symbolImage, pointSize: 16, weight: .medium, color: fill, in: iconRect)
				} else {
					drawEmoji(rawText, fontSize: 14.5, in: bounds)
				}
			}
			return
		}

		if let favicon = item.favicon {
			let adaptMonochrome = FavoriteFaviconColorAnalyzer
				.monochromeTone(for: favicon)
				.needsTemplateAdaptation(isDarkSurface: colors.isDark)
			let targetRect = aspectFitRect(for: favicon.size, inside: iconRect)
			if adaptMonochrome {
				let tinted = NSImage(size: targetRect.size, flipped: true) { drawRect in
					favicon.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
					BrowserAppearance.resolveSRGB(inkColor).set()
					drawRect.fill(using: .sourceAtop)
					return true
				}
				tinted.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
			} else {
				favicon.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
			}
			return
		}

		if let fallback = NSImage(systemSymbolName: SidebarFavicon.restingFallbackSymbol, accessibilityDescription: nil) {
			let tint = BrowserAppearance.resolveSRGB(isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
				.withAlphaComponent(SidebarFavicon.restingFallbackOpacity)
			drawTintedSymbol(fallback, pointSize: SidebarFavicon.favoriteRestingSymbolSize, weight: .regular, color: tint, in: iconRect)
		}
	}

	private func drawTintedSymbol(_ image: NSImage, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, in rect: NSRect) {
		let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
		let configured = image.withSymbolConfiguration(cfg) ?? image
		let targetRect = aspectFitRect(for: configured.size, inside: rect)
		let tinted = NSImage(size: targetRect.size, flipped: true) { drawRect in
			configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
			color.set()
			drawRect.fill(using: .sourceAtop)
			return true
		}
		tinted.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
	}

	private func drawEmoji(_ text: String, fontSize: CGFloat, in container: NSRect) {
		let str = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
		let size = str.size()
		str.draw(at: NSPoint(x: (container.width - size.width) * 0.5, y: (container.height - size.height) * 0.5))
	}

	private func aspectFitRect(for sourceSize: NSSize, inside bounds: NSRect) -> NSRect {
		guard sourceSize.width > 0, sourceSize.height > 0 else { return bounds }
		let scale = min(bounds.width / sourceSize.width, bounds.height / sourceSize.height)
		let w = sourceSize.width * scale
		let h = sourceSize.height * scale
		return NSRect(x: bounds.midX - w * 0.5, y: bounds.midY - h * 0.5, width: w, height: h)
	}
}
