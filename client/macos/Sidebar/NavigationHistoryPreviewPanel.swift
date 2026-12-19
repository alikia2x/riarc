import AppKit
import ObjectiveC
import SwiftUI

enum NavigationHistoryDirection: Equatable {
	case back
	case forward

	var command: BrowserCommand {
		switch self {
		case .back: return .back()
		case .forward: return .forward()
		}
	}

	var symbolName: String {
		switch self {
		case .back: return "arrow.left"
		case .forward: return "arrow.right"
		}
	}

	var accessibilityTitle: String {
		switch self {
		case .back: return "Back"
		case .forward: return "Forward"
		}
	}
}

struct NavigationHistoryPreviewEntry: Equatable {
	let index: Int
	let title: String
	let url: String
	let favicon: NSImage?

	static func == (lhs: NavigationHistoryPreviewEntry, rhs: NavigationHistoryPreviewEntry) -> Bool {
		lhs.index == rhs.index
			&& lhs.title == rhs.title
			&& lhs.url == rhs.url
			&& lhs.favicon === rhs.favicon
	}
}

enum NavigationHistoryPreviewLayout {
	static let shadowPadding: CGFloat = 32
	static let arrowWidth: CGFloat = 12
	static let arrowHeight: CGFloat = 6
	static let cardCornerRadius: CGFloat = 12
	static let buttonGapY: CGFloat = 3
	static let rowHeight: CGFloat = 32
	static let rowSpacing: CGFloat = 1
	static let cardHorizontalPadding: CGFloat = 6
	static let cardVerticalPadding: CGFloat = 7
	static let rowHorizontalPadding: CGFloat = 10
	static let faviconSize: CGFloat = 16
	static let faviconTextSpacing: CGFloat = 10
	static let minCardWidth: CGFloat = 104
	static let maxCardWidth: CGFloat = 276
	static let maxVisibleRows: Int = 10

	static var maxListViewportHeight: CGFloat {
		CGFloat(maxVisibleRows) * rowHeight + CGFloat(max(0, maxVisibleRows - 1)) * rowSpacing
	}

	static func opaqueCardSurfaceColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1.0)
			: NSColor(srgbRed: 0.99, green: 0.99, blue: 0.995, alpha: 1.0)
	}

	static func cardMetrics(for entries: [NavigationHistoryPreviewEntry]) -> (cardSize: NSSize, listViewportHeight: CGFloat, isScrollable: Bool) {
		let count = max(1, entries.count)
		let font = NSFont.systemFont(ofSize: 13, weight: .medium)
		let attributes: [NSAttributedString.Key: Any] = [.font: font]
		var widestText: CGFloat = 0
		for entry in entries {
			let label = entry.title.isEmpty ? entry.url : entry.title
			let measured = ceil((label as NSString).size(withAttributes: attributes).width)
			if measured > widestText {
				widestText = measured
			}
		}
		let chromeHorizontal = (cardHorizontalPadding + rowHorizontalPadding) * 2
			+ faviconSize
			+ faviconTextSpacing
			+ 8
		let cardWidth = min(maxCardWidth, max(minCardWidth, (widestText + chromeHorizontal).rounded(.up)))
		let totalListHeight = CGFloat(count) * rowHeight + CGFloat(max(0, count - 1)) * rowSpacing
		let isScrollable = count > maxVisibleRows
		let viewportHeight = min(totalListHeight, maxListViewportHeight)
		let cardHeight = arrowHeight + cardVerticalPadding * 2 + viewportHeight
		return (
			cardSize: NSSize(width: cardWidth, height: cardHeight.rounded(.up)),
			listViewportHeight: viewportHeight.rounded(.up),
			isScrollable: isScrollable
		)
	}

	enum ArrowEdge: Equatable {
		case top
		case bottom
	}

	struct Geometry: Equatable {
		let origin: NSPoint
		let arrowCenterX: CGFloat
		let arrowEdge: ArrowEdge
	}

	static func panelGeometry(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> Geometry {
		let contentWidth = max(40, panelSize.width - shadowPadding * 2)
		let contentHeight = max(28, panelSize.height - shadowPadding * 2)
		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)

		var contentX = anchorRectInScreen.midX - contentWidth / 2
		contentX = min(
			max(safeBounds.minX, contentX),
			max(safeBounds.minX, safeBounds.maxX - contentWidth)
		)

		var contentY = anchorRectInScreen.minY - buttonGapY - contentHeight
		var arrowEdge: ArrowEdge = .top
		if contentY < safeBounds.minY {
			contentY = anchorRectInScreen.maxY + buttonGapY
			arrowEdge = .bottom
		}
		contentY = min(
			max(safeBounds.minY, contentY),
			max(safeBounds.minY, safeBounds.maxY - contentHeight)
		)

		let minArrowX = min(contentWidth / 2, cardCornerRadius + arrowWidth / 2 + 4)
		let maxArrowX = max(minArrowX, contentWidth - minArrowX)
		let rawArrowX = anchorRectInScreen.midX - contentX
		let clampedArrowX = min(max(minArrowX, rawArrowX), maxArrowX)

		return Geometry(
			origin: NSPoint(
				x: (contentX - shadowPadding).rounded(),
				y: (contentY - shadowPadding).rounded()
			),
			arrowCenterX: clampedArrowX.rounded(),
			arrowEdge: arrowEdge
		)
	}
}

final class NavigationHistoryPreviewPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

final class NavigationHistoryPopoverModel: ObservableObject {
	@Published var entries: [NavigationHistoryPreviewEntry] = []
	@Published var faviconsByURLKey: [String: NSImage] = [:]
	@Published var isDark: Bool = true
	@Published var arrowCenterX: CGFloat? = nil
	@Published var arrowEdge: NavigationHistoryPreviewLayout.ArrowEdge = .top
	@Published var cardWidth: CGFloat = 220
	@Published var listViewportHeight: CGFloat = NavigationHistoryPreviewLayout.rowHeight
	@Published var isScrollable: Bool = false
	@Published var hoveredEntryIndex: Int? = nil

