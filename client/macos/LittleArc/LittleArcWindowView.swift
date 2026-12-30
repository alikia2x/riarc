import AppKit
import SwiftUI

enum LittleArcPromoteDestination: String, Equatable, Sendable {
	case today
	case pinned
}

struct LittleArcSpaceOption: Identifiable, Equatable {
	let id: UUID
	let profileID: UUID
	let name: String
	let profileName: String
	let iconName: String
	let theme: SpaceTheme
	let showProfileName: Bool
}

struct LittleArcDownloadItem: Identifiable, Equatable {
	let id: UUID
	let filename: String
	let statusText: String
	let progress: Double?
	let isComplete: Bool
	let isFailed: Bool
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
	@Published var showingMovePopover: Bool = false
	@Published var showingExtensionsPopover: Bool = false
	@Published var showingProfilePopover: Bool = false
	@Published var moveSearchQuery: String = ""
	@Published var moveDestination: LittleArcPromoteDestination = .today
	@Published var downloads: [LittleArcDownloadItem] = []

	weak var extensionsState: ExtensionsViewState?

	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onStop: (() -> Void)?
	var onCopyURL: (() -> Void)?
	var onSubmitURL: ((String) -> Void)?
	var onPromoteToSpace: ((UUID?) -> Void)?
	var onPromoteToSpaceWithDestination: ((UUID?, LittleArcPromoteDestination) -> Void)?
	var onSelectProfileSpace: ((UUID) -> Void)?
	var onOpenDownload: ((UUID) -> Void)?
	var onRevealDownload: ((UUID) -> Void)?
	var onDismissDownload: ((UUID) -> Void)?
	var onCancelEmptyOrClose: (() -> Void)?

	private var copyFeedbackWorkItem: DispatchWorkItem?

	var hasAnyOpenPopover: Bool {
		showingMovePopover || showingExtensionsPopover || showingProfilePopover
	}

	func dismissAllPopovers() {
		showingMovePopover = false
		showingExtensionsPopover = false
		showingProfilePopover = false
	}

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

	var distinctProfileSpaces: [LittleArcSpaceOption] {
		var seen = Set<UUID>()
		var result: [LittleArcSpaceOption] = []
		for space in availableSpaces {
			if seen.insert(space.profileID).inserted {
				result.append(space)
			}
		}
		return result
	}

	var filteredSpaces: [LittleArcSpaceOption] {
		let trimmed = moveSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return availableSpaces }
		return availableSpaces.filter {
			$0.name.lowercased().contains(trimmed) || $0.profileName.lowercased().contains(trimmed)
		}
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

	func promote(to spaceID: UUID?, destination: LittleArcPromoteDestination? = nil) {
		let resolvedDest = destination ?? moveDestination
		showingMovePopover = false
		if let onPromoteToSpaceWithDestination {
			onPromoteToSpaceWithDestination(spaceID, resolvedDest)
		} else {
			onPromoteToSpace?(spaceID)
		}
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
	static let height: CGFloat = 44
	static var trafficLightsReservedWidth: CGFloat {
		SidebarHeaderView.trafficLightClearanceWidth
	}

	@ObservedObject var model: LittleArcWindowModel
	@Environment(\.colorScheme) private var colorScheme
	@FocusState private var isURLFieldFocused: Bool
	@State private var isURLPillHovered = false
	@State private var isPromoteHovered = false
	@State private var isPickerHovered = false
	@State private var isProfileHovered = false
	@State private var isExtensionsHovered = false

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

	// Arc ARC_LittleBrowser pill colors: 0.06/0.10 rest, 0.10/0.15 hover (light/dark).
	private var pillBackground: Color {
		if model.isEditingURL {
			return isDark ? Color.white.opacity(0.15) : Color.white
		}
		if isURLPillHovered {
			return isDark ? Color.white.opacity(0.15) : Color.black.opacity(0.10)
		}
		return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
	}

	private var pillBorder: Color {
		if model.isEditingURL {
			return Color.accentColor.opacity(0.65)
		}
		return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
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

				// Arc minimal Little Browser toolbar keeps Back only (Forward/Reload via ⌘[/⌘]/⌘R).
				LittleArcNavButton(
					symbol: "chevron.left",
					enabled: model.canGoBack,
					isDark: isDark,
					help: "Back (⌘[)"
				) {
					model.onBack?()
				}

				// Clickable Profile / Space pill ("Change profile") — hidden when blank to avoid cramping compact launch width.
				if !model.isBlankPage, let space = model.targetSpace {
					profilePill(for: space)
						.fixedSize()
				}

				// Clean URL pill with inline edit & Copy Link
				urlPill
					.frame(minWidth: 120, maxWidth: .infinity)
					.layoutPriority(1)

				// Extensions button — hidden when blank (no loaded page).
				if !model.isBlankPage {
					extensionsButton
				}

				// Prominent "Open in <Space>" control + searchable Move-to-Space popover
				openInSpaceControl
			}
			.padding(.trailing, 12)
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
		.onAppear {
			if model.isEditingURL {
				isURLFieldFocused = true
				DispatchQueue.main.async {
					if model.isEditingURL {
						isURLFieldFocused = true
					}
				}
			}
		}
		.onChange(of: model.isEditingURL) { _, editing in
			isURLFieldFocused = editing
		}
	}

