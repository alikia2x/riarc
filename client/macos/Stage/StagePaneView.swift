import AppKit
import SwiftUI

struct StagePaneHeaderTheme: Equatable {
	let backgroundColor: NSColor
	let isDarkSurface: Bool
	let primaryInk: NSColor
	let secondaryInk: NSColor
	let placeholderInk: NSColor
	let hoverFill: NSColor
	let activeFill: NSColor
	let closeHoverFill: NSColor
	let borderColor: NSColor

	static func defaultTheme(colors: BrowserColors, isFocused: Bool) -> StagePaneHeaderTheme {
		if colors.isDark {
			let bg = isFocused
				? NSColor(srgbRed: 0.145, green: 0.145, blue: 0.155, alpha: 1.0)
				: NSColor(srgbRed: 0.112, green: 0.112, blue: 0.120, alpha: 1.0)
			return StagePaneHeaderTheme(
				backgroundColor: bg,
				isDarkSurface: true,
				primaryInk: NSColor(white: 1.0, alpha: isFocused ? 0.88 : 0.66),
				secondaryInk: NSColor(white: 1.0, alpha: isFocused ? 0.56 : 0.44),
				placeholderInk: NSColor(white: 1.0, alpha: 0.40),
				hoverFill: NSColor(white: 1.0, alpha: 0.12),
				activeFill: NSColor(white: 1.0, alpha: 0.18),
				closeHoverFill: NSColor(white: 1.0, alpha: 0.14),
				borderColor: NSColor(white: 1.0, alpha: isFocused ? 0.11 : 0.08)
			)
		} else {
			let bg = isFocused
				? NSColor(srgbRed: 0.992, green: 0.992, blue: 0.996, alpha: 1.0)
				: NSColor(srgbRed: 0.948, green: 0.948, blue: 0.955, alpha: 1.0)
			return StagePaneHeaderTheme(
				backgroundColor: bg,
				isDarkSurface: false,
				primaryInk: NSColor(white: 0.0, alpha: isFocused ? 0.82 : 0.58),
				secondaryInk: NSColor(white: 0.0, alpha: isFocused ? 0.50 : 0.38),
				placeholderInk: NSColor(white: 0.0, alpha: 0.36),
				hoverFill: NSColor(white: 0.0, alpha: 0.075),
				activeFill: NSColor(white: 0.0, alpha: 0.12),
				closeHoverFill: NSColor(white: 0.0, alpha: 0.09),
				borderColor: NSColor(white: 0.0, alpha: isFocused ? 0.10 : 0.07)
			)
		}
	}

	static func forPageThemeColor(
		_ pageColor: NSColor,
		isFocused: Bool,
		fallbackColors: BrowserColors? = nil
	) -> StagePaneHeaderTheme {
		let resolved = BrowserAppearance.resolveSRGB(pageColor)
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 1
		resolved.getRed(&r, green: &g, blue: &b, alpha: &a)

		let clampedAlpha = min(1.0, max(0.0, a))
		let compositedR: CGFloat
		let compositedG: CGFloat
		let compositedB: CGFloat
		if clampedAlpha < 0.999 {
			let baseColors = fallbackColors ?? BrowserColors(isDark: false)
			let baseBg = BrowserAppearance.resolveSRGB(
				defaultTheme(colors: baseColors, isFocused: isFocused).backgroundColor
			)
			var br: CGFloat = 0
			var bg: CGFloat = 0
			var bb: CGFloat = 0
			var ba: CGFloat = 1
			baseBg.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
			compositedR = r * clampedAlpha + br * (1.0 - clampedAlpha)
			compositedG = g * clampedAlpha + bg * (1.0 - clampedAlpha)
			compositedB = b * clampedAlpha + bb * (1.0 - clampedAlpha)
		} else {
			compositedR = r
			compositedG = g
			compositedB = b
		}

		let luminance = BrowserAppearance.relativeLuminance(
			r: Double(compositedR),
			g: Double(compositedG),
			b: Double(compositedB)
		)
		let isDarkSurface = luminance < 0.42

		let finalR: CGFloat
		let finalG: CGFloat
		let finalB: CGFloat
		if isFocused {
			finalR = compositedR
			finalG = compositedG
			finalB = compositedB
		} else if isDarkSurface {
			let blendWeight: CGFloat = 0.14
			let targetR: CGFloat = luminance < 0.03 ? 0.14 : 0.04
			let targetG: CGFloat = luminance < 0.03 ? 0.14 : 0.04
			let targetB: CGFloat = luminance < 0.03 ? 0.15 : 0.05
			finalR = compositedR + (targetR - compositedR) * blendWeight
			finalG = compositedG + (targetG - compositedG) * blendWeight
			finalB = compositedB + (targetB - compositedB) * blendWeight
		} else {
			let blendWeight: CGFloat = 0.06
			finalR = compositedR * (1.0 - blendWeight)
			finalG = compositedG * (1.0 - blendWeight)
			finalB = compositedB * (1.0 - blendWeight)
		}

		let surfaceBg = NSColor(srgbRed: finalR, green: finalG, blue: finalB, alpha: 1.0)
		if isDarkSurface {
			return StagePaneHeaderTheme(
				backgroundColor: surfaceBg,
				isDarkSurface: true,
				primaryInk: NSColor(white: 1.0, alpha: isFocused ? 0.90 : 0.66),
				secondaryInk: NSColor(white: 1.0, alpha: isFocused ? 0.58 : 0.44),
				placeholderInk: NSColor(white: 1.0, alpha: 0.42),
				hoverFill: NSColor(white: 1.0, alpha: 0.14),
				activeFill: NSColor(white: 1.0, alpha: 0.20),
				closeHoverFill: NSColor(white: 1.0, alpha: 0.16),
				borderColor: NSColor(white: 1.0, alpha: isFocused ? 0.13 : 0.08)
			)
		} else {
			return StagePaneHeaderTheme(
				backgroundColor: surfaceBg,
				isDarkSurface: false,
				primaryInk: NSColor(white: 0.0, alpha: isFocused ? 0.84 : 0.58),
				secondaryInk: NSColor(white: 0.0, alpha: isFocused ? 0.52 : 0.38),
				placeholderInk: NSColor(white: 0.0, alpha: 0.38),
				hoverFill: NSColor(white: 0.0, alpha: 0.08),
				activeFill: NSColor(white: 0.0, alpha: 0.13),
				closeHoverFill: NSColor(white: 0.0, alpha: 0.10),
				borderColor: NSColor(white: 0.0, alpha: isFocused ? 0.11 : 0.07)
			)
		}
	}
}

struct StagePaneDescriptor: Equatable {
	let itemID: UUID
	let title: String
	let urlString: String
	let isFocused: Bool
	let hasAttachedWebView: Bool
	let canGoBack: Bool
	let canGoForward: Bool
	let isLoading: Bool
	let pageThemeColor: NSColor?
	let tabHandle: EngineTabHandle

