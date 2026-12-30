import AppKit
import SwiftUI

extension ArcCustomSpaceIcon {
	func draw(in ctx: CGContext, rect: CGRect, fillColor: CGColor) {
		let s = min(rect.width, rect.height)
		let ox = rect.midX - s * 0.5
		let oy = rect.midY - s * 0.5
		let p = { (x: CGFloat, y: CGFloat) -> CGPoint in
			CGPoint(x: ox + x * s, y: oy + y * s)
		}

		ctx.saveGState()
		// Flatten overlapping subpaths at full opacity inside one transparency layer, then composite
		// once at the caller's alpha so semi-transparent inactive icons never double-blend at joints.
		let layerAlpha = fillColor.alpha
		let opaqueFill = fillColor.copy(alpha: 1.0) ?? fillColor
		ctx.setAlpha(layerAlpha)
		ctx.beginTransparencyLayer(auxiliaryInfo: nil)
		ctx.setFillColor(opaqueFill)
		ctx.setStrokeColor(opaqueFill)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)

		switch self {
		case .planet:
			// Solid Saturn sphere with a graceful tilted ring wrapping cleanly past both edges
			// and cutting a crisp negative-space arc across the front face (matching Original Arc).
			let sphereDiameter = s * 0.56
			let sphere = CGRect(
				x: rect.midX - sphereDiameter * 0.5,
				y: rect.midY - sphereDiameter * 0.5,
				width: sphereDiameter,
				height: sphereDiameter
			)
			let ringAngle: CGFloat = 0.56
			let ringHalfW = s * 0.455
			let ringHalfH = s * 0.165
			let ringWidth = max(1.1, s * 0.078)
			let cutoutWidth = max(1.45, s * 0.105)
			var ringTransform = CGAffineTransform(scaleX: ringHalfW, y: ringHalfH)

			// 1. Solid central sphere.
			ctx.fillEllipse(in: sphere)

			// 2. Crisp negative-space arc separating the front half of the ring across the sphere.
			ctx.saveGState()
			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: ringAngle)
			let frontCut = CGMutablePath()
			frontCut.addArc(center: .zero, radius: 1.0, startAngle: -0.10, endAngle: .pi + 0.10, clockwise: false)
			if let scaledCut = frontCut.copy(using: &ringTransform) {
				ctx.setBlendMode(.clear)
				ctx.setLineWidth(cutoutWidth)
				ctx.addPath(scaledCut)
				ctx.strokePath()
			}
			ctx.restoreGState()

