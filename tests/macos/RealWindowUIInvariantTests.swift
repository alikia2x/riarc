import AppKit
import QuartzCore
import SwiftUI

// MARK: - Test Spies

private final class RealUIWindowCommandSpy: WindowCommandDelegate {
	var escapeHandledCount = 0
	var performedCommands: [BrowserCommand] = []
	var onHandleEscape: (() -> Bool)?

	func perform(_ command: BrowserCommand) {
		performedCommands.append(command)
	}

	func handleEscapeKey() -> Bool {
		if let onHandleEscape {
			let handled = onHandleEscape()
			if handled {
				escapeHandledCount += 1
			}
			return handled
		}
		escapeHandledCount += 1
		return true
	}
}

private final class RealUISidebarActionSpy: SidebarActionDelegate {
	var toggledPinnedCollapseSpaceIDs: [UUID] = []
	var reorderedSpaceIDs: [[UUID]] = []
	var selectedItemIDs: [UUID] = []
	var closedItemIDs: [UUID] = []
	var selectedSpaceIDs: [UUID] = []
	var onSelectSpace: ((UUID) -> Void)?

	func sidebarPerform(_ command: BrowserCommand) {}
	func sidebarSelectItem(_ itemID: UUID) { selectedItemIDs.append(itemID) }
	func sidebarCloseItem(_ itemID: UUID) { closedItemIDs.append(itemID) }
	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) { toggledPinnedCollapseSpaceIDs.append(spaceID) }
	func sidebarReorderSpaces(_ orderedIDs: [UUID]) { reorderedSpaceIDs.append(orderedIDs) }
	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaceIDs.append(spaceID)
		onSelectSpace?(spaceID)
	}
}

// MARK: - Real-Window UI Interaction & Rendered-Frame Invariant Suite

enum RealWindowUIInvariantTests {
	static func runAll() {
		testInvariant1_TabCloseRenderedFrameAndNonOverlap()
		testInvariant2_FavoritesGridStrictMax3ColumnsLayout()
		testInvariant3_SpaceHeaderFullRowClickAndHover()
		testInvariant4_IconAndEmojiPickerZeroOffsetCursorHitAlignment()
		testInvariant5_FolderDragSteadyScaleAndSpaceBarHysteresis()
		testInvariant6_CommandBarInstantPresentationAndFiveSeamCJKIME()
		testInvariant7_ModalAlertConstantScaleVerticalSlideAndFocusLockCleanup()
		testInvariant8_AnchoredKeyPanelSurvivalAndIconPickerEmojiResize()
		testInvariant9_FolderSpringLoadMidDragPreservesActiveDrag()
		testInvariant10_TrackpadSpaceSwipeConsumedIdleVisualCleanup()
		testInvariant11_DropIntoEmptyTodayOrBelowLastRowResolvesToSectionEnd()
		testInvariant12_PeekActionRailClickHitsButtonInsteadOfBackdrop()
		testInvariant13_InlineRenameResignsFirstResponderOnEnterAndEscape()
		testInvariant14_ExpandedFolderNeverWidensOutlineOrClipsRowPills()
		testInvariant15_FolderHoverPreviewAppearanceDwellCorridorAndPopOutAnimation()
		testInvariant16_InlineURLBarAndCommandBarSystemFrostedGlass()
		testInvariant17_TrackpadSwipeZeroVerticalOffsetAndBandIsolation()
	}

	// MARK: - Fixtures

	private static func makeSpace(
		id: UUID = UUID(),
		profileID: UUID = UUID(),
		name: String = "Work",
		iconName: String = "terminal",
		sortOrder: Int = 0
	) -> SpaceRecord {
		SpaceRecord(id: id, profileID: profileID, name: name, iconName: iconName, theme: .default, sortOrder: sortOrder)
	}

