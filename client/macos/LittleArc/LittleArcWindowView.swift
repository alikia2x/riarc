import AppKit
import SwiftUI

struct LittleArcSpaceOption: Identifiable, Equatable {
	let id: UUID
	let profileID: UUID
	let name: String
	let profileName: String
	let iconName: String
	let theme: SpaceTheme
	let showProfileName: Bool
}

final class LittleArcWindowModel: ObservableObject {
	@Published var urlString: String = ""
	@Published var title: String = ""
	@Published var isLoading: Bool = false
	@Published var loadProgress: Double = 0.0
	@Published var canGoBack: Bool = false
	@Published var canGoForward: Bool = false
	@Published var favicon: NSImage? = nil
	@Published var isEditingURL: Bool = false
	@Published var draftURL: String = ""
	@Published var didJustCopyLink: Bool = false
	@Published var availableSpaces: [LittleArcSpaceOption] = []
	@Published var targetSpaceID: UUID? = nil

	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onStop: (() -> Void)?
	var onCopyURL: (() -> Void)?
	var onSubmitURL: ((String) -> Void)?
	var onPromoteToSpace: ((UUID?) -> Void)?
	var onCancelEmptyOrClose: (() -> Void)?

	private var copyFeedbackWorkItem: DispatchWorkItem?

	var isBlankPage: Bool {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}

	var targetSpace: LittleArcSpaceOption? {
		if let targetSpaceID,
		   let match = availableSpaces.first(where: { $0.id == targetSpaceID }) {
			return match
		}
		return availableSpaces.first
	}

	var openInSpaceLabel: String {
		if let space = targetSpace {
			return "Open in \(space.name)"
		}
		return "Open in RiArc"
	}

	var displayHost: String {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else {
			return ""
		}
		if let host = URL(string: trimmed)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return trimmed
	}

	var displaySecondaryTitle: String? {
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		let host = displayHost
		guard !trimmedTitle.isEmpty,
		      trimmedTitle.lowercased() != "about:blank",
		      trimmedTitle != host,
		      trimmedTitle != urlString else {
			return nil
		}
		return trimmedTitle
	}

	func beginEditingURL() {
		draftURL = isBlankPage ? "" : urlString
		isEditingURL = true
	}

	func cancelEditingURL() {
		isEditingURL = false
		draftURL = isBlankPage ? "" : urlString
	}

	func commitDraftURL() {
		let trimmed = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			if isBlankPage {
				onCancelEmptyOrClose?()
			} else {
				cancelEditingURL()
			}
			return
		}
		isEditingURL = false
		onSubmitURL?(trimmed)
	}

	func flashCopiedFeedback() {
		copyFeedbackWorkItem?.cancel()
		didJustCopyLink = true
		let workItem = DispatchWorkItem { [weak self] in
			self?.didJustCopyLink = false
		}
		copyFeedbackWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
	}
}

struct LittleArcTopBarView: View {
	static let height: CGFloat = 42
	static let trafficLightsReservedWidth: CGFloat = 74

	@ObservedObject var model: LittleArcWindowModel
	@Environment(\.colorScheme) private var colorScheme
	@FocusState private var isURLFieldFocused: Bool
	@State private var isURLPillHovered = false
	@State private var isPromoteHovered = false
	@State private var isPickerHovered = false

	private var isDark: Bool { colorScheme == .dark }

	static func accentNSColor(for theme: SpaceTheme) -> NSColor {
		guard let first = theme.colors.first else { return .controlAccentColor }
		return NSColor(srgbRed: first.red, green: first.green, blue: first.blue, alpha: first.alpha)
	}

	private var barBackground: Color {
		if let spaceTheme = model.targetSpace?.theme {
			let base = Self.accentNSColor(for: spaceTheme)
			let blended = isDark
				? base.blended(withFraction: 0.86, of: NSColor(red: 0.13, green: 0.13, blue: 0.145, alpha: 1)) ?? base
				: base.blended(withFraction: 0.90, of: NSColor(red: 0.975, green: 0.975, blue: 0.982, alpha: 1)) ?? base
			return Color(nsColor: blended)
		}
		return isDark
			? Color(red: 0.145, green: 0.145, blue: 0.155)
			: Color(red: 0.965, green: 0.965, blue: 0.972)
	}

