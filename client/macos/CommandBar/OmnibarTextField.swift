import AppKit
import SwiftUI

/// Canonical 5-seam CJK IME composition guard shared across text fields,
/// `ArcWindow.sendEvent(_:)` / `performKeyEquivalent(with:)`, overlay/panel key monitors,
/// and inline rename field editors.
enum IMECompositionGuard {
	/// Returns `true` if the active first responder in `window` (falling back to
	/// `NSApp?.keyWindow` so child `NSPanel` search fields are covered) currently holds
	/// uncommitted IME marked text (such as Chinese Pinyin, Japanese, or Korean composition).
	static func hasActiveMarkedText(in window: NSWindow? = NSApp?.keyWindow) -> Bool {
		guard let targetWindow = window ?? NSApp?.keyWindow else { return false }
		return hasActiveMarkedText(for: targetWindow.firstResponder)
	}

	static func hasActiveMarkedText(for event: NSEvent) -> Bool {
		hasActiveMarkedText(in: event.window ?? NSApp?.keyWindow)
	}

	static func hasActiveMarkedText(in field: NSTextField) -> Bool {
		if let editor = field.currentEditor() as? NSTextInputClient, editor.hasMarkedText() {
			return true
		}
		if let window = field.window,
		   let editor = window.firstResponder as? NSTextView,
		   (editor.delegate as AnyObject?) === field,
		   editor.hasMarkedText() {
			return true
		}
		return false
	}

	static func hasActiveMarkedText(for responder: NSResponder?) -> Bool {
		guard let responder else { return false }
		if let client = responder as? NSTextInputClient, client.hasMarkedText() {
			return true
		}
		if let field = responder as? NSTextField {
			return hasActiveMarkedText(in: field)
		}
		return false
	}
}

/// Top-level helper matching the 5-seam CJK IME composition contract.
func hasActiveMarkedText(in window: NSWindow? = NSApp?.keyWindow) -> Bool {
	IMECompositionGuard.hasActiveMarkedText(in: window)
}

/// Shared AppKit `NSTextField` & field-editor configuration utilities used across
/// Command Bar, Inline URL Bar, Find Bar, Folder Preview Search, and Inline Rename editors.
enum OmnibarFieldEditor {
	static func configureTextField(
		_ field: NSTextField,
		bordered: Bool = false,
		font: NSFont,
		textColor: NSColor,
		placeholder: String,
		placeholderColor: NSColor? = nil
	) {
		field.isBordered = bordered
		field.isBezeled = bordered
		field.bezelStyle = bordered ? .roundedBezel : .squareBezel
		field.drawsBackground = bordered
		field.backgroundColor = bordered ? .textBackgroundColor : .clear
		field.focusRingType = bordered ? .default : .none
		if !bordered {
			field.wantsLayer = true
			field.layer?.backgroundColor = NSColor.clear.cgColor
			field.layer?.isOpaque = false
		}
		field.isEditable = true
		field.isSelectable = true
		field.font = font
		field.textColor = textColor
		applyPlaceholder(placeholder, font: font, color: placeholderColor, to: field)
		field.lineBreakMode = .byTruncatingTail
		field.usesSingleLineMode = true
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.cell?.wraps = false
	}

	static func applyPlaceholder(
		_ placeholder: String,
		font: NSFont,
		color: NSColor?,
		to field: NSTextField
	) {
		if let color {
			field.placeholderAttributedString = NSAttributedString(
				string: placeholder,
				attributes: [
					.font: font,
					.foregroundColor: color
				]
			)
		} else {
			field.placeholderAttributedString = nil
			field.placeholderString = placeholder
		}
	}

