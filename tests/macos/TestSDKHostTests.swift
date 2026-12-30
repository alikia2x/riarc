import AppKit
import Foundation

enum TestSDKHostTests {
	static func runAll() {
		testAllAPIV2EndpointsArePopulated()
		testScopedIsolationAndNestedHostRestoration()
		testProfileTabAndWindowHostCallRecording()
		testExtendedEndpointGroupsAndMarshaling()
		testEventDeliveryAndCoordinatorIntegration()
	}

	private static func testAllAPIV2EndpointsArePopulated() {
		let host = TestSDKHost(capabilities: TestSDKHost.allCapabilities)
		host.withAPI { apiPtr in
			let api = apiPtr.pointee
			precondition(api.struct_size == UInt32(MemoryLayout<ri_api_v2>.size))
			precondition(api.api_version == RI_API_VERSION_2)

			let firstPointerOffset = MemoryLayout<ri_api_v2>.offset(of: \.get_info)!
			let pointerStride = MemoryLayout<UInt>.stride
			let pointerBytes = MemoryLayout<ri_api_v2>.size - firstPointerOffset
			precondition(
				pointerBytes % pointerStride == 0,
				"ri_api_v2 function-pointer region must be pointer-aligned"
			)
			let expectedEndpointCount = pointerBytes / pointerStride

			// 1. Reflection check: catches any newly added nil function pointer by exact C field name.
			var populatedEndpoints = 0
			var missingEndpoints: [String] = []
			for child in Mirror(reflecting: api).children {
				guard let label = child.label else { continue }
				if label == "struct_size" || label == "api_version" { continue }
				let optionalMirror = Mirror(reflecting: child.value)
				precondition(
					optionalMirror.displayStyle == .optional,
					"Unexpected non-optional ri_api_v2 field: \(label)"
				)
				if optionalMirror.children.isEmpty {
					missingEndpoints.append(label)
				} else {
					populatedEndpoints += 1
				}
			}
			precondition(
				missingEndpoints.isEmpty,
				"TestSDKHost.makeAPI() left \(missingEndpoints.count) ri_api_v2 endpoint(s) nil: \(missingEndpoints.joined(separator: ", "))"
			)
			precondition(
				populatedEndpoints == expectedEndpointCount,
				"Mirrored endpoint count (\(populatedEndpoints)) must match ri_api_v2 slot count (\(expectedEndpointCount))"
			)
			precondition(
				populatedEndpoints >= 118,
				"Expected at least 118 ri_api_v2 endpoints, found \(populatedEndpoints)"
			)

			// 2. Raw slot scan: verifies every 8-byte function pointer slot in struct memory is non-zero.
			let rawBase = UnsafeRawPointer(apiPtr)
			for slotIndex in 0..<expectedEndpointCount {
				let rawAddress = rawBase.load(fromByteOffset: firstPointerOffset + slotIndex * pointerStride, as: UInt.self)
				precondition(rawAddress != 0, "ri_api_v2 function pointer slot #\(slotIndex) is NULL")
			}
		}
	}

	private static func testScopedIsolationAndNestedHostRestoration() {
		precondition(TestSDKHost.current == nil, "no host should be active before withAPI")
		let outer = TestSDKHost(initialHandle: 10)
		let inner = TestSDKHost(initialHandle: 500)

		outer.withAPI { outerAPI in
			precondition(TestSDKHost.current === outer)
			var outerProfile: ri_handle = 0
			let status = outerAPI.pointee.profile_open?("outer", &outerProfile)
			precondition(status == RI_OK && outerProfile == 10)

			inner.withAPI { innerAPI in
				precondition(TestSDKHost.current === inner)
				var innerProfile: ri_handle = 0
				let innerStatus = innerAPI.pointee.profile_open?("inner", &innerProfile)
				precondition(innerStatus == RI_OK && innerProfile == 500)
				precondition(inner.openedProfiles.map(\.key) == ["inner"])
			}

			precondition(TestSDKHost.current === outer, "outer host must be restored after nested scope")
			precondition(outer.openedProfiles.map(\.key) == ["outer"])
		}

		precondition(TestSDKHost.current == nil, "active host must clear after withAPI exits")
		precondition(outer.openProfiles == [10] && inner.openProfiles == [500])
	}

