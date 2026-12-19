import Foundation

// MARK: - Browser & Category Definitions

enum ImportBrowserKind: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
	case arc
	case chrome
	case chromeBeta
	case chromeCanary
	case chromium
	case brave
	case edge
	case vivaldi
	case safari
	case safariExport
	case firefox
	case htmlBookmarks
	case custom

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .arc: return "Arc"
		case .chrome: return "Google Chrome"
		case .chromeBeta: return "Google Chrome Beta"
		case .chromeCanary: return "Google Chrome Canary"
		case .chromium: return "Chromium"
		case .brave: return "Brave"
		case .edge: return "Microsoft Edge"
		case .vivaldi: return "Vivaldi"
		case .safari: return "Safari"
		case .safariExport: return "Safari Export"
		case .firefox: return "Firefox"
		case .htmlBookmarks: return "Bookmarks HTML"
		case .custom: return "Custom Folder"
		}
	}

	var isChromiumFamily: Bool {
		switch self {
		case .chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi:
			return true
		case .arc, .safari, .safariExport, .firefox, .htmlBookmarks, .custom:
			return false
		}
	}

	var usesChromiumCrypto: Bool {
		self == .arc || isChromiumFamily
	}

	/// Relative path from the user's home directory on macOS for auto-discovered browsers.
	var defaultRelativePath: String? {
		switch self {
		case .arc: return "Library/Application Support/Arc"
		case .chrome: return "Library/Application Support/Google/Chrome"
		case .chromeBeta: return "Library/Application Support/Google/Chrome Beta"
		case .chromeCanary: return "Library/Application Support/Google/Chrome Canary"
		case .chromium: return "Library/Application Support/Chromium"
		case .brave: return "Library/Application Support/BraveSoftware/Brave-Browser"
		case .edge: return "Library/Application Support/Microsoft Edge"
		case .vivaldi: return "Library/Application Support/Vivaldi"
		case .safari: return "Library/Safari"
		case .firefox: return "Library/Application Support/Firefox"
		case .safariExport, .htmlBookmarks, .custom: return nil
		}
	}

	/// macOS Keychain Safe Storage service/account names for direct authorization.
	var keychainCredentials: (service: String, account: String)? {
		switch self {
		case .arc: return ("Arc Safe Storage", "Arc")
		case .chrome: return ("Chrome Safe Storage", "Chrome")
		case .chromeBeta: return ("Chrome Safe Storage", "Chrome")
		case .chromeCanary: return ("Chrome Safe Storage", "Chrome")
		case .chromium: return ("Chromium Safe Storage", "Chromium")
		case .brave: return ("Brave Safe Storage", "Brave")
		case .edge: return ("Microsoft Edge Safe Storage", "Microsoft Edge")
		case .vivaldi: return ("Vivaldi Safe Storage", "Vivaldi")
		case .safari, .safariExport, .firefox, .htmlBookmarks, .custom: return nil
		}
	}

	var legacyImportSource: ImportSource? {
		switch self {
		case .arc: return .arc
		case .chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi: return .chrome
		case .safari, .safariExport: return .safari
		case .firefox, .htmlBookmarks, .custom: return nil
		}
	}

	static var autoDiscoverableBrowsers: [ImportBrowserKind] {
		[.arc, .chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi, .safari, .firefox]
	}

	static func fromLegacySource(_ source: ImportSource) -> ImportBrowserKind {
		switch source {
		case .arc: return .arc
		case .chrome: return .chrome
		case .safari: return .safari
		}
	}
}