	static func configureFieldEditor(
		_ editor: NSTextView,
		for field: NSTextField,
		disableTextAssistance: Bool = true
	) {
		editor.drawsBackground = field.drawsBackground
		editor.backgroundColor = field.drawsBackground
			? (field.backgroundColor ?? .textBackgroundColor)
			: .clear
		if !field.drawsBackground {
			editor.wantsLayer = true
			editor.layer?.backgroundColor = NSColor.clear.cgColor
			editor.layer?.isOpaque = false
		}
		if disableTextAssistance {
			editor.isAutomaticSpellingCorrectionEnabled = false
			editor.isAutomaticTextCompletionEnabled = false
			editor.isContinuousSpellCheckingEnabled = false
			editor.isGrammarCheckingEnabled = false
			editor.isAutomaticQuoteSubstitutionEnabled = false
			editor.isAutomaticDashSubstitutionEnabled = false
			editor.isAutomaticTextReplacementEnabled = false
			if #available(macOS 15.0, *) {
				editor.inlinePredictionType = .no
			}
		}
	}

	static func applySelectionStyle(
		to field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor,
		disableTextAssistance: Bool = true
	) {
		guard let editor = field.currentEditor() as? NSTextView else { return }
		configureFieldEditor(editor, for: field, disableTextAssistance: disableTextAssistance)
		editor.selectedTextAttributes = [
			.backgroundColor: selectionFillColor,
			.foregroundColor: selectionTextColor
		]
		editor.insertionPointColor = textColor
	}

	@discardableResult
	static func focus(
		_ field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor,
		selectAll: Bool,
		onlySelectIfFocusing: Bool = false
	) -> Bool {
		guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return false }
		let alreadyFocused = (window.firstResponder === field) || (window.firstResponder === field.currentEditor())
		if !alreadyFocused {
			_ = window.makeFirstResponder(field)
		}
		applySelectionStyle(
			to: field,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor
		)
		if selectAll,
		   !field.stringValue.isEmpty,
		   !IMECompositionGuard.hasActiveMarkedText(in: field),
		   (!onlySelectIfFocusing || !alreadyFocused) {
			field.currentEditor()?.selectAll(nil)
		}
		return (window.firstResponder === field) || (window.firstResponder === field.currentEditor())
	}

	/// Synchronizes `text` into `field` only when no IME composition is active.
	@discardableResult
	static func syncPlainText(_ text: String, into field: NSTextField) -> Bool {
		guard !IMECompositionGuard.hasActiveMarkedText(in: field) else {
			return false
		}
		if field.stringValue != text {
			field.stringValue = text
		}
		return true
	}

	static func isDeleteCommand(_ selector: Selector) -> Bool {
		selector == #selector(NSResponder.deleteBackward(_:))
			|| selector == #selector(NSResponder.deleteForward(_:))
			|| selector == #selector(NSResponder.deleteWordBackward(_:))
			|| selector == #selector(NSResponder.deleteToBeginningOfLine(_:))
	}
}

/// Reusable borderless AppKit `NSTextField` subclass with responder lifecycle hooks
/// and built-in IME composition state inspection.
class OmnibarNSTextField: NSTextField {
	static let willBecomeFirstResponderNotification = Notification.Name("RiArcOmnibarNSTextFieldWillBecomeFirstResponder")
	static let didEndFocusNotification = Notification.Name("RiArcOmnibarNSTextFieldDidEndFocus")

	var onMoveToWindow: ((OmnibarNSTextField) -> Void)?
	var onWillFocus: ((NSResponder?) -> Void)?
	var onDidBecomeFirstResponder: ((OmnibarNSTextField) -> Void)?

	var hasActiveMarkedText: Bool {
		IMECompositionGuard.hasActiveMarkedText(in: self)
	}

	override var isHidden: Bool {
		didSet {
			if isHidden && !oldValue {
				NotificationCenter.default.post(name: Self.didEndFocusNotification, object: self)
			}
		}
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			NotificationCenter.default.post(name: Self.didEndFocusNotification, object: self)
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			onMoveToWindow?(self)
		}
	}

	override func mouseDown(with event: NSEvent) {
		onWillFocus?(window?.firstResponder)
		super.mouseDown(with: event)
	}

	override func becomeFirstResponder() -> Bool {
		onWillFocus?(window?.firstResponder)
		NotificationCenter.default.post(name: Self.willBecomeFirstResponderNotification, object: self)
		let became = super.becomeFirstResponder()
		if became {
			onDidBecomeFirstResponder?(self)
		} else {
			NotificationCenter.default.post(name: Self.didEndFocusNotification, object: self)
		}
		return became
	}
}

