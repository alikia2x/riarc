import Darwin
import Foundation
import SQLite3

private let sqliteDatabaseTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Main-thread synchronous SQLite connection wrapper (`SQLITE_OPEN_NOMUTEX`).
///
/// Enforces WAL mode, `PRAGMA foreign_keys = ON`, `busy_timeout = 2000`,
/// nested `SAVEPOINT sp_<depth>` transactions, scoped `withStatement`
/// (`sqlite3_prepare_v2` + `defer { sqlite3_finalize }`, strictly no
/// prepared-statement LRU cache), and consistent `sqlite3_backup_init` backups.
final class SQLiteDatabase {
	static let busyTimeoutMilliseconds = 2000
	static let maxRetainedBackups = 2
	private static var backupSequence: UInt64 = 0

	let databaseURL: URL
	let isInMemory: Bool
	var onBeforeTransaction: (() throws -> Void)?

	private(set) var handle: OpaquePointer?
	private(set) var transactionDepth = 0

	static func inMemory() throws -> SQLiteDatabase {
		try SQLiteDatabase(storagePath: ":memory:", databaseURL: URL(fileURLWithPath: "/"))
	}

	convenience init(databaseURL: URL) throws {
		try self.init(storagePath: databaseURL.path, databaseURL: databaseURL)
	}

	init(storagePath path: String, databaseURL: URL) throws {
		precondition(Thread.isMainThread, "SQLiteDatabase must only be initialized on the main thread.")
		self.databaseURL = databaseURL
		let inMemory = path == ":memory:" || path.isEmpty
		self.isInMemory = inMemory
		if !inMemory {
			try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		}
		var rawHandle: OpaquePointer?
		let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
		let rc = sqlite3_open_v2(path, &rawHandle, flags, nil)
		guard rc == SQLITE_OK, let opened = rawHandle else {
			let msg = rawHandle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown error"
			if let rawHandle { sqlite3_close_v2(rawHandle) }
			throw WorkspaceStoreError.openFailed(msg)
		}
		self.handle = opened
		do {
			try configureConnection()
		} catch {
			close()
			throw error
		}
	}

	deinit { close() }

