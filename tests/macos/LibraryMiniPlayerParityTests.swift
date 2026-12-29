import AppKit
import Foundation

enum LibraryMiniPlayerParityTests {
	private static func makeCandidate(
		itemID: UUID,
		handle: EngineTabHandle,
		profileID: UUID,
		title: String,
		url: String = "https://music.example/track",
		isAudible: Bool,
		isMuted: Bool = false,
		isPiP: Bool = false,
		lastActiveAt: Date? = nil
	) -> SidebarMiniPlayerCandidate {
		SidebarMiniPlayerCandidate(
			itemID: itemID,
			handle: handle,
			profileID: profileID,
			spaceID: nil,
			spaceName: nil,
			title: title,
			urlString: url,
			favicon: nil,
			isAudible: isAudible,
			isMuted: isMuted,
			isPictureInPicture: isPiP,
			lastActiveAt: lastActiveAt
		)
	}

	static func runAll() {
		testActiveTabAndSplitPeersExcludedWhilePreservingRecency()
		testDismissalPersistsUntilRestartHandleChangeOrControl()
		testProfileAndPiPIsolationWithActiveTabExclusion()
		testRetainedPausedTabFollowsActiveTabRule()
		testDocumentsDirectoryIncludedInLocalMediaScan()
		testMissingCompletedDownloadReportsMissingFileState()
	}

	private static func testActiveTabAndSplitPeersExcludedWhilePreservingRecency() {
		let tracker = SidebarMiniPlayerTracker()
		let profileID = UUID()
		let tabA = UUID()
		let tabB = UUID()
		let silentTab = UUID()

		// Tab A becomes audible while active -> must stay hidden.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: tabA,
			candidates: [
				makeCandidate(itemID: tabA, handle: 1, profileID: profileID, title: "Track A", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 2, profileID: profileID, title: "Docs", isAudible: false)
			]
		)
		precondition(tracker.currentItem == nil, "Active audible tab must not display Mini Player")

		// Switching to a silent tab immediately reveals Track A.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: tabA, handle: 1, profileID: profileID, title: "Track A", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 2, profileID: profileID, title: "Docs", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == tabA, "Leaving audible tab must reveal Mini Player")

		// Both Tab A and Tab B audible; Tab B becomes audible in background -> Tab B wins while silent tab active.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: tabA, handle: 1, profileID: profileID, title: "Track A", isAudible: true),
				makeCandidate(itemID: tabB, handle: 3, profileID: profileID, title: "Track B", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 2, profileID: profileID, title: "Docs", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == tabB, "Most recently audible background tab must win")