	init(
		itemID: UUID,
		title: String,
		urlString: String,
		isFocused: Bool,
		hasAttachedWebView: Bool = true,
		canGoBack: Bool = false,
		canGoForward: Bool = false,
		isLoading: Bool = false,
		pageThemeColor: NSColor? = nil,
		tabHandle: EngineTabHandle = .invalid
	) {
		self.itemID = itemID
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.hasAttachedWebView = hasAttachedWebView
		self.canGoBack = canGoBack
		self.canGoForward = canGoForward
		self.isLoading = isLoading
		self.pageThemeColor = pageThemeColor
		self.tabHandle = tabHandle
	}

	var isEmptyOrBlank: Bool {
		guard hasAttachedWebView else { return true }
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}
}

struct StagePaneSplitOptionsConfiguration: Equatable {
	let paneIndex: Int
	let paneCount: Int
	let orientation: SplitOrientation
	let canAddSplit: Bool
	let canShareSplitView: Bool

	var canMoveBackward: Bool { paneIndex > 0 }
	var canMoveForward: Bool { paneIndex + 1 < paneCount }
	var moveBackwardTitle: String { orientation == .vertical ? "Move Up" : "Move Left" }
	var moveForwardTitle: String { orientation == .vertical ? "Move Down" : "Move Right" }
	var addTrailingTitle: String { orientation == .vertical ? "Add Bottom Split" : "Add Right Split" }
	var addLeadingTitle: String { orientation == .vertical ? "Add Top Split" : "Add Left Split" }
	var convertOrientationTitle: String {
		orientation == .vertical ? "Convert to Horizontal Split View" : "Convert to Vertical Split View"
	}
	var addTrailingDirection: DeveloperModeSplitDirection {
		orientation == .vertical ? .bottom : .right
	}
	var addLeadingDirection: DeveloperModeSplitDirection {
		orientation == .vertical ? .top : .left
	}
}

private final class SplitOptionsMenuActionProxy: NSObject {
	private let action: () -> Void

	init(action: @escaping () -> Void) {
		self.action = action
	}

	@objc func performAction(_ sender: Any?) {
		action()
	}
}

enum StagePaneSplitOptionsMenuBuilder {
	private static var retainedProxiesKey: UInt8 = 0

	static func buildMenu(
		configuration: StagePaneSplitOptionsConfiguration,
		onMoveBackward: @escaping () -> Void,
		onMoveForward: @escaping () -> Void,
		onAddTrailingSplit: @escaping () -> Void,
		onAddLeadingSplit: @escaping () -> Void,
		onSeparateTab: @escaping () -> Void,
		onToggleOrientation: @escaping () -> Void,
		onShareSplitView: @escaping () -> Void
	) -> NSMenu {
		let menu = NSMenu(title: "Split View Options")
		menu.autoenablesItems = false
		var proxies: [SplitOptionsMenuActionProxy] = []

		func addItem(
			title: String,
			symbol: String,
			enabled: Bool,
			action: @escaping () -> Void
		) {
			let proxy = SplitOptionsMenuActionProxy(action: action)
			proxies.append(proxy)
			let item = NSMenuItem(
				title: title,
				action: #selector(SplitOptionsMenuActionProxy.performAction(_:)),
				keyEquivalent: ""
			)
			item.target = proxy
			item.isEnabled = enabled
			if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
				let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
				let configured = image.withSymbolConfiguration(config) ?? image
				configured.isTemplate = true
				item.image = configured
			}
			menu.addItem(item)
		}

		// Group 1: Reorder pane in split group
		addItem(
			title: configuration.moveBackwardTitle,
			symbol: configuration.orientation == .vertical ? "arrow.up.to.line" : "arrow.left.to.line",
			enabled: configuration.canMoveBackward,
			action: onMoveBackward
		)
		addItem(
			title: configuration.moveForwardTitle,
			symbol: configuration.orientation == .vertical ? "arrow.down.to.line" : "arrow.right.to.line",
			enabled: configuration.canMoveForward,
			action: onMoveForward
		)

		menu.addItem(.separator())

		// Group 2: Add adjacent split pane
		addItem(
			title: configuration.addTrailingTitle,
			symbol: configuration.orientation == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1",
			enabled: configuration.canAddSplit,
			action: onAddTrailingSplit
		)
		addItem(
			title: configuration.addLeadingTitle,
			symbol: configuration.orientation == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1",
			enabled: configuration.canAddSplit,
			action: onAddLeadingSplit
		)

		menu.addItem(.separator())

		// Group 3: Separate tab & convert orientation
		addItem(
			title: "Separate Tab from Split",
			symbol: "arrow.up.left.and.arrow.down.right",
			enabled: true,
			action: onSeparateTab
		)
		addItem(
			title: configuration.convertOrientationTitle,
			symbol: configuration.orientation == .vertical ? "rectangle.split.2x1" : "rectangle.split.1x2",
			enabled: true,
			action: onToggleOrientation
		)

		menu.addItem(.separator())

		// Group 4: Share Split View
		addItem(
			title: "Share Split View…",
			symbol: "square.and.arrow.up",
			enabled: configuration.canShareSplitView,
			action: onShareSplitView
		)

		objc_setAssociatedObject(menu, &retainedProxiesKey, proxies, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
		return menu
	}
}

final class StagePaneHeaderModel: ObservableObject {
	@Published var title: String
	@Published var urlString: String
	@Published var isFocused: Bool
	@Published var canGoBack: Bool
	@Published var canGoForward: Bool
	@Published var isLoading: Bool
	@Published var colors: BrowserColors
	@Published var theme: SpaceTheme = .default
	@Published var isLeadingPane: Bool = false
	@Published var isSidebarCollapsed: Bool = false
	@Published var paneIndex: Int = 0
	@Published var paneCount: Int = 2
	@Published var splitOrientation: SplitOrientation = .horizontal
	@Published var canShareSplitView: Bool = false
	@Published var isEditingURL: Bool = false
	@Published var hasPendingPermissionPrompt: Bool = false
	@Published var isHeaderHovered: Bool = false
	@Published var isSiteControlsPresented: Bool = false
	@Published var isSplitOptionsMenuOpen: Bool = false
	@Published var pageThemeColor: NSColor? = nil
	@Published var headerThemeOverride: StagePaneHeaderTheme? = nil
	@Published var tabHandle: EngineTabHandle = .invalid

	weak var sidebarModel: SidebarViewModel?
	weak var siteControlsAnchorView: NSView?
	var onFocus: (() -> Void)?
	var onToggleSidebar: (() -> Void)?
	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onEditURL: (() -> Void)?
	var onCopyLink: (() -> Void)?
	var onOpenSiteControls: (() -> Void)?
	var onClose: (() -> Void)?
	var onMovePane: ((Int) -> Void)?
	var onAddSplitPane: ((DeveloperModeSplitDirection) -> Void)?
	var onSeparateFromSplit: (() -> Void)?
	var onToggleSplitOrientation: (() -> Void)?
	var onShareSplitView: (() -> Void)?
	var navigationStackProvider: (() -> SDKNavigationStack)?
	var onSelectNavigationHistoryIndex: ((Int) -> Void)?

