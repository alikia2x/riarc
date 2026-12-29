import AppKit
import Foundation
import QuartzCore

private final class Phase2CDelegateSpy: SidebarActionDelegate {
	var selectedItemIDs: [UUID] = []
	var closedItemIDs: [UUID] = []
	var toggledFolderIDs: [UUID] = []
	var openInSplitItemIDs: [UUID] = []
	var openInPeekItemIDs: [UUID] = []
	var resetToAnchorItemIDs: [UUID] = []
	var renamedItems: [(UUID, String?)] = []
	var performedCommands: [BrowserCommand] = []

	func sidebarPerform(_ command: BrowserCommand) { performedCommands.append(command) }
	func sidebarSelectItem(_ itemID: UUID) { selectedItemIDs.append(itemID) }
	func sidebarCloseItem(_ itemID: UUID) { closedItemIDs.append(itemID) }
	func sidebarToggleFolderCollapsed(_ folderID: UUID) { toggledFolderIDs.append(folderID) }
	func sidebarOpenInSplitView(_ itemID: UUID) { openInSplitItemIDs.append(itemID) }
	func sidebarOpenInPeek(_ itemID: UUID) { openInPeekItemIDs.append(itemID) }
	func sidebarResetToAnchor(_ itemID: UUID) { resetToAnchorItemIDs.append(itemID) }
	func sidebarRenameItem(_ itemID: UUID, customTitle: String?) { renamedItems.append((itemID, customTitle)) }
}

enum Phase2COutlineAndDrawerTests {
	static func runAll() {
		testOutlineRowNodeProjectionAndRenameIdentityPreservation()
		testOutlineViewDeferredActivationDragThresholdMiddleClickAndSplitSlotHitTesting()
		testDualRegimeFolderDrawerAnimatorRapidDoubleToggleAndRowReuseReset()
		testForwardingScrollViewFourPointAxisLockAndHoverBridge()
	}

	private static func makeSpace(id: UUID = UUID(), profileID: UUID = UUID()) -> SpaceRecord {
		SpaceRecord(id: id, profileID: profileID, name: "Work", iconName: "terminal", theme: .default, sortOrder: 0)
	}

	// MARK: - 1. OutlineRowNode Projection & Rename-Row Identity + CJK IME Preservation

	static func testOutlineRowNodeProjectionAndRenameIdentityPreservation() {
		let space = makeSpace()
		let childTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Design Spec", urlString: "https://spec.example/", isLive: true, depth: 1, section: .pinned)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Docs", isCollapsed: false, isLive: false, depth: 0, section: .pinned, children: [childTab])
		let splitGroupID = UUID()
		let splitLeft = SidebarTreeNode(id: UUID(), kind: .tab, title: "Left", urlString: "https://left.example/", isLive: true, depth: 0, section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitRight = SidebarTreeNode(id: UUID(), kind: .tab, title: "Right", urlString: "https://right.example/", isLive: true, depth: 0, section: .today, splitGroupID: splitGroupID, splitOrder: 1)
		let todayTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Notes", urlString: "https://notes.example/", isLive: true, depth: 0, section: .today)

		let spy = Phase2CDelegateSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(SidebarSnapshot(
			activeItemID: todayTab.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [folder],
			todayNodes: [splitLeft, splitRight, todayTab],
			animated: false
		))

		let window = ArcWindow()
		let container = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 520))
		window.contentView = container
		container.bind(model: model)
		container.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let outline = container.outlineView
		let rootIDs = outline.nodeStore.rootItems.map(\.nodeID)
		precondition(
			rootIDs == [.folder(folder.id), .sectionDivider, .newTabButton, .splitGroup(splitGroupID), .tab(todayTab.id)],
			"OutlineRowNode projection must emit folder, divider, newTabButton, splitGroup, and tab in order (got \(rootIDs))"
		)
		precondition(outline.nodeStore.item(for: .folder(folder.id))?.children.map(\.nodeID) == [.tab(childTab.id)])
		precondition(outline.refusesFirstResponder && !outline.acceptsFirstResponder,
		             "SidebarOutlineView must refuse first responder")
		precondition(outline.acceptsFirstMouse(for: nil),
		             "SidebarOutlineView must accept first mouse for inactive-window middle-click")
		precondition(outline.intercellSpacing == .zero && outline.indentationPerLevel == SidebarAppearance.folderIndentWidth)
		precondition(outline.frameOfOutlineCell(atRow: 0) == .zero)

