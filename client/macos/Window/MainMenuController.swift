import AppKit

struct InstalledExtensionItem: Equatable, Sendable {
	let id: String
	let name: String
	let isEnabled: Bool
	let iconPNGData: Data?

	init(id: String, name: String, isEnabled: Bool = true, iconPNGData: Data? = nil) {
		self.id = id
		self.name = name
		self.isEnabled = isEnabled
		self.iconPNGData = iconPNGData
	}
}

final class InstalledExtensionsLoader {
	static let shared = InstalledExtensionsLoader()

	private let queue = DispatchQueue(label: "com.riarc.browser.extensions-menu", qos: .utility)
	private let lock = NSLock()
	private var cacheByProfileDir: [String: CacheEntry] = [:]
	private var inFlightProfileDirs: Set<String> = []

	private struct CacheEntry {
		let modificationDate: Date?
		let items: [InstalledExtensionItem]
	}

	func cachedItems(forProfileDirectory profileDirectory: URL) -> [InstalledExtensionItem]? {
		let key = profileDirectory.standardizedFileURL.path
		lock.lock()
		defer { lock.unlock() }
		return cacheByProfileDir[key]?.items
	}

	func refreshIfNeeded(
		forProfileDirectory profileDirectory: URL,
		onUpdated: @escaping ([InstalledExtensionItem]) -> Void
	) {
		let key = profileDirectory.standardizedFileURL.path
		lock.lock()
		if inFlightProfileDirs.contains(key) {
			lock.unlock()
			return
		}
		inFlightProfileDirs.insert(key)
		let existing = cacheByProfileDir[key]
		lock.unlock()

		queue.async { [weak self] in
			guard let self else { return }
			let prefsURL = profileDirectory.appendingPathComponent("Preferences", isDirectory: false)
			let currentModDate = (try? FileManager.default.attributesOfItem(atPath: prefsURL.path)[.modificationDate]) as? Date

			if let existing, existing.modificationDate == currentModDate {
				self.lock.lock()
				self.inFlightProfileDirs.remove(key)
				self.lock.unlock()
				return
			}

			let parsed = Self.parseExtensions(fromProfileDirectory: profileDirectory)
			self.lock.lock()
			self.cacheByProfileDir[key] = CacheEntry(modificationDate: currentModDate, items: parsed)
			self.inFlightProfileDirs.remove(key)
			self.lock.unlock()

			DispatchQueue.main.async {
				onUpdated(parsed)
			}
		}
	}

	static func parseExtensions(fromProfileDirectory profileDirectory: URL) -> [InstalledExtensionItem] {
		let prefsURL = profileDirectory.appendingPathComponent("Preferences", isDirectory: false)
		guard let data = try? Data(contentsOf: prefsURL),
		      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let extensionsRoot = root["extensions"] as? [String: Any],
		      let settings = extensionsRoot["settings"] as? [String: Any] else {
			return []
		}

		let extensionsDir = profileDirectory.appendingPathComponent("Extensions", isDirectory: true)
		var items: [InstalledExtensionItem] = []

		for (extID, rawEntry) in settings {
			guard let entry = rawEntry as? [String: Any] else { continue }
			// Exclude Chromium component extensions (location 5 = component, 10 = external component).
			if let location = entry["location"] as? Int, location == 5 || location == 10 {
				continue
			}
			guard let manifest = entry["manifest"] as? [String: Any] else { continue }
			guard let rawName = manifest["name"] as? String else { continue }
			let trimmedRawName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmedRawName.isEmpty else { continue }

			let extRootURL = resolvedExtensionRoot(
				pathValue: entry["path"] as? String,
				extensionsDir: extensionsDir
			)
			let resolvedName = resolveLocalizedManifestName(
				trimmedRawName,
				defaultLocale: manifest["default_locale"] as? String,
				extensionRoot: extRootURL
			)
			guard !resolvedName.isEmpty else { continue }

			let state = (entry["state"] as? Int) ?? 1
			let iconData = loadPreferredExtensionIconData(
				from: manifest["icons"] as? [String: Any],
				extensionRoot: extRootURL
			)
			items.append(
				InstalledExtensionItem(
					id: extID,
					name: resolvedName,
					isEnabled: state == 1,
					iconPNGData: iconData
				)
			)
		}

		items.sort { lhs, rhs in
			lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
		}
		return items
	}

	private static func resolvedExtensionRoot(pathValue: String?, extensionsDir: URL) -> URL? {
		guard let pathValue, !pathValue.isEmpty else { return nil }
		if pathValue.hasPrefix("/") {
			return URL(fileURLWithPath: pathValue, isDirectory: true)
		}
		return extensionsDir.appendingPathComponent(pathValue, isDirectory: true)
	}

