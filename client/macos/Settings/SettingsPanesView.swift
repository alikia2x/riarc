import AppKit
import SwiftUI

struct SettingsRootView: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		ZStack {
			SettingsSurfacePalette.windowBackground(isDark: colorScheme == .dark)
				.ignoresSafeArea()

			switch viewModel.selectedTab {
			case .general:
				GeneralSettingsPane(viewModel: viewModel)
			case .profiles:
				ProfilesSettingsPane(viewModel: viewModel)
			case .links:
				LinksSettingsPane(viewModel: viewModel)
			case .shortcuts:
				ShortcutsSettingsPane(viewModel: viewModel)
			case .advanced:
				AdvancedSettingsPane(viewModel: viewModel)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

private enum SettingsSurfacePalette {
	static func windowBackground(isDark: Bool) -> Color {
		isDark
			? Color(red: 0.145, green: 0.141, blue: 0.141)
			: Color(red: 0.945, green: 0.945, blue: 0.952)
	}

	static func cardBackground(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.055)
			: Color.white.opacity(0.86)
	}

	static func cardBorder(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.09)
			: Color.black.opacity(0.08)
	}

	static func rowDivider(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.075)
			: Color.black.opacity(0.07)
	}

	static func secondaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color.white.opacity(hovered ? 0.16 : 0.11)
		}
		return Color.black.opacity(hovered ? 0.10 : 0.06)
	}

	static func primaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.93) : Color(white: 0.11)
	}

	static func secondaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.58) : Color(white: 0.40)
	}
}

// MARK: - General Pane

private struct GeneralSettingsPane: View {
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

private struct SoftwareUpdateSettingsCard: View {
	@ObservedObject var viewModel: SettingsViewModel
	@ObservedObject var updater: AppUpdaterController
	let isDark: Bool

	var body: some View {
		SettingsCard(isDark: isDark) {
			HStack(spacing: 12) {
				SettingsColorIconBadge(
					symbolName: "arrow.triangle.2.circlepath",
					color: Color(red: 0.22, green: 0.48, blue: 0.96)
				)

				VStack(alignment: .leading, spacing: 2) {
					Text("Software Update")
						.font(.system(size: 13, weight: .medium))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					Text(updater.versionInfo.combinedVersionSummary)
						.font(.system(size: 11.5))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						.lineLimit(1)
						.truncationMode(.tail)
				}

				Spacer(minLength: 10)

				updatePrimaryActionButton
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 11)

			if updater.state != .idle {
				SettingsRowDivider(isDark: isDark)
				updateStatusSection
					.padding(.horizontal, 14)
					.padding(.vertical, 10)
			}

			SettingsRowDivider(isDark: isDark)

			SettingsToggleRow(
				title: "Automatically check for updates",
				isOn: Binding(
					get: { viewModel.preferences.automaticallyChecksForUpdates },
					set: { viewModel.preferences.automaticallyChecksForUpdates = $0 }
				),
				isDark: isDark
			)

			SettingsRowDivider(isDark: isDark)

			HStack {
				Text("Update channel")
					.font(.system(size: 13))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				Spacer(minLength: 12)
				Picker(
					"",
					selection: Binding(
						get: { viewModel.preferences.updateChannel },
						set: { viewModel.preferences.updateChannel = $0 }
					)
				) {
					ForEach(UpdateChannel.allCases) { channel in
						Text(channel.displayName).tag(channel)
					}
				}
				.labelsHidden()
				.pickerStyle(.menu)
				.fixedSize()
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 9)
		}
	}

	@ViewBuilder
	private var updatePrimaryActionButton: some View {
		switch updater.state {
		case .idle, .upToDate:
			SettingsActionPillButton(title: "Check for Updates…", isDark: isDark) {
				viewModel.checkForUpdates()
			}
		case .checking:
			SettingsActionPillButton(title: "Checking…", isDark: isDark, disabled: true) {}
		case .available:
			SettingsActionPillButton(title: "Download Update", isDark: isDark, prominent: true) {
				viewModel.downloadAvailableUpdate()
			}
		case .downloading:
			SettingsActionPillButton(title: "Cancel", isDark: isDark) {
				viewModel.cancelUpdateDownload()
			}
		case .verifying:
			SettingsActionPillButton(title: "Verifying…", isDark: isDark, disabled: true) {}
		case .readyToInstall:
			SettingsActionPillButton(title: "Restart to Update", isDark: isDark, prominent: true) {
				viewModel.installAndRelaunchUpdate()
			}
		case .installing:
			SettingsActionPillButton(title: "Restarting…", isDark: isDark, disabled: true) {}
		case .failed:
			SettingsActionPillButton(title: "Try Again", isDark: isDark) {
				viewModel.checkForUpdates()
			}
		}
	}

