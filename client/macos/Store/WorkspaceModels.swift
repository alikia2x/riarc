import Foundation

struct ThemeColorRGBA: Codable, Equatable, Sendable {
	var red: Double
	var green: Double
	var blue: Double
	var alpha: Double

	private static func clampChannel(_ value: Double) -> Double {
		guard value.isFinite else { return 0.0 }
		return min(1.0, max(0.0, value))
	}

	init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
		self.red = Self.clampChannel(red)
		self.green = Self.clampChannel(green)
		self.blue = Self.clampChannel(blue)
		self.alpha = Self.clampChannel(alpha)
	}

	init?(hex: String) {
		let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
		let cleaned = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
		switch cleaned.count {
		case 6:
			guard let value = UInt32(cleaned, radix: 16) else { return nil }
			self.init(
				red: Double((value >> 16) & 0xFF) / 255.0,
				green: Double((value >> 8) & 0xFF) / 255.0,
				blue: Double(value & 0xFF) / 255.0,
				alpha: 1.0
			)
		case 8:
			guard let value = UInt32(cleaned, radix: 16) else { return nil }
			self.init(
				red: Double((value >> 24) & 0xFF) / 255.0,
				green: Double((value >> 16) & 0xFF) / 255.0,
				blue: Double((value >> 8) & 0xFF) / 255.0,
				alpha: Double(value & 0xFF) / 255.0
			)
		default:
			return nil
		}
	}

	var clamped: ThemeColorRGBA {
		ThemeColorRGBA(red: red, green: green, blue: blue, alpha: alpha)
	}

	var hexString: String {
		let r = Int((Self.clampChannel(red) * 255.0).rounded())
		let g = Int((Self.clampChannel(green) * 255.0).rounded())
		let b = Int((Self.clampChannel(blue) * 255.0).rounded())
		return String(format: "#%02X%02X%02X", r, g, b)
	}
}

struct SpaceTheme: Codable, Equatable, Sendable {
	enum Style: String, Codable, Equatable, Sendable {
		case `default`
		case solid
		case gradient
	}

	var style: Style
	var colors: [ThemeColorRGBA]
	var intensityFactor: Double
	var noiseFactor: Double
	var isVibrant: Bool
	var appearance: String?

	init(
		style: Style,
		colors: [ThemeColorRGBA],
		intensityFactor: Double = 0.7,
		noiseFactor: Double = 0.04,
		isVibrant: Bool = true,
		appearance: String? = nil
	) {
		self.style = style
		self.colors = colors
		self.intensityFactor = intensityFactor
		self.noiseFactor = noiseFactor
		self.isVibrant = isVibrant
		self.appearance = appearance
	}

	static let `default` = SpaceTheme(
		style: .default,
		colors: [],
		intensityFactor: 0.7,
		noiseFactor: 0.04,
		isVibrant: true,
		appearance: nil
	)

	static let ocean = SpaceTheme(
		style: .gradient,
		colors: [
			ThemeColorRGBA(red: 0.12, green: 0.34, blue: 0.62, alpha: 1.0),
			ThemeColorRGBA(red: 0.08, green: 0.56, blue: 0.68, alpha: 1.0)
		],
		intensityFactor: 0.75,
		noiseFactor: 0.04,
		isVibrant: true,
		appearance: nil
	)

	static let sunset = SpaceTheme(
		style: .gradient,
		colors: [
			ThemeColorRGBA(red: 0.85, green: 0.35, blue: 0.30, alpha: 1.0),
			ThemeColorRGBA(red: 0.92, green: 0.58, blue: 0.28, alpha: 1.0)
		],
		intensityFactor: 0.75,
		noiseFactor: 0.04,
		isVibrant: true,
		appearance: nil
	)

	static let forest = SpaceTheme(
		style: .gradient,
		colors: [
			ThemeColorRGBA(red: 0.13, green: 0.39, blue: 0.29, alpha: 1.0),
			ThemeColorRGBA(red: 0.24, green: 0.54, blue: 0.36, alpha: 1.0)
		],
		intensityFactor: 0.72,
		noiseFactor: 0.04,
		isVibrant: true,
		appearance: nil
	)

