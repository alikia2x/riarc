import AppKit
import SwiftUI

struct SidebarSpacesCardSwitcherView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var previews: [SpaceCardPreviewData] {
		model.spaceCardPreviews()
	}

	private var hasMultipleProfiles: Bool {
		model.snapshot.profiles.count > 1
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				Text("Spaces")
					.font(.system(size: 13.5, weight: .semibold))
					.foregroundColor(Color(nsColor: colors.text))

				Text("\(previews.count)")
					.font(.system(size: 11, weight: .medium))
					.monospacedDigit()
					.foregroundColor(Color(nsColor: colors.secondaryText))
					.padding(.horizontal, 6)
					.padding(.vertical, 1.5)
					.background(
						Capsule()
							.fill(Color(nsColor: colors.hover))
					)

				Spacer(minLength: 4)

				Button {
					isPresented = false
					model.beginCreateSpace()
				} label: {
					HStack(spacing: 4) {
						Image(systemName: "plus")
							.font(.system(size: 10.5, weight: .semibold))
						Text("New Space")
							.font(.system(size: 11.5, weight: .medium))
					}
					.foregroundColor(Color(nsColor: colors.text))
					.padding(.horizontal, 9)
					.padding(.vertical, 5)
					.background(
						RoundedRectangle(cornerRadius: 7, style: .continuous)
							.fill(Color(nsColor: colors.hover))
					)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Create New Space")
			}
			.padding(.horizontal, 12)
			.padding(.top, 12)

			GeometryReader { geometry in
				ScrollView(.horizontal, showsIndicators: true) {
					HStack(alignment: .top, spacing: 12) {
						ForEach(previews) { preview in
							SpaceCardColumnView(
								preview: preview,
								model: model,
								isPresented: $isPresented,
								showsProfileName: hasMultipleProfiles
							)
							.frame(width: 212, height: max(220, geometry.size.height - 14))
						}
					}
					.padding(.horizontal, 12)
					.padding(.bottom, 12)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
	}
}

private struct SpaceCardColumnView: View {
	let preview: SpaceCardPreviewData
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let showsProfileName: Bool

	@Environment(\.colorScheme) private var colorScheme
	@State private var hovered = false
	@State private var isMenuOpen = false
	@State private var isRenaming = false
	@State private var renameDraft = ""
	@FocusState private var renameFocused: Bool
	@State private var showingIconPicker = false
	@State private var draftIcon = ""
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false

	private var space: SidebarSpaceItem {
		preview.space
	}

	private var displayedTheme: SpaceTheme {
		if showingThemePicker {
			return draftTheme
		}
		if space.isActive, let previewed = model.previewedTheme {
			return previewed
		}
		return space.theme
	}

	private var cardColors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: displayedTheme, systemColorScheme: colorScheme)
	}

	private var flattenedPinned: [SidebarTreeNode] {
		Self.flattenNodes(preview.pinnedNodes)
	}

	private var flattenedToday: [SidebarTreeNode] {
		Self.flattenNodes(preview.todayNodes)
	}

	private static func flattenNodes(_ nodes: [SidebarTreeNode]) -> [SidebarTreeNode] {
		var result: [SidebarTreeNode] = []
		for node in nodes {
			result.append(node)
			if node.kind == .folder && !node.isCollapsed && !node.children.isEmpty {
				result.append(contentsOf: flattenNodes(node.children))
			}
		}
		return result
	}

	var body: some View {
		let exportTargets = model.sameProfileOtherSpaces(for: space.id)
		VStack(alignment: .leading, spacing: 0) {
			headerView(exportTargets: exportTargets)

			ScrollView(.vertical, showsIndicators: false) {
				VStack(alignment: .leading, spacing: 2) {
					if !flattenedPinned.isEmpty {
						ForEach(flattenedPinned) { node in
							SpaceCardNodeRow(
								node: node,
								isActive: node.id == preview.activeItemID,
								colors: cardColors,
								onSelect: {
									handleNodeTap(node)
								}
							)
						}
					}

					if !flattenedPinned.isEmpty || !flattenedToday.isEmpty {
						Rectangle()
							.fill(Color(nsColor: cardColors.border).opacity(0.85))
							.frame(height: 1)
							.padding(.horizontal, 8)
							.padding(.vertical, 6)
					}

					if !flattenedToday.isEmpty {
						ForEach(flattenedToday) { node in
							SpaceCardNodeRow(
								node: node,
								isActive: node.id == preview.activeItemID,
								colors: cardColors,
								onSelect: {
									handleNodeTap(node)
								}
							)
						}
					}

					if flattenedPinned.isEmpty && flattenedToday.isEmpty {
						Text("No open tabs")
							.font(.system(size: 11.5))
							.foregroundColor(Color(nsColor: cardColors.secondaryText))
							.frame(maxWidth: .infinity, alignment: .center)
							.padding(.top, 36)
					}
				}
				.padding(.horizontal, 6)
				.padding(.bottom, 10)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.background(SpaceThemeCardBackground(theme: displayedTheme, colorScheme: colorScheme))
		.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(
					space.isActive
						? Color(nsColor: cardColors.text).opacity(0.45)
						: Color(nsColor: cardColors.border).opacity(hovered ? 0.95 : 0.65),
					lineWidth: space.isActive ? 1.5 : 0.75
				)
		)
		.shadow(
			color: Color.black.opacity(cardColors.isDark ? 0.30 : 0.12),
			radius: hovered ? 8 : 5,
			x: 0,
			y: 2
		)
		.contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.onTapGesture {
			guard !isRenaming else { return }
			model.selectSpace(space.id)
			isPresented = false
		}
		.onHover { hovered = $0 }
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: exportTargets,
				canDeleteSpace: model.snapshot.spaces.count > 1,
				showsManageSpaces: false,
				actions: menuActions()
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .trailing) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				showsReset: !draftIcon.isEmpty,
				theme: displayedTheme,
				onSelect: { symbol in
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
				},
				onReset: {
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
				}
			)
			.sidebarPopoverAppearance(for: displayedTheme)
		}
		.popover(isPresented: $showingThemePicker, arrowEdge: .trailing) {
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
			.sidebarPopoverAppearance(for: draftTheme)
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
			isMenuOpen = false
		}
	}

	@ViewBuilder
	private func headerView(exportTargets: [SidebarSpaceItem]) -> some View {
		HStack(spacing: 6) {
			if !space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				SidebarSpaceIconView(
					iconName: space.iconName,
					size: 12.5,
					weight: .semibold,
					color: Color(nsColor: cardColors.text)
				)
				.frame(width: 16, height: 16)
			}

			VStack(alignment: .leading, spacing: 1) {
				if isRenaming {
					TextField("Space Name", text: $renameDraft)
						.textFieldStyle(.plain)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(Color(nsColor: cardColors.text))
						.focused($renameFocused)
						.onSubmit { commitRename() }
						.onExitCommand {
							isRenaming = false
							renameFocused = false
						}
						.onValueChange(of: renameFocused) { focused in
							if !focused && isRenaming {
								commitRename()
							}
						}
				} else {
					Text(space.name)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(Color(nsColor: cardColors.text))
						.lineLimit(1)
						.truncationMode(.tail)
				}

				if showsProfileName {
					Text(space.profileName)
						.font(.system(size: 10))
						.foregroundColor(Color(nsColor: cardColors.secondaryText))
						.lineLimit(1)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			SpaceMenuOptionsButton(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: exportTargets,
				canDeleteSpace: model.snapshot.spaces.count > 1,
				showsManageSpaces: false,
				foreground: cardColors.secondaryText,
				hoverFill: isMenuOpen ? cardColors.selected : cardColors.hover,
				isMenuOpen: $isMenuOpen,
				actions: menuActions()
			)
			.frame(width: 24, height: 22)
			.opacity((hovered || isMenuOpen || showingIconPicker || showingThemePicker) ? 1.0 : 0.65)
		}
		.padding(.horizontal, 10)
		.padding(.top, 10)
		.padding(.bottom, 8)
	}

	private func handleNodeTap(_ node: SidebarTreeNode) {
		if node.kind == .folder {
			model.selectSpace(space.id)
			model.toggleFolderCollapsed(node.id)
			return
		}
		model.selectItem(id: node.id)
		isPresented = false
	}

	private func beginRename() {
		renameDraft = space.name
		isRenaming = true
		DispatchQueue.main.async {
			renameFocused = true
		}
	}

	private func commitRename() {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		isRenaming = false
		renameFocused = false
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}

	private func menuActions() -> SidebarSpaceMenuActions {
		SidebarSpaceMenuActions(
			onChangeIcon: {
				draftIcon = space.iconName
				showingIconPicker = true
			},
			onRename: {
				beginRename()
			},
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
			onManageSpaces: nil,
			onDeleteSpace: {
				model.deleteSpace(space.id)
			}
		)
	}
}

