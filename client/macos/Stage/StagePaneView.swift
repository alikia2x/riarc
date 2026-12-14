import AppKit
import SwiftUI

struct StagePaneDescriptor: Equatable {
	let itemID: UUID
	let title: String
	let urlString: String
	let isFocused: Bool
	let hasAttachedWebView: Bool
	let canGoBack: Bool
	let canGoForward: Bool
	let isLoading: Bool

	init(
		itemID: UUID,
		title: String,
		urlString: String,
		isFocused: Bool,
		hasAttachedWebView: Bool = true,
		canGoBack: Bool = false,
		canGoForward: Bool = false,
		isLoading: Bool = false
	) {
		self.itemID = itemID
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.hasAttachedWebView = hasAttachedWebView
		self.canGoBack = canGoBack
		self.canGoForward = canGoForward
		self.isLoading = isLoading
	}

	var isEmptyOrBlank: Bool {
		guard hasAttachedWebView else { return true }
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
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

	weak var sidebarModel: SidebarViewModel?
	var onFocus: (() -> Void)?
	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onEditURL: (() -> Void)?
	var onCopyLink: (() -> Void)?
	var onOpenSiteControls: (() -> Void)?
	var onClose: (() -> Void)?

	init(
		title: String,
		urlString: String,
		isFocused: Bool,
		canGoBack: Bool = false,
		canGoForward: Bool = false,
		isLoading: Bool = false,
		colors: BrowserColors = BrowserAppearance.colors(
			for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
		)
	) {
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.canGoBack = canGoBack
		self.canGoForward = canGoForward
		self.isLoading = isLoading
		self.colors = colors
	}

	var isBlankURL: Bool {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}

	var displayLabel: String {
		let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		if !isBlankURL, let components = URLComponents(string: trimmedURL),
		   let host = components.host, !host.isEmpty {
			let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			let path = components.percentEncodedPath
			let hasMeaningfulPath = !path.isEmpty && path != "/"
			let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
			if hasMeaningfulPath || !query.isEmpty {
				return cleanHost + path + query
			}
			return cleanHost
		}
		if !isBlankURL {
			return trimmedURL
		}
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty && trimmedTitle != "New Tab" {
			return trimmedTitle
		}
		return "Search or Enter URL..."
	}
}

private struct StagePaneToolbarButton: View {
	let symbol: String
	let help: String
	let accessibilityLabel: String
	let symbolSize: CGFloat
	let symbolWeight: Font.Weight
	let foreground: NSColor
	let hoverFill: NSColor
	let enabled: Bool
	let action: () -> Void

	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: symbolWeight))
				.foregroundColor(Color(nsColor: foreground))
				.frame(width: 22, height: 22)
				.background(
					RoundedRectangle(cornerRadius: 5, style: .continuous)
						.fill(Color(nsColor: isHovered && enabled ? hoverFill : .clear))
				)
				.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!enabled)
		.opacity(enabled ? 1.0 : 0.34)
		.onHover { isHovered = $0 }
		.help(help)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

struct StagePaneHeaderView: View {
	@ObservedObject var model: StagePaneHeaderModel
	@State private var urlHovered = false
	@State private var copiedRecently = false
	@State private var siteControlsHovered = false
	@State private var showingSiteControls = false

	private var barBackgroundColor: Color {
		if model.colors.isDark {
			return model.isFocused
				? Color(.sRGB, red: 0.155, green: 0.155, blue: 0.168, opacity: 1.0)
				: Color(.sRGB, red: 0.098, green: 0.098, blue: 0.106, opacity: 1.0)
		} else {
			return model.isFocused
				? Color(.sRGB, red: 0.99, green: 0.99, blue: 0.995, opacity: 1.0)
				: Color(.sRGB, red: 0.935, green: 0.935, blue: 0.945, opacity: 1.0)
		}
	}

	private var focusedTopHighlightColor: Color {
		if model.theme.style != .default {
			return SidebarAppearance.focusRingColor(for: model.theme)
				.opacity(model.colors.isDark ? 0.55 : 0.45)
		}
		return model.colors.isDark
			? Color.white.opacity(0.24)
			: Color.black.opacity(0.16)
	}