			// 3. Sweeping outer ring loops clipped cleanly outside the sphere so the ring arcs
			// seamlessly out from the negative-space slit on both top-left and bottom-right.
			ctx.saveGState()
			let outerClip = CGMutablePath()
			outerClip.addRect(rect.insetBy(dx: -s, dy: -s))
			outerClip.addEllipse(in: sphere.insetBy(dx: -s * 0.008, dy: -s * 0.008))
			ctx.addPath(outerClip)
			ctx.clip(using: .evenOdd)

			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: ringAngle)
			let ringEllipse = CGMutablePath()
			ringEllipse.addEllipse(in: CGRect(x: -1.0, y: -1.0, width: 2.0, height: 2.0))
			if let scaledRing = ringEllipse.copy(using: &ringTransform) {
				ctx.setBlendMode(.normal)
				ctx.setLineWidth(ringWidth)
				ctx.addPath(scaledRing)
				ctx.strokePath()
			}
			ctx.restoreGState()

		case .shapes:
			// Smooth rounded triangle in front of a solid bottom-right circle with clean negative-space gap.
			let circle = CGRect(x: ox + s * 0.43, y: oy + s * 0.42, width: s * 0.45, height: s * 0.45)
			ctx.fillEllipse(in: circle)

			let vTop = p(0.37, 0.13)
			let vRight = p(0.66, 0.63)
			let vLeft = p(0.09, 0.63)
			let triR = s * 0.068
			let tri = CGMutablePath()
			tri.move(to: CGPoint(x: (vTop.x + vLeft.x) * 0.5, y: (vTop.y + vLeft.y) * 0.5))
			tri.addArc(tangent1End: vTop, tangent2End: vRight, radius: triR)
			tri.addArc(tangent1End: vRight, tangent2End: vLeft, radius: triR)
			tri.addArc(tangent1End: vLeft, tangent2End: vTop, radius: triR)
			tri.closeSubpath()

			ctx.setBlendMode(.clear)
			ctx.setLineWidth(max(1.5, s * 0.125))
			ctx.addPath(tri)
			ctx.strokePath()
			ctx.addPath(tri)
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			ctx.addPath(tri)
			ctx.fillPath()

		case .database:
			// Three balanced stacked cylinder tiers with smooth elliptical cap and crisp negative-space bands.
			let leftX: CGFloat = 0.17
			let rightX: CGFloat = 0.83
			let topOval = CGRect(x: ox + s * leftX, y: oy + s * 0.12, width: s * (rightX - leftX), height: s * 0.21)
			ctx.fillEllipse(in: topOval)
			for bandY in [CGFloat(0.375), CGFloat(0.605)] {
				let band = CGMutablePath()
				band.move(to: p(leftX, bandY))
				band.addCurve(to: p(rightX, bandY), control1: p(0.34, bandY + 0.105), control2: p(0.66, bandY + 0.105))
				band.addLine(to: p(rightX, bandY + 0.135))
				band.addCurve(to: p(leftX, bandY + 0.135), control1: p(0.66, bandY + 0.24), control2: p(0.34, bandY + 0.24))
				band.closeSubpath()
				ctx.addPath(band)
				ctx.fillPath()
			}

		case .music:
			// Sleek solid beamed double eighth notes optically balanced to sibling Space Bar icons.
			let stemW = max(1.05, s * 0.082)
			let leftStemX: CGFloat = 0.31
			let rightStemX: CGFloat = 0.74
			let beam = CGMutablePath()
			beam.move(to: p(leftStemX, 0.20))
			beam.addLine(to: p(rightStemX + stemW / s, 0.125))
			beam.addLine(to: p(rightStemX + stemW / s, 0.255))
			beam.addLine(to: p(leftStemX, 0.33))
			beam.closeSubpath()
			ctx.addPath(beam)
			ctx.fillPath()

			ctx.fill(CGRect(x: ox + s * leftStemX, y: oy + s * 0.22, width: stemW, height: s * 0.56))
			ctx.fill(CGRect(x: ox + s * rightStemX, y: oy + s * 0.15, width: stemW, height: s * 0.55))

			ctx.saveGState()
			ctx.translateBy(x: ox + s * (leftStemX + stemW / s - 0.115), y: oy + s * 0.79)
			ctx.rotate(by: -0.30)
			ctx.fillEllipse(in: CGRect(x: -s * 0.122, y: -s * 0.090, width: s * 0.244, height: s * 0.180))
			ctx.restoreGState()

			ctx.saveGState()
			ctx.translateBy(x: ox + s * (rightStemX + stemW / s - 0.115), y: oy + s * 0.715)
			ctx.rotate(by: -0.30)
			ctx.fillEllipse(in: CGRect(x: -s * 0.122, y: -s * 0.090, width: s * 0.244, height: s * 0.180))
			ctx.restoreGState()

		case .code:
			// Crisp `< >` chevrons balanced to the same optical box and weight as sibling icons.
			ctx.setLineWidth(max(1.3, s * 0.102))
			let left = CGMutablePath()
			left.move(to: p(0.38, 0.27))
			left.addLine(to: p(0.15, 0.50))
			left.addLine(to: p(0.38, 0.73))
			ctx.addPath(left)
			ctx.strokePath()

			let right = CGMutablePath()
			right.move(to: p(0.62, 0.27))
			right.addLine(to: p(0.85, 0.50))
			right.addLine(to: p(0.62, 0.73))
			ctx.addPath(right)
			ctx.strokePath()

		case .terminal:
			// Crisp Apple SF Symbol `apple.terminal.fill` matching Original Arc's solid `>_` glyph.
			ArcSpaceIconGlyphRenderer.drawSystemSymbol("apple.terminal.fill", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.94)

		case .copy:
			// Optically sized overlapping rounded squares with a crisp negative-space separator.
			let cardSize = s * 0.58
			let corner = s * 0.13
			let backRect = CGRect(x: ox + s * 0.13, y: oy + s * 0.13, width: cardSize, height: cardSize)
			ctx.addPath(CGPath(roundedRect: backRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.fillPath()

			let frontRect = CGRect(x: ox + s * 0.29, y: oy + s * 0.29, width: cardSize, height: cardSize)
			let gap = max(0.85, s * 0.062)
			let cutoutRect = frontRect.insetBy(dx: -gap, dy: -gap)
			ctx.setBlendMode(.clear)
			ctx.addPath(CGPath(roundedRect: cutoutRect, cornerWidth: corner + gap * 0.45, cornerHeight: corner + gap * 0.45, transform: nil))
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			ctx.addPath(CGPath(roundedRect: frontRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.fillPath()

		case .campfire:
			// Organic curving flame with subtle inner cutout over two cleanly balanced crossed logs.
			let flame = CGMutablePath()
			flame.move(to: p(0.52, 0.11))
			flame.addCurve(to: p(0.73, 0.47), control1: p(0.67, 0.23), control2: p(0.76, 0.35))
			flame.addCurve(to: p(0.50, 0.68), control1: p(0.71, 0.61), control2: p(0.61, 0.68))
			flame.addCurve(to: p(0.27, 0.48), control1: p(0.39, 0.68), control2: p(0.27, 0.61))
			flame.addCurve(to: p(0.39, 0.29), control1: p(0.27, 0.39), control2: p(0.33, 0.34))
			flame.addCurve(to: p(0.52, 0.11), control1: p(0.42, 0.22), control2: p(0.46, 0.15))
			flame.closeSubpath()
			ctx.addPath(flame)
			ctx.fillPath()

			ctx.setBlendMode(.clear)
			let innerFlame = CGMutablePath()
			innerFlame.move(to: p(0.50, 0.40))
			innerFlame.addCurve(to: p(0.59, 0.56), control1: p(0.56, 0.46), control2: p(0.60, 0.51))
			innerFlame.addCurve(to: p(0.50, 0.64), control1: p(0.58, 0.61), control2: p(0.55, 0.64))
			innerFlame.addCurve(to: p(0.41, 0.56), control1: p(0.45, 0.64), control2: p(0.42, 0.61))
			innerFlame.addCurve(to: p(0.50, 0.40), control1: p(0.40, 0.51), control2: p(0.44, 0.46))
			innerFlame.closeSubpath()
			ctx.addPath(innerFlame)
			ctx.fillPath()
			ctx.setBlendMode(.normal)

			ctx.setLineWidth(max(1.25, s * 0.088))
			ctx.move(to: p(0.21, 0.86))
			ctx.addLine(to: p(0.79, 0.74))
			ctx.strokePath()
			ctx.move(to: p(0.21, 0.74))
			ctx.addLine(to: p(0.79, 0.86))
			ctx.strokePath()

		case .pizza:
			// Curved crust arc separated by a clean gap from a rounded-tip slice with 3 pepperoni holes.
			let crust = CGMutablePath()
			crust.move(to: p(0.16, 0.25))
			crust.addQuadCurve(to: p(0.84, 0.25), control: p(0.50, 0.07))
			ctx.setLineWidth(max(1.3, s * 0.092))
			ctx.addPath(crust)
			ctx.strokePath()

			let slice = CGMutablePath()
			let tip = p(0.50, 0.88)
			let leftTop = p(0.22, 0.34)
			let rightTop = p(0.78, 0.34)
			slice.move(to: leftTop)
			slice.addQuadCurve(to: rightTop, control: p(0.50, 0.22))
			slice.addLine(to: p(0.535, 0.84))
			slice.addQuadCurve(to: p(0.465, 0.84), control: tip)
			slice.closeSubpath()
			slice.addEllipse(in: CGRect(x: ox + s * 0.345, y: oy + s * 0.37, width: s * 0.115, height: s * 0.115))
			slice.addEllipse(in: CGRect(x: ox + s * 0.545, y: oy + s * 0.41, width: s * 0.11, height: s * 0.11))
			slice.addEllipse(in: CGRect(x: ox + s * 0.445, y: oy + s * 0.58, width: s * 0.11, height: s * 0.11))
			ctx.addPath(slice)
			ctx.fillPath(using: .evenOdd)

		case .skull:
			// Organic smooth skull silhouette with balanced oval eye sockets, nose, and rounded jaw notches.
			let head = CGMutablePath()
			head.move(to: p(0.50, 0.12))
			head.addCurve(to: p(0.84, 0.45), control1: p(0.71, 0.12), control2: p(0.84, 0.26))
			head.addCurve(to: p(0.70, 0.70), control1: p(0.84, 0.58), control2: p(0.78, 0.65))
			head.addLine(to: p(0.70, 0.81))
			head.addQuadCurve(to: p(0.63, 0.86), control: p(0.70, 0.86))
			head.addLine(to: p(0.37, 0.86))
			head.addQuadCurve(to: p(0.30, 0.81), control: p(0.30, 0.86))
			head.addLine(to: p(0.30, 0.70))
			head.addCurve(to: p(0.16, 0.45), control1: p(0.22, 0.65), control2: p(0.16, 0.58))
			head.addCurve(to: p(0.50, 0.12), control1: p(0.16, 0.26), control2: p(0.29, 0.12))
			head.closeSubpath()
			ctx.addPath(head)
			ctx.fillPath()

			ctx.setBlendMode(.clear)
			ctx.fillEllipse(in: CGRect(x: ox + s * 0.27, y: oy + s * 0.37, width: s * 0.165, height: s * 0.18))
			ctx.fillEllipse(in: CGRect(x: ox + s * 0.565, y: oy + s * 0.37, width: s * 0.165, height: s * 0.18))
			ctx.fillEllipse(in: CGRect(x: ox + s * 0.46, y: oy + s * 0.57, width: s * 0.08, height: s * 0.095))
			let toothW = max(0.8, s * 0.048)
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.415, y: oy + s * 0.74, width: toothW, height: s * 0.14), cornerWidth: toothW * 0.5, cornerHeight: toothW * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.537, y: oy + s * 0.74, width: toothW, height: s * 0.14), cornerWidth: toothW * 0.5, cornerHeight: toothW * 0.5, transform: nil))
			ctx.fillPath()
			ctx.setBlendMode(.normal)
		}

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}

	func renderTemplateNSImage(pointSize: CGFloat = 14) -> NSImage {
		let size = NSSize(width: pointSize, height: pointSize)
		let image = NSImage(size: size, flipped: true) { rect in
			guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
			self.draw(in: ctx, rect: rect, fillColor: NSColor.black.cgColor)
			return true
		}
		image.isTemplate = true
		return image
	}
}

