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
						title: "Automatically update my RiArc",
						infoTooltip: "Checks for new RiArc releases automatically in the background.",
						isOn: Binding(
							get: { viewModel.preferences.automaticallyCheckUpdates },
							set: { viewModel.preferences.automaticallyCheckUpdates = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsToggleRow(
						title: "Warn before quitting",
						isOn: Binding(
							get: { viewModel.preferences.warnBeforeQuitting },
							set: { viewModel.preferences.warnBeforeQuitting = $0 }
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
						Text("Manage your default search engine, Auto-Archive, and downloads in Profile Settings.")
							.font(.system(size: 12.5))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.88))
							.fixedSize(horizontal: false, vertical: true)
						Spacer(minLength: 12)
						SettingsActionPillButton(title: "Profile Settings", isDark: isDark) {
							viewModel.selectTab(.profiles)
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 12)
				}
			}
			.padding(.horizontal, 28)
			.padding(.vertical, 20)
		}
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
			Text("Profiles help keep your data separate across Spaces \u{2014} like history, logins, cookies, and extensions. You can use any Profile across one or more Spaces.")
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
					viewModel.deleteSelectedProfile()
				} label: {
					Image(systemName: "minus")
						.font(.system(size: 12, weight: .medium))
						.frame(width: 26, height: 24)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.disabled(viewModel.profiles.count <= 1)
				.foregroundColor(
					viewModel.profiles.count <= 1
						? SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.45)
						: SettingsSurfacePalette.primaryText(isDark: isDark)
				)
				.help("Delete selected Profile")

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
		let record = viewModel.preferences.preferences(for: profile.id)
		return ScrollView {
			VStack(alignment: .leading, spacing: 12) {
				SettingsCard(isDark: isDark) {
					HStack {
						Text("Search engine")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer()
						Picker(
							"",
							selection: Binding(
								get: { record.searchEngine },
								set: { viewModel.preferences.setSearchEngine($0, for: profile.id) }
							)
						) {
							ForEach(SearchEngine.allCases) { engine in
								Text(engine.displayName).tag(engine)
							}
						}
						.labelsHidden()
						.pickerStyle(.menu)
						.frame(width: 148)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					SettingsRowDivider(isDark: isDark)

					HStack {
						Text("Manage search")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer()
						SettingsActionPillButton(title: "Search Settings", isDark: isDark) {
							viewModel.openInternalURL(.searchEngines, profileID: profile.id)
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					SettingsRowDivider(isDark: isDark)

					SettingsToggleRow(
						title: "Include search engine suggestions",
						isOn: Binding(
							get: { record.includeSearchSuggestions },
							set: { viewModel.preferences.setIncludeSearchSuggestions($0, for: profile.id) }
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
								.help("Inactive Today tabs older than this interval are moved to the Archive.")
						}
						Spacer()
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
						.frame(width: 148)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					SettingsRowDivider(isDark: isDark)

					HStack {
						Text("Sleep inactive tabs after")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer()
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
						.frame(width: 148)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)

					SettingsRowDivider(isDark: isDark)

					HStack {
						Text("Download location")
							.font(.system(size: 13))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						Spacer()
						Button {
							viewModel.chooseDownloadFolder(for: profile.id, window: NSApp.keyWindow)
						} label: {
							HStack(spacing: 6) {
								Image(systemName: "folder.fill")
									.font(.system(size: 11.5))
									.foregroundColor(Color(red: 0.34, green: 0.68, blue: 0.98))
								Text(record.downloadDirectoryDisplayName)
									.font(.system(size: 12, weight: .medium))
									.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
									.lineLimit(1)
							}
							.padding(.horizontal, 10)
							.frame(height: 26)
							.background(
								RoundedRectangle(cornerRadius: 6, style: .continuous)
									.fill(SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: false))
							)
						}
						.buttonStyle(.plain)
						.help(record.downloadDirectoryPath)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 9)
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
						SettingsLinkRow(destination: destination, isDark: isDark) {
							viewModel.openInternalURL(destination, profileID: profile.id)
						}
					}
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

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		VStack(spacing: 0) {
			LinksPeekHeaderIllustration(isDark: isDark)
				.frame(height: 118)

			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					Text("Peek is a way to preview a link without opening a new tab. It's perfect for quickly glancing at a link from a pinned tab, favorite, or article.")
						.font(.system(size: 12.5))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.84))
						.lineSpacing(2.5)
						.fixedSize(horizontal: false, vertical: true)

					SettingsCard(isDark: isDark) {
						SettingsToggleRow(
							title: "Open a Peek window when clicking on links with Shift held",
							isOn: Binding(
								get: { viewModel.preferences.peekOnShiftClick },
								set: { viewModel.preferences.peekOnShiftClick = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Open external links from Pinned and Favorite tabs in Peek",
							isOn: Binding(
								get: { viewModel.preferences.peekFromPinnedAndFavorites },
								set: { viewModel.preferences.peekFromPinnedAndFavorites = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Allow expanding Peek directly into Split View",
							isOn: Binding(
								get: { viewModel.preferences.peekAllowPromoteToSplit },
								set: { viewModel.preferences.peekAllowPromoteToSplit = $0 }
							),
							isDark: isDark
						)

						SettingsRowDivider(isDark: isDark)

						SettingsToggleRow(
							title: "Dismiss open Peek window when switching Spaces",
							isOn: Binding(
								get: { viewModel.preferences.dismissPeekOnSpaceSwitch },
								set: { viewModel.preferences.dismissPeekOnSpaceSwitch = $0 }
							),
							isDark: isDark
						)
					}
				}
				.padding(.horizontal, 28)
				.padding(.vertical, 18)
			}
		}
	}
}

private struct LinksPeekHeaderIllustration: View {
	let isDark: Bool

	var body: some View {
		ZStack(alignment: .bottom) {
			LinearGradient(
				colors: [
					Color(red: 0.90, green: 0.43, blue: 0.50),
					Color(red: 0.85, green: 0.36, blue: 0.45)
				],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)

			VStack(spacing: 0) {
				HStack(spacing: 8) {
					HStack(spacing: 5) {
						Circle().fill(Color.black.opacity(0.18)).frame(width: 7, height: 7)
						Circle().fill(Color.black.opacity(0.18)).frame(width: 7, height: 7)
						Circle().fill(Color.black.opacity(0.18)).frame(width: 7, height: 7)
					}
					Spacer()
					HStack(spacing: 4) {
						Image(systemName: "lock.fill")
							.font(.system(size: 8.5))
							.foregroundColor(Color(white: 0.35))
						Text("riarc.app")
							.font(.system(size: 10.5, weight: .medium))
							.foregroundColor(Color(white: 0.20))
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 3)
					.background(Capsule().fill(Color.black.opacity(0.06)))
					Spacer()
					Text("Expand to Tab")
						.font(.system(size: 9.5, weight: .semibold))
						.foregroundColor(Color(white: 0.28))
						.padding(.horizontal, 8)
						.padding(.vertical, 3)
						.background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.75)))
				}
				.padding(.horizontal, 12)
				.frame(height: 28)
				.background(Color(white: 0.93))

				Rectangle()
					.fill(Color(red: 0.92, green: 0.72, blue: 0.74).opacity(0.72))
			}
			.frame(width: 440, height: 84)
			.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			.shadow(color: Color.black.opacity(0.22), radius: 14, x: 0, y: 6)
			.offset(y: 12)

			ScallopedEdgeDivider()
				.fill(SettingsSurfacePalette.windowBackground(isDark: isDark))
				.frame(height: 10)
		}
		.clipped()
		.accessibilityHidden(true)
	}
}

