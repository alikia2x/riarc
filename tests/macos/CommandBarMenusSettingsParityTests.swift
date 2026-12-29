import AppKit
import Foundation

enum CommandBarMenusSettingsParityTests {
	static func runAll() {
		testSiteSearchMatchingActivationAndExit()
		testSubmitDispositionForwarding()
		testShortcutSeparationAndNewPreferencesPersistence()
		testPerProfileSettingsOverridesAndIsolation()
		testProfileDeleteSafetyAndModalConfirmation()
		testCommandBarKeyboardShortcutsAndMenuWiring()
		testLibraryRailIncludesHistory()
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "com.riarc.tests.p2parity.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		return (defaults, suiteName)
	}

	private static func makeEvent(
		_ chars: String,
		_ flags: NSEvent.ModifierFlags,
		_ keyCode: UInt16
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: flags,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: chars,
			charactersIgnoringModifiers: chars,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	static func testSiteSearchMatchingActivationAndExit() {
		let yt = CommandBarSiteSearchEngine.match(for: "yt")
		precondition(yt?.id == "youtube", "yt alias must match YouTube")
		let ytURL = yt?.searchURL(for: "swift ui & concurrency")
		precondition(ytURL == "https://www.youtube.com/results?search_query=swift%20ui%20%26%20concurrency",
		             "site search URL must percent-encode reserved query characters")

		let gh = CommandBarSiteSearchEngine.match(for: "git")
		precondition(gh?.id == "github", "prefix 'git' must match GitHub")

		let hostMatched = CommandBarSiteSearchEngine.match(
			for: "d",
			suggestedURL: "https://en.wikipedia.org/wiki/Swift"
		)
		precondition(hostMatched?.id == "wikipedia", "suggested URL host must resolve matching site search engine")

		let model = CommandBarViewModel()
		var lastChangedText: String?
		model.onChange = { lastChangedText = $0 }
		model.show(newTab: true, text: "", favicon: nil, theme: .default)
		model.textChanged("gh")
		precondition(model.candidateSiteSearchEngine?.id == "github")

		model.update([
			CommandBarSuggestion(
				title: "GitHub",
				detail: "github.com",
				kind: .web,
				fillIntoEdit: "github.com"
			)
		], selected: 0)
		precondition(model.activateSiteSearchIfAvailable(), "Tab-to-Search must activate when candidate matches")
		precondition(model.activeSiteSearch?.id == "github")
		precondition(model.text.isEmpty && model.inlineCompletionSuffix.isEmpty)

		model.textChanged("riarc")
		precondition(model.effectiveSubmissionText == "riarc")

		model.clearSiteSearch()
		precondition(model.activeSiteSearch == nil)
		precondition(model.text == "github.com" && lastChangedText == "github.com",
		             "exiting site search pill must restore engine host and trigger suggestion refresh")
	}

	static func testSubmitDispositionForwarding() {
		let model = CommandBarViewModel()
		var received: [CommandBarSubmitDisposition] = []
		model.onSubmitWithDisposition = { received.append($0) }
		model.submit()
		model.submit(disposition: .newTab)
		model.submit(disposition: .splitView)
		precondition(received == [.defaultAction, .newTab, .splitView],
		             "CommandBarViewModel must forward exact submit dispositions")
	}

	static func testShortcutSeparationAndNewPreferencesPersistence() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let descriptors = Dictionary(
			uniqueKeysWithValues: BrowserPreferences.defaultShortcutDescriptors.map { ($0.id, $0) }
		)
		let nextTab = descriptors["selectNextTab"]!
		let prevTab = descriptors["selectPreviousTab"]!
		let switcherFwd = descriptors["tabSwitcherForward"]!
		let switcherBack = descriptors["tabSwitcherBackward"]!

		precondition(nextTab.defaultBinding.modifiers == [.command, .option]
			&& nextTab.defaultBinding.keyEquivalent == String(UnicodeScalar(NSDownArrowFunctionKey)!),
			"selectNextTab default must be Cmd+Opt+Down")
		precondition(prevTab.defaultBinding.modifiers == [.command, .option]
			&& prevTab.defaultBinding.keyEquivalent == String(UnicodeScalar(NSUpArrowFunctionKey)!),
			"selectPreviousTab default must be Cmd+Opt+Up")
		precondition(switcherFwd.defaultBinding.modifiers == .control
			&& switcherFwd.defaultBinding.keyEquivalent == "\t",
			"tabSwitcherForward default must be Ctrl+Tab")
		precondition(switcherBack.defaultBinding.modifiers == [.control, .shift]
			&& switcherBack.defaultBinding.keyEquivalent == "\t",
			"tabSwitcherBackward default must be Ctrl+Shift+Tab")

		precondition(BrowserCommand(event: makeEvent("\t", .control, 48)) == .tabSwitcherForward)
		precondition(BrowserCommand(event: makeEvent("\t", [.control, .shift], 48)) == .tabSwitcherBackward)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option], 125)) == .selectNextTab)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option], 126)) == .selectPreviousTab)

		// Verify new settings persist independently of UserDefaults.standard.
		prefs.littleArcAutoArchiveSchedule = .twentyFourHours
		prefs.optionClickOpensLittleArc = true
		prefs.restoreWindowsFromPreviousSession = false
		prefs.autoPiPOnLeaveVideoTab = false
		prefs.includeFavoritesInNumberShortcuts = true
		prefs.ninthShortcutSelectsNinthTab = true

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.littleArcAutoArchiveSchedule == .twentyFourHours)
		precondition(reloaded.optionClickOpensLittleArc == true)
		precondition(reloaded.restoreWindowsFromPreviousSession == false)
		precondition(reloaded.autoPiPOnLeaveVideoTab == false)
		precondition(reloaded.includeFavoritesInNumberShortcuts == true)
		precondition(reloaded.ninthShortcutSelectsNinthTab == true)
	}

	static func testPerProfileSettingsOverridesAndIsolation() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let p1 = UUID()
		let p2 = UUID()
		prefs.searchEnginePreset = .google
		prefs.setSearchEnginePreset(.kagi, forProfileID: p1)
		prefs.setAutoArchiveSchedule(.sevenDays, forProfileID: p1)
		prefs.setDownloadDirectoryPath("/tmp/riarc-work-downloads", forProfileID: p1)

		precondition(prefs.searchEnginePreset(forProfileID: p1) == .kagi)
		precondition(prefs.searchEnginePreset(forProfileID: p2) == .google)
		precondition(prefs.autoArchiveSchedule(forProfileID: p1, fallback: .twelveHours) == .sevenDays)
		precondition(prefs.autoArchiveSchedule(forProfileID: p2, fallback: .twelveHours) == .twelveHours)
		precondition(prefs.downloadDirectoryPath(forProfileID: p1) == "/tmp/riarc-work-downloads")
		precondition(prefs.downloadDirectoryPath(forProfileID: p2).isEmpty)

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.searchEnginePreset(forProfileID: p1) == .kagi)
		precondition(reloaded.autoArchiveSchedule(forProfileID: p1, fallback: .twelveHours) == .sevenDays)
		precondition(reloaded.downloadDirectoryPath(forProfileID: p1) == "/tmp/riarc-work-downloads")
	}

	static func testProfileDeleteSafetyAndModalConfirmation() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let viewModel = SettingsViewModel(preferences: prefs)
		let defaultProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let usedProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let unusedProfile = ProfileRecord(engineKey: "temp", name: "Temp", sortOrder: 2)
		let workSpace = SpaceRecord(profileID: usedProfile.id, name: "Work", iconName: "briefcase", theme: .default, sortOrder: 0)
		viewModel.profiles = [defaultProfile, usedProfile, unusedProfile]
		viewModel.spaces = [workSpace]

		precondition(!viewModel.canDeleteProfile(defaultProfile.id))
		precondition(viewModel.deleteProfileDisabledReason(defaultProfile.id) != nil)
		viewModel.selectedProfileID = defaultProfile.id
		viewModel.deleteSelectedProfile()
		precondition(viewModel.profiles.contains { $0.id == defaultProfile.id },
		             "Default profile must never be deleted")

		precondition(!viewModel.canDeleteProfile(usedProfile.id))
		precondition(viewModel.deleteProfileDisabledReason(usedProfile.id) != nil)
		viewModel.selectedProfileID = usedProfile.id
		viewModel.deleteSelectedProfile()
		precondition(viewModel.profiles.contains { $0.id == usedProfile.id },
		             "Space-assigned profile must never be deleted")

		precondition(viewModel.canDeleteProfile(unusedProfile.id))
		precondition(viewModel.deleteProfileDisabledReason(unusedProfile.id) == nil)
		var pendingConfirm: (() -> Void)?
		var modalProfileID: UUID?
		viewModel.onRequestDeleteProfileModal = { profile, confirm in
			modalProfileID = profile.id
			pendingConfirm = confirm
		}
		viewModel.selectedProfileID = unusedProfile.id
		viewModel.requestDeleteSelectedProfile()
		precondition(modalProfileID == unusedProfile.id,
		             "Deleting unused profile must request confirmation modal first")
		precondition(viewModel.profiles.contains { $0.id == unusedProfile.id },
		             "Profile must remain until confirmation callback executes")
		pendingConfirm?()
		precondition(!viewModel.profiles.contains { $0.id == unusedProfile.id },
		             "Confirmed deletion must remove unused profile")
	}

	static func testCommandBarKeyboardShortcutsAndMenuWiring() {
		precondition(BrowserCommand(event: makeEvent("s", [.command, .shift], 1)) == .savePage)
		precondition(BrowserCommand(event: makeEvent("o", .command, 31)) == .openPeekOrLittleArc)
		precondition(BrowserCommand(event: makeEvent("c", [.command, .control, .shift], 8)) == .copyURLAsQuote)
		precondition(BrowserCommand(event: makeEvent("", .command, 123)) == .back())
		precondition(BrowserCommand(event: makeEvent("", .command, 124)) == .forward())
	}

	static func testLibraryRailIncludesHistory() {
		precondition(SidebarLibraryTab.railTabs.contains(.history),
		             "SidebarLibraryTab.railTabs must include .history to match displayed rail tabs")
	}
}
