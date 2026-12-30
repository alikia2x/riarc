import AppKit
import Combine
import Foundation

enum ClientStabilityStressTests {
	private static let testCapabilities: UInt64 =
		UInt64(RI_CAP_DEVTOOLS_HOSTING)
		| UInt64(RI_CAP_HANG_MONITOR)
		| EngineCapabilities.extensions

	private static var failReloadTabs: Set<ri_handle> = []

	private static func emitPopupClosed(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		popupHandle: ri_handle,
		extensionID: String,
		status: Int32
	) {
		extensionID.withCString { extIDPtr in
			var popupInfo = ri_extension_popup_data()
			popupInfo.struct_size = UInt32(MemoryLayout<ri_extension_popup_data>.size)
			popupInfo.popup = popupHandle
			popupInfo.extension_id = extIDPtr
			popupInfo.width = 0
			popupInfo.height = 0
			withUnsafePointer(to: &popupInfo) { popupPtr in
				host.emitEvent { event in
					event.type = RI_EXTENSION_POPUP_CLOSED
					event.profile = profile
					event.tab = tab
					event.related_tab = popupHandle
					event.code = status
					event.extension_popup = popupPtr
				}
			}
		}
	}

	static func runAll() {
		testThemeGradientStopEditingEdgeCases()
		testSafariArchiveReaderMalformedPayloads()
		testLocalFileMetadataCacheLRUEviction()
		testLocalFileMetadataCacheRemoveAllIgnoresInFlight()
		testCaptureBufferPromptRelease()
		testNavigationHistoryPreviewDismissIdempotency()
		testSplitViewPerPaneCrashRecoveryAndSiblingIsolation()
		testPeekCrashRecoveryReloadPromoteAndDismiss()
		testRapidStabilityStressCycles()
	}

	@discardableResult
	private static func createTodayTab(
		on coordinator: BrowserSessionCoordinator,
		api: UnsafePointer<ri_api_v2>,
		url: String
	) -> SidebarItemRecord? {
		guard let profile = coordinator.state.activeProfile,
		      let profileHandle = coordinator.profileHandle(for: profile.id) else {
			return nil
		}
		let existingIDs = Set(coordinator.state.snapshot.items.map(\.id))
		var handle: ri_handle = 0
		let status = url.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
		guard status == RI_OK, handle != 0 else { return nil }
		let inserted = coordinator.insertTodayTab(
			handle: handle,
			profileID: profile.id,
			sourceItem: nil,
			url: url,
			title: url,
			insertAtTopByDefault: false,
			inBackground: false
		)
		guard inserted else { return nil }
		return coordinator.state.snapshot.items.first { !existingIDs.contains($0.id) }
	}

	private static func testThemeGradientStopEditingEdgeCases() {
		var emptyRig = ThemePolarRig(stops: [], activeIndex: 5)
		emptyRig.addStop()
		precondition(emptyRig.stops.count == 1 && emptyRig.activeIndex == 0,
		             "addStop on empty gradient must seed a single stop with valid activeIndex")

		var singleRig = ThemePolarRig(stops: emptyRig.stops, activeIndex: 99)
		singleRig.activeIndex = 99
		singleRig.addStop()
		precondition(singleRig.stops.count == 2 && singleRig.activeIndex == 0,
		             "addStop with out-of-range activeIndex must clamp safely without crashing")

		var twoEven = ThemePolarRig(stops: singleRig.stops, activeIndex: 0)
		twoEven.addStop()
		precondition(twoEven.stops.count == 3, "addStop with 2 even stops must produce 3 stops")

		var twoUneven = ThemePolarRig(
			stops: [
				ThemePolarPoint(ThemeColorRGBA(red: 0.9, green: 0.2, blue: 0.2)),
				ThemePolarPoint(ThemeColorRGBA(red: 0.8, green: 0.4, blue: 0.1))
			],
			activeIndex: 1
		)
		twoUneven.addStop()
		precondition(twoUneven.stops.count == 3, "addStop with 2 uneven stops must produce 3 stops")
	}

