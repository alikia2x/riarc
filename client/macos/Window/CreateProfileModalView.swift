import AppKit
import SwiftUI

struct CreateProfileModalView: View {
	let existingProfileNames: [String]
	let onCreate: (String) -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var profileName: String
	@State private var cancelHovered = false
	@State private var createHovered = false

	init(
		existingProfileNames: [String] = [],
		initialName: String = "",
		onCreate: @escaping (String) -> Void,
		onCancel: @escaping () -> Void
	) {
		self.existingProfileNames = existingProfileNames
		self.onCreate = onCreate
		self.onCancel = onCancel
		self._profileName = State(initialValue: initialName)
	}

	static func normalizedName(_ raw: String) -> String {
		raw.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func isDuplicateName(_ raw: String, existingNames: [String]) -> Bool {
		let candidate = normalizedName(raw).lowercased()
		guard !candidate.isEmpty else { return false }
		return existingNames.contains { normalizedName($0).lowercased() == candidate }
	}

	static func canCreate(name: String, existingNames: [String]) -> Bool {
		let trimmed = normalizedName(name)
		guard !trimmed.isEmpty else { return false }
		return !isDuplicateName(trimmed, existingNames: existingNames)
	}

	private var trimmedName: String {
		Self.normalizedName(profileName)
	}

	private var isDuplicate: Bool {
		Self.isDuplicateName(profileName, existingNames: existingProfileNames)
	}

	private var canSubmit: Bool {
		Self.canCreate(name: profileName, existingNames: existingProfileNames)
	}

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var cardFill: Color {
		isDark
			? Color(red: 0.086, green: 0.094, blue: 0.168)
			: Color(red: 0.985, green: 0.988, blue: 1.0)
	}

	private var cardBorder: Color {
		isDark
			? Color.white.opacity(0.11)
			: Color.black.opacity(0.10)
	}

	private var primaryText: Color {
		isDark ? Color.white.opacity(0.95) : Color(white: 0.10)
	}

	private var secondaryText: Color {
		isDark ? Color.white.opacity(0.68) : Color(white: 0.36)
	}

	private var mutedText: Color {
		isDark ? Color.white.opacity(0.48) : Color(white: 0.48)
	}

	private var cancelFill: Color {
		if isDark {
			return Color.white.opacity(cancelHovered ? 0.16 : 0.10)
		}
		return Color.black.opacity(cancelHovered ? 0.10 : 0.06)
	}

	private var createFill: Color {
		if isDark {
			return Color(red: 0.22, green: 0.26, blue: 0.78).opacity(createHovered ? 1.0 : 0.92)
		}
		return Color(red: 0.26, green: 0.31, blue: 0.86).opacity(createHovered ? 1.0 : 0.94)
	}

	var body: some View {
		ZStack {
			Color.black.opacity(isDark ? 0.54 : 0.34)
				.ignoresSafeArea()
				.contentShape(Rectangle())
				.onTapGesture {
					onCancel()
				}

			VStack(alignment: .leading, spacing: 14) {
				ProfileSmileyPlusBadge(isDark: isDark)

				VStack(alignment: .leading, spacing: 7) {
					Text("Create a new Profile")
						.font(.system(size: 15.5, weight: .bold))
						.foregroundColor(primaryText)

					Text("Profiles make your Spaces truly separate \u{2014} with their own history, saved passwords, extensions, and other browsing data. No more flipping between work and personal accounts!")
						.font(.system(size: 12, weight: .regular))
						.foregroundColor(secondaryText)
						.lineSpacing(2.5)
						.fixedSize(horizontal: false, vertical: true)
				}

				VStack(alignment: .leading, spacing: 8) {
					Text("What do you want to call this Profile?")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(primaryText.opacity(0.90))

					VStack(spacing: 6) {
						CreateProfileTextField(
							text: $profileName,
							placeholder: "Personal",
							isDark: isDark,
							textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
							placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
							onSubmit: { submitIfValid() },
							onCancel: { onCancel() }
						)
						.frame(height: 22)

						Rectangle()
							.fill(isDuplicate ? Color.red.opacity(0.75) : (isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.16)))
							.frame(height: 1)
					}

					if isDuplicate {
						Text("A Profile with this name already exists.")
							.font(.system(size: 11, weight: .medium))
							.foregroundColor(Color.red.opacity(0.92))
					}

					HStack(spacing: 5) {
						Image(systemName: "info.circle")
							.font(.system(size: 11))
							.foregroundColor(mutedText)
						Text("Profiles are not synced between computers.")
							.font(.system(size: 11, weight: .regular))
							.foregroundColor(mutedText)
					}
					.padding(.top, 2)
				}

				HStack(spacing: 8) {
					Spacer(minLength: 0)

					Button {
						onCancel()
					} label: {
						HStack(spacing: 6) {
							Text("Cancel")
								.font(.system(size: 12.5, weight: .medium))
								.foregroundColor(primaryText.opacity(0.92))
							KeycapHintPill(label: "ESC", isDark: isDark, onPrimary: false)
						}
						.padding(.horizontal, 12)
						.frame(height: 32)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(cancelFill)
						)
						.overlay(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.strokeBorder(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: 0.75)
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
					}
					.buttonStyle(.plain)
					.onHover { cancelHovered = $0 }
					.accessibilityIdentifier("createProfileCancelButton")

					Button {
						submitIfValid()
					} label: {
						HStack(spacing: 6) {
							Text("Create Profile")
								.font(.system(size: 12.5, weight: .semibold))
								.foregroundColor(Color.white.opacity(canSubmit ? 0.98 : 0.54))
							KeycapHintPill(label: "\u{23CE}", isDark: isDark, onPrimary: true)
								.opacity(canSubmit ? 1.0 : 0.54)
						}
						.padding(.horizontal, 12)
						.frame(height: 32)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(createFill)
								.opacity(canSubmit ? 1.0 : 0.45)
						)
						.overlay(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.strokeBorder(Color.white.opacity(canSubmit ? 0.14 : 0.06), lineWidth: 0.75)
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
					}
					.buttonStyle(.plain)
					.disabled(!canSubmit)
					.onHover { createHovered = $0 }
					.accessibilityIdentifier("createProfileConfirmButton")
				}
				.padding(.top, 6)
			}
			.padding(24)
			.frame(width: 364, alignment: .leading)
			.background(
				RoundedRectangle(cornerRadius: 16, style: .continuous)
					.fill(cardFill)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 16, style: .continuous)
					.strokeBorder(cardBorder, lineWidth: 0.85)
			)
			.shadow(color: Color.black.opacity(isDark ? 0.48 : 0.22), radius: 28, x: 0, y: 12)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		onCreate(trimmedName)
	}
}

