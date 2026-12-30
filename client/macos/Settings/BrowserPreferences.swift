import AppKit
import Combine
import Foundation

enum SettingsTab: String, CaseIterable, Identifiable, Equatable {
	case general
	case profiles
	case links
	case shortcuts
	case advanced

	var id: String { rawValue }

	var title: String {
		switch self {
		case .general: return "General"
		case .profiles: return "Profiles"
		case .links: return "Links"
		case .shortcuts: return "Shortcuts"
		case .advanced: return "Advanced"
		}
	}

	var symbolName: String {
		switch self {
		case .general: return "gearshape"
		case .profiles: return "person"
		case .links: return "rectangle.on.rectangle"
		case .shortcuts: return "keyboard"
		case .advanced: return "slider.horizontal.3"
		}
	}

	var toolbarItemIdentifier: NSToolbarItem.Identifier {
		NSToolbarItem.Identifier("org.riarc.settings.tab.\(rawValue)")
	}

	var preferredContentSize: NSSize {
		SettingsWindowController.fixedContentSize
	}
}

enum ChromiumSettingsDestination: String, CaseIterable, Identifiable, Equatable {
	case privacy
	case passwords
	case payments
	case notifications
	case clearBrowsingData
	case searchEngines
	case allSettings

	var id: String { rawValue }

	var title: String {
		switch self {
		case .privacy: return "Privacy and Security"
		case .passwords: return "Passwords"
		case .payments: return "Credit Cards"
		case .notifications: return "Notifications"
		case .clearBrowsingData: return "Clear Browsing Data"
		case .searchEngines: return "Search Settings"
		case .allSettings: return "More Settings…"
		}
	}

	var urlString: String {
		switch self {
		case .privacy: return "chrome://settings/privacy"
		case .passwords: return "chrome://password-manager/passwords"
		case .payments: return "chrome://settings/payments"
		case .notifications: return "chrome://settings/content/notifications"
		case .clearBrowsingData: return "chrome://settings/clearBrowserData"
		case .searchEngines: return "chrome://settings/searchEngines"
		case .allSettings: return "chrome://settings"
		}
	}

	var symbolName: String {
		switch self {
		case .privacy: return "lock.fill"
		case .passwords: return "key.fill"
		case .payments: return "creditcard.fill"
		case .notifications: return "bell.fill"
		case .clearBrowsingData: return "trash.fill"
		case .searchEngines: return "magnifyingglass"
		case .allSettings: return "gearshape.fill"
		}
	}

	var badgeColor: (r: Double, g: Double, b: Double) {
		switch self {
		case .privacy: return (0.16, 0.52, 0.96)
		case .passwords: return (0.20, 0.76, 0.36)
		case .payments: return (0.94, 0.74, 0.14)
		case .notifications: return (0.96, 0.52, 0.16)
		case .clearBrowsingData: return (0.92, 0.24, 0.26)
		case .searchEngines: return (0.36, 0.52, 0.96)
		case .allSettings: return (0.45, 0.48, 0.56)
		}
	}

	static let profileDataLinks: [ChromiumSettingsDestination] = [
		.searchEngines,
		.privacy,
		.passwords,
		.payments,
		.notifications,
		.clearBrowsingData
	]
}

struct ShortcutBinding: Codable, Equatable, Hashable {
	static let trackedModifierMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

	var keyEquivalent: String
	var modifierRawValue: UInt

	static let unassigned = ShortcutBinding(keyEquivalent: "", modifiers: [])

	init(keyEquivalent: String, modifiers: NSEvent.ModifierFlags) {
		self.keyEquivalent = keyEquivalent
		self.modifierRawValue = modifiers.intersection(Self.trackedModifierMask).rawValue
	}

	init?(event: NSEvent) {
		guard event.type == .keyDown else { return nil }
		let modifiers = event.modifierFlags.intersection(Self.trackedModifierMask)
		guard !modifiers.isEmpty else { return nil }

		let key: String
		switch event.keyCode {
		case 36, 76: key = "\r"
		case 48: key = "\t"
		case 49: key = " "
		case 51: key = "\u{08}"
		case 53: return nil
		case 123: key = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
		case 124: key = String(UnicodeScalar(NSRightArrowFunctionKey)!)
		case 125: key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
		case 126: key = String(UnicodeScalar(NSUpArrowFunctionKey)!)
		default:
			if modifiers.contains(.shift),
			   let mapped = Self.shiftedPunctuationKeyEquivalent(forKeyCode: event.keyCode) {
				key = mapped
			} else if let chars = event.charactersIgnoringModifiers,
			          !chars.isEmpty,
			          chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) {
				key = chars.lowercased()
			} else if let ansi = Self.ansiKeyEquivalent(forKeyCode: event.keyCode) {
				key = ansi
			} else {
				return nil
			}
		}

		self.init(keyEquivalent: key, modifiers: modifiers)
	}

	private static func ansiKeyEquivalent(forKeyCode keyCode: UInt16) -> String? {
		if let punctuationOrDigit = shiftedPunctuationKeyEquivalent(forKeyCode: keyCode) {
			return punctuationOrDigit
		}
		switch keyCode {
		case 0: return "a"
		case 1: return "s"
		case 2: return "d"
		case 3: return "f"
		case 4: return "h"
		case 5: return "g"
		case 6: return "z"
		case 7: return "x"
		case 8: return "c"
		case 9: return "v"
		case 11: return "b"
		case 12: return "q"
		case 13: return "w"
		case 14: return "e"
		case 15: return "r"
		case 16: return "y"
		case 17: return "t"
		case 31: return "o"
		case 32: return "u"
		case 34: return "i"
		case 35: return "p"
		case 37: return "l"
		case 38: return "j"
		case 40: return "k"
		case 45: return "n"
		case 46: return "m"
		case 69: return "+"
		case 78: return "-"
		default: return nil
		}
	}

	private static func shiftedPunctuationKeyEquivalent(forKeyCode keyCode: UInt16) -> String? {
		switch keyCode {
		case 18: return "1"
		case 19: return "2"
		case 20: return "3"
		case 21: return "4"
		case 23: return "5"
		case 22: return "6"
		case 26: return "7"
		case 28: return "8"
		case 25: return "9"
		case 29: return "0"
		case 24: return "="
		case 27: return "-"
		case 33: return "["
		case 30: return "]"
		case 42: return "\\"
		case 41: return ";"
		case 39: return "'"
		case 43: return ","
		case 47: return "."
		case 44: return "/"
		case 50: return "`"
		default: return nil
		}
	}

	var modifiers: NSEvent.ModifierFlags {
		NSEvent.ModifierFlags(rawValue: modifierRawValue).intersection(Self.trackedModifierMask)
	}

	var isAssigned: Bool {
		!keyEquivalent.isEmpty
	}

	var displayString: String {
		guard isAssigned else { return "---" }
		return keycapTokens.joined()
	}

	var keycapTokens: [String] {
		guard isAssigned else { return [] }
		var tokens: [String] = []
		let flags = modifiers
		if flags.contains(.control) { tokens.append("\u{2303}") }
		if flags.contains(.option) { tokens.append("\u{2325}") }
		if flags.contains(.shift) { tokens.append("\u{21E7}") }
		if flags.contains(.command) { tokens.append("\u{2318}") }
		let keyGlyph = Self.displayKeyGlyph(for: keyEquivalent)
		if !keyGlyph.isEmpty {
			tokens.append(keyGlyph)
		}
		return tokens
	}

	var searchableTokens: String {
		guard isAssigned else { return "unassigned none" }
		var tokens: [String] = [displayString.lowercased()]
		let flags = modifiers
		if flags.contains(.control) { tokens.append(contentsOf: ["control", "ctrl", "\u{2303}"]) }
		if flags.contains(.option) { tokens.append(contentsOf: ["option", "opt", "alt", "\u{2325}"]) }
		if flags.contains(.shift) { tokens.append(contentsOf: ["shift", "\u{21E7}"]) }
		if flags.contains(.command) { tokens.append(contentsOf: ["command", "cmd", "\u{2318}"]) }
		tokens.append(Self.displayKeyGlyph(for: keyEquivalent).lowercased())
		tokens.append(keyEquivalent.lowercased())
		return tokens.joined(separator: " ")
	}

	static func displayKeyGlyph(for key: String) -> String {
		if key == "\t" { return "\u{21E5}" }
		if key == "\r" || key == "\n" { return "\u{21A9}" }
		if key == " " { return "Space" }
		if key == "\u{08}" || key == "\u{7F}" { return "\u{232B}" }
		if let scalar = key.unicodeScalars.first {
			switch Int(scalar.value) {
			case NSLeftArrowFunctionKey: return "\u{2190}"
			case NSRightArrowFunctionKey: return "\u{2192}"
			case NSUpArrowFunctionKey: return "\u{2191}"
			case NSDownArrowFunctionKey: return "\u{2193}"
			default: break
			}
		}
		return key.uppercased()
	}
}

