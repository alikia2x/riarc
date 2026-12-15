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
}

final class NavigationHistoryPreviewController {
	static let shared = NavigationHistoryPreviewController()
	static let defaultHoverDelay: TimeInterval = 0.28

	private var panel: NavigationHistoryPreviewPanel?
	private var hostingController: NSHostingController<NavigationHistoryPreviewCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0
	private var animationToken: UInt64 = 0
	private var eventMonitor: Any?
	private var appResignObserver: NSObjectProtocol?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?

	private(set) var activeEntry: NavigationHistoryPreviewEntry?
	private(set) var pendingEntry: NavigationHistoryPreviewEntry?
	private(set) var activeArrowEdge: NavigationHistoryPreviewLayout.ArrowEdge?
	private(set) var isVisible = false
	private(set) var isDismissing = false

	var activePanel: NavigationHistoryPreviewPanel? {
		isVisible ? panel : nil
	}

	var contentLayer: CALayer? {
		hostingController?.view.layer
	}

	func scheduleShow(
		ownerID: UUID,
		entry: NavigationHistoryPreviewEntry,
		anchorView: NSView,
		isDark: Bool,
		delay: TimeInterval = NavigationHistoryPreviewController.defaultHoverDelay
	) {
		showWorkItem?.cancel()
		showWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		pendingEntry = entry
		installDismissMonitors(for: anchorView.window)

		if delay <= 0 {
			presentNow(
				ownerID: ownerID,
				entry: entry,
				anchorView: anchorView,
				isDark: isDark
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
				entry: entry,
				anchorView: anchorView,
				isDark: isDark
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	func cancelOrHide(ownerID: UUID) {
		guard activeOwnerID == ownerID else { return }
		hide(animated: true)
	}

	func hideImmediately() {
		hide(animated: false)
	}

	private func hide(animated: Bool) {
		let wasVisible = isVisible
		let previousArrowEdge = activeArrowEdge ?? .top
		let previousParent = attachedParentWindow
		generation &+= 1
		animationToken &+= 1
		let expectedToken = animationToken
		showWorkItem?.cancel()
		showWorkItem = nil
		activeOwnerID = nil
		pendingEntry = nil
		activeEntry = nil
		activeArrowEdge = nil
		isVisible = false
		removeDismissMonitors()

		guard let panel else {
			isDismissing = false
			attachedParentWindow = nil
			return
		}

		guard animated,
		      wasVisible,
		      ArcMotion.shouldAnimate(window: previousParent),
		      let contentView = hostingController?.view,
		      let layer = contentView.layer else {
			finishDismissImmediately()
			return
		}

		isDismissing = true
		panel.alphaValue = 1.0
		let slideY: CGFloat = (previousArrowEdge == .top) ? -4 : 4
		let anchorPointInLayer = Self.cardAnchorPoint(
			in: contentView.bounds,
			arrowEdge: previousArrowEdge,
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let endTransform = ArcMotion.anchoredTransform(
			bounds: contentView.bounds,
			currentAnchor: layer.anchorPoint,
			anchorPointInLayer: anchorPointInLayer,
			scale: 0.96,
			visualOffset: CGSize(width: 0, height: slideY),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let currentTransform = layer.presentation()?.transform ?? layer.transform
		let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			self.finishDismissImmediately()
		}
		layer.removeAnimation(forKey: "navPreviewTransform")
		layer.removeAnimation(forKey: "navPreviewOpacity")
		layer.transform = endTransform
		layer.opacity = 0.0
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: 0.11,
				fromValue: NSValue(caTransform3D: currentTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "navPreviewTransform"
		)
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.11,
				fromValue: currentOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "navPreviewOpacity"
		)
		CATransaction.commit()
	}

	private func finishDismissImmediately() {
		isDismissing = false
		if let layer = hostingController?.view.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "navPreviewTransform")
			layer.removeAnimation(forKey: "navPreviewOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
		}
		if let panel {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			panel.alphaValue = 1.0
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
	}

	private static func measurePanelSize(
		for entry: NavigationHistoryPreviewEntry,
		isDark: Bool,
		arrowEdge: NavigationHistoryPreviewLayout.ArrowEdge,
		using hostingController: NSHostingController<NavigationHistoryPreviewCardView>
	) -> NSSize {
		hostingController.rootView = NavigationHistoryPreviewCardView(
			entry: entry,
			isDark: isDark,
			arrowCenterX: nil,
			arrowEdge: arrowEdge
		)
		let measured: CGSize
		if #available(macOS 13.0, *) {
			measured = hostingController.sizeThatFits(in: CGSize(width: 520, height: 220))
		} else {
			hostingController.view.layoutSubtreeIfNeeded()
			measured = hostingController.view.fittingSize
		}
		return NSSize(
			width: max(84, measured.width.rounded(.up)),
			height: max(48, measured.height.rounded(.up))
		)
	}

	private func presentNow(
		ownerID: UUID,
		entry: NavigationHistoryPreviewEntry,
		anchorView: NSView,
		isDark: Bool
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor else {
			hideImmediately()
			return
		}
		let wasVisible = isVisible
		let wasDismissing = isDismissing
		animationToken &+= 1
		isDismissing = false
		ArcTooltipController.shared.hideImmediately()
		showWorkItem = nil
		pendingEntry = nil
		activeOwnerID = ownerID
		activeEntry = entry

		let panel = ensurePanel(entry: entry, isDark: isDark)
		guard let hostingController else { return }

		let panelSize = Self.measurePanelSize(
			for: entry,
			isDark: isDark,
			arrowEdge: .top,
			using: hostingController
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
		hostingController.rootView = NavigationHistoryPreviewCardView(
			entry: entry,
			isDark: isDark,
			arrowCenterX: geometry.arrowCenterX,
			arrowEdge: geometry.arrowEdge
		)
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

		let shouldAnimate = (!wasVisible || wasDismissing) && ArcMotion.shouldAnimate(window: parentWindow)
		panel.alphaValue = 1.0
		if !shouldAnimate, let layer = hostingController.view.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "navPreviewTransform")
			layer.removeAnimation(forKey: "navPreviewOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
		}
		panel.orderFront(nil)
		isVisible = true

		if shouldAnimate, let layer = hostingController.view.layer {
			let slideY: CGFloat = (geometry.arrowEdge == .top) ? -4 : 4
			let anchorPointInLayer = Self.cardAnchorPoint(
				in: hostingController.view.bounds,
				arrowEdge: geometry.arrowEdge,
				isGeometryFlipped: layer.isGeometryFlipped
			)
			let startTransform = ArcMotion.anchoredTransform(
				bounds: hostingController.view.bounds,
				currentAnchor: layer.anchorPoint,
				anchorPointInLayer: anchorPointInLayer,
				scale: 0.96,
				visualOffset: CGSize(width: 0, height: slideY),
				isGeometryFlipped: layer.isGeometryFlipped
			)
			let startOpacity: Float = wasDismissing
				? (layer.presentation()?.opacity ?? layer.opacity)
				: 0.0
			CATransaction.begin()
			layer.removeAnimation(forKey: "navPreviewTransform")
			layer.removeAnimation(forKey: "navPreviewOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			layer.add(
				ArcMotion.springAnimation(
					keyPath: "transform",
					spec: ArcMotion.hudPopIn,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				),
				forKey: "navPreviewTransform"
			)
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.12,
					fromValue: startOpacity,
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "navPreviewOpacity"
			)
			CATransaction.commit()
		}
	}

	private static func cardAnchorPoint(
		in bounds: CGRect,
		arrowEdge: NavigationHistoryPreviewLayout.ArrowEdge,
		isGeometryFlipped: Bool
	) -> CGPoint {
		let pad = NavigationHistoryPreviewLayout.shadowPadding
		let topY = isGeometryFlipped ? pad : max(0, bounds.height - pad)
		let bottomY = isGeometryFlipped ? max(0, bounds.height - pad) : pad
		return CGPoint(
			x: bounds.midX,
			y: arrowEdge == .top ? topY : bottomY
		)
	}

	private func ensurePanel(
		entry: NavigationHistoryPreviewEntry,
		isDark: Bool
	) -> NavigationHistoryPreviewPanel {
		if let panel {
			return panel
		}
		let controller = NSHostingController(
			rootView: NavigationHistoryPreviewCardView(
				entry: entry,
				isDark: isDark,
				arrowCenterX: nil,
				arrowEdge: .top
			)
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
		newPanel.ignoresMouseEvents = true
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

	private func installDismissMonitors(for window: NSWindow?) {
		removeDismissMonitors()
		eventMonitor = NSEvent.addLocalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
		) { [weak self] event in
			self?.hideImmediately()
			return event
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
	let entry: NavigationHistoryPreviewEntry
	let isDark: Bool
	let arrowCenterX: CGFloat?
	let arrowEdge: NavigationHistoryPreviewLayout.ArrowEdge

	private var bubbleShape: NavigationHistoryPreviewBubbleShape {
		NavigationHistoryPreviewBubbleShape(
			cornerRadius: NavigationHistoryPreviewLayout.cardCornerRadius,
			arrowWidth: NavigationHistoryPreviewLayout.arrowWidth,
			arrowHeight: NavigationHistoryPreviewLayout.arrowHeight,
			arrowCenterX: arrowCenterX,
			arrowEdge: arrowEdge
		)
	}

	private var cardFill: Color {
		isDark
			? Color(red: 0.16, green: 0.16, blue: 0.18, opacity: 0.96)
			: Color(red: 0.96, green: 0.96, blue: 0.97, opacity: 0.96)
	}

	private var borderColor: Color {
		isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
	}

	private var titleColor: Color {
		isDark ? Color.white.opacity(0.94) : Color(white: 0.10)
	}

	private var fallbackIconColor: Color {
		isDark ? Color.white.opacity(0.68) : Color(white: 0.36)
	}

	var body: some View {
		HStack(spacing: 8) {
			if let favicon = entry.favicon {
				Image(nsImage: favicon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: 16, height: 16)
					.clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
			} else {
				Image(systemName: "globe")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(fallbackIconColor)
					.frame(width: 16, height: 16)
			}

			Text(entry.title.isEmpty ? entry.url : entry.title)
				.font(.system(size: 13, weight: .semibold))
				.foregroundColor(titleColor)
				.lineLimit(1)
				.truncationMode(.tail)
				.frame(maxWidth: 220, alignment: .leading)
		}
		.padding(.horizontal, 14)
		.padding(.top, arrowEdge == .top ? NavigationHistoryPreviewLayout.arrowHeight + 11 : 11)
		.padding(.bottom, arrowEdge == .bottom ? NavigationHistoryPreviewLayout.arrowHeight + 11 : 11)
		.background(bubbleShape.fill(cardFill))
		.overlay(bubbleShape.stroke(borderColor, lineWidth: 0.6))
		.shadow(
			color: Color.black.opacity(isDark ? 0.42 : 0.18),
			radius: 10,
			x: 0,
			y: 4
		)
		.padding(NavigationHistoryPreviewLayout.shadowPadding)
		.fixedSize()
		.allowsHitTesting(false)
		.accessibilityHidden(true)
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
			let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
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
		NavigationHistoryPreviewController.shared.cancelOrHide(ownerID: ownerID)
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

	private func scheduleHoverPreview() {
		guard isEnabled,
		      let stack = navigationStackProvider?(),
		      let immediate = NavigationHistoryMenuBuilder.immediateEntry(for: direction, in: stack) else {
			NavigationHistoryPreviewController.shared.cancelOrHide(ownerID: ownerID)
			return
		}
		let entry = NavigationHistoryPreviewEntry(
			index: immediate.index,
			title: immediate.displayTitle,
			url: immediate.url,
			favicon: faviconProvider?(immediate.url)
		)
		NavigationHistoryPreviewController.shared.scheduleShow(
			ownerID: ownerID,
			entry: entry,
			anchorView: self,
			isDark: isDarkSurface
		)
	}

	@discardableResult
	func presentHistoryMenu() -> Bool {
		NavigationHistoryPreviewController.shared.hideImmediately()
		guard isEnabled,
		      let stack = navigationStackProvider?(),
		      let menu = NavigationHistoryMenuBuilder.buildMenu(
		      	direction: direction,
		      	stack: stack,
		      	faviconProvider: { [weak self] url in self?.faviconProvider?(url) },
		      	onSelectIndex: { [weak self] index in self?.onSelectHistoryIndex?(index) }
		      ) else {
			return false
		}
		let popupOrigin = NSPoint(x: 0, y: -4)
		menu.popUp(positioning: nil, at: popupOrigin, in: self)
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
