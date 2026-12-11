import AppKit
import SwiftUI

enum TabRecoveryState: Equatable, Sendable {
	case healthy
	case crashed(reasonCode: Int32)
	case unresponsive
}

final class StageRecoveryOverlayModel: ObservableObject {
	@Published var state: TabRecoveryState = .healthy
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)

	var onReload: (() -> Void)?
	var onClose: (() -> Void)?
	var onWait: (() -> Void)?

	var isPresented: Bool {
		state != .healthy
	}

	var isUnresponsive: Bool {
		state == .unresponsive
	}

	var symbolName: String {
		switch state {
		case .healthy:
			return "checkmark.circle"
		case .crashed:
			return "exclamationmark.triangle.fill"
		case .unresponsive:
			return "clock.badge.exclamationmark"
		}
	}

	var title: String {
		switch state {
		case .healthy:
			return ""
		case .unresponsive:
			return "Page Unresponsive"
		case .crashed(let reasonCode):
			switch reasonCode {
			case Int32(RI_RENDERER_EXIT_CRASHED.rawValue):
				return "This Tab Crashed"
			case Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue):
				return "Tab Ran Out of Memory"
			case Int32(RI_RENDERER_EXIT_KILLED.rawValue):
				return "Tab Process Was Killed"
			case Int32(RI_RENDERER_EXIT_LAUNCH_FAILED.rawValue):
				return "Tab Failed to Launch"
			case Int32(RI_RENDERER_EXIT_ABNORMAL.rawValue):
				return "Tab Exited Abnormally"
			default:
				return "Tab Stopped Unexpectedly"
			}
		}
	}

	var subtitle: String {
		switch state {
		case .healthy:
			return ""
		case .unresponsive:
			return "This page is not responding to input. You can wait for it to recover, reload it, or close it."
		case .crashed(let reasonCode):
			switch reasonCode {
			case Int32(RI_RENDERER_EXIT_CRASHED.rawValue):
				return "The web page process crashed unexpectedly. Reload the tab to restore it."
			case Int32(RI_RENDERER_EXIT_OUT_OF_MEMORY.rawValue):
				return "The web page used more memory than available and was closed by the system."
			case Int32(RI_RENDERER_EXIT_KILLED.rawValue):
				return "The web page process was terminated externally."
			case Int32(RI_RENDERER_EXIT_LAUNCH_FAILED.rawValue):
				return "The web page process could not start."
			case Int32(RI_RENDERER_EXIT_ABNORMAL.rawValue):
				return "The web page process exited abnormally."
			default:
				return "The web page process is no longer running."
			}
		}
	}
}

struct StageRecoveryOverlayView: View {
	@ObservedObject var model: StageRecoveryOverlayModel

	var body: some View {
		if model.isPresented {
			ZStack {
				Color(nsColor: model.colors.stage)
					.opacity(model.isUnresponsive ? 0.52 : 0.92)
					.ignoresSafeArea()

				VStack(spacing: 14) {
					Image(systemName: model.symbolName)
						.font(.system(size: 30, weight: .semibold))
						.foregroundStyle(Color(nsColor: model.colors.text))

					VStack(spacing: 6) {
						Text(model.title)
							.font(.system(size: 17, weight: .semibold))
							.foregroundStyle(Color(nsColor: model.colors.text))
							.multilineTextAlignment(.center)

						Text(model.subtitle)
							.font(.system(size: 13))
							.foregroundStyle(Color(nsColor: model.colors.secondaryText))
							.multilineTextAlignment(.center)
							.fixedSize(horizontal: false, vertical: true)
					}

					HStack(spacing: 10) {
						if model.isUnresponsive {
							Button("Wait") {
								model.onWait?()
							}
							.buttonStyle(.bordered)
						}

						Button("Close Tab") {
							model.onClose?()
						}
						.buttonStyle(.bordered)

						Button("Reload Tab") {
							model.onReload?()
						}
						.buttonStyle(.borderedProminent)
					}
					.padding(.top, 4)
				}
				.padding(.horizontal, 24)
				.padding(.vertical, 22)
				.frame(maxWidth: 420)
				.background(
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.fill(Color(nsColor: model.colors.stage))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.strokeBorder(Color(nsColor: model.colors.border), lineWidth: 1)
				)
				.shadow(color: Color.black.opacity(model.colors.isDark ? 0.45 : 0.16), radius: 20, y: 8)
				.padding(24)
			}
		}
	}
}
