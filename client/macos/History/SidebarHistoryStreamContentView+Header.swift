import AppKit
import SwiftUI

extension SidebarHistoryStreamContentView {
	// MARK: - Single Calm Header Row

	var searchHeaderBar: some View {
		HStack(spacing: LibrarySearchFilterBarMetrics.headerControlSpacing) {
			HStack(spacing: LibrarySearchFilterBarMetrics.searchContentSpacing) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: LibrarySearchFilterBarMetrics.searchIconSize, weight: .semibold))
					.foregroundColor(secondaryInk)

				TextField("Search History…", text: $filterState.rawSearchText)
					.textFieldStyle(.plain)
					.font(.system(size: LibrarySearchFilterBarMetrics.searchFontSize))
					.foregroundColor(primaryInk)
					.focused($isSearchFocused)

				if !filterState.rawSearchText.isEmpty {
					Button {
						filterState.rawSearchText = ""
						syncBackendSearchQuery(immediate: true)
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: LibrarySearchFilterBarMetrics.clearIconSize))
							.foregroundColor(secondaryInk)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, LibrarySearchFilterBarMetrics.searchHorizontalPadding)
			.frame(height: HistoryLayoutMetrics.headerControlHeight)
			.background(
				RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
					.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
			)
			.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

			Button {
				isFilterPopoverPresented.toggle()
			} label: {
				ZStack(alignment: .topTrailing) {
					Image(systemName: "slider.horizontal.3")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterIconSize, weight: .medium))
						.foregroundColor(
							(filterHovered || isFilterPopoverPresented || filterState.hasNonDefaultViewOptions)
								? primaryInk
								: secondaryInk
						)
						.frame(width: HistoryLayoutMetrics.headerControlHeight, height: HistoryLayoutMetrics.headerControlHeight)

					if filterState.hasNonDefaultViewOptions {
						Circle()
							.fill(primaryInk.opacity(0.75))
							.frame(width: 5, height: 5)
							.offset(x: -7, y: 7)
					}
				}
				.background(
					RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
						.fill(headerButtonFill(hovered: filterHovered || isFilterPopoverPresented, active: filterState.hasNonDefaultViewOptions))
				)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { filterHovered = $0 }
			.arcHoverTransition(value: filterHovered)
			.help("Filter & View Options")
			.accessibilityLabel(Text("Filter & View Options"))
			.popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
				HistoryFilterPopoverContent(
					filterState: filterState,
					profileName: profileLabel,
					profiles: sidebarModel.snapshot.profiles,
					selectedProfileID: historyModel.activeProfileID ?? sidebarModel.snapshot.activeProfile?.id,
					onSelectProfile: { profileID in
						historyModel.selectProfile(profileID)
					},
					canClearHistory: historyModel.canClearHistory,
					colors: colors,
					onRequestClearAll: {
						isFilterPopoverPresented = false
						filterState.pendingSiteDeletion = nil
						filterState.confirmingClearAll = false
						sidebarModel.requestClearHistory()
					},
					onDismiss: {
						isFilterPopoverPresented = false
					}
				)
			}

			Button {
				StageFullHistoryWindowController.shared.present(
					sidebarModel: sidebarModel,
					historyModel: historyModel,
					filterState: filterState,
					relativeTo: hostWindow
				)
			} label: {
				Image(systemName: "arrow.up.left.and.arrow.down.right")
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(expandHovered ? primaryInk : secondaryInk)
					.frame(width: HistoryLayoutMetrics.headerControlHeight, height: HistoryLayoutMetrics.headerControlHeight)
					.background(
						RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
							.fill(headerButtonFill(hovered: expandHovered, active: false))
					)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { expandHovered = $0 }
			.arcHoverTransition(value: expandHovered)
			.help("Open Full History")
			.accessibilityLabel(Text("Open Full History"))
		}
	}

	private func headerButtonFill(hovered: Bool, active: Bool) -> Color {
		if active {
			return embedded ? Color(nsColor: colors.selected) : Color.primary.opacity(0.12)
		}
		if hovered {
			return embedded ? Color(nsColor: colors.selected).opacity(0.8) : Color.primary.opacity(0.10)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)
	}

	// MARK: - Conditional Quiet Active Filter Line (Hidden at Rest)

	var activeFilterSummaryLine: some View {
		HStack(spacing: 10) {
			if filterState.viewMode == .bySite {
				quietDismissibleToken("By Site") {
					filterState.viewMode = .byDate
				}
			}

			if filterState.dateRange != .all {
				quietDismissibleToken(filterState.dateRange.title) {
					filterState.dateRange = .all
				}
			}

			if let site = filterState.activeSiteBadge {
				quietDismissibleToken(site) {
					filterState.clearSiteFilter()
				}
			}

			Spacer(minLength: 4)

			if let site = filterState.activeSiteBadge {
				let siteCount = HistoryBrowserEngine.entriesForDomain(site, in: historyModel.entries).count
				if siteCount > 0 {
					Button("Clear Site") {
						requestSiteDeletion(domain: site)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(Color.red.opacity(colors.isDark ? 0.88 : 0.82))
				}
			}

			Button("Reset") {
				if let anim = HistoryLayoutMetrics.expandAnimation(reduceMotion: reduceMotion) {
					withAnimation(anim) { filterState.resetAllViewOptions() }
				} else {
					filterState.resetAllViewOptions()
				}
			}
			.buttonStyle(.plain)
			.focusable(false)
			.font(.system(size: 11, weight: .medium))
			.foregroundColor(secondaryInk)
		}
		.padding(.horizontal, 4)
		.padding(.top, 1)
	}

	private func quietDismissibleToken(_ label: String, onDismiss: @escaping () -> Void) -> some View {
		Button(action: onDismiss) {
			HStack(spacing: 4) {
				Text(label)
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(primaryInk.opacity(0.85))
					.lineLimit(1)
				Image(systemName: "xmark")
					.font(.system(size: 8.5, weight: .semibold))
					.foregroundColor(secondaryInk)
			}
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help("Remove \(label)")
	}

	// MARK: - Confirmation & Selection Bars (Only Shown When Active)

	func siteDeletionConfirmationCard(_ pending: PendingHistorySiteDeletion) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Delete \(pending.count) \(pending.count == 1 ? "visit" : "visits") from \(pending.domain)?")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(primaryInk)
			HStack(spacing: 6) {
				Button("Cancel") {
					filterState.pendingSiteDeletion = nil
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(secondaryInk)
				.padding(.horizontal, 10)
				.padding(.vertical, 4.5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
				)

				Button("Delete") {
					filterState.confirmPendingSiteDeletion(from: historyModel)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 11, weight: .semibold))
				.foregroundColor(.white)
				.padding(.horizontal, 10)
				.padding(.vertical, 4.5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(Color.red.opacity(0.88))
				)

				Spacer(minLength: 0)
			}
		}
		.padding(10)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color.red.opacity(colors.isDark ? 0.16 : 0.08))
		)
	}

	var selectionActionBar: some View {
		HStack(spacing: 8) {
			Text("\(filterState.selection.count) selected")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(primaryInk)

			Spacer(minLength: 4)

			Button("Done") {
				filterState.selection.clear()
			}
			.buttonStyle(.plain)
			.focusable(false)
			.font(.system(size: 11.5, weight: .medium))
			.foregroundColor(secondaryInk)

			Button("Delete") {
				deleteSelectedEntries()
			}
			.buttonStyle(.plain)
			.focusable(false)
			.font(.system(size: 11, weight: .semibold))
			.foregroundColor(.white)
			.padding(.horizontal, 10)
			.padding(.vertical, 4)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(Color.red.opacity(0.88))
			)
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.14))
		)
	}
}
