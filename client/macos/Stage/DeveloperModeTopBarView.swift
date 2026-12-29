import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum DeveloperModeDevToolsPanel: Equatable, Sendable {
	case console
	case network
	case inspect
}

enum DeveloperModeSplitDirection: String, Equatable, CaseIterable, Sendable {
	case right
	case left
	case top
	case bottom

	var orientation: SplitOrientation {
		switch self {
		case .right, .left:
			return .horizontal
		case .top, .bottom:
			return .vertical
		}
	}

	var insertsBeforeAnchor: Bool {
		switch self {
		case .left, .top:
			return true
		case .right, .bottom:
			return false
		}
	}

	var menuTitle: String {
		switch self {
		case .right: return "Add Right Split"
		case .left: return "Add Left Split"
		case .top: return "Add Top Split"
		case .bottom: return "Add Bottom Split"
		}
	}
}

enum PortraitBackdropStyle: Equatable, Sendable {
	case black
	case gradient(hue: Double)
	case lightGray

	static let defaultGradientHue: Double = 0.56

	var clampedHue: Double {
		switch self {
		case .gradient(let hue):
			return min(1.0, max(0.0, hue))
		case .black, .lightGray:
			return Self.defaultGradientHue
		}
	}

	struct RGBAColor: Equatable, Sendable {
		let r: CGFloat
		let g: CGFloat
		let b: CGFloat
		let a: CGFloat

		var cgColor: CGColor {
			CGColor(srgbRed: r, green: g, blue: b, alpha: a)
		}

		var nsColor: NSColor {
			NSColor(srgbRed: r, green: g, blue: b, alpha: a)
		}

		var swiftUIColor: Color {
			Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
		}
	}

	struct MiniChromePalette: Equatable, Sendable {
		let barFill: RGBAColor
		let dotFill: RGBAColor
		let hairline: RGBAColor
		let cardBackground: RGBAColor
		let cardRim: RGBAColor
		let shadowAlpha: CGFloat
	}

	var usesDarkMiniChrome: Bool {
		self == .black
	}