	static let slate = SpaceTheme(
		style: .solid,
		colors: [
			ThemeColorRGBA(red: 0.20, green: 0.23, blue: 0.28, alpha: 1.0)
		],
		intensityFactor: 0.65,
		noiseFactor: 0.03,
		isVibrant: true,
		appearance: "dark"
	)

	static let presets: [SpaceTheme] = [.default, .ocean, .sunset, .forest, .slate]
}

struct ProfileRecord: Identifiable, Codable, Equatable, Sendable {
	var id: UUID
	var engineKey: String
	var name: String
	var sortOrder: Int
	var createdAt: Date

	init(
		id: UUID = UUID(),
		engineKey: String,
		name: String,
		sortOrder: Int = 0,
		createdAt: Date = Date()
	) {
		self.id = id
		self.engineKey = engineKey
		self.name = name
		self.sortOrder = sortOrder
		self.createdAt = createdAt
	}
}

struct SpaceRecord: Identifiable, Codable, Equatable, Sendable {
	var id: UUID
	var profileID: UUID
	var name: String
	var iconName: String
	var theme: SpaceTheme
	var sortOrder: Int
	var activeItemID: UUID?
	var createdAt: Date

	var icon: WorkspaceIcon {
		get { WorkspaceIconCodec.decode(iconName) }
		set { iconName = WorkspaceIconCodec.encode(newValue) }
	}

	init(
		id: UUID = UUID(),
		profileID: UUID,
		name: String,
		iconName: String = "",
		theme: SpaceTheme = .default,
		sortOrder: Int = 0,
		activeItemID: UUID? = nil,
		createdAt: Date = Date()
	) {
		self.id = id
		self.profileID = profileID
		self.name = name
		self.iconName = iconName
		self.theme = theme
		self.sortOrder = sortOrder
		self.activeItemID = activeItemID
		self.createdAt = createdAt
	}
}

enum AutoArchiveSchedule: String, Codable, CaseIterable, Equatable, Sendable {
	case never
	case twelveHours
	case twentyFourHours
	case sevenDays
	case thirtyDays

	var timeInterval: TimeInterval? {
		switch self {
		case .never:
			return nil
		case .twelveHours:
			return 12 * 3600
		case .twentyFourHours:
			return 24 * 3600
		case .sevenDays:
			return 7 * 24 * 3600
		case .thirtyDays:
			return 30 * 24 * 3600
		}
	}

	var displayName: String {
		switch self {
		case .never:
			return "Never"
		case .twelveHours:
			return "12 Hours"
		case .twentyFourHours:
			return "24 Hours"
		case .sevenDays:
			return "7 Days"
		case .thirtyDays:
			return "30 Days"
		}
	}
}

enum TabSleepSchedule: String, Codable, CaseIterable, Equatable, Sendable {
	case never
	case fifteenMinutes
	case thirtyMinutes
	case oneHour

	var timeInterval: TimeInterval? {
		switch self {
		case .never:
			return nil
		case .fifteenMinutes:
			return 15 * 60
		case .thirtyMinutes:
			return 30 * 60
		case .oneHour:
			return 60 * 60
		}
	}

	var displayName: String {
		switch self {
		case .never:
			return "Never"
		case .fifteenMinutes:
			return "15 Minutes"
		case .thirtyMinutes:
			return "30 Minutes"
		case .oneHour:
			return "1 Hour"
		}
	}
}

struct TabExemptionFlags: Equatable, Sendable {
	var isActiveTab: Bool
	var isPlayingAudio: Bool
	var hasActiveDownload: Bool
	var isPictureInPicture: Bool
	var hasUnsavedDraft: Bool
	var hasOpenDevTools: Bool

