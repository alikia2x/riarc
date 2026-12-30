import AppKit
import Foundation

private final class DragAndMiddleClickDelegateSpy: SidebarActionDelegate {
	var closedItemIDs: [UUID] = []
	var movedBefore: [(item: UUID, next: UUID?)] = []
	var movedAfter: [(item: UUID, sibling: UUID)] = []
	var movedToSection: [(item: UUID, section: SidebarSection, parentFolderID: UUID?, index: Int?)] = []
	var movedToSpace: [(item: UUID, spaceID: UUID, section: SidebarSection, parentFolderID: UUID?)] = []
	var selectedSpaces: [UUID] = []
	var addedToSplit: [(item: UUID, target: UUID, slotIndex: Int?)] = []

	func sidebarPerform(_ command: BrowserCommand) {}

	func sidebarCloseItem(_ itemID: UUID) {
		closedItemIDs.append(itemID)
	}

	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
		movedBefore.append((itemID, nextItemID))
	}

	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {
		movedAfter.append((itemID, siblingID))
	}

	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		movedToSection.append((itemID, section, parentFolderID, index))
	}

	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {
		movedToSpace.append((itemID, spaceID, section, parentFolderID))
	}

	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaces.append(spaceID)
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID) {
		addedToSplit.append((itemID, targetItemID, nil))
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
		addedToSplit.append((itemID, targetItemID, slotIndex))
	}
}

enum SidebarDragAndMiddleClickTests {
	static func runAll() {
		testSynchronousInProcessDropAndEmptyFavoritesTopEdgeReveal()
		testHorizontalRightHalfSplitTargetingOnSingleTabs()
		testExistingSplitRowLeftMiddleRightSlotOrdering()
		testMiddleClickCloseAndUnloadBehavior()
		testStageSplitDropGeometrySingleAndMultiPaneHorizontalAndVertical()
		testNativeDragLifecycleFloatingLockGhostStateAndStageOverlay()
		testHostedWindowDragPreviewMorphingHitOwnershipAndCancelReset()
		testStageDragToSplitCommitAndReorderUndoRedo()
		testDragProxyScalingAcrossSidebarDropZones()
		testSpringLoadedSpaceSwitcherDragAndCrossSpaceCancel()
		testDirectionalSpaceSwitchSlideAndProfileFavoritesStationary()
		testImmediateDropCommitLandingIdempotentEndedAtAndSeamlessHandoff()
		testDropTargetFrameResolutionAcrossFavoritesRowFolderSpaceHeaderAndSplit()
		testStageSplitDropAndCrossSpaceSwitcherAndOffscreenDropLanding()
		testCanceledDragVisibleSnapBackVsOffSpaceDissolve()
		testSpaceSwitchFrozenSnapshotScrollPreservationRapidInterruptAndFallbackClear()
	}

	private static func makeSpace() -> SpaceRecord {
		SpaceRecord(
			id: UUID(),
			profileID: UUID(),
			name: "Personal",
			iconName: "sparkles",
			theme: .default,
			sortOrder: 0,
			activeItemID: nil
		)
	}

	private static func makeSnapshot(
		favorites: [SidebarFavoriteItem] = [],
		pinned: [SidebarTreeNode] = [],
		today: [SidebarTreeNode] = []
	) -> SidebarSnapshot {
		let space = makeSpace()
		return SidebarSnapshot(
			activeItemID: today.first?.id ?? pinned.first?.id ?? favorites.first?.id,
			hasActiveLiveTab: true,
			activeSpace: space,
			activeSpaceID: space.id,
			favorites: favorites,
			pinnedNodes: pinned,
			todayNodes: today,
			animated: false
		)
	}

	static func testSynchronousInProcessDropAndEmptyFavoritesTopEdgeReveal() {
		let model = SidebarViewModel()
		let spy = DragAndMiddleClickDelegateSpy()
		model.delegate = spy

		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Work", section: .pinned)
		let todayTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, section: .today)
		model.update(makeSnapshot(favorites: [], pinned: [folder], today: [todayTab]))

		// Folders must NOT reveal empty Favorites zone
		_ = model.beginDrag(folder.id)
		model.revealEmptyFavoritesFromTopEdge()
		precondition(!model.shouldShowEmptyFavoritesDropZone, "dragging a folder must not reveal empty Favorites")
		model.finishDrag()

		// Tab dragged to top edge of Space header reveals empty Favorites without needing URL bar
		_ = model.beginDrag(todayTab.id)
		precondition(!model.shouldShowEmptyFavoritesDropZone)
		model.revealEmptyFavoritesFromTopEdge()
		precondition(model.shouldShowEmptyFavoritesDropZone,
		             "top-edge reveal above Space header must open empty Favorites drop zone")
		precondition(model.dropTarget == .endOfSection(.favorite, parentFolderID: nil))

