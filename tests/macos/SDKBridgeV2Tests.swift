import AppKit
import Foundation

enum SDKBridgeV2Tests {
	static func runAll() {
		testStructSizeAndCapabilityGuards()
		testDevToolsActionsAndCaptureLifecycle()
		testSecurityInfoAndNavigationStackTranslation()
		testShortcutsAndMenuWiring()
		testCoordinatorDefaultAndPluggableHooks()
	}

	private static let allNewCapabilities: UInt64 =
		UInt64(RI_CAP_DEVTOOLS_PANELS)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_SECURITY_INFO)
		| UInt64(RI_CAP_NAVIGATION_STACK)

	private static func makeSampleSecurityInfo() -> SDKSecurityInfo {
		SDKSecurityInfo(
			state: .secure,
			hasCertError: false,
			hasMixedContent: false,
			certStatus: 0x1234,
			subjectName: "example.com",
			issuerName: "Example Root CA",
			validStart: Date(timeIntervalSince1970: 1_700_000_000),
			validExpiry: Date(timeIntervalSince1970: 1_800_000_000),
			derCertificates: [
				Data([0x30, 0x82, 0x01, 0x0A]),
				Data([0x30, 0x82, 0x02, 0x0B])
			]
		)
	}

	private static func makeSampleNavigationStack() -> SDKNavigationStack {
		SDKNavigationStack(
			currentIndex: 2,
			entries: [
				SDKNavigationEntry(index: 0, title: "Home", url: "https://example.com/"),
				SDKNavigationEntry(index: 1, title: "", url: "https://www.swift.org/docs"),
				SDKNavigationEntry(index: 2, title: "Current", url: "https://riarc.dev/guide"),
				SDKNavigationEntry(index: 3, title: "Next Page", url: "https://riarc.dev/next")
			]
		)
	}

	private static func testStructSizeAndCapabilityGuards() {
		// 1. Truncated struct_size at profile_clear_site_cookies must gate off all 5 new v2 APIs.
		let truncatedHost = TestSDKHost(capabilities: allNewCapabilities)
		truncatedHost.withAPI(customize: { truncated in
			let cookiesEnd = MemoryLayout<ri_api_v2>.offset(of: \.profile_clear_site_cookies)!
				+ MemoryLayout.size(ofValue: truncated.profile_clear_site_cookies)
			truncated.struct_size = UInt32(cookiesEnd)
			truncated.tab_devtools_action = { _, _ in
				preconditionFailure("tab_devtools_action must not be invoked past struct_size")
			}
			truncated.tab_capture_page = { _, _, _, _, _ in
				preconditionFailure("tab_capture_page must not be invoked past struct_size")
			}
			truncated.tab_get_security_info = { _, _, _ in
				preconditionFailure("tab_get_security_info must not be invoked past struct_size")
			}
			truncated.tab_get_navigation_stack = { _, _, _ in
				preconditionFailure("tab_get_navigation_stack must not be invoked past struct_size")
			}
			truncated.tab_go_to_navigation_index = { _, _ in
				preconditionFailure("tab_go_to_navigation_index must not be invoked past struct_size")
			}
		}) { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(!bridge.hasDevToolsPanelsAPI)
			precondition(!bridge.hasPageCaptureAPI)
			precondition(!bridge.hasSecurityInfoAPI)
			precondition(!bridge.hasNavigationStackAPI)
			precondition(!bridge.hasGoToNavigationIndexAPI)
			precondition(bridge.performDevToolsAction(.showConsole, forTab: 1) == RI_UNSUPPORTED)
			let cap = bridge.capturePage(tab: 1, options: .fullPage) { _ in
				preconditionFailure("capture completion must not run when unsupported")
			}
			precondition(cap.status == RI_UNSUPPORTED)
			precondition(bridge.querySecurityInfo(forTab: 1).status == RI_UNSUPPORTED)
			precondition(bridge.queryNavigationStack(forTab: 1).status == RI_UNSUPPORTED)
			precondition(bridge.goToNavigationIndex(0, forTab: 1) == RI_UNSUPPORTED)
		}

		// 2. Missing capability flags must gate off each API even when struct_size is full.
		let noCapsHost = TestSDKHost(capabilities: UInt64(RI_CAP_DEVTOOLS_PANELS))
		noCapsHost.registerLiveTab(7)
		noCapsHost.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(bridge.hasDevToolsPanelsAPI)
			precondition(!bridge.hasPageCaptureAPI)
			precondition(!bridge.hasSecurityInfoAPI)
			precondition(!bridge.hasNavigationStackAPI)
			precondition(!bridge.hasGoToNavigationIndexAPI)
			precondition(bridge.performDevToolsAction(.showElements, forTab: 7) == RI_OK)
			precondition(bridge.querySecurityInfo(forTab: 7).status == RI_UNSUPPORTED)
			precondition(bridge.queryNavigationStack(forTab: 7).status == RI_UNSUPPORTED)
			precondition(bridge.goToNavigationIndex(1, forTab: 7) == RI_UNSUPPORTED)
		}

		// 3. Failed get_info must disable optional capability-gated APIs.
		let failedInfoHost = TestSDKHost(capabilities: allNewCapabilities)
		failedInfoHost.onGetInfo = { _ in RI_FAILED }
		failedInfoHost.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(bridge.reportedCapabilities == 0)
			precondition(!bridge.hasDevToolsPanelsAPI)
			precondition(!bridge.hasPageCaptureAPI)
			precondition(!bridge.hasSecurityInfoAPI)
			precondition(!bridge.hasNavigationStackAPI)
			precondition(!bridge.hasGoToNavigationIndexAPI)
		}
	}

	private static func testDevToolsActionsAndCaptureLifecycle() {
		let host = TestSDKHost(capabilities: allNewCapabilities)
		host.registerLiveTab(42)
		host.registerLiveTab(99)
		host.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)

			// Verify all 6 DevTools actions translate cleanly.
			for action in SDKDevToolsAction.allCases {
				precondition(bridge.performDevToolsAction(action, forTab: 42) == RI_OK)
			}
			precondition(host.devtoolsActionCalls.count == SDKDevToolsAction.allCases.count)
			precondition(host.devtoolsActionCalls.map(\.action) == SDKDevToolsAction.allCases.map(\.cValue))

			// Verify viewport clip capture options, deep-copy PNG delivery, and pending cleanup.
			var delivered: SDKCaptureResult?
			let clip = CGRect(x: 12, y: 24, width: 320, height: 180)
			let viewportOptions = SDKCaptureOptions.viewport(clipRect: clip)
			precondition(viewportOptions.makeCOptions().struct_size == UInt32(MemoryLayout<ri_capture_options>.size))
			let started = bridge.capturePage(tab: 42, options: viewportOptions) { result in
				delivered = result
			}
			precondition(started.status == RI_OK && started.requestID == 1)
			precondition(bridge.hasPendingCaptures)
			let recordedOpts = host.capturePageCalls.last!
			precondition(recordedOpts.mode == RI_CAPTURE_VIEWPORT)
			precondition(recordedOpts.clipX == 12 && recordedOpts.clipY == 24 && recordedOpts.clipWidth == 320 && recordedOpts.clipHeight == 180)

			var pngBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
			let pending = host.pendingCaptureCallbacks[0]
			pngBytes.withUnsafeMutableBufferPointer { buf in
				var cRes = ri_capture_result()
				cRes.struct_size = UInt32(MemoryLayout<ri_capture_result>.size)
				cRes.tab = pending.tab
				cRes.request_id = pending.requestID
				cRes.status = RI_OK
				cRes.png = UnsafePointer<UInt8>(buf.baseAddress)
				cRes.png_size = buf.count
				cRes.pixel_width = 640
				cRes.pixel_height = 360
				pending.callback(pending.context, &cRes)
			}
			for i in pngBytes.indices { pngBytes[i] = 0x00 }
			precondition(!bridge.hasPendingCaptures)
			precondition(delivered?.isSuccess == true)
			precondition(delivered?.pixelWidth == 640 && delivered?.pixelHeight == 360)
			precondition(delivered?.pngData == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

			// Portrait options + cancellation on tab close delivers RI_CANCELLED.
			var cancelledResult: SDKCaptureResult?
			let portraitStart = bridge.capturePage(
				tab: 99,
				options: .portrait(width: 390, height: 844, deviceScaleFactor: 2.0)
			) { result in
				cancelledResult = result
			}
			precondition(portraitStart.status == RI_OK)
			let portraitOpts = host.capturePageCalls.last!
			precondition(portraitOpts.mode == RI_CAPTURE_PORTRAIT && portraitOpts.portraitWidth == 390 && portraitOpts.portraitHeight == 844 && portraitOpts.deviceScaleFactor == 2.0)
			bridge.cancelPendingCaptures(forTab: 99)
			precondition(!bridge.hasPendingCaptures)
			precondition(cancelledResult?.status == RI_CANCELLED && cancelledResult?.tab == 99)

			// Immediate SDK failure cleans up pending capture without invoking completion.
			host.onTabCapturePage = { _, _, _ in RI_BUSY }
			let busy = bridge.capturePage(tab: 42, options: .fullPage) { _ in
				preconditionFailure("completion must not fire when tab_capture_page fails immediately")
			}
			precondition(busy.status == RI_BUSY && !bridge.hasPendingCaptures)
			host.onTabCapturePage = nil
		}
	}

	private static func testSecurityInfoAndNavigationStackTranslation() {
		let host = TestSDKHost(capabilities: allNewCapabilities)
		host.registerLiveTab(55)
		host.securityInfoByTab[55] = makeSampleSecurityInfo()
		host.navigationStackByTab[55] = makeSampleNavigationStack()
		host.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)

			let secRes = bridge.querySecurityInfo(forTab: 55)
			precondition(secRes.status == RI_OK)
			guard let info = secRes.info else {
				preconditionFailure("expected decoded SDKSecurityInfo")
			}
			precondition(info.state == .secure)
			precondition(!info.hasCertError && !info.hasMixedContent)
			precondition(info.certStatus == 0x1234)
			precondition(info.subjectName == "example.com")
			precondition(info.issuerName == "Example Root CA")
			precondition(info.validStart != nil && info.validExpiry != nil)
			precondition(info.derCertificates.count == 2)
			precondition(info.derCertificates[0] == Data([0x30, 0x82, 0x01, 0x0A]))
			precondition(info.derCertificates[1] == Data([0x30, 0x82, 0x02, 0x0B]))

			let stackRes = bridge.queryNavigationStack(forTab: 55)
			precondition(stackRes.status == RI_OK)
			guard let stack = stackRes.stack else {
				preconditionFailure("expected decoded SDKNavigationStack")
			}
			precondition(stack.currentIndex == 2 && stack.entries.count == 4)
			// Back entries must be most-recent-first: index 1 then index 0.
			precondition(stack.backEntries.map(\.index) == [1, 0])
			precondition(stack.backEntries[0].displayTitle == "swift.org")
			precondition(stack.backEntries[1].displayTitle == "Home")
			// Forward entries must be nearest-first: index 3.
			precondition(stack.forwardEntries.map(\.index) == [3])
			precondition(stack.forwardEntries[0].displayTitle == "Next Page")

			// Navigation index jump validates non-negative index and forwards valid indices.
			precondition(bridge.goToNavigationIndex(-1, forTab: 55) == RI_INVALID_ARGUMENT)
			precondition(bridge.goToNavigationIndex(1, forTab: 55) == RI_OK)
			precondition(host.navigationIndexCalls.count == 1 && host.navigationIndexCalls[0].tab == 55 && host.navigationIndexCalls[0].index == 1)
		}
	}

	private static func testShortcutsAndMenuWiring() {
		// 1. Shift+Cmd+2 parses as .capturePortion for both shifted "@" (real macOS event) and "2".
		let shiftedCaptureEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.command, .shift],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "@",
			charactersIgnoringModifiers: "@",
			isARepeat: false,
			keyCode: 19
		)!
		precondition(BrowserCommand(event: shiftedCaptureEvent) == .capturePortion, "Shift+Cmd+2 (shifted @) must parse as .capturePortion")

		let directCaptureEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.command, .shift],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "2",
			charactersIgnoringModifiers: "2",
			isARepeat: false,
			keyCode: 19
		)!
		precondition(BrowserCommand(event: directCaptureEvent) == .capturePortion, "Shift+Cmd+2 must parse as .capturePortion")

		// 2. Opt+Cmd+J -> .toggleConsole, Opt+Cmd+C -> .inspectElement.
		let consoleEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.command, .option],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "\u{2206}",
			charactersIgnoringModifiers: "j",
			isARepeat: false,
			keyCode: 38
		)!
		precondition(BrowserCommand(event: consoleEvent) == .toggleConsole, "Opt+Cmd+J must parse as .toggleConsole")

		let inspectEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.command, .option],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "\u{00E7}",
			charactersIgnoringModifiers: "c",
			isARepeat: false,
			keyCode: 8
		)!
		precondition(BrowserCommand(event: inspectEvent) == .inspectElement, "Opt+Cmd+C must parse as .inspectElement")

		// 3. Shortcut descriptors registered in BrowserPreferences.
		let ids = Set(BrowserPreferences.defaultShortcutDescriptors.map(\.id))
		precondition(ids.contains("capturePortion"))
		precondition(ids.contains("toggleConsole"))
		precondition(ids.contains("inspectElement"))
		precondition(BrowserPreferences.defaultShortcutDescriptors.first { $0.id == "capturePortion" }?.defaultBinding.displayString == "⇧⌘2")
		precondition(BrowserPreferences.defaultShortcutDescriptors.first { $0.id == "toggleConsole" }?.defaultBinding.displayString == "⌥⌘J")
		precondition(BrowserPreferences.defaultShortcutDescriptors.first { $0.id == "inspectElement" }?.defaultBinding.displayString == "⌥⌘C")
	}

	private static func testCoordinatorDefaultAndPluggableHooks() {
		let host = TestSDKHost(capabilities: allNewCapabilities)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// Mark the active profile ready (as Chromium does asynchronously after profile_open).
			let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
			host.emitProfileReady(profileHandle)

			// Open a live tab so activeAttachedHandle is valid.
			coordinator.openHistoryURL("https://example.com/page")
			let item = coordinator.activeItem!
			let tabHandle = coordinator.liveHandle(for: item.id)!
			precondition(coordinator.state.activeAttachedHandle == tabHandle)
			host.securityInfoByTab[tabHandle] = makeSampleSecurityInfo()
			host.navigationStackByTab[tabHandle] = makeSampleNavigationStack()

			// 1. Default stub-free hooks route directly through SDKBridge.
			coordinator.sidebarRefreshSiteControls()
			precondition(coordinator.sidebarView.model.snapshot.activeSecurityInfo?.state == .secure)
			precondition(coordinator.sidebarView.model.navigationStack().backEntries.map(\.index) == [1, 0])

			coordinator.perform(.toggleConsole)
			coordinator.perform(.inspectElement)
			precondition(host.devtoolsActionCalls.contains { $0.tab == tabHandle && $0.action == RI_DEVTOOLS_ACTION_SHOW_CONSOLE })
			precondition(host.devtoolsActionCalls.contains { $0.tab == tabHandle && $0.action == RI_DEVTOOLS_ACTION_INSPECT })

			coordinator.sidebarView.model.goToNavigationIndex(0)
			precondition(host.navigationIndexCalls.last?.tab == tabHandle && host.navigationIndexCalls.last?.index == 0)

			coordinator.sidebarView.model.emptyCacheAndHardReload()
			precondition(host.clearedSiteCacheCalls.contains { $0.origin == "https://example.com" })
			precondition(host.reloadedCalls.contains { $0.tab == tabHandle && $0.ignoreCache })

			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)

			// 2. File and View > Developer menus include the capture and DevTools commands.
			let mainMenu = coordinator.mainMenuController!.mainMenu
			let fileMenu = mainMenu.items.compactMap(\.submenu).first { $0.title == "File" }!
			let viewMenu = mainMenu.items.compactMap(\.submenu).first { $0.title == "View" }!
			let developerMenu = viewMenu.items.first { $0.title == "Developer" }!.submenu!
			let developerCommands = developerMenu.items.compactMap { $0.representedObject as? BrowserCommand }
			let fileCommands = fileMenu.items.compactMap { $0.representedObject as? BrowserCommand }
			precondition(developerCommands.contains(.toggleConsole))
			precondition(developerCommands.contains(.inspectElement))
			precondition(developerCommands.contains(.showNetworkInspector))
			precondition(developerCommands.contains(.viewSource))
			precondition(fileCommands.contains(.capturePortion))
			precondition(fileCommands.contains(.capturePortrait))

			// 3. Pluggable downstream hooks intercept cleanly without redeclaring coordinator methods.
			var toggleHookCalled = false
			var startPortionCalled = false
			var captureHookArgs: (SDKCaptureMode, CGRect?)?
			var certPanelInfo: SDKSecurityInfo?
			var refreshHookCalls = 0
			var stopHookCalled = false
			var escapeConsumed = false

			coordinator.developerModeStateProvider = { true }
			coordinator.onDeveloperModeRefresh = { refreshHookCalls += 1 }
			coordinator.onToggleDeveloperMode = { toggleHookCalled = true }
			coordinator.onStartCapturePortion = { startPortionCalled = true }
			coordinator.onCapturePage = { mode, rect in captureHookArgs = (mode, rect) }
			coordinator.onShowCertificatePanel = { info in certPanelInfo = info }
			coordinator.onEscapeKey = {
				escapeConsumed = true
				return true
			}
			coordinator.onStopHooks.append { stopHookCalled = true }

			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(toggleHookCalled)

			coordinator.perform(.capturePortion)
			precondition(startPortionCalled)

			coordinator.sidebarView.model.capturePage(.fullPage)
			precondition(captureHookArgs?.0 == .fullPage && captureHookArgs?.1 == nil)

			coordinator.sidebarView.model.showCertificatePanel()
			precondition(certPanelInfo?.subjectName == "example.com")

			precondition(coordinator.handleEscapeKey() && escapeConsumed)

			coordinator.refresh()
			precondition(refreshHookCalls >= 1)
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)

			coordinator.stop()
			precondition(stopHookCalled)
			precondition(coordinator.onStartCapturePortion == nil && coordinator.onEscapeKey == nil)
		}
	}
}
