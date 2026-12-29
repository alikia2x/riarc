import AppKit
import SwiftUI

// MARK: - Legacy Time Range Filter (Preserved for Existing Consumers)

enum HistoryTimeRangeFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
	case today
	case yesterday
	case pastWeek
	case older

	var id: String { rawValue }

	var title: String {
		switch self {
		case .today: return "Today"
		case .yesterday: return "Yesterday"
		case .pastWeek: return "Past 7 Days"
		case .older: return "Older"
		}
	}

	func matches(
		_ date: Date,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> Bool {
		let todayStart = calendar.startOfDay(for: referenceDate)
		let entryDay = calendar.startOfDay(for: date)
		let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
		let weekStart = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart
		switch self {
		case .today:
			return entryDay >= todayStart
		case .yesterday:
			return entryDay >= yesterdayStart && entryDay < todayStart
		case .pastWeek:
			return entryDay >= weekStart && entryDay < yesterdayStart
		case .older:
			return entryDay < weekStart
		}
	}
}

// MARK: - History Domain Models & Engine

enum HistoryViewMode: String, CaseIterable, Identifiable, Equatable, Sendable {
	case byDate
	case bySite

	var id: String { rawValue }

	var title: String {
		switch self {
		case .byDate: return "By Date"
		case .bySite: return "By Site"
		}
	}

	var symbol: String {
		switch self {
		case .byDate: return "calendar"
		case .bySite: return "globe"
		}
	}
}

enum HistoryDateRangePreset: String, CaseIterable, Identifiable, Equatable, Sendable {
	case all
	case today
	case past7Days
	case past30Days
	case thisYear

	var id: String { rawValue }

	var title: String {
		switch self {
		case .all: return "All Time"
		case .today: return "Today"
		case .past7Days: return "Past 7 Days"
		case .past30Days: return "Past 30 Days"
		case .thisYear: return "This Year"
		}
	}

	var expandedTitle: String {
		switch self {
		case .all: return "All History"
		case .today: return "Today"
		case .past7Days: return "Past 7 Days"
		case .past30Days: return "Past 30 Days"
		case .thisYear: return "This Year"
		}
	}

	func matches(
		_ date: Date,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> Bool {
		switch self {
		case .all:
			return true
		case .today:
			let todayStart = calendar.startOfDay(for: referenceDate)
			return calendar.startOfDay(for: date) >= todayStart
		case .past7Days:
			let todayStart = calendar.startOfDay(for: referenceDate)
			let threshold = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart
			return calendar.startOfDay(for: date) >= threshold
		case .past30Days:
			let todayStart = calendar.startOfDay(for: referenceDate)
			let threshold = calendar.date(byAdding: .day, value: -30, to: todayStart) ?? todayStart
			return calendar.startOfDay(for: date) >= threshold
		case .thisYear:
			return calendar.component(.year, from: date) == calendar.component(.year, from: referenceDate)
		}
	}
}

enum HistoryURLNormalizer {
	static func canonicalKey(for rawURL: String) -> String {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		guard var components = URLComponents(string: trimmed) else {
			return trimmed.lowercased()
		}
		if let scheme = components.scheme {
			components.scheme = scheme.lowercased()
		}
		if let host = components.host {
			components.host = host.lowercased()
		}
		if components.path == "/" {
			components.path = ""
		} else if components.path.hasSuffix("/") && components.path.count > 1 {
			components.path = String(components.path.dropLast())
		}
		return components.string ?? trimmed.lowercased()
	}

	static func normalizedDomain(for rawInput: String) -> String {
		let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }

		var candidate = trimmed
		if let url = URL(string: candidate), let host = url.host, !host.isEmpty {
			candidate = host
		} else if !candidate.contains("://"),
		          let url = URL(string: "https://\(candidate)"),
		          let host = url.host,
		          !host.isEmpty {
			candidate = host
		} else {
			if let slash = candidate.firstIndex(of: "/") {
				candidate = String(candidate[..<slash])
			}
			if let colon = candidate.firstIndex(of: ":") {
				candidate = String(candidate[..<colon])
			}
		}

		var lower = candidate.lowercased()
		if lower.hasPrefix("www.") && lower.count > 4 {
			lower = String(lower.dropFirst(4))
		}
		while lower.hasSuffix(".") {
			lower.removeLast()
		}
		return lower
	}

	static func domainMatches(host: String, filter: String) -> Bool {
		let normalizedHost = normalizedDomain(for: host)
		let normalizedFilter = normalizedDomain(for: filter)
		guard !normalizedHost.isEmpty, !normalizedFilter.isEmpty else { return false }
		return normalizedHost == normalizedFilter || normalizedHost.hasSuffix(".\(normalizedFilter)")
	}
}

struct HistorySearchQuery: Equatable, Sendable {
	let rawQuery: String
	let siteFilters: [String]
	let textTerms: [String]

	var primarySiteFilter: String? {
		siteFilters.first
	}

	var textQuery: String {
		textTerms.joined(separator: " ")
	}

	var isEmpty: Bool {
		siteFilters.isEmpty && textTerms.isEmpty
	}

	static func parse(_ raw: String) -> HistorySearchQuery {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return HistorySearchQuery(rawQuery: raw, siteFilters: [], textTerms: [])
		}

		var sites: [String] = []
		var seenSites: Set<String> = []
		var terms: [String] = []

		for token in trimmed.split(whereSeparator: \.isWhitespace) {
			let word = String(token)
			let lower = word.lowercased()
			if lower.hasPrefix("site:") {
				let rawDomain = String(word.dropFirst("site:".count))
				let normalized = HistoryURLNormalizer.normalizedDomain(for: rawDomain)
				if !normalized.isEmpty && seenSites.insert(normalized).inserted {
					sites.append(normalized)
				}
			} else {
				terms.append(word)
			}
		}

		return HistorySearchQuery(
			rawQuery: raw,
			siteFilters: sites,
			textTerms: terms
		)
	}

	func effectiveSiteFilters(selectedSite: String?) -> [String] {
		var combined = siteFilters
		if let selectedSite {
			let normalized = HistoryURLNormalizer.normalizedDomain(for: selectedSite)
			if !normalized.isEmpty && !combined.contains(normalized) {
				combined.append(normalized)
			}
		}
		return combined
	}

	/// Produces a query string compatible with Chromium's HistoryService text search
	/// (stripping the `site:` operator prefix so multi-year entries match on disk).
	func backendQuery(selectedSite: String?) -> String {
		var parts: [String] = []
		var seen: Set<String> = []
		for site in effectiveSiteFilters(selectedSite: selectedSite) {
			if seen.insert(site.lowercased()).inserted {
				parts.append(site)
			}
		}
		for term in textTerms {
			let lower = term.lowercased()
			if seen.insert(lower).inserted {
				parts.append(term)
			}
		}
		return parts.joined(separator: " ")
	}

	func matches(_ entry: HistoryStreamItem, selectedSite: String? = nil) -> Bool {
		let sites = effectiveSiteFilters(selectedSite: selectedSite)
		if !sites.isEmpty {
			let entryHost = HistoryURLNormalizer.normalizedDomain(for: entry.url)
			for site in sites {
				if !HistoryURLNormalizer.domainMatches(host: entryHost, filter: site) {
					return false
				}
			}
		}

		if !textTerms.isEmpty {
			let haystackTitle = entry.title.lowercased()
			let haystackURL = entry.url.lowercased()
			for term in textTerms {
				let needle = term.lowercased()
				if !haystackTitle.contains(needle) && !haystackURL.contains(needle) {
					return false
				}
			}
		}

		return true
	}
}

struct HistoryArchivedMatch: Equatable {
	let archive: ArchiveRecord
	let spaceName: String?
	let spaceIconName: String
	let spaceTheme: SpaceTheme?

