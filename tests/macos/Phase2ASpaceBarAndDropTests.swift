import AppKit
import CoreGraphics
import Foundation
import QuartzCore

enum Phase2ASpaceBarAndDropTests {
	static func runAll() {
		testDropTargetSiblingMidpointHysteresis()
		testDropTargetFolderZonesAndCycleRejection()
		testDropTargetRowAndStageSplitZonesAndCap()
		testDropTargetInvalidFolderOverFavoritesAndTodayRejection()
		testDropTargetCrossProfileSpaceIconsAndResnapshotHysteresisLock()
		testSpaceBarThreeTierSlotGeometryAndDynamicTier3Reorder()
		testSpaceBarDragReorderClampingLockAndCommit()
		testSpaceBarInteractionsHoverPillLibraryPlusAndDropTargeting()
	}

	// MARK: - DropTargetEvaluator Tests

	static func testDropTargetSiblingMidpointHysteresis() {
		let profileID = UUID()
		let spaceID = UUID()
		let draggedID = UUID()
		let favA = UUID()
		let favB = UUID()
		let rowA = UUID()
		let rowB = UUID()
		let rowC = UUID()

		let payload = DragPayload(
			itemID: draggedID,
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .today
		)
		let snapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			favoritesRects: [
				.init(itemID: favA, rect: CGRect(x: 8, y: 44, width: 100, height: 48)),
				.init(itemID: favB, rect: CGRect(x: 116, y: 44, width: 100, height: 48)),
			],
			treeDocumentRows: [
				.init(itemID: rowA, kind: .tab, section: .today, rect: CGRect(x: 8, y: 140, width: 220, height: 36)),
				.init(itemID: rowB, kind: .tab, section: .today, rect: CGRect(x: 8, y: 176, width: 220, height: 36)),
				.init(itemID: rowC, kind: .tab, section: .today, rect: CGRect(x: 8, y: 212, width: 220, height: 36)),
			]
		)

		// Center X (hFrac = 0.5) stays in vertical reorder band (outside 30% split edges).
		let centerX: CGFloat = 118
		let midYRowA: CGFloat = 158 // 140 + 18

		// Fresh evaluation above midpoint -> rowBefore(rowA).
		let initial = DropTargetEvaluator.evaluate(
			point: CGPoint(x: centerX, y: midYRowA - 5),
			payload: payload,
			snapshot: snapshot,
			previousTarget: nil,
			hysteresisLockActive: false
		)
		precondition(initial == .rowBefore(rowA), "pointer above row midpoint must evaluate to rowBefore")

		// Moving 3pt past midpoint (< 4pt hysteresis) holds rowBefore(rowA).
		let heldBefore = DropTargetEvaluator.evaluate(
			point: CGPoint(x: centerX, y: midYRowA + 3.0),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .rowBefore(rowA),
			hysteresisLockActive: false
		)
		precondition(heldBefore == .rowBefore(rowA), "4pt midpoint hysteresis must hold rowBefore within +3pt")

		// Crossing 4.5pt past midpoint flips to rowAfter(rowA).
		let flippedAfter = DropTargetEvaluator.evaluate(
			point: CGPoint(x: centerX, y: midYRowA + 4.5),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .rowBefore(rowA),
			hysteresisLockActive: false
		)
		precondition(flippedAfter == .rowAfter(rowA), "crossing beyond 4pt hysteresis must flip to rowAfter")

		// Jittering back 3pt above midpoint holds rowAfter(rowA).
		let heldAfter = DropTargetEvaluator.evaluate(
			point: CGPoint(x: centerX, y: midYRowA - 3.0),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .rowAfter(rowA),
			hysteresisLockActive: false
		)
		precondition(heldAfter == .rowAfter(rowA), "4pt midpoint hysteresis must hold rowAfter within -3pt")

		// Crossing rowA/rowB seam (y = 176) by 2pt holds rowAfter(rowA) without seam flicker.
		let acrossSeam = DropTargetEvaluator.evaluate(
			point: CGPoint(x: centerX, y: 178.0),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .rowAfter(rowA),
			hysteresisLockActive: false
		)
		precondition(acrossSeam == .rowAfter(rowA), "row seam hysteresis must prevent flicker between rowAfter(A) and rowBefore(B)")

