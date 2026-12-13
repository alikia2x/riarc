import AppKit
import SwiftUI

struct SidebarRecentArchivesView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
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

	private var filteredArchives: [ArchiveRecord] {
		SidebarViewModel.filteredArchives(model.snapshot.recentArchives, matching: searchQuery)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("Recent Archives")
					.font(.system(size: 13, weight: .semibold))
				Spacer()
				Button("Clear All") {
					model.clearArchives()
				}
				.buttonStyle(.borderless)
				.font(.system(size: 11.5))
				.disabled(model.snapshot.recentArchives.isEmpty)
			}

			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5))
					.foregroundColor(.secondary)
				TextField("Search archives...", text: $searchQuery)
					.textFieldStyle(.plain)
					.font(.system(size: 12))
				if !searchQuery.isEmpty {
					Button {
						searchQuery = ""
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 11.5))
							.foregroundColor(.secondary)
					}
					.buttonStyle(.plain)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5)
			.background(
				RoundedRectangle(cornerRadius: 7)
					.fill(Color(nsColor: .controlBackgroundColor))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 7)
					.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
			)

			if filteredArchives.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "archivebox")
						.font(.system(size: 20))
						.foregroundColor(.secondary)
					Text(model.snapshot.recentArchives.isEmpty ? "No archived tabs" : "No matching archives")
						.font(.system(size: 12))
						.foregroundColor(.secondary)
				}
				.frame(maxWidth: .infinity, minHeight: 160, maxHeight: 220)
			} else {
				ScrollView(.vertical) {
					LazyVStack(spacing: 4) {
						ForEach(filteredArchives) { record in
							ArchiveRowView(
								record: record,
								relativeTimestamp: Self.relativeTimestamp(
									for: record.archivedAt,
									relativeTo: Date()
								),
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
				.frame(minHeight: 160, maxHeight: 220)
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
		.frame(maxWidth: embedded ? .infinity : nil)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
		}
	}
}

private struct ArchiveRowView: View {
	let record: ArchiveRecord
	let relativeTimestamp: String
	let onRestore: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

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
			VStack(alignment: .leading, spacing: 2) {
				Text(record.title.isEmpty ? record.url : record.title)
					.font(.system(size: 12.5, weight: .medium))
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
								.fill(Color.secondary.opacity(0.14))
						)
				}
				.font(.system(size: 10.5))
				.foregroundColor(.secondary)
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
				}
				.buttonStyle(.borderless)
				.help("Restore Tab")
				.accessibilityLabel(Text("Restore \(record.title.isEmpty ? record.url : record.title)"))

				Button {
					onDelete()
				} label: {
					Image(systemName: "trash")
						.font(.system(size: 12))
						.foregroundColor(.secondary)
				}
				.buttonStyle(.borderless)
				.help("Delete Archive")
				.accessibilityLabel(Text("Delete \(record.title.isEmpty ? record.url : record.title)"))
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 7)
				.fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
		)
		.onHover { hovered = $0 }
	}
}
