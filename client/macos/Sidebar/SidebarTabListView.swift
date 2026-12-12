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

struct SidebarTabRowView: View {
	let node: SidebarTreeNode
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var isRenaming = false
	@State private var draftTitle = ""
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

	private var fill: NSColor {
		if active {
			return hovered ? colors.activeTabHoverFill : colors.activeTabFill
		}
		return hovered ? colors.hover : .clear
	}

	private var hasCommandBarFocusRing: Bool {
		active && model.snapshot.commandBarFocusTarget == .activeTab
	}

	private var isSplitDropTarget: Bool {
		model.dropTarget == .splitWith(node.id)
	}

	private var isPinned: Bool {
		node.section == .pinned
	}

	var body: some View {
		HStack(spacing: 0) {
			HStack(spacing: 10) {
				SidebarFavicon(image: node.favicon, fallback: "globe", tint: colors.tabIcon)
					.opacity(node.isSleeping && !active ? 0.55 : (isPinned && !node.isLive && !active ? 0.65 : 1.0))
					.onTapGesture(count: 2) {
						if isPinned {
							model.resetToAnchor(node.id)
						}
					}

				if isRenaming {
					TextField("Tab Title", text: $draftTitle)
						.textFieldStyle(.plain)
						.font(.system(size: 14))
						.foregroundColor(Color(nsColor: colors.text))
						.focused($renameFocused)
						.onSubmit { commitRename() }
						.onExitCommand { cancelRename() }
						.onChange(of: renameFocused) { wasFocused, isNowFocused in
							if wasFocused && !isNowFocused && isRenaming {
								commitRename()
							}
						}
				} else {
					Text(node.title.isEmpty ? "New Tab" : node.title)
						.font(.system(size: 14, weight: active ? .medium : .regular))
						.foregroundColor(
							Color(
								nsColor: active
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
						foreground: active ? colors.activeTabSecondaryText : (node.isMuted ? colors.mutedText : colors.secondaryText),
						hoverFill: colors.closeHover,
						symbolSize: 10.5
					) {
						model.toggleMute(node.id)
					}
				}
			}
			.padding(.leading, 11 + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth)
			.padding(.trailing, hovered ? 6 : 12)
			.frame(maxWidth: .infinity)
			.frame(height: SidebarAppearance.rowHeight)
			.contentShape(Rectangle())
			.onTapGesture {
				if !isRenaming {
					model.selectItem(id: node.id)
				}
			}
			.accessibilityAddTraits(active ? .isSelected : [])

			if hovered && !isRenaming {
				if isPinned {
					if node.isLive {
						SidebarIconButton(
							symbol: "minus",
							label: "Unload Tab",
							foreground: active ? colors.activeTabSecondaryText : colors.closeIcon,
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
							label: "Unpin Tab",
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
					SidebarIconButton(
						symbol: "xmark",
						label: "Close Tab",
						foreground: active ? colors.activeTabSecondaryText : colors.closeIcon,
						hoverFill: colors.closeHover,
						symbolSize: 11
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
					hasCommandBarFocusRing
						? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme)
						: (isSplitDropTarget ? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme).opacity(0.6) : Color.clear),
					lineWidth: hasCommandBarFocusRing ? 2 : (isSplitDropTarget ? 1.5 : 0)
				)
		)
		.shadow(color: active ? Color.black.opacity(colors.isDark ? 0.28 : 0.08) : .clear, radius: active ? 4 : 0, x: 0, y: active ? 1 : 0)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: active)
		.onDrag { model.beginDrag(node.id) }
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarTabDropDelegate(model: model, target: node.id))
		.contextMenu {
			if isPinned {
				Button("Reset to Anchor") { model.resetToAnchor(node.id) }
					.disabled(node.anchorURL == nil || node.anchorURL?.isEmpty == true)
				Button("Replace Pinned URL") { model.replaceAnchorURL(node.id) }
				Divider()
				Button("Move to Favorites") { model.promoteToFavorite(node.id) }
				Button("Unpin to Today") { model.unpinItem(node.id) }
				Button("New Folder") { model.createFolder(title: "New Folder", parentFolderID: nil) }
				Divider()
				Button("Rename…") { beginRename() }
				Button(node.isLive ? "Unload Tab" : "Close") { model.closeItem(id: node.id) }
					.disabled(!node.isLive)
			} else {
				if node.isLive {
					Button("Reload Tab") { model.reloadItem(id: node.id) }
				}
				Button("Pin Tab") { model.pinItem(node.id) }
				Button("Promote to Favorite") { model.promoteToFavorite(node.id) }
				Button("New Folder") { model.createFolder(title: "New Folder", parentFolderID: nil) }
				Divider()
				Button("Rename…") { beginRename() }
				Button("Close Tab") { model.closeItem(id: node.id) }
			}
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

	private var containsActive: Bool {
		nodes.contains { $0.id == model.snapshot.activeItemID }
	}

	private var isSplitDropTarget: Bool {
		nodes.contains { model.dropTarget == .splitWith($0.id) }
	}

	private var hasCommandBarFocusRing: Bool {
		containsActive && model.snapshot.commandBarFocusTarget == .activeTab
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
							: (containsActive ? colors.hover : (hoveredSegmentID != nil ? colors.hover : colors.location.withAlphaComponent(0.03)))
					)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(
					hasCommandBarFocusRing
						? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme)
						: (isSplitDropTarget ? SidebarAppearance.focusRingColor(for: model.previewedTheme ?? model.snapshot.activeTheme).opacity(0.6) : Color.clear),
					lineWidth: hasCommandBarFocusRing ? 2 : (isSplitDropTarget ? 1.5 : 0)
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

	private var isPinned: Bool {
		node.section == .pinned
	}

	private var showTitle: Bool {
		paneCount <= 2 || active || isHovered
	}

	var body: some View {
		HStack(spacing: 5) {
			SidebarFavicon(image: node.favicon, fallback: "globe", tint: active ? colors.activeTabSecondaryText : colors.tabIcon)
				.opacity(node.isSleeping && !active ? 0.55 : (isPinned && !node.isLive && !active ? 0.65 : 1.0))

			if showTitle {
				Text(node.title.isEmpty ? "New Tab" : node.title)
					.font(.system(size: 12.5, weight: active ? .medium : .regular))
					.foregroundColor(
						Color(
							nsColor: active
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
					foreground: active ? colors.activeTabSecondaryText : colors.closeIcon,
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
				.fill(Color(nsColor: active ? colors.activeTabFill : (isHovered ? colors.hover : .clear)))
		)
		.shadow(
			color: active ? Color.black.opacity(colors.isDark ? 0.24 : 0.08) : .clear,
			radius: active ? 3 : 0,
			x: 0,
			y: active ? 1 : 0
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
				.frame(height: 0.5)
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
						symbol: nil,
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
			HStack(spacing: 11) {
				Image(systemName: "plus").font(.system(size: 14)).frame(width: 14, height: 14)
				Text("New Tab").font(.system(size: 14, weight: isCommandBarFocused ? .medium : .regular))
				Spacer(minLength: 0)
			}
			.foregroundColor(Color(nsColor: isCommandBarFocused ? colors.activeTabText : colors.mutedText))
			.padding(.horizontal, 11)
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
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(
					isCommandBarFocused
						? SidebarAppearance.focusRingColor(for: model.snapshot.activeTheme)
						: Color.clear,
					lineWidth: isCommandBarFocused ? 2 : 0
				)
		)
		.shadow(color: isCommandBarFocused ? Color.black.opacity(colors.isDark ? 0.28 : 0.08) : .clear,
		        radius: isCommandBarFocused ? 4 : 0, x: 0, y: isCommandBarFocused ? 1 : 0)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isCommandBarFocused)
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
