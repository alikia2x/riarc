import Foundation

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

	static func visibleOrderedEntryIDs(
		viewMode: HistoryViewMode,
		timelineSections: [HistoryDateTimelineSection],
		siteGroups: [HistorySiteGroup],
		expandedSiteDomains: Set<String>
	) -> [String] {
		switch viewMode {
		case .byDate:
			return timelineSections.flatMap { $0.flattenedEntries.map(\.id) }
		case .bySite:
			var ids: [String] = []
			for group in siteGroups where expandedSiteDomains.contains(group.domain) {
				ids.append(contentsOf: group.entries.map(\.id))
			}
			return ids
		}
	}
}
