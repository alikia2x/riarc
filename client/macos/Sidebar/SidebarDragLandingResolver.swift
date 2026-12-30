import AppKit

// MARK: - Post-Commit Landing & Snap-Back Geometry Resolution

enum SidebarDragLandingResolver {
	struct PostDropSectionMetrics: Equatable {
		let favoritesOriginY: CGFloat
		let spaceHeaderFrame: CGRect?
		let tabListOriginY: CGFloat
		let tabListViewportBottomY: CGFloat
	}

	static func postDropSectionMetrics(
		snapshot: SidebarSnapshot,
		sidebarWidth: CGFloat,
		sidebarHeight: CGFloat,
		isSpaceHeaderHidden: Bool = false
	) -> PostDropSectionMetrics {
		let clampedWidth = max(1, sidebarWidth)
		let favoritesOriginY = SidebarHeaderView.height
		let favoritesHeight: CGFloat
		if snapshot.favorites.isEmpty {
			favoritesHeight = 0
		} else {
			let gridWidth = max(1, clampedWidth - FavoritesCollectionView.horizontalPadding * 2)
			favoritesHeight = FavoritesCollectionView.gridHeight(
				for: snapshot.favorites.count,
				containerWidth: gridWidth
			) + FavoritesCollectionView.bottomPadding
		}
		let spaceHeaderOriginY = favoritesOriginY + favoritesHeight
		let showsSpaceHeader = snapshot.activeSpace != nil && !isSpaceHeaderHidden
		let spaceHeaderHeight: CGFloat = showsSpaceHeader ? SpaceHeaderView.rowHeight : 0
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let spaceHeaderFrame: CGRect? = showsSpaceHeader
			? CGRect(x: outerPad, y: spaceHeaderOriginY, width: max(1, clampedWidth - outerPad * 2), height: spaceHeaderHeight)
			: nil
		let tabListOriginY = spaceHeaderOriginY + spaceHeaderHeight + 2
		let tabListViewportBottomY = max(tabListOriginY, sidebarHeight - SpaceBarView.height)
		return PostDropSectionMetrics(
			favoritesOriginY: favoritesOriginY,
			spaceHeaderFrame: spaceHeaderFrame,
			tabListOriginY: tabListOriginY,
			tabListViewportBottomY: tabListViewportBottomY
		)
	}

