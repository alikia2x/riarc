import AppKit
import SwiftUI

struct SidebarCreateSpaceView: View {
	static let presentationDuration: TimeInterval = 0.28

	static func presentationAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: presentationDuration, bounce: 0.0)
		}
		return .spring(response: presentationDuration, dampingFraction: 1.0)
	}

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var name = ""
	@State private var selectedIcon = ""
	@State private var draftTheme: SpaceTheme = .default
	@State private var selectedProfileID: UUID?
	@State private var pendingNewProfileName: String?
	@State private var hostWindow: NSWindow?
	@State private var showingIconPicker = false
	@State private var showingThemePicker = false
	@State private var iconButtonHovered = false
	@State private var themeRowHovered = false
	@State private var createButtonHovered = false
	@State private var cancelHovered = false

	static func effectiveTheme(previewedTheme: SpaceTheme?, activeTheme: SpaceTheme) -> SpaceTheme {
		previewedTheme ?? activeTheme
	}

	private var effectiveTheme: SpaceTheme {
		Self.effectiveTheme(previewedTheme: model.previewedTheme, activeTheme: model.snapshot.activeTheme)
	}

	private var colors: BrowserColors {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		return SidebarAppearance.adaptiveColors(for: effectiveTheme, systemColorScheme: sys)
	}

	private var canSubmit: Bool {
		let spaceValid = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		if let pending = pendingNewProfileName {
			return spaceValid && !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
		return spaceValid && (selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id) != nil
	}

	private var resolvedSelectedProfileID: UUID? {
		pendingNewProfileName != nil ? nil : (selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id)
	}

	private var selectedProfileName: String {
		if let pending = pendingNewProfileName {
			let trimmed = pending.trimmingCharacters(in: .whitespacesAndNewlines)
			return trimmed.isEmpty ? "New Profile…" : trimmed
		}
		let resolvedID = resolvedSelectedProfileID
		return model.snapshot.profiles.first(where: { $0.id == resolvedID })?.name ?? "Default"
	}

	private var createButtonRGB: (r: Double, g: Double, b: Double) {
		if draftTheme.style != .default, let first = draftTheme.colors.first {
			return (first.red, first.green, first.blue)
		}
		return (0x31 / 255.0, 0x39 / 255.0, 0xFB / 255.0)
	}

	private var createButtonFill: Color {
		let rgb = createButtonRGB
		return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
	}

	private var createButtonForeground: Color {
		let rgb = createButtonRGB
		let luminance = BrowserAppearance.relativeLuminance(r: rgb.r, g: rgb.g, b: rgb.b)
		return luminance > 0.38 ? Color(white: 0.08) : .white
	}

	private var inputSurfaceFill: Color {
		if colors.isDark {
			return Color.white.opacity(0.10)
		}
		return Color(.sRGB, white: 0.985, opacity: 0.96)
	}

	private var inputSurfaceBorder: Color {
		if colors.isDark {
			return Color.clear
		}
		return Color.black.opacity(0.11)
	}

	var body: some View {
		VStack(spacing: 14) {
			FannedSpaceCardsIllustration(theme: draftTheme)
				.frame(width: 82, height: 54)
				.padding(.top, 22)
				.accessibilityHidden(true)

			VStack(spacing: 5) {
				Text("Create a Space")
					.font(.system(size: 16.5, weight: .bold))
					.foregroundColor(Color(nsColor: colors.text))

				Text("Separate your tabs for life,\nwork, projects, and more.")
					.font(.system(size: 13))
					.foregroundColor(Color(nsColor: colors.secondaryText))
					.multilineTextAlignment(.center)
					.lineSpacing(2)
			}

			VStack(spacing: 8) {
				HStack(spacing: 8) {
					Button {
						showingIconPicker = true
					} label: {
						Group {
							if selectedIcon.isEmpty {
								Image(systemName: "plus")
									.font(.system(size: 10.5, weight: .medium))
									.foregroundColor(Color(nsColor: iconButtonHovered ? colors.text : colors.secondaryText))
									.frame(width: 20, height: 20)
									.background(
										RoundedRectangle(cornerRadius: 5, style: .continuous)
											.fill(iconButtonHovered ? Color(nsColor: colors.hover) : Color.clear)
									)
									.overlay(
										RoundedRectangle(cornerRadius: 5, style: .continuous)
											.strokeBorder(
												Color(nsColor: colors.secondaryText).opacity(iconButtonHovered ? 0.85 : 0.62),
												style: StrokeStyle(lineWidth: 0.9, dash: [2.2, 2.0])
											)
									)
							} else {
								SidebarSpaceIconView(
									iconName: selectedIcon,
									size: 13.5,
									weight: .semibold,
									color: Color(nsColor: colors.text)
								)
								.frame(width: 20, height: 20)
								.background(
									RoundedRectangle(cornerRadius: 5, style: .continuous)
										.fill(Color(nsColor: iconButtonHovered ? colors.selected : colors.hover))
								)
							}
						}
						.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { iconButtonHovered = $0 }
					.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: iconButtonHovered)
					.accessibilityLabel(Text("Choose Space Icon"))
					.popover(isPresented: $showingIconPicker, arrowEdge: .bottom) {
						SidebarIconPickerPopover(
							selectedIcon: $selectedIcon,
							showsReset: !selectedIcon.isEmpty,
							theme: effectiveTheme,
							onSelect: { symbol in
								selectedIcon = symbol
								showingIconPicker = false
							},
							onReset: {
								selectedIcon = ""
								showingIconPicker = false
							}
						)
						.sidebarPopoverAppearance(for: effectiveTheme)
					}

					CreateSpaceAdaptiveTextField(
						text: $name,
						placeholder: "Space name...",
						isDark: colors.isDark,
						textColor: colors.text,
						placeholderColor: colors.placeholder,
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
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.fill(inputSurfaceFill)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.strokeBorder(inputSurfaceBorder, lineWidth: 0.75)
				)

				HStack(spacing: 8) {
					ArcProfileSmileyGlyph(
						size: 14,
						color: Color(nsColor: colors.secondaryText)
					)
					.frame(width: 20)

					Text("Profile")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color(nsColor: colors.text))

					CreateSpaceProfilePill(
						title: selectedProfileName,
						profiles: model.snapshot.profiles,
						selectedProfileID: resolvedSelectedProfileID,
						pendingNewProfileName: pendingNewProfileName,
						colors: colors,
						onSelectProfile: { profileID in
							pendingNewProfileName = nil
							selectedProfileID = profileID
						},
						onNewProfile: { anchorWindow in
							presentCreateProfileModal(in: anchorWindow)
						}
					)

					Spacer(minLength: 4)

					ProfileInfoTooltipTrigger(
						foreground: colors.secondaryText,
						hoverForeground: colors.text,
						dismissToken: model.popoverDismissToken
					)
					.frame(width: 20, height: 20)
				}
				.padding(.horizontal, 10)
				.frame(height: 36)
				.background(
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.fill(Color(nsColor: colors.location))
				)

				Button {
					showingThemePicker = true
				} label: {
					HStack(spacing: 8) {
						Image(systemName: "paintbrush.pointed.fill")
							.font(.system(size: 12.5))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.frame(width: 20)
						Text("Choose a Theme")
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.text))
						Spacer(minLength: 4)
						if draftTheme.style != .default {
							Circle()
								.fill(SidebarAppearance.swatchColor(for: draftTheme))
								.frame(width: 14, height: 14)
								.overlay(
									Circle()
										.strokeBorder(Color(nsColor: colors.border), lineWidth: 0.75)
								)
						}
					}
					.padding(.horizontal, 10)
					.frame(height: 36)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color(nsColor: themeRowHovered ? colors.locationHover : colors.location))
					)
					.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.onHover { themeRowHovered = $0 }
				.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: themeRowHovered)
				.floatingThemePickerPanel(isPresented: $showingThemePicker) {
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
						.foregroundColor(createButtonForeground.opacity(canSubmit ? 1.0 : 0.58))
						.frame(maxWidth: .infinity)
						.frame(height: 36)
						.background(
							RoundedRectangle(cornerRadius: 10, style: .continuous)
								.fill(createButtonFill)
								.opacity(canSubmit ? (createButtonHovered ? 0.90 : 1.0) : 0.62)
						)
						.overlay(
							RoundedRectangle(cornerRadius: 10, style: .continuous)
								.strokeBorder(
									colors.isDark ? Color(nsColor: colors.border).opacity(0.45) : Color.clear,
									lineWidth: colors.isDark ? 0.5 : 0
								)
						)
						.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
				}
				.buttonStyle(.plain)
				.disabled(!canSubmit)
				.onHover { createButtonHovered = $0 }
				.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: createButtonHovered)
				.keyboardShortcut(.defaultAction)

				Button("Cancel") {
					dismissCreateProfileModal()
					model.cancelCreateSpace()
				}
				.buttonStyle(.plain)
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(Color(nsColor: colors.text).opacity(cancelHovered ? 0.95 : 0.72))
				.onHover { cancelHovered = $0 }
				.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: cancelHovered)
			}
			.padding(.bottom, 10)
		}
		.padding(.horizontal, 14)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.onAppear {
			selectedProfileID = model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id
		}
		.onDisappear {
			dismissCreateProfileModal()
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingIconPicker = false
			showingThemePicker = false
		}
	}

	private func presentCreateProfileModal(in anchorWindow: NSWindow?) {
		let targetWindow = anchorWindow ?? hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
		hostWindow = targetWindow
		guard let targetWindow else { return }
		let existingNames = model.snapshot.profiles.map(\.name)
		CreateProfileModalPresenter.present(
			in: targetWindow,
			existingProfileNames: existingNames,
			initialName: pendingNewProfileName ?? "",
			onCreate: { createdName in
				pendingNewProfileName = createdName
				selectedProfileID = nil
			}
		)
	}

	private func dismissCreateProfileModal() {
		if let hostWindow {
			CreateProfileModalPresenter.dismiss(in: hostWindow)
		} else if let keyWindow = NSApp.keyWindow {
			CreateProfileModalPresenter.dismiss(in: keyWindow)
		}
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		dismissCreateProfileModal()
		let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let chosenIcon = selectedIcon.trimmingCharacters(in: .whitespacesAndNewlines)
		let trimmedProfileName = pendingNewProfileName?.trimmingCharacters(in: .whitespacesAndNewlines)
		let chosenProfileID = (trimmedProfileName?.isEmpty == false)
			? nil
			: (selectedProfileID ?? model.snapshot.profiles.first?.id)
		model.createSpace(
			name: trimmedName,
			iconName: chosenIcon,
			theme: draftTheme,
			profileID: chosenProfileID,
			newProfileName: (trimmedProfileName?.isEmpty == false) ? trimmedProfileName : nil
		)
	}
}

private struct CreateSpaceAdaptiveTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let isDark: Bool
	let textColor: NSColor
	let placeholderColor: NSColor
	let autoFocus: Bool
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = AccessibleAdaptiveTextField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.backgroundColor = .clear
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: 13.5, weight: .regular)
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.onAccessibilityValueChanged = { [weak coordinator = context.coordinator] value in
			coordinator?.syncText(value)
		}
		applyStyle(to: field)
		field.stringValue = text
		if autoFocus {
			DispatchQueue.main.async {
				guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return }
				window.makeFirstResponder(field)
				if let editor = field.currentEditor() as? NSTextView {
					editor.insertionPointColor = .controlAccentColor
				}
			}
		}
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		applyStyle(to: nsView)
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
						editor.insertionPointColor = .controlAccentColor
					}
				}
			}
		}
	}

	private func applyStyle(to field: NSTextField) {
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if field.appearance?.name != targetAppearance?.name {
			field.appearance = targetAppearance
		}
		field.textColor = textColor
		field.placeholderAttributedString = NSAttributedString(
			string: placeholder,
			attributes: [
				.foregroundColor: placeholderColor,
				.font: NSFont.systemFont(ofSize: 13.5, weight: .regular)
			]
		)
		if let editor = field.currentEditor() as? NSTextView {
			editor.textColor = textColor
			editor.insertionPointColor = .controlAccentColor
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: CreateSpaceAdaptiveTextField
		var didInitialFocus = false

		init(_ parent: CreateSpaceAdaptiveTextField) {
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

private final class AccessibleAdaptiveTextField: NSTextField {
	var onAccessibilityValueChanged: ((String) -> Void)?

	override func setAccessibilityValue(_ accessibilityValue: Any?) {
		super.setAccessibilityValue(accessibilityValue)
		onAccessibilityValueChanged?(stringValue)
	}
}

private struct CreateSpaceProfilePill: View {
	let title: String
	let profiles: [ProfileRecord]
	let selectedProfileID: UUID?
	let pendingNewProfileName: String?
	let colors: BrowserColors
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: (NSWindow?) -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var pillFill: Color {
		if colors.isDark {
			return Color.white.opacity(hovered ? 0.16 : 0.11)
		}
		return Color.black.opacity(hovered ? 0.11 : 0.07)
	}

	var body: some View {
		HStack(spacing: 4) {
			Text(title)
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(Color(nsColor: colors.text))
				.lineLimit(1)

			Image(systemName: "chevron.down")
				.font(.system(size: 9, weight: .semibold))
				.foregroundColor(Color(nsColor: colors.secondaryText))
		}
		.padding(.horizontal, 9)
		.frame(height: 22)
		.background(
			Capsule(style: .continuous)
				.fill(pillFill)
		)
		.overlay(
			ProfileMenuHitTarget(
				title: title,
				profiles: profiles,
				selectedProfileID: selectedProfileID,
				pendingNewProfileName: pendingNewProfileName,
				onSelectProfile: onSelectProfile,
				onNewProfile: onNewProfile
			)
		)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: hovered)
	}
}

private struct ProfileMenuHitTarget: NSViewRepresentable {
	let title: String
	let profiles: [ProfileRecord]
	let selectedProfileID: UUID?
	let pendingNewProfileName: String?
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: (NSWindow?) -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSButton {
		let button = NSButton(frame: .zero)
		button.isBordered = false
		button.isTransparent = true
		button.title = ""
		button.focusRingType = .none
		button.target = context.coordinator
		button.action = #selector(Coordinator.openMenu(_:))
		button.setAccessibilityLabel("Profile: \(title)")
		return button
	}

	func updateNSView(_ nsView: NSButton, context: Context) {
		context.coordinator.parent = self
		nsView.setAccessibilityLabel("Profile: \(title)")
	}

	final class Coordinator: NSObject {
		var parent: ProfileMenuHitTarget
		weak var anchorWindow: NSWindow?

		init(_ parent: ProfileMenuHitTarget) {
			self.parent = parent
		}

		@objc func openMenu(_ sender: NSButton) {
			anchorWindow = sender.window
			let menu = NSMenu(title: "Profile")
			menu.autoenablesItems = false
			for profile in parent.profiles {
				let item = NSMenuItem(title: profile.name, action: #selector(selectProfile(_:)), keyEquivalent: "")
				item.target = self
				item.representedObject = profile.id
				item.state = (parent.pendingNewProfileName == nil && profile.id == parent.selectedProfileID) ? .on : .off
				menu.addItem(item)
			}
			if let pending = parent.pendingNewProfileName, !pending.isEmpty {
				let pendingItem = NSMenuItem(title: pending, action: #selector(selectNewProfile), keyEquivalent: "")
				pendingItem.target = self
				pendingItem.state = .on
				menu.addItem(pendingItem)
			}
			menu.addItem(NSMenuItem.separator())
			let newItem = NSMenuItem(title: "New Profile…", action: #selector(selectNewProfile), keyEquivalent: "")
			newItem.target = self
			menu.addItem(newItem)
			menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY - 4), in: sender)
		}

		@objc private func selectProfile(_ sender: NSMenuItem) {
			if let id = sender.representedObject as? UUID {
				parent.onSelectProfile(id)
			}
		}

		@objc private func selectNewProfile() {
			parent.onNewProfile(anchorWindow)
		}
	}
}

private struct ProfileInfoTooltipTrigger: NSViewRepresentable {
	let foreground: NSColor
	let hoverForeground: NSColor
	let dismissToken: Int

	func makeNSView(context: Context) -> ProfileInfoTooltipHostView {
		let view = ProfileInfoTooltipHostView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
		view.foreground = foreground
		view.hoverForeground = hoverForeground
		view.lastDismissToken = dismissToken
		return view
	}

	func updateNSView(_ nsView: ProfileInfoTooltipHostView, context: Context) {
		nsView.foreground = foreground
		nsView.hoverForeground = hoverForeground
		nsView.updateIconTint()
		if nsView.lastDismissToken != dismissToken {
			nsView.lastDismissToken = dismissToken
			nsView.hideTooltip()
		}
	}

	static func dismantleNSView(_ nsView: ProfileInfoTooltipHostView, coordinator: ()) {
		nsView.hideTooltip()
	}
}

enum ProfileInfoTooltipLayout {
	static let shadowPadding: CGFloat = 34
	static let leadingGapFromAnchor: CGFloat = 14
	static let trailingGapWhenFlipped: CGFloat = 18
	static let topOffsetFromAnchorMaxY: CGFloat = -4

	static func panelOrigin(
		anchorOnScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect?
	) -> NSPoint {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)

		var contentX = anchorOnScreen.maxX + leadingGapFromAnchor
		var contentY = anchorOnScreen.maxY + topOffsetFromAnchorMaxY - contentHeight

		if let visibleFrame = visibleScreenFrame {
			let safeBounds = visibleFrame.insetBy(dx: 8, dy: 8)
			if contentX + contentWidth > safeBounds.maxX {
				contentX = anchorOnScreen.minX - trailingGapWhenFlipped - contentWidth
			}
			contentX = min(
				max(safeBounds.minX, contentX),
				max(safeBounds.minX, safeBounds.maxX - contentWidth)
			)
			contentY = min(
				max(safeBounds.minY, contentY),
				max(safeBounds.minY, safeBounds.maxY - contentHeight)
			)
		}

		return NSPoint(
			x: (contentX - shadowPadding).rounded(),
			y: (contentY - shadowPadding).rounded()
		)
	}
}

private final class ProfileInfoTooltipPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

private final class ProfileInfoTooltipHostView: NSView {
	static let tooltipCopy = "You can use a Profile to give this Space its own logins, history, and browsing data."

	var foreground: NSColor = .secondaryLabelColor
	var hoverForeground: NSColor = .labelColor
	var lastDismissToken: Int = 0

	private let iconView = NSImageView()
	private var trackingArea: NSTrackingArea?
	private var isHovered = false
	private var tooltipPanel: NSPanel?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
		iconView.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "Profile Information")?
			.withSymbolConfiguration(config)
		iconView.imageAlignment = .alignCenter
		iconView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(iconView)
		NSLayoutConstraint.activate([
			iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
			iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
			iconView.widthAnchor.constraint(equalToConstant: 16),
			iconView.heightAnchor.constraint(equalToConstant: 16)
		])
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("Profile Information")
		setAccessibilityHelp(Self.tooltipCopy)
		updateIconTint()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		hideTooltip()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			hideTooltip()
		}
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		updateIconTint()
		showTooltip()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateIconTint()
		hideTooltip()
	}

	override func mouseDown(with event: NSEvent) {
		if tooltipPanel?.isVisible == true {
			hideTooltip()
		} else {
			showTooltip()
		}
	}

	func updateIconTint() {
		iconView.contentTintColor = isHovered ? hoverForeground : foreground
	}

	func showTooltip() {
		guard let parentWindow = window, !isHiddenOrHasHiddenAncestor else { return }
		let panel = tooltipPanel ?? makeTooltipPanel()
		tooltipPanel = panel

		let anchorInWindow = convert(bounds, to: nil)
		let anchorOnScreen = parentWindow.convertToScreen(anchorInWindow)
		let panelSize = panel.frame.size
		let visibleFrame = (parentWindow.screen ?? NSScreen.main)?.visibleFrame
		let origin = ProfileInfoTooltipLayout.panelOrigin(
			anchorOnScreen: anchorOnScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleFrame
		)
		panel.setFrameOrigin(origin)
		if panel.parent !== parentWindow {
			parentWindow.addChildWindow(panel, ordered: .above)
		}
		if NSApp.activationPolicy() != .prohibited {
			panel.orderFront(nil)
		}
	}

	func hideTooltip() {
		guard let panel = tooltipPanel else { return }
		if let parent = panel.parent {
			parent.removeChildWindow(panel)
		}
		panel.orderOut(nil)
	}

	private func makeTooltipPanel() -> NSPanel {
		let hosting = NSHostingView(rootView: ProfileInfoTooltipCard())
		if #available(macOS 13.0, *) { hosting.sizingOptions = [] }
		if #available(macOS 13.3, *) { hosting.safeAreaRegions = [] }
		hosting.wantsLayer = true
		if #available(macOS 14.0, *) {
			hosting.clipsToBounds = false
		}
		hosting.layer?.backgroundColor = NSColor.clear.cgColor
		hosting.layer?.masksToBounds = false
		let fitting = hosting.fittingSize
		let panel = ProfileInfoTooltipPanel(
			contentRect: NSRect(origin: .zero, size: fitting),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = false
		panel.ignoresMouseEvents = true
		panel.hidesOnDeactivate = true
		panel.level = .floating
		panel.appearance = NSAppearance(named: .darkAqua)
		panel.contentView = hosting
		return panel
	}
}

