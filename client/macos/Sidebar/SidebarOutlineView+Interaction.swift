import AppKit

// MARK: - SidebarOutlineView Direct Mouse Tracking, Context Menu & NSDraggingDestination

extension SidebarOutlineView {
	private var folderPreviewOverlay: SidebarFolderPreviewOverlayView? {
		(window?.contentView as? ArcLayoutContainerView)?.folderPreviewOverlay
	}

	override func mouseEntered(with event: NSEvent) {
		updateHover(at: convert(event.locationInWindow, from: nil))
	}

	override func mouseMoved(with event: NSEvent) {
		updateHover(at: convert(event.locationInWindow, from: nil))
	}

	override func mouseExited(with event: NSEvent) {
		let exitWindowPoint = event.locationInWindow
		let prevPoint = lastMouseWindowPoint
		lastMouseWindowPoint = nil
		if let overlay = folderPreviewOverlay,
		   overlay.isEffectivelyVisible {
			let sidebarRightEdgeX = (enclosingScrollView?.convert(enclosingScrollView!.bounds, to: nil).maxX)
				?? convert(bounds, to: nil).maxX
			let movingTowardCard = prevPoint.map {
				FolderHoverBridgeGeometry.isMovingTowardPreviewCard(
					from: $0,
					to: exitWindowPoint,
					sidebarRightEdgeX: sidebarRightEdgeX
				)
			} ?? false
			if overlay.isPointInExtendedTrackingRect(exitWindowPoint)
				|| overlay.containsWindowPoint(exitWindowPoint)
				|| movingTowardCard {
				clearHoverOnRow(hoveredRowIndex)
				hoveredRowIndex = -1
				model?.folderPreviewBridgeHoverChanged(true)
				scheduleBridgeHoldRecheck()
				return
			}
		}
		clearRowHover()
	}

	private func scheduleBridgeHoldRecheck() {
		bridgeHoldTimer?.invalidate()
		let timer = Timer(timeInterval: 0.18, repeats: false) { [weak self] _ in
			guard let self else { return }
			self.bridgeHoldTimer = nil
			self.model?.folderPreviewBridgeHoverChanged(false)
			self.syncHoverToCurrentMouseLocation(bypassBridge: true)
		}
		RunLoop.main.add(timer, forMode: .common)
		bridgeHoldTimer = timer
	}