	func miniChromePalette() -> MiniChromePalette {
		if usesDarkMiniChrome {
			return MiniChromePalette(
				barFill: RGBAColor(r: 0.16, g: 0.165, b: 0.185, a: 1.0),
				dotFill: RGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.28),
				hairline: RGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.10),
				cardBackground: RGBAColor(r: 0.11, g: 0.115, b: 0.13, a: 1.0),
				cardRim: RGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.14),
				shadowAlpha: 0.55
			)
		}
		return MiniChromePalette(
			barFill: RGBAColor(r: 0.97, g: 0.97, b: 0.98, a: 1.0),
			dotFill: RGBAColor(r: 0.78, g: 0.79, b: 0.82, a: 1.0),
			hairline: RGBAColor(r: 0.0, g: 0.0, b: 0.0, a: 0.08),
			cardBackground: RGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 1.0),
			cardRim: RGBAColor(r: 0.0, g: 0.0, b: 0.0, a: 0.10),
			shadowAlpha: 0.26
		)
	}

	private static func hsbToRGB(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> RGBAColor {
		let h = (hue.truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
		let c = brightness * saturation
		let x = c * (1.0 - abs(h.truncatingRemainder(dividingBy: 2.0) - 1.0))
		let m = brightness - c
		let (r1, g1, b1): (CGFloat, CGFloat, CGFloat)
		switch Int(floor(h)) % 6 {
		case 0: (r1, g1, b1) = (c, x, 0)
		case 1: (r1, g1, b1) = (x, c, 0)
		case 2: (r1, g1, b1) = (0, c, x)
		case 3: (r1, g1, b1) = (0, x, c)
		case 4: (r1, g1, b1) = (x, 0, c)
		default: (r1, g1, b1) = (c, 0, x)
		}
		return RGBAColor(r: r1 + m, g: g1 + m, b: b1 + m, a: 1.0)
	}

	func resolvedGradientRGBAColors() -> (topLeading: RGBAColor, bottomTrailing: RGBAColor) {
		switch self {
		case .black:
			return (
				RGBAColor(r: 0.08, g: 0.08, b: 0.09, a: 1.0),
				RGBAColor(r: 0.14, g: 0.14, b: 0.16, a: 1.0)
			)
		case .lightGray:
			return (
				RGBAColor(r: 0.89, g: 0.895, b: 0.91, a: 1.0),
				RGBAColor(r: 0.82, g: 0.83, b: 0.855, a: 1.0)
			)
		case .gradient(let rawHue):
			let hue = Self.sliderHue(forNormalizedPosition: rawHue)
			let secondaryHue = (hue + 0.055).truncatingRemainder(dividingBy: 1.0)
			let topLeading = Self.hsbToRGB(hue: CGFloat(hue), saturation: 0.44, brightness: 0.89)
			let bottomTrailing = Self.hsbToRGB(hue: CGFloat(secondaryHue), saturation: 0.62, brightness: 0.72)
			return (topLeading, bottomTrailing)
		}
	}

	func resolvedGradientColors() -> (topLeading: NSColor, bottomTrailing: NSColor) {
		let rgba = resolvedGradientRGBAColors()
		return (rgba.topLeading.nsColor, rgba.bottomTrailing.nsColor)
	}

	static func sliderHue(forNormalizedPosition rawPosition: Double) -> Double {
		// Maps left-to-right rainbow bar (pink -> magenta -> red -> orange -> yellow -> green -> cyan -> blue -> indigo).
		let t = min(1.0, max(0.0, rawPosition))
		let stops: [(pos: Double, hue: Double)] = [
			(0.00, 0.92),
			(0.16, 0.84),
			(0.30, 0.99),
			(0.45, 0.08),
			(0.58, 0.16),
			(0.72, 0.36),
			(0.84, 0.53),
			(0.94, 0.61),
			(1.00, 0.68)
		]
		for index in 0..<(stops.count - 1) {
			let a = stops[index]
			let b = stops[index + 1]
			if t >= a.pos && t <= b.pos {
				let span = max(0.0001, b.pos - a.pos)
				let frac = (t - a.pos) / span
				var dh = b.hue - a.hue
				if dh > 0.5 { dh -= 1.0 }
				if dh < -0.5 { dh += 1.0 }
				var value = (a.hue + dh * frac).truncatingRemainder(dividingBy: 1.0)
				if value < 0 { value += 1.0 }
				return value
			}
		}
		return 0.56
	}
}

enum PortraitCaptureComposer {
	struct Metrics: Equatable, Sendable {
		let scale: CGFloat
		let maxCardWidth: CGFloat
		let maxCardHeight: CGFloat
		let padding: CGFloat
		let cardCornerRadius: CGFloat
		let chromeHeight: CGFloat
		let dotDiameter: CGFloat
		let dotLeading: CGFloat
		let dotSpacing: CGFloat
		let hairlineHeight: CGFloat
		let shadowOffsetY: CGFloat
		let shadowBlur: CGFloat
		let borderWidth: CGFloat

		static func resolved(
			pixelWidth: CGFloat,
			pixelHeight: CGFloat,
			scaleFactor: CGFloat? = nil,
			basePadding: CGFloat = 72,
			baseCornerRadius: CGFloat = 22
		) -> Metrics {
			let scale: CGFloat
			if let scaleFactor {
				scale = min(3.0, max(1.0, scaleFactor))
			} else if pixelWidth >= 640 || pixelHeight >= 1100 {
				scale = 2.0
			} else {
				scale = 1.0
			}
			return Metrics(
				scale: scale,
				maxCardWidth: 920 * scale,
				maxCardHeight: 1280 * scale,
				padding: (basePadding * scale).rounded(),
				cardCornerRadius: (baseCornerRadius * scale).rounded(),
				chromeHeight: (28 * scale).rounded(),
				dotDiameter: (7 * scale).rounded(),
				dotLeading: (14 * scale).rounded(),
				dotSpacing: (12 * scale).rounded(),
				hairlineHeight: max(1, scale.rounded()),
				shadowOffsetY: -14 * scale,
				shadowBlur: 32 * scale,
				borderWidth: max(1, scale.rounded())
			)
		}
	}

	static func decodeCGImage(fromPNGData data: Data) -> CGImage? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
			return nil
		}
		return CGImageSourceCreateImageAtIndex(source, 0, nil)
	}

	static func renderPNG(
		from image: NSImage,
		backdrop: PortraitBackdropStyle,
		scaleFactor: CGFloat? = nil,
		padding: CGFloat = 72,
		cardCornerRadius: CGFloat = 22
	) -> Data? {
		guard let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
			return nil
		}
		return renderPNG(
			fromCGImage: cgSource,
			backdrop: backdrop,
			scaleFactor: scaleFactor,
			padding: padding,
			cardCornerRadius: cardCornerRadius
		)
	}

	static func renderPNG(
		fromPNGData pngData: Data,
		backdrop: PortraitBackdropStyle,
		scaleFactor: CGFloat? = nil,
		padding: CGFloat = 72,
		cardCornerRadius: CGFloat = 22
	) -> Data? {
		guard let cgSource = decodeCGImage(fromPNGData: pngData) else {
			return nil
		}
		return renderPNG(
			fromCGImage: cgSource,
			backdrop: backdrop,
			scaleFactor: scaleFactor,
			padding: padding,
			cardCornerRadius: cardCornerRadius
		)
	}

	static func renderPNG(
		fromCGImage cgSource: CGImage,
		backdrop: PortraitBackdropStyle,
		scaleFactor: CGFloat? = nil,
		padding: CGFloat = 72,
		cardCornerRadius: CGFloat = 22
	) -> Data? {
		let sourceWidth = CGFloat(cgSource.width)
		let sourceHeight = CGFloat(cgSource.height)
		guard sourceWidth > 0 && sourceHeight > 0 else { return nil }

		let metrics = Metrics.resolved(
			pixelWidth: sourceWidth,
			pixelHeight: sourceHeight,
			scaleFactor: scaleFactor,
			basePadding: padding,
			baseCornerRadius: cardCornerRadius
		)
		let scale = min(1.0, min(metrics.maxCardWidth / sourceWidth, metrics.maxCardHeight / sourceHeight))
		let contentWidth = max(120 * metrics.scale, (sourceWidth * scale).rounded())
		let contentHeight = max(120 * metrics.scale, (sourceHeight * scale).rounded())
		let cardWidth = contentWidth
		let cardHeight = contentHeight + metrics.chromeHeight

		let canvasWidth = Int((cardWidth + metrics.padding * 2).rounded())
		let canvasHeight = Int((cardHeight + metrics.padding * 2).rounded())
		guard canvasWidth > 0 && canvasHeight > 0 else { return nil }

		let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
		guard let ctx = CGContext(
			data: nil,
			width: canvasWidth,
			height: canvasHeight,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: colorSpace,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else {
			return nil
		}

		ctx.interpolationQuality = .high
		let fullRect = CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))

		// Backdrop gradient
		let palette = backdrop.resolvedGradientRGBAColors()
		let gradientColors = [palette.topLeading.cgColor, palette.bottomTrailing.cgColor] as CFArray
		if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: [0.0, 1.0]) {
			ctx.drawLinearGradient(
				gradient,
				start: CGPoint(x: 0, y: fullRect.maxY),
				end: CGPoint(x: fullRect.maxX, y: 0),
				options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
			)
		}

		let chromePalette = backdrop.miniChromePalette()
		let cardRect = CGRect(
			x: ((fullRect.width - cardWidth) / 2.0).rounded(),
			y: ((fullRect.height - cardHeight) / 2.0).rounded(),
			width: cardWidth,
			height: cardHeight
		)
		let cardPath = CGPath(
			roundedRect: cardRect,
			cornerWidth: metrics.cardCornerRadius,
			cornerHeight: metrics.cardCornerRadius,
			transform: nil
		)

		// Soft card drop shadow
		ctx.saveGState()
		ctx.setShadow(
			offset: CGSize(width: 0, height: metrics.shadowOffsetY),
			blur: metrics.shadowBlur,
			color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: chromePalette.shadowAlpha)
		)
		ctx.setFillColor(chromePalette.cardBackground.cgColor)
		ctx.addPath(cardPath)
		ctx.fillPath()
		ctx.restoreGState()

		// Clipped card interior
		ctx.saveGState()
		ctx.addPath(cardPath)
		ctx.clip()

		// Top mini window chrome bar (light or dark adapted to backdrop)
		let chromeRect = CGRect(
			x: cardRect.minX,
			y: cardRect.maxY - metrics.chromeHeight,
			width: cardRect.width,
			height: metrics.chromeHeight
		)
		ctx.setFillColor(chromePalette.barFill.cgColor)
		ctx.fill(chromeRect)

		let dotY = chromeRect.midY - metrics.dotDiameter / 2.0
		ctx.setFillColor(chromePalette.dotFill.cgColor)
		for index in 0..<3 {
			let dotX = chromeRect.minX + metrics.dotLeading + CGFloat(index) * metrics.dotSpacing
			ctx.fillEllipse(in: CGRect(x: dotX, y: dotY, width: metrics.dotDiameter, height: metrics.dotDiameter))
		}

		// Hairline under mini chrome
		ctx.setFillColor(chromePalette.hairline.cgColor)
		ctx.fill(CGRect(x: cardRect.minX, y: chromeRect.minY, width: cardRect.width, height: metrics.hairlineHeight))

		// Captured page content
		let contentRect = CGRect(
			x: cardRect.minX,
			y: cardRect.minY,
			width: contentWidth,
			height: contentHeight
		)
		ctx.draw(cgSource, in: contentRect)
		ctx.restoreGState()

		// Subtle card rim
		ctx.saveGState()
		ctx.addPath(cardPath)
		ctx.setStrokeColor(chromePalette.cardRim.cgColor)
		ctx.setLineWidth(metrics.borderWidth)
		ctx.strokePath()
		ctx.restoreGState()

		guard let outCG = ctx.makeImage() else { return nil }
		let mutableData = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(
			mutableData,
			UTType.png.identifier as CFString,
			1,
			nil
		) else {
			return nil
		}
		CGImageDestinationAddImage(destination, outCG, nil)
		guard CGImageDestinationFinalize(destination) else {
			return nil
		}
		return mutableData as Data
	}
}

