import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	static let topPadding: CGFloat = 6.5
	static let bottomPadding: CGFloat = 6.5
	static let toolbarRowHeight: CGFloat = 28
	static let toolbarHorizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let trafficLightClearanceWidth: CGFloat = 70
	static var resolvedTrafficLightClearanceWidth: CGFloat {
		if #available(macOS 26.0, *) {
			return 76
		}
		return trafficLightClearanceWidth
	}
	static let navControlsSpacing: CGFloat = 8
	static var resolvedNavControlsSpacing: CGFloat {
		if #available(macOS 26.0, *) {
			return 6
		}
		return navControlsSpacing
	}
	static let toolbarButtonSize: CGFloat = 28
	static let toolbarButtonCornerRadius: CGFloat = 7
	static let toolbarButtonVisualOverflow: CGFloat = (toolbarButtonSize - toolbarRowHeight) / 2
	static let sidebarToggleSymbolSize: CGFloat = 15.5
	static let toolbarNavSymbolSize: CGFloat = 15
	static let toolbarToURLBarSpacing: CGFloat = 6.5
	static let urlBarHeight: CGFloat = 36
	static let urlBarCornerRadius: CGFloat = 12
	static let urlBarHorizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let urlBarLeadingPadding: CGFloat = 12
	static let urlBarTrailingPadding: CGFloat = 4
	static let urlBarFontSize: CGFloat = 13
	static let urlBarLinkIconSize: CGFloat = 16
	static let urlBarActionButtonSize: CGFloat = 28
	static let urlBarActionButtonCornerRadius: CGFloat = 8
	static let urlBarTopOffset: CGFloat = topPadding + toolbarRowHeight + toolbarToURLBarSpacing
	static let height: CGFloat = urlBarTopOffset + urlBarHeight + bottomPadding
	static let creatingSpaceHeight: CGFloat = topPadding + toolbarRowHeight + bottomPadding

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false
	@State private var showingSiteControls = false
	@State private var urlBarWidth: CGFloat = 240

	private var isCommandBarOpen: Bool {
		model.snapshot.commandBarFocusTarget != .none
	}

	private var showsURLBarTrailingButtons: Bool {
		SidebarViewModel.shouldShowURLBarTrailingButtons(
			isEmptyLocation: isEmptyLocation,
			isSidebarHovered: model.isSidebarHovered,
			isSiteControlsPresented: showingSiteControls || model.isSiteControlsPresented,
			isCommandBarOpen: isCommandBarOpen
		)
	}

	private var allowsHoverRevealAnimation: Bool {
		!reduceMotion && !model.isFrozenSnapshot
	}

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

	private var isPopoverDark: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		return SidebarPopoverAppearance.isDark(for: activeTheme, systemColorScheme: sys)
	}

	private var isInsecurePage: Bool {
		guard !isEmptyLocation, let info = model.snapshot.activeSecurityInfo else {
			return false
		}
		return info.state == .insecure || info.hasCertError
	}

	private var insecureIconColor: Color {
		isPopoverDark
			? Color(red: 0xF2 / 255.0, green: 0x5E / 255.0, blue: 0x6B / 255.0)
			: Color(red: 0xF5 / 255.0, green: 0x37 / 255.0, blue: 0x14 / 255.0)
	}

	var body: some View {
		VStack(spacing: Self.toolbarToURLBarSpacing) {
			HStack(spacing: 0) {
				Color.clear
					.frame(width: Self.resolvedTrafficLightClearanceWidth, height: Self.toolbarRowHeight)
					.overlay(WindowTitlebarDragArea())
				control(
					"sidebar.left",
					command: .toggleSidebar,
					arcTooltip: ArcTooltipContent.action(
						model.isSidebarPinned ? "Hide Sidebar" : "Pin Sidebar",
						commandID: "toggleSidebar",
						fallbackCommand: .toggleSidebar
					)
				)
				.padding(.horizontal, -Self.toolbarButtonVisualOverflow)
				WindowTitlebarDragArea()
					.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
				if !model.snapshot.isActiveTabInSplitView {
					HStack(spacing: Self.resolvedNavControlsSpacing) {
						SidebarNavigationHistoryButton(
							direction: .back,
							enabled: model.snapshot.canGoBack,
							foreground: colors.toolbarIcon,
							hoverFill: colors.hover,
							isDarkSurface: isPopoverDark,
							cornerRadius: Self.toolbarButtonCornerRadius,
							navigationStackProvider: { model.navigationStack() },
							faviconProvider: { url in model.cachedFavicon(forURL: url) },
							faviconAsyncProvider: { url, completion in model.requestFavicon(forURL: url, completion: completion) },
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
							faviconAsyncProvider: { url, completion in model.requestFavicon(forURL: url, completion: completion) },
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
				HStack(spacing: 0) {
					Button {
						model.openInlineURLBar()
					} label: {
						HStack(spacing: 6) {
							if isEmptyLocation {
								Image(systemName: "magnifyingglass")
									.font(.system(size: 12, weight: .regular))
									.foregroundColor(Color(nsColor: colors.placeholder))
							} else if isInsecurePage {
								Image(systemName: "lock.open.fill")
									.font(.system(size: 11.5, weight: .semibold))
									.foregroundColor(insecureIconColor)
									.accessibilityLabel(Text("Not Secure"))
							}
							Text(location)
								.font(.system(size: Self.urlBarFontSize, weight: .regular))
								.foregroundColor(Color(nsColor: isEmptyLocation ? colors.placeholder : colors.urlBarText))
								.lineLimit(1)
								.fixedSize(horizontal: true, vertical: false)
								.frame(maxWidth: .infinity, alignment: .leading)
								.clipped()
								.mask(
									GeometryReader { textProxy in
										let fadeWidth: CGFloat = isEmptyLocation ? 0 : min(20, textProxy.size.width * 0.25)
										let fadeStart = max(0, 1.0 - (fadeWidth / max(1, textProxy.size.width)))
										LinearGradient(
											stops: [
												.init(color: .black, location: 0.0),
												.init(color: .black, location: fadeStart),
												.init(color: isEmptyLocation ? .black : .clear, location: 1.0)
											],
											startPoint: .leading,
											endPoint: .trailing
										)
									}
								)
							Spacer(minLength: 0)
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.contentShape(Rectangle())
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.accessibilityLabel(Text("Address: " + location))

					if !isEmptyLocation {
						HStack(spacing: 2) {
							if let extensionsState = model.extensionsState {
								URLBarPinnedExtensionsView(
									extensionsState: extensionsState,
									availableWidth: urlBarWidth,
									trailingControlsWidth: Self.urlBarActionButtonSize * 2 + 4,
									isHidden: isCommandBarOpen,
									tabHandle: nil,
									hoverFill: colors.hover,
									activeFill: colors.selected,
									fallbackIconColor: colors.urlBarText,
									buttonSize: ExtensionURLBarLayout.sidebarButtonSize,
									spacing: ExtensionURLBarLayout.sidebarButtonSpacing,
									cornerRadius: Self.urlBarActionButtonCornerRadius,
									onRegisterAnchor: model.onRegisterExtensionAnchor
								)
							}

							HStack(spacing: 0) {
								URLBarTrailingIconButton(
									arcTooltip: ArcTooltipContent.action(
										"Copy URL",
										commandID: "copyCleanURL",
										fallbackCommand: .copyCleanURL
									),
									accessibilityLabel: "Copy Clean URL",
									isActive: false,
									isEnabled: showsURLBarTrailingButtons,
									hoverFill: colors.hover,
									activeFill: colors.selected,
									action: { model.copyCleanURL() }
								) {
									Image(systemName: "link")
										.font(.system(size: Self.urlBarLinkIconSize - 1.5, weight: .medium))
										.foregroundColor(Color(nsColor: colors.urlBarText))
										.frame(width: Self.urlBarLinkIconSize, height: Self.urlBarLinkIconSize)
								}

								URLBarTrailingIconButton(
									arcTooltip: ArcTooltipContent(title: "Site Controls"),
									accessibilityLabel: "Site Controls",
									isActive: showingSiteControls,
									isEnabled: showsURLBarTrailingButtons,
									hoverFill: colors.hover,
									activeFill: colors.selected,
									action: {
										model.prepareSiteControlsPresentation()
										showingSiteControls = true
									}
								) {
									ArcSiteControlsIconView(
										foreground: Color(nsColor: showingSiteControls ? colors.text : colors.urlBarText)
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
							.fixedSize()
							.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: showsURLBarTrailingButtons))
							.animation(
								allowsHoverRevealAnimation ? SidebarAppearance.hoverRevealAnimation() : nil,
								value: showsURLBarTrailingButtons
							)
							.allowsHitTesting(showsURLBarTrailingButtons)
							.accessibilityHidden(!showsURLBarTrailingButtons)
						}
						.fixedSize()
						.padding(.leading, 4)
					}
				}
				.padding(.leading, Self.urlBarLeadingPadding)
				.padding(.trailing, isEmptyLocation ? Self.urlBarLeadingPadding : Self.urlBarTrailingPadding)
				.frame(height: Self.urlBarHeight)
				.frame(maxWidth: .infinity)
				.background(
					GeometryReader { geometry in
						Color.clear
							.preference(key: URLBarWidthPreferenceKey.self, value: geometry.size.width)
					}
				)
				.onPreferenceChange(URLBarWidthPreferenceKey.self) { width in
					if width > 0 && abs(urlBarWidth - width) > 0.5 {
						urlBarWidth = width
					}
				}
				.background(RoundedRectangle(cornerRadius: Self.urlBarCornerRadius, style: .continuous).fill(Color(nsColor: locationHovered ? colors.locationHover : colors.location)))
				.clipShape(RoundedRectangle(cornerRadius: Self.urlBarCornerRadius, style: .continuous))
				.onHover { locationHovered = $0 }
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: locationHovered)
				.padding(.horizontal, Self.urlBarHorizontalPadding)
				.onValueChange(of: showingSiteControls) { presented in
					model.setSiteControlsPresented(presented)
				}
			}
		}
		.padding(.top, Self.topPadding)
		.padding(.bottom, Self.bottomPadding)
		.frame(height: model.isCreatingSpace ? Self.creatingSpaceHeight : Self.height)
		.overlay(alignment: .top) {
			VStack(spacing: 0) {
				WindowTitlebarDragArea()
					.frame(height: Self.topPadding)
				HStack(spacing: 0) {
					WindowTitlebarDragArea()
						.frame(width: Self.toolbarHorizontalPadding)
					Spacer(minLength: 0)
					WindowTitlebarDragArea()
						.frame(width: Self.toolbarHorizontalPadding)
				}
				.frame(height: Self.toolbarRowHeight)
				WindowTitlebarDragArea()
					.frame(height: model.isCreatingSpace ? Self.bottomPadding : Self.toolbarToURLBarSpacing)
			}
		}
		.animation(
			reduceMotion ? nil : SidebarCreateSpaceView.presentationAnimation(),
			value: model.isCreatingSpace
		)
		.contentShape(Rectangle())
		.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarHeaderFavoritesTriggerDropDelegate(model: model))
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingSiteControls = false
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
		.onValueChange(of: model.snapshot.activeItemID) { _ in
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
		.onValueChange(of: model.snapshot.locationURL) { _ in
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
	}

	private func control(
		_ symbol: String,
		command: BrowserCommand,
		enabled: Bool = true,
		arcTooltip: ArcTooltipContent? = nil
	) -> some View {
		SidebarIconButton(
			symbol: symbol,
			label: command.title,
			foreground: colors.toolbarIcon,
			hoverFill: colors.hover,
			symbolSize: symbol == "sidebar.left" ? Self.sidebarToggleSymbolSize : Self.toolbarNavSymbolSize,
			symbolWeight: symbol == "sidebar.left" ? .medium : .semibold,
			buttonSize: Self.toolbarButtonSize,
			cornerRadius: Self.toolbarButtonCornerRadius,
			enabled: enabled,
			arcTooltip: arcTooltip
		) { model.perform(command) }
	}
}

private struct URLBarWidthPreferenceKey: PreferenceKey {
	static var defaultValue: CGFloat = 240
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		let next = nextValue()
		if next > 0 {
			value = next
		}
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
	let arcTooltip: ArcTooltipContent
	let accessibilityLabel: String
	let isActive: Bool
	var isEnabled: Bool = true
	let hoverFill: NSColor
	let activeFill: NSColor
	let action: () -> Void
	@ViewBuilder let icon: () -> Icon
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			icon()
				.frame(
					width: SidebarHeaderView.urlBarActionButtonSize,
					height: SidebarHeaderView.urlBarActionButtonSize
				)
				.background(
					RoundedRectangle(cornerRadius: SidebarHeaderView.urlBarActionButtonCornerRadius, style: .continuous)
						.fill(Color(nsColor: isActive ? activeFill : (hovered && isEnabled ? hoverFill : .clear)))
				)
				.contentShape(
					RoundedRectangle(cornerRadius: SidebarHeaderView.urlBarActionButtonCornerRadius, style: .continuous)
				)
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = isEnabled && $0 }
		.arcHoverTransition(value: hovered)
		.onValueChange(of: isEnabled) { enabled in
			if !enabled && hovered {
				hovered = false
			}
		}
		.arcPillTooltip(arcTooltip, isHovered: hovered && isEnabled, enabled: isEnabled)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}
