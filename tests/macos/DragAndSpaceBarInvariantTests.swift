import AppKit
import QuartzCore
import SwiftUI

// MARK: - Drag, Space Bar, Plus Popover & Hover Pill Invariant Suite

enum DragAndSpaceBarInvariantTests {
	static func runAll() {
		testSplitRowAfterEvaluationAndSessionMove()
		testPlusMenuNarrowWidthNoClipAndExactCaretAlignment()
		testSingleTabSplitEvaluationPreservesLeftAndRightSlotIndex()
		testEmptyFavoritesTopEdgeRevealPersistsWhilePointerStaysInBand()
		testDragMouseDownBlockedThroughOpenOverlays()
		testDarkFavoriteDragPreviewInvertsMonochromeFavicon()
		testCrossSpaceStageSplitDropAfterSpringLoad()
		testForwardingScrollViewDoesNotDesyncAfterMonitorSwallowedSwipe()
		testNarrowSpaceBarActiveIconReadableAndNonColliding()
		testTier3SpaceBarDragReservesSlotWithoutDotOverlap()
		testSpaceHoverPillTruncatesLongNamesWithinMaxWidth()
		testHiddenSpaceHeaderDragLandingHasZeroVerticalOvershoot()
	}

	// MARK: - Shared Helpers

	private static func makeSpace(
		id: UUID = UUID(),
		profileID: UUID = UUID(),
		name: String = "Work",
		iconName: String = "arc.terminal",
		theme: SpaceTheme = .default,
		sortOrder: Int = 0
	) -> SpaceRecord {
		SpaceRecord(id: id, profileID: profileID, name: name, iconName: iconName, theme: theme, sortOrder: sortOrder)
	}

	private static func makeSidebarSnapshot(
		profile: ProfileRecord? = nil,
		spaces: [SidebarSpaceItem]? = nil,
		activeSpace: SpaceRecord? = nil,
		favorites: [SidebarFavoriteItem] = [],
		pinned: [SidebarTreeNode] = [],
		today: [SidebarTreeNode] = [],
		workspaceItems: [SidebarItemRecord] = [],
		activeItemID: UUID? = nil,
		canCreateSplit: Bool = true
	) -> SidebarSnapshot {
		let resolvedProfile = profile ?? ProfileRecord(engineKey: "p1", name: "Default", sortOrder: 0)
		let resolvedSpace = activeSpace ?? makeSpace(profileID: resolvedProfile.id)
		let resolvedSpaces = spaces ?? [
			SidebarSpaceItem(
				id: resolvedSpace.id,
				profileID: resolvedProfile.id,
				profileName: resolvedProfile.name,
				name: resolvedSpace.name,
				iconName: resolvedSpace.iconName,
				theme: resolvedSpace.theme,
				isActive: true
			)
		]
		return SidebarSnapshot(
			activeItemID: activeItemID,
			canCreateSplit: canCreateSplit,
			activeSpace: resolvedSpace,
			activeProfile: resolvedProfile,
			spaces: resolvedSpaces,
			profiles: [resolvedProfile],
			activeSpaceID: resolvedSpace.id,
			activeTheme: resolvedSpace.theme,
			favorites: favorites,
			pinnedNodes: pinned,
			todayNodes: today,
			workspaceItems: workspaceItems
		)
	}

