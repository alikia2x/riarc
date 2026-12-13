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

	private var resolvedSelectedProfileID: UUID? {
		creatingNewProfile ? nil : (selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id)
	}

	private var selectedProfileName: String {
		if creatingNewProfile {
			let trimmed = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
			return trimmed.isEmpty ? "New Profile…" : trimmed
		}
		let resolvedID = resolvedSelectedProfileID
		return model.snapshot.profiles.first(where: { $0.id == resolvedID })?.name ?? "Default"
	}

	private var createButtonRGB: (r: Double, g: Double, b: Double) {
		if draftTheme.style != .default, let first = draftTheme.colors.first {
			return (first.red, first.green, first.blue)
		}
		return (0.56, 0.55, 0.96)
	}

	private var createButtonFill: Color {
		let rgb = createButtonRGB
		return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
	}

	private var createButtonForeground: Color {
		let rgb = createButtonRGB
		let luminance = BrowserAppearance.relativeLuminance(r: rgb.r, g: rgb.g, b: rgb.b)
		return luminance > 0.34 ? Color(white: 0.08) : .white
	}

	var body: some View {
		VStack(spacing: 14) {
			FannedSpaceCardsIllustration(theme: draftTheme)
				.frame(width: 82, height: 54)
				.padding(.top, 14)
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
									.foregroundColor(Color(white: 0.25))
									.frame(width: 22, height: 22)
									.overlay(
										RoundedRectangle(cornerRadius: 5)
											.strokeBorder(
												Color(white: 0.35).opacity(0.65),
												style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])
											)
									)
							} else {
								SidebarSpaceIconView(iconName: selectedIcon, size: 13, color: Color(white: 0.12))
									.frame(width: 22, height: 22)
									.background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.06)))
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

					CreateSpaceLightTextField(
						text: $name,
						placeholder: "Space name...",
						autoFocus: true,
						onSubmit: { submitIfValid() },
						onCancel: { model.cancelCreateSpace() }
					)
					.frame(maxWidth: .infinity)
					.frame(height: 20)
				}
				.padding(.horizontal, 10)
				.frame(height: 36)
				.background(
					RoundedRectangle(cornerRadius: 10)
						.fill(Color.white.opacity(0.95))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 10)
						.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
				)
				.environment(\.colorScheme, .light)

				HStack(spacing: 8) {
					Image(systemName: "face.smiling")
						.font(.system(size: 13.5))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.frame(width: 20)

					Text("Profile")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color(nsColor: colors.text))

					CreateSpaceProfileMenuButton(
						title: selectedProfileName,
						profiles: model.snapshot.profiles,
						selectedProfileID: resolvedSelectedProfileID,
						foreground: colors.text,
						pillFill: colors.isDark ? NSColor(white: 1.0, alpha: 0.13) : NSColor(white: 0.0, alpha: 0.08),
						onSelectProfile: { profileID in
							creatingNewProfile = false
							selectedProfileID = profileID
						},
						onNewProfile: {
							creatingNewProfile = true
							newProfileName = ""
						}
					)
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
					CreateSpaceLightTextField(
						text: $newProfileName,
						placeholder: "New profile name...",
						autoFocus: true,
						onSubmit: { submitIfValid() },
						onCancel: { creatingNewProfile = false }
					)
					.frame(maxWidth: .infinity)
					.frame(height: 20)
					.padding(.horizontal, 10)
					.frame(height: 34)
					.background(
						RoundedRectangle(cornerRadius: 9)
							.fill(Color.white.opacity(0.95))
					)
					.overlay(
						RoundedRectangle(cornerRadius: 9)
							.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
					)
					.environment(\.colorScheme, .light)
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
							.font(.system(size: 13, weight: .semibold))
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
						.foregroundColor(createButtonForeground)
						.frame(maxWidth: .infinity)
						.frame(height: 36)
						.background(
							RoundedRectangle(cornerRadius: 10)
								.fill(createButtonFill)
								.opacity(canSubmit ? 1.0 : 0.70)
						)
						.overlay(
							RoundedRectangle(cornerRadius: 10)
								.strokeBorder(Color(nsColor: colors.border), lineWidth: 0.75)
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
				.foregroundColor(Color(nsColor: colors.text).opacity(0.75))
			}
			.padding(.bottom, 6)
		}
		.padding(.horizontal, 14)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.onAppear {
			selectedProfileID = model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingIconPicker = false
			showingThemePicker = false
		}
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let chosenIcon = selectedIcon.trimmingCharacters(in: .whitespacesAndNewlines)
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

