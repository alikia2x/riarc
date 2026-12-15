import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	static let topPadding: CGFloat = 10
	static let bottomPadding: CGFloat = 10
	static let toolbarRowHeight: CGFloat = 24
	static let toolbarHorizontalPadding: CGFloat = 10
	static let trafficLightClearanceWidth: CGFloat = 68
	static let navControlsSpacing: CGFloat = 8
	static let toolbarButtonSize: CGFloat = 28
	static let toolbarButtonCornerRadius: CGFloat = 7
	static let toolbarButtonVisualOverflow: CGFloat = (toolbarButtonSize - toolbarRowHeight) / 2
	static let sidebarToggleSymbolSize: CGFloat = 14
	static let toolbarToURLBarSpacing: CGFloat = 16
	static let urlBarHeight: CGFloat = 36
	static let urlBarCornerRadius: CGFloat = 12
	static let urlBarHorizontalPadding: CGFloat = 10
	static let urlBarTopOffset: CGFloat = topPadding + toolbarRowHeight + toolbarToURLBarSpacing
	static let height: CGFloat = urlBarTopOffset + urlBarHeight + bottomPadding
	static let creatingSpaceHeight: CGFloat = topPadding + toolbarRowHeight + bottomPadding

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false
	@State private var showingSiteControls = false

	static func isBlankOrEmptyURL(_ rawURL: String) -> Bool {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}

	static func displayHost(for rawURL: String) -> String {
		guard !isBlankOrEmptyURL(rawURL) else { return "Search or Enter URL..." }
		if let host = URL(string: rawURL)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return rawURL
	}

	static func displayLocation(for rawURL: String, showFullURL: Bool) -> String {
		guard !isBlankOrEmptyURL(rawURL) else { return "Search or Enter URL..." }
		if showFullURL {
			return rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		}
		return displayHost(for: rawURL)
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var isEmptyLocation: Bool {
		Self.isBlankOrEmptyURL(model.snapshot.locationURL)
	}

	private var location: String {
		Self.displayLocation(for: model.snapshot.locationURL, showFullURL: model.snapshot.showFullURLInToolbar)
	}

	private var showZoomPill: Bool {
		!isEmptyLocation && abs(model.snapshot.zoomFactor - 1.0) > 0.01
	}

	private var zoomLabel: String {
		"\(Int((model.snapshot.zoomFactor * 100).rounded()))%"
	}

	private var isPopoverDark: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		return SidebarPopoverAppearance.isDark(for: activeTheme, systemColorScheme: sys)
	}

	var body: some View {
		VStack(spacing: Self.toolbarToURLBarSpacing) {
			HStack(spacing: 0) {
				Color.clear.frame(width: Self.trafficLightClearanceWidth, height: Self.toolbarRowHeight)
				control(
					"sidebar.left",
					command: .toggleSidebar,
					isActive: model.isSidebarPinned,
					activeFill: colors.isDark
						? NSColor.white.withAlphaComponent(0.11)
						: NSColor.black.withAlphaComponent(0.08),
					arcTooltip: ArcTooltipContent.action(
						model.isSidebarPinned ? "Hide Sidebar" : "Pin Sidebar",
						commandID: "toggleSidebar",
						fallbackCommand: .toggleSidebar
					)
				)
				.padding(.horizontal, -Self.toolbarButtonVisualOverflow)
				Spacer(minLength: 2)
				if !model.snapshot.isActiveTabInSplitView {
					HStack(spacing: Self.navControlsSpacing) {
						SidebarNavigationHistoryButton(
							direction: .back,
							enabled: model.snapshot.canGoBack,
							foreground: colors.toolbarIcon,
							hoverFill: colors.hover,
							isDarkSurface: isPopoverDark,
							cornerRadius: Self.toolbarButtonCornerRadius,
							navigationStackProvider: { model.navigationStack() },
							faviconProvider: { url in model.cachedFavicon(forURL: url) },
							onPrimaryClick: { model.perform(.back()) },
							onSelectHistoryIndex: { index in model.goToNavigationIndex(index) }
						)
						.frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
						.padding(.horizontal, -Self.toolbarButtonVisualOverflow)

						SidebarNavigationHistoryButton(
							direction: .forward,
							enabled: model.snapshot.canGoForward,
							foreground: colors.toolbarIcon,
							hoverFill: colors.hover,
							isDarkSurface: isPopoverDark,
							cornerRadius: Self.toolbarButtonCornerRadius,
							navigationStackProvider: { model.navigationStack() },
							faviconProvider: { url in model.cachedFavicon(forURL: url) },
							onPrimaryClick: { model.perform(.forward()) },
							onSelectHistoryIndex: { index in model.goToNavigationIndex(index) }
						)
						.frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
						.padding(.horizontal, -Self.toolbarButtonVisualOverflow)

						HStack(spacing: 0) {
							control(model.snapshot.isLoading ? "xmark" : "arrow.clockwise",
							        command: model.snapshot.isLoading ? .stop() : .reload(),
							        enabled: model.snapshot.hasActiveLiveTab,
							        arcTooltip: model.snapshot.isLoading
							            ? ArcTooltipContent.action("Stop loading", fallbackCommand: .stop())
							            : ArcTooltipContent.action("Reload this page", commandID: "reload"))
								.padding(.leading, -Self.toolbarButtonVisualOverflow)
								.padding(.trailing, model.snapshot.isDeveloperModeEnabled ? 0 : -Self.toolbarButtonVisualOverflow)

							if model.snapshot.isDeveloperModeEnabled {
								DeveloperReloadDropdownButton(
									enabled: model.snapshot.hasActiveLiveTab,
									foreground: colors.toolbarIcon,
									hoverFill: colors.hover,
									onReload: { model.perform(.reload()) },
									onHardReload: { model.perform(.reloadIgnoringCache()) },
									onEmptyCacheAndHardReload: { model.emptyCacheAndHardReload() }
								)
								.frame(width: 13, height: Self.toolbarButtonSize)
							}
						}
					}
				}
			}
			.frame(height: Self.toolbarRowHeight)
			.padding(.horizontal, Self.toolbarHorizontalPadding)

			if !model.isCreatingSpace {
				HStack(spacing: 4) {
					Button {
						model.openInlineURLBar()
					} label: {
						HStack(spacing: 6) {
							if isEmptyLocation {
								Image(systemName: "magnifyingglass")
									.font(.system(size: 11.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.placeholder))
							}
							Text(location)
								.font(.system(size: 12.5))
								.foregroundColor(Color(nsColor: isEmptyLocation ? colors.placeholder : colors.text))
								.lineLimit(1)
								.truncationMode(.tail)
							Spacer(minLength: 0)
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.contentShape(Rectangle())
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.accessibilityLabel(Text("Address: " + location))
					.help(isEmptyLocation ? "Search or Enter URL" : model.snapshot.locationURL)

					if showZoomPill {
						Button {
							model.resetZoom()
						} label: {
							Text(zoomLabel)
								.font(.system(size: 10.5, weight: .medium))
								.foregroundColor(Color(nsColor: colors.secondaryText))
								.padding(.horizontal, 5)
								.padding(.vertical, 2)
								.background(
									Capsule()
										.fill(Color(nsColor: colors.hover))
								)
						}
						.buttonStyle(PlainButtonStyle())
						.focusable(false)
						.help("Reset Zoom to 100%")
						.accessibilityLabel(Text("Zoom \(zoomLabel)"))
					}

					if !isEmptyLocation {
						HStack(spacing: 3) {
							URLBarTrailingIconButton(
								help: "Copy Clean URL",
								accessibilityLabel: "Copy Clean URL",
								isActive: false,
								hoverFill: colors.hover,
								activeFill: colors.selected,
								action: { model.copyCleanURL() }
							) {
								Image(systemName: "link")
									.font(.system(size: 12, weight: .medium))
									.foregroundColor(Color(nsColor: colors.secondaryText))
							}

							URLBarTrailingIconButton(
								help: "Site Controls",
								accessibilityLabel: "Site Controls",
								isActive: showingSiteControls,
								hoverFill: colors.hover,
								activeFill: colors.selected,
								action: { showingSiteControls = true }
							) {
								ArcSiteControlsIconView(
									foreground: Color(nsColor: showingSiteControls ? colors.text : colors.secondaryText)
								)
							}
							.background(
								SiteControlsAnchorBridge { anchor in
									model.siteControlsAnchorView = anchor
								}
							)
							.popover(isPresented: $showingSiteControls, arrowEdge: .bottom) {
								SidebarSiteControlsView(model: model, isPresented: $showingSiteControls)
									.sidebarPopoverAppearance(for: activeTheme)
							}
						}
					}
				}
				.padding(.horizontal, 10)
				.frame(height: Self.urlBarHeight)
				.frame(maxWidth: .infinity)
				.background(RoundedRectangle(cornerRadius: Self.urlBarCornerRadius).fill(Color(nsColor: locationHovered ? colors.locationHover : colors.location)))
				.clipShape(RoundedRectangle(cornerRadius: Self.urlBarCornerRadius))
				.onHover { locationHovered = $0 }
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: locationHovered)
				.padding(.horizontal, Self.urlBarHorizontalPadding)
			}
		}
		.padding(.top, Self.topPadding)
		.padding(.bottom, Self.bottomPadding)
		.frame(height: model.isCreatingSpace ? Self.creatingSpaceHeight : Self.height)
		.contentShape(Rectangle())
		.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarHeaderFavoritesTriggerDropDelegate(model: model))
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingSiteControls = false
			NavigationHistoryPreviewController.shared.hideImmediately()
		}
		.onValueChange(of: model.snapshot.activeItemID) { _ in
			NavigationHistoryPreviewController.shared.hideImmediately()
		}
		.onValueChange(of: model.snapshot.locationURL) { _ in
			NavigationHistoryPreviewController.shared.hideImmediately()
		}
	}

	private func control(
		_ symbol: String,
		command: BrowserCommand,
		enabled: Bool = true,
		isActive: Bool = false,
		activeFill: NSColor? = nil,
		arcTooltip: ArcTooltipContent? = nil
	) -> some View {
		SidebarIconButton(
			symbol: symbol,
			label: command.title,
			foreground: colors.toolbarIcon,
			hoverFill: colors.hover,
			symbolSize: symbol == "sidebar.left" ? Self.sidebarToggleSymbolSize : 14,
			buttonSize: Self.toolbarButtonSize,
			cornerRadius: Self.toolbarButtonCornerRadius,
			enabled: enabled,
			isActive: isActive,
			activeFill: activeFill,
			arcTooltip: arcTooltip
		) { model.perform(command) }
	}
}

private struct SidebarHeaderFavoritesTriggerDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.isDraggedItemTab && (model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType]))
	}

	func dropEntered(info: DropInfo) {
		model.favoritesHeaderDragChanged(active: true)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard model.isDraggedItemTab else { return DropProposal(operation: .forbidden) }
		model.favoritesHeaderDragChanged(active: true)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.favoritesHeaderDragChanged(active: false)
	}

	func performDrop(info: DropInfo) -> Bool {
		guard model.isDraggedItemTab else { return false }
		let target = model.targetForFavoritesHeaderDrop()
		return model.acceptInProcessDrop(info: info, target: target)
	}
}

private struct URLBarTrailingIconButton<Icon: View>: View {
	let help: String
	let accessibilityLabel: String
	let isActive: Bool
	let hoverFill: NSColor
	let activeFill: NSColor
	let action: () -> Void
	@ViewBuilder let icon: () -> Icon
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			icon()
				.frame(width: 22, height: 22)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color(nsColor: isActive ? activeFill : (hovered ? hoverFill : .clear)))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.help(help)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}
