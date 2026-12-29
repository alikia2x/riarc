import AppKit
import Foundation

// MARK: - Extension Popup Geometry & Screen Clamping

enum ExtensionPopupLayout {
	static let minContentWidth: CGFloat = 25
	static let maxContentWidth: CGFloat = 800
	static let minContentHeight: CGFloat = 25
	static let maxContentHeight: CGFloat = 600
	static let defaultContentSize = NSSize(width: 320, height: 240)
	static let chromeBarHeight: CGFloat = 0
	static let cornerRadius: CGFloat = 12
	static let anchorVerticalGap: CGFloat = 6
	static let screenEdgeMargin: CGFloat = 8

	static func clampedContentSize(_ size: NSSize) -> NSSize {
		let rawW = size.width.isFinite && size.width > 0 ? size.width : defaultContentSize.width
		let rawH = size.height.isFinite && size.height > 0 ? size.height : defaultContentSize.height
		return NSSize(
			width: min(maxContentWidth, max(minContentWidth, rawW.rounded())),
			height: min(maxContentHeight, max(minContentHeight, rawH.rounded()))
		)
	}

	static func computeInitialFrame(
		contentSize: NSSize,
		anchorScreenRect: NSRect?,
		visibleScreenFrame: NSRect,
		chromeHeight: CGFloat = chromeBarHeight
	) -> NSRect {
		let clamped = clampedContentSize(contentSize)
		let totalWidth = clamped.width
		let totalHeight = clamped.height + chromeHeight

		var originX: CGFloat
		var originY: CGFloat
		if let anchor = anchorScreenRect {
			// Anchor right below the clicked icon, preferring alignment near the icon's leading edge.
			originX = anchor.minX - 12
			originY = anchor.minY - anchorVerticalGap - totalHeight
			// If overflowing below screen bottom, flip above the anchor when there is more room above.
			if originY < visibleScreenFrame.minY + screenEdgeMargin {
				let aboveY = anchor.maxY + anchorVerticalGap
				if aboveY + totalHeight <= visibleScreenFrame.maxY - screenEdgeMargin {
					originY = aboveY
				}
			}
		} else {
			originX = visibleScreenFrame.minX + 36
			originY = visibleScreenFrame.maxY - totalHeight - 54
		}

		return clampFrame(
			NSRect(x: originX, y: originY, width: totalWidth, height: totalHeight),
			to: visibleScreenFrame
		)
	}

	static func computeResizedFrame(
		from currentFrame: NSRect,
		newContentSize: NSSize,
		visibleScreenFrame: NSRect,
		chromeHeight: CGFloat = chromeBarHeight
	) -> NSRect {
		let clamped = clampedContentSize(newContentSize)
		let totalWidth = clamped.width
		let totalHeight = clamped.height + chromeHeight
		// Pin the top-left corner so auto-resize grows downward cleanly without visual jumping.
		let nextOriginX = currentFrame.minX
		let nextOriginY = currentFrame.maxY - totalHeight
		return clampFrame(
			NSRect(x: nextOriginX, y: nextOriginY, width: totalWidth, height: totalHeight),
			to: visibleScreenFrame
		)
	}

	static func clampFrame(_ frame: NSRect, to visibleScreenFrame: NSRect) -> NSRect {
		guard visibleScreenFrame.width > 0, visibleScreenFrame.height > 0 else {
			return frame
		}
		let minX = visibleScreenFrame.minX + screenEdgeMargin
		let maxX = max(minX, visibleScreenFrame.maxX - screenEdgeMargin - frame.width)
		let minY = visibleScreenFrame.minY + screenEdgeMargin
		let maxY = max(minY, visibleScreenFrame.maxY - screenEdgeMargin - frame.height)
		return NSRect(
			x: min(maxX, max(minX, frame.origin.x)).rounded(),
			y: min(maxY, max(minY, frame.origin.y)).rounded(),
			width: frame.width,
			height: frame.height
		)
	}
}

// MARK: - Minimal Draggable Chrome Bar with Red Close Dot

