import Foundation

// MARK: - Typed Workspace Delta

enum WorkspaceDeltaKind: Equatable, Sendable {
	case snapshotReloaded
	case spaceMutated
	case treeMutated
	case splitMutated
	case archiveMutated
	case activationChanged(spaceID: UUID, activeItemID: UUID?)
	case scheduleChanged
	case undoApplied(actionName: String)
	case redoApplied(actionName: String)
}

/// Typed summary emitted by `WorkspaceController` after every workspace
/// persistence or in-memory selection mutation so windows can reconcile their
/// AppKit controllers and independent viewports deterministically.
struct WorkspaceDelta: Equatable, Sendable {
	let kind: WorkspaceDeltaKind
	let originatingWindowID: WindowID?
	let activeSpaceChanged: Bool
	let changedProfileIDs: Set<UUID>
	let changedSpaceIDs: Set<UUID>
	let changedItemIDs: Set<UUID>
	let changedSplitGroupIDs: Set<UUID>
	let touchedArchives: Bool
	let actionName: String?

	static func diff(
		kind: WorkspaceDeltaKind,
		before: WorkspaceSnapshot,
		after: WorkspaceSnapshot,
		originatingWindowID: WindowID?,
		touchedArchives: Bool = false,
		actionName: String? = nil
	) -> WorkspaceDelta {
		let beforeProfiles = Dictionary(uniqueKeysWithValues: before.profiles.map { ($0.id, $0) })
		let afterProfiles = Dictionary(uniqueKeysWithValues: after.profiles.map { ($0.id, $0) })
		var changedProfiles: Set<UUID> = []
		for id in Set(beforeProfiles.keys).union(afterProfiles.keys) where beforeProfiles[id] != afterProfiles[id] {
			changedProfiles.insert(id)
		}

		let beforeSpaces = Dictionary(uniqueKeysWithValues: before.spaces.map { ($0.id, $0) })
		let afterSpaces = Dictionary(uniqueKeysWithValues: after.spaces.map { ($0.id, $0) })
		var changedSpaces: Set<UUID> = []
		for id in Set(beforeSpaces.keys).union(afterSpaces.keys) where beforeSpaces[id] != afterSpaces[id] {
			changedSpaces.insert(id)
		}

		let beforeItems = Dictionary(uniqueKeysWithValues: before.items.map { ($0.id, $0) })
		let afterItems = Dictionary(uniqueKeysWithValues: after.items.map { ($0.id, $0) })
		var changedItems: Set<UUID> = []
		for id in Set(beforeItems.keys).union(afterItems.keys) where beforeItems[id] != afterItems[id] {
			changedItems.insert(id)
		}

		let beforeGroups = Dictionary(uniqueKeysWithValues: before.splitGroups.map { ($0.id, $0) })
		let afterGroups = Dictionary(uniqueKeysWithValues: after.splitGroups.map { ($0.id, $0) })
		var changedGroups: Set<UUID> = []
		for id in Set(beforeGroups.keys).union(afterGroups.keys) where beforeGroups[id] != afterGroups[id] {
			changedGroups.insert(id)
		}

		return WorkspaceDelta(
			kind: kind,
			originatingWindowID: originatingWindowID,
			activeSpaceChanged: before.activeSpaceID != after.activeSpaceID,
			changedProfileIDs: changedProfiles,
			changedSpaceIDs: changedSpaces,
			changedItemIDs: changedItems,
			changedSplitGroupIDs: changedGroups,
			touchedArchives: touchedArchives,
			actionName: actionName
		)
	}
}

// MARK: - Debounced Activation Persistence Batch

struct WorkspacePendingActivationPersistence {
	var activeSpaceID: UUID?
	var activeItemIDBySpaceID: [UUID: UUID?] = [:]
	var lastActiveAtByItemID: [UUID: Date] = [:]

	var isEmpty: Bool {
		activeSpaceID == nil && activeItemIDBySpaceID.isEmpty && lastActiveAtByItemID.isEmpty
	}

	mutating func mergeOlder(_ older: WorkspacePendingActivationPersistence) {
		if activeSpaceID == nil {
			activeSpaceID = older.activeSpaceID
		}
		for (spaceID, itemID) in older.activeItemIDBySpaceID {
			if activeItemIDBySpaceID.index(forKey: spaceID) == nil {
				activeItemIDBySpaceID[spaceID] = itemID
			}
		}
		for (itemID, date) in older.lastActiveAtByItemID {
			if let existing = lastActiveAtByItemID[itemID] {
				lastActiveAtByItemID[itemID] = max(existing, date)
			} else {
				lastActiveAtByItemID[itemID] = date
			}
		}
	}
}