	private static func waitUntil(
		maxDuration: TimeInterval = 0.08,
		step: TimeInterval = 0.002,
		_ predicate: () -> Bool
	) -> Bool {
		let deadline = Date(timeIntervalSinceNow: maxDuration)
		while !predicate() && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: step))
		}
		return predicate()
	}

	// MARK: - Invariant 1: Tab-Close Rendered-Frame & Non-Overlap

	static func testInvariant1_TabCloseRenderedFrameAndNonOverlap() {
		let previousReduceMotion = ArcMotion.reduceMotionOverride
		ArcMotion.reduceMotionOverride = false
		defer { ArcMotion.reduceMotionOverride = previousReduceMotion }

		let driver = RealWindowTestDriver(size: NSSize(width: 280, height: 560))
		defer { driver.teardown() }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 560))
		let spy = RealUISidebarActionSpy()
		sidebar.actionDelegate = spy
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID, name: "Work")
		let spaceItem = SidebarSpaceItem(
			id: space.id,
			profileID: profileID,
			profileName: profile.name,
			name: space.name,
			iconName: space.iconName,
			theme: .default,
			isActive: true
		)
		let pinned = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Linear",
			urlString: "https://linear.app/", isLive: true, depth: 0, section: .pinned
		)
		let tab1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://alpha.example/", isLive: true, depth: 0, section: .today)
		let tab2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://beta.example/", isLive: true, depth: 0, section: .today)
		let tab3 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Gamma", urlString: "https://gamma.example/", isLive: true, depth: 0, section: .today)
		let tab4 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Delta", urlString: "https://delta.example/", isLive: true, depth: 0, section: .today)
		let tab5 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Epsilon", urlString: "https://epsilon.example/", isLive: true, depth: 0, section: .today)

		let initialSnapshot = SidebarSnapshot(
			activeItemID: tab2.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [pinned],
			todayNodes: [tab1, tab2, tab3, tab4, tab5],
			animated: true
		)
		sidebar.update(initialSnapshot)
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil { RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar) != nil },
			"SidebarContainerView must mount SidebarOutlineView inside NSHostingView<SidebarView>"
		)

		guard let containerBefore = RealWindowTestDriver.findSubview(ofType: SidebarOutlineContainerView.self, in: sidebar),
		      let outlineView = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar) else {
			preconditionFailure("Expected SidebarOutlineContainerView and SidebarOutlineView in SidebarContainerView")
		}
		precondition(
			waitUntil { outlineView.nodeStore.item(for: .tab(tab5.id)) != nil && outlineView.numberOfRows >= 7 },
			"Initial Today tabs must populate SidebarOutlineView"
		)
		driver.flushLayoutAndDisplay()

		let reloadsBefore = outlineView.fullReloadCount
		let tab2RowBefore = outlineView.row(forItem: outlineView.nodeStore.item(for: .tab(tab2.id))!)
		let tab3Item = outlineView.nodeStore.item(for: .tab(tab3.id))!
		let tab4Item = outlineView.nodeStore.item(for: .tab(tab4.id))!
		let tab5Item = outlineView.nodeStore.item(for: .tab(tab5.id))!
		let oldTab2Rect = outlineView.rect(ofRow: tab2RowBefore)
		let oldTab3Y = outlineView.rect(ofRow: outlineView.row(forItem: tab3Item)).minY
		let oldTab4Y = outlineView.rect(ofRow: outlineView.row(forItem: tab4Item)).minY
		let oldTab5Y = outlineView.rect(ofRow: outlineView.row(forItem: tab5Item)).minY

		// Part A: Close active middle Today tab (`tab2`), activating incoming `tab3`.
		var afterMiddleClose = initialSnapshot
		afterMiddleClose.activeItemID = tab3.id
		afterMiddleClose.todayNodes = [tab1, tab3, tab4, tab5]
		sidebar.update(afterMiddleClose)
		precondition(
			waitUntil { outlineView.nodeStore.item(for: .tab(tab2.id)) == nil },
			"Closing middle Today tab must remove tab2 from SidebarOutlineView"
		)

		let containerAfterMiddle = RealWindowTestDriver.findSubview(ofType: SidebarOutlineContainerView.self, in: sidebar)
		let outlineAfterMiddle = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar)
		precondition(containerAfterMiddle === containerBefore, "Tab close must never recreate SidebarOutlineContainerView")
		precondition(outlineAfterMiddle === outlineView, "Tab close must never recreate SidebarOutlineView")
		precondition(outlineView.fullReloadCount == reloadsBefore, "Middle tab close must keep fullReloadCount == 0 delta")
		precondition(outlineView.rowAnimator.isAnimating, "Middle tab close must start row animator")

		// Locate the real dying-row overlay view and its lockstep clip mask layer.
		let dyingOverlays = outlineView.subviews.filter { $0.layer?.animation(forKey: "sidebarOutlineDyingFadeOut") != nil }
		precondition(dyingOverlays.count == 1, "Closing one visible middle tab must attach exactly 1 dying overlay (got \(dyingOverlays.count))")
		let dyingOverlay = dyingOverlays[0]
		guard let dyingLayer = dyingOverlay.layer, let dyingMaskLayer = dyingLayer.mask else {
			preconditionFailure("Middle tab close dying overlay must attach a top-anchored clip mask layer")
		}
		precondition(
			abs(dyingOverlay.frame.minY - oldTab2Rect.minY) <= 0.5 && abs(dyingOverlay.frame.height - oldTab2Rect.height) <= 0.5,
			"Dying overlay frame must align with pre-close tab2 rect"
		)

		let tab3RowAfter = outlineView.row(forItem: tab3Item)
		let tab4RowAfter = outlineView.row(forItem: tab4Item)
		let tab5RowAfter = outlineView.row(forItem: tab5Item)
		guard let tab3RowView = outlineView.rowView(atRow: tab3RowAfter, makeIfNecessary: false),
		      let tab4RowView = outlineView.rowView(atRow: tab4RowAfter, makeIfNecessary: false),
		      let tab5RowView = outlineView.rowView(atRow: tab5RowAfter, makeIfNecessary: false),
		      let tab3Layer = tab3RowView.layer,
		      let tab4Layer = tab4RowView.layer,
		      let tab5Layer = tab5RowView.layer else {
			preconditionFailure("Surviving rows below closed tab must have live NSTableRowView layers")
		}

		let finalTab3Y = outlineView.rect(ofRow: tab3RowAfter).minY
		let finalTab4Y = outlineView.rect(ofRow: tab4RowAfter).minY
		let finalTab5Y = outlineView.rect(ofRow: tab5RowAfter).minY
		let sampleTimesMs: [Double] = [0, 17, 33, 50, 67, 100, 150]

		var prevTab3Y = CGFloat.greatestFiniteMagnitude
		var prevTab4Y = CGFloat.greatestFiniteMagnitude
		var prevTab5Y = CGFloat.greatestFiniteMagnitude
		var prevDyingOpacity: CGFloat = 2.0

		for ms in sampleTimesMs {
			let t = ms / 1000.0
			let dyingOpacity = RealWindowTestDriver.evaluateScalarAnimation(
				on: dyingLayer,
				keyPath: "opacity",
				at: t,
				modelValue: CGFloat(dyingLayer.opacity)
			)
			let maskHeight = RealWindowTestDriver.evaluateScalarAnimation(
				on: dyingMaskLayer,
				keyPath: "bounds.size.height",
				at: t,
				modelValue: dyingMaskLayer.bounds.size.height
			)
			let tab3DeltaY = RealWindowTestDriver.evaluateTransformAnimation(on: tab3Layer, at: t).m42
			let tab4DeltaY = RealWindowTestDriver.evaluateTransformAnimation(on: tab4Layer, at: t).m42
			let tab5DeltaY = RealWindowTestDriver.evaluateTransformAnimation(on: tab5Layer, at: t).m42

			let tab3VisY = finalTab3Y + tab3DeltaY
			let tab4VisY = finalTab4Y + tab4DeltaY
			let tab5VisY = finalTab5Y + tab5DeltaY

			// (b) Zero vertical overlap (<= 0.5pt) between dying row's clipped visible rect and incoming active row.
			let dyingVisibleMaxY = dyingOverlay.frame.minY + max(0, maskHeight)
			let verticalOverlap = dyingVisibleMaxY - tab3VisY
			if ms >= 17 && ms <= 67 {
				precondition(
					verticalOverlap <= 0.5,
					"At t=\(Int(ms))ms, dying row visible maxY (\(dyingVisibleMaxY)) overlapped incoming active row minY (\(tab3VisY)) by \(verticalOverlap)pt (> 0.5pt)"
				)
			}
			precondition(
				dyingOpacity <= prevDyingOpacity + 0.001,
				"Dying row opacity must decrease monotonically (t=\(Int(ms))ms: \(dyingOpacity) > \(prevDyingOpacity))"
			)
			prevDyingOpacity = dyingOpacity

			// (c) Monotonic upward motion for every surviving row below the closed tab.
			precondition(tab3VisY <= prevTab3Y + 0.001, "tab3 must slide monotonically upward at t=\(Int(ms))ms")
			precondition(tab4VisY <= prevTab4Y + 0.001, "tab4 must slide monotonically upward at t=\(Int(ms))ms")
			precondition(tab5VisY <= prevTab5Y + 0.001, "tab5 must slide monotonically upward at t=\(Int(ms))ms")
			prevTab3Y = tab3VisY
			prevTab4Y = tab4VisY
			prevTab5Y = tab5VisY

			if ms == 0 {
				precondition(abs(tab3VisY - oldTab3Y) <= 0.5, "tab3 must start at old Y (\(oldTab3Y)), got \(tab3VisY)")
				precondition(abs(tab4VisY - oldTab4Y) <= 0.5, "tab4 must start at old Y (\(oldTab4Y)), got \(tab4VisY)")
				precondition(abs(tab5VisY - oldTab5Y) <= 0.5, "tab5 must start at old Y (\(oldTab5Y)), got \(tab5VisY)")
			} else if ms == 150 {
				precondition(abs(tab3VisY - finalTab3Y) <= 0.5, "tab3 must land at final Y (\(finalTab3Y)), got \(tab3VisY)")
				precondition(abs(tab4VisY - finalTab4Y) <= 0.5, "tab4 must land at final Y (\(finalTab4Y)), got \(tab4VisY)")
				precondition(abs(tab5VisY - finalTab5Y) <= 0.5, "tab5 must land at final Y (\(finalTab5Y)), got \(tab5VisY)")
				precondition(dyingOpacity <= 0.001, "Dying row must be fully faded out by 150ms")
			}

			// Render real composited frame at t and verify pixel invariants.
			let frameRep = RealWindowTestDriver.captureAnimatedLayerBitmap(of: outlineView, at: t)
			if ms == 17 {
				// (a) Count rendered active-pill backgrounds across all visible tab rows AND dying row band.
				// Probe the trailing pill background strip (away from short titles & left favicon).
				let probeWidth: CGFloat = 24
				let probeX = outlineView.bounds.width - SidebarAppearance.outerHorizontalPadding - 36
				var renderedPillRowIndices: [Int] = []
				for row in 0..<outlineView.numberOfRows {
					guard let item = outlineView.item(atRow: row) as? OutlineRowItem,
					      case .tab = item.node,
					      let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) else { continue }
					let rowDeltaY = rowView.layer.map {
						RealWindowTestDriver.evaluateTransformAnimation(on: $0, at: t).m42
					} ?? 0
					let rowRect = outlineView.rect(ofRow: row)
					let pillBand = NSRect(
						x: probeX,
						y: rowRect.minY + rowDeltaY + 10,
						width: probeWidth,
						height: max(4, rowRect.height - 20)
					)
					let avgA = RealWindowTestDriver.averageAlpha(
						in: frameRep,
						rectInView: pillBand,
						viewBounds: outlineView.bounds,
						isFlipped: outlineView.isFlipped
					)
					if avgA >= 0.08 {
						renderedPillRowIndices.append(row)
					}
				}
				precondition(
					renderedPillRowIndices == [tab3RowAfter],
					"At t=17ms, exactly 1 active-pill background must render and it must be on newly active tab3 (row \(tab3RowAfter)), got rows \(renderedPillRowIndices)"
				)

				// Verify the dying row's unmasked top band has NO pill background alpha (stripped before snapshot).
				if maskHeight > 12 {
					let dyingTrailingStrip = NSRect(
						x: probeX,
						y: dyingOverlay.frame.minY + 4,
						width: probeWidth,
						height: min(10, maskHeight - 6)
					)
					let dyingPillAlpha = RealWindowTestDriver.averageAlpha(
						in: frameRep,
						rectInView: dyingTrailingStrip,
						viewBounds: outlineView.bounds,
						isFlipped: outlineView.isFlipped
					)
					precondition(
						dyingPillAlpha < 0.03,
						"Dying row overlay at t=17ms must not render a residual active pill (alpha=\(dyingPillAlpha))"
					)
				}
			}
		}

		// Mid-flight metadata + updateActiveSelection refresh must NOT cancel or reset the in-flight slide.
		let animGenMidFlight = outlineView.rowAnimator.generation
		sidebar.model.updateActiveSelection(SidebarActiveSelectionUpdate(
			activeItemID: tab3.id,
			hasActiveLiveTab: true,
			isActiveTabDevToolsOpen: false,
			isActiveTabInSplitView: false,
			canCreateSplit: true,
			activeSpace: space,
			activeSiteOrigin: "https://gamma.example",
			activeSitePermissions: [],
			locationURL: "https://gamma.example/live",
			locationFavicon: nil,
			canGoBack: false,
			canGoForward: false,
			isLoading: false,
			loadProgress: 1.0,
			zoomFactor: 1.0,
			commandBarFocusTarget: .none,
			isDeveloperModeEnabled: false,
			isCapturingPage: false,
			activeSecurityInfo: nil,
			animated: true
		))
		var titleRefresh = afterMiddleClose
		titleRefresh.todayNodes[1].title = "Gamma Live"
		sidebar.update(titleRefresh)
		driver.pumpMainRunLoop(for: 0.008)

		precondition(
			outlineView.rowAnimator.generation == animGenMidFlight && outlineView.rowAnimator.isAnimating,
			"Mid-flight updateActiveSelection and title refresh must not abort or restart tab-close animation"
		)
		precondition(
			RealWindowTestDriver.activeBasicAnimation(on: tab3Layer, keyPath: "transform.translation.y") != nil
				&& RealWindowTestDriver.activeBasicAnimation(on: tab4Layer, keyPath: "transform.translation.y") != nil,
			"Surviving rows must retain their monotonic slide animations after mid-flight metadata refresh"
		)
		precondition(outlineView.fullReloadCount == reloadsBefore, "Mid-flight metadata refresh must not trigger reloadData()")

		outlineView.rowAnimator.cancelAndSnapToFinalState()

		// Part B: Close bottom-most active Today tab (`tab5`), activating `tab4`.
		var activateBottom = titleRefresh
		activateBottom.activeItemID = tab5.id
		sidebar.update(activateBottom)
		driver.pumpMainRunLoop(for: 0.008)
		driver.flushLayoutAndDisplay()

		let reloadsBeforeBottomClose = outlineView.fullReloadCount
		let tab5RowBefore = outlineView.row(forItem: tab5Item)
		let oldTab5Rect = outlineView.rect(ofRow: tab5RowBefore)

		var afterBottomClose = activateBottom
		afterBottomClose.activeItemID = tab4.id
		afterBottomClose.todayNodes = [tab1, titleRefresh.todayNodes[1], tab4]
		sidebar.update(afterBottomClose)
		precondition(
			waitUntil { outlineView.nodeStore.item(for: .tab(tab5.id)) == nil },
			"Closing bottom-most Today tab must remove tab5 from SidebarOutlineView"
		)

		let containerAfterBottom = RealWindowTestDriver.findSubview(ofType: SidebarOutlineContainerView.self, in: sidebar)
		precondition(containerAfterBottom === containerBefore, "Bottom tab close must not recreate SidebarOutlineContainerView")
		precondition(outlineView.fullReloadCount == reloadsBeforeBottomClose, "Bottom tab close must never call reloadData()")
		precondition(outlineView.rowAnimator.lastAnimatedRemovalCount == 1, "Bottom tab close must spawn 1 dying overlay")
		precondition(
			outlineView.rowAnimator.lastAnimatedClippedRemovalCount == 0,
			"Bottom tab close with no row gliding upward must fade in place without clip collapse"
		)

		let bottomDyingOverlays = outlineView.subviews.filter { $0.layer?.animation(forKey: "sidebarOutlineDyingFadeOut") != nil }
		precondition(bottomDyingOverlays.count == 1, "Expected 1 dying overlay for bottom tab close")
		let bottomDyingLayer = bottomDyingOverlays[0].layer!
		precondition(bottomDyingLayer.mask == nil, "Bottom-most dying overlay must not attach clip mask")

		// Sample rendered bitmap at t=17ms: active pill is solely on newly active tab4, zero pill on dying tab5.
		let bottomFrame17 = RealWindowTestDriver.captureAnimatedLayerBitmap(of: outlineView, at: 0.017)
		let probeX = outlineView.bounds.width - SidebarAppearance.outerHorizontalPadding - 36
		let tab4RowNow = outlineView.row(forItem: tab4Item)
		var bottomPillRows: [Int] = []
		for row in 0..<outlineView.numberOfRows {
			guard let item = outlineView.item(atRow: row) as? OutlineRowItem, case .tab = item.node else { continue }
			let r = outlineView.rect(ofRow: row)
			let strip = NSRect(x: probeX, y: r.minY + 10, width: 24, height: max(4, r.height - 20))
			if RealWindowTestDriver.averageAlpha(in: bottomFrame17, rectInView: strip, viewBounds: outlineView.bounds, isFlipped: outlineView.isFlipped) >= 0.08 {
				bottomPillRows.append(row)
			}
		}
		precondition(
			bottomPillRows == [tab4RowNow],
			"At t=17ms on bottom tab close, exactly 1 active pill must render on tab4 (row \(tab4RowNow)), got \(bottomPillRows)"
		)
		let bottomDyingPillStrip = NSRect(x: probeX, y: oldTab5Rect.minY + 10, width: 24, height: max(4, oldTab5Rect.height - 20))
		let bottomDyingPillAlpha = RealWindowTestDriver.averageAlpha(
			in: bottomFrame17,
			rectInView: bottomDyingPillStrip,
			viewBounds: outlineView.bounds,
			isFlipped: outlineView.isFlipped
		)
		precondition(bottomDyingPillAlpha < 0.03, "Dying bottom tab must not show active pill at t=17ms (alpha=\(bottomDyingPillAlpha))")

		// Monotonic fade-out across 0..100ms, fully gone by 100ms (95ms standalone fade duration).
		var lastBottomOpacity: CGFloat = 2.0
		for ms in sampleTimesMs {
			let op = RealWindowTestDriver.evaluateScalarAnimation(
				on: bottomDyingLayer,
				keyPath: "opacity",
				at: ms / 1000.0,
				modelValue: CGFloat(bottomDyingLayer.opacity)
			)
			precondition(op <= lastBottomOpacity + 0.001, "Bottom dying row opacity must decrease monotonically")
			lastBottomOpacity = op
			if ms >= 100 {
				precondition(op <= 0.001, "Bottom dying row must reach 0 opacity by \(Int(ms))ms (got \(op))")
			}
		}
		outlineView.rowAnimator.cancelAndSnapToFinalState()
	}

	// MARK: - Invariant 2: Favorites Grid Strict Max-3-Columns Layout

	static func testInvariant2_FavoritesGridStrictMax3ColumnsLayout() {
		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID)
		let spaceItem = SidebarSpaceItem(
			id: space.id, profileID: profileID, profileName: profile.name,
			name: space.name, iconName: space.iconName, theme: .default, isActive: true
		)
		let testCounts = [1, 3, 4, 6, 7, 9]

		func verifyGridLayout(
			gridView: FavoritesCollectionView,
			enclosingBoundsInWindow: NSRect,
			driver: RealWindowTestDriver,
			width: CGFloat,
			count: Int,
			label: String
		) {
			let gridWindowRect = driver.windowRect(of: gridView)
			let tileViews = Array(gridView.tileViewsByID.values)
			precondition(tileViews.count == count, "\(label): expected \(count) laid-out tiles at width=\(width), got \(tileViews.count)")
			let tileWindowRects = tileViews.map { driver.windowRect(of: $0) }

			var distinctColumnXs: [CGFloat] = []
			for rect in tileWindowRects {
				precondition(rect.width > 1 && rect.height > 1, "\(label): tile rect must be non-empty at width=\(width), count=\(count)")
				if !distinctColumnXs.contains(where: { abs($0 - rect.minX) <= 0.5 }) {
					distinctColumnXs.append(rect.minX)
				}
				precondition(
					rect.minX >= gridWindowRect.minX - 0.5
						&& rect.maxX <= gridWindowRect.maxX + 0.5
						&& rect.minY >= gridWindowRect.minY - 0.5
						&& rect.maxY <= gridWindowRect.maxY + 0.5,
					"\(label): tile \(rect) escaped grid bounds \(gridWindowRect) at width=\(width), count=\(count)"
				)
				precondition(
					rect.minX >= enclosingBoundsInWindow.minX - 0.5 && rect.maxX <= enclosingBoundsInWindow.maxX + 0.5,
					"\(label): tile \(rect) escaped container bounds \(enclosingBoundsInWindow) at width=\(width), count=\(count)"
				)
			}
			// Updated from legacy 3-column cap to Arc's disassembled AppTray formula:
			// minTileWidth = 47pt, spacing = 8pt, maxCols = 4.
			precondition(
				distinctColumnXs.count >= 1 && distinctColumnXs.count <= 4,
				"\(label): favorites grid violated Arc AppTray max-4-columns at width=\(width)pt, count=\(count): got \(distinctColumnXs.count) columns"
			)
			for i in 0..<tileWindowRects.count {
				for j in (i + 1)..<tileWindowRects.count {
					let a = tileWindowRects[i].insetBy(dx: 0.25, dy: 0.25)
					let b = tileWindowRects[j].insetBy(dx: 0.25, dy: 0.25)
					precondition(
						!a.intersects(b),
						"\(label): tiles \(i) and \(j) overlapped at width=\(width), count=\(count): \(tileWindowRects[i]) vs \(tileWindowRects[j])"
					)
				}
			}
		}

		// Part A: Real FavoritesCollectionView mounted directly in offscreen NSWindow at [200, 240, 300, 360]pt.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 200, height: 600))
			defer { driver.teardown() }

			let model = SidebarViewModel()
			let gridView = FavoritesCollectionView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
			gridView.bind(model: model)
			driver.mount(gridView)

			for width in [CGFloat(200), 240, 300, 360] {
				driver.resize(to: NSSize(width: width, height: 600))
				for count in testCounts {
					let favorites = (0..<count).map { idx in
						SidebarFavoriteItem(id: UUID(), title: "Fav \(idx)", urlString: "https://fav\(idx).example/", isLive: true)
					}
					model.update(SidebarSnapshot(
						activeItemID: favorites.first?.id,
						activeSpace: space,
						activeProfile: profile,
						spaces: [spaceItem],
						profiles: [profile],
						activeSpaceID: space.id,
						activeTheme: .default,
						favorites: favorites,
						animated: false
					))
					gridView.syncFromModel(animated: false)
					driver.flushLayoutAndDisplay()
					verifyGridLayout(
						gridView: gridView,
						enclosingBoundsInWindow: driver.windowRect(of: gridView),
						driver: driver,
						width: width,
						count: count,
						label: "FavoritesCollectionView"
					)
				}
			}
		}

		// Part B: Full hosted SidebarContainerView -> NSHostingView<SidebarView> -> FavoritesCollectionView
		// across valid sidebar widths [220, 240, 300, 360]pt.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 240, height: 600))
			defer { driver.teardown() }

			let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
			driver.mount(sidebar)

			for width in [SidebarPresentation.minimumWidth, 240, 300, 360] {
				driver.resize(to: NSSize(width: width, height: 600))
				for count in testCounts {
					let favorites = (0..<count).map { idx in
						SidebarFavoriteItem(id: UUID(), title: "Fav \(idx)", urlString: "https://fav\(idx).example/", isLive: true)
					}
					sidebar.update(SidebarSnapshot(
						activeItemID: favorites.first?.id,
						activeSpace: space,
						activeProfile: profile,
						spaces: [spaceItem],
						profiles: [profile],
						activeSpaceID: space.id,
						activeTheme: .default,
						favorites: favorites,
						animated: false
					))
					driver.flushLayoutAndDisplay()
					precondition(
						waitUntil {
							guard let grid = RealWindowTestDriver.findSubview(ofType: FavoritesCollectionView.self, in: sidebar) else {
								return false
							}
							return grid.tileViewsByID.count == count && abs(grid.bounds.width - width) <= 1.0
						},
						"SidebarContainerView must mount \(count) favorite tiles at width \(width)pt"
					)
					driver.flushLayoutAndDisplay()

					guard let gridView = RealWindowTestDriver.findSubview(ofType: FavoritesCollectionView.self, in: sidebar) else {
						preconditionFailure("Expected FavoritesCollectionView inside SidebarContainerView")
					}
					verifyGridLayout(
						gridView: gridView,
						enclosingBoundsInWindow: driver.windowRect(of: sidebar),
						driver: driver,
						width: width,
						count: count,
						label: "SidebarContainerView"
					)
				}
			}
		}
	}

	// MARK: - Invariant 3: Space Header (`> Name ...`) Full-Row Click & Hover

	static func testInvariant3_SpaceHeaderFullRowClickAndHover() {
		let driver = RealWindowTestDriver(size: NSSize(width: 280, height: 520))
		defer { driver.teardown() }

		let spy = RealUISidebarActionSpy()
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 520))
		sidebar.actionDelegate = spy
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID, name: "Work")
		let spaceItem = SidebarSpaceItem(
			id: space.id, profileID: profileID, profileName: profile.name,
			name: space.name, iconName: space.iconName, theme: .default, isActive: true
		)
		let pinned = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Docs",
			urlString: "https://docs.example/", isLive: true, depth: 0, section: .pinned
		)

		var snapshot = SidebarSnapshot(
			activeItemID: pinned.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [pinned],
			isPinnedSectionCollapsed: false,
			animated: false
		)
		sidebar.update(snapshot)
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				guard let header = RealWindowTestDriver.findSubview(ofType: SpaceHeaderView.self, in: sidebar) else {
					return false
				}
				return header.bounds.width > 100 && !header.pillView.isHidden
			},
			"SidebarContainerView must mount SpaceHeaderView with valid layout"
		)
		driver.flushLayoutAndDisplay()

		guard let header = RealWindowTestDriver.findSubview(ofType: SpaceHeaderView.self, in: sidebar) else {
			preconditionFailure("Expected SpaceHeaderView in SidebarContainerView")
		}

		let expectedPillWidth = header.bounds.width - SidebarAppearance.outerHorizontalPadding * 2
		precondition(
			abs(header.pillView.frame.width - expectedPillWidth) <= 0.5,
			"SpaceHeaderView hover pill must span full row width minus outer padding"
		)

		// Capture resting bitmap (unhovered): right-middle pill region must have 0 alpha.
		let restingRep = RealWindowTestDriver.captureDisplayBitmap(of: header)
		let emptyRightMiddleInPill = NSPoint(x: header.pillView.bounds.width * 0.68, y: header.pillView.bounds.midY)
		let emptyRightMiddleInHeader = header.convert(emptyRightMiddleInPill, from: header.pillView)
		let restingAlpha = RealWindowTestDriver.averageAlpha(
			in: restingRep,
			rectInView: NSRect(x: emptyRightMiddleInHeader.x - 10, y: emptyRightMiddleInHeader.y - 6, width: 20, height: 12),
			viewBounds: header.bounds,
			isFlipped: header.isFlipped
		)
		precondition(restingAlpha < 0.01, "Unhovered SpaceHeaderView must have transparent pill background (got \(restingAlpha))")

		// Compute real window-coordinate hit points: left chevron, title text, empty right-middle area.
		let chevronPointInWindow = driver.windowPoint(
			from: NSPoint(x: header.leadingGlyphView.bounds.midX, y: header.leadingGlyphView.bounds.midY),
			in: header.leadingGlyphView
		)
		let titlePointInWindow = driver.windowPoint(
			from: NSPoint(x: header.titleLabel.frame.minX + 12, y: header.titleLabel.frame.midY),
			in: header.pillView
		)
		let rightMiddlePointInWindow = driver.windowPoint(from: emptyRightMiddleInPill, in: header.pillView)

		// Drive real pointer hover over empty right-middle area -> full-row hover pill lights up & ellipsis appears.
		let moveEvent = driver.makeMouseEvent(type: .mouseMoved, windowPoint: rightMiddlePointInWindow, clickCount: 0)
		header.mouseEntered(with: moveEvent)
		header.mouseMoved(with: moveEvent)
		driver.flushLayoutAndDisplay()

		precondition(header.isHovered && header.isPillHoverFillVisible, "Hovering empty right-middle area must activate full-row hover pill")
		precondition(!header.ellipsisButton.isHidden, "Hovering SpaceHeaderView must reveal trailing ellipsis button")
		precondition(
			{
				if case .chevronDown = header.leadingGlyphView.mode { return true }
				return false
			}(),
			"Hovering SpaceHeaderView with pinned tabs must show disclosure chevron"
		)

		// Verify rendered bitmap shows full-width hover fill spanning across empty right-middle area.
		let hoveredRep = RealWindowTestDriver.captureDisplayBitmap(of: header)
		let hoveredAlpha = RealWindowTestDriver.averageAlpha(
			in: hoveredRep,
			rectInView: NSRect(x: emptyRightMiddleInHeader.x - 10, y: emptyRightMiddleInHeader.y - 6, width: 20, height: 12),
			viewBounds: header.bounds,
			isFlipped: header.isFlipped
		)
		precondition(hoveredAlpha > 0.02, "Hovered SpaceHeaderView must render visible hover pill across full row width (got alpha=\(hoveredAlpha))")

		// Clicks at left chevron, title text, and empty right-middle area MUST each toggle pinned collapse.
		let clickTargets: [(label: String, point: NSPoint)] = [
			("left chevron", chevronPointInWindow),
			("title text", titlePointInWindow),
			("empty right-middle", rightMiddlePointInWindow)
		]
		for (idx, target) in clickTargets.enumerated() {
			let expectedCount = idx + 1
			let hit = driver.hitTest(windowPoint: target.point)
			precondition(
				hit != nil && (hit === header || hit!.isDescendant(of: header)) && hit !== header.ellipsisButton,
				"Hit-testing \(target.label) must target SpaceHeaderView, not ellipsis button"
			)
			let down = driver.makeMouseEvent(type: .leftMouseDown, windowPoint: target.point, clickCount: 1)
			let up = driver.makeMouseEvent(type: .leftMouseUp, windowPoint: target.point, clickCount: 1)
			header.mouseDown(with: down)
			header.mouseUp(with: up)
			precondition(
				spy.toggledPinnedCollapseSpaceIDs.count == expectedCount && spy.toggledPinnedCollapseSpaceIDs.last == space.id,
				"Clicking \(target.label) must toggle pinned section collapse (count=\(spy.toggledPinnedCollapseSpaceIDs.count), expected=\(expectedCount))"
			)
		}

		// Collapse snapshot and verify leading glyph reflects collapsed chevronRight.
		snapshot.isPinnedSectionCollapsed = true
		sidebar.update(snapshot)
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				if case .chevronRight = header.leadingGlyphView.mode { return true }
				return false
			},
			"Collapsed SpaceHeaderView must display chevronRight"
		)

		// Click at trailing `...` button MUST NOT toggle pinned collapse.
		header.mouseMoved(with: driver.makeMouseEvent(type: .mouseMoved, windowPoint: rightMiddlePointInWindow, clickCount: 0))
		driver.flushLayoutAndDisplay()
		precondition(!header.ellipsisButton.isHidden, "Ellipsis button must remain visible while header is hovered")
		let ellipsisCenterInWindow = driver.windowPoint(
			from: NSPoint(x: header.ellipsisButton.bounds.midX, y: header.ellipsisButton.bounds.midY),
			in: header.ellipsisButton
		)
		let ellipsisHit = driver.hitTest(windowPoint: ellipsisCenterInWindow)
		precondition(ellipsisHit === header.ellipsisButton, "Hit-testing trailing `...` area must hit ellipsisButton directly")

		let countBeforeEllipsis = spy.toggledPinnedCollapseSpaceIDs.count
		let ellipsisDown = driver.makeMouseEvent(type: .leftMouseDown, windowPoint: ellipsisCenterInWindow, clickCount: 1)
		let ellipsisUp = driver.makeMouseEvent(type: .leftMouseUp, windowPoint: ellipsisCenterInWindow, clickCount: 1)
		header.mouseDown(with: ellipsisDown)
		header.mouseUp(with: ellipsisUp)
		precondition(
			spy.toggledPinnedCollapseSpaceIDs.count == countBeforeEllipsis,
			"Clicking trailing `...` button must NOT toggle pinned section collapse"
		)

		// Exiting header clears hover state cleanly.
		header.mouseExited(with: driver.makeMouseEvent(type: .mouseExited, windowPoint: NSPoint(x: -20, y: -20), clickCount: 0))
		driver.flushLayoutAndDisplay()
		precondition(!header.isHovered && !header.isPillHoverFillVisible, "Exiting SpaceHeaderView must clear hover pill")
	}

	// MARK: - Invariant 4: Space Icon Picker & Emoji Grid 1:1 Cursor-to-Cell Hit Alignment

	static func testInvariant4_IconAndEmojiPickerZeroOffsetCursorHitAlignment() {
		// Part A: 8x7 Space Icon Grid (`ArcIconPickerGridNSView`) hosted inside real SidebarIconPickerPopover.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 300, height: 320))
			defer { driver.teardown() }

			var selectedTokens: [String] = []
			let popover = SidebarIconPickerPopover(
				selectedIcon: .constant(""),
				initialTab: .icon,
				onSelect: { token in selectedTokens.append(token) }
			)
			let hosting = NSHostingView(rootView: popover)
			hosting.frame = NSRect(x: 14, y: 14, width: SidebarIconPickerLayout.popoverWidth, height: 280)
			let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 320))
			container.addSubview(hosting)
			driver.mount(container)
			driver.pumpMainRunLoop(for: 0.02)
			driver.flushLayoutAndDisplay()

			guard let iconGrid = RealWindowTestDriver.findSubview(named: "ArcIconPickerGridNSView", in: hosting) else {
				preconditionFailure("SidebarIconPickerPopover(.icon) must mount ArcIconPickerGridNSView")
			}
			precondition(iconGrid.isFlipped, "ArcIconPickerGridNSView must be flipped for 1:1 top-down cell hit-testing")

			let entries = ArcSpaceIconCatalog.all
			let cols = SidebarIconPickerLayout.iconColumns
			let cell = SidebarIconPickerLayout.iconCellSize
			let gap = SidebarIconPickerLayout.iconSpacing

			// Capture unhovered baseline bitmap for pixel-level hover-offset verification.
			let baselineRep = RealWindowTestDriver.captureDisplayBitmap(of: iconGrid)
			let pixelProbeIndices: Set<Int> = [0, 7, 27, entries.count - 8, entries.count - 1]

			for (index, entry) in entries.enumerated() {
				let row = index / cols
				let col = index % cols
				let cellRect = NSRect(
					x: CGFloat(col) * (cell + gap),
					y: CGFloat(row) * (cell + gap),
					width: cell,
					height: cell
				)
				let cellCenterInWindow = driver.windowPoint(from: NSPoint(x: cellRect.midX, y: cellRect.midY), in: iconGrid)
				let hit = driver.hitTest(windowPoint: cellCenterInWindow)
				precondition(hit === iconGrid, "Icon grid cell (\(row),\(col)) must hit-test directly to ArcIconPickerGridNSView")

				// Real mouseMoved -> toolTip must match exact cell under cursor (0pt drift).
				iconGrid.mouseMoved(with: driver.makeMouseEvent(type: .mouseMoved, windowPoint: cellCenterInWindow, clickCount: 0))
				precondition(
					iconGrid.toolTip == entry.title,
					"Icon grid hover drift at (\(row),\(col)): expected '\(entry.title)', got '\(iconGrid.toolTip ?? "nil")'"
				)

				// Rendered bitmap verification on corners and center: hover fill appears in exact cellRect, not neighbor.
				if pixelProbeIndices.contains(index) {
					let hoveredRep = RealWindowTestDriver.captureDisplayBitmap(of: iconGrid)
					let cellDiff = RealWindowTestDriver.pixelDiffFraction(
						between: baselineRep,
						and: hoveredRep,
						rectInView: cellRect.insetBy(dx: 2, dy: 2),
						viewBounds: iconGrid.bounds,
						isFlipped: iconGrid.isFlipped
					)
					precondition(cellDiff > 0.15, "Hovering icon cell (\(row),\(col)) must paint hover fill inside its exact rect (diff=\(cellDiff))")
					let neighborCol = (col + 1 < cols) ? (col + 1) : (col - 1)
					let neighborRect = NSRect(
						x: CGFloat(neighborCol) * (cell + gap),
						y: CGFloat(row) * (cell + gap),
						width: cell,
						height: cell
					)
					let neighborDiff = RealWindowTestDriver.pixelDiffFraction(
						between: baselineRep,
						and: hoveredRep,
						rectInView: neighborRect.insetBy(dx: 2, dy: 2),
						viewBounds: iconGrid.bounds,
						isFlipped: iconGrid.isFlipped
					)
					precondition(neighborDiff < 0.01, "Hovering icon cell (\(row),\(col)) must not bleed highlight into neighbor cell (diff=\(neighborDiff))")
				}

				// Real click -> onSelect must fire exact token for (row, col).
				let countBefore = selectedTokens.count
				iconGrid.mouseDown(with: driver.makeMouseEvent(type: .leftMouseDown, windowPoint: cellCenterInWindow, clickCount: 1))
				iconGrid.mouseUp(with: driver.makeMouseEvent(type: .leftMouseUp, windowPoint: cellCenterInWindow, clickCount: 1))
				precondition(
					selectedTokens.count == countBefore + 1 && selectedTokens.last == entry.token,
					"Clicking icon cell (\(row),\(col)) must select '\(entry.token)', got '\(selectedTokens.last ?? "nil")'"
				)
			}

			// Clicking inside the 2pt gap between cell (0,0) and (0,1) must NOT select any icon.
			let gapPointInWindow = driver.windowPoint(from: NSPoint(x: cell + gap * 0.5, y: cell * 0.5), in: iconGrid)
			let countBeforeGap = selectedTokens.count
			iconGrid.mouseMoved(with: driver.makeMouseEvent(type: .mouseMoved, windowPoint: gapPointInWindow, clickCount: 0))
			precondition(iconGrid.toolTip == nil, "Hovering inter-cell gap must clear icon hover tooltip")
			iconGrid.mouseDown(with: driver.makeMouseEvent(type: .leftMouseDown, windowPoint: gapPointInWindow, clickCount: 1))
			iconGrid.mouseUp(with: driver.makeMouseEvent(type: .leftMouseUp, windowPoint: gapPointInWindow, clickCount: 1))
			precondition(selectedTokens.count == countBeforeGap, "Clicking inter-cell gap must not select an icon")
		}

		// Part B: Scrollable Emoji Grid (`ArcEmojiGridDocumentNSView`) at scrollY = 0 AND scrollY > 0.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 300, height: 360))
			defer { driver.teardown() }

			var selectedEmojis: [String] = []
			let popover = SidebarIconPickerPopover(
				selectedIcon: .constant(""),
				initialTab: .emoji,
				onSelect: { emoji in selectedEmojis.append(emoji) }
			)
			let hosting = NSHostingView(rootView: popover)
			hosting.frame = NSRect(x: 14, y: 10, width: SidebarIconPickerLayout.popoverWidth, height: 340)
			let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 360))
			container.addSubview(hosting)
			driver.mount(container)
			driver.pumpMainRunLoop(for: 0.02)
			driver.flushLayoutAndDisplay()

			guard let emojiDoc = RealWindowTestDriver.findSubview(named: "ArcEmojiGridDocumentNSView", in: hosting),
			      let scrollView = emojiDoc.enclosingScrollView else {
				preconditionFailure("SidebarIconPickerPopover(.emoji) must mount ArcEmojiGridDocumentNSView inside NSScrollView")
			}
			precondition(emojiDoc.isFlipped, "ArcEmojiGridDocumentNSView must be flipped")

			// Compute exact geometric cell layout matching SidebarIconPickerLayout across all categories.
			let cols = SidebarIconPickerLayout.emojiColumns
			let cell = SidebarIconPickerLayout.emojiCellSize
			let gap = SidebarIconPickerLayout.emojiSpacing
			let originX = SidebarIconPickerLayout.emojiHorizontalInset
			var expectedCells: [(emoji: String, rect: NSRect)] = []
			var cursorY: CGFloat = 4
			for category in SidebarEmojiCategory.allCases {
				if category != .smileys {
					cursorY += 4 + 22
				}
				let emojis = SidebarIconPickerCatalog.emojis(in: category).map(\.emoji)
				for (idx, emoji) in emojis.enumerated() {
					let r = idx / cols
					let c = idx % cols
					let rect = NSRect(
						x: originX + CGFloat(c) * (cell + gap),
						y: cursorY + CGFloat(r) * (cell + gap),
						width: cell,
						height: cell
					)
					expectedCells.append((emoji, rect))
				}
				let rowCount = (emojis.count + cols - 1) / cols
				if rowCount > 0 {
					cursorY += CGFloat(rowCount) * cell + CGFloat(max(0, rowCount - 1)) * gap + 6
				}
			}

			let scrollOffsets: [CGFloat] = [0, 144, 660]
			for scrollY in scrollOffsets {
				let maxScrollY = max(0, emojiDoc.frame.height - scrollView.contentView.bounds.height)
				let targetY = min(scrollY, maxScrollY)
				scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
				scrollView.reflectScrolledClipView(scrollView.contentView)
				driver.flushLayoutAndDisplay()
				precondition(
					abs(scrollView.contentView.bounds.origin.y - targetY) <= 0.5,
					"Emoji scrollView must scroll cleanly to offset \(targetY)"
				)

				let visibleBounds = emojiDoc.visibleRect.insetBy(dx: 0, dy: 2)
				let visibleCells = expectedCells.filter { visibleBounds.contains($0.rect) }
				precondition(visibleCells.count >= 21, "Expected at least 3 full rows visible at scrollY=\(targetY), got \(visibleCells.count)")

				// Clear hover for clean baseline bitmap of the current scroll viewport.
				emojiDoc.mouseExited(with: driver.makeMouseEvent(type: .mouseExited, windowPoint: NSPoint(x: -50, y: -50), clickCount: 0))
				let viewportBaseline = RealWindowTestDriver.captureDisplayBitmap(of: scrollView.contentView)

				let probePositions: Set<Int> = [0, 6, visibleCells.count / 2, visibleCells.count - 1]
				for (visIdx, expected) in visibleCells.enumerated() {
					let centerInDoc = NSPoint(x: expected.rect.midX, y: expected.rect.midY)
					let centerInWindow = driver.windowPoint(from: centerInDoc, in: emojiDoc)
					let hit = driver.hitTest(windowPoint: centerInWindow)
					precondition(
						hit === emojiDoc,
						"Emoji cell '\(expected.emoji)' at scrollY=\(targetY) must hit-test to ArcEmojiGridDocumentNSView"
					)

					// Real mouseMoved + pixel hover check on representative cells (0pt scroll drift!).
					emojiDoc.mouseMoved(with: driver.makeMouseEvent(type: .mouseMoved, windowPoint: centerInWindow, clickCount: 0))
					if probePositions.contains(visIdx) {
						let hoveredViewport = RealWindowTestDriver.captureDisplayBitmap(of: scrollView.contentView)
						let rectInClip = scrollView.contentView.convert(expected.rect, from: emojiDoc)
						let cellDiff = RealWindowTestDriver.pixelDiffFraction(
							between: viewportBaseline,
							and: hoveredViewport,
							rectInView: rectInClip.insetBy(dx: 2, dy: 2),
							viewBounds: scrollView.contentView.bounds,
							isFlipped: scrollView.contentView.isFlipped
						)
						precondition(
							cellDiff > 0.10,
							"Hovered emoji '\(expected.emoji)' at scrollY=\(targetY) must highlight exact cell rect (diff=\(cellDiff))"
						)
						let neighborIdx = (visIdx + 1 < visibleCells.count) ? (visIdx + 1) : (visIdx - 1)
						let neighborRectInClip = scrollView.contentView.convert(visibleCells[neighborIdx].rect, from: emojiDoc)
						let neighborDiff = RealWindowTestDriver.pixelDiffFraction(
							between: viewportBaseline,
							and: hoveredViewport,
							rectInView: neighborRectInClip.insetBy(dx: 2, dy: 2),
							viewBounds: scrollView.contentView.bounds,
							isFlipped: scrollView.contentView.isFlipped
						)
						precondition(
							neighborDiff < 0.01,
							"Hovered emoji '\(expected.emoji)' at scrollY=\(targetY) must not bleed highlight into neighbor (diff=\(neighborDiff))"
						)
					}

					// Real click must select the exact emoji under cursor with 0pt offset.
					let countBefore = selectedEmojis.count
					emojiDoc.mouseDown(with: driver.makeMouseEvent(type: .leftMouseDown, windowPoint: centerInWindow, clickCount: 1))
					emojiDoc.mouseUp(with: driver.makeMouseEvent(type: .leftMouseUp, windowPoint: centerInWindow, clickCount: 1))
					precondition(
						selectedEmojis.count == countBefore + 1 && selectedEmojis.last == expected.emoji,
						"Clicking emoji at scrollY=\(targetY) drifted: expected '\(expected.emoji)', got '\(selectedEmojis.last ?? "nil")'"
					)
				}
			}
		}
	}

	// MARK: - Invariant 5: Folder Drag Steady Scale & Space Bar Hysteresis

	static func testInvariant5_FolderDragSteadyScaleAndSpaceBarHysteresis() {
		// Part A: Lifted DragPreviewOverlay folder preview keeps constant 1.0 scale across all zones.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 900, height: 640))
			defer { driver.teardown() }

			let overlay = DragPreviewOverlay()
			defer { overlay.hideImmediately() }

			let folderDescriptor = DragPreviewItemDescriptor(
				favicon: nil,
				iconName: "folder",
				title: "Projects",
				isFolder: true,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: false,
				activeTheme: .default,
				isDark: false
			)
			let sourceFrame = NSRect(x: -19980, y: -19600, width: 220, height: 38)
			let grabPoint = NSPoint(x: sourceFrame.minX + 44, y: sourceFrame.midY)
			overlay.beginPreview(
				in: driver.window,
				descriptor: folderDescriptor,
				initialStyle: .folderPill,
				initialScaleContext: .standard,
				sidebarWidth: 240,
				favoriteCount: 3,
				sourceFrameInScreen: sourceFrame,
				grabPointInScreen: grabPoint,
				currentCursorInScreen: grabPoint
			)

			func assertSteadyUnitScale(zone: String) {
				precondition(
					abs(overlay.currentCardScale - 1.0) < 0.001,
					"Folder drag preview scale pumped in zone '\(zone)': currentCardScale=\(overlay.currentCardScale)"
				)
				if let cardLayer = overlay.canvasView?.cardLayer {
					let decomposed = RealWindowTestDriver.decomposeTransform2D(cardLayer.transform)
					precondition(
						abs(decomposed.scaleX - 1.0) < 0.001 && abs(decomposed.scaleY - 1.0) < 0.001,
						"Folder drag CALayer scale pumped in zone '\(zone)': (\(decomposed.scaleX), \(decomposed.scaleY))"
					)
				}
			}

			assertSteadyUnitScale(zone: "initial-lift")

			let zoneTransitions: [(String, SidebarDragPreviewStyle, SidebarDragPreviewScaleContext, Int)] = [
				("compact-drop-zone", .folderPill, .compactDropZone, 3),
				("favorite-grid-zone", .favoriteTile, .morphedTile, 4),
				("split-target-zone", .splitHalf, .splitTarget, 4),
				("return-to-folder-pill", .folderPill, .standard, 3)
			]
			for (zoneName, style, scaleCtx, favCount) in zoneTransitions {
				overlay.updateStyle(style, scaleContext: scaleCtx, favoriteCount: favCount)
				let baseNow = CACurrentMediaTime()
				for offset in [0.0, 0.03, 0.08, 0.15, 0.40] {
					overlay.stepAnimation(now: baseNow + offset)
					assertSteadyUnitScale(zone: "\(zoneName)@\(Int(offset * 1000))ms")
				}
			}
		}

		// Part B: Tier-3 SpaceBarView pointer drag sweep around midpoint boundary with hysteresis deadband.
		do {
			let driver = RealWindowTestDriver(size: NSSize(width: 200, height: 80))
			defer { driver.teardown() }

			let spy = RealUISidebarActionSpy()
			let model = SidebarViewModel()
			model.delegate = spy

			let profileID = UUID()
			let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
			let spaces: [SidebarSpaceItem] = (0..<7).map { idx in
				SidebarSpaceItem(
					id: UUID(),
					profileID: profileID,
					profileName: profile.name,
					name: "Space \(idx)",
					iconName: "star",
					theme: .default,
					isActive: idx == 0
				)
			}
			let activeSpace = SpaceRecord(
				id: spaces[0].id,
				profileID: profileID,
				name: spaces[0].name,
				iconName: spaces[0].iconName,
				theme: .default,
				sortOrder: 0
			)
			model.update(SidebarSnapshot(
				activeSpace: activeSpace,
				activeProfile: profile,
				spaces: spaces,
				profiles: [profile],
				activeSpaceID: spaces[0].id,
				activeTheme: .default,
				animated: false
			))

			let spaceBar = SpaceBarView(frame: NSRect(x: 0, y: 0, width: 200, height: SpaceBarView.height))
			spaceBar.bind(model: model)
			driver.mount(spaceBar)
			driver.flushLayoutAndDisplay()

			// Confirm genuine Tier-3 dot compression is active (active space full-width, inactive spaces dots).
			precondition(spaceBar.currentSlotFrames.count == 7, "Expected 7 Tier-3 Space slots")
			precondition(!spaceBar.currentSlotFrames[0].compactAsDot, "Active Space slot 0 must stay full-sized in Tier 3")
			for idx in 1..<7 {
				precondition(spaceBar.currentSlotFrames[idx].compactAsDot, "Inactive Space slot \(idx) must collapse to dot in Tier 3")
			}

			let slot0 = spaceBar.currentSlotFrames[0].frame
			let slot1 = spaceBar.currentSlotFrames[1].frame
			let pairMid = (slot0.minX + slot1.maxX) * 0.5
			let pairSpan = (slot0.width + slot1.width) * 0.5 + spaceBar.currentBarLayout.spacing
			let deadbandHalf = pairSpan * SpaceBarView.spaceReorderHysteresisFraction

			let startInTrack = NSPoint(x: slot0.midX, y: slot0.midY)
			let startInWindow = driver.windowPoint(from: startInTrack, in: spaceBar.spacesTrackView)
			spaceBar.mouseDown(with: driver.makeMouseEvent(type: .leftMouseDown, windowPoint: startInWindow, clickCount: 1))

			// Sweep rightward past slot 0/1 midpoint + hysteresis to trigger first swap cleanly.
			let swapThresholdX = pairMid + deadbandHalf + 2.0
			var currentX = startInTrack.x
			while currentX <= swapThresholdX {
				currentX += 1.0
				let pt = driver.windowPoint(from: NSPoint(x: currentX, y: slot0.midY), in: spaceBar.spacesTrackView)
				spaceBar.mouseDragged(with: driver.makeMouseEvent(type: .leftMouseDragged, windowPoint: pt, clickCount: 1))
			}

			precondition(spaceBar.draggedSpaceID == spaces[0].id, "Dragging >=5pt must enter Space reorder drag")
			precondition(
				spaceBar.orderedSpaceIDs[1] == spaces[0].id && spaceBar.orderedSpaceIDs[0] == spaces[1].id,
				"Sweeping past pair midpoint + hysteresis must swap Space 0 past Space 1"
			)

			// Dither pointer repeatedly across the midpoint inside the hysteresis deadband: ZERO oscillation!
			let orderAfterFirstSwap = spaceBar.orderedSpaceIDs
			let ditherAmplitude = max(0.5, deadbandHalf * 0.70)
			let ditherOffsets: [CGFloat] = [
				pairMid + ditherAmplitude,
				pairMid,
				pairMid - ditherAmplitude,
				pairMid + ditherAmplitude * 0.5,
				pairMid - ditherAmplitude * 0.8,
				pairMid + ditherAmplitude * 0.9,
				pairMid - ditherAmplitude * 0.9
			]
			var oscillationCount = 0
			for targetCenterX in ditherOffsets {
				let lockedHalfWidth = min(SpaceBarView.spaceButtonSize, spaceBar.spacesTrackView.bounds.width) * 0.5
				let requiredTrackX = startInTrack.x + (targetCenterX - (spaceBar.dragStartSlotOriginX + lockedHalfWidth))
				let pt = driver.windowPoint(from: NSPoint(x: requiredTrackX, y: slot0.midY), in: spaceBar.spacesTrackView)
				spaceBar.mouseDragged(with: driver.makeMouseEvent(type: .leftMouseDragged, windowPoint: pt, clickCount: 1))
				if spaceBar.orderedSpaceIDs != orderAfterFirstSwap {
					oscillationCount += 1
				}
			}
			precondition(
				oscillationCount == 0,
				"Hysteresis deadband must prevent ping-pong reorder oscillation around Tier-3 midpoint (oscillations=\(oscillationCount))"
			)

			// Moving decisively past the reverse hysteresis boundary swaps back cleanly once.
			let lockedHalfWidth = min(SpaceBarView.spaceButtonSize, spaceBar.spacesTrackView.bounds.width) * 0.5
			let reverseTargetCenterX = pairMid - deadbandHalf - 2.5
			let reverseTrackX = startInTrack.x + (reverseTargetCenterX - (spaceBar.dragStartSlotOriginX + lockedHalfWidth))
			let reversePt = driver.windowPoint(from: NSPoint(x: reverseTrackX, y: slot0.midY), in: spaceBar.spacesTrackView)
			spaceBar.mouseDragged(with: driver.makeMouseEvent(type: .leftMouseDragged, windowPoint: reversePt, clickCount: 1))
			precondition(
				spaceBar.orderedSpaceIDs[0] == spaces[0].id,
				"Moving decisively past reverse hysteresis threshold must swap Space 0 back to index 0"
			)

			// Sweep forward again and release mouseUp to verify commit & cleanup.
			let finalForwardPt = driver.windowPoint(from: NSPoint(x: swapThresholdX + 2.0, y: slot0.midY), in: spaceBar.spacesTrackView)
			spaceBar.mouseDragged(with: driver.makeMouseEvent(type: .leftMouseDragged, windowPoint: finalForwardPt, clickCount: 1))
			spaceBar.mouseUp(with: driver.makeMouseEvent(type: .leftMouseUp, windowPoint: finalForwardPt, clickCount: 1))
			precondition(spaceBar.draggedSpaceID == nil, "mouseUp must cleanly finish Space reorder drag")
			precondition(spy.reorderedSpaceIDs.count == 1 && spy.reorderedSpaceIDs[0][1] == spaces[0].id, "Committing Space drag must persist reordered Space IDs")
		}
	}

	// MARK: - Invariant 6: Command Bar Instant Presentation & 5-Seam CJK IME Protection

	static func testInvariant6_CommandBarInstantPresentationAndFiveSeamCJKIME() {
		let arcWindow = ArcWindow()
		let driver = RealWindowTestDriver(existingWindow: arcWindow, size: NSSize(width: 1000, height: 700))
		defer { driver.teardown() }

		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let commandBarDelegate = MockCommandBarDelegate()
		let windowCommandSpy = RealUIWindowCommandSpy()
		windowCommandSpy.onHandleEscape = { [weak layout] in
			guard let layout, !layout.commandBar.isHidden else { return false }
			layout.commandBar.dismiss()
			return true
		}
		layout.commandBar.delegate = commandBarDelegate
		arcWindow.commandDelegate = windowCommandSpy
		driver.mount(layout)

		// Present Command Bar and verify 100% instant presentation (zero entrance CAAnimation).
		layout.overlayController.acquireFocusLock(.commandBar)
		layout.commandBar.show(newTab: true, value: "arc", theme: .default)
		driver.flushLayoutAndDisplay()
		precondition(!layout.commandBar.isHidden, "CommandBarView must be immediately visible on show")
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.commandBar),
			"Command Bar entrance must have ZERO CoreAnimation on panel or container"
		)

		// Verify zero darkened full-window scrim: rendered bitmap outside panelFrame has alpha == 0.
		let cmdRep = RealWindowTestDriver.captureDisplayBitmap(of: layout.commandBar)
		let outsidePoints = [
			NSPoint(x: 16, y: 16),
			NSPoint(x: layout.commandBar.bounds.width - 16, y: 16),
			NSPoint(x: 16, y: layout.commandBar.bounds.height - 16),
			NSPoint(x: layout.commandBar.bounds.width - 16, y: layout.commandBar.bounds.height - 16)
		]
		for pt in outsidePoints {
			precondition(!layout.commandBar.panelFrame.contains(pt), "Probe point must lie outside panelFrame")
			let rgba = RealWindowTestDriver.samplePixel(
				in: cmdRep,
				at: pt,
				viewBounds: layout.commandBar.bounds,
				isFlipped: layout.commandBar.isFlipped
			)
			precondition(
				rgba.a < 0.005,
				"Command Bar must NOT render a darkened full-window scrim outside panelFrame (point \(pt) had alpha=\(rgba.a))"
			)
		}
		let panelCenterAlpha = RealWindowTestDriver.maxAlpha(
			in: cmdRep,
			rectInView: layout.commandBar.panelFrame.insetBy(dx: 16, dy: 12),
			viewBounds: layout.commandBar.bounds,
			isFlipped: layout.commandBar.isFlipped
		)
		precondition(panelCenterAlpha > 0.25, "Command Bar panel must render visible content inside panelFrame")

		// Locate the real OmnibarNSTextField and focus it to install the live NSTextView field editor.
		precondition(
			waitUntil { RealWindowTestDriver.findSubview(ofType: OmnibarNSTextField.self, in: layout.commandBar) != nil },
			"CommandBarView must mount OmnibarNSTextField"
		)
		guard let omnibarField = RealWindowTestDriver.findSubview(ofType: OmnibarNSTextField.self, in: layout.commandBar) else {
			preconditionFailure("Expected OmnibarNSTextField in CommandBarView")
		}
		_ = arcWindow.makeFirstResponder(omnibarField)
		driver.pumpMainRunLoop(for: 0.01)
		guard let fieldEditor = omnibarField.currentEditor() as? NSTextView else {
			preconditionFailure("Focused OmnibarNSTextField must have an active NSTextView field editor")
		}
		precondition(arcWindow.firstResponder === fieldEditor, "ArcWindow firstResponder must be the OmnibarNSTextField editor")

		// Set active CJK IME marked text (Pinyin composition buffer).
		fieldEditor.setMarkedText(
			"zhongwen",
			selectedRange: NSRange(location: 8, length: 0),
			replacementRange: NSRange(location: 0, length: (fieldEditor.string as NSString).length)
		)
		precondition(fieldEditor.hasMarkedText(), "Field editor must hold active IME marked text")
		precondition(IMECompositionGuard.hasActiveMarkedText(in: arcWindow), "IMECompositionGuard must detect marked text in ArcWindow")
		precondition(layout.overlayController.hasActiveMarkedText(), "WindowOverlayController must detect marked text")

		// Seam check: IME-guarded local keyDown monitor passes through untouched during composition.
		var monitorIntercepted = false
		let monitorToken = layout.overlayController.installIMEGuardedKeyDownMonitor { event in
			monitorIntercepted = true
			return event
		}
		defer { layout.overlayController.removeKeyDownMonitor(monitorToken) }

		// Dispatch real Escape (keyCode 53) through field delegate, performKeyEquivalent, and sendEvent.
		let escEvent = driver.makeKeyEvent(keyCode: 53, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}")
		let coordinatorEscHandled = omnibarField.delegate?.control?(
			omnibarField,
			textView: fieldEditor,
			doCommandBy: #selector(NSResponder.cancelOperation(_:))
		) ?? false
		precondition(
			!coordinatorEscHandled && !layout.commandBar.isHidden && !commandBarDelegate.dismissed,
			"OmnibarTextField delegate must pass Escape through untouched during IME composition"
		)
		let escKeyEquivHandled = arcWindow.performKeyEquivalent(with: escEvent)
		precondition(
			!escKeyEquivHandled && !layout.commandBar.isHidden && !commandBarDelegate.dismissed && windowCommandSpy.escapeHandledCount == 0,
			"ArcWindow.performKeyEquivalent(Escape) during active CJK IME marked text must NOT dismiss Command Bar"
		)
		arcWindow.sendEvent(escEvent)
		precondition(
			!layout.commandBar.isHidden && !commandBarDelegate.dismissed && windowCommandSpy.escapeHandledCount == 0,
			"ArcWindow.sendEvent(Escape) during active CJK IME marked text must NOT dismiss Command Bar"
		)

		// Re-establish marked text before testing Return across all seams.
		fieldEditor.setMarkedText(
			"zhongwen",
			selectedRange: NSRange(location: 8, length: 0),
			replacementRange: NSRange(location: 0, length: (fieldEditor.string as NSString).length)
		)
		precondition(fieldEditor.hasMarkedText(), "Field editor must hold active IME marked text before Return test")

		// Dispatch real Return (keyCode 36) through field delegate, performKeyEquivalent, and sendEvent.
		let returnEvent = driver.makeKeyEvent(keyCode: 36, characters: "\r", charactersIgnoringModifiers: "\r")
		let coordinatorReturnHandled = omnibarField.delegate?.control?(
			omnibarField,
			textView: fieldEditor,
			doCommandBy: #selector(NSResponder.insertNewline(_:))
		) ?? false
		precondition(
			!coordinatorReturnHandled && commandBarDelegate.submittedText == nil && !layout.commandBar.isHidden,
			"OmnibarTextField delegate must pass Return through untouched during IME composition"
		)
		let returnKeyEquivHandled = arcWindow.performKeyEquivalent(with: returnEvent)
		precondition(
			!returnKeyEquivHandled && commandBarDelegate.submittedText == nil && !layout.commandBar.isHidden,
			"ArcWindow.performKeyEquivalent(Return) during active CJK IME marked text must NOT prematurely submit"
		)
		arcWindow.sendEvent(returnEvent)
		precondition(
			commandBarDelegate.submittedText == nil && !layout.commandBar.isHidden,
			"ArcWindow.sendEvent(Return) during active CJK IME marked text must NOT prematurely submit (submitted=\(commandBarDelegate.submittedText ?? "nil"))"
		)
		precondition(!monitorIntercepted, "IME-guarded monitor must not intercept events during composition")

		// After committing composition (unmarkText), Return submits and Escape dismisses with ZERO exit animation.
		fieldEditor.unmarkText()
		let committedCJK = "\u{4E2D}\u{6587}"
		fieldEditor.string = committedCJK
		omnibarField.stringValue = committedCJK
		layout.commandBar.model.text = committedCJK
		precondition(!IMECompositionGuard.hasActiveMarkedText(in: arcWindow), "Unmarked text must clear IME composition guard")

		let submittedAfterCommit = omnibarField.delegate?.control?(
			omnibarField,
			textView: fieldEditor,
			doCommandBy: #selector(NSResponder.insertNewline(_:))
		) ?? false
		precondition(
			submittedAfterCommit && commandBarDelegate.submittedText == committedCJK,
			"Return after unmarking CJK text must submit committed query"
		)

		let escDismissed = arcWindow.performKeyEquivalent(with: escEvent)
		precondition(
			escDismissed && layout.commandBar.isHidden && commandBarDelegate.dismissed && windowCommandSpy.escapeHandledCount == 1,
			"Escape after unmarking text must dismiss Command Bar cleanly"
		)
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.commandBar),
			"Command Bar dismissal must have ZERO exit CoreAnimation"
		)
		layout.overlayController.releaseFocusLock(.commandBar, restoreWebFocusIfAppropriate: false)
		precondition(layout.overlayController.focusLockOwners.isEmpty, "Command Bar cleanup must leave focusLockOwners empty")
	}

	// MARK: - Invariant 7: Modal Alert Constant-Scale Vertical Slide & Focus-Lock Cleanup

	static func testInvariant7_ModalAlertConstantScaleVerticalSlideAndFocusLockCleanup() {
		let previousReduceMotion = ArcMotion.reduceMotionOverride
		let previousAllowHeadlessDismiss = ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting
		ArcMotion.reduceMotionOverride = false
		ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = true
		defer {
			ArcMotion.reduceMotionOverride = previousReduceMotion
			ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = previousAllowHeadlessDismiss
		}

		let driver = RealWindowTestDriver(size: NSSize(width: 960, height: 640))
		defer { driver.teardown() }

		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		driver.mount(layout)

		let modalToken = UUID()
		let folderID = UUID()
		var cancelled = false
		layout.overlayController.acquireFocusLock(.modal(modalToken))
		precondition(layout.overlayController.focusLockOwners == [.modal(modalToken)], "Presenting modal must acquire focus lock")

		guard let overlay = ArcModalPresenter.present(
			in: driver.window,
			id: .deleteFolder(folderID),
			accessibilityIdentifier: "deleteFolderModal",
			focusOverlayImmediately: true,
			onConfirm: {},
			onCancel: { cancelled = true },
			content: { dismiss in
				DeleteFolderModalView(onDelete: dismiss, onCancel: dismiss)
			}
		) else {
			preconditionFailure("ArcModalPresenter.present must mount ArcModalOverlayHostView")
		}

		// Wait for the 1ms presentation timer to launch enter CoreAnimation on hostingView.layer.
		guard let cardLayer = overlay.hostingView?.layer else {
			preconditionFailure("Modal overlay must host a layer-backed SwiftUI card view")
		}
		precondition(
			waitUntil(maxDuration: 0.1) {
				RealWindowTestDriver.activeBasicAnimation(on: cardLayer, keyPath: "transform") != nil
			},
			"Modal alert entrance must attach vertical-slide transform animation"
		)

		// Sample entrance animation across 0..250ms: constant 1.0 scale, purely vertical monotonic slide.
		let enterTimesMs: [Double] = [0, 25, 50, 100, 150, 200, 250]
		var prevAbsTy = CGFloat.greatestFiniteMagnitude
		for ms in enterTimesMs {
			let t = ms / 1000.0
			let transform = RealWindowTestDriver.evaluateTransformAnimation(on: cardLayer, at: t)
			let d = RealWindowTestDriver.decomposeTransform2D(transform)
			precondition(
				abs(d.scaleX - 1.0) < 0.0001 && abs(d.scaleY - 1.0) < 0.0001,
				"Modal entrance at t=\(Int(ms))ms violated constant 1.0 scale: (\(d.scaleX), \(d.scaleY))"
			)
			precondition(
				abs(d.tx) < 0.0001,
				"Modal entrance at t=\(Int(ms))ms must translate purely vertically (tx=\(d.tx))"
			)
			let absTy = abs(d.ty)
			precondition(
				absTy <= prevAbsTy + 0.001,
				"Modal entrance vertical offset must decrease monotonically toward 0 (t=\(Int(ms))ms: \(absTy) > \(prevAbsTy))"
			)
			prevAbsTy = absTy
			if ms == 0 {
				precondition(abs(absTy - abs(ArcModalPalette.enterCardOffsetY)) <= 0.5, "Modal entrance must start offset by 32pt (got \(absTy))")
			} else if ms == 250 {
				precondition(absTy <= 0.01, "Modal entrance must settle at ty=0 by 250ms (got \(absTy))")
			}
		}

		// Render real composited frame at t=250ms and verify card pixels render in window center.
		let presentedRep = RealWindowTestDriver.captureAnimatedLayerBitmap(of: overlay, at: 0.25)
		let centerRect = NSRect(
			x: overlay.bounds.midX - 120,
			y: overlay.bounds.midY - 60,
			width: 240,
			height: 120
		)
		let centerAlpha = RealWindowTestDriver.averageAlpha(
			in: presentedRep,
			rectInView: centerRect,
			viewBounds: overlay.bounds,
			isFlipped: overlay.isFlipped
		)
		precondition(centerAlpha > 0.7, "Presented modal alert card must render visibly in window center (alpha=\(centerAlpha))")

		// Dismiss via ArcModalPresenter.cancelActiveModal and verify constant 1.0 scale on exit + zero focus-lock leaks.
		let didCancel = ArcModalPresenter.cancelActiveModal(in: driver.window)
		precondition(didCancel && cancelled, "Cancelling modal alert must invoke onCancel")
		precondition(
			RealWindowTestDriver.activeBasicAnimation(on: cardLayer, keyPath: "transform") != nil,
			"Animated modal exit must attach vertical-slide transform animation"
		)

		var prevExitAbsTy: CGFloat = -1.0
		for ms in enterTimesMs {
			let t = ms / 1000.0
			let transform = RealWindowTestDriver.evaluateTransformAnimation(on: cardLayer, at: t)
			let d = RealWindowTestDriver.decomposeTransform2D(transform)
			precondition(
				abs(d.scaleX - 1.0) < 0.0001 && abs(d.scaleY - 1.0) < 0.0001,
				"Modal exit at t=\(Int(ms))ms violated constant 1.0 scale: (\(d.scaleX), \(d.scaleY))"
			)
			precondition(abs(d.tx) < 0.0001, "Modal exit at t=\(Int(ms))ms must stay purely vertical (tx=\(d.tx))")
			let absTy = abs(d.ty)
			precondition(
				absTy >= prevExitAbsTy - 0.001,
				"Modal exit vertical offset must move monotonically away from 0 (t=\(Int(ms))ms: \(absTy) < \(prevExitAbsTy))"
			)
			prevExitAbsTy = absTy
		}

		// Finish dismissal synchronously and pump RunLoop to verify didDismissNotification releases all modal focus locks.
		overlay.dismiss(animated: false)
		driver.pumpMainRunLoop(for: 0.015)

		precondition(!ArcModalPresenter.isPresented(in: driver.window), "Dismissed modal must no longer be active")
		precondition(overlay.superview == nil, "Dismissed modal overlay must be removed from view hierarchy")
		precondition(
			layout.overlayController.focusLockOwners.isEmpty && !layout.overlayController.hasActiveFocusLock,
			"Dismissing modal alert must release all focus locks without leaks (remaining: \(layout.overlayController.focusLockOwners))"
		)
	}

	// MARK: - Invariant 8: Key-Capable Anchored Popover Survival & Icon/Emoji Tab Resize

	static func testInvariant8_AnchoredKeyPanelSurvivalAndIconPickerEmojiResize() {
		let driver = RealWindowTestDriver(size: NSSize(width: 960, height: 640))
		defer { driver.teardown() }

		let container = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		let anchorButton = NSView(frame: NSRect(x: 24, y: 420, width: 32, height: 32))
		container.addSubview(anchorButton)
		driver.mount(container)

		let profileID = UUID()
		let space = makeSpace(profileID: profileID, name: "Work", iconName: "star")
		let iconPicker = SidebarOutlineIconPickerPresenter()
		defer { iconPicker.dismiss() }

		iconPicker.presentSpaceIconPicker(
			for: space,
			anchorView: anchorButton,
			theme: .default,
			appearance: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
		)
		driver.pumpMainRunLoop(for: 0.02)

		guard let anchored = iconPicker.presenter, let panel = anchored.panel else {
			preconditionFailure("SidebarOutlineIconPickerPresenter must create an AnchoredPanelPresenter and panel")
		}
		precondition(anchored.isVisible, "Icon Picker must remain visible immediately after presentation")
		precondition(panel.allowsKeyWindow, "Icon Picker panel must be key-capable")

		// Simulating parent window resigning key (as occurs on makeKeyAndOrderFront) must NOT self-dismiss.
		NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: driver.window)
		driver.pumpMainRunLoop(for: 0.01)
		precondition(
			anchored.isVisible,
			"Key-capable Icon Picker must NOT self-dismiss on parent NSWindow.didResignKeyNotification"
		)

		// Typing characters and dragging near panel edges must NOT dismiss the popover.
		let typeEvent = driver.makeKeyEvent(keyCode: 0, characters: "a", charactersIgnoringModifiers: "a")
		_ = anchored.handleLocalEvent(typeEvent)
		precondition(anchored.isVisible, "Typing a character must NOT dismiss Icon Picker")

		let edgeDragEvent = NSEvent.mouseEvent(
			with: .leftMouseDragged,
			location: NSPoint(x: 2, y: 2),
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: panel.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1.0
		)!
		_ = anchored.handleLocalEvent(edgeDragEvent)
		precondition(anchored.isVisible, "Dragging near card edge must NOT dismiss Icon Picker")

		// Icon tab initial height matches iconTabHeight; switching to Emoji tab resizes card cleanly with zero 51pt clipping.
		let initialHeight = anchored.activeCardFrameInScreen.height
		let expectedIconHeight = SidebarIconPickerLayout.preferredSize(for: .icon, hasFolderTint: false).height
		let expectedEmojiSize = SidebarIconPickerLayout.preferredSize(for: .emoji, hasFolderTint: false)
		precondition(
			abs(initialHeight - expectedIconHeight) <= 2.0,
			"Icon Picker initial card height must match Icon tab height (\(expectedIconHeight)), got \(initialHeight)"
		)

		anchored.resizeCard(to: expectedEmojiSize, preservingTopEdge: true)
		let resizedCard = anchored.activeCardFrameInScreen
		precondition(
			abs(resizedCard.height - expectedEmojiSize.height) <= 1.0,
			"Switching Icon Picker to Emoji tab must grow card height to \(expectedEmojiSize.height)pt (got \(resizedCard.height)pt)"
		)
		if let stageView = anchored.stageView {
			precondition(
				abs(stageView.cardFrame.height - expectedEmojiSize.height) <= 1.0,
				"AnchoredPanelStageView cardFrame must update to Emoji tab height without 51pt clipping"
			)
		}

		// Also verify .outsideCardOrEscape survives ordinary keystrokes and edge drags while dismissing on plain Escape.
		var escapeConfig = AnchoredPanelConfiguration()
		escapeConfig.keyWithoutMain = true
		escapeConfig.dismissMode = .outsideCardOrEscape
		escapeConfig.dismissOnParentResignKey = true
		let escapePresenter = AnchoredPanelPresenter(configuration: escapeConfig)
		defer { escapePresenter.closeAndRelease() }

		var dismissReasons: [AnchoredPanelPresenter.DismissReason] = []
		escapePresenter.onDismiss = { dismissReasons.append($0) }
		escapePresenter.present(
			cardContentView: NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 180)),
			cardFrameInScreen: NSRect(x: 120, y: 120, width: 220, height: 180),
			parentWindow: driver.window,
			anchorControlView: anchorButton,
			isDark: false
		)
		precondition(escapePresenter.isVisible)
		_ = escapePresenter.handleLocalEvent(typeEvent)
		precondition(escapePresenter.isVisible, ".outsideCardOrEscape must not dismiss on ordinary typing keystrokes")
		let escEvent = driver.makeKeyEvent(keyCode: 53, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}")
		_ = escapePresenter.handleLocalEvent(escEvent)
		precondition(!escapePresenter.isVisible && dismissReasons == [.escapeKey], ".outsideCardOrEscape must dismiss on plain Escape")
	}

	// MARK: - Invariant 9: Folder Spring-Load Mid-Drag Preserves Active Drag

	static func testInvariant9_FolderSpringLoadMidDragPreservesActiveDrag() {
		let driver = RealWindowTestDriver(size: NSSize(width: 280, height: 540))
		defer { driver.teardown() }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 540))
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID, name: "Work")
		let spaceItem = SidebarSpaceItem(
			id: space.id, profileID: profileID, profileName: profile.name,
			name: space.name, iconName: space.iconName, theme: .default, isActive: true
		)
		let childTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Nested Doc",
			urlString: "https://nested.example/", isLive: true, depth: 1, section: .pinned
		)
		let folder = SidebarTreeNode(
			id: UUID(), kind: .folder, title: "Specs",
			isCollapsed: true, depth: 0, section: .pinned, children: [childTab]
		)
		let draggedTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Draft PR",
			urlString: "https://pr.example/", isLive: true, depth: 0, section: .today
		)

		sidebar.update(SidebarSnapshot(
			activeItemID: draggedTab.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [folder],
			todayNodes: [draggedTab],
			animated: false
		))
		driver.flushLayoutAndDisplay()

		_ = sidebar.model.beginDrag(draggedTab.id)
		precondition(sidebar.model.draggedItemID == draggedTab.id && sidebar.model.hasActiveDrag, "Drag must start cleanly")

		// Folder spring-load toggling collapsed state mid-drag must NEVER clear draggedItemID.
		sidebar.model.toggleFolderCollapsed(folder.id)
		precondition(
			sidebar.model.draggedItemID == draggedTab.id && sidebar.model.hasActiveDrag,
			"Folder spring-load via toggleFolderCollapsed must preserve draggedItemID mid-drag"
		)

		sidebar.model.expandFolderForDragSpringLoad(folder.id)
		precondition(
			sidebar.model.draggedItemID == draggedTab.id && sidebar.model.hasActiveDrag,
			"expandFolderForDragSpringLoad must preserve draggedItemID mid-drag"
		)

		sidebar.model.finishDrag()
		precondition(sidebar.model.draggedItemID == nil && !sidebar.model.hasActiveDrag)
	}

	// MARK: - Invariant 10: Trackpad Space Swipe Consumed-Idle Visual & Lock Cleanup

	static func testInvariant10_TrackpadSpaceSwipeConsumedIdleVisualCleanup() {
		let driver = RealWindowTestDriver(size: NSSize(width: 280, height: 540))
		defer { driver.teardown() }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 540))
		var swipeActiveTransitions: [Bool] = []
		sidebar.onSpaceSwipeActiveChanged = { active in
			swipeActiveTransitions.append(active)
		}
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let spaceA = makeSpace(profileID: profileID, name: "Work", iconName: "briefcase", sortOrder: 0)
		let spaceB = makeSpace(profileID: profileID, name: "Play", iconName: "sparkles", sortOrder: 1)
		let items = [
			SidebarSpaceItem(id: spaceA.id, profileID: profileID, profileName: profile.name, name: spaceA.name, iconName: spaceA.iconName, theme: .default, isActive: true),
			SidebarSpaceItem(id: spaceB.id, profileID: profileID, profileName: profile.name, name: spaceB.name, iconName: spaceB.iconName, theme: .ocean, isActive: false)
		]

		sidebar.update(SidebarSnapshot(
			activeSpace: spaceA,
			activeProfile: profile,
			spaces: items,
			profiles: [profile],
			activeSpaceID: spaceA.id,
			activeTheme: .default,
			animated: false
		))
		driver.flushLayoutAndDisplay()

		// 1. Begin horizontal trackpad swipe past threshold so live tracking & auto-hide lock engage.
		let t0: TimeInterval = 100.0
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, momentumPhase: [], timestamp: t0)
		_ = sidebar.processScrollSwipe(deltaX: -24, deltaY: 0, phase: .changed, momentumPhase: [], timestamp: t0 + 0.016)
		precondition(
			abs(sidebar.liveSwipeTranslationX) > 1.0 && swipeActiveTransitions.last == true,
			"Horizontal swipe past deadzone must engage live swipe tracking and auto-hide lock"
		)

		// 2. Return finger back to within +-0.5pt of origin and release (.consumedIdle path).
		let returnDelta = -sidebar.liveSwipeTranslationX
		_ = sidebar.processScrollSwipe(deltaX: returnDelta, deltaY: 0, phase: .changed, momentumPhase: [], timestamp: t0 + 0.032)
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, momentumPhase: [], timestamp: t0 + 0.048)

		precondition(
			abs(sidebar.liveSwipeTranslationX) < 0.01,
			"Returning swipe near +-0.5pt (.consumedIdle) must reset liveSwipeTranslationX to 0 (got \(sidebar.liveSwipeTranslationX))"
		)
		precondition(!sidebar.isHorizontalSpaceSwipeActive, ".consumedIdle must clear isHorizontalSpaceSwipeActive")
		precondition(!sidebar.isSwipeClipLayerVisible, ".consumedIdle must hide swipeClipLayer")
		precondition(!sidebar.hasSwipeContentMask, ".consumedIdle must remove swipeContentMaskLayer")
		precondition(
			swipeActiveTransitions.last == false,
			".consumedIdle must release the .spaceSwipe floating sidebar auto-hide lock (transitions=\(swipeActiveTransitions))"
		)
	}

	// MARK: - Invariant 11: Drop Into Empty Today Section or Below Last Row

	static func testInvariant11_DropIntoEmptyTodayOrBelowLastRowResolvesToSectionEnd() {
		let profileID = UUID()
		let spaceID = UUID()
		let pinnedTabID = UUID()
		let todayTabID = UUID()
		let draggedTabID = UUID()
		let draggedFolderID = UUID()

		let tabPayload = DragPayload(
			itemID: draggedTabID,
			itemKind: .tab,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned
		)
		let folderPayload = DragPayload(
			itemID: draggedFolderID,
			itemKind: .folder,
			sourceProfileID: profileID,
			sourceSpaceID: spaceID,
			sourceSection: .pinned
		)

		// Case A: Empty Today section (Pinned row + divider, zero Today rows).
		let emptyTodaySnapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			treeDocumentRows: [
				.init(
					itemID: pinnedTabID,
					kind: .tab,
					section: .pinned,
					rect: CGRect(x: 0, y: 0, width: 240, height: 36)
				)
			],
			dividerRect: CGRect(x: 0, y: 40, width: 240, height: 18),
			treeViewportRect: CGRect(x: 0, y: 0, width: 240, height: 420)
		)
		let emptyTodayDrop = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 120, y: 180),
			payload: tabPayload,
			snapshot: emptyTodaySnapshot,
			previousTarget: nil,
			hysteresisLockActive: false
		)
		precondition(
			emptyTodayDrop == .sectionEnd(section: .today, parentFolderID: nil),
			"Dropping a tab into empty Today section must resolve to .sectionEnd(.today, nil), got \(String(describing: emptyTodayDrop))"
		)
		let emptyTodayFolderDrop = DropTargetEvaluator.evaluate(
			point: CGPoint(x: 120, y: 180),
			payload: folderPayload,
			snapshot: emptyTodaySnapshot,
			previousTarget: nil,
			hysteresisLockActive: false
		)
		precondition(
			emptyTodayFolderDrop == nil,
			"Dropping a folder into empty Today section must be rejected (got \(String(describing: emptyTodayFolderDrop)))"
		)

		// Case B: Populated Today section, dropping >6pt below the last Today row.
		let populatedTodaySnapshot = RestingGeometrySnapshot(
			activeProfileID: profileID,
			activeSpaceID: spaceID,
			treeDocumentRows: [
				.init(
					itemID: pinnedTabID,
					kind: .tab,
					section: .pinned,
					rect: CGRect(x: 0, y: 0, width: 240, height: 36)
				),
				.init(
					itemID: todayTabID,
					kind: .tab,
					section: .today,
					rect: CGRect(x: 0, y: 64, width: 240, height: 36)
				)
			],
			dividerRect: CGRect(x: 0, y: 40, width: 240, height: 18),
			treeViewportRect: CGRect(x: 0, y: 0, width: 240, height: 420)
		)
		for probeY in [CGFloat(124), 260, 400] {
			let dropBelow = DropTargetEvaluator.evaluate(
				point: CGPoint(x: 120, y: probeY),
				payload: tabPayload,
				snapshot: populatedTodaySnapshot,
				previousTarget: nil,
				hysteresisLockActive: false
			)
			precondition(
				dropBelow == .sectionEnd(section: .today, parentFolderID: nil),
				"Dropping tab at y=\(probeY) (>6pt below last Today row) must resolve to .sectionEnd(.today, nil), got \(String(describing: dropBelow))"
			)
		}
	}

	// MARK: - Invariant 12: Peek Action Rail Click Hits Button Instead of Backdrop

	static func testInvariant12_PeekActionRailClickHitsButtonInsteadOfBackdrop() {
		let driver = RealWindowTestDriver(size: NSSize(width: 960, height: 640))
		defer { driver.teardown() }

		let peek = StagePeekContainerView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		var dismissCount = 0
		peek.model.urlString = "https://example.com/article"
		peek.model.title = "Example Article"
		peek.model.canOpenInSplit = true
		peek.model.isPresented = true
		peek.model.onDismiss = { dismissCount += 1 }
		peek.isHidden = false
		driver.mount(peek)
		driver.pumpMainRunLoop(for: 0.02)
		driver.flushLayoutAndDisplay()

		let railFrame = peek.actionRailHostingView.frame
		precondition(!railFrame.isEmpty, "Peek actionRailHostingView must have non-empty frame")

		let bleed = StagePeekActionRailView.shadowBleed
		let buttonSize = StagePeekActionRailView.buttonSize
		let spacing = StagePeekActionRailView.buttonSpacing
		let radius = buttonSize * 0.5
		let buttonCount = 4

		// Every circular rail button center must hit-test inside actionRailHostingView (never falling through to backdrop).
		for index in 0..<buttonCount {
			let centerInRail = NSPoint(
				x: bleed + radius,
				y: bleed + radius + CGFloat(index) * (buttonSize + spacing)
			)
			let centerInWindow = driver.windowPoint(from: centerInRail, in: peek.actionRailHostingView)
			let hit = driver.hitTest(windowPoint: centerInWindow)
			precondition(
				hit != nil && (hit === peek.actionRailHostingView || hit!.isDescendant(of: peek.actionRailHostingView)),
				"Peek action rail button \(index) must hit-test actionRailHostingView, not backdrop (got \(String(describing: hit)))"
			)
			precondition(hit !== peek, "Peek action rail button \(index) must NOT fall through to backdrop StagePeekContainerView")
		}

		// Clicking empty backdrop to the left of the Peek card hits StagePeekContainerView and dismisses Peek.
		let backdropPoint = driver.windowPoint(from: NSPoint(x: 12, y: peek.bounds.midY), in: peek)
		let backdropHit = driver.hitTest(windowPoint: backdropPoint)
		precondition(backdropHit === peek, "Empty backdrop outside card and rail must hit StagePeekContainerView")
		peek.mouseDown(with: driver.makeMouseEvent(type: .leftMouseDown, windowPoint: backdropPoint, clickCount: 1))
		precondition(dismissCount == 1, "Clicking empty Peek backdrop must invoke onDismiss once (got \(dismissCount))")
	}

	// MARK: - Invariant 13: Inline Rename Resigns First Responder Cleanly on Enter & Escape

	static func testInvariant13_InlineRenameResignsFirstResponderOnEnterAndEscape() {
		let arcWindow = ArcWindow()
		let driver = RealWindowTestDriver(existingWindow: arcWindow, size: NSSize(width: 280, height: 540))
		defer { driver.teardown() }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 540))
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID, name: "Work")
		let spaceItem = SidebarSpaceItem(
			id: space.id, profileID: profileID, profileName: profile.name,
			name: space.name, iconName: space.iconName, theme: .default, isActive: true
		)
		let tab1 = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Design Spec",
			urlString: "https://spec.example/", isLive: true, depth: 0, section: .pinned
		)
		let tab2 = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Release Notes",
			urlString: "https://notes.example/", isLive: true, depth: 0, section: .today
		)

		sidebar.update(SidebarSnapshot(
			activeItemID: tab1.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [tab1],
			todayNodes: [tab2],
			animated: false
		))
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				guard let outline = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar) else {
					return false
				}
				return outline.nodeStore.item(for: .tab(tab2.id)) != nil
			},
			"SidebarOutlineView must mount both tabs"
		)
		guard let outline = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar),
		      let item1 = outline.nodeStore.item(for: .tab(tab1.id)),
		      let item2 = outline.nodeStore.item(for: .tab(tab2.id)) else {
			preconditionFailure("Expected mounted SidebarOutlineView and tab items")
		}
		driver.flushLayoutAndDisplay()

		let row1 = outline.row(forItem: item1)
		let row2 = outline.row(forItem: item2)
		guard let cell1 = outline.view(atColumn: 0, row: row1, makeIfNecessary: false) as? SidebarTabRowCellView,
		      let cell2 = outline.view(atColumn: 0, row: row2, makeIfNecessary: false) as? SidebarTabRowCellView else {
			preconditionFailure("Expected live SidebarTabRowCellView instances for tab1 and tab2")
		}

		// Part A: Commit inline rename with Enter resigns first responder cleanly.
		var committedTitle: String?
		var webFocusRestoredOnEnter = false
		cell1.onCommitRename = { _, title in committedTitle = title }
		cell1.onRestoreWebFocus = { webFocusRestoredOnEnter = true }
		cell1.beginInlineRename()
		driver.pumpMainRunLoop(for: 0.01)
		guard let editor1 = cell1.inlineRenameField.currentEditor() as? NSTextView else {
			preconditionFailure("Active inline rename on cell1 must install an NSTextView field editor")
		}
		precondition(arcWindow.firstResponder === editor1, "cell1 field editor must be window firstResponder during rename")

		cell1.inlineRenameField.stringValue = "Updated Spec"
		let enterHandled = cell1.control(cell1.inlineRenameField, textView: editor1, doCommandBy: #selector(NSResponder.insertNewline(_:)))
		precondition(enterHandled, "Enter must be handled by inline rename delegate")
		precondition(!cell1.isRenaming, "cell1 must exit renaming state on Enter")
		precondition(committedTitle == "Updated Spec", "Enter must commit edited title (got \(committedTitle ?? "nil"))")
		precondition(webFocusRestoredOnEnter, "Enter must request web-focus restoration")
		precondition(
			arcWindow.firstResponder !== cell1.inlineRenameField && arcWindow.firstResponder !== cell1.inlineRenameField.currentEditor(),
			"Enter must resign first responder from inlineRenameField"
		)

		// Part B: Cancel inline rename with Escape resigns first responder cleanly.
		var cancelledID: UUID?
		var webFocusRestoredOnEscape = false
		cell2.onCancelRename = { id in cancelledID = id }
		cell2.onRestoreWebFocus = { webFocusRestoredOnEscape = true }
		cell2.beginInlineRename()
		driver.pumpMainRunLoop(for: 0.01)
		guard let editor2 = cell2.inlineRenameField.currentEditor() as? NSTextView else {
			preconditionFailure("Active inline rename on cell2 must install an NSTextView field editor")
		}
		precondition(arcWindow.firstResponder === editor2, "cell2 field editor must be window firstResponder during rename")

		let escHandled = cell2.control(cell2.inlineRenameField, textView: editor2, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
		precondition(escHandled, "Escape must be handled by inline rename delegate")
		precondition(!cell2.isRenaming, "cell2 must exit renaming state on Escape")
		precondition(cancelledID == tab2.id, "Escape must fire cancel callback for tab2")
		precondition(webFocusRestoredOnEscape, "Escape must request web-focus restoration")
		precondition(
			arcWindow.firstResponder !== cell2.inlineRenameField && arcWindow.firstResponder !== cell2.inlineRenameField.currentEditor(),
			"Escape must resign first responder from inlineRenameField"
		)
	}

	// MARK: - Invariant 14: Expanded Folder Never Widens SidebarOutlineView Or Clips Row Pills

	static func testInvariant14_ExpandedFolderNeverWidensOutlineOrClipsRowPills() {
		let driver = RealWindowTestDriver(size: NSSize(width: 256, height: 560))
		defer { driver.teardown() }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 256, height: 560))
		driver.mount(sidebar)

		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profileID, name: "Dev")
		let spaceItem = SidebarSpaceItem(
			id: space.id,
			profileID: profileID,
			profileName: profile.name,
			name: space.name,
			iconName: space.iconName,
			theme: .default,
			isActive: true
		)

		let deepChild = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Nested Deep Utility With An Extremely Long Unwrapped Page Title For Regression Testing",
			urlString: "https://squoosh.app/deep",
			isLive: true,
			depth: 2,
			section: .pinned
		)
		let nestedFolder = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Sub-Tools",
			isCollapsed: false,
			depth: 1,
			section: .pinned,
			children: [deepChild]
		)
		let childTab = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Squoosh - Image Compression — Long Indented Child Title",
			urlString: "https://squoosh.app/",
			isLive: true,
			depth: 1,
			section: .pinned
		)
		let folderID = UUID()
		let collapsedFolder = SidebarTreeNode(
			id: folderID,
			kind: .folder,
			title: "Utils",
			isCollapsed: true,
			depth: 0,
			section: .pinned,
			children: [childTab, nestedFolder]
		)
		let trailingTab = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "project-cvsa/cvsa: CVSA: The unified platform",
			urlString: "https://github.com/project-cvsa/cvsa",
			isLive: true,
			depth: 0,
			section: .pinned
		)

		// 1. Mount collapsed first.
		sidebar.update(SidebarSnapshot(
			activeItemID: trailingTab.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [collapsedFolder, trailingTab],
			todayNodes: [],
			animated: false
		))
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				guard let outline = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar) else {
					return false
				}
				return outline.nodeStore.item(for: .folder(folderID)) != nil
			},
			"SidebarOutlineView must mount collapsed folder"
		)
		guard let outline = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar),
		      let scrollView = outline.enclosingScrollView else {
			preconditionFailure("Expected mounted SidebarOutlineView inside NSScrollView")
		}
		precondition(!outline.autoresizesOutlineColumn, "SidebarOutlineView must disable autoresizesOutlineColumn")

		// 2. Expand folder (and nested subfolder) with long indented children.
		let expandedFolder = SidebarTreeNode(
			id: folderID,
			kind: .folder,
			title: "Utils",
			isCollapsed: false,
			depth: 0,
			section: .pinned,
			children: [childTab, nestedFolder]
		)
		sidebar.update(SidebarSnapshot(
			activeItemID: childTab.id,
			activeSpace: space,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: .default,
			pinnedNodes: [expandedFolder, trailingTab],
			todayNodes: [],
			animated: false
		))
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				outline.numberOfRows >= 5
			},
			"Expanding Utils and Sub-Tools must expose indented child rows (rows=\(outline.numberOfRows))"
		)
		driver.flushLayoutAndDisplay()

		let clipWidth = scrollView.contentView.bounds.width
		let colWidth = outline.tableColumns.first?.width ?? 0
		precondition(
			outline.frame.width <= clipWidth + 0.5,
			"Expanded folder must never widen SidebarOutlineView past clipView (outline=\(outline.frame.width), clip=\(clipWidth))"
		)
		precondition(
			colWidth <= clipWidth + 0.5,
			"Expanded folder must never widen tableColumn past clipView (column=\(colWidth), clip=\(clipWidth))"
		)

		let outerPad = SidebarAppearance.outerHorizontalPadding
		for row in 0..<outline.numberOfRows {
			guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) else { continue }
			cell.layoutSubtreeIfNeeded()
			let cellInClip = scrollView.contentView.convert(cell.bounds, from: cell)
			precondition(
				cellInClip.maxX <= clipWidth + 0.5,
				"Row \(row) cell must never extend past clipView right edge (maxX=\(cellInClip.maxX), clip=\(clipWidth))"
			)
			if cell is SidebarFolderRowCellView || cell is SidebarTabRowCellView {
				guard let pill = cell.subviews.first else {
					preconditionFailure("Row \(row) must have a leading pill subview")
				}
				let pillInClip = scrollView.contentView.convert(pill.frame, from: cell)
				precondition(
					abs(pillInClip.minX - outerPad) <= 0.5,
					"Row \(row) pill left margin must equal outerHorizontalPadding (minX=\(pillInClip.minX), expected=\(outerPad))"
				)
				precondition(
					abs((clipWidth - pillInClip.maxX) - outerPad) <= 0.5,
					"Row \(row) pill right margin must match outerHorizontalPadding without clipping (maxX=\(pillInClip.maxX), clip=\(clipWidth), expectedRightMargin=\(outerPad))"
				)
			}
		}
	}

	// MARK: - Invariant 15: Folder Hover Preview Neutral Appearance, Deliberate Dwell, Corridor & Left-Center Pop-Out Animation

	static func testInvariant15_FolderHoverPreviewAppearanceDwellCorridorAndPopOutAnimation() {
		let previousReduceMotion = ArcMotion.reduceMotionOverride
		ArcMotion.reduceMotionOverride = false
		defer { ArcMotion.reduceMotionOverride = previousReduceMotion }

		let driver = RealWindowTestDriver(size: NSSize(width: 960, height: 700))
		defer { driver.teardown() }

		let host = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 700))
		host.wantsLayer = true
		let overlay = SidebarFolderPreviewOverlayView(frame: host.bounds)
		overlay.allowsOffscreenAnimationForTesting = true
		host.addSubview(overlay)
		driver.mount(host)

		let now = Date()
		var folderAChildren: [SidebarTreeNode] = []
		for idx in 0..<7 {
			let created = now.addingTimeInterval(TimeInterval(-(idx + 1) * 3600))
			folderAChildren.append(
				SidebarTreeNode(
					id: UUID(),
					kind: .tab,
					title: "Design Specification Part \(idx + 1)",
					urlString: "https://example.com/spec/\(idx)",
					isLive: idx == 0,
					depth: 1,
					section: .pinned,
					createdAt: created
				)
			)
		}
		let folderA = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Docs",
			isCollapsed: true,
			depth: 0,
			section: .pinned,
			children: folderAChildren
		)
		let folderB = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Archive",
			isCollapsed: true,
			depth: 0,
			section: .pinned,
			children: [
				SidebarTreeNode(
					id: UUID(),
					kind: .tab,
					title: "Quarterly Notes",
					urlString: "https://example.com/notes",
					isLive: false,
					depth: 1,
					section: .pinned,
					createdAt: Date().addingTimeInterval(-86_400)
				),
			]
		)

		// (a) Neutral macOS System Light (#FFFFFF) / Dark (#212222) surface independent of tinted Space theme.
		let sageGreenDarkFlagTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.675, green: 0.737, blue: 0.682, alpha: 1.0)],
			intensityFactor: 0.9,
			noiseFactor: 0.04,
			isVibrant: true,
			appearance: "dark"
		)

		driver.window.appearance = NSAppearance(named: .aqua)
		overlay.present(folder: folderA, theme: sageGreenDarkFlagTheme, sidebarRightX: 248, rowMidYFromTop: 340, animated: true)
		driver.flushLayoutAndDisplay()

		let lightBG = BrowserAppearance.resolveSRGB(
			NSColor(cgColor: overlay.contentBackgroundLayer?.backgroundColor ?? NSColor.clear.cgColor) ?? .clear,
			appearance: NSAppearance(named: .aqua)
		)
		precondition(
			abs(lightBG.redComponent - 1.0) < 0.01
				&& abs(lightBG.greenComponent - 1.0) < 0.01
				&& abs(lightBG.blueComponent - 1.0) < 0.01,
			"Light-mode folder preview must stay pure white #FFFFFF even over sage-green Space theme (got r=\(lightBG.redComponent), g=\(lightBG.greenComponent), b=\(lightBG.blueComponent))"
		)

		// (b) Outer border, Dark inner rim, drop shadow, -4pt sidebar overlap, and -40pt tracking bridge.
		guard let panelLayer = overlay.panelLayer else {
			preconditionFailure("Folder preview panel must have a live CALayer")
		}
		precondition(
			overlay.outerBorderOverlayLayer.borderWidth > 0
				&& overlay.outerBorderOverlayLayer.borderColor != nil
				&& (overlay.outerBorderOverlayLayer.borderColor?.alpha ?? 0) > 0.25,
			"Folder preview must render a crisp outer border in Light mode"
		)
		precondition(
			overlay.innerBorderOverlayLayer.isHidden,
			"Light-mode folder preview inner highlight border must remain hidden"
		)
		precondition(
			panelLayer.shadowOpacity >= 0.35 && panelLayer.shadowRadius >= 14.0 && panelLayer.shadowOffset.height < 0,
			"Folder preview must render downward drop shadow (opacity=\(panelLayer.shadowOpacity), radius=\(panelLayer.shadowRadius), offset=\(panelLayer.shadowOffset))"
		)
		precondition(
			abs(overlay.panelFrame.minX - 244.0) <= 1.0,
			"Folder preview must overlap sidebar right edge by -4pt (minX=\(overlay.panelFrame.minX), sidebarRightX=248)"
		)
		if let trackingRect = overlay.currentPanelTrackingRect {
			precondition(
				trackingRect.minX <= -39.5 && trackingRect.width >= overlay.panelFrame.width + 39.5,
				"Folder preview NSTrackingArea must extend 40pt leftward across the sidebar seam (got \(trackingRect))"
			)
		} else {
			preconditionFailure("Folder preview must install an NSTrackingArea")
		}

		// (d) Left-center anchored pop-out scale (< 1.0 -> 1.0) + opacity (0 -> 1) without frame jump.
		precondition(
			abs(panelLayer.anchorPoint.x - 0.0) < 0.001 && abs(panelLayer.anchorPoint.y - 0.5) < 0.01,
			"Unclamped folder preview must anchor at left-center (0, 0.5) (got \(panelLayer.anchorPoint))"
		)
		precondition(
			abs(panelLayer.frame.minX - overlay.panelFrame.minX) <= 0.5
				&& abs(panelLayer.frame.minY - overlay.panelFrame.minY) <= 0.5
				&& abs(panelLayer.frame.width - overlay.panelFrame.width) <= 0.5
				&& abs(panelLayer.frame.height - overlay.panelFrame.height) <= 0.5,
			"Adjusted CALayer anchorPoint must not jump panel layer frame (layer=\(panelLayer.frame), panel=\(overlay.panelFrame))"
		)
		guard let scaleAnim = panelLayer.animation(forKey: SidebarFolderPreviewOverlayView.popInScaleAnimationKey) as? CABasicAnimation,
		      let opacityAnim = panelLayer.animation(forKey: SidebarFolderPreviewOverlayView.popInOpacityAnimationKey) as? CABasicAnimation else {
			preconditionFailure("Presenting folder preview must attach both scale and opacity pop-out animations")
		}
		if let fromTransform = (scaleAnim.fromValue as? NSValue)?.caTransform3DValue {
			precondition(
				fromTransform.m11 < 0.99 && fromTransform.m11 >= 0.85,
				"Pop-out animation must scale up from < 1.0 (got m11=\(fromTransform.m11))"
			)
		} else {
			preconditionFailure("Scale animation must animate CATransform3D fromValue")
		}
		precondition(
			((opacityAnim.fromValue as? NSNumber)?.floatValue ?? 1.0) < 0.1
				&& ((opacityAnim.toValue as? NSNumber)?.floatValue ?? 0.0) > 0.99,
			"Pop-out animation must animate opacity from 0 to 1"
		)

		// Verify Dark mode surface (#212222) and Dark inner border regardless of bright light Space theme.
		let brightLightTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.95, green: 0.92, blue: 0.86, alpha: 1.0)],
			intensityFactor: 0.85,
			noiseFactor: 0.04,
			isVibrant: false,
			appearance: "light"
		)
		driver.window.appearance = NSAppearance(named: .darkAqua)
		overlay.applyTheme(brightLightTheme)
		driver.flushLayoutAndDisplay()
		let darkBG = BrowserAppearance.resolveSRGB(
			NSColor(cgColor: overlay.contentBackgroundLayer?.backgroundColor ?? NSColor.clear.cgColor) ?? .clear,
			appearance: NSAppearance(named: .darkAqua)
		)
		precondition(
			abs(darkBG.redComponent - 0.129) < 0.015
				&& abs(darkBG.greenComponent - 0.133) < 0.015
				&& abs(darkBG.blueComponent - 0.133) < 0.015,
			"Dark-mode folder preview must stay neutral #212222 even over a light Space theme (got r=\(darkBG.redComponent), g=\(darkBG.greenComponent), b=\(darkBG.blueComponent))"
		)
		precondition(
			!overlay.innerBorderOverlayLayer.isHidden
				&& (overlay.innerBorderOverlayLayer.borderColor?.alpha ?? 0) > 0.18,
			"Dark-mode folder preview must show white inner highlight border"
		)

		// Verify dismiss animation reverses cleanly and re-showing mid-dismiss cancels exit cleanly.
		overlay.hide(restoreFocus: false, animated: true)
		precondition(overlay.isDismissing, "Animated hide must enter dismissing state")
		precondition(
			panelLayer.animation(forKey: SidebarFolderPreviewOverlayView.dismissScaleAnimationKey) != nil
				&& panelLayer.animation(forKey: SidebarFolderPreviewOverlayView.dismissOpacityAnimationKey) != nil,
			"Animated dismiss must attach reverse scale + opacity animations"
		)
		overlay.present(folder: folderA, theme: sageGreenDarkFlagTheme, sidebarRightX: 248, rowMidYFromTop: 60, animated: true)
		driver.flushLayoutAndDisplay()
		precondition(overlay.isEffectivelyVisible && !overlay.isDismissing, "Re-showing mid-dismiss must cancel exit cleanly")
		precondition(
			overlay.panelAnchorNormalizedY > 0.80,
			"Top-clamped folder preview must dynamically align left-edge anchor toward top folder row (got y=\(overlay.panelAnchorNormalizedY))"
		)
		precondition(
			abs(panelLayer.frame.minX - overlay.panelFrame.minX) <= 0.5
				&& abs(panelLayer.frame.minY - overlay.panelFrame.minY) <= 0.5,
			"Clamped anchor must not corrupt layer frame geometry"
		)

		// Reduce Motion must present/dismiss instantaneously without animations.
		ArcMotion.reduceMotionOverride = true
		overlay.hide(restoreFocus: false, animated: true)
		precondition(overlay.isHidden && !overlay.isDismissing, "Reduce Motion hide must finish immediately")
		overlay.present(folder: folderA, theme: sageGreenDarkFlagTheme, sidebarRightX: 248, rowMidYFromTop: 340, animated: true)
		precondition(
			panelLayer.animation(forKey: SidebarFolderPreviewOverlayView.popInScaleAnimationKey) == nil,
			"Reduce Motion present must skip scale animation"
		)
		ArcMotion.reduceMotionOverride = false

		// (c) Deliberate non-aggressive hover dwell (does not open at t=0 or t=100ms, cancels on leave, opens after dwell).
		let model = SidebarViewModel()
		let profile = ProfileRecord(id: UUID(), engineKey: "main", name: "Main")
		let space = makeSpace(profileID: profile.id, name: "Main")
		model.update(SidebarSnapshot(
			activeSpace: space,
			activeProfile: profile,
			spaces: [SidebarSpaceItem(id: space.id, profileID: profile.id, profileName: profile.name, name: space.name, iconName: space.iconName, theme: sageGreenDarkFlagTheme, isActive: true)],
			profiles: [profile],
			activeSpaceID: space.id,
			activeTheme: sageGreenDarkFlagTheme,
			pinnedNodes: [folderA, folderB],
			todayNodes: [],
			animated: false
		))

		model.folderRowHoverChanged(folderID: folderA.id, isCollapsed: true, hovered: true, rowMidYFromTop: 220)
		precondition(model.hoveredFolderPreview == nil, "Hover preview must not pop open immediately at t=0")
		driver.pumpMainRunLoop(for: 0.12)
		precondition(model.hoveredFolderPreview == nil, "Hover preview must not pop open at t=120ms before deliberate 380ms dwell")

		// Leaving before dwell completes must cancel cleanly so passing across folders never flashes popups.
		model.folderRowHoverChanged(folderID: folderA.id, isCollapsed: true, hovered: false)
		driver.pumpMainRunLoop(for: 0.35)
		precondition(model.hoveredFolderPreview == nil, "Leaving folder before dwell completes must cancel pending popup")

		// Deliberate dwell opens preview after ~380ms.
		model.folderRowHoverChanged(folderID: folderA.id, isCollapsed: true, hovered: true, rowMidYFromTop: 220)
		precondition(
			waitUntil(maxDuration: 0.65, step: 0.01) { model.hoveredFolderPreview?.folderID == folderA.id },
			"Hover preview must open after deliberate 380ms dwell"
		)

		// Switching to another collapsed folder while open uses crisp 160ms switch dwell (not instant).
		model.folderRowHoverChanged(folderID: folderA.id, isCollapsed: true, hovered: false)
		model.folderRowHoverChanged(folderID: folderB.id, isCollapsed: true, hovered: true, rowMidYFromTop: 260)
		precondition(model.hoveredFolderPreview?.folderID == folderA.id, "Switching folders must wait for crisp switch dwell")
		precondition(
			waitUntil(maxDuration: 0.35, step: 0.01) { model.hoveredFolderPreview?.folderID == folderB.id },
			"Switching to another collapsed folder must settle after ~160ms switch dwell"
		)

		// Search focus pin keeps preview open even after leaving row/card.
		model.folderPreviewSearchFocusChanged(true)
		model.folderRowHoverChanged(folderID: folderB.id, isCollapsed: true, hovered: false)
		driver.pumpMainRunLoop(for: 0.12)
		precondition(model.hoveredFolderPreview?.folderID == folderB.id, "Active search focus must keep folder preview open")
		model.folderPreviewSearchFocusChanged(false)
		precondition(
			waitUntil(maxDuration: 0.25, step: 0.01) { model.hoveredFolderPreview == nil },
			"Releasing search focus while outside folder and card must dismiss preview cleanly"
		)

		// Diagonal safe corridor verifies rightward aim cone (|dy/dx| <= 3.0) vs vertical/leftward motion.
		precondition(
			FolderHoverBridgeGeometry.isMovingTowardPreviewCard(
				from: NSPoint(x: 120, y: 300),
				to: NSPoint(x: 140, y: 340),
				sidebarRightEdgeX: 248
			),
			"Diagonal rightward motion within |dy/dx| <= 3.0 must stay inside safe corridor"
		)
		precondition(
			!FolderHoverBridgeGeometry.isMovingTowardPreviewCard(
				from: NSPoint(x: 120, y: 300),
				to: NSPoint(x: 120, y: 340),
				sidebarRightEdgeX: 248
			),
			"Pure vertical motion between sidebar rows must exit safe corridor immediately"
		)
		precondition(
			!FolderHoverBridgeGeometry.isMovingTowardPreviewCard(
				from: NSPoint(x: 140, y: 300),
				to: NSPoint(x: 120, y: 310),
				sidebarRightEdgeX: 248
			),
			"Leftward motion away from card must exit safe corridor immediately"
		)

		// (d) Right-clicking to open a context menu immediately dismisses an open Folder Hover Preview,
		// cancels any pending dwell timer, and suppresses new hover popups while the context menu is open.
		model.presentFolderPreviewImmediately(folderID: folderA.id, rowMidYFromTop: 220)
		precondition(model.hoveredFolderPreview?.folderID == folderA.id, "Preview must be open before right-click")
		let menuController = SidebarOutlineMenuController()
		menuController.model = model
		let folderMenu = menuController.buildFolderMenu(
			node: folderA,
			anchorView: driver.window.contentView!,
			theme: sageGreenDarkFlagTheme,
			appearance: NSAppearance(named: .aqua)!
		)
		precondition(folderMenu != nil, "buildFolderMenu must return a menu")
		precondition(model.hoveredFolderPreview == nil, "Opening folder context menu must immediately dismiss open Folder Hover Preview")
		precondition(model.isContextMenuOpen, "SidebarViewModel must track open context menu state")

		// While context menu is open, hover dwell must be suppressed.
		model.folderRowHoverChanged(folderID: folderB.id, isCollapsed: true, hovered: true, rowMidYFromTop: 260)
		driver.pumpMainRunLoop(for: 0.45)
		precondition(model.hoveredFolderPreview == nil, "Hover preview must stay suppressed while context menu is open")

		// Closing context menu restores normal hover behavior; pending dwell must cancel on subsequent right-click.
		menuController.menuDidClose(folderMenu!)
		precondition(!model.isContextMenuOpen, "menuDidClose must clear open context menu state")
		model.folderRowHoverChanged(folderID: folderA.id, isCollapsed: true, hovered: true, rowMidYFromTop: 220)
		driver.pumpMainRunLoop(for: 0.10)
		precondition(model.hoveredFolderPreview == nil, "Pending dwell should not have fired at 100ms")
		let tabMenu = menuController.buildFolderMenu(
			node: folderA,
			anchorView: driver.window.contentView!,
			theme: sageGreenDarkFlagTheme,
			appearance: NSAppearance(named: .aqua)!
		)
		precondition(tabMenu != nil)
		driver.pumpMainRunLoop(for: 0.42)
		precondition(model.hoveredFolderPreview == nil, "Right-clicking during pending dwell must cancel dwell timer so preview never pops over menu")
		menuController.menuDidClose(tabMenu!)
	}

	// MARK: - Invariant 16: Inline URL Bar & Command Bar System-Appearance Frosted Glass

	static func testInvariant16_InlineURLBarAndCommandBarSystemFrostedGlass() {
		let arcWindow = ArcWindow()
		let driver = RealWindowTestDriver(existingWindow: arcWindow, size: NSSize(width: 1000, height: 700))
		defer { driver.teardown() }

		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let delegate = MockCommandBarDelegate()
		layout.inlineURLBar.delegate = delegate
		layout.commandBar.delegate = delegate
		driver.mount(layout)

		let lightSageTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 94.0 / 255.0, green: 110.0 / 255.0, blue: 94.0 / 255.0, alpha: 1.0)],
			intensityFactor: 0.90,
			noiseFactor: 0.04,
			isVibrant: false,
			appearance: "light"
		)
		let darkIndigoTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.24, green: 0.28, blue: 0.52, alpha: 1.0)],
			intensityFactor: 0.90,
			noiseFactor: 0.04,
			isVibrant: true,
			appearance: "dark"
		)
		let sampleSuggestions = (0..<5).map { idx in
			CommandBarSuggestion(title: "Suggestion \(idx + 1)", detail: "example\(idx).com", kind: .web)
		}

		func verifyGlassSurface(
			_ surface: ArcPopoverGlassSurfaceView,
			expectedDark: Bool,
			label: String
		) {
			let expectedAppearanceName: NSAppearance.Name = expectedDark ? .darkAqua : .aqua
			precondition(
				surface.resolvedIsDark == expectedDark,
				"\(label) must resolve system appearance isDark=\(expectedDark), got \(surface.resolvedIsDark)"
			)
			precondition(
				surface.glassView.material == .popover,
				"\(label) NSVisualEffectView material must be .popover"
			)
			precondition(
				surface.glassView.blendingMode == .withinWindow,
				"\(label) NSVisualEffectView blendingMode must be .withinWindow"
			)
			precondition(
				surface.glassView.state == .active,
				"\(label) NSVisualEffectView state must be .active"
			)
			precondition(
				!surface.glassView.isEmphasized,
				"\(label) NSVisualEffectView isEmphasized must be false"
			)
			precondition(
				surface.glassView.appearance?.name == expectedAppearanceName,
				"\(label) glassView appearance must match macOS system appearance \(expectedAppearanceName.rawValue)"
			)

			let washCG = surface.washView.layer?.backgroundColor ?? NSColor.clear.cgColor
			let wash = BrowserAppearance.resolveSRGB(
				NSColor(cgColor: washCG) ?? .clear,
				appearance: NSAppearance(named: expectedAppearanceName)
			)
			let expectedChannel: CGFloat = expectedDark ? 0.065 : 1.0
			precondition(
				abs(wash.redComponent - expectedChannel) < 0.008
					&& abs(wash.greenComponent - expectedChannel) < 0.008
					&& abs(wash.blueComponent - expectedChannel) < 0.008
					&& abs(wash.alphaComponent - 0.70) < 0.01,
				"\(label) wash must be neutral \(expectedDark ? "#111111" : "#FFFFFF") @ 0.70 with zero Space tint (got rgba=\(wash.redComponent),\(wash.greenComponent),\(wash.blueComponent),\(wash.alphaComponent))"
			)
			precondition(
				abs(wash.redComponent - wash.greenComponent) < 0.002
					&& abs(wash.greenComponent - wash.blueComponent) < 0.002,
				"\(label) wash must contain zero chromatic Space tint"
			)

			let scale = max(1.0, arcWindow.backingScaleFactor)
			let expectedOuterBW = 1.0 / scale
			let outerLayer = surface.outerBorderView.layer!
			let innerLayer = surface.innerBorderView.layer!
			precondition(
				abs(outerLayer.borderWidth - expectedOuterBW) < 0.01
					&& abs(outerLayer.cornerRadius - 12.0) < 0.01
					&& outerLayer.cornerCurve == .continuous,
				"\(label) outer rim must be 1px (1/scale=\(expectedOuterBW)) with continuous 12pt radius"
			)
			let outerColor = BrowserAppearance.resolveSRGB(
				NSColor(cgColor: outerLayer.borderColor ?? NSColor.clear.cgColor) ?? .clear
			)
			let expectedOuterAlpha: CGFloat = expectedDark ? 0.90 : 0.34
			precondition(
				outerColor.redComponent < 0.02
					&& outerColor.greenComponent < 0.02
					&& outerColor.blueComponent < 0.02
					&& abs(outerColor.alphaComponent - expectedOuterAlpha) < 0.02,
				"\(label) outer rim must be black @ \(expectedOuterAlpha) (got rgba=\(outerColor.redComponent),\(outerColor.greenComponent),\(outerColor.blueComponent),\(outerColor.alphaComponent))"
			)
			precondition(
				surface.outerBorderView.hitTest(NSPoint(x: 4, y: 4)) == nil
					&& surface.innerBorderView.hitTest(NSPoint(x: 4, y: 4)) == nil,
				"\(label) dual-layer rim overlays must never intercept pointer hit testing"
			)

			if expectedDark {
				precondition(
					!surface.innerBorderView.isHidden
						&& abs(innerLayer.borderWidth - 1.0) < 0.01
						&& abs(innerLayer.cornerRadius - (12.0 - expectedOuterBW)) < 0.02,
					"\(label) dark inner rim must be visible 1.0pt inset by outerBorderWidth"
				)
				let innerColor = BrowserAppearance.resolveSRGB(
					NSColor(cgColor: innerLayer.borderColor ?? NSColor.clear.cgColor) ?? .clear
				)
				precondition(
					innerColor.redComponent > 0.98
						&& innerColor.greenComponent > 0.98
						&& innerColor.blueComponent > 0.98
						&& abs(innerColor.alphaComponent - 0.23) < 0.02,
					"\(label) dark inner rim must be white @ 0.23"
				)
			} else {
				precondition(
					surface.innerBorderView.isHidden,
					"\(label) light mode inner rim must be hidden"
				)
			}

			let shadowLayer = surface.layer!
			precondition(
				abs(shadowLayer.shadowOpacity - 0.50) < 0.02
					&& abs(shadowLayer.shadowRadius - 48.0) < 0.5
					&& abs(shadowLayer.shadowOffset.width) < 0.01
					&& abs(shadowLayer.shadowOffset.height - (-24.0)) < 0.5,
				"\(label) shadow must match Arc PopoverBackgroundView (opacity=0.50, radius=48, offset=(0,-24))"
			)
		}

		// Case 1: Dark macOS System Appearance + Light sage Space (appearance == "light").
		// Both Inline URL Bar and Command Bar MUST render Dark frosted glass with sage selection pills.
		arcWindow.appearance = NSAppearance(named: .darkAqua)
		layout.applyTheme(lightSageTheme, animated: false)

		let anchor = NSRect(x: 13, y: 612, width: 240, height: 36)
		layout.inlineURLBar.show(
			value: "https://chatgpt.com/g/example-long-url-path",
			theme: lightSageTheme,
			anchorRect: anchor
		)
		driver.flushLayoutAndDisplay()
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.inlineURLBar),
			"Inline URL Bar must open instantaneously with zero CoreAnimation"
		)
		precondition(
			abs(layout.inlineURLBar.panelFrame.height - 40.0) < 0.5,
			"Inline URL Bar with no suggestions must collapse to 40pt height (got \(layout.inlineURLBar.panelFrame.height))"
		)

		layout.inlineURLBar.updateSuggestions(sampleSuggestions, selectedIndex: 0)
		driver.flushLayoutAndDisplay()
		verifyGlassSurface(layout.inlineURLBar.glassSurface, expectedDark: true, label: "InlineURLBar(DarkOS+LightSage)")
		// Updated from legacy fixed 720pt width to Arc's dynamic text-hugging Inline URL Bar width
		// (clamped between max(anchorWidth, 250) and preferredWidth 720pt).
		let mediumURLWidth = layout.inlineURLBar.panelFrame.width
		precondition(
			mediumURLWidth > max(anchor.width, SidebarInlineURLBarView.minimumPanelWidth)
				&& mediumURLWidth < SidebarInlineURLBarView.preferredWidth
				&& abs(layout.inlineURLBar.panelFrame.height - 308.0) < 0.5,
			"Inline URL Bar medium URL + 5 rows must hug text width within (min, 720) and measure 308pt tall (got \(layout.inlineURLBar.panelFrame.size))"
		)
		let longURL = "https://example.com/" + String(repeating: "very-long-url-path-segment/", count: 6)
		let clampedLongWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: longURL,
			anchorRect: anchor,
			containerWidth: layout.bounds.width
		)
		precondition(
			abs(clampedLongWidth - SidebarInlineURLBarView.preferredWidth) < 0.5,
			"Inline URL Bar long URL must clamp cleanly to 720pt max width (got \(clampedLongWidth))"
		)
		let sagePillDark = BrowserAppearance.resolveSRGB(
			SidebarInlineURLBarView.selectionStyle(for: lightSageTheme, isDark: true).rowFill
		)
		precondition(
			sagePillDark.alphaComponent >= 0.99
				&& sagePillDark.greenComponent > sagePillDark.redComponent + 0.015
				&& sagePillDark.greenComponent > sagePillDark.blueComponent + 0.015,
			"Inline URL Bar selected row pill must be opaque Space-tinted sage (got rgba=\(sagePillDark.redComponent),\(sagePillDark.greenComponent),\(sagePillDark.blueComponent),\(sagePillDark.alphaComponent))"
		)
		layout.inlineURLBar.dismiss()
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.inlineURLBar),
			"Inline URL Bar dismiss must have zero exit CoreAnimation"
		)

		layout.commandBar.show(newTab: true, value: "", theme: lightSageTheme)
		layout.commandBar.updateSuggestions(sampleSuggestions, selectedIndex: 0)
		driver.flushLayoutAndDisplay()
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.commandBar),
			"Command Bar must open instantaneously with zero CoreAnimation"
		)
		verifyGlassSurface(layout.commandBar.glassSurface, expectedDark: true, label: "CommandBar(DarkOS+LightSage)")
		precondition(
			abs(layout.commandBar.panelFrame.width - 720.0) < 0.5,
			"Command Bar max width must match Arc 720pt (got \(layout.commandBar.panelFrame.width))"
		)
		let cmdSagePillDark = BrowserAppearance.resolveSRGB(layout.commandBar.model.selectionFillColor)
		precondition(
			cmdSagePillDark.alphaComponent >= 0.99
				&& cmdSagePillDark.greenComponent > cmdSagePillDark.redComponent + 0.015
				&& cmdSagePillDark.greenComponent > cmdSagePillDark.blueComponent + 0.015,
			"Command Bar selected row pill must be opaque Space-tinted sage"
		)
		layout.commandBar.dismiss()
		precondition(
			!RealWindowTestDriver.hasAnyActiveAnimation(in: layout.commandBar),
			"Command Bar dismiss must have zero exit CoreAnimation"
		)

		// Case 2: Light macOS System Appearance + Dark indigo Space (appearance == "dark").
		// Both Inline URL Bar and Command Bar MUST render Light frosted glass with indigo selection pills.
		arcWindow.appearance = NSAppearance(named: .aqua)
		layout.applyTheme(darkIndigoTheme, animated: false)

		layout.inlineURLBar.show(
			value: "https://example.com/article",
			theme: darkIndigoTheme,
			anchorRect: anchor
		)
		layout.inlineURLBar.updateSuggestions(sampleSuggestions, selectedIndex: 0)
		driver.flushLayoutAndDisplay()
		verifyGlassSurface(layout.inlineURLBar.glassSurface, expectedDark: false, label: "InlineURLBar(LightOS+DarkIndigo)")
		let indigoPillLight = BrowserAppearance.resolveSRGB(
			SidebarInlineURLBarView.selectionStyle(for: darkIndigoTheme, isDark: false).rowFill
		)
		precondition(
			indigoPillLight.alphaComponent >= 0.99
				&& indigoPillLight.blueComponent > indigoPillLight.redComponent + 0.04
				&& indigoPillLight.blueComponent > indigoPillLight.greenComponent + 0.03,
			"Light-mode Inline URL Bar selected row pill must carry opaque Space indigo accent"
		)
		layout.inlineURLBar.dismiss()

		layout.commandBar.show(newTab: true, value: "", theme: darkIndigoTheme)
		layout.commandBar.updateSuggestions(sampleSuggestions, selectedIndex: 0)
		driver.flushLayoutAndDisplay()
		verifyGlassSurface(layout.commandBar.glassSurface, expectedDark: false, label: "CommandBar(LightOS+DarkIndigo)")
		let cmdIndigoPillLight = BrowserAppearance.resolveSRGB(layout.commandBar.model.selectionFillColor)
		precondition(
			cmdIndigoPillLight.alphaComponent >= 0.99
				&& cmdIndigoPillLight.blueComponent > cmdIndigoPillLight.redComponent + 0.04
				&& cmdIndigoPillLight.blueComponent > cmdIndigoPillLight.greenComponent + 0.03,
			"Light-mode Command Bar selected row pill must carry opaque Space indigo accent"
		)
		layout.commandBar.dismiss()
	}

	// MARK: - Invariant 17: Trackpad Swipe Zero Vertical Offset & Band Isolation

	static func testInvariant17_TrackpadSwipeZeroVerticalOffsetAndBandIsolation() {
		let previousReduceMotion = ArcMotion.reduceMotionOverride
		ArcMotion.reduceMotionOverride = false
		defer { ArcMotion.reduceMotionOverride = previousReduceMotion }

		let sidebarSize = NSSize(width: 260, height: 620)
		let driver = RealWindowTestDriver(size: sidebarSize)
		defer { driver.teardown() }
		driver.window.appearance = NSAppearance(named: .darkAqua)

		let host = NSView(frame: NSRect(origin: .zero, size: sidebarSize))
		host.wantsLayer = true
		host.layer?.backgroundColor = NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1.0).cgColor

		let sidebar = SidebarContainerView(frame: host.bounds)
		sidebar.allowsOffscreenSwipeAnimationForTesting = true
		let spy = RealUISidebarActionSpy()
		sidebar.actionDelegate = spy
		host.addSubview(sidebar)
		driver.mount(host)

		let profileA = ProfileRecord(id: UUID(), engineKey: "main", name: "Personal")
		let profileB = ProfileRecord(id: UUID(), engineKey: "work", name: "Work")
		let spaceDev = SpaceRecord(id: UUID(), profileID: profileA.id, name: "Dev", iconName: "terminal", theme: .default, sortOrder: 0)
		let spaceNotes = SpaceRecord(id: UUID(), profileID: profileA.id, name: "Notes", iconName: "book", theme: .default, sortOrder: 1)
		let spaceWork = SpaceRecord(id: UUID(), profileID: profileB.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 2)

		let spaceItems = [
			SidebarSpaceItem(id: spaceDev.id, profileID: profileA.id, profileName: profileA.name, name: spaceDev.name, iconName: spaceDev.iconName, theme: spaceDev.theme, isActive: true),
			SidebarSpaceItem(id: spaceNotes.id, profileID: profileA.id, profileName: profileA.name, name: spaceNotes.name, iconName: spaceNotes.iconName, theme: spaceNotes.theme, isActive: false),
			SidebarSpaceItem(id: spaceWork.id, profileID: profileB.id, profileName: profileB.name, name: spaceWork.name, iconName: spaceWork.iconName, theme: spaceWork.theme, isActive: false)
		]

		func makeFavIcon(color: NSColor) -> NSImage {
			NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
				color.setFill()
				NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
				return true
			}
		}

		let favColorsA: [NSColor] = [.systemBlue, .systemGreen, .systemPurple, .systemOrange, .systemRed, .systemTeal]
		let favoritesA: [SidebarFavoriteItem] = favColorsA.enumerated().map { idx, col in
			SidebarFavoriteItem(
				id: UUID(),
				title: "FavA\(idx + 1)",
				urlString: "https://fava\(idx + 1).example/",
				favicon: makeFavIcon(color: col),
				isLive: idx == 0
			)
		}
		let favColorsB: [NSColor] = [.systemYellow, .systemPink, .systemIndigo]
		let favoritesB: [SidebarFavoriteItem] = favColorsB.enumerated().map { idx, col in
			SidebarFavoriteItem(
				id: UUID(),
				title: "FavB\(idx + 1)",
				urlString: "https://favb\(idx + 1).example/",
				favicon: makeFavIcon(color: col),
				isLive: false
			)
		}

		let devFolder1 = SidebarTreeNode(id: UUID(), kind: .folder, title: "Utils", isCollapsed: true, depth: 0, section: .pinned)
		let devFolder2 = SidebarTreeNode(id: UUID(), kind: .folder, title: "VPS", isCollapsed: true, depth: 0, section: .pinned)
		let devPinnedTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "project-cvsa/cvsa: Unified Platform",
			urlString: "https://github.com/project-cvsa/cvsa", favicon: makeFavIcon(color: .white), isLive: true, depth: 0, section: .pinned
		)
		let devTodayTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Release Checklist",
			urlString: "https://linear.app/riarc", favicon: makeFavIcon(color: .systemCyan), isLive: true, depth: 0, section: .today
		)
		let extraDevTodayTabs: [SidebarTreeNode] = (1...12).map { idx in
			SidebarTreeNode(
				id: UUID(), kind: .tab, title: "Active Sprint Tab \(idx)",
				urlString: "https://dev.example/tab/\(idx)", favicon: makeFavIcon(color: .systemIndigo), isLive: false, depth: 0, section: .today
			)
		}

		let notesPinnedTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Architecture Notes",
			urlString: "https://notes.example/arch", favicon: makeFavIcon(color: .systemMint), isLive: false, depth: 0, section: .pinned
		)
		let notesTodayTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Daily Journal",
			urlString: "https://notes.example/journal", favicon: makeFavIcon(color: .systemYellow), isLive: false, depth: 0, section: .today
		)

		let workPinnedTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Q4 Roadmap",
			urlString: "https://work.example/roadmap", favicon: makeFavIcon(color: .systemOrange), isLive: false, depth: 0, section: .pinned
		)
		let workTodayTab = SidebarTreeNode(
			id: UUID(), kind: .tab, title: "Incident Dashboard",
			urlString: "https://work.example/dash", favicon: makeFavIcon(color: .systemRed), isLive: false, depth: 0, section: .today
		)

		func makeWorkspaceItem(
			id: UUID,
			profileID: UUID,
			spaceID: UUID?,
			section: SidebarSection,
			kind: SidebarItemKind,
			title: String,
			url: String?,
			sortOrder: Int
		) -> SidebarItemRecord {
			SidebarItemRecord(
				id: id,
				profileID: profileID,
				spaceID: spaceID,
				parentFolderID: nil,
				section: section,
				kind: kind,
				title: title,
				anchorURL: url,
				currentURL: url,
				sortOrder: sortOrder
			)
		}

		var allWorkspaceItems: [SidebarItemRecord] = []
		for (idx, fav) in favoritesA.enumerated() {
			allWorkspaceItems.append(makeWorkspaceItem(id: fav.id, profileID: profileA.id, spaceID: nil, section: .favorite, kind: .tab, title: fav.title, url: fav.urlString, sortOrder: idx))
		}
		for (idx, fav) in favoritesB.enumerated() {
			allWorkspaceItems.append(makeWorkspaceItem(id: fav.id, profileID: profileB.id, spaceID: nil, section: .favorite, kind: .tab, title: fav.title, url: fav.urlString, sortOrder: idx))
		}
		allWorkspaceItems.append(makeWorkspaceItem(id: devFolder1.id, profileID: profileA.id, spaceID: spaceDev.id, section: .pinned, kind: .folder, title: devFolder1.title, url: nil, sortOrder: 0))
		allWorkspaceItems.append(makeWorkspaceItem(id: devFolder2.id, profileID: profileA.id, spaceID: spaceDev.id, section: .pinned, kind: .folder, title: devFolder2.title, url: nil, sortOrder: 1))
		allWorkspaceItems.append(makeWorkspaceItem(id: devPinnedTab.id, profileID: profileA.id, spaceID: spaceDev.id, section: .pinned, kind: .tab, title: devPinnedTab.title, url: devPinnedTab.urlString, sortOrder: 2))
		allWorkspaceItems.append(makeWorkspaceItem(id: devTodayTab.id, profileID: profileA.id, spaceID: spaceDev.id, section: .today, kind: .tab, title: devTodayTab.title, url: devTodayTab.urlString, sortOrder: 0))
		for (idx, tab) in extraDevTodayTabs.enumerated() {
			allWorkspaceItems.append(makeWorkspaceItem(id: tab.id, profileID: profileA.id, spaceID: spaceDev.id, section: .today, kind: .tab, title: tab.title, url: tab.urlString, sortOrder: idx + 1))
		}
		allWorkspaceItems.append(makeWorkspaceItem(id: notesPinnedTab.id, profileID: profileA.id, spaceID: spaceNotes.id, section: .pinned, kind: .tab, title: notesPinnedTab.title, url: notesPinnedTab.urlString, sortOrder: 0))
		allWorkspaceItems.append(makeWorkspaceItem(id: notesTodayTab.id, profileID: profileA.id, spaceID: spaceNotes.id, section: .today, kind: .tab, title: notesTodayTab.title, url: notesTodayTab.urlString, sortOrder: 0))
		allWorkspaceItems.append(makeWorkspaceItem(id: workPinnedTab.id, profileID: profileB.id, spaceID: spaceWork.id, section: .pinned, kind: .tab, title: workPinnedTab.title, url: workPinnedTab.urlString, sortOrder: 0))
		allWorkspaceItems.append(makeWorkspaceItem(id: workTodayTab.id, profileID: profileB.id, spaceID: spaceWork.id, section: .today, kind: .tab, title: workTodayTab.title, url: workTodayTab.urlString, sortOrder: 0))

		func snapshotForSpace(_ active: SpaceRecord) -> SidebarSnapshot {
			let isProfileB = active.profileID == profileB.id
			let activeProfile = isProfileB ? profileB : profileA
			let favs = isProfileB ? favoritesB : favoritesA
			let pinned: [SidebarTreeNode]
			let today: [SidebarTreeNode]
			if active.id == spaceDev.id {
				pinned = [devFolder1, devFolder2, devPinnedTab]
				today = [devTodayTab] + extraDevTodayTabs
			} else if active.id == spaceNotes.id {
				pinned = [notesPinnedTab]
				today = [notesTodayTab]
			} else {
				pinned = [workPinnedTab]
				today = [workTodayTab]
			}
			let updatedSpaces = spaceItems.map { item in
				SidebarSpaceItem(
					id: item.id,
					profileID: item.profileID,
					profileName: item.profileName,
					name: item.name,
					iconName: item.iconName,
					theme: item.theme,
					isActive: item.id == active.id
				)
			}
			return SidebarSnapshot(
				activeItemID: pinned.first?.id,
				hasActiveLiveTab: true,
				activeSpace: active,
				activeProfile: activeProfile,
				spaces: updatedSpaces,
				profiles: [profileA, profileB],
				activeSpaceID: active.id,
				activeTheme: active.theme,
				favorites: favs,
				pinnedNodes: pinned,
				todayNodes: today,
				workspaceItems: allWorkspaceItems,
				locationURL: "https://github.com/project-cvsa/cvsa",
				animated: false
			)
		}

		spy.onSelectSpace = { [weak sidebar] targetID in
			guard let sidebar else { return }
			let targetRecord: SpaceRecord = (targetID == spaceDev.id)
				? spaceDev
				: (targetID == spaceNotes.id ? spaceNotes : spaceWork)
			sidebar.update(snapshotForSpace(targetRecord))
		}

		sidebar.update(snapshotForSpace(spaceDev))
		driver.flushLayoutAndDisplay()
		precondition(
			waitUntil {
				guard let grid = RealWindowTestDriver.findSubview(ofType: FavoritesCollectionView.self, in: sidebar),
				      let outline = RealWindowTestDriver.findSubview(ofType: SidebarOutlineView.self, in: sidebar) else {
					return false
				}
				return grid.tileViewsByID.count == 6 && outline.numberOfRows >= 4
			},
			"SidebarContainerView must mount 6 Favorites and Space tabs before swipe invariant check"
		)
		driver.flushLayoutAndDisplay()

		let height = sidebar.bounds.height
		let width = sidebar.bounds.width
		let favHeightA = FavoritesCollectionView.preferredHeight(for: sidebar.model, totalWidth: width)
		precondition(favHeightA > 80, "Profile A with 6 favorites must have non-zero 2-row favorites height (got \(favHeightA))")

		// Stationary geometry rects in SidebarContainerView's non-flipped coordinates (y=0 at bottom).
		// Inset seam-touching edges by 0.5pt (1px at 2x) because pixelDiffFraction samples inclusive maxY.
		let topToolbarRect = NSRect(x: 0, y: height - SidebarHeaderView.urlBarTopOffset + 0.5, width: width, height: SidebarHeaderView.urlBarTopOffset - 0.5)
		let urlBarRect = NSRect(x: 0, y: height - SidebarHeaderView.height + 0.5, width: width, height: SidebarHeaderView.height - SidebarHeaderView.urlBarTopOffset - 0.5)
		let favoritesRectA = NSRect(x: 0, y: height - SidebarHeaderView.height - favHeightA + 0.5, width: width, height: favHeightA - FavoritesCollectionView.bottomPadding - 0.5)
		let spaceBarRect = NSRect(x: 0, y: 0, width: width, height: SpaceBarView.height - 0.5)

		var timestamp: TimeInterval = 500.0
		func sendSwipe(deltaX: CGFloat, deltaY: CGFloat = 0, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase = []) {
			timestamp += 0.016
			let event = driver.makeScrollWheelEvent(
				deltaX: deltaX,
				deltaY: deltaY,
				phase: phase,
				momentumPhase: momentumPhase,
				timestamp: timestamp
			)
			sidebar.scrollWheel(with: event)
			CATransaction.flush()
		}

		func captureSidebarFrame() -> NSBitmapImageRep {
			CATransaction.flush()
			return RealWindowTestDriver.captureAnimatedLayerBitmap(of: host, at: 0, scale: 2.0)
		}

		func assertStationaryChrome(
			baseline: NSBitmapImageRep,
			current: NSBitmapImageRep,
			favoritesMustStayStationary: Bool,
			label: String
		) {
			let toolbarDiff = RealWindowTestDriver.pixelDiffFraction(
				between: baseline, and: current, rectInView: topToolbarRect,
				viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.01, step: 1
			)
			let urlDiff = RealWindowTestDriver.pixelDiffFraction(
				between: baseline, and: current, rectInView: urlBarRect,
				viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.01, step: 1
			)
			let spaceBarDiff = RealWindowTestDriver.pixelDiffFraction(
				between: baseline, and: current, rectInView: spaceBarRect,
				viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.01, step: 1
			)
			precondition(toolbarDiff == 0, "\(label): top toolbar pixels shifted (diff=\(toolbarDiff))")
			precondition(urlDiff == 0, "\(label): URL bar pixels shifted (diff=\(urlDiff))")
			precondition(spaceBarDiff == 0, "\(label): bottom Space Bar pixels shifted (diff=\(spaceBarDiff))")

			let favDiff = RealWindowTestDriver.pixelDiffFraction(
				between: baseline, and: current, rectInView: favoritesRectA,
				viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.01, step: 1
			)
			if favoritesMustStayStationary {
				precondition(favDiff == 0, "\(label): Favorites pixels must remain 100% stationary (diff=\(favDiff))")
			} else {
				precondition(favDiff > 0.05, "\(label): Favorites pixels must slide horizontally on cross-profile swipe (diff=\(favDiff))")
			}
		}

		// =========================================================================
		// Part 1: Intra-profile swipe (Dev -> Notes, both Profile A) + rubber-band
		// =========================================================================
		let intraBaseline = captureSidebarFrame()
		let expectedIntraBand = sidebar.expectedSwipeViewportBandRect(includingFavorites: false)
		let expectedCrossBand = sidebar.expectedSwipeViewportBandRect(includingFavorites: true)
		precondition(
			abs((height - expectedIntraBand.maxY) - (SidebarHeaderView.height + favHeightA)) <= 0.5,
			"Intra-profile band top must align exactly below SidebarHeader + Favorites"
		)
		precondition(
			abs((height - expectedCrossBand.maxY) - SidebarHeaderView.height) <= 0.5,
			"Cross-profile band top must align exactly below SidebarHeader"
		)

		// Begin intra-profile swipe left to dx = -40pt.
		sendSwipe(deltaX: 0, phase: .began)
		sendSwipe(deltaX: -40, phase: .changed)
		precondition(sidebar.isSwipeClipLayerVisible, "Intra-profile swipe must show swipeClipLayer")
		precondition(sidebar.hasSwipeContentMask, "Intra-profile swipe must install swipeContentMaskLayer")
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedIntraBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedIntraBand.height) <= 0.5,
			"Intra-profile swipeClipLayer frame vertical drift: got \(sidebar.swipeClipLayerFrame), expected \(expectedIntraBand)"
		)
		precondition(
			abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-40)) <= 0.5,
			"Intra-profile outgoingLayer frame misaligned at dx=-40: \(sidebar.swipeOutgoingLayerFrame)"
		)
		precondition(
			sidebar.isSwipeIncomingLayerVisible
				&& abs(sidebar.swipeIncomingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (width - 40)) <= 0.5,
			"Intra-profile incomingLayer frame misaligned at dx=-40: \(sidebar.swipeIncomingLayerFrame)"
		)
		let intraDxNeg40 = captureSidebarFrame()
		assertStationaryChrome(baseline: intraBaseline, current: intraDxNeg40, favoritesMustStayStationary: true, label: "Intra(dx=-40)")
		let intraBandDiff40 = RealWindowTestDriver.pixelDiffFraction(
			between: intraBaseline, and: intraDxNeg40, rectInView: expectedIntraBand.insetBy(dx: 0, dy: 2),
			viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.02, step: 2
		)
		precondition(intraBandDiff40 > 0.02, "Intra-profile swipe band must visually translate at dx=-40 (diff=\(intraBandDiff40))")

		// Continue swipe to dx = -120pt.
		sendSwipe(deltaX: -80, phase: .changed)
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedIntraBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-120)) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (width - 120)) <= 0.5,
			"Intra-profile layers misaligned at dx=-120: clip=\(sidebar.swipeClipLayerFrame) out=\(sidebar.swipeOutgoingLayerFrame) in=\(sidebar.swipeIncomingLayerFrame)"
		)
		let intraDxNeg120 = captureSidebarFrame()
		assertStationaryChrome(baseline: intraBaseline, current: intraDxNeg120, favoritesMustStayStationary: true, label: "Intra(dx=-120)")

		// Reverse mid-gesture to +40pt (rubber-band at first Space `Dev`: no previous Space).
		sendSwipe(deltaX: 160, phase: .changed)
		let expectedRubberBand = SidebarSpaceSlideViewport.rubberBandOffset(for: 40, dimension: width)
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedIntraBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - expectedRubberBand) <= 0.5
				&& !sidebar.isSwipeIncomingLayerVisible,
			"First-Space rubber-band (+40pt) must keep Favorites excluded and zero vertical drift: clip=\(sidebar.swipeClipLayerFrame) out=\(sidebar.swipeOutgoingLayerFrame)"
		)
		let intraRubberBand = captureSidebarFrame()
		assertStationaryChrome(baseline: intraBaseline, current: intraRubberBand, favoritesMustStayStationary: true, label: "Intra(rubber-band +40)")

		// Return to exact 0pt while swipeClipLayer is still mounted to verify 0pt vertical/horizontal jump
		// between captured outgoingLayer and live resting content, then release near +-0.5pt (.consumedIdle).
		sendSwipe(deltaX: -40, phase: .changed)
		precondition(
			abs(sidebar.swipeOutgoingLayerFrame.minX) <= 0.5 && abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5,
			"At dx=0 before release, outgoingLayer must align at (0,0) (got \(sidebar.swipeOutgoingLayerFrame))"
		)
		let intraAtZeroWhileSwiping = captureSidebarFrame()
		let bandDiffAtZero = RealWindowTestDriver.pixelDiffFraction(
			between: intraBaseline, and: intraAtZeroWhileSwiping, rectInView: expectedIntraBand.insetBy(dx: 0, dy: 2),
			viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.04, step: 1
		)
		precondition(
			bandDiffAtZero < 0.01,
			"Captured outgoingLayer at dx=0 must align pixel-for-pixel with live resting band (diff=\(bandDiffAtZero))"
		)

		sendSwipe(deltaX: 0, phase: .ended)
		precondition(!sidebar.isSwipeClipLayerVisible, "Cancel near 0pt must hide swipeClipLayer")
		precondition(!sidebar.isSwipeIncomingLayerVisible, "Cancel near 0pt must hide swipeIncomingLayer")
		precondition(!sidebar.hasSwipeContentMask, "Cancel near 0pt must remove swipeContentMaskLayer")

		let afterCancelFrame = captureSidebarFrame()
		let fullDiffAfterCancel = RealWindowTestDriver.pixelDiffFraction(
			between: intraBaseline, and: afterCancelFrame, rectInView: sidebar.bounds,
			viewBounds: sidebar.bounds, isFlipped: false, channelThreshold: 0.01, step: 1
		)
		precondition(
			fullDiffAfterCancel == 0,
			"Resting sidebar pixels after cancel must match pre-swipe identically (diff=\(fullDiffAfterCancel))"
		)

		// Commit intra-profile swipe from Dev -> Notes and verify cleanup & Space selection.
		sendSwipe(deltaX: 0, phase: .began)
		sendSwipe(deltaX: -120, phase: .changed)
		sendSwipe(deltaX: 0, phase: .ended)
		precondition(spy.selectedSpaceIDs.last == spaceNotes.id, "Committing left swipe from Dev must select Notes")
		precondition(
			waitUntil(maxDuration: 0.65, step: 0.01) { !sidebar.isSwipeClipLayerVisible && !sidebar.hasSwipeContentMask },
			"Committed intra-profile swipe animation must settle and remove all swipe layers/masks"
		)
		driver.flushLayoutAndDisplay()

		// =========================================================================
		// Part 2: Cross-profile swipe (Notes [Profile A] -> Work [Profile B])
		//         AND mid-gesture reversal back to Dev [Profile A] (+40pt)
		// =========================================================================
		timestamp += 0.25
		let crossBaseline = captureSidebarFrame()

		// Swipe left toward Work (Profile B): cross-profile -> Favorites MUST slide with Space body,
		// while Top Toolbar, URL Bar, and Bottom Space Bar stay 100% stationary!
		sendSwipe(deltaX: 0, phase: .began)
		sendSwipe(deltaX: -40, phase: .changed)
		precondition(sidebar.isSwipeClipLayerVisible && sidebar.hasSwipeContentMask, "Cross-profile swipe must activate swipe layers")
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedCrossBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedCrossBand.height) <= 0.5,
			"Cross-profile swipeClipLayer frame vertical drift: got \(sidebar.swipeClipLayerFrame), expected \(expectedCrossBand)"
		)
		precondition(
			abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.height - expectedCrossBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-40)) <= 0.5,
			"Cross-profile outgoingLayer frame misaligned at dx=-40: \(sidebar.swipeOutgoingLayerFrame)"
		)
		precondition(
			sidebar.isSwipeIncomingLayerVisible
				&& abs(sidebar.swipeIncomingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.height - expectedCrossBand.height) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (width - 40)) <= 0.5,
			"Cross-profile incomingLayer frame misaligned at dx=-40: \(sidebar.swipeIncomingLayerFrame)"
		)
		let crossDxNeg40 = captureSidebarFrame()
		assertStationaryChrome(baseline: crossBaseline, current: crossDxNeg40, favoritesMustStayStationary: false, label: "Cross(dx=-40)")

		// Continue cross-profile swipe to dx = -120pt.
		sendSwipe(deltaX: -80, phase: .changed)
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedCrossBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedCrossBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-120)) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (width - 120)) <= 0.5,
			"Cross-profile layers misaligned at dx=-120: clip=\(sidebar.swipeClipLayerFrame) out=\(sidebar.swipeOutgoingLayerFrame) in=\(sidebar.swipeIncomingLayerFrame)"
		)
		let crossDxNeg120 = captureSidebarFrame()
		assertStationaryChrome(baseline: crossBaseline, current: crossDxNeg120, favoritesMustStayStationary: false, label: "Cross(dx=-120)")

		// Mid-gesture reversal from Cross-profile (dx=-120 -> Work) to Intra-profile (dx=+40 -> Dev):
		// band MUST shrink cleanly to exclude Favorites, unmasking Favorites back to 100% stationary!
		sendSwipe(deltaX: 160, phase: .changed)
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedIntraBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - 40) <= 0.5
				&& sidebar.isSwipeIncomingLayerVisible
				&& abs(sidebar.swipeIncomingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (40 - width)) <= 0.5,
			"Mid-gesture reversal to intra-profile (+40pt) corrupted layer geometry: clip=\(sidebar.swipeClipLayerFrame) out=\(sidebar.swipeOutgoingLayerFrame) in=\(sidebar.swipeIncomingLayerFrame)"
		)
		let reversedIntraPlus40 = captureSidebarFrame()
		assertStationaryChrome(baseline: crossBaseline, current: reversedIntraPlus40, favoritesMustStayStationary: true, label: "Reversed->Intra(dx=+40)")

		// Swipe back left and commit Cross-profile switch (Notes -> Work).
		sendSwipe(deltaX: -160, phase: .changed)
		precondition(
			abs(sidebar.swipeClipLayerFrame.minY - expectedCrossBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedCrossBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-120)) <= 0.5
				&& abs(sidebar.swipeIncomingLayerFrame.minX - (width - 120)) <= 0.5,
			"Re-entering cross-profile swipe must align layers cleanly with zero transform corruption"
		)
		sendSwipe(deltaX: 0, phase: .ended)
		precondition(spy.selectedSpaceIDs.last == spaceWork.id, "Committing cross-profile swipe must select Work")
		precondition(
			waitUntil(maxDuration: 0.65, step: 0.01) { !sidebar.isSwipeClipLayerVisible && !sidebar.hasSwipeContentMask },
			"Committed cross-profile swipe animation must settle and remove all swipe layers/masks"
		)

		// Part 3: Starting a horizontal swipe over ForwardingScrollView (Tab List) forwards cleanly
		// into SidebarContainerView with zero vertical drift and clean cancellation.
		timestamp += 0.25
		sidebar.update(snapshotForSpace(spaceDev))
		driver.flushLayoutAndDisplay()
		guard let scrollView = RealWindowTestDriver.findSubview(ofType: ForwardingScrollView.self, in: sidebar) else {
			preconditionFailure("Expected ForwardingScrollView inside SidebarContainerView")
		}
		let baselineBeforeForward = captureSidebarFrame()
		func sendForwardingSwipe(deltaX: CGFloat, phase: NSEvent.Phase) {
			timestamp += 0.016
			let event = driver.makeScrollWheelEvent(deltaX: deltaX, deltaY: 0, phase: phase, timestamp: timestamp)
			scrollView.scrollWheel(with: event)
			CATransaction.flush()
		}
		sendForwardingSwipe(deltaX: 0, phase: .began)
		sendForwardingSwipe(deltaX: -40, phase: .changed)
		precondition(
			sidebar.isSwipeClipLayerVisible
				&& abs(sidebar.swipeClipLayerFrame.minY - expectedIntraBand.minY) <= 0.5
				&& abs(sidebar.swipeClipLayerFrame.height - expectedIntraBand.height) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minY) <= 0.5
				&& abs(sidebar.swipeOutgoingLayerFrame.minX - (-40)) <= 0.5,
			"ForwardingScrollView horizontal swipe must engage SidebarContainerView swipe band with 0pt vertical drift"
		)
		let forwardedFrame = captureSidebarFrame()
		assertStationaryChrome(baseline: baselineBeforeForward, current: forwardedFrame, favoritesMustStayStationary: true, label: "ForwardingScrollView(dx=-40)")
		sendForwardingSwipe(deltaX: 40, phase: .changed)
		sendForwardingSwipe(deltaX: 0, phase: .ended)
		precondition(!sidebar.isSwipeClipLayerVisible && !sidebar.hasSwipeContentMask, "Cancelled ForwardingScrollView swipe must clean up all swipe layers/masks")
	}
}