	private func profilePill(for space: LittleArcSpaceOption) -> some View {
		let rawDot = Self.accentNSColor(for: space.theme)
		let dotColor = isDark ? (rawDot.blended(withFraction: 0.30, of: .white) ?? rawDot) : rawDot

		return Button {
			model.showingProfilePopover.toggle()
		} label: {
			HStack(spacing: 5) {
				Circle()
					.fill(Color(nsColor: dotColor))
					.frame(width: 7, height: 7)
				Text(space.profileName)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(primaryText.opacity(0.86))
					.lineLimit(1)
			}
			.padding(.horizontal, 9)
			.frame(height: 28)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(
						isDark
							? Color.white.opacity(isProfileHovered || model.showingProfilePopover ? 0.14 : 0.08)
							: Color.black.opacity(isProfileHovered || model.showingProfilePopover ? 0.09 : 0.05)
					)
			)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { isProfileHovered = $0 }
		.help("Change profile")
		.accessibilityLabel(Text("Change profile, current \(space.profileName)"))
		.popover(isPresented: $model.showingProfilePopover, arrowEdge: .bottom) {
			VStack(alignment: .leading, spacing: 2) {
				Text("Profiles")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(.secondary)
					.padding(.horizontal, 8)
					.padding(.top, 4)
					.padding(.bottom, 2)

				ForEach(model.distinctProfileSpaces) { option in
					let isCurrent = option.profileID == space.profileID
					let optionColor = Color(nsColor: Self.accentNSColor(for: option.theme))
					Button {
						model.targetSpaceID = option.id
						model.onSelectProfileSpace?(option.id)
						model.showingProfilePopover = false
					} label: {
						HStack(spacing: 8) {
							Circle()
								.fill(optionColor)
								.frame(width: 8, height: 8)
							Text(option.profileName)
								.font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
								.foregroundColor(.primary)
							Spacer(minLength: 8)
							if isCurrent {
								Image(systemName: "checkmark")
									.font(.system(size: 10.5, weight: .bold))
									.foregroundColor(.accentColor)
							}
						}
						.padding(.horizontal, 8)
						.padding(.vertical, 6)
						.background(
							RoundedRectangle(cornerRadius: 6, style: .continuous)
								.fill(isCurrent ? Color.primary.opacity(isDark ? 0.12 : 0.07) : .clear)
						)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.focusable(false)
				}
			}
			.padding(6)
			.frame(width: 200)
		}
	}

	private var extensionsButton: some View {
		Button {
			model.showingExtensionsPopover.toggle()
		} label: {
			Image(systemName: "puzzlepiece.extension")
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(
					isDark
						? Color.white.opacity(isExtensionsHovered || model.showingExtensionsPopover ? 0.95 : 0.72)
						: Color(white: isExtensionsHovered || model.showingExtensionsPopover ? 0.10 : 0.30)
				)
				.frame(width: 28, height: 28)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(
							isExtensionsHovered || model.showingExtensionsPopover
								? (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.075))
								: Color.clear
						)
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { isExtensionsHovered = $0 }
		.help("Extensions")
		.accessibilityLabel(Text("Extensions"))
		.popover(isPresented: $model.showingExtensionsPopover, arrowEdge: .bottom) {
			LittleArcExtensionsPopoverView(model: model, isDark: isDark)
		}
	}

	private var urlPill: some View {
		HStack(spacing: 7) {
			if model.isEditingURL {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryText)

				TextField("Search or Enter URL", text: $model.draftURL)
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
							Text("Search or Enter URL")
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
		.padding(.horizontal, 10)
		.frame(height: 30)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(pillBackground)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.strokeBorder(pillBorder, lineWidth: model.isEditingURL ? 1.25 : 0.5)
		)
		.onHover { isURLPillHovered = $0 }
	}

	private var openInSpaceControl: some View {
		HStack(spacing: 0) {
			Button {
				model.promote(to: model.targetSpace?.id, destination: .today)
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
				.padding(.leading, 10)
				.padding(.trailing, 8)
				.frame(height: 30)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { isPromoteHovered = $0 }
			.help("Open in \(model.targetSpace?.name ?? "RiArc") (⌘O)")

			Rectangle()
				.fill(promoteBorder)
				.frame(width: 0.75, height: 15)

			Button {
				model.moveSearchQuery = ""
				model.showingMovePopover.toggle()
			} label: {
				Image(systemName: "chevron.down")
					.font(.system(size: 9.5, weight: .bold))
					.foregroundColor(secondaryText)
					.frame(width: 24, height: 30)
					.background(
						isPickerHovered || model.showingMovePopover
							? (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
							: Color.clear
					)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { isPickerHovered = $0 }
			.help("Move to Space")
			.accessibilityLabel(Text("Move to Space"))
			.popover(isPresented: $model.showingMovePopover, arrowEdge: .bottom) {
				LittleArcMoveMenuPopover(model: model, isDark: isDark)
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

struct LittleArcMoveMenuPopover: View {
	@ObservedObject var model: LittleArcWindowModel
	let isDark: Bool
	@FocusState private var searchFocused: Bool
	@State private var hoveredSpaceID: UUID?

	private var inputFill: Color {
		isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			// Search input
			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(.secondary)
				TextField("Search Spaces", text: $model.moveSearchQuery)
					.textFieldStyle(.plain)
					.font(.system(size: 12.5))
					.focused($searchFocused)
				if !model.moveSearchQuery.isEmpty {
					Button {
						model.moveSearchQuery = ""
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 11))
							.foregroundColor(.secondary)
					}
					.buttonStyle(.plain)
				}
			}
			.padding(.horizontal, 8)
			.frame(height: 28)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(inputFill)
			)

			// Explicit Move to Today / Move to Pinned selector
			HStack(spacing: 6) {
				destinationButton(.today, title: "Move to Today", symbol: "sun.max")
				destinationButton(.pinned, title: "Move to Pinned", symbol: "pin")
			}

			Divider()
				.opacity(0.6)

			// Space list with icons & theme colors
			ScrollView {
				spaceListContent
			}
			.frame(height: min(220, max(44, CGFloat(max(1, model.filteredSpaces.count)) * 40)))
		}
		.padding(10)
		.frame(width: 268)
		.onAppear {
			searchFocused = true
		}
	}

	private var spaceListContent: some View {
		VStack(alignment: .leading, spacing: 2) {
			if model.filteredSpaces.isEmpty {
				Text("No matching Spaces")
					.font(.system(size: 12))
					.foregroundColor(.secondary)
					.frame(maxWidth: .infinity, alignment: .center)
					.padding(.vertical, 10)
			} else {
				ForEach(model.filteredSpaces) { space in
					let isHovered = hoveredSpaceID == space.id
					let isSelected = model.targetSpaceID == space.id
					let dotColor = Color(nsColor: LittleArcTopBarView.accentNSColor(for: space.theme))
					Button {
						model.targetSpaceID = space.id
						model.promote(to: space.id, destination: model.moveDestination)
					} label: {
						HStack(spacing: 9) {
							ZStack {
								RoundedRectangle(cornerRadius: 6, style: .continuous)
									.fill(dotColor.opacity(isDark ? 0.28 : 0.16))
									.frame(width: 24, height: 24)
								if space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
									Image(systemName: "circle.fill")
										.font(.system(size: 10, weight: .semibold))
										.foregroundColor(dotColor)
								} else {
									SidebarSpaceIconView(
										iconName: space.iconName,
										size: 13,
										weight: .semibold,
										color: dotColor
									)
								}
							}

							VStack(alignment: .leading, spacing: 1) {
								Text(space.name)
									.font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
									.foregroundColor(.primary)
									.lineLimit(1)
								if space.showProfileName {
									Text(space.profileName)
										.font(.system(size: 10.5))
										.foregroundColor(.secondary)
										.lineLimit(1)
								}
							}

							Spacer(minLength: 4)

							if isSelected {
								Text("Default")
									.font(.system(size: 10, weight: .medium))
									.foregroundColor(.secondary)
							}
						}
						.padding(.horizontal, 7)
						.padding(.vertical, 5)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(
									isHovered
										? Color.primary.opacity(isDark ? 0.13 : 0.08)
										: (isSelected ? Color.primary.opacity(isDark ? 0.07 : 0.04) : .clear)
								)
						)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { inside in
						if inside {
							hoveredSpaceID = space.id
						} else if hoveredSpaceID == space.id {
							hoveredSpaceID = nil
						}
					}
				}
			}
		}
	}

	private func destinationButton(_ dest: LittleArcPromoteDestination, title: String, symbol: String) -> some View {
		let isSelected = model.moveDestination == dest
		return Button {
			model.moveDestination = dest
		} label: {
			HStack(spacing: 4) {
				Image(systemName: symbol)
					.font(.system(size: 10.5, weight: .semibold))
				Text(title)
					.font(.system(size: 11, weight: .semibold))
					.lineLimit(1)
			}
			.foregroundColor(isSelected ? .white : .primary)
			.frame(maxWidth: .infinity)
			.frame(height: 26)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(isSelected ? Color.accentColor : Color.primary.opacity(isDark ? 0.09 : 0.055))
			)
		}
		.buttonStyle(.plain)
		.focusable(false)
	}
}

private struct LittleArcExtensionsPopoverView: View {
	@ObservedObject var model: LittleArcWindowModel
	let isDark: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Extensions")
				.font(.system(size: 12.5, weight: .semibold))
				.foregroundColor(.primary)

