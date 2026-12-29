import AppKit
import Foundation
import SwiftUI

enum SettingsAndMenuTests {
	static func runAll() {
		testBrowserPreferencesPersistenceAndReset()
		testShortcutSearchCustomizationAndConflicts()
		testSettingsWindowControllerAndDelegateFlow()
		testArcMainMenuStructureDynamicSpacesArchivesAndMarkdown()
		testCreateProfileModalValidationAndWindowPresentation()
		testCoordinatorSettingsPeekQuitSplitAndCreateProfileWiring()
		testReviewRegressionFixes()
		testFinalHardeningAndPolishFixes()
		testArcModalsMenusAndFaviconReset()
		testShortcutsDetailKeycapsPriorityAndGeneralSettingsRouting()
		testSearchEngineSettingsAndEndToEndOmnibarRouting()
		testOriginalArcMenuBarFidelityDynamicUpdatesAndRouting()
		testSoftwareUpdateMenuSettingsAndPreferencesIntegration()
		AppUpdaterTests.runAll()
		LittleArcAndATCTests.runAll()
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "org.riarc.tests.settings.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (defaults, suiteName)
	}

	private static func makeMinimalSDKAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.set_event_callback = { _, _ in RI_OK }
		api.profile_open = { _, outHandle in
			outHandle?.pointee = 1
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		api.tab_create = { _, _, outHandle in
			outHandle?.pointee = 10
			return RI_OK
		}
		return api
	}

	// MARK: - 1. BrowserPreferences Persistence & Reset