	init(
		title: String,
		urlString: String,
		isFocused: Bool,
		canGoBack: Bool = false,
		canGoForward: Bool = false,
		isLoading: Bool = false,
		colors: BrowserColors = BrowserAppearance.colors(
			for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
		),
		pageThemeColor: NSColor? = nil
	) {
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.canGoBack = canGoBack
		self.canGoForward = canGoForward
		self.isLoading = isLoading
		self.colors = colors
		self.pageThemeColor = pageThemeColor
	}

	var resolvedHeaderTheme: StagePaneHeaderTheme {
		if let headerThemeOverride {
			return headerThemeOverride
		}
		if let pageThemeColor {
			return StagePaneHeaderTheme.forPageThemeColor(
				pageThemeColor,
				isFocused: isFocused,
				fallbackColors: colors
			)
		}
		return StagePaneHeaderTheme.defaultTheme(colors: colors, isFocused: isFocused)
	}

	var showsSidebarToggle: Bool {
		isLeadingPane && isSidebarCollapsed
	}

	var isHoverRevealActive: Bool {
		isHeaderHovered || isSiteControlsPresented || isSplitOptionsMenuOpen
	}

	var showsReloadButton: Bool {
		isFocused || isHoverRevealActive
	}

	var showsSiteControlsButton: Bool {
		isFocused || isHoverRevealActive || hasPendingPermissionPrompt
	}

	var showsSplitOptionsButton: Bool {
		isFocused || isHoverRevealActive
	}

	var splitOptionsConfiguration: StagePaneSplitOptionsConfiguration {
		StagePaneSplitOptionsConfiguration(
			paneIndex: paneIndex,
			paneCount: paneCount,
			orientation: splitOrientation,
			canAddSplit: paneCount < SplitGroupRecord.maxPaneCount,
			canShareSplitView: canShareSplitView
		)
	}

	var isBlankURL: Bool {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}

	var displayURLParts: (host: String, pathAndQuery: String) {
		let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		if !isBlankURL, let components = URLComponents(string: trimmedURL),
		   let host = components.host, !host.isEmpty {
			let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			let path = components.percentEncodedPath
			let hasMeaningfulPath = !path.isEmpty && path != "/"
			let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
			if hasMeaningfulPath || !query.isEmpty {
				return (cleanHost, path + query)
			}
			return (cleanHost, "")
		}
		if !isBlankURL {
			return (trimmedURL, "")
		}
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty && trimmedTitle != "New Tab" {
			return (trimmedTitle, "")
		}
		return ("Search or Enter URL...", "")
	}

	var displayLabel: String {
		let parts = displayURLParts
		return parts.host + parts.pathAndQuery
	}
}

private struct StagePaneToolbarButton: View {
	let symbol: String
	let tooltip: ArcTooltipContent
	let accessibilityLabel: String
	let symbolSize: CGFloat
	let symbolWeight: Font.Weight
	let foreground: NSColor
	let hoverFill: NSColor
	let enabled: Bool
	var buttonWidth: CGFloat = StagePaneView.toolbarButtonSize
	let action: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isHovered = false

	var body: some View {
		Button {
			ArcTooltipController.shared.hideImmediately()
			action()
		} label: {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: symbolWeight))
				.foregroundColor(Color(nsColor: foreground))
				.frame(width: buttonWidth, height: StagePaneView.toolbarButtonSize)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color(nsColor: isHovered && enabled ? hoverFill : .clear))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.opacity(enabled ? 1.0 : 0.34)
		.onHover { isHovered = $0 }
		.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: isHovered)
		.arcPillTooltip(tooltip, isHovered: isHovered, enabled: enabled)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

private struct StagePaneSplitOptionsButton: NSViewRepresentable {
	let model: StagePaneHeaderModel
	let foreground: NSColor
	let hoverFill: NSColor
	let activeFill: NSColor

	func makeNSView(context: Context) -> StagePaneSplitOptionsNSView {
		let view = StagePaneSplitOptionsNSView()
		applyConfiguration(to: view)
		return view
	}

	func updateNSView(_ nsView: StagePaneSplitOptionsNSView, context: Context) {
		applyConfiguration(to: nsView)
	}

	static func dismantleNSView(_ nsView: StagePaneSplitOptionsNSView, coordinator: ()) {
		nsView.cleanup()
	}

	private func applyConfiguration(to view: StagePaneSplitOptionsNSView) {
		view.model = model
		view.foregroundColor = foreground
		view.hoverFillColor = hoverFill
		view.activeFillColor = activeFill
	}
}

private final class StagePaneSplitOptionsNSView: NSView {
	weak var model: StagePaneHeaderModel?
	let ownerID = UUID()

	var foregroundColor: NSColor = .labelColor {
		didSet { updateVisuals() }
	}
	var hoverFillColor: NSColor = .clear {
		didSet { updateVisuals() }
	}
	var activeFillColor: NSColor = .clear {
		didSet { updateVisuals() }
	}

	private let iconView = NSImageView()
	private var trackingArea: NSTrackingArea?
	private var isHovered = false {
		didSet { updateVisuals() }
	}
	private var isMenuOpen = false {
		didSet { updateVisuals() }
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: NSRect(x: 0, y: 0, width: StagePaneView.toolbarButtonSize, height: StagePaneView.toolbarButtonSize))
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.cornerCurve = .continuous

		iconView.imageAlignment = .alignCenter
		iconView.imageScaling = .scaleNone
		iconView.setAccessibilityElement(false)
		if let symbol = NSImage(systemSymbolName: "square.split.2x1", accessibilityDescription: "Split View Options") {
			let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			iconView.image = configured
		}
		addSubview(iconView)

		setAccessibilityElement(true)
		setAccessibilityRole(.popUpButton)
		setAccessibilityLabel("Split View Options")
		updateVisuals()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override var intrinsicContentSize: NSSize {
		NSSize(width: StagePaneView.toolbarButtonSize, height: StagePaneView.toolbarButtonSize)
	}

