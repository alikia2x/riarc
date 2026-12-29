import Foundation

extension WorkspaceController {
	// MARK: - Archive, Tidy, Schedule & Multi-Window Universal Undo

	/// Result passed back to runtime/window layers after a `WorkspaceUndoPatch`
	/// has been committed to SQLite and reloaded into `state.snapshot`.
	struct PatchApplicationResult {
		let patch: WorkspaceUndoPatch
		let source: WorkspacePatchSlice
		let target: WorkspacePatchSlice
		let isRedo: Bool
		let previousSnapshot: WorkspaceSnapshot
		let previousSpaceID: UUID?
		let previousProfileID: UUID?
		let delta: WorkspaceDelta

		func shouldRestoreSelection(in windowID: WindowID) -> Bool {
			patch.shouldRestoreSelection(in: windowID)
		}

		func restoredSelection(
			for windowID: WindowID
		) -> (activeSpaceID: UUID?, hasActiveSpaceChange: Bool, activeItemBySpaceID: [UUID: UUID?])? {
			patch.restoredSelection(for: windowID, isRedo: isRedo)
		}
	}

	/// Independent per-window selection state reconciled against an applied
	/// `WorkspaceUndoPatch` so sibling windows preserve their active Space/tab
	/// unless their currently selected Space or item was deleted.
	struct WindowSelectionSnapshot: Equatable, Sendable {
		var activeSpaceID: UUID?
		var activeItemID: UUID?
	}

	func reconcileWindowSelection(
		_ selection: WindowSelectionSnapshot,
		for windowID: WindowID,
		after result: PatchApplicationResult
	) -> WindowSelectionSnapshot {
		if let restored = result.restoredSelection(for: windowID) {
			let resolvedSpaceID: UUID?
			if restored.hasActiveSpaceChange {
				resolvedSpaceID = restored.activeSpaceID ?? state.activeSpace?.id
			} else {
				resolvedSpaceID = selection.activeSpaceID ?? state.activeSpace?.id
			}
			let resolvedItemID: UUID?
			if let resolvedSpaceID,
			   let restoredItem = restored.activeItemBySpaceID[resolvedSpaceID] {
				resolvedItemID = restoredItem
			} else if let resolvedSpaceID,
			          let space = state.space(for: resolvedSpaceID) {
				resolvedItemID = space.activeItemID
			} else {
				resolvedItemID = selection.activeItemID
			}
			return WindowSelectionSnapshot(activeSpaceID: resolvedSpaceID, activeItemID: resolvedItemID)
		}

		// Sibling window: keep its own active space & item if still present in snapshot.
		let survivingSpaceID: UUID?
		if let currentSpaceID = selection.activeSpaceID, state.space(for: currentSpaceID) != nil {
			survivingSpaceID = currentSpaceID
		} else {
			survivingSpaceID = state.activeSpace?.id
		}
		let survivingItemID: UUID?
		if let currentItemID = selection.activeItemID,
		   let item = state.item(for: currentItemID),
		   item.kind == .tab,
		   let survivingSpaceID,
		   let survivingSpace = state.space(for: survivingSpaceID),
		   item.profileID == survivingSpace.profileID,
		   item.section == .favorite || item.spaceID == survivingSpaceID {
			survivingItemID = currentItemID
		} else if let survivingSpaceID {
			survivingItemID = state.space(for: survivingSpaceID)?.activeItemID
		} else {
			survivingItemID = nil
		}
		return WindowSelectionSnapshot(activeSpaceID: survivingSpaceID, activeItemID: survivingItemID)
	}

	@discardableResult
	func undo(
		onApplied: ((PatchApplicationResult) -> Void)? = nil
	) -> Bool {
		undoStack.undo { patch in
			applyUndoPatch(
				patch,
				from: patch.after,
				to: patch.before,
				isRedo: false,
				operation: "undo \(patch.actionName)",
				onApplied: onApplied
			)
		}
	}

	@discardableResult
	func redo(
		onApplied: ((PatchApplicationResult) -> Void)? = nil
	) -> Bool {
		undoStack.redo { patch in
			applyUndoPatch(
				patch,
				from: patch.before,
				to: patch.after,
				isRedo: true,
				operation: "redo \(patch.actionName)",
				onApplied: onApplied
			)
		}
	}