enum SearchEnginePreset: String, Codable, CaseIterable, Identifiable, Equatable {
	case google
	case duckDuckGo
	case bing
	case brave
	case kagi
	case ecosia
	case perplexity
	case custom

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .google: return "Google"
		case .duckDuckGo: return "DuckDuckGo"
		case .bing: return "Bing"
		case .brave: return "Brave Search"
		case .kagi: return "Kagi"
		case .ecosia: return "Ecosia"
		case .perplexity: return "Perplexity"
		case .custom: return "Custom"
		}
	}

	var urlTemplate: String {
		switch self {
		case .google: return "https://www.google.com/search?q=%s"
		case .duckDuckGo: return "https://duckduckgo.com/?q=%s"
		case .bing: return "https://www.bing.com/search?q=%s"
		case .brave: return "https://search.brave.com/search?q=%s"
		case .kagi: return "https://kagi.com/search?q=%s"
		case .ecosia: return "https://www.ecosia.org/search?q=%s"
		case .perplexity: return "https://www.perplexity.ai/search?q=%s"
		case .custom: return ""
		}
	}
}

enum ShortcutConflictPriority: String, Codable, CaseIterable, Identifiable, Equatable {
	case preferRiArc
	case useBoth
	case preferWebsite

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .preferRiArc: return "Prefer RiArc"
		case .useBoth: return "Use Both"
		case .preferWebsite: return "Prefer Website"
		}
	}

	var explanation: String {
		switch self {
		case .preferRiArc:
			return "Always use RiArc's shortcut instead of the website's shortcut."
		case .useBoth:
			return "Press this shortcut once to use the website's shortcut. Press it twice to use RiArc's shortcut."
		case .preferWebsite:
			return "Always use the website's shortcut while a web page is focused."
		}
	}
}

struct ShortcutCommandDescriptor: Identifiable, Equatable {
	let id: String
	let title: String
	let actionDescription: String
	let defaultBinding: ShortcutBinding
	let isCustomizable: Bool
	let spaceID: UUID?
	let command: BrowserCommand?

	init(
		id: String,
		title: String,
		actionDescription: String = "",
		defaultBinding: ShortcutBinding,
		isCustomizable: Bool = true,
		spaceID: UUID? = nil,
		command: BrowserCommand? = nil
	) {
		self.id = id
		self.title = title
		self.actionDescription = actionDescription
		self.defaultBinding = defaultBinding
		self.isCustomizable = isCustomizable
		self.spaceID = spaceID
		self.command = command
	}
}

final class BrowserPreferences: ObservableObject {
	static let shared = BrowserPreferences()
	static let didChangeNotification = Notification.Name("RiArcBrowserPreferencesDidChange")

	private enum Key {
		static let warnBeforeQuitting = "riarc.pref.general.warnBeforeQuitting"
		static let pinNewExtensionsToToolbar = "riarc.pref.general.pinNewExtensionsToToolbar"
		static let searchEnginePreset = "riarc.pref.general.searchEnginePreset"
		static let customSearchEngineURL = "riarc.pref.general.customSearchEngineURL"
		static let downloadDirectoryPath = "riarc.pref.general.downloadDirectoryPath"
		static let promptForDownload = "riarc.pref.general.promptForDownload"
		static let automaticallyChecksForUpdates = "riarc.pref.updates.automaticallyChecksForUpdates"
		static let updateChannel = "riarc.pref.updates.channel"

		static let peekOnShiftClick = "riarc.pref.links.peekOnShiftClick"
		static let peekFromPinnedAndFavorites = "riarc.pref.links.peekFromPinnedAndFavorites"
		static let peekAllowPromoteToSplit = "riarc.pref.links.peekAllowPromoteToSplit"
		static let dismissPeekOnSpaceSwitch = "riarc.pref.links.dismissPeekOnSpaceSwitch"
		static let externalLinkDefaultDestination = "riarc.pref.links.externalLinkDefaultDestination"
		static let littleArcAutoArchiveSchedule = "riarc.pref.links.littleArcAutoArchiveSchedule"
		static let optionClickOpensLittleArc = "riarc.pref.links.optionClickOpensLittleArc"
		static let airTrafficControlRules = "riarc.pref.links.airTrafficControlRules"

		static let hapticFeedbackOnReorder = "riarc.pref.advanced.hapticFeedbackOnReorder"
		static let showFullURLInToolbar = "riarc.pref.advanced.showFullURLInToolbar"
		static let stripTrackingParametersOnCopy = "riarc.pref.advanced.stripTrackingParametersOnCopy"
		static let restoreWindowsFromPreviousSession = "riarc.pref.advanced.restoreWindowsFromPreviousSession"
		static let autoPiPOnLeaveVideoTab = "riarc.pref.advanced.autoPiPOnLeaveVideoTab"

		static let includeFavoritesInNumberShortcuts = "riarc.pref.shortcuts.includeFavoritesInNumberShortcuts"
		static let ninthShortcutSelectsNinthTab = "riarc.pref.shortcuts.ninthShortcutSelectsNinthTab"
		static let customShortcuts = "riarc.pref.shortcuts.customBindings"
		static let shortcutConflictPriorities = "riarc.pref.shortcuts.conflictPriorities"
		static let selectedLibraryTab = "riarc.pref.library.selectedTab"

		static let profileSearchEnginePresets = "riarc.pref.profiles.searchEnginePresets"
		static let profileCustomSearchEngineURLs = "riarc.pref.profiles.customSearchEngineURLs"
		static let profileAutoArchiveSchedules = "riarc.pref.profiles.autoArchiveSchedules"
		static let profileDownloadDirectories = "riarc.pref.profiles.downloadDirectories"

		static let sidebarWidth = "riarc.pref.window.sidebarWidth"
		static let sidebarPinned = "riarc.pref.window.sidebarPinned"
		static let windowFrameDescriptor = "riarc.pref.window.frameDescriptor"
		static let windowZoomed = "riarc.pref.window.zoomed"
		static let windowStayOnTop = "riarc.pref.window.stayOnTop"
		static let developerModeEnabledOrigins = "riarc.pref.developerMode.enabledOrigins"
	}

	private let defaults: UserDefaults
	private var isHydrating = false

	// MARK: General
	@Published var warnBeforeQuitting: Bool {
		didSet { persistBool(warnBeforeQuitting, forKey: Key.warnBeforeQuitting) }
	}
	@Published var pinNewExtensionsToToolbar: Bool {
		didSet { persistBool(pinNewExtensionsToToolbar, forKey: Key.pinNewExtensionsToToolbar) }
	}
	@Published var searchEnginePreset: SearchEnginePreset {
		didSet { persistString(searchEnginePreset.rawValue, forKey: Key.searchEnginePreset) }
	}
	@Published var customSearchEngineURL: String {
		didSet { persistString(customSearchEngineURL, forKey: Key.customSearchEngineURL) }
	}
	@Published var downloadDirectoryPath: String {
		didSet { persistString(downloadDirectoryPath, forKey: Key.downloadDirectoryPath) }
	}
	@Published var promptForDownload: Bool {
		didSet { persistBool(promptForDownload, forKey: Key.promptForDownload) }
	}
	@Published var automaticallyChecksForUpdates: Bool {
		didSet { persistBool(automaticallyChecksForUpdates, forKey: Key.automaticallyChecksForUpdates) }
	}
	@Published var updateChannel: UpdateChannel {
		didSet { persistString(updateChannel.rawValue, forKey: Key.updateChannel) }
	}

