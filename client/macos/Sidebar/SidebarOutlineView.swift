import AppKit
import QuartzCore

// MARK: - Pure-AppKit SidebarOutlineView (Core DataSource, Delegate & Reconciliation)

final class SidebarOutlineView: NSOutlineView, NSOutlineViewDataSource, NSOutlineViewDelegate {
	static let dragStartThreshold: CGFloat = 4.0

	enum PendingClickTarget: Equatable {
		case tab(UUID, inFavicon: Bool)
		case folder(UUID)
		case splitSlot(groupID: UUID, itemID: UUID, inFavicon: Bool)
		case newTabButton
	}

	struct PendingLeftClick {
		let target: PendingClickTarget
		let downPoint: NSPoint
		let clickCount: Int
		let modifierFlags: NSEvent.ModifierFlags
		var exceededDragThreshold: Bool = false
	}

	weak var model: SidebarViewModel?
	let nodeStore = SidebarOutlineNodeStore()
	let drawerAnimator = SidebarFolderDrawerAnimator()
	let rowAnimator = SidebarOutlineRowAnimator()
	let menuController = SidebarOutlineMenuController()
	var allowsOffscreenAnimationForTesting = false
	private(set) var fullReloadCount: Int = 0
	private var lastSyncedSpaceID: UUID?

	private(set) var activeInlineRenameItemID: UUID?
	private(set) var highlightedTarget: SidebarHighlightTarget?
	var hoveredRowIndex: Int = -1
	var hoveredFolderID: UUID?
	var bridgeApexInWindow: NSPoint?
	var lastMouseWindowPoint: NSPoint?
	var bridgeHoldTimer: Timer?
	private var hoverTrackingArea: NSTrackingArea?
	private var flagsChangedMonitor: Any?
	var pendingLeftClick: PendingLeftClick?
	var pendingMiddleClickItemID: UUID?
	var cachedContext: SidebarOutlineRenderContext?
	var lastDropTarget: SidebarDropTarget?
	private weak var collapsingProgrammaticallyItem: OutlineRowItem?

	override var acceptsFirstResponder: Bool { !refusesFirstResponder }
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarMainColumn"))
		column.resizingMask = .autoresizingMask
		column.minWidth = 1
		addTableColumn(column)
		outlineTableColumn = column

		headerView = nil
		backgroundColor = .clear
		selectionHighlightStyle = .none
		intercellSpacing = .zero
		indentationPerLevel = SidebarAppearance.folderIndentWidth
		indentationMarkerFollowsCell = false
		autoresizesOutlineColumn = false
		columnAutoresizingStyle = .noColumnAutoresizing
		floatsGroupRows = false
		focusRingType = .none
		style = .plain
		autosaveExpandedItems = false
		rowSizeStyle = .custom
		refusesFirstResponder = true

		dataSource = self
		delegate = self

