import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SpaceCardColumnView: View {
	let preview: SpaceCardPreviewData
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let isDraggingCard: Bool
	@Binding var activeTabDrag: SpaceCardDropPlanner.DragPayload?
	@Binding var activeTabDropDestination: SpaceCardDropPlanner.DropDestination?
	let onPerformTabDrop: (SpaceCardDropPlanner.DropDestination) -> Bool
	let onDragChanged: (CGFloat) -> Void
	let onDragEnded: () -> Void
	let onDragCancelled: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@GestureState var isDragGestureActive = false
	@State private var hovered = false
	@State var headerHovered = false
	@State var iconHovered = false
	@State var ellipsisHovered = false
	@State var isMenuOpen = false
	@State var isRenaming = false
	@State var renameDraft = ""
	@State var showingIconPicker = false
	@State var draftIcon = ""
	@State var showingThemePicker = false
	@State var draftTheme: SpaceTheme = .default
	@State var suppressThemeCommit = false
	@State private var clearHovered = false
	@State var themeButtonHovered = false
	@State var profilePillHovered = false
	@State var dragHandleHovered = false
	@State var pendingTitleSingleTap: DispatchWorkItem?

	var space: SidebarSpaceItem {
		preview.space
	}

	var displayedTheme: SpaceTheme {
		if showingThemePicker {
			return draftTheme
		}
		if space.isActive, let previewed = model.previewedTheme {
			return previewed
		}
		return space.theme
	}

	private var resolvedSystemColorScheme: ColorScheme {
		SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
	}

	var cardColors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: displayedTheme, systemColorScheme: resolvedSystemColorScheme)
	}

	private var pinnedRows: [SpaceCardDisplayRow] {
		SpaceCardDisplayRow.buildRows(from: Self.flattenNodes(preview.pinnedNodes))
	}

	private var todayRows: [SpaceCardDisplayRow] {
		SpaceCardDisplayRow.buildRows(from: Self.flattenNodes(preview.todayNodes))
	}

	var isCardDropTarget: Bool {
		activeTabDropDestination?.spaceID == space.id
	}

	private var isPinnedDropTarget: Bool {
		activeTabDropDestination == .pinned(spaceID: space.id)
	}

	private var isTodayDropTarget: Bool {
		activeTabDropDestination == .today(spaceID: space.id)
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

	private var resolvedSystemAppearance: NSAppearance? {
		NSAppearance(named: resolvedSystemColorScheme == .dark ? .darkAqua : .aqua)
	}

	var profilePillStyle: SpaceCardProfilePillStyle {
		SpaceCardAppearance.profilePillStyle(
			for: displayedTheme,
			effectiveAppearance: resolvedSystemAppearance,
			isHovered: profilePillHovered
		)
	}

	private var dropHighlightFill: Color {
		cardColors.isDark
			? Color.white.opacity(0.14)
			: Color.black.opacity(0.08)
	}

	var body: some View {
		let exportTargets = model.sameProfileOtherSpaces(for: space.id)
		let cornerRadius = SidebarSpacesCardSwitcherView.cardCornerRadius
		VStack(alignment: .leading, spacing: 0) {
			headerView
				.onDrop(
					of: [.utf8PlainText],
					delegate: SpaceCardDropDelegate(
						destination: .pinned(spaceID: space.id),
						activeTabDrag: $activeTabDrag,
						activeTabDropDestination: $activeTabDropDestination,
						onPerformDrop: onPerformTabDrop
					)
				)

			ScrollView(.vertical, showsIndicators: false) {
				VStack(alignment: .leading, spacing: 2) {
					if !pinnedRows.isEmpty || isPinnedDropTarget {
						VStack(alignment: .leading, spacing: 2) {
							ForEach(pinnedRows) { row in
								rowView(row, section: .pinned)
							}
							if isPinnedDropTarget && pinnedRows.isEmpty {
								Text("Drop to Pin")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(Color(nsColor: cardColors.secondaryText))
									.frame(maxWidth: .infinity, alignment: .leading)
									.padding(.horizontal, 8)
									.frame(height: 26)
							}
						}
						.padding(.vertical, isPinnedDropTarget ? 2 : 0)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(isPinnedDropTarget ? dropHighlightFill : Color.clear)
						)
						.onDrop(
							of: [.utf8PlainText],
							delegate: SpaceCardDropDelegate(
								destination: .pinned(spaceID: space.id),
								activeTabDrag: $activeTabDrag,
								activeTabDropDestination: $activeTabDropDestination,
								onPerformDrop: onPerformTabDrop
							)
						)
					}

					if !todayRows.isEmpty {
						if !pinnedRows.isEmpty {
							HStack(spacing: 6) {
								Rectangle()
									.fill(Color(nsColor: cardColors.border).opacity(0.60))
									.frame(height: 1)

								Button {
									model.clearTodayTabs(inSpace: space.id)
								} label: {
									HStack(spacing: 2.5) {
										Image(systemName: "arrow.down")
											.font(.system(size: 8.5, weight: .semibold))
										Text("Clear")
											.font(.system(size: SpaceCardAppearance.clearActionFontSize, weight: .medium))
									}
									.foregroundColor(Color(nsColor: clearHovered ? cardColors.text : cardColors.secondaryText))
									.padding(.horizontal, 4)
									.padding(.vertical, 1.5)
									.background(
										RoundedRectangle(cornerRadius: 5, style: .continuous)
											.fill(clearHovered ? Color(nsColor: cardColors.hover) : Color.clear)
									)
								}
								.buttonStyle(.plain)
								.focusable(false)
								.onHover { clearHovered = $0 }
								.help("Clear Today Tabs in \(space.name)")
							}
							.padding(.horizontal, 8)
							.padding(.vertical, 3)
						}

						ForEach(todayRows) { row in
							rowView(row, section: .today)
						}
					}

					if isTodayDropTarget {
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(dropHighlightFill)
							.frame(height: 28)
							.overlay(
								Text("Move to \(space.name)")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(Color(nsColor: cardColors.secondaryText))
									.padding(.horizontal, 8),
								alignment: .leading
							)
							.padding(.top, 2)
					}
				}
				.padding(.horizontal, 6)
				.padding(.bottom, 8)
				.frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.onDrop(
				of: [.utf8PlainText],
				delegate: SpaceCardDropDelegate(
					destination: .today(spaceID: space.id),
					activeTabDrag: $activeTabDrag,
					activeTabDropDestination: $activeTabDropDestination,
					onPerformDrop: onPerformTabDrop
				)
			)

			footerView(exportTargets: exportTargets)
		}
		.sidebarSurfaceColorScheme(isDark: cardColors.isDark)
		.background(SpaceThemeCardBackground(theme: displayedTheme, colorScheme: resolvedSystemColorScheme))
		.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.strokeBorder(
					isCardDropTarget
						? Color(nsColor: cardColors.text).opacity(0.65)
						: (isDraggingCard
							? Color(nsColor: cardColors.text).opacity(0.45)
							: (space.isActive
								? Color(nsColor: cardColors.text).opacity(hovered ? 0.62 : 0.42)
								: Color(nsColor: cardColors.border).opacity(hovered ? 0.85 : 0.45))),
					lineWidth: isCardDropTarget ? 2.0 : (isDraggingCard || space.isActive ? 1.5 : 0.75)
				)
		)
		.shadow(
			color: Color.black.opacity(isDraggingCard ? 0.42 : (space.isActive ? (cardColors.isDark ? 0.36 : 0.20) : (cardColors.isDark ? 0.28 : 0.14))),
			radius: isDraggingCard ? 16 : (hovered || space.isActive ? 9 : 5),
			x: 0,
			y: isDraggingCard ? 6 : 2
		)
		.arcHoverTransition(value: hovered)
		.contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.onTapGesture {
			guard !isRenaming && !isDraggingCard else { return }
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
		.onDisappear {
			pendingTitleSingleTap?.cancel()
			pendingTitleSingleTap = nil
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
}