		// Favorites horizontal 4pt midpoint hysteresis (favA midX = 58).
		let favHeldBefore = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 61.0, y: 68),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .favoriteBefore(favA),
			hysteresisLockActive: false
		)
		precondition(favHeldBefore == .favoriteBefore(favA), "favorites horizontal 4pt hysteresis must hold favoriteBefore")

		let favFlippedAfter = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 63.0, y: 68),
			payload: payload,
			snapshot: snapshot,
			previousTarget: .favoriteBefore(favA),
			hysteresisLockActive: false
		)
		precondition(favFlippedAfter == .favoriteAfter(favA), "crossing favorite midpoint + 4pt must flip to favoriteAfter")
	}

	static func testDropTargetFolderZonesAndCycleRejection() {
		let profileID = UUID()
		let spaceID = UUID()
		let draggedTabID = UUID()
		let collapsedFolderID = UUID()
		let expandedFolderID = UUID()
		let childFolderID = UUID()
		let grandchildTabID = UUID()

		let snapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			treeDocumentRows: [
				.init(
					itemID: collapsedFolderID,
					kind: .folder,
					section: .pinned,
					isCollapsed: true,
					rect: CGRect(x: 8, y: 100, width: 220, height: 40)
				),
				.init(
					itemID: expandedFolderID,
					kind: .folder,
					section: .pinned,
					isCollapsed: false,
					firstChildID: childFolderID,
					rect: CGRect(x: 8, y: 140, width: 220, height: 40)
				),
				.init(
					itemID: childFolderID,
					kind: .folder,
					section: .pinned,
					parentFolderID: expandedFolderID,
					depth: 1,
					isCollapsed: false,
					firstChildID: grandchildTabID,
					rect: CGRect(x: 22, y: 180, width: 206, height: 40)
				),
				.init(
					itemID: grandchildTabID,
					kind: .tab,
					section: .pinned,
					parentFolderID: childFolderID,
					depth: 2,
					rect: CGRect(x: 36, y: 220, width: 192, height: 36)
				),
			]
		)

		let tabPayload = DragPayload(
			itemID: draggedTabID,
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned
		)

		// 25% / 50% / 25% zones on collapsed folder [100..140] -> [100..110), [110..130], (130..140].
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 105),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(collapsedFolderID),
			"top 25% of folder row must target rowBefore"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 120),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .intoFolder(collapsedFolderID),
			"middle 50% of folder row must target intoFolder"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 135),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowAfter(collapsedFolderID),
			"bottom 25% of collapsed folder row must target rowAfter"
		)

		// Bottom 25% of expanded folder targets before its first child.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 175),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(childFolderID),
			"bottom 25% of expanded folder must insert before its first child"
		)

		// Self-drop and descendant-folder cycle rejection when dragging expandedFolderID.
		let folderPayload = DragPayload(
			itemID: expandedFolderID,
			itemKind: .folder,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned,
			descendantIDs: [childFolderID, grandchildTabID]
		)

		for y in [CGFloat(145), 160, 175] {
			precondition(
				DropTargetEvaluator.evaluate(
					point: CGPoint(x: 118, y: y),
					payload: folderPayload,
					snapshot: snapshot,
					previousTarget: nil,
					hysteresisLockActive: false
				) == nil,
				"folder must reject dropping onto itself at y=\(y)"
			)
		}
		for y in [CGFloat(185), 200, 215] {
			precondition(
				DropTargetEvaluator.evaluate(
					point: CGPoint(x: 118, y: y),
					payload: folderPayload,
					snapshot: snapshot,
					previousTarget: nil,
					hysteresisLockActive: false
				) == nil,
				"folder must reject dropping onto or into its own descendant folder at y=\(y)"
			)
		}
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 238),
				payload: folderPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"folder must reject dropping onto a descendant tab"
		)

		// Dragging expandedFolderID into an unrelated sibling folder IS allowed.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 118, y: 120),
				payload: folderPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .intoFolder(collapsedFolderID),
			"folder must be allowed to drop into an unrelated sibling folder"
		)
	}

	static func testDropTargetRowAndStageSplitZonesAndCap() {
		let profileID = UUID()
		let spaceID = UUID()
		let draggedTabID = UUID()
		let draggedFolderID = UUID()
		let singleTabID = UUID()
		let split3GroupID = UUID()
		let split3A = UUID()
		let split3B = UUID()
		let split3C = UUID()
		let split4GroupID = UUID()
		let split4A = UUID()
		let split4B = UUID()
		let split4C = UUID()
		let split4D = UUID()
		let stagePane2ID = UUID()
		let stagePane4ID = UUID()

		let snapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			treeDocumentRows: [
				.init(itemID: singleTabID, kind: .tab, section: .today, rect: CGRect(x: 0, y: 100, width: 200, height: 36)),
				.init(
					itemID: split3A,
					kind: .tab,
					section: .today,
					splitGroupID: split3GroupID,
					splitMemberIDs: [split3A, split3B, split3C],
					rect: CGRect(x: 0, y: 140, width: 200, height: 36)
				),
				.init(
					itemID: split4A,
					kind: .tab,
					section: .today,
					splitGroupID: split4GroupID,
					splitMemberIDs: [split4A, split4B, split4C, split4D],
					rect: CGRect(x: 0, y: 180, width: 200, height: 36)
				),
			],
			stagePaneRects: [
				.init(paneItemID: stagePane2ID, splitGroupID: split3GroupID, currentPaneCount: 3, rect: CGRect(x: 300, y: 0, width: 500, height: 600)),
				.init(paneItemID: stagePane4ID, splitGroupID: split4GroupID, currentPaneCount: 4, rect: CGRect(x: 800, y: 0, width: 500, height: 600)),
			]
		)

		let tabPayload = DragPayload(
			itemID: draggedTabID,
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .today
		)

		// 30% row split edges on singleTabID [0..200] -> <=60 leading, >=140 trailing.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 30, y: 118),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowSplit(targetID: singleTabID, edge: .leading, slotIndex: 0),
			"leading 30% of tab row must trigger leading rowSplit"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 170, y: 118),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowSplit(targetID: singleTabID, edge: .trailing, slotIndex: 1),
			"trailing 30% of tab row must trigger trailing rowSplit"
		)
		// Top/bottom edge of row stays reorder even within 30% X.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 20, y: 103),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(singleTabID),
			"top vertical margin of row must remain reorder"
		)

		// 3-pane split row (< 4 panes) still accepts a 4th split pane.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 180, y: 158),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowSplit(targetID: split3A, edge: .trailing, slotIndex: 3),
			"3-pane split row must allow adding a 4th pane"
		)

		// 4-pane split row (at cap) must NOT split; falls back to reorder.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 180, y: 192),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(split4A),
			"4-pane split row at cap must reject split and fall back to reorder"
		)

		// Same split-group member must not split with its own group.
		let sameGroupTab = DragPayload(
			itemID: UUID(),
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .today,
			sourceSplitGroupID: split3GroupID
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 30, y: 152),
				payload: sameGroupTab,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(split3A),
			"tab from same split group must not create a duplicate split target"
		)

		// 22% stage split zones on stagePane2ID [300..800] (width 500 -> <= 410 leading, >= 690 trailing).
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 350, y: 300),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .stageSplit(paneItemID: stagePane2ID, edge: .leading),
			"leading 22% of stage pane (< 4 panes) must target leading stageSplit"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 740, y: 300),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .stageSplit(paneItemID: stagePane2ID, edge: .trailing),
			"trailing 22% of stage pane (< 4 panes) must target trailing stageSplit"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 550, y: 300),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"center of stage pane outside 22% edges must return nil"
		)

		// Stage pane already at 4-pane cap must reject split.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 820, y: 300),
				payload: tabPayload,
				snapshot: snapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"stage pane at 4-pane cap must reject stageSplit"
		)

		// Folders must NEVER split rows or stage panes.
		let folderPayload = DragPayload(
			itemID: draggedFolderID,
			itemKind: .folder,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned
		)
		let pinnedTabSnapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			treeDocumentRows: [
				.init(itemID: singleTabID, kind: .tab, section: .pinned, rect: CGRect(x: 0, y: 100, width: 200, height: 36)),
			],
			stagePaneRects: snapshot.stagePaneRects
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 20, y: 112),
				payload: folderPayload,
				snapshot: pinnedTabSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .rowBefore(singleTabID),
			"dragging a folder over a pinned tab's 30% edge must reorder, never split"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 350, y: 300),
				payload: folderPayload,
				snapshot: pinnedTabSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"dragging a folder over stage split zone must always be rejected"
		)
	}

	static func testDropTargetInvalidFolderOverFavoritesAndTodayRejection() {
		let profileID = UUID()
		let spaceID = UUID()
		let favID = UUID()
		let todayTabID = UUID()
		let folderID = UUID()
		let tabID = UUID()

		let populatedSnapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			favoritesRects: [.init(itemID: favID, rect: CGRect(x: 8, y: 40, width: 100, height: 48))],
			spaceHeaderRect: CGRect(x: 8, y: 96, width: 224, height: 30),
			treeDocumentRows: [
				.init(itemID: todayTabID, kind: .tab, section: .today, rect: CGRect(x: 8, y: 160, width: 224, height: 36)),
			],
			dividerRect: CGRect(x: 8, y: 136, width: 224, height: 20)
		)
		let emptyFavSnapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			favoritesRects: [],
			emptyFavoritesZoneRect: CGRect(x: 8, y: 40, width: 224, height: 56),
			spaceHeaderRect: CGRect(x: 8, y: 100, width: 224, height: 30)
		)

		let folderPayload = DragPayload(
			itemID: folderID,
			itemKind: .folder,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned
		)
		let tabPayload = DragPayload(
			itemID: tabID,
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .today
		)

		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 30, y: 64),
				payload: folderPayload,
				snapshot: populatedSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"folder dropped over populated Favorites must be rejected"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 64),
				payload: folderPayload,
				snapshot: emptyFavSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"folder dropped over empty Favorites reveal zone must be rejected"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 176),
				payload: folderPayload,
				snapshot: populatedSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"folder dropped over Today tab row must be rejected"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 152),
				payload: folderPayload,
				snapshot: populatedSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"folder dropped over Today half of divider must be rejected"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 140),
				payload: folderPayload,
				snapshot: populatedSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .sectionEnd(section: .pinned, parentFolderID: nil),
			"folder dropped over Pinned half of divider must target pinned section end"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 110),
				payload: folderPayload,
				snapshot: populatedSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .spaceHeader,
			"pinned folder dropped over Space header must target spaceHeader"
		)

		// Tabs are accepted on empty Favorites zone and Space header.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 100, y: 64),
				payload: tabPayload,
				snapshot: emptyFavSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .favoriteAppend(profileID: profileID),
			"tab dropped over revealed empty Favorites zone must resolve profile-scoped favoriteAppend"
		)
	}

	static func testDropTargetCrossProfileSpaceIconsAndResnapshotHysteresisLock() {
		let profileA = UUID()
		let profileB = UUID()
		let spaceA1 = UUID()
		let spaceA2 = UUID()
		let spaceB1 = UUID()
		let tabID = UUID()
		let folderID = UUID()
		let favID = UUID()
		let rowA = UUID()
		let rowB = UUID()

		let baseSnapshot = RestingGeometrySnapshot(
			activeProfileID: profileA,
			activeSpaceID: spaceA1,
			treeDocumentRows: [
				.init(itemID: rowA, kind: .tab, section: .pinned, rect: CGRect(x: 8, y: 120, width: 224, height: 36)),
				.init(itemID: rowB, kind: .tab, section: .pinned, rect: CGRect(x: 8, y: 156, width: 224, height: 36)),
			],
			spaceBarSlots: [
				.init(spaceID: spaceA1, profileID: profileA, isActive: true, rect: CGRect(x: 42, y: 560, width: 28, height: 28)),
				.init(spaceID: spaceA2, profileID: profileA, isActive: false, rect: CGRect(x: 72, y: 560, width: 28, height: 28)),
				.init(spaceID: spaceB1, profileID: profileB, isActive: false, rect: CGRect(x: 102, y: 560, width: 28, height: 28)),
			]
		)

		let tabPayload = DragPayload(
			itemID: tabID,
			itemKind: .tab,
			sourceProfileID: profileA,
			sourceSpaceID: spaceA1,
			sourceSection: .today
		)
		let folderPayload = DragPayload(
			itemID: folderID,
			itemKind: .folder,
			sourceProfileID: profileA,
			sourceSpaceID: spaceA1,
			sourceSection: .pinned
		)
		let favPayload = DragPayload(
			itemID: favID,
			itemKind: .tab,
			sourceProfileID: profileA,
			sourceSpaceID: nil,
			sourceSection: .favorite
		)

		// Dropping non-Favorite item onto its own source Space icon is a no-op (nil).
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 56, y: 574),
				payload: tabPayload,
				snapshot: baseSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == nil,
			"dropping tab onto its own source Space icon must return nil"
		)

		// Dropping Favorite onto Space A1 icon is allowed (moves Favorite into Space A1).
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 56, y: 574),
				payload: favPayload,
				snapshot: baseSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .spaceIcon(spaceID: spaceA1, targetProfileID: profileA, isCrossProfile: false),
			"dropping Favorite onto active Space icon must resolve same-profile spaceIcon target"
		)

		// Same-profile inactive Space icon vs cross-profile inactive Space icon for both tabs and folders.
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 86, y: 574),
				payload: tabPayload,
				snapshot: baseSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .spaceIcon(spaceID: spaceA2, targetProfileID: profileA, isCrossProfile: false),
			"tab over same-profile inactive Space icon must report isCrossProfile == false"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 116, y: 574),
				payload: tabPayload,
				snapshot: baseSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .spaceIcon(spaceID: spaceB1, targetProfileID: profileB, isCrossProfile: true),
			"tab over different-profile Space icon must report isCrossProfile == true"
		)
		precondition(
			DropTargetEvaluator.evaluate(
				point: CGPoint(x: 116, y: 574),
				payload: folderPayload,
				snapshot: baseSnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			) == .spaceIcon(spaceID: spaceB1, targetProfileID: profileB, isCrossProfile: true),
			"folder over different-profile Space icon must resolve cross-profile spaceIcon target"
		)

		// Explicit re-snapshot + 120ms hysteresis lock gate.
		var gate = SnapshotHysteresisGate()
		gate.recordResnapshot(trigger: .spaceBarSpringLoad(spaceID: spaceB1), at: 10.0)
		precondition(gate.isLockActive(at: 10.05), "hysteresis lock must remain active within 120ms window")
		precondition(!gate.isLockActive(at: 10.13), "hysteresis lock must expire after 120ms")

		let resnapshotted = baseSnapshot.withResnapshot(
			trigger: .emptyFavoritesReveal,
			emptyFavoritesZoneRect: .some(CGRect(x: 8, y: 44, width: 224, height: 56))
		)
		precondition(resnapshotted.revision == baseSnapshot.revision + 1)
		precondition(resnapshotted.lastResnapshotTrigger == .emptyFavoritesReveal)

		// While hysteresisLockActive == true, a valid previousTarget holds steady even if pointer is elsewhere.
		let lockedTarget = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 118, y: 185),
			payload: tabPayload,
			snapshot: resnapshotted,
			previousTarget: .rowBefore(rowA),
			hysteresisLockActive: true
		)
		precondition(lockedTarget == .rowBefore(rowA), "active 120ms hysteresis lock must hold valid previousTarget steady")

		// Once lock expires, evaluation tracks the live pointer again.
		let unlockedTarget = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 118, y: 185),
			payload: tabPayload,
			snapshot: resnapshotted,
			previousTarget: .rowBefore(rowA),
			hysteresisLockActive: false
		)
		precondition(unlockedTarget == .rowAfter(rowB), "after hysteresis lock expires, evaluator must track live pointer")
	}

	// MARK: - SpaceBarView Tests

	static func testSpaceBarThreeTierSlotGeometryAndDynamicTier3Reorder() {
		let ids = (0..<8).map { _ in UUID() }

		// Tier 1 (wide: 8 * 28 + 7 * 2 = 238 <= 280): all full-sized, no dots.
		let (wideLayout, wideSlots) = SpaceBarView.computeSlotFrames(
			orderedSpaceIDs: ids,
			activeSpaceID: ids[2],
			availableWidth: 280
		)
		precondition(wideSlots.count == 8 && wideLayout.compactAsDot.allSatisfy { !$0 })
		precondition(wideSlots.allSatisfy { $0.frame.width == SpaceBarView.spaceButtonSize && !$0.compactAsDot })
		precondition(wideSlots.last!.frame.maxX <= 280.01)

		// Tier 2 (medium: 180pt fits 8 * 20 = 160 <= 180 < 238): compact uniform icons, no dots.
		let (medLayout, medSlots) = SpaceBarView.computeSlotFrames(
			orderedSpaceIDs: ids,
			activeSpaceID: ids[2],
			availableWidth: 180
		)
		precondition(medSlots.count == 8 && medLayout.compactAsDot.allSatisfy { !$0 })
		precondition(medSlots.allSatisfy { $0.frame.width >= 20 && $0.frame.width < SpaceBarView.spaceButtonSize })
		precondition(medSlots.last!.frame.maxX <= 180.01)

		// Tier 3 (narrow: 110pt < 8 * 20 = 160): ONLY active Space full-sized, inactive Spaces are dots.
		let (_, narrowSlots) = SpaceBarView.computeSlotFrames(
			orderedSpaceIDs: ids,
			activeSpaceID: ids[2],
			availableWidth: 110
		)
		precondition(narrowSlots.count == 8)
		precondition(!narrowSlots[2].compactAsDot && narrowSlots[2].isActive)
		precondition(narrowSlots[2].frame.width > narrowSlots[0].frame.width)
		precondition(narrowSlots.enumerated().allSatisfy { idx, slot in idx == 2 || slot.compactAsDot })
		precondition(narrowSlots.last!.frame.maxX <= 110.01)

		// Dynamic Tier-3 reorder: dragging active Space right past multiple dots updates active slot centers cleanly.
		let activeID = ids[0]
		let (_, initialTier3Slots) = SpaceBarView.computeSlotFrames(
			orderedSpaceIDs: ids,
			activeSpaceID: activeID,
			availableWidth: 110
		)
		let stepRight = SpaceBarView.reorderedSpaceIDsDynamic(
			currentOrder: ids,
			activeSpaceID: activeID,
			draggedID: activeID,
			draggedCenterX: initialTier3Slots[3].frame.midX,
			availableWidth: 110
		)
		precondition(stepRight.stepDelta > 0, "dragging active Space right in Tier 3 must advance across dots")
		let newActiveIndex = stepRight.order.firstIndex(of: activeID)!
		let (_, postSwapSlots) = SpaceBarView.computeSlotFrames(
			orderedSpaceIDs: stepRight.order,
			activeSpaceID: activeID,
			availableWidth: 110
		)
		precondition(
			!postSwapSlots[newActiveIndex].compactAsDot && postSwapSlots[0].compactAsDot,
			"Tier-3 dynamic slot frames must follow active Space to its new index"
		)

		// Anti-oscillation on asymmetric Tier-3 pair: drag narrow inactive dot left past wider active Space.
		let dotID = ids[1]
		let pairLeft = initialTier3Slots[0].frame
		let pairRight = initialTier3Slots[1].frame
		let pairMid = (pairLeft.minX + pairRight.maxX) * 0.5
		let pairSpan = (pairLeft.width + pairRight.width) * 0.5
		let swapTriggerX = pairMid - pairSpan * SpaceBarView.spaceReorderHysteresisFraction - 1.0

		let dotSwappedLeft = SpaceBarView.reorderedSpaceIDsDynamic(
			currentOrder: ids,
			activeSpaceID: activeID,
			draggedID: dotID,
			draggedCenterX: swapTriggerX,
			availableWidth: 110
		)
		precondition(
			dotSwappedLeft.stepDelta == -1 && dotSwappedLeft.order[0] == dotID && dotSwappedLeft.order[1] == activeID,
			"dragging Tier-3 dot left past swap-invariant pair midpoint must swap with active Space"
		)

		// Holding pointer at exact same X after asymmetric swap must NOT ping-pong back!
		let holdAtSamePoint = SpaceBarView.reorderedSpaceIDsDynamic(
			currentOrder: dotSwappedLeft.order,
			activeSpaceID: activeID,
			draggedID: dotID,
			draggedCenterX: swapTriggerX,
			availableWidth: 110
		)
		precondition(
			holdAtSamePoint.stepDelta == 0 && holdAtSamePoint.order == dotSwappedLeft.order,
			"holding pointer at exact swap trigger X across uneven Tier-3 slots must never oscillate"
		)
	}

	static func testSpaceBarDragReorderClampingLockAndCommit() {
		let profile = ProfileRecord(engineKey: "p1", name: "Default", sortOrder: 0)
		let spaceA = SidebarSpaceItem(id: UUID(), profileID: profile.id, profileName: profile.name, name: "Work", iconName: "arc.terminal", theme: .default, isActive: true)
		let spaceB = SidebarSpaceItem(id: UUID(), profileID: profile.id, profileName: profile.name, name: "Personal", iconName: "arc.planet", theme: .default, isActive: false)
		let spaceC = SidebarSpaceItem(id: UUID(), profileID: profile.id, profileName: profile.name, name: "Music", iconName: "arc.music", theme: .default, isActive: false)
		let spaceD = SidebarSpaceItem(id: UUID(), profileID: profile.id, profileName: profile.name, name: "Docs", iconName: "arc.copy", theme: .default, isActive: false)

		let spy = SpaceBarDelegateSpy()
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 240, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
		sidebar.actionDelegate = spy
		window.contentView = sidebar

		var snapshot = SidebarSnapshot()
		snapshot.profiles = [profile]
		snapshot.activeProfile = profile
		snapshot.spaces = [spaceA, spaceB, spaceC, spaceD]
		snapshot.activeSpaceID = spaceA.id
		sidebar.update(snapshot)
		sidebar.layoutSubtreeIfNeeded()

		let bar = sidebar.spaceBarView
		precondition(bar.currentSlotFrames.count == 4, "SpaceBarView must materialize all 4 Space slots")

		// Begin drag on spaceA: dragged slot locks at 28pt with identity transform (no 1.06x bulge).
		precondition(bar.beginSpaceReorderDrag(spaceID: spaceA.id))
		guard let draggedView = bar.spacesTrackView.subviews.compactMap({ $0 as? SpaceBarSlotView }).first(where: { $0.spaceID == spaceA.id }) else {
			preconditionFailure("dragged SpaceBarSlotView must exist")
		}
		precondition(
			abs(draggedView.frame.width - SpaceBarView.spaceButtonSize) < 0.01 &&
			abs(draggedView.frame.height - SpaceBarView.spaceButtonSize) < 0.01,
			"dragged Space icon must stay locked at 28pt"
		)
		precondition(
			CATransform3DEqualToTransform(draggedView.layer?.transform ?? CATransform3DIdentity, CATransform3DIdentity),
			"dragged Space icon must have zero scale bulge"
		)

		// Extreme left and right translations strictly clamp inside Space bar slot bounds.
		let slotMinX = bar.currentSlotFrames.first!.frame.minX
		let slotMaxOriginX = bar.currentSlotFrames.last!.frame.maxX - SpaceBarView.spaceButtonSize
		bar.updateSpaceReorderDrag(translationX: -500)
		precondition(abs(bar.draggedOriginX - slotMinX) < 0.01, "extreme left drag must clamp to left bar bound")
		bar.updateSpaceReorderDrag(translationX: 500)
		precondition(abs(bar.draggedOriginX - slotMaxOriginX) < 0.01, "extreme right drag must clamp to right bar bound")
		precondition(bar.orderedSpaceIDs == [spaceB.id, spaceC.id, spaceD.id, spaceA.id],
		             "dragging first Space to far right must move it to end")

		// Cancel drag restores original order without invoking delegate.
		bar.endSpaceReorderDrag(commit: false)
		precondition(spy.reorderedSpaceIDs.isEmpty, "cancelled drag must not commit reorder")
		precondition(bar.orderedSpaceIDs == [spaceA.id, spaceB.id, spaceC.id, spaceD.id])

		// Commit drag invokes sidebarReorderSpaces with final order.
		precondition(bar.beginSpaceReorderDrag(spaceID: spaceA.id))
		bar.updateSpaceReorderDrag(translationX: SpaceBarView.spaceButtonStride * 1.4)
		bar.endSpaceReorderDrag(commit: true)
		precondition(
			spy.reorderedSpaceIDs == [[spaceB.id, spaceA.id, spaceC.id, spaceD.id]],
			"committed Space reorder must persist exact final ordering"
		)
	}

	static func testSpaceBarInteractionsHoverPillLibraryPlusAndDropTargeting() {
		let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let spaceA = SidebarSpaceItem(id: UUID(), profileID: profileA.id, profileName: profileA.name, name: "Work", iconName: "arc.terminal", theme: .default, isActive: true)
		let spaceB = SidebarSpaceItem(id: UUID(), profileID: profileB.id, profileName: profileB.name, name: "Home", iconName: "arc.planet", theme: .default, isActive: false)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://example.com", isLive: true, section: .today)
		let folderA = SidebarTreeNode(id: UUID(), kind: .folder, title: "Projects", isCollapsed: true, isLive: false, section: .pinned)

		let spy = SpaceBarDelegateSpy()
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 260, height: 640),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		sidebar.actionDelegate = spy
		sidebar.model.spaceSpringLoadDelay = 0.02
		sidebar.model.spaceSwitcherExitGraceDelay = 0.0
		window.contentView = sidebar

		var snapshot = SidebarSnapshot()
		snapshot.profiles = [profileA, profileB]
		snapshot.activeProfile = profileA
		snapshot.spaces = [spaceA, spaceB]
		snapshot.activeSpaceID = spaceA.id
		snapshot.pinnedNodes = [folderA]
		snapshot.todayNodes = [tabA]
		snapshot.workspaceItems = [
			SidebarItemRecord(id: folderA.id, profileID: profileA.id, spaceID: spaceA.id, section: .pinned, kind: .folder, title: "Projects"),
			SidebarItemRecord(id: tabA.id, profileID: profileA.id, spaceID: spaceA.id, section: .today, kind: .tab, title: "Docs", currentURL: "https://example.com"),
		]
		sidebar.update(snapshot)
		sidebar.layoutSubtreeIfNeeded()

		let bar = sidebar.spaceBarView

		// Space button frames reported immediately in top-down sidebar coordinates.
		precondition(sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceA.id] != nil)
		precondition(sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceB.id] != nil)

		// Library button click toggles Library and hides SpaceBarView; closing restores SpaceBarView.
		precondition(!bar.isHidden)
		bar.libraryButton.onClick?()
		RunLoop.main.run(until: Date())
		precondition(sidebar.model.isLibraryPresented && bar.isHidden, "opening Library must hide SpaceBarView")
		sidebar.model.toggleLibrary()
		RunLoop.main.run(until: Date())
		precondition(!sidebar.model.isLibraryPresented && !bar.isHidden, "closing Library must restore SpaceBarView")

		// Plus button toggles isPlusPopoverPresented and rotates + button; popoverDismissToken clears it.
		precondition(!sidebar.model.isPlusPopoverPresented)
		bar.plusButton.onClick?()
		RunLoop.main.run(until: Date())
		precondition(sidebar.model.isPlusPopoverPresented && bar.plusButton.isPresented)
		sidebar.model.popoverDismissToken &+= 1
		RunLoop.main.run(until: Date())
		precondition(!sidebar.model.isPlusPopoverPresented && !bar.plusButton.isPresented)

		// Creating-space mode hides Library and Plus buttons and blocks Space reorder drag.
		sidebar.model.beginCreateSpace()
		bar.syncFromModel()
		precondition(bar.libraryButton.isHidden && bar.plusButton.isHidden)
		precondition(!bar.beginSpaceReorderDrag(spaceID: spaceA.id))
		sidebar.model.cancelCreateSpace()
		bar.syncFromModel()
		precondition(!bar.libraryButton.isHidden && !bar.plusButton.isHidden)

		// Hover pill integration via AnchoredPanelPresenter.
		let slotAView = bar.spacesTrackView.subviews.compactMap { $0 as? SpaceBarSlotView }.first(where: { $0.spaceID == spaceA.id })!
		let pillModel = SidebarSpaceHoverPillModel(
			spaceName: spaceA.name,
			profileName: spaceA.profileName,
			shortcutKeycaps: SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: 0)
		)
		SidebarSpaceHoverPillController.shared.scheduleShow(
			ownerID: slotAView.hoverPillOwnerID,
			model: pillModel,
			anchorView: slotAView,
			delay: 0
		)
		precondition(SidebarSpaceHoverPillController.shared.isVisible && SidebarSpaceHoverPillController.shared.activeModel == pillModel)
		SidebarSpaceHoverPillController.shared.resetForTesting()

		// Drop-onto-Space-icon targeting: rejects own source Space, accepts tab & folder onto inactive Space B.
		let slotAFrame = bar.currentSlotFrames.first(where: { $0.spaceID == spaceA.id })!.frame
		let slotBFrame = bar.currentSlotFrames.first(where: { $0.spaceID == spaceB.id })!.frame
		let pointOverAInWindow = bar.spacesTrackView.convert(NSPoint(x: slotAFrame.midX, y: slotAFrame.midY), to: nil)
		let pointOverBInWindow = bar.spacesTrackView.convert(NSPoint(x: slotBFrame.midX, y: slotBFrame.midY), to: nil)

		_ = sidebar.model.beginNativeDrag(tabA.id)
		precondition(
			bar.handleItemDragUpdated(atWindowPoint: pointOverAInWindow).isEmpty,
			"dropping tab onto its own source Space icon must return empty drag operation"
		)
		precondition(
			bar.handleItemDragUpdated(atWindowPoint: pointOverBInWindow) == .move,
			"dropping tab onto inactive cross-profile Space icon must return .move"
		)
		precondition(sidebar.model.springLoadHoveredSpaceID == spaceB.id)
		precondition(bar.handleItemDragPerform(atWindowPoint: pointOverBInWindow))
		precondition(
			spy.movedToSpace.count == 1 && spy.movedToSpace[0].item == tabA.id && spy.movedToSpace[0].spaceID == spaceB.id,
			"performing drop onto Space B icon must delegate move to Space B"
		)

		// Folder drop onto inactive cross-profile Space B icon also succeeds into Pinned section.
		_ = sidebar.model.beginNativeDrag(folderA.id)
		precondition(bar.handleItemDragUpdated(atWindowPoint: pointOverBInWindow) == .move)
		precondition(bar.handleItemDragPerform(atWindowPoint: pointOverBInWindow))
		precondition(
			spy.movedToSpace.count == 2 &&
			spy.movedToSpace[1].item == folderA.id &&
			spy.movedToSpace[1].spaceID == spaceB.id &&
			spy.movedToSpace[1].section == .pinned,
			"folder dropped onto Space B icon must move into Space B's pinned section"
		)
	}
}

private final class SpaceBarDelegateSpy: SidebarActionDelegate {
	var selectedSpaces: [UUID] = []
	var reorderedSpaceIDs: [[UUID]] = []
	var movedToSpace: [(item: UUID, spaceID: UUID, section: SidebarSection)] = []

	func sidebarPerform(_ command: BrowserCommand) {}
	func sidebarSelectItem(_ itemID: UUID) {}
	func sidebarCloseItem(_ itemID: UUID) {}
	func sidebarReloadItem(_ itemID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {}
	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaces.append(spaceID)
	}
	func sidebarReorderSpaces(_ orderedSpaceIDs: [UUID]) {
		reorderedSpaceIDs.append(orderedSpaceIDs)
	}
	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {
		movedToSpace.append((itemID, spaceID, section))
	}
}
