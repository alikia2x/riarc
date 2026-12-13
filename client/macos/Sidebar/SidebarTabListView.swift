import AppKit
import SwiftUI

struct SidebarTabListView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	var body: some View {
		GeometryReader { geometry in
			ScrollView(.vertical) {
				VStack(spacing: SidebarAppearance.rowSpacing) {
					if !model.snapshot.isPinnedSectionCollapsed && (!model.snapshot.pinnedNodes.isEmpty || model.hasActiveDrag) {
						ForEach(SidebarListEntry.group(model.snapshot.pinnedNodes)) { entry in
							SidebarListEntryView(entry: entry, model: model)
						}
					}

					if SidebarViewModel.shouldShowDivider(
						pinnedNodes: model.snapshot.pinnedNodes,
						todayNodes: model.snapshot.todayNodes,
						hasActiveDrag: model.hasActiveDrag
					) {
						SidebarSectionDividerRow(model: model, colors: colors)
							.transition(.opacity)
					}

					SidebarNewTabRowView(model: model, colors: colors)

					ForEach(SidebarListEntry.group(model.todayNodes)) { entry in
						SidebarListEntryView(entry: entry, model: model)
							.transition(.opacity.combined(with: .scale(scale: 0.96)))
					}

					Color.clear
						.frame(height: max(40, geometry.size.height - estimatedRowsHeight))
						.contentShape(Rectangle())
						.onDrop(
							of: [SidebarViewModel.dragType],
							delegate: SidebarSectionEndDropDelegate(
								model: model,
								target: .endOfSection(.today, parentFolderID: nil)
							)
						)
						.overlay(
							SidebarInsertionMarker(
								visible: model.dropTarget == .end
									|| model.dropTarget == .endOfSection(.today, parentFolderID: nil)
							)
							.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
							alignment: .top
						)
				}
				.padding(.horizontal, 6)
				.animation(
					reduceMotion || !model.snapshot.animated ? nil : .spring(response: 0.28, dampingFraction: 0.86),
					value: model.visiblePinnedNodes.map(\.id) + model.visibleTodayNodes.map(\.id)
				)
			}
			.focusable(false)
		}
	}

	private var estimatedRowsHeight: CGFloat {
		let count = model.visiblePinnedNodes.count + model.visibleTodayNodes.count + 2
		return CGFloat(count) * (SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing)
	}
}

private enum SidebarListEntry: Identifiable {
	case single(SidebarTreeNode)
	case split(groupID: UUID, nodes: [SidebarTreeNode])

	var id: String {
		switch self {
		case .single(let node):
			return "item-\(node.id.uuidString)"
		case .split(let groupID, _):
			return "split-\(groupID.uuidString)"
		}
	}

	static func group(_ nodes: [SidebarTreeNode]) -> [SidebarListEntry] {
		var byGroupID: [UUID: [SidebarTreeNode]] = [:]
		for node in nodes where node.kind == .tab {
			if let gid = node.splitGroupID {
				byGroupID[gid, default: []].append(node)
			}
		}

		var emittedGroups: Set<UUID> = []
		var entries: [SidebarListEntry] = []
		for node in nodes {
			if node.kind == .tab,
			   let gid = node.splitGroupID,
			   let members = byGroupID[gid],
			   members.count >= 2 {
				guard emittedGroups.insert(gid).inserted else { continue }
				let sorted = members.sorted { lhs, rhs in
					let lo = lhs.splitOrder ?? Int.max
					let ro = rhs.splitOrder ?? Int.max
					if lo != ro { return lo < ro }
					return lhs.id.uuidString < rhs.id.uuidString
				}
				entries.append(.split(groupID: gid, nodes: sorted))
			} else {
				entries.append(.single(node))
			}
		}
		return entries
	}
}

private struct SidebarListEntryView: View {
	let entry: SidebarListEntry
	@ObservedObject var model: SidebarViewModel

	var body: some View {
		switch entry {
		case .single(let node):
			SidebarTreeNodeView(node: node, model: model)
		case .split(let groupID, let nodes):
			SidebarSplitGroupRowView(groupID: groupID, nodes: nodes, model: model)
		}
	}
}

private struct SidebarTreeNodeView: View {
	let node: SidebarTreeNode
	@ObservedObject var model: SidebarViewModel

