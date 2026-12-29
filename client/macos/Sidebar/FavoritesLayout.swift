import AppKit

enum FavoriteGridSlot: Identifiable {
	case item(SidebarFavoriteItem, isDraggedPlaceholder: Bool = false)
	case placeholder(SidebarDropTarget)

	var id: String {
		switch self {
		case .item(let fav, _):
			return fav.id.uuidString
		case .placeholder:
			return "favorite-drop-placeholder"
		}
	}
}

// MARK: - Strict Max-3-Column Favorites Layout Math & NSDraggingDestination

extension FavoritesCollectionView {
	static let gridColumnCount = 3
	static let horizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let bottomPadding: CGFloat = 8
	static let emptyDropZoneHeight: CGFloat = 96
	static let oneColumnMaxWidth: CGFloat = 120
	static let twoColumnMaxWidth: CGFloat = 210
	static let dragStartThreshold: CGFloat = 4.0

	static func preferredHeight(for model: SidebarViewModel, totalWidth: CGFloat) -> CGFloat {
		if model.favorites.isEmpty {
			return model.shouldShowEmptyFavoritesDropZone ? (emptyDropZoneHeight + bottomPadding) : 0
		}
		let innerWidth = max(1, totalWidth - horizontalPadding * 2)
		let slots = displaySlots(
			favorites: model.favorites,
			draggedItemID: model.hasActiveDrag ? model.draggedItemID : nil,
			dropTarget: model.dropTarget
		)
		return gridHeight(for: slots.count, containerWidth: innerWidth) + bottomPadding
	}

	static func slotFrames(count: Int, containerWidth: CGFloat) -> [CGRect] {
		guard count > 0 else { return [] }
		let width = max(1, containerWidth)
		let columns = columnCount(for: count, containerWidth: width)
		let spacing = SidebarAppearance.favoriteGridSpacing
		let tileHeight = SidebarAppearance.favoriteTileHeight
		let tileWidth = max(1, (width - CGFloat(max(0, columns - 1)) * spacing) / CGFloat(max(1, columns)))
		return (0..<count).map { index in
			let row = index / columns
			let col = index % columns
			return CGRect(
				x: CGFloat(col) * (tileWidth + spacing),
				y: CGFloat(row) * (tileHeight + spacing),
				width: tileWidth,
				height: tileHeight
			)
		}
	}

	static func gridHeight(for count: Int, containerWidth: CGFloat) -> CGFloat {
		guard count > 0 else { return 0 }
		let columns = columnCount(for: count, containerWidth: max(1, containerWidth))
		let rows = (count + columns - 1) / max(1, columns)
		let spacing = SidebarAppearance.favoriteGridSpacing
		return CGFloat(rows) * SidebarAppearance.favoriteTileHeight + CGFloat(max(0, rows - 1)) * spacing
	}

	static func columnCount(for containerWidth: CGFloat) -> Int {
		if containerWidth < oneColumnMaxWidth { return 1 }
		if containerWidth < twoColumnMaxWidth { return 2 }
		return gridColumnCount
	}

	static func columnCount(for itemCount: Int, containerWidth: CGFloat) -> Int {
		guard itemCount > 0 else { return 1 }
		let widthCapacity = columnCount(for: containerWidth)
		if widthCapacity <= 1 || itemCount == 1 { return 1 }
		let minRows = (itemCount + widthCapacity - 1) / widthCapacity
		return max(1, min(gridColumnCount, (itemCount + minRows - 1) / minRows))
	}

	static func dropTarget(
		at location: CGPoint,
		containerWidth: CGFloat,
		favorites: [SidebarFavoriteItem],
		draggedItemID: UUID?
	) -> SidebarDropTarget {
		let remaining = favorites.filter { $0.id != draggedItemID }
		guard !remaining.isEmpty else {
			return .endOfSection(.favorite, parentFolderID: nil)
		}
		let totalSlots = remaining.count + 1
		let columns = columnCount(for: totalSlots, containerWidth: containerWidth)
		let spacing = SidebarAppearance.favoriteGridSpacing
		let rowStride = SidebarAppearance.favoriteTileHeight + spacing
		let colStride = max(1, (containerWidth + spacing) / CGFloat(columns))
		let row = max(0, Int(floor((location.y + spacing / 2) / rowStride)))
		let col = max(0, min(columns - 1, Int(floor((location.x + spacing / 2) / colStride))))
		let slotIndex = max(0, min(remaining.count, row * columns + col))
		if slotIndex < remaining.count {
			return .before(remaining[slotIndex].id)
		}
		return .endOfSection(.favorite, parentFolderID: nil)
	}

