import Foundation

/// Symmetric single-transaction workspace undo/redo patch capturing the minimal
/// `(before, after)` persistence diff for any workspace mutation.
struct WorkspaceUndoPatch: Equatable, Sendable {
	var actionName: String
	var before: WorkspacePatchSlice
	var after: WorkspacePatchSlice
	/// Optional item IDs whose live WebContents were intentionally unloaded on
	/// the forward action (used to close live handles symmetrically on redo even
	/// when a dormant pinned/favorite tab already had `currentURL == nil`).
	var unloadedItemIDs: Set<UUID>
	/// Window that initiated this workspace mutation so multi-window Undo/Redo
	/// restores active space/tab selection only in the originating window while
	/// sibling windows reconcile their viewports independently via `WorkspaceDelta`.
	var originatingWindowID: WindowID?

	init(
		actionName: String,
		before: WorkspacePatchSlice,
		after: WorkspacePatchSlice,
		unloadedItemIDs: Set<UUID> = [],
		originatingWindowID: WindowID? = nil
	) {
		self.actionName = actionName
		self.before = before
		self.after = after
		self.unloadedItemIDs = unloadedItemIDs
		self.originatingWindowID = originatingWindowID
	}

	var isEmpty: Bool {
		before == after && unloadedItemIDs.isEmpty
	}

	var referencedProfileIDs: Set<UUID> {
		before.referencedProfileIDs.union(after.referencedProfileIDs)
	}

	/// Returns `true` when `windowID` should restore selection state encoded in
	/// this patch (`originatingWindowID == nil` applies to single-window callers).
	func shouldRestoreSelection(in windowID: WindowID) -> Bool {
		originatingWindowID == nil || originatingWindowID == windowID
	}

	/// Returns the target selection state to apply in `windowID` when undoing
	/// (`isRedo == false`) or redoing (`isRedo == true`), or `nil` for sibling
	/// windows that must preserve their independent viewport selection.
	func restoredSelection(
		for windowID: WindowID,
		isRedo: Bool
	) -> (activeSpaceID: UUID?, hasActiveSpaceChange: Bool, activeItemBySpaceID: [UUID: UUID?])? {
		guard shouldRestoreSelection(in: windowID) else { return nil }
		let targetSlice = isRedo ? after : before
		var activeItems: [UUID: UUID?] = [:]
		for space in targetSlice.spaces {
			activeItems[space.id] = space.activeItemID
		}
		return (
			activeSpaceID: targetSlice.activeSpaceID,
			hasActiveSpaceChange: targetSlice.hasActiveSpaceChange,
			activeItemBySpaceID: activeItems
		)
	}