		// Synchronous in-process drop commits immediately without async provider delay
		let accepted = model.performInProcessDrop(target: model.dropTarget)
		precondition(accepted, "synchronous in-process Favorites drop must succeed")
		precondition(!model.hasActiveDrag && model.dropTarget == nil && !model.shouldShowEmptyFavoritesDropZone,
		             "synchronous drop must clean up drag state immediately")
		precondition(spy.movedToSection.count == 1
			&& spy.movedToSection[0].item == todayTab.id
			&& spy.movedToSection[0].section == .favorite,
			"synchronous drop must dispatch Favorite move immediately")
	}

	static func testHorizontalRightHalfSplitTargetingOnSingleTabs() {
		let model = SidebarViewModel()
		let fav = SidebarFavoriteItem(id: UUID(), title: "Fav", urlString: "https://fav.example/", isLive: true)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder", section: .pinned)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Tab A", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Tab B", urlString: "https://b.example/", isLive: true, section: .today)
		model.update(makeSnapshot(favorites: [fav], pinned: [folder], today: [tabA, tabB]))

		_ = model.beginDrag(tabA.id)

		// Left/center half always produces vertical reorder markers, never split
		precondition(model.target(for: tabB.id, verticalFraction: 0.45, horizontalFraction: 0.25) == .before(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.50, horizontalFraction: 0.49) == .after(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.30, horizontalFraction: 0.10) == .before(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.70, horizontalFraction: 0.40) == .after(tabB.id))

		// Right half middle band triggers side-by-side split preview
		precondition(model.target(for: tabB.id, verticalFraction: 0.50, horizontalFraction: 0.50) == .splitWith(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.25, horizontalFraction: 0.75) == .splitWith(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.75, horizontalFraction: 0.90) == .splitWith(tabB.id))

		// Right half extreme top/bottom edges still allow clean between-row reorder
		precondition(model.target(for: tabB.id, verticalFraction: 0.10, horizontalFraction: 0.80) == .before(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.90, horizontalFraction: 0.80) == .after(tabB.id))

		// Folders retain vertical intoFolder behavior regardless of horizontal pointer X
		precondition(model.target(for: folder.id, verticalFraction: 0.50, horizontalFraction: 0.80) == .intoFolder(folder.id))
		model.finishDrag()

		// Favorites cannot create split views when dragged onto the right half of a Today tab
		_ = model.beginDrag(fav.id)
		precondition(model.target(for: tabB.id, verticalFraction: 0.40, horizontalFraction: 0.80) == .before(tabB.id))
		precondition(model.target(for: tabB.id, verticalFraction: 0.60, horizontalFraction: 0.80) == .after(tabB.id))
		model.finishDrag()
	}

	static func testExistingSplitRowLeftMiddleRightSlotOrdering() {
		let model = SidebarViewModel()
		let spy = DragAndMiddleClickDelegateSpy()
		model.delegate = spy

		let groupID = UUID()
		let splitA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split A", urlString: "https://a.example/", isLive: true, section: .today, splitGroupID: groupID, splitOrder: 0)
		let splitB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split B", urlString: "https://b.example/", isLive: true, section: .today, splitGroupID: groupID, splitOrder: 1)
		let external = SidebarTreeNode(id: UUID(), kind: .tab, title: "External", urlString: "https://e.example/", isLive: true, section: .today)
		model.update(makeSnapshot(today: [splitA, splitB, external]))

		// Dragging an external tab onto [Split A | Split B] chooses left (0), middle (1), or right (2) slot
		_ = model.beginDrag(external.id)
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.5, horizontalFraction: 0.10)
			== .splitAt(targetID: splitA.id, slotIndex: 0))
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.5, horizontalFraction: 0.50)
			== .splitAt(targetID: splitA.id, slotIndex: 1))
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.5, horizontalFraction: 0.90)
			== .splitAt(targetID: splitA.id, slotIndex: 2))

		// Top/bottom bands reorder above/below the split row
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.10, horizontalFraction: 0.80)
			== .before(splitA.id))
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.90, horizontalFraction: 0.80)
			== .after(splitB.id))

		// Dropping at slot 0 dispatches the exact slotIndex synchronously
		precondition(model.performInProcessDrop(target: .splitAt(targetID: splitA.id, slotIndex: 0)))
		precondition(spy.addedToSplit.count == 1
			&& spy.addedToSplit[0].item == external.id
			&& spy.addedToSplit[0].target == splitA.id
			&& spy.addedToSplit[0].slotIndex == 0)

		// Dragging a member of the same split group over its own row falls back to reorder (never self-split)
		_ = model.beginDrag(splitA.id)
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.40, horizontalFraction: 0.80)
			== nil, "dragging splitA before splitA itself must not target itself")
		precondition(model.targetForSplitRow(nodes: [splitA, splitB], verticalFraction: 0.60, horizontalFraction: 0.80)
			== .after(splitB.id))
		model.finishDrag()

		// 4-pane split at maxPaneCount rejects adding a 5th pane and falls back to reorder
		let fullGroupID = UUID()
		let fullPanes = (0..<SplitGroupRecord.maxPaneCount).map { idx in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Pane \(idx)", isLive: true, section: .today, splitGroupID: fullGroupID, splitOrder: idx)
		}
		model.update(makeSnapshot(today: fullPanes + [external]))
		_ = model.beginDrag(external.id)
		precondition(model.targetForSplitRow(nodes: fullPanes, verticalFraction: 0.40, horizontalFraction: 0.75)
			== .before(fullPanes[0].id))
		precondition(model.targetForSplitRow(nodes: fullPanes, verticalFraction: 0.60, horizontalFraction: 0.75)
			== .after(fullPanes[3].id))
		model.finishDrag()
	}

	static func testMiddleClickCloseAndUnloadBehavior() {
		let model = SidebarViewModel()
		let spy = DragAndMiddleClickDelegateSpy()
		model.delegate = spy

		let liveFav = SidebarFavoriteItem(id: UUID(), title: "Live Fav", urlString: "https://live-fav.example/", isLive: true)
		let idleFav = SidebarFavoriteItem(id: UUID(), title: "Idle Fav", urlString: "https://idle-fav.example/", isLive: false)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder", section: .pinned)
		let livePin = SidebarTreeNode(id: UUID(), kind: .tab, title: "Live Pin", urlString: "https://live-pin.example/", isLive: true, section: .pinned)
		let idlePin = SidebarTreeNode(id: UUID(), kind: .tab, title: "Idle Pin", urlString: "https://idle-pin.example/", isLive: false, section: .pinned)
		let splitGroupID = UUID()
		let idleSplitPin = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split Pin", urlString: "https://sp.example/", isLive: false, section: .pinned, splitGroupID: splitGroupID, splitOrder: 0)
		let liveSplitPin = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split Pin 2", urlString: "https://sp2.example/", isLive: true, section: .pinned, splitGroupID: splitGroupID, splitOrder: 1)
		let todayTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today", urlString: "https://today.example/", isLive: false, section: .today)

		model.update(
			makeSnapshot(
				favorites: [liveFav, idleFav],
				pinned: [folder, livePin, idlePin, idleSplitPin, liveSplitPin],
				today: [todayTab]
			)
		)

		// Today tab closes even when unloaded/sleeping
		model.middleClickItem(id: todayTab.id)
		// Live pinned tab unloads
		model.middleClickItem(id: livePin.id)
		// Unloaded standalone pinned tab is a safe no-op (retains pin)
		model.middleClickItem(id: idlePin.id)
		// Unloaded pinned tab inside a split group detaches/closes
		model.middleClickItem(id: idleSplitPin.id)
		// Live split segment unloads
		model.middleClickItem(id: liveSplitPin.id)
		// Live favorite unloads
		model.middleClickItem(id: liveFav.id)
		// Unloaded favorite is a safe no-op (retains favorite)
		model.middleClickItem(id: idleFav.id)
		// Folder is ignored
		model.middleClickItem(id: folder.id)

		precondition(
			spy.closedItemIDs == [todayTab.id, livePin.id, idleSplitPin.id, liveSplitPin.id, liveFav.id],
			"middleClickItem must close/unload only Today tabs, live Pinned/Favorite tabs, and Split segments"
		)
	}

	static func testStageSplitDropGeometrySingleAndMultiPaneHorizontalAndVertical() {
		let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
		let tabA = UUID()
		let tabB = UUID()
		let tabC = UUID()
		let tabD = UUID()
		let external = UUID()
		let groupID = UUID()

		// 1. Single-pane: Left (slot 0) and Right (slot 1), rejecting self-drag
		let selfContext = StageSplitDropContext(draggedItemID: tabA, activePaneIDs: [tabA])
		precondition(!selfContext.canAcceptAnyDrop)
		precondition(StageSplitDropGeometry.resolve(point: CGPoint(x: 200, y: 350), stageBounds: bounds, context: selfContext) == nil)

		let singleContext = StageSplitDropContext(draggedItemID: external, activePaneIDs: [tabA])
		let leftRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 240, y: 350), stageBounds: bounds, context: singleContext)!
		let rightRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 760, y: 350), stageBounds: bounds, context: singleContext)!
		precondition(leftRes.target == .createSplit(anchorItemID: tabA, slotIndex: 0))
		precondition(rightRes.target == .createSplit(anchorItemID: tabA, slotIndex: 1))
		precondition(!leftRes.highlightRect.intersects(rightRes.highlightRect),
		             "single-pane left and right highlight rects must not overlap")
		precondition(bounds.contains(leftRes.highlightRect) && bounds.contains(rightRes.highlightRect))

		// 2. Multi-pane horizontal external insertion with custom unequal pane widths (30% / 70%)
		let customHorizontalFrames = [
			CGRect(x: 0, y: 0, width: 296, height: 700),
			CGRect(x: 304, y: 0, width: 696, height: 700)
		]
		let twoPaneHContext = StageSplitDropContext(
			draggedItemID: external,
			activeSplitGroupID: groupID,
			activePaneIDs: [tabA, tabB],
			activePaneFrames: customHorizontalFrames,
			orientation: .horizontal
		)
		let hSlot0 = StageSplitDropGeometry.resolve(point: CGPoint(x: 80, y: 350), stageBounds: bounds, context: twoPaneHContext)!
		let hSlot1 = StageSplitDropGeometry.resolve(point: CGPoint(x: 260, y: 350), stageBounds: bounds, context: twoPaneHContext)!
		let hSlot2 = StageSplitDropGeometry.resolve(point: CGPoint(x: 850, y: 350), stageBounds: bounds, context: twoPaneHContext)!
		precondition(hSlot0.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 0))
		precondition(hSlot1.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 1))
		precondition(hSlot2.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 2))
		precondition(hSlot0.highlightRect.minX < hSlot1.highlightRect.minX && hSlot1.highlightRect.minX < hSlot2.highlightRect.minX)

		// 3. Multi-pane vertical external insertion (AppKit bottom-left: index 0 is TOP, index 2 is BOTTOM)
		let threePaneVContext = StageSplitDropContext(
			draggedItemID: external,
			activeSplitGroupID: groupID,
			activePaneIDs: [tabA, tabB, tabC],
			orientation: .vertical
		)
		let vSlot0 = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 650), stageBounds: bounds, context: threePaneVContext)!
		let vSlot1 = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 470), stageBounds: bounds, context: threePaneVContext)!
		let vSlot2 = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 230), stageBounds: bounds, context: threePaneVContext)!
		let vSlot3 = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 50), stageBounds: bounds, context: threePaneVContext)!
		precondition(vSlot0.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 0))
		precondition(vSlot1.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 1))
		precondition(vSlot2.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 2))
		precondition(vSlot3.target == .insertIntoSplit(groupID: groupID, anchorItemID: tabA, slotIndex: 3))
		precondition(vSlot0.highlightRect.midY > vSlot1.highlightRect.midY && vSlot1.highlightRect.midY > vSlot2.highlightRect.midY && vSlot2.highlightRect.midY > vSlot3.highlightRect.midY)

		// 4. 4-pane split rejects external tab insertion, but ALLOWS member pane reordering
		let fourPaneExternal = StageSplitDropContext(
			draggedItemID: external,
			activeSplitGroupID: groupID,
			activePaneIDs: [tabA, tabB, tabC, tabD],
			orientation: .horizontal
		)
		precondition(!fourPaneExternal.canAcceptAnyDrop)
		precondition(StageSplitDropGeometry.resolve(point: CGPoint(x: 100, y: 350), stageBounds: bounds, context: fourPaneExternal) == nil)

		let fourPaneReorder = StageSplitDropContext(
			draggedItemID: tabA,
			activeSplitGroupID: groupID,
			activePaneIDs: [tabA, tabB, tabC, tabD],
			orientation: .horizontal
		)
		precondition(fourPaneReorder.canAcceptAnyDrop)
		precondition(
			StageSplitDropGeometry.resolve(point: CGPoint(x: 100, y: 350), stageBounds: bounds, context: fourPaneReorder) == nil,
			"hovering dragged pane over its own slot must be a no-op"
		)
		let reorderToSlot3 = StageSplitDropGeometry.resolve(point: CGPoint(x: 900, y: 350), stageBounds: bounds, context: fourPaneReorder)!
		precondition(reorderToSlot3.target == .reorderInSplit(groupID: groupID, draggedItemID: tabA, targetSlotIndex: 3))
		precondition(reorderToSlot3.isReorder)

		// Vertical member reorder
		let verticalReorder = StageSplitDropContext(
			draggedItemID: tabC,
			activeSplitGroupID: groupID,
			activePaneIDs: [tabA, tabB, tabC],
			orientation: .vertical
		)
		let moveBottomToTop = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 620), stageBounds: bounds, context: verticalReorder)!
		precondition(moveBottomToTop.target == .reorderInSplit(groupID: groupID, draggedItemID: tabC, targetSlotIndex: 0))
		precondition(
			StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 60), stageBounds: bounds, context: verticalReorder) == nil,
			"hovering bottom pane over its own bottom slot must return nil"
		)
	}

	static func testNativeDragLifecycleFloatingLockGhostStateAndStageOverlay() {
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Docs", section: .pinned)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		layout.sidebar.update(makeSnapshot(favorites: [fav], pinned: [folder], today: [tabA, tabB]))

		// Stage overlay is hidden and click-through when idle
		precondition(layout.stageSplitDropOverlay.isHidden && !layout.stageSplitDropOverlay.isActive)
		precondition(layout.stageSplitDropOverlay.hitTest(NSPoint(x: 200, y: 200)) == nil,
		             "idle stage split overlay must pass all hit tests through to WebContentsViewCocoa")

		layout.stageSplitDropContextProvider = { draggedID, token in
			guard draggedID == tabB.id else { return nil }
			return StageSplitDropContext(
				draggedItemID: draggedID,
				dragToken: token,
				activePaneIDs: [tabA.id]
			)
		}

		// Put sidebar in floating hovered state
		var floating = SidebarPresentation()
		floating.pinned = false
		floating.hasActiveTab = true
		floating.setHovered(true)
		layout.apply(floating, animated: false)
		layout.layoutSubtreeIfNeeded()
		precondition(layout.presentation.visible && !layout.presentation.interacting)

		// Begin native drag of tabB: locks floating sidebar open, ghosts tabB only, activates stage overlay
		let token = layout.sidebar.beginProgrammaticNativeDrag(
			itemID: tabB.id,
			sourceFrameInWindow: NSRect(x: 16, y: 400, width: 220, height: 36),
			grabPointInWindow: NSRect(x: 16, y: 400, width: 220, height: 36).origin
		)
		precondition(token != nil)
		precondition(layout.presentation.interacting && layout.presentation.visible,
		             "native sidebar drag must lock floating sidebar open via SidebarPresentation.interacting")
		precondition(layout.sidebar.model.isItemDragged(tabB.id) && !layout.sidebar.model.isItemDragged(tabA.id),
		             "only the dragged source row may be ghosted")
		precondition(layout.stageSplitDropOverlay.isActive && !layout.stageSplitDropOverlay.isHidden,
		             "stage split overlay must activate during splittable tab drag")

		// Hovering stage overlay resolves right-half split
		let op = layout.stageSplitDropOverlay.updateHover(at: CGPoint(x: layout.stageSplitDropOverlay.bounds.width * 0.75, y: 200))
		precondition(op == .move)
		precondition(layout.stageSplitDropOverlay.currentResolution?.target == .createSplit(anchorItemID: tabA.id, slotIndex: 1))

		// Complete drag synchronously: clears ghosting, deactivates stage overlay, unlocks interacting
		layout.sidebar.completeNativeDragSession(committed: false)
		precondition(!layout.presentation.interacting, "ending native drag must release SidebarPresentation.interacting")
		precondition(!layout.sidebar.model.hasActiveDrag && !layout.sidebar.model.isItemDragged(tabB.id),
		             "ending native drag must synchronously clear drag and ghost state")
		precondition(layout.stageSplitDropOverlay.isHidden && !layout.stageSplitDropOverlay.isActive,
		             "ending native drag must hide and deactivate stage split overlay")

		// Dragging a folder must NOT activate the stage split overlay
		_ = layout.sidebar.beginProgrammaticNativeDrag(
			itemID: folder.id,
			sourceFrameInWindow: NSRect(x: 16, y: 500, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 60, y: 518)
		)
		precondition(layout.sidebar.model.isItemDragged(folder.id))
		precondition(layout.stageSplitDropOverlay.isHidden && !layout.stageSplitDropOverlay.isActive,
		             "dragging a folder must keep stage split overlay hidden")
		layout.sidebar.completeNativeDragSession(committed: false)
	}

	static func testHostedWindowDragPreviewMorphingHitOwnershipAndCancelReset() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 640))
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		let blockingOverlay = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 640))
		root.addSubview(sidebar)
		root.addSubview(blockingOverlay)
		window.contentView = root
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		sidebar.update(makeSnapshot(favorites: [fav], today: [tabA, tabB]))
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
		sidebar.layoutSubtreeIfNeeded()

		func findTargetView(for itemID: UUID, in view: NSView) -> SidebarMiddleClickTargetView? {
			if let target = view as? SidebarMiddleClickTargetView, target.itemID == itemID {
				return target
			}
			for subview in view.subviews {
				if let found = findTargetView(for: itemID, in: subview) {
					return found
				}
			}
			return nil
		}

		guard let tabTarget = findTargetView(for: tabA.id, in: sidebar) else {
			preconditionFailure("Today tab must host a drag target view")
		}
		let tabCenterInWindow = tabTarget.convert(NSPoint(x: tabTarget.bounds.midX, y: tabTarget.bounds.midY), to: nil)
		let mouseDownEvent = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: tabCenterInWindow,
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1.0
		)!

		// 1. Hit-ownership: clicks landing on a sibling overlay above the sidebar (e.g. Command Bar)
		//    must never initiate a pending sidebar drag.
		blockingOverlay.isHidden = false
		sidebar.handleDragMouseDown(mouseDownEvent)
		precondition(!sidebar.hasPendingNativeDrag,
		             "handleDragMouseDown must reject clicks whose window hitTest lands outside SidebarContainerView")

		// Removing the overlay allows the exact same click to arm a pending drag.
		blockingOverlay.isHidden = true
		sidebar.handleDragMouseDown(mouseDownEvent)
		precondition(sidebar.hasPendingNativeDrag,
		             "handleDragMouseDown must arm pending drag when hitTest lands inside SidebarContainerView")

		// 2. Hosted NSWindow drag preview style morphing: CombineLatest3 must emit updated values
		//    synchronously without reading stale @Published properties during willSet.
		let startOrigin = NSPoint(x: -3800, y: -3700)
		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: NSRect(x: 10, y: 300, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 318),
			currentCursorInScreen: startOrigin
		)
		precondition(token != nil && sidebar.dragPreviewController.isVisible)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)

		sidebar.model.setDropTarget(.before(fav.id))
		precondition(sidebar.dragPreviewController.currentStyle == .favoriteTile,
		             "hovering over Favorites must synchronously morph live DragPreviewPanelController to favoriteTile")

		sidebar.model.setDropTarget(.splitWith(tabB.id))
		precondition(sidebar.dragPreviewController.currentStyle == .splitHalf,
		             "hovering over right-half split target must synchronously morph live preview to splitHalf")

		sidebar.model.setDropTarget(.before(tabB.id))
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill,
		             "returning to a reorder line must synchronously morph live preview back to tabPill")

		sidebar.model.setDraggingOverStage(true)
		precondition(sidebar.dragPreviewController.currentStyle == .splitHalf,
		             "entering the stage split overlay must synchronously morph live preview to splitHalf")

		sidebar.model.setDraggingOverStage(false)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill,
		             "leaving the stage split overlay must synchronously morph live preview back to tabPill")

		// 3. Starting a new drag while a cancel glide-back animation is in flight must cleanly cancel
		//    the glide-back and preserve full opacity and new cursor origin.
		sidebar.completeNativeDragSession(committed: false)
		let secondCursor = NSPoint(x: -3500, y: -3600)
		let token2 = sidebar.beginProgrammaticNativeDrag(
			itemID: tabB.id,
			sourceFrameInWindow: NSRect(x: 10, y: 260, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 278),
			currentCursorInScreen: secondCursor
		)
		precondition(token2 != nil && sidebar.dragPreviewController.isVisible)
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.24))
		precondition(sidebar.dragPreviewController.isVisible,
		             "restarted drag preview must remain visible after prior cancel animation window elapses")
		precondition(abs(sidebar.dragPreviewController.panelAlphaValue - 1.0) < 0.01,
		             "restarted drag preview must not fade to 0 from prior cancel glide-back (alpha=\(sidebar.dragPreviewController.panelAlphaValue))")
		let expectedFrameX = (secondCursor.x - DragPreviewPanelController.panelSize.width / 2).rounded()
		precondition(abs(sidebar.dragPreviewController.panelFrameInScreen.origin.x - expectedFrameX) < 1.0,
		             "restarted drag preview must remain at new cursor origin instead of gliding to old source")

		// 4. Detaching SidebarContainerView from its window must immediately hide the drag preview panel.
		sidebar.removeFromSuperview()
		precondition(!sidebar.dragPreviewController.isVisible,
		             "viewWillMove(toWindow: nil) must hide active drag preview panel immediately")
		precondition(!sidebar.model.hasActiveDrag,
		             "viewWillMove(toWindow: nil) must clean up active drag session state")
	}

	static func testStageDragToSplitCommitAndReorderUndoRedo() {
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .ocean, sortOrder: 0)
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.setActiveSpace(id: space.id)

		let pinnedAnchor = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Pinned Anchor",
			anchorURL: "https://anchor.example/",
			currentURL: "https://anchor.example/",
			sortOrder: 0
		)
		let todayLeft = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Today Left",
			currentURL: "https://left.example/",
			sortOrder: 0
		)
		let todayThird = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Today Third",
			currentURL: "https://third.example/",
			sortOrder: 1
		)
		try! store.insertItem(pinnedAnchor)
		try! store.insertItem(todayLeft)
		try! store.insertItem(todayThird)
		try! store.setActiveItem(spaceID: space.id, itemID: pinnedAnchor.id)

		let host = TestSDKHost()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// 1. Stage drop of Today tab onto LEFT half of active Pinned tab creates [todayLeft, pinnedAnchor]
			//    and preserves target Pinned section rather than unpinning the anchor.
			let ctx1 = coordinator.stageSplitDropContext(for: todayLeft.id, dragToken: nil)
			precondition(ctx1 != nil && ctx1?.activePaneIDs == [pinnedAnchor.id])
			precondition(coordinator.commitStageSplitDrop(
				draggedItemID: todayLeft.id,
				target: .createSplit(anchorItemID: pinnedAnchor.id, slotIndex: 0)
			))
			let group1 = coordinator.state.activeSplitGroup!
			precondition(coordinator.state.splitMembers(for: group1.id).map(\.id) == [todayLeft.id, pinnedAnchor.id],
			             "left-half stage split drop must place dragged tab at slot 0")
			precondition(coordinator.state.item(for: pinnedAnchor.id)?.section == .pinned,
			             "left-half stage split drop onto a Pinned tab must preserve the anchor's Pinned section")

			// 2. Stage drop of a 3rd tab at slot 1 inserts between the two existing panes
			precondition(coordinator.commitStageSplitDrop(
				draggedItemID: todayThird.id,
				target: .insertIntoSplit(groupID: group1.id, anchorItemID: todayLeft.id, slotIndex: 1)
			))
			precondition(coordinator.state.splitMembers(for: group1.id).map(\.id) == [todayLeft.id, todayThird.id, pinnedAnchor.id])

			// 3. Stage drag-reorder moves pinnedAnchor (index 2) to index 0, and supports Undo & Redo cleanly
			precondition(coordinator.commitStageSplitDrop(
				draggedItemID: pinnedAnchor.id,
				target: .reorderInSplit(groupID: group1.id, draggedItemID: pinnedAnchor.id, targetSlotIndex: 0)
			))
			precondition(coordinator.state.splitMembers(for: group1.id).map(\.id) == [pinnedAnchor.id, todayLeft.id, todayThird.id],
			             "stage reorder drop must move pane to target slot index")

			precondition(coordinator.undoWorkspaceAction(), "reordering a split group must be undoable")
			precondition(coordinator.state.splitMembers(for: group1.id).map(\.id) == [todayLeft.id, todayThird.id, pinnedAnchor.id],
			             "undo must restore previous split pane order")

			precondition(coordinator.redoWorkspaceAction(), "reordering a split group must be redoable")
			precondition(coordinator.state.splitMembers(for: group1.id).map(\.id) == [pinnedAnchor.id, todayLeft.id, todayThird.id],
			             "redo must reapply reordered split pane order")

			// 4. commitStageSplitDrop must verify draggedItemID and anchorItemID share the same non-nil split group
			//    (an already-split dragged tab targeting an unsplit/invalid anchor must return false).
			let favoriteAnchor = SidebarItemRecord(
				profileID: profile.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Favorite",
				anchorURL: "https://fav.example/",
				currentURL: "https://fav.example/",
				sortOrder: 0
			)
			try! store.insertItem(favoriteAnchor)
			try! coordinator.reloadSnapshot()
			precondition(
				!coordinator.commitStageSplitDrop(
					draggedItemID: todayLeft.id,
					target: .createSplit(anchorItemID: favoriteAnchor.id, slotIndex: 1)
				),
				"commitStageSplitDrop(.createSplit) must return false when dragged tab and anchor do not share a split group"
			)
		}
	}

	static func testDragProxyScalingAcrossSidebarDropZones() {
		let standardScale = DragPreviewPanelController.resolvedScale(for: .standard, isLifted: true)
		let folderScale = DragPreviewPanelController.resolvedScale(for: .intoFolder, isLifted: true)
		let compactScale = DragPreviewPanelController.resolvedScale(for: .compactDropZone, isLifted: true)
		let morphedScale = DragPreviewPanelController.resolvedScale(for: .morphedTile, isLifted: true)
		let splitScale = DragPreviewPanelController.resolvedScale(for: .splitTarget, isLifted: true)

		precondition(abs(standardScale - 1.0) < 0.001
			&& abs(folderScale - 1.0) < 0.001
			&& abs(compactScale - 1.0) < 0.001
			&& abs(morphedScale - 1.0) < 0.001
			&& abs(splitScale - 1.0) < 0.001,
			"drag preview must keep steady 1.0 scale across all sidebar drop zones without shrinking/growing oscillation")

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let childTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Child", urlString: "https://child.example/", isLive: false, depth: 1, section: .pinned)
		let folder1 = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder 1", isCollapsed: true, section: .pinned, children: [childTab])
		let folder2 = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder 2", isCollapsed: true, section: .pinned)
		let folder3 = SidebarTreeNode(id: UUID(), kind: .folder, title: "Folder 3", isCollapsed: true, section: .pinned)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		sidebar.update(makeSnapshot(favorites: [fav], pinned: [folder1, folder2, folder3], today: [tabA, tabB]))

		// 1. Tab drag preserves steady 1.0 scale across Space Header, Folders, Favorites, Split, and reorder targets.
		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: NSRect(x: 10, y: 300, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 318),
			currentCursorInScreen: NSPoint(x: -3800, y: -3700)
		)
		precondition(token != nil)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)
		precondition(sidebar.dragPreviewController.currentScaleContext == .standard)
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.model.setDropTarget(.spaceHeader)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)
		precondition(sidebar.dragPreviewController.currentScaleContext == .standard,
		             "dragging over Space header must keep steady standard scale context without shrinking")
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.model.setDropTarget(.intoFolder(folder1.id))
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)
		precondition(sidebar.dragPreviewController.currentScaleContext == .standard,
		             "dragging over a folder must keep steady standard scale context without shrinking")
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.model.setDropTarget(.before(fav.id))
		precondition(sidebar.dragPreviewController.currentStyle == .favoriteTile)
		precondition(sidebar.dragPreviewController.currentScaleContext == .morphedTile)
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.model.setDropTarget(.splitWith(tabB.id))
		precondition(sidebar.dragPreviewController.currentStyle == .splitHalf)
		precondition(sidebar.dragPreviewController.currentScaleContext == .splitTarget)
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.model.setDropTarget(.before(tabB.id))
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)
		precondition(sidebar.dragPreviewController.currentScaleContext == .standard)
		precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001)

		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)

		// 2. Folder drag across Space Header -> 3 Folders -> gaps -> Divider -> invalid zones (Favorites/Today/self/descendant)
		//    must keep constant .folderPill style, steady 1.0 scale, zero grab-offset drift, and no duplicate haptic across equivalent sibling seams.
		var hapticCount = 0
		sidebar.model.performHapticFeedback = { hapticCount += 1 }
		let folderToken = sidebar.beginProgrammaticNativeDrag(
			itemID: folder1.id,
			sourceFrameInWindow: NSRect(x: 10, y: 420, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 150, y: 438),
			currentCursorInScreen: NSPoint(x: -3800, y: -3700)
		)
		precondition(folderToken != nil)
		let initialFolderOffset = sidebar.dragPreviewController.targetGrabOffsetInScreen

		let folderSweepTargets: [SidebarDropTarget?] = [
			nil, // Favorites (invalid for folder)
			.spaceHeader,
			.before(folder2.id),
			.intoFolder(folder2.id),
			.after(folder2.id),
			.before(folder3.id), // same physical seam as .after(folder2)
			.intoFolder(folder3.id),
			.after(folder3.id),
			.endOfSection(.pinned, parentFolderID: nil),
			nil // Today / + New Tab (invalid for folder)
		]
		var hapticsBeforeEquivalentSeam = 0
		for (index, target) in folderSweepTargets.enumerated() {
			if index == 5 {
				hapticsBeforeEquivalentSeam = hapticCount
			}
			sidebar.model.setDropTarget(target)
			precondition(sidebar.dragPreviewController.currentStyle == .folderPill,
			             "dragged folder must stay folderPill across sweep step \(index)")
			precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001,
			             "dragged folder must stay steady 1.0 scale across sweep step \(index)")
			precondition(abs(sidebar.dragPreviewController.targetGrabOffsetInScreen.width - initialFolderOffset.width) < 0.5,
			             "dragged folder grab offset must not drift laterally across sweep step \(index)")
			if index == 5 {
				precondition(hapticCount == hapticsBeforeEquivalentSeam,
				             "crossing directly from .after(folder2) to .before(folder3) must not fire a duplicate haptic")
			}
		}
		precondition(!sidebar.model.canDrop(folder1.id, at: .intoFolder(folder1.id)))
		precondition(!sidebar.model.canDrop(folder1.id, at: .before(childTab.id)))
		precondition(!sidebar.model.canDrop(folder1.id, at: .before(fav.id)))
		precondition(!sidebar.model.canDrop(folder1.id, at: .before(tabA.id)))
		precondition(!sidebar.model.canDrop(folder1.id, at: .endOfSection(.today, parentFolderID: nil)))
		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)

		// 3. Dragged Favorite tile that enters the tab list must not flash back to .favoriteTile on transient dropTarget == nil gaps.
		let favToken = sidebar.beginProgrammaticNativeDrag(
			itemID: fav.id,
			sourceFrameInWindow: NSRect(x: 10, y: 540, width: 72, height: 48),
			grabPointInWindow: NSPoint(x: 46, y: 564),
			currentCursorInScreen: NSPoint(x: -3800, y: -3700)
		)
		precondition(favToken != nil)
		precondition(sidebar.dragPreviewController.currentStyle == .favoriteTile)
		sidebar.model.setDropTarget(.spaceHeader)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill)
		sidebar.model.setDropTarget(nil)
		precondition(sidebar.dragPreviewController.currentStyle == .tabPill,
		             "transient dropTarget == nil after leaving Favorites must not flash dragged Favorite back to favoriteTile")
		sidebar.model.setDropTarget(.before(fav.id))
		precondition(sidebar.dragPreviewController.currentStyle == .favoriteTile,
		             "re-entering Favorites must cleanly morph dragged Favorite back to favoriteTile")
		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)
	}

	static func testSpringLoadedSpaceSwitcherDragAndCrossSpaceCancel() {
		let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let spaceA = SpaceRecord(profileID: profileA.id, name: "Alpha", iconName: "sparkles", theme: .default, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profileB.id, name: "Beta", iconName: "flame", theme: .sunset, sortOrder: 1)

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha Tab", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta Tab", urlString: "https://b.example/", isLive: true, section: .today)
		let recordA = SidebarItemRecord(
			id: tabA.id,
			profileID: profileA.id,
			spaceID: spaceA.id,
			section: .today,
			kind: .tab,
			title: "Alpha Tab",
			currentURL: "https://a.example/",
			sortOrder: 0
		)
		let recordB = SidebarItemRecord(
			id: tabB.id,
			profileID: profileB.id,
			spaceID: spaceB.id,
			section: .today,
			kind: .tab,
			title: "Beta Tab",
			currentURL: "https://b.example/",
			sortOrder: 0
		)

		let spacesForA = [
			SidebarSpaceItem(id: spaceA.id, profileID: profileA.id, profileName: profileA.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: true),
			SidebarSpaceItem(id: spaceB.id, profileID: profileB.id, profileName: profileB.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: false)
		]
		let spacesForB = [
			SidebarSpaceItem(id: spaceA.id, profileID: profileA.id, profileName: profileA.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: false),
			SidebarSpaceItem(id: spaceB.id, profileID: profileB.id, profileName: profileB.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: true)
		]

		let snapshotA = SidebarSnapshot(
			activeItemID: tabA.id,
			hasActiveLiveTab: true,
			activeSpace: spaceA,
			activeProfile: profileA,
			spaces: spacesForA,
			profiles: [profileA, profileB],
			activeSpaceID: spaceA.id,
			activeTheme: spaceA.theme,
			todayNodes: [tabA],
			workspaceItems: [recordA, recordB],
			animated: false
		)
		let snapshotB = SidebarSnapshot(
			activeItemID: tabB.id,
			hasActiveLiveTab: true,
			activeSpace: spaceB,
			activeProfile: profileB,
			spaces: spacesForB,
			profiles: [profileA, profileB],
			activeSpaceID: spaceB.id,
			activeTheme: spaceB.theme,
			todayNodes: [tabB],
			workspaceItems: [recordA, recordB],
			animated: false
		)

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		let spy = DragAndMiddleClickDelegateSpy()
		sidebar.actionDelegate = spy
		sidebar.model.spaceSpringLoadDelay = 0.03
		sidebar.model.spaceSwitcherExitGraceDelay = 0.0
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		sidebar.update(snapshotA)

		// Begin drag off-center so we can verify proportional grab offset scaling over Space Switcher.
		let sourceFrame = NSRect(x: 10, y: 400, width: 220, height: 36)
		let grabPoint = NSPoint(x: 160, y: 418) // +40pt right of midX (120) -> initial dx = -40
		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: sourceFrame,
			grabPointInWindow: grabPoint,
			currentCursorInScreen: NSPoint(x: -3800, y: -3700)
		)
		precondition(token != nil && sidebar.model.hasActiveDrag)
		precondition(sidebar.dragPreviewController.cardOffsetInPanel == .zero,
		             "DragPreviewCardView must stay centered at .zero inside the NSPanel")
		let standardOffset = sidebar.dragPreviewController.currentGrabOffsetInScreen
		precondition(abs(standardOffset.width - (-40)) < 0.5,
		             "standard drag grab offset must preserve grab point with zero teleport (got \(standardOffset))")

		// Hover over Space B button in the Space Switcher footer -> shrinks to compactDropZone with scaled grab offset.
		sidebar.model.spaceSwitcherFooterDragChanged(active: true)
		sidebar.model.spaceSwitcherButtonDragEntered(spaceID: spaceB.id)
		precondition(sidebar.model.isDraggingOverSpaceSwitcher)
		precondition(sidebar.model.springLoadHoveredSpaceID == spaceB.id)
		precondition(sidebar.dragPreviewController.currentScaleContext == .compactDropZone)
		let compactScale = DragPreviewPanelController.resolvedScale(for: .compactDropZone, isLifted: true)
		let compactOffset = sidebar.dragPreviewController.targetGrabOffsetInScreen
		precondition(abs(compactOffset.width - (standardOffset.width * compactScale)) < 0.5,
		             "Space Switcher shrink must scale screen-space grab offset proportionally (expected \(standardOffset.width * compactScale), got \(compactOffset.width))")

		// Wait for spring-load dwell timer to fire in common RunLoop mode.
		let deadline = Date(timeIntervalSinceNow: 0.35)
		while spy.selectedSpaces.isEmpty && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(spy.selectedSpaces == [spaceB.id],
		             "hovering inactive Space button during drag must spring-load switch to that Space")
		precondition(sidebar.model.hasActiveDrag && sidebar.model.draggedItemID == tabA.id,
		             "spring-load selectSpace must keep drag session alive")

		// Simulate Space B snapshot arriving (tabA is only in workspaceItems, not Space B's todayNodes).
		sidebar.update(snapshotB)
		precondition(sidebar.model.hasActiveDrag && sidebar.model.draggedItemID == tabA.id,
		             "cross-space/cross-profile snapshot update must keep drag session alive via workspaceItems")
		precondition(!sidebar.model.isDraggedSourceVisibleInActiveSpace,
		             "source space is no longer active after spring-loading Space B")

		// Moving up into Space B's sidebar restores standard scale and validates drop targets.
		sidebar.model.spaceSwitcherButtonDragExited(spaceID: spaceB.id)
		sidebar.model.spaceSwitcherFooterDragChanged(active: false)
		precondition(!sidebar.model.isDraggingOverSpaceSwitcher)
		precondition(sidebar.model.canDrop(tabA.id, at: .before(tabB.id)),
		             "dragged item from Space A must be eligible to drop before Space B's tab")
		precondition(sidebar.model.canDrop(tabA.id, at: .spaceHeader))
		precondition(sidebar.model.canDrop(tabA.id, at: .endOfSection(.today, parentFolderID: nil)))

		sidebar.model.setDropTarget(.before(tabB.id))
		precondition(sidebar.dragPreviewController.currentScaleContext == .standard,
		             "moving back over destination sidebar must restore standard scale")

		// Cancel drag while in Space B (source Space A is inactive) -> fades in place without gliding back.
		let cursorBeforeCancel = NSPoint(x: -3860, y: -3520)
		sidebar.dragPreviewController.updateCursorPosition(cursorBeforeCancel)
		let frameBeforeCancel = sidebar.dragPreviewController.panelFrameInScreen
		sidebar.completeNativeDragSession(committed: false, hideImmediately: false)
		precondition(!sidebar.model.hasActiveDrag)
		let frameAfterCancel = sidebar.dragPreviewController.panelFrameInScreen
		precondition(
			abs(frameAfterCancel.origin.x - frameBeforeCancel.origin.x) < 1.0
				&& abs(frameAfterCancel.origin.y - frameBeforeCancel.origin.y) < 1.0,
			"cancelling a drag when source Space is inactive must fade cleanly in place"
		)

		// Direct drop onto Space B button delegates sidebarMoveItem(..., toSpace: spaceB.id, ...).
		sidebar.update(snapshotA)
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: sourceFrame,
			grabPointInWindow: grabPoint,
			currentCursorInScreen: NSPoint(x: -3800, y: -3700)
		)
		precondition(sidebar.model.performInProcessDrop(target: .spaceSwitcher(spaceB.id)))
		precondition(spy.movedToSpace.count == 1
			&& spy.movedToSpace[0].item == tabA.id
			&& spy.movedToSpace[0].spaceID == spaceB.id
			&& spy.movedToSpace[0].section == .today)
		sidebar.completeNativeDragSession(committed: true, hideImmediately: true)
	}

	static func testDirectionalSpaceSwitchSlideAndProfileFavoritesStationary() {
		let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let space0 = SpaceRecord(profileID: profileA.id, name: "S0", iconName: "sparkles", theme: .default, sortOrder: 0)
		let space1 = SpaceRecord(profileID: profileA.id, name: "S1", iconName: "leaf", theme: .forest, sortOrder: 1)
		let space2 = SpaceRecord(profileID: profileB.id, name: "S2", iconName: "flame", theme: .sunset, sortOrder: 2)

		func makeSpaces(activeID: UUID) -> [SidebarSpaceItem] {
			[
				SidebarSpaceItem(id: space0.id, profileID: profileA.id, profileName: profileA.name, name: space0.name, iconName: space0.iconName, theme: space0.theme, isActive: activeID == space0.id),
				SidebarSpaceItem(id: space1.id, profileID: profileA.id, profileName: profileA.name, name: space1.name, iconName: space1.iconName, theme: space1.theme, isActive: activeID == space1.id),
				SidebarSpaceItem(id: space2.id, profileID: profileB.id, profileName: profileB.name, name: space2.name, iconName: space2.iconName, theme: space2.theme, isActive: activeID == space2.id)
			]
		}

		let model = SidebarViewModel()
		model.spaceSlideDuration = 0.05

		model.update(SidebarSnapshot(
			activeSpace: space0,
			activeProfile: profileA,
			spaces: makeSpaces(activeID: space0.id),
			profiles: [profileA, profileB],
			activeSpaceID: space0.id,
			activeTheme: space0.theme,
			animated: true
		))
		precondition(model.spaceSlideDirection == .none && model.activeSpaceSlide == nil)

		// Same-profile forward switch (space0 -> space1): forward slide, Favorites stay stationary (profileChanged == false).
		model.update(SidebarSnapshot(
			activeSpace: space1,
			activeProfile: profileA,
			spaces: makeSpaces(activeID: space1.id),
			profiles: [profileA, profileB],
			activeSpaceID: space1.id,
			activeTheme: space1.theme,
			animated: true
		))
		precondition(model.spaceSlideDirection == .forward)
		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			precondition(model.activeSpaceSlide != nil && model.activeSpaceSlide?.direction == .forward)
			precondition(model.activeSpaceSlide?.profileChanged == false,
			             "same-profile Space switch must keep Favorites stationary (profileChanged == false)")
			precondition(model.activeSpaceSlide?.outgoingModel.snapshot.activeSpaceID == space0.id)
		}

		// Same-profile backward switch (space1 -> space0): backward slide, Favorites stay stationary.
		model.update(SidebarSnapshot(
			activeSpace: space0,
			activeProfile: profileA,
			spaces: makeSpaces(activeID: space0.id),
			profiles: [profileA, profileB],
			activeSpaceID: space0.id,
			activeTheme: space0.theme,
			animated: true
		))
		precondition(model.spaceSlideDirection == .backward)
		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			precondition(model.activeSpaceSlide?.direction == .backward)
			precondition(model.activeSpaceSlide?.profileChanged == false)
		}

		// Cross-profile forward switch (space0 Profile A -> space2 Profile B): Favorites slide with Space body.
		model.update(SidebarSnapshot(
			activeSpace: space2,
			activeProfile: profileB,
			spaces: makeSpaces(activeID: space2.id),
			profiles: [profileA, profileB],
			activeSpaceID: space2.id,
			activeTheme: space2.theme,
			animated: true
		))
		precondition(model.spaceSlideDirection == .forward)
		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			precondition(model.activeSpaceSlide?.direction == .forward)
			precondition(model.activeSpaceSlide?.profileChanged == true,
			             "cross-profile Space switch must transition Favorites grid with Space content")
		}

		// Verify directional slide offsets geometry.
		let forwardStart = SidebarSpaceSlideViewport.slideOffsets(direction: .forward, width: 240, progress: 0)
		let forwardEnd = SidebarSpaceSlideViewport.slideOffsets(direction: .forward, width: 240, progress: 1)
		precondition(forwardStart.outgoing == 0 && forwardStart.incoming == 240)
		precondition(forwardEnd.outgoing == -240 && forwardEnd.incoming == 0)

		let backwardStart = SidebarSpaceSlideViewport.slideOffsets(direction: .backward, width: 240, progress: 0)
		let backwardEnd = SidebarSpaceSlideViewport.slideOffsets(direction: .backward, width: 240, progress: 1)
		precondition(backwardStart.outgoing == 0 && backwardStart.incoming == -240)
		precondition(backwardEnd.outgoing == 240 && backwardEnd.incoming == 0)
	}

	private static func findLiveTargetView(for itemID: UUID, in view: NSView) -> SidebarMiddleClickTargetView? {
		if let target = view as? SidebarMiddleClickTargetView,
		   target.itemID == itemID,
		   target.isLiveSidebarItem {
			return target
		}
		for subview in view.subviews {
			if let found = findLiveTargetView(for: itemID, in: subview) {
				return found
			}
		}
		return nil
	}

	private static func hostedScreenFrame(for itemID: UUID, in sidebar: SidebarContainerView, window: NSWindow) -> NSRect? {
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		guard let target = findLiveTargetView(for: itemID, in: sidebar) else { return nil }
		let inWindow = target.convert(target.bounds, to: nil)
		return window.convertToScreen(inWindow)
	}

	private static func waitUntil(timeout: TimeInterval = 0.8, condition: () -> Bool) -> Bool {
		let deadline = Date(timeIntervalSinceNow: timeout)
		while !condition() && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
		}
		return condition()
	}

	private static func assertRectsClose(
		_ lhs: NSRect,
		_ rhs: NSRect,
		tolerance: CGFloat = 1.5,
		_ message: String
	) {
		precondition(
			abs(lhs.minX - rhs.minX) <= tolerance
				&& abs(lhs.minY - rhs.minY) <= tolerance
				&& abs(lhs.width - rhs.width) <= tolerance
				&& abs(lhs.height - rhs.height) <= tolerance,
			"\(message) (resolved=\(lhs), actual=\(rhs))"
		)
	}

	private final class LiveDropMutationDelegate: SidebarActionDelegate {
		var onMoveAfter: ((UUID, UUID) -> Void)?
		var onMoveBefore: ((UUID, UUID?) -> Void)?
		var onMoveIntoFolder: ((UUID, UUID) -> Void)?
		var onMoveToSection: ((UUID, SidebarSection, UUID?, Int?) -> Void)?
		var onAddToSplit: ((UUID, UUID, Int?) -> Void)?
		var onMoveToSpace: ((UUID, UUID, SidebarSection, UUID?) -> Void)?

		func sidebarPerform(_ command: BrowserCommand) {}
		func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {
			onMoveAfter?(itemID, siblingID)
		}
		func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
			onMoveBefore?(itemID, nextItemID)
		}
		func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID) {
			onMoveIntoFolder?(itemID, folderID)
		}
		func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
			onMoveToSection?(itemID, section, parentFolderID, index)
		}
		func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
			onAddToSplit?(itemID, targetItemID, slotIndex)
		}
		func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {
			onMoveToSpace?(itemID, spaceID, section, parentFolderID)
		}
	}

	static func testImmediateDropCommitLandingIdempotentEndedAtAndSeamlessHandoff() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		sidebar.dragPreviewController.landingDuration = 0.08
		sidebar.dragPreviewController.absorbDuration = 0.06
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		let tabC = SidebarTreeNode(id: UUID(), kind: .tab, title: "Gamma", urlString: "https://c.example/", isLive: true, section: .today)

		let delegate = LiveDropMutationDelegate()
		delegate.onMoveAfter = { movedID, siblingID in
			precondition(movedID == tabA.id && siblingID == tabC.id)
			sidebar.update(makeSnapshot(today: [tabB, tabC, tabA]))
		}
		sidebar.actionDelegate = delegate
		sidebar.update(makeSnapshot(today: [tabA, tabB, tabC]))

		guard let initialFrameA = hostedScreenFrame(for: tabA.id, in: sidebar, window: window) else {
			preconditionFailure("tabA must host a live SidebarMiddleClickTargetView")
		}
		let sourceInWindow = window.convertFromScreen(initialFrameA)
		let grabInWindow = NSPoint(x: sourceInWindow.midX + 24, y: sourceInWindow.midY)
		let releaseCursor = NSPoint(x: initialFrameA.midX + 40, y: initialFrameA.midY - 90)

		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: sourceInWindow,
			grabPointInWindow: grabInWindow,
			currentCursorInScreen: releaseCursor
		)
		precondition(token != nil && sidebar.dragPreviewController.isVisible)

		// Commit drop directly (before AppKit ever delivers draggingSession(_:endedAt:)).
		precondition(sidebar.model.performInProcessDrop(target: .after(tabC.id)))

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		precondition(!sidebar.dragPreviewController.isVisible,
		             "active drag tracking must stop immediately on drop commit")
		guard let landedTarget = sidebar.dragPreviewController.activeLandingTarget else {
			preconditionFailure("drop commit must immediately resolve and start landing target")
		}
		precondition(
			landedTarget.mode == .landOnItem(
				itemID: tabA.id,
				style: .tabPill,
				cornerRadius: SidebarAppearance.rowRadius,
				depth: 0
			),
			"Today reorder drop must land directly onto the moved tab row pill (got \(landedTarget.mode))"
		)

		guard let actualMovedFrameA = hostedScreenFrame(for: tabA.id, in: sidebar, window: window) else {
			preconditionFailure("moved tabA must remain hosted at its new index")
		}
		assertRectsClose(
			landedTarget.frameInScreen,
			actualMovedFrameA,
			tolerance: 1.5,
			"resolved Today reorder landing frame must match the real moved row frame"
		)

		if !reduceMotion {
			precondition(sidebar.dragPreviewController.isLanding,
			             "landing flight must begin immediately on drop commit without waiting for endedAt")
			precondition(sidebar.dragPreviewController.isPanelOrderedFront,
			             "floating preview panel must stay visible while flying to the destination")
			precondition(sidebar.model.landingHiddenItemID == tabA.id,
			             "real landed item must be hidden during flight to prevent double-render")
			precondition(abs(sidebar.dragPreviewController.currentCardScale - 1.0) < 0.001,
			             "landing preview must settle to exact 1.0 scale")
			let targetPanelFrame = sidebar.dragPreviewController.landingTargetPanelFrameInScreen
			precondition(sidebar.dragPreviewController.cardOffsetInPanel == .zero,
			             "landing card must remain centered at .zero inside the panel")
			precondition(
				abs(targetPanelFrame.midX - landedTarget.frameInScreen.midX) <= 1.0
					&& abs(targetPanelFrame.midY - landedTarget.frameInScreen.midY) <= 1.0,
				"panel target center must align directly over destination row center"
			)

			// AppKit's delayed draggingSession(_:endedAt:) must be completely idempotent.
			sidebar.completeNativeDragSession(committed: true)
			precondition(sidebar.dragPreviewController.isLanding,
			             "late endedAt callback must not cancel or reset an already-started landing flight")
			precondition(sidebar.model.landingHiddenItemID == tabA.id,
			             "late endedAt callback must preserve landed-item hiding until arrival")

			let finished = waitUntil(timeout: 0.6) { !sidebar.dragPreviewController.isLanding }
			precondition(finished, "landing flight must complete promptly")
		}

		precondition(sidebar.model.landingHiddenItemID == nil,
		             "real landed item must be revealed immediately upon arrival")
		precondition(!sidebar.dragPreviewController.isPanelOrderedFront,
		             "floating preview panel must order out cleanly upon arrival")

		// Rapid interruption safety: starting a new drag mid-landing must immediately clear previous hidden item.
		sidebar.dragPreviewController.landingDuration = 0.25
		delegate.onMoveAfter = { _, _ in
			sidebar.update(makeSnapshot(today: [tabB, tabA, tabC]))
		}
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: sourceInWindow,
			grabPointInWindow: grabInWindow,
			currentCursorInScreen: releaseCursor
		)
		precondition(sidebar.model.performInProcessDrop(target: .after(tabB.id)))
		if !reduceMotion {
			precondition(sidebar.model.landingHiddenItemID == tabA.id)
		}
		let nextToken = sidebar.beginProgrammaticNativeDrag(
			itemID: tabB.id,
			sourceFrameInWindow: sourceInWindow,
			grabPointInWindow: grabInWindow,
			currentCursorInScreen: releaseCursor
		)
		precondition(nextToken != nil)
		precondition(sidebar.model.landingHiddenItemID == nil,
		             "starting a new drag while a prior landing is in flight must immediately reveal the previous landed item")
		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)
	}

	static func testDropTargetFrameResolutionAcrossFavoritesRowFolderSpaceHeaderAndSplit() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 360, height: 680),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 680))
		sidebar.dragPreviewController.landingDuration = 0.04
		sidebar.dragPreviewController.absorbDuration = 0.04
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let space = makeSpace()
		func snapshot(
			favorites: [SidebarFavoriteItem] = [],
			pinned: [SidebarTreeNode] = [],
			today: [SidebarTreeNode] = [],
			isPinnedCollapsed: Bool = false
		) -> SidebarSnapshot {
			SidebarSnapshot(
				activeItemID: today.first?.id ?? pinned.first?.id ?? favorites.first?.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeSpaceID: space.id,
				favorites: favorites,
				pinnedNodes: pinned,
				todayNodes: today,
				isPinnedSectionCollapsed: isPinnedCollapsed,
				animated: false
			)
		}

		let tab1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, section: .today)
		let tab2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Code", urlString: "https://code.example/", isLive: true, section: .today)

		// 1. Empty Favorites -> 1-column Favorite tile landing matches exact full-width hosted tile.
		let fav1 = SidebarFavoriteItem(id: tab1.id, title: tab1.title, urlString: "https://docs.example/", isLive: true)
		sidebar.update(snapshot(favorites: [fav1], today: [tab2]))
		guard let hostedFav1 = hostedScreenFrame(for: fav1.id, in: sidebar, window: window) else {
			preconditionFailure("1-col favorite tile must host a live target view")
		}
		guard let resolvedFav1 = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: fav1.id, kind: .sidebar(.endOfSection(.favorite, parentFolderID: nil)))
		) else {
			preconditionFailure("1-col favorite drop must resolve a landing target")
		}
		precondition(resolvedFav1.mode == .landOnItem(itemID: fav1.id, style: .favoriteTile, cornerRadius: SidebarAppearance.favoriteTileRadius, depth: 0))
		assertRectsClose(resolvedFav1.frameInScreen, hostedFav1, tolerance: 1.5, "1-col Favorite landing rect must match hosted tile")

		// 2. Multi-column Favorites (2 and 3 columns, multi-row) all resolve exact tile rects.
		let fav2 = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let fav3 = SidebarFavoriteItem(id: UUID(), title: "Chat", urlString: "https://chat.example/", isLive: true)
		let fav4 = SidebarFavoriteItem(id: UUID(), title: "Cal", urlString: "https://cal.example/", isLive: true)
		let fav5 = SidebarFavoriteItem(id: UUID(), title: "Git", urlString: "https://git.example/", isLive: true)
		let fav6 = SidebarFavoriteItem(id: UUID(), title: "Notes", urlString: "https://notes.example/", isLive: true)
		let fav7 = SidebarFavoriteItem(id: UUID(), title: "Drive", urlString: "https://drive.example/", isLive: true)
		let sevenFavs = [fav1, fav2, fav3, fav4, fav5, fav6, fav7]

		for favList in [[fav1, fav2], [fav1, fav2, fav3], sevenFavs] {
			sidebar.update(snapshot(favorites: favList, today: [tab2]))
			let checkItem = favList.last!
			guard let hostedRect = hostedScreenFrame(for: checkItem.id, in: sidebar, window: window) else {
				preconditionFailure("favorite tile must be hosted for count=\(favList.count)")
			}
			guard let resolved = sidebar.resolveLandingTarget(
				for: SidebarCommittedDropEvent(itemID: checkItem.id, kind: .sidebar(.endOfSection(.favorite, parentFolderID: nil)))
			) else {
				preconditionFailure("favorite drop must resolve for count=\(favList.count)")
			}
			precondition(resolved.mode == .landOnItem(itemID: checkItem.id, style: .favoriteTile, cornerRadius: SidebarAppearance.favoriteTileRadius, depth: 0))
			assertRectsClose(resolved.frameInScreen, hostedRect, tolerance: 1.5, "Favorite count=\(favList.count) landing rect must match hosted tile")
		}

		// 3. Expanded Folder child landing vs Collapsed Folder absorb-into-anchor landing.
		let childTab = SidebarTreeNode(id: tab1.id, kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, depth: 1, section: .pinned)
		let expandedFolder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Work", isCollapsed: false, depth: 0, section: .pinned, children: [childTab])
		sidebar.update(snapshot(favorites: [fav2, fav3], pinned: [expandedFolder], today: [tab2]))
		guard let hostedChild = hostedScreenFrame(for: childTab.id, in: sidebar, window: window) else {
			preconditionFailure("expanded folder child row must be hosted")
		}
		guard let resolvedExpanded = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: childTab.id, kind: .sidebar(.intoFolder(expandedFolder.id)))
		) else {
			preconditionFailure("drop into expanded folder must resolve landed child row")
		}
		precondition(
			resolvedExpanded.mode == .landOnItem(itemID: childTab.id, style: .tabPill, cornerRadius: SidebarAppearance.rowRadius, depth: 1),
			"expanded folder drop must land on nested child row with depth=1 (got \(resolvedExpanded.mode))"
		)
		assertRectsClose(resolvedExpanded.frameInScreen, hostedChild, tolerance: 1.5, "expanded folder child landing rect must match hosted row")

		let collapsedFolder = SidebarTreeNode(id: expandedFolder.id, kind: .folder, title: "Work", isCollapsed: true, depth: 0, section: .pinned, children: [childTab])
		sidebar.update(snapshot(favorites: [fav2, fav3], pinned: [collapsedFolder], today: [tab2]))
		guard let hostedCollapsedFolder = hostedScreenFrame(for: collapsedFolder.id, in: sidebar, window: window) else {
			preconditionFailure("collapsed folder row must be hosted")
		}
		guard let resolvedCollapsed = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: childTab.id, kind: .sidebar(.intoFolder(collapsedFolder.id)))
		) else {
			preconditionFailure("drop into collapsed folder must resolve folder row anchor")
		}
		if case .absorbIntoAnchor(let style, _, let scale) = resolvedCollapsed.mode {
			precondition(style == .tabPill && scale < 0.75)
		} else {
			preconditionFailure("drop into collapsed folder must absorb into folder anchor instead of hiding folder row")
		}
		assertRectsClose(resolvedCollapsed.frameInScreen, hostedCollapsedFolder, tolerance: 1.5, "collapsed folder anchor rect must match hosted folder row")

		// 4. Pinning via Space Header: lands on first pinned row when expanded, absorbs into Space header when collapsed.
		let pinnedTab = SidebarTreeNode(id: tab1.id, kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, depth: 0, section: .pinned)
		sidebar.update(snapshot(favorites: [fav2], pinned: [pinnedTab], today: [tab2], isPinnedCollapsed: false))
		guard let hostedPinned = hostedScreenFrame(for: pinnedTab.id, in: sidebar, window: window) else {
			preconditionFailure("pinned tab must be hosted when pinned section is expanded")
		}
		guard let resolvedSpaceHeaderExpanded = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: pinnedTab.id, kind: .sidebar(.spaceHeader))
		) else {
			preconditionFailure("Space header pin drop must resolve first pinned row")
		}
		precondition(resolvedSpaceHeaderExpanded.mode == .landOnItem(itemID: pinnedTab.id, style: .tabPill, cornerRadius: SidebarAppearance.rowRadius, depth: 0))
		assertRectsClose(resolvedSpaceHeaderExpanded.frameInScreen, hostedPinned, tolerance: 1.5, "Space header drop must land on exact first pinned row")

		sidebar.update(snapshot(favorites: [fav2], pinned: [pinnedTab], today: [tab2], isPinnedCollapsed: true))
		_ = hostedScreenFrame(for: tab2.id, in: sidebar, window: window)
		guard let resolvedSpaceHeaderCollapsed = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: pinnedTab.id, kind: .sidebar(.spaceHeader))
		) else {
			preconditionFailure("collapsed Space header pin drop must resolve Space header anchor")
		}
		if case .absorbIntoAnchor = resolvedSpaceHeaderCollapsed.mode {
			precondition(abs(resolvedSpaceHeaderCollapsed.frameInScreen.height - SidebarSpaceHeaderView.rowHeight) <= 1.5)
		} else {
			preconditionFailure("collapsed Space header pin drop must absorb into Space header")
		}

		// 5. Split segment landing in Sidebar matches exact split segment pill rect.
		let splitGroupID = UUID()
		let splitLeft = SidebarTreeNode(id: tab2.id, kind: .tab, title: "Code", urlString: "https://code.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitRight = SidebarTreeNode(id: tab1.id, kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 1)
		sidebar.update(snapshot(favorites: [fav2], today: [splitLeft, splitRight]))
		guard let hostedSplitRight = hostedScreenFrame(for: splitRight.id, in: sidebar, window: window) else {
			preconditionFailure("split segment must host a live target view")
		}
		guard let resolvedSplit = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: splitRight.id, kind: .sidebar(.splitWith(splitLeft.id)))
		) else {
			preconditionFailure("split drop must resolve exact split segment landing target")
		}
		precondition(
			resolvedSplit.mode == .landOnItem(
				itemID: splitRight.id,
				style: .splitHalf,
				cornerRadius: max(6, SidebarAppearance.rowRadius - 2),
				depth: 0
			),
			"split drop must morph to .splitHalf with split segment radius (got \(resolvedSplit.mode))"
		)
		assertRectsClose(resolvedSplit.frameInScreen, hostedSplitRight, tolerance: 1.5, "split segment landing rect must match hosted split pill")
	}

	static func testStageSplitDropAndCrossSpaceSwitcherAndOffscreenDropLanding() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		sidebar.dragPreviewController.landingDuration = 0.06
		sidebar.dragPreviewController.absorbDuration = 0.06
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Work", iconName: "sparkles", theme: .default, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Play", iconName: "flame", theme: .sunset, sortOrder: 1)
		let spaceItems = [
			SidebarSpaceItem(id: spaceA.id, profileID: profile.id, profileName: profile.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: true),
			SidebarSpaceItem(id: spaceB.id, profileID: profile.id, profileName: profile.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: false)
		]

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		let splitGroupID = UUID()
		let splitA = SidebarTreeNode(id: tabA.id, kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitB = SidebarTreeNode(id: tabB.id, kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 1)

		func makeSpaceSnapshot(pinned: [SidebarTreeNode] = [], today: [SidebarTreeNode]) -> SidebarSnapshot {
			SidebarSnapshot(
				activeItemID: today.first?.id ?? pinned.first?.id,
				hasActiveLiveTab: true,
				activeSpace: spaceA,
				activeProfile: profile,
				spaces: spaceItems,
				profiles: [profile],
				activeSpaceID: spaceA.id,
				pinnedNodes: pinned,
				todayNodes: today,
				animated: false
			)
		}

		// 1. Stage split drop with visible sidebar -> lands directly onto sidebar split segment pill.
		sidebar.update(makeSpaceSnapshot(today: [tabA, tabB]))
		guard let frameA = hostedScreenFrame(for: tabA.id, in: sidebar, window: window) else {
			preconditionFailure("tabA must be hosted")
		}
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: window.convertFromScreen(frameA),
			grabPointInWindow: NSPoint(x: 100, y: 400),
			currentCursorInScreen: NSPoint(x: -3600, y: -3700)
		)
		let stageFallback = NSRect(x: -3700, y: -3950, width: 320, height: 560)
		sidebar.prepareForCommittedDrop(itemID: tabA.id)
		sidebar.update(makeSpaceSnapshot(today: [splitA, splitB]))
		sidebar.model.markDragCommittedInCurrentSession(
			itemID: tabA.id,
			stageFallbackScreenRect: stageFallback
		)
		guard let hostedSplitA = hostedScreenFrame(for: splitA.id, in: sidebar, window: window) else {
			preconditionFailure("splitA must be hosted")
		}
		guard let stageResolved = sidebar.dragPreviewController.activeLandingTarget else {
			preconditionFailure("stage split drop must immediately start landing")
		}
		precondition(
			stageResolved.mode == .landOnItem(
				itemID: splitA.id,
				style: .splitHalf,
				cornerRadius: max(6, SidebarAppearance.rowRadius - 2),
				depth: 0
			)
		)
		assertRectsClose(stageResolved.frameInScreen, hostedSplitA, tolerance: 1.5, "visible-sidebar stage split drop must land onto exact sidebar split segment")
		sidebar.completeNativeDragSession(committed: true, hideImmediately: true)

		// 2. Stage split drop while sidebar is hidden -> absorbs cleanly at stage highlight center (not stretched).
		var hiddenState = SidebarPresentation()
		hiddenState.togglePinned() // explicitlyHidden = true, visible = false
		sidebar.apply(hiddenState, animated: false)
		guard let hiddenStageResolved = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: splitA.id, kind: .stageSplit(fallbackScreenRect: stageFallback))
		) else {
			preconditionFailure("hidden-sidebar stage split drop must resolve stage fallback target")
		}
		if case .absorbIntoAnchor(let style, _, _) = hiddenStageResolved.mode {
			precondition(style == .splitHalf)
			precondition(abs(hiddenStageResolved.frameInScreen.midX - stageFallback.midX) <= 1.5)
			precondition(abs(hiddenStageResolved.frameInScreen.midY - stageFallback.midY) <= 1.5)
			precondition(hiddenStageResolved.frameInScreen.width <= 160,
			             "stage split fallback must stay compact pill-sized rather than stretching across stage")
		} else {
			preconditionFailure("hidden-sidebar stage split drop must absorb into stage pane center")
		}
		var pinnedState = SidebarPresentation()
		pinnedState.pinned = true
		sidebar.apply(pinnedState, animated: false)

		// 3. Cross-space drop onto Space Switcher icon -> absorbs cleanly into Space B button frame.
		sidebar.update(makeSpaceSnapshot(today: [tabA, tabB]))
		_ = hostedScreenFrame(for: tabA.id, in: sidebar, window: window)
		precondition(sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceB.id] != nil,
		             "Space Switcher buttons must report their sidebar-root frames for drop landing")
		guard let expectedSpaceBScreenRect = sidebar.screenRect(
			fromSidebarRootRect: sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceB.id]!
		) else {
			preconditionFailure("Space B button rect must convert cleanly to screen coordinates")
		}
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: window.convertFromScreen(frameA),
			grabPointInWindow: NSPoint(x: 100, y: 400),
			currentCursorInScreen: NSPoint(x: expectedSpaceBScreenRect.midX, y: expectedSpaceBScreenRect.midY + 24)
		)
		precondition(sidebar.model.performInProcessDrop(target: .spaceSwitcher(spaceB.id)))
		guard let switcherLanding = sidebar.dragPreviewController.activeLandingTarget else {
			preconditionFailure("Space Switcher drop must immediately trigger landing into Space button")
		}
		if case .absorbIntoAnchor(_, _, let scale) = switcherLanding.mode {
			precondition(scale <= 0.40, "Space Switcher absorb scale must shrink cleanly into 24x24 icon (got \(scale))")
		} else {
			preconditionFailure("cross-space Space Switcher drop must absorb into the Space icon")
		}
		assertRectsClose(switcherLanding.frameInScreen, expectedSpaceBScreenRect, tolerance: 1.5, "Space Switcher landing must target exact Space B button frame")
		precondition(sidebar.model.landingHiddenItemID == nil,
		             "Space Switcher absorb landing must not hide any sidebar item")
		sidebar.completeNativeDragSession(committed: true, hideImmediately: true)

		// 4. Scrolled off-screen drop clamps cleanly inside sidebar viewport instead of flying off-window.
		let manyPinned = (0..<18).map { idx in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Pin \(idx)", urlString: "https://p\(idx).example/", isLive: false, section: .pinned)
		}
		sidebar.update(makeSpaceSnapshot(pinned: manyPinned, today: [tabA]))
		sidebar.model.updateTabListScrollOffset(-600) // scrolled down 600pt so Pin 0 is above viewport
		guard let offscreenResolved = sidebar.resolveLandingTarget(
			for: SidebarCommittedDropEvent(itemID: manyPinned[0].id, kind: .sidebar(.before(manyPinned[1].id)))
		) else {
			preconditionFailure("off-screen landed item must still resolve a clean viewport-clamped landing target")
		}
		if case .absorbIntoAnchor = offscreenResolved.mode {
			let sidebarScreen = window.convertToScreen(sidebar.convert(sidebar.bounds, to: nil))
			precondition(sidebarScreen.contains(NSPoint(x: offscreenResolved.frameInScreen.midX, y: offscreenResolved.frameInScreen.midY)),
			             "off-screen landing target must remain inside visible sidebar bounds")
		} else {
			preconditionFailure("scrolled off-screen item must absorb at nearest viewport edge")
		}
	}

	static func testCanceledDragVisibleSnapBackVsOffSpaceDissolve() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		sidebar.dragPreviewController.landingDuration = 0.06
		sidebar.dragPreviewController.absorbDuration = 0.06
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		sidebar.update(makeSnapshot(today: [tabA, tabB]))

		guard let actualFrameA = hostedScreenFrame(for: tabA.id, in: sidebar, window: window) else {
			preconditionFailure("tabA must be hosted")
		}
		let sourceInWindow = window.convertFromScreen(actualFrameA)
		let movedCursor = NSPoint(x: actualFrameA.midX + 120, y: actualFrameA.midY - 80)

		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: sourceInWindow,
			grabPointInWindow: NSPoint(x: sourceInWindow.midX, y: sourceInWindow.midY),
			currentCursorInScreen: movedCursor
		)
		precondition(sidebar.dragPreviewController.isVisible)

		// Cancel while source is visible in active Space -> immediate snap-back onto exact source frame.
		sidebar.completeNativeDragSession(committed: false)
		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		guard let snapBack = sidebar.dragPreviewController.activeLandingTarget else {
			preconditionFailure("canceling a drag with visible source must snap back directly onto the source item")
		}
		precondition(
			snapBack.mode == .landOnItem(
				itemID: tabA.id,
				style: .tabPill,
				cornerRadius: SidebarAppearance.rowRadius,
				depth: 0
			)
		)
		assertRectsClose(snapBack.frameInScreen, actualFrameA, tolerance: 1.5, "cancel snap-back must target exact source row frame")

		if !reduceMotion {
			precondition(sidebar.dragPreviewController.isLanding)
			precondition(sidebar.model.landingHiddenItemID == tabA.id,
			             "cancel snap-back must hide source ghost during flight for zero double-render")
			let done = waitUntil(timeout: 0.6) { !sidebar.dragPreviewController.isLanding }
			precondition(done, "cancel snap-back must complete promptly")
		}
		precondition(sidebar.model.landingHiddenItemID == nil,
		             "cancel snap-back arrival must reveal source item cleanly")
		precondition(!sidebar.dragPreviewController.isPanelOrderedFront)
	}

	static func testSpaceSwitchFrozenSnapshotScrollPreservationRapidInterruptAndFallbackClear() {
		let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let space0 = SpaceRecord(profileID: profileA.id, name: "S0", iconName: "sparkles", theme: .default, sortOrder: 0)
		let space1 = SpaceRecord(profileID: profileA.id, name: "S1", iconName: "leaf", theme: .forest, sortOrder: 1)
		let space2 = SpaceRecord(profileID: profileA.id, name: "S2", iconName: "flame", theme: .sunset, sortOrder: 2)

		func makeSpaces(activeID: UUID) -> [SidebarSpaceItem] {
			[
				SidebarSpaceItem(id: space0.id, profileID: profileA.id, profileName: profileA.name, name: space0.name, iconName: space0.iconName, theme: space0.theme, isActive: activeID == space0.id),
				SidebarSpaceItem(id: space1.id, profileID: profileA.id, profileName: profileA.name, name: space1.name, iconName: space1.iconName, theme: space1.theme, isActive: activeID == space1.id),
				SidebarSpaceItem(id: space2.id, profileID: profileA.id, profileName: profileA.name, name: space2.name, iconName: space2.iconName, theme: space2.theme, isActive: activeID == space2.id)
			]
		}

		let model = SidebarViewModel()
		model.spaceSlideDuration = 0.05

		model.update(SidebarSnapshot(
			activeSpace: space0,
			activeProfile: profileA,
			spaces: makeSpaces(activeID: space0.id),
			profiles: [profileA],
			activeSpaceID: space0.id,
			activeTheme: space0.theme,
			animated: true
		))
		model.updateTabListScrollOffset(-280)
		precondition(abs(model.tabListScrollOffsetY - 280) < 0.5)

		model.update(SidebarSnapshot(
			activeSpace: space1,
			activeProfile: profileA,
			spaces: makeSpaces(activeID: space1.id),
			profiles: [profileA],
			activeSpaceID: space1.id,
			activeTheme: space1.theme,
			animated: true
		))
		precondition(model.tabListScrollOffsetY == 0, "live Space scroll offset must reset to 0 after switch")

		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			guard let firstSlide = model.activeSpaceSlide else {
				preconditionFailure("animated Space switch must start activeSpaceSlide")
			}
			precondition(model.isSpaceSlideActive)
			precondition(firstSlide.outgoingModel.isFrozenSnapshot)
			precondition(!firstSlide.outgoingModel.snapshot.animated,
			             "frozen outgoing snapshot must force animated = false so outgoing rows never re-animate")
			precondition(abs(firstSlide.outgoingScrollOffsetY - 280) < 0.5
				&& abs(firstSlide.outgoingModel.tabListScrollOffsetY - 280) < 0.5,
				"outgoing frozen snapshot must preserve pre-switch tabListScrollOffsetY")

			// Rapid second switch supersedes firstSlide; stale completion token must be ignored.
			let firstToken = firstSlide.token
			model.update(SidebarSnapshot(
				activeSpace: space2,
				activeProfile: profileA,
				spaces: makeSpaces(activeID: space2.id),
				profiles: [profileA],
				activeSpaceID: space2.id,
				activeTheme: space2.theme,
				animated: true
			))
			guard let secondSlide = model.activeSpaceSlide else {
				preconditionFailure("rapid second Space switch must replace activeSpaceSlide cleanly")
			}
			precondition(secondSlide.token != firstToken)
			model.completeSpaceSlide(token: firstToken)
			precondition(model.activeSpaceSlide?.token == secondSlide.token,
			             "stale completion token from interrupted slide must never clear the newer slide")

			// Headless fallback timer must settle and clear activeSpaceSlide without a mounted SwiftUI view.
			let fallbackCleared = waitUntil(timeout: 0.5) { !model.isSpaceSlideActive }
			precondition(fallbackCleared, "headless fallback timer must cleanly clear activeSpaceSlide")
		}

		// Verify strip continuity during rapid forward->forward and forward->backward interruption at camera=0.4.
		let width: CGFloat = 240
		let midFirst = SidebarSpaceSlideViewport.stripOffsets(outgoingSlot: 0, incomingSlot: 1, cameraPosition: 0.4, width: width)
		let midSecondForward = SidebarSpaceSlideViewport.stripOffsets(outgoingSlot: 1, incomingSlot: 2, cameraPosition: 0.4, width: width)
		let midSecondBackward = SidebarSpaceSlideViewport.stripOffsets(outgoingSlot: 1, incomingSlot: 0, cameraPosition: 0.4, width: width)
		precondition(abs(midFirst.incoming - midSecondForward.outgoing) < 0.001,
		             "rapid forward->forward switch must keep the previous incoming Space at the exact same pixel")
		precondition(abs(midFirst.incoming - midSecondBackward.outgoing) < 0.001
			&& abs(midFirst.outgoing - midSecondBackward.incoming) < 0.001,
			"rapid forward->backward reversal must preserve exact pixel positions for both Spaces")
	}
}