	private func updateHover(at point: NSPoint, bypassBridge: Bool = false) {
		let windowPoint = convert(point, to: nil)
		let prevWindowPoint = lastMouseWindowPoint
		lastMouseWindowPoint = windowPoint

		let r = row(at: point)
		if r != hoveredRowIndex {
			clearHoverOnRow(hoveredRowIndex)
			hoveredRowIndex = r
		}
		var nextFolderID: UUID?
		if r >= 0, let item = item(atRow: r) as? OutlineRowItem,
		   let cell = view(atColumn: 0, row: r, makeIfNecessary: false) {
			let inCell = cell.convert(point, from: self)
			switch item.node {
			case .tab:
				(cell as? SidebarTabRowCellView)?.updatePointerHover(isRowHovered: true, pointInCell: inCell)
			case .folder(let folderNode):
				(cell as? SidebarFolderRowCellView)?.setRowHovered(true)
				if folderNode.isCollapsed && activeInlineRenameItemID != folderNode.id {
					nextFolderID = folderNode.id
				}
			case .splitGroup:
				(cell as? SidebarSplitRowCellView)?.updatePointerHover(pointInCell: inCell)
			case .newTabButton:
				if let model {
					(cell as? SidebarNewTabRowCellView)?.configure(context: cachedContext ?? makeRenderContext(for: model), isHovered: true)
				}
			case .sectionDivider:
				(cell as? SidebarSectionDividerCellView)?.updatePointerHover(pointInCell: inCell)
			}
		}

		if let preview = model?.hoveredFolderPreview {
			if nextFolderID == preview.folderID {
				bridgeApexInWindow = windowPoint
				folderPreviewOverlay?.updateBridgeApex(windowPoint)
				bridgeHoldTimer?.invalidate()
				bridgeHoldTimer = nil
				model?.folderPreviewBridgeHoverChanged(false)
			} else if !bypassBridge,
			          let overlay = folderPreviewOverlay,
			          overlay.isEffectivelyVisible {
				let sidebarRightEdgeX = (enclosingScrollView?.convert(enclosingScrollView!.bounds, to: nil).maxX)
					?? convert(bounds, to: nil).maxX
				let movingInSafeCorridor = prevWindowPoint.map {
					FolderHoverBridgeGeometry.isMovingTowardPreviewCard(
						from: $0,
						to: windowPoint,
						sidebarRightEdgeX: sidebarRightEdgeX
					)
				} ?? false
				let inTriangleBridge = overlay.isPointInHoverBridge(windowPoint: windowPoint, apexInWindow: bridgeApexInWindow)
					&& (prevWindowPoint == nil || windowPoint.x >= (prevWindowPoint?.x ?? windowPoint.x) - 1.0)
				if movingInSafeCorridor || inTriangleBridge {
					model?.folderPreviewBridgeHoverChanged(true)
					scheduleBridgeHoldRecheck()
					return
				}
				bridgeHoldTimer?.invalidate()
				bridgeHoldTimer = nil
				model?.folderPreviewBridgeHoverChanged(false)
			} else {
				bridgeHoldTimer?.invalidate()
				bridgeHoldTimer = nil
				model?.folderPreviewBridgeHoverChanged(false)
			}
		} else {
			bridgeHoldTimer?.invalidate()
			bridgeHoldTimer = nil
			bridgeApexInWindow = nil
			model?.folderPreviewBridgeHoverChanged(false)
		}

		if hoveredFolderID != nextFolderID {
			if let prev = hoveredFolderID {
				model?.folderRowHoverChanged(folderID: prev, isCollapsed: true, hovered: false)
			}
			hoveredFolderID = nextFolderID
			if let next = nextFolderID {
				bridgeApexInWindow = windowPoint
				folderPreviewOverlay?.updateBridgeApex(windowPoint)
				publishFolderRowFrames()
				model?.folderRowHoverChanged(folderID: next, isCollapsed: true, hovered: true)
			}
		}
	}

	private func clearHoverOnRow(_ row: Int) {
		guard row >= 0, row < numberOfRows,
		      let cell = view(atColumn: 0, row: row, makeIfNecessary: false) else { return }
		if let tab = cell as? SidebarTabRowCellView { tab.updatePointerHover(isRowHovered: false, pointInCell: nil) }
		else if let folder = cell as? SidebarFolderRowCellView { folder.setRowHovered(false) }
		else if let split = cell as? SidebarSplitRowCellView { split.updatePointerHover(pointInCell: nil) }
		else if let divider = cell as? SidebarSectionDividerCellView { divider.clearHoverState() }
		else if let newTab = cell as? SidebarNewTabRowCellView, let model {
			newTab.configure(context: cachedContext ?? makeRenderContext(for: model), isHovered: false)
		}
	}

	func clearRowHover() {
		bridgeHoldTimer?.invalidate()
		bridgeHoldTimer = nil
		lastMouseWindowPoint = nil
		model?.folderPreviewBridgeHoverChanged(false)
		clearHoverOnRow(hoveredRowIndex)
		hoveredRowIndex = -1
		if let prev = hoveredFolderID {
			hoveredFolderID = nil
			model?.folderRowHoverChanged(folderID: prev, isCollapsed: true, hovered: false)
		}
	}

	func clearRowHoverForStructuralChange() {
		bridgeHoldTimer?.invalidate()
		bridgeHoldTimer = nil
		lastMouseWindowPoint = nil
		model?.folderPreviewBridgeHoverChanged(false)
		if hoveredRowIndex >= 0 && hoveredRowIndex < numberOfRows {
			clearHoverOnRow(hoveredRowIndex)
		}
		hoveredRowIndex = -1
		if let prev = hoveredFolderID {
			hoveredFolderID = nil
			model?.folderRowHoverChanged(folderID: prev, isCollapsed: true, hovered: false)
		}
	}

