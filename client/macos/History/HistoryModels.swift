import AppKit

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

// MARK: - History Domain Models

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