	private var iconForeground: NSColor {
		model.isFocused ? model.colors.toolbarIcon : model.colors.mutedText
	}

	private var urlTextColor: Color {
		if model.isBlankURL {
			return Color(nsColor: model.colors.placeholder)
		}
		return Color(nsColor: model.isFocused ? model.colors.text : model.colors.secondaryText)
	}

	var body: some View {
		ZStack(alignment: .bottom) {
			VStack(spacing: 0) {
				if model.isFocused {
					Rectangle()
						.fill(focusedTopHighlightColor)
						.frame(height: 1.5)
				} else {
					Color.clear.frame(height: 1.5)
				}

				HStack(spacing: 4) {
					HStack(spacing: 1) {
						StagePaneToolbarButton(
							symbol: "arrow.left",
							help: "Back",
							accessibilityLabel: "Pane Back",
							symbolSize: 11,
							symbolWeight: .medium,
							foreground: iconForeground,
							hoverFill: model.colors.hover,
							enabled: model.canGoBack
						) {
							model.onBack?()
						}

						StagePaneToolbarButton(
							symbol: "arrow.right",
							help: "Forward",
							accessibilityLabel: "Pane Forward",
							symbolSize: 11,
							symbolWeight: .medium,
							foreground: iconForeground,
							hoverFill: model.colors.hover,
							enabled: model.canGoForward
						) {
							model.onForward?()
						}

						StagePaneToolbarButton(
							symbol: model.isLoading ? "xmark" : "arrow.clockwise",
							help: model.isLoading ? "Stop Loading" : "Reload",
							accessibilityLabel: model.isLoading ? "Stop Loading Pane" : "Reload Pane",
							symbolSize: 10.5,
							symbolWeight: .medium,
							foreground: iconForeground,
							hoverFill: model.colors.hover,
							enabled: true
						) {
							model.onReload?()
						}
					}

					Button {
						model.onEditURL?()
					} label: {
						HStack(spacing: 5) {
							Spacer(minLength: 0)
							if model.isBlankURL {
								Image(systemName: "magnifyingglass")
									.font(.system(size: 10, weight: .medium))
									.foregroundColor(Color(nsColor: model.colors.placeholder))
							}
							Text(model.displayLabel)
								.font(.system(size: 11.5, weight: model.isFocused ? .medium : .regular))
								.foregroundColor(urlTextColor)
								.lineLimit(1)
								.truncationMode(.tail)
							Spacer(minLength: 0)
						}
						.padding(.horizontal, 6)
						.frame(maxWidth: .infinity)
						.frame(height: 22)
						.background(
							RoundedRectangle(cornerRadius: 5, style: .continuous)
								.fill(
									urlHovered
										? Color(nsColor: model.colors.hover)
										: (model.isFocused ? Color(nsColor: model.colors.location).opacity(0.45) : Color.clear)
								)
						)
						.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { urlHovered = $0 }
					.help(model.isBlankURL ? "Search or Enter URL" : model.urlString)
					.accessibilityLabel(Text("Pane Address: \(model.displayLabel)"))

					HStack(spacing: 1) {
						StagePaneToolbarButton(
							symbol: copiedRecently ? "checkmark" : "link",
							help: "Copy Link",
							accessibilityLabel: "Copy Pane Link",
							symbolSize: 10.5,
							symbolWeight: .medium,
							foreground: iconForeground,
							hoverFill: model.colors.hover,
							enabled: !model.isBlankURL
						) {
							model.onCopyLink?()
							copiedRecently = true
							DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
								copiedRecently = false
							}
						}

						Button {
							model.onOpenSiteControls?()
							if model.sidebarModel != nil {
								showingSiteControls = true
							}
						} label: {
							ArcSiteControlsIconView(
								foreground: Color(nsColor: showingSiteControls ? model.colors.text : iconForeground)
							)
							.scaleEffect(0.88)
							.frame(width: 22, height: 22)
							.background(
								RoundedRectangle(cornerRadius: 5, style: .continuous)
									.fill(
										Color(
											nsColor: showingSiteControls
												? model.colors.selected
												: (siteControlsHovered && !model.isBlankURL ? model.colors.hover : .clear)
										)
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
						}
						.buttonStyle(.plain)
						.focusable(false)
						.disabled(model.isBlankURL)
						.opacity(model.isBlankURL ? 0.34 : 1.0)
						.onHover { siteControlsHovered = $0 }
						.help("Site Controls")
						.accessibilityLabel(Text("Pane Site Controls"))
						.popover(isPresented: $showingSiteControls, arrowEdge: .bottom) {
							if let sidebarModel = model.sidebarModel {
								SidebarSiteControlsView(model: sidebarModel, isPresented: $showingSiteControls)
									.sidebarPopoverAppearance(for: model.theme)
							}
						}

						StagePaneToolbarButton(
							symbol: "xmark",
							help: "Close Split Pane",
							accessibilityLabel: "Close Split Pane",
							symbolSize: 10,
							symbolWeight: .semibold,
							foreground: iconForeground,
							hoverFill: model.colors.closeHover,
							enabled: true
						) {
							model.onClose?()
						}
					}
				}
				.padding(.horizontal, 6)
				.frame(maxHeight: .infinity)
			}

			Rectangle()
				.fill(Color(nsColor: model.colors.border).opacity(model.isFocused ? 0.85 : 0.55))
				.frame(height: 0.5)
		}
		.frame(height: StagePaneView.toolbarHeight)
		.background(barBackgroundColor)
		.contentShape(Rectangle())
		.onTapGesture {
			model.onFocus?()
		}
		.onValueChange(of: model.isFocused) { focused in
			if !focused {
				showingSiteControls = false
			}
		}
	}
}

final class StagePaneView: NSView {
	static let toolbarHeight: CGFloat = 29

	let itemID: UUID
	let webHostView = StageWebHostView()
	let headerModel: StagePaneHeaderModel
	let emptyBackdropGradient = CAGradientLayer()
	private(set) var showsEmptyBackdrop: Bool
	private(set) var isHTML5FullScreen = false
	private let borderOverlayView = PassThroughChromeView()
	let headerHostingView: NSHostingView<StagePaneHeaderView>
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
			isLoading: descriptor.isLoading
		)
		self.headerHostingView = NSHostingView(rootView: StagePaneHeaderView(model: headerModel))
		super.init(frame: .zero)
		wantsLayer = true
		autoresizesSubviews = false
		layer?.cornerRadius = ContentStageView.cornerRadius
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = true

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
		}
		if #available(macOS 13.3, *) {
			headerHostingView.safeAreaRegions = []
		}
		headerHostingView.isHidden = false

		addSubview(webHostView)
		addSubview(headerHostingView)
		addSubview(borderOverlayView)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyTheme(_ theme: SpaceTheme) {
		guard headerModel.theme != theme else { return }
		headerModel.theme = theme
		updateBackdropAppearance()
		updateBorderAppearance()
	}

	func update(descriptor: StagePaneDescriptor, theme: SpaceTheme) {
		var borderNeedsUpdate = false
		var backdropNeedsUpdate = false
		if headerModel.title != descriptor.title {
			headerModel.title = descriptor.title
		}
		if headerModel.urlString != descriptor.urlString {
			headerModel.urlString = descriptor.urlString
		}
		if headerModel.isFocused != descriptor.isFocused {
			headerModel.isFocused = descriptor.isFocused
			borderNeedsUpdate = true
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
		if headerModel.theme != theme {
			headerModel.theme = theme
			borderNeedsUpdate = true
			backdropNeedsUpdate = true
		}
		let nextShowsEmpty = descriptor.isEmptyOrBlank
		if showsEmptyBackdrop != nextShowsEmpty {
			showsEmptyBackdrop = nextShowsEmpty
			backdropNeedsUpdate = true
		}
		if backdropNeedsUpdate {
			updateBackdropAppearance()
		}
		if borderNeedsUpdate {
			updateBorderAppearance()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		headerModel.colors = colors
		updateBackdropAppearance()
		updateBorderAppearance()
	}

	private func updateBackdropAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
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
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if headerModel.isFocused {
			borderOverlayView.layer?.borderWidth = 1.0
			if headerModel.theme.style == .default {
				borderOverlayView.layer?.borderColor = colors.stageFocusedPaneBorder.cgColor
			} else {
				borderOverlayView.layer?.borderColor = colors.focusRingColor(for: headerModel.theme)
					.withAlphaComponent(0.42).cgColor
			}
		} else {
			borderOverlayView.layer?.borderWidth = 0.5
			borderOverlayView.layer?.borderColor = BrowserAppearance.stageBorderColor(
				for: headerModel.theme,
				effectiveAppearance: effectiveAppearance
			).cgColor
		}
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
		return webHostView.hitTest(localPoint) ?? webHostView
	}

	func setHTML5FullScreen(_ active: Bool) {
		guard isHTML5FullScreen != active else { return }
		isHTML5FullScreen = active
		layer?.cornerRadius = active ? 0 : ContentStageView.cornerRadius
		headerHostingView.isHidden = active
		borderOverlayView.isHidden = active
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		emptyBackdropGradient.frame = bounds
		CATransaction.commit()
		if isHTML5FullScreen {
			headerHostingView.frame = .zero
			webHostView.frame = bounds
			borderOverlayView.frame = bounds
			return
		}
		let barHeight = min(Self.toolbarHeight, bounds.height)
		headerHostingView.frame = NSRect(
			x: 0,
			y: max(0, bounds.height - barHeight),
			width: bounds.width,
			height: barHeight
		)
		webHostView.frame = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: max(0, bounds.height - barHeight)
		)
		borderOverlayView.frame = bounds
	}

	deinit {
		removeMouseDownMonitor()
	}
}

