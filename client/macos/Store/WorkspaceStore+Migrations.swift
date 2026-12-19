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
