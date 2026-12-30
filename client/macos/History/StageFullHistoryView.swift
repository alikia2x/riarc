import AppKit
import SwiftUI

struct StageFullHistoryView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	@ObservedObject var filterState: HistoryBrowserFilterState
	var onClose: () -> Void = {}

	@Environment(\.colorScheme) var colorScheme
	@Environment(\.accessibilityReduceMotion) var reduceMotion
	@FocusState var isSearchFocused: Bool
	@State var selectedMonthSectionID: String? = nil

	init(
		sidebarModel: SidebarViewModel,
		historyModel: SidebarHistoryViewModel,
		filterState: HistoryBrowserFilterState,
		onClose: @escaping () -> Void = {}
	) {
		self.sidebarModel = sidebarModel
		self.historyModel = historyModel
		self.filterState = filterState
		self.onClose = onClose
	}

	var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: .default, systemColorScheme: colorScheme)
	}

	var activeHistoryProfileID: UUID? {
		historyModel.activeProfileID ?? sidebarModel.snapshot.activeProfile?.id
	}

	var activeHistoryProfileName: String? {
		if let id = activeHistoryProfileID,
		   let matched = sidebarModel.snapshot.profiles.first(where: { $0.id == id }) {
			return matched.name
		}
		return sidebarModel.snapshot.activeProfile?.name
	}

	var primaryInk: Color {
		Color(nsColor: colors.text)
	}

	var secondaryInk: Color {
		Color(nsColor: colors.secondaryText)
	}

	var parsedQuery: HistorySearchQuery {
		filterState.parsedQuery
	}

	var filteredEntries: [HistoryStreamItem] {
		HistoryBrowserEngine.filterEntries(
			historyModel.entries,
			query: parsedQuery,
			selectedSite: filterState.selectedSiteFilter,
			dateRange: filterState.dateRange
		)
	}

	var timelineSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			filteredEntries,
			collapseSameDomainRuns: false
		)
	}

	var siteGroups: [HistorySiteGroup] {
		HistoryBrowserEngine.buildSiteGroups(filteredEntries)
	}

	var topSites: [HistorySiteGroup] {
		Array(HistoryBrowserEngine.buildSiteGroups(historyModel.entries).prefix(5))
	}

	var monthSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			historyModel.entries,
			collapseSameDomainRuns: false
		).filter(\.isMonthBucket)
	}

	var archivedLookup: [String: HistoryArchivedMatch] {
		HistoryBrowserEngine.archiveLookup(
			archives: sidebarModel.snapshot.recentArchives,
			spaces: sidebarModel.snapshot.spaces
		)
	}

	var displayedTimelineSections: [HistoryDateTimelineSection] {
		if let selectedMonthSectionID {
			return timelineSections.filter { $0.id == selectedMonthSectionID }
		}
		return timelineSections
	}

	var visibleOrderedEntryIDs: [String] {
		HistoryBrowserEngine.visibleOrderedEntryIDs(
			viewMode: filterState.viewMode,
			timelineSections: displayedTimelineSections,
			siteGroups: siteGroups,
			expandedSiteDomains: filterState.expandedSiteDomains
		)
	}

	var body: some View {
		HStack(spacing: 0) {
			leftNavigationPane
				.frame(width: 220)
				.frame(maxHeight: .infinity)
				.background(
					colors.isDark
						? Color.white.opacity(0.025)
						: Color.black.opacity(0.02)
				)

			Rectangle()
				.fill(Color(nsColor: colors.border).opacity(0.38))
				.frame(width: 0.5)
				.frame(maxHeight: .infinity)

			mainBrowsingPane
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(nsColor: colors.stage))
		.onAppear {
			if NSApp?.activationPolicy() != .prohibited {
				DispatchQueue.main.async {
					isSearchFocused = true
				}
			}
		}
		.onValueChange(of: sidebarModel.snapshot.activeProfile?.id) { _ in
			selectedMonthSectionID = nil
			filterState.resetForProfileChange()
		}
		.onValueChange(of: historyModel.activeProfileID) { _ in
			selectedMonthSectionID = nil
			filterState.resetForProfileChange()
		}
		.onValueChange(of: historyModel.entries.count) { _ in
			filterState.selection.prune(keeping: Set(historyModel.entries.map(\.id)))
		}
		.onValueChange(of: filterState.rawSearchText) { _ in
			syncBackendSearchQuery(immediate: false)
		}
		.onValueChange(of: filterState.selectedSiteFilter) { _ in
			syncBackendSearchQuery(immediate: true)
		}
	}

	func syncBackendSearchQuery(immediate: Bool) {
		filterState.syncBackendSearchQuery(on: historyModel, immediate: immediate)
	}

	func requestSiteDeletion(domain: String) {
		filterState.requestSiteDeletion(domain: domain, in: historyModel.entries, clearConfirmingClearAll: false)
	}
}
