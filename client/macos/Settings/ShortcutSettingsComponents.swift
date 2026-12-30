import AppKit
import SwiftUI

struct ArcDecorativeKeycap: View {
	let symbol: String
	let isSmiley: Bool
	var size: CGFloat = 48
	var isMuted: Bool = false

	private var capWidth: CGFloat {
		symbol.count > 1 ? max(size + 18, 66) : size
	}

	private var borderColor: Color {
		isMuted ? Color.secondary.opacity(0.45) : Color(red: 0.16, green: 0.44, blue: 0.96)
	}

	private var fillColor: Color {
		isMuted ? Color.secondary.opacity(0.14) : Color(red: 0.85, green: 0.90, blue: 1.0)
	}

	private var glyphColor: Color {
		isMuted ? Color.secondary.opacity(0.75) : Color(red: 0.12, green: 0.36, blue: 0.88)
	}

	var body: some View {
		let radius = size * 0.25
		ZStack {
			RoundedRectangle(cornerRadius: radius, style: .continuous)
				.fill(fillColor)
				.frame(width: capWidth, height: size)
				.overlay(
					RoundedRectangle(cornerRadius: radius, style: .continuous)
						.strokeBorder(borderColor, lineWidth: size >= 46 ? 3 : 2.5)
				)
				.shadow(color: borderColor.opacity(isMuted ? 0.10 : 0.28), radius: 6, x: 0, y: 2)

			if isSmiley {
				VStack(spacing: 4) {
					HStack(spacing: 7) {
						Capsule()
							.fill(glyphColor)
							.frame(width: 3, height: 8)
						Capsule()
							.fill(glyphColor)
							.frame(width: 3, height: 8)
					}
					Path { path in
						path.addArc(
							center: CGPoint(x: 9, y: 0),
							radius: 7,
							startAngle: .degrees(20),
							endAngle: .degrees(160),
							clockwise: false
						)
					}
					.stroke(glyphColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.frame(width: 18, height: 8)
				}
			} else {
				Text(symbol)
					.font(.system(size: symbol.count > 1 ? 14 : (size >= 46 ? 20 : 17), weight: .semibold))
					.foregroundColor(glyphColor)
			}
		}
		.accessibilityHidden(true)
	}
}

struct SettingsShortcutOverflowMenuButton<MenuContent: View>: View {
	let isDark: Bool
	let menuContent: MenuContent

	@State private var hovered = false

	init(isDark: Bool, @ViewBuilder content: () -> MenuContent) {
		self.isDark = isDark
		self.menuContent = content()
	}

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: hovered))
				.overlay(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
				)
				.allowsHitTesting(false)

			Image(systemName: "ellipsis")
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark).opacity(0.90))
				.allowsHitTesting(false)

			Menu {
				menuContent
			} label: {
				Color.clear
					.frame(width: 26, height: 26)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.menuStyle(.borderlessButton)
			.menuIndicator(.hidden)
		}
		.frame(width: 26, height: 26)
		.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		.onHover { hovered = $0 }
		.help("More Shortcut Actions")
	}
}

struct ShortcutRowView: View {
	let descriptor: ShortcutCommandDescriptor
	let binding: ShortcutBinding
	let isSelected: Bool
	let isRecording: Bool
	let isDark: Bool
	let onSelect: () -> Void
	let onBeginRecord: () -> Void

	var body: some View {
		HStack(spacing: 10) {
			Text(descriptor.title)
				.font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				.lineLimit(1)

			Spacer(minLength: 8)

			Button {
				if descriptor.isCustomizable {
					onBeginRecord()
				} else {
					onSelect()
				}
			} label: {
				let pillFill: Color = {
					if isDark {
						if isRecording {
							return Color.accentColor.opacity(0.18)
						}
						return Color.white.opacity(descriptor.isCustomizable ? 0.14 : 0.08)
					}
					return Color.white.opacity(descriptor.isCustomizable ? 0.96 : 0.78)
				}()
				let pillForeground: Color = {
					if isRecording {
						return Color.accentColor
					}
					if isDark {
						return Color.white.opacity(descriptor.isCustomizable ? 0.92 : 0.62)
					}
					return Color(white: 0.14)
				}()
				let pillBorder: Color = {
					if isRecording {
						return Color.accentColor
					}
					if isDark {
						return Color.white.opacity(descriptor.isCustomizable ? 0.20 : 0.10)
					}
					return Color.black.opacity(0.14)
				}()
				Text(isRecording ? "Type keys…" : binding.displayString)
					.font(.system(size: 11.5, weight: .semibold, design: .rounded))
					.foregroundColor(pillForeground)
					.frame(minWidth: 74, minHeight: 24)
					.padding(.horizontal, 8)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(pillFill)
					)
					.overlay(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.strokeBorder(
								pillBorder,
								lineWidth: isRecording ? 1.5 : 0.75
							)
					)
			}
			.buttonStyle(.plain)
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
		.background(isSelected ? Color.accentColor.opacity(isDark ? 0.20 : 0.11) : Color.clear)
		.contentShape(Rectangle())
		.onTapGesture {
			onSelect()
		}
	}
}

struct ShortcutKeyCaptureView: NSViewRepresentable {
	let recordingID: String
	let onCapture: (ShortcutBinding) -> Void
	let onClear: () -> Void
	let onCancel: () -> Void

	func makeNSView(context: Context) -> ShortcutKeyCaptureNSView {
		let view = ShortcutKeyCaptureNSView()
		view.recordingID = recordingID
		view.onCapture = onCapture
		view.onClear = onClear
		view.onCancel = onCancel
		view.requestFocus()
		return view
	}

	func updateNSView(_ nsView: ShortcutKeyCaptureNSView, context: Context) {
		let needsRefocus = nsView.recordingID != recordingID
		nsView.recordingID = recordingID
		nsView.onCapture = onCapture
		nsView.onClear = onClear
		nsView.onCancel = onCancel
		if needsRefocus {
			nsView.requestFocus()
		}
	}
}

final class ShortcutKeyCaptureNSView: NSView {
	var recordingID: String = ""
	var onCapture: ((ShortcutBinding) -> Void)?
	var onClear: (() -> Void)?
	var onCancel: (() -> Void)?

	override var acceptsFirstResponder: Bool { true }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			requestFocus()
		}
	}

	func requestFocus() {
		DispatchQueue.main.async { [weak self] in
			guard let self, let window = self.window else { return }
			if window.firstResponder !== self {
				window.makeFirstResponder(self)
			}
		}
	}

	override func cancelOperation(_ sender: Any?) {
		onCancel?()
	}

	override func keyDown(with event: NSEvent) {
		let modifiers = event.modifierFlags.intersection(ShortcutBinding.trackedModifierMask)
		if event.keyCode == 53 && modifiers.isEmpty {
			onCancel?()
			return
		}
		if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
			onClear?()
			return
		}
		if let binding = ShortcutBinding(event: event) {
			onCapture?(binding)
		}
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		guard window?.firstResponder === self else { return false }
		let modifiers = event.modifierFlags.intersection(ShortcutBinding.trackedModifierMask)
		if event.keyCode == 53 && modifiers.isEmpty {
			onCancel?()
			return true
		}
		if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
			onClear?()
			return true
		}
		if let binding = ShortcutBinding(event: event) {
			onCapture?(binding)
			return true
		}
		return false
	}
}