	func close() {
		guard let db = handle else { return }
		precondition(Thread.isMainThread, "SQLiteDatabase must only be closed on the main thread.")
		_ = sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_PASSIVE, nil, nil)
		sqlite3_close_v2(db)
		handle = nil
	}

	// MARK: - Connection Configuration & Core Operations

	private func configureConnection() throws {
		try execute("PRAGMA busy_timeout = \(Self.busyTimeoutMilliseconds);")
		try execute("PRAGMA foreign_keys = ON;")
		try execute("PRAGMA journal_mode = WAL;")
		try execute("PRAGMA synchronous = NORMAL;")
		if !isInMemory {
			let mode = try queryJournalMode()
			guard mode == "wal" else {
				throw WorkspaceStoreError.openFailed("Expected WAL journal mode, got '\(mode)'.")
			}
		}
	}

	func requireHandle() throws -> OpaquePointer {
		precondition(Thread.isMainThread, "SQLiteDatabase must only be accessed on the main thread.")
		guard let handle else { throw WorkspaceStoreError.storeClosed }
		return handle
	}

	func withTransaction<T>(_ body: () throws -> T) throws -> T {
		precondition(Thread.isMainThread, "SQLiteDatabase must only be accessed on the main thread.")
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
			try execute(depth == 0 ? "COMMIT;" : "RELEASE SAVEPOINT sp_\(depth);")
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
		let db = try requireHandle()
		var errorMessage: UnsafeMutablePointer<CChar>?
		let rc = sqlite3_exec(db, sql, nil, nil, &errorMessage)
		if rc != SQLITE_OK {
			let message = errorMessage.map { String(cString: $0) } ?? self.errorMessage(db)
			if let errorMessage { sqlite3_free(errorMessage) }
			throw WorkspaceStoreError.sqliteError(code: rc, message: message)
		}
	}

	/// Prepares and executes `sql` in a lexical scope, always calling `sqlite3_finalize`.
	/// Intentionally maintains no prepared-statement LRU cache.
	func withStatement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		return try body(stmt)
	}

	func prepare(_ sql: String) throws -> OpaquePointer {
		let db = try requireHandle()
		var stmt: OpaquePointer?
		let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
		guard rc == SQLITE_OK, let prepared = stmt else {
			throw WorkspaceStoreError.sqliteError(code: rc, message: errorMessage(db))
		}
		return prepared
	}

	func stepDone(_ stmt: OpaquePointer) throws {
		guard sqlite3_step(stmt) == SQLITE_DONE else { throw lastError() }
	}

	func querySingleInt(_ sql: String) throws -> Int? {
		try withStatement(sql) { stmt in
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW { return columnInt(stmt, index: 0) }
			if rc == SQLITE_DONE { return nil }
			throw lastError()
		}
	}

	func queryJournalMode() throws -> String {
		try withStatement("PRAGMA journal_mode;") { stmt in
			guard sqlite3_step(stmt) == SQLITE_ROW, let mode = columnString(stmt, index: 0) else { throw lastError() }
			return mode.lowercased()
		}
	}

	func queryBusyTimeout() throws -> Int {
		try withStatement("PRAGMA busy_timeout;") { stmt in
			guard sqlite3_step(stmt) == SQLITE_ROW, let timeout = columnInt(stmt, index: 0) else { throw lastError() }
			return timeout
		}
	}

	func changesCount() throws -> Int { Int(sqlite3_changes(try requireHandle())) }

	func lastError() -> WorkspaceStoreError {
		guard let handle else { return .storeClosed }
		return .sqliteError(code: sqlite3_errcode(handle), message: errorMessage(handle))
	}

	func errorMessage(_ db: OpaquePointer) -> String {
		sqlite3_errmsg(db).map { String(cString: $0) } ?? "SQLite error"
	}

	// MARK: - Consistent Online Backup & Retention

	/// Creates a consistent online backup via `sqlite3_backup_init` -> `sqlite3_backup_step(-1)`
	/// -> `sqlite3_backup_finish`, retaining the last `retainLast` `.bak` files.
	@discardableResult
	func createConsistentBackup(
		to destinationURL: URL,
		retainLast: Int = SQLiteDatabase.maxRetainedBackups
	) throws -> URL {
		let sourceDB = try requireHandle()
		let directory = destinationURL.deletingLastPathComponent()
		let fm = FileManager.default
		try fm.createDirectory(at: directory, withIntermediateDirectories: true)

		let stagingURL = directory.appendingPathComponent(".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)", isDirectory: false)
		defer {
			try? fm.removeItem(at: stagingURL)
			try? fm.removeItem(atPath: stagingURL.path + "-wal")
			try? fm.removeItem(atPath: stagingURL.path + "-shm")
		}

		var destHandle: OpaquePointer?
		let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
		let openRC = sqlite3_open_v2(stagingURL.path, &destHandle, flags, nil)
		guard openRC == SQLITE_OK, let destDB = destHandle else {
			let msg = destHandle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "backup open failed"
			if let destHandle { sqlite3_close_v2(destHandle) }
			throw WorkspaceStoreError.sqliteError(code: openRC, message: msg)
		}

		var backupError: WorkspaceStoreError?
		if let backup = sqlite3_backup_init(destDB, "main", sourceDB, "main") {
			let stepRC = sqlite3_backup_step(backup, -1)
			let finishRC = sqlite3_backup_finish(backup)
			if stepRC != SQLITE_DONE {
				backupError = .sqliteError(code: stepRC, message: errorMessage(destDB))
			} else if finishRC != SQLITE_OK {
				backupError = .sqliteError(code: finishRC, message: errorMessage(destDB))
			} else {
				// Convert copied WAL header to rollback-journal mode so the standalone .bak
				// can be opened strictly read-only without sidecar -shm/-wal files.
				let modeRC = sqlite3_exec(destDB, "PRAGMA journal_mode = DELETE;", nil, nil, nil)
				if modeRC != SQLITE_OK {
					backupError = .sqliteError(code: modeRC, message: errorMessage(destDB))
				}
			}
		} else {
			backupError = .sqliteError(code: sqlite3_errcode(destDB), message: errorMessage(destDB))
		}
		sqlite3_close_v2(destDB)
		if let backupError { throw backupError }

		if fm.fileExists(atPath: destinationURL.path) { try fm.removeItem(at: destinationURL) }
		try fm.moveItem(at: stagingURL, to: destinationURL)

		if retainLast > 0, destinationURL.pathExtension.lowercased() == "bak" {
			let dbPrefix = "\(databaseURL.lastPathComponent)."
			let prefix = destinationURL.lastPathComponent.hasPrefix(dbPrefix) ? dbPrefix : ""
			pruneBackups(in: directory, matchingPrefix: prefix, retainLast: retainLast)
		}
		return destinationURL
	}

	/// Creates a pre-migration `.bak` copy on disk DBs before schema upgrades. Skipped for `:memory:`.
	@discardableResult
	func createPreMigrationBackup(
		fromVersion: Int,
		toVersion: Int,
		retainLast: Int = SQLiteDatabase.maxRetainedBackups
	) throws -> URL? {
		guard !isInMemory else { return nil }
		Self.backupSequence &+= 1
		let millis = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
		let name = "\(databaseURL.lastPathComponent).v\(fromVersion)-to-v\(toVersion).\(millis)-\(Self.backupSequence).bak"
		let url = databaseURL.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
		return try createConsistentBackup(to: url, retainLast: retainLast)
	}

	private func pruneBackups(in directory: URL, matchingPrefix prefix: String, retainLast: Int) {
		guard retainLast > 0,
		      let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
		let matching = entries.filter {
			$0.pathExtension.lowercased() == "bak" && (prefix.isEmpty || $0.lastPathComponent.hasPrefix(prefix))
		}
		guard matching.count > retainLast else { return }
		let sorted = matching.sorted { lhs, rhs in
			let lt = Self.modificationTimestampNanos(for: lhs)
			let rt = Self.modificationTimestampNanos(for: rhs)
			return lt != rt ? lt < rt : lhs.lastPathComponent < rhs.lastPathComponent
		}
		for oldURL in sorted.prefix(sorted.count - retainLast) {
			try? FileManager.default.removeItem(at: oldURL)
		}
	}

	private static func modificationTimestampNanos(for url: URL) -> Int64 {
		var st = stat()
		guard stat(url.path, &st) == 0 else { return 0 }
		return Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
	}

	// MARK: - Bind & Column Helpers

	func bindUUID(_ stmt: OpaquePointer, index: Int32, value: UUID?) { bindString(stmt, index: index, value: value?.uuidString) }
	func bindString(_ stmt: OpaquePointer, index: Int32, value: String?) {
		if let value { _ = value.withCString { sqlite3_bind_text(stmt, index, $0, -1, sqliteDatabaseTransient) } }
		else { sqlite3_bind_null(stmt, index) }
	}
	func bindInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
		if let value { sqlite3_bind_int64(stmt, index, Int64(value)) } else { sqlite3_bind_null(stmt, index) }
	}
	func bindInt64(_ stmt: OpaquePointer, index: Int32, value: Int64?) {
		if let value { sqlite3_bind_int64(stmt, index, value) } else { sqlite3_bind_null(stmt, index) }
	}
	func bindUInt64(_ stmt: OpaquePointer, index: Int32, value: UInt64?) {
		if let value { sqlite3_bind_int64(stmt, index, Int64(bitPattern: value)) } else { sqlite3_bind_null(stmt, index) }
	}
	func bindBool(_ stmt: OpaquePointer, index: Int32, value: Bool) { sqlite3_bind_int(stmt, index, value ? 1 : 0) }
	func bindDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
		if let value { sqlite3_bind_double(stmt, index, value) } else { sqlite3_bind_null(stmt, index) }
	}
	func bindDate(_ stmt: OpaquePointer, index: Int32, value: Date?) {
		if let value { sqlite3_bind_double(stmt, index, value.timeIntervalSinceReferenceDate) } else { sqlite3_bind_null(stmt, index) }
	}
	func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL, let cStr = sqlite3_column_text(stmt, index) else { return nil }
		return String(cString: cStr)
	}
	func columnUUID(_ stmt: OpaquePointer, index: Int32) throws -> UUID? {
		guard let raw = columnString(stmt, index: index) else { return nil }
		guard let uuid = UUID(uuidString: raw) else {
			throw WorkspaceStoreError.corruptedData("Invalid UUID '\(raw)' in database.")
		}
		return uuid
	}
	func columnInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
		sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, index))
	}
	func columnInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
		sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, index)
	}
	func columnUInt64(_ stmt: OpaquePointer, index: Int32) -> UInt64? {
		sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : UInt64(bitPattern: sqlite3_column_int64(stmt, index))
	}
	func columnBool(_ stmt: OpaquePointer, index: Int32) -> Bool { sqlite3_column_int(stmt, index) != 0 }
	func columnDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
		sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, index)
	}
	func columnDate(_ stmt: OpaquePointer, index: Int32) -> Date? {
		sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, index))
	}
}
