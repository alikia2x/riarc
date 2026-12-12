import AppKit
import SwiftUI

struct SidebarSpaceHeaderDisplay: Equatable {
	let id: UUID
	let title: String
	let iconName: String
	let theme: SpaceTheme
}

struct SidebarSpaceRenameState: Equatable {
	var isRenaming = false
	var editingSpaceID: UUID?
	var draftName = ""

	mutating func begin(space: SpaceRecord) {
		isRenaming = true
		editingSpaceID = space.id
		draftName = space.name
	}

	mutating func cancel() {
		isRenaming = false
		editingSpaceID = nil
		draftName = ""
	}

	mutating func sync(activeSpace: SpaceRecord?) {
		guard editingSpaceID != activeSpace?.id else { return }
		isRenaming = false
		editingSpaceID = activeSpace?.id
		draftName = activeSpace?.name ?? ""
	}

	mutating func commitName(for space: SpaceRecord) -> String? {
		let targetSpaceID = editingSpaceID
		let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
		cancel()
		guard targetSpaceID == nil || targetSpaceID == space.id else { return nil }
		guard !trimmed.isEmpty, trimmed != space.name else { return nil }
		return trimmed
	}
}

struct SidebarSpaceHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var isMenuOpen = false
	@State private var renameState = SidebarSpaceRenameState()
	@State private var showingIconPicker = false
	@State private var draftIcon = "sparkles"
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var editingThemeSpaceID: UUID?
	@State private var suppressThemeCommit = false
	@State private var showingNewProfile = false
	@State private var newProfileName = ""
	@FocusState private var renameFocused: Bool

	static func display(for snapshot: SidebarSnapshot) -> SidebarSpaceHeaderDisplay? {
		guard let space = snapshot.activeSpace else { return nil }
		return SidebarSpaceHeaderDisplay(
			id: space.id,
			title: space.name,
			iconName: space.iconName,
			theme: space.theme
		)
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var hasPinnedItems: Bool {
		!model.pinnedNodes.isEmpty
	}

	private func iconColor(for space: SpaceRecord) -> Color {
		let theme = model.previewedTheme ?? space.theme
		if theme.style != .default, let primary = theme.colors.first {
			let luminance = BrowserAppearance.relativeLuminance(r: primary.red, g: primary.green, b: primary.blue)
			if (colors.isDark && luminance > 0.22) || (!colors.isDark && luminance < 0.45) {
				return Color(red: primary.red, green: primary.green, blue: primary.blue)
			}
		}
		return Color(nsColor: colors.secondaryText)
	}

	private var shouldShowEllipsis: Bool {
		!renameState.isRenaming && (hovered || isMenuOpen || showingIconPicker || showingThemePicker || showingNewProfile)
	}

	private var showsHoverPill: Bool {
		hovered || isMenuOpen || showingIconPicker || showingThemePicker || showingNewProfile
	}

	var body: some View {
		Group {
			if let space = model.snapshot.activeSpace {
				HStack(spacing: 7) {
					if hasPinnedItems {
						Image(systemName: model.snapshot.isPinnedSectionCollapsed ? "chevron.right" : "chevron.down")
							.font(.system(size: 11, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.frame(width: 16, height: 16)
					} else if !space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						SidebarSpaceIconView(iconName: space.iconName, size: 12.5, weight: .semibold, color: iconColor(for: space))
							.frame(width: 16, height: 16)
					}

					if renameState.isRenaming {
						TextField("Space Name", text: $renameState.draftName)
							.textFieldStyle(.plain)
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.text))
							.focused($renameFocused)
							.id(space.id)
							.onSubmit { commitRename(space) }
							.onExitCommand {
								renameState.cancel()
								renameFocused = false
							}
							.onChange(of: renameFocused) { wasFocused, isNowFocused in
								if wasFocused && !isNowFocused && renameState.isRenaming {
									commitRename(space)
								}
							}
					} else {
						Text(space.name)
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.text))
							.lineLimit(1)
							.truncationMode(.tail)
					}

					Spacer(minLength: 4)

					if shouldShowEllipsis {
						SpaceMenuOptionsButton(
							spaceID: space.id,
							currentProfileID: space.profileID,
							profiles: model.snapshot.profiles,
							canDeleteSpace: model.snapshot.spaces.count > 1,
							foreground: colors.secondaryText,
							hoverFill: isMenuOpen ? colors.selected : colors.hover,
							isMenuOpen: $isMenuOpen,
							actions: menuActions(for: space)
						)
						.frame(width: 22, height: 22)
					}
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 4)
				.frame(height: 30)
				.background(
					RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
						.fill(Color(nsColor: showsHoverPill ? colors.hover : .clear))
				)
				.padding(.horizontal, 6)
				.contentShape(Rectangle())
				.onTapGesture {
					if hasPinnedItems && !renameState.isRenaming {
						model.togglePinnedSectionCollapsed(space.id)
					}
				}
				.onHover { hovered = $0 }
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: showsHoverPill)
				.contextMenu {
					SidebarSpaceMenuContent(
						spaceID: space.id,
						currentProfileID: space.profileID,
						profiles: model.snapshot.profiles,
						canDeleteSpace: model.snapshot.spaces.count > 1,
						actions: menuActions(for: space)
					)
				}
				.popover(isPresented: $showingIconPicker, arrowEdge: .trailing) {
					SidebarSpaceIconPickerPopover(selectedIcon: $draftIcon) { symbol in
						showingIconPicker = false
						model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
					}
				}
				.popover(isPresented: $showingThemePicker, arrowEdge: .trailing) {
					SidebarThemePickerPopover(
						theme: $draftTheme,
						onLiveChange: { updated in
							model.previewTheme(updated)
						},
						onCommit: { finalTheme in
							let targetID = editingThemeSpaceID ?? space.id
							editingThemeSpaceID = nil
							guard !suppressThemeCommit else {
								suppressThemeCommit = false
								model.previewTheme(nil)
								return
							}
							model.updateSpaceTheme(targetID, theme: finalTheme, iconName: nil)
						}
					)
				}
				.popover(isPresented: $showingNewProfile, arrowEdge: .trailing) {
					SidebarNewProfilePopover(
						title: "New Profile",
						profileName: $newProfileName,
						isPresented: $showingNewProfile
					) { createdName in
						model.createProfileAndAssignSpace(space.id, profileName: createdName)
					}
				}
			}
		}
		.onChange(of: model.snapshot.activeSpace?.id) { _, _ in
			renameState.sync(activeSpace: model.snapshot.activeSpace)
			renameFocused = false
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
			showingNewProfile = false
			isMenuOpen = false
		}
		.onChange(of: model.popoverDismissToken) { _, _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
			showingNewProfile = false
			isMenuOpen = false
		}
	}

	private func menuActions(for space: SpaceRecord) -> SidebarSpaceMenuActions {
		SidebarSpaceMenuActions(
			onChangeIcon: {
				draftIcon = space.iconName
				showingIconPicker = true
			},
			onRename: {
				beginRename(space)
			},
			onEditTheme: {
				suppressThemeCommit = false
				editingThemeSpaceID = space.id
				draftTheme = space.theme
				showingThemePicker = true
			},
			onSelectProfile: { profileID in
				model.reassignSpaceProfile(space.id, to: profileID)
			},
			onNewProfile: {
				newProfileName = ""
				showingNewProfile = true
			},
			onNewFolder: {
				model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
			},
			onDeleteSpace: {
				model.deleteSpace(space.id)
			}
		)
	}

	private func beginRename(_ space: SpaceRecord) {
		renameState.begin(space: space)
		DispatchQueue.main.async {
			renameFocused = true
		}
	}

	private func commitRename(_ space: SpaceRecord) {
		guard let newName = renameState.commitName(for: space) else { return }
		model.renameSpace(space.id, name: newName)
	}
}
