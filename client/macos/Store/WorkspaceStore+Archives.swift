import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Archives & Imports

	@discardableResult
	func archiveAndDeleteTodayItem(itemID: UUID, reason: ArchiveReason = .closed) throws -> ArchiveRecord {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard item.section == .today, item.kind == .tab, let spaceID = item.spaceID else {
				throw WorkspaceStoreError.invalidInput("Only Today tab items can be archived via archiveAndDeleteTodayItem.")
			}
			let archived = try archiveTodayItems(spaceID: spaceID, itemIDs: [itemID], reason: reason)
			return archived[0]
		}
	}

	@discardableResult
	func archiveTodayItems(
		spaceID: UUID,
		itemIDs: [UUID],
		reason: ArchiveReason,
		archivedAt: Date = Date(),
		archiveIDsByItemID: [UUID: UUID] = [:]
	) throws -> [ArchiveRecord] {
		var uniqueIDs: [UUID] = []
		var seen: Set<UUID> = []
		for itemID in itemIDs where seen.insert(itemID).inserted {
			uniqueIDs.append(itemID)
		}
		guard !uniqueIDs.isEmpty else { return [] }

		return try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			var validatedItems: [SidebarItemRecord] = []
			validatedItems.reserveCapacity(uniqueIDs.count)
			for itemID in uniqueIDs {
				guard let item = try fetchItem(id: itemID) else {
					throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
				}
				guard item.spaceID == spaceID else {
					throw WorkspaceStoreError.invalidContainer(
						"Item \(itemID.uuidString) does not belong to space \(spaceID.uuidString)."
					)
				}
				guard item.section == .today, item.kind == .tab else {
					throw WorkspaceStoreError.invalidInput("Only Today tab items can be archived.")
				}
				validatedItems.append(item)
			}

			var folderTitleCache: [UUID: String] = [:]
			var records: [ArchiveRecord] = []
			records.reserveCapacity(validatedItems.count)
			var affectedParentIDs: [UUID?] = []
			var seenParentKeys: Set<String> = []

			for item in validatedItems {
				var folderTitle: String?
				if let parentID = item.parentFolderID {
					if let cached = folderTitleCache[parentID] {
						folderTitle = cached
					} else if let parent = try fetchItem(id: parentID) {
						folderTitle = parent.displayTitle
						folderTitleCache[parentID] = parent.displayTitle
					}
				}
				let record = ArchiveRecord(
					id: archiveIDsByItemID[item.id] ?? UUID(),
					profileID: item.profileID,
					spaceID: item.spaceID,
					url: item.effectiveURL ?? "",
					title: item.displayTitle,
					reason: reason,
					originalSection: item.section,
					originalParentFolderID: item.parentFolderID,
					originalFolderTitle: folderTitle,
					originalSortOrder: item.sortOrder,
					archivedAt: archivedAt
				)
				try insertArchiveRow(record)
				records.append(record)

				let parentKey = item.parentFolderID?.uuidString ?? "root"
				if seenParentKeys.insert(parentKey).inserted {
					affectedParentIDs.append(item.parentFolderID)
				}
			}

			let affectedSplitGroupIDs = Set(validatedItems.compactMap(\.splitGroupID))
			try clearActiveItemReferences(for: uniqueIDs)

			let deleteStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			for itemID in uniqueIDs {
				sqlite3_reset(deleteStmt)
				sqlite3_clear_bindings(deleteStmt)
				bindUUID(deleteStmt, index: 1, value: itemID)
				try stepDone(deleteStmt)
			}

			try reconcileSplitGroups(groupIDs: affectedSplitGroupIDs)

			for parentFolderID in affectedParentIDs {
				let remaining = try containerItemIDs(
					profileID: profileID,
					section: .today,
					spaceID: spaceID,
					parentFolderID: parentFolderID,
					excluding: nil
				)
				try reindexContainer(remaining)
			}

			return records
		}
	}

	@discardableResult
	func archiveAndDeleteFolderSubtree(
		folderID: UUID,
		reason: ArchiveReason = .closed,
		archivedAt: Date = Date(),
		archiveIDsByItemID: [UUID: UUID] = [:]
	) throws -> (deletedItems: [SidebarItemRecord], archives: [ArchiveRecord]) {
		try withTransaction {
			guard let folder = try fetchItem(id: folderID) else {
				throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
			}
			guard folder.kind == .folder else {
				throw WorkspaceStoreError.invalidInput("Item \(folderID.uuidString) is not a folder.")
			}

			let subtreeIDs = try collectSubtreeIDs(rootID: folderID)
			var deletedItems: [SidebarItemRecord] = []
			deletedItems.reserveCapacity(subtreeIDs.count)
			var folderTitleCache: [UUID: String] = [:]
			for id in subtreeIDs {
				guard let item = try fetchItem(id: id) else { continue }
				deletedItems.append(item)
				if item.kind == .folder {
					folderTitleCache[item.id] = item.displayTitle
				}
			}

			var archives: [ArchiveRecord] = []
			for item in deletedItems where item.kind == .tab {
				var folderTitle: String?
				if let parentID = item.parentFolderID {
					if let cached = folderTitleCache[parentID] {
						folderTitle = cached
					} else if let parent = try fetchItem(id: parentID) {
						folderTitle = parent.displayTitle
						folderTitleCache[parentID] = parent.displayTitle
					}
				}
				let record = ArchiveRecord(
					id: archiveIDsByItemID[item.id] ?? UUID(),
					profileID: item.profileID,
					spaceID: item.spaceID,
					url: item.effectiveURL ?? "",
					title: item.displayTitle,
					reason: reason,
					originalSection: item.section,
					originalParentFolderID: item.parentFolderID,
					originalFolderTitle: folderTitle,
					originalSortOrder: item.sortOrder,
					archivedAt: archivedAt
				)
				try insertArchiveRow(record)
				archives.append(record)
			}

			let affectedSplitGroupIDs = Set(deletedItems.compactMap(\.splitGroupID))
			try clearActiveItemReferences(for: subtreeIDs)

			let deleteStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			bindUUID(deleteStmt, index: 1, value: folderID)
			try stepDone(deleteStmt)

			try reconcileSplitGroups(groupIDs: affectedSplitGroupIDs)

			let remaining = try containerItemIDs(
				profileID: folder.profileID,
				section: folder.section,
				spaceID: folder.spaceID,
				parentFolderID: folder.parentFolderID,
				excluding: nil
			)
			try reindexContainer(remaining)

			return (deletedItems: deletedItems, archives: archives)
		}
	}

	func listArchives(profileID: UUID, limit: Int = 100) throws -> [ArchiveRecord] {
		guard limit > 0 else { return [] }
		return try loadArchives(profileID: profileID, limit: limit)
	}

	func searchArchives(profileID: UUID, query: String, limit: Int = 50) throws -> [ArchiveRecord] {
		guard limit > 0 else { return [] }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return try loadArchives(profileID: profileID, limit: limit)
		}

		let lowercasedQuery = trimmed.lowercased()
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, url, title, reason,
			       original_section, original_parent_folder_id, original_folder_title,
			       original_sort_order, archived_at
			FROM archives
			WHERE profile_id = ?
			  AND (INSTR(LOWER(title), ?) > 0 OR INSTR(LOWER(url), ?) > 0)
			ORDER BY archived_at DESC, rowid DESC
			LIMIT ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: lowercasedQuery)
		bindString(stmt, index: 3, value: lowercasedQuery)
		bindInt(stmt, index: 4, value: limit)

		var result: [ArchiveRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readArchiveRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	@discardableResult
	func restoreArchivedItem(archiveID: UUID) throws -> SidebarItemRecord {
		try withTransaction {
			guard let archive = try fetchArchive(id: archiveID) else {
				throw WorkspaceStoreError.notFound("archive \(archiveID.uuidString)")
			}

			let targetSpaceID: UUID
			if let origSpaceID = archive.spaceID,
			   try spaceProfileID(id: origSpaceID) == archive.profileID {
				targetSpaceID = origSpaceID
			} else if let fallbackSpaceID = try firstSpaceID(forProfile: archive.profileID) {
				targetSpaceID = fallbackSpaceID
			} else {
				throw WorkspaceStoreError.notFound("space for profile \(archive.profileID.uuidString)")
			}

			var targetParentFolderID: UUID?
			if let origParentID = archive.originalParentFolderID,
			   let parent = try fetchItem(id: origParentID),
			   parent.kind == .folder,
			   parent.section == .today,
			   parent.spaceID == targetSpaceID,
			   parent.profileID == archive.profileID {
				targetParentFolderID = origParentID
			}

			var siblings = try containerItemIDs(
				profileID: archive.profileID,
				section: .today,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				excluding: nil
			)
			let desiredOrder = archive.originalSortOrder ?? siblings.count
			let insertionIndex = max(0, min(desiredOrder, siblings.count))
			let now = Date()
			let restored = SidebarItemRecord(
				profileID: archive.profileID,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				section: .today,
				kind: .tab,
				title: archive.title.isEmpty ? archive.url : archive.title,
				anchorURL: nil,
				currentURL: archive.url.isEmpty ? nil : archive.url,
				sortOrder: insertionIndex,
				createdAt: now,
				lastActiveAt: now
			)
			try insertItemRow(restored)
			siblings.insert(restored.id, at: insertionIndex)
			try reindexContainer(siblings)

			let deleteStmt = try prepare("DELETE FROM archives WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			bindUUID(deleteStmt, index: 1, value: archiveID)
			try stepDone(deleteStmt)

			return restored
		}
	}

	func deleteArchive(archiveID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM archives WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: archiveID)
			try stepDone(stmt)
			try requireChanges(entity: "archive", id: archiveID)
		}
	}

	func clearArchives(profileID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM archives WHERE profile_id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			try stepDone(stmt)
		}
	}

	func applyImport(
		profiles: [ProfileRecord],
		spaces: [SpaceRecord],
		items: [SidebarItemRecord],
		splitGroups: [SplitGroupRecord] = [],
		setActiveSpaceID: UUID? = nil
	) throws {
		try withTransaction {
			var seenProfileIDs: Set<UUID> = []
			for profile in profiles {
				guard seenProfileIDs.insert(profile.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate profile ID in import: \(profile.id.uuidString)")
				}
				guard ProfileKeySanitizer.isValid(profile.engineKey) else {
					throw WorkspaceStoreError.invalidInput("Invalid profile engine key: \(profile.engineKey)")
				}
				try insertProfileRow(profile)
			}

			var seenSpaceIDs: Set<UUID> = []
			for space in spaces {
				guard seenSpaceIDs.insert(space.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate space ID in import: \(space.id.uuidString)")
				}
				try insertSpaceRow(space)
			}

			var seenSplitGroupIDs: Set<UUID> = []
			for splitGroup in splitGroups {
				guard seenSplitGroupIDs.insert(splitGroup.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate split group ID in import: \(splitGroup.id.uuidString)")
				}
				try insertSplitGroupRow(splitGroup)
			}

			for item in try topologicallySortedItems(items) {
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

			if let setActiveSpaceID {
				guard try spaceExists(id: setActiveSpaceID) else {
					throw WorkspaceStoreError.notFound("space \(setActiveSpaceID.uuidString)")
				}
				try setMetaValue(Self.activeSpaceMetaKey, value: setActiveSpaceID.uuidString)
			}
		}
	}

	// MARK: - Internal Archive Helpers

	func insertArchiveRow(_ record: ArchiveRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO archives (
				id, profile_id, space_id, url, title, reason,
				original_section, original_parent_folder_id, original_folder_title,
				original_sort_order, archived_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: record.id)
		bindUUID(stmt, index: 2, value: record.profileID)
		bindUUID(stmt, index: 3, value: record.spaceID)
		bindString(stmt, index: 4, value: record.url)
		bindString(stmt, index: 5, value: record.title)
		bindString(stmt, index: 6, value: record.reason.rawValue)
		bindString(stmt, index: 7, value: record.originalSection.rawValue)
		bindUUID(stmt, index: 8, value: record.originalParentFolderID)
		bindString(stmt, index: 9, value: record.originalFolderTitle)
		bindInt(stmt, index: 10, value: record.originalSortOrder)
		bindDate(stmt, index: 11, value: record.archivedAt)
		try stepDone(stmt)
	}

	func loadArchives(spaceID: UUID) throws -> [ArchiveRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, url, title, reason,
			       original_section, original_parent_folder_id, original_folder_title,
			       original_sort_order, archived_at
			FROM archives
			WHERE space_id = ?
			ORDER BY archived_at DESC, rowid DESC;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: spaceID)

		var result: [ArchiveRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readArchiveRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func loadArchives(profileID: UUID?, limit: Int?) throws -> [ArchiveRecord] {
		var sql = """
		SELECT id, profile_id, space_id, url, title, reason,
		       original_section, original_parent_folder_id, original_folder_title,
		       original_sort_order, archived_at
		FROM archives
		"""
		if profileID != nil {
			sql += " WHERE profile_id = ?"
		}
		sql += " ORDER BY archived_at DESC, rowid DESC"
		if limit != nil {
			sql += " LIMIT ?"
		}
		sql += ";"

		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		var bindIndex: Int32 = 1
		if let profileID {
			bindUUID(stmt, index: bindIndex, value: profileID)
			bindIndex += 1
		}
		if let limit {
			bindInt(stmt, index: bindIndex, value: limit)
		}

		var result: [ArchiveRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readArchiveRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func fetchArchive(id: UUID) throws -> ArchiveRecord? {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, url, title, reason,
			       original_section, original_parent_folder_id, original_folder_title,
			       original_sort_order, archived_at
			FROM archives
			WHERE id = ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readArchiveRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func readArchiveRow(_ stmt: OpaquePointer) throws -> ArchiveRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let rowProfileID = try columnUUID(stmt, index: 1),
		      let url = columnString(stmt, index: 3),
		      let title = columnString(stmt, index: 4),
		      let reasonRaw = columnString(stmt, index: 5),
		      let reason = ArchiveReason(rawValue: reasonRaw),
		      let sectionRaw = columnString(stmt, index: 6),
		      let originalSection = SidebarSection(rawValue: sectionRaw),
		      let archivedAt = columnDate(stmt, index: 10) else {
			throw WorkspaceStoreError.corruptedData("Invalid archives row.")
		}
		return ArchiveRecord(
			id: id,
			profileID: rowProfileID,
			spaceID: try columnUUID(stmt, index: 2),
			url: url,
			title: title,
			reason: reason,
			originalSection: originalSection,
			originalParentFolderID: try columnUUID(stmt, index: 7),
			originalFolderTitle: columnString(stmt, index: 8),
			originalSortOrder: columnInt(stmt, index: 9),
			archivedAt: archivedAt
		)
	}
}