/// Unified single-line omnibar input field shared by Command Bar and Inline URL Bar,
/// enforcing transparent non-opaque field-editor styling, inline autocomplete suffix
/// handling, and the full CJK IME `hasMarkedText()` contract.
struct OmnibarTextField: NSViewRepresentable {
	@Binding var text: String
	var inlineCompletionSuffix: String = ""
	let placeholder: String
	var placeholderColor: NSColor? = nil
	let font: NSFont
	let textColor: NSColor
	let selectionFillColor: NSColor
	let selectionTextColor: NSColor
	let presentationID: Int
	let isPresented: Bool
	let onTextChanged: (String) -> Void
	var onTextChangedWithDeletion: ((String, Bool) -> Void)? = nil
	var onCommitInlineCompletion: (() -> Bool)? = nil
	var onClearInlineCompletion: (() -> Void)? = nil
	var onActivateSiteSearch: (() -> Bool)? = nil
	var onClearSiteSearch: (() -> Void)? = nil
	var isSiteSearchActive: Bool = false
	let onMoveSelection: (Int) -> Void
	let onSubmit: () -> Void
	var onSubmitWithDisposition: ((CommandBarSubmitDisposition) -> Void)? = nil
	let onCancel: () -> Void
	var onFieldReady: ((NSTextField) -> Void)? = nil

	static func configureFieldEditor(
		_ editor: NSTextView,
		for field: NSTextField,
		disableTextAssistance: Bool = true
	) {
		OmnibarFieldEditor.configureFieldEditor(
			editor,
			for: field,
			disableTextAssistance: disableTextAssistance
		)
	}

	static func applySelectionStyle(
		to field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor,
		disableTextAssistance: Bool = true
	) {
		OmnibarFieldEditor.applySelectionStyle(
			to: field,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor,
			disableTextAssistance: disableTextAssistance
		)
	}

