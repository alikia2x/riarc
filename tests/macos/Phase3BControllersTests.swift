import AppKit
import Foundation

enum Phase3BControllersTests {
	static func runAll() {
		testOmnibarControllerUnifiedAssemblyAndStalenessFiltering()
		testSplitAndPeekControllerPeekLifecycleAndSplitOperations()
		testWebPlatformModalControllerQueuingAndNotifyFalseWindowTransfer()
		testExtensionServiceSynchronousPopupAttributionSurvivesAsyncDrain()
	}

	// MARK: - 1. OmnibarController: Unified Surfaces & Generation Staleness Filtering

	private static func testOmnibarControllerUnifiedAssemblyAndStalenessFiltering() {
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.omnibarMetadata
		)
		let suiteName = "com.riarc.tests.phase3b.omnibar.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			let controller = OmnibarController(engineGateway: gateway, preferences: prefs)

			let profileID = UUID()
			let spaceID = UUID()
			let space = SpaceRecord(id: spaceID, profileID: profileID, name: "Work", iconName: "briefcase", sortOrder: 0)
			let activeTab = SidebarItemRecord(
				profileID: profileID, spaceID: spaceID, section: .today, kind: .tab,
				title: "Active", currentURL: "https://active.example/", sortOrder: 0
			)
			let otherTabs = (1...6).map { idx in
				SidebarItemRecord(
					profileID: profileID, spaceID: spaceID, section: .today, kind: .tab,
					title: "Tab \(idx)", currentURL: "https://tab\(idx).example/", sortOrder: idx,
					lastActiveAt: Date(timeIntervalSince1970: TimeInterval(1000 + idx))
				)
			}
			let builtIn = [
				OmnibarBuiltInAction(command: .newFolder, title: "New Folder", symbol: "folder.badge.plus", keywords: ["new", "folder"])
			]
			let makeContext: () -> OmnibarBuildContext = {
				OmnibarBuildContext(
					surface: controller.activeSurface,
					queryText: controller.lastQueryText,
					activeItem: activeTab,
					activeSpace: space,
					activeProfileID: profileID,
					activeSplitMembers: [],
					spaces: [space],
					items: [activeTab] + otherTabs,
					liveItemIDs: Set(otherTabs.map(\.id)),
					extensionNamesByID: [:],
					builtInActions: builtIn,
					archiveMatches: controller.currentArchiveMatches,
					selectedKey: nil,
					selectedArchiveID: nil
				)
			}

			// Command Bar zero-query: caps tabs at 4 and includes built-in actions.
			controller.activeSurface = .commandBar
			let (cmdAction, _) = controller.beginQuery(
				text: "", cursorUTF8: 0, omnibarHandle: 500, activeTabHandle: 10,
				isProfileReady: true, activeURL: activeTab.currentURL,
				archiveSearch: { _, _ in [] }, makeContext: makeContext
			)
			guard case .present(let cmdZero) = cmdAction else {
				preconditionFailure("Command Bar zero-query must present immediately")
			}
			let cmdTabCount = cmdZero.entries.filter { if case .switchToTab = $0 { return true }; return false }.count
			let cmdActionCount = cmdZero.entries.filter { if case .action = $0 { return true }; return false }.count
			precondition(cmdTabCount == 4 && cmdActionCount == 1, "Command Bar zero-query must show 4 tabs + built-in actions")

			// Inline URL Bar zero-query: caps tabs at 6 and omits built-in actions.
			controller.activeSurface = .inlineURLBar
			let (inlineAction, _) = controller.beginQuery(
				text: "", cursorUTF8: 0, omnibarHandle: 500, activeTabHandle: 10,
				isProfileReady: true, activeURL: activeTab.currentURL,
				archiveSearch: { _, _ in [] }, makeContext: makeContext
			)
			guard case .present(let inlineZero) = inlineAction else {
				preconditionFailure("Inline URL Bar zero-query must present immediately")
			}
			let inlineTabCount = inlineZero.entries.filter { if case .switchToTab = $0 { return true }; return false }.count
			let inlineActionCount = inlineZero.entries.filter { if case .action = $0 { return true }; return false }.count
			precondition(inlineTabCount == 6 && inlineActionCount == 0, "Inline URL Bar zero-query must show 6 tabs and zero built-in actions")

