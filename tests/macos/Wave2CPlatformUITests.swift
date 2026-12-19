import AppKit
import Foundation

enum Wave2CPlatformUITests {
	private final class MockState {
		static var nextHandle: ri_handle = 400
		static var quitRequests = 0
		static var authResponses: [(requestID: UInt64, accept: Bool, username: String?, password: String?)] = []
		static var jsResponses: [(requestID: UInt64, accept: Bool, promptText: String?)] = []
		static var needBeforeUnloadByTab: [ri_handle: Bool] = [:]
		static var dispatchedBeforeUnload: [(tab: ri_handle, autoCancel: Bool)] = []
		static var exitedPiPTabs: [ri_handle] = []
		static var savedPages: [(tab: ri_handle, main: String, resources: String?, type: ri_save_page_type)] = []
		static var downloadPrefs: [ri_handle: (dir: String, prompt: Int32)] = [:]
		static var rawDownloadDirArgs: [(profile: ri_handle, dir: String?)] = []
		static var passwordResponses: [(requestID: UInt64, decision: ri_password_prompt_decision, username: String?)] = []
		static var autofillResponses: [(requestID: UInt64, decision: ri_autofill_prompt_decision)] = []
		static var sitePermissions: [String: ri_site_permission_setting] = [:]
		static var contextActions: [(tab: ri_handle, reqID: UInt64, action: ri_context_menu_action, dynamicID: Int32)] = []
		static var nextContextNewTabHandle: ri_handle = 0
		static var closedTabs: [ri_handle] = []
		static var eventCallback: ri_event_callback?
		static var eventContext: UnsafeMutableRawPointer?

		static func reset() {
			nextHandle = 400
			quitRequests = 0
			authResponses.removeAll()
			jsResponses.removeAll()
			needBeforeUnloadByTab.removeAll()
			dispatchedBeforeUnload.removeAll()
			exitedPiPTabs.removeAll()
			savedPages.removeAll()
			downloadPrefs.removeAll()
			rawDownloadDirArgs.removeAll()
			passwordResponses.removeAll()
			autofillResponses.removeAll()
			sitePermissions.removeAll()
			contextActions.removeAll()
			nextContextNewTabHandle = 0
			closedTabs.removeAll()
			eventCallback = nil
			eventContext = nil
		}
	}

