import AppKit
import SwiftUI

enum SidebarAppearance {
	static let outerHorizontalPadding: CGFloat = 8
	static let rowHeight: CGFloat = 36
	static let rowSpacing: CGFloat = 5
	static let rowRadius: CGFloat = 10
	static let tabRowLeadingInset: CGFloat = 10
	static let tabTitleFontSize: CGFloat = 13
	static let splitTabTitleFontSize: CGFloat = 12.5
	static let dividerActionFontSize: CGFloat = 11
	static let dividerRowHeight: CGFloat = 20
	static let hoverRevealDuration: TimeInterval = 0.16
	static let hoverTransitionDuration: TimeInterval = 0.12
	static let favoriteTileHeight: CGFloat = 48
	static let favoriteIconSize: CGFloat = 16
	static let favoriteTileRadius: CGFloat = 12
	static let favoriteGridSpacing: CGFloat = 8
	static let folderIndentWidth: CGFloat = 14

	static func hoverRevealAnimation() -> Animation {
		.easeInOut(duration: hoverRevealDuration)
	}

	static func hoverTransitionAnimation() -> Animation {
		.easeOut(duration: hoverTransitionDuration)
	}

	static func hoverRevealOpacity(isVisible: Bool) -> Double {
		isVisible ? 1.0 : 0.0
	}

	static let folderColorHexPresets: [String?] = [
		nil, "#EF4444", "#F59E0B", "#10B981",
		"#3B82F6", "#8B5CF6", "#EC4899"
	]

	static func color(fromHex hex: String?) -> NSColor? {
		guard let hex else { return nil }
		let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
			.replacingOccurrences(of: "#", with: "")
		guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
		let r = CGFloat((value >> 16) & 0xFF) / 255.0
		let g = CGFloat((value >> 8) & 0xFF) / 255.0
		let b = CGFloat(value & 0xFF) / 255.0
		return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
	}

	static func swatchColor(for theme: SpaceTheme) -> Color {
		guard let first = theme.colors.first else {
			return Color(nsColor: .controlAccentColor).opacity(0.35)
		}
		return Color(red: first.red, green: first.green, blue: first.blue)
	}

	static func adaptiveColors(for theme: SpaceTheme, systemColorScheme: ColorScheme) -> BrowserColors {
		let appearance = NSAppearance(named: systemColorScheme == .dark ? .darkAqua : .aqua)
		let usesLightInk = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: appearance)
		return BrowserColors(isDark: usesLightInk)
	}

	static func focusRingColor(for theme: SpaceTheme) -> Color {
		guard theme.style != .default, let first = theme.colors.first else {
			return Color.accentColor
		}
		return Color(red: first.red, green: first.green, blue: first.blue)
	}

	static func splitDropContainerFillNSColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.09)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.055)
	}

	static func splitDropContainerFill(colors: BrowserColors) -> Color {
		Color(nsColor: splitDropContainerFillNSColor(isDark: colors.isDark))
	}

	static func splitDropContainerBorderNSColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.12)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.09)
	}

	static func splitDropContainerBorder(colors: BrowserColors) -> Color {
		Color(nsColor: splitDropContainerBorderNSColor(isDark: colors.isDark))
	}

	static func splitDropSlotFillNSColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
			: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.74)
	}

	static func splitDropSlotFill(colors: BrowserColors) -> Color {
		Color(nsColor: splitDropSlotFillNSColor(isDark: colors.isDark))
	}

	static func splitDropSlotBorderNSColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.08)
	}

	static func splitDropSlotBorder(colors: BrowserColors) -> Color {
		Color(nsColor: splitDropSlotBorderNSColor(isDark: colors.isDark))
	}
}

private struct ArcHoverTransitionModifier<Value: Equatable>: ViewModifier {
	let value: Value
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content.animation(
			reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(),
			value: value
		)
	}
}

extension View {
	/// Applies Arc's crisp 0.12s ease-out pointer hover transition while strictly respecting Reduce Motion.
	func arcHoverTransition<V: Equatable>(value: V) -> some View {
		modifier(ArcHoverTransitionModifier(value: value))
	}

	/// Locks inline sidebar controls (such as plain TextFields) to the resolved
	/// Axis 2 surface polarity so placeholders, carets, and selection highlights
	/// remain legible when Axis 1 chrome appearance overrides the sidebar host.
	func sidebarSurfaceColorScheme(isDark: Bool) -> some View {
		environment(\.colorScheme, isDark ? .dark : .light)
	}

	@ViewBuilder
	func sidebarSurfaceColorScheme(isDark: Bool, when condition: Bool) -> some View {
		if condition {
			environment(\.colorScheme, isDark ? .dark : .light)
		} else {
			self
		}
	}
}