	var onSelectEntry: ((Int) -> Void)?
	var onHoverChanged: ((Bool) -> Void)?

	func resolvedFavicon(for entry: NavigationHistoryPreviewEntry) -> NSImage? {
		if let inline = entry.favicon {
			return inline
		}
		guard let key = FaviconStore.canonicalURL(entry.url) else { return nil }
		return faviconsByURLKey[key]
	}
}

final class NavigationHistoryPreviewController {
	static let shared = NavigationHistoryPreviewController()
	static let defaultHoverDelay: TimeInterval = 0.28
	static let pointerHandoffGraceDelay: TimeInterval = 0.22
	static let popoverExitGraceDelay: TimeInterval = 0.14

	private var panel: NavigationHistoryPreviewPanel?
	private var hostingController: NSHostingController<NavigationHistoryPreviewCardView>?
	private let model = NavigationHistoryPopoverModel()
	private weak var attachedParentWindow: NSWindow?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var hoverDismissWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0
	private var requestedFaviconKeys: Set<String> = []
	private var activeSelectHandler: ((Int) -> Void)?
	private var activeCardFrameInPanel: NSRect = .zero
	private var eventMonitor: Any?
	private var appResignObserver: NSObjectProtocol?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?

	private(set) var activeEntries: [NavigationHistoryPreviewEntry] = []
	private(set) var pendingEntries: [NavigationHistoryPreviewEntry] = []
	private(set) var activeArrowEdge: NavigationHistoryPreviewLayout.ArrowEdge?
	private(set) var isVisible = false
	private(set) var isAnchorHovered = false
	private(set) var isPopoverHovered = false
	private(set) var isPinnedUntilExplicitDismiss = false

	var activeEntry: NavigationHistoryPreviewEntry? {
		activeEntries.first
	}

	var pendingEntry: NavigationHistoryPreviewEntry? {
		pendingEntries.first
	}

	var activePanel: NavigationHistoryPreviewPanel? {
		isVisible ? panel : nil
	}

	var contentLayer: CALayer? {
		hostingController?.view.layer
	}

	func resolvedFavicon(for entry: NavigationHistoryPreviewEntry) -> NSImage? {
		model.resolvedFavicon(for: entry)
	}

	func scheduleShow(
		ownerID: UUID,
		entry: NavigationHistoryPreviewEntry,
		anchorView: NSView,
		isDark: Bool,
		delay: TimeInterval = NavigationHistoryPreviewController.defaultHoverDelay
	) {
		scheduleShow(
			ownerID: ownerID,
			entries: [entry],
			anchorView: anchorView,
			isDark: isDark,
			delay: delay,
			pinnedUntilExplicitDismiss: false,
			faviconAsyncProvider: nil,
			onSelectIndex: nil
		)
	}

