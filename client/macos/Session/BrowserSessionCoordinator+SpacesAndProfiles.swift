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
		guard let profileToDelete = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			throw WorkspaceStoreError.notFound("profile \(profileID.uuidString)")
		}
		guard state.snapshot.profiles.count > 1 else {
			throw WorkspaceStoreError.invalidInput("Cannot delete the last remaining profile.")
		}

		let engineKeyToDelete = profileToDelete.engineKey
		let previousActiveSpaceID = state.activeSpace?.id

		if isAnyOmnibarOpen {
			commandBarDismiss()
		} else {
			clearCommandBarState()
		}
		if state.activePeek?.profileID == profileID {
			dismissPeek(restoreFocus: false)
		}

		// Validate engine profile_close BEFORE mutating persistence or deleting on-disk data.
		if let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
			if extensionPopupController.isPresented,
			   extensionPopupController.activeProfileHandle == profileHandle || state.activeProfile?.id == profileID {
				dismissExtensionPopupIfPresented()
			}
			extensionsController.cancelPrompts(forProfileHandle: profileHandle)
			closeStandalonePopupWindows(forProfile: profileID)

			let profileTabIDs = state.tabRuntime.allRuntimes
				.filter { $0.profileID == profileID }
				.map(\.itemID)
			for itemID in profileTabIDs {
				closeLiveHandleOnly(for: itemID)
			}
			appCore.prepareForProfileClose(
				profileID: profileID,
				profileHandle: profileHandle,
				onEvictWarmPool: { [weak self] _, evictedProfileID in
					self?.evictWarmPooledHandles(forProfile: evictedProfileID)
				}
			)
			state.profileRuntime.mutateSession(profileID) { $0.windowHandle = nil }
			state.profileRuntime.faviconStore(forProfileID: profileID)?.close()
			state.profileRuntime.mutateSession(profileID) { $0.faviconStore = nil }
			if let omnibar = state.profileRuntime.omnibarHandle(forProfileID: profileID) {
				_ = api.pointee.omnibar_close?(omnibar)
				state.profileRuntime.mutateSession(profileID) { $0.omnibarHandle = nil }
			}
			historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != profileID }
			if let historySession = state.profileRuntime.historyHandle(forProfileID: profileID) {
				_ = api.pointee.history_close?(historySession)
				state.profileRuntime.mutateSession(profileID) { $0.historyHandle = nil }
			}

			let closeStatus = api.pointee.profile_close?(profileHandle) ?? RI_OK
			if closeStatus != RI_OK && closeStatus != RI_INVALID_HANDLE && closeStatus != RI_UNSUPPORTED {
				report(closeStatus, operation: "close profile")
				if state.isProfileReady(profileID) {
					attachReadyProfileSubsystems(profileID: profileID, profileHandle: profileHandle)
				}
				reconcileStage()
				syncExtensionsForActiveContext(forceRefresh: state.isProfileReady(profileID))
				refresh()
				throw WorkspaceStoreError.invalidInput(
					"Failed to close profile runtime session (\(closeStatus.rawValue))."
				)
			}
		} else {
			if extensionPopupController.isPresented && state.activeProfile?.id == profileID {
				dismissExtensionPopupIfPresented()
			}
			closeStandalonePopupWindows(forProfile: profileID)
		}

		extensionsController.removeProfileCache(profileID)
		lastSyncedSearchEngineByProfileID.removeValue(forKey: profileID)
		inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)

		_ = state.profileRuntime.removeProfile(profileID)
		for item in state.items(inProfile: profileID) {
			state.tabRuntime.exemptionsByItemID.removeValue(forKey: item.id)
			state.tabRuntime.pendingScrollRestoreByItemID.removeValue(forKey: item.id)
			tabMRUHistory.remove(item.id)
			tabPreviewCache.remove(item.id)
		}
		for space in state.snapshot.spaces where space.profileID == profileID {
			tabMRUHistory.removeSpace(space.id)
		}
		cancelTabSwitcher()
		state.streams.removeProfile(profileID)
		if state.streams.pendingThrottledDownloads.isEmpty {
			downloadFlushTimer?.invalidate()
			downloadFlushTimer = nil
		}

		try store.deleteProfile(id: profileID)
		if !engineKeyToDelete.isEmpty, sdkBridge.hasProfileDeleteDataAPI {
			let deleteStatus = sdkBridge.deleteProfileData(profileKey: engineKeyToDelete)
			if deleteStatus != RI_UNSUPPORTED {
				report(deleteStatus, operation: "delete profile data directory")
			}
		}

		// Irreversible operation: prune any undo patches referencing the deleted profile
		// and clear the redo stack.
		undoStack.pruneForDeletedProfile(profileID)

		try reloadSnapshot(refreshing: .all)
		if state.activeSpace?.id != previousActiveSpaceID, let nextSpace = state.activeSpace {
			activateSpaceContext(nextSpace)
		} else {
			reconcileStage()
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
		try performUndoableMutation(actionName: "Create Space") {
			try store.createSpace(record)
		}
		refresh()
		return state.space(for: record.id) ?? record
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
		if let editor = window.firstResponder as? NSTextView,
		   let field = (editor.delegate as AnyObject?) as? NSTextField,
		   (field is SidebarInlineRenameTextField.InlineRenameNSTextField || field is OmnibarNSTextField),
		   field.isDescendant(of: layout.sidebar) {
			window.makeFirstResponder(nil)
		}
		let previousProfileID = state.activeSpace?.profileID
		if let prevAttached = state.activeAttachedHandle {
			cancelBackgroundThumbnailCapture(forTab: prevAttached)
		}
		cancelContextMenu()
		dismissExtensionPopupIfPresented()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}

		// Model-first update, then declarative stage reconciliation so split pane
		// themes, window host focus, and attached handles stay synchronized.
		state.setActiveSpaceIDInMemory(spaceID)
		scheduleActivationPersistence(activeSpaceID: spaceID)
		if let activeInNextSpace = state.space(for: spaceID)?.activeItemID {
			tabMRUHistory.recordActivation(activeInNextSpace, in: spaceID)
		}

		openProfileIfNeeded(nextSpace.profileID)
		if previousProfileID != nextSpace.profileID, state.isProfileReady(nextSpace.profileID) {
			hydrateDormantFavicons(for: nextSpace.profileID)
		}
		syncWindowHostActiveState()
		reconcileStage()
		syncExtensionsForActiveContext(forceRefresh: true)
		refresh()
	}

	func renameSpace(_ spaceID: UUID, name: String) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		guard space.name != trimmed else { return }
		space.name = trimmed
		try performUndoableMutation(actionName: "Rename Space") {
			try store.updateSpace(space)
		}
		refresh()
	}

	func updateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String? = nil) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let resolvedIcon = iconName ?? space.iconName
		guard space.theme != theme || space.iconName != resolvedIcon else { return }
		space.theme = theme
		space.iconName = resolvedIcon
		try performUndoableMutation(actionName: "Change Space Theme") {
			try store.updateSpace(space)
		}
		if state.activeSpace?.id == spaceID {
			syncStagePanesOnly()
		}
		refresh()
	}

	func reassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldProfileID = space.profileID
		guard oldProfileID != profileID else { return }
		let spaceItems = state.items(inSpace: spaceID)
		space.activeItemID = nil
		space.profileID = profileID

		try performUndoableMutation(actionName: "Change Space Profile") {
			try store.updateSpace(space)
		}

		for item in spaceItems {
			closeLiveHandleOnly(for: item.id)
			state.profileRuntime.clearPendingActivationItem(item.id)
			state.tabRuntime.exemptionsByItemID.removeValue(forKey: item.id)
			tabMRUHistory.remove(item.id)
			tabPreviewCache.remove(item.id)
		}
		if state.isProfileReady(profileID) {
			hydrateDormantFavicons(for: profileID)
		}
		if state.activeSpace?.id == spaceID {
			if state.activePeek != nil {
				dismissPeek(restoreFocus: false)
			}
			cancelContextMenu()
			dismissExtensionPopupIfPresented()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			state.profileRuntime.mutateSession(oldProfileID) { $0.pendingActivationItemID = nil }
			if let updated = state.space(for: spaceID) {
				activateSpaceContext(updated)
			}
			syncExtensionsForActiveContext(forceRefresh: true)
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
		try performUndoableMutation(actionName: "Reorder Spaces") {
			try store.reorderSpaces(profileID: nil, orderedSpaceIDs: sanitized)
		}
		refresh()
	}

	func deleteSpace(_ spaceID: UUID) throws {
		guard state.space(for: spaceID) != nil else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let itemsBeforeDelete = state.items(inSpace: spaceID)
		let wasActiveSpace = state.activeSpace?.id == spaceID
		if wasActiveSpace {
			if state.activePeek != nil {
				dismissPeek(restoreFocus: false)
			}
			cancelContextMenu()
			dismissExtensionPopupIfPresented()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
		}
		cancelTabSwitcher()

		let preExistingSpaceArchives = try store.loadArchives(spaceID: spaceID)
		_ = try performUndoableMutation(
			actionName: "Delete Space",
			touchesArchives: true,
			beforeArchives: preExistingSpaceArchives
		) {
			let archivedRecords = try store.deleteSpace(id: spaceID, archivedAt: now())
			let detachedPreExisting = preExistingSpaceArchives.map { record -> ArchiveRecord in
				var copy = record
				copy.spaceID = nil
				return copy
			}
			return (archivedRecords, detachedPreExisting + archivedRecords)
		}

		for item in itemsBeforeDelete {
			closeLiveHandleOnly(for: item.id)
			state.profileRuntime.clearPendingActivationItem(item.id)
			state.tabRuntime.exemptionsByItemID.removeValue(forKey: item.id)
			state.streams.clearDownloadTabAssociations(forItemIDs: [item.id])
			tabMRUHistory.remove(item.id)
			tabPreviewCache.remove(item.id)
		}
		tabMRUHistory.removeSpace(spaceID)

		if wasActiveSpace {
			if let nextSpace = state.activeSpace {
				activateSpaceContext(nextSpace)
			} else {
				reconcileStage()
			}
			syncExtensionsForActiveContext(forceRefresh: true)
		}
		layout.showToast("Space deleted! Use \u{2318}Z to undo.", keycapToken: "\u{2318}Z")
		refresh()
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
		let committed = performUndoableMutation(actionTitle: "Turn Folder into Space", operation: "turn folder into space") {
			try store.turnFolderIntoSpaceTransaction(
				folderID: folder.id,
				newSpace: newSpace,
				directChildIDs: directChildren.map(\.id)
			)
			try store.setActiveSpace(id: newSpace.id)
		}
		guard committed else { return nil }
		previewingTheme = nil
		layout.sidebar.model.previewedTheme = nil
		layout.sidebar.model.isCreatingSpace = false
		if state.activePeek != nil && preferences.dismissPeekOnSpaceSwitch {
			dismissPeek(restoreFocus: false)
		}
		cancelContextMenu()
		dismissExtensionPopupIfPresented()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if let createdSpace = state.space(for: newSpace.id) {
			activateSpaceContext(createdSpace)
		} else {
			reconcileStage()
		}
		refresh()
		return state.space(for: newSpace.id) ?? newSpace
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

		let committed = performUndoableMutation(actionTitle: "Export Space to Folder", operation: "export space into folder") {
			try store.insertSubtreeTransaction(root: rootFolder, descendants: descendants)
		}
		guard committed else { return nil }
		layout.showToast("Exported \"\(sourceSpace.name)\" into \(targetSpace.name)")
		refresh()
		return state.item(for: rootFolder.id) ?? rootFolder
	}
}
