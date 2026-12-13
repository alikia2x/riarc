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
		switch self {
		case .general: return NSSize(width: 680, height: 370)
		case .profiles: return NSSize(width: 720, height: 590)
		case .links: return NSSize(width: 680, height: 470)
		case .shortcuts: return NSSize(width: 720, height: 560)
		case .advanced: return NSSize(width: 680, height: 540)
		}
	}
}

enum SearchEngine: String, CaseIterable, Identifiable, Codable, Equatable {
	case google
	case bing
	case duckDuckGo
	case kagi
	case ecosia
	case yahoo
	case perplexity

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .google: return "Google"
		case .bing: return "Bing"
		case .duckDuckGo: return "DuckDuckGo"
		case .kagi: return "Kagi"
		case .ecosia: return "Ecosia"
		case .yahoo: return "Yahoo"
		case .perplexity: return "Perplexity"
		}
	}

	var searchURLPrefix: String {
		switch self {
		case .google: return "https://www.google.com/search?q="
		case .bing: return "https://www.bing.com/search?q="
		case .duckDuckGo: return "https://duckduckgo.com/?q="
		case .kagi: return "https://kagi.com/search?q="
		case .ecosia: return "https://www.ecosia.org/search?q="
		case .yahoo: return "https://search.yahoo.com/search?p="
		case .perplexity: return "https://www.perplexity.ai/search?q="
		}
	}

	func searchURL(for query: String) -> URL? {
		let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
		return URL(string: searchURLPrefix + encoded)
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
		.privacy,
		.passwords,
		.payments,
		.notifications,
		.clearBrowsingData
	]
}

struct ProfilePreferenceRecord: Codable, Equatable {
	var searchEngine: SearchEngine
	var includeSearchSuggestions: Bool
	var downloadDirectoryPath: String

	static var defaultDownloadDirectoryPath: String {
		if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
			return url.path
		}
		return (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
	}

	static var `default`: ProfilePreferenceRecord {
		ProfilePreferenceRecord(
			searchEngine: .google,
			includeSearchSuggestions: true,
			downloadDirectoryPath: defaultDownloadDirectoryPath
		)
	}

