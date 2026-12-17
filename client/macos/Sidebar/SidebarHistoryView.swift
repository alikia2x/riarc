import AppKit
import SwiftUI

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

struct SidebarHistoryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	var historyModel: SidebarHistoryViewModel? = nil

	static func filteredSections(
		_ sections: [HistoryDaySection],
		timeRanges: Set<HistoryTimeRangeFilter>,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryDaySection] {
		guard !timeRanges.isEmpty else { return sections }
		return sections.compactMap { section in
			let matching = section.entries.filter { entry in
				timeRanges.contains {
					$0.matches(entry.visitedAt, relativeTo: referenceDate, calendar: calendar)
				}
			}
			guard !matching.isEmpty else { return nil }
			return HistoryDaySection(
				id: section.id,
				dayStart: section.dayStart,
				title: section.title,
				entries: matching
			)
		}
	}

	var body: some View {
		if let liveModel = historyModel ?? (model.delegate as? SidebarHistoryProvider)?.sidebarHistoryViewModel {
			SidebarHistoryStreamContentView(
				sidebarModel: model,
				historyModel: liveModel,
				isPresented: $isPresented,
				embedded: embedded
			)
		} else {
			SidebarHistoryFallbackContentView(
				sidebarModel: model,
				isPresented: $isPresented,
				embedded: embedded
			)
		}
	}
}