final class PopupCloseDotButton: NSView {
	var onClose: (() -> Void)?
	private var isHovered = false {
		didSet { needsDisplay = true }
	}
	private var isPressed = false {
		didSet { needsDisplay = true }
	}
	private var trackingArea: NSTrackingArea?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("Close Extension Popup")
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
			owner: self
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		isPressed = false
	}

	override func mouseDown(with event: NSEvent) {
		isPressed = true
	}

	override func mouseUp(with event: NSEvent) {
		let inside = bounds.contains(convert(event.locationInWindow, from: nil))
		isPressed = false
		if inside {
			onClose?()
		}
	}

	override func accessibilityPerformPress() -> Bool {
		onClose?()
		return true
	}

	override func draw(_ dirtyRect: NSRect) {
		let dotRect = bounds.insetBy(dx: 0.5, dy: 0.5)
		let path = NSBezierPath(ovalIn: dotRect)
		let fillColor = isPressed
			? NSColor(srgbRed: 0.85, green: 0.25, blue: 0.22, alpha: 1.0)
			: NSColor(srgbRed: 1.0, green: 0.373, blue: 0.341, alpha: 1.0)
		fillColor.setFill()
		path.fill()

		NSColor(srgbRed: 0.88, green: 0.27, blue: 0.24, alpha: 0.72).setStroke()
		path.lineWidth = 0.5
		path.stroke()

		if isHovered {
			let inset: CGFloat = 3.4
			let glyphPath = NSBezierPath()
			glyphPath.move(to: NSPoint(x: bounds.minX + inset, y: bounds.minY + inset))
			glyphPath.line(to: NSPoint(x: bounds.maxX - inset, y: bounds.maxY - inset))
			glyphPath.move(to: NSPoint(x: bounds.maxX - inset, y: bounds.minY + inset))
			glyphPath.line(to: NSPoint(x: bounds.minX + inset, y: bounds.maxY - inset))
			glyphPath.lineWidth = 1.25
			glyphPath.lineCapStyle = .round
			NSColor(srgbRed: 0.30, green: 0.02, blue: 0.0, alpha: 0.82).setStroke()
			glyphPath.stroke()
		}
	}
}

private final class PopupMutedTrafficDotView: NSView {
	var isDarkSurface = false {
		didSet { needsDisplay = true }
	}

	override func draw(_ dirtyRect: NSRect) {
		let dotRect = bounds.insetBy(dx: 0.5, dy: 0.5)
		let path = NSBezierPath(ovalIn: dotRect)
		let fill = isDarkSurface
			? NSColor(white: 1.0, alpha: 0.16)
			: NSColor(white: 0.0, alpha: 0.11)
		fill.setFill()
		path.fill()
	}
}

final class ExtensionPopupChromeBarView: NSView {
	let closeDot = PopupCloseDotButton(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
	private let mutedDot1 = PopupMutedTrafficDotView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
	private let mutedDot2 = PopupMutedTrafficDotView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
	private let bottomHairline = NSView()

	var onClose: (() -> Void)? {
		didSet { closeDot.onClose = onClose }
	}
	var onInspect: (() -> Void)?

	private var isDarkSurface = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		addSubview(closeDot)
		addSubview(mutedDot1)
		addSubview(mutedDot2)
		bottomHairline.wantsLayer = true
		addSubview(bottomHairline)
		updateAppearance(isDark: false)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateAppearance(isDark: Bool) {
		isDarkSurface = isDark
		layer?.backgroundColor = (
			isDark
				? NSColor(srgbRed: 0.145, green: 0.148, blue: 0.160, alpha: 1.0)
				: NSColor(srgbRed: 0.985, green: 0.985, blue: 0.990, alpha: 1.0)
		).cgColor
		bottomHairline.layer?.backgroundColor = (
			isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.06)
		).cgColor
		mutedDot1.isDarkSurface = isDark
		mutedDot2.isDarkSurface = isDark
	}

	override func layout() {
		super.layout()
		let dotSize: CGFloat = 12
		let dotY = ((bounds.height - dotSize) * 0.5).rounded()
		let leadingX: CGFloat = bounds.width >= 44 ? 10 : max(4, ((bounds.width - dotSize) * 0.5).rounded())
		closeDot.frame = NSRect(x: leadingX, y: dotY, width: dotSize, height: dotSize)
		let showMutedDots = bounds.width >= 74
		mutedDot1.isHidden = !showMutedDots
		mutedDot2.isHidden = !showMutedDots
		if showMutedDots {
			mutedDot1.frame = NSRect(x: leadingX + 20, y: dotY, width: dotSize, height: dotSize)
			mutedDot2.frame = NSRect(x: leadingX + 40, y: dotY, width: dotSize, height: dotSize)
		}
		bottomHairline.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 0.5)
	}

	override func mouseDown(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if closeDot.frame.contains(point) {
			return
		}
		window?.performDrag(with: event)
	}

	override func rightMouseDown(with event: NSEvent) {
		guard onInspect != nil else {
			super.rightMouseDown(with: event)
			return
		}
		let menu = NSMenu(title: "Extension Popup")
		let inspectItem = NSMenuItem(title: "Inspect Popup", action: #selector(handleInspect(_:)), keyEquivalent: "")
		inspectItem.target = self
		menu.addItem(inspectItem)
		NSMenu.popUpContextMenu(menu, with: event, for: self)
	}

	@objc private func handleInspect(_ sender: Any?) {
		onInspect?()
	}
}

