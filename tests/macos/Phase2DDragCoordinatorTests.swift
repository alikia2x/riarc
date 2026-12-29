import AppKit
import Foundation

enum Phase2DDragCoordinatorTests {
	private final class DragTestWindow: NSWindow {
		override var isVisible: Bool { true }
	}

	private final class SyntheticDraggingInfo: NSObject, NSDraggingInfo {
		let draggingDestinationWindow: NSWindow?
		let draggingSourceOperationMask: NSDragOperation
		let draggingLocation: NSPoint
		let draggedImageLocation: NSPoint
		let draggedImage: NSImage? = nil
		let draggingPasteboard: NSPasteboard
		let draggingSource: Any? = nil
		let draggingSequenceNumber: Int = 1
		var draggingFormation: NSDraggingFormation = .default
		var animatesToDestination: Bool = false
		var numberOfValidItemsForDrop: Int = 1
		var springLoadingHighlight: NSSpringLoadingHighlight = .none

		init(window: NSWindow?, location: NSPoint, pasteboard: NSPasteboard, mask: NSDragOperation = .every) {
			self.draggingDestinationWindow = window
			self.draggingLocation = location
			self.draggedImageLocation = location
			self.draggingPasteboard = pasteboard
			self.draggingSourceOperationMask = mask
			super.init()
		}

		func slideDraggedImage(to screenPoint: NSPoint) {}
		func enumerateDraggingItems(
			options enumOpts: NSDraggingItemEnumerationOptions,
			for view: NSView?,
			classes classArray: [AnyClass],
			searchOptions: [NSPasteboard.ReadingOptionKey: Any],
			using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
		) {}
		func resetSpringLoading() {}
	}

	static func runAll() {
		testDragPreviewOverlayFixedFramePanelZeroSetFrameOriginAndSteadyScale()
		testSidebarContainerSingleDestinationAndChildUnregisterDraggedTypes()
		testStageSplitDropOverlayIgnoresExternalDragsAndAcceptsOnlySidebarItemUTI()
		testCrossSeamCoalescingDropTargetEvaluatorAutoScrollAndCrossProfileFolderMove()
	}

	// MARK: - 1. Single Fixed-Frame Child NSPanel DragPreviewOverlay Invariants

