import AppKit
import Foundation

enum SettingsAndMenuTests {
	static func runAll() {
		testBrowserPreferencesPersistenceAndReset()
		testShortcutSearchCustomizationAndConflicts()
		testSettingsWindowControllerAndDelegateFlow()
		testArcMainMenuStructureDynamicSpacesArchivesAndMarkdown()
		testCreateProfileModalValidationAndWindowPresentation()
		testCoordinatorSettingsPeekQuitSplitAndCreateProfileWiring()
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

		let profileID = UUID()
		let prefs = BrowserPreferences(userDefaults: defaults)

		precondition(prefs.automaticallyCheckUpdates == true)
		precondition(prefs.warnBeforeQuitting == false)
		precondition(prefs.peekOnShiftClick == true)
		precondition(prefs.peekFromPinnedAndFavorites == true)
		precondition(prefs.playSoundEffects == true)
		precondition(prefs.stripTrackingParametersOnCopy == true)
		precondition(prefs.allowWebsitesThemeData == false)

		prefs.automaticallyCheckUpdates = false
		prefs.warnBeforeQuitting = true
		prefs.peekOnShiftClick = false
		prefs.peekFromPinnedAndFavorites = false
		prefs.peekAllowPromoteToSplit = false
		prefs.dismissPeekOnSpaceSwitch = false
		prefs.playSoundEffects = false
		prefs.hapticFeedbackOnReorder = false
		prefs.restorePreviousSession = false
		prefs.allowWindowDraggingFromTopOfWebpages = false
		prefs.showFullURLInToolbar = true
		prefs.stripTrackingParametersOnCopy = false
		prefs.enablePictureInPictureOnTabLeave = false
		prefs.allowWebsitesThemeData = true

		prefs.setSearchEngine(.kagi, for: profileID)
		prefs.setIncludeSearchSuggestions(false, for: profileID)
		prefs.setDownloadDirectoryPath("/tmp/RiArcDownloads", for: profileID)

		// Reload from the same UserDefaults suite and confirm persistence.
		let reloaded = BrowserPreferences(userDefaults: defaults)
		precondition(reloaded.automaticallyCheckUpdates == false)
		precondition(reloaded.warnBeforeQuitting == true)
		precondition(reloaded.peekOnShiftClick == false)
		precondition(reloaded.peekFromPinnedAndFavorites == false)
		precondition(reloaded.peekAllowPromoteToSplit == false)
		precondition(reloaded.dismissPeekOnSpaceSwitch == false)
		precondition(reloaded.playSoundEffects == false)
		precondition(reloaded.hapticFeedbackOnReorder == false)
		precondition(reloaded.restorePreviousSession == false)
		precondition(reloaded.allowWindowDraggingFromTopOfWebpages == false)
		precondition(reloaded.showFullURLInToolbar == true)
		precondition(reloaded.stripTrackingParametersOnCopy == false)
		precondition(reloaded.enablePictureInPictureOnTabLeave == false)
		precondition(reloaded.allowWebsitesThemeData == true)

		let profilePref = reloaded.preferences(for: profileID)
		precondition(profilePref.searchEngine == .kagi)
		precondition(profilePref.includeSearchSuggestions == false)
		precondition(profilePref.downloadDirectoryPath == "/tmp/RiArcDownloads")
		precondition(profilePref.downloadDirectoryDisplayName == "RiArcDownloads")

		// Removing profile preferences reverts that profile to defaults.
		reloaded.removePreferences(for: profileID)
		precondition(reloaded.preferences(for: profileID).searchEngine == .google)
		precondition(reloaded.preferences(for: profileID).includeSearchSuggestions == true)

		// Reset restores all general/links/advanced defaults.
		reloaded.resetAllPreferences()
		precondition(reloaded.automaticallyCheckUpdates == true)
		precondition(reloaded.warnBeforeQuitting == false)
		precondition(reloaded.peekOnShiftClick == true)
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

		// 5 non-deferred Arc tabs with native preference toolbar style.
		precondition(SettingsTab.allCases == [.general, .profiles, .links, .shortcuts, .advanced])
		precondition(controller.window?.toolbarStyle == .preference)
		let toolbarIDs = controller.toolbarDefaultItemIdentifiers(controller.window!.toolbar!)
		precondition(toolbarIDs.count == 5)

		// Switching tabs updates title and selected tab.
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

		// Profile create, rename, and delete (preserving at least 1 profile).
		controller.viewModel.createProfile(name: "Reading")
		precondition(delegate.profiles.count == 3)
		let readingID = controller.viewModel.selectedProfile!.id
		controller.viewModel.renameProfile(readingID, name: "Library")
		precondition(delegate.profiles.first(where: { $0.id == readingID })?.name == "Library")
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 2)
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 1)
		controller.viewModel.deleteSelectedProfile()
		precondition(delegate.profiles.count == 1, "last remaining profile must not be deleted")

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
		var copiedTexts: [String] = []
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
				copyTextToPasteboard: { copiedTexts.append($0) }
			)
			defer { coordinator.stop() }

			// 1. Default wiring (no custom delegate): test live Copy URL as Markdown + menu structure.
			let defaultController = MainMenuController.install(with: coordinator, preferences: prefs)
			let topTitles = defaultController.mainMenu.items.compactMap { $0.submenu?.title }
			precondition(
				topTitles == ["RiArc", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Window", "Help"],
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
			precondition(copiedTexts.last == "[RiArc Docs](https://riarc.app/guide?tab=1)")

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

		let window = NSWindow(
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

		var currentClock = Date(timeIntervalSince1970: 10_000)
		var copiedTexts: [String] = []

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				now: { currentClock },
				copyTextToPasteboard: { copiedTexts.append($0) }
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
			precondition(copiedTexts.last == "[RiArc Docs](https://riarc.app/docs?id=7)")
			prefs.stripTrackingParametersOnCopy = false
			coordinator.perform(.copyURLAsMarkdown)
			precondition(copiedTexts.last == "[RiArc Docs](https://riarc.app/docs?utm_source=test&id=7)")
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

			// 4. Warn-before-quit confirmation window.
			prefs.warnBeforeQuitting = true
			coordinator.perform(.quit)
			precondition(WiringMockState.quitCount == 0, "first Cmd+Q with warnBeforeQuitting must warn without quitting")
			currentClock = currentClock.addingTimeInterval(3.5)
			coordinator.perform(.quit)
			precondition(WiringMockState.quitCount == 0, "expired confirmation window must warn again without quitting")
			currentClock = currentClock.addingTimeInterval(1.0)
			coordinator.perform(.quit)
			precondition(WiringMockState.quitCount == 1, "second Cmd+Q within confirmation window must quit")
			prefs.warnBeforeQuitting = false
			coordinator.perform(.quit)
			precondition(WiringMockState.quitCount == 2, "Cmd+Q without warnBeforeQuitting must quit immediately")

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
}