enum ImportCategory: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
	case spacesAndTabs
	case favorites
	case pinnedTabs
	case folders
	case todayTabs
	case splitViews
	case archivedTabs
	case history
	case favicons
	case extensions
	case searchEngines
	case autofill
	case passwords
	case cookies

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .spacesAndTabs: return "Spaces & Tabs"
		case .favorites: return "Favorites"
		case .pinnedTabs: return "Pinned Tabs & Bookmarks"
		case .folders: return "Folders"
		case .todayTabs: return "Today Tabs"
		case .splitViews: return "Split Views"
		case .archivedTabs: return "Archived Tabs"
		case .history: return "History"
		case .favicons: return "Favicons"
		case .extensions: return "Extensions"
		case .searchEngines: return "Search Engines"
		case .autofill: return "Autofill & Cards"
		case .passwords: return "Passwords"
		case .cookies: return "Cookies"
		}
	}

	var requiresKeychain: Bool {
		switch self {
		case .passwords, .cookies: return true
		default: return false
		}
	}

	var isWorkspaceCategory: Bool {
		switch self {
		case .spacesAndTabs, .favorites, .pinnedTabs, .folders, .todayTabs, .splitViews, .archivedTabs:
			return true
		case .history, .favicons, .extensions, .searchEngines, .autofill, .passwords, .cookies:
			return false
		}
	}

	var isSDKCategory: Bool { !isWorkspaceCategory }

	static let defaultWorkspaceCategories: Set<ImportCategory> = [
		.spacesAndTabs, .favorites, .pinnedTabs, .folders, .todayTabs, .splitViews, .archivedTabs
	]

	static let allCategories: Set<ImportCategory> = Set(ImportCategory.allCases)
}

enum ImportMode: Equatable, Sendable {
	case mergeSkipDuplicates
	case intoNewSpace(name: String?)
}

enum ImportAccessStatus: Equatable, Sendable {
	case accessible
	case notFound
	case fullDiskAccessRequired
	case permissionDenied(String)
	case unsupported(String)

	var isAccessible: Bool {
		if case .accessible = self { return true }
		return false
	}

	var isBlocked: Bool {
		switch self {
		case .fullDiskAccessRequired, .permissionDenied: return true
		default: return false
		}
	}
}

// MARK: - Discovery Models

struct DiscoveredBrowserProfile: Identifiable, Equatable, Sendable {
	let id: String
	let sourceBrowser: ImportBrowserKind
	let sourceKey: String
	let directoryBasename: String
	let displayName: String
	let profileDirectoryURL: URL
	let userDataRootURL: URL
	let availableCategories: Set<ImportCategory>
	let accessStatus: ImportAccessStatus
	let isDefault: Bool
	let lastModified: Date?

	init(
		id: String? = nil,
		sourceBrowser: ImportBrowserKind,
		sourceKey: String,
		directoryBasename: String,
		displayName: String,
		profileDirectoryURL: URL,
		userDataRootURL: URL,
		availableCategories: Set<ImportCategory>,
		accessStatus: ImportAccessStatus = .accessible,
		isDefault: Bool = false,
		lastModified: Date? = nil
	) {
		self.id = id ?? "\(sourceBrowser.rawValue):\(sourceKey)"
		self.sourceBrowser = sourceBrowser
		self.sourceKey = sourceKey
		self.directoryBasename = directoryBasename
		self.displayName = displayName
		self.profileDirectoryURL = profileDirectoryURL
		self.userDataRootURL = userDataRootURL
		self.availableCategories = availableCategories
		self.accessStatus = accessStatus
		self.isDefault = isDefault
		self.lastModified = lastModified
	}
}

struct DiscoveredBrowser: Identifiable, Equatable, Sendable {
	let id: String
	let kind: ImportBrowserKind
	let displayName: String
	let rootURL: URL
	let accessStatus: ImportAccessStatus
	let profiles: [DiscoveredBrowserProfile]

	var availableCategories: Set<ImportCategory> {
		profiles.reduce(into: Set<ImportCategory>()) { $0.formUnion($1.availableCategories) }
	}

	init(
		id: String? = nil,
		kind: ImportBrowserKind,
		displayName: String? = nil,
		rootURL: URL,
		accessStatus: ImportAccessStatus,
		profiles: [DiscoveredBrowserProfile]
	) {
		self.id = id ?? "\(kind.rawValue):\(rootURL.standardizedFileURL.path)"
		self.kind = kind
		self.displayName = displayName ?? kind.displayName
		self.rootURL = rootURL
		self.accessStatus = accessStatus
		self.profiles = profiles
	}
}