	@ViewBuilder
	private var updateStatusSection: some View {
		switch updater.state {
		case .idle:
			EmptyView()
		case .checking:
			HStack(spacing: 8) {
				ProgressView()
					.controlSize(.small)
				Text("Checking for updates…")
					.font(.system(size: 12))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Spacer()
			}
		case .upToDate:
			HStack(spacing: 7) {
				Image(systemName: "checkmark.circle.fill")
					.font(.system(size: 12.5))
					.foregroundColor(.green)
				Text("RiArc is up to date.")
					.font(.system(size: 12))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				Spacer()
			}
		case .available(let release):
			VStack(alignment: .leading, spacing: 6) {
				HStack(spacing: 7) {
					Image(systemName: "arrow.down.circle.fill")
						.font(.system(size: 12.5))
						.foregroundColor(.accentColor)
					Text("RiArc \(release.displayVersion) is available")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					Spacer()
				}
				if !release.releaseNotes.isEmpty {
					ScrollView {
						Text(release.releaseNotes)
							.font(.system(size: 11.5))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
							.lineSpacing(2)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					.frame(maxHeight: 84)
					.padding(.horizontal, 10)
					.padding(.vertical, 7)
					.background(
						RoundedRectangle(cornerRadius: 7, style: .continuous)
							.fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.035))
					)
				}
			}
		case .downloading(let release, let downloadedBytes, let totalBytes):
			VStack(alignment: .leading, spacing: 6) {
				HStack {
					Text("Downloading RiArc \(release.displayVersion)…")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					Spacer()
					Text(Self.formatDownloadProgress(downloaded: downloadedBytes, total: totalBytes))
						.font(.system(size: 11.5).monospacedDigit())
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				}
				if let fraction = updater.state.downloadFraction {
					ProgressView(value: fraction)
						.progressViewStyle(.linear)
				} else {
					ProgressView()
						.progressViewStyle(.linear)
				}
			}
		case .verifying(let release):
			HStack(spacing: 8) {
				ProgressView()
					.controlSize(.small)
				Text("Verifying RiArc \(release.displayVersion)…")
					.font(.system(size: 12))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Spacer()
			}
		case .readyToInstall(let release, _):
			HStack(spacing: 7) {
				Image(systemName: "checkmark.circle.fill")
					.font(.system(size: 12.5))
					.foregroundColor(.green)
				Text("RiArc \(release.displayVersion) is ready to install.")
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				Spacer()
			}
		case .installing(let release):
			HStack(spacing: 8) {
				ProgressView()
					.controlSize(.small)
				Text("Preparing to restart and install RiArc \(release.displayVersion)…")
					.font(.system(size: 12))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Spacer()
			}
		case .failed(let message):
			HStack(spacing: 7) {
				Image(systemName: "exclamationmark.triangle.fill")
					.font(.system(size: 12))
					.foregroundColor(.orange)
				Text(message)
					.font(.system(size: 12))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.fixedSize(horizontal: false, vertical: true)
				Spacer()
			}
		}
	}

	private static func formatDownloadProgress(downloaded: Int64, total: Int64?) -> String {
		let formatter = ByteCountFormatter()
		formatter.allowedUnits = [.useMB, .useKB]
		formatter.countStyle = .file
		if let total, total > 0 {
			let percent = Int((Double(downloaded) / Double(total) * 100.0).rounded())
			return "\(min(100, max(0, percent)))% (\(formatter.string(fromByteCount: downloaded)) / \(formatter.string(fromByteCount: total)))"
		}
		return formatter.string(fromByteCount: downloaded)
	}
}

// MARK: - Profiles Pane

