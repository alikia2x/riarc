import Foundation

struct ImportSummary: Equatable, Sendable {
	var profilesCount: Int
	var spacesCount: Int
	var favoritesCount: Int
	var pinnedTabsCount: Int
	var foldersCount: Int
	var todayTabsCount: Int
	var boostsCount: Int
	var splitGroupsCount: Int

	init(
		profilesCount: Int,
		spacesCount: Int,
		favoritesCount: Int,
		pinnedTabsCount: Int,
		foldersCount: Int,
		todayTabsCount: Int,
		boostsCount: Int,
		splitGroupsCount: Int = 0
	) {
		self.profilesCount = profilesCount
		self.spacesCount = spacesCount
		self.favoritesCount = favoritesCount
		self.pinnedTabsCount = pinnedTabsCount
		self.foldersCount = foldersCount
		self.todayTabsCount = todayTabsCount
		self.boostsCount = boostsCount
		self.splitGroupsCount = splitGroupsCount
	}

	static func from(
		profiles: [ProfileRecord],
		spaces: [SpaceRecord],
		items: [SidebarItemRecord],
		splitGroups: [SplitGroupRecord] = [],
		boosts: [ImportedBoostRecord]
	) -> ImportSummary {
		ImportSummary(
			profilesCount: profiles.count,
			spacesCount: spaces.count,
			favoritesCount: items.filter { $0.section == .favorite && $0.kind == .tab }.count,
			pinnedTabsCount: items.filter { $0.section == .pinned && $0.kind == .tab }.count,
			foldersCount: items.filter { $0.kind == .folder }.count,
			todayTabsCount: items.filter { $0.section == .today && $0.kind == .tab }.count,
			boostsCount: boosts.count,
			splitGroupsCount: splitGroups.count
		)
	}
}

struct WorkspaceImportPlan: Equatable, Sendable {
	var profiles: [ProfileRecord]
	var spaces: [SpaceRecord]
	var items: [SidebarItemRecord]
	var splitGroups: [SplitGroupRecord]
	var boosts: [ImportedBoostRecord]
	var activeSpaceID: UUID?
	var summary: ImportSummary

	init(
		profiles: [ProfileRecord],
		spaces: [SpaceRecord],
		items: [SidebarItemRecord],
		splitGroups: [SplitGroupRecord] = [],
		boosts: [ImportedBoostRecord],
		activeSpaceID: UUID?
	) {
		self.profiles = profiles
		self.spaces = spaces
		self.items = items
		self.splitGroups = splitGroups
		self.boosts = boosts
		self.activeSpaceID = activeSpaceID
		self.summary = ImportSummary.from(
			profiles: profiles,
			spaces: spaces,
			items: items,
			splitGroups: splitGroups,
			boosts: boosts
		)
	}
}

enum WorkspaceImporterError: Error, LocalizedError, Equatable {
	case fileNotFound(URL)
	case malformedData(String)
	case unsupportedFormat(String)
	case emptyImport(ImportSource)

	var errorDescription: String? {
		switch self {
		case let .fileNotFound(url):
			return "Import source not found at \(url.path)."
		case let .malformedData(detail):
			return "Malformed import data: \(detail)"
		case let .unsupportedFormat(detail):
			return "Unsupported import format: \(detail)"
		case let .emptyImport(source):
			return "No spaces, bookmarks, or tabs found in \(source.displayName) import."
		}
	}
}

final class ProfileImportResolver {
	private var usedKeys: Set<String>
	private var existingByKey: [String: ProfileRecord]
	private var resolvedBySourceKey: [String: ProfileRecord] = [:]
	private(set) var createdProfiles: [ProfileRecord] = []
	private var nextSortOrder: Int
	private var nextFavoriteSortOrderByProfileID: [UUID: Int]

	init(
		existingProfileKeys: Set<String>,
		existingProfiles: [ProfileRecord],
		baseFavoriteSortOrderByProfileID: [UUID: Int] = [:]
	) {
		var keys = existingProfileKeys
		var byKey: [String: ProfileRecord] = [:]
		for profile in existingProfiles {
			keys.insert(profile.engineKey)
			if byKey[profile.engineKey] == nil {
				byKey[profile.engineKey] = profile
			}
		}
		self.usedKeys = keys
		self.existingByKey = byKey
		self.nextSortOrder = (existingProfiles.map(\.sortOrder).max() ?? -1) + 1
		self.nextFavoriteSortOrderByProfileID = baseFavoriteSortOrderByProfileID
	}