// MARK: - Normalized Import Data Payloads

enum ImportedHistoryTransition: Int32, Equatable, Sendable {
	case unspecified = 0
	case link = 1
	case typed = 2

	var cValue: ri_history_visit_transition {
		switch self {
		case .unspecified: return RI_HISTORY_VISIT_DEFAULT
		case .link: return RI_HISTORY_VISIT_LINK
		case .typed: return RI_HISTORY_VISIT_TYPED
		}
	}
}

struct ImportedHistoryEntry: Equatable, Sendable {
	let url: String
	let title: String
	let visitTimeUS: Int64
	let visitCount: Int32
	let typedCount: Int32
	let hidden: Bool
	let transition: ImportedHistoryTransition

	init(
		url: String,
		title: String = "",
		visitTimeUS: Int64,
		visitCount: Int32 = 1,
		typedCount: Int32 = 0,
		hidden: Bool = false,
		transition: ImportedHistoryTransition = .unspecified
	) {
		self.url = url
		self.title = title
		self.visitTimeUS = visitTimeUS
		self.visitCount = max(1, visitCount)
		self.typedCount = max(0, typedCount)
		self.hidden = hidden
		self.transition = transition
	}
}

struct ImportedFaviconEntry: Equatable, Sendable {
	let pageURL: String
	let iconURL: String?
	let imageBytes: Data
}

struct ImportedExtensionEntry: Equatable, Sendable {
	let extensionID: String
	let updateURL: String?
	let isPinned: Bool
	let pinnedIndex: Int32
	let name: String?

	init(
		extensionID: String,
		updateURL: String? = nil,
		isPinned: Bool = false,
		pinnedIndex: Int32 = -1,
		name: String? = nil
	) {
		self.extensionID = extensionID
		self.updateURL = updateURL
		self.isPinned = isPinned
		self.pinnedIndex = pinnedIndex
		self.name = name
	}
}

struct ImportedPasswordEntry: Equatable, Sendable {
	let originURL: String
	let signonRealm: String
	let actionURL: String
	let usernameElement: String
	let username: String
	let passwordElement: String
	var password: String
	let note: String
	let dateCreatedUS: Int64
	let dateLastUsedUS: Int64
	let blockedByUser: Bool
}

enum ImportedCookieSameSite: Int32, Equatable, Sendable {
	case unspecified = 0
	case noRestriction = 1
	case lax = 2
	case strict = 3

	var cValue: ri_cookie_same_site {
		switch self {
		case .unspecified: return RI_COOKIE_SAME_SITE_UNSPECIFIED
		case .noRestriction: return RI_COOKIE_SAME_SITE_NO_RESTRICTION
		case .lax: return RI_COOKIE_SAME_SITE_LAX
		case .strict: return RI_COOKIE_SAME_SITE_STRICT
		}
	}
}

struct ImportedCookieEntry: Equatable, Sendable {
	let url: String
	let name: String
	var value: String
	let domain: String
	let path: String
	let creationTimeUS: Int64
	let expiryTimeUS: Int64
	let lastAccessTimeUS: Int64
	let secure: Bool
	let httpOnly: Bool
	let sameSite: ImportedCookieSameSite
	let partitionTopLevelSite: String?
	let partitionHasCrossSiteAncestor: Bool
}

struct ImportedSearchEngineEntry: Equatable, Sendable {
	let shortName: String
	let keyword: String
	let searchURL: String
	let suggestURL: String?
	let faviconURL: String?
	let setAsDefault: Bool
}

struct ImportedAutofillAddress: Equatable, Sendable {
	let fullName: String
	let companyName: String
	let streetAddress: String
	let city: String
	let state: String
	let postalCode: String
	let countryCode: String
	let phoneNumber: String
	let emailAddress: String
}

struct ImportedAutofillCard: Equatable, Sendable {
	let nameOnCard: String
	var cardNumber: String
	let expirationMonth: Int32
	let expirationYear: Int32
	let nickname: String
}

// MARK: - Provenance & Deduplication

