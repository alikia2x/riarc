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

	private static func makeFullMockAPI(capabilities: UInt64) -> ri_api_v2 {
		MockSDKState.reset(capabilities: capabilities)
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.get_info = { info in
			guard let info else { return RI_INVALID_ARGUMENT }
			if MockSDKState.failGetInfo {
				return RI_FAILED
			}
			info.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			info.pointee.api_version = RI_API_VERSION_2
			info.pointee.capabilities = MockSDKState.capabilities
			return RI_OK
		}
		api.set_event_callback = { callback, context in
			MockSDKState.eventCallback = callback
			MockSDKState.eventContext = context
			return RI_OK
		}
		api.profile_open = { _, out in
			MockSDKState.nextHandle += 1
			let handle = MockSDKState.nextHandle
			out?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.tab_create = { _, _, out in
			MockSDKState.nextHandle += 1
			out?.pointee = MockSDKState.nextHandle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		api.tab_navigate = { _, _ in RI_OK }
		api.tab_reload = { tab, ignoreCache in
			MockSDKState.reloads.append((tab: tab, ignoreCache: ignoreCache != 0))
			return RI_OK
		}
		api.omnibar_open = { _, _, _, out in
			MockSDKState.nextHandle += 1
			out?.pointee = MockSDKState.nextHandle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_query = { _, _, _, _, _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_accept = { _, _, _, _, _ in RI_OK }
		api.profile_clear_site_cache = { _, origin in
			MockSDKState.clearedCacheOrigins.append(origin.map { String(cString: $0) } ?? "")
			return RI_OK
		}
		api.profile_clear_site_cookies = { _, _ in RI_OK }
		api.tab_devtools_action = { tab, action in
			MockSDKState.devtoolsActions.append((tab: tab, action: action))
			return RI_OK
		}
		api.tab_capture_page = { tab, requestID, optionsPtr, callback, context in
			guard let optionsPtr, let callback else { return RI_INVALID_ARGUMENT }
			MockSDKState.capturedOptions.append((tab: tab, requestID: requestID, options: optionsPtr.pointee))
			if MockSDKState.captureStartStatus != RI_OK {
				return MockSDKState.captureStartStatus
			}
			MockSDKState.pendingCaptureCallbacks.append((tab: tab, requestID: requestID, callback: callback, context: context))
			return RI_OK
		}
		api.tab_get_security_info = { tab, callback, context in
			MockSDKState.securityQueries.append(tab)
			guard let callback else { return RI_INVALID_ARGUMENT }
			var subjectBytes = Array("example.com\0".utf8)
			var issuerBytes = Array("Example Root CA\0".utf8)
			var derLeaf: [UInt8] = [0x30, 0x82, 0x01, 0x0A]
			var derInter: [UInt8] = [0x30, 0x82, 0x02, 0x0B]
			subjectBytes.withUnsafeMutableBufferPointer { subjBuf in
				issuerBytes.withUnsafeMutableBufferPointer { issBuf in
					derLeaf.withUnsafeMutableBufferPointer { leafBuf in
						derInter.withUnsafeMutableBufferPointer { interBuf in
							let certs = [
								ri_der_certificate(der: leafBuf.baseAddress, der_size: leafBuf.count),
								ri_der_certificate(der: interBuf.baseAddress, der_size: interBuf.count)
							]
							certs.withUnsafeBufferPointer { certsBuf in
								var info = ri_security_info()
								info.struct_size = UInt32(MemoryLayout<ri_security_info>.size)
								info.state = MockSDKState.securityState
								info.has_cert_error = MockSDKState.securityHasCertError ? 1 : 0
								info.has_mixed_content = MockSDKState.securityHasMixedContent ? 1 : 0
								info.cert_status = 0x1234
								info.subject_name = UnsafePointer<CChar>(OpaquePointer(subjBuf.baseAddress))
								info.issuer_name = UnsafePointer<CChar>(OpaquePointer(issBuf.baseAddress))
								info.valid_start_us = 1_700_000_000_000_000
								info.valid_expiry_us = 1_800_000_000_000_000
								info.certificates = certsBuf.baseAddress
								info.cert_count = certsBuf.count
								callback(context, &info)
							}
						}
					}
				}
			}
			// Mutate stack buffers after callback to prove Swift bridge copied them.
			for i in subjectBytes.indices { subjectBytes[i] = 0x58 }
			for i in derLeaf.indices { derLeaf[i] = 0xFF }
			return RI_OK
		}
		api.tab_get_navigation_stack = { tab, callback, context in
			MockSDKState.navStackQueries.append(tab)
			guard let callback else { return RI_INVALID_ARGUMENT }
			var t0 = Array("Home\0".utf8)
			var u0 = Array("https://example.com/\0".utf8)
			var t1 = Array("\0".utf8)
			var u1 = Array("https://www.swift.org/docs\0".utf8)
			var t2 = Array("Current\0".utf8)
			var u2 = Array("https://riarc.dev/guide\0".utf8)
			var t3 = Array("Next Page\0".utf8)
			var u3 = Array("https://riarc.dev/next\0".utf8)
			t0.withUnsafeMutableBufferPointer { t0b in
				u0.withUnsafeMutableBufferPointer { u0b in
					t1.withUnsafeMutableBufferPointer { t1b in
						u1.withUnsafeMutableBufferPointer { u1b in
							t2.withUnsafeMutableBufferPointer { t2b in
								u2.withUnsafeMutableBufferPointer { u2b in
									t3.withUnsafeMutableBufferPointer { t3b in
										u3.withUnsafeMutableBufferPointer { u3b in
											let entries = [
												ri_navigation_entry(
													index: 0,
													title: UnsafePointer<CChar>(OpaquePointer(t0b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u0b.baseAddress))
												),
												ri_navigation_entry(
													index: 1,
													title: UnsafePointer<CChar>(OpaquePointer(t1b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u1b.baseAddress))
												),
												ri_navigation_entry(
													index: 2,
													title: UnsafePointer<CChar>(OpaquePointer(t2b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u2b.baseAddress))
												),
												ri_navigation_entry(
													index: 3,
													title: UnsafePointer<CChar>(OpaquePointer(t3b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u3b.baseAddress))
												)
											]
											entries.withUnsafeBufferPointer { entriesBuf in
												var stack = ri_navigation_stack()
												stack.struct_size = UInt32(MemoryLayout<ri_navigation_stack>.size)
												stack.current_index = 2
												stack.entries = entriesBuf.baseAddress
												stack.entry_count = entriesBuf.count
												callback(context, &stack)
											}
										}
									}
								}
							}
						}
					}
				}
			}
			for i in t0.indices { t0[i] = 0x5A }
			for i in u0.indices { u0[i] = 0x5A }
			return RI_OK
		}
		api.tab_go_to_navigation_index = { tab, index in
			MockSDKState.navJumps.append((tab: tab, index: index))
			return RI_OK
		}
		return api
	}

	private static let allNewCapabilities: UInt64 =
		UInt64(RI_CAP_DEVTOOLS_PANELS)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_SECURITY_INFO)
		| UInt64(RI_CAP_NAVIGATION_STACK)

	private static func testStructSizeAndCapabilityGuards() {
		// 1. Truncated struct_size at profile_clear_site_cookies must gate off all 5 new v2 APIs.
		var truncated = makeFullMockAPI(capabilities: allNewCapabilities)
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

		withUnsafePointer(to: &truncated) { ptr in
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
		var noCaps = makeFullMockAPI(capabilities: UInt64(RI_CAP_DEVTOOLS_PANELS))
		withUnsafePointer(to: &noCaps) { ptr in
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
		var failedInfo = makeFullMockAPI(capabilities: allNewCapabilities)
		MockSDKState.failGetInfo = true
		withUnsafePointer(to: &failedInfo) { ptr in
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
		var api = makeFullMockAPI(capabilities: allNewCapabilities)
		withUnsafePointer(to: &api) { ptr in
			let bridge = SDKBridge(api: ptr)

			// Verify all 6 DevTools actions translate cleanly.
			for action in SDKDevToolsAction.allCases {
				precondition(bridge.performDevToolsAction(action, forTab: 42) == RI_OK)
			}
			precondition(MockSDKState.devtoolsActions.count == SDKDevToolsAction.allCases.count)
			precondition(MockSDKState.devtoolsActions.map(\.action) == SDKDevToolsAction.allCases.map(\.cValue))

			// Verify viewport clip capture options, deep-copy PNG delivery, and pending cleanup.
			var delivered: SDKCaptureResult?
			let clip = CGRect(x: 12, y: 24, width: 320, height: 180)
			let started = bridge.capturePage(tab: 42, options: .viewport(clipRect: clip)) { result in
				delivered = result
			}
			precondition(started.status == RI_OK && started.requestID == 1)
			precondition(bridge.hasPendingCaptures)
			let recordedOpts = MockSDKState.capturedOptions.last!.options
			precondition(recordedOpts.struct_size == UInt32(MemoryLayout<ri_capture_options>.size))
			precondition(recordedOpts.mode == RI_CAPTURE_VIEWPORT)
			precondition(recordedOpts.clip_x == 12 && recordedOpts.clip_y == 24 && recordedOpts.clip_width == 320 && recordedOpts.clip_height == 180)

			var pngBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
			let pending = MockSDKState.pendingCaptureCallbacks.removeFirst()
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
			let portraitOpts = MockSDKState.capturedOptions.last!.options
			precondition(portraitOpts.mode == RI_CAPTURE_PORTRAIT && portraitOpts.portrait_width == 390 && portraitOpts.portrait_height == 844 && portraitOpts.device_scale_factor == 2.0)
			bridge.cancelPendingCaptures(forTab: 99)
			precondition(!bridge.hasPendingCaptures)
			precondition(cancelledResult?.status == RI_CANCELLED && cancelledResult?.tab == 99)

			// Immediate SDK failure cleans up pending capture without invoking completion.
			MockSDKState.captureStartStatus = RI_BUSY
			let busy = bridge.capturePage(tab: 42, options: .fullPage) { _ in
				preconditionFailure("completion must not fire when tab_capture_page fails immediately")
			}
			precondition(busy.status == RI_BUSY && !bridge.hasPendingCaptures)
			MockSDKState.captureStartStatus = RI_OK
		}
	}

	private static func testSecurityInfoAndNavigationStackTranslation() {
		var api = makeFullMockAPI(capabilities: allNewCapabilities)
		MockSDKState.securityState = RI_SECURITY_STATE_SECURE
		withUnsafePointer(to: &api) { ptr in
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
			precondition(MockSDKState.navJumps.count == 1 && MockSDKState.navJumps[0].tab == 55 && MockSDKState.navJumps[0].index == 1)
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
		var api = makeFullMockAPI(capabilities: allNewCapabilities)
		MockSDKState.securityState = RI_SECURITY_STATE_SECURE
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// Mark the active profile ready (as Chromium does asynchronously after profile_open).
			let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
			var readyEvent = ri_event()
			readyEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
			readyEvent.type = RI_PROFILE_READY
			readyEvent.profile = profileHandle
			MockSDKState.eventCallback?(MockSDKState.eventContext, &readyEvent)

			// Open a live tab so activeAttachedHandle is valid.
			coordinator.openHistoryURL("https://example.com/page")
			let item = coordinator.activeItem!
			let tabHandle = coordinator.liveHandle(for: item.id)!
			precondition(coordinator.state.activeAttachedHandle == tabHandle)

			// 1. Default stub-free hooks route directly through SDKBridge.
			coordinator.sidebarRefreshSiteControls()
			precondition(coordinator.sidebarView.model.snapshot.activeSecurityInfo?.state == .secure)
			precondition(coordinator.sidebarView.model.navigationStack().backEntries.map(\.index) == [1, 0])

			coordinator.perform(.toggleConsole)
			coordinator.perform(.inspectElement)
			precondition(MockSDKState.devtoolsActions.contains { $0.tab == tabHandle && $0.action == RI_DEVTOOLS_ACTION_SHOW_CONSOLE })
			precondition(MockSDKState.devtoolsActions.contains { $0.tab == tabHandle && $0.action == RI_DEVTOOLS_ACTION_INSPECT })

			coordinator.sidebarView.model.goToNavigationIndex(0)
			precondition(MockSDKState.navJumps.last?.tab == tabHandle && MockSDKState.navJumps.last?.index == 0)

			coordinator.sidebarView.model.emptyCacheAndHardReload()
			precondition(MockSDKState.clearedCacheOrigins.contains("https://example.com"))
			precondition(MockSDKState.reloads.contains { $0.tab == tabHandle && $0.ignoreCache })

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

private enum MockSDKState {
	static var capabilities: UInt64 = 0
	static var failGetInfo = false
	static var nextHandle: ri_handle = 100
	static var eventCallback: ri_event_callback?
	static var eventContext: UnsafeMutableRawPointer?
	static var devtoolsActions: [(tab: ri_handle, action: ri_devtools_action)] = []
	static var capturedOptions: [(tab: ri_handle, requestID: UInt64, options: ri_capture_options)] = []
	static var pendingCaptureCallbacks: [(tab: ri_handle, requestID: UInt64, callback: ri_capture_callback, context: UnsafeMutableRawPointer?)] = []
	static var captureStartStatus: ri_status = RI_OK
	static var securityQueries: [ri_handle] = []
	static var securityState: ri_security_state = RI_SECURITY_STATE_SECURE
	static var securityHasCertError = false
	static var securityHasMixedContent = false
	static var navStackQueries: [ri_handle] = []
	static var navJumps: [(tab: ri_handle, index: Int32)] = []
	static var reloads: [(tab: ri_handle, ignoreCache: Bool)] = []
	static var clearedCacheOrigins: [String] = []

	static func reset(capabilities: UInt64) {
		self.capabilities = capabilities
		self.failGetInfo = false
		self.nextHandle = 100
		self.eventCallback = nil
		self.eventContext = nil
		self.devtoolsActions = []
		self.capturedOptions = []
		self.pendingCaptureCallbacks = []
		self.captureStartStatus = RI_OK
		self.securityQueries = []
		self.securityState = RI_SECURITY_STATE_SECURE
		self.securityHasCertError = false
		self.securityHasMixedContent = false
		self.navStackQueries = []
		self.navJumps = []
		self.reloads = []
		self.clearedCacheOrigins = []
	}
}
