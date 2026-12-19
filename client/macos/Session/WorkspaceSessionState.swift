import AppKit

struct TabFindState: Equatable, Sendable {
	var isVisible: Bool = false
	var query: String = ""
	var matchCase: Bool = false
	var numberOfMatches: Int32 = 0
	var activeMatchOrdinal: Int32 = 0
	var isSearching: Bool = false
	var lastRequestID: UInt64 = 0
}

struct PendingPermissionPrompt: Equatable, Identifiable, Sendable {
	let id: UInt64
	let tabHandle: ri_handle
	let permissionType: Int32
	let origin: String

	var requestID: UInt64 { id }

	init(requestID: UInt64, tabHandle: ri_handle, permissionType: Int32, origin: String) {
		self.id = requestID
		self.tabHandle = tabHandle
		self.permissionType = permissionType
		self.origin = origin
	}
}

struct ObservedPageTitle: Equatable, Sendable {
	let url: String
	let title: String
}

struct PeekTabState: Equatable {
	let handle: ri_handle
	let profileID: UUID
	var sourceItemID: UUID?
	var url: String
	var title: String
	var isLoading: Bool = true
	var loadProgress: Double = 0.0
	var canGoBack: Bool = false
	var canGoForward: Bool = false
	var favicon: NSImage? = nil
	var pageThemeColor: NSColor? = nil
	var zoomFactor: Double = 1.0
	var pendingPermissions: [PendingPermissionPrompt] = []
	var recoveryState: TabRecoveryState = .healthy
}

enum WindowFullScreenTransitionState: Equatable {
	case idle
	case entering
	case exiting
}

/// Structural workspace model and derived sidebar/stage queries.
/// Composes `TabRuntimeRegistry`, `ProfileRuntimeRegistry`, and
/// `WorkspaceStreamsState` so high-churn runtime updates never invalidate
/// structural indexes.
final class WorkspaceSessionState {
	static let defaultWarmWebViewPoolCapacity = TabRuntimeRegistry.defaultWarmWebViewPoolCapacity

	private struct VisibleTabCacheKey: Hashable {
		let spaceID: UUID
		let includeCollapsedFolders: Bool
	}

	var snapshot = WorkspaceSnapshot() {
		didSet {
			if !isInPlaceSnapshotMutation {
				invalidateStructureCaches()
			}
		}
	}

	let tabRuntime = TabRuntimeRegistry()
	let profileRuntime = ProfileRuntimeRegistry()
	let streams = WorkspaceStreamsState()

	private var isInPlaceSnapshotMutation = false
	private(set) var structureGeneration: UInt64 = 1
	private var indexesBuiltForGeneration: UInt64 = 0
	private var itemIndexByID: [UUID: Int] = [:]
	private var spaceIndexByID: [UUID: Int] = [:]
	private var profileIndexByID: [UUID: Int] = [:]
	private var splitGroupIndexByID: [UUID: Int] = [:]
	private var splitMemberIndicesByGroupID: [UUID: [Int]] = [:]
	private var visibleTabIDsCache: [VisibleTabCacheKey: [UUID]] = [:]

	// Presentation / toolbar tokens
	var isActiveTabDevToolsOpen: Bool = false
	var isDeveloperModeEnabled: Bool = false
	var isCapturingPage: Bool = false
	var activeSecurityInfo: SDKSecurityInfo? = nil
	var copiedCleanURLToken: Int = 0
	var historyPresentationToken: Int = 0
	var downloadsPresentationToken: Int = 0
	var libraryPresentationToken: Int = 0

	// Convenience read-through properties backed by cohesive registries
	var activeAttachedHandle: ri_handle? {
		get { tabRuntime.activeAttachedHandle }
		set { tabRuntime.activeAttachedHandle = newValue }
	}
	var attachedHandles: Set<ri_handle> { tabRuntime.attachedHandles }
	var warmWebViewPoolCapacity: Int {
		get { tabRuntime.warmWebViewPoolCapacity }
		set { tabRuntime.warmWebViewPoolCapacity = newValue }
	}
	var warmPooledHandles: [ri_handle] { tabRuntime.warmPooledHandles }
	var activePeek: PeekTabState? {
		get { tabRuntime.activePeek }
		set { tabRuntime.activePeek = newValue }
	}
	var activePeekTabHandle: ri_handle? { tabRuntime.activePeekTabHandle }

