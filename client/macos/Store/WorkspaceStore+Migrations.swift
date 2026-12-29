import Foundation
import SQLite3

extension WorkspaceStore {
	func migrateIfNeeded() throws {
		try execute(
			"""
			CREATE TABLE IF NOT EXISTS schema_migrations (
				version INTEGER PRIMARY KEY,
				applied_at REAL NOT NULL
			);
			"""
		)

		let currentVersion = try querySingleInt("SELECT COALESCE(MAX(version), 0) FROM schema_migrations;") ?? 0
		if currentVersion > 0 && currentVersion < Self.currentSchemaVersion {
			_ = try database.createPreMigrationBackup(
				fromVersion: currentVersion,
				toVersion: Self.currentSchemaVersion
			)
		}
		if currentVersion < 1 {
			try withTransaction {
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS workspace_meta (
						key TEXT PRIMARY KEY,
						value TEXT NOT NULL
					);

					CREATE TABLE IF NOT EXISTS profiles (
						id TEXT PRIMARY KEY,
						engine_key TEXT NOT NULL UNIQUE,
						name TEXT NOT NULL,
						sort_order INTEGER NOT NULL,
						created_at REAL NOT NULL
					);

					CREATE TABLE IF NOT EXISTS spaces (
						id TEXT PRIMARY KEY,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						name TEXT NOT NULL,
						icon_name TEXT NOT NULL,
						theme_json TEXT NOT NULL,
						sort_order INTEGER NOT NULL,
						active_item_id TEXT,
						created_at REAL NOT NULL
					);

					CREATE TABLE IF NOT EXISTS sidebar_items (
						id TEXT PRIMARY KEY,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
						parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE,
						section TEXT NOT NULL,
						kind TEXT NOT NULL,
						title TEXT NOT NULL,
						custom_title TEXT,
						anchor_url TEXT,
						current_url TEXT,
						icon_name TEXT,
						color_tint_hex TEXT,
						is_collapsed INTEGER NOT NULL DEFAULT 0,
						is_unread INTEGER NOT NULL DEFAULT 0,
						badge_text TEXT,
						sort_order INTEGER NOT NULL,
						created_at REAL NOT NULL,
						last_active_at REAL
					);

					CREATE TABLE IF NOT EXISTS archives (
						id TEXT PRIMARY KEY,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL,
						url TEXT NOT NULL,
						title TEXT NOT NULL,
						reason TEXT NOT NULL,
						original_parent_folder_id TEXT,
						original_sort_order INTEGER,
						archived_at REAL NOT NULL
					);

					CREATE TABLE IF NOT EXISTS imported_boosts (
						id TEXT PRIMARY KEY,
						profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE,
						host_pattern TEXT NOT NULL,
						name TEXT NOT NULL,
						css TEXT,
						js TEXT,
						is_enabled INTEGER NOT NULL DEFAULT 1,
						created_at REAL NOT NULL
					);

					CREATE INDEX IF NOT EXISTS idx_sidebar_items_profile_section
						ON sidebar_items(profile_id, section);
					CREATE INDEX IF NOT EXISTS idx_sidebar_items_space_parent_sort
						ON sidebar_items(space_id, parent_folder_id, sort_order);
					CREATE INDEX IF NOT EXISTS idx_archives_profile_archived_at
						ON archives(profile_id, archived_at);
					"""
				)

				let stmt = try prepare("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?);")
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 1)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 2 {
			try withTransaction {
				try ensureColumnExists(
					table: "archives",
					column: "original_section",
					definition: "TEXT NOT NULL DEFAULT 'today'"
				)
				try ensureColumnExists(
					table: "archives",
					column: "original_folder_title",
					definition: "TEXT"
				)
				try ensureColumnExists(
					table: "sidebar_items",
					column: "saved_scroll_x",
					definition: "REAL"
				)
				try ensureColumnExists(
					table: "sidebar_items",
					column: "saved_scroll_y",
					definition: "REAL"
				)
				try ensureColumnExists(
					table: "sidebar_items",
					column: "is_sleeping",
					definition: "INTEGER NOT NULL DEFAULT 0"
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 2)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 3 {
			try withTransaction {
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS downloads (
						id TEXT PRIMARY KEY,
						sdk_download_id INTEGER,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						file_name TEXT NOT NULL,
						target_path TEXT NOT NULL,
						mime_type TEXT NOT NULL,
						received_bytes INTEGER NOT NULL,
						total_bytes INTEGER NOT NULL,
						state TEXT NOT NULL,
						is_paused INTEGER NOT NULL DEFAULT 0,
						started_at REAL NOT NULL,
						updated_at REAL NOT NULL
					);

					CREATE INDEX IF NOT EXISTS idx_downloads_profile_updated
						ON downloads(profile_id, updated_at DESC);
					"""
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 3)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 4 {
			try withTransaction {
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS history_entries (
						id TEXT PRIMARY KEY,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						url TEXT NOT NULL,
						title TEXT NOT NULL,
						visit_count INTEGER NOT NULL DEFAULT 1,
						last_visited_at REAL NOT NULL,
						UNIQUE(profile_id, url)
					);

					CREATE INDEX IF NOT EXISTS idx_history_profile_visited
						ON history_entries(profile_id, last_visited_at DESC);

					CREATE TABLE IF NOT EXISTS site_permissions (
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						origin TEXT NOT NULL,
						permission_type INTEGER NOT NULL,
						decision INTEGER NOT NULL,
						updated_at REAL NOT NULL,
						PRIMARY KEY(profile_id, origin, permission_type)
					);
					"""
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 4)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 5 {
			try withTransaction {
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS split_groups (
						id TEXT PRIMARY KEY,
						profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
						space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
						ratios_json TEXT NOT NULL,
						created_at REAL NOT NULL
					);

					CREATE INDEX IF NOT EXISTS idx_split_groups_profile_space
						ON split_groups(profile_id, space_id);
					"""
				)
				try ensureColumnExists(
					table: "sidebar_items",
					column: "split_group_id",
					definition: "TEXT REFERENCES split_groups(id) ON DELETE SET NULL"
				)
				try ensureColumnExists(
					table: "sidebar_items",
					column: "split_order",
					definition: "INTEGER"
				)
				try execute(
					"""
					CREATE INDEX IF NOT EXISTS idx_sidebar_items_split_group
						ON sidebar_items(split_group_id, split_order);
					"""
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 5)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 6 {
			let splitGroupColumns = try tableColumns(table: "split_groups")
			let needsSplitGroupsRebuild = !splitGroupColumns.contains("profile_id")
			if needsSplitGroupsRebuild {
				try execute("PRAGMA foreign_keys = OFF;")
			}
			do {
				try withTransaction {
					if needsSplitGroupsRebuild {
						try execute(
							"""
							DROP TABLE IF EXISTS split_groups_new;
							CREATE TABLE split_groups_new (
								id TEXT PRIMARY KEY,
								profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
								space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
								ratios_json TEXT NOT NULL,
								created_at REAL NOT NULL
							);
							"""
						)
						if !splitGroupColumns.isEmpty {
							try execute(
								"""
								INSERT INTO split_groups_new (id, profile_id, space_id, ratios_json, created_at)
								SELECT sg.id, s.profile_id, sg.space_id, sg.ratios_json, sg.created_at
								FROM split_groups sg
								JOIN spaces s ON s.id = sg.space_id;
								"""
							)
							let itemColumns = try tableColumns(table: "sidebar_items")
							if itemColumns.contains("split_group_id") {
								try execute(
									"""
									UPDATE sidebar_items
									SET split_group_id = NULL, split_order = NULL
									WHERE split_group_id IS NOT NULL
										AND split_group_id NOT IN (SELECT id FROM split_groups_new);
									"""
								)
							}
							try execute("DROP TABLE split_groups;")
						}
						try execute("ALTER TABLE split_groups_new RENAME TO split_groups;")
					}

					try execute(
						"""
						CREATE INDEX IF NOT EXISTS idx_split_groups_profile_space
							ON split_groups(profile_id, space_id);
						"""
					)
					try ensureColumnExists(
						table: "sidebar_items",
						column: "split_group_id",
						definition: "TEXT REFERENCES split_groups(id) ON DELETE SET NULL"
					)
					try ensureColumnExists(
						table: "sidebar_items",
						column: "split_order",
						definition: "INTEGER"
					)
					try execute(
						"""
						CREATE INDEX IF NOT EXISTS idx_sidebar_items_split_group
							ON sidebar_items(split_group_id, split_order);
						"""
					)

					let stmt = try prepare(
						"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
					)
					defer { sqlite3_finalize(stmt) }
					bindInt(stmt, index: 1, value: 6)
					bindDate(stmt, index: 2, value: Date())
					try stepDone(stmt)
				}
			} catch {
				if needsSplitGroupsRebuild {
					try? execute("PRAGMA foreign_keys = ON;")
				}
				throw error
			}
			if needsSplitGroupsRebuild {
				try execute("PRAGMA foreign_keys = ON;")
				try verifyForeignKeyIntegrity(tables: ["split_groups", "sidebar_items"])
			}
		}

		if currentVersion < 7 {
			try withTransaction {
				try ensureColumnExists(
					table: "split_groups",
					column: "orientation",
					definition: "TEXT NOT NULL DEFAULT 'horizontal'"
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 7)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 8 {
			try withTransaction {
				try ensureColumnExists(
					table: "downloads",
					column: "source_url",
					definition: "TEXT NOT NULL DEFAULT ''"
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 8)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 9 {
			try withTransaction {
				try execute(
					"""
					DROP INDEX IF EXISTS idx_history_profile_visited;
					DROP TABLE IF EXISTS history_entries;
					DROP TABLE IF EXISTS site_permissions;
					DROP TABLE IF EXISTS imported_boosts;
					"""
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 9)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 10 {
			try withTransaction {
				try ensureColumnExists(
					table: "sidebar_items",
					column: "is_muted",
					definition: "INTEGER NOT NULL DEFAULT 0"
				)
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS import_provenance (
						id TEXT PRIMARY KEY,
						source_browser TEXT NOT NULL,
						source_profile TEXT NOT NULL,
						source_item_id TEXT,
						normalized_url TEXT,
						entity_kind TEXT NOT NULL,
						target_id TEXT,
						profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE,
						imported_at REAL NOT NULL
					);

					CREATE INDEX IF NOT EXISTS idx_import_provenance_source_item
						ON import_provenance(source_browser, source_profile, entity_kind, source_item_id);
					CREATE INDEX IF NOT EXISTS idx_import_provenance_url
						ON import_provenance(profile_id, entity_kind, normalized_url);
					"""
				)

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 10)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 11 {
			try withTransaction {
				try repairPreV11ImportedWorkspaceState()

				let stmt = try prepare(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				)
				defer { sqlite3_finalize(stmt) }
				bindInt(stmt, index: 1, value: 11)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}

		if currentVersion < 12 {
			try withTransaction {
				try execute(
					"""
					CREATE TABLE IF NOT EXISTS window_sessions (
						id TEXT PRIMARY KEY,
						frame_descriptor TEXT,
						active_space_id TEXT,
						active_item_by_space_json TEXT NOT NULL DEFAULT '{}',
						sidebar_width REAL,
						is_sidebar_pinned INTEGER,
						z_order INTEGER,
						updated_at INTEGER
					);

					CREATE INDEX IF NOT EXISTS idx_window_sessions_z_order
						ON window_sessions(z_order ASC, updated_at DESC);
					"""
				)

				try withStatement(
					"INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (?, ?);"
				) { stmt in
					bindInt(stmt, index: 1, value: 12)
					bindDate(stmt, index: 2, value: Date())
					try stepDone(stmt)
				}
			}
		}
	}

	private func repairPreV11ImportedWorkspaceState() throws {
		// 1. Deduplicate duplicate Favorites per profile using normalized URL keys.
		let provenancedItemIDs = try loadProvenancedTargetIDs(entityKinds: ["favorite"])
		let favStmt = try prepare(
			"""
			SELECT id, profile_id, anchor_url, current_url, sort_order, created_at
			FROM sidebar_items
			WHERE section = 'favorite' AND kind = 'tab'
			ORDER BY profile_id ASC, sort_order ASC, created_at ASC, id ASC;
			"""
		)
		defer { sqlite3_finalize(favStmt) }
		struct FavRow {
			let id: String
			let profileID: String
			let url: String?
			let sortOrder: Int
			let createdAt: Double
		}
		var favsByProfile: [String: [FavRow]] = [:]
		while true {
			let rc = sqlite3_step(favStmt)
			if rc == SQLITE_ROW {
				guard let id = columnString(favStmt, index: 0),
				      let profileID = columnString(favStmt, index: 1),
				      let sortOrder = columnInt(favStmt, index: 4) else {
					continue
				}
				let anchorURL = columnString(favStmt, index: 2)
				let currentURL = columnString(favStmt, index: 3)
				let createdAt = sqlite3_column_double(favStmt, 5)
				favsByProfile[profileID, default: []].append(
					FavRow(
						id: id,
						profileID: profileID,
						url: anchorURL ?? currentURL,
						sortOrder: sortOrder,
						createdAt: createdAt
					)
				)
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}

		for (_, rows) in favsByProfile where rows.count > 1 {
			let ranked = rows.sorted { lhs, rhs in
				let lhsProv = provenancedItemIDs.contains(lhs.id) ? 0 : 1
				let rhsProv = provenancedItemIDs.contains(rhs.id) ? 0 : 1
				if lhsProv != rhsProv { return lhsProv < rhsProv }
				if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
				if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
				return lhs.id < rhs.id
			}
			var seenKeys: Set<String> = []
			var duplicateIDs: [String] = []
			var keptIDs: [String] = []
			for row in ranked {
				guard let key = ImportURLNormalizer.favoriteComparisonKey(row.url) else {
					keptIDs.append(row.id)
					continue
				}
				if seenKeys.insert(key).inserted {
					keptIDs.append(row.id)
				} else {
					duplicateIDs.append(row.id)
				}
			}
			guard !duplicateIDs.isEmpty else { continue }
			let clearActiveStmt = try prepare("UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ?;")
			defer { sqlite3_finalize(clearActiveStmt) }
			let deleteProvStmt = try prepare("DELETE FROM import_provenance WHERE target_id = ?;")
			defer { sqlite3_finalize(deleteProvStmt) }
			let deleteItemStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(deleteItemStmt) }
			for dupID in duplicateIDs {
				sqlite3_reset(clearActiveStmt)
				sqlite3_clear_bindings(clearActiveStmt)
				bindString(clearActiveStmt, index: 1, value: dupID)
				try stepDone(clearActiveStmt)

				sqlite3_reset(deleteProvStmt)
				sqlite3_clear_bindings(deleteProvStmt)
				bindString(deleteProvStmt, index: 1, value: dupID)
				try stepDone(deleteProvStmt)

				sqlite3_reset(deleteItemStmt)
				sqlite3_clear_bindings(deleteItemStmt)
				bindString(deleteItemStmt, index: 1, value: dupID)
				try stepDone(deleteItemStmt)
			}
			let reindexStmt = try prepare("UPDATE sidebar_items SET sort_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(reindexStmt) }
			for (idx, keptID) in keptIDs.enumerated() {
				sqlite3_reset(reindexStmt)
				sqlite3_clear_bindings(reindexStmt)
				bindInt(reindexStmt, index: 1, value: idx)
				bindString(reindexStmt, index: 2, value: keptID)
				try stepDone(reindexStmt)
			}
		}

		// 2. Inspect spaces for uncalibrated noiseFactor (> 0.15), stale "sparkles" on Arc-imported
		//    spaces, and an untouched empty starter "Personal" space preceding Arc-imported spaces.
		let arcSpaceIDs = try loadProvenancedTargetIDs(entityKinds: ["space"], sourceBrowser: "arc")
		let allProvenancedSpaceIDs = try loadProvenancedTargetIDs(entityKinds: ["space"])
		struct SpaceMigrationRow {
			let id: String
			let name: String
			let iconName: String
			let themeJSON: String
			let sortOrder: Int
			let createdAt: Double
			let itemCount: Int
		}
		let spaceStmt = try prepare(
			"""
			SELECT s.id, s.name, s.icon_name, s.theme_json, s.sort_order, s.created_at,
			       (SELECT COUNT(*) FROM sidebar_items si WHERE si.space_id = s.id)
			FROM spaces s
			ORDER BY s.sort_order ASC, s.created_at ASC, s.id ASC;
			"""
		)
		defer { sqlite3_finalize(spaceStmt) }
		var spaceRows: [SpaceMigrationRow] = []
		while true {
			let rc = sqlite3_step(spaceStmt)
			if rc == SQLITE_ROW {
				guard let id = columnString(spaceStmt, index: 0),
				      let name = columnString(spaceStmt, index: 1),
				      let iconName = columnString(spaceStmt, index: 2),
				      let themeJSON = columnString(spaceStmt, index: 3),
				      let sortOrder = columnInt(spaceStmt, index: 4),
				      let itemCount = columnInt(spaceStmt, index: 6) else {
					continue
				}
				spaceRows.append(
					SpaceMigrationRow(
						id: id,
						name: name,
						iconName: iconName,
						themeJSON: themeJSON,
						sortOrder: sortOrder,
						createdAt: sqlite3_column_double(spaceStmt, 5),
						itemCount: itemCount
					)
				)
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}

		let updateThemeStmt = try prepare("UPDATE spaces SET theme_json = ? WHERE id = ?;")
		defer { sqlite3_finalize(updateThemeStmt) }
		let clearIconStmt = try prepare("UPDATE spaces SET icon_name = '' WHERE id = ?;")
		defer { sqlite3_finalize(clearIconStmt) }
		for row in spaceRows {
			if let data = row.themeJSON.data(using: .utf8),
			   var theme = try? decoder.decode(SpaceTheme.self, from: data),
			   theme.noiseFactor > 0.15 {
				theme.noiseFactor = min(0.15, max(0.0, theme.noiseFactor * 0.30))
				if let encoded = try? encodeTheme(theme) {
					sqlite3_reset(updateThemeStmt)
					sqlite3_clear_bindings(updateThemeStmt)
					bindString(updateThemeStmt, index: 1, value: encoded)
					bindString(updateThemeStmt, index: 2, value: row.id)
					try stepDone(updateThemeStmt)
				}
			}

			if arcSpaceIDs.contains(row.id) && row.iconName == "sparkles" {
				sqlite3_reset(clearIconStmt)
				sqlite3_clear_bindings(clearIconStmt)
				bindString(clearIconStmt, index: 1, value: row.id)
				try stepDone(clearIconStmt)
			}
		}

		if !arcSpaceIDs.isEmpty,
		   let earliestArcCreatedAt = spaceRows.filter({ arcSpaceIDs.contains($0.id) }).map(\.createdAt).min() {
			var removedStarterIDs: Set<String> = []
			let deleteSpaceStmt = try prepare("DELETE FROM spaces WHERE id = ?;")
			defer { sqlite3_finalize(deleteSpaceStmt) }
			for row in spaceRows
			where row.name == "Personal"
				&& row.iconName == "sparkles"
				&& row.itemCount == 0
				&& !allProvenancedSpaceIDs.contains(row.id)
				&& row.createdAt <= earliestArcCreatedAt {
				sqlite3_reset(deleteSpaceStmt)
				sqlite3_clear_bindings(deleteSpaceStmt)
				bindString(deleteSpaceStmt, index: 1, value: row.id)
				try stepDone(deleteSpaceStmt)
				removedStarterIDs.insert(row.id)
			}
			if !removedStarterIDs.isEmpty {
				let currentActive = try metaValue(Self.activeSpaceMetaKey)
				if let currentActive, removedStarterIDs.contains(currentActive),
				   let fallbackID = spaceRows.first(where: { !removedStarterIDs.contains($0.id) && arcSpaceIDs.contains($0.id) })?.id
					?? spaceRows.first(where: { !removedStarterIDs.contains($0.id) })?.id {
					try setMetaValue(Self.activeSpaceMetaKey, value: fallbackID)
				}
			}
		}
	}

	private func loadProvenancedTargetIDs(entityKinds: [String], sourceBrowser: String? = nil) throws -> Set<String> {
		guard !entityKinds.isEmpty else { return [] }
		let placeholders = Array(repeating: "?", count: entityKinds.count).joined(separator: ", ")
		var sql = "SELECT target_id FROM import_provenance WHERE target_id IS NOT NULL AND entity_kind IN (\(placeholders))"
		if sourceBrowser != nil {
			sql += " AND source_browser = ?"
		}
		sql += ";"
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		var index: Int32 = 1
		for kind in entityKinds {
			bindString(stmt, index: index, value: kind)
			index += 1
		}
		if let sourceBrowser {
			bindString(stmt, index: index, value: sourceBrowser)
		}
		var result: Set<String> = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				if let targetID = columnString(stmt, index: 0) {
					result.insert(targetID)
				}
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func verifyForeignKeyIntegrity(tables: [String]) throws {
		for table in tables {
			let stmt = try prepare("PRAGMA foreign_key_check(\(table));")
			defer { sqlite3_finalize(stmt) }
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				let parent = columnString(stmt, index: 2) ?? "unknown"
				throw WorkspaceStoreError.corruptedData(
					"Foreign key violation in table '\(table)' referencing '\(parent)' after schema migration."
				)
			} else if rc != SQLITE_DONE {
				throw lastSQLiteError()
			}
		}
	}

	func tableColumns(table: String) throws -> Set<String> {
		let stmt = try prepare("PRAGMA table_info(\(table));")
		defer { sqlite3_finalize(stmt) }
		var columns: Set<String> = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				if let name = columnString(stmt, index: 1) {
					columns.insert(name.lowercased())
				}
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return columns
	}

	func ensureColumnExists(table: String, column: String, definition: String) throws {
		let existing = try tableColumns(table: table)
		guard !existing.contains(column.lowercased()) else { return }
		try execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
	}
}
