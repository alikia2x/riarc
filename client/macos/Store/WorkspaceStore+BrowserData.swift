import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - Downloads

	func upsertDownload(_ record: DownloadRecord) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				INSERT INTO downloads (
					id, sdk_download_id, profile_id, file_name, target_path, mime_type, source_url,
					received_bytes, total_bytes, state, is_paused, started_at, updated_at
				) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
				ON CONFLICT(id) DO UPDATE SET
					sdk_download_id = excluded.sdk_download_id,
					profile_id = excluded.profile_id,
					file_name = excluded.file_name,
					target_path = excluded.target_path,
					mime_type = excluded.mime_type,
					source_url = excluded.source_url,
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
			bindString(stmt, index: 7, value: record.sourceURL)
			bindInt64(stmt, index: 8, value: record.receivedBytes)
			bindInt64(stmt, index: 9, value: record.totalBytes)
			bindString(stmt, index: 10, value: record.state.rawValue)
			bindBool(stmt, index: 11, value: record.isPaused)
			bindDate(stmt, index: 12, value: record.startedAt)
			bindDate(stmt, index: 13, value: record.updatedAt)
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

	// MARK: - Internal Browser Data Loaders

	/// Loads bounded downloads for a profile snapshot, always retaining every
	/// active `.inProgress` download regardless of total count or timestamp order.
	func loadSnapshotDownloads(profileID: UUID, limit: Int) throws -> [DownloadRecord] {
		guard limit > 0 else { return [] }
		let activeStmt = try prepare(
			"""
			SELECT id, sdk_download_id, profile_id, file_name, target_path, mime_type, source_url,
			       received_bytes, total_bytes, state, is_paused, started_at, updated_at
			FROM downloads
			WHERE profile_id = ? AND state = ?
			ORDER BY updated_at DESC, rowid DESC;
			"""
		)
		defer { sqlite3_finalize(activeStmt) }
		bindUUID(activeStmt, index: 1, value: profileID)
		bindString(activeStmt, index: 2, value: DownloadState.inProgress.rawValue)

		var active: [DownloadRecord] = []
		while true {
			let rc = sqlite3_step(activeStmt)
			if rc == SQLITE_ROW {
				active.append(try readDownloadRow(activeStmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}

		let remainingBudget = max(0, limit - active.count)
		guard remainingBudget > 0 else {
			return DownloadRecord.boundedForSnapshot(active, limit: limit)
		}

		let inactiveStmt = try prepare(
			"""
			SELECT id, sdk_download_id, profile_id, file_name, target_path, mime_type, source_url,
			       received_bytes, total_bytes, state, is_paused, started_at, updated_at
			FROM downloads
			WHERE profile_id = ? AND state != ?
			ORDER BY updated_at DESC, rowid DESC
			LIMIT ?;
			"""
		)
		defer { sqlite3_finalize(inactiveStmt) }
		bindUUID(inactiveStmt, index: 1, value: profileID)
		bindString(inactiveStmt, index: 2, value: DownloadState.inProgress.rawValue)
		bindInt(inactiveStmt, index: 3, value: remainingBudget)

		var inactive: [DownloadRecord] = []
		while true {
			let rc = sqlite3_step(inactiveStmt)
			if rc == SQLITE_ROW {
				inactive.append(try readDownloadRow(inactiveStmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return DownloadRecord.boundedForSnapshot(active + inactive, limit: limit)
	}

	func loadDownloads(profileID: UUID?, limit: Int?) throws -> [DownloadRecord] {
		var sql = """
		SELECT id, sdk_download_id, profile_id, file_name, target_path, mime_type, source_url,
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
		      let receivedBytes = columnInt64(stmt, index: 7),
		      let totalBytes = columnInt64(stmt, index: 8),
		      let stateRaw = columnString(stmt, index: 9),
		      let state = DownloadState(rawValue: stateRaw),
		      let startedAt = columnDate(stmt, index: 11),
		      let updatedAt = columnDate(stmt, index: 12) else {
			throw WorkspaceStoreError.corruptedData("Invalid downloads row.")
		}
		let sourceURL = columnString(stmt, index: 6) ?? ""
		return DownloadRecord(
			id: id,
			sdkDownloadID: columnUInt64(stmt, index: 1),
			profileID: rowProfileID,
			fileName: fileName,
			targetPath: targetPath,
			mimeType: mimeType,
			sourceURL: sourceURL,
			receivedBytes: receivedBytes,
			totalBytes: totalBytes,
			state: state,
			isPaused: columnBool(stmt, index: 10),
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
}