private struct ProfilesSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	@State private var renamingProfileID: UUID?
	@State private var renameDraft: String = ""

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("Keep history, logins, cookies, and extensions separate across Spaces.")
				.font(.system(size: 12.5))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.82))
				.lineSpacing(2)
				.fixedSize(horizontal: false, vertical: true)

			HStack(alignment: .top, spacing: 18) {
				profileMasterList
					.frame(width: 228)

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
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Spacer()
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 10)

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
								.padding(.horizontal, 12)
								.padding(.vertical, 9)
								.background(
									RoundedRectangle(cornerRadius: 8, style: .continuous)
										.fill(isSelected ? Color.accentColor.opacity(isDark ? 0.24 : 0.14) : Color.clear)
								)
								.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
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
						if !viewModel.preferences.downloadDirectoryPath(forProfileID: profile.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.padding(.leading, 4)
					.padding(.top, 4)

				SettingsCard(isDark: isDark) {
					ForEach(Array(ChromiumSettingsDestination.profileDataLinks.enumerated()), id: \.element.id) { index, destination in
						if index > 0 {
							SettingsRowDivider(isDark: isDark)
						}
						let isBuiltInSearch = destination == .searchEngines
						SettingsLinkRow(destination: destination, isDark: isDark, disabled: !isBuiltInSearch && !canOpenSettings) {
							if isBuiltInSearch {
								viewModel.openSearchSettings()
							} else {
								viewModel.openInternalURL(destination, profileID: profile.id)
							}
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

// MARK: - Links Pane

private struct LinksSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	@State private var isComposerPresented = false
	@State private var editingRuleID: UUID? = nil
	@State private var patternDraft: String = ""
	@State private var destinationDraft: AirTrafficControlDestination = .littleArc(profileID: nil)
	@State private var editingRuleEnabled: Bool = true

	private var isDark: Bool { colorScheme == .dark }

	private var trimmedPatternDraft: String {
		AirTrafficControlMatcher.normalizedPattern(patternDraft)
	}

	private var isPatternDraftValid: Bool {
		AirTrafficControlMatcher.isValidPattern(trimmedPatternDraft)
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 18) {
				// 1. External Links Default Destination
				VStack(alignment: .leading, spacing: 8) {
					Text("External Links")
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						.padding(.leading, 4)

					SettingsCard(isDark: isDark) {
						VStack(alignment: .leading, spacing: 6) {
							HStack(spacing: 12) {
								VStack(alignment: .leading, spacing: 2) {
									Text("Open external links in")
										.font(.system(size: 13))
										.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
									Text(viewModel.preferences.externalLinkDefaultDestination.summaryText)
										.font(.system(size: 11.5))
										.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
										.fixedSize(horizontal: false, vertical: true)
								}
								Spacer(minLength: 12)
								Picker(
									"",
									selection: Binding(
										get: { viewModel.preferences.externalLinkDefaultDestination },
										set: { viewModel.preferences.externalLinkDefaultDestination = $0 }
									)
								) {
									ForEach(ExternalLinkDefaultDestination.allCases) { option in
										Text(option.displayName).tag(option)
									}
								}
								.labelsHidden()
								.pickerStyle(.menu)
								.fixedSize()
							}
						}
						.padding(.horizontal, 14)
						.padding(.vertical, 11)

						SettingsRowDivider(isDark: isDark)

						HStack {
							Text("Archive Little Arcs after")
								.font(.system(size: 13))
								.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
							Spacer(minLength: 12)
							Picker(
								"",
								selection: Binding(
									get: { viewModel.preferences.littleArcAutoArchiveSchedule },
									set: { viewModel.preferences.littleArcAutoArchiveSchedule = $0 }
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

						SettingsToggleRow(
							title: "Open Little Arc when clicking links with \u{2325} held",
							isOn: Binding(
								get: { viewModel.preferences.optionClickOpensLittleArc },
								set: { viewModel.preferences.optionClickOpensLittleArc = $0 }
							),
							isDark: isDark
						)
					}
				}

				// 2. Air Traffic Control
				VStack(alignment: .leading, spacing: 8) {
					HStack(alignment: .center) {
						VStack(alignment: .leading, spacing: 2) {
							Text("Air Traffic Control")
								.font(.system(size: 11.5, weight: .semibold))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
							Text("Send links from other apps straight to a Space or Little Arc. The first matching route wins.")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						}
						Spacer(minLength: 12)
						SettingsActionPillButton(
							title: "New Route",
							isDark: isDark,
							disabled: isComposerPresented && editingRuleID == nil,
							prominent: false
						) {
							beginAddingRule()
						}
					}
					.padding(.horizontal, 4)

					if isComposerPresented {
						ruleComposerCard
					}

					SettingsCard(isDark: isDark) {
						let rules = viewModel.preferences.airTrafficControlRules
						if rules.isEmpty {
							HStack(spacing: 12) {
								SettingsColorIconBadge(
									symbolName: "arrow.triangle.branch",
									color: Color(red: 0.25, green: 0.48, blue: 0.96)
								)
								VStack(alignment: .leading, spacing: 2) {
									Text("No routes yet")
										.font(.system(size: 13, weight: .medium))
										.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
									Text("Route links like github.com, *.figma.com, or linear.app/team/* to any Space or Little Arc.")
										.font(.system(size: 11.5))
										.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
										.fixedSize(horizontal: false, vertical: true)
								}
								Spacer(minLength: 8)
							}
							.padding(.horizontal, 14)
							.padding(.vertical, 12)
						} else {
							ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
								if index > 0 {
									SettingsRowDivider(isDark: isDark)
								}
								AirTrafficControlRuleRow(
									rule: rule,
									index: index,
									totalCount: rules.count,
									viewModel: viewModel,
									isDark: isDark,
									onToggle: { enabled in
										viewModel.setAirTrafficControlRuleEnabled(enabled, id: rule.id)
									},
									onMoveUp: {
										viewModel.moveAirTrafficControlRule(id: rule.id, offset: -1)
									},
									onMoveDown: {
										viewModel.moveAirTrafficControlRule(id: rule.id, offset: 1)
									},
									onEdit: {
										beginEditingRule(rule)
									},
									onDelete: {
										if editingRuleID == rule.id {
											cancelComposer()
										}
										viewModel.removeAirTrafficControlRule(id: rule.id)
									}
								)
							}
						}
					}
				}

				// 3. Link Peek
				VStack(alignment: .leading, spacing: 8) {
					VStack(alignment: .leading, spacing: 2) {
						Text("Link Peek")
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						Text("Preview links without opening a new tab.")
							.font(.system(size: 11.5))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					}
					.padding(.leading, 4)

					SettingsCard(isDark: isDark) {
						SettingsToggleRow(
							title: "Shift-click links to open in Peek",
							isOn: Binding(
								get: { viewModel.preferences.peekOnShiftClick },
								set: { viewModel.preferences.peekOnShiftClick = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Open external links from Pinned & Favorites in Peek",
							isOn: Binding(
								get: { viewModel.preferences.peekFromPinnedAndFavorites },
								set: { viewModel.preferences.peekFromPinnedAndFavorites = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Expand Peek into Split View",
							isOn: Binding(
								get: { viewModel.preferences.peekAllowPromoteToSplit },
								set: { viewModel.preferences.peekAllowPromoteToSplit = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Close Peek when switching Spaces",
							isOn: Binding(
								get: { viewModel.preferences.dismissPeekOnSpaceSwitch },
								set: { viewModel.preferences.dismissPeekOnSpaceSwitch = $0 }
							),
							isDark: isDark
						)
					}
				}
			}
			.padding(.horizontal, 28)
			.padding(.vertical, 20)
		}
	}

	private var ruleComposerCard: some View {
		let showValidationWarning = !trimmedPatternDraft.isEmpty && !isPatternDraftValid
		return SettingsCard(isDark: isDark) {
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					Text("When URL matches")
						.font(.system(size: 12.5))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						.frame(width: 120, alignment: .leading)

					TextField("github.com, *.figma.com, linear.app/team/*", text: $patternDraft)
						.textFieldStyle(.roundedBorder)
						.font(.system(size: 12.5))
						.onSubmit {
							commitComposer()
						}
				}

				if showValidationWarning {
					Text("Enter a domain or path pattern without spaces (for example, github.com or *.figma.com).")
						.font(.system(size: 11))
						.foregroundColor(.orange)
						.padding(.leading, 130)
				}

				HStack(spacing: 10) {
					Text("Open in")
						.font(.system(size: 12.5))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						.frame(width: 120, alignment: .leading)

					Picker("", selection: $destinationDraft) {
						Text("Little Arc")
							.tag(AirTrafficControlDestination.littleArc(profileID: nil))
						if !viewModel.spaces.isEmpty {
							Divider()
							ForEach(viewModel.spaces) { space in
								Text(viewModel.displayTitle(for: .space(space.id)))
									.tag(AirTrafficControlDestination.space(space.id))
							}
						}
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.fixedSize()

					Spacer()

					SettingsActionPillButton(title: "Cancel", isDark: isDark) {
						cancelComposer()
					}

					SettingsActionPillButton(
						title: editingRuleID == nil ? "Add Route" : "Save",
						isDark: isDark,
						disabled: !isPatternDraftValid,
						prominent: true
					) {
						commitComposer()
					}
				}
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 12)
		}
	}

	private func beginAddingRule() {
		editingRuleID = nil
		patternDraft = ""
		destinationDraft = viewModel.defaultAirTrafficControlDestination
		editingRuleEnabled = true
		isComposerPresented = true
	}

	private func beginEditingRule(_ rule: AirTrafficControlRule) {
		editingRuleID = rule.id
		patternDraft = rule.pattern
		if case .space(let spaceID) = rule.destination, viewModel.space(for: spaceID) == nil {
			destinationDraft = viewModel.defaultAirTrafficControlDestination
		} else if case .littleArc = rule.destination {
			destinationDraft = .littleArc(profileID: nil)
		} else {
			destinationDraft = rule.destination
		}
		editingRuleEnabled = rule.isEnabled
		isComposerPresented = true
	}

	private func cancelComposer() {
		isComposerPresented = false
		editingRuleID = nil
		patternDraft = ""
	}

	private func commitComposer() {
		guard isPatternDraftValid else { return }
		if let editingRuleID {
			_ = viewModel.updateAirTrafficControlRule(
				id: editingRuleID,
				pattern: trimmedPatternDraft,
				destination: destinationDraft,
				isEnabled: editingRuleEnabled
			)
		} else {
			_ = viewModel.addAirTrafficControlRule(
				pattern: trimmedPatternDraft,
				destination: destinationDraft
			)
		}
		cancelComposer()
	}
}

private struct AirTrafficControlRuleRow: View {
	let rule: AirTrafficControlRule
	let index: Int
	let totalCount: Int
	@ObservedObject var viewModel: SettingsViewModel
	let isDark: Bool
	let onToggle: (Bool) -> Void
	let onMoveUp: () -> Void
	let onMoveDown: () -> Void
	let onEdit: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

	var body: some View {
		HStack(spacing: 10) {
			Toggle(
				"",
				isOn: Binding(
					get: { rule.isEnabled },
					set: { onToggle($0) }
				)
			)
			.labelsHidden()
			.toggleStyle(.switch)
			.controlSize(.small)

			Text(rule.pattern)
				.font(.system(size: 12.5, weight: .medium, design: .monospaced))
				.foregroundColor(
					SettingsSurfacePalette.primaryText(isDark: isDark)
						.opacity(rule.isEnabled ? 1.0 : 0.45)
				)
				.lineLimit(1)
				.truncationMode(.middle)

			Image(systemName: "arrow.right")
				.font(.system(size: 10, weight: .semibold))
				.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.65))

			destinationBadge
				.opacity(rule.isEnabled ? 1.0 : 0.5)

			Spacer(minLength: 8)

			HStack(spacing: 3) {
				if totalCount > 1 {
					ruleIconButton(
						symbol: "chevron.up",
						disabled: index == 0,
						help: "Move route up",
						action: onMoveUp
					)
					ruleIconButton(
						symbol: "chevron.down",
						disabled: index == totalCount - 1,
						help: "Move route down",
						action: onMoveDown
					)
				}
				ruleIconButton(
					symbol: "pencil",
					disabled: false,
					help: "Edit route",
					action: onEdit
				)
				ruleIconButton(
					symbol: "trash",
					disabled: false,
					help: "Delete route",
					isDestructive: true,
					action: onDelete
				)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 9)
		.background(hovered ? Color.white.opacity(isDark ? 0.035 : 0.35) : Color.clear)
		.onHover { hovered = $0 }
	}

	@ViewBuilder
	private var destinationBadge: some View {
		switch rule.destination {
		case .space(let spaceID):
			if let space = viewModel.space(for: spaceID) {
				let badgeNSColor = LittleArcTopBarView.accentNSColor(for: space.theme)
				let dotNSColor = isDark ? (badgeNSColor.blended(withFraction: 0.30, of: .white) ?? badgeNSColor) : badgeNSColor
				HStack(spacing: 6) {
					Circle()
						.fill(Color(nsColor: dotNSColor))
						.frame(width: 8, height: 8)
					Text(viewModel.displayTitle(for: rule.destination))
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						.lineLimit(1)
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 3)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color(nsColor: badgeNSColor).opacity(isDark ? 0.22 : 0.13))
				)
			} else {
				HStack(spacing: 5) {
					Image(systemName: "exclamationmark.triangle.fill")
						.font(.system(size: 10))
						.foregroundColor(.orange)
					Text("Deleted Space")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.orange)
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 3)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color.orange.opacity(isDark ? 0.18 : 0.12))
				)
			}

		case .littleArc:
			HStack(spacing: 5) {
				Image(systemName: "macwindow")
					.font(.system(size: 10.5, weight: .medium))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Text(viewModel.displayTitle(for: rule.destination))
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					.lineLimit(1)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.055))
			)
		}
	}

	private func ruleIconButton(
		symbol: String,
		disabled: Bool,
		help: String,
		isDestructive: Bool = false,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(
					disabled
						? SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.28)
						: (isDestructive
							? Color.red.opacity(isDark ? 0.85 : 0.78)
							: SettingsSurfacePalette.secondaryText(isDark: isDark))
				)
				.frame(width: 24, height: 24)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.help(help)
	}
}

