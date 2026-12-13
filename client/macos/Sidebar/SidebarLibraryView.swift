import AppKit
import SwiftUI

struct SidebarLibraryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@State private var showingSettings = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 6) {
				HStack(spacing: 2) {
					ForEach(SidebarLibraryTab.allCases) { tab in
						let selected = model.selectedLibraryTab == tab
						Button {
							model.selectedLibraryTab = tab
						} label: {
							HStack(spacing: 4) {
								Image(systemName: tab.symbol)
									.font(.system(size: 11, weight: .medium))
								Text(tab.title)
									.font(.system(size: 11.5, weight: selected ? .semibold : .medium))
							}
							.foregroundColor(selected ? .primary : .secondary)
							.padding(.horizontal, 9)
							.padding(.vertical, 5)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(selected ? Color(nsColor: .controlBackgroundColor) : .clear)
							)
							.contentShape(RoundedRectangle(cornerRadius: 6))
						}
						.buttonStyle(.plain)
						.focusable(false)
						.accessibilityAddTraits(selected ? .isSelected : [])
					}
				}
				.padding(3)
				.background(
					RoundedRectangle(cornerRadius: 8)
						.fill(Color.primary.opacity(0.06))
				)

				Spacer(minLength: 4)

				Button {
					showingSettings.toggle()
				} label: {
					Image(systemName: "gearshape")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(showingSettings ? .accentColor : .secondary)
						.frame(width: 24, height: 24)
						.contentShape(RoundedRectangle(cornerRadius: 6))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Library Settings")
				.accessibilityLabel(Text("Library Settings"))
				.popover(isPresented: $showingSettings, arrowEdge: .trailing) {
					SidebarLibrarySettingsView(model: model)
						.sidebarPopoverAppearance(for: activeTheme)
				}
			}
			.padding(.horizontal, 12)
			.padding(.top, 10)
			.padding(.bottom, 8)

			Divider()

			Group {
				switch model.selectedLibraryTab {
				case .archives:
					SidebarRecentArchivesView(model: model, isPresented: $isPresented, embedded: true)
						.id(model.snapshot.activeProfile?.id)
				case .downloads:
					SidebarFullDownloadsView(model: model, isPresented: $isPresented, embedded: true)
						.id(model.snapshot.activeProfile?.id)
				case .history:
					SidebarHistoryView(model: model, isPresented: $isPresented, embedded: true)
				}
			}
		}
		.frame(width: 356)
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingSettings = false
		}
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