	func scheduleShow(
		ownerID: UUID,
		entries: [NavigationHistoryPreviewEntry],
		anchorView: NSView,
		isDark: Bool,
		delay: TimeInterval = NavigationHistoryPreviewController.defaultHoverDelay,
		pinnedUntilExplicitDismiss: Bool = false,
		faviconAsyncProvider: ((String, @escaping (NSImage?) -> Void) -> Void)? = nil,
		onSelectIndex: ((Int) -> Void)? = nil
	) {
		guard !entries.isEmpty else {
			cancelOrHide(ownerID: ownerID)
			return
		}
		showWorkItem?.cancel()
		showWorkItem = nil
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		isAnchorHovered = true
		pendingEntries = entries
		installDismissMonitors(for: anchorView.window)

		if delay <= 0 {
			presentNow(
				ownerID: ownerID,
				entries: entries,
				anchorView: anchorView,
				isDark: isDark,
				pinnedUntilExplicitDismiss: pinnedUntilExplicitDismiss,
				faviconAsyncProvider: faviconAsyncProvider,
				onSelectIndex: onSelectIndex
			)
			return
		}

		let work = DispatchWorkItem { [weak self, weak anchorView] in
			guard let self,
			      self.generation == expectedGeneration,
			      self.activeOwnerID == ownerID,
			      let anchorView,
			      let window = anchorView.window,
			      !anchorView.isHiddenOrHasHiddenAncestor else {
				return
			}
			let pointerInWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
			let localPoint = anchorView.convert(pointerInWindow, from: nil)
			guard anchorView.bounds.insetBy(dx: -2, dy: -2).contains(localPoint) else {
				self.cancelOrHide(ownerID: ownerID)
				return
			}
			self.presentNow(
				ownerID: ownerID,
				entries: entries,
				anchorView: anchorView,
				isDark: isDark,
				pinnedUntilExplicitDismiss: pinnedUntilExplicitDismiss,
				faviconAsyncProvider: faviconAsyncProvider,
				onSelectIndex: onSelectIndex
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	func anchorDidExit(
		ownerID: UUID,
		graceDelay: TimeInterval = NavigationHistoryPreviewController.pointerHandoffGraceDelay
	) {
		guard activeOwnerID == ownerID else { return }
		isAnchorHovered = false
		if !isVisible {
			hideImmediately()
			return
		}
		if isPinnedUntilExplicitDismiss || isPopoverHovered {
			return
		}
		scheduleHoverDismiss(after: graceDelay)
	}

	func popoverDidEnter() {
		guard isVisible else { return }
		isPopoverHovered = true
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
	}

	func popoverDidExit(graceDelay: TimeInterval = NavigationHistoryPreviewController.popoverExitGraceDelay) {
		isPopoverHovered = false
		guard isVisible, !isAnchorHovered, !isPinnedUntilExplicitDismiss else { return }
		scheduleHoverDismiss(after: graceDelay)
	}

	func selectEntry(atHistoryIndex index: Int) {
		let handler = activeSelectHandler
		hideImmediately()
		handler?(index)
	}

	func cancelOrHide(ownerID: UUID) {
		guard activeOwnerID == ownerID else { return }
		hideImmediately()
	}

	func dismissFromViewUpdate() {
		let hasPendingWork = showWorkItem != nil || hoverDismissWorkItem != nil
		let hasState = isVisible
			|| activeOwnerID != nil
			|| !pendingEntries.isEmpty
			|| !activeEntries.isEmpty
			|| attachedParentWindow != nil
			|| eventMonitor != nil
			|| appResignObserver != nil
			|| windowResignObserver != nil
			|| windowCloseObserver != nil
			|| !model.entries.isEmpty
			|| !model.faviconsByURLKey.isEmpty
			|| model.hoveredEntryIndex != nil
		guard hasPendingWork || hasState else { return }
		generation &+= 1
		let expectedGeneration = generation
		showWorkItem?.cancel()
		showWorkItem = nil
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
		DispatchQueue.main.async { [weak self] in
			guard let self, self.generation == expectedGeneration else { return }
			self.hideImmediately()
		}
	}

	func resetForTesting() {
		hideImmediately()
		if let panel {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			panel.orderOut(nil)
			panel.contentViewController = nil
		}
		attachedParentWindow = nil
		hostingController = nil
		panel = nil
	}

	func hideImmediately() {
		let isAlreadyIdle = !isVisible
			&& activeOwnerID == nil
			&& pendingEntries.isEmpty
			&& activeEntries.isEmpty
			&& activeArrowEdge == nil
			&& activeSelectHandler == nil
			&& activeCardFrameInPanel == .zero
			&& !isAnchorHovered
			&& !isPopoverHovered
			&& !isPinnedUntilExplicitDismiss
			&& requestedFaviconKeys.isEmpty
			&& showWorkItem == nil
			&& hoverDismissWorkItem == nil
			&& model.entries.isEmpty
			&& model.faviconsByURLKey.isEmpty
			&& model.hoveredEntryIndex == nil
			&& model.onSelectEntry == nil
			&& model.onHoverChanged == nil
			&& attachedParentWindow == nil
			&& eventMonitor == nil
			&& appResignObserver == nil
			&& windowResignObserver == nil
			&& windowCloseObserver == nil
		if isAlreadyIdle {
			return
		}
		generation &+= 1
		showWorkItem?.cancel()
		showWorkItem = nil
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
		activeOwnerID = nil
		pendingEntries = []
		activeEntries = []
		activeArrowEdge = nil
		activeSelectHandler = nil
		activeCardFrameInPanel = .zero
		isVisible = false
		isAnchorHovered = false
		isPopoverHovered = false
		isPinnedUntilExplicitDismiss = false
		requestedFaviconKeys.removeAll()
		if !model.entries.isEmpty {
			model.entries = []
		}
		if !model.faviconsByURLKey.isEmpty {
			model.faviconsByURLKey = [:]
		}
		if model.hoveredEntryIndex != nil {
			model.hoveredEntryIndex = nil
		}
		model.onSelectEntry = nil
		model.onHoverChanged = nil
		removeDismissMonitors()
		if let panel {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
	}

	private func scheduleHoverDismiss(after delay: TimeInterval) {
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
		let expectedGeneration = generation
		if delay <= 0 {
			if !isAnchorHovered && !isPopoverHovered && !isPinnedUntilExplicitDismiss {
				hideImmediately()
			}
			return
		}
		let work = DispatchWorkItem { [weak self] in
			guard let self,
			      self.generation == expectedGeneration,
			      self.isVisible,
			      !self.isAnchorHovered,
			      !self.isPopoverHovered,
			      !self.isPinnedUntilExplicitDismiss else {
				return
			}
			self.hideImmediately()
		}
		hoverDismissWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	private func presentNow(
		ownerID: UUID,
		entries: [NavigationHistoryPreviewEntry],
		anchorView: NSView,
		isDark: Bool,
		pinnedUntilExplicitDismiss: Bool,
		faviconAsyncProvider: ((String, @escaping (NSImage?) -> Void) -> Void)?,
		onSelectIndex: ((Int) -> Void)?
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor,
		      !entries.isEmpty else {
			hideImmediately()
			return
		}
		ArcTooltipController.shared.hideImmediately()
		showWorkItem = nil
		hoverDismissWorkItem?.cancel()
		hoverDismissWorkItem = nil
		pendingEntries = []
		activeOwnerID = ownerID
		activeEntries = entries
		activeSelectHandler = onSelectIndex
		isPinnedUntilExplicitDismiss = pinnedUntilExplicitDismiss
		isPopoverHovered = false

		let panel = ensurePanel()
		guard let hostingController else { return }

		let metrics = NavigationHistoryPreviewLayout.cardMetrics(for: entries)
		let pad = NavigationHistoryPreviewLayout.shadowPadding
		let panelSize = NSSize(
			width: metrics.cardSize.width + pad * 2,
			height: metrics.cardSize.height + pad * 2
		)

		let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorRectInScreen = parentWindow.convertToScreen(anchorRectInWindow)
		let visibleScreen = parentWindow.screen?.visibleFrame
			?? NSScreen.main?.visibleFrame
			?? NSRect(x: 0, y: 0, width: 1440, height: 900)

		let geometry = NavigationHistoryPreviewLayout.panelGeometry(
			anchorRectInScreen: anchorRectInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)

		activeArrowEdge = geometry.arrowEdge
		activeCardFrameInPanel = NSRect(
			x: pad,
			y: pad,
			width: metrics.cardSize.width,
			height: metrics.cardSize.height
		)

		requestedFaviconKeys.removeAll()
		var initialFavicons: [String: NSImage] = [:]
		for entry in entries {
			if let image = entry.favicon, let key = FaviconStore.canonicalURL(entry.url) {
				initialFavicons[key] = image
			}
		}

		model.entries = entries
		model.faviconsByURLKey = initialFavicons
		model.isDark = isDark
		model.arrowCenterX = geometry.arrowCenterX
		model.arrowEdge = geometry.arrowEdge
		model.cardWidth = metrics.cardSize.width
		model.listViewportHeight = metrics.listViewportHeight
		model.isScrollable = metrics.isScrollable
		model.hoveredEntryIndex = nil
		model.onSelectEntry = { [weak self] index in
			self?.selectEntry(atHistoryIndex: index)
		}
		model.onHoverChanged = { [weak self] inside in
			if inside {
				self?.popoverDidEnter()
			} else {
				self?.popoverDidExit()
			}
		}

		panel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		panel.setFrame(NSRect(origin: geometry.origin, size: panelSize), display: true)
		hostingController.view.frame = NSRect(origin: .zero, size: panelSize)
		hostingController.view.layoutSubtreeIfNeeded()

		if attachedParentWindow !== parentWindow {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			parentWindow.addChildWindow(panel, ordered: .above)
			attachedParentWindow = parentWindow
		}
		installDismissMonitors(for: parentWindow)
		panel.alphaValue = 1.0
		if NSApp.activationPolicy() != .prohibited {
			panel.orderFront(nil)
		}
		isVisible = true

		if let faviconAsyncProvider {
			let expectedGeneration = generation
			for entry in entries where entry.favicon == nil {
				guard let key = FaviconStore.canonicalURL(entry.url),
				      initialFavicons[key] == nil,
				      requestedFaviconKeys.insert(key).inserted else { continue }
				faviconAsyncProvider(entry.url) { [weak self] image in
					guard let self,
					      let image,
					      self.generation == expectedGeneration,
					      self.isVisible else { return }
					if self.model.faviconsByURLKey[key] !== image {
						self.model.faviconsByURLKey[key] = image
					}
				}
			}
		}
	}

	private func ensurePanel() -> NavigationHistoryPreviewPanel {
		if let panel {
			return panel
		}
		let controller = NSHostingController(
			rootView: NavigationHistoryPreviewCardView(model: model)
		)
		if #available(macOS 13.0, *) { controller.sizingOptions = [] }
		if #available(macOS 13.3, *) { controller.safeAreaRegions = [] }

		let newPanel = NavigationHistoryPreviewPanel(
			contentRect: NSRect(origin: .zero, size: NSSize(width: 220, height: 64)),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		newPanel.isOpaque = false
		newPanel.backgroundColor = .clear
		newPanel.hasShadow = false
		newPanel.ignoresMouseEvents = false
		newPanel.acceptsMouseMovedEvents = true
		newPanel.isReleasedWhenClosed = false
		newPanel.hidesOnDeactivate = true
		newPanel.animationBehavior = .none
		newPanel.level = .popUpMenu
		newPanel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
		newPanel.contentViewController = controller
		controller.view.wantsLayer = true
		if #available(macOS 14.0, *) {
			controller.view.clipsToBounds = false
		}
		controller.view.layer?.backgroundColor = NSColor.clear.cgColor
		controller.view.layer?.masksToBounds = false

		self.panel = newPanel
		self.hostingController = controller
		return newPanel
	}

	private func isEventInsideActiveCard(_ event: NSEvent) -> Bool {
		guard let panel, event.window === panel else { return false }
		return activeCardFrameInPanel.contains(event.locationInWindow)
	}

	private func installDismissMonitors(for window: NSWindow?) {
		removeDismissMonitors()
		eventMonitor = NSEvent.addLocalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
		) { [weak self] event in
			guard let self else { return event }
			switch event.type {
			case .leftMouseDown, .rightMouseDown, .otherMouseDown:
				if self.isEventInsideActiveCard(event) {
					return event
				}
				self.hideImmediately()
				return event
			case .scrollWheel:
				if self.isEventInsideActiveCard(event) {
					return event
				}
				self.hideImmediately()
				return event
			case .leftMouseDragged:
				if self.isEventInsideActiveCard(event) {
					return event
				}
				self.hideImmediately()
				return event
			case .keyDown:
				let isEscape = (event.keyCode == 53)
				self.hideImmediately()
				return isEscape ? nil : event
			default:
				return event
			}
		}
		appResignObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.hideImmediately()
		}
		if let window {
			windowResignObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.didResignKeyNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.hideImmediately()
			}
			windowCloseObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.willCloseNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.hideImmediately()
			}
		}
	}

	private func removeDismissMonitors() {
		if let eventMonitor {
			NSEvent.removeMonitor(eventMonitor)
			self.eventMonitor = nil
		}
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

	deinit {
		hideImmediately()
	}
}

struct NavigationHistoryPreviewBubbleShape: Shape {
	let cornerRadius: CGFloat
	let arrowWidth: CGFloat
	let arrowHeight: CGFloat
	let arrowCenterX: CGFloat?
	let arrowEdge: NavigationHistoryPreviewLayout.ArrowEdge

	func path(in rect: CGRect) -> Path {
		let r = min(cornerRadius, rect.width / 2, max(0, (rect.height - arrowHeight) / 2))
		let halfArrow = arrowWidth / 2
		let minCenter = rect.minX + r + halfArrow + 2
		let maxCenter = max(minCenter, rect.maxX - r - halfArrow - 2)
		let arrowX = min(max(minCenter, arrowCenterX ?? rect.midX), maxCenter)

		let bodyTopY: CGFloat = (arrowEdge == .top) ? (rect.minY + arrowHeight) : rect.minY
		let bodyBottomY: CGFloat = (arrowEdge == .bottom) ? (rect.maxY - arrowHeight) : rect.maxY

		var path = Path()
		path.move(to: CGPoint(x: rect.minX + r, y: bodyTopY))
		if arrowEdge == .top {
			path.addLine(to: CGPoint(x: arrowX - halfArrow, y: bodyTopY))
			path.addLine(to: CGPoint(x: arrowX, y: rect.minY))
			path.addLine(to: CGPoint(x: arrowX + halfArrow, y: bodyTopY))
		}
		path.addLine(to: CGPoint(x: rect.maxX - r, y: bodyTopY))
		path.addArc(
			center: CGPoint(x: rect.maxX - r, y: bodyTopY + r),
			radius: r,
			startAngle: .degrees(-90),
			endAngle: .degrees(0),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.maxX, y: bodyBottomY - r))
		path.addArc(
			center: CGPoint(x: rect.maxX - r, y: bodyBottomY - r),
			radius: r,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		if arrowEdge == .bottom {
			path.addLine(to: CGPoint(x: arrowX + halfArrow, y: bodyBottomY))
			path.addLine(to: CGPoint(x: arrowX, y: rect.maxY))
			path.addLine(to: CGPoint(x: arrowX - halfArrow, y: bodyBottomY))
		}
		path.addLine(to: CGPoint(x: rect.minX + r, y: bodyBottomY))
		path.addArc(
			center: CGPoint(x: rect.minX + r, y: bodyBottomY - r),
			radius: r,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.minX, y: bodyTopY + r))
		path.addArc(
			center: CGPoint(x: rect.minX + r, y: bodyTopY + r),
			radius: r,
			startAngle: .degrees(180),
			endAngle: .degrees(270),
			clockwise: false
		)
		path.closeSubpath()
		return path
	}
}

private struct NavigationHistoryPreviewCardView: View {
	@ObservedObject var model: NavigationHistoryPopoverModel