	init(
		isActiveTab: Bool = false,
		isPlayingAudio: Bool = false,
		hasActiveDownload: Bool = false,
		isPictureInPicture: Bool = false,
		hasUnsavedDraft: Bool = false,
		hasOpenDevTools: Bool = false
	) {
		self.isActiveTab = isActiveTab
		self.isPlayingAudio = isPlayingAudio
		self.hasActiveDownload = hasActiveDownload
		self.isPictureInPicture = isPictureInPicture
		self.hasUnsavedDraft = hasUnsavedDraft
		self.hasOpenDevTools = hasOpenDevTools
	}

	var isProtected: Bool {
		isActiveTab
			|| isPlayingAudio
			|| hasActiveDownload
			|| isPictureInPicture
			|| hasUnsavedDraft
			|| hasOpenDevTools
	}

	var isProtectedFromClear: Bool {
		isPlayingAudio
			|| hasActiveDownload
			|| isPictureInPicture
			|| hasUnsavedDraft
			|| hasOpenDevTools
	}
}

struct SavedScrollPosition: Codable, Equatable, Sendable {
	var x: Double
	var y: Double

	init(x: Double = 0, y: Double = 0) {
		self.x = x
		self.y = y
	}
}

enum SplitOrientation: String, Codable, CaseIterable, Equatable, Sendable {
	case horizontal
	case vertical
}

struct SplitGroupRecord: Identifiable, Codable, Equatable, Sendable {
	static let maxPaneCount = 4
	static let minPaneRatio = 0.12
	static let minPaneWidth: CGFloat = 220

	static func minPaneRatio(forAvailableExtent extent: CGFloat, pairSum: Double = 1.0) -> Double {
		let fallback = min(minPaneRatio, pairSum * 0.45)
		guard extent.isFinite, extent > 0 else { return fallback }
		let pixelFloorRatio = Double(minPaneWidth / extent)
		return min(max(fallback, pixelFloorRatio), pairSum * 0.45)
	}

	var id: UUID
	var profileID: UUID
	var spaceID: UUID?
	var ratios: [Double]
	var orientation: SplitOrientation
	var createdAt: Date

	private enum CodingKeys: String, CodingKey {
		case id
		case profileID
		case spaceID
		case ratios
		case orientation
		case createdAt
	}

	init(
		id: UUID = UUID(),
		profileID: UUID,
		spaceID: UUID? = nil,
		ratios: [Double] = [0.5, 0.5],
		orientation: SplitOrientation = .horizontal,
		createdAt: Date = Date()
	) {
		self.id = id
		self.profileID = profileID
		self.spaceID = spaceID
		self.ratios = Self.normalizedRatios(ratios, count: max(2, min(Self.maxPaneCount, ratios.count)))
		self.orientation = orientation
		self.createdAt = createdAt
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let id = try container.decode(UUID.self, forKey: .id)
		let profileID = try container.decode(UUID.self, forKey: .profileID)
		let spaceID = try container.decodeIfPresent(UUID.self, forKey: .spaceID)
		let ratios = try container.decode([Double].self, forKey: .ratios)
		let orientation = try container.decodeIfPresent(SplitOrientation.self, forKey: .orientation) ?? .horizontal
		let createdAt = try container.decode(Date.self, forKey: .createdAt)
		self.init(
			id: id,
			profileID: profileID,
			spaceID: spaceID,
			ratios: ratios,
			orientation: orientation,
			createdAt: createdAt
		)
	}

	static func equalRatios(count: Int) -> [Double] {
		let clampedCount = max(1, min(maxPaneCount, count))
		let value = 1.0 / Double(clampedCount)
		return Array(repeating: value, count: clampedCount)
	}

	static func normalizedRatios(_ raw: [Double], count: Int) -> [Double] {
		let targetCount = max(1, min(maxPaneCount, count))
		guard raw.count == targetCount else {
			return equalRatios(count: targetCount)
		}
		let sanitized = raw.map { value -> Double in
			guard value.isFinite, value > 0 else { return 0 }
			return value
		}
		let total = sanitized.reduce(0, +)
		guard total > 0 else {
			return equalRatios(count: targetCount)
		}
		let floorRatio = min(minPaneRatio, 1.0 / Double(targetCount))
		let clamped = sanitized.map { max(floorRatio, $0 / total) }
		let clampedTotal = clamped.reduce(0, +)
		guard clampedTotal > 0 else {
			return equalRatios(count: targetCount)
		}
		return clamped.map { $0 / clampedTotal }
	}
}

