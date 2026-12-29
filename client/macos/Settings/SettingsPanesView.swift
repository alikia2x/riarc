import SwiftUI

struct SettingsRootView: View {
	@ObservedObject var viewModel: SettingsViewModel
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		ZStack {
			SettingsSurfacePalette.windowBackground(isDark: colorScheme == .dark)
				.ignoresSafeArea()

			switch viewModel.selectedTab {
			case .general:
				GeneralSettingsPane(viewModel: viewModel)
			case .profiles:
				ProfilesSettingsPane(viewModel: viewModel)
			case .links:
				LinksSettingsPane(viewModel: viewModel)
			case .shortcuts:
				ShortcutsSettingsPane(viewModel: viewModel)
			case .advanced:
				AdvancedSettingsPane(viewModel: viewModel)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

enum SettingsSurfacePalette {
	static func windowBackground(isDark: Bool) -> Color {
		isDark
			? Color(red: 0.145, green: 0.141, blue: 0.141)
			: Color(red: 0.945, green: 0.945, blue: 0.952)
	}

	static func cardBackground(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.055)
			: Color.white.opacity(0.86)
	}

	static func cardBorder(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.09)
			: Color.black.opacity(0.08)
	}

	static func rowDivider(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.075)
			: Color.black.opacity(0.07)
	}

	static func secondaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color.white.opacity(hovered ? 0.16 : 0.11)
		}
		return Color.black.opacity(hovered ? 0.10 : 0.06)
	}

	static func primaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.93) : Color(white: 0.11)
	}

	static func secondaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.58) : Color(white: 0.40)
	}
}
