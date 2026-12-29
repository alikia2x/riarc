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

enum SiteControlActionTileKind: Equatable, Hashable, CaseIterable, Identifiable {
	case copyURL
	case share
	case capturePortion
	case captureFullPage

	var id: Self { self }

	var symbol: String {
		switch self {
		case .copyURL: return "link"
		case .share: return "square.and.arrow.up"
		case .capturePortion: return "camera"
		case .captureFullPage: return "text.viewfinder"
		}
	}

	var accessibilityLabel: String {
		switch self {
		case .copyURL: return "Copy URL"
		case .share: return "Share"
		case .capturePortion: return "Capture a portion of this page"
		case .captureFullPage: return "Capture the full page"
		}
	}

	func tooltipContent(preferences: BrowserPreferences = .shared) -> ArcTooltipContent {
		switch self {
		case .copyURL:
			return ArcTooltipContent.action(
				"Copy URL",
				commandID: "copyCleanURL",
				fallbackCommand: .copyCleanURL,
				preferences: preferences
			)
		case .share:
			return ArcTooltipContent(title: "Share")
		case .capturePortion:
			return ArcTooltipContent.action(
				"Capture a portion of this page",
				commandID: "capturePortion",
				fallbackCommand: .capturePortion,
				preferences: preferences
			)
		case .captureFullPage:
			return ArcTooltipContent(title: "Capture the full page")
		}
	}
}

enum SiteControlsOverflowAction: Equatable, Hashable, CaseIterable, Identifiable {
	case clearCache
	case clearCookies
	case allSiteSettings
	case manageExtensions
	case addExtension

	var id: Self { self }

	var title: String {
		switch self {
		case .clearCache: return "Clear Cache"
		case .clearCookies: return "Clear Cookies and Refresh"
		case .allSiteSettings: return "All Site Settings…"
		case .manageExtensions: return "Manage Extensions…"
		case .addExtension: return "Add Extension…"
		}
	}
}

struct SiteSecurityPresentation: Equatable {
	let label: String
	let symbol: String
	let isWarning: Bool
	let canInspectCertificate: Bool

	static func resolve(
		securityInfo: SDKSecurityInfo?,
		locationURL: String
	) -> SiteSecurityPresentation {
		if let securityInfo {
			if securityInfo.hasCertError {
				return SiteSecurityPresentation(
					label: "Not Secure",
					symbol: "exclamationmark.triangle.fill",
					isWarning: true,
					canInspectCertificate: securityInfo.hasCertificateChain
				)
			}
			switch securityInfo.state {
			case .secure:
				return SiteSecurityPresentation(
					label: "Secure",
					symbol: "lock.fill",
					isWarning: false,
					canInspectCertificate: securityInfo.hasCertificateChain
				)
			case .mixed, .insecure:
				return SiteSecurityPresentation(
					label: "Not Secure",
					symbol: "exclamationmark.triangle.fill",
					isWarning: true,
					canInspectCertificate: securityInfo.hasCertificateChain
				)
			case .local:
				return SiteSecurityPresentation(
					label: "Local",
					symbol: "doc.text",
					isWarning: false,
					canInspectCertificate: false
				)
			}
		}

		let trimmedURL = locationURL.trimmingCharacters(in: .whitespacesAndNewlines)
		let parsedURL = URL(string: trimmedURL)
		let scheme = parsedURL?.scheme?.lowercased() ?? ""
		switch scheme {
		case "https":
			return SiteSecurityPresentation(
				label: "Secure",
				symbol: "lock.fill",
				isWarning: false,
				canInspectCertificate: false
			)
		case "http":
			let host = parsedURL?.host?.lowercased() ?? ""
			if Self.isLocalLoopbackHost(host) {
				return SiteSecurityPresentation(
					label: "Local",
					symbol: "doc.text",
					isWarning: false,
					canInspectCertificate: false
				)
			}
			return SiteSecurityPresentation(
				label: "Not Secure",
				symbol: "exclamationmark.triangle.fill",
				isWarning: true,
				canInspectCertificate: false
			)
		default:
			return SiteSecurityPresentation(
				label: "Local",
				symbol: "doc.text",
				isWarning: false,
				canInspectCertificate: false
			)
		}
	}