	static func diff(
		actionName: String,
		before: WorkspaceSnapshot,
		after: WorkspaceSnapshot,
		beforeArchives: [ArchiveRecord] = [],
		afterArchives: [ArchiveRecord] = [],
		unloadedItemIDs: Set<UUID> = [],
		originatingWindowID: WindowID? = nil
	) -> WorkspaceUndoPatch {
		let beforeSpacesByID = Dictionary(uniqueKeysWithValues: before.spaces.map { ($0.id, $0) })
		let afterSpacesByID = Dictionary(uniqueKeysWithValues: after.spaces.map { ($0.id, $0) })
		var diffBeforeSpaces: [SpaceRecord] = []
		var diffAfterSpaces: [SpaceRecord] = []
		for spaceID in Set(beforeSpacesByID.keys).union(afterSpacesByID.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
			let lhs = beforeSpacesByID[spaceID]
			let rhs = afterSpacesByID[spaceID]
			if lhs != rhs {
				if let lhs { diffBeforeSpaces.append(lhs) }
				if let rhs { diffAfterSpaces.append(rhs) }
			}
		}

		let beforeItemsByID = Dictionary(uniqueKeysWithValues: before.items.map { ($0.id, $0) })
		let afterItemsByID = Dictionary(uniqueKeysWithValues: after.items.map { ($0.id, $0) })
		var diffBeforeItems: [SidebarItemRecord] = []
		var diffAfterItems: [SidebarItemRecord] = []
		for itemID in Set(beforeItemsByID.keys).union(afterItemsByID.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
			let lhs = beforeItemsByID[itemID]
			let rhs = afterItemsByID[itemID]
			if lhs != rhs {
				if let lhs { diffBeforeItems.append(lhs) }
				if let rhs { diffAfterItems.append(rhs) }
			}
		}

		let beforeGroupsByID = Dictionary(uniqueKeysWithValues: before.splitGroups.map { ($0.id, $0) })
		let afterGroupsByID = Dictionary(uniqueKeysWithValues: after.splitGroups.map { ($0.id, $0) })
		var diffBeforeGroups: [SplitGroupRecord] = []
		var diffAfterGroups: [SplitGroupRecord] = []
		for groupID in Set(beforeGroupsByID.keys).union(afterGroupsByID.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
			let lhs = beforeGroupsByID[groupID]
			let rhs = afterGroupsByID[groupID]
			if lhs != rhs {
				if let lhs { diffBeforeGroups.append(lhs) }
				if let rhs { diffAfterGroups.append(rhs) }
			}
		}

		let beforeArchivesByID = Dictionary(uniqueKeysWithValues: beforeArchives.map { ($0.id, $0) })
		let afterArchivesByID = Dictionary(uniqueKeysWithValues: afterArchives.map { ($0.id, $0) })
		var diffBeforeArchives: [ArchiveRecord] = []
		var diffAfterArchives: [ArchiveRecord] = []
		for archiveID in Set(beforeArchivesByID.keys).union(afterArchivesByID.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
			let lhs = beforeArchivesByID[archiveID]
			let rhs = afterArchivesByID[archiveID]
			if lhs != rhs {
				if let lhs { diffBeforeArchives.append(lhs) }
				if let rhs { diffAfterArchives.append(rhs) }
			}
		}

		let activeSpaceChanged = (before.activeSpaceID != after.activeSpaceID)
		let collapsedChanged = (before.collapsedPinnedSpaceIDs != after.collapsedPinnedSpaceIDs)

		let beforeSlice = WorkspacePatchSlice(
			spaces: diffBeforeSpaces,
			items: diffBeforeItems,
			splitGroups: diffBeforeGroups,
			archives: diffBeforeArchives,
			activeSpaceID: activeSpaceChanged ? before.activeSpaceID : nil,
			hasActiveSpaceChange: activeSpaceChanged,
			collapsedPinnedSpaceIDs: collapsedChanged ? before.collapsedPinnedSpaceIDs : nil
		)
		let afterSlice = WorkspacePatchSlice(
			spaces: diffAfterSpaces,
			items: diffAfterItems,
			splitGroups: diffAfterGroups,
			archives: diffAfterArchives,
			activeSpaceID: activeSpaceChanged ? after.activeSpaceID : nil,
			hasActiveSpaceChange: activeSpaceChanged,
			collapsedPinnedSpaceIDs: collapsedChanged ? after.collapsedPinnedSpaceIDs : nil
		)

		return WorkspaceUndoPatch(
			actionName: actionName,
			before: beforeSlice,
			after: afterSlice,
			unloadedItemIDs: unloadedItemIDs,
			originatingWindowID: originatingWindowID
		)
	}
}

final class WorkspaceUndoStack {
	let capacity: Int
	private var undoEntries: [WorkspaceUndoPatch] = []
	private var redoEntries: [WorkspaceUndoPatch] = []
	private(set) var isPerformingUndoOrRedo = false

	init(capacity: Int = 50) {
		precondition(capacity > 0, "WorkspaceUndoStack capacity must be positive.")
		self.capacity = capacity
	}

	var canUndo: Bool { !undoEntries.isEmpty }
	var canRedo: Bool { !redoEntries.isEmpty }
	var undoActionName: String? { undoEntries.last?.actionName }
	var redoActionName: String? { redoEntries.last?.actionName }
	var undoCount: Int { undoEntries.count }
	var redoCount: Int { redoEntries.count }

	func record(_ patch: WorkspaceUndoPatch) {
		guard !isPerformingUndoOrRedo, !patch.isEmpty else { return }
		redoEntries.removeAll()
		undoEntries.append(patch)
		if undoEntries.count > capacity {
			undoEntries.removeFirst(undoEntries.count - capacity)
		}
	}

	@discardableResult
	func undo(applying handler: (WorkspaceUndoPatch) -> Bool) -> Bool {
		guard !isPerformingUndoOrRedo, let patch = undoEntries.popLast() else {
			return false
		}
		isPerformingUndoOrRedo = true
		defer { isPerformingUndoOrRedo = false }
		guard handler(patch) else {
			return false
		}
		redoEntries.append(patch)
		return true
	}

	@discardableResult
	func redo(applying handler: (WorkspaceUndoPatch) -> Bool) -> Bool {
		guard !isPerformingUndoOrRedo, let patch = redoEntries.popLast() else {
			return false
		}
		isPerformingUndoOrRedo = true
		defer { isPerformingUndoOrRedo = false }
		guard handler(patch) else {
			return false
		}
		undoEntries.append(patch)
		return true
	}

	/// Prunes undo entries referencing a permanently deleted profile and clears
	/// the redo stack so irreversible profile deletion never leaves stale entries.
	func pruneForDeletedProfile(_ profileID: UUID) {
		undoEntries.removeAll { $0.referencedProfileIDs.contains(profileID) }
		redoEntries.removeAll()
	}

	func clearRedo() {
		redoEntries.removeAll()
	}

	func clear() {
		undoEntries.removeAll()
		redoEntries.removeAll()
	}
}
