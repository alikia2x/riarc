import Foundation

extension WorkspaceController {
	// MARK: - Profile & Space Mutations

	@discardableResult
	func createProfile(
		name: String,
		engineKey: String? = nil,
		originatingWindowID: WindowID? = nil
	) throws -> ProfileRecord {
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
		try reloadSnapshot(emitDelta: true, originatingWindowID: originatingWindowID)
		return record
	}

	func renameProfile(
		_ profileID: UUID,
		name: String,
		originatingWindowID: WindowID? = nil
	) throws {
		try store.renameProfile(id: profileID, name: name)
		try reloadSnapshot(emitDelta: true, originatingWindowID: originatingWindowID)
	}

	@discardableResult
	func createSpace(
		profileID: UUID,
		name: String,
		iconName: String = "sparkles",
		theme: SpaceTheme = .default,
		originatingWindowID: WindowID? = nil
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
		try performUndoableMutation(
			actionName: "Create Space",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.createSpace(record)
		}
		return state.space(for: record.id) ?? record
	}

	struct SpaceSwitchOutcome {
		let didChange: Bool
		let previousProfileID: UUID?
		let nextSpace: SpaceRecord
	}

	func switchActiveSpace(
		_ spaceID: UUID,
		originatingWindowID: WindowID? = nil
	) -> SpaceSwitchOutcome? {
		guard let nextSpace = state.space(for: spaceID) else { return nil }
		if state.snapshot.activeSpaceID == spaceID {
			return SpaceSwitchOutcome(didChange: false, previousProfileID: nextSpace.profileID, nextSpace: nextSpace)
		}
		let previousProfileID = state.activeSpace?.profileID
		state.setActiveSpaceIDInMemory(spaceID)
		scheduleActivationPersistence(activeSpaceID: spaceID)
		emitDelta(
			WorkspaceDelta(
				kind: .activationChanged(spaceID: spaceID, activeItemID: nextSpace.activeItemID),
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: true,
				changedProfileIDs: [],
				changedSpaceIDs: [spaceID],
				changedItemIDs: [],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
		return SpaceSwitchOutcome(didChange: true, previousProfileID: previousProfileID, nextSpace: nextSpace)
	}

	@discardableResult
	func renameSpace(
		_ spaceID: UUID,
		name: String,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		guard space.name != trimmed else { return false }
		space.name = trimmed
		try performUndoableMutation(
			actionName: "Rename Space",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.updateSpace(space)
		}
		return true
	}

	@discardableResult
	func updateSpaceTheme(
		_ spaceID: UUID,
		theme: SpaceTheme,
		iconName: String? = nil,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let resolvedIcon = iconName ?? space.iconName
		guard space.theme != theme || space.iconName != resolvedIcon else { return false }
		space.theme = theme
		space.iconName = resolvedIcon
		try performUndoableMutation(
			actionName: "Change Space Theme",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.updateSpace(space)
		}
		return true
	}

	struct SpaceProfileReassignment {
		let oldProfileID: UUID
		let spaceItems: [SidebarItemRecord]
	}

	func reassignSpaceProfile(
		_ spaceID: UUID,
		to profileID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> SpaceProfileReassignment? {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldProfileID = space.profileID
		guard oldProfileID != profileID else { return nil }
		let spaceItems = state.items(inSpace: spaceID)
		space.activeItemID = nil
		space.profileID = profileID

		try performUndoableMutation(
			actionName: "Change Space Profile",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.updateSpace(space)
		}
		return SpaceProfileReassignment(oldProfileID: oldProfileID, spaceItems: spaceItems)
	}

	@discardableResult
	func reorderSpaces(
		orderedSpaceIDs: [UUID],
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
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
		guard sanitized != existingIDs else { return false }
		try performUndoableMutation(
			actionName: "Reorder Spaces",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.reorderSpaces(profileID: nil, orderedSpaceIDs: sanitized)
		}
		return true
	}

	struct SpaceDeletionResult {
		let itemsBeforeDelete: [SidebarItemRecord]
		let archivedRecords: [ArchiveRecord]
	}

	func deleteSpace(
		_ spaceID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> SpaceDeletionResult {
		guard state.space(for: spaceID) != nil else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let itemsBeforeDelete = state.items(inSpace: spaceID)
		let preExistingSpaceArchives = try store.loadArchives(spaceID: spaceID)
		let archivedRecords = try performUndoableMutation(
			actionName: "Delete Space",
			originatingWindowID: originatingWindowID,
			touchesArchives: true,
			beforeArchives: preExistingSpaceArchives,
			deltaKind: .spaceMutated
		) {
			let records = try store.deleteSpace(id: spaceID, archivedAt: now())
			let detachedPreExisting = preExistingSpaceArchives.map { record -> ArchiveRecord in
				var copy = record
				copy.spaceID = nil
				return copy
			}
			return (records, detachedPreExisting + records)
		}
		return SpaceDeletionResult(itemsBeforeDelete: itemsBeforeDelete, archivedRecords: archivedRecords)
	}

	@discardableResult
	func turnFolderIntoSpace(
		_ folderID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> SpaceRecord? {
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
		try performUndoableMutation(
			actionName: "Turn Folder into Space",
			originatingWindowID: originatingWindowID,
			deltaKind: .spaceMutated
		) {
			try store.turnFolderIntoSpaceTransaction(
				folderID: folder.id,
				newSpace: newSpace,
				directChildIDs: directChildren.map(\.id)
			)
			try store.setActiveSpace(id: newSpace.id)
		}
		return state.space(for: newSpace.id) ?? newSpace
	}

	@discardableResult
	func exportSpaceIntoFolder(
		_ sourceSpaceID: UUID,
		targetSpaceID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> SidebarItemRecord? {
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

		try performUndoableMutation(
			actionName: "Export Space to Folder",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.insertSubtreeTransaction(root: rootFolder, descendants: descendants)
		}
		return state.item(for: rootFolder.id) ?? rootFolder
	}
}