	private static func isLocalLoopbackHost(_ host: String) -> Bool {
		host == "localhost"
			|| host.hasSuffix(".localhost")
			|| host == "127.0.0.1"
			|| host == "::1"
			|| host == "[::1]"
	}
}

struct SidebarSiteControlsView: View {
	static let allContentSettingsURL = "chrome://settings/content"

	@ObservedObject var model: SidebarViewModel
	@ObservedObject private var preferences = BrowserPreferences.shared
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var environmentColorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var settingsSectionHovered = false
	@State private var copiedURLRecently = false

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
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_CLIPBOARD_READ_WRITE.rawValue),
			label: "Clipboard",
			symbol: "doc.on.clipboard.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_AUTOMATIC_DOWNLOADS.rawValue),
			label: "Automatic Downloads",
			symbol: "arrow.down.circle.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_MIDI_SYSEX.rawValue),
			label: "MIDI Devices",
			symbol: "pianokeys"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_WINDOW_MANAGEMENT.rawValue),
			label: "Window Management",
			symbol: "macwindow.on.rectangle"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_IDLE_DETECTION.rawValue),
			label: "Idle Detection",
			symbol: "moon.zzz.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_LOCAL_FONTS.rawValue),
			label: "Local Fonts",
			symbol: "textformat"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_KEYBOARD_LOCK.rawValue),
			label: "Keyboard Lock",
			symbol: "keyboard.fill"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_POINTER_LOCK.rawValue),
			label: "Pointer Lock",
			symbol: "cursorarrow.click"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_LOCAL_NETWORK.rawValue),
			label: "Local Network",
			symbol: "network"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_LOOPBACK_NETWORK.rawValue),
			label: "Loopback Network",
			symbol: "network"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_SENSORS.rawValue),
			label: "Motion Sensors",
			symbol: "gyroscope"
		),
		SitePermissionDefinition(
			type: Int32(RI_PERMISSION_STORAGE_ACCESS.rawValue),
			label: "Embedded Content",
			symbol: "externaldrive.fill"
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

	static func resolvedIsDarkSurface(environmentColorScheme: ColorScheme) -> Bool {
		environmentColorScheme == .dark
	}

	private var isDarkSurface: Bool {
		Self.resolvedIsDarkSurface(environmentColorScheme: environmentColorScheme)
	}

	private var activeBadgeFill: Color {
		isDarkSurface ? Color.white.opacity(0.94) : Color.black
	}

	private var activeBadgeIconColor: Color {
		isDarkSurface ? Color.black : Color.white
	}

	private var neutralBadgeFill: Color {
		isDarkSurface ? Color.white.opacity(0.24) : Color.black.opacity(0.38)
	}

	private var neutralBadgeIconColor: Color {
		Color.white.opacity(0.92)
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

	private var securityPresentation: SiteSecurityPresentation {
		SiteSecurityPresentation.resolve(
			securityInfo: model.snapshot.activeSecurityInfo,
			locationURL: model.snapshot.locationURL
		)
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
		hasLiveTab && model.snapshot.isDeveloperModeEnabled
	}

	private var canCapturePage: Bool {
		hasLiveTab && !model.snapshot.isCapturingPage
	}

	private var visiblePermissions: [(definition: SitePermissionDefinition, choice: SitePermissionChoice)] {
		Self.visibleNonDefaultPermissions(in: model.snapshot.activeSitePermissions)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(spacing: 8) {
				SiteControlActionTile(
					kind: .copyURL,
					overrideSymbol: copiedURLRecently ? "checkmark" : nil,
					enabled: hasLiveTab,
					isDarkSurface: isDarkSurface
				) {
					model.copyCleanURL()
					copiedURLRecently = true
					DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
						copiedURLRecently = false
					}
				}

				SiteControlShareTile(
					url: shareURL,
					tooltip: SiteControlActionTileKind.share.tooltipContent(),
					isDarkSurface: isDarkSurface
				)

				SiteControlActionTile(
					kind: .capturePortion,
					enabled: canCapturePage,
					isDarkSurface: isDarkSurface
				) {
					ArcTooltipController.shared.hideImmediately()
					isPresented = false
					model.startCapturePortion()
				}

				SiteControlActionTile(
					kind: .captureFullPage,
					enabled: canCapturePage,
					isDarkSurface: isDarkSurface
				) {
					ArcTooltipController.shared.hideImmediately()
					isPresented = false
					model.capturePage(.fullPage)
				}
			}

			if let extensionsState = model.extensionsState {
				SiteControlsExtensionsSectionView(
					extensionsState: extensionsState,
					isDarkSurface: isDarkSurface,
					onDismissPopover: { isPresented = false },
					onAddExtension: { model.openAddExtensionPage() },
					onManageExtensions: { model.openManageExtensionsPage() }
				)
			}

			VStack(alignment: .leading, spacing: 8) {
				HStack {
					Text("Settings")
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(.primary)

					Spacer(minLength: 4)

					Button("More") {
						ArcTooltipController.shared.hideImmediately()
						isPresented = false
						model.openHistoryURL(Self.allContentSettingsURL)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(.secondary)
					.opacity(settingsSectionHovered ? 1 : 0)
					.allowsHitTesting(settingsSectionHovered)
					.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: settingsSectionHovered)
					.accessibilityLabel(Text("More Settings"))
				}

				SiteControlSettingRow(
					label: "Developer Mode",
					subtitle: isDeveloperModeEnabled ? "On" : "Off",
					symbol: "hammer.fill",
					badgeFill: isDeveloperModeEnabled ? activeBadgeFill : neutralBadgeFill,
					iconColor: isDeveloperModeEnabled ? activeBadgeIconColor : neutralBadgeIconColor,
					enabled: hasLiveTab,
					isDarkSurface: isDarkSurface
				) {
					model.toggleDeveloperMode()
				}

				SiteControlSettingRow(
					label: "Automatic Picture-in-Picture",
					subtitle: preferences.autoPiPOnLeaveVideoTab ? "On" : "Off",
					symbol: "pip.enter",
					badgeFill: preferences.autoPiPOnLeaveVideoTab ? activeBadgeFill : neutralBadgeFill,
					iconColor: preferences.autoPiPOnLeaveVideoTab ? activeBadgeIconColor : neutralBadgeIconColor,
					enabled: true,
					isDarkSurface: isDarkSurface
				) {
					preferences.autoPiPOnLeaveVideoTab.toggle()
				}

				ForEach(visiblePermissions, id: \.definition.id) { entry in
					let isAllowed = entry.choice == .allow
					SiteControlSettingRow(
						label: entry.definition.label,
						subtitle: entry.choice.statusLabel,
						symbol: entry.definition.symbol,
						badgeFill: isAllowed ? activeBadgeFill : neutralBadgeFill,
						iconColor: isAllowed ? activeBadgeIconColor : neutralBadgeIconColor,
						enabled: model.snapshot.activeSiteOrigin != nil,
						isDarkSurface: isDarkSurface,
						resetAction: {
							applyChoice(.ask, for: entry.definition.type)
						}
					) {
						applyChoice(entry.choice.toggledNonDefaultChoice, for: entry.definition.type)
					}
					.contextMenu {
						Button("Allow") {
							applyChoice(.allow, for: entry.definition.type)
						}
						Button("Block") {
							applyChoice(.deny, for: entry.definition.type)
						}
						Divider()
						Button("Reset to Ask") {
							applyChoice(.ask, for: entry.definition.type)
						}
					}
				}
			}
			.contentShape(Rectangle())
			.onHover { settingsSectionHovered = $0 }

			Divider()
				.opacity(0.65)

			HStack(spacing: 8) {
				SiteControlSecurityPill(
					presentation: securityPresentation,
					isDarkSurface: isDarkSurface
				) {
					ArcTooltipController.shared.hideImmediately()
					isPresented = false
					model.showCertificatePanel()
				}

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
					isDarkSurface: isDarkSurface
				)
				.frame(width: 28, height: 28)
			}
		}
		.padding(14)
		.frame(width: 288)
		.onAppear {
			if !model.isSiteControlsPresented {
				model.prepareSiteControlsPresentation()
			}
		}
		.onDisappear {
			model.setSiteControlsPresented(false)
			ArcTooltipController.shared.hideImmediately()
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

private struct SiteControlSecurityPill: View {
	let presentation: SiteSecurityPresentation
	let isDarkSurface: Bool
	let onInspectCertificate: () -> Void
	@State private var hovered = false

	private var pillBackground: Color {
		let baseAlpha: Double = isDarkSurface ? 0.11 : 0.06
		let hoverAlpha: Double = isDarkSurface ? 0.18 : 0.11
		return Color.primary.opacity(presentation.canInspectCertificate && hovered ? hoverAlpha : baseAlpha)
	}

	private var pillContent: some View {
		HStack(spacing: 6) {
			Image(systemName: presentation.symbol)
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(presentation.isWarning ? .orange : .primary)
			Text(presentation.label)
				.font(.system(size: 12.5, weight: .semibold))
				.foregroundColor(.primary)
		}
		.padding(.horizontal, 10)
		.frame(height: 28)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(pillBackground)
		)
		.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
	}

	var body: some View {
		if presentation.canInspectCertificate {
			Button(action: onInspectCertificate) {
				pillContent
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { hovered = $0 }
			.arcHoverTransition(value: hovered)
			.arcPillTooltip(
				ArcTooltipContent(title: "View Certificate"),
				isHovered: hovered,
				enabled: true
			)
			.accessibilityLabel(Text("\(presentation.label), View Certificate"))
		} else {
			pillContent
				.accessibilityLabel(Text(presentation.label))
		}
	}
}

private struct SiteControlActionTile: View {
	let kind: SiteControlActionTileKind
	var overrideSymbol: String? = nil
	let enabled: Bool
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			SiteControlTileLabel(
				symbol: overrideSymbol ?? kind.symbol,
				enabled: enabled,
				hovered: hovered,
				isDarkSurface: isDarkSurface
			)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(kind.tooltipContent(), isHovered: hovered, enabled: enabled)
		.accessibilityLabel(Text(kind.accessibilityLabel))
	}
}

