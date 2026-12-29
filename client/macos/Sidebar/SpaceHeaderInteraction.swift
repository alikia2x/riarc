import AppKit

// MARK: - SpaceHeaderView Hover, Click, Inline Rename (IME-Guarded) & Drag Destination

extension SpaceHeaderView {
	func setHoveredForTesting(_ hovered: Bool) {
		isHovered = hovered
		if !hovered {
			isEllipsisHovered = false
			isDoneHovered = false
		}
		syncAppearance(animated: false)
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	override func mouseEntered(with event: NSEvent) {
		updateHoverState(fromWindowPoint: event.locationInWindow)
	}

	override func mouseMoved(with event: NSEvent) {
		updateHoverState(fromWindowPoint: event.locationInWindow)
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		isEllipsisHovered = false
		isDoneHovered = false
		syncAppearance(animated: true)
		needsLayout = true
	}

	private func updateHoverState(fromWindowPoint pointInWindow: NSPoint) {
		let pointInPill = pillView.convert(pointInWindow, from: nil)
		let insidePill = pillView.bounds.contains(pointInPill)
		let nextEllipsis = insidePill && !ellipsisButton.isHidden && ellipsisButton.frame.contains(pointInPill)
		let nextDone = insidePill && !doneButton.isHidden && doneButton.frame.contains(pointInPill)
		let changed = (isHovered != insidePill) || (isEllipsisHovered != nextEllipsis) || (isDoneHovered != nextDone)
		isHovered = insidePill
		isEllipsisHovered = nextEllipsis
		isDoneHovered = nextDone
		if changed {
			syncAppearance(animated: true)
			needsLayout = true
		}
	}

	override func mouseDown(with event: NSEvent) {
		let pointInPill = pillView.convert(event.locationInWindow, from: nil)
		guard isHeaderVisible, pillView.bounds.contains(pointInPill), let space = activeSpace else {
			super.mouseDown(with: event)
			return
		}
		if event.modifierFlags.contains(.control) {
			if let menu = menuController.buildSpaceMenu(for: space, anchorView: pillView, in: self) {
				NSMenu.popUpContextMenu(menu, with: event, for: pillView)
			}
			return
		}
		handleHeaderClick(atPointInPill: pointInPill, clickCount: event.clickCount)
	}

	override func menu(for event: NSEvent) -> NSMenu? {
		guard isHeaderVisible, let space = activeSpace else { return nil }
		return menuController.buildSpaceMenu(for: space, anchorView: pillView, in: self)
	}

	@discardableResult
	func handleHeaderClick(atPointInPill pointInPill: NSPoint, clickCount: Int = 1) -> Bool {
		guard isHeaderVisible, let space = activeSpace, let model else { return false }
		if !ellipsisButton.isHidden && ellipsisButton.frame.contains(pointInPill) { return false }
		if !doneButton.isHidden && doneButton.frame.contains(pointInPill) { return false }

		if renameState.isRenaming {
			let iconHitRect = leadingGlyphView.frame.insetBy(dx: -4, dy: -4)
			if !leadingGlyphView.isHidden && iconHitRect.contains(pointInPill) {
				suppressCommitOnFocusLossForPicker = true
				menuController.presentIconPicker(for: space, anchorView: leadingGlyphView, in: self)
				return true
			}
			return false
		}

		if clickCount >= 2 && !isOutgoingTransition {
			if hasPinnedItems { model.togglePinnedSectionCollapsed(space.id) }
			beginRename(space)
			return true
		}
		if hasPinnedItems {
			model.togglePinnedSectionCollapsed(space.id)
			return true
		}
		return false
	}

	@objc func handleEllipsisClicked() {
		guard let space = activeSpace,
		      let menu = menuController.buildSpaceMenu(for: space, anchorView: ellipsisButton, in: self) else { return }
		menu.popUp(positioning: nil, at: NSPoint(x: 0, y: ellipsisButton.bounds.maxY + 2), in: ellipsisButton)
	}

	@objc func handleDoneClicked() {
		commitInlineRename()
	}

	func beginRenameForActiveSpace() {
		guard let space = activeSpace else { return }
		beginRename(space)
	}

	func beginRename(_ space: SpaceRecord) {
		isDoneHovered = false
		didFinishInlineSession = false
		suppressCommitOnFocusLossForPicker = false
		renameState.begin(space: space)
		inlineRenameField.stringValue = renameState.draftName
		syncAppearance(animated: false)
		needsLayout = true
		layoutSubtreeIfNeeded()
		focusInlineRenameField()
	}

	private func focusInlineRenameField() {
		let colors = resolvedColors
		let selectionFill = Self.inlineSelectionFillColor(for: colors)
		if !OmnibarFieldEditor.focus(
			inlineRenameField,
			textColor: colors.text,
			selectionFillColor: selectionFill,
			selectionTextColor: colors.text,
			selectAll: true,
			onlySelectIfFocusing: false
		) {
			DispatchQueue.main.async { [weak self] in
				guard let self, self.renameState.isRenaming, !self.didFinishInlineSession else { return }
				let resolved = self.resolvedColors
				_ = OmnibarFieldEditor.focus(
					self.inlineRenameField,
					textColor: resolved.text,
					selectionFillColor: Self.inlineSelectionFillColor(for: resolved),
					selectionTextColor: resolved.text,
					selectAll: true,
					onlySelectIfFocusing: false
				)
			}
		}
	}

	func applyRenameFieldSelectionStyle(to field: NSTextField) {
		let colors = resolvedColors
		OmnibarFieldEditor.applySelectionStyle(
			to: field,
			textColor: colors.text,
			selectionFillColor: Self.inlineSelectionFillColor(for: colors),
			selectionTextColor: colors.text
		)
	}

	func cancelInlineRename() {
		guard renameState.isRenaming else { return }
		didFinishInlineSession = true
		suppressCommitOnFocusLossForPicker = false
		isDoneHovered = false
		renameState.cancel()
		syncAppearance(animated: false)
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	func commitInlineRename() {
		guard renameState.isRenaming, !didFinishInlineSession else { return }
		didFinishInlineSession = true
		suppressCommitOnFocusLossForPicker = false
		isDoneHovered = false
		renameState.draftName = inlineRenameField.stringValue
		let committedName = activeSpace.flatMap { renameState.commitName(for: $0) }
		syncAppearance(animated: false)
		needsLayout = true
		layoutSubtreeIfNeeded()
		if let space = activeSpace, let newName = committedName {
			model?.renameSpace(space.id, name: newName)
		}
	}

	// MARK: - NSTextFieldDelegate (CJK IME Guarded)

	func controlTextDidBeginEditing(_ obj: Notification) {
		guard let field = obj.object as? NSTextField else { return }
		applyRenameFieldSelectionStyle(to: field)
	}

	func controlTextDidChange(_ obj: Notification) {
		guard let field = obj.object as? NSTextField else { return }
		if IMECompositionGuard.hasActiveMarkedText(in: field) { return }
		renameState.draftName = field.stringValue
		applyRenameFieldSelectionStyle(to: field)
	}

	func controlTextDidEndEditing(_ obj: Notification) {
		guard let field = obj.object as? NSTextField else { return }
		if suppressCommitOnFocusLossForPicker {
			suppressCommitOnFocusLossForPicker = false
			return
		}
		renameState.draftName = field.stringValue
		commitInlineRename()
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		if textView.hasMarkedText() { return false }
		if commandSelector == #selector(NSResponder.insertNewline(_:)) {
			renameState.draftName = inlineRenameField.stringValue
			commitInlineRename()
			return true
		}
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
			cancelInlineRename()
			return true
		}
		return false
	}

