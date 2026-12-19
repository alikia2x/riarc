import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Atomic Workspace Patch Application (Universal Undo / Redo)

	func loadAllArchives(profileID: UUID) throws -> [ArchiveRecord] {
		try loadArchives(profileID: profileID, limit: nil)
	}

	/// Applies a symmetric workspace patch (`from` -> `to`) inside a single atomic
	/// SQLite transaction. All foreign-key dependencies are respected during both
	/// deletions and upserts, surviving tab live browsing state is preserved when
	/// unchanged by the patch, and parent-child folder swaps execute in two passes.
	func applyWorkspacePatch(
		from source: WorkspacePatchSlice,
		to target: WorkspacePatchSlice,
		forceResetBrowsingItemIDs: Set<UUID> = []
	) throws {
		try withTransaction {
			let existingProfileIDs = Set(try loadProfiles().map(\.id))
			let requiredProfileIDs = target.referencedProfileIDs
			guard requiredProfileIDs.isSubset(of: existingProfileIDs) else {
				throw WorkspaceStoreError.notFound("Referenced profile no longer exists.")
			}

			let targetArchiveIDs = Set(target.archives.map(\.id))
			let targetItemIDs = Set(target.items.map(\.id))
			let targetGroupIDs = Set(target.splitGroups.map(\.id))
			let targetSpaceIDs = Set(target.spaces.map(\.id))

			let removedArchiveIDs = source.archives.map(\.id).filter { !targetArchiveIDs.contains($0) }
			let removedItemIDs = source.items.map(\.id).filter { !targetItemIDs.contains($0) }
			let removedGroupIDs = source.splitGroups.map(\.id).filter { !targetGroupIDs.contains($0) }
			let removedSpaceIDs = source.spaces.map(\.id).filter { !targetSpaceIDs.contains($0) }

			// 1. Delete removed archives.
			if !removedArchiveIDs.isEmpty {
				let stmt = try prepare("DELETE FROM archives WHERE id = ?;")
				defer { sqlite3_finalize(stmt) }
				for archiveID in removedArchiveIDs {
					sqlite3_reset(stmt)
					sqlite3_clear_bindings(stmt)
					bindUUID(stmt, index: 1, value: archiveID)
					try stepDone(stmt)
				}
			}

			// 2. Detach any items pointing to split groups being removed.
			if !removedGroupIDs.isEmpty {
				let stmt = try prepare(
					"UPDATE sidebar_items SET split_group_id = NULL, split_order = NULL WHERE split_group_id = ?;"
				)
				defer { sqlite3_finalize(stmt) }
				for groupID in removedGroupIDs {
					sqlite3_reset(stmt)
					sqlite3_clear_bindings(stmt)
					bindUUID(stmt, index: 1, value: groupID)
					try stepDone(stmt)
				}
			}

			// 3. Detach children of removed items before deleting so ON DELETE CASCADE
			//    never wipes surviving reparented items, then delete removed items
			//    children-before-parents.
			if !removedItemIDs.isEmpty {
				let detachParentStmt = try prepare("UPDATE sidebar_items SET parent_folder_id = NULL WHERE parent_folder_id = ?;")
				defer { sqlite3_finalize(detachParentStmt) }
				for itemID in removedItemIDs {
					sqlite3_reset(detachParentStmt)
					sqlite3_clear_bindings(detachParentStmt)
					bindUUID(detachParentStmt, index: 1, value: itemID)
					try stepDone(detachParentStmt)
				}

				let removedItemsByID = Dictionary(uniqueKeysWithValues: source.items.map { ($0.id, $0) })
				let orderedRemoved = Self.topologicallySortedItems(
					removedItemIDs.compactMap { removedItemsByID[$0] }
				).reversed()
				let clearActiveStmt = try prepare("UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ?;")
				defer { sqlite3_finalize(clearActiveStmt) }
				let deleteStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
				defer { sqlite3_finalize(deleteStmt) }
				for item in orderedRemoved {
					sqlite3_reset(clearActiveStmt)
					sqlite3_clear_bindings(clearActiveStmt)
					bindUUID(clearActiveStmt, index: 1, value: item.id)
					try stepDone(clearActiveStmt)

					sqlite3_reset(deleteStmt)
					sqlite3_clear_bindings(deleteStmt)
					bindUUID(deleteStmt, index: 1, value: item.id)
					try stepDone(deleteStmt)
				}
			}

			// 4. Delete removed split groups.
			if !removedGroupIDs.isEmpty {
				let stmt = try prepare("DELETE FROM split_groups WHERE id = ?;")
				defer { sqlite3_finalize(stmt) }
				for groupID in removedGroupIDs {
					sqlite3_reset(stmt)
					sqlite3_clear_bindings(stmt)
					bindUUID(stmt, index: 1, value: groupID)
					try stepDone(stmt)
				}
			}

			// 5. Upsert target spaces before deleting removed spaces so active_space_id
			//    and cross-space item moves always have valid target spaces.
			for space in target.spaces {
				try upsertSpaceRow(space)
			}

			// 6. Upsert target split groups (spaces already exist).
			for group in target.splitGroups {
				try upsertSplitGroupRow(group)
			}

			// 7. Upsert target sidebar items in two passes:
			//    Pass 1 writes every target row with parent_folder_id = NULL (preserving
			//    subsequent live browsing state on surviving tabs whose browsing fields
			//    were not mutated by the patch) so parent-child folder inversions never
			//    hit foreign-key conflicts or temporary parent cycles.
			//    Pass 2 applies every final non-nil parent_folder_id.
			let sourceItemsByID = Dictionary(uniqueKeysWithValues: source.items.map { ($0.id, $0) })
			let orderedTargetItems = Self.topologicallySortedItems(target.items)
			var pendingParentUpdates: [(itemID: UUID, parentFolderID: UUID)] = []
			for item in orderedTargetItems {
				var resolvedItem = item
				if item.kind == .tab,
				   !forceResetBrowsingItemIDs.contains(item.id),
				   let sourceItem = sourceItemsByID[item.id],
				   let existing = try fetchItem(id: item.id) {
					if sourceItem.currentURL == item.currentURL {
						resolvedItem.currentURL = existing.currentURL
					}
					if sourceItem.title == item.title {
						resolvedItem.title = existing.title
					}
					if sourceItem.lastActiveAt == item.lastActiveAt {
						resolvedItem.lastActiveAt = existing.lastActiveAt
					}
					if sourceItem.isSleeping == item.isSleeping
						&& sourceItem.savedScrollX == item.savedScrollX
						&& sourceItem.savedScrollY == item.savedScrollY {
						resolvedItem.isSleeping = existing.isSleeping
						resolvedItem.savedScrollX = existing.savedScrollX
						resolvedItem.savedScrollY = existing.savedScrollY
					}
				}
				if let finalParentID = resolvedItem.parentFolderID {
					pendingParentUpdates.append((itemID: resolvedItem.id, parentFolderID: finalParentID))
					resolvedItem.parentFolderID = nil
				}
				try upsertSidebarItemRow(resolvedItem)
			}
			if !pendingParentUpdates.isEmpty {
				let updateParentStmt = try prepare("UPDATE sidebar_items SET parent_folder_id = ? WHERE id = ?;")
				defer { sqlite3_finalize(updateParentStmt) }
				for entry in pendingParentUpdates {
					sqlite3_reset(updateParentStmt)
					sqlite3_clear_bindings(updateParentStmt)
					bindUUID(updateParentStmt, index: 1, value: entry.parentFolderID)
					bindUUID(updateParentStmt, index: 2, value: entry.itemID)
					try stepDone(updateParentStmt)
				}
			}

			// 8. Delete removed spaces after items have been moved/removed.
			if !removedSpaceIDs.isEmpty {
				let stmt = try prepare("DELETE FROM spaces WHERE id = ?;")
				defer { sqlite3_finalize(stmt) }
				for spaceID in removedSpaceIDs {
					sqlite3_reset(stmt)
					sqlite3_clear_bindings(stmt)
					bindUUID(stmt, index: 1, value: spaceID)
					try stepDone(stmt)
				}
			}

			// 9. Upsert target archives.
			for archive in target.archives {
				try upsertArchiveRow(archive)
			}

			// 10. Restore activeSpaceID and collapsedPinnedSpaceIDs metadata.
			if target.hasActiveSpaceChange {
				if let activeSpaceID = target.activeSpaceID, try spaceExists(id: activeSpaceID) {
					try setMetaValue(Self.activeSpaceMetaKey, value: activeSpaceID.uuidString)
				} else {
					try reconcileActiveSpaceMeta()
				}
			} else {
				try reconcileActiveSpaceMeta()
			}

			if let collapsedIDs = target.collapsedPinnedSpaceIDs {
				let liveSpaceIDs = Set(try loadSpaces().map(\.id))
				let filtered = collapsedIDs.intersection(liveSpaceIDs)
				let data = try encoder.encode(filtered.map(\.uuidString).sorted())
				let raw = String(decoding: data, as: UTF8.self)
				try setMetaValue(Self.collapsedPinnedSpacesMetaKey, value: raw)
			}

			// 11. Sanitize any space active_item_id pointing to a missing/moved item.
			try sanitizeSpaceActiveItemReferences()
		}
	}

	private func upsertSpaceRow(_ space: SpaceRecord) throws {
		let themeJSON = try encodeTheme(space.theme)
		let stmt = try prepare(
			"""
			INSERT INTO spaces (
				id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
			ON CONFLICT(id) DO UPDATE SET
				profile_id = excluded.profile_id,
				name = excluded.name,
				icon_name = excluded.icon_name,
				theme_json = excluded.theme_json,
				sort_order = excluded.sort_order,
				active_item_id = excluded.active_item_id,
				created_at = excluded.created_at;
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

	private func upsertSplitGroupRow(_ group: SplitGroupRecord) throws {
		let ratiosData = try encoder.encode(group.ratios)
		let ratiosJSON = String(decoding: ratiosData, as: UTF8.self)
		let stmt = try prepare(
			"""
			INSERT INTO split_groups (
				id, profile_id, space_id, ratios_json, orientation, created_at
			) VALUES (?, ?, ?, ?, ?, ?)
			ON CONFLICT(id) DO UPDATE SET
				profile_id = excluded.profile_id,
				space_id = excluded.space_id,
				ratios_json = excluded.ratios_json,
				orientation = excluded.orientation,
				created_at = excluded.created_at;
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

	private func upsertSidebarItemRow(_ item: SidebarItemRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO sidebar_items (
				id, profile_id, space_id, parent_folder_id, section, kind,
				title, custom_title, anchor_url, current_url, icon_name,
				color_tint_hex, is_collapsed, is_unread, badge_text,
				sort_order, created_at, last_active_at,
				saved_scroll_x, saved_scroll_y, is_sleeping,
				split_group_id, split_order, is_muted
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
			ON CONFLICT(id) DO UPDATE SET
				profile_id = excluded.profile_id,
				space_id = excluded.space_id,
				parent_folder_id = excluded.parent_folder_id,
				section = excluded.section,
				kind = excluded.kind,
				title = excluded.title,
				custom_title = excluded.custom_title,
				anchor_url = excluded.anchor_url,
				current_url = excluded.current_url,
				icon_name = excluded.icon_name,
				color_tint_hex = excluded.color_tint_hex,
				is_collapsed = excluded.is_collapsed,
				is_unread = excluded.is_unread,
				badge_text = excluded.badge_text,
				sort_order = excluded.sort_order,
				created_at = excluded.created_at,
				last_active_at = excluded.last_active_at,
				saved_scroll_x = excluded.saved_scroll_x,
				saved_scroll_y = excluded.saved_scroll_y,
				is_sleeping = excluded.is_sleeping,
				split_group_id = excluded.split_group_id,
				split_order = excluded.split_order,
				is_muted = excluded.is_muted;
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

	private func upsertArchiveRow(_ record: ArchiveRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO archives (
				id, profile_id, space_id, url, title, reason,
				original_section, original_parent_folder_id, original_folder_title,
				original_sort_order, archived_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
			ON CONFLICT(id) DO UPDATE SET
				profile_id = excluded.profile_id,
				space_id = excluded.space_id,
				url = excluded.url,
				title = excluded.title,
				reason = excluded.reason,
				original_section = excluded.original_section,
				original_parent_folder_id = excluded.original_parent_folder_id,
				original_folder_title = excluded.original_folder_title,
				original_sort_order = excluded.original_sort_order,
				archived_at = excluded.archived_at;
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

	private func sanitizeSpaceActiveItemReferences() throws {
		let spaces = try loadSpaces()
		let updateStmt = try prepare("UPDATE spaces SET active_item_id = NULL WHERE id = ?;")
		defer { sqlite3_finalize(updateStmt) }
		for space in spaces {
			guard let activeID = space.activeItemID else { continue }
			let valid: Bool
			if let item = try fetchItem(id: activeID),
			   item.kind == .tab,
			   item.profileID == space.profileID,
			   item.section == .favorite || item.spaceID == space.id {
				valid = true
			} else {
				valid = false
			}
			if !valid {
				sqlite3_reset(updateStmt)
				sqlite3_clear_bindings(updateStmt)
				bindUUID(updateStmt, index: 1, value: space.id)
				try stepDone(updateStmt)
			}
		}
	}

	private static func topologicallySortedItems(_ items: [SidebarItemRecord]) -> [SidebarItemRecord] {
		let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
		var depthCache: [UUID: Int] = [:]

		func depth(of id: UUID, visiting: inout Set<UUID>) -> Int {
			if let cached = depthCache[id] { return cached }
			guard let item = itemsByID[id],
			      let parentID = item.parentFolderID,
			      itemsByID[parentID] != nil,
			      visiting.insert(id).inserted else {
				depthCache[id] = 0
				return 0
			}
			let parentDepth = depth(of: parentID, visiting: &visiting)
			visiting.remove(id)
			let resolved = parentDepth + 1
			depthCache[id] = resolved
			return resolved
		}

		return items.sorted { lhs, rhs in
			var v1: Set<UUID> = []
			var v2: Set<UUID> = []
			let d1 = depth(of: lhs.id, visiting: &v1)
			let d2 = depth(of: rhs.id, visiting: &v2)
			if d1 != d2 { return d1 < d2 }
			if lhs.kind != rhs.kind { return lhs.kind == .folder }
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.id.uuidString < rhs.id.uuidString
		}
	}
}