	var body: some View {
		if node.kind == .folder {
			SidebarFolderRowView(node: node, model: model)
			if !node.isCollapsed {
				ForEach(SidebarListEntry.group(node.children)) { childEntry in
					SidebarListEntryView(entry: childEntry, model: model)
				}
			}
		} else {
			SidebarTabRowView(node: node, model: model)
		}
	}
}

private enum TabRowPopover: String, Identifiable {
	case icon
	case editURL

	var id: String { rawValue }
}

struct SidebarTabRowView: View {
	let node: SidebarTreeNode
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var isRenaming = false
	@State private var draftTitle = ""
	@State private var activePopover: TabRowPopover?
	@State private var draftIcon = ""
	@State private var draftAnchorURL = ""
	@FocusState private var renameFocused: Bool

	init(node: SidebarTreeNode, model: SidebarViewModel) {
		self.node = node
		self.model = model
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var active: Bool {
		model.snapshot.activeItemID == node.id
	}

	private var isHighlightedActive: Bool {
		active && model.snapshot.commandBarFocusTarget != .newTab
	}

	private var fill: NSColor {
		if isHighlightedActive {
			return hovered ? colors.activeTabHoverFill : colors.activeTabFill
		}
		return hovered ? colors.hover : .clear
	}

	private var isSplitDropTarget: Bool {
		model.dropTarget == .splitWith(node.id)
	}

	private var isPinned: Bool {
		node.section == .pinned
	}

	private var showsTrailingActionButton: Bool {
		guard !isRenaming else { return false }
		if isPinned {
			return hovered
		}
		return hovered || isHighlightedActive
	}

	private var canMute: Bool {
		node.isLive && (node.isAudible || node.isMuted)
	}

	private var itemURLString: String {
		node.urlString ?? node.anchorURL ?? ""
	}

	var body: some View {
		HStack(spacing: 0) {
			HStack(spacing: 9) {
				Group {
					if let customIcon = node.iconName, !customIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: customIcon,
							size: 13.5,
							weight: .medium,
							color: Color(nsColor: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
						)
						.frame(width: 16, height: 16)
					} else {
						SidebarFavicon(image: node.favicon, fallback: "globe", tint: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
					}
				}
				.opacity(node.isSleeping && !isHighlightedActive ? 0.55 : (isPinned && !node.isLive && !isHighlightedActive ? 0.65 : 1.0))
				.onTapGesture(count: 2) {
					if isPinned {
						model.resetToAnchor(node.id)
					}
				}

				if isRenaming {
					TextField("Tab Title", text: $draftTitle)
						.textFieldStyle(.plain)
						.font(.system(size: 13))
						.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text))
						.focused($renameFocused)
						.onSubmit { commitRename() }
						.onExitCommand { cancelRename() }
						.onValueChange(of: renameFocused) { isNowFocused in
							if !isNowFocused && isRenaming {
								commitRename()
							}
						}
				} else {
					Text(node.title.isEmpty ? "New Tab" : node.title)
						.font(.system(size: 13, weight: isHighlightedActive ? .medium : .regular))
						.foregroundColor(
							Color(
								nsColor: isHighlightedActive
									? colors.activeTabText
									: (node.isSleeping
										? colors.mutedText
										: (isPinned && !node.isLive ? colors.secondaryText : colors.text))
							)
						)
						.lineLimit(1)
						.truncationMode(.tail)
				}

				Spacer(minLength: 0)

				if node.recoveryState != .healthy && !isRenaming {
					Image(systemName: "exclamationmark.triangle.fill")
						.font(.system(size: 11))
						.foregroundColor(node.recoveryState == .unresponsive ? .orange : .red)
						.help(node.recoveryState == .unresponsive ? "Tab Unresponsive" : "Tab Crashed")
						.accessibilityLabel(Text(node.recoveryState == .unresponsive ? "Unresponsive" : "Crashed"))
				}

				if (node.isAudible || node.isMuted) && !isRenaming {
					SidebarIconButton(
						symbol: node.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
						label: node.isMuted ? "Unmute Tab" : "Mute Tab",
						foreground: isHighlightedActive ? colors.activeTabSecondaryText : (node.isMuted ? colors.mutedText : colors.secondaryText),
						hoverFill: colors.closeHover,
						symbolSize: 10.5
					) {
						model.toggleMute(node.id)
					}
				}
			}
			.padding(.leading, 10 + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth)
			.padding(.trailing, showsTrailingActionButton ? 4 : 12)
			.frame(maxWidth: .infinity)
			.frame(height: SidebarAppearance.rowHeight)
			.contentShape(Rectangle())
			.onTapGesture {
				if !isRenaming {
					model.selectItem(id: node.id)
				}
			}
			.accessibilityAddTraits(active ? .isSelected : [])

			if showsTrailingActionButton {
				if isPinned {
					if node.isLive {
						SidebarIconButton(
							symbol: "minus",
							label: "Unload Tab",
							foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
							hoverFill: colors.closeHover,
							symbolSize: 11
						) {
							model.closeItem(id: node.id)
						}
						.padding(.trailing, 6)
						.transition(.opacity)
					} else {
						SidebarIconButton(
							symbol: "xmark",
							label: "Remove Pin",
							foreground: colors.closeIcon,
							hoverFill: colors.closeHover,
							symbolSize: 11
						) {
							model.removePinnedItem(node.id)
						}
						.padding(.trailing, 6)
						.transition(.opacity)
					}
				} else {
					SidebarActiveTabCloseButton(
						foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
						restingFill: (isHighlightedActive && !colors.isDark)
							? NSColor(white: 0.0, alpha: 0.065)
							: .clear,
						hoverFill: colors.closeHover
					) {
						model.closeItem(id: node.id)
					}
					.padding(.trailing, 6)
					.transition(.opacity)
				}
			}
		}
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(Color(nsColor: isSplitDropTarget ? colors.selected : fill))
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(
					isSplitDropTarget
						? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme).opacity(0.6)
						: Color.clear,
					lineWidth: isSplitDropTarget ? 1.5 : 0
				)
		)
		.shadow(color: isHighlightedActive ? Color.black.opacity(colors.isDark ? 0.24 : 0.08) : .clear, radius: isHighlightedActive ? 4 : 0, x: 0, y: isHighlightedActive ? 1 : 0)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.onDrag {
			model.beginDrag(node.id)
		} preview: {
			SidebarDragPreviewTile(
				favicon: node.favicon,
				customIconName: node.iconName,
				fallbackTitle: node.title.isEmpty ? "New Tab" : node.title,
				isFavoriteStyle: false,
				colors: colors
			)
		}
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarTabDropDelegate(model: model, target: node.id))
		.popover(item: $activePopover, arrowEdge: .trailing) { popover in
			switch popover {
			case .icon:
				SidebarItemIconPickerPopover(selectedIcon: $draftIcon) { symbol in
					activePopover = nil
					model.updateItemIcon(node.id, iconName: symbol)
				}
			case .editURL:
				SidebarEditPinnedURLPopover(
					draftURL: $draftAnchorURL,
					isPresented: Binding(
						get: { activePopover == .editURL },
						set: { if !$0 { activePopover = nil } }
					)
				) { updatedURL in
					model.setAnchorURL(node.id, anchorURL: updatedURL)
				}
			}
		}
		.contextMenu {
			Button("Copy Link") { model.copyItemLink(node.id) }
				.disabled(SidebarHeaderView.isBlankOrEmptyURL(itemURLString))
			SidebarShareMenu(urlString: itemURLString)
			Divider()
			Button("Change Icon…") {
				draftIcon = node.iconName ?? ""
				activePopover = .icon
			}
			Button("Rename…") { beginRename() }
			Button(node.isMuted ? "Unmute" : "Mute") {
				model.toggleMute(node.id)
			}
			.disabled(!canMute)
			if isPinned {
				Menu("Edit Pinned Page") {
					Button("Edit Pinned URL…") {
						draftAnchorURL = node.anchorURL ?? itemURLString
						activePopover = .editURL
					}
					Button("Reset to Pinned URL") { model.resetToAnchor(node.id) }
						.disabled(!node.isAwayFromAnchor || node.anchorURL == nil || node.anchorURL?.isEmpty == true)
					Button("Replace Pinned URL") { model.replaceAnchorURL(node.id) }
						.disabled(!node.isAwayFromAnchor)
				}
			} else if node.isLive {
				Button("Reload Tab") { model.reloadItem(id: node.id) }
			}
			Divider()
			Button("Open in Split View") { model.openInSplitView(node.id) }
				.disabled(!model.canOpenInSplitView(node.id))
			Button("Duplicate") { model.duplicateItem(node.id) }
			Menu("Move to") {
				Button("Favorites") { model.promoteToFavorite(node.id) }
				if isPinned {
					Button("Today") { model.unpinItem(node.id) }
				} else {
					Button("Pinned") { model.pinItem(node.id) }
				}
				let isNested = model.isItemNestedInFolder(node.id)
				let folders = model.availableMoveTargetFolders(excluding: node.id)
				if isNested || !folders.isEmpty {
					Divider()
					if isNested {
						Button("Top Level") {
							if let spaceID = model.snapshot.activeSpaceID {
								model.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: nil)
							}
						}
					}
					ForEach(folders) { folder in
						Button(folder.title.isEmpty ? "Folder" : folder.title) {
							model.pinItem(node.id, parentFolderID: folder.id)
						}
					}
				}
				let otherSpaces = model.sameProfileOtherSpaces()
				if !otherSpaces.isEmpty {
					Divider()
					ForEach(otherSpaces) { space in
						Button(space.name) {
							model.moveItem(node.id, toSpace: space.id, section: isPinned ? .pinned : .today)
						}
					}
				}
			}
			Divider()
			if isPinned {
				if node.isLive {
					Button("Close Tab") { model.closeItem(id: node.id) }
				}
				Button("Remove Pin") { model.removePinnedItem(node.id) }
			} else {
				Button("Close Tab") { model.closeItem(id: node.id) }
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			activePopover = nil
		}
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .before(node.id))
				.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .top
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .after(node.id))
				.offset(y: (SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .bottom
		)
	}

	private func beginRename() {
		draftTitle = node.title
		isRenaming = true
		DispatchQueue.main.async {
			renameFocused = true
		}
	}

	private func commitRename() {
		isRenaming = false
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		model.renameItem(node.id, customTitle: trimmed.isEmpty ? nil : trimmed)
	}

	private func cancelRename() {
		isRenaming = false
	}
}