private struct CreateSpaceLightTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let autoFocus: Bool
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = AccessibleLightTextField(frame: .zero)
		field.appearance = NSAppearance(named: .aqua)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: 13, weight: .regular)
		field.textColor = NSColor(white: 0.08, alpha: 1.0)
		field.placeholderAttributedString = NSAttributedString(
			string: placeholder,
			attributes: [
				.foregroundColor: NSColor(white: 0.0, alpha: 0.42),
				.font: NSFont.systemFont(ofSize: 13, weight: .regular)
			]
		)
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.onAccessibilityValueChanged = { [weak coordinator = context.coordinator] value in
			coordinator?.syncText(value)
		}
		field.stringValue = text
		if autoFocus {
			DispatchQueue.main.async {
				guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return }
				window.makeFirstResponder(field)
				if let editor = field.currentEditor() as? NSTextView {
					editor.insertionPointColor = NSColor(white: 0.08, alpha: 1.0)
				}
			}
		}
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
		if !isComposing && nsView.stringValue != text {
			nsView.stringValue = text
		}
		if autoFocus && !context.coordinator.didInitialFocus {
			if nsView.window != nil, !nsView.isHiddenOrHasHiddenAncestor {
				context.coordinator.didInitialFocus = true
				DispatchQueue.main.async {
					guard let win = nsView.window, !nsView.isHiddenOrHasHiddenAncestor else { return }
					win.makeFirstResponder(nsView)
					if let editor = nsView.currentEditor() as? NSTextView {
						editor.insertionPointColor = NSColor(white: 0.08, alpha: 1.0)
					}
				}
			}
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: CreateSpaceLightTextField
		var didInitialFocus = false

		init(_ parent: CreateSpaceLightTextField) {
			self.parent = parent
		}

		func syncText(_ value: String) {
			if parent.text != value {
				DispatchQueue.main.async {
					self.parent.text = value
				}
			}
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
				return
			}
			let value = field.stringValue
			if parent.text != value {
				parent.text = value
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() {
				return false
			}
			if commandSelector == #selector(NSResponder.insertNewline(_:)) {
				parent.onSubmit()
				return true
			}
			if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
				parent.onCancel()
				return true
			}
			return false
		}
	}
}

private final class AccessibleLightTextField: NSTextField {
	var onAccessibilityValueChanged: ((String) -> Void)?

	override func setAccessibilityValue(_ accessibilityValue: Any?) {
		super.setAccessibilityValue(accessibilityValue)
		onAccessibilityValueChanged?(stringValue)
	}
}

private struct CreateSpaceProfileMenuButton: NSViewRepresentable {
	let title: String
	let profiles: [ProfileRecord]
	let selectedProfileID: UUID?
	let foreground: NSColor
	let pillFill: NSColor
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSButton {
		let button = NSButton(frame: .zero)
		button.isBordered = false
		button.bezelStyle = .regularSquare
		button.focusRingType = .none
		button.imagePosition = .imageTrailing
		button.wantsLayer = true
		button.layer?.cornerRadius = 6
		button.target = context.coordinator
		button.action = #selector(Coordinator.openMenu(_:))
		updateButton(button)
		return button
	}

	func updateNSView(_ nsView: NSButton, context: Context) {
		context.coordinator.parent = self
		updateButton(nsView)
	}

	private func updateButton(_ button: NSButton) {
		let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
		let attr = NSAttributedString(
			string: "  \(title) ",
			attributes: [
				.font: font,
				.foregroundColor: foreground
			]
		)
		button.attributedTitle = attr
		let chevron = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold))
		button.image = chevron
		button.contentTintColor = foreground
		button.layer?.backgroundColor = pillFill.cgColor
		button.sizeToFit()
		var size = button.frame.size
		size.width += 8
		size.height = 24
		button.frame.size = size
		button.invalidateIntrinsicContentSize()
		button.setAccessibilityLabel("Profile: \(title)")
	}

	final class Coordinator: NSObject {
		var parent: CreateSpaceProfileMenuButton

		init(_ parent: CreateSpaceProfileMenuButton) {
			self.parent = parent
		}

		@objc func openMenu(_ sender: NSButton) {
			let menu = NSMenu(title: "Profile")
			menu.autoenablesItems = false
			for profile in parent.profiles {
				let item = NSMenuItem(title: profile.name, action: #selector(selectProfile(_:)), keyEquivalent: "")
				item.target = self
				item.representedObject = profile.id
				item.state = (profile.id == parent.selectedProfileID) ? .on : .off
				menu.addItem(item)
			}
			menu.addItem(NSMenuItem.separator())
			let newItem = NSMenuItem(title: "New Profile…", action: #selector(selectNewProfile), keyEquivalent: "")
			newItem.target = self
			menu.addItem(newItem)
			menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY - 2), in: sender)
		}

		@objc private func selectProfile(_ sender: NSMenuItem) {
			if let id = sender.representedObject as? UUID {
				parent.onSelectProfile(id)
			}
		}

		@objc private func selectNewProfile() {
			parent.onNewProfile()
		}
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
