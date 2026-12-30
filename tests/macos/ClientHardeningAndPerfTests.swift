import AppKit
import Foundation

enum ClientHardeningAndPerfTests {
	static func runAll() {
		testProfileDeleteCallsProfileDeleteDataAfterClose()
		testStartupErrorHandlingPresentsAlertAndRequestsQuit()
		testLoadProgressSkipsFullSnapshotRebuildAndSecurityInfoQueries()
		testDownloadUpdateThrottlingCoalescingAndImmediateTerminalFlush()
		testCaptureStagingBoundedRetentionShutdownCleanupAndDeinitTeardown()
	}

	private static let testCapabilities: UInt64 =
		UInt64(RI_CAP_NATIVE_VIEW)
		| UInt64(RI_CAP_PERSISTENT_PROFILES)
		| UInt64(RI_CAP_DOWNLOADS)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_SECURITY_INFO)

	private static var observedDeleteDataKeys: [String] = []

	private static func emitDownloadUpdated(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		downloadID: UInt64,
		state: ri_download_state,
		receivedBytes: Int64,
		totalBytes: Int64,
		targetPath: String,
		fileName: String,
		isPaused: Bool = false
	) {
		targetPath.withCString { cPath in
			fileName.withCString { cName in
				"application/octet-stream".withCString { cMime in
					var data = ri_download_data()
					data.download_id = downloadID
					data.state = state
					data.received_bytes = receivedBytes
					data.total_bytes = totalBytes
					data.target_path = cPath
					data.mime_type = cMime
					data.file_name = cName
					withUnsafePointer(to: &data) { dlPtr in
						host.emitEvent { event in
							event.type = RI_DOWNLOAD_UPDATED
							event.profile = profile
							event.tab = tab
							event.boolean_flag = isPaused ? 1 : 0
							event.download = dlPtr
						}
					}
				}
			}
		}
	}

	// MARK: - 1. Profile Disk Cleanup

	private static func testProfileDeleteCallsProfileDeleteDataAfterClose() {
		let host = TestSDKHost(capabilities: testCapabilities)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		observedDeleteDataKeys.removeAll()
		defer { observedDeleteDataKeys.removeAll() }

		host.withAPI(customize: { api in
			api.profile_delete_data = { keyPtr in
				guard let keyPtr, let active = TestSDKHost.current else { return RI_INVALID_ARGUMENT }
				let key = String(cString: keyPtr)
				if let opened = active.openedProfiles.first(where: { $0.key == key }) {
					precondition(
						active.closedProfiles.contains(opened.handle),
						"profile_close must happen before profile_delete_data"
					)
				}
				ClientHardeningAndPerfTests.observedDeleteDataKeys.append(key)
				return RI_OK
			}
		}) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let workProfile = try! coordinator.createProfile(name: "Work Temp", engineKey: "work-temp")
			coordinator.openProfileIfNeeded(workProfile.id)
			let workHandle = coordinator.profileHandle(for: workProfile.id)!
			host.emitProfileReady(workHandle)

			observedDeleteDataKeys.removeAll()

			try! coordinator.deleteProfile(workProfile.id)
			precondition(observedDeleteDataKeys == ["work-temp"],
			             "deleteProfile must call profile_delete_data with the deleted profile's engineKey")
			precondition(host.closedProfiles.contains(workHandle),
			             "deleteProfile must close profile handle before deleting data")

			// Deleting an unknown profile must throw and must not invoke profile_delete_data.
			observedDeleteDataKeys.removeAll()
			var threw = false
			do {
				try coordinator.deleteProfile(UUID())
			} catch {
				threw = true
			}
			precondition(threw && observedDeleteDataKeys.isEmpty)
		}
	}

	// MARK: - 2. Startup Error Handling

	private static func testStartupErrorHandlingPresentsAlertAndRequestsQuit() {
		let host = TestSDKHost(capabilities: testCapabilities)
		host.withAPI { ptr in
			// 1. Success path: no alert, no quit.
			var alerts: [(title: String, message: String)] = []
			let okResult = RiArcStartup.handleEngineReady(
				api: ptr,
				startClient: { _ in 0 },
				presentFailureAlert: { alerts.append(($0, $1)) }
			)
			precondition(okResult == 0 && alerts.isEmpty && host.quitRequestCount == 0)

			// 2. Non-zero failure path: shows alert and requests clean engine quit.
			let failResult = RiArcStartup.handleEngineReady(
				api: ptr,
				startClient: { _ in
					RiArcStartup.lastFailureDetail = "Database permission denied."
					return 1
				},
				presentFailureAlert: { alerts.append(($0, $1)) }
			)
			precondition(failResult == 1)
			precondition(alerts.count == 1 && alerts[0].title == "RiArc Could Not Start")
			precondition(alerts[0].message == "Database permission denied.")
			precondition(host.quitRequestCount == 1,
			             "Non-zero startup failure must call request_quit after alert dismissal")

			// 3. Incompatible API version rejected by real riarcClientStart populates detail & requests quit.
			let badHost = TestSDKHost(capabilities: testCapabilities)
			alerts.removeAll()
			badHost.withAPI(customize: { $0.api_version = 999 }) { badPtr in
				let badResult = RiArcStartup.handleEngineReady(
					api: badPtr,
					startClient: riarcClientStart,
					presentFailureAlert: { alerts.append(($0, $1)) }
				)
				precondition(badResult != 0)
				precondition(alerts.count == 1 && alerts[0].message.contains("isn't compatible"))
				precondition(badHost.quitRequestCount == 1)
			}
		}
	}

	// MARK: - 3. Load Progress Fast Path

	private static func testLoadProgressSkipsFullSnapshotRebuildAndSecurityInfoQueries() {
		let host = TestSDKHost(capabilities: testCapabilities)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			coordinator.activateItem(tabB.id)
			let handleB = coordinator.liveHandle(for: tabB.id)!
			coordinator.activateItem(tabA.id)
			host.securityInfoByTab[handleA] = SDKSecurityInfo(state: .secure)
			host.securityInfoByTab[handleB] = SDKSecurityInfo(state: .secure)

			host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: handleA, url: "https://a.example/")
			let baselineUpdates = coordinator.sidebarView.model.snapshotUpdateCount
			let baselineSecurityQueries = host.securityInfoQueries.count

			for step in 1...25 {
				let progress = Double(step) * 0.038
				host.emitEvent { event in
					event.type = RI_LOAD_PROGRESS_CHANGED
					event.profile = profileHandle
					event.tab = handleA
					event.progress = progress
				}
			}
			for step in 1...10 {
				let progress = Double(step) * 0.08
				host.emitEvent { event in
					event.type = RI_LOAD_PROGRESS_CHANGED
					event.profile = profileHandle
					event.tab = handleB
					event.progress = progress
				}
			}

			precondition(coordinator.sidebarView.model.snapshotUpdateCount == baselineUpdates,
			             "High-frequency RI_LOAD_PROGRESS_CHANGED must not trigger full SidebarSnapshot rebuilds")
			precondition(host.securityInfoQueries.count == baselineSecurityQueries,
			             "High-frequency RI_LOAD_PROGRESS_CHANGED must not query tab_get_security_info")
			precondition(abs(coordinator.sidebarView.model.snapshot.loadProgress - 0.95) < 0.001)
			precondition(abs(coordinator.layout.bezelProgressFraction - 0.95) < 0.001)
			precondition(abs((coordinator.runtimeState(for: tabB.id)?.loadProgress ?? 0) - 0.80) < 0.001)
		}
	}

	// MARK: - 4. Download Update Throttling, Coalescing & Terminal Flush

	private static func testDownloadUpdateThrottlingCoalescingAndImmediateTerminalFlush() {
		let host = TestSDKHost(capabilities: testCapabilities)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snapshot = try! store.loadSnapshot()
		let profile = snapshot.profiles[0]
		let space = snapshot.spaces[0]
		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "DL", currentURL: "https://dl.example/", sortOrder: 0)
		try! store.insertItem(tabA)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
		var virtualNow = baseDate

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)
			let handleA = coordinator.liveHandle(for: tabA.id)!

			// Initial download event flushes immediately to SQLite & sidebar.
			emitDownloadUpdated(
				on: host,
				profile: profileHandle,
				tab: handleA,
				downloadID: 9001,
				state: RI_DOWNLOAD_IN_PROGRESS,
				receivedBytes: 100,
				totalBytes: 10_000,
				targetPath: "/tmp/archive.zip",
				fileName: "archive.zip"
			)
			let updatesAfterStart = coordinator.sidebarView.model.snapshotUpdateCount
			let dbAfterStart = try! store.loadSnapshotDownloads(profileID: profile.id, limit: 10)
			precondition(dbAfterStart.count == 1 && dbAfterStart[0].receivedBytes == 100)

			// 20 rapid in-progress byte updates within 0.20s (< 0.25s throttle window) must be coalesced.
			for tick in 1...20 {
				virtualNow = baseDate.addingTimeInterval(Double(tick) * 0.01)
				emitDownloadUpdated(
					on: host,
					profile: profileHandle,
					tab: handleA,
					downloadID: 9001,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: Int64(100 + tick * 100),
					totalBytes: 10_000,
					targetPath: "/tmp/archive.zip",
					fileName: "archive.zip"
				)
			}
			precondition(coordinator.sidebarView.model.snapshotUpdateCount == updatesAfterStart,
			             "Rapid in-progress download ticks must be throttled without refreshing sidebar")
			precondition(!coordinator.state.streams.pendingThrottledDownloads.isEmpty)
			let dbDuringThrottle = try! store.loadSnapshotDownloads(profileID: profile.id, limit: 10)
			precondition(dbDuringThrottle[0].receivedBytes == 100,
			             "Throttled in-progress ticks must not hammer SQLite before throttle interval elapses")

			// Flushing coalesces all 20 ticks into a single SQLite upsert & decoupled stream update.
			let structGenBeforeFlush = coordinator.state.structureGeneration
			coordinator.flushPendingDownloadUpdates()
			precondition(coordinator.state.streams.pendingThrottledDownloads.isEmpty)
			precondition(coordinator.state.structureGeneration == structGenBeforeFlush,
			             "Flushing download progress must not invalidate structural workspace cache")
			precondition(coordinator.sidebarView.model.snapshot.downloads.first?.receivedBytes == 2100)
			let dbAfterFlush = try! store.loadSnapshotDownloads(profileID: profile.id, limit: 10)
			precondition(dbAfterFlush[0].receivedBytes == 2100)

			// Pause transition within throttle window must flush immediately!
			virtualNow = virtualNow.addingTimeInterval(0.02)
			emitDownloadUpdated(
				on: host,
				profile: profileHandle,
				tab: handleA,
				downloadID: 9001,
				state: RI_DOWNLOAD_IN_PROGRESS,
				receivedBytes: 2100,
				totalBytes: 10_000,
				targetPath: "/tmp/archive.zip",
				fileName: "archive.zip",
				isPaused: true
			)
			let dbAfterPause = try! store.loadSnapshotDownloads(profileID: profile.id, limit: 10)
			precondition(dbAfterPause[0].isPaused, "Pause state transition must flush immediately")

			// Throttled tick followed immediately by terminal .completed flushes immediately.
			virtualNow = virtualNow.addingTimeInterval(0.02)
			emitDownloadUpdated(
				on: host,
				profile: profileHandle,
				tab: handleA,
				downloadID: 9001,
				state: RI_DOWNLOAD_IN_PROGRESS,
				receivedBytes: 5000,
				totalBytes: 10_000,
				targetPath: "/tmp/archive.zip",
				fileName: "archive.zip",
				isPaused: false
			)
			virtualNow = virtualNow.addingTimeInterval(0.01)
			emitDownloadUpdated(
				on: host,
				profile: profileHandle,
				tab: handleA,
				downloadID: 9001,
				state: RI_DOWNLOAD_COMPLETED,
				receivedBytes: 10_000,
				totalBytes: 10_000,
				targetPath: "/tmp/archive.zip",
				fileName: "archive.zip",
				isPaused: false
			)
			precondition(coordinator.state.streams.pendingThrottledDownloads.isEmpty)
			let dbAfterComplete = try! store.loadSnapshotDownloads(profileID: profile.id, limit: 10)
			precondition(dbAfterComplete[0].state == .completed && dbAfterComplete[0].receivedBytes == 10_000,
			             "Terminal download state must flush immediately to SQLite")
		}
	}

	// MARK: - 5. Capture Staging Retention, Shutdown Cleanup & Coordinator Deinit

	private static func testCaptureStagingBoundedRetentionShutdownCleanupAndDeinitTeardown() {
		let fm = FileManager.default
		let stagingDir = fm.temporaryDirectory.appendingPathComponent("RiArc-Test-Captures-\(UUID().uuidString)", isDirectory: true)
		defer { try? fm.removeItem(at: stagingDir) }

		// 1. Bounded retention keeps at most maxRetainedStagedCaptures files.
		let controller = DeveloperModeAndCaptureController()
		controller.captureStagingDirectory = stagingDir
		controller.maxRetainedStagedCaptures = 5
		let sampleData = Data([0x89, 0x50, 0x4E, 0x47])
		let stamp = Date(timeIntervalSince1970: 1_700_000_000)
		var stagedURLs: [URL] = []
		for i in 0..<12 {
			var capturedURL: URL?
			controller.stagePNGForSharing(
				sampleData,
				kind: .portion,
				urlString: "https://example.com/\(i)",
				timestamp: stamp
			) { url in
				capturedURL = url
			}
			controller.waitForPendingIO()
			var drained = false
			DispatchQueue.main.async { drained = true }
			let deadline = Date(timeIntervalSinceNow: 2.0)
			while !drained && Date() < deadline {
				RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
			}
			precondition(drained)
			stagedURLs.append(capturedURL!)
		}
		let filesOnDisk = (try? fm.contentsOfDirectory(atPath: stagingDir.path)) ?? []
		precondition(filesOnDisk.count == 5, "Capture staging directory must enforce bounded retention (got \(filesOnDisk.count))")
		precondition(fm.fileExists(atPath: stagedURLs.last!.path), "Most recent staged capture must be retained")
		precondition(!fm.fileExists(atPath: stagedURLs.first!.path), "Oldest staged capture must be pruned")

		controller.cleanupStagedCaptures()
		controller.waitForPendingIO()
		precondition(!fm.fileExists(atPath: stagingDir.path), "cleanupStagedCaptures must remove empty capture staging directory")

		// 2. Hardened BrowserSessionCoordinator.deinit teardown without explicit stop().
		let deinitDir = fm.temporaryDirectory.appendingPathComponent("RiArc-Deinit-Test-\(UUID().uuidString)", isDirectory: true)
		defer { try? fm.removeItem(at: deinitDir) }
		try! fm.createDirectory(at: deinitDir, withIntermediateDirectories: true)
		let dbURL = deinitDir.appendingPathComponent("workspace.sqlite")
		let deinitCapturesDir = deinitDir.appendingPathComponent("RiArc-Captures", isDirectory: true)

		let host = TestSDKHost(capabilities: testCapabilities)
		var virtualNow = Date(timeIntervalSince1970: 1_700_000_000)
		var tabHandle: ri_handle = 0
		var profileID: UUID!

		host.withAPI { ptr in
			weak var weakCoordinator: BrowserSessionCoordinator?
			autoreleasepool {
				let store = try! WorkspaceStore(databaseURL: dbURL)
				try! store.bootstrapIfNeeded()
				let snap = try! store.loadSnapshot()
				profileID = snap.profiles[0].id
				let space = snap.spaces[0]
				let tab = SidebarItemRecord(profileID: profileID, spaceID: space.id, section: .today, kind: .tab, title: "Deinit", currentURL: "https://deinit.example/", sortOrder: 0)
				try! store.insertItem(tab)
				try! store.setActiveItem(spaceID: space.id, itemID: tab.id)

				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: false,
					now: { virtualNow }
				)
				weakCoordinator = coordinator
				let pHandle = coordinator.profileHandle(for: profileID)!
				host.emitProfileReady(pHandle)
				tabHandle = coordinator.liveHandle(for: tab.id)!
				precondition(host.eventCallback != nil)
				precondition(!host.omnibarProfiles.isEmpty)

				// Stage a capture file, start an in-flight capture, and queue a throttled download.
				coordinator.developerModeCaptureController.captureStagingDirectory = deinitCapturesDir
				coordinator.developerModeCaptureController.stagePNGForSharing(
					sampleData,
					kind: .fullPage,
					urlString: "https://deinit.example/",
					timestamp: virtualNow
				)
				coordinator.developerModeCaptureController.waitForPendingIO()
				precondition(fm.fileExists(atPath: deinitCapturesDir.path))

				_ = coordinator.sdkBridge.capturePage(tab: tabHandle, options: .fullPage) { _ in }
				emitDownloadUpdated(
					on: host,
					profile: pHandle,
					tab: tabHandle,
					downloadID: 4242,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: 100,
					totalBytes: 5000,
					targetPath: "/tmp/deinit.bin",
					fileName: "deinit.bin"
				)
				virtualNow = virtualNow.addingTimeInterval(0.05)
				emitDownloadUpdated(
					on: host,
					profile: pHandle,
					tab: tabHandle,
					downloadID: 4242,
					state: RI_DOWNLOAD_IN_PROGRESS,
					receivedBytes: 2500,
					totalBytes: 5000,
					targetPath: "/tmp/deinit.bin",
					fileName: "deinit.bin"
				)
				precondition(!coordinator.state.streams.pendingThrottledDownloads.isEmpty)
				// Intentionally do NOT call coordinator.stop(); rely on deinit teardown!
			}
			precondition(weakCoordinator == nil, "BrowserSessionCoordinator must deallocate cleanly without retain cycles")
			DeveloperModeAndCaptureController.waitForSharedIO()

			precondition(host.eventCallback == nil && host.eventContext == nil, "deinit must clear set_event_callback")
			precondition(host.closedTabs.contains(tabHandle), "deinit must close live tabs")
			precondition(host.omnibarProfiles.isEmpty, "deinit must close omnibar sessions")
			precondition(!host.closedProfiles.isEmpty, "deinit must close profile handles")
			precondition(host.cancelCaptureCalls.contains(where: { $0.tab == tabHandle }),
			             "deinit must cancel in-flight captures via tab_cancel_capture")
			precondition(!fm.fileExists(atPath: deinitCapturesDir.path),
			             "deinit must clean up staged capture directory")

			// Verify throttled download bytes were flushed to SQLite before store closed.
			let verifyStore = try! WorkspaceStore(databaseURL: dbURL)
			defer { verifyStore.close() }
			let persistedDownloads = try! verifyStore.loadSnapshotDownloads(profileID: profileID, limit: 10)
			precondition(persistedDownloads.count == 1 && persistedDownloads[0].receivedBytes == 2500,
			             "deinit must flush pending throttled downloads to SQLite before closing store")
		}
	}
}