	private var primaryText: Color {
		isDark ? Color.white.opacity(0.92) : Color(white: 0.11)
	}

	private var secondaryText: Color {
		isDark ? Color.white.opacity(0.56) : Color(white: 0.42)
	}

	private var pillBackground: Color {
		if model.isEditingURL {
			return isDark ? Color.white.opacity(0.11) : Color.white
		}
		if isURLPillHovered {
			return isDark ? Color.white.opacity(0.095) : Color.black.opacity(0.055)
		}
		return isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.04)
	}

	private var pillBorder: Color {
		if model.isEditingURL {
			return Color.accentColor.opacity(0.65)
		}
		return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
	}

	private var promoteAccentColor: Color {
		if let theme = model.targetSpace?.theme {
			let color = Self.accentNSColor(for: theme)
			if isDark {
				let lifted = color.blended(withFraction: 0.25, of: .white) ?? color
				return Color(nsColor: lifted)
			}
			let deepened = color.blended(withFraction: 0.18, of: .black) ?? color
			return Color(nsColor: deepened)
		}
		return Color.accentColor
	}

	private var promoteFill: Color {
		if let theme = model.targetSpace?.theme {
			let base = Color(nsColor: Self.accentNSColor(for: theme))
			return base.opacity(isDark ? (isPromoteHovered ? 0.34 : 0.26) : (isPromoteHovered ? 0.20 : 0.14))
		}
		return Color.accentColor.opacity(isDark ? (isPromoteHovered ? 0.32 : 0.24) : (isPromoteHovered ? 0.18 : 0.13))
	}

	private var promoteBorder: Color {
		if let theme = model.targetSpace?.theme {
			return Color(nsColor: Self.accentNSColor(for: theme)).opacity(isDark ? 0.42 : 0.28)
		}
		return Color.accentColor.opacity(isDark ? 0.42 : 0.26)
	}

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			barBackground
				.overlay(WindowTitlebarDragArea())

			HStack(spacing: 8) {
				Color.clear
					.frame(width: Self.trafficLightsReservedWidth, height: 1)

				// Back / Forward / Reload navigation cluster
				HStack(spacing: 1) {
					LittleArcNavButton(
						symbol: "chevron.left",
						enabled: model.canGoBack,
						isDark: isDark,
						help: "Back"
					) {
						model.onBack?()
					}

					LittleArcNavButton(
						symbol: "chevron.right",
						enabled: model.canGoForward,
						isDark: isDark,
						help: "Forward"
					) {
						model.onForward?()
					}

					LittleArcNavButton(
						symbol: model.isLoading ? "xmark" : "arrow.clockwise",
						enabled: !model.isBlankPage,
						isDark: isDark,
						help: model.isLoading ? "Stop Loading" : "Reload Page"
					) {
						if model.isLoading {
							model.onStop?()
						} else {
							model.onReload?()
						}
					}
				}

				// Clean URL pill with inline edit & Copy Link
				urlPill
					.frame(maxWidth: .infinity)

				// Prominent "Open in <Space>" promotion control
				openInSpaceControl
			}
			.padding(.trailing, 10)
			.frame(height: Self.height)

			if model.isLoading && model.loadProgress < 1.0 {
				GeometryReader { proxy in
					Rectangle()
						.fill(promoteAccentColor.opacity(0.85))
						.frame(
							width: max(28, proxy.size.width * CGFloat(max(0.06, model.loadProgress))),
							height: 2
						)
				}
				.frame(height: 2)
			} else {
				Rectangle()
					.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08))
					.frame(height: 0.5)
			}
		}
		.frame(height: Self.height)
		.onChange(of: model.isEditingURL) { editing in
			if editing {
				isURLFieldFocused = true
			} else {
				isURLFieldFocused = false
			}
		}
	}

	private var urlPill: some View {
		HStack(spacing: 7) {
			if model.isEditingURL {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryText)

				TextField("Search or enter URL…", text: $model.draftURL)
					.textFieldStyle(.plain)
					.font(.system(size: 12.5))
					.foregroundColor(primaryText)
					.focused($isURLFieldFocused)
					.onSubmit {
						model.commitDraftURL()
					}
					.onExitCommand {
						if model.isBlankPage {
							model.onCancelEmptyOrClose?()
						} else {
							model.cancelEditingURL()
						}
					}

				if !model.draftURL.isEmpty {
					Button {
						model.draftURL = ""
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 11.5))
							.foregroundColor(secondaryText)
					}
					.buttonStyle(.plain)
				}
			} else {
				Button {
					model.beginEditingURL()
				} label: {
					HStack(spacing: 6) {
						if let favicon = model.favicon {
							Image(nsImage: favicon)
								.renderingMode(.original)
								.resizable()
								.scaledToFit()
								.frame(width: 14, height: 14)
								.clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
						} else {
							Image(systemName: model.isBlankPage ? "magnifyingglass" : "globe")
								.font(.system(size: 11.5, weight: .medium))
								.foregroundColor(secondaryText)
								.frame(width: 14, height: 14)
						}

						if model.isBlankPage {
							Text("Search or enter URL…")
								.font(.system(size: 12.5))
								.foregroundColor(secondaryText)
								.lineLimit(1)
						} else {
							Text(model.displayHost)
								.font(.system(size: 12.5, weight: .medium))
								.foregroundColor(primaryText)
								.lineLimit(1)
								.truncationMode(.tail)

							if let secondary = model.displaySecondaryTitle {
								Text("·")
									.font(.system(size: 11.5, weight: .medium))
									.foregroundColor(secondaryText.opacity(0.65))
								Text(secondary)
									.font(.system(size: 12))
									.foregroundColor(secondaryText)
									.lineLimit(1)
									.truncationMode(.tail)
							}
						}

						Spacer(minLength: 0)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.focusable(false)

				if !model.isBlankPage {
					Button {
						model.onCopyURL?()
					} label: {
						HStack(spacing: 4) {
							Image(systemName: model.didJustCopyLink ? "checkmark" : "link")
								.font(.system(size: 11, weight: .semibold))
							if model.didJustCopyLink {
								Text("Copied")
									.font(.system(size: 10.5, weight: .semibold))
							}
						}
						.foregroundColor(model.didJustCopyLink ? Color.green : secondaryText)
						.padding(.horizontal, model.didJustCopyLink ? 6 : 4)
						.frame(height: 20)
						.background(
							RoundedRectangle(cornerRadius: 5, style: .continuous)
								.fill(
									model.didJustCopyLink
										? Color.green.opacity(isDark ? 0.20 : 0.13)
										: (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
								)
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Copy Link (⇧⌘C)")
					.accessibilityLabel(Text("Copy Link"))
				}
			}
		}
		.padding(.horizontal, 9)
		.frame(height: 28)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(pillBackground)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.strokeBorder(pillBorder, lineWidth: model.isEditingURL ? 1.25 : 0.6)
		)
		.onHover { isURLPillHovered = $0 }
	}

	private var openInSpaceControl: some View {
		HStack(spacing: 0) {
			Button {
				model.onPromoteToSpace?(model.targetSpace?.id)
			} label: {
				HStack(spacing: 6) {
					if let space = model.targetSpace {
						let rawDot = Self.accentNSColor(for: space.theme)
						let dotColor = isDark ? (rawDot.blended(withFraction: 0.30, of: .white) ?? rawDot) : rawDot
						Circle()
							.fill(Color(nsColor: dotColor))
							.frame(width: 8, height: 8)
							.overlay(
								Circle()
									.strokeBorder(Color.white.opacity(isDark ? 0.35 : 0.55), lineWidth: 0.75)
							)
					} else {
						Image(systemName: "arrow.up.right.square")
							.font(.system(size: 11, weight: .semibold))
							.foregroundColor(promoteAccentColor)
					}

					Text(model.openInSpaceLabel)
						.font(.system(size: 12, weight: .semibold))
						.foregroundColor(primaryText)
						.lineLimit(1)

					Text("⌘O")
						.font(.system(size: 10.5, weight: .medium, design: .rounded))
						.foregroundColor(secondaryText)
						.padding(.horizontal, 4)
						.padding(.vertical, 1)
						.background(
							RoundedRectangle(cornerRadius: 4, style: .continuous)
								.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
						)
				}
				.padding(.leading, 9)
				.padding(.trailing, model.availableSpaces.count > 1 ? 7 : 9)
				.frame(height: 28)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { isPromoteHovered = $0 }
			.help("Open in \(model.targetSpace?.name ?? "RiArc") (⌘O)")

			if model.availableSpaces.count > 1 {
				Rectangle()
					.fill(promoteBorder)
					.frame(width: 0.75, height: 15)

				Menu {
					ForEach(model.availableSpaces) { space in
						Button {
							model.targetSpaceID = space.id
							model.onPromoteToSpace?(space.id)
						} label: {
							if space.showProfileName {
								Text("\(space.name) (\(space.profileName))")
							} else {
								Text(space.name)
							}
						}
					}
				} label: {
					Image(systemName: "chevron.down")
						.font(.system(size: 9.5, weight: .bold))
						.foregroundColor(secondaryText)
						.frame(width: 22, height: 28)
						.background(
							isPickerHovered
								? (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
								: Color.clear
						)
						.contentShape(Rectangle())
				}
				.menuStyle(.borderlessButton)
				.menuIndicator(.hidden)
				.fixedSize()
				.onHover { isPickerHovered = $0 }
				.help("Choose Space")
			}
		}
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(promoteFill)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.strokeBorder(promoteBorder, lineWidth: 0.75)
		)
		.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		.fixedSize()
	}
}

private struct LittleArcNavButton: View {
	let symbol: String
	let enabled: Bool
	let isDark: Bool
	let help: String
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(
					enabled
						? (isDark ? Color.white.opacity(hovered ? 0.95 : 0.76) : Color(white: hovered ? 0.10 : 0.30))
						: (isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.22))
				)
				.frame(width: 25, height: 25)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(
							enabled && hovered
								? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065))
								: Color.clear
						)
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.onHover { hovered = $0 }
		.help(help)
	}
}