enum ImportEntityKind: String, Equatable, Hashable, Sendable {
	case profile
	case space
	case favorite
	case pinnedTab
	case folder
	case todayTab
	case splitGroup
	case archive
	case history
	case favicon
	case ext = "extension"
	case searchEngine
	case autofillAddress
	case autofillCard
	case password
	case cookie
}

struct ImportProvenanceRecord: Identifiable, Equatable, Sendable {
	let id: UUID
	let sourceBrowser: String
	let sourceProfile: String
	let sourceItemID: String?
	let normalizedURL: String?
	let entityKind: ImportEntityKind
	let targetID: String?
	let profileID: UUID?
	let importedAt: Date

	init(
		id: UUID = UUID(),
		sourceBrowser: String,
		sourceProfile: String,
		sourceItemID: String? = nil,
		normalizedURL: String? = nil,
		entityKind: ImportEntityKind,
		targetID: String? = nil,
		profileID: UUID? = nil,
		importedAt: Date = Date()
	) {
		self.id = id
		self.sourceBrowser = sourceBrowser
		self.sourceProfile = sourceProfile
		self.sourceItemID = sourceItemID
		self.normalizedURL = normalizedURL
		self.entityKind = entityKind
		self.targetID = targetID
		self.profileID = profileID
		self.importedAt = importedAt
	}
}

// MARK: - Bundle, Preview, Progress & Results

struct ImportProfilePayload: Equatable, Sendable {
	let sourceProfileKey: String
	let sourceProfileDisplayName: String
	let targetProfileID: UUID
	var history: [ImportedHistoryEntry] = []
	var favicons: [ImportedFaviconEntry] = []
	var extensions: [ImportedExtensionEntry] = []
	var searchEngines: [ImportedSearchEngineEntry] = []
	var autofillAddresses: [ImportedAutofillAddress] = []
	var autofillCards: [ImportedAutofillCard] = []
	var passwords: [ImportedPasswordEntry] = []
	var cookies: [ImportedCookieEntry] = []
	var categoryFailures: [ImportCategory: ImportCategoryStatus] = [:]
	var warnings: [String] = []

	var hasData: Bool {
		!history.isEmpty || !favicons.isEmpty || !extensions.isEmpty
			|| !searchEngines.isEmpty || !autofillAddresses.isEmpty
			|| !autofillCards.isEmpty || !passwords.isEmpty || !cookies.isEmpty
	}

	func hasData(for selectedCategories: Set<ImportCategory>) -> Bool {
		(selectedCategories.contains(.history) && !history.isEmpty)
			|| (selectedCategories.contains(.favicons) && !favicons.isEmpty)
			|| (selectedCategories.contains(.extensions) && !extensions.isEmpty)
			|| (selectedCategories.contains(.searchEngines) && !searchEngines.isEmpty)
			|| (selectedCategories.contains(.autofill) && (!autofillAddresses.isEmpty || !autofillCards.isEmpty))
			|| (selectedCategories.contains(.passwords) && !passwords.isEmpty)
			|| (selectedCategories.contains(.cookies) && !cookies.isEmpty)
	}

	func nonEmptyCategories(in selectedCategories: Set<ImportCategory>) -> [ImportCategory] {
		var result: [ImportCategory] = []
		if selectedCategories.contains(.history) && !history.isEmpty { result.append(.history) }
		if selectedCategories.contains(.favicons) && !favicons.isEmpty { result.append(.favicons) }
		if selectedCategories.contains(.extensions) && !extensions.isEmpty { result.append(.extensions) }
		if selectedCategories.contains(.searchEngines) && !searchEngines.isEmpty { result.append(.searchEngines) }
		if selectedCategories.contains(.autofill) && (!autofillAddresses.isEmpty || !autofillCards.isEmpty) { result.append(.autofill) }
		if selectedCategories.contains(.passwords) && !passwords.isEmpty { result.append(.passwords) }
		if selectedCategories.contains(.cookies) && !cookies.isEmpty { result.append(.cookies) }
		return result
	}

