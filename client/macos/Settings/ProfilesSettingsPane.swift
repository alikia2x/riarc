import SwiftUI

struct ProfilesSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	@State private var renamingProfileID: UUID?
	@State private var renameDraft: String = ""

	init(viewModel: SettingsViewModel) {
		self.viewModel = viewModel
	}

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("Keep history, logins, cookies, and extensions separate across Spaces.")
				.font(.system(size: 12.5))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.82))
				.lineSpacing(2)
				.fixedSize(horizontal: false, vertical: true)

			HStack(alignment: .top, spacing: 16) {
				profileMasterList
					.frame(width: 214)

				if let profile = viewModel.selectedProfile {
					profileDetailColumn(for: profile)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				} else {
					Spacer()
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.padding(.horizontal, 24)
		.padding(.vertical, 16)
	}

	private var profileMasterList: some View {
		VStack(spacing: 0) {
			HStack {
				Text("Your Profiles")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Spacer()
			}
			.padding(.horizontal, 12)
			.padding(.vertical, 9)

			SettingsRowDivider(isDark: isDark)

			ScrollView {
				LazyVStack(spacing: 2) {
					ForEach(viewModel.profiles) { profile in
						let isSelected = viewModel.selectedProfile?.id == profile.id
						let count = viewModel.spaceCount(for: profile.id)
						let spaceLabel = count == 1 ? "1 Space" : "\(count) Spaces"

						if renamingProfileID == profile.id {
							HStack(spacing: 6) {
								TextField("Profile name", text: $renameDraft, onCommit: {
									commitRename(for: profile.id)
								})
								.textFieldStyle(.plain)
								.font(.system(size: 12.5, weight: .medium))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

								Button("Done") {
									commitRename(for: profile.id)
								}
								.buttonStyle(.plain)
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(.accentColor)
							}
							.padding(.horizontal, 10)
							.padding(.vertical, 7)
							.background(
								RoundedRectangle(cornerRadius: 7, style: .continuous)
									.fill(Color.accentColor.opacity(isDark ? 0.24 : 0.14))
							)
						} else {
							Button {
								renamingProfileID = nil
								viewModel.selectedProfileID = profile.id
							} label: {
								HStack(spacing: 8) {
									Text(profile.name)
										.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
										.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
										.lineLimit(1)
									Spacer(minLength: 4)
									Text(spaceLabel)
										.font(.system(size: 11))
										.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								}
								.padding(.horizontal, 10)
								.padding(.vertical, 7)
								.background(
									RoundedRectangle(cornerRadius: 7, style: .continuous)
										.fill(isSelected ? Color.accentColor.opacity(isDark ? 0.24 : 0.14) : Color.clear)
								)
								.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
							}
							.buttonStyle(.plain)
						}
					}
				}
				.padding(6)
			}

			SettingsRowDivider(isDark: isDark)

			HStack(spacing: 2) {
				Button {
					renamingProfileID = nil
					viewModel.onRequestCreateProfileModal?()
				} label: {
					Image(systemName: "plus")
						.font(.system(size: 12, weight: .medium))
						.frame(width: 26, height: 24)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				.help("Create a new Profile")

				Button {
					renamingProfileID = nil
					viewModel.requestDeleteSelectedProfile()
				} label: {
					Image(systemName: "minus")
						.font(.system(size: 12, weight: .medium))
						.frame(width: 26, height: 24)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.disabled(viewModel.selectedProfile.map { !viewModel.canDeleteProfile($0.id) } ?? true)
				.foregroundColor(
					(viewModel.selectedProfile.map { viewModel.canDeleteProfile($0.id) } ?? false)
						? SettingsSurfacePalette.primaryText(isDark: isDark)
						: SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.45)
				)
				.help(
					viewModel.selectedProfile.flatMap { viewModel.deleteProfileDisabledReason($0.id) }
						?? "Delete selected Profile"
				)

				Button {
					if let selected = viewModel.selectedProfile {
						renameDraft = selected.name
						renamingProfileID = selected.id
					}
				} label: {
					Image(systemName: "square.and.pencil")
						.font(.system(size: 11.5, weight: .medium))
						.frame(width: 26, height: 24)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.disabled(viewModel.selectedProfile == nil)
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				.help("Rename selected Profile")

				Spacer()
			}
			.padding(.horizontal, 6)
			.padding(.vertical, 5)
		}
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
		)
	}

	private func commitRename(for profileID: UUID) {
		let trimmed = CreateProfileModalView.normalizedName(renameDraft)
		if !trimmed.isEmpty {
			viewModel.renameProfile(profileID, name: trimmed)
		}
		renamingProfileID = nil
	}

	private func profileDetailColumn(for profile: ProfileRecord) -> some View {
		let canOpenSettings = viewModel.canOpenInternalURL(for: profile.id)
		return ScrollView {
			VStack(alignment: .leading, spacing: 12) {
				Text("Search, Archive & Downloads")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.padding(.leading, 4)
					.padding(.top, 2)

				SettingsCard(isDark: isDark) {
					HStack {
						Text("Search engine")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer(minLength: 12)
						Picker(
							"",
							selection: Binding(
								get: { viewModel.preferences.searchEnginePreset(forProfileID: profile.id) },
								set: { preset in
									viewModel.preferences.setSearchEnginePreset(preset, forProfileID: profile.id)
									if viewModel.isDefaultProfile(profile.id) {
										viewModel.preferences.searchEnginePreset = preset
									}
								}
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

					if viewModel.preferences.searchEnginePreset(forProfileID: profile.id) == .custom {
						let currentURL = viewModel.preferences.customSearchEngineURL(forProfileID: profile.id)
						let trimmedCustomURL = currentURL.trimmingCharacters(in: .whitespacesAndNewlines)
						let showValidationWarning = !trimmedCustomURL.isEmpty
							&& !viewModel.preferences.isCustomSearchEngineURLValid(forProfileID: profile.id)

						SettingsRowDivider(isDark: isDark)

						VStack(alignment: .leading, spacing: 6) {
							HStack(spacing: 10) {
								Text("Custom URL")
									.font(.system(size: 12.5))
									.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
								TextField(
									"https://example.com/search?q=%s",
									text: Binding(
										get: { viewModel.preferences.customSearchEngineURL(forProfileID: profile.id) },
										set: { newValue in
											viewModel.preferences.setCustomSearchEngineURL(newValue, forProfileID: profile.id)
											if viewModel.isDefaultProfile(profile.id) {
												viewModel.preferences.customSearchEngineURL = newValue
											}
										}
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

					SettingsRowDivider(isDark: isDark)

					HStack {
						Text("Archive tabs after")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer(minLength: 12)
						Picker(
							"",
							selection: Binding(
								get: {
									viewModel.preferences.autoArchiveSchedule(
										forProfileID: profile.id,
										fallback: viewModel.autoArchiveSchedule
									)
								},
								set: { schedule in
									viewModel.preferences.setAutoArchiveSchedule(schedule, forProfileID: profile.id)
									if viewModel.isDefaultProfile(profile.id) {
										viewModel.setAutoArchiveSchedule(schedule)
									}
								}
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

					if viewModel.preferences.searchEnginePreset(forProfileID: profile.id) == .custom {
						let currentURL = viewModel.preferences.customSearchEngineURL(forProfileID: profile.id)
						let trimmedCustomURL = currentURL.trimmingCharacters(in: .whitespacesAndNewlines)
						let showValidationWarning = !trimmedCustomURL.isEmpty
							&& !viewModel.preferences.isCustomSearchEngineURLValid(forProfileID: profile.id)

						SettingsRowDivider(isDark: isDark)

						VStack(alignment: .leading, spacing: 6) {
							HStack(spacing: 10) {
								Text("Custom URL")
									.font(.system(size: 12.5))
									.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
								TextField(
									"https://example.com/search?q=%s",
									text: Binding(
										get: { viewModel.preferences.customSearchEngineURL(forProfileID: profile.id) },
										set: { newValue in
											viewModel.preferences.setCustomSearchEngineURL(newValue, forProfileID: profile.id)
											if viewModel.isDefaultProfile(profile.id) {
												viewModel.preferences.customSearchEngineURL = newValue
											}
										}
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

					SettingsRowDivider(isDark: isDark)

					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Download location")
								.font(.system(size: 13))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Text(viewModel.preferences.displayDownloadDirectoryName(forProfileID: profile.id))
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.lineLimit(1)
								.truncationMode(.middle)
						}
						Spacer(minLength: 8)
						if viewModel.preferences.hasCustomDownloadDirectory(forProfileID: profile.id) {
							SettingsActionPillButton(title: "Reset", isDark: isDark) {
								viewModel.resetDownloadDirectory(forProfileID: profile.id)
							}
						}
						SettingsActionPillButton(title: "Choose…", isDark: isDark) {
							viewModel.chooseDownloadDirectory(forProfileID: profile.id)
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 10)
				}

				Text("Your Data and Settings")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.padding(.leading, 4)
					.padding(.top, 2)

				SettingsCard(isDark: isDark) {
					ForEach(Array(ChromiumSettingsDestination.profileDataLinks.enumerated()), id: \.element.id) { index, destination in
						if index > 0 {
							SettingsRowDivider(isDark: isDark)
						}
						SettingsLinkRow(destination: destination, isDark: isDark, disabled: !canOpenSettings) {
							viewModel.openInternalURL(destination, profileID: profile.id)
						}
					}
				}

				if !canOpenSettings {
					Text("Add this profile to a Space to open its settings.")
						.font(.system(size: 11.5))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						.padding(.leading, 4)
				}
			}
			.padding(.bottom, 8)
		}
	}
}
