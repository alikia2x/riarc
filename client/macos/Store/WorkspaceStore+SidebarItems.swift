import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Sidebar Items

	func insertItem(_ item: SidebarItemRecord) throws {
		try withTransaction {
			try validateItemContainer(
				itemID: item.id,
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				isFolder: item.kind == .folder
			)
			try insertItemRow(item)
		}
	}

	func insertSubtreeTransaction(
		root: SidebarItemRecord,
		descendants: [SidebarItemRecord],
		targetIndex: Int? = nil
	) throws {
		try withTransaction {
			try validateItemContainer(
				itemID: root.id,
				profileID: root.profileID,
				section: root.section,
				spaceID: root.spaceID,
				parentFolderID: root.parentFolderID,
				isFolder: root.kind == .folder
			)
			try insertItemRow(root)

			for child in descendants {
				try validateItemContainer(
					itemID: child.id,
					profileID: child.profileID,
					section: child.section,
					spaceID: child.spaceID,
					parentFolderID: child.parentFolderID,
					isFolder: child.kind == .folder
				)
				try insertItemRow(child)
			}

			if let targetIndex {
				try moveItem(
					itemID: root.id,
					toSection: root.section,
					spaceID: root.spaceID,
					parentFolderID: root.parentFolderID,
					index: targetIndex
				)
			}
		}
	}

	func turnFolderIntoSpaceTransaction(
		folderID: UUID,
		newSpace: SpaceRecord,
		directChildIDs: [UUID]
	) throws {
		try withTransaction {
			guard let folder = try fetchItem(id: folderID) else {
				throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
			}
			guard folder.kind == .folder, folder.section == .pinned else {
				throw WorkspaceStoreError.invalidContainer(
					"Only pinned folders can be converted into a Space."
				)
			}
			guard folder.profileID == newSpace.profileID else {
				throw WorkspaceStoreError.invalidContainer(
					"New Space profile must match folder profile."
				)
			}

			try insertSpaceRow(newSpace)

			for (index, childID) in directChildIDs.enumerated() {
				try moveItem(
					itemID: childID,
					toSection: .pinned,
					spaceID: newSpace.id,
					parentFolderID: nil,
					index: index
				)
			}

			try deleteItem(itemID: folderID)
		}
	}

	func updateNavigation(
		itemID: UUID,
		currentURL: String?,
		title: String? = nil,
		lastActiveAt: Date? = Date()
	) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				UPDATE sidebar_items
				SET current_url = ?, title = COALESCE(?, title), last_active_at = ?
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: currentURL)
			bindString(stmt, index: 2, value: title)
			bindDate(stmt, index: 3, value: lastActiveAt)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func updateLastActiveAt(itemID: UUID, at date: Date) throws {
		onWrite?("updateLastActiveAt")
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET last_active_at = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindDate(stmt, index: 1, value: date)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func setTabSleeping(itemID: UUID, isSleeping: Bool, savedScroll: SavedScrollPosition?) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .tab else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a tab.")
			}
			let stmt = try prepare(
				"UPDATE sidebar_items SET is_sleeping = ?, saved_scroll_x = ?, saved_scroll_y = ? WHERE id = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isSleeping)
			bindDouble(stmt, index: 2, value: savedScroll?.x)
			bindDouble(stmt, index: 3, value: savedScroll?.y)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
		}
	}

	func setTabMuted(itemID: UUID, isMuted: Bool) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .tab else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a tab.")
			}
			let stmt = try prepare("UPDATE sidebar_items SET is_muted = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isMuted)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
		}
	}

	func resetToAnchor(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET current_url = anchor_url WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func replaceAnchorURL(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				UPDATE sidebar_items
				SET anchor_url = CASE
					WHEN current_url IS NOT NULL AND current_url != '' THEN current_url
					ELSE anchor_url
				END
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func setItemAnchorURL(itemID: UUID, anchorURL: String?) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET anchor_url = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: anchorURL)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func setItemIcon(itemID: UUID, iconName: String?) throws {
		let normalized: String?
		if let iconName, !iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			normalized = iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		} else {
			normalized = nil
		}
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET icon_name = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: normalized)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func renameItem(itemID: UUID, customTitle: String?) throws {
		let normalized: String?
		if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			normalized = customTitle
		} else {
			normalized = nil
		}
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET custom_title = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: normalized)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func updateFolderAppearance(
		itemID: UUID,
		title: String,
		iconName: String?,
		colorTintHex: String?
	) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .folder else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a folder.")
			}
			let stmt = try prepare(
				"UPDATE sidebar_items SET title = ?, icon_name = ?, color_tint_hex = ? WHERE id = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: title)
			bindString(stmt, index: 2, value: iconName)
			bindString(stmt, index: 3, value: colorTintHex)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
		}
	}

	func setFolderCollapsed(itemID: UUID, isCollapsed: Bool) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .folder else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a folder.")
			}
			let stmt = try prepare("UPDATE sidebar_items SET is_collapsed = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isCollapsed)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
		}
	}

	func moveItem(
		itemID: UUID,
		toSection targetSection: SidebarSection,
		spaceID targetSpaceID: UUID?,
		parentFolderID targetParentFolderID: UUID?,
		index: Int? = nil,
		targetProfileID: UUID? = nil
	) throws {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}

			let resolvedTargetProfileID: UUID
			if targetSection == .favorite {
				resolvedTargetProfileID = targetProfileID ?? item.profileID
				if resolvedTargetProfileID != item.profileID {
					let profileCheckStmt = try prepare("SELECT 1 FROM profiles WHERE id = ?;")
					defer { sqlite3_finalize(profileCheckStmt) }
					bindUUID(profileCheckStmt, index: 1, value: resolvedTargetProfileID)
					let profileRC = sqlite3_step(profileCheckStmt)
					guard profileRC == SQLITE_ROW else {
						if profileRC == SQLITE_DONE {
							throw WorkspaceStoreError.notFound("profile \(resolvedTargetProfileID.uuidString)")
						}
						throw lastSQLiteError()
					}
				}
			} else if let targetSpaceID {
				guard let ownerProfileID = try spaceProfileID(id: targetSpaceID) else {
					throw WorkspaceStoreError.notFound("space \(targetSpaceID.uuidString)")
				}
				if let explicitProfileID = targetProfileID, explicitProfileID != ownerProfileID {
					throw WorkspaceStoreError.invalidContainer("Space \(targetSpaceID.uuidString) belongs to a different profile.")
				}
				resolvedTargetProfileID = ownerProfileID
			} else {
				resolvedTargetProfileID = targetProfileID ?? item.profileID
			}

			try validateItemContainer(
				itemID: itemID,
				profileID: resolvedTargetProfileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				isFolder: item.kind == .folder
			)

			let isCrossProfile = item.profileID != resolvedTargetProfileID
			let sameContainer = !isCrossProfile
				&& item.section == targetSection
				&& item.spaceID == targetSpaceID
				&& item.parentFolderID == targetParentFolderID

			let movedSubtreeIDs = item.kind == .folder ? try collectSubtreeIDs(rootID: itemID) : [itemID]
			if item.splitGroupID != nil {
				try detachItemFromSplitGroupRow(itemID: itemID)
			}
			if item.kind == .folder && (isCrossProfile || item.section != targetSection || item.spaceID != targetSpaceID) {
				for childID in movedSubtreeIDs.dropFirst() {
					if try fetchItem(id: childID)?.splitGroupID != nil {
						try detachItemFromSplitGroupRow(itemID: childID)
					}
				}
			}

			let sourceSiblings = try containerItemIDs(
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				excluding: itemID
			)

			var targetSiblings = sameContainer ? sourceSiblings : try containerItemIDs(
				profileID: resolvedTargetProfileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				excluding: itemID
			)

			let insertionIndex = max(0, min(index ?? targetSiblings.count, targetSiblings.count))
			targetSiblings.insert(itemID, at: insertionIndex)

			if isCrossProfile {
				let updateStmt = try prepare(
					"""
					UPDATE sidebar_items
					SET profile_id = ?, section = ?, space_id = ?, parent_folder_id = ?,
					    is_sleeping = 0, saved_scroll_x = NULL, saved_scroll_y = NULL
					WHERE id = ?;
					"""
				)
				defer { sqlite3_finalize(updateStmt) }
				bindUUID(updateStmt, index: 1, value: resolvedTargetProfileID)
				bindString(updateStmt, index: 2, value: targetSection.rawValue)
				bindUUID(updateStmt, index: 3, value: targetSpaceID)
				bindUUID(updateStmt, index: 4, value: targetParentFolderID)
				bindUUID(updateStmt, index: 5, value: itemID)
				try stepDone(updateStmt)
			} else {
				let updateStmt = try prepare(
					"UPDATE sidebar_items SET section = ?, space_id = ?, parent_folder_id = ? WHERE id = ?;"
				)
				defer { sqlite3_finalize(updateStmt) }
				bindString(updateStmt, index: 1, value: targetSection.rawValue)
				bindUUID(updateStmt, index: 2, value: targetSpaceID)
				bindUUID(updateStmt, index: 3, value: targetParentFolderID)
				bindUUID(updateStmt, index: 4, value: itemID)
				try stepDone(updateStmt)
			}

			if item.kind == .folder && (isCrossProfile || item.section != targetSection || item.spaceID != targetSpaceID) {
				try updateDescendantLocation(
					folderID: itemID,
					profileID: resolvedTargetProfileID,
					section: targetSection,
					spaceID: targetSpaceID,
					resetRuntimeState: isCrossProfile
				)
			}

			if isCrossProfile || item.spaceID != targetSpaceID {
				try clearActiveItemReferences(
					for: movedSubtreeIDs,
					excludingSpaceID: isCrossProfile ? nil : targetSpaceID
				)
			}

			try reindexContainer(targetSiblings)
			if !sameContainer {
				try reindexContainer(sourceSiblings)
			}
		}
	}

	func moveFavoriteToProfile(itemID: UUID, targetProfileID: UUID) throws {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard item.kind == .tab,
			      item.section == .favorite,
			      item.spaceID == nil,
			      item.parentFolderID == nil else {
				throw WorkspaceStoreError.invalidContainer(
					"Only profile-wide Favorite tabs can be moved to another profile."
				)
			}
			let profileCheckStmt = try prepare("SELECT 1 FROM profiles WHERE id = ?;")
			defer { sqlite3_finalize(profileCheckStmt) }
			bindUUID(profileCheckStmt, index: 1, value: targetProfileID)
			let profileRC = sqlite3_step(profileCheckStmt)
			guard profileRC == SQLITE_ROW else {
				if profileRC == SQLITE_DONE {
					throw WorkspaceStoreError.notFound("profile \(targetProfileID.uuidString)")
				}
				throw lastSQLiteError()
			}
			guard item.profileID != targetProfileID else { return }

			if item.splitGroupID != nil {
				try detachItemFromSplitGroupRow(itemID: itemID)
			}
			try clearActiveItemReferences(for: [itemID])

			let sourceSiblings = try containerItemIDs(
				profileID: item.profileID,
				section: .favorite,
				spaceID: nil,
				parentFolderID: nil,
				excluding: itemID
			)
			var targetSiblings = try containerItemIDs(
				profileID: targetProfileID,
				section: .favorite,
				spaceID: nil,
				parentFolderID: nil,
				excluding: itemID
			)
			targetSiblings.append(itemID)

			let resolvedAnchor: String?
			if let existingAnchor = item.anchorURL, !existingAnchor.isEmpty {
				resolvedAnchor = existingAnchor
			} else {
				resolvedAnchor = item.currentURL
			}

			let updateStmt = try prepare(
				"""
				UPDATE sidebar_items
				SET profile_id = ?, anchor_url = ?, current_url = NULL, is_sleeping = 0,
				    saved_scroll_x = NULL, saved_scroll_y = NULL
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(updateStmt) }
			bindUUID(updateStmt, index: 1, value: targetProfileID)
			bindString(updateStmt, index: 2, value: resolvedAnchor)
			bindUUID(updateStmt, index: 3, value: itemID)
			try stepDone(updateStmt)

			try reindexContainer(sourceSiblings)
			try reindexContainer(targetSiblings)
		}
	}

	func clearCurrentURL(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET current_url = NULL WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func deleteItem(itemID: UUID) throws {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}

			let subtreeIDs = try collectSubtreeIDs(rootID: itemID)
			var affectedSplitGroupIDs: Set<UUID> = []
			for id in subtreeIDs {
				if let gid = try fetchItem(id: id)?.splitGroupID {
					affectedSplitGroupIDs.insert(gid)
				}
			}
			try clearActiveItemReferences(for: subtreeIDs)

			let stmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)

			try reconcileSplitGroups(groupIDs: affectedSplitGroupIDs)

			let remaining = try containerItemIDs(
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				excluding: nil
			)
			try reindexContainer(remaining)
		}
	}

	@discardableResult
	func tidyTodayTabs(
		spaceID: UUID,
		groups: [(folderTitle: String, itemIDs: [UUID])]
	) throws -> TidyTabsResult {
		var normalizedGroups: [(title: String, itemIDs: [UUID])] = []
		var seenItemIDs: Set<UUID> = []
		for group in groups {
			let trimmedTitle = group.folderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmedTitle.isEmpty, !group.itemIDs.isEmpty else { continue }
			for itemID in group.itemIDs {
				guard seenItemIDs.insert(itemID).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate item ID in tidy groups: \(itemID.uuidString)")
				}
			}
			normalizedGroups.append((title: trimmedTitle, itemIDs: group.itemIDs))
		}
		guard !normalizedGroups.isEmpty else {
			return TidyTabsResult(createdFolderIDs: [], originalLocations: [])
		}

		return try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			var originalLocations: [TidyItemOriginalLocation] = []
			originalLocations.reserveCapacity(seenItemIDs.count)

			for group in normalizedGroups {
				for itemID in group.itemIDs {
					guard let item = try fetchItem(id: itemID) else {
						throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
					}
					guard item.spaceID == spaceID,
					      item.profileID == profileID,
					      item.section == .today,
					      item.kind == .tab,
					      item.parentFolderID == nil else {
						throw WorkspaceStoreError.invalidContainer(
							"Tidy Tabs requires root Today tab items in space \(spaceID.uuidString)."
						)
					}
					originalLocations.append(
						TidyItemOriginalLocation(
							itemID: item.id,
							parentFolderID: item.parentFolderID,
							sortOrder: item.sortOrder
						)
					)
				}
			}

			let remainingRootIDs = try containerItemIDs(
				profileID: profileID,
				section: .today,
				spaceID: spaceID,
				parentFolderID: nil,
				excluding: nil
			).filter { !seenItemIDs.contains($0) }

			var createdFolderIDs: [UUID] = []
			createdFolderIDs.reserveCapacity(normalizedGroups.count)

			let moveStmt = try prepare("UPDATE sidebar_items SET parent_folder_id = ?, sort_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(moveStmt) }

			for (groupIndex, group) in normalizedGroups.enumerated() {
				let folder = SidebarItemRecord(
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: nil,
					section: .today,
					kind: .folder,
					title: group.title,
					iconName: "folder",
					sortOrder: groupIndex
				)
				try insertItemRow(folder)
				createdFolderIDs.append(folder.id)

				for (childIndex, itemID) in group.itemIDs.enumerated() {
					try detachItemFromSplitGroupRow(itemID: itemID)
					sqlite3_reset(moveStmt)
					sqlite3_clear_bindings(moveStmt)
					bindUUID(moveStmt, index: 1, value: folder.id)
					bindInt(moveStmt, index: 2, value: childIndex)
					bindUUID(moveStmt, index: 3, value: itemID)
					try stepDone(moveStmt)
				}
			}

			try reindexContainer(createdFolderIDs + remainingRootIDs)

			return TidyTabsResult(
				createdFolderIDs: createdFolderIDs,
				originalLocations: originalLocations
			)
		}
	}

	func undoTidyTabs(
		spaceID: UUID,
		createdFolderIDs: [UUID],
		originalLocations: [TidyItemOriginalLocation]
	) throws {
		try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			let createdFolderSet = Set(createdFolderIDs)
			let originalItemIDSet = Set(originalLocations.map(\.itemID))

			// Detach any non-recorded items that may have been moved into a Tidy folder before deleting the folder.
			if !createdFolderIDs.isEmpty {
				let rescueStmt = try prepare(
					"UPDATE sidebar_items SET parent_folder_id = NULL WHERE parent_folder_id = ? AND space_id = ?;"
				)
				defer { sqlite3_finalize(rescueStmt) }
				let selectChildrenStmt = try prepare(
					"SELECT id FROM sidebar_items WHERE parent_folder_id = ? AND space_id = ?;"
				)
				defer { sqlite3_finalize(selectChildrenStmt) }
				var strayParentReset = false
				for folderID in createdFolderIDs {
					sqlite3_reset(selectChildrenStmt)
					sqlite3_clear_bindings(selectChildrenStmt)
					bindUUID(selectChildrenStmt, index: 1, value: folderID)
					bindUUID(selectChildrenStmt, index: 2, value: spaceID)
					while sqlite3_step(selectChildrenStmt) == SQLITE_ROW {
						if let childID = try columnUUID(selectChildrenStmt, index: 0),
						   !originalItemIDSet.contains(childID) {
							strayParentReset = true
							break
						}
					}
					if strayParentReset {
						sqlite3_reset(rescueStmt)
						sqlite3_clear_bindings(rescueStmt)
						bindUUID(rescueStmt, index: 1, value: folderID)
						bindUUID(rescueStmt, index: 2, value: spaceID)
						try stepDone(rescueStmt)
						strayParentReset = false
					}
				}
			}

			var locationsByParent: [UUID?: [TidyItemOriginalLocation]] = [:]
			var parentOrder: [UUID?] = []

			let moveStmt = try prepare(
				"""
				UPDATE sidebar_items
				SET parent_folder_id = ?, sort_order = ?
				WHERE id = ? AND space_id = ? AND section = 'today' AND kind = 'tab';
				"""
			)
			defer { sqlite3_finalize(moveStmt) }

			for loc in originalLocations {
				guard let existing = try fetchItem(id: loc.itemID),
				      existing.spaceID == spaceID,
				      existing.profileID == profileID,
				      existing.section == .today,
				      existing.kind == .tab else {
					continue
				}
				var resolvedParentID: UUID?
				if let origParentID = loc.parentFolderID,
				   !createdFolderSet.contains(origParentID),
				   let parent = try fetchItem(id: origParentID),
				   parent.kind == .folder,
				   parent.section == existing.section,
				   parent.spaceID == spaceID,
				   parent.profileID == profileID {
					resolvedParentID = origParentID
				}

				sqlite3_reset(moveStmt)
				sqlite3_clear_bindings(moveStmt)
				bindUUID(moveStmt, index: 1, value: resolvedParentID)
				bindInt(moveStmt, index: 2, value: loc.sortOrder)
				bindUUID(moveStmt, index: 3, value: loc.itemID)
				bindUUID(moveStmt, index: 4, value: spaceID)
				try stepDone(moveStmt)

				if locationsByParent[resolvedParentID] == nil {
					parentOrder.append(resolvedParentID)
				}
				locationsByParent[resolvedParentID, default: []].append(
					TidyItemOriginalLocation(
						itemID: loc.itemID,
						parentFolderID: resolvedParentID,
						sortOrder: loc.sortOrder
					)
				)
			}

			if !createdFolderIDs.isEmpty {
				let deleteStmt = try prepare(
					"DELETE FROM sidebar_items WHERE id = ? AND space_id = ? AND section = 'today' AND kind = 'folder';"
				)
				defer { sqlite3_finalize(deleteStmt) }
				for folderID in createdFolderIDs {
					sqlite3_reset(deleteStmt)
					sqlite3_clear_bindings(deleteStmt)
					bindUUID(deleteStmt, index: 1, value: folderID)
					bindUUID(deleteStmt, index: 2, value: spaceID)
					try stepDone(deleteStmt)
				}
			}

			for parentID in parentOrder {
				guard let restoredLocs = locationsByParent[parentID] else { continue }
				let movedIDSet = Set(restoredLocs.map(\.itemID))
				let remaining = try containerItemIDs(
					profileID: profileID,
					section: .today,
					spaceID: spaceID,
					parentFolderID: parentID,
					excluding: nil
				).filter { !movedIDSet.contains($0) }

				var merged = remaining
				for loc in restoredLocs.sorted(by: { $0.sortOrder < $1.sortOrder }) {
					let insertionIndex = max(0, min(loc.sortOrder, merged.count))
					merged.insert(loc.itemID, at: insertionIndex)
				}
				try reindexContainer(merged)
			}
		}
	}

	func redoTidyTabs(
		spaceID: UUID,
		folderRecords: [SidebarItemRecord],
		movedItemIDsByFolderID: [(folderID: UUID, itemIDs: [UUID])]
	) throws {
		guard !folderRecords.isEmpty else { return }
		try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			let sortedFolders = folderRecords.sorted(by: WorkspaceSessionState.sortComparator)
			let folderIDSet = Set(sortedFolders.map(\.id))
			let allMovedIDs = Set(movedItemIDsByFolderID.flatMap(\.itemIDs))

			let remainingRootIDs = try containerItemIDs(
				profileID: profileID,
				section: .today,
				spaceID: spaceID,
				parentFolderID: nil,
				excluding: nil
			).filter { !allMovedIDs.contains($0) && !folderIDSet.contains($0) }

			for (index, folder) in sortedFolders.enumerated() {
				var record = folder
				record.profileID = profileID
				record.spaceID = spaceID
				record.parentFolderID = nil
				record.section = .today
				record.kind = .folder
				record.sortOrder = index
				try insertItemRow(record)
			}

			let moveStmt = try prepare(
				"UPDATE sidebar_items SET parent_folder_id = ?, sort_order = ? WHERE id = ? AND space_id = ?;"
			)
			defer { sqlite3_finalize(moveStmt) }

			for (folderID, itemIDs) in movedItemIDsByFolderID {
				var validIndex = 0
				for itemID in itemIDs {
					guard let item = try fetchItem(id: itemID),
					      item.spaceID == spaceID,
					      item.profileID == profileID,
					      item.section == .today,
					      item.kind == .tab else {
						continue
					}
					if item.splitGroupID != nil {
						try detachItemFromSplitGroupRow(itemID: itemID)
					}
					sqlite3_reset(moveStmt)
					sqlite3_clear_bindings(moveStmt)
					bindUUID(moveStmt, index: 1, value: folderID)
					bindInt(moveStmt, index: 2, value: validIndex)
					bindUUID(moveStmt, index: 3, value: itemID)
					bindUUID(moveStmt, index: 4, value: spaceID)
					try stepDone(moveStmt)
					validIndex += 1
				}
			}

			try reindexContainer(sortedFolders.map(\.id) + remainingRootIDs)
		}
	}

	func restoreSnapshotItems(
		_ items: [SidebarItemRecord],
		deletingArchiveIDs archiveIDs: [UUID],
		setActiveItemID: UUID? = nil,
		inSpaceID: UUID? = nil
	) throws {
		struct ContainerKey: Hashable {
			let profileID: UUID
			let spaceID: UUID?
			let parentFolderID: UUID?
			let section: SidebarSection
		}

		try withTransaction {
			let sorted = try topologicallySortedItems(items)
			let restoredIDSet = Set(sorted.map(\.id))

			var containerOrder: [ContainerKey] = []
			var restoredByContainer: [ContainerKey: [SidebarItemRecord]] = [:]

			for item in sorted {
				var resolvedItem = item
				if let origParentID = item.parentFolderID {
					if let parent = try fetchItem(id: origParentID),
					   parent.kind == .folder,
					   parent.profileID == item.profileID,
					   parent.section == item.section,
					   parent.spaceID == item.spaceID {
						resolvedItem.parentFolderID = origParentID
					} else {
						resolvedItem.parentFolderID = nil
					}
				}
				try validateItemContainer(
					itemID: resolvedItem.id,
					profileID: resolvedItem.profileID,
					section: resolvedItem.section,
					spaceID: resolvedItem.spaceID,
					parentFolderID: resolvedItem.parentFolderID,
					isFolder: resolvedItem.kind == .folder
				)
				if let groupID = resolvedItem.splitGroupID, try fetchSplitGroup(id: groupID) == nil {
					resolvedItem.splitGroupID = nil
					resolvedItem.splitOrder = nil
				}
				try insertItemRow(resolvedItem)

				let key = ContainerKey(
					profileID: resolvedItem.profileID,
					spaceID: resolvedItem.spaceID,
					parentFolderID: resolvedItem.parentFolderID,
					section: resolvedItem.section
				)
				if restoredByContainer[key] == nil {
					containerOrder.append(key)
				}
				restoredByContainer[key, default: []].append(resolvedItem)
			}

			for key in containerOrder {
				guard let restoredInContainer = restoredByContainer[key] else { continue }
				let existing = try containerItemIDs(
					profileID: key.profileID,
					section: key.section,
					spaceID: key.spaceID,
					parentFolderID: key.parentFolderID,
					excluding: nil
				).filter { !restoredIDSet.contains($0) }

				var merged = existing
				for item in restoredInContainer.sorted(by: WorkspaceSessionState.sortComparator) {
					let insertionIndex = max(0, min(item.sortOrder, merged.count))
					merged.insert(item.id, at: insertionIndex)
				}
				try reindexContainer(merged)
			}

			if !archiveIDs.isEmpty {
				let deleteStmt = try prepare("DELETE FROM archives WHERE id = ?;")
				defer { sqlite3_finalize(deleteStmt) }
				for archiveID in archiveIDs {
					sqlite3_reset(deleteStmt)
					sqlite3_clear_bindings(deleteStmt)
					bindUUID(deleteStmt, index: 1, value: archiveID)
					try stepDone(deleteStmt)
				}
			}

			if let spaceID = inSpaceID, let activeItemID = setActiveItemID {
				try setActiveItem(spaceID: spaceID, itemID: activeItemID)
			}
		}
	}

	// MARK: - Internal Item & Tree Helpers

	func insertItemRow(_ item: SidebarItemRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO sidebar_items (
				id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
				anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
				badge_text, sort_order, created_at, last_active_at,
				saved_scroll_x, saved_scroll_y, is_sleeping, split_group_id, split_order, is_muted
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: item.id)
		bindUUID(stmt, index: 2, value: item.profileID)
		bindUUID(stmt, index: 3, value: item.spaceID)
		bindUUID(stmt, index: 4, value: item.parentFolderID)
		bindString(stmt, index: 5, value: item.section.rawValue)
		bindString(stmt, index: 6, value: item.kind.rawValue)
		bindString(stmt, index: 7, value: item.title)
		bindString(stmt, index: 8, value: item.customTitle)
		bindString(stmt, index: 9, value: item.anchorURL)
		bindString(stmt, index: 10, value: item.currentURL)
		bindString(stmt, index: 11, value: item.iconName)
		bindString(stmt, index: 12, value: item.colorTintHex)
		bindBool(stmt, index: 13, value: item.isCollapsed)
		bindBool(stmt, index: 14, value: item.isUnread)
		bindString(stmt, index: 15, value: item.badgeText)
		bindInt(stmt, index: 16, value: item.sortOrder)
		bindDate(stmt, index: 17, value: item.createdAt)
		bindDate(stmt, index: 18, value: item.lastActiveAt)
		bindDouble(stmt, index: 19, value: item.savedScrollX)
		bindDouble(stmt, index: 20, value: item.savedScrollY)
		bindBool(stmt, index: 21, value: item.isSleeping)
		bindUUID(stmt, index: 22, value: item.splitGroupID)
		bindInt(stmt, index: 23, value: item.splitOrder)
		bindBool(stmt, index: 24, value: item.isMuted)
		try stepDone(stmt)
	}

	func loadItems() throws -> [SidebarItemRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
			       anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
			       badge_text, sort_order, created_at, last_active_at,
			       saved_scroll_x, saved_scroll_y, is_sleeping, split_group_id, split_order, is_muted
			FROM sidebar_items
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }

		var result: [SidebarItemRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readItemRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func fetchItem(id: UUID) throws -> SidebarItemRecord? {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
			       anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
			       badge_text, sort_order, created_at, last_active_at,
			       saved_scroll_x, saved_scroll_y, is_sleeping, split_group_id, split_order, is_muted
			FROM sidebar_items
			WHERE id = ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readItemRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func readItemRow(_ stmt: OpaquePointer) throws -> SidebarItemRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let profileID = try columnUUID(stmt, index: 1),
		      let sectionRaw = columnString(stmt, index: 4),
		      let section = SidebarSection(rawValue: sectionRaw),
		      let kindRaw = columnString(stmt, index: 5),
		      let kind = SidebarItemKind(rawValue: kindRaw),
		      let title = columnString(stmt, index: 6),
		      let sortOrder = columnInt(stmt, index: 15),
		      let createdAt = columnDate(stmt, index: 16) else {
			throw WorkspaceStoreError.corruptedData("Invalid sidebar_items row.")
		}

		return SidebarItemRecord(
			id: id,
			profileID: profileID,
			spaceID: try columnUUID(stmt, index: 2),
			parentFolderID: try columnUUID(stmt, index: 3),
			section: section,
			kind: kind,
			title: title,
			customTitle: columnString(stmt, index: 7),
			anchorURL: columnString(stmt, index: 8),
			currentURL: columnString(stmt, index: 9),
			iconName: columnString(stmt, index: 10),
			colorTintHex: columnString(stmt, index: 11),
			isCollapsed: columnBool(stmt, index: 12),
			isUnread: columnBool(stmt, index: 13),
			badgeText: columnString(stmt, index: 14),
			sortOrder: sortOrder,
			createdAt: createdAt,
			lastActiveAt: columnDate(stmt, index: 17),
			savedScrollX: columnDouble(stmt, index: 18),
			savedScrollY: columnDouble(stmt, index: 19),
			isSleeping: columnBool(stmt, index: 20),
			splitGroupID: try columnUUID(stmt, index: 21),
			splitOrder: columnInt(stmt, index: 22),
			isMuted: columnBool(stmt, index: 23)
		)
	}

	func validateItemContainer(
		itemID: UUID,
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		isFolder: Bool
	) throws {
		if section == .favorite {
			if spaceID != nil {
				throw WorkspaceStoreError.invalidContainer("Favorite items are profile-wide and must not specify a spaceID.")
			}
			if isFolder {
				throw WorkspaceStoreError.invalidContainer("Folders are not supported in the Favorite section.")
			}
			if parentFolderID != nil {
				throw WorkspaceStoreError.invalidContainer("Favorite items cannot be nested inside folders.")
			}
			return
		}

		guard let spaceID else {
			throw WorkspaceStoreError.invalidContainer("Items in section '\(section.rawValue)' require a spaceID.")
		}
		guard let ownerProfileID = try spaceProfileID(id: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		guard ownerProfileID == profileID else {
			throw WorkspaceStoreError.invalidContainer("Space \(spaceID.uuidString) belongs to a different profile.")
		}
		guard let parentFolderID else { return }

		if parentFolderID == itemID {
			throw WorkspaceStoreError.folderCycleDetected
		}

		guard let parent = try fetchItem(id: parentFolderID) else {
			throw WorkspaceStoreError.notFound("parent folder \(parentFolderID.uuidString)")
		}
		guard parent.kind == .folder else {
			throw WorkspaceStoreError.invalidContainer("Parent item \(parentFolderID.uuidString) is not a folder.")
		}
		guard parent.profileID == profileID && parent.section == section && parent.spaceID == spaceID else {
			throw WorkspaceStoreError.invalidContainer("Parent folder belongs to a different profile, space, or section.")
		}

		if isFolder {
			var visited: Set<UUID> = [parentFolderID]
			var ancestorID = parent.parentFolderID
			while let currentID = ancestorID {
				if currentID == itemID {
					throw WorkspaceStoreError.folderCycleDetected
				}
				if !visited.insert(currentID).inserted {
					throw WorkspaceStoreError.folderCycleDetected
				}
				ancestorID = try fetchItem(id: currentID)?.parentFolderID
			}
		}
	}

	func containerItemIDs(
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		excluding excludedID: UUID?
	) throws -> [UUID] {
		let stmt = try prepare(
			"""
			SELECT id
			FROM sidebar_items
			WHERE profile_id = ?
			  AND section = ?
			  AND space_id IS ?
			  AND parent_folder_id IS ?
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: section.rawValue)
		bindUUID(stmt, index: 3, value: spaceID)
		bindUUID(stmt, index: 4, value: parentFolderID)

		var ids: [UUID] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0) else {
					throw WorkspaceStoreError.corruptedData("Invalid item UUID in container query.")
				}
				if id != excludedID {
					ids.append(id)
				}
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return ids
	}

	func reindexContainer(_ orderedIDs: [UUID]) throws {
		guard !orderedIDs.isEmpty else { return }
		let stmt = try prepare("UPDATE sidebar_items SET sort_order = ? WHERE id = ?;")
		defer { sqlite3_finalize(stmt) }
		for (index, id) in orderedIDs.enumerated() {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindInt(stmt, index: 1, value: index)
			bindUUID(stmt, index: 2, value: id)
			try stepDone(stmt)
		}
	}

	func collectSubtreeIDs(rootID: UUID) throws -> [UUID] {
		var result: [UUID] = [rootID]
		var visited: Set<UUID> = [rootID]
		var queue: [UUID] = [rootID]
		let stmt = try prepare("SELECT id FROM sidebar_items WHERE parent_folder_id = ?;")
		defer { sqlite3_finalize(stmt) }

		while !queue.isEmpty {
			let current = queue.removeFirst()
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: current)
			while true {
				let rc = sqlite3_step(stmt)
				if rc == SQLITE_ROW {
					if let childID = try columnUUID(stmt, index: 0) {
						guard visited.insert(childID).inserted else {
							throw WorkspaceStoreError.folderCycleDetected
						}
						result.append(childID)
						queue.append(childID)
					}
				} else if rc == SQLITE_DONE {
					break
				} else {
					throw lastSQLiteError()
				}
			}
		}
		return result
	}

	func updateDescendantLocation(
		folderID: UUID,
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		resetRuntimeState: Bool = false
	) throws {
		let descendants = try collectSubtreeIDs(rootID: folderID).dropFirst()
		guard !descendants.isEmpty else { return }
		let sql = resetRuntimeState
			? """
			UPDATE sidebar_items
			SET profile_id = ?, section = ?, space_id = ?,
			    is_sleeping = 0, saved_scroll_x = NULL, saved_scroll_y = NULL
			WHERE id = ?;
			"""
			: "UPDATE sidebar_items SET profile_id = ?, section = ?, space_id = ? WHERE id = ?;"
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		for childID in descendants {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: profileID)
			bindString(stmt, index: 2, value: section.rawValue)
			bindUUID(stmt, index: 3, value: spaceID)
			bindUUID(stmt, index: 4, value: childID)
			try stepDone(stmt)
		}
	}

	func clearActiveItemReferences(for itemIDs: [UUID], excludingSpaceID: UUID? = nil) throws {
		guard !itemIDs.isEmpty else { return }
		let sql = excludingSpaceID == nil
			? "UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ?;"
			: "UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ? AND id != ?;"
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		for id in itemIDs {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: id)
			if let excludingSpaceID {
				bindUUID(stmt, index: 2, value: excludingSpaceID)
			}
			try stepDone(stmt)
		}
	}

	func topologicallySortedItems(_ items: [SidebarItemRecord]) throws -> [SidebarItemRecord] {
		var byID: [UUID: SidebarItemRecord] = [:]
		byID.reserveCapacity(items.count)
		for item in items {
			guard byID.updateValue(item, forKey: item.id) == nil else {
				throw WorkspaceStoreError.invalidInput("Duplicate sidebar item ID in import: \(item.id.uuidString)")
			}
		}
		var depthCache: [UUID: Int] = [:]

		func depth(of item: SidebarItemRecord, visiting: inout Set<UUID>) throws -> Int {
			if let cached = depthCache[item.id] {
				return cached
			}
			guard let parentID = item.parentFolderID else {
				depthCache[item.id] = 0
				return 0
			}
			guard let parent = byID[parentID] else {
				depthCache[item.id] = 1
				return 1
			}
			guard visiting.insert(item.id).inserted else {
				throw WorkspaceStoreError.folderCycleDetected
			}
			let parentDepth = try depth(of: parent, visiting: &visiting)
			visiting.remove(item.id)
			let value = parentDepth + 1
			depthCache[item.id] = value
			return value
		}

		for item in items {
			var visiting: Set<UUID> = []
			_ = try depth(of: item, visiting: &visiting)
		}

		return items.sorted { lhs, rhs in
			let d1 = depthCache[lhs.id] ?? 0
			let d2 = depthCache[rhs.id] ?? 0
			if d1 != d2 { return d1 < d2 }
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
	}
}
