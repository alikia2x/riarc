import AppKit
import Foundation
import SQLite3

private enum DownloadsMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 100
	static var pausedIDs: [UInt64] = []
	static var resumedIDs: [UInt64] = []
	static var cancelledIDs: [UInt64] = []

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 100
		pausedIDs.removeAll()
		resumedIDs.removeAll()
		cancelledIDs.removeAll()
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitDownloadUpdated(
		profile: ri_handle,
		tab: ri_handle,
		downloadID: UInt64,
		state: ri_download_state,
		receivedBytes: Int64,
		totalBytes: Int64,
		targetPath: String,
		mimeType: String,
		fileName: String,
		isPaused: Bool = false
	) {
		targetPath.withCString { cTarget in
			mimeType.withCString { cMime in
				fileName.withCString { cFile in
					var dl = ri_download_data(
						download_id: downloadID,
						state: state,
						received_bytes: receivedBytes,
						total_bytes: totalBytes,
						target_path: cTarget,
						mime_type: cMime,
						file_name: cFile
					)
					withUnsafePointer(to: &dl) { dlPtr in
						var event = ri_event()
						event.struct_size = UInt32(MemoryLayout<ri_event>.size)
						event.type = RI_DOWNLOAD_UPDATED
						event.profile = profile
						event.tab = tab
						event.boolean_flag = isPaused ? 1 : 0
						event.download = dlPtr
						withUnsafePointer(to: &event) { callback?(context, $0) }
					}
				}
			}
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { cb, ctx in
			DownloadsMockSDK.callback = cb
			DownloadsMockSDK.context = ctx
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = DownloadsMockSDK.nextHandle
			DownloadsMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = DownloadsMockSDK.nextHandle
			DownloadsMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = DownloadsMockSDK.nextHandle
			DownloadsMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.tab_create = { _, _, outTab in
			let handle = DownloadsMockSDK.nextHandle
			DownloadsMockSDK.nextHandle += 1
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.download_cancel = { downloadID in
			DownloadsMockSDK.cancelledIDs.append(downloadID)
			return RI_OK
		}
		api.download_pause = { downloadID in
			DownloadsMockSDK.pausedIDs.append(downloadID)
			return RI_OK
		}
		api.download_resume = { downloadID in
			DownloadsMockSDK.resumedIDs.append(downloadID)
			return RI_OK
		}
		return api
	}
}

enum WorkspaceDownloadsTests {
	static func runAll() {
		testV2ToV3MigrationAndDownloadStoreCRUD()
		testCoordinatorDownloadFlowExemptionsControlsAndDragOut()
		testSidebarViewModelDownloadForwardingFilteringAndStackLimit()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-downloads-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	// MARK: - 1. Schema Migration v2 -> v3 & Store CRUD

	static func testV2ToV3MigrationAndDownloadStoreCRUD() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profileID = UUID()
		let otherProfileID = UUID()
		let spaceID = UUID()
		let itemID = UUID()
		let archiveID = UUID()
		let epoch = Date(timeIntervalSince1970: 1_760_000_000).timeIntervalSinceReferenceDate

		// Seed a v2 SQLite database without the downloads table.
		var rawDB: OpaquePointer?
		precondition(
			sqlite3_open_v2(
				dbURL.path,
				&rawDB,
				SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
				nil
			) == SQLITE_OK && rawDB != nil,
			"must create v2 test SQLite database"
		)
		do {
			defer { sqlite3_close_v2(rawDB) }
			let v2SQL = """
			PRAGMA foreign_keys = ON;
			CREATE TABLE schema_migrations (
				version INTEGER PRIMARY KEY,
				applied_at REAL NOT NULL
			);
			CREATE TABLE workspace_meta (
				key TEXT PRIMARY KEY,
				value TEXT NOT NULL
			);
			CREATE TABLE profiles (
				id TEXT PRIMARY KEY,
				engine_key TEXT NOT NULL UNIQUE,
				name TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				created_at REAL NOT NULL
			);
			CREATE TABLE spaces (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				name TEXT NOT NULL,
				icon_name TEXT NOT NULL,
				theme_json TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				active_item_id TEXT,
				created_at REAL NOT NULL
			);
			CREATE TABLE sidebar_items (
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
				last_active_at REAL,
				saved_scroll_x REAL,
				saved_scroll_y REAL,
				is_sleeping INTEGER NOT NULL DEFAULT 0
			);
			CREATE TABLE archives (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL,
				url TEXT NOT NULL,
				title TEXT NOT NULL,
				reason TEXT NOT NULL,
				original_parent_folder_id TEXT,
				original_sort_order INTEGER,
				archived_at REAL NOT NULL,
				original_section TEXT NOT NULL DEFAULT 'today',
				original_folder_title TEXT
			);
			CREATE TABLE imported_boosts (
				id TEXT PRIMARY KEY,
				profile_id TEXT REFERENCES profiles(id) ON DELETE CASCADE,
				host_pattern TEXT NOT NULL,
				name TEXT NOT NULL,
				css TEXT,
				js TEXT,
				is_enabled INTEGER NOT NULL DEFAULT 1,
				created_at REAL NOT NULL
			);
			INSERT INTO schema_migrations (version, applied_at) VALUES (1, \(epoch));
			INSERT INTO schema_migrations (version, applied_at) VALUES (2, \(epoch));
			INSERT INTO profiles (id, engine_key, name, sort_order, created_at)
			VALUES ('\(profileID.uuidString)', 'default', 'Default', 0, \(epoch));
			INSERT INTO profiles (id, engine_key, name, sort_order, created_at)
			VALUES ('\(otherProfileID.uuidString)', 'work', 'Work', 1, \(epoch));
			INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES ('\(spaceID.uuidString)', '\(profileID.uuidString)', 'Personal', 'sparkles', '{"colors":[],"intensityFactor":0.7,"isVibrant":true,"noiseFactor":0.04,"style":"default"}', 0, '\(itemID.uuidString)', \(epoch));
			INSERT INTO sidebar_items (id, profile_id, space_id, parent_folder_id, section, kind, title, anchor_url, current_url, is_collapsed, is_unread, sort_order, created_at, last_active_at, saved_scroll_x, saved_scroll_y, is_sleeping)
			VALUES ('\(itemID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', NULL, 'pinned', 'tab', 'Docs', 'https://docs.example/', 'https://docs.example/v2', 0, 0, 0, \(epoch), \(epoch), 10.0, 240.0, 1);
			INSERT INTO archives (id, profile_id, space_id, url, title, reason, original_parent_folder_id, original_sort_order, archived_at, original_section, original_folder_title)
			VALUES ('\(archiveID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'https://archived.example/', 'Archived V2', 'closed', NULL, 0, \(epoch), 'today', 'Research');
			INSERT INTO workspace_meta (key, value) VALUES ('active_space_id', '\(spaceID.uuidString)');
			"""
			var errMsg: UnsafeMutablePointer<CChar>?
			let execRC = sqlite3_exec(rawDB, v2SQL, nil, nil, &errMsg)
			if execRC != SQLITE_OK {
				let msg = errMsg.map { String(cString: $0) } ?? "unknown"
				sqlite3_free(errMsg)
				preconditionFailure("Failed to seed v2 database: \(msg)")
			}
		}

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			let migratedSnapshot = try store.loadSnapshot()

			precondition(migratedSnapshot.profiles.count == 2, "v2 -> v3 migration must preserve all profiles")
			precondition(migratedSnapshot.spaces.count == 1 && migratedSnapshot.spaces[0].id == spaceID)
			precondition(migratedSnapshot.activeSpaceID == spaceID)
			precondition(migratedSnapshot.items.count == 1 && migratedSnapshot.items[0].isSleeping)
			precondition(migratedSnapshot.items[0].savedScrollPosition == SavedScrollPosition(x: 10.0, y: 240.0))
			precondition(migratedSnapshot.archives.count == 1 && migratedSnapshot.archives[0].originalFolderTitle == "Research")
			precondition(migratedSnapshot.downloads.isEmpty)

			let baseTime = Date(timeIntervalSince1970: 1_760_000_100)
			let activeRecord = DownloadRecord(
				sdkDownloadID: 11,
				profileID: profileID,
				fileName: "archive.tar.gz",
				targetPath: tempDir.appendingPathComponent("archive.tar.gz").path,
				mimeType: "application/gzip",
				receivedBytes: 512,
				totalBytes: 1024,
				state: .inProgress,
				isPaused: false,
				startedAt: baseTime,
				updatedAt: baseTime.addingTimeInterval(20)
			)
			precondition(activeRecord.progressFraction == 0.5)
			precondition(activeRecord.finderDragURL == nil, "inProgress download must not expose finderDragURL")

			let completedPath = tempDir.appendingPathComponent("report.pdf").path
			FileManager.default.createFile(atPath: completedPath, contents: Data("pdf".utf8))
			var completedRecord = DownloadRecord(
				sdkDownloadID: 12,
				profileID: profileID,
				fileName: "report.pdf",
				targetPath: completedPath,
				mimeType: "application/pdf",
				receivedBytes: 256,
				totalBytes: 512,
				state: .inProgress,
				isPaused: true,
				startedAt: baseTime,
				updatedAt: baseTime.addingTimeInterval(5)
			)
			let failedRecord = DownloadRecord(
				sdkDownloadID: 13,
				profileID: profileID,
				fileName: "broken.zip",
				targetPath: tempDir.appendingPathComponent("broken.zip").path,
				mimeType: "application/zip",
				receivedBytes: 128,
				totalBytes: 0,
				state: .failed,
				isPaused: false,
				startedAt: baseTime,
				updatedAt: baseTime.addingTimeInterval(1)
			)
			precondition(failedRecord.progressFraction == nil, "totalBytes <= 0 must return nil progressFraction")

			let otherProfileRecord = DownloadRecord(
				sdkDownloadID: 99,
				profileID: otherProfileID,
				fileName: "work.dmg",
				targetPath: tempDir.appendingPathComponent("work.dmg").path,
				mimeType: "application/x-apple-diskimage",
				receivedBytes: 200,
				totalBytes: 200,
				state: .completed,
				isPaused: false,
				startedAt: baseTime,
				updatedAt: baseTime.addingTimeInterval(15)
			)

			try store.upsertDownload(activeRecord)
			try store.upsertDownload(completedRecord)
			try store.upsertDownload(failedRecord)
			try store.upsertDownload(otherProfileRecord)

			// Update completedRecord via upsertDownload.
			completedRecord.receivedBytes = 512
			completedRecord.state = .completed
			completedRecord.isPaused = false
			completedRecord.updatedAt = baseTime.addingTimeInterval(30)
			try store.upsertDownload(completedRecord)
			precondition(completedRecord.finderDragURL == URL(fileURLWithPath: completedPath))

			let listed = try store.listDownloads(profileID: profileID, limit: 10)
			precondition(listed.count == 3)
			precondition(listed.map(\.id) == [completedRecord.id, activeRecord.id, failedRecord.id], "listDownloads must order by updated_at DESC")
			precondition(listed[0].state == .completed && listed[0].receivedBytes == 512)

			let limited = try store.listDownloads(profileID: profileID, limit: 2)
			precondition(limited.count == 2)

			try store.deleteDownload(id: failedRecord.id)
			let afterDelete = try store.listDownloads(profileID: profileID)
			precondition(afterDelete.map(\.id) == [completedRecord.id, activeRecord.id])

			try store.clearCompletedDownloads(profileID: profileID)
			let afterClear = try store.listDownloads(profileID: profileID)
			precondition(afterClear.map(\.id) == [activeRecord.id], "clearCompletedDownloads must remove non-inProgress rows and retain inProgress")
			let otherAfterClear = try store.listDownloads(profileID: otherProfileID)
			precondition(otherAfterClear.count == 1, "clearCompletedDownloads must be scoped to profileID")

			store.close()

			// Verify schema_migrations and downloads table/index after reopening.
			let reopened = try WorkspaceStore(databaseURL: dbURL)
			let reloaded = try reopened.loadSnapshot()
			precondition(reloaded.downloads.count == 2)
			reopened.close()

			var verifyDB: OpaquePointer?
			precondition(sqlite3_open_v2(dbURL.path, &verifyDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK && verifyDB != nil)
			defer { sqlite3_close_v2(verifyDB) }
			var stmt: OpaquePointer?
			precondition(sqlite3_prepare_v2(verifyDB, "SELECT MAX(version) FROM schema_migrations;", -1, &stmt, nil) == SQLITE_OK && stmt != nil)
			defer { sqlite3_finalize(stmt) }
			precondition(sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int64(stmt, 0) == 3, "schema_migrations must be upgraded to version 3")
		} catch {
			preconditionFailure("testV2ToV3MigrationAndDownloadStoreCRUD failed: \(error)")
		}
	}

	// MARK: - 2. Coordinator Download Flow, Exemptions, Controls & Drag-Out

	static func testCoordinatorDownloadFlowExemptionsControlsAndDragOut() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
		var virtualNow = baseDate

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let otherProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1, createdAt: baseDate)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0, createdAt: baseDate)
		let downloadTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Downloads Origin",
			currentURL: "https://files.example/release",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		let otherTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Active Tab",
			currentURL: "https://example.com/",
			sortOrder: 1,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		space.activeItemID = downloadTab.id

		DownloadsMockSDK.reset()
		var api = DownloadsMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile, otherProfile],
				spaces: [space],
				items: [downloadTab, otherTab],
				boosts: [],
				setActiveSpaceID: space.id
			)
			try seedStore.setAutoArchiveSchedule(.twelveHours)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					now: { virtualNow }
				)
				defer { coordinator.stop() }

				let viewModel = coordinator.sidebarView.model
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				DownloadsMockSDK.emitProfileReady(profile: profileHandle)

				let downloadTabHandle = coordinator.liveHandle(for: downloadTab.id)!
				// Switch active tab to otherTab so downloadTab is NOT exempt by isActiveTab.
				coordinator.activateItem(otherTab.id)
				precondition(coordinator.activeItem?.id == otherTab.id)

				let targetFileURL = tempDir.appendingPathComponent("installer.pkg")
				let sdkDownloadID: UInt64 = 777

				// 1. Emit .inProgress from downloadTab.
				virtualNow = baseDate.addingTimeInterval(60)
				DownloadsMockSDK.emitDownloadUpdated(
					profile: profileHandle,
					tab: downloadTabHandle,
					downloadID: sdkDownloadID,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: 250,
					totalBytes: 1000,
					targetPath: targetFileURL.path,
					mimeType: "application/octet-stream",
					fileName: "installer.pkg",
					isPaused: false
				)

				precondition(viewModel.snapshot.downloads.count == 1)
				precondition(viewModel.snapshot.stackDownloads.count == 1)
				precondition(viewModel.snapshot.hasActiveDownloads)
				let inProgressRecord = viewModel.snapshot.downloads[0]
				precondition(inProgressRecord.state == .inProgress)
				precondition(inProgressRecord.progressFraction == 0.25)
				precondition(coordinator.tabExemptions[downloadTab.id]?.hasActiveDownload == true)
				precondition(
					SidebarViewModel.finderItemProvider(for: inProgressRecord) == nil,
					"finderItemProvider must return nil while download is inProgress"
				)

				// 2. Verify AutoArchiveEvaluator and coordinator sweep exempt downloadTab while downloading.
				virtualNow = baseDate.addingTimeInterval(13 * 3600)
				let staleCandidates = AutoArchiveEvaluator.staleTodayTabIDs(
					snapshot: coordinator.snapshot,
					schedule: .twelveHours,
					exemptionsByItemID: coordinator.tabExemptions,
					now: virtualNow
				)
				precondition(!staleCandidates.contains(downloadTab.id), "tab with active download must be exempt from auto-archive")
				let archivedDuringDownload = coordinator.runAutoArchiveSweep(now: virtualNow)
				precondition(!archivedDuringDownload.contains { $0.url == downloadTab.currentURL }, "auto-archive sweep must skip tab with active download")

				// 3. Dispatch pause, resume, cancel via SidebarViewModel.
				viewModel.pauseDownload(inProgressRecord.id)
				precondition(DownloadsMockSDK.pausedIDs == [sdkDownloadID])

				DownloadsMockSDK.emitDownloadUpdated(
					profile: profileHandle,
					tab: 0,
					downloadID: sdkDownloadID,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: 250,
					totalBytes: 1000,
					targetPath: targetFileURL.path,
					mimeType: "application/octet-stream",
					fileName: "installer.pkg",
					isPaused: true
				)
				precondition(viewModel.snapshot.downloads[0].isPaused)
				precondition(coordinator.tabExemptions[downloadTab.id]?.hasActiveDownload == true)

				viewModel.resumeDownload(inProgressRecord.id)
				precondition(DownloadsMockSDK.resumedIDs == [sdkDownloadID])

				viewModel.cancelDownload(inProgressRecord.id)
				precondition(DownloadsMockSDK.cancelledIDs == [sdkDownloadID])

				// 4. Transition to .completed while file is still missing on disk.
				virtualNow = baseDate.addingTimeInterval(13 * 3600 + 30)
				DownloadsMockSDK.emitDownloadUpdated(
					profile: profileHandle,
					tab: downloadTabHandle,
					downloadID: sdkDownloadID,
					state: RI_DOWNLOAD_COMPLETED,
					receivedBytes: 1000,
					totalBytes: 1000,
					targetPath: targetFileURL.path,
					mimeType: "application/octet-stream",
					fileName: "installer.pkg",
					isPaused: false
				)

				precondition(coordinator.tabExemptions[downloadTab.id]?.hasActiveDownload != true, "completed download must clear hasActiveDownload")
				precondition(!viewModel.snapshot.hasActiveDownloads)
				let completedMissingFile = viewModel.snapshot.downloads[0]
				precondition(completedMissingFile.state == .completed)
				precondition(
					SidebarViewModel.finderItemProvider(for: completedMissingFile) == nil,
					"finderItemProvider must return nil when target file is missing on disk"
				)

				// Write target file on disk -> finderItemProvider must now return a valid NSItemProvider.
				FileManager.default.createFile(atPath: targetFileURL.path, contents: Data("pkg".utf8))
				let provider = SidebarViewModel.finderItemProvider(for: completedMissingFile)
				precondition(provider != nil, "finderItemProvider must return non-nil NSItemProvider when completed and file exists")

				// Now that download finished, stale downloadTab is no longer exempt and gets auto-archived.
				let archivedAfterCompletion = coordinator.runAutoArchiveSweep(now: virtualNow)
				precondition(archivedAfterCompletion.contains { $0.title == "Downloads Origin" })

				// 5. Dismiss from stack keeps it in Full Downloads view.
				viewModel.dismissStackDownload(completedMissingFile.id)
				precondition(viewModel.snapshot.stackDownloads.isEmpty)
				precondition(viewModel.snapshot.downloads.count == 1)

				// 6. Add another inProgress and a cancelled download, test removeDownload & clearCompletedDownloads.
				virtualNow = virtualNow.addingTimeInterval(10)
				DownloadsMockSDK.emitDownloadUpdated(
					profile: profileHandle,
					tab: 0,
					downloadID: 888,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: 10,
					totalBytes: 100,
					targetPath: tempDir.appendingPathComponent("live.zip").path,
					mimeType: "application/zip",
					fileName: "live.zip"
				)
				virtualNow = virtualNow.addingTimeInterval(10)
				DownloadsMockSDK.emitDownloadUpdated(
					profile: profileHandle,
					tab: 0,
					downloadID: 889,
					state: RI_DOWNLOAD_CANCELLED,
					receivedBytes: 0,
					totalBytes: 50,
					targetPath: tempDir.appendingPathComponent("aborted.zip").path,
					mimeType: "application/zip",
					fileName: "aborted.zip"
				)
				precondition(viewModel.snapshot.downloads.count == 3)

				let abortedID = viewModel.snapshot.downloads.first { $0.fileName == "aborted.zip" }!.id
				viewModel.removeDownload(abortedID)
				precondition(viewModel.snapshot.downloads.count == 2)
				let afterRemove = try store.listDownloads(profileID: profile.id)
				precondition(afterRemove.count == 2)

				viewModel.clearCompletedDownloads()
				precondition(viewModel.snapshot.downloads.map(\.fileName) == ["live.zip"], "clearCompletedDownloads must retain active inProgress download")
				let afterCompletedClear = try store.listDownloads(profileID: profile.id)
				precondition(afterCompletedClear.map(\.fileName) == ["live.zip"])

				let liveID = viewModel.snapshot.downloads[0].id
				viewModel.removeDownload(liveID)
				precondition(DownloadsMockSDK.cancelledIDs.contains(888), "removing an inProgress download must cancel it in SDK")
				precondition(viewModel.snapshot.downloads.isEmpty)
				let afterLiveRemove = try store.listDownloads(profileID: profile.id)
				precondition(afterLiveRemove.isEmpty)
			}
		} catch {
			preconditionFailure("testCoordinatorDownloadFlowExemptionsControlsAndDragOut failed: \(error)")
		}
	}

	// MARK: - 3. ViewModel Forwarding, Filtering & Stack Cap

	static func testSidebarViewModelDownloadForwardingFilteringAndStackLimit() {
		let profileID = UUID()
		let baseTime = Date(timeIntervalSince1970: 1_760_000_000)

		let d1 = DownloadRecord(profileID: profileID, fileName: "design-spec.pdf", mimeType: "application/pdf", state: .completed, updatedAt: baseTime.addingTimeInterval(10))
		let d2 = DownloadRecord(profileID: profileID, fileName: "sdk-archive.tar.gz", mimeType: "application/gzip", state: .completed, updatedAt: baseTime.addingTimeInterval(20))
		let d3 = DownloadRecord(profileID: profileID, fileName: "notes.txt", mimeType: "text/plain", state: .cancelled, updatedAt: baseTime.addingTimeInterval(30))
		let d4 = DownloadRecord(profileID: profileID, fileName: "video.mp4", mimeType: "video/mp4", state: .inProgress, updatedAt: baseTime.addingTimeInterval(5))

		let snapshot = SidebarSnapshot(
			downloads: [d3, d2, d1, d4],
			dismissedStackDownloadIDs: [d2.id]
		)
		// Active inProgress download is prioritized before non-dismissed finished downloads, capped at 3.
		precondition(snapshot.stackDownloads.map(\.id) == [d4.id, d3.id, d1.id])

		precondition(SidebarViewModel.filteredDownloads(snapshot.downloads, matching: "  ").count == 4)
		precondition(SidebarViewModel.filteredDownloads(snapshot.downloads, matching: "PDF").map(\.id) == [d1.id])
		precondition(SidebarViewModel.filteredDownloads(snapshot.downloads, matching: "sdk-archive").map(\.id) == [d2.id])

		let mockDelegate = MockSidebarActionDelegate()
		let viewModel = SidebarViewModel()
		viewModel.delegate = mockDelegate
		viewModel.update(snapshot)

		let sampleID = UUID()
		viewModel.pauseDownload(sampleID)
		viewModel.resumeDownload(sampleID)
		viewModel.cancelDownload(sampleID)
		viewModel.revealDownload(sampleID)
		viewModel.openDownload(sampleID)
		viewModel.removeDownload(sampleID)
		viewModel.dismissStackDownload(sampleID)
		viewModel.clearCompletedDownloads()

		precondition(mockDelegate.pausedDownloadIDs == [sampleID])
		precondition(mockDelegate.resumedDownloadIDs == [sampleID])
		precondition(mockDelegate.cancelledDownloadIDs == [sampleID])
		precondition(mockDelegate.revealedDownloadIDs == [sampleID])
		precondition(mockDelegate.openedDownloadIDs == [sampleID])
		precondition(mockDelegate.removedDownloadIDs == [sampleID])
		precondition(mockDelegate.dismissedStackDownloadIDs == [sampleID])
		precondition(mockDelegate.clearedCompletedDownloadsCount == 1)
	}
}