	var badgeLabel: String {
		if let spaceName, !spaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return spaceName
		}
		return "Archived"
	}
}

struct HistoryVisitCluster: Identifiable, Equatable {
	let id: String
	let domain: String
	let entries: [HistoryStreamItem]

	var latestEntry: HistoryStreamItem {
		entries[0]
	}

	var latestVisitedAt: Date {
		entries[0].visitedAt
	}

	var pageCount: Int {
		entries.count
	}

	var uniqueURLCount: Int {
		Set(entries.map { HistoryURLNormalizer.canonicalKey(for: $0.url) }).count
	}

	var totalVisits: Int {
		entries.reduce(0) { $0 + $1.visitCount }
	}
}

enum HistoryTimelineNode: Identifiable, Equatable {
	case entry(HistoryStreamItem)
	case cluster(HistoryVisitCluster)

	var id: String {
		switch self {
		case .entry(let item):
			return "entry:\(item.id)"
		case .cluster(let cluster):
			return "cluster:\(cluster.id)"
		}
	}

	var entries: [HistoryStreamItem] {
		switch self {
		case .entry(let item):
			return [item]
		case .cluster(let cluster):
			return cluster.entries
		}
	}
}

struct HistoryDateTimelineSection: Identifiable, Equatable {
	let id: String
	let title: String
	let sortKey: Date
	let isMonthBucket: Bool
	let nodes: [HistoryTimelineNode]

	var flattenedEntries: [HistoryStreamItem] {
		nodes.flatMap(\.entries)
	}

	var totalEntryCount: Int {
		nodes.reduce(0) { $0 + $1.entries.count }
	}
}

struct HistorySiteGroup: Identifiable, Equatable {
	let id: String
	let domain: String
	let entries: [HistoryStreamItem]
	let totalVisitCount: Int
	let latestVisitedAt: Date

	var pageCount: Int {
		entries.count
	}
}

struct PendingHistorySiteDeletion: Identifiable, Equatable {
	let domain: String
	let entries: [HistoryStreamItem]

	var id: String { domain }
	var count: Int { entries.count }
}

struct HistorySelectionState: Equatable {
	var selectedIDs: Set<String> = []
	var anchorID: String? = nil

	var isEmpty: Bool {
		selectedIDs.isEmpty
	}

	var count: Int {
		selectedIDs.count
	}

	func contains(_ entryID: String) -> Bool {
		selectedIDs.contains(entryID)
	}

	/// Handles click with modifier flags. Returns `true` if handled as a multi-select
	/// action (`Cmd+Click` or `Shift+Click`), or `false` if this is a normal click that
	/// should open the item.
	mutating func handleClick(
		entryID: String,
		modifiers: NSEvent.ModifierFlags,
		orderedVisibleIDs: [String]
	) -> Bool {
		let isShift = modifiers.contains(.shift)
		let isCommand = modifiers.contains(.command)
		guard isShift || isCommand else {
			return false
		}

		if isShift {
			if let anchor = anchorID,
			   let anchorIndex = orderedVisibleIDs.firstIndex(of: anchor),
			   let targetIndex = orderedVisibleIDs.firstIndex(of: entryID) {
				let lower = min(anchorIndex, targetIndex)
				let upper = max(anchorIndex, targetIndex)
				if !isCommand {
					selectedIDs.removeAll()
				}
				for index in lower...upper {
					selectedIDs.insert(orderedVisibleIDs[index])
				}
			} else {
				selectedIDs.insert(entryID)
				anchorID = entryID
			}
			return true
		}

		if selectedIDs.contains(entryID) {
			selectedIDs.remove(entryID)
		} else {
			selectedIDs.insert(entryID)
		}
		anchorID = entryID
		return true
	}

	mutating func toggle(_ entryID: String) {
		if selectedIDs.contains(entryID) {
			selectedIDs.remove(entryID)
		} else {
			selectedIDs.insert(entryID)
		}
		anchorID = entryID
	}

	mutating func clear() {
		selectedIDs.removeAll()
		anchorID = nil
	}

	mutating func prune(keeping validIDs: Set<String>) {
		selectedIDs.formIntersection(validIDs)
		if let anchor = anchorID, !validIDs.contains(anchor) {
			anchorID = nil
		}
	}
}

enum HistoryBrowserEngine {
	private struct BucketKey: Hashable {
		let id: String
		let title: String
		let sortKey: Date
		let isMonthBucket: Bool
	}

	static func filterEntries(
		_ entries: [HistoryStreamItem],
		query: HistorySearchQuery,
		selectedSite: String? = nil,
		dateRange: HistoryDateRangePreset = .all,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryStreamItem] {
		entries.filter { entry in
			guard dateRange.matches(entry.visitedAt, relativeTo: referenceDate, calendar: calendar) else {
				return false
			}
			return query.matches(entry, selectedSite: selectedSite)
		}
	}

	static func buildTimelineSections(
		_ entries: [HistoryStreamItem],
		collapseSameDomainRuns: Bool = true,
		minimumClusterSize: Int = 2,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryDateTimelineSection] {
		guard !entries.isEmpty else { return [] }

		let todayStart = calendar.startOfDay(for: referenceDate)
		let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
		let earlierWeekStart = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart

		let monthFormatter = DateFormatter()
		monthFormatter.calendar = calendar
		monthFormatter.timeZone = calendar.timeZone
		monthFormatter.locale = Locale(identifier: "en_US_POSIX")
		monthFormatter.dateFormat = "MMMM yyyy"

		var bucketOrder: [BucketKey] = []
		var entriesByBucket: [BucketKey: [HistoryStreamItem]] = [:]

		for entry in entries {
			let entryDay = calendar.startOfDay(for: entry.visitedAt)
			let key: BucketKey
			if entryDay >= todayStart {
				key = BucketKey(id: "today", title: "Today", sortKey: todayStart, isMonthBucket: false)
			} else if entryDay >= yesterdayStart {
				key = BucketKey(id: "yesterday", title: "Yesterday", sortKey: yesterdayStart, isMonthBucket: false)
			} else if entryDay >= earlierWeekStart {
				key = BucketKey(id: "earlier-this-week", title: "Earlier This Week", sortKey: earlierWeekStart, isMonthBucket: false)
			} else {
				let comps = calendar.dateComponents([.year, .month], from: entryDay)
				let monthStart = calendar.date(from: comps) ?? entryDay
				let title = monthFormatter.string(from: monthStart)
				let year = comps.year ?? 0
				let month = comps.month ?? 0
				key = BucketKey(
					id: String(format: "month-%04d-%02d", year, month),
					title: title,
					sortKey: monthStart,
					isMonthBucket: true
				)
			}

			if entriesByBucket[key] == nil {
				bucketOrder.append(key)
				entriesByBucket[key] = [entry]
			} else {
				entriesByBucket[key]?.append(entry)
			}
		}

		let effectiveMinCluster = max(2, minimumClusterSize)
		return bucketOrder.compactMap { key in
			guard let bucketEntries = entriesByBucket[key], !bucketEntries.isEmpty else { return nil }
			let nodes = collapseSameDomainRuns
				? clusterConsecutiveVisits(bucketEntries, sectionID: key.id, minimumClusterSize: effectiveMinCluster)
				: bucketEntries.map(HistoryTimelineNode.entry)
			return HistoryDateTimelineSection(
				id: key.id,
				title: key.title,
				sortKey: key.sortKey,
				isMonthBucket: key.isMonthBucket,
				nodes: nodes
			)
		}
	}

