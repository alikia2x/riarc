import AppKit

protocol MainMenuActionDelegate: AnyObject {
	func menuOpenSettings(tab: SettingsTab?)
	func menuCopyURLAsMarkdown()
	func menuSelectSpace(_ spaceID: UUID)
	func menuRestoreArchivedTab(_ archiveID: UUID)
	func menuOpenHelp()
	func menuCurrentSpaces() -> [SpaceRecord]
	func menuActiveSpaceID() -> UUID?
	func menuRecentArchives(limit: Int) -> [ArchiveRecord]
	func menuHasActiveURL() -> Bool
}

extension MainMenuActionDelegate {
	func menuOpenSettings(tab: SettingsTab?) {}
	func menuCopyURLAsMarkdown() {}
	func menuSelectSpace(_ spaceID: UUID) {}
	func menuRestoreArchivedTab(_ archiveID: UUID) {}
	func menuOpenHelp() {}
	func menuCurrentSpaces() -> [SpaceRecord] { [] }
	func menuActiveSpaceID() -> UUID? { nil }
	func menuRecentArchives(limit: Int) -> [ArchiveRecord] { [] }
	func menuHasActiveURL() -> Bool { false }
}

final class MainMenuController: NSObject, NSMenuDelegate, NSMenuItemValidation {
	static private(set) var shared: MainMenuController?
	static let maxRecentArchiveItems = 10

	private weak var coordinator: BrowserSessionCoordinator?
	private weak var actionDelegate: MainMenuActionDelegate?
	private let preferences: BrowserPreferences
	private var settingsAdapter: CoordinatorSettingsAdapter?
	private var preferencesObserver: NSObjectProtocol?

	let mainMenu: NSMenu
	private(set) var spacesMenu: NSMenu!
	private(set) var archiveMenu: NSMenu!

	private var spacesDynamicStartMarker: NSMenuItem!
	private var spacesDynamicEndMarker: NSMenuItem!
	private var archiveDynamicStartMarker: NSMenuItem!
	private var archiveDynamicEndMarker: NSMenuItem!
	private struct AlternateShortcutMenuItem {
		let item: NSMenuItem
		let defaultKeyEquivalent: String
		let defaultModifierMask: NSEvent.ModifierFlags
	}

	private var shortcutMenuItemsByID: [String: [NSMenuItem]] = [:]
	private var alternateShortcutMenuItemsByID: [String: [AlternateShortcutMenuItem]] = [:]

