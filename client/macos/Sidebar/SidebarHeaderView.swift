import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	static let topPadding: CGFloat = 8.5
	static let bottomPadding: CGFloat = 8.0
	static let toolbarRowHeight: CGFloat = 28
	static let toolbarHorizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let trafficLightClearanceWidth: CGFloat = 70
	static let navControlsSpacing: CGFloat = 2
	static let toolbarButtonSize: CGFloat = 28
	static let toolbarButtonCornerRadius: CGFloat = 7
	static let toolbarButtonVisualOverflow: CGFloat = (toolbarButtonSize - toolbarRowHeight) / 2
	static let sidebarToggleSymbolSize: CGFloat = 15.5
	static let toolbarNavSymbolSize: CGFloat = 15
	static let toolbarToURLBarSpacing: CGFloat = 8.0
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
	@State private var isNativeFullScreen = false
	@StateObject private var siteControlsPanel = SidebarSiteControlsPanelController()
	@State private var urlBarWidth: CGFloat = 240

	private var isCommandBarOpen: Bool {
		model.snapshot.commandBarFocusTarget != .none
	}

	private var showsURLBarTrailingButtons: Bool {
		SidebarViewModel.shouldShowURLBarTrailingButtons(
			isEmptyLocation: isEmptyLocation,
			isSidebarHovered: model.isSidebarHovered,
			isSiteControlsPresented: siteControlsPanel.isPresented || model.isSiteControlsPresented,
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
				if !isNativeFullScreen {
					Color.clear
						.frame(width: Self.trafficLightClearanceWidth, height: Self.toolbarRowHeight)
						.overlay(WindowTitlebarDragArea())
				}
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
					.frame(minWidth: 2, maxWidth: .infinity, maxHeight: .infinity)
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
			.background(NativeFullScreenObserver(isNativeFullScreen: $isNativeFullScreen))

			if !model.isCreatingSpace {
				let trailingActionsClearance: CGFloat = showsURLBarTrailingButtons
					? (Self.urlBarTrailingPadding + Self.urlBarActionButtonSize * 2 + 4)
					: Self.urlBarLeadingPadding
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
								.truncationMode(.tail)
							Spacer(minLength: 0)
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.contentShape(Rectangle())
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.accessibilityLabel(Text("Address: " + location))

					if !isEmptyLocation, let extensionsState = model.extensionsState {
						URLBarPinnedExtensionsView(
							extensionsState: extensionsState,
							availableWidth: urlBarWidth,
							trailingControlsWidth: showsURLBarTrailingButtons ? (Self.urlBarActionButtonSize * 2 + 4) : 4,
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
						.fixedSize()
						.padding(.leading, 4)
					}
				}
				.padding(.leading, Self.urlBarLeadingPadding)
				.padding(.trailing, isEmptyLocation ? Self.urlBarLeadingPadding : trailingActionsClearance)
				.frame(height: Self.urlBarHeight)
				.frame(maxWidth: .infinity)
				.overlay(alignment: .trailing) {
					if !isEmptyLocation {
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
								isActive: siteControlsPanel.isPresented,
								isEnabled: showsURLBarTrailingButtons,
								hoverFill: colors.hover,
								activeFill: colors.selected,
								action: {
									siteControlsPanel.toggle(
										anchorView: model.siteControlsAnchorView,
										model: model,
										theme: activeTheme
									)
								}
							) {
								ArcSiteControlsIconView(
									foreground: Color(nsColor: siteControlsPanel.isPresented ? colors.text : colors.urlBarText)
								)
							}
							.background(
								SiteControlsAnchorBridge { anchor in
									model.siteControlsAnchorView = anchor
								}
							)
						}
						.fixedSize()
						.padding(.trailing, Self.urlBarTrailingPadding)
						.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: showsURLBarTrailingButtons))
						.animation(
							allowsHoverRevealAnimation ? SidebarAppearance.hoverRevealAnimation() : nil,
							value: showsURLBarTrailingButtons
						)
						.allowsHitTesting(showsURLBarTrailingButtons)
						.accessibilityHidden(!showsURLBarTrailingButtons)
					}
				}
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
		.onValueChange(of: model.popoverDismissToken) { _ in
			siteControlsPanel.dismiss(model: model)
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
		.onValueChange(of: model.snapshot.activeItemID) { _ in
			siteControlsPanel.dismiss(model: model)
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
		.onValueChange(of: model.snapshot.locationURL) { _ in
			NavigationHistoryPreviewController.shared.dismissFromViewUpdate()
		}
		.onDisappear {
			siteControlsPanel.dismiss(model: model)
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
			symbolWeight: .regular,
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

final class SidebarSiteControlsPanelController: ObservableObject {
	static weak var activeController: SidebarSiteControlsPanelController?

	@Published private(set) var isPresented = false
	private(set) var presenter: AnchoredPanelPresenter?
	private weak var boundModel: SidebarViewModel?

	static func panelConfiguration() -> AnchoredPanelConfiguration {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.keyWithoutMain = true
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.shadowStyle = .evenOddCutout(
			padding: 24,
			cornerRadius: 12,
			shadowRadius: 14,
			shadowOffsetY: -4,
			lightOpacity: 0.22,
			darkOpacity: 0.42
		)
		config.dismissMode = .outsideCardOrEscape
		config.dismissOnParentResignKey = true
		config.dismissOnAppResignActive = true
		config.allowChildMenuWindows = true
		config.locksFloatingSidebarAutoHide = true
		config.suppressesToggleAnchorClick = true
		return config
	}

	func toggle(anchorView: NSView?, model: SidebarViewModel, theme: SpaceTheme) {
		if isPresented || presenter?.isVisible == true {
			dismiss(model: model)
			return
		}
		present(anchorView: anchorView, model: model, theme: theme)
	}

	func present(anchorView: NSView?, model: SidebarViewModel, theme: SpaceTheme) {
		guard let anchorView, let parentWindow = anchorView.window else { return }
		dismiss(model: model)
		boundModel = model
		model.prepareSiteControlsPresentation()
		model.setSiteControlsPresented(true)
		isPresented = true
		Self.activeController = self

		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: anchorView.effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)
		let presentedBinding = Binding<Bool>(
			get: { [weak self] in self?.isPresented ?? false },
			set: { [weak self, weak model] nextValue in
				if !nextValue {
					self?.dismiss(model: model)
				}
			}
		)
		let cardView = SidebarSiteControlsCardContainer(
			model: model,
			isPresented: presentedBinding,
			colors: colors,
			isDark: isDark,
			onPreferredSizeChange: { [weak self] size in
				self?.resizeCard(to: size)
			}
		)
		let hostingView = NSHostingView(rootView: cardView)
		hostingView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if #available(macOS 13.0, *) { hostingView.sizingOptions = [] }
		if #available(macOS 13.3, *) { hostingView.safeAreaRegions = [] }

		let measured = hostingView.fittingSize
		let cardSize = NSSize(
			width: 288,
			height: max(120, measured.height.rounded(.up))
		)
		hostingView.frame = NSRect(origin: .zero, size: cardSize)
		hostingView.layoutSubtreeIfNeeded()

		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: anchorInScreen,
			parentWindow: parentWindow
		)
		let rawCard = NSRect(
			x: (anchorInScreen.midX - cardSize.width * 0.5).rounded(),
			y: (anchorInScreen.minY - cardSize.height - 6).rounded(),
			width: cardSize.width,
			height: cardSize.height
		)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(
			rawCard,
			to: visibleScreen,
			margin: 8
		)

		let nextPresenter = AnchoredPanelPresenter(configuration: Self.panelConfiguration())
		nextPresenter.onDismiss = { [weak self, weak model] _ in
			guard let self else { return }
			self.presenter = nil
			if self.isPresented {
				self.isPresented = false
			}
			model?.setSiteControlsPresented(false)
			ArcTooltipController.shared.hideImmediately()
			if Self.activeController === self {
				Self.activeController = nil
			}
		}
		presenter = nextPresenter
		nextPresenter.present(
			cardContentView: hostingView,
			cardFrameInScreen: clampedCard,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
	}

	func dismiss(model: SidebarViewModel? = nil) {
		let targetModel = model ?? boundModel
		let active = presenter
		presenter = nil
		if isPresented {
			isPresented = false
		}
		active?.hide(notify: false, reason: .explicit)
		targetModel?.setSiteControlsPresented(false)
		ArcTooltipController.shared.hideImmediately()
		if Self.activeController === self {
			Self.activeController = nil
		}
	}

	private func resizeCard(to size: NSSize) {
		guard size.width > 10, size.height > 10 else { return }
		presenter?.resizeCard(
			to: NSSize(width: 288, height: size.height.rounded(.up)),
			preservingTopEdge: true
		)
	}

	deinit {
		dismiss()
	}
}

private struct SiteControlsCardSizePreferenceKey: PreferenceKey {
	static var defaultValue: CGSize = .zero
	static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
		let next = nextValue()
		if next.width > 0 && next.height > 0 {
			value = next
		}
	}
}

private struct SidebarSiteControlsCardContainer: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let colors: BrowserColors
	let isDark: Bool
	let onPreferredSizeChange: (NSSize) -> Void

	var body: some View {
		SidebarSiteControlsView(model: model, isPresented: $isPresented)
			.environment(\.colorScheme, isDark ? .dark : .light)
			.background(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(Color(nsColor: colors.popoverBackground))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.strokeBorder(Color(nsColor: colors.popoverBorder), lineWidth: 1)
			)
			.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
			.background(
				GeometryReader { geometry in
					Color.clear
						.preference(key: SiteControlsCardSizePreferenceKey.self, value: geometry.size)
				}
			)
			.onPreferenceChange(SiteControlsCardSizePreferenceKey.self) { size in
				guard size.width > 0, size.height > 0 else { return }
				onPreferredSizeChange(NSSize(width: size.width, height: size.height))
			}
	}
}