// MARK: - Shortcuts Pane

private struct ShortcutsSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		HStack(alignment: .top, spacing: 18) {
			VStack(spacing: 0) {
				HStack(spacing: 8) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 12))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					TextField(
						"Search shortcuts…",
						text: $viewModel.shortcutSearchQuery
					)
					.textFieldStyle(.plain)
					.font(.system(size: 12.5))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					if !viewModel.shortcutSearchQuery.isEmpty {
						Button {
							viewModel.shortcutSearchQuery = ""
						} label: {
							Image(systemName: "xmark.circle.fill")
								.font(.system(size: 12))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						}
						.buttonStyle(.plain)
					}
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 11)

				SettingsRowDivider(isDark: isDark)

				HStack {
					Text(viewModel.shortcutSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Default Shortcuts" : "Matching Shortcuts")
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					Spacer()
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 8)

				SettingsRowDivider(isDark: isDark)

				ScrollView {
					LazyVStack(spacing: 0) {
						ForEach(Array(viewModel.filteredShortcuts.enumerated()), id: \.element.id) { index, descriptor in
							if index > 0 {
								SettingsRowDivider(isDark: isDark)
							}
							ShortcutRowView(
								descriptor: descriptor,
								binding: viewModel.preferences.effectiveBinding(for: descriptor),
								isSelected: viewModel.selectedShortcutID == descriptor.id,
								isRecording: viewModel.recordingShortcutID == descriptor.id,
								isDark: isDark,
								onSelect: {
									viewModel.selectedShortcutID = descriptor.id
									if viewModel.recordingShortcutID != descriptor.id {
										viewModel.cancelRecordingShortcut()
									}
								},
								onBeginRecord: {
									viewModel.beginRecordingShortcut(for: descriptor.id)
								}
							)
						}
					}
				}
			}
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
			)

			VStack(alignment: .leading, spacing: 14) {
				if let selected = viewModel.selectedShortcutDescriptor {
					let effective = viewModel.preferences.effectiveBinding(for: selected)
					let tokens = effective.keycapTokens
					let keycapSize: CGFloat = tokens.count >= 4 ? 42 : 48
					let keycapSpacing: CGFloat = tokens.count >= 4 ? 7 : 10
					let priority = viewModel.preferences.conflictPriority(for: selected.id)

					HStack(spacing: keycapSpacing) {
						if tokens.isEmpty {
							ArcDecorativeKeycap(
								symbol: "\u{2014}",
								isSmiley: false,
								size: keycapSize,
								isMuted: true
							)
						} else {
							ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
								ArcDecorativeKeycap(
									symbol: token,
									isSmiley: false,
									size: keycapSize,
									isMuted: false
								)
							}
						}
					}
					.padding(.top, 4)

					VStack(alignment: .leading, spacing: 6) {
						Text(selected.title)
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

						if !selected.actionDescription.isEmpty {
							Text(selected.actionDescription)
								.font(.system(size: 12))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.lineSpacing(2)
								.fixedSize(horizontal: false, vertical: true)
						}
					}

					if let conflict = viewModel.shortcutConflictMessage {
						Text(conflict)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(.orange)
							.fixedSize(horizontal: false, vertical: true)
					}

					SettingsRowDivider(isDark: isDark)
						.padding(.vertical, 2)

					if selected.isCustomizable {
						VStack(alignment: .leading, spacing: 8) {
							Picker(
								"",
								selection: Binding(
									get: { priority },
									set: { viewModel.setShortcutConflictPriority($0, for: selected.id) }
								)
							) {
								ForEach(ShortcutConflictPriority.allCases) { option in
									Text(option.displayName).tag(option)
								}
							}
							.labelsHidden()
							.pickerStyle(.menu)
							.frame(maxWidth: .infinity, alignment: .leading)

							Text(priority.explanation)
								.font(.system(size: 12))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.lineSpacing(2)
								.fixedSize(horizontal: false, vertical: true)
						}
					} else {
						Text("Space position shortcuts follow your Space order automatically.")
							.font(.system(size: 12))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
							.lineSpacing(2)
							.fixedSize(horizontal: false, vertical: true)
					}

					Spacer()

					HStack(spacing: 8) {
						SettingsActionPillButton(
							title: "Reset Shortcut to Default",
							isDark: isDark,
							disabled: !selected.isCustomizable || !viewModel.preferences.isShortcutModified(commandID: selected.id)
						) {
							viewModel.resetShortcut(for: selected.id)
						}

						SettingsShortcutOverflowMenuButton(isDark: isDark) {
							if selected.isCustomizable {
								Button(viewModel.recordingShortcutID == selected.id ? "Cancel Recording" : "Record Shortcut") {
									if viewModel.recordingShortcutID == selected.id {
										viewModel.cancelRecordingShortcut()
									} else {
										viewModel.beginRecordingShortcut(for: selected.id)
									}
								}
								if effective.isAssigned {
									Button("Clear Shortcut") {
										viewModel.clearShortcut(for: selected.id)
									}
								}
								Divider()
							}
							Button("Reset All Shortcuts") {
								viewModel.resetAllShortcuts()
							}
							.disabled(!viewModel.preferences.hasCustomShortcuts)
						}
					}
				} else {
					HStack(spacing: 10) {
						ArcDecorativeKeycap(symbol: "\u{2318}", isSmiley: false)
						ArcDecorativeKeycap(symbol: "", isSmiley: true)
					}
					.padding(.top, 4)

					VStack(alignment: .leading, spacing: 6) {
						Text("Custom Shortcuts")
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

						Text("Customize shortcuts and choose whether RiArc or websites handle them first.")
							.font(.system(size: 12))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
							.lineSpacing(2)
							.fixedSize(horizontal: false, vertical: true)
					}

					Spacer()

					SettingsCard(isDark: isDark) {
						SettingsToggleRow(
							title: "Include Favorites in \u{2318}1\u{2013}9",
							isOn: Binding(
								get: { viewModel.preferences.includeFavoritesInNumberShortcuts },
								set: { viewModel.preferences.includeFavoritesInNumberShortcuts = $0 }
							),
							isDark: isDark
						)
						SettingsRowDivider(isDark: isDark)
						SettingsToggleRow(
							title: "\u{2318}9 selects 9th tab (not last)",
							isOn: Binding(
								get: { viewModel.preferences.ninthShortcutSelectsNinthTab },
								set: { viewModel.preferences.ninthShortcutSelectsNinthTab = $0 }
							),
							isDark: isDark
						)
					}

					SettingsActionPillButton(title: "Extension Shortcuts", isDark: isDark) {
						viewModel.actionDelegate?.settingsOpenInternalURL("chrome://extensions/shortcuts", inProfileID: nil)
					}

					HStack(spacing: 8) {
						SettingsActionPillButton(
							title: "Reset All Shortcuts",
							isDark: isDark,
							disabled: !viewModel.preferences.hasCustomShortcuts
						) {
							viewModel.resetAllShortcuts()
						}

						SettingsShortcutOverflowMenuButton(isDark: isDark) {
							Button("Reset All Shortcuts") {
								viewModel.resetAllShortcuts()
							}
							.disabled(!viewModel.preferences.hasCustomShortcuts)
						}
					}
				}
			}
			.frame(width: 224, alignment: .leading)
		}
		.padding(.horizontal, 24)
		.padding(.vertical, 18)
		.background(
			Group {
				if let recordingID = viewModel.recordingShortcutID {
					ShortcutKeyCaptureView(
						recordingID: recordingID,
						onCapture: { binding in
							viewModel.commitRecordedShortcut(binding, for: recordingID)
						},
						onClear: {
							viewModel.clearShortcut(for: recordingID)
						},
						onCancel: {
							viewModel.cancelRecordingShortcut()
						}
					)
					.frame(width: 1, height: 1)
				}
			}
		)
	}
}