	@discardableResult
	static func install(
		with coordinator: BrowserSessionCoordinator,
		actionDelegate: MainMenuActionDelegate? = nil,
		preferences: BrowserPreferences = .shared
	) -> MainMenuController {
		let controller = MainMenuController(
			coordinator: coordinator,
			actionDelegate: actionDelegate,
			preferences: preferences
		)
		shared = controller
		NSApp.mainMenu = controller.mainMenu
		if let windowMenu = controller.mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "Window" }) {
			NSApp.windowsMenu = windowMenu
		}
		if let helpMenu = controller.mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "Help" }) {
			NSApp.helpMenu = helpMenu
		}
		if let appMenu = controller.mainMenu.items.first?.submenu,
		   let servicesMenu = appMenu.items.compactMap(\.submenu).first(where: { $0.title == "Services" }) {
			NSApp.servicesMenu = servicesMenu
		}
		return controller
	}

	static func formatMarkdownLink(
		title: String,
		url: String,
		stripTrackingParameters: Bool = true
	) -> String {
		let cleanedURL = stripTrackingParameters ? URLCleaner.clean(url) : url
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		let baseTitle = trimmedTitle.isEmpty ? cleanedURL : trimmedTitle
		let escapedTitle = baseTitle
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "[", with: "\\[")
			.replacingOccurrences(of: "]", with: "\\]")
		return "[\(escapedTitle)](\(cleanedURL))"
	}

	init(
		coordinator: BrowserSessionCoordinator,
		actionDelegate: MainMenuActionDelegate? = nil,
		preferences: BrowserPreferences = .shared
	) {
		self.coordinator = coordinator
		self.actionDelegate = actionDelegate
		self.preferences = preferences
		self.mainMenu = NSMenu(title: "MainMenu")
		super.init()

		self.settingsAdapter = CoordinatorSettingsAdapter(coordinator: coordinator, menuController: self)
		buildMenus()
		applyShortcutOverrides(from: preferences)
		rebuildDynamicSpacesSection()
		rebuildDynamicArchiveSection()

		preferencesObserver = NotificationCenter.default.addObserver(
			forName: BrowserPreferences.didChangeNotification,
			object: preferences,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			self.applyShortcutOverrides(from: self.preferences)
		}
	}

	deinit {
		if let preferencesObserver {
			NotificationCenter.default.removeObserver(preferencesObserver)
		}
	}

	private func buildMenus() {
		@discardableResult
		func add(
			_ command: BrowserCommand,
			to menu: NSMenu,
			titleOverride: String? = nil,
			keyEquivalentOverride: String? = nil,
			modifierMaskOverride: NSEvent.ModifierFlags? = nil,
			shortcutID: String? = nil
		) -> NSMenuItem {
			let item = menu.addItem(
				withTitle: titleOverride ?? command.title,
				action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
				keyEquivalent: keyEquivalentOverride ?? command.keyEquivalent
			)
			item.target = coordinator
			item.representedObject = command
			item.keyEquivalentModifierMask = modifierMaskOverride ?? command.keyEquivalentModifierMask
			if let shortcutID {
				shortcutMenuItemsByID[shortcutID, default: []].append(item)
			}
			return item
		}

		func addAlternate(
			_ command: BrowserCommand,
			keyEquivalent: String,
			modifierMask: NSEvent.ModifierFlags,
			to menu: NSMenu,
			shortcutID: String? = nil
		) {
			let item = menu.addItem(
				withTitle: command.title,
				action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
				keyEquivalent: keyEquivalent
			)
			item.target = coordinator
			item.representedObject = command
			item.keyEquivalentModifierMask = modifierMask
			item.isAlternate = true
			if let shortcutID {
				alternateShortcutMenuItemsByID[shortcutID, default: []].append(
					AlternateShortcutMenuItem(
						item: item,
						defaultKeyEquivalent: keyEquivalent,
						defaultModifierMask: modifierMask
					)
				)
			}
		}

		// 1. RiArc (Application Menu)
		let appMenuItem = NSMenuItem()
		let appMenu = NSMenu(title: "RiArc")
		appMenu.addItem(
			withTitle: "About RiArc",
			action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
			keyEquivalent: ""
		)
		appMenu.addItem(NSMenuItem.separator())

		let settingsItem = appMenu.addItem(
			withTitle: "Settings…",
			action: #selector(openSettings(_:)),
			keyEquivalent: ","
		)
		settingsItem.target = self
		settingsItem.keyEquivalentModifierMask = .command
		shortcutMenuItemsByID["openSettings", default: []].append(settingsItem)

		appMenu.addItem(NSMenuItem.separator())

		let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
		servicesItem.submenu = NSMenu(title: "Services")
		appMenu.addItem(servicesItem)

		appMenu.addItem(NSMenuItem.separator())

		let hideItem = appMenu.addItem(
			withTitle: "Hide RiArc",
			action: #selector(NSApplication.hide(_:)),
			keyEquivalent: "h"
		)
		hideItem.keyEquivalentModifierMask = .command
		let hideOthersItem = appMenu.addItem(
			withTitle: "Hide Others",
			action: #selector(NSApplication.hideOtherApplications(_:)),
			keyEquivalent: "h"
		)
		hideOthersItem.keyEquivalentModifierMask = [.command, .option]
		appMenu.addItem(
			withTitle: "Show All",
			action: #selector(NSApplication.unhideAllApplications(_:)),
			keyEquivalent: ""
		)
		appMenu.addItem(NSMenuItem.separator())
		add(.quit, to: appMenu)
		appMenuItem.submenu = appMenu
		mainMenu.addItem(appMenuItem)

		// 2. File Menu
		let fileMenuItem = NSMenuItem()
		let fileMenu = NSMenu(title: "File")
		add(.newTab, to: fileMenu, shortcutID: "newTab")
		add(.newSplit, to: fileMenu, shortcutID: "newSplit")
		addAlternate(.newSplit, keyEquivalent: "+", modifierMask: .control, to: fileMenu, shortcutID: "newSplit")
		add(.newFolder, to: fileMenu, shortcutID: "newFolder")
		add(.newSpace, to: fileMenu, shortcutID: "newSpace")
		add(.editLocation, to: fileMenu, shortcutID: "editLocation")
		fileMenu.addItem(NSMenuItem.separator())

		let importItem = NSMenuItem(title: "Import From", action: nil, keyEquivalent: "")
		let importMenu = NSMenu(title: "Import From")
		for source in ImportSource.allCases {
			add(.importWorkspace(source), to: importMenu)
		}
		importItem.submenu = importMenu
		fileMenu.addItem(importItem)

		fileMenu.addItem(NSMenuItem.separator())
		add(.closeTab(), to: fileMenu, shortcutID: "closeTab")
		fileMenu.addItem(NSMenuItem.separator())
		add(.print, to: fileMenu, shortcutID: "print")
		fileMenuItem.submenu = fileMenu
		mainMenu.addItem(fileMenuItem)

		// 3. Edit Menu
		let editMenuItem = NSMenuItem()
		let editMenu = NSMenu(title: "Edit")
		add(.undoWorkspace, to: editMenu)
		add(.redoWorkspace, to: editMenu)
		add(.reopenClosedTab, to: editMenu, shortcutID: "reopenClosedTab")
		editMenu.addItem(NSMenuItem.separator())

		let cutItem = editMenu.addItem(withTitle: "Cut", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
		cutItem.keyEquivalentModifierMask = .command
		let copyItem = editMenu.addItem(withTitle: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
		copyItem.keyEquivalentModifierMask = .command
		add(.copyCleanURL, to: editMenu, titleOverride: "Copy URL", shortcutID: "copyURL")

		let copyMarkdownItem = editMenu.addItem(
			withTitle: "Copy URL as Markdown",
			action: #selector(copyURLAsMarkdown(_:)),
			keyEquivalent: "c"
		)
		copyMarkdownItem.target = self
		copyMarkdownItem.keyEquivalentModifierMask = [.command, .option, .shift]
		shortcutMenuItemsByID["copyURLAsMarkdown", default: []].append(copyMarkdownItem)

		let pasteItem = editMenu.addItem(withTitle: "Paste", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
		pasteItem.keyEquivalentModifierMask = .command
		let pasteMatchItem = editMenu.addItem(
			withTitle: "Paste and Match Style",
			action: NSSelectorFromString("pasteAsPlainText:"),
			keyEquivalent: "V"
		)
		pasteMatchItem.keyEquivalentModifierMask = [.command, .option, .shift]
		editMenu.addItem(withTitle: "Delete", action: NSSelectorFromString("delete:"), keyEquivalent: "")
		let selectAllItem = editMenu.addItem(
			withTitle: "Select All",
			action: NSSelectorFromString("selectAll:"),
			keyEquivalent: "a"
		)
		selectAllItem.keyEquivalentModifierMask = .command
		editMenu.addItem(NSMenuItem.separator())

		add(.find, to: editMenu, shortcutID: "find")
		add(.findNext, to: editMenu, shortcutID: "findNext")
		add(.findPrevious, to: editMenu, shortcutID: "findPrevious")
		editMenu.addItem(NSMenuItem.separator())

		editMenu.addItem(makeSpellingMenuItem())
		editMenu.addItem(makeSubstitutionsMenuItem())
		editMenu.addItem(makeTransformationsMenuItem())
		editMenu.addItem(makeSpeechMenuItem())

		editMenuItem.submenu = editMenu
		mainMenu.addItem(editMenuItem)

		// 4. View Menu
		let viewMenuItem = NSMenuItem()
		let viewMenu = NSMenu(title: "View")
		add(.toggleSidebar, to: viewMenu, shortcutID: "toggleSidebar")
		add(
			.openLibrary,
			to: viewMenu,
			keyEquivalentOverride: "l",
			modifierMaskOverride: [.command, .shift],
			shortcutID: "openLibrary"
		)
		add(.toggleSplitOrientation, to: viewMenu)
		viewMenu.addItem(NSMenuItem.separator())
		add(.back(), to: viewMenu, shortcutID: "back")
		add(.forward(), to: viewMenu, shortcutID: "forward")
		add(.stop(), to: viewMenu)
		add(.reload(), to: viewMenu, shortcutID: "reload")
		add(.reloadIgnoringCache(), to: viewMenu, shortcutID: "reloadIgnoringCache")
		viewMenu.addItem(NSMenuItem.separator())
		add(.zoomIn, to: viewMenu, shortcutID: "zoomIn")
		add(.zoomOut, to: viewMenu, shortcutID: "zoomOut")
		add(.resetZoom, to: viewMenu, shortcutID: "resetZoom")
		viewMenu.addItem(NSMenuItem.separator())
		add(.showDownloads, to: viewMenu, shortcutID: "showDownloads")
		viewMenu.addItem(NSMenuItem.separator())
		add(.toggleDevTools, to: viewMenu, shortcutID: "toggleDevTools")
		add(.toggleConsole, to: viewMenu, shortcutID: "toggleConsole")
		add(.inspectElement, to: viewMenu, shortcutID: "inspectElement")
		let devModeItem = viewMenu.addItem(
			withTitle: "Developer Mode",
			action: #selector(toggleDeveloperMode(_:)),
			keyEquivalent: ""
		)
		devModeItem.target = self
		viewMenu.addItem(NSMenuItem.separator())
		add(.capturePortion, to: viewMenu, shortcutID: "capturePortion")
		let captureFullPageItem = viewMenu.addItem(
			withTitle: "Capture Full Page",
			action: #selector(captureFullPage(_:)),
			keyEquivalent: ""
		)
		captureFullPageItem.target = self
		let fullScreenItem = viewMenu.addItem(
			withTitle: "Enter Full Screen",
			action: #selector(NSWindow.toggleFullScreen(_:)),
			keyEquivalent: "f"
		)
		fullScreenItem.keyEquivalentModifierMask = [.command, .control]
		viewMenuItem.submenu = viewMenu
		mainMenu.addItem(viewMenuItem)

		// 5. Spaces Menu (Dynamic Space List ⌃1..9)
		let spacesMenuItem = NSMenuItem()
		let spaces = NSMenu(title: "Spaces")
		spaces.delegate = self
		add(.newSpace, to: spaces, shortcutID: "newSpace")
		add(.selectPreviousSpace, to: spaces, shortcutID: "selectPreviousSpace")
		add(.selectNextSpace, to: spaces, shortcutID: "selectNextSpace")
		spacesDynamicStartMarker = NSMenuItem.separator()
		spaces.addItem(spacesDynamicStartMarker)
		spacesDynamicEndMarker = NSMenuItem.separator()
		spaces.addItem(spacesDynamicEndMarker)

		let switchSpaceItem = NSMenuItem(title: "Switch Space", action: nil, keyEquivalent: "")
		let switchSpaceMenu = NSMenu(title: "Switch Space")
		for index in 1...9 {
			add(
				.selectSpace(index),
				to: switchSpaceMenu,
				keyEquivalentOverride: "",
				modifierMaskOverride: []
			)
		}
		switchSpaceItem.submenu = switchSpaceMenu
		spaces.addItem(switchSpaceItem)

		let manageProfilesItem = spaces.addItem(
			withTitle: "Manage Profiles…",
			action: #selector(openProfilesSettings(_:)),
			keyEquivalent: ""
		)
		manageProfilesItem.target = self
		self.spacesMenu = spaces
		spacesMenuItem.submenu = spaces
		mainMenu.addItem(spacesMenuItem)

		// 6. Tabs Menu
		let tabsMenuItem = NSMenuItem()
		let tabsMenu = NSMenu(title: "Tabs")
		add(.togglePinActiveTab, to: tabsMenu, shortcutID: "togglePinActiveTab")
		add(.resetPinnedTab, to: tabsMenu)
		add(.clearTodayTabs, to: tabsMenu, shortcutID: "clearTodayTabs")
		tabsMenu.addItem(NSMenuItem.separator())
		add(.toggleMuteTab, to: tabsMenu, shortcutID: "toggleMuteTab")
		add(.sleepTab, to: tabsMenu, shortcutID: "sleepTab")
		tabsMenu.addItem(NSMenuItem.separator())
		add(.selectNextTab, to: tabsMenu, shortcutID: "selectNextTab")
		addAlternate(
			.selectNextTab,
			keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!),
			modifierMask: [.command, .option],
			to: tabsMenu,
			shortcutID: "selectNextTab"
		)
		add(.selectPreviousTab, to: tabsMenu, shortcutID: "selectPreviousTab")
		addAlternate(
			.selectPreviousTab,
			keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!),
			modifierMask: [.command, .option],
			to: tabsMenu,
			shortcutID: "selectPreviousTab"
		)

		let selectTabItem = NSMenuItem(title: "Select Tab", action: nil, keyEquivalent: "")
		let selectTabMenu = NSMenu(title: "Select Tab")
		for index in 1...9 {
			add(.selectTab(index), to: selectTabMenu)
		}
		selectTabItem.submenu = selectTabMenu
		tabsMenu.addItem(selectTabItem)

		tabsMenuItem.submenu = tabsMenu
		mainMenu.addItem(tabsMenuItem)

		// 7. Archive Menu (Recent Archived Items + History)
		let archiveMenuItem = NSMenuItem()
		let archive = NSMenu(title: "Archive")
		archive.delegate = self
		add(.openLibrary, to: archive, titleOverride: "View Archive", keyEquivalentOverride: "", modifierMaskOverride: [])
		add(.showHistory, to: archive, shortcutID: "showHistory")
		archiveDynamicStartMarker = NSMenuItem.separator()
		archive.addItem(archiveDynamicStartMarker)
		archiveDynamicEndMarker = NSMenuItem.separator()
		archive.addItem(archiveDynamicEndMarker)
		let autoArchiveSettingsItem = archive.addItem(
			withTitle: "Auto-Archive Settings…",
			action: #selector(openGeneralSettings(_:)),
			keyEquivalent: ""
		)
		autoArchiveSettingsItem.target = self
		self.archiveMenu = archive
		archiveMenuItem.submenu = archive
		mainMenu.addItem(archiveMenuItem)

		// 8. Window Menu
		let windowMenuItem = NSMenuItem()
		let windowMenu = NSMenu(title: "Window")
		let minItem = windowMenu.addItem(
			withTitle: "Minimize",
			action: #selector(NSWindow.performMiniaturize(_:)),
			keyEquivalent: "m"
		)
		minItem.keyEquivalentModifierMask = .command
		windowMenu.addItem(
			withTitle: "Zoom",
			action: #selector(NSWindow.performZoom(_:)),
			keyEquivalent: ""
		)
		windowMenu.addItem(NSMenuItem.separator())
		windowMenu.addItem(
			withTitle: "Bring All to Front",
			action: #selector(NSApplication.arrangeInFront(_:)),
			keyEquivalent: ""
		)
		windowMenuItem.submenu = windowMenu
		mainMenu.addItem(windowMenuItem)

		// 9. Help Menu
		let helpMenuItem = NSMenuItem()
		let helpMenu = NSMenu(title: "Help")
		let riArcHelpItem = helpMenu.addItem(
			withTitle: "RiArc Help",
			action: #selector(openHelp(_:)),
			keyEquivalent: ""
		)
		riArcHelpItem.target = self
		let shortcutsHelpItem = helpMenu.addItem(
			withTitle: "Keyboard Shortcuts",
			action: #selector(openShortcutsSettings(_:)),
			keyEquivalent: ""
		)
		shortcutsHelpItem.target = self
		helpMenuItem.submenu = helpMenu
		mainMenu.addItem(helpMenuItem)
	}

	private func makeSpellingMenuItem() -> NSMenuItem {
		let item = NSMenuItem(title: "Spelling and Grammar", action: nil, keyEquivalent: "")
		let menu = NSMenu(title: "Spelling and Grammar")
		let showSpelling = menu.addItem(
			withTitle: "Show Spelling and Grammar",
			action: NSSelectorFromString("showGuessPanel:"),
			keyEquivalent: ":"
		)
		showSpelling.keyEquivalentModifierMask = .command
		let checkNow = menu.addItem(
			withTitle: "Check Document Now",
			action: NSSelectorFromString("checkSpelling:"),
			keyEquivalent: ";"
		)
		checkNow.keyEquivalentModifierMask = .command
		menu.addItem(NSMenuItem.separator())
		menu.addItem(
			withTitle: "Check Spelling While Typing",
			action: NSSelectorFromString("toggleContinuousSpellChecking:"),
			keyEquivalent: ""
		)
		menu.addItem(
			withTitle: "Check Grammar With Spelling",
			action: NSSelectorFromString("toggleGrammarChecking:"),
			keyEquivalent: ""
		)
		item.submenu = menu
		return item
	}

	private func makeSubstitutionsMenuItem() -> NSMenuItem {
		let item = NSMenuItem(title: "Substitutions", action: nil, keyEquivalent: "")
		let menu = NSMenu(title: "Substitutions")
		menu.addItem(withTitle: "Show Substitutions", action: NSSelectorFromString("orderFrontSubstitutionsPanel:"), keyEquivalent: "")
		menu.addItem(NSMenuItem.separator())
		menu.addItem(withTitle: "Smart Copy/Paste", action: NSSelectorFromString("toggleSmartInsertDelete:"), keyEquivalent: "")
		menu.addItem(withTitle: "Smart Quotes", action: NSSelectorFromString("toggleAutomaticQuoteSubstitution:"), keyEquivalent: "")
		menu.addItem(withTitle: "Smart Dashes", action: NSSelectorFromString("toggleAutomaticDashSubstitution:"), keyEquivalent: "")
		menu.addItem(withTitle: "Smart Links", action: NSSelectorFromString("toggleAutomaticLinkDetection:"), keyEquivalent: "")
		menu.addItem(withTitle: "Text Replacement", action: NSSelectorFromString("toggleAutomaticTextReplacement:"), keyEquivalent: "")
		item.submenu = menu
		return item
	}

	private func makeTransformationsMenuItem() -> NSMenuItem {
		let item = NSMenuItem(title: "Transformations", action: nil, keyEquivalent: "")
		let menu = NSMenu(title: "Transformations")
		menu.addItem(withTitle: "Make Upper Case", action: NSSelectorFromString("uppercaseWord:"), keyEquivalent: "")
		menu.addItem(withTitle: "Make Lower Case", action: NSSelectorFromString("lowercaseWord:"), keyEquivalent: "")
		menu.addItem(withTitle: "Capitalize", action: NSSelectorFromString("capitalizeWord:"), keyEquivalent: "")
		item.submenu = menu
		return item
	}

	private func makeSpeechMenuItem() -> NSMenuItem {
		let item = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
		let menu = NSMenu(title: "Speech")
		menu.addItem(withTitle: "Start Speaking", action: NSSelectorFromString("startSpeaking:"), keyEquivalent: "")
		menu.addItem(withTitle: "Stop Speaking", action: NSSelectorFromString("stopSpeaking:"), keyEquivalent: "")
		item.submenu = menu
		return item
	}

	// MARK: - Dynamic Menu Sections

	func menuNeedsUpdate(_ menu: NSMenu) {
		if menu === spacesMenu {
			rebuildDynamicSpacesSection()
		} else if menu === archiveMenu {
			rebuildDynamicArchiveSection()
		}
	}

	func rebuildDynamicSpacesSection() {
		guard let spacesMenu,
		      let startIndex = spacesMenu.items.firstIndex(where: { $0 === spacesDynamicStartMarker }),
		      let endIndex = spacesMenu.items.firstIndex(where: { $0 === spacesDynamicEndMarker }),
		      endIndex > startIndex else {
			return
		}
		for index in stride(from: endIndex - 1, through: startIndex + 1, by: -1) {
			spacesMenu.removeItem(at: index)
		}

		let spaces = resolvedSpaces()
		let activeID = resolvedActiveSpaceID()
		var insertIndex = startIndex + 1
		for (offset, space) in spaces.enumerated() {
			let key = offset < 9 ? String(offset + 1) : ""
			let item = NSMenuItem(
				title: space.name,
				action: #selector(selectDynamicSpace(_:)),
				keyEquivalent: key
			)
			item.target = self
			item.representedObject = space.id
			if !key.isEmpty {
				item.keyEquivalentModifierMask = .control
			}
			item.state = (space.id == activeID) ? .on : .off
			spacesMenu.insertItem(item, at: insertIndex)
			insertIndex += 1
		}
	}

	func rebuildDynamicArchiveSection() {
		guard let archiveMenu,
		      let startIndex = archiveMenu.items.firstIndex(where: { $0 === archiveDynamicStartMarker }),
		      let endIndex = archiveMenu.items.firstIndex(where: { $0 === archiveDynamicEndMarker }),
		      endIndex > startIndex else {
			return
		}
		for index in stride(from: endIndex - 1, through: startIndex + 1, by: -1) {
			archiveMenu.removeItem(at: index)
		}

		var insertIndex = startIndex + 1
		let header = NSMenuItem(title: "Recently Archived", action: nil, keyEquivalent: "")
		header.isEnabled = false
		archiveMenu.insertItem(header, at: insertIndex)
		insertIndex += 1

		let archives = resolvedRecentArchives(limit: Self.maxRecentArchiveItems)
		if archives.isEmpty {
			let emptyItem = NSMenuItem(title: "No Recently Archived Tabs", action: nil, keyEquivalent: "")
			emptyItem.isEnabled = false
			archiveMenu.insertItem(emptyItem, at: insertIndex)
			return
		}

		for archive in archives {
			let title = Self.archiveMenuTitle(for: archive)
			let item = NSMenuItem(
				title: title,
				action: #selector(restoreDynamicArchive(_:)),
				keyEquivalent: ""
			)
			item.target = self
			item.representedObject = archive.id
			item.toolTip = archive.url
			archiveMenu.insertItem(item, at: insertIndex)
			insertIndex += 1
		}
	}

	func applyShortcutOverrides(from preferences: BrowserPreferences) {
		for (commandID, items) in shortcutMenuItemsByID {
			guard let binding = preferences.effectiveBinding(forCommandID: commandID) else { continue }
			for item in items {
				item.keyEquivalent = binding.keyEquivalent
				item.keyEquivalentModifierMask = binding.isAssigned ? binding.modifiers : []
			}
		}
		for (commandID, alternates) in alternateShortcutMenuItemsByID {
			let isCustomized = preferences.isCustomized(commandID: commandID)
			for entry in alternates {
				if isCustomized {
					entry.item.keyEquivalent = ""
					entry.item.keyEquivalentModifierMask = []
				} else {
					entry.item.keyEquivalent = entry.defaultKeyEquivalent
					entry.item.keyEquivalentModifierMask = entry.defaultModifierMask
				}
			}
		}
	}

	private static func archiveMenuTitle(for archive: ArchiveRecord) -> String {
		let trimmed = archive.title.trimmingCharacters(in: .whitespacesAndNewlines)
		let base: String
		if !trimmed.isEmpty {
			base = trimmed
		} else if let host = URL(string: archive.url)?.host, !host.isEmpty {
			base = host
		} else {
			base = archive.url
		}
		if base.count > 52 {
			return String(base.prefix(51)) + "…"
		}
		return base
	}

	private func resolvedSpaces() -> [SpaceRecord] {
		if let actionDelegate {
			return actionDelegate.menuCurrentSpaces()
		}
		guard let coordinator else { return [] }
		return coordinator.snapshot.spaces.sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
	}

	private func resolvedActiveSpaceID() -> UUID? {
		if let actionDelegate {
			return actionDelegate.menuActiveSpaceID()
		}
		return coordinator?.snapshot.activeSpaceID ?? coordinator?.activeSpace?.id
	}

	private func resolvedRecentArchives(limit: Int) -> [ArchiveRecord] {
		if let actionDelegate {
			return actionDelegate.menuRecentArchives(limit: limit)
		}
		guard let coordinator else { return [] }
		let activeProfileID = coordinator.activeProfile?.id
		let matching = coordinator.snapshot.archives
			.filter { activeProfileID == nil || $0.profileID == activeProfileID }
			.sorted { $0.archivedAt > $1.archivedAt }
		return Array(matching.prefix(limit))
	}

	private func resolvedActiveURLInfo() -> (title: String, url: String)? {
		guard let item = coordinator?.activeItem,
		      let rawURL = item.effectiveURL,
		      !rawURL.isEmpty else {
			return nil
		}
		return (item.displayTitle, rawURL)
	}

	// MARK: - Actions & Validation

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		switch menuItem.action {
		case #selector(copyURLAsMarkdown(_:)):
			if let actionDelegate {
				return actionDelegate.menuHasActiveURL()
			}
			return resolvedActiveURLInfo() != nil
		case #selector(toggleDeveloperMode(_:)):
			let hasLiveTab = coordinator?.state.activeAttachedHandle != nil
			menuItem.state = (hasLiveTab && coordinator?.state.isDeveloperModeEnabled == true) ? .on : .off
			return hasLiveTab
		case #selector(captureFullPage(_:)):
			return coordinator?.state.activeAttachedHandle != nil && coordinator?.hasPageCaptureAPI == true
		case #selector(selectDynamicSpace(_:)):
			return menuItem.representedObject is UUID
		case #selector(restoreDynamicArchive(_:)):
			return menuItem.representedObject is UUID
		case #selector(openSettings(_:)),
		     #selector(openGeneralSettings(_:)),
		     #selector(openProfilesSettings(_:)),
		     #selector(openShortcutsSettings(_:)),
		     #selector(openHelp(_:)):
			return true
		default:
			return true
		}
	}

	@objc func openSettings(_ sender: Any?) {
		presentSettings(tab: nil)
	}

	@objc func openGeneralSettings(_ sender: Any?) {
		presentSettings(tab: .general)
	}

	@objc func openProfilesSettings(_ sender: Any?) {
		presentSettings(tab: .profiles)
	}

	@objc func openShortcutsSettings(_ sender: Any?) {
		presentSettings(tab: .shortcuts)
	}

	@objc func openHelp(_ sender: Any?) {
		if let actionDelegate {
			actionDelegate.menuOpenHelp()
			return
		}
		presentSettings(tab: .shortcuts)
	}

	@objc func copyURLAsMarkdown(_ sender: Any?) {
		if let actionDelegate {
			actionDelegate.menuCopyURLAsMarkdown()
			return
		}
		coordinator?.copyURLAsMarkdownForActiveTab(
			stripTrackingParameters: preferences.stripTrackingParametersOnCopy
		)
	}

	@objc func toggleDeveloperMode(_ sender: Any?) {
		coordinator?.sidebarToggleDeveloperMode()
	}

	@objc func captureFullPage(_ sender: Any?) {
		coordinator?.sidebarCapturePage(.fullPage, clipRect: nil)
	}

	@objc func selectDynamicSpace(_ sender: NSMenuItem) {
		guard let spaceID = sender.representedObject as? UUID else { return }
		if let actionDelegate {
			actionDelegate.menuSelectSpace(spaceID)
			return
		}
		coordinator?.sidebarSelectSpace(spaceID)
	}

	@objc func restoreDynamicArchive(_ sender: NSMenuItem) {
		guard let archiveID = sender.representedObject as? UUID else { return }
		if let actionDelegate {
			actionDelegate.menuRestoreArchivedTab(archiveID)
			return
		}
		coordinator?.sidebarRestoreArchivedTab(archiveID)
	}

	func presentSettings(tab: SettingsTab?, orderFront: Bool = true) {
		if let actionDelegate {
			actionDelegate.menuOpenSettings(tab: tab)
			return
		}
		let controller = SettingsWindowController.shared
		controller.actionDelegate = settingsAdapter
		if orderFront {
			controller.show(tab: tab)
		} else {
			controller.viewModel.reloadFromDelegate()
			if let tab {
				controller.selectTab(tab, animated: false)
			}
		}
	}
}