struct ArcCustomSpaceIconView: View {
	let icon: ArcCustomSpaceIcon
	let size: CGFloat
	let color: Color

	var body: some View {
		Canvas { context, canvasSize in
			let nsColor = NSColor(color)
			let resolved = BrowserAppearance.resolveSRGB(nsColor)
			context.withCGContext { cgContext in
				icon.draw(in: cgContext, rect: CGRect(origin: .zero, size: canvasSize), fillColor: resolved.cgColor)
			}
		}
		.frame(width: size, height: size)
	}
}

struct SidebarSpaceIconView: View {
	let icon: WorkspaceIcon
	var size: CGFloat = 13
	var weight: Font.Weight = .semibold
	var color: Color = .primary

	init(
		icon: WorkspaceIcon,
		size: CGFloat = 13,
		weight: Font.Weight = .semibold,
		color: Color = .primary
	) {
		self.icon = icon
		self.size = size
		self.weight = weight
		self.color = color
	}

	init(
		iconName: String,
		size: CGFloat = 13,
		weight: Font.Weight = .semibold,
		color: Color = .primary
	) {
		self.icon = WorkspaceIconCodec.decode(iconName)
		self.size = size
		self.weight = weight
		self.color = color
	}

	var body: some View {
		switch icon.canonical {
		case .none:
			EmptyView()
		case .custom(let customIcon):
			ArcCustomSpaceIconView(icon: customIcon, size: size, color: color)
		case .symbol(let symbolName):
			if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: .symbol(symbolName)) {
				Canvas { context, canvasSize in
					let nsColor = NSColor(color)
					let resolved = BrowserAppearance.resolveSRGB(nsColor)
					context.withCGContext { cgContext in
						ArcSpaceIconGlyphRenderer.draw(
							icon: .symbol(symbolName),
							in: cgContext,
							rect: CGRect(origin: .zero, size: canvasSize),
							fillColor: resolved.cgColor
						)
					}
				}
				.frame(width: size, height: size)
			} else if NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
				Image(systemName: symbolName)
					.symbolRenderingMode(.monochrome)
					.font(.system(size: size, weight: weight))
					.foregroundColor(color)
			} else {
				Text(symbolName)
					.font(.system(size: max(10, size - 1.5)))
			}
		case .emoji(let emojiText):
			Text(emojiText)
				.font(.system(size: max(10, size - 1.5)))
		case .raw(let rawText):
			if NSImage(systemSymbolName: rawText, accessibilityDescription: nil) != nil {
				Image(systemName: rawText)
					.symbolRenderingMode(.monochrome)
					.font(.system(size: size, weight: weight))
					.foregroundColor(color)
			} else if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Text(rawText)
					.font(.system(size: max(10, size - 1.5)))
			}
		}
	}
}