	static func testBrowserPreferencesPersistenceAndReset() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)

		precondition(prefs.warnBeforeQuitting == false)
		precondition(prefs.peekOnShiftClick == true)
		precondition(prefs.peekFromPinnedAndFavorites == true)
		precondition(prefs.peekAllowPromoteToSplit == true)
		precondition(prefs.dismissPeekOnSpaceSwitch == true)
		precondition(prefs.hapticFeedbackOnReorder == true)
		precondition(prefs.showFullURLInToolbar == false)
		precondition(prefs.stripTrackingParametersOnCopy == true)

		prefs.warnBeforeQuitting = true
		prefs.peekOnShiftClick = false
		prefs.peekFromPinnedAndFavorites = false
		prefs.peekAllowPromoteToSplit = false
		prefs.dismissPeekOnSpaceSwitch = false
		prefs.hapticFeedbackOnReorder = false
		prefs.showFullURLInToolbar = true
		prefs.stripTrackingParametersOnCopy = false

		// Reload from the same UserDefaults suite and confirm persistence.
		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.warnBeforeQuitting == true)
		precondition(reloaded.peekOnShiftClick == false)
		precondition(reloaded.peekFromPinnedAndFavorites == false)
		precondition(reloaded.peekAllowPromoteToSplit == false)
		precondition(reloaded.dismissPeekOnSpaceSwitch == false)
		precondition(reloaded.hapticFeedbackOnReorder == false)
		precondition(reloaded.showFullURLInToolbar == true)
		precondition(reloaded.stripTrackingParametersOnCopy == false)

		// showFullURLInToolbar switches SidebarHeaderView display between host and full URL.
		let sampleURL = "https://www.example.com/docs/guide?tab=1"
		precondition(SidebarHeaderView.displayLocation(for: sampleURL, showFullURL: false) == "example.com")
		precondition(SidebarHeaderView.displayLocation(for: sampleURL, showFullURL: true) == sampleURL)

		// Reset restores all defaults.
		reloaded.resetAllPreferences()
		precondition(reloaded.warnBeforeQuitting == false)
		precondition(reloaded.peekOnShiftClick == true)
		precondition(reloaded.hapticFeedbackOnReorder == true)
		precondition(reloaded.stripTrackingParametersOnCopy == true)
		precondition(reloaded.showFullURLInToolbar == false)
	}

	// MARK: - 2. Shortcuts Search, Customization & Conflict Detection

	static func testShortcutSearchCustomizationAndConflicts() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Research", sortOrder: 1)
		let spaces = [spaceA, spaceB]

		// Dynamic space entries appear with Control+1 and Control+2.
		let allDescriptors = prefs.shortcutDescriptors(spaces: spaces)
		let spaceADescriptor = allDescriptors.first { $0.title == "Go to \"Personal\"" }
		let spaceBDescriptor = allDescriptors.first { $0.title == "Go to \"Research\"" }
		precondition(spaceADescriptor != nil && spaceBDescriptor != nil)
		precondition(spaceADescriptor!.defaultBinding.displayString == "\u{2303}1")
		precondition(spaceBDescriptor!.defaultBinding.displayString == "\u{2303}2")
		precondition(!spaceADescriptor!.isCustomizable)

		// Search by feature name and by modifier word ("Command").
		let splitMatches = prefs.filteredShortcuts(query: "split", spaces: spaces)
		precondition(splitMatches.contains { $0.id == "newSplit" })

		let commandMatches = prefs.filteredShortcuts(query: "Command", spaces: spaces)
		precondition(commandMatches.contains { $0.id == "newTab" })
		precondition(!commandMatches.contains { $0.id == "newSplit" })

		// Customize shortcut and verify persistence across reload.
		let customBinding = ShortcutBinding(keyEquivalent: "b", modifiers: [.command, .option])
		prefs.setCustomShortcut(customBinding, for: "toggleSidebar")
		precondition(prefs.hasCustomShortcuts)
		precondition(prefs.isCustomized(commandID: "toggleSidebar"))
		precondition(prefs.effectiveBinding(forCommandID: "toggleSidebar") == customBinding)
		precondition(customBinding.displayString == "\u{2325}\u{2318}B")

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.effectiveBinding(forCommandID: "toggleSidebar") == customBinding)

		// Conflict detection catches existing command bindings.
		let conflict = reloaded.conflictingDescriptor(
			for: ShortcutBinding(keyEquivalent: "t", modifiers: .command),
			excluding: "toggleSidebar",
			spaces: spaces
		)
		precondition(conflict?.id == "newTab", "Cmd+T must conflict with New Tab")

		// Reset single shortcut and reset all shortcuts.
		reloaded.setCustomShortcut(ShortcutBinding(keyEquivalent: "k", modifiers: [.command, .option]), for: "newFolder")
		reloaded.resetShortcut(for: "toggleSidebar")
		precondition(!reloaded.isCustomized(commandID: "toggleSidebar"))
		precondition(reloaded.isCustomized(commandID: "newFolder"))
		reloaded.resetAllShortcuts()
		precondition(!reloaded.hasCustomShortcuts)
	}

	// MARK: - 3. SettingsWindowController & SettingsActionDelegate

	private final class MockSettingsDelegate: SettingsActionDelegate {
		var profiles: [ProfileRecord]
		var spaces: [SpaceRecord]
		var autoArchive: AutoArchiveSchedule = .twentyFourHours
		var tabSleep: TabSleepSchedule = .thirtyMinutes
		var openedInternalURLs: [(String, UUID?)] = []
		var shortcutChangeCount = 0

		init(profiles: [ProfileRecord], spaces: [SpaceRecord]) {
			self.profiles = profiles
			self.spaces = spaces
		}

		func settingsCurrentProfiles() -> [ProfileRecord] { profiles }
		func settingsCurrentSpaces() -> [SpaceRecord] { spaces }
		func settingsAutoArchiveSchedule() -> AutoArchiveSchedule { autoArchive }
		func settingsTabSleepSchedule() -> TabSleepSchedule { tabSleep }
		func settingsSetAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) { autoArchive = schedule }
		func settingsSetTabSleepSchedule(_ schedule: TabSleepSchedule) { tabSleep = schedule }

		func settingsCreateProfile(name: String) -> ProfileRecord? {
			let created = ProfileRecord(engineKey: name.lowercased(), name: name, sortOrder: profiles.count)
			profiles.append(created)
			return created
		}

		func settingsRenameProfile(_ profileID: UUID, name: String) {
			if let idx = profiles.firstIndex(where: { $0.id == profileID }) {
				profiles[idx].name = name
			}
		}

		func settingsDeleteProfile(_ profileID: UUID) {
			profiles.removeAll { $0.id == profileID }
		}

		func settingsOpenInternalURL(_ urlString: String, inProfileID profileID: UUID?) {
			openedInternalURLs.append((urlString, profileID))
		}

		func settingsShortcutsDidChange(_ preferences: BrowserPreferences) {
			shortcutChangeCount += 1
		}
	}

	static func testSettingsWindowControllerAndDelegateFlow() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Engineering", sortOrder: 1)
		let s3 = SpaceRecord(profileID: p2.id, name: "Ops", sortOrder: 2)

		let prefs = BrowserPreferences(userDefaults: defaults)
		let controller = SettingsWindowController(preferences: prefs)
		let delegate = MockSettingsDelegate(profiles: [p1, p2], spaces: [s1, s2, s3])
		controller.actionDelegate = delegate
		controller.viewModel.reloadFromDelegate()

		// 5 non-deferred Arc tabs with native preference toolbar style and strictly fixed non-resizable window.
		precondition(SettingsTab.allCases == [.general, .profiles, .links, .shortcuts, .advanced])
		let settingsWindow = controller.window!
		precondition(settingsWindow.toolbarStyle == .preference)
		precondition(!settingsWindow.styleMask.contains(.resizable),
		             "Settings window must be strictly non-resizable")
		precondition(settingsWindow.contentMinSize == SettingsWindowController.fixedContentSize &&
		             settingsWindow.contentMaxSize == SettingsWindowController.fixedContentSize,
		             "Settings window must lock contentMinSize and contentMaxSize to fixedContentSize")
		let expectedFrameSize = settingsWindow.frameRect(
			forContentRect: NSRect(origin: .zero, size: SettingsWindowController.fixedContentSize)
		).size
		precondition(settingsWindow.frame.size == expectedFrameSize,
		             "Settings window frame must match fixedContentSize")
		precondition(settingsWindow.standardWindowButton(.zoomButton)?.isEnabled == false,
		             "Settings window zoom button must be disabled")
		precondition(settingsWindow.collectionBehavior.contains(.fullScreenNone),
		             "Settings window must disallow fullscreen resizing")
		let fixedFrameSize = settingsWindow.frame.size
		precondition(controller.windowWillResize(settingsWindow, to: NSSize(width: 950, height: 800)) == fixedFrameSize,
		             "windowWillResize must reject any resize attempt and return fixed frame size")
		let toolbarIDs = controller.toolbarDefaultItemIdentifiers(settingsWindow.toolbar!)
		precondition(toolbarIDs.count == 5)

		// Switching across all tabs updates title while keeping fixed window size unchanged.
		for tab in SettingsTab.allCases {
			controller.selectTab(tab, animated: false)
			precondition(controller.viewModel.selectedTab == tab && settingsWindow.title == tab.title)
			precondition(settingsWindow.frame.size == fixedFrameSize,
			             "switching Settings tabs must preserve fixed window dimensions")
		}
		controller.selectTab(.profiles, animated: false)
		precondition(controller.viewModel.selectedTab == .profiles)
		precondition(controller.window?.title == "Profiles")

		// Profile space counts and schedule delegation.
		precondition(controller.viewModel.spaceCount(for: p1.id) == 1)
		precondition(controller.viewModel.spaceCount(for: p2.id) == 2)
		precondition(controller.viewModel.autoArchiveSchedule == .twentyFourHours)
		controller.viewModel.setAutoArchiveSchedule(.sevenDays)
		precondition(delegate.autoArchive == .sevenDays)
		controller.viewModel.setTabSleepSchedule(.oneHour)
		precondition(delegate.tabSleep == .oneHour)

		// Internal chrome://settings links dispatch cleanly with selected profile.
		controller.viewModel.selectedProfileID = p2.id
		controller.viewModel.openInternalURL(.privacy)
		controller.viewModel.openInternalURL(.passwords)
		controller.viewModel.openInternalURL(.allSettings)
		precondition(delegate.openedInternalURLs.count == 3)
		precondition(delegate.openedInternalURLs[0].0 == "chrome://settings/privacy" && delegate.openedInternalURLs[0].1 == p2.id)
		precondition(delegate.openedInternalURLs[1].0 == "chrome://password-manager/passwords")
		precondition(delegate.openedInternalURLs[2].0 == "chrome://settings")

		// Profile create, rename, and delete (unused profile deletable; Default and Space-assigned profiles protected).
		controller.viewModel.createProfile(name: "Reading")
		precondition(delegate.profiles.count == 3)
		let readingID = controller.viewModel.selectedProfile!.id
		controller.viewModel.renameProfile(readingID, name: "Library")
		precondition(delegate.profiles.first(where: { $0.id == readingID })?.name == "Library")
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 2)
		controller.viewModel.selectedProfileID = p2.id
		precondition(!controller.viewModel.canDeleteProfile(p2.id),
		             "Space-assigned profile must not be deletable")
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 2, "Space-assigned profile must not be deleted")
		controller.viewModel.selectedProfileID = p1.id
		precondition(!controller.viewModel.canDeleteProfile(p1.id),
		             "Default profile must not be deletable")
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 2, "Default profile must not be deleted")

		// Shortcut conflict rejection and valid assignment through SettingsViewModel.
		controller.viewModel.beginRecordingShortcut(for: "toggleSidebar")
		controller.viewModel.commitRecordedShortcut(ShortcutBinding(keyEquivalent: "t", modifiers: .command), for: "toggleSidebar")
		precondition(controller.viewModel.shortcutConflictMessage != nil)
		precondition(delegate.shortcutChangeCount == 0)

		controller.viewModel.commitRecordedShortcut(ShortcutBinding(keyEquivalent: "b", modifiers: [.command, .option]), for: "toggleSidebar")
		precondition(controller.viewModel.shortcutConflictMessage == nil)
		precondition(controller.viewModel.recordingShortcutID == nil)
		precondition(delegate.shortcutChangeCount == 1)

		// Presenting centered Create Profile modal inside Settings window.
		controller.presentCreateProfileModal()
		precondition(CreateProfileModalPresenter.isPresented(in: controller.window!))
		CreateProfileModalPresenter.dismiss(in: controller.window!)
		precondition(!CreateProfileModalPresenter.isPresented(in: controller.window!))
	}

	// MARK: - 4. Full Arc macOS Menu Bar

	private final class MockMenuActionDelegate: MainMenuActionDelegate {
		var spaces: [SpaceRecord]
		var activeSpaceID: UUID?
		var archives: [ArchiveRecord]
		var hasActiveURL = true
		var openedSettingsTabs: [SettingsTab?] = []
		var checkForUpdatesCount = 0
		var selectedSpaceIDs: [UUID] = []
		var restoredArchiveIDs: [UUID] = []
		var copyMarkdownCount = 0
		var helpCount = 0

		init(spaces: [SpaceRecord], activeSpaceID: UUID?, archives: [ArchiveRecord]) {
			self.spaces = spaces
			self.activeSpaceID = activeSpaceID
			self.archives = archives
		}

		func menuOpenSettings(tab: SettingsTab?) { openedSettingsTabs.append(tab) }
		func menuCheckForUpdates() { checkForUpdatesCount += 1 }
		func menuCopyURLAsMarkdown() { copyMarkdownCount += 1 }
		func menuSelectSpace(_ spaceID: UUID) { selectedSpaceIDs.append(spaceID) }
		func menuRestoreArchivedTab(_ archiveID: UUID) { restoredArchiveIDs.append(archiveID) }
		func menuOpenHelp() { helpCount += 1 }
		func menuCurrentSpaces() -> [SpaceRecord] { spaces }
		func menuActiveSpaceID() -> UUID? { activeSpaceID }
		func menuRecentArchives(limit: Int) -> [ArchiveRecord] { Array(archives.prefix(limit)) }
		func menuHasActiveURL() -> Bool { hasActiveURL }
	}

	static func testArcMainMenuStructureDynamicSpacesArchivesAndMarkdown() {
		// Markdown link formatter unit checks.
		let cleaned = MainMenuController.formatMarkdownLink(
			title: "Release [v2] Notes",
			url: "https://example.com/docs?utm_source=newsletter&id=42",
			stripTrackingParameters: true
		)
		precondition(cleaned == "[Release \\[v2\\] Notes](https://example.com/docs?id=42)")

		let uncleaned = MainMenuController.formatMarkdownLink(
			title: "   ",
			url: "https://example.com/page?utm_source=x",
			stripTrackingParameters: false
		)
		precondition(uncleaned == "[https://example.com/page?utm_source=x](https://example.com/page?utm_source=x)")

		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		var api = makeMinimalSDKAPI()
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 1)
		let tab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "RiArc Docs",
			currentURL: "https://riarc.app/guide?utm_medium=social&tab=1",
			sortOrder: 0
		)
		var seededSpace1 = space1
		seededSpace1.activeItemID = tab.id
		try! store.applyImport(
			profiles: [profile],
			spaces: [seededSpace1, space2],
			items: [tab],
			setActiveSpaceID: seededSpace1.id
		)

		let archiveNew = ArchiveRecord(
			profileID: profile.id,
			spaceID: space1.id,
			url: "https://example.org/recent",
			title: "Recent Article",
			reason: .closed,
			archivedAt: Date(timeIntervalSince1970: 2000)
		)
		let archiveOld = ArchiveRecord(
			profileID: profile.id,
			spaceID: space1.id,
			url: "https://example.org/old",
			title: "Older Spec",
			reason: .autoArchived,
			archivedAt: Date(timeIntervalSince1970: 1000)
		)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			// 1. Default wiring (no custom delegate): test live Copy URL as Markdown + menu structure.
			let defaultController = MainMenuController.install(with: coordinator, preferences: prefs)
			let topTitles = defaultController.mainMenu.items.compactMap { $0.submenu?.title }
			precondition(
				topTitles == ["RiArc", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Extensions", "Window", "Help"],
				"top-level menus must match Arc structure: got \(topTitles)"
			)

			// App menu branding and Settings shortcut (Cmd+,).
			let appMenu = defaultController.mainMenu.items[0].submenu!
			precondition(appMenu.items.contains { $0.title == "About RiArc" })
			let settingsItem = appMenu.items.first { $0.title == "Settings…" }!
			precondition(settingsItem.keyEquivalent == "," && settingsItem.keyEquivalentModifierMask == .command)

			// Edit menu has Copy URL (Cmd+Shift+C) and Copy URL as Markdown (Cmd+Opt+Shift+C).
			let editMenu = defaultController.mainMenu.items.compactMap(\.submenu).first { $0.title == "Edit" }!
			let copyURLItem = editMenu.items.first { $0.title == "Copy URL" }!
			precondition((copyURLItem.representedObject as? BrowserCommand) == .copyCleanURL)
			let copyMDItem = editMenu.items.first { $0.title == "Copy URL as Markdown" }!
			precondition(copyMDItem.keyEquivalent == "c" && copyMDItem.keyEquivalentModifierMask == [.command, .option, .shift])
			precondition(defaultController.validateMenuItem(copyMDItem))
			defaultController.copyURLAsMarkdown(copyMDItem)
			precondition(clipboard.copiedStrings.last == "[RiArc Docs](https://riarc.app/guide?tab=1)")
			precondition(clipboard.string == "[RiArc Docs](https://riarc.app/guide?tab=1)")

			// Spaces menu shows dynamic Space list with Ctrl+1..2 and active checkmark.
			defaultController.menuNeedsUpdate(defaultController.spacesMenu)
			let space1Item = defaultController.spacesMenu.items.first { $0.title == "Personal" }!
			let space2Item = defaultController.spacesMenu.items.first { $0.title == "Work" }!
			precondition(space1Item.keyEquivalent == "1" && space1Item.keyEquivalentModifierMask == .control && space1Item.state == .on)
			precondition(space2Item.keyEquivalent == "2" && space2Item.keyEquivalentModifierMask == .control && space2Item.state == .off)

			// Archive menu shows empty state when no archives exist.
			defaultController.menuNeedsUpdate(defaultController.archiveMenu)
			precondition(defaultController.archiveMenu.items.contains { $0.title == "No Recently Archived Tabs" && !$0.isEnabled })

			// Custom shortcut override updates menu item keyEquivalent dynamically.
			prefs.setCustomShortcut(ShortcutBinding(keyEquivalent: "b", modifiers: [.command, .option]), for: "toggleSidebar")
			let viewMenu = defaultController.mainMenu.items.compactMap(\.submenu).first { $0.title == "View" }!
			let toggleSidebarItem = viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .toggleSidebar }!
			precondition(toggleSidebarItem.keyEquivalent == "b" && toggleSidebarItem.keyEquivalentModifierMask == [.command, .option])

			// 2. Delegate-wired mode: verify delegate hooks for Settings, Copy Markdown, Spaces, Archives, Help.
			let mockDelegate = MockMenuActionDelegate(
				spaces: [space1, space2],
				activeSpaceID: space2.id,
				archives: [archiveNew, archiveOld]
			)
			let delegatedController = MainMenuController.install(
				with: coordinator,
				actionDelegate: mockDelegate,
				preferences: prefs
			)
			delegatedController.menuNeedsUpdate(delegatedController.spacesMenu)
			delegatedController.menuNeedsUpdate(delegatedController.archiveMenu)

			let delegatedSpace2 = delegatedController.spacesMenu.items.first { $0.title == "Work" }!
			precondition(delegatedSpace2.state == .on)
			delegatedController.selectDynamicSpace(delegatedSpace2)
			precondition(mockDelegate.selectedSpaceIDs == [space2.id])

			let recentArchiveItem = delegatedController.archiveMenu.items.first { $0.title == "Recent Article" }!
			delegatedController.restoreDynamicArchive(recentArchiveItem)
			precondition(mockDelegate.restoredArchiveIDs == [archiveNew.id])

			delegatedController.openSettings(nil)
			delegatedController.openProfilesSettings(nil)
			delegatedController.openShortcutsSettings(nil)
			delegatedController.copyURLAsMarkdown(nil)
			delegatedController.openHelp(nil)
			precondition(mockDelegate.openedSettingsTabs == [nil, .profiles, .shortcuts])
			precondition(mockDelegate.copyMarkdownCount == 1)
			precondition(mockDelegate.helpCount == 1)
		}
	}

	// MARK: - 5. Centered Create Profile Modal

	static func testCreateProfileModalValidationAndWindowPresentation() {
		precondition(!CreateProfileModalView.canCreate(name: "   ", existingNames: ["Default"]))
		precondition(CreateProfileModalView.isDuplicateName("  default  ", existingNames: ["Default", "Work"]))
		precondition(!CreateProfileModalView.canCreate(name: "DEFAULT", existingNames: ["Default"]))
		precondition(CreateProfileModalView.canCreate(name: "Personal", existingNames: ["Default", "Work"]))

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let root = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		window.contentView = root

		var createdNames: [String] = []
		var cancelCount = 0

		let overlay = CreateProfileModalPresenter.present(
			in: window,
			existingProfileNames: ["Default"],
			onCreate: { createdNames.append($0) },
			onCancel: { cancelCount += 1 }
		)
		precondition(overlay != nil)
		precondition(CreateProfileModalPresenter.isPresented(in: window))
		precondition(overlay!.frame.size == root.bounds.size, "modal backdrop must span full window bounds")

		// Pressing ESC on the overlay cancels and removes it from the window.
		let escEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			characters: "\u{1B}",
			charactersIgnoringModifiers: "\u{1B}",
			isARepeat: false,
			keyCode: 53
		)!
		precondition(overlay!.performKeyEquivalent(with: escEvent))
		precondition(cancelCount == 1)
		precondition(!CreateProfileModalPresenter.isPresented(in: window))
		precondition(createdNames.isEmpty)
	}

	// MARK: - 6. Coordinator Wiring (Settings, Markdown, Peek, Quit, Split, Create Profile)

	private enum WiringMockState {
		static var quitCount = 0
		static var nextTabHandle: ri_handle = 100
	}

	static func testCoordinatorSettingsPeekQuitSplitAndCreateProfileWiring() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		WiringMockState.quitCount = 0
		WiringMockState.nextTabHandle = 100

		var api = makeMinimalSDKAPI()
		api.tab_create = { _, _, outHandle in
			WiringMockState.nextTabHandle += 1
			outHandle?.pointee = WiringMockState.nextTabHandle
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.request_quit = {
			WiringMockState.quitCount += 1
			return RI_OK
		}

		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 1)
		let pinnedTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space1.id,
			section: .pinned,
			kind: .tab,
			title: "RiArc Docs",
			anchorURL: "https://riarc.app/docs",
			currentURL: "https://riarc.app/docs?utm_source=test&id=7",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Second",
			currentURL: "https://example.org/second",
			sortOrder: 0
		)
		let tabC = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Third",
			currentURL: "https://example.org/third",
			sortOrder: 1
		)
		var seededSpace1 = space1
		seededSpace1.activeItemID = pinnedTab.id
		try! store.applyImport(
			profiles: [profile],
			spaces: [seededSpace1, space2],
			items: [pinnedTab, tabB, tabC],
			setActiveSpaceID: seededSpace1.id
		)

		let currentClock = Date(timeIntervalSince1970: 10_000)
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				now: { currentClock },
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			// 1. .openSettings is enabled and populates SettingsWindowController.shared without forcing window front.
			precondition(coordinator.canPerform(.openSettings))
			coordinator.perform(.openSettings)
			precondition(SettingsWindowController.shared.actionDelegate != nil)
			precondition(SettingsWindowController.shared.viewModel.profiles.count == 1)

			// 2. .copyURLAsMarkdown obeys preferences.stripTrackingParametersOnCopy.
			precondition(coordinator.canPerform(.copyURLAsMarkdown))
			coordinator.perform(.copyURLAsMarkdown)
			precondition(clipboard.copiedStrings.last == "[RiArc Docs](https://riarc.app/docs?id=7)")
			precondition(clipboard.string == "[RiArc Docs](https://riarc.app/docs?id=7)")
			prefs.stripTrackingParametersOnCopy = false
			coordinator.perform(.copyURLAsMarkdown)
			precondition(clipboard.copiedStrings.last == "[RiArc Docs](https://riarc.app/docs?utm_source=test&id=7)")
			precondition(clipboard.string == "[RiArc Docs](https://riarc.app/docs?utm_source=test&id=7)")
			prefs.stripTrackingParametersOnCopy = true

			// 3. BrowserPreferences Peek policy checks.
			precondition(coordinator.shouldRoutePopupToPeek(dispositionCode: 3, targetURL: "https://other.example/", sourceItem: tabB))
			prefs.peekOnShiftClick = false
			precondition(!coordinator.shouldRoutePopupToPeek(dispositionCode: 3, targetURL: "https://other.example/", sourceItem: tabB))
			prefs.peekOnShiftClick = true

			precondition(coordinator.shouldRouteToPeekOnNavigationPolicy(targetURL: "https://external.example/", sourceItem: pinnedTab))
			precondition(coordinator.shouldRoutePopupToPeek(dispositionCode: 0, targetURL: "https://external.example/", sourceItem: pinnedTab))
			prefs.peekFromPinnedAndFavorites = false
			precondition(!coordinator.shouldRouteToPeekOnNavigationPolicy(targetURL: "https://external.example/", sourceItem: pinnedTab))
			precondition(!coordinator.shouldRoutePopupToPeek(dispositionCode: 0, targetURL: "https://external.example/", sourceItem: pinnedTab))
			prefs.peekFromPinnedAndFavorites = true

			// Peek dismiss-on-space-switch preference.
			coordinator.presentPeek(
				handle: 500,
				profileID: profile.id,
				sourceItemID: pinnedTab.id,
				url: "https://external.example/",
				title: "External"
			)
			precondition(coordinator.state.activePeek != nil)
			prefs.dismissPeekOnSpaceSwitch = false
			coordinator.switchToSpace(space2.id)
			precondition(coordinator.state.activePeek != nil, "Peek must stay open when dismissPeekOnSpaceSwitch is false")
			prefs.dismissPeekOnSpaceSwitch = true
			coordinator.switchToSpace(space1.id)
			precondition(coordinator.state.activePeek == nil, "Peek must dismiss on space switch when dismissPeekOnSpaceSwitch is true")

			// 4. Warn-before-quit Arc modal confirmation ("Quit RiArc?" with ESC, Return, and "Quit, and don't ask again").
			prefs.warnBeforeQuitting = true
			var broughtWindowToFrontCount = 0
			coordinator.onBringMainWindowToFront = { broughtWindowToFrontCount += 1 }
			// Simulate undocked DevTools / auxiliary window being key when Cmd+Q fires.
			let fakeAuxWindow = HeadlessTestWindow(
				contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
				styleMask: [.titled],
				backing: .buffered,
				defer: false
			)
			coordinator.keyWindowProvider = { fakeAuxWindow }
			coordinator.perform(.quit)
			precondition(broughtWindowToFrontCount == 1,
			             "presentQuitConfirmationModal must bring main window to front even when another window is key")
			precondition(WiringMockState.quitCount == 0, "first Cmd+Q with warnBeforeQuitting must show modal without quitting")
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation,
			             "warnBeforeQuitting must present the unified Arc Quit confirmation modal")
			coordinator.perform(.quit)
			precondition(broughtWindowToFrontCount == 2,
			             "repeated Cmd+Q while Quit modal is open must still bring main window to front")
			precondition(WiringMockState.quitCount == 0, "repeated Cmd+Q while Quit modal is open must not bypass confirmation")
			precondition(coordinator.handleEscapeKey(), "ESC must dismiss Quit confirmation modal")
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(WiringMockState.quitCount == 0, "ESC on Quit modal must cancel without quitting")
			coordinator.keyWindowProvider = { coordinator.window }

			coordinator.perform(.quit)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation)
			let returnEvent = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [],
				timestamp: 0,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				characters: "\r",
				charactersIgnoringModifiers: "\r",
				isARepeat: false,
				keyCode: 36
			)!
			coordinator.window.sendEvent(returnEvent)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(WiringMockState.quitCount == 1, "Return on Quit modal must confirm quit")
			precondition(prefs.warnBeforeQuitting == true, "standard Quit confirmation must keep warnBeforeQuitting enabled")

			coordinator.perform(.quit)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation)
			precondition(ArcModalPresenter.triggerSecondaryActionOnActiveModal(in: coordinator.window),
			             "Quit modal must expose the 'Quit, and don't ask again' secondary action")
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(prefs.warnBeforeQuitting == false,
			             "'Quit, and don't ask again' must disable warnBeforeQuitting")
			precondition(WiringMockState.quitCount == 2,
			             "'Quit, and don't ask again' must immediately quit")

			coordinator.perform(.quit)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(WiringMockState.quitCount == 3, "Cmd+Q without warnBeforeQuitting must quit immediately")

			// 5. Slot-indexed split insertion and .toggleSplitOrientation persistence.
			precondition(!coordinator.canPerform(.toggleSplitOrientation))
			coordinator.sidebarAddToSplit(tabB.id, with: tabC.id, atSlotIndex: 0)
			let group = coordinator.state.splitGroup(forItem: tabB.id)!
			precondition(coordinator.state.splitMembers(for: group.id).map(\.id) == [tabB.id, tabC.id],
			             "atSlotIndex 0 must place dragged tab in slot 0 before target tab")
			coordinator.activateItem(tabB.id)
			precondition(coordinator.canPerform(.toggleSplitOrientation))
			precondition(coordinator.state.activeSplitGroup?.orientation == .horizontal)
			coordinator.perform(.toggleSplitOrientation)
			precondition(coordinator.state.activeSplitGroup?.orientation == .vertical)
			let reloaded = try! store.loadSnapshot()
			precondition(reloaded.splitGroups.first(where: { $0.id == group.id })?.orientation == .vertical)
			coordinator.perform(.toggleSplitOrientation)
			precondition(coordinator.state.activeSplitGroup?.orientation == .horizontal)

			// 6. Space Set Profile > New Profile… presents CreateProfileModalPresenter and ESC dismisses it.
			coordinator.sidebarRequestCreateProfile(assigningToSpaceID: space1.id)
			precondition(CreateProfileModalPresenter.isPresented(in: coordinator.window))
			precondition(coordinator.handleEscapeKey())
			precondition(!CreateProfileModalPresenter.isPresented(in: coordinator.window))

			// 7. Custom shortcut overrides resolve cleanly and suppress old default binding.
			let defaultToggleEvent = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: .command,
				timestamp: 0,
				windowNumber: 0,
				context: nil,
				characters: "s",
				charactersIgnoringModifiers: "s",
				isARepeat: false,
				keyCode: 1
			)!
			let customToggleEvent = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [.command, .option],
				timestamp: 0,
				windowNumber: 0,
				context: nil,
				characters: "b",
				charactersIgnoringModifiers: "b",
				isARepeat: false,
				keyCode: 11
			)!
			precondition(prefs.resolvedCommand(for: defaultToggleEvent) == .toggleSidebar)
			prefs.setCustomShortcut(ShortcutBinding(keyEquivalent: "b", modifiers: [.command, .option]), for: "toggleSidebar")
			precondition(prefs.resolvedCommand(for: defaultToggleEvent) == nil,
			             "rebound command must not still trigger from its old default shortcut")
			precondition(prefs.resolvedCommand(for: customToggleEvent) == .toggleSidebar,
			             "custom shortcut must resolve to the rebound command")
		}
	}

	// MARK: - 7. Review Regression Tests

	private final class TrackingClosableWindow: HeadlessTestWindow {
		var performCloseCount = 0

		override func performClose(_ sender: Any?) {
			performCloseCount += 1
		}
	}

	private enum RegressionMockState {
		static var createdURLsByProfile: [(ri_handle, String)] = []
		static var eventCallback: ri_event_callback?
		static var eventContext: UnsafeMutableRawPointer?
		static var nextProfileHandle: ri_handle = 50
		static var nextTabHandle: ri_handle = 200

		static func reset() {
			createdURLsByProfile = []
			eventCallback = nil
			eventContext = nil
			nextProfileHandle = 50
			nextTabHandle = 200
		}
	}

	static func testReviewRegressionFixes() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		// 1. Shifted punctuation mapping: Ctrl+Shift+= (keyCode 24, "+") matches default newSplit ("=").
		let ctrlShiftEqualEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.control, .shift],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "+",
			charactersIgnoringModifiers: "+",
			isARepeat: false,
			keyCode: 24
		)!
		let recordedSplit = ShortcutBinding(event: ctrlShiftEqualEvent)
		precondition(recordedSplit == ShortcutBinding(keyEquivalent: "=", modifiers: [.control, .shift]),
		             "Ctrl+Shift+= must normalize shifted '+' via keyCode 24 to '='")
		precondition(prefs.conflictingDescriptor(for: recordedSplit!, excluding: "newTab", spaces: [])?.id == "newSplit",
		             "Ctrl+Shift+= must detect conflict with default newSplit descriptor")

		// 2. SettingsWindowController embeds NSHostingView in a plain container NSView with sizingOptions == [].
		let settingsController = SettingsWindowController(preferences: prefs)
		let settingsContent = settingsController.window!.contentView!
		precondition(type(of: settingsContent) == NSView.self,
		             "Settings window contentView must be a plain container NSView")
		precondition(settingsContent.subviews.count == 1)

		// 3. CreateProfileModalPresenter breaks retain cycle and deallocates overlay upon dismiss.
		weak var weakOverlay: CreateProfileModalOverlayHostView?
		autoreleasepool {
			let hostWindow = HeadlessTestWindow(
				contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
				styleMask: [.titled, .closable],
				backing: .buffered,
				defer: false
			)
			hostWindow.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
			let overlay = CreateProfileModalPresenter.present(
				in: hostWindow,
				existingProfileNames: ["Default"],
				onCreate: { _ in },
				onCancel: {}
			)
			weakOverlay = overlay
			precondition(weakOverlay != nil)
			overlay?.cancelOperation(nil)
			precondition(!CreateProfileModalPresenter.isPresented(in: hostWindow))
		}
		precondition(weakOverlay == nil, "CreateProfileModalOverlayHostView must deallocate after dismissal without retain cycle")

		// 4. Haptic feedback preference gates SidebarViewModel reorder haptics.
		let hapticModel = SidebarViewModel()
		var hapticCount = 0
		hapticModel.performHapticFeedback = { hapticCount += 1 }
		let tab1ID = UUID()
		let tab2ID = UUID()
		let node1 = SidebarTreeNode(id: tab1ID, kind: .tab, title: "A", section: .today)
		let node2 = SidebarTreeNode(id: tab2ID, kind: .tab, title: "B", section: .today)
		var hapticSnap = SidebarSnapshot()
		hapticSnap.todayNodes = [node1, node2]
		hapticSnap.hapticFeedbackOnReorder = true
		hapticModel.update(hapticSnap)
		_ = hapticModel.beginDrag(tab1ID)
		hapticModel.setDropTarget(.after(tab2ID))
		precondition(hapticCount == 1, "crossing a drop target must trigger haptic feedback when enabled")
		hapticModel.finishDrag()

		hapticSnap.hapticFeedbackOnReorder = false
		hapticModel.update(hapticSnap)
		_ = hapticModel.beginDrag(tab1ID)
		hapticModel.setDropTarget(.after(tab2ID))
		precondition(hapticCount == 1, "disabled hapticFeedbackOnReorder must suppress reorder haptics")
		hapticModel.finishDrag()

		// 5. Coordinator tests: Cmd+W in Settings, Shift+Cmd+L toggle & Escape priority,
		// ArcLayoutContainerView Cmd+S with Library open, multi-menu newSpace sync,
		// profile settings routing, and offset-based ABI checks.
		RegressionMockState.reset()

		var api = makeMinimalSDKAPI()
		api.set_event_callback = { cb, ctx in
			RegressionMockState.eventCallback = cb
			RegressionMockState.eventContext = ctx
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			RegressionMockState.nextProfileHandle += 1
			outHandle?.pointee = RegressionMockState.nextProfileHandle
			return RI_OK
		}
		api.tab_create = { profileHandle, cURL, outHandle in
			RegressionMockState.nextTabHandle += 1
			outHandle?.pointee = RegressionMockState.nextTabHandle
			RegressionMockState.createdURLsByProfile.append((profileHandle, cURL.map { String(cString: $0) } ?? ""))
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_stop_find = { _, _ in RI_OK }
		api.profile_clear_site_data = { _, _ in RI_OK }
		api.profile_clear_site_cache = { _, _ in RI_OK }
		api.profile_clear_site_cookies = { _, _ in RI_OK }
		api.tab_is_devtools_open = { _, outOpen in
			outOpen?.pointee = 1
			return RI_OK
		}

		let store = try! WorkspaceStore.inMemory()
		let profile1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let profile2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let profile3 = ProfileRecord(engineKey: "orphan", name: "Unassigned", sortOrder: 2)
		var space1 = SpaceRecord(profileID: profile1.id, name: "Personal", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile2.id, name: "Work", sortOrder: 1)
		let tab1 = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Home",
			currentURL: "https://home.example/",
			sortOrder: 0
		)
		space1.activeItemID = tab1.id
		try! store.applyImport(
			profiles: [profile1, profile2, profile3],
			spaces: [space1, space2],
			items: [tab1],
			setActiveSpaceID: space1.id
		)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }

			let p1Handle = coordinator.profileHandle(for: profile1.id)!
			var readyEvent = ri_event()
			readyEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
			readyEvent.type = RI_PROFILE_READY
			readyEvent.profile = p1Handle
			readyEvent.code = Int32(RI_OK.rawValue)
			withUnsafePointer(to: &readyEvent) { RegressionMockState.eventCallback?(RegressionMockState.eventContext, $0) }

			// 5a. Cmd+W when Settings window is key closes Settings without closing browser tab.
			let fakeSettingsWindow = TrackingClosableWindow(
				contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
				styleMask: [.titled, .closable],
				backing: .buffered,
				defer: false
			)
			let nonClosableWindow = TrackingClosableWindow(
				contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
				styleMask: [.titled],
				backing: .buffered,
				defer: false
			)
			let closeMenuItem = NSMenuItem(title: "Close Tab", action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)), keyEquivalent: "w")
			closeMenuItem.representedObject = BrowserCommand.closeTab()

			coordinator.keyWindowProvider = { fakeSettingsWindow }
			precondition(coordinator.validateMenuItem(closeMenuItem), "closable auxiliary keyWindow must validate Cmd+W")
			coordinator.performMenuCommand(closeMenuItem)
			precondition(fakeSettingsWindow.performCloseCount == 1, "Cmd+W must close key auxiliary window")
			precondition(coordinator.snapshot.items.contains { $0.id == tab1.id },
			             "Cmd+W in Settings must not close the active browser tab")

			coordinator.keyWindowProvider = { nonClosableWindow }
			precondition(!coordinator.validateMenuItem(closeMenuItem),
			             "non-closable auxiliary keyWindow must not validate Cmd+W")
			coordinator.keyWindowProvider = { coordinator.window }

			// 5b. Shift+Cmd+L toggles Library open and closed, and Escape respects priority order.
			precondition(!coordinator.sidebarView.model.isLibraryPresented)
			coordinator.perform(.openLibrary)
			precondition(coordinator.sidebarView.model.isLibraryPresented, "first Shift+Cmd+L must open Library")
			coordinator.perform(.openLibrary)
			precondition(!coordinator.sidebarView.model.isLibraryPresented, "second Shift+Cmd+L must toggle Library closed")

			// Escape priority: CommandBar -> FindBar -> Library.
			coordinator.openFindBar()
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab1.id)?.findState.isVisible == true)
			coordinator.perform(.newTab)
			precondition(!coordinator.layout.commandBar.isHidden)
			coordinator.sidebarView.model.openLibrary(tab: .archives)
			precondition(coordinator.sidebarView.model.isLibraryPresented)

			precondition(coordinator.handleEscapeKey())
			precondition(coordinator.layout.commandBar.isHidden
			             && coordinator.state.tabRuntime.runtime(forItemID: tab1.id)?.findState.isVisible == true
			             && coordinator.sidebarView.model.isLibraryPresented,
			             "Escape must dismiss Command Bar before Find Bar and Library")
			precondition(coordinator.handleEscapeKey())
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab1.id)?.findState.isVisible == false
			             && coordinator.sidebarView.model.isLibraryPresented,
			             "Escape must dismiss Find Bar before Library")
			precondition(coordinator.handleEscapeKey())
			precondition(!coordinator.sidebarView.model.isLibraryPresented,
			             "Escape must dismiss Library after higher-priority surfaces")

			// 5c. ArcLayoutContainerView Cmd+S with Library open closes Library and hides sidebar without re-entrancy glitch.
			coordinator.perform(.openLibrary)
			precondition(coordinator.layout.presentation.pinned && coordinator.layout.presentation.libraryPresented)
			coordinator.perform(.toggleSidebar)
			precondition(!coordinator.layout.presentation.pinned && !coordinator.layout.presentation.visible,
			             "Cmd+S with Library open must unpin and hide the sidebar cleanly")
			precondition(!coordinator.layout.presentation.libraryPresented && !coordinator.sidebarView.model.isLibraryPresented,
			             "Cmd+S with Library open must close Library without reverting pinned state")
			coordinator.perform(.toggleSidebar)
			precondition(coordinator.layout.presentation.pinned && coordinator.layout.presentation.visible)

			// 5d. MainMenuController updates BOTH File -> New Tab… and Tabs -> New Tab… and Spaces -> New Space… on shortcut override.
			let menuController = coordinator.mainMenuController!
			let newSpaceBinding = ShortcutBinding(keyEquivalent: "n", modifiers: [.command, .option])
			prefs.setCustomShortcut(newSpaceBinding, for: "newSpace")
			let spacesMenu = menuController.spacesMenu
			let spacesNewSpace = spacesMenu.items.first { ($0.representedObject as? BrowserCommand) == .newSpace }!
			precondition(spacesNewSpace.keyEquivalent == "n" && spacesNewSpace.keyEquivalentModifierMask == [.command, .option],
			             "Spaces -> New Space… must receive custom shortcut overrides")
			let newTabBinding = ShortcutBinding(keyEquivalent: "t", modifiers: [.command, .option])
			prefs.setCustomShortcut(newTabBinding, for: "newTab")
			let fileNewTab = menuController.fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .newTab }!
			let tabsNewTab = menuController.tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .newTab }!
			precondition(fileNewTab.keyEquivalent == "t" && fileNewTab.keyEquivalentModifierMask == [.command, .option])
			precondition(tabsNewTab.keyEquivalent == "t" && tabsNewTab.keyEquivalentModifierMask == [.command, .option],
			             "both File -> New Tab… and Tabs -> New Tab… must stay in sync on custom shortcut overrides")

			// 5e. openInternalSettingsURL refuses 0-space profile and queues non-ready profile until RI_PROFILE_READY.
			let beforeCount = RegressionMockState.createdURLsByProfile.count
			coordinator.openInternalSettingsURL("chrome://settings/privacy", inProfileID: profile3.id)
			precondition(RegressionMockState.createdURLsByProfile.count == beforeCount && coordinator.activeSpace?.id == space1.id,
			             "profile with no Space must never silently open settings in another profile")

			coordinator.openInternalSettingsURL("chrome://settings/privacy", inProfileID: profile2.id)
			precondition(coordinator.activeSpace?.id == space2.id,
			             "opening settings for another profile must switch to that profile's Space")
			precondition(RegressionMockState.createdURLsByProfile.count == beforeCount,
			             "unready profile must queue internal settings URL until RI_PROFILE_READY")
			let p2Handle = coordinator.profileHandle(for: profile2.id)!
			var p2Ready = ri_event()
			p2Ready.struct_size = UInt32(MemoryLayout<ri_event>.size)
			p2Ready.type = RI_PROFILE_READY
			p2Ready.profile = p2Handle
			p2Ready.code = Int32(RI_OK.rawValue)
			withUnsafePointer(to: &p2Ready) { RegressionMockState.eventCallback?(RegressionMockState.eventContext, $0) }
			precondition(RegressionMockState.createdURLsByProfile.last?.0 == p2Handle && RegressionMockState.createdURLsByProfile.last?.1 == "chrome://settings/privacy",
			             "RI_PROFILE_READY must open queued internal settings URL in the requested profile")
		}

		// 6. Offset-based ABI checks allow older struct_size up to profile_clear_site_data while gating granular clearing.
		var truncatedAPI = api
		let clearSiteDataEnd = MemoryLayout<ri_api_v2>.offset(of: \.profile_clear_site_data)! + MemoryLayout.size(ofValue: truncatedAPI.profile_clear_site_data)
		truncatedAPI.struct_size = UInt32(clearSiteDataEnd)
		let abiStore = try! WorkspaceStore.inMemory()
		try! abiStore.bootstrapIfNeeded()
		withUnsafePointer(to: &truncatedAPI) { ptr in
			let abiCoordinator = BrowserSessionCoordinator(api: ptr, store: abiStore, showWindow: false, preferences: prefs)
			defer { abiCoordinator.stop() }
			precondition(abiCoordinator.hasDevToolsStateAPI, "fields within struct_size must remain enabled")
			precondition(abiCoordinator.hasSiteDataClearingAPI, "profile_clear_site_data within struct_size must remain enabled")
			precondition(!abiCoordinator.hasHistorySessionAPI, "fields past struct_size must be gated off")
			precondition(!abiCoordinator.hasGranularSiteClearingAPI, "granular site clearing past struct_size must be gated off")
		}
	}

	// MARK: - 8. Final Hardening & Polish Regression Tests

	static func testFinalHardeningAndPolishFixes() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		// 1. ANSI physical keyCode fallback in ShortcutBinding(event:) when charactersIgnoringModifiers is non-ASCII.
		let nonASCIIKeyEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [.command, .option],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "å",
			charactersIgnoringModifiers: "å",
			isARepeat: false,
			keyCode: 0
		)!
		let fallbackBinding = ShortcutBinding(event: nonASCIIKeyEvent)
		precondition(fallbackBinding == ShortcutBinding(keyEquivalent: "a", modifiers: [.command, .option]),
		             "ShortcutBinding(event:) must fall back to ANSI physical keyCode for non-ASCII characters")

		// 2. Truncated ri_api_v2 at omnibar_accept safely gates FaviconStore and Context Menu API calls.
		var floorAPI = makeMinimalSDKAPI()
		let omnibarAcceptEnd = MemoryLayout<ri_api_v2>.offset(of: \.omnibar_accept)! + MemoryLayout.size(ofValue: floorAPI.omnibar_accept)
		floorAPI.struct_size = UInt32(omnibarAcceptEnd)
		floorAPI.favicon_open = { _, _, _, _ in
			preconditionFailure("favicon_open must not be invoked when outside struct_size")
		}
		floorAPI.favicon_close = { _ in
			preconditionFailure("favicon_close must not be invoked when outside struct_size")
		}
		floorAPI.favicon_query = { _, _, _ in
			preconditionFailure("favicon_query must not be invoked when outside struct_size")
		}
		floorAPI.tab_context_menu_execute = { _, _, _, _, _ in
			preconditionFailure("tab_context_menu_execute must not be invoked when outside struct_size")
		}
		floorAPI.tab_context_menu_dismiss = { _, _ in
			preconditionFailure("tab_context_menu_dismiss must not be invoked when outside struct_size")
		}
		withUnsafePointer(to: &floorAPI) { ptr in
			let favStore = FaviconStore(api: ptr, profile: 1)
			favStore.open()
			precondition(!favStore.isSupported, "FaviconStore must stay unsupported when favicon_open exceeds struct_size")
			var queried = false
			favStore.requestImage(forPageURL: "https://example.com/") { _ in queried = true }
			precondition(queried)
			favStore.close()

			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, preferences: prefs)
			coordinator.executeContextMenuAction(tabHandle: 1, requestID: 1, action: RI_CONTEXT_ACTION_RELOAD)
			coordinator.cancelContextMenu()
			coordinator.stop()
		}

		// 3. Full coordinator tests: ArcWindow title, modal shortcut blocking, Library Escape from search field,
		// alternate menu clearing/restoring, stripTrackingParametersOnCopy, Markdown copy, Library refresh,
		// per-pane Site Controls callback, and SettingsWindowController detachAndClose on stop().
		RegressionMockState.reset()
		var api = makeMinimalSDKAPI()
		api.set_event_callback = { cb, ctx in
			RegressionMockState.eventCallback = cb
			RegressionMockState.eventContext = ctx
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			RegressionMockState.nextProfileHandle += 1
			outHandle?.pointee = RegressionMockState.nextProfileHandle
			return RI_OK
		}
		api.tab_create = { _, _, outHandle in
			RegressionMockState.nextTabHandle += 1
			outHandle?.pointee = RegressionMockState.nextTabHandle
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }

		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let folder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .folder,
			title: "Docs",
			sortOrder: 0
		)
		let trackedURL = "https://example.com/article?utm_source=arc&id=42"
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			parentFolderID: folder.id,
			section: .pinned,
			kind: .tab,
			title: "Article [1]",
			anchorURL: trackedURL,
			currentURL: trackedURL,
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Second",
			currentURL: "https://second.example/",
			sortOrder: 0
		)
		space.activeItemID = tabA.id
		try! store.applyImport(
			profiles: [profile],
			spaces: [space],
			items: [folder, tabA, tabB],
			setActiveSpaceID: space.id
		)

		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)

			// 3a. ArcWindow title casing.
			precondition(coordinator.window.title == "RiArc", "ArcWindow title must use RiArc casing")

			// 3b. Block main-window shortcuts while CreateProfileModalOverlayHostView is visible.
			coordinator.sidebarRequestCreateProfile(assigningToSpaceID: space.id)
			precondition(CreateProfileModalPresenter.isPresented(in: coordinator.window))
			let blockedKeys: [(String, UInt16)] = [("w", 13), ("t", 17), ("l", 37), ("s", 1), ("1", 18)]
			let initialItemCount = coordinator.snapshot.items.count
			for (char, code) in blockedKeys {
				let event = NSEvent.keyEvent(
					with: .keyDown,
					location: .zero,
					modifierFlags: .command,
					timestamp: 0,
					windowNumber: coordinator.window.windowNumber,
					context: nil,
					characters: char,
					charactersIgnoringModifiers: char,
					isARepeat: false,
					keyCode: code
				)!
				precondition(coordinator.window.performKeyEquivalent(with: event),
				             "Cmd+\(char) must be consumed while CreateProfileModalOverlayHostView is visible")
			}
			precondition(coordinator.snapshot.items.count == initialItemCount,
			             "Cmd+W behind modal must not close tabs")
			precondition(coordinator.layout.commandBar.isHidden,
			             "Cmd+T / Cmd+L behind modal must not open Command Bar")
			precondition(coordinator.layout.presentation.pinned,
			             "Cmd+S behind modal must not hide sidebar")
			precondition(coordinator.handleEscapeKey())
			precondition(!CreateProfileModalPresenter.isPresented(in: coordinator.window))

			// 3c. Escape closes Library even when a Library search field (editable NSText in sidebar) is first responder.
			coordinator.sidebarView.model.openLibrary(tab: .downloads)
			precondition(coordinator.sidebarView.model.isLibraryPresented)
			let fakeSearchEditor = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
			fakeSearchEditor.isEditable = true
			coordinator.layout.sidebar.addSubview(fakeSearchEditor)
			coordinator.window.makeFirstResponder(fakeSearchEditor)
			precondition(coordinator.handleEscapeKey(),
			             "Escape must close Library when a Library Downloads/Archive/History search field is first responder")
			precondition(!coordinator.sidebarView.model.isLibraryPresented)
			fakeSearchEditor.removeFromSuperview()

			// 3d. Alternate menu items (Ctrl++, Cmd+Left) and separate selectNextTab/tabSwitcherForward shortcuts clear when rebound and restore on reset.
			let menuController = coordinator.mainMenuController!
			let viewMenu = menuController.viewMenu
			let tabsMenu = menuController.tabsMenu
			let splitAlternate = viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .newSplit && $0.isAlternate }!
			let nextTabPrimary = tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .selectNextTab && !$0.isAlternate }!
			let nextTabAlternate = tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .selectNextTab && $0.isAlternate }
			precondition(splitAlternate.keyEquivalent == "+" && splitAlternate.keyEquivalentModifierMask == .control)
			precondition(nextTabPrimary.keyEquivalent == String(UnicodeScalar(NSDownArrowFunctionKey)!) &&
			             nextTabPrimary.keyEquivalentModifierMask == [.command, .option])
			precondition(nextTabAlternate == nil,
			             "selectNextTab must not own a Ctrl+Tab alternate now that tabSwitcherForward is separate")

			prefs.setCustomShortcut(ShortcutBinding(keyEquivalent: "\\", modifiers: [.command, .shift]), for: "newSplit")
			prefs.setCustomShortcut(.unassigned, for: "selectNextTab")
			precondition(splitAlternate.keyEquivalent.isEmpty && splitAlternate.keyEquivalentModifierMask.isEmpty,
			             "rebinding newSplit must clear its Ctrl++ alternate menu item")
			precondition(nextTabPrimary.keyEquivalent.isEmpty && nextTabPrimary.keyEquivalentModifierMask.isEmpty,
			             "clearing selectNextTab must clear its primary menu shortcut")
			precondition(prefs.effectiveBinding(forCommandID: "tabSwitcherForward") == ShortcutBinding(keyEquivalent: "\t", modifiers: .control),
			             "clearing selectNextTab must not disturb separate tabSwitcherForward Ctrl+Tab shortcut")

			prefs.resetAllShortcuts()
			precondition(splitAlternate.keyEquivalent == "+" && splitAlternate.keyEquivalentModifierMask == .control,
			             "resetting shortcuts must restore Ctrl++ alternate menu item")
			precondition(nextTabPrimary.keyEquivalent == String(UnicodeScalar(NSDownArrowFunctionKey)!) &&
			             nextTabPrimary.keyEquivalentModifierMask == [.command, .option],
			             "resetting shortcuts must restore Cmd+Opt+Down display default")

			// 3e. copyItemLink, copyFolderLinks, and copyItemLinkAsMarkdown respect stripTrackingParametersOnCopy.
			prefs.stripTrackingParametersOnCopy = true
			coordinator.copyItemLink(tabA.id)
			precondition(clipboard.copiedStrings.last == "https://example.com/article?id=42")
			precondition(clipboard.string == "https://example.com/article?id=42")
			coordinator.copyFolderLinks(folder.id)
			precondition(clipboard.copiedStrings.last == "https://example.com/article?id=42")
			precondition(clipboard.string == "https://example.com/article?id=42")
			coordinator.copyItemLinkAsMarkdown(tabA.id)
			precondition(clipboard.copiedStrings.last == "[Article \\[1\\]](https://example.com/article?id=42)")
			precondition(clipboard.string == "[Article \\[1\\]](https://example.com/article?id=42)")

			prefs.stripTrackingParametersOnCopy = false
			coordinator.copyItemLink(tabA.id)
			precondition(clipboard.copiedStrings.last == trackedURL,
			             "copyItemLink must preserve tracking parameters when stripTrackingParametersOnCopy is false")
			precondition(clipboard.string == trackedURL)
			coordinator.copyFolderLinks(folder.id)
			precondition(clipboard.copiedStrings.last == trackedURL,
			             "copyFolderLinks must preserve tracking parameters when stripTrackingParametersOnCopy is false")
			precondition(clipboard.string == trackedURL)
			coordinator.copyItemLinkAsMarkdown(tabA.id)
			precondition(clipboard.copiedStrings.last == "[Article \\[1\\]](\(trackedURL))")
			precondition(clipboard.string == "[Article \\[1\\]](\(trackedURL))")

			// 3f. Bottom-left Library button refreshes snapshot from SQLite before showing Library.
			let externalArchive = ArchiveRecord(
				profileID: profile.id,
				spaceID: space.id,
				url: "https://archived.example/",
				title: "External Archive",
				reason: .closed
			)
			try! store.insertArchiveRow(externalArchive)
			precondition(!coordinator.state.streams.archives.contains { $0.id == externalArchive.id })
			coordinator.sidebarView.model.toggleLibrary(defaultTab: .downloads)
			precondition(coordinator.sidebarView.model.isLibraryPresented)
			precondition(coordinator.state.streams.archives.contains { $0.id == externalArchive.id },
			             "clicking Library button must refresh snapshot from store")
			coordinator.sidebarView.model.closeLibrary()

			// 3g. Per-pane Site Controls callback activates target pane cleanly.
			coordinator.openPaneSiteControls(tabB.id)
			precondition(coordinator.activeItem?.id == tabB.id,
			             "opening Site Controls on another pane must focus that pane")

			// 3h. stop() closes SettingsWindowController.shared and detaches delegates.
			menuController.presentSettings(tab: .general, orderFront: false)
			precondition(SettingsWindowController.shared.actionDelegate != nil)
			coordinator.stop()
			precondition(SettingsWindowController.shared.actionDelegate == nil,
			             "coordinator.stop() must detach SettingsWindowController.shared.actionDelegate")
			precondition(coordinator.window.commandDelegate == nil && coordinator.layout.sidebar.actionDelegate == nil,
			             "coordinator.stop() must detach window and sidebar delegates")
		}
	}

	// MARK: - 9. Arc Modals, Context Menus, Cross-Profile Favorite Move & Pinned Favicon Reset

	static func testArcModalsMenusAndFaviconReset() {
		// 1. EditPinnedURLModalView validation & QuitConfirmationModalView layout fit.
		precondition(!EditPinnedURLModalView.canSave(url: ""))
		precondition(!EditPinnedURLModalView.canSave(url: "   "))
		precondition(!EditPinnedURLModalView.canSave(url: "hello world"))
		precondition(!EditPinnedURLModalView.canSave(url: "not-a-url"))
		precondition(!EditPinnedURLModalView.canSave(url: "javascript:alert(1)"))
		precondition(!EditPinnedURLModalView.canSave(url: "data:text/html,hi"))
		precondition(!EditPinnedURLModalView.canSave(url: "http://"))
		precondition(!EditPinnedURLModalView.canSave(url: "https://.com"))
		precondition(!EditPinnedURLModalView.canSave(url: "https://example..com"))
		precondition(EditPinnedURLModalView.canSave(url: "https://www.bilibili.com/"))
		precondition(EditPinnedURLModalView.validatedURL("  https://arc.net  ") == "https://arc.net")
		precondition(EditPinnedURLModalView.validatedURL("arc.net") == "https://arc.net")
		precondition(EditPinnedURLModalView.validatedURL("localhost:3000/app") == "http://localhost:3000/app")
		precondition(EditPinnedURLModalView.validatedURL("http://localhost:8080") == "http://localhost:8080")
		precondition(EditPinnedURLModalView.validatedURL("file:///tmp/index.html") == "file:///tmp/index.html")
		precondition(EditPinnedURLModalView.validatedURL("chrome://settings") == "chrome://settings")
		precondition(EditPinnedURLModalView.normalizedURL("  https://arc.net  ") == "https://arc.net")

		// QuitConfirmationModalView must be wide enough for all 3 buttons without overflow.
		precondition(QuitConfirmationModalView.cardWidth >= 468)
		let quitHost = NSHostingView(
			rootView: QuitConfirmationModalView(
				onQuitDontAskAgain: {},
				onCancel: {},
				onQuit: {}
			)
		)
		quitHost.frame = NSRect(x: 0, y: 0, width: 620, height: 420)
		quitHost.layoutSubtreeIfNeeded()
		precondition(quitHost.fittingSize.width <= QuitConfirmationModalView.cardWidth + 4,
		             "Quit confirmation modal buttons must fit cleanly within QuitConfirmationModalView.cardWidth")

		// 2. Pinned tab favicon single-click action logic (only resets when navigated away from anchor).
		precondition(
			SidebarTabRowView.faviconClickAction(
				for: .pinned,
				clickCount: 1,
				isRenaming: false,
				hasAnchorURL: true,
				isAwayFromAnchor: true
			) == .resetToAnchor,
			"single-clicking a pinned tab's favicon when navigated away must reset to anchor URL"
		)
		precondition(
			SidebarTabRowView.faviconClickAction(
				for: .pinned,
				clickCount: 1,
				isRenaming: false,
				hasAnchorURL: true,
				isAwayFromAnchor: false
			) == .selectTab,
			"single-clicking a pinned tab's favicon when already at anchor URL must select without reloading"
		)
		precondition(
			SidebarTabRowView.faviconClickAction(
				for: .pinned,
				clickCount: 2,
				isRenaming: false,
				hasAnchorURL: true,
				isAwayFromAnchor: false
			) == .beginInlineRename
		)
		precondition(
			SidebarTabRowView.faviconClickAction(for: .pinned, clickCount: 1, isRenaming: false, hasAnchorURL: false)
				== .selectTab
		)
		precondition(
			SidebarTabRowView.faviconClickAction(for: .today, clickCount: 1, isRenaming: false, hasAnchorURL: false)
				== .selectTab
		)
		precondition(
			SidebarTabRowView.faviconClickAction(for: .today, clickCount: 2, isRenaming: false, hasAnchorURL: false)
				== .beginInlineRename
		)
		precondition(
			SidebarTabRowView.faviconClickAction(for: .pinned, clickCount: 1, isRenaming: true, hasAnchorURL: true)
				== .none
		)

		// 3. Space options NSMenu fidelity (omitting unbuilt cloud Live Folders / Share Space).
		let defaultProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let targetSpaceItem = SidebarSpaceItem(
			id: UUID(),
			profileID: defaultProfile.id,
			profileName: defaultProfile.name,
			name: "Archive Space",
			iconName: "star",
			theme: .ocean,
			isActive: false
		)
		let spaceCoordinator = SpaceMenuOptionsButton.Coordinator(
			isMenuOpen: .constant(false),
			actions: SidebarSpaceMenuActions(
				onChangeIcon: {},
				onRename: {},
				onEditTheme: {},
				onSelectProfile: { _ in },
				onNewProfile: {},
				onNewFolder: {},
				onExportIntoSpace: { _ in },
				onManageSpaces: {},
				onDeleteSpace: {}
			)
		)
		spaceCoordinator.spaceName = "Test"
		spaceCoordinator.profiles = [defaultProfile, workProfile]
		spaceCoordinator.currentProfileID = defaultProfile.id
		spaceCoordinator.exportTargetSpaces = [targetSpaceItem]
		spaceCoordinator.canDeleteSpace = true
		spaceCoordinator.showsManageSpaces = true

		let fullSpaceMenu = spaceCoordinator.buildMenu()
		let fullTitles = fullSpaceMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
		precondition(
			fullTitles == [
				"Change Space Icon…",
				"Rename Space…",
				"Edit Theme Color…",
				"Set Profile",
				"New Folder",
				"Export “Test” into Folder",
				"Manage Spaces…",
				"Delete Space"
			],
			"Space menu must match Arc order while omitting unbuilt cloud Live Folders and Share Space"
		)
		let setProfileSubmenu = fullSpaceMenu.item(withTitle: "Set Profile")?.submenu
		precondition(setProfileSubmenu?.items.first?.title == "Default" && setProfileSubmenu?.items.first?.state == .on)
		precondition(setProfileSubmenu?.items.last?.title == "New Profile…")
		let exportItem = fullSpaceMenu.item(withTitle: "Export “Test” into Folder")
		precondition(exportItem?.submenu?.items.count == 1)
		precondition(exportItem?.submenu?.items.first?.image != nil)

		spaceCoordinator.exportTargetSpaces = []
		let singleSpaceMenu = spaceCoordinator.buildMenu()
		let disabledExport = singleSpaceMenu.item(withTitle: "Export “Test” into Folder")
		precondition(disabledExport != nil && disabledExport?.isEnabled == false,
		             "Export into Folder must appear disabled when no other same-profile spaces exist")

		// 4. Native Share service discovery excludes Safari Reading List and normalizes full-color 16x16 icons.
		let shareServices = SidebarShareServiceProvider.servicesForWebURL()
		precondition(!shareServices.contains { $0.title == "Add to Reading List" },
		             "Share menu must exclude Safari Reading List")
		for entry in shareServices {
			precondition(!entry.title.isEmpty)
			precondition(entry.icon.size == NSSize(width: 16, height: 16))
			precondition(!entry.icon.isTemplate)
		}

		// 5. Coordinator modal flows (Edit Pinned URL, Delete Space), cross-profile Favorite move, and live favicon reset.
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)
		let store = try! WorkspaceStore.inMemory()
		let space1 = SpaceRecord(profileID: defaultProfile.id, name: "Home", iconName: "sparkles", theme: .ocean, sortOrder: 0)
		let space2 = SpaceRecord(profileID: defaultProfile.id, name: "Temp", iconName: "bolt", theme: .sunset, sortOrder: 1)
		let workSpace = SpaceRecord(profileID: workProfile.id, name: "Work", iconName: "briefcase", theme: .forest, sortOrder: 0)
		let fav = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Bilibili",
			anchorURL: "https://www.bilibili.com/",
			currentURL: "https://www.bilibili.com/video/BV1xx",
			sortOrder: 0
		)
		let pinned = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: space1.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/",
			currentURL: "https://docs.example/guides/deep",
			sortOrder: 0
		)
		let today = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Scratch",
			currentURL: "https://scratch.example/",
			sortOrder: 0
		)
		try! store.createProfile(defaultProfile)
		try! store.createProfile(workProfile)
		try! store.createSpace(space1)
		try! store.createSpace(space2)
		try! store.createSpace(workSpace)
		try! store.setActiveSpace(id: space1.id)
		try! store.insertItem(fav)
		try! store.insertItem(pinned)
		try! store.insertItem(today)

		enum ModalMenuMockState {
			static var closedHandles: [ri_handle] = []
			static var navigated: [(ri_handle, String)] = []
			static var nextTabHandle: ri_handle = 100
			static var nextProfileHandle: ri_handle = 1
			static var eventCallback: ri_event_callback?
			static var eventContext: UnsafeMutableRawPointer?

			static func reset() {
				closedHandles.removeAll()
				navigated.removeAll()
				nextTabHandle = 100
				nextProfileHandle = 1
				eventCallback = nil
				eventContext = nil
			}
		}
		ModalMenuMockState.reset()

		var api = makeMinimalSDKAPI()
		api.set_event_callback = { cb, ctx in
			ModalMenuMockState.eventCallback = cb
			ModalMenuMockState.eventContext = ctx
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			let h = ModalMenuMockState.nextProfileHandle
			ModalMenuMockState.nextProfileHandle += 1
			outHandle?.pointee = h
			return RI_OK
		}
		api.tab_create = { _, _, outHandle in
			let h = ModalMenuMockState.nextTabHandle
			ModalMenuMockState.nextTabHandle += 1
			outHandle?.pointee = h
			return RI_OK
		}
		api.tab_close = { handle in
			ModalMenuMockState.closedHandles.append(handle)
			return RI_OK
		}
		api.tab_navigate = { handle, rawURL in
			if let rawURL {
				ModalMenuMockState.navigated.append((handle, String(cString: rawURL)))
			}
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }

			if let defaultProfileHandle = coordinator.profileHandle(for: defaultProfile.id) {
				var ready = ri_event()
				ready.type = RI_PROFILE_READY
				ready.profile = defaultProfileHandle
				ModalMenuMockState.eventCallback?(ModalMenuMockState.eventContext, &ready)
			}

			// 5a. handleEscapeKey invokes overlay.onEscape?() so onCancel runs on ArcModalPresenter modals.
			var modalCancelCount = 0
			_ = ArcModalPresenter.present(
				in: coordinator.window,
				id: .createProfile,
				accessibilityIdentifier: "testCancelModalOverlay",
				onCancel: { modalCancelCount += 1 }
			) { _ in
				EmptyView()
			}
			precondition(coordinator.handleEscapeKey())
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(modalCancelCount == 1, "handleEscapeKey must invoke overlay.onEscape so onCancel executes")

			// 5a2. Edit Pinned URL modal presents for both Pinned tabs and Favorites, dismisses on ESC, and rejects invalid URLs.
			coordinator.sidebarRequestEditPinnedURL(pinned.id)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .editPinnedURL(pinned.id))
			precondition(coordinator.handleEscapeKey())
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))

			let originalPinnedAnchor = coordinator.snapshot.items.first(where: { $0.id == pinned.id })?.anchorURL
			coordinator.sidebarSetAnchorURL(pinned.id, anchorURL: "not a valid url")
			precondition(
				coordinator.snapshot.items.first(where: { $0.id == pinned.id })?.anchorURL == originalPinnedAnchor,
				"setItemAnchorURL must reject invalid Pinned URL strings without turning them into search URLs"
			)

			coordinator.sidebarRequestEditPinnedURL(fav.id)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .editPinnedURL(fav.id))
			precondition(coordinator.handleEscapeKey())
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))

			// 5b. Clicking an inactive live Pinned tab's favicon resets to anchorURL AND activates it,
			// and calling reset again while already at anchorURL must NOT needlessly reload.
			coordinator.activateItem(pinned.id)
			let pinnedHandle = coordinator.liveHandle(for: pinned.id)!
			coordinator.activateItem(today.id)
			precondition(coordinator.activeItem?.id == today.id)
			coordinator.sidebarResetToAnchor(pinned.id)
			precondition(
				ModalMenuMockState.navigated.last?.0 == pinnedHandle
					&& ModalMenuMockState.navigated.last?.1 == "https://docs.example/",
				"resetting a live pinned tab navigated away must navigate back to anchorURL"
			)
			precondition(coordinator.activeItem?.id == pinned.id,
			             "clicking an inactive pinned tab's favicon must also activate that tab")
			precondition(coordinator.snapshot.items.first(where: { $0.id == pinned.id })?.isAwayFromAnchor == false)

			// Already at anchor: calling sidebarResetToAnchor again must not issue a redundant tab_navigate.
			let navCountAtAnchor = ModalMenuMockState.navigated.count
			coordinator.sidebarResetToAnchor(pinned.id)
			precondition(
				ModalMenuMockState.navigated.count == navCountAtAnchor,
				"clicking/resetting a live pinned tab already at anchorURL must not needlessly reload"
			)

			// 5c. Favorite Move to > Profile isolates WebContents and moves Favorite to target Profile in SQLite.
			coordinator.activateItem(fav.id)
			let oldFavHandle = coordinator.liveHandle(for: fav.id)!
			coordinator.sidebarMoveFavorite(fav.id, toProfile: workProfile.id)
			precondition(ModalMenuMockState.closedHandles.contains(oldFavHandle),
			             "moving a Favorite across profiles must close its old profile's live WebContents")
			precondition(coordinator.liveHandle(for: fav.id) == nil,
			             "moved Favorite must not retain a live tab handle from the old profile")
			let movedItem = coordinator.snapshot.items.first(where: { $0.id == fav.id })!
			precondition(movedItem.profileID == workProfile.id)
			precondition(movedItem.section == .favorite && movedItem.spaceID == nil)
			precondition(movedItem.anchorURL == "https://www.bilibili.com/" && movedItem.currentURL == nil)
			precondition(!coordinator.sidebarView.model.favorites.contains { $0.id == fav.id })

			coordinator.switchToSpace(workSpace.id)
			precondition(coordinator.sidebarView.model.favorites.contains { $0.id == fav.id },
			             "target profile's Space must project the moved Favorite")

			// 5d. Delete Space confirmation modal: ESC preserves space, Return confirms deletion.
			coordinator.sidebarDeleteSpace(space2.id)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .deleteSpace(space2.id))
			precondition(coordinator.snapshot.spaces.contains { $0.id == space2.id },
			             "opening Delete Space modal must not delete the Space before confirmation")
			precondition(coordinator.handleEscapeKey())
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(coordinator.snapshot.spaces.contains { $0.id == space2.id },
			             "ESC on Delete Space modal must cancel deletion")

			coordinator.sidebarDeleteSpace(space2.id)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .deleteSpace(space2.id))
			let returnKeyEvent = NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [],
				timestamp: 0,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				characters: "\r",
				charactersIgnoringModifiers: "\r",
				isARepeat: false,
				keyCode: 36
			)!
			coordinator.window.sendEvent(returnKeyEvent)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
			precondition(!coordinator.snapshot.spaces.contains { $0.id == space2.id },
			             "Return on Delete Space modal must confirm and delete the Space")
		}
	}

	// MARK: - 10. Dynamic Shortcut Keycaps, Conflict Priority & General Tab Lifecycle Settings

	static func testShortcutsDetailKeycapsPriorityAndGeneralSettingsRouting() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// 1. Every shortcut descriptor carries a non-empty description and dynamic keycap tokens.
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let descriptors = prefs.shortcutDescriptors(spaces: [space])
		for descriptor in descriptors {
			precondition(!descriptor.actionDescription.isEmpty, "shortcut \(descriptor.id) must have an actionDescription")
		}
		let splitDescriptor = descriptors.first { $0.id == "newSplit" }!
		precondition(prefs.effectiveBinding(for: splitDescriptor).keycapTokens == ["\u{2303}", "\u{21E7}", "="])

		// 2. Conflict priority persists, marks the shortcut modified, and resets individually or all at once.
		precondition(prefs.conflictPriority(for: "newSplit") == .preferRiArc)
		precondition(!prefs.isShortcutModified(commandID: "newSplit"))
		prefs.setConflictPriority(.useBoth, for: "newSplit")
		precondition(prefs.conflictPriority(for: "newSplit") == .useBoth)
		precondition(prefs.isShortcutModified(commandID: "newSplit"))
		precondition(prefs.hasCustomShortcuts)

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.conflictPriority(for: "newSplit") == .useBoth)
		precondition(reloaded.conflictPriority(for: .newSplit) == .useBoth)

		reloaded.resetShortcut(for: "newSplit")
		precondition(reloaded.conflictPriority(for: "newSplit") == .preferRiArc)
		precondition(!reloaded.isShortcutModified(commandID: "newSplit"))

		// 3. Conflict priority routes web-focused key equivalents deterministically (preferRiArc, preferWebsite, useBoth).
		var api = makeMinimalSDKAPI()
		let store = try! WorkspaceStore.inMemory()
		try! store.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)
		var virtualNow = Date(timeIntervalSince1970: 10_000)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: reloaded,
				now: { virtualNow }
			)
			defer { coordinator.stop() }

			final class FakeWebView: NSView {
				override var acceptsFirstResponder: Bool { true }
			}
			let fakeWebView = FakeWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
			coordinator.stageView.webHostView.addSubview(fakeWebView)
			precondition(coordinator.window.makeFirstResponder(fakeWebView))

			// Default (.preferRiArc): RiArc owns the shortcut.
			precondition(!coordinator.shouldRouteKeyEquivalentToWebView(.newSplit))

			// .preferWebsite: always route to focused web view.
			reloaded.setConflictPriority(.preferWebsite, for: "newSplit")
			precondition(coordinator.shouldRouteKeyEquivalentToWebView(.newSplit))
			precondition(coordinator.shouldRouteKeyEquivalentToWebView(.newSplit))

			// .useBoth: first press routes to website, second press within double-press window routes to RiArc.
			reloaded.setConflictPriority(.useBoth, for: "newSplit")
			precondition(coordinator.shouldRouteKeyEquivalentToWebView(.newSplit),
			             "first press in Use Both mode must route to website")
			virtualNow = virtualNow.addingTimeInterval(0.25)
			precondition(!coordinator.shouldRouteKeyEquivalentToWebView(.newSplit),
			             "second press within window in Use Both mode must execute RiArc shortcut")
			virtualNow = virtualNow.addingTimeInterval(0.25)
			precondition(coordinator.shouldRouteKeyEquivalentToWebView(.newSplit),
			             "next press after consuming double-press must route to website again")
			virtualNow = virtualNow.addingTimeInterval(BrowserSessionCoordinator.useBothShortcutDoublePressWindow + 0.1)
			precondition(coordinator.shouldRouteKeyEquivalentToWebView(.newSplit),
			             "press after double-press window expiry must route to website")

			// 4. Archive -> Auto-Archive Settings… opens General tab (where Archive & Sleep schedules live).
			let mockMenuDelegate = MockMenuActionDelegate(spaces: [space], activeSpaceID: space.id, archives: [])
			let previousMainMenu = NSApp.mainMenu
			defer { NSApp.mainMenu = previousMainMenu }
			let menuController = MainMenuController.install(
				with: coordinator,
				actionDelegate: mockMenuDelegate,
				preferences: reloaded
			)
			let autoArchiveItem = menuController.archiveMenu.items.first { $0.title == "Auto-Archive Settings…" }!
			precondition(autoArchiveItem.action == #selector(MainMenuController.openGeneralSettings(_:)))
			menuController.openGeneralSettings(autoArchiveItem)
			precondition(mockMenuDelegate.openedSettingsTabs.last == .general)
		}
	}

	// MARK: - 11. Search Engine Settings & End-to-End Omnibar Routing

	private enum SearchRoutingMockSDK {
		static var createdURLs: [String] = []
		static var navigatedURLs: [String] = []
		static var omnibarAcceptedCount = 0
		static var nextHandle: ri_handle = 500
	}

	static func testSearchEngineSettingsAndEndToEndOmnibarRouting() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let prefs = BrowserPreferences(userDefaults: defaults)
		precondition(prefs.searchEnginePreset == .google)
		precondition(!prefs.usesCustomSearchURLRouting)
		precondition(prefs.searchURL(for: "swift appkit") == "https://www.google.com/search?q=swift%20appkit")

		// Preset selection & persistence.
		prefs.searchEnginePreset = .duckDuckGo
		precondition(prefs.usesCustomSearchURLRouting)
		precondition(prefs.searchURL(for: "a&b=c +d") == "https://duckduckgo.com/?q=a%26b%3Dc%20%2Bd")
		precondition(
			BrowserSessionCoordinator.fallbackNavigationURL(for: "riarc browser", preferences: prefs)
				== "https://duckduckgo.com/?q=riarc%20browser"
		)
		// Direct URLs still navigate directly rather than searching.
		precondition(
			BrowserSessionCoordinator.fallbackNavigationURL(for: "example.com/docs", preferences: prefs)
				== "https://example.com/docs"
		)

		// Custom URL validation & fallback safety.
		precondition(BrowserPreferences.isValidCustomSearchEngineURL("https://search.example.org/find?q=%s"))
		precondition(!BrowserPreferences.isValidCustomSearchEngineURL("https://search.example.org/find?q=missing"))
		precondition(!BrowserPreferences.isValidCustomSearchEngineURL("javascript:alert(%s)"))
		precondition(!BrowserPreferences.isValidCustomSearchEngineURL("https:///%s"))

		prefs.searchEnginePreset = .custom
		prefs.customSearchEngineURL = "not-a-valid-template"
		precondition(!prefs.isCustomSearchEngineURLValid)
		precondition(!prefs.usesCustomSearchURLRouting)
		precondition(prefs.activeSearchEngineTemplate == SearchEnginePreset.google.urlTemplate)

		prefs.customSearchEngineURL = "https://kagi.example/search?q=%s&lang=en"
		precondition(prefs.isCustomSearchEngineURLValid)
		precondition(prefs.usesCustomSearchURLRouting)
		precondition(prefs.activeSearchEngineDisplayName == "kagi.example")
		precondition(prefs.searchURL(for: "arc tabs") == "https://kagi.example/search?q=arc%20tabs&lang=en")

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.searchEnginePreset == .custom)
		precondition(reloaded.customSearchEngineURL == "https://kagi.example/search?q=%s&lang=en")

		// SettingsViewModel.openSearchSettings routes to General tab.
		let settingsVM = SettingsViewModel(preferences: reloaded)
		settingsVM.selectTab(.profiles)
		settingsVM.openSearchSettings()
		precondition(settingsVM.selectedTab == .general)

		// End-to-end Command Bar live omnibar search candidate + fallback search routing.
		SearchRoutingMockSDK.createdURLs = []
		SearchRoutingMockSDK.navigatedURLs = []
		SearchRoutingMockSDK.omnibarAcceptedCount = 0
		SearchRoutingMockSDK.nextHandle = 500

		var api = makeMinimalSDKAPI()
		api.tab_create = { _, urlPtr, outHandle in
			SearchRoutingMockSDK.createdURLs.append(urlPtr.map { String(cString: $0) } ?? "")
			SearchRoutingMockSDK.nextHandle += 1
			outHandle?.pointee = SearchRoutingMockSDK.nextHandle
			return RI_OK
		}
		api.tab_navigate = { _, urlPtr in
			SearchRoutingMockSDK.navigatedURLs.append(urlPtr.map { String(cString: $0) } ?? "")
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.omnibar_open = { _, _, _, outHandle in
			outHandle?.pointee = 900
			return RI_OK
		}
		api.omnibar_query = { _, _, _, _, _ in RI_OK }
		api.omnibar_accept = { _, _, _, _, outHandle in
			SearchRoutingMockSDK.omnibarAcceptedCount += 1
			outHandle?.pointee = 999
			return RI_OK
		}
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_close = { _ in RI_OK }

		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Home", sortOrder: 0)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: reloaded
			)
			defer { coordinator.stop() }
			var readyEvent = ri_event()
			readyEvent.struct_size = UInt32(MemoryLayout<ri_event>.size)
			readyEvent.type = RI_PROFILE_READY
			readyEvent.profile = 1
			coordinator.handleProfileReady(readyEvent)

			// 1. Live omnibar search candidate routes to configured custom search engine instead of Chromium Google default.
			coordinator.perform(.newTab)
			coordinator.commandBarChanged("riarc shortcuts", cursorUTF8: 15)
			"https://www.google.com/search?q=riarc+shortcuts".withCString { cURL in
				"riarc shortcuts".withCString { cContents in
					"Google Search".withCString { cDesc in
						"riarc shortcuts".withCString { cFill in
							var candidate = ri_omnibar_candidate()
							candidate.candidate_id = 42
							candidate.url = cURL
							candidate.contents = cContents
							candidate.description = cDesc
							candidate.fill_into_edit = cFill
							candidate.is_default = 1
							candidate.is_search = 1
							candidate.category = RI_OMNIBAR_CATEGORY_SEARCH
							withUnsafePointer(to: &candidate) { candPtr in
								var snap = ri_omnibar_snapshot()
								snap.session = 900
								snap.request_id = coordinator.queryID
								snap.generation = 1
								snap.candidates = candPtr
								snap.count = 1
								snap.done = 1
								snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
								snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
								coordinator.receiveCompletion(snap)
							}
						}
					}
				}
			}

			coordinator.commandBarSubmit("riarc shortcuts", newTab: true)
			precondition(
				SearchRoutingMockSDK.omnibarAcceptedCount == 0,
				"non-Google search engine must bypass Chromium's hardcoded Google omnibar_accept"
			)
			precondition(
				SearchRoutingMockSDK.createdURLs.last == "https://kagi.example/search?q=riarc%20shortcuts&lang=en",
				"Command Bar search must open configured custom search URL; got \(SearchRoutingMockSDK.createdURLs)"
			)

			// 2. Switching to Brave Search routes subsequent current-tab searches through Brave.
			reloaded.searchEnginePreset = .brave
			coordinator.perform(.editLocation)
			coordinator.commandBarChanged("macos swiftui", cursorUTF8: 13)
			"https://www.google.com/search?q=macos+swiftui".withCString { cURL in
				"macos swiftui".withCString { cContents in
					"Google Search".withCString { cDesc in
						"macos swiftui".withCString { cFill in
							var candidate = ri_omnibar_candidate()
							candidate.candidate_id = 43
							candidate.url = cURL
							candidate.contents = cContents
							candidate.description = cDesc
							candidate.fill_into_edit = cFill
							candidate.is_default = 1
							candidate.is_search = 1
							candidate.category = RI_OMNIBAR_CATEGORY_SEARCH
							withUnsafePointer(to: &candidate) { candPtr in
								var snap = ri_omnibar_snapshot()
								snap.session = 900
								snap.request_id = coordinator.queryID
								snap.generation = 2
								snap.candidates = candPtr
								snap.count = 1
								snap.done = 1
								snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
								snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
								coordinator.receiveCompletion(snap)
							}
						}
					}
				}
			}
			coordinator.commandBarSubmit("macos swiftui", newTab: false)
			precondition(
				SearchRoutingMockSDK.navigatedURLs.last == "https://search.brave.com/search?q=macos%20swiftui",
				"current-tab search must navigate active tab to configured Brave Search URL"
			)
		}

		// Reset restores Google default.
		reloaded.resetAllPreferences()
		precondition(reloaded.searchEnginePreset == .google)
		precondition(reloaded.customSearchEngineURL.isEmpty)
	}

	// MARK: - 12. Original Arc Menu Bar Fidelity, Dynamic Updates & Command Routing

	private enum MenuFidelityMockSDK {
		static var nextProfileHandle: ri_handle = 400
		static var nextTabHandle: ri_handle = 800
		static var createdURLs: [String] = []
		static var clearedCookiesOrigins: [String] = []
		static var clearedCacheOrigins: [String] = []
		static var reloads: [(tab: ri_handle, ignoreCache: Bool)] = []
		static var devToolsActions: [(tab: ri_handle, action: ri_devtools_action)] = []
		static var captureModes: [ri_capture_mode] = []
		static var eventCallback: ri_event_callback?
		static var eventContext: UnsafeMutableRawPointer?

		static func reset() {
			nextProfileHandle = 400
			nextTabHandle = 800
			createdURLs = []
			clearedCookiesOrigins = []
			clearedCacheOrigins = []
			reloads = []
			devToolsActions = []
			captureModes = []
			eventCallback = nil
			eventContext = nil
		}

		static func makeAPI() -> ri_api_v2 {
			var api = ri_api_v2()
			api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
			api.set_event_callback = { cb, ctx in
				MenuFidelityMockSDK.eventCallback = cb
				MenuFidelityMockSDK.eventContext = ctx
				return RI_OK
			}
			api.profile_open = { _, outHandle in
				MenuFidelityMockSDK.nextProfileHandle += 1
				outHandle?.pointee = MenuFidelityMockSDK.nextProfileHandle
				return RI_OK
			}
			api.profile_close = { _ in RI_OK }
			api.tab_create = { _, rawURL, outHandle in
				MenuFidelityMockSDK.nextTabHandle += 1
				outHandle?.pointee = MenuFidelityMockSDK.nextTabHandle
				if let rawURL {
					MenuFidelityMockSDK.createdURLs.append(String(cString: rawURL))
				}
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
				MenuFidelityMockSDK.reloads.append((tab, ignoreCache != 0))
				return RI_OK
			}
			api.profile_clear_site_cookies = { _, rawOrigin in
				if let rawOrigin {
					MenuFidelityMockSDK.clearedCookiesOrigins.append(String(cString: rawOrigin))
				}
				return RI_OK
			}
			api.profile_clear_site_cache = { _, rawOrigin in
				if let rawOrigin {
					MenuFidelityMockSDK.clearedCacheOrigins.append(String(cString: rawOrigin))
				}
				return RI_OK
			}
			api.tab_devtools_action = { tab, action in
				MenuFidelityMockSDK.devToolsActions.append((tab, action))
				return RI_OK
			}
			api.tab_capture_page = { _, _, options, _, _ in
				if let mode = options?.pointee.mode {
					MenuFidelityMockSDK.captureModes.append(mode)
				}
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
			withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
		}
	}

	private final class ExtensionsMockMenuDelegate: MainMenuActionDelegate {
		var extensions: [InstalledExtensionItem] = []
		var openedExtensionIDs: [String] = []
		var addExtensionCount = 0
		var manageExtensionsCount = 0
		var shareCount = 0
		var hasShareableURL = true

		func menuHasShareableURL() -> Bool { hasShareableURL }
		func menuShareActivePage() { shareCount += 1 }
		func menuInstalledExtensions() -> [InstalledExtensionItem]? { extensions }
		func menuOpenExtension(_ extensionID: String) { openedExtensionIDs.append(extensionID) }
		func menuOpenAddExtension() { addExtensionCount += 1 }
		func menuOpenManageExtensions() { manageExtensionsCount += 1 }
	}

	static func testOriginalArcMenuBarFidelityDynamicUpdatesAndRouting() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		// 1. Minimal valid 1x1 PNG bytes for extension menu icon verification.
		let tinyPNG = Data([
			0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
			0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
			0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
			0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
			0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
			0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82
		])

		// 2. Full menu structure, hierarchy, absence of unbuilt stubs, dynamic updates, validation, and routing.
		MenuFidelityMockSDK.reset()
		var api = MenuFidelityMockSDK.makeAPI()

		let store = try! WorkspaceStore.inMemory()
		let profile1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let profile2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		var space1 = SpaceRecord(
			profileID: profile1.id,
			name: "Explore",
			iconName: ArcCustomSpaceIcon.planet.rawValue,
			sortOrder: 0
		)
		let space2 = SpaceRecord(
			profileID: profile2.id,
			name: "English",
			iconName: "\u{1F1EC}\u{1F1E7}",
			sortOrder: 1
		)
		let space3 = SpaceRecord(
			profileID: profile1.id,
			name: "Plain",
			iconName: "",
			sortOrder: 2
		)
		let folder = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			section: .pinned,
			kind: .folder,
			title: "Reading",
			isCollapsed: true,
			sortOrder: 0
		)
		let pinnedTab = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			parentFolderID: folder.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example.com/start",
			currentURL: "https://docs.example.com/deep/page",
			sortOrder: 0
		)
		let todayTabA = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Video",
			currentURL: "https://video.example.com/watch?v=1",
			sortOrder: 0
		)
		let todayTabB = SidebarItemRecord(
			profileID: profile1.id,
			spaceID: space1.id,
			section: .today,
			kind: .tab,
			title: "Notes",
			currentURL: "https://notes.example.com/item",
			sortOrder: 1
		)
		space1.activeItemID = todayTabA.id
		try! store.applyImport(
			profiles: [profile1, profile2],
			spaces: [space1, space2, space3],
			items: [folder, pinnedTab, todayTabA, todayTabB],
			setActiveSpaceID: space1.id
		)
		try! store.insertArchiveRow(
			ArchiveRecord(
				profileID: profile1.id,
				spaceID: space1.id,
				url: "https://archived.example.com/old",
				title: "Archived Entry",
				reason: .closed
			)
		)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: profile1.id)!
			MenuFidelityMockSDK.emitProfileReady(p1Handle)

			let menu = coordinator.mainMenuController!
			let topTitles = menu.mainMenu.items.compactMap { $0.submenu?.title }
			precondition(
				topTitles == ["RiArc", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Extensions", "Window", "Help"],
				"top menu bar must match original Arc order with Extensions included: got \(topTitles)"
			)

			// Verify unbuilt cloud/Easel/Boost/multi-window/Cast stubs are absent.
			func allMenuTitles(in root: NSMenu) -> [String] {
				root.items.flatMap { item -> [String] in
					[item.title] + (item.submenu.map(allMenuTitles) ?? [])
				}
			}
			let flatTitles = Set(allMenuTitles(in: menu.mainMenu))
			for forbiddenStub in [
				"New Window", "Blank Window", "New Incognito Window",
				"New Note", "New Easel", "Cast", "View Easels & Notes…", "View Boosts…",
				"Allow JavaScript from Apple Events"
			] {
				precondition(!flatTitles.contains(forbiddenStub), "unbuilt stub '\(forbiddenStub)' must not appear in menu bar")
			}

			// File menu hierarchy, labels, shortcuts, and actions.
			let fileVisibleTitles = menu.fileMenu.items.filter { !$0.isSeparatorItem && !$0.isAlternate }.map(\.title)
			precondition(fileVisibleTitles == [
				"New Tab…",
				"New Little Arc Window",
				"Restore Last Closed Tab",
				"Open Command Bar",
				"New Profile",
				"Close Window",
				"Archive Tab",
				"Share…",
				"Capture…",
				"Capture Full Page",
				"Capture in Portrait Mode",
				"Save Page As…",
				"Print"
			], "File menu titles mismatch: \(fileVisibleTitles)")

			let shareItem = menu.fileMenu.items.first { $0.title == "Share…" }!
			precondition(menu.validateMenuItem(shareItem), "Share… must enable for https active tab")
			let archiveTabItem = menu.fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .closeTab() }!
			precondition(coordinator.validateMenuItem(archiveTabItem) && archiveTabItem.title == "Archive Tab")
			let capturePortraitItem = menu.fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .capturePortrait }!
			precondition(coordinator.validateMenuItem(capturePortraitItem))
			coordinator.performMenuCommand(capturePortraitItem)
			precondition(MenuFidelityMockSDK.captureModes.last == RI_CAPTURE_PORTRAIT)

			// New Profile opens centered Create Profile modal cleanly and creates a standalone profile.
			let newProfileItem = menu.fileMenu.items.first { $0.title == "New Profile" }!
			precondition(menu.validateMenuItem(newProfileItem))
			menu.newProfile(newProfileItem)
			precondition(CreateProfileModalPresenter.isPresented(in: coordinator.window))
			precondition(!menu.validateMenuItem(shareItem), "modal presentation must disable workspace menu items")
			precondition(coordinator.handleEscapeKey())
			precondition(!CreateProfileModalPresenter.isPresented(in: coordinator.window))

			// Edit menu has Find submenu and Paste and Match Style (Shift+Cmd+V).
			let findSubmenu = menu.editMenu.items.first { $0.title == "Find" }!.submenu!
			precondition(findSubmenu.items.map(\.title) == ["Find…", "Find Next", "Find Previous", "Use Selection for Find", "Jump to Selection"])
			let pasteMatchItem = menu.editMenu.items.first { $0.title == "Paste and Match Style" }!
			precondition(pasteMatchItem.keyEquivalentModifierMask == [.command, .shift])

			// View -> Appearance mutates active Space theme.appearance with live checkmarks.
			let autoItem = menu.appearanceMenu.items.first { $0.title == "Automatic" }!
			let lightItem = menu.appearanceMenu.items.first { $0.title == "Light" }!
			let darkItem = menu.appearanceMenu.items.first { $0.title == "Dark" }!
			precondition(menu.validateMenuItem(autoItem) && autoItem.state == .on)
			menu.setSpaceAppearanceDark(darkItem)
			precondition(coordinator.activeSpace?.theme.appearance == "dark")
			precondition(menu.validateMenuItem(darkItem) && darkItem.state == .on)
			precondition(menu.validateMenuItem(autoItem) && autoItem.state == .off)
			menu.setSpaceAppearanceLight(lightItem)
			precondition(coordinator.activeSpace?.theme.appearance == "light")
			menu.setSpaceAppearanceAutomatic(autoItem)
			precondition(coordinator.activeSpace?.theme.appearance == nil)

			// View -> Hide/Show Sidebar & Collapse/Expand Pinned Tabs toggle dynamically.
			let toggleSidebarItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .toggleSidebar }!
			precondition(coordinator.validateMenuItem(toggleSidebarItem) && toggleSidebarItem.title == "Hide Sidebar")
			coordinator.perform(.toggleSidebar)
			precondition(coordinator.validateMenuItem(toggleSidebarItem) && toggleSidebarItem.title == "Show Sidebar")
			coordinator.perform(.toggleSidebar)
			precondition(coordinator.validateMenuItem(toggleSidebarItem) && toggleSidebarItem.title == "Hide Sidebar")

			let collapsePinnedItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .togglePinnedTabsCollapsed }!
			precondition(coordinator.validateMenuItem(collapsePinnedItem) && collapsePinnedItem.title == "Collapse Pinned Tabs")
			coordinator.performMenuCommand(collapsePinnedItem)
			precondition(coordinator.validateMenuItem(collapsePinnedItem) && collapsePinnedItem.title == "Expand Pinned Tabs")

			// View -> Clear Cookies and Refresh & Clear Cache and Refresh invoke SDK clearing + reload.
			let clearCookiesItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .clearCookiesAndRefresh }!
			let clearCacheItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .clearCacheAndRefresh }!
			precondition(coordinator.validateMenuItem(clearCookiesItem))
			precondition(coordinator.validateMenuItem(clearCacheItem))
			coordinator.performMenuCommand(clearCookiesItem)
			precondition(MenuFidelityMockSDK.clearedCookiesOrigins.last == "https://video.example.com")
			precondition(MenuFidelityMockSDK.reloads.last?.ignoreCache == false)
			coordinator.performMenuCommand(clearCacheItem)
			precondition(MenuFidelityMockSDK.clearedCacheOrigins.last == "https://video.example.com")
			precondition(MenuFidelityMockSDK.reloads.last?.ignoreCache == true)

			// View -> Split View items validate disabled outside split, then enable and route inside split.
			let closeSplitItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .closeSplitPane }!
			let separateSplitItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .separateFromSplit }!
			let expandSplitItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .expandCurrentSplit }!
			precondition(!coordinator.validateMenuItem(closeSplitItem))
			precondition(!coordinator.validateMenuItem(separateSplitItem))
			precondition(!coordinator.validateMenuItem(expandSplitItem))

			_ = coordinator.splitItems([todayTabA.id, todayTabB.id])
			coordinator.activateItem(todayTabA.id)
			precondition(coordinator.validateMenuItem(closeSplitItem))
			precondition(coordinator.validateMenuItem(separateSplitItem))
			precondition(coordinator.validateMenuItem(expandSplitItem) && expandSplitItem.title == "Expand Current Split")
			coordinator.performMenuCommand(expandSplitItem)
			precondition(coordinator.state.activeSplitGroup!.ratios[0] > 0.70)
			precondition(coordinator.validateMenuItem(expandSplitItem) && expandSplitItem.title == "Restore Split Sizes")
			coordinator.performMenuCommand(expandSplitItem)
			precondition(abs(coordinator.state.activeSplitGroup!.ratios[0] - 0.5) < 0.02)
			coordinator.performMenuCommand(separateSplitItem)
			precondition(coordinator.state.activeSplitGroup == nil, "Separate Page from Split View must dissolve 2-pane split")

			_ = coordinator.splitItems([todayTabA.id, todayTabB.id])
			coordinator.activateItem(todayTabB.id)
			coordinator.performMenuCommand(closeSplitItem)
			precondition(coordinator.state.activeSplitGroup == nil && !coordinator.snapshot.items.contains { $0.id == todayTabB.id },
			             "Close this Split Pane must close the focused split pane")

			// View -> Developer submenu: View Source, Network Inspector, and Turn on/off Developer Mode (Ctrl+D).
			let devTitles = menu.developerMenu.items.map(\.title)
			precondition(devTitles == [
				"View Source",
				"Developer Tools",
				"Inspect Elements",
				"JavaScript Console",
				"Network Inspector",
				"Turn on Developer Mode for this site"
			], "Developer submenu titles mismatch: \(devTitles)")
			let viewSourceItem = menu.developerMenu.items.first { ($0.representedObject as? BrowserCommand) == .viewSource }!
			precondition(viewSourceItem.keyEquivalent == "u" && viewSourceItem.keyEquivalentModifierMask == [.command, .option])
			precondition(coordinator.validateMenuItem(viewSourceItem))
			coordinator.performMenuCommand(viewSourceItem)
			precondition(MenuFidelityMockSDK.createdURLs.last == "view-source:https://video.example.com/watch?v=1")
			coordinator.activateItem(todayTabA.id)

			let networkItem = menu.developerMenu.items.first { ($0.representedObject as? BrowserCommand) == .showNetworkInspector }!
			precondition(coordinator.validateMenuItem(networkItem))
			coordinator.performMenuCommand(networkItem)
			precondition(MenuFidelityMockSDK.devToolsActions.last?.action == RI_DEVTOOLS_ACTION_SHOW_NETWORK)

			let devModeItem = menu.developerMenu.items.first { ($0.representedObject as? BrowserCommand) == .toggleDeveloperMode }!
			precondition(devModeItem.keyEquivalent == "d" && devModeItem.keyEquivalentModifierMask == .control)
			precondition(coordinator.validateMenuItem(devModeItem) && devModeItem.title == "Turn on Developer Mode for this site")
			coordinator.performMenuCommand(devModeItem)
			precondition(coordinator.validateMenuItem(devModeItem) && devModeItem.title == "Turn off Developer Mode for this site" && devModeItem.state == .on)
			coordinator.performMenuCommand(devModeItem)

			// Spaces menu: dynamic Space icons, Ctrl+1..3, Change Profile submenu, Edit Theme, Rename, Manage Spaces.
			menu.menuNeedsUpdate(menu.spacesMenu)
			let exploreItem = menu.spacesMenu.items.first { $0.title == "Explore" }!
			let englishItem = menu.spacesMenu.items.first { $0.title == "English" }!
			let plainItem = menu.spacesMenu.items.first { $0.title == "Plain" }!
			precondition(exploreItem.image != nil && exploreItem.state == .on && exploreItem.keyEquivalent == "1")
			precondition(englishItem.image != nil && englishItem.state == .off && englishItem.keyEquivalent == "2")
			precondition(plainItem.image == nil && plainItem.keyEquivalent == "3")

			menu.menuNeedsUpdate(menu.changeProfileMenu)
			let defaultProfileItem = menu.changeProfileMenu.items.first { $0.title == "Default" }!
			let workProfileItem = menu.changeProfileMenu.items.first { $0.title == "Work" }!
			precondition(menu.validateMenuItem(defaultProfileItem) && defaultProfileItem.state == .on)
			precondition(menu.validateMenuItem(workProfileItem) && workProfileItem.state == .off)

			let beforeEditThemeToken = coordinator.sidebarView.model.editThemeRequestToken
			menu.editActiveSpaceTheme(nil)
			precondition(coordinator.sidebarView.model.editThemeRequestToken == beforeEditThemeToken + 1)

			let beforeRenameToken = coordinator.sidebarView.model.renameSpaceRequestToken
			menu.renameActiveSpace(nil)
			precondition(coordinator.sidebarView.model.renameSpaceRequestToken == beforeRenameToken + 1)

			menu.manageSpaces(nil)
			precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .spaces)
			coordinator.sidebarView.model.closeLibrary()

			// Tabs menu: dynamic Pin/Unpin, Reset Pinned Tab visibility, Reveal Tab in Sidebar, Reset all tabs in Space.
			coordinator.activateItem(pinnedTab.id)
			menu.menuNeedsUpdate(menu.tabsMenu)
			let pinItem = menu.tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .togglePinActiveTab }!
			let resetPinnedItem = menu.tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .resetPinnedTab }!
			let resetAllItem = menu.tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .resetAllTabsInSpace }!
			let revealItem = menu.tabsMenu.items.first { ($0.representedObject as? BrowserCommand) == .revealTabInSidebar }!
			precondition(coordinator.validateMenuItem(archiveTabItem) && archiveTabItem.title == "Close Tab",
			             "File -> Archive Tab must switch to Close Tab when a Pinned tab is active")
			precondition(coordinator.validateMenuItem(pinItem) && pinItem.title == "Unpin Tab")
			precondition(!resetPinnedItem.isHidden, "Reset Pinned Tab must be visible when a Pinned tab is active")
			precondition(coordinator.validateMenuItem(resetAllItem), "Reset all tabs in this Space must enable when a pinned tab is away from anchor")

			// Reveal Tab in Sidebar uncollapses pinned section, uncollapses parent folder, shows sidebar, and scrolls.
			coordinator.perform(.toggleSidebar) // hide sidebar
			let beforeRevealToken = coordinator.sidebarView.model.revealActiveTabRequestToken
			coordinator.performMenuCommand(revealItem)
			precondition(coordinator.layout.presentation.pinned, "Reveal Tab in Sidebar must reveal hidden sidebar")
			precondition(!coordinator.snapshot.collapsedPinnedSpaceIDs.contains(space1.id),
			             "Reveal Tab in Sidebar must expand collapsed pinned section")
			precondition(coordinator.snapshot.items.first { $0.id == folder.id }?.isCollapsed == false,
			             "Reveal Tab in Sidebar must expand collapsed ancestor folder")
			precondition(coordinator.sidebarView.model.revealActiveTabRequestToken == beforeRevealToken + 1)

			// Reset all tabs in this Space resets away-from-anchor pinned tabs and disables afterward.
			coordinator.performMenuCommand(resetAllItem)
			precondition(coordinator.snapshot.items.first { $0.id == pinnedTab.id }?.isAwayFromAnchor == false)
			precondition(!coordinator.validateMenuItem(resetAllItem))

			// Archive menu: Go Back, Go Forward, View History, View Archive…, Clear Archive, dynamic recent items.
			menu.menuNeedsUpdate(menu.archiveMenu)
			let archiveTopTitles = menu.archiveMenu.items.filter { !$0.isSeparatorItem && !$0.isAlternate }.prefix(5).map(\.title)
			precondition(archiveTopTitles == ["Go Back", "Go Forward", "View History", "View Archive…", "Clear Archive"],
			             "Archive menu top items mismatch: \(archiveTopTitles)")
			let clearArchiveItem = menu.archiveMenu.items.first { $0.title == "Clear Archive" }!
			precondition(menu.validateMenuItem(clearArchiveItem))
			menu.openArchiveView(nil)
			precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .archives)
			coordinator.sidebarView.model.closeLibrary()
			menu.clearArchive(clearArchiveItem)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .clearArchives,
			             "Clear Archive must present confirmation modal before wiping archives")
			precondition(ArcModalPresenter.confirmActiveModal(in: coordinator.window))
			menu.menuNeedsUpdate(menu.archiveMenu)
			precondition(!menu.validateMenuItem(clearArchiveItem))
			precondition(menu.archiveMenu.items.contains { $0.title == "No Recently Archived Tabs" && !$0.isEnabled })

			// Window menu: Stay On Top toggles floating level with checkmark; Open Library, View Downloads, View Media.
			let stayOnTopItem = menu.windowMenu.items.first { $0.title == "Stay On Top" }!
			precondition(menu.validateMenuItem(stayOnTopItem) && stayOnTopItem.state == .off)
			menu.toggleStayOnTop(stayOnTopItem)
			precondition(coordinator.window.level == .floating)
			precondition(menu.validateMenuItem(stayOnTopItem) && stayOnTopItem.state == .on)
			menu.toggleStayOnTop(stayOnTopItem)
			precondition(coordinator.window.level == .normal)

			menu.openMediaView(nil)
			precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .media)
			coordinator.sidebarView.model.closeLibrary()

			// Extensions menu: Add Extension… and Manage Extensions… route to Chrome Web Store and chrome://extensions.
			menu.addExtension(nil)
			precondition(MenuFidelityMockSDK.createdURLs.last == "https://chromewebstore.google.com/")
			menu.manageExtensions(nil)
			precondition(MenuFidelityMockSDK.createdURLs.last == "chrome://extensions")

			// Dynamic Extensions menu via delegate verifies extension rows + click routing + Share routing.
			let extDelegate = ExtensionsMockMenuDelegate()
			extDelegate.extensions = [
				InstalledExtensionItem(id: "ext-1", name: "AdGuard AdBlocker", isEnabled: true, iconPNGData: tinyPNG),
				InstalledExtensionItem(id: "ext-2", name: "Dark Reader", isEnabled: true, iconPNGData: nil)
			]
			let extMenuController = MainMenuController(
				coordinator: coordinator,
				actionDelegate: extDelegate,
				preferences: prefs
			)
			extMenuController.menuNeedsUpdate(extMenuController.extensionsMenu)
			let adguardItem = extMenuController.extensionsMenu.items.first { $0.title == "AdGuard AdBlocker" }!
			let darkReaderItem = extMenuController.extensionsMenu.items.first { $0.title == "Dark Reader" }!
			precondition(adguardItem.image != nil && darkReaderItem.image != nil)
			extMenuController.openDynamicExtension(adguardItem)
			extMenuController.addExtension(nil)
			extMenuController.manageExtensions(nil)
			extMenuController.shareActivePage(nil)
			precondition(extMenuController.extensionsMenu.items.contains { $0.title == "Load Unpacked Extension…" })
			precondition(extDelegate.openedExtensionIDs == ["ext-1"])
			precondition(extDelegate.addExtensionCount == 1)
			precondition(extDelegate.manageExtensionsCount == 1)
			precondition(extDelegate.shareCount == 1)

			// Customizing reloadIgnoringCache turns it from alternate into a visible customized item, and reset restores alternate.
			let forceRefreshItem = menu.viewMenu.items.first { ($0.representedObject as? BrowserCommand) == .reloadIgnoringCache() }!
			precondition(forceRefreshItem.isAlternate)
			prefs.setCustomShortcut(ShortcutBinding(keyEquivalent: "r", modifiers: [.command, .option]), for: "reloadIgnoringCache")
			precondition(!forceRefreshItem.isAlternate &&
			             forceRefreshItem.keyEquivalent == "r" &&
			             forceRefreshItem.keyEquivalentModifierMask == [.command, .option])
			prefs.resetShortcut(for: "reloadIgnoringCache")
			precondition(forceRefreshItem.isAlternate &&
			             forceRefreshItem.keyEquivalent == "r" &&
			             forceRefreshItem.keyEquivalentModifierMask == [.command, .shift])

			// Help menu has Essential Keyboard Shortcuts.
			precondition(menu.helpMenu.items.contains { $0.title == "Essential Keyboard Shortcuts" })
		}
	}

	// MARK: - 13. Software Update Menu, Preferences & Settings Integration

	private enum UpdateMenuMockSDK {
		static let engineName = strdup("chromium")!
		static let engineVersion = strdup("155.0.8059.84")!
	}

	static func testSoftwareUpdateMenuSettingsAndPreferencesIntegration() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// 1. Update preferences default, persist across reload, and reset cleanly.
		precondition(prefs.automaticallyChecksForUpdates == true)
		precondition(prefs.updateChannel == .stable)

		prefs.automaticallyChecksForUpdates = false
		prefs.updateChannel = .beta

		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.automaticallyChecksForUpdates == false)
		precondition(reloaded.updateChannel == .beta)

		reloaded.resetAllPreferences()
		precondition(reloaded.automaticallyChecksForUpdates == true)
		precondition(reloaded.updateChannel == .stable)

		// 2. RiArc > Check for Updates… appears directly after About RiArc and routes to delegate.
		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		var api = makeMinimalSDKAPI()
		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.engine = UnsafePointer(UpdateMenuMockSDK.engineName)
			outInfo.pointee.engine_version = UnsafePointer(UpdateMenuMockSDK.engineVersion)
			return RI_OK
		}

		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs
			)
			defer { coordinator.stop() }

			let mockDelegate = MockMenuActionDelegate(spaces: [space], activeSpaceID: space.id, archives: [])
			let menuController = MainMenuController.install(
				with: coordinator,
				actionDelegate: mockDelegate,
				preferences: prefs
			)
			let appMenu = menuController.mainMenu.items[0].submenu!
			let visibleAppTitles = appMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
			precondition(visibleAppTitles.count >= 2 && visibleAppTitles[0] == "About RiArc" && visibleAppTitles[1] == "Check for Updates…",
			             "Check for Updates… must appear immediately after About RiArc in RiArc menu")
			let checkItem = appMenu.items.first { $0.title == "Check for Updates…" }!
			precondition(menuController.validateMenuItem(checkItem))
			menuController.checkForUpdates(checkItem)
			precondition(mockDelegate.checkForUpdatesCount == 1)

			// 3. AppUpdaterController.shared picks up live Chromium version from ri_sdk_info.
			precondition(AppUpdaterController.shared.versionInfo.chromiumVersion == "155.0.8059.84")
			precondition(AppUpdaterController.shared.versionInfo.displayChromiumVersion == "Chromium 155.0.8059.84")

			// 4. SettingsWindowController renders General pane with Software Update section cleanly.
			let isolatedUpdater = AppUpdaterController(
				preferences: prefs,
				versionInfo: AppVersionInfo(appVersion: "1.0.0", buildVersion: "100", chromiumVersion: "155.0.8059.84")
			)
			let settingsController = SettingsWindowController(preferences: prefs, updater: isolatedUpdater)
			settingsController.selectTab(.general, animated: false)
			settingsController.window?.contentView?.layoutSubtreeIfNeeded()
			precondition(settingsController.viewModel.updater.versionInfo.chromiumVersion == "155.0.8059.84")
		}
	}
}
