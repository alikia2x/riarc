import AppKit
import Foundation

extension BrowserSessionCoordinator: ImportHostAdapter {
	var existingProfiles: [ProfileRecord] { state.snapshot.profiles }
	var existingSpaces: [SpaceRecord] { state.snapshot.spaces }
	var existingItems: [SidebarItemRecord] { state.snapshot.items }
	var existingSplitGroups: [SplitGroupRecord] { state.snapshot.splitGroups }

	func loadExistingProvenance(sourceBrowser: String) throws -> [ImportProvenanceRecord] {
		try store.loadImportProvenance(sourceBrowser: sourceBrowser)
	}

	/// Persists an `ImportBundle` into SQLite and reloads the workspace snapshot
	/// while preserving Universal Undo history and keeping all newly imported tabs dormant.
	func applyImportedWorkspaceBundle(
		_ bundle: ImportBundle,
		activateSpaceID: UUID?
	) throws {
		let previousActiveSpaceID = state.activeSpace?.id
		try store.applyImportBundle(bundle, setActiveSpaceID: activateSpaceID)
		try reloadSnapshot(refreshing: .all)

		if let activateSpaceID,
		   let targetSpace = state.space(for: activateSpaceID) {
			if previousActiveSpaceID != activateSpaceID {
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

		refreshArchivesStream()
		refreshDownloadsStream()
		refresh()
	}

	/// Opens a Chromium profile asynchronously in the background without switching
	/// the active Space/window or loading any tabs. Returns `(handle, openedForImport)`.
	func acquireBackgroundProfile(
		_ profileID: UUID,
		cancellation: ImportCancellationToken
	) async -> (handle: ri_handle, openedForImport: Bool)? {
		if cancellation.isCancelled { return nil }

		if state.isProfileReady(profileID), let handle = state.profileRuntime.handle(forProfileID: profileID) {
			return (handle: handle, openedForImport: false)
		}

		guard state.snapshot.profiles.contains(where: { $0.id == profileID }) else {
			return nil
		}

		let alreadyOpening = state.profileRuntime.isOpening(profileID)
		let openedForImport = !alreadyOpening
		if openedForImport {
			backgroundImportOpenedProfileIDs.insert(profileID)
			openProfileIfNeeded(profileID)
		}

		guard let pendingHandle = state.profileRuntime.handle(forProfileID: profileID), pendingHandle != 0 else {
			backgroundImportOpenedProfileIDs.remove(profileID)
			return nil
		}

		if state.isProfileReady(profileID) {
			return (handle: pendingHandle, openedForImport: openedForImport)
		}

		let readyHandle: ri_handle? = await withCheckedContinuation { continuation in
			backgroundImportProfileWaiters[profileID, default: []].append { handle in
				continuation.resume(returning: handle)
			}
		}

		guard let readyHandle, readyHandle != 0, !cancellation.isCancelled else {
			if openedForImport {
				releaseBackgroundProfile(profileID)
			}
			return nil
		}
		return (handle: readyHandle, openedForImport: openedForImport)
	}

	/// Closes a Chromium profile handle that was opened strictly for background
	/// import if it is not currently active in any window and has no live tabs.
	func releaseBackgroundProfile(_ profileID: UUID) {
		guard backgroundImportOpenedProfileIDs.remove(profileID) != nil else { return }

		// Never close a profile that became active in the window or owns live tabs.
		if state.activeSpace?.profileID == profileID { return }
		if state.tabRuntime.allRuntimes.contains(where: { $0.profileID == profileID }) { return }

		guard let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else { return }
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
		extensionsController.cancelPrompts(forProfileHandle: EngineProfileHandle(rawValue: profileHandle))
		extensionsController.removeProfileCache(profileID)
		_ = api.pointee.profile_close?(profileHandle)
		_ = state.profileRuntime.removeProfile(profileID)
	}

	func resolveBackgroundImportWaiters(for profileID: UUID, handle: ri_handle?) {
		guard let waiters = backgroundImportProfileWaiters.removeValue(forKey: profileID) else { return }
		for waiter in waiters {
			waiter(handle)
		}
	}
}
