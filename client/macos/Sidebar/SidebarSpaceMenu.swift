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

struct SidebarSpaceIconPickerPopover: View {
	@Binding var selectedIcon: String
	var onSelect: (String) -> Void
	@State private var customInput = ""

	private static let emojiPresets: [String] = [
		"✨", "🚀", "💼", "🎨", "📚", "🎵",
		"🌿", "🔥", "⚡", "🎮", "🧪", "🌍"
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Choose Icon")
				.font(.system(size: 12, weight: .semibold))

			LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
				ForEach(SidebarAppearance.spaceIconPresets, id: \.self) { symbol in
					Button {
						selectedIcon = symbol
						onSelect(symbol)
					} label: {
						Image(systemName: symbol)
							.font(.system(size: 13))
							.frame(width: 26, height: 26)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(selectedIcon == symbol ? Color.accentColor.opacity(0.22) : Color.clear)
							)
					}
					.buttonStyle(.plain)
				}
			}

			Divider()

			LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
				ForEach(Self.emojiPresets, id: \.self) { emoji in
					Button {
						selectedIcon = emoji
						onSelect(emoji)
					} label: {
						Text(emoji)
							.font(.system(size: 14))
							.frame(width: 26, height: 26)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(selectedIcon == emoji ? Color.accentColor.opacity(0.22) : Color.clear)
							)
					}
					.buttonStyle(.plain)
				}
			}

			HStack(spacing: 6) {
				TextField("Emoji or SF Symbol…", text: $customInput)
					.textFieldStyle(.roundedBorder)
					.font(.system(size: 11.5))
					.onSubmit {
						commitCustom()
					}
				Button("Use") {
					commitCustom()
				}
				.controlSize(.small)
				.disabled(customInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			}
		}
		.padding(12)
		.frame(width: 224)
	}

	private func commitCustom() {
		let trimmed = customInput.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		selectedIcon = trimmed
		onSelect(trimmed)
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
	let onDeleteSpace: () -> Void
}

struct SidebarSpaceMenuContent: View {
	let spaceID: UUID
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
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
				Button {
					actions.onSelectProfile(profile.id)
				} label: {
					Text(profile.id == currentProfileID ? "✓ \(profile.name)" : profile.name)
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
		if !exportTargetSpaces.isEmpty {
			Divider()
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
		}
		Divider()
		Button("Delete Space", role: .destructive) {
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
	let foreground: NSColor
	let hoverFill: NSColor
	let isMenuOpen: Binding<Bool>
	let actions: SidebarSpaceMenuActions

	func makeCoordinator() -> Coordinator {
		Coordinator(isMenuOpen: isMenuOpen, actions: actions)
	}

	func makeNSView(context: Context) -> NSButton {
		let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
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
		updateButtonAppearance(nsView)
	}

	private func updateButtonAppearance(_ button: NSButton) {
		let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Space Options")
		let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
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

		init(isMenuOpen: Binding<Bool>, actions: SidebarSpaceMenuActions) {
			self.isMenuOpen = isMenuOpen
			self.actions = actions
		}

		@objc func openMenu(_ sender: NSButton) {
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

			if !exportTargetSpaces.isEmpty {
				menu.addItem(NSMenuItem.separator())
				let exportParent = NSMenuItem(title: "Export “\(spaceName)” into Folder", action: nil, keyEquivalent: "")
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
			}

			menu.addItem(NSMenuItem.separator())
			add("Delete Space", selector: #selector(handleDeleteSpace), enabled: canDeleteSpace)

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
		@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
	}
}

struct SidebarNewProfilePopover: View {
	let title: String
	@Binding var profileName: String
	@Binding var isPresented: Bool
	let onCommit: (String) -> Void
	@FocusState private var fieldFocused: Bool

	private var trimmed: String {
		profileName.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(title)
				.font(.system(size: 12, weight: .semibold))
			TextField("Profile Name", text: $profileName)
				.textFieldStyle(.roundedBorder)
				.frame(width: 200)
				.focused($fieldFocused)
				.onSubmit {
					submit()
				}
			HStack {
				Spacer()
				Button("Cancel") { isPresented = false }
				Button("Create") { submit() }
					.disabled(trimmed.isEmpty)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(10)
		.onAppear {
			DispatchQueue.main.async {
				fieldFocused = true
			}
		}
	}

	private func submit() {
		guard !trimmed.isEmpty else { return }
		isPresented = false
		onCommit(trimmed)
	}
}