			if let state = model.extensionsState, !state.enabledExtensions.isEmpty {
				VStack(spacing: 3) {
					ForEach(state.enabledExtensions) { ext in
						Button {
							model.showingExtensionsPopover = false
							state.onInvokeAction?(ext.id, nil, nil, nil)
						} label: {
							HStack(spacing: 8) {
								ExtensionIconWithBadgeView(
									extensionInfo: ext,
									iconImage: state.iconImage(for: ext),
									iconSize: 16,
									fallbackColor: .primary
								)
								Text(ext.displayTitle)
									.font(.system(size: 12.5))
									.foregroundColor(.primary)
									.lineLimit(1)
								Spacer(minLength: 4)
							}
							.padding(.horizontal, 6)
							.padding(.vertical, 5)
							.background(
								RoundedRectangle(cornerRadius: 6, style: .continuous)
									.fill(Color.primary.opacity(isDark ? 0.06 : 0.03))
							)
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						.focusable(false)
					}
				}
			} else {
				Text("No active extensions")
					.font(.system(size: 12))
					.foregroundColor(.secondary)
					.padding(.vertical, 8)
			}
		}
		.padding(10)
		.frame(width: 224)
	}
}

/// Bottom downloads tray matching Arc's `LittleBrowserDownloadsTrayViewController` (250pt cards, 8pt radius, 10pt spacing).
struct LittleArcDownloadsTrayView: View {
	static let cardWidth: CGFloat = 250
	static let cardCornerRadius: CGFloat = 8
	static let cardSpacing: CGFloat = 10
	static let trayHeight: CGFloat = 64