	static func resolveLandingTarget(
		for event: SidebarCommittedDropEvent,
		in sidebar: SidebarContainerView,
		currentStyle: SidebarDragPreviewStyle,
		presented: Bool
	) -> DragPreviewLandingTarget? {
		guard let window = sidebar.window, window.isVisible else { return nil }
		let model = sidebar.model
		let isHeaderHidden = model.snapshot.activeSpace.map { model.isSpaceHeaderHidden($0.id) } ?? false
		let metrics = postDropSectionMetrics(
			snapshot: model.snapshot,
			sidebarWidth: sidebar.bounds.width,
			sidebarHeight: sidebar.bounds.height,
			isSpaceHeaderHidden: isHeaderHidden
		)

		// 1. Cross-space drop onto an inactive Space switcher icon absorbs into that icon.
		if case .sidebar(.spaceSwitcher(let targetSpaceID)) = event.kind,
		   targetSpaceID != model.snapshot.activeSpaceID {
			if let target = resolveSpaceSwitcherAnchorTarget(
				spaceID: targetSpaceID,
				style: currentStyle,
				in: sidebar,
				presented: presented
			) {
				return target
			}
		}

		// 2. Drop directly into a collapsed folder absorbs into that folder row.
		if case .sidebar(.intoFolder(let folderID)) = event.kind,
		   let folder = model.node(for: folderID),
		   folder.kind == .folder,
		   folder.isCollapsed {
			if let target = resolveFolderAnchorTarget(
				folderID: folderID,
				metrics: metrics,
				style: currentStyle == .folderPill ? .folderPill : .tabPill,
				in: sidebar,
				presented: presented
			) {
				return target
			}
		}

		// 3. Visible landed item inside the presented sidebar (Favorite, Tab, Folder, or Split segment).
		if presented,
		   let visibleTarget = resolveVisibleItemLandingTarget(
		   	for: event.itemID,
		   	in: sidebar,
		   	metrics: metrics,
		   	presented: presented
		   ) {
			return visibleTarget
		}

		// 4. Item landed in a collapsed ancestor folder.
		if presented,
		   let collapsedFolderID = model.collapsedAncestorFolderID(for: event.itemID),
		   let target = resolveFolderAnchorTarget(
		   	folderID: collapsedFolderID,
		   	metrics: metrics,
		   	style: currentStyle == .folderPill ? .folderPill : .tabPill,
		   	in: sidebar,
		   	presented: presented
		   ) {
			return target
		}

		// 5. Stage split drop while sidebar is hidden or split row is off-screen.
		if case .stageSplit(let fallbackScreenRect) = event.kind,
		   let stageRect = fallbackScreenRect,
		   stageRect.width > 0,
		   stageRect.height > 0 {
			let pillMetrics = DragPreviewOverlay.metrics(
				for: .splitHalf,
				sidebarWidth: sidebar.bounds.width,
				favoriteCount: model.favorites.count,
				isDraggedFavorite: false
			)
			let centeredRect = NSRect(
				x: stageRect.midX - pillMetrics.width * 0.5,
				y: stageRect.midY - pillMetrics.height * 0.5,
				width: pillMetrics.width,
				height: pillMetrics.height
			)
			return DragPreviewLandingTarget(
				frameInScreen: centeredRect,
				mode: .absorbIntoAnchor(style: .splitHalf, cornerRadius: pillMetrics.cornerRadius, targetScale: 0.86)
			)
		}

		// 6. Pinning via Space header when pinned section is collapsed or index 0 is off-screen.
		if presented,
		   case .sidebar(.spaceHeader) = event.kind,
		   let headerRect = metrics.spaceHeaderFrame ?? model.spaceHeaderFrameInSidebar,
		   let screenRect = sidebar.screenRect(fromSidebarRootRect: headerRect) {
			let style: SidebarDragPreviewStyle = currentStyle == .folderPill ? .folderPill : .tabPill
			return DragPreviewLandingTarget(
				frameInScreen: screenRect,
				mode: .absorbIntoAnchor(style: style, cornerRadius: SidebarAppearance.rowRadius, targetScale: 0.58)
			)
		}

		// 7. Item moved into another Space (not visible in active Space).
		if presented,
		   let targetSpaceID = model.snapshot.workspaceItems.first(where: { $0.id == event.itemID })?.spaceID,
		   targetSpaceID != model.snapshot.activeSpaceID,
		   let target = resolveSpaceSwitcherAnchorTarget(
		   	spaceID: targetSpaceID,
		   	style: currentStyle,
		   	in: sidebar,
		   	presented: presented
		   ) {
			return target
		}

		// 8. Scrolled off-screen in active Space: glide cleanly to nearest viewport scroll edge.
		if presented,
		   let layout = SidebarOutlineNodeStore.resolvedItemLayout(
		   	for: event.itemID,
		   	in: model,
		   	sidebarWidth: sidebar.bounds.width
		   ) {
			let rawTop = metrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY
			let clampedTop: CGFloat = rawTop < metrics.tabListOriginY
				? (metrics.tabListOriginY + 2)
				: max(metrics.tabListOriginY + 2, metrics.tabListViewportBottomY - layout.rectInTabListContent.height - 2)
			let edgeRect = CGRect(
				x: layout.rectInTabListContent.minX,
				y: clampedTop,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			if let screenRect = sidebar.screenRect(fromSidebarRootRect: edgeRect) {
				return DragPreviewLandingTarget(
					frameInScreen: screenRect,
					mode: .absorbIntoAnchor(style: layout.style, cornerRadius: layout.cornerRadius, targetScale: 0.74)
				)
			}
		}

		// 9. Pinned section collapsed fallback.
		if presented,
		   model.snapshot.isPinnedSectionCollapsed,
		   let headerRect = metrics.spaceHeaderFrame ?? model.spaceHeaderFrameInSidebar,
		   let screenRect = sidebar.screenRect(fromSidebarRootRect: headerRect) {
			let style: SidebarDragPreviewStyle = currentStyle == .folderPill ? .folderPill : .tabPill
			return DragPreviewLandingTarget(
				frameInScreen: screenRect,
				mode: .absorbIntoAnchor(style: style, cornerRadius: SidebarAppearance.rowRadius, targetScale: 0.58)
			)
		}

		return nil
	}

	static func resolveVisibleItemLandingTarget(
		for itemID: UUID,
		in sidebar: SidebarContainerView,
		metrics: PostDropSectionMetrics? = nil,
		presented: Bool
	) -> DragPreviewLandingTarget? {
		guard presented, let window = sidebar.window, window.isVisible else { return nil }
		let model = sidebar.model
		let isHeaderHidden = model.snapshot.activeSpace.map { model.isSpaceHeaderHidden($0.id) } ?? false
		let resolvedMetrics = metrics ?? postDropSectionMetrics(
			snapshot: model.snapshot,
			sidebarWidth: sidebar.bounds.width,
			sidebarHeight: sidebar.bounds.height,
			isSpaceHeaderHidden: isHeaderHidden
		)
		let isHighlightedActive = model.snapshot.activeItemID == itemID
			&& model.snapshot.commandBarFocusTarget != .newTab

		if let favIndex = model.favorites.firstIndex(where: { $0.id == itemID }) {
			let gridWidth = max(1, sidebar.bounds.width - FavoritesCollectionView.horizontalPadding * 2)
			let slots = FavoritesCollectionView.slotFrames(count: model.favorites.count, containerWidth: gridWidth)
			if favIndex < slots.count {
				let slot = slots[favIndex]
				let rectInRoot = CGRect(
					x: FavoritesCollectionView.horizontalPadding + slot.minX,
					y: resolvedMetrics.favoritesOriginY + slot.minY,
					width: slot.width,
					height: slot.height
				)
				if let screenRect = sidebar.screenRect(fromSidebarRootRect: rectInRoot) {
					return DragPreviewLandingTarget(
						frameInScreen: screenRect,
						mode: .landOnItem(
							itemID: itemID,
							style: .favoriteTile,
							cornerRadius: SidebarAppearance.favoriteTileRadius,
							depth: 0
						),
						restingChrome: .favoriteTile(isActive: isHighlightedActive)
					)
				}
			}
		}

		if let layout = SidebarOutlineNodeStore.resolvedItemLayout(
			for: itemID,
			in: model,
			sidebarWidth: sidebar.bounds.width
		) {
			let rectInRoot = CGRect(
				x: layout.rectInTabListContent.minX,
				y: resolvedMetrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			let isWithinViewport = rectInRoot.midY >= resolvedMetrics.tabListOriginY - 8
				&& rectInRoot.midY <= resolvedMetrics.tabListViewportBottomY + 8
			if isWithinViewport, let screenRect = sidebar.screenRect(fromSidebarRootRect: rectInRoot) {
				let restingChrome: DragPreviewLandingChrome = {
					switch layout.style {
					case .folderPill: return .transparentRow
					case .tabPill, .splitHalf: return isHighlightedActive ? .activeTabRow : .transparentRow
					case .favoriteTile: return .favoriteTile(isActive: isHighlightedActive)
					}
				}()
				return DragPreviewLandingTarget(
					frameInScreen: screenRect,
					mode: .landOnItem(
						itemID: itemID,
						style: layout.style,
						cornerRadius: layout.cornerRadius,
						depth: layout.depth
					),
					restingChrome: restingChrome
				)
			}
		}

		return nil
	}

	private static func resolveFolderAnchorTarget(
		folderID: UUID,
		metrics: PostDropSectionMetrics,
		style: SidebarDragPreviewStyle,
		in sidebar: SidebarContainerView,
		presented: Bool
	) -> DragPreviewLandingTarget? {
		guard presented else { return nil }
		let model = sidebar.model
		let rectInRoot: CGRect?
		if let layout = SidebarOutlineNodeStore.resolvedItemLayout(
			for: folderID,
			in: model,
			sidebarWidth: sidebar.bounds.width
		) {
			let candidate = CGRect(
				x: layout.rectInTabListContent.minX,
				y: metrics.tabListOriginY + layout.rectInTabListContent.minY - model.tabListScrollOffsetY,
				width: layout.rectInTabListContent.width,
				height: layout.rectInTabListContent.height
			)
			rectInRoot = (candidate.midY >= metrics.tabListOriginY - 8 && candidate.midY <= metrics.tabListViewportBottomY + 8)
				? candidate
				: nil
		} else {
			rectInRoot = model.folderRowFramesInSidebar[folderID]
		}
		guard let rectInRoot, let screenRect = sidebar.screenRect(fromSidebarRootRect: rectInRoot) else {
			return nil
		}
		return DragPreviewLandingTarget(
			frameInScreen: screenRect,
			mode: .absorbIntoAnchor(style: style, cornerRadius: SidebarAppearance.rowRadius, targetScale: 0.58)
		)
	}

	private static func resolveSpaceSwitcherAnchorTarget(
		spaceID: UUID,
		style: SidebarDragPreviewStyle,
		in sidebar: SidebarContainerView,
		presented: Bool
	) -> DragPreviewLandingTarget? {
		guard presented else { return nil }
		let rawRect = sidebar.model.spaceSwitcherButtonFramesInSidebar[spaceID]
			?? CGRect(x: max(12, sidebar.bounds.midX - 12), y: max(0, sidebar.bounds.height - 30), width: 24, height: 24)
		let minVisibleX: CGFloat = 38
		let maxVisibleX: CGFloat = max(minVisibleX, sidebar.bounds.width - 38 - rawRect.width)
		let clampedRect = CGRect(
			x: min(maxVisibleX, max(minVisibleX, rawRect.minX)),
			y: rawRect.minY,
			width: rawRect.width,
			height: rawRect.height
		)
		guard let screenRect = sidebar.screenRect(fromSidebarRootRect: clampedRect) else { return nil }
		return DragPreviewLandingTarget(
			frameInScreen: screenRect,
			mode: .absorbIntoAnchor(
				style: style,
				cornerRadius: 7,
				targetScale: style == .favoriteTile ? 0.36 : 0.28
			)
		)
	}
}
