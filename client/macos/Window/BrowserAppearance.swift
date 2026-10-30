import AppKit

struct BrowserColors {
	let isDark: Bool

	var text: NSColor { gray(dark: 0.86, light: 0.14) }
	var secondaryText: NSColor { gray(dark: 0.65, light: 0.40) }
	var mutedText: NSColor { gray(dark: 0.50, light: 0.46) }
	var placeholder: NSColor { gray(dark: 0.55, light: 0.46) }
	var toolbarIcon: NSColor { gray(dark: 0.72, light: 0.38) }
	var tabIcon: NSColor { gray(dark: 0.55, light: 0.43) }
	var closeIcon: NSColor { gray(dark: 0.68, light: 0.42) }
	var insertionIndicator: NSColor { gray(dark: 0.82, light: 0.30) }
	var windowTint: NSColor { gray(dark: 0.12, light: 0.91, alpha: 0.72) }
	var stage: NSColor { gray(dark: 0.08, light: 1) }
	var commandGlassTint: NSColor { gray(dark: 0.08, light: 0.99, alpha: 0.38) }
	var commandSelection: NSColor { gray(dark: 0.17, light: 0.86, alpha: 0.72) }
	var commandBorder: NSColor { gray(dark: 0.32, light: 0.73, alpha: 0.9) }
	var commandText: NSColor { gray(dark: 0.94, light: 0.10) }
	var hover: NSColor { overlay(dark: 0.09, light: 0.045) }
	var selected: NSColor { overlay(dark: 0.18, light: 0.09) }
	var selectedHover: NSColor { overlay(dark: 0.21, light: 0.12) }
	var location: NSColor { overlay(dark: 0.04, light: 0.04) }
	var locationHover: NSColor { overlay(dark: 0.07, light: 0.07) }
	var closeHover: NSColor { overlay(dark: 0.10, light: 0.07) }
	var border: NSColor { overlay(dark: 0.18, light: 0.12) }
	var floatingShadowOpacity: Float { isDark ? 0.42 : 0.18 }
	var commandShadowOpacity: Float { isDark ? 0.55 : 0.20 }

	private func gray(dark: CGFloat, light: CGFloat, alpha: CGFloat = 1) -> NSColor {
		NSColor(white: isDark ? dark : light, alpha: alpha)
	}

	private func overlay(dark: CGFloat, light: CGFloat) -> NSColor {
		NSColor(white: isDark ? 1 : 0, alpha: isDark ? dark : light)
	}
}

enum BrowserAppearance {
	static func colors(for appearance: NSAppearance) -> BrowserColors {
		BrowserColors(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
	}
}