	private static func testDragPreviewOverlayFixedFramePanelZeroSetFrameOriginAndSteadyScale() {
		let window = DragTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let overlay = DragPreviewOverlay()
		overlay.landingDuration = 0.05

		// constrainFrameRect must pass arbitrary offscreen/oversized rects through untouched.
		let unconstrained = NSRect(x: -4500, y: -4400, width: 1600, height: 1000)
		precondition(
			overlay.testPanelConstrainedFrameRect(unconstrained) == unconstrained,
			"DragPreviewOverlay panel constrainFrameRect must return frameRect unchanged"
		)

		let descriptor = DragPreviewItemDescriptor(
			favicon: nil,
			iconName: nil,
			title: "Architecture Spec",
			isFolder: false,
			isFolderOpen: false,
			folderTintHex: nil,
			isFavorite: false,
			activeTheme: .ocean,
			isDark: true
		)
		let sourceFrame = NSRect(x: -3960, y: -3620, width: 224, height: 36)
		let grabPoint = NSPoint(x: sourceFrame.midX + 20, y: sourceFrame.midY)

		overlay.beginPreview(
			in: window,
			descriptor: descriptor,
			initialStyle: .tabPill,
			initialScaleContext: .standard,
			sidebarWidth: 260,
			favoriteCount: 3,
			sourceFrameInScreen: sourceFrame,
			grabPointInScreen: grabPoint,
			currentCursorInScreen: grabPoint
		)

		precondition(overlay.isVisible, "DragPreviewOverlay must become visible on beginPreview")
		precondition(overlay.panelIgnoresMouseEvents, "fixed-frame overlay panel must ignore mouse events")
		precondition(!overlay.panelHasShadow, "fixed-frame overlay panel must disable NSWindow shadow")
		precondition(!overlay.usesNSHostingView, "DragPreviewOverlay must render pure CALayer with zero NSHostingView")
		precondition(overlay.panelSetFrameOriginCount == 0, "beginPreview must reset setFrameOrigin counter to 0")

		let fixedPanelFrame = overlay.overlayPanelFrameInScreen
		let initialLayerPos = overlay.cardLayerPositionInOverlay

		// Move cursor repeatedly across sidebar, folders, SpaceHeader, Favorites, and Stage.
		let sweepPoints: [(NSPoint, SidebarDragPreviewStyle, SidebarDragPreviewScaleContext)] = [
			(NSPoint(x: -3900, y: -3580), .tabPill, .intoFolder),
			(NSPoint(x: -3860, y: -3500), .tabPill, .standard),
			(NSPoint(x: -3820, y: -3460), .favoriteTile, .morphedTile),
			(NSPoint(x: -3650, y: -3540), .splitHalf, .splitTarget),
			(NSPoint(x: -3880, y: -3940), .tabPill, .compactDropZone)
		]
		for (cursor, style, context) in sweepPoints {
			overlay.updateStyle(style, scaleContext: context, favoriteCount: 3)
			overlay.updateCursorPosition(cursor)
			precondition(
				overlay.overlayPanelFrameInScreen == fixedPanelFrame,
				"fixed-frame child NSPanel frame must NEVER move during pointer updates"
			)
			precondition(
				overlay.panelSetFrameOriginCount == 0,
				"DragPreviewOverlay must NEVER call setFrameOrigin during live drag tracking (count=\(overlay.panelSetFrameOriginCount))"
			)
			precondition(
				abs(overlay.currentCardScale - 1.0) < 0.001,
				"live drag scale must stay steady 1.0 across \(context) (got \(overlay.currentCardScale))"
			)
		}

		precondition(
			overlay.cardLayerPositionInOverlay != initialLayerPos,
			"CALayer cardLayer.position must animate inside the stationary fixed-frame panel"
		)

		// Land onto destination cell and verify zero setFrameOrigin during flight too.
		let targetRect = NSRect(x: -3960, y: -3720, width: 224, height: 36)
		overlay.landPreview(
			to: DragPreviewLandingTarget(
				frameInScreen: targetRect,
				mode: .landOnItem(itemID: UUID(), style: .tabPill, cornerRadius: SidebarAppearance.rowRadius, depth: 0),
				restingChrome: .transparentRow
			)
		)
		let deadline = Date(timeIntervalSinceNow: 0.5)
		while overlay.isLanding && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(!overlay.isLanding, "CALayer landing flight must finish promptly")
		precondition(
			overlay.panelSetFrameOriginCount == 0,
			"landing flight must animate cardLayer.position with zero panel setFrameOrigin calls"
		)
		overlay.hideImmediately()
	}

	// MARK: - 2. SidebarContainerView Registered Types & Child unregisterDraggedTypes()

