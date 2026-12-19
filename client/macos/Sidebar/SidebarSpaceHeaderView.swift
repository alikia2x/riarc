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
	static let rowHeight: CGFloat = 36
	static let titleFontSize: CGFloat = 12.5
	static let ellipsisButtonSize: CGFloat = 24

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var ellipsisHovered = false
	@State private var isMenuOpen = false
	@State private var renameState = SidebarSpaceRenameState()
	@State private var showingIconPicker = false
	@State private var draftIcon = "sparkles"
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var editingThemeSpaceID: UUID?
	@State private var suppressThemeCommit = false

	static func display(for snapshot: SidebarSnapshot) -> SidebarSpaceHeaderDisplay? {
		guard let space = snapshot.activeSpace else { return nil }
		return SidebarSpaceHeaderDisplay(
			id: space.id,
			title: space.name,
			iconName: space.iconName,
			theme: space.theme
		)
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var hasPinnedItems: Bool {
		!model.pinnedNodes.isEmpty
	}

	static func resolvedIconNSColor(
		colors: BrowserColors,
		theme: SpaceTheme,
		isDropTarget: Bool
	) -> NSColor {
		if let accent = colors.themeAccentColor(for: theme) {
			return accent
		}
		return isDropTarget ? colors.text : colors.secondaryText
	}

	private func iconColor(for space: SpaceRecord) -> Color {
		Color(
			nsColor: Self.resolvedIconNSColor(
				colors: colors,
				theme: activeTheme,
				isDropTarget: isSpaceHeaderDropTarget
			)
		)
	}

	private var shouldShowEllipsis: Bool {
		!renameState.isRenaming && !model.hasActiveDrag && (hovered || isMenuOpen || showingIconPicker || showingThemePicker)
	}

	private var isSpaceHeaderDropTarget: Bool {
		model.dropTarget == .spaceHeader
	}

	var body: some View {
		Group {
			if let space = model.snapshot.activeSpace {
				let exportTargets = model.sameProfileOtherSpaces(for: space.id)
				HStack(spacing: 7) {
					if hasPinnedItems && model.snapshot.isPinnedSectionCollapsed {
						Image(systemName: "chevron.right")
							.font(.system(size: 11.5, weight: .bold))
							.foregroundColor(Color(nsColor: colors.spaceHeaderText))
							.frame(width: 16, height: 16)
					} else if hasPinnedItems && hovered && !renameState.isRenaming {
						Image(systemName: "chevron.down")
							.font(.system(size: 11.5, weight: .bold))
							.foregroundColor(Color(nsColor: colors.spaceHeaderText))
							.frame(width: 16, height: 16)
					} else if !space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						SidebarSpaceIconView(iconName: space.iconName, size: 13, weight: .semibold, color: iconColor(for: space))
							.frame(width: 16, height: 16)
					}

					if renameState.isRenaming {
						SidebarInlineRenameTextField(
							text: $renameState.draftName,
							placeholder: "Space Name",
							font: .systemFont(ofSize: Self.titleFontSize, weight: .semibold),
							textColor: colors.text,
							selectionFillColor: colors.commandSelectionColor(for: activeTheme),
							selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
							onCommit: { commitRename(space) },
							onCancel: { renameState.cancel() }
						)
						.frame(height: 20)
						.id(space.id)
					} else {
						Text(space.name)
							.font(.system(size: Self.titleFontSize, weight: .semibold))
							.foregroundColor(Color(nsColor: isSpaceHeaderDropTarget ? colors.text : colors.spaceHeaderText))
							.lineLimit(1)
							.truncationMode(.tail)
							.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isSpaceHeaderDropTarget)
					}

					Spacer(minLength: 4)

					if shouldShowEllipsis {
						SpaceMenuOptionsButton(
							spaceID: space.id,
							spaceName: space.name,
							currentProfileID: space.profileID,
							profiles: model.snapshot.profiles,
							exportTargetSpaces: exportTargets,
							canDeleteSpace: model.snapshot.spaces.count > 1,
							foreground: colors.spaceHeaderText,
							hoverFill: isMenuOpen ? colors.selected : (ellipsisHovered ? colors.hover : .clear),
							isMenuOpen: $isMenuOpen,
							actions: menuActions(for: space)
						)
						.frame(width: Self.ellipsisButtonSize, height: Self.ellipsisButtonSize)
						.onHover { ellipsisHovered = $0 }
					}
				}
				.padding(.leading, SidebarAppearance.outerHorizontalPadding + 10)
				.padding(.trailing, SidebarAppearance.outerHorizontalPadding + 4)
				.frame(height: Self.rowHeight)
				.background(
					GeometryReader { proxy in
						Color.clear.preference(
							key: SpaceHeaderFramePreferenceKey.self,
							value: proxy.frame(in: .named("sidebar-root"))
						)
					}
				)
				.contentShape(Rectangle())
				.onTapGesture {
					if hasPinnedItems && !renameState.isRenaming {
						model.togglePinnedSectionCollapsed(space.id)
					}
				}
				.onHover { inside in
					hovered = inside
					if !inside {
						ellipsisHovered = false
					}
				}
				.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarSpaceHeaderDropDelegate(model: model))
				.contextMenu {
					SidebarSpaceMenuContent(
						spaceID: space.id,
						spaceName: space.name,
						currentProfileID: space.profileID,
						profiles: model.snapshot.profiles,
						exportTargetSpaces: exportTargets,
						canDeleteSpace: model.snapshot.spaces.count > 1,
						actions: menuActions(for: space)
					)
				}
				.popover(isPresented: $showingIconPicker, arrowEdge: .trailing) {
					SidebarIconPickerPopover(
						selectedIcon: $draftIcon,
						showsReset: !draftIcon.isEmpty,
						theme: activeTheme,
						onSelect: { symbol in
							showingIconPicker = false
							model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
						},
						onReset: {
							showingIconPicker = false
							model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
						}
					)
					.sidebarPopoverAppearance(for: activeTheme)
				}
				.floatingThemePickerPanel(isPresented: $showingThemePicker) {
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
			}
		}
		.onValueChange(of: model.snapshot.activeSpace?.id) { _ in
			renameState.sync(activeSpace: model.snapshot.activeSpace)
			if showingThemePicker {
				suppressThemeCommit = true
				let targetModel = model
				DispatchQueue.main.async { [weak targetModel] in
					targetModel?.previewTheme(nil)
				}
			}
			showingIconPicker = false
			showingThemePicker = false
			isMenuOpen = false
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				let targetModel = model
				DispatchQueue.main.async { [weak targetModel] in
					targetModel?.previewTheme(nil)
				}
			}
			showingIconPicker = false
			showingThemePicker = false
			isMenuOpen = false
		}
		.onValueChange(of: model.editThemeRequestToken) { _ in
			guard let space = model.snapshot.activeSpace else { return }
			renameState.cancel()
			showingIconPicker = false
			isMenuOpen = false
			suppressThemeCommit = false
			editingThemeSpaceID = space.id
			draftTheme = space.theme
			showingThemePicker = true
		}
		.onValueChange(of: model.renameSpaceRequestToken) { _ in
			guard let space = model.snapshot.activeSpace else { return }
			if showingThemePicker {
				suppressThemeCommit = true
				let targetModel = model
				DispatchQueue.main.async { [weak targetModel] in
					targetModel?.previewTheme(nil)
				}
			}
			showingIconPicker = false
			showingThemePicker = false
			isMenuOpen = false
			beginRename(space)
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
				model.requestCreateProfile(assigningToSpaceID: space.id)
			},
			onNewFolder: {
				model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
			},
			onExportIntoSpace: { targetSpaceID in
				model.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
			},
			onManageSpaces: {
				model.openLibrary(tab: .spaces)
			},
			onDeleteSpace: {
				model.deleteSpace(space.id)
			}
		)
	}

	private func beginRename(_ space: SpaceRecord) {
		renameState.begin(space: space)
	}

	private func commitRename(_ space: SpaceRecord) {
		guard let newName = renameState.commitName(for: space) else { return }
		model.renameSpace(space.id, name: newName)
	}
}