enum SidebarSection: String, Codable, Equatable, Sendable {
	case favorite
	case pinned
	case today
}

enum SidebarItemKind: String, Codable, Equatable, Sendable {
	case tab
	case folder
}

struct SidebarItemRecord: Identifiable, Codable, Equatable, Sendable {
	var id: UUID
	var profileID: UUID
	var spaceID: UUID?
	var parentFolderID: UUID?
	var section: SidebarSection
	var kind: SidebarItemKind
	var title: String
	var customTitle: String?
	var anchorURL: String?
	var currentURL: String?
	var iconName: String?
	var colorTintHex: String?
	var isCollapsed: Bool
	var isUnread: Bool
	var badgeText: String?
	var sortOrder: Int
	var createdAt: Date
	var lastActiveAt: Date?
	var savedScrollX: Double?
	var savedScrollY: Double?
	var isSleeping: Bool
	var splitGroupID: UUID?
	var splitOrder: Int?
	var isMuted: Bool

	init(
		id: UUID = UUID(),
		profileID: UUID,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		section: SidebarSection,
		kind: SidebarItemKind,
		title: String,
		customTitle: String? = nil,
		anchorURL: String? = nil,
		currentURL: String? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil,
		isCollapsed: Bool = false,
		isUnread: Bool = false,
		badgeText: String? = nil,
		sortOrder: Int = 0,
		createdAt: Date = Date(),
		lastActiveAt: Date? = nil,
		savedScrollX: Double? = nil,
		savedScrollY: Double? = nil,
		isSleeping: Bool = false,
		splitGroupID: UUID? = nil,
		splitOrder: Int? = nil,
		isMuted: Bool = false
	) {
		self.id = id
		self.profileID = profileID
		self.spaceID = spaceID
		self.parentFolderID = parentFolderID
		self.section = section
		self.kind = kind
		self.title = title
		self.customTitle = customTitle
		self.anchorURL = anchorURL
		self.currentURL = currentURL
		self.iconName = iconName
		self.colorTintHex = colorTintHex
		self.isCollapsed = isCollapsed
		self.isUnread = isUnread
		self.badgeText = badgeText
		self.sortOrder = sortOrder
		self.createdAt = createdAt
		self.lastActiveAt = lastActiveAt
		self.savedScrollX = savedScrollX
		self.savedScrollY = savedScrollY
		self.isSleeping = isSleeping
		self.splitGroupID = splitGroupID
		self.splitOrder = splitOrder
		self.isMuted = isMuted
	}

	var savedScrollPosition: SavedScrollPosition? {
		guard let savedScrollX, let savedScrollY else { return nil }
		return SavedScrollPosition(x: savedScrollX, y: savedScrollY)
	}

	var icon: WorkspaceIcon {
		get { WorkspaceIconCodec.decode(iconName ?? "") }
		set {
			let encoded = WorkspaceIconCodec.encode(newValue)
			iconName = encoded.isEmpty ? nil : encoded
		}
	}

	var displayTitle: String {
		if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return customTitle
		}
		return title
	}

	var effectiveURL: String? {
		if let currentURL, !currentURL.isEmpty {
			return currentURL
		}
		return anchorURL
	}

	var isAwayFromAnchor: Bool {
		guard kind == .tab, section == .favorite || section == .pinned else {
			return false
		}
		guard let anchor = Self.normalizedURLForComparison(anchorURL),
		      let current = Self.normalizedURLForComparison(currentURL) else {
			return false
		}
		return anchor != current
	}

	static func normalizedURLForComparison(_ raw: String?) -> String? {
		guard let raw else { return nil }
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		guard var components = URLComponents(string: trimmed), components.scheme != nil else {
			return trimmed
		}
		components.scheme = components.scheme?.lowercased()
		components.host = components.host?.lowercased()
		if components.host != nil && components.path.isEmpty {
			components.path = "/"
		}
		if (components.scheme == "http" && components.port == 80)
			|| (components.scheme == "https" && components.port == 443) {
			components.port = nil
		}
		return components.string ?? trimmed
	}
}

