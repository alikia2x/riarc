import AppKit
import Combine
import SwiftUI

// MARK: - Anti-Clickjacking Delay Guard (500ms)

final class ExtensionPromptDelayGuard: ObservableObject {
	static let defaultDelay: TimeInterval = 0.50

	@Published private(set) var isAcceptEnabled: Bool
	private var timer: Timer?

	init(requiresDelay: Bool, delay: TimeInterval = ExtensionPromptDelayGuard.defaultDelay, autoStart: Bool = true) {
		if requiresDelay && delay > 0 {
			self.isAcceptEnabled = false
			if autoStart {
				start(delay: delay)
			}
		} else {
			self.isAcceptEnabled = true
		}
	}

	deinit {
		timer?.invalidate()
	}

	func start(delay: TimeInterval = ExtensionPromptDelayGuard.defaultDelay) {
		timer?.invalidate()
		guard delay > 0 else {
			isAcceptEnabled = true
			return
		}
		isAcceptEnabled = false
		let scheduled = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
			self?.unlock()
		}
		RunLoop.main.add(scheduled, forMode: .common)
		timer = scheduled
	}

	func unlock() {
		timer?.invalidate()
		timer = nil
		if !isAcceptEnabled {
			isAcceptEnabled = true
		}
	}
}

// MARK: - Shared Extension Icon Header

private struct ExtensionIconBadgeView: View {
	let iconPNGData: Data
	let size: CGFloat
	let isDark: Bool

	private var decodedImage: NSImage? {
		guard !iconPNGData.isEmpty else { return nil }
		return NSImage(data: iconPNGData)
	}

	var body: some View {
		Group {
			if let image = decodedImage {
				Image(nsImage: image)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
			} else {
				Image(systemName: "puzzlepiece.extension.fill")
					.font(.system(size: size * 0.52, weight: .semibold))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
			}
		}
		.frame(width: size, height: size)
		.background(
			RoundedRectangle(cornerRadius: 11, style: .continuous)
				.fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
		)
		.clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
	}
}

private struct RiArcAppIconTileView: View {
	let size: CGFloat
	let isDark: Bool

	private var appIcon: NSImage? {
		NSApp?.applicationIconImage
	}

	var body: some View {
		Group {
			if let appIcon {
				Image(nsImage: appIcon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
			} else {
				Image(systemName: "globe")
					.font(.system(size: size * 0.5, weight: .semibold))
					.foregroundColor(.accentColor)
			}
		}
		.frame(width: size, height: size)
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(isDark ? Color.white.opacity(0.10) : Color.white)
		)
		.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.shadow(color: Color.black.opacity(isDark ? 0.34 : 0.14), radius: 8, x: 0, y: 3)
	}
}

// MARK: - Arc Extension Install / Re-enable / Permissions Prompt Modal

struct ExtensionInstallPromptModalView: View {
	let request: SDKExtensionPromptRequest
	@ObservedObject var delayGuard: ExtensionPromptDelayGuard
	let onAccept: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	static func resolvedHeading(for request: SDKExtensionPromptRequest) -> String {
		let name = request.extensionName.trimmingCharacters(in: .whitespacesAndNewlines)
		switch request.kind {
		case .install:
			if !name.isEmpty {
				return "Add the \u{201C}\(name)\u{201D} extension to RiArc?"
			}
			return request.title.isEmpty ? "Add extension to RiArc?" : request.title
		case .reenable:
			if !name.isEmpty {
				return "Re-enable \u{201C}\(name)\u{201D}?"
			}
			return request.title.isEmpty ? "Re-enable extension?" : request.title
		case .permissions:
			if !name.isEmpty {
				return "\u{201C}\(name)\u{201D} requests additional permissions"
			}
			return request.title.isEmpty ? "Extension permission request" : request.title
		default:
			return request.title
		}
	}

	static func resolvedAcceptTitle(for request: SDKExtensionPromptRequest) -> String {
		let trimmed = request.acceptLabel.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty { return trimmed }
		switch request.kind {
		case .install: return "Add Extension"
		case .reenable: return "Re-enable"
		case .permissions: return "Allow"
		default: return "Continue"
		}
	}

