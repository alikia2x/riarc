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
		testActiveTabTrailingCloseButtonRemainsHoverOnly()
		testFavoritesGridDeterministicSlotFramesAndReflow()
		testFavoritesGridOneTwoThreeFourColumnLayoutAndDropTargeting()
		testSynchronousInProcessDropAndEmptyFavoritesTopEdgeReveal()
		testMorphingDragOverlayStylesAndMetrics()
		testHorizontalRightHalfSplitTargetingOnSingleTabs()
		testExistingSplitRowLeftMiddleRightSlotOrdering()
		testMiddleClickCloseAndUnloadBehavior()
		testSidebarContainerViewMiddleClickHitTestingAndEventFiltering()
		testStageSplitDropGeometrySingleAndMultiPaneHorizontalAndVertical()
		testSplitDragNeutralHairlineStylingAndSingleVisualPreview()
		testNativeDragLifecycleFloatingLockGhostStateAndStageOverlay()
		testHostedWindowDragPreviewMorphingHitOwnershipAndCancelReset()
		testStageDragToSplitCommitAndReorderUndoRedo()
		testFavoriteTileCleanHoverAndDashedEmptyDropZoneContract()
		testSpaceHeaderZeroHoverFillAndEdgeToEdgeDropBandGeometry()
		testDragProxyScalingAcrossSidebarDropZones()
		testSpringLoadedSpaceSwitcherDragAndCrossSpaceCancel()
		testDirectionalSpaceSwitchSlideAndProfileFavoritesStationary()
		testImmediateDropCommitLandingIdempotentEndedAtAndSeamlessHandoff()
		testDropTargetFrameResolutionAcrossFavoritesRowFolderSpaceHeaderAndSplit()
		testStageSplitDropAndCrossSpaceSwitcherAndOffscreenDropLanding()
		testCanceledDragVisibleSnapBackVsOffSpaceDissolve()
		testLandingHandoffZeroFlashChromeFadeScrollResetAndTodayFolderAncestor()
		testSpaceSwitchFrozenSnapshotScrollPreservationRapidInterruptAndFallbackClear()
		testCriticallyDampedSpringsStraightLineLandingZeroTeleportAndWideSidebarPill()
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

	static func testActiveTabTrailingCloseButtonRemainsHoverOnly() {
		precondition(
			!SidebarTabRowView.shouldShowTrailingActionButton(isHovered: false, isRenaming: false, isSplitDropTarget: false),
			"unhovered tab row (including the active Today tab) must not show a permanent trailing close button"
		)
		precondition(
			SidebarTabRowView.shouldShowTrailingActionButton(isHovered: true, isRenaming: false, isSplitDropTarget: false),
			"hovered tab row must show its trailing action button"
		)
		precondition(
			!SidebarTabRowView.shouldShowTrailingActionButton(isHovered: true, isRenaming: true, isSplitDropTarget: false),
			"tab row must hide its trailing action button while renaming"
		)
		precondition(
			!SidebarTabRowView.shouldShowTrailingActionButton(isHovered: true, isRenaming: false, isSplitDropTarget: true),
			"tab row must hide its trailing action button while showing a split drop preview"
		)
		precondition(
			!SidebarTabRowView.shouldShowTrailingActionButton(
				isHovered: true,
				isRenaming: false,
				isSplitDropTarget: false,
				isDraggedSource: true
			),
			"dragged source tab row must hide its trailing action button while ghosted"
		)

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar

		let pinnedTab = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Pinned Live",
			urlString: "https://pinned.example/",
			isLive: true,
			section: .pinned
		)
		let activeToday = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Active Today",
			urlString: "https://active.example/",
			isLive: true,
			section: .today
		)
		let inactiveToday = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Inactive Today",
			urlString: "https://inactive.example/",
			isLive: true,
			section: .today
		)
		let space = makeSpace()
		sidebar.update(
			SidebarSnapshot(
				activeItemID: activeToday.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeSpaceID: space.id,
				favorites: [],
				pinnedNodes: [pinnedTab],
				todayNodes: [activeToday, inactiveToday],
				animated: false
			)
		)
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
		sidebar.layoutSubtreeIfNeeded()

		func hasMiddleClickTarget(for itemID: UUID, in view: NSView) -> Bool {
			if let target = view as? SidebarMiddleClickTargetView, target.itemID == itemID {
				return true
			}
			return view.subviews.contains { hasMiddleClickTarget(for: itemID, in: $0) }
		}
		precondition(
			hasMiddleClickTarget(for: activeToday.id, in: sidebar)
				&& hasMiddleClickTarget(for: pinnedTab.id, in: sidebar),
			"both active Today tab and pinned tab rows must mount cleanly"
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

		// 7 tiles -> 3-column grid (3+3+1 rows, smooth tile reflow without overlap)
		let sevenFrames = SidebarFavoritesGridView.slotFrames(count: 7, containerWidth: width)
		precondition(sevenFrames.count == 7)
		precondition(abs(sevenFrames[0].width - expectedThreeColWidth) < 0.01)
		precondition(sevenFrames[0].minY == 0 && sevenFrames[2].minY == 0,
		             "row 0 must hold at most 3 tiles")
		precondition(sevenFrames[3].minX == 0 && sevenFrames[3].minY > 0,
		             "4th tile must begin row 1 at x = 0")
		precondition(sevenFrames[6].minX == 0 && sevenFrames[6].minY > sevenFrames[3].maxY,
		             "7th tile must begin row 2 at x = 0")
		let expectedThreeRowHeight = 3 * SidebarAppearance.favoriteTileHeight + 2 * SidebarAppearance.favoriteGridSpacing
		precondition(abs(SidebarFavoritesGridView.gridHeight(for: 7, containerWidth: width) - expectedThreeRowHeight) < 0.01)
		precondition(SidebarFavoritesGridView.gridHeight(for: 7, containerWidth: width) > sixHeight)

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

	static func testFavoritesGridOneTwoThreeFourColumnLayoutAndDropTargeting() {
		// 1. Width-based column capacity capped at 3 columns across all sidebar widths
		precondition(SidebarFavoritesGridView.columnCount(for: 100) == 1,
		             "ultra-narrow Favorites container (<120pt) must fall back to 1 column")
		precondition(SidebarFavoritesGridView.columnCount(for: 170) == 2,
		             "narrow Favorites container (170pt) must use 2 columns")
		let minSidebarInnerWidth = SidebarPresentation.minimumWidth
			- SidebarFavoritesGridView.horizontalPadding * 2
		precondition(SidebarFavoritesGridView.columnCount(for: minSidebarInnerWidth) == 2,
		             "minimum sidebar width (\(minSidebarInnerWidth)pt grid) must cleanly drop to 2 columns")
		precondition(SidebarFavoritesGridView.columnCount(for: 220) == 3)
		precondition(SidebarFavoritesGridView.columnCount(for: 252) == 3)
		precondition(SidebarFavoritesGridView.columnCount(for: 285) == 3,
		             "Favorites grid must never exceed 3 columns at wide widths")
		precondition(SidebarFavoritesGridView.columnCount(for: 392) == 3,
		             "Favorites grid must never exceed 3 columns at 392pt inner width")
		precondition(SidebarFavoritesGridView.columnCount(for: 420) == 3,
		             "Favorites grid must never exceed 3 columns at 420pt inner width")

		// 2. Item-count + width column matrix (max 3 columns across 1..12 items and 220pt..420pt sidebars)
		for count in 1...12 {
			precondition(SidebarFavoritesGridView.columnCount(for: count, containerWidth: 100) == 1,
			             "ultra-narrow width must keep 1 column for count \(count)")
		}
		precondition(SidebarFavoritesGridView.columnCount(for: 1, containerWidth: minSidebarInnerWidth) == 1)
		for count in 2...12 {
			precondition(SidebarFavoritesGridView.columnCount(for: count, containerWidth: minSidebarInnerWidth) == 2,
			             "narrow sidebar width must cap Favorites at 2 columns for count \(count)")
		}

		// Standard and wide sidebar widths (inner width >= 210pt): max 3 columns with balanced rows
		// 1->1, 2->2, 3->3, 4->2 (2+2), 5->3 (3+2), 6->3 (3+3), 7->3 (3+3+1), 8->3 (3+3+2),
		// 9->3 (3+3+3), 10->3 (3+3+3+1), 11->3 (3+3+3+2), 12->3 (3+3+3+3)
		let expectedBalanced: [Int: Int] = [
			1: 1, 2: 2, 3: 3, 4: 2, 5: 3, 6: 3,
			7: 3, 8: 3, 9: 3, 10: 3, 11: 3, 12: 3
		]
		let sidebarWidths: [CGFloat] = [220, 240, 260, 272, 300, 310, 340, 380, 420]
		for sidebarWidth in sidebarWidths {
			let innerWidth = sidebarWidth - SidebarFavoritesGridView.horizontalPadding * 2
			for count in 1...12 {
				let cols = SidebarFavoritesGridView.columnCount(for: count, containerWidth: innerWidth)
				precondition(cols <= 3,
				             "Favorites grid must never exceed 3 columns (sidebar=\(sidebarWidth), count=\(count), got \(cols))")
				if innerWidth >= SidebarFavoritesGridView.twoColumnMaxWidth {
					precondition(cols == expectedBalanced[count]!,
					             "sidebar width \(sidebarWidth)pt with \(count) favorites must balance to \(expectedBalanced[count]!) columns (got \(cols))")
				}
			}
		}
		// Verify 4->5 transition and 8-item layout in wide sidebar (310pt inner width)
		let wideFourFrames = SidebarFavoritesGridView.slotFrames(count: 4, containerWidth: 310)
		let wideFiveFrames = SidebarFavoritesGridView.slotFrames(count: 5, containerWidth: 310)
		let wideEightFrames = SidebarFavoritesGridView.slotFrames(count: 8, containerWidth: 310)
		precondition(wideFourFrames[0].minY == 0 && wideFourFrames[1].minY == 0 &&
		             wideFourFrames[2].minY > 0 && wideFourFrames[3].minY == wideFourFrames[2].minY,
		             "4 favorites in wide sidebar must render as 2+2, never 4 in one row")
		precondition(wideFiveFrames[0].minY == 0 && wideFiveFrames[1].minY == 0 && wideFiveFrames[2].minY == 0,
		             "5 favorites in wide sidebar must place 3 tiles in row 1")
		precondition(wideFiveFrames[3].minY > 0 && wideFiveFrames[4].minY == wideFiveFrames[3].minY &&
		             abs(wideFiveFrames[3].minX - wideFiveFrames[0].minX) < 0.01 &&
		             abs(wideFiveFrames[4].minX - wideFiveFrames[1].minX) < 0.01 &&
		             abs(wideFiveFrames[3].width - wideFiveFrames[0].width) < 0.01,
		             "5 favorites row 2 must left-align 2 tiles matching row 1 column width")
		precondition(wideEightFrames[0].minY == 0 && wideEightFrames[2].minY == 0 &&
		             wideEightFrames[3].minY > 0 && wideEightFrames[5].minY == wideEightFrames[3].minY &&
		             wideEightFrames[6].minY > wideEightFrames[5].maxY && wideEightFrames[7].minY == wideEightFrames[6].minY,
		             "8 favorites in wide sidebar must render as 3+3+2, never 4+4")

		// 3. Geometry, max-3-per-row, and zero-overlap invariants across counts 1..12 and widths 100pt..404pt
		let widths: [CGFloat] = [100, minSidebarInnerWidth, 220, 252, 310, 404]
		for width in widths {
			for count in 1...12 {
				let frames = SidebarFavoritesGridView.slotFrames(count: count, containerWidth: width)
				let totalHeight = SidebarFavoritesGridView.gridHeight(for: count, containerWidth: width)
				precondition(frames.count == count)
				var rowCounts: [Int: Int] = [:]
				for i in 0..<frames.count {
					precondition(frames[i].minX >= -0.01 && frames[i].maxX <= width + 0.01)
					precondition(frames[i].minY >= -0.01 && frames[i].maxY <= totalHeight + 0.01)
					let rowBucket = Int(round(frames[i].minY))
					rowCounts[rowBucket, default: 0] += 1
					for j in (i + 1)..<frames.count {
						precondition(!frames[i].intersects(frames[j]),
						             "favorite tiles must never overlap for count=\(count), width=\(width)")
					}
				}
				precondition(rowCounts.values.allSatisfy { $0 <= 3 },
				             "no Favorites row may ever contain more than 3 tiles (count=\(count), width=\(width), rows=\(rowCounts))")
			}
		}

		// 4. 1-col -> 2-col drag reflow (standard width) and 1-col vertical drop targeting (ultra-narrow)
		let fav0 = SidebarFavoriteItem(id: UUID(), title: "Zero", urlString: "https://zero.example/")
		let fav1 = SidebarFavoriteItem(id: UUID(), title: "One", urlString: "https://one.example/")
		let fav2 = SidebarFavoriteItem(id: UUID(), title: "Two", urlString: "https://two.example/")
		let fav3 = SidebarFavoriteItem(id: UUID(), title: "Three", urlString: "https://three.example/")
		let externalID = UUID()

		// 1 favorite -> dragging a 2nd tab onto left/right halves resolves .before(fav0) and .endOfSection
		let twoSlotFrames = SidebarFavoritesGridView.slotFrames(count: 2, containerWidth: 240)
		precondition(twoSlotFrames[0].minY == 0 && twoSlotFrames[1].minY == 0)
		precondition(
			SidebarFavoritesGridView.dropTarget(
				at: CGPoint(x: twoSlotFrames[0].midX, y: twoSlotFrames[0].midY),
				containerWidth: 240,
				favorites: [fav0],
				draggedItemID: externalID
			) == .before(fav0.id)
		)
		precondition(
			SidebarFavoritesGridView.dropTarget(
				at: CGPoint(x: twoSlotFrames[1].midX, y: twoSlotFrames[1].midY),
				containerWidth: 240,
				favorites: [fav0],
				draggedItemID: externalID
			) == .endOfSection(.favorite, parentFolderID: nil)
		)

		// Ultra-narrow 1-column vertical stacking: top/bottom slot hit-testing (including symmetric gap midpoint)
		let verticalFrames = SidebarFavoritesGridView.slotFrames(count: 2, containerWidth: 100)
		precondition(abs(verticalFrames[0].width - 100) < 0.01 && abs(verticalFrames[1].width - 100) < 0.01)
		precondition(verticalFrames[1].minY > verticalFrames[0].maxY)
		precondition(
			SidebarFavoritesGridView.dropTarget(
				at: CGPoint(x: 50, y: verticalFrames[0].midY),
				containerWidth: 100,
				favorites: [fav0],
				draggedItemID: externalID
			) == .before(fav0.id)
		)
		precondition(
			SidebarFavoritesGridView.dropTarget(
				at: CGPoint(x: 50, y: verticalFrames[1].midY),
				containerWidth: 100,
				favorites: [fav0],
				draggedItemID: externalID
			) == .endOfSection(.favorite, parentFolderID: nil)
		)

		// 3 favorites -> dragging a 4th tab expands 3x1 -> 2x2 and every slot center maps deterministically
		let fourSlotFrames = SidebarFavoritesGridView.slotFrames(count: 4, containerWidth: 240)
		precondition(fourSlotFrames[0].minY == 0 && fourSlotFrames[1].minY == 0)
		precondition(fourSlotFrames[2].minY > 0 && fourSlotFrames[3].minY == fourSlotFrames[2].minY)
		let expectedTargets: [SidebarDropTarget] = [
			.before(fav0.id),
			.before(fav1.id),
			.before(fav2.id),
			.endOfSection(.favorite, parentFolderID: nil)
		]
		for (index, rect) in fourSlotFrames.enumerated() {
			let resolved = SidebarFavoritesGridView.dropTarget(
				at: CGPoint(x: rect.midX, y: rect.midY),
				containerWidth: 240,
				favorites: [fav0, fav1, fav2],
				draggedItemID: externalID
			)
			precondition(resolved == expectedTargets[index],
			             "2x2 slot \(index) must map to \(expectedTargets[index]), got \(resolved)")
		}

		// 4 favorites (2x2) -> dragging a 5th tab reflows to 3x2 without changing 2-row height
		let fourHeight = SidebarFavoritesGridView.gridHeight(for: 4, containerWidth: 240)
		let fiveHeight = SidebarFavoritesGridView.gridHeight(for: 5, containerWidth: 240)
		precondition(abs(fourHeight - fiveHeight) < 0.01,
		             "reflowing from 2x2 (4 items) to 3x2 (5 items) must preserve 2-row grid height")

		// Reordering within a 2x2 grid keeps dragged item identity intact
		let reorderedSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [fav0, fav1, fav2, fav3],
			draggedItemID: fav0.id,
			dropTarget: .before(fav3.id)
		)
		precondition(reorderedSlots.map(\.id) == [fav1.id.uuidString, fav2.id.uuidString, fav0.id.uuidString, fav3.id.uuidString])

		// 5. Morphing drag preview reflects 1/2/3 column widths cleanly and stays capped at 3 columns
		let oneColDragged = DragPreviewPanelController.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 1, isDraggedFavorite: true
		)
		let twoColTarget = DragPreviewPanelController.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 1, isDraggedFavorite: false
		)
		let threeColTarget = DragPreviewPanelController.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 2, isDraggedFavorite: false
		)
		let sevenItemTarget = DragPreviewPanelController.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		precondition(
			oneColDragged.width > twoColTarget.width
				&& twoColTarget.width > threeColTarget.width
				&& abs(threeColTarget.width - sevenItemTarget.width) < 0.01,
			"favorite drag preview width must scale across 1 -> 2 -> 3 columns and cap at 3 columns"
		)

		// 6. Live hosted SidebarContainerView renders 1/2/3 column tile geometries accurately (never 4 per row)
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 272, height: 640))
		window.contentView = sidebar

		func findFavoriteFrame(for itemID: UUID, in view: NSView) -> NSRect? {
			if let target = view as? SidebarMiddleClickTargetView, target.itemID == itemID {
				return target.convert(target.bounds, to: sidebar)
			}
			for subview in view.subviews {
				if let found = findFavoriteFrame(for: itemID, in: subview) {
					return found
				}
			}
			return nil
		}

		func layoutFavorites(_ items: [SidebarFavoriteItem], sidebarWidth: CGFloat) -> [NSRect] {
			sidebar.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: 640)
			sidebar.update(makeSnapshot(favorites: items))
			sidebar.layoutSubtreeIfNeeded()
			window.layoutIfNeeded()
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
			sidebar.layoutSubtreeIfNeeded()
			return items.compactMap { findFavoriteFrame(for: $0.id, in: sidebar) }
		}

		let allFavs = (0..<8).map { idx in
			SidebarFavoriteItem(id: UUID(), title: "Fav \(idx)", urlString: "https://fav\(idx).example/", isLive: true)
		}

		// Standard width (272pt sidebar -> 256pt inner grid with 8pt outer padding): 1 -> 1 col, 2 -> 2 cols, 3 -> 3 cols, 4 -> 2x2, 7 -> 3+3+1, 8 -> 3+3+2
		let liveOne = layoutFavorites(Array(allFavs.prefix(1)), sidebarWidth: 272)
		precondition(liveOne.count == 1 && abs(liveOne[0].minX - 8) < 1.0 && abs(liveOne[0].width - 256) < 2.0,
		             "1 favorite must render full-width 1 column with 8pt outer padding (got \(liveOne))")

		let liveTwo = layoutFavorites(Array(allFavs.prefix(2)), sidebarWidth: 272)
		precondition(liveTwo.count == 2 && abs(liveTwo[0].minY - liveTwo[1].minY) < 1.0 && abs(liveTwo[0].width - 124) < 2.0,
		             "2 favorites must render side-by-side in 2 columns (got \(liveTwo))")

		let liveThree = layoutFavorites(Array(allFavs.prefix(3)), sidebarWidth: 272)
		precondition(liveThree.count == 3 && abs(liveThree[0].minY - liveThree[2].minY) < 1.0,
		             "3 favorites must render in a single 3-column row (got \(liveThree))")

		let liveFour = layoutFavorites(Array(allFavs.prefix(4)), sidebarWidth: 272)
		precondition(
			liveFour.count == 4
				&& abs(liveFour[0].minY - liveFour[1].minY) < 1.0
				&& abs(liveFour[2].minY - liveFour[3].minY) < 1.0
				&& abs(liveFour[0].minY - liveFour[2].minY) > 40,
			"4 favorites at standard width must render as a 2x2 grid (got \(liveFour))"
		)

		let liveSeven = layoutFavorites(Array(allFavs.prefix(7)), sidebarWidth: 272)
		precondition(
			liveSeven.count == 7
				&& abs(liveSeven[0].minY - liveSeven[2].minY) < 1.0
				&& abs(liveSeven[3].minY - liveSeven[5].minY) < 1.0
				&& abs(liveSeven[0].minY - liveSeven[3].minY) > 40
				&& abs(liveSeven[3].minY - liveSeven[6].minY) > 40,
			"7 favorites at standard width must render as 3+3+1 (got \(liveSeven))"
		)

		let liveEight = layoutFavorites(allFavs, sidebarWidth: 272)
		precondition(
			liveEight.count == 8
				&& abs(liveEight[0].minY - liveEight[2].minY) < 1.0
				&& abs(liveEight[3].minY - liveEight[5].minY) < 1.0
				&& abs(liveEight[6].minY - liveEight[7].minY) < 1.0
				&& abs(liveEight[0].minY - liveEight[3].minY) > 40
				&& abs(liveEight[3].minY - liveEight[6].minY) > 40,
			"8 favorites at standard width must render as 3+3+2 (got \(liveEight))"
		)

		// Narrow width (220pt sidebar = minimumWidth -> 204pt grid): 6 favorites must drop to 2 columns
		let liveNarrowSix = layoutFavorites(Array(allFavs.prefix(6)), sidebarWidth: SidebarPresentation.minimumWidth)
		precondition(
			liveNarrowSix.count == 6
				&& abs(liveNarrowSix[0].minY - liveNarrowSix[1].minY) < 1.0
				&& abs(liveNarrowSix[0].minY - liveNarrowSix[2].minY) > 40,
			"6 favorites at narrowest sidebar width must drop to 2 columns (got \(liveNarrowSix))"
		)

		// Wide widths (340pt and 420pt sidebar): never exceed 3 columns per row (4 -> 2+2, 8 -> 3+3+2)
		let liveWideFour = layoutFavorites(Array(allFavs.prefix(4)), sidebarWidth: 340)
		precondition(
			liveWideFour.count == 4
				&& abs(liveWideFour[0].minY - liveWideFour[1].minY) < 1.0
				&& abs(liveWideFour[2].minY - liveWideFour[3].minY) < 1.0
				&& abs(liveWideFour[0].minY - liveWideFour[2].minY) > 40,
			"4 favorites at wide sidebar width must render as 2x2, never 4 in one row (got \(liveWideFour))"
		)
		let liveWideEight = layoutFavorites(allFavs, sidebarWidth: 420)
		precondition(
			liveWideEight.count == 8
				&& abs(liveWideEight[0].minY - liveWideEight[2].minY) < 1.0
				&& abs(liveWideEight[3].minY - liveWideEight[5].minY) < 1.0
				&& abs(liveWideEight[6].minY - liveWideEight[7].minY) < 1.0
				&& abs(liveWideEight[0].minY - liveWideEight[3].minY) > 40
				&& abs(liveWideEight[3].minY - liveWideEight[6].minY) > 40,
			"8 favorites at 420pt sidebar width must render as 3+3+2, never 4+4 (got \(liveWideEight))"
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

	static func testMorphingDragOverlayStylesAndMetrics() {
		let model = SidebarViewModel()
		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Work", section: .pinned)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		model.update(makeSnapshot(favorites: [fav], pinned: [folder], today: [tabA, tabB]))

		// Dragging a regular tab starts as .tabPill, morphs to .favoriteTile over Favorites, .splitHalf over split target or stage
		_ = model.beginNativeDrag(tabA.id)
		precondition(model.activeDragPreviewStyle == .tabPill)
		precondition(model.isItemDragged(tabA.id) && !model.isItemDragged(tabB.id))

		model.setDropTarget(.before(fav.id))
		precondition(model.activeDragPreviewStyle == .favoriteTile,
		             "hovering over Favorites must morph floating preview to rounded-square Favorite tile")

		model.setDropTarget(.splitWith(tabB.id))
		precondition(model.activeDragPreviewStyle == .splitHalf,
		             "hovering over right-half split target must morph floating preview to splitHalf")

		model.setDropTarget(.before(tabB.id))
		precondition(model.activeDragPreviewStyle == .tabPill,
		             "returning to a reorder line must morph floating preview back to tabPill")

		model.setDraggingOverStage(true)
		precondition(model.activeDragPreviewStyle == .splitHalf && model.dropTarget == nil,
		             "entering the stage split overlay must clear sidebar dropTarget and morph preview to splitHalf")
		model.setDraggingOverStage(false)
		precondition(model.activeDragPreviewStyle == .tabPill)

		model.finishDrag()
		precondition(!model.hasActiveDrag && !model.isItemDragged(tabA.id) && !model.isDraggingOverStage,
		             "finishDrag must synchronously clear active drag and ghost state")

		// Dragging an existing Favorite starts as .favoriteTile and morphs to .tabPill over Today
		_ = model.beginNativeDrag(fav.id)
		precondition(model.activeDragPreviewStyle == .favoriteTile,
		             "dragging a Favorite must start in favoriteTile shape")
		model.setDropTarget(.before(tabA.id))
		precondition(model.activeDragPreviewStyle == .tabPill,
		             "dragging a Favorite into Today must morph to tabPill")
		model.finishDrag()

		// Dragging a Folder uses .folderPill style
		_ = model.beginNativeDrag(folder.id)
		precondition(model.activeDragPreviewStyle == .folderPill && model.isItemDragged(folder.id),
		             "dragging a Folder must use folderPill preview style and ghost the folder row")
		model.finishDrag()

		// Verify preview geometry metrics across styles
		let pillMetrics = DragPreviewPanelController.metrics(
			for: .tabPill, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		let folderMetrics = DragPreviewPanelController.metrics(
			for: .folderPill, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		let tileMetrics = DragPreviewPanelController.metrics(
			for: .favoriteTile, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		let splitMetrics = DragPreviewPanelController.metrics(
			for: .splitHalf, sidebarWidth: 240, favoriteCount: 6, isDraggedFavorite: false
		)
		precondition(pillMetrics.width > splitMetrics.width && splitMetrics.width > tileMetrics.width,
		             "preview width must shrink smoothly from tabPill -> splitHalf -> favoriteTile")
		precondition(folderMetrics == pillMetrics, "folderPill metrics must match tabPill dimensions")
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
		let window = HeadlessTestWindow(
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

	static func testSplitDragNeutralHairlineStylingAndSingleVisualPreview() {
		func assertNeutralSRGB(_ color: NSColor, label: String, maxAlpha: CGFloat? = nil) {
			let srgb = BrowserAppearance.resolveSRGB(color)
			var r: CGFloat = 0
			var g: CGFloat = 0
			var b: CGFloat = 0
			var a: CGFloat = 0
			srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
			precondition(
				abs(r - g) < 0.01 && abs(g - b) < 0.01,
				"\(label) must be neutral without blue accent chroma (got r=\(r), g=\(g), b=\(b), a=\(a))"
			)
			if let maxAlpha {
				precondition(
					a > 0 && a <= maxAlpha + 0.001,
					"\(label) alpha must remain subtle (got \(a), max \(maxAlpha))"
				)
			}
		}

		// 1. Sidebar split target row container and inline landing slot use neutral translucent styling
		for isDark in [true, false] {
			assertNeutralSRGB(
				SidebarAppearance.splitDropContainerFillNSColor(isDark: isDark),
				label: "splitDropContainerFill(isDark:\(isDark))",
				maxAlpha: 0.15
			)
			assertNeutralSRGB(
				SidebarAppearance.splitDropContainerBorderNSColor(isDark: isDark),
				label: "splitDropContainerBorder(isDark:\(isDark))",
				maxAlpha: 0.20
			)
			assertNeutralSRGB(
				SidebarAppearance.splitDropSlotFillNSColor(isDark: isDark),
				label: "splitDropSlotFill(isDark:\(isDark))"
			)
			assertNeutralSRGB(
				SidebarAppearance.splitDropSlotBorderNSColor(isDark: isDark),
				label: "splitDropSlotBorder(isDark:\(isDark))",
				maxAlpha: 0.20
			)

			// Floating .splitHalf preview card uses neutral hairline border matching .tabPill thickness
			assertNeutralSRGB(
				DragPreviewPanelController.resolvedBorderColor(for: .splitHalf, isDark: isDark),
				label: "dragPreview.splitHalf border(isDark:\(isDark))",
				maxAlpha: 0.25
			)
			assertNeutralSRGB(
				DragPreviewPanelController.resolvedFillColor(for: .splitHalf, theme: .default, isDark: isDark),
				label: "dragPreview.splitHalf default fill(isDark:\(isDark))"
			)
		}
		precondition(
			DragPreviewPanelController.borderWidth(for: .splitHalf) == DragPreviewPanelController.borderWidth(for: .tabPill)
				&& DragPreviewPanelController.borderWidth(for: .splitHalf) <= 1.0,
			"splitHalf drag preview border width must use the same subtle hairline as tabPill"
		)

		// Colored Space theme softly tints the floating .splitHalf card fill
		let sunsetDarkFill = BrowserAppearance.resolveSRGB(
			DragPreviewPanelController.resolvedFillColor(for: .splitHalf, theme: .sunset, isDark: true)
		)
		var sr: CGFloat = 0
		var sg: CGFloat = 0
		var sb: CGFloat = 0
		var sa: CGFloat = 0
		sunsetDarkFill.getRed(&sr, green: &sg, blue: &sb, alpha: &sa)
		precondition(sr > sb + 0.05, "colored Space theme must gently tint the floating splitHalf card surface")

		// 2. StageSplitDropOverlayView uses frosted neutral highlights on Default theme and subtle theme tint on colored Spaces
		let darkAppearance = NSAppearance(named: .darkAqua)
		let lightAppearance = NSAppearance(named: .aqua)
		for (appearance, label) in [(darkAppearance, "dark"), (lightAppearance, "light")] {
			let style = StageSplitDropOverlayView.resolvedStyle(for: .default, effectiveAppearance: appearance)
			assertNeutralSRGB(style.highlightFillColor, label: "stage split default fill (\(label))", maxAlpha: 0.35)
			assertNeutralSRGB(style.highlightBorderColor, label: "stage split default border (\(label))", maxAlpha: 0.45)
			assertNeutralSRGB(style.badgeFillColor, label: "stage split default badge fill (\(label))")
			assertNeutralSRGB(style.badgeBorderColor, label: "stage split default badge border (\(label))", maxAlpha: 0.25)
			assertNeutralSRGB(style.badgeIconTintColor, label: "stage split default badge icon (\(label))")
			precondition(
				style.highlightBorderWidth == 2.0,
				"stage split drop highlight must use crisp 2pt Arc outline"
			)

			let themedStyle = StageSplitDropOverlayView.resolvedStyle(for: .sunset, effectiveAppearance: appearance)
			assertNeutralSRGB(themedStyle.highlightBorderColor, label: "stage split themed border (\(label))", maxAlpha: 0.45)
			assertNeutralSRGB(themedStyle.badgeBorderColor, label: "stage split themed badge border (\(label))", maxAlpha: 0.25)
			assertNeutralSRGB(themedStyle.badgeIconTintColor, label: "stage split themed badge icon (\(label))")
			let themedFill = BrowserAppearance.resolveSRGB(themedStyle.highlightFillColor)
			var tr: CGFloat = 0
			var tg: CGFloat = 0
			var tb: CGFloat = 0
			var ta: CGFloat = 0
			themedFill.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
			precondition(tr > tb + 0.03, "stage split overlay must subtly adapt highlight tint to colored Space themes")
		}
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

		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		let coordinator = withUnsafePointer(to: &api) { ptr in
			BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
		}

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

	static func testFavoriteTileCleanHoverAndDashedEmptyDropZoneContract() {
		precondition(
			SidebarFavoritesGridView.emptyDropZoneHeight >= 84 && SidebarFavoritesGridView.emptyDropZoneHeight <= 104,
			"empty Favorites dashed box height must stay compact"
		)
	}

	static func testSpaceHeaderZeroHoverFillAndEdgeToEdgeDropBandGeometry() {
		let headerFromTop = CGRect(x: 0, y: 92, width: 260, height: 30)
		let sidebarBounds = NSRect(x: 0, y: 0, width: 260, height: 684)
		let dockedSidebarFrame = NSRect(x: 0, y: 8, width: 260, height: 684)
		let stageMinX: CGFloat = 260

		let dockedBand = SidebarContainerView.spaceHeaderDropBandFrame(
			headerFrameFromTop: headerFromTop,
			sidebarBounds: sidebarBounds,
			sidebarFrameInSuperview: dockedSidebarFrame,
			stageMinXInSuperview: stageMinX,
			isPinned: true
		)
		precondition(
			abs(dockedBand.minX) < 0.01 && abs(dockedBand.width - 260) < 0.01,
			"docked Space header drop band must bleed edge-to-edge from window left to stage minX (got \(dockedBand))"
		)
		precondition(
			abs(dockedBand.height - 30) < 0.01 && abs(dockedBand.minY - (684 - 122)) < 0.01,
			"docked Space header drop band must match header vertical geometry"
		)

		let floatingBand = SidebarContainerView.spaceHeaderDropBandFrame(
			headerFrameFromTop: headerFromTop,
			sidebarBounds: sidebarBounds,
			sidebarFrameInSuperview: dockedSidebarFrame,
			stageMinXInSuperview: stageMinX,
			isPinned: false
		)
		precondition(
			abs(floatingBand.minX) < 0.01 && abs(floatingBand.width - sidebarBounds.width) < 0.01,
			"floating Space header drop band must span exact floating sidebar card width (got \(floatingBand))"
		)

		// Live hosted ArcLayoutContainerView verification (offscreen, non-activating)
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let tab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, section: .today)
		layout.sidebar.update(makeSnapshot(today: [tab]))
		var docked = SidebarPresentation()
		docked.pinned = true
		docked.width = 260
		layout.apply(docked, animated: false)
		layout.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
		layout.layoutSubtreeIfNeeded()

		precondition(!layout.sidebar.isSpaceHeaderDropBandVisible,
		             "Space header drop band must stay hidden when idle")

		_ = layout.sidebar.model.beginNativeDrag(tab.id)
		layout.sidebar.model.setDropTarget(.spaceHeader)
		layout.layoutSubtreeIfNeeded()
		precondition(layout.sidebar.isSpaceHeaderDropBandVisible,
		             "Space header drop band must become visible when dropTarget == .spaceHeader")
		let bandInLayout = layout.sidebar.convert(layout.sidebar.spaceHeaderDropBandFrame, to: layout)
		precondition(
			abs(bandInLayout.minX) < 0.5 && abs(bandInLayout.maxX - layout.stage.frame.minX) < 0.5,
			"docked live Space header drop band must span edge-to-edge [0, stage.minX] (got \(bandInLayout), stage.minX=\(layout.stage.frame.minX))"
		)

		// Floating mode spans exact floating sidebar width without bleeding outside floating card
		var floating = docked
		floating.pinned = false
		floating.hasActiveTab = true
		floating.setHovered(true)
		layout.apply(floating, animated: false)
		layout.layoutSubtreeIfNeeded()
		precondition(
			abs(layout.sidebar.spaceHeaderDropBandFrame.minX) < 0.5
				&& abs(layout.sidebar.spaceHeaderDropBandFrame.width - layout.sidebar.bounds.width) < 0.5,
			"floating live Space header drop band must align flush with floating sidebar edges"
		)

		layout.sidebar.model.finishDrag()
		precondition(!layout.sidebar.isSpaceHeaderDropBandVisible,
		             "finishing drag must hide Space header drop band")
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

	static func testLandingHandoffZeroFlashChromeFadeScrollResetAndTodayFolderAncestor() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		sidebar.dragPreviewController.landingDuration = 0.05
		sidebar.dragPreviewController.absorbDuration = 0.05
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Alpha", iconName: "sparkles", theme: .default, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Beta", iconName: "flame", theme: .forest, sortOrder: 1)
		let tabActive = SidebarTreeNode(id: UUID(), kind: .tab, title: "Active Tab", urlString: "https://active.example/", isLive: true, section: .today)
		let tabInactive = SidebarTreeNode(id: UUID(), kind: .tab, title: "Inactive Tab", urlString: "https://inactive.example/", isLive: true, section: .today)
		let pinnedFolder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Pinned Folder", isCollapsed: false, section: .pinned)
		let todayChild = SidebarTreeNode(id: UUID(), kind: .tab, title: "Nested Today", urlString: "https://nested.example/", isLive: true, depth: 1, section: .today)
		let collapsedTodayFolder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Collapsed Today", isCollapsed: true, depth: 0, section: .today, children: [todayChild])

		sidebar.update(
			SidebarSnapshot(
				activeItemID: tabActive.id,
				hasActiveLiveTab: true,
				activeSpace: spaceA,
				activeProfile: profile,
				spaces: [
					SidebarSpaceItem(id: spaceA.id, profileID: profile.id, profileName: profile.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: true),
					SidebarSpaceItem(id: spaceB.id, profileID: profile.id, profileName: profile.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: false)
				],
				profiles: [profile],
				activeSpaceID: spaceA.id,
				pinnedNodes: [pinnedFolder],
				todayNodes: [tabActive, tabInactive, collapsedTodayFolder],
				animated: false
			)
		)
		_ = hostedScreenFrame(for: tabInactive.id, in: sidebar, window: window)

		// 1. collapsedAncestorFolderID(for:) must search both pinnedNodes and todayNodes.
		precondition(
			sidebar.model.collapsedAncestorFolderID(for: todayChild.id) == collapsedTodayFolder.id,
			"collapsedAncestorFolderID must find collapsed ancestor folders inside todayNodes as well as pinnedNodes"
		)

		// 2. Resting chrome selection: inactive tab & folder fade to transparentRow; active tab matches activeTabFill.
		let activeTarget = sidebar.resolveVisibleItemLandingTarget(for: tabActive.id)
		let inactiveTarget = sidebar.resolveVisibleItemLandingTarget(for: tabInactive.id)
		let folderTarget = sidebar.resolveVisibleItemLandingTarget(for: pinnedFolder.id)
		precondition(activeTarget?.restingChrome == .activeTabRow,
		             "active tab row landing must match activeTabRow chrome")
		precondition(inactiveTarget?.restingChrome == .transparentRow,
		             "inactive tab row landing must fade card chrome to transparentRow")
		precondition(folderTarget?.restingChrome == .transparentRow,
		             "folder row landing must fade card chrome to transparentRow")

		for isDark in [false, true] {
			let transparentSurface = DragPreviewPanelController.resolvedSurfaceAppearance(
				style: .tabPill,
				scaleContext: .standard,
				isLifted: false,
				isLanding: true,
				landingChrome: .transparentRow,
				theme: .forest,
				isDark: isDark
			)
			precondition(
				transparentSurface.fillColor.alphaComponent == 0
					&& transparentSurface.borderColor.alphaComponent == 0
					&& transparentSurface.borderWidth == 0
					&& transparentSurface.shadowOpacity == 0,
				"landing on an inactive tab/folder row must fade fill, border, and shadow completely to transparent"
			)

			let activeSurface = DragPreviewPanelController.resolvedSurfaceAppearance(
				style: .tabPill,
				scaleContext: .standard,
				isLifted: false,
				isLanding: true,
				landingChrome: .activeTabRow,
				theme: .forest,
				isDark: isDark
			)
			precondition(
				activeSurface.fillColor == BrowserColors(isDark: isDark).activeTabFill,
				"landing on an active tab row must match BrowserColors.activeTabFill"
			)
		}

		// 3. Space switch must reset tabListScrollOffsetY to 0.
		sidebar.model.updateTabListScrollOffset(-280)
		precondition(abs(sidebar.model.tabListScrollOffsetY - 280) < 0.5)
		sidebar.update(
			SidebarSnapshot(
				activeItemID: nil,
				hasActiveLiveTab: false,
				activeSpace: spaceB,
				activeProfile: profile,
				spaces: [
					SidebarSpaceItem(id: spaceA.id, profileID: profile.id, profileName: profile.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: false),
					SidebarSpaceItem(id: spaceB.id, profileID: profile.id, profileName: profile.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: true)
				],
				profiles: [profile],
				activeSpaceID: spaceB.id,
				activeTheme: spaceB.theme,
				animated: false
			)
		)
		precondition(sidebar.model.tabListScrollOffsetY == 0,
		             "switching Spaces must reset tabListScrollOffsetY to 0")

		// 4. Zero-flash handoff: panel stays ordered front during completion callback after landingHiddenItemID clears,
		// then orders out on the next main-queue turn; rapid re-drag during that turn is never hidden.
		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let inactiveTarget {
			let descriptor = DragPreviewItemDescriptor(
				favicon: nil,
				iconName: nil,
				title: "Inactive Tab",
				isFolder: false,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: false,
				activeTheme: .default,
				isDark: false
			)
			let sourceFrame = inactiveTarget.frameInScreen.offsetBy(dx: 0, dy: 40)
			sidebar.dragPreviewController.beginPreview(
				in: window,
				descriptor: descriptor,
				initialStyle: .tabPill,
				sidebarWidth: 260,
				favoriteCount: 0,
				sourceFrameInScreen: sourceFrame,
				grabPointInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY),
				currentCursorInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY)
			)
			sidebar.model.setLandingHiddenItemID(tabInactive.id)
			var panelStillVisibleWhenUnhidden = false
			sidebar.dragPreviewController.landPreview(to: inactiveTarget) {
				sidebar.model.setLandingHiddenItemID(nil)
				panelStillVisibleWhenUnhidden = sidebar.dragPreviewController.isPanelOrderedFront
			}
			let finished = waitUntil(timeout: 0.6) { !sidebar.dragPreviewController.isLanding }
			precondition(finished, "deferred landing handoff must complete promptly")
			precondition(panelStillVisibleWhenUnhidden,
			             "preview panel must remain ordered front when landingHiddenItemID clears to prevent 1-frame blank flash")
			precondition(!sidebar.dragPreviewController.isPanelOrderedFront,
			             "preview panel must order out on the next main-queue turn after SwiftUI composites")

			// Rapid re-drag right inside landing completion must not be hidden by old deferred order-out.
			sidebar.dragPreviewController.beginPreview(
				in: window,
				descriptor: descriptor,
				initialStyle: .tabPill,
				sidebarWidth: 260,
				favoriteCount: 0,
				sourceFrameInScreen: sourceFrame,
				grabPointInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY),
				currentCursorInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY)
			)
			var startedRapidRedrag = false
			sidebar.dragPreviewController.landPreview(to: inactiveTarget) {
				startedRapidRedrag = true
				sidebar.dragPreviewController.beginPreview(
					in: window,
					descriptor: descriptor,
					initialStyle: .tabPill,
					sidebarWidth: 260,
					favoriteCount: 0,
					sourceFrameInScreen: sourceFrame,
					grabPointInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY),
					currentCursorInScreen: NSPoint(x: sourceFrame.midX, y: sourceFrame.midY)
				)
			}
			precondition(waitUntil(timeout: 0.6) { startedRapidRedrag })
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
			precondition(sidebar.dragPreviewController.isVisible && sidebar.dragPreviewController.isPanelOrderedFront,
			             "deferred order-out from prior landing generation must never hide a rapid re-drag preview")
			sidebar.dragPreviewController.hideImmediately()
		}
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

	static func testCriticallyDampedSpringsStraightLineLandingZeroTeleportAndWideSidebarPill() {
		// 1. Floating sidebar slide CASpringAnimation must be critically damped (damping == 2 * sqrt(m * k)) with full settling duration.
		let floatingSpring = SidebarContainerView.floatingSidebarSlideSpringAnimation(from: -276, to: 0)
		let expectedCriticalDamping = 2.0 * sqrt(floatingSpring.mass * floatingSpring.stiffness)
		precondition(abs(floatingSpring.damping - expectedCriticalDamping) < 0.001,
		             "floating sidebar slide spring must be critically damped (damping=\(floatingSpring.damping), expected=\(expectedCriticalDamping))")
		precondition(floatingSpring.duration >= floatingSpring.settlingDuration - 0.001,
		             "floating sidebar spring duration must cover settlingDuration without early cut-off")

		// 2. Critically-damped landing progress must be strictly monotonic in [0, 1] with zero overshoot.
		var previousProgress: CGFloat = 0
		for step in 1...60 {
			let elapsed = Double(step) * 0.01
			let progress = DragPreviewPanelController.criticallyDampedProgress(elapsed: elapsed, response: 0.22)
			precondition(progress >= previousProgress && progress <= 1.0,
			             "critically-damped landing progress must remain monotonic with zero bounce (t=\(elapsed), p=\(progress))")
			previousProgress = progress
		}
		precondition(previousProgress > 0.99, "critically-damped progress must settle cleanly within 0.6s")

		// 3. Display-pixel alignment preserves 0.5pt Retina pixels instead of snapping to whole points.
		let retinaOrigin = DragPreviewPanelController.pixelAlignedOrigin(
			forCenter: NSPoint(x: 300.5, y: 200.5),
			panelSize: NSSize(width: 480, height: 148),
			backingScaleFactor: 2.0
		)
		precondition(abs(retinaOrigin.x - 60.5) < 0.001 && abs(retinaOrigin.y - 126.5) < 0.001,
		             "pixelAlignedOrigin at 2x Retina must preserve 0.5pt physical pixels (got \(retinaOrigin))")

		// 4. Wide sidebar pill width must NOT be artificially clamped at 268pt.
		let wideTabMetrics = DragPreviewPanelController.metrics(
			for: .tabPill,
			sidebarWidth: 360,
			sourceWidth: 348,
			favoriteCount: 0,
			isDraggedFavorite: false
		)
		precondition(abs(wideTabMetrics.width - 348) < 0.5,
		             "wide sidebar tab pill must match actual row width without 268pt clamp (got \(wideTabMetrics.width))")

		// 5. Screen-space grab offset scales and clamps smoothly across folder/split/favorite zones without ±110pt swerves.
		let sourceSize = NSSize(width: 240, height: 36)
		let farRightGrab = CGSize(width: -108, height: 0)
		let tabMetrics = DragPreviewPanelController.metrics(
			for: .tabPill, sidebarWidth: 252, sourceWidth: 240, favoriteCount: 3, isDraggedFavorite: false
		)
		let standardGrab = DragPreviewPanelController.resolvedGrabOffsetInScreen(
			rawGrabOffset: farRightGrab,
			sourceSize: sourceSize,
			cardMetrics: tabMetrics,
			cardScale: DragPreviewPanelController.resolvedScale(for: .standard, isLifted: true)
		)
		let folderGrab = DragPreviewPanelController.resolvedGrabOffsetInScreen(
			rawGrabOffset: farRightGrab,
			sourceSize: sourceSize,
			cardMetrics: tabMetrics,
			cardScale: DragPreviewPanelController.resolvedScale(for: .intoFolder, isLifted: true)
		)
		precondition(folderGrab.width < -50 && abs(folderGrab.width - standardGrab.width) < 30,
		             "passing a folder must smoothly tighten grab offset instead of snapping 108pt sideways (std=\(standardGrab.width), folder=\(folderGrab.width))")

		// 6. Zero teleport on drag start across tab, folder, favorite, and split segment + dead-straight landing flight.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 680),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let controller = DragPreviewPanelController()
		controller.landingDuration = 0.08
		let testCases: [(SidebarDragPreviewStyle, NSRect, CGSize, Bool, Bool)] = [
			(.tabPill, NSRect(x: -3980, y: -3600, width: 240, height: 36), CGSize(width: 80, height: 6), false, false),
			(.folderPill, NSRect(x: -3980, y: -3650, width: 240, height: 36), CGSize(width: -70, height: -4), true, false),
			(.favoriteTile, NSRect(x: -3980, y: -3500, width: 76, height: 48), CGSize(width: 22, height: 10), false, true),
			(.splitHalf, NSRect(x: -3980, y: -3700, width: 116, height: 32), CGSize(width: -36, height: 5), false, false)
		]
		for (style, sourceRect, grabDeltaFromMid, isFolder, isFavorite) in testCases {
			let grabPoint = NSPoint(
				x: sourceRect.midX + grabDeltaFromMid.width,
				y: sourceRect.midY + grabDeltaFromMid.height
			)
			let descriptor = DragPreviewItemDescriptor(
				favicon: nil,
				iconName: nil,
				title: "Item",
				isFolder: isFolder,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: isFavorite,
				activeTheme: .default,
				isDark: false
			)
			controller.beginPreview(
				in: window,
				descriptor: descriptor,
				initialStyle: style,
				sidebarWidth: 252,
				favoriteCount: 3,
				sourceFrameInScreen: sourceRect,
				grabPointInScreen: grabPoint,
				currentCursorInScreen: grabPoint
			)
			precondition(controller.cardOffsetInPanel == .zero)
			let panelFrame = controller.panelFrameInScreen
			precondition(
				abs(panelFrame.midX - sourceRect.midX) <= 1.0 && abs(panelFrame.midY - sourceRect.midY) <= 1.0,
				"drag start for \(style) must align card center directly on source frame with zero teleport (panelMid=(\(panelFrame.midX),\(panelFrame.midY)), sourceMid=(\(sourceRect.midX),\(sourceRect.midY)))"
			)
			controller.hideImmediately()
		}

		// Live diagonal landing flight must stay strictly on the straight line from startCenter to targetCenter.
		if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			let sourceRect = NSRect(x: -3960, y: -3520, width: 240, height: 36)
			let grabPoint = NSPoint(x: sourceRect.midX + 64, y: sourceRect.midY)
			let movedCursor = NSPoint(x: -3700, y: -3780)
			let descriptor = DragPreviewItemDescriptor(
				favicon: nil,
				iconName: nil,
				title: "Straight Flight",
				isFolder: false,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: false,
				activeTheme: .default,
				isDark: false
			)
			controller.beginPreview(
				in: window,
				descriptor: descriptor,
				initialStyle: .tabPill,
				sidebarWidth: 252,
				favoriteCount: 0,
				sourceFrameInScreen: sourceRect,
				grabPointInScreen: grabPoint,
				currentCursorInScreen: movedCursor
			)
			let startCenter = NSPoint(x: controller.panelFrameInScreen.midX, y: controller.panelFrameInScreen.midY)
			let targetRect = NSRect(x: -3960, y: -3620, width: 240, height: 36)
			let targetCenter = NSPoint(x: targetRect.midX, y: targetRect.midY)
			let lineDX = targetCenter.x - startCenter.x
			let lineDY = targetCenter.y - startCenter.y
			let lineLength = hypot(lineDX, lineDY)

			controller.landPreview(
				to: DragPreviewLandingTarget(
					frameInScreen: targetRect,
					mode: .landOnItem(itemID: UUID(), style: .tabPill, cornerRadius: SidebarAppearance.rowRadius, depth: 0),
					restingChrome: .transparentRow
				)
			)

			var maxPerpendicularError: CGFloat = 0
			var sawIntermediatePoint = false
			let deadline = Date(timeIntervalSinceNow: 0.6)
			while controller.isLanding && Date() < deadline {
				RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.008))
				if controller.isPanelOrderedFront {
					let cur = NSPoint(x: controller.panelFrameInScreen.midX, y: controller.panelFrameInScreen.midY)
					let distFromStart = hypot(cur.x - startCenter.x, cur.y - startCenter.y)
					if distFromStart > 5 && distFromStart < lineLength - 5 {
						sawIntermediatePoint = true
					}
					let cross = abs((cur.x - startCenter.x) * lineDY - (cur.y - startCenter.y) * lineDX)
					let perp = lineLength > 0 ? (cross / lineLength) : 0
					maxPerpendicularError = max(maxPerpendicularError, perp)
				}
			}
			precondition(!controller.isLanding, "diagonal landing flight must finish promptly")
			precondition(sawIntermediatePoint, "landing flight must animate across intermediate straight-line frames")
			precondition(maxPerpendicularError <= 1.0,
			             "landing trajectory must stay dead-straight with <=1pt pixel-quantization error (maxPerp=\(maxPerpendicularError))")
		}
	}
}