final class DeveloperModeTopBarModel: ObservableObject {
	@Published var isPresented: Bool = false
	@Published var urlString: String = ""
	@Published var securityInfo: SDKSecurityInfo? = nil
	@Published var isDevToolsOpen: Bool = false
	@Published var activeDevToolsPanel: DeveloperModeDevToolsPanel? = nil
	@Published var isCapturing: Bool = false
	@Published var canCreateSplit: Bool = false
	@Published var portraitPreviewImage: NSImage? = nil
	@Published var isLoadingPortraitPreview: Bool = false
	@Published var portraitBackdrop: PortraitBackdropStyle = .gradient(hue: PortraitBackdropStyle.defaultGradientHue)
	@Published var isPortraitPopoverPresented: Bool = false
	@Published var isSiteControlsPopoverPresented: Bool = false
	@Published var colors: BrowserColors

	weak var sidebarModel: SidebarViewModel?
	var onEditURL: (() -> Void)?
	var onOpenSiteControls: (() -> Void)?
	var onCopyLink: (() -> Void)?
	var onRequestPortraitPreview: (() -> Void)?
	var onCopyPortraitPNG: ((PortraitBackdropStyle) -> Void)?
	var onSavePortraitPNG: ((PortraitBackdropStyle) -> Void)?
	var onCapturePortion: (() -> Void)?
	var onToggleConsole: (() -> Void)?
	var onToggleNetwork: (() -> Void)?
	var onInspectElement: (() -> Void)?
	var onAddSplit: ((DeveloperModeSplitDirection) -> Void)?

	init(
		colors: BrowserColors = BrowserAppearance.colors(
			for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
		)
	) {
		self.colors = colors
	}

	var displayURL: String {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? "about:blank" : trimmed
	}

	var securityPresentation: SiteSecurityPresentation {
		SiteSecurityPresentation.resolve(securityInfo: securityInfo, locationURL: displayURL)
	}

	var securitySymbolName: String {
		securityPresentation.symbol
	}

	var isSecurityWarning: Bool {
		securityPresentation.isWarning
	}
}

private struct DiagonalStripeBackgroundView: View {
	let isDark: Bool