	// MARK: Links / Peek / Air Traffic Control
	@Published var peekOnShiftClick: Bool {
		didSet { persistBool(peekOnShiftClick, forKey: Key.peekOnShiftClick) }
	}
	@Published var peekFromPinnedAndFavorites: Bool {
		didSet { persistBool(peekFromPinnedAndFavorites, forKey: Key.peekFromPinnedAndFavorites) }
	}
	@Published var peekAllowPromoteToSplit: Bool {
		didSet { persistBool(peekAllowPromoteToSplit, forKey: Key.peekAllowPromoteToSplit) }
	}
	@Published var dismissPeekOnSpaceSwitch: Bool {
		didSet { persistBool(dismissPeekOnSpaceSwitch, forKey: Key.dismissPeekOnSpaceSwitch) }
	}
	@Published var externalLinkDefaultDestination: ExternalLinkDefaultDestination {
		didSet { persistString(externalLinkDefaultDestination.rawValue, forKey: Key.externalLinkDefaultDestination) }
	}
	@Published var littleArcAutoArchiveSchedule: AutoArchiveSchedule {
		didSet { persistString(littleArcAutoArchiveSchedule.rawValue, forKey: Key.littleArcAutoArchiveSchedule) }
	}
	@Published var optionClickOpensLittleArc: Bool {
		didSet { persistBool(optionClickOpensLittleArc, forKey: Key.optionClickOpensLittleArc) }
	}
	@Published var airTrafficControlRules: [AirTrafficControlRule] {
		didSet { persistAirTrafficControlRules() }
	}

	// MARK: Advanced
	@Published var hapticFeedbackOnReorder: Bool {
		didSet { persistBool(hapticFeedbackOnReorder, forKey: Key.hapticFeedbackOnReorder) }
	}
	@Published var showFullURLInToolbar: Bool {
		didSet { persistBool(showFullURLInToolbar, forKey: Key.showFullURLInToolbar) }
	}
	@Published var stripTrackingParametersOnCopy: Bool {
		didSet { persistBool(stripTrackingParametersOnCopy, forKey: Key.stripTrackingParametersOnCopy) }
	}
	@Published var restoreWindowsFromPreviousSession: Bool {
		didSet { persistBool(restoreWindowsFromPreviousSession, forKey: Key.restoreWindowsFromPreviousSession) }
	}
	@Published var autoPiPOnLeaveVideoTab: Bool {
		didSet { persistBool(autoPiPOnLeaveVideoTab, forKey: Key.autoPiPOnLeaveVideoTab) }
	}

	// MARK: Shortcuts
	@Published var includeFavoritesInNumberShortcuts: Bool {
		didSet { persistBool(includeFavoritesInNumberShortcuts, forKey: Key.includeFavoritesInNumberShortcuts) }
	}
	@Published var ninthShortcutSelectsNinthTab: Bool {
		didSet { persistBool(ninthShortcutSelectsNinthTab, forKey: Key.ninthShortcutSelectsNinthTab) }
	}
	@Published private(set) var customShortcuts: [String: ShortcutBinding]
	@Published private(set) var shortcutConflictPriorities: [String: ShortcutConflictPriority]

	// MARK: Per-Profile Overrides (falls back to General defaults when unset)
	@Published private(set) var profileSearchEnginePresets: [String: String]
	@Published private(set) var profileCustomSearchEngineURLs: [String: String]
	@Published private(set) var profileAutoArchiveSchedules: [String: String]
	@Published private(set) var profileDownloadDirectories: [String: String]

	// MARK: Library
	@Published var selectedLibraryTabRawValue: String {
		didSet { persistString(selectedLibraryTabRawValue, forKey: Key.selectedLibraryTab) }
	}

	// MARK: Window, Sidebar, and Developer Mode State
	private(set) var sidebarWidth: CGFloat
	private(set) var sidebarPinned: Bool
	private(set) var windowFrameDescriptor: String?
	private(set) var windowZoomed: Bool
	private(set) var windowStayOnTop: Bool
	private(set) var developerModeEnabledOrigins: Set<String>

