import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Profile & Space Management

	@discardableResult
	func createProfile(name: String, engineKey: String? = nil) throws -> ProfileRecord {
		let record = try workspaceController.createProfile(
			name: name,
			engineKey: engineKey,
			originatingWindowID: primaryWindowID
		)
		refresh()
		return record
	}

	func renameProfile(_ profileID: UUID, name: String) throws {
		try workspaceController.renameProfile(
			profileID,
			name: name,
			originatingWindowID: primaryWindowID
		)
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
			let opaqueProfile = EngineProfileHandle(rawValue: profileHandle)
			if extensionPopupController.isPresented,
			   extensionPopupController.activeProfileHandle == opaqueProfile || state.activeProfile?.id == profileID {
				dismissExtensionPopupIfPresented()
			}
			extensionsController.cancelPrompts(forProfileHandle: opaqueProfile)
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
		let created = try workspaceController.createSpace(
			profileID: profileID,
			name: name,
			iconName: iconName,
			theme: theme,
			originatingWindowID: primaryWindowID
		)
		refresh()
		return created
	}

	func switchToSpace(_ spaceID: UUID) {
		cancelTabSwitcher()
		previewingTheme = nil
		layout.sidebar.model.previewedTheme = nil
		layout.sidebar.model.isCreatingSpace = false
		guard state.space(for: spaceID) != nil else { return }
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
		if let prevAttached = state.activeAttachedHandle {
			cancelBackgroundThumbnailCapture(forTab: prevAttached)
		}
		cancelContextMenu()
		dismissExtensionPopupIfPresented()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}

		let previousVisibleItemIDs: Set<UUID> = {
			let splitIDs = state.activeSplitMembers.map(\.id)
			if !splitIDs.isEmpty { return Set(splitIDs) }
			if let activeID = state.activeItem?.id { return [activeID] }
			return []
		}()

		guard let outcome = workspaceController.switchActiveSpace(spaceID, originatingWindowID: primaryWindowID),
		      outcome.didChange else {
			refresh()
			return
		}
		let nextVisibleItemIDs: Set<UUID> = {
			let splitIDs = state.activeSplitMembers.map(\.id)
			if !splitIDs.isEmpty { return Set(splitIDs) }
			if let activeID = state.activeItem?.id { return [activeID] }
			return []
		}()
		triggerAutoPictureInPictureForDepartingTabs(
			departingItemIDs: previousVisibleItemIDs.subtracting(nextVisibleItemIDs)
		)
		if let activeInNextSpace = outcome.nextSpace.activeItemID {
			tabMRUHistory.recordActivation(activeInNextSpace, in: spaceID)
		}
		openProfileIfNeeded(outcome.nextSpace.profileID)
		if outcome.previousProfileID != outcome.nextSpace.profileID, state.isProfileReady(outcome.nextSpace.profileID) {
			hydrateDormantFavicons(for: outcome.nextSpace.profileID)
		}
		syncWindowHostActiveState()
		reconcileStage()
		syncExtensionsForActiveContext(forceRefresh: true)
		refresh()
	}

	func renameSpace(_ spaceID: UUID, name: String) throws {
		guard try workspaceController.renameSpace(spaceID, name: name, originatingWindowID: primaryWindowID) else {
			return
		}
		refresh()
	}

	func updateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String? = nil) throws {
		guard try workspaceController.updateSpaceTheme(
			spaceID,
			theme: theme,
			iconName: iconName,
			originatingWindowID: primaryWindowID
		) else { return }
		if state.activeSpace?.id == spaceID {
			previewingTheme = nil
			let committedTheme = state.activeSpace?.theme ?? theme
			if lastAppliedSpaceTheme != committedTheme {
				lastAppliedSpaceTheme = committedTheme
				layout.applyTheme(committedTheme, animated: false)
				layout.sidebar.applyTheme(committedTheme, animated: false)
			}
			syncStagePanesOnly()
		}
		refresh()
	}

	func reassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) throws {
		guard let result = try workspaceController.reassignSpaceProfile(
			spaceID,
			to: profileID,
			originatingWindowID: primaryWindowID
		) else { return }

		for item in result.spaceItems {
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
			state.profileRuntime.mutateSession(result.oldProfileID) { $0.pendingActivationItemID = nil }
			if let updated = state.space(for: spaceID) {
				activateSpaceContext(updated)
			}
			syncExtensionsForActiveContext(forceRefresh: true)
		}
		refresh()
	}

	func reorderSpaces(orderedSpaceIDs: [UUID]) throws {
		guard try workspaceController.reorderSpaces(
			orderedSpaceIDs: orderedSpaceIDs,
			originatingWindowID: primaryWindowID
		) else { return }
		refresh()
	}

	func deleteSpace(_ spaceID: UUID) throws {
		guard state.space(for: spaceID) != nil else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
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

		let deletion = try workspaceController.deleteSpace(spaceID, originatingWindowID: primaryWindowID)
		for item in deletion.itemsBeforeDelete {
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
		let newSpace: SpaceRecord?
		do {
			newSpace = try workspaceController.turnFolderIntoSpace(folderID, originatingWindowID: primaryWindowID)
		} catch {
			reportStoreError(error, operation: "turn folder into space")
			return nil
		}
		guard let newSpace else { return nil }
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
		guard let sourceSpace = state.space(for: sourceSpaceID),
		      let targetSpace = state.space(for: targetSpaceID) else {
			return nil
		}
		let rootFolder: SidebarItemRecord?
		do {
			rootFolder = try workspaceController.exportSpaceIntoFolder(
				sourceSpaceID,
				targetSpaceID: targetSpaceID,
				originatingWindowID: primaryWindowID
			)
		} catch {
			reportStoreError(error, operation: "export space into folder")
			return nil
		}
		guard let rootFolder else { return nil }
		layout.showToast("Exported \"\(sourceSpace.name)\" into \(targetSpace.name)")
		refresh()
		return rootFolder
	}
}
