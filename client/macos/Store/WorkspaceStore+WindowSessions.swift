import Foundation
import SQLite3

/// Persisted multi-window session state (schema v12 `window_sessions` table).
///
/// Stores each window's independent per-Space active tab mapping in
/// `active_item_by_space_json` so primary-window flushes never clobber another
/// window's Space selection.
struct WindowSessionRecord: Equatable, Sendable {
	var id: UUID
	var frameDescriptor: String?
	var activeSpaceID: UUID?
	var activeItemBySpace: [UUID: UUID]
	var sidebarWidth: Double?
	var isSidebarPinned: Bool?
	var zOrder: Int
	var updatedAt: Int64

	init(
		id: UUID = UUID(),
		frameDescriptor: String? = nil,
		activeSpaceID: UUID? = nil,
		activeItemBySpace: [UUID: UUID] = [:],
		sidebarWidth: Double? = nil,
		isSidebarPinned: Bool? = nil,
		zOrder: Int = 0,
		updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
	) {
		self.id = id
		self.frameDescriptor = frameDescriptor
		self.activeSpaceID = activeSpaceID
		self.activeItemBySpace = activeItemBySpace
		self.sidebarWidth = sidebarWidth
		self.isSidebarPinned = isSidebarPinned
		self.zOrder = zOrder
		self.updatedAt = updatedAt
	}

	init(
		viewport: WindowViewportState,
		frameDescriptor: String? = nil,
		sidebarWidth: Double? = nil,
		isSidebarPinned: Bool? = nil,
		zOrder: Int = 0,
		updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
	) {
		self.init(
			id: viewport.windowID.rawValue,
			frameDescriptor: frameDescriptor,
			activeSpaceID: viewport.activeSpaceID,
			activeItemBySpace: viewport.activeItemBySpace,
			sidebarWidth: sidebarWidth,
			isSidebarPinned: isSidebarPinned,
			zOrder: zOrder,
			updatedAt: updatedAt
		)
	}

	func makeViewportState() -> WindowViewportState {
		WindowViewportState(
			windowID: WindowID(id),
			activeSpaceID: activeSpaceID,
			activeItemBySpace: activeItemBySpace
		)
	}
}

extension WorkspaceStore {
	// MARK: - Window Sessions CRUD (Schema v12)

	func saveWindowSession(_ record: WindowSessionRecord) throws {
		let json = try encodeActiveItemBySpace(record.activeItemBySpace)
		try withTransaction {
			try withStatement(
				"""
				INSERT INTO window_sessions (
					id, frame_descriptor, active_space_id, active_item_by_space_json,
					sidebar_width, is_sidebar_pinned, z_order, updated_at
				) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
				ON CONFLICT(id) DO UPDATE SET
					frame_descriptor = excluded.frame_descriptor,
					active_space_id = excluded.active_space_id,
					active_item_by_space_json = excluded.active_item_by_space_json,
					sidebar_width = excluded.sidebar_width,
					is_sidebar_pinned = excluded.is_sidebar_pinned,
					z_order = excluded.z_order,
					updated_at = excluded.updated_at;
				"""
			) { stmt in
				bindUUID(stmt, index: 1, value: record.id)
				bindString(stmt, index: 2, value: record.frameDescriptor)
				bindUUID(stmt, index: 3, value: record.activeSpaceID)
				bindString(stmt, index: 4, value: json)
				bindDouble(stmt, index: 5, value: record.sidebarWidth)
				if let pinned = record.isSidebarPinned {
					bindBool(stmt, index: 6, value: pinned)
				} else {
					bindInt(stmt, index: 6, value: nil)
				}
				bindInt(stmt, index: 7, value: record.zOrder)
				bindInt64(stmt, index: 8, value: record.updatedAt)
				try stepDone(stmt)
			}
		}
		onWrite?("saveWindowSession")
	}

