import AppKit
import SwiftUI

struct SidebarLibraryView: View {
	static let railWidth: CGFloat = 88
	static let railItemHeight: CGFloat = 58
	static let railItemSpacing: CGFloat = 4
	static let railItemCornerRadius: CGFloat = 10
	static let railIconSize: CGFloat = 17
	static let railLabelFontSize: CGFloat = 10.5
	static let railHorizontalPadding: CGFloat = 5
	static let railItemInnerHorizontalPadding: CGFloat = 4
	static let trafficLightTopClearance: CGFloat = 40
	static let displayedRailTabs: [SidebarLibraryTab] = [
		.media,
		.downloads,
		.spaces,
		.archives,
		.history,
	]

	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var historyModelOverride: SidebarHistoryViewModel? = nil
	var initialHistoryFilterState: HistoryBrowserFilterState? = nil
	var initialHistoryFilterPopoverPresented: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func railSelectedFillColor(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.105) : Color.black.opacity(0.07)
	}

	static func railHoverFillColor(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.038)
	}

	var body: some View {
		HStack(spacing: 0) {
			leftIconRail
				.frame(width: Self.railWidth)
				.frame(maxHeight: .infinity)
				.background(
					colors.isDark
						? Color.white.opacity(0.025)
						: Color.black.opacity(0.02)
				)

			Rectangle()
				.fill(Color(nsColor: colors.border).opacity(0.38))
				.frame(width: 0.5)
				.frame(maxHeight: .infinity)

			contentPane
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(
			LinearGradient(
				colors: colors.isDark
					? [Color.white.opacity(0.03), Color.clear]
					: [Color.white.opacity(0.14), Color.clear],
				startPoint: .top,
				endPoint: .bottom
			)
		)
	}

	private var leftIconRail: some View {
		VStack(spacing: 0) {
			WindowTitlebarDragArea()
				.frame(height: Self.trafficLightTopClearance)

			Spacer(minLength: 8)

			ViewThatFits(in: .vertical) {
				railTabStack
				ScrollView(.vertical, showsIndicators: false) {
					railTabStack
				}
			}

			Spacer(minLength: 8)

			HStack(spacing: 4) {
				LibraryBackButton(colors: colors) {
					model.closeLibrary()
				}

				Spacer(minLength: 0)
			}
			.padding(.horizontal, Self.railHorizontalPadding)
			.padding(.bottom, 12)
		}
	}

	private var railTabStack: some View {
		VStack(spacing: Self.railItemSpacing) {
			ForEach(Self.displayedRailTabs) { tab in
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
	}

	private var contentPane: some View {
		ZStack {
			switch model.selectedLibraryTab {
			case .media:
				SidebarMediaView(model: model, isPresented: $isPresented)
					.transition(.opacity)
			case .downloads:
				SidebarFullDownloadsView(model: model, isPresented: $isPresented, embedded: true)
					.id(model.snapshot.activeProfile?.id)
					.transition(.opacity)
			case .spaces:
				SidebarSpacesCardSwitcherView(model: model, isPresented: $isPresented)
					.transition(.opacity)
			case .archives:
				SidebarRecentArchivesView(
					model: model,
					isPresented: $isPresented,
					embedded: true,
					historyModelOverride: historyModelOverride
				)
					.id(model.snapshot.activeProfile?.id)
					.transition(.opacity)
			case .history:
				SidebarHistoryView(
					model: model,
					isPresented: $isPresented,
					embedded: true,
					historyModel: historyModelOverride,
					initialFilterState: initialHistoryFilterState,
					initialFilterPopoverPresented: initialHistoryFilterPopoverPresented
				)
					.id(model.snapshot.activeProfile?.id)
					.transition(.opacity)
			}
		}
		.animation(
			(reduceMotion || ArcMotion.shouldReduceMotion) ? nil : .easeInOut(duration: 0.16),
			value: model.selectedLibraryTab
		)
	}
}

private struct LibraryRailItemButton: View {
	let tab: SidebarLibraryTab
	let selected: Bool
	let colors: BrowserColors
	let action: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			VStack(spacing: 5) {
				Image(systemName: tab.symbol)
					.font(.system(size: SidebarLibraryView.railIconSize, weight: selected ? .semibold : .regular))
					.foregroundColor(
						Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
					)
					.frame(width: 22, height: 20)
					.scaleEffect(selected && !reduceMotion && !ArcMotion.shouldReduceMotion ? 1.06 : 1.0)
					.animation(
						(reduceMotion || ArcMotion.shouldReduceMotion) ? nil : .spring(response: 0.22, dampingFraction: 0.72),
						value: selected
					)

				Text(tab.title)
					.font(.system(size: SidebarLibraryView.railLabelFontSize, weight: selected ? .semibold : .medium))
					.foregroundColor(
						Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
					)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.minimumScaleFactor(0.92)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity)
			.frame(height: SidebarLibraryView.railItemHeight)
			.padding(.horizontal, SidebarLibraryView.railItemInnerHorizontalPadding)
			.background(
				RoundedRectangle(cornerRadius: SidebarLibraryView.railItemCornerRadius, style: .continuous)
					.fill(
						selected
							? SidebarLibraryView.railSelectedFillColor(isDark: colors.isDark)
							: (hovered ? SidebarLibraryView.railHoverFillColor(isDark: colors.isDark) : .clear)
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: SidebarLibraryView.railItemCornerRadius, style: .continuous))
		}
		.buttonStyle(ArcPressableButtonStyle())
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
				.font(.system(size: 13.5, weight: .medium))
				.foregroundColor(Color(nsColor: hovered ? colors.text : colors.secondaryText))
				.frame(width: 30, height: 30)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(hovered ? Color(nsColor: colors.hover) : .clear)
				)
				.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.buttonStyle(ArcPressableButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(ArcTooltipContent(title: "Exit Library"), isHovered: hovered, placement: .above)
		.accessibilityLabel(Text("Exit Library"))
	}
}