	private static func testSidebarContainerSingleDestinationAndChildUnregisterDraggedTypes() {
		let window = DragTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", iconName: "sparkles", theme: .default, sortOrder: 0)
		let fav = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", isLive: true)
		let pinned = SidebarTreeNode(id: UUID(), kind: .tab, title: "Roadmap", urlString: "https://road.example/", isLive: true, section: .pinned)
		let today = SidebarTreeNode(id: UUID(), kind: .tab, title: "Spec", urlString: "https://spec.example/", isLive: true, section: .today)

		sidebar.update(
			SidebarSnapshot(
				activeItemID: today.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeProfile: profile,
				spaces: [SidebarSpaceItem(id: space.id, profileID: profile.id, profileName: profile.name, name: space.name, iconName: space.iconName, theme: space.theme, isActive: true)],
				profiles: [profile],
				activeSpaceID: space.id,
				favorites: [fav],
				pinnedNodes: [pinned],
				todayNodes: [today],
				animated: false
			)
		)
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
		sidebar.unregisterChildDraggedTypes()

		let expectedSidebarTypes = Set([
			NSPasteboard.PasteboardType("org.riarc.sidebar-item"),
			NSPasteboard.PasteboardType.URL,
			NSPasteboard.PasteboardType.string
		])
		precondition(
			Set(sidebar.registeredDraggedTypes) == expectedSidebarTypes,
			"SidebarContainerView must register org.riarc.sidebar-item, .URL, and .string (got \(sidebar.registeredDraggedTypes))"
		)

		func findAll<T: NSView>(ofType type: T.Type, in root: NSView) -> [T] {
			var result: [T] = []
			if let match = root as? T { result.append(match) }
			for child in root.subviews { result.append(contentsOf: findAll(ofType: type, in: child)) }
			return result
		}

		let favViews = findAll(ofType: FavoritesCollectionView.self, in: sidebar)
		let outlineViews = findAll(ofType: SidebarOutlineView.self, in: sidebar)
		let headerViews = findAll(ofType: SpaceHeaderView.self, in: sidebar)
		precondition(!favViews.isEmpty, "hosted sidebar must mount FavoritesCollectionView")
		precondition(!outlineViews.isEmpty, "hosted sidebar must mount SidebarOutlineView")
		precondition(!headerViews.isEmpty, "hosted sidebar must mount SpaceHeaderView")

		for view in favViews {
			precondition(view.registeredDraggedTypes.isEmpty, "FavoritesCollectionView must have empty registeredDraggedTypes")
		}
		for view in outlineViews {
			precondition(view.registeredDraggedTypes.isEmpty, "SidebarOutlineView must have empty registeredDraggedTypes")
		}
		for view in headerViews {
			precondition(view.registeredDraggedTypes.isEmpty, "SpaceHeaderView must have empty registeredDraggedTypes")
			precondition(view.inlineRenameField.registeredDraggedTypes.isEmpty, "SpaceHeaderView inlineRenameField must unregister dragged types")
		}
		precondition(sidebar.spaceBarView.registeredDraggedTypes.isEmpty, "SpaceBarView must have empty registeredDraggedTypes")

		// Verify external URL extraction via an isolated pasteboard (never touches NSPasteboard.general).
		let privatePB = NSPasteboard.withUniqueName()
		defer { privatePB.releaseGlobally() }
		privatePB.clearContents()
		privatePB.setString("https://example.com/docs", forType: .URL)
		precondition(SidebarDragCoordinator.extractExternalURLString(from: privatePB) == "https://example.com/docs")
		privatePB.clearContents()
		privatePB.setString("plain non-url text", forType: .string)
		precondition(SidebarDragCoordinator.extractExternalURLString(from: privatePB) == nil)
	}

	// MARK: - 3. StageSplitDropOverlayView Internal-Only Isolation

	private static func testStageSplitDropOverlayIgnoresExternalDragsAndAcceptsOnlySidebarItemUTI() {
		let overlay = StageSplitDropOverlayView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
		let expectedType = NSPasteboard.PasteboardType("org.riarc.sidebar-item")
		precondition(
			overlay.registeredDraggedTypes == [expectedType],
			"StageSplitDropOverlayView must register ONLY org.riarc.sidebar-item (got \(overlay.registeredDraggedTypes))"
		)

		// When inactive (no internal drag), overlay is hidden and hitTest returns nil so webpage file drops pass through.
		precondition(overlay.isHidden && !overlay.isActive)
		precondition(overlay.hitTest(NSPoint(x: 400, y: 300)) == nil, "inactive StageSplitDropOverlayView must return nil from hitTest")
		precondition(overlay.hitTest(NSPoint(x: 20, y: 300)) == nil, "inactive StageSplitDropOverlayView must pass leading edge hits through")

		// Even when active for an internal tab drag, an external file/URL drag without org.riarc.sidebar-item is rejected.
		let tabA = UUID()
		let tabB = UUID()
		let token = UUID()
		overlay.activate(
			context: StageSplitDropContext(draggedItemID: tabA, dragToken: token, activePaneIDs: [tabB]),
			theme: .default
		)
		precondition(!overlay.isHidden && overlay.isActive)
		precondition(overlay.hitTest(NSPoint(x: 400, y: 300)) === overlay)

		let externalPB = NSPasteboard.withUniqueName()
		defer { externalPB.releaseGlobally() }
		externalPB.clearContents()
		externalPB.setString("file:///tmp/upload.pdf", forType: .fileURL)
		externalPB.setString("https://example.com", forType: .URL)
		let externalDrag = SyntheticDraggingInfo(window: nil, location: NSPoint(x: 100, y: 300), pasteboard: externalPB)
		precondition(
			overlay.draggingEntered(externalDrag).isEmpty,
			"StageSplitDropOverlayView must reject external file/URL drags without org.riarc.sidebar-item"
		)
		precondition(
			!overlay.prepareForDragOperation(externalDrag),
			"StageSplitDropOverlayView must reject prepareForDragOperation for external drags"
		)

		let internalPB = NSPasteboard.withUniqueName()
		defer { internalPB.releaseGlobally() }
		internalPB.clearContents()
		internalPB.setData(Data(token.uuidString.utf8), forType: expectedType)
		let internalDrag = SyntheticDraggingInfo(window: nil, location: NSPoint(x: 100, y: 300), pasteboard: internalPB)
		precondition(
			overlay.draggingEntered(internalDrag) == .move,
			"StageSplitDropOverlayView must accept matching internal org.riarc.sidebar-item drags"
		)
		overlay.deactivate()
		precondition(overlay.isHidden && overlay.hitTest(NSPoint(x: 100, y: 300)) == nil)
	}