	static func clusterConsecutiveVisits(
		_ entries: [HistoryStreamItem],
		sectionID: String,
		minimumClusterSize: Int = 2
	) -> [HistoryTimelineNode] {
		guard !entries.isEmpty else { return [] }
		let threshold = max(2, minimumClusterSize)
		var nodes: [HistoryTimelineNode] = []
		var index = 0

		while index < entries.count {
			let first = entries[index]
			let domain = HistoryURLNormalizer.normalizedDomain(for: first.url)
			guard !domain.isEmpty else {
				nodes.append(.entry(first))
				index += 1
				continue
			}

			var runEnd = index + 1
			while runEnd < entries.count,
			      HistoryURLNormalizer.normalizedDomain(for: entries[runEnd].url) == domain {
				runEnd += 1
			}

			let runLength = runEnd - index
			if runLength >= threshold {
				let slice = Array(entries[index..<runEnd])
				let cluster = HistoryVisitCluster(
					id: "\(sectionID)|\(domain)|\(first.id)",
					domain: domain,
					entries: slice
				)
				nodes.append(.cluster(cluster))
			} else {
				for itemIndex in index..<runEnd {
					nodes.append(.entry(entries[itemIndex]))
				}
			}

			index = runEnd
		}

		return nodes
	}

	static func buildSiteGroups(_ entries: [HistoryStreamItem]) -> [HistorySiteGroup] {
		guard !entries.isEmpty else { return [] }
		var grouped: [String: [HistoryStreamItem]] = [:]

		for entry in entries {
			let domain = HistoryURLNormalizer.normalizedDomain(for: entry.url)
			let key = domain.isEmpty ? entry.hostDisplay.lowercased() : domain
			guard !key.isEmpty else { continue }
			grouped[key, default: []].append(entry)
		}

		return grouped.map { domain, items in
			let sortedItems = items.sorted { lhs, rhs in
				if lhs.visitedAt != rhs.visitedAt {
					return lhs.visitedAt > rhs.visitedAt
				}
				return lhs.visitTimeMicroseconds > rhs.visitTimeMicroseconds
			}
			let totalVisits = sortedItems.reduce(0) { $0 + $1.visitCount }
			let latest = sortedItems.first?.visitedAt ?? .distantPast
			return HistorySiteGroup(
				id: domain,
				domain: domain,
				entries: sortedItems,
				totalVisitCount: totalVisits,
				latestVisitedAt: latest
			)
		}.sorted { lhs, rhs in
			if lhs.pageCount != rhs.pageCount {
				return lhs.pageCount > rhs.pageCount
			}
			if lhs.totalVisitCount != rhs.totalVisitCount {
				return lhs.totalVisitCount > rhs.totalVisitCount
			}
			if lhs.latestVisitedAt != rhs.latestVisitedAt {
				return lhs.latestVisitedAt > rhs.latestVisitedAt
			}
			return lhs.domain < rhs.domain
		}
	}

	static func archiveLookup(
		archives: [ArchiveRecord],
		spaces: [SidebarSpaceItem]
	) -> [String: HistoryArchivedMatch] {
		guard !archives.isEmpty else { return [:] }
		let spacesByID = Dictionary(uniqueKeysWithValues: spaces.map { ($0.id, $0) })
		var result: [String: HistoryArchivedMatch] = [:]

		for record in archives {
			let key = HistoryURLNormalizer.canonicalKey(for: record.url)
			guard !key.isEmpty else { continue }
			if let existing = result[key], existing.archive.archivedAt >= record.archivedAt {
				continue
			}
			let space = record.spaceID.flatMap { spacesByID[$0] }
			result[key] = HistoryArchivedMatch(
				archive: record,
				spaceName: space?.name,
				spaceIconName: space?.iconName ?? "",
				spaceTheme: space?.theme
			)
		}

		return result
	}

	static func entriesForDomain(
		_ domain: String,
		in entries: [HistoryStreamItem]
	) -> [HistoryStreamItem] {
		let normalized = HistoryURLNormalizer.normalizedDomain(for: domain)
		guard !normalized.isEmpty else { return [] }
		return entries.filter { entry in
			HistoryURLNormalizer.domainMatches(host: entry.url, filter: normalized)
		}
	}

	static func deleteEntries(
		_ entries: [HistoryStreamItem],
		from historyModel: SidebarHistoryViewModel
	) {
		var seenURLs: Set<String> = []
		for entry in entries where seenURLs.insert(entry.url).inserted {
			historyModel.deleteEntry(entry)
		}
	}
}

// MARK: - Shared UI Filter State

final class HistoryBrowserFilterState: ObservableObject {
	@Published var rawSearchText: String
	@Published var dateRange: HistoryDateRangePreset
	@Published var selectedSiteFilter: String?
	@Published var viewMode: HistoryViewMode
	@Published var expandedClusterIDs: Set<String>
	@Published var expandedSiteDomains: Set<String>
	@Published var selection: HistorySelectionState
	@Published var pendingSiteDeletion: PendingHistorySiteDeletion?
	@Published var confirmingClearAll: Bool

	init(
		rawSearchText: String = "",
		dateRange: HistoryDateRangePreset = .all,
		selectedSiteFilter: String? = nil,
		viewMode: HistoryViewMode = .byDate,
		expandedClusterIDs: Set<String> = [],
		expandedSiteDomains: Set<String> = [],
		selection: HistorySelectionState = HistorySelectionState(),
		pendingSiteDeletion: PendingHistorySiteDeletion? = nil,
		confirmingClearAll: Bool = false
	) {
		self.rawSearchText = rawSearchText
		self.dateRange = dateRange
		self.selectedSiteFilter = selectedSiteFilter
		self.viewMode = viewMode
		self.expandedClusterIDs = expandedClusterIDs
		self.expandedSiteDomains = expandedSiteDomains
		self.selection = selection
		self.pendingSiteDeletion = pendingSiteDeletion
		self.confirmingClearAll = confirmingClearAll
	}

	var parsedQuery: HistorySearchQuery {
		HistorySearchQuery.parse(rawSearchText)
	}

	var activeSiteBadge: String? {
		if let selectedSiteFilter, !selectedSiteFilter.isEmpty {
			return selectedSiteFilter
		}
		return parsedQuery.primarySiteFilter
	}

	var hasActiveFilters: Bool {
		dateRange != .all || selectedSiteFilter != nil || !parsedQuery.siteFilters.isEmpty
	}

	var hasNonDefaultViewOptions: Bool {
		hasActiveFilters || viewMode != .byDate
	}

	func applySiteFilter(_ rawDomain: String) {
		let normalized = HistoryURLNormalizer.normalizedDomain(for: rawDomain)
		guard !normalized.isEmpty else { return }
		selectedSiteFilter = normalized
		pendingSiteDeletion = nil
	}

	func clearSiteFilter() {
		selectedSiteFilter = nil
		let parsed = parsedQuery
		if !parsed.siteFilters.isEmpty {
			rawSearchText = parsed.textQuery
		}
		pendingSiteDeletion = nil
	}

	func resetFilters() {
		dateRange = .all
		selectedSiteFilter = nil
		let parsed = parsedQuery
		if !parsed.siteFilters.isEmpty {
			rawSearchText = parsed.textQuery
		}
		selection.clear()
		pendingSiteDeletion = nil
		confirmingClearAll = false
	}

	func resetAllViewOptions() {
		viewMode = .byDate
		resetFilters()
	}

	func resetForProfileChange() {
		rawSearchText = ""
		dateRange = .all
		selectedSiteFilter = nil
		expandedClusterIDs.removeAll()
		expandedSiteDomains.removeAll()
		selection.clear()
		pendingSiteDeletion = nil
		confirmingClearAll = false
	}
}

// MARK: - Shared History Design Metrics