		// Begin inline rename on todayTab and simulate CJK IME marked text.
		let tabItemBefore = outline.nodeStore.item(for: .tab(todayTab.id))!
		let tabRow = outline.row(forItem: tabItemBefore)
		precondition(tabRow >= 0)
		outline.beginInlineRename(for: todayTab.id)
		let tabCellBefore = outline.view(atColumn: 0, row: tabRow, makeIfNecessary: false) as! SidebarTabRowCellView
		precondition(tabCellBefore.isRenaming && outline.activeInlineRenameItemID == todayTab.id)

		let editor = tabCellBefore.inlineRenameField.currentEditor() as! NSTextView
		editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: editor.string.count))
		precondition(editor.hasMarkedText() && IMECompositionGuard.hasActiveMarkedText(in: tabCellBefore.inlineRenameField))

		// Insert an unrelated Today tab: reconciliation must preserve rename-row identity, cell, field editor, and IME marked text.
		let newTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Added", urlString: "https://added.example/", isLive: true, depth: 0, section: .today)
		model.update(SidebarSnapshot(
			activeItemID: todayTab.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [folder],
			todayNodes: [splitLeft, splitRight, todayTab, newTab],
			animated: false
		))
		container.syncFromModel(animated: false)
		container.layoutSubtreeIfNeeded()

		let tabItemAfter = outline.nodeStore.item(for: .tab(todayTab.id))!
		precondition(tabItemAfter === tabItemBefore, "reconciliation must preserve OutlineRowItem identity for active rename row")
		let tabRowAfter = outline.row(forItem: tabItemAfter)
		let tabCellAfter = outline.view(atColumn: 0, row: tabRowAfter, makeIfNecessary: false) as! SidebarTabRowCellView
		precondition(tabCellAfter === tabCellBefore && tabCellAfter.isRenaming,
		             "reconciliation must preserve active inline rename cell without tearing down field editor")
		let editorAfter = tabCellAfter.inlineRenameField.currentEditor() as? NSTextView
		precondition(editorAfter != nil && editorAfter!.hasMarkedText(),
		             "reconciliation must preserve active CJK IME marked text during sibling updates")

		// While IME marked text is active, Return & Escape must pass through untouched.
		let blockedReturn = tabCellAfter.control(tabCellAfter.inlineRenameField, textView: editorAfter!, doCommandBy: #selector(NSResponder.insertNewline(_:)))
		let blockedEsc = tabCellAfter.control(tabCellAfter.inlineRenameField, textView: editorAfter!, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
		precondition(!blockedReturn && !blockedEsc && tabCellAfter.isRenaming && spy.renamedItems.isEmpty)

		// Unmark and commit rename.
		editorAfter!.unmarkText()
		tabCellAfter.inlineRenameField.stringValue = "Renamed Note"
		let committed = tabCellAfter.control(tabCellAfter.inlineRenameField, textView: editorAfter!, doCommandBy: #selector(NSResponder.insertNewline(_:)))
		precondition(committed && !tabCellAfter.isRenaming && outline.activeInlineRenameItemID == nil)
		precondition(spy.renamedItems.count == 1 && spy.renamedItems[0].0 == todayTab.id && spy.renamedItems[0].1 == "Renamed Note")
		window.orderOut(nil)
	}

	// MARK: - 2. Deferred Activation, >=4pt Drag Cancel, Middle-Click & Split-Slot Hit-Testing

	static func testOutlineViewDeferredActivationDragThresholdMiddleClickAndSplitSlotHitTesting() {
		let space = makeSpace()
		let pinnedTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Pinned",
			urlString: "https://pinned.example/sub", anchorURL: "https://pinned.example/",
			isLive: true, isAwayFromAnchor: true, depth: 0, section: .pinned
		)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder", isCollapsed: true, isLive: false, depth: 0, section: .pinned)
		let splitGroupID = UUID()
		let splitLeft = SidebarTreeNode(id: UUID(), kind: .tab, title: "Left", urlString: "https://left.example/", isLive: true, depth: 0, section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitRight = SidebarTreeNode(id: UUID(), kind: .tab, title: "Right", urlString: "https://right.example/", isLive: true, depth: 0, section: .today, splitGroupID: splitGroupID, splitOrder: 1)
		let todayTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today", urlString: "https://today.example/", isLive: true, depth: 0, section: .today)

		let spy = Phase2CDelegateSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(SidebarSnapshot(
			activeItemID: pinnedTab.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [pinnedTab, folder],
			todayNodes: [splitLeft, splitRight, todayTab],
			animated: false
		))

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 280, height: 520),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let container = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 520))
		window.contentView = container
		container.bind(model: model)
		container.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let outline = container.outlineView
		let todayRow = outline.row(forItem: outline.nodeStore.item(for: .tab(todayTab.id))!)
		let todayRect = outline.rect(ofRow: todayRow)
		let todayCenter = NSPoint(x: todayRect.midX, y: todayRect.midY)

		// Deferred activation: mouseDown alone must NOT select; mouseUp <4pt activates once.
		precondition(outline.handleLeftMouseDown(at: todayCenter, clickCount: 1))
		precondition(spy.selectedItemIDs.isEmpty, "activation must defer until mouseUp")
		outline.handleLeftMouseDragged(to: NSPoint(x: todayCenter.x + 2.0, y: todayCenter.y + 1.0))
		precondition(outline.handleLeftMouseUp(at: NSPoint(x: todayCenter.x + 2.0, y: todayCenter.y + 1.0), clickCount: 1))
		precondition(spy.selectedItemIDs == [todayTab.id])

		// Dragging >=4pt cancels deferred mouseUp activation even if released back at downPoint.
		precondition(outline.handleLeftMouseDown(at: todayCenter, clickCount: 1))
		outline.handleLeftMouseDragged(to: NSPoint(x: todayCenter.x + 5.0, y: todayCenter.y))
		precondition(!outline.handleLeftMouseUp(at: todayCenter, clickCount: 1))
		precondition(spy.selectedItemIDs == [todayTab.id], ">=4pt drag must suppress mouseUp activation")

		// Option+Click opens Split; Shift+Click opens Peek.
		precondition(outline.handleLeftMouseDown(at: todayCenter, clickCount: 1, modifierFlags: [.option]))
		precondition(outline.handleLeftMouseUp(at: todayCenter, clickCount: 1, modifierFlags: [.option]))
		precondition(spy.openInSplitItemIDs == [todayTab.id])

		precondition(outline.handleLeftMouseDown(at: todayCenter, clickCount: 1, modifierFlags: [.shift]))
		precondition(outline.handleLeftMouseUp(at: todayCenter, clickCount: 1, modifierFlags: [.shift]))
		precondition(spy.openInPeekItemIDs == [todayTab.id])

		// Pinned favicon click resets to anchor URL when away from anchor.
		let pinnedRow = outline.row(forItem: outline.nodeStore.item(for: .tab(pinnedTab.id))!)
		let pinnedRect = outline.rect(ofRow: pinnedRow)
		let faviconPoint = NSPoint(x: SidebarAppearance.outerHorizontalPadding + SidebarAppearance.tabRowLeadingInset + 8, y: pinnedRect.midY)
		precondition(outline.handleLeftMouseDown(at: faviconPoint, clickCount: 1))
		precondition(outline.handleLeftMouseUp(at: faviconPoint, clickCount: 1))
		precondition(spy.resetToAnchorItemIDs == [pinnedTab.id], "clicking away-from-anchor pinned favicon must reset to anchorURL")

		// Split row exact per-slot hit-testing (left vs right half) for left click, middle click, and right-click highlight.
		let splitRow = outline.row(forItem: outline.nodeStore.item(for: .splitGroup(splitGroupID))!)
		let splitRect = outline.rect(ofRow: splitRow)
		let leftSlotPoint = NSPoint(x: splitRect.minX + splitRect.width * 0.25, y: splitRect.midY)
		let rightSlotPoint = NSPoint(x: splitRect.minX + splitRect.width * 0.75, y: splitRect.midY)

		precondition(outline.handleLeftMouseDown(at: rightSlotPoint, clickCount: 1))
		precondition(outline.handleLeftMouseUp(at: rightSlotPoint, clickCount: 1))
		precondition(spy.selectedItemIDs.last == splitRight.id, "clicking right Split half must activate right slot")

		precondition(outline.handleMiddleMouseDown(at: leftSlotPoint, buttonNumber: 2))
		precondition(outline.handleMiddleMouseUp(at: leftSlotPoint, buttonNumber: 2))
		precondition(spy.closedItemIDs == [splitLeft.id], "middle-clicking left Split half must close only left slot")

		// Right-click menu on right Split slot highlights exact SidebarHighlightTarget.splitSlot and clears on menuDidClose.
		let rightMenuEvent = NSEvent.mouseEvent(
			with: .rightMouseDown,
			location: outline.convert(rightSlotPoint, to: nil),
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1.0
		)!
		let splitMenu = outline.menu(for: rightMenuEvent)
		precondition(splitMenu != nil)
		precondition(outline.highlightedTarget == .splitSlot(groupID: splitGroupID, itemID: splitRight.id),
		             "right-click menu on Split slot must highlight exact splitSlot target")
		outline.menuController.menuDidClose(splitMenu!)
		precondition(outline.highlightedTarget == nil, "menuDidClose must clear right-click highlight target")

		// Clicking New Tab row invokes .newTab; clicking Folder row toggles collapse.
		let newTabRow = outline.row(forItem: outline.nodeStore.item(for: .newTabButton)!)
		let newTabRect = outline.rect(ofRow: newTabRow)
		precondition(outline.handleLeftMouseDown(at: NSPoint(x: newTabRect.midX, y: newTabRect.midY), clickCount: 1))
		precondition(outline.handleLeftMouseUp(at: NSPoint(x: newTabRect.midX, y: newTabRect.midY), clickCount: 1))
		precondition(spy.performedCommands.contains(.newTab))

		let folderRow = outline.row(forItem: outline.nodeStore.item(for: .folder(folder.id))!)
		let folderRect = outline.rect(ofRow: folderRow)
		precondition(outline.handleLeftMouseDown(at: NSPoint(x: folderRect.midX, y: folderRect.midY), clickCount: 1))
		precondition(outline.handleLeftMouseUp(at: NSPoint(x: folderRect.midX, y: folderRect.midY), clickCount: 1))
		precondition(spy.toggledFolderIDs == [folder.id])
	}

	// MARK: - 3. Dual-Regime SidebarFolderDrawerAnimator & SidebarTableRowView.prepareForReuse()

	static func testDualRegimeFolderDrawerAnimatorRapidDoubleToggleAndRowReuseReset() {
		// Regime selection invariants.
		precondition(SidebarFolderDrawerAnimator.collapseRegime(remainingScrollBelow: 200, drawerHeight: 120) == .scrollable)
		precondition(SidebarFolderDrawerAnimator.collapseRegime(remainingScrollBelow: 120, drawerHeight: 120) == .scrollable)
		precondition(SidebarFolderDrawerAnimator.collapseRegime(remainingScrollBelow: 119.5, drawerHeight: 120) == .nearScrollBottom)
		precondition(SidebarFolderDrawerAnimator.collapseRegime(remainingScrollBelow: 0, drawerHeight: 80) == .nearScrollBottom)

		// Visible drawer height clamping to viewport below folderRowMaxY.
		precondition(SidebarFolderDrawerAnimator.visibleDrawerHeight(drawerHeight: 300, visibleRectMaxY: 400, folderRowMaxY: 280) == 120)
		precondition(SidebarFolderDrawerAnimator.visibleDrawerHeight(drawerHeight: 80, visibleRectMaxY: 400, folderRowMaxY: 280) == 80)
		precondition(SidebarFolderDrawerAnimator.visibleDrawerHeight(drawerHeight: 80, visibleRectMaxY: 200, folderRowMaxY: 280) == 0)

		// Rapid double-toggle generation cancellation & final state convergence on a real SidebarOutlineView.
		let space = makeSpace()
		let children = (0..<3).map { i in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Child \(i)", urlString: "https://c\(i).example/", isLive: false, depth: 1, section: .pinned)
		}
		let folderID = UUID()
		let expanded = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: false, isLive: false, depth: 0, section: .pinned, children: children)
		let collapsed = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: true, isLive: false, depth: 0, section: .pinned, children: children)

		let model = SidebarViewModel()
		model.update(SidebarSnapshot(activeSpace: space, activeSpaceID: space.id, pinnedNodes: [expanded], animated: true))
		let container = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 420))
		container.bind(model: model)
		container.layoutSubtreeIfNeeded()

		let outline = container.outlineView
		let folderItem = outline.nodeStore.item(for: .folder(folderID))!
		precondition(outline.isItemExpanded(folderItem), "initially expanded folder must be expanded in outlineView")

		let gen0 = outline.drawerAnimator.generation
		model.update(SidebarSnapshot(activeSpace: space, activeSpaceID: space.id, pinnedNodes: [collapsed], animated: true))
		container.syncFromModel(animated: true)
		let gen1 = outline.drawerAnimator.generation
		precondition(gen1 > gen0 && !outline.isItemExpanded(folderItem),
		             "collapse must increment generation and collapse item (gen0=\(gen0), gen1=\(gen1), expanded=\(outline.isItemExpanded(folderItem)))")

		model.update(SidebarSnapshot(activeSpace: space, activeSpaceID: space.id, pinnedNodes: [expanded], animated: true))
		container.syncFromModel(animated: true)
		let gen2 = outline.drawerAnimator.generation
		precondition(gen2 > gen1 && outline.isItemExpanded(folderItem), "rapid double-toggle expand must increment generation and restore expanded state")

		// SidebarTableRowView.prepareForReuse() must unconditionally reset alpha, layer animations, and transform.
		let rowView = SidebarTableRowView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		rowView.wantsLayer = true
		rowView.alphaValue = 0.0
		rowView.layer?.transform = CATransform3DMakeTranslation(0, 72, 0)
		rowView.layer?.add(SidebarFolderDrawerAnimator.drawerSpringAnimation(from: 72, to: 0), forKey: "folderDrawerSlide")
		rowView.prepareForReuse()
		precondition(rowView.alphaValue == 1.0, "prepareForReuse must reset alphaValue to 1")
		precondition(CATransform3DEqualToTransform(rowView.layer!.transform, CATransform3DIdentity),
		             "prepareForReuse must reset layer transform to identity")
		precondition((rowView.layer?.animationKeys() ?? []).isEmpty,
		             "prepareForReuse must remove all active layer animations")
	}

	// MARK: - 4. ForwardingScrollView 4pt Axis Lock, Subtle Scroller & Hover Bridge Triangle

	static func testForwardingScrollViewFourPointAxisLockAndHoverBridge() {
		let scrollView = ForwardingScrollView(frame: NSRect(x: 0, y: 0, width: 260, height: 480))
		scrollView.applySubtleOverlayScrollerStyle(isDark: true)
		precondition(scrollView.scrollerStyle == .overlay && scrollView.autohidesScrollers)
		if let scroller = scrollView.verticalScroller {
			precondition(scroller.controlSize == .small && abs(scroller.alphaValue - 0.55) < 0.02,
			             "dark sidebar overlay scroller must be .small with alphaValue ~0.55")
		}

		// Sub-4pt horizontal delta stays undecided and is NOT forwarded.
		let subThreshold = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: -2.0, deltaY: 0, phase: .began, momentumPhase: [], timestamp: 1.0,
			hasPreciseScrollingDeltas: true, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		precondition(!subThreshold && scrollView.axisLockController.axisLock == .undecided)

		// Crossing 4pt horizontally locks horizontal and forwards to Space swipe.
		let lockedHorizontal = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: -3.5, deltaY: 0.2, phase: .changed, momentumPhase: [], timestamp: 1.016,
			hasPreciseScrollingDeltas: true, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		precondition(lockedHorizontal && scrollView.axisLockController.axisLock == .horizontal)

		// Ending swipe consumes trailing momentum.
		_ = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: 0, deltaY: 0, phase: .ended, momentumPhase: [], timestamp: 1.032,
			hasPreciseScrollingDeltas: true, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		let momentumConsumed = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: -4, deltaY: 0, phase: [], momentumPhase: .changed, timestamp: 1.048,
			hasPreciseScrollingDeltas: true, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		precondition(momentumConsumed, "residual momentum after horizontal swipe must be swallowed")

		// Vertical scroll >=4pt locks vertical and stays inside NSScrollView (not forwarded).
		scrollView.axisLockController.reset()
		let verticalLocked = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: 0.5, deltaY: -8.0, phase: .began, momentumPhase: [], timestamp: 2.0,
			hasPreciseScrollingDeltas: true, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		precondition(!verticalLocked && scrollView.axisLockController.axisLock == .vertical)

		// Discrete mouse wheel always bypasses Space swipe.
		scrollView.axisLockController.reset()
		let discreteWheel = scrollView.shouldForwardScrollToSpaceSwipe(
			deltaX: -20, deltaY: 0, phase: [], momentumPhase: [], timestamp: 3.0,
			hasPreciseScrollingDeltas: false, viewportWidth: 260, canSwipePrevious: true, canSwipeNext: true
		)
		precondition(!discreteWheel)

		// Screen-space triangular hover bridge keeps pointer alive moving diagonally toward Folder Hover Preview.
		let apex = NSPoint(x: 240, y: 300)
		let cardTopLeft = NSPoint(x: 266, y: 420)
		let cardBottomLeft = NSPoint(x: 266, y: 200)
		precondition(FolderHoverBridgeGeometry.isPointInBridgeTriangle(point: NSPoint(x: 255, y: 320), apex: apex, cardTopLeft: cardTopLeft, cardBottomLeft: cardBottomLeft))
		precondition(!FolderHoverBridgeGeometry.isPointInBridgeTriangle(point: NSPoint(x: 100, y: 50), apex: apex, cardTopLeft: cardTopLeft, cardBottomLeft: cardBottomLeft))
	}
}