private struct ProfileSmileyPlusBadge: View {
	let isDark: Bool

	var body: some View {
		ZStack(alignment: .bottomTrailing) {
			ZStack {
				Circle()
					.fill(
						LinearGradient(
							colors: isDark
								? [Color(red: 0.22, green: 0.24, blue: 0.56), Color(red: 0.16, green: 0.18, blue: 0.44)]
								: [Color(red: 0.30, green: 0.34, blue: 0.86), Color(red: 0.22, green: 0.26, blue: 0.74)],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.frame(width: 38, height: 38)
					.overlay(
						Circle()
							.strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
					)

				VStack(spacing: 4) {
					HStack(spacing: 6) {
						Capsule()
							.fill(Color.white.opacity(0.94))
							.frame(width: 2.8, height: 7.5)
						Capsule()
							.fill(Color.white.opacity(0.94))
							.frame(width: 2.8, height: 7.5)
					}
					Path { path in
						path.addArc(
							center: CGPoint(x: 8, y: 0),
							radius: 6.5,
							startAngle: .degrees(20),
							endAngle: .degrees(160),
							clockwise: false
						)
					}
					.stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
					.frame(width: 16, height: 7)
				}
			}

			ZStack {
				Circle()
					.fill(Color(red: 0.18, green: 0.78, blue: 0.36))
					.frame(width: 15, height: 15)
					.overlay(
						Circle()
							.strokeBorder(isDark ? Color(red: 0.086, green: 0.094, blue: 0.168) : Color.white, lineWidth: 1.5)
					)

				Image(systemName: "plus")
					.font(.system(size: 8.5, weight: .bold))
					.foregroundColor(.white)
			}
			.offset(x: 3, y: 3)
		}
		.frame(width: 41, height: 41, alignment: .topLeading)
		.accessibilityHidden(true)
	}
}

private struct KeycapHintPill: View {
	let label: String
	let isDark: Bool
	let onPrimary: Bool

	var body: some View {
		Text(label)
			.font(.system(size: 9.5, weight: .semibold, design: .rounded))
			.foregroundColor(onPrimary ? Color.white.opacity(0.92) : (isDark ? Color.white.opacity(0.76) : Color(white: 0.30)))
			.padding(.horizontal, 5)
			.padding(.vertical, 2)
			.background(
				RoundedRectangle(cornerRadius: 4, style: .continuous)
					.fill(onPrimary ? Color.white.opacity(0.18) : (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)))
			)
	}
}

private struct CreateProfileTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let isDark: Bool
	let textColor: NSColor
	let placeholderColor: NSColor
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = CreateProfileAccessibleField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: 13.5, weight: .regular)
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.setAccessibilityIdentifier("createProfileNameField")
		field.setAccessibilityLabel("Profile Name")
		field.onAccessibilityValueChanged = { [weak coordinator = context.coordinator] value in
			coordinator?.syncText(value)
		}
		applyStyle(to: field)
		field.stringValue = text
		DispatchQueue.main.async {
			guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return }
			window.makeFirstResponder(field)
			if let editor = field.currentEditor() as? NSTextView {
				editor.insertionPointColor = .controlAccentColor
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
		var parent: CreateProfileTextField

		init(_ parent: CreateProfileTextField) {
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

private final class CreateProfileAccessibleField: NSTextField {
	var onAccessibilityValueChanged: ((String) -> Void)?

	override func setAccessibilityValue(_ accessibilityValue: Any?) {
		super.setAccessibilityValue(accessibilityValue)
		onAccessibilityValueChanged?(stringValue)
	}
}

final class CreateProfileModalOverlayHostView: NSView {
	var onEscape: (() -> Void)?
	private var hostingView: NSHostingView<CreateProfileModalView>?

	init(
		existingProfileNames: [String],
		initialName: String,
		onCreate: @escaping (String) -> Void,
		onCancel: @escaping () -> Void
	) {
		super.init(frame: .zero)
		self.onEscape = onCancel
		translatesAutoresizingMaskIntoConstraints = false
		wantsLayer = true
		setAccessibilityIdentifier("createProfileModalOverlay")

		let modalView = CreateProfileModalView(
			existingProfileNames: existingProfileNames,
			initialName: initialName,
			onCreate: onCreate,
			onCancel: onCancel
		)
		let hosting = NSHostingView(rootView: modalView)
		hosting.translatesAutoresizingMaskIntoConstraints = false
		addSubview(hosting)
		NSLayoutConstraint.activate([
			hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
			hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
			hosting.topAnchor.constraint(equalTo: topAnchor),
			hosting.bottomAnchor.constraint(equalTo: bottomAnchor)
		])
		self.hostingView = hosting
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if event.type == .keyDown,
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
			onEscape?()
			return true
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		onEscape?()
	}
}

enum CreateProfileModalPresenter {
	@discardableResult
	static func present(
		in window: NSWindow,
		existingProfileNames: [String] = [],
		initialName: String = "",
		onCreate: @escaping (String) -> Void,
		onCancel: (() -> Void)? = nil
	) -> CreateProfileModalOverlayHostView? {
		guard let contentView = window.contentView else { return nil }
		dismiss(in: window)

		weak var overlayRef: CreateProfileModalOverlayHostView?
		let dismissOverlay: () -> Void = { [weak window] in
			guard let window else { return }
			if let overlay = overlayRef, overlay.superview != nil {
				overlay.removeFromSuperview()
			} else {
				dismiss(in: window)
			}
		}

		let overlay = CreateProfileModalOverlayHostView(
			existingProfileNames: existingProfileNames,
			initialName: initialName,
			onCreate: { createdName in
				dismissOverlay()
				onCreate(createdName)
			},
			onCancel: {
				dismissOverlay()
				onCancel?()
			}
		)
		overlayRef = overlay

		contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
		NSLayoutConstraint.activate([
			overlay.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			overlay.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			overlay.topAnchor.constraint(equalTo: contentView.topAnchor),
			overlay.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
		])
		contentView.layoutSubtreeIfNeeded()
		return overlay
	}

	static func dismiss(in window: NSWindow) {
		guard let contentView = window.contentView else { return }
		for subview in contentView.subviews where subview is CreateProfileModalOverlayHostView {
			subview.removeFromSuperview()
		}
	}

	static func isPresented(in window: NSWindow) -> Bool {
		guard let contentView = window.contentView else { return false }
		return contentView.subviews.contains { $0 is CreateProfileModalOverlayHostView }
	}
}