private struct ArcDecorativeKeycap: View {
	let symbol: String
	let isSmiley: Bool
	var size: CGFloat = 54
	var isMuted: Bool = false

	private var capWidth: CGFloat {
		symbol.count > 1 ? max(size + 18, 66) : size
	}

	private var borderColor: Color {
		isMuted ? Color.secondary.opacity(0.45) : Color(red: 0.16, green: 0.44, blue: 0.96)
	}

	private var fillColor: Color {
		isMuted ? Color.secondary.opacity(0.14) : Color(red: 0.85, green: 0.90, blue: 1.0)
	}

	private var glyphColor: Color {
		isMuted ? Color.secondary.opacity(0.75) : Color(red: 0.12, green: 0.36, blue: 0.88)
	}

	var body: some View {
		let radius = size * 0.25
		ZStack {
			RoundedRectangle(cornerRadius: radius, style: .continuous)
				.fill(fillColor)
				.frame(width: capWidth, height: size)
				.overlay(
					RoundedRectangle(cornerRadius: radius, style: .continuous)
						.strokeBorder(borderColor, lineWidth: size >= 46 ? 3 : 2.5)
				)
				.shadow(color: borderColor.opacity(isMuted ? 0.10 : 0.28), radius: 6, x: 0, y: 2)

			if isSmiley {
				VStack(spacing: 4) {
					HStack(spacing: 7) {
						Capsule()
							.fill(glyphColor)
							.frame(width: 3, height: 8)
						Capsule()
							.fill(glyphColor)
							.frame(width: 3, height: 8)
					}
					Path { path in
						path.addArc(
							center: CGPoint(x: 9, y: 0),
							radius: 7,
							startAngle: .degrees(20),
							endAngle: .degrees(160),
							clockwise: false
						)
					}
					.stroke(glyphColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.frame(width: 18, height: 8)
				}
			} else {
				Text(symbol)
					.font(.system(size: symbol.count > 1 ? 14 : (size >= 46 ? 20 : 17), weight: .semibold))
					.foregroundColor(glyphColor)
			}
		}
		.accessibilityHidden(true)
	}
}

private struct SettingsShortcutOverflowMenuButton<MenuContent: View>: View {
	let isDark: Bool
	let menuContent: MenuContent

