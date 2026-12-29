import AppKit
import Foundation
import SQLite3

enum Phase3BServicesTests {
	private static var recordedSetPermissions: [(String, Int32, ri_site_permission_setting)] = []
	private static var recordedZoomCalls: [(ri_handle, Double)] = []
	private static var recordedPiPExits: [ri_handle] = []
	private static var recordedFaviconQueryCount = 0

	static func runAll() {
		testWorkspaceControllerMutationsDeltasAndMultiWindowUndoIsolation()
		testTabLifecycleServiceRuntimeTrackingAndDeltaEmission()
		testDownloadsHistoryAndSiteControlsServices()
		testFaviconServiceColdBootSynchronousPreloadAndLiveIngestion()
	}

	private static func makeIsolatedPreferences(_ suffix: String) -> (BrowserPreferences, () -> Void) {
		let suiteName = "com.riarc.tests.phase3b2.\(suffix).\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (BrowserPreferences(userDefaults: defaults), {
			defaults.removePersistentDomain(forName: suiteName)
		})
	}

	private static func makePNG(width: Int = 32, height: Int = 32, color: NSColor = .systemBlue) -> Data {
		let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
			bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
			colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		)!
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		color.setFill()
		NSRect(x: 0, y: 0, width: width, height: height).fill()
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])!
	}

	// MARK: - 1. WorkspaceController: Space/Tree/Split/Archive + Deltas + Multi-Window Undo Isolation

	private static func testWorkspaceControllerMutationsDeltasAndMultiWindowUndoIsolation() {
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		defer { store.close() }

		let state = WorkspaceSessionState()
		let controller = WorkspaceController(store: store, state: state)
		defer { controller.shutdown() }
		try! controller.loadInitialWorkspace()

		var deltas: [WorkspaceDelta] = []
		controller.onDelta = { deltas.append($0) }

		let windowA = WindowID()
		let windowB = WindowID()
		let profileID = state.snapshot.profiles[0].id
		let space1 = state.snapshot.spaces[0]

		// Space create + rename emit `.spaceMutated` deltas tagged with windowA.
		let space2 = try! controller.createSpace(profileID: profileID, name: "Design", originatingWindowID: windowA)
		precondition(deltas.last?.kind == .spaceMutated)
		precondition(deltas.last?.originatingWindowID == windowA)
		precondition(deltas.last?.changedSpaceIDs.contains(space2.id) == true)

		precondition(try! controller.renameSpace(space2.id, name: "Product Design", originatingWindowID: windowA))
		precondition(state.space(for: space2.id)?.name == "Product Design")
		precondition(deltas.last?.kind == .spaceMutated && deltas.last?.originatingWindowID == windowA)

		// Tree mutation: folder create + collapse toggle.
		let folder = try! controller.createFolder(title: "Specs", spaceID: space1.id, originatingWindowID: windowA)!
		precondition(deltas.last?.kind == .treeMutated && deltas.last?.changedItemIDs.contains(folder.id) == true)
		precondition(try! controller.toggleFolderCollapsed(folder.id, originatingWindowID: windowA))
		precondition(state.item(for: folder.id)?.isCollapsed == true)

		// Insert two Today tabs in space1 and one in space2.
		let tabA = SidebarItemRecord(
			profileID: profileID, spaceID: space1.id, section: .today, kind: .tab,
			title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profileID, spaceID: space1.id, section: .today, kind: .tab,
			title: "Beta", currentURL: "https://beta.example/", sortOrder: 1
		)
		let tabInSpace2 = SidebarItemRecord(
			profileID: profileID, spaceID: space2.id, section: .today, kind: .tab,
			title: "Design Doc", currentURL: "https://design.example/", sortOrder: 0
		)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.insertItem(tabInSpace2)
		try! store.setActiveItem(spaceID: space1.id, itemID: tabA.id)
		try! store.setActiveItem(spaceID: space2.id, itemID: tabInSpace2.id)
		try! controller.reloadSnapshot()

		// Split group create + ratio update emit `.splitMutated`.
		let group = try! controller.createSplitGroup(
			itemIDs: [tabA.id, tabB.id],
			anchorItemID: tabA.id,
			originatingWindowID: windowA
		)
		precondition(deltas.last?.kind == .splitMutated && deltas.last?.changedSplitGroupIDs.contains(group.id) == true)
		_ = try! controller.updateSplitRatios(groupID: group.id, ratios: [0.35, 0.65], originatingWindowID: windowA)
		precondition(abs((state.splitGroup(for: group.id)?.ratios.first ?? 0) - 0.35) < 0.01)

		// Archive tabB in Window A (which also updates space1.activeItemID) and verify originatingWindowID isolation on Undo.
		let archived = try! controller.archiveTodayItems(
			in: space1.id,
			itemIDs: [tabB.id],
			reason: .closed,
			archivedAt: Date(timeIntervalSince1970: 1_700_000_000),
			updateActiveItem: true,
			nextActiveItemID: tabA.id,
			recordUndo: true,
			actionName: "Close Tab",
			originatingWindowID: windowA
		)
		precondition(archived.count == 1)
		precondition(deltas.last?.kind == .archiveMutated && deltas.last?.touchedArchives == true)
		precondition(controller.undoStack.undoActionName == "Close Tab")

		// Window A performed a space switch in space1; Window B is viewing space2 / tabInSpace2.
		var selectionA = WorkspaceController.WindowSelectionSnapshot(activeSpaceID: space1.id, activeItemID: tabA.id)
		let selectionB = WorkspaceController.WindowSelectionSnapshot(activeSpaceID: space2.id, activeItemID: tabInSpace2.id)

		// Record an undoable action originating in windowA that changes activeSpaceID from space1 to space2.
		try! controller.performUndoableMutation(
			actionName: "Switch Active Space",
			originatingWindowID: windowA,
			deltaKind: .spaceMutated
		) {
			try store.setActiveSpace(id: space2.id)
		}
		selectionA.activeSpaceID = space2.id
		selectionA.activeItemID = tabInSpace2.id

		var appliedUndo: WorkspaceController.PatchApplicationResult?
		let didUndo = controller.undo { appliedUndo = $0 }
		precondition(didUndo && appliedUndo != nil)
		precondition(appliedUndo!.patch.originatingWindowID == windowA)
		precondition(appliedUndo!.shouldRestoreSelection(in: windowA), "Originating window must restore selection")
		precondition(!appliedUndo!.shouldRestoreSelection(in: windowB), "Sibling window must NOT have selection overwritten")
		precondition(deltas.last?.kind == .undoApplied(actionName: "Switch Active Space"))

		let nextA = controller.reconcileWindowSelection(selectionA, for: windowA, after: appliedUndo!)
		let nextB = controller.reconcileWindowSelection(selectionB, for: windowB, after: appliedUndo!)
		precondition(nextA.activeSpaceID == space1.id, "Window A must restore its pre-mutation space1")
		precondition(nextB == selectionB, "Window B must preserve its independent (space2, tabInSpace2) viewport")

		// Undo archiving tabB restores tabB cleanly and removes archive record.
		precondition(controller.undo())
		precondition(state.item(for: tabB.id) != nil)
		precondition(controller.redo())
		precondition(state.item(for: tabB.id) == nil)
		precondition(deltas.last?.kind == .redoApplied(actionName: "Close Tab"))
	}

	// MARK: - 2. TabLifecycleService: Runtime Tracking & Typed TabRuntimeDelta Emission

	private static func testTabLifecycleServiceRuntimeTrackingAndDeltaEmission() {
		let host = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.navigationLifecycle)
		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			let runtimeRegistry = TabRuntimeRegistry()
			let service = TabLifecycleService(engineGateway: gateway, tabRuntime: runtimeRegistry)
			defer { service.shutdown() }

			var deltas: [TabRuntimeDelta] = []
			service.onDelta = { deltas.append($0) }

			let profileID = UUID()
			let spaceID = UUID()
			let item = SidebarItemRecord(
				profileID: profileID, spaceID: spaceID, section: .today, kind: .tab,
				title: "Start", currentURL: "https://start.example/", sortOrder: 0
			)
			let handle: ri_handle = 701
			let hostView = NSView()
			let hostID = ObjectIdentifier(hostView)

			service.registerLiveTab(LiveTabRuntimeState(itemID: item.id, profileID: profileID, handle: handle))
			service.markAttached(handle, to: hostID, isActive: true)
			precondition(runtimeRegistry.activeAttachedHandle == handle)
			precondition(runtimeRegistry.isAttached(handle))
			precondition(deltas.contains(.tabRegistered(itemID: item.id, handle: handle, profileID: profileID)))
			precondition(deltas.contains(.attachmentChanged(handle: handle, hostViewID: hostID, isActiveAttached: true)))

			// Audio, mute, PiP, load progress clamping, zoom, theme color, nav lifecycle.
			service.applyAudioStateChanged(itemID: item.id, audible: true)
			precondition(runtimeRegistry.runtime(forItemID: item.id)?.isAudible == true)
			precondition(runtimeRegistry.exemptionsByItemID[item.id]?.isPlayingAudio == true)

			service.applyMuteStateChanged(itemID: item.id, isMuted: true)
			service.applyPictureInPictureChanged(itemID: item.id, isPictureInPicture: true)
			precondition(runtimeRegistry.exemptionsByItemID[item.id]?.isPictureInPicture == true)

			let clamped = service.applyLoadProgressChanged(itemID: item.id, rawProgress: 1.75)
			precondition(clamped == 1.0)
			precondition(service.applyZoomChanged(itemID: item.id, factor: 1.25))
			precondition(!service.applyZoomChanged(itemID: item.id, factor: -1.0))

			service.applyNavigationStarted(itemID: item.id, handle: handle, startedURL: "https://next.example/", currentItem: item)
			precondition(runtimeRegistry.runtime(forItemID: item.id)?.provisionalURL == "https://next.example/")
			let commitEvent = EngineEvent(
				type: RI_NAVIGATION_COMMITTED, profile: 1, tab: handle,
				url: "https://next.example/",
				navigation: SDKNavigationData(documentEpoch: 9, isSameDocument: false, isErrorPage: false, netErrorCode: 0)
			)
			let commitOutcome = service.applyNavigationCommitted(itemID: item.id, handle: handle, event: commitEvent)
			precondition(!commitOutcome.isSameDocument && commitOutcome.committedURL == "https://next.example/")
			precondition(runtimeRegistry.runtime(forItemID: item.id)?.documentEpoch == 9)

			service.applyNavigationFinishedReset(itemID: item.id, handle: handle, finishedURL: "https://next.example/", code: 0)
			precondition(runtimeRegistry.runtime(forItemID: item.id)?.isLoading == false)

			// Intentional close suppresses crash recovery; unexpected termination marks crashed.
			service.markIntentionalClose(handle)
			precondition(service.isIntentionalClosing(handle))
			let crashedOnIntentional = service.applyRendererTerminated(itemID: item.id, handle: handle, code: 11)
			precondition(!crashedOnIntentional && service.recoveryMonitor.state(for: item.id) == .healthy)

			let crashedOnUnexpected = service.applyRendererTerminated(itemID: item.id, handle: handle, code: 11)
			precondition(crashedOnUnexpected && service.recoveryMonitor.state(for: item.id) != .healthy)
			precondition(deltas.contains(.audioStateChanged(itemID: item.id, isAudible: true)))
			precondition(deltas.contains(.pictureInPictureChanged(itemID: item.id, isPictureInPicture: true)))
			precondition(deltas.contains(.zoomChanged(itemID: item.id, zoomFactor: 1.25)))
			precondition(deltas.contains(.rendererTerminated(itemID: item.id, handle: handle, wasIntentional: false, reasonCode: 11)))
		}
	}

	// MARK: - 3. DownloadsHistoryService & SiteControlsService

	private static func testDownloadsHistoryAndSiteControlsServices() {
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities
				| EngineCapabilities.downloads
				| EngineCapabilities.siteData
				| EngineCapabilities.permissions
				| EngineCapabilities.zoom
				| EngineCapabilities.pictureInPicture
				| EngineCapabilities.navigationLifecycle
		)
		let (prefs, cleanupPrefs) = makeIsolatedPreferences("dl-site")
		defer { cleanupPrefs() }

		recordedSetPermissions.removeAll()
		recordedZoomCalls.removeAll()
		recordedPiPExits.removeAll()

		host.withAPI(customize: { api in
			api.profile_get_site_permission = { _, originPtr, permType, outSetting in
				let origin = originPtr.map { String(cString: $0) } ?? ""
				outSetting?.pointee = (origin == "https://site.example" && permType == RI_PERMISSION_NOTIFICATIONS)
					? RI_SITE_PERMISSION_ALLOW : RI_SITE_PERMISSION_ASK
				return RI_OK
			}
			api.profile_set_site_permission = { _, originPtr, permType, setting in
				Phase3BServicesTests.recordedSetPermissions.append(
					(originPtr.map { String(cString: $0) } ?? "", Int32(permType.rawValue), setting)
				)
				return RI_OK
			}
			api.tab_set_zoom = { tab, factor in
				Phase3BServicesTests.recordedZoomCalls.append((tab, factor))
				return RI_OK
			}
			api.tab_is_picture_in_picture = { _, out in out?.pointee = 1; return RI_OK }
			api.tab_exit_picture_in_picture = { tab in
				Phase3BServicesTests.recordedPiPExits.append(tab)
				return RI_OK
			}
		}) { api in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			defer { store.close() }

			var fakeNow = Date(timeIntervalSince1970: 1_700_000_000)
			let core = AppCore(api: api, store: store, preferences: prefs, showWindow: false, now: { fakeNow })
			defer { core.shutdown() }
			try! core.workspaceController.loadInitialWorkspace()

			let profileID = core.state.snapshot.profiles[0].id
			let spaceID = core.state.snapshot.spaces[0].id
			let profileHandle: ri_handle = 10
			core.state.profileRuntime.registerOpening(profileID: profileID, handle: profileHandle)
			core.state.profileRuntime.markReady(profileID: profileID)

			let tab = SidebarItemRecord(
				profileID: profileID, spaceID: spaceID, section: .today, kind: .tab,
				title: "Site", currentURL: "https://site.example/page", sortOrder: 0
			)
			try! store.insertItem(tab)
			try! store.setActiveItem(spaceID: spaceID, itemID: tab.id)
			try! core.workspaceController.reloadSnapshot()
			core.tabLifecycleService.registerLiveTab(LiveTabRuntimeState(itemID: tab.id, profileID: profileID, handle: 201))

			// DownloadsHistoryService: initial update persists immediately, rapid progress tick throttles until flushed.
			var streamRefreshCount = 0
			core.downloadsHistoryService.onRefreshDownloadsStream = { streamRefreshCount += 1 }
			let dlEvent1 = EngineEvent(
				type: RI_DOWNLOAD_UPDATED, profile: profileHandle, tab: 201,
				url: "https://site.example/file.zip",
				download: EngineDownloadData(cData: makeDownloadCData(id: 50, state: RI_DOWNLOAD_IN_PROGRESS, received: 100, total: 1000))
			)
			core.downloadsHistoryService.handleDownloadUpdated(dlEvent1)
			precondition(core.downloadsHistoryService.activeDownloadCount == 1 && streamRefreshCount == 1)

			fakeNow = fakeNow.addingTimeInterval(0.05)
			let dlEvent2 = EngineEvent(
				type: RI_DOWNLOAD_UPDATED, profile: profileHandle, tab: 201,
				url: "https://site.example/file.zip",
				download: EngineDownloadData(cData: makeDownloadCData(id: 50, state: RI_DOWNLOAD_IN_PROGRESS, received: 500, total: 1000))
			)
			core.downloadsHistoryService.handleDownloadUpdated(dlEvent2)
			precondition(!core.state.streams.pendingThrottledDownloads.isEmpty, "Rapid progress update must be throttled")
			core.downloadsHistoryService.flushPendingDownloadUpdates(performRefresh: true)
			precondition(core.state.streams.pendingThrottledDownloads.isEmpty && streamRefreshCount == 2)
			precondition(core.state.streams.downloads.first?.receivedBytes == 500)

			// SiteControlsService: zoom, PiP, site permissions cache/mutation, and RI_SITE_DATA_CLEARED routing.
			precondition(core.siteControlsService.nextZoomInFactor(from: 1.0) == 1.1)
			precondition(core.siteControlsService.nextZoomOutFactor(from: 1.0) == 0.9)
			precondition(core.siteControlsService.setZoom(1.5, forItemID: tab.id))
			precondition(recordedZoomCalls.count == 1 && recordedZoomCalls[0].1 == 1.5)

			let pipEvent = EngineEvent(type: RI_PIP_STATE_CHANGED, profile: profileHandle, tab: 201, booleanFlag: 1)
			precondition(core.siteControlsService.handlePictureInPictureStateChanged(pipEvent))
			precondition(core.state.tabRuntime.runtime(forItemID: tab.id)?.isPictureInPicture == true)
			precondition(core.siteControlsService.exitPictureInPicture(forItemID: tab.id) == RI_OK && recordedPiPExits == [201])

			let perms = core.siteControlsService.activeSitePermissionsForCurrentTab()
			precondition(perms.count == 1 && perms[0].permissionType == Int32(RI_PERMISSION_NOTIFICATIONS.rawValue))
			precondition(core.siteControlsService.setSitePermission(
				origin: "https://site.example/page",
				permissionType: Int32(RI_PERMISSION_GEOLOCATION.rawValue),
				decision: Int32(RI_PERMISSION_DENY.rawValue)
			))
			precondition(recordedSetPermissions.last?.2 == RI_SITE_PERMISSION_BLOCK)

			let clearedEvent = EngineEvent(
				type: RI_SITE_DATA_CLEARED, profile: profileHandle,
				code: Int32(RI_OK.rawValue), url: "https://site.example/",
				booleanFlag: Int32(RI_SITE_DATA_SCOPE_COOKIES.rawValue)
			)
			precondition(core.siteControlsService.handleSiteDataCleared(clearedEvent) == .showToast("Cleared Site Cookies"))
		}
	}

	private static func makeDownloadCData(id: UInt64, state: ri_download_state, received: Int64, total: Int64) -> ri_download_data {
		var data = ri_download_data()
		data.download_id = id
		data.state = state
		data.received_bytes = received
		data.total_bytes = total
		return data
	}

	// MARK: - 4. FaviconService: Cold-Boot Frame-1 Synchronous Preload (Impl BLOCKER-9)

	private static func testFaviconServiceColdBootSynchronousPreloadAndLiveIngestion() {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-phase3b2-favicons-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)
		let pinnedTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab,
			title: "Docs", anchorURL: "https://docs.example/home", currentURL: "https://docs.example/guide", sortOrder: 0
		)

		// Seed Chromium persisted Favicons DB before cold startup.
		let chromiumFaviconsURL = tempDir
			.appendingPathComponent("Riarc-default", isDirectory: true)
			.appendingPathComponent("Favicons", isDirectory: false)
		seedChromiumFaviconsDB(at: chromiumFaviconsURL, pageURL: "https://docs.example/guide", pngData: makePNG(color: .systemTeal))

		let seedStore = try! WorkspaceStore(databaseURL: dbURL)
		try! seedStore.applyImport(profiles: [profile], spaces: [space], items: [pinnedTab], setActiveSpaceID: space.id)
		seedStore.close()

		let host = TestSDKHost()
		let (prefs, cleanupPrefs) = makeIsolatedPreferences("favicon")
		defer { cleanupPrefs() }

		recordedFaviconQueryCount = 0
		host.withAPI(customize: { api in
			api.favicon_query = { _, _, _ in
				Phase3BServicesTests.recordedFaviconQueryCount += 1
				return RI_OK
			}
		}) { api in
			let store = try! WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }
			let core = AppCore(api: api, store: store, preferences: prefs, showWindow: false)
			defer { core.shutdown() }
			try! core.workspaceController.loadInitialWorkspace()

			// Frame-1 synchronous preload BEFORE profile_open / RI_PROFILE_READY.
			let hydratedCount = core.faviconService.preloadSynchronously(forProfileIDs: [profile.id])
			precondition(hydratedCount >= 1, "Cold-boot Chromium Favicons DB must hydrate synchronously on frame 1")
			precondition(recordedFaviconQueryCount == 0, "Cold-boot preload must not issue async favicon_query calls")
			precondition(core.faviconService.cachedFavicon(for: "https://docs.example/guide", profileID: profile.id) != nil)

			// Synchronous live RI_FAVICON_CHANGED ingestion updates TabLifecycleService & associates same-origin anchorURL.
			core.tabLifecycleService.registerLiveTab(LiveTabRuntimeState(itemID: pinnedTab.id, profileID: profile.id, handle: 901))
			let liveEvent = EngineEvent(
				type: RI_FAVICON_CHANGED, profile: 1, tab: 901,
				url: "https://docs.example/favicon.png",
				hasFaviconFields: true,
				faviconPNG: makePNG(color: .systemOrange),
				pageURL: "https://docs.example/guide"
			)
			let outcome = core.faviconService.handleFaviconChangedEvent(
				liveEvent, itemID: pinnedTab.id, currentItem: pinnedTab, tabLifecycleService: core.tabLifecycleService
			)
			precondition(outcome?.image != nil)
			precondition(core.state.tabRuntime.runtime(forItemID: pinnedTab.id)?.liveFavicon != nil)
			precondition(core.faviconService.cachedFavicon(for: "https://docs.example/home", profileID: profile.id) != nil,
			             "Same-origin anchorURL must synchronously inherit ingested favicon")
		}
	}

	private static func seedChromiumFaviconsDB(at url: URL, pageURL: String, pngData: Data) {
		try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		var db: OpaquePointer?
		precondition(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK)
		defer { sqlite3_close_v2(db) }
		let schema = "CREATE TABLE favicons (id INTEGER PRIMARY KEY, url TEXT NOT NULL); CREATE TABLE favicon_bitmaps (id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, image_data BLOB); CREATE TABLE icon_mapping (id INTEGER PRIMARY KEY, page_url TEXT NOT NULL, icon_id INTEGER NOT NULL);"
		precondition(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		var stmt: OpaquePointer?
		precondition(sqlite3_prepare_v2(db, "INSERT INTO favicons (id, url) VALUES (1, 'https://docs.example/icon.png');", -1, &stmt, nil) == SQLITE_OK)
		precondition(sqlite3_step(stmt) == SQLITE_DONE); sqlite3_finalize(stmt)
		precondition(sqlite3_prepare_v2(db, "INSERT INTO favicon_bitmaps (icon_id, width, height, image_data) VALUES (1, 32, 32, ?);", -1, &stmt, nil) == SQLITE_OK)
		_ = pngData.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
		precondition(sqlite3_step(stmt) == SQLITE_DONE); sqlite3_finalize(stmt)
		precondition(sqlite3_prepare_v2(db, "INSERT INTO icon_mapping (page_url, icon_id) VALUES (?, 1);", -1, &stmt, nil) == SQLITE_OK)
		sqlite3_bind_text(stmt, 1, pageURL, -1, transient)
		precondition(sqlite3_step(stmt) == SQLITE_DONE); sqlite3_finalize(stmt)
	}
}
