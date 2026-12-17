import AppKit
import SwiftUI

struct SidebarSpaceSwitcherView: View {
	static let topPadding: CGFloat = 4
	static let bottomPadding: CGFloat = 8
	static let height: CGFloat = 40

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var showingPlusPopover = false
	@State private var libraryButtonHovered = false
	@State private var plusButtonHovered = false
	@State private var renamingSpace: SidebarSpaceItem?
	@State private var renameDraft = ""

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func activeSpaceIconNSColor(
		colors: BrowserColors,
		theme: SpaceTheme
	) -> NSColor {
		colors.themeAccentColor(for: theme) ?? colors.text
	}

	static func inactiveSpaceIconSaturation(isActive: Bool) -> Double {
		isActive ? 1.0 : 0.0
	}

	var body: some View {
		HStack(spacing: 6) {
			if !model.isCreatingSpace {
				Button {
					model.toggleLibrary()
				} label: {
					Image(systemName: "archivebox")
						.font(.system(size: 14.5, weight: .semibold))
						.foregroundColor(Color(nsColor: libraryButtonHovered ? colors.text : colors.toolbarIcon))
						.frame(width: 28, height: 28)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(libraryButtonHovered ? Color(nsColor: colors.hover) : .clear)
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.arcPillTooltip(
					ArcTooltipContent.action(
						"View Library",
						commandID: "openLibrary",
						fallbackCommand: .openLibrary
					),
					isHovered: SidebarViewModel.shouldShowLibraryButtonTooltip(
						isHovered: libraryButtonHovered,
						isHoverStackPresented: model.isLibraryHoverStackPresented,
						hasQuickStackItems: !model.quickStackItems.isEmpty,
						isCreatingSpace: model.isCreatingSpace
					),
					enabled: !model.isLibraryHoverStackPresented && model.quickStackItems.isEmpty,
					placement: .above
				)
				.accessibilityLabel(Text("View Library"))
				.onHover { hovering in
					libraryButtonHovered = hovering
					model.libraryButtonHoverChanged(hovering)
				}
			}

			GeometryReader { proxy in
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 4) {
						ForEach(model.snapshot.spaces) { space in
							SidebarSpaceButton(
								space: space,
								model: model,
								colors: colors,
								onBeginRename: {
									renameDraft = space.name
									renamingSpace = space
								}
							)
						}
					}
					.padding(.vertical, 1)
					.frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .center)
				}
			}
			.frame(height: 26)
			.frame(maxWidth: .infinity)

			if !model.isCreatingSpace {
				Button {
					showingPlusPopover.toggle()
				} label: {
					Image(systemName: showingPlusPopover ? "xmark" : "plus")
						.font(.system(size: 14.5, weight: .semibold))
						.foregroundColor(Color(nsColor: (showingPlusPopover || plusButtonHovered) ? colors.text : colors.toolbarIcon))
						.frame(width: 28, height: 28)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(showingPlusPopover ? Color(nsColor: colors.selected) : (plusButtonHovered ? Color(nsColor: colors.hover) : .clear))
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.onHover { plusButtonHovered = $0 }
				.arcPillTooltip(
					ArcTooltipContent(title: "New Space, Folder, or Tab"),
					isHovered: plusButtonHovered,
					enabled: !showingPlusPopover,
					placement: .above
				)
				.accessibilityLabel(Text(showingPlusPopover ? "Close Create Menu" : "Create Menu"))
				.popover(isPresented: $showingPlusPopover, arrowEdge: .top) {
					SidebarPlusActionPopover(model: model, isPresented: $showingPlusPopover)
						.sidebarPopoverAppearance(for: activeTheme)
				}
			}
		}
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.padding(.top, Self.topPadding)
		.padding(.bottom, Self.bottomPadding)
		.frame(height: Self.height)
		.contentShape(Rectangle())
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceSwitcherFooterDropDelegate(model: model)
		)
		.popover(item: $renamingSpace, arrowEdge: .top) { space in
			VStack(alignment: .leading, spacing: 8) {
				Text("Rename Space")
					.font(.system(size: 12, weight: .semibold))
				SidebarInlineRenameTextField(
					text: $renameDraft,
					placeholder: "Space Name",
					font: .systemFont(ofSize: 13),
					textColor: colors.text,
					selectionFillColor: colors.commandSelectionColor(for: activeTheme),
					selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
					isBordered: true,
					commitOnFocusLoss: false,
					onCommit: { commitSpaceRename(space) },
					onCancel: { renamingSpace = nil }
				)
				.frame(width: 190, height: 22)
				HStack {
					Spacer()
					Button("Cancel") { renamingSpace = nil }
					Button("Save") { commitSpaceRename(space) }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(10)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.snapshot.activeSpaceID)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: showingPlusPopover)
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingPlusPopover = false
			renamingSpace = nil
		}
	}

	private func commitSpaceRename(_ space: SidebarSpaceItem) {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		renamingSpace = nil
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}
}