enum HistoryLayoutMetrics {
	static let headerControlHeight: CGFloat = 36
	static let headerCornerRadius: CGFloat = 10
	static let horizontalInset: CGFloat = 12
	static let headerTopInset: CGFloat = 12
	static let headerBottomInset: CGFloat = 8
	static let rowOuterHorizontalInset: CGFloat = 8
	static let scrollTrailingInset: CGFloat = 8
	static let sectionHeaderLeadingOffset: CGFloat = 8
	static let faviconSlotSize: CGFloat = 24
	static let compactFaviconSlotSize: CGFloat = 20
	static let faviconSize: CGFloat = 18
	static let compactFaviconSize: CGFloat = 16
	static let faviconCornerRadius: CGFloat = 4
	static let rowHeight: CGFloat = 56
	static let rowIconTextSpacing: CGFloat = 10
	static let rowHorizontalPadding: CGFloat = 8
	static let rowVerticalPadding: CGFloat = 10
	static let rowCornerRadius: CGFloat = 12
	static let rowTitleFontSize: CGFloat = 14
	static let rowSubtitleFontSize: CGFloat = 12
	static let rowTitleSubtitleSpacing: CGFloat = 2
	static let sectionHeaderFontSize: CGFloat = 12
	static let sectionTopSpacing: CGFloat = 16
	static let sectionFirstTopSpacing: CGFloat = 8
	static let sectionBottomSpacing: CGFloat = 4
	static let scrollFadeHeight: CGFloat = 8
	static let expandAnimationResponse: Double = 0.26
	static let expandAnimationDamping: Double = 0.86

	static func expandAnimation(reduceMotion: Bool) -> Animation? {
		reduceMotion ? nil : .spring(response: expandAnimationResponse, dampingFraction: expandAnimationDamping)
	}
}

// MARK: - Sidebar History View

struct SidebarHistoryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	var historyModel: SidebarHistoryViewModel? = nil
	var initialFilterState: HistoryBrowserFilterState? = nil
	var initialFilterPopoverPresented: Bool = false

	static func filteredSections(
		_ sections: [HistoryDaySection],
		timeRanges: Set<HistoryTimeRangeFilter>,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryDaySection] {
		guard !timeRanges.isEmpty else { return sections }
		return sections.compactMap { section in
			let matching = section.entries.filter { entry in
				timeRanges.contains {
					$0.matches(entry.visitedAt, relativeTo: referenceDate, calendar: calendar)
				}
			}
			guard !matching.isEmpty else { return nil }
			return HistoryDaySection(
				id: section.id,
				dayStart: section.dayStart,
				title: section.title,
				entries: matching
			)
		}
	}

	var body: some View {
		if let liveModel = historyModel ?? (model.delegate as? SidebarHistoryProvider)?.sidebarHistoryViewModel {
			SidebarHistoryStreamContentView(
				sidebarModel: model,
				historyModel: liveModel,
				isPresented: $isPresented,
				embedded: embedded,
				filterState: initialFilterState ?? HistoryBrowserFilterState(rawSearchText: liveModel.searchQuery),
				initialFilterPopoverPresented: initialFilterPopoverPresented
			)
		} else {
			VStack(spacing: 8) {
				Image(systemName: "clock.arrow.circlepath")
					.font(.system(size: 22))
					.foregroundColor(.secondary.opacity(0.75))
				Text("No Browsing History")
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(.secondary)
			}
			.padding(12)
			.frame(width: embedded ? nil : 340)
			.frame(maxWidth: embedded ? .infinity : nil, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
		}
	}
}