	private static func testSafariArchiveReaderMalformedPayloads() {
		// Corrupted/truncated zip payloads must throw cleanly, never trap on baseAddress.
		let malformedInputs: [Data] = [
			Data(),
			Data([0x50, 0x4b, 0x03, 0x04]),
			Data(repeating: 0xFF, count: 64)
		]
		for (index, data) in malformedInputs.enumerated() {
			var didThrow = false
			do {
				_ = try SafariArchiveReader.readAllEntries(from: data)
			} catch {
				didThrow = true
			}
			precondition(didThrow, "malformed Safari archive payload #\(index) must throw")
		}

		// Canonical 22-byte empty End of Central Directory record decodes to zero entries.
		let emptyEOCD = Data([0x50, 0x4b, 0x05, 0x06] + Array(repeating: 0, count: 18))
		do {
			let emptyEntries = try SafariArchiveReader.readAllEntries(from: emptyEOCD)
			precondition(emptyEntries.isEmpty, "valid empty EOCD archive must decode to empty dictionary")
		} catch {
			preconditionFailure("valid empty EOCD archive must not throw: \(error)")
		}

		// Valid zero-byte STORE entry exercises empty slice handling safely.
		var zip = Data()
		let fileName = Array("empty.plist".utf8)
		func appendU16(_ v: UInt16) {
			zip.append(UInt8(v & 0xFF))
			zip.append(UInt8((v >> 8) & 0xFF))
		}
		func appendU32(_ v: UInt32) {
			zip.append(UInt8(v & 0xFF))
			zip.append(UInt8((v >> 8) & 0xFF))
			zip.append(UInt8((v >> 16) & 0xFF))
			zip.append(UInt8((v >> 24) & 0xFF))
		}
		let localOffset: UInt32 = 0
		appendU32(0x04034b50)
		appendU16(20); appendU16(0); appendU16(0)
		appendU16(0); appendU16(0); appendU32(0)
		appendU32(0); appendU32(0)
		appendU16(UInt16(fileName.count)); appendU16(0)
		zip.append(contentsOf: fileName)
		let cdOffset = UInt32(zip.count)
		appendU32(0x02014b50)
		appendU16(20); appendU16(20); appendU16(0); appendU16(0)
		appendU16(0); appendU16(0); appendU32(0)
		appendU32(0); appendU32(0)
		appendU16(UInt16(fileName.count)); appendU16(0); appendU16(0)
		appendU16(0); appendU16(0); appendU32(0); appendU32(localOffset)
		zip.append(contentsOf: fileName)
		let cdSize = UInt32(zip.count) - cdOffset
		appendU32(0x06054b50)
		appendU16(0); appendU16(0); appendU16(1); appendU16(1)
		appendU32(cdSize); appendU32(cdOffset); appendU16(0)

		do {
			let entries = try SafariArchiveReader.readAllEntries(from: zip)
			precondition(entries.count == 1 && entries["empty.plist"]?.isEmpty == true,
			             "empty STORE archive entry must decode cleanly to empty Data")
		} catch {
			preconditionFailure("valid empty STORE archive failed to parse: \(error)")
		}
	}

	private static func testLocalFileMetadataCacheLRUEviction() {
		let cache = LocalFileMetadataCache(maxEntries: 3)
		let paths = (0..<5).map { "/tmp/riarc-lru-nonexistent-\(UUID().uuidString)-\($0).txt" }

		func resolveSync(_ path: String) {
			var done = false
			cache.resolve(path: path, includeIcon: false) { _ in done = true }
			let deadline = Date(timeIntervalSinceNow: 2.0)
			while !done && Date() < deadline {
				RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
			}
			precondition(done, "LocalFileMetadataCache.resolve must complete")
		}

		resolveSync(paths[0])
		resolveSync(paths[1])
		resolveSync(paths[2])
		precondition(cache.entryCount == 3)

		// Touch path 0 so path 1 becomes least recently used.
		_ = cache.cachedMetadata(forPath: paths[0])
		resolveSync(paths[3])
		precondition(cache.entryCount == 3, "LRU cache must stay bounded at maxEntries")
		precondition(cache.cachedMetadata(forPath: paths[0]) != nil, "recently accessed entry must survive eviction")
		precondition(cache.cachedMetadata(forPath: paths[1]) == nil, "least recently used entry must be evicted")

		resolveSync(paths[4])
		precondition(cache.entryCount == 3, "LRU cache must remain bounded after repeated inserts")
	}

