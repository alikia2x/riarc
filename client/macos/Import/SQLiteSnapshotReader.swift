import Foundation
import SQLite3

enum SQLiteSnapshotError: Error, LocalizedError, Equatable {
	case fileNotFound(String)
	case permissionDenied(String, isFullDiskAccessCandidate: Bool)
	case copyFailed(String)
	case openFailed(String)
	case queryFailed(code: Int32, message: String)

	var errorDescription: String? {
		switch self {
		case let .fileNotFound(path):
			return "Database not found at \(path)."
		case let .permissionDenied(path, _):
			return "Permission denied while reading \(path)."
		case let .copyFailed(detail):
			return "Failed to snapshot database: \(detail)"
		case let .openFailed(detail):
			return "Failed to open SQLite snapshot: \(detail)"
		case let .queryFailed(code, message):
			return "SQLite query failed (\(code)): \(message)"
		}
	}
}

/// Read-only SQLite snapshot reader that ALWAYS copies the source database plus
/// any `-wal`, `-shm`, or `-journal` sidecars into an ephemeral temporary
/// directory before opening. Never opens live browser databases in place.
final class SQLiteSnapshotReader {
	let sourceURL: URL
	let snapshotDirectoryURL: URL
	let snapshotDatabaseURL: URL
	private var db: OpaquePointer?
	private var isCleanedUp = false

	static let sidecarSuffixes = ["-wal", "-shm", "-journal"]

	/// Opens a read-only snapshot of `databaseURL` and executes `body`,
	/// guaranteeing database close and temporary directory removal even on error.
	static func withSnapshot<T>(
		of databaseURL: URL,
		isSafariProtectedPath: Bool = false,
		_ body: (SQLiteSnapshotReader) throws -> T
	) throws -> T {
		let reader = try SQLiteSnapshotReader(
			sourceURL: databaseURL,
			isSafariProtectedPath: isSafariProtectedPath
		)
		defer { reader.closeAndCleanup() }
		return try body(reader)
	}

	init(sourceURL: URL, isSafariProtectedPath: Bool = false) throws {
		self.sourceURL = sourceURL.standardizedFileURL
		let fm = FileManager.default

		guard fm.fileExists(atPath: self.sourceURL.path) else {
			throw SQLiteSnapshotError.fileNotFound(self.sourceURL.path)
		}

		// Verify read permission up front to emit a clean typed error on TCC/FDA blocks.
		let fd = Darwin.open(self.sourceURL.path, O_RDONLY)
		if fd < 0 {
			let err = errno
			if err == EPERM || err == EACCES {
				throw SQLiteSnapshotError.permissionDenied(
					self.sourceURL.path,
					isFullDiskAccessCandidate: isSafariProtectedPath
				)
			}
			if err == ENOENT {
				throw SQLiteSnapshotError.fileNotFound(self.sourceURL.path)
			}
			throw SQLiteSnapshotError.copyFailed(String(cString: strerror(err)))
		}
		Darwin.close(fd)

		let tempDir = fm.temporaryDirectory
			.appendingPathComponent("riarc-sqlite-snapshot-\(UUID().uuidString)", isDirectory: true)
		do {
			try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
		} catch {
			throw SQLiteSnapshotError.copyFailed(error.localizedDescription)
		}

		let baseName = self.sourceURL.lastPathComponent
		let destDB = tempDir.appendingPathComponent(baseName, isDirectory: false)
		self.snapshotDirectoryURL = tempDir
		self.snapshotDatabaseURL = destDB

		do {
			try fm.copyItem(at: self.sourceURL, to: destDB)
			for suffix in Self.sidecarSuffixes {
				let sidecarSource = URL(fileURLWithPath: self.sourceURL.path + suffix)
				if fm.fileExists(atPath: sidecarSource.path) {
					let sidecarDest = URL(fileURLWithPath: destDB.path + suffix)
					// Best-effort copy for sidecars that may vanish mid-checkpoint.
					if let sidecarData = try? Data(contentsOf: sidecarSource) {
						try? sidecarData.write(to: sidecarDest)
					}
				}
			}
		} catch {
			try? fm.removeItem(at: tempDir)
			let nsError = error as NSError
			if nsError.domain == NSCocoaErrorDomain &&
				(nsError.code == NSFileReadNoPermissionError || nsError.code == NSFileWriteNoPermissionError) {
				throw SQLiteSnapshotError.permissionDenied(
					self.sourceURL.path,
					isFullDiskAccessCandidate: isSafariProtectedPath
				)
			}
			throw SQLiteSnapshotError.copyFailed(error.localizedDescription)
		}

		var handle: OpaquePointer?
		let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
		let rc = sqlite3_open_v2(destDB.path, &handle, flags, nil)
		guard rc == SQLITE_OK, let opened = handle else {
			let msg = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown SQLite error"
			if let handle {
				sqlite3_close_v2(handle)
			}
			try? fm.removeItem(at: tempDir)
			throw SQLiteSnapshotError.openFailed(msg)
		}

		self.db = opened
		sqlite3_busy_timeout(opened, 2000)
	}