	override func layout() {
		super.layout()
		iconView.frame = bounds
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			cleanup()
		}
	}

	func cleanup() {
		isHovered = false
		isMenuOpen = false
		ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		guard !isMenuOpen else { return }
		ArcTooltipController.shared.scheduleShow(
			ownerID: ownerID,
			content: ArcTooltipContent(title: "Split View Options"),
			anchorView: self
		)
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
	}

	override func mouseDown(with event: NSEvent) {
		ArcTooltipController.shared.hideImmediately()
		NavigationHistoryPreviewController.shared.hideImmediately()
		model?.onFocus?()
		presentOptionsMenu()
	}

	override func accessibilityPerformPress() -> Bool {
		presentOptionsMenu()
		return true
	}

	private func presentOptionsMenu() {
		guard let model else { return }
		let config = model.splitOptionsConfiguration
		let menu = StagePaneSplitOptionsMenuBuilder.buildMenu(
			configuration: config,
			onMoveBackward: { [weak model] in
				guard let model else { return }
				model.onMovePane?(model.paneIndex - 1)
			},
			onMoveForward: { [weak model] in
				guard let model else { return }
				model.onMovePane?(model.paneIndex + 1)
			},
			onAddTrailingSplit: { [weak model] in
				model?.onAddSplitPane?(config.addTrailingDirection)
			},
			onAddLeadingSplit: { [weak model] in
				model?.onAddSplitPane?(config.addLeadingDirection)
			},
			onSeparateTab: { [weak model] in
				model?.onSeparateFromSplit?()
			},
			onToggleOrientation: { [weak model] in
				model?.onToggleSplitOrientation?()
			},
			onShareSplitView: { [weak model] in
				model?.onShareSplitView?()
			}
		)
		isMenuOpen = true
		model.isSplitOptionsMenuOpen = true
		menu.update()
		let menuWidth = menu.size.width
		let anchorX: CGFloat
		if menuWidth > 0, window != nil {
			let buttonMaxXInWindow = convert(NSPoint(x: bounds.maxX, y: 0), to: nil).x
			anchorX = (buttonMaxXInWindow - menuWidth >= 8) ? (bounds.maxX - menuWidth) : bounds.minX
		} else {
			anchorX = bounds.minX
		}
		let popupOrigin = NSPoint(x: anchorX, y: -4)
		menu.popUp(positioning: nil, at: popupOrigin, in: self)
		isMenuOpen = false
		model.isSplitOptionsMenuOpen = false
		isHovered = false
	}

	private func updateVisuals() {
		iconView.contentTintColor = foregroundColor
		if isMenuOpen {
			layer?.backgroundColor = activeFillColor.cgColor
		} else if isHovered {
			layer?.backgroundColor = hoverFillColor.cgColor
		} else {
			layer?.backgroundColor = NSColor.clear.cgColor
		}
	}
}

struct StagePaneExtensionsClusterView: View {
	@ObservedObject var extensionsState: ExtensionsViewState
	let isHoverRevealActive: Bool
	var isFocused: Bool = false
	let tabHandle: EngineTabHandle
	let availableWidth: CGFloat
	let headerTheme: StagePaneHeaderTheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	static func isPopupActive(
		inPaneTabHandle tabHandle: EngineTabHandle,
		activePopupExtensionID: String?,
		activePopupTabHandle: EngineTabHandle
	) -> Bool {
		tabHandle.isValid && activePopupExtensionID != nil && activePopupTabHandle == tabHandle
	}

	var isPopupActiveInPane: Bool {
		Self.isPopupActive(
			inPaneTabHandle: tabHandle,
			activePopupExtensionID: extensionsState.activePopupExtensionID,
			activePopupTabHandle: extensionsState.activePopupTabHandle
		)
	}

	var showPaneExtensions: Bool {
		isFocused || isHoverRevealActive || isPopupActiveInPane
	}

	var body: some View {
		if showPaneExtensions {
			URLBarPinnedExtensionsView(
				extensionsState: extensionsState,
				availableWidth: availableWidth,
				trailingControlsWidth: 230,
				isHidden: false,
				tabHandle: tabHandle.isValid ? tabHandle : nil,
				hoverFill: headerTheme.hoverFill,
				activeFill: headerTheme.activeFill,
				fallbackIconColor: headerTheme.primaryInk,
				buttonSize: ExtensionURLBarLayout.splitPaneButtonSize,
				spacing: ExtensionURLBarLayout.splitPaneButtonSpacing,
				cornerRadius: 6,
				leadingPadding: StagePaneView.headerHorizontalPadding,
				trailingPadding: StagePaneView.headerHorizontalPadding
			)
			.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: showPaneExtensions))
			.allowsHitTesting(showPaneExtensions)
			.animation(
				reduceMotion ? nil : SidebarAppearance.hoverRevealAnimation(),
				value: showPaneExtensions
			)
		}
	}
}

struct StagePaneHeaderView: View {
	@ObservedObject var model: StagePaneHeaderModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var urlHovered = false
	@State private var copiedRecently = false
	@State private var siteControlsHovered = false
	@State private var showingSiteControls = false

	private var headerTheme: StagePaneHeaderTheme {
		model.resolvedHeaderTheme
	}

	private var attributedURLText: Text {
		if model.isBlankURL {
			return Text(model.displayLabel)
				.font(.system(size: 13, weight: .regular))
				.foregroundColor(Color(nsColor: headerTheme.placeholderInk))
		}
		let parts = model.displayURLParts
		var result = AttributedString(parts.host)
		result.font = .system(size: 13, weight: .semibold)
		result.foregroundColor = Color(nsColor: headerTheme.primaryInk)
		if !parts.pathAndQuery.isEmpty {
			var pathRun = AttributedString(parts.pathAndQuery)
			pathRun.font = .system(size: 13, weight: .regular)
			pathRun.foregroundColor = Color(nsColor: headerTheme.secondaryInk)
			result.append(pathRun)
		}
		return Text(result)
	}

	static func isCompactHeader(for width: CGFloat) -> Bool {
		width < 340
	}

	static func isVeryCompactHeader(for width: CGFloat) -> Bool {
		width < 270
	}

	static func effectiveHorizontalPadding(for width: CGFloat) -> CGFloat {
		isCompactHeader(for: width) ? 6 : StagePaneView.headerHorizontalPadding
	}

	static func effectiveOuterSpacing(for width: CGFloat) -> CGFloat {
		isVeryCompactHeader(for: width) ? 2 : (isCompactHeader(for: width) ? 4 : 8)
	}

	static func effectiveButtonSpacing(for width: CGFloat) -> CGFloat {
		isVeryCompactHeader(for: width) ? 2 : (isCompactHeader(for: width) ? 4 : StagePaneView.toolbarButtonSpacing)
	}

	static func effectiveButtonWidth(for width: CGFloat) -> CGFloat {
		isVeryCompactHeader(for: width) ? 22 : StagePaneView.toolbarButtonSize
	}