	var body: some View {
		GeometryReader { geometry in
			let baseColor = isDark
				? Color(.sRGB, red: 0.145, green: 0.148, blue: 0.160, opacity: 1.0)
				: Color(.sRGB, red: 0.980, green: 0.980, blue: 0.985, opacity: 1.0)
			let stripeColor = isDark
				? Color.white.opacity(0.032)
				: Color.black.opacity(0.026)

			Canvas { context, size in
				context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(baseColor))
				let bandWidth: CGFloat = 18
				let step = bandWidth * 2
				let span = size.width + size.height + step * 2
				var x: CGFloat = -size.height - step
				while x < span {
					var path = Path()
					path.move(to: CGPoint(x: x, y: 0))
					path.addLine(to: CGPoint(x: x + bandWidth, y: 0))
					path.addLine(to: CGPoint(x: x + bandWidth + size.height, y: size.height))
					path.addLine(to: CGPoint(x: x + size.height, y: size.height))
					path.closeSubpath()
					context.fill(path, with: .color(stripeColor))
					x += step
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height)
		}
		.allowsHitTesting(false)
	}
}

private struct PortraitFrameIconView: View {
	let color: Color

	var body: some View {
		Canvas { context, size in
			let rect = CGRect(x: 1.25, y: 2.25, width: size.width - 2.5, height: size.height - 4.5)
			let framePath = Path(roundedRect: rect, cornerRadius: 2.4)
			context.stroke(framePath, with: .color(color), lineWidth: 1.35)

			// Subtle inner dots / landscape motif matching Arc's Portrait Mode glyph.
			let centerX = rect.midX
			let centerY = rect.midY
			let petalRadius: CGFloat = 1.65
			let offsets: [(CGFloat, CGFloat)] = [
				(0, -1.6),
				(1.6, 0),
				(0, 1.6),
				(-1.6, 0)
			]
			for (dx, dy) in offsets {
				let circle = Path(
					ellipseIn: CGRect(
						x: centerX + dx - petalRadius * 0.55,
						y: centerY + dy - petalRadius * 0.55,
						width: petalRadius * 1.1,
						height: petalRadius * 1.1
					)
				)
				context.fill(circle, with: .color(color))
			}

			let cornerDots: [(CGFloat, CGFloat)] = [
				(rect.minX + 3.0, rect.minY + 3.0),
				(rect.maxX - 3.0, rect.minY + 3.0),
				(rect.minX + 3.0, rect.maxY - 3.0),
				(rect.maxX - 3.0, rect.maxY - 3.0)
			]
			for (cx, cy) in cornerDots {
				let dot = Path(ellipseIn: CGRect(x: cx - 0.75, y: cy - 0.75, width: 1.5, height: 1.5))
				context.fill(dot, with: .color(color.opacity(0.65)))
			}
		}
		.frame(width: 17, height: 16)
	}
}

private struct InspectCrosshairIconView: View {
	let color: Color

	var body: some View {
		Canvas { context, size in
			let cx = size.width / 2.0
			let cy = size.height / 2.0
			let r: CGFloat = 5.0
			let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
			context.stroke(circle, with: .color(color), lineWidth: 1.35)

			var ticks = Path()
			ticks.move(to: CGPoint(x: cx, y: cy - r - 2.2))
			ticks.addLine(to: CGPoint(x: cx, y: cy - r + 1.4))
			ticks.move(to: CGPoint(x: cx, y: cy + r - 1.4))
			ticks.addLine(to: CGPoint(x: cx, y: cy + r + 2.2))
			ticks.move(to: CGPoint(x: cx - r - 2.2, y: cy))
			ticks.addLine(to: CGPoint(x: cx - r + 1.4, y: cy))
			ticks.move(to: CGPoint(x: cx + r - 1.4, y: cy))
			ticks.addLine(to: CGPoint(x: cx + r + 2.2, y: cy))
			context.stroke(ticks, with: .color(color), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

			let centerDot = Path(ellipseIn: CGRect(x: cx - 1.0, y: cy - 1.0, width: 2.0, height: 2.0))
			context.fill(centerDot, with: .color(color))
		}
		.frame(width: 16, height: 16)
	}
}

private struct SplitDirectionMenuIconView: View {
	let direction: DeveloperModeSplitDirection
	let color: Color

	var body: some View {
		Canvas { context, size in
			let strokeColor = color.opacity(0.72)
			let plusColor = color
			switch direction {
			case .right:
				let box = CGRect(x: 1.5, y: 2.5, width: 11, height: 11)
				context.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(strokeColor), lineWidth: 1.2)
				var split = Path()
				split.move(to: CGPoint(x: box.midX, y: box.minY))
				split.addLine(to: CGPoint(x: box.midX, y: box.maxY))
				context.stroke(split, with: .color(strokeColor), lineWidth: 1.0)
				drawPlus(in: &context, center: CGPoint(x: 15.0, y: 8.0), color: plusColor)
			case .left:
				let box = CGRect(x: 5.5, y: 2.5, width: 11, height: 11)
				context.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(strokeColor), lineWidth: 1.2)
				var split = Path()
				split.move(to: CGPoint(x: box.midX, y: box.minY))
				split.addLine(to: CGPoint(x: box.midX, y: box.maxY))
				context.stroke(split, with: .color(strokeColor), lineWidth: 1.0)
				drawPlus(in: &context, center: CGPoint(x: 3.0, y: 8.0), color: plusColor)
			case .top:
				let box = CGRect(x: 3.5, y: 4.5, width: 11, height: 10)
				context.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(strokeColor), lineWidth: 1.2)
				var split = Path()
				split.move(to: CGPoint(x: box.minX, y: box.midY))
				split.addLine(to: CGPoint(x: box.maxX, y: box.midY))
				context.stroke(split, with: .color(strokeColor), lineWidth: 1.0)
				drawPlus(in: &context, center: CGPoint(x: 9.0, y: 2.5), color: plusColor)
			case .bottom:
				let box = CGRect(x: 3.5, y: 1.5, width: 11, height: 10)
				context.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(strokeColor), lineWidth: 1.2)
				var split = Path()
				split.move(to: CGPoint(x: box.minX, y: box.midY))
				split.addLine(to: CGPoint(x: box.maxX, y: box.midY))
				context.stroke(split, with: .color(strokeColor), lineWidth: 1.0)
				drawPlus(in: &context, center: CGPoint(x: 9.0, y: 13.5), color: plusColor)
			}
		}
		.frame(width: 18, height: 16)
	}

	private func drawPlus(in context: inout GraphicsContext, center: CGPoint, color: Color) {
		var plus = Path()
		let arm: CGFloat = 2.6
		plus.move(to: CGPoint(x: center.x - arm, y: center.y))
		plus.addLine(to: CGPoint(x: center.x + arm, y: center.y))
		plus.move(to: CGPoint(x: center.x, y: center.y - arm))
		plus.addLine(to: CGPoint(x: center.x, y: center.y + arm))
		context.stroke(plus, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
	}
}