	@State private var hovered = false

	init(isDark: Bool, @ViewBuilder content: () -> MenuContent) {
		self.isDark = isDark
		self.menuContent = content()
	}

	var body: some View {
		Menu {
			menuContent
		} label: {
			Image(systemName: "ellipsis")
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.90))
				.frame(width: 26, height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: hovered))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
				)
		}
		.menuStyle(.borderlessButton)
		.menuIndicator(.hidden)
		.fixedSize()
		.onHover { hovered = $0 }
		.help("More Shortcut Actions")
	}
}

private struct ShortcutRowView: View {
	let descriptor: ShortcutCommandDescriptor
	let binding: ShortcutBinding
	let isSelected: Bool
	let isRecording: Bool
	let isDark: Bool
	let onSelect: () -> Void
	let onBeginRecord: () -> Void

	var body: some View {
		HStack(spacing: 10) {
			Text(descriptor.title)
				.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				.lineLimit(1)

			Spacer(minLength: 8)

			Button {
				if descriptor.isCustomizable {
					onBeginRecord()
				} else {
					onSelect()
				}
			} label: {
				Text(isRecording ? "Type keys…" : binding.displayString)
					.font(.system(size: 11.5, weight: .semibold, design: .rounded))
					.foregroundColor(isRecording ? Color.accentColor : Color(white: 0.14))
					.frame(minWidth: 74, minHeight: 24)
					.padding(.horizontal, 8)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(Color.white.opacity(descriptor.isCustomizable ? 0.96 : 0.78))
					)
					.overlay(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.strokeBorder(
								isRecording ? Color.accentColor : Color.black.opacity(0.14),
								lineWidth: isRecording ? 1.5 : 0.6
							)
					)
			}
			.buttonStyle(.plain)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
		.background(isSelected ? Color.accentColor.opacity(isDark ? 0.20 : 0.11) : Color.clear)
		.contentShape(Rectangle())
		.onTapGesture {
			onSelect()
		}
	}
}