enum ArchiveReason: String, Codable, Equatable, Sendable {
	case closed
	case autoArchived
	case cleared
}

struct ArchiveRecord: Identifiable, Codable, Equatable, Sendable {
	var id: UUID
	var profileID: UUID
	var spaceID: UUID?
	var url: String
	var title: String
	var reason: ArchiveReason
	var originalSection: SidebarSection
	var originalParentFolderID: UUID?
	var originalFolderTitle: String?
	var originalSortOrder: Int?
	var archivedAt: Date

	init(
		id: UUID = UUID(),
		profileID: UUID,
		spaceID: UUID? = nil,
		url: String,
		title: String,
		reason: ArchiveReason,
		originalSection: SidebarSection = .today,
		originalParentFolderID: UUID? = nil,
		originalFolderTitle: String? = nil,
		originalSortOrder: Int? = nil,
		archivedAt: Date = Date()
	) {
		self.id = id
		self.profileID = profileID
		self.spaceID = spaceID
		self.url = url
		self.title = title
		self.reason = reason
		self.originalSection = originalSection
		self.originalParentFolderID = originalParentFolderID
		self.originalFolderTitle = originalFolderTitle
		self.originalSortOrder = originalSortOrder
		self.archivedAt = archivedAt
	}
}

enum DownloadState: String, Codable, Equatable, Sendable {
	case inProgress
	case completed
	case cancelled
	case failed
}

struct DownloadRecord: Identifiable, Equatable, Sendable {
	var id: UUID
	var sdkDownloadID: UInt64?
	var profileID: UUID
	var fileName: String
	var targetPath: String
	var mimeType: String
	var sourceURL: String
	var receivedBytes: Int64
	var totalBytes: Int64
	var state: DownloadState
	var isPaused: Bool
	var startedAt: Date
	var updatedAt: Date

	init(
		id: UUID = UUID(),
		sdkDownloadID: UInt64? = nil,
		profileID: UUID,
		fileName: String,
		targetPath: String = "",
		mimeType: String = "",
		sourceURL: String = "",
		receivedBytes: Int64 = 0,
		totalBytes: Int64 = 0,
		state: DownloadState = .inProgress,
		isPaused: Bool = false,
		startedAt: Date = Date(),
		updatedAt: Date = Date()
	) {
		self.id = id
		self.sdkDownloadID = sdkDownloadID
		self.profileID = profileID
		self.fileName = fileName
		self.targetPath = targetPath
		self.mimeType = mimeType
		self.sourceURL = sourceURL
		self.receivedBytes = receivedBytes
		self.totalBytes = totalBytes
		self.state = state
		self.isPaused = isPaused
		self.startedAt = startedAt
		self.updatedAt = updatedAt
	}

	var progressFraction: Double? {
		guard totalBytes > 0 else { return nil }
		return min(1.0, max(0.0, Double(receivedBytes) / Double(totalBytes)))
	}

	var completedFileURL: URL? {
		guard state == .completed, !targetPath.isEmpty else {
			return nil
		}
		return URL(fileURLWithPath: targetPath)
	}

	var finderDragURL: URL? {
		guard let url = completedFileURL,
		      FileManager.default.fileExists(atPath: url.path) else {
			return nil
		}
		return url
	}