	private static func testProfileTabAndWindowHostCallRecording() {
		let host = TestSDKHost()
		host.withAPI { api in
			var profile: ri_handle = 0
			precondition(api.pointee.profile_open?("personal", &profile) == RI_OK)

			var tab: ri_handle = 0
			precondition(api.pointee.tab_create?(profile, "https://example.com", &tab) == RI_OK)
			precondition(host.liveTabs == [tab])
			precondition(host.createdTabs == [TestSDKHost.CreatedTab(profile: profile, url: "https://example.com", handle: tab)])

			// Profile close must reject with RI_BUSY while tabs remain live.
			precondition(api.pointee.profile_close?(profile) == RI_BUSY)

			let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
			let containerPtr = Unmanaged.passUnretained(container).toOpaque()
			precondition(api.pointee.tab_attach?(tab, containerPtr) == RI_OK)
			precondition(host.attachedTabs == [tab] && host.viewsByTab[tab]?.superview === container)
			precondition(api.pointee.tab_set_visible?(tab, 0) == RI_OK)
			precondition(host.viewsByTab[tab]?.isHidden == true)

			var windowHandle: ri_handle = 0
			precondition(api.pointee.window_register?(profile, nil, &windowHandle) == RI_OK)
			precondition(api.pointee.window_set_active?(windowHandle, 1) == RI_OK)
			let synced = [tab]
			synced.withUnsafeBufferPointer { buf in
				precondition(api.pointee.window_sync_tabs?(windowHandle, buf.baseAddress, buf.count, tab) == RI_OK)
			}
			precondition(host.windowSyncCalls == [TestSDKHost.WindowSyncCall(window: windowHandle, tabs: [tab], activeTab: tab)])
			precondition(api.pointee.window_unregister?(windowHandle) == RI_OK)

			precondition(api.pointee.tab_navigate?(tab, "https://example.com/next") == RI_OK)
			precondition(api.pointee.tab_reload?(tab, 1) == RI_OK)
			precondition(host.navigatedCalls == [TestSDKHost.NavigationCall(tab: tab, url: "https://example.com/next")])
			precondition(host.reloadedCalls == [TestSDKHost.ReloadCall(tab: tab, ignoreCache: true)])

			precondition(api.pointee.tab_detach?(tab) == RI_OK)
			precondition(api.pointee.tab_close?(tab) == RI_OK)
			precondition(api.pointee.tab_close?(tab) == RI_INVALID_HANDLE)
			precondition(api.pointee.profile_close?(profile) == RI_OK)
		}
	}