	var body: some View {
		GeometryReader { geometry in
			let headerWidth = geometry.size.width > 0 ? geometry.size.width : 420
			let isCompactHeader = Self.isCompactHeader(for: headerWidth)
			let isVeryCompactHeader = Self.isVeryCompactHeader(for: headerWidth)
			let effectiveHorizontalPadding = Self.effectiveHorizontalPadding(for: headerWidth)
			let effectiveOuterSpacing = Self.effectiveOuterSpacing(for: headerWidth)
			let effectiveButtonSpacing = Self.effectiveButtonSpacing(for: headerWidth)
			let effectiveButtonWidth = Self.effectiveButtonWidth(for: headerWidth)

			ZStack(alignment: .bottom) {
				HStack(spacing: effectiveOuterSpacing) {
					HStack(spacing: effectiveButtonSpacing) {
						if model.showsSidebarToggle {
							StagePaneToolbarButton(
								symbol: "sidebar.left",
								tooltip: ArcTooltipContent.action(
									"Show Sidebar",
									commandID: "toggleSidebar",
									fallbackCommand: .toggleSidebar
								),
								accessibilityLabel: "Show Sidebar",
								symbolSize: 14.5,
								symbolWeight: .regular,
								foreground: headerTheme.primaryInk,
								hoverFill: headerTheme.hoverFill,
								enabled: true,
								buttonWidth: effectiveButtonWidth
							) {
								model.onToggleSidebar?()
							}
						}

						SidebarNavigationHistoryButton(
							direction: .back,
							enabled: model.canGoBack,
							foreground: headerTheme.primaryInk,
							hoverFill: headerTheme.hoverFill,
							isDarkSurface: model.colors.isDark,
							navigationStackProvider: { model.navigationStackProvider?() ?? .empty },
							faviconProvider: { url in model.sidebarModel?.cachedFavicon(forURL: url) },
							faviconAsyncProvider: { url, completion in
								if let sidebarModel = model.sidebarModel {
									sidebarModel.requestFavicon(forURL: url, completion: completion)
								} else {
									completion(nil)
								}
							},
							onPrimaryClick: { model.onBack?() },
							onSelectHistoryIndex: { index in model.onSelectNavigationHistoryIndex?(index) }
						)
						.frame(width: effectiveButtonWidth, height: StagePaneView.toolbarButtonSize)

						if !isVeryCompactHeader || model.canGoForward {
							SidebarNavigationHistoryButton(
								direction: .forward,
								enabled: model.canGoForward,
								foreground: headerTheme.primaryInk,
								hoverFill: headerTheme.hoverFill,
								isDarkSurface: model.colors.isDark,
								navigationStackProvider: { model.navigationStackProvider?() ?? .empty },
								faviconProvider: { url in model.sidebarModel?.cachedFavicon(forURL: url) },
								faviconAsyncProvider: { url, completion in
									if let sidebarModel = model.sidebarModel {
										sidebarModel.requestFavicon(forURL: url, completion: completion)
									} else {
										completion(nil)
									}
								},
								onPrimaryClick: { model.onForward?() },
								onSelectHistoryIndex: { index in model.onSelectNavigationHistoryIndex?(index) }
							)
							.frame(width: effectiveButtonWidth, height: StagePaneView.toolbarButtonSize)
						}

						if model.showsReloadButton {
							StagePaneToolbarButton(
								symbol: model.isLoading ? "xmark" : "arrow.clockwise",
								tooltip: model.isLoading
									? ArcTooltipContent.action("Stop loading", fallbackCommand: .stop())
									: ArcTooltipContent.action("Reload this page", commandID: "reload", fallbackCommand: .reload()),
								accessibilityLabel: model.isLoading ? "Stop Loading Pane" : "Reload Pane",
								symbolSize: 13,
								symbolWeight: .medium,
								foreground: headerTheme.primaryInk,
								hoverFill: headerTheme.hoverFill,
								enabled: true,
								buttonWidth: effectiveButtonWidth
							) {
								model.onReload?()
							}
							.transition(.opacity)
						}
					}
					.layoutPriority(2)

					Color.clear
						.frame(
							minWidth: isCompactHeader ? 0 : 8,
							idealWidth: isCompactHeader ? 0 : 8,
							maxWidth: .infinity,
							maxHeight: .infinity
						)
						.overlay(WindowTitlebarDragArea(onMouseDown: { model.onFocus?() }))
						.layoutPriority(0)

					HStack(spacing: 0) {
						if !model.isBlankURL && !isVeryCompactHeader {
							StagePaneToolbarButton(
								symbol: copiedRecently ? "checkmark" : "link",
								tooltip: ArcTooltipContent.action(
									"Copy URL",
									commandID: "copyCleanURL",
									fallbackCommand: .copyCleanURL
								),
								accessibilityLabel: "Copy Pane Link",
								symbolSize: 12.5,
								symbolWeight: .medium,
								foreground: headerTheme.secondaryInk,
								hoverFill: headerTheme.hoverFill,
								enabled: true,
								buttonWidth: 20
							) {
								model.onFocus?()
								model.onCopyLink?()
								copiedRecently = true
								DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
									copiedRecently = false
								}
							}
						}

						Button {
							ArcTooltipController.shared.hideImmediately()
							model.onEditURL?()
						} label: {
							HStack(spacing: 5) {
								if model.isBlankURL {
									Image(systemName: "magnifyingglass")
										.font(.system(size: 11.5, weight: .medium))
										.foregroundColor(Color(nsColor: headerTheme.placeholderInk))
								}
								attributedURLText
									.lineLimit(1)
									.truncationMode(.tail)
							}
							.padding(.horizontal, isVeryCompactHeader ? 4 : 6)
							.frame(height: StagePaneView.toolbarButtonSize)
							.background(
								RoundedRectangle(cornerRadius: 6, style: .continuous)
									.fill(
										(urlHovered || model.isEditingURL)
											? Color(nsColor: headerTheme.hoverFill)
											: Color.clear
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
						}
						.buttonStyle(.plain)
						.focusable(false)
						.onHover { urlHovered = $0 }
						.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: urlHovered)
						.accessibilityLabel(Text("Pane Address: \(model.displayLabel)"))
					}
					.frame(minWidth: 0)
					.layoutPriority(1)

					Color.clear
						.frame(
							minWidth: isCompactHeader ? 0 : 8,
							idealWidth: isCompactHeader ? 0 : 8,
							maxWidth: .infinity,
							maxHeight: .infinity
						)
						.overlay(WindowTitlebarDragArea(onMouseDown: { model.onFocus?() }))
						.layoutPriority(0)

					HStack(spacing: effectiveButtonSpacing) {
						if let extensionsState = model.sidebarModel?.extensionsState,
						   !model.isBlankURL,
						   !model.isEditingURL {
							StagePaneExtensionsClusterView(
								extensionsState: extensionsState,
								isHoverRevealActive: model.isHoverRevealActive,
								isFocused: model.isFocused,
								tabHandle: model.tabHandle,
								availableWidth: headerWidth,
								headerTheme: headerTheme
							)
						}

						if model.showsSiteControlsButton {
							Button {
								ArcTooltipController.shared.hideImmediately()
								model.onOpenSiteControls?()
								if model.sidebarModel != nil {
									showingSiteControls = true
								}
							} label: {
								ArcSiteControlsIconView(
									foreground: Color(nsColor: headerTheme.primaryInk),
									width: 17,
									height: 15
								)
								.scaleEffect(0.92)
								.frame(width: effectiveButtonWidth, height: StagePaneView.toolbarButtonSize)
								.background(
									RoundedRectangle(cornerRadius: 6, style: .continuous)
										.fill(
											Color(
												nsColor: showingSiteControls
													? headerTheme.activeFill
													: (siteControlsHovered && !model.isBlankURL ? headerTheme.hoverFill : .clear)
											)
										)
								)
								.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
							}
							.buttonStyle(.plain)
							.focusable(false)
							.disabled(model.isBlankURL)
							.opacity(model.isBlankURL ? 0.34 : 1.0)
							.onHover { siteControlsHovered = $0 }
							.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: siteControlsHovered)
							.arcPillTooltip(
								ArcTooltipContent(title: "Site Controls"),
								isHovered: siteControlsHovered,
								enabled: !model.isBlankURL && !showingSiteControls
							)
							.accessibilityLabel(Text("Pane Site Controls"))
							.background(
								SiteControlsAnchorBridge { anchor in
									model.siteControlsAnchorView = anchor
								}
							)
							.popover(isPresented: $showingSiteControls, arrowEdge: .bottom) {
								if let sidebarModel = model.sidebarModel {
									SidebarSiteControlsView(model: sidebarModel, isPresented: $showingSiteControls)
										.sidebarPopoverAppearance(for: model.theme)
								}
							}
							.transition(.opacity)
						}

						if model.showsSplitOptionsButton {
							StagePaneSplitOptionsButton(
								model: model,
								foreground: headerTheme.primaryInk,
								hoverFill: headerTheme.hoverFill,
								activeFill: headerTheme.activeFill
							)
							.frame(width: effectiveButtonWidth, height: StagePaneView.toolbarButtonSize)
							.transition(.opacity)
						}

						StagePaneToolbarButton(
							symbol: "xmark",
							tooltip: ArcTooltipContent(title: "Remove Tab from Split View"),
							accessibilityLabel: "Remove Tab from Split View",
							symbolSize: 12,
							symbolWeight: .medium,
							foreground: headerTheme.primaryInk,
							hoverFill: headerTheme.closeHoverFill,
							enabled: true,
							buttonWidth: effectiveButtonWidth
						) {
							model.onClose?()
						}
					}
					.layoutPriority(2)
				}
				.animation(reduceMotion ? nil : SidebarAppearance.hoverRevealAnimation(), value: model.showsReloadButton)
				.animation(reduceMotion ? nil : SidebarAppearance.hoverRevealAnimation(), value: model.showsSiteControlsButton)
				.animation(reduceMotion ? nil : SidebarAppearance.hoverRevealAnimation(), value: model.showsSplitOptionsButton)
				.padding(.horizontal, effectiveHorizontalPadding)
				.frame(width: geometry.size.width > 0 ? geometry.size.width : nil, height: StagePaneView.toolbarHeight)

				Rectangle()
					.fill(Color(nsColor: headerTheme.borderColor))
					.frame(height: 0.5)
			}
			.frame(width: geometry.size.width > 0 ? geometry.size.width : nil, height: StagePaneView.toolbarHeight)
			.clipped()
			.overlay {
				let verticalStripHeight = max(0, (StagePaneView.toolbarHeight - StagePaneView.toolbarButtonSize) * 0.5)
				VStack(spacing: 0) {
					WindowTitlebarDragArea(onMouseDown: { model.onFocus?() })
						.frame(height: verticalStripHeight)
					HStack(spacing: 0) {
						WindowTitlebarDragArea(onMouseDown: { model.onFocus?() })
							.frame(width: effectiveHorizontalPadding)
						Spacer(minLength: 0)
						WindowTitlebarDragArea(onMouseDown: { model.onFocus?() })
							.frame(width: effectiveHorizontalPadding)
					}
					.frame(maxHeight: .infinity)
					WindowTitlebarDragArea(onMouseDown: { model.onFocus?() })
						.frame(height: max(0, verticalStripHeight - 0.5))
				}
				.padding(.bottom, 0.5)
			}
			.background(Color(nsColor: headerTheme.backgroundColor))
			.contentShape(Rectangle())
			.onHover { hovering in
				model.isHeaderHovered = hovering
			}
			.onTapGesture {
				model.onFocus?()
			}
			.onValueChange(of: showingSiteControls) { presented in
				model.isSiteControlsPresented = presented
			}
			.onValueChange(of: model.isFocused) { focused in
				if !focused {
					showingSiteControls = false
				}
			}
		}
		.frame(height: StagePaneView.toolbarHeight)
	}
}