private struct SiteControlShareTile: View {
	let url: URL?
	let tooltip: ArcTooltipContent
	let isDarkSurface: Bool
	@State private var hovered = false

	private var enabled: Bool { url != nil }

	var body: some View {
		SiteControlTileLabel(
			symbol: SiteControlActionTileKind.share.symbol,
			enabled: enabled,
			hovered: hovered,
			isDarkSurface: isDarkSurface
		)
		.overlay(
			SharePickerTriggerView(url: url) { inside in
				hovered = inside
			}
		)
		.arcPillTooltip(tooltip, isHovered: hovered, enabled: enabled)
		.accessibilityLabel(Text(SiteControlActionTileKind.share.accessibilityLabel))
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

private final class SharePickerTriggerNSButton: NSButton {
	var onHoverChanged: ((Bool) -> Void)?
	private var trackingArea: NSTrackingArea?

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		onHoverChanged?(false)
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onHoverChanged?(false)
		}
	}
}

private struct SharePickerTriggerView: NSViewRepresentable {
	let url: URL?
	let onHoverChanged: (Bool) -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(url: url)
	}

	func makeNSView(context: Context) -> SharePickerTriggerNSButton {
		let button = SharePickerTriggerNSButton(frame: .zero)
		button.isBordered = false
		button.isTransparent = true
		button.title = ""
		button.focusRingType = .none
		button.target = context.coordinator
		button.action = #selector(Coordinator.presentSharePicker(_:))
		button.isEnabled = (url != nil)
		button.onHoverChanged = onHoverChanged
		button.setAccessibilityLabel("Share")
		return button
	}

	func updateNSView(_ nsView: SharePickerTriggerNSButton, context: Context) {
		context.coordinator.url = url
		nsView.isEnabled = (url != nil)
		nsView.onHoverChanged = onHoverChanged
	}

	final class Coordinator: NSObject {
		var url: URL?

		init(url: URL?) {
			self.url = url
		}

		@objc func presentSharePicker(_ sender: NSButton) {
			ArcTooltipController.shared.hideImmediately()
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
	let iconColor: Color
	let enabled: Bool
	let isDarkSurface: Bool
	var resetAction: (() -> Void)? = nil
	let action: () -> Void
	@State private var hovered = false
	@State private var resetHovered = false

	var body: some View {
		HStack(spacing: 4) {
			Button(action: action) {
				HStack(spacing: 10) {
					Image(systemName: symbol)
						.font(.system(size: 13.5, weight: .semibold))
						.foregroundColor(iconColor)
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
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(!enabled)
			.accessibilityLabel(Text("\(label), \(subtitle)"))

			if let resetAction {
				Button(action: resetAction) {
					Image(systemName: "arrow.counterclockwise")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(resetHovered ? .primary : .secondary)
						.frame(width: 24, height: 24)
						.background(
							Circle()
								.fill(resetHovered ? Color.primary.opacity(isDarkSurface ? 0.14 : 0.08) : .clear)
						)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.focusable(false)
				.disabled(!enabled)
				.opacity(hovered || resetHovered ? 1.0 : 0.0)
				.allowsHitTesting(hovered || resetHovered)
				.onHover { resetHovered = $0 }
				.help("Reset \(label) to Ask")
				.accessibilityLabel(Text("Reset \(label) to Ask"))
			}
		}
		.padding(.horizontal, 6)
		.padding(.vertical, 4)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(hovered && enabled ? Color.primary.opacity(isDarkSurface ? 0.09 : 0.05) : .clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		.opacity(enabled ? 1.0 : 0.52)
		.onHover { hovered = $0 }
	}
}

private struct SiteControlsOverflowMenuButton: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let isDarkSurface: Bool

	@State private var hovered = false

	private var hasOrigin: Bool {
		model.snapshot.activeSiteOrigin != nil
	}

	var body: some View {
		Menu {
			Button(SiteControlsOverflowAction.clearCache.title) {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteCache(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)

			Button(SiteControlsOverflowAction.clearCookies.title) {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteCookies(origin: origin)
					isPresented = false
				}
			}
			.disabled(!hasOrigin)

			Divider()

			Button(SiteControlsOverflowAction.allSiteSettings.title) {
				if let origin = model.snapshot.activeSiteOrigin {
					model.openSiteSettings(origin: origin)
				} else {
					model.openHistoryURL(SidebarSiteControlsView.allContentSettingsURL)
				}
				isPresented = false
			}

			Divider()

			Button(SiteControlsOverflowAction.manageExtensions.title) {
				model.openManageExtensionsPage()
				isPresented = false
			}

			Button(SiteControlsOverflowAction.addExtension.title) {
				model.openAddExtensionPage()
				isPresented = false
			}
		} label: {
			Image(systemName: "ellipsis")
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(.primary)
				.frame(width: 28, height: 28)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(hovered ? Color.primary.opacity(isDarkSurface ? 0.16 : 0.10) : .clear)
				)
				.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
