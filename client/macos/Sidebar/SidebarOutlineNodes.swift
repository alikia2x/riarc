import AppKit
import QuartzCore

// MARK: - Highlight Target & Compatibility Layout Types

enum SidebarHighlightTarget: Equatable, Hashable {
	case item(UUID)
	case splitSlot(groupID: UUID, itemID: UUID)
}

struct SidebarResolvedItemLayout: Equatable {
	let rectInTabListContent: CGRect
	let style: SidebarDragPreviewStyle
	let cornerRadius: CGFloat
	let depth: Int
}

enum SidebarListEntry: Identifiable {
	case single(SidebarTreeNode)
	case split(groupID: UUID, nodes: [SidebarTreeNode])

	var id: String {
		switch self {
		case .single(let node): return "item-\(node.id.uuidString)"
		case .split(let groupID, _): return "split-\(groupID.uuidString)"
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

// MARK: - Closed OutlineRowNode Enum & Reference Store

enum OutlineRowNodeID: Hashable {
	case tab(UUID)
	case folder(UUID)
	case splitGroup(UUID)
	case sectionDivider
	case newTabButton
}

enum OutlineRowNode {
	case tab(SidebarTreeNode)
	case folder(SidebarTreeNode)
	case splitGroup(groupID: UUID, nodes: [SidebarTreeNode], depth: Int)
	case sectionDivider
	case newTabButton

	var nodeID: OutlineRowNodeID {
		switch self {
		case .tab(let n): return .tab(n.id)
		case .folder(let n): return .folder(n.id)
		case .splitGroup(let gid, _, _): return .splitGroup(gid)
		case .sectionDivider: return .sectionDivider
		case .newTabButton: return .newTabButton
		}
	}

	var isSynthetic: Bool {
		switch self {
		case .sectionDivider, .newTabButton: return true
		case .tab, .folder, .splitGroup: return false
		}
	}

	var primaryItemID: UUID? {
		switch self {
		case .tab(let n), .folder(let n): return n.id
		case .splitGroup(_, let nodes, _): return nodes.first?.id
		case .sectionDivider, .newTabButton: return nil
		}
	}

	func containsItemID(_ itemID: UUID) -> Bool {
		switch self {
		case .tab(let n), .folder(let n): return n.id == itemID
		case .splitGroup(_, let nodes, _): return nodes.contains(where: { $0.id == itemID })
		case .sectionDivider, .newTabButton: return false
		}
	}

	func rowHeight(context: SidebarOutlineRenderContext) -> CGFloat {
		switch self {
		case .tab(let node):
			let isDragged = context.isDragged(node.id)
			let active = !isDragged && context.activeItemID == node.id && context.commandBarFocusTarget != .newTab
			let isSplitDrop = context.dropTarget == .splitWith(node.id)
			let showsDev = active && context.isDeveloperModeEnabled && !isSplitDrop && context.activeInlineRenameItemID != node.id
			let subtitle = showsDev
				? SidebarTabRowCellView.developerModeDomainSubtitle(for: node.urlString ?? node.anchorURL)
				: nil
			let pillHeight = SidebarTabRowCellView.resolvedRowHeight(
				showsDeveloperModeChrome: showsDev,
				developerModeSubtitle: subtitle
			)
			return pillHeight + SidebarAppearance.rowSpacing
		case .folder, .splitGroup, .newTabButton:
			return SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing
		case .sectionDivider:
			return SidebarSectionDividerCellView.rowHeight + SidebarAppearance.rowSpacing
		}
	}
}

final class OutlineRowItem: NSObject {
	let nodeID: OutlineRowNodeID
	var node: OutlineRowNode
	var children: [OutlineRowItem] = []

	init(node: OutlineRowNode) {
		self.nodeID = node.nodeID
		self.node = node
		super.init()
	}

	var isExpandableFolder: Bool {
		if case .folder = node { return !children.isEmpty }
		return false
	}
}

struct SidebarOutlineParentDiff {
	let parent: OutlineRowItem?
	let removedIndices: IndexSet
	let movedIndices: [(from: Int, to: Int)]
	let insertedIndices: IndexSet
	let needsParentReload: Bool
}

struct SidebarOutlineReconcileResult {
	let parentDiffs: [SidebarOutlineParentDiff]
	let folderCollapseChanges: [(item: OutlineRowItem, isCollapsed: Bool)]
	let preservedRenameRowID: OutlineRowNodeID?
	let removedNodeIDs: Set<OutlineRowNodeID>
	let insertedNodeIDs: Set<OutlineRowNodeID>
}

final class SidebarOutlineNodeStore {
	private(set) var rootItems: [OutlineRowItem] = []
	private var itemsByID: [OutlineRowNodeID: OutlineRowItem] = [:]

	func item(for id: OutlineRowNodeID) -> OutlineRowItem? {
		itemsByID[id]
	}

	func item(containingItemID itemID: UUID) -> OutlineRowItem? {
		if let tab = itemsByID[.tab(itemID)] { return tab }
		if let folder = itemsByID[.folder(itemID)] { return folder }
		return itemsByID.values.first { $0.node.containsItemID(itemID) }
	}

	func reconcile(
		snapshot: SidebarSnapshot,
		hasActiveDrag: Bool,
		activeInlineRenameItemID: UUID?
	) -> SidebarOutlineReconcileResult {
		let previousIDs = Set(itemsByID.keys)
		var seenIDs: Set<OutlineRowNodeID> = []
		var parentDiffs: [SidebarOutlineParentDiff] = []
		var folderCollapseChanges: [(item: OutlineRowItem, isCollapsed: Bool)] = []
		var preservedRenameRowID: OutlineRowNodeID?

		func obtainItem(for node: OutlineRowNode) -> OutlineRowItem {
			let id = node.nodeID
			seenIDs.insert(id)
			if let existing = itemsByID[id] {
				if case .folder(let oldFolder) = existing.node,
				   case .folder(let newFolder) = node,
				   oldFolder.isCollapsed != newFolder.isCollapsed {
					folderCollapseChanges.append((existing, newFolder.isCollapsed))
				}
				existing.node = node
				if let renameID = activeInlineRenameItemID, node.containsItemID(renameID) {
					preservedRenameRowID = id
				}
				return existing
			}
			let created = OutlineRowItem(node: node)
			itemsByID[id] = created
			if let renameID = activeInlineRenameItemID, node.containsItemID(renameID) {
				preservedRenameRowID = id
			}
			return created
		}

		func projectEntries(_ entries: [SidebarListEntry]) -> [OutlineRowItem] {
			var result: [OutlineRowItem] = []
			for entry in entries {
				switch entry {
				case .single(let node):
					if node.kind == .folder {
						let existedBefore = (itemsByID[.folder(node.id)] != nil)
						let item = obtainItem(for: .folder(node))
						let newChildren = projectEntries(SidebarListEntry.group(node.children))
						let diff = existedBefore ? computeChildDiff(parent: item, old: item.children, new: newChildren) : nil
						item.children = newChildren
						if let diff { parentDiffs.append(diff) }
						result.append(item)
					} else {
						let item = obtainItem(for: .tab(node))
						item.children = []
						result.append(item)
					}
				case .split(let groupID, let nodes):
					let depth = nodes.first?.depth ?? 0
					let item = obtainItem(for: .splitGroup(groupID: groupID, nodes: nodes, depth: depth))
					item.children = []
					result.append(item)
				}
			}
			return result
		}

		var nextRoots: [OutlineRowItem] = []
		if !snapshot.isPinnedSectionCollapsed && !snapshot.pinnedNodes.isEmpty {
			nextRoots.append(contentsOf: projectEntries(SidebarListEntry.group(snapshot.pinnedNodes)))
		}
		if SidebarViewModel.shouldShowDivider(
			pinnedNodes: snapshot.pinnedNodes,
			todayNodes: snapshot.todayNodes,
			hasActiveDrag: hasActiveDrag
		) {
			nextRoots.append(obtainItem(for: .sectionDivider))
		}
		nextRoots.append(obtainItem(for: .newTabButton))
		nextRoots.append(contentsOf: projectEntries(SidebarListEntry.group(snapshot.todayNodes)))

		let rootDiff = computeChildDiff(parent: nil, old: rootItems, new: nextRoots)
		rootItems = nextRoots
		if let rootDiff { parentDiffs.append(rootDiff) }

		let removedNodeIDs = previousIDs.subtracting(seenIDs)
		let insertedNodeIDs = seenIDs.subtracting(previousIDs)
		for key in removedNodeIDs {
			itemsByID.removeValue(forKey: key)
		}
		return SidebarOutlineReconcileResult(
			parentDiffs: parentDiffs,
			folderCollapseChanges: folderCollapseChanges,
			preservedRenameRowID: preservedRenameRowID,
			removedNodeIDs: removedNodeIDs,
			insertedNodeIDs: insertedNodeIDs
		)
	}

	private func computeChildDiff(
		parent: OutlineRowItem?,
		old: [OutlineRowItem],
		new: [OutlineRowItem]
	) -> SidebarOutlineParentDiff? {
		let oldIDs = old.map(\.nodeID)
		let newIDs = new.map(\.nodeID)
		guard oldIDs != newIDs else { return nil }

		let newSet = Set(newIDs)
		let oldSet = Set(oldIDs)
		var removed = IndexSet()
		var keptOldOrder: [OutlineRowNodeID] = []
		for (idx, id) in oldIDs.enumerated() {
			if newSet.contains(id) {
				keptOldOrder.append(id)
			} else {
				removed.insert(idx)
			}
		}
		var inserted = IndexSet()
		var keptNewOrder: [OutlineRowNodeID] = []
		for (idx, id) in newIDs.enumerated() {
			if oldSet.contains(id) {
				keptNewOrder.append(id)
			} else {
				inserted.insert(idx)
			}
		}
		let needsReload = keptOldOrder != keptNewOrder
		var moves: [(from: Int, to: Int)] = []
		if needsReload {
			var working = keptOldOrder
			for targetIdx in keptNewOrder.indices {
				let desired = keptNewOrder[targetIdx]
				if let currentIdx = working.firstIndex(of: desired), currentIdx != targetIdx {
					moves.append((from: currentIdx, to: targetIdx))
					let moved = working.remove(at: currentIdx)
					working.insert(moved, at: targetIdx)
				}
			}
		}
		return SidebarOutlineParentDiff(
			parent: parent,
			removedIndices: removed,
			movedIndices: moves,
			insertedIndices: inserted,
			needsParentReload: needsReload
		)
	}

	static func resolvedItemLayout(
		for itemID: UUID,
		in model: SidebarViewModel,
		sidebarWidth: CGFloat
	) -> SidebarResolvedItemLayout? {
		let outerPadding = SidebarAppearance.outerHorizontalPadding
		let rowWidth = max(1, sidebarWidth - outerPadding * 2)
		let spacing = SidebarAppearance.rowSpacing
		let halfSpacing = spacing / 2
		var cursorY: CGFloat = 0

		func traverse(_ entries: [SidebarListEntry]) -> SidebarResolvedItemLayout? {
			for entry in entries {
				switch entry {
				case .single(let node):
					if node.kind == .folder {
						let pillRect = CGRect(x: outerPadding, y: cursorY + halfSpacing, width: rowWidth, height: SidebarAppearance.rowHeight)
						if node.id == itemID {
							return SidebarResolvedItemLayout(rectInTabListContent: pillRect, style: .folderPill, cornerRadius: SidebarAppearance.rowRadius, depth: node.depth)
						}
						cursorY += SidebarAppearance.rowHeight + spacing
						if !node.isCollapsed, let found = traverse(SidebarListEntry.group(node.children)) {
							return found
						}
					} else {
						let isHighlightedActive = model.snapshot.activeItemID == node.id && model.snapshot.commandBarFocusTarget != .newTab
						let showsDev = isHighlightedActive && model.snapshot.isDeveloperModeEnabled
						let devSubtitle = showsDev ? SidebarTabRowCellView.developerModeDomainSubtitle(for: node.urlString ?? node.anchorURL) : nil
						let height = SidebarTabRowCellView.resolvedRowHeight(showsDeveloperModeChrome: showsDev, developerModeSubtitle: devSubtitle)
						let pillRect = CGRect(x: outerPadding, y: cursorY + halfSpacing, width: rowWidth, height: height)
						if node.id == itemID {
							return SidebarResolvedItemLayout(rectInTabListContent: pillRect, style: .tabPill, cornerRadius: SidebarAppearance.rowRadius, depth: node.depth)
						}
						cursorY += height + spacing
					}
				case .split(_, let nodes):
					let count = max(1, nodes.count)
					let depth = nodes.first?.depth ?? 0
					let indent = CGFloat(depth) * SidebarAppearance.folderIndentWidth
					let containerWidth = max(1, rowWidth - indent)
					let containerHeight = SidebarAppearance.rowHeight
					if let slotIndex = nodes.firstIndex(where: { $0.id == itemID }) {
						let innerWidth = max(1, containerWidth - 4 - CGFloat(max(0, count - 1)))
						let segmentWidth = innerWidth / CGFloat(count)
						let segmentHeight = max(1, containerHeight - 4)
						let segmentX = outerPadding + indent + 2 + CGFloat(slotIndex) * (segmentWidth + 1)
						let segmentY = cursorY + halfSpacing + 2
						return SidebarResolvedItemLayout(
							rectInTabListContent: CGRect(x: segmentX, y: segmentY, width: segmentWidth, height: segmentHeight),
							style: .splitHalf,
							cornerRadius: max(6, SidebarAppearance.rowRadius - 2),
							depth: depth
						)
					}
					cursorY += containerHeight + spacing
				}
			}
			return nil
		}

		if !model.snapshot.isPinnedSectionCollapsed && !model.snapshot.pinnedNodes.isEmpty,
		   let found = traverse(SidebarListEntry.group(model.snapshot.pinnedNodes)) {
			return found
		}
		if SidebarViewModel.shouldShowDivider(pinnedNodes: model.snapshot.pinnedNodes, todayNodes: model.snapshot.todayNodes, hasActiveDrag: false) {
			cursorY += SidebarSectionDividerCellView.rowHeight + spacing
		}
		cursorY += SidebarAppearance.rowHeight + spacing
		return traverse(SidebarListEntry.group(model.todayNodes))
	}
}

struct SidebarOutlineRenderContext {
	let theme: SpaceTheme
	let colors: BrowserColors
	let insertionStrokeColor: NSColor
	let activeItemID: UUID?
	let commandBarFocusTarget: CommandBarFocusTarget
	let dropTarget: SidebarDropTarget?
	let draggedItemID: UUID?
	let landingHiddenItemID: UUID?
	let hoveredPreviewFolderID: UUID?
	let highlightedTarget: SidebarHighlightTarget?
	let activeInlineRenameItemID: UUID?
	let isDeveloperModeEnabled: Bool
	let isFrozenSnapshot: Bool
	let isSpaceSlideActive: Bool
	let hasActiveDrag: Bool
	let isSidebarHovered: Bool
	let todayCount: Int
	let clearPresentation: SidebarViewModel.TodayClearPresentation

	func isDragged(_ itemID: UUID) -> Bool { hasActiveDrag && draggedItemID == itemID }
	func isHiddenForLanding(_ itemID: UUID) -> Bool { !isFrozenSnapshot && landingHiddenItemID == itemID }
}