	private static func testExtendedEndpointGroupsAndMarshaling() {
		let host = TestSDKHost(capabilities: TestSDKHost.allCapabilities)
		host.engineName = "chromium"
		host.engineVersion = "138.0.7204.50"
		host.engineRevision = "abc12345"

		host.withAPI { api in
			let bridge = SDKBridge(api: api)
			defer { bridge.invalidate() }

			// Engine/version info
			let versionInfo = AppVersionInfo.resolve(api: api)
			precondition(versionInfo.engineName == "Chromium")
			precondition(versionInfo.chromiumVersion == "138.0.7204.50")
			precondition(versionInfo.chromiumRevision == "abc12345")

			var profile: ri_handle = 0
			var tab: ri_handle = 0
			precondition(api.pointee.profile_open?("extended", &profile) == RI_OK)
			precondition(api.pointee.tab_create?(profile, "https://example.com/", &tab) == RI_OK)

			// Find in page
			precondition("needle".withCString { api.pointee.tab_find?(tab, $0, 1, 1, 0) } == RI_OK)
			precondition(api.pointee.tab_stop_find?(tab, 1) == RI_OK)
			precondition(host.findCalls == [TestSDKHost.FindCall(tab: tab, query: "needle", forward: true, matchCase: true, findNext: false)])
			precondition(host.stopFindCalls == [TestSDKHost.StopFindCall(tab: tab, clearSelection: true)])

			// Downloads & download prefs
			precondition(api.pointee.download_pause?(7) == RI_OK)
			precondition(api.pointee.download_resume?(7) == RI_OK)
			precondition(api.pointee.download_cancel?(7) == RI_OK)
			precondition(host.pausedDownloads == [7] && host.resumedDownloads == [7] && host.cancelledDownloads == [7])

			host.defaultDownloadPrefs = TestSDKHost.DownloadPrefs(directory: "/tmp/default-dl", promptForDownload: false)
			precondition(bridge.getDownloadPrefs(forProfile: profile) == SDKDownloadPrefs(directory: "/tmp/default-dl", promptForDownload: false))
			precondition(bridge.setDownloadPrefs(forProfile: profile, downloadDir: "/tmp/custom-dl", promptForDownload: 1) == RI_OK)
			precondition(bridge.getDownloadPrefs(forProfile: profile) == SDKDownloadPrefs(directory: "/tmp/custom-dl", promptForDownload: true))
			precondition(bridge.setDownloadPrefs(forProfile: profile, downloadDir: "", promptForDownload: -1) == RI_OK)
			precondition(bridge.getDownloadPrefs(forProfile: profile) == SDKDownloadPrefs(directory: "/tmp/default-dl", promptForDownload: true))

			// DevTools, JS eval, context menu, renderer wait
			precondition(api.pointee.tab_show_devtools?(tab, 1) == RI_OK)
			var isDevToolsOpen: Int32 = 0
			precondition(api.pointee.tab_is_devtools_open?(tab, &isDevToolsOpen) == RI_OK && isDevToolsOpen == 1)
			precondition(api.pointee.tab_inspect_element_at?(tab, 12, 34) == RI_OK)
			precondition(bridge.performDevToolsAction(.showConsole, forTab: tab) == RI_OK)
			precondition(bridge.focusDevTools(forTab: tab) == RI_OK)
			precondition(bridge.setDevToolsDockSide(.bottom, forTab: tab) == RI_OK)
			precondition(bridge.executeDevToolsEditCommand("copy", forTab: tab) == RI_OK)
			precondition(host.showDevToolsCalls == [TestSDKHost.ShowDevToolsCall(tab: tab, detached: true)])
			precondition(host.inspectElementCalls == [TestSDKHost.InspectElementCall(tab: tab, x: 12, y: 34)])
			precondition(host.devtoolsActionCalls == [TestSDKHost.DevToolsActionCall(tab: tab, action: RI_DEVTOOLS_ACTION_SHOW_CONSOLE)])
			precondition(host.devtoolsFocusedTabs == [tab])
			precondition(host.devtoolsDockSideCalls == [TestSDKHost.DevToolsDockSideCall(tab: tab, dockSide: RI_DEVTOOLS_DOCK_BOTTOM)])
			precondition(host.devtoolsEditCommands == [TestSDKHost.EditCommandCall(tab: tab, command: "copy")])

			precondition("1+1".withCString { api.pointee.tab_evaluate_javascript?(tab, 99, $0) } == RI_OK)
			precondition(host.evaluateJavaScriptCalls == [TestSDKHost.EvaluateJavaScriptCall(tab: tab, requestID: 99, script: "1+1")])
			var outMenuTab: ri_handle = 42
			precondition(api.pointee.tab_context_menu_execute?(tab, 55, RI_CONTEXT_ACTION_COPY, 0, &outMenuTab) == RI_OK && outMenuTab == 0)
			precondition(api.pointee.tab_context_menu_dismiss?(tab, 56) == RI_OK)
			precondition(api.pointee.tab_wait_for_renderer?(tab) == RI_OK)
			precondition(host.contextMenuExecuteCalls == [TestSDKHost.ContextMenuExecuteCall(tab: tab, requestID: 55, action: RI_CONTEXT_ACTION_COPY, dynamicCommandID: 0)])
			precondition(host.contextMenuDismissCalls == [TestSDKHost.ContextMenuDismissCall(tab: tab, requestID: 56)])
			precondition(host.waitForRendererTabs == [tab])

			// Capture + cancel
			var capturedResult: SDKCaptureResult?
			let captureReq = bridge.capturePage(tab: tab, options: .viewport()) { capturedResult = $0 }
			precondition(captureReq.status == RI_OK && host.pendingCaptureCallbacks.count == 1)
			let fakePNG = Data([0x89, 0x50, 0x4E, 0x47])
			host.completeCapture(host.pendingCaptureCallbacks[0], status: RI_OK, pngData: fakePNG, pixelWidth: 16, pixelHeight: 16)
			precondition(capturedResult?.isSuccess == true && capturedResult?.pngData == fakePNG && capturedResult?.pixelWidth == 16)

			let cancelledReq = bridge.capturePage(tab: tab, options: .fullPage) { _ in }
			precondition(cancelledReq.status == RI_OK)
			precondition(bridge.cancelCapture(forTab: tab, requestID: cancelledReq.requestID) == RI_OK)
			precondition(host.cancelCaptureCalls.last == TestSDKHost.CancelCaptureCall(tab: tab, requestID: cancelledReq.requestID))

			// Security info, navigation stack, theme color
			host.securityInfoByTab[tab] = SDKSecurityInfo(
				state: .secure,
				subjectName: "example.com",
				issuerName: "Example CA",
				derCertificates: [Data([0x30, 0x82, 0x01])]
			)
			let queriedSec = bridge.securityInfo(forTab: tab)
			precondition(queriedSec?.state == .secure && queriedSec?.subjectName == "example.com" && queriedSec?.derCertificates.count == 1)

			host.navigationStackByTab[tab] = SDKNavigationStack(
				currentIndex: 1,
				entries: [
					SDKNavigationEntry(index: 0, title: "Home", url: "https://example.com/"),
					SDKNavigationEntry(index: 1, title: "Docs", url: "https://example.com/docs")
				]
			)
			let stack = bridge.navigationStack(forTab: tab)
			precondition(stack.currentIndex == 1 && stack.entries.count == 2 && stack.backEntries.first?.url == "https://example.com/")
			precondition(bridge.goToNavigationIndex(0, forTab: tab) == RI_OK)
			precondition(host.navigationIndexCalls == [TestSDKHost.NavigationIndexCall(tab: tab, index: 0)])

			var theme = ri_theme_color()
			theme.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
			theme.has_color = 1
			theme.r = 0x12
			theme.g = 0x34
			theme.b = 0x56
			theme.a = 0xFF
			host.themeColorByTab[tab] = theme
			let queriedTheme = bridge.queryThemeColor(forTab: tab).color
			precondition(queriedTheme == SDKThemeColor(hasColor: true, r: 0x12, g: 0x34, b: 0x56, a: 0xFF))

			// Site permissions & browsing data/history clearing
			var permSetting = RI_SITE_PERMISSION_BLOCK
			precondition("https://example.com".withCString { api.pointee.profile_get_site_permission?(profile, $0, RI_PERMISSION_GEOLOCATION, &permSetting) } == RI_OK)
			precondition(permSetting == RI_SITE_PERMISSION_ASK)
			precondition("https://example.com".withCString { api.pointee.profile_set_site_permission?(profile, $0, RI_PERMISSION_GEOLOCATION, RI_SITE_PERMISSION_ALLOW) } == RI_OK)
			precondition("https://example.com".withCString { api.pointee.profile_get_site_permission?(profile, $0, RI_PERMISSION_GEOLOCATION, &permSetting) } == RI_OK)
			precondition(permSetting == RI_SITE_PERMISSION_ALLOW)
			precondition("https://example.com".withCString { api.pointee.profile_clear_site_data?(profile, $0) } == RI_OK)
			precondition("https://example.com".withCString { api.pointee.profile_clear_site_cache?(profile, $0) } == RI_OK)
			precondition("https://example.com".withCString { api.pointee.profile_clear_site_cookies?(profile, $0) } == RI_OK)
			precondition("https://example.com/old".withCString { api.pointee.profile_delete_history_url?(profile, $0) } == RI_OK)
			precondition(api.pointee.profile_clear_history?(profile) == RI_OK)
			precondition(host.clearedSiteDataCalls.count == 1 && host.clearedSiteCacheCalls.count == 1 && host.clearedSiteCookiesCalls.count == 1)
			precondition(host.deletedHistoryURLCalls == [TestSDKHost.DeleteHistoryURLCall(profile: profile, url: "https://example.com/old")])
			precondition(host.clearedHistoryProfiles == [profile])

			// Extensions, popups, action menus & commands
			let sampleExt = SDKExtensionInfo(
				id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
				name: "Sample Ext",
				version: "1.0.0",
				flags: [.enabled, .pinned, .canPin, .hasPopup],
				pinnedIndex: 0,
				siteAccess: .onSite,
				iconPNGData: fakePNG
			)
			host.extensionsByProfile[profile] = [sampleExt]
			let listedExts = bridge.listExtensions(profile: profile, tab: tab)
			precondition(listedExts.status == RI_OK && listedExts.extensions == [sampleExt])
			precondition(bridge.setExtensionPinned(profile: profile, extensionID: sampleExt.id, pinned: false) == RI_OK)
			precondition(bridge.movePinnedExtension(profile: profile, extensionID: sampleExt.id, targetIndex: 2) == RI_OK)
			precondition(bridge.setExtensionEnabled(profile: profile, extensionID: sampleExt.id, enabled: false) == RI_OK)
			precondition(bridge.uninstallExtension(profile: profile, extensionID: sampleExt.id, showPrompt: true) == RI_OK)
			precondition(bridge.installUnpackedExtension(profile: profile, directoryPath: "/tmp/ext") == RI_OK)
			precondition(bridge.installCrxExtension(profile: profile, crxPath: "/tmp/ext.crx") == RI_OK)
			host.onInvokeExtensionAction = { _ in (popup: 777, status: RI_OK) }
			let invoked = bridge.invokeExtensionAction(tab: tab, extensionID: sampleExt.id)
			precondition(invoked.status == RI_OK && invoked.popup == 777)

			let popupHostView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
			precondition(bridge.attachExtensionPopup(777, to: popupHostView) == RI_OK)
			precondition(bridge.focusExtensionPopup(777) == RI_OK)
			precondition(bridge.inspectExtensionPopup(777) == RI_OK)
			precondition(bridge.detachExtensionPopup(777) == RI_OK)
			precondition(bridge.closeExtensionPopup(777) == RI_OK)
			precondition(host.extensionPopupAttachCalls.count == 1 && host.extensionPopupCloseCalls == [777])

			let actionMenu = SDKExtensionActionMenuSnapshot(
				requestID: 404,
				extensionID: sampleExt.id,
				items: [
					SDKDynamicMenuItem(
						commandID: 1,
						type: .submenu,
						label: "Tools",
						children: [
							SDKDynamicMenuItem(commandID: 2, type: .command, label: "Run", iconPNGData: fakePNG)
						]
					)
				]
			)
			host.extensionActionMenus[sampleExt.id] = actionMenu
			let queriedMenu = bridge.queryExtensionActionMenu(tab: tab, extensionID: sampleExt.id)
			precondition(queriedMenu.status == RI_OK && queriedMenu.menu == actionMenu)
			precondition(bridge.executeExtensionActionMenu(requestID: 404, commandID: 2) == RI_OK)
			precondition(bridge.dismissExtensionActionMenu(requestID: 404) == RI_OK)

			let sampleCmd = SDKExtensionCommand(
				extensionID: sampleExt.id,
				commandName: "toggle_feature",
				description: "Toggle",
				shortcut: "Command+Shift+K",
				keyCode: 0x4B,
				modifiers: UInt32(RI_KEY_MOD_COMMAND | RI_KEY_MOD_SHIFT)
			)
			host.extensionCommandsByProfile[profile] = [sampleCmd]
			let listedCmds = bridge.listExtensionCommands(profile: profile)
			precondition(listedCmds.status == RI_OK && listedCmds.commands == [sampleCmd])
			precondition(bridge.dispatchExtensionCommand(profile: profile, window: 1, extensionID: sampleExt.id, commandName: "toggle_feature") == RI_OK)
			host.defaultAcceleratorHandled = true
			let accel = bridge.dispatchExtensionAccelerator(profile: profile, window: 1, keyCode: 0x4B, modifiers: UInt32(RI_KEY_MOD_COMMAND))
			precondition(accel.status == RI_OK && accel.handled)

			// All 7 browser import endpoints with autoCompleteImports
			host.autoCompleteImports = true
			var completedImports = 0
			precondition(bridge.importHistory(profile: profile, requestID: 1, entries: [ImportedHistoryEntry(url: "https://a.example", title: "A", visitTimeUS: 10)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importFavicons(profile: profile, requestID: 2, entries: [ImportedFaviconEntry(pageURL: "https://a.example", iconURL: nil, imageBytes: fakePNG)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importExtensions(profile: profile, requestID: 3, entries: [ImportedExtensionEntry(extensionID: sampleExt.id)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importPasswords(profile: profile, requestID: 4, entries: [ImportedPasswordEntry(originURL: "https://a.example", signonRealm: "https://a.example/", actionURL: "", usernameElement: "user", username: "u", passwordElement: "pass", password: "p", note: "", dateCreatedUS: 0, dateLastUsedUS: 0, blockedByUser: false)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importCookies(profile: profile, requestID: 5, entries: [ImportedCookieEntry(url: "https://a.example", name: "sid", value: "1", domain: "a.example", path: "/", creationTimeUS: 0, expiryTimeUS: 0, lastAccessTimeUS: 0, secure: true, httpOnly: true, sameSite: .lax, partitionTopLevelSite: nil, partitionHasCrossSiteAncestor: false)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importSearchEngines(profile: profile, requestID: 6, entries: [ImportedSearchEngineEntry(shortName: "DDG", keyword: "ddg", searchURL: "https://duckduckgo.com/?q={searchTerms}", suggestURL: nil, faviconURL: nil, setAsDefault: false)]) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(bridge.importAutofill(profile: profile, requestID: 7, addresses: [ImportedAutofillAddress(fullName: "Ada", companyName: "", streetAddress: "1 Main", city: "NY", state: "NY", postalCode: "10001", countryCode: "US", phoneNumber: "", emailAddress: "ada@example.com")], cards: []) { if $0.status == RI_OK { completedImports += 1 } } == RI_OK)
			precondition(completedImports == 7 && host.importBatchCalls.count == 7)

			// Beforeunload, color chooser, PiP, save page, password/autofill prompts
			host.beforeUnloadNeededByTab[tab] = true
			precondition(bridge.needBeforeUnload(forTab: tab) == true)
			precondition(bridge.dispatchBeforeUnload(forTab: tab, autoCancel: true) == RI_OK)
			precondition(host.dispatchBeforeUnloadCalls == [TestSDKHost.DispatchBeforeUnloadCall(tab: tab, autoCancel: true)])

			precondition(api.pointee.tab_respond_color_chooser?(81, 1, 10, 20, 30, 255) == RI_OK)
			precondition(host.colorChooserResponses == [TestSDKHost.ColorChooserResponse(requestID: 81, accept: true, r: 10, g: 20, b: 30, a: 255)])

			host.pictureInPictureTabs.insert(tab)
			precondition(bridge.isPictureInPicture(forTab: tab) == true)
			precondition(bridge.exitPictureInPicture(forTab: tab) == RI_OK)
			precondition(bridge.isPictureInPicture(forTab: tab) == false)

			precondition(bridge.savePage(forTab: tab, mainFilePath: "/tmp/page.html", resourcesDir: "/tmp/page_files", saveType: RI_SAVE_PAGE_COMPLETE_HTML) == RI_OK)
			precondition(host.savePageCalls == [TestSDKHost.SavePageCall(tab: tab, mainFilePath: "/tmp/page.html", resourcesDir: "/tmp/page_files", saveType: RI_SAVE_PAGE_COMPLETE_HTML)])

			precondition(bridge.respondPasswordPrompt(requestID: 91, decision: RI_PASSWORD_PROMPT_SAVE_OR_UPDATE, editedUsername: "ada") == RI_OK)
			precondition(host.passwordPromptResponses == [TestSDKHost.PasswordPromptResponse(requestID: 91, decision: RI_PASSWORD_PROMPT_SAVE_OR_UPDATE, editedUsername: "ada")])

			precondition(bridge.respondAutofillPrompt(requestID: 92, decision: RI_AUTOFILL_PROMPT_ACCEPT) == RI_OK)
			precondition(host.autofillPromptResponses == [TestSDKHost.AutofillPromptResponse(requestID: 92, decision: RI_AUTOFILL_PROMPT_ACCEPT)])

			host.resetRecordedCalls()
			precondition(host.findCalls.isEmpty && host.importBatchCalls.isEmpty && host.passwordPromptResponses.isEmpty)

			precondition(api.pointee.tab_close?(tab) == RI_OK)
			precondition(api.pointee.profile_close?(profile) == RI_OK)
		}
	}

	private static func testEventDeliveryAndCoordinatorIntegration() {
		let host = TestSDKHost()
		host.withAPI { api in
			let session = BrowserSessionCoordinator(api: api, showWindow: false)
			defer { session.stop() }

			guard let profile = host.openedProfiles.first?.handle else {
				preconditionFailure("BrowserSessionCoordinator must open a profile on startup")
			}
			host.emitProfileReady(profile)
			let tabHandle = host.emitPopupCreated(profile: profile, url: "https://riarc.example/start")
			host.emitNavigationCommitted(profile: profile, tab: tabHandle, url: "https://riarc.example/start")
			host.emitTitleChanged(profile: profile, tab: tabHandle, title: "RiArc Test Page")

			precondition(session.displayedItems.count == 1)
			precondition(session.liveHandle(for: session.displayedItems[0].id) == tabHandle)
			precondition(session.displayedItems[0].title == "RiArc Test Page")

			session.perform(.reload())
			precondition(host.reloadedCalls.last?.tab == tabHandle)
		}
	}
}
