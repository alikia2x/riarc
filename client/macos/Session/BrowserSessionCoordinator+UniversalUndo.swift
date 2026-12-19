import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Single-Transaction Universal Undo & Redo

	/// Executes `mutation` inside a single atomic SQLite transaction, diffs the
	/// `(before, after)` workspace state (including any touched archives),
	/// records a symmetric `WorkspaceUndoPatch` when non-empty, and reloads the
	/// structural snapshot and archives stream.
	@discardableResult
	func performUndoableMutation<T>(
		actionName: String,
		touchesArchives: Bool = false,
		beforeArchives: [ArchiveRecord] = [],
		unloadedItemIDs: Set<UUID> = [],
		recordUndo: Bool = true,
		mutation: () throws -> (result: T, afterArchives: [ArchiveRecord])
	) throws -> T {
		try flushPendingActivationPersistenceThrowing()
		let beforeSnapshot = state.snapshot
		let output = try store.withTransaction {
			try mutation()
		}
		try reloadSnapshot(refreshing: touchesArchives ? [.archives] : [])
		if recordUndo {
			let patch = WorkspaceUndoPatch.diff(
				actionName: actionName,
				before: beforeSnapshot,
				after: state.snapshot,
				beforeArchives: beforeArchives,
				afterArchives: output.afterArchives,
				unloadedItemIDs: unloadedItemIDs
			)
			undoStack.record(patch)
		}
		return output.result
	}

	@discardableResult
	func performUndoableMutation<T>(
		actionName: String,
		unloadedItemIDs: Set<UUID> = [],
		recordUndo: Bool = true,
		mutation: () throws -> T
	) throws -> T {
		try performUndoableMutation(
			actionName: actionName,
			touchesArchives: false,
			beforeArchives: [],
			unloadedItemIDs: unloadedItemIDs,
			recordUndo: recordUndo,
			mutation: {
				let value = try mutation()
				return (value, [])
			}
		)
	}

	@discardableResult
	func performUndoableMutation(
		actionTitle: String,
		operation: String,
		touchesArchives: Bool = false,
		beforeArchives: [ArchiveRecord] = [],
		unloadedItemIDs: Set<UUID> = [],
		recordUndo: Bool = true,
		mutation: () throws -> Void
	) -> Bool {
		do {
			try performUndoableMutation(
				actionName: actionTitle,
				touchesArchives: touchesArchives,
				beforeArchives: beforeArchives,
				unloadedItemIDs: unloadedItemIDs,
				recordUndo: recordUndo,
				mutation: {
					try mutation()
					return ((), [])
				}
			)
			return true
		} catch {
			reportStoreError(error, operation: operation)
			return false
		}
	}

	@discardableResult
	func undoWorkspaceAction() -> Bool {
		let didUndo = undoStack.undo { patch in
			applyWorkspaceUndoPatch(
				from: patch.after,
				to: patch.before,
				isRedo: false,
				unloadedItemIDs: patch.unloadedItemIDs,
				operation: "undo \(patch.actionName)"
			)
		}
		if !didUndo {
			refresh()
		}
		return didUndo
	}

	@discardableResult
	func redoWorkspaceAction() -> Bool {
		let didRedo = undoStack.redo { patch in
			applyWorkspaceUndoPatch(
				from: patch.before,
				to: patch.after,
				isRedo: true,
				unloadedItemIDs: patch.unloadedItemIDs,
				operation: "redo \(patch.actionName)"
			)
		}
		if !didRedo {
			refresh()
		}
		return didRedo
	}

	private func applyWorkspaceUndoPatch(
		from source: WorkspacePatchSlice,
		to target: WorkspacePatchSlice,
		isRedo: Bool,
		unloadedItemIDs: Set<UUID>,
		operation: String
	) -> Bool {
		let previousSnapshot = state.snapshot
		let previousSpaceID = state.activeSpace?.id
		let previousProfileID = state.activeSpace?.profileID
		let previousItemsByID = Dictionary(uniqueKeysWithValues: previousSnapshot.items.map { ($0.id, $0) })

		let touchesArchives = !source.archives.isEmpty || !target.archives.isEmpty
		do {
			try store.applyWorkspacePatch(
				from: source,
				to: target,
				forceResetBrowsingItemIDs: isRedo ? unloadedItemIDs : []
			)
			try reloadSnapshot(refreshing: touchesArchives ? [.archives] : [])
		} catch {
			reportStoreError(error, operation: operation)
			return false
		}

		reconcileRuntimeAfterWorkspacePatch(
			source: source,
			target: target,
			previousItemsByID: previousItemsByID,
			previousSpaceID: previousSpaceID,
			previousProfileID: previousProfileID,
			isRedo: isRedo,
			unloadedItemIDs: unloadedItemIDs
		)
		return true
	}

	/// Unified post-patch runtime reconciler. Keeps same-profile live tabs
	/// intact without reloading, closes removed / cross-profile / slept /
	/// unloaded handles, navigates live tabs only when the patch mutated their
	/// URL, and runs the single declarative `reconcileStage()`.
	private func reconcileRuntimeAfterWorkspacePatch(
		source: WorkspacePatchSlice,
		target: WorkspacePatchSlice,
		previousItemsByID: [UUID: SidebarItemRecord],
		previousSpaceID: UUID?,
		previousProfileID: UUID?,
		isRedo: Bool,
		unloadedItemIDs: Set<UUID>
	) {
		let currentItemsByID = Dictionary(uniqueKeysWithValues: state.snapshot.items.map { ($0.id, $0) })
		let currentSpaceIDs = Set(state.snapshot.spaces.map(\.id))
		let sourceItemsByID = Dictionary(uniqueKeysWithValues: source.items.map { ($0.id, $0) })
		let targetItemsByID = Dictionary(uniqueKeysWithValues: target.items.map { ($0.id, $0) })

		let activeContextChanged = (previousSpaceID != state.activeSpace?.id)
			|| (previousProfileID != state.activeSpace?.profileID)

		// Clean up tab switcher / overlays / extension popup if active space or profile changed.
		if activeContextChanged {
			cancelContextMenu()
			dismissExtensionPopupIfPresented()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if state.activePeek != nil && preferences.dismissPeekOnSpaceSwitch {
				dismissPeek(restoreFocus: false)
			}
			cancelTabSwitcher()
		}

		// Clean MRU for removed spaces.
		for prevSpace in Set(previousItemsByID.values.compactMap(\.spaceID)) where !currentSpaceIDs.contains(prevSpace) {
			tabMRUHistory.removeSpace(prevSpace)
		}

		// Reconcile every currently live handle against the new persisted snapshot.
		let liveItemIDs = Array(state.tabRuntime.liveItemIDs)
		var closedAny = false
		for itemID in liveItemIDs {
			guard let runtime = state.tabRuntime.runtime(forItemID: itemID) else { continue }
			guard let updated = currentItemsByID[itemID] else {
				// Item was deleted / re-archived.
				closeLiveHandleOnly(for: itemID)
				state.profileRuntime.clearPendingActivationItem(itemID)
				state.streams.clearDownloadTabAssociations(forItemIDs: [itemID])
				state.tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
				tabMRUHistory.remove(itemID)
				tabPreviewCache.remove(itemID)
				closedAny = true
				continue
			}

			let previous = previousItemsByID[itemID]
			let profileChanged = (updated.profileID != runtime.profileID)
			let becameSleeping = (previous?.isSleeping == false && updated.isSleeping)
			let becameUnloadedOnRedo = isRedo && unloadedItemIDs.contains(itemID)
			let pinnedClearedToDormant = (updated.section == .pinned || updated.section == .favorite)
				&& previous?.currentURL != nil
				&& updated.currentURL == nil
				&& isRedo

			if profileChanged || becameSleeping || becameUnloadedOnRedo || pinnedClearedToDormant {
				closeLiveHandleOnly(for: itemID)
				state.profileRuntime.clearPendingActivationItem(itemID)
				if profileChanged {
					state.tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
				}
				tabMRUHistory.remove(itemID)
				tabPreviewCache.remove(itemID)
				closedAny = true
				continue
			}

			// Only navigate a surviving live tab when the undone/redone action
			// actually mutated that tab's URL (e.g. Reset to Anchor).
			let patchMutatedURL = sourceItemsByID[itemID]?.currentURL != targetItemsByID[itemID]?.currentURL
			if patchMutatedURL,
			   let previous,
			   previous.currentURL != updated.currentURL,
			   let targetURL = updated.effectiveURL,
			   !targetURL.isEmpty {
				state.tabRuntime.mutateRuntime(forItemID: itemID) {
					$0.provisionalURL = targetURL
					$0.liveFavicon = nil
				}
				_ = targetURL.withCString { api.pointee.tab_navigate?(runtime.handle, $0) ?? RI_FAILED }
			}
		}

		if closedAny && tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		// Record MRU if active space has an active item.
		if let activeSpace = state.activeSpace {
			openProfileIfNeeded(activeSpace.profileID)
			if let activeItemID = activeSpace.activeItemID {
				tabMRUHistory.recordActivation(activeItemID, in: activeSpace.id)
			}
			if state.isProfileReady(activeSpace.profileID) {
				hydrateDormantFavicons(for: activeSpace.profileID)
			}
		}

		syncWindowHostActiveState()
		reconcileStage()
		if activeContextChanged {
			let isReady = state.activeSpace.map { state.isProfileReady($0.profileID) } ?? false
			syncExtensionsForActiveContext(forceRefresh: isReady)
		}
		refresh()
	}

	// MARK: - Focus-Aware Cmd+Z / Shift+Cmd+Z & Edit Menu Routing

	func isWebContentFirstResponder() -> Bool {
		guard let responderView = window.firstResponder as? NSView else { return false }
		return responderView.isDescendant(of: layout.stage.webHostView)
			|| responderView.isDescendant(of: layout.stage.splitContainerView)
			|| responderView.isDescendant(of: layout.stage.peekContainerView.peekHostView)
	}

	func focusedWebContentTabHandle() -> ri_handle? {
		guard isWebContentFirstResponder(),
		      let responderView = window.firstResponder as? NSView else {
			return nil
		}
		if layout.stage.peekModel.isPresented,
		   responderView.isDescendant(of: layout.stage.peekContainerView.peekHostView),
		   let peekHandle = state.activePeekTabHandle {
			return peekHandle
		}
		if layout.stage.isSplitMode {
			for pane in layout.stage.paneViews where responderView.isDescendant(of: pane.webHostView) {
				if let handle = state.tabRuntime.handle(forItemID: pane.itemID) {
					return handle
				}
			}
		}
		return state.activeAttachedHandle
	}

	/// Queries Wave 1A's `tab_is_focused_element_editable` API for the currently
	/// focused web view. Returns `nil` when web content is not first responder
	/// or the host SDK does not advertise `RI_CAP_EDITABLE_STATE`.
	func focusedWebEditableState() -> (handle: ri_handle, isEditable: Bool)? {
		guard let handle = focusedWebContentTabHandle(),
		      let editable = sdkBridge.isFocusedElementEditable(forTab: handle) else {
			return nil
		}
		return (handle, editable)
	}

	func isAuxiliaryKeyWindowFocused() -> Bool {
		guard let keyWindow = keyWindowProvider(), keyWindow !== window else {
			return false
		}
		if focusedUndockedDevToolsTabHandle() != nil {
			return false
		}
		return true
	}

	func activeEditableTextResponder(in targetWindow: NSWindow? = nil) -> NSText? {
		let activeWindow = targetWindow ?? keyWindowProvider() ?? window
		guard let text = activeWindow.firstResponder as? NSText, text.isEditable else {
			return nil
		}
		return text
	}

	func dispatchTextUndoOrRedo(_ isUndo: Bool, targetWindow: NSWindow, sender: Any?) {
		let selector = NSSelectorFromString(isUndo ? "undo:" : "redo:")
		if let text = activeEditableTextResponder(in: targetWindow) {
			if text.responds(to: selector) {
				NSApp.sendAction(selector, to: text, from: sender)
			} else if isUndo {
				text.undoManager?.undo()
			} else {
				text.undoManager?.redo()
			}
			return
		}
		if let responder = targetWindow.firstResponder {
			if responder.responds(to: selector) {
				NSApp.sendAction(selector, to: responder, from: sender)
			} else if isUndo {
				responder.undoManager?.undo()
			} else {
				responder.undoManager?.redo()
			}
		}
	}

	func validateTextUndoOrRedo(_ menuItem: NSMenuItem, isUndo: Bool, targetWindow: NSWindow) -> Bool {
		let defaultTitle = isUndo ? "Undo" : "Redo"
		let undoManager: UndoManager?
		if let text = activeEditableTextResponder(in: targetWindow) {
			undoManager = text.undoManager
		} else {
			undoManager = targetWindow.firstResponder?.undoManager
		}
		guard let undoManager else {
			menuItem.title = defaultTitle
			return false
		}
		if isUndo {
			guard undoManager.canUndo else {
				menuItem.title = defaultTitle
				return false
			}
			let name = undoManager.undoActionName
			menuItem.title = name.isEmpty ? defaultTitle : "Undo \(name)"
			return true
		} else {
			guard undoManager.canRedo else {
				menuItem.title = defaultTitle
				return false
			}
			let name = undoManager.redoActionName
			menuItem.title = name.isEmpty ? defaultTitle : "Redo \(name)"
			return true
		}
	}

	func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool {
		if Self.isDevToolsOwnedCommand(command) && isDockedDevToolsFirstResponderInMainWindow() {
			return true
		}
		guard isWebContentFirstResponder() else {
			lastUseBothShortcutPress = nil
			return false
		}
		if command == .undoWorkspace || command == .redoWorkspace {
			// When Wave 1A's editable-state API is available, handle Cmd+Z /
			// Shift+Cmd+Z deterministically in perform(): editable DOM inputs
			// dispatch Chromium's Undo/Redo edit command, while non-editable
			// pages trigger workspace undo without RenderWidgetHostViewCocoa
			// swallowing the key equivalent.
			if focusedWebEditableState() != nil {
				return false
			}
			return true
		}
		switch preferences.conflictPriority(for: command) {
		case .preferRiArc:
			lastUseBothShortcutPress = nil
			return false
		case .preferWebsite:
			lastUseBothShortcutPress = nil
			return true
		case .useBoth:
			let timestamp = now()
			if let previous = lastUseBothShortcutPress,
			   previous.command == command,
			   timestamp.timeIntervalSince(previous.timestamp) <= Self.useBothShortcutDoublePressWindow {
				lastUseBothShortcutPress = nil
				return false
			}
			lastUseBothShortcutPress = (command: command, timestamp: timestamp)
			return true
		}
	}

	@objc func performMenuCommand(_ item: NSMenuItem) {
		guard let command = item.representedObject as? BrowserCommand else { return }
		if case .closeTab(nil) = command,
		   let keyWindow = keyWindowProvider(),
		   keyWindow !== window {
			keyWindow.performClose(item)
			return
		}
		// 1. Settings / auxiliary windows stay strictly in AppKit for Undo/Redo.
		if (command == .undoWorkspace || command == .redoWorkspace),
		   isAuxiliaryKeyWindowFocused(),
		   let keyWindow = keyWindowProvider() {
			dispatchTextUndoOrRedo(command == .undoWorkspace, targetWindow: keyWindow, sender: item)
			return
		}
		// 2. Focused DevTools (docked or undocked) owns DevTools Undo/Redo & DevTools commands.
		if let dtHandle = focusedDevToolsTabHandle() {
			if command == .undoWorkspace {
				if sdkBridge.hasDevToolsHostingAPI {
					_ = sdkBridge.executeDevToolsEditCommand("Undo", forTab: dtHandle)
				}
				return
			}
			if command == .redoWorkspace {
				if sdkBridge.hasDevToolsHostingAPI {
					_ = sdkBridge.executeDevToolsEditCommand("Redo", forTab: dtHandle)
				}
				return
			}
			if Self.isDevToolsOwnedCommand(command) {
				return
			}
		}
		if let undockedHandle = focusedUndockedDevToolsTabHandle(),
		   let controller = state.tabRuntime.undockedDevToolsWindows[undockedHandle] {
			switch command {
			case .toggleDevTools, .toggleConsole, .inspectElement, .reload, .reloadIgnoringCache:
				if devToolsWindow(controller, performCommand: command) {
					return
				}
			default:
				break
			}
		}
		// 3. AppKit editable text fields always use native text Undo/Redo.
		if (command == .undoWorkspace || command == .redoWorkspace),
		   activeEditableTextResponder() != nil {
			let activeWindow = keyWindowProvider() ?? window
			dispatchTextUndoOrRedo(command == .undoWorkspace, targetWindow: activeWindow, sender: item)
			return
		}
		// 4. Web page with focused editable DOM input dispatches Chromium edit command.
		if (command == .undoWorkspace || command == .redoWorkspace),
		   let editableState = focusedWebEditableState(),
		   editableState.isEditable {
			let editCmd = (command == .undoWorkspace) ? "Undo" : "Redo"
			_ = editCmd.withCString { api.pointee.tab_execute_edit_command?(editableState.handle, $0) ?? RI_UNSUPPORTED }
			return
		}
		// 5. Non-editable web page / sidebar / stage triggers workspace command.
		perform(command)
	}

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		guard let command = menuItem.representedObject as? BrowserCommand else { return false }
		// 1. Settings / auxiliary windows stay strictly in AppKit for Undo/Redo.
		if (command == .undoWorkspace || command == .redoWorkspace),
		   isAuxiliaryKeyWindowFocused(),
		   let keyWindow = keyWindowProvider() {
			return validateTextUndoOrRedo(menuItem, isUndo: command == .undoWorkspace, targetWindow: keyWindow)
		}
		// 2. Focused DevTools (docked or undocked).
		if let dtHandle = focusedDevToolsTabHandle() {
			switch command {
			case .undoWorkspace:
				menuItem.title = "Undo"
				return sdkBridge.hasDevToolsHostingAPI
			case .redoWorkspace:
				menuItem.title = "Redo"
				return sdkBridge.hasDevToolsHostingAPI
			case .closeTab(nil):
				if let keyWindow = keyWindowProvider(), keyWindow !== window {
					return keyWindow.styleMask.contains(.closable)
				}
			case .toggleDevTools:
				menuItem.state = isDevToolsOpen(for: dtHandle) ? .on : .off
				return true
			case .toggleConsole, .inspectElement, .reload, .reloadIgnoringCache:
				return true
			default:
				if Self.isDevToolsOwnedCommand(command) {
					return false
				}
			}
		}
		switch command {
		case .closeTab(nil):
			if let keyWindow = keyWindowProvider(), keyWindow !== window {
				menuItem.title = "Close Window"
				return keyWindow.styleMask.contains(.closable)
			}
			if !isAnyOmnibarOpen && state.activePeek == nil && targetItemID(for: nil) == nil {
				menuItem.title = "Close Window"
			} else if let activeItem = state.activeItem,
			          activeItem.section == .pinned || activeItem.section == .favorite {
				menuItem.title = "Close Tab"
			} else {
				menuItem.title = "Archive Tab"
			}
		case .undoWorkspace:
			if activeEditableTextResponder() != nil {
				let activeWindow = keyWindowProvider() ?? window
				return validateTextUndoOrRedo(menuItem, isUndo: true, targetWindow: activeWindow)
			}
			if let editableState = focusedWebEditableState(), editableState.isEditable {
				menuItem.title = "Undo"
				return api.pointee.tab_execute_edit_command != nil
			}
			if let actionName = undoStack.undoActionName {
				menuItem.title = "Undo \(actionName)"
			} else {
				menuItem.title = "Undo"
			}
		case .redoWorkspace:
			if activeEditableTextResponder() != nil {
				let activeWindow = keyWindowProvider() ?? window
				return validateTextUndoOrRedo(menuItem, isUndo: false, targetWindow: activeWindow)
			}
			if let editableState = focusedWebEditableState(), editableState.isEditable {
				menuItem.title = "Redo"
				return api.pointee.tab_execute_edit_command != nil
			}
			if let actionName = undoStack.redoActionName {
				menuItem.title = "Redo \(actionName)"
			} else {
				menuItem.title = "Redo"
			}
		case .toggleSidebar:
			menuItem.title = layout.presentation.pinned ? "Hide Sidebar" : "Show Sidebar"
		case .togglePinnedTabsCollapsed:
			let collapsed = state.activeSpace.map { state.snapshot.collapsedPinnedSpaceIDs.contains($0.id) } ?? false
			menuItem.title = collapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs"
		case .expandCurrentSplit:
			menuItem.title = isCurrentSplitExpanded() ? "Restore Split Sizes" : "Expand Current Split"
		case .togglePinActiveTab:
			let isPinnedOrFavorite = state.activeItem.map { $0.section == .pinned || $0.section == .favorite } ?? false
			menuItem.title = isPinnedOrFavorite ? "Unpin Tab" : "Pin Tab"
		case .toggleMuteTab:
			let isMuted = state.activeItem.flatMap { state.tabRuntime.runtime(forItemID: $0.id)?.isMuted ?? $0.isMuted } ?? false
			menuItem.title = isMuted ? "Unmute Tab" : "Mute Tab"
			menuItem.state = isMuted ? .on : .off
		case .toggleDevTools:
			let isOpen = state.activeAttachedHandle.map { isDevToolsOpen(for: $0) } ?? false
			menuItem.state = isOpen ? .on : .off
		case .toggleDeveloperMode:
			let isEnabled = state.activeAttachedHandle != nil && state.isDeveloperModeEnabled
			menuItem.title = isEnabled
				? "Turn off Developer Mode for this site"
				: "Turn on Developer Mode for this site"
			menuItem.state = isEnabled ? .on : .off
		default:
			break
		}
		if ArcModalPresenter.isPresented(in: window) {
			if command == .quit && ArcModalPresenter.activeModalID(in: window) != .quitConfirmation {
				return canPerform(command)
			}
			return false
		}
		return canPerform(command)
	}
}