	static func displaySlots(
		favorites: [SidebarFavoriteItem],
		draggedItemID: UUID?,
		dropTarget: SidebarDropTarget?
	) -> [FavoriteGridSlot] {
		guard let dropTarget else {
			return favorites.map { .item($0, isDraggedPlaceholder: false) }
		}
		let favoriteIDs = Set(favorites.map(\.id))
		let isTargetingFavorites: Bool
		switch dropTarget {
		case .before(let id), .after(let id):
			isTargetingFavorites = favoriteIDs.contains(id)
		case .endOfSection(.favorite, _):
			isTargetingFavorites = true
		default:
			isTargetingFavorites = false
		}
		guard isTargetingFavorites else {
			return favorites.map { .item($0, isDraggedPlaceholder: false) }
		}

		let draggedFavorite = draggedItemID.flatMap { id in
			favorites.first(where: { $0.id == id })
		}
		let remaining = favorites.filter { $0.id != draggedItemID }
		var slots: [FavoriteGridSlot] = remaining.map { .item($0, isDraggedPlaceholder: false) }
		let insertIndex: Int
		switch dropTarget {
		case .before(let targetID):
			insertIndex = remaining.firstIndex(where: { $0.id == targetID }) ?? remaining.count
		case .after(let targetID):
			insertIndex = remaining.firstIndex(where: { $0.id == targetID }).map { $0 + 1 } ?? remaining.count
		case .endOfSection(.favorite, _):
			insertIndex = remaining.count
		default:
			insertIndex = remaining.count
		}
		let clampedIndex = max(0, min(insertIndex, slots.count))
		if let draggedFavorite {
			slots.insert(.item(draggedFavorite, isDraggedPlaceholder: true), at: clampedIndex)
		} else {
			slots.insert(.placeholder(dropTarget), at: clampedIndex)
		}
		return slots
	}

	// MARK: - NSDraggingDestination

