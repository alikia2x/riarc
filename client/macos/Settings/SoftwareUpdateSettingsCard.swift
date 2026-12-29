import SwiftUI

struct SoftwareUpdateSettingsCard: View {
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
