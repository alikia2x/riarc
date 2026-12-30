import AppKit
import SwiftUI

// MARK: - Calm Filter & View Options Popover Content

struct HistoryFilterPopoverContent: View {
	@ObservedObject var filterState: HistoryBrowserFilterState
	let profileName: String?
	var profiles: [ProfileRecord] = []
	var selectedProfileID: UUID? = nil
	var onSelectProfile: ((UUID) -> Void)? = nil
	let canClearHistory: Bool
	let colors: BrowserColors
	var onRequestClearAll: () -> Void
	var onDismiss: () -> Void = {}

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeProfileDisplayName: String? {
		if let selectedProfileID,
		   let matched = profiles.first(where: { $0.id == selectedProfileID }) {
			return matched.name
		}
		return profileName
	}

	private var primaryInk: Color {
		colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)
	}

	private var secondaryInk: Color {
		colorScheme == .dark ? Color.white.opacity(0.58) : Color.black.opacity(0.52)
	}

	private var controlFill: Color {
		colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
	}

	private var selectedFill: Color {
		colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.92)
	}

	private var dividerColor: Color {
		colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			// Grouping segmented control
			VStack(alignment: .leading, spacing: 6) {
				Text("Group By")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(secondaryInk)
					.padding(.horizontal, 8)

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
								.padding(.vertical, 5)
								.background(
									RoundedRectangle(cornerRadius: 6.5, style: .continuous)
										.fill(selected ? selectedFill : .clear)
										.shadow(color: selected && colorScheme == .light ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
								)
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
				}
				.padding(2.5)
				.background(
					RoundedRectangle(cornerRadius: 8.5, style: .continuous)
						.fill(controlFill)
				)
			}

			Divider()
				.background(dividerColor)

			// Time range checkmark list
			VStack(alignment: .leading, spacing: 2) {
				Text("Time Range")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(secondaryInk)
					.padding(.horizontal, 8)
					.padding(.bottom, 2)

				ForEach(HistoryDateRangePreset.allCases) { preset in
					let selected = filterState.dateRange == preset
					PopoverMenuRow(
						title: preset.title,
						isSelected: selected,
						primaryInk: primaryInk,
						secondaryInk: secondaryInk,
						hoverFill: controlFill
					) {
						filterState.dateRange = preset
						onDismiss()
					}
				}
			}

			if profiles.count > 1, let onSelectProfile {
				Divider()
					.background(dividerColor)

				VStack(alignment: .leading, spacing: 2) {
					Text("Profile")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(secondaryInk)
						.padding(.horizontal, 8)
						.padding(.bottom, 2)

					ForEach(profiles) { profile in
						let isSelected = (selectedProfileID == profile.id)
						PopoverMenuRow(
							title: profile.name,
							isSelected: isSelected,
							primaryInk: primaryInk,
							secondaryInk: secondaryInk,
							hoverFill: controlFill
						) {
							onSelectProfile(profile.id)
							onDismiss()
						}
					}
				}
			} else if let displayName = activeProfileDisplayName {
				Divider()
					.background(dividerColor)

				HStack(spacing: 7) {
					Image(systemName: "person.crop.circle")
						.font(.system(size: 12.5))
						.foregroundColor(secondaryInk)
					Text(displayName)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(primaryInk)
						.lineLimit(1)
					Spacer()
					Text("Profile")
						.font(.system(size: 11))
						.foregroundColor(secondaryInk.opacity(0.8))
				}
				.padding(.horizontal, 8)
			}

			if filterState.hasNonDefaultViewOptions || canClearHistory {
				Divider()
					.background(dividerColor)

				VStack(alignment: .leading, spacing: 2) {
					if filterState.hasNonDefaultViewOptions {
						PopoverActionRow(
							title: "Reset Filters",
							role: nil,
							primaryInk: primaryInk,
							hoverFill: controlFill
						) {
							filterState.resetAllViewOptions()
							onDismiss()
						}
					}

					if canClearHistory {
						PopoverActionRow(
							title: "Clear All History…",
							role: .destructive,
							primaryInk: primaryInk,
							hoverFill: Color.red.opacity(colorScheme == .dark ? 0.18 : 0.10),
							action: onRequestClearAll
						)
					}
				}
			}
		}
		.padding(12)
		.frame(width: 232)
	}
}

private struct PopoverMenuRow: View {
	let title: String
	let isSelected: Bool
	let primaryInk: Color
	let secondaryInk: Color
	let hoverFill: Color
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 8) {
				Text(title)
					.font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
					.foregroundColor(primaryInk)
				Spacer()
				if isSelected {
					Image(systemName: "checkmark")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(primaryInk.opacity(0.85))
				}
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5.5)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(hovered ? hoverFill : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct PopoverActionRow: View {
	let title: String
	let role: ButtonRole?
	let primaryInk: Color
	let hoverFill: Color
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(role: role, action: action) {
			HStack {
				Text(title)
					.font(.system(size: 12.5, weight: .regular))
					.foregroundColor(role == .destructive ? Color.red.opacity(0.92) : primaryInk)
				Spacer()
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5.5)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(hovered ? hoverFill : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}
