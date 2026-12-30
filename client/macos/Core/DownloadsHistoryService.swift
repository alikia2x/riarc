import AppKit
import Foundation

/// Process-scoped service owning Downloads, throttled download persistence,
/// download preference synchronization, Chromium Live History session state,
/// and auto-archive timer scheduling.
final class DownloadsHistoryService {
	static let downloadProgressThrottleInterval: TimeInterval = 0.25

	let engineGateway: EngineGateway
	let store: WorkspaceStore
	let state: WorkspaceSessionState
	let preferences: BrowserPreferences
	let now: () -> Date

	let historyViewModel: SidebarHistoryViewModel
	var selectedHistoryProfileOverrideID: UUID?
	var historyRequestProfilesByID: [UInt64: UUID] = [:]
	var historySyncGeneration: UInt64 = 0
	var lastSyncedHistoryProfileID: UUID?
	var lastSyncedHistoryGeneration: UInt64?
	var lastSyncedHistoryLiveSupported: Bool?
	var lastSyncedDownloadPrefsByProfileID: [UUID: BrowserPreferences.DownloadPrefsSyncSpec] = [:]

	var downloadFlushTimer: Timer?
	var autoArchiveTimer: Timer?

	var onReportStatus: ((ri_status, String) -> Void)?
	var onReportStoreError: ((Error, String) -> Void)?
	var onSyncDownloadExemption: ((UUID) -> Void)?
	var onRefreshDownloadsStream: (() -> Void)?

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	var activeDownloadCount: Int {
		state.streams.downloads.reduce(0) { count, record in
			count + (record.state == .inProgress ? 1 : 0)
		}
	}

	init(
		engineGateway: EngineGateway,
		store: WorkspaceStore,
		state: WorkspaceSessionState,
		preferences: BrowserPreferences,
		now: @escaping () -> Date = Date.init
	) {
		self.engineGateway = engineGateway
		self.store = store
		self.state = state
		self.preferences = preferences
		self.now = now
		self.historyViewModel = SidebarHistoryViewModel(now: now)
	}

	func report(_ status: ri_status, operation: String) {
		if let onReportStatus {
			onReportStatus(status, operation)
		} else if status != RI_OK {
			NSLog("RiArc: %@ failed (%d)", operation, status.rawValue)
		}
	}

	func reportStoreError(_ error: Error, operation: String) {
		if let onReportStoreError {
			onReportStoreError(error, operation)
		} else {
			NSLog("RiArc: %@ failed (%@)", operation, String(describing: error))
		}
	}

	// MARK: - Downloads SDK Actions & Stream Coordination