	private static func makeMonochromeBlackGlyphImage(size: CGFloat = 32) -> NSImage {
		let img = NSImage(size: NSSize(width: size, height: size))
		img.lockFocus()
		NSColor.clear.setFill()
		NSRect(x: 0, y: 0, width: size, height: size).fill()
		NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1.0).setFill()
		let inset = size * 0.20
		NSBezierPath(ovalIn: NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)).fill()
		img.unlockFocus()
		return img
	}

	private static func findOutlineContainer(in root: NSView) -> SidebarOutlineContainerView? {
		if let match = root as? SidebarOutlineContainerView { return match }
		for sub in root.subviews {
			if let found = findOutlineContainer(in: sub) { return found }
		}
		return nil
	}

	// MARK: - 1. P0-1: Split-row `.after` Evaluation & Commit

	static func testSplitRowAfterEvaluationAndSessionMove() {
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", theme: .default, sortOrder: 0)
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.setActiveSpace(id: space.id)

		let splitLeft = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Split Left", anchorURL: nil, currentURL: "https://left.example/", sortOrder: 0
		)
		let splitRight = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Split Right", anchorURL: nil, currentURL: "https://right.example/", sortOrder: 1
		)
		let mover = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Mover Tab", anchorURL: nil, currentURL: "https://mover.example/", sortOrder: 2
		)
		let trailing = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Trailing Tab", anchorURL: nil, currentURL: "https://trailing.example/", sortOrder: 3
		)
		try! store.insertItem(splitLeft)
		try! store.insertItem(splitRight)
		try! store.insertItem(mover)
		try! store.insertItem(trailing)
		_ = try! store.createSplitGroup(itemIDs: [splitLeft.id, splitRight.id], anchorItemID: splitLeft.id)
		try! store.setActiveItem(spaceID: space.id, itemID: mover.id)

		let host = TestSDKHost()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// Display and commit translation for `.rowAfter(splitLeft.id)` must target the LAST split member.
			let model = SidebarViewModel()
			let groupID = coordinator.state.splitGroup(forItem: splitLeft.id)!.id
			let leftNode = SidebarTreeNode(
				id: splitLeft.id, kind: .tab, title: "Split Left", urlString: splitLeft.currentURL,
				isLive: true, depth: 0, section: .today, splitGroupID: groupID, splitOrder: 0
			)
			let rightNode = SidebarTreeNode(
				id: splitRight.id, kind: .tab, title: "Split Right", urlString: splitRight.currentURL,
				isLive: true, depth: 0, section: .today, splitGroupID: groupID, splitOrder: 1
			)
			model.update(makeSidebarSnapshot(profile: profile, activeSpace: space, today: [leftNode, rightNode]))
			let displayTarget = SidebarDragCoordinator.toSidebarDisplayDropTarget(.rowAfter(splitLeft.id), in: model)
			let commitTarget = SidebarDragCoordinator.toSidebarDropTarget(.rowAfter(splitLeft.id), in: model)
			precondition(
				displayTarget == .after(splitRight.id) && commitTarget == .after(splitRight.id),
				"split-row .rowAfter(firstMember) must resolve to .after(lastMember), got display=\(displayTarget) commit=\(commitTarget)"
			)

			// Move trailing tab AFTER splitLeft (first member of split) -> must land after splitRight, NEVER between split members.
			coordinator.sidebarMoveItem(trailing.id, after: splitLeft.id)
			let afterOrder = coordinator.state.containerSiblings(
				profileID: profile.id, section: .today, spaceID: space.id, parentFolderID: nil
			).map(\.id)
			let idxLeft = afterOrder.firstIndex(of: splitLeft.id)!
			let idxRight = afterOrder.firstIndex(of: splitRight.id)!
			let idxTrailing = afterOrder.firstIndex(of: trailing.id)!
			precondition(
				idxTrailing > idxLeft && idxTrailing > idxRight,
				"sidebarMoveItem(_:after: splitLeft) must insert after entire split group, got order=\(afterOrder)"
			)

			// Move mover BEFORE splitRight (second member of split) -> must land before splitLeft, NEVER between split members.
			coordinator.sidebarMoveItem(mover.id, before: splitRight.id)
			let beforeOrder = coordinator.state.containerSiblings(
				profileID: profile.id, section: .today, spaceID: space.id, parentFolderID: nil
			).map(\.id)
			let bLeft = beforeOrder.firstIndex(of: splitLeft.id)!
			let bRight = beforeOrder.firstIndex(of: splitRight.id)!
			let bMover = beforeOrder.firstIndex(of: mover.id)!
			precondition(
				bMover < bLeft && bMover < bRight,
				"sidebarMoveItem(_:before: splitRight) must insert before entire split group, got order=\(beforeOrder)"
			)
		}
	}

	// MARK: - 2. P0-2 & P1-13: `+` Menu at 160pt Width & Dead-Center Caret Alignment

	static func testPlusMenuNarrowWidthNoClipAndExactCaretAlignment() {
		precondition(
			abs(SidebarPlusActionPopover.caretCenterFromTrailing - 14.0) < 0.01,
			"default caretCenterFromTrailing must be 14pt to match half of 28pt plusButton"
		)
		precondition(
			SidebarPlusActionPopover.resolvedWidth(sidebarWidth: 160) == SidebarPlusActionPopover.preferredWidth,
			"plus popover must preserve full preferredWidth (212pt) at 160pt sidebar width"
		)

		let window = OffscreenRealWindow(size: NSSize(width: 900, height: 640))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
		window.contentView = container
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 160, height: 640))
		container.addSubview(sidebar)
		sidebar.update(makeSidebarSnapshot(canCreateSplit: true))
		sidebar.layoutSubtreeIfNeeded()

		for sidebarWidth in [CGFloat(160), CGFloat(260), CGFloat(420)] {
			sidebar.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: 640)
			sidebar.layoutSubtreeIfNeeded()
			sidebar.spaceBarView.layoutSubviewsAndSlots(animatedSiblings: false)

			sidebar.model.isPlusPopoverPresented = true
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))

			let controller = sidebar.spaceBarView.plusPopoverController
			precondition(controller.isVisible, "plus popover panel must present at width \(sidebarWidth)")
			let cardFrame = controller.activeCardFrameInScreen
			precondition(
				abs(cardFrame.width - SidebarPlusActionPopover.preferredWidth) < 1.0,
				"plus popover card width must stay 212pt at sidebarWidth=\(sidebarWidth), got \(cardFrame.width)"
			)

			let plusInWindow = sidebar.spaceBarView.plusButton.convert(sidebar.spaceBarView.plusButton.bounds, to: nil)
			let plusInScreen = window.convertToScreen(plusInWindow)
			let sidebarInWindow = sidebar.convert(sidebar.bounds, to: nil)
			let sidebarInScreen = window.convertToScreen(sidebarInWindow)

			let caretTipX = cardFrame.maxX - controller.activeCaretCenterFromTrailing
			precondition(
				abs(caretTipX - plusInScreen.midX) < 0.75,
				"caret tip X (\(caretTipX)) must align dead-center with plusButton midX (\(plusInScreen.midX)) at width \(sidebarWidth)"
			)

			if sidebarWidth == 160 {
				precondition(
					cardFrame.minX >= sidebarInScreen.minX + SidebarAppearance.outerHorizontalPadding - 0.5,
					"narrow plus popover must not clip off left edge of sidebar"
				)
				precondition(
					cardFrame.maxX > sidebarInScreen.maxX,
					"at 160pt sidebar width, non-clipped AnchoredPanel plus popover must extend cleanly over Stage"
				)
			} else {
				precondition(
					abs(controller.activeCaretCenterFromTrailing - 14.0) < 0.75,
					"at standard/wide width \(sidebarWidth), caretCenterFromTrailing must be ~14pt, got \(controller.activeCaretCenterFromTrailing)"
				)
			}

			sidebar.model.isPlusPopoverPresented = false
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
			precondition(!controller.isVisible)
		}
	}

	// MARK: - 3. P1-2: Single-Tab Left-22% vs Right-22% Split Evaluation

	static func testSingleTabSplitEvaluationPreservesLeftAndRightSlotIndex() {
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 640))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, depth: 0, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, depth: 0, section: .today)
		sidebar.update(makeSidebarSnapshot(today: [tabA, tabB], activeItemID: tabA.id))
		sidebar.layoutHostedContentIfNeeded()
		window.layoutIfNeeded()

		let outlineContainer = findOutlineContainer(in: sidebar)!
		outlineContainer.syncFromModel(animated: false)
		outlineContainer.layoutSubtreeIfNeeded()

		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: NSRect(x: 10, y: 300, width: 240, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 318),
			currentCursorInScreen: NSPoint(x: -19880, y: -19682)
		)
		precondition(token != nil)

		let snapshot = sidebar.dragCoordinator.activeSnapshot!
		let tabBRow = snapshot.treeDocumentRows.first(where: { $0.itemID == tabB.id })!

		// Left 15% of tabB -> slotIndex == 0.
		let leftTopDown = CGPoint(x: tabBRow.rect.minX + tabBRow.rect.width * 0.15, y: tabBRow.rect.midY)
		let leftWinPt = NSPoint(x: leftTopDown.x, y: sidebar.bounds.height - leftTopDown.y)
		let leftOp = sidebar.dragCoordinator.evaluateInternalDrag(atWindowPoint: leftWinPt, now: 10.0)
		precondition(leftOp == .move)
		precondition(
			sidebar.model.dropTarget == .splitAt(targetID: tabB.id, slotIndex: 0),
			"hovering left 22% of single tab must set dropTarget to .splitAt(tabB, slotIndex: 0), got \(String(describing: sidebar.model.dropTarget))"
		)

		// Right 85% of tabB -> slotIndex == 1 (non-zero).
		let rightTopDown = CGPoint(x: tabBRow.rect.minX + tabBRow.rect.width * 0.85, y: tabBRow.rect.midY)
		let rightWinPt = NSPoint(x: rightTopDown.x, y: sidebar.bounds.height - rightTopDown.y)
		let rightOp = sidebar.dragCoordinator.evaluateInternalDrag(atWindowPoint: rightWinPt, now: 10.5)
		precondition(rightOp == .move)
		precondition(
			sidebar.model.dropTarget == .splitAt(targetID: tabB.id, slotIndex: 1),
			"hovering right 22% of single tab must set dropTarget to .splitAt(tabB, slotIndex: 1), got \(String(describing: sidebar.model.dropTarget))"
		)

		sidebar.dragCoordinator.completeNativeDragSession(committed: false, hideImmediately: true)
	}

	// MARK: - 4. P1-4: Empty Favorites Top-Edge Reveal Persists While Pointer Stays in Band

	static func testEmptyFavoritesTopEdgeRevealPersistsWhilePointerStaysInBand() {
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 640))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, depth: 0, section: .today)
		sidebar.update(makeSidebarSnapshot(favorites: [], today: [tabA], activeItemID: tabA.id))
		sidebar.layoutHostedContentIfNeeded()
		window.layoutIfNeeded()

		let token = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: NSRect(x: 10, y: 300, width: 240, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 318),
			currentCursorInScreen: NSPoint(x: -19880, y: -19682)
		)
		precondition(token != nil)
		precondition(!sidebar.model.shouldShowEmptyFavoritesDropZone)

		// Pointer enters top-edge reveal band (topDown y = 50 <= SidebarHeaderView.height = 81.5).
		let revealWinPt = NSPoint(x: 130, y: sidebar.bounds.height - 50)
		let op1 = sidebar.dragCoordinator.evaluateInternalDrag(atWindowPoint: revealWinPt, now: 20.0)
		precondition(op1 == .move, "top-edge reveal band must evaluate to .move, not []")
		precondition(sidebar.model.shouldShowEmptyFavoritesDropZone, "empty Favorites zone must open on top-edge reveal")
		precondition(sidebar.model.dropTarget == .endOfSection(.favorite, parentFolderID: nil))

		// Keep pointer in reveal band past the 0.18s collapse delay -> must remain open!
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.24))
		let op2 = sidebar.dragCoordinator.evaluateInternalDrag(atWindowPoint: revealWinPt, now: 20.25)
		precondition(op2 == .move)
		precondition(
			sidebar.model.shouldShowEmptyFavoritesDropZone && sidebar.model.isFavoritesZoneRevealed,
			"empty Favorites zone must stay revealed while pointer stays in top-edge reveal band"
		)

		sidebar.dragCoordinator.completeNativeDragSession(committed: false, hideImmediately: true)
	}

	// MARK: - 5. P1-6: `handleDragMouseDown` Blocked Through Open `+` Menu / Hosted Overlays

	static func testDragMouseDownBlockedThroughOpenOverlays() {
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 640))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar

		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, depth: 0, section: .today)
		sidebar.update(makeSidebarSnapshot(today: [tabA], activeItemID: tabA.id))
		sidebar.layoutHostedContentIfNeeded()
		window.layoutIfNeeded()

		let outlineContainer = findOutlineContainer(in: sidebar)!
		outlineContainer.syncFromModel(animated: false)
		outlineContainer.layoutSubtreeIfNeeded()
		let tabRowRect = outlineContainer.outlineView.rect(ofRow: outlineContainer.outlineView.numberOfRows - 1)
		let tabRowCenterInWindow = outlineContainer.outlineView.convert(
			NSPoint(x: tabRowRect.midX, y: tabRowRect.midY),
			to: nil
		)

		func makeMouseDown(at point: NSPoint) -> NSEvent {
			NSEvent.mouseEvent(
				with: .leftMouseDown,
				location: point,
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: 1,
				clickCount: 1,
				pressure: 1
			)!
		}

		// With `+` popover open, mouseDown on sidebar must NOT arm pendingDrag.
		sidebar.model.isPlusPopoverPresented = true
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
		sidebar.dragCoordinator.handleDragMouseDown(makeMouseDown(at: tabRowCenterInWindow))
		precondition(
			!sidebar.dragCoordinator.hasPendingNativeDrag,
			"handleDragMouseDown must ignore drags while + menu popover is open"
		)

		// Closing `+` popover restores normal drag initiation.
		sidebar.model.isPlusPopoverPresented = false
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
		sidebar.dragCoordinator.handleDragMouseDown(makeMouseDown(at: tabRowCenterInWindow))
		precondition(
			sidebar.dragCoordinator.hasPendingNativeDrag,
			"handleDragMouseDown must arm drag normally once overlays are closed"
		)
	}

	// MARK: - 6. P1-7: Dark Favorite DragPreviewCardLayer Monochrome Inversion

	static func testDarkFavoriteDragPreviewInvertsMonochromeFavicon() {
		FavoriteFaviconColorAnalyzer.clearCache()
		let blackGlyph = makeMonochromeBlackGlyphImage(size: 32)
		precondition(
			FavoriteFaviconColorAnalyzer.monochromeTone(for: blackGlyph) == .dark,
			"fixture black glyph must classify as .dark monochrome"
		)

		func averageOpaqueGlyphLuminance(isDark: Bool) -> Double {
			let card = DragPreviewCardLayer()
			let descriptor = DragPreviewItemDescriptor(
				favicon: blackGlyph,
				iconName: nil,
				title: "GitHub",
				isFolder: false,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: true,
				activeTheme: .default,
				isDark: isDark
			)
			let metrics = SidebarDragPreviewMetrics(width: 72, height: 48, cornerRadius: 12)
			let surface = DragPreviewOverlay.resolvedSurfaceAppearance(
				style: .favoriteTile,
				scaleContext: .standard,
				isLifted: true,
				isLanding: false,
				landingChrome: .floatingCard,
				theme: .default,
				isDark: isDark
			)
			card.applyFrame(
				centerInOverlay: CGPoint(x: 40, y: 30),
				box: metrics,
				style: .favoriteTile,
				scale: 1.0,
				opacity: 1.0,
				titleOpacity: 0.0,
				landingDepth: 0,
				usesRestingInactiveInk: false,
				surface: surface,
				descriptor: descriptor,
				backingScale: 2.0
			)
			// Find icon sublayer inside contentMaskLayer.
			let maskLayer = card.sublayers!.first!
			let iconLayer = maskLayer.sublayers!.first!
			let cgImage = iconLayer.contents as! CGImage
			let w = cgImage.width
			let h = cgImage.height
			var pixels = [UInt8](repeating: 0, count: w * h * 4)
			let cs = CGColorSpace(name: CGColorSpace.sRGB)!
			let ctx = CGContext(
				data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
				space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)!
			ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

			var sumLum = 0.0
			var opaqueCount = 0
			for i in stride(from: 0, to: pixels.count, by: 4) {
				let a = Double(pixels[i + 3]) / 255.0
				guard a >= 0.5 else { continue }
				let r = min(1.0, (Double(pixels[i]) / 255.0) / a)
				let g = min(1.0, (Double(pixels[i + 1]) / 255.0) / a)
				let b = min(1.0, (Double(pixels[i + 2]) / 255.0) / a)
				sumLum += BrowserAppearance.relativeLuminance(r: r, g: g, b: b)
				opaqueCount += 1
			}
			precondition(opaqueCount > 10, "rendered favicon must have opaque pixels")
			return sumLum / Double(opaqueCount)
		}

		let darkLum = averageOpaqueGlyphLuminance(isDark: true)
		let lightLum = averageOpaqueGlyphLuminance(isDark: false)
		precondition(
			darkLum > 0.70,
			"monochrome dark favicon on Dark Favorite drag card must invert to bright white ink, got luminance=\(darkLum)"
		)
		precondition(
			lightLum < 0.25,
			"monochrome dark favicon on Light Favorite drag card must stay dark, got luminance=\(lightLum)"
		)
	}

	// MARK: - 7. P1-8: Cross-Space Stage Split Drop After Space Bar Spring-Load

	static func testCrossSpaceStageSplitDropAfterSpringLoad() {
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Space A", iconName: "arc.terminal", theme: .default, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Space B", iconName: "arc.planet", theme: .default, sortOrder: 1)
		try! store.createProfile(profile)
		try! store.createSpace(spaceA)
		try! store.createSpace(spaceB)
		try! store.setActiveSpace(id: spaceA.id)

		let tabA = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab,
			title: "From Space A", anchorURL: nil, currentURL: "https://a.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id, spaceID: spaceB.id, section: .today, kind: .tab,
			title: "Active In Space B", anchorURL: nil, currentURL: "https://b.example/", sortOrder: 0
		)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: spaceA.id, itemID: tabA.id)
		try! store.setActiveItem(spaceID: spaceB.id, itemID: tabB.id)

		let host = TestSDKHost()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// Simulate Space Bar spring-load switching active Space to Space B while dragging tabA from Space A.
			coordinator.sidebarSelectSpace(spaceB.id)
			precondition(coordinator.state.activeSpace?.id == spaceB.id)
			precondition(coordinator.state.activeItem?.id == tabB.id)
			precondition(coordinator.state.item(for: tabA.id)?.spaceID == spaceA.id)

			let ctx = coordinator.stageSplitDropContext(for: tabA.id, dragToken: nil)
			precondition(
				ctx != nil && ctx?.activePaneIDs == [tabB.id],
				"cross-space stageSplitDropContext must activate after Space Bar spring-load"
			)

			let committed = coordinator.commitStageSplitDrop(
				draggedItemID: tabA.id,
				target: .createSplit(anchorItemID: tabB.id, slotIndex: 0)
			)
			precondition(committed, "cross-space Stage split drop commit must succeed")
			precondition(coordinator.state.item(for: tabA.id)?.spaceID == spaceB.id, "dragged tab must move into Space B")
			let group = coordinator.state.activeSplitGroup!
			precondition(
				coordinator.state.splitMembers(for: group.id).map(\.id) == [tabA.id, tabB.id],
				"cross-space split group must contain [tabA, tabB]"
			)
		}
	}

	// MARK: - 8. P1-9: ForwardingScrollView Zero Duplicate Axis-Lock Desync

	static func testForwardingScrollViewDoesNotDesyncAfterMonitorSwallowedSwipe() {
		let scrollView = ForwardingScrollView(frame: NSRect(x: 0, y: 0, width: 260, height: 480))
		var authoritativeConsumed = false
		scrollView.onHorizontalSwipeEvent = { _ in authoritativeConsumed }

		// Create a precise trackpad scroll event (sub-threshold horizontal).
		func makeScrollEvent(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase) -> NSEvent? {
			guard let cg = CGEvent(
				scrollWheelEvent2Source: nil,
				units: .pixel,
				wheelCount: 2,
				wheel1: Int32(dy),
				wheel2: Int32(dx),
				wheel3: 0
			) else { return nil }
			cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
			cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
			return NSEvent(cgEvent: cg)
		}

		if let ev1 = makeScrollEvent(dx: -2, dy: 0, phase: .began) {
			authoritativeConsumed = false
			scrollView.scrollWheel(with: ev1)
			precondition(
				scrollView.axisLockController.axisLock == .undecided,
				"when onHorizontalSwipeEvent handles events, ForwardingScrollView must not accumulate duplicate axisLock state"
			)
		}

		// Simulate monitor swallowing the horizontal lock & end events, followed by a vertical scroll.
		if let evVertical = makeScrollEvent(dx: -2, dy: -6, phase: .changed) {
			authoritativeConsumed = false
			scrollView.scrollWheel(with: evVertical)
			precondition(
				scrollView.axisLockController.axisLock == .undecided,
				"subsequent vertical scroll after monitor-swallowed swipe must never mis-lock horizontal"
			)
		}
	}

	// MARK: - 9. P1-10: Narrow Space Bar Active Icon Readable & Non-Colliding

	static func testNarrowSpaceBarActiveIconReadableAndNonColliding() {
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 44))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let cases: [(width: CGFloat, count: Int)] = [
			(160, 8), (160, 12), (160, 16),
			(180, 12), (180, 16),
			(200, 16)
		]
		for (barWidth, spaceCount) in cases {
			let bar = SpaceBarView(frame: NSRect(x: 0, y: 0, width: barWidth, height: SpaceBarView.height))
			window.contentView = bar
			let model = SidebarViewModel()
			let profile = ProfileRecord(engineKey: "p1", name: "Default", sortOrder: 0)
			let spaces = (0..<spaceCount).map { idx in
				SidebarSpaceItem(
					id: UUID(), profileID: profile.id, profileName: profile.name,
					name: "Space \(idx + 1)", iconName: "arc.terminal", theme: .default, isActive: idx == spaceCount / 2
				)
			}
			let activeRec = makeSpace(id: spaces[spaceCount / 2].id, profileID: profile.id, name: "Active")
			model.update(makeSidebarSnapshot(profile: profile, spaces: spaces, activeSpace: activeRec))
			bar.bind(model: model)
			bar.layoutSubviewsAndSlots(animatedSiblings: false)

			let activeSlot = bar.currentSlotFrames[spaceCount / 2]
			precondition(
				!activeSlot.compactAsDot && activeSlot.frame.width >= 18.0,
				"active Space slot at W=\(barWidth), N=\(spaceCount) must stay >= 18pt, got \(activeSlot.frame.width)"
			)
			let trackWidth = bar.spacesTrackView.bounds.width
			precondition(
				bar.currentSlotFrames.last!.frame.maxX <= trackWidth + 0.5,
				"all slots must fit inside trackWidth at W=\(barWidth), N=\(spaceCount)"
			)

			// Verify zero collision between active glyph box and neighbor dot ellipses.
			let glyphSize = min(SpaceBarView.spaceIconGlyphSize, max(11.5, activeSlot.frame.width - 7))
			let activeGlyphMinX = activeSlot.frame.midX - glyphSize * 0.5
			let activeGlyphMaxX = activeSlot.frame.midX + glyphSize * 0.5
			for (idx, slot) in bar.currentSlotFrames.enumerated() where idx != spaceCount / 2 {
				let dotSize = min(5.5, max(4.5, slot.frame.width - 4))
				let dotMinX = slot.frame.midX - dotSize * 0.5
				let dotMaxX = slot.frame.midX + dotSize * 0.5
				let overlaps = activeGlyphMinX < dotMaxX && activeGlyphMaxX > dotMinX
				precondition(
					!overlaps,
					"active icon glyph [\(activeGlyphMinX)...\(activeGlyphMaxX)] must not collide with neighbor dot [\(dotMinX)...\(dotMaxX)] at W=\(barWidth), N=\(spaceCount)"
				)
			}
		}
	}

	// MARK: - 10. P1-11: Tier-3 Space Bar Drag Reserves Slot Without Overlapping Dots

	static func testTier3SpaceBarDragReservesSlotWithoutDotOverlap() {
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 44))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		for spaceCount in [12, 16] {
			let bar = SpaceBarView(frame: NSRect(x: 0, y: 0, width: 260, height: SpaceBarView.height))
			window.contentView = bar
			let model = SidebarViewModel()
			let profile = ProfileRecord(engineKey: "p1", name: "Default", sortOrder: 0)
			let spaces = (0..<spaceCount).map { idx in
				SidebarSpaceItem(
					id: UUID(), profileID: profile.id, profileName: profile.name,
					name: "Space \(idx + 1)", iconName: "arc.planet", theme: .default, isActive: idx == 0
				)
			}
			let activeRec = makeSpace(id: spaces[0].id, profileID: profile.id, name: "Space 1")
			model.update(makeSidebarSnapshot(profile: profile, spaces: spaces, activeSpace: activeRec))
			bar.bind(model: model)
			bar.layoutSubviewsAndSlots(animatedSiblings: false)

			let draggedID = spaces[spaceCount / 2].id
			precondition(bar.beginSpaceReorderDrag(spaceID: draggedID))

			for translation in [CGFloat(-160), CGFloat(0), CGFloat(160)] {
				bar.updateSpaceReorderDrag(translationX: translation)
				let draggedSlot = bar.currentSlotFrames.first(where: { $0.spaceID == draggedID })!
				precondition(
					!draggedSlot.compactAsDot && draggedSlot.frame.width >= 24.0,
					"Tier-3 dragged Space must reserve full slot width, got \(draggedSlot.frame.width)"
				)
				let draggedView = bar.slotViewsByID[draggedID]!
				// At edges (First/Last) and resting center, the dragged tile must not overlap any adjacent dot center.
				for (otherID, otherView) in bar.slotViewsByID where otherID != draggedID {
					let otherDotRadius: CGFloat = otherView.compactAsDot ? 2.25 : 6.0
					let otherGlyphMinX = otherView.frame.midX - otherDotRadius
					let otherGlyphMaxX = otherView.frame.midX + otherDotRadius
					let overlaps = draggedView.frame.minX < otherGlyphMaxX && draggedView.frame.maxX > otherGlyphMinX
					precondition(
						!overlaps,
						"Tier-3 dragged tile [\(draggedView.frame.minX)...\(draggedView.frame.maxX)] overlapped neighbor [\(otherGlyphMinX)...\(otherGlyphMaxX)] at N=\(spaceCount) dx=\(translation)"
					)
				}
			}

			bar.cancelSpaceReorderDrag(commit: false)
		}
	}

	// MARK: - 11. P1-12: SpaceHoverPill Long-Name Truncation Within maxContentWidth (340pt)

	static func testSpaceHoverPillTruncatesLongNamesWithinMaxWidth() {
		let window = OffscreenRealWindow(size: NSSize(width: 400, height: 200))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let anchor = NSView(frame: NSRect(x: 100, y: 20, width: 28, height: 28))
		window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
		window.contentView?.addSubview(anchor)

		let controller = SidebarSpaceHoverPillController.shared
		defer { controller.resetForTesting() }

		// Long 60+40 char names must truncate cleanly within maxPanelWidth (388pt = 340pt card + 48pt shadow padding).
		let longModel = SidebarSpaceHoverPillModel(
			spaceName: String(repeating: "LongSpaceName", count: 5),
			profileName: String(repeating: "EnterpriseProfile", count: 3),
			shortcutKeycaps: ["⌃", "1"]
		)
		controller.scheduleShow(ownerID: UUID(), model: longModel, anchorView: anchor, delay: 0)
		precondition(controller.isVisible)
		let longPanelWidth = controller.activePanel!.frame.width
		precondition(
			longPanelWidth <= SidebarSpaceHoverPillLayout.maxPanelWidth + 0.5,
			"long-name SpaceHoverPill panel width (\(longPanelWidth)) must not exceed maxPanelWidth (\(SidebarSpaceHoverPillLayout.maxPanelWidth))"
		)

		// Short names must remain snug and compact (not stretched to maxPanelWidth).
		let shortModel = SidebarSpaceHoverPillModel(
			spaceName: "Work",
			profileName: "Default",
			shortcutKeycaps: ["⌃", "1"]
		)
		controller.scheduleShow(ownerID: UUID(), model: shortModel, anchorView: anchor, delay: 0)
		let shortPanelWidth = controller.activePanel!.frame.width
		precondition(
			shortPanelWidth < SidebarSpaceHoverPillLayout.maxPanelWidth - 80,
			"short-name SpaceHoverPill must stay compact, got panelWidth=\(shortPanelWidth)"
		)
	}

	// MARK: - 12. P1-14: Hidden Space Header Drag Landing Offset

	static func testHiddenSpaceHeaderDragLandingHasZeroVerticalOvershoot() {
		let space = makeSpace(name: "Minimal")
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, depth: 0, section: .today)
		let snap = makeSidebarSnapshot(activeSpace: space, today: [tabA], activeItemID: tabA.id)

		let visibleMetrics = SidebarDragLandingResolver.postDropSectionMetrics(
			snapshot: snap, sidebarWidth: 260, sidebarHeight: 640, isSpaceHeaderHidden: false
		)
		let hiddenMetrics = SidebarDragLandingResolver.postDropSectionMetrics(
			snapshot: snap, sidebarWidth: 260, sidebarHeight: 640, isSpaceHeaderHidden: true
		)
		precondition(visibleMetrics.spaceHeaderFrame != nil)
		precondition(hiddenMetrics.spaceHeaderFrame == nil)
		precondition(
			abs((visibleMetrics.tabListOriginY - hiddenMetrics.tabListOriginY) - SpaceHeaderView.rowHeight) < 0.01,
			"hiding Space Header must shift tabListOriginY up by exactly 36pt"
		)

		// Live offscreen SidebarContainerView verification: landing rect matches actual rendered row frame.
		let window = OffscreenRealWindow(size: NSSize(width: 260, height: 640))
		window.orderFront(nil)
		defer { window.orderOut(nil) }

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar
		sidebar.update(snap)
		sidebar.model.toggleSpaceHeaderHidden(space.id)
		sidebar.layoutHostedContentIfNeeded()
		window.layoutIfNeeded()

		let outlineContainer = findOutlineContainer(in: sidebar)!
		outlineContainer.syncFromModel(animated: false)
		outlineContainer.layoutSubtreeIfNeeded()

		let target = SidebarDragLandingResolver.resolveVisibleItemLandingTarget(
			for: tabA.id, in: sidebar, presented: true
		)!
		let rowIdx = outlineContainer.outlineView.numberOfRows - 1
		let rowRectInOutline = outlineContainer.outlineView.rect(ofRow: rowIdx)
		let rowRectInWindow = outlineContainer.outlineView.convert(rowRectInOutline, to: nil)
		let rowRectInScreen = window.convertToScreen(rowRectInWindow)

		// Pill sits centered vertically inside rowRect (rowHeight=36 inside 41pt row -> 2.5pt vertical inset).
		let expectedMidY = rowRectInScreen.midY
		let actualMidY = target.frameInScreen.midY
		precondition(
			abs(actualMidY - expectedMidY) < 1.5,
			"hidden Space Header landing midY (\(actualMidY)) must match rendered row midY (\(expectedMidY)) within 1.5pt (no 36pt overshoot)"
		)
	}
}
