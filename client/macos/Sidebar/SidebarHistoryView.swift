import AppKit
import SwiftUI

struct SidebarHistoryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	var historyModel: SidebarHistoryViewModel? = nil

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

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 6) {
				Text("History")
					.font(.system(size: 13, weight: .semibold))
					.foregroundColor(primaryInk)
				if historyModel.isLoadingInitial && !historyModel.entries.isEmpty {
					ProgressView()
						.controlSize(.mini)
						.scaleEffect(0.75)
				}
				Spacer()
				Button("Clear History") {
					historyModel.clearHistory()
				}
				.buttonStyle(.plain)
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(historyModel.canClearHistory ? secondaryInk : secondaryInk.opacity(0.4))
				.padding(.horizontal, 8)
				.padding(.vertical, 4)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.05))
				)
				.disabled(!historyModel.canClearHistory)
			}

			HistorySearchField(
				text: $historyModel.searchQuery,
				embedded: embedded,
				colors: colors,
				onClear: {
					historyModel.updateSearchQuery("", immediate: true)
				}
			)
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
			} else if historyModel.daySections.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "clock.arrow.circlepath")
						.font(.system(size: 20))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(historyModel.trimmedSearchQuery.isEmpty ? "No browsing history" : "No matching history")
						.font(.system(size: 12))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(historyModel.daySections.enumerated()), id: \.element.id) { sectionIndex, section in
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
	}
}

private struct SidebarHistoryFallbackContentView: View {
	@ObservedObject var sidebarModel: SidebarViewModel
	@Binding var isPresented: Bool
	let embedded: Bool
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""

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
		return SidebarHistoryViewModel.groupByDay(streamItems)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("History")
					.font(.system(size: 13, weight: .semibold))
					.foregroundColor(primaryInk)
				Spacer()
				Button("Clear History") {
					sidebarModel.clearHistory()
				}
				.buttonStyle(.plain)
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(sidebarModel.snapshot.historyEntries.isEmpty ? secondaryInk.opacity(0.4) : secondaryInk)
				.padding(.horizontal, 8)
				.padding(.vertical, 4)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.05))
				)
				.disabled(sidebarModel.snapshot.historyEntries.isEmpty)
			}

			HistorySearchField(
				text: $searchQuery,
				embedded: embedded,
				colors: colors,
				onClear: { searchQuery = "" }
			)

			if daySections.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "clock.arrow.circlepath")
						.font(.system(size: 20))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(sidebarModel.snapshot.historyEntries.isEmpty ? "No browsing history" : "No matching history")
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
									favicon: nil,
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
		}
	}
}

private struct HistorySearchField: View {
	@Binding var text: String
	let embedded: Bool
	let colors: BrowserColors
	let onClear: () -> Void

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		HStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 11.5))
				.foregroundColor(secondaryInk)
			TextField("Search history...", text: $text)
				.textFieldStyle(.plain)
				.font(.system(size: 12.5))
				.foregroundColor(primaryInk)
			if !text.isEmpty {
				Button {
					onClear()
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
		.environment(\.colorScheme, colors.isDark ? .dark : .light)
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

	private var visitLabel: String {
		entry.visitCount == 1 ? "1 visit" : "\(entry.visitCount) visits"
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
					Text(visitLabel)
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
				onOpen()
			}

			Button {
				onDelete()
			} label: {
				Image(systemName: "trash")
					.font(.system(size: 12))
					.foregroundColor(secondaryInk)
					.opacity(hovered ? 1.0 : 0.45)
			}
			.buttonStyle(.borderless)
			.help("Delete History Entry")
			.accessibilityLabel(Text("Delete \(entry.displayTitle)"))
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 7)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.onHover { hovered = $0 }
	}
}
