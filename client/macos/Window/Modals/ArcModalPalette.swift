import AppKit
import SwiftUI

enum ArcModalID: Equatable {
	case createProfile
	case editPinnedURL(UUID)
	case deleteSpace(UUID)
	case deleteFolder(UUID)
	case clearArchives
	case clearHistory
	case deleteProfile(UUID)
	case quitConfirmation
	case extensionPrompt(UInt64)
	case importWizard
	case httpAuth(UInt64)
	case jsDialog(UInt64)
	case beforeUnload(UInt64)
}

enum ArcModalKeycap: Equatable {
	case escape
	case returnKey
}

enum ArcModalButtonRole: Equatable {
	case secondary
	case primary
	case destructive
}

enum ArcModalPalette {
	static let cardHorizontalPadding: CGFloat = 28
	static let cardVerticalPadding: CGFloat = 28
	static let cardCornerRadius: CGFloat = 16
	static let defaultCardWidth: CGFloat = 440
	static let presentDuration: TimeInterval = 0.25
	static let presentCardFadeDuration: TimeInterval = 0.14
	static let dismissDuration: TimeInterval = 0.25
	static let enterCardScale: CGFloat = 1.0
	static let exitCardScale: CGFloat = 1.0
	static let enterCardOffsetY: CGFloat = -32
	static let exitCardOffsetY: CGFloat = -32
	static let hiddenCardScale: CGFloat = enterCardScale
	static let hiddenCardOffsetY: CGFloat = enterCardOffsetY

	static func backdropFill(isDark: Bool) -> Color {
		Color.black.opacity(isDark ? 0.42 : 0.24)
	}

	static func backdropNSColor(isDark: Bool) -> NSColor {
		NSColor.black.withAlphaComponent(isDark ? 0.42 : 0.24)
	}

	static func cardFill(isDark: Bool) -> Color {
		isDark
			? Color(red: 0.082, green: 0.110, blue: 0.184)
			: Color(red: 0.976, green: 0.982, blue: 0.992)
	}

	static func cardBorder(isDark: Bool) -> Color {
		isDark
			? Color(red: 0.210, green: 0.225, blue: 0.295)
			: Color.black.opacity(0.08)
	}

	static func primaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.95) : Color(red: 0.04, green: 0.05, blue: 0.07)
	}

	static func secondaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.70) : Color(red: 0.243, green: 0.247, blue: 0.294)
	}

	static func mutedText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.50) : Color(white: 0.46)
	}

	static func inputBoxFill(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.04)
			: Color.white
	}

	static func inputBoxBorder(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.14)
			: Color.black.opacity(0.14)
	}

	static func secondaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return hovered
				? Color(red: 0.235, green: 0.235, blue: 0.435)
				: Color(red: 0.188, green: 0.188, blue: 0.361)
		}
		return hovered ? Color(red: 0.960, green: 0.965, blue: 0.975) : Color.white
	}

	static func secondaryButtonBorder(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return hovered
				? Color(red: 0.490, green: 0.490, blue: 0.740)
				: Color(red: 0.396, green: 0.392, blue: 0.612)
		}
		return Color.black.opacity(hovered ? 0.22 : 0.14)
	}

	static func primaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return hovered
				? Color(red: 0.245, green: 0.275, blue: 1.0)
				: Color(red: 0.200, green: 0.224, blue: 0.945)
		}
		return Color(red: 0.24, green: 0.30, blue: 0.96).opacity(hovered ? 1.0 : 0.96)
	}

	static func primaryButtonBorder(isDark: Bool, enabled: Bool) -> Color {
		if isDark {
			return enabled
				? Color(red: 0.353, green: 0.365, blue: 1.0)
				: Color.white.opacity(0.08)
		}
		return Color.black.opacity(enabled ? 0.10 : 0.05)
	}

	static func destructiveButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return hovered
				? Color(red: 0.97, green: 0.27, blue: 0.15)
				: Color(red: 0.92, green: 0.22, blue: 0.11)
		}
		return hovered
			? Color(red: 0.87, green: 0.18, blue: 0.06)
			: Color(red: 0.957, green: 0.216, blue: 0.071)
	}

	static func destructiveButtonBorder(isDark: Bool, enabled: Bool) -> Color {
		if isDark {
			return Color.white.opacity(enabled ? 0.18 : 0.08)
		}
		return Color(red: 0.78, green: 0.13, blue: 0.03).opacity(enabled ? 0.28 : 0.10)
	}
}
