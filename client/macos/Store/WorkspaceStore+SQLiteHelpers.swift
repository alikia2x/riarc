import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension WorkspaceStore {
	// MARK: - SQLite Plumbing

	func requireDB() throws -> OpaquePointer {
		precondition(Thread.isMainThread, "WorkspaceStore must only be accessed on the main thread.")
		guard let db else {
			throw WorkspaceStoreError.storeClosed
		}
		return db
	}

	func withTransaction<T>(_ body: () throws -> T) throws -> T {
		precondition(Thread.isMainThread, "WorkspaceStore must only be accessed on the main thread.")
		let depth = transactionDepth
		if depth == 0 {
			try onBeforeTransaction?()
			try execute("BEGIN IMMEDIATE;")
		} else {
			try execute("SAVEPOINT sp_\(depth);")
		}
		transactionDepth += 1
		defer { transactionDepth -= 1 }
		do {
			let result = try body()
			if depth == 0 {
				try execute("COMMIT;")
			} else {
				try execute("RELEASE SAVEPOINT sp_\(depth);")
			}
			return result
		} catch {
			if depth == 0 {
				try? execute("ROLLBACK;")
			} else {
				try? execute("ROLLBACK TO SAVEPOINT sp_\(depth);")
				try? execute("RELEASE SAVEPOINT sp_\(depth);")
			}
			throw error
		}
	}

	func execute(_ sql: String) throws {
		let db = try requireDB()
		var errorMessage: UnsafeMutablePointer<CChar>?
		let rc = sqlite3_exec(db, sql, nil, nil, &errorMessage)
		if rc != SQLITE_OK {
			let message = errorMessage.map { String(cString: $0) } ?? currentErrorMessage(db)
			if let errorMessage {
				sqlite3_free(errorMessage)
			}
			throw WorkspaceStoreError.sqliteError(code: rc, message: message)
		}
	}

	func prepare(_ sql: String) throws -> OpaquePointer {
		let db = try requireDB()
		var stmt: OpaquePointer?
		let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
		guard rc == SQLITE_OK, let prepared = stmt else {
			throw WorkspaceStoreError.sqliteError(code: rc, message: currentErrorMessage(db))
		}
		return prepared
	}

	func stepDone(_ stmt: OpaquePointer) throws {
		let rc = sqlite3_step(stmt)
		guard rc == SQLITE_DONE else {
			throw lastSQLiteError()
		}
	}

	func querySingleInt(_ sql: String) throws -> Int? {
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return columnInt(stmt, index: 0)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	func requireChanges(entity: String, id: UUID) throws {
		let db = try requireDB()
		guard sqlite3_changes(db) > 0 else {
			throw WorkspaceStoreError.notFound("\(entity) \(id.uuidString)")
		}
	}

	func lastSQLiteError() -> WorkspaceStoreError {
		guard let db else { return .storeClosed }
		return .sqliteError(code: sqlite3_errcode(db), message: currentErrorMessage(db))
	}

	func currentErrorMessage(_ db: OpaquePointer) -> String {
		sqlite3_errmsg(db).map { String(cString: $0) } ?? "SQLite error"
	}

	func bindUUID(_ stmt: OpaquePointer, index: Int32, value: UUID?) {
		bindString(stmt, index: index, value: value?.uuidString)
	}

	func bindString(_ stmt: OpaquePointer, index: Int32, value: String?) {
		if let value {
			_ = value.withCString { cString in
				sqlite3_bind_text(stmt, index, cString, -1, sqliteTransient)
			}
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func bindInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
		if let value {
			sqlite3_bind_int64(stmt, index, Int64(value))
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func bindInt64(_ stmt: OpaquePointer, index: Int32, value: Int64?) {
		if let value {
			sqlite3_bind_int64(stmt, index, value)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func bindUInt64(_ stmt: OpaquePointer, index: Int32, value: UInt64?) {
		if let value {
			sqlite3_bind_int64(stmt, index, Int64(bitPattern: value))
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func bindBool(_ stmt: OpaquePointer, index: Int32, value: Bool) {
		sqlite3_bind_int(stmt, index, value ? 1 : 0)
	}

	func bindDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
		if let value {
			sqlite3_bind_double(stmt, index, value)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func bindDate(_ stmt: OpaquePointer, index: Int32, value: Date?) {
		if let value {
			sqlite3_bind_double(stmt, index, value.timeIntervalSinceReferenceDate)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
		      let cString = sqlite3_column_text(stmt, index) else {
			return nil
		}
		return String(cString: cString)
	}

	func columnUUID(_ stmt: OpaquePointer, index: Int32) throws -> UUID? {
		guard let raw = columnString(stmt, index: index) else { return nil }
		guard let uuid = UUID(uuidString: raw) else {
			throw WorkspaceStoreError.corruptedData("Invalid UUID '\(raw)' in database.")
		}
		return uuid
	}

	func columnInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return Int(sqlite3_column_int64(stmt, index))
	}

	func columnInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return sqlite3_column_int64(stmt, index)
	}

	func columnUInt64(_ stmt: OpaquePointer, index: Int32) -> UInt64? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return UInt64(bitPattern: sqlite3_column_int64(stmt, index))
	}

	func columnBool(_ stmt: OpaquePointer, index: Int32) -> Bool {
		sqlite3_column_int(stmt, index) != 0
	}

	func columnDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return sqlite3_column_double(stmt, index)
	}

	func columnDate(_ stmt: OpaquePointer, index: Int32) -> Date? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, index))
	}
}