private struct SidebarActiveTabCloseButton: View {
	let foreground: NSColor
	let restingFill: NSColor
	let hoverFill: NSColor
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: "xmark")
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(Color(nsColor: foreground))
				.frame(width: 22, height: 22)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.background(
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(Color(nsColor: hovered ? hoverFill : restingFill))
		)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.help("Close Tab")
		.accessibilityLabel(Text("Close Tab"))
	}
}

private struct SidebarSplitGroupRowView: View {
	let groupID: UUID
	let nodes: [SidebarTreeNode]
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hoveredSegmentID: UUID?

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var containsHighlightedActive: Bool {
		model.snapshot.commandBarFocusTarget != .newTab && nodes.contains { $0.id == model.snapshot.activeItemID }
	}

	private var isSplitDropTarget: Bool {
		nodes.contains { model.dropTarget == .splitWith($0.id) }
	}

	var body: some View {
		HStack(spacing: 0) {
			ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
				if index > 0 {
					Rectangle()
						.fill(Color(nsColor: colors.border).opacity(0.65))
						.frame(width: 1, height: 18)
				}

				SidebarSplitSegmentView(
					node: node,
					groupID: groupID,
					paneCount: nodes.count,
					isHovered: hoveredSegmentID == node.id,
					colors: colors,
					model: model,
					onHoverChanged: { inside in
						if inside {
							hoveredSegmentID = node.id
						} else if hoveredSegmentID == node.id {
							hoveredSegmentID = nil
						}
					}
				)
			}
		}
		.padding(2)
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(
					Color(
						nsColor: isSplitDropTarget
							? colors.selected
							: (containsHighlightedActive ? colors.hover : (hoveredSegmentID != nil ? colors.hover : colors.location.withAlphaComponent(0.04)))
					)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(
					isSplitDropTarget
						? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme).opacity(0.6)
						: Color.clear,
					lineWidth: isSplitDropTarget ? 1.5 : 0
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hoveredSegmentID)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: model.snapshot.activeItemID)
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSplitRowDropDelegate(model: model, nodes: nodes)
		)
		.overlay(
			SidebarInsertionMarker(visible: nodes.first.map { model.dropTarget == .before($0.id) } ?? false)
				.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .top
		)
		.overlay(
			SidebarInsertionMarker(visible: nodes.last.map { model.dropTarget == .after($0.id) } ?? false)
				.offset(y: (SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .bottom
		)
	}
}