private struct ShortcutKeyCaptureView: NSViewRepresentable {
	let recordingID: String
	let onCapture: (ShortcutBinding) -> Void
	let onClear: () -> Void
	let onCancel: () -> Void

	func makeNSView(context: Context) -> ShortcutKeyCaptureNSView {
		let view = ShortcutKeyCaptureNSView()
		view.recordingID = recordingID
		view.onCapture = onCapture
		view.onClear = onClear
		view.onCancel = onCancel
		view.requestFocus()
		return view
	}

	func updateNSView(_ nsView: ShortcutKeyCaptureNSView, context: Context) {
		let needsRefocus = nsView.recordingID != recordingID || nsView.window?.firstResponder !== nsView
		nsView.recordingID = recordingID
		nsView.onCapture = onCapture
		nsView.onClear = onClear
		nsView.onCancel = onCancel
		if needsRefocus {
			nsView.requestFocus()
		}
	}
}

private final class ShortcutKeyCaptureNSView: NSView {
	var recordingID: String = ""
	var onCapture: ((ShortcutBinding) -> Void)?
	var onClear: (() -> Void)?
	var onCancel: (() -> Void)?

	override var acceptsFirstResponder: Bool { true }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			requestFocus()
		}
	}

	func requestFocus() {
		DispatchQueue.main.async { [weak self] in
			guard let self, let window = self.window else { return }
			if window.firstResponder !== self {
				window.makeFirstResponder(self)
			}
		}
	}

	override func cancelOperation(_ sender: Any?) {
		onCancel?()
	}

	override func keyDown(with event: NSEvent) {
		let modifiers = event.modifierFlags.intersection(ShortcutBinding.trackedModifierMask)
		if event.keyCode == 53 && modifiers.isEmpty {
			onCancel?()
			return
		}
		if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
			onClear?()
			return
		}
		if let binding = ShortcutBinding(event: event) {
			onCapture?(binding)
		}
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		guard window?.firstResponder === self else { return false }
		let modifiers = event.modifierFlags.intersection(ShortcutBinding.trackedModifierMask)
		if event.keyCode == 53 && modifiers.isEmpty {
			onCancel?()
			return true
		}
		if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
			onClear?()
			return true
		}
		if let binding = ShortcutBinding(event: event) {
			onCapture?(binding)
			return true
		}
		return false
	}
}