	@discardableResult
	static func focus(
		_ field: NSTextField,
		textColor: NSColor,
		selectionFillColor: NSColor,
		selectionTextColor: NSColor,
		selectAll: Bool,
		onlySelectIfFocusing: Bool = false
	) -> Bool {
		OmnibarFieldEditor.focus(
			field,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor,
			selectAll: selectAll,
			onlySelectIfFocusing: onlySelectIfFocusing
		)
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = OmnibarNSTextField(frame: .zero)
		OmnibarFieldEditor.configureTextField(
			field,
			bordered: false,
			font: font,
			textColor: textColor,
			placeholder: placeholder,
			placeholderColor: placeholderColor
		)
		field.delegate = context.coordinator
		field.stringValue = text
		context.coordinator.didNotifyFieldReady = true
		onFieldReady?(field)
		if isPresented {
			context.coordinator.lastPresentationID = presentationID
			_ = Self.focus(
				field,
				textColor: textColor,
				selectionFillColor: selectionFillColor,
				selectionTextColor: selectionTextColor,
				selectAll: !text.isEmpty
			)
			context.coordinator.recordAppliedStyle(
				for: field,
				textColor: textColor,
				selectionFillColor: selectionFillColor,
				selectionTextColor: selectionTextColor
			)
		}
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		if !context.coordinator.didNotifyFieldReady {
			context.coordinator.didNotifyFieldReady = true
			onFieldReady?(nsView)
		}
		if nsView.font != font {
			nsView.font = font
		}
		if nsView.textColor != textColor {
			nsView.textColor = textColor
		}
		if let placeholderColor {
			let currentPlaceholder = nsView.placeholderAttributedString
			let existingColor = currentPlaceholder?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
			let existingFont = currentPlaceholder?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
			if currentPlaceholder?.string != placeholder
				|| existingColor != placeholderColor
				|| existingFont != font {
				OmnibarFieldEditor.applyPlaceholder(placeholder, font: font, color: placeholderColor, to: nsView)
			}
		} else if nsView.placeholderString != placeholder {
			OmnibarFieldEditor.applyPlaceholder(placeholder, font: font, color: nil, to: nsView)
		}
		let isComposing = IMECompositionGuard.hasActiveMarkedText(in: nsView)
		let displayedText = text + inlineCompletionSuffix
		if isComposing {
			if !inlineCompletionSuffix.isEmpty || !context.coordinator.lastInlineSuffix.isEmpty {
				context.coordinator.lastInlineSuffix = ""
				if let clearInlineCompletion = onClearInlineCompletion {
					DispatchQueue.main.async {
						clearInlineCompletion()
					}
				}
			}
		} else {
			if let editor = nsView.currentEditor() as? NSTextView {
				let currentString = editor.string
				let needsTextUpdate = (currentString != displayedText)
				let suffixChanged = (context.coordinator.lastInlineSuffix != inlineCompletionSuffix)
				let desiredSelection: NSRange?
				if !inlineCompletionSuffix.isEmpty, (needsTextUpdate || suffixChanged) {
					desiredSelection = NSRange(
						location: (text as NSString).length,
						length: (inlineCompletionSuffix as NSString).length
					)
				} else if needsTextUpdate,
				          inlineCompletionSuffix.isEmpty,
				          !context.coordinator.lastInlineSuffix.isEmpty {
					let endPos = (displayedText as NSString).length
					let clampedLocation = min(editor.selectedRange.location, endPos)
					desiredSelection = NSRange(location: clampedLocation, length: 0)
				} else {
					desiredSelection = nil
				}
				if needsTextUpdate || desiredSelection != nil {
					context.coordinator.isApplyingProgrammaticUpdate = true
					CATransaction.begin()
					CATransaction.setDisableActions(true)
					if needsTextUpdate, let storage = editor.textStorage {
						let currentNS = currentString as NSString
						let prefixNS = text as NSString
						let typingAttrs: [NSAttributedString.Key: Any] = [
							.font: font,
							.foregroundColor: textColor
						]
						storage.beginEditing()
						if currentNS.length >= prefixNS.length,
						   currentNS.substring(to: prefixNS.length) == text {
							let replaceRange = NSRange(
								location: prefixNS.length,
								length: currentNS.length - prefixNS.length
							)
							storage.replaceCharacters(
								in: replaceRange,
								with: NSAttributedString(string: inlineCompletionSuffix, attributes: typingAttrs)
							)
						} else {
							storage.replaceCharacters(
								in: NSRange(location: 0, length: currentNS.length),
								with: NSAttributedString(string: displayedText, attributes: typingAttrs)
							)
						}
						storage.endEditing()
						editor.typingAttributes = typingAttrs
						if let desiredSelection {
							editor.selectedRange = desiredSelection
						}
					} else {
						if needsTextUpdate {
							editor.string = displayedText
						}
						if let desiredSelection {
							editor.selectedRange = desiredSelection
						}
					}
					CATransaction.commit()
					context.coordinator.isApplyingProgrammaticUpdate = false
				}
			} else if nsView.stringValue != displayedText {
				context.coordinator.isApplyingProgrammaticUpdate = true
				nsView.stringValue = displayedText
				context.coordinator.isApplyingProgrammaticUpdate = false
			}
			context.coordinator.lastInlineSuffix = inlineCompletionSuffix
		}
		context.coordinator.applySelectionStyleIfNeeded(
			to: nsView,
			textColor: textColor,
			selectionFillColor: selectionFillColor,
			selectionTextColor: selectionTextColor
		)
		if isPresented {
			if context.coordinator.lastPresentationID != presentationID {
				context.coordinator.lastPresentationID = presentationID
				_ = Self.focus(
					nsView,
					textColor: textColor,
					selectionFillColor: selectionFillColor,
					selectionTextColor: selectionTextColor,
					selectAll: !text.isEmpty && nsView.stringValue == text,
					onlySelectIfFocusing: true
				)
				context.coordinator.recordAppliedStyle(
					for: nsView,
					textColor: textColor,
					selectionFillColor: selectionFillColor,
					selectionTextColor: selectionTextColor
				)
			}
		} else {
			context.coordinator.lastPresentationID = -1
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		private struct AppliedEditorStyle: Equatable {
			let editorID: ObjectIdentifier
			let textRGBA: [CGFloat]
			let selectionFillRGBA: [CGFloat]
			let selectionTextRGBA: [CGFloat]

			init(editor: NSTextView, textColor: NSColor, selectionFillColor: NSColor, selectionTextColor: NSColor) {
				editorID = ObjectIdentifier(editor)
				textRGBA = Self.rgba(textColor)
				selectionFillRGBA = Self.rgba(selectionFillColor)
				selectionTextRGBA = Self.rgba(selectionTextColor)
			}

			private static func rgba(_ color: NSColor) -> [CGFloat] {
				let resolved = BrowserAppearance.resolveSRGB(color)
				var r: CGFloat = 0
				var g: CGFloat = 0
				var b: CGFloat = 0
				var a: CGFloat = 0
				resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
				return [r, g, b, a]
			}
		}

		var parent: OmnibarTextField
		var lastPresentationID: Int = -1
		var didNotifyFieldReady = false
		var isApplyingProgrammaticUpdate = false
		var pendingDeleteCommand = false
		var lastInlineSuffix = ""
		private var lastAppliedStyle: AppliedEditorStyle?
		private var selectionObserver: NSObjectProtocol?
		private weak var observedField: NSTextField?

		init(_ parent: OmnibarTextField) {
			self.parent = parent
		}

		deinit {
			removeSelectionObserver()
		}

		private func installSelectionObserver(for field: NSTextField) {
			removeSelectionObserver()
			guard let editor = field.currentEditor() as? NSTextView else { return }
			observedField = field
			selectionObserver = NotificationCenter.default.addObserver(
				forName: NSTextView.didChangeSelectionNotification,
				object: editor,
				queue: nil
			) { [weak self] notification in
				guard let self, let textView = notification.object as? NSTextView else { return }
				self.handleEditorSelectionDidChange(textView)
			}
		}

		private func removeSelectionObserver() {
			if let selectionObserver {
				NotificationCenter.default.removeObserver(selectionObserver)
				self.selectionObserver = nil
			}
			observedField = nil
		}

		private func handleEditorSelectionDidChange(_ editor: NSTextView) {
			guard !isApplyingProgrammaticUpdate,
			      !editor.hasMarkedText(),
			      !parent.inlineCompletionSuffix.isEmpty,
			      let field = observedField else {
				return
			}
			let typedLength = (parent.text as NSString).length
			let suffixLength = (parent.inlineCompletionSuffix as NSString).length
			let expectedRange = NSRange(location: typedLength, length: suffixLength)
			let currentRange = editor.selectedRange
			guard currentRange != expectedRange else { return }
			// If the editor string was already edited (e.g. Backspace deleting the selected suffix),
			// controlTextDidChange will handle it; here we handle pure caret movement / mid-text clicks.
			guard editor.string == parent.text + parent.inlineCompletionSuffix else { return }

			let clampedLocation = min(currentRange.location, typedLength)
			isApplyingProgrammaticUpdate = true
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			if let storage = editor.textStorage {
				let suffixRange = NSRange(
					location: typedLength,
					length: max(0, (editor.string as NSString).length - typedLength)
				)
				if suffixRange.length > 0 {
					storage.beginEditing()
					storage.deleteCharacters(in: suffixRange)
					storage.endEditing()
				}
				editor.selectedRange = NSRange(location: clampedLocation, length: 0)
			} else {
				field.stringValue = parent.text
				editor.selectedRange = NSRange(location: clampedLocation, length: 0)
			}
			CATransaction.commit()
			lastInlineSuffix = ""
			isApplyingProgrammaticUpdate = false
			parent.onClearInlineCompletion?()
		}

		func recordAppliedStyle(
			for field: NSTextField,
			textColor: NSColor,
			selectionFillColor: NSColor,
			selectionTextColor: NSColor
		) {
			guard let editor = field.currentEditor() as? NSTextView else {
				lastAppliedStyle = nil
				return
			}
			lastAppliedStyle = AppliedEditorStyle(
				editor: editor,
				textColor: textColor,
				selectionFillColor: selectionFillColor,
				selectionTextColor: selectionTextColor
			)
		}

		func applySelectionStyleIfNeeded(
			to field: NSTextField,
			textColor: NSColor,
			selectionFillColor: NSColor,
			selectionTextColor: NSColor,
			force: Bool = false
		) {
			guard let editor = field.currentEditor() as? NSTextView else {
				lastAppliedStyle = nil
				return
			}
			let candidate = AppliedEditorStyle(
				editor: editor,
				textColor: textColor,
				selectionFillColor: selectionFillColor,
				selectionTextColor: selectionTextColor
			)
			guard force || candidate != lastAppliedStyle else { return }
			OmnibarFieldEditor.applySelectionStyle(
				to: field,
				textColor: textColor,
				selectionFillColor: selectionFillColor,
				selectionTextColor: selectionTextColor
			)
			lastAppliedStyle = candidate
		}

		func controlTextDidBeginEditing(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			installSelectionObserver(for: field)
			applySelectionStyleIfNeeded(
				to: field,
				textColor: parent.textColor,
				selectionFillColor: parent.selectionFillColor,
				selectionTextColor: parent.selectionTextColor,
				force: true
			)
		}

		func controlTextDidEndEditing(_ obj: Notification) {
			removeSelectionObserver()
		}

		func controlTextDidChange(_ obj: Notification) {
			guard !isApplyingProgrammaticUpdate,
			      let field = obj.object as? NSTextField else { return }
			if IMECompositionGuard.hasActiveMarkedText(in: field) {
				if !parent.inlineCompletionSuffix.isEmpty || !lastInlineSuffix.isEmpty {
					lastInlineSuffix = ""
					parent.onClearInlineCompletion?()
				}
				return
			}
			let wasDelete = pendingDeleteCommand
			pendingDeleteCommand = false
			let value = field.stringValue
			if parent.text != value {
				parent.text = value
			}
			if let onTextChangedWithDeletion = parent.onTextChangedWithDeletion {
				onTextChangedWithDeletion(value, wasDelete)
			} else {
				parent.onTextChanged(value)
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() {
				return false
			}
			if OmnibarFieldEditor.isDeleteCommand(commandSelector) {
				if commandSelector == #selector(NSResponder.deleteBackward(_:)),
				   parent.isSiteSearchActive,
				   textView.string.isEmpty {
					parent.onClearSiteSearch?()
					return true
				}
				pendingDeleteCommand = true
				return false
			}
			if commandSelector == #selector(NSResponder.insertTab(_:)) {
				if parent.onActivateSiteSearch?() == true {
					isApplyingProgrammaticUpdate = true
					textView.string = ""
					textView.selectedRange = NSRange(location: 0, length: 0)
					lastInlineSuffix = ""
					isApplyingProgrammaticUpdate = false
					return true
				}
				if !parent.inlineCompletionSuffix.isEmpty,
				   parent.onCommitInlineCompletion?() == true {
					let endLoc = (textView.string as NSString).length
					isApplyingProgrammaticUpdate = true
					textView.selectedRange = NSRange(location: endLoc, length: 0)
					isApplyingProgrammaticUpdate = false
					return true
				}
				return true
			}
			if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
				return true
			}
			if (commandSelector == #selector(NSResponder.moveRight(_:))
				|| commandSelector == #selector(NSResponder.moveToEndOfLine(_:))
				|| commandSelector == #selector(NSResponder.moveToEndOfParagraph(_:))),
			   !parent.inlineCompletionSuffix.isEmpty,
			   parent.onCommitInlineCompletion?() == true {
				let endLoc = (textView.string as NSString).length
				isApplyingProgrammaticUpdate = true
				textView.selectedRange = NSRange(location: endLoc, length: 0)
				isApplyingProgrammaticUpdate = false
				return true
			}
			if commandSelector == #selector(NSResponder.moveUp(_:)) {
				parent.onMoveSelection(-1)
				return true
			}
			if commandSelector == #selector(NSResponder.moveDown(_:)) {
				parent.onMoveSelection(1)
				return true
			}
			if commandSelector == #selector(NSResponder.insertNewline(_:)) {
				let flags = NSApp?.currentEvent?.modifierFlags.intersection([.command, .option]) ?? []
				let disposition: CommandBarSubmitDisposition
				if flags.contains(.option) {
					disposition = .splitView
				} else if flags.contains(.command) {
					disposition = .newTab
				} else {
					disposition = .defaultAction
				}
				if let onSubmitWithDisposition = parent.onSubmitWithDisposition {
					onSubmitWithDisposition(disposition)
				} else {
					parent.onSubmit()
				}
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
