import SwiftUI

struct LinksSettingsPane: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	@State private var isComposerPresented = false
	@State private var editingRuleID: UUID? = nil
	@State private var patternDraft: String = ""
	@State private var destinationDraft: AirTrafficControlDestination = .littleArc(profileID: nil)
	@State private var editingRuleEnabled: Bool = true

	init(viewModel: SettingsViewModel) {
		self.viewModel = viewModel
	}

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
									Text(verbatim: "Route links like github.com, *.figma.com, or linear.app/team/* to any Space or Little Arc.")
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
					Text(verbatim: "Enter a domain or path pattern without spaces (for example, github.com or *.figma.com).")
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