private struct SidebarSplitSegmentView: View {
	let node: SidebarTreeNode
	let groupID: UUID
	let paneCount: Int
	let isHovered: Bool
	let colors: BrowserColors
	@ObservedObject var model: SidebarViewModel
	let onHoverChanged: (Bool) -> Void

	private var active: Bool {
		model.snapshot.activeItemID == node.id
	}

	private var isHighlightedActive: Bool {
		active && model.snapshot.commandBarFocusTarget != .newTab
	}

	private var isPinned: Bool {
		node.section == .pinned
	}

	private var showTitle: Bool {
		paneCount <= 2 || isHighlightedActive || isHovered
	}

	var body: some View {
		HStack(spacing: 5) {
			SidebarFavicon(image: node.favicon, fallback: "globe", tint: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
				.opacity(node.isSleeping && !isHighlightedActive ? 0.55 : (isPinned && !node.isLive && !isHighlightedActive ? 0.65 : 1.0))

			if showTitle {
				Text(node.title.isEmpty ? "New Tab" : node.title)
					.font(.system(size: 12.5, weight: isHighlightedActive ? .medium : .regular))
					.foregroundColor(
						Color(
							nsColor: isHighlightedActive
								? colors.activeTabText
								: (isPinned && !node.isLive ? colors.secondaryText : colors.text)
						)
					)
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)

			if isHovered {
				SidebarIconButton(
					symbol: (isPinned && node.isLive) ? "minus" : "xmark",
					label: isPinned ? (node.isLive ? "Unload Tab" : "Remove from Split") : "Close Tab",
					foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
					hoverFill: colors.closeHover,
					symbolSize: 10
				) {
					if isPinned && !node.isLive {
						model.removeFromSplit(node.id)
					} else {
						model.closeItem(id: node.id)
					}
				}
			}
		}
		.padding(.horizontal, 7)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(
			RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2))
				.fill(Color(nsColor: isHighlightedActive ? colors.activeTabFill : (isHovered ? colors.hover : .clear)))
		)
		.shadow(
			color: isHighlightedActive ? Color.black.opacity(colors.isDark ? 0.24 : 0.08) : .clear,
			radius: isHighlightedActive ? 3 : 0,
			x: 0,
			y: isHighlightedActive ? 1 : 0
		)
		.contentShape(RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2)))
		.onTapGesture {
			model.selectItem(id: node.id)
		}
		.onHover { onHoverChanged($0) }
		.onDrag { model.beginDrag(node.id) }
		.modifier(SidebarDragLifecycle(model: model))
		.accessibilityAddTraits(active ? .isSelected : [])
		.contextMenu {
			Button("Focus Pane") { model.selectItem(id: node.id) }
			Button("Remove from Split") { model.removeFromSplit(node.id) }
			Button("Unsplit All") { model.unsplitGroup(groupID) }
			Divider()
			if isPinned {
				Button("Reset to Anchor") { model.resetToAnchor(node.id) }
					.disabled(node.anchorURL == nil || node.anchorURL?.isEmpty == true)
				Button(node.isLive ? "Unload Tab" : "Remove Pin") {
					if node.isLive {
						model.closeItem(id: node.id)
					} else {
						model.removePinnedItem(node.id)
					}
				}
			} else {
				if node.isLive {
					Button("Reload Tab") { model.reloadItem(id: node.id) }
				}
				Button("Close Tab") { model.closeItem(id: node.id) }
			}
		}
	}
}