	static let defaultShortcutDescriptors: [ShortcutCommandDescriptor] = [
		ShortcutCommandDescriptor(
			id: "newSplit",
			title: "Add Split View",
			actionDescription: "Adds a new page to your current Split View.",
			defaultBinding: ShortcutBinding(keyEquivalent: "=", modifiers: [.control, .shift]),
			command: .newSplit
		),
		ShortcutCommandDescriptor(
			id: "closeTab",
			title: "Archive Tab",
			actionDescription: "Closes the current Today tab to your Archive or unloads a Pinned tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "w", modifiers: .command),
			command: .closeTab()
		),
		ShortcutCommandDescriptor(
			id: "back",
			title: "Back",
			actionDescription: "Navigates back to the previous page in the current tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "[", modifiers: .command),
			command: .back()
		),
		ShortcutCommandDescriptor(
			id: "capturePortion",
			title: "Capture Portion of Page",
			actionDescription: "Selects a region of the current page to capture as an image.",
			defaultBinding: ShortcutBinding(keyEquivalent: "2", modifiers: [.command, .shift]),
			command: .capturePortion
		),
		ShortcutCommandDescriptor(
			id: "clearTodayTabs",
			title: "Clear Today Tabs",
			actionDescription: "Archives all Today tabs in the current Space.",
			defaultBinding: ShortcutBinding(keyEquivalent: "k", modifiers: [.command, .shift]),
			command: .clearTodayTabs
		),
		ShortcutCommandDescriptor(
			id: "closeSplitPane",
			title: "Close this Split Pane",
			actionDescription: "Closes the currently focused pane in your Split View.",
			defaultBinding: ShortcutBinding(keyEquivalent: "-", modifiers: [.control, .shift]),
			command: .closeSplitPane
		),
		ShortcutCommandDescriptor(
			id: "copyURL",
			title: "Copy URL",
			actionDescription: "Copies the current tab's URL to the clipboard.",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .shift]),
			command: .copyCleanURL
		),
		ShortcutCommandDescriptor(
			id: "copyURLAsMarkdown",
			title: "Copy URL as Markdown",
			actionDescription: "Copies the current tab's title and URL formatted as a Markdown link.",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .option, .shift]),
			command: .copyURLAsMarkdown
		),
		ShortcutCommandDescriptor(
			id: "find",
			title: "Find in Page",
			actionDescription: "Opens the find bar to search text on the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "f", modifiers: .command),
			command: .find
		),
		ShortcutCommandDescriptor(
			id: "findNext",
			title: "Find Next",
			actionDescription: "Jumps to the next matching result on the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "g", modifiers: .command),
			command: .findNext
		),
		ShortcutCommandDescriptor(
			id: "findPrevious",
			title: "Find Previous",
			actionDescription: "Jumps to the previous matching result on the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "g", modifiers: [.command, .shift]),
			command: .findPrevious
		),
		ShortcutCommandDescriptor(
			id: "reloadIgnoringCache",
			title: "Force Reload Page",
			actionDescription: "Reloads the current page while bypassing the browser cache.",
			defaultBinding: ShortcutBinding(keyEquivalent: "r", modifiers: [.command, .shift]),
			command: .reloadIgnoringCache()
		),
		ShortcutCommandDescriptor(
			id: "forward",
			title: "Forward",
			actionDescription: "Navigates forward to the next page in the current tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "]", modifiers: .command),
			command: .forward()
		),
		ShortcutCommandDescriptor(
			id: "inspectElement",
			title: "Inspect Element",
			actionDescription: "Activates element inspection in Developer Tools for the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .option]),
			command: .inspectElement
		),
		ShortcutCommandDescriptor(
			id: "toggleConsole",
			title: "JavaScript Console",
			actionDescription: "Opens the JavaScript Console in Developer Tools.",
			defaultBinding: ShortcutBinding(keyEquivalent: "j", modifiers: [.command, .option]),
			command: .toggleConsole
		),
		ShortcutCommandDescriptor(
			id: "toggleMuteTab",
			title: "Mute / Unmute Tab",
			actionDescription: "Mutes or unmutes audio playback in the current tab.",
			defaultBinding: .unassigned,
			command: .toggleMuteTab
		),
		ShortcutCommandDescriptor(
			id: "newFolder",
			title: "New Folder",
			actionDescription: "Creates a new Pinned folder in the current Space.",
			defaultBinding: .unassigned,
			command: .newFolder
		),
		ShortcutCommandDescriptor(
			id: "newLittleArc",
			title: "New Little Arc Window",
			actionDescription: "Opens a lightweight Little Arc floating window for quick browsing.",
			defaultBinding: ShortcutBinding(keyEquivalent: "n", modifiers: [.command, .option]),
			command: .newLittleArc
		),
		ShortcutCommandDescriptor(
			id: "newSpace",
			title: "New Space",
			actionDescription: "Creates a new Space in your sidebar.",
			defaultBinding: .unassigned,
			command: .newSpace
		),
		ShortcutCommandDescriptor(
			id: "newTab",
			title: "New Tab",
			actionDescription: "Opens the Command Bar to search or open a new tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "t", modifiers: .command),
			command: .newTab
		),
		ShortcutCommandDescriptor(
			id: "selectNextSpace",
			title: "Next Space",
			actionDescription: "Switches to the next Space in your sidebar.",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSRightArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectNextSpace
		),
		ShortcutCommandDescriptor(
			id: "editLocation",
			title: "Open Location",
			actionDescription: "Focuses the address bar to edit or replace the current URL.",
			defaultBinding: ShortcutBinding(keyEquivalent: "l", modifiers: .command),
			command: .editLocation
		),
		ShortcutCommandDescriptor(
			id: "openSettings",
			title: "Open Settings",
			actionDescription: "Opens the RiArc Settings window.",
			defaultBinding: ShortcutBinding(keyEquivalent: ",", modifiers: .command),
			command: .openSettings
		),
		ShortcutCommandDescriptor(
			id: "togglePinActiveTab",
			title: "Pin / Unpin Tab",
			actionDescription: "Pins the current tab to the Space or moves it back to Today.",
			defaultBinding: ShortcutBinding(keyEquivalent: "d", modifiers: .command),
			command: .togglePinActiveTab
		),
		ShortcutCommandDescriptor(
			id: "selectPreviousSpace",
			title: "Previous Space",
			actionDescription: "Switches to the previous Space in your sidebar.",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectPreviousSpace
		),
		ShortcutCommandDescriptor(
			id: "print",
			title: "Print Page",
			actionDescription: "Opens the print dialog for the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "p", modifiers: .command),
			command: .print
		),
		ShortcutCommandDescriptor(
			id: "reload",
			title: "Reload Page",
			actionDescription: "Reloads the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "r", modifiers: .command),
			command: .reload()
		),
		ShortcutCommandDescriptor(
			id: "reopenClosedTab",
			title: "Reopen Closed Tab",
			actionDescription: "Reopens the most recently archived or unloaded tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "t", modifiers: [.command, .shift]),
			command: .reopenClosedTab
		),
		ShortcutCommandDescriptor(
			id: "copyURLAsQuote",
			title: "Copy URL as Quote",
			actionDescription: "Copies the current tab's URL formatted as a quote.",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .control, .shift]),
			command: .copyURLAsQuote
		),
		ShortcutCommandDescriptor(
			id: "duplicateTab",
			title: "Duplicate Tab",
			actionDescription: "Creates a duplicate of the currently active tab.",
			defaultBinding: .unassigned,
			command: .duplicateTab
		),
		ShortcutCommandDescriptor(
			id: "openPeekOrLittleArc",
			title: "Open Little Arc or Peek in…",
			actionDescription: "Promotes the active Peek or Little Arc window into a tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "o", modifiers: .command),
			command: .openPeekOrLittleArc
		),
		ShortcutCommandDescriptor(
			id: "renameCurrentItem",
			title: "Rename Current Item",
			actionDescription: "Starts renaming the currently active tab or folder.",
			defaultBinding: .unassigned,
			command: .renameCurrentItem
		),
		ShortcutCommandDescriptor(
			id: "resetPinnedTab",
			title: "Reset Pinned Tab",
			actionDescription: "Navigates the active Pinned tab back to its pinned URL.",
			defaultBinding: .unassigned,
			command: .resetPinnedTab
		),
		ShortcutCommandDescriptor(
			id: "savePage",
			title: "Save Page As",
			actionDescription: "Saves the current page to disk.",
			defaultBinding: ShortcutBinding(keyEquivalent: "s", modifiers: [.command, .shift]),
			command: .savePage
		),
		ShortcutCommandDescriptor(
			id: "selectNextTab",
			title: "Select Next Tab",
			actionDescription: "Switches to the next tab in the sidebar.",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectNextTab
		),
		ShortcutCommandDescriptor(
			id: "selectPreviousTab",
			title: "Select Previous Tab",
			actionDescription: "Switches to the previous tab in the sidebar.",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectPreviousTab
		),
		ShortcutCommandDescriptor(
			id: "tabSwitcherForward",
			title: "Tab Switcher (Forward)",
			actionDescription: "Cycles forward through recently visited tabs.",
			defaultBinding: ShortcutBinding(keyEquivalent: "\t", modifiers: .control),
			command: .tabSwitcherForward
		),
		ShortcutCommandDescriptor(
			id: "tabSwitcherBackward",
			title: "Tab Switcher (Backward)",
			actionDescription: "Cycles backward through recently visited tabs.",
			defaultBinding: ShortcutBinding(keyEquivalent: "\t", modifiers: [.control, .shift]),
			command: .tabSwitcherBackward
		),
		ShortcutCommandDescriptor(
			id: "sleepTab",
			title: "Sleep Tab",
			actionDescription: "Puts the current tab to sleep to free memory while keeping it in your sidebar.",
			defaultBinding: .unassigned,
			command: .sleepTab
		),
		ShortcutCommandDescriptor(
			id: "toggleDeveloperMode",
			title: "Toggle Developer Mode",
			actionDescription: "Shows or hides the Developer Mode toolbar for the current site.",
			defaultBinding: ShortcutBinding(keyEquivalent: "d", modifiers: .control),
			command: .toggleDeveloperMode
		),
		ShortcutCommandDescriptor(
			id: "toggleDevTools",
			title: "Toggle Developer Tools",
			actionDescription: "Shows or hides Developer Tools for the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "i", modifiers: [.command, .option]),
			command: .toggleDevTools
		),
		ShortcutCommandDescriptor(
			id: "toggleSidebar",
			title: "Toggle Sidebar",
			actionDescription: "Shows or hides the RiArc sidebar.",
			defaultBinding: ShortcutBinding(keyEquivalent: "s", modifiers: .command),
			command: .toggleSidebar
		),
		ShortcutCommandDescriptor(
			id: "showDownloads",
			title: "View Downloads",
			actionDescription: "Opens the Downloads panel in the Library.",
			defaultBinding: ShortcutBinding(keyEquivalent: "j", modifiers: [.command, .shift]),
			command: .showDownloads
		),
		ShortcutCommandDescriptor(
			id: "showHistory",
			title: "View History",
			actionDescription: "Opens your browsing History panel in the Library.",
			defaultBinding: ShortcutBinding(keyEquivalent: "y", modifiers: .command),
			command: .showHistory
		),
		ShortcutCommandDescriptor(
			id: "openLibrary",
			title: "View Library",
			actionDescription: "Opens the Library panel for Downloads, History, Media, and Archive.",
			defaultBinding: ShortcutBinding(keyEquivalent: "l", modifiers: [.command, .shift]),
			command: .openLibrary
		),
		ShortcutCommandDescriptor(
			id: "viewSource",
			title: "View Source",
			actionDescription: "Opens the HTML source of the current page in a new tab.",
			defaultBinding: ShortcutBinding(keyEquivalent: "u", modifiers: [.command, .option]),
			command: .viewSource
		),
		ShortcutCommandDescriptor(
			id: "zoomIn",
			title: "Zoom In",
			actionDescription: "Increases the zoom level of the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "=", modifiers: .command),
			command: .zoomIn
		),
		ShortcutCommandDescriptor(
			id: "zoomOut",
			title: "Zoom Out",
			actionDescription: "Decreases the zoom level of the current page.",
			defaultBinding: ShortcutBinding(keyEquivalent: "-", modifiers: .command),
			command: .zoomOut
		),
		ShortcutCommandDescriptor(
			id: "resetZoom",
			title: "Zoom to Actual Size",
			actionDescription: "Resets the current page's zoom level back to 100%.",
			defaultBinding: ShortcutBinding(keyEquivalent: "0", modifiers: .command),
			command: .resetZoom
		)
	]

	init(userDefaults: UserDefaults = .standard) {
		self.defaults = userDefaults
		self.isHydrating = true

		self.warnBeforeQuitting = Self.readBool(userDefaults, key: Key.warnBeforeQuitting, defaultValue: false)
		self.pinNewExtensionsToToolbar = Self.readBool(userDefaults, key: Key.pinNewExtensionsToToolbar, defaultValue: true)
		if let rawPreset = userDefaults.string(forKey: Key.searchEnginePreset),
		   let preset = SearchEnginePreset(rawValue: rawPreset) {
			self.searchEnginePreset = preset
		} else {
			self.searchEnginePreset = .google
		}
		self.customSearchEngineURL = userDefaults.string(forKey: Key.customSearchEngineURL) ?? ""
		self.downloadDirectoryPath = userDefaults.string(forKey: Key.downloadDirectoryPath) ?? ""
		self.promptForDownload = Self.readBool(userDefaults, key: Key.promptForDownload, defaultValue: false)
		self.automaticallyChecksForUpdates = Self.readBool(userDefaults, key: Key.automaticallyChecksForUpdates, defaultValue: true)
		if let rawChannel = userDefaults.string(forKey: Key.updateChannel),
		   let channel = UpdateChannel(rawValue: rawChannel) {
			self.updateChannel = channel
		} else {
			self.updateChannel = .stable
		}

		self.peekOnShiftClick = Self.readBool(userDefaults, key: Key.peekOnShiftClick, defaultValue: true)
		self.peekFromPinnedAndFavorites = Self.readBool(userDefaults, key: Key.peekFromPinnedAndFavorites, defaultValue: true)
		self.peekAllowPromoteToSplit = Self.readBool(userDefaults, key: Key.peekAllowPromoteToSplit, defaultValue: true)
		self.dismissPeekOnSpaceSwitch = Self.readBool(userDefaults, key: Key.dismissPeekOnSpaceSwitch, defaultValue: true)
		if let rawDestination = userDefaults.string(forKey: Key.externalLinkDefaultDestination),
		   let destination = ExternalLinkDefaultDestination(rawValue: rawDestination) {
			self.externalLinkDefaultDestination = destination
		} else {
			self.externalLinkDefaultDestination = .activeSpace
		}
		if let rawLittleArcArchive = userDefaults.string(forKey: Key.littleArcAutoArchiveSchedule),
		   let schedule = AutoArchiveSchedule(rawValue: rawLittleArcArchive) {
			self.littleArcAutoArchiveSchedule = schedule
		} else {
			self.littleArcAutoArchiveSchedule = .twelveHours
		}
		self.optionClickOpensLittleArc = Self.readBool(userDefaults, key: Key.optionClickOpensLittleArc, defaultValue: false)
		if let data = userDefaults.data(forKey: Key.airTrafficControlRules),
		   let decoded = try? JSONDecoder().decode([AirTrafficControlRule].self, from: data) {
			self.airTrafficControlRules = decoded
		} else {
			self.airTrafficControlRules = []
		}

		self.hapticFeedbackOnReorder = Self.readBool(userDefaults, key: Key.hapticFeedbackOnReorder, defaultValue: true)
		self.showFullURLInToolbar = Self.readBool(userDefaults, key: Key.showFullURLInToolbar, defaultValue: false)
		self.stripTrackingParametersOnCopy = Self.readBool(userDefaults, key: Key.stripTrackingParametersOnCopy, defaultValue: true)
		self.restoreWindowsFromPreviousSession = Self.readBool(userDefaults, key: Key.restoreWindowsFromPreviousSession, defaultValue: true)
		self.autoPiPOnLeaveVideoTab = Self.readBool(userDefaults, key: Key.autoPiPOnLeaveVideoTab, defaultValue: true)

		self.includeFavoritesInNumberShortcuts = Self.readBool(userDefaults, key: Key.includeFavoritesInNumberShortcuts, defaultValue: false)
		self.ninthShortcutSelectsNinthTab = Self.readBool(userDefaults, key: Key.ninthShortcutSelectsNinthTab, defaultValue: false)
		if let data = userDefaults.data(forKey: Key.customShortcuts),
		   let decoded = try? JSONDecoder().decode([String: ShortcutBinding].self, from: data) {
			self.customShortcuts = decoded
		} else {
			self.customShortcuts = [:]
		}
		if let data = userDefaults.data(forKey: Key.shortcutConflictPriorities),
		   let decoded = try? JSONDecoder().decode([String: ShortcutConflictPriority].self, from: data) {
			self.shortcutConflictPriorities = decoded
		} else {
			self.shortcutConflictPriorities = [:]
		}
		self.profileSearchEnginePresets = (userDefaults.dictionary(forKey: Key.profileSearchEnginePresets) as? [String: String]) ?? [:]
		self.profileCustomSearchEngineURLs = (userDefaults.dictionary(forKey: Key.profileCustomSearchEngineURLs) as? [String: String]) ?? [:]
		self.profileAutoArchiveSchedules = (userDefaults.dictionary(forKey: Key.profileAutoArchiveSchedules) as? [String: String]) ?? [:]
		self.profileDownloadDirectories = (userDefaults.dictionary(forKey: Key.profileDownloadDirectories) as? [String: String]) ?? [:]
		self.selectedLibraryTabRawValue = userDefaults.string(forKey: Key.selectedLibraryTab) ?? "downloads"

		if let storedWidth = userDefaults.object(forKey: Key.sidebarWidth) as? NSNumber {
			self.sidebarWidth = Self.clampedSidebarWidth(CGFloat(storedWidth.doubleValue))
		} else {
			self.sidebarWidth = SidebarPresentation.defaultWidth
		}
		self.sidebarPinned = Self.readBool(userDefaults, key: Key.sidebarPinned, defaultValue: true)
		self.windowFrameDescriptor = userDefaults.string(forKey: Key.windowFrameDescriptor)
		self.windowZoomed = Self.readBool(userDefaults, key: Key.windowZoomed, defaultValue: false)
		self.windowStayOnTop = Self.readBool(userDefaults, key: Key.windowStayOnTop, defaultValue: false)
		if let origins = userDefaults.stringArray(forKey: Key.developerModeEnabledOrigins) {
			self.developerModeEnabledOrigins = Set(origins)
		} else {
			self.developerModeEnabledOrigins = []
		}

		self.isHydrating = false
	}

	private var shouldSkipHeadlessStandardPersistence: Bool {
		self === Self.shared && !WindowFrameAutosave.isAutosaveEnabled
	}

	static func clampedSidebarWidth(_ width: CGFloat) -> CGFloat {
		guard width.isFinite else { return SidebarPresentation.defaultWidth }
		return min(SidebarPresentation.maximumWidth, max(SidebarPresentation.minimumWidth, width))
	}

	func setSidebarWidth(_ width: CGFloat) {
		let clamped = Self.clampedSidebarWidth(width)
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		if sidebarWidth != clamped || defaults.object(forKey: Key.sidebarWidth) == nil {
			sidebarWidth = clamped
			defaults.set(Double(clamped), forKey: Key.sidebarWidth)
		}
	}

	func setSidebarPinned(_ pinned: Bool) {
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		if sidebarPinned != pinned || defaults.object(forKey: Key.sidebarPinned) == nil {
			sidebarPinned = pinned
			defaults.set(pinned, forKey: Key.sidebarPinned)
		}
	}

	func setWindowFrameDescriptor(_ descriptor: String?) {
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		let trimmed = descriptor?.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
		guard windowFrameDescriptor != normalized || (normalized != nil && defaults.object(forKey: Key.windowFrameDescriptor) == nil) else {
			return
		}
		windowFrameDescriptor = normalized
		if let normalized {
			defaults.set(normalized, forKey: Key.windowFrameDescriptor)
		} else {
			defaults.removeObject(forKey: Key.windowFrameDescriptor)
		}
	}

	func setWindowZoomed(_ zoomed: Bool) {
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		if windowZoomed != zoomed || defaults.object(forKey: Key.windowZoomed) == nil {
			windowZoomed = zoomed
			defaults.set(zoomed, forKey: Key.windowZoomed)
		}
	}

	func setWindowStayOnTop(_ stayOnTop: Bool) {
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		if windowStayOnTop != stayOnTop || defaults.object(forKey: Key.windowStayOnTop) == nil {
			windowStayOnTop = stayOnTop
			defaults.set(stayOnTop, forKey: Key.windowStayOnTop)
		}
	}

	func setDeveloperModeEnabled(_ enabled: Bool, forOrigin origin: String) {
		guard !isHydrating, !shouldSkipHeadlessStandardPersistence else { return }
		let normalized = origin.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !normalized.isEmpty else { return }
		let changed: Bool
		if enabled {
			changed = developerModeEnabledOrigins.insert(normalized).inserted
		} else {
			changed = developerModeEnabledOrigins.remove(normalized) != nil
		}
		guard changed else { return }
		defaults.set(developerModeEnabledOrigins.sorted(), forKey: Key.developerModeEnabledOrigins)
	}

	private static func readBool(_ defaults: UserDefaults, key: String, defaultValue: Bool) -> Bool {
		guard defaults.object(forKey: key) != nil else { return defaultValue }
		return defaults.bool(forKey: key)
	}

	private func persistBool(_ value: Bool, forKey key: String) {
		guard !isHydrating else { return }
		if !shouldSkipHeadlessStandardPersistence {
			defaults.set(value, forKey: key)
		}
		postDidChange()
	}

	private func persistString(_ value: String, forKey key: String) {
		guard !isHydrating else { return }
		if !shouldSkipHeadlessStandardPersistence {
			defaults.set(value, forKey: key)
		}
		postDidChange()
	}

	private func persistCustomShortcuts() {
		guard !isHydrating else { return }
		if !shouldSkipHeadlessStandardPersistence, let data = try? JSONEncoder().encode(customShortcuts) {
			defaults.set(data, forKey: Key.customShortcuts)
		}
		postDidChange()
	}

	private func persistShortcutConflictPriorities() {
		guard !isHydrating else { return }
		if !shouldSkipHeadlessStandardPersistence, let data = try? JSONEncoder().encode(shortcutConflictPriorities) {
			defaults.set(data, forKey: Key.shortcutConflictPriorities)
		}
		postDidChange()
	}

	private func persistAirTrafficControlRules() {
		guard !isHydrating else { return }
		if !shouldSkipHeadlessStandardPersistence, let data = try? JSONEncoder().encode(airTrafficControlRules) {
			defaults.set(data, forKey: Key.airTrafficControlRules)
		}
		postDidChange()
	}

	// MARK: - Air Traffic Control Rules

	func addAirTrafficControlRule(_ rule: AirTrafficControlRule) {
		var normalized = rule
		normalized.pattern = AirTrafficControlMatcher.normalizedPattern(rule.pattern)
		guard AirTrafficControlMatcher.isValidPattern(normalized.pattern) else { return }
		airTrafficControlRules.append(normalized)
	}

	func updateAirTrafficControlRule(_ rule: AirTrafficControlRule) {
		var normalized = rule
		normalized.pattern = AirTrafficControlMatcher.normalizedPattern(rule.pattern)
		guard AirTrafficControlMatcher.isValidPattern(normalized.pattern),
		      let index = airTrafficControlRules.firstIndex(where: { $0.id == normalized.id }) else {
			return
		}
		airTrafficControlRules[index] = normalized
	}

	func removeAirTrafficControlRule(id: UUID) {
		airTrafficControlRules.removeAll { $0.id == id }
	}

	func setAirTrafficControlRuleEnabled(_ enabled: Bool, id: UUID) {
		guard let index = airTrafficControlRules.firstIndex(where: { $0.id == id }) else { return }
		guard airTrafficControlRules[index].isEnabled != enabled else { return }
		airTrafficControlRules[index].isEnabled = enabled
	}

	func moveAirTrafficControlRule(id: UUID, offset: Int) {
		guard let index = airTrafficControlRules.firstIndex(where: { $0.id == id }) else { return }
		let targetIndex = max(0, min(airTrafficControlRules.count - 1, index + offset))
		guard targetIndex != index else { return }
		let moved = airTrafficControlRules.remove(at: index)
		airTrafficControlRules.insert(moved, at: targetIndex)
	}

	private func postDidChange() {
		NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
	}

	// MARK: - Search Engine

	private static let searchQueryAllowedCharacters: CharacterSet = {
		var allowed = CharacterSet.urlQueryAllowed
		allowed.remove(charactersIn: "&=+#?/;%")
		return allowed
	}()

	static func isValidCustomSearchEngineURL(_ template: String) -> Bool {
		let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.contains("%s") else { return false }
		let probe = trimmed.replacingOccurrences(of: "%s", with: "query")
		guard let components = URLComponents(string: probe),
		      let scheme = components.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      let host = components.host,
		      !host.isEmpty else {
			return false
		}
		return true
	}

	static func buildSearchURL(template: String, query: String) -> String? {
		let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedQuery.isEmpty else { return nil }
		let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
		guard isValidCustomSearchEngineURL(trimmedTemplate) else { return nil }
		guard let encoded = trimmedQuery.addingPercentEncoding(withAllowedCharacters: searchQueryAllowedCharacters) else {
			return nil
		}
		return trimmedTemplate.replacingOccurrences(of: "%s", with: encoded)
	}

	var isCustomSearchEngineURLValid: Bool {
		Self.isValidCustomSearchEngineURL(customSearchEngineURL)
	}

	func isCustomSearchEngineURLValid(forProfileID profileID: UUID?) -> Bool {
		Self.isValidCustomSearchEngineURL(customSearchEngineURL(forProfileID: profileID))
	}

	func activeSearchEngineTemplate(forProfileID profileID: UUID?) -> String {
		let preset = searchEnginePreset(forProfileID: profileID)
		if preset == .custom {
			let trimmed = customSearchEngineURL(forProfileID: profileID).trimmingCharacters(in: .whitespacesAndNewlines)
			if Self.isValidCustomSearchEngineURL(trimmed) {
				return trimmed
			}
			return SearchEnginePreset.google.urlTemplate
		}
		return preset.urlTemplate
	}

	var activeSearchEngineTemplate: String {
		activeSearchEngineTemplate(forProfileID: nil)
	}

	func activeSearchEngineDisplayName(forProfileID profileID: UUID?) -> String {
		let preset = searchEnginePreset(forProfileID: profileID)
		if preset == .custom {
			let trimmed = customSearchEngineURL(forProfileID: profileID).trimmingCharacters(in: .whitespacesAndNewlines)
			if Self.isValidCustomSearchEngineURL(trimmed),
			   let host = URLComponents(string: trimmed.replacingOccurrences(of: "%s", with: "query"))?.host,
			   !host.isEmpty {
				return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			}
			return SearchEnginePreset.google.displayName
		}
		return preset.displayName
	}

	var activeSearchEngineDisplayName: String {
		activeSearchEngineDisplayName(forProfileID: nil)
	}

	func usesCustomSearchURLRouting(forProfileID profileID: UUID?) -> Bool {
		switch searchEnginePreset(forProfileID: profileID) {
		case .google:
			return false
		case .custom:
			return isCustomSearchEngineURLValid(forProfileID: profileID)
		default:
			return true
		}
	}

	var usesCustomSearchURLRouting: Bool {
		usesCustomSearchURLRouting(forProfileID: nil)
	}

	struct SearchEngineSyncSpec: Equatable {
		let name: String
		let keyword: String
		let searchURL: String
	}

	struct DownloadPrefsSyncSpec: Equatable {
		let directory: String
		let promptForDownload: Bool
	}

	var downloadPrefsSyncSpec: DownloadPrefsSyncSpec {
		downloadPrefsSyncSpec(forProfileID: nil)
	}

	func downloadPrefsSyncSpec(forProfileID profileID: UUID?) -> DownloadPrefsSyncSpec {
		let rawDir = profileID.map { downloadDirectoryPath(forProfileID: $0) } ?? downloadDirectoryPath
		return DownloadPrefsSyncSpec(
			directory: rawDir.trimmingCharacters(in: .whitespacesAndNewlines),
			promptForDownload: promptForDownload
		)
	}

	var displayDownloadDirectoryName: String {
		let trimmed = downloadDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "Downloads" }
		return (trimmed as NSString).lastPathComponent
	}

	private static func stableCustomSearchKeyword(for template: String, host: String) -> String {
		var hash: UInt32 = 2166136261
		for byte in template.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16777619
		}
		let normalizedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		return String(format: "%@-%08x", normalizedHost.lowercased(), hash)
	}

	var searchEngineSyncSpec: SearchEngineSyncSpec {
		searchEngineSyncSpec(forProfileID: nil)
	}

	func searchEngineSyncSpec(forProfileID profileID: UUID?) -> SearchEngineSyncSpec {
		switch searchEnginePreset(forProfileID: profileID) {
		case .google:
			return SearchEngineSyncSpec(
				name: "Google",
				keyword: "google.com",
				searchURL: "https://www.google.com/search?q={searchTerms}"
			)
		case .duckDuckGo:
			return SearchEngineSyncSpec(
				name: "DuckDuckGo",
				keyword: "duckduckgo.com",
				searchURL: "https://duckduckgo.com/?q={searchTerms}"
			)
		case .bing:
			return SearchEngineSyncSpec(
				name: "Bing",
				keyword: "bing.com",
				searchURL: "https://www.bing.com/search?q={searchTerms}"
			)
		case .brave:
			return SearchEngineSyncSpec(
				name: "Brave Search",
				keyword: "search.brave.com",
				searchURL: "https://search.brave.com/search?q={searchTerms}"
			)
		case .kagi:
			return SearchEngineSyncSpec(
				name: "Kagi",
				keyword: "kagi.com",
				searchURL: "https://kagi.com/search?q={searchTerms}"
			)
		case .ecosia:
			return SearchEngineSyncSpec(
				name: "Ecosia",
				keyword: "ecosia.org",
				searchURL: "https://www.ecosia.org/search?q={searchTerms}"
			)
		case .perplexity:
			return SearchEngineSyncSpec(
				name: "Perplexity",
				keyword: "perplexity.ai",
				searchURL: "https://www.perplexity.ai/search?q={searchTerms}"
			)
		case .custom:
			let trimmed = customSearchEngineURL(forProfileID: profileID).trimmingCharacters(in: .whitespacesAndNewlines)
			guard Self.isValidCustomSearchEngineURL(trimmed),
			      let host = URLComponents(string: trimmed.replacingOccurrences(of: "%s", with: "query"))?.host,
			      !host.isEmpty else {
				return SearchEngineSyncSpec(
					name: "Google",
					keyword: "google.com",
					searchURL: "https://www.google.com/search?q={searchTerms}"
				)
			}
			return SearchEngineSyncSpec(
				name: activeSearchEngineDisplayName(forProfileID: profileID),
				keyword: Self.stableCustomSearchKeyword(for: trimmed, host: host),
				searchURL: trimmed.replacingOccurrences(of: "%s", with: "{searchTerms}")
			)
		}
	}

	func searchURL(for query: String, profileID: UUID? = nil) -> String? {
		Self.buildSearchURL(template: activeSearchEngineTemplate(forProfileID: profileID), query: query)
	}

	// MARK: - Shortcuts

	var hasCustomShortcuts: Bool {
		!customShortcuts.isEmpty || !shortcutConflictPriorities.isEmpty
	}

	func shortcutDescriptors(spaces: [SpaceRecord]) -> [ShortcutCommandDescriptor] {
		var result = Self.defaultShortcutDescriptors
		let sortedSpaces = spaces.sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		for (index, space) in sortedSpaces.prefix(9).enumerated() {
			result.append(
				ShortcutCommandDescriptor(
					id: "space.\(space.id.uuidString)",
					title: "Go to \"\(space.name)\"",
					actionDescription: "Switches directly to the \"\(space.name)\" Space.",
					defaultBinding: ShortcutBinding(keyEquivalent: String(index + 1), modifiers: .control),
					isCustomizable: false,
					spaceID: space.id,
					command: .selectSpace(index + 1)
				)
			)
		}
		return result.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
	}

	func effectiveBinding(for descriptor: ShortcutCommandDescriptor) -> ShortcutBinding {
		if descriptor.isCustomizable, let custom = customShortcuts[descriptor.id] {
			return custom
		}
		return descriptor.defaultBinding
	}

	func effectiveBinding(forCommandID id: String) -> ShortcutBinding? {
		guard let descriptor = Self.defaultShortcutDescriptors.first(where: { $0.id == id }) else {
			return nil
		}
		return effectiveBinding(for: descriptor)
	}

	func isCustomized(commandID: String) -> Bool {
		customShortcuts[commandID] != nil
	}

	func conflictPriority(for commandID: String) -> ShortcutConflictPriority {
		shortcutConflictPriorities[commandID] ?? .preferRiArc
	}

	func conflictPriority(for command: BrowserCommand) -> ShortcutConflictPriority {
		guard let descriptor = Self.defaultShortcutDescriptors.first(where: { $0.command == command }) else {
			return .preferRiArc
		}
		return conflictPriority(for: descriptor.id)
	}

	func setConflictPriority(_ priority: ShortcutConflictPriority, for commandID: String) {
		guard let descriptor = Self.defaultShortcutDescriptors.first(where: { $0.id == commandID }),
		      descriptor.isCustomizable else {
			return
		}
		if priority == .preferRiArc {
			guard shortcutConflictPriorities.removeValue(forKey: commandID) != nil else { return }
		} else {
			guard shortcutConflictPriorities[commandID] != priority else { return }
			shortcutConflictPriorities[commandID] = priority
		}
		persistShortcutConflictPriorities()
	}

	func isShortcutModified(commandID: String) -> Bool {
		isCustomized(commandID: commandID) || conflictPriority(for: commandID) != .preferRiArc
	}

	func conflictingDescriptor(
		for binding: ShortcutBinding,
		excluding commandID: String,
		spaces: [SpaceRecord]
	) -> ShortcutCommandDescriptor? {
		guard binding.isAssigned else { return nil }
		for descriptor in shortcutDescriptors(spaces: spaces) where descriptor.id != commandID {
			if effectiveBinding(for: descriptor) == binding {
				return descriptor
			}
		}
		return nil
	}

	func setCustomShortcut(_ binding: ShortcutBinding, for commandID: String) {
		guard let descriptor = Self.defaultShortcutDescriptors.first(where: { $0.id == commandID }),
		      descriptor.isCustomizable else {
			return
		}
		if binding == descriptor.defaultBinding {
			customShortcuts.removeValue(forKey: commandID)
		} else {
			customShortcuts[commandID] = binding
		}
		persistCustomShortcuts()
	}

	func resetShortcut(for commandID: String) {
		let removedBinding = customShortcuts.removeValue(forKey: commandID) != nil
		let removedPriority = shortcutConflictPriorities.removeValue(forKey: commandID) != nil
		guard removedBinding || removedPriority else { return }
		if !shouldSkipHeadlessStandardPersistence {
			if removedBinding, let data = try? JSONEncoder().encode(customShortcuts) {
				defaults.set(data, forKey: Key.customShortcuts)
			}
			if removedPriority, let data = try? JSONEncoder().encode(shortcutConflictPriorities) {
				defaults.set(data, forKey: Key.shortcutConflictPriorities)
			}
		}
		postDidChange()
	}

	func resetAllShortcuts() {
		let hadBindings = !customShortcuts.isEmpty
		let hadPriorities = !shortcutConflictPriorities.isEmpty
		guard hadBindings || hadPriorities else { return }
		customShortcuts.removeAll()
		shortcutConflictPriorities.removeAll()
		if !shouldSkipHeadlessStandardPersistence {
			if hadBindings, let data = try? JSONEncoder().encode(customShortcuts) {
				defaults.set(data, forKey: Key.customShortcuts)
			}
			if hadPriorities, let data = try? JSONEncoder().encode(shortcutConflictPriorities) {
				defaults.set(data, forKey: Key.shortcutConflictPriorities)
			}
		}
		postDidChange()
	}

	func filteredShortcuts(query: String, spaces: [SpaceRecord]) -> [ShortcutCommandDescriptor] {
		let all = shortcutDescriptors(spaces: spaces)
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return all }
		let terms = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
		return all.filter { descriptor in
			let haystack = descriptor.title.lowercased() + " " + effectiveBinding(for: descriptor).searchableTokens
			return terms.allSatisfy { haystack.contains($0) }
		}
	}

	func resolvedCommand(for event: NSEvent) -> BrowserCommand? {
		guard hasCustomShortcuts else {
			return BrowserCommand(event: event)
		}
		if let recorded = ShortcutBinding(event: event) {
			for descriptor in Self.defaultShortcutDescriptors {
				guard descriptor.isCustomizable,
				      let custom = customShortcuts[descriptor.id],
				      custom.isAssigned,
				      custom == recorded,
				      let command = descriptor.command else {
					continue
				}
				return command
			}
		}
		guard let defaultCommand = BrowserCommand(event: event) else {
			return nil
		}
		if let descriptor = Self.defaultShortcutDescriptors.first(where: { $0.command == defaultCommand }),
		   isCustomized(commandID: descriptor.id) {
			return nil
		}
		return defaultCommand
	}

	func isCustomizedShortcutBinding(_ binding: ShortcutBinding) -> Bool {
		guard binding.isAssigned else { return false }
		return customShortcuts.values.contains { $0.isAssigned && $0 == binding }
	}

	func matchesAnyEffectiveRiArcShortcut(_ binding: ShortcutBinding) -> Bool {
		guard binding.isAssigned else { return false }
		for descriptor in Self.defaultShortcutDescriptors {
			if effectiveBinding(for: descriptor) == binding {
				return true
			}
		}
		return false
	}

	// MARK: - Per-Profile Settings

	func searchEnginePreset(forProfileID profileID: UUID?) -> SearchEnginePreset {
		if let profileID,
		   let raw = profileSearchEnginePresets[profileID.uuidString],
		   let preset = SearchEnginePreset(rawValue: raw) {
			return preset
		}
		return searchEnginePreset
	}

	func setSearchEnginePreset(_ preset: SearchEnginePreset, forProfileID profileID: UUID) {
		profileSearchEnginePresets[profileID.uuidString] = preset.rawValue
		if !isHydrating && !shouldSkipHeadlessStandardPersistence {
			defaults.set(profileSearchEnginePresets, forKey: Key.profileSearchEnginePresets)
		}
		postDidChange()
	}

	func customSearchEngineURL(forProfileID profileID: UUID?) -> String {
		if let profileID,
		   let raw = profileCustomSearchEngineURLs[profileID.uuidString] {
			return raw
		}
		return customSearchEngineURL
	}

	func setCustomSearchEngineURL(_ url: String, forProfileID profileID: UUID) {
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			profileCustomSearchEngineURLs.removeValue(forKey: profileID.uuidString)
		} else {
			profileCustomSearchEngineURLs[profileID.uuidString] = url
		}
		if !isHydrating && !shouldSkipHeadlessStandardPersistence {
			defaults.set(profileCustomSearchEngineURLs, forKey: Key.profileCustomSearchEngineURLs)
		}
		postDidChange()
	}

	func autoArchiveSchedule(forProfileID profileID: UUID, fallback: AutoArchiveSchedule) -> AutoArchiveSchedule {
		if let raw = profileAutoArchiveSchedules[profileID.uuidString],
		   let schedule = AutoArchiveSchedule(rawValue: raw) {
			return schedule
		}
		return fallback
	}

	func setAutoArchiveSchedule(_ schedule: AutoArchiveSchedule, forProfileID profileID: UUID) {
		profileAutoArchiveSchedules[profileID.uuidString] = schedule.rawValue
		if !isHydrating && !shouldSkipHeadlessStandardPersistence {
			defaults.set(profileAutoArchiveSchedules, forKey: Key.profileAutoArchiveSchedules)
		}
		postDidChange()
	}

	func hasCustomDownloadDirectory(forProfileID profileID: UUID) -> Bool {
		guard let path = profileDownloadDirectories[profileID.uuidString] else { return false }
		return !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	func downloadDirectoryPath(forProfileID profileID: UUID) -> String {
		if let path = profileDownloadDirectories[profileID.uuidString],
		   !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return path
		}
		return downloadDirectoryPath
	}

	func displayDownloadDirectoryName(forProfileID profileID: UUID) -> String {
		let trimmed = downloadDirectoryPath(forProfileID: profileID).trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "Downloads" }
		return (trimmed as NSString).lastPathComponent
	}

	func setDownloadDirectoryPath(_ path: String, forProfileID profileID: UUID) {
		let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			profileDownloadDirectories.removeValue(forKey: profileID.uuidString)
		} else {
			profileDownloadDirectories[profileID.uuidString] = trimmed
		}
		if !isHydrating && !shouldSkipHeadlessStandardPersistence {
			defaults.set(profileDownloadDirectories, forKey: Key.profileDownloadDirectories)
		}
		postDidChange()
	}

	// MARK: - Reset All

	func resetAllPreferences() {
		isHydrating = true
		warnBeforeQuitting = false
		pinNewExtensionsToToolbar = true
		searchEnginePreset = .google
		customSearchEngineURL = ""
		downloadDirectoryPath = ""
		promptForDownload = false
		automaticallyChecksForUpdates = true
		updateChannel = .stable

		peekOnShiftClick = true
		peekFromPinnedAndFavorites = true
		peekAllowPromoteToSplit = true
		dismissPeekOnSpaceSwitch = true
		externalLinkDefaultDestination = .activeSpace
		littleArcAutoArchiveSchedule = .twelveHours
		optionClickOpensLittleArc = false
		airTrafficControlRules = []

		hapticFeedbackOnReorder = true
		showFullURLInToolbar = false
		stripTrackingParametersOnCopy = true
		restoreWindowsFromPreviousSession = true
		autoPiPOnLeaveVideoTab = true

		includeFavoritesInNumberShortcuts = false
		ninthShortcutSelectsNinthTab = false
		customShortcuts.removeAll()
		shortcutConflictPriorities.removeAll()
		profileSearchEnginePresets.removeAll()
		profileCustomSearchEngineURLs.removeAll()
		profileAutoArchiveSchedules.removeAll()
		profileDownloadDirectories.removeAll()
		selectedLibraryTabRawValue = "downloads"
		isHydrating = false

		if !shouldSkipHeadlessStandardPersistence {
			for key in [
				Key.warnBeforeQuitting,
				Key.pinNewExtensionsToToolbar,
				Key.searchEnginePreset,
				Key.customSearchEngineURL,
				Key.downloadDirectoryPath,
				Key.promptForDownload,
				Key.automaticallyChecksForUpdates,
				Key.updateChannel,
				Key.peekOnShiftClick,
				Key.peekFromPinnedAndFavorites,
				Key.peekAllowPromoteToSplit,
				Key.dismissPeekOnSpaceSwitch,
				Key.externalLinkDefaultDestination,
				Key.littleArcAutoArchiveSchedule,
				Key.optionClickOpensLittleArc,
				Key.airTrafficControlRules,
				Key.hapticFeedbackOnReorder,
				Key.showFullURLInToolbar,
				Key.stripTrackingParametersOnCopy,
				Key.restoreWindowsFromPreviousSession,
				Key.autoPiPOnLeaveVideoTab,
				Key.includeFavoritesInNumberShortcuts,
				Key.ninthShortcutSelectsNinthTab,
				Key.customShortcuts,
				Key.shortcutConflictPriorities,
				Key.profileSearchEnginePresets,
				Key.profileCustomSearchEngineURLs,
				Key.profileAutoArchiveSchedules,
				Key.profileDownloadDirectories,
				Key.selectedLibraryTab
			] {
				defaults.removeObject(forKey: key)
			}
		}
		postDidChange()
	}
}