	override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
		updateDragTarget(for: sender)
	}

	override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
		updateDragTarget(for: sender)
	}

	override func draggingExited(_ sender: NSDraggingInfo?) {
		model?.favoritesGridDragExited()
	}

	override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
		model?.isDraggedItemTab == true
	}

	override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard let model, model.isDraggedItemTab else { return false }
		let fallback = model.isTargetingFavorites ? model.dropTarget : nil
		let target = resolvedDropTarget(forWindowPoint: sender.draggingLocation) ?? fallback
		return model.performInProcessDrop(target: target)
	}

	private func updateDragTarget(for sender: NSDraggingInfo) -> NSDragOperation {
		guard let model, model.isDraggedItemTab else { return [] }
		model.favoritesGridDragUpdated(target: resolvedDropTarget(forWindowPoint: sender.draggingLocation))
		return .move
	}

	private func resolvedDropTarget(forWindowPoint locationInWindow: NSPoint) -> SidebarDropTarget? {
		guard let model, let draggedID = model.draggedItemID, model.hasActiveDrag else { return nil }
		let local = convert(locationInWindow, from: nil)
		let adjusted = CGPoint(x: max(0, local.x - Self.horizontalPadding), y: max(0, local.y))
		let candidate = Self.dropTarget(
			at: adjusted,
			containerWidth: containerWidth,
			favorites: model.favorites,
			draggedItemID: draggedID
		)
		return model.canDrop(draggedID, at: candidate) ? candidate : nil
	}

	// MARK: - Direct Mouse Tracking (No super.mouseDown Modal Loop)

	override func mouseDown(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if event.modifierFlags.contains(.control) {
			if let hit = tileView(at: localPoint), let item = hit.item, !hit.isPlaceholderSlot,
			   let menu = menuController.buildContextMenu(for: item, anchorView: hit, in: self) {
				NSMenu.popUpContextMenu(menu, with: event, for: hit)
			}
			return
		}
		handleLeftMouseDown(at: localPoint, clickCount: event.clickCount, modifierFlags: event.modifierFlags)
	}

	override func mouseDragged(with event: NSEvent) {
		handleLeftMouseDragged(to: convert(event.locationInWindow, from: nil))
	}

	override func mouseUp(with event: NSEvent) {
		handleLeftMouseUp(
			at: convert(event.locationInWindow, from: nil),
			clickCount: event.clickCount,
			modifierFlags: event.modifierFlags
		)
	}

	override func otherMouseDown(with event: NSEvent) {
		if handleMiddleMouseDown(at: convert(event.locationInWindow, from: nil), buttonNumber: event.buttonNumber) {
			return
		}
		super.otherMouseDown(with: event)
	}

	override func otherMouseUp(with event: NSEvent) {
		if handleMiddleMouseUp(at: convert(event.locationInWindow, from: nil), buttonNumber: event.buttonNumber) {
			return
		}
		super.otherMouseUp(with: event)
	}

	override func menu(for event: NSEvent) -> NSMenu? {
		let localPoint = convert(event.locationInWindow, from: nil)
		guard let hit = tileView(at: localPoint), let item = hit.item, !hit.isPlaceholderSlot else { return nil }
		return menuController.buildContextMenu(for: item, anchorView: hit, in: self)
	}

	@discardableResult
	func handleLeftMouseDown(
		at localPoint: NSPoint,
		clickCount: Int = 1,
		modifierFlags: NSEvent.ModifierFlags = []
	) -> Bool {
		pendingLeftClick = nil
		guard let hit = tileView(at: localPoint), !hit.isPlaceholderSlot, let item = hit.item else { return false }
		if hit.isPointInMuteButton(hit.convert(localPoint, from: self)) { return false }
		pendingLeftClick = PendingLeftClick(
			itemID: item.id, downPoint: localPoint, clickCount: clickCount,
			modifierFlags: modifierFlags, exceededDragThreshold: false
		)
		return true
	}

	func handleLeftMouseDragged(to localPoint: NSPoint) {
		guard var pending = pendingLeftClick else { return }
		if hypot(localPoint.x - pending.downPoint.x, localPoint.y - pending.downPoint.y) >= Self.dragStartThreshold {
			pending.exceededDragThreshold = true
			pendingLeftClick = pending
		}
	}

	@discardableResult
	func handleLeftMouseUp(
		at localPoint: NSPoint,
		clickCount: Int? = nil,
		modifierFlags: NSEvent.ModifierFlags? = nil
	) -> Bool {
		guard let pending = pendingLeftClick else { return false }
		pendingLeftClick = nil
		guard let model, !model.hasActiveDrag else { return false }
		let finalDistance = hypot(localPoint.x - pending.downPoint.x, localPoint.y - pending.downPoint.y)
		guard !pending.exceededDragThreshold && finalDistance < Self.dragStartThreshold else { return false }
		guard let hit = tileView(at: localPoint), hit.itemID == pending.itemID,
		      let item = hit.item, !hit.isPlaceholderSlot else { return false }

		let resolvedModifiers = modifierFlags ?? pending.modifierFlags
		let resolvedClickCount = max(pending.clickCount, clickCount ?? pending.clickCount)
		if resolvedModifiers.contains(.option) {
			model.openInSplitView(item.id)
			return true
		}
		if resolvedModifiers.contains(.shift) {
			model.openInPeek(item.id)
			return true
		}
		let hasAnchor = !(item.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		if resolvedClickCount >= 2 && hasAnchor && item.isAwayFromAnchor {
			model.resetToAnchor(item.id)
		} else {
			model.selectItem(id: item.id)
		}
		return true
	}

	@discardableResult
	func handleMiddleMouseDown(at localPoint: NSPoint, buttonNumber: Int) -> Bool {
		guard buttonNumber == 2, let hit = tileView(at: localPoint),
		      !hit.isPlaceholderSlot, hit.item != nil else {
			pendingMiddleClickItemID = nil
			return false
		}
		pendingMiddleClickItemID = hit.itemID
		return true
	}

	@discardableResult
	func handleMiddleMouseUp(at localPoint: NSPoint, buttonNumber: Int) -> Bool {
		guard buttonNumber == 2, let pressedID = pendingMiddleClickItemID else {
			pendingMiddleClickItemID = nil
			return false
		}
		pendingMiddleClickItemID = nil
		guard let hit = tileView(at: localPoint), hit.itemID == pressedID, !hit.isPlaceholderSlot else { return false }
		model?.middleClickItem(id: pressedID)
		return true
	}
}
