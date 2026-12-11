import AppKit

struct LiveTabRuntimeState {
	let itemID: UUID
	let profileID: UUID
	let handle: ri_handle
	var canGoBack = false
	var canGoForward = false
	var isLoading = false
	var faviconRevision: UInt64 = 0
}

final class WorkspaceSessionState {
	var snapshot = WorkspaceSnapshot()

	var profileHandles: [UUID: ri_handle] = [:]
	var profileIDsByHandle: [ri_handle: UUID] = [:]
	var openingProfileIDs: Set<UUID> = []
	var readyProfileIDs: Set<UUID> = []

	var omnibarHandles: [UUID: ri_handle] = [:]
	var faviconStores: [UUID: FaviconStore] = [:]

	var tabHandles: [UUID: ri_handle] = [:]
	var itemIDsByTabHandle: [ri_handle: UUID] = [:]
	var liveTabStates: [UUID: LiveTabRuntimeState] = [:]
	var faviconImagesByItemID: [UUID: NSImage] = [:]

	var pendingNavigations: [ri_handle: String] = [:]
	var pendingActivationItemIDs: [UUID: UUID] = [:]
	var activeAttachedHandle: ri_handle?

	var activeSpace: SpaceRecord? {
		if let activeSpaceID = snapshot.activeSpaceID,
		   let match = snapshot.spaces.first(where: { $0.id == activeSpaceID }) {
			return match
		}
		return snapshot.spaces.first
	}

	var activeProfile: ProfileRecord? {
		guard let activeSpace else { return nil }
		return snapshot.profiles.first(where: { $0.id == activeSpace.profileID })
	}

	var activeItem: SidebarItemRecord? {
		guard let activeSpace, let activeItemID = activeSpace.activeItemID else { return nil }
		return item(for: activeItemID)
	}

	var activeOmnibarHandle: ri_handle? {
		guard let activeSpace else { return nil }
		return omnibarHandles[activeSpace.profileID]
	}

	var activeFaviconStore: FaviconStore? {
		guard let activeSpace else { return nil }
		return faviconStores[activeSpace.profileID]
	}

	var isActiveProfileReady: Bool {
		guard let activeSpace else { return false }
		return readyProfileIDs.contains(activeSpace.profileID)
	}

	func isProfileReady(_ profileID: UUID) -> Bool {
		readyProfileIDs.contains(profileID)
	}

	func item(for id: UUID) -> SidebarItemRecord? {
		snapshot.items.first(where: { $0.id == id })
	}

	func item(forHandle handle: ri_handle) -> SidebarItemRecord? {
		guard let itemID = itemIDsByTabHandle[handle] else { return nil }
		return item(for: itemID)
	}

	func space(for id: UUID) -> SpaceRecord? {
		snapshot.spaces.first(where: { $0.id == id })
	}

	func firstSpace(forProfile profileID: UUID) -> SpaceRecord? {
		if let activeSpace, activeSpace.profileID == profileID {
			return activeSpace
		}
		return snapshot.spaces.first(where: { $0.profileID == profileID })
	}

	func updateItemInMemory(_ itemID: UUID, mutate: (inout SidebarItemRecord) -> Void) {
		guard let index = snapshot.items.firstIndex(where: { $0.id == itemID }) else { return }
		mutate(&snapshot.items[index])
	}

	func updateSpaceInMemory(_ spaceID: UUID, mutate: (inout SpaceRecord) -> Void) {
		guard let index = snapshot.spaces.firstIndex(where: { $0.id == spaceID }) else { return }
		mutate(&snapshot.spaces[index])
	}

	func items(inProfile profileID: UUID) -> [SidebarItemRecord] {
		snapshot.items.filter { $0.profileID == profileID }
	}

	func items(inSpace spaceID: UUID) -> [SidebarItemRecord] {
		snapshot.items.filter { $0.spaceID == spaceID }
	}

	func descendantIDs(of rootID: UUID) -> [UUID] {
		var result: [UUID] = [rootID]
		var queue: [UUID] = [rootID]
		var visited: Set<UUID> = [rootID]
		while !queue.isEmpty {
			let current = queue.removeFirst()
			let children = snapshot.items
				.filter { $0.parentFolderID == current }
				.sorted(by: Self.sortComparator)
			for child in children where visited.insert(child.id).inserted {
				result.append(child.id)
				queue.append(child.id)
			}
		}
		return result
	}

	func containerSiblings(
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?
	) -> [SidebarItemRecord] {
		snapshot.items
			.filter {
				$0.profileID == profileID
					&& $0.section == section
					&& $0.spaceID == spaceID
					&& $0.parentFolderID == parentFolderID
			}
			.sorted(by: Self.sortComparator)
	}

	func displayedTabItems(for space: SpaceRecord?) -> [SidebarItemRecord] {
		guard let space else { return [] }
		let favorites = containerSiblings(
			profileID: space.profileID,
			section: .favorite,
			spaceID: nil,
			parentFolderID: nil
		).filter { $0.kind == .tab }

		let pinned = pinnedTabsInTreeOrder(profileID: space.profileID, spaceID: space.id)

		let today = containerSiblings(
			profileID: space.profileID,
			section: .today,
			spaceID: space.id,
			parentFolderID: nil
		).filter { $0.kind == .tab }

		return favorites + pinned + today
	}

	func sidebarTabItems(for space: SpaceRecord?) -> [SidebarTabItem] {
		displayedTabItems(for: space).map { item in
			let handle = tabHandles[item.id] ?? 0
			return SidebarTabItem(
				id: handle,
				itemID: item.id,
				title: item.displayTitle,
				favicon: faviconImagesByItemID[item.id],
				section: item.section,
				isLive: handle != 0,
				isAwayFromAnchor: item.isAwayFromAnchor
			)
		}
	}

	func workspaceItems(for space: SpaceRecord?) -> [SidebarItemRecord] {
		guard let space else { return [] }
		let favorites = containerSiblings(
			profileID: space.profileID,
			section: .favorite,
			spaceID: nil,
			parentFolderID: nil
		)
		let spaceItems = snapshot.items
			.filter { $0.profileID == space.profileID && $0.spaceID == space.id }
			.sorted(by: Self.sortComparator)
		return favorites + spaceItems
	}

	private func pinnedTabsInTreeOrder(profileID: UUID, spaceID: UUID) -> [SidebarItemRecord] {
		let pinnedItems = snapshot.items
			.filter { $0.profileID == profileID && $0.spaceID == spaceID && $0.section == .pinned }
			.sorted(by: Self.sortComparator)
		let childrenByParent = Dictionary(grouping: pinnedItems, by: \.parentFolderID)

		var result: [SidebarItemRecord] = []
		var visited: Set<UUID> = []

		func appendChildren(of parentID: UUID?) {
			guard let children = childrenByParent[parentID] else { return }
			for child in children {
				guard visited.insert(child.id).inserted else { continue }
				if child.kind == .tab {
					result.append(child)
				} else {
					appendChildren(of: child.id)
				}
			}
		}

		appendChildren(of: nil)
		return result
	}

	static func sortComparator(_ lhs: SidebarItemRecord, _ rhs: SidebarItemRecord) -> Bool {
		if lhs.sortOrder != rhs.sortOrder {
			return lhs.sortOrder < rhs.sortOrder
		}
		if lhs.createdAt != rhs.createdAt {
			return lhs.createdAt < rhs.createdAt
		}
		return lhs.id.uuidString < rhs.id.uuidString
	}
}