	func resolve(sourceKey: String, preferredEngineKey: String, displayName: String) -> ProfileRecord {
		if let cached = resolvedBySourceKey[sourceKey] {
			return cached
		}

		if let existing = matchingExistingProfile(for: preferredEngineKey) {
			resolvedBySourceKey[sourceKey] = existing
			return existing
		}

		let resolvedKey: String
		if ProfileKeySanitizer.isValid(preferredEngineKey), !usedKeys.contains(preferredEngineKey) {
			resolvedKey = preferredEngineKey
		} else {
			resolvedKey = ProfileKeySanitizer.sanitize(preferredEngineKey, existingKeys: usedKeys)
		}

		usedKeys.insert(resolvedKey)
		let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
		let record = ProfileRecord(
			engineKey: resolvedKey,
			name: trimmedName.isEmpty ? resolvedKey : trimmedName,
			sortOrder: nextSortOrder
		)
		nextSortOrder += 1
		createdProfiles.append(record)
		resolvedBySourceKey[sourceKey] = record
		return record
	}

	func allocateFavoriteSortOrder(for profileID: UUID) -> Int {
		let order = nextFavoriteSortOrderByProfileID[profileID, default: 0]
		nextFavoriteSortOrderByProfileID[profileID] = order + 1
		return order
	}

	func filterCreatedProfiles(referencedBy spaces: [SpaceRecord], items: [SidebarItemRecord], boosts: [ImportedBoostRecord]) -> [ProfileRecord] {
		var referencedIDs: Set<UUID> = []
		for space in spaces {
			referencedIDs.insert(space.profileID)
		}
		for item in items {
			referencedIDs.insert(item.profileID)
		}
		for boost in boosts {
			if let profileID = boost.profileID {
				referencedIDs.insert(profileID)
			}
		}
		return createdProfiles.filter { referencedIDs.contains($0.id) }
	}

	private func matchingExistingProfile(for preferredEngineKey: String) -> ProfileRecord? {
		if let exact = existingByKey[preferredEngineKey] {
			return exact
		}
		if preferredEngineKey.caseInsensitiveCompare("default") == .orderedSame {
			if let defaultExact = existingByKey["default"] {
				return defaultExact
			}
			return existingByKey.values.first { $0.engineKey.caseInsensitiveCompare("default") == .orderedSame }
		}
		let sanitized = ProfileKeySanitizer.sanitize(preferredEngineKey, existingKeys: [])
		if let sanitizedMatch = existingByKey[sanitized] {
			return sanitizedMatch
		}
		return nil
	}
}

enum WorkspaceImporter {
	static func buildPlan(
		from url: URL,
		source: ImportSource,
		existingProfileKeys: Set<String> = [],
		existingProfiles: [ProfileRecord] = [],
		baseSortOrder: Int = 0,
		baseFavoriteSortOrderByProfileID: [UUID: Int] = [:]
	) throws -> WorkspaceImportPlan {
		let standardized = url.standardizedFileURL
		let resolver = ProfileImportResolver(
			existingProfileKeys: existingProfileKeys,
			existingProfiles: existingProfiles,
			baseFavoriteSortOrderByProfileID: baseFavoriteSortOrderByProfileID
		)

		let plan: WorkspaceImportPlan
		switch source {
		case .arc:
			plan = try ArcImporter.buildPlan(
				from: standardized,
				resolver: resolver,
				baseSortOrder: baseSortOrder
			)
		case .chrome:
			plan = try ChromeImporter.buildPlan(
				from: standardized,
				resolver: resolver,
				baseSortOrder: baseSortOrder
			)
		case .safari:
			plan = try SafariImporter.buildPlan(
				from: standardized,
				resolver: resolver,
				baseSortOrder: baseSortOrder
			)
		}

		if plan.spaces.isEmpty && plan.items.isEmpty && plan.boosts.isEmpty {
			throw WorkspaceImporterError.emptyImport(source)
		}
		return plan
	}

	static func resolveInput(_ url: URL) throws -> (url: URL, isDirectory: Bool) {
		let standardized = url.standardizedFileURL
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory) else {
			throw WorkspaceImporterError.fileNotFound(standardized)
		}
		return (standardized, isDirectory.boolValue)
	}

	static func normalizedURL(_ raw: String?) -> String? {
		guard let raw else { return nil }
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let parsed = URL(string: trimmed), parsed.scheme != nil {
			return trimmed
		}
		if trimmed.hasPrefix("/") {
			return URL(fileURLWithPath: trimmed).absoluteString
		}
		return trimmed
	}
}