private struct SidebarHistoryStreamContentView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	@Binding var isPresented: Bool
	let embedded: Bool
	@StateObject var filterState: HistoryBrowserFilterState
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@FocusState private var isSearchFocused: Bool
	@State private var visibilityToken: UUID?
	@State private var hostWindow: NSWindow?
	@State private var isFilterPopoverPresented: Bool
	@State private var filterHovered = false
	@State private var expandHovered = false

	init(
		sidebarModel: SidebarViewModel,
		historyModel: SidebarHistoryViewModel,
		isPresented: Binding<Bool>,
		embedded: Bool,
		filterState: HistoryBrowserFilterState,
		initialFilterPopoverPresented: Bool = false
	) {
		self.sidebarModel = sidebarModel
		self.historyModel = historyModel
		self._isPresented = isPresented
		self.embedded = embedded
		self._filterState = StateObject(wrappedValue: filterState)
		self._isFilterPopoverPresented = State(initialValue: initialFilterPopoverPresented)
	}

	private static let timeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}()

	private static let shortDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d"
		return formatter
	}()

	private var activeTheme: SpaceTheme {
		sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var parsedQuery: HistorySearchQuery {
		filterState.parsedQuery
	}

	private var filteredEntries: [HistoryStreamItem] {
		HistoryBrowserEngine.filterEntries(
			historyModel.entries,
			query: parsedQuery,
			selectedSite: filterState.selectedSiteFilter,
			dateRange: filterState.dateRange
		)
	}

	private var timelineSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			filteredEntries,
			collapseSameDomainRuns: false
		)
	}

	private var siteGroups: [HistorySiteGroup] {
		HistoryBrowserEngine.buildSiteGroups(filteredEntries)
	}

	private var archivedLookup: [String: HistoryArchivedMatch] {
		HistoryBrowserEngine.archiveLookup(
			archives: sidebarModel.snapshot.recentArchives,
			spaces: sidebarModel.snapshot.spaces
		)
	}

	private var visibleOrderedEntryIDs: [String] {
		switch filterState.viewMode {
		case .byDate:
			return timelineSections.flatMap { $0.flattenedEntries.map(\.id) }
		case .bySite:
			var ids: [String] = []
			for group in siteGroups where filterState.expandedSiteDomains.contains(group.domain) {
				ids.append(contentsOf: group.entries.map(\.id))
			}
			return ids
		}
	}

	private var showsActiveFilterLine: Bool {
		filterState.hasNonDefaultViewOptions
	}

	private var profileLabel: String? {
		guard sidebarModel.snapshot.profiles.count > 1,
		      let name = sidebarModel.snapshot.activeProfile?.name,
		      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			return nil
		}
		return name
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: 8) {
				searchHeaderBar

				if showsActiveFilterLine {
					activeFilterSummaryLine
						.transition(.opacity.combined(with: .move(edge: .top)))
				}

				if let pending = filterState.pendingSiteDeletion {
					siteDeletionConfirmationCard(pending)
						.transition(.opacity.combined(with: .move(edge: .top)))
				}

				if !filterState.selection.isEmpty {
					selectionActionBar
						.transition(.opacity.combined(with: .move(edge: .top)))
				}
			}
			.padding(.horizontal, HistoryLayoutMetrics.horizontalInset)
			.padding(.top, HistoryLayoutMetrics.headerTopInset)
			.padding(.bottom, HistoryLayoutMetrics.headerBottomInset)

			historyListArea
		}
		.frame(width: embedded ? nil : 360)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
		.animation(
			reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88),
			value: showsActiveFilterLine
		)
		.animation(
			reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88),
			value: filterState.selection.isEmpty
		)
		.animation(
			reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88),
			value: filterState.confirmingClearAll
		)
		.animation(
			reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88),
			value: filterState.pendingSiteDeletion?.id
		)
		.background(HistoryHostWindowReader { window in
			hostWindow = window
		})
		.onAppear {
			if visibilityToken == nil {
				visibilityToken = historyModel.acquireVisibilityToken()
			}
			if !historyModel.searchQuery.isEmpty && filterState.rawSearchText.isEmpty {
				filterState.rawSearchText = historyModel.searchQuery
			}
			focusSearchFieldIfInteractive()
		}
		.onDisappear {
			if let token = visibilityToken {
				visibilityToken = nil
				historyModel.releaseVisibilityToken(token)
			}
		}
		.onValueChange(of: sidebarModel.snapshot.historyPresentationToken) { _ in
			historyModel.reload()
			focusSearchFieldIfInteractive()
		}
		.onValueChange(of: sidebarModel.snapshot.activeProfile?.id) { _ in
			filterState.resetForProfileChange()
		}
		.onValueChange(of: filterState.rawSearchText) { _ in
			syncBackendSearchQuery(immediate: false)
		}
		.onValueChange(of: filterState.selectedSiteFilter) { _ in
			syncBackendSearchQuery(immediate: true)
		}
		.onValueChange(of: historyModel.entries.count) { _ in
			filterState.selection.prune(keeping: Set(historyModel.entries.map(\.id)))
		}
	}

	// MARK: - Single Calm Header Row

	private var searchHeaderBar: some View {
		HStack(spacing: LibrarySearchFilterBarMetrics.headerControlSpacing) {
			HStack(spacing: LibrarySearchFilterBarMetrics.searchContentSpacing) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: LibrarySearchFilterBarMetrics.searchIconSize, weight: .medium))
					.foregroundColor(secondaryInk)
					.frame(width: LibrarySearchFilterBarMetrics.searchIconSize, height: LibrarySearchFilterBarMetrics.searchIconSize)

				TextField("Search History…", text: $filterState.rawSearchText)
					.textFieldStyle(.plain)
					.font(.system(size: LibrarySearchFilterBarMetrics.searchFontSize))
					.foregroundColor(primaryInk)
					.focused($isSearchFocused)

				if !filterState.rawSearchText.isEmpty {
					Button {
						filterState.rawSearchText = ""
						syncBackendSearchQuery(immediate: true)
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: LibrarySearchFilterBarMetrics.clearIconSize))
							.foregroundColor(secondaryInk)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, LibrarySearchFilterBarMetrics.searchHorizontalPadding)
			.frame(height: HistoryLayoutMetrics.headerControlHeight)
			.background(
				RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
					.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
			)
			.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

			Button {
				isFilterPopoverPresented.toggle()
			} label: {
				HStack(spacing: LibrarySearchFilterBarMetrics.filterContentSpacing) {
					Image(systemName: "line.3.horizontal.decrease.circle")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterIconSize, weight: .medium))
						.frame(width: LibrarySearchFilterBarMetrics.filterIconSize, height: LibrarySearchFilterBarMetrics.filterIconSize)

					Text("Filter")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterFontSize, weight: .medium))
						.lineLimit(1)
				}
				.foregroundColor(
					(filterHovered || isFilterPopoverPresented || filterState.hasNonDefaultViewOptions)
						? primaryInk
						: secondaryInk
				)
				.padding(.horizontal, LibrarySearchFilterBarMetrics.filterHorizontalPadding)
				.frame(height: HistoryLayoutMetrics.headerControlHeight)
				.overlay(alignment: .topTrailing) {
					if filterState.hasNonDefaultViewOptions {
						Circle()
							.fill(primaryInk.opacity(0.75))
							.frame(width: 5, height: 5)
							.offset(x: -6, y: 6)
					}
				}
				.background(
					RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
						.fill(headerButtonFill(hovered: filterHovered || isFilterPopoverPresented, active: filterState.hasNonDefaultViewOptions))
				)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { filterHovered = $0 }
			.arcHoverTransition(value: filterHovered)
			.help("Filter & View Options")
			.accessibilityLabel(Text("Filter & View Options"))
			.popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
				HistoryFilterPopoverContent(
					filterState: filterState,
					profileName: profileLabel,
					canClearHistory: historyModel.canClearHistory,
					colors: colors,
					onRequestClearAll: {
						isFilterPopoverPresented = false
						filterState.pendingSiteDeletion = nil
						filterState.confirmingClearAll = false
						sidebarModel.requestClearHistory()
					},
					onDismiss: {
						isFilterPopoverPresented = false
					}
				)
			}

			Button {
				StageFullHistoryWindowController.shared.present(
					sidebarModel: sidebarModel,
					historyModel: historyModel,
					filterState: filterState,
					relativeTo: hostWindow
				)
			} label: {
				Image(systemName: "arrow.up.left.and.arrow.down.right")
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(expandHovered ? primaryInk : secondaryInk)
					.frame(width: HistoryLayoutMetrics.headerControlHeight, height: HistoryLayoutMetrics.headerControlHeight)
					.background(
						RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
							.fill(headerButtonFill(hovered: expandHovered, active: false))
					)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { expandHovered = $0 }
			.arcHoverTransition(value: expandHovered)
			.help("Open Full History")
			.accessibilityLabel(Text("Open Full History"))
		}
	}

	private func headerButtonFill(hovered: Bool, active: Bool) -> Color {
		if active {
			return embedded ? Color(nsColor: colors.selected) : Color.primary.opacity(0.12)
		}
		if hovered {
			return embedded ? Color(nsColor: colors.selected).opacity(0.8) : Color.primary.opacity(0.10)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)
	}

	// MARK: - Conditional Quiet Active Filter Line (Hidden at Rest)

	private var activeFilterSummaryLine: some View {
		HStack(spacing: 10) {
			if filterState.viewMode == .bySite {
				quietDismissibleToken("By Site") {
					filterState.viewMode = .byDate
				}
			}

			if filterState.dateRange != .all {
				quietDismissibleToken(filterState.dateRange.title) {
					filterState.dateRange = .all
				}
			}

			if let site = filterState.activeSiteBadge {
				quietDismissibleToken(site) {
					filterState.clearSiteFilter()
				}
			}

			Spacer(minLength: 4)

			if let site = filterState.activeSiteBadge {
				let siteCount = HistoryBrowserEngine.entriesForDomain(site, in: historyModel.entries).count
				if siteCount > 0 {
					Button("Clear Site") {
						requestSiteDeletion(domain: site)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(Color.red.opacity(colors.isDark ? 0.88 : 0.82))
				}
			} else {
				Button("Reset") {
					if let anim = HistoryLayoutMetrics.expandAnimation(reduceMotion: reduceMotion) {
						withAnimation(anim) { filterState.resetAllViewOptions() }
					} else {
						filterState.resetAllViewOptions()
					}
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(secondaryInk)
			}
		}
		.padding(.horizontal, 4)
		.padding(.top, 1)
	}

	private func quietDismissibleToken(_ label: String, onDismiss: @escaping () -> Void) -> some View {
		Button(action: onDismiss) {
			HStack(spacing: 4) {
				Text(label)
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(primaryInk.opacity(0.85))
					.lineLimit(1)
				Image(systemName: "xmark")
					.font(.system(size: 8.5, weight: .semibold))
					.foregroundColor(secondaryInk)
			}
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help("Remove \(label)")
	}

	// MARK: - Confirmation & Selection Bars (Only Shown When Active)

	private func siteDeletionConfirmationCard(_ pending: PendingHistorySiteDeletion) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Delete \(pending.count) \(pending.count == 1 ? "visit" : "visits") from \(pending.domain)?")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(primaryInk)
			HStack(spacing: 6) {
				Button("Cancel") {
					filterState.pendingSiteDeletion = nil
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(secondaryInk)
				.padding(.horizontal, 10)
				.padding(.vertical, 4.5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
				)

				Button("Delete") {
					HistoryBrowserEngine.deleteEntries(pending.entries, from: historyModel)
					filterState.selection.selectedIDs.subtract(Set(pending.entries.map(\.id)))
					filterState.pendingSiteDeletion = nil
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 11, weight: .semibold))
				.foregroundColor(.white)
				.padding(.horizontal, 10)
				.padding(.vertical, 4.5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(Color.red.opacity(0.88))
				)

				Spacer(minLength: 0)
			}
		}
		.padding(10)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color.red.opacity(colors.isDark ? 0.16 : 0.08))
		)
	}

	private var selectionActionBar: some View {
		HStack(spacing: 8) {
			Text("\(filterState.selection.count) selected")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(primaryInk)

			Spacer(minLength: 4)

			Button("Done") {
				filterState.selection.clear()
			}
			.buttonStyle(.plain)
			.focusable(false)
			.font(.system(size: 11.5, weight: .medium))
			.foregroundColor(secondaryInk)

			Button("Delete") {
				deleteSelectedEntries()
			}
			.buttonStyle(.plain)
			.focusable(false)
			.font(.system(size: 11, weight: .semibold))
			.foregroundColor(.white)
			.padding(.horizontal, 10)
			.padding(.vertical, 4)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(Color.red.opacity(0.88))
			)
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.14))
		)
	}

	// MARK: - Main History List

	@ViewBuilder
	private var historyListArea: some View {
		if historyModel.isLoadingInitial && historyModel.entries.isEmpty {
			VStack(spacing: 8) {
				ProgressView()
					.controlSize(.small)
				Text("Loading History…")
					.font(.system(size: 12))
					.foregroundColor(secondaryInk)
			}
			.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
		} else if filteredEntries.isEmpty {
			VStack(spacing: 8) {
				Image(systemName: "clock.arrow.circlepath")
					.font(.system(size: 24))
					.foregroundColor(secondaryInk.opacity(0.7))
				Text(
					filterState.rawSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !filterState.hasActiveFilters
						? "No Browsing History"
						: "No Matching History"
				)
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(secondaryInk)

				if filterState.hasActiveFilters {
					Button("Reset Filters") {
						filterState.resetFilters()
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(primaryInk)
					.padding(.horizontal, 10)
					.padding(.vertical, 5)
					.background(
						RoundedRectangle(cornerRadius: 7, style: .continuous)
							.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
					)
				}

				if historyModel.hasMore {
					Button("Load Older History") {
						historyModel.loadMore()
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryInk)
				}
			}
			.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
		} else {
			ScrollView(.vertical) {
				LazyVStack(alignment: .leading, spacing: 2) {
					switch filterState.viewMode {
					case .byDate:
						byDateContent
					case .bySite:
						bySiteContent
					}

					paginationFooter
				}
				.padding(.leading, HistoryLayoutMetrics.rowOuterHorizontalInset)
				.padding(.trailing, HistoryLayoutMetrics.scrollTrailingInset)
				.padding(.top, 2)
				.padding(.bottom, 16)
				.arcOverlayScrollbars()
			}
			.mask(historyScrollEdgeFadeMask)
			.frame(minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 380)
		}
	}

	private var historyScrollEdgeFadeMask: some View {
		VStack(spacing: 0) {
			LinearGradient(
				colors: [.clear, .black],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: HistoryLayoutMetrics.scrollFadeHeight)

			Color.black

			LinearGradient(
				colors: [.black, .clear],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: 16)
		}
	}

	@ViewBuilder
	private var byDateContent: some View {
		ForEach(Array(timelineSections.enumerated()), id: \.element.id) { sectionIndex, section in
			Text(section.title)
				.font(.system(size: HistoryLayoutMetrics.sectionHeaderFontSize, weight: .semibold))
				.foregroundColor(secondaryInk.opacity(0.9))
				.padding(.horizontal, HistoryLayoutMetrics.sectionHeaderLeadingOffset)
				.padding(
					.top,
					sectionIndex == 0
						? HistoryLayoutMetrics.sectionFirstTopSpacing
						: HistoryLayoutMetrics.sectionTopSpacing
				)
				.padding(.bottom, HistoryLayoutMetrics.sectionBottomSpacing)

			ForEach(section.nodes) { node in
				if case .entry(let entry) = node {
					historyEntryRow(entry, showDateInTimestamp: section.isMonthBucket)
				}
			}
		}
	}

	@ViewBuilder
	private var bySiteContent: some View {
		ForEach(siteGroups) { group in
			let isExpanded = filterState.expandedSiteDomains.contains(group.domain)
			HistorySiteGroupRowView(
				group: group,
				isExpanded: isExpanded,
				favicon: group.entries.first.flatMap { historyModel.cachedFavicon(for: $0.url) },
				latestTimeDisplay: formattedShortDate(for: group.latestVisitedAt),
				embedded: embedded,
				colors: colors,
				onToggleExpand: {
					let toggle = {
						if isExpanded {
							filterState.expandedSiteDomains.remove(group.domain)
						} else {
							filterState.expandedSiteDomains.insert(group.domain)
						}
					}
					if let anim = HistoryLayoutMetrics.expandAnimation(reduceMotion: reduceMotion) {
						withAnimation(anim) { toggle() }
					} else {
						toggle()
					}
				},
				onFilterDomain: {
					filterState.applySiteFilter(group.domain)
				},
				onDeleteSite: {
					requestSiteDeletion(domain: group.domain)
				}
			)
			.onAppear {
				if let first = group.entries.first {
					historyModel.requestFaviconIfNeeded(for: first.url)
				}
			}

			if isExpanded {
				HStack(alignment: .top, spacing: 6) {
					RoundedRectangle(cornerRadius: 0.75)
						.fill(Color(nsColor: colors.border).opacity(0.32))
						.frame(width: 1.25)
						.padding(.leading, HistoryLayoutMetrics.rowHorizontalPadding + HistoryLayoutMetrics.faviconSlotSize / 2)
						.padding(.vertical, 4)

					VStack(alignment: .leading, spacing: 1) {
						ForEach(group.entries) { entry in
							historyEntryRow(entry, showDateInTimestamp: true, compactHost: true)
						}
					}
				}
				.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
			}
		}
	}

	@ViewBuilder
	private var paginationFooter: some View {
		if historyModel.isLoadingMore {
			HStack(spacing: 6) {
				ProgressView()
					.controlSize(.small)
				Text("Loading older history…")
					.font(.system(size: 11.5))
					.foregroundColor(secondaryInk)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 10)
		} else if historyModel.hasMore {
			Button {
				historyModel.loadMore()
			} label: {
				Text("Load Older History")
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryInk)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 8)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.padding(.top, 6)
			.onAppear {
				historyModel.loadMore()
			}
		}
	}

	private func historyEntryRow(
		_ entry: HistoryStreamItem,
		showDateInTimestamp: Bool,
		compactHost: Bool = false
	) -> some View {
		let canonical = HistoryURLNormalizer.canonicalKey(for: entry.url)
		let archivedMatch = archivedLookup[canonical]
		let domain = HistoryURLNormalizer.normalizedDomain(for: entry.url)

		return HistoryRowView(
			entry: entry,
			domain: domain,
			favicon: historyModel.cachedFavicon(for: entry.url),
			timeDisplay: formattedTimestamp(for: entry.visitedAt, includeDate: showDateInTimestamp),
			archivedMatch: archivedMatch,
			isSelected: filterState.selection.contains(entry.id),
			compactHost: compactHost,
			embedded: embedded,
			colors: colors,
			onClick: { modifiers in
				if filterState.selection.handleClick(
					entryID: entry.id,
					modifiers: modifiers,
					orderedVisibleIDs: visibleOrderedEntryIDs
				) {
					return
				}
				historyModel.openEntry(entry)
				isPresented = false
			},
			onFilterDomain: {
				if !domain.isEmpty {
					filterState.applySiteFilter(domain)
				}
			},
			onRestoreArchive: {
				if let match = archivedMatch {
					sidebarModel.restoreArchivedTab(match.archive.id)
					isPresented = false
				}
			},
			onCopyLink: {
				DefaultClipboard.make().writeString(entry.url)
			},
			onToggleSelect: {
				filterState.selection.toggle(entry.id)
			},
			onDelete: {
				filterState.selection.selectedIDs.remove(entry.id)
				historyModel.deleteEntry(entry)
			},
			onDeleteSite: {
				if !domain.isEmpty {
					requestSiteDeletion(domain: domain)
				}
			}
		)
		.onAppear {
			historyModel.requestFaviconIfNeeded(for: entry.url)
		}
	}

	// MARK: - Actions & Helpers

	private func formattedTimestamp(for date: Date, includeDate: Bool) -> String {
		if includeDate {
			return "\(Self.shortDateFormatter.string(from: date)), \(Self.timeFormatter.string(from: date))"
		}
		return Self.timeFormatter.string(from: date)
	}

	private func formattedShortDate(for date: Date) -> String {
		Self.shortDateFormatter.string(from: date)
	}

	private func syncBackendSearchQuery(immediate: Bool) {
		let backend = parsedQuery.backendQuery(selectedSite: filterState.selectedSiteFilter)
		if historyModel.searchQuery != backend || immediate {
			historyModel.updateSearchQuery(backend, immediate: immediate)
		}
	}

	private func requestSiteDeletion(domain: String) {
		let normalized = HistoryURLNormalizer.normalizedDomain(for: domain)
		guard !normalized.isEmpty else { return }
		let matching = HistoryBrowserEngine.entriesForDomain(normalized, in: historyModel.entries)
		guard !matching.isEmpty else { return }
		filterState.confirmingClearAll = false
		filterState.pendingSiteDeletion = PendingHistorySiteDeletion(
			domain: normalized,
			entries: matching
		)
	}

	private func deleteSelectedEntries() {
		let selectedIDs = filterState.selection.selectedIDs
		guard !selectedIDs.isEmpty else { return }
		let matching = historyModel.entries.filter { selectedIDs.contains($0.id) }
		HistoryBrowserEngine.deleteEntries(matching, from: historyModel)
		filterState.selection.clear()
	}

	private func focusSearchFieldIfInteractive() {
		guard NSApp?.activationPolicy() != .prohibited else { return }
		DispatchQueue.main.async {
			isSearchFocused = true
		}
	}
}

