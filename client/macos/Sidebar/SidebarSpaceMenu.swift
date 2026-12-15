import AppKit
import SwiftUI

struct SidebarSpaceIconView: View {
	let iconName: String
	var size: CGFloat = 12.5
	var weight: Font.Weight = .semibold
	var color: Color = .primary

	private var isSystemSymbol: Bool {
		NSImage(systemSymbolName: iconName, accessibilityDescription: nil) != nil
	}

	var body: some View {
		if isSystemSymbol {
			Image(systemName: iconName)
				.font(.system(size: size, weight: weight))
				.foregroundColor(color)
		} else {
			Text(iconName.isEmpty ? "✨" : iconName)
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

	func makeCoordinator() -> Coordinator {
		Coordinator(isMenuOpen: isMenuOpen, actions: actions)
	}

	func makeNSView(context: Context) -> NSButton {
		let button = NSButton(
			frame: NSRect(
				x: 0,
				y: 0,
				width: SidebarSpaceHeaderView.ellipsisButtonSize,
				height: SidebarSpaceHeaderView.ellipsisButtonSize
			)
		)
		button.isBordered = false
		button.title = ""
		button.imagePosition = .imageOnly
		button.bezelStyle = .regularSquare
		button.focusRingType = .none
		button.wantsLayer = true
		button.layer?.cornerRadius = 6
		button.target = context.coordinator
		button.action = #selector(Coordinator.openMenu(_:))
		updateButtonAppearance(button)
		return button
	}

	func updateNSView(_ nsView: NSButton, context: Context) {
		context.coordinator.actions = actions
		context.coordinator.spaceName = spaceName
		context.coordinator.profiles = profiles
		context.coordinator.exportTargetSpaces = exportTargetSpaces
		context.coordinator.currentProfileID = currentProfileID
		context.coordinator.canDeleteSpace = canDeleteSpace
		context.coordinator.showsManageSpaces = showsManageSpaces
		updateButtonAppearance(nsView)
	}

	private func updateButtonAppearance(_ button: NSButton) {
		let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Space Options")
		let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
		button.image = image?.withSymbolConfiguration(config)
		button.contentTintColor = foreground
		button.layer?.backgroundColor = hoverFill.cgColor
		button.toolTip = "Space Options"
		button.setAccessibilityLabel("Space Options")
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