	private static func testLocalFileMetadataCacheRemoveAllIgnoresInFlight() {
		let suspendedQueue = DispatchQueue(label: "com.riarc.tests.metadata-remove-all")
		suspendedQueue.suspend()
		let cache = LocalFileMetadataCache(maxEntries: 8, queue: suspendedQueue)
		let stalePath = "/tmp/riarc-stale-\(UUID().uuidString).txt"
		var staleCallbackFired = false
		cache.resolve(path: stalePath, includeIcon: false) { _ in
			staleCallbackFired = true
		}

		// Clear while the resolve is queued and not yet executed.
		cache.removeAll()
		suspendedQueue.resume()
		suspendedQueue.sync {}
		var drained = false
		DispatchQueue.main.async { drained = true }
		let deadline = Date(timeIntervalSinceNow: 2.0)
		while !drained && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
		}
		precondition(drained, "main queue must drain")

		precondition(cache.entryCount == 0,
		             "removeAll() must prevent in-flight resolves from repopulating the cache")
		precondition(cache.cachedMetadata(forPath: stalePath) == nil,
		             "cleared in-flight path must stay absent from cache")
		precondition(!staleCallbackFired,
		             "cleared in-flight resolve must not deliver stale callback")
	}

	private static func testCaptureBufferPromptRelease() {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-capture-release-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let clipboard = IsolatedTestClipboard()
		let controller = DeveloperModeAndCaptureController(clipboard: clipboard)
		controller.captureStagingDirectory = tempDir
		let payload = Data(repeating: 0xAB, count: 64 * 1024)
		var stagedURL: URL?
		var finished = false
		controller.stagePNGForSharing(
			payload,
			kind: .fullPage,
			urlString: "https://example.com/long",
			timestamp: Date()
		) { url in
			stagedURL = url
			finished = true
		}
		precondition(controller.lastCapturedPNGData == nil,
		             "stagePNGForSharing must not pin full-page PNG buffers in memory")
		let deadline = Date(timeIntervalSinceNow: 2.0)
		while !finished && Date() < deadline {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
		}
		precondition(finished && stagedURL != nil, "capture PNG must finish staging to disk")
		precondition(controller.lastCapturedPNGData == nil,
		             "lastCapturedPNGData must remain nil after staging finishes")
		controller.reset()
		clipboard.release()
	}

	private static func testNavigationHistoryPreviewDismissIdempotency() {
		let controller = NavigationHistoryPreviewController.shared
		controller.resetForTesting()
		controller.hideImmediately()
		controller.dismissFromViewUpdate()
		RunLoop.main.run(until: Date())
		precondition(!controller.isVisible && controller.activePanel == nil,
		             "redundant hide/dismiss calls on an idle controller must remain no-ops")
	}

	private static func testSplitViewPerPaneCrashRecoveryAndSiblingIsolation() {
		let host = TestSDKHost(capabilities: testCapabilities)
		host.onTabEvaluateJavaScript = { _ in RI_UNSUPPORTED }
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		host.withAPI(customize: { $0.tab_reload = { _, _ in RI_FAILED } }) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, clipboard: clipboard)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: coordinator.state.activeProfile!.id)!
			host.emitProfileReady(profileHandle)

			let tabA = createTodayTab(on: coordinator, api: ptr, url: "https://a.example")!
			let tabB = createTodayTab(on: coordinator, api: ptr, url: "https://b.example")!
			coordinator.activateItem(tabA.id)
			let group = coordinator.splitItems([tabA.id, tabB.id])
			precondition(group != nil && coordinator.layout.stage.isSplitMode)

			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()

			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!

			// Crash only pane A.
			host.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: handleA,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)

			let paneA = coordinator.layout.stage.paneView(for: tabA.id)!
			let paneB = coordinator.layout.stage.paneView(for: tabB.id)!

			precondition(coordinator.layout.stage.overlayHostView.model.state == .healthy,
			             "full-stage recovery overlay must stay hidden during Split View crash")
			precondition(paneA.recoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			             && !paneA.recoveryHostingView.isHidden,
			             "crashed pane must display its own in-pane recovery overlay")
			precondition(paneB.recoveryModel.state == .healthy && paneB.recoveryHostingView.isHidden,
			             "healthy sibling pane must remain visible and interactive")

			// Reload crashed pane A individually (with reload failure to verify handle recreation).
			paneA.recoveryModel.onReload?()
			let recoveredHandleA = coordinator.liveHandle(for: tabA.id)!
			precondition(recoveredHandleA != handleA, "failed in-place reload must recreate crashed pane handle")
			precondition(coordinator.liveHandle(for: tabB.id) == handleB,
			             "reloading crashed pane A must leave healthy sibling pane B untouched")
			precondition(paneA.recoveryModel.state == .healthy && paneA.recoveryHostingView.isHidden,
			             "reloading crashed pane A must dismiss its recovery overlay")
		}
	}

	private static func testPeekCrashRecoveryReloadPromoteAndDismiss() {
		let host = TestSDKHost(capabilities: testCapabilities)
		host.onTabEvaluateJavaScript = { _ in RI_UNSUPPORTED }
		failReloadTabs.removeAll()
		defer { failReloadTabs.removeAll() }
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		host.withAPI(customize: { api in
			api.tab_reload = { handle, _ in
				guard TestSDKHost.current?.liveTabs.contains(handle) == true else { return RI_INVALID_HANDLE }
				return ClientStabilityStressTests.failReloadTabs.contains(handle) ? RI_FAILED : RI_OK
			}
		}) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, clipboard: clipboard)
			defer { coordinator.stop() }
			let profileHandle = coordinator.profileHandle(for: coordinator.state.activeProfile!.id)!
			host.emitProfileReady(profileHandle)

			let baseTab = createTodayTab(on: coordinator, api: ptr, url: "https://base.example")!
			coordinator.activateItem(baseTab.id)
			let profileID = coordinator.state.activeProfile!.id
			precondition(coordinator.openURLInPeek(url: "https://peek.example", profileID: profileID, sourceItemID: baseTab.id))

			let peekHandle1 = coordinator.state.activePeek!.handle
			host.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: peekHandle1,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)

			let peekContainer = coordinator.layout.stage.peekContainerView
			precondition(coordinator.state.activePeek != nil && peekContainer.model.isPresented,
			             "crashing Peek renderer must keep Peek card presented instead of silently dismissing")
			precondition(peekContainer.recoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			             && !peekContainer.recoveryHostingView.isHidden,
			             "crashing Peek renderer must show in-card reloadable error state")

			// Reload Peek in-place success.
			peekContainer.model.onReload?()
			precondition(coordinator.state.activePeek?.recoveryState == .healthy
			             && peekContainer.recoveryHostingView.isHidden,
			             "reloading Peek must clear its in-card error state")

			// Unresponsive Peek with stale permission prompt clears prompt on in-place reload.
			let stalePermission = PendingPermissionPrompt(
				requestID: 901,
				tabHandle: peekHandle1,
				permissionType: 0,
				origin: "https://peek.example"
			)
			coordinator.state.activePeek?.pendingPermissions = [stalePermission]
			coordinator.state.activePeek?.recoveryState = .unresponsive
			peekContainer.model.onReload?()
			precondition(coordinator.state.activePeek?.recoveryState == .healthy
			             && coordinator.state.activePeek?.pendingPermissions.isEmpty == true,
			             "in-place reload of unresponsive Peek must clear stale pending permissions")

			// Crash again while in HTML5 fullscreen with non-default zoom and fail in-place reload -> recreate handle.
			coordinator.state.activePeek?.zoomFactor = 1.5
			coordinator.state.tabRuntime.fullscreenTabHandle = peekHandle1
			coordinator.layout.setHTML5FullScreen(true, targetItemID: nil)
			failReloadTabs.insert(peekHandle1)
			host.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: peekHandle1,
				code: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)
			)
			precondition(peekContainer.recoveryModel.state == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue)))
			peekContainer.model.onReload?()
			let peekHandle2 = coordinator.state.activePeek!.handle
			precondition(peekHandle2 != peekHandle1 && peekContainer.recoveryHostingView.isHidden,
			             "reloading crashed Peek after reload failure must recreate its WebContents")
			precondition(coordinator.state.tabRuntime.fullscreenTabHandle == nil,
			             "recreating crashed Peek tab must exit HTML5 fullscreen state for old handle")
			precondition(host.zoomByTab[peekHandle2] == 1.5,
			             "recreating crashed Peek tab must re-apply preserved zoomFactor to new handle")

			// Crash and promote -> promoted tab retains crash state cleanly.
			host.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: peekHandle2,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			let promoted = coordinator.promotePeekToTodayTab()
			precondition(promoted != nil && coordinator.state.activePeek == nil)
			precondition(coordinator.recoveryState(for: promoted!.id) == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)),
			             "promoting a crashed Peek tab must preserve its crash recovery state")
		}
	}

	private static func testRapidStabilityStressCycles() {
		let host = TestSDKHost(capabilities: testCapabilities)
		host.onTabEvaluateJavaScript = { _ in RI_UNSUPPORTED }
		let initialPasteboardChangeCount = NSPasteboard.general.changeCount
		weak var weakCoordinator: BrowserSessionCoordinator?

		autoreleasepool {
			let clipboard = IsolatedTestClipboard()
			defer { clipboard.release() }
			host.withAPI { ptr in
				let store = try! WorkspaceStore.inMemory()
				try! store.bootstrapIfNeeded()
				let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, clipboard: clipboard)
				weakCoordinator = coordinator
				let profileHandle = coordinator.profileHandle(for: coordinator.state.activeProfile!.id)!
				host.emitProfileReady(profileHandle)

				coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
				coordinator.layout.layoutSubtreeIfNeeded()

				let spaceA = coordinator.state.activeSpace!
				let spaceB = try! coordinator.createSpace(profileID: spaceA.profileID, name: "StressB", iconName: "sparkles")

				for cycle in 0..<15 {
					// Space switch
					coordinator.switchToSpace(cycle % 2 == 0 ? spaceA.id : spaceB.id)

					// Tab create, switch, sleep, wake, close
					guard let t1 = createTodayTab(on: coordinator, api: ptr, url: "https://stress-\(cycle)-1.example"),
					      let t2 = createTodayTab(on: coordinator, api: ptr, url: "https://stress-\(cycle)-2.example") else {
						preconditionFailure("tab creation failed in cycle \(cycle)")
					}
					coordinator.activateItem(t1.id)
					coordinator.sleepActiveTab()
					coordinator.activateItem(t1.id)
					coordinator.activateItem(t2.id)

					// Split View add pane, resize, crash one pane, recover, close pane
					if coordinator.splitItems([t1.id, t2.id]) != nil {
						coordinator.layout.stage.applyDividerDragDelta(paneIndex: 0, delta: cycle % 2 == 0 ? 45 : -45)
						coordinator.layout.layoutSubtreeIfNeeded()
						if let h1 = coordinator.liveHandle(for: t1.id) {
							host.emit(
								RI_RENDERER_TERMINATED,
								profile: profileHandle,
								tab: h1,
								code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
							)
							if let pane1 = coordinator.layout.stage.paneView(for: t1.id),
							   let pane2 = coordinator.layout.stage.paneView(for: t2.id) {
								precondition(!pane1.recoveryHostingView.isHidden)
								precondition(pane2.recoveryHostingView.isHidden)
								pane1.recoveryModel.onReload?()
							}
						}
						coordinator.removeItemFromSplit(t2.id)
					}

					// Peek open, crash, reload, promote/dismiss
					if coordinator.openURLInPeek(url: "https://peek-\(cycle).example", profileID: spaceA.profileID, sourceItemID: t1.id),
					   let peekHandle = coordinator.state.activePeek?.handle {
						host.emit(
							RI_RENDERER_TERMINATED,
							profile: profileHandle,
							tab: peekHandle,
							code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
						)
						coordinator.layout.stage.peekModel.onReload?()
						if cycle % 3 == 0 {
							_ = coordinator.promotePeekToTodayTab()
						} else {
							coordinator.dismissPeek(restoreFocus: true)
						}
					}

					// DevTools toggle and dock-side switching
					if let activeHandle = coordinator.state.activeAttachedHandle {
						let dockSides: [ri_devtools_dock_side] = [
							RI_DEVTOOLS_DOCK_RIGHT,
							RI_DEVTOOLS_DOCK_BOTTOM,
							RI_DEVTOOLS_DOCK_LEFT,
							RI_DEVTOOLS_DOCK_UNDOCKED
						]
						let side = dockSides[cycle % dockSides.count]
						var dtState = ri_devtools_state()
						dtState.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
						dtState.is_open = 1
						dtState.is_docked = (side == RI_DEVTOOLS_DOCK_UNDOCKED) ? 0 : 1
						dtState.dock_side = side
						withUnsafePointer(to: &dtState) { dtPtr in
							host.emitEvent { event in
								event.type = RI_DEVTOOLS_STATE_CHANGED
								event.profile = profileHandle
								event.tab = activeHandle
								event.devtools = dtPtr
							}
						}
						dtState.is_open = 0
						dtState.is_docked = 0
						withUnsafePointer(to: &dtState) { dtPtr in
							host.emitEvent { event in
								event.type = RI_DEVTOOLS_STATE_CHANGED
								event.profile = profileHandle
								event.tab = activeHandle
								event.devtools = dtPtr
							}
						}
					}

					// Extension popup open, crash teardown, and close
					var popupHandle: ri_handle = 0
					_ = ptr.pointee.tab_create?(profileHandle, "chrome-extension://stress/popup.html", &popupHandle)
					let popupEvent = SDKExtensionPopupEvent(
						popupHandle: popupHandle,
						profileHandle: profileHandle,
						tabHandle: coordinator.state.activeAttachedHandle ?? 0,
						extensionID: "stress-ext",
						url: "chrome-extension://stress/popup.html",
						width: 320,
						height: 400
					)
					coordinator.extensionPopupController.present(
						event: popupEvent,
						anchorScreenRect: NSRect(x: 100, y: 100, width: 24, height: 24),
						parentWindow: coordinator.window,
						isDarkAppearance: false
					)
					emitPopupClosed(
						on: host,
						profile: profileHandle,
						tab: coordinator.state.activeAttachedHandle ?? 0,
						popupHandle: popupHandle,
						extensionID: "stress-ext",
						status: Int32(RI_FAILED.rawValue)
					)
					precondition(!coordinator.extensionPopupController.isPresented,
					             "extension popup must dismiss on RI_EXTENSION_POPUP_CLOSED with failure status")
					precondition(!host.extensionPopupCloseCalls.contains(popupHandle),
					             "SDK-initiated RI_EXTENSION_POPUP_CLOSED must not echo extension_popup_close")
					_ = ptr.pointee.tab_close?(popupHandle)

					// Sidebar resize (docked and floating) & collapse/expand toggle
					var pres = coordinator.layout.presentation
					pres.pinned = (cycle % 2 == 0)
					pres.resize(to: cycle % 2 == 0 ? 280 : 340)
					coordinator.layout.apply(pres, animated: false)
					coordinator.layout.layoutSubtreeIfNeeded()
					pres.togglePinned()
					coordinator.layout.apply(pres, animated: false)
					coordinator.layout.layoutSubtreeIfNeeded()

					// Universal Undo / Redo across mutations
					_ = coordinator.undoWorkspaceAction()
					_ = coordinator.redoWorkspaceAction()

					// Clean up cycle tabs
					coordinator.closeItem(t2.id)
					coordinator.closeItem(t1.id)
				}

				coordinator.stop()
				NavigationHistoryPreviewController.shared.resetForTesting()
				ArcTooltipController.shared.resetForTesting()
			}
			RunLoop.main.run(until: Date())
		}

		precondition(weakCoordinator == nil,
		             "BrowserSessionCoordinator must deallocate cleanly after rapid stress cycles")
		precondition(host.liveTabs.isEmpty,
		             "zero mock SDK tab handles may leak after stop() (remaining: \(host.liveTabs.count))")
		precondition(NSPasteboard.general.changeCount == initialPasteboardChangeCount,
		             "stress suite must never mutate NSPasteboard.general")
	}
}
