import AppKit
import Foundation

enum LittleArcAndATCTests {
	private static func emitNavState(
		on host: TestSDKHost,
		tab: ri_handle,
		canGoBack: Bool,
		canGoForward: Bool,
		isLoading: Bool
	) {
		var flags: Int32 = 0
		if canGoBack { flags |= Int32(RI_NAV_CAN_GO_BACK) }
		if canGoForward { flags |= Int32(RI_NAV_CAN_GO_FORWARD) }
		if isLoading { flags |= Int32(RI_NAV_IS_LOADING) }
		host.emit(RI_NAV_STATE_CHANGED, tab: tab, code: flags)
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

		let host = TestSDKHost(capabilities: TestSDKHost.allCapabilities)
		let clipboard = IsolatedTestClipboard()
		host.withAPI { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let personalHandle = coordinator.profileHandle(for: profilePersonal.id)!
			host.emitProfileReady(personalHandle)

			// 1. Unmatched external URL follows default destination (.littleArc) without polluting workspace SQLite.
			let itemsBeforeLittleArc = try! store.loadItems().count
			host.emit(RI_OPEN_URL_REQUESTED, url: "https://news.ycombinator.com/item?id=1")
			precondition(coordinator.littleArcWindows.count == 1, "unmatched URL with Little Arc default must open Little Arc")
			precondition(try! store.loadItems().count == itemsBeforeLittleArc, "Little Arc must not insert items into workspace DB")
			precondition(!coordinator.undoStack.canUndo, "Little Arc must not pollute Undo stack")

			// 2. External URL matching same-profile non-active Space (Research) routes specifically to Research, NOT Personal.
			host.emit(RI_OPEN_URL_REQUESTED, url: "https://arxiv.org/abs/2501.00001")
			precondition(coordinator.activeSpace?.id == spaceResearch.id, "ATC rule must switch to Research Space")
			precondition(coordinator.activeItem?.spaceID == spaceResearch.id, "tab must be inserted into Research Space")
			precondition(coordinator.activeItem?.effectiveURL == "https://arxiv.org/abs/2501.00001")

			// 3. External URL matching a Space in a DIFFERENT (not-yet-ready) Profile opens that Profile and drains on RI_PROFILE_READY.
			let tabsBeforeWorkRoute = host.createdTabs.count
			host.emit(RI_OPEN_URL_REQUESTED, url: "https://github.com/riarc/riarc")
			let workProfileHandle = coordinator.profileHandle(for: profileWork.id)
			precondition(workProfileHandle != nil, "routing to Work Space must start opening Work profile")
			precondition(host.createdTabs.count == tabsBeforeWorkRoute, "unready profile must queue routed URL until RI_PROFILE_READY")

			host.emitProfileReady(workProfileHandle!)
			precondition(coordinator.activeSpace?.id == spaceWork.id, "queued ATC route must activate Work Space on RI_PROFILE_READY")
			precondition(coordinator.activeItem?.profileID == profileWork.id)
			precondition(coordinator.activeItem?.spaceID == spaceWork.id)
			precondition(coordinator.activeItem?.effectiveURL == "https://github.com/riarc/riarc")
			precondition(host.createdTabs.last?.profile == workProfileHandle)
		}
	}

	// MARK: - 4. Live WebContents Promotion Without Reload & Ephemeral Teardown

