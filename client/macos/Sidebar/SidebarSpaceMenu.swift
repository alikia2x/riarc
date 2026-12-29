import AppKit
import SwiftUI

enum ArcCustomSpaceIcon: String, CaseIterable, Equatable, Sendable {
	case planet = "arc.planet"
	case shapes = "arc.shapes"
	case database = "arc.database"
	case music = "arc.music"
	case code = "arc.code"
	case terminal = "arc.terminal"
	case copy = "arc.copy"
	case campfire = "arc.campfire"
	case pizza = "arc.pizza"
	case skull = "arc.skull"

	/// Resolves canonical `arc.*` icon identifiers as well as legacy wireframe SF Symbol
	/// names persisted by earlier imports so existing databases render solid-filled Arc icons.
	static func resolved(from rawName: String) -> ArcCustomSpaceIcon? {
		if let direct = ArcCustomSpaceIcon(rawValue: rawName) {
			return direct
		}
		switch rawName {
		case "globe": return .planet
		case "music.note": return .music
		case "terminal": return .terminal
		case "doc.on.doc": return .copy
		default: return nil
		}
	}

	var accessibilityTitle: String {
		switch self {
		case .planet: return "Planet"
		case .shapes: return "Shapes"
		case .database: return "Database"
		case .music: return "Music"
		case .code: return "Code"
		case .terminal: return "Terminal"
		case .copy: return "Copy"
		case .campfire: return "Campfire"
		case .pizza: return "Pizza"
		case .skull: return "Skull"
		}
	}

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
			// Solid Saturn sphere with a tilted elliptical ring: pure negative-space slit across
			// the lower-left face and stout rounded outer ears matching original macOS Arc (28×20px / 1.4:1).
			let sphereDiameter = s * 0.67
			let sphere = CGRect(
				x: rect.midX - sphereDiameter * 0.5,
				y: rect.midY - sphereDiameter * 0.5,
				width: sphereDiameter,
				height: sphereDiameter
			)
			ctx.fillEllipse(in: sphere)

			let ringAngle: CGFloat = 0.52
			let ringHalfW = s * 0.468
			let ringHalfH = s * 0.130
			let ringOffsetY = s * 0.009
			let ringWidth = max(1.1, s * 0.076)
			let cutoutWidth = max(1.25, s * 0.090)
			var scaleTransform = CGAffineTransform(scaleX: ringHalfW, y: ringHalfH)

