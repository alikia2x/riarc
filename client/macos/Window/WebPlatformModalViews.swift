import AppKit
import SwiftUI

// MARK: - Secure Text Field for Arc Modals

struct ArcModalSecureField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let isDark: Bool
	let textColor: NSColor
	let placeholderColor: NSColor
	var fontSize: CGFloat = 13.5
	var accessibilityIdentifier: String = "arcModalSecureField"
	var accessibilityLabel: String = "Password"
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSSecureTextField {
		let field = NSSecureTextField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: fontSize, weight: .regular)
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.setAccessibilityIdentifier(accessibilityIdentifier)
		field.setAccessibilityLabel(accessibilityLabel)
		applyStyle(to: field)
		field.stringValue = text
		return field
	}

	func updateNSView(_ nsView: NSSecureTextField, context: Context) {
		context.coordinator.parent = self
		applyStyle(to: nsView)
		let isComposing = IMECompositionGuard.hasActiveMarkedText(in: nsView)
		if !isComposing && nsView.stringValue != text {
			nsView.stringValue = text
		}
	}

	private func applyStyle(to field: NSSecureTextField) {
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if field.appearance?.name != targetAppearance?.name {
			field.appearance = targetAppearance
		}
		field.textColor = textColor
		field.placeholderAttributedString = NSAttributedString(
			string: placeholder,
			attributes: [
				.foregroundColor: placeholderColor,
				.font: NSFont.systemFont(ofSize: fontSize, weight: .regular)
			]
		)
		if let editor = field.currentEditor() as? NSTextView {
			editor.drawsBackground = false
			editor.backgroundColor = .clear
			editor.textColor = textColor
			editor.insertionPointColor = .controlAccentColor
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: ArcModalSecureField

		init(_ parent: ArcModalSecureField) {
			self.parent = parent
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSSecureTextField else { return }
			if IMECompositionGuard.hasActiveMarkedText(in: field) {
				return
			}
			let value = field.stringValue
			if parent.text != value {
				parent.text = value
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() || IMECompositionGuard.hasActiveMarkedText(in: textView.window) {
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

// MARK: - HTTP Basic / Digest / Proxy Auth Modal

final class HTTPAuthModalState: ObservableObject {
	let requestID: UInt64
	let challenge: SDKAuthChallenge
	@Published var username: String = ""
	@Published var password: String = ""

	init(requestID: UInt64, challenge: SDKAuthChallenge) {
		self.requestID = requestID
		self.challenge = challenge
	}
}

struct HTTPAuthModalView: View {
	@ObservedObject var state: HTTPAuthModalState
	let onSignIn: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	private var isDark: Bool { colorScheme == .dark }

	private var title: String {
		state.challenge.isProxy ? "Proxy sign in" : "Sign in to \(state.challenge.displayHost)"
	}

	private var subtitle: String? {
		let realm = state.challenge.realm.trimmingCharacters(in: .whitespacesAndNewlines)
		if !realm.isEmpty {
			return realm
		}
		if state.challenge.isProxy && !state.challenge.host.isEmpty {
			return state.challenge.displayHost
		}
		return nil
	}

	var body: some View {
		ArcModalCard(width: 410, onBackdropCancel: onCancel) {
			HStack(alignment: .top, spacing: 12) {
				ZStack {
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.fill(Color.primary.opacity(isDark ? 0.12 : 0.07))
						.frame(width: 38, height: 38)
					Image(systemName: "lock.fill")
						.font(.system(size: 16, weight: .semibold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
				}

				VStack(alignment: .leading, spacing: 3) {
					Text(title)
						.font(.system(size: 15.5, weight: .semibold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)

					if let subtitle {
						Text(subtitle)
							.font(.system(size: 12))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
							.lineLimit(2)
					}
				}
				Spacer(minLength: 0)
			}

			VStack(spacing: 10) {
				ArcModalTextField(
					text: $state.username,
					placeholder: "Username",
					isDark: isDark,
					textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
					placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
					accessibilityIdentifier: "httpAuthUsernameField",
					accessibilityLabel: "Username",
					onSubmit: onSignIn,
					onCancel: onCancel
				)
				.frame(height: 20)
				.padding(.horizontal, 10)
				.padding(.vertical, 7)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
				)

				ArcModalSecureField(
					text: $state.password,
					placeholder: "Password",
					isDark: isDark,
					textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
					placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
					accessibilityIdentifier: "httpAuthPasswordField",
					accessibilityLabel: "Password",
					onSubmit: onSignIn,
					onCancel: onCancel
				)
				.frame(height: 20)
				.padding(.horizontal, 10)
				.padding(.vertical, 7)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
				)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)
				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "httpAuthCancelButton",
					action: onCancel
				)
				ArcModalButton(
					title: "Sign In",
					role: .primary,
					keycap: .returnKey,
					accessibilityID: "httpAuthSignInButton",
					action: onSignIn
				)
			}
			.padding(.top, 2)
		}
	}
}

enum HTTPAuthModalPresenter {
	@discardableResult
	static func present(
		in window: NSWindow,
		state: HTTPAuthModalState,
		onSubmit: @escaping (String, String) -> Void,
		onCancel: @escaping () -> Void
	) -> ArcModalOverlayHostView? {
		var resolved = false
		let finishSubmit: () -> Void = {
			guard !resolved else { return }
			resolved = true
			onSubmit(state.username, state.password)
		}
		let finishCancel: () -> Void = {
			guard !resolved else { return }
			resolved = true
			onCancel()
		}
		let overlay = ArcModalPresenter.present(
			in: window,
			id: .httpAuth(state.requestID),
			accessibilityIdentifier: "httpAuthModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: finishSubmit,
			onCancel: finishCancel
		) { dismissOverlay in
			HTTPAuthModalView(
				state: state,
				onSignIn: {
					dismissOverlay()
					finishSubmit()
				},
				onCancel: {
					dismissOverlay()
					finishCancel()
				}
			)
		}
		overlay?.onDisplacedCancel = finishCancel
		return overlay
	}
}

// MARK: - JavaScript Dialog & beforeunload Modal

final class JsDialogModalState: ObservableObject {
	let requestID: UInt64
	let dialog: SDKJsDialog
	@Published var promptText: String

	init(requestID: UInt64, dialog: SDKJsDialog) {
		self.requestID = requestID
		self.dialog = dialog
		self.promptText = dialog.defaultPromptText
	}
}

private struct ClampedScrollableMessageLayout: Layout {
	let maxHeight: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		guard let textView = subviews.first else { return .zero }
		let width = proposal.width ?? (400 - ArcModalPalette.cardHorizontalPadding * 2)
		let natural = textView.sizeThatFits(ProposedViewSize(width: width, height: nil))
		return CGSize(width: width, height: min(natural.height, maxHeight))
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		guard subviews.count >= 2 else { return }
		let natural = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
		let fitsWithoutScroll = natural.height <= maxHeight + 0.5
		if fitsWithoutScroll {
			subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
			subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
		} else {
			subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
			subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
		}
	}
}

struct JsDialogMessageContent: View {
	let messageText: String
	let isDark: Bool
	var maxHeight: CGFloat = 260

	var body: some View {
		ClampedScrollableMessageLayout(maxHeight: maxHeight) {
			Text(messageText)
				.font(.system(size: 13))
				.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				.lineSpacing(2)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
				.clipped()

			ScrollView(.vertical, showsIndicators: true) {
				Text(messageText)
					.font(.system(size: 13))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2)
					.fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.clipped()
		}
	}
}

struct JsDialogModalView: View {
	@ObservedObject var state: JsDialogModalState
	let onAccept: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	private var isDark: Bool { colorScheme == .dark }

	private var headerTitle: String {
		if state.dialog.type == .beforeUnload {
			return state.dialog.isReload ? "Reload site?" : "Leave site?"
		}
		let host = state.dialog.displayHost
		return host.isEmpty ? "This page says" : "\(host) says"
	}

	private var messageText: String {
		if state.dialog.type == .beforeUnload {
			return "Changes you made may not be saved."
		}
		return state.dialog.message
	}

	private var confirmTitle: String {
		if state.dialog.type == .beforeUnload {
			return state.dialog.isReload ? "Reload" : "Leave"
		}
		return "OK"
	}

	var body: some View {
		ArcModalCard(width: 400, onBackdropCancel: onCancel) {
			VStack(alignment: .leading, spacing: 8) {
				Text(headerTitle)
					.font(.system(size: 15.5, weight: .semibold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
					.fixedSize(horizontal: false, vertical: true)

				if !messageText.isEmpty {
					JsDialogMessageContent(messageText: messageText, isDark: isDark)
				}
			}

			if state.dialog.type == .prompt {
				ArcModalTextField(
					text: $state.promptText,
					placeholder: "",
					isDark: isDark,
					textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
					placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
					selectAllOnFocus: true,
					accessibilityIdentifier: "jsDialogPromptField",
					accessibilityLabel: "Response",
					onSubmit: onAccept,
					onCancel: onCancel
				)
				.frame(height: 20)
				.padding(.horizontal, 10)
				.padding(.vertical, 7)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
				)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)
				if state.dialog.type != .alert {
					ArcModalButton(
						title: "Cancel",
						role: .secondary,
						keycap: .escape,
						accessibilityID: "jsDialogCancelButton",
						action: onCancel
					)
				}
				ArcModalButton(
					title: confirmTitle,
					role: state.dialog.type == .beforeUnload ? .destructive : .primary,
					keycap: .returnKey,
					accessibilityID: "jsDialogConfirmButton",
					action: onAccept
				)
			}
			.padding(.top, 2)
		}
	}
}

enum JsDialogModalPresenter {
	@discardableResult
	static func present(
		in window: NSWindow,
		state: JsDialogModalState,
		onAccept: @escaping (String?) -> Void,
		onCancel: @escaping () -> Void
	) -> ArcModalOverlayHostView? {
		var resolved = false
		let finishAccept: () -> Void = {
			guard !resolved else { return }
			resolved = true
			let text = state.dialog.type == .prompt ? state.promptText : nil
			onAccept(text)
		}
		let finishCancel: () -> Void = {
			guard !resolved else { return }
			resolved = true
			onCancel()
		}
		let modalID: ArcModalID = state.dialog.type == .beforeUnload
			? .beforeUnload(state.requestID)
			: .jsDialog(state.requestID)
		let overlay = ArcModalPresenter.present(
			in: window,
			id: modalID,
			accessibilityIdentifier: state.dialog.type == .beforeUnload
				? "beforeUnloadModalOverlay"
				: "jsDialogModalOverlay",
			focusOverlayImmediately: state.dialog.type != .prompt,
			onConfirm: finishAccept,
			onCancel: finishCancel
		) { dismissOverlay in
			JsDialogModalView(
				state: state,
				onAccept: {
					dismissOverlay()
					finishAccept()
				},
				onCancel: {
					dismissOverlay()
					finishCancel()
				}
			)
		}
		overlay?.onDisplacedCancel = finishCancel
		return overlay
	}
}
