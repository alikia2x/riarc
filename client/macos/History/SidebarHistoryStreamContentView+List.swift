import AppKit
import SwiftUI

extension SidebarHistoryStreamContentView {
	// MARK: - Main History List

	@ViewBuilder
	var historyListArea: some View {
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
				.arcOverlayScrollbars(
					isDark: embedded ? colors.isDark : (colorScheme == .dark),
					subtleSidebarScroller: true
				)
			}
			.mask(HistoryScrollEdgeFadeMask())
			.frame(minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 380)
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
				latestTimeDisplay: HistoryDateFormatters.formattedShortDate(for: group.latestVisitedAt),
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
				HistorySiteExpandedEntriesList(
					entries: group.entries,
					colors: colors,
					guideSpacing: 6,
					reduceMotion: reduceMotion
				) { entry in
					historyEntryRow(entry, showDateInTimestamp: true, compactHost: true)
				}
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
		HistoryRowView.streamRow(
			entry: entry,
			sidebarModel: sidebarModel,
			historyModel: historyModel,
			filterState: filterState,
			archivedLookup: archivedLookup,
			visibleOrderedEntryIDs: visibleOrderedEntryIDs,
			timeDisplay: HistoryDateFormatters.formattedTimestamp(
				for: entry.visitedAt,
				includeDate: showDateInTimestamp
			),
			compactHost: compactHost,
			embedded: embedded,
			colors: colors,
			requestFaviconOnAppear: true,
			onDidOpen: {
				isPresented = false
			},
			onDidRestoreArchive: {
				isPresented = false
			},
			onRequestSiteDeletion: { domain in
				requestSiteDeletion(domain: domain)
			}
		)
	}
}
