import AppKit
import SwiftUI

struct ArchiveDateSection: Identifiable, Equatable {
	let id: Date
	let dayStart: Date
	let title: String
	let archives: [ArchiveRecord]
}

struct SidebarRecentArchivesView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""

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
		SidebarViewModel.filteredArchives(model.snapshot.recentArchives, matching: searchQuery)
	}

	private var dateSections: [ArchiveDateSection] {
		Self.groupByDate(filteredArchives)
	}

	private var historyProvider: SidebarHistoryProvider? {
		model.delegate as? SidebarHistoryProvider
	}

	private func cachedFavicon(for url: String) -> NSImage? {
		historyProvider?.sidebarHistoryViewModel.cachedFavicon(for: url)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				HStack(spacing: 6) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 11.5))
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
				.padding(.vertical, 6)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(embedded ? Color(nsColor: colors.border) : Color(nsColor: .separatorColor), lineWidth: 0.5)
				)

				Button("Clear All") {
					model.clearArchives()
				}
				.buttonStyle(.plain)
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(model.snapshot.recentArchives.isEmpty ? secondaryInk.opacity(0.4) : secondaryInk)
				.padding(.horizontal, 8)
				.padding(.vertical, 5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.05))
				)
				.disabled(model.snapshot.recentArchives.isEmpty)
				.help("Clear All Archived Tabs")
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
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.top, sectionIndex == 0 ? 2 : 12)
								.padding(.bottom, 4)

							ForEach(section.archives) { record in
								ArchiveRowView(
									record: record,
									favicon: cachedFavicon(for: record.url),
									relativeTimestamp: Self.relativeTimestamp(
										for: record.archivedAt,
										relativeTo: Date()
									),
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
		}
	}
}

private struct ArchiveRowView: View {
	let record: ArchiveRecord
	let favicon: NSImage?
	let relativeTimestamp: String
	let embedded: Bool
	let colors: BrowserColors
	let onRestore: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var hostDisplay: String {
		if let url = URL(string: record.url), let host = url.host, !host.isEmpty {
			return host
		}
		return record.url
	}

	private var reasonLabel: String {
		switch record.reason {
		case .closed:
			return "Closed"
		case .autoArchived:
			return "Auto-Archived"
		case .cleared:
			return "Cleared"
		}
	}

	var body: some View {
		HStack(spacing: 8) {
			SidebarFavicon(
				image: favicon,
				fallback: "globe",
				tint: embedded ? colors.tabIcon : .secondaryLabelColor
			)

			VStack(alignment: .leading, spacing: 2) {
				Text(record.title.isEmpty ? record.url : record.title)
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				HStack(spacing: 6) {
					if !hostDisplay.isEmpty {
						Text(hostDisplay)
							.lineLimit(1)
							.truncationMode(.tail)
					}
					Text(relativeTimestamp)
						.lineLimit(1)
					Text(reasonLabel)
						.padding(.horizontal, 5)
						.padding(.vertical, 1)
						.background(
							Capsule()
								.fill(embedded ? Color(nsColor: colors.hover) : Color.secondary.opacity(0.14))
						)
				}
				.font(.system(size: 10.5))
				.foregroundColor(secondaryInk)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
			.onTapGesture {
				onRestore()
			}

			HStack(spacing: 4) {
				Button {
					onRestore()
				} label: {
					Image(systemName: "arrow.uturn.backward.circle")
						.font(.system(size: 13))
						.foregroundColor(primaryInk)
				}
				.buttonStyle(.borderless)
				.help("Restore Tab")
				.accessibilityLabel(Text("Restore \(record.title.isEmpty ? record.url : record.title)"))

				Button {
					onDelete()
				} label: {
					Image(systemName: "trash")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
						.opacity(hovered ? 1.0 : 0.55)
				}
				.buttonStyle(.borderless)
				.help("Delete Archive")
				.accessibilityLabel(Text("Delete \(record.title.isEmpty ? record.url : record.title)"))
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.onHover { hovered = $0 }
	}
}