	private func applyUndoPatch(
		_ patch: WorkspaceUndoPatch,
		from source: WorkspacePatchSlice,
		to target: WorkspacePatchSlice,
		isRedo: Bool,
		operation: String,
		onApplied: ((PatchApplicationResult) -> Void)?
	) -> Bool {
		let previousSnapshot = state.snapshot
		let previousSpaceID = state.activeSpace?.id
		let previousProfileID = state.activeSpace?.profileID
		let touchesArchives = !source.archives.isEmpty || !target.archives.isEmpty

		do {
			try store.applyWorkspacePatch(
				from: source,
				to: target,
				forceResetBrowsingItemIDs: isRedo ? patch.unloadedItemIDs : []
			)
			try reloadSnapshot(refreshing: touchesArchives ? [.archives] : [])
		} catch {
			reportStoreError(error, operation: operation)
			return false
		}

		let delta = WorkspaceDelta.diff(
			kind: isRedo ? .redoApplied(actionName: patch.actionName) : .undoApplied(actionName: patch.actionName),
			before: previousSnapshot,
			after: state.snapshot,
			originatingWindowID: patch.originatingWindowID,
			touchedArchives: touchesArchives,
			actionName: patch.actionName
		)
		let result = PatchApplicationResult(
			patch: patch,
			source: source,
			target: target,
			isRedo: isRedo,
			previousSnapshot: previousSnapshot,
			previousSpaceID: previousSpaceID,
			previousProfileID: previousProfileID,
			delta: delta
		)
		emitDelta(delta)
		onApplied?(result)
		return true
	}

	// MARK: - Schedules, Tidy & Archives

	func setAutoArchiveSchedule(
		_ schedule: AutoArchiveSchedule,
		originatingWindowID: WindowID? = nil
	) throws {
		try store.setAutoArchiveSchedule(schedule)
		state.snapshot.autoArchiveSchedule = schedule
		emitDelta(
			WorkspaceDelta(
				kind: .scheduleChanged,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: [],
				changedItemIDs: [],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
	}

	func setTabSleepSchedule(
		_ schedule: TabSleepSchedule,
		originatingWindowID: WindowID? = nil
	) throws {
		try store.setTabSleepSchedule(schedule)
		state.snapshot.tabSleepSchedule = schedule
		emitDelta(
			WorkspaceDelta(
				kind: .scheduleChanged,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: [],
				changedItemIDs: [],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
	}

	@discardableResult
	func tidyTodayTabs(
		in spaceID: UUID? = nil,
		originatingWindowID: WindowID? = nil
	) throws -> TidyTabsResult? {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else { return nil }
		let groups = TidyTabsOrganizer.organize(items: state.snapshot.items, spaceID: targetSpaceID)
		return try performUndoableMutation(
			actionName: "Tidy Tabs",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.tidyTodayTabs(spaceID: targetSpaceID, groups: groups)
		}
	}

	@discardableResult
	func restoreArchivedTab(
		_ archiveID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> SidebarItemRecord? {
		guard let beforeArchive = try store.fetchArchive(id: archiveID) else {
			return nil
		}
		let restored = try performUndoableMutation(
			actionName: "Reopen Tab",
			originatingWindowID: originatingWindowID,
			touchesArchives: true,
			beforeArchives: [beforeArchive],
			deltaKind: .archiveMutated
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
		return state.item(for: restored.id) ?? restored
	}

	@discardableResult
	func deleteArchive(
		_ archiveID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let existing = try store.fetchArchive(id: archiveID) else { return false }
		_ = try performUndoableMutation(
			actionName: "Delete Archive",
			originatingWindowID: originatingWindowID,
			touchesArchives: true,
			beforeArchives: [existing],
			deltaKind: .archiveMutated
		) {
			try store.deleteArchive(archiveID: archiveID)
			return ((), [])
		}
		return true
	}

	@discardableResult
	func clearArchives(
		profileID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		let beforeArchives = try store.loadAllArchives(profileID: profileID)
		guard !beforeArchives.isEmpty else { return false }
		_ = try performUndoableMutation(
			actionName: "Clear Archives",
			originatingWindowID: originatingWindowID,
			touchesArchives: true,
			beforeArchives: beforeArchives,
			deltaKind: .archiveMutated
		) {
			try store.clearArchives(profileID: profileID)
			return ((), [])
		}
		return true
	}

	func searchArchives(profileID: UUID, query: String, limit: Int = 20) throws -> [ArchiveRecord] {
		try store.searchArchives(profileID: profileID, query: query, limit: limit)
	}

	@discardableResult
	func archiveTodayItems(
		in spaceID: UUID,
		itemIDs: [UUID],
		reason: ArchiveReason,
		archivedAt: Date,
		archiveIDsByItemID: [UUID: UUID] = [:],
		updateActiveItem: Bool,
		nextActiveItemID: UUID?,
		recordUndo: Bool,
		actionName: String,
		originatingWindowID: WindowID? = nil
	) throws -> [ArchiveRecord] {
		try performUndoableMutation(
			actionName: actionName,
			originatingWindowID: originatingWindowID,
			touchesArchives: true,
			recordUndo: recordUndo,
			deltaKind: .archiveMutated
		) {
			let records = try store.archiveTodayItems(
				spaceID: spaceID,
				itemIDs: itemIDs,
				reason: reason,
				archivedAt: archivedAt,
				archiveIDsByItemID: archiveIDsByItemID
			)
			if updateActiveItem {
				try store.setActiveItem(spaceID: spaceID, itemID: nextActiveItemID)
			}
			return (records, records)
		}
	}
}
