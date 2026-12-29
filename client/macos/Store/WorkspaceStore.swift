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
	static let all: WorkspaceSnapshotDomains = [.archives, .downloads]
}

/// Synchronous SQLite WAL persistence store for workspace state.
/// All calls must execute on the main UI thread (`SQLITE_OPEN_NOMUTEX`).
final class WorkspaceStore {
	static let currentSchemaVersion = 12
	static let activeSpaceMetaKey = "active_space_id"
	static let collapsedPinnedSpacesMetaKey = "collapsed_pinned_space_ids"
	static let autoArchiveScheduleMetaKey = "auto_archive_schedule"
	static let tabSleepScheduleMetaKey = "tab_sleep_schedule"
	static let snapshotArchiveLimitPerProfile = 100
	static let snapshotDownloadLimitPerProfile = 200
	static let busyTimeoutMilliseconds = SQLiteDatabase.busyTimeoutMilliseconds

	let database: SQLiteDatabase
	let databaseURL: URL
	var onWrite: ((String) -> Void)?
	var onBeforeTransaction: (() throws -> Void)? {
		get { database.onBeforeTransaction }
		set { database.onBeforeTransaction = newValue }
	}
	var db: OpaquePointer? { database.handle }
	var transactionDepth: Int { database.transactionDepth }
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
		self.database = try SQLiteDatabase(storagePath: path, databaseURL: databaseURL)
		self.databaseURL = databaseURL
		do {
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
		database.close()
	}

	func queryJournalMode() throws -> String {
		try database.queryJournalMode()
	}

	func queryBusyTimeout() throws -> Int {
		try database.queryBusyTimeout()
	}

	@discardableResult
	func createConsistentBackup(
		to destinationURL: URL,
		retainLast: Int = SQLiteDatabase.maxRetainedBackups
	) throws -> URL {
		try database.createConsistentBackup(to: destinationURL, retainLast: retainLast)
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
		let profiles = try loadProfiles()
		let spaces = try loadSpaces()
		let items = try loadItems()
		let splitGroups = try loadSplitGroups()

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
			activeSpaceID: activeSpaceID,
			collapsedPinnedSpaceIDs: collapsedPinnedSpaceIDs,
			autoArchiveSchedule: autoArchiveSchedule,
			tabSleepSchedule: tabSleepSchedule
		)
	}

	func loadArchivesSnapshot(
		profileIDs: [UUID],
		limitPerProfile: Int = WorkspaceStore.snapshotArchiveLimitPerProfile
	) throws -> [ArchiveRecord] {
		var loaded: [ArchiveRecord] = []
		for profileID in profileIDs {
			loaded.append(contentsOf: try loadArchives(profileID: profileID, limit: limitPerProfile))
		}
		return loaded
	}

	func loadDownloadsSnapshot(
		profileIDs: [UUID],
		limitPerProfile: Int = WorkspaceStore.snapshotDownloadLimitPerProfile
	) throws -> [DownloadRecord] {
		var loaded: [DownloadRecord] = []
		for profileID in profileIDs {
			loaded.append(contentsOf: try loadSnapshotDownloads(profileID: profileID, limit: limitPerProfile))
		}
		return loaded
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
}
