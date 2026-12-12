import AppKit
import SwiftUI

struct SidebarCreateSpaceView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme

	@State private var name = ""
	@State private var selectedIcon = ""
	@State private var draftTheme: SpaceTheme = .default
	@State private var selectedProfileID: UUID?
	@State private var creatingNewProfile = false
	@State private var newProfileName = ""
	@State private var showingIconPicker = false
	@State private var showingThemePicker = false
	@FocusState private var nameFocused: Bool

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: draftTheme, systemColorScheme: colorScheme)
	}

	private var canSubmit: Bool {
		let spaceValid = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		if creatingNewProfile {
			return spaceValid && !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
		return spaceValid && (selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id) != nil
	}

	private var selectedProfileName: String {
		if creatingNewProfile {
			let trimmed = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
			return trimmed.isEmpty ? "New Profile…" : trimmed
		}
		let resolvedID = selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id
		return model.snapshot.profiles.first(where: { $0.id == resolvedID })?.name ?? "Default"
	}

	private var createButtonFill: Color {
		if draftTheme.style != .default, let first = draftTheme.colors.first {
			return Color(red: first.red, green: first.green, blue: first.blue)
		}
		return Color(red: 0.56, green: 0.55, blue: 0.96)
	}

	var body: some View {
		VStack(spacing: 14) {
			Spacer(minLength: 10)

			FannedSpaceCardsIllustration(theme: draftTheme)
				.frame(width: 82, height: 54)
				.accessibilityHidden(true)

			VStack(spacing: 5) {
				Text("Create a Space")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(Color(nsColor: colors.text))

				Text("Separate your tabs for life,\nwork, projects, and more.")
					.font(.system(size: 12.5))
					.foregroundColor(Color(nsColor: colors.secondaryText))
					.multilineTextAlignment(.center)
					.lineSpacing(2)
			}

			VStack(spacing: 10) {
				HStack(spacing: 8) {
					Button {
						showingIconPicker = true
					} label: {
						Group {
							if selectedIcon.isEmpty {
								Image(systemName: "plus")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(Color(nsColor: colors.mutedText))
									.frame(width: 22, height: 22)
									.overlay(
										RoundedRectangle(cornerRadius: 5)
											.strokeBorder(
												Color(nsColor: colors.mutedText).opacity(0.65),
												style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])
											)
									)
							} else {
								SidebarSpaceIconView(iconName: selectedIcon, size: 13, color: Color(nsColor: colors.text))
									.frame(width: 22, height: 22)
									.background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
							}
						}
						.contentShape(RoundedRectangle(cornerRadius: 5))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Choose Space Icon")
					.accessibilityLabel(Text("Choose Space Icon"))
					.popover(isPresented: $showingIconPicker, arrowEdge: .trailing) {
						SidebarSpaceIconPickerPopover(selectedIcon: $selectedIcon) { symbol in
							selectedIcon = symbol
							showingIconPicker = false
						}
					}

					TextField("Space name...", text: $name)
						.textFieldStyle(.plain)
						.font(.system(size: 13))
						.foregroundColor(Color(nsColor: BrowserColors(isDark: false).text))
						.focused($nameFocused)
						.onSubmit { submitIfValid() }
						.onExitCommand { model.cancelCreateSpace() }
				}
				.padding(.horizontal, 10)
				.frame(height: 36)
				.background(
					RoundedRectangle(cornerRadius: 10)
						.fill(Color.white.opacity(colorScheme == .dark ? 0.92 : 0.96))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 10)
						.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
				)

				HStack(spacing: 8) {
					Image(systemName: "face.smiling")
						.font(.system(size: 13.5))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.frame(width: 20)

					Text("Profile")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color(nsColor: colors.text))

					Menu {
						ForEach(model.snapshot.profiles) { profile in
							Button {
								creatingNewProfile = false
								selectedProfileID = profile.id
							} label: {
								let current = !creatingNewProfile && (selectedProfileID ?? model.snapshot.activeProfile?.id) == profile.id
								Text(current ? "✓ \(profile.name)" : profile.name)
							}
						}
						Divider()
						Button("New Profile…") {
							creatingNewProfile = true
							newProfileName = ""
						}
					} label: {
						HStack(spacing: 4) {
							Text(selectedProfileName)
								.font(.system(size: 12, weight: .medium))
								.lineLimit(1)
							Image(systemName: "chevron.down")
								.font(.system(size: 9.5, weight: .semibold))
						}
						.foregroundColor(Color(nsColor: colors.text))
						.padding(.horizontal, 8)
						.padding(.vertical, 4)
						.background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
					}
					.menuStyle(.borderlessButton)
					.menuIndicator(.hidden)
					.fixedSize()

					Spacer(minLength: 4)

					Image(systemName: "info.circle")
						.font(.system(size: 12.5))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.help("Spaces sharing a Profile share cookies, logins, and browsing history.")
				}
				.padding(.horizontal, 10)
				.frame(height: 36)
				.background(
					RoundedRectangle(cornerRadius: 10)
						.fill(Color(nsColor: colors.location))
				)

				if creatingNewProfile {
					TextField("New profile name...", text: $newProfileName)
						.textFieldStyle(.plain)
						.font(.system(size: 12.5))
						.foregroundColor(Color(nsColor: BrowserColors(isDark: false).text))
						.padding(.horizontal, 10)
						.frame(height: 34)
						.background(
							RoundedRectangle(cornerRadius: 9)
								.fill(Color.white.opacity(colorScheme == .dark ? 0.90 : 0.96))
						)
						.onSubmit { submitIfValid() }
				}

				Button {
					showingThemePicker = true
				} label: {
					HStack(spacing: 8) {
						Image(systemName: "paintbrush.fill")
							.font(.system(size: 12.5))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.frame(width: 20)
						Text("Choose a Theme")
							.font(.system(size: 13, weight: .medium))
							.foregroundColor(Color(nsColor: colors.text))
						Spacer(minLength: 0)
					}
					.padding(.horizontal, 10)
					.frame(height: 36)
					.background(
						RoundedRectangle(cornerRadius: 10)
							.fill(Color(nsColor: colors.location))
					)
					.contentShape(RoundedRectangle(cornerRadius: 10))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.popover(isPresented: $showingThemePicker, arrowEdge: .trailing) {
					SidebarThemePickerPopover(
						theme: $draftTheme,
						onLiveChange: { updated in
							model.previewTheme(updated)
						}
					)
				}
			}
			.padding(.top, 4)

			Spacer(minLength: 16)

			VStack(spacing: 10) {
				Button {
					submitIfValid()
				} label: {
					Text("Create Space")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(.white)
						.frame(maxWidth: .infinity)
						.frame(height: 36)
						.background(
							RoundedRectangle(cornerRadius: 10)
								.fill(createButtonFill)
								.opacity(canSubmit ? 1.0 : 0.65)
						)
						.contentShape(RoundedRectangle(cornerRadius: 10))
				}
				.buttonStyle(.plain)
				.disabled(!canSubmit)
				.keyboardShortcut(.defaultAction)

				Button("Cancel") {
					model.cancelCreateSpace()
				}
				.buttonStyle(.plain)
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(Color(nsColor: colors.secondaryText))
			}
			.padding(.bottom, 6)
		}
		.padding(.horizontal, 14)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.onAppear {
			selectedProfileID = model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id
			DispatchQueue.main.async {
				nameFocused = true
			}
		}
		.onChange(of: model.popoverDismissToken) { _, _ in
			showingIconPicker = false
			showingThemePicker = false
		}
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let chosenIcon = selectedIcon.isEmpty ? "sparkles" : selectedIcon
		let chosenProfileID = creatingNewProfile ? nil : (selectedProfileID ?? model.snapshot.profiles.first?.id)
		let trimmedProfileName = creatingNewProfile ? newProfileName.trimmingCharacters(in: .whitespacesAndNewlines) : nil
		model.createSpace(
			name: trimmedName,
			iconName: chosenIcon,
			theme: draftTheme,
			profileID: chosenProfileID,
			newProfileName: trimmedProfileName
		)
	}
}