	private var bubbleShape: NavigationHistoryPreviewBubbleShape {
		NavigationHistoryPreviewBubbleShape(
			cornerRadius: NavigationHistoryPreviewLayout.cardCornerRadius,
			arrowWidth: NavigationHistoryPreviewLayout.arrowWidth,
			arrowHeight: NavigationHistoryPreviewLayout.arrowHeight,
			arrowCenterX: model.arrowCenterX,
			arrowEdge: model.arrowEdge
		)
	}

	private var cardFill: Color {
		Color(nsColor: NavigationHistoryPreviewLayout.opaqueCardSurfaceColor(isDark: model.isDark))
	}

	private var borderColor: Color {
		model.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.10)
	}

	private var titleColor: Color {
		model.isDark ? Color.white.opacity(0.94) : Color(white: 0.10)
	}

	private var fallbackIconColor: Color {
		model.isDark ? Color.white.opacity(0.72) : Color(white: 0.36)
	}

	private var rowHoverFill: Color {
		model.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
	}

	@ViewBuilder
	private var entriesListView: some View {
		VStack(alignment: .leading, spacing: NavigationHistoryPreviewLayout.rowSpacing) {
			ForEach(Array(model.entries.enumerated()), id: \.offset) { offset, entry in
				let isHovered = model.hoveredEntryIndex == offset
				let favicon = model.resolvedFavicon(for: entry)
				HStack(spacing: NavigationHistoryPreviewLayout.faviconTextSpacing) {
					if let favicon {
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(
								width: NavigationHistoryPreviewLayout.faviconSize,
								height: NavigationHistoryPreviewLayout.faviconSize
							)
							.clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
					} else {
						Image(systemName: "globe")
							.font(.system(size: 13.5, weight: .medium))
							.foregroundColor(fallbackIconColor)
							.frame(
								width: NavigationHistoryPreviewLayout.faviconSize,
								height: NavigationHistoryPreviewLayout.faviconSize
							)
					}

					Text(entry.title.isEmpty ? entry.url : entry.title)
						.font(.system(size: 13, weight: .medium))
						.foregroundColor(titleColor)
						.lineLimit(1)
						.truncationMode(.tail)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				.padding(.horizontal, NavigationHistoryPreviewLayout.rowHorizontalPadding)
				.frame(
					maxWidth: .infinity,
					minHeight: NavigationHistoryPreviewLayout.rowHeight,
					maxHeight: NavigationHistoryPreviewLayout.rowHeight,
					alignment: .leading
				)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(isHovered ? rowHoverFill : Color.clear)
				)
				.arcHoverTransition(value: isHovered)
				.contentShape(Rectangle())
				.onHover { hovering in
					if hovering {
						model.hoveredEntryIndex = offset
					} else if model.hoveredEntryIndex == offset {
						model.hoveredEntryIndex = nil
					}
				}
				.onTapGesture {
					model.onSelectEntry?(entry.index)
				}
			}
		}
	}

