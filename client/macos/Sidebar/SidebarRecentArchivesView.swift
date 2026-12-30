import AppKit
import SwiftUI

struct ArchiveDateSection: Identifiable, Equatable {
	let id: Date
	let dayStart: Date
	let title: String
	let archives: [ArchiveRecord]
}

enum ArchiveCloseKindFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
	case autoClosed
	case manuallyClosed

	var id: String { rawValue }

	var title: String {
		switch self {
		case .autoClosed: return "Auto-Closed"
		case .manuallyClosed: return "Manually Closed"
		}
	}

	func matches(_ reason: ArchiveReason) -> Bool {
		switch self {
		case .autoClosed:
			return reason == .autoArchived
		case .manuallyClosed:
			return reason == .closed || reason == .cleared
		}
	}
}

struct SidebarRecentArchivesView: View {
	static let crossSearchArchiveThreshold = 3

	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	var historyModelOverride: SidebarHistoryViewModel? = nil
	var initialSearchQuery: String = ""
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""
	@State private var didApplyInitialQuery = false
	@State private var isFiltering = false
	@State private var selectedCloseKinds: Set<ArchiveCloseKindFilter> = []
	@State private var selectedSpaceIDs: Set<UUID> = []

	private static let relativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .abbreviated
		return formatter
	}()

	static func relativeTimestamp(for date: Date, relativeTo referenceDate: Date = Date()) -> String {
		let elapsed = referenceDate.timeIntervalSince(date)
		if elapsed < 5 {
			return "Just now"
		}
		return relativeFormatter.localizedString(for: date, relativeTo: referenceDate)
	}

	static func cleanDisplayURL(for rawURL: String) -> String {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		let lower = trimmed.lowercased()
		if lower.hasPrefix("file://") {
			return trimmed
		}
		var stripped = trimmed
		if lower.hasPrefix("https://") {
			stripped = String(stripped.dropFirst("https://".count))
		} else if lower.hasPrefix("http://") {
			stripped = String(stripped.dropFirst("http://".count))
		}
		if stripped.lowercased().hasPrefix("www.") {
			stripped = String(stripped.dropFirst(4))
		}
		if stripped.hasSuffix("/") && stripped.filter({ $0 == "/" }).count == 1 {
			stripped = String(stripped.dropLast())
		}
		return stripped
	}

	static func filteredArchives(
		_ archives: [ArchiveRecord],
		matching query: String,
		closeKinds: Set<ArchiveCloseKindFilter>,
		spaceIDs: Set<UUID>
	) -> [ArchiveRecord] {
		let queryFiltered = SidebarViewModel.filteredArchives(archives, matching: query)
		return queryFiltered.filter { record in
			if !closeKinds.isEmpty {
				let matchesClose = closeKinds.contains { $0.matches(record.reason) }
				if !matchesClose { return false }
			}
			if !spaceIDs.isEmpty {
				guard let spaceID = record.spaceID, spaceIDs.contains(spaceID) else {
					return false
				}
			}
			return true
		}
	}

	static func shouldShowHistoryCrossSearch(
		query: String,
		matchingArchiveCount: Int
	) -> Bool {
		!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			&& matchingArchiveCount <= crossSearchArchiveThreshold
	}

	static func crossSearchHistoryEntries(
		from historyEntries: [HistoryStreamItem],
		matching query: String,
		excludingArchives archives: [ArchiveRecord],
		limit: Int = 8
	) -> [HistoryStreamItem] {
		let parsed = HistorySearchQuery.parse(query)
		guard !parsed.isEmpty, limit > 0 else { return [] }
		let excludedKeys = Set(archives.map { HistoryURLNormalizer.canonicalKey(for: $0.url) })
		var seenKeys: Set<String> = []
		var results: [HistoryStreamItem] = []

		for entry in historyEntries {
			guard parsed.matches(entry) else { continue }
			let key = HistoryURLNormalizer.canonicalKey(for: entry.url)
			guard !excludedKeys.contains(key), seenKeys.insert(key).inserted else { continue }
			results.append(entry)
			if results.count >= limit {
				break
			}
		}

		return results
	}

	static func groupByDate(
		_ archives: [ArchiveRecord],
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [ArchiveDateSection] {
		guard !archives.isEmpty else { return [] }
		let referenceDayStart = calendar.startOfDay(for: referenceDate)
		let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: referenceDayStart)
		let referenceYear = calendar.component(.year, from: referenceDate)

		let sameYearFormatter = DateFormatter()
		sameYearFormatter.calendar = calendar
		sameYearFormatter.timeZone = calendar.timeZone
		sameYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		sameYearFormatter.dateFormat = "EEEE, MMM d"

		let priorYearFormatter = DateFormatter()
		priorYearFormatter.calendar = calendar
		priorYearFormatter.timeZone = calendar.timeZone
		priorYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		priorYearFormatter.dateFormat = "MMM d, yyyy"

		var sections: [ArchiveDateSection] = []
		var indexByDay: [Date: Int] = [:]

		for record in archives {
			let dayStart = calendar.startOfDay(for: record.archivedAt)
			if let existingIndex = indexByDay[dayStart] {
				let current = sections[existingIndex]
				var updated = current.archives
				updated.append(record)
				sections[existingIndex] = ArchiveDateSection(
					id: current.id,
					dayStart: current.dayStart,
					title: current.title,
					archives: updated
				)
			} else {
				let title: String
				if dayStart == referenceDayStart {
					title = "Today"
				} else if let yesterdayStart, dayStart == yesterdayStart {
					title = "Yesterday"
				} else if calendar.component(.year, from: dayStart) == referenceYear {
					title = sameYearFormatter.string(from: dayStart)
				} else {
					title = priorYearFormatter.string(from: dayStart)
				}
				indexByDay[dayStart] = sections.count
				sections.append(
					ArchiveDateSection(
						id: dayStart,
						dayStart: dayStart,
						title: title,
						archives: [record]
					)
				)
			}
		}

		return sections
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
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

	static func filterableSpaces(
		from spaces: [SidebarSpaceItem],
		activeProfileID: UUID?
	) -> [SidebarSpaceItem] {
		guard let activeProfileID else { return spaces }
		return spaces.filter { $0.profileID == activeProfileID }
	}

	private var filterableSpaces: [SidebarSpaceItem] {
		Self.filterableSpaces(
			from: model.snapshot.spaces,
			activeProfileID: model.snapshot.activeProfile?.id ?? model.snapshot.activeSpace?.profileID
		)
	}

	private var activeSearchQuery: String {
		didApplyInitialQuery ? searchQuery : (searchQuery.isEmpty ? initialSearchQuery : searchQuery)
	}

	private var filteredArchives: [ArchiveRecord] {
		Self.filteredArchives(
			model.snapshot.recentArchives,
			matching: activeSearchQuery,
			closeKinds: selectedCloseKinds,
			spaceIDs: selectedSpaceIDs
		)
	}

	private var dateSections: [ArchiveDateSection] {
		Self.groupByDate(filteredArchives)
	}

	private var hasActiveFilters: Bool {
		!selectedCloseKinds.isEmpty || !selectedSpaceIDs.isEmpty
	}

	private var historyProvider: SidebarHistoryProvider? {
		model.delegate as? SidebarHistoryProvider
	}

	private var resolvedHistoryModel: SidebarHistoryViewModel? {
		historyModelOverride ?? historyProvider?.sidebarHistoryViewModel
	}

	private var showsHistoryCrossSearch: Bool {
		Self.shouldShowHistoryCrossSearch(
			query: activeSearchQuery,
			matchingArchiveCount: filteredArchives.count
		)
	}

	private func cachedFavicon(for url: String) -> NSImage? {
		model.cachedFavicon(forURL: url)
			?? resolvedHistoryModel?.cachedFavicon(for: url)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			LibraryPopoverFilterHeader(
				searchPlaceholder: "Search Archive…",
				filterTitle: "Filter Archived Tabs",
				filterHelp: "Filter Archived Tabs",
				searchQuery: $searchQuery,
				isFilterPresented: $isFiltering,
				hasActiveFilters: hasActiveFilters,
				embedded: embedded,
				colors: colors
			) {
				filterDrawerBody
			}
			.padding(.horizontal, HistoryLayoutMetrics.horizontalInset)
			.padding(.top, embedded ? HistoryLayoutMetrics.embeddedHeaderTopInset : HistoryLayoutMetrics.headerTopInset)
			.padding(.bottom, HistoryLayoutMetrics.headerBottomInset)

			if dateSections.isEmpty && !showsHistoryCrossSearch {
				LibraryEmptyStateView(
					systemImage: "archivebox",
					title: model.snapshot.recentArchives.isEmpty ? "Nothing here yet!" : "No matching archives",
					subtitle: model.snapshot.recentArchives.isEmpty
						? "Tabs you close or auto-archive will be saved here."
						: "Try a different search or filter.",
					secondaryInk: secondaryInk
				)
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						if dateSections.isEmpty {
							HStack(spacing: 6) {
								Image(systemName: "archivebox")
									.font(.system(size: 12))
									.foregroundColor(secondaryInk.opacity(0.75))
								Text("No matching archived tabs")
									.font(.system(size: 11.5, weight: .medium))
									.foregroundColor(secondaryInk)
							}
							.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
							.padding(.vertical, 8)
						} else {
							ForEach(Array(dateSections.enumerated()), id: \.element.id) { sectionIndex, section in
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

								ForEach(section.archives) { record in
									ArchiveRowView(
										record: record,
										favicon: cachedFavicon(for: record.url),
										displayURL: Self.cleanDisplayURL(for: record.url),
										embedded: embedded,
										colors: colors,
										onRestore: {
											model.restoreArchivedTab(record.id)
											isPresented = false
										},
										onCopyURL: {
											DefaultClipboard.make().writeString(record.url)
										},
										onDelete: {
											model.deleteArchive(record.id)
										}
									)
									.onAppear {
										model.requestFaviconIfNeeded(forURL: record.url)
									}
								}
							}
						}

						if showsHistoryCrossSearch, let historyModel = resolvedHistoryModel {
							ArchivesHistoryCrossSearchSection(
								sidebarModel: model,
								historyModel: historyModel,
								query: activeSearchQuery,
								matchingArchives: filteredArchives,
								embedded: embedded,
								colors: colors,
								onOpenHistoryEntry: { entry in
									model.openHistoryURL(entry.url)
									isPresented = false
								},
								onOpenInHistoryTab: {
									let query = activeSearchQuery
									historyModel.updateSearchQuery(query, immediate: true)
									model.selectedLibraryTab = .history
								}
							)
						}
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
				.mask(LibraryScrollEdgeFadeMask())
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			}
		}
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
		.onAppear {
			if !didApplyInitialQuery {
				didApplyInitialQuery = true
				if !initialSearchQuery.isEmpty && searchQuery.isEmpty {
					searchQuery = initialSearchQuery
				}
			}
		}
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
			selectedCloseKinds.removeAll()
			selectedSpaceIDs.removeAll()
			isFiltering = false
		}
	}

	@ViewBuilder
	private var filterDrawerBody: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text("How was the tab closed?")
				.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
				.foregroundColor(secondaryInk)

			ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
				ForEach(ArchiveCloseKindFilter.allCases) { kind in
					let isSelected = selectedCloseKinds.contains(kind)
					LibraryFilterChipButton(
						isSelected: isSelected,
						embedded: embedded,
						colors: colors
					) {
						if isSelected {
							selectedCloseKinds.remove(kind)
						} else {
							selectedCloseKinds.insert(kind)
						}
					} label: {
						Text(kind.title)
							.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: isSelected ? .semibold : .medium))
							.foregroundColor(primaryInk)
					}
				}
			}
		}

		if !filterableSpaces.isEmpty {
			VStack(alignment: .leading, spacing: 6) {
				Text("Where was the tab?")
					.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
					.foregroundColor(secondaryInk)

				ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
					ForEach(filterableSpaces) { space in
						let isSelected = selectedSpaceIDs.contains(space.id)
						LibraryFilterChipButton(
							isSelected: isSelected,
							embedded: embedded,
							colors: colors
						) {
							if isSelected {
								selectedSpaceIDs.remove(space.id)
							} else {
								selectedSpaceIDs.insert(space.id)
							}
						} label: {
							HStack(spacing: 5) {
								if !space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
									SidebarSpaceIconView(
										iconName: space.iconName,
										size: 11.5,
										weight: .medium,
										color: primaryInk
									)
								}
								Text(space.name)
									.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: isSelected ? .semibold : .medium))
									.foregroundColor(primaryInk)
									.lineLimit(1)
							}
						}
					}
				}
			}
		}

		if hasActiveFilters || !model.snapshot.recentArchives.isEmpty {
			HStack(spacing: 8) {
				if hasActiveFilters {
					Button("Reset Filters") {
						selectedCloseKinds.removeAll()
						selectedSpaceIDs.removeAll()
					}
					.buttonStyle(.plain)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryInk)
				}
				Spacer()
				if !model.snapshot.recentArchives.isEmpty {
					Button("Clear Archive…") {
						isFiltering = false
						model.clearArchives()
					}
					.buttonStyle(.plain)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(Color.red.opacity(colors.isDark ? 0.88 : 0.82))
				}
			}
		}
	}
}