private struct FannedSpaceCardsIllustration: View {
	let theme: SpaceTheme

	private var accentColor: Color {
		if theme.style != .default, let first = theme.colors.first {
			return Color(red: first.red, green: first.green, blue: first.blue)
		}
		return Color(red: 0.48, green: 0.62, blue: 0.90)
	}

	var body: some View {
		ZStack {
			miniCard(fill: Color.white.opacity(0.92), badgeColor: Color.green.opacity(0.70))
				.rotationEffect(.degrees(-12))
				.offset(x: -16, y: 3)

			miniCard(fill: Color.white.opacity(0.92), badgeColor: Color.orange.opacity(0.75))
				.rotationEffect(.degrees(12))
				.offset(x: 16, y: 3)

			RoundedRectangle(cornerRadius: 6)
				.fill(Color.white)
				.frame(width: 34, height: 42)
				.overlay(
					VStack(spacing: 3) {
						RoundedRectangle(cornerRadius: 2.5)
							.fill(accentColor.opacity(0.28))
							.frame(width: 24, height: 15)
							.overlay(
								Image(systemName: "laptopcomputer")
									.font(.system(size: 8.5, weight: .semibold))
									.foregroundColor(.primary.opacity(0.78))
							)
						RoundedRectangle(cornerRadius: 1)
							.fill(Color.black.opacity(0.14))
							.frame(width: 22, height: 3)
						RoundedRectangle(cornerRadius: 1)
							.fill(Color.black.opacity(0.08))
							.frame(width: 16, height: 2.5)
					}
				)
				.shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 2)
		}
	}

	private func miniCard(fill: Color, badgeColor: Color) -> some View {
		RoundedRectangle(cornerRadius: 5)
			.fill(fill)
			.frame(width: 26, height: 34)
			.overlay(
				VStack(spacing: 3) {
					RoundedRectangle(cornerRadius: 2)
						.fill(badgeColor)
						.frame(width: 16, height: 10)
					RoundedRectangle(cornerRadius: 1)
						.fill(Color.black.opacity(0.10))
						.frame(width: 16, height: 2.5)
				}
			)
			.shadow(color: Color.black.opacity(0.09), radius: 2, x: 0, y: 1)
	}
}