	func loadWindowSessions() throws -> [WindowSessionRecord] {
		try withStatement(
			"""
			SELECT id, frame_descriptor, active_space_id, active_item_by_space_json,
			       sidebar_width, is_sidebar_pinned, z_order, updated_at
			FROM window_sessions
			ORDER BY z_order ASC, updated_at DESC, id ASC;
			"""
		) { stmt in
			var results: [WindowSessionRecord] = []
			while true {
				let rc = sqlite3_step(stmt)
				if rc == SQLITE_ROW {
					results.append(try readWindowSessionRow(stmt))
				} else if rc == SQLITE_DONE {
					break
				} else {
					throw lastSQLiteError()
				}
			}
			return results
		}
	}

	func loadWindowSession(id: UUID) throws -> WindowSessionRecord? {
		try withStatement(
			"""
			SELECT id, frame_descriptor, active_space_id, active_item_by_space_json,
			       sidebar_width, is_sidebar_pinned, z_order, updated_at
			FROM window_sessions
			WHERE id = ?
			LIMIT 1;
			"""
		) { stmt in
			bindUUID(stmt, index: 1, value: id)
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				return try readWindowSessionRow(stmt)
			} else if rc == SQLITE_DONE {
				return nil
			} else {
				throw lastSQLiteError()
			}
		}
	}

	@discardableResult
	func deleteWindowSession(id: UUID) throws -> Bool {
		try withTransaction {
			try withStatement("DELETE FROM window_sessions WHERE id = ?;") { stmt in
				bindUUID(stmt, index: 1, value: id)
				try stepDone(stmt)
			}
			return try database.changesCount() > 0
		}
	}

	// MARK: - Window Session Encoding & Decoding

	private func readWindowSessionRow(_ stmt: OpaquePointer) throws -> WindowSessionRecord {
		guard let id = try columnUUID(stmt, index: 0) else {
			throw WorkspaceStoreError.corruptedData("window_sessions row is missing id.")
		}
		let frameDescriptor = columnString(stmt, index: 1)
		let activeSpaceID = try columnUUID(stmt, index: 2)
		let activeItemJSON = columnString(stmt, index: 3) ?? "{}"
		let activeItemBySpace = try decodeActiveItemBySpace(activeItemJSON)
		let sidebarWidth = columnDouble(stmt, index: 4)
		let isSidebarPinned = columnInt(stmt, index: 5).map { $0 != 0 }
		let zOrder = columnInt(stmt, index: 6) ?? 0
		let updatedAt = columnInt64(stmt, index: 7) ?? 0

		return WindowSessionRecord(
			id: id,
			frameDescriptor: frameDescriptor,
			activeSpaceID: activeSpaceID,
			activeItemBySpace: activeItemBySpace,
			sidebarWidth: sidebarWidth,
			isSidebarPinned: isSidebarPinned,
			zOrder: zOrder,
			updatedAt: updatedAt
		)
	}

	private func encodeActiveItemBySpace(_ mapping: [UUID: UUID]) throws -> String {
		guard !mapping.isEmpty else { return "{}" }
		var raw: [String: String] = [:]
		raw.reserveCapacity(mapping.count)
		for (spaceID, itemID) in mapping {
			raw[spaceID.uuidString] = itemID.uuidString
		}
		let data = try encoder.encode(raw)
		guard let json = String(data: data, encoding: .utf8) else {
			throw WorkspaceStoreError.corruptedData("Failed to encode active_item_by_space_json.")
		}
		return json
	}

	private func decodeActiveItemBySpace(_ json: String) throws -> [UUID: UUID] {
		let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed != "{}" else { return [:] }
		guard let data = trimmed.data(using: .utf8) else {
			throw WorkspaceStoreError.corruptedData("Invalid UTF-8 in active_item_by_space_json.")
		}
		let raw: [String: String]
		do {
			raw = try decoder.decode([String: String].self, from: data)
		} catch {
			throw WorkspaceStoreError.corruptedData("Invalid JSON in active_item_by_space_json: \(error)")
		}
		var result: [UUID: UUID] = [:]
		result.reserveCapacity(raw.count)
		for (spaceKey, itemValue) in raw {
			guard let spaceID = UUID(uuidString: spaceKey),
			      let itemID = UUID(uuidString: itemValue) else {
				throw WorkspaceStoreError.corruptedData(
					"Invalid UUID pair ('\(spaceKey)': '\(itemValue)') in active_item_by_space_json."
				)
			}
			result[spaceID] = itemID
		}
		return result
	}
}