struct SidebarSpaceMenuActions {
	let onChangeIcon: () -> Void
	let onRename: () -> Void
	let onEditTheme: () -> Void
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: () -> Void
	let onNewFolder: () -> Void
	let onExportIntoSpace: (UUID) -> Void
	let onManageSpaces: (() -> Void)?
	let onToggleSpaceHeaderHidden: (() -> Void)?
	let onDeleteSpace: () -> Void

	init(
		onChangeIcon: @escaping () -> Void,
		onRename: @escaping () -> Void,
		onEditTheme: @escaping () -> Void,
		onSelectProfile: @escaping (UUID) -> Void,
		onNewProfile: @escaping () -> Void,
		onNewFolder: @escaping () -> Void,
		onExportIntoSpace: @escaping (UUID) -> Void,
		onManageSpaces: (() -> Void)? = nil,
		onToggleSpaceHeaderHidden: (() -> Void)? = nil,
		onDeleteSpace: @escaping () -> Void
	) {
		self.onChangeIcon = onChangeIcon
		self.onRename = onRename
		self.onEditTheme = onEditTheme
		self.onSelectProfile = onSelectProfile
		self.onNewProfile = onNewProfile
		self.onNewFolder = onNewFolder
		self.onExportIntoSpace = onExportIntoSpace
		self.onManageSpaces = onManageSpaces
		self.onToggleSpaceHeaderHidden = onToggleSpaceHeaderHidden
		self.onDeleteSpace = onDeleteSpace
	}
}

