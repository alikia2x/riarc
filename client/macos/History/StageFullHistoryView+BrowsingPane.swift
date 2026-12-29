import AppKit
import SwiftUI

extension StageFullHistoryView {
	// MARK: - Main Browsing Pane

	var mainBrowsingPane: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 8) {
					HStack(spacing: 8) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 13.5, weight: .semibold))
							.foregroundColor(secondaryInk)

						TextField("Search History…", text: $filterState.rawSearchText)
							.textFieldStyle(.plain)
							.font(.system(size: 13.5))
							.foregroundColor(primaryInk)
							.focused($isSearchFocused)

						if !filterState.rawSearchText.isEmpty {
							Button {
								filterState.rawSearchText = ""
								syncBackendSearchQuery(immediate: true)
							} label: {
								Image(systemName: "xmark.circle.fill")
									.font(.system(size: 12.5))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.plain)
							.focusable(false)
						}
					}
					.padding(.horizontal, 12)
					.frame(height: HistoryLayoutMetrics.headerControlHeight)
					.background(
						RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
							.fill(Color(nsColor: colors.location))
					)

					if filterState.hasActiveFilters || selectedMonthSectionID != nil {
						Button("Reset") {
							filterState.resetFilters()
							selectedMonthSectionID = nil
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(secondaryInk)
						.padding(.horizontal, 10)
						.frame(height: HistoryLayoutMetrics.headerControlHeight)
						.background(
							RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
								.fill(Color(nsColor: colors.hover))
						)
					}
				}
				.padding(.top, 20)

				if let activeSite = filterState.activeSiteBadge {
					let matchingCount = HistoryBrowserEngine.entriesForDomain(activeSite, in: historyModel.entries).count
					HStack(spacing: 10) {
						Button {
							filterState.clearSiteFilter()
						} label: {
							HStack(spacing: 5) {
								Text(activeSite)
									.font(.system(size: 12, weight: .medium))
									.foregroundColor(primaryInk)
								Image(systemName: "xmark")
									.font(.system(size: 9, weight: .semibold))
									.foregroundColor(secondaryInk)
							}
						}
						.buttonStyle(.plain)
						.focusable(false)

						Spacer()

						if matchingCount > 0 {
							Button("Delete All \(matchingCount) Visits…") {
								requestSiteDeletion(domain: activeSite)
							}
							.buttonStyle(.plain)
							.focusable(false)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(Color.red.opacity(0.88))
						}
					}
					.padding(.horizontal, 4)
				}

				if let pending = filterState.pendingSiteDeletion {
					HStack(spacing: 10) {
						Text("Delete \(pending.count) \(pending.count == 1 ? "visit" : "visits") from \(pending.domain)?")
							.font(.system(size: 12, weight: .semibold))
							.foregroundColor(primaryInk)
						Spacer()
						Button("Cancel") {
							filterState.pendingSiteDeletion = nil
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(secondaryInk)
						.padding(.horizontal, 10)
						.padding(.vertical, 5)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(Color(nsColor: colors.hover))
						)
						Button("Delete") {
							filterState.confirmPendingSiteDeletion(from: historyModel)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(.white)
						.padding(.horizontal, 10)
						.padding(.vertical, 5)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(Color.red.opacity(0.88))
						)
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 9)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color.red.opacity(colors.isDark ? 0.16 : 0.08))
					)
				}

				if !filterState.selection.isEmpty {
					HStack(spacing: 10) {
						Text("\(filterState.selection.count) selected")
							.font(.system(size: 12, weight: .semibold))
							.foregroundColor(primaryInk)
						Spacer()
						Button("Done") {
							filterState.selection.clear()
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(secondaryInk)
						Button("Delete") {
							filterState.deleteSelectedEntries(from: historyModel)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(.white)
						.padding(.horizontal, 10)
						.padding(.vertical, 5)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(Color.red.opacity(0.88))
						)
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 8)
					.background(
						RoundedRectangle(cornerRadius: 9, style: .continuous)
							.fill(Color(nsColor: colors.selected))
					)
				}
			}
			.padding(.horizontal, 28)
			.padding(.bottom, 6)

			ScrollView(.vertical) {
				LazyVStack(alignment: .leading, spacing: 2) {
					switch filterState.viewMode {
					case .byDate:
						let displayedSections = selectedMonthSectionID.map { id in
							timelineSections.filter { $0.id == id }
						} ?? timelineSections

						ForEach(Array(displayedSections.enumerated()), id: \.element.id) { idx, section in
							Text(section.title)
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(secondaryInk.opacity(0.9))
								.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
								.padding(.top, idx == 0 ? 6 : 20)
								.padding(.bottom, 6)

							ForEach(section.nodes) { node in
								if case .entry(let entry) = node {
									fullRow(entry, includeDate: section.isMonthBucket)
								}
							}
						}

					case .bySite:
						ForEach(siteGroups) { group in
							let expanded = filterState.expandedSiteDomains.contains(group.domain)
							HistorySiteGroupRowView(
								group: group,
								isExpanded: expanded,
								favicon: group.entries.first.flatMap { historyModel.cachedFavicon(for: $0.url) },
								latestTimeDisplay: HistoryDateFormatters.formattedShortDate(for: group.latestVisitedAt),
								embedded: true,
								colors: colors,
								onToggleExpand: {
									let toggle = {
										if expanded {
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
							if expanded {
								HistorySiteExpandedEntriesList(
									entries: group.entries,
									colors: colors,
									guideSpacing: 8,
									reduceMotion: reduceMotion
								) { entry in
									fullRow(entry, includeDate: true, compactHost: true)
								}
							}
						}
					}

					if historyModel.hasMore {
						Button {
							historyModel.loadMore()
						} label: {
							Text(historyModel.isLoadingMore ? "Loading older history…" : "Load Older History")
								.font(.system(size: 12, weight: .medium))
								.foregroundColor(secondaryInk)
								.frame(maxWidth: .infinity)
								.padding(.vertical, 10)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.padding(.top, 10)
					}
				}
				.padding(.horizontal, 28)
				.padding(.top, 2)
				.padding(.bottom, 24)
				.arcOverlayScrollbars()
			}
			.mask(HistoryScrollEdgeFadeMask())
		}
	}

	private func fullRow(
		_ entry: HistoryStreamItem,
		includeDate: Bool,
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
				includeDate: includeDate,
				includeYear: true
			),
			compactHost: compactHost,
			embedded: true,
			colors: colors,
			showFullURL: true,
			onDidRestoreArchive: {
				onClose()
			},
			onRequestSiteDeletion: { domain in
				requestSiteDeletion(domain: domain)
			}
		)
	}
}
