import Foundation

/// Per-window viewport selection, Split-pane focus, and cross-window yield state.
///
/// Each `WindowSession` owns its own `WindowViewportState` so multiple windows can
/// independently display different Spaces, maintain independent active tabs per Space,
/// track single-source `focusedSplitPaneItemID`, and record `yieldedPaneItemIDs`
/// without clobbering sibling windows.
final class WindowViewportState {
	let windowID: WindowID

	private(set) var activeSpaceID: UUID?
	private(set) var activeItemBySpace: [UUID: UUID] = [:]
	private(set) var focusedSplitPaneItemID: UUID?
	private(set) var yieldedPaneItemIDs: Set<UUID> = []
	private(set) var yieldedOwnerByItemID: [UUID: WindowID] = [:]

	init(
		windowID: WindowID,
		activeSpaceID: UUID? = nil,
		activeItemBySpace: [UUID: UUID] = [:],
		focusedSplitPaneItemID: UUID? = nil
	) {
		self.windowID = windowID
		self.activeSpaceID = activeSpaceID
		self.activeItemBySpace = activeItemBySpace
		self.focusedSplitPaneItemID = focusedSplitPaneItemID
	}

	// MARK: - Active Space & Item Queries

	var currentActiveItemID: UUID? {
		guard let activeSpaceID else { return nil }
		return activeItemBySpace[activeSpaceID]
	}

	func activeItemID(forSpace spaceID: UUID) -> UUID? {
		activeItemBySpace[spaceID]
	}

	func activeSpace(in state: WorkspaceSessionState) -> SpaceRecord? {
		if let activeSpaceID, let match = state.space(for: activeSpaceID) {
			return match
		}
		return state.snapshot.spaces.first
	}

	func activeProfileID(in state: WorkspaceSessionState) -> UUID? {
		activeSpace(in: state)?.profileID
	}

	func activeItem(in state: WorkspaceSessionState) -> SidebarItemRecord? {
		guard let space = activeSpace(in: state) else { return nil }
		let candidateID = activeItemBySpace[space.id] ?? space.activeItemID
		guard let candidateID,
		      let item = state.item(for: candidateID),
		      item.kind == .tab,
		      item.profileID == space.profileID,
		      item.section == .favorite || item.spaceID == space.id else {
			return nil
		}
		return item
	}

	func activeSplitGroup(in state: WorkspaceSessionState) -> SplitGroupRecord? {
		guard let item = activeItem(in: state),
		      let groupID = item.splitGroupID,
		      let group = state.splitGroup(for: groupID),
		      state.splitMembers(for: groupID).count >= 2 else {
			return nil
		}
		return group
	}

	func activeSplitMembers(in state: WorkspaceSessionState) -> [SidebarItemRecord] {
		guard let group = activeSplitGroup(in: state) else { return [] }
		return state.splitMembers(for: group.id)
	}

	func resolvedFocusedSplitPaneItemID(in state: WorkspaceSessionState) -> UUID? {
		let members = activeSplitMembers(in: state)
		guard members.count >= 2 else { return nil }
		if let focused = focusedSplitPaneItemID,
		   members.contains(where: { $0.id == focused }) {
			return focused
		}
		if let activeID = activeItem(in: state)?.id,
		   members.contains(where: { $0.id == activeID }) {
			return activeID
		}
		return members.first?.id
	}

	// MARK: - Selection & Split Focus Mutations

	func selectSpace(_ spaceID: UUID?, fallbackActiveItemID: UUID? = nil) {
		activeSpaceID = spaceID
		if let spaceID, activeItemBySpace[spaceID] == nil, let fallbackActiveItemID {
			activeItemBySpace[spaceID] = fallbackActiveItemID
		}
	}

	func selectItem(
		_ itemID: UUID?,
		inSpace spaceID: UUID,
		isSplitMember: Bool = false
	) {
		if let itemID {
			activeItemBySpace[spaceID] = itemID
			if spaceID == activeSpaceID {
				focusedSplitPaneItemID = isSplitMember ? itemID : nil
			}
		} else {
			activeItemBySpace.removeValue(forKey: spaceID)
			if spaceID == activeSpaceID {
				focusedSplitPaneItemID = nil
			}
		}
	}

	/// Synchronously updates the single-source focused Split pane item ID
	/// (called on pane click, `becomeFirstResponder`, adoption, and reclaim).
	func setFocusedSplitPaneItemID(_ itemID: UUID?, inSpace spaceID: UUID? = nil) {
		focusedSplitPaneItemID = itemID
		if let itemID, let targetSpaceID = spaceID ?? activeSpaceID {
			activeItemBySpace[targetSpaceID] = itemID
		}
	}

	func seedFromSnapshot(_ snapshot: WorkspaceSnapshot, preferredSpaceID: UUID? = nil) {
		let resolvedSpaceID = preferredSpaceID
			.flatMap { id in snapshot.spaces.contains(where: { $0.id == id }) ? id : nil }
			?? activeSpaceID.flatMap { id in snapshot.spaces.contains(where: { $0.id == id }) ? id : nil }
			?? snapshot.activeSpaceID
			?? snapshot.spaces.first?.id
		activeSpaceID = resolvedSpaceID

		for space in snapshot.spaces {
			if activeItemBySpace[space.id] == nil, let spaceActiveItemID = space.activeItemID {
				activeItemBySpace[space.id] = spaceActiveItemID
			}
		}
		reconcile(against: snapshot)
	}

