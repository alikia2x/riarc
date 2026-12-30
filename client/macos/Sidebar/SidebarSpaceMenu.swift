import AppKit
import SwiftUI

extension ArcCustomSpaceIcon {
	func draw(in ctx: CGContext, rect: CGRect, fillColor: CGColor) {
		_ = IoniconsSpaceGlyphs.draw(
			canonicalToken: rawValue,
			in: ctx,
			rect: rect,
			fillColor: fillColor
		)
	}

	func renderTemplateNSImage(pointSize: CGFloat = 14) -> NSImage {
		if let image = IoniconsSpaceGlyphs.renderTemplateNSImage(
			canonicalToken: rawValue,
			pointSize: pointSize
		) {
			return image
		}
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
