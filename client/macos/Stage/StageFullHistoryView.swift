import AppKit
import SwiftUI

/// Full-width History browser window for deep exploration of unlimited multi-year history.
final class StageFullHistoryWindowController: NSObject, NSWindowDelegate {
	static let shared = StageFullHistoryWindowController()

	private(set) var window: NSWindow?
	private var visibilityToken: UUID?
	private weak var activeHistoryModel: SidebarHistoryViewModel?

	var isPresented: Bool {
		window != nil
	}

	var isWindowVisibleOnDesktop: Bool {
		window?.isVisible == true
	}

	func present(
		sidebarModel: SidebarViewModel,
		historyModel: SidebarHistoryViewModel,
		filterState: HistoryBrowserFilterState,
		relativeTo anchorWindow: NSWindow? = nil
	) {
		releaseVisibilityTokenIfNeeded()

		let rootView = StageFullHistoryView(
			sidebarModel: sidebarModel,
			historyModel: historyModel,
			filterState: filterState,
			onClose: { [weak self] in
				self?.close()
			}
		)

		let targetWindow: NSWindow
		if let existing = window {
			existing.contentViewController = NSHostingController(rootView: rootView)
			targetWindow = existing
		} else {
			let created = NSWindow(
				contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
				styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
				backing: .buffered,
				defer: false
			)
			created.title = "History"
			created.titleVisibility = .hidden
			created.titlebarAppearsTransparent = true
			created.minSize = NSSize(width: 720, height: 480)
			created.isReleasedWhenClosed = false
			created.delegate = self
			created.contentViewController = NSHostingController(rootView: rootView)
			position(created, relativeTo: anchorWindow)
			window = created
			targetWindow = created
		}

		activeHistoryModel = historyModel
		visibilityToken = historyModel.acquireVisibilityToken()

		if NSApp?.activationPolicy() != .prohibited {
			targetWindow.makeKeyAndOrderFront(nil)
		}
	}

	func close() {
		releaseVisibilityTokenIfNeeded()
		if let current = window {
			window = nil
			current.delegate = nil
			current.orderOut(nil)
			current.close()
		}
	}

	func resetForTesting() {
		close()
	}

	func windowWillClose(_ notification: Notification) {
		releaseVisibilityTokenIfNeeded()
		if let closing = notification.object as? NSWindow, closing === window {
			window = nil
		}
	}

	private func releaseVisibilityTokenIfNeeded() {
		if let token = visibilityToken {
			visibilityToken = nil
			activeHistoryModel?.releaseVisibilityToken(token)
		}
		activeHistoryModel = nil
	}

	private func position(_ targetWindow: NSWindow, relativeTo anchorWindow: NSWindow?) {
		if let anchorWindow {
			let anchorFrame = anchorWindow.frame
			let size = targetWindow.frame.size
			let originX = anchorFrame.midX - size.width / 2
			let originY = anchorFrame.midY - size.height / 2
			targetWindow.setFrameOrigin(NSPoint(x: originX.rounded(), y: originY.rounded()))
		} else {
			targetWindow.center()
		}
	}
}