// MARK: - WorkspaceController

/// Process-scoped workspace mutation and Universal Undo controller owning
/// transactional persistence over `WorkspaceStore`, in-memory `WorkspaceSessionState`
/// synchronization, debounced activation persistence, and typed `WorkspaceDelta` emission.
final class WorkspaceController {
	static let defaultActivationPersistenceDebounceInterval: TimeInterval = 0.35

	let store: WorkspaceStore
	let state: WorkspaceSessionState
	let undoStack = WorkspaceUndoStack()
	let now: () -> Date

	var activationPersistenceTimer: Timer?
	var activationPersistenceDebounceInterval: TimeInterval = WorkspaceController.defaultActivationPersistenceDebounceInterval
	var pendingActivationPersistence = WorkspacePendingActivationPersistence()
	private var isFlushingActivationPersistence = false
	private(set) var isShutdown = false

	var onDelta: ((WorkspaceDelta) -> Void)?
	private var deltaObservers: [UUID: (WorkspaceDelta) -> Void] = [:]
	var onStoreError: ((Error, String) -> Void)?

	init(
		store: WorkspaceStore,
		state: WorkspaceSessionState,
		now: @escaping () -> Date = Date.init
	) {
		self.store = store
		self.state = state
		self.now = now
	}

	@discardableResult
	func addDeltaObserver(_ observer: @escaping (WorkspaceDelta) -> Void) -> UUID {
		let id = UUID()
		deltaObservers[id] = observer
		return id
	}

	func removeDeltaObserver(_ id: UUID) {
		deltaObservers.removeValue(forKey: id)
	}

	func emitDelta(_ delta: WorkspaceDelta) {
		onDelta?(delta)
		for observer in deltaObservers.values {
			observer(delta)
		}
	}

	func reportStoreError(_ error: Error, operation: String) {
		if let onStoreError {
			onStoreError(error, operation)
		} else {
			NSLog("RiArc: %@ failed (%@)", operation, String(describing: error))
		}
	}

	// MARK: - Initial Snapshot & Reload

	func loadInitialWorkspace() throws {
		_ = try? store.markInProgressDownloadsFailed(at: now())
		state.snapshot = try store.loadSnapshot()
		if state.snapshot.profiles.isEmpty {
			try store.bootstrapIfNeeded()
			state.snapshot = try store.loadSnapshot()
		}
		let profileIDs = state.snapshot.profiles.map(\.id)
		state.streams.archives = try store.loadArchivesSnapshot(profileIDs: profileIDs)
		state.streams.downloads = try store.loadDownloadsSnapshot(profileIDs: profileIDs)
		if let activeSpace = state.activeSpace, state.snapshot.activeSpaceID != activeSpace.id {
			try store.setActiveSpace(id: activeSpace.id)
			state.snapshot.activeSpaceID = activeSpace.id
		}
	}

	func reloadSnapshot(
		refreshing domains: WorkspaceSnapshotDomains = [],
		emitDelta: Bool = false,
		originatingWindowID: WindowID? = nil
	) throws {
		try flushPendingActivationPersistenceThrowing()
		let before = state.snapshot
		let structural = try store.loadSnapshot()
		state.snapshot = structural
		let profileIDs = structural.profiles.map(\.id)
		let validProfileIDs = Set(profileIDs)
		state.streams.pruneForValidProfiles(validProfileIDs)
		if domains.contains(.archives) {
			state.streams.archives = try store.loadArchivesSnapshot(profileIDs: profileIDs)
		}
		if domains.contains(.downloads) {
			state.streams.downloads = try store.loadDownloadsSnapshot(profileIDs: profileIDs)
		}
		if emitDelta {
			let delta = WorkspaceDelta.diff(
				kind: .snapshotReloaded,
				before: before,
				after: structural,
				originatingWindowID: originatingWindowID,
				touchedArchives: domains.contains(.archives)
			)
			self.emitDelta(delta)
		}
	}

	// MARK: - Single-Transaction Undoable Mutations