private struct SidebarHistoryStreamContentView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@ObservedObject var historyModel: SidebarHistoryViewModel
	@Binding var isPresented: Bool
	let embedded: Bool
	@Environment(\.colorScheme) private var colorScheme
	@State private var visibilityToken: UUID?
	@State private var isFiltering = false
	@State private var selectedTimeRanges: Set<HistoryTimeRangeFilter> = []

	private static let timeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}()

	private var activeTheme: SpaceTheme {
		sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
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

	private var filteredDaySections: [HistoryDaySection] {
		SidebarHistoryView.filteredSections(
			historyModel.daySections,
			timeRanges: selectedTimeRanges
		)
	}

	private var hasActiveFilters: Bool {
		!selectedTimeRanges.isEmpty
	}

	var body: some View {
		VStack(alignment: .leading, spacing: LibrarySearchFilterBarMetrics.sectionSpacing) {
			LibrarySearchFilterHeader(
				searchPlaceholder: "Search History…",
				filterTitle: "Filter History",
				filterHelp: "Filter History",
				searchQuery: $historyModel.searchQuery,
				isFiltering: $isFiltering,
				hasActiveFilters: hasActiveFilters,
				embedded: embedded,
				colors: colors,
				onClearSearch: {
					historyModel.updateSearchQuery("", immediate: true)
				}
			) {
				VStack(alignment: .leading, spacing: 6) {
					Text("Time Range")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
						.foregroundColor(secondaryInk)

					ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
						ForEach(HistoryTimeRangeFilter.allCases) { range in
							let isSelected = selectedTimeRanges.contains(range)
							LibraryFilterChipButton(
								isSelected: isSelected,
								embedded: embedded,
								colors: colors
							) {
								if isSelected {
									selectedTimeRanges.remove(range)
								} else {
									selectedTimeRanges.insert(range)
								}
							} label: {
								Text(range.title)
									.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: isSelected ? .semibold : .medium))
									.foregroundColor(primaryInk)
							}
						}
					}
				}

				if hasActiveFilters || historyModel.canClearHistory {
					HStack(spacing: 8) {
						if hasActiveFilters {
							Button("Reset Filters") {
								selectedTimeRanges.removeAll()
							}
							.buttonStyle(.plain)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
						Spacer()
						if historyModel.canClearHistory {
							Button("Clear History") {
								historyModel.clearHistory()
							}
							.buttonStyle(.plain)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
					}
				}
			}
			.onValueChange(of: historyModel.searchQuery) { newValue in
				historyModel.updateSearchQuery(newValue)
			}

			if historyModel.isLoadingInitial && historyModel.entries.isEmpty {
				VStack(spacing: 8) {
					ProgressView()
						.controlSize(.small)
					Text("Loading history...")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			} else if filteredDaySections.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "clock.arrow.circlepath")
						.font(.system(size: 20))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(historyModel.trimmedSearchQuery.isEmpty && !hasActiveFilters ? "No browsing history" : "No matching history")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(filteredDaySections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.top, sectionIndex == 0 ? 2 : 10)
								.padding(.bottom, 3)

							ForEach(section.entries) { entry in
								HistoryRowView(
									entry: entry,
									favicon: historyModel.cachedFavicon(for: entry.url),
									timeDisplay: Self.timeFormatter.string(from: entry.visitedAt),
									embedded: embedded,
									colors: colors,
									onOpen: {
										historyModel.openEntry(entry)
										isPresented = false
									},
									onDelete: {
										historyModel.deleteEntry(entry)
									}
								)
								.onAppear {
									historyModel.requestFaviconIfNeeded(for: entry.url)
								}
							}
						}

						if historyModel.isLoadingMore {
							HStack(spacing: 6) {
								ProgressView()
									.controlSize(.small)
								Text("Loading older history...")
									.font(.system(size: 11.5))
									.foregroundColor(secondaryInk)
							}
							.frame(maxWidth: .infinity)
							.padding(.vertical, 8)
						} else if historyModel.hasMore {
							Button {
								historyModel.loadMore()
							} label: {
								Text("Load More")
									.font(.system(size: 11.5, weight: .medium))
									.foregroundColor(secondaryInk)
									.frame(maxWidth: .infinity)
									.padding(.vertical, 6)
							}
							.buttonStyle(.plain)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.04))
							)
							.padding(.top, 6)
							.onAppear {
								historyModel.loadMore()
							}
						}
					}
					.padding(.bottom, 2)
				}
				.frame(minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			}
		}
		.padding(12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
		.onAppear {
			if visibilityToken == nil {
				visibilityToken = historyModel.acquireVisibilityToken()
			}
		}
		.onDisappear {
			if let token = visibilityToken {
				visibilityToken = nil
				historyModel.releaseVisibilityToken(token)
			}
		}
		.onValueChange(of: sidebarModel.snapshot.historyPresentationToken) { _ in
			historyModel.reload()
		}
		.onValueChange(of: sidebarModel.snapshot.activeProfile?.id) { _ in
			selectedTimeRanges.removeAll()
			isFiltering = false
		}
	}
}

