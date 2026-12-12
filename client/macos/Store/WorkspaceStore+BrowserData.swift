import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Downloads

	func upsertDownload(_ record: DownloadRecord) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				INSERT INTO downloads (
					id, sdk_download_id, profile_id, file_name, target_path, mime_type,
					received_bytes, total_bytes, state, is_paused, started_at, updated_at
				) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
				ON CONFLICT(id) DO UPDATE SET
					sdk_download_id = excluded.sdk_download_id,
					profile_id = excluded.profile_id,
					file_name = excluded.file_name,
					target_path = excluded.target_path,
					mime_type = excluded.mime_type,
					received_bytes = excluded.received_bytes,
					total_bytes = excluded.total_bytes,
					state = excluded.state,
					is_paused = excluded.is_paused,
					started_at = excluded.started_at,
					updated_at = excluded.updated_at;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: record.id)
			bindUInt64(stmt, index: 2, value: record.sdkDownloadID)
			bindUUID(stmt, index: 3, value: record.profileID)
			bindString(stmt, index: 4, value: record.fileName)
			bindString(stmt, index: 5, value: record.targetPath)
			bindString(stmt, index: 6, value: record.mimeType)
			bindInt64(stmt, index: 7, value: record.receivedBytes)
			bindInt64(stmt, index: 8, value: record.totalBytes)
			bindString(stmt, index: 9, value: record.state.rawValue)
			bindBool(stmt, index: 10, value: record.isPaused)
			bindDate(stmt, index: 11, value: record.startedAt)
			bindDate(stmt, index: 12, value: record.updatedAt)
			try stepDone(stmt)
		}
	}

	func listDownloads(profileID: UUID, limit: Int = 200) throws -> [DownloadRecord] {
		guard limit > 0 else { return [] }
		return try loadDownloads(profileID: profileID, limit: limit)
	}

	func deleteDownload(id: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM downloads WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "download", id: id)
		}
	}

	func clearCompletedDownloads(profileID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM downloads WHERE profile_id = ? AND state != ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			bindString(stmt, index: 2, value: DownloadState.inProgress.rawValue)
			try stepDone(stmt)
		}
	}

	@discardableResult
	func markInProgressDownloadsFailed(at now: Date = Date()) throws -> Int {
		try withTransaction {
			let db = try requireDB()
			let stmt = try prepare(
				"""
				UPDATE downloads
				SET state = ?, is_paused = 0, updated_at = ?
				WHERE state = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: DownloadState.failed.rawValue)
			bindDate(stmt, index: 2, value: now)
			bindString(stmt, index: 3, value: DownloadState.inProgress.rawValue)
			try stepDone(stmt)
			return Int(sqlite3_changes(db))
		}
	}

	// MARK: - History

	@discardableResult
	func recordHistoryVisit(profileID: UUID, url: String, title: String, visitedAt: Date = Date()) throws -> HistoryEntryRecord {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty else {
			throw WorkspaceStoreError.invalidInput("History URL must not be empty.")
		}
		return try withTransaction {
			let stmt = try prepare(
				"""
				INSERT INTO history_entries (
					id, profile_id, url, title, visit_count, last_visited_at
				) VALUES (?, ?, ?, ?, 1, ?)
				ON CONFLICT(profile_id, url) DO UPDATE SET
					visit_count = history_entries.visit_count + 1,
					last_visited_at = excluded.last_visited_at,
					title = CASE
						WHEN excluded.title != '' THEN excluded.title
						ELSE history_entries.title
					END;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: UUID())
			bindUUID(stmt, index: 2, value: profileID)
			bindString(stmt, index: 3, value: trimmedURL)
			bindString(stmt, index: 4, value: title)
			bindDate(stmt, index: 5, value: visitedAt)
			try stepDone(stmt)

			guard let entry = try fetchHistoryEntry(profileID: profileID, url: trimmedURL) else {
				throw WorkspaceStoreError.corruptedData("Missing history entry after upsert.")
			}
			return entry
		}
	}

	func updateHistoryTitle(profileID: UUID, url: String, title: String) throws {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty, !title.isEmpty else { return }
		try withTransaction {
			let stmt = try prepare(
				"""
				UPDATE history_entries
				SET title = ?
				WHERE profile_id = ? AND url = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: title)
			bindUUID(stmt, index: 2, value: profileID)
			bindString(stmt, index: 3, value: trimmedURL)
			try stepDone(stmt)
		}
	}

	func listHistoryEntries(profileID: UUID, limit: Int = 200) throws -> [HistoryEntryRecord] {
		guard limit > 0 else { return [] }
		return try loadHistoryEntries(profileID: profileID, limit: limit)
	}

	func listHistoryEntries() throws -> [HistoryEntryRecord] {
		try loadHistoryEntries(profileID: nil, limit: nil)
	}

	func searchHistory(profileID: UUID, query: String, limit: Int = 100) throws -> [HistoryEntryRecord] {
		guard limit > 0 else { return [] }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return try loadHistoryEntries(profileID: profileID, limit: limit)
		}

		let lowercasedQuery = trimmed.lowercased()
		let stmt = try prepare(
			"""
			SELECT id, profile_id, url, title, visit_count, last_visited_at
			FROM history_entries
			WHERE profile_id = ?
			  AND (INSTR(LOWER(title), ?) > 0 OR INSTR(LOWER(url), ?) > 0)
			ORDER BY last_visited_at DESC, rowid DESC
			LIMIT ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: lowercasedQuery)
		bindString(stmt, index: 3, value: lowercasedQuery)
		bindInt(stmt, index: 4, value: limit)

		var result: [HistoryEntryRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readHistoryRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func deleteHistoryEntry(id: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM history_entries WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "history entry", id: id)
		}
	}

	func clearHistory(profileID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM history_entries WHERE profile_id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			try stepDone(stmt)
		}
	}

	func deleteOriginHistory(profileID: UUID, origin: String) throws {
		let targetOrigin = Self.normalizeSiteOrigin(origin)
		guard !targetOrigin.isEmpty else { return }
		try withTransaction {
			let selectStmt = try prepare("SELECT id, url FROM history_entries WHERE profile_id = ?;")
			defer { sqlite3_finalize(selectStmt) }
			bindUUID(selectStmt, index: 1, value: profileID)

			var matchingIDs: [UUID] = []
			while true {
				let rc = sqlite3_step(selectStmt)
				if rc == SQLITE_ROW {
					guard let id = try columnUUID(selectStmt, index: 0),
					      let url = columnString(selectStmt, index: 1) else {
						throw WorkspaceStoreError.corruptedData("Invalid history_entries row.")
					}
					if Self.normalizeSiteOrigin(url) == targetOrigin {
						matchingIDs.append(id)
					}
				} else if rc == SQLITE_DONE {
					break
				} else {
					throw lastSQLiteError()
				}
			}

			guard !matchingIDs.isEmpty else { return }
			let deleteStmt = try prepare("DELETE FROM history_entries WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			for id in matchingIDs {
				sqlite3_reset(deleteStmt)
				sqlite3_clear_bindings(deleteStmt)
				bindUUID(deleteStmt, index: 1, value: id)
				try stepDone(deleteStmt)
			}
		}
	}

	// MARK: - Site Permissions

	func upsertSitePermission(
		profileID: UUID,
		origin: String,
		permissionType: Int32,
		decision: Int32,
		updatedAt: Date = Date()
	) throws {
		let normalizedOrigin = Self.normalizeSiteOrigin(origin)
		guard !normalizedOrigin.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Site permission origin must not be empty.")
		}
		try withTransaction {
			let stmt = try prepare(
				"""
				INSERT INTO site_permissions (
					profile_id, origin, permission_type, decision, updated_at
				) VALUES (?, ?, ?, ?, ?)
				ON CONFLICT(profile_id, origin, permission_type) DO UPDATE SET
					decision = excluded.decision,
					updated_at = excluded.updated_at;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			bindString(stmt, index: 2, value: normalizedOrigin)
			bindInt(stmt, index: 3, value: Int(permissionType))
			bindInt(stmt, index: 4, value: Int(decision))
			bindDate(stmt, index: 5, value: updatedAt)
			try stepDone(stmt)
		}
	}

	func listSitePermissions(profileID: UUID, origin: String? = nil) throws -> [SitePermissionRecord] {
		let normalizedOrigin = origin.map(Self.normalizeSiteOrigin)
		if let normalizedOrigin, normalizedOrigin.isEmpty {
			return []
		}
		return try loadSitePermissions(profileID: profileID, origin: normalizedOrigin)
	}

	func listAllSitePermissions() throws -> [SitePermissionRecord] {
		try loadSitePermissions(profileID: nil, origin: nil)
	}

	func deleteSitePermission(profileID: UUID, origin: String, permissionType: Int32) throws {
		let normalizedOrigin = Self.normalizeSiteOrigin(origin)
		guard !normalizedOrigin.isEmpty else { return }
		try withTransaction {
			let stmt = try prepare(
				"DELETE FROM site_permissions WHERE profile_id = ? AND origin = ? AND permission_type = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			bindString(stmt, index: 2, value: normalizedOrigin)
			bindInt(stmt, index: 3, value: Int(permissionType))
			try stepDone(stmt)
		}
	}

	func deleteOriginPermissions(profileID: UUID, origin: String) throws {
		let normalizedOrigin = Self.normalizeSiteOrigin(origin)
		guard !normalizedOrigin.isEmpty else { return }
		try withTransaction {
			let stmt = try prepare(
				"DELETE FROM site_permissions WHERE profile_id = ? AND origin = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			bindString(stmt, index: 2, value: normalizedOrigin)
			try stepDone(stmt)
		}
	}

	// MARK: - Internal Browser Data Loaders

	func loadDownloads(profileID: UUID?, limit: Int?) throws -> [DownloadRecord] {
		var sql = """
		SELECT id, sdk_download_id, profile_id, file_name, target_path, mime_type,
		       received_bytes, total_bytes, state, is_paused, started_at, updated_at
		FROM downloads
		"""
		if profileID != nil {
			sql += " WHERE profile_id = ?"
		}
		sql += " ORDER BY updated_at DESC, rowid DESC"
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

		var result: [DownloadRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readDownloadRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func readDownloadRow(_ stmt: OpaquePointer) throws -> DownloadRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let rowProfileID = try columnUUID(stmt, index: 2),
		      let fileName = columnString(stmt, index: 3),
		      let targetPath = columnString(stmt, index: 4),
		      let mimeType = columnString(stmt, index: 5),
		      let receivedBytes = columnInt64(stmt, index: 6),
		      let totalBytes = columnInt64(stmt, index: 7),
		      let stateRaw = columnString(stmt, index: 8),
		      let state = DownloadState(rawValue: stateRaw),
		      let startedAt = columnDate(stmt, index: 10),
		      let updatedAt = columnDate(stmt, index: 11) else {
			throw WorkspaceStoreError.corruptedData("Invalid downloads row.")
		}
		return DownloadRecord(
			id: id,
			sdkDownloadID: columnUInt64(stmt, index: 1),
			profileID: rowProfileID,
			fileName: fileName,
			targetPath: targetPath,
			mimeType: mimeType,
			receivedBytes: receivedBytes,
			totalBytes: totalBytes,
			state: state,
			isPaused: columnBool(stmt, index: 9),
			startedAt: startedAt,
			updatedAt: updatedAt
		)
	}

	static func normalizeSiteOrigin(_ raw: String) -> String {
		if let normalized = URLCleaner.normalizedOrigin(for: raw) {
			return normalized
		}
		return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
	}

	func loadHistoryEntries(profileID: UUID?, limit: Int?) throws -> [HistoryEntryRecord] {
		var sql = """
		SELECT id, profile_id, url, title, visit_count, last_visited_at
		FROM history_entries
		"""
		if profileID != nil {
			sql += " WHERE profile_id = ?"
		}
		sql += " ORDER BY last_visited_at DESC, rowid DESC"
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

		var result: [HistoryEntryRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readHistoryRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	func fetchHistoryEntry(profileID: UUID, url: String) throws -> HistoryEntryRecord? {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, url, title, visit_count, last_visited_at
			FROM history_entries
			WHERE profile_id = ? AND url = ?
			LIMIT 1;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: url)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readHistoryRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func readHistoryRow(_ stmt: OpaquePointer) throws -> HistoryEntryRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let rowProfileID = try columnUUID(stmt, index: 1),
		      let url = columnString(stmt, index: 2),
		      let title = columnString(stmt, index: 3),
		      let visitCount = columnInt(stmt, index: 4),
		      let lastVisitedAt = columnDate(stmt, index: 5) else {
			throw WorkspaceStoreError.corruptedData("Invalid history_entries row.")
		}
		return HistoryEntryRecord(
			id: id,
			profileID: rowProfileID,
			url: url,
			title: title,
			visitCount: visitCount,
			lastVisitedAt: lastVisitedAt
		)
	}

	func loadSitePermissions(profileID: UUID?, origin: String?) throws -> [SitePermissionRecord] {
		var sql = """
		SELECT profile_id, origin, permission_type, decision, updated_at
		FROM site_permissions
		"""
		var clauses: [String] = []
		if profileID != nil {
			clauses.append("profile_id = ?")
		}
		if origin != nil {
			clauses.append("origin = ?")
		}
		if !clauses.isEmpty {
			sql += " WHERE " + clauses.joined(separator: " AND ")
		}
		sql += " ORDER BY origin ASC, permission_type ASC;"

		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		var bindIndex: Int32 = 1
		if let profileID {
			bindUUID(stmt, index: bindIndex, value: profileID)
			bindIndex += 1
		}
		if let origin {
			bindString(stmt, index: bindIndex, value: origin)
		}

		var result: [SitePermissionRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let rowProfileID = try columnUUID(stmt, index: 0),
				      let rowOrigin = columnString(stmt, index: 1),
				      let permissionType = columnInt(stmt, index: 2),
				      let decision = columnInt(stmt, index: 3),
				      let updatedAt = columnDate(stmt, index: 4) else {
					throw WorkspaceStoreError.corruptedData("Invalid site_permissions row.")
				}
				result.append(
					SitePermissionRecord(
						profileID: rowProfileID,
						origin: rowOrigin,
						permissionType: Int32(permissionType),
						decision: Int32(decision),
						updatedAt: updatedAt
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
}
