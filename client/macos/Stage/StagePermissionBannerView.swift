import AppKit
import SwiftUI

final class StagePermissionBannerModel: ObservableObject {
	@Published var prompt: PendingPermissionPrompt?
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)

	var isPresented: Bool {
		prompt != nil
	}

	var onRespond: ((UInt64, ri_permission_decision) -> Void)?

	static func symbolName(for permissionType: Int32) -> String {
		switch permissionType {
		case Int32(RI_PERMISSION_GEOLOCATION.rawValue):
			return "location.fill"
		case Int32(RI_PERMISSION_NOTIFICATIONS.rawValue):
			return "bell.fill"
		case Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue):
			return "mic.fill"
		case Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue):
			return "video.fill"
		default:
			return "hand.raised.fill"
		}
	}

	static func permissionLabel(for permissionType: Int32) -> String {
		switch permissionType {
		case Int32(RI_PERMISSION_GEOLOCATION.rawValue):
			return "Location"
		case Int32(RI_PERMISSION_NOTIFICATIONS.rawValue):
			return "Notifications"
		case Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue):
			return "Microphone"
		case Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue):
			return "Camera"
		default:
			return "Permission"
		}
	}

	static func displayOrigin(for origin: String) -> String {
		if let host = URL(string: origin)?.host, !host.isEmpty {
			return host
		}
		return origin.isEmpty ? "This site" : origin
	}
}

struct StagePermissionBannerView: View {
	@ObservedObject var model: StagePermissionBannerModel

	var body: some View {
		if let prompt = model.prompt {
			let originLabel = StagePermissionBannerModel.displayOrigin(for: prompt.origin)
			let permissionLabel = StagePermissionBannerModel.permissionLabel(for: prompt.permissionType)
			let symbolName = StagePermissionBannerModel.symbolName(for: prompt.permissionType)

			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 8) {
					Image(systemName: symbolName)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color.accentColor)
						.frame(width: 22, height: 22)
						.background(Circle().fill(Color.accentColor.opacity(0.14)))

					VStack(alignment: .leading, spacing: 2) {
						Text("\(originLabel) requests \(permissionLabel)")
							.font(.system(size: 12.5, weight: .semibold))
							.foregroundColor(Color(nsColor: model.colors.text))
							.lineLimit(1)
							.truncationMode(.middle)
						if !prompt.origin.isEmpty && originLabel != prompt.origin {
							Text(prompt.origin)
								.font(.system(size: 11))
								.foregroundColor(Color(nsColor: model.colors.secondaryText))
								.lineLimit(1)
								.truncationMode(.middle)
						}
					}
					Spacer(minLength: 0)
				}

				HStack(spacing: 8) {
					Spacer(minLength: 0)
					Button("Deny") {
						model.onRespond?(prompt.requestID, RI_PERMISSION_DENY)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)

					Button("Allow Once") {
						model.onRespond?(prompt.requestID, RI_PERMISSION_ALLOW_ONCE)
					}
					.buttonStyle(.bordered)
					.controlSize(.small)

					Button("Always Allow") {
						model.onRespond?(prompt.requestID, RI_PERMISSION_ALLOW_PERSISTENT)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.small)
				}
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 11)
			.background(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(Color(nsColor: model.colors.stage).opacity(0.97))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.strokeBorder(Color(nsColor: model.colors.border), lineWidth: 1)
			)
			.shadow(color: Color.black.opacity(model.colors.isDark ? 0.42 : 0.16), radius: 14, y: 6)
			.help(prompt.origin)
		}
	}
}
