import AppKit
import SwiftUI

struct SidebarHistoryStreamContentView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	@Binding var isPresented: Bool
	let embedded: Bool
	@StateObject var filterState: HistoryBrowserFilterState
	@Environment(\.colorScheme) var colorScheme
	@Environment(\.accessibilityReduceMotion) var reduceMotion
	@FocusState var isSearchFocused: Bool
	@State var visibilityToken: UUID?
	@State var hostWindow: NSWindow?
	@State var isFilterPopoverPresented: Bool
	@State var filterHovered = false
	@State var expandHovered = false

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

	var activeTheme: SpaceTheme {
		sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
	}

	var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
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

	var archivedLookup: [String: HistoryArchivedMatch] {
		HistoryBrowserEngine.archiveLookup(
			archives: sidebarModel.snapshot.recentArchives,
			spaces: sidebarModel.snapshot.spaces
		)
	}

	var visibleOrderedEntryIDs: [String] {
		HistoryBrowserEngine.visibleOrderedEntryIDs(
			viewMode: filterState.viewMode,
			timelineSections: timelineSections,
			siteGroups: siteGroups,
			expandedSiteDomains: filterState.expandedSiteDomains
		)
	}

	var showsActiveFilterLine: Bool {
		filterState.hasNonDefaultViewOptions
	}

	var profileLabel: String? {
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
			.padding(.top, embedded ? HistoryLayoutMetrics.embeddedHeaderTopInset : HistoryLayoutMetrics.headerTopInset)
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

	// MARK: - Actions & Helpers

	func syncBackendSearchQuery(immediate: Bool) {
		filterState.syncBackendSearchQuery(on: historyModel, immediate: immediate)
	}

	func requestSiteDeletion(domain: String) {
		filterState.requestSiteDeletion(domain: domain, in: historyModel.entries, clearConfirmingClearAll: true)
	}

	func deleteSelectedEntries() {
		filterState.deleteSelectedEntries(from: historyModel)
	}

	private func focusSearchFieldIfInteractive() {
		guard NSApp?.activationPolicy() != .prohibited else { return }
		DispatchQueue.main.async {
			isSearchFocused = true
		}
	}
}