	// MARK: - 4. Cross-Seam Coalescing, DropTargetEvaluator & Cross-Profile Folder Drop

	private static func testCrossSeamCoalescingDropTargetEvaluatorAutoScrollAndCrossProfileFolderMove() {
		let window = DragTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let spaceA = SpaceRecord(profileID: profileA.id, name: "Work", iconName: "briefcase", theme: .default, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profileB.id, name: "Home", iconName: "house", theme: .sunset, sortOrder: 1)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Alpha", urlString: "https://a.example/", isLive: true, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Beta", urlString: "https://b.example/", isLive: true, section: .today)
		let recA = SidebarItemRecord(id: tabA.id, profileID: profileA.id, spaceID: spaceA.id, section: .today, kind: .tab, title: "Alpha", currentURL: "https://a.example/", sortOrder: 0)
		let recB = SidebarItemRecord(id: tabB.id, profileID: profileA.id, spaceID: spaceA.id, section: .today, kind: .tab, title: "Beta", currentURL: "https://b.example/", sortOrder: 1)

		sidebar.update(
			SidebarSnapshot(
				activeItemID: tabA.id,
				hasActiveLiveTab: true,
				activeSpace: spaceA,
				activeProfile: profileA,
				spaces: [
					SidebarSpaceItem(id: spaceA.id, profileID: profileA.id, profileName: profileA.name, name: spaceA.name, iconName: spaceA.iconName, theme: spaceA.theme, isActive: true),
					SidebarSpaceItem(id: spaceB.id, profileID: profileB.id, profileName: profileB.name, name: spaceB.name, iconName: spaceB.iconName, theme: spaceB.theme, isActive: false)
				],
				profiles: [profileA, profileB],
				activeSpaceID: spaceA.id,
				todayNodes: [tabA, tabB],
				workspaceItems: [recA, recB],
				animated: false
			)
		)
		sidebar.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))

		let coordinator = sidebar.dragCoordinator
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tabA.id,
			sourceFrameInWindow: NSRect(x: 10, y: 400, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 120, y: 418),
			currentCursorInScreen: NSPoint(x: -3800, y: -3600)
		)
		precondition(coordinator.activePayload?.sourceProfileID == profileA.id, "immutable DragPayload must capture sourceProfileID")

		// Seam coalescing: Sidebar exit -> Stage enter on same turn must coalesce without clearing drop/stage state.
		coordinator.sidebarDraggingEntered()
		sidebar.model.setDropTarget(.before(tabB.id))
		coordinator.sidebarDraggingExited()
		precondition(coordinator.isSeamExitPending, "sidebar exit must schedule 1-tick coalesced exit")
		coordinator.stageDraggingEntered()
		precondition(!coordinator.isSeamExitPending, "immediate stage enter must cancel pending sidebar exit")
		precondition(coordinator.coalescedExitCount == 1 && coordinator.committedExitCount == 0)
		precondition(sidebar.model.isDraggingOverStage, "stageDraggingEntered must set isDraggingOverStage == true")

		// Reverse seam crossing: Stage exit -> Sidebar enter must coalesce cleanly.
		coordinator.stageDraggingExited()
		coordinator.sidebarDraggingEntered()
		precondition(coordinator.coalescedExitCount == 2 && coordinator.committedExitCount == 0)
		precondition(!sidebar.model.isDraggingOverStage)

		// Genuine sidebar exit with no handoff must commit on next tick and clear dropTarget.
		sidebar.model.setDropTarget(.before(tabB.id))
		coordinator.sidebarDraggingExited()
		coordinator.flushPendingSeamExitForTesting()
		precondition(coordinator.committedExitCount == 1 && sidebar.model.dropTarget == nil)

		// Evaluate cross-profile Space icon target via DropTargetEvaluator in SidebarDragCoordinator.
		if let spaceBTopDown = sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceB.id] {
			let localY = sidebar.bounds.height - spaceBTopDown.midY
			let winPoint = sidebar.convert(NSPoint(x: spaceBTopDown.midX, y: localY), to: nil)
			let op = coordinator.evaluateInternalDrag(atWindowPoint: winPoint, now: 100.0)
			precondition(op == .move, "dragging over cross-profile Space icon must return .move")
			precondition(
				coordinator.lastEvaluatedTarget == .spaceIcon(spaceID: spaceB.id, targetProfileID: profileB.id, isCrossProfile: true),
				"DropTargetEvaluator must classify Space B as cross-profile spaceIcon (got \(String(describing: coordinator.lastEvaluatedTarget)))"
			)
		} else {
			preconditionFailure("Space B slot frame must be published in sidebar")
		}
		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)

		// Auto-scroll velocity curve: 28pt top/bottom band maps smoothly 40...360 pt/s, 0 in center.
		let viewport = CGRect(x: 0, y: 100, width: 260, height: 400)
		precondition(SidebarDragCoordinator.autoScrollVelocity(pointerTopDownY: 300, scrollViewportRect: viewport) == 0)
		let topOuter = SidebarDragCoordinator.autoScrollVelocity(pointerTopDownY: 100, scrollViewportRect: viewport)
		let topInner = SidebarDragCoordinator.autoScrollVelocity(pointerTopDownY: 127.9, scrollViewportRect: viewport)
		let bottomOuter = SidebarDragCoordinator.autoScrollVelocity(pointerTopDownY: 500, scrollViewportRect: viewport)
		precondition(abs(topOuter - (-360)) < 1.0 && topInner <= -40 && topInner > -60)
		precondition(abs(bottomOuter - 360) < 1.0)

		// Atomic cross-profile folder drop onto inactive Space icon updates folder + descendants and dissolves splits.
		let store = try! WorkspaceStore.inMemory()
		try! store.createProfile(profileA)
		try! store.createProfile(profileB)
		try! store.createSpace(spaceA)
		try! store.createSpace(spaceB)
		let folder = SidebarItemRecord(profileID: profileA.id, spaceID: spaceA.id, section: .pinned, kind: .folder, title: "Docs", sortOrder: 0)
		let child1 = SidebarItemRecord(profileID: profileA.id, spaceID: spaceA.id, parentFolderID: folder.id, section: .pinned, kind: .tab, title: "C1", anchorURL: "https://c1.example/", currentURL: "https://c1.example/", sortOrder: 0)
		let child2 = SidebarItemRecord(profileID: profileA.id, spaceID: spaceA.id, parentFolderID: folder.id, section: .pinned, kind: .tab, title: "C2", anchorURL: "https://c2.example/", currentURL: "https://c2.example/", sortOrder: 1)
		try! store.insertItem(folder)
		try! store.insertItem(child1)
		try! store.insertItem(child2)
		_ = try! store.createSplitGroup(itemIDs: [child1.id, child2.id])

		try! store.moveItem(itemID: folder.id, toSection: .pinned, spaceID: spaceB.id, parentFolderID: nil, targetProfileID: profileB.id)
		let snap = try! store.loadSnapshot()
		let movedFolder = snap.items.first(where: { $0.id == folder.id })!
		let movedChild1 = snap.items.first(where: { $0.id == child1.id })!
		let movedChild2 = snap.items.first(where: { $0.id == child2.id })!
		precondition(movedFolder.profileID == profileB.id && movedFolder.spaceID == spaceB.id)
		precondition(movedChild1.profileID == profileB.id && movedChild1.spaceID == spaceB.id && movedChild1.splitGroupID == nil)
		precondition(movedChild2.profileID == profileB.id && movedChild2.spaceID == spaceB.id && movedChild2.splitGroupID == nil)
	}
}
