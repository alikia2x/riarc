import Foundation
import SQLite3

enum WorkspaceStoreError: Error, Equatable, CustomStringConvertible {
	case openFailed(String)
	case sqliteError(code: Int32, message: String)
	case storeClosed
	case invalidInput(String)
	case notFound(String)
	case folderCycleDetected
	case invalidContainer(String)
	case corruptedData(String)

	var description: String {
		switch self {
		case let .openFailed(message):
			return "WorkspaceStore open failed: \(message)"
		case let .sqliteError(code, message):
			return "WorkspaceStore SQLite error (\(code)): \(message)"
		case .storeClosed:
			return "WorkspaceStore is closed."
		case let .invalidInput(message):
			return "WorkspaceStore invalid input: \(message)"
		case let .notFound(message):
			return "WorkspaceStore record not found: \(message)"
		case .folderCycleDetected:
			return "WorkspaceStore cannot move a folder into itself or one of its descendants."
		case let .invalidContainer(message):
			return "WorkspaceStore invalid container: \(message)"
		case let .corruptedData(message):
			return "WorkspaceStore corrupted data: \(message)"
		}
	}
}

struct TidyItemOriginalLocation: Equatable, Sendable {
	var itemID: UUID
	var parentFolderID: UUID?
	var sortOrder: Int
}

struct TidyTabsResult: Equatable, Sendable {
	var createdFolderIDs: [UUID]
	var originalLocations: [TidyItemOriginalLocation]
}

struct WorkspaceSnapshotDomains: OptionSet, Sendable {
	let rawValue: Int

	static let archives = WorkspaceSnapshotDomains(rawValue: 1 << 0)
	static let downloads = WorkspaceSnapshotDomains(rawValue: 1 << 1)
	static let history = WorkspaceSnapshotDomains(rawValue: 1 << 2)
	static let all: WorkspaceSnapshotDomains = [.archives, .downloads, .history]
}

/// Synchronous SQLite WAL persistence store for workspace state.
/// All calls must execute on the main UI thread (`SQLITE_OPEN_NOMUTEX`).
final class WorkspaceStore {
	static let currentSchemaVersion = 8
	static let activeSpaceMetaKey = "active_space_id"
	static let collapsedPinnedSpacesMetaKey = "collapsed_pinned_space_ids"
	static let autoArchiveScheduleMetaKey = "auto_archive_schedule"
	static let tabSleepScheduleMetaKey = "tab_sleep_schedule"
	static let snapshotArchiveLimitPerProfile = 100
	static let snapshotDownloadLimitPerProfile = 200
	static let snapshotHistoryLimitPerProfile = 200
	static let busyTimeoutMilliseconds = 2000

	let databaseURL: URL
	var onWrite: ((String) -> Void)?
	var onBeforeTransaction: (() -> Void)?
	var db: OpaquePointer?
	var transactionDepth = 0
	let encoder: JSONEncoder = {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		return encoder
	}()
	let decoder = JSONDecoder()

	static func inMemory() throws -> WorkspaceStore {
		try WorkspaceStore(storagePath: ":memory:", databaseURL: URL(fileURLWithPath: "/"))
	}

	convenience init(databaseURL: URL) throws {
		try self.init(storagePath: databaseURL.path, databaseURL: databaseURL)
	}

	private init(storagePath path: String, databaseURL: URL) throws {
		precondition(Thread.isMainThread, "WorkspaceStore must only be initialized on the main thread.")
		self.databaseURL = databaseURL
		let isInMemory = path == ":memory:" || path.isEmpty

		if !isInMemory {
			let parent = databaseURL.deletingLastPathComponent()
			try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
		}

		var handle: OpaquePointer?
		let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
		let rc = sqlite3_open_v2(path, &handle, flags, nil)
		guard rc == SQLITE_OK, let opened = handle else {
			let message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown error"
			if let handle {
				sqlite3_close_v2(handle)
			}
			throw WorkspaceStoreError.openFailed(message)
		}

		self.db = opened
		do {
			try configureConnection(isInMemory: isInMemory)
			try migrateIfNeeded()
		} catch {
			close()
			throw error
		}
	}

	deinit {
		close()
	}