	@ObservedObject var model: LittleArcWindowModel
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool { colorScheme == .dark }

	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: Self.cardSpacing) {
				ForEach(model.downloads) { item in
					LittleArcDownloadCard(
						item: item,
						isDark: isDark,
						onOpen: { model.onOpenDownload?(item.id) },
						onReveal: { model.onRevealDownload?(item.id) },
						onDismiss: { model.onDismissDownload?(item.id) }
					)
				}
			}
			.padding(.horizontal, 12)
			.padding(.vertical, 8)
		}
		.frame(height: Self.trayHeight)
		.background(isDark ? Color(red: 0.125, green: 0.125, blue: 0.135) : Color(red: 0.96, green: 0.96, blue: 0.97))
		.overlay(alignment: .top) {
			Rectangle()
				.fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08))
				.frame(height: 0.5)
		}
	}
}

private struct LittleArcDownloadCard: View {
	let item: LittleArcDownloadItem
	let isDark: Bool
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onDismiss: () -> Void
	@State private var hovered = false

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: item.isFailed ? "exclamationmark.triangle.fill" : (item.isComplete ? "doc.fill" : "arrow.down.circle.fill"))
				.font(.system(size: 16, weight: .medium))
				.foregroundColor(item.isFailed ? .orange : (item.isComplete ? .primary : .accentColor))
				.frame(width: 24, height: 24)

			VStack(alignment: .leading, spacing: 3) {
				Text(item.filename)
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(.primary)
					.lineLimit(1)
					.truncationMode(.middle)

				if let progress = item.progress, !item.isComplete, !item.isFailed {
					GeometryReader { geo in
						ZStack(alignment: .leading) {
							Capsule()
								.fill(Color.primary.opacity(isDark ? 0.16 : 0.10))
							Capsule()
								.fill(Color.accentColor)
								.frame(width: max(4, geo.size.width * CGFloat(min(1.0, max(0.0, progress)))))
						}
					}
					.frame(height: 3)
				} else {
					Text(item.statusText)
						.font(.system(size: 10.5))
						.foregroundColor(.secondary)
						.lineLimit(1)
				}
			}

			Spacer(minLength: 0)

			if item.isComplete {
				Button(action: onReveal) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 11, weight: .semibold))
						.foregroundColor(.secondary)
						.frame(width: 22, height: 22)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Reveal in Finder")
			}

			Button(action: onDismiss) {
				Image(systemName: "xmark")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 20, height: 20)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.help("Dismiss")
		}
		.padding(.horizontal, 10)
		.frame(width: LittleArcDownloadsTrayView.cardWidth, height: 48)
		.background(
			RoundedRectangle(cornerRadius: LittleArcDownloadsTrayView.cardCornerRadius, style: .continuous)
				.fill(
					isDark
						? Color.white.opacity(hovered ? 0.12 : 0.08)
						: Color.white.opacity(hovered ? 1.0 : 0.90)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: LittleArcDownloadsTrayView.cardCornerRadius, style: .continuous)
				.strokeBorder(
					isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09),
					lineWidth: 0.5
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: LittleArcDownloadsTrayView.cardCornerRadius, style: .continuous))
		.onHover { hovered = $0 }
		.onTapGesture {
			if item.isComplete {
				onOpen()
			}
		}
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