			// Typed query + generation staleness filtering.
			controller.activeSurface = .commandBar
			let (typedAction, status) = controller.beginQuery(
				text: "docs", cursorUTF8: 4, omnibarHandle: 500, activeTabHandle: 10,
				isProfileReady: true, activeURL: activeTab.currentURL,
				archiveSearch: { _, _ in [] }, makeContext: makeContext
			)
			precondition(status == RI_OK)
			if case .markPending = typedAction {} else { preconditionFailure("Live omnibar typed query must mark pending") }
			let activeReqID = controller.queryID
			controller.pendingSubmit = true

			func deliverSnapshot(session: ri_handle, reqID: UInt64, gen: UInt64, url: String, open: Bool = true) -> OmnibarCompletionOutcome {
				url.withCString { cURL in
					"Docs".withCString { cTitle in
						var cand = ri_omnibar_candidate()
						cand.candidate_id = gen
						cand.url = cURL
						cand.contents = cURL
						cand.description = cTitle
						cand.fill_into_edit = cURL
						cand.is_default = 1
						cand.is_search = 0
						return withUnsafePointer(to: &cand) { candPtr in
							var snap = ri_omnibar_snapshot()
							snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
							snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
							snap.session = session
							snap.request_id = reqID
							snap.generation = gen
							snap.candidates = candPtr
							snap.count = 1
							snap.done = 1
							return withUnsafePointer(to: &snap) { ptr in
								controller.receiveCompletion(
									ptr, activeOmnibarHandle: 500, isAnyOmnibarOpen: open,
									activeURL: activeTab.currentURL, makeContext: makeContext
								)
							}
						}
					}
				}
			}

			// Wrong session, wrong requestID, and closed omnibar must be ignored.
			if case .ignoredStale = deliverSnapshot(session: 999, reqID: activeReqID, gen: 1, url: "https://wrong.example") {} else {
				preconditionFailure("Wrong session must be rejected")
			}
			if case .ignoredStale = deliverSnapshot(session: 500, reqID: activeReqID - 1, gen: 1, url: "https://oldreq.example") {} else {
				preconditionFailure("Stale requestID must be rejected")
			}
			if case .ignoredStale = deliverSnapshot(session: 500, reqID: activeReqID, gen: 1, url: "https://closed.example", open: false) {} else {
				preconditionFailure("Closed omnibar completion must be rejected")
			}

			// Fresh generation 2 succeeds and consumes pendingSubmit.
			guard case .present(let gen2Res, let autoSubmit) = deliverSnapshot(session: 500, reqID: activeReqID, gen: 2, url: "https://docs.example") else {
				preconditionFailure("Generation 2 must present")
			}
			precondition(gen2Res != nil && autoSubmit == true && controller.snapshotGeneration == 2 && controller.pendingSubmit == nil)

