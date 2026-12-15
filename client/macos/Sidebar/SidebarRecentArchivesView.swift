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
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var searchQuery = ""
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

	private var filteredArchives: [ArchiveRecord] {
		Self.filteredArchives(
			model.snapshot.recentArchives,
			matching: searchQuery,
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

	private func cachedFavicon(for url: String) -> NSImage? {
		historyProvider?.sidebarHistoryViewModel.cachedFavicon(for: url)
			?? model.cachedFavicon(forURL: url)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			if isFiltering {
				filterPanelView
					.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
			} else {
				HStack(spacing: 8) {
					HStack(spacing: 6) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 12))
							.foregroundColor(secondaryInk)
						TextField("Search Archive…", text: $searchQuery)
							.textFieldStyle(.plain)
							.font(.system(size: 12.5))
							.foregroundColor(primaryInk)
						if !searchQuery.isEmpty {
							Button {
								searchQuery = ""
							} label: {
								Image(systemName: "xmark.circle.fill")
									.font(.system(size: 11.5))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.plain)
							.accessibilityLabel(Text("Clear Search"))
						}
					}
					.padding(.horizontal, 9)
					.padding(.vertical, 7)
					.background(
						RoundedRectangle(cornerRadius: 9, style: .continuous)
							.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
					)
					.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

					Button {
						withAnimation(ArcMotion.swiftUISpring(response: 0.24, reduceMotion: reduceMotion)) {
							isFiltering = true
						}
					} label: {
						HStack(spacing: 5) {
							Image(systemName: "line.3.horizontal.decrease.circle")
								.font(.system(size: 12.5, weight: .medium))
							Text("Filter")
								.font(.system(size: 12.5, weight: .medium))
						}
						.foregroundColor(primaryInk)
						.padding(.horizontal, 10)
						.padding(.vertical, 7)
						.background(
							RoundedRectangle(cornerRadius: 9, style: .continuous)
								.fill(
									hasActiveFilters
										? (embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22))
										: (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
								)
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Filter Archived Tabs")
				}
				.transition(reduceMotion ? .identity : .opacity)
			}

			if dateSections.isEmpty {
				VStack(spacing: 8) {
					Image(systemName: "archivebox")
						.font(.system(size: 24))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(model.snapshot.recentArchives.isEmpty ? "No Archived Tabs" : "No Matching Archives")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: 11.5, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 6)
								.padding(.top, sectionIndex == 0 ? 2 : 12)
								.padding(.bottom, 4)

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
									onDelete: {
										model.deleteArchive(record.id)
									}
								)
							}
						}
					}
					.padding(.bottom, 8)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			}

			if !embedded {
				Divider()

				VStack(spacing: 6) {
					HStack {
						Text("Auto-Archive")
							.font(.system(size: 11.5))
							.foregroundColor(.secondary)
						Spacer()
						Picker(
							"Auto-Archive",
							selection: Binding(
								get: { model.snapshot.autoArchiveSchedule },
								set: { model.setAutoArchiveSchedule($0) }
							)
						) {
							ForEach(AutoArchiveSchedule.allCases, id: \.self) { schedule in
								Text(schedule.displayName).tag(schedule)
							}
						}
						.labelsHidden()
						.controlSize(.small)
						.frame(width: 128)
					}

					HStack {
						Text("Tab Sleep")
							.font(.system(size: 11.5))
							.foregroundColor(.secondary)
						Spacer()
						Picker(
							"Tab Sleep",
							selection: Binding(
								get: { model.snapshot.tabSleepSchedule },
								set: { model.setTabSleepSchedule($0) }
							)
						) {
							ForEach(TabSleepSchedule.allCases, id: \.self) { schedule in
								Text(schedule.displayName).tag(schedule)
							}
						}
						.labelsHidden()
						.controlSize(.small)
						.frame(width: 128)
					}
				}
			}
		}
		.padding(12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
			selectedCloseKinds.removeAll()
			selectedSpaceIDs.removeAll()
			isFiltering = false
		}
	}

	private var filterPanelView: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack {
				Text("Filter Archived Tabs")
					.font(.system(size: 14, weight: .semibold))
					.foregroundColor(primaryInk)

				Spacer()

				Button("Done") {
					withAnimation(ArcMotion.swiftUISpring(response: 0.24, reduceMotion: reduceMotion)) {
						isFiltering = false
					}
				}
				.buttonStyle(.plain)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(primaryInk)
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.08))
				)
			}

			VStack(alignment: .leading, spacing: 6) {
				Text("How was the tab closed?")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(secondaryInk)

				ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
					ForEach(ArchiveCloseKindFilter.allCases) { kind in
						let isSelected = selectedCloseKinds.contains(kind)
						Button {
							withAnimation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion)) {
								if isSelected {
									selectedCloseKinds.remove(kind)
								} else {
									selectedCloseKinds.insert(kind)
								}
							}
						} label: {
							Text(kind.title)
								.font(.system(size: 12, weight: isSelected ? .semibold : .medium))
								.foregroundColor(primaryInk)
								.padding(.horizontal, 10)
								.padding(.vertical, 6)
								.background(
									RoundedRectangle(cornerRadius: 8, style: .continuous)
										.fill(
											isSelected
												? (embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22))
												: (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
										)
								)
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
				}
			}

			if !model.snapshot.spaces.isEmpty {
				VStack(alignment: .leading, spacing: 6) {
					Text("Where was the tab?")
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(secondaryInk)

					ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
						ForEach(model.snapshot.spaces) { space in
							let isSelected = selectedSpaceIDs.contains(space.id)
							Button {
								withAnimation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion)) {
									if isSelected {
										selectedSpaceIDs.remove(space.id)
									} else {
										selectedSpaceIDs.insert(space.id)
									}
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
										.font(.system(size: 12, weight: isSelected ? .semibold : .medium))
										.foregroundColor(primaryInk)
										.lineLimit(1)
								}
								.padding(.horizontal, 10)
								.padding(.vertical, 6)
								.background(
									RoundedRectangle(cornerRadius: 8, style: .continuous)
										.fill(
											isSelected
												? (embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22))
												: (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
										)
								)
							}
							.buttonStyle(.plain)
							.focusable(false)
						}
					}
				}
			}
		}
	}
}

private struct ArchiveRowView: View {
	let record: ArchiveRecord
	let favicon: NSImage?
	let displayURL: String
	let embedded: Bool
	let colors: BrowserColors
	let onRestore: () -> Void
	let onDelete: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		HStack(spacing: 10) {
			Group {
				if let favicon {
					Image(nsImage: favicon)
						.renderingMode(.original)
						.resizable()
						.interpolation(.high)
						.scaledToFit()
						.frame(width: 17, height: 17)
						.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
				} else {
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.08))
						.frame(width: 22, height: 22)
				}
			}
			.frame(width: 24, height: 24)
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text(record.title.isEmpty ? displayURL : record.title)
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text(displayURL)
					.font(.system(size: 11))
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
				HStack(spacing: 6) {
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
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		.onHover { hovered = $0 }
		.animation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion), value: hovered)
	}
}