	var body: some View {
		Group {
			if model.isScrollable {
				ScrollView(.vertical, showsIndicators: true) {
					entriesListView
				}
				.frame(height: model.listViewportHeight)
			} else {
				entriesListView
			}
		}
		.padding(.horizontal, NavigationHistoryPreviewLayout.cardHorizontalPadding)
		.padding(
			.top,
			model.arrowEdge == .top
				? NavigationHistoryPreviewLayout.arrowHeight + NavigationHistoryPreviewLayout.cardVerticalPadding
				: NavigationHistoryPreviewLayout.cardVerticalPadding
		)
		.padding(
			.bottom,
			model.arrowEdge == .bottom
				? NavigationHistoryPreviewLayout.arrowHeight + NavigationHistoryPreviewLayout.cardVerticalPadding
				: NavigationHistoryPreviewLayout.cardVerticalPadding
		)
		.frame(width: model.cardWidth, alignment: .leading)
		.background(bubbleShape.fill(cardFill))
		.overlay(bubbleShape.stroke(borderColor, lineWidth: 0.7))
		.contentShape(bubbleShape)
		.onHover { inside in
			model.onHoverChanged?(inside)
		}
		.shadow(
			color: Color.black.opacity(model.isDark ? 0.42 : 0.18),
			radius: 10,
			x: 0,
			y: 4
		)
		.padding(NavigationHistoryPreviewLayout.shadowPadding)
	}
}

enum NavigationHistoryMenuBuilder {
	private static var targetKey: UInt8 = 0
	private static let maxMenuTitleLength = 60

	static func entries(
		for direction: NavigationHistoryDirection,
		in stack: SDKNavigationStack
	) -> [SDKNavigationEntry] {
		switch direction {
		case .back:
			return stack.backEntries
		case .forward:
			return stack.forwardEntries
		}
	}