	func syncHoverToCurrentMouseLocation(bypassBridge: Bool = false) {
		guard let window, window.isVisible, (window.isKeyWindow || NSApp.isActive) else {
			if hoveredRowIndex != -1 || hoveredFolderID != nil { clearRowHover() }
			return
		}
		let locInWindow = window.mouseLocationOutsideOfEventStream
		let localPoint = convert(locInWindow, from: nil)
		guard visibleRect.contains(localPoint) else {
			if hoveredRowIndex != -1 || hoveredFolderID != nil { clearRowHover() }
			return
		}
		updateHover(at: localPoint, bypassBridge: bypassBridge)
	}

	private func dismissFolderPreviewForContextMenu() {
		bridgeHoldTimer?.invalidate()
		bridgeHoldTimer = nil
		hoveredFolderID = nil
		model?.folderPreviewBridgeHoverChanged(false)
		model?.dismissFolderPreview(restoreFocus: false)
	}

	override func mouseDown(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if event.modifierFlags.contains(.control) {
			dismissFolderPreviewForContextMenu()
			if let menu = menu(for: event) {
				NSMenu.popUpContextMenu(menu, with: event, for: self)
			}
			return
		}
		_ = handleLeftMouseDown(at: localPoint, clickCount: event.clickCount, modifierFlags: event.modifierFlags)
	}

	override func rightMouseDown(with event: NSEvent) {
		dismissFolderPreviewForContextMenu()
		super.rightMouseDown(with: event)
	}

	override func mouseDragged(with event: NSEvent) {
		handleLeftMouseDragged(to: convert(event.locationInWindow, from: nil))
	}

	override func mouseUp(with event: NSEvent) {
		_ = handleLeftMouseUp(
			at: convert(event.locationInWindow, from: nil),
			clickCount: event.clickCount,
			modifierFlags: event.modifierFlags
		)
	}

	override func otherMouseDown(with event: NSEvent) {
		if handleMiddleMouseDown(at: convert(event.locationInWindow, from: nil), buttonNumber: event.buttonNumber) { return }
		super.otherMouseDown(with: event)
	}

	override func otherMouseUp(with event: NSEvent) {
		if handleMiddleMouseUp(at: convert(event.locationInWindow, from: nil), buttonNumber: event.buttonNumber) { return }
		super.otherMouseUp(with: event)
	}

	override func menu(for event: NSEvent) -> NSMenu? {
		guard let model else { return nil }
		dismissFolderPreviewForContextMenu()
		let localPoint = convert(event.locationInWindow, from: nil)
		let ctx = cachedContext ?? makeRenderContext(for: model)
		let r = row(at: localPoint)
		guard r >= 0, let rowItem = item(atRow: r) as? OutlineRowItem,
		      let cell = view(atColumn: 0, row: r, makeIfNecessary: true) else {
			return menuController.buildEmptySpaceMenu(anchorView: self, theme: ctx.theme, appearance: effectiveAppearance)
		}
		switch rowItem.node {
		case .tab(let node):
			return menuController.buildTabMenu(node: node, anchorView: cell, theme: ctx.theme, appearance: effectiveAppearance)
		case .folder(let node):
			return menuController.buildFolderMenu(node: node, anchorView: cell, theme: ctx.theme, appearance: effectiveAppearance)
		case .splitGroup(let groupID, let nodes, _):
			let inCell = cell.convert(localPoint, from: self)
			let splitCell = cell as? SidebarSplitRowCellView
			let slot = splitCell?.nearestSlotView(at: inCell)
			guard let clickedNode = slot?.node ?? nodes.first else { return nil }
			return menuController.buildSplitMenu(
				groupID: groupID,
				groupNodes: nodes,
				clickedNode: clickedNode,
				anchorView: slot ?? cell,
				anchorViewForPane: { [weak splitCell, weak cell] paneID in
					splitCell?.slotView(for: paneID) ?? cell
				},
				theme: ctx.theme,
				appearance: effectiveAppearance
			)
		case .sectionDivider, .newTabButton:
			return menuController.buildEmptySpaceMenu(anchorView: self, theme: ctx.theme, appearance: effectiveAppearance)
		}
	}