		// Focusing Tab B hides Tab B and falls back to background Tab A.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: tabB,
			candidates: [
				makeCandidate(itemID: tabA, handle: 1, profileID: profileID, title: "Track A", isAudible: true),
				makeCandidate(itemID: tabB, handle: 3, profileID: profileID, title: "Track B", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 2, profileID: profileID, title: "Docs", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == tabA, "Focusing active audible tab must fall back to other background audible tab")

		// When both A and B are visible together in Split View, neither appears in Mini Player.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: tabA,
			activeSplitItemIDs: [tabA, tabB],
			candidates: [
				makeCandidate(itemID: tabA, handle: 1, profileID: profileID, title: "Track A", isAudible: true),
				makeCandidate(itemID: tabB, handle: 3, profileID: profileID, title: "Track B", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 2, profileID: profileID, title: "Docs", isAudible: false)
			]
		)
		precondition(tracker.currentItem == nil, "Visible split-pane audible peers must both be excluded")
	}

	private static func testDismissalPersistsUntilRestartHandleChangeOrControl() {
		let tracker = SidebarMiniPlayerTracker()
		let profileID = UUID()
		let mediaTab = UUID()
		let silentTab = UUID()

		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 10, profileID: profileID, title: "Podcast", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 11, profileID: profileID, title: "Notes", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == mediaTab)

		// Closing Mini Player dismisses the entry without requiring tab closure.
		tracker.recordDismissed(mediaTab, handle: 10)
		precondition(tracker.currentItem == nil)

		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 10, profileID: profileID, title: "Podcast", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 11, profileID: profileID, title: "Notes", isAudible: false)
			]
		)
		precondition(tracker.currentItem == nil, "Dismissed Mini Player must stay hidden while same playback continues")

		// Stopping audio then starting playback again lifts the dismissal.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 10, profileID: profileID, title: "Podcast", isAudible: false),
				makeCandidate(itemID: silentTab, handle: 11, profileID: profileID, title: "Notes", isAudible: false)
			]
		)
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 10, profileID: profileID, title: "Podcast", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 11, profileID: profileID, title: "Notes", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == mediaTab, "Fresh playback start must lift prior dismissal")

		// Dismiss again, then replace the tab handle (reload/recreate) -> lifts dismissal.
		tracker.recordDismissed(mediaTab, handle: 10)
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 20, profileID: profileID, title: "Podcast", isAudible: true),
				makeCandidate(itemID: silentTab, handle: 11, profileID: profileID, title: "Notes", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == mediaTab, "Recreating a tab handle must clear stale dismissal")
	}

	private static func testProfileAndPiPIsolationWithActiveTabExclusion() {
		let tracker = SidebarMiniPlayerTracker()
		let profileA = UUID()
		let profileB = UUID()
		let mediaTab = UUID()
		let silentTab = UUID()

		tracker.reconcile(
			activeProfileID: profileA,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 31, profileID: profileA, title: "Video", isAudible: true)
			]
		)
		precondition(tracker.currentItem?.itemID == mediaTab)

		// Switching profile hides profile A's Mini Player.
		tracker.reconcile(
			activeProfileID: profileB,
			activeItemID: nil,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 31, profileID: profileA, title: "Video", isAudible: true)
			]
		)
		precondition(tracker.currentItem == nil)

		// Entering PiP hides Mini Player even while viewing another tab in the same profile.
		tracker.reconcile(
			activeProfileID: profileA,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 31, profileID: profileA, title: "Video", isAudible: true, isPiP: true)
			]
		)
		precondition(tracker.currentItem == nil)
	}

	private static func testRetainedPausedTabFollowsActiveTabRule() {
		let tracker = SidebarMiniPlayerTracker()
		let profileID = UUID()
		let mediaTab = UUID()
		let silentTab = UUID()

		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 40, profileID: profileID, title: "Song", isAudible: true)
			]
		)
		tracker.recordPlayPauseIntent(
			itemID: mediaTab,
			handle: 40,
			profileID: profileID,
			urlString: "https://music.example/track",
			currentlyPlaying: true
		)
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: silentTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 40, profileID: profileID, title: "Song", isAudible: false)
			]
		)
		precondition(tracker.currentItem?.itemID == mediaTab && tracker.currentItem?.isPlaying == false)

		// Returning to the paused media tab hides the Mini Player.
		tracker.reconcile(
			activeProfileID: profileID,
			activeItemID: mediaTab,
			candidates: [
				makeCandidate(itemID: mediaTab, handle: 40, profileID: profileID, title: "Song", isAudible: false)
			]
		)
		precondition(tracker.currentItem == nil, "Returning to retained paused tab must hide Mini Player")
	}

	private static func testDocumentsDirectoryIncludedInLocalMediaScan() {
		let fm = FileManager.default
		let tempRoot = fm.temporaryDirectory.appendingPathComponent("riarc-media-parity-\(UUID().uuidString)")
		let desktop = tempRoot.appendingPathComponent("Desktop")
		let documents = tempRoot.appendingPathComponent("Documents")
		let downloads = tempRoot.appendingPathComponent("Downloads")
		defer { try? fm.removeItem(at: tempRoot) }

		do {
			try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
			try fm.createDirectory(at: documents, withIntermediateDirectories: true)
			try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
			let now = Date()
			let docImage = documents.appendingPathComponent("diagram.png")
			let deskShot = desktop.appendingPathComponent("Screenshot 2026-12-29.png")
			let dlVideo = downloads.appendingPathComponent("clip.mp4")
			let ignoredText = documents.appendingPathComponent("notes.txt")
			try Data([0x89, 0x50]).write(to: docImage)
			try Data([0x89, 0x50]).write(to: deskShot)
			try Data([0x00, 0x00]).write(to: dlVideo)
			try Data("hello".utf8).write(to: ignoredText)
			try fm.setAttributes([.modificationDate: now], ofItemAtPath: docImage.path)
			try fm.setAttributes([.modificationDate: now.addingTimeInterval(-10)], ofItemAtPath: deskShot.path)
			try fm.setAttributes([.modificationDate: now.addingTimeInterval(-20)], ofItemAtPath: dlVideo.path)

			let items = LocalMediaScanner.scanDirectories([desktop, documents, downloads], fileManager: fm)
			precondition(items.map(\.fileName) == ["diagram.png", "Screenshot 2026-12-29.png", "clip.mp4"],
			             "Media scan must include Documents alongside Desktop/Downloads sorted newest-first")
			precondition(LocalMediaScanner.defaultDocumentsDirectory(fileManager: fm) != nil)
		} catch {
			preconditionFailure("Temporary media scan fixture failed: \(error)")
		}
	}

	private static func testMissingCompletedDownloadReportsMissingFileState() {
		let missing = DownloadRecord(
			id: UUID(),
			profileID: UUID(),
			fileName: "archive.zip",
			targetPath: "/tmp/riarc-missing-\(UUID().uuidString).zip",
			mimeType: "application/zip",
			sourceURL: "https://example.com/archive.zip",
			receivedBytes: 1024,
			totalBytes: 1024,
			state: .completed,
			isPaused: false,
			startedAt: Date(),
			updatedAt: Date()
		)
		let existingSubtitle = DownloadFormatting.librarySubtitle(for: missing, fileExists: true)
		let missingSubtitle = DownloadFormatting.librarySubtitle(for: missing, fileExists: false)
		precondition(existingSubtitle != missingSubtitle,
		             "Missing completed downloads must report a distinct missing-file subtitle")
	}
}