final class StageSplitDividerView: NSView {
	static let dividerWidth: CGFloat = 6

	let leftPaneIndex: Int
	private(set) var orientation: SplitOrientation
	private let pillLayer = CALayer()
	private var activeTheme: SpaceTheme = .default
	private var isHovered = false
	private var isDragging = false
	private var lastWindowAxis: CGFloat = 0
	private var trackingArea: NSTrackingArea?

	var onDragDelta: ((CGFloat) -> Void)?
	var onDragFinished: (() -> Void)?

	init(leftPaneIndex: Int, orientation: SplitOrientation = .horizontal) {
		self.leftPaneIndex = leftPaneIndex
		self.orientation = orientation
		super.init(frame: .zero)
		wantsLayer = true
		pillLayer.cornerRadius = 1.5
		layer?.addSublayer(pillLayer)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		let alpha: CGFloat = (isDragging || isHovered) ? 0.55 : 0.24
		if activeTheme.style == .default {
			pillLayer.backgroundColor = colors.mutedText.withAlphaComponent(alpha).cgColor
		} else {
			let accent = colors.focusRingColor(for: activeTheme)
			pillLayer.backgroundColor = accent.withAlphaComponent(alpha).cgColor
		}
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
		isDragging = true
		lastWindowAxis = (orientation == .vertical) ? event.locationInWindow.y : event.locationInWindow.x
		updateAppearance()
	}