	/// Bounds per-profile downloads for in-memory snapshots while guaranteeing
	/// active `.inProgress` downloads are never evicted regardless of count or age.
	static func boundedForSnapshot(_ records: [DownloadRecord], limit: Int) -> [DownloadRecord] {
		let sorted = records.sorted {
			if $0.updatedAt != $1.updatedAt {
				return $0.updatedAt > $1.updatedAt
			}
			return $0.id.uuidString < $1.id.uuidString
		}
		guard sorted.count > limit else { return sorted }
		let active = sorted.filter { $0.state == .inProgress }
		let remainingBudget = max(0, limit - active.count)
		let inactive = sorted.filter { $0.state != .inProgress }.prefix(remainingBudget)
		return (active + inactive).sorted {
			if $0.updatedAt != $1.updatedAt {
				return $0.updatedAt > $1.updatedAt
			}
			return $0.id.uuidString < $1.id.uuidString
		}
	}
}

struct WorkspacePatchSlice: Equatable, Sendable {
	var spaces: [SpaceRecord]
	var items: [SidebarItemRecord]
	var splitGroups: [SplitGroupRecord]
	var archives: [ArchiveRecord]
	var activeSpaceID: UUID?
	var hasActiveSpaceChange: Bool
	var collapsedPinnedSpaceIDs: Set<UUID>?

	init(
		spaces: [SpaceRecord] = [],
		items: [SidebarItemRecord] = [],
		splitGroups: [SplitGroupRecord] = [],
		archives: [ArchiveRecord] = [],
		activeSpaceID: UUID? = nil,
		hasActiveSpaceChange: Bool = false,
		collapsedPinnedSpaceIDs: Set<UUID>? = nil
	) {
		self.spaces = spaces
		self.items = items
		self.splitGroups = splitGroups
		self.archives = archives
		self.activeSpaceID = activeSpaceID
		self.hasActiveSpaceChange = hasActiveSpaceChange
		self.collapsedPinnedSpaceIDs = collapsedPinnedSpaceIDs
	}

	var isEmpty: Bool {
		spaces.isEmpty
			&& items.isEmpty
			&& splitGroups.isEmpty
			&& archives.isEmpty
			&& !hasActiveSpaceChange
			&& collapsedPinnedSpaceIDs == nil
	}

	var referencedProfileIDs: Set<UUID> {
		var result: Set<UUID> = []
		for space in spaces { result.insert(space.profileID) }
		for item in items { result.insert(item.profileID) }
		for group in splitGroups { result.insert(group.profileID) }
		for archive in archives { result.insert(archive.profileID) }
		return result
	}
}

struct SitePermissionRecord: Identifiable, Equatable, Sendable {
	var profileID: UUID
	var origin: String
	var permissionType: Int32
	var decision: Int32
	var updatedAt: Date

	var id: String {
		"\(profileID.uuidString):\(origin):\(permissionType)"
	}

	init(
		profileID: UUID,
		origin: String,
		permissionType: Int32,
		decision: Int32,
		updatedAt: Date = Date()
	) {
		self.profileID = profileID
		self.origin = origin
		self.permissionType = permissionType
		self.decision = decision
		self.updatedAt = updatedAt
	}
}

struct WorkspaceSnapshot: Equatable, Sendable {
	var profiles: [ProfileRecord]
	var spaces: [SpaceRecord]
	var items: [SidebarItemRecord]
	var splitGroups: [SplitGroupRecord]
	var activeSpaceID: UUID?
	var collapsedPinnedSpaceIDs: Set<UUID>
	var autoArchiveSchedule: AutoArchiveSchedule
	var tabSleepSchedule: TabSleepSchedule

	init(
		profiles: [ProfileRecord] = [],
		spaces: [SpaceRecord] = [],
		items: [SidebarItemRecord] = [],
		splitGroups: [SplitGroupRecord] = [],
		activeSpaceID: UUID? = nil,
		collapsedPinnedSpaceIDs: Set<UUID> = [],
		autoArchiveSchedule: AutoArchiveSchedule = .twelveHours,
		tabSleepSchedule: TabSleepSchedule = .thirtyMinutes
	) {
		self.profiles = profiles
		self.spaces = spaces
		self.items = items
		self.splitGroups = splitGroups
		self.activeSpaceID = activeSpaceID
		self.collapsedPinnedSpaceIDs = collapsedPinnedSpaceIDs
		self.autoArchiveSchedule = autoArchiveSchedule
		self.tabSleepSchedule = tabSleepSchedule
	}
}