private struct SpaceCardNodeRow: View {
	let node: SidebarTreeNode
	let isActive: Bool
	let colors: BrowserColors
	let onSelect: () -> Void
	@State private var hovered = false

	private var folderIconTint: NSColor {
		SidebarAppearance.color(fromHex: node.colorTintHex) ?? colors.tabIcon
	}

	var body: some View {
		Button(action: onSelect) {
			HStack(spacing: 6) {
				if node.kind == .folder {
					if let customIcon = node.iconName, !customIcon.isEmpty, customIcon != "folder" {
						SidebarSpaceIconView(
							iconName: customIcon,
							size: 11.5,
							weight: .medium,
							color: Color(nsColor: folderIconTint)
						)
						.frame(width: 15, height: 15)
					} else {
						Image(systemName: node.isCollapsed ? "folder" : "folder.fill")
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(Color(nsColor: folderIconTint))
							.frame(width: 15, height: 15)
					}
				} else if let customIcon = node.iconName, !customIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: customIcon,
						size: 11.5,
						weight: .medium,
						color: Color(nsColor: isActive ? colors.activeTabSecondaryText : colors.tabIcon)
					)
					.frame(width: 15, height: 15)
				} else {
					SidebarFavicon(
						image: node.favicon,
						fallback: "globe",
						tint: isActive ? colors.activeTabSecondaryText : colors.tabIcon
					)
					.scaleEffect(0.88)
				}

				Text(node.title.isEmpty ? (node.urlString ?? "Tab") : node.title)
					.font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
					.foregroundColor(Color(nsColor: isActive ? colors.activeTabText : colors.text))
					.lineLimit(1)
					.truncationMode(.tail)

				Spacer(minLength: 2)
			}
			.padding(.leading, CGFloat(min(node.depth, 3)) * 10 + 7)
			.padding(.trailing, 7)
			.frame(height: 26)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(
						Color(
							nsColor: isActive
								? (hovered ? colors.activeTabHoverFill : colors.activeTabFill)
								: (hovered ? colors.hover : .clear)
						)
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
	}
}

private struct SpaceThemeCardBackground: View {
	let theme: SpaceTheme
	let colorScheme: ColorScheme

	private var appearance: NSAppearance? {
		NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
	}

	var body: some View {
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: appearance)
		let baseTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: appearance)
		ZStack {
			Color(nsColor: colorScheme == .dark
				? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 0.92)
				: NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 0.92))

			Color(nsColor: baseTint)

			switch resolved.style {
			case .default:
				Color.clear
			case .solid:
				if let solid = resolved.solidColor {
					Color(nsColor: solid)
				}
			case .gradient:
				if !resolved.gradientColors.isEmpty {
					LinearGradient(
						colors: resolved.gradientColors.map { Color(nsColor: $0) },
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)
				}
			}
		}
	}
}
