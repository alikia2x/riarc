import AppKit
import SwiftUI

enum SitePermissionChoice: Int, Hashable {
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

	var toggledNonDefaultChoice: SitePermissionChoice {
		switch self {
		case .allow: return .deny
		case .deny, .ask: return .allow
		}
	}
}

struct SitePermissionDefinition: Equatable, Identifiable {
	let type: Int32
	let label: String
	let symbol: String

	var id: Int32 { type }
}

struct SidebarSiteControlsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var environmentColorScheme

	static let permissionDefinitions: [SitePermissionDefinition] = [
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_GEOLOCATION.rawValue),
			label: "Location",
			symbol: "location.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue),
			label: "Camera",
			symbol: "video.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue),
			label: "Microphone",
			symbol: "mic.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_NOTIFICATIONS.rawValue),
			label: "Notifications",
			symbol: "bell.fill"
		)
	]

	static func choice(for permissionType: Int32, in records: [SitePermissionRecord]) -> SitePermissionChoice {
		guard let record = records.first(where: { $0.permissionType == permissionType }) else {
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

	static func visibleNonDefaultPermissions(
		in records: [SitePermissionRecord]
	) -> [(definition: SitePermissionDefinition, choice: SitePermissionChoice)] {
		permissionDefinitions.compactMap { def in
			let state = choice(for: def.type, in: records)
			guard state != .ask else { return nil }
			return (def, state)
		}
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var isDarkSurface: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: environmentColorScheme)
		return SidebarPopoverAppearance.isDark(for: activeTheme, systemColorScheme: sys)
	}

	private var activeBadgeColor: Color {
		SidebarPopoverAppearance.accentBadgeColor(for: activeTheme, isDark: isDarkSurface)
	}

	private var mutedBadgeColor: Color {
		isDarkSurface ? Color.white.opacity(0.22) : Color.black.opacity(0.26)
	}

	private var scheme: String {
		URL(string: model.snapshot.locationURL)?.scheme?.lowercased() ?? ""
	}

	private var shareURL: URL? {
		let raw = model.snapshot.locationURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !raw.isEmpty, raw.lowercased() != "about:blank" else { return nil }
		let cleaned = URLCleaner.clean(raw)
		guard let url = URL(string: cleaned) ?? URL(string: raw),
		      let urlScheme = url.scheme?.lowercased(),
		      urlScheme == "http" || urlScheme == "https" else {
			return nil
		}
		return url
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

	private var isCustomZoom: Bool {
		hasLiveTab && abs(model.snapshot.zoomFactor - 1.0) > 0.01
	}

	private var hasLiveTab: Bool {
		model.snapshot.hasActiveLiveTab
	}

	private var isDeveloperModeEnabled: Bool {
		hasLiveTab && model.snapshot.isActiveTabDevToolsOpen
	}

	private var visiblePermissions: [(definition: SitePermissionDefinition, choice: SitePermissionChoice)] {
		Self.visibleNonDefaultPermissions(in: model.snapshot.activeSitePermissions)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(spacing: 8) {
				SiteControlShareTile(
					url: shareURL,
					isDarkSurface: isDarkSurface
				)

				SiteControlActionTile(
					symbol: "rectangle.split.2x1",
					label: "Split View",
					enabled: model.snapshot.canCreateSplit,
					isDarkSurface: isDarkSurface
				) {
					isPresented = false
					model.perform(.newSplit)
				}

				SiteControlActionTile(
					symbol: "magnifyingglass",
					label: "Find in Page",
					enabled: hasLiveTab,
					isDarkSurface: isDarkSurface
				) {
					isPresented = false
					model.find()
				}

				SiteControlActionTile(
					symbol: "printer",
					label: "Print",
					enabled: hasLiveTab,
					isDarkSurface: isDarkSurface
				) {
					isPresented = false
					model.print()
				}
			}

			VStack(alignment: .leading, spacing: 8) {
				HStack {
					Text("Settings")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(.primary)

					Spacer(minLength: 4)

					if let origin = model.snapshot.activeSiteOrigin {
						Button("More") {
							model.openSiteSettings(origin: origin)
							isPresented = false
						}
						.buttonStyle(.plain)
						.focusable(false)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(.secondary)
						.help("All Site Settings…")
					}
				}

				ForEach(visiblePermissions, id: \.definition.id) { entry in
					SiteControlSettingRow(
						label: entry.definition.label,
						subtitle: entry.choice.statusLabel,
						symbol: entry.definition.symbol,
						badgeFill: entry.choice == .allow ? activeBadgeColor : mutedBadgeColor,
						enabled: model.snapshot.activeSiteOrigin != nil,
						isDarkSurface: isDarkSurface
					) {
						applyChoice(entry.choice.toggledNonDefaultChoice, for: entry.definition.type)
					}
				}

				SiteControlSettingRow(
					label: "Developer Mode",
					subtitle: isDeveloperModeEnabled ? "On" : "Off",
					symbol: "hammer.fill",
					badgeFill: isDeveloperModeEnabled ? activeBadgeColor : mutedBadgeColor,
					enabled: hasLiveTab,
					isDarkSurface: isDarkSurface
				) {
					model.toggleDevTools()
				}
			}

			Divider()
				.opacity(0.65)

			HStack(spacing: 8) {
				HStack(spacing: 6) {
					Image(systemName: connectionBadge.symbol)
						.font(.system(size: 11.5, weight: .semibold))
						.foregroundColor(connectionBadge.isWarning ? .orange : .primary)
					Text(connectionBadge.label)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(.primary)
				}
				.padding(.horizontal, 10)
				.frame(height: 28)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(Color.primary.opacity(isDarkSurface ? 0.11 : 0.06))
				)

				if isCustomZoom {
					Button {
						model.resetZoom()
					} label: {
						Text(zoomPercentageText)
							.font(.system(size: 11.5, weight: .medium))
							.monospacedDigit()
							.foregroundColor(.secondary)
							.padding(.horizontal, 8)
							.frame(height: 28)
							.background(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.fill(Color.primary.opacity(isDarkSurface ? 0.09 : 0.05))
							)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Reset Zoom to 100%")
				}

				Spacer(minLength: 4)

				SiteControlsOverflowMenuButton(
					model: model,
					isPresented: $isPresented,
					isDarkSurface: isDarkSurface,
					hasNonDefaultPermissions: !visiblePermissions.isEmpty,
					currentChoice: { permType in
						Self.choice(for: permType, in: model.snapshot.activeSitePermissions)
					},
					applyChoice: { choice, permType in
						applyChoice(choice, for: permType)
					},
					resetAllPermissions: {
						resetAllPermissions()
					}
				)
				.frame(width: 28, height: 28)
			}
		}
		.padding(14)
		.frame(width: 280)
		.onAppear {
			model.refreshSiteControls()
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

	private func resetAllPermissions() {
		guard let origin = model.snapshot.activeSiteOrigin else { return }
		for entry in visiblePermissions {
			model.resetSitePermission(origin: origin, permissionType: entry.definition.type)
		}
	}
}

private struct SiteControlActionTile: View {
	let symbol: String
	let label: String
	let enabled: Bool
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			SiteControlTileLabel(
				symbol: symbol,
				enabled: enabled,
				hovered: hovered,
				isDarkSurface: isDarkSurface
			)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.onHover { hovered = $0 }
		.help(label)
		.accessibilityLabel(Text(label))
	}
}

private struct SiteControlShareTile: View {
	let url: URL?
	let isDarkSurface: Bool
	@State private var hovered = false

	private var enabled: Bool { url != nil }

	var body: some View {
		SiteControlTileLabel(
			symbol: "square.and.arrow.up",
			enabled: enabled,
			hovered: hovered,
			isDarkSurface: isDarkSurface
		)
		.overlay(
			SharePickerTriggerView(url: url)
		)
		.onHover { hovered = $0 }
		.help("Share")
		.accessibilityLabel(Text("Share"))
	}
}

private struct SiteControlTileLabel: View {
	let symbol: String
	let enabled: Bool
	let hovered: Bool
	let isDarkSurface: Bool

	var body: some View {
		Image(systemName: symbol)
			.font(.system(size: 14.5, weight: .medium))
			.foregroundColor(enabled ? .primary : .secondary.opacity(0.42))
			.frame(maxWidth: .infinity)
			.frame(height: 36)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(tileFill)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.strokeBorder(
						Color.primary.opacity(isDarkSurface ? 0.14 : 0.10),
						lineWidth: 0.5
					)
			)
			.shadow(
				color: Color.black.opacity(isDarkSurface ? 0.24 : 0.06),
				radius: 2,
				x: 0,
				y: 1
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
	}

	private var tileFill: Color {
		if isDarkSurface {
			return Color.white.opacity(hovered && enabled ? 0.15 : 0.09)
		}
		return Color.white.opacity(hovered && enabled ? 1.0 : 0.94)
	}
}

private struct SharePickerTriggerView: NSViewRepresentable {
	let url: URL?

	func makeCoordinator() -> Coordinator {
		Coordinator(url: url)
	}

	func makeNSView(context: Context) -> NSButton {
		let button = NSButton(frame: .zero)
		button.isBordered = false
		button.isTransparent = true
		button.title = ""
		button.focusRingType = .none
		button.target = context.coordinator
		button.action = #selector(Coordinator.presentSharePicker(_:))
		button.isEnabled = (url != nil)
		button.setAccessibilityLabel("Share")
		return button
	}

	func updateNSView(_ nsView: NSButton, context: Context) {
		context.coordinator.url = url
		nsView.isEnabled = (url != nil)
	}

	final class Coordinator: NSObject {
		var url: URL?

		init(url: URL?) {
			self.url = url
		}

		@objc func presentSharePicker(_ sender: NSButton) {
			guard let url else { return }
			let picker = NSSharingServicePicker(items: [url])
			picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
		}
	}
}

private struct SiteControlSettingRow: View {
	let label: String
	let subtitle: String
	let symbol: String
	let badgeFill: Color
	let enabled: Bool
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Image(systemName: symbol)
					.font(.system(size: 13.5, weight: .semibold))
					.foregroundColor(.white)
					.frame(width: 32, height: 32)
					.background(Circle().fill(badgeFill))

				VStack(alignment: .leading, spacing: 1) {
					Text(label)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(.primary)
						.lineLimit(1)
					Text(subtitle)
						.font(.system(size: 11.5))
						.foregroundColor(.secondary)
						.lineLimit(1)
				}

				Spacer(minLength: 0)
			}
			.padding(.horizontal, 6)
			.padding(.vertical, 4)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(hovered && enabled ? Color.primary.opacity(isDarkSurface ? 0.09 : 0.05) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.opacity(enabled ? 1.0 : 0.52)
		.onHover { hovered = $0 }
		.accessibilityLabel(Text("\(label), \(subtitle)"))
	}
}