enum WorkspaceStoragePath {
	static let defaultProductDirName = "RiArc"

	static func explicitUserDataDir(arguments: [String] = CommandLine.arguments) -> String? {
		var userDataDir: String?
		var index = 1
		while index < arguments.count {
			let arg = arguments[index]
			if arg.hasPrefix("--user-data-dir=") {
				let value = String(arg.dropFirst("--user-data-dir=".count))
				if !value.isEmpty {
					userDataDir = value
				}
			} else if arg == "--user-data-dir", index + 1 < arguments.count {
				let value = arguments[index + 1]
				if !value.isEmpty {
					userDataDir = value
				}
				index += 1
			}
			index += 1
		}
		return userDataDir
	}

	static func resolveUserDataDirectoryURL(
		arguments: [String] = CommandLine.arguments,
		infoDictionary: [String: Any]? = Bundle.main.infoDictionary
	) -> URL {
		if let userDataDir = explicitUserDataDir(arguments: arguments) {
			let expanded = (userDataDir as NSString).expandingTildeInPath
			return URL(fileURLWithPath: expanded, isDirectory: true)
		}

		let appSupport = FileManager.default.urls(
			for: .applicationSupportDirectory,
			in: .userDomainMask
		).first ?? FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent("Library/Application Support", isDirectory: true)

		let configuredName = (infoDictionary?["CrProductDirName"] as? String)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let productDirName = configuredName.flatMap { $0.isEmpty ? nil : $0 } ?? defaultProductDirName

		return appSupport.appendingPathComponent(productDirName, isDirectory: true)
	}

	static func resolveDatabaseURL(
		arguments: [String] = CommandLine.arguments,
		infoDictionary: [String: Any]? = Bundle.main.infoDictionary
	) -> URL {
		resolveUserDataDirectoryURL(arguments: arguments, infoDictionary: infoDictionary)
			.appendingPathComponent("workspace.sqlite", isDirectory: false)
	}
}

enum ProfileKeySanitizer {
	static let maxLength = 64

	static func isValid(_ key: String) -> Bool {
		guard !key.isEmpty, key.utf8.count <= maxLength else {
			return false
		}
		return key.unicodeScalars.allSatisfy(isAllowedScalar)
	}

	static func sanitize(_ raw: String, existingKeys: Set<String>) -> String {
		var sanitized = ""
		var pendingSeparator = false

		for scalar in raw.unicodeScalars {
			if isAllowedScalar(scalar) {
				if pendingSeparator && !sanitized.isEmpty {
					sanitized.append("-")
				}
				sanitized.unicodeScalars.append(scalar)
				pendingSeparator = false
			} else if !sanitized.isEmpty {
				pendingSeparator = true
			}
		}

		while sanitized.last == "-" {
			sanitized.removeLast()
		}

		let base = sanitized.isEmpty ? "profile" : String(sanitized.prefix(maxLength))
		if !existingKeys.contains(base) {
			return base
		}

		var suffixIndex = 2
		while true {
			let suffix = "-\(suffixIndex)"
			let maxBaseLength = max(1, maxLength - suffix.count)
			let candidate = String(base.prefix(maxBaseLength)) + suffix
			if !existingKeys.contains(candidate) {
				return candidate
			}
			suffixIndex += 1
		}
	}

	private static func isAllowedScalar(_ scalar: UnicodeScalar) -> Bool {
		let value = scalar.value
		return (value >= 0x41 && value <= 0x5A) // A-Z
			|| (value >= 0x61 && value <= 0x7A) // a-z
			|| (value >= 0x30 && value <= 0x39) // 0-9
			|| value == 0x5F // _
			|| value == 0x2D // -
	}
}
