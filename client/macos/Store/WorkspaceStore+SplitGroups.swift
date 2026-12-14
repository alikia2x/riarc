import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Split Groups

	@discardableResult
	func createSplitGroup(
		itemIDs: [UUID],
		ratios: [Double]? = nil,
		orientation: SplitOrientation = .horizontal,
		anchorItemID: UUID? = nil,
		groupID: UUID = UUID(),
		createdAt: Date = Date()
	) throws -> SplitGroupRecord {
		guard itemIDs.count >= 2 && itemIDs.count <= SplitGroupRecord.maxPaneCount else {
			throw WorkspaceStoreError.invalidInput(
				"Split group requires between 2 and \(SplitGroupRecord.maxPaneCount) tabs."
			)
		}
		var seen: Set<UUID> = []
		for id in itemIDs {
			guard seen.insert(id).inserted else {
				throw WorkspaceStoreError.invalidInput("Duplicate tab ID in split group: \(id.uuidString)")
			}
		}

		return try withTransaction {
			var items: [SidebarItemRecord] = []
			items.reserveCapacity(itemIDs.count)
			for id in itemIDs {
				guard let item = try fetchItem(id: id) else {
					throw WorkspaceStoreError.notFound("sidebar item \(id.uuidString)")
				}
				guard item.kind == .tab else {
					throw WorkspaceStoreError.invalidInput("Split group members must be tabs, not folders.")
				}
				items.append(item)
			}

			let profileID = items[0].profileID
			guard let resolvedSpaceID = items[0].spaceID else {
				throw WorkspaceStoreError.invalidContainer("Favorites cannot join split groups.")
			}
			for item in items {
				guard item.profileID == profileID else {
					throw WorkspaceStoreError.invalidContainer("Split group tabs must belong to the same profile.")
				}
				guard item.section != .favorite, let itemSpaceID = item.spaceID else {
					throw WorkspaceStoreError.invalidContainer("Favorites cannot join split groups.")
				}
				guard itemSpaceID == resolvedSpaceID else {
					throw WorkspaceStoreError.invalidContainer("Split group tabs must belong to the same space.")
				}
			}

			for item in items where item.splitGroupID != nil {
				try detachItemFromSplitGroupRow(itemID: item.id)
			}

			let normalized = SplitGroupRecord.normalizedRatios(
				ratios ?? SplitGroupRecord.equalRatios(count: items.count),
				count: items.count
			)
			let record = SplitGroupRecord(
				id: groupID,
				profileID: profileID,
				spaceID: resolvedSpaceID,
				ratios: normalized,
				orientation: orientation,
				createdAt: createdAt
			)
			try insertSplitGroupRow(record)

			let anchor = anchorItemID.flatMap { id in items.first(where: { $0.id == id }) } ?? items[0]
			for member in items where member.id != anchor.id {
				if member.section != anchor.section
					|| member.spaceID != anchor.spaceID
					|| member.parentFolderID != anchor.parentFolderID {
					try alignSplitMemberContainer(member, toAnchor: anchor)
				}
			}
			try makeItemsContiguous(itemIDs, anchoredAt: anchor)

			let updateStmt = try prepare("UPDATE sidebar_items SET split_group_id = ?, split_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(updateStmt) }
			for (index, id) in itemIDs.enumerated() {
				sqlite3_reset(updateStmt)
				sqlite3_clear_bindings(updateStmt)
				bindUUID(updateStmt, index: 1, value: record.id)
				bindInt(updateStmt, index: 2, value: index)
				bindUUID(updateStmt, index: 3, value: id)
				try stepDone(updateStmt)
			}

			return record
		}
	}

	@discardableResult
	func addItemToSplitGroup(groupID: UUID, itemID: UUID, at index: Int? = nil) throws -> SplitGroupRecord {
		try withTransaction {
			guard var group = try fetchSplitGroup(id: groupID) else {
				throw WorkspaceStoreError.notFound("split group \(groupID.uuidString)")
			}
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard item.kind == .tab else {
				throw WorkspaceStoreError.invalidInput("Split group members must be tabs, not folders.")
			}
			guard item.profileID == group.profileID else {
				throw WorkspaceStoreError.invalidContainer("Split group tab belongs to a different profile.")
			}
			guard item.section != .favorite, let itemSpaceID = item.spaceID else {
				throw WorkspaceStoreError.invalidContainer("Favorites cannot join split groups.")
			}
			if let groupSpaceID = group.spaceID, itemSpaceID != groupSpaceID {
				throw WorkspaceStoreError.invalidContainer("Split group tab belongs to a different space.")
			}

			if item.splitGroupID == groupID {
				return group
			}
			if item.splitGroupID != nil {
				try detachItemFromSplitGroupRow(itemID: itemID)
			}

			let existingMembers = try splitGroupMemberIDs(groupID: groupID)
			guard existingMembers.count < SplitGroupRecord.maxPaneCount else {
				throw WorkspaceStoreError.invalidInput(
					"Split group cannot exceed \(SplitGroupRecord.maxPaneCount) panes."
				)
			}

			var updatedMembers = existingMembers
			let insertionIndex = max(0, min(index ?? updatedMembers.count, updatedMembers.count))
			updatedMembers.insert(itemID, at: insertionIndex)

			if let anchorID = existingMembers.first,
			   let anchor = try fetchItem(id: anchorID) {
				if item.section != anchor.section
					|| item.spaceID != anchor.spaceID
					|| item.parentFolderID != anchor.parentFolderID {
					try alignSplitMemberContainer(item, toAnchor: anchor)
				}
				try makeItemsContiguous(updatedMembers, anchoredAt: anchor)
			}

			let oldCount = max(1, existingMembers.count)
			let newCount = updatedMembers.count
			let newShare = 1.0 / Double(newCount)
			let scale = Double(oldCount) / Double(newCount)
			var expandedRatios = SplitGroupRecord.normalizedRatios(group.ratios, count: oldCount).map { $0 * scale }
			expandedRatios.insert(newShare, at: insertionIndex)
			group.ratios = SplitGroupRecord.normalizedRatios(expandedRatios, count: newCount)
			try updateSplitGroupRatiosRow(groupID: groupID, ratios: group.ratios)

			let updateStmt = try prepare("UPDATE sidebar_items SET split_group_id = ?, split_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(updateStmt) }
			for (idx, memberID) in updatedMembers.enumerated() {
				sqlite3_reset(updateStmt)
				sqlite3_clear_bindings(updateStmt)
				bindUUID(updateStmt, index: 1, value: groupID)
				bindInt(updateStmt, index: 2, value: idx)
				bindUUID(updateStmt, index: 3, value: memberID)
				try stepDone(updateStmt)
			}

			return group
		}
	}

	@discardableResult
	func reorderSplitGroup(groupID: UUID, itemID: UUID, toIndex: Int) throws -> SplitGroupRecord {
		try withTransaction {
			guard var group = try fetchSplitGroup(id: groupID) else {
				throw WorkspaceStoreError.notFound("split group \(groupID.uuidString)")
			}
			let existingMembers = try splitGroupMemberIDs(groupID: groupID)
			guard existingMembers.count >= 2,
			      let fromIndex = existingMembers.firstIndex(of: itemID) else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a member of split group \(groupID.uuidString).")
			}
			let clampedTarget = max(0, min(toIndex, existingMembers.count - 1))
			guard fromIndex != clampedTarget else { return group }

			var updatedMembers = existingMembers
			let movedID = updatedMembers.remove(at: fromIndex)
			updatedMembers.insert(movedID, at: clampedTarget)

			var updatedRatios = SplitGroupRecord.normalizedRatios(group.ratios, count: existingMembers.count)
			let movedRatio = updatedRatios.remove(at: fromIndex)
			updatedRatios.insert(movedRatio, at: clampedTarget)
			group.ratios = SplitGroupRecord.normalizedRatios(updatedRatios, count: updatedMembers.count)
			try updateSplitGroupRatiosRow(groupID: groupID, ratios: group.ratios)

			if let anchorID = existingMembers.first,
			   let anchor = try fetchItem(id: anchorID) {
				try makeItemsContiguous(updatedMembers, anchoredAt: anchor)
			}

			let updateStmt = try prepare("UPDATE sidebar_items SET split_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(updateStmt) }
			for (idx, memberID) in updatedMembers.enumerated() {
				sqlite3_reset(updateStmt)
				sqlite3_clear_bindings(updateStmt)
				bindInt(updateStmt, index: 1, value: idx)
				bindUUID(updateStmt, index: 2, value: memberID)
				try stepDone(updateStmt)
			}

			return group
		}
	}

	func removeItemFromSplitGroup(itemID: UUID) throws {
		try withTransaction {
			guard try fetchItem(id: itemID) != nil else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			try detachItemFromSplitGroupRow(itemID: itemID)
		}
	}

	@discardableResult
	func updateSplitRatios(groupID: UUID, ratios: [Double]) throws -> SplitGroupRecord {
		try withTransaction {
			guard var group = try fetchSplitGroup(id: groupID) else {
				throw WorkspaceStoreError.notFound("split group \(groupID.uuidString)")
			}
			let members = try splitGroupMemberIDs(groupID: groupID)
			guard ratios.count == members.count else {
				throw WorkspaceStoreError.invalidInput(
					"Split ratios count (\(ratios.count)) must match pane count (\(members.count))."
				)
			}
			let normalized = SplitGroupRecord.normalizedRatios(ratios, count: members.count)
			group.ratios = normalized
			try updateSplitGroupRatiosRow(groupID: groupID, ratios: normalized)
			return group
		}
	}

	@discardableResult
	func updateSplitOrientation(groupID: UUID, orientation: SplitOrientation) throws -> SplitGroupRecord {
		try withTransaction {
			guard var group = try fetchSplitGroup(id: groupID) else {
				throw WorkspaceStoreError.notFound("split group \(groupID.uuidString)")
			}
			group.orientation = orientation
			try updateSplitGroupOrientationRow(groupID: groupID, orientation: orientation)
			return group
		}
	}

	func dissolveSplitGroup(groupID: UUID) throws {
		try withTransaction {
			guard try fetchSplitGroup(id: groupID) != nil else {
				throw WorkspaceStoreError.notFound("split group \(groupID.uuidString)")
			}
			let clearStmt = try prepare(
				"UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE split_group_id = ?;"
			)
			defer { sqlite3_finalize(clearStmt) }
			bindUUID(clearStmt, index: 1, value: groupID)
			try stepDone(clearStmt)

			let deleteStmt = try prepare("DELETE FROM split_groups WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			bindUUID(deleteStmt, index: 1, value: groupID)
			try stepDone(deleteStmt)
		}
	}

	struct SplitPaneCommitResult {
		let group: SplitGroupRecord
		let createdNewGroup: Bool
		let previousGroup: SplitGroupRecord?
		let previousMemberIDs: [UUID]
		let insertionIndex: Int
	}

	func createSplitPaneTransaction(
		firstItem: SidebarItemRecord?,
		secondItem: SidebarItemRecord,
		existingGroupID: UUID?,
		anchorItemID: UUID,
		insertionIndex: Int?,
		orientation: SplitOrientation = .horizontal,
		insertBeforeAnchor: Bool = false,
		spaceID: UUID,
		previousActiveItemID: UUID?,
		timestamp: Date
	) throws -> SplitPaneCommitResult {
		try withTransaction {
			if let firstItem {
				try insertItem(firstItem)
			}
			try insertItem(secondItem)

			let result: SplitPaneCommitResult
			if let existingGroupID, let prevGroup = try fetchSplitGroup(id: existingGroupID) {
				let prevMembers = try splitGroupMemberIDs(groupID: existingGroupID)
				let clampedIndex = max(0, min(insertionIndex ?? prevMembers.count, prevMembers.count))
				var updated = try addItemToSplitGroup(groupID: existingGroupID, itemID: secondItem.id, at: clampedIndex)
				if updated.orientation != orientation {
					updated = try updateSplitOrientation(groupID: existingGroupID, orientation: orientation)
				}
				result = SplitPaneCommitResult(
					group: updated,
					createdNewGroup: false,
					previousGroup: prevGroup,
					previousMemberIDs: prevMembers,
					insertionIndex: clampedIndex
				)
			} else {
				let orderedIDs = insertBeforeAnchor ? [secondItem.id, anchorItemID] : [anchorItemID, secondItem.id]
				let created = try createSplitGroup(
					itemIDs: orderedIDs,
					orientation: orientation,
					anchorItemID: anchorItemID,
					createdAt: timestamp
				)
				result = SplitPaneCommitResult(
					group: created,
					createdNewGroup: true,
					previousGroup: nil,
					previousMemberIDs: [anchorItemID],
					insertionIndex: insertBeforeAnchor ? 0 : 1
				)
			}

			try activateItemTransaction(
				spaceID: spaceID,
				itemID: secondItem.id,
				previousItemID: previousActiveItemID,
				at: timestamp
			)
			return result
		}
	}

	func restoreSplitGroup(_ group: SplitGroupRecord, memberItemIDs: [UUID]) throws {
		try withTransaction {
			var existingMembers: [SidebarItemRecord] = []
			for id in memberItemIDs {
				if let item = try fetchItem(id: id),
				   item.kind == .tab,
				   item.section != .favorite,
				   let itemSpaceID = item.spaceID,
				   group.spaceID == nil || itemSpaceID == group.spaceID {
					existingMembers.append(item)
				}
			}
			guard existingMembers.count >= 2 else {
				let clearStmt = try prepare(
					"UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE split_group_id = ?;"
				)
				defer { sqlite3_finalize(clearStmt) }
				bindUUID(clearStmt, index: 1, value: group.id)
				try stepDone(clearStmt)

				let deleteStmt = try prepare("DELETE FROM split_groups WHERE id = ?;")
				defer { sqlite3_finalize(deleteStmt) }
				bindUUID(deleteStmt, index: 1, value: group.id)
				try stepDone(deleteStmt)
				return
			}

			for member in existingMembers {
				if let prevGroup = member.splitGroupID, prevGroup != group.id {
					try detachItemFromSplitGroupRow(itemID: member.id)
				}
			}

			let clearExistingStmt = try prepare(
				"UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE split_group_id = ?;"
			)
			defer { sqlite3_finalize(clearExistingStmt) }
			bindUUID(clearExistingStmt, index: 1, value: group.id)
			try stepDone(clearExistingStmt)

			let normalized = SplitGroupRecord.normalizedRatios(group.ratios, count: existingMembers.count)
			if try fetchSplitGroup(id: group.id) == nil {
				var copy = group
				copy.ratios = normalized
				try insertSplitGroupRow(copy)
			} else {
				try updateSplitGroupRatiosRow(groupID: group.id, ratios: normalized)
				try updateSplitGroupOrientationRow(groupID: group.id, orientation: group.orientation)
			}

			let orderedIDs = existingMembers.map(\.id)
			if let anchor = existingMembers.first {
				try makeItemsContiguous(orderedIDs, anchoredAt: anchor)
			}

			let updateStmt = try prepare("UPDATE sidebar_items SET split_group_id = ?, split_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(updateStmt) }
			for (index, memberID) in orderedIDs.enumerated() {
				sqlite3_reset(updateStmt)
				sqlite3_clear_bindings(updateStmt)
				bindUUID(updateStmt, index: 1, value: group.id)
				bindInt(updateStmt, index: 2, value: index)
				bindUUID(updateStmt, index: 3, value: memberID)
				try stepDone(updateStmt)
			}
		}
	}

	// MARK: - Internal Split Group Helpers

	func detachItemFromSplitGroupRow(itemID: UUID) throws {
		guard let item = try fetchItem(id: itemID), let groupID = item.splitGroupID else {
			return
		}
		let removedOrder = item.splitOrder

		let clearStmt = try prepare("UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE id = ?;")
		defer { sqlite3_finalize(clearStmt) }
		bindUUID(clearStmt, index: 1, value: itemID)
		try stepDone(clearStmt)

		try reconcileSplitGroupAfterMemberChange(groupID: groupID, removedSplitOrder: removedOrder)
	}

	func reconcileSplitGroups(groupIDs: Set<UUID>) throws {
		for groupID in groupIDs {
			try reconcileSplitGroupAfterMemberChange(groupID: groupID, removedSplitOrder: nil)
		}
	}

	private func reconcileSplitGroupAfterMemberChange(groupID: UUID, removedSplitOrder: Int?) throws {
		let remainingIDs = try splitGroupMemberIDs(groupID: groupID)
		if remainingIDs.count < 2 {
			let clearRemaining = try prepare(
				"UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE split_group_id = ?;"
			)
			defer { sqlite3_finalize(clearRemaining) }
			bindUUID(clearRemaining, index: 1, value: groupID)
			try stepDone(clearRemaining)

			let deleteGroup = try prepare("DELETE FROM split_groups WHERE id = ?;")
			defer { sqlite3_finalize(deleteGroup) }
			bindUUID(deleteGroup, index: 1, value: groupID)
			try stepDone(deleteGroup)
			return
		}

		let reindexStmt = try prepare("UPDATE sidebar_items SET split_order = ? WHERE id = ?;")
		defer { sqlite3_finalize(reindexStmt) }
		for (index, memberID) in remainingIDs.enumerated() {
			sqlite3_reset(reindexStmt)
			sqlite3_clear_bindings(reindexStmt)
			bindInt(reindexStmt, index: 1, value: index)
			bindUUID(reindexStmt, index: 2, value: memberID)
			try stepDone(reindexStmt)
		}

		if let group = try fetchSplitGroup(id: groupID) {
			var adjusted = group.ratios
			if let removedSplitOrder, adjusted.indices.contains(removedSplitOrder), adjusted.count > remainingIDs.count {
				adjusted.remove(at: removedSplitOrder)
			}
			let normalized = SplitGroupRecord.normalizedRatios(adjusted, count: remainingIDs.count)
			try updateSplitGroupRatiosRow(groupID: groupID, ratios: normalized)
		}
	}

	private func alignSplitMemberContainer(_ member: SidebarItemRecord, toAnchor anchor: SidebarItemRecord) throws {
		let sourceSiblings = try containerItemIDs(
			profileID: member.profileID,
			section: member.section,
			spaceID: member.spaceID,
			parentFolderID: member.parentFolderID,
			excluding: member.id
		)
		let stmt = try prepare(
			"UPDATE sidebar_items SET section = ?, space_id = ?, parent_folder_id = ? WHERE id = ?;"
		)
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: anchor.section.rawValue)
		bindUUID(stmt, index: 2, value: anchor.spaceID)
		bindUUID(stmt, index: 3, value: anchor.parentFolderID)
		bindUUID(stmt, index: 4, value: member.id)
		try stepDone(stmt)

		if anchor.section == .pinned, (member.anchorURL == nil || member.anchorURL?.isEmpty == true),
		   let current = member.currentURL, !current.isEmpty {
			let anchorStmt = try prepare("UPDATE sidebar_items SET anchor_url = ? WHERE id = ?;")
			defer { sqlite3_finalize(anchorStmt) }
			bindString(anchorStmt, index: 1, value: current)
			bindUUID(anchorStmt, index: 2, value: member.id)
			try stepDone(anchorStmt)
		}

		try reindexContainer(sourceSiblings)
	}

	private func makeItemsContiguous(_ itemIDs: [UUID], anchoredAt anchor: SidebarItemRecord) throws {
		let memberSet = Set(itemIDs)
		let allSiblings = try containerItemIDs(
			profileID: anchor.profileID,
			section: anchor.section,
			spaceID: anchor.spaceID,
			parentFolderID: anchor.parentFolderID,
			excluding: nil
		)
		var sameContainerMemberIDs: [UUID] = []
		for id in itemIDs {
			if let fetched = try fetchItem(id: id),
			   fetched.section == anchor.section,
			   fetched.spaceID == anchor.spaceID,
			   fetched.parentFolderID == anchor.parentFolderID {
				sameContainerMemberIDs.append(id)
			}
		}
		guard sameContainerMemberIDs.count >= 2 else { return }

		let nonMembers = allSiblings.filter { !memberSet.contains($0) }
		let anchorPosInAll = allSiblings.firstIndex(of: anchor.id) ?? 0
		let nonMembersBeforeAnchor = allSiblings.prefix(anchorPosInAll).filter { !memberSet.contains($0) }.count
		var reordered = nonMembers
		let insertAt = max(0, min(nonMembersBeforeAnchor, reordered.count))
		reordered.insert(contentsOf: sameContainerMemberIDs, at: insertAt)
		try reindexContainer(reordered)
	}

	func insertSplitGroupRow(_ group: SplitGroupRecord) throws {
		let ratiosJSON = try encodeRatios(group.ratios)
		let stmt = try prepare(
			"""
			INSERT INTO split_groups (id, profile_id, space_id, ratios_json, orientation, created_at)
			VALUES (?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: group.id)
		bindUUID(stmt, index: 2, value: group.profileID)
		bindUUID(stmt, index: 3, value: group.spaceID)
		bindString(stmt, index: 4, value: ratiosJSON)
		bindString(stmt, index: 5, value: group.orientation.rawValue)
		bindDate(stmt, index: 6, value: group.createdAt)
		try stepDone(stmt)
	}

	private func updateSplitGroupRatiosRow(groupID: UUID, ratios: [Double]) throws {
		let ratiosJSON = try encodeRatios(ratios)
		let stmt = try prepare("UPDATE split_groups SET ratios_json = ? WHERE id = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: ratiosJSON)
		bindUUID(stmt, index: 2, value: groupID)
		try stepDone(stmt)
		try requireChanges(entity: "split group", id: groupID)
	}

	private func updateSplitGroupOrientationRow(groupID: UUID, orientation: SplitOrientation) throws {
		let stmt = try prepare("UPDATE split_groups SET orientation = ? WHERE id = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: orientation.rawValue)
		bindUUID(stmt, index: 2, value: groupID)
		try stepDone(stmt)
		try requireChanges(entity: "split group", id: groupID)
	}

	func loadSplitGroups() throws -> [SplitGroupRecord] {
		let stmt = try prepare(
			"SELECT id, profile_id, space_id, ratios_json, orientation, created_at FROM split_groups ORDER BY created_at ASC;"
		)
		defer { sqlite3_finalize(stmt) }
		var result: [SplitGroupRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readSplitGroupRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func fetchSplitGroup(id: UUID) throws -> SplitGroupRecord? {
		let stmt = try prepare(
			"SELECT id, profile_id, space_id, ratios_json, orientation, created_at FROM split_groups WHERE id = ?;"
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readSplitGroupRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func splitGroupMemberIDs(groupID: UUID) throws -> [UUID] {
		let stmt = try prepare(
			"""
			SELECT id
			FROM sidebar_items
			WHERE split_group_id = ?
			ORDER BY COALESCE(split_order, 2147483647) ASC, sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: groupID)
		var ids: [UUID] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				if let id = try columnUUID(stmt, index: 0) {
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

	private func readSplitGroupRow(_ stmt: OpaquePointer) throws -> SplitGroupRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let profileID = try columnUUID(stmt, index: 1),
		      let ratiosJSON = columnString(stmt, index: 3),
		      let orientationRaw = columnString(stmt, index: 4),
		      let orientation = SplitOrientation(rawValue: orientationRaw),
		      let createdAt = columnDate(stmt, index: 5) else {
			throw WorkspaceStoreError.corruptedData("Invalid split_groups row.")
		}
		let spaceID = try columnUUID(stmt, index: 2)
		let ratios = try decodeRatios(ratiosJSON)
		return SplitGroupRecord(
			id: id,
			profileID: profileID,
			spaceID: spaceID,
			ratios: ratios,
			orientation: orientation,
			createdAt: createdAt
		)
	}

	private func encodeRatios(_ ratios: [Double]) throws -> String {
		let data = try encoder.encode(ratios)
		guard let string = String(data: data, encoding: .utf8) else {
			throw WorkspaceStoreError.invalidInput("Unable to encode split ratios as UTF-8.")
		}
		return string
	}

	private func decodeRatios(_ json: String) throws -> [Double] {
		guard let data = json.data(using: .utf8) else {
			throw WorkspaceStoreError.corruptedData("Invalid UTF-8 in ratios_json.")
		}
		do {
			return try decoder.decode([Double].self, from: data)
		} catch {
			throw WorkspaceStoreError.corruptedData("Failed to decode ratios_json: \(error)")
		}
	}
}