	static func resolvedCancelTitle(for request: SDKExtensionPromptRequest) -> String {
		let trimmed = request.cancelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? "Cancel" : trimmed
	}

	var body: some View {
		ArcModalCard(width: 440, onBackdropCancel: onCancel) {
			VStack(alignment: .leading, spacing: 18) {
				HStack(spacing: 14) {
					RiArcAppIconTileView(size: 48, isDark: isDark)

					Image(systemName: "arrow.left")
						.font(.system(size: 17, weight: .medium))
						.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))

					ExtensionIconBadgeView(iconPNGData: request.iconPNGData, size: 48, isDark: isDark)

					Spacer(minLength: 0)
				}

				VStack(alignment: .leading, spacing: 10) {
					Text(Self.resolvedHeading(for: request))
						.font(.system(size: 18, weight: .bold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)

					if request.permissionWarnings.isEmpty {
						Text("This extension requires no special permissions.")
							.font(.system(size: 13.5, weight: .regular))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
							.fixedSize(horizontal: false, vertical: true)
					} else {
						let heading = request.permissionsHeading.trimmingCharacters(in: .whitespacesAndNewlines)
						Text(heading.isEmpty ? "It can:" : heading)
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

						ScrollView {
							VStack(alignment: .leading, spacing: 6) {
								ForEach(Array(request.permissionWarnings.enumerated()), id: \.offset) { _, warning in
									HStack(alignment: .top, spacing: 8) {
										Text("\u{2022}")
											.font(.system(size: 13, weight: .semibold))
											.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
										Text(warning)
											.font(.system(size: 13))
											.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
											.fixedSize(horizontal: false, vertical: true)
									}
								}
							}
							.frame(maxWidth: .infinity, alignment: .leading)
						}
						.frame(maxHeight: 176)
					}
				}

				HStack(spacing: 10) {
					Spacer(minLength: 0)

					ArcModalButton(
						title: Self.resolvedCancelTitle(for: request),
						role: .secondary,
						keycap: .escape,
						accessibilityID: "extensionPromptCancelButton",
						action: onCancel
					)

					ArcModalButton(
						title: Self.resolvedAcceptTitle(for: request),
						role: .primary,
						keycap: .returnKey,
						isEnabled: delayGuard.isAcceptEnabled,
						accessibilityID: "extensionPromptAcceptButton",
						action: onAccept
					)
				}
				.padding(.top, 4)
			}
		}
	}
}

// MARK: - Arc Extension Uninstall Prompt Modal

final class ExtensionUninstallPromptState: ObservableObject {
	@Published var isCheckboxChecked: Bool

	init(isCheckboxChecked: Bool = false) {
		self.isCheckboxChecked = isCheckboxChecked
	}
}

struct ExtensionUninstallPromptModalView: View {
	let request: SDKExtensionPromptRequest
	@ObservedObject var state: ExtensionUninstallPromptState
	let onAccept: (Bool) -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	private var headingText: String {
		let trimmedTitle = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty { return trimmedTitle }
		let name = request.extensionName.trimmingCharacters(in: .whitespacesAndNewlines)
		return name.isEmpty ? "Remove extension?" : "Remove \u{201C}\(name)\u{201D}?"
	}

	private var acceptTitle: String {
		let trimmed = request.acceptLabel.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? "Remove" : trimmed
	}

	private var cancelTitle: String {
		let trimmed = request.cancelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? "Cancel" : trimmed
	}

