import Foundation
import SQLite3

extension WorkspaceStore {
	// MARK: - SQLite Plumbing (Backed by SQLiteDatabase)

	func requireDB() throws -> OpaquePointer {
		try database.requireHandle()
	}

	func withTransaction<T>(_ body: () throws -> T) throws -> T {
		try database.withTransaction(body)
	}

	func withStatement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
		try database.withStatement(sql, body)
	}

	func execute(_ sql: String) throws {
		try database.execute(sql)
	}

	func prepare(_ sql: String) throws -> OpaquePointer {
		try database.prepare(sql)
	}

	func stepDone(_ stmt: OpaquePointer) throws {
		try database.stepDone(stmt)
	}

	func querySingleInt(_ sql: String) throws -> Int? {
		try database.querySingleInt(sql)
	}

	func requireChanges(entity: String, id: UUID) throws {
		guard try database.changesCount() > 0 else {
			throw WorkspaceStoreError.notFound("\(entity) \(id.uuidString)")
		}
	}

	func lastSQLiteError() -> WorkspaceStoreError {
		database.lastError()
	}

	func currentErrorMessage(_ db: OpaquePointer) -> String {
		database.errorMessage(db)
	}

	func bindUUID(_ stmt: OpaquePointer, index: Int32, value: UUID?) {
		database.bindUUID(stmt, index: index, value: value)
	}

	func bindString(_ stmt: OpaquePointer, index: Int32, value: String?) {
		database.bindString(stmt, index: index, value: value)
	}

	func bindInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
		database.bindInt(stmt, index: index, value: value)
	}

	func bindInt64(_ stmt: OpaquePointer, index: Int32, value: Int64?) {
		database.bindInt64(stmt, index: index, value: value)
	}

	func bindUInt64(_ stmt: OpaquePointer, index: Int32, value: UInt64?) {
		database.bindUInt64(stmt, index: index, value: value)
	}

	func bindBool(_ stmt: OpaquePointer, index: Int32, value: Bool) {
		database.bindBool(stmt, index: index, value: value)
	}

	func bindDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
		database.bindDouble(stmt, index: index, value: value)
	}

	func bindDate(_ stmt: OpaquePointer, index: Int32, value: Date?) {
		database.bindDate(stmt, index: index, value: value)
	}

	func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
		database.columnString(stmt, index: index)
	}

	func columnUUID(_ stmt: OpaquePointer, index: Int32) throws -> UUID? {
		try database.columnUUID(stmt, index: index)
	}

	func columnInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
		database.columnInt(stmt, index: index)
	}

	func columnInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
		database.columnInt64(stmt, index: index)
	}

	func columnUInt64(_ stmt: OpaquePointer, index: Int32) -> UInt64? {
		database.columnUInt64(stmt, index: index)
	}

	func columnBool(_ stmt: OpaquePointer, index: Int32) -> Bool {
		database.columnBool(stmt, index: index)
	}

	func columnDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
		database.columnDouble(stmt, index: index)
	}

	func columnDate(_ stmt: OpaquePointer, index: Int32) -> Date? {
		database.columnDate(stmt, index: index)
	}
}