	static func immediateEntry(
		for direction: NavigationHistoryDirection,
		in stack: SDKNavigationStack
	) -> SDKNavigationEntry? {
		entries(for: direction, in: stack).first
	}

	static func buildMenu(
		direction: NavigationHistoryDirection,
		stack: SDKNavigationStack,
		faviconProvider: (String) -> NSImage?,
		onSelectIndex: @escaping (Int) -> Void
	) -> NSMenu? {
		let items = entries(for: direction, in: stack)
		guard !items.isEmpty else { return nil }

		let menu = NSMenu(title: direction.accessibilityTitle)
		menu.autoenablesItems = false
		let target = NavigationHistoryMenuActionTarget(onSelectIndex: onSelectIndex)
		objc_setAssociatedObject(menu, &targetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

		for entry in items {
			let title = truncatedTitle(entry.displayTitle)
			let menuItem = NSMenuItem(
				title: title,
				action: #selector(NavigationHistoryMenuActionTarget.selectEntry(_:)),
				keyEquivalent: ""
			)
			menuItem.target = target
			menuItem.tag = entry.index
			menuItem.representedObject = entry.index
			menuItem.image = menuIcon(for: entry, favicon: faviconProvider(entry.url))
			menuItem.isEnabled = true
			menu.addItem(menuItem)
		}

		return menu
	}

	static func truncatedTitle(_ raw: String) -> String {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count > maxMenuTitleLength else { return trimmed }
		return String(trimmed.prefix(maxMenuTitleLength - 1)) + "…"
	}

	private static func menuIcon(for entry: SDKNavigationEntry, favicon: NSImage?) -> NSImage {
		if let favicon {
			let size = NSSize(width: 16, height: 16)
			let image = NSImage(size: size, flipped: false) { rect in
				NSGraphicsContext.current?.imageInterpolation = .high
				let clip = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
				clip.addClip()
				favicon.draw(in: rect.insetBy(dx: 0.5, dy: 0.5))
				return true
			}
			image.isTemplate = false
			return image
		}
		if let globe = NSImage(systemSymbolName: "globe", accessibilityDescription: entry.displayTitle) {
			let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
			let configured = globe.withSymbolConfiguration(config) ?? globe
			configured.isTemplate = true
			return configured
		}
		return NSImage(size: NSSize(width: 16, height: 16))
	}
}

private final class NavigationHistoryMenuActionTarget: NSObject {
	private let onSelectIndex: (Int) -> Void

	init(onSelectIndex: @escaping (Int) -> Void) {
		self.onSelectIndex = onSelectIndex
	}

	@objc func selectEntry(_ sender: NSMenuItem) {
		onSelectIndex(sender.tag)
	}
}

enum DeveloperReloadMenuBuilder {
	private static var targetKey: UInt8 = 0

	static func buildMenu(
		enabled: Bool = true,
		onReload: @escaping () -> Void,
		onHardReload: @escaping () -> Void,
		onEmptyCacheAndHardReload: @escaping () -> Void
	) -> NSMenu {
		let menu = NSMenu(title: "Reload Options")
		menu.autoenablesItems = false
		let target = DeveloperReloadMenuActionTarget(
			onReload: onReload,
			onHardReload: onHardReload,
			onEmptyCacheAndHardReload: onEmptyCacheAndHardReload
		)
		objc_setAssociatedObject(menu, &targetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

		let reloadItem = NSMenuItem(
			title: "Reload",
			action: #selector(DeveloperReloadMenuActionTarget.handleReload(_:)),
			keyEquivalent: "r"
		)
		reloadItem.keyEquivalentModifierMask = [.command]
		reloadItem.target = target
		reloadItem.isEnabled = enabled
		menu.addItem(reloadItem)

		let hardReloadItem = NSMenuItem(
			title: "Hard Reload",
			action: #selector(DeveloperReloadMenuActionTarget.handleHardReload(_:)),
			keyEquivalent: "R"
		)
		hardReloadItem.keyEquivalentModifierMask = [.command, .shift]
		hardReloadItem.target = target
		hardReloadItem.isEnabled = enabled
		menu.addItem(hardReloadItem)

		let clearCacheItem = NSMenuItem(
			title: "Clear Cache & Reload",
			action: #selector(DeveloperReloadMenuActionTarget.handleEmptyCacheAndHardReload(_:)),
			keyEquivalent: ""
		)
		clearCacheItem.keyEquivalentModifierMask = []
		clearCacheItem.target = target
		clearCacheItem.isEnabled = enabled
		menu.addItem(clearCacheItem)

		return menu
	}
}

private final class DeveloperReloadMenuActionTarget: NSObject {
	private let onReload: () -> Void
	private let onHardReload: () -> Void
	private let onEmptyCacheAndHardReload: () -> Void

	init(
		onReload: @escaping () -> Void,
		onHardReload: @escaping () -> Void,
		onEmptyCacheAndHardReload: @escaping () -> Void
	) {
		self.onReload = onReload
		self.onHardReload = onHardReload
		self.onEmptyCacheAndHardReload = onEmptyCacheAndHardReload
	}

	@objc func handleReload(_ sender: NSMenuItem) {
		onReload()
	}

	@objc func handleHardReload(_ sender: NSMenuItem) {
		onHardReload()
	}

	@objc func handleEmptyCacheAndHardReload(_ sender: NSMenuItem) {
		onEmptyCacheAndHardReload()
	}
}

struct SidebarNavigationHistoryButton: NSViewRepresentable {
	let direction: NavigationHistoryDirection
	let enabled: Bool
	let foreground: NSColor
	let hoverFill: NSColor
	let isDarkSurface: Bool
	var cornerRadius: CGFloat = 6
	let navigationStackProvider: () -> SDKNavigationStack
	let faviconProvider: (String) -> NSImage?
	var faviconAsyncProvider: ((String, @escaping (NSImage?) -> Void) -> Void)? = nil
	let onPrimaryClick: () -> Void
	let onSelectHistoryIndex: (Int) -> Void

