import AppKit
import Foundation

enum LittleArcAndATCTests {
	private enum MockSDK {
		static var callback: ri_event_callback?
		static var context: UnsafeMutableRawPointer?
		static var nextProfileHandle: ri_handle = 100
		static var nextTabHandle: ri_handle = 1000

		static var createdTabs: [(profile: ri_handle, url: String, handle: ri_handle)] = []
		static var attachedTabs: [(handle: ri_handle, host: UnsafeMutableRawPointer?)] = []
		static var detachedTabs: [ri_handle] = []
		static var closedTabs: [ri_handle] = []
		static var navigatedTabs: [(handle: ri_handle, url: String)] = []
		static var reloadedTabs: [(handle: ri_handle, ignoreCache: Int32)] = []
		static var backTabs: [ri_handle] = []
		static var forwardTabs: [ri_handle] = []
		static var stoppedTabs: [ri_handle] = []
		static var navPolicyDecisions: [(requestID: UInt64, decision: ri_navigation_policy_decision)] = []

		static func reset() {
			callback = nil
			context = nil
			nextProfileHandle = 100
			nextTabHandle = 1000
			createdTabs.removeAll()
			attachedTabs.removeAll()
			detachedTabs.removeAll()
			closedTabs.removeAll()
			navigatedTabs.removeAll()
			reloadedTabs.removeAll()
			backTabs.removeAll()
			forwardTabs.removeAll()
			stoppedTabs.removeAll()
			navPolicyDecisions.removeAll()
		}

		static func makeAPI() -> ri_api_v2 {
			var api = ri_api_v2()
			api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
			api.api_version = RI_API_VERSION_2
			api.set_event_callback = { cb, ctx in
				MockSDK.callback = cb
				MockSDK.context = ctx
				return RI_OK
			}
			api.profile_open = { _, outHandle in
				let h = MockSDK.nextProfileHandle
				MockSDK.nextProfileHandle += 1
				outHandle?.pointee = h
				return RI_OK
			}
			api.profile_close = { _ in RI_OK }
			api.tab_create = { profile, urlPtr, outHandle in
				let h = MockSDK.nextTabHandle
				MockSDK.nextTabHandle += 1
				let url = urlPtr.map { String(cString: $0) } ?? ""
				MockSDK.createdTabs.append((profile, url, h))
				outHandle?.pointee = h
				return RI_OK
			}
			api.tab_attach = { handle, host in
				MockSDK.attachedTabs.append((handle, host))
				return RI_OK
			}
			api.tab_detach = { handle in
				MockSDK.detachedTabs.append(handle)
				return RI_OK
			}
			api.tab_close = { handle in
				MockSDK.closedTabs.append(handle)
				return RI_OK
			}
			api.tab_set_visible = { _, _ in RI_OK }
			api.tab_focus = { _ in RI_OK }
			api.tab_resign_focus = { _ in RI_OK }
			api.tab_navigate = { handle, urlPtr in
				let url = urlPtr.map { String(cString: $0) } ?? ""
				MockSDK.navigatedTabs.append((handle, url))
				return RI_OK
			}
			api.tab_reload = { handle, ignoreCache in
				MockSDK.reloadedTabs.append((handle, ignoreCache))
				return RI_OK
			}
			api.tab_back = { handle in
				MockSDK.backTabs.append(handle)
				return RI_OK
			}
			api.tab_forward = { handle in
				MockSDK.forwardTabs.append(handle)
				return RI_OK
			}
			api.tab_stop = { handle in
				MockSDK.stoppedTabs.append(handle)
				return RI_OK
			}
			api.tab_respond_navigation_policy = { reqID, decision in
				MockSDK.navPolicyDecisions.append((reqID, decision))
				return RI_OK
			}
			return api
		}

		static func emitProfileReady(_ profileHandle: ri_handle) {
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_PROFILE_READY
			event.profile = profileHandle
			event.code = Int32(RI_OK.rawValue)
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}