private struct DeveloperModeToolbarButton<Label: View>: View {
	let tooltip: ArcTooltipContent
	let accessibilityLabel: String
	let isDark: Bool
	let isActive: Bool
	let enabled: Bool
	let tooltipEnabled: Bool
	let action: () -> Void
	@ViewBuilder let label: () -> Label

	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			label()
				.frame(width: 28, height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(buttonFill)
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.opacity(enabled ? 1.0 : 0.36)
		.onHover { isHovered = $0 }
		.arcHoverTransition(value: isHovered)
		.arcPillTooltip(tooltip, isHovered: isHovered, enabled: enabled && tooltipEnabled)
		.accessibilityLabel(Text(accessibilityLabel))
	}

	private var buttonFill: Color {
		if isActive {
			return isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.09)
		}
		if isHovered && enabled {
			return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.065)
		}
		return .clear
	}
}

private struct DeveloperModeHairline: View {
	let isDark: Bool

	var body: some View {
		Rectangle()
			.fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.15))
			.frame(width: 1, height: 16)
			.padding(.horizontal, 4)
	}
}

struct DeveloperModeTopBarView: View {
	static let barHeight: CGFloat = 36

	@ObservedObject var model: DeveloperModeTopBarModel
	@State private var copiedRecently = false
	@State private var showingSplitOptions = false
	@State private var securityBadgeHovered = false
	@State private var urlHovered = false

	private var isDark: Bool {
		model.colors.isDark
	}

	private var primaryInk: Color {
		isDark ? Color.white.opacity(0.90) : Color(white: 0.11)
	}

	private var subtleInk: Color {
		isDark ? Color.white.opacity(0.72) : Color(white: 0.22)
	}

	var body: some View {
		ZStack(alignment: .bottom) {
			DiagonalStripeBackgroundView(isDark: isDark)

			HStack(spacing: 10) {
				// Left: clickable security badge (Site Control Center) + clickable monospace URL (inline edit)
				HStack(spacing: 4) {
					Button {
						let opening = !model.isSiteControlsPopoverPresented
						if opening {
							model.onOpenSiteControls?()
						}
						model.isSiteControlsPopoverPresented = opening
					} label: {
						Image(systemName: model.securitySymbolName)
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(model.isSecurityWarning ? .orange : primaryInk)
							.frame(width: 22, height: 22)
							.background(
								RoundedRectangle(cornerRadius: 5, style: .continuous)
									.fill(
										model.isSiteControlsPopoverPresented
											? (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.09))
											: (securityBadgeHovered
												? (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.065))
												: .clear)
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { securityBadgeHovered = $0 }
					.arcHoverTransition(value: securityBadgeHovered)
					.arcPillTooltip(
						ArcTooltipContent(title: "\(model.securityPresentation.label) — Site Controls"),
						isHovered: securityBadgeHovered,
						enabled: !model.isSiteControlsPopoverPresented
					)
					.accessibilityLabel(Text("\(model.securityPresentation.label), Site Controls"))
					.popover(isPresented: $model.isSiteControlsPopoverPresented, arrowEdge: .bottom) {
						if let sidebarModel = model.sidebarModel {
							let theme = sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
							SidebarSiteControlsView(
								model: sidebarModel,
								isPresented: $model.isSiteControlsPopoverPresented
							)
							.sidebarPopoverAppearance(for: theme)
						}
					}

					Button {
						model.onEditURL?()
					} label: {
						Text(model.displayURL)
							.font(.system(size: 12, weight: .regular, design: .monospaced))
							.foregroundColor(primaryInk)
							.lineLimit(1)
							.truncationMode(.tail)
							.padding(.horizontal, 6)
							.frame(height: 24, alignment: .leading)
							.frame(maxWidth: .infinity, alignment: .leading)
							.background(
								RoundedRectangle(cornerRadius: 5, style: .continuous)
									.fill(
										urlHovered
											? (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
											: .clear
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { urlHovered = $0 }
					.arcHoverTransition(value: urlHovered)
					.help("Edit URL")
					.accessibilityLabel(Text("Address: \(model.displayURL)"))
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				// Right: grouped developer & capture tools
				HStack(spacing: 2) {
					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent(title: "Copy Link"),
						accessibilityLabel: "Copy Link",
						isDark: isDark,
						isActive: false,
						enabled: !model.urlString.isEmpty,
						tooltipEnabled: true
					) {
						model.onCopyLink?()
						copiedRecently = true
						DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
							copiedRecently = false
						}
					} label: {
						Image(systemName: copiedRecently ? "checkmark" : "link")
							.font(.system(size: 13.5, weight: .medium))
							.foregroundColor(primaryInk)
					}

					DeveloperModeHairline(isDark: isDark)

					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent(title: "Capture in Portrait Mode"),
						accessibilityLabel: "Capture in Portrait Mode",
						isDark: isDark,
						isActive: model.isPortraitPopoverPresented,
						enabled: true,
						tooltipEnabled: !model.isPortraitPopoverPresented
					) {
						let opening = !model.isPortraitPopoverPresented
						model.isPortraitPopoverPresented = opening
						if opening {
							model.onRequestPortraitPreview?()
						}
					} label: {
						PortraitFrameIconView(color: primaryInk)
					}
					.popover(isPresented: $model.isPortraitPopoverPresented, arrowEdge: .bottom) {
						PortraitModeCapturePopoverView(model: model)
							.sidebarPopoverAppearance(isDark: isDark)
					}

					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent.action(
							"Capture a portion of this page",
							commandID: "capturePortion",
							fallbackCommand: .capturePortion
						),
						accessibilityLabel: "Capture a portion of this page",
						isDark: isDark,
						isActive: model.isCapturing,
						enabled: true,
						tooltipEnabled: true
					) {
						model.onCapturePortion?()
					} label: {
						Image(systemName: "camera")
							.font(.system(size: 13.5, weight: .medium))
							.foregroundColor(primaryInk)
					}

					DeveloperModeHairline(isDark: isDark)

					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent.action(
							"Toggle Console",
							commandID: "toggleConsole",
							fallbackCommand: .toggleConsole
						),
						accessibilityLabel: "Toggle Console",
						isDark: isDark,
						isActive: false,
						enabled: true,
						tooltipEnabled: true
					) {
						model.onToggleConsole?()
					} label: {
						Image(systemName: "terminal")
							.font(.system(size: 13, weight: .medium))
							.foregroundColor(primaryInk)
					}

					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent(title: "Toggle Network Panel"),
						accessibilityLabel: "Toggle Network Panel",
						isDark: isDark,
						isActive: false,
						enabled: true,
						tooltipEnabled: true
					) {
						model.onToggleNetwork?()
					} label: {
						Image(systemName: "globe")
							.font(.system(size: 13.5, weight: .medium))
							.foregroundColor(primaryInk)
					}

					DeveloperModeToolbarButton(
						tooltip: ArcTooltipContent.action(
							"Inspect Element",
							commandID: "inspectElement",
							fallbackCommand: .inspectElement
						),
						accessibilityLabel: "Inspect Element",
						isDark: isDark,
						isActive: false,
						enabled: true,
						tooltipEnabled: true
					) {
						model.onInspectElement?()
					} label: {
						InspectCrosshairIconView(color: primaryInk)
					}

					DeveloperModeHairline(isDark: isDark)

					DeveloperModeSplitOptionsMenuButton(
						canCreateSplit: model.canCreateSplit,
						isDark: isDark,
						onAddSplit: { direction in
							model.onAddSplit?(direction)
						}
					)
					.frame(width: 28, height: 26)
				}
			}
			.padding(.leading, 14)
			.padding(.trailing, 10)
			.frame(height: Self.barHeight)

			Rectangle()
				.fill(isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09))
				.frame(height: 0.75)
		}
		.frame(height: Self.barHeight)
	}
}

