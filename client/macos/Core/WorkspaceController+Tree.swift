import Foundation

extension WorkspaceController {
	// MARK: - Item Activation, Tree & Split Group Mutations

	struct ItemActivationModelUpdate {
		let item: SidebarItemRecord
		let targetSpace: SpaceRecord
		let didChangeSpace: Bool
		let previousActiveItemID: UUID?
	}

	func activateItemInModel(
		_ itemID: UUID,
		originatingWindowID: WindowID? = nil
	) -> ItemActivationModelUpdate? {
		guard let item = state.item(for: itemID), item.kind == .tab else { return nil }
		let targetSpace: SpaceRecord?
		if item.section == .favorite {
			if let current = state.activeSpace, current.profileID == item.profileID {
				targetSpace = current
			} else {
				targetSpace = state.firstSpace(forProfile: item.profileID)
			}
		} else {
			targetSpace = item.spaceID.flatMap { state.space(for: $0) }
		}
		guard let targetSpace else { return nil }

		let didChangeSpace = state.activeSpace?.id != targetSpace.id
		let previousActiveItemID = state.activeItem?.id
		let activeTimestamp = now()
		if didChangeSpace {
			state.setActiveSpaceIDInMemory(targetSpace.id)
		}
		var touchedItemIDs: [UUID] = [item.id]
		if let previousActiveItemID, previousActiveItemID != item.id {
			state.updateItemInMemory(previousActiveItemID) { $0.lastActiveAt = activeTimestamp }
			touchedItemIDs.append(previousActiveItemID)
		}
		state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = item.id }
		state.updateItemInMemory(item.id) { $0.lastActiveAt = activeTimestamp }
		scheduleActivationPersistence(
			activeSpaceID: didChangeSpace ? targetSpace.id : nil,
			activeItemSpaceID: targetSpace.id,
			activeItemID: item.id,
			lastActiveItemIDs: touchedItemIDs,
			at: activeTimestamp
		)
		emitDelta(
			WorkspaceDelta(
				kind: .activationChanged(spaceID: targetSpace.id, activeItemID: item.id),
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: didChangeSpace,
				changedProfileIDs: [],
				changedSpaceIDs: [targetSpace.id],
				changedItemIDs: Set(touchedItemIDs),
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
		return ItemActivationModelUpdate(
			item: item,
			targetSpace: targetSpace,
			didChangeSpace: didChangeSpace,
			previousActiveItemID: previousActiveItemID
		)
	}

	@discardableResult
	func renameItem(
		_ itemID: UUID,
		customTitle: String?,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let item = state.item(for: itemID) else { return false }
		let normalized: String?
		if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			normalized = customTitle
		} else {
			normalized = nil
		}
		guard item.customTitle != normalized else { return false }
		try performUndoableMutation(
			actionName: "Rename Tab",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.renameItem(itemID: itemID, customTitle: customTitle)
		}
		return true
	}

	@discardableResult
	func renameFolder(
		_ folderID: UUID,
		title: String,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try performUndoableMutation(
			actionName: "Rename Folder",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			if folder.customTitle != nil {
				try store.renameItem(itemID: folderID, customTitle: nil)
			}
			try store.updateFolderAppearance(
				itemID: folderID,
				title: title,
				iconName: folder.iconName,
				colorTintHex: folder.colorTintHex
			)
		}
		return true
	}

	@discardableResult
	func updateFolderAppearance(
		_ folderID: UUID,
		title: String? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil,
		overrideColorTint: Bool = false,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		let resolvedTitle = title ?? folder.title
		let resolvedIcon = iconName ?? folder.iconName
		let resolvedTint = overrideColorTint ? colorTintHex : (colorTintHex ?? folder.colorTintHex)
		try performUndoableMutation(
			actionName: "Edit Folder",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.updateFolderAppearance(
				itemID: folderID,
				title: resolvedTitle,
				iconName: resolvedIcon,
				colorTintHex: resolvedTint
			)
		}
		return true
	}

	@discardableResult
	func updateItemIcon(
		_ itemID: UUID,
		iconName: String?,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let item = state.item(for: itemID) else { return false }
		let normalized = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolved = (normalized?.isEmpty == false) ? normalized : nil
		guard item.iconName != resolved else { return false }
		try performUndoableMutation(
			actionName: "Change Icon",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.setItemIcon(itemID: itemID, iconName: iconName)
		}
		return true
	}

	@discardableResult
	func setItemAnchorURL(
		_ itemID: UUID,
		anchorURL: String,
		originatingWindowID: WindowID? = nil
	) throws -> String? {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else {
			return nil
		}
		guard let resolvedURL = EditPinnedURLModalView.validatedURL(anchorURL),
		      resolvedURL != item.anchorURL else {
			return nil
		}
		try performUndoableMutation(
			actionName: "Edit URL",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.setItemAnchorURL(itemID: itemID, anchorURL: resolvedURL)
		}
		return resolvedURL
	}

