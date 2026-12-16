import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Profiles

	func createProfile(_ profile: ProfileRecord) throws {
		guard ProfileKeySanitizer.isValid(profile.engineKey) else {
			throw WorkspaceStoreError.invalidInput("Invalid profile engine key: \(profile.engineKey)")
		}
		try withTransaction {
			try insertProfileRow(profile)
		}
	}

	func renameProfile(id: UUID, name: String) throws {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Profile name must not be empty.")
		}
		try withTransaction {
			let stmt = try prepare("UPDATE profiles SET name = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: trimmed)
			bindUUID(stmt, index: 2, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "profile", id: id)
		}
	}

	func deleteProfile(id: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM profiles WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "profile", id: id)
			try reconcileActiveSpaceMeta()
		}
	}

	// MARK: - Spaces

	func createSpace(_ space: SpaceRecord) throws {
		try withTransaction {
			try insertSpaceRow(space)
		}
	}

	func updateSpace(_ space: SpaceRecord) throws {
		let themeJSON = try encodeTheme(space.theme)
		try withTransaction {
			guard let existingProfileID = try spaceProfileID(id: space.id) else {
				throw WorkspaceStoreError.notFound("space \(space.id.uuidString)")
			}
			var resolvedActiveItemID = space.activeItemID
			if existingProfileID != space.profileID {
				let itemCount = try countItemsInSpace(space.id)
				if itemCount > 0 {
					throw WorkspaceStoreError.invalidInput(
						"Cannot reassign space \(space.id.uuidString) to another profile while it contains sidebar items."
					)
				}
				if let activeID = resolvedActiveItemID {
					let activeItem = try fetchItem(id: activeID)
					if activeItem == nil || activeItem?.profileID != space.profileID || (activeItem?.section != .favorite && activeItem?.spaceID != space.id) {
						resolvedActiveItemID = nil
					}
				}
			}
			let stmt = try prepare(
				"""
				UPDATE spaces
				SET profile_id = ?, name = ?, icon_name = ?, theme_json = ?, sort_order = ?, active_item_id = ?
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: space.profileID)
			bindString(stmt, index: 2, value: space.name)
			bindString(stmt, index: 3, value: space.iconName)
			bindString(stmt, index: 4, value: themeJSON)
			bindInt(stmt, index: 5, value: space.sortOrder)
			bindUUID(stmt, index: 6, value: resolvedActiveItemID)
			bindUUID(stmt, index: 7, value: space.id)
			try stepDone(stmt)
		}
	}

	func reorderSpaces(profileID: UUID? = nil, orderedSpaceIDs: [UUID]) throws {
		try withTransaction {
			for (index, spaceID) in orderedSpaceIDs.enumerated() {
				if let profileID {
					let stmt = try prepare("UPDATE spaces SET sort_order = ? WHERE id = ? AND profile_id = ?;")
					defer { sqlite3_finalize(stmt) }
					bindInt(stmt, index: 1, value: index)
					bindUUID(stmt, index: 2, value: spaceID)
					bindUUID(stmt, index: 3, value: profileID)
					try stepDone(stmt)
					try requireChanges(entity: "space", id: spaceID)
				} else {
					let stmt = try prepare("UPDATE spaces SET sort_order = ? WHERE id = ?;")
					defer { sqlite3_finalize(stmt) }
					bindInt(stmt, index: 1, value: index)
					bindUUID(stmt, index: 2, value: spaceID)
					try stepDone(stmt)
					try requireChanges(entity: "space", id: spaceID)
				}
			}
		}
	}

	func setActiveSpace(id: UUID?) throws {
		onWrite?("setActiveSpace")
		try withTransaction {
			if let id {
				guard try spaceExists(id: id) else {
					throw WorkspaceStoreError.notFound("space \(id.uuidString)")
				}
				try setMetaValue(Self.activeSpaceMetaKey, value: id.uuidString)
			} else {
				try deleteMetaValue(Self.activeSpaceMetaKey)
			}
		}
	}

	func setActiveItem(spaceID: UUID, itemID: UUID?) throws {
		onWrite?("setActiveItem")
		try withTransaction {
			guard let ownerProfileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}
			if let itemID {
				guard let item = try fetchItem(id: itemID) else {
					throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
				}
				guard item.kind == .tab else {
					throw WorkspaceStoreError.invalidInput("Active item must be a tab, not a folder.")
				}
				guard item.profileID == ownerProfileID else {
					throw WorkspaceStoreError.invalidContainer("Active item belongs to a different profile.")
				}
				if item.section != .favorite, item.spaceID != spaceID {
					throw WorkspaceStoreError.invalidContainer("Active item belongs to a different space.")
				}
			}
			let stmt = try prepare("UPDATE spaces SET active_item_id = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			bindUUID(stmt, index: 2, value: spaceID)
			try stepDone(stmt)
		}
	}

	func activateItemTransaction(
		spaceID: UUID,
		itemID: UUID,
		previousItemID: UUID?,
		newActiveSpaceID: UUID? = nil,
		at timestamp: Date
	) throws {
		try withTransaction {
			if let newActiveSpaceID {
				try setActiveSpace(id: newActiveSpaceID)
			}
			if let previousItemID, previousItemID != itemID {
				try updateLastActiveAt(itemID: previousItemID, at: timestamp)
			}
			try setActiveItem(spaceID: spaceID, itemID: itemID)
			try updateLastActiveAt(itemID: itemID, at: timestamp)
		}
	}

	func flushActivationUpdates(
		activeSpaceID: UUID?,
		activeItemIDBySpaceID: [UUID: UUID?],
		lastActiveAtByItemID: [UUID: Date]
	) throws {
		guard activeSpaceID != nil || !activeItemIDBySpaceID.isEmpty || !lastActiveAtByItemID.isEmpty else {
			return
		}
		try withTransaction {
			if let activeSpaceID, try spaceExists(id: activeSpaceID) {
				try setActiveSpace(id: activeSpaceID)
			}
			for (spaceID, itemID) in activeItemIDBySpaceID.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
				guard try spaceExists(id: spaceID) else { continue }
				if let itemID, try fetchItem(id: itemID) == nil {
					continue
				}
				try setActiveItem(spaceID: spaceID, itemID: itemID)
			}
			for (itemID, date) in lastActiveAtByItemID.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
				onWrite?("updateLastActiveAt")
				let stmt = try prepare("UPDATE sidebar_items SET last_active_at = ? WHERE id = ?;")
				defer { sqlite3_finalize(stmt) }
				bindDate(stmt, index: 1, value: date)
				bindUUID(stmt, index: 2, value: itemID)
				try stepDone(stmt)
			}
		}
	}

	func insertAndActivateTodayTabTransaction(
		item: SidebarItemRecord,
		targetIndex: Int?,
		spaceID: UUID,
		previousActiveItemID: UUID?,
		activateInSpace: Bool,
		setSpaceActiveItemOnly: Bool,
		timestamp: Date
	) throws {
		try withTransaction {
			try insertItem(item)
			if let targetIndex {
				try moveItem(
					itemID: item.id,
					toSection: .today,
					spaceID: spaceID,
					parentFolderID: item.parentFolderID,
					index: targetIndex
				)
			}
			if activateInSpace {
				try activateItemTransaction(
					spaceID: spaceID,
					itemID: item.id,
					previousItemID: previousActiveItemID,
					at: timestamp
				)
			} else if setSpaceActiveItemOnly {
				try setActiveItem(spaceID: spaceID, itemID: item.id)
			}
		}
	}

	@discardableResult
	func deleteSpace(id: UUID, archivedAt: Date = Date()) throws -> [ArchiveRecord] {
		try withTransaction {
			let spaceItems = try loadItems().filter { $0.spaceID == id }
			var folderTitlesByID: [UUID: String] = [:]
			for item in spaceItems where item.kind == .folder {
				folderTitlesByID[item.id] = item.displayTitle
			}

			var archivedRecords: [ArchiveRecord] = []
			for item in spaceItems where item.kind == .tab {
				let record = ArchiveRecord(
					id: UUID(),
					profileID: item.profileID,
					spaceID: nil,
					url: item.effectiveURL ?? "",
					title: item.displayTitle,
					reason: .closed,
					originalSection: item.section,
					originalParentFolderID: item.parentFolderID,
					originalFolderTitle: item.parentFolderID.flatMap { folderTitlesByID[$0] },
					originalSortOrder: item.sortOrder,
					archivedAt: archivedAt
				)
				try insertArchiveRow(record)
				archivedRecords.append(record)
			}

			let stmt = try prepare("DELETE FROM spaces WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "space", id: id)
			var collapsed = try loadCollapsedPinnedSpaceIDs()
			if collapsed.remove(id) != nil {
				try persistCollapsedPinnedSpaceIDs(collapsed)
			}
			try reconcileActiveSpaceMeta()
			return archivedRecords
		}
	}

	func setCollapsedPinnedSpaceIDs(_ spaceIDs: Set<UUID>) throws {
		try withTransaction {
			try persistCollapsedPinnedSpaceIDs(spaceIDs)
		}
	}

	func loadCollapsedPinnedSpaceIDs() throws -> Set<UUID> {
		guard let raw = try metaValue(Self.collapsedPinnedSpacesMetaKey),
		      let data = raw.data(using: .utf8) else {
			return []
		}
		let rawIDs = (try? decoder.decode([String].self, from: data)) ?? []
		return Set(rawIDs.compactMap(UUID.init(uuidString:)))
	}

	private func persistCollapsedPinnedSpaceIDs(_ spaceIDs: Set<UUID>) throws {
		if spaceIDs.isEmpty {
			try deleteMetaValue(Self.collapsedPinnedSpacesMetaKey)
			return
		}
		let sorted = spaceIDs.map(\.uuidString).sorted()
		let data = try encoder.encode(sorted)
		guard let string = String(data: data, encoding: .utf8) else {
			throw WorkspaceStoreError.invalidInput("Unable to encode collapsed pinned space IDs as UTF-8.")
		}
		try setMetaValue(Self.collapsedPinnedSpacesMetaKey, value: string)
	}

	func restoreDeletedSpace(
		_ space: SpaceRecord,
		items: [SidebarItemRecord],
		splitGroups: [SplitGroupRecord] = [],
		deletingArchiveIDs: [UUID] = [],
		setActive: Bool
	) throws {
		try withTransaction {
			if !deletingArchiveIDs.isEmpty {
				let deleteArchiveStmt = try prepare("DELETE FROM archives WHERE id = ?;")
				defer { sqlite3_finalize(deleteArchiveStmt) }
				for archiveID in deletingArchiveIDs {
					sqlite3_reset(deleteArchiveStmt)
					sqlite3_clear_bindings(deleteArchiveStmt)
					bindUUID(deleteArchiveStmt, index: 1, value: archiveID)
					try stepDone(deleteArchiveStmt)
				}
			}
			try insertSpaceRow(space)
			for group in splitGroups {
				if try fetchSplitGroup(id: group.id) == nil {
					try insertSplitGroupRow(group)
				}
			}
			for item in try topologicallySortedItems(items) {
				var resolvedItem = item
				if let gid = resolvedItem.splitGroupID, try fetchSplitGroup(id: gid) == nil {
					resolvedItem.splitGroupID = nil
					resolvedItem.splitOrder = nil
				}
				try validateItemContainer(
					itemID: resolvedItem.id,
					profileID: resolvedItem.profileID,
					section: resolvedItem.section,
					spaceID: resolvedItem.spaceID,
					parentFolderID: resolvedItem.parentFolderID,
					isFolder: resolvedItem.kind == .folder
				)
				try insertItemRow(resolvedItem)
			}
			if !splitGroups.isEmpty {
				try reconcileSplitGroups(groupIDs: Set(splitGroups.map(\.id)))
			}
			if let activeID = space.activeItemID, try fetchItem(id: activeID) == nil {
				try setActiveItem(spaceID: space.id, itemID: nil)
			}
			if setActive {
				try setMetaValue(Self.activeSpaceMetaKey, value: space.id.uuidString)
			}
		}
	}

	// MARK: - Internal Row & Meta Operations

	func insertProfileRow(_ profile: ProfileRecord) throws {
		let stmt = try prepare(
			"INSERT INTO profiles (id, engine_key, name, sort_order, created_at) VALUES (?, ?, ?, ?, ?);"
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profile.id)
		bindString(stmt, index: 2, value: profile.engineKey)
		bindString(stmt, index: 3, value: profile.name)
		bindInt(stmt, index: 4, value: profile.sortOrder)
		bindDate(stmt, index: 5, value: profile.createdAt)
		try stepDone(stmt)
	}

	func insertSpaceRow(_ space: SpaceRecord) throws {
		let themeJSON = try encodeTheme(space.theme)
		let stmt = try prepare(
			"""
			INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: space.id)
		bindUUID(stmt, index: 2, value: space.profileID)
		bindString(stmt, index: 3, value: space.name)
		bindString(stmt, index: 4, value: space.iconName)
		bindString(stmt, index: 5, value: themeJSON)
		bindInt(stmt, index: 6, value: space.sortOrder)
		bindUUID(stmt, index: 7, value: space.activeItemID)
		bindDate(stmt, index: 8, value: space.createdAt)
		try stepDone(stmt)
	}

	func loadProfiles() throws -> [ProfileRecord] {
		let stmt = try prepare(
			"SELECT id, engine_key, name, sort_order, created_at FROM profiles ORDER BY sort_order ASC, created_at ASC;"
		)
		defer { sqlite3_finalize(stmt) }

		var result: [ProfileRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let engineKey = columnString(stmt, index: 1),
				      let name = columnString(stmt, index: 2),
				      let sortOrder = columnInt(stmt, index: 3),
				      let createdAt = columnDate(stmt, index: 4) else {
					throw WorkspaceStoreError.corruptedData("Invalid profile row.")
				}
				result.append(ProfileRecord(id: id, engineKey: engineKey, name: name, sortOrder: sortOrder, createdAt: createdAt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func loadSpaces() throws -> [SpaceRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at
			FROM spaces
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }

		var result: [SpaceRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let profileID = try columnUUID(stmt, index: 1),
				      let name = columnString(stmt, index: 2),
				      let iconName = columnString(stmt, index: 3),
				      let themeJSON = columnString(stmt, index: 4),
				      let sortOrder = columnInt(stmt, index: 5),
				      let createdAt = columnDate(stmt, index: 7) else {
					throw WorkspaceStoreError.corruptedData("Invalid space row.")
				}
				let activeItemID = try columnUUID(stmt, index: 6)
				let theme = try decodeTheme(themeJSON)
				result.append(
					SpaceRecord(
						id: id,
						profileID: profileID,
						name: name,
						iconName: iconName,
						theme: theme,
						sortOrder: sortOrder,
						activeItemID: activeItemID,
						createdAt: createdAt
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

	func spaceProfileID(id: UUID) throws -> UUID? {
		let stmt = try prepare("SELECT profile_id FROM spaces WHERE id = ? LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			guard let profileID = try columnUUID(stmt, index: 0) else {
				throw WorkspaceStoreError.corruptedData("Invalid space profile_id.")
			}
			return profileID
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func countItemsInSpace(_ spaceID: UUID) throws -> Int {
		let stmt = try prepare("SELECT COUNT(*) FROM sidebar_items WHERE space_id = ?;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: spaceID)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return columnInt(stmt, index: 0) ?? 0
		} else if rc == SQLITE_DONE {
			return 0
		} else {
			throw lastSQLiteError()
		}
	}

	func spaceExists(id: UUID) throws -> Bool {
		try spaceProfileID(id: id) != nil
	}

	func firstSpaceID(forProfile profileID: UUID) throws -> UUID? {
		let stmt = try prepare("SELECT id FROM spaces WHERE profile_id = ? ORDER BY sort_order ASC, created_at ASC LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try columnUUID(stmt, index: 0)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func metaValue(_ key: String) throws -> String? {
		let stmt = try prepare("SELECT value FROM workspace_meta WHERE key = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return columnString(stmt, index: 0)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func setMetaValue(_ key: String, value: String) throws {
		let stmt = try prepare(
			"INSERT INTO workspace_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
		)
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		bindString(stmt, index: 2, value: value)
		try stepDone(stmt)
	}

	func deleteMetaValue(_ key: String) throws {
		let stmt = try prepare("DELETE FROM workspace_meta WHERE key = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		try stepDone(stmt)
	}

	func reconcileActiveSpaceMeta() throws {
		if let raw = try metaValue(Self.activeSpaceMetaKey),
		   let currentID = UUID(uuidString: raw),
		   try spaceExists(id: currentID) {
			return
		}
		let stmt = try prepare("SELECT id FROM spaces ORDER BY sort_order ASC, created_at ASC LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW, let fallback = columnString(stmt, index: 0) {
			try setMetaValue(Self.activeSpaceMetaKey, value: fallback)
		} else if rc == SQLITE_DONE {
			try deleteMetaValue(Self.activeSpaceMetaKey)
		} else {
			throw lastSQLiteError()
		}
	}

	// MARK: - Theme Serialization

	func encodeTheme(_ theme: SpaceTheme) throws -> String {
		let data = try encoder.encode(theme)
		guard let string = String(data: data, encoding: .utf8) else {
			throw WorkspaceStoreError.invalidInput("Unable to encode SpaceTheme as UTF-8.")
		}
		return string
	}

	func decodeTheme(_ json: String) throws -> SpaceTheme {
		guard let data = json.data(using: .utf8) else {
			throw WorkspaceStoreError.corruptedData("Invalid UTF-8 in theme_json.")
		}
		do {
			return try decoder.decode(SpaceTheme.self, from: data)
		} catch {
			throw WorkspaceStoreError.corruptedData("Failed to decode theme_json: \(error)")
		}
	}
}