	var downloadDirectoryDisplayName: String {
		let trimmed = downloadDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "Downloads" }
		let last = URL(fileURLWithPath: trimmed).lastPathComponent
		return last.isEmpty ? trimmed : last
	}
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
			guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return nil }
			let lower = chars.lowercased()
			guard lower.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) else {
				return nil
			}
			key = lower
		}

		self.init(keyEquivalent: key, modifiers: modifiers)
	}

	var modifiers: NSEvent.ModifierFlags {
		NSEvent.ModifierFlags(rawValue: modifierRawValue).intersection(Self.trackedModifierMask)
	}

	var isAssigned: Bool {
		!keyEquivalent.isEmpty
	}

	var displayString: String {
		guard isAssigned else { return "---" }
		var parts = ""
		let flags = modifiers
		if flags.contains(.control) { parts += "\u{2303}" }
		if flags.contains(.option) { parts += "\u{2325}" }
		if flags.contains(.shift) { parts += "\u{21E7}" }
		if flags.contains(.command) { parts += "\u{2318}" }
		parts += Self.displayKeyGlyph(for: keyEquivalent)
		return parts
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

	private static func displayKeyGlyph(for key: String) -> String {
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

struct ShortcutCommandDescriptor: Identifiable, Equatable {
	let id: String
	let title: String
	let defaultBinding: ShortcutBinding
	let isCustomizable: Bool
	let spaceID: UUID?
	let command: BrowserCommand?

	init(
		id: String,
		title: String,
		defaultBinding: ShortcutBinding,
		isCustomizable: Bool = true,
		spaceID: UUID? = nil,
		command: BrowserCommand? = nil
	) {
		self.id = id
		self.title = title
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
		static let automaticallyCheckUpdates = "riarc.pref.general.automaticallyCheckUpdates"
		static let warnBeforeQuitting = "riarc.pref.general.warnBeforeQuitting"

		static let peekOnShiftClick = "riarc.pref.links.peekOnShiftClick"
		static let peekFromPinnedAndFavorites = "riarc.pref.links.peekFromPinnedAndFavorites"
		static let peekAllowPromoteToSplit = "riarc.pref.links.peekAllowPromoteToSplit"
		static let dismissPeekOnSpaceSwitch = "riarc.pref.links.dismissPeekOnSpaceSwitch"

		static let playSoundEffects = "riarc.pref.advanced.playSoundEffects"
		static let hapticFeedbackOnReorder = "riarc.pref.advanced.hapticFeedbackOnReorder"
		static let restorePreviousSession = "riarc.pref.advanced.restorePreviousSession"
		static let allowWindowDraggingFromTopOfWebpages = "riarc.pref.advanced.allowWindowDraggingFromTopOfWebpages"
		static let showFullURLInToolbar = "riarc.pref.advanced.showFullURLInToolbar"
		static let stripTrackingParametersOnCopy = "riarc.pref.advanced.stripTrackingParametersOnCopy"
		static let enablePictureInPictureOnTabLeave = "riarc.pref.advanced.enablePictureInPictureOnTabLeave"
		static let allowWebsitesThemeData = "riarc.pref.advanced.allowWebsitesThemeData"

		static let profilePreferences = "riarc.pref.profiles.records"
		static let customShortcuts = "riarc.pref.shortcuts.customBindings"
	}

	private let defaults: UserDefaults
	private var isHydrating = false

	// MARK: General
	@Published var automaticallyCheckUpdates: Bool {
		didSet { persistBool(automaticallyCheckUpdates, forKey: Key.automaticallyCheckUpdates) }
	}
	@Published var warnBeforeQuitting: Bool {
		didSet { persistBool(warnBeforeQuitting, forKey: Key.warnBeforeQuitting) }
	}

	// MARK: Links / Peek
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

	// MARK: Advanced
	@Published var playSoundEffects: Bool {
		didSet { persistBool(playSoundEffects, forKey: Key.playSoundEffects) }
	}
	@Published var hapticFeedbackOnReorder: Bool {
		didSet { persistBool(hapticFeedbackOnReorder, forKey: Key.hapticFeedbackOnReorder) }
	}
	@Published var restorePreviousSession: Bool {
		didSet { persistBool(restorePreviousSession, forKey: Key.restorePreviousSession) }
	}
	@Published var allowWindowDraggingFromTopOfWebpages: Bool {
		didSet { persistBool(allowWindowDraggingFromTopOfWebpages, forKey: Key.allowWindowDraggingFromTopOfWebpages) }
	}
	@Published var showFullURLInToolbar: Bool {
		didSet { persistBool(showFullURLInToolbar, forKey: Key.showFullURLInToolbar) }
	}
	@Published var stripTrackingParametersOnCopy: Bool {
		didSet { persistBool(stripTrackingParametersOnCopy, forKey: Key.stripTrackingParametersOnCopy) }
	}
	@Published var enablePictureInPictureOnTabLeave: Bool {
		didSet { persistBool(enablePictureInPictureOnTabLeave, forKey: Key.enablePictureInPictureOnTabLeave) }
	}
	@Published var allowWebsitesThemeData: Bool {
		didSet { persistBool(allowWebsitesThemeData, forKey: Key.allowWebsitesThemeData) }
	}

	// MARK: Profiles & Shortcuts
	@Published private(set) var profilePreferences: [UUID: ProfilePreferenceRecord]
	@Published private(set) var customShortcuts: [String: ShortcutBinding]

	static let defaultShortcutDescriptors: [ShortcutCommandDescriptor] = [
		ShortcutCommandDescriptor(
			id: "newSplit",
			title: "Add Split View",
			defaultBinding: ShortcutBinding(keyEquivalent: "=", modifiers: [.control, .shift]),
			command: .newSplit
		),
		ShortcutCommandDescriptor(
			id: "closeTab",
			title: "Archive Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "w", modifiers: .command),
			command: .closeTab()
		),
		ShortcutCommandDescriptor(
			id: "back",
			title: "Back",
			defaultBinding: ShortcutBinding(keyEquivalent: "[", modifiers: .command),
			command: .back()
		),
		ShortcutCommandDescriptor(
			id: "clearTodayTabs",
			title: "Clear Today Tabs",
			defaultBinding: ShortcutBinding(keyEquivalent: "k", modifiers: [.command, .shift]),
			command: .clearTodayTabs
		),
		ShortcutCommandDescriptor(
			id: "copyURL",
			title: "Copy URL",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .shift]),
			command: .copyCleanURL
		),
		ShortcutCommandDescriptor(
			id: "copyURLAsMarkdown",
			title: "Copy URL as Markdown",
			defaultBinding: ShortcutBinding(keyEquivalent: "c", modifiers: [.command, .option, .shift]),
			command: .copyURLAsMarkdown
		),
		ShortcutCommandDescriptor(
			id: "find",
			title: "Find in Page",
			defaultBinding: ShortcutBinding(keyEquivalent: "f", modifiers: .command),
			command: .find
		),
		ShortcutCommandDescriptor(
			id: "findNext",
			title: "Find Next",
			defaultBinding: ShortcutBinding(keyEquivalent: "g", modifiers: .command),
			command: .findNext
		),
		ShortcutCommandDescriptor(
			id: "findPrevious",
			title: "Find Previous",
			defaultBinding: ShortcutBinding(keyEquivalent: "g", modifiers: [.command, .shift]),
			command: .findPrevious
		),
		ShortcutCommandDescriptor(
			id: "reloadIgnoringCache",
			title: "Force Reload Page",
			defaultBinding: ShortcutBinding(keyEquivalent: "r", modifiers: [.command, .shift]),
			command: .reloadIgnoringCache()
		),
		ShortcutCommandDescriptor(
			id: "forward",
			title: "Forward",
			defaultBinding: ShortcutBinding(keyEquivalent: "]", modifiers: .command),
			command: .forward()
		),
		ShortcutCommandDescriptor(
			id: "toggleMuteTab",
			title: "Mute / Unmute Tab",
			defaultBinding: .unassigned,
			command: .toggleMuteTab
		),
		ShortcutCommandDescriptor(
			id: "newFolder",
			title: "New Folder",
			defaultBinding: .unassigned,
			command: .newFolder
		),
		ShortcutCommandDescriptor(
			id: "newSpace",
			title: "New Space",
			defaultBinding: .unassigned,
			command: .newSpace
		),
		ShortcutCommandDescriptor(
			id: "newTab",
			title: "New Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "t", modifiers: .command),
			command: .newTab
		),
		ShortcutCommandDescriptor(
			id: "selectNextSpace",
			title: "Next Space",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSRightArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectNextSpace
		),
		ShortcutCommandDescriptor(
			id: "editLocation",
			title: "Open Location",
			defaultBinding: ShortcutBinding(keyEquivalent: "l", modifiers: .command),
			command: .editLocation
		),
		ShortcutCommandDescriptor(
			id: "openSettings",
			title: "Open Settings",
			defaultBinding: ShortcutBinding(keyEquivalent: ",", modifiers: .command),
			command: .openSettings
		),
		ShortcutCommandDescriptor(
			id: "togglePinActiveTab",
			title: "Pin / Unpin Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "d", modifiers: .command),
			command: .togglePinActiveTab
		),
		ShortcutCommandDescriptor(
			id: "selectPreviousSpace",
			title: "Previous Space",
			defaultBinding: ShortcutBinding(
				keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
				modifiers: [.command, .option]
			),
			command: .selectPreviousSpace
		),
		ShortcutCommandDescriptor(
			id: "print",
			title: "Print Page",
			defaultBinding: ShortcutBinding(keyEquivalent: "p", modifiers: .command),
			command: .print
		),
		ShortcutCommandDescriptor(
			id: "reload",
			title: "Reload Page",
			defaultBinding: ShortcutBinding(keyEquivalent: "r", modifiers: .command),
			command: .reload()
		),
		ShortcutCommandDescriptor(
			id: "reopenClosedTab",
			title: "Reopen Closed Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "t", modifiers: [.command, .shift]),
			command: .reopenClosedTab
		),
		ShortcutCommandDescriptor(
			id: "selectNextTab",
			title: "Select Next Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "\t", modifiers: .control),
			command: .selectNextTab
		),
		ShortcutCommandDescriptor(
			id: "selectPreviousTab",
			title: "Select Previous Tab",
			defaultBinding: ShortcutBinding(keyEquivalent: "\t", modifiers: [.control, .shift]),
			command: .selectPreviousTab
		),
		ShortcutCommandDescriptor(
			id: "toggleDevTools",
			title: "Toggle Developer Tools",
			defaultBinding: ShortcutBinding(keyEquivalent: "i", modifiers: [.command, .option]),
			command: .toggleDevTools
		),
		ShortcutCommandDescriptor(
			id: "toggleSidebar",
			title: "Toggle Sidebar",
			defaultBinding: ShortcutBinding(keyEquivalent: "s", modifiers: .command),
			command: .toggleSidebar
		),
		ShortcutCommandDescriptor(
			id: "showDownloads",
			title: "View Downloads",
			defaultBinding: ShortcutBinding(keyEquivalent: "j", modifiers: [.command, .shift]),
			command: .showDownloads
		),
		ShortcutCommandDescriptor(
			id: "showHistory",
			title: "View History",
			defaultBinding: ShortcutBinding(keyEquivalent: "y", modifiers: .command),
			command: .showHistory
		),
		ShortcutCommandDescriptor(
			id: "openLibrary",
			title: "View Library",
			defaultBinding: ShortcutBinding(keyEquivalent: "l", modifiers: [.command, .shift]),
			command: .openLibrary
		),
		ShortcutCommandDescriptor(
			id: "zoomIn",
			title: "Zoom In",
			defaultBinding: ShortcutBinding(keyEquivalent: "=", modifiers: .command),
			command: .zoomIn
		),
		ShortcutCommandDescriptor(
			id: "zoomOut",
			title: "Zoom Out",
			defaultBinding: ShortcutBinding(keyEquivalent: "-", modifiers: .command),
			command: .zoomOut
		),
		ShortcutCommandDescriptor(
			id: "resetZoom",
			title: "Zoom to Actual Size",
			defaultBinding: ShortcutBinding(keyEquivalent: "0", modifiers: .command),
			command: .resetZoom
		)
	]

	init(userDefaults: UserDefaults = .standard) {
		self.defaults = userDefaults
		self.isHydrating = true

		self.automaticallyCheckUpdates = Self.readBool(userDefaults, key: Key.automaticallyCheckUpdates, defaultValue: true)
		self.warnBeforeQuitting = Self.readBool(userDefaults, key: Key.warnBeforeQuitting, defaultValue: false)

		self.peekOnShiftClick = Self.readBool(userDefaults, key: Key.peekOnShiftClick, defaultValue: true)
		self.peekFromPinnedAndFavorites = Self.readBool(userDefaults, key: Key.peekFromPinnedAndFavorites, defaultValue: true)
		self.peekAllowPromoteToSplit = Self.readBool(userDefaults, key: Key.peekAllowPromoteToSplit, defaultValue: true)
		self.dismissPeekOnSpaceSwitch = Self.readBool(userDefaults, key: Key.dismissPeekOnSpaceSwitch, defaultValue: true)

		self.playSoundEffects = Self.readBool(userDefaults, key: Key.playSoundEffects, defaultValue: true)
		self.hapticFeedbackOnReorder = Self.readBool(userDefaults, key: Key.hapticFeedbackOnReorder, defaultValue: true)
		self.restorePreviousSession = Self.readBool(userDefaults, key: Key.restorePreviousSession, defaultValue: true)
		self.allowWindowDraggingFromTopOfWebpages = Self.readBool(userDefaults, key: Key.allowWindowDraggingFromTopOfWebpages, defaultValue: true)
		self.showFullURLInToolbar = Self.readBool(userDefaults, key: Key.showFullURLInToolbar, defaultValue: false)
		self.stripTrackingParametersOnCopy = Self.readBool(userDefaults, key: Key.stripTrackingParametersOnCopy, defaultValue: true)
		self.enablePictureInPictureOnTabLeave = Self.readBool(userDefaults, key: Key.enablePictureInPictureOnTabLeave, defaultValue: true)
		self.allowWebsitesThemeData = Self.readBool(userDefaults, key: Key.allowWebsitesThemeData, defaultValue: false)

		if let data = userDefaults.data(forKey: Key.profilePreferences),
		   let decoded = try? JSONDecoder().decode([String: ProfilePreferenceRecord].self, from: data) {
			var mapped: [UUID: ProfilePreferenceRecord] = [:]
			for (rawID, record) in decoded {
				if let id = UUID(uuidString: rawID) {
					mapped[id] = record
				}
			}
			self.profilePreferences = mapped
		} else {
			self.profilePreferences = [:]
		}

		if let data = userDefaults.data(forKey: Key.customShortcuts),
		   let decoded = try? JSONDecoder().decode([String: ShortcutBinding].self, from: data) {
			self.customShortcuts = decoded
		} else {
			self.customShortcuts = [:]
		}

		self.isHydrating = false
	}

	private static func readBool(_ defaults: UserDefaults, key: String, defaultValue: Bool) -> Bool {
		guard defaults.object(forKey: key) != nil else { return defaultValue }
		return defaults.bool(forKey: key)
	}

	private func persistBool(_ value: Bool, forKey key: String) {
		guard !isHydrating else { return }
		defaults.set(value, forKey: key)
		postDidChange()
	}

	private func persistProfilePreferences() {
		guard !isHydrating else { return }
		var encodedMap: [String: ProfilePreferenceRecord] = [:]
		for (id, record) in profilePreferences {
			encodedMap[id.uuidString] = record
		}
		if let data = try? JSONEncoder().encode(encodedMap) {
			defaults.set(data, forKey: Key.profilePreferences)
		}
		postDidChange()
	}

	private func persistCustomShortcuts() {
		guard !isHydrating else { return }
		if let data = try? JSONEncoder().encode(customShortcuts) {
			defaults.set(data, forKey: Key.customShortcuts)
		}
		postDidChange()
	}

	private func postDidChange() {
		NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
	}

	// MARK: - Profile Preferences

	func preferences(for profileID: UUID) -> ProfilePreferenceRecord {
		profilePreferences[profileID] ?? .default
	}

	func setSearchEngine(_ engine: SearchEngine, for profileID: UUID) {
		var record = preferences(for: profileID)
		guard record.searchEngine != engine else { return }
		record.searchEngine = engine
		profilePreferences[profileID] = record
		persistProfilePreferences()
	}

	func setIncludeSearchSuggestions(_ include: Bool, for profileID: UUID) {
		var record = preferences(for: profileID)
		guard record.includeSearchSuggestions != include else { return }
		record.includeSearchSuggestions = include
		profilePreferences[profileID] = record
		persistProfilePreferences()
	}

	func setDownloadDirectoryPath(_ path: String, for profileID: UUID) {
		let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		var record = preferences(for: profileID)
		guard record.downloadDirectoryPath != trimmed else { return }
		record.downloadDirectoryPath = trimmed
		profilePreferences[profileID] = record
		persistProfilePreferences()
	}

	func removePreferences(for profileID: UUID) {
		guard profilePreferences.removeValue(forKey: profileID) != nil else { return }
		persistProfilePreferences()
	}

	// MARK: - Shortcuts

	var hasCustomShortcuts: Bool {
		!customShortcuts.isEmpty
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
		guard customShortcuts.removeValue(forKey: commandID) != nil else { return }
		persistCustomShortcuts()
	}

	func resetAllShortcuts() {
		guard !customShortcuts.isEmpty else { return }
		customShortcuts.removeAll()
		persistCustomShortcuts()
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

	// MARK: - Reset All

	func resetAllPreferences() {
		isHydrating = true
		automaticallyCheckUpdates = true
		warnBeforeQuitting = false

		peekOnShiftClick = true
		peekFromPinnedAndFavorites = true
		peekAllowPromoteToSplit = true
		dismissPeekOnSpaceSwitch = true

		playSoundEffects = true
		hapticFeedbackOnReorder = true
		restorePreviousSession = true
		allowWindowDraggingFromTopOfWebpages = true
		showFullURLInToolbar = false
		stripTrackingParametersOnCopy = true
		enablePictureInPictureOnTabLeave = true
		allowWebsitesThemeData = false

		customShortcuts.removeAll()
		isHydrating = false

		for key in [
			Key.automaticallyCheckUpdates,
			Key.warnBeforeQuitting,
			Key.peekOnShiftClick,
			Key.peekFromPinnedAndFavorites,
			Key.peekAllowPromoteToSplit,
			Key.dismissPeekOnSpaceSwitch,
			Key.playSoundEffects,
			Key.hapticFeedbackOnReorder,
			Key.restorePreviousSession,
			Key.allowWindowDraggingFromTopOfWebpages,
			Key.showFullURLInToolbar,
			Key.stripTrackingParametersOnCopy,
			Key.enablePictureInPictureOnTabLeave,
			Key.allowWebsitesThemeData,
			Key.customShortcuts
		] {
			defaults.removeObject(forKey: key)
		}
		postDidChange()
	}
}