private struct NativeFullScreenObserver: NSViewRepresentable {
	@Binding var isNativeFullScreen: Bool

	func makeNSView(context: Context) -> NativeFullScreenObserverNSView {
		let view = NativeFullScreenObserverNSView()
		view.onStateChanged = { [self] fullScreen in
			if self.isNativeFullScreen != fullScreen {
				self.isNativeFullScreen = fullScreen
			}
		}
		return view
	}

	func updateNSView(_ nsView: NativeFullScreenObserverNSView, context: Context) {
		nsView.onStateChanged = { [self] fullScreen in
			if self.isNativeFullScreen != fullScreen {
				self.isNativeFullScreen = fullScreen
			}
		}
		nsView.syncFromWindow()
	}
}

private final class NativeFullScreenObserverNSView: NSView {
	var onStateChanged: ((Bool) -> Void)?
	private var observers: [NSObjectProtocol] = []
	private var lastKnownState: Bool?
	private var transitionOverride: Bool?

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		transitionOverride = nil
		installObservers(for: window)
		syncFromWindow()
	}

	private func enclosingLayoutContainer() -> ArcLayoutContainerView? {
		var cursor: NSView? = superview
		while let current = cursor {
			if let layout = current as? ArcLayoutContainerView {
				return layout
			}
			cursor = current.superview
		}
		return window?.contentView as? ArcLayoutContainerView
	}

	private func resolvedFullScreenState() -> Bool {
		if let layout = enclosingLayoutContainer() {
			return layout.isNativeFullScreenActive
		}
		return transitionOverride ?? (window?.styleMask.contains(.fullScreen) ?? false)
	}

	func syncFromWindow() {
		guard window != nil else { return }
		emit(resolvedFullScreenState())
	}

	private func emit(_ inFullScreen: Bool) {
		guard lastKnownState != inFullScreen else { return }
		lastKnownState = inFullScreen
		DispatchQueue.main.async { [weak self] in
			self?.onStateChanged?(inFullScreen)
		}
	}

	private func installObservers(for window: NSWindow?) {
		observers.forEach { NotificationCenter.default.removeObserver($0) }
		observers.removeAll()
		guard let window else { return }
		let center = NotificationCenter.default
		observers = [
			center.addObserver(
				forName: NSWindow.willEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.transitionOverride = true
				self.emit(true)
			},
			center.addObserver(
				forName: NSWindow.didEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.transitionOverride = nil
				self.emit(self.resolvedFullScreenState())
			},
			center.addObserver(
				forName: NSWindow.willExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.transitionOverride = false
				self.emit(false)
			},
			center.addObserver(
				forName: NSWindow.didExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.transitionOverride = nil
				self.emit(self.resolvedFullScreenState())
			},
			center.addObserver(
				forName: ArcLayoutContainerView.nativeFullScreenStateDidChangeNotification,
				object: window,
				queue: .main
			) { [weak self] notification in
				guard let self else { return }
				if let flag = notification.userInfo?["inFullScreen"] as? Bool {
					self.transitionOverride = flag
					self.emit(flag)
				} else {
					self.transitionOverride = nil
					self.emit(self.resolvedFullScreenState())
				}
			}
		]
	}

	deinit {
		observers.forEach { NotificationCenter.default.removeObserver($0) }
		observers.removeAll()
	}
}