			// Front arc cuts a single crisp negative-space band across the lower-left face.
			ctx.saveGState()
			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: ringAngle)
			ctx.translateBy(x: 0, y: ringOffsetY)
			let frontArc = CGMutablePath()
			frontArc.addArc(
				center: .zero,
				radius: 1.0,
				startAngle: -0.22,
				endAngle: .pi + 0.22,
				clockwise: false
			)
			if let scaledFront = frontArc.copy(using: &scaleTransform) {
				ctx.setBlendMode(.clear)
				ctx.setLineWidth(cutoutWidth)
				ctx.addPath(scaledFront)
				ctx.strokePath()
			}
			ctx.restoreGState()

			// Outer ring ears clipped outside the sphere so the interior slit stays pure negative space.
			ctx.saveGState()
			let outerClip = CGMutablePath()
			outerClip.addRect(rect.insetBy(dx: -s, dy: -s))
			outerClip.addEllipse(in: sphere.insetBy(dx: -s * 0.008, dy: -s * 0.008))
			ctx.addPath(outerClip)
			ctx.clip(using: .evenOdd)

			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: ringAngle)
			ctx.translateBy(x: 0, y: ringOffsetY)
			let fullRing = CGMutablePath()
			fullRing.addEllipse(in: CGRect(x: -1.0, y: -1.0, width: 2.0, height: 2.0))
			if let scaledRing = fullRing.copy(using: &scaleTransform) {
				ctx.setBlendMode(.normal)
				ctx.setLineWidth(ringWidth)
				ctx.addPath(scaledRing)
				ctx.strokePath()
			}
			ctx.restoreGState()

		case .shapes:
			// Back solid circle (bottom-right) with clean negative-space separation behind a front rounded triangle.
			let circle = CGRect(x: ox + s * 0.44, y: oy + s * 0.42, width: s * 0.44, height: s * 0.44)
			ctx.fillEllipse(in: circle)

			let tri = CGMutablePath()
			tri.move(to: p(0.35, 0.14))
			tri.addLine(to: p(0.61, 0.61))
			tri.addLine(to: p(0.11, 0.61))
			tri.closeSubpath()

			ctx.setBlendMode(.clear)
			ctx.setLineWidth(max(2.0, s * 0.18))
			ctx.addPath(tri)
			ctx.strokePath()
			ctx.addPath(tri)
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			ctx.setLineWidth(max(1.0, s * 0.075))
			ctx.addPath(tri)
			ctx.fillPath()
			ctx.addPath(tri)
			ctx.strokePath()

		case .database:
			// Three clean stacked cylinder discs with uniform negative-space bands.
			let topOval = CGRect(x: ox + s * 0.15, y: oy + s * 0.11, width: s * 0.70, height: s * 0.23)
			ctx.fillEllipse(in: topOval)
			for bandY in [CGFloat(0.38), CGFloat(0.62)] {
				let band = CGMutablePath()
				band.move(to: p(0.15, bandY))
				band.addCurve(to: p(0.85, bandY), control1: p(0.33, bandY + 0.12), control2: p(0.67, bandY + 0.12))
				band.addLine(to: p(0.85, bandY + 0.145))
				band.addCurve(to: p(0.15, bandY + 0.145), control1: p(0.67, bandY + 0.265), control2: p(0.33, bandY + 0.265))
				band.closeSubpath()
				ctx.addPath(band)
				ctx.fillPath()
			}

		case .music:
			// Sleek solid beamed double eighth notes with slim stems, gentle angled beam, and tilted oval heads
			// matching original macOS Arc (20×25px inside a 28×28px canvas).
			let stemW = max(1.15, s * 0.088)
			let leftStemX: CGFloat = 0.285
			let rightStemX: CGFloat = 0.755
			let beam = CGMutablePath()
			beam.move(to: p(leftStemX, 0.165))
			beam.addLine(to: p(rightStemX + stemW / s, 0.095))
			beam.addLine(to: p(rightStemX + stemW / s, 0.25))
			beam.addLine(to: p(leftStemX, 0.32))
			beam.closeSubpath()
			ctx.addPath(beam)
			ctx.fillPath()
			ctx.addPath(beam)
			ctx.setLineWidth(max(0.55, s * 0.032))
			ctx.strokePath()

			ctx.fill(CGRect(x: ox + s * leftStemX, y: oy + s * 0.19, width: stemW, height: s * 0.62))
			ctx.fill(CGRect(x: ox + s * rightStemX, y: oy + s * 0.12, width: stemW, height: s * 0.61))

			ctx.saveGState()
			ctx.translateBy(x: ox + s * (leftStemX + stemW / s - 0.13), y: oy + s * 0.815)
			ctx.rotate(by: -0.32)
			ctx.fillEllipse(in: CGRect(x: -s * 0.135, y: -s * 0.098, width: s * 0.27, height: s * 0.196))
			ctx.restoreGState()

			ctx.saveGState()
			ctx.translateBy(x: ox + s * (rightStemX + stemW / s - 0.13), y: oy + s * 0.735)
			ctx.rotate(by: -0.32)
			ctx.fillEllipse(in: CGRect(x: -s * 0.135, y: -s * 0.098, width: s * 0.27, height: s * 0.196))
			ctx.restoreGState()

		case .code:
			// Crisp angle brackets < > balanced to the same optical weight as other Arc glyphs.
			ctx.setLineWidth(max(1.3, s * 0.102))
			let left = CGMutablePath()
			left.move(to: p(0.38, 0.25))
			left.addLine(to: p(0.14, 0.50))
			left.addLine(to: p(0.38, 0.75))
			ctx.addPath(left)
			ctx.strokePath()

			let right = CGMutablePath()
			right.move(to: p(0.62, 0.25))
			right.addLine(to: p(0.86, 0.50))
			right.addLine(to: p(0.62, 0.75))
			ctx.addPath(right)
			ctx.strokePath()

		case .terminal:
			// Solid filled rounded square with crisp upper-left `>_` cutout matching original macOS Arc.
			let box = CGPath(
				roundedRect: CGRect(x: ox + s * 0.06, y: oy + s * 0.09, width: s * 0.88, height: s * 0.82),
				cornerWidth: s * 0.175,
				cornerHeight: s * 0.175,
				transform: nil
			)
			ctx.addPath(box)
			ctx.fillPath()

			ctx.setBlendMode(.clear)
			ctx.setLineWidth(max(1.05, s * 0.072))
			let prompt = CGMutablePath()
			prompt.move(to: p(0.22, 0.245))
			prompt.addLine(to: p(0.365, 0.36))
			prompt.addLine(to: p(0.22, 0.475))
			ctx.addPath(prompt)
			ctx.strokePath()

			let cursor = CGMutablePath()
			cursor.move(to: p(0.415, 0.48))
			cursor.addLine(to: p(0.565, 0.48))
			ctx.addPath(cursor)
			ctx.strokePath()
			ctx.setBlendMode(.normal)

		case .copy:
			// Dominant front rounded square with a sleek peeking L-strip back card and crisp negative-space gap
			// matching original macOS Arc (24×24px inside a 28×28px canvas).
			let backRect = CGRect(x: ox + s * 0.075, y: oy + s * 0.075, width: s * 0.68, height: s * 0.68)
			let backPath = CGPath(roundedRect: backRect, cornerWidth: s * 0.165, cornerHeight: s * 0.165, transform: nil)
			ctx.addPath(backPath)
			ctx.fillPath()

			let frontRect = CGRect(x: ox + s * 0.23, y: oy + s * 0.23, width: s * 0.695, height: s * 0.695)
			let gap = max(0.92, s * 0.068)
			let cutoutRect = frontRect.insetBy(dx: -gap, dy: -gap)
			let cutoutPath = CGPath(roundedRect: cutoutRect, cornerWidth: s * 0.195, cornerHeight: s * 0.195, transform: nil)
			ctx.setBlendMode(.clear)
			ctx.addPath(cutoutPath)
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			let frontPath = CGPath(roundedRect: frontRect, cornerWidth: s * 0.165, cornerHeight: s * 0.165, transform: nil)
			ctx.addPath(frontPath)
			ctx.fillPath()

		case .campfire:
			// Smooth solid flame above crisp crossed firewood logs.
			let flame = CGMutablePath()
			flame.move(to: p(0.50, 0.10))
			flame.addCurve(to: p(0.75, 0.50), control1: p(0.67, 0.25), control2: p(0.78, 0.37))
			flame.addCurve(to: p(0.50, 0.69), control1: p(0.72, 0.64), control2: p(0.61, 0.69))
			flame.addCurve(to: p(0.25, 0.50), control1: p(0.39, 0.69), control2: p(0.28, 0.64))
			flame.addCurve(to: p(0.50, 0.10), control1: p(0.22, 0.37), control2: p(0.33, 0.25))
			flame.closeSubpath()
			ctx.addPath(flame)
			ctx.fillPath()

			// Subtle inner flame cutout for lightness matching solid Arc iconography.
			ctx.setBlendMode(.clear)
			let innerFlame = CGMutablePath()
			innerFlame.move(to: p(0.50, 0.38))
			innerFlame.addCurve(to: p(0.60, 0.55), control1: p(0.57, 0.44), control2: p(0.61, 0.50))
			innerFlame.addCurve(to: p(0.50, 0.63), control1: p(0.59, 0.61), control2: p(0.55, 0.63))
			innerFlame.addCurve(to: p(0.40, 0.55), control1: p(0.45, 0.63), control2: p(0.41, 0.61))
			innerFlame.addCurve(to: p(0.50, 0.38), control1: p(0.39, 0.50), control2: p(0.43, 0.44))
			innerFlame.closeSubpath()
			ctx.addPath(innerFlame)
			ctx.fillPath()
			ctx.setBlendMode(.normal)

			ctx.setLineWidth(max(1.25, s * 0.092))
			ctx.move(to: p(0.19, 0.87))
			ctx.addLine(to: p(0.81, 0.74))
			ctx.strokePath()
			ctx.move(to: p(0.19, 0.74))
			ctx.addLine(to: p(0.81, 0.87))
			ctx.strokePath()

		case .pizza:
			// Clean rounded-crust pizza slice with evenly spaced circular cutouts (even-odd fill).
			let path = CGMutablePath()
			path.move(to: p(0.50, 0.89))
			path.addLine(to: p(0.16, 0.24))
			path.addQuadCurve(to: p(0.84, 0.24), control: p(0.50, 0.08))
			path.closeSubpath()
			path.addEllipse(in: CGRect(x: ox + s * 0.34, y: oy + s * 0.32, width: s * 0.125, height: s * 0.125))
			path.addEllipse(in: CGRect(x: ox + s * 0.54, y: oy + s * 0.36, width: s * 0.115, height: s * 0.115))
			path.addEllipse(in: CGRect(x: ox + s * 0.44, y: oy + s * 0.55, width: s * 0.115, height: s * 0.115))
			ctx.addPath(path)
			ctx.fillPath(using: .evenOdd)

		case .skull:
			// Smooth rounded skull silhouette with balanced eye sockets and teeth notches (even-odd fill).
			let path = CGMutablePath()
			path.addRoundedRect(in: CGRect(x: ox + s * 0.15, y: oy + s * 0.13, width: s * 0.70, height: s * 0.56), cornerWidth: s * 0.29, cornerHeight: s * 0.27)
			path.addRoundedRect(in: CGRect(x: ox + s * 0.28, y: oy + s * 0.61, width: s * 0.44, height: s * 0.24), cornerWidth: s * 0.08, cornerHeight: s * 0.08)
			path.addEllipse(in: CGRect(x: ox + s * 0.27, y: oy + s * 0.35, width: s * 0.17, height: s * 0.17))
			path.addEllipse(in: CGRect(x: ox + s * 0.56, y: oy + s * 0.35, width: s * 0.17, height: s * 0.17))
			path.addRect(CGRect(x: ox + s * 0.415, y: oy + s * 0.74, width: s * 0.05, height: s * 0.12))
			path.addRect(CGRect(x: ox + s * 0.535, y: oy + s * 0.74, width: s * 0.05, height: s * 0.12))
			ctx.addPath(path)
			ctx.fillPath(using: .evenOdd)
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
	let iconName: String
	var size: CGFloat = 13
	var weight: Font.Weight = .semibold
	var color: Color = .primary

	private var customIcon: ArcCustomSpaceIcon? {
		ArcCustomSpaceIcon.resolved(from: iconName)
	}

	private var hasDedicatedVectorGlyph: Bool {
		ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: iconName)
	}

	private var isSystemSymbol: Bool {
		NSImage(systemSymbolName: iconName, accessibilityDescription: nil) != nil
	}

	var body: some View {
		if let customIcon {
			ArcCustomSpaceIconView(icon: customIcon, size: size, color: color)
		} else if hasDedicatedVectorGlyph {
			Canvas { context, canvasSize in
				let nsColor = NSColor(color)
				let resolved = BrowserAppearance.resolveSRGB(nsColor)
				context.withCGContext { cgContext in
					ArcSpaceIconGlyphRenderer.draw(
						iconName: iconName,
						in: cgContext,
						rect: CGRect(origin: .zero, size: canvasSize),
						fillColor: resolved.cgColor
					)
				}
			}
			.frame(width: size, height: size)
		} else if isSystemSymbol {
			Image(systemName: iconName)
				.symbolRenderingMode(.monochrome)
				.font(.system(size: size, weight: weight))
				.foregroundColor(color)
		} else if !iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			Text(iconName)
				.font(.system(size: max(10, size - 1.5)))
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