// MARK: - Floating Key-Capable Extension Popup Panel

final class ExtensionPopupPanel: NSPanel {
	var onRequestDismiss: (() -> Void)?

	init(contentRect: NSRect) {
		super.init(
			contentRect: contentRect,
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		level = .floating
		isOpaque = false
		backgroundColor = .clear
		hasShadow = true
		isReleasedWhenClosed = false
		hidesOnDeactivate = false
		isMovableByWindowBackground = false
		collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
		setAccessibilityRole(.popover)
		setAccessibilityIdentifier("extensionPopupPanel")
	}

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { false }

	// Headless test guard: never order real desktop windows under .prohibited policy.
	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}

	override func orderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFront(sender)
	}

	override func orderFrontRegardless() {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFrontRegardless()
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.makeKeyAndOrderFront(sender)
	}

	override func keyDown(with event: NSEvent) {
		let hasMarkedText = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
		if !hasMarkedText,
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
			onRequestDismiss?()
			return
		}
		super.keyDown(with: event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		let hasMarkedText = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
		if !hasMarkedText, event.type == .keyDown {
			let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
			if event.keyCode == 53 && mods.isEmpty {
				onRequestDismiss?()
				return true
			}
			if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
				onRequestDismiss?()
				return true
			}
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		onRequestDismiss?()
	}
}

// MARK: - Extension Popup Panel Controller

protocol ExtensionPopupPanelControllerDelegate: AnyObject {
	func extensionPopupPanelDidDismiss(popupHandle: ri_handle, initiatedBySDK: Bool)
	func extensionPopupPanelDidRequestInspect(popupHandle: ri_handle)
	func extensionPopupPanelShouldAllowOutsideDismiss(forClickedWindow clickedWindow: NSWindow?) -> Bool
	func extensionPopupPanelActiveStageTabHandle() -> ri_handle
}

final class ExtensionPopupPanelController: NSObject, NSWindowDelegate {
	let sdkBridge: SDKBridge
	let showWindow: Bool
	weak var delegate: ExtensionPopupPanelControllerDelegate?

	private(set) var activePopupHandle: ri_handle = 0
	private(set) var activeProfileHandle: ri_handle = 0
	private(set) var activeExtensionID: String?
	private(set) var activeTabHandle: ri_handle = 0
	private(set) var isInspectedByDevTools = false
	private(set) var inspectorTabHandles: Set<ri_handle> = []
	private(set) var currentContentSize: NSSize = ExtensionPopupLayout.defaultContentSize
	private(set) var panel: ExtensionPopupPanel?

	private var containerView: NSView?
	private var chromeBarView: ExtensionPopupChromeBarView?
	private var webHostView: StageWebSubviewHost?
	private var outsideClickMonitor: Any?
	private var globalClickMonitor: Any?
	private var isDismissing = false

	var isPresented: Bool {
		activePopupHandle != 0 && panel != nil
	}

	init(sdkBridge: SDKBridge, showWindow: Bool = true) {
		self.sdkBridge = sdkBridge
		self.showWindow = showWindow
		super.init()
	}

	deinit {
		removeEventMonitors()
	}

