import SwiftUI

struct SettingsCard<Content: View>: View {
	let isDark: Bool
	let content: Content

	init(isDark: Bool, @ViewBuilder content: () -> Content) {
		self.isDark = isDark
		self.content = content()
	}

	var body: some View {
		VStack(spacing: 0) {
			content
		}
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(SettingsSurfacePalette.cardBackground(isDark: isDark))
		)
		.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(SettingsSurfacePalette.cardBorder(isDark: isDark), lineWidth: 0.75)
		)
	}
}

struct SettingsRowDivider: View {
	let isDark: Bool
	var inset: CGFloat = 0

	var body: some View {
		Rectangle()
			.fill(SettingsSurfacePalette.rowDivider(isDark: isDark))
			.frame(height: 0.75)
			.padding(.horizontal, inset)
	}
}

struct SettingsToggleRow: View {
	let title: String
	var infoTooltip: String?
	@Binding var isOn: Bool
	let isDark: Bool

	var body: some View {
		HStack(spacing: 8) {
			Text(title)
				.font(.system(size: 13))
				.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
			if let infoTooltip {
				Image(systemName: "info.circle")
					.font(.system(size: 11.5))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
					.help(infoTooltip)
			}
			Spacer(minLength: 12)
			Toggle("", isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}
}

struct SettingsIconToggleRow: View {
	let title: String
	var subtitle: String?
	let symbolName: String
	let badgeColor: Color
	@Binding var isOn: Bool
	let isDark: Bool

	var body: some View {
		HStack(spacing: 11) {
			SettingsColorIconBadge(symbolName: symbolName, color: badgeColor)

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.system(size: 13))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
				if let subtitle {
					Text(subtitle)
						.font(.system(size: 11))
						.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			Spacer(minLength: 12)

			Toggle("", isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}
}

struct SettingsLinkRow: View {
	let destination: ChromiumSettingsDestination
	let isDark: Bool
	var disabled: Bool = false
	let action: () -> Void

	@State private var hovered = false

	init(
		destination: ChromiumSettingsDestination,
		isDark: Bool,
		disabled: Bool = false,
		action: @escaping () -> Void
	) {
		self.destination = destination
		self.isDark = isDark
		self.disabled = disabled
		self.action = action
	}

	var body: some View {
		let rgb = destination.badgeColor
		Button(action: action) {
			HStack(spacing: 11) {
				SettingsColorIconBadge(
					symbolName: destination.symbolName,
					color: Color(red: rgb.r, green: rgb.g, blue: rgb.b)
				)
				.opacity(disabled ? 0.45 : 1.0)
				Text(destination.title)
					.font(.system(size: 13))
					.foregroundColor(
						SettingsSurfacePalette.primaryText(isDark: isDark)
							.opacity(disabled ? 0.42 : 1.0)
					)
				Spacer()
				Image(systemName: "chevron.right")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(
						SettingsSurfacePalette.secondaryText(isDark: isDark)
							.opacity(disabled ? 0.30 : 0.65)
					)
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 9)
			.background(
				(hovered && !disabled)
					? (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.055))
					: Color.clear
			)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.onHover { hovered = $0 }
	}
}

struct SettingsColorIconBadge: View {
	let symbolName: String
	let color: Color

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(color)
				.frame(width: 22, height: 22)
			Image(systemName: symbolName)
				.font(.system(size: 11, weight: .semibold))
				.foregroundColor(.white)
		}
		.accessibilityHidden(true)
	}
}

struct SettingsActionPillButton: View {
	let title: String
	let isDark: Bool
	var disabled: Bool = false
	var prominent: Bool = false
	let action: () -> Void

	@State private var hovered = false

	init(
		title: String,
		isDark: Bool,
		disabled: Bool = false,
		prominent: Bool = false,
		action: @escaping () -> Void
	) {
		self.title = title
		self.isDark = isDark
		self.disabled = disabled
		self.prominent = prominent
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(
					prominent
						? Color.white.opacity(disabled ? 0.55 : 1.0)
						: SettingsSurfacePalette.primaryText(isDark: isDark)
							.opacity(disabled ? 0.42 : 0.94)
				)
				.padding(.horizontal, 11)
				.frame(height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(
							prominent
								? Color.accentColor.opacity(disabled ? 0.45 : (hovered ? 0.88 : 1.0))
								: SettingsSurfacePalette.secondaryButtonFill(isDark: isDark, hovered: hovered && !disabled)
						)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.strokeBorder(
							prominent ? Color.clear : SettingsSurfacePalette.cardBorder(isDark: isDark),
							lineWidth: 0.5
						)
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.onHover { hovered = $0 }
	}
}