	func resolveTarget(at localPoint: NSPoint) -> PendingClickTarget? {
		let r = row(at: localPoint)
		guard r >= 0, let rowItem = item(atRow: r) as? OutlineRowItem else { return nil }
		let cell = view(atColumn: 0, row: r, makeIfNecessary: false)
		let inCell = cell.map { $0.convert(localPoint, from: self) } ?? .zero

		switch rowItem.node {
		case .tab(let node):
			if let tabCell = cell as? SidebarTabRowCellView {
				if tabCell.isPointInSubcontrol(inCell) || tabCell.isRenaming { return nil }
				return .tab(node.id, inFavicon: tabCell.isPointInFavicon(inCell))
			}
			return .tab(node.id, inFavicon: false)
		case .folder(let node):
			if let folderCell = cell as? SidebarFolderRowCellView, folderCell.isRenaming { return nil }
			return .folder(node.id)
		case .splitGroup(let groupID, let nodes, _):
			if let splitCell = cell as? SidebarSplitRowCellView, let slot = splitCell.nearestSlotView(at: inCell) {
				let inSlot = slot.convert(inCell, from: splitCell)
				if slot.isPointInSubcontrol(inSlot) || slot.isRenaming { return nil }
				return .splitSlot(groupID: groupID, itemID: slot.itemID, inFavicon: slot.isPointInFavicon(inSlot))
			}
			return nodes.first.map { .splitSlot(groupID: groupID, itemID: $0.id, inFavicon: false) }
		case .newTabButton:
			return .newTabButton
		case .sectionDivider:
			return nil
		}
	}