	func present(
		event: SDKExtensionPopupEvent,
		anchorScreenRect: NSRect?,
		parentWindow: NSWindow?,
		isDarkAppearance: Bool
	) {
		if activePopupHandle != 0 {
			dismiss(initiatedBySDK: false)
		}

		let initialContentSize = ExtensionPopupLayout.clampedContentSize(
			NSSize(width: CGFloat(event.width), height: CGFloat(event.height))
		)
		let visibleFrame = resolvedVisibleScreenFrame(anchorScreenRect: anchorScreenRect, parentWindow: parentWindow)
		let frame = ExtensionPopupLayout.computeInitialFrame(
			contentSize: initialContentSize,
			anchorScreenRect: anchorScreenRect,
			visibleScreenFrame: visibleFrame
		)

		let popupPanel = ExtensionPopupPanel(contentRect: frame)
		popupPanel.delegate = self
		popupPanel.onRequestDismiss = { [weak self] in
			self?.dismiss(initiatedBySDK: false)
		}

		let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
		container.wantsLayer = true
		container.layer?.cornerRadius = ExtensionPopupLayout.cornerRadius
		container.layer?.cornerCurve = .continuous
		container.layer?.masksToBounds = true
		container.layer?.borderWidth = 0.5
		container.layer?.borderColor = (
			isDarkAppearance ? NSColor(white: 1.0, alpha: 0.14) : NSColor(white: 0.0, alpha: 0.12)
		).cgColor
		container.layer?.backgroundColor = (
			isDarkAppearance
				? NSColor(srgbRed: 0.145, green: 0.148, blue: 0.160, alpha: 1.0)
				: NSColor.white
		).cgColor

		// Arc renders extension popups framelessly without a fake traffic-light bar.
		let host = StageWebSubviewHost(frame: NSRect(origin: .zero, size: frame.size))
		host.autoresizingMask = [.width, .height]

		container.addSubview(host)
		popupPanel.contentView = container

		self.panel = popupPanel
		self.containerView = container
		self.chromeBarView = nil
		self.webHostView = host
		self.activePopupHandle = event.popupHandle
		self.activeProfileHandle = event.profileHandle
		self.activeExtensionID = event.extensionID
		self.activeTabHandle = event.tabHandle
		self.currentContentSize = initialContentSize
		self.isInspectedByDevTools = false
		self.inspectorTabHandles.removeAll()
		self.isDismissing = false

		_ = sdkBridge.attachExtensionPopup(event.popupHandle, to: host)
		host.fitContent()

		if showWindow && NSApp.activationPolicy() != .prohibited {
			if ArcMotion.shouldReduceMotion {
				popupPanel.alphaValue = 1.0
				popupPanel.makeKeyAndOrderFront(nil)
			} else if let layer = container.layer {
				popupPanel.alphaValue = 0.0
				let startTransform = ArcMotion.anchoredTransform(
					bounds: container.bounds,
					currentAnchor: layer.anchorPoint,
					visualAnchor: .topCenter,
					scale: 0.96,
					visualOffset: CGSize(width: 0, height: -4),
					isGeometryFlipped: layer.isGeometryFlipped
				)
				layer.transform = startTransform
				popupPanel.makeKeyAndOrderFront(nil)
				NSAnimationContext.runAnimationGroup { context in
					context.duration = 0.15
					context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
					popupPanel.animator().alphaValue = 1.0
				}
				layer.transform = CATransform3DIdentity
				layer.add(
					ArcMotion.springAnimation(
						keyPath: "transform",
						spec: ArcMotion.overlayPopIn,
						fromValue: NSValue(caTransform3D: startTransform),
						toValue: NSValue(caTransform3D: CATransform3DIdentity)
					),
					forKey: "popupPopIn"
				)
			} else {
				popupPanel.makeKeyAndOrderFront(nil)
			}
			installEventMonitors()
		}
		_ = sdkBridge.focusExtensionPopup(event.popupHandle)
	}

	func resize(event: SDKExtensionPopupEvent, parentWindow: NSWindow?) {
		guard event.popupHandle == activePopupHandle, let panel else { return }
		let nextSize = ExtensionPopupLayout.clampedContentSize(
			NSSize(width: CGFloat(event.width), height: CGFloat(event.height))
		)
		guard nextSize != currentContentSize else { return }
		currentContentSize = nextSize

		let visibleFrame = resolvedVisibleScreenFrame(anchorScreenRect: panel.frame, parentWindow: parentWindow)
		let nextFrame = ExtensionPopupLayout.computeResizedFrame(
			from: panel.frame,
			newContentSize: nextSize,
			visibleScreenFrame: visibleFrame
		)
		// Apply resize immediately to avoid AppKit's sluggish setFrame(..., animate: true) lag.
		panel.setFrame(nextFrame, display: true, animate: false)
		webHostView?.fitContent()
	}

	func markInspectedByDevTools(inspectorTabHandle: ri_handle = 0) {
		guard activePopupHandle != 0 else { return }
		isInspectedByDevTools = true
		if inspectorTabHandle != 0 {
			inspectorTabHandles.insert(inspectorTabHandle)
		}
	}

	func inspectorDidClose(inspectorTabHandle: ri_handle) {
		inspectorTabHandles.remove(inspectorTabHandle)
		if inspectorTabHandles.isEmpty {
			isInspectedByDevTools = false
		}
	}

	func shouldDismissOnOutsideClick(clickedWindow: NSWindow?) -> Bool {
		guard isPresented, !isDismissing else { return false }
		if let panel, clickedWindow === panel {
			return false
		}
		if isInspectedByDevTools {
			return false
		}
		if let delegate, !delegate.extensionPopupPanelShouldAllowOutsideDismiss(forClickedWindow: clickedWindow) {
			return false
		}
		return true
	}