private struct SiteControlsOverflowMenuButton: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let isDarkSurface: Bool
	let hasNonDefaultPermissions: Bool
	let currentChoice: (Int32) -> SitePermissionChoice
	let applyChoice: (SitePermissionChoice, Int32) -> Void
	let resetAllPermissions: () -> Void

	@State private var hovered = false

	private var hasOrigin: Bool {
		model.snapshot.activeSiteOrigin != nil
	}

	private var hasLiveTab: Bool {
		model.snapshot.hasActiveLiveTab
	}

	private var zoomText: String {
		"\(Int((model.snapshot.zoomFactor * 100).rounded()))%"
	}

	var body: some View {
		Menu {
			Button("Clear Cache") {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteCache(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)

			Button("Clear Cookies") {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteCookies(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)

			Button("Clear Site Data…") {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteData(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)

			Divider()

			Menu("Permissions") {
				ForEach(SidebarSiteControlsView.permissionDefinitions) { perm in
					let choice = currentChoice(perm.type)
					Menu("\(perm.label) (\(choice.statusLabel))") {
						Button {
							applyChoice(.ask, perm.type)
						} label: {
							Text(choice == .ask ? "✓ Ask (Default)" : "Ask (Default)")
						}
						Button {
							applyChoice(.allow, perm.type)
						} label: {
							Text(choice == .allow ? "✓ Allow" : "Allow")
						}
						Button {
							applyChoice(.deny, perm.type)
						} label: {
							Text(choice == .deny ? "✓ Block" : "Block")
						}
					}
				}

				Divider()

				Button("Reset All Permissions") {
					resetAllPermissions()
				}
				.disabled(!hasNonDefaultPermissions)
			}
			.disabled(!hasOrigin)

			Menu("Zoom (\(zoomText))") {
				Button("Zoom In") {
					model.zoomIn()
				}
				Button("Zoom Out") {
					model.zoomOut()
				}
				Divider()
				Button("Actual Size (100%)") {
					model.resetZoom()
				}
			}
			.disabled(!hasLiveTab)

			Button("Copy Clean Link") {
				model.copyCleanURL()
			}
			.disabled(model.snapshot.locationURL.isEmpty)

			Button("Toggle Developer Tools") {
				model.toggleDevTools()
				isPresented = false
			}
			.disabled(!hasLiveTab)

			Divider()

			Button("All Site Settings…") {
				if let origin = model.snapshot.activeSiteOrigin {
					model.openSiteSettings(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)
		} label: {
			Image(systemName: "ellipsis")
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(.primary)
				.frame(width: 28, height: 28)
				.background(
					Circle()
						.fill(Color.primary.opacity(hovered ? (isDarkSurface ? 0.16 : 0.10) : (isDarkSurface ? 0.10 : 0.06)))
				)
				.contentShape(Circle())
		}
		.menuStyle(.borderlessButton)
		.menuIndicator(.hidden)
		.fixedSize()
		.focusable(false)
		.onHover { hovered = $0 }
		.help("More Site Actions")
		.accessibilityLabel(Text("More Site Actions"))
	}
}
