import SwiftUI

struct ShortcutsSettingsPane: View {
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
					.onChange(of: viewModel.shortcutSearchQuery) { _, _ in
						if viewModel.recordingShortcutID != nil {
							viewModel.cancelRecordingShortcut()
						}
					}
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
				.padding(.horizontal, 12)
				.padding(.vertical, 9)

				SettingsRowDivider(isDark: isDark)

				HStack {
					Text(viewModel.shortcutSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Default Shortcuts" : "Matching Shortcuts")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					Spacer()
				}
				.padding(.horizontal, 12)
				.padding(.vertical, 7)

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
									if viewModel.selectedShortcutID == descriptor.id {
										viewModel.selectedShortcutID = nil
										viewModel.cancelRecordingShortcut()
									} else {
										viewModel.selectedShortcutID = descriptor.id
										if viewModel.recordingShortcutID != descriptor.id {
											viewModel.cancelRecordingShortcut()
										}
									}
								},
								onBeginRecord: {
									viewModel.beginRecordingShortcut(for: descriptor.id)
								}
							)
						}
					}
					.padding(.bottom, 6)
				}
			}
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
			)
			.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

					Spacer(minLength: 8)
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

					Spacer(minLength: 8)
				}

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

				if let selected = viewModel.selectedShortcutDescriptor {
					let effective = viewModel.preferences.effectiveBinding(for: selected)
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
