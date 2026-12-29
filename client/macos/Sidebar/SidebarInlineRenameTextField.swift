import AppKit
import SwiftUI

struct SidebarInlineRenameTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let font: NSFont
	let textColor: NSColor
	let selectionFillColor: NSColor
	let selectionTextColor: NSColor
	var isBordered: Bool = false
	var commitOnFocusLoss: Bool = true
	let onCommit: () -> Void
	let onCancel: () -> Void
	var onFieldReady: ((NSTextField) -> Void)? = nil

	static func applySelectionStyle(
		to field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor
	) {
		CommandBarInputField.applySelectionStyle(
			to: field,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor
		)
	}

	@discardableResult
	static func focusAndStyle(
		_ field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor,
		selectAll: Bool = true
	) -> Bool {
		CommandBarInputField.focus(
			field,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor,
			selectAll: selectAll,
			onlySelectIfFocusing: true
		)
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> InlineRenameNSTextField {
		let field = InlineRenameNSTextField(frame: .zero)
		field.isBordered = isBordered
		field.isBezeled = isBordered
		field.bezelStyle = isBordered ? .roundedBezel : .squareBezel
		field.drawsBackground = isBordered
		field.backgroundColor = isBordered ? .textBackgroundColor : .clear
		field.focusRingType = isBordered ? .default : .none
		if !isBordered {
			field.wantsLayer = true
			field.layer?.backgroundColor = NSColor.clear.cgColor
			field.layer?.isOpaque = false
		}
		field.isEditable = true
		field.isSelectable = true
		field.font = font
		field.textColor = textColor
		field.placeholderString = placeholder
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.stringValue = text
		field.onMoveToWindow = { [weak coordinator = context.coordinator] attachedField in
			coordinator?.focusInitialIfNeeded(attachedField)
		}
		field.onDidBecomeFirstResponder = { [weak coordinator = context.coordinator] activeField in
			coordinator?.applyCurrentStyle(to: activeField)
		}
		onFieldReady?(field)
		context.coordinator.focusInitialIfNeeded(field)
		return field
	}

	func updateNSView(_ nsView: InlineRenameNSTextField, context: Context) {
		context.coordinator.parent = self
		if nsView.font != font {
			nsView.font = font
		}
		if nsView.textColor != textColor {
			nsView.textColor = textColor
		}
		if nsView.placeholderString != placeholder {
			nsView.placeholderString = placeholder
		}
		let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
		if !isComposing, nsView.stringValue != text {
			nsView.stringValue = text
		}
		context.coordinator.applyCurrentStyle(to: nsView)
		context.coordinator.focusInitialIfNeeded(nsView)
	}

	final class InlineRenameNSTextField: NSTextField {
		var onMoveToWindow: ((InlineRenameNSTextField) -> Void)?
		var onDidBecomeFirstResponder: ((InlineRenameNSTextField) -> Void)?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if window != nil {
				onMoveToWindow?(self)
			}
		}

		override func becomeFirstResponder() -> Bool {
			let became = super.becomeFirstResponder()
			if became {
				onDidBecomeFirstResponder?(self)
			}
			return became
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: SidebarInlineRenameTextField
		private var didRequestInitialFocus = false
		private var didFinish = false

		init(_ parent: SidebarInlineRenameTextField) {
			self.parent = parent
		}

		func applyCurrentStyle(to field: NSTextField) {
			SidebarInlineRenameTextField.applySelectionStyle(
				to: field,
				textColor: parent.textColor,
				selectionFillColor: parent.selectionFillColor,
				selectionTextColor: parent.selectionTextColor
			)
		}

		func focusInitialIfNeeded(_ field: NSTextField) {
			guard !didRequestInitialFocus, let _ = field.window else { return }
			didRequestInitialFocus = true
			if SidebarInlineRenameTextField.focusAndStyle(
				field,
				textColor: parent.textColor,
				selectionFillColor: parent.selectionFillColor,
				selectionTextColor: parent.selectionTextColor,
				selectAll: true
			) {
				return
			}
			DispatchQueue.main.async { [weak self, weak field] in
				guard let self, let field, !self.didFinish else { return }
				_ = SidebarInlineRenameTextField.focusAndStyle(
					field,
					textColor: self.parent.textColor,
					selectionFillColor: self.parent.selectionFillColor,
					selectionTextColor: self.parent.selectionTextColor,
					selectAll: true
				)
			}
		}

		func controlTextDidBeginEditing(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			applyCurrentStyle(to: field)
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
				return
			}
			parent.text = field.stringValue
			applyCurrentStyle(to: field)
		}

		func controlTextDidEndEditing(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			parent.text = field.stringValue
			guard parent.commitOnFocusLoss, !didFinish else { return }
			didFinish = true
			parent.onCommit()
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if commandSelector == #selector(NSResponder.insertNewline(_:)) {
				if textView.hasMarkedText() {
					return false
				}
				if let field = control as? NSTextField {
					parent.text = field.stringValue
				}
				guard !didFinish else { return true }
				didFinish = true
				parent.onCommit()
				return true
			}
			if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
				if textView.hasMarkedText() {
					return false
				}
				guard !didFinish else { return true }
				didFinish = true
				parent.onCancel()
				return true
			}
			return false
		}
	}
}