			// Equal or older generation (<= 2) must be rejected as stale.
			if case .ignoredStale = deliverSnapshot(session: 500, reqID: activeReqID, gen: 2, url: "https://dup.example") {} else {
				preconditionFailure("Duplicate generation must be ignored")
			}
			if case .ignoredStale = deliverSnapshot(session: 500, reqID: activeReqID, gen: 1, url: "https://older.example") {} else {
				preconditionFailure("Older generation must be ignored")
			}
		}
	}

	// MARK: - 2. SplitAndPeekController: Peek Promotion/Dismissal & Split Focus/Swap/Equalize

	private static func testSplitAndPeekControllerPeekLifecycleAndSplitOperations() {
		let host = TestSDKHost(capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.publicSuffix)
		let suiteName = "com.riarc.tests.phase3b.splitpeek.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		host.withAPI { api in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let coordinator = BrowserSessionCoordinator(api: api, store: store, showWindow: false, preferences: prefs)
			defer { coordinator.stop() }

			let activeSpace = coordinator.state.activeSpace!
			let profileHandle = coordinator.profileHandle(for: activeSpace.profileID)!
			host.emitProfileReady(profileHandle)

			let splitCtrl = coordinator.appCore.splitAndPeekController

			// Host policy: same registrable domain stays in tab, external domain routes to Peek.
			let pinnedItem = SidebarItemRecord(
				profileID: activeSpace.profileID, spaceID: activeSpace.id, section: .pinned, kind: .tab,
				title: "Mail", anchorURL: "https://mail.google.com/inbox", currentURL: "https://mail.google.com/inbox"
			)
			precondition(!splitCtrl.shouldRouteToPeekOnNavigationPolicy(targetURL: "https://docs.google.com/doc", sourceItem: pinnedItem))
			precondition(splitCtrl.shouldRouteToPeekOnNavigationPolicy(targetURL: "https://example.org/article", sourceItem: pinnedItem))

			// Peek open, event reduction, and dismissal via coordinator -> SplitAndPeekController.
			let opened = coordinator.openURLInPeek(url: "https://peek.example/start", profileID: activeSpace.profileID, sourceItemID: nil)
			precondition(opened && splitCtrl.activePeek != nil && splitCtrl.peekSourceBounds != nil)
			let peekHandle = splitCtrl.activePeek!.handle
			host.emitTitleChanged(profile: profileHandle, tab: peekHandle, title: "Peek Title")
			precondition(splitCtrl.activePeek?.title == "Peek Title")
			coordinator.dismissPeek(restoreFocus: true)
			precondition(splitCtrl.activePeek == nil && host.closedTabs.contains(peekHandle))

			// Peek promotion to Today tab transfers live handle & state cleanly.
			precondition(coordinator.openURLInPeek(url: "https://promote.example/page", profileID: activeSpace.profileID, sourceItemID: nil))
			let promotedHandle = splitCtrl.activePeek!.handle
			let promotedItem = coordinator.promotePeekToTodayTab()
			precondition(promotedItem != nil && splitCtrl.activePeek == nil)
			precondition(coordinator.liveHandle(for: promotedItem!.id) == promotedHandle)

			// Split View creation, focus cycling, expand/equalize, and pane swap.
			let secondPane = coordinator.createNewSplitPane(direction: .right)
			precondition(secondPane != nil)
			let group = coordinator.state.activeSplitGroup!
			let membersBefore = coordinator.state.splitMembers(for: group.id)
			precondition(membersBefore.count == 2)
			precondition(splitCtrl.focusedSplitPaneItemID == secondPane!.id)

			let nextFocus = splitCtrl.nextSplitPaneItemID(in: membersBefore, currentItemID: membersBefore[0].id, forward: true)
			precondition(nextFocus == membersBefore[1].id)
			let prevFocus = splitCtrl.nextSplitPaneItemID(in: membersBefore, currentItemID: membersBefore[0].id, forward: false)
			precondition(prevFocus == membersBefore[1].id)

			coordinator.expandOrRestoreCurrentSplit()
			precondition(coordinator.isCurrentSplitExpanded())
			coordinator.equalizeSplitRatios(groupID: group.id)
			precondition(!coordinator.isCurrentSplitExpanded())
			let equalized = coordinator.state.splitGroup(for: group.id)!.ratios
			precondition(abs(equalized[0] - 0.5) < 0.01 && abs(equalized[1] - 0.5) < 0.01)

			precondition(coordinator.swapSplitPanes(groupID: group.id, firstItemID: membersBefore[0].id, secondItemID: membersBefore[1].id))
			let membersAfter = coordinator.state.splitMembers(for: group.id)
			precondition(membersAfter.map(\.id) == [membersBefore[1].id, membersBefore[0].id])
		}
	}

	// MARK: - 3. WebPlatformModalController: Queuing & notify: false Transfer Dismissal

	private static func testWebPlatformModalControllerQueuingAndNotifyFalseWindowTransfer() {
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.jsDialogs | EngineCapabilities.httpAuth
		)
		host.withAPI(customize: { api in
			api.tab_need_beforeunload = { _, outNeeded in outNeeded?.pointee = 0; return RI_OK }
			api.tab_dispatch_beforeunload = { _, _ in RI_OK }
		}) { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			let modalCtrl = WebPlatformModalController(engineGateway: gateway)

			let windowA = NSWindow(
				contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
				styleMask: [.titled, .closable], backing: .buffered, defer: false
			)
			let windowB = NSWindow(
				contentRect: NSRect(x: 100, y: 100, width: 640, height: 480),
				styleMask: [.titled, .closable], backing: .buffered, defer: false
			)
			windowA.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
			windowB.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))

			// Queue 1: JS prompt on tab 401; Queue 2: HTTP Auth on tab 402.
			let jsEvent = EngineEvent(
				type: RI_JS_DIALOG_REQUESTED, profile: 1, tab: 401, requestID: 9001,
				url: "https://app.example",
				jsDialog: SDKJsDialog(type: .prompt, origin: "https://app.example", message: "Name?", defaultPromptText: "Alice", isReload: false)
			)
			let authEvent = EngineEvent(
				type: RI_AUTH_REQUESTED, profile: 1, tab: 402, requestID: 9002,
				url: "https://auth.example",
				authChallenge: SDKAuthChallenge(host: "auth.example", port: 443, realm: "Admin", scheme: "Basic", isProxy: false)
			)

			modalCtrl.handleJsDialogRequested(jsEvent, in: windowA)
			modalCtrl.handleAuthRequested(authEvent, in: windowA)
			precondition(modalCtrl.activeJsDialogModalRequestID == 9001)
			precondition(modalCtrl.modalQueue == [.auth(9002)])
			precondition(ArcModalPresenter.isPresented(in: windowA))

			// Transfer tab 401 from Window A to Window B with notify: false.
			let transferred = modalCtrl.dismissForWindowTransfer(forTabHandle: 401, in: windowA, notify: false)
			precondition(transferred == TransferredWebPlatformModal(entry: .jsDialog(9001), tabHandle: 401))
			precondition(!ArcModalPresenter.isPresented(in: windowA), "Window A overlay must be dismissed")
			precondition(modalCtrl.activeModal == nil)
			precondition(host.jsDialogResponses.isEmpty, "notify: false MUST NOT send negative JS dialog response to SDK")
			precondition(host.authResponses.isEmpty, "notify: false MUST NOT cancel queued auth request")
			precondition(modalCtrl.pendingJsDialogs[9001] != nil, "Pending JS dialog must remain alive for destination window")
			precondition(modalCtrl.modalQueue == [.jsDialog(9001), .auth(9002)], "Transferred modal must stay at head of FIFO queue")

			// Destination Window B presents the transferred modal cleanly and resolves it positively.
			modalCtrl.presentNextModalIfNeeded(in: windowB)
			precondition(modalCtrl.activeJsDialogModalRequestID == 9001)
			precondition(ArcModalPresenter.isPresented(in: windowB))
			let status = modalCtrl.respondToJsDialog(9001, accept: true, promptText: "Transferred", in: windowB)
			precondition(status == RI_OK)
			precondition(host.jsDialogResponses == [TestSDKHost.JsDialogResponse(requestID: 9001, accept: true, promptText: "Transferred")])

			// Next queued HTTP Auth modal automatically advances in Window B; test notify: true cancellation.
			precondition(modalCtrl.activeAuthModalRequestID == 9002)
			let cancelled = modalCtrl.dismissForWindowTransfer(forTabHandle: 402, in: windowB, notify: true)
			precondition(cancelled == nil)
			precondition(host.authResponses == [TestSDKHost.AuthResponse(requestID: 9002, accept: false, username: nil)])

			ArcModalPresenter.dismiss(in: windowA, animated: false, notify: false)
			ArcModalPresenter.dismiss(in: windowB, animated: false, notify: false)
		}
	}

	// MARK: - 4. ExtensionService: Synchronous Popup Attribution Surviving Async Queue Drain (Impl BLOCKER-8)

	private final class StubExtensionsDelegate: ExtensionsControllerDelegate {
		var tabHandle: EngineTabHandle = .invalid
		var presentedEvents: [(event: SDKExtensionPopupEvent, anchorRect: NSRect?)] = []
		var closedPopups: [EnginePopupHandle] = []

		func extensionsControllerActiveTabContext() -> (
			profileID: UUID?, profileHandle: EngineProfileHandle?, windowHandle: EngineWindowHandle?,
			tabHandle: EngineTabHandle?, tabURL: String?, splitTabHandles: [EngineTabHandle]
		) {
			(nil, nil, nil, tabHandle, nil, [])
		}
		func extensionsControllerProfileID(forHandle profileHandle: EngineProfileHandle) -> UUID? { nil }
		func extensionsControllerProfileHandle(forID profileID: UUID) -> EngineProfileHandle? { nil }
		func extensionsControllerAnchorScreenRect(forExtensionID extensionID: String, preferredView: NSView?) -> NSRect? { nil }
		func extensionsControllerPresentPopup(event: SDKExtensionPopupEvent, anchorScreenRect: NSRect?) {
			presentedEvents.append((event, anchorScreenRect))
		}
		func extensionsControllerResizePopup(event: SDKExtensionPopupEvent) {}
		func extensionsControllerClosePopup(popupHandle: EnginePopupHandle, initiatedBySDK: Bool) {
			closedPopups.append(popupHandle)
		}
		func extensionsControllerActivePopupHandle() -> (handle: EnginePopupHandle, extensionID: String, tabHandle: EngineTabHandle)? { nil }
		func extensionsControllerCanPresentPrompt() -> Bool { true }
		func extensionsControllerPresentPrompt(_ request: SDKExtensionPromptRequest) {}
		func extensionsControllerDismissPrompt(requestID: UInt64) {}
		func extensionsControllerDidCompleteInstall(extensionID: String, extensionName: String, profileID: UUID) {}
		func extensionsControllerDidFailInstall(message: String, profileID: UUID) {}
		func extensionsControllerDidUpdateActiveExtensions() {}
		func extensionsControllerIsWindowVisibleForMenus() -> Bool { false }
	}

	private static var nextMockPopupHandle: ri_handle = 8100

	private static func testExtensionServiceSynchronousPopupAttributionSurvivesAsyncDrain() {
		nextMockPopupHandle = 8100
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.extensions
		)
		let suiteName = "com.riarc.tests.phase3b.ext.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		host.withAPI(customize: { api in
			api.profile_list_extensions = { _, _, _, _ in RI_OK }
			api.extension_popup_attach = { _, _ in RI_OK }
			api.extension_popup_close = { _ in RI_OK }
			api.tab_invoke_extension_action = { _, _, outPopup in
				Phase3BControllersTests.nextMockPopupHandle += 1
				outPopup?.pointee = Phase3BControllersTests.nextMockPopupHandle
				return RI_OK
			}
		}) { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			precondition(gateway.installEventCallback() == RI_OK)

			let service = ExtensionService(engineGateway: gateway, preferences: prefs, showWindow: false)
			defer { service.shutdown() }
			let stubDelegate = StubExtensionsDelegate()
			service.extensionsController.delegate = stubDelegate

			gateway.eventHandler = { event in
				_ = service.handleEvent(event)
			}

			let windowA = WindowID()
			let windowB = WindowID()
			let rectA = NSRect(x: 120, y: 840, width: 28, height: 28)
			let rectB = NSRect(x: 960, y: 720, width: 28, height: 28)

			// Queue both invocations + async RI_EXTENSION_POPUP_OPENED events inside a mutation scope
			// so Window B's invocation happens BEFORE Window A's RI_EXTENSION_POPUP_OPENED drains!
			gateway.withMutationScope {
				precondition(service.invokeAction(extensionID: "ext_alpha", tabHandle: 301, windowID: windowA, anchorScreenRect: rectA) == RI_OK)
				precondition(service.invokeAction(extensionID: "ext_beta", tabHandle: 302, windowID: windowB, anchorScreenRect: rectB) == RI_OK)

				// Both attributions must be synchronously recorded by out_popup handle before drain.
				let attrA = service.pendingPopupAttribution(forPopupHandle: 8101)
				let attrB = service.pendingPopupAttribution(forPopupHandle: 8102)
				precondition(attrA == ExtensionPopupAttribution(popupHandle: 8101, extensionID: "ext_alpha", tabHandle: 301, invokingWindowID: windowA, anchorScreenRect: rectA))
				precondition(attrB == ExtensionPopupAttribution(popupHandle: 8102, extensionID: "ext_beta", tabHandle: 302, invokingWindowID: windowB, anchorScreenRect: rectB))

				// Emit RI_EXTENSION_POPUP_OPENED for 8101 (Window A) while queued in EngineEventQueue.
				"ext_alpha".withCString { cExt in
					var popupData = ri_extension_popup_data()
					popupData.struct_size = UInt32(MemoryLayout<ri_extension_popup_data>.size)
					popupData.popup = 8101
					popupData.extension_id = cExt
					popupData.width = 360
					popupData.height = 480
					withUnsafePointer(to: &popupData) { dataPtr in
						host.emitEvent { event in
							event.type = RI_EXTENSION_POPUP_OPENED
							event.profile = 1
							event.tab = 301
							event.related_tab = 8101
							event.extension_popup = dataPtr
						}
					}
				}
				precondition(stubDelegate.presentedEvents.isEmpty, "Event must stay queued until mutation scope exits")
			}

			// After async EngineEventQueue drain: popup 8101 must receive Window A's exact anchorRect & attribution,
			// NOT Window B's, and popup 8102's pending attribution must still be preserved!
			precondition(stubDelegate.presentedEvents.count == 1)
			precondition(stubDelegate.presentedEvents[0].event.popupHandle == 8101)
			precondition(stubDelegate.presentedEvents[0].anchorRect == rectA)
			precondition(service.activePopupAttribution?.invokingWindowID == windowA)
			precondition(service.pendingPopupAttribution(forPopupHandle: 8101) == nil)
			precondition(service.pendingPopupAttribution(forPopupHandle: 8102)?.invokingWindowID == windowB)

			// Now drain popup 8102 (Window B) and verify its attribution and subsequent close cleanup.
			"ext_beta".withCString { cExt in
				var popupData = ri_extension_popup_data()
				popupData.struct_size = UInt32(MemoryLayout<ri_extension_popup_data>.size)
				popupData.popup = 8102
				popupData.extension_id = cExt
				popupData.width = 400
				popupData.height = 500
				withUnsafePointer(to: &popupData) { dataPtr in
					host.emitEvent { event in
						event.type = RI_EXTENSION_POPUP_OPENED
						event.profile = 1
						event.tab = 302
						event.related_tab = 8102
						event.extension_popup = dataPtr
					}
				}
			}
			precondition(stubDelegate.presentedEvents.count == 2)
			precondition(stubDelegate.presentedEvents[1].anchorRect == rectB)
			precondition(service.activePopupAttribution?.invokingWindowID == windowB)
			precondition(service.pendingPopupAttribution(forPopupHandle: 8102) == nil)

			host.emit(RI_EXTENSION_POPUP_CLOSED, profile: 1, tab: 302, relatedTab: 8102)
			precondition(service.activePopupAttribution == nil)
			precondition(stubDelegate.closedPopups.contains(8102))
		}
	}
}
