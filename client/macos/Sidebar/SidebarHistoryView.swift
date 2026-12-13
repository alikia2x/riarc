import AppKit
import SwiftUI

struct SidebarHistoryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@State private var searchQuery = ""

	private static let relativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .abbreviated
		return formatter
	}()

	private var filteredHistory: [HistoryEntryRecord] {
		SidebarViewModel.filteredHistory(model.snapshot.historyEntries, matching: searchQuery)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("History")
					.font(.system(size: 13, weight: .semibold))
				Spacer()
				Button("Clear History") {
					model.clearHistory()
				}
				.buttonStyle(.borderless)
				.font(.system(size: 11.5))
				.disabled(model.snapshot.historyEntries.isEmpty)
			}

			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5))
					.foregroundColor(.secondary)
				TextField("Search history...", text: $searchQuery)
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

			if filteredHistory.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "clock.arrow.circlepath")
						.font(.system(size: 20))
						.foregroundColor(.secondary)
					Text(model.snapshot.historyEntries.isEmpty ? "No browsing history" : "No matching history")
						.font(.system(size: 12))
						.foregroundColor(.secondary)
				}
				.frame(maxWidth: .infinity, minHeight: 160, maxHeight: 260)
			} else {
				ScrollView(.vertical) {
					LazyVStack(spacing: 4) {
						ForEach(filteredHistory) { entry in
							HistoryRowView(
								entry: entry,
								relativeTimestamp: Self.relativeFormatter.localizedString(
									for: entry.lastVisitedAt,
									relativeTo: Date()
								),
								onOpen: {
									model.openHistoryURL(entry.url)
									isPresented = false
								},
								onDelete: {
									model.deleteHistoryEntry(entry.id)
								}
							)
						}
					}
				}
				.frame(minHeight: 160, maxHeight: 260)
			}
		}
		.padding(12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil)
		.id(model.snapshot.activeProfile?.id)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
		}
	}
}

private struct HistoryRowView: View {
	let entry: HistoryEntryRecord
	let relativeTimestamp: String
	let onOpen: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

	private var hostDisplay: String {
		if let url = URL(string: entry.url), let host = url.host, !host.isEmpty {
			return host
		}
		return entry.url
	}

	private var visitLabel: String {
		entry.visitCount == 1 ? "1 visit" : "\(entry.visitCount) visits"
	}

	var body: some View {
		HStack(spacing: 8) {
			VStack(alignment: .leading, spacing: 2) {
				Text(entry.title.isEmpty ? entry.url : entry.title)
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
					Text(visitLabel)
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
				onOpen()
			}

			Button {
				onDelete()
			} label: {
				Image(systemName: "trash")
					.font(.system(size: 12))
					.foregroundColor(.secondary)
			}
			.buttonStyle(.borderless)
			.help("Delete History Entry")
			.accessibilityLabel(Text("Delete \(entry.title.isEmpty ? entry.url : entry.title)"))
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
