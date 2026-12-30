import SwiftUI

struct AdvancedSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		ScrollView {
			VStack(spacing: 14) {
				SettingsCard(isDark: isDark) {
					SettingsIconToggleRow(
						title: "Haptic feedback when reordering tabs",
						symbolName: "hand.tap.fill",
						badgeColor: Color(red: 0.16, green: 0.52, blue: 0.96),
						isOn: Binding(
							get: { viewModel.preferences.hapticFeedbackOnReorder },
							set: { viewModel.preferences.hapticFeedbackOnReorder = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Show full URL in sidebar toolbar",
						symbolName: "link",
						badgeColor: Color(red: 0.94, green: 0.24, blue: 0.32),
						isOn: Binding(
							get: { viewModel.preferences.showFullURLInToolbar },
							set: { viewModel.preferences.showFullURLInToolbar = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Clean tracking parameters when copying URLs",
						subtitle: "Remove tracking parameters when copying links.",
						symbolName: "sparkles",
						badgeColor: Color(red: 0.94, green: 0.24, blue: 0.32),
						isOn: Binding(
							get: { viewModel.preferences.stripTrackingParametersOnCopy },
							set: { viewModel.preferences.stripTrackingParametersOnCopy = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Restore windows from previous session",
						symbolName: "arrow.counterclockwise",
						badgeColor: Color(red: 0.16, green: 0.52, blue: 0.96),
						isOn: Binding(
							get: { viewModel.preferences.restoreWindowsFromPreviousSession },
							set: { viewModel.preferences.restoreWindowsFromPreviousSession = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Auto PiP when leaving video tab",
						symbolName: "pip.enter",
						badgeColor: Color(red: 0.56, green: 0.34, blue: 0.96),
						isOn: Binding(
							get: { viewModel.preferences.autoPiPOnLeaveVideoTab },
							set: { viewModel.preferences.autoPiPOnLeaveVideoTab = $0 }
						),
						isDark: isDark
					)
				}

				HStack(spacing: 10) {
					SettingsActionPillButton(title: "More Settings…", isDark: isDark) {
						viewModel.openActiveProfileInternalURL(.allSettings)
					}
					Spacer()
					SettingsActionPillButton(title: "Reset Defaults", isDark: isDark) {
						viewModel.preferences.resetAllPreferences()
						viewModel.setAutoArchiveSchedule(.twelveHours)
						viewModel.setTabSleepSchedule(.thirtyMinutes)
						viewModel.actionDelegate?.settingsShortcutsDidChange(viewModel.preferences)
					}
				}
				.padding(.top, 2)
			}
			.padding(.horizontal, 28)
			.padding(.vertical, 20)
		}
	}
}