	func makeNSView(context: Context) -> NavigationHistoryButtonNSView {
		let view = NavigationHistoryButtonNSView(direction: direction)
		applyConfiguration(to: view)
		return view
	}

	func updateNSView(_ nsView: NavigationHistoryButtonNSView, context: Context) {
		applyConfiguration(to: nsView)
	}

	static func dismantleNSView(_ nsView: NavigationHistoryButtonNSView, coordinator: ()) {
		nsView.cleanup()
	}

	private func applyConfiguration(to view: NavigationHistoryButtonNSView) {
		view.isEnabled = enabled
		view.foregroundColor = foreground
		view.hoverFillColor = hoverFill
		view.isDarkSurface = isDarkSurface
		view.cornerRadius = cornerRadius
		view.navigationStackProvider = navigationStackProvider
		view.faviconProvider = faviconProvider
		view.faviconAsyncProvider = faviconAsyncProvider
		view.onPrimaryClick = onPrimaryClick
		view.onSelectHistoryIndex = onSelectHistoryIndex
	}
}

final class NavigationHistoryButtonNSView: NSView {
	static let longPressDuration: TimeInterval = 0.35

	let direction: NavigationHistoryDirection
	let ownerID = UUID()

	var isEnabled: Bool = false {
		didSet {
			if !isEnabled {
				isHovered = false
				isPressed = false
				cancelLongPressTimer()
				NavigationHistoryPreviewController.shared.cancelOrHide(ownerID: ownerID)
			}
			updateVisuals()
		}
	}

	var foregroundColor: NSColor = .labelColor {
		didSet { updateVisuals() }
	}

	var hoverFillColor: NSColor = .clear {
		didSet { updateVisuals() }
	}

	var cornerRadius: CGFloat = 6 {
		didSet {
			layer?.cornerRadius = cornerRadius
		}
	}

	var isDarkSurface: Bool = false
	var navigationStackProvider: (() -> SDKNavigationStack)?
	var faviconProvider: ((String) -> NSImage?)?
	var faviconAsyncProvider: ((String, @escaping (NSImage?) -> Void) -> Void)?
	var onPrimaryClick: (() -> Void)?
	var onSelectHistoryIndex: ((Int) -> Void)?

	private let iconView = NSImageView()
	private var trackingArea: NSTrackingArea?
	private var isHovered = false {
		didSet { updateVisuals() }
	}
	private var isPressed = false {
		didSet { updateVisuals() }
	}
	private var longPressTimer: Timer?
	private var didOpenMenuForCurrentPress = false

	init(direction: NavigationHistoryDirection) {
		self.direction = direction
		super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.cornerCurve = .continuous

		iconView.imageAlignment = .alignCenter
		iconView.imageScaling = .scaleNone
		iconView.setAccessibilityElement(false)
		if let symbol = NSImage(systemSymbolName: direction.symbolName, accessibilityDescription: direction.accessibilityTitle) {
			let config = NSImage.SymbolConfiguration(pointSize: SidebarHeaderView.toolbarNavSymbolSize, weight: .semibold)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			iconView.image = configured
		}
		addSubview(iconView)

		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel(direction.accessibilityTitle)
		updateVisuals()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func isAccessibilityElement() -> Bool {
		true
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: 24, height: 24)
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
		cancelLongPressTimer()
		isHovered = false
		isPressed = false
		NavigationHistoryPreviewController.shared.cancelOrHide(ownerID: ownerID)
	}

	override func mouseEntered(with event: NSEvent) {
		guard isEnabled else { return }
		isHovered = true
		scheduleHoverPreview()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		NavigationHistoryPreviewController.shared.anchorDidExit(ownerID: ownerID)
	}

	override func mouseDown(with event: NSEvent) {
		NavigationHistoryPreviewController.shared.hideImmediately()
		guard isEnabled else { return }
		if event.modifierFlags.contains(.control) {
			presentHistoryMenu()
			return
		}
		isPressed = true
		didOpenMenuForCurrentPress = false
		cancelLongPressTimer()
		longPressTimer = Timer.scheduledTimer(withTimeInterval: Self.longPressDuration, repeats: false) { [weak self] _ in
			guard let self, self.isPressed, self.isEnabled else { return }
			self.didOpenMenuForCurrentPress = true
			self.isPressed = false
			self.presentHistoryMenu()
		}
	}

	override func mouseDragged(with event: NSEvent) {
		guard isPressed else { return }
		let local = convert(event.locationInWindow, from: nil)
		if !bounds.insetBy(dx: -6, dy: -6).contains(local) {
			cancelLongPressTimer()
			isPressed = false
		}
	}

	override func mouseUp(with event: NSEvent) {
		cancelLongPressTimer()
		let wasPressed = isPressed
		let openedMenu = didOpenMenuForCurrentPress
		isPressed = false
		didOpenMenuForCurrentPress = false
		guard isEnabled, wasPressed, !openedMenu else { return }
		let local = convert(event.locationInWindow, from: nil)
		if bounds.contains(local) {
			onPrimaryClick?()
		}
	}

	override func rightMouseDown(with event: NSEvent) {
		NavigationHistoryPreviewController.shared.hideImmediately()
		guard isEnabled else { return }
		cancelLongPressTimer()
		isPressed = false
		presentHistoryMenu()
	}

	override func accessibilityPerformPress() -> Bool {
		guard isEnabled else { return false }
		NavigationHistoryPreviewController.shared.hideImmediately()
		onPrimaryClick?()
		return true
	}

	override func accessibilityPerformShowMenu() -> Bool {
		guard isEnabled else { return false }
		NavigationHistoryPreviewController.shared.hideImmediately()
		return presentHistoryMenu()
	}

