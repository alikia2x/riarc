import AppKit
import SwiftUI

final class StageFindBarModel: ObservableObject {
	@Published var findState = TabFindState()
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)
	var pendingFocusRequest: Bool = false

	var isPresented: Bool {
		findState.isVisible
	}

	var shouldRenderContent: Bool {
		findState.isVisible
	}

	var onQueryChanged: ((String, Bool) -> Void)?
	var onFindNext: ((Bool) -> Void)?
	var onToggleMatchCase: (() -> Void)?
	var onDismiss: (() -> Void)?
}

private struct FindInputTextField: NSViewRepresentable {
	@Binding var text: String
	let textColor: NSColor
	let matchCase: Bool
	let consumeFocusRequest: () -> Bool
	let onTextChanged: (String) -> Void
	let onSubmit: (Bool) -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = NSTextField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.backgroundColor = .clear
		field.focusRingType = .none
		field.wantsLayer = true
		field.layer?.backgroundColor = NSColor.clear.cgColor
		field.layer?.isOpaque = false
		field.font = .systemFont(ofSize: 13)
		field.placeholderString = "Find in page"
		field.textColor = textColor
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.stringValue = text
		consumePendingFocusIfNeeded(field)
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		if nsView.textColor != textColor {
			nsView.textColor = textColor
		}
		let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
		if !isComposing, nsView.stringValue != text {
			nsView.stringValue = text
		}
		if let editor = nsView.currentEditor() as? NSTextView {
			CommandBarInputField.configureFieldEditor(editor, for: nsView)
		}
		consumePendingFocusIfNeeded(nsView)
	}

	private func consumePendingFocusIfNeeded(_ field: NSTextField) {
		guard consumeFocusRequest() else { return }
		if let window = field.window, !field.isHiddenOrHasHiddenAncestor {
			window.makeFirstResponder(field)
			if let editor = field.currentEditor() as? NSTextView {
				CommandBarInputField.configureFieldEditor(editor, for: field)
				editor.selectAll(nil)
			}
		} else {
			DispatchQueue.main.async { [weak field] in
				guard let field,
				      let window = field.window,
				      !field.isHiddenOrHasHiddenAncestor else { return }
				window.makeFirstResponder(field)
				if let editor = field.currentEditor() as? NSTextView {
					CommandBarInputField.configureFieldEditor(editor, for: field)
					editor.selectAll(nil)
				}
			}
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: FindInputTextField

		init(_ parent: FindInputTextField) {
			self.parent = parent
		}

		func controlTextDidBeginEditing(_ obj: Notification) {
			guard let field = obj.object as? NSTextField,
			      let editor = field.currentEditor() as? NSTextView else { return }
			CommandBarInputField.configureFieldEditor(editor, for: field)
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
				return
			}
			let value = field.stringValue
			parent.text = value
			parent.onTextChanged(value)
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() {
				return false
			}
			if commandSelector == #selector(NSResponder.insertNewline(_:)) {
				let isShift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
				parent.onSubmit(!isShift)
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

struct StageFindBarView: View {
	static let shadowPadding: CGFloat = 32

	@ObservedObject var model: StageFindBarModel

	private var matchSummary: String {
		if model.findState.query.isEmpty {
			return ""
		}
		return "\(model.findState.activeMatchOrdinal)/\(model.findState.numberOfMatches)"
	}

	var body: some View {
		if model.shouldRenderContent {
			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(Color(nsColor: model.colors.secondaryText))

				FindInputTextField(
					text: Binding(
						get: { model.findState.query },
						set: { model.findState.query = $0 }
					),
					textColor: model.colors.text,
					matchCase: model.findState.matchCase,
					consumeFocusRequest: {
						guard model.pendingFocusRequest else { return false }
						model.pendingFocusRequest = false
						return true
					},
					onTextChanged: { query in
						model.onQueryChanged?(query, model.findState.matchCase)
					},
					onSubmit: { forward in
						model.onFindNext?(forward)
					},
					onCancel: {
						model.onDismiss?()
					}
				)
				.frame(minWidth: 120, maxWidth: .infinity, minHeight: 22, maxHeight: 22)

				if !matchSummary.isEmpty {
					Text(matchSummary)
						.font(.system(size: 11.5, weight: .medium).monospacedDigit())
						.foregroundColor(Color(nsColor: model.colors.secondaryText))
						.fixedSize()
						.accessibilityLabel(Text("\(model.findState.activeMatchOrdinal) of \(model.findState.numberOfMatches) matches"))
				}

				Button {
					model.onToggleMatchCase?()
				} label: {
					Text("Aa")
						.font(.system(size: 11, weight: model.findState.matchCase ? .bold : .medium))
						.foregroundColor(model.findState.matchCase ? Color.white : Color(nsColor: model.colors.secondaryText))
						.frame(width: 24, height: 22)
						.background(
							RoundedRectangle(cornerRadius: 5, style: .continuous)
								.fill(model.findState.matchCase ? Color.accentColor : Color.clear)
						)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Match Case")
				.accessibilityLabel(Text("Match Case"))

				Button {
					model.onFindNext?(false)
				} label: {
					Image(systemName: "chevron.up")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(Color(nsColor: model.colors.text))
						.frame(width: 22, height: 22)
						.opacity(model.findState.query.isEmpty ? 0.35 : 1.0)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.disabled(model.findState.query.isEmpty)
				.help("Previous Match")
				.accessibilityLabel(Text("Previous Match"))

				Button {
					model.onFindNext?(true)
				} label: {
					Image(systemName: "chevron.down")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(Color(nsColor: model.colors.text))
						.frame(width: 22, height: 22)
						.opacity(model.findState.query.isEmpty ? 0.35 : 1.0)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.disabled(model.findState.query.isEmpty)
				.help("Next Match")
				.accessibilityLabel(Text("Next Match"))

				Button {
					model.onDismiss?()
				} label: {
					Image(systemName: "xmark")
						.font(.system(size: 10.5, weight: .semibold))
						.foregroundColor(Color(nsColor: model.colors.secondaryText))
						.frame(width: 22, height: 22)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Close Find Bar")
				.accessibilityLabel(Text("Close Find Bar"))
			}
			.padding(.horizontal, 10)
			.padding(.vertical, 7)
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(Color(nsColor: model.colors.stage).opacity(0.96))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(Color(nsColor: model.colors.border), lineWidth: 1)
			)
			.shadow(color: Color.black.opacity(model.colors.isDark ? 0.40 : 0.14), radius: 12, y: 4)
			.padding(Self.shadowPadding)
			.transaction { $0.animation = nil }
		}
	}
}
