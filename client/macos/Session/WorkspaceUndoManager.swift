import Foundation

struct ItemLocation: Equatable, Sendable {
	var profileID: UUID
	var spaceID: UUID?
	var parentFolderID: UUID?
	var section: SidebarSection
	var sortOrder: Int

	init(
		profileID: UUID,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		section: SidebarSection,
		sortOrder: Int
	) {
		self.profileID = profileID
		self.spaceID = spaceID
		self.parentFolderID = parentFolderID
		self.section = section
		self.sortOrder = sortOrder
	}

	init(item: SidebarItemRecord) {
		self.profileID = item.profileID
		self.spaceID = item.spaceID
		self.parentFolderID = item.parentFolderID
		self.section = item.section
		self.sortOrder = item.sortOrder
	}
}

struct TidyFolderSnapshot: Equatable, Sendable {
	var folder: SidebarItemRecord
	var itemIDs: [UUID]
}

struct SplitUndoSnapshot: Equatable, Sendable {
	var group: SplitGroupRecord
	var orderedMemberIDs: [UUID]
}

struct CrossSpaceSplitMoveUndo: Equatable, Sendable {
	var itemID: UUID
	var from: ItemLocation
	var to: ItemLocation
	var previousAnchorURL: String?
	var newAnchorURL: String?
	var previousSplitContext: SplitUndoSnapshot?
}

enum WorkspaceUndoEntry: Equatable, Sendable {
	case closedTodayTab(
		item: SidebarItemRecord,
		archiveID: UUID,
		wasActive: Bool,
		splitContext: SplitUndoSnapshot? = nil
	)
	case unloadedPinnedOrFavorite(itemID: UUID, previousCurrentURL: String?, wasActive: Bool)
	case movedItem(
		itemID: UUID,
		from: ItemLocation,
		to: ItemLocation,
		previousAnchorURL: String?,
		newAnchorURL: String?,
		previousSplitContext: SplitUndoSnapshot? = nil
	)
	case renamedItem(itemID: UUID, oldTitle: String?, newTitle: String?)
	case renamedSpace(spaceID: UUID, oldName: String, newName: String)
	case tidyTabs(
		spaceID: UUID,
		createdFolderIDs: [UUID],
		originalLocations: [TidyItemOriginalLocation],
		folderSnapshots: [TidyFolderSnapshot],
		splitSnapshots: [SplitUndoSnapshot] = []
	)
	case clearedTodayTabs(
		spaceID: UUID,
		items: [SidebarItemRecord],
		archiveIDs: [UUID],
		splitSnapshots: [SplitUndoSnapshot] = [],
		wasActiveItemID: UUID? = nil
	)
	case deletedSpace(
		space: SpaceRecord,
		items: [SidebarItemRecord],
		wasActiveSpace: Bool,
		splitGroups: [SplitGroupRecord] = [],
		archiveIDs: [UUID] = []
	)
	case deletedFolder(
		spaceID: UUID,
		folderID: UUID,
		items: [SidebarItemRecord],
		archiveIDsByItemID: [UUID: UUID],
		wasActiveItemID: UUID?,
		splitSnapshots: [SplitUndoSnapshot] = []
	)
	case createdSplitGroup(
		group: SplitGroupRecord,
		memberIDs: [UUID],
		priorMove: CrossSpaceSplitMoveUndo? = nil
	)
	case addedItemToSplit(
		itemID: UUID,
		previousGroup: SplitGroupRecord,
		previousMemberIDs: [UUID],
		insertionIndex: Int,
		priorMove: CrossSpaceSplitMoveUndo? = nil
	)
	case dissolvedSplitGroup(group: SplitGroupRecord, memberIDs: [UUID])
	case removedItemFromSplit(
		itemID: UUID,
		previousGroup: SplitGroupRecord,
		previousMemberIDs: [UUID]
	)
	case changedSplitOrientation(
		groupID: UUID,
		oldOrientation: SplitOrientation,
		newOrientation: SplitOrientation
	)
	case reorderedSplitGroup(
		previousGroup: SplitGroupRecord,
		previousMemberIDs: [UUID],
		newGroup: SplitGroupRecord,
		newMemberIDs: [UUID]
	)

	var actionName: String {
		switch self {
		case .closedTodayTab:
			return "Close Tab"
		case .unloadedPinnedOrFavorite:
			return "Unload Tab"
		case let .movedItem(_, from, to, _, _, _):
			if from.section != to.section {
				switch to.section {
				case .favorite:
					return "Favorite Tab"
				case .pinned:
					return from.section == .favorite ? "Demote Tab" : "Pin Tab"
				case .today:
					return "Unpin Tab"
				}
			}
			return "Move Item"
		case .renamedItem:
			return "Rename Item"
		case .renamedSpace:
			return "Rename Space"
		case .tidyTabs:
			return "Tidy Tabs"
		case .clearedTodayTabs:
			return "Clear Today Tabs"
		case .deletedSpace:
			return "Delete Space"
		case .deletedFolder:
			return "Delete Folder"
		case .createdSplitGroup, .addedItemToSplit:
			return "New Split"
		case .dissolvedSplitGroup:
			return "Unsplit Tabs"
		case .removedItemFromSplit:
			return "Unsplit Tab"
		case let .changedSplitOrientation(_, _, newOrientation):
			return newOrientation == .vertical ? "Convert to Vertical Split View" : "Convert to Horizontal Split View"
		case .reorderedSplitGroup:
			return "Reorder Split View"
		}
	}
}

final class WorkspaceUndoStack {
	let capacity: Int
	private var undoEntries: [WorkspaceUndoEntry] = []
	private var redoEntries: [WorkspaceUndoEntry] = []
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

	func record(_ entry: WorkspaceUndoEntry) {
		guard !isPerformingUndoOrRedo else { return }
		redoEntries.removeAll()
		undoEntries.append(entry)
		if undoEntries.count > capacity {
			undoEntries.removeFirst(undoEntries.count - capacity)
		}
	}

	@discardableResult
	func undo(applying handler: (WorkspaceUndoEntry) -> Bool) -> Bool {
		guard !isPerformingUndoOrRedo, let entry = undoEntries.popLast() else {
			return false
		}
		isPerformingUndoOrRedo = true
		defer { isPerformingUndoOrRedo = false }
		guard handler(entry) else {
			return false
		}
		redoEntries.append(entry)
		return true
	}

	@discardableResult
	func redo(applying handler: (WorkspaceUndoEntry) -> Bool) -> Bool {
		guard !isPerformingUndoOrRedo, let entry = redoEntries.popLast() else {
			return false
		}
		isPerformingUndoOrRedo = true
		defer { isPerformingUndoOrRedo = false }
		guard handler(entry) else {
			return false
		}
		undoEntries.append(entry)
		return true
	}

	func clear() {
		undoEntries.removeAll()
		redoEntries.removeAll()
	}
}
