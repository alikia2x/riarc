import AppKit
import Foundation

enum OmnibarSurface: Equatable, Sendable {
	case commandBar
	case inlineURLBar
}

enum OmnibarEntry: Equatable {
	case omnibar(
		candidateID: UInt64,
		url: String,
		title: String,
		isSearch: Bool = false,
		isExtensionOmnibox: Bool = false
	)
	case archive(archiveID: UUID, url: String, title: String)
	case switchToTab(itemID: UUID, title: String, url: String)
	case action(command: BrowserCommand, title: String)
}

struct OmnibarBuiltInAction: Equatable {
	let command: BrowserCommand
	let title: String
	let symbol: String
	let keywords: [String]
}

struct OmnibarParsedCandidate: Equatable {
	let candidateID: UInt64
	let url: String
	let contents: String
	let description: String
	let fillIntoEdit: String
	let isDefault: Bool
	let isSearch: Bool
	let inlineAutocompletion: String?
	let category: CommandBarMatchCategory?
}

struct OmnibarRankedTabCandidate {
	let item: SidebarItemRecord
	let spaceName: String?
	let isLive: Bool
	let recencyDate: Date
	let matchTier: Int
}

struct OmnibarRankedSpaceMatch: Equatable {
	let space: SpaceRecord
	let oneBasedIndex: Int
	let score: Int
	let isStrongPrefix: Bool
}

struct OmnibarParsedSnapshotHeader {
	let session: ri_handle
	let requestID: UInt64
	let generation: UInt64
	let candidates: UnsafePointer<ri_omnibar_candidate>?
	let count: Int
	let done: Bool
	let structSize: Int
	let candidateStructSize: Int
}

/// Pure Omnibar ranking, URL classification, and C ABI snapshot decoding helpers.
enum OmnibarRanking {
	static func faviconKey(for url: String, itemProfileID: UUID, activeProfileID: UUID?) -> String? {
		guard let canonical = FaviconStore.canonicalURL(url) else { return nil }
		if let activeProfileID, itemProfileID != activeProfileID {
			return "profile:\(itemProfileID.uuidString):\(canonical)"
		}
		return canonical
	}

	static func isInitialActiveURLQuery(_ trimmed: String, activeURL: String?) -> Bool {
		guard !trimmed.isEmpty,
		      let activeURL,
		      !SidebarHeaderView.isBlankOrEmptyURL(activeURL) else {
			return false
		}
		if trimmed == activeURL { return true }
		if let q = FaviconStore.canonicalURL(trimmed), let a = FaviconStore.canonicalURL(activeURL) {
			return q == a
		}
		return false
	}

	static func shouldSkipDuplicateSearchCandidate(
		contents: String,
		seenURLs: Set<String>,
		normalizedActiveURL: String?
	) -> Bool {
		let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, let normalized = FaviconStore.canonicalURL(trimmed) else { return false }
		return seenURLs.contains(normalized) || normalized == normalizedActiveURL
	}

	static func isDirectURLInput(_ input: String) -> Bool {
		let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		if let scheme = URLComponents(string: trimmed)?.scheme?.lowercased(),
		   ["http", "https", "file", "about", "chrome", "chrome-extension", "data"].contains(scheme) {
			return true
		}
		guard !trimmed.contains(where: \.isWhitespace) else { return false }
		let lower = trimmed.lowercased()
		if lower == "localhost" || lower.hasPrefix("localhost:") { return true }
		if trimmed.contains("."), let host = URL(string: "https://" + trimmed)?.host, !host.isEmpty {
			return true
		}
		return false
	}

	static func fallbackNavigationURL(
		for input: String,
		preferences: BrowserPreferences = .shared,
		profileID: UUID? = nil
	) -> String? {
		let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let scheme = URLComponents(string: trimmed)?.scheme?.lowercased(),
		   ["http", "https", "file", "about", "chrome", "chrome-extension", "data"].contains(scheme) {
			return trimmed
		}
		if !trimmed.contains(where: \.isWhitespace) {
			let lower = trimmed.lowercased()
			if lower == "localhost" || lower.hasPrefix("localhost:") { return "http://" + trimmed }
			if trimmed.contains("."), let url = URL(string: "https://" + trimmed),
			   let host = url.host, !host.isEmpty {
				return url.absoluteString
			}
		}
		return preferences.searchURL(for: trimmed, profileID: profileID)
	}