	private static func resolveLocalizedManifestName(
		_ rawName: String,
		defaultLocale: String?,
		extensionRoot: URL?
	) -> String {
		guard rawName.hasPrefix("__MSG_"), rawName.hasSuffix("__"), rawName.count > 8 else {
			return rawName
		}
		guard let extensionRoot else { return rawName }
		let start = rawName.index(rawName.startIndex, offsetBy: 6)
		let end = rawName.index(rawName.endIndex, offsetBy: -2)
		let messageKey = String(rawName[start..<end])
		let localesDir = extensionRoot.appendingPathComponent("_locales", isDirectory: true)

		var candidates: [String] = []
		if let defaultLocale, !defaultLocale.isEmpty {
			candidates.append(defaultLocale)
		}
		candidates.append(contentsOf: ["en", "en_US", "en_GB"])

		var seen: Set<String> = []
		for locale in candidates where seen.insert(locale).inserted {
			let messagesURL = localesDir
				.appendingPathComponent(locale, isDirectory: true)
				.appendingPathComponent("messages.json", isDirectory: false)
			guard let data = try? Data(contentsOf: messagesURL),
			      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
				continue
			}
			if let matched = dict[messageKey] as? [String: Any],
			   let msg = matched["message"] as? String,
			   !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				return msg.trimmingCharacters(in: .whitespacesAndNewlines)
			}
			let loweredKey = messageKey.lowercased()
			for (key, value) in dict where key.lowercased() == loweredKey {
				if let matched = value as? [String: Any],
				   let msg = matched["message"] as? String,
				   !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
					return msg.trimmingCharacters(in: .whitespacesAndNewlines)
				}
			}
		}
		return rawName
	}

	private static func loadPreferredExtensionIconData(
		from iconsDict: [String: Any]?,
		extensionRoot: URL?
	) -> Data? {
		guard let iconsDict, let extensionRoot else { return nil }
		let candidates: [(Int, String)] = iconsDict.compactMap { key, value in
			guard let size = Int(key), let relPath = value as? String, !relPath.isEmpty else {
				return nil
			}
			return (size, relPath)
		}
		guard !candidates.isEmpty else { return nil }
		let preferred = candidates
			.filter { $0.0 >= 16 }
			.min(by: { $0.0 < $1.0 })
			?? candidates.max(by: { $0.0 < $1.0 })
		guard let relPath = preferred?.1 else { return nil }
		let trimmed = relPath.hasPrefix("/") ? String(relPath.dropFirst()) : relPath
		let iconURL = extensionRoot.appendingPathComponent(trimmed, isDirectory: false)
		return try? Data(contentsOf: iconURL)
	}
}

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
	func menuHasShareableURL() -> Bool
	func menuShareActivePage()
	func menuInstalledExtensions() -> [InstalledExtensionItem]?
	func menuOpenExtension(_ extensionID: String)
	func menuOpenAddExtension()
	func menuOpenManageExtensions()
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
	func menuHasShareableURL() -> Bool { menuHasActiveURL() }
	func menuShareActivePage() {}
	func menuInstalledExtensions() -> [InstalledExtensionItem]? { nil }
	func menuOpenExtension(_ extensionID: String) {}
	func menuOpenAddExtension() {}
	func menuOpenManageExtensions() {}
}

final class MainMenuController: NSObject, NSMenuDelegate, NSMenuItemValidation {
	static private(set) var shared: MainMenuController?
	static let maxRecentArchiveItems = 10

	private weak var coordinator: BrowserSessionCoordinator?
	private weak var actionDelegate: MainMenuActionDelegate?
	private let preferences: BrowserPreferences
	private let extensionsLoader: InstalledExtensionsLoader
	private var settingsAdapter: CoordinatorSettingsAdapter?
	private var preferencesObserver: NSObjectProtocol?

	let mainMenu: NSMenu
	private(set) var fileMenu: NSMenu!
	private(set) var editMenu: NSMenu!
	private(set) var viewMenu: NSMenu!
	private(set) var appearanceMenu: NSMenu!
	private(set) var developerMenu: NSMenu!
	private(set) var spacesMenu: NSMenu!
	private(set) var changeProfileMenu: NSMenu!
	private(set) var tabsMenu: NSMenu!
	private(set) var archiveMenu: NSMenu!
	private(set) var extensionsMenu: NSMenu!
	private(set) var windowMenu: NSMenu!
	private(set) var helpMenu: NSMenu!

	private var spacesDynamicStartMarker: NSMenuItem!
	private var spacesDynamicEndMarker: NSMenuItem!
	private var archiveDynamicStartMarker: NSMenuItem!
	private var archiveDynamicEndMarker: NSMenuItem!
	private var extensionsDynamicStartMarker: NSMenuItem!
	private var extensionsDynamicEndMarker: NSMenuItem!
	private var resetPinnedTabMenuItem: NSMenuItem!

	private struct PrimaryShortcutMenuItem {
		let item: NSMenuItem
		let displayDefaultKeyEquivalent: String?
		let displayDefaultModifierMask: NSEvent.ModifierFlags?
		let defaultIsAlternate: Bool
	}

	private struct AlternateShortcutMenuItem {
		let item: NSMenuItem
		let defaultKeyEquivalent: String
		let defaultModifierMask: NSEvent.ModifierFlags
	}

	private var shortcutMenuItemsByID: [String: [PrimaryShortcutMenuItem]] = [:]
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
		if let windowMenu = controller.windowMenu {
			NSApp.windowsMenu = windowMenu
		}
		if let helpMenu = controller.helpMenu {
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

	static func spaceMenuIcon(for iconName: String) -> NSImage? {
		let trimmed = iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let custom = ArcCustomSpaceIcon(rawValue: trimmed) {
			return custom.renderTemplateNSImage(pointSize: 14)
		}
		if let symbol = NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) {
			let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			return configured
		}
		let size = NSSize(width: 15, height: 15)
		let image = NSImage(size: size, flipped: false) { rect in
			let attributes: [NSAttributedString.Key: Any] = [
				.font: NSFont.systemFont(ofSize: 12.5)
			]
			let attributed = NSAttributedString(string: trimmed, attributes: attributes)
			let textSize = attributed.size()
			let origin = NSPoint(
				x: (rect.width - textSize.width) * 0.5,
				y: (rect.height - textSize.height) * 0.5
			)
			attributed.draw(at: origin)
			return true
		}
		image.isTemplate = false
		return image
	}

