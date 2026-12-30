import AppKit
import CoreImage
import QuartzCore

// MARK: - Stationary Track View

final class SpaceBarTrackView: NSView {
	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

// MARK: - Pure-AppKit Space Slot View

final class SpaceBarSlotView: NSView {
	let spaceID: UUID
	let hoverPillOwnerID = UUID()

	var space: SidebarSpaceItem? {
		didSet {
			if oldValue != space {
				updateAccessibility()
				needsDisplay = true
			}
		}
	}
	var spaceIndex: Int = 0
	var compactAsDot: Bool = false {
		didSet {
			if oldValue != compactAsDot { needsDisplay = true }
		}
	}

	var onHoverChanged: ((Bool) -> Void)?
	var onRequestContextMenu: ((NSEvent) -> NSMenu?)?

	private var trackingArea: NSTrackingArea?
	private var isHovered = false
	private var colors = BrowserColors(isDark: false)
	private var theme: SpaceTheme = .default
	private var isCreatingSpace = false
	private var isDraggingSpace = false
	private var isBeingDragged = false
	private var isDragDropHovered = false
	private var isPopoverOpen = false

	override var isFlipped: Bool { true }

	init(spaceID: UUID) {
		self.spaceID = spaceID
		super.init(frame: .zero)
		wantsLayer = true
		layer?.cornerRadius = SpaceBarView.spaceButtonCornerRadius
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = false
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		trackingArea = installSpaceBarHoverTrackingArea(replacing: trackingArea)
	}

	override func mouseEntered(with event: NSEvent) {
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		onHoverChanged?(false)
	}

	override func menu(for event: NSEvent) -> NSMenu? {
		onRequestContextMenu?(event)
	}

	func setHovered(_ hovered: Bool, animated: Bool) {
		guard isHovered != hovered else { return }
		isHovered = hovered
		updateBackgroundFill(animated: animated)
		needsDisplay = true
	}

	func updateAppearance(
		colors: BrowserColors,
		theme: SpaceTheme,
		isCreatingSpace: Bool,
		isDraggingSpace: Bool,
		isBeingDragged: Bool,
		isDragDropHovered: Bool,
		isPopoverOpen: Bool
	) {
		self.colors = colors
		self.theme = theme
		self.isCreatingSpace = isCreatingSpace
		self.isDraggingSpace = isDraggingSpace
		self.isBeingDragged = isBeingDragged
		self.isDragDropHovered = isDragDropHovered
		self.isPopoverOpen = isPopoverOpen
		if isDraggingSpace && isHovered {
			isHovered = false
		}
		updateBackgroundFill(animated: !DesignTokens.Motion.reduceMotion)
		updateAccessibility()
		needsDisplay = true
	}

	private func updateAccessibility() {
		guard let space else { return }
		setAccessibilityLabel("\(space.name), \(space.profileName)")
		setAccessibilitySelected(space.isActive)
	}

	private var activeHighlighted: Bool {
		(space?.isActive ?? false) && !isCreatingSpace
	}

	private var resolvedBackgroundColor: NSColor {
		if isBeingDragged || isDragDropHovered || isPopoverOpen {
			return colors.selected
		}
		return (!isDraggingSpace && isHovered) ? colors.hover : .clear
	}

	private func updateBackgroundFill(animated: Bool) {
		animateSpaceBarBackgroundFill(
			to: resolvedBackgroundColor,
			animated: animated,
			animationKey: "spaceSlotBackground"
		)
	}

	// MARK: - Drawing

	override func draw(_ dirtyRect: NSRect) {
		guard let space, let ctx = NSGraphicsContext.current?.cgContext else { return }
		let icon = WorkspaceIconCodec.decode(space.iconName).canonical
		let hasCustomIcon = !icon.isEmpty
		let active = activeHighlighted
		let highlighted = isHovered || isDragDropHovered || isBeingDragged

		let baseColor = active
			? SpaceBarView.activeSpaceIconNSColor(colors: colors, theme: theme)
			: colors.text

		if !hasCustomIcon || compactAsDot {
			let dotSize: CGFloat = compactAsDot
				? min(5.5, max(4.5, bounds.width - 4))
				: SpaceBarView.iconlessDotDiameter
			let dotAlpha: CGFloat = active
				? 0.92
				: (highlighted ? 0.72 : (colors.isDark ? 0.26 : 0.28))
			let dotRect = CGRect(
				x: (bounds.width - dotSize) * 0.5,
				y: (bounds.height - dotSize) * 0.5,
				width: dotSize,
				height: dotSize
			)
			let fill = BrowserAppearance.resolveSRGB(baseColor).withAlphaComponent(dotAlpha)
			ctx.saveGState()
			ctx.setFillColor(fill.cgColor)
			ctx.fillEllipse(in: dotRect)
			ctx.restoreGState()
			return
		}

		let glyphSize = min(SpaceBarView.spaceIconGlyphSize, max(11.5, bounds.width - 7))
		let glyphRect = CGRect(
			x: (bounds.width - glyphSize) * 0.5,
			y: (bounds.height - glyphSize) * 0.5,
			width: glyphSize,
			height: glyphSize
		)
		let glyphAlpha: CGFloat = active ? 1.0 : (highlighted ? 0.88 : (colors.isDark ? 0.26 : 0.28))
		let fill = BrowserAppearance.resolveSRGB(baseColor).withAlphaComponent(glyphAlpha)

		switch icon {
		case .none:
			break
		case .custom(let customIcon):
			customIcon.draw(in: ctx, rect: glyphRect, fillColor: fill.cgColor)

		case .symbol(let symbolName):
			if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: .symbol(symbolName)) {
				ArcSpaceIconGlyphRenderer.draw(
					icon: .symbol(symbolName),
					in: ctx,
					rect: glyphRect,
					fillColor: fill.cgColor
				)
			} else if let symbolImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
				drawTintedSymbol(
					symbolImage,
					pointSize: glyphSize,
					weight: active ? .bold : .semibold,
					color: fill,
					in: ctx
				)
			} else {
				drawEmoji(symbolName, fontSize: max(10, glyphSize - 1.5), isActive: active, isHighlighted: highlighted, in: ctx)
			}