	func consumePendingRenameIfNeeded() {
		guard !isOutgoingTransition, let model, let space = activeSpace,
		      model.pendingRenameSpaceID == space.id else { return }
		clearPendingRenameAsync(ifMatches: space.id)
		menuController.dismissAllPickers(commitTheme: false, in: self)
		beginRename(space)
	}

	func clearPendingRenameAsync(ifMatches spaceID: UUID) {
		guard let model, model.pendingRenameSpaceID == spaceID else { return }
		DispatchQueue.main.async { [weak model] in
			guard let model, model.pendingRenameSpaceID == spaceID else { return }
			model.pendingRenameSpaceID = nil
		}
	}

	// MARK: - NSDraggingDestination

	override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
		updateDropTarget(forWindowPoint: sender.draggingLocation) ? .move : []
	}

	override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
		updateDropTarget(forWindowPoint: sender.draggingLocation) ? .move : []
	}

	override func draggingExited(_ sender: NSDraggingInfo?) {
		model?.clearDropTargetIfMatches { $0 == .spaceHeader }
	}

	override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

	override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard let model else { return false }
		if model.favorites.isEmpty,
		   model.isDraggedItemTab,
		   model.isTargetingFavorites,
		   let favoriteTarget = model.targetForFavoritesHeaderDrop() {
			return model.performInProcessDrop(target: favoriteTarget)
		}
		guard let draggedID = model.draggedItemID, model.canDrop(draggedID, at: .spaceHeader) else { return false }
		return model.performInProcessDrop(target: .spaceHeader)
	}

	private func updateDropTarget(forWindowPoint locationInWindow: NSPoint) -> Bool {
		guard let model else { return false }
		let local = convert(locationInWindow, from: nil)
		if model.favorites.isEmpty,
		   model.isDraggedItemTab,
		   !model.shouldShowEmptyFavoritesDropZone,
		   local.y <= Self.emptyFavoritesTopTriggerHeight {
			model.revealEmptyFavoritesFromTopEdge()
			return true
		}
		if let draggedID = model.draggedItemID, model.canDrop(draggedID, at: .spaceHeader) {
			model.setDropTarget(.spaceHeader)
			return true
		}
		model.clearDropTargetIfMatches { $0 == .spaceHeader }
		return false
	}
}