final class StagePaneView: NSView {
	static let toolbarHeight: CGFloat = 36
	static let headerHorizontalPadding: CGFloat = 12
	static let toolbarButtonSpacing: CGFloat = 8
	static let toolbarButtonSize: CGFloat = 26

	let itemID: UUID
	let webHostView = StageWebHostView()
	let headerModel: StagePaneHeaderModel
	let recoveryModel = StageRecoveryOverlayModel()
	let emptyBackdropGradient = CAGradientLayer()
	private(set) var showsEmptyBackdrop: Bool
	private(set) var isHTML5FullScreen = false
	private let borderOverlayView = PassThroughChromeView()
	let headerHostingView: NSHostingView<StagePaneHeaderView>
	let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	private var mouseDownMonitor: Any?

	var isToolbarVisible: Bool {
		!headerHostingView.isHidden && headerHostingView.frame.height > 0
	}

	init(descriptor: StagePaneDescriptor) {
		self.itemID = descriptor.itemID
		self.showsEmptyBackdrop = descriptor.isEmptyOrBlank
		self.headerModel = StagePaneHeaderModel(
			title: descriptor.title,
			urlString: descriptor.urlString,
			isFocused: descriptor.isFocused,
			canGoBack: descriptor.canGoBack,
			canGoForward: descriptor.canGoForward,
			isLoading: descriptor.isLoading,
			pageThemeColor: descriptor.pageThemeColor
		)
		self.headerModel.tabHandle = descriptor.tabHandle
		self.headerHostingView = NSHostingView(rootView: StagePaneHeaderView(model: headerModel))
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: recoveryModel))
		super.init(frame: .zero)
		wantsLayer = true
		autoresizesSubviews = false
		layer?.cornerRadius = ContentStageView.cornerRadius
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = true

		emptyBackdropGradient.actions = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		emptyBackdropGradient.startPoint = CGPoint(x: 0, y: 1)
		emptyBackdropGradient.endPoint = CGPoint(x: 1, y: 0)
		emptyBackdropGradient.isHidden = true
		layer?.insertSublayer(emptyBackdropGradient, at: 0)

		borderOverlayView.wantsLayer = true
		borderOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
		borderOverlayView.layer?.cornerRadius = ContentStageView.cornerRadius
		borderOverlayView.layer?.cornerCurve = .continuous
		borderOverlayView.layer?.masksToBounds = true

		if #available(macOS 13.0, *) {
			headerHostingView.sizingOptions = []
			recoveryHostingView.sizingOptions = []
		}
		if #available(macOS 13.3, *) {
			headerHostingView.safeAreaRegions = []
			recoveryHostingView.safeAreaRegions = []
		}
		headerHostingView.isHidden = false
		recoveryHostingView.wantsLayer = true
		recoveryHostingView.isHidden = true

		addSubview(webHostView)
		addSubview(recoveryHostingView)
		addSubview(headerHostingView)
		addSubview(borderOverlayView)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyTheme(_ theme: SpaceTheme) {
		let themeChanged = (headerModel.theme != theme)
		headerModel.theme = theme
		syncHeaderChromeAppearance()
		if themeChanged {
			updateBackdropAppearance()
			updateBorderAppearance()
		}
	}

	func setPageThemeColor(_ color: NSColor?) {
		if headerModel.pageThemeColor != color {
			headerModel.pageThemeColor = color
		}
	}

	func update(descriptor: StagePaneDescriptor, theme: SpaceTheme) {
		var backdropNeedsUpdate = false
		var themeChanged = false
		if headerModel.title != descriptor.title {
			headerModel.title = descriptor.title
		}
		if headerModel.urlString != descriptor.urlString {
			headerModel.urlString = descriptor.urlString
		}
		if headerModel.isFocused != descriptor.isFocused {
			headerModel.isFocused = descriptor.isFocused
		}
		if headerModel.canGoBack != descriptor.canGoBack {
			headerModel.canGoBack = descriptor.canGoBack
		}
		if headerModel.canGoForward != descriptor.canGoForward {
			headerModel.canGoForward = descriptor.canGoForward
		}
		if headerModel.isLoading != descriptor.isLoading {
			headerModel.isLoading = descriptor.isLoading
		}
		if headerModel.pageThemeColor != descriptor.pageThemeColor {
			headerModel.pageThemeColor = descriptor.pageThemeColor
		}
		if headerModel.tabHandle != descriptor.tabHandle {
			headerModel.tabHandle = descriptor.tabHandle
		}
		if headerModel.theme != theme {
			headerModel.theme = theme
			themeChanged = true
			backdropNeedsUpdate = true
		}
		syncHeaderChromeAppearance()
		let nextShowsEmpty = descriptor.isEmptyOrBlank
		if showsEmptyBackdrop != nextShowsEmpty {
			showsEmptyBackdrop = nextShowsEmpty
			backdropNeedsUpdate = true
		}
		if backdropNeedsUpdate {
			updateBackdropAppearance()
		}
		if themeChanged {
			updateBorderAppearance()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	func setRecoveryState(_ state: TabRecoveryState) {
		if recoveryModel.state != state {
			recoveryModel.state = state
		}
		let shouldHide = !recoveryModel.isPresented
		if recoveryHostingView.isHidden != shouldHide {
			recoveryHostingView.isHidden = shouldHide
			needsLayout = true
		}
	}

	private func syncHeaderChromeAppearance() {
		let chromeDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: headerModel.theme,
			effectiveAppearance: effectiveAppearance
		)
		let chromeColors = BrowserColors(isDark: chromeDark)
		if headerModel.colors.isDark != chromeColors.isDark {
			headerModel.colors = chromeColors
		}
		if recoveryModel.colors.isDark != chromeColors.isDark {
			recoveryModel.colors = chromeColors
		}
		let targetAppearance = NSAppearance(named: chromeDark ? .darkAqua : .aqua)
		if headerHostingView.appearance?.name != targetAppearance?.name {
			headerHostingView.appearance = targetAppearance
		}
		if recoveryHostingView.appearance?.name != targetAppearance?.name {
			recoveryHostingView.appearance = targetAppearance
		}
	}

	private func updateAppearance() {
		syncHeaderChromeAppearance()
		updateBackdropAppearance()
		updateBorderAppearance()
	}

	private func updateBackdropAppearance() {
		let chromeDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: headerModel.theme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: chromeDark)
		webHostView.isHidden = showsEmptyBackdrop
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if showsEmptyBackdrop {
			layer?.backgroundColor = NSColor.clear.cgColor
			emptyBackdropGradient.colors = BrowserAppearance.emptyStageBackdropColors(
				for: headerModel.theme,
				effectiveAppearance: effectiveAppearance
			)
			emptyBackdropGradient.frame = bounds
			emptyBackdropGradient.isHidden = false
		} else {
			emptyBackdropGradient.isHidden = true
			layer?.backgroundColor = colors.stage.cgColor
		}
		CATransaction.commit()
	}

	private func updateBorderAppearance() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		borderOverlayView.layer?.borderWidth = 0.5
		borderOverlayView.layer?.borderColor = BrowserAppearance.stageBorderColor(
			for: headerModel.theme,
			effectiveAppearance: effectiveAppearance
		).cgColor
		CATransaction.commit()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			removeMouseDownMonitor()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			installMouseDownMonitorIfNeeded()
		} else {
			removeMouseDownMonitor()
		}
	}

	private func installMouseDownMonitorIfNeeded() {
		guard mouseDownMonitor == nil else { return }
		mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
			guard let self,
			      !self.isHiddenOrHasHiddenAncestor,
			      let window = self.window,
			      event.window === window,
			      !self.headerModel.isFocused else {
				return event
			}
			let localPoint = self.convert(event.locationInWindow, from: nil)
			guard self.bounds.contains(localPoint) else {
				return event
			}
			if let hitView = window.contentView?.hitTest(event.locationInWindow),
			   hitView === self || hitView.isDescendant(of: self) {
				if !self.headerHostingView.frame.contains(localPoint) {
					self.headerModel.onFocus?()
				}
			}
			return event
		}
	}

	private func removeMouseDownMonitor() {
		if let mouseDownMonitor {
			NSEvent.removeMonitor(mouseDownMonitor)
			self.mouseDownMonitor = nil
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		if headerHostingView.frame.contains(localPoint) {
			if let hit = headerHostingView.hitTest(localPoint) {
				return hit
			}
			return headerHostingView
		}
		if recoveryModel.isPresented && !recoveryHostingView.isHidden && recoveryHostingView.frame.contains(localPoint) {
			return recoveryHostingView.hitTest(localPoint) ?? recoveryHostingView
		}
		return webHostView.hitTest(localPoint) ?? webHostView
	}

	func setHTML5FullScreen(_ active: Bool, layoutNow: Bool = true) {
		guard isHTML5FullScreen != active else { return }
		isHTML5FullScreen = active
		layer?.cornerRadius = active ? 0 : ContentStageView.cornerRadius
		headerHostingView.isHidden = active
		borderOverlayView.isHidden = active
		needsLayout = true
		if layoutNow && bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	private func syncSubtreeFrames() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		emptyBackdropGradient.frame = bounds
		if isHTML5FullScreen {
			if headerHostingView.frame != .zero { headerHostingView.frame = .zero }
			if webHostView.frame != bounds { webHostView.frame = bounds }
			if recoveryHostingView.frame != bounds { recoveryHostingView.frame = bounds }
			if borderOverlayView.frame != bounds { borderOverlayView.frame = bounds }
			CATransaction.commit()
			return
		}
		let barHeight = min(Self.toolbarHeight, bounds.height)
		let headerRect = NSRect(
			x: 0,
			y: max(0, bounds.height - barHeight),
			width: bounds.width,
			height: barHeight
		)
		let webRect = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: max(0, bounds.height - barHeight)
		)
		if headerHostingView.frame != headerRect { headerHostingView.frame = headerRect }
		if webHostView.frame != webRect { webHostView.frame = webRect }
		if recoveryHostingView.frame != webRect { recoveryHostingView.frame = webRect }
		if borderOverlayView.frame != bounds { borderOverlayView.frame = bounds }
		CATransaction.commit()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		syncSubtreeFrames()
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		syncSubtreeFrames()
	}

	override func layout() {
		super.layout()
		syncSubtreeFrames()
	}

	deinit {
		removeMouseDownMonitor()
	}
}