struct ProfileInfoTooltipCard: View {
	var body: some View {
		Text(ProfileInfoTooltipHostView.tooltipCopy)
			.font(.system(size: 12.5, weight: .regular))
			.foregroundColor(Color.white.opacity(0.95))
			.lineSpacing(2.5)
			.fixedSize(horizontal: false, vertical: true)
			.padding(.horizontal, 14)
			.padding(.vertical, 12)
			.frame(width: 214, alignment: .leading)
			.background(
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.fill(Color(red: 0.08, green: 0.10, blue: 0.36))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.strokeBorder(Color(red: 0.28, green: 0.34, blue: 0.72).opacity(0.42), lineWidth: 0.75)
			)
			.shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 5)
			.padding(ProfileInfoTooltipLayout.shadowPadding)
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
			miniCard(fill: Color.white.opacity(0.94), badgeColor: Color.green.opacity(0.70))
				.rotationEffect(.degrees(-12))
				.offset(x: -16, y: 3)

			miniCard(fill: Color.white.opacity(0.94), badgeColor: Color.orange.opacity(0.75))
				.rotationEffect(.degrees(12))
				.offset(x: 16, y: 3)

			RoundedRectangle(cornerRadius: 6)
				.fill(Color.white)
				.frame(width: 34, height: 42)
				.overlay(
					VStack(spacing: 3) {
						RoundedRectangle(cornerRadius: 2.5)
							.fill(accentColor.opacity(0.24))
							.frame(width: 24, height: 15)
							.overlay(
								Image(systemName: "laptopcomputer")
									.font(.system(size: 8.5, weight: .semibold))
									.foregroundColor(Color(white: 0.25))
							)
						RoundedRectangle(cornerRadius: 1)
							.fill(Color.black.opacity(0.14))
							.frame(width: 22, height: 3)
						RoundedRectangle(cornerRadius: 1)
							.fill(Color.black.opacity(0.08))
							.frame(width: 16, height: 2.5)
					}
				)
				.shadow(color: Color.black.opacity(0.14), radius: 4, x: 0, y: 2)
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
