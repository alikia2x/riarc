import AppKit
import SwiftUI

enum SidebarAppearance {
	static let rowHeight: CGFloat = 36
	static let rowSpacing: CGFloat = 5
	static let rowRadius: CGFloat = 12
	static let favoriteTileHeight: CGFloat = 44
	static let favoriteTileRadius: CGFloat = 10
	static let folderIndentWidth: CGFloat = 14

	static let spaceIconPresets: [String] = [
		"sparkles", "briefcase", "flame", "leaf",
		"globe", "terminal", "book", "star",
		"bolt", "music.note", "gamecontroller", "graduationcap"
	]

	static let folderIconPresets: [String] = [
		"folder", "tray", "star", "sparkles",
		"terminal", "hammer", "book", "briefcase",
		"flame", "globe", "lock", "music.note"
	]

	static let folderColorHexPresets: [String?] = [
		nil, "#EF4444", "#F59E0B", "#10B981",
		"#3B82F6", "#8B5CF6", "#EC4899"
	]

	static let spaceThemePresets: [(name: String, theme: SpaceTheme)] = [
		("Default", .default),
		("Ocean", .ocean),
		("Sunset", .sunset),
		("Forest", .forest),
		("Slate", .slate)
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
		let resolved = BrowserAppearance.resolveTheme(theme)
		if let prefersDark = resolved.prefersDarkForeground {
			return BrowserColors(isDark: prefersDark)
		}
		return BrowserColors(isDark: systemColorScheme == .dark)
	}

	static func favoriteActiveFill(for theme: SpaceTheme, colors: BrowserColors) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return colors.isDark ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 1.0, alpha: 0.72)
		}
		let base: CGFloat = colors.isDark ? 0.25 : 0.92
		let weight: CGFloat = colors.isDark ? 0.45 : 0.35
		let r = min(1, max(0, CGFloat(primary.red) * weight + base * (1 - weight)))
		let g = min(1, max(0, CGFloat(primary.green) * weight + base * (1 - weight)))
		let b = min(1, max(0, CGFloat(primary.blue) * weight + base * (1 - weight)))
		return NSColor(srgbRed: r, green: g, blue: b, alpha: colors.isDark ? 0.78 : 0.82)
	}
}
