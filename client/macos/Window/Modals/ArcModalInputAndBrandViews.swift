import AppKit
import SwiftUI

struct ArcModalTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let isDark: Bool
	let textColor: NSColor
	let placeholderColor: NSColor
	var fontSize: CGFloat = 13.5
	var selectAllOnFocus: Bool = false
	var accessibilityIdentifier: String = "arcModalTextField"
	var accessibilityLabel: String = "Text Field"
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = ArcModalAccessibleField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: fontSize, weight: .regular)
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.setAccessibilityIdentifier(accessibilityIdentifier)
		field.setAccessibilityLabel(accessibilityLabel)
		field.onAccessibilityValueChanged = { [weak coordinator = context.coordinator] value in
			coordinator?.syncText(value)
		}
		applyStyle(to: field)
		field.stringValue = text
		DispatchQueue.main.async {
			guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return }
			window.makeFirstResponder(field)
			if let editor = field.currentEditor() as? NSTextView {
				editor.drawsBackground = false
				editor.backgroundColor = .clear
				editor.insertionPointColor = .controlAccentColor
				if selectAllOnFocus && !editor.hasMarkedText() {
					editor.selectAll(nil)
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
		var parent: ArcModalTextField

		init(_ parent: ArcModalTextField) {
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

private final class ArcModalAccessibleField: NSTextField {
	var onAccessibilityValueChanged: ((String) -> Void)?

	override func setAccessibilityValue(_ accessibilityValue: Any?) {
		super.setAccessibilityValue(accessibilityValue)
		onAccessibilityValueChanged?(stringValue)
	}
}

// MARK: - Shared Brand Mark Badge

struct ArcModalAppIconBadge: View {
	@Environment(\.colorScheme) private var colorScheme

	private var customBundledAppIcon: NSImage? {
		guard Bundle.main.bundleURL.pathExtension == "app",
		      Bundle.main.path(forResource: "app", ofType: "icns") != nil,
		      let icon = NSApp?.applicationIconImage,
		      icon.size.width > 0 else {
			return nil
		}
		return icon
	}

	var body: some View {
		if let customBundledAppIcon {
			Image(nsImage: customBundledAppIcon)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(width: 40, height: 40)
				.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		} else {
			ArcModalRibbonBrandMark(isDark: colorScheme == .dark)
				.frame(width: 40, height: 40)
		}
	}
}

private struct ArcModalRibbonBrandMark: View {
	let isDark: Bool

	private func drawStrokes(in context: inout GraphicsContext, size: CGSize, strokeWidth: CGFloat, asBacking: Bool) {
		let w = size.width
		let h = size.height

		var rightStroke = Path()
		rightStroke.move(to: CGPoint(x: w * 0.50, y: h * 0.21))
		rightStroke.addLine(to: CGPoint(x: w * 0.66, y: h * 0.78))

		var leftStroke = Path()
		leftStroke.move(to: CGPoint(x: w * 0.50, y: h * 0.21))
		leftStroke.addLine(to: CGPoint(x: w * 0.28, y: h * 0.78))

		var waveStroke = Path()
		waveStroke.move(to: CGPoint(x: w * 0.20, y: h * 0.54))
		waveStroke.addCurve(
			to: CGPoint(x: w * 0.80, y: h * 0.34),
			control1: CGPoint(x: w * 0.38, y: h * 0.74),
			control2: CGPoint(x: w * 0.68, y: h * 0.66)
		)

		let style = StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)

		if asBacking {
			let backing = isDark ? Color.white.opacity(0.95) : Color.white
			context.stroke(leftStroke, with: .color(backing), style: style)
			context.stroke(waveStroke, with: .color(backing), style: style)
			context.stroke(rightStroke, with: .color(backing), style: style)
		} else {
			context.stroke(
				leftStroke,
				with: .linearGradient(
					Gradient(colors: [
						Color(red: 0.16, green: 0.22, blue: 0.86),
						Color(red: 0.12, green: 0.09, blue: 0.58)
					]),
					startPoint: CGPoint(x: w * 0.48, y: h * 0.22),
					endPoint: CGPoint(x: w * 0.26, y: h * 0.80)
				),
				style: style
			)
			context.stroke(
				waveStroke,
				with: .linearGradient(
					Gradient(colors: [
						Color(red: 0.18, green: 0.28, blue: 0.94),
						Color(red: 0.96, green: 0.45, blue: 0.45)
					]),
					startPoint: CGPoint(x: w * 0.20, y: h * 0.54),
					endPoint: CGPoint(x: w * 0.80, y: h * 0.34)
				),
				style: style
			)
			context.stroke(
				rightStroke,
				with: .linearGradient(
					Gradient(colors: [
						Color(red: 0.96, green: 0.35, blue: 0.37),
						Color(red: 0.94, green: 0.41, blue: 0.44)
					]),
					startPoint: CGPoint(x: w * 0.50, y: h * 0.20),
					endPoint: CGPoint(x: w * 0.68, y: h * 0.80)
				),
				style: style
			)
		}
	}

	var body: some View {
		Canvas { context, size in
			drawStrokes(in: &context, size: size, strokeWidth: 11.5, asBacking: true)
			drawStrokes(in: &context, size: size, strokeWidth: 6.8, asBacking: false)
		}
		.shadow(color: Color.black.opacity(isDark ? 0.36 : 0.14), radius: 3.5, x: 0, y: 2)
		.accessibilityHidden(true)
	}
}
