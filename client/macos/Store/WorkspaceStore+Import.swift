import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Import Provenance & Bundle Persistence

	func recordImportProvenance(_ records: [ImportProvenanceRecord]) throws {
		guard !records.isEmpty else { return }
		try withTransaction {
			try insertImportProvenanceRows(records)
		}
	}

	func loadImportProvenance(
		sourceBrowser: String? = nil,
		sourceProfile: String? = nil,
		profileID: UUID? = nil
	) throws -> [ImportProvenanceRecord] {
		var clauses: [String] = []
		if sourceBrowser != nil { clauses.append("source_browser = ?") }
		if sourceProfile != nil { clauses.append("source_profile = ?") }
		if profileID != nil { clauses.append("profile_id = ?") }

		var sql = """
		SELECT id, source_browser, source_profile, source_item_id,
		       normalized_url, entity_kind, target_id, profile_id, imported_at
		FROM import_provenance
		"""
		if !clauses.isEmpty {
			sql += " WHERE " + clauses.joined(separator: " AND ")
		}
		sql += " ORDER BY imported_at ASC;"

		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		var index: Int32 = 1
		if let sourceBrowser {
			bindString(stmt, index: index, value: sourceBrowser)
			index += 1
		}
		if let sourceProfile {
			bindString(stmt, index: index, value: sourceProfile)
			index += 1
		}
		if let profileID {
			bindUUID(stmt, index: index, value: profileID)
			index += 1
		}

		var result: [ImportProvenanceRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let browser = columnString(stmt, index: 1),
				      let profile = columnString(stmt, index: 2),
				      let kindRaw = columnString(stmt, index: 5),
				      let kind = ImportEntityKind(rawValue: kindRaw),
				      let importedAt = columnDate(stmt, index: 8) else {
					throw WorkspaceStoreError.corruptedData("Invalid import_provenance row.")
				}
				result.append(
					ImportProvenanceRecord(
						id: id,
						sourceBrowser: browser,
						sourceProfile: profile,
						sourceItemID: columnString(stmt, index: 3),
						normalizedURL: columnString(stmt, index: 4),
						entityKind: kind,
						targetID: columnString(stmt, index: 6),
						profileID: try columnUUID(stmt, index: 7),
						importedAt: importedAt
					)
				)
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func deleteImportProvenance(profileID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM import_provenance WHERE profile_id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			try stepDone(stmt)
		}
	}

	func applyImportBundle(
		_ bundle: ImportBundle,
		setActiveSpaceID: UUID? = nil
	) throws {
		try withTransaction {
			var seenProfileIDs: Set<UUID> = []
			for profile in bundle.profiles {
				guard seenProfileIDs.insert(profile.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate profile ID in import: \(profile.id.uuidString)")
				}
				guard ProfileKeySanitizer.isValid(profile.engineKey) else {
					throw WorkspaceStoreError.invalidInput("Invalid profile engine key: \(profile.engineKey)")
				}
				try insertProfileRow(profile)
			}

			var seenSpaceIDs: Set<UUID> = []
			for space in bundle.spaces {
				guard seenSpaceIDs.insert(space.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate space ID in import: \(space.id.uuidString)")
				}
				try insertSpaceRow(space)
			}

			for space in bundle.updatedSpaces {
				if try spaceExists(id: space.id) {
					let themeJSON = try encodeTheme(space.theme)
					let updateStmt = try prepare("UPDATE spaces SET icon_name = ?, theme_json = ?, sort_order = ? WHERE id = ?;")
					defer { sqlite3_finalize(updateStmt) }
					bindString(updateStmt, index: 1, value: space.iconName)
					bindString(updateStmt, index: 2, value: themeJSON)
					sqlite3_bind_int(updateStmt, 3, Int32(space.sortOrder))
					bindUUID(updateStmt, index: 4, value: space.id)
					try stepDone(updateStmt)
				}
			}

			for duplicateID in bundle.removedDuplicateItemIDs {
				let clearActiveStmt = try prepare("UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ?;")
				defer { sqlite3_finalize(clearActiveStmt) }
				bindUUID(clearActiveStmt, index: 1, value: duplicateID)
				try stepDone(clearActiveStmt)

				let deleteProvStmt = try prepare("DELETE FROM import_provenance WHERE target_id = ?;")
				defer { sqlite3_finalize(deleteProvStmt) }
				bindString(deleteProvStmt, index: 1, value: duplicateID.uuidString)
				try stepDone(deleteProvStmt)

				let deleteItemStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
				defer { sqlite3_finalize(deleteItemStmt) }
				bindUUID(deleteItemStmt, index: 1, value: duplicateID)
				try stepDone(deleteItemStmt)
			}

			for replacedID in bundle.replacedSpaceIDs where !seenSpaceIDs.contains(replacedID) {
				let deleteStmt = try prepare("DELETE FROM spaces WHERE id = ?;")
				defer { sqlite3_finalize(deleteStmt) }
				bindUUID(deleteStmt, index: 1, value: replacedID)
				try stepDone(deleteStmt)
			}

			var seenSplitGroupIDs: Set<UUID> = []
			for splitGroup in bundle.splitGroups {
				guard seenSplitGroupIDs.insert(splitGroup.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate split group ID in import: \(splitGroup.id.uuidString)")
				}
				try insertSplitGroupRow(splitGroup)
			}

			let importTimestamp = Date()
			for var item in try topologicallySortedItems(bundle.items) {
				if item.kind == .tab && item.section == .today {
					// Ensure every imported Today tab starts its Auto-Archive window at import time.
					item.lastActiveAt = max(item.lastActiveAt ?? importTimestamp, importTimestamp)
				}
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

			for (spaceID, itemID) in bundle.activeItemIDBySpaceID {
				if try spaceExists(id: spaceID), let item = try fetchItem(id: itemID),
				   item.kind == .tab, (item.section == .favorite || item.spaceID == spaceID) {
					try setActiveItem(spaceID: spaceID, itemID: itemID)
				}
			}

			if !bundle.collapsedPinnedSpaceIDs.isEmpty {
				var collapsed = try loadCollapsedPinnedSpaceIDs()
				collapsed.formUnion(bundle.collapsedPinnedSpaceIDs)
				try setCollapsedPinnedSpaceIDs(collapsed)
			}

			for archive in bundle.archives {
				try insertArchiveRow(archive)
			}

			if !bundle.provenance.isEmpty {
				try insertImportProvenanceRows(bundle.provenance)
			}

			if let setActiveSpaceID {
				guard try spaceExists(id: setActiveSpaceID) else {
					throw WorkspaceStoreError.notFound("space \(setActiveSpaceID.uuidString)")
				}
				try setMetaValue(Self.activeSpaceMetaKey, value: setActiveSpaceID.uuidString)
			} else if !bundle.replacedSpaceIDs.isEmpty,
			          let currentActiveID = try metaValue(Self.activeSpaceMetaKey).flatMap(UUID.init(uuidString:)),
			          bundle.replacedSpaceIDs.contains(currentActiveID),
			          let fallbackSpaceID = bundle.activeSpaceID ?? bundle.spaces.first?.id {
				try setMetaValue(Self.activeSpaceMetaKey, value: fallbackSpaceID.uuidString)
			}
		}
	}

	private func insertImportProvenanceRows(_ records: [ImportProvenanceRecord]) throws {
		let deleteStaleStmt = try prepare(
			"""
			DELETE FROM import_provenance
			WHERE source_browser = ? AND source_profile = ? AND entity_kind = ? AND source_item_id = ?;
			"""
		)
		defer { sqlite3_finalize(deleteStaleStmt) }

		let stmt = try prepare(
			"""
			INSERT OR IGNORE INTO import_provenance (
				id, source_browser, source_profile, source_item_id,
				normalized_url, entity_kind, target_id, profile_id, imported_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }

		for record in records {
			if let sourceItemID = record.sourceItemID, !sourceItemID.isEmpty, record.entityKind != .archive {
				sqlite3_reset(deleteStaleStmt)
				sqlite3_clear_bindings(deleteStaleStmt)
				bindString(deleteStaleStmt, index: 1, value: record.sourceBrowser)
				bindString(deleteStaleStmt, index: 2, value: record.sourceProfile)
				bindString(deleteStaleStmt, index: 3, value: record.entityKind.rawValue)
				bindString(deleteStaleStmt, index: 4, value: sourceItemID)
				try stepDone(deleteStaleStmt)
			}
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: record.id)
			bindString(stmt, index: 2, value: record.sourceBrowser)
			bindString(stmt, index: 3, value: record.sourceProfile)
			bindString(stmt, index: 4, value: record.sourceItemID)
			bindString(stmt, index: 5, value: record.normalizedURL)
			bindString(stmt, index: 6, value: record.entityKind.rawValue)
			bindString(stmt, index: 7, value: record.targetID)
			bindUUID(stmt, index: 8, value: record.profileID)
			bindDate(stmt, index: 9, value: record.importedAt)
			try stepDone(stmt)
		}
	}
}