	private static func normalizedExtensionMenuIcon(from data: Data?) -> NSImage? {
		guard let data, let source = NSImage(data: data) else { return nil }
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			NSGraphicsContext.current?.imageInterpolation = .high
			source.draw(in: rect)
			return true
		}
		image.isTemplate = false
		return image
	}

	init(
		coordinator: BrowserSessionCoordinator,
		actionDelegate: MainMenuActionDelegate? = nil,
		preferences: BrowserPreferences = .shared,
		extensionsLoader: InstalledExtensionsLoader = .shared
	) {
		self.coordinator = coordinator
		self.actionDelegate = actionDelegate
		self.preferences = preferences
		self.extensionsLoader = extensionsLoader
		self.mainMenu = NSMenu(title: "MainMenu")
		super.init()

		self.settingsAdapter = CoordinatorSettingsAdapter(coordinator: coordinator, menuController: self)
		buildMenus()
		applyShortcutOverrides(from: preferences)
		rebuildDynamicSpacesSection()
		rebuildDynamicChangeProfileSection()
		rebuildDynamicArchiveSection()
		rebuildDynamicExtensionsSection()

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
			shortcutID: String? = nil,
			displayDefaultKeyEquivalent: String? = nil,
			displayDefaultModifierMask: NSEvent.ModifierFlags? = nil,
			isAlternate: Bool = false
		) -> NSMenuItem {
			let item = menu.addItem(
				withTitle: titleOverride ?? command.title,
				action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
				keyEquivalent: keyEquivalentOverride ?? displayDefaultKeyEquivalent ?? command.keyEquivalent
			)
			item.target = coordinator
			item.representedObject = command
			item.keyEquivalentModifierMask = modifierMaskOverride ?? displayDefaultModifierMask ?? command.keyEquivalentModifierMask
			item.isAlternate = isAlternate
			if let shortcutID {
				shortcutMenuItemsByID[shortcutID, default: []].append(
					PrimaryShortcutMenuItem(
						item: item,
						displayDefaultKeyEquivalent: displayDefaultKeyEquivalent,
						displayDefaultModifierMask: displayDefaultModifierMask,
						defaultIsAlternate: isAlternate
					)
				)
			}
			return item
		}

		func addAlternate(
			_ command: BrowserCommand,
			titleOverride: String? = nil,
			keyEquivalent: String,
			modifierMask: NSEvent.ModifierFlags,
			to menu: NSMenu,
			shortcutID: String? = nil
		) {
			let item = menu.addItem(
				withTitle: titleOverride ?? command.title,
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
		shortcutMenuItemsByID["openSettings", default: []].append(
			PrimaryShortcutMenuItem(
				item: settingsItem,
				displayDefaultKeyEquivalent: nil,
				displayDefaultModifierMask: nil,
				defaultIsAlternate: false
			)
		)

		let importItem = NSMenuItem(title: "Import From", action: nil, keyEquivalent: "")
		let importMenu = NSMenu(title: "Import From")
		for source in ImportSource.allCases {
			add(.importWorkspace(source), to: importMenu)
		}
		importItem.submenu = importMenu
		appMenu.addItem(importItem)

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
		let file = NSMenu(title: "File")
		file.delegate = self
		add(.newTab, to: file, titleOverride: "New Tab…", shortcutID: "newTab")
		add(.reopenClosedTab, to: file, titleOverride: "Restore Last Closed Tab", shortcutID: "reopenClosedTab")
		file.addItem(NSMenuItem.separator())
		add(.editLocation, to: file, titleOverride: "Open Command Bar", shortcutID: "editLocation")
		file.addItem(NSMenuItem.separator())
		let newProfileItem = file.addItem(
			withTitle: "New Profile",
			action: #selector(newProfile(_:)),
			keyEquivalent: ""
		)
		newProfileItem.target = self
		file.addItem(NSMenuItem.separator())
		let closeWindowItem = file.addItem(
			withTitle: "Close Window",
			action: #selector(NSWindow.performClose(_:)),
			keyEquivalent: "W"
		)
		closeWindowItem.keyEquivalentModifierMask = [.command, .shift]
		add(.closeTab(), to: file, titleOverride: "Archive Tab", shortcutID: "closeTab")
		file.addItem(NSMenuItem.separator())
		let shareItem = file.addItem(
			withTitle: "Share…",
			action: #selector(shareActivePage(_:)),
			keyEquivalent: ""
		)
		shareItem.target = self
		add(.capturePortion, to: file, titleOverride: "Capture…", shortcutID: "capturePortion")
		let captureFullPageItem = file.addItem(
			withTitle: "Capture Full Page",
			action: #selector(captureFullPage(_:)),
			keyEquivalent: ""
		)
		captureFullPageItem.target = self
		add(.capturePortrait, to: file, titleOverride: "Capture in Portrait Mode")
		add(.print, to: file, titleOverride: "Print", shortcutID: "print")
		self.fileMenu = file
		fileMenuItem.submenu = file
		mainMenu.addItem(fileMenuItem)

		// 3. Edit Menu
		let editMenuItem = NSMenuItem()
		let edit = NSMenu(title: "Edit")
		add(.undoWorkspace, to: edit, titleOverride: "Undo")
		add(.redoWorkspace, to: edit, titleOverride: "Redo")
		edit.addItem(NSMenuItem.separator())

		let cutItem = edit.addItem(withTitle: "Cut", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
		cutItem.keyEquivalentModifierMask = .command
		let copyItem = edit.addItem(withTitle: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
		copyItem.keyEquivalentModifierMask = .command
		add(.copyCleanURL, to: edit, titleOverride: "Copy URL", shortcutID: "copyURL")

		let copyMarkdownItem = edit.addItem(
			withTitle: "Copy URL as Markdown",
			action: #selector(copyURLAsMarkdown(_:)),
			keyEquivalent: "c"
		)
		copyMarkdownItem.target = self
		copyMarkdownItem.keyEquivalentModifierMask = [.command, .option, .shift]
		shortcutMenuItemsByID["copyURLAsMarkdown", default: []].append(
			PrimaryShortcutMenuItem(
				item: copyMarkdownItem,
				displayDefaultKeyEquivalent: nil,
				displayDefaultModifierMask: nil,
				defaultIsAlternate: false
			)
		)

		let pasteItem = edit.addItem(withTitle: "Paste", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
		pasteItem.keyEquivalentModifierMask = .command
		let pasteMatchItem = edit.addItem(
			withTitle: "Paste and Match Style",
			action: NSSelectorFromString("pasteAsPlainText:"),
			keyEquivalent: "V"
		)
		pasteMatchItem.keyEquivalentModifierMask = [.command, .shift]
		edit.addItem(withTitle: "Delete", action: NSSelectorFromString("delete:"), keyEquivalent: "")
		let selectAllItem = edit.addItem(
			withTitle: "Select All",
			action: NSSelectorFromString("selectAll:"),
			keyEquivalent: "a"
		)
		selectAllItem.keyEquivalentModifierMask = .command
		edit.addItem(NSMenuItem.separator())

		let findMenuItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
		let findMenu = NSMenu(title: "Find")
		add(.find, to: findMenu, titleOverride: "Find…", shortcutID: "find")
		add(.findNext, to: findMenu, titleOverride: "Find Next", shortcutID: "findNext")
		add(.findPrevious, to: findMenu, titleOverride: "Find Previous", shortcutID: "findPrevious")
		findMenuItem.submenu = findMenu
		edit.addItem(findMenuItem)
		edit.addItem(NSMenuItem.separator())

		edit.addItem(makeSpellingMenuItem())
		edit.addItem(makeSubstitutionsMenuItem())
		edit.addItem(makeTransformationsMenuItem())
		edit.addItem(makeSpeechMenuItem())

		self.editMenu = edit
		editMenuItem.submenu = edit
		mainMenu.addItem(editMenuItem)

		// 4. View Menu
		let viewMenuItem = NSMenuItem()
		let view = NSMenu(title: "View")
		view.delegate = self

		let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
		let appearance = NSMenu(title: "Appearance")
		appearance.delegate = self
		let appearanceHeader = NSMenuItem(title: "RiArc will use:", action: nil, keyEquivalent: "")
		appearanceHeader.isEnabled = false
		appearance.addItem(appearanceHeader)
		let autoAppearance = appearance.addItem(
			withTitle: "Automatic",
			action: #selector(setSpaceAppearanceAutomatic(_:)),
			keyEquivalent: ""
		)
		autoAppearance.target = self
		let lightAppearance = appearance.addItem(
			withTitle: "Light",
			action: #selector(setSpaceAppearanceLight(_:)),
			keyEquivalent: ""
		)
		lightAppearance.target = self
		let darkAppearance = appearance.addItem(
			withTitle: "Dark",
			action: #selector(setSpaceAppearanceDark(_:)),
			keyEquivalent: ""
		)
		darkAppearance.target = self
		self.appearanceMenu = appearance
		appearanceItem.submenu = appearance
		view.addItem(appearanceItem)

		view.addItem(NSMenuItem.separator())
		add(.toggleSidebar, to: view, titleOverride: "Hide Sidebar", shortcutID: "toggleSidebar")
		add(.togglePinnedTabsCollapsed, to: view, titleOverride: "Collapse Pinned Tabs")
		view.addItem(NSMenuItem.separator())
		add(.stop(), to: view, titleOverride: "Stop Loading")
		add(.reload(), to: view, titleOverride: "Refresh the Page", shortcutID: "reload")
		add(
			.reloadIgnoringCache(),
			to: view,
			titleOverride: "Force Refresh the Page",
			shortcutID: "reloadIgnoringCache",
			isAlternate: true
		)
		add(.clearCookiesAndRefresh, to: view, titleOverride: "Clear Cookies and Refresh")
		add(.clearCacheAndRefresh, to: view, titleOverride: "Clear Cache and Refresh")
		view.addItem(NSMenuItem.separator())
		add(.newSplit, to: view, titleOverride: "Add Split View", shortcutID: "newSplit")
		addAlternate(
			.newSplit,
			titleOverride: "Add Split View",
			keyEquivalent: "+",
			modifierMask: .control,
			to: view,
			shortcutID: "newSplit"
		)
		add(.closeSplitPane, to: view, titleOverride: "Close this Split Pane", shortcutID: "closeSplitPane")
		add(.separateFromSplit, to: view, titleOverride: "Separate Page from Split View")
		add(.expandCurrentSplit, to: view, titleOverride: "Expand Current Split")
		add(.toggleSplitOrientation, to: view, titleOverride: "Toggle Split Orientation")
		view.addItem(NSMenuItem.separator())
		add(.resetZoom, to: view, titleOverride: "Zoom to Actual Size", shortcutID: "resetZoom")
		add(
			.zoomIn,
			to: view,
			titleOverride: "Zoom In",
			shortcutID: "zoomIn",
			displayDefaultKeyEquivalent: "+",
			displayDefaultModifierMask: .command
		)
		add(.zoomOut, to: view, titleOverride: "Zoom Out", shortcutID: "zoomOut")
		view.addItem(NSMenuItem.separator())

		let developerItem = NSMenuItem(title: "Developer", action: nil, keyEquivalent: "")
		let developer = NSMenu(title: "Developer")
		add(.viewSource, to: developer, titleOverride: "View Source", shortcutID: "viewSource")
		add(.toggleDevTools, to: developer, titleOverride: "Developer Tools", shortcutID: "toggleDevTools")
		add(.inspectElement, to: developer, titleOverride: "Inspect Elements", shortcutID: "inspectElement")
		add(.toggleConsole, to: developer, titleOverride: "JavaScript Console", shortcutID: "toggleConsole")
		add(.showNetworkInspector, to: developer, titleOverride: "Network Inspector")
		add(
			.toggleDeveloperMode,
			to: developer,
			titleOverride: "Turn on Developer Mode for this site",
			shortcutID: "toggleDeveloperMode"
		)
		self.developerMenu = developer
		developerItem.submenu = developer
		view.addItem(developerItem)

		view.addItem(NSMenuItem.separator())
		let fullScreenItem = view.addItem(
			withTitle: "Enter Full Screen",
			action: #selector(NSWindow.toggleFullScreen(_:)),
			keyEquivalent: "f"
		)
		fullScreenItem.keyEquivalentModifierMask = [.command, .control]
		self.viewMenu = view
		viewMenuItem.submenu = view
		mainMenu.addItem(viewMenuItem)

		// 5. Spaces Menu (Dynamic Space List ⌃1..9 + Space Icons + Change Profile)
		let spacesMenuItem = NSMenuItem()
		let spaces = NSMenu(title: "Spaces")
		spaces.delegate = self
		add(.newSpace, to: spaces, titleOverride: "New Space…", shortcutID: "newSpace")
		let editThemeItem = spaces.addItem(
			withTitle: "Edit Theme…",
			action: #selector(editActiveSpaceTheme(_:)),
			keyEquivalent: ""
		)
		editThemeItem.target = self
		let renameSpaceItem = spaces.addItem(
			withTitle: "Rename Space",
			action: #selector(renameActiveSpace(_:)),
			keyEquivalent: ""
		)
		renameSpaceItem.target = self
		let changeProfileItem = NSMenuItem(title: "Change Profile", action: nil, keyEquivalent: "")
		let changeProfile = NSMenu(title: "Change Profile")
		changeProfile.delegate = self
		self.changeProfileMenu = changeProfile
		changeProfileItem.submenu = changeProfile
		spaces.addItem(changeProfileItem)

		spaces.addItem(NSMenuItem.separator())
		add(.selectNextSpace, to: spaces, titleOverride: "Next Space", shortcutID: "selectNextSpace")
		add(.selectPreviousSpace, to: spaces, titleOverride: "Previous Space", shortcutID: "selectPreviousSpace")
		spacesDynamicStartMarker = NSMenuItem.separator()
		spaces.addItem(spacesDynamicStartMarker)
		spacesDynamicEndMarker = NSMenuItem.separator()
		spaces.addItem(spacesDynamicEndMarker)

		let manageSpacesItem = spaces.addItem(
			withTitle: "Manage Spaces…",
			action: #selector(manageSpaces(_:)),
			keyEquivalent: ""
		)
		manageSpacesItem.target = self
		self.spacesMenu = spaces
		spacesMenuItem.submenu = spaces
		mainMenu.addItem(spacesMenuItem)

		// 6. Tabs Menu
		let tabsMenuItem = NSMenuItem()
		let tabs = NSMenu(title: "Tabs")
		tabs.delegate = self
		add(.newTab, to: tabs, titleOverride: "New Tab…", shortcutID: "newTab")
		add(.togglePinActiveTab, to: tabs, titleOverride: "Pin Tab", shortcutID: "togglePinActiveTab")
		add(.newFolder, to: tabs, titleOverride: "New Folder…", shortcutID: "newFolder")
		tabs.addItem(NSMenuItem.separator())
		add(
			.selectNextTab,
			to: tabs,
			titleOverride: "Next Tab",
			shortcutID: "selectNextTab",
			displayDefaultKeyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!),
			displayDefaultModifierMask: [.command, .option]
		)
		addAlternate(
			.selectNextTab,
			titleOverride: "Next Tab",
			keyEquivalent: "\t",
			modifierMask: .control,
			to: tabs,
			shortcutID: "selectNextTab"
		)
		add(
			.selectPreviousTab,
			to: tabs,
			titleOverride: "Previous Tab",
			shortcutID: "selectPreviousTab",
			displayDefaultKeyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!),
			displayDefaultModifierMask: [.command, .option]
		)
		addAlternate(
			.selectPreviousTab,
			titleOverride: "Previous Tab",
			keyEquivalent: "\t",
			modifierMask: [.control, .shift],
			to: tabs,
			shortcutID: "selectPreviousTab"
		)
		add(.revealTabInSidebar, to: tabs, titleOverride: "Reveal Tab in Sidebar")
		tabs.addItem(NSMenuItem.separator())
		add(.toggleMuteTab, to: tabs, titleOverride: "Mute Tab", shortcutID: "toggleMuteTab")
		add(.sleepTab, to: tabs, titleOverride: "Sleep Tab", shortcutID: "sleepTab")
		tabs.addItem(NSMenuItem.separator())
		add(.clearTodayTabs, to: tabs, titleOverride: "Clear Today", shortcutID: "clearTodayTabs")
		resetPinnedTabMenuItem = add(.resetPinnedTab, to: tabs, titleOverride: "Reset Pinned Tab")
		add(.resetAllTabsInSpace, to: tabs, titleOverride: "Reset all tabs in this Space")
		self.tabsMenu = tabs
		tabsMenuItem.submenu = tabs
		mainMenu.addItem(tabsMenuItem)

		// 7. Archive Menu (Navigation + History + Archive + Recent Archived Items)
		let archiveMenuItem = NSMenuItem()
		let archive = NSMenu(title: "Archive")
		archive.delegate = self
		add(.back(), to: archive, titleOverride: "Go Back", shortcutID: "back")
		add(.forward(), to: archive, titleOverride: "Go Forward", shortcutID: "forward")
		archive.addItem(NSMenuItem.separator())
		add(.showHistory, to: archive, titleOverride: "View History", shortcutID: "showHistory")
		let viewArchiveItem = archive.addItem(
			withTitle: "View Archive…",
			action: #selector(openArchiveView(_:)),
			keyEquivalent: ""
		)
		viewArchiveItem.target = self
		let clearArchiveItem = archive.addItem(
			withTitle: "Clear Archive",
			action: #selector(clearArchive(_:)),
			keyEquivalent: ""
		)
		clearArchiveItem.target = self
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

		// 8. Extensions Menu (Dynamic Installed Extensions + Chrome Web Store / Manage)
		let extensionsMenuItem = NSMenuItem()
		let extensions = NSMenu(title: "Extensions")
		extensions.delegate = self
		extensionsDynamicStartMarker = NSMenuItem(title: "", action: nil, keyEquivalent: "")
		extensionsDynamicStartMarker.isHidden = true
		extensions.addItem(extensionsDynamicStartMarker)
		extensionsDynamicEndMarker = NSMenuItem.separator()
		extensions.addItem(extensionsDynamicEndMarker)
		let addExtensionItem = extensions.addItem(
			withTitle: "Add Extension…",
			action: #selector(addExtension(_:)),
			keyEquivalent: ""
		)
		addExtensionItem.target = self
		let manageExtensionsItem = extensions.addItem(
			withTitle: "Manage Extensions…",
			action: #selector(manageExtensions(_:)),
			keyEquivalent: ""
		)
		manageExtensionsItem.target = self
		self.extensionsMenu = extensions
		extensionsMenuItem.submenu = extensions
		mainMenu.addItem(extensionsMenuItem)

		// 9. Window Menu
		let windowMenuItem = NSMenuItem()
		let window = NSMenu(title: "Window")
		window.delegate = self
		let stayOnTopItem = window.addItem(
			withTitle: "Stay On Top",
			action: #selector(toggleStayOnTop(_:)),
			keyEquivalent: ""
		)
		stayOnTopItem.target = self
		let minItem = window.addItem(
			withTitle: "Minimize Window",
			action: #selector(NSWindow.performMiniaturize(_:)),
			keyEquivalent: "m"
		)
		minItem.keyEquivalentModifierMask = .command
		window.addItem(
			withTitle: "Zoom",
			action: #selector(NSWindow.performZoom(_:)),
			keyEquivalent: ""
		)
		window.addItem(NSMenuItem.separator())
		add(
			.openLibrary,
			to: window,
			titleOverride: "Open Library…",
			keyEquivalentOverride: "L",
			modifierMaskOverride: [.command, .shift],
			shortcutID: "openLibrary"
		)
		add(.showDownloads, to: window, titleOverride: "View Downloads…", shortcutID: "showDownloads")
		let viewMediaItem = window.addItem(
			withTitle: "View Media…",
			action: #selector(openMediaView(_:)),
			keyEquivalent: ""
		)
		viewMediaItem.target = self
		window.addItem(NSMenuItem.separator())
		window.addItem(
			withTitle: "Bring All to Front",
			action: #selector(NSApplication.arrangeInFront(_:)),
			keyEquivalent: ""
		)
		self.windowMenu = window
		windowMenuItem.submenu = window
		mainMenu.addItem(windowMenuItem)

		// 10. Help Menu
		let helpMenuItem = NSMenuItem()
		let help = NSMenu(title: "Help")
		let shortcutsHelpItem = help.addItem(
			withTitle: "Essential Keyboard Shortcuts",
			action: #selector(openShortcutsSettings(_:)),
			keyEquivalent: ""
		)
		shortcutsHelpItem.target = self
		let riArcHelpItem = help.addItem(
			withTitle: "RiArc Help",
			action: #selector(openHelp(_:)),
			keyEquivalent: ""
		)
		riArcHelpItem.target = self
		self.helpMenu = help
		helpMenuItem.submenu = help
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
			rebuildDynamicChangeProfileSection()
		} else if menu === changeProfileMenu {
			rebuildDynamicChangeProfileSection()
		} else if menu === tabsMenu {
			updateDynamicTabsVisibility()
		} else if menu === archiveMenu {
			rebuildDynamicArchiveSection()
		} else if menu === extensionsMenu {
			rebuildDynamicExtensionsSection()
		}
	}

	private func updateDynamicTabsVisibility() {
		guard let resetPinnedTabMenuItem else { return }
		let isPinnedOrFavorite = coordinator?.activeItem.map {
			$0.section == .pinned || $0.section == .favorite
		} ?? false
		resetPinnedTabMenuItem.isHidden = !isPinnedOrFavorite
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
			item.image = Self.spaceMenuIcon(for: space.iconName)
			item.state = (space.id == activeID) ? .on : .off
			spacesMenu.insertItem(item, at: insertIndex)
			insertIndex += 1
		}
	}

	func rebuildDynamicChangeProfileSection() {
		guard let changeProfileMenu else { return }
		changeProfileMenu.removeAllItems()
		let profiles = (coordinator?.snapshot.profiles ?? []).sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		let activeSpaceProfileID = coordinator?.activeSpace?.profileID
		for profile in profiles {
			let item = changeProfileMenu.addItem(
				withTitle: profile.name,
				action: #selector(assignActiveSpaceProfile(_:)),
				keyEquivalent: ""
			)
			item.target = self
			item.representedObject = profile.id
			item.state = (profile.id == activeSpaceProfileID) ? .on : .off
		}
		if !profiles.isEmpty {
			changeProfileMenu.addItem(NSMenuItem.separator())
		}
		let newProfileItem = changeProfileMenu.addItem(
			withTitle: "New Profile…",
			action: #selector(newProfileForActiveSpace(_:)),
			keyEquivalent: ""
		)
		newProfileItem.target = self
		let manageProfilesItem = changeProfileMenu.addItem(
			withTitle: "Manage Profiles…",
			action: #selector(openProfilesSettings(_:)),
			keyEquivalent: ""
		)
		manageProfilesItem.target = self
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

	func rebuildDynamicExtensionsSection() {
		guard let extensionsMenu,
		      let startIndex = extensionsMenu.items.firstIndex(where: { $0 === extensionsDynamicStartMarker }),
		      let endIndex = extensionsMenu.items.firstIndex(where: { $0 === extensionsDynamicEndMarker }),
		      endIndex > startIndex else {
			return
		}
		for index in stride(from: endIndex - 1, through: startIndex + 1, by: -1) {
			extensionsMenu.removeItem(at: index)
		}

		let extensions = resolvedInstalledExtensions()
		var insertIndex = startIndex + 1
		if extensions.isEmpty {
			let emptyItem = NSMenuItem(title: "No Extensions Installed", action: nil, keyEquivalent: "")
			emptyItem.isEnabled = false
			extensionsMenu.insertItem(emptyItem, at: insertIndex)
			return
		}

		for ext in extensions {
			let item = NSMenuItem(
				title: ext.name,
				action: #selector(openDynamicExtension(_:)),
				keyEquivalent: ""
			)
			item.target = self
			item.representedObject = ext.id
			item.image = Self.normalizedExtensionMenuIcon(from: ext.iconPNGData)
				?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
			item.state = .off
			extensionsMenu.insertItem(item, at: insertIndex)
			insertIndex += 1
		}
	}

	func applyShortcutOverrides(from preferences: BrowserPreferences) {
		for (commandID, entries) in shortcutMenuItemsByID {
			guard let binding = preferences.effectiveBinding(forCommandID: commandID) else { continue }
			let isCustomized = preferences.isCustomized(commandID: commandID)
			for entry in entries {
				if !isCustomized,
				   let displayKey = entry.displayDefaultKeyEquivalent,
				   let displayModifiers = entry.displayDefaultModifierMask {
					entry.item.keyEquivalent = displayKey
					entry.item.keyEquivalentModifierMask = displayModifiers
				} else {
					entry.item.keyEquivalent = binding.keyEquivalent
					entry.item.keyEquivalentModifierMask = binding.isAssigned ? binding.modifiers : []
				}
				entry.item.isAlternate = entry.defaultIsAlternate && !isCustomized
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

	private func resolvedInstalledExtensions() -> [InstalledExtensionItem] {
		if let actionDelegate, let provided = actionDelegate.menuInstalledExtensions() {
			return provided
		}
		guard let profile = coordinator?.activeProfile ?? coordinator?.snapshot.profiles.first else {
			return []
		}
		let userDataDir = WorkspaceStoragePath.resolveUserDataDirectoryURL()
		let profileDir = userDataDir.appendingPathComponent("Riarc-\(profile.engineKey)", isDirectory: true)
		extensionsLoader.refreshIfNeeded(forProfileDirectory: profileDir) { [weak self] _ in
			self?.rebuildDynamicExtensionsSection()
		}
		return extensionsLoader.cachedItems(forProfileDirectory: profileDir) ?? []
	}

	private func resolvedActiveURLInfo() -> (title: String, url: String)? {
		guard let item = coordinator?.activeItem,
		      let rawURL = item.effectiveURL,
		      !rawURL.isEmpty else {
			return nil
		}
		return (item.displayTitle, rawURL)
	}

	private func resolvedActiveProfileArchivesExist() -> Bool {
		if let actionDelegate {
			return !actionDelegate.menuRecentArchives(limit: 1).isEmpty
		}
		guard let coordinator else { return false }
		let activeProfileID = coordinator.activeProfile?.id
		return coordinator.snapshot.archives.contains { activeProfileID == nil || $0.profileID == activeProfileID }
	}

	private func targetWindowForStayOnTop() -> NSWindow? {
		let candidate = coordinator?.keyWindowProvider() ?? coordinator?.window
		return candidate ?? coordinator?.window
	}

	// MARK: - Actions & Validation

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		if let win = coordinator?.window, ArcModalPresenter.isPresented(in: win) {
			switch menuItem.action {
			case #selector(openSettings(_:)),
			     #selector(openGeneralSettings(_:)),
			     #selector(openProfilesSettings(_:)),
			     #selector(openShortcutsSettings(_:)),
			     #selector(openHelp(_:)):
				return true
			default:
				return false
			}
		}
		switch menuItem.action {
		case #selector(copyURLAsMarkdown(_:)):
			if let actionDelegate {
				return actionDelegate.menuHasActiveURL()
			}
			return resolvedActiveURLInfo() != nil
		case #selector(shareActivePage(_:)):
			if let actionDelegate {
				return actionDelegate.menuHasShareableURL()
			}
			return SidebarSplitShareHelper.shareableURL(for: coordinator?.activeItem?.effectiveURL) != nil
		case #selector(toggleDeveloperMode(_:)):
			let hasLiveTab = coordinator?.state.activeAttachedHandle != nil
			let isEnabled = hasLiveTab && coordinator?.state.isDeveloperModeEnabled == true
			menuItem.title = isEnabled
				? "Turn off Developer Mode for this site"
				: "Turn on Developer Mode for this site"
			menuItem.state = isEnabled ? .on : .off
			return hasLiveTab
		case #selector(captureFullPage(_:)):
			return coordinator?.state.activeAttachedHandle != nil && coordinator?.hasPageCaptureAPI == true
		case #selector(newProfile(_:)):
			return coordinator != nil
		case #selector(newProfileForActiveSpace(_:)):
			return coordinator?.activeSpace != nil
		case #selector(editActiveSpaceTheme(_:)), #selector(renameActiveSpace(_:)):
			return coordinator?.activeSpace != nil
		case #selector(assignActiveSpaceProfile(_:)):
			guard let profileID = menuItem.representedObject as? UUID,
			      let activeSpace = coordinator?.activeSpace else {
				return false
			}
			menuItem.state = (activeSpace.profileID == profileID) ? .on : .off
			return true
		case #selector(setSpaceAppearanceAutomatic(_:)):
			let activeAppearance = coordinator?.activeSpace?.theme.appearance?.lowercased()
			menuItem.state = (activeAppearance == nil || activeAppearance == "auto") ? .on : .off
			return coordinator?.activeSpace != nil
		case #selector(setSpaceAppearanceLight(_:)):
			menuItem.state = (coordinator?.activeSpace?.theme.appearance?.lowercased() == "light") ? .on : .off
			return coordinator?.activeSpace != nil
		case #selector(setSpaceAppearanceDark(_:)):
			menuItem.state = (coordinator?.activeSpace?.theme.appearance?.lowercased() == "dark") ? .on : .off
			return coordinator?.activeSpace != nil
		case #selector(selectDynamicSpace(_:)):
			return menuItem.representedObject is UUID
		case #selector(restoreDynamicArchive(_:)):
			return menuItem.representedObject is UUID
		case #selector(clearArchive(_:)):
			return resolvedActiveProfileArchivesExist()
		case #selector(openArchiveView(_:)), #selector(manageSpaces(_:)), #selector(openMediaView(_:)):
			return coordinator?.state.isActiveProfileReady == true || coordinator?.activeSpace != nil
		case #selector(openDynamicExtension(_:)):
			return menuItem.representedObject is String
		case #selector(addExtension(_:)), #selector(manageExtensions(_:)):
			return actionDelegate != nil || coordinator?.activeSpace != nil
		case #selector(toggleStayOnTop(_:)):
			guard let win = targetWindowForStayOnTop() else {
				menuItem.state = .off
				return false
			}
			menuItem.state = (win.level == .floating) ? .on : .off
			return true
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

	@objc func newProfile(_ sender: Any?) {
		coordinator?.presentCreateProfileModal(assigningToSpaceID: nil)
	}

	@objc func newProfileForActiveSpace(_ sender: Any?) {
		guard let spaceID = coordinator?.activeSpace?.id else { return }
		coordinator?.presentCreateProfileModal(assigningToSpaceID: spaceID)
	}

	@objc func assignActiveSpaceProfile(_ sender: NSMenuItem) {
		guard let profileID = sender.representedObject as? UUID,
		      let spaceID = coordinator?.activeSpace?.id else {
			return
		}
		coordinator?.sidebarReassignSpaceProfile(spaceID, to: profileID)
	}

	@objc func editActiveSpaceTheme(_ sender: Any?) {
		coordinator?.beginEditActiveSpaceTheme()
	}

	@objc func renameActiveSpace(_ sender: Any?) {
		coordinator?.beginRenameActiveSpace()
	}

	@objc func setSpaceAppearanceAutomatic(_ sender: Any?) {
		coordinator?.setActiveSpaceAppearance(nil)
	}

	@objc func setSpaceAppearanceLight(_ sender: Any?) {
		coordinator?.setActiveSpaceAppearance("light")
	}

	@objc func setSpaceAppearanceDark(_ sender: Any?) {
		coordinator?.setActiveSpaceAppearance("dark")
	}

	@objc func shareActivePage(_ sender: Any?) {
		if let actionDelegate {
			actionDelegate.menuShareActivePage()
			return
		}
		coordinator?.shareActiveTab()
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

	@objc func manageSpaces(_ sender: Any?) {
		coordinator?.openLibraryTab(.spaces)
	}

	@objc func openArchiveView(_ sender: Any?) {
		coordinator?.openLibraryTab(.archives)
	}

	@objc func clearArchive(_ sender: Any?) {
		coordinator?.sidebarClearArchives()
		rebuildDynamicArchiveSection()
	}

	@objc func openMediaView(_ sender: Any?) {
		coordinator?.openLibraryTab(.media)
	}

	@objc func openDynamicExtension(_ sender: NSMenuItem) {
		guard let extensionID = sender.representedObject as? String else { return }
		if let actionDelegate {
			actionDelegate.menuOpenExtension(extensionID)
			return
		}
		coordinator?.openExtensionDetailsPage(extensionID: extensionID)
	}

	@objc func addExtension(_ sender: Any?) {
		if let actionDelegate {
			actionDelegate.menuOpenAddExtension()
			return
		}
		coordinator?.openAddExtensionPage()
	}

	@objc func manageExtensions(_ sender: Any?) {
		if let actionDelegate {
			actionDelegate.menuOpenManageExtensions()
			return
		}
		coordinator?.openManageExtensionsPage()
	}

	@objc func toggleStayOnTop(_ sender: Any?) {
		guard let win = targetWindowForStayOnTop() else { return }
		win.level = (win.level == .floating) ? .normal : .floating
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
