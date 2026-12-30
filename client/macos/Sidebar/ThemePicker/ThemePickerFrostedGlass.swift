import AppKit
import SwiftUI

// MARK: - Translucent Frosted Glass Backdrop

final class ThemePickerFrostedGlassView: NSVisualEffectView {
	var isDarkAppearance: Bool = false {
		didSet { syncAppearance() }
	}
	var cornerRadius: CGFloat = SidebarThemePickerPopover.panelCornerRadius {
		didSet {
			if abs(oldValue - cornerRadius) > 0.01 {
				maskImage = Self.makeMaskImage(cornerRadius: cornerRadius)
			}
		}
	}

	static func makeMaskImage(cornerRadius: CGFloat) -> NSImage {
		let side = cornerRadius * 2 + 4
		let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
			return true
		}
		let cap = cornerRadius + 1
		image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
		image.resizingMode = .stretch
		return image
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		material = .hudWindow
		blendingMode = .behindWindow
		state = .active
		maskImage = Self.makeMaskImage(cornerRadius: cornerRadius)
		syncAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		syncAppearance()
	}

	func syncAppearance() {
		let target = NSAppearance(named: isDarkAppearance ? .darkAqua : .aqua)
		if appearance?.name != target?.name {
			appearance = target
		}
		if let panel = window as? FloatingThemePickerPanel {
			if panel.appearance?.name != target?.name {
				panel.appearance = target
			}
			panel.updateShadowAppearance(isDark: isDarkAppearance)
		} else if let panel = window as? AnchoredPanel {
			if panel.appearance?.name != target?.name {
				panel.appearance = target
			}
			(panel.contentView as? AnchoredPanelStageView)?.updateShadowAppearance(isDark: isDarkAppearance)
		}
	}
}

struct ThemePickerFrostedGlassBackground: NSViewRepresentable {
	let isDark: Bool
	let cornerRadius: CGFloat

	func makeNSView(context: Context) -> ThemePickerFrostedGlassView {
		let view = ThemePickerFrostedGlassView(frame: .zero)
		view.cornerRadius = cornerRadius
		view.isDarkAppearance = isDark
		return view
	}

	func updateNSView(_ nsView: ThemePickerFrostedGlassView, context: Context) {
		nsView.cornerRadius = cornerRadius
		nsView.isDarkAppearance = isDark
		nsView.syncAppearance()
	}
}
