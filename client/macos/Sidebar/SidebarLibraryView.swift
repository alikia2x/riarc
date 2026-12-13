import AppKit
import SwiftUI

struct SidebarLibraryView: View {
	static let railWidth: CGFloat = 82
	static let trafficLightTopClearance: CGFloat = 44

	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var showingSettings = false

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
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingSettings = false
		}
	}

	private var leftIconRail: some View {
		VStack(spacing: 4) {
			Color.clear
				.frame(height: Self.trafficLightTopClearance)

			VStack(spacing: 6) {
				ForEach(SidebarLibraryTab.allCases) { tab in
					LibraryRailItemButton(
						tab: tab,
						selected: model.selectedLibraryTab == tab,
						showsActivityBadge: tab == .downloads && model.snapshot.hasActiveDownloads,
						colors: colors,
						reduceMotion: reduceMotion
					) {
						model.selectedLibraryTab = tab
					}
				}
			}
			.padding(.horizontal, 7)

			Spacer(minLength: 8)

			VStack(spacing: 6) {
				Button {
					showingSettings.toggle()
				} label: {
					Image(systemName: "gearshape")
						.font(.system(size: 13, weight: .medium))
						.foregroundColor(showingSettings ? Color(nsColor: colors.text) : Color(nsColor: colors.toolbarIcon))
						.frame(width: 28, height: 24)
						.background(
							RoundedRectangle(cornerRadius: 6, style: .continuous)
								.fill(showingSettings ? Color(nsColor: colors.selected) : .clear)
						)
						.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Library Settings")
				.accessibilityLabel(Text("Library Settings"))
				.popover(isPresented: $showingSettings, arrowEdge: .trailing) {
					SidebarLibrarySettingsView(model: model)
						.sidebarPopoverAppearance(for: activeTheme)
				}

				LibraryExitButton(colors: colors, reduceMotion: reduceMotion) {
					model.closeLibrary()
				}
			}
			.padding(.horizontal, 7)
			.padding(.bottom, 10)
		}
	}

	@ViewBuilder
	private var contentPane: some View {
		switch model.selectedLibraryTab {
		case .downloads:
			SidebarFullDownloadsView(model: model, isPresented: $isPresented, embedded: true)
				.id(model.snapshot.activeProfile?.id)
		case .spaces:
			SidebarSpacesCardSwitcherView(model: model, isPresented: $isPresented)
		case .archives:
			SidebarRecentArchivesView(model: model, isPresented: $isPresented, embedded: true)
				.id(model.snapshot.activeProfile?.id)
		case .history:
			VStack(spacing: 0) {
				SidebarHistoryView(model: model, isPresented: $isPresented, embedded: true)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color(nsColor: colors.isDark
								? NSColor(white: 0.12, alpha: 0.55)
								: NSColor(white: 1.0, alpha: 0.58)))
					)
					.padding(10)
				Spacer(minLength: 0)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		}
	}
}

private struct LibraryRailItemButton: View {
	let tab: SidebarLibraryTab
	let selected: Bool
	let showsActivityBadge: Bool
	let colors: BrowserColors
	let reduceMotion: Bool
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			VStack(spacing: 4) {
				ZStack(alignment: .topTrailing) {
					Image(systemName: tab.symbol)
						.font(.system(size: 15.5, weight: selected ? .semibold : .regular))
						.foregroundColor(
							Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
						)
						.frame(width: 24, height: 22)

					if showsActivityBadge {
						Circle()
							.fill(Color.accentColor)
							.frame(width: 6, height: 6)
							.offset(x: 2, y: -1)
					}
				}

				Text(tab.title)
					.font(.system(size: 10, weight: selected ? .semibold : .medium))
					.foregroundColor(
						Color(nsColor: selected ? colors.text : (hovered ? colors.text : colors.secondaryText))
					)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 7)
			.padding(.horizontal, 4)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(
						Color(
							nsColor: selected
								? colors.selected
								: (hovered ? colors.hover : .clear)
						)
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered || selected)
		.accessibilityLabel(Text(tab.title))
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

private struct LibraryExitButton: View {
	let colors: BrowserColors
	let reduceMotion: Bool
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 4) {
				Image(systemName: "arrow.left")
					.font(.system(size: 10, weight: .semibold))
				Text("Exit Library")
					.font(.system(size: 10, weight: .medium))
					.lineLimit(1)
					.minimumScaleFactor(0.85)
			}
			.foregroundColor(Color(nsColor: hovered ? colors.text : colors.secondaryText))
			.frame(maxWidth: .infinity)
			.padding(.vertical, 6)
			.padding(.horizontal, 4)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(hovered ? Color(nsColor: colors.hover) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.help("Exit Library ⇧⌘L")
		.accessibilityLabel(Text("Exit Library"))
	}
}

private struct SidebarLibrarySettingsView: View {
	@ObservedObject var model: SidebarViewModel

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Tab Lifecycle Schedules")
				.font(.system(size: 12.5, weight: .semibold))

			HStack {
				Text("Auto-Archive")
					.font(.system(size: 12))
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
				.frame(width: 132)
			}

			HStack {
				Text("Tab Sleep")
					.font(.system(size: 12))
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
				.frame(width: 132)
			}
		}
		.padding(12)
		.frame(width: 260)
	}
}