	deinit {
		closeAndCleanup()
	}

	func closeAndCleanup() {
		if let db {
			sqlite3_close_v2(db)
			self.db = nil
		}
		if !isCleanedUp {
			isCleanedUp = true
			try? FileManager.default.removeItem(at: snapshotDirectoryURL)
		}
	}

	func hasTable(_ tableName: String) -> Bool {
		guard let db else { return false }
		var stmt: OpaquePointer?
		let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;"
		guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
			return false
		}
		defer { sqlite3_finalize(stmt) }
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		_ = tableName.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
		return sqlite3_step(stmt) == SQLITE_ROW
	}

	func columns(in tableName: String) -> Set<String> {
		guard let db else { return [] }
		let safeName = tableName.replacingOccurrences(of: "'", with: "")
		var stmt: OpaquePointer?
		guard sqlite3_prepare_v2(db, "PRAGMA table_info('\(safeName)');", -1, &stmt, nil) == SQLITE_OK,
		      let stmt else {
			return []
		}
		defer { sqlite3_finalize(stmt) }
		var result: Set<String> = []
		while sqlite3_step(stmt) == SQLITE_ROW {
			if let cStr = sqlite3_column_text(stmt, 1) {
				result.insert(String(cString: cStr).lowercased())
			}
		}
		return result
	}

	func query(_ sql: String, rowHandler: (OpaquePointer) throws -> Void) throws {
		guard let db else {
			throw SQLiteSnapshotError.openFailed("Snapshot reader is closed.")
		}
		var stmt: OpaquePointer?
		let prepRC = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
		guard prepRC == SQLITE_OK, let stmt else {
			let msg = sqlite3_errmsg(db).map { String(cString: $0) } ?? "prepare error"
			throw SQLiteSnapshotError.queryFailed(code: prepRC, message: msg)
		}
		defer { sqlite3_finalize(stmt) }

		while true {
			let stepRC = sqlite3_step(stmt)
			if stepRC == SQLITE_ROW {
				try rowHandler(stmt)
			} else if stepRC == SQLITE_DONE {
				break
			} else {
				let msg = sqlite3_errmsg(db).map { String(cString: $0) } ?? "step error"
				throw SQLiteSnapshotError.queryFailed(code: stepRC, message: msg)
			}
		}
	}

	func querySingleString(_ sql: String) -> String? {
		var value: String?
		try? query(sql) { stmt in
			if value == nil {
				value = Self.string(stmt, index: 0)
			}
		}
		return value
	}

	func querySingleInt64(_ sql: String) -> Int64? {
		var value: Int64?
		try? query(sql) { stmt in
			if value == nil, sqlite3_column_type(stmt, 0) != SQLITE_NULL {
				value = sqlite3_column_int64(stmt, 0)
			}
		}
		return value
	}

	static func string(_ stmt: OpaquePointer, index: Int32) -> String? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
		let length = Int(sqlite3_column_bytes(stmt, index))
		if length == 0 { return "" }
		let buffer = UnsafeRawBufferPointer(start: ptr, count: length)
		return String(decoding: buffer, as: UTF8.self)
	}

	static func int64(_ stmt: OpaquePointer, index: Int32) -> Int64 {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return 0 }
		return sqlite3_column_int64(stmt, index)
	}

	static func int32(_ stmt: OpaquePointer, index: Int32) -> Int32 {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return 0 }
		return sqlite3_column_int(stmt, index)
	}

	static func double(_ stmt: OpaquePointer, index: Int32) -> Double {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return 0 }
		return sqlite3_column_double(stmt, index)
	}

	static func blob(_ stmt: OpaquePointer, index: Int32) -> Data? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		let length = Int(sqlite3_column_bytes(stmt, index))
		guard length > 0, let ptr = sqlite3_column_blob(stmt, index) else {
			return Data()
		}
		return Data(bytes: ptr, count: length)
	}
}
