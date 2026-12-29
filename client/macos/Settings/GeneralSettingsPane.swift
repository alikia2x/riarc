import SwiftUI

struct GeneralSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		ScrollView {
			VStack(spacing: 14) {
				SettingsCard(isDark: isDark) {
					SettingsToggleRow(
						title: "Warn before quitting",
						isOn: Binding(
							get: { viewModel.preferences.warnBeforeQuitting },
							set: { viewModel.preferences.warnBeforeQuitting = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsToggleRow(
						title: "Pin new extensions to Toolbar",
						isOn: Binding(
							get: { viewModel.preferences.pinNewExtensionsToToolbar },
							set: { viewModel.preferences.pinNewExtensionsToToolbar = $0 }
						),
						isDark: isDark
					)
				}

				SettingsCard(isDark: isDark) {
					HStack {
						HStack(spacing: 5) {
							Text("Archive tabs after")
								.font(.system(size: 13))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Image(systemName: "info.circle")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.help("Archive inactive tabs after this time.")
						}
						Spacer(minLength: 12)
						Picker(
							"",
							selection: Binding(
								get: { viewModel.autoArchiveSchedule },
								set: { viewModel.setAutoArchiveSchedule($0) }
							)
						) {
							ForEach(AutoArchiveSchedule.allCases, id: \.self) { schedule in
								Text(schedule.displayName).tag(schedule)
							}
						}
						.labelsHidden()
						.pickerStyle(.menu)
						.fixedSize()
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					SettingsRowDivider(isDark: isDark)

					HStack {
						Text("Sleep inactive tabs after")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer(minLength: 12)
						Picker(
							"",
							selection: Binding(
								get: { viewModel.tabSleepSchedule },
								set: { viewModel.setTabSleepSchedule($0) }
							)
						) {
							ForEach(TabSleepSchedule.allCases, id: \.self) { schedule in
								Text(schedule.displayName).tag(schedule)
							}
						}
						.labelsHidden()
						.pickerStyle(.menu)
						.fixedSize()
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)
				}

				SettingsCard(isDark: isDark) {
					HStack {
						Text("Search engine")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer(minLength: 12)
						Picker(
							"",
							selection: Binding(
								get: { viewModel.preferences.searchEnginePreset },
								set: { viewModel.preferences.searchEnginePreset = $0 }
							)
						) {
							ForEach(SearchEnginePreset.allCases) { preset in
								Text(preset.displayName).tag(preset)
							}
						}
						.labelsHidden()
						.pickerStyle(.menu)
						.fixedSize()
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					if viewModel.preferences.searchEnginePreset == .custom {
						let trimmedCustomURL = viewModel.preferences.customSearchEngineURL
							.trimmingCharacters(in: .whitespacesAndNewlines)
						let showValidationWarning = !trimmedCustomURL.isEmpty
							&& !viewModel.preferences.isCustomSearchEngineURLValid

						SettingsRowDivider(isDark: isDark)

						VStack(alignment: .leading, spacing: 6) {
							HStack(spacing: 10) {
								Text("Custom URL")
									.font(.system(size: 12.5))
									.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
								TextField(
									"https://example.com/search?q=%s",
									text: Binding(
										get: { viewModel.preferences.customSearchEngineURL },
										set: { viewModel.preferences.customSearchEngineURL = $0 }
									)
								)
								.textFieldStyle(.roundedBorder)
								.font(.system(size: 12))
							}

							Text(
								showValidationWarning
									? "Use an http:// or https:// URL with %s for your search."
									: "Use %s where your search goes."
							)
							.font(.system(size: 11))
							.foregroundColor(
								showValidationWarning
									? Color.orange
									: SettingsSurfacePalette.secondaryText(isDark: isDark)
							)
						}
						.padding(.horizontal, 14)
						.padding(.vertical, 10)
					}
				}

				SettingsCard(isDark: isDark) {
					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Download location")
								.font(.system(size: 13))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Text(viewModel.preferences.displayDownloadDirectoryName)
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.lineLimit(1)
								.truncationMode(.middle)
						}
						Spacer(minLength: 8)
						if !viewModel.preferences.downloadDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
							SettingsActionPillButton(title: "Reset", isDark: isDark) {
								viewModel.resetDownloadDirectory()
							}
						}
						SettingsActionPillButton(title: "Choose…", isDark: isDark) {
							viewModel.chooseDownloadDirectory()
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 10)

					SettingsRowDivider(isDark: isDark)

					SettingsToggleRow(
						title: "Ask where to save each file",
						isOn: Binding(
							get: { viewModel.preferences.promptForDownload },
							set: { viewModel.preferences.promptForDownload = $0 }
						),
						isDark: isDark
					)
				}

				SettingsCard(isDark: isDark) {
					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Default browser")
								.font(.system(size: 13, weight: .regular))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Text(viewModel.isDefaultBrowser ? "RiArc is your default browser." : "Set RiArc as your default web browser.")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						}
						Spacer(minLength: 8)
						if viewModel.isDefaultBrowser {
							Label("Default", systemImage: "checkmark.circle.fill")
								.font(.system(size: 12, weight: .medium))
								.foregroundColor(.green)
						} else {
							SettingsActionPillButton(title: "Set as Default", isDark: isDark) {
								viewModel.requestSetAsDefaultBrowser()
							}
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 11)

					SettingsRowDivider(isDark: isDark)

					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Profiles")
								.font(.system(size: 13, weight: .regular))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Text("Keep logins, cookies, and browsing data separate.")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						}
						Spacer(minLength: 12)
						SettingsActionPillButton(title: "Profile Settings", isDark: isDark) {
							viewModel.selectTab(.profiles)
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 11)

					SettingsRowDivider(isDark: isDark)

					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Import from another browser")
								.font(.system(size: 13, weight: .regular))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Text("Bring over Spaces, bookmarks, history, extensions, and more.")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						}
						Spacer(minLength: 12)
						SettingsActionPillButton(title: "Import…", isDark: isDark) {
							viewModel.requestOpenImportWizard()
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 11)
				}

				SoftwareUpdateSettingsCard(
					viewModel: viewModel,
					updater: viewModel.updater,
					isDark: isDark
				)
			}
			.padding(.horizontal, 28)
			.padding(.vertical, 20)
		}
	}
}