	private func invalidateStructureCaches() {
		structureGeneration &+= 1
		visibleTabIDsCache.removeAll(keepingCapacity: true)
	}

	private func ensureIndexes() {
		guard indexesBuiltForGeneration != structureGeneration else { return }
		itemIndexByID.removeAll(keepingCapacity: true)
		spaceIndexByID.removeAll(keepingCapacity: true)
		profileIndexByID.removeAll(keepingCapacity: true)
		splitGroupIndexByID.removeAll(keepingCapacity: true)
		splitMemberIndicesByGroupID.removeAll(keepingCapacity: true)
		visibleTabIDsCache.removeAll(keepingCapacity: true)

		itemIndexByID.reserveCapacity(snapshot.items.count)
		for (idx, item) in snapshot.items.enumerated() {
			itemIndexByID[item.id] = idx
			if let groupID = item.splitGroupID {
				splitMemberIndicesByGroupID[groupID, default: []].append(idx)
			}
		}
		for groupID in Array(splitMemberIndicesByGroupID.keys) {
			splitMemberIndicesByGroupID[groupID]?.sort { lhsIdx, rhsIdx in
				let lhs = snapshot.items[lhsIdx]
				let rhs = snapshot.items[rhsIdx]
				let lo = lhs.splitOrder ?? Int.max
				let ro = rhs.splitOrder ?? Int.max
				if lo != ro { return lo < ro }
				return Self.sortComparator(lhs, rhs)
			}
		}

		spaceIndexByID.reserveCapacity(snapshot.spaces.count)
		for (idx, space) in snapshot.spaces.enumerated() {
			spaceIndexByID[space.id] = idx
		}

		profileIndexByID.reserveCapacity(snapshot.profiles.count)
		for (idx, profile) in snapshot.profiles.enumerated() {
			profileIndexByID[profile.id] = idx
		}

		splitGroupIndexByID.reserveCapacity(snapshot.splitGroups.count)
		for (idx, group) in snapshot.splitGroups.enumerated() {
			splitGroupIndexByID[group.id] = idx
		}

		indexesBuiltForGeneration = structureGeneration
	}

	func setActiveSpaceIDInMemory(_ spaceID: UUID?) {
		guard snapshot.activeSpaceID != spaceID else { return }
		isInPlaceSnapshotMutation = true
		snapshot.activeSpaceID = spaceID
		isInPlaceSnapshotMutation = false
	}

	var activeSpace: SpaceRecord? {
		if let activeSpaceID = snapshot.activeSpaceID,
		   let match = space(for: activeSpaceID) {
			return match
		}
		return snapshot.spaces.first
	}

	var activeProfile: ProfileRecord? {
		guard let activeSpace else { return nil }
		return profile(for: activeSpace.profileID)
	}

	var activeItem: SidebarItemRecord? {
		guard let activeSpace, let activeItemID = activeSpace.activeItemID else { return nil }
		return item(for: activeItemID)
	}

	var activeOmnibarHandle: ri_handle? {
		guard let activeSpace else { return nil }
		return profileRuntime.omnibarHandle(forProfileID: activeSpace.profileID)
	}

	var activeFaviconStore: FaviconStore? {
		guard let activeSpace else { return nil }
		return profileRuntime.faviconStore(forProfileID: activeSpace.profileID)
	}

	var activeHistoryHandle: ri_handle? {
		guard let activeSpace else { return nil }
		return profileRuntime.historyHandle(forProfileID: activeSpace.profileID)
	}

	var isActiveProfileReady: Bool {
		guard let activeSpace else { return false }
		return profileRuntime.isReady(activeSpace.profileID)
	}

	func isProfileReady(_ profileID: UUID) -> Bool {
		profileRuntime.isReady(profileID)
	}