private struct SidebarPlusActionPopover: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			SidebarPlusActionRow(
				title: "New Space",
				symbol: "plus.rectangle.on.folder",
				shortcut: nil
			) {
				isPresented = false
				model.beginCreateSpace()
			}

			SidebarPlusActionRow(
				title: "New Folder",
				symbol: "folder",
				shortcut: nil
			) {
				isPresented = false
				model.createFolder(title: "New Folder", parentFolderID: nil)
			}
			.disabled(model.snapshot.activeSpace == nil)

			Divider()
				.padding(.vertical, 4)
				.padding(.horizontal, 6)

			SidebarPlusActionRow(
				title: "New Split",
				symbol: "rectangle.split.2x1",
				shortcut: "⌃⇧="
			) {
				isPresented = false
				model.perform(.newSplit)
			}
			.disabled(!model.snapshot.canCreateSplit)

			SidebarPlusActionRow(
				title: "New Tab",
				symbol: "plus.square",
				shortcut: "⌘T"
			) {
				isPresented = false
				model.perform(.newTab)
			}
		}
		.padding(8)
		.frame(width: 212)
	}
}

private struct SidebarPlusActionRow: View {
	let title: String
	let symbol: String
	let shortcut: String?
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Image(systemName: symbol)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(.primary)
					.frame(width: 18)

				Text(title)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(.primary)

				Spacer(minLength: 8)

				if let shortcut {
					Text(shortcut)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.secondary)
				}
			}
			.padding(.horizontal, 10)
			.frame(height: 30)
			.background(
				RoundedRectangle(cornerRadius: 7)
					.fill(hovered ? Color.primary.opacity(0.08) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
	}
}

private struct SidebarSpaceButton: View {
	let space: SidebarSpaceItem
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	let onBeginRename: () -> Void

	@State private var hovered = false
	@State private var showingIconPicker = false
	@State private var draftIcon = "sparkles"
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var hasCustomIcon: Bool {
		!space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	private var isPopoverOpen: Bool {
		showingIconPicker || showingThemePicker
	}

	private var activeHighlighted: Bool {
		space.isActive && !model.isCreatingSpace
	}

	private var isDragDropHovered: Bool {
		model.hasActiveDrag && model.springLoadHoveredSpaceID == space.id
	}

	private var buttonBackgroundColor: NSColor {
		if isDragDropHovered || isPopoverOpen {
			return colors.selected
		}
		return hovered ? colors.hover : .clear
	}

	private var customIconNSColor: NSColor {
		if activeHighlighted {
			return SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: colors, theme: activeTheme)
		}
		if hovered || isDragDropHovered {
			return colors.text.withAlphaComponent(0.75)
		}
		return colors.text.withAlphaComponent(0.46)
	}

	var body: some View {
		Button {
			model.selectSpace(space.id)
		} label: {
			Group {
				if hasCustomIcon {
					SidebarSpaceIconView(
						iconName: space.iconName,
						size: 13,
						weight: activeHighlighted ? .bold : .semibold,
						color: Color(nsColor: customIconNSColor)
					)
					.saturation(SidebarSpaceSwitcherView.inactiveSpaceIconSaturation(isActive: activeHighlighted))
					.opacity(activeHighlighted ? 1.0 : ((hovered || isDragDropHovered) ? 0.80 : 0.50))
				} else {
					Circle()
						.fill(
							Color(nsColor: colors.text)
								.opacity(activeHighlighted ? 0.88 : ((hovered || isDragDropHovered) ? 0.68 : 0.36))
						)
						.frame(width: 5, height: 5)
				}
			}
			.frame(width: 24, height: 24)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(Color(nsColor: buttonBackgroundColor))
			)
			.background(
				GeometryReader { proxy in
					Color.clear.preference(
						key: SpaceSwitcherButtonFramePreferenceKey.self,
						value: [space.id: proxy.frame(in: .named("sidebar-root"))]
					)
				}
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceButtonDropDelegate(model: model, spaceID: space.id)
		)
		.animation(.easeInOut(duration: 0.12), value: isDragDropHovered)
		.arcPillTooltip(
			ArcTooltipContent(title: space.name, subtitle: space.profileName),
			isHovered: hovered,
			enabled: !model.hasActiveDrag && !isPopoverOpen,
			placement: .above
		)
		.accessibilityLabel(Text("\(space.name), \(space.profileName)"))
		.accessibilityAddTraits(space.isActive ? .isSelected : [])
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
				canDeleteSpace: model.snapshot.spaces.count > 1,
				actions: SidebarSpaceMenuActions(
					onChangeIcon: {
						draftIcon = space.iconName
						showingIconPicker = true
					},
					onRename: onBeginRename,
					onEditTheme: {
						suppressThemeCommit = false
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
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .top) {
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
					if space.isActive {
						model.previewTheme(updated)
					}
				},
				onCommit: { finalTheme in
					guard !suppressThemeCommit else {
						suppressThemeCommit = false
						model.previewTheme(nil)
						return
					}
					model.updateSpaceTheme(space.id, theme: finalTheme, iconName: nil)
				}
			)
		}
		.onValueChange(of: model.snapshot.activeSpaceID) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				showingThemePicker = false
				model.previewTheme(nil)
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
		}
	}
}

private struct SidebarSpaceSwitcherFooterDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: true)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherFooterDragChanged(active: true)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: false)
	}

	func performDrop(info: DropInfo) -> Bool {
		model.spaceSwitcherFooterDragChanged(active: false)
		return false
	}
}

private struct SidebarSpaceButtonDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let spaceID: UUID

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherButtonDragExited(spaceID: spaceID)
	}

	func performDrop(info: DropInfo) -> Bool {
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else { return false }
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return false
		}
		return model.acceptInProcessDrop(info: info, target: .spaceSwitcher(spaceID))
	}
}