private final class DeveloperModeSplitMenuProxy: NSObject {
	private let action: () -> Void

	init(action: @escaping () -> Void) {
		self.action = action
	}

	@objc func perform(_ sender: Any?) {
		action()
	}
}

private struct DeveloperModeSplitOptionsMenuButton: NSViewRepresentable {
	let canCreateSplit: Bool
	let isDark: Bool
	let onAddSplit: (DeveloperModeSplitDirection) -> Void

	func makeNSView(context: Context) -> DeveloperModeSplitOptionsNSView {
		let view = DeveloperModeSplitOptionsNSView()
		apply(to: view)
		return view
	}

	func updateNSView(_ nsView: DeveloperModeSplitOptionsNSView, context: Context) {
		apply(to: nsView)
	}

	static func dismantleNSView(_ nsView: DeveloperModeSplitOptionsNSView, coordinator: ()) {
		nsView.cleanup()
	}

	private func apply(to view: DeveloperModeSplitOptionsNSView) {
		view.canCreateSplit = canCreateSplit
		view.isDark = isDark
		view.onAddSplit = onAddSplit
	}
}

private final class DeveloperModeSplitOptionsNSView: NSView {
	private static var retainedProxiesKey: UInt8 = 0
	private let ownerID = UUID()
	private let iconView = NSImageView()
	private var trackingArea: NSTrackingArea?

	var canCreateSplit: Bool = false {
		didSet { updateVisuals() }
	}
	var isDark: Bool = false {
		didSet { updateVisuals() }
	}
	var onAddSplit: ((DeveloperModeSplitDirection) -> Void)?