	@discardableResult
	func replaceItemAnchorURL(
		_ itemID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> String? {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned,
		      let current = item.currentURL,
		      !current.isEmpty,
		      current != item.anchorURL else {
			return nil
		}
		try performUndoableMutation(
			actionName: "Replace Anchor URL",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.replaceAnchorURL(itemID: itemID)
		}
		return current
	}

	@discardableResult
	func toggleFolderCollapsed(
		_ folderID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return false }
		let nextCollapsed = !folder.isCollapsed
		try store.setFolderCollapsed(itemID: folderID, isCollapsed: nextCollapsed)
		state.updateItemInMemory(folderID) { $0.isCollapsed = nextCollapsed }
		emitDelta(
			WorkspaceDelta(
				kind: .treeMutated,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: folder.spaceID.map { [$0] } ?? [],
				changedItemIDs: [folderID],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
		return true
	}

	@discardableResult
	func togglePinnedSectionCollapsed(
		_ spaceID: UUID,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard state.space(for: spaceID) != nil else { return false }
		var collapsedIDs = state.snapshot.collapsedPinnedSpaceIDs
		if collapsedIDs.contains(spaceID) {
			collapsedIDs.remove(spaceID)
		} else {
			collapsedIDs.insert(spaceID)
		}
		try store.setCollapsedPinnedSpaceIDs(collapsedIDs)
		state.snapshot.collapsedPinnedSpaceIDs = collapsedIDs
		emitDelta(
			WorkspaceDelta(
				kind: .treeMutated,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: [spaceID],
				changedItemIDs: [],
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
		return true
	}

	@discardableResult
	func setAllFoldersCollapsed(
		_ collapsed: Bool,
		inSpaceID spaceID: UUID? = nil,
		originatingWindowID: WindowID? = nil
	) throws -> Bool {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else { return false }
		let folders = state.snapshot.items.filter {
			$0.spaceID == targetSpaceID && $0.kind == .folder && $0.isCollapsed != collapsed
		}
		guard !folders.isEmpty else { return false }
		try store.withTransaction {
			for folder in folders {
				try store.setFolderCollapsed(itemID: folder.id, isCollapsed: collapsed)
			}
		}
		for folder in folders {
			state.updateItemInMemory(folder.id) { $0.isCollapsed = collapsed }
		}
		emitDelta(
			WorkspaceDelta(
				kind: .treeMutated,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: [targetSpaceID],
				changedItemIDs: Set(folders.map(\.id)),
				changedSplitGroupIDs: [],
				touchedArchives: false,
				actionName: nil
			)
		)
		return true
	}

	@discardableResult
	func createFolder(
		title: String = "New Folder",
		section: SidebarSection = .pinned,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		iconName: String = "folder",
		colorTintHex: String? = nil,
		insertAtTop: Bool = false,
		originatingWindowID: WindowID? = nil
	) throws -> SidebarItemRecord? {
		guard let targetSpace = spaceID.flatMap({ state.space(for: $0) }) ?? state.activeSpace else {
			return nil
		}
		let resolvedSection: SidebarSection = (section == .favorite) ? .pinned : section
		let siblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: resolvedSection,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID
		)
		let sortOrder = insertAtTop ? 0 : siblings.count
		let folder = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID,
			section: resolvedSection,
			kind: .folder,
			title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "New Folder" : title,
			iconName: iconName,
			colorTintHex: colorTintHex,
			isCollapsed: false,
			sortOrder: sortOrder,
			createdAt: now(),
			lastActiveAt: now()
		)
		try performUndoableMutation(
			actionName: "New Folder",
			originatingWindowID: originatingWindowID,
			deltaKind: .treeMutated
		) {
			try store.insertItem(folder)
			if insertAtTop {
				try store.moveItem(
					itemID: folder.id,
					toSection: resolvedSection,
					spaceID: targetSpace.id,
					parentFolderID: parentFolderID,
					index: 0
				)
			}
		}
		return state.item(for: folder.id) ?? folder
	}

	@discardableResult
	func createSplitGroup(
		itemIDs: [UUID],
		anchorItemID: UUID,
		orientation: SplitOrientation = .horizontal,
		actionName: String = "Create Split View",
		originatingWindowID: WindowID? = nil
	) throws -> SplitGroupRecord {
		try performUndoableMutation(
			actionName: actionName,
			originatingWindowID: originatingWindowID,
			deltaKind: .splitMutated
		) {
			try store.createSplitGroup(
				itemIDs: itemIDs,
				orientation: orientation,
				anchorItemID: anchorItemID
			)
		}
	}

	@discardableResult
	func updateSplitRatios(
		groupID: UUID,
		ratios: [Double],
		originatingWindowID: WindowID? = nil
	) throws -> SplitGroupRecord {
		let updated = try store.updateSplitRatios(groupID: groupID, ratios: ratios)
		state.updateSplitGroupInMemory(groupID) { $0.ratios = updated.ratios }
		emitDelta(
			WorkspaceDelta(
				kind: .splitMutated,
				originatingWindowID: originatingWindowID,
				activeSpaceChanged: false,
				changedProfileIDs: [],
				changedSpaceIDs: [],
				changedItemIDs: [],
				changedSplitGroupIDs: [groupID],
				touchedArchives: false,
				actionName: nil
			)
		)
		return updated
	}
}
