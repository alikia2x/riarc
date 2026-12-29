import AppKit
import SwiftUI

enum LibrarySearchFilterBarMetrics {
	static let outerPadding: CGFloat = 12
	static let sectionSpacing: CGFloat = 10
	static let headerControlHeight: CGFloat = 36
	static let headerControlSpacing: CGFloat = 6
	static let headerCornerRadius: CGFloat = 10
	static let searchHorizontalPadding: CGFloat = 10
	static let searchContentSpacing: CGFloat = 7
	static let searchIconSize: CGFloat = 13.5
	static let searchFontSize: CGFloat = 13.5
	static let clearIconSize: CGFloat = 12
	static let filterIconSize: CGFloat = 13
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