struct SidebarSpaceMenuContent: View {
	let spaceID: UUID
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
	var showsManageSpaces: Bool = true
	var isSpaceHeaderHidden: Bool = false
	let actions: SidebarSpaceMenuActions

	var body: some View {
		Button("Change Space Icon…") {
			actions.onChangeIcon()
		}
		Button("Rename Space…") {
			actions.onRename()
		}
		Button("Edit Theme Color…") {
			actions.onEditTheme()
		}
		Menu("Set Profile") {
			ForEach(profiles) { profile in
				Toggle(
					isOn: Binding(
						get: { profile.id == currentProfileID },
						set: { _ in
							if profile.id != currentProfileID {
								actions.onSelectProfile(profile.id)
							}
						}
					)
				) {
					Text(profile.name)
				}
			}
			Divider()
			Button("New Profile…") {
				actions.onNewProfile()
			}
		}
		Divider()
		Button("New Folder") {
			actions.onNewFolder()
		}
		Divider()
		if !exportTargetSpaces.isEmpty {
			Menu("Export “\(spaceName)” into Folder") {
				ForEach(exportTargetSpaces) { targetSpace in
					Button {
						actions.onExportIntoSpace(targetSpace.id)
					} label: {
						Label {
							Text(targetSpace.name)
						} icon: {
							Image(nsImage: SidebarSpaceMenuIconImage.image(for: targetSpace))
						}
					}
				}
			}
		} else {
			Button("Export “\(spaceName)” into Folder") {}
				.disabled(true)
		}
		if let onToggleSpaceHeaderHidden = actions.onToggleSpaceHeaderHidden {
			Button(isSpaceHeaderHidden ? "Show Space Header" : "Hide Space Header") {
				onToggleSpaceHeaderHidden()
			}
		}
		if showsManageSpaces, let onManageSpaces = actions.onManageSpaces {
			Divider()
			Button("Manage Spaces…") {
				onManageSpaces()
			}
		}
		Divider()
		Button("Delete Space") {
			actions.onDeleteSpace()
		}
		.disabled(!canDeleteSpace)
	}
}

final class SquareSpaceMenuButton: NSButton {
	var squareSize: CGFloat = SidebarSpaceHeaderView.ellipsisButtonSize

	override var intrinsicContentSize: NSSize {
		NSSize(width: squareSize, height: squareSize)
	}
}