	func dismiss(initiatedBySDK: Bool) {
		guard activePopupHandle != 0 || panel != nil, !isDismissing else { return }
		isDismissing = true
		removeEventMonitors()

		let closingHandle = activePopupHandle
		activePopupHandle = 0
		activeProfileHandle = 0
		activeExtensionID = nil
		activeTabHandle = 0
		isInspectedByDevTools = false
		inspectorTabHandles.removeAll()

		if closingHandle != 0 {
			_ = sdkBridge.detachExtensionPopup(closingHandle)
			if !initiatedBySDK {
				_ = sdkBridge.closeExtensionPopup(closingHandle)
			}
		}

		if let popupPanel = panel {
			popupPanel.onRequestDismiss = nil
			popupPanel.delegate = nil
			if showWindow && NSApp.activationPolicy() != .prohibited && !ArcMotion.shouldReduceMotion && !initiatedBySDK {
				NSAnimationContext.runAnimationGroup({ context in
					context.duration = 0.11
					context.timingFunction = CAMediaTimingFunction(name: .easeOut)
					popupPanel.animator().alphaValue = 0.0
				}, completionHandler: {
					popupPanel.orderOut(nil)
					popupPanel.close()
				})
			} else {
				popupPanel.orderOut(nil)
				popupPanel.close()
			}
		}
		panel = nil
		containerView = nil
		chromeBarView = nil
		webHostView = nil
		isDismissing = false

		if closingHandle != 0 {
			delegate?.extensionPopupPanelDidDismiss(popupHandle: closingHandle, initiatedBySDK: initiatedBySDK)
		}
	}

	// MARK: - NSWindowDelegate

	func windowDidResignKey(_ notification: Notification) {
		guard isPresented, !isDismissing else { return }
		guard !isInspectedByDevTools else { return }
		if let keyWin = NSApp?.keyWindow,
		   let delegate,
		   !delegate.extensionPopupPanelShouldAllowOutsideDismiss(forClickedWindow: keyWin) {
			return
		}
		dismiss(initiatedBySDK: false)
	}

	// MARK: - Event Monitors & Screen Helpers

	@discardableResult
	func handleLocalMouseEvent(_ event: NSEvent) -> NSEvent? {
		guard isPresented else { return event }
		guard shouldDismissOnOutsideClick(clickedWindow: event.window) else { return event }
		if event.type == .leftMouseDown,
		   !event.modifierFlags.contains(.control),
		   let activeExtID = activeExtensionID,
		   let trigger = Self.extensionActionTriggerView(for: event),
		   trigger.extensionID == activeExtID {
			let triggerTab = trigger.tabHandle ?? delegate?.extensionPopupPanelActiveStageTabHandle() ?? 0
			if activeTabHandle == 0 || triggerTab == 0 || triggerTab == activeTabHandle {
				trigger.suppressNextLeftClick()
			}
		}
		dismiss(initiatedBySDK: false)
		return event
	}

	private static func extensionActionTriggerView(for event: NSEvent) -> ExtensionActionTriggerNSView? {
		guard let contentView = event.window?.contentView else { return nil }
		let hitPoint = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
		var current = contentView.hitTest(hitPoint)
		while let view = current {
			if let trigger = view as? ExtensionActionTriggerNSView {
				return trigger
			}
			current = view.superview
		}
		return nil
	}

	private func installEventMonitors() {
		removeEventMonitors()
		outsideClickMonitor = NSEvent.addLocalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
		) { [weak self] event in
			guard let self else { return event }
			return self.handleLocalMouseEvent(event)
		}
		globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown]
		) { [weak self] _ in
			guard let self, self.isPresented, !self.isInspectedByDevTools else { return }
			self.dismiss(initiatedBySDK: false)
		}
	}

	private func removeEventMonitors() {
		if let outsideClickMonitor {
			NSEvent.removeMonitor(outsideClickMonitor)
			self.outsideClickMonitor = nil
		}
		if let globalClickMonitor {
			NSEvent.removeMonitor(globalClickMonitor)
			self.globalClickMonitor = nil
		}
	}

	private func resolvedVisibleScreenFrame(anchorScreenRect: NSRect?, parentWindow: NSWindow?) -> NSRect {
		if let anchor = anchorScreenRect,
		   let matched = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
			return matched.visibleFrame
		}
		if let screen = parentWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first {
			return screen.visibleFrame
		}
		return NSRect(x: 0, y: 0, width: 1440, height: 900)
	}
}