	func profile(for id: UUID) -> ProfileRecord? {
		ensureIndexes()
		guard let idx = profileIndexByID[id] else { return nil }
		return snapshot.profiles[idx]
	}

	func item(for id: UUID) -> SidebarItemRecord? {
		ensureIndexes()
		guard let idx = itemIndexByID[id] else { return nil }
		return snapshot.items[idx]
	}

	func item(forHandle handle: ri_handle) -> SidebarItemRecord? {
		guard let itemID = tabRuntime.itemID(forHandle: handle) else { return nil }
		return item(for: itemID)
	}

	func pageThemeColor(for itemID: UUID) -> NSColor? {
		tabRuntime.runtime(forItemID: itemID)?.pageThemeColor
	}

	func effectiveDisplayURL(for item: SidebarItemRecord) -> String {
		if let provisional = tabRuntime.runtime(forItemID: item.id)?.provisionalURL, !provisional.isEmpty {
			return provisional
		}
		return item.effectiveURL ?? ""
	}

	func space(for id: UUID) -> SpaceRecord? {
		ensureIndexes()
		guard let idx = spaceIndexByID[id] else { return nil }
		return snapshot.spaces[idx]
	}

	func firstSpace(forProfile profileID: UUID) -> SpaceRecord? {
		if let activeSpace, activeSpace.profileID == profileID {
			return activeSpace
		}
		return snapshot.spaces.first(where: { $0.profileID == profileID })
	}

	func updateItemInMemory(_ itemID: UUID, mutate: (inout SidebarItemRecord) -> Void) {
		ensureIndexes()
		guard let index = itemIndexByID[itemID] else { return }
		let before = snapshot.items[index]
		isInPlaceSnapshotMutation = true
		mutate(&snapshot.items[index])
		isInPlaceSnapshotMutation = false
		let after = snapshot.items[index]
		if before.section != after.section
			|| before.spaceID != after.spaceID
			|| before.parentFolderID != after.parentFolderID
			|| before.sortOrder != after.sortOrder
			|| before.isCollapsed != after.isCollapsed
			|| before.splitGroupID != after.splitGroupID
			|| before.splitOrder != after.splitOrder
			|| before.kind != after.kind
			|| before.profileID != after.profileID {
			invalidateStructureCaches()
		}
	}

	func updateSpaceInMemory(_ spaceID: UUID, mutate: (inout SpaceRecord) -> Void) {
		ensureIndexes()
		guard let index = spaceIndexByID[spaceID] else { return }
		let beforeProfileID = snapshot.spaces[index].profileID
		isInPlaceSnapshotMutation = true
		mutate(&snapshot.spaces[index])
		isInPlaceSnapshotMutation = false
		if beforeProfileID != snapshot.spaces[index].profileID {
			invalidateStructureCaches()
		}
	}

	func items(inProfile profileID: UUID) -> [SidebarItemRecord] {
		snapshot.items.filter { $0.profileID == profileID }
	}

	func items(inSpace spaceID: UUID) -> [SidebarItemRecord] {
		snapshot.items.filter { $0.spaceID == spaceID }
	}

	func splitGroup(for id: UUID) -> SplitGroupRecord? {
		ensureIndexes()
		guard let idx = splitGroupIndexByID[id] else { return nil }
		return snapshot.splitGroups[idx]
	}

	func splitGroup(forItem itemID: UUID) -> SplitGroupRecord? {
		guard let groupID = item(for: itemID)?.splitGroupID else { return nil }
		return splitGroup(for: groupID)
	}

	func splitMembers(for groupID: UUID) -> [SidebarItemRecord] {
		ensureIndexes()
		guard let indices = splitMemberIndicesByGroupID[groupID] else { return [] }
		return indices.map { snapshot.items[$0] }
	}

	var activeSplitGroup: SplitGroupRecord? {
		guard let activeItem, let groupID = activeItem.splitGroupID, let group = splitGroup(for: groupID) else {
			return nil
		}
		ensureIndexes()
		return (splitMemberIndicesByGroupID[groupID]?.count ?? 0) >= 2 ? group : nil
	}