final class StageSplitDividerView: NSView {
	static let dividerWidth: CGFloat = 8
	private static let dragActivationThreshold: CGFloat = 2.0

	let leftPaneIndex: Int
	private(set) var orientation: SplitOrientation
	private let pillLayer = CALayer()
	private var activeTheme: SpaceTheme = .default
	private var isHovered = false
	private(set) var isDragging = false
	private var didDrag = false
	private var dragStartWindowAxis: CGFloat = 0
	private var lastWindowAxis: CGFloat = 0
	private var trackingArea: NSTrackingArea?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?
	private var appResignObserver: NSObjectProtocol?

	var onDragDelta: ((CGFloat) -> Void)?
	var onDragFinished: (() -> Void)?
	var onDoubleClick: (() -> Void)?

	override var isHidden: Bool {
		didSet {
			if isHidden {
				cancelDragIfNeeded(commit: false)
			}
		}
	}

	init(leftPaneIndex: Int, orientation: SplitOrientation = .horizontal) {
		self.leftPaneIndex = leftPaneIndex
		self.orientation = orientation
		super.init(frame: .zero)
		wantsLayer = true
		pillLayer.cornerRadius = 1.0
		layer?.addSublayer(pillLayer)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			cancelDragIfNeeded(commit: false)
		}
	}

	func setOrientation(_ newOrientation: SplitOrientation) {
		guard orientation != newOrientation else { return }
		orientation = newOrientation
		window?.invalidateCursorRects(for: self)
		needsLayout = true
	}

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	static func pillColor(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance?,
		isDragging: Bool
	) -> NSColor {
		let usesLightInk = BrowserAppearance.usesLightBezelInk(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		if usesLightInk {
			return NSColor(white: 1.0, alpha: isDragging ? 0.80 : 0.62)
		}
		return NSColor(white: 0.0, alpha: isDragging ? 0.58 : 0.42)
	}

	private func updateAppearance() {
		let isActive = isDragging || isHovered
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		pillLayer.isHidden = !isActive
		if isActive {
			pillLayer.backgroundColor = Self.pillColor(
				for: activeTheme,
				effectiveAppearance: effectiveAppearance,
				isDragging: isDragging
			).cgColor
		} else {
			pillLayer.backgroundColor = NSColor.clear.cgColor
		}
		CATransaction.commit()
	}

	override func resetCursorRects() {
		let cursor: NSCursor = (orientation == .vertical) ? .resizeUpDown : .resizeLeftRight
		addCursorRect(bounds, cursor: cursor)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		updateAppearance()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateAppearance()
	}

	override func mouseDown(with event: NSEvent) {
		if event.clickCount >= 2 {
			cancelDragIfNeeded(commit: false)
			onDoubleClick?()
			return
		}
		if isDragging {
			cancelDragIfNeeded(commit: true)
		}
		isDragging = true
		didDrag = false
		let axis = (orientation == .vertical) ? event.locationInWindow.y : event.locationInWindow.x
		dragStartWindowAxis = axis
		lastWindowAxis = axis
		installDragCancellationObservers()
		updateAppearance()
	}

	override func mouseDragged(with event: NSEvent) {
		guard isDragging else { return }
		let currentAxis = (orientation == .vertical) ? event.locationInWindow.y : event.locationInWindow.x
		if !didDrag {
			guard abs(currentAxis - dragStartWindowAxis) >= Self.dragActivationThreshold else {
				return
			}
			didDrag = true
		}
		let delta = (orientation == .vertical) ? (lastWindowAxis - currentAxis) : (currentAxis - lastWindowAxis)
		lastWindowAxis = currentAxis
		if abs(delta) > 0.01 {
			onDragDelta?(delta)
		}
	}

	override func mouseUp(with event: NSEvent) {
		cancelDragIfNeeded(commit: true)
	}

	func cancelDragIfNeeded(commit: Bool = true) {
		guard isDragging else { return }
		let shouldCommit = commit && didDrag
		isDragging = false
		didDrag = false
		removeDragCancellationObservers()
		if let window {
			let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
			isHovered = bounds.contains(localPoint) && window.isKeyWindow
		} else {
			isHovered = false
		}
		updateAppearance()
		if shouldCommit {
			onDragFinished?()
		}
	}

	private func installDragCancellationObservers() {
		removeDragCancellationObservers()
		appResignObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.cancelDragIfNeeded(commit: true)
		}
		if let window {
			windowResignObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.didResignKeyNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.cancelDragIfNeeded(commit: true)
			}
			windowCloseObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.willCloseNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.cancelDragIfNeeded(commit: true)
			}
		}
	}

	private func removeDragCancellationObservers() {
		if let appResignObserver {
			NotificationCenter.default.removeObserver(appResignObserver)
			self.appResignObserver = nil
		}
		if let windowResignObserver {
			NotificationCenter.default.removeObserver(windowResignObserver)
			self.windowResignObserver = nil
		}
		if let windowCloseObserver {
			NotificationCenter.default.removeObserver(windowCloseObserver)
			self.windowCloseObserver = nil
		}
	}

	override func layout() {
		super.layout()
		if orientation == .vertical {
			let pillWidth: CGFloat = min(24, max(12, bounds.width * 0.06))
			let pillHeight: CGFloat = 2
			pillLayer.frame = CGRect(
				x: ((bounds.width - pillWidth) / 2).rounded(),
				y: ((bounds.height - pillHeight) / 2).rounded(),
				width: pillWidth,
				height: pillHeight
			)
		} else {
			let pillWidth: CGFloat = 2
			let pillHeight: CGFloat = min(24, max(12, bounds.height * 0.06))
			pillLayer.frame = CGRect(
				x: ((bounds.width - pillWidth) / 2).rounded(),
				y: ((bounds.height - pillHeight) / 2).rounded(),
				width: pillWidth,
				height: pillHeight
			)
		}
	}

	deinit {
		removeDragCancellationObservers()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
	}
}