	func itemCount(for selectedCategories: Set<ImportCategory>) -> Int {
		var total = 0
		if selectedCategories.contains(.history) { total += history.count }
		if selectedCategories.contains(.favicons) { total += favicons.count }
		if selectedCategories.contains(.extensions) { total += extensions.count }
		if selectedCategories.contains(.searchEngines) { total += searchEngines.count }
		if selectedCategories.contains(.autofill) { total += autofillAddresses.count + autofillCards.count }
		if selectedCategories.contains(.passwords) { total += passwords.count }
		if selectedCategories.contains(.cookies) { total += cookies.count }
		return total
	}

	mutating func clearSensitiveData() {
		for index in passwords.indices {
			passwords[index].password = ""
		}
		passwords.removeAll()
		for index in cookies.indices {
			cookies[index].value = ""
		}
		cookies.removeAll()
		for index in autofillCards.indices {
			autofillCards[index].cardNumber = ""
		}
		autofillCards.removeAll()
	}
}

struct ImportBundle: Equatable, Sendable {
	var profiles: [ProfileRecord] = []
	var spaces: [SpaceRecord] = []
	var updatedSpaces: [SpaceRecord] = []
	var replacedSpaceIDs: Set<UUID> = []
	var removedDuplicateItemIDs: Set<UUID> = []
	var items: [SidebarItemRecord] = []
	var splitGroups: [SplitGroupRecord] = []
	var collapsedPinnedSpaceIDs: Set<UUID> = []
	var activeSpaceID: UUID?
	var activeItemIDBySpaceID: [UUID: UUID] = [:]
	var archives: [ArchiveRecord] = []
	var provenance: [ImportProvenanceRecord] = []
	var profilePayloads: [ImportProfilePayload] = []
	var warnings: [String] = []
	var blockedCategories: [ImportCategory: ImportAccessStatus] = [:]
	var duplicateItemsSkipped: Int = 0

	var summary: ImportSummary {
		ImportSummary.from(
			profiles: profiles,
			spaces: spaces,
			items: items,
			splitGroups: splitGroups
		)
	}

	mutating func clearSensitiveData() {
		for index in profilePayloads.indices {
			profilePayloads[index].clearSensitiveData()
		}
	}
}

struct ImportCategoryCounts: Equatable, Sendable {
	var profiles: Int = 0
	var spaces: Int = 0
	var favorites: Int = 0
	var pinnedTabs: Int = 0
	var folders: Int = 0
	var todayTabs: Int = 0
	var splitGroups: Int = 0
	var archivedTabs: Int = 0
	var history: Int = 0
	var favicons: Int = 0
	var extensions: Int = 0
	var searchEngines: Int = 0
	var autofillAddresses: Int = 0
	var autofillCards: Int = 0
	var passwords: Int = 0
	var cookies: Int = 0
}

struct ImportPreviewSummary: Equatable, Sendable {
	let browser: ImportBrowserKind
	let counts: ImportCategoryCounts
	let profileCounts: [String: ImportCategoryCounts]
	let duplicateItemsSkipped: Int
	let blockedCategories: [ImportCategory: ImportAccessStatus]
	let warnings: [String]
	let requiresKeychainAuthorization: Bool
}

enum ImportCategoryStatus: Equatable, Sendable {
	case pending
	case inProgress(completed: Int, total: Int)
	case completed(imported: Int, skipped: Int, failed: Int)
	case skipped(reason: String)
	case blocked(ImportAccessStatus)
	case keychainDenied(String)
	case failed(String)
	case cancelled

	var isTerminal: Bool {
		switch self {
		case .pending, .inProgress: return false
		default: return true
		}
	}
}

enum ImportPhase: String, Equatable, Sendable {
	case idle
	case discovering
	case previewing
	case readingSource
	case authorizingKeychain
	case persistingWorkspace
	case openingBackgroundProfile
	case importingBrowserData
	case closingBackgroundProfile
	case completed
	case cancelled
	case failed
}