	var activeSplitMembers: [SidebarItemRecord] {
		guard let activeSplitGroup else { return [] }
		return splitMembers(for: activeSplitGroup.id)
	}

	var activeSplitItems: [SidebarItemRecord] {
		if let activeSplitGroup {
			return splitMembers(for: activeSplitGroup.id)
		}
		return activeItem.map { [$0] } ?? []
	}

	func updateSplitGroupInMemory(_ groupID: UUID, mutate: (inout SplitGroupRecord) -> Void) {
		ensureIndexes()
		guard let index = splitGroupIndexByID[groupID] else { return }
		isInPlaceSnapshotMutation = true
		mutate(&snapshot.splitGroups[index])
		isInPlaceSnapshotMutation = false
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

	func isPinnedSectionCollapsed(for space: SpaceRecord?) -> Bool {
		guard let space else { return false }
		return snapshot.collapsedPinnedSpaceIDs.contains(space.id)
	}

	func visibleTabIDs(for space: SpaceRecord?, includeCollapsedFolders: Bool = false) -> [UUID] {
		guard let space else { return [] }
		ensureIndexes()
		let key = VisibleTabCacheKey(spaceID: space.id, includeCollapsedFolders: includeCollapsedFolders)
		if let cached = visibleTabIDsCache[key] {
			return cached
		}
		let favorites = containerSiblings(
			profileID: space.profileID,
			section: .favorite,
			spaceID: nil,
			parentFolderID: nil
		).filter { $0.kind == .tab }

		let pinned: [SidebarItemRecord]
		if !includeCollapsedFolders && isPinnedSectionCollapsed(for: space) {
			pinned = []
		} else {
			pinned = tabsInTreeOrder(
				profileID: space.profileID,
				spaceID: space.id,
				section: .pinned,
				includeCollapsedFolders: includeCollapsedFolders
			)
		}

		let today = tabsInTreeOrder(
			profileID: space.profileID,
			spaceID: space.id,
			section: .today,
			includeCollapsedFolders: includeCollapsedFolders
		)

		var ids: [UUID] = []
		ids.reserveCapacity(favorites.count + pinned.count + today.count)
		for item in favorites { ids.append(item.id) }
		for item in pinned { ids.append(item.id) }
		for item in today { ids.append(item.id) }
		visibleTabIDsCache[key] = ids
		return ids
	}

	func displayedTabItems(for space: SpaceRecord?, includeCollapsedFolders: Bool = true) -> [SidebarItemRecord] {
		visibleTabIDs(for: space, includeCollapsedFolders: includeCollapsedFolders).compactMap { item(for: $0) }
	}

	func orderedLiveTabHandles(forProfile profileID: UUID) -> [ri_handle] {
		var handles: [ri_handle] = []
		var seen: Set<ri_handle> = []

		let profileSpaces = snapshot.spaces
			.filter { $0.profileID == profileID }
			.sorted { lhs, rhs in
				if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
				return lhs.createdAt < rhs.createdAt
			}
		for space in profileSpaces {
			for tab in displayedTabItems(for: space, includeCollapsedFolders: true) {
				if let handle = tabRuntime.handle(forItemID: tab.id), seen.insert(handle).inserted {
					handles.append(handle)
				}
			}
		}
		for runtime in tabRuntime.allRuntimes where runtime.profileID == profileID {
			if seen.insert(runtime.handle).inserted {
				handles.append(runtime.handle)
			}
		}
		return handles
	}

	func sidebarSpaces() -> [SidebarSpaceItem] {
		let profilesByID = Dictionary(uniqueKeysWithValues: snapshot.profiles.map { ($0.id, $0) })
		let currentSpaceID = activeSpace?.id
		return snapshot.spaces.map { space in
			SidebarSpaceItem(
				id: space.id,
				profileID: space.profileID,
				profileName: profilesByID[space.profileID]?.name ?? "Profile",
				name: space.name,
				iconName: space.iconName,
				theme: space.theme,
				isActive: space.id == currentSpaceID
			)
		}
	}

	/// Resolves the favicon for an item directly from the bounded per-profile
	/// `FaviconStore` (with a strictly live-tab override while loaded), avoiding
	/// any unbounded per-item shadow image cache.
	func resolvedFavicon(for item: SidebarItemRecord) -> NSImage? {
		guard item.kind == .tab else { return nil }
		if let runtime = tabRuntime.runtime(forItemID: item.id),
		   let liveIcon = runtime.liveFavicon {
			return liveIcon
		}
		let pageURL = effectiveDisplayURL(for: item)
		guard let favStore = profileRuntime.faviconStore(forProfileID: item.profileID),
		      !pageURL.isEmpty,
		      pageURL != "about:blank" else {
			return nil
		}
		return favStore.image(forPageURL: pageURL, allowOriginFallback: true)
	}

	func sidebarFavorites(
		for space: SpaceRecord?,
		recoveryStates: [UUID: TabRecoveryState] = [:]
	) -> [SidebarFavoriteItem] {
		guard let space else { return [] }
		return containerSiblings(
			profileID: space.profileID,
			section: .favorite,
			spaceID: nil,
			parentFolderID: nil
		)
		.filter { $0.kind == .tab }
		.map { item in
			let runtime = tabRuntime.runtime(forItemID: item.id)
			return SidebarFavoriteItem(
				id: item.id,
				title: item.displayTitle,
				urlString: item.effectiveURL ?? "",
				anchorURL: item.anchorURL,
				favicon: resolvedFavicon(for: item),
				iconName: item.iconName,
				isLive: runtime != nil,
				isAwayFromAnchor: item.isAwayFromAnchor,
				isUnread: item.isUnread,
				badgeText: item.badgeText,
				isSleeping: item.isSleeping,
				isAudible: runtime?.isAudible ?? false,
				isMuted: runtime?.isMuted ?? item.isMuted,
				recoveryState: recoveryStates[item.id] ?? .healthy
			)
		}
	}

	func sidebarTreeNodes(
		for space: SpaceRecord?,
		section: SidebarSection,
		recoveryStates: [UUID: TabRecoveryState] = [:]
	) -> [SidebarTreeNode] {
		guard let space, section == .pinned || section == .today else { return [] }
		let sectionItems = snapshot.items
			.filter {
				$0.profileID == space.profileID
					&& $0.spaceID == space.id
					&& $0.section == section
			}
			.sorted(by: Self.sortComparator)
		let childrenByParent = Dictionary(grouping: sectionItems, by: \.parentFolderID)
		var visited: Set<UUID> = []

		func buildNodes(parentID: UUID?, depth: Int) -> [SidebarTreeNode] {
			guard let children = childrenByParent[parentID] else { return [] }
			var result: [SidebarTreeNode] = []
			for item in children {
				guard visited.insert(item.id).inserted else { continue }
				let childNodes = item.kind == .folder ? buildNodes(parentID: item.id, depth: depth + 1) : []
				let runtime = item.kind == .tab ? tabRuntime.runtime(forItemID: item.id) : nil
				result.append(
					SidebarTreeNode(
						id: item.id,
						kind: item.kind,
						title: item.displayTitle,
						customTitle: item.customTitle,
						urlString: item.effectiveURL,
						anchorURL: item.anchorURL,
						favicon: resolvedFavicon(for: item),
						iconName: item.iconName,
						colorTintHex: item.colorTintHex,
						isCollapsed: item.isCollapsed,
						isLive: item.kind == .tab && runtime != nil,
						isAwayFromAnchor: item.isAwayFromAnchor,
						isSleeping: item.kind == .tab && item.isSleeping,
						isAudible: runtime?.isAudible ?? false,
						isMuted: runtime?.isMuted ?? item.isMuted,
						recoveryState: item.kind == .tab ? (recoveryStates[item.id] ?? .healthy) : .healthy,
						depth: depth,
						section: section,
						splitGroupID: item.splitGroupID,
						splitOrder: item.splitOrder,
						createdAt: item.createdAt,
						lastActiveAt: item.lastActiveAt,
						children: childNodes
					)
				)
			}
			return result
		}

		return buildNodes(parentID: nil, depth: 0)
	}

	func sidebarActiveSelectionUpdate(
		animated: Bool = true,
		activeSitePermissions: [SitePermissionRecord] = [],
		commandBarFocusTarget: CommandBarFocusTarget = .none
	) -> SidebarActiveSelectionUpdate {
		let space = activeSpace
		let currentItem = activeItem
		let currentItemID = currentItem?.id
		let activeRuntime = currentItemID.flatMap { tabRuntime.runtime(forItemID: $0) }
		let activeHandle = activeRuntime?.handle
		let locationURL = currentItem.map { effectiveDisplayURL(for: $0) } ?? ""
		let activeSiteOrigin = URLCleaner.normalizedOrigin(for: locationURL)
		let resolvedSitePermissions = activeSiteOrigin == nil ? [] : activeSitePermissions
		let activeGroup = activeSplitGroup
		let isInSplitView = activeGroup != nil
		var selectedIDs = Set(activeSplitItems.map(\.id))
		if let currentItemID {
			selectedIDs.insert(currentItemID)
		}
		let canCreateSplit = isActiveProfileReady
			&& space != nil
			&& currentItem?.section != .favorite
			&& (activeGroup.map { splitMembers(for: $0.id).count < SplitGroupRecord.maxPaneCount } ?? true)

		return SidebarActiveSelectionUpdate(
			activeItemID: currentItemID,
			activeSelectedItemIDs: selectedIDs,
			hasActiveLiveTab: activeHandle != nil,
			isActiveTabDevToolsOpen: activeHandle != nil && isActiveTabDevToolsOpen,
			isActiveTabInSplitView: isInSplitView,
			canCreateSplit: canCreateSplit,
			activeSpace: space,
			activeSiteOrigin: activeSiteOrigin,
			activeSitePermissions: resolvedSitePermissions,
			locationURL: locationURL,
			locationFavicon: currentItem.flatMap { resolvedFavicon(for: $0) },
			canGoBack: activeRuntime?.canGoBack ?? false,
			canGoForward: activeRuntime?.canGoForward ?? false,
			isLoading: activeRuntime?.isLoading ?? false,
			loadProgress: activeRuntime?.loadProgress ?? 0,
			zoomFactor: activeRuntime?.zoomFactor ?? 1.0,
			commandBarFocusTarget: commandBarFocusTarget,
			isDeveloperModeEnabled: isDeveloperModeEnabled,
			isCapturingPage: isCapturingPage,
			activeSecurityInfo: activeHandle != nil ? activeSecurityInfo : nil,
			animated: animated
		)
	}

	func sidebarSnapshot(
		animated: Bool = true,
		recoveryStates: [UUID: TabRecoveryState] = [:],
		activeSitePermissions: [SitePermissionRecord] = [],
		canUndoWorkspace: Bool = false,
		undoActionName: String? = nil,
		commandBarFocusTarget: CommandBarFocusTarget = .none,
		showFullURLInToolbar: Bool = false,
		hapticFeedbackOnReorder: Bool = true
	) -> SidebarSnapshot {
		let space = activeSpace
		let profile = activeProfile ?? snapshot.profiles.first
		let currentItem = activeItem
		let currentItemID = currentItem?.id
		let activeRuntime = currentItemID.flatMap { tabRuntime.runtime(forItemID: $0) }
		let activeHandle = activeRuntime?.handle
		let locationURL = currentItem.map { effectiveDisplayURL(for: $0) } ?? ""
		let activeSiteOrigin = URLCleaner.normalizedOrigin(for: locationURL)
		let recentArchives: [ArchiveRecord]
		let profileDownloads: [DownloadRecord]
		let resolvedSitePermissions: [SitePermissionRecord]
		if let profileID = profile?.id {
			recentArchives = streams.archives(forProfile: profileID)
			profileDownloads = streams.downloads(forProfile: profileID)
			resolvedSitePermissions = activeSiteOrigin == nil ? [] : activeSitePermissions
		} else {
			recentArchives = []
			profileDownloads = []
			resolvedSitePermissions = []
		}

		let isInSplitView = activeSplitGroup.map { splitMembers(for: $0.id).count >= 2 } ?? false
		var selectedIDs = Set(activeSplitItems.map(\.id))
		if let currentItemID {
			selectedIDs.insert(currentItemID)
		}
		return SidebarSnapshot(
			activeItemID: currentItemID,
			activeSelectedItemIDs: selectedIDs,
			hasActiveLiveTab: activeHandle != nil,
			isActiveTabDevToolsOpen: activeHandle != nil && isActiveTabDevToolsOpen,
			isActiveTabInSplitView: isInSplitView,
			canCreateSplit: isActiveProfileReady && space != nil && activeItem?.section != .favorite && (activeSplitGroup.map { splitMembers(for: $0.id).count < SplitGroupRecord.maxPaneCount } ?? true),
			activeSpace: space,
			activeProfile: activeProfile,
			spaces: sidebarSpaces(),
			profiles: snapshot.profiles,
			activeSpaceID: space?.id,
			activeTheme: space?.theme ?? .default,
			favorites: sidebarFavorites(for: space, recoveryStates: recoveryStates),
			pinnedNodes: sidebarTreeNodes(for: space, section: .pinned, recoveryStates: recoveryStates),
			todayNodes: sidebarTreeNodes(for: space, section: .today, recoveryStates: recoveryStates),
			splitOrientationsByGroupID: Dictionary(uniqueKeysWithValues: snapshot.splitGroups.map { ($0.id, $0.orientation) }),
			isPinnedSectionCollapsed: isPinnedSectionCollapsed(for: space),
			workspaceItems: snapshot.items,
			recentArchives: recentArchives,
			downloads: profileDownloads,
			activeSiteOrigin: activeSiteOrigin,
			activeSitePermissions: resolvedSitePermissions,
			dismissedStackDownloadIDs: streams.dismissedStackDownloadIDs,
			canUndoWorkspace: canUndoWorkspace,
			undoActionName: undoActionName,
			locationURL: locationURL,
			locationFavicon: currentItem.flatMap { resolvedFavicon(for: $0) },
			canGoBack: activeRuntime?.canGoBack ?? false,
			canGoForward: activeRuntime?.canGoForward ?? false,
			isLoading: activeRuntime?.isLoading ?? false,
			loadProgress: activeRuntime?.loadProgress ?? 0,
			zoomFactor: activeRuntime?.zoomFactor ?? 1.0,
			copiedCleanURLToken: copiedCleanURLToken,
			historyPresentationToken: historyPresentationToken,
			downloadsPresentationToken: downloadsPresentationToken,
			libraryPresentationToken: libraryPresentationToken,
			commandBarFocusTarget: commandBarFocusTarget,
			showFullURLInToolbar: showFullURLInToolbar,
			hapticFeedbackOnReorder: hapticFeedbackOnReorder,
			isDeveloperModeEnabled: isDeveloperModeEnabled,
			isCapturingPage: isCapturingPage,
			activeSecurityInfo: activeHandle != nil ? activeSecurityInfo : nil,
			animated: animated
		)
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

	private func tabsInTreeOrder(
		profileID: UUID,
		spaceID: UUID,
		section: SidebarSection,
		includeCollapsedFolders: Bool = true
	) -> [SidebarItemRecord] {
		let sectionItems = snapshot.items
			.filter { $0.profileID == profileID && $0.spaceID == spaceID && $0.section == section }
			.sorted(by: Self.sortComparator)
		let childrenByParent = Dictionary(grouping: sectionItems, by: \.parentFolderID)

		var result: [SidebarItemRecord] = []
		var visited: Set<UUID> = []

		func appendChildren(of parentID: UUID?) {
			guard let children = childrenByParent[parentID] else { return }
			for child in children {
				guard visited.insert(child.id).inserted else { continue }
				if child.kind == .tab {
					result.append(child)
				} else if includeCollapsedFolders || !child.isCollapsed {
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
