import AppKit
import SwiftUI

private enum SitePermissionChoice: Int, Hashable {
	case ask = 0
	case allow = 1
	case deny = 2

	var statusLabel: String {
		switch self {
		case .ask: return "Ask"
		case .allow: return "Allowed"
		case .deny: return "Blocked"
		}
	}

	var nextCycleChoice: SitePermissionChoice {
		switch self {
		case .ask: return .allow
		case .allow: return .deny
		case .deny: return .ask
		}
	}
}

struct SidebarSiteControlsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme

	private var scheme: String {
		URL(string: model.snapshot.locationURL)?.scheme?.lowercased() ?? ""
	}

	private var connectionBadge: (label: String, symbol: String, isWarning: Bool) {
		switch scheme {
		case "https":
			return ("Secure", "lock.fill", false)
		case "http":
			return ("Not Secure", "exclamationmark.triangle.fill", true)
		default:
			return ("Local", "doc.text", false)
		}
	}

	private var zoomPercentageText: String {
		"\(Int((model.snapshot.zoomFactor * 100).rounded()))%"
	}

	private var hasLiveTab: Bool {
		model.snapshot.hasActiveLiveTab
	}

	private static let permissionDefinitions: [(type: Int32, label: String, symbol: String)] = [
		(Int32(RI_PERMISSION_GEOLOCATION.rawValue), "Location", "location.fill"),
		(Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue), "Camera", "video.fill"),
		(Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue), "Microphone", "mic.fill"),
		(Int32(RI_PERMISSION_NOTIFICATIONS.rawValue), "Notifications", "bell.fill")
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 8) {
				actionTile(
					symbol: "link",
					label: "Copy Link",
					enabled: !model.snapshot.locationURL.isEmpty
				) {
					model.copyCleanURL()
				}

				actionTile(
					symbol: "wrench.and.screwdriver",
					label: "Developer Tools",
					enabled: hasLiveTab
				) {
					model.toggleDevTools()
					isPresented = false
				}

				actionTile(
					symbol: "trash",
					label: "Clear Site Data",
					enabled: model.snapshot.activeSiteOrigin != nil
				) {
					if let origin = model.snapshot.activeSiteOrigin {
						model.clearSiteData(origin: origin)
					}
				}
			}

			HStack(spacing: 8) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 28, height: 28)
					.background(Circle().fill(Color.primary.opacity(0.08)))

				Text("Zoom")
					.font(.system(size: 12.5, weight: .semibold))

				Spacer(minLength: 4)

				HStack(spacing: 0) {
					Button {
						model.zoomOut()
					} label: {
						Image(systemName: "minus")
							.font(.system(size: 11, weight: .medium))
							.frame(width: 28, height: 26)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.disabled(!hasLiveTab)
					.help("Zoom Out")
					.accessibilityLabel(Text("Zoom Out"))

					Divider()
						.frame(height: 14)

					Button {
						model.resetZoom()
					} label: {
						Text(zoomPercentageText)
							.font(.system(size: 11.5, weight: .medium))
							.monospacedDigit()
							.frame(minWidth: 46)
							.frame(height: 26)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.disabled(!hasLiveTab)
					.help("Reset Zoom to 100%")
					.accessibilityLabel(Text("Reset Zoom, \(zoomPercentageText)"))

					Divider()
						.frame(height: 14)

					Button {
						model.zoomIn()
					} label: {
						Image(systemName: "plus")
							.font(.system(size: 11, weight: .medium))
							.frame(width: 28, height: 26)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.disabled(!hasLiveTab)
					.help("Zoom In")
					.accessibilityLabel(Text("Zoom In"))
				}
				.background(
					RoundedRectangle(cornerRadius: 8)
						.fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8)
						.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
				)
			}

			VStack(alignment: .leading, spacing: 8) {
				Text("Settings")
					.font(.system(size: 12, weight: .semibold))
					.foregroundColor(.secondary)

				ForEach(Self.permissionDefinitions, id: \.type) { perm in
					let choice = currentChoice(for: perm.type)
					SiteControlPermissionRow(
						label: perm.label,
						symbol: perm.symbol,
						choice: choice,
						enabled: model.snapshot.activeSiteOrigin != nil,
						colorScheme: colorScheme
					) {
						applyChoice(choice.nextCycleChoice, for: perm.type)
					}
				}
			}

			Divider()
				.opacity(0.75)

			HStack(spacing: 8) {
				HStack(spacing: 6) {
					Image(systemName: connectionBadge.symbol)
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(connectionBadge.isWarning ? .orange : .primary)
					Text(connectionBadge.label)
						.font(.system(size: 12, weight: .medium))
				}
				.padding(.horizontal, 10)
				.frame(height: 28)
				.background(
					RoundedRectangle(cornerRadius: 8)
						.fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
				)

				Spacer(minLength: 4)

				Menu {
					Button("Clear Site Data…") {
						if let origin = model.snapshot.activeSiteOrigin {
							model.clearSiteData(origin: origin)
						}
					}
					.disabled(model.snapshot.activeSiteOrigin == nil)

					Button("Print…") {
						model.print()
						isPresented = false
					}
					.disabled(!hasLiveTab)

					Divider()

					Button("Toggle Developer Tools") {
						model.toggleDevTools()
						isPresented = false
					}
					.disabled(!hasLiveTab)
				} label: {
					Image(systemName: "ellipsis")
						.font(.system(size: 12, weight: .semibold))
						.foregroundColor(.primary)
						.frame(width: 28, height: 28)
						.background(
							Circle()
								.fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
						)
						.contentShape(Circle())
				}
				.menuStyle(.borderlessButton)
				.menuIndicator(.hidden)
				.fixedSize()
				.focusable(false)
				.help("More Site Actions")
				.accessibilityLabel(Text("More Site Actions"))
			}
			.padding(.top, 2)
		}
		.padding(14)
		.frame(width: 296)
		.onAppear {
			model.refreshSiteControls()
		}
	}

	private func actionTile(
		symbol: String,
		label: String,
		enabled: Bool,
		action: @escaping () -> Void
	) -> some View {
		SiteControlActionTile(symbol: symbol, label: label, enabled: enabled, colorScheme: colorScheme, action: action)
	}

	private func currentChoice(for permissionType: Int32) -> SitePermissionChoice {
		guard let record = model.snapshot.activeSitePermissions.first(where: { $0.permissionType == permissionType }) else {
			return .ask
		}
		switch record.decision {
		case Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue):
			return .allow
		case Int32(RI_PERMISSION_DENY.rawValue):
			return .deny
		default:
			return .ask
		}
	}

	private func applyChoice(_ choice: SitePermissionChoice, for permissionType: Int32) {
		guard let origin = model.snapshot.activeSiteOrigin else { return }
		switch choice {
		case .ask:
			model.resetSitePermission(origin: origin, permissionType: permissionType)
		case .allow:
			model.setSitePermission(
				origin: origin,
				permissionType: permissionType,
				decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
			)
		case .deny:
			model.setSitePermission(
				origin: origin,
				permissionType: permissionType,
				decision: Int32(RI_PERMISSION_DENY.rawValue)
			)
		}
	}
}