private struct ScallopedEdgeDivider: Shape {
	func path(in rect: CGRect) -> Path {
		var path = Path()
		let waveWidth: CGFloat = 18
		path.move(to: CGPoint(x: 0, y: rect.maxY))
		path.addLine(to: CGPoint(x: 0, y: rect.midY))
		var x: CGFloat = 0
		while x < rect.maxX {
			path.addQuadCurve(
				to: CGPoint(x: x + waveWidth / 2, y: rect.midY),
				control: CGPoint(x: x + waveWidth / 4, y: 0)
			)
			path.addQuadCurve(
				to: CGPoint(x: x + waveWidth, y: rect.midY),
				control: CGPoint(x: x + waveWidth * 3 / 4, y: rect.maxY)
			)
			x += waveWidth
		}
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
		path.closeSubpath()
		return path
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
						"Type a feature name or shortcut (like \"Command\")",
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
								isCustomized: viewModel.preferences.isCustomized(commandID: descriptor.id),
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
								},
								onCommitBinding: { binding in
									viewModel.commitRecordedShortcut(binding, for: descriptor.id)
								},
								onClearBinding: {
									viewModel.clearShortcut(for: descriptor.id)
								},
								onCancelRecord: {
									viewModel.cancelRecordingShortcut()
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
				HStack(spacing: 10) {
					ArcDecorativeKeycap(symbol: "\u{2318}", isSmiley: false)
					ArcDecorativeKeycap(symbol: "", isSmiley: true)
				}
				.padding(.top, 4)

				if let selected = viewModel.selectedShortcutDescriptor {
					let effective = viewModel.preferences.effectiveBinding(for: selected)
					VStack(alignment: .leading, spacing: 8) {
						Text(selected.title)
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

						Text("Default: \(selected.defaultBinding.displayString)")
							.font(.system(size: 12))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))

						Text("Current: \(effective.displayString)")
							.font(.system(size: 12, weight: .medium))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

						if let conflict = viewModel.shortcutConflictMessage {
							Text(conflict)
								.font(.system(size: 11.5, weight: .medium))
								.foregroundColor(.orange)
								.fixedSize(horizontal: false, vertical: true)
						}

						if selected.isCustomizable {
							VStack(alignment: .leading, spacing: 8) {
								SettingsActionPillButton(
									title: viewModel.recordingShortcutID == selected.id ? "Press Shortcut…" : "Record Shortcut",
									isDark: isDark
								) {
									if viewModel.recordingShortcutID == selected.id {
										viewModel.cancelRecordingShortcut()
									} else {
										viewModel.beginRecordingShortcut(for: selected.id)
									}
								}

								HStack(spacing: 8) {
									if viewModel.preferences.isCustomized(commandID: selected.id) {
										SettingsActionPillButton(title: "Reset", isDark: isDark) {
											viewModel.resetShortcut(for: selected.id)
										}
									}
									if effective.isAssigned {
										SettingsActionPillButton(title: "Clear", isDark: isDark) {
											viewModel.clearShortcut(for: selected.id)
										}
									}
								}
							}
							.padding(.top, 4)
						} else {
							Text("Space position shortcuts follow your Space order automatically.")
								.font(.system(size: 11.5))
								.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
								.fixedSize(horizontal: false, vertical: true)
						}
					}
				} else {
					VStack(alignment: .leading, spacing: 6) {
						Text("Custom Shortcuts")
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))

						Text("Change shortcuts for your favorite actions. Click any shortcut pill on the left to record a new key combination.")
							.font(.system(size: 12))
							.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
							.lineSpacing(2)
							.fixedSize(horizontal: false, vertical: true)
					}
				}

				Spacer()

				SettingsActionPillButton(
					title: "Reset All Shortcuts",
					isDark: isDark,
					disabled: !viewModel.preferences.hasCustomShortcuts
				) {
					viewModel.resetAllShortcuts()
				}
			}
			.frame(width: 214, alignment: .leading)
		}
		.padding(.horizontal, 24)
		.padding(.vertical, 18)
	}
}

