import AppKit
import SwiftUI

extension StageFullHistoryView {
	// MARK: - Left Navigation Pane

	var leftNavigationPane: some View {
		VStack(alignment: .leading, spacing: 16) {
			WindowTitlebarDragArea()
				.frame(height: SidebarLibraryView.trafficLightTopClearance)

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
								.onAppear {
									if let first = site.entries.first {
										historyModel.requestFaviconIfNeeded(for: first.url)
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