	private static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.capabilities =
				SDKBridge.capabilityNavigationLifecycle
				| SDKBridge.capabilityHTTPAuth
				| SDKBridge.capabilityJsDialogs
				| SDKBridge.capabilityPictureInPicture
				| SDKBridge.capabilitySavePage
				| SDKBridge.capabilityDownloadPrefs
				| SDKBridge.capabilityPasswordPrompts
				| SDKBridge.capabilityAutofillPrompts
				| UInt64(RI_CAP_PERMISSION_DISMISS)
			return RI_OK
		}
		api.set_event_callback = { cb, ctx in
			MockState.eventCallback = cb
			MockState.eventContext = ctx
			return RI_OK
		}
		api.request_quit = {
			MockState.quitRequests += 1
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			MockState.nextHandle += 1
			outHandle?.pointee = MockState.nextHandle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.tab_create = { _, _, outHandle in
			MockState.nextHandle += 1
			outHandle?.pointee = MockState.nextHandle
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		api.tab_close = { tab in
			MockState.closedTabs.append(tab)
			return RI_OK
		}
		api.tab_navigate = { _, _ in RI_OK }
		api.tab_respond_auth = { reqID, accept, user, pass in
			MockState.authResponses.append((
				requestID: reqID,
				accept: accept != 0,
				username: user.map { String(cString: $0) },
				password: pass.map { String(cString: $0) }
			))
			return RI_OK
		}
		api.tab_respond_js_dialog = { reqID, accept, promptText in
			MockState.jsResponses.append((
				requestID: reqID,
				accept: accept != 0,
				promptText: promptText.map { String(cString: $0) }
			))
			return RI_OK
		}
		api.tab_need_beforeunload = { tab, outNeeded in
			outNeeded?.pointee = (MockState.needBeforeUnloadByTab[tab] == true) ? 1 : 0
			return RI_OK
		}
		api.tab_dispatch_beforeunload = { tab, autoCancel in
			MockState.dispatchedBeforeUnload.append((tab: tab, autoCancel: autoCancel != 0))
			return RI_OK
		}
		api.tab_exit_picture_in_picture = { tab in
			MockState.exitedPiPTabs.append(tab)
			return RI_OK
		}
		api.tab_is_picture_in_picture = { _, outIsPiP in
			outIsPiP?.pointee = 0
			return RI_OK
		}
		api.tab_save_page = { tab, mainPath, resourcesDir, saveType in
			guard let mainPath else { return RI_INVALID_ARGUMENT }
			MockState.savedPages.append((
				tab: tab,
				main: String(cString: mainPath),
				resources: resourcesDir.map { String(cString: $0) },
				type: saveType
			))
			return RI_OK
		}
		api.profile_get_download_prefs = { profile, buffer, size, outLen, outPrompt in
			let entry = MockState.downloadPrefs[profile] ?? (dir: "", prompt: 0)
			outPrompt?.pointee = entry.prompt
			let bytes = Array(entry.dir.utf8)
			outLen?.pointee = bytes.count
			if let buffer, size >= bytes.count + 1 {
				for (index, byte) in bytes.enumerated() {
					buffer[index] = CChar(bitPattern: byte)
				}
				buffer[bytes.count] = 0
			}
			return RI_OK
		}
		api.profile_set_download_prefs = { profile, dir, prompt in
			let rawDir = dir.map { String(cString: $0) }
			MockState.rawDownloadDirArgs.append((profile: profile, dir: rawDir))
			let current = MockState.downloadPrefs[profile] ?? (dir: "", prompt: 0)
			let nextDir = rawDir ?? current.dir
			let nextPrompt = prompt < 0 ? current.prompt : prompt
			MockState.downloadPrefs[profile] = (dir: nextDir, prompt: nextPrompt)
			return RI_OK
		}
		api.tab_respond_password_prompt = { reqID, decision, editedUser in
			MockState.passwordResponses.append((
				requestID: reqID,
				decision: decision,
				username: editedUser.map { String(cString: $0) }
			))
			return RI_OK
		}
		api.tab_respond_autofill_prompt = { reqID, decision in
			MockState.autofillResponses.append((requestID: reqID, decision: decision))
			return RI_OK
		}
		api.profile_get_site_permission = { _, origin, type, outSetting in
			guard let origin else { return RI_INVALID_ARGUMENT }
			let key = "\(String(cString: origin))|\(type.rawValue)"
			outSetting?.pointee = MockState.sitePermissions[key] ?? RI_SITE_PERMISSION_ASK
			return RI_OK
		}
		api.profile_set_site_permission = { _, origin, type, setting in
			guard let origin else { return RI_INVALID_ARGUMENT }
			let key = "\(String(cString: origin))|\(type.rawValue)"
			MockState.sitePermissions[key] = setting
			return RI_OK
		}
		api.tab_context_menu_execute = { tab, reqID, action, dynamicID, outTab in
			MockState.contextActions.append((tab: tab, reqID: reqID, action: action, dynamicID: dynamicID))
			if MockState.nextContextNewTabHandle != 0 {
				outTab?.pointee = MockState.nextContextNewTabHandle
				MockState.nextContextNewTabHandle = 0
			} else {
				outTab?.pointee = tab
			}
			return RI_OK
		}
		return api
	}

	private static func makeFixture() -> (
		coordinator: BrowserSessionCoordinator,
		apiBox: UnsafeMutablePointer<ri_api_v2>,
		profileID: UUID,
		profileHandle: ri_handle,
		itemID: UUID,
		tabHandle: ri_handle,
		defaultsSuite: String
	) {
		MockState.reset()
		let suiteName = "com.riarc.tests.wave2c.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		let prefs = BrowserPreferences(userDefaults: defaults)
		let apiBox = UnsafeMutablePointer<ri_api_v2>.allocate(capacity: 1)
		apiBox.initialize(to: makeAPI())

		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		let item = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Example",
			currentURL: "https://example.com/"
		)
		try! store.insertItem(item)
		try! store.setActiveItem(spaceID: space.id, itemID: item.id)

		let clipboard = IsolatedTestClipboard()
		let coordinator = BrowserSessionCoordinator(
			api: apiBox,
			store: store,
			showWindow: false,
			preferences: prefs,
			clipboard: clipboard
		)
		let profileHandle = coordinator.profileHandle(for: profile.id)!
		var ready = ri_event()
		ready.struct_size = UInt32(MemoryLayout<ri_event>.size)
		ready.type = RI_PROFILE_READY
		ready.profile = profileHandle
		ready.code = Int32(RI_OK.rawValue)
		coordinator.receive(ready)

		let tabHandle = coordinator.liveHandle(for: item.id)!
		return (coordinator, apiBox, profile.id, profileHandle, item.id, tabHandle, suiteName)
	}

	private static func cleanup(_ coordinator: BrowserSessionCoordinator, _ apiBox: UnsafeMutablePointer<ri_api_v2>, _ suiteName: String) {
		coordinator.stop()
		MainMenuController.resetShared()
		UserDefaults().removePersistentDomain(forName: suiteName)
		apiBox.deinitialize(count: 1)
		apiBox.deallocate()
	}

	static func runAll() {
		testHTTPAuthModalSubmitAndCancel()
		testJsDialogsAndBeforeUnload()
		testBeforeUnloadQuitMultipleTabs()
		testConcurrentAuthAndJsDialogFIFOQueueAndTabCleanup()
		testPasswordAndAutofillPopovers()
		testSimultaneousPermissionAndCredentialPopovers()
		testExpandedPermissionsAndSiteControls()
		testPiPStateAndExemption()
		testContextMenuItemsAndActions()
		testContextMenuSafeABIReading()
		testSavePageMenuAndCommandBar()
		testDownloadPrefsSyncAndActiveDownloadQuitWarning()
		testImportWizardAllCategoriesSelectedDefault()
	}

	private static func addExtraTab(
		to fixture: (
			coordinator: BrowserSessionCoordinator,
			apiBox: UnsafeMutablePointer<ri_api_v2>,
			profileID: UUID,
			profileHandle: ri_handle,
			itemID: UUID,
			tabHandle: ri_handle,
			defaultsSuite: String
		),
		url: String,
		title: String
	) -> (itemID: UUID, tabHandle: ri_handle) {
		let spaceID = fixture.coordinator.state.activeSpace!.id
		let item = SidebarItemRecord(
			profileID: fixture.profileID,
			spaceID: spaceID,
			section: .today,
			kind: .tab,
			title: title,
			currentURL: url
		)
		try! fixture.coordinator.store.insertItem(item)
		try! fixture.coordinator.reloadSnapshot(refreshing: .all)
		let handle = fixture.coordinator.ensureLiveHandle(for: item)!
		return (item.id, handle)
	}

	private static func sendAuthRequested(coordinator: BrowserSessionCoordinator, tab: ri_handle, requestID: UInt64, host: String) {
		host.withCString { hostPtr in
			var challenge = ri_auth_challenge_data(
				struct_size: UInt32(MemoryLayout<ri_auth_challenge_data>.size),
				origin: nil,
				host: hostPtr,
				port: 0,
				realm: nil,
				scheme: nil,
				is_proxy: 0
			)
			withUnsafePointer(to: &challenge) { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_AUTH_REQUESTED
				event.tab = tab
				event.request_id = requestID
				event.auth_challenge = ptr
				coordinator.receive(event)
			}
		}
	}

	private static func sendJsDialogRequested(
		coordinator: BrowserSessionCoordinator,
		tab: ri_handle,
		requestID: UInt64,
		type: ri_js_dialog_type,
		message: String
	) {
		message.withCString { msgPtr in
			"https://example.com/".withCString { urlPtr in
				var data = ri_js_dialog_data(
					struct_size: UInt32(MemoryLayout<ri_js_dialog_data>.size),
					type: type,
					message: msgPtr,
					default_prompt_text: nil,
					is_reload: 0
				)
				withUnsafePointer(to: &data) { ptr in
					var event = ri_event()
					event.struct_size = UInt32(MemoryLayout<ri_event>.size)
					event.type = RI_JS_DIALOG_REQUESTED
					event.tab = tab
					event.request_id = requestID
					event.url = urlPtr
					event.js_dialog = ptr
					coordinator.receive(event)
				}
			}
		}
	}

	private static func sendBeforeUnloadCompleted(coordinator: BrowserSessionCoordinator, tab: ri_handle, proceed: Bool) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_BEFOREUNLOAD_COMPLETED
		event.tab = tab
		event.boolean_flag = proceed ? 1 : 0
		coordinator.receive(event)
	}

	private static func testHTTPAuthModalSubmitAndCancel() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		"https://auth.example.com".withCString { originPtr in
			"auth.example.com".withCString { hostPtr in
				"Restricted Area".withCString { realmPtr in
					"Basic".withCString { schemePtr in
						var challenge = ri_auth_challenge_data(
							struct_size: UInt32(MemoryLayout<ri_auth_challenge_data>.size),
							origin: originPtr,
							host: hostPtr,
							port: 443,
							realm: realmPtr,
							scheme: schemePtr,
							is_proxy: 0
						)
						withUnsafePointer(to: &challenge) { ptr in
							var event = ri_event()
							event.struct_size = UInt32(MemoryLayout<ri_event>.size)
							event.type = RI_AUTH_REQUESTED
							event.tab = f.tabHandle
							event.request_id = 101
							event.auth_challenge = ptr
							f.coordinator.receive(event)
						}
					}
				}
			}
		}

		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .httpAuth(101))
		_ = f.coordinator.respondToAuthRequest(101, accept: true, username: "alice", password: "secret")
		precondition(MockState.authResponses.count == 1)
		precondition(MockState.authResponses[0].accept && MockState.authResponses[0].username == "alice" && MockState.authResponses[0].password == "secret")
		precondition(!ArcModalPresenter.isPresented(in: f.coordinator.window))

		// Cancel via Escape
		"example.com".withCString { hostPtr in
			var challenge = ri_auth_challenge_data(
				struct_size: UInt32(MemoryLayout<ri_auth_challenge_data>.size),
				origin: nil,
				host: hostPtr,
				port: 0,
				realm: nil,
				scheme: nil,
				is_proxy: 0
			)
			withUnsafePointer(to: &challenge) { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_AUTH_REQUESTED
				event.tab = f.tabHandle
				event.request_id = 102
				event.auth_challenge = ptr
				f.coordinator.receive(event)
			}
		}
		precondition(ArcModalPresenter.cancelActiveModal(in: f.coordinator.window))
		precondition(MockState.authResponses.count == 2)
		precondition(!MockState.authResponses[1].accept)
	}

	private static func testJsDialogsAndBeforeUnload() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		// JS prompt
		"Enter name".withCString { msgPtr in
			"Ada".withCString { defaultPtr in
				"https://example.com/".withCString { urlPtr in
					var data = ri_js_dialog_data(
						struct_size: UInt32(MemoryLayout<ri_js_dialog_data>.size),
						type: RI_JS_DIALOG_PROMPT,
						message: msgPtr,
						default_prompt_text: defaultPtr,
						is_reload: 0
					)
					withUnsafePointer(to: &data) { ptr in
						var event = ri_event()
						event.struct_size = UInt32(MemoryLayout<ri_event>.size)
						event.type = RI_JS_DIALOG_REQUESTED
						event.tab = f.tabHandle
						event.request_id = 201
						event.url = urlPtr
						event.js_dialog = ptr
						f.coordinator.receive(event)
					}
				}
			}
		}
		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .jsDialog(201))
		ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onConfirm?()
		precondition(MockState.jsResponses.count == 1)
		precondition(MockState.jsResponses[0].accept && MockState.jsResponses[0].promptText == "Ada")

		// beforeunload intercepts closeItem and waits for RI_BEFOREUNLOAD_COMPLETED
		MockState.needBeforeUnloadByTab[f.tabHandle] = true
		f.coordinator.closeItem(f.itemID)
		precondition(MockState.dispatchedBeforeUnload.count == 1)
		precondition(MockState.closedTabs.isEmpty, "Tab must stay open until beforeunload completes")

		// Stay (proceed = 0)
		var stayEvent = ri_event()
		stayEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
		stayEvent.type = RI_BEFOREUNLOAD_COMPLETED
		stayEvent.tab = f.tabHandle
		stayEvent.boolean_flag = 0
		f.coordinator.receive(stayEvent)
		precondition(MockState.closedTabs.isEmpty)

		// Leave (proceed = 1)
		f.coordinator.closeItem(f.itemID)
		var leaveEvent = ri_event()
		leaveEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
		leaveEvent.type = RI_BEFOREUNLOAD_COMPLETED
		leaveEvent.tab = f.tabHandle
		leaveEvent.boolean_flag = 1
		f.coordinator.receive(leaveEvent)
		precondition(MockState.closedTabs.contains(f.tabHandle), "Tab must close when beforeunload proceeds")
	}

	private static func testBeforeUnloadQuitMultipleTabs() {
		// Case 1: Answer Leave on tab A, then Stay on tab B -> quit aborted cleanly after both prompts.
		do {
			let f = makeFixture()
			defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }
			f.coordinator.preferences.warnBeforeQuitting = false

			let tabB = addExtraTab(to: f, url: "https://b.example.com/", title: "Tab B")
			let ordered = [f.tabHandle, tabB.tabHandle].sorted()
			let first = ordered[0]
			let second = ordered[1]
			MockState.needBeforeUnloadByTab[first] = true
			MockState.needBeforeUnloadByTab[second] = true

			f.coordinator.requestApplicationQuit()
			precondition(MockState.dispatchedBeforeUnload.count == 1, "Quit must dispatch beforeunload sequentially")
			precondition(MockState.dispatchedBeforeUnload[0].tab == first)
			precondition(MockState.quitRequests == 0)

			sendJsDialogRequested(coordinator: f.coordinator, tab: first, requestID: 501, type: RI_JS_DIALOG_BEFOREUNLOAD, message: "")
			precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .beforeUnload(501))

			// Simulate a concurrent second beforeunload arriving before the first is answered.
			sendJsDialogRequested(coordinator: f.coordinator, tab: second, requestID: 502, type: RI_JS_DIALOG_BEFOREUNLOAD, message: "")
			precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .beforeUnload(501),
			             "Second beforeunload must wait in FIFO queue without displacing the first")
			precondition(MockState.jsResponses.isEmpty, "Queued prompt must not auto-cancel the active prompt")

			// User answers Leave on tab A.
			ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onConfirm?()
			precondition(MockState.jsResponses.count == 1 && MockState.jsResponses[0].requestID == 501 && MockState.jsResponses[0].accept)
			precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .beforeUnload(502),
			             "Queued beforeunload for tab B must be promoted after tab A is answered")

			sendBeforeUnloadCompleted(coordinator: f.coordinator, tab: first, proceed: true)
			precondition(MockState.quitRequests == 0, "Quit must wait for tab B")

			// User answers Stay on tab B.
			ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onEscape?()
			precondition(MockState.jsResponses.count == 2 && MockState.jsResponses[1].requestID == 502 && !MockState.jsResponses[1].accept)
			sendBeforeUnloadCompleted(coordinator: f.coordinator, tab: second, proceed: false)
			precondition(MockState.quitRequests == 0, "Quit must abort when user chooses Stay on tab B")
		}

		// Case 2: Sequential dispatch, Leave on tab A then Leave on tab B -> quits once after tab B proceeds.
		do {
			let f = makeFixture()
			defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }
			f.coordinator.preferences.warnBeforeQuitting = false

			let tabB = addExtraTab(to: f, url: "https://b.example.com/", title: "Tab B")
			let ordered = [f.tabHandle, tabB.tabHandle].sorted()
			let first = ordered[0]
			let second = ordered[1]
			MockState.needBeforeUnloadByTab[first] = true
			MockState.needBeforeUnloadByTab[second] = true

			f.coordinator.requestApplicationQuit()
			precondition(MockState.dispatchedBeforeUnload.map(\.tab) == [first])

			sendJsDialogRequested(coordinator: f.coordinator, tab: first, requestID: 601, type: RI_JS_DIALOG_BEFOREUNLOAD, message: "")
			ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onConfirm?()
			sendBeforeUnloadCompleted(coordinator: f.coordinator, tab: first, proceed: true)

			precondition(MockState.dispatchedBeforeUnload.map(\.tab) == [first, second],
			             "Tab B beforeunload must dispatch after tab A proceeds")
			precondition(MockState.quitRequests == 0)

			sendJsDialogRequested(coordinator: f.coordinator, tab: second, requestID: 602, type: RI_JS_DIALOG_BEFOREUNLOAD, message: "")
			precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .beforeUnload(602))
			ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onConfirm?()
			sendBeforeUnloadCompleted(coordinator: f.coordinator, tab: second, proceed: true)

			precondition(MockState.quitRequests == 1, "App must quit after both tabs allow leaving")
		}
	}

	private static func testConcurrentAuthAndJsDialogFIFOQueueAndTabCleanup() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		let tabB = addExtraTab(to: f, url: "https://b.example.com/", title: "Tab B")
		let tabC = addExtraTab(to: f, url: "https://c.example.com/", title: "Tab C")

		// Queue: [auth 701 (A), js 702 (B), auth 703 (C)]
		sendAuthRequested(coordinator: f.coordinator, tab: f.tabHandle, requestID: 701, host: "a.example.com")
		sendJsDialogRequested(coordinator: f.coordinator, tab: tabB.tabHandle, requestID: 702, type: RI_JS_DIALOG_CONFIRM, message: "Proceed?")
		sendAuthRequested(coordinator: f.coordinator, tab: tabC.tabHandle, requestID: 703, host: "c.example.com")

		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .httpAuth(701))
		precondition(MockState.authResponses.isEmpty && MockState.jsResponses.isEmpty)

		// Navigating away from queued tab B removes only tab B's dialog without cancelling A or C.
		"https://other.example.com/".withCString { urlPtr in
			var nav = ri_navigation_data(
				struct_size: UInt32(MemoryLayout<ri_navigation_data>.size),
				document_epoch: 2,
				is_same_document: 0,
				is_error_page: 0,
				net_error_code: 0
			)
			withUnsafePointer(to: &nav) { navPtr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_NAVIGATION_COMMITTED
				event.tab = tabB.tabHandle
				event.url = urlPtr
				event.navigation = navPtr
				f.coordinator.receive(event)
			}
		}
		precondition(MockState.jsResponses.count == 1 && MockState.jsResponses[0].requestID == 702 && !MockState.jsResponses[0].accept)
		precondition(MockState.authResponses.isEmpty)
		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .httpAuth(701))

		// Re-queue a JS dialog on tab B, then close tab B: active auth 701 on tab A stays presented.
		sendJsDialogRequested(coordinator: f.coordinator, tab: tabB.tabHandle, requestID: 704, type: RI_JS_DIALOG_ALERT, message: "Bye")
		f.coordinator.closeItem(tabB.itemID)
		precondition(MockState.jsResponses.count == 2 && MockState.jsResponses[1].requestID == 704 && !MockState.jsResponses[1].accept)
		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .httpAuth(701))

		// Closing active tab A cancels 701 and promotes queued auth 703 on tab C.
		f.coordinator.closeItem(f.itemID)
		precondition(MockState.authResponses.count == 1 && MockState.authResponses[0].requestID == 701 && !MockState.authResponses[0].accept)
		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .httpAuth(703))
	}

	private static func testPasswordAndAutofillPopovers() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		"https://example.com".withCString { originPtr in
			"alice".withCString { userPtr in
				"hunter2".withCString { passPtr in
					var data = ri_password_prompt_data(
						struct_size: UInt32(MemoryLayout<ri_password_prompt_data>.size),
						kind: RI_PASSWORD_PROMPT_SAVE,
						origin: originPtr,
						username: userPtr,
						password: passPtr,
						can_never_save: 1,
						password_length: 7
					)
					withUnsafePointer(to: &data) { ptr in
						var event = ri_event()
						event.struct_size = UInt32(MemoryLayout<ri_event>.size)
						event.type = RI_PASSWORD_PROMPT_REQUESTED
						event.tab = f.tabHandle
						event.request_id = 301
						event.password_prompt = ptr
						f.coordinator.receive(event)
					}
				}
			}
		}
		precondition(f.coordinator.credentialPopoverModel.isPresented)
		if case .password(let prompt)? = f.coordinator.credentialPopoverModel.prompt {
			precondition(prompt.passwordLength == 7, "Password prompt must retain code-point length")
			precondition(prompt.maskedPassword == "•••••••", "Masked password must render bullet dots from passwordLength")
			let hasPlaintext = Mirror(reflecting: prompt).children.contains { child in
				child.label == "password" || (child.value as? String) == "hunter2"
			}
			precondition(!hasPlaintext, "SDKPasswordPrompt must never retain plaintext password")
		} else {
			preconditionFailure("Expected password prompt")
		}
		f.coordinator.credentialPopoverModel.editedUsername = "alice@example.com"
		f.coordinator.credentialPopoverModel.accept()
		precondition(MockState.passwordResponses.count == 1)
		precondition(MockState.passwordResponses[0].decision == RI_PASSWORD_PROMPT_SAVE_OR_UPDATE)
		precondition(MockState.passwordResponses[0].username == "alice@example.com")
		precondition(!f.coordinator.credentialPopoverModel.isPresented)

		// Autofill card save & decline
		"Save card?".withCString { titlePtr in
			"Visa".withCString { netPtr in
				"4242".withCString { last4Ptr in
					var afData = ri_autofill_prompt_data()
					afData.struct_size = UInt32(MemoryLayout<ri_autofill_prompt_data>.size)
					afData.kind = RI_AUTOFILL_PROMPT_SAVE_CARD
					afData.title = titlePtr
					afData.card_network = netPtr
					afData.card_last_four = last4Ptr
					afData.card_exp_month = 12
					afData.card_exp_year = 2030
					withUnsafePointer(to: &afData) { ptr in
						var event = ri_event()
						event.struct_size = UInt32(MemoryLayout<ri_event>.size)
						event.type = RI_AUTOFILL_PROMPT_REQUESTED
						event.tab = f.tabHandle
						event.request_id = 302
						event.autofill_prompt = ptr
						f.coordinator.receive(event)
					}
				}
			}
		}
		precondition(f.coordinator.credentialPopoverModel.isPresented)
		f.coordinator.credentialPopoverModel.decline()
		precondition(MockState.autofillResponses.count == 1)
		precondition(MockState.autofillResponses[0].decision == RI_AUTOFILL_PROMPT_DECLINE)
		precondition(!f.coordinator.credentialPopoverModel.isPresented)
	}

	private static func testSimultaneousPermissionAndCredentialPopovers() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		// Send both a permission request and a password prompt on the same tab.
		"https://example.com".withCString { originPtr in
			var permEvent = ri_event()
			permEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
			permEvent.type = RI_PERMISSION_REQUESTED
			permEvent.tab = f.tabHandle
			permEvent.request_id = 801
			permEvent.code = Int32(RI_PERMISSION_GEOLOCATION.rawValue)
			permEvent.url = originPtr
			f.coordinator.receive(permEvent)

			"alice".withCString { userPtr in
				var data = ri_password_prompt_data(
					struct_size: UInt32(MemoryLayout<ri_password_prompt_data>.size),
					kind: RI_PASSWORD_PROMPT_SAVE,
					origin: originPtr,
					username: userPtr,
					password: nil,
					can_never_save: 1,
					password_length: 9
				)
				withUnsafePointer(to: &data) { ptr in
					var pwEvent = ri_event()
					pwEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
					pwEvent.type = RI_PASSWORD_PROMPT_REQUESTED
					pwEvent.tab = f.tabHandle
					pwEvent.request_id = 802
					pwEvent.password_prompt = ptr
					f.coordinator.receive(pwEvent)
				}
			}
		}

		precondition(f.coordinator.layout.stage.permissionModel.isPresented, "Permission prompt must be presented")
		precondition(!f.coordinator.credentialPopoverModel.isPresented,
		             "Credential popover must wait while permission prompt is active")
		precondition(!f.coordinator.credentialPopoverController.isPopoverShown,
		             "Credential and permission popovers must not overlap on the same anchor")

		// Answering the permission prompt reveals the deferred credential popover.
		var cancelPerm = ri_event()
		cancelPerm.struct_size = UInt32(MemoryLayout<ri_event>.size)
		cancelPerm.type = RI_PERMISSION_CANCELLED
		cancelPerm.tab = f.tabHandle
		cancelPerm.request_id = 801
		f.coordinator.receive(cancelPerm)

		precondition(!f.coordinator.layout.stage.permissionModel.isPresented)
		precondition(f.coordinator.credentialPopoverModel.isPresented,
		             "Deferred credential prompt must present once permission prompt clears")

		// Verify controller preserves hosting controller across repeated syncs and sizes cleanly.
		let hostWindow = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 300),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		let anchorView = NSView(frame: NSRect(x: 20, y: 20, width: 40, height: 28))
		hostWindow.contentView?.addSubview(anchorView)
		hostWindow.orderBack(nil)
		defer { hostWindow.orderOut(nil) }

		let controller = StageCredentialPopoverController()
		defer { controller.dismiss() }
		let model = StageCredentialPopoverModel()
		let samplePrompt = StageCredentialPrompt.password(
			SDKPasswordPrompt(
				requestID: 901,
				tabHandle: 1,
				kind: .save,
				origin: "https://example.com",
				username: "bob",
				passwordLength: 10,
				canNeverSave: true
			)
		)
		controller.sync(prompt: samplePrompt, model: model, anchorView: anchorView, anchorRect: anchorView.bounds)
		let firstVC = controller.contentViewController
		precondition(controller.isPopoverShown, "Credential popover must show on visible offscreen window")
		precondition(firstVC != nil, "Credential popover must create a hosting controller")
		precondition(controller.popoverContentSize.width >= StageCredentialPopoverView.popoverWidth)
		precondition(controller.popoverContentSize.height >= 120)

		controller.sync(prompt: samplePrompt, model: model, anchorView: anchorView, anchorRect: anchorView.bounds)
		precondition(controller.contentViewController === firstVC)
		RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
		precondition(controller.popoverContentSize.width >= StageCredentialPopoverView.popoverWidth)
		precondition(controller.popoverContentSize.height >= 120)
	}

	private static func testExpandedPermissionsAndSiteControls() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		// Display Capture is prompt-only: live prompt copy works, but absent from Site Controls persistent list.
		let displayPrompt = PendingPermissionPrompt(
			requestID: 99,
			tabHandle: f.tabHandle,
			permissionType: Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue),
			origin: "https://example.com"
		)
		let displayQuestion = StagePermissionBannerModel.promptQuestion(for: displayPrompt)
		precondition(displayQuestion.contains("example.com") && displayQuestion.contains("share your screen"))
		precondition(
			!SidebarSiteControlsView.permissionDefinitions.contains {
				$0.type == Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue)
			},
			"Display Capture must not appear in persisted Site Controls rows"
		)
		precondition(
			!BrowserSessionCoordinator.managedPermissionTypes.contains(RI_PERMISSION_DISPLAY_CAPTURE),
			"Display Capture must not be in managedPermissionTypes"
		)
		f.coordinator.setSitePermission(
			origin: "https://example.com",
			permissionType: Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue),
			decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
		)

		let persistentTypes: [ri_permission_type] = [
			RI_PERMISSION_CLIPBOARD_READ_WRITE,
			RI_PERMISSION_AUTOMATIC_DOWNLOADS
		]
		for perm in persistentTypes {
			let prompt = PendingPermissionPrompt(
				requestID: 1,
				tabHandle: f.tabHandle,
				permissionType: Int32(perm.rawValue),
				origin: "https://example.com"
			)
			let question = StagePermissionBannerModel.promptQuestion(for: prompt)
			precondition(question.contains("example.com"))
			precondition(!question.contains("use this feature"), "Missing specific copy for permission \(perm.rawValue)")
			precondition(
				SidebarSiteControlsView.permissionDefinitions.contains { $0.type == Int32(perm.rawValue) },
				"Site Controls missing definition for permission \(perm.rawValue)"
			)
			f.coordinator.setSitePermission(
				origin: "https://example.com",
				permissionType: Int32(perm.rawValue),
				decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
			)
		}
		let activePerms = f.coordinator.activeSitePermissionsForCurrentTab()
		precondition(activePerms.count == 2)
		precondition(!activePerms.contains { $0.permissionType == Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue) })
	}

	private static func testPiPStateAndExemption() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		var enter = ri_event()
		enter.struct_size = UInt32(MemoryLayout<ri_event>.size)
		enter.type = RI_PIP_STATE_CHANGED
		enter.tab = f.tabHandle
		enter.boolean_flag = 1
		f.coordinator.receive(enter)

		precondition(f.coordinator.runtimeState(for: f.itemID)?.isPictureInPicture == true)
		precondition(f.coordinator.tabExemptions[f.itemID]?.isPictureInPicture == true)
		precondition(f.coordinator.tabExemptions[f.itemID]?.isProtected == true)

		precondition(f.coordinator.exitPictureInPicture(forItemID: f.itemID) == RI_OK)
		precondition(MockState.exitedPiPTabs == [f.tabHandle])

		var exit = ri_event()
		exit.struct_size = UInt32(MemoryLayout<ri_event>.size)
		exit.type = RI_PIP_STATE_CHANGED
		exit.tab = f.tabHandle
		exit.boolean_flag = 0
		f.coordinator.receive(exit)

		precondition(f.coordinator.runtimeState(for: f.itemID)?.isPictureInPicture == false)
		precondition(f.coordinator.tabExemptions[f.itemID]?.isPictureInPicture == false)
	}

	private static func testContextMenuItemsAndActions() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		"https://example.com/link".withCString { linkPtr in
			"https://example.com/video.mp4".withCString { srcPtr in
				"https://example.com/frame".withCString { framePtr in
					"https://example.com/page".withCString { pagePtr in
						"teh".withCString { wordPtr in
							"the".withCString { sug0Ptr in
								let suggestions: [UnsafePointer<CChar>?] = [sug0Ptr]
								suggestions.withUnsafeBufferPointer { sugBuf in
									var data = ri_context_menu_data()
									data.struct_size = UInt32(MemoryLayout<ri_context_menu_data>.size)
									data.link_url = linkPtr
									data.src_url = srcPtr
									data.page_url = pagePtr
									data.frame_url = framePtr
									data.misspelled_word = wordPtr
									data.dictionary_suggestions = sugBuf.baseAddress
									data.dictionary_suggestion_count = 1
									data.flags =
										UInt64(RI_CONTEXT_FLAG_EDITABLE)
										| UInt64(RI_CONTEXT_FLAG_CAN_SAVE_LINK)
										| UInt64(RI_CONTEXT_FLAG_IS_MEDIA)
										| UInt64(RI_CONTEXT_FLAG_MEDIA_IS_VIDEO)
										| UInt64(RI_CONTEXT_FLAG_MEDIA_PAUSED)
										| UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_LOOP)
										| UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_TOGGLE_CONTROLS)
										| UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_PIP)
										| UInt64(RI_CONTEXT_FLAG_CAN_SAVE_MEDIA)
										| UInt64(RI_CONTEXT_FLAG_IS_SUBFRAME)
										| UInt64(RI_CONTEXT_FLAG_CAN_VIEW_SOURCE)

									let receiver = ContextMenuReceiver()
									let menu = f.coordinator.buildContextMenu(
										data: data,
										receiver: receiver,
										tabHandle: f.tabHandle
									)
									let titles = menu.items.map(\.title)
									for expected in [
										"the",
										"Add to Dictionary",
										"Open Link in Split View",
										"Save Link As…",
										"Play",
										"Mute",
										"Loop",
										"Show Controls",
										"Picture in Picture",
										"Open Video in New Tab",
										"Save Video As…",
										"Reload Frame",
										"View Frame Source",
										"View Page Source"
									] {
										precondition(titles.contains(expected), "Missing context menu item: \(expected) in \(titles)")
									}

									let replaceItem = menu.items.first { $0.title == "the" }!
									receiver.handleReplaceMisspellingAction(replaceItem)
									precondition(receiver.selectedMisspellingIndex == 0)
								}
							}
						}
					}
				}
			}
		}

		f.coordinator.executeContextMenuAction(
			tabHandle: f.tabHandle,
			requestID: 401,
			action: RI_CONTEXT_ACTION_REPLACE_MISSPELLING,
			dynamicCommandID: 0
		)
		precondition(MockState.contextActions.last?.action == RI_CONTEXT_ACTION_REPLACE_MISSPELLING)
		precondition(MockState.contextActions.last?.dynamicID == 0)
	}

	private static func testContextMenuSafeABIReading() {
		let v1Size = MemoryLayout<ri_context_menu_data>.offset(of: \.struct_size)!
		let rawBuf = UnsafeMutableRawPointer.allocate(byteCount: v1Size, alignment: MemoryLayout<ri_context_menu_data>.alignment)
		defer { rawBuf.deallocate() }
		rawBuf.initializeMemory(as: UInt8.self, repeating: 0, count: v1Size)

		"https://v1.example/link".withCString { linkPtr in
			rawBuf.storeBytes(of: Int32(12), toByteOffset: MemoryLayout<ri_context_menu_data>.offset(of: \.x)!, as: Int32.self)
			rawBuf.storeBytes(of: Int32(34), toByteOffset: MemoryLayout<ri_context_menu_data>.offset(of: \.y)!, as: Int32.self)
			rawBuf.storeBytes(of: UInt64(RI_CONTEXT_FLAG_CAN_INSPECT), toByteOffset: MemoryLayout<ri_context_menu_data>.offset(of: \.flags)!, as: UInt64.self)
			rawBuf.storeBytes(of: Optional(linkPtr), toByteOffset: MemoryLayout<ri_context_menu_data>.offset(of: \.link_url)!, as: UnsafePointer<CChar>?.self)

			let typedPtr = rawBuf.assumingMemoryBound(to: ri_context_menu_data.self)
			let v1Data = BrowserSessionCoordinator.readContextMenuData(from: typedPtr, hasExtendedFields: false)
			precondition(v1Data.x == 12 && v1Data.y == 34)
			precondition(v1Data.linkURL == "https://v1.example/link")
			precondition(v1Data.pageURL.isEmpty && v1Data.frameURL.isEmpty && v1Data.misspelledWord.isEmpty && v1Data.dictionarySuggestions.isEmpty)
		}

		// Partial struct_size covering only page_url must not read frame_url or spellcheck fields.
		"https://v2.example/page".withCString { pagePtr in
			"https://v2.example/frame".withCString { framePtr in
				"teh".withCString { wordPtr in
					var data = ri_context_menu_data()
					let pageEnd = MemoryLayout<ri_context_menu_data>.offset(of: \.page_url)! + MemoryLayout<UnsafePointer<CChar>?>.size
					data.struct_size = UInt32(pageEnd)
					data.page_url = pagePtr
					data.frame_url = framePtr
					data.misspelled_word = wordPtr
					let partial = withUnsafePointer(to: data) { ptr in
						BrowserSessionCoordinator.readContextMenuData(from: ptr, hasExtendedFields: true)
					}
					precondition(partial.pageURL == "https://v2.example/page")
					precondition(partial.frameURL.isEmpty && partial.misspelledWord.isEmpty && partial.dictionarySuggestions.isEmpty)
				}
			}
		}
	}

	private static func testSavePageMenuAndCommandBar() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		f.coordinator.savePagePanelProvider = { _, _ in
			SavePageDestination(
				mainFilePath: "/tmp/test-page.html",
				resourcesDir: "/tmp/test-page_files",
				saveType: RI_SAVE_PAGE_COMPLETE_HTML
			)
		}
		precondition(f.coordinator.canPerform(.savePage))
		f.coordinator.perform(.savePage)
		precondition(MockState.savedPages.count == 1)
		precondition(MockState.savedPages[0].main == "/tmp/test-page.html")
		precondition(MockState.savedPages[0].type == RI_SAVE_PAGE_COMPLETE_HTML)

		let menu = MainMenuController.shared!
		let saveItem = menu.fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .savePage }
		precondition(saveItem != nil && saveItem?.title == "Save Page As…")
	}

	private static func testDownloadPrefsSyncAndActiveDownloadQuitWarning() {
		let f = makeFixture()
		defer { cleanup(f.coordinator, f.apiBox, f.defaultsSuite) }

		f.coordinator.preferences.downloadDirectoryPath = "/tmp/riarc-dl"
		f.coordinator.preferences.promptForDownload = true
		let synced = MockState.downloadPrefs[f.profileHandle]
		precondition(synced?.dir == "/tmp/riarc-dl")
		precondition(synced?.prompt == 1)

		// Resetting Download Location must pass literal empty string "" (not nil) so Chromium clears its pref.
		f.coordinator.preferences.downloadDirectoryPath = ""
		precondition(MockState.rawDownloadDirArgs.last?.dir == "",
		             "Resetting download directory must pass empty string \"\" to SDK, not nil")
		precondition(MockState.downloadPrefs[f.profileHandle]?.dir == "")

		// Active download triggers quit warning even when warnBeforeQuitting is false
		f.coordinator.preferences.warnBeforeQuitting = false
		let dlRecord = DownloadRecord(
			sdkDownloadID: 99,
			profileID: f.profileID,
			fileName: "file.zip",
			targetPath: "/tmp/riarc-dl/file.zip",
			mimeType: "application/zip",
			sourceURL: "https://example.com/file.zip",
			receivedBytes: 100,
			totalBytes: 1000,
			state: .inProgress,
			isPaused: false
		)
		f.coordinator.state.streams.downloads.append(dlRecord)
		precondition(f.coordinator.activeDownloadCount == 1)

		f.coordinator.requestApplicationQuit()
		precondition(ArcModalPresenter.activeModalID(in: f.coordinator.window) == .quitConfirmation)
		precondition(MockState.quitRequests == 0)

		// Cancelling keeps app open
		precondition(ArcModalPresenter.cancelActiveModal(in: f.coordinator.window))
		precondition(MockState.quitRequests == 0)

		// Confirming quits
		f.coordinator.requestApplicationQuit()
		ArcModalPresenter.activeOverlay(in: f.coordinator.window)?.onConfirm?()
		precondition(MockState.quitRequests == 1)
	}

	private static func testImportWizardAllCategoriesSelectedDefault() {
		let allCats: Set<ImportCategory> = [
			.spacesAndTabs, .favorites, .pinnedTabs, .folders, .archivedTabs,
			.history, .favicons, .extensions, .searchEngines, .autofill, .passwords, .cookies
		]
		let profile = DiscoveredBrowserProfile(
			sourceBrowser: .chrome,
			sourceKey: "Default",
			directoryBasename: "Default",
			displayName: "Default",
			profileDirectoryURL: URL(fileURLWithPath: "/tmp/chrome/Default"),
			userDataRootURL: URL(fileURLWithPath: "/tmp/chrome"),
			availableCategories: allCats
		)
		let chrome = DiscoveredBrowser(
			kind: .chrome,
			rootURL: URL(fileURLWithPath: "/tmp/chrome"),
			accessStatus: .accessible,
			profiles: [profile]
		)
		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { req, _, _, _, _, _ in
				ImportPreviewSummary(
					browser: req.browser.kind,
					counts: ImportCategoryCounts(),
					profileCounts: [:],
					duplicateItemsSkipped: 0,
					blockedCategories: [:],
					warnings: [],
					requiresKeychainAuthorization: true
				)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in fatalError("unused") },
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)
		let vm = ImportWizardViewModel(dependencies: deps)
		vm.start()
		let deadline = Date().addingTimeInterval(2.0)
		while vm.isDiscovering && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
		precondition(vm.selectedCategories == allCats, "All available categories must be selected by default")
		precondition(!vm.showsKeychainNotice, "Keychain warning banner must be removed")
		vm.cancelAndCleanup()
	}
}
