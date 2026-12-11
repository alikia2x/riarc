import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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

/// Synchronous SQLite WAL persistence store for workspace state.
/// All calls must execute on the main UI thread (`SQLITE_OPEN_NOMUTEX`).
final class WorkspaceStore {
	private static let currentSchemaVersion = 4
	private static let activeSpaceMetaKey = "active_space_id"
	private static let autoArchiveScheduleMetaKey = "auto_archive_schedule"
	private static let tabSleepScheduleMetaKey = "tab_sleep_schedule"

	let databaseURL: URL
	var onWrite: ((String) -> Void)?
	private var db: OpaquePointer?
	private var transactionDepth = 0
	private let encoder: JSONEncoder = {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		return encoder
	}()
	private let decoder = JSONDecoder()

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
		let archives = try loadArchives(profileID: nil, limit: nil)
		let boosts = try loadBoosts()
		let downloads = try loadDownloads(profileID: nil, limit: nil)
		let historyEntries = try loadHistoryEntries(profileID: nil, limit: nil)
		let sitePermissions = try loadSitePermissions(profileID: nil, origin: nil)
		let activeSpaceID = try metaValue(Self.activeSpaceMetaKey).flatMap(UUID.init(uuidString:))
		let autoArchiveSchedule = try metaValue(Self.autoArchiveScheduleMetaKey)
			.flatMap(AutoArchiveSchedule.init(rawValue:)) ?? .twelveHours
		let tabSleepSchedule = try metaValue(Self.tabSleepScheduleMetaKey)
			.flatMap(TabSleepSchedule.init(rawValue:)) ?? .thirtyMinutes
		return WorkspaceSnapshot(
			profiles: profiles,
			spaces: spaces,
			items: items,
			archives: archives,
			boosts: boosts,
			downloads: downloads,
			historyEntries: historyEntries,
			sitePermissions: sitePermissions,
			activeSpaceID: activeSpaceID,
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

	// MARK: - Profiles

	func createProfile(_ profile: ProfileRecord) throws {
		guard ProfileKeySanitizer.isValid(profile.engineKey) else {
			throw WorkspaceStoreError.invalidInput("Invalid profile engine key: \(profile.engineKey)")
		}
		try withTransaction {
			try insertProfileRow(profile)
		}
	}

	func renameProfile(id: UUID, name: String) throws {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Profile name must not be empty.")
		}
		try withTransaction {
			let stmt = try prepare("UPDATE profiles SET name = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: trimmed)
			bindUUID(stmt, index: 2, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "profile", id: id)
		}
	}

	func deleteProfile(id: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM profiles WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "profile", id: id)
			try reconcileActiveSpaceMeta()
		}
	}

	// MARK: - Spaces

	func createSpace(_ space: SpaceRecord) throws {
		try withTransaction {
			try insertSpaceRow(space)
		}
	}

	func updateSpace(_ space: SpaceRecord) throws {
		let themeJSON = try encodeTheme(space.theme)
		try withTransaction {
			guard let existingProfileID = try spaceProfileID(id: space.id) else {
				throw WorkspaceStoreError.notFound("space \(space.id.uuidString)")
			}
			var resolvedActiveItemID = space.activeItemID
			if existingProfileID != space.profileID {
				let itemCount = try countItemsInSpace(space.id)
				if itemCount > 0 {
					throw WorkspaceStoreError.invalidInput(
						"Cannot reassign space \(space.id.uuidString) to another profile while it contains sidebar items."
					)
				}
				if let activeID = resolvedActiveItemID {
					let activeItem = try fetchItem(id: activeID)
					if activeItem == nil || activeItem?.profileID != space.profileID || (activeItem?.section != .favorite && activeItem?.spaceID != space.id) {
						resolvedActiveItemID = nil
					}
				}
			}
			let stmt = try prepare(
				"""
				UPDATE spaces
				SET profile_id = ?, name = ?, icon_name = ?, theme_json = ?, sort_order = ?, active_item_id = ?
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: space.profileID)
			bindString(stmt, index: 2, value: space.name)
			bindString(stmt, index: 3, value: space.iconName)
			bindString(stmt, index: 4, value: themeJSON)
			bindInt(stmt, index: 5, value: space.sortOrder)
			bindUUID(stmt, index: 6, value: resolvedActiveItemID)
			bindUUID(stmt, index: 7, value: space.id)
			try stepDone(stmt)
		}
	}

	func reorderSpaces(profileID: UUID? = nil, orderedSpaceIDs: [UUID]) throws {
		try withTransaction {
			for (index, spaceID) in orderedSpaceIDs.enumerated() {
				if let profileID {
					let stmt = try prepare("UPDATE spaces SET sort_order = ? WHERE id = ? AND profile_id = ?;")
					defer { sqlite3_finalize(stmt) }
					bindInt(stmt, index: 1, value: index)
					bindUUID(stmt, index: 2, value: spaceID)
					bindUUID(stmt, index: 3, value: profileID)
					try stepDone(stmt)
					try requireChanges(entity: "space", id: spaceID)
				} else {
					let stmt = try prepare("UPDATE spaces SET sort_order = ? WHERE id = ?;")
					defer { sqlite3_finalize(stmt) }
					bindInt(stmt, index: 1, value: index)
					bindUUID(stmt, index: 2, value: spaceID)
					try stepDone(stmt)
					try requireChanges(entity: "space", id: spaceID)
				}
			}
		}
	}

	func setActiveSpace(id: UUID?) throws {
		onWrite?("setActiveSpace")
		try withTransaction {
			if let id {
				guard try spaceExists(id: id) else {
					throw WorkspaceStoreError.notFound("space \(id.uuidString)")
				}
				try setMetaValue(Self.activeSpaceMetaKey, value: id.uuidString)
			} else {
				try deleteMetaValue(Self.activeSpaceMetaKey)
			}
		}
	}

	func setActiveItem(spaceID: UUID, itemID: UUID?) throws {
		onWrite?("setActiveItem")
		try withTransaction {
			guard let ownerProfileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}
			if let itemID {
				guard let item = try fetchItem(id: itemID) else {
					throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
				}
				guard item.kind == .tab else {
					throw WorkspaceStoreError.invalidInput("Active item must be a tab, not a folder.")
				}
				guard item.profileID == ownerProfileID else {
					throw WorkspaceStoreError.invalidContainer("Active item belongs to a different profile.")
				}
				if item.section != .favorite, item.spaceID != spaceID {
					throw WorkspaceStoreError.invalidContainer("Active item belongs to a different space.")
				}
			}
			let stmt = try prepare("UPDATE spaces SET active_item_id = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			bindUUID(stmt, index: 2, value: spaceID)
			try stepDone(stmt)
		}
	}

	func deleteSpace(id: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM spaces WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: id)
			try stepDone(stmt)
			try requireChanges(entity: "space", id: id)
			try reconcileActiveSpaceMeta()
		}
	}

	// MARK: - Sidebar Items

	func insertItem(_ item: SidebarItemRecord) throws {
		try withTransaction {
			try validateItemContainer(
				itemID: item.id,
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				isFolder: item.kind == .folder
			)
			try insertItemRow(item)
		}
	}

	func updateNavigation(
		itemID: UUID,
		currentURL: String?,
		title: String? = nil,
		lastActiveAt: Date? = Date()
	) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				UPDATE sidebar_items
				SET current_url = ?, title = COALESCE(?, title), last_active_at = ?
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: currentURL)
			bindString(stmt, index: 2, value: title)
			bindDate(stmt, index: 3, value: lastActiveAt)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func updateLastActiveAt(itemID: UUID, at date: Date) throws {
		onWrite?("updateLastActiveAt")
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET last_active_at = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindDate(stmt, index: 1, value: date)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func setTabSleeping(itemID: UUID, isSleeping: Bool, savedScroll: SavedScrollPosition?) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .tab else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a tab.")
			}
			let stmt = try prepare(
				"UPDATE sidebar_items SET is_sleeping = ?, saved_scroll_x = ?, saved_scroll_y = ? WHERE id = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isSleeping)
			bindDouble(stmt, index: 2, value: savedScroll?.x)
			bindDouble(stmt, index: 3, value: savedScroll?.y)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
		}
	}

	func resetToAnchor(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET current_url = anchor_url WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func replaceAnchorURL(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare(
				"""
				UPDATE sidebar_items
				SET anchor_url = CASE
					WHEN current_url IS NOT NULL AND current_url != '' THEN current_url
					ELSE anchor_url
				END
				WHERE id = ?;
				"""
			)
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func setItemAnchorURL(itemID: UUID, anchorURL: String?) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET anchor_url = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: anchorURL)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func renameItem(itemID: UUID, customTitle: String?) throws {
		let normalized: String?
		if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			normalized = customTitle
		} else {
			normalized = nil
		}
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET custom_title = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: normalized)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func updateFolderAppearance(
		itemID: UUID,
		title: String,
		iconName: String?,
		colorTintHex: String?
	) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .folder else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a folder.")
			}
			let stmt = try prepare(
				"UPDATE sidebar_items SET title = ?, icon_name = ?, color_tint_hex = ? WHERE id = ?;"
			)
			defer { sqlite3_finalize(stmt) }
			bindString(stmt, index: 1, value: title)
			bindString(stmt, index: 2, value: iconName)
			bindString(stmt, index: 3, value: colorTintHex)
			bindUUID(stmt, index: 4, value: itemID)
			try stepDone(stmt)
		}
	}

	func setFolderCollapsed(itemID: UUID, isCollapsed: Bool) throws {
		try withTransaction {
			guard let existing = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard existing.kind == .folder else {
				throw WorkspaceStoreError.invalidInput("Item \(itemID.uuidString) is not a folder.")
			}
			let stmt = try prepare("UPDATE sidebar_items SET is_collapsed = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isCollapsed)
			bindUUID(stmt, index: 2, value: itemID)
			try stepDone(stmt)
		}
	}

	func moveItem(
		itemID: UUID,
		toSection targetSection: SidebarSection,
		spaceID targetSpaceID: UUID?,
		parentFolderID targetParentFolderID: UUID?,
		index: Int? = nil
	) throws {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}

			try validateItemContainer(
				itemID: itemID,
				profileID: item.profileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				isFolder: item.kind == .folder
			)

			let sameContainer = item.section == targetSection
				&& item.spaceID == targetSpaceID
				&& item.parentFolderID == targetParentFolderID

			let sourceSiblings = try containerItemIDs(
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				excluding: itemID
			)

			var targetSiblings = sameContainer ? sourceSiblings : try containerItemIDs(
				profileID: item.profileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				excluding: itemID
			)

			let insertionIndex = max(0, min(index ?? targetSiblings.count, targetSiblings.count))
			targetSiblings.insert(itemID, at: insertionIndex)
			let movedSubtreeIDs = item.kind == .folder ? try collectSubtreeIDs(rootID: itemID) : [itemID]

			let updateStmt = try prepare(
				"UPDATE sidebar_items SET section = ?, space_id = ?, parent_folder_id = ? WHERE id = ?;"
			)
			defer { sqlite3_finalize(updateStmt) }
			bindString(updateStmt, index: 1, value: targetSection.rawValue)
			bindUUID(updateStmt, index: 2, value: targetSpaceID)
			bindUUID(updateStmt, index: 3, value: targetParentFolderID)
			bindUUID(updateStmt, index: 4, value: itemID)
			try stepDone(updateStmt)

			if item.kind == .folder && (item.section != targetSection || item.spaceID != targetSpaceID) {
				try updateDescendantLocation(folderID: itemID, section: targetSection, spaceID: targetSpaceID)
			}

			if item.spaceID != targetSpaceID {
				try clearActiveItemReferences(for: movedSubtreeIDs, excludingSpaceID: targetSpaceID)
			}

			try reindexContainer(targetSiblings)
			if !sameContainer {
				try reindexContainer(sourceSiblings)
			}
		}
	}

	func clearCurrentURL(itemID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE sidebar_items SET current_url = NULL WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)
			try requireChanges(entity: "sidebar item", id: itemID)
		}
	}

	func deleteItem(itemID: UUID) throws {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}

			let subtreeIDs = try collectSubtreeIDs(rootID: itemID)
			try clearActiveItemReferences(for: subtreeIDs)

			let stmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: itemID)
			try stepDone(stmt)

			let remaining = try containerItemIDs(
				profileID: item.profileID,
				section: item.section,
				spaceID: item.spaceID,
				parentFolderID: item.parentFolderID,
				excluding: nil
			)
			try reindexContainer(remaining)
		}
	}

	@discardableResult
	func archiveAndDeleteTodayItem(itemID: UUID, reason: ArchiveReason = .closed) throws -> ArchiveRecord {
		try withTransaction {
			guard let item = try fetchItem(id: itemID) else {
				throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
			}
			guard item.section == .today, item.kind == .tab, let spaceID = item.spaceID else {
				throw WorkspaceStoreError.invalidInput("Only Today tab items can be archived via archiveAndDeleteTodayItem.")
			}
			let archived = try archiveTodayItems(spaceID: spaceID, itemIDs: [itemID], reason: reason)
			return archived[0]
		}
	}

	@discardableResult
	func archiveTodayItems(
		spaceID: UUID,
		itemIDs: [UUID],
		reason: ArchiveReason,
		archivedAt: Date = Date(),
		archiveIDsByItemID: [UUID: UUID] = [:]
	) throws -> [ArchiveRecord] {
		var uniqueIDs: [UUID] = []
		var seen: Set<UUID> = []
		for itemID in itemIDs where seen.insert(itemID).inserted {
			uniqueIDs.append(itemID)
		}
		guard !uniqueIDs.isEmpty else { return [] }

		return try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			var validatedItems: [SidebarItemRecord] = []
			validatedItems.reserveCapacity(uniqueIDs.count)
			for itemID in uniqueIDs {
				guard let item = try fetchItem(id: itemID) else {
					throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
				}
				guard item.spaceID == spaceID else {
					throw WorkspaceStoreError.invalidContainer(
						"Item \(itemID.uuidString) does not belong to space \(spaceID.uuidString)."
					)
				}
				guard item.section == .today, item.kind == .tab else {
					throw WorkspaceStoreError.invalidInput("Only Today tab items can be archived.")
				}
				validatedItems.append(item)
			}

			var folderTitleCache: [UUID: String] = [:]
			var records: [ArchiveRecord] = []
			records.reserveCapacity(validatedItems.count)
			var affectedParentIDs: [UUID?] = []
			var seenParentKeys: Set<String> = []

			for item in validatedItems {
				var folderTitle: String?
				if let parentID = item.parentFolderID {
					if let cached = folderTitleCache[parentID] {
						folderTitle = cached
					} else if let parent = try fetchItem(id: parentID) {
						folderTitle = parent.displayTitle
						folderTitleCache[parentID] = parent.displayTitle
					}
				}
				let record = ArchiveRecord(
					id: archiveIDsByItemID[item.id] ?? UUID(),
					profileID: item.profileID,
					spaceID: item.spaceID,
					url: item.effectiveURL ?? "",
					title: item.displayTitle,
					reason: reason,
					originalSection: item.section,
					originalParentFolderID: item.parentFolderID,
					originalFolderTitle: folderTitle,
					originalSortOrder: item.sortOrder,
					archivedAt: archivedAt
				)
				try insertArchiveRow(record)
				records.append(record)

				let parentKey = item.parentFolderID?.uuidString ?? "root"
				if seenParentKeys.insert(parentKey).inserted {
					affectedParentIDs.append(item.parentFolderID)
				}
			}

			try clearActiveItemReferences(for: uniqueIDs)

			let deleteStmt = try prepare("DELETE FROM sidebar_items WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			for itemID in uniqueIDs {
				sqlite3_reset(deleteStmt)
				sqlite3_clear_bindings(deleteStmt)
				bindUUID(deleteStmt, index: 1, value: itemID)
				try stepDone(deleteStmt)
			}

			for parentFolderID in affectedParentIDs {
				let remaining = try containerItemIDs(
					profileID: profileID,
					section: .today,
					spaceID: spaceID,
					parentFolderID: parentFolderID,
					excluding: nil
				)
				try reindexContainer(remaining)
			}

			return records
		}
	}

	// MARK: - Archives & Imports

	func listArchives(profileID: UUID, limit: Int = 100) throws -> [ArchiveRecord] {
		guard limit > 0 else { return [] }
		return try loadArchives(profileID: profileID, limit: limit)
	}

	func searchArchives(profileID: UUID, query: String, limit: Int = 50) throws -> [ArchiveRecord] {
		guard limit > 0 else { return [] }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return try loadArchives(profileID: profileID, limit: limit)
		}

		let lowercasedQuery = trimmed.lowercased()
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, url, title, reason,
			       original_section, original_parent_folder_id, original_folder_title,
			       original_sort_order, archived_at
			FROM archives
			WHERE profile_id = ?
			  AND (INSTR(LOWER(title), ?) > 0 OR INSTR(LOWER(url), ?) > 0)
			ORDER BY archived_at DESC, rowid DESC
			LIMIT ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: lowercasedQuery)
		bindString(stmt, index: 3, value: lowercasedQuery)
		bindInt(stmt, index: 4, value: limit)

		var result: [ArchiveRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readArchiveRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	@discardableResult
	func restoreArchivedItem(archiveID: UUID) throws -> SidebarItemRecord {
		try withTransaction {
			guard let archive = try fetchArchive(id: archiveID) else {
				throw WorkspaceStoreError.notFound("archive \(archiveID.uuidString)")
			}

			let targetSpaceID: UUID
			if let origSpaceID = archive.spaceID,
			   try spaceProfileID(id: origSpaceID) == archive.profileID {
				targetSpaceID = origSpaceID
			} else if let fallbackSpaceID = try firstSpaceID(forProfile: archive.profileID) {
				targetSpaceID = fallbackSpaceID
			} else {
				throw WorkspaceStoreError.notFound("space for profile \(archive.profileID.uuidString)")
			}

			var targetParentFolderID: UUID?
			if let origParentID = archive.originalParentFolderID,
			   let parent = try fetchItem(id: origParentID),
			   parent.kind == .folder,
			   parent.section == .today,
			   parent.spaceID == targetSpaceID,
			   parent.profileID == archive.profileID {
				targetParentFolderID = origParentID
			}

			var siblings = try containerItemIDs(
				profileID: archive.profileID,
				section: .today,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				excluding: nil
			)
			let desiredOrder = archive.originalSortOrder ?? siblings.count
			let insertionIndex = max(0, min(desiredOrder, siblings.count))
			let now = Date()
			let restored = SidebarItemRecord(
				profileID: archive.profileID,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				section: .today,
				kind: .tab,
				title: archive.title.isEmpty ? archive.url : archive.title,
				anchorURL: nil,
				currentURL: archive.url.isEmpty ? nil : archive.url,
				sortOrder: insertionIndex,
				createdAt: now,
				lastActiveAt: now
			)
			try insertItemRow(restored)
			siblings.insert(restored.id, at: insertionIndex)
			try reindexContainer(siblings)

			let deleteStmt = try prepare("DELETE FROM archives WHERE id = ?;")
			defer { sqlite3_finalize(deleteStmt) }
			bindUUID(deleteStmt, index: 1, value: archiveID)
			try stepDone(deleteStmt)

			return restored
		}
	}

	func deleteArchive(archiveID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM archives WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: archiveID)
			try stepDone(stmt)
			try requireChanges(entity: "archive", id: archiveID)
		}
	}

	func clearArchives(profileID: UUID) throws {
		try withTransaction {
			let stmt = try prepare("DELETE FROM archives WHERE profile_id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindUUID(stmt, index: 1, value: profileID)
			try stepDone(stmt)
		}
	}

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

	// MARK: - History, Site Permissions & Boosts

	func recordHistoryVisit(profileID: UUID, url: String, title: String, visitedAt: Date = Date()) throws {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty else {
			throw WorkspaceStoreError.invalidInput("History URL must not be empty.")
		}
		try withTransaction {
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

	func setBoostEnabled(boostID: UUID, isEnabled: Bool) throws {
		try withTransaction {
			let stmt = try prepare("UPDATE imported_boosts SET is_enabled = ? WHERE id = ?;")
			defer { sqlite3_finalize(stmt) }
			bindBool(stmt, index: 1, value: isEnabled)
			bindUUID(stmt, index: 2, value: boostID)
			try stepDone(stmt)
			try requireChanges(entity: "boost", id: boostID)
		}
	}

	@discardableResult
	func tidyTodayTabs(
		spaceID: UUID,
		groups: [(folderTitle: String, itemIDs: [UUID])]
	) throws -> TidyTabsResult {
		var normalizedGroups: [(title: String, itemIDs: [UUID])] = []
		var seenItemIDs: Set<UUID> = []
		for group in groups {
			let trimmedTitle = group.folderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmedTitle.isEmpty, !group.itemIDs.isEmpty else { continue }
			for itemID in group.itemIDs {
				guard seenItemIDs.insert(itemID).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate item ID in tidy groups: \(itemID.uuidString)")
				}
			}
			normalizedGroups.append((title: trimmedTitle, itemIDs: group.itemIDs))
		}
		guard !normalizedGroups.isEmpty else {
			return TidyTabsResult(createdFolderIDs: [], originalLocations: [])
		}

		return try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			var originalLocations: [TidyItemOriginalLocation] = []
			originalLocations.reserveCapacity(seenItemIDs.count)

			for group in normalizedGroups {
				for itemID in group.itemIDs {
					guard let item = try fetchItem(id: itemID) else {
						throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
					}
					guard item.spaceID == spaceID,
					      item.profileID == profileID,
					      item.section == .today,
					      item.kind == .tab,
					      item.parentFolderID == nil else {
						throw WorkspaceStoreError.invalidContainer(
							"Tidy Tabs requires root Today tab items in space \(spaceID.uuidString)."
						)
					}
					originalLocations.append(
						TidyItemOriginalLocation(
							itemID: item.id,
							parentFolderID: item.parentFolderID,
							sortOrder: item.sortOrder
						)
					)
				}
			}

			let remainingRootIDs = try containerItemIDs(
				profileID: profileID,
				section: .today,
				spaceID: spaceID,
				parentFolderID: nil,
				excluding: nil
			).filter { !seenItemIDs.contains($0) }

			var createdFolderIDs: [UUID] = []
			createdFolderIDs.reserveCapacity(normalizedGroups.count)

			let moveStmt = try prepare("UPDATE sidebar_items SET parent_folder_id = ?, sort_order = ? WHERE id = ?;")
			defer { sqlite3_finalize(moveStmt) }

			for (groupIndex, group) in normalizedGroups.enumerated() {
				let folder = SidebarItemRecord(
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: nil,
					section: .today,
					kind: .folder,
					title: group.title,
					iconName: "folder",
					sortOrder: groupIndex
				)
				try insertItemRow(folder)
				createdFolderIDs.append(folder.id)

				for (childIndex, itemID) in group.itemIDs.enumerated() {
					sqlite3_reset(moveStmt)
					sqlite3_clear_bindings(moveStmt)
					bindUUID(moveStmt, index: 1, value: folder.id)
					bindInt(moveStmt, index: 2, value: childIndex)
					bindUUID(moveStmt, index: 3, value: itemID)
					try stepDone(moveStmt)
				}
			}

			try reindexContainer(createdFolderIDs + remainingRootIDs)

			return TidyTabsResult(
				createdFolderIDs: createdFolderIDs,
				originalLocations: originalLocations
			)
		}
	}

	func undoTidyTabs(
		spaceID: UUID,
		createdFolderIDs: [UUID],
		originalLocations: [TidyItemOriginalLocation]
	) throws {
		try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			let createdFolderSet = Set(createdFolderIDs)
			let originalItemIDSet = Set(originalLocations.map(\.itemID))

			// Detach any non-recorded items that may have been moved into a Tidy folder before deleting the folder.
			if !createdFolderIDs.isEmpty {
				let rescueStmt = try prepare(
					"UPDATE sidebar_items SET parent_folder_id = NULL WHERE parent_folder_id = ? AND space_id = ?;"
				)
				defer { sqlite3_finalize(rescueStmt) }
				let selectChildrenStmt = try prepare(
					"SELECT id FROM sidebar_items WHERE parent_folder_id = ? AND space_id = ?;"
				)
				defer { sqlite3_finalize(selectChildrenStmt) }
				var strayParentReset = false
				for folderID in createdFolderIDs {
					sqlite3_reset(selectChildrenStmt)
					sqlite3_clear_bindings(selectChildrenStmt)
					bindUUID(selectChildrenStmt, index: 1, value: folderID)
					bindUUID(selectChildrenStmt, index: 2, value: spaceID)
					while sqlite3_step(selectChildrenStmt) == SQLITE_ROW {
						if let childID = try columnUUID(selectChildrenStmt, index: 0),
						   !originalItemIDSet.contains(childID) {
							strayParentReset = true
							break
						}
					}
					if strayParentReset {
						sqlite3_reset(rescueStmt)
						sqlite3_clear_bindings(rescueStmt)
						bindUUID(rescueStmt, index: 1, value: folderID)
						bindUUID(rescueStmt, index: 2, value: spaceID)
						try stepDone(rescueStmt)
						strayParentReset = false
					}
				}
			}

			var locationsByParent: [UUID?: [TidyItemOriginalLocation]] = [:]
			var parentOrder: [UUID?] = []

			let moveStmt = try prepare(
				"""
				UPDATE sidebar_items
				SET parent_folder_id = ?, sort_order = ?
				WHERE id = ? AND space_id = ? AND section = 'today' AND kind = 'tab';
				"""
			)
			defer { sqlite3_finalize(moveStmt) }

			for loc in originalLocations {
				guard let existing = try fetchItem(id: loc.itemID),
				      existing.spaceID == spaceID,
				      existing.profileID == profileID,
				      existing.section == .today,
				      existing.kind == .tab else {
					continue
				}
				var resolvedParentID: UUID?
				if let origParentID = loc.parentFolderID,
				   !createdFolderSet.contains(origParentID),
				   let parent = try fetchItem(id: origParentID),
				   parent.kind == .folder,
				   parent.section == existing.section,
				   parent.spaceID == spaceID,
				   parent.profileID == profileID {
					resolvedParentID = origParentID
				}

				sqlite3_reset(moveStmt)
				sqlite3_clear_bindings(moveStmt)
				bindUUID(moveStmt, index: 1, value: resolvedParentID)
				bindInt(moveStmt, index: 2, value: loc.sortOrder)
				bindUUID(moveStmt, index: 3, value: loc.itemID)
				bindUUID(moveStmt, index: 4, value: spaceID)
				try stepDone(moveStmt)

				if locationsByParent[resolvedParentID] == nil {
					parentOrder.append(resolvedParentID)
				}
				locationsByParent[resolvedParentID, default: []].append(
					TidyItemOriginalLocation(
						itemID: loc.itemID,
						parentFolderID: resolvedParentID,
						sortOrder: loc.sortOrder
					)
				)
			}

			if !createdFolderIDs.isEmpty {
				let deleteStmt = try prepare(
					"DELETE FROM sidebar_items WHERE id = ? AND space_id = ? AND section = 'today' AND kind = 'folder';"
				)
				defer { sqlite3_finalize(deleteStmt) }
				for folderID in createdFolderIDs {
					sqlite3_reset(deleteStmt)
					sqlite3_clear_bindings(deleteStmt)
					bindUUID(deleteStmt, index: 1, value: folderID)
					bindUUID(deleteStmt, index: 2, value: spaceID)
					try stepDone(deleteStmt)
				}
			}

			for parentID in parentOrder {
				guard let restoredLocs = locationsByParent[parentID] else { continue }
				let movedIDSet = Set(restoredLocs.map(\.itemID))
				let remaining = try containerItemIDs(
					profileID: profileID,
					section: .today,
					spaceID: spaceID,
					parentFolderID: parentID,
					excluding: nil
				).filter { !movedIDSet.contains($0) }

				var merged = remaining
				for loc in restoredLocs.sorted(by: { $0.sortOrder < $1.sortOrder }) {
					let insertionIndex = max(0, min(loc.sortOrder, merged.count))
					merged.insert(loc.itemID, at: insertionIndex)
				}
				try reindexContainer(merged)
			}
		}
	}

	func redoTidyTabs(
		spaceID: UUID,
		folderRecords: [SidebarItemRecord],
		movedItemIDsByFolderID: [(folderID: UUID, itemIDs: [UUID])]
	) throws {
		guard !folderRecords.isEmpty else { return }
		try withTransaction {
			guard let profileID = try spaceProfileID(id: spaceID) else {
				throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
			}

			let sortedFolders = folderRecords.sorted(by: WorkspaceSessionState.sortComparator)
			let folderIDSet = Set(sortedFolders.map(\.id))
			let allMovedIDs = Set(movedItemIDsByFolderID.flatMap(\.itemIDs))

			let remainingRootIDs = try containerItemIDs(
				profileID: profileID,
				section: .today,
				spaceID: spaceID,
				parentFolderID: nil,
				excluding: nil
			).filter { !allMovedIDs.contains($0) && !folderIDSet.contains($0) }

			for (index, folder) in sortedFolders.enumerated() {
				var record = folder
				record.profileID = profileID
				record.spaceID = spaceID
				record.parentFolderID = nil
				record.section = .today
				record.kind = .folder
				record.sortOrder = index
				try insertItemRow(record)
			}

			let moveStmt = try prepare(
				"UPDATE sidebar_items SET parent_folder_id = ?, sort_order = ? WHERE id = ? AND space_id = ?;"
			)
			defer { sqlite3_finalize(moveStmt) }

			for (folderID, itemIDs) in movedItemIDsByFolderID {
				var validIndex = 0
				for itemID in itemIDs {
					guard let item = try fetchItem(id: itemID),
					      item.spaceID == spaceID,
					      item.profileID == profileID,
					      item.section == .today,
					      item.kind == .tab else {
						continue
					}
					sqlite3_reset(moveStmt)
					sqlite3_clear_bindings(moveStmt)
					bindUUID(moveStmt, index: 1, value: folderID)
					bindInt(moveStmt, index: 2, value: validIndex)
					bindUUID(moveStmt, index: 3, value: itemID)
					bindUUID(moveStmt, index: 4, value: spaceID)
					try stepDone(moveStmt)
					validIndex += 1
				}
			}

			try reindexContainer(sortedFolders.map(\.id) + remainingRootIDs)
		}
	}

	func restoreSnapshotItems(
		_ items: [SidebarItemRecord],
		deletingArchiveIDs archiveIDs: [UUID],
		setActiveItemID: UUID? = nil,
		inSpaceID: UUID? = nil
	) throws {
		struct ContainerKey: Hashable {
			let profileID: UUID
			let spaceID: UUID?
			let parentFolderID: UUID?
			let section: SidebarSection
		}

		try withTransaction {
			let sorted = try topologicallySortedItems(items)
			let restoredIDSet = Set(sorted.map(\.id))

			var containerOrder: [ContainerKey] = []
			var restoredByContainer: [ContainerKey: [SidebarItemRecord]] = [:]

			for item in sorted {
				var resolvedItem = item
				if let origParentID = item.parentFolderID {
					if let parent = try fetchItem(id: origParentID),
					   parent.kind == .folder,
					   parent.profileID == item.profileID,
					   parent.section == item.section,
					   parent.spaceID == item.spaceID {
						resolvedItem.parentFolderID = origParentID
					} else {
						resolvedItem.parentFolderID = nil
					}
				}
				try validateItemContainer(
					itemID: resolvedItem.id,
					profileID: resolvedItem.profileID,
					section: resolvedItem.section,
					spaceID: resolvedItem.spaceID,
					parentFolderID: resolvedItem.parentFolderID,
					isFolder: resolvedItem.kind == .folder
				)
				try insertItemRow(resolvedItem)

				let key = ContainerKey(
					profileID: resolvedItem.profileID,
					spaceID: resolvedItem.spaceID,
					parentFolderID: resolvedItem.parentFolderID,
					section: resolvedItem.section
				)
				if restoredByContainer[key] == nil {
					containerOrder.append(key)
				}
				restoredByContainer[key, default: []].append(resolvedItem)
			}

			for key in containerOrder {
				guard let restoredInContainer = restoredByContainer[key] else { continue }
				let existing = try containerItemIDs(
					profileID: key.profileID,
					section: key.section,
					spaceID: key.spaceID,
					parentFolderID: key.parentFolderID,
					excluding: nil
				).filter { !restoredIDSet.contains($0) }

				var merged = existing
				for item in restoredInContainer.sorted(by: WorkspaceSessionState.sortComparator) {
					let insertionIndex = max(0, min(item.sortOrder, merged.count))
					merged.insert(item.id, at: insertionIndex)
				}
				try reindexContainer(merged)
			}

			if !archiveIDs.isEmpty {
				let deleteStmt = try prepare("DELETE FROM archives WHERE id = ?;")
				defer { sqlite3_finalize(deleteStmt) }
				for archiveID in archiveIDs {
					sqlite3_reset(deleteStmt)
					sqlite3_clear_bindings(deleteStmt)
					bindUUID(deleteStmt, index: 1, value: archiveID)
					try stepDone(deleteStmt)
				}
			}

			if let spaceID = inSpaceID, let activeItemID = setActiveItemID {
				try setActiveItem(spaceID: spaceID, itemID: activeItemID)
			}
		}
	}

	func restoreDeletedSpace(
		_ space: SpaceRecord,
		items: [SidebarItemRecord],
		setActive: Bool
	) throws {
		try withTransaction {
			try insertSpaceRow(space)
			for item in try topologicallySortedItems(items) {
				try validateItemContainer(
					itemID: item.id,
					profileID: item.profileID,
					section: item.section,
					spaceID: item.spaceID,
					parentFolderID: item.parentFolderID,
					isFolder: item.kind == .folder
				)
				try insertItemRow(item)
			}
			if let activeID = space.activeItemID, try fetchItem(id: activeID) == nil {
				try setActiveItem(spaceID: space.id, itemID: nil)
			}
			if setActive {
				try setMetaValue(Self.activeSpaceMetaKey, value: space.id.uuidString)
			}
		}
	}

	func applyImport(
		profiles: [ProfileRecord],
		spaces: [SpaceRecord],
		items: [SidebarItemRecord],
		boosts: [ImportedBoostRecord],
		setActiveSpaceID: UUID? = nil
	) throws {
		try withTransaction {
			var seenProfileIDs: Set<UUID> = []
			for profile in profiles {
				guard seenProfileIDs.insert(profile.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate profile ID in import: \(profile.id.uuidString)")
				}
				guard ProfileKeySanitizer.isValid(profile.engineKey) else {
					throw WorkspaceStoreError.invalidInput("Invalid profile engine key: \(profile.engineKey)")
				}
				try insertProfileRow(profile)
			}

			var seenSpaceIDs: Set<UUID> = []
			for space in spaces {
				guard seenSpaceIDs.insert(space.id).inserted else {
					throw WorkspaceStoreError.invalidInput("Duplicate space ID in import: \(space.id.uuidString)")
				}
				try insertSpaceRow(space)
			}

			for item in try topologicallySortedItems(items) {
				try validateItemContainer(
					itemID: item.id,
					profileID: item.profileID,
					section: item.section,
					spaceID: item.spaceID,
					parentFolderID: item.parentFolderID,
					isFolder: item.kind == .folder
				)
				try insertItemRow(item)
			}

			for boost in boosts {
				try insertBoostRow(boost)
			}

			if let setActiveSpaceID {
				guard try spaceExists(id: setActiveSpaceID) else {
					throw WorkspaceStoreError.notFound("space \(setActiveSpaceID.uuidString)")
				}
				try setMetaValue(Self.activeSpaceMetaKey, value: setActiveSpaceID.uuidString)
			}
		}
	}

	// MARK: - Schema & Connection

	private func configureConnection(isInMemory: Bool) throws {
		try execute("PRAGMA busy_timeout = 5000;")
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

	private func migrateIfNeeded() throws {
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
				bindInt(stmt, index: 1, value: Self.currentSchemaVersion)
				bindDate(stmt, index: 2, value: Date())
				try stepDone(stmt)
			}
		}
	}

	private func tableColumns(table: String) throws -> Set<String> {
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

	private func ensureColumnExists(table: String, column: String, definition: String) throws {
		let existing = try tableColumns(table: table)
		guard !existing.contains(column.lowercased()) else { return }
		try execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
	}

	// MARK: - Internal Row Operations

	private func insertProfileRow(_ profile: ProfileRecord) throws {
		let stmt = try prepare(
			"INSERT INTO profiles (id, engine_key, name, sort_order, created_at) VALUES (?, ?, ?, ?, ?);"
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profile.id)
		bindString(stmt, index: 2, value: profile.engineKey)
		bindString(stmt, index: 3, value: profile.name)
		bindInt(stmt, index: 4, value: profile.sortOrder)
		bindDate(stmt, index: 5, value: profile.createdAt)
		try stepDone(stmt)
	}

	private func insertSpaceRow(_ space: SpaceRecord) throws {
		let themeJSON = try encodeTheme(space.theme)
		let stmt = try prepare(
			"""
			INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: space.id)
		bindUUID(stmt, index: 2, value: space.profileID)
		bindString(stmt, index: 3, value: space.name)
		bindString(stmt, index: 4, value: space.iconName)
		bindString(stmt, index: 5, value: themeJSON)
		bindInt(stmt, index: 6, value: space.sortOrder)
		bindUUID(stmt, index: 7, value: space.activeItemID)
		bindDate(stmt, index: 8, value: space.createdAt)
		try stepDone(stmt)
	}

	private func insertItemRow(_ item: SidebarItemRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO sidebar_items (
				id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
				anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
				badge_text, sort_order, created_at, last_active_at,
				saved_scroll_x, saved_scroll_y, is_sleeping
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: item.id)
		bindUUID(stmt, index: 2, value: item.profileID)
		bindUUID(stmt, index: 3, value: item.spaceID)
		bindUUID(stmt, index: 4, value: item.parentFolderID)
		bindString(stmt, index: 5, value: item.section.rawValue)
		bindString(stmt, index: 6, value: item.kind.rawValue)
		bindString(stmt, index: 7, value: item.title)
		bindString(stmt, index: 8, value: item.customTitle)
		bindString(stmt, index: 9, value: item.anchorURL)
		bindString(stmt, index: 10, value: item.currentURL)
		bindString(stmt, index: 11, value: item.iconName)
		bindString(stmt, index: 12, value: item.colorTintHex)
		bindBool(stmt, index: 13, value: item.isCollapsed)
		bindBool(stmt, index: 14, value: item.isUnread)
		bindString(stmt, index: 15, value: item.badgeText)
		bindInt(stmt, index: 16, value: item.sortOrder)
		bindDate(stmt, index: 17, value: item.createdAt)
		bindDate(stmt, index: 18, value: item.lastActiveAt)
		bindDouble(stmt, index: 19, value: item.savedScrollX)
		bindDouble(stmt, index: 20, value: item.savedScrollY)
		bindBool(stmt, index: 21, value: item.isSleeping)
		try stepDone(stmt)
	}

	private func insertArchiveRow(_ record: ArchiveRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO archives (
				id, profile_id, space_id, url, title, reason,
				original_section, original_parent_folder_id, original_folder_title,
				original_sort_order, archived_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: record.id)
		bindUUID(stmt, index: 2, value: record.profileID)
		bindUUID(stmt, index: 3, value: record.spaceID)
		bindString(stmt, index: 4, value: record.url)
		bindString(stmt, index: 5, value: record.title)
		bindString(stmt, index: 6, value: record.reason.rawValue)
		bindString(stmt, index: 7, value: record.originalSection.rawValue)
		bindUUID(stmt, index: 8, value: record.originalParentFolderID)
		bindString(stmt, index: 9, value: record.originalFolderTitle)
		bindInt(stmt, index: 10, value: record.originalSortOrder)
		bindDate(stmt, index: 11, value: record.archivedAt)
		try stepDone(stmt)
	}

	private func insertBoostRow(_ boost: ImportedBoostRecord) throws {
		let stmt = try prepare(
			"""
			INSERT INTO imported_boosts (
				id, profile_id, host_pattern, name, css, js, is_enabled, created_at
			) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: boost.id)
		bindUUID(stmt, index: 2, value: boost.profileID)
		bindString(stmt, index: 3, value: boost.hostPattern)
		bindString(stmt, index: 4, value: boost.name)
		bindString(stmt, index: 5, value: boost.css)
		bindString(stmt, index: 6, value: boost.js)
		bindBool(stmt, index: 7, value: boost.isEnabled)
		bindDate(stmt, index: 8, value: boost.createdAt)
		try stepDone(stmt)
	}

	private func loadProfiles() throws -> [ProfileRecord] {
		let stmt = try prepare(
			"SELECT id, engine_key, name, sort_order, created_at FROM profiles ORDER BY sort_order ASC, created_at ASC;"
		)
		defer { sqlite3_finalize(stmt) }

		var result: [ProfileRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let engineKey = columnString(stmt, index: 1),
				      let name = columnString(stmt, index: 2),
				      let sortOrder = columnInt(stmt, index: 3),
				      let createdAt = columnDate(stmt, index: 4) else {
					throw WorkspaceStoreError.corruptedData("Invalid profile row.")
				}
				result.append(ProfileRecord(id: id, engineKey: engineKey, name: name, sortOrder: sortOrder, createdAt: createdAt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	private func loadSpaces() throws -> [SpaceRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at
			FROM spaces
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }

		var result: [SpaceRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let profileID = try columnUUID(stmt, index: 1),
				      let name = columnString(stmt, index: 2),
				      let iconName = columnString(stmt, index: 3),
				      let themeJSON = columnString(stmt, index: 4),
				      let sortOrder = columnInt(stmt, index: 5),
				      let createdAt = columnDate(stmt, index: 7) else {
					throw WorkspaceStoreError.corruptedData("Invalid space row.")
				}
				let activeItemID = try columnUUID(stmt, index: 6)
				let theme = try decodeTheme(themeJSON)
				result.append(
					SpaceRecord(
						id: id,
						profileID: profileID,
						name: name,
						iconName: iconName,
						theme: theme,
						sortOrder: sortOrder,
						activeItemID: activeItemID,
						createdAt: createdAt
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

	private func loadItems() throws -> [SidebarItemRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
			       anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
			       badge_text, sort_order, created_at, last_active_at,
			       saved_scroll_x, saved_scroll_y, is_sleeping
			FROM sidebar_items
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }

		var result: [SidebarItemRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readItemRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	private func fetchItem(id: UUID) throws -> SidebarItemRecord? {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, parent_folder_id, section, kind, title, custom_title,
			       anchor_url, current_url, icon_name, color_tint_hex, is_collapsed, is_unread,
			       badge_text, sort_order, created_at, last_active_at,
			       saved_scroll_x, saved_scroll_y, is_sleeping
			FROM sidebar_items
			WHERE id = ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readItemRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	private func readItemRow(_ stmt: OpaquePointer) throws -> SidebarItemRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let profileID = try columnUUID(stmt, index: 1),
		      let sectionRaw = columnString(stmt, index: 4),
		      let section = SidebarSection(rawValue: sectionRaw),
		      let kindRaw = columnString(stmt, index: 5),
		      let kind = SidebarItemKind(rawValue: kindRaw),
		      let title = columnString(stmt, index: 6),
		      let sortOrder = columnInt(stmt, index: 15),
		      let createdAt = columnDate(stmt, index: 16) else {
			throw WorkspaceStoreError.corruptedData("Invalid sidebar_items row.")
		}

		return SidebarItemRecord(
			id: id,
			profileID: profileID,
			spaceID: try columnUUID(stmt, index: 2),
			parentFolderID: try columnUUID(stmt, index: 3),
			section: section,
			kind: kind,
			title: title,
			customTitle: columnString(stmt, index: 7),
			anchorURL: columnString(stmt, index: 8),
			currentURL: columnString(stmt, index: 9),
			iconName: columnString(stmt, index: 10),
			colorTintHex: columnString(stmt, index: 11),
			isCollapsed: columnBool(stmt, index: 12),
			isUnread: columnBool(stmt, index: 13),
			badgeText: columnString(stmt, index: 14),
			sortOrder: sortOrder,
			createdAt: createdAt,
			lastActiveAt: columnDate(stmt, index: 17),
			savedScrollX: columnDouble(stmt, index: 18),
			savedScrollY: columnDouble(stmt, index: 19),
			isSleeping: columnBool(stmt, index: 20)
		)
	}

	private func loadArchives(profileID: UUID?, limit: Int?) throws -> [ArchiveRecord] {
		var sql = """
		SELECT id, profile_id, space_id, url, title, reason,
		       original_section, original_parent_folder_id, original_folder_title,
		       original_sort_order, archived_at
		FROM archives
		"""
		if profileID != nil {
			sql += " WHERE profile_id = ?"
		}
		sql += " ORDER BY archived_at DESC, rowid DESC"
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

		var result: [ArchiveRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				result.append(try readArchiveRow(stmt))
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return result
	}

	private func fetchArchive(id: UUID) throws -> ArchiveRecord? {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, space_id, url, title, reason,
			       original_section, original_parent_folder_id, original_folder_title,
			       original_sort_order, archived_at
			FROM archives
			WHERE id = ?;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try readArchiveRow(stmt)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	private func readArchiveRow(_ stmt: OpaquePointer) throws -> ArchiveRecord {
		guard let id = try columnUUID(stmt, index: 0),
		      let rowProfileID = try columnUUID(stmt, index: 1),
		      let url = columnString(stmt, index: 3),
		      let title = columnString(stmt, index: 4),
		      let reasonRaw = columnString(stmt, index: 5),
		      let reason = ArchiveReason(rawValue: reasonRaw),
		      let sectionRaw = columnString(stmt, index: 6),
		      let originalSection = SidebarSection(rawValue: sectionRaw),
		      let archivedAt = columnDate(stmt, index: 10) else {
			throw WorkspaceStoreError.corruptedData("Invalid archives row.")
		}
		return ArchiveRecord(
			id: id,
			profileID: rowProfileID,
			spaceID: try columnUUID(stmt, index: 2),
			url: url,
			title: title,
			reason: reason,
			originalSection: originalSection,
			originalParentFolderID: try columnUUID(stmt, index: 7),
			originalFolderTitle: columnString(stmt, index: 8),
			originalSortOrder: columnInt(stmt, index: 9),
			archivedAt: archivedAt
		)
	}

	private func loadBoosts() throws -> [ImportedBoostRecord] {
		let stmt = try prepare(
			"""
			SELECT id, profile_id, host_pattern, name, css, js, is_enabled, created_at
			FROM imported_boosts
			ORDER BY created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }

		var result: [ImportedBoostRecord] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0),
				      let hostPattern = columnString(stmt, index: 2),
				      let name = columnString(stmt, index: 3),
				      let createdAt = columnDate(stmt, index: 7) else {
					throw WorkspaceStoreError.corruptedData("Invalid imported_boosts row.")
				}
				result.append(
					ImportedBoostRecord(
						id: id,
						profileID: try columnUUID(stmt, index: 1),
						hostPattern: hostPattern,
						name: name,
						css: columnString(stmt, index: 4),
						js: columnString(stmt, index: 5),
						isEnabled: columnBool(stmt, index: 6),
						createdAt: createdAt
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

	private func loadDownloads(profileID: UUID?, limit: Int?) throws -> [DownloadRecord] {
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

	private func readDownloadRow(_ stmt: OpaquePointer) throws -> DownloadRecord {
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

	private static func normalizeSiteOrigin(_ raw: String) -> String {
		if let normalized = URLCleaner.normalizedOrigin(for: raw) {
			return normalized
		}
		return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
	}

	private func loadHistoryEntries(profileID: UUID?, limit: Int?) throws -> [HistoryEntryRecord] {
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

	private func readHistoryRow(_ stmt: OpaquePointer) throws -> HistoryEntryRecord {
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

	private func loadSitePermissions(profileID: UUID?, origin: String?) throws -> [SitePermissionRecord] {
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

	// MARK: - Tree & Container Helpers

	private func validateItemContainer(
		itemID: UUID,
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		isFolder: Bool
	) throws {
		if section == .favorite {
			if spaceID != nil {
				throw WorkspaceStoreError.invalidContainer("Favorite items are profile-wide and must not specify a spaceID.")
			}
			if isFolder {
				throw WorkspaceStoreError.invalidContainer("Folders are not supported in the Favorite section.")
			}
			if parentFolderID != nil {
				throw WorkspaceStoreError.invalidContainer("Favorite items cannot be nested inside folders.")
			}
			return
		}

		guard let spaceID else {
			throw WorkspaceStoreError.invalidContainer("Items in section '\(section.rawValue)' require a spaceID.")
		}
		guard let ownerProfileID = try spaceProfileID(id: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		guard ownerProfileID == profileID else {
			throw WorkspaceStoreError.invalidContainer("Space \(spaceID.uuidString) belongs to a different profile.")
		}
		guard let parentFolderID else { return }

		if parentFolderID == itemID {
			throw WorkspaceStoreError.folderCycleDetected
		}

		guard let parent = try fetchItem(id: parentFolderID) else {
			throw WorkspaceStoreError.notFound("parent folder \(parentFolderID.uuidString)")
		}
		guard parent.kind == .folder else {
			throw WorkspaceStoreError.invalidContainer("Parent item \(parentFolderID.uuidString) is not a folder.")
		}
		guard parent.profileID == profileID && parent.section == section && parent.spaceID == spaceID else {
			throw WorkspaceStoreError.invalidContainer("Parent folder belongs to a different profile, space, or section.")
		}

		if isFolder {
			var visited: Set<UUID> = [parentFolderID]
			var ancestorID = parent.parentFolderID
			while let currentID = ancestorID {
				if currentID == itemID {
					throw WorkspaceStoreError.folderCycleDetected
				}
				if !visited.insert(currentID).inserted {
					throw WorkspaceStoreError.folderCycleDetected
				}
				ancestorID = try fetchItem(id: currentID)?.parentFolderID
			}
		}
	}

	private func containerItemIDs(
		profileID: UUID,
		section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		excluding excludedID: UUID?
	) throws -> [UUID] {
		let stmt = try prepare(
			"""
			SELECT id
			FROM sidebar_items
			WHERE profile_id = ?
			  AND section = ?
			  AND space_id IS ?
			  AND parent_folder_id IS ?
			ORDER BY sort_order ASC, created_at ASC;
			"""
		)
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		bindString(stmt, index: 2, value: section.rawValue)
		bindUUID(stmt, index: 3, value: spaceID)
		bindUUID(stmt, index: 4, value: parentFolderID)

		var ids: [UUID] = []
		while true {
			let rc = sqlite3_step(stmt)
			if rc == SQLITE_ROW {
				guard let id = try columnUUID(stmt, index: 0) else {
					throw WorkspaceStoreError.corruptedData("Invalid item UUID in container query.")
				}
				if id != excludedID {
					ids.append(id)
				}
			} else if rc == SQLITE_DONE {
				break
			} else {
				throw lastSQLiteError()
			}
		}
		return ids
	}

	private func reindexContainer(_ orderedIDs: [UUID]) throws {
		guard !orderedIDs.isEmpty else { return }
		let stmt = try prepare("UPDATE sidebar_items SET sort_order = ? WHERE id = ?;")
		defer { sqlite3_finalize(stmt) }
		for (index, id) in orderedIDs.enumerated() {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindInt(stmt, index: 1, value: index)
			bindUUID(stmt, index: 2, value: id)
			try stepDone(stmt)
		}
	}

	private func collectSubtreeIDs(rootID: UUID) throws -> [UUID] {
		var result: [UUID] = [rootID]
		var visited: Set<UUID> = [rootID]
		var queue: [UUID] = [rootID]
		let stmt = try prepare("SELECT id FROM sidebar_items WHERE parent_folder_id = ?;")
		defer { sqlite3_finalize(stmt) }

		while !queue.isEmpty {
			let current = queue.removeFirst()
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: current)
			while true {
				let rc = sqlite3_step(stmt)
				if rc == SQLITE_ROW {
					if let childID = try columnUUID(stmt, index: 0) {
						guard visited.insert(childID).inserted else {
							throw WorkspaceStoreError.folderCycleDetected
						}
						result.append(childID)
						queue.append(childID)
					}
				} else if rc == SQLITE_DONE {
					break
				} else {
					throw lastSQLiteError()
				}
			}
		}
		return result
	}

	private func updateDescendantLocation(folderID: UUID, section: SidebarSection, spaceID: UUID?) throws {
		let descendants = try collectSubtreeIDs(rootID: folderID).dropFirst()
		guard !descendants.isEmpty else { return }
		let stmt = try prepare("UPDATE sidebar_items SET section = ?, space_id = ? WHERE id = ?;")
		defer { sqlite3_finalize(stmt) }
		for childID in descendants {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindString(stmt, index: 1, value: section.rawValue)
			bindUUID(stmt, index: 2, value: spaceID)
			bindUUID(stmt, index: 3, value: childID)
			try stepDone(stmt)
		}
	}

	private func clearActiveItemReferences(for itemIDs: [UUID], excludingSpaceID: UUID? = nil) throws {
		guard !itemIDs.isEmpty else { return }
		let sql = excludingSpaceID == nil
			? "UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ?;"
			: "UPDATE spaces SET active_item_id = NULL WHERE active_item_id = ? AND id != ?;"
		let stmt = try prepare(sql)
		defer { sqlite3_finalize(stmt) }
		for id in itemIDs {
			sqlite3_reset(stmt)
			sqlite3_clear_bindings(stmt)
			bindUUID(stmt, index: 1, value: id)
			if let excludingSpaceID {
				bindUUID(stmt, index: 2, value: excludingSpaceID)
			}
			try stepDone(stmt)
		}
	}

	private func topologicallySortedItems(_ items: [SidebarItemRecord]) throws -> [SidebarItemRecord] {
		var byID: [UUID: SidebarItemRecord] = [:]
		byID.reserveCapacity(items.count)
		for item in items {
			guard byID.updateValue(item, forKey: item.id) == nil else {
				throw WorkspaceStoreError.invalidInput("Duplicate sidebar item ID in import: \(item.id.uuidString)")
			}
		}
		var depthCache: [UUID: Int] = [:]

		func depth(of item: SidebarItemRecord, visiting: inout Set<UUID>) throws -> Int {
			if let cached = depthCache[item.id] {
				return cached
			}
			guard let parentID = item.parentFolderID else {
				depthCache[item.id] = 0
				return 0
			}
			guard let parent = byID[parentID] else {
				depthCache[item.id] = 1
				return 1
			}
			guard visiting.insert(item.id).inserted else {
				throw WorkspaceStoreError.folderCycleDetected
			}
			let parentDepth = try depth(of: parent, visiting: &visiting)
			visiting.remove(item.id)
			let value = parentDepth + 1
			depthCache[item.id] = value
			return value
		}

		for item in items {
			var visiting: Set<UUID> = []
			_ = try depth(of: item, visiting: &visiting)
		}

		return items.sorted { lhs, rhs in
			let d1 = depthCache[lhs.id] ?? 0
			let d2 = depthCache[rhs.id] ?? 0
			if d1 != d2 { return d1 < d2 }
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
	}

	// MARK: - Meta & Existence Helpers

	private func spaceProfileID(id: UUID) throws -> UUID? {
		let stmt = try prepare("SELECT profile_id FROM spaces WHERE id = ? LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: id)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			guard let profileID = try columnUUID(stmt, index: 0) else {
				throw WorkspaceStoreError.corruptedData("Invalid space profile_id.")
			}
			return profileID
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	private func countItemsInSpace(_ spaceID: UUID) throws -> Int {
		let stmt = try prepare("SELECT COUNT(*) FROM sidebar_items WHERE space_id = ?;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: spaceID)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return columnInt(stmt, index: 0) ?? 0
		} else if rc == SQLITE_DONE {
			return 0
		} else {
			throw lastSQLiteError()
		}
	}

	private func spaceExists(id: UUID) throws -> Bool {
		try spaceProfileID(id: id) != nil
	}

	private func firstSpaceID(forProfile profileID: UUID) throws -> UUID? {
		let stmt = try prepare("SELECT id FROM spaces WHERE profile_id = ? ORDER BY sort_order ASC, created_at ASC LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		bindUUID(stmt, index: 1, value: profileID)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return try columnUUID(stmt, index: 0)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	private func metaValue(_ key: String) throws -> String? {
		let stmt = try prepare("SELECT value FROM workspace_meta WHERE key = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW {
			return columnString(stmt, index: 0)
		} else if rc == SQLITE_DONE {
			return nil
		} else {
			throw lastSQLiteError()
		}
	}

	private func setMetaValue(_ key: String, value: String) throws {
		let stmt = try prepare(
			"INSERT INTO workspace_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
		)
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		bindString(stmt, index: 2, value: value)
		try stepDone(stmt)
	}

	private func deleteMetaValue(_ key: String) throws {
		let stmt = try prepare("DELETE FROM workspace_meta WHERE key = ?;")
		defer { sqlite3_finalize(stmt) }
		bindString(stmt, index: 1, value: key)
		try stepDone(stmt)
	}

	private func reconcileActiveSpaceMeta() throws {
		if let raw = try metaValue(Self.activeSpaceMetaKey),
		   let currentID = UUID(uuidString: raw),
		   try spaceExists(id: currentID) {
			return
		}
		let stmt = try prepare("SELECT id FROM spaces ORDER BY sort_order ASC, created_at ASC LIMIT 1;")
		defer { sqlite3_finalize(stmt) }
		let rc = sqlite3_step(stmt)
		if rc == SQLITE_ROW, let fallback = columnString(stmt, index: 0) {
			try setMetaValue(Self.activeSpaceMetaKey, value: fallback)
		} else if rc == SQLITE_DONE {
			try deleteMetaValue(Self.activeSpaceMetaKey)
		} else {
			throw lastSQLiteError()
		}
	}

	// MARK: - Theme Serialization

	private func encodeTheme(_ theme: SpaceTheme) throws -> String {
		let data = try encoder.encode(theme)
		guard let string = String(data: data, encoding: .utf8) else {
			throw WorkspaceStoreError.invalidInput("Unable to encode SpaceTheme as UTF-8.")
		}
		return string
	}

	private func decodeTheme(_ json: String) throws -> SpaceTheme {
		guard let data = json.data(using: .utf8) else {
			throw WorkspaceStoreError.corruptedData("Invalid UTF-8 in theme_json.")
		}
		do {
			return try decoder.decode(SpaceTheme.self, from: data)
		} catch {
			throw WorkspaceStoreError.corruptedData("Failed to decode theme_json: \(error)")
		}
	}

	// MARK: - SQLite Plumbing

	private func requireDB() throws -> OpaquePointer {
		precondition(Thread.isMainThread, "WorkspaceStore must only be accessed on the main thread.")
		guard let db else {
			throw WorkspaceStoreError.storeClosed
		}
		return db
	}

	private func withTransaction<T>(_ body: () throws -> T) throws -> T {
		precondition(Thread.isMainThread, "WorkspaceStore must only be accessed on the main thread.")
		let depth = transactionDepth
		if depth == 0 {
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

	private func execute(_ sql: String) throws {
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

	private func prepare(_ sql: String) throws -> OpaquePointer {
		let db = try requireDB()
		var stmt: OpaquePointer?
		let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
		guard rc == SQLITE_OK, let prepared = stmt else {
			throw WorkspaceStoreError.sqliteError(code: rc, message: currentErrorMessage(db))
		}
		return prepared
	}

	private func stepDone(_ stmt: OpaquePointer) throws {
		let rc = sqlite3_step(stmt)
		guard rc == SQLITE_DONE else {
			throw lastSQLiteError()
		}
	}

	private func querySingleInt(_ sql: String) throws -> Int? {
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

	private func requireChanges(entity: String, id: UUID) throws {
		let db = try requireDB()
		guard sqlite3_changes(db) > 0 else {
			throw WorkspaceStoreError.notFound("\(entity) \(id.uuidString)")
		}
	}

	private func lastSQLiteError() -> WorkspaceStoreError {
		guard let db else { return .storeClosed }
		return .sqliteError(code: sqlite3_errcode(db), message: currentErrorMessage(db))
	}

	private func currentErrorMessage(_ db: OpaquePointer) -> String {
		sqlite3_errmsg(db).map { String(cString: $0) } ?? "SQLite error"
	}

	private func bindUUID(_ stmt: OpaquePointer, index: Int32, value: UUID?) {
		bindString(stmt, index: index, value: value?.uuidString)
	}

	private func bindString(_ stmt: OpaquePointer, index: Int32, value: String?) {
		if let value {
			_ = value.withCString { cString in
				sqlite3_bind_text(stmt, index, cString, -1, sqliteTransient)
			}
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func bindInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
		if let value {
			sqlite3_bind_int64(stmt, index, Int64(value))
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func bindInt64(_ stmt: OpaquePointer, index: Int32, value: Int64?) {
		if let value {
			sqlite3_bind_int64(stmt, index, value)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func bindUInt64(_ stmt: OpaquePointer, index: Int32, value: UInt64?) {
		if let value {
			sqlite3_bind_int64(stmt, index, Int64(bitPattern: value))
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func bindBool(_ stmt: OpaquePointer, index: Int32, value: Bool) {
		sqlite3_bind_int(stmt, index, value ? 1 : 0)
	}

	private func bindDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
		if let value {
			sqlite3_bind_double(stmt, index, value)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func bindDate(_ stmt: OpaquePointer, index: Int32, value: Date?) {
		if let value {
			sqlite3_bind_double(stmt, index, value.timeIntervalSinceReferenceDate)
		} else {
			sqlite3_bind_null(stmt, index)
		}
	}

	private func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
		      let cString = sqlite3_column_text(stmt, index) else {
			return nil
		}
		return String(cString: cString)
	}

	private func columnUUID(_ stmt: OpaquePointer, index: Int32) throws -> UUID? {
		guard let raw = columnString(stmt, index: index) else { return nil }
		guard let uuid = UUID(uuidString: raw) else {
			throw WorkspaceStoreError.corruptedData("Invalid UUID '\(raw)' in database.")
		}
		return uuid
	}

	private func columnInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return Int(sqlite3_column_int64(stmt, index))
	}

	private func columnInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return sqlite3_column_int64(stmt, index)
	}

	private func columnUInt64(_ stmt: OpaquePointer, index: Int32) -> UInt64? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return UInt64(bitPattern: sqlite3_column_int64(stmt, index))
	}

	private func columnBool(_ stmt: OpaquePointer, index: Int32) -> Bool {
		sqlite3_column_int(stmt, index) != 0
	}

	private func columnDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return sqlite3_column_double(stmt, index)
	}

	private func columnDate(_ stmt: OpaquePointer, index: Int32) -> Date? {
		guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
		return Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, index))
	}
}
