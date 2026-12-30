import AppKit
import QuartzCore

// MARK: - Pure-AppKit Split Group Row Cell View

final class SidebarSplitRowCellView: NSTableCellView {
	static let identifier = NSUserInterfaceItemIdentifier("SidebarSplitRowCell")

	private(set) var groupID: UUID?
	private(set) var nodes: [SidebarTreeNode] = []
	private(set) var depth: Int = 0
	private var context: SidebarOutlineRenderContext?
	private(set) var hoveredSlotItemID: UUID?

	var onToggleMute: ((UUID) -> Void)?
	var onCloseItem: ((UUID) -> Void)?
	var onRemoveFromSplit: ((UUID) -> Void)?
	var onMiddleClick: ((UUID) -> Void)?
	var onCommitRename: ((UUID, String?) -> Void)?
	var onCancelRename: ((UUID) -> Void)?
	var onRestoreWebFocus: (() -> Void)?

	private let containerView = NSView(frame: .zero)
	private var slotViewsByID: [UUID: SidebarSplitSlotView] = [:]
	private var orderedSlotViews: [SidebarSplitSlotView] = []
	private var dividerViews: [NSView] = []
	private let previewSlotView = NSView(frame: .zero)
	private let topInsertionLine = SidebarInsertionLineView(frame: .zero)
	private let bottomInsertionLine = SidebarInsertionLineView(frame: .zero)

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		if #available(macOS 14.0, *) { clipsToBounds = false }
		wantsLayer = true
		layer?.masksToBounds = false

		containerView.wantsLayer = true
		containerView.layer?.cornerRadius = SidebarAppearance.rowRadius
		containerView.layer?.cornerCurve = .continuous
		containerView.layer?.masksToBounds = false
		addSubview(containerView)

		previewSlotView.wantsLayer = true
		previewSlotView.layer?.cornerRadius = max(6, SidebarAppearance.rowRadius - 2)
		previewSlotView.layer?.cornerCurve = .continuous
		previewSlotView.layer?.borderWidth = 0.75
		previewSlotView.isHidden = true
		containerView.addSubview(previewSlotView)