	private var isHovered = false {
		didSet { updateVisuals() }
	}
	private var isMenuOpen = false {
		didSet { updateVisuals() }
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 26))
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.cornerCurve = .continuous

		iconView.imageAlignment = .alignCenter
		iconView.imageScaling = .scaleNone
		if let symbol = NSImage(systemSymbolName: "square.split.2x1", accessibilityDescription: "Split View Options") {
			let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			iconView.image = configured
		}
		addSubview(iconView)

		setAccessibilityElement(true)
		setAccessibilityRole(.popUpButton)
		setAccessibilityLabel("Split View Options")
		updateVisuals()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override var intrinsicContentSize: NSSize {
		NSSize(width: 28, height: 26)
	}

	override func layout() {
		super.layout()
		iconView.frame = bounds
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			cleanup()
		}
	}

	func cleanup() {
		isHovered = false
		isMenuOpen = false
		ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		guard canCreateSplit, !isMenuOpen else { return }
		ArcTooltipController.shared.scheduleShow(
			ownerID: ownerID,
			content: ArcTooltipContent(title: "Split View Options"),
			anchorView: self
		)
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
	}

	override func mouseDown(with event: NSEvent) {
		guard canCreateSplit else { return }
		ArcTooltipController.shared.hideImmediately()
		presentNativeMenu()
	}

	override func accessibilityPerformPress() -> Bool {
		guard canCreateSplit else { return false }
		presentNativeMenu()
		return true
	}

	func buildNativeSplitMenu() -> NSMenu {
		let menu = NSMenu(title: "Split View Options")
		menu.autoenablesItems = false
		var proxies: [DeveloperModeSplitMenuProxy] = []

		func addItem(_ direction: DeveloperModeSplitDirection, symbol: String) {
			let proxy = DeveloperModeSplitMenuProxy { [weak self] in
				self?.onAddSplit?(direction)
			}
			proxies.append(proxy)
			let item = NSMenuItem(
				title: direction.menuTitle,
				action: #selector(DeveloperModeSplitMenuProxy.perform(_:)),
				keyEquivalent: ""
			)
			item.target = proxy
			item.isEnabled = canCreateSplit
			if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: direction.menuTitle) {
				let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
				let configured = image.withSymbolConfiguration(config) ?? image
				configured.isTemplate = true
				item.image = configured
			}
			menu.addItem(item)
		}

		addItem(.right, symbol: "square.split.2x1")
		addItem(.left, symbol: "square.split.2x1")
		menu.addItem(.separator())
		addItem(.top, symbol: "square.split.1x2")
		addItem(.bottom, symbol: "square.split.1x2")

		objc_setAssociatedObject(menu, &Self.retainedProxiesKey, proxies, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
		return menu
	}

	private func presentNativeMenu() {
		let menu = buildNativeSplitMenu()
		isMenuOpen = true
		menu.update()
		let menuWidth = menu.size.width
		let anchorX: CGFloat
		if menuWidth > 0, window != nil {
			let buttonMaxXInWindow = convert(NSPoint(x: bounds.maxX, y: 0), to: nil).x
			anchorX = (buttonMaxXInWindow - menuWidth >= 8) ? (bounds.maxX - menuWidth) : bounds.minX
		} else {
			anchorX = bounds.minX
		}
		menu.popUp(positioning: nil, at: NSPoint(x: anchorX, y: -4), in: self)
		isMenuOpen = false
		isHovered = false
	}

	private func updateVisuals() {
		let primary = isDark ? NSColor(white: 1.0, alpha: 0.90) : NSColor(white: 0.11, alpha: 1.0)
		iconView.contentTintColor = primary
		alphaValue = canCreateSplit ? 1.0 : 0.36
		if isMenuOpen {
			layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.16) : NSColor(white: 0.0, alpha: 0.09)).cgColor
		} else if isHovered && canCreateSplit {
			layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.10) : NSColor(white: 0.0, alpha: 0.065)).cgColor
		} else {
			layer?.backgroundColor = NSColor.clear.cgColor
		}
	}
}

struct PortraitModeCapturePopoverView: View {
	@ObservedObject var model: DeveloperModeTopBarModel
	@State private var headerButtonHovered = false

	private var backdropGradient: LinearGradient {
		let colors = model.portraitBackdrop.resolvedGradientColors()
		return LinearGradient(
			colors: [Color(nsColor: colors.topLeading), Color(nsColor: colors.bottomTrailing)],
			startPoint: .topLeading,
			endPoint: .bottomTrailing
		)
	}

	var body: some View {
		VStack(spacing: 10) {
			Button {
				model.onCopyPortraitPNG?(model.portraitBackdrop)
				model.isPortraitPopoverPresented = false
			} label: {
				Text("Capture in Portrait Mode")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(.primary)
					.frame(maxWidth: .infinity)
					.frame(height: 36)
					.background(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(Color(nsColor: .controlBackgroundColor).opacity(headerButtonHovered ? 1.0 : 0.92))
					)
					.overlay(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.strokeBorder(
								headerButtonHovered
									? Color.accentColor.opacity(0.65)
									: Color.primary.opacity(0.12),
								lineWidth: headerButtonHovered ? 1.5 : 0.75
							)
					)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { headerButtonHovered = $0 }
			.accessibilityLabel(Text("Capture in Portrait Mode"))

			// Live framed preview stage matching exported Portrait PNG
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(backdropGradient)

				if model.isLoadingPortraitPreview && model.portraitPreviewImage == nil {
					ProgressView()
						.controlSize(.small)
				} else if let preview = model.portraitPreviewImage {
					PortraitPreviewDeviceCard(image: preview, backdrop: model.portraitBackdrop)
						.padding(.horizontal, 26)
						.padding(.top, 14)
						.padding(.bottom, 22)
				} else {
					VStack(spacing: 5) {
						Image(systemName: "photo")
							.font(.system(size: 18, weight: .regular))
							.foregroundColor(model.portraitBackdrop == .lightGray ? Color.black.opacity(0.60) : Color.white.opacity(0.82))
						Text("Preparing Portrait Preview")
							.font(.system(size: 11, weight: .medium))
							.foregroundColor(model.portraitBackdrop == .lightGray ? Color.black.opacity(0.68) : Color.white.opacity(0.84))
					}
				}
			}
			.frame(height: 146)
			.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
			)

			// Backdrop selector row: Black swatch + rainbow hue gradient slider + Light Gray swatch
			HStack(spacing: 10) {
				PortraitSwatchCircleButton(
					fill: Color(red: 0.11, green: 0.11, blue: 0.12),
					isSelected: model.portraitBackdrop == .black,
					label: "Black Backdrop"
				) {
					model.portraitBackdrop = .black
				}

				PortraitRainbowHueSlider(
					value: Binding(
						get: { model.portraitBackdrop.clampedHue },
						set: { model.portraitBackdrop = .gradient(hue: $0) }
					),
					isActive: {
						if case .gradient = model.portraitBackdrop { return true }
						return false
					}()
				)

				PortraitSwatchCircleButton(
					fill: Color(red: 0.85, green: 0.855, blue: 0.87),
					isSelected: model.portraitBackdrop == .lightGray,
					label: "Light Gray Backdrop"
				) {
					model.portraitBackdrop = .lightGray
				}
			}
			.padding(.horizontal, 2)

			HStack(spacing: 8) {
				Button {
					model.onCopyPortraitPNG?(model.portraitBackdrop)
					model.isPortraitPopoverPresented = false
				} label: {
					HStack(spacing: 5) {
						Image(systemName: "doc.on.doc")
							.font(.system(size: 11, weight: .medium))
						Text("Copy PNG")
							.font(.system(size: 12, weight: .medium))
					}
					.frame(maxWidth: .infinity)
					.frame(height: 28)
					.background(
						RoundedRectangle(cornerRadius: 7, style: .continuous)
							.fill(Color.primary.opacity(0.07))
					)
				}
				.buttonStyle(.plain)
				.focusable(false)

				Button {
					model.onSavePortraitPNG?(model.portraitBackdrop)
					model.isPortraitPopoverPresented = false
				} label: {
					HStack(spacing: 5) {
						Image(systemName: "square.and.arrow.down")
							.font(.system(size: 11, weight: .medium))
						Text("Save PNG…")
							.font(.system(size: 12, weight: .medium))
					}
					.frame(maxWidth: .infinity)
					.frame(height: 28)
					.background(
						RoundedRectangle(cornerRadius: 7, style: .continuous)
							.fill(Color.primary.opacity(0.07))
					)
				}
				.buttonStyle(.plain)
				.focusable(false)
			}
		}
		.padding(12)
		.frame(width: 268)
	}
}

