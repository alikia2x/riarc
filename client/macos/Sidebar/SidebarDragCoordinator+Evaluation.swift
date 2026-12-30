import AppKit
import QuartzCore

// MARK: - NSDraggingDestination, DropTargetEvaluator & DisplayLink Auto-Scroll

extension SidebarDragCoordinator {
	func handleDraggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
		guard let sidebar else { return [] }
		unregisterChildDraggedTypes(in: sidebar)
		sidebarDraggingEntered()
		return evaluateDrag(sender)
	}

	func handleDraggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
		evaluateDrag(sender)
	}

	func handleDraggingExited(_ sender: NSDraggingInfo?) {
		_ = sender
		sidebarDraggingExited()
	}

	func handlePrepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard let sidebar else { return false }
		if sidebar.model.hasActiveDrag && sender.draggingPasteboard.data(forType: Self.sidebarItemPasteboardType) != nil {
			return true
		}
		return Self.extractExternalURLString(from: sender.draggingPasteboard) != nil
	}

	func handlePerformDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard let sidebar else { return false }
		stopAutoScroll(); cancelFolderSpringLoad(); cancelPendingSeamExit()
		activeSeamDestination = nil

		if sidebar.model.hasActiveDrag,
		   sender.draggingPasteboard.data(forType: Self.sidebarItemPasteboardType) != nil {
			_ = evaluateInternalDrag(atWindowPoint: sender.draggingLocation, now: CACurrentMediaTime())
			let target = lastEvaluatedTarget.map { Self.toSidebarDropTarget($0, in: sidebar.model) } ?? sidebar.model.dropTarget
			sidebar.spaceBarView.activeDragDropHoveredSpaceID = nil
			sidebar.spaceBarView.syncSlotViewsAppearance()
			return sidebar.model.performInProcessDrop(target: target)
		}

		if let externalURL = Self.extractExternalURLString(from: sender.draggingPasteboard) {
			isExternalURLDragActive = false
			sidebar.actionDelegate?.sidebarOpenHistoryURL(externalURL)
			return true
		}
		return false
	}

	func handleConcludeDragOperation(_ sender: NSDraggingInfo?) {
		_ = sender
		stopAutoScroll(); cancelFolderSpringLoad(); isExternalURLDragActive = false
	}

	// MARK: - Drag Evaluation via Pure DropTargetEvaluator

	private func evaluateDrag(_ sender: NSDraggingInfo) -> NSDragOperation {
		guard let sidebar else { return [] }
		if sidebar.model.hasActiveDrag,
		   sender.draggingPasteboard.data(forType: Self.sidebarItemPasteboardType) != nil {
			isExternalURLDragActive = false
			return evaluateInternalDrag(atWindowPoint: sender.draggingLocation, now: CACurrentMediaTime())
		}
		if Self.extractExternalURLString(from: sender.draggingPasteboard) != nil {
			isExternalURLDragActive = true
			return .copy
		}
		return []
	}

	/// Public deterministic evaluation entry point used by `NSDraggingDestination` and unit tests.
	@discardableResult
	func evaluateInternalDrag(atWindowPoint locationInWindow: NSPoint, now: TimeInterval) -> NSDragOperation {
		guard let sidebar, sidebar.model.hasActiveDrag, let draggedID = sidebar.model.draggedItemID else {
			return []
		}
		lastPointerInWindow = locationInWindow
		let payload = activePayload ?? buildImmutablePayload(for: draggedID, in: sidebar.model)
		activePayload = payload

		var snapshot = activeSnapshot ?? captureRestingSnapshot(in: sidebar, trigger: nil)
		// Trigger 3 reconciliation: if a Space Bar spring-load switched activeSpaceID, refresh
		// StageSplitDropOverlayView and re-snapshot the live incoming space view (plus post-layout tick).
		if snapshot.activeSpaceID != sidebar.model.snapshot.activeSpaceID,
		   let newSpaceID = sidebar.model.snapshot.activeSpaceID {
			if let activeID = activeNativeDragItemID {
				sidebar.onDragSessionChanged?(activeID, activeNativeDragToken)
			}
			sidebar.layoutHostedContentIfNeeded()
			sidebar.window?.layoutIfNeeded()
			snapshot = resnapshot(in: sidebar, trigger: .spaceBarSpringLoad(spaceID: newSpaceID), now: now)
			scheduleDeferredResnapshot(in: sidebar, trigger: .spaceBarSpringLoad(spaceID: newSpaceID))
		}

		let localPoint = sidebar.convert(locationInWindow, from: nil)
		let topDownPoint = CGPoint(x: localPoint.x, y: max(0, sidebar.bounds.height - localPoint.y))

		// Trigger 1: empty Favorites top-edge / header reveal for tab drags.
		if payload.itemKind == .tab,
		   sidebar.model.favorites.isEmpty,
		   !sidebar.model.shouldShowEmptyFavoritesDropZone,
		   isPointInEmptyFavoritesRevealBand(topDownPoint, snapshot: snapshot) {
			sidebar.model.revealEmptyFavoritesFromTopEdge()
			sidebar.layoutHostedContentIfNeeded()
			sidebar.window?.layoutIfNeeded()
			snapshot = resnapshot(in: sidebar, trigger: .emptyFavoritesReveal, now: now)
			scheduleDeferredResnapshot(in: sidebar, trigger: .emptyFavoritesReveal)
		} else if payload.itemKind == .tab,
		          sidebar.model.favorites.isEmpty,
		          sidebar.model.shouldShowEmptyFavoritesDropZone,
		          let favView = findLiveFavoritesView(in: sidebar),
		          favView.bounds.height > 1 {
			let liveRect = topDownRect(of: favView, in: sidebar)
			if let captured = snapshot.emptyFavoritesZoneRect,
			   abs(captured.height - liveRect.height) > 1.0 || abs(captured.minY - liveRect.minY) > 1.0 {
				snapshot = resnapshot(in: sidebar, trigger: .emptyFavoritesReveal, now: now)
			}
		}

		let lockActive = hysteresisGate.isLockActive(at: now)
		let evaluated: EvaluatedDropTarget?
		let outlineContainer = findOutlineContainer(in: sidebar)
		let scrollViewportTopDown = outlineContainer.map { topDownRect(of: $0.scrollView, in: sidebar) }

		if let scrollRect = scrollViewportTopDown,
		   let outlineContainer,
		   scrollRect.contains(topDownPoint),
		   !snapshot.spaceBarSlots.contains(where: { $0.rect.contains(topDownPoint) }) {
			let scrollOffsetY = max(0, outlineContainer.scrollView.contentView.bounds.origin.y)
			let docPoint = CGPoint(x: topDownPoint.x, y: topDownPoint.y + scrollOffsetY)
			let docViewportRect = CGRect(
				x: scrollRect.minX,
				y: scrollRect.minY + scrollOffsetY,
				width: scrollRect.width,
				height: scrollRect.height
			)
			let docSnapshot = RestingGeometrySnapshot(
				revision: snapshot.revision,
				activeProfileID: snapshot.activeProfileID,
				activeSpaceID: snapshot.activeSpaceID,
				lastResnapshotTrigger: snapshot.lastResnapshotTrigger,
				treeDocumentRows: snapshot.treeDocumentRows,
				dividerRect: snapshot.dividerRect,
				treeViewportRect: docViewportRect,
				maxSplitPaneCount: snapshot.maxSplitPaneCount
			)
			evaluated = DropTargetEvaluator.evaluate(
				point: docPoint,
				payload: payload,
				snapshot: docSnapshot,
				previousTarget: lastEvaluatedTarget,
				hysteresisLockActive: lockActive
			)
			updateAutoScrollState(pointerTopDownY: topDownPoint.y, scrollViewportRect: scrollRect)
		} else {
			stopAutoScroll()
			let nonTreeSnapshot = RestingGeometrySnapshot(
				revision: snapshot.revision,
				activeProfileID: snapshot.activeProfileID,
				activeSpaceID: snapshot.activeSpaceID,
				lastResnapshotTrigger: snapshot.lastResnapshotTrigger,
				favoritesRects: snapshot.favoritesRects,
				emptyFavoritesZoneRect: snapshot.emptyFavoritesZoneRect,
				spaceHeaderRect: snapshot.spaceHeaderRect,
				spaceBarSlots: snapshot.spaceBarSlots,
				maxSplitPaneCount: snapshot.maxSplitPaneCount
			)
			var nonTreeEvaluated = DropTargetEvaluator.evaluate(
				point: topDownPoint,
				payload: payload,
				snapshot: nonTreeSnapshot,
				previousTarget: lastEvaluatedTarget,
				hysteresisLockActive: lockActive
			)
			// Keep the revealed empty Favorites zone alive while the pointer remains in the
			// top-edge reveal band (above emptyFavoritesZoneRect) instead of collapsing after 0.18s.
			if nonTreeEvaluated == nil,
			   payload.itemKind == .tab,
			   sidebar.model.favorites.isEmpty,
			   sidebar.model.shouldShowEmptyFavoritesDropZone,
			   topDownPoint.y <= SidebarHeaderView.height {
				nonTreeEvaluated = .favoriteAppend(profileID: snapshot.activeProfileID)
			}
			evaluated = nonTreeEvaluated
		}

		lastEvaluatedTarget = evaluated
		applyEvaluatedTarget(evaluated, payload: payload, in: sidebar)
		return evaluated != nil ? .move : []
	}

	private func applyEvaluatedTarget(_ target: EvaluatedDropTarget?, payload: DragPayload, in sidebar: SidebarContainerView) {
		let model = sidebar.model
		// Update SpaceBar hover & spring-load state.
		if case .spaceIcon(let spaceID, _, _) = target {
			cancelFolderSpringLoad()
			let prev = sidebar.spaceBarView.activeDragDropHoveredSpaceID
			if let prev, prev != spaceID { model.spaceSwitcherButtonDragExited(spaceID: prev) }
			sidebar.spaceBarView.activeDragDropHoveredSpaceID = spaceID
			sidebar.spaceBarView.syncSlotViewsAppearance()
			model.spaceSwitcherFooterDragChanged(active: true)
			model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
			return
		} else if sidebar.spaceBarView.activeDragDropHoveredSpaceID != nil || model.isDraggingOverSpaceSwitcher {
			sidebar.spaceBarView.handleItemDragExited()
		}

		// Update folder spring-load timer (Trigger 2: 350ms dwell over collapsed folder).
		if case .intoFolder(let folderID) = target,
		   let node = model.node(for: folderID),
		   node.kind == .folder,
		   node.isCollapsed {
			scheduleFolderSpringLoad(folderID: folderID)
		} else {
			cancelFolderSpringLoad()
		}

		guard let target else {
			model.favoritesGridDragExited()
			model.setDropTarget(nil)
			return
		}
		let mapped = Self.toSidebarDisplayDropTarget(target, in: model)
		switch target {
		case .favoriteBefore, .favoriteAfter, .favoriteAppend:
			model.favoritesGridDragUpdated(target: mapped)
		default:
			model.setDropTarget(mapped)
		}
		_ = payload
	}

	// MARK: - 3 Explicit Re-Snapshot Triggers & Hysteresis Gate

	func resnapshot(
		in sidebar: SidebarContainerView,
		trigger: SnapshotRevalidationTrigger,
		now: TimeInterval = CACurrentMediaTime()
	) -> RestingGeometrySnapshot {
		let next = captureRestingSnapshot(in: sidebar, trigger: trigger)
		activeSnapshot = next
		hysteresisGate.recordResnapshot(trigger: trigger, at: now)
		return next
	}

	private func scheduleDeferredResnapshot(
		in sidebar: SidebarContainerView,
		trigger: SnapshotRevalidationTrigger,
		remainingRetries: Int = 1
	) {
		cancelDeferredResnapshot()
		let work = DispatchWorkItem { [weak self, weak sidebar] in
			guard let self, let sidebar, sidebar.model.hasActiveDrag else { return }
			self.deferredResnapshotWorkItem = nil
			sidebar.layoutHostedContentIfNeeded()
			sidebar.window?.layoutIfNeeded()
			if let container = self.findOutlineContainer(in: sidebar) {
				if case .folderSpringLoad = trigger {
					container.syncFromModel(animated: false)
				}
				container.layoutSubtreeIfNeeded()
			}
			let favView = self.findLiveFavoritesView(in: sidebar)
			favView?.layoutSubtreeIfNeeded()
			let captured = self.resnapshot(in: sidebar, trigger: trigger, now: CACurrentMediaTime())
			if case .emptyFavoritesReveal = trigger,
			   remainingRetries > 0,
			   sidebar.model.favorites.isEmpty,
			   sidebar.model.shouldShowEmptyFavoritesDropZone,
			   (favView?.bounds.height ?? 0) <= 1 {
				self.scheduleDeferredResnapshot(in: sidebar, trigger: trigger, remainingRetries: remainingRetries - 1)
				return
			}
			_ = captured
			if let pointer = self.lastPointerInWindow,
			   self.activeSeamDestination == .sidebar {
				_ = self.evaluateInternalDrag(atWindowPoint: pointer, now: CACurrentMediaTime())
			}
		}
		deferredResnapshotWorkItem = work
		DispatchQueue.main.async(execute: work)
	}

	private func scheduleFolderSpringLoad(folderID: UUID) {
		guard pendingSpringLoadFolderID != folderID else { return }
		cancelFolderSpringLoad()
		pendingSpringLoadFolderID = folderID
		let timer = Timer(timeInterval: SnapshotRevalidationTrigger.folderSpringLoadDelay, repeats: false) { [weak self] _ in
			self?.fireFolderSpringLoad(folderID: folderID)
		}
		RunLoop.main.add(timer, forMode: .common)
		folderSpringLoadTimer = timer
	}

	private func fireFolderSpringLoad(folderID: UUID) {
		folderSpringLoadTimer?.invalidate()
		folderSpringLoadTimer = nil
		guard pendingSpringLoadFolderID == folderID,
		      let sidebar,
		      sidebar.model.hasActiveDrag,
		      let node = sidebar.model.node(for: folderID),
		      node.kind == .folder,
		      node.isCollapsed else { return }
		pendingSpringLoadFolderID = nil
		sidebar.model.toggleFolderCollapsed(folderID)
		if let container = findOutlineContainer(in: sidebar) {
			container.syncFromModel(animated: false)
			container.layoutSubtreeIfNeeded()
		}
		sidebar.layoutHostedContentIfNeeded()
		sidebar.window?.layoutIfNeeded()
		_ = resnapshot(in: sidebar, trigger: .folderSpringLoad(folderID: folderID))
		scheduleDeferredResnapshot(in: sidebar, trigger: .folderSpringLoad(folderID: folderID))
	}

	func cancelFolderSpringLoad() {
		pendingSpringLoadFolderID = nil
		folderSpringLoadTimer?.invalidate()
		folderSpringLoadTimer = nil
	}

	// MARK: - Immutable DragPayload & Document-Space Snapshot Builder

	func buildImmutablePayload(for itemID: UUID, in model: SidebarViewModel) -> DragPayload {
		let record = model.snapshot.workspaceItems.first(where: { $0.id == itemID })
		let node = model.node(for: itemID)
		let kind = model.resolvedItemKind(for: itemID) ?? record?.kind ?? .tab
		let section = model.resolvedItemSection(for: itemID) ?? record?.section ?? .today
		let profileID = record?.profileID
			?? model.snapshot.activeProfile?.id
			?? model.snapshot.activeSpace?.profileID
			?? UUID()
		let spaceID = (section == .favorite) ? nil : (record?.spaceID ?? model.snapshot.activeSpaceID)
		let splitGroupID = node?.splitGroupID ?? record?.splitGroupID
		var descendants: Set<UUID> = []
		if kind == .folder, let node {
			collectDescendants(of: node, into: &descendants)
		}
		return DragPayload(
			itemID: itemID, itemKind: kind, sourceProfileID: profileID,
			sourceSpaceID: spaceID, sourceSection: section,
			sourceSplitGroupID: splitGroupID, descendantIDs: descendants
		)
	}

	private func collectDescendants(of node: SidebarTreeNode, into set: inout Set<UUID>) {
		for child in node.children {
			set.insert(child.id)
			if !child.children.isEmpty { collectDescendants(of: child, into: &set) }
		}
	}

	func captureRestingSnapshot(in sidebar: SidebarContainerView, trigger: SnapshotRevalidationTrigger?) -> RestingGeometrySnapshot {
		let model = sidebar.model
		let height = sidebar.bounds.height
		let profileID = model.snapshot.activeProfile?.id ?? model.snapshot.activeSpace?.profileID ?? UUID()
		let spaceID = model.snapshot.activeSpaceID

		let favView = findLiveFavoritesView(in: sidebar)
		let favSlots = favView?.favoriteSlotGeometries(inTopDownSuperviewHeight: height) ?? []
		let emptyFavRect: CGRect? = (model.favorites.isEmpty && model.shouldShowEmptyFavoritesDropZone)
			? (favView.flatMap { $0.bounds.height > 1 ? topDownRect(of: $0, in: sidebar) : nil }
				?? CGRect(x: FavoritesCollectionView.horizontalPadding, y: SidebarHeaderView.height, width: max(1, sidebar.bounds.width - FavoritesCollectionView.horizontalPadding * 2), height: FavoritesCollectionView.emptyDropZoneHeight))
			: nil

		let headerView = findLiveSpaceHeaderView(in: sidebar)
		let headerRect = headerView.flatMap { $0.isHeaderVisible ? topDownRect(of: $0, in: sidebar) : nil }
			?? model.spaceHeaderFrameInSidebar

		var treeRows: [RestingGeometrySnapshot.TreeDocumentRowGeometry] = []
		var dividerRect: CGRect?
		if let container = findOutlineContainer(in: sidebar) {
			let scrollTopDown = topDownRect(of: container.scrollView, in: sidebar)
			let extracted = container.outlineView.documentRowGeometries(originX: scrollTopDown.minX, topOffsetY: scrollTopDown.minY)
			treeRows = extracted.rows
			dividerRect = extracted.dividerRect
		}

		let spaceSlots = sidebar.spaceBarView.spaceBarSlotGeometries(inTopDownSuperviewHeight: height)
		let nextRevision = (activeSnapshot?.revision ?? 0) &+ 1

		return RestingGeometrySnapshot(
			revision: nextRevision, activeProfileID: profileID, activeSpaceID: spaceID,
			lastResnapshotTrigger: trigger, favoritesRects: favSlots,
			emptyFavoritesZoneRect: emptyFavRect, spaceHeaderRect: headerRect,
			treeDocumentRows: treeRows, dividerRect: dividerRect, spaceBarSlots: spaceSlots
		)
	}

	// MARK: - DisplayLink Edge Auto-Scroll (28pt band, 40...360 pt/s)

	static func autoScrollVelocity(pointerTopDownY: CGFloat, scrollViewportRect: CGRect) -> CGFloat {
		let band = autoScrollEdgeBandHeight
		guard scrollViewportRect.height > band * 2 else { return 0 }
		let distTop = pointerTopDownY - scrollViewportRect.minY
		if distTop >= 0 && distTop < band {
			let frac = 1.0 - (distTop / band)
			return -(autoScrollMinSpeed + (autoScrollMaxSpeed - autoScrollMinSpeed) * frac)
		}
		let distBottom = scrollViewportRect.maxY - pointerTopDownY
		if distBottom >= 0 && distBottom < band {
			let frac = 1.0 - (distBottom / band)
			return autoScrollMinSpeed + (autoScrollMaxSpeed - autoScrollMinSpeed) * frac
		}
		return 0
	}

	private func updateAutoScrollState(pointerTopDownY: CGFloat, scrollViewportRect: CGRect) {
		let velocity = Self.autoScrollVelocity(pointerTopDownY: pointerTopDownY, scrollViewportRect: scrollViewportRect)
		guard abs(velocity) > 0.1 else {
			stopAutoScroll()
			return
		}
		startAutoScrollIfNeeded()
	}

	private func startAutoScrollIfNeeded() {
		guard autoScrollDisplayLink == nil,
		      let sidebar,
		      NSApp.activationPolicy() != .prohibited,
		      sidebar.window?.screen != nil else { return }
		lastAutoScrollTickTime = CACurrentMediaTime()
		let link = sidebar.displayLink(target: self, selector: #selector(handleAutoScrollTick))
		link.add(to: .main, forMode: .common)
		autoScrollDisplayLink = link
	}

	func stopAutoScroll() {
		autoScrollDisplayLink?.invalidate()
		autoScrollDisplayLink = nil
		lastAutoScrollTickTime = 0
	}

	@objc private func handleAutoScrollTick() {
		guard let sidebar, let pointerInWindow = lastPointerInWindow,
		      let container = findOutlineContainer(in: sidebar) else {
			stopAutoScroll(); return
		}
		let now = CACurrentMediaTime()
		let dt = min(0.05, max(0.001, now - lastAutoScrollTickTime))
		lastAutoScrollTickTime = now

		let local = sidebar.convert(pointerInWindow, from: nil)
		let topDownY = max(0, sidebar.bounds.height - local.y)
		let scrollRect = topDownRect(of: container.scrollView, in: sidebar)
		let velocity = Self.autoScrollVelocity(pointerTopDownY: topDownY, scrollViewportRect: scrollRect)
		guard abs(velocity) > 0.1 else { stopAutoScroll(); return }

		let clipView = container.scrollView.contentView
		let docHeight = container.outlineView.bounds.height
		let maxY = max(0, docHeight - clipView.bounds.height)
		let nextY = min(maxY, max(0, clipView.bounds.origin.y + velocity * CGFloat(dt)))
		if abs(nextY - clipView.bounds.origin.y) > 0.1 {
			clipView.scroll(to: NSPoint(x: 0, y: nextY))
			container.scrollView.reflectScrolledClipView(clipView)
			_ = evaluateInternalDrag(atWindowPoint: pointerInWindow, now: now)
		}
	}

	// MARK: - Helpers & Translation

	static func toSidebarDropTarget(_ target: EvaluatedDropTarget) -> SidebarDropTarget {
		switch target {
		case .favoriteBefore(let id), .rowBefore(let id): return .before(id)
		case .favoriteAfter(let id), .rowAfter(let id): return .after(id)
		case .favoriteAppend: return .endOfSection(.favorite, parentFolderID: nil)
		case .spaceHeader: return .spaceHeader
		case .intoFolder(let id): return .intoFolder(id)
		case .rowSplit(let targetID, _, let slotIndex): return .splitAt(targetID: targetID, slotIndex: slotIndex)
		case .sectionEnd(let section, let parentID): return .endOfSection(section, parentFolderID: parentID)
		case .spaceIcon(let spaceID, _, _): return .spaceSwitcher(spaceID)
		case .stageSplit(let paneID, _): return .splitWith(paneID)
		}
	}

	static func lastSplitMemberID(for itemID: UUID, in model: SidebarViewModel) -> UUID {
		guard let node = model.node(for: itemID),
		      let groupID = node.splitGroupID else {
			return itemID
		}
		func findMembers(in nodes: [SidebarTreeNode]) -> [SidebarTreeNode]? {
			let direct = nodes.filter { $0.kind == .tab && $0.splitGroupID == groupID }
			if direct.count >= 2 { return direct }
			for child in nodes where !child.children.isEmpty {
				if let found = findMembers(in: child.children) { return found }
			}
			return nil
		}
		let rootNodes = node.section == .pinned ? model.snapshot.pinnedNodes : model.snapshot.todayNodes
		guard let members = findMembers(in: rootNodes),
		      let last = members.sorted(by: { lhs, rhs in
		      	let lo = lhs.splitOrder ?? Int.max
		      	let ro = rhs.splitOrder ?? Int.max
		      	if lo != ro { return lo < ro }
		      	return lhs.id.uuidString < rhs.id.uuidString
		      }).last else {
			return itemID
		}
		return last.id
	}

	static func toSidebarDropTarget(
		_ target: EvaluatedDropTarget,
		in model: SidebarViewModel
	) -> SidebarDropTarget {
		if case .rowAfter(let id) = target {
			return .after(lastSplitMemberID(for: id, in: model))
		}
		return toSidebarDropTarget(target)
	}

	/// Maps an evaluated target for live sidebar cell highlighting while preserving exact
	/// split-slot indices (`slotIndex == 0` for left-22% split, `slotIndex != 0` for right)
	/// and resolving `.rowAfter` on multi-pane split rows to the last member of the split group.
	static func toSidebarDisplayDropTarget(
		_ target: EvaluatedDropTarget,
		in model: SidebarViewModel
	) -> SidebarDropTarget {
		toSidebarDropTarget(target, in: model)
	}

	static func extractExternalURLString(from pasteboard: NSPasteboard) -> String? {
		if let urlStr = pasteboard.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   let parsed = URL(string: urlStr),
		   let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https" {
			return parsed.absoluteString
		}
		if let raw = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   let parsed = URL(string: raw),
		   let scheme = parsed.scheme?.lowercased(), (scheme == "http" || scheme == "https"),
		   parsed.host != nil {
			return parsed.absoluteString
		}
		return nil
	}

	private func isPointInEmptyFavoritesRevealBand(_ topDownPoint: CGPoint, snapshot: RestingGeometrySnapshot) -> Bool {
		if topDownPoint.y <= SidebarHeaderView.height { return true }
		if let header = snapshot.spaceHeaderRect,
		   header.contains(topDownPoint),
		   (topDownPoint.y - header.minY) <= SpaceHeaderView.emptyFavoritesTopTriggerHeight {
			return true
		}
		return false
	}

	private func topDownRect(of view: NSView, in sidebar: SidebarContainerView) -> CGRect {
		let r = sidebar.convert(view.bounds, from: view)
		return CGRect(x: r.minX, y: max(0, sidebar.bounds.height - r.maxY), width: r.width, height: r.height)
	}

	private func findOutlineContainer(in sidebar: SidebarContainerView) -> SidebarOutlineContainerView? {
		findLiveSubview(ofType: SidebarOutlineContainerView.self, in: sidebar) { view in
			view.outlineView.model === sidebar.model && view.outlineView.model?.isFrozenSnapshot != true
		} ?? findLiveSubview(ofType: SidebarOutlineContainerView.self, in: sidebar) { view in
			view.outlineView.model?.isFrozenSnapshot != true
		}
	}

	private func findLiveFavoritesView(in sidebar: SidebarContainerView) -> FavoritesCollectionView? {
		findLiveSubview(ofType: FavoritesCollectionView.self, in: sidebar) { view in
			view.model === sidebar.model && view.model?.isFrozenSnapshot != true
		} ?? findLiveSubview(ofType: FavoritesCollectionView.self, in: sidebar) { view in
			view.model?.isFrozenSnapshot != true
		}
	}

	private func findLiveSpaceHeaderView(in sidebar: SidebarContainerView) -> SpaceHeaderView? {
		findLiveSubview(ofType: SpaceHeaderView.self, in: sidebar) { view in
			!view.isOutgoingTransition && view.model === sidebar.model && view.model?.isFrozenSnapshot != true
		} ?? findLiveSubview(ofType: SpaceHeaderView.self, in: sidebar) { view in
			!view.isOutgoingTransition && view.model?.isFrozenSnapshot != true
		}
	}

	private func findLiveSubview<T: NSView>(
		ofType type: T.Type,
		in root: NSView,
		matching predicate: (T) -> Bool
	) -> T? {
		if let match = root as? T, !match.isHidden, predicate(match) { return match }
		for sub in root.subviews.reversed() {
			if let found = findLiveSubview(ofType: type, in: sub, matching: predicate) { return found }
		}
		return nil
	}
}