private struct SidebarSplitRowDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let nodes: [SidebarTreeNode]

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		updateTarget(info)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		let target = resolvedTarget(info)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		model.dropTarget = resolvedTarget(info)
	}

	private func resolvedTarget(_ info: DropInfo) -> SidebarDropTarget? {
		guard let first = nodes.first, let last = nodes.last else { return nil }
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		if fraction < 0.38 {
			return model.target(for: first.id, verticalFraction: 0.1)
		} else if fraction <= 0.62 {
			return model.target(for: first.id, verticalFraction: 0.5)
		} else {
			return model.target(for: last.id, verticalFraction: 0.9)
		}
	}
}

private struct SidebarDividerActionButton: View {
	let title: String?
	let symbol: String?
	let help: String
	let accessibilityLabel: String
	let colors: BrowserColors
	let action: () -> Void

	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 3) {
				if let symbol {
					Image(systemName: symbol)
						.font(.system(size: 11, weight: .medium))
				}
				if let title {
					Text(title)
						.font(.system(size: 11, weight: .medium))
				}
			}
			.foregroundColor(Color(nsColor: isHovered ? colors.text : colors.mutedText))
			.padding(.horizontal, title == nil ? 5 : 6)
			.padding(.vertical, 2)
			.background(
				RoundedRectangle(cornerRadius: 5)
					.fill(isHovered ? Color(nsColor: colors.hover) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 5))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { isHovered = $0 }
		.help(help)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