struct SpaceMenuOptionsButton: NSViewRepresentable {
	let spaceID: UUID
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
	var showsManageSpaces: Bool = true
	var isSpaceHeaderHidden: Bool = false
	let foreground: NSColor
	let hoverFill: NSColor
	let isMenuOpen: Binding<Bool>
	let actions: SidebarSpaceMenuActions

	static func configuredButton(
		size: CGFloat = SidebarSpaceHeaderView.ellipsisButtonSize,
		foreground: NSColor,
		hoverFill: NSColor
	) -> SquareSpaceMenuButton {
		let button = SquareSpaceMenuButton(
			frame: NSRect(x: 0, y: 0, width: size, height: size)
		)
		button.squareSize = size
		button.isBordered = false
		button.title = ""
		button.imagePosition = .imageOnly
		button.bezelStyle = .regularSquare
		button.focusRingType = .none
		button.wantsLayer = true
		button.layer?.cornerRadius = 6
		button.layer?.cornerCurve = .continuous
		button.setContentHuggingPriority(.required, for: .horizontal)
		button.setContentHuggingPriority(.required, for: .vertical)
		button.setContentCompressionResistancePriority(.required, for: .horizontal)
		button.setContentCompressionResistancePriority(.required, for: .vertical)
		applyButtonAppearance(button, foreground: foreground, hoverFill: hoverFill)
		return button
	}

	private static func applyButtonAppearance(
		_ button: NSButton,
		foreground: NSColor,
		hoverFill: NSColor,
		animated: Bool = false
	) {
		let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Space Options")
		let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
		button.image = image?.withSymbolConfiguration(config)
		button.contentTintColor = foreground
		if let layer = button.layer {
			let targetColor = hoverFill.cgColor
			if animated,
			   !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
			   layer.backgroundColor != targetColor {
				let animation = CABasicAnimation(keyPath: "backgroundColor")
				animation.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
				animation.toValue = targetColor
				animation.duration = SidebarAppearance.hoverTransitionDuration
				animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
				layer.add(animation, forKey: "hoverFill")
			}
			layer.backgroundColor = targetColor
		}
		button.toolTip = nil
		button.setAccessibilityLabel("Space Options")
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(isMenuOpen: isMenuOpen, actions: actions)
	}

	func makeNSView(context: Context) -> SquareSpaceMenuButton {
		let button = Self.configuredButton(
			size: SidebarSpaceHeaderView.ellipsisButtonSize,
			foreground: foreground,
			hoverFill: hoverFill
		)
		button.target = context.coordinator
		button.action = #selector(Coordinator.openMenu(_:))
		return button
	}

	func updateNSView(_ nsView: SquareSpaceMenuButton, context: Context) {
		context.coordinator.actions = actions
		context.coordinator.spaceName = spaceName
		context.coordinator.profiles = profiles
		context.coordinator.exportTargetSpaces = exportTargetSpaces
		context.coordinator.currentProfileID = currentProfileID
		context.coordinator.canDeleteSpace = canDeleteSpace
		context.coordinator.showsManageSpaces = showsManageSpaces
		context.coordinator.isSpaceHeaderHidden = isSpaceHeaderHidden
		Self.applyButtonAppearance(nsView, foreground: foreground, hoverFill: hoverFill, animated: true)
	}

	@available(macOS 13.0, *)
	func sizeThatFits(_ proposal: ProposedViewSize, nsView: SquareSpaceMenuButton, context: Context) -> CGSize? {
		CGSize(width: nsView.squareSize, height: nsView.squareSize)
	}

	final class Coordinator: NSObject, NSMenuDelegate {
		let isMenuOpen: Binding<Bool>
		var actions: SidebarSpaceMenuActions
		var spaceName: String = ""
		var profiles: [ProfileRecord] = []
		var exportTargetSpaces: [SidebarSpaceItem] = []
		var currentProfileID: UUID = UUID()
		var canDeleteSpace = false
		var showsManageSpaces = true
		var isSpaceHeaderHidden = false

		init(isMenuOpen: Binding<Bool>, actions: SidebarSpaceMenuActions) {
			self.isMenuOpen = isMenuOpen
			self.actions = actions
		}

