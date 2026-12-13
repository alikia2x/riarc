import AppKit
import Foundation

private final class DragAndMiddleClickDelegateSpy: SidebarActionDelegate {
	var closedItemIDs: [UUID] = []
	var movedBefore: [(item: UUID, next: UUID?)] = []
	var movedAfter: [(item: UUID, sibling: UUID)] = []
	var movedToSection: [(item: UUID, section: SidebarSection, parentFolderID: UUID?, index: Int?)] = []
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

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID) {
		addedToSplit.append((itemID, targetItemID, nil))
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
		addedToSplit.append((itemID, targetItemID, slotIndex))
	}
}

enum SidebarDragAndMiddleClickTests {
	static func runAll() {
		testFavoritesGridDeterministicSlotFramesAndReflow()
		testSynchronousInProcessDropAndEmptyFavoritesTopEdgeReveal()
		testMorphingDragOverlayStylesAndMetrics()
		testHorizontalRightHalfSplitTargetingOnSingleTabs()
		testExistingSplitRowLeftMiddleRightSlotOrdering()
		testMiddleClickCloseAndUnloadBehavior()
		testSidebarContainerViewMiddleClickHitTestingAndEventFiltering()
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

	static func testFavoritesGridDeterministicSlotFramesAndReflow() {
		let width: CGFloat = 220
		precondition(SidebarFavoritesGridView.slotFrames(count: 0, containerWidth: width).isEmpty)
		precondition(SidebarFavoritesGridView.gridHeight(for: 0, containerWidth: width) == 0)

		// 6 tiles -> 3x2 grid
		let sixFrames = SidebarFavoritesGridView.slotFrames(count: 6, containerWidth: width)
		precondition(sixFrames.count == 6)
		let expectedThreeColWidth = (width - 2 * SidebarAppearance.favoriteGridSpacing) / 3
		precondition(abs(sixFrames[0].width - expectedThreeColWidth) < 0.01)
		precondition(sixFrames[0].minY == 0 && sixFrames[2].minY == 0)
		precondition(abs(sixFrames[3].minY - (SidebarAppearance.favoriteTileHeight + SidebarAppearance.favoriteGridSpacing)) < 0.01)
		let sixHeight = SidebarFavoritesGridView.gridHeight(for: 6, containerWidth: width)

		// 7 tiles -> 4x2 grid (same 2-row height, smooth tile reflow without overlap)
		let sevenFrames = SidebarFavoritesGridView.slotFrames(count: 7, containerWidth: width)
		precondition(sevenFrames.count == 7)
		let expectedFourColWidth = (width - 3 * SidebarAppearance.favoriteGridSpacing) / 4
		precondition(abs(sevenFrames[0].width - expectedFourColWidth) < 0.01)
		precondition(sevenFrames[3].minY == 0, "4th tile must reflow onto row 0 when expanding from 3x2 to 4x2")
		precondition(sevenFrames[4].minX == 0, "5th tile must begin row 1 at x = 0")
		precondition(abs(SidebarFavoritesGridView.gridHeight(for: 7, containerWidth: width) - sixHeight) < 0.01)

		for i in 0..<sevenFrames.count {
			for j in (i + 1)..<sevenFrames.count {
				precondition(!sevenFrames[i].intersects(sevenFrames[j]), "favorite slot frames must never overlap")
			}
		}

		// Drop target resolves the newly opened 7th slot cleanly
		let favs = (0..<6).map { idx in
			SidebarFavoriteItem(id: UUID(), title: "Fav \(idx)", urlString: "https://fav\(idx).example/")
		}
		let externalID = UUID()
		let slot7Point = CGPoint(x: sevenFrames[6].midX, y: sevenFrames[6].midY)
		let resolved = SidebarFavoritesGridView.dropTarget(
			at: slot7Point,
			containerWidth: width,
			favorites: favs,
			draggedItemID: externalID
		)
		precondition(resolved == .endOfSection(.favorite, parentFolderID: nil),
		             "dropping into the 7th slot of a 6-item grid must append cleanly")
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

	static func testMorphingDragOverlayStylesAndMetrics() {
		let model = SidebarViewModel()
		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		model.update(makeSnapshot(favorites: [fav], today: [tabA, tabB]))

		// Dragging a regular tab starts as .tabPill, morphs to .favoriteTile over Favorites, and .splitHalf over split target
		_ = model.beginDrag(tabA.id)
		model.updateDragPointerInSidebar(CGPoint(x: 110, y: 240))
		precondition(model.activeDragPreviewStyle == .tabPill)
		precondition(model.dragPointerInSidebar == CGPoint(x: 110, y: 240))

		model.setDropTarget(.before(fav.id))
		precondition(model.activeDragPreviewStyle == .favoriteTile,
		             "hovering over Favorites must morph floating preview to rounded-square Favorite tile")

		model.setDropTarget(.splitWith(tabB.id))
		precondition(model.activeDragPreviewStyle == .splitHalf,
		             "hovering over right-half split target must morph floating preview to splitHalf")

		model.setDropTarget(.before(tabB.id))
		precondition(model.activeDragPreviewStyle == .tabPill,
		             "returning to a reorder line must morph floating preview back to tabPill")

		model.finishDrag()
		precondition(model.dragPointerInSidebar == nil, "finishDrag must clear live pointer coordinates")

		// Dragging an existing Favorite starts as .favoriteTile and morphs to .tabPill over Today
		_ = model.beginDrag(fav.id)
		precondition(model.activeDragPreviewStyle == .favoriteTile,
		             "dragging a Favorite must start in favoriteTile shape")
		model.setDropTarget(.before(tabA.id))
		precondition(model.activeDragPreviewStyle == .tabPill,
		             "dragging a Favorite into Today must morph to tabPill")
		model.finishDrag()

		// Verify overlay geometry metrics across styles
		let pillMetrics = SidebarMorphingDragOverlayView.metrics(
			for: .tabPill, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		let tileMetrics = SidebarMorphingDragOverlayView.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		let splitMetrics = SidebarMorphingDragOverlayView.metrics(
			for: .splitHalf, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		precondition(pillMetrics.width > splitMetrics.width && splitMetrics.width > tileMetrics.width,
		             "preview width must shrink smoothly from tabPill -> splitHalf -> favoriteTile")
		precondition(tileMetrics.height == SidebarAppearance.favoriteTileHeight)
		precondition(pillMetrics.height == SidebarAppearance.rowHeight)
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

	static func testSidebarContainerViewMiddleClickHitTestingAndEventFiltering() {
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		let spy = DragAndMiddleClickDelegateSpy()
		sidebar.actionDelegate = spy
		window.contentView = sidebar

		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let splitGroupID = UUID()
		let splitLeft = SidebarTreeNode(id: UUID(), kind: .tab, title: "Left", urlString: "https://left.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitRight = SidebarTreeNode(id: UUID(), kind: .tab, title: "Right", urlString: "https://right.example/", isLive: true, section: .today, splitGroupID: splitGroupID, splitOrder: 1)
		let todayTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today", urlString: "https://today.example/", isLive: true, section: .today)

		sidebar.update(makeSnapshot(favorites: [fav], today: [splitLeft, splitRight, todayTab]))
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

		func makeMiddleClickEvent(at pointInWindow: NSPoint) -> NSEvent {
			NSEvent.mouseEvent(
				with: .otherMouseDown,
				location: pointInWindow,
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: 1,
				clickCount: 1,
				pressure: 1.0
			)!
		}

		let favView = findTargetView(for: fav.id, in: sidebar)
		let leftView = findTargetView(for: splitLeft.id, in: sidebar)
		let rightView = findTargetView(for: splitRight.id, in: sidebar)
		let todayView = findTargetView(for: todayTab.id, in: sidebar)
		precondition(favView != nil && leftView != nil && rightView != nil && todayView != nil,
		             "Favorite tile, Split segments, and Today tab must all host middle-click target views")

		// Middle-click (button 2) on Favorite tile unloads it
		let favPoint = favView!.convert(NSPoint(x: favView!.bounds.midX, y: favView!.bounds.midY), to: nil)
		let favEvent = makeMiddleClickEvent(at: favPoint)
		if favEvent.buttonNumber == 2 {
			precondition(sidebar.handleMiddleClick(with: favEvent))
		} else {
			precondition(sidebar.handleMiddleClick(atLocationInWindow: favPoint, buttonNumber: 2))
		}

		// Middle-click on right Split segment closes ONLY the right segment
		let rightPoint = rightView!.convert(NSPoint(x: rightView!.bounds.midX, y: rightView!.bounds.midY), to: nil)
		precondition(sidebar.handleMiddleClick(atLocationInWindow: rightPoint, buttonNumber: 2))

		// Middle-click on Today tab closes it
		let todayPoint = todayView!.convert(NSPoint(x: todayView!.bounds.midX, y: todayView!.bounds.midY), to: nil)
		precondition(sidebar.handleMiddleClick(atLocationInWindow: todayPoint, buttonNumber: 2))

		precondition(spy.closedItemIDs == [fav.id, splitRight.id, todayTab.id],
		             "AppKit middle-click hit-testing must dispatch close/unload to the exact clicked item: got \(spy.closedItemIDs), expected \([fav.id, splitRight.id, todayTab.id])")

		// Non-middle button (button 3) must be ignored
		precondition(!sidebar.handleMiddleClick(atLocationInWindow: todayPoint, buttonNumber: 3))

		// Click outside sidebar bounds must be ignored
		precondition(!sidebar.handleMiddleClick(atLocationInWindow: NSPoint(x: 300, y: 300), buttonNumber: 2))

		// Click while Library or Create Space is open must be ignored
		sidebar.model.isLibraryPresented = true
		precondition(!sidebar.handleMiddleClick(atLocationInWindow: todayPoint, buttonNumber: 2))
		sidebar.model.isLibraryPresented = false

		sidebar.model.isCreatingSpace = true
		precondition(!sidebar.handleMiddleClick(atLocationInWindow: todayPoint, buttonNumber: 2))
		sidebar.model.isCreatingSpace = false

		precondition(spy.closedItemIDs.count == 3, "filtered events must not trigger additional closes")
	}
}