private struct SiteControlActionTile: View {
	let symbol: String
	let label: String
	let enabled: Bool
	let colorScheme: ColorScheme
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 14, weight: .medium))
				.foregroundColor(enabled ? .primary : .secondary.opacity(0.45))
				.frame(maxWidth: .infinity)
				.frame(height: 38)
				.background(
					RoundedRectangle(cornerRadius: 8)
						.fill(tileFill)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8)
						.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: 0.5)
				)
				.shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.06), radius: 2, x: 0, y: 1)
				.contentShape(RoundedRectangle(cornerRadius: 8))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.onHover { hovered = $0 }
		.help(label)
		.accessibilityLabel(Text(label))
	}

	private var tileFill: Color {
		if colorScheme == .dark {
			return Color.white.opacity(hovered && enabled ? 0.14 : 0.09)
		}
		return Color.white.opacity(hovered && enabled ? 1.0 : 0.92)
	}
}

private struct SiteControlPermissionRow: View {
	let label: String
	let symbol: String
	let choice: SitePermissionChoice
	let enabled: Bool
	let colorScheme: ColorScheme
	let action: () -> Void
	@State private var hovered = false

	private var badgeFill: Color {
		switch choice {
		case .allow:
			return Color(red: 0.25, green: 0.44, blue: 0.31)
		case .deny, .ask:
			return colorScheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.32)
		}
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Image(systemName: symbol)
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(.white)
					.frame(width: 28, height: 28)
					.background(Circle().fill(badgeFill))

				VStack(alignment: .leading, spacing: 1) {
					Text(label)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(.primary)
					Text(choice.statusLabel)
						.font(.system(size: 11.5))
						.foregroundColor(.secondary)
				}

				Spacer(minLength: 0)
			}
			.padding(.horizontal, 6)
			.padding(.vertical, 4)
			.background(
				RoundedRectangle(cornerRadius: 8)
					.fill(hovered && enabled ? Color.primary.opacity(0.06) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.onHover { hovered = $0 }
		.accessibilityLabel(Text("\(label), \(choice.statusLabel)"))
	}
}