		static func emitOpenURL(_ urlString: String) {
			urlString.withCString { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_OPEN_URL_REQUESTED
				event.url = ptr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}

		static func emitNavigationCommitted(tab: ri_handle, url: String) {
			url.withCString { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_NAVIGATION_COMMITTED
				event.tab = tab
				event.url = ptr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}

		static func emitTitleChanged(tab: ri_handle, title: String) {
			title.withCString { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_TITLE_CHANGED
				event.tab = tab
				event.text = ptr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}

		static func emitNavState(tab: ri_handle, canGoBack: Bool, canGoForward: Bool, isLoading: Bool) {
			var flags: Int32 = 0
			if canGoBack { flags |= Int32(RI_NAV_CAN_GO_BACK) }
			if canGoForward { flags |= Int32(RI_NAV_CAN_GO_FORWARD) }
			if isLoading { flags |= Int32(RI_NAV_IS_LOADING) }
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAV_STATE_CHANGED
			event.tab = tab
			event.code = flags
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}

		static func emitNavigationPolicyRequest(tab: ri_handle, requestID: UInt64, url: String) {
			url.withCString { ptr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_NAVIGATION_POLICY_REQUESTED
				event.tab = tab
				event.request_id = requestID
				event.url = ptr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "org.riarc.tests.littleArcATC.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (defaults, suiteName)
	}

	private static func makeKeyEvent(
		characters: String,
		modifiers: NSEvent.ModifierFlags,
		keyCode: UInt16
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	static func runAll() {
		testAirTrafficControlPatternMatchingAndValidation()
		testAirTrafficControlRulePriorityAndPreferencesIsolation()
		testExternalURLRoutingToSpacesProfilesAndLittleArc()
		testLittleArcPromotionWithoutReloadAndEphemeralTeardown()
		testLittleArcShortcutsInputCopyAndHeadlessSafety()
	}

	// MARK: - 1. Pattern Matching & Validation

	static func testAirTrafficControlPatternMatchingAndValidation() {
		// Exact domain matching (including optional www. and case insensitivity, never suffix spoofing).
		precondition(AirTrafficControlMatcher.matches(urlString: "https://github.com/riarc/riarc", pattern: "github.com"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://www.github.com/pulls", pattern: "github.com"))
		precondition(AirTrafficControlMatcher.matches(urlString: "http://GITHUB.COM/", pattern: "github.com"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://notgithub.com/riarc", pattern: "github.com"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://github.com.evil.org/", pattern: "github.com"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://gist.github.com/", pattern: "github.com"))

		// Wildcard subdomain matching (*.figma.com matches apex + any subdomain depth, never spoofed host).
		precondition(AirTrafficControlMatcher.matches(urlString: "https://www.figma.com/file/123", pattern: "*.figma.com"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://help.figma.com/hc", pattern: "*.figma.com"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://a.b.figma.com/design", pattern: "*.figma.com"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://figma.com/file/123", pattern: "*.figma.com"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://notfigma.com/file/123", pattern: "*.figma.com"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://figma.com.attacker.net/", pattern: "*.figma.com"))

		// Domain + path wildcard & segment prefix matching.
		precondition(AirTrafficControlMatcher.matches(urlString: "https://linear.app/team/ENG/issue/42", pattern: "linear.app/team/*"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://www.linear.app/team/", pattern: "linear.app/team/*"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://linear.app/settings", pattern: "linear.app/team/*"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://linear.app/teams/ENG", pattern: "linear.app/team/*"))

		precondition(AirTrafficControlMatcher.matches(urlString: "https://github.com/myorg", pattern: "github.com/myorg"))
		precondition(AirTrafficControlMatcher.matches(urlString: "https://github.com/myorg/repo", pattern: "github.com/myorg"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "https://github.com/myorg2/repo", pattern: "github.com/myorg"))

		// Explicit scheme and port constraints.
		precondition(AirTrafficControlMatcher.matches(urlString: "https://docs.example.com/api/v2", pattern: "https://docs.example.com/api/*"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "http://docs.example.com/api/v2", pattern: "https://docs.example.com/api/*"))
		precondition(AirTrafficControlMatcher.matches(urlString: "http://localhost:3000/app", pattern: "localhost:3000"))
		precondition(!AirTrafficControlMatcher.matches(urlString: "http://localhost:8080/app", pattern: "localhost:3000"))

		// Validation rejects empty, whitespace, bare wildcards, malformed dots, and out-of-range ports.
		precondition(!AirTrafficControlMatcher.isValidPattern(""))
		precondition(!AirTrafficControlMatcher.isValidPattern("   "))
		precondition(!AirTrafficControlMatcher.isValidPattern("git hub.com"))
		precondition(!AirTrafficControlMatcher.isValidPattern("*"))
		precondition(!AirTrafficControlMatcher.isValidPattern("*."))
		precondition(!AirTrafficControlMatcher.isValidPattern(".github.com"))
		precondition(!AirTrafficControlMatcher.isValidPattern("localhost:99999"))
		precondition(AirTrafficControlMatcher.isValidPattern("*.figma.com"))
		precondition(AirTrafficControlMatcher.isValidPattern("linear.app/team/*"))
	}

	// MARK: - 2. Rule Priority & Isolated Preferences Persistence

	static func testAirTrafficControlRulePriorityAndPreferencesIsolation() {
		let standardBefore = UserDefaults.standard.dictionaryRepresentation()
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let profilePersonal = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 0)
		let profileWork = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let spacePersonal = SpaceRecord(profileID: profilePersonal.id, name: "Personal", sortOrder: 0)
		let spaceWork = SpaceRecord(profileID: profileWork.id, name: "Work", sortOrder: 1)
		let deletedSpaceID = UUID()
		let spaces = [spacePersonal, spaceWork]

		let prefs = BrowserPreferences(userDefaults: defaults)
		precondition(prefs.externalLinkDefaultDestination == .activeSpace)
		precondition(prefs.airTrafficControlRules.isEmpty)

		let vm = SettingsViewModel(preferences: prefs)
		vm.profiles = [profilePersonal, profileWork]
		vm.spaces = spaces

		let ruleDeletedSpace = vm.addAirTrafficControlRule(
			pattern: "github.com",
			destination: .space(deletedSpaceID)
		)!
		let ruleSpecific = vm.addAirTrafficControlRule(
			pattern: "linear.app/team/*",
			destination: .space(spaceWork.id)
		)!
		let ruleGeneral = vm.addAirTrafficControlRule(
			pattern: "linear.app",
			destination: .littleArc(profileID: nil)
		)!
		let ruleDisabled = vm.addAirTrafficControlRule(
			pattern: "*.figma.com",
			destination: .space(spaceWork.id)
		)!
		vm.setAirTrafficControlRuleEnabled(false, id: ruleDisabled.id)
		prefs.externalLinkDefaultDestination = .littleArc

		// Reload from the isolated UserDefaults suite and verify persistence.
		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.externalLinkDefaultDestination == .littleArc)
		precondition(reloaded.airTrafficControlRules.count == 4)
		precondition(reloaded.airTrafficControlRules[1].id == ruleSpecific.id)
		precondition(reloaded.airTrafficControlRules[3].isEnabled == false)

		// First matching enabled rule wins: linear.app/team/ENG hits ruleSpecific before ruleGeneral.
		let teamResolution = AirTrafficControlRouter.resolve(
			urlString: "https://linear.app/team/ENG/issue/7",
			rules: reloaded.airTrafficControlRules,
			defaultDestination: reloaded.externalLinkDefaultDestination,
			spaces: spaces,
			activeSpaceID: spacePersonal.id
		)
		precondition(teamResolution == .space(spaceWork, matchedRuleID: ruleSpecific.id))

		// Reorder priority: moving ruleGeneral above ruleSpecific changes the winner.
		reloaded.moveAirTrafficControlRule(id: ruleGeneral.id, offset: -1)
		let reorderedResolution = AirTrafficControlRouter.resolve(
			urlString: "https://linear.app/team/ENG/issue/7",
			rules: reloaded.airTrafficControlRules,
			defaultDestination: reloaded.externalLinkDefaultDestination,
			spaces: spaces,
			activeSpaceID: spacePersonal.id
		)
		precondition(reorderedResolution == .littleArc(preferredProfileID: profilePersonal.id, matchedRuleID: ruleGeneral.id))

		// Disabled rule is skipped and falls through to default destination (.littleArc).
		let figmaResolution = AirTrafficControlRouter.resolve(
			urlString: "https://www.figma.com/file/abc",
			rules: reloaded.airTrafficControlRules,
			defaultDestination: reloaded.externalLinkDefaultDestination,
			spaces: spaces,
			activeSpaceID: spacePersonal.id
		)
		precondition(figmaResolution == .littleArc(preferredProfileID: profilePersonal.id, matchedRuleID: nil))

		// Rule pointing to deleted Space is safely skipped and falls through to default.
		let deletedSpaceFallback = AirTrafficControlRouter.resolve(
			urlString: "https://github.com/apple/swift",
			rules: reloaded.airTrafficControlRules,
			defaultDestination: .activeSpace,
			spaces: spaces,
			activeSpaceID: spacePersonal.id
		)
		precondition(deletedSpaceFallback == .space(spacePersonal, matchedRuleID: nil))
		precondition(ruleDeletedSpace.destination == .space(deletedSpaceID))

		// Reset restores defaults cleanly.
		reloaded.resetAllPreferences()
		precondition(reloaded.externalLinkDefaultDestination == .activeSpace)
		precondition(reloaded.airTrafficControlRules.isEmpty)

		// Verify zero UserDefaults.standard leaks for ATC keys.
		let standardAfter = UserDefaults.standard.dictionaryRepresentation()
		precondition(
			standardBefore["riarc.pref.links.externalLinkDefaultDestination"] == nil
				&& standardAfter["riarc.pref.links.externalLinkDefaultDestination"] == nil,
			"externalLinkDefaultDestination must never leak to UserDefaults.standard"
		)
		precondition(
			standardBefore["riarc.pref.links.airTrafficControlRules"] == nil
				&& standardAfter["riarc.pref.links.airTrafficControlRules"] == nil,
			"airTrafficControlRules must never leak to UserDefaults.standard"
		)
	}

	// MARK: - 3. External URL Routing (Target Space / Profile vs Little Arc)

	static func testExternalURLRoutingToSpacesProfilesAndLittleArc() {
		MockSDK.reset()
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let store = try! WorkspaceStore.inMemory()
		let profilePersonal = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 0)
		let profileWork = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let spacePersonal = SpaceRecord(profileID: profilePersonal.id, name: "Personal", sortOrder: 0)
		let spaceResearch = SpaceRecord(profileID: profilePersonal.id, name: "Research", sortOrder: 1)
		let spaceWork = SpaceRecord(profileID: profileWork.id, name: "Work", sortOrder: 2)
		try! store.createProfile(profilePersonal)
		try! store.createProfile(profileWork)
		try! store.createSpace(spacePersonal)
		try! store.createSpace(spaceResearch)
		try! store.createSpace(spaceWork)
		try! store.setActiveSpace(id: spacePersonal.id)

		prefs.externalLinkDefaultDestination = .littleArc
		prefs.addAirTrafficControlRule(
			AirTrafficControlRule(pattern: "github.com", destination: .space(spaceWork.id))
		)
		prefs.addAirTrafficControlRule(
			AirTrafficControlRule(pattern: "arxiv.org/*", destination: .space(spaceResearch.id))
		)

		var api = MockSDK.makeAPI()
		let clipboard = IsolatedTestClipboard()
		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let personalHandle = coordinator.profileHandle(for: profilePersonal.id)!
			MockSDK.emitProfileReady(personalHandle)

			// 1. Unmatched external URL follows default destination (.littleArc) without polluting workspace SQLite.
			let itemsBeforeLittleArc = try! store.loadItems().count
			MockSDK.emitOpenURL("https://news.ycombinator.com/item?id=1")
			precondition(coordinator.littleArcWindows.count == 1, "unmatched URL with Little Arc default must open Little Arc")
			precondition(try! store.loadItems().count == itemsBeforeLittleArc, "Little Arc must not insert items into workspace DB")
			precondition(!coordinator.undoStack.canUndo, "Little Arc must not pollute Undo stack")

			// 2. External URL matching same-profile non-active Space (Research) routes specifically to Research, NOT Personal.
			MockSDK.emitOpenURL("https://arxiv.org/abs/2501.00001")
			precondition(coordinator.activeSpace?.id == spaceResearch.id, "ATC rule must switch to Research Space")
			precondition(coordinator.activeItem?.spaceID == spaceResearch.id, "tab must be inserted into Research Space")
			precondition(coordinator.activeItem?.effectiveURL == "https://arxiv.org/abs/2501.00001")

			// 3. External URL matching a Space in a DIFFERENT (not-yet-ready) Profile opens that Profile and drains on RI_PROFILE_READY.
			let tabsBeforeWorkRoute = MockSDK.createdTabs.count
			MockSDK.emitOpenURL("https://github.com/riarc/riarc")
			let workProfileHandle = coordinator.profileHandle(for: profileWork.id)
			precondition(workProfileHandle != nil, "routing to Work Space must start opening Work profile")
			precondition(MockSDK.createdTabs.count == tabsBeforeWorkRoute, "unready profile must queue routed URL until RI_PROFILE_READY")

			MockSDK.emitProfileReady(workProfileHandle!)
			precondition(coordinator.activeSpace?.id == spaceWork.id, "queued ATC route must activate Work Space on RI_PROFILE_READY")
			precondition(coordinator.activeItem?.profileID == profileWork.id)
			precondition(coordinator.activeItem?.spaceID == spaceWork.id)
			precondition(coordinator.activeItem?.effectiveURL == "https://github.com/riarc/riarc")
			precondition(MockSDK.createdTabs.last?.profile == workProfileHandle)
		}
	}

	// MARK: - 4. Live WebContents Promotion Without Reload & Ephemeral Teardown

	static func testLittleArcPromotionWithoutReloadAndEphemeralTeardown() {
		MockSDK.reset()
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spacePersonal = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let spaceStudio = SpaceRecord(profileID: profile.id, name: "Studio", sortOrder: 1)
		try! store.createProfile(profile)
		try! store.createSpace(spacePersonal)
		try! store.createSpace(spaceStudio)
		try! store.setActiveSpace(id: spacePersonal.id)

		var api = MockSDK.makeAPI()
		let clipboard = IsolatedTestClipboard()
		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profileHandle)

			// Open Little Arc on a real page.
			let controller = coordinator.openLittleArc(
				urlString: "https://www.figma.com/file/xyz",
				preferredProfileID: profile.id,
				preferredSpaceID: spaceStudio.id
			)!
			let liveHandle = controller.tabHandle.rawValue
			MockSDK.emitNavigationCommitted(tab: liveHandle, url: "https://www.figma.com/file/xyz")
			MockSDK.emitTitleChanged(tab: liveHandle, title: "Design System")
			MockSDK.emitNavState(tab: liveHandle, canGoBack: true, canGoForward: false, isLoading: false)

			// Navigation policy inside Little Arc must allow normal in-window navigation.
			MockSDK.emitNavigationPolicyRequest(tab: liveHandle, requestID: 77, url: "https://www.figma.com/file/xyz/page-2")
			precondition(MockSDK.navPolicyDecisions.last?.requestID == 77)
			precondition(MockSDK.navPolicyDecisions.last?.decision == RI_NAV_DECISION_ALLOW)

			// Record counts BEFORE promoting to prove ZERO reload / ZERO tab recreation / ZERO tab close.
			let createdBeforePromote = MockSDK.createdTabs.count
			let navigatedBeforePromote = MockSDK.navigatedTabs.count
			let reloadedBeforePromote = MockSDK.reloadedTabs.count
			let closedBeforePromote = MockSDK.closedTabs.count

			// Trigger Cmd+O promotion inside Little Arc window.
			let cmdO = makeKeyEvent(characters: "o", modifiers: .command, keyCode: 31)
			precondition(controller.handleKeyEquivalent(cmdO), "Cmd+O must promote Little Arc window")

			precondition(coordinator.littleArcWindows.isEmpty, "Little Arc window must close after promotion")
			precondition(MockSDK.createdTabs.count == createdBeforePromote, "promotion must NOT create a new WebContents")
			precondition(MockSDK.navigatedTabs.count == navigatedBeforePromote, "promotion must NOT re-navigate")
			precondition(MockSDK.reloadedTabs.count == reloadedBeforePromote, "promotion must NOT reload the page")
			precondition(MockSDK.closedTabs.count == closedBeforePromote, "promotion must NOT close the live WebContents")
			precondition(MockSDK.detachedTabs.contains(liveHandle), "promotion must detach WebContents from Little Arc host")

			let promotedItem = coordinator.activeItem!
			precondition(coordinator.activeSpace?.id == spaceStudio.id, "promotion must activate the target Space")
			precondition(promotedItem.spaceID == spaceStudio.id)
			precondition(promotedItem.section == .today)
			precondition(promotedItem.title == "Design System")
			precondition(promotedItem.effectiveURL == "https://www.figma.com/file/xyz")
			precondition(coordinator.liveHandle(for: promotedItem.id) == liveHandle,
			             "promoted Today tab must reuse the exact live Chromium WebContents handle")
			precondition(coordinator.runtimeState(for: promotedItem.id)?.canGoBack == true,
			             "promotion must preserve live back/forward navigation state")

			// Verify Cmd+Shift+O also promotes directly without reload.
			let controller2 = coordinator.openLittleArc(
				urlString: "https://example.com/docs",
				preferredProfileID: profile.id,
				preferredSpaceID: spacePersonal.id
			)!
			let liveHandle2 = controller2.tabHandle.rawValue
			let createdBeforeShiftO = MockSDK.createdTabs.count
			let cmdShiftO = makeKeyEvent(characters: "O", modifiers: [.command, .shift], keyCode: 31)
			precondition(controller2.handleKeyEquivalent(cmdShiftO), "Cmd+Shift+O must promote Little Arc window")
			precondition(MockSDK.createdTabs.count == createdBeforeShiftO)
			precondition(coordinator.activeSpace?.id == spacePersonal.id)
			precondition(coordinator.liveHandle(for: coordinator.activeItem!.id) == liveHandle2)

			// Verify ephemeral close destroys tab cleanly without polluting SQLite, Archives, or Undo stack.
			let itemsBeforeEphemeral = try! store.loadItems().count
			let archivesBeforeEphemeral = coordinator.state.streams.archives.count
			let undoNameBefore = coordinator.undoStack.undoActionName

			let ephemeral = coordinator.openLittleArc(urlString: "https://ephemeral.example/")!
			let ephemeralHandle = ephemeral.tabHandle.rawValue
			let cmdW = makeKeyEvent(characters: "w", modifiers: .command, keyCode: 13)
			precondition(ephemeral.handleKeyEquivalent(cmdW), "Cmd+W must close Little Arc")

			precondition(coordinator.littleArcWindows[ephemeralHandle] == nil)
			precondition(MockSDK.closedTabs.contains(ephemeralHandle), "closing Little Arc must destroy its ephemeral tab handle")
			precondition(try! store.loadItems().count == itemsBeforeEphemeral, "closing Little Arc must not pollute workspace DB")
			precondition(coordinator.state.streams.archives.count == archivesBeforeEphemeral, "closing Little Arc must not add to Archives")
			precondition(coordinator.undoStack.undoActionName == undoNameBefore, "closing Little Arc must not push onto Undo stack")
		}
	}

	// MARK: - 5. Cmd+Opt+N, Esc on Empty, URL Input, Copy Link Isolation & Headless Safety

	static func testLittleArcShortcutsInputCopyAndHeadlessSafety() {
		MockSDK.reset()
		let initialPasteboardChangeCount = NSPasteboard.general.changeCount
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		// Cmd+Opt+N parses to .newLittleArc.
		let cmdOptN = makeKeyEvent(characters: "n", modifiers: [.command, .option], keyCode: 45)
		precondition(BrowserCommand(event: cmdOptN) == .newLittleArc, "Cmd+Opt+N must map to .newLittleArc")

		var api = MockSDK.makeAPI()
		let clipboard = IsolatedTestClipboard()
		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: true, // Even with showWindow=true, headless .prohibited must never order visible desktop windows!
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let profileID = coordinator.activeSpace!.profileID
			let profileHandle = coordinator.profileHandle(for: profileID)!
			MockSDK.emitProfileReady(profileHandle)

			// Verify File -> New Little Arc Window exists with Cmd+Opt+N.
			let menu = coordinator.mainMenuController!
			let littleArcMenuItem = menu.fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .newLittleArc }
			precondition(littleArcMenuItem != nil, "File menu must include New Little Arc Window")
			precondition(littleArcMenuItem!.keyEquivalent == "n" && littleArcMenuItem!.keyEquivalentModifierMask == [.command, .option])

			// Invoke .newLittleArc -> opens blank Little Arc ready for URL entry.
			coordinator.perform(.newLittleArc)
			precondition(coordinator.littleArcWindows.count == 1)
			let blankController = coordinator.littleArcWindows.values.first!
			precondition(blankController.model.isBlankPage)
			precondition(blankController.model.isEditingURL)
			precondition(blankController.window?.isVisible == false,
			             "Little Arc window must never order visible on desktop when activationPolicy == .prohibited")

			// Esc on blank Little Arc closes it cleanly.
			let escEvent = makeKeyEvent(characters: "\u{1B}", modifiers: [], keyCode: 53)
			precondition(blankController.handleKeyEquivalent(escEvent), "Esc on empty Little Arc must close window")
			precondition(coordinator.littleArcWindows.isEmpty)
			precondition(MockSDK.closedTabs.contains(blankController.tabHandle.rawValue))

			// Open again, submit a domain, navigate, copy clean URL via isolated clipboard.
			coordinator.perform(.newLittleArc)
			let navController = coordinator.littleArcWindows.values.first!
			navController.model.draftURL = "example.com/article?utm_source=newsletter&id=9"
			navController.model.commitDraftURL()
			precondition(MockSDK.navigatedTabs.last?.handle == navController.tabHandle.rawValue)
			precondition(MockSDK.navigatedTabs.last?.url == "https://example.com/article?utm_source=newsletter&id=9")

			MockSDK.emitNavigationCommitted(
				tab: navController.tabHandle.rawValue,
				url: "https://example.com/article?utm_source=newsletter&id=9"
			)
			navController.model.onCopyURL?()
			precondition(clipboard.copiedStrings.last == "https://example.com/article?id=9",
			             "Copy Link in Little Arc must clean tracking parameters using isolated clipboard")
			precondition(NSPasteboard.general.changeCount == initialPasteboardChangeCount,
			             "Little Arc Copy Link test must never mutate NSPasteboard.general")
		}
	}
}
