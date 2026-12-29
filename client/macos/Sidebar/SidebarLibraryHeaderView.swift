import AppKit
import SwiftUI

enum LibrarySearchFilterBarMetrics {
	static let outerPadding: CGFloat = 12
	static let headerTopPadding: CGFloat = 12
	static let headerBottomPadding: CGFloat = 10
	static let sectionSpacing: CGFloat = 10
	static let headerControlHeight: CGFloat = 36
	static let headerControlSpacing: CGFloat = 6
	static let headerCornerRadius: CGFloat = 10
	static let searchHorizontalPadding: CGFloat = 10
	static let searchContentSpacing: CGFloat = 8
	static let searchIconSize: CGFloat = 15
	static let searchFontSize: CGFloat = 14
	static let clearIconSize: CGFloat = 13
	static let filterIconSize: CGFloat = 15
	static let filterFontSize: CGFloat = 13
	static let filterHorizontalPadding: CGFloat = 10
	static let filterContentSpacing: CGFloat = 4
	static let filterDrawerSpacing: CGFloat = 12
	static let filterTitleFontSize: CGFloat = 14
	static let filterSectionLabelFontSize: CGFloat = 11.5
	static let filterChipCornerRadius: CGFloat = 8
	static let filterChipFontSize: CGFloat = 12
	static let filterChipHorizontalPadding: CGFloat = 10
	static let filterChipVerticalPadding: CGFloat = 6
	static let drawerAnimationResponse: Double = 0.24
	static let drawerAnimationDamping: Double = 0.88

	static func drawerAnimation(reduceMotion: Bool) -> Animation? {
		reduceMotion ? nil : .spring(response: drawerAnimationResponse, dampingFraction: drawerAnimationDamping)
	}
}

struct LibrarySearchFilterHeader<FilterContent: View>: View {
	let searchPlaceholder: String
	let filterTitle: String
	let filterHelp: String
	@Binding var searchQuery: String
	@Binding var isFiltering: Bool
	let hasActiveFilters: Bool
	let embedded: Bool
	let colors: BrowserColors
	var onClearSearch: (() -> Void)? = nil
	@ViewBuilder let filterContent: () -> FilterContent

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var filterButtonHovered = false
	@State private var doneButtonHovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var searchBackgroundFill: Color {
		embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor)
	}

	private var filterBackgroundFill: Color {
		if hasActiveFilters {
			return embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22)
		}
		if filterButtonHovered {
			return embedded ? Color(nsColor: colors.selected).opacity(0.75) : Color.primary.opacity(0.10)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)
	}

	private var doneBackgroundFill: Color {
		if doneButtonHovered {
			return embedded ? Color(nsColor: colors.selected) : Color.primary.opacity(0.14)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.08)
	}

	var body: some View {
		ZStack(alignment: .topLeading) {
			if isFiltering {
				VStack(alignment: .leading, spacing: LibrarySearchFilterBarMetrics.filterDrawerSpacing) {
					HStack {
						Text(filterTitle)
							.font(.system(size: LibrarySearchFilterBarMetrics.filterTitleFontSize, weight: .semibold))
							.foregroundColor(primaryInk)

						Spacer()

						Button("Done") {
							setFiltering(false)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: .medium))
						.foregroundColor(primaryInk)
						.padding(.horizontal, 12)
						.padding(.vertical, 6)
						.background(
							RoundedRectangle(cornerRadius: LibrarySearchFilterBarMetrics.filterChipCornerRadius, style: .continuous)
								.fill(doneBackgroundFill)
						)
						.onHover { doneButtonHovered = $0 }
					}
					.frame(minHeight: LibrarySearchFilterBarMetrics.headerControlHeight)

					filterContent()
				}
				.transition(
					reduceMotion
						? .identity
						: .asymmetric(
							insertion: .opacity.combined(with: .move(edge: .top)),
							removal: .opacity.combined(with: .move(edge: .top))
						)
				)
			} else {
				HStack(spacing: LibrarySearchFilterBarMetrics.headerControlSpacing) {
					HStack(spacing: LibrarySearchFilterBarMetrics.searchContentSpacing) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: LibrarySearchFilterBarMetrics.searchIconSize, weight: .semibold))
							.foregroundColor(secondaryInk)
						TextField(searchPlaceholder, text: $searchQuery)
							.textFieldStyle(.plain)
							.font(.system(size: LibrarySearchFilterBarMetrics.searchFontSize, weight: .regular))
							.foregroundColor(primaryInk)
						if !searchQuery.isEmpty {
							Button {
								if let onClearSearch {
									onClearSearch()
								} else {
									searchQuery = ""
								}
							} label: {
								Image(systemName: "xmark.circle.fill")
									.font(.system(size: LibrarySearchFilterBarMetrics.clearIconSize))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.plain)
							.accessibilityLabel(Text("Clear Search"))
						}
					}
					.padding(.horizontal, LibrarySearchFilterBarMetrics.searchHorizontalPadding)
					.frame(height: LibrarySearchFilterBarMetrics.headerControlHeight)
					.background(
						RoundedRectangle(cornerRadius: LibrarySearchFilterBarMetrics.headerCornerRadius, style: .continuous)
							.fill(searchBackgroundFill)
					)
					.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

					Button {
						setFiltering(true)
					} label: {
						HStack(spacing: LibrarySearchFilterBarMetrics.filterContentSpacing) {
							Image(systemName: "line.3.horizontal.decrease.circle")
								.font(.system(size: LibrarySearchFilterBarMetrics.filterIconSize, weight: .medium))
							Text("Filter")
								.font(.system(size: LibrarySearchFilterBarMetrics.filterFontSize, weight: .medium))
						}
						.foregroundColor(primaryInk)
						.padding(.horizontal, LibrarySearchFilterBarMetrics.filterHorizontalPadding)
						.frame(height: LibrarySearchFilterBarMetrics.headerControlHeight)
						.background(
							RoundedRectangle(cornerRadius: LibrarySearchFilterBarMetrics.headerCornerRadius, style: .continuous)
								.fill(filterBackgroundFill)
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { filterButtonHovered = $0 }
					.help(filterHelp)
				}
				.transition(reduceMotion ? .identity : .opacity)
			}
		}
		.clipped()
		.animation(LibrarySearchFilterBarMetrics.drawerAnimation(reduceMotion: reduceMotion), value: isFiltering)
	}

	private func setFiltering(_ filtering: Bool) {
		if let animation = LibrarySearchFilterBarMetrics.drawerAnimation(reduceMotion: reduceMotion) {
			withAnimation(animation) {
				isFiltering = filtering
			}
		} else {
			isFiltering = filtering
		}
	}
}

struct LibraryFilterChipButton<Label: View>: View {
	let isSelected: Bool
	let embedded: Bool
	let colors: BrowserColors
	let action: () -> Void
	@ViewBuilder let label: () -> Label

	@State private var hovered = false

	private var backgroundFill: Color {
		if isSelected {
			return embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22)
		}
		if hovered {
			return embedded ? Color(nsColor: colors.selected).opacity(0.65) : Color.primary.opacity(0.10)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)
	}

	var body: some View {
		Button(action: action) {
			label()
				.padding(.horizontal, LibrarySearchFilterBarMetrics.filterChipHorizontalPadding)
				.padding(.vertical, LibrarySearchFilterBarMetrics.filterChipVerticalPadding)
				.background(
					RoundedRectangle(cornerRadius: LibrarySearchFilterBarMetrics.filterChipCornerRadius, style: .continuous)
						.fill(backgroundFill)
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
	}
}
