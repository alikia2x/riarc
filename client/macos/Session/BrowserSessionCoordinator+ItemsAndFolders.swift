import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Item & Folder Lifecycle

	func activateItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let clearedThemePreview = previewingTheme != nil
			|| layout.sidebar.model.previewedTheme != nil
			|| layout.sidebar.model.isCreatingSpace
		if clearedThemePreview {
			previewingTheme = nil
			layout.sidebar.model.previewedTheme = nil
			layout.sidebar.model.isCreatingSpace = false
		}
		if state.activePeek != nil {
			dismissPeek(restoreFocus: false)
		}
		let targetSpace: SpaceRecord?
		if item.section == .favorite {
			if let current = state.activeSpace, current.profileID == item.profileID {
				targetSpace = current
			} else {
				targetSpace = state.firstSpace(forProfile: item.profileID)
			}
		} else {
			targetSpace = item.spaceID.flatMap { state.space(for: $0) }
		}
		guard let targetSpace else { return }

		let previousSplitGroup = state.activeSplitGroup
		let targetSplitGroup = state.splitGroup(forItem: item.id).flatMap { group in
			state.splitMembers(for: group.id).count >= 2 ? group : nil
		}
		let hadReadyLiveHandle = state.isProfileReady(item.profileID) && state.tabRuntime.hasLiveTab(forItemID: item.id)
		let hadDormantSplitMember: Bool = {
			guard let targetSplitGroup else { return false }
			return state.splitMembers(for: targetSplitGroup.id).contains { !state.tabRuntime.hasLiveTab(forItemID: $0.id) }
		}()

		let didChangeSpace = state.activeSpace?.id != targetSpace.id
		cancelContextMenu()
		if didChangeSpace && isAnyOmnibarOpen {
			commandBarDismiss()
		}

		// Model-first update, then single declarative stage reconciliation.
		let previousActiveItemID = state.activeItem?.id
		let activeTimestamp = now()
		if didChangeSpace {
			state.setActiveSpaceIDInMemory(targetSpace.id)
		}
		var touchedItemIDs: [UUID] = [item.id]
		if let previousActiveItemID, previousActiveItemID != item.id {
			state.updateItemInMemory(previousActiveItemID) { $0.lastActiveAt = activeTimestamp }
			touchedItemIDs.append(previousActiveItemID)
		}
		state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = item.id }
		state.updateItemInMemory(item.id) { $0.lastActiveAt = activeTimestamp }
		tabMRUHistory.recordActivation(item.id, in: targetSpace.id)
		scheduleActivationPersistence(
			activeSpaceID: didChangeSpace ? targetSpace.id : nil,
			activeItemSpaceID: targetSpace.id,
			activeItemID: item.id,
			lastActiveItemIDs: touchedItemIDs,
			at: activeTimestamp
		)

		if didChangeSpace {
			syncWindowHostActiveState()
		}
		reconcileStage()

		if hadReadyLiveHandle {
			scheduleActiveTabThumbnailCapture()
			if !didChangeSpace && !clearedThemePreview && !hadDormantSplitMember && lastAppliedSpaceTheme == targetSpace.theme {
				refreshForActiveTabSwitch(syncSplitPanes: targetSplitGroup != nil || previousSplitGroup != nil)
			} else {
				refresh()
			}
			return
		}
		refresh()
	}

	func resetItemToAnchor(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned,
		      let anchorURL = item.anchorURL, !anchorURL.isEmpty else { return }

		state.tabRuntime.pendingScrollRestoreByItemID.removeValue(forKey: itemID)
		if let handle = state.tabRuntime.handle(forItemID: itemID) {
			let normalizedAnchor = SidebarItemRecord.normalizedURLForComparison(anchorURL)
			let provisionalTarget = state.tabRuntime.provisionalURL(forHandle: handle).flatMap {
				SidebarItemRecord.normalizedURLForComparison($0)
			}
			let isProvisionalAway = provisionalTarget != nil && provisionalTarget != normalizedAnchor
			if !item.isAwayFromAnchor && !isProvisionalAway {
				if state.activeItem?.id != itemID {
					activateItem(itemID)
				}
				return
			}
			let committed = performUndoableMutation(actionTitle: "Reset Tab", operation: "reset item to anchor") {
				try store.resetToAnchor(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
			}
			guard committed else { return }
			state.tabRuntime.mutateRuntime(forItemID: itemID) {
				$0.provisionalURL = anchorURL
				$0.liveFavicon = nil
			}
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
			report(anchorURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED },
			       operation: "navigate to anchor")
			if state.activeItem?.id != itemID {
				activateItem(itemID)
			} else {
				refresh()
			}
		} else {
			let committed = performUndoableMutation(actionTitle: "Reset Tab", operation: "clear current URL on reset") {
				try store.clearCurrentURL(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
			}
			guard committed else { return }
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
			activateItem(itemID)
		}
	}

	func hasResettableTabsInActiveSpace() -> Bool {
		guard let spaceID = state.activeSpace?.id else { return false }
		return state.snapshot.items.contains { item in
			item.spaceID == spaceID
				&& item.kind == .tab
				&& item.section == .pinned
				&& item.isAwayFromAnchor
		}
	}

	func resetAllTabsInActiveSpace() {
		guard let spaceID = state.activeSpace?.id else { return }
		let resettable = state.snapshot.items.filter { item in
			item.spaceID == spaceID
				&& item.kind == .tab
				&& item.section == .pinned
				&& item.isAwayFromAnchor
				&& !(item.anchorURL ?? "").isEmpty
		}
		guard !resettable.isEmpty else { return }
		let committed = performUndoableMutation(actionTitle: "Reset All Tabs", operation: "reset all tabs in space") {
			for item in resettable {
				if state.tabRuntime.hasLiveTab(forItemID: item.id) {
					try store.resetToAnchor(itemID: item.id)
				} else {
					try store.clearCurrentURL(itemID: item.id)
				}
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: item.id, isSleeping: false, savedScroll: nil)
				}
			}
		}
		guard committed else { return }
		for item in resettable {
			state.tabRuntime.pendingScrollRestoreByItemID.removeValue(forKey: item.id)
			guard let anchorURL = item.anchorURL, !anchorURL.isEmpty else { continue }
			if let handle = state.tabRuntime.handle(forItemID: item.id) {
				state.tabRuntime.mutateRuntime(forItemID: item.id) {
					$0.provisionalURL = anchorURL
					$0.liveFavicon = nil
				}
				report(anchorURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED },
				       operation: "navigate to anchor")
			}
			requestCachedFavicon(for: item.id, profileID: item.profileID, url: anchorURL)
		}
		refresh()
	}

	func replaceItemAnchorURL(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned,
		      let current = item.currentURL,
		      !current.isEmpty,
		      current != item.anchorURL else { return }
		let committed = performUndoableMutation(actionTitle: "Replace Anchor URL", operation: "replace anchor URL") {
			try store.replaceAnchorURL(itemID: itemID)
		}
		guard committed else { return }
		if !state.tabRuntime.hasLiveTab(forItemID: itemID) {
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: current)
		}
		refresh()
	}

	func renameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		let normalized: String?
		if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			normalized = customTitle
		} else {
			normalized = nil
		}
		guard item.customTitle != normalized else { return }
		let committed = performUndoableMutation(actionTitle: "Rename Tab", operation: "rename item") {
			try store.renameItem(itemID: itemID, customTitle: customTitle)
		}
		guard committed else { return }
		refresh()
	}

	func closeItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		if dispatchBeforeUnloadForCloseIfNeeded(itemID: itemID) {
			return
		}
		if item.section == .favorite || item.section == .pinned {
			_ = unloadPinnedOrFavoriteItem(itemID, recordUndo: true)
			return
		}
		_ = closeAndArchiveTodayItem(itemID, archiveID: nil, recordUndo: true)
	}

	@discardableResult
	func unloadPinnedOrFavoriteItem(_ itemID: UUID, recordUndo: Bool = true) -> Bool {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else {
			return false
		}
		let previousSplitGroup = state.splitGroup(forItem: itemID)
		let previousSplitMembers = previousSplitGroup.map { state.splitMembers(for: $0.id).map(\.id) } ?? []
		let splitPartnerIDs = previousSplitMembers.filter { $0 != itemID }

		let teardown = teardownLiveTab(
			for: itemID,
			operation: "close tab",
			abortOnCloseFailure: true
		)
		guard teardown.succeeded else { return false }
		let wasAttached = teardown.wasAttached

		state.profileRuntime.clearPendingActivationItem(itemID)
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		let activeSpaceID = state.activeSpace?.id
		let referencingSpaces = state.snapshot.spaces.filter { $0.activeItemID == itemID }
		var spacesToReassign = referencingSpaces
		if wasAttached, let space = state.activeSpace, !spacesToReassign.contains(where: { $0.id == space.id }) {
			spacesToReassign.append(space)
		}

		var nextActiveBySpaceID: [UUID: UUID?] = [:]
		for space in spacesToReassign {
			let splitPartner = splitPartnerIDs.compactMap { state.item(for: $0) }.first
			let nextLive = splitPartner ?? state.displayedTabItems(for: space).first {
				$0.id != itemID && state.tabRuntime.hasLiveTab(forItemID: $0.id)
			}
			nextActiveBySpaceID[space.id] = nextLive?.id
		}

		let actionTitle = previousSplitGroup != nil ? "Remove from Split View" : "Unload Tab"
		let committed = performUndoableMutation(
			actionTitle: actionTitle,
			operation: "close pinned item",
			unloadedItemIDs: [itemID],
			recordUndo: recordUndo
		) {
			try store.clearCurrentURL(itemID: itemID)
			if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
				try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			}
			if previousSplitGroup != nil {
				try store.removeItemFromSplitGroup(itemID: itemID)
			}
			for space in spacesToReassign {
				let nextID = nextActiveBySpaceID[space.id] ?? nil
				try store.setActiveItem(spaceID: space.id, itemID: nextID)
			}
		}
		guard committed else {
			refresh()
			return false
		}

		for (spaceID, nextID) in nextActiveBySpaceID {
			if let nextID {
				tabMRUHistory.recordActivation(nextID, in: spaceID)
			}
		}
		if let anchorURL = state.item(for: itemID)?.anchorURL, !anchorURL.isEmpty {
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
		}
		if spacesToReassign.contains(where: { $0.id == activeSpaceID })
			|| (previousSplitGroup != nil && state.activeSpace?.id == item.spaceID) {
			reconcileStage()
		}
		refresh()
		return true
	}

	@discardableResult
	func closeAndArchiveTodayItem(_ itemID: UUID, archiveID: UUID?, recordUndo: Bool = true) -> ArchiveRecord? {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .today,
		      let spaceID = item.spaceID else {
			return nil
		}
		let activeSpaceBeforeClose = state.activeSpace
		let ownerSpaceBeforeClose = state.space(for: spaceID)
		let wasActiveItem = (activeSpaceBeforeClose?.activeItemID == itemID) || (ownerSpaceBeforeClose?.activeItemID == itemID)
		let previousSplitGroupID = item.splitGroupID
		let splitPartnerIDs = previousSplitGroupID.map { groupID in
			state.splitMembers(for: groupID).map(\.id).filter { $0 != itemID }
		} ?? []

		let selectionSpace = ownerSpaceBeforeClose ?? activeSpaceBeforeClose
		let todayCandidates = state.displayedTabItems(for: selectionSpace).filter {
			$0.section == .today || state.tabRuntime.hasLiveTab(forItemID: $0.id)
		}
		let closedCandidateIndex = todayCandidates.firstIndex(where: { $0.id == itemID })
		let activeCandidateIndex = selectionSpace?.activeItemID.flatMap { activeID in
			todayCandidates.firstIndex(where: { $0.id == activeID })
		}

		let teardown = teardownLiveTab(
			for: itemID,
			operation: "close tab",
			abortOnCloseFailure: true
		)
		guard teardown.succeeded else { return nil }
		let wasAttached = teardown.wasAttached

		state.profileRuntime.clearPendingActivationItem(itemID)
		state.tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
		clearDownloadTabAssociations(forItemIDs: [itemID])
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		var resolvedNextItemID: UUID?
		if wasActiveItem || wasAttached {
			resolvedNextItemID = splitPartnerIDs.first { state.item(for: $0) != nil }
			if resolvedNextItemID == nil, let closedIdx = closedCandidateIndex {
				var remaining = todayCandidates
				remaining.remove(at: closedIdx)
				if let nextIdx = TabSelection.afterClosing(closedIdx, active: activeCandidateIndex, remaining: remaining.count) {
					resolvedNextItemID = remaining[nextIdx].id
				}
			}
		}

		do {
			let archiveIDMap = archiveID.map { [itemID: $0] } ?? [:]
			let archiveRecord: ArchiveRecord? = try performUndoableMutation(
				actionName: "Close Tab",
				touchesArchives: true,
				recordUndo: recordUndo
			) {
				let archived = try store.archiveTodayItems(
					spaceID: spaceID,
					itemIDs: [itemID],
					reason: .closed,
					archivedAt: now(),
					archiveIDsByItemID: archiveIDMap
				)
				guard let record = archived.first else {
					return (nil, [])
				}
				if wasActiveItem || wasAttached {
					try store.setActiveItem(spaceID: spaceID, itemID: resolvedNextItemID)
				}
				return (record, [record])
			}
			guard let archiveRecord else { return nil }
			if let resolvedNextItemID {
				tabMRUHistory.recordActivation(resolvedNextItemID, in: spaceID)
			}
			if (wasActiveItem || wasAttached || previousSplitGroupID != nil) && state.activeSpace?.id == spaceID {
				reconcileStage()
			}
			refresh()
			return archiveRecord
		} catch {
			reportStoreError(error, operation: "archive and close today item")
			refresh()
			return nil
		}
	}

	private func resolvedTargetSpaceID(forProfile profileID: UUID, preferredSpaceID: UUID? = nil) -> UUID? {
		if let preferredSpaceID,
		   let preferred = state.space(for: preferredSpaceID),
		   preferred.profileID == profileID {
			return preferredSpaceID
		}
		if let activeSpace = state.activeSpace, activeSpace.profileID == profileID {
			return activeSpace.id
		}
		return state.firstSpace(forProfile: profileID)?.id
	}

	func pinItem(_ itemID: UUID, spaceID: UUID? = nil, parentFolderID: UUID? = nil, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		guard let targetSpaceID = resolvedTargetSpaceID(
			forProfile: item.profileID,
			preferredSpaceID: spaceID ?? item.spaceID
		) else { return }
		do {
			try performItemMove(
				item,
				toSection: .pinned,
				spaceID: targetSpaceID,
				parentFolderID: parentFolderID,
				index: index,
				assignAnchorIfMissing: true,
				actionName: "Pin Tab"
			)
		} catch {
			reportStoreError(error, operation: "pin item")
		}
	}

	func unpinItem(_ itemID: UUID, spaceID: UUID? = nil, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		guard let targetSpaceID = resolvedTargetSpaceID(
			forProfile: item.profileID,
			preferredSpaceID: spaceID ?? item.spaceID
		) else { return }
		do {
			try performItemMove(
				item,
				toSection: .today,
				spaceID: targetSpaceID,
				parentFolderID: nil,
				index: index ?? 0,
				assignAnchorIfMissing: false,
				actionName: "Unpin Tab"
			)
		} catch {
			reportStoreError(error, operation: "unpin item")
		}
	}

	func promoteToFavorite(_ itemID: UUID, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		do {
			try performItemMove(
				item,
				toSection: .favorite,
				spaceID: nil,
				parentFolderID: nil,
				index: index,
				assignAnchorIfMissing: true,
				actionName: "Add to Favorites"
			)
		} catch {
			reportStoreError(error, operation: "promote item to favorite")
		}
	}

	func demoteFromFavorite(
		_ itemID: UUID,
		toSection section: SidebarSection = .pinned,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		index: Int? = nil
	) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      section == .pinned || section == .today else { return }
		guard let targetSpaceID = resolvedTargetSpaceID(
			forProfile: item.profileID,
			preferredSpaceID: spaceID
		) else { return }
		do {
			try performItemMove(
				item,
				toSection: section,
				spaceID: targetSpaceID,
				parentFolderID: section == .pinned ? parentFolderID : nil,
				index: index,
				assignAnchorIfMissing: false,
				actionName: "Move from Favorites"
			)
		} catch {
			reportStoreError(error, operation: "demote item from favorite")
		}
	}

	@discardableResult
	func createFolder(
		title: String,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		iconName: String? = "folder",
		colorTintHex: String? = nil,
		index: Int? = nil
	) throws -> SidebarItemRecord {
		let targetSpaceID = spaceID ?? state.activeSpace?.id
		guard let targetSpaceID, let targetSpace = state.space(for: targetSpaceID) else {
			throw WorkspaceStoreError.notFound("active space")
		}
		if let parentFolderID {
			guard let parentFolder = state.item(for: parentFolderID),
			      parentFolder.kind == .folder,
			      parentFolder.section == .pinned,
			      parentFolder.spaceID == targetSpace.id,
			      parentFolder.profileID == targetSpace.profileID else {
				throw WorkspaceStoreError.invalidContainer(
					"Nested folders can only be created inside pinned folders in the same Space."
				)
			}
		}
		let siblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: .pinned,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID
		)
		let folder = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID,
			section: .pinned,
			kind: .folder,
			title: title,
			iconName: iconName,
			colorTintHex: colorTintHex,
			isCollapsed: false,
			sortOrder: siblings.count
		)
		try performUndoableMutation(actionName: "New Folder") {
			try store.insertItem(folder)
			if let index {
				try store.moveItem(
					itemID: folder.id,
					toSection: .pinned,
					spaceID: targetSpace.id,
					parentFolderID: parentFolderID,
					index: index
				)
			}
		}
		refresh()
		return state.item(for: folder.id) ?? folder
	}

	func renameFolder(_ folderID: UUID, title: String) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try performUndoableMutation(actionName: "Rename Folder") {
			if folder.customTitle != nil {
				try store.renameItem(itemID: folderID, customTitle: nil)
			}
			try store.updateFolderAppearance(
				itemID: folderID,
				title: title,
				iconName: folder.iconName,
				colorTintHex: folder.colorTintHex
			)
		}
		refresh()
	}

	func updateFolderAppearance(
		_ folderID: UUID,
		title: String? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil,
		overrideColorTint: Bool = false
	) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		let resolvedTitle = title ?? folder.title
		let resolvedIcon = iconName ?? folder.iconName
		let resolvedTint = overrideColorTint ? colorTintHex : (colorTintHex ?? folder.colorTintHex)
		try performUndoableMutation(actionName: "Edit Folder") {
			try store.updateFolderAppearance(
				itemID: folderID,
				title: resolvedTitle,
				iconName: resolvedIcon,
				colorTintHex: resolvedTint
			)
		}
		refresh()
	}

	func moveItem(
		_ itemID: UUID,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int? = nil,
		targetProfileID: UUID? = nil
	) throws {
		if state.item(for: itemID) == nil {
			try reloadSnapshot()
		}
		guard let item = state.item(for: itemID) else {
			throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
		}
		try performItemMove(
			item,
			toSection: section,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			index: index,
			targetProfileID: targetProfileID,
			assignAnchorIfMissing: false
		)
	}

	/// Executes the SQLite statements for moving an item (without reloading or
	/// recording undo) so composite mutations like cross-space `addItemToSplit`
	/// can compose move + split atomically inside one SQLite transaction.
	func performItemMoveSQLiteOnly(
		_ item: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		targetProfileID: UUID? = nil,
		assignAnchorIfMissing: Bool
	) throws {
		let resolvedTargetProfileID: UUID
		if section == .favorite {
			resolvedTargetProfileID = targetProfileID ?? item.profileID
		} else {
			resolvedTargetProfileID = spaceID.flatMap { state.space(for: $0)?.profileID }
				?? targetProfileID
				?? item.profileID
		}
		let isCrossProfile = resolvedTargetProfileID != item.profileID
		let wasActiveInCurrentSpace = state.activeSpace?.activeItemID == item.id
			&& state.activeSpace?.profileID == item.profileID

		if assignAnchorIfMissing,
		   (section == .pinned || section == .favorite),
		   item.kind == .tab,
		   (item.anchorURL == nil || item.anchorURL?.isEmpty == true) {
			try store.replaceAnchorURL(itemID: item.id)
		}
		try store.moveItem(
			itemID: item.id,
			toSection: section,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			index: index,
			targetProfileID: resolvedTargetProfileID
		)
		if section == .pinned,
		   let targetSpaceID = spaceID,
		   state.snapshot.collapsedPinnedSpaceIDs.contains(targetSpaceID) {
			var expanded = state.snapshot.collapsedPinnedSpaceIDs
			expanded.remove(targetSpaceID)
			try store.setCollapsedPinnedSpaceIDs(expanded)
		}
		if wasActiveInCurrentSpace,
		   !isCrossProfile,
		   let currentSpace = state.activeSpace,
		   (section == .favorite || spaceID == currentSpace.id) {
			try store.setActiveItem(spaceID: currentSpace.id, itemID: item.id)
		}
	}

	func performItemMove(
		_ item: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		targetProfileID: UUID? = nil,
		assignAnchorIfMissing: Bool,
		recordUndo: Bool = true,
		actionName: String = "Move Tab"
	) throws {
		let resolvedTargetProfileID: UUID
		if section == .favorite {
			resolvedTargetProfileID = targetProfileID ?? item.profileID
		} else {
			resolvedTargetProfileID = spaceID.flatMap { state.space(for: $0)?.profileID }
				?? targetProfileID
				?? item.profileID
		}
		let isCrossProfile = resolvedTargetProfileID != item.profileID
		let movedSubtreeIDs = item.kind == .folder ? state.descendantIDs(of: item.id) : [item.id]
		let resolvedActionName = item.kind == .folder ? "Move Folder" : actionName

		try performUndoableMutation(
			actionName: resolvedActionName,
			recordUndo: recordUndo
		) {
			try performItemMoveSQLiteOnly(
				item,
				toSection: section,
				spaceID: spaceID,
				parentFolderID: parentFolderID,
				index: index,
				targetProfileID: resolvedTargetProfileID,
				assignAnchorIfMissing: assignAnchorIfMissing
			)
		}

		if isCrossProfile {
			for movedID in movedSubtreeIDs {
				closeLiveHandleOnly(for: movedID)
				state.profileRuntime.clearPendingActivationItem(movedID)
				state.tabRuntime.exemptionsByItemID.removeValue(forKey: movedID)
				tabMRUHistory.remove(movedID)
				tabPreviewCache.remove(movedID)
			}
			if tabSwitcherController.isActive {
				cancelTabSwitcher()
			}
			if state.isProfileReady(resolvedTargetProfileID) {
				hydrateDormantFavicons(for: resolvedTargetProfileID)
			}
		}

		if let activeSpace = state.activeSpace,
		   activeSpace.activeItemID == item.id {
			tabMRUHistory.recordActivation(item.id, in: activeSpace.id)
		}

		reconcileStage()
		refresh()
	}

	func toggleFolderCollapsed(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let nextCollapsed = !folder.isCollapsed
		do {
			try store.setFolderCollapsed(itemID: folderID, isCollapsed: nextCollapsed)
			state.updateItemInMemory(folderID) { $0.isCollapsed = nextCollapsed }
			refresh()
		} catch {
			reportStoreError(error, operation: "toggle folder collapsed")
		}
	}

	func togglePinnedSectionCollapsed(_ spaceID: UUID) {
		guard state.space(for: spaceID) != nil else { return }
		var nextSet = state.snapshot.collapsedPinnedSpaceIDs
		if nextSet.contains(spaceID) {
			nextSet.remove(spaceID)
		} else {
			nextSet.insert(spaceID)
		}
		do {
			try store.setCollapsedPinnedSpaceIDs(nextSet)
			state.snapshot.collapsedPinnedSpaceIDs = nextSet
			refresh()
		} catch {
			reportStoreError(error, operation: "toggle pinned section collapsed")
		}
	}

	func deleteFolder(
		_ folderID: UUID,
		archiveIDsByItemID: [UUID: UUID] = [:],
		showUndoToast: Bool = true
	) {
		guard let folder = state.item(for: folderID),
		      folder.kind == .folder,
		      folder.spaceID != nil else {
			return
		}
		let subtreeIDs = state.descendantIDs(of: folderID)
		let subtreeSet = Set(subtreeIDs)
		let activeSpaceBefore = state.activeSpace
		let wasActiveItemID = activeSpaceBefore?.activeItemID.flatMap { subtreeSet.contains($0) ? $0 : nil }

		for id in subtreeIDs {
			closeLiveHandleOnly(for: id)
			state.profileRuntime.clearPendingActivationItem(id)
			state.tabRuntime.exemptionsByItemID.removeValue(forKey: id)
			tabMRUHistory.remove(id)
			tabPreviewCache.remove(id)
		}
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}
		clearDownloadTabAssociations(forItemIDs: subtreeSet)

		let nextLiveCandidateID: UUID? = {
			guard wasActiveItemID != nil, let space = activeSpaceBefore else { return nil }
			return state.displayedTabItems(for: space).first {
				!subtreeSet.contains($0.id) && state.tabRuntime.hasLiveTab(forItemID: $0.id)
			}?.id
		}()

		do {
			_ = try performUndoableMutation(
				actionName: "Delete Folder",
				touchesArchives: true
			) {
				let result = try store.archiveAndDeleteFolderSubtree(
					folderID: folderID,
					reason: .closed,
					archivedAt: now(),
					archiveIDsByItemID: archiveIDsByItemID
				)
				if wasActiveItemID != nil, let space = activeSpaceBefore {
					try store.setActiveItem(spaceID: space.id, itemID: nextLiveCandidateID)
				}
				return (result, result.archives)
			}
			if let nextLiveCandidateID, let spaceID = activeSpaceBefore?.id {
				tabMRUHistory.recordActivation(nextLiveCandidateID, in: spaceID)
			}
			reconcileStage()
			if showUndoToast {
				layout.showToast(
					"Folders deleted! Use \u{2318}Z to undo.",
					duration: 4.0,
					showsDefaultIcon: false,
					keycapToken: "\u{2318}Z"
				)
			}
		} catch {
			reportStoreError(error, operation: "delete folder")
		}
		refresh()
	}

	func removePinnedItem(_ itemID: UUID) {
		removePinnedOrFavoriteItem(itemID, expectedSection: .pinned)
	}

	func removeFavoriteItem(_ itemID: UUID) {
		removePinnedOrFavoriteItem(itemID, expectedSection: .favorite)
	}

	private func removePinnedOrFavoriteItem(_ itemID: UUID, expectedSection: SidebarSection) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == expectedSection else {
			return
		}
		let previousSplitGroup = state.splitGroup(forItem: itemID)
		let splitPartnerIDs = previousSplitGroup.map { group in
			state.splitMembers(for: group.id).map(\.id).filter { $0 != itemID }
		} ?? []
		let teardown = teardownLiveTab(
			for: itemID,
			operation: "close tab",
			abortOnCloseFailure: true
		)
		guard teardown.succeeded else { return }

		state.profileRuntime.clearPendingActivationItem(itemID)
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}
		clearDownloadTabAssociations(forItemIDs: [itemID])

		let referencingSpaces = state.snapshot.spaces.filter { $0.activeItemID == itemID }
		var nextActiveBySpaceID: [UUID: UUID?] = [:]
		for space in referencingSpaces {
			let splitPartner = splitPartnerIDs.compactMap { state.item(for: $0) }.first
			let nextLive = splitPartner ?? state.displayedTabItems(for: space).first {
				$0.id != itemID && state.tabRuntime.hasLiveTab(forItemID: $0.id)
			}
			nextActiveBySpaceID[space.id] = nextLive?.id
		}

		let actionTitle = expectedSection == .favorite ? "Remove Favorite" : "Remove Pinned Tab"
		let committed = performUndoableMutation(
			actionTitle: actionTitle,
			operation: expectedSection == .favorite ? "remove favorite item" : "remove pinned item"
		) {
			try store.deleteItem(itemID: itemID)
			for space in referencingSpaces {
				try store.setActiveItem(spaceID: space.id, itemID: nextActiveBySpaceID[space.id] ?? nil)
			}
		}
		guard committed else {
			refresh()
			return
		}
		for (spaceID, nextID) in nextActiveBySpaceID {
			if let nextID {
				tabMRUHistory.recordActivation(nextID, in: spaceID)
			}
		}
		reconcileStage()
		refresh()
	}

	func copyItemLink(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      let rawURL = item.effectiveURL else { return }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return }
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(trimmed) : trimmed
		clipboard.writeString(output)
		layout.showToast(
			"Copied Link",
			duration: 2.5,
			shareURL: SidebarSplitShareHelper.shareableURL(for: output)
		)
	}

	func copyItemLinkAsMarkdown(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      let rawURL = item.effectiveURL else { return }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return }
		let markdown = MainMenuController.formatMarkdownLink(
			title: item.displayTitle,
			url: trimmed,
			stripTrackingParameters: preferences.stripTrackingParametersOnCopy
		)
		clipboard.writeString(markdown)
		layout.showToast("Copied URL as Markdown")
	}

	func copyFolderLinks(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let subtreeIDs = state.descendantIDs(of: folderID)
		var links: [String] = []
		for id in subtreeIDs where id != folderID {
			guard let item = state.item(for: id),
			      item.kind == .tab,
			      let rawURL = item.effectiveURL else { continue }
			let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { continue }
			let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(trimmed) : trimmed
			links.append(output)
		}
		guard !links.isEmpty else { return }
		clipboard.writeString(links.joined(separator: "\n"))
		layout.showToast(links.count == 1 ? "Copied Link" : "Copied \(links.count) Links")
	}

	func copyFolderLinksAsMarkdown(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let subtreeIDs = state.descendantIDs(of: folderID)
		var links: [String] = []
		for id in subtreeIDs where id != folderID {
			guard let item = state.item(for: id),
			      item.kind == .tab,
			      let rawURL = item.effectiveURL else { continue }
			let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { continue }
			links.append(
				MainMenuController.formatMarkdownLink(
					title: item.displayTitle,
					url: trimmed,
					stripTrackingParameters: preferences.stripTrackingParametersOnCopy
				)
			)
		}
		guard !links.isEmpty else { return }
		clipboard.writeString(links.joined(separator: "\n"))
		layout.showToast(links.count == 1 ? "Copied URL as Markdown" : "Copied \(links.count) Links as Markdown")
	}

	func setAllFoldersCollapsed(_ collapsed: Bool) {
		guard let spaceID = state.activeSpace?.id else { return }
		let folders = state.snapshot.items.filter {
			$0.spaceID == spaceID && $0.kind == .folder && $0.isCollapsed != collapsed
		}
		guard !folders.isEmpty else { return }
		do {
			for folder in folders {
				try store.setFolderCollapsed(itemID: folder.id, isCollapsed: collapsed)
				state.updateItemInMemory(folder.id) { $0.isCollapsed = collapsed }
			}
			refresh()
		} catch {
			reportStoreError(error, operation: collapsed ? "collapse all folders" : "expand all folders")
		}
	}

	func updateItemIcon(_ itemID: UUID, iconName: String?) {
		guard let item = state.item(for: itemID) else { return }
		let normalized = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolved = (normalized?.isEmpty == false) ? normalized : nil
		guard item.iconName != resolved else { return }
		let committed = performUndoableMutation(actionTitle: "Change Icon", operation: "update item icon") {
			try store.setItemIcon(itemID: itemID, iconName: iconName)
		}
		guard committed else { return }
		refresh()
	}

	func setItemAnchorURL(_ itemID: UUID, anchorURL: String) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else { return }
		guard let resolvedURL = EditPinnedURLModalView.validatedURL(anchorURL),
		      resolvedURL != item.anchorURL else { return }
		let committed = performUndoableMutation(actionTitle: "Edit URL", operation: "set item anchor URL") {
			try store.setItemAnchorURL(itemID: itemID, anchorURL: resolvedURL)
		}
		guard committed else { return }
		if !state.tabRuntime.hasLiveTab(forItemID: itemID) || state.item(for: itemID)?.currentURL == nil {
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: resolvedURL)
		}
		refresh()
	}

	@discardableResult
	func duplicateItem(_ itemID: UUID) -> SidebarItemRecord? {
		guard let original = state.item(for: itemID) else { return nil }
		if original.kind == .folder && original.section != .pinned {
			return nil
		}
		let siblings = state.containerSiblings(
			profileID: original.profileID,
			section: original.section,
			spaceID: original.spaceID,
			parentFolderID: original.parentFolderID
		)
		let targetIndex = siblings.firstIndex(where: { $0.id == original.id }).map { $0 + 1 } ?? siblings.count
		let createdAt = now()

		var descendantClones: [SidebarItemRecord] = []

		func buildClone(
			source: SidebarItemRecord,
			targetSpaceID: UUID?,
			targetParentFolderID: UUID?,
			targetSection: SidebarSection,
			sortOrder: Int,
			isRoot: Bool
		) -> SidebarItemRecord {
			let clone = SidebarItemRecord(
				profileID: source.profileID,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				section: targetSection,
				kind: source.kind,
				title: source.title,
				customTitle: source.customTitle,
				anchorURL: source.anchorURL,
				currentURL: source.kind == .tab ? source.effectiveURL : nil,
				iconName: source.iconName,
				colorTintHex: source.colorTintHex,
				isCollapsed: source.isCollapsed,
				sortOrder: sortOrder,
				createdAt: createdAt,
				lastActiveAt: createdAt
			)
			if !isRoot {
				descendantClones.append(clone)
			}
			if source.kind == .folder {
				let children = state.containerSiblings(
					profileID: source.profileID,
					section: source.section,
					spaceID: source.spaceID,
					parentFolderID: source.id
				)
				for (idx, child) in children.enumerated() {
					_ = buildClone(
						source: child,
						targetSpaceID: targetSpaceID,
						targetParentFolderID: clone.id,
						targetSection: targetSection,
						sortOrder: idx,
						isRoot: false
					)
				}
			}
			return clone
		}

		let rootClone = buildClone(
			source: original,
			targetSpaceID: original.spaceID,
			targetParentFolderID: original.parentFolderID,
			targetSection: original.section,
			sortOrder: siblings.count,
			isRoot: true
		)

		let shouldActivateClone = (original.kind == .tab && original.section == .today && original.spaceID != nil)
		let actionTitle = original.kind == .folder ? "Duplicate Folder" : "Duplicate Tab"
		let committed = performUndoableMutation(actionTitle: actionTitle, operation: "duplicate item") {
			try store.insertSubtreeTransaction(
				root: rootClone,
				descendants: descendantClones,
				targetIndex: targetIndex
			)
			if shouldActivateClone, let spaceID = original.spaceID {
				try store.setActiveItem(spaceID: spaceID, itemID: rootClone.id)
			}
		}
		guard committed else { return nil }
		if shouldActivateClone, let spaceID = original.spaceID {
			tabMRUHistory.recordActivation(rootClone.id, in: spaceID)
			reconcileStage()
		}
		refresh()
		return state.item(for: rootClone.id) ?? rootClone
	}

	func openItemInSplitView(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section != .favorite,
		      item.spaceID != nil else { return }
		if state.activeItem?.id == itemID {
			if createNewSplitPane() != nil {
				perform(.editLocation)
			}
			return
		}
		if let active = state.activeItem,
		   active.kind == .tab,
		   active.section != .favorite,
		   active.spaceID == item.spaceID {
			addItemToSplit(itemID, with: active.id)
			activateItem(itemID)
			return
		}
		activateItem(itemID)
		if createNewSplitPane() != nil {
			perform(.editLocation)
		}
	}

	func moveItemToSpace(
		_ itemID: UUID,
		spaceID: UUID,
		section: SidebarSection = .pinned,
		parentFolderID: UUID? = nil
	) {
		guard let item = state.item(for: itemID),
		      let destinationSpace = state.space(for: spaceID) else { return }
		if item.kind == .folder && item.section != .pinned {
			return
		}
		let resolvedSection: SidebarSection = item.kind == .folder ? .pinned : section
		let resolvedSpaceID: UUID? = resolvedSection == .favorite ? nil : spaceID
		let resolvedParentID: UUID? = (resolvedSection == .pinned || resolvedSection == .today) ? parentFolderID : nil
		do {
			try performItemMove(
				item,
				toSection: resolvedSection,
				spaceID: resolvedSpaceID,
				parentFolderID: resolvedParentID,
				index: nil,
				targetProfileID: destinationSpace.profileID,
				assignAnchorIfMissing: true,
				actionName: item.kind == .folder ? "Move Folder to Space" : "Move Tab to Space"
			)
		} catch {
			reportStoreError(error, operation: "move item to space")
		}
	}

	func moveFavorite(_ itemID: UUID, toProfile targetProfileID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite,
		      item.profileID != targetProfileID,
		      state.snapshot.profiles.contains(where: { $0.id == targetProfileID }) else {
			return
		}

		let activeSpaceBeforeMove = state.activeSpace
		let wasActiveInCurrentSpace = activeSpaceBeforeMove?.activeItemID == itemID
		let wasAttached = state.tabRuntime.handle(forItemID: itemID).map {
			state.activeAttachedHandle == $0 || state.tabRuntime.isAttached($0)
		} ?? false

		closeLiveHandleOnly(for: itemID)
		state.profileRuntime.clearPendingActivationItem(itemID)
		state.tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		let nextLiveID: UUID? = {
			guard (wasActiveInCurrentSpace || wasAttached), let currentSpace = activeSpaceBeforeMove else { return nil }
			return state.displayedTabItems(for: currentSpace).first {
				$0.id != itemID && state.tabRuntime.hasLiveTab(forItemID: $0.id)
			}?.id
		}()

		let committed = performUndoableMutation(actionTitle: "Move Favorite", operation: "move favorite to profile") {
			try store.moveFavoriteToProfile(itemID: itemID, targetProfileID: targetProfileID)
			if (wasActiveInCurrentSpace || wasAttached), let currentSpace = activeSpaceBeforeMove {
				try store.setActiveItem(spaceID: currentSpace.id, itemID: nextLiveID)
			}
		}
		guard committed else {
			refresh()
			return
		}
		if state.isProfileReady(targetProfileID) {
			hydrateDormantFavicons(for: targetProfileID)
		}
		if let nextLiveID, let spaceID = activeSpaceBeforeMove?.id {
			tabMRUHistory.recordActivation(nextLiveID, in: spaceID)
		}
		reconcileStage()
		refresh()
	}

	/// Inserts a newly created Chromium tab handle into Today tabs. Always closes
	/// `handle` via `closeUncommittedHandle` if validation or SQLite persistence
	/// fails so no orphaned WebContents leaks in the engine.
	@discardableResult
	func insertTodayTab(
		handle: ri_handle,
		profileID: UUID,
		sourceItem: SidebarItemRecord?,
		url: String?,
		title: String,
		insertAtTopByDefault: Bool,
		inBackground: Bool
	) -> Bool {
		guard let targetSpace = sourceItem?.spaceID.flatMap({ state.space(for: $0) }) ?? state.firstSpace(forProfile: profileID) else {
			closeUncommittedHandle(handle, operation: "close uncommitted today tab without space")
			return false
		}
		let normalizedURL: String? = (url?.isEmpty == false) ? url : nil
		let targetParentFolderID: UUID?
		let targetIndex: Int?

		if let sourceItem, sourceItem.spaceID == targetSpace.id, sourceItem.section == .today {
			targetParentFolderID = sourceItem.parentFolderID
			let siblings = state.containerSiblings(
				profileID: profileID,
				section: .today,
				spaceID: targetSpace.id,
				parentFolderID: targetParentFolderID
			)
			if let sourcePos = siblings.firstIndex(where: { $0.id == sourceItem.id }) {
				targetIndex = sourcePos + 1
			} else {
				targetIndex = siblings.count
			}
		} else if let sourceItem, sourceItem.section == .favorite || sourceItem.section == .pinned {
			targetParentFolderID = nil
			targetIndex = 0
		} else if insertAtTopByDefault {
			targetParentFolderID = nil
			targetIndex = 0
		} else {
			targetParentFolderID = nil
			targetIndex = nil
		}

		let siblings = state.containerSiblings(
			profileID: profileID,
			section: .today,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID
		)
		let createdAt = now()
		let item = SidebarItemRecord(
			profileID: profileID,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID,
			section: .today,
			kind: .tab,
			title: title,
			anchorURL: nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		do {
			try store.withTransaction {
				try store.insertItem(item)
				if let targetIndex {
					try store.moveItem(
						itemID: item.id,
						toSection: .today,
						spaceID: targetSpace.id,
						parentFolderID: targetParentFolderID,
						index: targetIndex
					)
				}
			}
			try reloadSnapshot()
		} catch {
			closeUncommittedHandle(handle, operation: "close uncommitted today tab on store failure")
			reportStoreError(error, operation: "insert today tab")
			return false
		}

		var runtime = LiveTabRuntimeState(itemID: item.id, profileID: profileID, handle: handle)
		runtime.provisionalURL = normalizedURL
		runtime.committedURL = normalizedURL
		state.tabRuntime.registerLiveTab(runtime)
		syncWindowHostTabs(forProfile: profileID)

		if !inBackground {
			if state.activeSpace?.id == targetSpace.id {
				activateItem(item.id)
				return true
			} else {
				do {
					try store.setActiveItem(spaceID: targetSpace.id, itemID: item.id)
					state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = item.id }
					tabMRUHistory.recordActivation(item.id, in: targetSpace.id)
				} catch {
					reportStoreError(error, operation: "set background space active item")
				}
			}
		}
		refresh()
		return true
	}

	func sleepActiveTab() {
		guard let activeID = state.activeItem?.id else { return }
		_ = sleepItem(activeID)
	}

	@discardableResult
	func sleepItem(_ itemID: UUID, recordUndo: Bool = true) -> Bool {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      !item.isSleeping,
		      state.tabRuntime.hasLiveTab(forItemID: itemID) else {
			return false
		}
		tabSleepManager.cancelProbe(for: itemID)

		let teardown = teardownLiveTab(
			for: itemID,
			operation: "sleep tab",
			abortOnCloseFailure: true,
			clearRecoveryState: true,
			clearAudioExemption: true,
			cancelSleepProbe: false
		)
		guard teardown.succeeded else { return false }

		state.profileRuntime.clearPendingActivationItem(itemID)

		let excludedIDs: Set<UUID>
		if let group = state.splitGroup(forItem: itemID) {
			excludedIDs = Set(state.splitMembers(for: group.id).map(\.id))
		} else {
			excludedIDs = [itemID]
		}

		let activeSpaceID = state.activeSpace?.id
		let affectedSpaces = state.snapshot.spaces.filter { space in
			if let activeID = space.activeItemID, excludedIDs.contains(activeID) {
				return true
			}
			return teardown.wasAttached && space.id == activeSpaceID
		}

		var nextActiveBySpaceID: [UUID: UUID?] = [:]
		for space in affectedSpaces {
			let nextLive = state.displayedTabItems(for: space).first { candidate in
				!excludedIDs.contains(candidate.id)
					&& !candidate.isSleeping
					&& state.tabRuntime.hasLiveTab(forItemID: candidate.id)
			}
			nextActiveBySpaceID[space.id] = nextLive?.id
		}

		let committed = performUndoableMutation(
			actionTitle: "Sleep Tab",
			operation: "persist sleeping tab state",
			recordUndo: recordUndo
		) {
			try store.setTabSleeping(itemID: itemID, isSleeping: true, savedScroll: nil)
			for space in affectedSpaces {
				try store.setActiveItem(spaceID: space.id, itemID: nextActiveBySpaceID[space.id] ?? nil)
			}
		}
		guard committed else {
			refresh()
			return false
		}

		for (spaceID, nextID) in nextActiveBySpaceID {
			if let nextID {
				tabMRUHistory.recordActivation(nextID, in: spaceID)
			}
		}
		if affectedSpaces.contains(where: { $0.id == activeSpaceID }) {
			reconcileStage()
		}
		refresh()
		return true
	}

	// MARK: - Auto-Archive, Clear, Tidy & Restore

	func setTabExemption(_ flags: TabExemptionFlags, for itemID: UUID) {
		if flags == TabExemptionFlags() {
			tabExemptions.removeValue(forKey: itemID)
		} else {
			tabExemptions[itemID] = flags
		}
	}

	func setAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {
		do {
			try store.setAutoArchiveSchedule(schedule)
			state.snapshot.autoArchiveSchedule = schedule
			refresh()
		} catch {
			reportStoreError(error, operation: "set auto-archive schedule")
		}
	}

	func setTabSleepSchedule(_ schedule: TabSleepSchedule) {
		do {
			try store.setTabSleepSchedule(schedule)
			state.snapshot.tabSleepSchedule = schedule
			refresh()
		} catch {
			reportStoreError(error, operation: "set tab sleep schedule")
		}
	}

	func runTabSleepSweep() {
		tabSleepManager.runSweep()
	}

	func reloadItem(_ itemID: UUID, ignoreCache: Bool = false) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		if let handle = state.tabRuntime.handle(forItemID: itemID) {
			scriptTracker.cancelRequests(forTabHandle: handle)
			let status = api.pointee.tab_reload?(handle, ignoreCache ? 1 : 0) ?? RI_FAILED
			if status == RI_OK {
				recoveryMonitor.clearState(for: itemID)
				refresh()
				return
			}
			report(status, operation: ignoreCache ? "reload ignoring cache" : "reload")
			closeLiveHandleOnly(for: itemID, clearRecoveryState: false)
		}
		if state.isProfileReady(item.profileID) {
			if ensureLiveHandle(for: item) != nil {
				recoveryMonitor.clearState(for: itemID)
			}
			let isVisibleTarget = (state.activeItem?.id == item.id)
				|| state.activeSplitMembers.contains(where: { $0.id == item.id })
			if isVisibleTarget {
				reconcileStage()
			}
		} else {
			openProfileIfNeeded(item.profileID)
			state.profileRuntime.mutateSession(item.profileID) { $0.pendingActivationItemID = item.id }
		}
		refresh()
	}

	@discardableResult
	func runAutoArchiveSweep(now overrideNow: Date? = nil) -> [ArchiveRecord] {
		let currentTime = overrideNow ?? now()
		let staleIDs = AutoArchiveEvaluator.staleTodayTabIDs(
			snapshot: state.snapshot,
			schedule: state.snapshot.autoArchiveSchedule,
			exemptionsByItemID: effectiveExemptions(),
			now: currentTime
		)
		guard !staleIDs.isEmpty else { return [] }

		var spaceOrder: [UUID] = []
		var idsBySpace: [UUID: [UUID]] = [:]
		for itemID in staleIDs {
			guard let spaceID = state.item(for: itemID)?.spaceID else { continue }
			if idsBySpace[spaceID] == nil {
				spaceOrder.append(spaceID)
			}
			idsBySpace[spaceID, default: []].append(itemID)
		}

		var archived: [ArchiveRecord] = []
		for spaceID in spaceOrder {
			guard let ids = idsBySpace[spaceID] else { continue }
			archived.append(
				contentsOf: archiveTodayBatch(
					in: spaceID,
					itemIDs: ids,
					reason: .autoArchived,
					archivedAt: currentTime,
					recordUndo: false,
					actionName: "Auto-Archive Tabs"
				)
			)
		}
		return archived
	}

	func clearableTodayItems(in spaceID: UUID? = nil) -> [SidebarItemRecord] {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id,
		      let space = state.space(for: targetSpaceID) else {
			return []
		}
		let todayTabs = state.snapshot.items
			.filter {
				$0.profileID == space.profileID
					&& $0.spaceID == targetSpaceID
					&& $0.section == .today
					&& $0.kind == .tab
			}
			.sorted(by: WorkspaceSessionState.sortComparator)
		guard !todayTabs.isEmpty else { return [] }

		let exemptions = effectiveExemptions()
		let selectedTodayTabs = todayTabs.filter { exemptions[$0.id]?.isActiveTab == true }
		let unselectedTodayTabs = todayTabs.filter { exemptions[$0.id]?.isActiveTab != true }

		let candidates = (!selectedTodayTabs.isEmpty && !unselectedTodayTabs.isEmpty)
			? unselectedTodayTabs
			: todayTabs
		return candidates.filter { exemptions[$0.id]?.isProtectedFromClear != true }
	}

	@discardableResult
	func clearTodayTabs(in spaceID: UUID? = nil) -> [ArchiveRecord] {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else {
			return []
		}
		let clearableItems = clearableTodayItems(in: targetSpaceID)
		let clearableIDs = clearableItems.map(\.id)
		guard !clearableIDs.isEmpty else { return [] }
		return archiveTodayBatch(
			in: targetSpaceID,
			itemIDs: clearableIDs,
			reason: .cleared,
			archivedAt: now(),
			recordUndo: true,
			actionName: "Clear Today Tabs"
		)
	}

	@discardableResult
	func archiveTabsBelow(_ itemID: UUID) -> [ArchiveRecord] {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .today,
		      let spaceID = item.spaceID,
		      let space = state.space(for: spaceID) else {
			return []
		}
		let orderedTodayTabs = state.displayedTabItems(for: space).filter {
			$0.section == .today && $0.kind == .tab
		}
		guard let clickedIndex = orderedTodayTabs.firstIndex(where: { $0.id == itemID }) else {
			return []
		}
		let anchorIndex: Int
		if let groupID = item.splitGroupID {
			anchorIndex = orderedTodayTabs.lastIndex(where: { $0.splitGroupID == groupID }) ?? clickedIndex
		} else {
			anchorIndex = clickedIndex
		}
		guard anchorIndex + 1 < orderedTodayTabs.count else { return [] }
		let belowIDs = Array(orderedTodayTabs[(anchorIndex + 1)...]).map(\.id)
		return archiveTodayBatch(
			in: spaceID,
			itemIDs: belowIDs,
			reason: .closed,
			archivedAt: now(),
			recordUndo: true,
			actionName: "Archive Tabs Below"
		)
	}

	@discardableResult
	func archiveTabsAbove(_ itemID: UUID) -> [ArchiveRecord] {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .today,
		      let spaceID = item.spaceID,
		      let space = state.space(for: spaceID) else {
			return []
		}
		let orderedTodayTabs = state.displayedTabItems(for: space).filter {
			$0.section == .today && $0.kind == .tab
		}
		guard let clickedIndex = orderedTodayTabs.firstIndex(where: { $0.id == itemID }) else {
			return []
		}
		let anchorIndex: Int
		if let groupID = item.splitGroupID {
			anchorIndex = orderedTodayTabs.firstIndex(where: { $0.splitGroupID == groupID }) ?? clickedIndex
		} else {
			anchorIndex = clickedIndex
		}
		guard anchorIndex > 0 else { return [] }
		let aboveIDs = Array(orderedTodayTabs[..<anchorIndex]).map(\.id)
		return archiveTodayBatch(
			in: spaceID,
			itemIDs: aboveIDs,
			reason: .closed,
			archivedAt: now(),
			recordUndo: true,
			actionName: "Archive Tabs Above"
		)
	}

	@discardableResult
	func archiveOtherTabs(_ itemID: UUID) -> [ArchiveRecord] {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .today,
		      let spaceID = item.spaceID,
		      let space = state.space(for: spaceID) else {
			return []
		}
		let keepGroupID = item.splitGroupID
		let otherIDs = state.displayedTabItems(for: space)
			.filter {
				$0.section == .today
					&& $0.kind == .tab
					&& $0.id != itemID
					&& (keepGroupID == nil || $0.splitGroupID != keepGroupID)
			}
			.map(\.id)
		guard !otherIDs.isEmpty else { return [] }
		return archiveTodayBatch(
			in: spaceID,
			itemIDs: otherIDs,
			reason: .closed,
			archivedAt: now(),
			recordUndo: true,
			actionName: "Archive Other Tabs"
		)
	}

	@discardableResult
	func tidyTodayTabs(in spaceID: UUID? = nil) -> TidyTabsResult? {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else {
			return nil
		}
		let groups = TidyTabsOrganizer.organize(items: state.snapshot.items, spaceID: targetSpaceID)
		do {
			let result = try performUndoableMutation(actionName: "Tidy Tabs") {
				try store.tidyTodayTabs(spaceID: targetSpaceID, groups: groups)
			}
			if state.activeSpace?.id == targetSpaceID {
				reconcileStage()
			}
			refresh()
			return result
		} catch {
			reportStoreError(error, operation: "tidy today tabs")
			return nil
		}
	}

	@discardableResult
	func restoreArchivedTab(_ archiveID: UUID) -> SidebarItemRecord? {
		do {
			guard let beforeArchive = try store.fetchArchive(id: archiveID) else {
				return nil
			}
			let restored = try performUndoableMutation(
				actionName: "Reopen Tab",
				touchesArchives: true,
				beforeArchives: [beforeArchive]
			) {
				let item = try store.restoreArchivedItem(archiveID: archiveID)
				if let spaceID = item.spaceID {
					try store.setActiveItem(spaceID: spaceID, itemID: item.id)
					if state.activeSpace?.id != spaceID {
						try store.setActiveSpace(id: spaceID)
					}
				}
				return (item, [])
			}
			if let spaceID = restored.spaceID {
				tabMRUHistory.recordActivation(restored.id, in: spaceID)
			}
			syncWindowHostActiveState()
			reconcileStage()
			refresh()
			return state.item(for: restored.id) ?? restored
		} catch {
			reportStoreError(error, operation: "restore archived tab")
			return nil
		}
	}

	@discardableResult
	func reopenLastClosedTab() -> SidebarItemRecord? {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			return nil
		}
		do {
			guard let latest = try store.listArchives(profileID: profileID, limit: 1).first else {
				return nil
			}
			return restoreArchivedTab(latest.id)
		} catch {
			reportStoreError(error, operation: "reopen last closed tab")
			return nil
		}
	}

	func searchArchives(query: String, limit: Int = 20) -> [ArchiveRecord] {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			return []
		}
		do {
			return try store.searchArchives(profileID: profileID, query: query, limit: limit)
		} catch {
			reportStoreError(error, operation: "search archives")
			return []
		}
	}

	func deleteArchive(_ archiveID: UUID) {
		do {
			guard let existing = try store.fetchArchive(id: archiveID) else { return }
			_ = try performUndoableMutation(
				actionName: "Delete Archive",
				touchesArchives: true,
				beforeArchives: [existing]
			) {
				try store.deleteArchive(archiveID: archiveID)
				return ((), [])
			}
			refreshArchivesStream()
			refresh()
		} catch {
			reportStoreError(error, operation: "delete archive")
		}
	}

	func clearArchives() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		do {
			let beforeArchives = try store.loadAllArchives(profileID: profileID)
			guard !beforeArchives.isEmpty else { return }
			_ = try performUndoableMutation(
				actionName: "Clear Archives",
				touchesArchives: true,
				beforeArchives: beforeArchives
			) {
				try store.clearArchives(profileID: profileID)
				return ((), [])
			}
			refreshArchivesStream()
			refresh()
		} catch {
			reportStoreError(error, operation: "clear archives")
		}
	}

	private func archiveTodayBatch(
		in spaceID: UUID,
		itemIDs: [UUID],
		reason: ArchiveReason,
		archivedAt: Date,
		archiveIDsByItemID: [UUID: UUID] = [:],
		recordUndo: Bool,
		actionName: String
	) -> [ArchiveRecord] {
		guard !itemIDs.isEmpty else { return [] }
		let spaceBefore = state.space(for: spaceID)
		let activeItemIDBefore = spaceBefore?.activeItemID

		var closableIDs: [UUID] = []
		closableIDs.reserveCapacity(itemIDs.count)
		var activeStageCleared = false

		for itemID in itemIDs {
			let teardown = teardownLiveTab(
				for: itemID,
				operation: "close archived today tab",
				abortOnCloseFailure: true
			)
			guard teardown.succeeded else { continue }
			if teardown.wasAttached {
				activeStageCleared = true
			}
			state.profileRuntime.clearPendingActivationItem(itemID)
			state.tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
			clearDownloadTabAssociations(forItemIDs: [itemID])
			tabMRUHistory.remove(itemID)
			tabPreviewCache.remove(itemID)
			closableIDs.append(itemID)
		}
		if !closableIDs.isEmpty && tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		guard !closableIDs.isEmpty else { return [] }
		let archivedSet = Set(closableIDs)
		let activeItemWasArchived = activeItemIDBefore.map { archivedSet.contains($0) } ?? false

		let nextLiveID: UUID? = {
			guard (activeItemWasArchived || activeStageCleared), let space = spaceBefore else { return nil }
			return state.displayedTabItems(for: space).first {
				!archivedSet.contains($0.id) && state.tabRuntime.hasLiveTab(forItemID: $0.id)
			}?.id
		}()

		do {
			let archived = try performUndoableMutation(
				actionName: actionName,
				touchesArchives: true,
				recordUndo: recordUndo
			) {
				let records = try store.archiveTodayItems(
					spaceID: spaceID,
					itemIDs: closableIDs,
					reason: reason,
					archivedAt: archivedAt,
					archiveIDsByItemID: archiveIDsByItemID
				)
				if activeItemWasArchived || activeStageCleared {
					try store.setActiveItem(spaceID: spaceID, itemID: nextLiveID)
				}
				return (records, records)
			}
			if let nextLiveID {
				tabMRUHistory.recordActivation(nextLiveID, in: spaceID)
			}
			if state.activeSpace?.id == spaceID {
				reconcileStage()
			}
			refresh()
			return archived
		} catch {
			reportStoreError(error, operation: "archive today batch")
			return []
		}
	}

	func syncActiveTabExemption() {
		var activeIDs = Set(state.activeSplitItems.map(\.id))
		if let activeID = state.activeItem?.id {
			activeIDs.insert(activeID)
		}
		for key in Array(tabExemptions.keys) {
			guard var flags = tabExemptions[key] else { continue }
			let shouldBeActive = activeIDs.contains(key)
			if flags.isActiveTab != shouldBeActive {
				flags.isActiveTab = shouldBeActive
				if flags == TabExemptionFlags() {
					tabExemptions.removeValue(forKey: key)
				} else {
					tabExemptions[key] = flags
				}
			}
		}
		for activeID in activeIDs {
			var flags = tabExemptions[activeID] ?? TabExemptionFlags()
			if !flags.isActiveTab {
				flags.isActiveTab = true
				tabExemptions[activeID] = flags
			}
		}
	}

	func effectiveExemptions() -> [UUID: TabExemptionFlags] {
		syncActiveTabExemption()
		return tabExemptions
	}
}
