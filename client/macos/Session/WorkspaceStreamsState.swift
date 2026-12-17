import Foundation

/// High-churn runtime streams (Downloads and Archives) decoupled from
/// structural `WorkspaceSnapshot` so download progress ticks and archive
/// churn never invalidate sidebar structural indexes or tree caches.
final class WorkspaceStreamsState {
	struct PendingThrottledDownload {
		let record: DownloadRecord
		let associatedTabID: UUID?
	}

	private static let maxTrackedIDs = 256

	var archives: [ArchiveRecord] = [] {
		didSet { archivesGeneration &+= 1 }
	}
	var downloads: [DownloadRecord] = [] {
		didSet { downloadsGeneration &+= 1 }
	}

	private(set) var archivesGeneration: UInt64 = 1
	private(set) var downloadsGeneration: UInt64 = 1

	var downloadRecordIDsBySDKID: [UInt64: UUID] = [:]
	var downloadTabItemIDsByRecordID: [UUID: UUID] = [:]
	var downloadProfileIDsByRecordID: [UUID: UUID] = [:]
	var dismissedStackDownloadIDs: Set<UUID> = []
	var pendingThrottledDownloads: [UUID: PendingThrottledDownload] = [:]
	var lastDownloadFlushAtByRecordID: [UUID: Date] = [:]
	private var removedSDKDownloadTracker = BoundedFIFOIdentifierSet<UInt64>(capacity: maxTrackedIDs)

	var removedSDKDownloadIDs: Set<UInt64> {
		removedSDKDownloadTracker.values
	}

	func markSDKDownloadRemoved(_ sdkDownloadID: UInt64) {
		removedSDKDownloadTracker.insert(sdkDownloadID)
	}

	@discardableResult
	func finishRemovedSDKDownload(_ sdkDownloadID: UInt64) -> Bool {
		removedSDKDownloadTracker.remove(sdkDownloadID)
	}

	func downloads(forProfile profileID: UUID) -> [DownloadRecord] {
		DownloadRecord.boundedForSnapshot(
			downloads.filter { $0.profileID == profileID },
			limit: WorkspaceStore.snapshotDownloadLimitPerProfile
		)
	}

	func archives(forProfile profileID: UUID) -> [ArchiveRecord] {
		Array(
			archives
				.filter { $0.profileID == profileID }
				.prefix(WorkspaceStore.snapshotArchiveLimitPerProfile)
		)
	}

	func replaceDownloads(forProfile profileID: UUID, records: [DownloadRecord]) {
		var updated = downloads.filter { $0.profileID != profileID }
		updated.append(contentsOf: records)
		downloads = updated
	}

	func applyIncrementalDownloadUpdate(_ record: DownloadRecord) {
		var profileDownloads = downloads.filter {
			$0.profileID == record.profileID && $0.id != record.id
		}
		profileDownloads.append(record)
		let bounded = DownloadRecord.boundedForSnapshot(
			profileDownloads,
			limit: WorkspaceStore.snapshotDownloadLimitPerProfile
		)
		replaceDownloads(forProfile: record.profileID, records: bounded)
	}

	func pruneForValidProfiles(_ validProfileIDs: Set<UUID>) {
		if archives.contains(where: { !validProfileIDs.contains($0.profileID) }) {
			archives = archives.filter { validProfileIDs.contains($0.profileID) }
		}
		if downloads.contains(where: { !validProfileIDs.contains($0.profileID) }) {
			downloads = downloads.filter { validProfileIDs.contains($0.profileID) }
		}
	}

	func clearDownloadTabAssociations<S: Sequence>(forItemIDs itemIDs: S) where S.Element == UUID {
		let itemIDSet = Set(itemIDs)
		guard !itemIDSet.isEmpty else { return }
		for (recordID, tabID) in downloadTabItemIDsByRecordID where itemIDSet.contains(tabID) {
			downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
		}
	}

	func hasActiveDownload(forTabItemID itemID: UUID) -> Bool {
		let inProgressIDs = Set(downloads.filter { $0.state == .inProgress }.map(\.id))
		return downloadTabItemIDsByRecordID.contains { recordID, tabID in
			tabID == itemID && inProgressIDs.contains(recordID)
		}
	}

	func removeProfile(_ profileID: UUID) {
		var profileDownloadIDs = Set(downloads.filter { $0.profileID == profileID }.map(\.id))
		for (recordID, trackedProfileID) in downloadProfileIDsByRecordID where trackedProfileID == profileID {
			profileDownloadIDs.insert(recordID)
		}
		for (recordID, pending) in pendingThrottledDownloads where pending.record.profileID == profileID {
			profileDownloadIDs.insert(recordID)
		}
		for recordID in profileDownloadIDs {
			pendingThrottledDownloads.removeValue(forKey: recordID)
			lastDownloadFlushAtByRecordID.removeValue(forKey: recordID)
			downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
			downloadProfileIDsByRecordID.removeValue(forKey: recordID)
			dismissedStackDownloadIDs.remove(recordID)
		}
		for (sdkID, recordID) in downloadRecordIDsBySDKID where profileDownloadIDs.contains(recordID) {
			downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
		}
		downloads = downloads.filter { $0.profileID != profileID }
		archives = archives.filter { $0.profileID != profileID }
	}

	func removeAll() {
		archives.removeAll()
		downloads.removeAll()
		downloadRecordIDsBySDKID.removeAll()
		downloadTabItemIDsByRecordID.removeAll()
		downloadProfileIDsByRecordID.removeAll()
		dismissedStackDownloadIDs.removeAll()
		pendingThrottledDownloads.removeAll()
		lastDownloadFlushAtByRecordID.removeAll()
		removedSDKDownloadTracker.removeAll()
	}
}
