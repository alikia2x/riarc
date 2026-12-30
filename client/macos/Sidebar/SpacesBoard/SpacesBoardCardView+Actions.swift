import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SpaceCardColumnView {
	@ViewBuilder
	var headerView: some View {
		let trimmedIcon = space.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		let showsDashedIconBox = SpaceCardAppearance.showsDashedIconFrame(
			isHeaderHovered: headerHovered,
			isIconHovered: iconHovered,
			isIconPickerPresented: showingIconPicker
		)
		HStack(spacing: 5) {
			Button {
				draftIcon = space.iconName
				showingIconPicker = true
			} label: {
				Group {
					if !trimmedIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: trimmedIcon,
							size: 12.5,
							weight: .semibold,
							color: Color(
								nsColor: SidebarSpaceHeaderView.resolvedIconNSColor(
									colors: cardColors,
									theme: displayedTheme,
									isDropTarget: isCardDropTarget
								)
							)
						)
					} else {
						Image(systemName: "sparkles")
							.font(.system(size: 11, weight: .medium))
							.foregroundColor(Color(nsColor: cardColors.secondaryText))
							.opacity(showsDashedIconBox ? 0.85 : 0.0)
					}
				}
				.frame(
					width: SpaceCardAppearance.iconButtonSize,
					height: SpaceCardAppearance.iconButtonSize
				)
				.overlay(
					RoundedRectangle(cornerRadius: SpaceCardAppearance.iconDashedFrameCornerRadius, style: .continuous)
						.strokeBorder(
							Color(nsColor: cardColors.secondaryText).opacity(
								showsDashedIconBox ? (iconHovered || showingIconPicker ? 0.88 : 0.56) : 0.0
							),
							style: StrokeStyle(lineWidth: 1, dash: [3, 2])
						)
				)
				.contentShape(RoundedRectangle(cornerRadius: SpaceCardAppearance.iconDashedFrameCornerRadius, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { iconHovered = $0 }
			.arcHoverTransition(value: iconHovered)
			.help("Change Space Icon")
			.accessibilityLabel(Text("Change Space Icon for \(space.name)"))

			if isRenaming {
				SidebarInlineRenameTextField(
					text: $renameDraft,
					placeholder: "Space Name",
					font: .systemFont(ofSize: SpaceCardAppearance.spaceTitleFontSize, weight: .semibold),
					textColor: cardColors.text,
					selectionFillColor: cardColors.commandSelectionColor(for: space.theme),
					selectionTextColor: cardColors.commandSelectionTextColor(for: space.theme),
					onCommit: { commitRename() },
					onCancel: { isRenaming = false }
				)
				.frame(height: 18)
			} else {
				Text(space.name)
					.font(.system(size: SpaceCardAppearance.spaceTitleFontSize, weight: .semibold))
					.foregroundColor(Color(nsColor: SpaceCardAppearance.spaceTitleNSColor(isDarkCard: cardColors.isDark)))
					.lineLimit(1)
					.truncationMode(.tail)
					.contentShape(Rectangle())
					.onTapGesture(count: 2) {
						pendingTitleSingleTap?.cancel()
						pendingTitleSingleTap = nil
						beginRename()
					}
					.onTapGesture(count: 1) {
						guard !isRenaming && !isDraggingCard else { return }
						pendingTitleSingleTap?.cancel()
						let delay = min(max(NSEvent.doubleClickInterval, 0.20), 0.30)
						let work = DispatchWorkItem {
							pendingTitleSingleTap = nil
							guard !isRenaming && !isDraggingCard else { return }
							model.selectSpace(space.id)
							isPresented = false
						}
						pendingTitleSingleTap = work
						DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
					}
			}

			Spacer(minLength: 4)

			SpaceCardProfilePillMenuButton(
				profileName: space.profileName,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				style: profilePillStyle,
				onHoverChanged: { profilePillHovered = $0 },
				onSelectProfile: { profileID in
					if profileID != space.profileID {
						model.reassignSpaceProfile(space.id, to: profileID)
					}
				},
				onNewProfile: {
					model.requestCreateProfile(assigningToSpaceID: space.id)
				}
			)

			Button {
				suppressThemeCommit = false
				draftTheme = space.theme
				showingThemePicker = true
			} label: {
				Image(systemName: SpaceCardAppearance.themeButtonSymbolName)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(Color(nsColor: themeButtonHovered || showingThemePicker ? cardColors.text : cardColors.secondaryText))
					.frame(width: 22, height: 22)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(themeButtonHovered || showingThemePicker ? Color(nsColor: cardColors.hover) : Color.clear)
					)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { themeButtonHovered = $0 }
			.arcHoverTransition(value: themeButtonHovered)
			.arcPillTooltip(
				ArcTooltipContent(title: "Edit Theme Color"),
				isHovered: themeButtonHovered && !showingThemePicker,
				placement: .below
			)
			.accessibilityLabel(Text("Edit Theme Color for \(space.name)"))
		}
		.padding(.horizontal, 6)
		.frame(height: SpaceCardAppearance.headerHeight)
		.background(
			RoundedRectangle(cornerRadius: SpaceCardAppearance.headerCornerRadius, style: .continuous)
				.fill(
					headerHovered
						? Color(nsColor: SpaceCardAppearance.headerHoverFillNSColor(isDarkCard: cardColors.isDark))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: SpaceCardAppearance.headerCornerRadius, style: .continuous))
		.onHover { headerHovered = $0 }
		.arcHoverTransition(value: headerHovered)
		.gesture(
			DragGesture(minimumDistance: 5, coordinateSpace: .named("spaces-carousel"))
				.updating($isDragGestureActive) { _, state, _ in
					state = true
				}
				.onChanged { value in
					guard !isRenaming else { return }
					onDragChanged(value.translation.width)
				}
				.onEnded { _ in
					guard !isRenaming else { return }
					onDragEnded()
				}
		)
		.padding(.horizontal, 6)
		.padding(.top, 6)
		.padding(.bottom, 2)
	}

	@ViewBuilder
	func footerView(exportTargets: [SidebarSpaceItem]) -> some View {
		HStack {
			Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(Color(nsColor: dragHandleHovered || isDraggingCard ? cardColors.text : cardColors.secondaryText))
				.frame(width: 24, height: 24)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(dragHandleHovered || isDraggingCard ? Color(nsColor: cardColors.hover) : Color.clear)
				)
				.background(SpaceCardCursorRectView(isDragging: isDraggingCard))
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
				.onHover { inside in
					dragHandleHovered = inside
				}
				.gesture(
					DragGesture(minimumDistance: 3, coordinateSpace: .named("spaces-carousel"))
						.updating($isDragGestureActive) { _, state, _ in
							state = true
						}
						.onChanged { value in
							onDragChanged(value.translation.width)
						}
						.onEnded { _ in
							onDragEnded()
						}
				)
				.onValueChange(of: isDragGestureActive) { active in
					if !active && isDraggingCard {
						onDragCancelled()
					}
				}
				.onDisappear {
					if isDraggingCard {
						onDragCancelled()
					}
				}
				.accessibilityLabel(Text("Drag to Reorder \(space.name)"))

			Spacer()

			SpaceMenuOptionsButton(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: exportTargets,
				canDeleteSpace: model.snapshot.spaces.count > 1,
				showsManageSpaces: false,
				foreground: cardColors.secondaryText,
				hoverFill: isMenuOpen ? cardColors.selected : (ellipsisHovered ? cardColors.hover : .clear),
				isMenuOpen: $isMenuOpen,
				actions: menuActions()
			)
			.frame(width: SidebarSpaceHeaderView.ellipsisButtonSize, height: SidebarSpaceHeaderView.ellipsisButtonSize)
			.onHover { ellipsisHovered = $0 }
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 8)
	}

	private func parentFolderID(for itemID: UUID) -> UUID? {
		model.snapshot.workspaceItems.first(where: { $0.id == itemID })?.parentFolderID
	}

	@ViewBuilder
	func rowView(_ row: SpaceCardDisplayRow, section: SidebarSection) -> some View {
		switch row {
		case .single(let node):
			let isFolderDropTarget = node.kind == .folder
				&& activeTabDropDestination == .folder(spaceID: space.id, folderID: node.id)
			let canDragNode = (node.kind == .tab) || (node.kind == .folder && section == .pinned)
			let baseRow = SpaceCardNodeRow(
				node: node,
				isActive: node.id == preview.activeItemID,
				isDropTarget: isFolderDropTarget,
				colors: cardColors,
				onSelect: { handleNodeTap(node) },
				onClose: node.kind == .tab ? { model.closeItem(id: node.id) } : nil
			)
			let draggableRow = Group {
				if canDragNode {
					baseRow.onDrag {
						let payload = SpaceCardDropPlanner.DragPayload(
							itemID: node.id,
							sourceSpaceID: space.id,
							sourceSection: section,
							sourceParentFolderID: parentFolderID(for: node.id),
							kind: node.kind
						)
						activeTabDrag = payload
						return NSItemProvider(object: SpaceCardDropPlanner.encodePayload(itemID: node.id) as NSString)
					}
				} else {
					baseRow
				}
			}
			if node.kind == .folder && section == .pinned {
				draggableRow.onDrop(
					of: [.utf8PlainText],
					delegate: SpaceCardDropDelegate(
						destination: .folder(spaceID: space.id, folderID: node.id),
						activeTabDrag: $activeTabDrag,
						activeTabDropDestination: $activeTabDropDestination,
						onPerformDrop: onPerformTabDrop
					)
				)
			} else {
				draggableRow
			}
		case .splitGroup(_, let nodes):
			SpaceCardSplitRow(
				nodes: nodes,
				spaceID: space.id,
				section: section,
				activeItemID: preview.activeItemID,
				colors: cardColors,
				parentFolderIDProvider: { parentFolderID(for: $0) },
				onBeginDrag: { payload in
					activeTabDrag = payload
				},
				onSelect: { node in handleNodeTap(node) },
				onClose: { node in model.closeItem(id: node.id) }
			)
		}
	}

	private func handleNodeTap(_ node: SidebarTreeNode) {
		if node.kind == .folder {
			model.toggleFolderCollapsed(node.id)
			return
		}
		model.selectItem(id: node.id)
		isPresented = false
	}

	private func beginRename() {
		pendingTitleSingleTap?.cancel()
		pendingTitleSingleTap = nil
		renameDraft = space.name
		isRenaming = true
	}

	private func commitRename() {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		isRenaming = false
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}

	func menuActions() -> SidebarSpaceMenuActions {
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