		func buildMenu() -> NSMenu {
			let menu = NSMenu(title: "Space Options")
			menu.autoenablesItems = false
			menu.delegate = self

			func add(_ title: String, selector: Selector, enabled: Bool = true, represented: Any? = nil) {
				let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
				item.target = self
				item.isEnabled = enabled
				item.representedObject = represented
				menu.addItem(item)
			}

			add("Change Space Icon…", selector: #selector(handleChangeIcon))
			add("Rename Space…", selector: #selector(handleRename))
			add("Edit Theme Color…", selector: #selector(handleEditTheme))

			let profileParent = NSMenuItem(title: "Set Profile", action: nil, keyEquivalent: "")
			let profileMenu = NSMenu(title: "Set Profile")
			profileMenu.autoenablesItems = false
			for profile in profiles {
				let item = NSMenuItem(
					title: profile.name,
					action: #selector(handleSelectProfile(_:)),
					keyEquivalent: ""
				)
				item.target = self
				item.representedObject = profile.id
				item.state = (profile.id == currentProfileID) ? .on : .off
				profileMenu.addItem(item)
			}
			profileMenu.addItem(NSMenuItem.separator())
			let newProfileItem = NSMenuItem(title: "New Profile…", action: #selector(handleNewProfile), keyEquivalent: "")
			newProfileItem.target = self
			profileMenu.addItem(newProfileItem)
			profileParent.submenu = profileMenu
			menu.addItem(profileParent)

			menu.addItem(NSMenuItem.separator())
			add("New Folder", selector: #selector(handleNewFolder))

			menu.addItem(NSMenuItem.separator())
			let exportTitle = "Export “\(spaceName)” into Folder"
			if !exportTargetSpaces.isEmpty {
				let exportParent = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
				let exportMenu = NSMenu(title: "Export")
				exportMenu.autoenablesItems = false
				for targetSpace in exportTargetSpaces {
					let item = NSMenuItem(
						title: targetSpace.name,
						action: #selector(handleExportIntoSpace(_:)),
						keyEquivalent: ""
					)
					item.target = self
					item.representedObject = targetSpace.id
					item.image = SidebarSpaceMenuIconImage.image(for: targetSpace)
					exportMenu.addItem(item)
				}
				exportParent.submenu = exportMenu
				menu.addItem(exportParent)
			} else {
				let disabledExport = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
				disabledExport.isEnabled = false
				menu.addItem(disabledExport)
			}

			if let onToggleHeader = actions.onToggleSpaceHeaderHidden {
				add(isSpaceHeaderHidden ? "Show Space Header" : "Hide Space Header", selector: #selector(handleToggleSpaceHeaderHidden))
				_ = onToggleHeader
			}

			if showsManageSpaces && actions.onManageSpaces != nil {
				menu.addItem(NSMenuItem.separator())
				add("Manage Spaces…", selector: #selector(handleManageSpaces))
			}

			menu.addItem(NSMenuItem.separator())
			add("Delete Space", selector: #selector(handleDeleteSpace), enabled: canDeleteSpace)
			return menu
		}

		@objc func openMenu(_ sender: NSButton) {
			let menu = buildMenu()
			let anchor = NSPoint(x: 0, y: sender.bounds.minY - 2)
			menu.popUp(positioning: nil, at: anchor, in: sender)
		}

		func menuWillOpen(_ menu: NSMenu) {
			isMenuOpen.wrappedValue = true
		}

		func menuDidClose(_ menu: NSMenu) {
			DispatchQueue.main.async { [isMenuOpen] in
				isMenuOpen.wrappedValue = false
			}
		}

		@objc private func handleChangeIcon() { actions.onChangeIcon() }
		@objc private func handleRename() { actions.onRename() }
		@objc private func handleEditTheme() { actions.onEditTheme() }
		@objc private func handleSelectProfile(_ sender: NSMenuItem) {
			if let id = sender.representedObject as? UUID {
				actions.onSelectProfile(id)
			}
		}
		@objc private func handleNewProfile() { actions.onNewProfile() }
		@objc private func handleNewFolder() { actions.onNewFolder() }
		@objc private func handleExportIntoSpace(_ sender: NSMenuItem) {
			if let id = sender.representedObject as? UUID {
				actions.onExportIntoSpace(id)
			}
		}
		@objc private func handleManageSpaces() {
			actions.onManageSpaces?()
		}
		@objc private func handleToggleSpaceHeaderHidden() {
			actions.onToggleSpaceHeaderHidden?()
		}
		@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
	}
}