// MARK: - Calm Filter & View Options Popover Content

struct HistoryFilterPopoverContent: View {
	@ObservedObject var filterState: HistoryBrowserFilterState
	let profileName: String?
	let canClearHistory: Bool
	let colors: BrowserColors
	var onRequestClearAll: () -> Void
	var onDismiss: () -> Void = {}

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var primaryInk: Color {
		colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)
	}

	private var secondaryInk: Color {
		colorScheme == .dark ? Color.white.opacity(0.58) : Color.black.opacity(0.52)
	}

	private var controlFill: Color {
		colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
	}

	private var selectedFill: Color {
		colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.92)
	}

	private var dividerColor: Color {
		colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			// Grouping segmented control
			VStack(alignment: .leading, spacing: 6) {
				Text("Group By")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(secondaryInk)
					.padding(.horizontal, 8)

				HStack(spacing: 2) {
					ForEach(HistoryViewMode.allCases) { mode in
						let selected = filterState.viewMode == mode
						Button {
							if let anim = HistoryLayoutMetrics.expandAnimation(reduceMotion: reduceMotion) {
								withAnimation(anim) { filterState.viewMode = mode }
							} else {
								filterState.viewMode = mode
							}
						} label: {
							Text(mode.title)
								.font(.system(size: 12, weight: selected ? .semibold : .medium))
								.foregroundColor(selected ? primaryInk : secondaryInk)
								.frame(maxWidth: .infinity)
								.padding(.vertical, 5)
								.background(
									RoundedRectangle(cornerRadius: 6.5, style: .continuous)
										.fill(selected ? selectedFill : .clear)
										.shadow(color: selected && colorScheme == .light ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
								)
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
				}
				.padding(2.5)
				.background(
					RoundedRectangle(cornerRadius: 8.5, style: .continuous)
						.fill(controlFill)
				)
			}

			Divider()
				.background(dividerColor)

			// Time range checkmark list
			VStack(alignment: .leading, spacing: 2) {
				Text("Time Range")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(secondaryInk)
					.padding(.horizontal, 8)
					.padding(.bottom, 2)

				ForEach(HistoryDateRangePreset.allCases) { preset in
					let selected = filterState.dateRange == preset
					PopoverMenuRow(
						title: preset.title,
						isSelected: selected,
						primaryInk: primaryInk,
						secondaryInk: secondaryInk,
						hoverFill: controlFill
					) {
						filterState.dateRange = preset
						onDismiss()
					}
				}
			}

			if let profileName {
				Divider()
					.background(dividerColor)

				HStack(spacing: 7) {
					Image(systemName: "person.crop.circle")
						.font(.system(size: 12.5))
						.foregroundColor(secondaryInk)
					Text(profileName)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(primaryInk)
						.lineLimit(1)
					Spacer()
					Text("Profile")
						.font(.system(size: 11))
						.foregroundColor(secondaryInk.opacity(0.8))
				}
				.padding(.horizontal, 8)
			}

			if filterState.hasNonDefaultViewOptions || canClearHistory {
				Divider()
					.background(dividerColor)

				VStack(alignment: .leading, spacing: 2) {
					if filterState.hasNonDefaultViewOptions {
						PopoverActionRow(
							title: "Reset Filters",
							role: nil,
							primaryInk: primaryInk,
							hoverFill: controlFill
						) {
							filterState.resetAllViewOptions()
							onDismiss()
						}
					}

					if canClearHistory {
						PopoverActionRow(
							title: "Clear All History…",
							role: .destructive,
							primaryInk: primaryInk,
							hoverFill: Color.red.opacity(colorScheme == .dark ? 0.18 : 0.10),
							action: onRequestClearAll
						)
					}
				}
			}
		}
		.padding(12)
		.frame(width: 232)
	}
}

private struct PopoverMenuRow: View {
	let title: String
	let isSelected: Bool
	let primaryInk: Color
	let secondaryInk: Color
	let hoverFill: Color
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 8) {
				Text(title)
					.font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
					.foregroundColor(primaryInk)
				Spacer()
				if isSelected {
					Image(systemName: "checkmark")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(primaryInk.opacity(0.85))
				}
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5.5)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(hovered ? hoverFill : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct PopoverActionRow: View {
	let title: String
	let role: ButtonRole?
	let primaryInk: Color
	let hoverFill: Color
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(role: role, action: action) {
			HStack {
				Text(title)
					.font(.system(size: 12.5, weight: .regular))
					.foregroundColor(role == .destructive ? Color.red.opacity(0.92) : primaryInk)
				Spacer()
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5.5)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(hovered ? hoverFill : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

// MARK: - Reusable History Row, Cluster & Site Group Views

struct HistoryVisitClusterView: View {
	let cluster: HistoryVisitCluster
	let isExpanded: Bool
	let favicon: NSImage?
	let timeDisplay: String
	let embedded: Bool
	let colors: BrowserColors
	let onToggleExpand: () -> Void
	let onFilterDomain: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
			HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
				.frame(width: slotSize, height: slotSize)

			VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
				Text(cluster.domain)
					.font(.system(size: embedded ? HistoryLayoutMetrics.rowTitleFontSize : 12.5, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text("\(cluster.pageCount) visits · \(timeDisplay)")
					.font(.system(size: embedded ? HistoryLayoutMetrics.rowSubtitleFontSize : 11))
					.foregroundColor(secondaryInk.opacity(0.84))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			HStack(spacing: 6) {
				if hovered {
					Button(action: onDeleteSite) {
						Image(systemName: "xmark")
							.font(.system(size: 10, weight: .semibold))
							.foregroundColor(secondaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Delete all from \(cluster.domain)")
					.transition(.opacity)
				}

				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(secondaryInk.opacity(hovered ? 0.85 : 0.55))
					.rotationEffect(.degrees(isExpanded ? 90 : 0))
					.frame(width: 14, height: 14)
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.frame(minHeight: embedded ? HistoryLayoutMetrics.rowHeight : 44)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(
					hovered
						? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.onTapGesture {
			onToggleExpand()
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button(isExpanded ? "Collapse Group" : "Expand Group") {
				onToggleExpand()
			}
			Button("Only Show \(cluster.domain)") {
				onFilterDomain()
			}
			Divider()
			Button("Delete All from \(cluster.domain)…", role: .destructive) {
				onDeleteSite()
			}
		}
	}
}

struct HistorySiteGroupRowView: View {
	let group: HistorySiteGroup
	let isExpanded: Bool
	let favicon: NSImage?
	let latestTimeDisplay: String
	let embedded: Bool
	let colors: BrowserColors
	let onToggleExpand: () -> Void
	let onFilterDomain: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var subtitleText: String {
		let unit = group.pageCount == 1 ? "visit" : "visits"
		return "\(group.pageCount) \(unit) · \(latestTimeDisplay)"
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
			HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
				.frame(width: slotSize, height: slotSize)

			VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
				Text(group.domain)
					.font(.system(size: embedded ? HistoryLayoutMetrics.rowTitleFontSize : 12.5, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text(subtitleText)
					.font(.system(size: embedded ? HistoryLayoutMetrics.rowSubtitleFontSize : 11))
					.foregroundColor(secondaryInk.opacity(0.84))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			HStack(spacing: 4) {
				Button(action: onDeleteSite) {
					Image(systemName: "xmark")
						.font(.system(size: 10, weight: .semibold))
						.foregroundColor(secondaryInk)
						.frame(width: 22, height: 22)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.opacity(hovered ? 1 : 0)
				.allowsHitTesting(hovered)
				.help("Delete all from \(group.domain)")

				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(secondaryInk.opacity(hovered ? 0.85 : 0.55))
					.rotationEffect(.degrees(isExpanded ? 90 : 0))
					.frame(width: 14, height: 14)
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.frame(minHeight: embedded ? HistoryLayoutMetrics.rowHeight : 44)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(
					hovered
						? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.onTapGesture {
			onToggleExpand()
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button(isExpanded ? "Collapse Site" : "Expand Site") {
				onToggleExpand()
			}
			Button("Only Show \(group.domain)") {
				onFilterDomain()
			}
			Divider()
			Button("Delete All from \(group.domain)…", role: .destructive) {
				onDeleteSite()
			}
		}
	}
}

struct HistoryRowView: View {
	let entry: HistoryStreamItem
	let domain: String
	let favicon: NSImage?
	let timeDisplay: String
	let archivedMatch: HistoryArchivedMatch?
	let isSelected: Bool
	let compactHost: Bool
	let embedded: Bool
	let colors: BrowserColors
	var showFullURL: Bool = false
	let onClick: (NSEvent.ModifierFlags) -> Void
	let onFilterDomain: () -> Void
	let onRestoreArchive: () -> Void
	let onCopyLink: () -> Void
	let onToggleSelect: () -> Void
	let onDelete: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var rowFill: Color {
		if isSelected {
			return embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.16)
		}
		if hovered {
			return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.055)
		}
		return .clear
	}

	private var subtitleText: String {
		var parts: [String] = []
		if showFullURL {
			let cleaned = SidebarRecentArchivesView.cleanDisplayURL(for: entry.url)
			if !cleaned.isEmpty {
				parts.append(cleaned)
			}
		} else if !compactHost, !domain.isEmpty {
			parts.append(domain)
		}
		parts.append(timeDisplay)
		if showFullURL, let archivedMatch {
			parts.append("Archived in \(archivedMatch.badgeLabel)")
		}
		return parts.joined(separator: " · ")
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		ZStack(alignment: .trailing) {
			HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
				if isSelected {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 16, weight: .semibold))
						.foregroundColor(primaryInk)
						.frame(width: slotSize, height: slotSize)
				} else {
					HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
						.frame(width: slotSize, height: slotSize)
				}

				VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
					Text(entry.displayTitle)
						.font(.system(size: embedded ? HistoryLayoutMetrics.rowTitleFontSize : 12.5, weight: .regular))
						.foregroundColor(primaryInk)
						.lineLimit(1)
						.truncationMode(.tail)

					Text(subtitleText)
						.font(.system(size: embedded ? HistoryLayoutMetrics.rowSubtitleFontSize : 11))
						.foregroundColor(secondaryInk.opacity(0.84))
						.lineLimit(1)
						.truncationMode(.tail)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.mask(
					Group {
						if hovered {
							HStack(spacing: 0) {
								Color.black
								LinearGradient(
									colors: [.black, .clear],
									startPoint: .leading,
									endPoint: .trailing
								)
								.frame(width: 24)
								Color.clear
									.frame(width: showFullURL ? 48 : 28)
							}
						} else {
							Color.black
						}
					}
				)
			}
			.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
			.frame(height: embedded ? HistoryLayoutMetrics.rowHeight : 44)
			.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
			.onTapGesture {
				let modifiers = NSApp?.currentEvent?.modifierFlags ?? []
				onClick(modifiers)
			}

			if hovered {
				HStack(spacing: 2) {
					if showFullURL {
						Button(action: onCopyLink) {
							Image(systemName: "link")
								.font(.system(size: 11, weight: .medium))
								.foregroundColor(secondaryInk)
								.frame(width: 22, height: 22)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.help("Copy Link")
						.accessibilityLabel(Text("Copy Link for \(entry.displayTitle)"))
					}

					Button(action: onDelete) {
						Image(systemName: "xmark")
							.font(.system(size: 10.5, weight: .semibold))
							.foregroundColor(secondaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Remove from History")
					.accessibilityLabel(Text("Remove \(entry.displayTitle)"))
				}
				.padding(.trailing, HistoryLayoutMetrics.rowHorizontalPadding)
				.transition(.opacity)
			}
		}
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(rowFill)
		)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button("Open") {
				onClick([])
			}
			Button("Copy Link") {
				onCopyLink()
			}
			if !domain.isEmpty {
				Button("Only Show \(domain)") {
					onFilterDomain()
				}
			}
			if let archivedMatch {
				Button("Restore Archived Tab (\(archivedMatch.badgeLabel))") {
					onRestoreArchive()
				}
			}
			Divider()
			Button(isSelected ? "Deselect" : "Select") {
				onToggleSelect()
			}
			Button("Remove from History", role: .destructive) {
				onDelete()
			}
			if !domain.isEmpty {
				Button("Delete All from \(domain)…", role: .destructive) {
					onDeleteSite()
				}
			}
		}
	}
}

struct HistoryFaviconView: View {
	let favicon: NSImage?
	let secondaryInk: Color
	let size: CGFloat

	var body: some View {
		Group {
			if let favicon {
				Image(nsImage: favicon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: size, height: size)
					.clipShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.faviconCornerRadius, style: .continuous))
			} else {
				Image(systemName: "globe")
					.font(.system(size: size - 2.5, weight: .regular))
					.foregroundColor(secondaryInk.opacity(0.68))
					.frame(width: size, height: size)
			}
		}
	}
}

struct HistoryHostWindowReader: NSViewRepresentable {
	let onWindowChanged: (NSWindow?) -> Void

	func makeNSView(context: Context) -> WindowObserverNSView {
		let view = WindowObserverNSView()
		view.onWindowChanged = onWindowChanged
		return view
	}

	func updateNSView(_ nsView: WindowObserverNSView, context: Context) {
		nsView.onWindowChanged = onWindowChanged
		if nsView.window !== nsView.lastReportedWindow {
			nsView.lastReportedWindow = nsView.window
			DispatchQueue.main.async {
				onWindowChanged(nsView.window)
			}
		}
	}

	final class WindowObserverNSView: NSView {
		var onWindowChanged: ((NSWindow?) -> Void)?
		weak var lastReportedWindow: NSWindow?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			lastReportedWindow = window
			let currentWindow = window
			DispatchQueue.main.async { [weak self] in
				self?.onWindowChanged?(currentWindow)
			}
		}
	}
}