private struct ArcDecorativeKeycap: View {
	let symbol: String
	let isSmiley: Bool

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(Color(red: 0.85, green: 0.90, blue: 1.0))
				.frame(width: 48, height: 48)
				.overlay(
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.strokeBorder(Color(red: 0.16, green: 0.44, blue: 0.96), lineWidth: 3)
				)
				.shadow(color: Color(red: 0.16, green: 0.44, blue: 0.96).opacity(0.28), radius: 6, x: 0, y: 2)

			if isSmiley {
				VStack(spacing: 4) {
					HStack(spacing: 7) {
						Capsule()
							.fill(Color(red: 0.12, green: 0.36, blue: 0.88))
							.frame(width: 3, height: 8)
						Capsule()
							.fill(Color(red: 0.12, green: 0.36, blue: 0.88))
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
					.stroke(Color(red: 0.12, green: 0.36, blue: 0.88), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.frame(width: 18, height: 8)
				}
			} else {
				Text(symbol)
					.font(.system(size: 20, weight: .semibold))
					.foregroundColor(Color(red: 0.12, green: 0.36, blue: 0.88))
			}
		}
		.accessibilityHidden(true)
	}
}

private struct ShortcutRowView: View {
	let descriptor: ShortcutCommandDescriptor
	let binding: ShortcutBinding
	let isCustomized: Bool
	let isSelected: Bool
	let isRecording: Bool
	let isDark: Bool
	let onSelect: () -> Void
	let onBeginRecord: () -> Void
	let onCommitBinding: (ShortcutBinding) -> Void
	let onClearBinding: () -> Void
	let onCancelRecord: () -> Void