		menuController.onHighlightChanged = { [weak self] target in self?.setHighlightedTarget(target) }
		menuController.onRequestInlineRename = { [weak self] itemID in self?.beginInlineRename(for: itemID) }
		menuController.onMenuDidClose = { [weak self] in self?.syncHoverToCurrentMouseLocation() }
		unregisterDraggedTypes()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		bridgeHoldTimer?.invalidate()
		removeFlagsChangedMonitor()
		rowAnimator.cancelAndSnapToFinalState()
		drawerAnimator.cancelAndSnapToFinalState()
		menuController.dismissPopovers()
	}

	override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }

	override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
		let rowRect = rect(ofRow: row)
		let clipWidth = enclosingScrollView?.contentView.bounds.width ?? 0
		let resolvedWidth = clipWidth > 1 ? min(rowRect.width, clipWidth) : rowRect.width
		return NSRect(x: 0, y: rowRect.minY, width: resolvedWidth, height: rowRect.height)
	}

	func clampWidthToClipView() {
		guard let clipWidth = enclosingScrollView?.contentView.bounds.width, clipWidth > 1 else { return }
		if let column = tableColumns.first {
			if abs(column.minWidth - 1) > 0.5 { column.minWidth = 1 }
			if abs(column.maxWidth - clipWidth) > 0.5 { column.maxWidth = clipWidth }
			if abs(column.width - clipWidth) > 0.5 { column.width = clipWidth }
		}
		if abs(frame.size.width - clipWidth) > 0.5 {
			super.setFrameSize(NSSize(width: clipWidth, height: frame.size.height))
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		var clamped = newSize
		if let clipWidth = enclosingScrollView?.contentView.bounds.width, clipWidth > 1 {
			clamped.width = clipWidth
		}
		super.setFrameSize(clamped)
	}

	override func tile() {
		clampWidthToClipView()
		super.tile()
		clampWidthToClipView()
	}

	override func expandItem(_ item: Any?, expandChildren: Bool) {
		super.expandItem(item, expandChildren: expandChildren)
		clampWidthToClipView()
	}

	override func collapseItem(_ item: Any?, collapseChildren: Bool) {
		super.collapseItem(item, collapseChildren: collapseChildren)
		clampWidthToClipView()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			bridgeHoldTimer?.invalidate()
			bridgeHoldTimer = nil
			bridgeApexInWindow = nil
			removeFlagsChangedMonitor()
			rowAnimator.cancelAndSnapToFinalState()
			drawerAnimator.cancelAndSnapToFinalState()
			menuController.dismissPopovers()
			pendingLeftClick = nil
			pendingMiddleClickItemID = nil
			clearRowHover()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			installFlagsChangedMonitor()
		} else {
			removeFlagsChangedMonitor()
		}
	}

	private func installFlagsChangedMonitor() {
		guard flagsChangedMonitor == nil else { return }
		flagsChangedMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
			guard let self,
			      let window = self.window,
			      event.window === window,
			      self.hoveredRowIndex >= 0,
			      self.hoveredRowIndex < self.numberOfRows,
			      let splitCell = self.view(atColumn: 0, row: self.hoveredRowIndex, makeIfNecessary: false) as? SidebarSplitRowCellView else {
				return event
			}
			splitCell.refreshModifierVisuals(optionHeld: event.modifierFlags.contains(.option))
			return event
		}
	}

	private func removeFlagsChangedMonitor() {
		if let flagsChangedMonitor {
			NSEvent.removeMonitor(flagsChangedMonitor)
			self.flagsChangedMonitor = nil
		}
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
		let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
		addTrackingArea(area)
		hoverTrackingArea = area
	}

	func bind(model: SidebarViewModel) {
		self.model = model
		menuController.model = model
	}

	func cancelInFlightFolderDrawerAnimation() {
		drawerAnimator.cancelAndSnapToFinalState()
	}

	func syncFromModel(animated: Bool) {
		guard let model else { return }
		if model.hasActiveDrag { pendingLeftClick = nil }

		let currentSpaceID = model.snapshot.activeSpaceID
		let spaceChanged = (lastSyncedSpaceID != nil && lastSyncedSpaceID != currentSpaceID)
		lastSyncedSpaceID = currentSpaceID
		if spaceChanged {
			bridgeHoldTimer?.invalidate()
			bridgeHoldTimer = nil
			bridgeApexInWindow = nil
			rowAnimator.cancelAndSnapToFinalState()
			drawerAnimator.cancelAndSnapToFinalState()
		}

		let nextContext = makeRenderContext(for: model)
		cachedContext = nextContext

		let reconcile = nodeStore.reconcile(
			snapshot: model.snapshot,
			hasActiveDrag: model.hasActiveDrag,
			activeInlineRenameItemID: activeInlineRenameItemID
		)
		if let activeID = activeInlineRenameItemID, reconcile.preservedRenameRowID == nil {
			resignActiveInlineRename(excluding: nil, cancelOnly: true)
			if activeInlineRenameItemID == activeID {
				activeInlineRenameItemID = nil
			}
		}

		let structuralChanged = !reconcile.parentDiffs.isEmpty
		if structuralChanged {
			drawerAnimator.cancelAndSnapToFinalState()
			let hasParentReload = reconcile.parentDiffs.contains(where: \.needsParentReload)
			let canAnimateRows = animated
				&& !spaceChanged
				&& !hasParentReload
				&& !DesignTokens.Motion.reduceMotion
				&& !model.isFrozenSnapshot
				&& !model.isSpaceSlideActive
				&& !model.hasActiveDrag
				&& model.snapshot.animated
				&& window != nil
				&& (window?.isVisible == true || allowsOffscreenAnimationForTesting)

			let preState: SidebarOutlineRowAnimator.PreMutationState?
			if canAnimateRows {
				preState = rowAnimator.capturePreMutationState(
					in: self,
					removedNodeIDs: reconcile.removedNodeIDs,
					insertedNodeIDs: reconcile.insertedNodeIDs
				)
			} else {
				preState = nil
			}

			CATransaction.begin()
			CATransaction.setDisableActions(true)
			if preState != nil {
				rowAnimator.prepareForMutation()
			} else {
				rowAnimator.cancelAndSnapToFinalState()
			}
			applyStructuralDiffs(reconcile.parentDiffs)
			clearRowHoverForStructuralChange()
			reconfigureVisibleCells(with: nextContext)
			layoutSubtreeIfNeeded()
			CATransaction.commit()

			if let preState {
				rowAnimator.animatePostMutation(in: self, preState: preState, context: nextContext) { [weak self] in
					self?.syncHoverToCurrentMouseLocation()
				}
			} else {
				syncHoverToCurrentMouseLocation()
			}
		} else {
			let allowsDrawerAnim = animated && !spaceChanged && !model.isFrozenSnapshot && !model.isSpaceSlideActive && model.snapshot.animated
			if !reconcile.folderCollapseChanges.isEmpty {
				rowAnimator.cancelAndSnapToFinalState()
				for change in reconcile.folderCollapseChanges {
					let wantExpanded = !change.isCollapsed
					if isItemExpanded(change.item) != wantExpanded {
						drawerAnimator.animateToggle(item: change.item, isCollapsed: change.isCollapsed, in: self, animated: allowsDrawerAnim) { [weak self] in
							guard let self else { return }
							if change.isCollapsed { self.collapseFolderItem(change.item) }
							else { self.expandItem(change.item, expandChildren: false) }
						}
					}
				}
			} else {
				syncFolderExpansionStates(in: nodeStore.rootItems)
			}

			CATransaction.begin()
			CATransaction.setDisableActions(true)
			reconfigureVisibleCells(with: nextContext)
			CATransaction.commit()
		}

		consumePendingRenameIfNeeded()
		publishFolderRowFrames()
	}

	private func applyStructuralDiffs(_ diffs: [SidebarOutlineParentDiff]) {
		beginUpdates()
		for diff in diffs {
			if let parent = diff.parent {
				if row(forItem: parent) < 0 { continue }
				if !isItemExpanded(parent) {
					reloadItem(parent, reloadChildren: false)
					continue
				}
			}
			if diff.needsParentReload {
				if activeInlineRenameItemID != nil || !diff.movedIndices.isEmpty {
					if !diff.removedIndices.isEmpty {
						removeItems(at: diff.removedIndices, inParent: diff.parent, withAnimation: [])
					}
					for move in diff.movedIndices {
						moveItem(at: move.from, inParent: diff.parent, to: move.to, inParent: diff.parent)
					}
					if !diff.insertedIndices.isEmpty {
						insertItems(at: diff.insertedIndices, inParent: diff.parent, withAnimation: [])
					}
				} else if let parent = diff.parent {
					reloadItem(parent, reloadChildren: true)
				} else {
					fullReloadCount &+= 1
					reloadData()
				}
			} else {
				if !diff.removedIndices.isEmpty { removeItems(at: diff.removedIndices, inParent: diff.parent, withAnimation: []) }
				if !diff.insertedIndices.isEmpty { insertItems(at: diff.insertedIndices, inParent: diff.parent, withAnimation: []) }
			}
		}
		endUpdates()
		syncFolderExpansionStates(in: nodeStore.rootItems)
	}

	private func collapseFolderItem(_ item: OutlineRowItem) {
		collapsingProgrammaticallyItem = item
		defer { collapsingProgrammaticallyItem = nil }
		collapseItem(item, collapseChildren: false)
	}

	private func syncFolderExpansionStates(in items: [OutlineRowItem]) {
		for item in items {
			if case .folder(let folderNode) = item.node {
				let wantExpanded = !folderNode.isCollapsed
				if wantExpanded && !isItemExpanded(item) { expandItem(item, expandChildren: false) }
				else if !wantExpanded && isItemExpanded(item) { collapseFolderItem(item) }
				if wantExpanded { syncFolderExpansionStates(in: item.children) }
			}
		}
	}

	func reconfigureVisibleCells(with context: SidebarOutlineRenderContext) {
		var heightChangedRows = IndexSet()
		for row in 0..<numberOfRows {
			guard let item = item(atRow: row) as? OutlineRowItem else { continue }
			let expectedH = item.node.rowHeight(context: context)
			if abs(rect(ofRow: row).height - expectedH) > 0.5 { heightChangedRows.insert(row) }
			if let cell = view(atColumn: 0, row: row, makeIfNecessary: false) {
				configureCellView(cell, for: item, row: row, context: context)
			}
		}
		if !heightChangedRows.isEmpty { noteHeightOfRows(withIndexesChanged: heightChangedRows) }
	}

	func makeRenderContext(for model: SidebarViewModel) -> SidebarOutlineRenderContext {
		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		let colors = BrowserColors(isDark: isDark)
		let stroke = SidebarInsertionMarker.resolvedStrokeNSColor(colors: colors, theme: theme, effectiveAppearance: effectiveAppearance) ?? colors.text
		return SidebarOutlineRenderContext(
			theme: theme, colors: colors, insertionStrokeColor: stroke,
			activeItemID: model.snapshot.activeItemID, commandBarFocusTarget: model.snapshot.commandBarFocusTarget,
			dropTarget: model.dropTarget, draggedItemID: model.hasActiveDrag ? model.draggedItemID : nil,
			landingHiddenItemID: model.landingHiddenItemID, hoveredPreviewFolderID: model.hoveredFolderPreview?.folderID,
			highlightedTarget: highlightedTarget, activeInlineRenameItemID: activeInlineRenameItemID,
			isDeveloperModeEnabled: model.snapshot.isDeveloperModeEnabled, isFrozenSnapshot: model.isFrozenSnapshot,
			isSpaceSlideActive: model.isSpaceSlideActive, hasActiveDrag: model.hasActiveDrag,
			isSidebarHovered: model.isSidebarHovered, todayCount: SidebarViewModel.todayTabCount(in: model.todayNodes),
			clearPresentation: model.todayClearPresentation
		)
	}

	func beginInlineRename(for itemID: UUID) {
		resignActiveInlineRename(excluding: itemID)
		guard let item = nodeStore.item(containingItemID: itemID) else { return }
		let r = row(forItem: item)
		guard r >= 0, let cell = view(atColumn: 0, row: r, makeIfNecessary: true) else { return }
		activeInlineRenameItemID = itemID
		if let model {
			cachedContext = makeRenderContext(for: model)
			if cachedContext?.isDeveloperModeEnabled == true {
				noteHeightOfRows(withIndexesChanged: IndexSet(integer: r))
			}
		}
		if let tabCell = cell as? SidebarTabRowCellView { tabCell.beginInlineRename() }
		else if let folderCell = cell as? SidebarFolderRowCellView { folderCell.beginInlineRename() }
		else if let splitCell = cell as? SidebarSplitRowCellView { splitCell.beginInlineRename(for: itemID) }
	}

	func resignActiveInlineRename(excluding keepItemID: UUID? = nil, cancelOnly: Bool = false) {
		guard let activeID = activeInlineRenameItemID, activeID != keepItemID else { return }
		activeInlineRenameItemID = nil
		if let item = nodeStore.item(containingItemID: activeID) {
			let r = row(forItem: item)
			if r >= 0, let cell = view(atColumn: 0, row: r, makeIfNecessary: false) {
				if cancelOnly {
					if let tabCell = cell as? SidebarTabRowCellView { tabCell.cancelInlineRename() }
					else if let folderCell = cell as? SidebarFolderRowCellView { folderCell.cancelInlineRename() }
					else if let splitCell = cell as? SidebarSplitRowCellView { splitCell.cancelAllRenames() }
				} else {
					if let tabCell = cell as? SidebarTabRowCellView { tabCell.commitInlineRename() }
					else if let folderCell = cell as? SidebarFolderRowCellView { folderCell.commitInlineRename() }
					else if let splitCell = cell as? SidebarSplitRowCellView { splitCell.commitAllRenames() }
				}
				if let model {
					cachedContext = makeRenderContext(for: model)
					if cachedContext?.isDeveloperModeEnabled == true {
						noteHeightOfRows(withIndexesChanged: IndexSet(integer: r))
					}
				}
			}
		}
	}

	private func noteRowHeightChangedIfDeveloperMode(for itemID: UUID) {
		guard let model else { return }
		cachedContext = makeRenderContext(for: model)
		guard cachedContext?.isDeveloperModeEnabled == true,
		      let item = nodeStore.item(containingItemID: itemID) else { return }
		let r = row(forItem: item)
		if r >= 0 {
			noteHeightOfRows(withIndexesChanged: IndexSet(integer: r))
		}
	}

	private func consumePendingRenameIfNeeded() {
		guard let model, !model.isFrozenSnapshot, let pendingID = model.pendingRenameItemID else { return }
		guard nodeStore.item(containingItemID: pendingID) != nil else { return }
		DispatchQueue.main.async { [weak self, weak model] in
			guard let self, let model, model.pendingRenameItemID == pendingID else { return }
			model.pendingRenameItemID = nil
			self.beginInlineRename(for: pendingID)
		}
	}

	func revealActiveTabIfNeeded() {
		guard let activeID = model?.snapshot.activeItemID, let item = nodeStore.item(containingItemID: activeID) else { return }
		let r = row(forItem: item)
		if r >= 0 { scrollRowToVisible(r) }
	}

	func setHighlightedTarget(_ target: SidebarHighlightTarget?) {
		guard highlightedTarget != target else { return }
		highlightedTarget = target
		if let model { reconfigureVisibleCells(with: makeRenderContext(for: model)) }
	}

	func publishFolderRowFrames() {
		guard let model, !model.isFrozenSnapshot else { return }
		let sidebar = enclosingSidebarContainer()
		let containerHeight = sidebar?.bounds.height ?? bounds.height
		let visRect = visibleRect
		var frames: [UUID: CGRect] = [:]
		for row in 0..<numberOfRows {
			guard let item = item(atRow: row) as? OutlineRowItem, case .folder(let folderNode) = item.node else { continue }
			let rowRect = rect(ofRow: row)
			if !visRect.isEmpty {
				guard visRect.intersects(rowRect) && rowRect.midY >= visRect.minY && rowRect.midY <= visRect.maxY else { continue }
			}
			if let sidebar {
				let r = sidebar.convert(rowRect, from: self)
				let topDownY = containerHeight - r.maxY
				guard topDownY + r.height > 0 && topDownY < containerHeight else { continue }
				frames[folderNode.id] = CGRect(x: r.minX, y: max(0, topDownY), width: r.width, height: r.height)
			} else {
				frames[folderNode.id] = rowRect
			}
		}
		if model.folderRowFramesInSidebar != frames { model.updateFolderRowFrames(frames) }
	}

	private func enclosingSidebarContainer() -> SidebarContainerView? {
		var cursor = superview
		while let view = cursor {
			if let sidebar = view as? SidebarContainerView { return sidebar }
			cursor = view.superview
		}
		return nil
	}

	// MARK: - NSOutlineViewDataSource & NSOutlineViewDelegate

	func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
		(item as? OutlineRowItem)?.children.count ?? nodeStore.rootItems.count
	}

	func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
		(item as? OutlineRowItem)?.children[index] ?? nodeStore.rootItems[index]
	}

	func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
		(item as? OutlineRowItem)?.isExpandableFolder ?? false
	}

	func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
		guard let collapsing = collapsingProgrammaticallyItem, let rowItem = item as? OutlineRowItem else {
			return false
		}
		return collapsing === rowItem
	}
	func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool { true }
	func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool { true }
	func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { false }

	func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
		guard let rowItem = item as? OutlineRowItem, let model else { return SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing }
		return rowItem.node.rowHeight(context: cachedContext ?? makeRenderContext(for: model))
	}

	func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
		let id = NSUserInterfaceItemIdentifier("SidebarTableRow")
		return (makeView(withIdentifier: id, owner: self) as? SidebarTableRowView) ?? {
			let v = SidebarTableRowView(frame: .zero)
			v.identifier = id
			return v
		}()
	}

	func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
		guard let rowItem = item as? OutlineRowItem, let model else { return nil }
		let ctx = cachedContext ?? makeRenderContext(for: model)
		let r = row(forItem: rowItem)
		let view: NSView
		switch rowItem.node {
		case .tab:
			view = (makeView(withIdentifier: SidebarTabRowCellView.identifier, owner: self) as? SidebarTabRowCellView) ?? makeTabCell()
		case .folder:
			view = (makeView(withIdentifier: SidebarFolderRowCellView.identifier, owner: self) as? SidebarFolderRowCellView) ?? makeFolderCell()
		case .splitGroup:
			view = (makeView(withIdentifier: SidebarSplitRowCellView.identifier, owner: self) as? SidebarSplitRowCellView) ?? makeSplitCell()
		case .sectionDivider:
			view = (makeView(withIdentifier: SidebarSectionDividerCellView.identifier, owner: self) as? SidebarSectionDividerCellView) ?? makeDividerCell()
		case .newTabButton:
			view = (makeView(withIdentifier: SidebarNewTabRowCellView.identifier, owner: self) as? SidebarNewTabRowCellView) ?? {
				let c = SidebarNewTabRowCellView(frame: .zero)
				c.identifier = SidebarNewTabRowCellView.identifier
				return c
			}()
		}
		configureCellView(view, for: rowItem, row: r, context: ctx)
		return view
	}

	private func makeTabCell() -> SidebarTabRowCellView {
		let c = SidebarTabRowCellView(frame: .zero)
		c.identifier = SidebarTabRowCellView.identifier
		c.onToggleMute = { [weak self] id in self?.model?.toggleMute(id) }
		c.onCloseItem = { [weak self] id in self?.model?.closeItem(id: id) }
		c.onRemovePinned = { [weak self] id in self?.model?.removePinnedItem(id) }
		c.onMiddleClick = { [weak self] id in self?.model?.middleClickItem(id: id) }
		c.onCommitRename = { [weak self] id, title in
			if self?.activeInlineRenameItemID == id {
				self?.activeInlineRenameItemID = nil
				self?.noteRowHeightChangedIfDeveloperMode(for: id)
			}
			self?.model?.renameItem(id, customTitle: title)
		}
		c.onCancelRename = { [weak self] id in
			if self?.activeInlineRenameItemID == id {
				self?.activeInlineRenameItemID = nil
				self?.noteRowHeightChangedIfDeveloperMode(for: id)
			}
		}
		c.onRestoreWebFocus = { [weak self] in self?.model?.restoreWebFocus() }
		return c
	}

	private func makeFolderCell() -> SidebarFolderRowCellView {
		let c = SidebarFolderRowCellView(frame: .zero)
		c.identifier = SidebarFolderRowCellView.identifier
		c.onCommitRename = { [weak self] id, title in
			if self?.activeInlineRenameItemID == id { self?.activeInlineRenameItemID = nil }
			self?.model?.renameItem(id, customTitle: title)
		}
		c.onCancelRename = { [weak self] id in if self?.activeInlineRenameItemID == id { self?.activeInlineRenameItemID = nil } }
		c.onRestoreWebFocus = { [weak self] in self?.model?.restoreWebFocus() }
		return c
	}

	private func makeSplitCell() -> SidebarSplitRowCellView {
		let c = SidebarSplitRowCellView(frame: .zero)
		c.identifier = SidebarSplitRowCellView.identifier
		c.onToggleMute = { [weak self] id in self?.model?.toggleMute(id) }
		c.onCloseItem = { [weak self] id in self?.model?.closeItem(id: id) }
		c.onRemoveFromSplit = { [weak self] id in self?.model?.removeFromSplit(id) }
		c.onMiddleClick = { [weak self] id in self?.model?.middleClickItem(id: id) }
		c.onCommitRename = { [weak self] id, title in
			if self?.activeInlineRenameItemID == id { self?.activeInlineRenameItemID = nil }
			self?.model?.renameItem(id, customTitle: title)
		}
		c.onCancelRename = { [weak self] id in if self?.activeInlineRenameItemID == id { self?.activeInlineRenameItemID = nil } }
		c.onRestoreWebFocus = { [weak self] in self?.model?.restoreWebFocus() }
		return c
	}

	private func makeDividerCell() -> SidebarSectionDividerCellView {
		let c = SidebarSectionDividerCellView(frame: .zero)
		c.identifier = SidebarSectionDividerCellView.identifier
		c.onClearTodayTabs = { [weak self] in self?.model?.clearTodayTabs() }
		c.onTidyTodayTabs = { [weak self] in self?.model?.tidyTodayTabs() }
		return c
	}

	private func configureCellView(_ view: NSView, for rowItem: OutlineRowItem, row: Int, context: SidebarOutlineRenderContext) {
		let isHovered = (row >= 0 && row == hoveredRowIndex)
		switch rowItem.node {
		case .tab(let node): (view as? SidebarTabRowCellView)?.configure(node: node, context: context, isHovered: isHovered)
		case .folder(let node): (view as? SidebarFolderRowCellView)?.configure(node: node, context: context, isHovered: isHovered)
		case .splitGroup(let groupID, let nodes, let depth): (view as? SidebarSplitRowCellView)?.configure(groupID: groupID, nodes: nodes, depth: depth, context: context)
		case .sectionDivider: (view as? SidebarSectionDividerCellView)?.configure(context: context)
		case .newTabButton: (view as? SidebarNewTabRowCellView)?.configure(context: context, isHovered: isHovered)
		}
	}
}