		case .emoji(let emojiText):
			drawEmoji(emojiText, fontSize: max(10, glyphSize - 1.5), isActive: active, isHighlighted: highlighted, in: ctx)

		case .raw(let rawText):
			if let symbolImage = NSImage(systemSymbolName: rawText, accessibilityDescription: nil) {
				drawTintedSymbol(
					symbolImage,
					pointSize: glyphSize,
					weight: active ? .bold : .semibold,
					color: fill,
					in: ctx
				)
			} else {
				drawEmoji(rawText, fontSize: max(10, glyphSize - 1.5), isActive: active, isHighlighted: highlighted, in: ctx)
			}
		}
	}

	private func drawTintedSymbol(
		_ baseImage: NSImage,
		pointSize: CGFloat,
		weight: NSFont.Weight,
		color: NSColor,
		in ctx: CGContext
	) {
		let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
		let configured = baseImage.withSymbolConfiguration(config) ?? baseImage
		let size = configured.size
		guard size.width > 0, size.height > 0 else { return }
		let drawRect = NSRect(
			x: (bounds.width - size.width) * 0.5,
			y: (bounds.height - size.height) * 0.5,
			width: size.width,
			height: size.height
		)
		var proposed = drawRect
		guard let cgImage = configured.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
			return
		}
		ctx.saveGState()
		// Flip locally to draw CGImage right-side-up inside our flipped NSView.
		ctx.translateBy(x: 0, y: drawRect.minY + drawRect.maxY)
		ctx.scaleBy(x: 1, y: -1)
		ctx.clip(to: drawRect, mask: cgImage)
		ctx.setFillColor(color.cgColor)
		ctx.fill(drawRect)
		ctx.restoreGState()
	}

	private func drawEmoji(
		_ text: String,
		fontSize: CGFloat,
		isActive: Bool,
		isHighlighted: Bool,
		in ctx: CGContext
	) {
		let alpha: CGFloat = isActive
			? 1.0
			: (isHighlighted ? 0.88 : (colors.isDark ? 0.58 : 0.50))
		let font = NSFont.systemFont(ofSize: fontSize)
		let attributed = NSAttributedString(string: text, attributes: [.font: font])
		let textSize = attributed.size()
		let drawPoint = NSPoint(
			x: (bounds.width - textSize.width) * 0.5,
			y: (bounds.height - textSize.height) * 0.5
		)
		let saturation = SpaceBarView.inactiveSpaceIconSaturation(isActive: isActive)
		if saturation >= 0.99 {
			ctx.saveGState()
			ctx.setAlpha(alpha)
			attributed.draw(at: drawPoint)
			ctx.restoreGState()
			return
		}

		// Render desaturated monochrome emoji for inactive Spaces matching Original Arc.
		let scale = max(1.0, window?.backingScaleFactor ?? 2.0)
		let pixelW = max(1, Int(ceil(bounds.width * scale)))
		let pixelH = max(1, Int(ceil(bounds.height * scale)))
		guard let offscreen = CGContext(
			data: nil,
			width: pixelW,
			height: pixelH,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else {
			ctx.saveGState()
			ctx.setAlpha(alpha)
			attributed.draw(at: drawPoint)
			ctx.restoreGState()
			return
		}
		offscreen.scaleBy(x: scale, y: scale)
		offscreen.translateBy(x: 0, y: bounds.height)
		offscreen.scaleBy(x: 1, y: -1)
		let prev = NSGraphicsContext.current
		NSGraphicsContext.current = NSGraphicsContext(cgContext: offscreen, flipped: true)
		attributed.draw(at: drawPoint)
		NSGraphicsContext.current = prev

		guard let cgImg = offscreen.makeImage() else { return }
		let ciImage = CIImage(cgImage: cgImg)
		let filter = CIFilter(name: "CIColorControls")
		filter?.setValue(ciImage, forKey: kCIInputImageKey)
		filter?.setValue(NSNumber(value: saturation), forKey: kCIInputSaturationKey)
		let finalCG: CGImage
		if let output = filter?.outputImage,
		   let rendered = Self.ciContext.createCGImage(output, from: ciImage.extent) {
			finalCG = rendered
		} else {
			finalCG = cgImg
		}
		ctx.saveGState()
		ctx.setAlpha(alpha)
		ctx.translateBy(x: 0, y: bounds.height)
		ctx.scaleBy(x: 1, y: -1)
		ctx.draw(finalCG, in: bounds)
		ctx.restoreGState()
	}

	private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
}
