import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Profile & Space Management

	@discardableResult
	func createProfile(name: String, engineKey: String? = nil) throws -> ProfileRecord {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Profile name must not be empty.")
		}
		let existingKeys = Set(state.snapshot.profiles.map(\.engineKey))
		let resolvedKey: String
		if let engineKey, ProfileKeySanitizer.isValid(engineKey), !existingKeys.contains(engineKey) {
			resolvedKey = engineKey
		} else {
			resolvedKey = ProfileKeySanitizer.sanitize(engineKey ?? trimmed, existingKeys: existingKeys)
		}
		let sortOrder = (state.snapshot.profiles.map(\.sortOrder).max() ?? -1) + 1
		let record = ProfileRecord(engineKey: resolvedKey, name: trimmed, sortOrder: sortOrder)
		try store.createProfile(record)
		try reloadSnapshot()
		refresh()
		return record
	}

	func renameProfile(_ profileID: UUID, name: String) throws {
		try store.renameProfile(id: profileID, name: name)
		try reloadSnapshot()
		refresh()
	}

	func deleteProfile(_ profileID: UUID) throws {
		let engineKeyToDelete = state.snapshot.profiles.first(where: { $0.id == profileID })?.engineKey
		let previousActiveSpaceID = state.activeSpace?.id
		if isAnyOmnibarOpen {
			commandBarDismiss()
		} else {
			clearCommandBarState()
		}
		if state.activePeek?.profileID == profileID {
			dismissPeek(restoreFocus: false)
		}
		let profileTabIDs = state.liveTabStates.values
			.filter { $0.profileID == profileID }
			.map(\.itemID)
		for itemID in profileTabIDs {
			closeLiveHandleOnly(for: itemID)
		}
		for item in state.items(inProfile: profileID) {
			state.faviconImagesByItemID.removeValue(forKey: item.id)
			tabExemptions.removeValue(forKey: item.id)
			tabMRUHistory.remove(item.id)
			tabPreviewCache.remove(item.id)
		}
		for space in state.snapshot.spaces where space.profileID == profileID {
			tabMRUHistory.removeSpace(space.id)
		}
		cancelTabSwitcher()
		var profileDownloadIDs = Set(state.snapshot.downloads.filter { $0.profileID == profileID }.map(\.id))
		for (recordID, trackedProfileID) in state.downloadProfileIDsByRecordID where trackedProfileID == profileID {
			profileDownloadIDs.insert(recordID)
		}
		for (recordID, pending) in pendingThrottledDownloads where pending.record.profileID == profileID {
			profileDownloadIDs.insert(recordID)
		}
		for recordID in profileDownloadIDs {
			pendingThrottledDownloads.removeValue(forKey: recordID)
			lastDownloadFlushAtByRecordID.removeValue(forKey: recordID)
			state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
			state.downloadProfileIDsByRecordID.removeValue(forKey: recordID)
			state.dismissedStackDownloadIDs.remove(recordID)
		}
		if pendingThrottledDownloads.isEmpty {
			downloadFlushTimer?.invalidate()
			downloadFlushTimer = nil
		}
		for (sdkID, recordID) in state.downloadRecordIDsBySDKID where profileDownloadIDs.contains(recordID) {
			state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
		}
		state.pendingActivationItemIDs.removeValue(forKey: profileID)
		state.pendingOpenURLs.removeValue(forKey: profileID)
		state.faviconStores.removeValue(forKey: profileID)?.close()
		if let omnibar = state.omnibarHandles.removeValue(forKey: profileID) {
			_ = api.pointee.omnibar_close?(omnibar)
		}
		historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != profileID }
		if let historySession = state.historyHandles.removeValue(forKey: profileID) {
			_ = api.pointee.history_close?(historySession)
		}
		if let profileHandle = state.profileHandles.removeValue(forKey: profileID) {
			state.profileIDsByHandle.removeValue(forKey: profileHandle)
			_ = api.pointee.profile_close?(profileHandle)
		}
		state.openingProfileIDs.remove(profileID)
		state.readyProfileIDs.remove(profileID)

		try store.deleteProfile(id: profileID)
		if let engineKeyToDelete, !engineKeyToDelete.isEmpty, sdkBridge.hasProfileDeleteDataAPI {
			let deleteStatus = sdkBridge.deleteProfileData(profileKey: engineKeyToDelete)
			if deleteStatus != RI_UNSUPPORTED {
				report(deleteStatus, operation: "delete profile data directory")
			}
		}
		try reloadSnapshot(refreshing: .all)
		if state.activeSpace?.id != previousActiveSpaceID, let nextSpace = state.activeSpace {
			activateSpaceContext(nextSpace)
		}
		refresh()
	}

	@discardableResult
	func createSpace(
		profileID: UUID,
		name: String,
		iconName: String = "sparkles",
		theme: SpaceTheme = .default
	) throws -> SpaceRecord {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		let sortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		let record = SpaceRecord(
			profileID: profileID,
			name: trimmed,
			iconName: iconName,
			theme: theme,
			sortOrder: sortOrder
		)
		try store.createSpace(record)
		try reloadSnapshot()
		refresh()
		return record
	}

	func switchToSpace(_ spaceID: UUID) {
		cancelTabSwitcher()
		previewingTheme = nil
		layout.sidebar.model.previewedTheme = nil
		layout.sidebar.model.isCreatingSpace = false
		guard let nextSpace = state.space(for: spaceID) else { return }
		if state.activePeek != nil && preferences.dismissPeekOnSpaceSwitch {
			dismissPeek(restoreFocus: false)
		}
		if state.snapshot.activeSpaceID == spaceID {
			refresh()
			return
		}
		let previousProfileID = state.activeSpace?.profileID
		if let prevAttached = state.activeAttachedHandle {
			cancelBackgroundThumbnailCapture(forTab: prevAttached)
		}
		let liveNextItem: SidebarItemRecord?
		if state.isProfileReady(nextSpace.profileID),
		   let activeItemID = nextSpace.activeItemID,
		   let item = state.item(for: activeItemID),
		   item.kind == .tab,
		   item.profileID == nextSpace.profileID,
		   item.section == .favorite || item.spaceID == nextSpace.id,
		   state.tabHandles[item.id] != nil {
			liveNextItem = item
		} else {
			liveNextItem = nil
		}
		let singleHostID = ObjectIdentifier(layout.stage.webHostView)
		if let liveNextItem, let nextHandle = state.tabHandles[liveNextItem.id] {
			if let nextGroup = state.splitGroup(forItem: liveNextItem.id),
			   state.splitMembers(for: nextGroup.id).count >= 2 {
				let nextMembers = state.splitMembers(for: nextGroup.id)
				ensureStageSplitPaneCallbacksWired()
				let descriptors = makeStagePaneDescriptors(for: nextMembers, focusedItemID: liveNextItem.id)
				layout.stage.setSplitPanes(
					descriptors,
					ratios: nextGroup.ratios,
					orientation: nextGroup.orientation,
					theme: nextSpace.theme
				)
				var switchedSplitHandles: Set<ri_handle> = []
				for member in nextMembers {
					if let h = ensureLiveHandle(for: member) {
						state.removeWarmPooledHandle(h)
						let host = layout.stage.webHostView(for: member.id)
						attachHandleIfNeeded(h, to: host)
						_ = api.pointee.tab_set_visible?(h, 1)
						host.pageHostView.fitContent()
						switchedSplitHandles.insert(h)
					}
				}
				for oldHandle in Array(state.attachedHandles) where !switchedSplitHandles.contains(oldHandle) {
					let wasInSingleStageHost = (state.attachedHostViewsByHandle[oldHandle] == singleHostID)
					exitHTML5FullScreenIfNeeded(forTab: oldHandle)
					_ = api.pointee.tab_set_visible?(oldHandle, 0)
					state.attachedHandles.remove(oldHandle)
					state.attachedHostViewsByHandle.removeValue(forKey: oldHandle)
					if wasInSingleStageHost
						&& state.itemIDsByTabHandle[oldHandle] != nil
						&& state.warmWebViewPoolCapacity > 0 {
						state.recordWarmPooledHandle(oldHandle)
					} else {
						_ = api.pointee.tab_detach?(oldHandle)
					}
				}
				evictOverflowWarmPooledHandles()
				state.activeAttachedHandle = nextHandle
				_ = api.pointee.tab_focus?(nextHandle)
				syncDevToolsHostingForStageIfNeeded()
			} else {
				if layout.stage.isSplitMode {
					layout.stage.setSplitPanes([], ratios: [], theme: nextSpace.theme)
				}
				switchEngineToLiveHandle(nextHandle)
			}
		}
		cancelContextMenu()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if liveNextItem == nil {
			layout.stage.setSplitPanes([], ratios: [], theme: nextSpace.theme)
			detachAllStageHandles()
		}
		state.setActiveSpaceIDInMemory(spaceID)
		scheduleActivationPersistence(activeSpaceID: spaceID)
		if liveNextItem != nil {
			if previousProfileID != nextSpace.profileID {
				hydrateDormantFavicons(for: nextSpace.profileID)
			}
		} else {
			activateSpaceContext(nextSpace)
		}
		if let activeInNextSpace = state.space(for: spaceID)?.activeItemID {
			tabMRUHistory.recordActivation(activeInNextSpace, in: spaceID)
		}
		refresh()
	}

	func renameSpace(_ spaceID: UUID, name: String) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldName = space.name
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		space.name = trimmed
		try store.updateSpace(space)
		try reloadSnapshot()
		if oldName != trimmed {
			undoStack.record(.renamedSpace(spaceID: spaceID, oldName: oldName, newName: trimmed))
		}
		refresh()
	}

	func updateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String? = nil) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		space.theme = theme
		if let iconName {
			space.iconName = iconName
		}
		try store.updateSpace(space)
		try reloadSnapshot()
		refresh()
	}

	func reassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldProfileID = space.profileID
		if oldProfileID != profileID {
			space.activeItemID = nil
			for item in state.items(inSpace: spaceID) {
				state.faviconImagesByItemID.removeValue(forKey: item.id)
			}
		}
		space.profileID = profileID
		try store.updateSpace(space)
		try reloadSnapshot()
		if oldProfileID != profileID, state.isProfileReady(profileID) {
			hydrateDormantFavicons(for: profileID)
		}
		if state.activeSpace?.id == spaceID && oldProfileID != profileID {
			if state.activePeek != nil {
				dismissPeek(restoreFocus: false)
			}
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			detachAllStageHandles()
			state.pendingActivationItemIDs.removeValue(forKey: oldProfileID)
			if let updated = state.space(for: spaceID) {
				activateSpaceContext(updated)
			}
		}
		refresh()
	}

	func reorderSpaces(orderedSpaceIDs: [UUID]) throws {
		let existingIDs = state.snapshot.spaces.map(\.id)
		let existingSet = Set(existingIDs)
		var sanitized: [UUID] = []
		var seen: Set<UUID> = []
		for id in orderedSpaceIDs where existingSet.contains(id) && !seen.contains(id) {
			sanitized.append(id)
			seen.insert(id)
		}
		for id in existingIDs where !seen.contains(id) {
			sanitized.append(id)
		}
		guard sanitized != existingIDs else { return }
		try store.reorderSpaces(profileID: nil, orderedSpaceIDs: sanitized)
		try reloadSnapshot()
		refresh()
	}

	func deleteSpace(_ spaceID: UUID) throws {
		guard let spaceBeforeDelete = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let itemsBeforeDelete = state.items(inSpace: spaceID)
		let splitGroupsBeforeDelete = state.snapshot.splitGroups.filter { $0.spaceID == spaceID }
		let wasActiveSpace = state.activeSpace?.id == spaceID
		if wasActiveSpace {
			if state.activePeek != nil {
				dismissPeek(restoreFocus: false)
			}
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
		}
		for item in itemsBeforeDelete {
			closeLiveHandleOnly(for: item.id)
			state.faviconImagesByItemID.removeValue(forKey: item.id)
			tabExemptions.removeValue(forKey: item.id)
			tabMRUHistory.remove(item.id)
			tabPreviewCache.remove(item.id)
		}
		tabMRUHistory.removeSpace(spaceID)
		cancelTabSwitcher()
		let archivedRecords = try store.deleteSpace(id: spaceID, archivedAt: now())
		try reloadSnapshot(refreshing: [.archives])
		if wasActiveSpace {
			detachAllStageHandles()
			if let nextSpace = state.activeSpace {
				activateSpaceContext(nextSpace)
			}
		}
		undoStack.record(
			.deletedSpace(
				space: spaceBeforeDelete,
				items: itemsBeforeDelete,
				wasActiveSpace: wasActiveSpace,
				splitGroups: splitGroupsBeforeDelete,
				archiveIDs: archivedRecords.map(\.id)
			)
		)
		layout.showToast("Space deleted! Use \u{2318}Z to undo.")
		refresh()
	}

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
		let readyLiveHandle: ri_handle? = state.isProfileReady(item.profileID) ? state.tabHandles[item.id] : nil
		let singleHostID = ObjectIdentifier(layout.stage.webHostView)
		var instantiatedDormantSplitMember = false
		if let readyLiveHandle {
			if let targetSplitGroup {
				let members = state.splitMembers(for: targetSplitGroup.id)
				ensureStageSplitPaneCallbacksWired()
				let descriptors = makeStagePaneDescriptors(for: members, focusedItemID: item.id)
				layout.stage.setSplitPanes(
					descriptors,
					ratios: targetSplitGroup.ratios,
					orientation: targetSplitGroup.orientation,
					theme: targetSpace.theme
				)
				var attachedTargetHandles: Set<ri_handle> = []
				for member in members {
					if state.tabHandles[member.id] == nil {
						instantiatedDormantSplitMember = true
					}
					if let h = ensureLiveHandle(for: member) {
						state.removeWarmPooledHandle(h)
						let host = layout.stage.webHostView(for: member.id)
						attachHandleIfNeeded(h, to: host)
						_ = api.pointee.tab_set_visible?(h, 1)
						host.pageHostView.fitContent()
						attachedTargetHandles.insert(h)
					}
				}
				for oldHandle in Array(state.attachedHandles) where !attachedTargetHandles.contains(oldHandle) {
					let wasInSingleStageHost = (state.attachedHostViewsByHandle[oldHandle] == singleHostID)
					cancelBackgroundThumbnailCapture(forTab: oldHandle)
					exitHTML5FullScreenIfNeeded(forTab: oldHandle)
					_ = api.pointee.tab_set_visible?(oldHandle, 0)
					state.attachedHandles.remove(oldHandle)
					state.attachedHostViewsByHandle.removeValue(forKey: oldHandle)
					if wasInSingleStageHost
						&& state.itemIDsByTabHandle[oldHandle] != nil
						&& state.warmWebViewPoolCapacity > 0 {
						state.recordWarmPooledHandle(oldHandle)
					} else {
						_ = api.pointee.tab_detach?(oldHandle)
					}
				}
				evictOverflowWarmPooledHandles()
				state.activeAttachedHandle = readyLiveHandle
				_ = api.pointee.tab_focus?(readyLiveHandle)
				syncDevToolsHostingForStageIfNeeded()
			} else {
				if layout.stage.isSplitMode {
					layout.stage.setSplitPanes([], ratios: [], theme: targetSpace.theme)
				}
				switchEngineToLiveHandle(readyLiveHandle)
			}
		}

		let didChangeSpace = state.activeSpace?.id != targetSpace.id
		if didChangeSpace {
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if readyLiveHandle == nil {
				layout.stage.setSplitPanes([], ratios: [], theme: targetSpace.theme)
				detachAllStageHandles()
			}
		} else {
			cancelContextMenu()
		}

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

		if readyLiveHandle != nil {
			scheduleActiveTabThumbnailCapture()
			if !didChangeSpace && !clearedThemePreview && !instantiatedDormantSplitMember && lastAppliedSpaceTheme == targetSpace.theme {
				refreshForActiveTabSwitch(syncSplitPanes: targetSplitGroup != nil || previousSplitGroup != nil)
			} else {
				refresh()
			}
			return
		}

		openProfileIfNeeded(item.profileID)
		guard state.isProfileReady(item.profileID) else {
			state.pendingActivationItemIDs[item.profileID] = item.id
			layout.stage.setSplitPanes([], ratios: [], theme: targetSpace.theme)
			detachAllStageHandles()
			refresh()
			return
		}

		if targetSplitGroup != nil {
			syncStageForActiveSelection()
		} else if !instantiateAndAttach(item) {
			detachAllStageHandles()
		}
		refresh()
	}

	func resetItemToAnchor(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned,
		      let anchorURL = item.anchorURL, !anchorURL.isEmpty else { return }

		state.pendingScrollRestore.removeValue(forKey: itemID)
		if let handle = state.tabHandles[itemID] {
			let normalizedAnchor = SidebarItemRecord.normalizedURLForComparison(anchorURL)
			let pendingTarget = state.pendingNavigations[handle].flatMap {
				SidebarItemRecord.normalizedURLForComparison($0)
			}
			let isPendingAway = pendingTarget != nil && pendingTarget != normalizedAnchor
			if !item.isAwayFromAnchor && !isPendingAway {
				if state.activeItem?.id != itemID {
					activateItem(itemID)
				}
				return
			}
			do {
				try store.resetToAnchor(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
				state.updateItemInMemory(itemID) {
					$0.currentURL = anchorURL
					$0.isSleeping = false
					$0.savedScrollX = nil
					$0.savedScrollY = nil
				}
			} catch {
				reportStoreError(error, operation: "reset item to anchor")
				return
			}
			state.pendingNavigations[handle] = anchorURL
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
			report(anchorURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED },
			       operation: "navigate to anchor")
			if state.activeItem?.id != itemID {
				activateItem(itemID)
			} else {
				refresh()
			}
		} else {
			do {
				try store.clearCurrentURL(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
				state.updateItemInMemory(itemID) {
					$0.currentURL = nil
					$0.isSleeping = false
					$0.savedScrollX = nil
					$0.savedScrollY = nil
				}
			} catch {
				reportStoreError(error, operation: "clear current URL on reset")
				return
			}
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
			activateItem(itemID)
		}
	}

	func replaceItemAnchorURL(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else { return }
		do {
			try store.replaceAnchorURL(itemID: itemID)
			if let current = item.currentURL, !current.isEmpty {
				state.updateItemInMemory(itemID) { $0.anchorURL = current }
				if state.tabHandles[itemID] == nil {
					state.faviconImagesByItemID.removeValue(forKey: itemID)
					requestCachedFavicon(for: itemID, profileID: item.profileID, url: current)
				}
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "replace anchor URL")
		}
	}

	func renameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		let oldTitle = item.customTitle
		do {
			try store.renameItem(itemID: itemID, customTitle: customTitle)
			let normalized: String?
			if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				normalized = customTitle
			} else {
				normalized = nil
			}
			state.updateItemInMemory(itemID) { $0.customTitle = normalized }
			if oldTitle != normalized {
				undoStack.record(.renamedItem(itemID: itemID, oldTitle: oldTitle, newTitle: normalized))
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "rename item")
		}
	}

	func closeItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let itemBeforeClose = item
		let activeSpaceBeforeClose = state.activeSpace
		let ownerSpaceBeforeClose = item.spaceID.flatMap { state.space(for: $0) }
		let wasActiveItem = (activeSpaceBeforeClose?.activeItemID == itemID) || (ownerSpaceBeforeClose?.activeItemID == itemID)
		let hadLiveHandle = state.tabHandles[itemID] != nil
		let splitContext = splitUndoSnapshot(for: itemID)

		if item.section == .favorite || item.section == .pinned {
			guard unloadPinnedOrFavoriteItem(itemID) else { return }
			if splitContext == nil && (hadLiveHandle || itemBeforeClose.currentURL != nil || wasActiveItem) {
				undoStack.record(
					.unloadedPinnedOrFavorite(
						itemID: itemID,
						previousCurrentURL: itemBeforeClose.currentURL,
						wasActive: wasActiveItem
					)
				)
			}
			return
		}

		guard let archiveRecord = closeAndArchiveTodayItem(itemID, archiveID: nil) else { return }
		undoStack.record(
			.closedTodayTab(
				item: itemBeforeClose,
				archiveID: archiveRecord.id,
				wasActive: wasActiveItem,
				splitContext: splitContext
			)
		)
	}

	@discardableResult
	func unloadPinnedOrFavoriteItem(_ itemID: UUID, recordSplitUndo: Bool = true) -> Bool {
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
		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		state.faviconImagesByItemID.removeValue(forKey: itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		do {
			try store.clearCurrentURL(itemID: itemID)
			if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
				try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			}
			if let previousSplitGroup {
				try store.removeItemFromSplitGroup(itemID: itemID)
				try reloadSnapshot()
				if recordSplitUndo {
					undoStack.record(
						.removedItemFromSplit(
							itemID: itemID,
							previousGroup: previousSplitGroup,
							previousMemberIDs: previousSplitMembers
						)
					)
				}
			} else {
				state.updateItemInMemory(itemID) {
					$0.currentURL = nil
					$0.isSleeping = false
					$0.savedScrollX = nil
					$0.savedScrollY = nil
				}
			}
			if let anchorURL = state.item(for: itemID)?.anchorURL, !anchorURL.isEmpty {
				requestCachedFavicon(for: itemID, profileID: item.profileID, url: anchorURL)
			}
			let activeSpaceID = state.activeSpace?.id
			let referencingSpaces = state.snapshot.spaces.filter { $0.activeItemID == itemID }
			for space in referencingSpaces {
				let splitPartner = splitPartnerIDs.compactMap { state.item(for: $0) }.first
				let nextLive = splitPartner ?? state.displayedTabItems(for: space).first {
					$0.id != itemID && state.tabHandles[$0.id] != nil
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive?.id }
				if let nextLive {
					tabMRUHistory.recordActivation(nextLive.id, in: space.id)
				}
				if space.id == activeSpaceID {
					if let nextLive {
						if state.isProfileReady(nextLive.profileID) {
							syncStageForActiveSelection()
						} else {
							state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
						}
					} else {
						syncStagePanesOnly()
						detachAllStageHandles()
					}
				}
			}
			if wasAttached, let space = state.activeSpace, !referencingSpaces.contains(where: { $0.id == space.id }) {
				let splitPartner = splitPartnerIDs.compactMap { state.item(for: $0) }.first
				let nextLive = splitPartner ?? state.displayedTabItems(for: space).first {
					$0.id != itemID && state.tabHandles[$0.id] != nil
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive?.id }
				if let nextLive {
					tabMRUHistory.recordActivation(nextLive.id, in: space.id)
					if state.isProfileReady(nextLive.profileID) {
						syncStageForActiveSelection()
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				} else {
					syncStagePanesOnly()
					detachAllStageHandles()
				}
			} else if previousSplitGroup != nil, state.activeSpace?.id == item.spaceID {
				syncStageForActiveSelection()
			}
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "close pinned item")
			refresh()
			return false
		}
	}

	func closeAndArchiveTodayItem(_ itemID: UUID, archiveID: UUID?) -> ArchiveRecord? {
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
			$0.section == .today || state.tabHandles[$0.id] != nil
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

		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		state.faviconImagesByItemID.removeValue(forKey: itemID)
		tabExemptions.removeValue(forKey: itemID)
		clearDownloadTabAssociations(forItemIDs: [itemID])
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}

		do {
			let archiveIDMap = archiveID.map { [itemID: $0] } ?? [:]
			let archived = try store.archiveTodayItems(
				spaceID: spaceID,
				itemIDs: [itemID],
				reason: .closed,
				archivedAt: now(),
				archiveIDsByItemID: archiveIDMap
			)
			guard let archiveRecord = archived.first else { return nil }
			try reloadSnapshot(refreshing: [.archives])
			if (wasActiveItem || wasAttached), let space = state.space(for: spaceID) {
				var nextItem: SidebarItemRecord? = splitPartnerIDs.compactMap { state.item(for: $0) }.first
				if nextItem == nil, let closedIdx = closedCandidateIndex {
					var remaining = todayCandidates
					remaining.remove(at: closedIdx)
					if let nextIdx = TabSelection.afterClosing(closedIdx, active: activeCandidateIndex, remaining: remaining.count) {
						nextItem = state.item(for: remaining[nextIdx].id)
					}
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextItem?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextItem?.id }
				if let nextItem {
					tabMRUHistory.recordActivation(nextItem.id, in: space.id)
				}
				if state.activeSpace?.id == spaceID {
					if let nextItem {
						if state.isProfileReady(nextItem.profileID) {
							syncStageForActiveSelection()
						} else {
							state.pendingActivationItemIDs[nextItem.profileID] = nextItem.id
						}
					} else {
						syncStagePanesOnly()
						detachAllStageHandles()
					}
				}
			} else if previousSplitGroupID != nil, state.activeSpace?.id == spaceID {
				syncStageForActiveSelection()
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
				assignAnchorIfMissing: true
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
				assignAnchorIfMissing: false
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
				assignAnchorIfMissing: true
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
				assignAnchorIfMissing: false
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
		try reloadSnapshot()
		refresh()
		return state.item(for: folder.id) ?? folder
	}

	func renameFolder(_ folderID: UUID, title: String) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try store.updateFolderAppearance(
			itemID: folderID,
			title: title,
			iconName: folder.iconName,
			colorTintHex: folder.colorTintHex
		)
		try reloadSnapshot()
		refresh()
	}

	func updateFolderAppearance(
		_ folderID: UUID,
		title: String? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil
	) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try store.updateFolderAppearance(
			itemID: folderID,
			title: title ?? folder.title,
			iconName: iconName ?? folder.iconName,
			colorTintHex: colorTintHex ?? folder.colorTintHex
		)
		try reloadSnapshot()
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

	@discardableResult
	func performItemMove(
		_ item: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		targetProfileID: UUID? = nil,
		assignAnchorIfMissing: Bool,
		recordUndo: Bool = true
	) throws -> WorkspaceUndoEntry? {
		let resolvedTargetProfileID: UUID
		if section == .favorite {
			resolvedTargetProfileID = targetProfileID ?? item.profileID
		} else {
			resolvedTargetProfileID = spaceID.flatMap { state.space(for: $0)?.profileID }
				?? targetProfileID
				?? item.profileID
		}
		let isCrossProfile = resolvedTargetProfileID != item.profileID
		let fromLocation = ItemLocation(item: item)
		let previousAnchorURL = item.anchorURL
		let previousSplitContext = splitUndoSnapshot(for: item.id)
		let wasActiveInCurrentSpace = state.activeSpace?.activeItemID == item.id
			&& state.activeSpace?.profileID == item.profileID
		let movedSubtreeIDs = item.kind == .folder ? state.descendantIDs(of: item.id) : [item.id]

		if isCrossProfile {
			for movedID in movedSubtreeIDs {
				closeLiveHandleOnly(for: movedID)
				for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == movedID {
					state.pendingActivationItemIDs.removeValue(forKey: pid)
				}
				tabSleepManager.cancelProbe(for: movedID)
				recoveryMonitor.clearState(for: movedID)
				state.pendingScrollRestore.removeValue(forKey: movedID)
				tabExemptions.removeValue(forKey: movedID)
				tabMRUHistory.remove(movedID)
				tabPreviewCache.remove(movedID)
				state.faviconImagesByItemID.removeValue(forKey: movedID)
			}
			if tabSwitcherController.isActive {
				cancelTabSwitcher()
			}
		}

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
		try reloadSnapshot()
		if isCrossProfile, state.isProfileReady(resolvedTargetProfileID) {
			hydrateDormantFavicons(for: resolvedTargetProfileID)
		}
		if section == .pinned,
		   let targetSpaceID = spaceID,
		   state.snapshot.collapsedPinnedSpaceIDs.contains(targetSpaceID) {
			var expanded = state.snapshot.collapsedPinnedSpaceIDs
			expanded.remove(targetSpaceID)
			try store.setCollapsedPinnedSpaceIDs(expanded)
			state.snapshot.collapsedPinnedSpaceIDs = expanded
		}
		if wasActiveInCurrentSpace,
		   !isCrossProfile,
		   let currentSpace = state.activeSpace,
		   (section == .favorite || spaceID == currentSpace.id) {
			try store.setActiveItem(spaceID: currentSpace.id, itemID: item.id)
			state.updateSpaceInMemory(currentSpace.id) { $0.activeItemID = item.id }
			tabMRUHistory.recordActivation(item.id, in: currentSpace.id)
		}
		reconcileAttachmentAfterMove()
		var recordedMoveEntry: WorkspaceUndoEntry?
		if let updated = state.item(for: item.id) {
			let toLocation = ItemLocation(item: updated)
			let newAnchorURL = updated.anchorURL
			let splitChanged = previousSplitContext != nil && updated.splitGroupID == nil
			if fromLocation != toLocation || previousAnchorURL != newAnchorURL || splitChanged {
				let entry = WorkspaceUndoEntry.movedItem(
					itemID: item.id,
					from: fromLocation,
					to: toLocation,
					previousAnchorURL: previousAnchorURL,
					newAnchorURL: newAnchorURL,
					previousSplitContext: splitChanged ? previousSplitContext : nil
				)
				recordedMoveEntry = entry
				if recordUndo {
					undoStack.record(entry)
				}
			}
		}
		refresh()
		return recordedMoveEntry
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
		      let spaceID = folder.spaceID else {
			return
		}
		let subtreeIDs = state.descendantIDs(of: folderID)
		let subtreeSet = Set(subtreeIDs)
		let wasActiveItemID = state.activeSpace?.activeItemID.flatMap { subtreeSet.contains($0) ? $0 : nil }
		let splitSnapshots = splitUndoSnapshots(for: subtreeIDs)

		for id in subtreeIDs {
			closeLiveHandleOnly(for: id)
			state.faviconImagesByItemID.removeValue(forKey: id)
			tabExemptions.removeValue(forKey: id)
			tabMRUHistory.remove(id)
			tabPreviewCache.remove(id)
		}
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}
		clearDownloadTabAssociations(forItemIDs: subtreeSet)

		do {
			let result = try store.archiveAndDeleteFolderSubtree(
				folderID: folderID,
				reason: .closed,
				archivedAt: now(),
				archiveIDsByItemID: archiveIDsByItemID
			)
			let archivedTabIDs = result.deletedItems.filter { $0.kind == .tab }.map(\.id)
			let recordedArchiveIDsByItemID = Dictionary(
				uniqueKeysWithValues: zip(archivedTabIDs, result.archives.map(\.id))
			)
			try reloadSnapshot(refreshing: [.archives])
			if wasActiveItemID != nil, let space = state.activeSpace {
				let nextLive = state.displayedTabItems(for: space).first { state.tabHandles[$0.id] != nil }
				if let nextLive {
					try store.setActiveItem(spaceID: space.id, itemID: nextLive.id)
					state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive.id }
					tabMRUHistory.recordActivation(nextLive.id, in: space.id)
					if state.isProfileReady(nextLive.profileID) {
						instantiateAndAttach(nextLive)
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				}
			}
			undoStack.record(
				.deletedFolder(
					spaceID: spaceID,
					folderID: folderID,
					items: result.deletedItems,
					archiveIDsByItemID: recordedArchiveIDsByItemID,
					wasActiveItemID: wasActiveItemID,
					splitSnapshots: splitSnapshots
				)
			)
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
		let wasActiveInCurrentSpace = state.activeSpace?.activeItemID == itemID
		if state.tabHandles[itemID] != nil {
			guard unloadPinnedOrFavoriteItem(itemID, recordSplitUndo: false) else { return }
		}
		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}
		tabSleepManager.cancelProbe(for: itemID)
		recoveryMonitor.clearState(for: itemID)
		state.pendingScrollRestore.removeValue(forKey: itemID)
		clearDownloadTabAssociations(forItemIDs: [itemID])
		do {
			try store.deleteItem(itemID: itemID)
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			tabExemptions.removeValue(forKey: itemID)
			try reloadSnapshot()
			if wasActiveInCurrentSpace && state.activeItem == nil {
				syncStagePanesOnly()
				detachAllStageHandles()
			}
			refresh()
		} catch {
			reportStoreError(error, operation: expectedSection == .favorite ? "remove favorite item" : "remove pinned item")
		}
	}

	func copyItemLink(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      let rawURL = item.effectiveURL else { return }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return }
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(trimmed) : trimmed
		copyTextToPasteboard(output)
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
		copyTextToPasteboard(markdown)
		layout.showToast("Copied Markdown Link")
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
		copyTextToPasteboard(links.joined(separator: "\n"))
		layout.showToast(links.count == 1 ? "Copied Link" : "Copied \(links.count) Links")
	}

	func updateItemIcon(_ itemID: UUID, iconName: String?) {
		guard state.item(for: itemID) != nil else { return }
		do {
			try store.setItemIcon(itemID: itemID, iconName: iconName)
			let normalized = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
			let resolved = (normalized?.isEmpty == false) ? normalized : nil
			state.updateItemInMemory(itemID) { $0.iconName = resolved }
			refresh()
		} catch {
			reportStoreError(error, operation: "update item icon")
		}
	}

	func setItemAnchorURL(_ itemID: UUID, anchorURL: String) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else { return }
		guard let resolvedURL = EditPinnedURLModalView.validatedURL(anchorURL) else { return }
		do {
			try store.setItemAnchorURL(itemID: itemID, anchorURL: resolvedURL)
			state.updateItemInMemory(itemID) { $0.anchorURL = resolvedURL }
			if state.tabHandles[itemID] == nil || state.item(for: itemID)?.currentURL == nil {
				state.faviconImagesByItemID.removeValue(forKey: itemID)
				requestCachedFavicon(for: itemID, profileID: item.profileID, url: resolvedURL)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "set item anchor URL")
		}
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
		var faviconPairs: [(sourceID: UUID, cloneID: UUID)] = []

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
			faviconPairs.append((sourceID: source.id, cloneID: clone.id))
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

		do {
			try store.insertSubtreeTransaction(
				root: rootClone,
				descendants: descendantClones,
				targetIndex: targetIndex
			)
			for pair in faviconPairs {
				if let cachedFavicon = state.faviconImagesByItemID[pair.sourceID] {
					state.faviconImagesByItemID[pair.cloneID] = cachedFavicon
				}
			}
			try reloadSnapshot()
			if original.kind == .tab && original.section == .today {
				activateItem(rootClone.id)
			} else {
				refresh()
			}
			return state.item(for: rootClone.id) ?? rootClone
		} catch {
			reportStoreError(error, operation: "duplicate item")
			return nil
		}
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
		moveItemAcrossContainers(
			item,
			toSection: resolvedSection,
			spaceID: resolvedSpaceID,
			parentFolderID: resolvedParentID,
			index: nil,
			targetProfileID: destinationSpace.profileID
		)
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
		let wasAttached = state.tabHandles[itemID].map {
			state.activeAttachedHandle == $0 || state.attachedHandles.contains($0)
		} ?? false

		closeLiveHandleOnly(for: itemID)
		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		tabMRUHistory.remove(itemID)
		tabPreviewCache.remove(itemID)
		state.faviconImagesByItemID.removeValue(forKey: itemID)
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
		}
		tabExemptions.removeValue(forKey: itemID)

		do {
			try store.moveFavoriteToProfile(itemID: itemID, targetProfileID: targetProfileID)
			try reloadSnapshot()
			if state.isProfileReady(targetProfileID) {
				hydrateDormantFavicons(for: targetProfileID)
			}
			if (wasActiveInCurrentSpace || wasAttached), let currentSpace = state.activeSpace {
				let nextLive = state.displayedTabItems(for: currentSpace).first {
					$0.id != itemID && state.tabHandles[$0.id] != nil
				}
				try store.setActiveItem(spaceID: currentSpace.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(currentSpace.id) { $0.activeItemID = nextLive?.id }
				if let nextLive {
					tabMRUHistory.recordActivation(nextLive.id, in: currentSpace.id)
					if state.isProfileReady(nextLive.profileID) {
						syncStageForActiveSelection()
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				} else {
					syncStagePanesOnly()
					detachAllStageHandles()
				}
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "move favorite to profile")
			refresh()
		}
	}

	@discardableResult
	func turnFolderIntoSpace(_ folderID: UUID) -> SpaceRecord? {
		guard let folder = state.item(for: folderID),
		      folder.kind == .folder,
		      folder.section == .pinned,
		      let sourceSpace = folder.spaceID.flatMap({ state.space(for: $0) }) ?? state.activeSpace else {
			return nil
		}
		let spaceIcon: String
		if let custom = folder.iconName, !custom.isEmpty, custom != "folder" {
			spaceIcon = custom
		} else {
			spaceIcon = "sparkles"
		}
		let folderTitle = folder.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolvedName = folderTitle.isEmpty ? "New Space" : folderTitle
		let directChildren = state.containerSiblings(
			profileID: folder.profileID,
			section: .pinned,
			spaceID: folder.spaceID,
			parentFolderID: folder.id
		)
		let nextSortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		let newSpace = SpaceRecord(
			profileID: folder.profileID,
			name: resolvedName,
			iconName: spaceIcon,
			theme: sourceSpace.theme,
			sortOrder: nextSortOrder
		)
		do {
			try store.turnFolderIntoSpaceTransaction(
				folderID: folder.id,
				newSpace: newSpace,
				directChildIDs: directChildren.map(\.id)
			)
			try reloadSnapshot()
			switchToSpace(newSpace.id)
			return state.space(for: newSpace.id) ?? newSpace
		} catch {
			reportStoreError(error, operation: "turn folder into space")
			return nil
		}
	}

	@discardableResult
	func exportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID) -> SidebarItemRecord? {
		guard sourceSpaceID != targetSpaceID,
		      let sourceSpace = state.space(for: sourceSpaceID),
		      let targetSpace = state.space(for: targetSpaceID),
		      sourceSpace.profileID == targetSpace.profileID else {
			return nil
		}
		let createdAt = now()
		let targetSiblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: .pinned,
			spaceID: targetSpace.id,
			parentFolderID: nil
		)
		let rootFolder = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: nil,
			section: .pinned,
			kind: .folder,
			title: sourceSpace.name,
			iconName: "folder",
			isCollapsed: false,
			sortOrder: targetSiblings.count,
			createdAt: createdAt
		)

		var descendants: [SidebarItemRecord] = []
		var faviconPairs: [(sourceID: UUID, cloneID: UUID)] = []

		func collectChildren(
			sourceSection: SidebarSection,
			fromParentID: UUID?,
			intoFolderID: UUID,
			startingSortOrder: Int
		) -> Int {
			let children = state.containerSiblings(
				profileID: sourceSpace.profileID,
				section: sourceSection,
				spaceID: sourceSpace.id,
				parentFolderID: fromParentID
			)
			var nextSortOrder = startingSortOrder
			for child in children {
				let resolvedAnchorURL: String? = child.kind == .tab
					? (child.anchorURL?.isEmpty == false ? child.anchorURL : child.effectiveURL)
					: nil
				let copied = SidebarItemRecord(
					profileID: targetSpace.profileID,
					spaceID: targetSpace.id,
					parentFolderID: intoFolderID,
					section: .pinned,
					kind: child.kind,
					title: child.title,
					customTitle: child.customTitle,
					anchorURL: resolvedAnchorURL,
					currentURL: child.kind == .tab ? child.effectiveURL : nil,
					iconName: child.iconName,
					colorTintHex: child.colorTintHex,
					isCollapsed: child.isCollapsed,
					sortOrder: nextSortOrder,
					createdAt: createdAt,
					lastActiveAt: createdAt
				)
				nextSortOrder += 1
				descendants.append(copied)
				faviconPairs.append((sourceID: child.id, cloneID: copied.id))
				if child.kind == .folder {
					_ = collectChildren(
						sourceSection: sourceSection,
						fromParentID: child.id,
						intoFolderID: copied.id,
						startingSortOrder: 0
					)
				}
			}
			return nextSortOrder
		}

		let nextRootOrder = collectChildren(
			sourceSection: .pinned,
			fromParentID: nil,
			intoFolderID: rootFolder.id,
			startingSortOrder: 0
		)
		_ = collectChildren(
			sourceSection: .today,
			fromParentID: nil,
			intoFolderID: rootFolder.id,
			startingSortOrder: nextRootOrder
		)

		do {
			try store.insertSubtreeTransaction(root: rootFolder, descendants: descendants)
			for pair in faviconPairs {
				if let cachedFavicon = state.faviconImagesByItemID[pair.sourceID] {
					state.faviconImagesByItemID[pair.cloneID] = cachedFavicon
				}
			}
			try reloadSnapshot()
			layout.showToast("Exported \"\(sourceSpace.name)\" into \(targetSpace.name)")
			refresh()
			return state.item(for: rootFolder.id) ?? rootFolder
		} catch {
			reportStoreError(error, operation: "export space into folder")
			return nil
		}
	}

	func insertTodayTab(
		handle: ri_handle,
		profileID: UUID,
		sourceItem: SidebarItemRecord?,
		url: String?,
		title: String,
		insertAtTopByDefault: Bool,
		inBackground: Bool
	) {
		guard let targetSpace = sourceItem?.spaceID.flatMap({ state.space(for: $0) }) ?? state.firstSpace(forProfile: profileID) else {
			return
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
			try reloadSnapshot()
		} catch {
			reportStoreError(error, operation: "insert today tab")
			return
		}

		state.tabHandles[item.id] = handle
		state.itemIDsByTabHandle[handle] = item.id
		state.liveTabStates[item.id] = LiveTabRuntimeState(itemID: item.id, profileID: profileID, handle: handle)
		if let normalizedURL {
			state.pendingNavigations[handle] = normalizedURL
		}

		if !inBackground {
			if state.activeSpace?.id == targetSpace.id {
				activateItem(item.id)
				return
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
		if let handle = state.tabHandles[itemID] {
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
			let isInActiveSplitGroup: Bool = {
				guard let group = state.splitGroup(forItem: item.id),
				      state.splitMembers(for: group.id).count >= 2 else { return false }
				return state.activeSplitGroup?.id == group.id
			}()
			if isInActiveSplitGroup {
				if ensureLiveHandle(for: item) != nil {
					recoveryMonitor.clearState(for: itemID)
				}
				syncStageForActiveSelection()
			} else if state.activeItem?.id == item.id {
				if instantiateAndAttach(item) {
					recoveryMonitor.clearState(for: itemID)
				}
			} else if ensureLiveHandle(for: item) != nil {
				recoveryMonitor.clearState(for: itemID)
			}
		} else {
			openProfileIfNeeded(item.profileID)
			state.pendingActivationItemIDs[item.profileID] = item.id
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
					archivedAt: currentTime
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

		// When an active Today tab (or split group) is selected alongside other unselected Today tabs,
		// Clear archives only the unselected non-exempt Today tabs. Otherwise (no Today tab is active
		// OR every Today tab is active, e.g. a single active Today tab), Clear archives all non-exempt Today tabs.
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
		let activeBeforeID = state.space(for: targetSpaceID)?.activeItemID
		let splitSnapshots = splitUndoSnapshots(for: clearableIDs)
		let archived = archiveTodayBatch(
			in: targetSpaceID,
			itemIDs: clearableIDs,
			reason: .cleared,
			archivedAt: now()
		)
		if !archived.isEmpty {
			let archivedItems = clearableItems.filter { state.item(for: $0.id) == nil }
			if archivedItems.count == archived.count {
				let archivedIDSet = Set(archivedItems.map(\.id))
				let wasActiveItemID = activeBeforeID.flatMap { archivedIDSet.contains($0) ? $0 : nil }
				undoStack.record(
					.clearedTodayTabs(
						spaceID: targetSpaceID,
						items: archivedItems,
						archiveIDs: archived.map(\.id),
						splitSnapshots: splitSnapshots,
						wasActiveItemID: wasActiveItemID
					)
				)
			}
		}
		return archived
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
		let belowItems = Array(orderedTodayTabs[(anchorIndex + 1)...])
		let belowIDs = belowItems.map(\.id)
		let splitSnapshots = splitUndoSnapshots(for: belowIDs)
		let archived = archiveTodayBatch(
			in: spaceID,
			itemIDs: belowIDs,
			reason: .closed,
			archivedAt: now()
		)
		if !archived.isEmpty {
			let archivedItems = belowItems.filter { state.item(for: $0.id) == nil }
			if archivedItems.count == archived.count {
				undoStack.record(
					.clearedTodayTabs(
						spaceID: spaceID,
						items: archivedItems,
						archiveIDs: archived.map(\.id),
						splitSnapshots: splitSnapshots
					)
				)
			}
		}
		return archived
	}

	@discardableResult
	func tidyTodayTabs(in spaceID: UUID? = nil) -> TidyTabsResult? {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else {
			return nil
		}
		let groups = TidyTabsOrganizer.organize(items: state.snapshot.items, spaceID: targetSpaceID)
		let splitSnapshots = splitUndoSnapshots(for: groups.flatMap(\.itemIDs))
		do {
			let result = try store.tidyTodayTabs(spaceID: targetSpaceID, groups: groups)
			try reloadSnapshot()
			if !result.createdFolderIDs.isEmpty {
				let folderSnapshots: [TidyFolderSnapshot] = result.createdFolderIDs.compactMap { folderID in
					guard let folderRecord = state.item(for: folderID) else { return nil }
					let childIDs = state.containerSiblings(
						profileID: folderRecord.profileID,
						section: .today,
						spaceID: targetSpaceID,
						parentFolderID: folderID
					).map(\.id)
					return TidyFolderSnapshot(folder: folderRecord, itemIDs: childIDs)
				}
				if folderSnapshots.count == result.createdFolderIDs.count {
					undoStack.record(
						.tidyTabs(
							spaceID: targetSpaceID,
							createdFolderIDs: result.createdFolderIDs,
							originalLocations: result.originalLocations,
							folderSnapshots: folderSnapshots,
							splitSnapshots: splitSnapshots
						)
					)
				}
			}
			if state.activeSpace?.id == targetSpaceID {
				syncStageForActiveSelection()
			}
			refresh()
			return result
		} catch {
			reportStoreError(error, operation: "tidy today tabs")
			return nil
		}
	}

	@discardableResult
	func undoWorkspaceAction() -> Bool {
		let didUndo = undoStack.undo { entry in
			applyUndo(entry)
		}
		if !didUndo {
			refresh()
		}
		return didUndo
	}

	@discardableResult
	func redoWorkspaceAction() -> Bool {
		let didRedo = undoStack.redo { entry in
			applyRedo(entry)
		}
		if !didRedo {
			refresh()
		}
		return didRedo
	}

	private func applyUndo(_ entry: WorkspaceUndoEntry) -> Bool {
		switch entry {
		case let .closedTodayTab(item, archiveID, wasActive, splitContext):
			guard let spaceID = item.spaceID, state.space(for: spaceID) != nil else { return false }
			do {
				try store.restoreSnapshotItems(
					[item],
					deletingArchiveIDs: [archiveID],
					setActiveItemID: wasActive ? item.id : nil,
					inSpaceID: wasActive ? spaceID : nil
				)
				if let splitContext {
					try store.restoreSplitGroup(splitContext.group, memberItemIDs: splitContext.orderedMemberIDs)
				}
				try reloadSnapshot(refreshing: [.archives])
				if wasActive {
					activateItem(item.id)
				} else {
					if splitContext != nil {
						syncStageForActiveSelection()
					}
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo close today tab")
				return false
			}

		case let .unloadedPinnedOrFavorite(itemID, previousCurrentURL, wasActive):
			guard let item = state.item(for: itemID),
			      item.kind == .tab,
			      item.section == .favorite || item.section == .pinned else {
				return false
			}
			do {
				try store.updateNavigation(itemID: itemID, currentURL: previousCurrentURL, lastActiveAt: item.lastActiveAt)
				state.updateItemInMemory(itemID) { $0.currentURL = previousCurrentURL }
				if wasActive {
					activateItem(itemID)
				} else {
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo unload pinned tab")
				return false
			}

		case let .movedItem(itemID, from, _, previousAnchorURL, _, previousSplitContext):
			return applyMoveUndoRedo(
				itemID: itemID,
				destination: from,
				anchorURL: previousAnchorURL,
				restoreSplitContext: previousSplitContext
			)

		case let .renamedItem(itemID, oldTitle, _):
			guard state.item(for: itemID) != nil else { return false }
			do {
				try store.renameItem(itemID: itemID, customTitle: oldTitle)
				state.updateItemInMemory(itemID) { $0.customTitle = oldTitle }
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo rename item")
				return false
			}

		case let .renamedSpace(spaceID, oldName, _):
			guard var space = state.space(for: spaceID) else { return false }
			do {
				space.name = oldName
				try store.updateSpace(space)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo rename space")
				return false
			}

		case let .tidyTabs(spaceID, createdFolderIDs, originalLocations, _, splitSnapshots):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.undoTidyTabs(
					spaceID: spaceID,
					createdFolderIDs: createdFolderIDs,
					originalLocations: originalLocations
				)
				for snapshot in splitSnapshots {
					try store.restoreSplitGroup(snapshot.group, memberItemIDs: snapshot.orderedMemberIDs)
				}
				try reloadSnapshot()
				if state.activeSpace?.id == spaceID {
					syncStageForActiveSelection()
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo tidy tabs")
				return false
			}

		case let .clearedTodayTabs(spaceID, items, archiveIDs, splitSnapshots, wasActiveItemID):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.restoreSnapshotItems(
					items,
					deletingArchiveIDs: archiveIDs,
					setActiveItemID: wasActiveItemID,
					inSpaceID: wasActiveItemID != nil ? spaceID : nil
				)
				for snapshot in splitSnapshots {
					try store.restoreSplitGroup(snapshot.group, memberItemIDs: snapshot.orderedMemberIDs)
				}
				try reloadSnapshot(refreshing: [.archives])
				if let wasActiveItemID, state.activeSpace?.id == spaceID {
					activateItem(wasActiveItemID)
				} else {
					if state.activeSpace?.id == spaceID {
						syncStageForActiveSelection()
					}
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo clear today tabs")
				return false
			}

		case let .deletedSpace(space, items, wasActiveSpace, splitGroups, archiveIDs):
			guard state.space(for: space.id) == nil else { return false }
			do {
				if wasActiveSpace {
					cancelContextMenu()
					if isAnyOmnibarOpen {
						commandBarDismiss()
					}
					detachAllStageHandles()
				}
				try store.restoreDeletedSpace(
					space,
					items: items,
					splitGroups: splitGroups,
					deletingArchiveIDs: archiveIDs,
					setActive: wasActiveSpace
				)
				try reloadSnapshot(refreshing: [.archives])
				if wasActiveSpace, let restoredSpace = state.space(for: space.id) {
					activateSpaceContext(restoredSpace)
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo delete space")
				return false
			}

		case let .deletedFolder(spaceID, _, items, archiveIDsByItemID, wasActiveItemID, splitSnapshots):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.restoreSnapshotItems(
					items,
					deletingArchiveIDs: Array(archiveIDsByItemID.values),
					setActiveItemID: wasActiveItemID,
					inSpaceID: wasActiveItemID != nil ? spaceID : nil
				)
				for snapshot in splitSnapshots {
					try store.restoreSplitGroup(snapshot.group, memberItemIDs: snapshot.orderedMemberIDs)
				}
				try reloadSnapshot(refreshing: [.archives])
				if let wasActiveItemID, state.activeSpace?.id == spaceID {
					activateItem(wasActiveItemID)
				} else {
					if state.activeSpace?.id == spaceID && !splitSnapshots.isEmpty {
						syncStageForActiveSelection()
					}
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo delete folder")
				return false
			}

		case let .createdSplitGroup(group, _, priorMove):
			guard state.splitGroup(for: group.id) != nil else { return false }
			do {
				try store.dissolveSplitGroup(groupID: group.id)
				try reloadSnapshot()
				if let priorMove {
					_ = applyMoveUndoRedo(
						itemID: priorMove.itemID,
						destination: priorMove.from,
						anchorURL: priorMove.previousAnchorURL,
						restoreSplitContext: priorMove.previousSplitContext
					)
				}
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo create split group")
				return false
			}

		case let .addedItemToSplit(_, previousGroup, previousMemberIDs, _, priorMove):
			do {
				try store.restoreSplitGroup(previousGroup, memberItemIDs: previousMemberIDs)
				try reloadSnapshot()
				if let priorMove {
					_ = applyMoveUndoRedo(
						itemID: priorMove.itemID,
						destination: priorMove.from,
						anchorURL: priorMove.previousAnchorURL,
						restoreSplitContext: priorMove.previousSplitContext
					)
				}
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo add item to split")
				return false
			}

		case let .dissolvedSplitGroup(group, memberIDs):
			do {
				try store.restoreSplitGroup(group, memberItemIDs: memberIDs)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo dissolve split group")
				return false
			}

		case let .removedItemFromSplit(_, previousGroup, previousMemberIDs):
			do {
				try store.restoreSplitGroup(previousGroup, memberItemIDs: previousMemberIDs)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo remove item from split")
				return false
			}

		case let .changedSplitOrientation(groupID, oldOrientation, _):
			guard state.splitGroup(for: groupID) != nil else { return false }
			do {
				let updated = try store.updateSplitOrientation(groupID: groupID, orientation: oldOrientation)
				state.updateSplitGroupInMemory(groupID) { $0.orientation = updated.orientation }
				if state.activeSplitGroup?.id == groupID {
					syncStagePanesOnly()
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo split orientation")
				return false
			}

		case let .reorderedSplitGroup(previousGroup, previousMemberIDs, _, _):
			do {
				try store.restoreSplitGroup(previousGroup, memberItemIDs: previousMemberIDs)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo reorder split group")
				return false
			}
		}
	}

	private func applyRedo(_ entry: WorkspaceUndoEntry) -> Bool {
		switch entry {
		case let .closedTodayTab(item, archiveID, _, _):
			return closeAndArchiveTodayItem(item.id, archiveID: archiveID) != nil

		case let .unloadedPinnedOrFavorite(itemID, _, _):
			return unloadPinnedOrFavoriteItem(itemID)

		case let .movedItem(itemID, _, to, _, newAnchorURL, _):
			return applyMoveUndoRedo(itemID: itemID, destination: to, anchorURL: newAnchorURL)

		case let .renamedItem(itemID, _, newTitle):
			guard state.item(for: itemID) != nil else { return false }
			do {
				try store.renameItem(itemID: itemID, customTitle: newTitle)
				state.updateItemInMemory(itemID) { $0.customTitle = newTitle }
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo rename item")
				return false
			}

		case let .renamedSpace(spaceID, _, newName):
			guard var space = state.space(for: spaceID) else { return false }
			do {
				space.name = newName
				try store.updateSpace(space)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo rename space")
				return false
			}

		case let .tidyTabs(spaceID, _, _, folderSnapshots, _):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.redoTidyTabs(
					spaceID: spaceID,
					folderRecords: folderSnapshots.map(\.folder),
					movedItemIDsByFolderID: folderSnapshots.map { ($0.folder.id, $0.itemIDs) }
				)
				try reloadSnapshot()
				if state.activeSpace?.id == spaceID {
					syncStageForActiveSelection()
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo tidy tabs")
				return false
			}

		case let .clearedTodayTabs(spaceID, items, archiveIDs, _, _):
			guard state.space(for: spaceID) != nil else { return false }
			let pairs = zip(items, archiveIDs).filter { item, _ in state.item(for: item.id) != nil }
			let itemIDs = pairs.map { $0.0.id }
			guard !itemIDs.isEmpty else { return false }
			let archiveIDMap = Dictionary(uniqueKeysWithValues: pairs.map { ($0.0.id, $0.1) })
			let archived = archiveTodayBatch(
				in: spaceID,
				itemIDs: itemIDs,
				reason: .cleared,
				archivedAt: now(),
				archiveIDsByItemID: archiveIDMap
			)
			return !archived.isEmpty

		case let .deletedSpace(space, _, _, _, _):
			guard state.space(for: space.id) != nil else { return false }
			do {
				try deleteSpace(space.id)
				return true
			} catch {
				reportStoreError(error, operation: "redo delete space")
				return false
			}

		case let .deletedFolder(spaceID, folderID, _, archiveIDsByItemID, _, _):
			guard state.space(for: spaceID) != nil,
			      state.item(for: folderID)?.kind == .folder else {
				return false
			}
			deleteFolder(folderID, archiveIDsByItemID: archiveIDsByItemID, showUndoToast: true)
			return state.item(for: folderID) == nil

		case let .createdSplitGroup(group, memberIDs, priorMove):
			do {
				if let priorMove {
					guard applyMoveUndoRedo(
						itemID: priorMove.itemID,
						destination: priorMove.to,
						anchorURL: priorMove.newAnchorURL
					) else {
						return false
					}
				}
				try store.restoreSplitGroup(group, memberItemIDs: memberIDs)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo create split group")
				return false
			}

		case let .addedItemToSplit(itemID, previousGroup, _, insertionIndex, priorMove):
			do {
				if let priorMove {
					guard applyMoveUndoRedo(
						itemID: priorMove.itemID,
						destination: priorMove.to,
						anchorURL: priorMove.newAnchorURL
					) else {
						return false
					}
				}
				_ = try store.addItemToSplitGroup(groupID: previousGroup.id, itemID: itemID, at: insertionIndex)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo add item to split")
				return false
			}

		case let .dissolvedSplitGroup(group, _):
			guard state.splitGroup(for: group.id) != nil else { return false }
			do {
				try store.dissolveSplitGroup(groupID: group.id)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo dissolve split group")
				return false
			}

		case let .removedItemFromSplit(itemID, _, _):
			do {
				try store.removeItemFromSplitGroup(itemID: itemID)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo remove item from split")
				return false
			}

		case let .changedSplitOrientation(groupID, _, newOrientation):
			guard state.splitGroup(for: groupID) != nil else { return false }
			do {
				let updated = try store.updateSplitOrientation(groupID: groupID, orientation: newOrientation)
				state.updateSplitGroupInMemory(groupID) { $0.orientation = updated.orientation }
				if state.activeSplitGroup?.id == groupID {
					syncStagePanesOnly()
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo split orientation")
				return false
			}

		case let .reorderedSplitGroup(_, _, newGroup, newMemberIDs):
			do {
				try store.restoreSplitGroup(newGroup, memberItemIDs: newMemberIDs)
				try reloadSnapshot()
				syncStageForActiveSelection()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo reorder split group")
				return false
			}
		}
	}

	private func applyMoveUndoRedo(
		itemID: UUID,
		destination: ItemLocation,
		anchorURL: String?,
		restoreSplitContext: SplitUndoSnapshot? = nil
	) -> Bool {
		guard let current = state.item(for: itemID) else {
			return false
		}
		let isCrossProfile = current.profileID != destination.profileID
		let wasActiveInCurrentSpace = (state.activeSpace?.activeItemID == itemID
			|| (state.activeAttachedHandle != nil && state.tabHandles[itemID] == state.activeAttachedHandle))
			&& state.activeSpace?.profileID == current.profileID
		let movedSubtreeIDs = current.kind == .folder ? state.descendantIDs(of: itemID) : [itemID]
		if isCrossProfile {
			for movedID in movedSubtreeIDs {
				closeLiveHandleOnly(for: movedID)
				for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == movedID {
					state.pendingActivationItemIDs.removeValue(forKey: pid)
				}
				tabSleepManager.cancelProbe(for: movedID)
				recoveryMonitor.clearState(for: movedID)
				state.pendingScrollRestore.removeValue(forKey: movedID)
				tabExemptions.removeValue(forKey: movedID)
				tabMRUHistory.remove(movedID)
				tabPreviewCache.remove(movedID)
			}
			if tabSwitcherController.isActive {
				cancelTabSwitcher()
			}
		}
		var resolvedParentID: UUID?
		if let targetParentID = destination.parentFolderID,
		   let parent = state.item(for: targetParentID),
		   parent.kind == .folder,
		   parent.profileID == destination.profileID,
		   parent.section == destination.section,
		   parent.spaceID == destination.spaceID {
			resolvedParentID = targetParentID
		}
		do {
			try store.moveItem(
				itemID: itemID,
				toSection: destination.section,
				spaceID: destination.spaceID,
				parentFolderID: resolvedParentID,
				index: destination.sortOrder,
				targetProfileID: destination.profileID
			)
			try store.setItemAnchorURL(itemID: itemID, anchorURL: anchorURL)
			if let restoreSplitContext {
				try store.restoreSplitGroup(restoreSplitContext.group, memberItemIDs: restoreSplitContext.orderedMemberIDs)
			}
			try reloadSnapshot()
			if wasActiveInCurrentSpace,
			   !isCrossProfile,
			   let currentSpace = state.activeSpace,
			   (destination.section == .favorite || destination.spaceID == currentSpace.id) {
				try store.setActiveItem(spaceID: currentSpace.id, itemID: itemID)
				state.updateSpaceInMemory(currentSpace.id) { $0.activeItemID = itemID }
				tabMRUHistory.recordActivation(itemID, in: currentSpace.id)
			}
			reconcileAttachmentAfterMove()
			if restoreSplitContext != nil {
				syncStageForActiveSelection()
			}
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "undo/redo move item")
			return false
		}
	}

	private func reconcileAttachmentAfterMove() {
		guard let attached = state.activeAttachedHandle else { return }
		guard let attachedItemID = state.itemIDsByTabHandle[attached],
		      let currentSpace = state.activeSpace,
		      currentSpace.activeItemID == attachedItemID,
		      let attachedItem = state.item(for: attachedItemID),
		      attachedItem.profileID == currentSpace.profileID,
		      attachedItem.section == .favorite || attachedItem.spaceID == currentSpace.id else {
			detachAllStageHandles()
			return
		}
		syncStagePanesOnly()
	}

	@discardableResult
	func restoreArchivedTab(_ archiveID: UUID) -> SidebarItemRecord? {
		do {
			let restored = try store.restoreArchivedItem(archiveID: archiveID)
			try reloadSnapshot(refreshing: [.archives])
			activateItem(restored.id)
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
			try store.deleteArchive(archiveID: archiveID)
			try reloadSnapshot(refreshing: [.archives])
			refresh()
		} catch {
			reportStoreError(error, operation: "delete archive")
		}
	}

	func clearArchives() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		do {
			try store.clearArchives(profileID: profileID)
			try reloadSnapshot(refreshing: [.archives])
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
		archiveIDsByItemID: [UUID: UUID] = [:]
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
			for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
				state.pendingActivationItemIDs.removeValue(forKey: pid)
			}
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			tabExemptions.removeValue(forKey: itemID)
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

		do {
			let archived = try store.archiveTodayItems(
				spaceID: spaceID,
				itemIDs: closableIDs,
				reason: reason,
				archivedAt: archivedAt,
				archiveIDsByItemID: archiveIDsByItemID
			)
			try reloadSnapshot(refreshing: [.archives])

			if (activeItemWasArchived || activeStageCleared),
			   let updatedSpace = state.space(for: spaceID) {
				let remainingLive = state.displayedTabItems(for: updatedSpace).first {
					state.tabHandles[$0.id] != nil
				}
				if let remainingLive {
					try store.setActiveItem(spaceID: spaceID, itemID: remainingLive.id)
					state.updateSpaceInMemory(spaceID) { $0.activeItemID = remainingLive.id }
					tabMRUHistory.recordActivation(remainingLive.id, in: spaceID)
					if state.activeSpace?.id == spaceID {
						if state.isProfileReady(remainingLive.profileID) {
							syncStageForActiveSelection()
						} else {
							state.pendingActivationItemIDs[remainingLive.profileID] = remainingLive.id
						}
					}
				} else {
					try store.setActiveItem(spaceID: spaceID, itemID: nil)
					state.updateSpaceInMemory(spaceID) { $0.activeItemID = nil }
					if state.activeSpace?.id == spaceID {
						syncStagePanesOnly()
						detachAllStageHandles()
					}
				}
			} else if state.activeSpace?.id == spaceID {
				syncStageForActiveSelection()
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

	// MARK: - Engine & Profile Lifecycle Helpers

	func openProfileIfNeeded(_ profileID: UUID) {
		guard state.profileHandles[profileID] == nil,
		      !state.openingProfileIDs.contains(profileID),
		      let profile = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			return
		}
		var handle: ri_handle = 0
		let status = profile.engineKey.withCString { api.pointee.profile_open?($0, &handle) ?? RI_FAILED }
		report(status, operation: "open profile")
		guard status == RI_OK, handle != 0 else { return }
		state.profileHandles[profileID] = handle
		state.profileIDsByHandle[handle] = profileID
		state.openingProfileIDs.insert(profileID)
	}

	func activateSpaceContext(_ space: SpaceRecord) {
		openProfileIfNeeded(space.profileID)
		if state.isProfileReady(space.profileID) {
			hydrateDormantFavicons(for: space.profileID)
			if let activeItemID = space.activeItemID,
			   let item = state.item(for: activeItemID),
			   item.kind == .tab,
			   item.profileID == space.profileID,
			   item.section == .favorite || item.spaceID == space.id {
				if state.splitGroup(forItem: item.id) != nil {
					syncStageForActiveSelection()
				} else {
					instantiateAndAttach(item)
				}
			} else {
				syncStagePanesOnly()
			}
		} else if let activeItemID = space.activeItemID {
			state.pendingActivationItemIDs[space.profileID] = activeItemID
			syncStagePanesOnly()
		} else {
			state.pendingActivationItemIDs.removeValue(forKey: space.profileID)
			syncStagePanesOnly()
		}
	}

	func rollbackEngineAttachment(
		detachedHandle: ri_handle?,
		detachedHandles: Set<ri_handle> = [],
		previousHandle: ri_handle?,
		previousHandles: Set<ri_handle> = [],
		previousSplitGroup: SplitGroupRecord? = nil,
		previousSplitItems: [SidebarItemRecord] = []
	) {
		var toDetach = detachedHandles
		if let detachedHandle {
			toDetach.insert(detachedHandle)
		}
		var keepSet = previousHandles
		if let previousHandle {
			keepSet.insert(previousHandle)
		}
		for handle in toDetach where !keepSet.contains(handle) {
			_ = api.pointee.tab_set_visible?(handle, 0)
			_ = api.pointee.tab_detach?(handle)
			state.attachedHandles.remove(handle)
			state.attachedHostViewsByHandle.removeValue(forKey: handle)
		}

		let theme = previewingTheme ?? state.activeSpace?.theme ?? .default
		if let prevGroup = previousSplitGroup, previousSplitItems.count >= 2 {
			ensureStageSplitPaneCallbacksWired()
			let focusedID = previousHandle.flatMap { handle in
				previousSplitItems.first { state.tabHandles[$0.id] == handle }?.id
			}
			let descriptors = makeStagePaneDescriptors(for: previousSplitItems, focusedItemID: focusedID)
			layout.stage.setSplitPanes(
				descriptors,
				ratios: prevGroup.ratios,
				orientation: prevGroup.orientation,
				theme: theme
			)
			for member in previousSplitItems {
				if let handle = state.tabHandles[member.id] {
					let host = layout.stage.webHostView(for: member.id)
					attachHandleIfNeeded(handle, to: host)
					_ = api.pointee.tab_set_visible?(handle, 1)
				}
			}
			if previousHandle != nil {
				state.activeAttachedHandle = previousHandle
				_ = api.pointee.tab_focus?(previousHandle!)
			} else {
				state.activeAttachedHandle = previousSplitItems.compactMap { state.tabHandles[$0.id] }.first
			}
			syncDevToolsHostingForStage()
			return
		}

		layout.stage.setSplitPanes([], ratios: [], theme: theme)
		if let previousHandle {
			let hostID = ObjectIdentifier(layout.stage.webHostView)
			for handle in state.attachedHandles where handle != previousHandle {
				_ = api.pointee.tab_set_visible?(handle, 0)
				_ = api.pointee.tab_detach?(handle)
				state.attachedHandles.remove(handle)
				state.attachedHostViewsByHandle.removeValue(forKey: handle)
			}
			if state.activeAttachedHandle != previousHandle
				|| state.attachedHostViewsByHandle[previousHandle] != hostID {
				let view = Unmanaged.passUnretained(layout.stage.webHostView.pageHostView).toOpaque()
				_ = api.pointee.tab_attach?(previousHandle, view)
				state.activeAttachedHandle = previousHandle
				state.attachedHandles.insert(previousHandle)
				state.attachedHostViewsByHandle[previousHandle] = hostID
			}
			_ = api.pointee.tab_set_visible?(previousHandle, 1)
			_ = api.pointee.tab_focus?(previousHandle)
			syncDevToolsHostingForStage()
		} else {
			detachAllStageHandles()
		}
	}

	func evictOverflowWarmPooledHandles() {
		for evicted in state.takeOverflowWarmPooledHandles() {
			_ = api.pointee.tab_detach?(evicted)
		}
	}

	func switchEngineToLiveHandle(_ nextHandle: ri_handle) {
		let prev = state.activeAttachedHandle
		let singleHostID = ObjectIdentifier(layout.stage.webHostView)
		if prev == nextHandle
			&& state.attachedHandles == [nextHandle]
			&& state.attachedHostViewsByHandle[nextHandle] == singleHostID {
			_ = api.pointee.tab_set_visible?(nextHandle, 1)
			layout.stage.webHostView.pageHostView.fitContent()
			_ = api.pointee.tab_focus?(nextHandle)
			syncDevToolsHostingForStageIfNeeded()
			return
		}

		if let prev, prev != nextHandle {
			cancelBackgroundThumbnailCapture(forTab: prev)
		}

		state.removeWarmPooledHandle(nextHandle)

		var outgoingHandles = state.attachedHandles
		if let prev {
			outgoingHandles.insert(prev)
		}
		outgoingHandles.remove(nextHandle)

		for outgoing in outgoingHandles {
			exitHTML5FullScreenIfNeeded(forTab: outgoing)
		}

		// Attach/promote and reveal the incoming handle BEFORE hiding outgoing handles so
		// the stage never passes through a zero-visible-web-view frame (no empty backdrop flash).
		// When nextHandle is already warm-pooled in pageHostView, SDK tab_attach
		// promotes it in place without removeFromSuperview/addSubview compositor teardown.
		let view = Unmanaged.passUnretained(layout.stage.webHostView.pageHostView).toOpaque()
		report(api.pointee.tab_attach?(nextHandle, view) ?? RI_FAILED, operation: "attach tab")
		_ = api.pointee.tab_set_visible?(nextHandle, 1)
		layout.stage.webHostView.pageHostView.fitContent()
		_ = api.pointee.tab_focus?(nextHandle)

		for outgoing in outgoingHandles {
			let wasInSingleStageHost = (state.attachedHostViewsByHandle[outgoing] == singleHostID)
			_ = api.pointee.tab_set_visible?(outgoing, 0)
			state.attachedHandles.remove(outgoing)
			state.attachedHostViewsByHandle.removeValue(forKey: outgoing)
			if wasInSingleStageHost
				&& state.itemIDsByTabHandle[outgoing] != nil
				&& state.warmWebViewPoolCapacity > 0 {
				state.recordWarmPooledHandle(outgoing)
			} else {
				_ = api.pointee.tab_detach?(outgoing)
			}
		}

		state.activeAttachedHandle = nextHandle
		state.attachedHandles = [nextHandle]
		state.attachedHostViewsByHandle[nextHandle] = singleHostID
		evictOverflowWarmPooledHandles()
		syncDevToolsHostingForStageIfNeeded()
	}

	@discardableResult
	func instantiateAndAttach(_ item: SidebarItemRecord) -> Bool {
		var handle = state.tabHandles[item.id]
		if handle == nil {
			guard let profileHandle = state.profileHandles[item.profileID] else { return false }
			let wasSleeping = item.isSleeping
			let savedScroll = item.savedScrollPosition
			let targetURL = item.effectiveURL.flatMap { $0.isEmpty ? nil : $0 } ?? "about:blank"

			if wasSleeping {
				do {
					try store.setTabSleeping(itemID: item.id, isSleeping: false, savedScroll: savedScroll)
					state.updateItemInMemory(item.id) { $0.isSleeping = false }
				} catch {
					reportStoreError(error, operation: "clear sleeping state on wake")
				}
			}

			var newHandle: ri_handle = 0
			let status: ri_status
			if wasSleeping && targetURL != "about:blank" && api.pointee.tab_navigate != nil {
				status = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
				if status == RI_OK && newHandle != 0 {
					let navStatus = targetURL.withCString { api.pointee.tab_navigate?(newHandle, $0) ?? RI_FAILED }
					report(navStatus, operation: "navigate woken sleeping tab")
				}
			} else {
				status = targetURL.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
			}
			report(status, operation: "create tab")
			guard status == RI_OK, newHandle != 0 else { return false }

			if wasSleeping, let savedScroll {
				state.pendingScrollRestore[item.id] = savedScroll
			}

			state.tabHandles[item.id] = newHandle
			state.itemIDsByTabHandle[newHandle] = item.id
			state.liveTabStates[item.id] = LiveTabRuntimeState(itemID: item.id, profileID: item.profileID, handle: newHandle)
			state.pendingNavigations[newHandle] = targetURL
			handle = newHandle
		}
		guard let liveHandle = handle else { return false }
		switchEngineToLiveHandle(liveHandle)
		return true
	}

	struct LiveTabTeardownResult {
		let closedHandle: ri_handle?
		let wasAttached: Bool
		let succeeded: Bool
	}

	@discardableResult
	func teardownLiveTab(
		for itemID: UUID,
		operation: String = "close tab",
		abortOnCloseFailure: Bool = true,
		clearRecoveryState: Bool = true,
		clearAudioExemption: Bool = true,
		cancelSleepProbe: Bool = true
	) -> LiveTabTeardownResult {
		guard let handle = state.tabHandles[itemID] else {
			if cancelSleepProbe {
				tabSleepManager.cancelProbe(for: itemID)
			}
			if clearRecoveryState {
				recoveryMonitor.clearState(for: itemID)
			}
			state.pendingScrollRestore.removeValue(forKey: itemID)
			if clearAudioExemption, var flags = tabExemptions[itemID], flags.isPlayingAudio {
				flags.isPlayingAudio = false
				setTabExemption(flags, for: itemID)
			}
			return LiveTabTeardownResult(closedHandle: nil, wasAttached: false, succeeded: true)
		}

		let wasAttached = (state.activeAttachedHandle == handle || state.attachedHandles.contains(handle))
		if activeContextMenu?.tab == handle {
			cancelContextMenu()
		}
		state.markIntentionalClose(handle)
		let status = api.pointee.tab_close?(handle) ?? RI_FAILED
		if abortOnCloseFailure {
			report(status, operation: operation)
			guard status == RI_OK else {
				_ = state.consumeIntentionalClose(handle)
				return LiveTabTeardownResult(closedHandle: handle, wasAttached: wasAttached, succeeded: false)
			}
		} else if status != RI_OK {
			_ = state.consumeIntentionalClose(handle)
		}

		scriptTracker.cancelRequests(forTabHandle: handle)
		backgroundThumbnailCaptureRequestIDsByTab.removeValue(forKey: handle)
		sdkBridge.cancelPendingCaptures(forTab: handle)
		cleanupDevToolsForClosedTab(handle, itemID: itemID)
		state.tabHandles.removeValue(forKey: itemID)
		state.itemIDsByTabHandle.removeValue(forKey: handle)
		state.liveTabStates.removeValue(forKey: itemID)
		layout.stage.setPageThemeColor(nil, for: itemID)
		state.pendingNavigations.removeValue(forKey: handle)
		state.attachedHandles.remove(handle)
		state.attachedHostViewsByHandle.removeValue(forKey: handle)
		state.removeWarmPooledHandle(handle)
		state.cachedSecurityInfoByTabHandle.removeValue(forKey: handle)
		state.legacyDevToolsOpenByTabHandle.removeValue(forKey: handle)
		if state.activeAttachedHandle == handle {
			state.activeAttachedHandle = nil
		}
		if cancelSleepProbe {
			tabSleepManager.cancelProbe(for: itemID)
		}
		if clearRecoveryState {
			recoveryMonitor.clearState(for: itemID)
		}
		state.pendingScrollRestore.removeValue(forKey: itemID)
		if clearAudioExemption, var flags = tabExemptions[itemID], flags.isPlayingAudio {
			flags.isPlayingAudio = false
			setTabExemption(flags, for: itemID)
		}
		return LiveTabTeardownResult(closedHandle: handle, wasAttached: wasAttached, succeeded: true)
	}

	func closeLiveHandleOnly(for itemID: UUID, clearRecoveryState: Bool = true) {
		_ = teardownLiveTab(
			for: itemID,
			operation: "close tab",
			abortOnCloseFailure: false,
			clearRecoveryState: clearRecoveryState
		)
	}

	// MARK: - Commands, Menus & Workspace Import

	private func targetItemID(for targetHandle: ri_handle?) -> UUID? {
		if let targetHandle {
			return state.itemIDsByTabHandle[targetHandle]
		}
		if let attached = state.activeAttachedHandle {
			return state.itemIDsByTabHandle[attached]
		}
		return nil
	}

	private func targetLiveHandle(for targetHandle: ri_handle?) -> ri_handle? {
		if let targetHandle {
			return state.itemIDsByTabHandle[targetHandle] != nil ? targetHandle : nil
		}
		return state.activeAttachedHandle
	}

	func canPerform(_ command: BrowserCommand) -> Bool {
		switch command {
		case .newTab, .editLocation:
			return state.activeSpace != nil
		case .newSplit:
			guard state.isActiveProfileReady,
			      state.activeSpace != nil,
			      state.activeItem?.section != .favorite else { return false }
			if let group = state.activeSplitGroup {
				return state.splitMembers(for: group.id).count < SplitGroupRecord.maxPaneCount
			}
			return true
		case .closeSplitPane, .separateFromSplit:
			return state.activeSplitGroup != nil && state.activeItem != nil
		case .expandCurrentSplit:
			guard let group = state.activeSplitGroup, state.activeItem != nil else { return false }
			return state.splitMembers(for: group.id).count >= 2
		case .toggleSidebar, .quit, .importWorkspace:
			return true
		case .togglePinnedTabsCollapsed:
			guard let spaceID = state.activeSpace?.id else { return false }
			return state.snapshot.items.contains { $0.spaceID == spaceID && $0.section == .pinned }
		case .closeTab(let target):
			return (target == nil && (isAnyOmnibarOpen || state.activePeek != nil)) || targetItemID(for: target) != nil
		case .reload(let target), .reloadIgnoringCache(let target):
			if targetLiveHandle(for: target) != nil {
				return true
			}
			guard target == nil, let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) != .healthy
		case .clearCookiesAndRefresh:
			return canClearCookiesAndRefreshActiveTab()
		case .clearCacheAndRefresh:
			return canPerform(.reloadIgnoringCache())
		case .back(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.canGoBack } ?? false
		case .forward(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.canGoForward } ?? false
		case .stop(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.isLoading } ?? false
		case .selectNextTab, .selectPreviousTab:
			return state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false).count > 1
		case .selectTab(let index):
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard (1...9).contains(index), !itemIDs.isEmpty else { return false }
			return index == 9 || index <= itemIDs.count
		case .revealTabInSidebar:
			return state.activeItem != nil
		case .selectSpace(let index):
			return index >= 1 && index <= state.snapshot.spaces.count
		case .selectPreviousSpace, .selectNextSpace:
			return state.snapshot.spaces.count > 1
		case .togglePinActiveTab:
			return state.activeItem != nil
		case .resetPinnedTab:
			guard let item = state.activeItem else { return false }
			return (item.section == .favorite || item.section == .pinned) && !(item.anchorURL ?? "").isEmpty
		case .resetAllTabsInSpace:
			return hasResettableTabsInActiveSpace()
		case .clearTodayTabs:
			return !clearableTodayItems().isEmpty
		case .newFolder:
			return state.activeSpace != nil
		case .newSpace:
			return !state.snapshot.profiles.isEmpty
		case .reopenClosedTab:
			guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
				return false
			}
			return state.snapshot.archives.contains { $0.profileID == profileID }
		case .undoWorkspace:
			return undoStack.canUndo
		case .redoWorkspace:
			return undoStack.canRedo
		case .find, .findNext, .findPrevious:
			guard state.activeAttachedHandle != nil,
			      let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) == .healthy
		case .viewSource:
			return state.activeSpace != nil && state.isActiveProfileReady && viewableSourceURLForActiveTab() != nil
		case .zoomIn, .zoomOut, .resetZoom,
		     .toggleMuteTab, .print, .toggleDevTools,
		     .toggleConsole, .showNetworkInspector, .inspectElement,
		     .toggleDeveloperMode, .capturePortion:
			return state.activeAttachedHandle != nil
		case .capturePortrait:
			return state.activeAttachedHandle != nil && hasPageCaptureAPI
		case .sleepTab:
			guard let active = state.activeItem,
			      active.kind == .tab,
			      !active.isSleeping else {
				return false
			}
			return state.tabHandles[active.id] != nil
		case .copyCleanURL, .copyURLAsMarkdown:
			return !SidebarHeaderView.isBlankOrEmptyURL(state.activeItem?.effectiveURL ?? "")
		case .showHistory, .showDownloads:
			return state.isActiveProfileReady
		case .openLibrary:
			return state.isActiveProfileReady || layout.sidebar.model.isLibraryPresented
		case .openSettings:
			return true
		case .toggleSplitOrientation:
			guard let group = state.activeSplitGroup else { return false }
			return state.splitMembers(for: group.id).count >= 2
		}
	}

	@discardableResult
	func importWorkspace(from url: URL, source: ImportSource) throws -> ImportSummary {
		let existingKeys = Set(state.snapshot.profiles.map(\.engineKey))
		let baseSortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		var baseFavoriteSortOrderByProfileID: [UUID: Int] = [:]
		for profile in state.snapshot.profiles {
			let existingMax = state.containerSiblings(
				profileID: profile.id,
				section: .favorite,
				spaceID: nil,
				parentFolderID: nil
			).map(\.sortOrder).max() ?? -1
			baseFavoriteSortOrderByProfileID[profile.id] = existingMax + 1
		}
		let plan = try WorkspaceImporter.buildPlan(
			from: url,
			source: source,
			existingProfileKeys: existingKeys,
			existingProfiles: state.snapshot.profiles,
			baseSortOrder: baseSortOrder,
			baseFavoriteSortOrderByProfileID: baseFavoriteSortOrderByProfileID
		)

		let previousActiveSpaceID = state.activeSpace?.id
		try store.applyImport(
			profiles: plan.profiles,
			spaces: plan.spaces,
			items: plan.items,
			splitGroups: plan.splitGroups,
			setActiveSpaceID: plan.activeSpaceID
		)
		try reloadSnapshot(refreshing: .all)

		if let importedActiveSpaceID = plan.activeSpaceID,
		   let targetSpace = state.space(for: importedActiveSpaceID) {
			if previousActiveSpaceID != importedActiveSpaceID {
				if state.activePeek != nil {
					dismissPeek(restoreFocus: false)
				}
				cancelContextMenu()
				if isAnyOmnibarOpen {
					commandBarDismiss()
				}
				detachAllStageHandles()
			}
			activateSpaceContext(targetSpace)
		}

		refresh()
		return plan.summary
	}

	func importWorkspace(from source: ImportSource) {
		lastRequestedImportSource = source
		guard window.isVisible else { return }

		let panel = NSOpenPanel()
		panel.title = "Import from \(source.displayName)"
		panel.prompt = "Import"
		panel.canChooseFiles = true
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = false
		if let defaultDir = defaultImportDirectory(for: source) {
			panel.directoryURL = defaultDir
		}

		panel.beginSheetModal(for: window) { [weak self] response in
			guard let self, response == .OK, let selectedURL = panel.url else { return }
			do {
				let summary = try self.importWorkspace(from: selectedURL, source: source)
				self.presentImportSummaryAlert(source: source, summary: summary)
			} catch {
				self.presentImportErrorAlert(source: source, error: error)
			}
		}
	}

	private func defaultImportDirectory(for source: ImportSource) -> URL? {
		let fm = FileManager.default
		let home = fm.homeDirectoryForCurrentUser
		switch source {
		case .arc:
			let dir = home.appendingPathComponent("Library/Application Support/Arc/User Data", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		case .chrome:
			let dir = home.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		case .safari:
			let plist = home.appendingPathComponent("Library/Safari/Bookmarks.plist", isDirectory: false)
			if fm.fileExists(atPath: plist.path) {
				return plist.deletingLastPathComponent()
			}
			let dir = home.appendingPathComponent("Library/Safari", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		}
	}

	private func presentImportSummaryAlert(source: ImportSource, summary: ImportSummary) {
		let alert = NSAlert()
		alert.messageText = "Imported from \(source.displayName)"
		alert.informativeText = "Imported \(summary.spacesCount) spaces, \(summary.favoritesCount) favorites, \(summary.pinnedTabsCount) pinned tabs, \(summary.foldersCount) folders, and \(summary.todayTabsCount) today tabs."
		alert.addButton(withTitle: "OK")
		alert.beginSheetModal(for: window, completionHandler: nil)
	}

	private func presentImportErrorAlert(source: ImportSource, error: Error) {
		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = "Failed to Import from \(source.displayName)"
		alert.informativeText = error.localizedDescription
		alert.addButton(withTitle: "OK")
		alert.beginSheetModal(for: window, completionHandler: nil)
	}

	func bringMainWindowToFrontForModal() {
		onBringMainWindowToFront?()
		guard showWindow else { return }
		if window.isMiniaturized {
			window.deminiaturize(nil)
		}
		window.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
	}

	func prepareForOverlayFocus() {
		cancelContextMenu()
		layout.sidebar.model.dismissAllPopovers()
		if showWindow {
			if window.isMiniaturized {
				window.deminiaturize(nil)
			}
			if !window.isVisible || !window.isKeyWindow {
				window.makeKeyAndOrderFront(nil)
			}
		}
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_resign_focus?(attached)
		}
		if let peek = state.activePeek {
			_ = api.pointee.tab_resign_focus?(peek.handle)
		}
	}

	func perform(_ command: BrowserCommand) {
		guard canPerform(command) else { return }
		switch command {
		case .toggleSidebar:
			layout.sidebar.model.dismissFolderPreview()
			var p = layout.presentation
			p.togglePinned()
			if !p.visible && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			}
			layout.apply(p)
		case .togglePinnedTabsCollapsed:
			if let spaceID = state.activeSpace?.id {
				togglePinnedSectionCollapsed(spaceID)
			}
		case .newTab:
			if !layout.commandBar.isHidden && layout.commandBar.model.newTab {
				layout.commandBar.dismiss()
				return
			}
			guard let activeSpace = state.activeSpace else { return }
			prepareForOverlayFocus()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			if !state.isActiveProfileReady {
				openProfileIfNeeded(activeSpace.profileID)
			}
			activeOmnibarSurface = .commandBar
			layout.commandBarTargetPaneItemID = nil
			layout.stage.setEditingURLPane(nil)
			layout.commandBar.show(
				newTab: true,
				value: "",
				theme: activeSpace.theme,
				targetHorizontalBounds: nil
			)
			refresh()
		case .newSplit:
			if createNewSplitPane() != nil {
				perform(.editLocation)
			}
		case .closeSplitPane:
			closeActiveSplitPane()
		case .separateFromSplit:
			if let activeID = state.activeItem?.id {
				removeItemFromSplit(activeID)
			}
		case .expandCurrentSplit:
			expandOrRestoreCurrentSplit()
		case .editLocation:
			guard let activeSpace = state.activeSpace else { return }
			prepareForOverlayFocus()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			if !state.isActiveProfileReady {
				openProfileIfNeeded(activeSpace.profileID)
			}
			activeOmnibarSurface = .commandBar
			let rawURL = state.activeItem?.effectiveURL ?? ""
			let url = SidebarHeaderView.isBlankOrEmptyURL(rawURL) ? "" : rawURL
			let cached = url.isEmpty ? nil : state.activeFaviconStore?.image(forPageURL: url)
			let itemFavicon = url.isEmpty ? nil : state.activeItem.flatMap { state.faviconImagesByItemID[$0.id] }
			let editTargetPaneID: UUID? = layout.stage.isSplitMode ? state.activeItem?.id : nil
			layout.commandBarTargetPaneItemID = (layout.stage.isSplitMode && layout.stage.splitOrientation == .horizontal)
				? editTargetPaneID
				: nil
			layout.stage.setEditingURLPane(editTargetPaneID)
			let editTargetBounds = layout.commandBarTargetPaneItemID.flatMap { layout.stage.paneFrame(for: $0, in: layout) }
			layout.commandBar.show(
				newTab: false,
				value: url,
				favicon: cached ?? itemFavicon,
				theme: activeSpace.theme,
				targetHorizontalBounds: editTargetBounds
			)
			refresh()
		case .closeTab(let target):
			if target == nil && !layout.commandBar.isHidden {
				layout.commandBar.dismiss()
			} else if target == nil && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			} else if target == nil && state.activePeek != nil {
				dismissPeek(restoreFocus: true)
			} else if let itemID = targetItemID(for: target) {
				closeItem(itemID)
			}
		case .reload(let target):
			if let itemID = targetItemID(for: target) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: false)
			}
		case .reloadIgnoringCache(let target):
			if let itemID = targetItemID(for: target) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: true)
			}
		case .clearCookiesAndRefresh:
			clearCookiesAndRefreshActiveTab()
		case .clearCacheAndRefresh:
			emptyCacheAndHardReloadActiveTab()
		case .back(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_back?(handle)
			}
		case .forward(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_forward?(handle)
			}
		case .stop(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_stop?(handle)
			}
		case .selectNextTab:
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard itemIDs.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { itemIDs.firstIndex(of: $0) } ?? 0
			let next = (current + 1) % itemIDs.count
			activateItem(itemIDs[next])
		case .selectPreviousTab:
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard itemIDs.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { itemIDs.firstIndex(of: $0) } ?? 0
			let prev = (current - 1 + itemIDs.count) % itemIDs.count
			activateItem(itemIDs[prev])
		case .selectTab(let index):
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard (1...9).contains(index), !itemIDs.isEmpty else { return }
			let targetIndex = index == 9 ? itemIDs.count - 1 : index - 1
			guard itemIDs.indices.contains(targetIndex) else { return }
			activateItem(itemIDs[targetIndex])
		case .revealTabInSidebar:
			revealActiveTabInSidebar()
		case .selectSpace(let index):
			let spaces = state.snapshot.spaces
			guard index >= 1 && index <= spaces.count else { return }
			switchToSpace(spaces[index - 1].id)
		case .selectPreviousSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let prev = (current - 1 + spaces.count) % spaces.count
			switchToSpace(spaces[prev].id)
		case .selectNextSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let next = (current + 1) % spaces.count
			switchToSpace(spaces[next].id)
		case .togglePinActiveTab:
			guard let activeItem = state.activeItem else { return }
			if activeItem.section == .today {
				pinItem(activeItem.id)
			} else {
				unpinItem(activeItem.id)
			}
		case .resetPinnedTab:
			guard let activeItem = state.activeItem else { return }
			resetItemToAnchor(activeItem.id)
		case .resetAllTabsInSpace:
			resetAllTabsInActiveSpace()
		case .clearTodayTabs:
			_ = clearTodayTabs()
		case .newFolder:
			do {
				_ = try createFolder(title: "New Folder")
			} catch {
				reportStoreError(error, operation: "create folder")
			}
		case .newSpace:
			guard !state.snapshot.profiles.isEmpty else { return }
			prepareForOverlayFocus()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if !layout.presentation.visible {
				var p = layout.presentation
				p.setHovered(true)
				layout.apply(p)
			}
			layout.sidebar.model.beginCreateSpace()
		case .reopenClosedTab:
			_ = reopenLastClosedTab()
		case .undoWorkspace:
			_ = undoWorkspaceAction()
		case .redoWorkspace:
			_ = redoWorkspaceAction()
		case .importWorkspace(let source):
			importWorkspace(from: source)
		case .find:
			openFindBar()
		case .findNext:
			if let activeID = state.activeItem?.id,
			   let query = state.liveTabStates[activeID]?.findState.query,
			   !query.isEmpty {
				let matchCase = state.liveTabStates[activeID]?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: true, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .findPrevious:
			if let activeID = state.activeItem?.id,
			   let query = state.liveTabStates[activeID]?.findState.query,
			   !query.isEmpty {
				let matchCase = state.liveTabStates[activeID]?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: false, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .zoomIn:
			zoomInActiveTab()
		case .zoomOut:
			zoomOutActiveTab()
		case .resetZoom:
			resetZoomActiveTab()
		case .toggleMuteTab:
			if let activeID = state.activeItem?.id {
				toggleMuteItem(activeID)
			}
		case .sleepTab:
			sleepActiveTab()
		case .print:
			printActiveTab()
		case .viewSource:
			openViewSourceForActiveTab()
		case .toggleDevTools:
			toggleDevToolsForActiveTab()
		case .toggleConsole:
			performDevToolsActionForActiveTab(.showConsole)
		case .showNetworkInspector:
			performDevToolsActionForActiveTab(.showNetwork)
		case .inspectElement:
			performDevToolsActionForActiveTab(.inspect)
		case .toggleDeveloperMode:
			sidebarToggleDeveloperMode()
		case .capturePortion:
			startCapturePortion()
		case .capturePortrait:
			sidebarCapturePage(.portrait, clipRect: nil)
		case .copyCleanURL:
			copyCleanURLForActiveTab()
		case .showHistory:
			showHistoryView()
		case .showDownloads:
			showDownloadsView()
		case .openLibrary:
			openLibraryView()
		case .openSettings:
			openSettingsWindow(tab: nil)
		case .copyURLAsMarkdown:
			copyURLAsMarkdownForActiveTab()
		case .toggleSplitOrientation:
			toggleActiveSplitOrientation()
		case .quit:
			requestApplicationQuit()
		}
	}

	private func isWebContentFirstResponder() -> Bool {
		guard let responderView = window.firstResponder as? NSView else { return false }
		return responderView.isDescendant(of: layout.stage.webHostView)
			|| responderView.isDescendant(of: layout.stage.splitContainerView)
			|| responderView.isDescendant(of: layout.stage.peekContainerView.peekHostView)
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

	private func activeEditableTextResponder(in targetWindow: NSWindow? = nil) -> NSText? {
		let activeWindow = targetWindow ?? NSApp.keyWindow ?? window
		guard let text = activeWindow.firstResponder as? NSText, text.isEditable else {
			return nil
		}
		return text
	}

	func handleEscapeKey() -> Bool {
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
			return true
		}
		if let onEscapeKey, onEscapeKey() {
			return true
		}
		if !layout.commandBar.isHidden {
			layout.commandBar.dismiss()
			return true
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.dismiss()
			return true
		}
		if layout.sidebar.model.hoveredFolderPreview != nil {
			layout.folderPreviewOverlay.hide(restoreFocus: true)
			layout.sidebar.model.dismissFolderPreview()
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		if ArcModalPresenter.cancelActiveModal(in: window) {
			return true
		}
		if layout.sidebar.model.isPlusPopoverPresented {
			layout.sidebar.model.isPlusPopoverPresented = false
			return true
		}
		if layout.sidebar.model.isCreatingSpace {
			layout.sidebar.model.cancelCreateSpace()
			return true
		}
		if isDockedDevToolsFirstResponderInMainWindow() {
			return false
		}
		if state.fullscreenTabHandle != nil {
			return false
		}
		if state.activePeek != nil {
			dismissPeek(restoreFocus: true)
			return true
		}
		if let responderView = window.firstResponder as? NSView,
		   (window.firstResponder as? NSText)?.isEditable == true,
		   responderView.isDescendant(of: layout.sidebar) {
			if layout.sidebar.model.isLibraryPresented && layout.sidebar.model.selectedLibraryTab != .spaces {
				window.makeFirstResponder(nil)
				layout.sidebar.model.closeLibrary()
				if let attached = state.activeAttachedHandle {
					_ = api.pointee.tab_focus?(attached)
				}
				return true
			}
			return false
		}
		if let activeID = state.activeItem?.id,
		   state.liveTabStates[activeID]?.findState.isVisible == true {
			dismissFindBar()
			return true
		}
		if layout.sidebar.model.isLibraryPresented {
			layout.sidebar.model.closeLibrary()
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		return false
	}

	func sidebarPerform(_ command: BrowserCommand) {
		perform(command)
	}

	@objc func performMenuCommand(_ item: NSMenuItem) {
		guard let command = item.representedObject as? BrowserCommand else { return }
		if case .closeTab(nil) = command,
		   let keyWindow = keyWindowProvider(),
		   keyWindow !== window {
			keyWindow.performClose(item)
			return
		}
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
		   let controller = undockedDevToolsWindows[undockedHandle] {
			switch command {
			case .toggleDevTools, .toggleConsole, .inspectElement, .reload, .reloadIgnoringCache:
				if devToolsWindow(controller, performCommand: command) {
					return
				}
			default:
				break
			}
		}
		if command == .undoWorkspace, let text = activeEditableTextResponder() {
			let undoSelector = NSSelectorFromString("undo:")
			if text.responds(to: undoSelector) {
				NSApp.sendAction(undoSelector, to: text, from: item)
			} else {
				text.undoManager?.undo()
			}
			return
		}
		if command == .redoWorkspace, let text = activeEditableTextResponder() {
			let redoSelector = NSSelectorFromString("redo:")
			if text.responds(to: redoSelector) {
				NSApp.sendAction(redoSelector, to: text, from: item)
			} else {
				text.undoManager?.redo()
			}
			return
		}
		perform(command)
	}

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		guard let command = menuItem.representedObject as? BrowserCommand else { return false }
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
			if let activeItem = state.activeItem,
			   activeItem.section == .pinned || activeItem.section == .favorite {
				menuItem.title = "Close Tab"
			} else {
				menuItem.title = "Archive Tab"
			}
		case .undoWorkspace:
			if let text = activeEditableTextResponder() {
				if let undoManager = text.undoManager, undoManager.canUndo {
					let actionName = undoManager.undoActionName
					menuItem.title = actionName.isEmpty ? "Undo" : "Undo \(actionName)"
					return true
				}
				menuItem.title = "Undo"
				return false
			}
			if let actionName = undoStack.undoActionName {
				menuItem.title = "Undo \(actionName)"
			} else {
				menuItem.title = "Undo"
			}
		case .redoWorkspace:
			if let text = activeEditableTextResponder() {
				if let undoManager = text.undoManager, undoManager.canRedo {
					let actionName = undoManager.redoActionName
					menuItem.title = actionName.isEmpty ? "Redo" : "Redo \(actionName)"
					return true
				}
				menuItem.title = "Redo"
				return false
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
			let isMuted = state.activeItem.flatMap { state.liveTabStates[$0.id]?.isMuted } ?? false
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

	// MARK: - SidebarActionDelegate

	func sidebarSelectItem(_ itemID: UUID) {
		activateItem(itemID)
	}

	func sidebarCloseItem(_ itemID: UUID) {
		closeItem(itemID)
	}

	func sidebarSleepItem(_ itemID: UUID) {
		_ = sleepItem(itemID)
	}

	func sleepActiveTab() {
		guard let activeID = state.activeItem?.id else { return }
		_ = sleepItem(activeID)
	}

	@discardableResult
	func sleepItem(_ itemID: UUID) -> Bool {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      !item.isSleeping,
		      state.tabHandles[itemID] != nil else {
			return false
		}
		tabSleepManager.cancelProbe(for: itemID)

		do {
			try store.setTabSleeping(itemID: itemID, isSleeping: true, savedScroll: nil)
		} catch {
			reportStoreError(error, operation: "persist sleeping tab state")
			return false
		}

		let teardown = teardownLiveTab(
			for: itemID,
			operation: "sleep tab",
			abortOnCloseFailure: true,
			clearRecoveryState: true,
			clearAudioExemption: true,
			cancelSleepProbe: false
		)
		guard teardown.succeeded else {
			try? store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			return false
		}

		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		state.updateItemInMemory(itemID) {
			$0.isSleeping = true
			$0.savedScrollX = nil
			$0.savedScrollY = nil
		}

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

		do {
			for space in affectedSpaces {
				let nextLive = state.displayedTabItems(for: space).first { candidate in
					!excludedIDs.contains(candidate.id)
						&& !candidate.isSleeping
						&& state.tabHandles[candidate.id] != nil
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive?.id }
				if let nextLive {
					tabMRUHistory.recordActivation(nextLive.id, in: space.id)
				}
				if space.id == activeSpaceID {
					if let nextLive {
						if state.isProfileReady(nextLive.profileID) {
							syncStageForActiveSelection()
						} else {
							state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
						}
					} else {
						syncStagePanesOnly()
						detachAllStageHandles()
					}
				}
			}
		} catch {
			reportStoreError(error, operation: "update active item after sleep")
		}

		refresh()
		return true
	}

	func sidebarReloadItem(_ itemID: UUID) {
		reloadItem(itemID, ignoreCache: false)
	}

	func sidebarToggleMute(_ itemID: UUID) {
		toggleMuteItem(itemID)
	}

	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
		guard itemID != nextItemID,
		      let movedItem = state.item(for: itemID) else { return }

		if let nextItemID {
			guard let nextItem = state.item(for: nextItemID) else { return }
			let targetSiblings = state.containerSiblings(
				profileID: nextItem.profileID,
				section: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID
			).filter { $0.id != itemID }
			let destination = targetSiblings.firstIndex(where: { $0.id == nextItemID }) ?? targetSiblings.count
			moveItemAcrossContainers(
				movedItem,
				toSection: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID,
				index: destination,
				targetProfileID: nextItem.profileID
			)
		} else {
			let targetSpace = state.activeSpace
			let targetSection: SidebarSection = movedItem.kind == .folder
				? .pinned
				: (movedItem.section == .favorite && targetSpace != nil && targetSpace?.profileID != movedItem.profileID ? .today : movedItem.section)
			let targetSpaceID: UUID? = targetSection == .favorite ? nil : (targetSpace?.id ?? movedItem.spaceID)
			let targetProfileID = targetSpace?.profileID ?? movedItem.profileID
			let targetParentFolderID: UUID? = (targetSpaceID == movedItem.spaceID && targetProfileID == movedItem.profileID)
				? movedItem.parentFolderID
				: nil
			let siblings = state.containerSiblings(
				profileID: targetProfileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID
			).filter { $0.id != itemID }
			moveItemAcrossContainers(
				movedItem,
				toSection: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				index: siblings.count,
				targetProfileID: targetProfileID
			)
		}
	}

	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {
		guard itemID != siblingID,
		      let movedItem = state.item(for: itemID),
		      let sibling = state.item(for: siblingID) else { return }
		let targetSiblings = state.containerSiblings(
			profileID: sibling.profileID,
			section: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID
		).filter { $0.id != itemID }
		let destination = (targetSiblings.firstIndex(where: { $0.id == siblingID }).map { $0 + 1 }) ?? targetSiblings.count
		moveItemAcrossContainers(
			movedItem,
			toSection: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID,
			index: destination,
			targetProfileID: sibling.profileID
		)
	}

	func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID) {
		guard itemID != folderID,
		      let movedItem = state.item(for: itemID),
		      let folder = state.item(for: folderID),
		      folder.kind == .folder else { return }
		moveItemAcrossContainers(
			movedItem,
			toSection: folder.section,
			spaceID: folder.spaceID,
			parentFolderID: folder.id,
			index: nil,
			targetProfileID: folder.profileID
		)
	}

	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		guard let movedItem = state.item(for: itemID) else { return }
		let targetParentID: UUID? = (section == .pinned || section == .today) ? parentFolderID : nil
		let targetSpaceID: UUID?
		let targetProfileID: UUID
		if section == .favorite {
			targetSpaceID = nil
			targetProfileID = state.activeSpace?.profileID ?? movedItem.profileID
		} else if let targetParentID, let parentFolder = state.item(for: targetParentID) {
			targetSpaceID = parentFolder.spaceID
			targetProfileID = parentFolder.profileID
		} else if let activeSpace = state.activeSpace {
			targetSpaceID = activeSpace.id
			targetProfileID = activeSpace.profileID
		} else {
			targetSpaceID = resolvedTargetSpaceID(forProfile: movedItem.profileID, preferredSpaceID: movedItem.spaceID)
			targetProfileID = targetSpaceID.flatMap { state.space(for: $0)?.profileID } ?? movedItem.profileID
		}
		moveItemAcrossContainers(
			movedItem,
			toSection: section,
			spaceID: targetSpaceID,
			parentFolderID: targetParentID,
			index: index,
			targetProfileID: targetProfileID
		)
	}

	private func moveItemAcrossContainers(
		_ movedItem: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		targetProfileID: UUID? = nil
	) {
		do {
			try performItemMove(
				movedItem,
				toSection: section,
				spaceID: spaceID,
				parentFolderID: parentFolderID,
				index: index,
				targetProfileID: targetProfileID,
				assignAnchorIfMissing: true
			)
		} catch {
			reportStoreError(error, operation: "move sidebar item")
		}
	}

	func sidebarResetToAnchor(_ itemID: UUID) {
		resetItemToAnchor(itemID)
	}

	func sidebarReplaceAnchorURL(_ itemID: UUID) {
		replaceItemAnchorURL(itemID)
	}

	func sidebarRenameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		if item.kind == .folder {
			let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			guard !trimmed.isEmpty else { return }
			do {
				if item.customTitle != nil {
					try store.renameItem(itemID: itemID, customTitle: nil)
				}
				try renameFolder(itemID, title: trimmed)
			} catch {
				reportStoreError(error, operation: "rename folder")
			}
		} else {
			renameItem(itemID, customTitle: customTitle)
		}
	}

	func sidebarToggleFolderCollapsed(_ folderID: UUID) {
		toggleFolderCollapsed(folderID)
	}

	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) {
		togglePinnedSectionCollapsed(spaceID)
	}

	func sidebarCreateFolder(title: String, parentFolderID: UUID?) {
		sidebarCreateFolder(title: title, spaceID: nil, parentFolderID: parentFolderID)
	}

	func sidebarCreateFolder(title: String, spaceID: UUID?, parentFolderID: UUID?) {
		do {
			_ = try createFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
		} catch {
			reportStoreError(error, operation: "create folder")
		}
	}

	func sidebarDeleteFolder(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let hasDescendantTabs = state.descendantIDs(of: folderID).contains {
			state.item(for: $0)?.kind == .tab
		}
		if hasDescendantTabs {
			presentDeleteFolderModal(for: folderID)
		} else {
			deleteFolder(folderID)
		}
	}

	func presentDeleteFolderModal(for folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		prepareForOverlayFocus()
		let confirmDelete: () -> Void = { [weak self] in
			self?.deleteFolder(folderID)
		}
		ArcModalPresenter.present(
			in: window,
			id: .deleteFolder(folderID),
			accessibilityIdentifier: "deleteFolderModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmDelete
		) { dismissOverlay in
			DeleteFolderModalView(
				onDelete: {
					dismissOverlay()
					confirmDelete()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func sidebarUpdateFolderAppearance(_ folderID: UUID, title: String?, iconName: String?, colorTintHex: String?) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		do {
			try store.updateFolderAppearance(
				itemID: folderID,
				title: title ?? folder.title,
				iconName: iconName ?? folder.iconName,
				colorTintHex: colorTintHex
			)
			try reloadSnapshot()
			refresh()
		} catch {
			reportStoreError(error, operation: "update folder appearance")
		}
	}

	func sidebarPinItem(_ itemID: UUID, parentFolderID: UUID?, index: Int?) {
		pinItem(itemID, parentFolderID: parentFolderID, index: index)
	}

	func sidebarUnpinItem(_ itemID: UUID, index: Int?) {
		unpinItem(itemID, index: index)
	}

	func sidebarPromoteToFavorite(_ itemID: UUID, index: Int?) {
		promoteToFavorite(itemID, index: index)
	}

	func sidebarDemoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		demoteFromFavorite(itemID, toSection: section, parentFolderID: parentFolderID, index: index)
	}

	func sidebarSelectSpace(_ spaceID: UUID) {
		switchToSpace(spaceID)
	}

	func sidebarCreateSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?) {
		do {
			let resolvedProfileID: UUID
			if let newProfileName, !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				let profile = try createProfile(name: newProfileName)
				resolvedProfileID = profile.id
			} else if let profileID {
				resolvedProfileID = profileID
			} else if let fallback = state.activeProfile?.id ?? state.snapshot.profiles.first?.id {
				resolvedProfileID = fallback
			} else {
				return
			}
			let created = try createSpace(
				profileID: resolvedProfileID,
				name: name,
				iconName: iconName,
				theme: theme
			)
			switchToSpace(created.id)
		} catch {
			reportStoreError(error, operation: "create space from sidebar")
		}
	}

	func sidebarRenameSpace(_ spaceID: UUID, name: String) {
		do {
			try renameSpace(spaceID, name: name)
		} catch {
			reportStoreError(error, operation: "rename space")
		}
	}

	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?) {
		previewingTheme = nil
		do {
			try updateSpaceTheme(spaceID, theme: theme, iconName: iconName)
		} catch {
			reportStoreError(error, operation: "update space theme")
		}
	}

	func sidebarPreviewTheme(_ theme: SpaceTheme?) {
		previewingTheme = theme
		let targetTheme = theme ?? state.activeSpace?.theme ?? .default
		lastAppliedSpaceTheme = targetTheme
		layout.applyTheme(targetTheme, animated: false)
		layout.sidebar.applyTheme(targetTheme, animated: false)
		if layout.sidebar.model.isCreatingSpace {
			layout.stage.setCreateSpaceBackdrop(visible: true, theme: targetTheme)
		}
	}

	func sidebarCreatingSpaceChanged(_ isCreating: Bool) {
		let targetTheme = previewingTheme ?? state.activeSpace?.theme ?? .default
		layout.stage.setCreateSpaceBackdrop(visible: isCreating, theme: targetTheme)
	}

	func sidebarReassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) {
		do {
			try reassignSpaceProfile(spaceID, to: profileID)
		} catch {
			reportStoreError(error, operation: "reassign space profile")
		}
	}

	func sidebarCreateProfileAndAssignSpace(_ spaceID: UUID, profileName: String) {
		do {
			let created = try createProfile(name: profileName)
			try reassignSpaceProfile(spaceID, to: created.id)
		} catch {
			reportStoreError(error, operation: "create profile and assign space")
		}
	}

	func sidebarRequestCreateProfile(assigningToSpaceID spaceID: UUID) {
		presentCreateProfileModal(assigningToSpaceID: spaceID)
	}

	func presentCreateProfileModal(assigningToSpaceID spaceID: UUID? = nil) {
		prepareForOverlayFocus()
		let existingNames = state.snapshot.profiles.map(\.name)
		CreateProfileModalPresenter.present(
			in: window,
			existingProfileNames: existingNames,
			onCreate: { [weak self] createdName in
				guard let self else { return }
				if let spaceID {
					self.sidebarCreateProfileAndAssignSpace(spaceID, profileName: createdName)
				} else {
					do {
						let created = try self.createProfile(name: createdName)
						self.layout.showToast("Created Profile \"\(created.name)\"")
					} catch {
						self.reportStoreError(error, operation: "create profile")
					}
				}
			}
		)
	}

	func setActiveSpaceAppearance(_ mode: String?) {
		guard let space = state.activeSpace else { return }
		let normalized = mode?.lowercased()
		guard space.theme.appearance?.lowercased() != normalized else { return }
		var updatedTheme = space.theme
		updatedTheme.appearance = normalized
		sidebarUpdateSpaceTheme(space.id, theme: updatedTheme, iconName: nil)
	}

	func beginEditActiveSpaceTheme() {
		guard state.activeSpace != nil else { return }
		prepareForOverlayFocus()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		layout.sidebar.model.requestEditActiveSpaceTheme()
	}

	func beginRenameActiveSpace() {
		guard state.activeSpace != nil else { return }
		prepareForOverlayFocus()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		layout.sidebar.model.requestRenameActiveSpace()
	}

	func revealActiveTabInSidebar() {
		guard let activeItem = state.activeItem else { return }
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		var didMutate = false
		if activeItem.section == .pinned,
		   let spaceID = activeItem.spaceID,
		   state.snapshot.collapsedPinnedSpaceIDs.contains(spaceID) {
			var nextSet = state.snapshot.collapsedPinnedSpaceIDs
			nextSet.remove(spaceID)
			do {
				try store.setCollapsedPinnedSpaceIDs(nextSet)
				state.snapshot.collapsedPinnedSpaceIDs = nextSet
				didMutate = true
			} catch {
				reportStoreError(error, operation: "expand pinned section for reveal")
			}
		}
		var cursorParentID = activeItem.parentFolderID
		while let folderID = cursorParentID, let folder = state.item(for: folderID) {
			if folder.isCollapsed {
				do {
					try store.setFolderCollapsed(itemID: folderID, isCollapsed: false)
					state.updateItemInMemory(folderID) { $0.isCollapsed = false }
					didMutate = true
				} catch {
					reportStoreError(error, operation: "expand folder for reveal")
				}
			}
			cursorParentID = folder.parentFolderID
		}
		if didMutate {
			refresh()
		}
		layout.sidebar.model.requestRevealActiveTab()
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
		}
		guard !resettable.isEmpty else { return }
		for item in resettable {
			resetItemToAnchor(item.id)
		}
	}

	func shareActiveTab() {
		guard let url = SidebarSplitShareHelper.shareableURL(for: state.activeItem?.effectiveURL) else {
			return
		}
		if showWindow {
			SidebarSplitShareHelper.presentSharePicker(for: [url])
		}
	}

	func openAddExtensionPage() {
		openInternalSettingsURL("https://chromewebstore.google.com/", inProfileID: state.activeProfile?.id)
	}

	func openManageExtensionsPage() {
		openInternalSettingsURL("chrome://extensions", inProfileID: state.activeProfile?.id)
	}

	func openExtensionDetailsPage(extensionID: String) {
		let trimmed = extensionID.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			openManageExtensionsPage()
			return
		}
		openInternalSettingsURL("chrome://extensions/?id=\(trimmed)", inProfileID: state.activeProfile?.id)
	}

	func presentEditPinnedURLModal(for itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else {
			return
		}
		prepareForOverlayFocus()
		let initialURL = (item.anchorURL?.isEmpty == false ? item.anchorURL : item.currentURL) ?? ""
		let resolvedFavicon = state.faviconImagesByItemID[itemID]
			?? item.effectiveURL.flatMap { state.faviconStores[item.profileID]?.image(forPageURL: $0) }
		let customIconName = item.iconName
		ArcModalPresenter.present(
			in: window,
			id: .editPinnedURL(itemID),
			accessibilityIdentifier: "editPinnedURLModalOverlay",
			focusOverlayImmediately: false
		) { dismissOverlay in
			EditPinnedURLModalView(
				initialURL: initialURL,
				favicon: resolvedFavicon,
				iconName: customIconName,
				onSave: { [weak self] updatedURL in
					dismissOverlay()
					self?.setItemAnchorURL(itemID, anchorURL: updatedURL)
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func presentDeleteSpaceModal(for spaceID: UUID) {
		guard state.snapshot.spaces.count > 1,
		      let space = state.space(for: spaceID) else {
			return
		}
		prepareForOverlayFocus()
		let confirmDelete: () -> Void = { [weak self] in
			guard let self else { return }
			do {
				try self.deleteSpace(spaceID)
			} catch {
				self.reportStoreError(error, operation: "delete space")
			}
		}
		ArcModalPresenter.present(
			in: window,
			id: .deleteSpace(spaceID),
			accessibilityIdentifier: "deleteSpaceModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmDelete
		) { dismissOverlay in
			DeleteSpaceModalView(
				spaceName: space.name,
				iconName: space.iconName,
				theme: space.theme,
				onDelete: {
					dismissOverlay()
					confirmDelete()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func presentQuitConfirmationModal() {
		bringMainWindowToFrontForModal()
		if let existing = ArcModalPresenter.activeOverlay(in: window), existing.modalID == .quitConfirmation {
			window.makeFirstResponder(existing)
			return
		}
		prepareForOverlayFocus()
		let performQuit: () -> Void = { [weak self] in
			self?.performImmediateQuit()
		}
		let performQuitDontAskAgain: () -> Void = { [weak self] in
			guard let self else { return }
			self.preferences.warnBeforeQuitting = false
			self.performImmediateQuit()
		}
		ArcModalPresenter.present(
			in: window,
			id: .quitConfirmation,
			accessibilityIdentifier: "quitConfirmationModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: performQuit,
			onSecondaryAction: performQuitDontAskAgain
		) { dismissOverlay in
			QuitConfirmationModalView(
				onQuitDontAskAgain: {
					dismissOverlay()
					performQuitDontAskAgain()
				},
				onCancel: {
					dismissOverlay()
				},
				onQuit: {
					dismissOverlay()
					performQuit()
				}
			)
		}
	}

	private func performImmediateQuit() {
		_ = api.pointee.request_quit?()
	}

	func openSettingsWindow(tab: SettingsTab? = nil) {
		if let mainMenuController {
			mainMenuController.presentSettings(tab: tab, orderFront: showWindow)
			return
		}
		let controller = SettingsWindowController.shared
		if showWindow {
			controller.show(tab: tab)
		} else if let tab {
			controller.selectTab(tab, animated: false)
		}
	}

	func openInternalSettingsURL(_ urlString: String, inProfileID profileID: UUID?) {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }

		let targetSpace: SpaceRecord
		if let profileID {
			if let active = state.activeSpace, active.profileID == profileID {
				targetSpace = active
			} else if let matched = state.snapshot.spaces
				.sorted(by: { $0.sortOrder < $1.sortOrder })
				.first(where: { $0.profileID == profileID }) {
				targetSpace = matched
			} else {
				return
			}
		} else if let active = state.activeSpace ?? state.snapshot.spaces.first {
			targetSpace = active
		} else {
			return
		}

		if state.activeSpace?.id != targetSpace.id {
			switchToSpace(targetSpace.id)
		}

		let targetProfileID = targetSpace.profileID
		if state.isProfileReady(targetProfileID),
		   let profileHandle = state.profileHandles[targetProfileID] {
			var handle: ri_handle = 0
			let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
			report(status, operation: "open internal settings URL")
			if status == RI_OK, handle != 0 {
				insertTodayTab(
					handle: handle,
					profileID: targetProfileID,
					sourceItem: nil,
					url: trimmed,
					title: trimmed,
					insertAtTopByDefault: true,
					inBackground: false
				)
			}
		} else {
			state.pendingOpenURLs[targetProfileID, default: []].append(trimmed)
			openProfileIfNeeded(targetProfileID)
		}

		if showWindow {
			window.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
		}
	}

	func requestApplicationQuit() {
		if preferences.warnBeforeQuitting {
			presentQuitConfirmationModal()
			return
		}
		performImmediateQuit()
	}

	func sidebarDeleteSpace(_ spaceID: UUID) {
		presentDeleteSpaceModal(for: spaceID)
	}

	func sidebarReorderSpaces(_ orderedSpaceIDs: [UUID]) {
		do {
			try reorderSpaces(orderedSpaceIDs: orderedSpaceIDs)
		} catch {
			reportStoreError(error, operation: "reorder spaces")
		}
	}

	func sidebarClearTodayTabs() {
		_ = clearTodayTabs()
	}

	func sidebarClearTodayTabs(inSpace spaceID: UUID?) {
		_ = clearTodayTabs(in: spaceID)
	}

	func sidebarTidyTodayTabs() {
		_ = tidyTodayTabs()
	}

	func sidebarRestoreArchivedTab(_ archiveID: UUID) {
		_ = restoreArchivedTab(archiveID)
	}

	func sidebarDeleteArchive(_ archiveID: UUID) {
		deleteArchive(archiveID)
	}

	func sidebarClearArchives() {
		clearArchives()
	}

	func sidebarCancelDownload(_ id: UUID) {
		cancelDownload(id)
	}

	func sidebarPauseDownload(_ id: UUID) {
		pauseDownload(id)
	}

	func sidebarResumeDownload(_ id: UUID) {
		resumeDownload(id)
	}

	func sidebarRevealDownload(_ id: UUID) {
		revealDownloadInFinder(id)
	}

	func sidebarOpenDownload(_ id: UUID) {
		openDownloadedFile(id)
	}

	func sidebarRemoveDownload(_ id: UUID) {
		removeDownload(id)
	}

	func sidebarClearCompletedDownloads() {
		clearCompletedDownloads()
	}

	func sidebarDismissStackDownload(_ id: UUID) {
		dismissDownloadFromStack(id)
	}

	func sidebarCopyCleanURL() {
		copyCleanURLForActiveTab()
	}

	func sidebarRefreshSiteControls() {
		refreshActiveSitePermissions()
	}

	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		setSitePermission(origin: origin, permissionType: permissionType, decision: decision)
	}

	func sidebarResetSitePermission(origin: String, permissionType: Int32) {
		resetSitePermission(origin: origin, permissionType: permissionType)
	}

	func sidebarClearSiteData(origin: String) {
		clearSiteData(origin: origin)
	}

	func sidebarOpenHistoryURL(_ url: String) {
		openHistoryURL(url)
	}

	func sidebarDeleteHistoryEntry(_ id: UUID) {
		deleteHistoryEntry(id)
	}

	func sidebarClearHistory() {
		clearHistory()
	}

	func sidebarZoomIn() {
		zoomInActiveTab()
	}

	func sidebarZoomOut() {
		zoomOutActiveTab()
	}

	func sidebarResetZoom() {
		resetZoomActiveTab()
	}

	func sidebarFind() {
		openFindBar()
	}

	func sidebarPrint() {
		printActiveTab()
	}

	func sidebarToggleDevTools() {
		toggleDevToolsForActiveTab()
	}

	func sidebarToggleDeveloperMode() {
		toggleDeveloperModeForActiveTab()
	}

	func sidebarPerformDevToolsAction(_ action: SDKDevToolsAction) {
		performDevToolsActionForActiveTab(action)
	}

	func sidebarCapturePage(_ mode: SDKCaptureMode, clipRect: CGRect?) {
		if let onCapturePage {
			onCapturePage(mode, clipRect)
			return
		}
		_ = captureActiveTabPage(mode, clipRect: clipRect)
	}

	func sidebarStartCapturePortion() {
		startCapturePortion()
	}

	func sidebarShowCertificatePanel() {
		showCertificatePanelForActiveTab()
	}

	func sidebarNavigationStack() -> SDKNavigationStack {
		activeTabNavigationStack()
	}

	func sidebarGoToNavigationIndex(_ index: Int) {
		goToNavigationIndexInActiveTab(index)
	}

	func sidebarEmptyCacheAndHardReload() {
		emptyCacheAndHardReloadActiveTab()
	}

	func sidebarCachedFavicon(forURL url: String) -> NSImage? {
		cachedFavicon(forURL: url)
	}

	func sidebarRequestFavicon(forURL url: String, completion: @escaping (NSImage?) -> Void) {
		guard let favStore = state.activeFaviconStore else {
			completion(nil)
			return
		}
		favStore.requestImage(forPageURL: url, allowOriginFallback: true, completion: completion)
	}

	func sidebarOpenInlineURLBar() {
		guard let activeSpace = state.activeSpace else { return }
		prepareForOverlayFocus()
		if !layout.commandBar.isHidden {
			layout.commandBar.isHidden = true
			layout.commandBar.model.reset()
		}
		if !state.isActiveProfileReady {
			openProfileIfNeeded(activeSpace.profileID)
		}
		activeOmnibarSurface = .inlineURLBar
		let rawURL = state.activeItem?.effectiveURL ?? ""
		let url = SidebarHeaderView.isBlankOrEmptyURL(rawURL) ? "" : rawURL
		let cached = url.isEmpty ? nil : state.activeFaviconStore?.image(forPageURL: url)
		let itemFavicon = url.isEmpty ? nil : state.activeItem.flatMap { state.faviconImagesByItemID[$0.id] }
		let anchorRect = layout.sidebar.urlBarAnchorFrameInSuperview
		layout.inlineURLBar.show(
			value: url,
			favicon: cached ?? itemFavicon,
			theme: activeSpace.theme,
			anchorRect: anchorRect,
			newTab: false
		)
		refresh()
	}

	func sidebarRemovePinnedItem(_ itemID: UUID) {
		removePinnedItem(itemID)
	}

	func sidebarRemoveFavoriteItem(_ itemID: UUID) {
		removeFavoriteItem(itemID)
	}

	func sidebarCopyItemLink(_ itemID: UUID) {
		copyItemLink(itemID)
	}

	func sidebarCopyItemLinkAsMarkdown(_ itemID: UUID) {
		copyItemLinkAsMarkdown(itemID)
	}

	func sidebarCopyFolderLinks(_ folderID: UUID) {
		copyFolderLinks(folderID)
	}

	func sidebarRefreshLibraryData() {
		try? reloadSnapshot(refreshing: .all)
		refresh()
		if layout.sidebar.model.selectedLibraryTab == .history {
			historyViewModel.reload()
		}
	}

	func sidebarUpdateItemIcon(_ itemID: UUID, iconName: String?) {
		updateItemIcon(itemID, iconName: iconName)
	}

	func sidebarSetAnchorURL(_ itemID: UUID, anchorURL: String) {
		setItemAnchorURL(itemID, anchorURL: anchorURL)
	}

	func sidebarRequestEditPinnedURL(_ itemID: UUID) {
		presentEditPinnedURLModal(for: itemID)
	}

	func sidebarDuplicateItem(_ itemID: UUID) {
		_ = duplicateItem(itemID)
	}

	func sidebarOpenInSplitView(_ itemID: UUID) {
		openItemInSplitView(itemID)
	}

	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {
		moveItemToSpace(itemID, spaceID: spaceID, section: section, parentFolderID: parentFolderID)
	}

	func sidebarMoveFavorite(_ itemID: UUID, toProfile profileID: UUID) {
		moveFavorite(itemID, toProfile: profileID)
	}

	func sidebarTurnFolderIntoSpace(_ folderID: UUID) {
		_ = turnFolderIntoSpace(folderID)
	}

	func sidebarExportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID) {
		_ = exportSpaceIntoFolder(sourceSpaceID, targetSpaceID: targetSpaceID)
	}

	func sidebarCreateFolderReturningID(title: String, spaceID: UUID?, parentFolderID: UUID?) -> UUID? {
		do {
			if let parentFolderID,
			   let parent = state.item(for: parentFolderID),
			   parent.kind == .folder,
			   parent.isCollapsed {
				try store.setFolderCollapsed(itemID: parentFolderID, isCollapsed: false)
				state.updateItemInMemory(parentFolderID) { $0.isCollapsed = false }
			}
			let created = try createFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
			return created.id
		} catch {
			reportStoreError(error, operation: "create nested folder")
			return nil
		}
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID) {
		addItemToSplit(itemID, with: targetItemID, atSlotIndex: nil)
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
		addItemToSplit(itemID, with: targetItemID, atSlotIndex: slotIndex)
	}

	func sidebarRemoveFromSplit(_ itemID: UUID) {
		removeItemFromSplit(itemID)
	}

	func sidebarUnsplitGroup(_ groupID: UUID) {
		unsplitGroup(groupID)
	}

	func sidebarToggleSplitOrientation(_ groupID: UUID) {
		toggleSplitOrientation(groupID: groupID)
	}

	func sidebarArchiveTabsBelow(_ itemID: UUID) {
		_ = archiveTabsBelow(itemID)
	}

	func sidebarRestoreWebFocus() {
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
	}

	func closePaneFromStage(_ itemID: UUID) {
		guard let item = state.item(for: itemID) else { return }
		if item.section == .today {
			closeItem(itemID)
		} else {
			removeItemFromSplit(itemID)
		}
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		_ = api.pointee.request_quit?()
		return false
	}
}