	var body: some View {
		HStack(spacing: 10) {
			HStack(spacing: 6) {
				Text(descriptor.title)
					.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					.lineLimit(1)
				if isCustomized {
					Circle()
						.fill(Color.accentColor)
						.frame(width: 5, height: 5)
				}
			}

			Spacer(minLength: 8)

			ZStack {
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

				if isRecording {
					ShortcutKeyCaptureView(
						onCapture: onCommitBinding,
						onClear: onClearBinding,
						onCancel: onCancelRecord
					)
					.frame(width: 74, height: 24)
				}
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
		.background(isSelected ? Color.accentColor.opacity(isDark ? 0.20 : 0.11) : Color.clear)
		.contentShape(Rectangle())
		.onTapGesture {
			onSelect()
		}
	}
}

private struct ShortcutKeyCaptureView: NSViewRepresentable {
	let onCapture: (ShortcutBinding) -> Void
	let onClear: () -> Void
	let onCancel: () -> Void

	func makeNSView(context: Context) -> ShortcutKeyCaptureNSView {
		let view = ShortcutKeyCaptureNSView()
		view.onCapture = onCapture
		view.onClear = onClear
		view.onCancel = onCancel
		DispatchQueue.main.async {
			view.window?.makeFirstResponder(view)
		}
		return view
	}

	func updateNSView(_ nsView: ShortcutKeyCaptureNSView, context: Context) {
		nsView.onCapture = onCapture
		nsView.onClear = onClear
		nsView.onCancel = onCancel
	}
}

private final class ShortcutKeyCaptureNSView: NSView {
	var onCapture: ((ShortcutBinding) -> Void)?
	var onClear: (() -> Void)?
	var onCancel: (() -> Void)?

	override var acceptsFirstResponder: Bool { true }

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
						title: "Play RiArc sound effects",
						symbolName: "speaker.wave.2.fill",
						badgeColor: Color(red: 0.16, green: 0.52, blue: 0.96),
						isOn: Binding(
							get: { viewModel.preferences.playSoundEffects },
							set: { viewModel.preferences.playSoundEffects = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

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
				}

				SettingsCard(isDark: isDark) {
					SettingsIconToggleRow(
						title: "When opening RiArc, restore windows from previous session",
						symbolName: "macwindow",
						badgeColor: Color(red: 0.18, green: 0.78, blue: 0.34),
						isOn: Binding(
							get: { viewModel.preferences.restorePreviousSession },
							set: { viewModel.preferences.restorePreviousSession = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Allow window dragging from the top of webpages",
						symbolName: "rectangle.topthird.inset.filled",
						badgeColor: Color(red: 0.18, green: 0.78, blue: 0.34),
						isOn: Binding(
							get: { viewModel.preferences.allowWindowDraggingFromTopOfWebpages },
							set: { viewModel.preferences.allowWindowDraggingFromTopOfWebpages = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Show full URL when Toolbar is enabled",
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
						subtitle: "Removes common utm_* and referral query parameters for Copy URL and Copy URL as Markdown.",
						symbolName: "sparkles",
						badgeColor: Color(red: 0.94, green: 0.24, blue: 0.32),
						isOn: Binding(
							get: { viewModel.preferences.stripTrackingParametersOnCopy },
							set: { viewModel.preferences.stripTrackingParametersOnCopy = $0 }
						),
						isDark: isDark
					)
				}

				SettingsCard(isDark: isDark) {
					SettingsIconToggleRow(
						title: "Enable Picture in Picture when you leave a video tab",
						symbolName: "pip.enter",
						badgeColor: Color(red: 0.68, green: 0.24, blue: 0.92),
						isOn: Binding(
							get: { viewModel.preferences.enablePictureInPictureOnTabLeave },
							set: { viewModel.preferences.enablePictureInPictureOnTabLeave = $0 }
						),
						isDark: isDark
					)

					SettingsRowDivider(isDark: isDark)

					SettingsIconToggleRow(
						title: "Allow websites to get your theme data",
						symbolName: "paintpalette.fill",
						badgeColor: Color(red: 0.68, green: 0.24, blue: 0.92),
						isOn: Binding(
							get: { viewModel.preferences.allowWebsitesThemeData },
							set: { viewModel.preferences.allowWebsitesThemeData = $0 }
						),
						isDark: isDark
					)
				}

				HStack(spacing: 10) {
					SettingsActionPillButton(title: "More Settings…", isDark: isDark) {
						viewModel.openInternalURL(.allSettings)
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
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
		)
	}
}

private struct SettingsRowDivider: View {
	let isDark: Bool

	var body: some View {
		Rectangle()
			.fill(SettingsSurfacePalette.rowDivider(isDark: isDark))
			.frame(height: 0.75)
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
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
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
		HStack(spacing: 11) {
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
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}
}

private struct SettingsLinkRow: View {
	let destination: ChromiumSettingsDestination
	let isDark: Bool
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		let rgb = destination.badgeColor
		Button(action: action) {
			HStack(spacing: 11) {
				SettingsColorIconBadge(
					symbolName: destination.symbolName,
					color: Color(red: rgb.r, green: rgb.g, blue: rgb.b)
				)
				Text(destination.title)
					.font(.system(size: 13))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				Spacer()
				Image(systemName: "chevron.right")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.65))
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 9)
			.background(hovered ? Color.white.opacity(isDark ? 0.05 : 0.45) : Color.clear)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
	}
}

private struct SettingsColorIconBadge: View {
	let symbolName: String
	let color: Color

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(color)
				.frame(width: 22, height: 22)
			Image(systemName: symbolName)
				.font(.system(size: 11, weight: .semibold))
				.foregroundColor(.white)
		}
		.accessibilityHidden(true)
	}
}

private struct SettingsActionPillButton: View {
	let title: String
	let isDark: Bool
	var disabled: Bool = false
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(
					SettingsSurfacePalette.primaryText(isDark: isDark)
						.opacity(disabled ? 0.42 : 0.94)
				)
				.padding(.horizontal, 11)
				.frame(height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: hovered && !disabled))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.5)
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.onHover { hovered = $0 }
	}
}