	static func testLittleArcPromotionWithoutReloadAndEphemeralTeardown() {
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

		let host = TestSDKHost(capabilities: TestSDKHost.allCapabilities)
		let clipboard = IsolatedTestClipboard()
		host.withAPI { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			host.emitProfileReady(profileHandle)

			// Open Little Arc on a real page.
			let controller = coordinator.openLittleArc(
				urlString: "https://www.figma.com/file/xyz",
				preferredProfileID: profile.id,
				preferredSpaceID: spaceStudio.id
			)!
			let liveHandle = controller.tabHandle.rawValue
			host.emitNavigationCommitted(profile: profileHandle, tab: liveHandle, url: "https://www.figma.com/file/xyz")
			host.emitTitleChanged(profile: profileHandle, tab: liveHandle, title: "Design System")
			emitNavState(on: host, tab: liveHandle, canGoBack: true, canGoForward: false, isLoading: false)

			// Navigation policy inside Little Arc must allow normal in-window navigation.
			host.emit(
				RI_NAVIGATION_POLICY_REQUESTED,
				profile: profileHandle,
				tab: liveHandle,
				requestID: 77,
				url: "https://www.figma.com/file/xyz/page-2"
			)
			precondition(host.navigationPolicyResponses.last?.requestID == 77)
			precondition(host.navigationPolicyResponses.last?.decision == RI_NAV_DECISION_ALLOW)

			// Record counts BEFORE promoting to prove ZERO reload / ZERO tab recreation / ZERO tab close.
			let createdBeforePromote = host.createdTabs.count
			let navigatedBeforePromote = host.navigatedCalls.count
			let reloadedBeforePromote = host.reloadedCalls.count
			let closedBeforePromote = host.closedTabs.count

			// Trigger Cmd+O promotion inside Little Arc window.
			let cmdO = makeKeyEvent(characters: "o", modifiers: .command, keyCode: 31)
			precondition(controller.handleKeyEquivalent(cmdO), "Cmd+O must promote Little Arc window")

			precondition(coordinator.littleArcWindows.isEmpty, "Little Arc window must close after promotion")
			precondition(host.createdTabs.count == createdBeforePromote, "promotion must NOT create a new WebContents")
			precondition(host.navigatedCalls.count == navigatedBeforePromote, "promotion must NOT re-navigate")
			precondition(host.reloadedCalls.count == reloadedBeforePromote, "promotion must NOT reload the page")
			precondition(host.closedTabs.count == closedBeforePromote, "promotion must NOT close the live WebContents")
			precondition(host.detachCalls.contains(liveHandle), "promotion must detach WebContents from Little Arc host")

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
			let createdBeforeShiftO = host.createdTabs.count
			let cmdShiftO = makeKeyEvent(characters: "O", modifiers: [.command, .shift], keyCode: 31)
			precondition(controller2.handleKeyEquivalent(cmdShiftO), "Cmd+Shift+O must promote Little Arc window")
			precondition(host.createdTabs.count == createdBeforeShiftO)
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
			precondition(host.closedTabs.contains(ephemeralHandle), "closing Little Arc must destroy its ephemeral tab handle")
			precondition(try! store.loadItems().count == itemsBeforeEphemeral, "closing Little Arc must not pollute workspace DB")
			precondition(coordinator.state.streams.archives.count == archivesBeforeEphemeral, "closing Little Arc must not add to Archives")
			precondition(coordinator.undoStack.undoActionName == undoNameBefore, "closing Little Arc must not push onto Undo stack")
		}
	}

	// MARK: - 5. Cmd+Opt+N, Esc on Empty, URL Input, Copy Link Isolation & Headless Safety

	static func testLittleArcShortcutsInputCopyAndHeadlessSafety() {
		let initialPasteboardChangeCount = NSPasteboard.general.changeCount
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		// Cmd+Opt+N parses to .newLittleArc.
		let cmdOptN = makeKeyEvent(characters: "n", modifiers: [.command, .option], keyCode: 45)
		precondition(BrowserCommand(event: cmdOptN) == .newLittleArc, "Cmd+Opt+N must map to .newLittleArc")

		let host = TestSDKHost(capabilities: TestSDKHost.allCapabilities)
		let clipboard = IsolatedTestClipboard()
		host.withAPI { apiPtr in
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
			host.emitProfileReady(profileHandle)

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
			precondition(host.closedTabs.contains(blankController.tabHandle.rawValue))

			// Open again, submit a domain, navigate, copy clean URL via isolated clipboard.
			coordinator.perform(.newLittleArc)
			let navController = coordinator.littleArcWindows.values.first!
			navController.model.draftURL = "example.com/article?utm_source=newsletter&id=9"
			navController.model.commitDraftURL()
			precondition(host.navigatedCalls.last?.tab == navController.tabHandle.rawValue)
			precondition(host.navigatedCalls.last?.url == "https://example.com/article?utm_source=newsletter&id=9")

			host.emitNavigationCommitted(
				profile: profileHandle,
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
