import AppKit
import SwiftUI

struct SidebarLibraryView: View {
	static let railWidth: CGFloat = 112
	static let railItemHeight: CGFloat = 78
	static let railHorizontalPadding: CGFloat = 8
	static let trafficLightTopClearance: CGFloat = 44

	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	var body: some View {
		HStack(spacing: 0) {
			leftIconRail
				.frame(width: Self.railWidth)
				.frame(maxHeight: .infinity)

			Rectangle()
				.fill(Color(nsColor: colors.border).opacity(0.65))
				.frame(width: 1)
				.frame(maxHeight: .infinity)

			contentPane
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private var leftIconRail: some View {
		VStack(spacing: 0) {
			WindowTitlebarDragArea()
				.frame(height: Self.trafficLightTopClearance)

			Spacer(minLength: 12)

			VStack(spacing: 12) {
				ForEach(SidebarLibraryTab.railTabs) { tab in
					LibraryRailItemButton(
						tab: tab,
						selected: model.selectedLibraryTab == tab,
						colors: colors
					) {
						model.selectedLibraryTab = tab
					}
				}
			}
			.padding(.horizontal, Self.railHorizontalPadding)

			Spacer(minLength: 12)

			HStack(spacing: 4) {
				LibraryBackButton(colors: colors) {
					model.closeLibrary()
				}

				Spacer(minLength: 0)
			}
			.padding(.horizontal, 8)
			.padding(.bottom, 10)
		}
	}

	private var contentPane: some View {
		ZStack {
			switch model.selectedLibraryTab {
			case .media:
				SidebarMediaView(model: model, isPresented: $isPresented)
			case .downloads:
				SidebarFullDownloadsView(model: model, isPresented: $isPresented, embedded: true)
					.id(model.snapshot.activeProfile?.id)
			case .spaces:
				SidebarSpacesCardSwitcherView(model: model, isPresented: $isPresented)
			case .archives:
				SidebarRecentArchivesView(model: model, isPresented: $isPresented, embedded: true)
					.id(model.snapshot.activeProfile?.id)
			case .history:
				SidebarHistoryView(model: model, isPresented: $isPresented, embedded: true)
					.id(model.snapshot.activeProfile?.id)
			}
		}
		.id(model.selectedLibraryTab)
	}
}

private struct LibraryRailItemButton: View {
	let tab: SidebarLibraryTab
	let selected: Bool
	let colors: BrowserColors
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			VStack(spacing: 7) {
				Image(systemName: tab.symbol)
					.font(.system(size: 20, weight: selected ? .semibold : .medium))
					.foregroundColor(
						Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
					)
					.frame(width: 28, height: 28)

				Text(tab.title)
					.font(.system(size: 11.5, weight: selected ? .semibold : .medium))
					.foregroundColor(
						Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
					)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity)
			.frame(height: SidebarLibraryView.railItemHeight)
			.padding(.horizontal, 6)
			.background(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(selected ? Color(nsColor: colors.selected) : (hovered ? Color(nsColor: colors.hover) : .clear))
			)
			.contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.accessibilityLabel(Text(tab.title))
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

private struct LibraryBackButton: View {
	let colors: BrowserColors
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: "arrow.left")
				.font(.system(size: 14, weight: .medium))
				.foregroundColor(Color(nsColor: hovered ? colors.text : colors.secondaryText))
				.frame(width: 28, height: 28)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(hovered ? Color(nsColor: colors.hover) : .clear)
				)
				.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.help("Exit Library ⇧⌘L")
		.accessibilityLabel(Text("Exit Library"))
	}
}
