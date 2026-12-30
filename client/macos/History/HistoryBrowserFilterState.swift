import AppKit
import SwiftUI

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
	private var lastSyncedBackendQuery: String?
	private var lastSyncedImmediate: Bool = false
	private var lastSyncedHistoryModelID: ObjectIdentifier?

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
		lastSyncedBackendQuery = nil
		lastSyncedImmediate = false
		lastSyncedHistoryModelID = nil
	}

	func syncBackendSearchQuery(on historyModel: SidebarHistoryViewModel, immediate: Bool) {
		let backend = parsedQuery.backendQuery(selectedSite: selectedSiteFilter)
		let modelID = ObjectIdentifier(historyModel)
		if lastSyncedHistoryModelID == modelID,
		   lastSyncedBackendQuery == backend,
		   (!immediate || lastSyncedImmediate) {
			return
		}
		lastSyncedHistoryModelID = modelID
		lastSyncedBackendQuery = backend
		lastSyncedImmediate = immediate
		if historyModel.searchQuery != backend || immediate {
			historyModel.updateSearchQuery(backend, immediate: immediate)
		}
	}

	func requestSiteDeletion(
		domain: String,
		in entries: [HistoryStreamItem],
		clearConfirmingClearAll: Bool = true
	) {
		let normalized = HistoryURLNormalizer.normalizedDomain(for: domain)
		guard !normalized.isEmpty else { return }
		let matching = HistoryBrowserEngine.entriesForDomain(normalized, in: entries)
		guard !matching.isEmpty else { return }
		if clearConfirmingClearAll {
			confirmingClearAll = false
		}
		pendingSiteDeletion = PendingHistorySiteDeletion(
			domain: normalized,
			entries: matching
		)
	}

	func confirmPendingSiteDeletion(from historyModel: SidebarHistoryViewModel) {
		guard let pending = pendingSiteDeletion else { return }
		HistoryBrowserEngine.deleteEntries(pending.entries, from: historyModel)
		selection.selectedIDs.subtract(Set(pending.entries.map(\.id)))
		pendingSiteDeletion = nil
	}

	func deleteSelectedEntries(from historyModel: SidebarHistoryViewModel) {
		let selectedIDs = selection.selectedIDs
		guard !selectedIDs.isEmpty else { return }
		let matching = historyModel.entries.filter { selectedIDs.contains($0.id) }
		HistoryBrowserEngine.deleteEntries(matching, from: historyModel)
		selection.clear()
	}
}

// MARK: - Shared History Design Metrics

enum HistoryLayoutMetrics {
	static let headerControlHeight: CGFloat = 36
	static let headerCornerRadius: CGFloat = 10
	static let horizontalInset: CGFloat = 12
	static var embeddedHeaderTopInset: CGFloat { SidebarHeaderView.topPadding }
	static let headerTopInset: CGFloat = 12
	static let headerBottomInset: CGFloat = 6
	static let rowOuterHorizontalInset: CGFloat = 8
	static let scrollTrailingInset: CGFloat = 18
	static let sectionHeaderLeadingOffset: CGFloat = 8
	static let faviconSlotSize: CGFloat = 20
	static let compactFaviconSlotSize: CGFloat = 20
	static let faviconSize: CGFloat = 16
	static let compactFaviconSize: CGFloat = 16
	static let faviconCornerRadius: CGFloat = 4
	static let rowIconTextSpacing: CGFloat = 10
	static let rowHorizontalPadding: CGFloat = 8
	static let rowVerticalPadding: CGFloat = 6.5
	static let rowCornerRadius: CGFloat = 9
	static let rowTitleFontSize: CGFloat = 12.5
	static let rowSubtitleFontSize: CGFloat = 11
	static let rowTitleSubtitleSpacing: CGFloat = 2
	static let sectionHeaderFontSize: CGFloat = 11.5
	static let sectionTopSpacing: CGFloat = 16
	static let sectionFirstTopSpacing: CGFloat = 8
	static let sectionBottomSpacing: CGFloat = 5
	static let scrollFadeHeight: CGFloat = 8
	static let expandAnimationResponse: Double = 0.26
	static let expandAnimationDamping: Double = 0.86

	static func expandAnimation(reduceMotion: Bool) -> Animation? {
		reduceMotion ? nil : .spring(response: expandAnimationResponse, dampingFraction: expandAnimationDamping)
	}
}

// MARK: - Shared Date Formatters

enum HistoryDateFormatters {
	static let time: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}()

	static let shortDate: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d"
		return formatter
	}()

	static let fullDate: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d, yyyy"
		return formatter
	}()

	static func formattedTimestamp(
		for date: Date,
		includeDate: Bool,
		includeYear: Bool = false
	) -> String {
		if includeDate {
			let dateFormatter = includeYear ? fullDate : shortDate
			return "\(dateFormatter.string(from: date)), \(time.string(from: date))"
		}
		return time.string(from: date)
	}

	static func formattedShortDate(for date: Date) -> String {
		shortDate.string(from: date)
	}
}