	func cancelDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else { return }
		let status = api.pointee.download_cancel?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "cancel download")
	}

	func pauseDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else { return }
		let status = api.pointee.download_pause?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "pause download")
	}

	func resumeDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else { return }
		let status = api.pointee.download_resume?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "resume download")
	}

	func revealDownloadInFinder(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      !record.targetPath.isEmpty,
		      FileManager.default.fileExists(atPath: record.targetPath) else { return }
		NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: record.targetPath)])
	}

	func openDownloadedFile(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      let url = record.finderDragURL else { return }
		NSWorkspace.shared.open(url)
	}

	func removeDownload(_ id: UUID) {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let record = state.streams.downloads.first(where: { $0.id == id }) else { return }
		state.streams.pendingThrottledDownloads.removeValue(forKey: id)
		state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: id)
		if record.state == .inProgress {
			if let sdkID = record.sdkDownloadID, state.streams.downloadRecordIDsBySDKID[sdkID] == id {
				state.streams.markSDKDownloadRemoved(sdkID)
				cancelDownload(id)
				state.streams.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
		}
		let associatedTabID = state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: id)
		state.streams.downloadProfileIDsByRecordID.removeValue(forKey: id)
		state.streams.dismissedStackDownloadIDs.remove(id)
		do {
			try store.deleteDownload(id: id)
			let refreshed = try store.loadSnapshotDownloads(
				profileID: record.profileID,
				limit: WorkspaceStore.snapshotDownloadLimitPerProfile
			)
			state.streams.replaceDownloads(forProfile: record.profileID, records: refreshed)
			if let associatedTabID {
				onSyncDownloadExemption?(associatedTabID)
			}
			onRefreshDownloadsStream?()
		} catch {
			reportStoreError(error, operation: "remove download")
		}
	}

	func clearCompletedDownloads(forProfileID profileID: UUID?) {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let profileID = profileID ?? state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let survivingActiveIDs = Set(
			state.streams.downloads
				.filter { $0.profileID == profileID && $0.state == .inProgress }
				.map(\.id)
		)
		var clearedIDs = Set(
			state.streams.downloads
				.filter { $0.profileID == profileID && $0.state != .inProgress }
				.map(\.id)
		)
		for (recordID, trackedProfileID) in state.streams.downloadProfileIDsByRecordID
			where trackedProfileID == profileID && !survivingActiveIDs.contains(recordID) {
			clearedIDs.insert(recordID)
		}
		do {
			try store.clearCompletedDownloads(profileID: profileID)
			state.streams.downloads.removeAll {
				$0.profileID == profileID && !survivingActiveIDs.contains($0.id)
			}
			state.streams.dismissedStackDownloadIDs.subtract(clearedIDs)
			for recordID in clearedIDs {
				state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
				state.streams.downloadProfileIDsByRecordID.removeValue(forKey: recordID)
			}
			for (sdkID, recordID) in state.streams.downloadRecordIDsBySDKID where clearedIDs.contains(recordID) {
				state.streams.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
			onRefreshDownloadsStream?()
		} catch {
			reportStoreError(error, operation: "clear completed downloads")
		}
	}

	func dismissDownloadFromStack(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state != .inProgress else { return }
		state.streams.downloadProfileIDsByRecordID[id] = record.profileID
		state.streams.dismissedStackDownloadIDs.insert(id)
		onRefreshDownloadsStream?()
	}

	func handleDownloadUpdated(_ event: EngineEvent) {
		guard let dl = event.download else { return }
		let targetPath = dl.targetPath
		let mimeType = dl.mimeType
		let rawFileName = dl.fileName
		let rawSourceURL = event.url ?? ""
		let mappedState: DownloadState
		switch dl.state {
		case RI_DOWNLOAD_IN_PROGRESS: mappedState = .inProgress
		case RI_DOWNLOAD_COMPLETED: mappedState = .completed
		case RI_DOWNLOAD_CANCELLED: mappedState = .cancelled
		default: mappedState = .failed
		}
		if state.streams.removedSDKDownloadIDs.contains(dl.downloadID) {
			if mappedState != .inProgress {
				state.streams.finishRemovedSDKDownload(dl.downloadID)
			}
			return
		}
		let isPaused = (event.booleanFlag != 0)
		let tabItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) ?? tabItem?.profileID else {
			return
		}

		let timestamp = now()
		let existingID = state.streams.downloadRecordIDsBySDKID[dl.downloadID]
		let existingRecord = existingID.flatMap { id in
			state.streams.pendingThrottledDownloads[id]?.record
				?? state.streams.downloads.first(where: { $0.id == id })
		}
		let fallbackName = (targetPath as NSString).lastPathComponent
		let resolvedFileName: String
		if !rawFileName.isEmpty {
			resolvedFileName = rawFileName
		} else if !fallbackName.isEmpty {
			resolvedFileName = fallbackName
		} else if let existingName = existingRecord?.fileName, !existingName.isEmpty {
			resolvedFileName = existingName
		} else {
			resolvedFileName = "Download"
		}
		let resolvedSourceURL = !rawSourceURL.isEmpty ? rawSourceURL : (existingRecord?.sourceURL ?? "")

		let record = DownloadRecord(
			id: existingID ?? UUID(),
			sdkDownloadID: dl.downloadID,
			profileID: profileID,
			fileName: resolvedFileName,
			targetPath: targetPath,
			mimeType: mimeType,
			sourceURL: resolvedSourceURL,
			receivedBytes: max(0, dl.receivedBytes),
			totalBytes: dl.totalBytes,
			state: mappedState,
			isPaused: isPaused,
			startedAt: existingRecord?.startedAt ?? timestamp,
			updatedAt: timestamp
		)

		state.streams.downloadRecordIDsBySDKID[dl.downloadID] = record.id
		state.streams.downloadProfileIDsByRecordID[record.id] = profileID

		let associatedTabID: UUID?
		if mappedState == .inProgress {
			if let tabItem { state.streams.downloadTabItemIDsByRecordID[record.id] = tabItem.id }
			state.streams.dismissedStackDownloadIDs.remove(record.id)
			associatedTabID = tabItem?.id ?? state.streams.downloadTabItemIDsByRecordID[record.id]
		} else {
			let storedTabID = state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: record.id)
			associatedTabID = tabItem?.id ?? storedTabID
		}

		let isStateOrMetadataTransition: Bool = {
			guard let existingRecord else { return true }
			if mappedState != .inProgress { return true }
			if existingRecord.state != mappedState || existingRecord.isPaused != isPaused { return true }
			if existingRecord.targetPath != targetPath
				|| existingRecord.fileName != resolvedFileName
				|| existingRecord.sourceURL != resolvedSourceURL { return true }
			return existingRecord.totalBytes <= 0 && dl.totalBytes > 0
		}()

		let lastFlush = state.streams.lastDownloadFlushAtByRecordID[record.id]
		let elapsedSinceFlush = lastFlush.map { timestamp.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
		let shouldFlushNow = isStateOrMetadataTransition || elapsedSinceFlush >= Self.downloadProgressThrottleInterval

		guard shouldFlushNow else {
			state.streams.pendingThrottledDownloads[record.id] = WorkspaceStreamsState.PendingThrottledDownload(
				record: record,
				associatedTabID: associatedTabID
			)
			scheduleDownloadFlushTimerIfNeeded()
			return
		}

		state.streams.pendingThrottledDownloads.removeValue(forKey: record.id)
		if mappedState == .inProgress {
			state.streams.lastDownloadFlushAtByRecordID[record.id] = timestamp
		} else {
			state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: record.id)
		}
		if state.streams.pendingThrottledDownloads.isEmpty {
			downloadFlushTimer?.invalidate()
			downloadFlushTimer = nil
		}

		do {
			try store.upsertDownload(record)
		} catch {
			reportStoreError(error, operation: "upsert download")
			return
		}

		state.streams.applyIncrementalDownloadUpdate(record)
		if let associatedTabID {
			onSyncDownloadExemption?(associatedTabID)
		}
		onRefreshDownloadsStream?()
	}

	private func scheduleDownloadFlushTimerIfNeeded() {
		guard downloadFlushTimer?.isValid != true else { return }
		let timer = Timer.scheduledTimer(
			withTimeInterval: Self.downloadProgressThrottleInterval,
			repeats: false
		) { [weak self] _ in
			self?.flushPendingDownloadUpdates(performRefresh: true)
		}
		timer.tolerance = 0.05
		downloadFlushTimer = timer
	}

	func flushPendingDownloadUpdates(performRefresh: Bool = true) {
		downloadFlushTimer?.invalidate()
		downloadFlushTimer = nil
		guard !state.streams.pendingThrottledDownloads.isEmpty else { return }
		let pending = state.streams.pendingThrottledDownloads
		state.streams.pendingThrottledDownloads.removeAll()

		var flushedAny = false
		let flushTimestamp = now()
		for (recordID, entry) in pending.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
			do {
				try store.upsertDownload(entry.record)
				flushedAny = true
				if entry.record.state == .inProgress {
					state.streams.lastDownloadFlushAtByRecordID[recordID] = flushTimestamp
				} else {
					state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: recordID)
				}
				state.streams.applyIncrementalDownloadUpdate(entry.record)
				if let tabID = entry.associatedTabID {
					onSyncDownloadExemption?(tabID)
				}
			} catch {
				reportStoreError(error, operation: "flush throttled download")
			}
		}
		if performRefresh && flushedAny {
			onRefreshDownloadsStream?()
		}
	}

	func syncDownloadPrefsToProfile(profileID: UUID, profileHandle: ri_handle, isStopped: Bool) {
		guard !isStopped, profileHandle != 0, sdkBridge.hasDownloadPrefsAPI else { return }
		let spec = preferences.downloadPrefsSyncSpec(forProfileID: profileID)
		guard lastSyncedDownloadPrefsByProfileID[profileID] != spec else { return }
		let status = sdkBridge.setDownloadPrefs(
			forProfile: profileHandle,
			downloadDir: spec.directory,
			promptForDownload: spec.promptForDownload ? 1 : 0
		)
		if status == RI_OK { lastSyncedDownloadPrefsByProfileID[profileID] = spec }
	}

	func syncDownloadPrefsToAllLoadedProfiles(isStopped: Bool) {
		guard !isStopped, sdkBridge.hasDownloadPrefsAPI else { return }
		for profile in state.snapshot.profiles {
			guard state.isProfileReady(profile.id),
			      let handle = state.profileRuntime.handle(forProfileID: profile.id) else { continue }
			syncDownloadPrefsToProfile(profileID: profile.id, profileHandle: handle, isStopped: isStopped)
		}
	}

	func startAutoArchiveTimer(interval: TimeInterval = 60.0, tolerance: TimeInterval = 10.0, handler: @escaping () -> Void) {
		autoArchiveTimer?.invalidate()
		let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in handler() }
		timer.tolerance = tolerance
		autoArchiveTimer = timer
	}

	func shutdown(flushPendingDownloads: Bool = true) {
		autoArchiveTimer?.invalidate()
		autoArchiveTimer = nil
		downloadFlushTimer?.invalidate()
		downloadFlushTimer = nil
		if flushPendingDownloads && !state.streams.pendingThrottledDownloads.isEmpty {
			flushPendingDownloadUpdates(performRefresh: false)
		}
		historyViewModel.onVisibilityChanged = nil
		historyViewModel.onSelectProfile = nil
		historyViewModel.dataSource = nil
		historyViewModel.resetForShutdown()
		selectedHistoryProfileOverrideID = nil
		historyRequestProfilesByID.removeAll()
		lastSyncedDownloadPrefsByProfileID.removeAll()
	}
}