	// MARK: - Yielded Pane Tracking

	func isPaneYielded(_ itemID: UUID) -> Bool {
		yieldedPaneItemIDs.contains(itemID)
	}

	func yieldedOwner(for itemID: UUID) -> WindowID? {
		yieldedOwnerByItemID[itemID]
	}

	func markPaneYielded(_ itemID: UUID, to adoptingWindowID: WindowID? = nil) {
		yieldedPaneItemIDs.insert(itemID)
		if let adoptingWindowID {
			yieldedOwnerByItemID[itemID] = adoptingWindowID
		} else {
			yieldedOwnerByItemID.removeValue(forKey: itemID)
		}
	}

	@discardableResult
	func reclaimYieldedPane(_ itemID: UUID) -> Bool {
		yieldedOwnerByItemID.removeValue(forKey: itemID)
		return yieldedPaneItemIDs.remove(itemID) != nil
	}

	@discardableResult
	func reclaimYieldedPanes<S: Sequence>(_ itemIDs: S) -> Set<UUID> where S.Element == UUID {
		var reclaimed: Set<UUID> = []
		for itemID in itemIDs {
			yieldedOwnerByItemID.removeValue(forKey: itemID)
			if yieldedPaneItemIDs.remove(itemID) != nil {
				reclaimed.insert(itemID)
			}
		}
		return reclaimed
	}

	@discardableResult
	func reclaimYieldedPanesOwnedBy(_ ownerWindowID: WindowID) -> Set<UUID> {
		let matching = yieldedOwnerByItemID.compactMap { itemID, owner in
			owner == ownerWindowID ? itemID : nil
		}
		return reclaimYieldedPanes(matching)
	}

	@discardableResult
	func reclaimAllYieldedPanes() -> Set<UUID> {
		let reclaimed = yieldedPaneItemIDs
		yieldedPaneItemIDs.removeAll()
		yieldedOwnerByItemID.removeAll()
		return reclaimed
	}

	// MARK: - Snapshot Reconciliation

	/// Reconciles this window's viewport against structural snapshot changes
	/// without mutating sibling windows or reverting independent space selections.
	func reconcile(against snapshot: WorkspaceSnapshot) {
		let spacesByID = Dictionary(uniqueKeysWithValues: snapshot.spaces.map { ($0.id, $0) })
		let itemsByID = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.id, $0) })

		if let currentSpaceID = activeSpaceID, spacesByID[currentSpaceID] == nil {
			activeSpaceID = snapshot.activeSpaceID ?? snapshot.spaces.first?.id
		} else if activeSpaceID == nil {
			activeSpaceID = snapshot.activeSpaceID ?? snapshot.spaces.first?.id
		}

		for (spaceID, itemID) in Array(activeItemBySpace) {
			guard let space = spacesByID[spaceID] else {
				activeItemBySpace.removeValue(forKey: spaceID)
				continue
			}
			guard let item = itemsByID[itemID],
			      item.kind == .tab,
			      item.profileID == space.profileID,
			      item.section == .favorite || item.spaceID == space.id else {
				if let fallback = space.activeItemID, itemsByID[fallback] != nil {
					activeItemBySpace[spaceID] = fallback
				} else {
					activeItemBySpace.removeValue(forKey: spaceID)
				}
				continue
			}
		}

		yieldedPaneItemIDs = yieldedPaneItemIDs.filter { itemsByID[$0] != nil }
		for itemID in Array(yieldedOwnerByItemID.keys) where !yieldedPaneItemIDs.contains(itemID) {
			yieldedOwnerByItemID.removeValue(forKey: itemID)
		}

		if let focused = focusedSplitPaneItemID {
			if let item = itemsByID[focused],
			   let groupID = item.splitGroupID,
			   snapshot.splitGroups.contains(where: { $0.id == groupID }),
			   let spaceID = activeSpaceID,
			   let activeID = activeItemBySpace[spaceID],
			   itemsByID[activeID]?.splitGroupID == groupID {
				// Still valid member of the active split group.
			} else {
				focusedSplitPaneItemID = nil
			}
		}
	}

	// MARK: - Schema v12 Serialization Helpers

	func serializedActiveItemBySpaceJSON() -> String {
		let rawDict = Dictionary(
			uniqueKeysWithValues: activeItemBySpace.map { ($0.key.uuidString, $0.value.uuidString) }
		)
		guard let data = try? JSONSerialization.data(withJSONObject: rawDict, options: [.sortedKeys]),
		      let json = String(data: data, encoding: .utf8) else {
			return "{}"
		}
		return json
	}

	func restoreActiveItemBySpace(fromJSON json: String) {
		guard let data = json.data(using: .utf8),
		      let raw = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
			return
		}
		var restored: [UUID: UUID] = [:]
		for (spaceKey, itemValue) in raw {
			if let spaceID = UUID(uuidString: spaceKey), let itemID = UUID(uuidString: itemValue) {
				restored[spaceID] = itemID
			}
		}
		activeItemBySpace = restored
	}
}