// MARK: - Advanced Pane

private struct AdvancedSettingsPane: View {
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

// MARK: - Shared Components

private struct SettingsCard<Content: View>: View {
	let isDark: Bool
	let content: Content

	init(isDark: Bool, @ViewBuilder content: () -> Content) {
		self.isDark = isDark
		self.content = content()
	}

	var body: some View {
		VStack(spacing: 0) {
			content
		}
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
		)
	}
}

private struct SettingsRowDivider: View {
	let isDark: Bool
	var inset: CGFloat = 0

	var body: some View {
		Rectangle()
			.fill(SettingsSurfacePalette.rowDivider(isDark: isDark))
			.frame(height: 0.75)
			.padding(.horizontal, inset)
	}
}

private struct SettingsToggleRow: View {
	let title: String
	var infoTooltip: String?
	@Binding var isOn: Bool
	let isDark: Bool

	var body: some View {
		HStack(spacing: 8) {
			Text(title)
				.font(.system(size: 13))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
			if let infoTooltip {
				Image(systemName: "info.circle")
					.font(.system(size: 11.5))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.help(infoTooltip)
			}
			Spacer(minLength: 12)
			Toggle("", isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
	}
}

private struct SettingsIconToggleRow: View {
	let title: String
	var subtitle: String?
	let symbolName: String
	let badgeColor: Color
	@Binding var isOn: Bool
	let isDark: Bool

	var body: some View {
		HStack(spacing: 12) {
			SettingsColorIconBadge(symbolName: symbolName, color: badgeColor)

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.system(size: 13))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				if let subtitle {
					Text(subtitle)
						.font(.system(size: 11))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			Spacer(minLength: 12)

			Toggle("", isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
	}
}

private struct SettingsLinkRow: View {
	let destination: ChromiumSettingsDestination
	let isDark: Bool
	var disabled: Bool = false
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		let rgb = destination.badgeColor
		Button(action: action) {
			HStack(spacing: 12) {
				SettingsColorIconBadge(
					symbolName: destination.symbolName,
					color: Color(red: rgb.r, green: rgb.g, blue: rgb.b)
				)
				.opacity(disabled ? 0.45 : 1.0)
				Text(destination.title)
					.font(.system(size: 13))
					.foregroundColor(
						SettingsSurfacePalette.primaryText(isDark: isDark)
							.opacity(disabled ? 0.42 : 1.0)
					)
				Spacer()
				Image(systemName: "chevron.right")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(
						SettingsSurfacePalette.secondaryText(isDark: isDark)
							.opacity(disabled ? 0.30 : 0.65)
					)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 11)
			.background((hovered && !disabled) ? Color.white.opacity(isDark ? 0.05 : 0.45) : Color.clear)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.onHover { hovered = $0 }
	}
}

private struct SettingsColorIconBadge: View {
	let symbolName: String
	let color: Color

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.fill(color)
				.frame(width: 26, height: 26)
			Image(systemName: symbolName)
				.font(.system(size: 13, weight: .semibold))
				.foregroundColor(.white)
		}
		.accessibilityHidden(true)
	}
}

private struct SettingsActionPillButton: View {
	let title: String
	let isDark: Bool
	var disabled: Bool = false
	var prominent: Bool = false
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(
					prominent
						? Color.white.opacity(disabled ? 0.55 : 1.0)
						: SettingsSurfacePalette.primaryText(isDark: isDark)
							.opacity(disabled ? 0.42 : 0.94)
				)
				.padding(.horizontal, 11)
				.frame(height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(
							prominent
								? Color.accentColor.opacity(disabled ? 0.45 : (hovered ? 0.88 : 1.0))
								: SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: hovered && !disabled)
						)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.strokeBorder(
							prominent ? Color.clear : SettingsSurfacePalette.cardBorder(isDark: isDark),
							lineWidth: 0.5
						)
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.onHover { hovered = $0 }
	}
}