struct ImportProgress: Equatable, Sendable {
	let phase: ImportPhase
	let currentCategory: ImportCategory?
	let currentProfileName: String?
	let overallFraction: Double
	let categoryStatuses: [ImportCategory: ImportCategoryStatus]
	let message: String
}

struct ImportResult: Equatable, Sendable {
	let summary: ImportSummary
	let counts: ImportCategoryCounts
	let categoryStatuses: [ImportCategory: ImportCategoryStatus]
	let duplicateItemsSkipped: Int
	let totalImported: Int
	let totalSkipped: Int
	let totalFailed: Int
	let warnings: [String]
	let cancelled: Bool
	let durationSeconds: TimeInterval
	let importedActiveSpaceID: UUID?
	let createdProfileIDs: [UUID]
}

struct ImportRequest: Equatable, Sendable {
	let browser: DiscoveredBrowser
	let selectedProfileIDs: Set<String>
	let selectedCategories: Set<ImportCategory>
	let mode: ImportMode
	let targetProfileID: UUID?
	let mapSafariBookmarksBarToPinned: Bool
	let activateImportedSpace: Bool

	init(
		browser: DiscoveredBrowser,
		selectedProfileIDs: Set<String>? = nil,
		selectedCategories: Set<ImportCategory> = ImportCategory.defaultWorkspaceCategories,
		mode: ImportMode = .mergeSkipDuplicates,
		targetProfileID: UUID? = nil,
		mapSafariBookmarksBarToPinned: Bool = true,
		activateImportedSpace: Bool = false
	) {
		self.browser = browser
		self.selectedProfileIDs = selectedProfileIDs ?? Set(browser.profiles.map(\.id))
		self.selectedCategories = selectedCategories
		self.mode = mode
		self.targetProfileID = targetProfileID
		self.mapSafariBookmarksBarToPinned = mapSafariBookmarksBarToPinned
		self.activateImportedSpace = activateImportedSpace
	}

	var selectedProfiles: [DiscoveredBrowserProfile] {
		browser.profiles.filter { selectedProfileIDs.contains($0.id) }
	}
}

// MARK: - Cancellation Token

final class ImportCancellationToken: @unchecked Sendable {
	private let lock = NSLock()
	private var cancelled = false
	private var handlers: [UInt64: () -> Void] = [:]
	private var nextHandlerID: UInt64 = 1

	var isCancelled: Bool {
		lock.lock()
		defer { lock.unlock() }
		return cancelled
	}

	@discardableResult
	func onCancel(_ handler: @escaping () -> Void) -> UInt64 {
		lock.lock()
		if cancelled {
			lock.unlock()
			handler()
			return 0
		}
		let id = nextHandlerID
		nextHandlerID &+= 1
		if nextHandlerID == 0 {
			nextHandlerID = 1
		}
		handlers[id] = handler
		lock.unlock()
		return id
	}

	func removeHandler(_ id: UInt64) {
		guard id != 0 else { return }
		lock.lock()
		handlers.removeValue(forKey: id)
		lock.unlock()
	}

	func cancel() {
		lock.lock()
		guard !cancelled else {
			lock.unlock()
			return
		}
		cancelled = true
		let toInvoke = Array(handlers.values)
		handlers.removeAll()
		lock.unlock()
		for handler in toInvoke {
			handler()
		}
	}

	func throwIfCancelled() throws {
		if isCancelled {
			throw CancellationError()
		}
	}
}

// MARK: - Epoch & URL Helpers

enum ImportTimeConverter {
	/// Seconds between 1601-01-01 (Windows/WebKit epoch) and 1970-01-01 (Unix epoch).
	static let webkitToUnixEpochSeconds: Int64 = 11_644_473_600
	static let webkitToUnixEpochMicros: Int64 = 11_644_473_600_000_000
	/// Seconds between 1970-01-01 (Unix epoch) and 2001-01-01 (Cocoa/CoreData reference date).
	static let cocoaToUnixEpochSeconds: TimeInterval = 978_307_200.0

	static func unixMicrosFromWebKitMicros(_ webkitMicros: Int64) -> Int64 {
		guard webkitMicros > webkitToUnixEpochMicros else { return 0 }
		return webkitMicros - webkitToUnixEpochMicros
	}