struct LittleArcBlankStateView: View {
	@ObservedObject var model: LittleArcWindowModel
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		ZStack {
			(isDark ? Color(red: 0.115, green: 0.115, blue: 0.125) : Color(red: 0.985, green: 0.985, blue: 0.99))
				.ignoresSafeArea()

			VStack(spacing: 14) {
				ZStack {
					let badgeColor = model.targetSpace
						.map { Color(nsColor: LittleArcTopBarView.accentNSColor(for: $0.theme)) }
						?? Color.accentColor
					RoundedRectangle(cornerRadius: 14, style: .continuous)
						.fill(badgeColor.opacity(isDark ? 0.22 : 0.13))
						.frame(width: 52, height: 52)
					Image(systemName: "macwindow")
						.font(.system(size: 22, weight: .medium))
						.foregroundColor(badgeColor)
				}

				VStack(spacing: 5) {
					Text("Little Arc")
						.font(.system(size: 16, weight: .semibold))
						.foregroundColor(isDark ? Color.white.opacity(0.92) : Color(white: 0.12))

					Text("Browse quickly without cluttering your sidebar.")
						.font(.system(size: 12.5))
						.foregroundColor(isDark ? Color.white.opacity(0.56) : Color(white: 0.44))
				}

				HStack(spacing: 14) {
					shortcutHint(keys: "⌘O", label: model.openInSpaceLabel)
					shortcutHint(keys: "Esc", label: "Close")
				}
				.padding(.top, 4)
			}
			.padding(28)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private func shortcutHint(keys: String, label: String) -> some View {
		HStack(spacing: 6) {
			Text(keys)
				.font(.system(size: 11, weight: .semibold, design: .rounded))
				.foregroundColor(isDark ? Color.white.opacity(0.75) : Color(white: 0.28))
				.padding(.horizontal, 6)
				.padding(.vertical, 2)
				.background(
					RoundedRectangle(cornerRadius: 5, style: .continuous)
						.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
				)
			Text(label)
				.font(.system(size: 11.5))
				.foregroundColor(isDark ? Color.white.opacity(0.55) : Color(white: 0.45))
		}
	}
}