	override func mouseDragged(with event: NSEvent) {
		guard isDragging else { return }
		let currentAxis = (orientation == .vertical) ? event.locationInWindow.y : event.locationInWindow.x
		let delta = (orientation == .vertical) ? (lastWindowAxis - currentAxis) : (currentAxis - lastWindowAxis)
		lastWindowAxis = currentAxis
		if abs(delta) > 0.01 {
			onDragDelta?(delta)
		}
	}

	override func mouseUp(with event: NSEvent) {
		guard isDragging else { return }
		isDragging = false
		updateAppearance()
		onDragFinished?()
	}

	override func layout() {
		super.layout()
		if orientation == .vertical {
			let pillWidth = min(32, max(16, bounds.width * 0.06))
			let pillHeight: CGFloat = 3
			pillLayer.frame = CGRect(
				x: ((bounds.width - pillWidth) / 2).rounded(),
				y: ((bounds.height - pillHeight) / 2).rounded(),
				width: pillWidth,
				height: pillHeight
			)
		} else {
			let pillWidth: CGFloat = 3
			let pillHeight = min(32, max(16, bounds.height * 0.06))
			pillLayer.frame = CGRect(
				x: ((bounds.width - pillWidth) / 2).rounded(),
				y: ((bounds.height - pillHeight) / 2).rounded(),
				width: pillWidth,
				height: pillHeight
			)
		}
	}

	deinit {
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
	}
}