private struct PortraitPreviewDeviceCard: View {
	let image: NSImage
	let backdrop: PortraitBackdropStyle

	private var palette: PortraitBackdropStyle.MiniChromePalette {
		backdrop.miniChromePalette()
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 3) {
				Circle().fill(palette.dotFill.swiftUIColor).frame(width: 3.5, height: 3.5)
				Circle().fill(palette.dotFill.swiftUIColor).frame(width: 3.5, height: 3.5)
				Circle().fill(palette.dotFill.swiftUIColor).frame(width: 3.5, height: 3.5)
				Spacer(minLength: 0)
			}
			.padding(.horizontal, 6)
			.frame(height: 10)
			.background(palette.barFill.swiftUIColor)

			Rectangle()
				.fill(palette.hairline.swiftUIColor)
				.frame(height: 0.5)

			Image(nsImage: image)
				.resizable()
				.aspectRatio(contentMode: .fit)
				.frame(maxHeight: 96)
		}
		.background(palette.cardBackground.swiftUIColor)
		.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.strokeBorder(palette.cardRim.swiftUIColor, lineWidth: 0.5)
		)
		.shadow(color: Color.black.opacity(Double(palette.shadowAlpha)), radius: 8, x: 0, y: 4)
	}
}

private struct PortraitSwatchCircleButton: View {
	let fill: Color
	let isSelected: Bool
	let label: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Circle()
				.fill(fill)
				.frame(width: 18, height: 18)
				.overlay(
					Circle()
						.strokeBorder(Color.black.opacity(0.16), lineWidth: 0.75)
				)
				.overlay(
					Circle()
						.stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
						.padding(-2.5)
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.accessibilityLabel(Text(label))
	}
}

private struct PortraitRainbowHueSlider: View {
	@Binding var value: Double
	let isActive: Bool

	private static let rainbowStops: [Color] = [
		Color(red: 0.96, green: 0.62, blue: 0.78),
		Color(red: 0.92, green: 0.42, blue: 0.80),
		Color(red: 0.97, green: 0.36, blue: 0.35),
		Color(red: 0.99, green: 0.65, blue: 0.24),
		Color(red: 0.96, green: 0.90, blue: 0.28),
		Color(red: 0.30, green: 0.86, blue: 0.48),
		Color(red: 0.24, green: 0.76, blue: 0.95),
		Color(red: 0.36, green: 0.46, blue: 0.92)
	]

	var body: some View {
		GeometryReader { geometry in
			let width = max(1, geometry.size.width)
			let thumbSize: CGFloat = 22
			let clamped = min(1.0, max(0.0, value))
			let thumbX = clamped * max(0, width - thumbSize)

			ZStack(alignment: .leading) {
				Capsule()
					.fill(
						LinearGradient(
							colors: Self.rainbowStops,
							startPoint: .leading,
							endPoint: .trailing
						)
					)
					.frame(height: 14)
					.overlay(
						Capsule()
							.strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5)
					)

				Circle()
					.fill(Color.white)
					.frame(width: thumbSize, height: thumbSize)
					.overlay(
						Circle()
							.strokeBorder(
								isActive ? Color.black.opacity(0.14) : Color.black.opacity(0.10),
								lineWidth: 0.75
							)
					)
					.shadow(color: Color.black.opacity(0.24), radius: 3, x: 0, y: 1.5)
					.opacity(isActive ? 1.0 : 0.72)
					.offset(x: thumbX)
			}
			.frame(height: thumbSize)
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { gesture in
						let normalized = min(1.0, max(0.0, Double(gesture.location.x / width)))
						value = normalized
					}
			)
		}
		.frame(height: 22)
		.accessibilityLabel(Text("Backdrop Hue Slider"))
	}
}
