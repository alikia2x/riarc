import AppKit
import SwiftUI

private enum SitePermissionChoice: Int, Hashable {
	case ask = 0
	case allow = 1
	case deny = 2
}

struct SidebarSiteControlsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool

	private var scheme: String {
		URL(string: model.snapshot.locationURL)?.scheme?.lowercased() ?? ""
	}

	private var connectionStatus: (label: String, symbol: String, color: Color) {
		switch scheme {
		case "https":
			return ("Secure (HTTPS)", "lock.fill", .green)
		case "http":
			return ("Not Secure (HTTP)", "exclamationmark.shield", .orange)
		default:
			return ("Local / Internal", "slider.horizontal.3", .secondary)
		}
	}

	private var originDisplay: String {
		if let origin = model.snapshot.activeSiteOrigin, !origin.isEmpty {
			return origin
		}
		if let host = URL(string: model.snapshot.locationURL)?.host, !host.isEmpty {
			return host
		}
		return model.snapshot.locationURL.isEmpty ? "No active page" : model.snapshot.locationURL
	}

	private var zoomPercentageText: String {
		"\(Int((model.snapshot.zoomFactor * 100).rounded()))%"
	}

	private var hasLiveTab: Bool {
		model.snapshot.activeHandle != nil
	}

	private static let permissionDefinitions: [(type: Int32, label: String, symbol: String)] = [
		(Int32(RI_PERMISSION_GEOLOCATION.rawValue), "Location", "location.fill"),
		(Int32(RI_PERMISSION_NOTIFICATIONS.rawValue), "Notifications", "bell.fill"),
		(Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue), "Microphone", "mic.fill"),
		(Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue), "Camera", "video.fill")
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				Image(systemName: connectionStatus.symbol)
					.font(.system(size: 13, weight: .semibold))
					.foregroundColor(connectionStatus.color)
					.frame(width: 24, height: 24)
					.background(Circle().fill(connectionStatus.color.opacity(0.14)))

				VStack(alignment: .leading, spacing: 1) {
					Text(connectionStatus.label)
						.font(.system(size: 12.5, weight: .semibold))
					Text(originDisplay)
						.font(.system(size: 11))
						.foregroundColor(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				Spacer(minLength: 0)
			}

			Divider()

			VStack(alignment: .leading, spacing: 6) {
				Text("Site Permissions")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(.secondary)

				ForEach(Self.permissionDefinitions, id: \.type) { perm in
					HStack(spacing: 6) {
						Image(systemName: perm.symbol)
							.font(.system(size: 11))
							.foregroundColor(.secondary)
							.frame(width: 14)
						Text(perm.label)
							.font(.system(size: 12))
						Spacer(minLength: 4)
						Picker(
							perm.label,
							selection: permissionBinding(for: perm.type)
						) {
							Text("Ask").tag(SitePermissionChoice.ask)
							Text("Allow").tag(SitePermissionChoice.allow)
							Text("Deny").tag(SitePermissionChoice.deny)
						}
						.pickerStyle(.segmented)
						.labelsHidden()
						.controlSize(.small)
						.frame(width: 148)
						.disabled(model.snapshot.activeSiteOrigin == nil)
					}
				}
			}

			Divider()

			HStack(spacing: 8) {
				Text("Zoom")
					.font(.system(size: 12))
				Spacer()
				HStack(spacing: 4) {
					Button {
						model.zoomOut()
					} label: {
						Image(systemName: "minus")
							.frame(width: 18, height: 16)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(!hasLiveTab)
					.accessibilityLabel(Text("Zoom Out"))

					Button(zoomPercentageText) {
						model.resetZoom()
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.frame(minWidth: 50)
					.disabled(!hasLiveTab)
					.help("Reset Zoom to 100%")

					Button {
						model.zoomIn()
					} label: {
						Image(systemName: "plus")
							.frame(width: 18, height: 16)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(!hasLiveTab)
					.accessibilityLabel(Text("Zoom In"))
				}
			}

			Button {
				if let origin = model.snapshot.activeSiteOrigin {
					model.clearSiteData(origin: origin)
				}
			} label: {
				Label("Clear Site Data", systemImage: "trash")
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.bordered)
			.controlSize(.small)
			.disabled(model.snapshot.activeSiteOrigin == nil)

			Divider()

			VStack(alignment: .leading, spacing: 6) {
				Text("Boosts & Extensions")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(.secondary)

				if model.snapshot.activeSiteBoosts.isEmpty {
					Text("No Boosts for this site")
						.font(.system(size: 11.5))
						.foregroundColor(.secondary)
				} else {
					ForEach(model.snapshot.activeSiteBoosts) { boost in
						HStack(spacing: 8) {
							VStack(alignment: .leading, spacing: 1) {
								Text(boost.name)
									.font(.system(size: 12, weight: .medium))
									.lineLimit(1)
								Text(boost.hostPattern)
									.font(.system(size: 10))
									.foregroundColor(.secondary)
									.lineLimit(1)
							}
							Spacer()
							Toggle(
								boost.name,
								isOn: Binding(
									get: { boost.isEnabled },
									set: { _ in model.toggleBoost(boost.id) }
								)
							)
							.labelsHidden()
							.toggleStyle(.switch)
							.controlSize(.mini)
						}
					}
				}

				HStack(spacing: 6) {
					Image(systemName: "puzzlepiece.extension")
						.font(.system(size: 11))
					Text("No extensions installed yet — managed per Profile")
						.font(.system(size: 11))
				}
				.foregroundColor(.secondary)
				.padding(.top, 2)
			}

			Divider()

			VStack(spacing: 6) {
				HStack(spacing: 6) {
					Button {
						model.copyCleanURL()
					} label: {
						Label("Copy Clean URL", systemImage: "link")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(model.snapshot.locationURL.isEmpty)

					Button {
						model.find()
						isPresented = false
					} label: {
						Label("Find in Page", systemImage: "magnifyingglass")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(!hasLiveTab)
				}

				HStack(spacing: 6) {
					Button {
						model.print()
						isPresented = false
					} label: {
						Label("Print", systemImage: "printer")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(!hasLiveTab)

					Button {
						model.toggleDevTools()
						isPresented = false
					} label: {
						Label("Developer Tools", systemImage: "wrench.and.screwdriver")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
					.disabled(!hasLiveTab)
				}
			}
		}
		.padding(12)
		.frame(width: 316)
	}

	private func permissionBinding(for permissionType: Int32) -> Binding<SitePermissionChoice> {
		Binding(
			get: {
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
			},
			set: { choice in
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
		)
	}
}