	func close() {
		guard let db else { return }
		precondition(Thread.isMainThread, "WorkspaceStore must only be closed on the main thread.")
		_ = sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_PASSIVE, nil, nil)
		sqlite3_close_v2(db)
		self.db = nil
	}

	func queryJournalMode() throws -> String {
		let stmt = try prepare("PRAGMA journal_mode;")
		defer { sqlite3_finalize(stmt) }
		guard sqlite3_step(stmt) == SQLITE_ROW, let mode = columnString(stmt, index: 0) else {
			throw lastSQLiteError()
		}
		return mode.lowercased()
	}

	func queryBusyTimeout() throws -> Int {
		let stmt = try prepare("PRAGMA busy_timeout;")
		defer { sqlite3_finalize(stmt) }
		guard sqlite3_step(stmt) == SQLITE_ROW, let timeout = columnInt(stmt, index: 0) else {
			throw lastSQLiteError()
		}
		return timeout
	}

	func bootstrapIfNeeded() throws {
		try withTransaction {
			let count = try querySingleInt("SELECT COUNT(*) FROM profiles;") ?? 0
			guard count == 0 else { return }

			let now = Date()
			let profile = ProfileRecord(
				engineKey: "default",
				name: "Default",
				sortOrder: 0,
				createdAt: now
			)
			try insertProfileRow(profile)

			let space = SpaceRecord(
				profileID: profile.id,
				name: "Personal",
				iconName: "sparkles",
				theme: .default,
				sortOrder: 0,
				activeItemID: nil,
				createdAt: now
			)
			try insertSpaceRow(space)
			try setMetaValue(Self.activeSpaceMetaKey, value: space.id.uuidString)
		}
	}

	func loadSnapshot() throws -> WorkspaceSnapshot {
		try loadSnapshot(preserving: nil, refreshing: .all)
	}

	func loadSnapshot(
		preserving existing: WorkspaceSnapshot?,
		refreshing domains: WorkspaceSnapshotDomains
	) throws -> WorkspaceSnapshot {
		let profiles = try loadProfiles()
		let spaces = try loadSpaces()
		let items = try loadItems()
		let splitGroups = try loadSplitGroups()
		let validProfileIDs = Set(profiles.map(\.id))

		let archives: [ArchiveRecord]
		if existing == nil || domains.contains(.archives) {
			var loaded: [ArchiveRecord] = []
			for profile in profiles {
				loaded.append(
					contentsOf: try loadArchives(
						profileID: profile.id,
						limit: Self.snapshotArchiveLimitPerProfile
					)
				)
			}
			archives = loaded
		} else {
			archives = existing!.archives.filter { validProfileIDs.contains($0.profileID) }
		}

		let downloads: [DownloadRecord]
		if existing == nil || domains.contains(.downloads) {
			var loaded: [DownloadRecord] = []
			for profile in profiles {
				loaded.append(
					contentsOf: try loadSnapshotDownloads(
						profileID: profile.id,
						limit: Self.snapshotDownloadLimitPerProfile
					)
				)
			}
			downloads = loaded
		} else {
			downloads = existing!.downloads.filter { validProfileIDs.contains($0.profileID) }
		}

		let historyEntries: [HistoryEntryRecord]
		if existing == nil || domains.contains(.history) {
			var loaded: [HistoryEntryRecord] = []
			for profile in profiles {
				loaded.append(
					contentsOf: try loadHistoryEntries(
						profileID: profile.id,
						limit: Self.snapshotHistoryLimitPerProfile
					)
				)
			}
			historyEntries = loaded
		} else {
			historyEntries = existing!.historyEntries.filter { validProfileIDs.contains($0.profileID) }
		}

		let activeSpaceID = try metaValue(Self.activeSpaceMetaKey).flatMap(UUID.init(uuidString:))
		let collapsedPinnedSpaceIDs = try loadCollapsedPinnedSpaceIDs()
		let autoArchiveSchedule = try metaValue(Self.autoArchiveScheduleMetaKey)
			.flatMap(AutoArchiveSchedule.init(rawValue:)) ?? .twelveHours
		let tabSleepSchedule = try metaValue(Self.tabSleepScheduleMetaKey)
			.flatMap(TabSleepSchedule.init(rawValue:)) ?? .thirtyMinutes
		return WorkspaceSnapshot(
			profiles: profiles,
			spaces: spaces,
			items: items,
			splitGroups: splitGroups,
			archives: archives,
			downloads: downloads,
			historyEntries: historyEntries,
			activeSpaceID: activeSpaceID,
			collapsedPinnedSpaceIDs: collapsedPinnedSpaceIDs,
			autoArchiveSchedule: autoArchiveSchedule,
			tabSleepSchedule: tabSleepSchedule
		)
	}

	func setAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) throws {
		try withTransaction {
			try setMetaValue(Self.autoArchiveScheduleMetaKey, value: schedule.rawValue)
		}
	}

	func setTabSleepSchedule(_ schedule: TabSleepSchedule) throws {
		try withTransaction {
			try setMetaValue(Self.tabSleepScheduleMetaKey, value: schedule.rawValue)
		}
	}

	private func configureConnection(isInMemory: Bool) throws {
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
}
