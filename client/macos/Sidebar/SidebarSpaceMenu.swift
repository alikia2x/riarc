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
		ctx.setFillColor(fillColor)
		ctx.setStrokeColor(fillColor)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)

		switch self {
		case .planet:
			// Solid Saturn sphere with a tilted elliptical ring: pure negative-space slit across
			// the lower-left face and crisp outer ring ears matching original macOS Arc.
			ctx.beginTransparencyLayer(auxiliaryInfo: nil)
			let sphereDiameter = s * 0.62
			let sphere = CGRect(
				x: rect.midX - sphereDiameter * 0.5,
				y: rect.midY - sphereDiameter * 0.5,
				width: sphereDiameter,
				height: sphereDiameter
			)
			ctx.fillEllipse(in: sphere)

			ctx.saveGState()
			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: 0.52)
			let ringHalfW = s * 0.49
			let ringHalfH = s * 0.145
			let ringWidth = max(1.15, s * 0.088)
			let cutoutWidth = max(1.25, s * 0.092)
			var scaleTransform = CGAffineTransform(scaleX: ringHalfW, y: ringHalfH)

			// Front arc cuts a single clean negative-space gap across the lower face of the sphere.
			let frontArc = CGMutablePath()
			frontArc.addArc(
				center: .zero,
				radius: 1.0,
				startAngle: 0.0,
				endAngle: .pi,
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
			outerClip.addEllipse(in: sphere.insetBy(dx: -s * 0.012, dy: -s * 0.012))
			ctx.addPath(outerClip)
			ctx.clip(using: .evenOdd)

			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: 0.52)
			let fullRing = CGMutablePath()
			fullRing.addEllipse(in: CGRect(x: -1.0, y: -1.0, width: 2.0, height: 2.0))
			if let scaledRing = fullRing.copy(using: &scaleTransform) {
				ctx.setBlendMode(.normal)
				ctx.setLineWidth(ringWidth)
				ctx.addPath(scaledRing)
				ctx.strokePath()
			}
			ctx.restoreGState()
			ctx.endTransparencyLayer()

		case .shapes:
			// Back circle (bottom-right)
			let circle = CGRect(x: ox + s * 0.42, y: oy + s * 0.40, width: s * 0.48, height: s * 0.48)
			ctx.fillEllipse(in: circle)
			// Front rounded triangle (top-left)
			let tri = CGMutablePath()
			tri.move(to: p(0.36, 0.12))
			tri.addLine(to: p(0.64, 0.66))
			tri.addLine(to: p(0.08, 0.66))
			tri.closeSubpath()
			ctx.addPath(tri)
			ctx.fillPath()
			ctx.addPath(tri)
			ctx.setLineWidth(max(1.0, s * 0.08))
			ctx.strokePath()

		case .database:
			// Three solid stacked cylinder discs
			let topOval = CGRect(x: ox + s * 0.14, y: oy + s * 0.11, width: s * 0.72, height: s * 0.24)
			ctx.fillEllipse(in: topOval)
			for bandY in [CGFloat(0.39), CGFloat(0.64)] {
				let band = CGMutablePath()
				band.move(to: p(0.14, bandY))
				band.addCurve(to: p(0.86, bandY), control1: p(0.32, bandY + 0.13), control2: p(0.68, bandY + 0.13))
				band.addLine(to: p(0.86, bandY + 0.14))
				band.addCurve(to: p(0.14, bandY + 0.14), control1: p(0.68, bandY + 0.27), control2: p(0.32, bandY + 0.27))
				band.closeSubpath()
				ctx.addPath(band)
				ctx.fillPath()
			}

		case .music:
			// Bold solid beamed double eighth notes with full tilted oval heads and sturdy angled beam.
			let beam = CGMutablePath()
			beam.move(to: p(0.30, 0.18))
			beam.addLine(to: p(0.84, 0.08))
			beam.addLine(to: p(0.84, 0.26))
			beam.addLine(to: p(0.30, 0.36))
			beam.closeSubpath()
			ctx.addPath(beam)
			ctx.fillPath()

			let stemWidth = max(1.4, s * 0.12)
			ctx.fill(CGRect(x: ox + s * 0.30, y: oy + s * 0.24, width: stemWidth, height: s * 0.54))
			ctx.fill(CGRect(x: ox + s * 0.84 - stemWidth, y: oy + s * 0.14, width: stemWidth, height: s * 0.54))

			ctx.saveGState()
			ctx.translateBy(x: ox + s * 0.26, y: oy + s * 0.79)
			ctx.rotate(by: -0.28)
			ctx.fillEllipse(in: CGRect(x: -s * 0.175, y: -s * 0.125, width: s * 0.35, height: s * 0.25))
			ctx.restoreGState()

			ctx.saveGState()
			ctx.translateBy(x: ox + s * 0.68, y: oy + s * 0.70)
			ctx.rotate(by: -0.28)
			ctx.fillEllipse(in: CGRect(x: -s * 0.175, y: -s * 0.125, width: s * 0.35, height: s * 0.25))
			ctx.restoreGState()

		case .code:
			// Bold clean angle brackets < >
			ctx.setLineWidth(max(1.5, s * 0.125))
			let left = CGMutablePath()
			left.move(to: p(0.38, 0.24))
			left.addLine(to: p(0.12, 0.50))
			left.addLine(to: p(0.38, 0.76))
			ctx.addPath(left)
			ctx.strokePath()

			let right = CGMutablePath()
			right.move(to: p(0.62, 0.24))
			right.addLine(to: p(0.88, 0.50))
			right.addLine(to: p(0.62, 0.76))
			ctx.addPath(right)
			ctx.strokePath()

		case .terminal:
			// Bold solid filled rounded square with crisp `>_` cutout matching original macOS Arc.
			ctx.beginTransparencyLayer(auxiliaryInfo: nil)
			let box = CGPath(
				roundedRect: CGRect(x: ox + s * 0.08, y: oy + s * 0.11, width: s * 0.84, height: s * 0.78),
				cornerWidth: s * 0.20,
				cornerHeight: s * 0.20,
				transform: nil
			)
			ctx.addPath(box)
			ctx.fillPath()

			ctx.setBlendMode(.clear)
			ctx.setLineWidth(max(1.3, s * 0.095))
			let prompt = CGMutablePath()
			prompt.move(to: p(0.26, 0.32))
			prompt.addLine(to: p(0.44, 0.46))
			prompt.addLine(to: p(0.26, 0.60))
			ctx.addPath(prompt)
			ctx.strokePath()

			let cursor = CGMutablePath()
			cursor.move(to: p(0.49, 0.61))
			cursor.addLine(to: p(0.68, 0.61))
			ctx.addPath(cursor)
			ctx.strokePath()
			ctx.setBlendMode(.normal)
			ctx.endTransparencyLayer()

		case .copy:
			// Bold solid overlapping rounded squares with crisp gap separating front and back tiles.
			ctx.beginTransparencyLayer(auxiliaryInfo: nil)
			let backRect = CGRect(x: ox + s * 0.08, y: oy + s * 0.08, width: s * 0.66, height: s * 0.66)
			let backPath = CGPath(roundedRect: backRect, cornerWidth: s * 0.17, cornerHeight: s * 0.17, transform: nil)
			ctx.addPath(backPath)
			ctx.fillPath()

			let frontRect = CGRect(x: ox + s * 0.26, y: oy + s * 0.26, width: s * 0.66, height: s * 0.66)
			let gap = max(1.15, s * 0.088)
			let cutoutRect = frontRect.insetBy(dx: -gap, dy: -gap)
			let cutoutPath = CGPath(roundedRect: cutoutRect, cornerWidth: s * 0.21, cornerHeight: s * 0.21, transform: nil)
			ctx.setBlendMode(.clear)
			ctx.addPath(cutoutPath)
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			let frontPath = CGPath(roundedRect: frontRect, cornerWidth: s * 0.17, cornerHeight: s * 0.17, transform: nil)
			ctx.addPath(frontPath)
			ctx.fillPath()
			ctx.endTransparencyLayer()

		case .campfire:
			// Solid flame body
			let flame = CGMutablePath()
			flame.move(to: p(0.50, 0.08))
			flame.addCurve(to: p(0.76, 0.54), control1: p(0.67, 0.24), control2: p(0.80, 0.38))
			flame.addCurve(to: p(0.50, 0.74), control1: p(0.73, 0.68), control2: p(0.62, 0.74))
			flame.addCurve(to: p(0.24, 0.54), control1: p(0.38, 0.74), control2: p(0.27, 0.68))
			flame.addCurve(to: p(0.50, 0.08), control1: p(0.20, 0.38), control2: p(0.33, 0.24))
			flame.closeSubpath()
			ctx.addPath(flame)
			ctx.fillPath()
			// Crossed firewood logs below
			ctx.setLineWidth(max(1.4, s * 0.11))
			ctx.move(to: p(0.18, 0.88))
			ctx.addLine(to: p(0.82, 0.74))
			ctx.strokePath()
			ctx.move(to: p(0.18, 0.74))
			ctx.addLine(to: p(0.82, 0.88))
			ctx.strokePath()

		case .pizza:
			// Solid pizza slice with crust arc and pepperoni cutouts (even-odd fill)
			let path = CGMutablePath()
			path.move(to: p(0.50, 0.90))
			path.addLine(to: p(0.14, 0.22))
			path.addQuadCurve(to: p(0.86, 0.22), control: p(0.50, 0.08))
			path.closeSubpath()
			// Toppings punched out cleanly with even-odd rule
			path.addEllipse(in: CGRect(x: ox + s * 0.34, y: oy + s * 0.34, width: s * 0.13, height: s * 0.13))
			path.addEllipse(in: CGRect(x: ox + s * 0.54, y: oy + s * 0.38, width: s * 0.12, height: s * 0.12))
			path.addEllipse(in: CGRect(x: ox + s * 0.44, y: oy + s * 0.56, width: s * 0.12, height: s * 0.12))
			ctx.addPath(path)
			ctx.fillPath(using: .evenOdd)

		case .skull:
			// Friendly solid rounded skull with eye sockets & jaw teeth (even-odd fill)
			let path = CGMutablePath()
			path.addRoundedRect(in: CGRect(x: ox + s * 0.14, y: oy + s * 0.12, width: s * 0.72, height: s * 0.58), cornerWidth: s * 0.30, cornerHeight: s * 0.28)
			path.addRoundedRect(in: CGRect(x: ox + s * 0.27, y: oy + s * 0.62, width: s * 0.46, height: s * 0.24), cornerWidth: s * 0.08, cornerHeight: s * 0.08)
			// Eye cutouts
			path.addEllipse(in: CGRect(x: ox + s * 0.26, y: oy + s * 0.35, width: s * 0.18, height: s * 0.18))
			path.addEllipse(in: CGRect(x: ox + s * 0.56, y: oy + s * 0.35, width: s * 0.18, height: s * 0.18))
			// Teeth notches
			path.addRect(CGRect(x: ox + s * 0.41, y: oy + s * 0.74, width: s * 0.055, height: s * 0.13))
			path.addRect(CGRect(x: ox + s * 0.535, y: oy + s * 0.74, width: s * 0.055, height: s * 0.13))
			ctx.addPath(path)
			ctx.fillPath(using: .evenOdd)
		}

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

	private var isSystemSymbol: Bool {
		NSImage(systemSymbolName: iconName, accessibilityDescription: nil) != nil
	}

	var body: some View {
		if let customIcon {
			ArcCustomSpaceIconView(icon: customIcon, size: size + 1.5, color: color)
		} else if isSystemSymbol {
			Image(systemName: iconName)
				.symbolRenderingMode(.monochrome)
				.font(.system(size: size, weight: weight))
				.foregroundColor(color)
		} else if !iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			Text(iconName)
				.font(.system(size: size))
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
		@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
	}
}