private struct SidebarSectionDividerRow: View {
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors

	private var todayCount: Int {
		SidebarViewModel.todayTabCount(in: model.todayNodes)
	}

	private var hasTodayTabs: Bool {
		todayCount > 0 || !model.snapshot.todayNodes.isEmpty
	}

	var body: some View {
		HStack(alignment: .center, spacing: 6) {
			Rectangle()
				.fill(Color(nsColor: colors.border))
				.frame(height: 1)
				.frame(maxWidth: .infinity)

			if hasTodayTabs {
				HStack(spacing: 4) {
					if SidebarViewModel.shouldShowTidyButton(todayCount: todayCount) {
						SidebarDividerActionButton(
							title: nil,
							symbol: "paintbrush",
							help: "Organize Today Tabs",
							accessibilityLabel: "Tidy Today Tabs",
							colors: colors
						) {
							model.tidyTodayTabs()
						}
					}

					SidebarDividerActionButton(
						title: "Clear",
						symbol: "arrow.down",
						help: "Clear Today Tabs",
						accessibilityLabel: "Clear Today Tabs",
						colors: colors
					) {
						model.clearTodayTabs()
					}
				}
				.fixedSize()
			}
		}
		.padding(.horizontal, 10)
		.frame(height: hasTodayTabs ? 20 : 10)
		.contentShape(Rectangle())
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSectionEndDropDelegate(
				model: model,
				target: .endOfSection(.pinned, parentFolderID: nil)
			)
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .endOfSection(.pinned, parentFolderID: nil)),
			alignment: .center
		)
		.modifier(SidebarAtomicRowGeometryModifier())
	}
}

private struct SidebarAtomicRowGeometryModifier: ViewModifier {
	func body(content: Content) -> some View {
		if #available(macOS 14.0, *) {
			content
				.geometryGroup()
				.compositingGroup()
		} else {
			content
				.compositingGroup()
		}
	}
}

private struct SidebarNewTabRowView: View {
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var isCommandBarFocused: Bool {
		model.snapshot.commandBarFocusTarget == .newTab
	}

	var body: some View {
		Button { model.perform(.newTab) } label: {
			HStack(alignment: .center, spacing: 9) {
				Image(systemName: "plus")
					.font(.system(size: 13, weight: .medium))
					.frame(width: 16, height: 16)
				Text("New Tab")
					.font(.system(size: 13, weight: isCommandBarFocused ? .medium : .regular))
					.lineLimit(1)
					.animation(nil, value: isCommandBarFocused)
				Spacer(minLength: 0)
			}
			.foregroundColor(Color(nsColor: isCommandBarFocused ? colors.activeTabText : colors.mutedText))
			.padding(.horizontal, 10)
			.frame(height: SidebarAppearance.rowHeight)
			.frame(maxWidth: .infinity)
			.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(Color(nsColor: isCommandBarFocused ? colors.activeTabFill : (hovered ? colors.hover : .clear)))
		)
		.shadow(color: isCommandBarFocused ? Color.black.opacity(colors.isDark ? 0.24 : 0.08) : .clear,
		        radius: isCommandBarFocused ? 4 : 0, x: 0, y: isCommandBarFocused ? 1 : 0)
		.modifier(SidebarAtomicRowGeometryModifier())
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
	}
}

struct SidebarInsertionMarker: View {
	let visible: Bool

	var body: some View {
		HStack(spacing: 0) {
			Circle().frame(width: 6, height: 6)
			Rectangle().frame(height: 2)
		}
		.foregroundColor(Color.accentColor)
		.padding(.horizontal, 6)
		.frame(height: 6)
		.opacity(visible ? 1 : 0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct SidebarTabDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let target: UUID

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		updateTarget(info)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		let insertion = model.target(for: target, verticalFraction: fraction)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: insertion)
	}

	private func updateTarget(_ info: DropInfo) {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		model.dropTarget = model.target(for: target, verticalFraction: fraction)
	}
}

private struct SidebarSectionEndDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let target: SidebarDropTarget

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		updateTarget()
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		updateTarget()
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		guard let draggedID = model.draggedItemID, model.canDrop(draggedID, at: target) else { return false }
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}

	private func updateTarget() {
		if let draggedID = model.draggedItemID, model.canDrop(draggedID, at: target) {
			model.dropTarget = target
		} else {
			model.dropTarget = nil
		}
	}
}
