import AppKit
import SwiftUI

/// Full-width History browser window for deep exploration of multi-year history.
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
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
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

	private static let compactDateFormatter: DateFormatter = {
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

	private var timelineSections: [HistoryDateTimelineSection] {
		HistoryBrowserEngine.buildTimelineSections(
			filteredEntries,
			collapseSameDomainRuns: false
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
			return timelineSections.flatMap { $0.flattenedEntries.map(\.id) }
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
		.onValueChange(of: filterState.rawSearchText) { _ in
			syncBackendSearchQuery(immediate: false)
		}
		.onValueChange(of: filterState.selectedSiteFilter) { _ in
			syncBackendSearchQuery(immediate: true)
		}
	}

	// MARK: - Left Navigation Pane

	private var leftNavigationPane: some View {
		VStack(alignment: .leading, spacing: 16) {
			Color.clear
				.frame(height: 22)

			VStack(alignment: .leading, spacing: 2) {
				Text("History")
					.font(.system(size: 16, weight: .semibold))
					.foregroundColor(primaryInk)

				if sidebarModel.snapshot.profiles.count > 1,
				   let profileName = sidebarModel.snapshot.activeProfile?.name,
				   !profileName.isEmpty {
					Text(profileName)
						.font(.system(size: 11.5))
						.foregroundColor(secondaryInk.opacity(0.85))
						.lineLimit(1)
				}
			}
			.padding(.horizontal, 16)

			// Quiet view mode toggle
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
							.padding(.vertical, 5.5)
							.background(
								RoundedRectangle(cornerRadius: 7, style: .continuous)
									.fill(selected ? Color(nsColor: colors.selected) : .clear)
							)
					}
					.buttonStyle(.plain)
					.focusable(false)
				}
			}
			.padding(2.5)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(Color(nsColor: colors.hover))
			)
			.padding(.horizontal, 14)

			ScrollView(.vertical, showsIndicators: false) {
				VStack(alignment: .leading, spacing: 18) {
					VStack(alignment: .leading, spacing: 2) {
						Text("Time Range")
							.font(.system(size: 11, weight: .semibold))
							.foregroundColor(secondaryInk.opacity(0.85))
							.padding(.horizontal, 10)
							.padding(.bottom, 3)

						ForEach(HistoryDateRangePreset.allCases) { preset in
							FullHistoryNavRow(
								title: preset.expandedTitle,
								isSelected: filterState.dateRange == preset && selectedMonthSectionID == nil,
								colors: colors
							) {
								filterState.dateRange = preset
								selectedMonthSectionID = nil
							}
						}
					}

					if !topSites.isEmpty {
						VStack(alignment: .leading, spacing: 2) {
							Text("Top Sites")
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk.opacity(0.85))
								.padding(.horizontal, 10)
								.padding(.bottom, 3)

							ForEach(topSites) { site in
								let selected = filterState.selectedSiteFilter == site.domain
								FullHistorySiteNavRow(
									domain: site.domain,
									favicon: site.entries.first.flatMap { historyModel.cachedFavicon(for: $0.url) },
									isSelected: selected,
									colors: colors
								) {
									if selected {
										filterState.clearSiteFilter()
									} else {
										filterState.applySiteFilter(site.domain)
									}
								}
							}
						}
					}

					if !monthSections.isEmpty {
						VStack(alignment: .leading, spacing: 2) {
							Text("Months")
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk.opacity(0.85))
								.padding(.horizontal, 10)
								.padding(.bottom, 3)

							ForEach(monthSections) { section in
								let selected = selectedMonthSectionID == section.id
								FullHistoryNavRow(
									title: section.title,
									isSelected: selected,
									colors: colors
								) {
									filterState.viewMode = .byDate
									filterState.dateRange = .all
									selectedMonthSectionID = selected ? nil : section.id
								}
							}
						}
					}
				}
				.padding(.horizontal, 10)
				.padding(.bottom, 18)
			}
			.mask(
				VStack(spacing: 0) {
					Color.black
					LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
						.frame(height: 22)
				}
			)

			Divider()
				.opacity(0.35)
				.padding(.horizontal, 14)

			Button(action: onClose) {
				HStack(spacing: 6) {
					Image(systemName: "arrow.left")
						.font(.system(size: 11.5, weight: .medium))
					Text("Back to Sidebar")
						.font(.system(size: 12, weight: .medium))
				}
				.foregroundColor(secondaryInk)
				.padding(.horizontal, 10)
				.padding(.vertical, 6)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.padding(.horizontal, 10)
			.padding(.bottom, 12)
		}
	}

	// MARK: - Main Browsing Pane

	private var mainBrowsingPane: some View {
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
								latestTimeDisplay: Self.compactDateFormatter.string(from: group.latestVisitedAt),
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
								HStack(alignment: .top, spacing: 8) {
									RoundedRectangle(cornerRadius: 0.75)
										.fill(Color(nsColor: colors.border).opacity(0.32))
										.frame(width: 1.25)
										.padding(.leading, HistoryLayoutMetrics.rowHorizontalPadding + HistoryLayoutMetrics.faviconSlotSize / 2)
										.padding(.vertical, 4)

									VStack(alignment: .leading, spacing: 1) {
										ForEach(group.entries) { entry in
											fullRow(entry, includeDate: true, compactHost: true)
										}
									}
								}
								.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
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
			.mask(
				VStack(spacing: 0) {
					LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
						.frame(height: 8)
					Color.black
					LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
						.frame(height: 16)
				}
			)
		}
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
			return "\(Self.shortDateFormatter.string(from: date)), \(Self.timeFormatter.string(from: date))"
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

private struct FullHistoryNavRow: View {
	let title: String
	let isSelected: Bool
	let colors: BrowserColors
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack {
				Text(title)
					.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
					.foregroundColor(Color(nsColor: isSelected ? colors.text : (hovered ? colors.text : colors.secondaryText)))
					.lineLimit(1)
				Spacer()
			}
			.padding(.horizontal, 10)
			.padding(.vertical, 6)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(
						isSelected
							? Color(nsColor: colors.selected)
							: (hovered ? Color(nsColor: colors.hover) : .clear)
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct FullHistorySiteNavRow: View {
	let domain: String
	let favicon: NSImage?
	let isSelected: Bool
	let colors: BrowserColors
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 8) {
				HistoryFaviconView(
					favicon: favicon,
					secondaryInk: Color(nsColor: colors.secondaryText),
					size: 14
				)
				.frame(width: 16, height: 16)

				Text(domain)
					.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
					.foregroundColor(Color(nsColor: isSelected ? colors.text : (hovered ? colors.text : colors.secondaryText)))
					.lineLimit(1)
					.truncationMode(.tail)

				Spacer()
			}
			.padding(.horizontal, 10)
			.padding(.vertical, 5.5)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(
						isSelected
							? Color(nsColor: colors.selected)
							: (hovered ? Color(nsColor: colors.hover) : .clear)
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}