		topInsertionLine.isHidden = true
		bottomInsertionLine.isHidden = true
		addSubview(topInsertionLine)
		addSubview(bottomInsertionLine)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func prepareForReuse() {
		super.prepareForReuse()
		hoveredSlotItemID = nil
		depth = 0
		for slot in slotViewsByID.values {
			slot.cancelRenameIfNeeded()
			slot.setHovered(false, faviconHovered: false)
			slot.resetButtonHoverStates()
			slot.cancelAllTooltips()
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		alphaValue = 1.0
		layer?.opacity = 1.0
		layer?.removeAllAnimations()
		layer?.transform = CATransform3DIdentity
		CATransaction.commit()
	}

	func configure(groupID: UUID, nodes: [SidebarTreeNode], depth: Int = 0, context: SidebarOutlineRenderContext) {
		self.groupID = groupID
		self.nodes = nodes
		self.depth = max(0, depth)
		self.context = context

		let validIDs = Set(nodes.map(\.id))
		for (id, view) in slotViewsByID where !validIDs.contains(id) {
			view.cancelRenameIfNeeded()
			view.cancelAllTooltips()
			view.removeFromSuperview()
			slotViewsByID.removeValue(forKey: id)
		}
		if let hovered = hoveredSlotItemID, !validIDs.contains(hovered) {
			hoveredSlotItemID = nil
		}

		let previewIdx = splitPreviewSlotIndex
		let effectivePaneCount = nodes.count + (previewIdx != nil ? 1 : 0)
		let firstSlotIndent = CGFloat(self.depth) * SidebarAppearance.folderIndentWidth
		orderedSlotViews = nodes.enumerated().map { idx, node in
			let slot = slotViewsByID[node.id] ?? {
				let created = SidebarSplitSlotView(itemID: node.id)
				created.onToggleMute = { [weak self] id in self?.onToggleMute?(id) }
				created.onCloseItem = { [weak self] id in self?.onCloseItem?(id) }
				created.onRemoveFromSplit = { [weak self] id in self?.onRemoveFromSplit?(id) }
				created.onMiddleClick = { [weak self] id in self?.onMiddleClick?(id) }
				created.onCommitRename = { [weak self] id, title in self?.onCommitRename?(id, title) }
				created.onCancelRename = { [weak self] id in self?.onCancelRename?(id) }
				created.onRestoreWebFocus = { [weak self] in self?.onRestoreWebFocus?() }
				containerView.addSubview(created)
				slotViewsByID[node.id] = created
				return created
			}()
			slot.configure(
				node: node,
				groupID: groupID,
				paneCount: effectivePaneCount,
				leadingIndent: idx == 0 ? firstSlotIndent : 0,
				context: context,
				isHovered: hoveredSlotItemID == node.id,
				isRightClickHighlighted: context.highlightedTarget == .splitSlot(groupID: groupID, itemID: node.id)
			)
			return slot
		}

		applyContainerVisuals(previewIndex: previewIdx)
		needsLayout = true
	}

	func updatePointerHover(pointInCell: NSPoint?) {
		guard let pointInCell else {
			if hoveredSlotItemID != nil {
				hoveredSlotItemID = nil
				for slot in orderedSlotViews { slot.setHovered(false, faviconHovered: false) }
				applyContainerVisuals(previewIndex: splitPreviewSlotIndex)
			}
			return
		}
		let hitSlot = slotView(at: pointInCell)
		let nextID = hitSlot?.itemID
		hoveredSlotItemID = nextID
		for slot in orderedSlotViews {
			let isThis = slot.itemID == nextID
			let favHovered = isThis ? slot.isPointInFavicon(slot.convert(pointInCell, from: self)) : false
			slot.setHovered(isThis, faviconHovered: favHovered)
		}
		applyContainerVisuals(previewIndex: splitPreviewSlotIndex)
	}

	func slotView(at pointInCell: NSPoint) -> SidebarSplitSlotView? {
		let inContainer = containerView.convert(pointInCell, from: self)
		return orderedSlotViews.first { $0.frame.contains(inContainer) }
	}

	func nearestSlotView(at pointInCell: NSPoint) -> SidebarSplitSlotView? {
		if let exact = slotView(at: pointInCell) { return exact }
		guard !orderedSlotViews.isEmpty else { return nil }
		let inContainer = containerView.convert(pointInCell, from: self)
		return orderedSlotViews.min { lhs, rhs in
			let dl = abs(inContainer.x - min(max(inContainer.x, lhs.frame.minX), lhs.frame.maxX))
			let dr = abs(inContainer.x - min(max(inContainer.x, rhs.frame.minX), rhs.frame.maxX))
			return dl < dr
		}
	}

	func slotView(for itemID: UUID) -> SidebarSplitSlotView? { slotViewsByID[itemID] }

	func beginInlineRename(for itemID: UUID) {
		for slot in orderedSlotViews where slot.itemID != itemID { slot.commitInlineRename() }
		slotViewsByID[itemID]?.beginInlineRename()
	}

	func commitAllRenames() {
		for slot in orderedSlotViews where slot.isRenaming { slot.commitInlineRename() }
	}

	func cancelAllRenames() {
		for slot in orderedSlotViews { slot.cancelRenameIfNeeded() }
	}

	func refreshModifierVisuals(optionHeld: Bool? = nil) {
		for slot in orderedSlotViews {
			slot.refreshModifierVisuals(optionHeld: optionHeld)
		}
	}

	private var splitPreviewSlotIndex: Int? {
		guard let ctx = context, ctx.hasActiveDrag, let dropTarget = ctx.dropTarget else { return nil }
		let memberIDs = Set(nodes.map(\.id))
		switch dropTarget {
		case .splitWith(let id) where memberIDs.contains(id): return nodes.count
		case .splitAt(let id, let slotIndex) where memberIDs.contains(id): return max(0, min(nodes.count, slotIndex))
		default: return nil
		}
	}

	private var showsTopInsertionLine: Bool {
		guard let ctx = context, case .before(let targetID) = ctx.dropTarget else { return false }
		return nodes.contains { $0.id == targetID }
	}

	private var showsBottomInsertionLine: Bool {
		guard let ctx = context else { return false }
		if case .after(let targetID) = ctx.dropTarget {
			return nodes.contains { $0.id == targetID }
		}
		if ctx.dropTarget == .endOfSection(.today, parentFolderID: nil),
		   nodes.first?.section == .today,
		   ctx.todayCount > 0,
		   isLastRowInEnclosingOutlineView {
			return true
		}
		return false
	}

	private func applyContainerVisuals(previewIndex: Int?) {
		guard let ctx = context else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		let colors = ctx.colors
		let isSplitDrop = previewIndex != nil
		let containsActive = ctx.commandBarFocusTarget != .newTab
			&& nodes.contains { $0.id == ctx.activeItemID && !ctx.isDragged($0.id) }
		let anyRightClick: Bool = {
			if case .splitSlot(let gid, _) = ctx.highlightedTarget { return gid == groupID }
			return false
		}()
		let hovered = (hoveredSlotItemID != nil && !ctx.hasActiveDrag) || anyRightClick

		let bg: NSColor = isSplitDrop
			? SidebarAppearance.splitDropContainerFillNSColor(isDark: colors.isDark)
			: ((containsActive || hovered) ? colors.hover : .clear)
		containerView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(bg).cgColor
		containerView.layer?.borderWidth = isSplitDrop ? 0.75 : 0
		containerView.layer?.borderColor = isSplitDrop
			? BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropContainerBorderNSColor(isDark: colors.isDark)).cgColor
			: nil

		previewSlotView.isHidden = !isSplitDrop
		if isSplitDrop {
			previewSlotView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropSlotFillNSColor(isDark: colors.isDark)).cgColor
			previewSlotView.layer?.borderColor = BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropSlotBorderNSColor(isDark: colors.isDark)).cgColor
		}

		let neededDividers = max(0, orderedSlotViews.count + (isSplitDrop ? 1 : 0) - 1)
		while dividerViews.count < neededDividers {
			let d = NSView(frame: .zero)
			d.wantsLayer = true
			containerView.addSubview(d)
			dividerViews.append(d)
		}
		while dividerViews.count > neededDividers { dividerViews.removeLast().removeFromSuperview() }
		let showDividers = containsActive || hovered || isSplitDrop
		let dividerColor = BrowserAppearance.resolveSRGB(colors.border).withAlphaComponent(showDividers ? 0.65 : 0.0).cgColor
		for d in dividerViews { d.layer?.backgroundColor = dividerColor }

		topInsertionLine.isHidden = !showsTopInsertionLine
		topInsertionLine.strokeColor = ctx.insertionStrokeColor
		bottomInsertionLine.isHidden = !showsBottomInsertionLine
		bottomInsertionLine.strokeColor = ctx.insertionStrokeColor
	}

	func prepareForRemovalSnapshot() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		containerView.layer?.backgroundColor = NSColor.clear.cgColor
		containerView.layer?.borderWidth = 0
		containerView.layer?.borderColor = nil
		topInsertionLine.isHidden = true
		bottomInsertionLine.isHidden = true
		for slot in orderedSlotViews {
			slot.prepareForRemovalSnapshot()
		}
	}

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let halfSpace = SidebarAppearance.rowSpacing * 0.5
		let pillW = max(0, bounds.width - outerPad * 2)
		let pillH = SidebarAppearance.rowHeight
		containerView.frame = NSRect(x: outerPad, y: halfSpace, width: pillW, height: pillH)

		let previewIdx = splitPreviewSlotIndex
		let count = max(1, orderedSlotViews.count + (previewIdx != nil ? 1 : 0))
		let innerW = max(1, pillW - 4 - CGFloat(max(0, count - 1)))
		let segW = innerW / CGFloat(count)
		let segH = max(1, pillH - 4)

		var viewsInOrder: [NSView] = orderedSlotViews
		if let previewIdx {
			viewsInOrder.insert(previewSlotView, at: max(0, min(viewsInOrder.count, previewIdx)))
		}
		for (idx, view) in viewsInOrder.enumerated() {
			let segX = 2 + CGFloat(idx) * (segW + 1)
			view.frame = NSRect(x: segX, y: 2, width: segW, height: segH)
			if idx > 0 && idx - 1 < dividerViews.count {
				dividerViews[idx - 1].frame = NSRect(x: segX - 1, y: (pillH - 18) * 0.5, width: 1, height: 18)
			}
		}

		let lineH = SidebarInsertionLineView.preferredHeight
		let topLineY: CGFloat = isFirstRowInEnclosingOutlineView ? 0 : -lineH * 0.5
		let bottomLineY: CGFloat = isLastRowInEnclosingOutlineView ? (bounds.height - 4.0) : (bounds.height - lineH * 0.5)
		topInsertionLine.frame = NSRect(x: outerPad, y: topLineY, width: pillW, height: lineH)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: bottomLineY, width: pillW, height: lineH)
		bottomInsertionLine.isHidden = !showsBottomInsertionLine
	}
}