private struct SidebarHistoryFallbackContentView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@Binding var isPresented: Bool
	let embedded: Bool
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""
	@State private var isFiltering = false
	@State private var selectedTimeRanges: Set<HistoryTimeRangeFilter> = []

	private static let timeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}()

	private var activeTheme: SpaceTheme {
		sidebarModel.previewedTheme ?? sidebarModel.snapshot.activeTheme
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

	private var daySections: [HistoryDaySection] {
		let filtered = SidebarViewModel.filteredHistory(
			sidebarModel.snapshot.historyEntries,
			matching: searchQuery
		)
		let streamItems = filtered.map(HistoryStreamItem.init(fallbackRecord:))
		return SidebarHistoryView.filteredSections(
			SidebarHistoryViewModel.groupByDay(streamItems),
			timeRanges: selectedTimeRanges
		)
	}

	private var hasActiveFilters: Bool {
		!selectedTimeRanges.isEmpty
	}

	var body: some View {
		VStack(alignment: .leading, spacing: LibrarySearchFilterBarMetrics.sectionSpacing) {
			LibrarySearchFilterHeader(
				searchPlaceholder: "Search History…",
				filterTitle: "Filter History",
				filterHelp: "Filter History",
				searchQuery: $searchQuery,
				isFiltering: $isFiltering,
				hasActiveFilters: hasActiveFilters,
				embedded: embedded,
				colors: colors
			) {
				VStack(alignment: .leading, spacing: 6) {
					Text("Time Range")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
						.foregroundColor(secondaryInk)

					ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
						ForEach(HistoryTimeRangeFilter.allCases) { range in
							let isSelected = selectedTimeRanges.contains(range)
							LibraryFilterChipButton(
								isSelected: isSelected,
								embedded: embedded,
								colors: colors
							) {
								if isSelected {
									selectedTimeRanges.remove(range)
								} else {
									selectedTimeRanges.insert(range)
								}
							} label: {
								Text(range.title)
									.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: isSelected ? .semibold : .medium))
									.foregroundColor(primaryInk)
							}
						}
					}
				}

				if hasActiveFilters || !sidebarModel.snapshot.historyEntries.isEmpty {
					HStack(spacing: 8) {
						if hasActiveFilters {
							Button("Reset Filters") {
								selectedTimeRanges.removeAll()
							}
							.buttonStyle(.plain)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
						Spacer()
						if !sidebarModel.snapshot.historyEntries.isEmpty {
							Button("Clear History") {
								sidebarModel.clearHistory()
							}
							.buttonStyle(.plain)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
					}
				}
			}

			if daySections.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "clock.arrow.circlepath")
						.font(.system(size: 20))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(sidebarModel.snapshot.historyEntries.isEmpty && !hasActiveFilters ? "No browsing history" : "No matching history")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(daySections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.top, sectionIndex == 0 ? 2 : 10)
								.padding(.bottom, 3)

							ForEach(section.entries) { entry in
								HistoryRowView(
									entry: entry,
									favicon: sidebarModel.cachedFavicon(forURL: entry.url),
									timeDisplay: Self.timeFormatter.string(from: entry.visitedAt),
									embedded: embedded,
									colors: colors,
									onOpen: {
										sidebarModel.openHistoryURL(entry.url)
										isPresented = false
									},
									onDelete: {
										if let recordID = entry.fallbackRecordID {
											sidebarModel.deleteHistoryEntry(recordID)
										}
									}
								)
								.onAppear {
									sidebarModel.requestFaviconIfNeeded(forURL: entry.url)
								}
							}
						}
					}
					.padding(.bottom, 2)
				}
				.frame(minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			}
		}
		.padding(12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
		.onValueChange(of: sidebarModel.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
			selectedTimeRanges.removeAll()
			isFiltering = false
		}
	}
}

private struct HistoryRowView: View {
	let entry: HistoryStreamItem
	let favicon: NSImage?
	let timeDisplay: String
	let embedded: Bool
	let colors: BrowserColors
	let onOpen: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		HStack(spacing: 8) {
			Group {
				if let favicon {
					Image(nsImage: favicon)
						.resizable()
						.interpolation(.high)
						.frame(width: 14, height: 14)
						.clipShape(RoundedRectangle(cornerRadius: 3))
				} else {
					Image(systemName: "globe")
						.font(.system(size: 11.5))
						.foregroundColor(secondaryInk.opacity(0.75))
						.frame(width: 14, height: 14)
				}
			}

			VStack(alignment: .leading, spacing: 2) {
				Text(entry.displayTitle)
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				HStack(spacing: 6) {
					if !entry.hostDisplay.isEmpty {
						Text(entry.hostDisplay)
							.lineLimit(1)
							.truncationMode(.tail)
					}
					Text(timeDisplay)
						.lineLimit(1)
				}
				.font(.system(size: 10.5))
				.foregroundColor(secondaryInk)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
			.onTapGesture {
				onOpen()
			}

			if hovered {
				Button {
					onDelete()
				} label: {
					Image(systemName: "trash")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
				}
				.buttonStyle(.borderless)
				.help("Delete History Entry")
				.accessibilityLabel(Text("Delete \(entry.displayTitle)"))
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 7)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}
