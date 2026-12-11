import Foundation

struct ThemeColorRGBA: Codable, Equatable, Sendable {
	var red: Double
	var green: Double
	var blue: Double
	var alpha: Double

	init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
		self.red = red
		self.green = green
		self.blue = blue
		self.alpha = alpha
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

	init(
		id: UUID = UUID(),
		profileID: UUID,
		name: String,
		iconName: String = "sparkles",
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
		lastActiveAt: Date? = nil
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
	var originalParentFolderID: UUID?
	var originalSortOrder: Int?
	var archivedAt: Date

	init(
		id: UUID = UUID(),
		profileID: UUID,
		spaceID: UUID? = nil,
		url: String,
		title: String,
		reason: ArchiveReason,
		originalParentFolderID: UUID? = nil,
		originalSortOrder: Int? = nil,
		archivedAt: Date = Date()
	) {
		self.id = id
		self.profileID = profileID
		self.spaceID = spaceID
		self.url = url
		self.title = title
		self.reason = reason
		self.originalParentFolderID = originalParentFolderID
		self.originalSortOrder = originalSortOrder
		self.archivedAt = archivedAt
	}
}

struct ImportedBoostRecord: Identifiable, Codable, Equatable, Sendable {
	var id: UUID
	var profileID: UUID?
	var hostPattern: String
	var name: String
	var css: String?
	var js: String?
	var isEnabled: Bool
	var createdAt: Date

	init(
		id: UUID = UUID(),
		profileID: UUID? = nil,
		hostPattern: String,
		name: String,
		css: String? = nil,
		js: String? = nil,
		isEnabled: Bool = true,
		createdAt: Date = Date()
	) {
		self.id = id
		self.profileID = profileID
		self.hostPattern = hostPattern
		self.name = name
		self.css = css
		self.js = js
		self.isEnabled = isEnabled
		self.createdAt = createdAt
	}
}

struct WorkspaceSnapshot: Equatable, Sendable {
	var profiles: [ProfileRecord]
	var spaces: [SpaceRecord]
	var items: [SidebarItemRecord]
	var archives: [ArchiveRecord]
	var boosts: [ImportedBoostRecord]
	var activeSpaceID: UUID?

	init(
		profiles: [ProfileRecord] = [],
		spaces: [SpaceRecord] = [],
		items: [SidebarItemRecord] = [],
		archives: [ArchiveRecord] = [],
		boosts: [ImportedBoostRecord] = [],
		activeSpaceID: UUID? = nil
	) {
		self.profiles = profiles
		self.spaces = spaces
		self.items = items
		self.archives = archives
		self.boosts = boosts
		self.activeSpaceID = activeSpaceID
	}
}

enum WorkspaceStoragePath {
	static func resolveDatabaseURL(arguments: [String] = CommandLine.arguments) -> URL {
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

		if let userDataDir {
			let expanded = (userDataDir as NSString).expandingTildeInPath
			return URL(fileURLWithPath: expanded, isDirectory: true)
				.appendingPathComponent("workspace.sqlite", isDirectory: false)
		}

		let appSupport = FileManager.default.urls(
			for: .applicationSupportDirectory,
			in: .userDomainMask
		).first ?? FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent("Library/Application Support", isDirectory: true)

		return appSupport
			.appendingPathComponent("RiArc", isDirectory: true)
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