	static func matchesBuiltInAction(query: String, keywords: [String]) -> Bool {
		let tokens = query.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased().split(whereSeparator: \.isWhitespace)
		guard !tokens.isEmpty else { return false }
		return tokens.allSatisfy { token in
			token.count >= 2 && keywords.contains { $0.hasPrefix(token) }
		}
	}

	static func matchesImportWizardAction(query: String) -> Bool {
		matchesBuiltInAction(query: query, keywords: ["import", "browser", "bookmarks", "migrate"])
	}

	static func rankedSpaceMatches(
		for query: String,
		spaces: [SpaceRecord],
		activeSpaceID: UUID?
	) -> [OmnibarRankedSpaceMatch] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard trimmed.count >= 2 else { return [] }
		var matches: [OmnibarRankedSpaceMatch] = []
		for (offset, space) in spaces.enumerated() where space.id != activeSpaceID {
			let nameLower = space.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !nameLower.isEmpty else { continue }
			let score: Int
			let isStrongPrefix: Bool
			if nameLower.hasPrefix(trimmed) {
				score = 3
				let coverage = Double(trimmed.count) / Double(max(1, nameLower.count))
				isStrongPrefix = trimmed.count >= 4 || coverage >= 0.45
			} else if nameLower.split(whereSeparator: \.isWhitespace).contains(where: { $0.hasPrefix(trimmed) }) {
				score = 2
				isStrongPrefix = trimmed.count >= 4
			} else if trimmed.count >= 3 && nameLower.contains(trimmed) {
				score = 1
				isStrongPrefix = false
			} else {
				continue
			}
			matches.append(OmnibarRankedSpaceMatch(
				space: space, oneBasedIndex: offset + 1, score: score, isStrongPrefix: isStrongPrefix
			))
		}
		return matches.sorted { lhs, rhs in
			if lhs.score != rhs.score { return lhs.score > rhs.score }
			if lhs.isStrongPrefix != rhs.isStrongPrefix { return lhs.isStrongPrefix }
			if lhs.space.sortOrder != rhs.space.sortOrder { return lhs.space.sortOrder < rhs.space.sortOrder }
			return lhs.oneBasedIndex < rhs.oneBasedIndex
		}
	}

	static func rankedTabCandidates(
		matching query: String?,
		context: OmnibarBuildContext
	) -> [OmnibarRankedTabCandidate] {
		let activeItemID = context.activeItem?.id
		let activeSpaceID = context.activeSpace?.id
		let activeSpaceProfileID = context.activeSpace?.profileID
		let spacesByID = Dictionary(uniqueKeysWithValues: context.spaces.map { ($0.id, $0) })
		var firstSpaceNameByProfileID: [UUID: String] = [:]
		for space in context.spaces.sorted(by: { $0.sortOrder < $1.sortOrder }) {
			if firstSpaceNameByProfileID[space.profileID] == nil {
				firstSpaceNameByProfileID[space.profileID] = space.name
			}
		}

		let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let queryTokens = normalizedQuery?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []

		var candidates: [OmnibarRankedTabCandidate] = []
		for item in context.items where item.kind == .tab && item.id != activeItemID {
			let spaceName: String?
			if item.section == .favorite {
				spaceName = (item.profileID == activeSpaceProfileID) ? nil : firstSpaceNameByProfileID[item.profileID]
			} else if item.spaceID == activeSpaceID {
				spaceName = nil
			} else if let sid = item.spaceID, let space = spacesByID[sid] {
				spaceName = space.name
			} else {
				continue
			}

			var matchTier = 0
			if let lowerQuery = normalizedQuery, !queryTokens.isEmpty {
				guard let tier = tabMatchTier(
					item: item, urlString: item.effectiveURL ?? "", lowerQuery: lowerQuery, tokens: queryTokens
				) else { continue }
				matchTier = tier
			}

			candidates.append(OmnibarRankedTabCandidate(
				item: item,
				spaceName: spaceName,
				isLive: context.liveItemIDs.contains(item.id),
				recencyDate: item.lastActiveAt ?? item.createdAt,
				matchTier: matchTier
			))
		}

		return candidates.sorted { lhs, rhs in
			if lhs.matchTier != rhs.matchTier { return lhs.matchTier > rhs.matchTier }
			if lhs.recencyDate != rhs.recencyDate { return lhs.recencyDate > rhs.recencyDate }
			if lhs.isLive != rhs.isLive { return lhs.isLive }
			if (lhs.spaceName == nil) != (rhs.spaceName == nil) { return lhs.spaceName == nil }
			return WorkspaceSessionState.sortComparator(lhs.item, rhs.item)
		}
	}

	private static func tabMatchTier(
		item: SidebarItemRecord,
		urlString: String,
		lowerQuery: String,
		tokens: [String]
	) -> Int? {
		let titleLower = item.displayTitle.lowercased()
		let rawTitleLower = item.title.lowercased()
		let parsedURL = URLComponents(string: urlString)
		let hostLower = (parsedURL?.host ?? URL(string: urlString)?.host ?? "").lowercased()
		let bareHost = hostLower.hasPrefix("www.") ? String(hostLower.dropFirst(4)) : hostLower
		let hostWithoutTLD: String
		if let lastDot = bareHost.lastIndex(of: "."), lastDot > bareHost.startIndex {
			hostWithoutTLD = String(bareHost[..<lastDot])
		} else {
			hostWithoutTLD = bareHost
		}
		let pathLower = (parsedURL?.path ?? URL(string: urlString)?.path ?? "").lowercased()
		let schemelessURL: String
		if !bareHost.isEmpty {
			schemelessURL = bareHost + pathLower
		} else if let schemeRange = urlString.range(of: "://") {
			schemelessURL = String(urlString[schemeRange.upperBound...]).lowercased()
		} else {
			schemelessURL = urlString.lowercased()
		}
		let wordSearchableURL = hostWithoutTLD.isEmpty ? schemelessURL : hostWithoutTLD + pathLower

		func normalizedURLToken(_ token: String) -> String? {
			let base = token.range(of: "://").map { String(token[$0.upperBound...]) } ?? token
			let stripped = base.hasPrefix("www.") ? String(base.dropFirst(4)) : base
			return stripped.isEmpty ? nil : stripped
		}

		let allMatch = tokens.allSatisfy { token in
			if titleLower.contains(token) || rawTitleLower.contains(token) { return true }
			if token.contains(".") || token.contains("/") {
				guard let normalized = normalizedURLToken(token) else { return false }
				return schemelessURL.contains(normalized)
			}
			return wordSearchableURL.contains(token)
		}
		guard allMatch else { return nil }

		let normalizedQueryForURL = normalizedURLToken(lowerQuery) ?? lowerQuery
		let hostContainsQuery = (lowerQuery.contains(".") || lowerQuery.contains("/"))
			? (bareHost.contains(normalizedQueryForURL) || schemelessURL.contains(normalizedQueryForURL))
			: hostWithoutTLD.contains(lowerQuery)
		if titleLower.hasPrefix(lowerQuery) || bareHost.hasPrefix(normalizedQueryForURL)
			|| hostLower.hasPrefix(normalizedQueryForURL) || schemelessURL.hasPrefix(normalizedQueryForURL) {
			return 3
		}
		if titleLower.contains(" " + lowerQuery) || hostContainsQuery { return 2 }
		return 1
	}

	// MARK: - C ABI Snapshot Decoding

	static func parseSnapshotHeader(
		from snapshotPtr: UnsafePointer<ri_omnibar_snapshot>,
		hasOmnibarMetadataAPI: Bool
	) -> OmnibarParsedSnapshotHeader {
		let raw = UnsafeRawPointer(snapshotPtr)
		let session = raw.load(fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.session)!, as: ri_handle.self)
		let requestID = raw.load(fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.request_id)!, as: UInt64.self)
		let generation = raw.load(fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.generation)!, as: UInt64.self)
		let candidates = raw.load(
			fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidates)!,
			as: UnsafePointer<ri_omnibar_candidate>?.self
		)
		let count = raw.load(fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.count)!, as: Int.self)
		let done = raw.load(fromByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.done)!, as: Int32.self) != 0

		var structSize = 0
		var candidateStructSize = 0
		if hasOmnibarMetadataAPI {
			let sizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.struct_size)!
			let candSizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidate_struct_size)!
			structSize = Int(raw.load(fromByteOffset: sizeOffset, as: UInt32.self))
			if structSize >= candSizeOffset + MemoryLayout<UInt32>.size {
				candidateStructSize = Int(raw.load(fromByteOffset: candSizeOffset, as: UInt32.self))
			}
		}
		return OmnibarParsedSnapshotHeader(
			session: session, requestID: requestID, generation: generation,
			candidates: candidates, count: count, done: done,
			structSize: structSize, candidateStructSize: candidateStructSize
		)
	}

	static func parseCandidates(
		from header: OmnibarParsedSnapshotHeader,
		hasOmnibarMetadataAPI: Bool
	) -> [OmnibarParsedCandidate] {
		guard let rawBase = header.candidates, header.count > 0 else { return [] }
		let candSizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidate_struct_size)!
		let snapshotHasSizes = hasOmnibarMetadataAPI && header.structSize >= candSizeOffset + MemoryLayout<UInt32>.size
		let candidateSize = snapshotHasSizes ? header.candidateStructSize : 0
		let inlineOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.inline_autocompletion)!
		let categoryOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.category)!
		let hasInline = snapshotHasSizes && candidateSize >= inlineOffset + MemoryLayout<UnsafePointer<CChar>?>.size
		let hasCategory = snapshotHasSizes && candidateSize >= categoryOffset + MemoryLayout<ri_omnibar_match_category>.size
		let stride = candidateSize >= inlineOffset ? candidateSize : inlineOffset

		let idOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.candidate_id)!
		let urlOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.url)!
		let contentsOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.contents)!
		let descOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.description)!
		let fillOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.fill_into_edit)!
		let defOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_default)!
		let searchOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_search)!

		let base = UnsafeRawPointer(rawBase)
		var result: [OmnibarParsedCandidate] = []
		result.reserveCapacity(header.count)
		for index in 0..<header.count {
			let ptr = base.advanced(by: index * stride)
			let readStr: (Int) -> String = { off in
				ptr.load(fromByteOffset: off, as: UnsafePointer<CChar>?.self).map { String(cString: $0) } ?? ""
			}
			let inlineAuto = hasInline
				? ptr.load(fromByteOffset: inlineOffset, as: UnsafePointer<CChar>?.self).map { String(cString: $0) }
				: nil
			let category = hasCategory
				? CommandBarMatchCategory(cCategory: ptr.load(fromByteOffset: categoryOffset, as: ri_omnibar_match_category.self))
				: nil
			let isSearch = (ptr.load(fromByteOffset: searchOff, as: Int32.self) != 0) || (category == .search)
			result.append(OmnibarParsedCandidate(
				candidateID: ptr.load(fromByteOffset: idOff, as: UInt64.self),
				url: readStr(urlOff),
				contents: readStr(contentsOff),
				description: readStr(descOff),
				fillIntoEdit: readStr(fillOff),
				isDefault: ptr.load(fromByteOffset: defOff, as: Int32.self) != 0,
				isSearch: isSearch,
				inlineAutocompletion: inlineAuto,
				category: category
			))
		}
		return result
	}
}
