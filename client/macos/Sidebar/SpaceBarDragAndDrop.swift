import AppKit

// MARK: - Pure-AppKit Space Drag-to-Reorder & NSDraggingDestination

extension SpaceBarView {
	override func mouseDown(with event: NSEvent) {
		let trackPoint = spacesTrackView.convert(event.locationInWindow, from: nil)
		guard spacesTrackView.bounds.contains(trackPoint),
		      let hitSlot = slotView(atTrackPoint: trackPoint) else {
			super.mouseDown(with: event)
			return
		}
		if event.modifierFlags.contains(.control) {
			if let menu = menuController.buildSpaceContextMenu(for: hitSlot.spaceID, anchorView: hitSlot, in: self) {
				NSMenu.popUpContextMenu(menu, with: event, for: hitSlot)
			}
			return
		}
		mouseDownSpaceID = hitSlot.spaceID
		mouseDownTrackX = trackPoint.x
		draggedSpaceID = nil
		SidebarSpaceHoverPillController.shared.hideImmediately()
	}

	override func mouseDragged(with event: NSEvent) {
		guard let pressedID = mouseDownSpaceID else {
			super.mouseDragged(with: event)
			return
		}
		let trackPoint = spacesTrackView.convert(event.locationInWindow, from: nil)
		let translationX = trackPoint.x - mouseDownTrackX
		if draggedSpaceID == nil {
			guard abs(translationX) >= Self.spaceDragStartThreshold,
			      canReorderSpaces else {
				return
			}
			beginSpaceReorderDrag(spaceID: pressedID)
		}
		updateSpaceReorderDrag(translationX: translationX)
	}

	override func mouseUp(with event: NSEvent) {
		guard let pressedID = mouseDownSpaceID else {
			super.mouseUp(with: event)
			return
		}
		mouseDownSpaceID = nil
		if draggedSpaceID != nil {
			endSpaceReorderDrag(commit: true)
		} else {
			let trackPoint = spacesTrackView.convert(event.locationInWindow, from: nil)
			if spacesTrackView.bounds.contains(trackPoint),
			   let hitSlot = slotView(atTrackPoint: trackPoint),
			   hitSlot.spaceID == pressedID {
				model?.selectSpace(pressedID)
			}
		}
	}

	override func cancelOperation(_ sender: Any?) {
		if draggedSpaceID != nil {
			cancelSpaceReorderDrag(commit: false)
		} else {
			super.cancelOperation(sender)
		}
	}