	private func resolvedHistoryEntries() -> [NavigationHistoryPreviewEntry] {
		guard isEnabled,
		      let stack = navigationStackProvider?() else {
			return []
		}
		return NavigationHistoryMenuBuilder.entries(for: direction, in: stack).map { entry in
			NavigationHistoryPreviewEntry(
				index: entry.index,
				title: entry.displayTitle,
				url: entry.url,
				favicon: faviconProvider?(entry.url)
			)
		}
	}

	private func scheduleHoverPreview() {
		let entries = resolvedHistoryEntries()
		guard !entries.isEmpty else {
			NavigationHistoryPreviewController.shared.cancelOrHide(ownerID: ownerID)
			return
		}
		NavigationHistoryPreviewController.shared.scheduleShow(
			ownerID: ownerID,
			entries: entries,
			anchorView: self,
			isDark: isDarkSurface,
			delay: NavigationHistoryPreviewController.defaultHoverDelay,
			pinnedUntilExplicitDismiss: false,
			faviconAsyncProvider: faviconAsyncProvider,
			onSelectIndex: { [weak self] index in
				self?.onSelectHistoryIndex?(index)
			}
		)
	}

	@discardableResult
	func presentHistoryMenu() -> Bool {
		let entries = resolvedHistoryEntries()
		guard !entries.isEmpty else {
			NavigationHistoryPreviewController.shared.hideImmediately()
			return false
		}
		NavigationHistoryPreviewController.shared.scheduleShow(
			ownerID: ownerID,
			entries: entries,
			anchorView: self,
			isDark: isDarkSurface,
			delay: 0,
			pinnedUntilExplicitDismiss: true,
			faviconAsyncProvider: faviconAsyncProvider,
			onSelectIndex: { [weak self] index in
				self?.onSelectHistoryIndex?(index)
			}
		)
		isHovered = false
		isPressed = false
		return true
	}

	private func cancelLongPressTimer() {
		longPressTimer?.invalidate()
		longPressTimer = nil
	}

	private func updateVisuals() {
		setAccessibilityEnabled(isEnabled)
		iconView.contentTintColor = foregroundColor
		iconView.alphaValue = isEnabled ? 1.0 : 0.35
		if isEnabled && (isHovered || isPressed) {
			layer?.backgroundColor = hoverFillColor.cgColor
		} else {
			layer?.backgroundColor = NSColor.clear.cgColor
		}
	}

	deinit {
		cancelLongPressTimer()
	}
}

struct DeveloperReloadDropdownButton: NSViewRepresentable {
	let enabled: Bool
	let foreground: NSColor
	let hoverFill: NSColor
	let onReload: () -> Void
	let onHardReload: () -> Void
	let onEmptyCacheAndHardReload: () -> Void

	func makeNSView(context: Context) -> DeveloperReloadDropdownNSView {
		let view = DeveloperReloadDropdownNSView()
		applyConfiguration(to: view)
		return view
	}

	func updateNSView(_ nsView: DeveloperReloadDropdownNSView, context: Context) {
		applyConfiguration(to: nsView)
	}

	private func applyConfiguration(to view: DeveloperReloadDropdownNSView) {
		view.isEnabled = enabled
		view.foregroundColor = foreground
		view.hoverFillColor = hoverFill
		view.onReload = onReload
		view.onHardReload = onHardReload
		view.onEmptyCacheAndHardReload = onEmptyCacheAndHardReload
	}
}

final class DeveloperReloadDropdownNSView: NSView {
	var isEnabled: Bool = true {
		didSet {
			if !isEnabled { isHovered = false }
			updateVisuals()
		}
	}
	var foregroundColor: NSColor = .labelColor {
		didSet { updateVisuals() }
	}
	var hoverFillColor: NSColor = .clear {
		didSet { updateVisuals() }
	}
	var onReload: (() -> Void)?
	var onHardReload: (() -> Void)?
	var onEmptyCacheAndHardReload: (() -> Void)?

	private let chevronView = NSImageView()
	private var trackingArea: NSTrackingArea?
	private var isHovered = false {
		didSet { updateVisuals() }
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: NSRect(x: 0, y: 0, width: 13, height: 24))
		wantsLayer = true
		layer?.cornerRadius = 5
		layer?.cornerCurve = .continuous

		chevronView.imageAlignment = .alignCenter
		chevronView.imageScaling = .scaleNone
		chevronView.setAccessibilityElement(false)
		if let symbol = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Reload Options") {
			let config = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			chevronView.image = configured
		}
		addSubview(chevronView)

		setAccessibilityElement(true)
		setAccessibilityRole(.popUpButton)
		setAccessibilityLabel("Reload Options")
		updateVisuals()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func isAccessibilityElement() -> Bool {
		true
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: 13, height: 24)
	}

	override func layout() {
		super.layout()
		chevronView.frame = bounds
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

	override func mouseEntered(with event: NSEvent) {
		guard isEnabled else { return }
		isHovered = true
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
	}

	override func mouseDown(with event: NSEvent) {
		guard isEnabled else { return }
		ArcTooltipController.shared.hideImmediately()
		NavigationHistoryPreviewController.shared.hideImmediately()
		presentReloadMenu()
	}

	override func accessibilityPerformPress() -> Bool {
		guard isEnabled else { return false }
		presentReloadMenu()
		return true
	}

	func presentReloadMenu() {
		let menu = DeveloperReloadMenuBuilder.buildMenu(
			enabled: isEnabled,
			onReload: { [weak self] in self?.onReload?() },
			onHardReload: { [weak self] in self?.onHardReload?() },
			onEmptyCacheAndHardReload: { [weak self] in self?.onEmptyCacheAndHardReload?() }
		)
		menu.popUp(positioning: nil, at: NSPoint(x: -24, y: -4), in: self)
		isHovered = false
	}

	private func updateVisuals() {
		setAccessibilityEnabled(isEnabled)
		chevronView.contentTintColor = foregroundColor
		chevronView.alphaValue = isEnabled ? 0.85 : 0.35
		layer?.backgroundColor = (isEnabled && isHovered) ? hoverFillColor.cgColor : NSColor.clear.cgColor
	}
}
