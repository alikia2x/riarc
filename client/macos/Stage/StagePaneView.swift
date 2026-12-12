import AppKit
import SwiftUI

struct StagePaneDescriptor: Equatable {
	let itemID: UUID
	let title: String
	let urlString: String
	let isFocused: Bool
	let hasAttachedWebView: Bool

	init(
		itemID: UUID,
		title: String,
		urlString: String,
		isFocused: Bool,
		hasAttachedWebView: Bool = true
	) {
		self.itemID = itemID
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.hasAttachedWebView = hasAttachedWebView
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
	@Published var isHovered: Bool = false
	@Published var colors: BrowserColors
	@Published var theme: SpaceTheme = .default

	var onFocus: (() -> Void)?
	var onClose: (() -> Void)?

	init(
		title: String,
		urlString: String,
		isFocused: Bool,
		colors: BrowserColors = BrowserAppearance.colors(
			for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
		)
	) {
		self.title = title
		self.urlString = urlString
		self.isFocused = isFocused
		self.colors = colors
	}

	var displayLabel: String {
		if !urlString.isEmpty, urlString.lowercased() != "about:blank",
		   let host = URL(string: urlString)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? "New Tab" : trimmed
	}
}

struct StagePaneHeaderView: View {
	@ObservedObject var model: StagePaneHeaderModel

	var body: some View {
		Group {
			if model.isHovered {
				HStack(spacing: 6) {
					Circle()
						.fill(
							model.isFocused
								? SidebarAppearance.focusRingColor(for: model.theme)
								: Color(nsColor: model.colors.mutedText).opacity(0.45)
						)
						.frame(width: 6, height: 6)

					Text(model.displayLabel)
						.font(.system(size: 11, weight: .medium))
						.foregroundColor(Color(nsColor: model.colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					Spacer(minLength: 0)

					Button {
						model.onClose?()
					} label: {
						Image(systemName: "xmark")
							.font(.system(size: 10, weight: .semibold))
							.foregroundColor(Color(nsColor: model.colors.secondaryText))
							.frame(width: 18, height: 18)
							.background(
								Circle()
									.fill(Color(nsColor: model.colors.hover))
							)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Close Split Pane")
					.accessibilityLabel(Text("Close Split Pane"))
				}
				.padding(.horizontal, 10)
				.frame(height: 26)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(Color(nsColor: model.colors.popoverBackground).opacity(0.92))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(Color(nsColor: model.colors.border), lineWidth: 0.5)
				)
				.shadow(
					color: Color.black.opacity(model.colors.isDark ? 0.30 : 0.10),
					radius: 6,
					y: 2
				)
				.padding(.horizontal, 8)
				.padding(.top, 6)
				.contentShape(Rectangle())
				.onTapGesture {
					model.onFocus?()
				}
				.transition(.opacity)
			} else {
				Color.clear
			}
		}
		.animation(.easeInOut(duration: 0.12), value: model.isHovered)
	}
}

final class StagePaneView: NSView {
	static let topHoverZoneHeight: CGFloat = 36

	let itemID: UUID
	let webHostView = StageWebHostView()
	let headerModel: StagePaneHeaderModel
	let emptyBackdropGradient = CAGradientLayer()
	private(set) var showsEmptyBackdrop: Bool
	private let borderOverlayView = PassThroughChromeView()
	private let headerHostingView: NSHostingView<StagePaneHeaderView>
	private var trackingArea: NSTrackingArea?
	private var mouseDownMonitor: Any?

	var isHeaderOverlayVisible: Bool {
		!headerHostingView.isHidden && headerModel.isHovered
	}

	init(descriptor: StagePaneDescriptor) {
		self.itemID = descriptor.itemID
		self.showsEmptyBackdrop = descriptor.isEmptyOrBlank
		self.headerModel = StagePaneHeaderModel(
			title: descriptor.title,
			urlString: descriptor.urlString,
			isFocused: descriptor.isFocused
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
		headerHostingView.isHidden = true

		addSubview(webHostView)
		addSubview(borderOverlayView)
		addSubview(headerHostingView)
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
					.withAlphaComponent(0.35).cgColor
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

	private var topHoverZoneRect: NSRect {
		let zoneHeight = min(Self.topHoverZoneHeight, bounds.height)
		return NSRect(
			x: 0,
			y: max(0, bounds.height - zoneHeight),
			width: bounds.width,
			height: zoneHeight
		)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: topHoverZoneRect,
			options: [.mouseEnteredAndExited, .activeInKeyWindow],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		setHeaderHovered(true)
	}

	override func mouseExited(with event: NSEvent) {
		setHeaderHovered(false)
	}

	func setHeaderHovered(_ hovered: Bool) {
		headerModel.isHovered = hovered
		headerHostingView.isHidden = !hovered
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
				if !(self.headerModel.isHovered && self.headerHostingView.frame.contains(localPoint)) {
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
		if headerModel.isHovered && headerHostingView.frame.contains(localPoint) {
			if let hit = headerHostingView.hitTest(localPoint) {
				return hit
			}
		}
		return webHostView.hitTest(localPoint) ?? webHostView
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		emptyBackdropGradient.frame = bounds
		CATransaction.commit()
		webHostView.frame = bounds
		borderOverlayView.frame = bounds
		let headerHeight: CGFloat = 34
		headerHostingView.frame = NSRect(
			x: 0,
			y: max(0, bounds.height - headerHeight),
			width: bounds.width,
			height: min(headerHeight, bounds.height)
		)
	}

	deinit {
		removeMouseDownMonitor()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
	}
}

final class StageSplitDividerView: NSView {
	static let dividerWidth: CGFloat = 6

	let leftPaneIndex: Int
	private let pillLayer = CALayer()
	private var activeTheme: SpaceTheme = .default
	private var isHovered = false
	private var isDragging = false
	private var lastWindowX: CGFloat = 0
	private var trackingArea: NSTrackingArea?

	var onDragDelta: ((CGFloat) -> Void)?
	var onDragFinished: (() -> Void)?

	init(leftPaneIndex: Int) {
		self.leftPaneIndex = leftPaneIndex
		super.init(frame: .zero)
		wantsLayer = true
		pillLayer.cornerRadius = 1.5
		layer?.addSublayer(pillLayer)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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
		addCursorRect(bounds, cursor: .resizeLeftRight)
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
		lastWindowX = event.locationInWindow.x
		updateAppearance()
	}

	override func mouseDragged(with event: NSEvent) {
		guard isDragging else { return }
		let currentX = event.locationInWindow.x
		let delta = currentX - lastWindowX
		lastWindowX = currentX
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
		let pillWidth: CGFloat = 3
		let pillHeight = min(32, max(16, bounds.height * 0.06))
		pillLayer.frame = CGRect(
			x: ((bounds.width - pillWidth) / 2).rounded(),
			y: ((bounds.height - pillHeight) / 2).rounded(),
			width: pillWidth,
			height: pillHeight
		)
	}

	deinit {
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
	}
}