struct StageFullHistoryView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	@ObservedObject var filterState: HistoryBrowserFilterState
	var onClose: () -> Void = {}

	@Environment(\.colorScheme) private var colorScheme
	@FocusState private var isSearchFocused: Bool
	@State private var selectedMonthSectionID: String?

	private static let timeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}()

	private static let shortDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d, yyyy"
		return formatter
	}()

	private var activeTheme: SpaceTheme {
		sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var primaryInk: Color {
		Color(nsColor: colors.text)
	}

	private var secondaryInk: Color {
		Color(nsColor: colors.secondaryText)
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

	private var shouldCollapseSameDomainRuns: Bool {
		filterState.selectedSiteFilter == nil && parsedQuery.siteFilters.isEmpty
	}

	private var timelineSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			filteredEntries,
			collapseSameDomainRuns: shouldCollapseSameDomainRuns
		)
	}

	private var siteGroups: [HistorySiteGroup] {
		HistoryBrowserEngine.buildSiteGroups(filteredEntries)
	}

	private var topSites: [HistorySiteGroup] {
		Array(HistoryBrowserEngine.buildSiteGroups(historyModel.entries).prefix(5))
	}

	private var monthSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			historyModel.entries,
			collapseSameDomainRuns: false
		).filter(\.isMonthBucket)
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
			var ids: [String] = []
			for section in timelineSections {
				for node in section.nodes {
					switch node {
					case .entry(let entry):
						ids.append(entry.id)
					case .cluster(let cluster):
						if filterState.expandedClusterIDs.contains(cluster.id) {
							ids.append(contentsOf: cluster.entries.map(\.id))
						}
					}
				}
			}
			return ids
		case .bySite:
			var ids: [String] = []
			for group in siteGroups where filterState.expandedSiteDomains.contains(group.domain) {
				ids.append(contentsOf: group.entries.map(\.id))
			}
			return ids
		}
	}

	var body: some View {
		HStack(spacing: 0) {
			leftNavigationPane
				.frame(width: 228)
				.frame(maxHeight: .infinity)
				.background(
					colors.isDark
						? Color.white.opacity(0.035)
						: Color.black.opacity(0.028)
				)

			Rectangle()
				.fill(Color(nsColor: colors.border).opacity(0.45))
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
		.onValueChange(of: filterState.rawSearchText) { _ in
			syncBackendSearchQuery(immediate: false)
		}
		.onValueChange(of: filterState.selectedSiteFilter) { _ in
			syncBackendSearchQuery(immediate: true)
		}
	}

	// MARK: - Left Navigation Pane

	private var leftNavigationPane: some View {
		VStack(alignment: .leading, spacing: 14) {
			Color.clear
				.frame(height: 22)

			HStack(spacing: 8) {
				Image(systemName: "clock.arrow.circlepath")
					.font(.system(size: 16, weight: .semibold))
					.foregroundColor(primaryInk)

				Text("History")
					.font(.system(size: 16, weight: .semibold))
					.foregroundColor(primaryInk)

				Spacer()

				if let profileName = sidebarModel.snapshot.activeProfile?.name, !profileName.isEmpty {
					Text(profileName)
						.font(.system(size: 10.5, weight: .medium))
						.foregroundColor(secondaryInk)
						.padding(.horizontal, 7)
						.padding(.vertical, 3)
						.background(
							Capsule(style: .continuous)
								.fill(Color(nsColor: colors.hover))
						)
				}
			}
			.padding(.horizontal, 14)

			// View mode toggle
			HStack(spacing: 2) {
				ForEach(HistoryViewMode.allCases) { mode in
					let selected = filterState.viewMode == mode
					Button {
						filterState.viewMode = mode
					} label: {
						HStack(spacing: 5) {
							Image(systemName: mode.symbol)
								.font(.system(size: 11, weight: selected ? .semibold : .medium))
							Text(mode.title)
								.font(.system(size: 12, weight: selected ? .semibold : .medium))
						}
						.foregroundColor(selected ? primaryInk : secondaryInk)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 6)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(selected ? Color(nsColor: colors.selected) : .clear)
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
				}
			}
			.padding(3)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(Color(nsColor: colors.hover))
			)
			.padding(.horizontal, 14)

			ScrollView(.vertical, showsIndicators: false) {
				VStack(alignment: .leading, spacing: 16) {
					// Time ranges
					VStack(alignment: .leading, spacing: 3) {
						Text("Time Range")
							.font(.system(size: 11, weight: .semibold))
							.foregroundColor(secondaryInk)
							.padding(.horizontal, 8)
							.padding(.bottom, 2)

						ForEach(HistoryDateRangePreset.allCases) { preset in
							let selected = filterState.dateRange == preset
							let count = historyModel.entries.filter { preset.matches($0.visitedAt) }.count
							Button {
								filterState.dateRange = preset
								selectedMonthSectionID = nil
							} label: {
								HStack {
									Text(preset.expandedTitle)
										.font(.system(size: 12.5, weight: selected ? .semibold : .regular))
										.foregroundColor(selected ? primaryInk : secondaryInk)
									Spacer()
									Text("\(count)")
										.font(.system(size: 11, weight: .medium))
										.foregroundColor(secondaryInk.opacity(0.8))
								}
								.padding(.horizontal, 9)
								.padding(.vertical, 6)
								.background(
									RoundedRectangle(cornerRadius: 8, style: .continuous)
										.fill(selected ? Color(nsColor: colors.selected) : .clear)
								)
							}
							.buttonStyle(.plain)
							.focusable(false)
						}
					}

					// Top Sites
					if !topSites.isEmpty {
						VStack(alignment: .leading, spacing: 3) {
							Text("Top Sites")
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.bottom, 2)

							ForEach(topSites) { site in
								let selected = filterState.selectedSiteFilter == site.domain
								Button {
									if selected {
										filterState.clearSiteFilter()
									} else {
										filterState.applySiteFilter(site.domain)
									}
								} label: {
									HStack(spacing: 7) {
										HistoryFaviconView(
											favicon: site.entries.first.flatMap { historyModel.cachedFavicon(for: $0.url) },
											secondaryInk: secondaryInk,
											size: 13
										)
										Text(site.domain)
											.font(.system(size: 12, weight: selected ? .semibold : .regular))
											.foregroundColor(selected ? primaryInk : secondaryInk)
											.lineLimit(1)
											.truncationMode(.tail)
										Spacer()
										Text("\(site.pageCount)")
											.font(.system(size: 10.5, weight: .medium))
											.foregroundColor(secondaryInk.opacity(0.75))
									}
									.padding(.horizontal, 9)
									.padding(.vertical, 5.5)
									.background(
										RoundedRectangle(cornerRadius: 8, style: .continuous)
											.fill(selected ? Color(nsColor: colors.selected) : .clear)
									)
								}
								.buttonStyle(.plain)
								.focusable(false)
							}
						}
					}

					// Month buckets for multi-year browsing
					if !monthSections.isEmpty {
						VStack(alignment: .leading, spacing: 3) {
							Text("Months")
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.bottom, 2)

							ForEach(monthSections) { section in
								let selected = selectedMonthSectionID == section.id
								Button {
									filterState.viewMode = .byDate
									filterState.dateRange = .all
									selectedMonthSectionID = selected ? nil : section.id
								} label: {
									HStack {
										Text(section.title)
											.font(.system(size: 12, weight: selected ? .semibold : .regular))
											.foregroundColor(selected ? primaryInk : secondaryInk)
											.lineLimit(1)
										Spacer()
										Text("\(section.totalEntryCount)")
											.font(.system(size: 10.5, weight: .medium))
											.foregroundColor(secondaryInk.opacity(0.75))
									}
									.padding(.horizontal, 9)
									.padding(.vertical, 5.5)
									.background(
										RoundedRectangle(cornerRadius: 8, style: .continuous)
											.fill(selected ? Color(nsColor: colors.selected) : .clear)
									)
								}
								.buttonStyle(.plain)
								.focusable(false)
							}
						}
					}
				}
				.padding(.horizontal, 10)
			}

			HStack {
				Button(action: onClose) {
					HStack(spacing: 5) {
						Image(systemName: "arrow.down.right.and.arrow.up.left")
							.font(.system(size: 11, weight: .medium))
						Text("Back to Sidebar")
							.font(.system(size: 12, weight: .medium))
					}
					.foregroundColor(secondaryInk)
					.padding(.horizontal, 10)
					.padding(.vertical, 6)
					.background(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(Color(nsColor: colors.hover))
					)
				}
				.buttonStyle(.plain)
				.focusable(false)
				Spacer()
			}
			.padding(.horizontal, 14)
			.padding(.bottom, 14)
		}
	}

	// MARK: - Main Browsing Pane

	private var mainBrowsingPane: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 10) {
				HStack(spacing: 8) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 13.5, weight: .semibold))
						.foregroundColor(secondaryInk)

					TextField("Search history or type site:domain.com…", text: $filterState.rawSearchText)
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
				.frame(height: 36)
				.background(
					RoundedRectangle(cornerRadius: 10, style: .continuous)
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
					.frame(height: 36)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color(nsColor: colors.hover))
					)
				}
			}
			.padding(.top, 18)

			if let activeSite = filterState.activeSiteBadge {
				let matchingCount = HistoryBrowserEngine.entriesForDomain(activeSite, in: historyModel.entries).count
				HStack(spacing: 8) {
					HStack(spacing: 5) {
						Image(systemName: "globe")
							.font(.system(size: 11))
						Text("Site: \(activeSite)")
							.font(.system(size: 11.5, weight: .semibold))
						Button {
							filterState.clearSiteFilter()
						} label: {
							Image(systemName: "xmark.circle.fill")
								.font(.system(size: 11.5))
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
					.foregroundColor(primaryInk)
					.padding(.horizontal, 10)
					.padding(.vertical, 5)
					.background(
						Capsule(style: .continuous)
							.fill(Color(nsColor: colors.selected))
					)

					Spacer()

					if matchingCount > 0 {
						Button("Delete All \(matchingCount) Visits from \(activeSite)…") {
							requestSiteDeletion(domain: activeSite)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(Color.red.opacity(0.9))
					}
				}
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
					Button("Delete \(pending.count) \(pending.count == 1 ? "Visit" : "Visits")") {
						HistoryBrowserEngine.deleteEntries(pending.entries, from: historyModel)
						filterState.selection.selectedIDs.subtract(Set(pending.entries.map(\.id)))
						filterState.pendingSiteDeletion = nil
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
						.fill(Color.red.opacity(colors.isDark ? 0.18 : 0.09))
				)
			}

			if !filterState.selection.isEmpty {
				HStack(spacing: 10) {
					Text("\(filterState.selection.count) items selected")
						.font(.system(size: 12, weight: .semibold))
						.foregroundColor(primaryInk)
					Spacer()
					Button("Clear Selection") {
						filterState.selection.clear()
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryInk)
					Button("Delete Selected") {
						let selected = historyModel.entries.filter { filterState.selection.contains($0.id) }
						HistoryBrowserEngine.deleteEntries(selected, from: historyModel)
						filterState.selection.clear()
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

			ScrollView(.vertical) {
				LazyVStack(alignment: .leading, spacing: 3) {
					switch filterState.viewMode {
					case .byDate:
						let displayedSections = selectedMonthSectionID.map { id in
							timelineSections.filter { $0.id == id }
						} ?? timelineSections

						ForEach(Array(displayedSections.enumerated()), id: \.element.id) { idx, section in
							HStack {
								Text(section.title)
									.font(.system(size: 12, weight: .semibold))
									.foregroundColor(secondaryInk)
								Spacer()
								Text("\(section.totalEntryCount) \(section.totalEntryCount == 1 ? "visit" : "visits")")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(secondaryInk.opacity(0.75))
							}
							.padding(.horizontal, 8)
							.padding(.top, idx == 0 ? 2 : 12)
							.padding(.bottom, 4)

							ForEach(section.nodes) { node in
								switch node {
								case .entry(let entry):
									fullRow(entry, includeDate: section.isMonthBucket)
								case .cluster(let cluster):
									HistoryVisitClusterView(
										cluster: cluster,
										isExpanded: filterState.expandedClusterIDs.contains(cluster.id),
										favicon: historyModel.cachedFavicon(for: cluster.latestEntry.url),
										timeDisplay: formattedTimestamp(for: cluster.latestVisitedAt, includeDate: section.isMonthBucket),
										embedded: true,
										colors: colors,
										onToggleExpand: {
											if filterState.expandedClusterIDs.contains(cluster.id) {
												filterState.expandedClusterIDs.remove(cluster.id)
											} else {
												filterState.expandedClusterIDs.insert(cluster.id)
											}
										},
										onFilterDomain: {
											filterState.applySiteFilter(cluster.domain)
										},
										onDeleteSite: {
											requestSiteDeletion(domain: cluster.domain)
										}
									)
									if filterState.expandedClusterIDs.contains(cluster.id) {
										HStack(alignment: .top, spacing: 8) {
											RoundedRectangle(cornerRadius: 1)
												.fill(Color(nsColor: colors.border).opacity(0.55))
												.frame(width: 1.5)
												.padding(.leading, 16)
												.padding(.vertical, 4)

											VStack(alignment: .leading, spacing: 2) {
												ForEach(cluster.entries) { entry in
													fullRow(entry, includeDate: section.isMonthBucket, compactHost: true)
												}
											}
										}
									}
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
								latestTimeDisplay: formattedTimestamp(for: group.latestVisitedAt, includeDate: true),
								embedded: true,
								colors: colors,
								onToggleExpand: {
									if expanded {
										filterState.expandedSiteDomains.remove(group.domain)
									} else {
										filterState.expandedSiteDomains.insert(group.domain)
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
								HStack(alignment: .top, spacing: 8) {
									RoundedRectangle(cornerRadius: 1)
										.fill(Color(nsColor: colors.border).opacity(0.55))
										.frame(width: 1.5)
										.padding(.leading, 16)
										.padding(.vertical, 4)

									VStack(alignment: .leading, spacing: 2) {
										ForEach(group.entries) { entry in
											fullRow(entry, includeDate: true, compactHost: true)
										}
									}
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
								.padding(.vertical, 8)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(Color(nsColor: colors.hover))
						)
						.padding(.top, 8)
					}
				}
				.padding(.bottom, 16)
				.arcOverlayScrollbars()
			}
		}
		.padding(.horizontal, 20)
	}

	private func fullRow(
		_ entry: HistoryStreamItem,
		includeDate: Bool,
		compactHost: Bool = false
	) -> some View {
		let domain = HistoryURLNormalizer.normalizedDomain(for: entry.url)
		let archivedMatch = archivedLookup[HistoryURLNormalizer.canonicalKey(for: entry.url)]

		return HistoryRowView(
			entry: entry,
			domain: domain,
			favicon: historyModel.cachedFavicon(for: entry.url),
			timeDisplay: formattedTimestamp(for: entry.visitedAt, includeDate: includeDate),
			archivedMatch: archivedMatch,
			isSelected: filterState.selection.contains(entry.id),
			compactHost: compactHost,
			embedded: true,
			colors: colors,
			showFullURL: true,
			onClick: { modifiers in
				if filterState.selection.handleClick(
					entryID: entry.id,
					modifiers: modifiers,
					orderedVisibleIDs: visibleOrderedEntryIDs
				) {
					return
				}
				historyModel.openEntry(entry)
			},
			onFilterDomain: {
				if !domain.isEmpty {
					filterState.applySiteFilter(domain)
				}
			},
			onRestoreArchive: {
				if let match = archivedMatch {
					sidebarModel.restoreArchivedTab(match.archive.id)
					onClose()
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
	}

	private func formattedTimestamp(for date: Date, includeDate: Bool) -> String {
		if includeDate {
			return "\(Self.shortDateFormatter.string(from: date)) · \(Self.timeFormatter.string(from: date))"
		}
		return Self.timeFormatter.string(from: date)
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
		filterState.pendingSiteDeletion = PendingHistorySiteDeletion(domain: normalized, entries: matching)
	}
}