	@discardableResult
	func performUndoableMutation<T>(
		actionName: String,
		originatingWindowID: WindowID? = nil,
		touchesArchives: Bool = false,
		beforeArchives: [ArchiveRecord] = [],
		unloadedItemIDs: Set<UUID> = [],
		recordUndo: Bool = true,
		deltaKind: WorkspaceDeltaKind = .treeMutated,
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
				unloadedItemIDs: unloadedItemIDs,
				originatingWindowID: originatingWindowID
			)
			undoStack.record(patch)
		}
		let delta = WorkspaceDelta.diff(
			kind: deltaKind,
			before: beforeSnapshot,
			after: state.snapshot,
			originatingWindowID: originatingWindowID,
			touchedArchives: touchesArchives,
			actionName: actionName
		)
		emitDelta(delta)
		return output.result
	}

	@discardableResult
	func performUndoableMutation<T>(
		actionName: String,
		originatingWindowID: WindowID? = nil,
		unloadedItemIDs: Set<UUID> = [],
		recordUndo: Bool = true,
		deltaKind: WorkspaceDeltaKind = .treeMutated,
		mutation: () throws -> T
	) throws -> T {
		try performUndoableMutation(
			actionName: actionName,
			originatingWindowID: originatingWindowID,
			touchesArchives: false,
			beforeArchives: [],
			unloadedItemIDs: unloadedItemIDs,
			recordUndo: recordUndo,
			deltaKind: deltaKind,
			mutation: {
				let value = try mutation()
				return (value, [])
			}
		)
	}

	// MARK: - Debounced Activation Persistence

	func scheduleActivationPersistence(
		activeSpaceID: UUID? = nil,
		activeItemSpaceID: UUID? = nil,
		activeItemID: UUID? = nil,
		lastActiveItemIDs: [UUID] = [],
		at timestamp: Date? = nil
	) {
		if let activeSpaceID {
			pendingActivationPersistence.activeSpaceID = activeSpaceID
		}
		if let activeItemSpaceID {
			pendingActivationPersistence.activeItemIDBySpaceID[activeItemSpaceID] = activeItemID
		}
		if let timestamp {
			for itemID in lastActiveItemIDs {
				pendingActivationPersistence.lastActiveAtByItemID[itemID] = timestamp
			}
		}
		guard !pendingActivationPersistence.isEmpty else { return }
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		guard !isShutdown else { return }
		if activationPersistenceDebounceInterval <= 0 {
			flushPendingActivationPersistence()
			return
		}
		armActivationPersistenceTimerIfNeeded()
	}

	private func armActivationPersistenceTimerIfNeeded() {
		guard !isShutdown,
		      activationPersistenceDebounceInterval > 0,
		      !pendingActivationPersistence.isEmpty else {
			return
		}
		activationPersistenceTimer?.invalidate()
		let timer = Timer(
			timeInterval: activationPersistenceDebounceInterval,
			repeats: false
		) { [weak self] _ in
			self?.flushPendingActivationPersistence()
		}
		timer.tolerance = min(0.05, activationPersistenceDebounceInterval * 0.25)
		RunLoop.main.add(timer, forMode: .common)
		activationPersistenceTimer = timer
	}

	func flushPendingActivationPersistenceThrowing() throws {
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		guard !isFlushingActivationPersistence, !pendingActivationPersistence.isEmpty else { return }
		let batch = pendingActivationPersistence
		pendingActivationPersistence = WorkspacePendingActivationPersistence()
		isFlushingActivationPersistence = true
		do {
			try store.flushActivationUpdates(
				activeSpaceID: batch.activeSpaceID,
				activeItemIDBySpaceID: batch.activeItemIDBySpaceID,
				lastActiveAtByItemID: batch.lastActiveAtByItemID
			)
			isFlushingActivationPersistence = false
		} catch {
			pendingActivationPersistence.mergeOlder(batch)
			isFlushingActivationPersistence = false
			armActivationPersistenceTimerIfNeeded()
			throw error
		}
	}

	func flushPendingActivationPersistence() {
		do {
			try flushPendingActivationPersistenceThrowing()
		} catch {
			reportStoreError(error, operation: "flush activation state")
		}
	}

	func shutdown() {
		isShutdown = true
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		flushPendingActivationPersistence()
		undoStack.clear()
		deltaObservers.removeAll()
		onDelta = nil
	}
}