private final class CoordinatorSettingsAdapter: SettingsActionDelegate {
	private weak var coordinator: BrowserSessionCoordinator?
	private weak var menuController: MainMenuController?

	init(coordinator: BrowserSessionCoordinator, menuController: MainMenuController) {
		self.coordinator = coordinator
		self.menuController = menuController
	}

	func settingsCurrentProfiles() -> [ProfileRecord] {
		coordinator?.snapshot.profiles ?? []
	}

	func settingsCurrentSpaces() -> [SpaceRecord] {
		coordinator?.snapshot.spaces ?? []
	}

	func settingsAutoArchiveSchedule() -> AutoArchiveSchedule {
		coordinator?.snapshot.autoArchiveSchedule ?? .twelveHours
	}

	func settingsTabSleepSchedule() -> TabSleepSchedule {
		coordinator?.snapshot.tabSleepSchedule ?? .thirtyMinutes
	}

	func settingsSetAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {
		coordinator?.sidebarSetAutoArchiveSchedule(schedule)
	}

	func settingsSetTabSleepSchedule(_ schedule: TabSleepSchedule) {
		coordinator?.sidebarSetTabSleepSchedule(schedule)
	}

	func settingsCreateProfile(name: String) -> ProfileRecord? {
		guard let coordinator else { return nil }
		return try? coordinator.createProfile(name: name)
	}

	func settingsRenameProfile(_ profileID: UUID, name: String) {
		guard let coordinator else { return }
		try? coordinator.renameProfile(profileID, name: name)
	}

	func settingsDeleteProfile(_ profileID: UUID) {
		guard let coordinator else { return }
		try? coordinator.deleteProfile(profileID)
	}

	func settingsOpenInternalURL(_ urlString: String, inProfileID profileID: UUID?) {
		coordinator?.openInternalSettingsURL(urlString, inProfileID: profileID)
	}

	func settingsShortcutsDidChange(_ preferences: BrowserPreferences) {
		menuController?.applyShortcutOverrides(from: preferences)
	}
}
