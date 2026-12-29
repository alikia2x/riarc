import AppKit
import SwiftUI

struct AirTrafficControlRuleRow: View {
	let rule: AirTrafficControlRule
	let index: Int
	let totalCount: Int
	@ObservedObject var viewModel: SettingsViewModel
	let isDark: Bool
	let onToggle: (Bool) -> Void
	let onMoveUp: () -> Void
	let onMoveDown: () -> Void
	let onEdit: () -> Void
	let onDelete: () -> Void

	@State private var hovered = false

	init(
		rule: AirTrafficControlRule,
		index: Int,
		totalCount: Int,
		viewModel: SettingsViewModel,
		isDark: Bool,
		onToggle: @escaping (Bool) -> Void,
		onMoveUp: @escaping () -> Void,
		onMoveDown: @escaping () -> Void,
		onEdit: @escaping () -> Void,
		onDelete: @escaping () -> Void
	) {
		self.rule = rule
		self.index = index
		self.totalCount = totalCount
		self.viewModel = viewModel
		self.isDark = isDark
		self.onToggle = onToggle
		self.onMoveUp = onMoveUp
		self.onMoveDown = onMoveDown
		self.onEdit = onEdit
		self.onDelete = onDelete
	}

	var body: some View {
		HStack(spacing: 10) {
			Toggle(
				"",
				isOn: Binding(
					get: { rule.isEnabled },
					set: { onToggle($0) }
				)
			)
			.labelsHidden()
			.toggleStyle(.switch)
			.controlSize(.small)

			Text(rule.pattern)
				.font(.system(size: 12.5, weight: .medium, design: .monospaced))
				.foregroundColor(
					SettingsSurfacePalette.primaryText(isDark: isDark)
						.opacity(rule.isEnabled ? 1.0 : 0.45)
				)
				.lineLimit(1)
				.truncationMode(.middle)

			Image(systemName: "arrow.right")
				.font(.system(size: 10, weight: .semibold))
				.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.65))

			destinationBadge
				.opacity(rule.isEnabled ? 1.0 : 0.5)

			Spacer(minLength: 8)

			HStack(spacing: 3) {
				if totalCount > 1 {
					ruleIconButton(
						symbol: "chevron.up",
						disabled: index == 0,
						help: "Move route up",
						action: onMoveUp
					)
					ruleIconButton(
						symbol: "chevron.down",
						disabled: index == totalCount - 1,
						help: "Move route down",
						action: onMoveDown
					)
				}
				ruleIconButton(
					symbol: "pencil",
					disabled: false,
					help: "Edit route",
					action: onEdit
				)
				ruleIconButton(
					symbol: "trash",
					disabled: false,
					help: "Delete route",
					isDestructive: true,
					action: onDelete
				)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 9)
		.background(hovered ? Color.white.opacity(isDark ? 0.035 : 0.35) : Color.clear)
		.onHover { hovered = $0 }
	}

	@ViewBuilder
	private var destinationBadge: some View {
		switch rule.destination {
		case .space(let spaceID):
			if let space = viewModel.space(for: spaceID) {
				let badgeNSColor = LittleArcTopBarView.accentNSColor(for: space.theme)
				let dotNSColor = isDark ? (badgeNSColor.blended(withFraction: 0.30, of: .white) ?? badgeNSColor) : badgeNSColor
				HStack(spacing: 6) {
					Circle()
						.fill(Color(nsColor: dotNSColor))
						.frame(width: 8, height: 8)
					Text(viewModel.displayTitle(for: rule.destination))
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
						.lineLimit(1)
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 3)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color(nsColor: badgeNSColor).opacity(isDark ? 0.22 : 0.13))
				)
			} else {
				HStack(spacing: 5) {
					Image(systemName: "exclamationmark.triangle.fill")
						.font(.system(size: 10))
						.foregroundColor(.orange)
					Text("Deleted Space")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.orange)
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 3)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color.orange.opacity(isDark ? 0.18 : 0.12))
				)
			}

		case .littleArc:
			HStack(spacing: 5) {
				Image(systemName: "macwindow")
					.font(.system(size: 10.5, weight: .medium))
					.foregroundColor(SettingsSurfacePalette.secondaryText(isDark: isDark))
				Text(viewModel.displayTitle(for: rule.destination))
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(SettingsSurfacePalette.primaryText(isDark: isDark))
					.lineLimit(1)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.055))
			)
		}
	}

	private func ruleIconButton(
		symbol: String,
		disabled: Bool,
		help: String,
		isDestructive: Bool = false,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(
					disabled
						? SettingsSurfacePalette.secondaryText(isDark: isDark).opacity(0.28)
						: (isDestructive
							? Color.red.opacity(isDark ? 0.85 : 0.78)
							: SettingsSurfacePalette.secondaryText(isDark: isDark))
				)
				.frame(width: 24, height: 24)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.help(help)
	}
}