private struct ArchivesHistoryCrossSearchSection: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	let query: String
	let matchingArchives: [ArchiveRecord]
	let embedded: Bool
	let colors: BrowserColors
	let onOpenHistoryEntry: (HistoryStreamItem) -> Void
	let onOpenInHistoryTab: () -> Void

	@State private var visibilityToken: UUID?

	private static let shortDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d"
		return formatter
	}()

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var matchingHistoryEntries: [HistoryStreamItem] {
		SidebarRecentArchivesView.crossSearchHistoryEntries(
			from: historyModel.entries,
			matching: query,
			excludingArchives: matchingArchives
		)
	}

	var body: some View {
		Group {
			if !matchingHistoryEntries.isEmpty {
				VStack(alignment: .leading, spacing: 4) {
					Rectangle()
						.fill(Color(nsColor: colors.border).opacity(0.45))
						.frame(height: 0.5)
						.padding(.horizontal, 6)
						.padding(.top, 10)
						.padding(.bottom, 6)

					HStack(spacing: 6) {
						Image(systemName: "clock.arrow.circlepath")
							.font(.system(size: 10.5, weight: .semibold))
							.foregroundColor(secondaryInk)
						Text("From Browsing History")
							.font(.system(size: 11, weight: .semibold))
							.foregroundColor(secondaryInk)
						Spacer()
						Button(action: onOpenInHistoryTab) {
							HStack(spacing: 2) {
								Text("View in History")
									.font(.system(size: 10.5, weight: .medium))
								Image(systemName: "arrow.right")
									.font(.system(size: 9, weight: .semibold))
							}
							.foregroundColor(secondaryInk)
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
					.padding(.horizontal, 6)
					.padding(.bottom, 2)

					ForEach(matchingHistoryEntries) { entry in
						ArchivesCrossSearchHistoryRowView(
							entry: entry,
							favicon: historyModel.cachedFavicon(for: entry.url),
							displayURL: SidebarRecentArchivesView.cleanDisplayURL(for: entry.url),
							dateLabel: Self.shortDateFormatter.string(from: entry.visitedAt),
							embedded: embedded,
							colors: colors,
							onOpen: {
								onOpenHistoryEntry(entry)
							}
						)
						.onAppear {
							historyModel.requestFaviconIfNeeded(for: entry.url)
						}
					}
				}
			}
		}
		.onAppear {
			if historyModel.entries.isEmpty && visibilityToken == nil {
				visibilityToken = historyModel.acquireVisibilityToken()
			}
		}
		.onDisappear {
			if let token = visibilityToken {
				visibilityToken = nil
				historyModel.releaseVisibilityToken(token)
			}
		}
	}
}

private struct ArchivesCrossSearchHistoryRowView: View {
	let entry: HistoryStreamItem
	let favicon: NSImage?
	let displayURL: String
	let dateLabel: String
	let embedded: Bool
	let colors: BrowserColors
	let onOpen: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		HStack(spacing: 9) {
			HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: 15)
				.frame(width: 22, height: 22)

			VStack(alignment: .leading, spacing: 2) {
				Text(entry.displayTitle)
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				HStack(spacing: 5) {
					Text(displayURL)
						.lineLimit(1)
						.truncationMode(.tail)
					Text("·")
					Text(dateLabel)
						.lineLimit(1)
				}
				.font(.system(size: 10.5))
				.foregroundColor(secondaryInk)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if hovered {
				Image(systemName: "arrow.up.right")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(secondaryInk)
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 5.5)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		.onTapGesture {
			onOpen()
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct ArchiveRowView: View {
	let record: ArchiveRecord
	let favicon: NSImage?
	let displayURL: String
	let embedded: Bool
	let colors: BrowserColors
	let onRestore: () -> Void
	let onCopyURL: () -> Void
	let onDelete: () -> Void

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
			HistoryFaviconView(
				favicon: favicon,
				secondaryInk: secondaryInk,
				size: iconSize
			)
			.frame(width: slotSize, height: slotSize)
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
				Text(record.title.isEmpty ? displayURL : record.title)
					.font(.system(size: HistoryLayoutMetrics.rowTitleFontSize, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text(displayURL)
					.font(.system(size: HistoryLayoutMetrics.rowSubtitleFontSize))
					.foregroundColor(secondaryInk)
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
			.onTapGesture {
				onRestore()
			}

			if hovered {
				HStack(spacing: 4) {
					Button(action: onDelete) {
						Image(systemName: "trash")
							.font(.system(size: 13, weight: .regular))
							.foregroundColor(secondaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Delete Archive")
					.accessibilityLabel(Text("Delete \(record.title.isEmpty ? record.url : record.title)"))

					Button(action: onRestore) {
						Image(systemName: "arrow.uturn.left")
							.font(.system(size: 13, weight: .medium))
							.foregroundColor(primaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Restore Tab")
					.accessibilityLabel(Text("Restore \(record.title.isEmpty ? record.url : record.title)"))
				}
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.padding(.vertical, HistoryLayoutMetrics.rowVerticalPadding)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.contextMenu {
			Button("Restore") { onRestore() }
			Button("Copy URL") { onCopyURL() }
			Divider()
			Button("Delete") { onDelete() }
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}