	var body: some View {
		ArcModalCard(width: 420, onBackdropCancel: onCancel) {
			VStack(alignment: .leading, spacing: 16) {
				HStack(spacing: 12) {
					ExtensionIconBadgeView(iconPNGData: request.iconPNGData, size: 42, isDark: isDark)

					Text(headingText)
						.font(.system(size: 17, weight: .bold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}

				if !request.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
					Text(request.message)
						.font(.system(size: 13))
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}

				if request.showCheckbox {
					Toggle(isOn: $state.isCheckboxChecked) {
						Text(request.checkboxLabel.isEmpty ? "Report abuse" : request.checkboxLabel)
							.font(.system(size: 12.5))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					}
					.toggleStyle(.checkbox)
				}

				HStack(spacing: 10) {
					Spacer(minLength: 0)

					ArcModalButton(
						title: cancelTitle,
						role: .secondary,
						keycap: .escape,
						accessibilityID: "extensionUninstallCancelButton",
						action: onCancel
					)

					ArcModalButton(
						title: acceptTitle,
						role: .destructive,
						keycap: .returnKey,
						accessibilityID: "extensionUninstallAcceptButton",
						action: { onAccept(request.showCheckbox && state.isCheckboxChecked) }
					)
				}
				.padding(.top, 4)
			}
		}
	}
}

// MARK: - Arc Extension Blocked / Friction Notice Modal

struct ExtensionNoticePromptModalView: View {
	let request: SDKExtensionPromptRequest
	@ObservedObject var delayGuard: ExtensionPromptDelayGuard
	let onAccept: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }
	private var isBlockedOnly: Bool { request.kind == .blocked }

	var body: some View {
		ArcModalCard(width: 430, onBackdropCancel: onCancel) {
			VStack(alignment: .leading, spacing: 16) {
				HStack(spacing: 12) {
					if !request.iconPNGData.isEmpty {
						ExtensionIconBadgeView(iconPNGData: request.iconPNGData, size: 40, isDark: isDark)
					} else {
						Image(systemName: isBlockedOnly ? "hand.raised.fill" : "exclamationmark.shield.fill")
							.font(.system(size: 22, weight: .semibold))
							.foregroundColor(.orange)
							.frame(width: 40, height: 40)
					}

					Text(request.title.isEmpty ? (isBlockedOnly ? "Extension Blocked" : "Extension Warning") : request.title)
						.font(.system(size: 17, weight: .bold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}

				if !request.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
					Text(request.message)
						.font(.system(size: 13))
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}

				HStack(spacing: 10) {
					Spacer(minLength: 0)

					if isBlockedOnly {
						ArcModalButton(
							title: request.cancelLabel.isEmpty ? "Close" : request.cancelLabel,
							role: .primary,
							keycap: .escape,
							accessibilityID: "extensionBlockedCloseButton",
							action: onCancel
						)
					} else {
						ArcModalButton(
							title: request.cancelLabel.isEmpty ? "Cancel" : request.cancelLabel,
							role: .secondary,
							keycap: .escape,
							accessibilityID: "extensionFrictionCancelButton",
							action: onCancel
						)

						ArcModalButton(
							title: request.acceptLabel.isEmpty ? "Continue" : request.acceptLabel,
							role: .primary,
							keycap: .returnKey,
							isEnabled: delayGuard.isAcceptEnabled,
							accessibilityID: "extensionFrictionAcceptButton",
							action: onAccept
						)
					}
				}
				.padding(.top, 4)
			}
		}
	}
}

// MARK: - Arc Extension Reload-Page Prompt Modal

struct ExtensionReloadPageModalView: View {
	let info: ExtensionReloadPromptInfo
	let onReload: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		ArcModalCard(width: 420, onBackdropCancel: onCancel) {
			VStack(alignment: .leading, spacing: 16) {
				HStack(spacing: 12) {
					ExtensionIconBadgeView(iconPNGData: info.iconPNGData, size: 42, isDark: isDark)

					Text("Reload \u{201C}\(info.pageHost)\u{201D} to apply extension changes?")
						.font(.system(size: 16.5, weight: .bold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.fixedSize(horizontal: false, vertical: true)
				}

				Text("Site access settings for \u{201C}\(info.extensionName)\u{201D} were updated. Reload this page for the changes to take effect.")
					.font(.system(size: 13))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.fixedSize(horizontal: false, vertical: true)

				HStack(spacing: 10) {
					Spacer(minLength: 0)

					ArcModalButton(
						title: "Later",
						role: .secondary,
						keycap: .escape,
						accessibilityID: "extensionReloadCancelButton",
						action: onCancel
					)

					ArcModalButton(
						title: "Reload Page",
						role: .primary,
						keycap: .returnKey,
						accessibilityID: "extensionReloadConfirmButton",
						action: onReload
					)
				}
				.padding(.top, 4)
			}
		}
	}
}