	func installSpaceReorderEscapeMonitor() {
		removeSpaceReorderEscapeMonitor()
		spaceReorderEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self,
			      self.draggedSpaceID != nil,
			      event.keyCode == 53,
			      event.window === self.window else {
				return event
			}
			self.cancelSpaceReorderDrag(commit: false)
			return nil
		}
	}

	func removeSpaceReorderEscapeMonitor() {
		if let monitor = spaceReorderEscapeMonitor {
			NSEvent.removeMonitor(monitor)
			spaceReorderEscapeMonitor = nil
		}
	}

	var canReorderSpaces: Bool {
		guard let model else { return false }
		return model.snapshot.spaces.count > 1 && !model.isCreatingSpace
	}

	func slotView(atTrackPoint point: NSPoint) -> SpaceBarSlotView? {
		for slot in currentSlotFrames {
			if slot.frame.contains(point), let view = slotViewsByID[slot.spaceID] {
				return view
			}
		}
		return nil
	}

	/// Programmatic entry point for Space drag-to-reorder (also used by deterministic unit tests).
	@discardableResult
	func beginSpaceReorderDrag(spaceID: UUID) -> Bool {
		guard canReorderSpaces,
		      let slot = currentSlotFrames.first(where: { $0.spaceID == spaceID }) else {
			return false
		}
		SidebarSpaceHoverPillController.shared.hideImmediately()
		hoveredSpaceID = nil
		for view in slotViewsByID.values {
			view.setHovered(false, animated: false)
		}
		draggedSpaceID = spaceID
		let trackWidth = max(1, spacesTrackView.bounds.width)
		let lockedWidth = min(Self.spaceButtonSize, trackWidth)
		// Center the locked 28pt dragged icon on the clicked slot's center, clamped strictly inside the bar.
		let origins = Self.slotOriginsX(availableWidth: trackWidth, layout: currentBarLayout)
		let centeredStart = slot.frame.midX - lockedWidth * 0.5
		dragStartSlotOriginX = Self.clampedDraggedOriginX(
			desiredOriginX: centeredStart,
			draggedWidth: lockedWidth,
			trackWidth: trackWidth,
			slotOrigins: origins,
			layout: currentBarLayout
		)
		draggedOriginX = dragStartSlotOriginX
		if let draggedView = slotViewsByID[spaceID] {
			spacesTrackView.addSubview(draggedView, positioned: .above, relativeTo: nil)
		}
		installSpaceReorderEscapeMonitor()
		layoutSubviewsAndSlots(animatedSiblings: false)
		syncSlotViewsAppearance()
		return true
	}

	func updateSpaceReorderDrag(translationX: CGFloat) {
		guard let draggedID = draggedSpaceID else { return }
		let trackWidth = max(1, spacesTrackView.bounds.width)
		let lockedWidth = min(Self.spaceButtonSize, trackWidth)
		let activeSpaceID = model?.snapshot.activeSpaceID
			?? model?.snapshot.spaces.first(where: \.isActive)?.id
		let (layout, slots) = Self.computeSlotFrames(
			orderedSpaceIDs: orderedSpaceIDs,
			activeSpaceID: activeSpaceID,
			availableWidth: trackWidth,
			draggedSpaceID: draggedID
		)
		let origins = Self.slotOriginsX(availableWidth: trackWidth, layout: layout)
		let draggedSlotWidth = slots.first(where: { $0.spaceID == draggedID })?.frame.width ?? lockedWidth
		let clampedX = Self.clampedDraggedOriginX(
			desiredOriginX: dragStartSlotOriginX + translationX,
			draggedWidth: draggedSlotWidth,
			trackWidth: trackWidth,
			slotOrigins: origins,
			layout: layout
		)
		draggedOriginX = clampedX

		// Keep visual 28pt icon strictly clamped inside the track while letting the logical
		// reorder probe span the full slot range [firstSlot.minX, lastSlot.maxX], so Tier-3
		// edge slots (index 0 and N-1) remain reachable even with 10+ Spaces.
		let spanMinX = origins.first ?? 0
		let spanMaxX: CGFloat = {
			guard let lastOrigin = origins.last, let lastWidth = layout.itemWidths.last else {
				return max(spanMinX, trackWidth)
			}
			return max(spanMinX, lastOrigin + lastWidth)
		}()
		let reorderCenterX = min(spanMaxX, max(spanMinX, dragStartSlotOriginX + lockedWidth * 0.5 + translationX))

		let (updated, stepDelta) = Self.reorderedSpaceIDsDynamic(
			currentOrder: orderedSpaceIDs,
			activeSpaceID: activeSpaceID,
			draggedID: draggedID,
			draggedCenterX: reorderCenterX,
			availableWidth: trackWidth
		)
		if stepDelta != 0 {
			orderedSpaceIDs = updated
			layoutSubviewsAndSlots(animatedSiblings: true)
			if model?.snapshot.hapticFeedbackOnReorder == true {
				model?.performHapticFeedback()
			}
		} else {
			layoutSubviewsAndSlots(animatedSiblings: false)
		}
	}

	func endSpaceReorderDrag(commit: Bool) {
		removeSpaceReorderEscapeMonitor()
		guard draggedSpaceID != nil else { return }
		let finalOrder = orderedSpaceIDs
		let originalOrder = model?.snapshot.spaces.map(\.id) ?? []
		draggedSpaceID = nil
		dragStartSlotOriginX = 0
		draggedOriginX = 0
		if !commit {
			orderedSpaceIDs = originalOrder
		}
		layoutSubviewsAndSlots(animatedSiblings: true)
		syncSlotViewsAppearance()
		if commit && !finalOrder.isEmpty && finalOrder != originalOrder {
			model?.reorderSpaces(finalOrder)
		}
	}

	func cancelSpaceReorderDrag(commit: Bool) {
		mouseDownSpaceID = nil
		endSpaceReorderDrag(commit: commit)
	}

	// MARK: - Space Bar Drop Targeting (Invoked by SidebarDragCoordinator)

	/// Evaluates and updates Space Bar drop targeting for an active sidebar item drag.
	@discardableResult
	func handleItemDragUpdated(atWindowPoint locationInWindow: NSPoint) -> NSDragOperation {
		guard let model, model.hasActiveDrag, let draggedID = model.draggedItemID else {
			return []
		}
		model.spaceSwitcherFooterDragChanged(active: true)
		let trackPoint = spacesTrackView.convert(locationInWindow, from: nil)
		let hitSpaceID = slotView(atTrackPoint: trackPoint)?.spaceID

		if let prevID = activeDragDropHoveredSpaceID, prevID != hitSpaceID {
			model.spaceSwitcherButtonDragExited(spaceID: prevID)
		}
		activeDragDropHoveredSpaceID = hitSpaceID
		syncSlotViewsAppearance()

		guard let spaceID = hitSpaceID else {
			return []
		}
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return []
		}
		return model.canDrop(draggedID, at: .spaceSwitcher(spaceID)) ? .move : []
	}

	func handleItemDragExited() {
		if let prevID = activeDragDropHoveredSpaceID {
			model?.spaceSwitcherButtonDragExited(spaceID: prevID)
			activeDragDropHoveredSpaceID = nil
		}
		model?.spaceSwitcherFooterDragChanged(active: false)
		syncSlotViewsAppearance()
	}

	@discardableResult
	func handleItemDragPerform(atWindowPoint locationInWindow: NSPoint) -> Bool {
		defer {
			activeDragDropHoveredSpaceID = nil
			model?.spaceSwitcherFooterDragChanged(active: false)
			syncSlotViewsAppearance()
		}
		guard let model, model.hasActiveDrag, let draggedID = model.draggedItemID else {
			return false
		}
		let trackPoint = spacesTrackView.convert(locationInWindow, from: nil)
		guard let spaceID = slotView(atTrackPoint: trackPoint)?.spaceID else {
			return false
		}
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return false
		}
		return model.performInProcessDrop(target: .spaceSwitcher(spaceID))
	}
}