private struct SidebarSpaceHeaderDropDelegate: DropDelegate {
	static let emptyFavoritesTopTriggerHeight: CGFloat = 9
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		updateTarget(info)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget(info) else { return DropProposal(operation: .forbidden) }
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.clearDropTargetIfMatches { $0 == .spaceHeader }
	}

	func performDrop(info: DropInfo) -> Bool {
		if model.favorites.isEmpty,
		   model.isDraggedItemTab,
		   model.isTargetingFavorites,
		   let favoriteTarget = model.targetForFavoritesHeaderDrop() {
			return model.acceptInProcessDrop(info: info, target: favoriteTarget)
		}
		guard let draggedID = model.draggedItemID, model.canDrop(draggedID, at: .spaceHeader) else {
			return false
		}
		return model.acceptInProcessDrop(info: info, target: .spaceHeader)
	}

	@discardableResult
	private func updateTarget(_ info: DropInfo) -> Bool {
		if model.favorites.isEmpty,
		   model.isDraggedItemTab,
		   !model.shouldShowEmptyFavoritesDropZone,
		   info.location.y <= Self.emptyFavoritesTopTriggerHeight {
			model.revealEmptyFavoritesFromTopEdge()
			return true
		}
		if let draggedID = model.draggedItemID, model.canDrop(draggedID, at: .spaceHeader) {
			model.setDropTarget(.spaceHeader)
			return true
		}
		model.clearDropTargetIfMatches { $0 == .spaceHeader }
		return false
	}
}