	static func dateFromWebKitMicros(_ webkitMicros: Int64) -> Date? {
		let unixMicros = unixMicrosFromWebKitMicros(webkitMicros)
		guard unixMicros > 0 else { return nil }
		return Date(timeIntervalSince1970: Double(unixMicros) / 1_000_000.0)
	}

	static func dateFromWebKitRaw(_ raw: Any?) -> Date? {
		let micros: Int64?
		if let str = raw as? String, let parsed = Int64(str) {
			micros = parsed
		} else if let num = raw as? Int64 {
			micros = num
		} else if let num = raw as? Double, num.isFinite {
			micros = Int64(num)
		} else if let num = raw as? Int {
			micros = Int64(num)
		} else {
			micros = nil
		}
		guard let micros, micros > 0 else { return nil }
		return dateFromWebKitMicros(micros)
	}

	static func unixMicrosFromCocoaSeconds(_ cocoaSeconds: TimeInterval) -> Int64 {
		guard cocoaSeconds.isFinite, cocoaSeconds != 0 else { return 0 }
		let unixSeconds = cocoaSeconds + cocoaToUnixEpochSeconds
		guard unixSeconds > 0 else { return 0 }
		return Int64((unixSeconds * 1_000_000.0).rounded())
	}

	static func dateFromCocoaSeconds(_ cocoaSeconds: TimeInterval) -> Date? {
		guard cocoaSeconds.isFinite, cocoaSeconds > -cocoaToUnixEpochSeconds else { return nil }
		return Date(timeIntervalSinceReferenceDate: cocoaSeconds)
	}
}

enum ImportURLNormalizer {
	static func canonicalKey(_ raw: String?) -> String? {
		guard let normalized = SidebarItemRecord.normalizedURLForComparison(raw) else {
			return nil
		}
		guard var components = URLComponents(string: normalized) else {
			return normalized
		}
		components.fragment = nil
		if components.path.count > 1 && components.path.hasSuffix("/") {
			components.path = String(components.path.dropLast())
		}
		if let queryItems = components.queryItems, queryItems.isEmpty {
			components.queryItems = nil
		}
		return components.string ?? normalized
	}

	/// Aggressive URL equivalence key for Favorites deduplication so equivalent
	/// starter and imported sites (e.g. `https://www.google.com/` vs `https://google.com`
	/// vs `http://www.google.com/`) never create duplicate Favorite tiles.
	static func favoriteComparisonKey(_ raw: String?) -> String? {
		guard let normalized = canonicalKey(raw) else { return nil }
		guard var components = URLComponents(string: normalized) else {
			return normalized
		}
		if components.scheme == "http" {
			components.scheme = "https"
		}
		if let host = components.host?.lowercased(), host.hasPrefix("www."), host.count > 4 {
			components.host = String(host.dropFirst(4))
		}
		if components.path == "/" {
			components.path = ""
		}
		return components.string ?? normalized
	}

	static func isValidChromeExtensionID(_ id: String) -> Bool {
		guard id.utf8.count == 32 else { return false }
		return id.utf8.allSatisfy { byte in
			byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "p")
		}
	}

	static func isImportableWebURL(_ raw: String?) -> Bool {
		guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !trimmed.isEmpty,
		      let url = URL(string: trimmed),
		      let scheme = url.scheme?.lowercased() else {
			return false
		}
		return scheme == "http" || scheme == "https" || scheme == "file" || scheme == "ftp"
	}

	static func isAllowedChromeWebstoreUpdateURL(_ raw: String?) -> Bool {
		guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !trimmed.isEmpty,
		      let components = URLComponents(string: trimmed),
		      components.scheme?.lowercased() == "https",
		      components.user == nil,
		      components.password == nil,
		      components.fragment == nil,
		      let host = components.host?.lowercased(),
		      host == "clients2.google.com",
		      components.path == "/service/update2/crx" else {
			return false
		}
		if let port = components.port, port != 443 {
			return false
		}
		return true
	}
}