	@discardableResult
	func handleLeftMouseDown(at localPoint: NSPoint, clickCount: Int = 1, modifierFlags: NSEvent.ModifierFlags = []) -> Bool {
		pendingLeftClick = nil
		guard let target = resolveTarget(at: localPoint) else {
			resignActiveInlineRename()
			return false
		}
		let clickedItemID: UUID? = {
			switch target {
			case .tab(let id, _), .folder(let id), .splitSlot(_, let id, _): return id
			case .newTabButton: return nil
			}
		}()
		resignActiveInlineRename(excluding: clickedItemID)
		pendingLeftClick = PendingLeftClick(target: target, downPoint: localPoint, clickCount: clickCount, modifierFlags: modifierFlags)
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
	func handleLeftMouseUp(at localPoint: NSPoint, clickCount: Int? = nil, modifierFlags: NSEvent.ModifierFlags? = nil) -> Bool {
		guard let pending = pendingLeftClick else { return false }
		pendingLeftClick = nil
		guard let model, !model.hasActiveDrag else { return false }
		let dist = hypot(localPoint.x - pending.downPoint.x, localPoint.y - pending.downPoint.y)
		guard !pending.exceededDragThreshold && dist < Self.dragStartThreshold else { return false }
		guard let releaseTarget = resolveTarget(at: localPoint) else { return false }

		let mods = modifierFlags ?? pending.modifierFlags
		let clicks = max(pending.clickCount, clickCount ?? pending.clickCount)

		switch (pending.target, releaseTarget) {
		case (.newTabButton, .newTabButton):
			model.perform(.newTab)
			return true
		case (.folder(let id), .folder(let relID)) where id == relID:
			model.dismissFolderPreview()
			model.toggleFolderCollapsed(id)
			return true
		case (.tab(let id, let inFavicon), .tab(let relID, _)) where id == relID:
			return activateTab(itemID: id, inFavicon: inFavicon, clicks: clicks, modifiers: mods, model: model)
		case (.splitSlot(_, let id, let inFavicon), .splitSlot(_, let relID, _)) where id == relID:
			return activateTab(itemID: id, inFavicon: inFavicon, clicks: clicks, modifiers: mods, model: model)
		default:
			return false
		}
	}

	private func activateTab(itemID: UUID, inFavicon: Bool, clicks: Int, modifiers: NSEvent.ModifierFlags, model: SidebarViewModel) -> Bool {
		guard let node = model.node(for: itemID) else { return false }
		if modifiers.contains(.option) { model.openInSplitView(itemID); return true }
		if modifiers.contains(.shift) { model.openInPeek(itemID); return true }
		let hasAnchor = !(node.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		if inFavicon {
			switch SidebarTabRowCellView.faviconClickAction(for: node.section, clickCount: clicks, isRenaming: false, hasAnchorURL: hasAnchor, isAwayFromAnchor: node.isAwayFromAnchor) {
			case .resetToAnchor: model.resetToAnchor(itemID); return true
			case .beginInlineRename: beginInlineRename(for: itemID); return true
			case .selectTab: model.selectItem(id: itemID); return true
			case .none: return false
			}
		}
		if SidebarTabRowCellView.shouldBeginInlineRename(for: node.section, clickCount: clicks, isRenaming: false) {
			beginInlineRename(for: itemID)
		} else {
			model.selectItem(id: itemID)
		}
		return true
	}

	@discardableResult
	func handleMiddleMouseDown(at localPoint: NSPoint, buttonNumber: Int) -> Bool {
		guard buttonNumber == 2, let target = resolveTarget(at: localPoint) else {
			pendingMiddleClickItemID = nil
			return false
		}
		switch target {
		case .tab(let id, _), .splitSlot(_, let id, _):
			pendingMiddleClickItemID = id
			return true
		case .folder, .newTabButton:
			pendingMiddleClickItemID = nil
			return false
		}
	}

	@discardableResult
	func handleMiddleMouseUp(at localPoint: NSPoint, buttonNumber: Int) -> Bool {
		guard buttonNumber == 2, let pressedID = pendingMiddleClickItemID else {
			pendingMiddleClickItemID = nil
			return false
		}
		pendingMiddleClickItemID = nil
		guard let target = resolveTarget(at: localPoint) else { return false }
		switch target {
		case .tab(let id, _) where id == pressedID,
		     .splitSlot(_, let id, _) where id == pressedID:
			model?.middleClickItem(id: pressedID)
			return true
		default:
			return false
		}
	}

	// MARK: - Document-Space Geometry Snapshot Export (For DropTargetEvaluator)

	func documentRowGeometries(
		originX: CGFloat,
		topOffsetY: CGFloat
	) -> (rows: [RestingGeometrySnapshot.TreeDocumentRowGeometry], dividerRect: CGRect?) {
		var rows: [RestingGeometrySnapshot.TreeDocumentRowGeometry] = []
		rows.reserveCapacity(numberOfRows)
		var dividerRect: CGRect?

		for r in 0..<numberOfRows {
			guard let rowItem = item(atRow: r) as? OutlineRowItem else { continue }
			let rowRect = rect(ofRow: r)
			let docRect = CGRect(
				x: originX + rowRect.minX,
				y: topOffsetY + rowRect.minY,
				width: rowRect.width,
				height: rowRect.height
			)
			let parentFolderID: UUID? = (parent(forItem: rowItem) as? OutlineRowItem).flatMap { parentItem in
				if case .folder(let folderNode) = parentItem.node { return folderNode.id }
				return nil
			}
			switch rowItem.node {
			case .tab(let node):
				rows.append(
					RestingGeometrySnapshot.TreeDocumentRowGeometry(
						itemID: node.id,
						kind: .tab,
						section: node.section,
						parentFolderID: parentFolderID,
						depth: node.depth,
						isCollapsed: true,
						firstChildID: nil,
						splitGroupID: node.splitGroupID,
						splitMemberIDs: [],
						rect: docRect
					)
				)
			case .folder(let node):
				rows.append(
					RestingGeometrySnapshot.TreeDocumentRowGeometry(
						itemID: node.id,
						kind: .folder,
						section: node.section,
						parentFolderID: parentFolderID,
						depth: node.depth,
						isCollapsed: node.isCollapsed,
						firstChildID: node.children.first?.id,
						splitGroupID: nil,
						splitMemberIDs: [],
						rect: docRect
					)
				)
			case .splitGroup(let groupID, let nodes, let depth):
				guard let first = nodes.first else { continue }
				rows.append(
					RestingGeometrySnapshot.TreeDocumentRowGeometry(
						itemID: first.id,
						kind: .tab,
						section: first.section,
						parentFolderID: parentFolderID,
						depth: depth,
						isCollapsed: true,
						firstChildID: nil,
						splitGroupID: groupID,
						splitMemberIDs: nodes.map(\.id),
						rect: docRect
					)
				)
			case .sectionDivider:
				dividerRect = docRect
			case .newTabButton:
				break
			}
		}
		return (rows, dividerRect)
	}
}
