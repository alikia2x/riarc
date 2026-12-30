import AppKit
import QuartzCore

// MARK: - Configuration & Placement Geometry

enum AnchoredPanelShadowStyle: Equatable {
	/// Content draws its own shadow and transparent margin (e.g. asymmetric tooltips or arrowed bubbles).
	/// Presenter still enforces `hasShadow = false`, `constrainFrameRect`, and `cardFrame` hit-passthrough.
	case none(padding: CGFloat = 0)
	/// Inner `CALayer` drop shadow masked by an even-odd `CAShapeLayer` cutout around `cardFrame`
	/// so translucent frosted glass never darkens and shadows never clip at card edges.
	case evenOddCutout(
		padding: CGFloat = 24,
		cornerRadius: CGFloat = 12,
		shadowRadius: CGFloat = 14,
		shadowOffsetY: CGFloat = -4,
		lightOpacity: Float = 0.22,
		darkOpacity: Float = 0.42
	)

	var padding: CGFloat {
		switch self {
		case .none(let padding): return max(0, padding)
		case .evenOddCutout(let padding, _, _, _, _, _): return max(0, padding)
		}
	}

	var usesEmbeddedPadding: Bool {
		if case .none = self { return true }
		return false
	}
}

enum AnchoredPanelDismissMode: Equatable {
	case anyInteraction
	case outsideCardOrEscape
	case outsideCardClickOnly
}

struct AnchoredPanelConfiguration {
	var level: NSWindow.Level = .popUpMenu
	var elevatesAboveParent: Bool = false
	var keyWithoutMain: Bool = false
	var ignoresMouseEvents: Bool = false
	var acceptsMouseMovedEvents: Bool = false
	var hidesOnDeactivate: Bool = true
	var attachesAsChildWindow: Bool = true
	var collectionBehavior: NSWindow.CollectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
	var shadowStyle: AnchoredPanelShadowStyle = .evenOddCutout()
	var dismissMode: AnchoredPanelDismissMode = .outsideCardClickOnly
	var dismissOnParentResignKey: Bool = true
	var dismissOnAppResignActive: Bool = true
	var allowChildMenuWindows: Bool = false
	var locksFloatingSidebarAutoHide: Bool = false
	var suppressesToggleAnchorClick: Bool = true
	var supportsCommandWDismiss: Bool = false
	var accessibilityRole: NSAccessibility.Role? = nil
	var accessibilityIdentifier: String? = nil
}

enum AnchoredPlacementSolver {
	static func paddedFrame(fromCardFrame cardFrame: NSRect, padding: CGFloat) -> NSRect {
		let pad = max(0, padding)
		return NSRect(
			x: (cardFrame.origin.x - pad).rounded(),
			y: (cardFrame.origin.y - pad).rounded(),
			width: cardFrame.width + pad * 2,
			height: cardFrame.height + pad * 2
		)
	}

	static func cardFrame(fromPaddedFrame paddedFrame: NSRect, padding: CGFloat) -> NSRect {
		let pad = max(0, padding)
		return NSRect(
			x: paddedFrame.origin.x + pad,
			y: paddedFrame.origin.y + pad,
			width: max(0, paddedFrame.width - pad * 2),
			height: max(0, paddedFrame.height - pad * 2)
		)
	}

	static func clampedCardFrame(_ cardFrame: NSRect, to visibleScreenFrame: NSRect, margin: CGFloat = 8) -> NSRect {
		guard visibleScreenFrame.width > 0, visibleScreenFrame.height > 0 else { return cardFrame }
		let minX = visibleScreenFrame.minX + margin
		let maxX = max(minX, visibleScreenFrame.maxX - margin - cardFrame.width)
		let minY = visibleScreenFrame.minY + margin
		let maxY = max(minY, visibleScreenFrame.maxY - margin - cardFrame.height)
		return NSRect(
			x: min(maxX, max(minX, cardFrame.origin.x)).rounded(),
			y: min(maxY, max(minY, cardFrame.origin.y)).rounded(),
			width: cardFrame.width,
			height: cardFrame.height
		)
	}

	static func visibleScreenFrame(forAnchorRect anchorRect: NSRect?, parentWindow: NSWindow?) -> NSRect {
		if let anchorRect, let matched = NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) }) {
			return matched.visibleFrame
		}
		if let screen = parentWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first {
			return screen.visibleFrame
		}
		return NSRect(x: 0, y: 0, width: 1440, height: 900)
	}
}

// MARK: - Hit-Passthrough Padded Stage & Even-Odd Shadow Cutout

final class AnchoredPanelStageView: NSView {
	var shadowStyle: AnchoredPanelShadowStyle {
		didSet {
			if oldValue != shadowStyle {
				rebuildShadowLayersIfNeeded()
				updateShadowGeometry()
			}
		}
	}
	var cardFrame: NSRect = .zero {
		didSet { if oldValue != cardFrame { updateShadowGeometry() } }
	}

	private(set) weak var hostedContentView: NSView?
	private var isDarkAppearance = false
	private var shadowHostLayer: CALayer?
	private var shadowLayer: CALayer?
	private var shadowCutoutMask: CAShapeLayer?

	init(frame frameRect: NSRect, shadowStyle: AnchoredPanelShadowStyle) {
		self.shadowStyle = shadowStyle
		super.init(frame: frameRect)
		wantsLayer = true
		clipsToBounds = false
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.masksToBounds = false
		rebuildShadowLayersIfNeeded()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func installContentView(_ view: NSView) {
		guard hostedContentView !== view else { return }
		hostedContentView?.removeFromSuperview()
		hostedContentView = view
		addSubview(view)
	}

	func detachContentView() {
		hostedContentView?.removeFromSuperview()
		hostedContentView = nil
	}

	func updateShadowAppearance(isDark: Bool) {
		isDarkAppearance = isDark
		guard case .evenOddCutout(_, _, _, _, let lightOpacity, let darkOpacity) = shadowStyle,
		      let shadowLayer else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowLayer.shadowOpacity = isDark ? darkOpacity : lightOpacity
		CATransaction.commit()
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let localPoint = convert(point, from: superview)
		guard cardFrame.contains(localPoint) else { return nil }
		return super.hitTest(point)
	}

	override func layout() {
		super.layout()
		updateShadowGeometry()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		updateShadowGeometry()
	}

	private func rebuildShadowLayersIfNeeded() {
		shadowHostLayer?.removeFromSuperlayer()
		shadowHostLayer = nil
		shadowLayer = nil
		shadowCutoutMask = nil

		guard case .evenOddCutout(_, _, let shadowRadius, let shadowOffsetY, let lightOpacity, let darkOpacity) = shadowStyle else {
			return
		}
		let host = CALayer()
		host.backgroundColor = NSColor.clear.cgColor
		host.masksToBounds = false

		let shadow = CALayer()
		shadow.backgroundColor = NSColor.clear.cgColor
		shadow.masksToBounds = false
		shadow.shadowColor = NSColor.black.cgColor
		shadow.shadowRadius = shadowRadius
		shadow.shadowOffset = CGSize(width: 0, height: shadowOffsetY)
		shadow.shadowOpacity = isDarkAppearance ? darkOpacity : lightOpacity

		let cutout = CAShapeLayer()
		cutout.fillRule = .evenOdd

		host.addSublayer(shadow)
		host.mask = cutout
		layer?.insertSublayer(host, at: 0)

		shadowHostLayer = host
		shadowLayer = shadow
		shadowCutoutMask = cutout
		updateShadowGeometry()
	}

	private func updateShadowGeometry() {
		guard case .evenOddCutout(_, let cornerRadius, _, _, _, _) = shadowStyle,
		      let shadowHostLayer, let shadowLayer, let shadowCutoutMask,
		      !bounds.isEmpty, !cardFrame.isEmpty else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowHostLayer.frame = bounds
		shadowLayer.frame = shadowHostLayer.bounds
		let r = min(cornerRadius, min(cardFrame.width, cardFrame.height) * 0.5)
		let cardPath = CGPath(roundedRect: cardFrame, cornerWidth: r, cornerHeight: r, transform: nil)
		shadowLayer.shadowPath = cardPath

		let cutoutPath = CGMutablePath()
		cutoutPath.addRect(shadowHostLayer.bounds)
		cutoutPath.addPath(cardPath)
		shadowCutoutMask.frame = shadowHostLayer.bounds
		shadowCutoutMask.path = cutoutPath
		CATransaction.commit()
	}
}

// MARK: - Hardened Borderless NSPanel

final class AnchoredPanel: NSPanel {
	var allowsKeyWindow: Bool = false
	var onEscapeKey: (() -> Void)?
	var onCommandWKey: (() -> Void)?
	var onKeyStatusChanged: ((Bool) -> Void)?

	override var canBecomeKey: Bool { allowsKeyWindow }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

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

	override func becomeKey() {
		super.becomeKey()
		onKeyStatusChanged?(true)
	}

	override func resignKey() {
		super.resignKey()
		onKeyStatusChanged?(false)
	}

	static func hasActiveMarkedText(in window: NSWindow?) -> Bool {
		IMECompositionGuard.hasActiveMarkedText(in: window)
	}

	override func keyDown(with event: NSEvent) {
		if !IMECompositionGuard.hasActiveMarkedText(in: self),
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
		   let onEscapeKey {
			onEscapeKey()
			return
		}
		super.keyDown(with: event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if !IMECompositionGuard.hasActiveMarkedText(in: self), event.type == .keyDown {
			let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
			if event.keyCode == 53 && mods.isEmpty, let onEscapeKey {
				onEscapeKey()
				return true
			}
			if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w", let onCommandWKey {
				onCommandWKey()
				return true
			}
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		guard !IMECompositionGuard.hasActiveMarkedText(in: self) else { return }
		onEscapeKey?()
	}
}

// MARK: - Unified Floating Panel Presenter

final class AnchoredPanelPresenter: NSObject, NSWindowDelegate {
	enum DismissReason: Equatable {
		case explicit, outsideClick, escapeKey, commandWKey, resignedKey
		case parentResignedKey, parentClosed, appResignedActive
	}

	static let ownedPanelKeyStateDidChangeNotification = Notification.Name("RiArcAnchoredPanelOwnedKeyStateDidChange")
	static let floatingSidebarAutoHideLockDidChangeNotification = Notification.Name("RiArcAnchoredPanelAutoHideLockDidChange")
	static var onOwnedPanelKeyStateChanged: ((NSWindow, Bool) -> Void)?
	static var onFloatingSidebarAutoHideLockChanged: ((NSWindow, Bool) -> Void)?

	private static var keyPanelIDsByParent: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]
	private static var autoHideLockCountByParent: [ObjectIdentifier: Int] = [:]
	private static var externalAutoHideLockOwnersByParent: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]

	static func hasKeyOwnedPanel(for parentWindow: NSWindow) -> Bool {
		!(keyPanelIDsByParent[ObjectIdentifier(parentWindow)]?.isEmpty ?? true)
	}

	static func floatingSidebarAutoHideLockCount(for parentWindow: NSWindow) -> Int {
		let key = ObjectIdentifier(parentWindow)
		return (autoHideLockCountByParent[key] ?? 0) + (externalAutoHideLockOwnersByParent[key]?.count ?? 0)
	}

	static func registerOwnedPanelKeyState(
		ownerID: ObjectIdentifier,
		parentWindow: NSWindow,
		isKey: Bool,
		restoreWebFocus: Bool = true
	) {
		let parentKey = ObjectIdentifier(parentWindow)
		let hadKey = !(keyPanelIDsByParent[parentKey]?.isEmpty ?? true)
		var set = keyPanelIDsByParent[parentKey] ?? []
		if isKey { set.insert(ownerID) } else { set.remove(ownerID) }
		keyPanelIDsByParent[parentKey] = set.isEmpty ? nil : set
		let hasKey = !set.isEmpty
		if hadKey != hasKey {
			onOwnedPanelKeyStateChanged?(parentWindow, hasKey)
			NotificationCenter.default.post(
				name: ownedPanelKeyStateDidChangeNotification,
				object: parentWindow,
				userInfo: [
					"hasKeyOwnedPanel": hasKey,
					"restoreWebFocus": restoreWebFocus
				]
			)
		}
	}

	static func setExternalFloatingSidebarAutoHideLock(
		ownerID: ObjectIdentifier,
		parentWindow: NSWindow,
		locked: Bool
	) {
		let key = ObjectIdentifier(parentWindow)
		let previousTotal = floatingSidebarAutoHideLockCount(for: parentWindow)
		var owners = externalAutoHideLockOwnersByParent[key] ?? []
		if locked {
			owners.insert(ownerID)
		} else {
			owners.remove(ownerID)
		}
		externalAutoHideLockOwnersByParent[key] = owners.isEmpty ? nil : owners
		let nextTotal = floatingSidebarAutoHideLockCount(for: parentWindow)
		if previousTotal == 0 && nextTotal > 0 {
			onFloatingSidebarAutoHideLockChanged?(parentWindow, true)
			NotificationCenter.default.post(
				name: floatingSidebarAutoHideLockDidChangeNotification,
				object: parentWindow,
				userInfo: ["locked": true]
			)
		} else if previousTotal > 0 && nextTotal == 0 {
			onFloatingSidebarAutoHideLockChanged?(parentWindow, false)
			NotificationCenter.default.post(
				name: floatingSidebarAutoHideLockDidChangeNotification,
				object: parentWindow,
				userInfo: ["locked": false]
			)
		}
	}

	let configuration: AnchoredPanelConfiguration

	var onDismiss: ((DismissReason) -> Void)?
	var shouldAllowOutsideDismiss: ((NSWindow?) -> Bool)?
	var onWillDismissFromLocalMouseDown: ((NSEvent) -> Bool)?
	var onKeyStatusChanged: ((NSWindow?, Bool) -> Void)?
	var onFloatingSidebarAutoHideLockChanged: ((NSWindow, Bool) -> Void)?
	var isPinnedByInspector: Bool = false

	private(set) var panel: AnchoredPanel?
	private(set) var stageView: AnchoredPanelStageView?
	private(set) var isVisible = false
	private weak var attachedParentWindow: NSWindow?
	private weak var lockedAutoHideParentWindow: NSWindow?
	private weak var keyPinnedParentWindow: NSWindow?
	private weak var anchorControlView: NSView?

	private var localEventMonitor: Any?
	private var globalEventMonitor: Any?
	private var observers: [NSObjectProtocol] = []
	private var menuTrackingDepth: Int = 0
	private var isDismissing = false
	private var isPresentingKeyPanel = false

	var activePanel: AnchoredPanel? { isVisible ? panel : nil }
	var contentLayer: CALayer? { stageView?.hostedContentView?.layer ?? stageView?.layer }

	var activeCardFrameInScreen: NSRect {
		guard let panel else { return .zero }
		return AnchoredPlacementSolver.cardFrame(fromPaddedFrame: panel.frame, padding: configuration.shadowStyle.padding)
	}

	var hasActiveResources: Bool {
		isVisible || attachedParentWindow != nil || lockedAutoHideParentWindow != nil
			|| keyPinnedParentWindow != nil || localEventMonitor != nil
			|| globalEventMonitor != nil || !observers.isEmpty
	}

	init(configuration: AnchoredPanelConfiguration = AnchoredPanelConfiguration()) {
		self.configuration = configuration
		super.init()
	}

	deinit { hide(notify: false) }

	func armPendingDismissMonitors(for parentWindow: NSWindow?, installEventMonitors: Bool = true) {
		installDismissObservers(for: parentWindow, installEventMonitors: installEventMonitors)
	}

	func present(
		contentView: NSView,
		paddedFrame: NSRect,
		cardFrameInPanel: NSRect? = nil,
		parentWindow: NSWindow?,
		anchorControlView: NSView? = nil,
		isDark: Bool,
		showWindow: Bool = true,
		installEventMonitors: Bool = true
	) {
		let pad = configuration.shadowStyle.padding
		let resolvedCard = cardFrameInPanel ?? NSRect(
			x: pad, y: pad,
			width: max(0, paddedFrame.width - pad * 2),
			height: max(0, paddedFrame.height - pad * 2)
		)
		presentInternal(
			contentView: contentView,
			paddedFrame: paddedFrame,
			cardFrameInPanel: resolvedCard,
			contentFillsStage: configuration.shadowStyle.usesEmbeddedPadding,
			parentWindow: parentWindow,
			anchorControlView: anchorControlView,
			isDark: isDark,
			showWindow: showWindow,
			installEventMonitors: installEventMonitors
		)
	}

	func present(
		cardContentView: NSView,
		cardFrameInScreen: NSRect,
		parentWindow: NSWindow?,
		anchorControlView: NSView? = nil,
		isDark: Bool,
		showWindow: Bool = true,
		installEventMonitors: Bool = true,
		beforeOrderFront: (() -> Void)? = nil
	) {
		let pad = configuration.shadowStyle.padding
		let paddedFrame = AnchoredPlacementSolver.paddedFrame(fromCardFrame: cardFrameInScreen, padding: pad)
		let cardInPanel = NSRect(x: pad, y: pad, width: cardFrameInScreen.width, height: cardFrameInScreen.height)
		presentInternal(
			contentView: cardContentView,
			paddedFrame: paddedFrame,
			cardFrameInPanel: cardInPanel,
			contentFillsStage: false,
			parentWindow: parentWindow,
			anchorControlView: anchorControlView,
			isDark: isDark,
			showWindow: showWindow,
			installEventMonitors: installEventMonitors,
			beforeOrderFront: beforeOrderFront
		)
	}

	func updateCardFrameInScreen(_ cardFrameInScreen: NSRect) {
		guard let panel, let stageView else { return }
		let pad = configuration.shadowStyle.padding
		let paddedFrame = AnchoredPlacementSolver.paddedFrame(fromCardFrame: cardFrameInScreen, padding: pad)
		let cardInPanel = NSRect(x: pad, y: pad, width: cardFrameInScreen.width, height: cardFrameInScreen.height)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		panel.setFrame(paddedFrame, display: true, animate: false)
		stageView.frame = NSRect(origin: .zero, size: paddedFrame.size)
		stageView.cardFrame = cardInPanel
		if let contentView = stageView.hostedContentView {
			contentView.frame = configuration.shadowStyle.usesEmbeddedPadding ? stageView.bounds : cardInPanel
			contentView.layoutSubtreeIfNeeded()
		}
		stageView.layoutSubtreeIfNeeded()
		CATransaction.commit()
	}

	func resizeCard(
		to newCardSize: NSSize,
		preservingTopEdge: Bool = true,
		clampingToScreenOf parentWindow: NSWindow? = nil,
		margin: CGFloat = 8
	) {
		guard isVisible, panel != nil else { return }
		let current = activeCardFrameInScreen
		guard !current.isEmpty else { return }
		let targetWidth = newCardSize.width.rounded(.up)
		let targetHeight = newCardSize.height.rounded(.up)
		guard abs(current.width - targetWidth) > 0.5 || abs(current.height - targetHeight) > 0.5 else {
			return
		}
		let newY = preservingTopEdge ? (current.maxY - targetHeight) : current.origin.y
		let raw = NSRect(x: current.origin.x, y: newY, width: targetWidth, height: targetHeight)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: current,
			parentWindow: parentWindow ?? attachedParentWindow
		)
		let clamped = AnchoredPlacementSolver.clampedCardFrame(raw, to: visibleScreen, margin: margin)
		updateCardFrameInScreen(clamped)
	}

	func hide(notify: Bool = false, reason: DismissReason = .explicit) {
		guard hasActiveResources || panel?.isVisible == true, !isDismissing else { return }
		isDismissing = true
		isVisible = false
		isPresentingKeyPanel = false
		anchorControlView = nil
		menuTrackingDepth = 0
		removeDismissObservers()
		let restoreWebFocus = (reason != .appResignedActive && reason != .parentClosed)
		updateKeyStatePin(isKey: false, restoreWebFocus: restoreWebFocus)
		releaseAutoHideLock()
		if let panel {
			attachedParentWindow?.removeChildWindow(panel)
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
		isDismissing = false
		if notify { onDismiss?(reason) }
	}

	func closeAndRelease() {
		isPinnedByInspector = false
		hide(notify: false)
		if let panel {
			panel.onEscapeKey = nil
			panel.onCommandWKey = nil
			panel.onKeyStatusChanged = nil
			panel.delegate = nil
			panel.orderOut(nil)
			panel.contentView = nil
			panel.close()
		}
		stageView?.detachContentView()
		stageView = nil
		panel = nil
	}

	func resetForTesting() { closeAndRelease() }

	func shouldDismissOnOutsideClick(clickedWindow: NSWindow?, locationInWindow: NSPoint? = nil) -> Bool {
		guard isVisible, !isDismissing else { return false }
		if let panel, clickedWindow === panel {
			guard let locationInWindow, let stageView, !stageView.cardFrame.contains(locationInWindow) else {
				return false
			}
		}
		if isPinnedByInspector { return false }
		if configuration.allowChildMenuWindows {
			if menuTrackingDepth > 0 { return false }
			if let clickedWindow, clickedWindow !== panel, isExemptChildOrMenuWindow(clickedWindow) { return false }
		}
		let effectiveWindow = (clickedWindow === panel) ? nil : clickedWindow
		if let shouldAllowOutsideDismiss, !shouldAllowOutsideDismiss(effectiveWindow) { return false }
		return true
	}

	func handlePanelDidResignKey() {
		updateKeyStatePin(isKey: false)
		guard isVisible, !isDismissing, !isPresentingKeyPanel, !isPinnedByInspector else { return }
		if configuration.allowChildMenuWindows {
			if menuTrackingDepth > 0 { return }
			if let keyWin = NSApp?.keyWindow, isExemptChildOrMenuWindow(keyWin) { return }
		}
		if let keyWin = NSApp?.keyWindow, let shouldAllowOutsideDismiss, !shouldAllowOutsideDismiss(keyWin) {
			return
		}
		hide(notify: true, reason: .resignedKey)
	}

	func windowDidResignKey(_ notification: Notification) { handlePanelDidResignKey() }

	@discardableResult
	func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
		if event.type == .keyDown, IMECompositionGuard.hasActiveMarkedText(in: event.window ?? NSApp?.keyWindow) {
			return event
		}
		switch configuration.dismissMode {
		case .anyInteraction:
			hide(notify: true, reason: event.type == .keyDown ? .escapeKey : .outsideClick)
			return event
		case .outsideCardOrEscape:
			if event.type == .keyDown {
				let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
				if event.keyCode == 53 && mods.isEmpty {
					hide(notify: true, reason: .escapeKey)
					return nil
				}
				return event
			}
			guard event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown else {
				return event
			}
			if isEventInsideActiveCard(event) { return event }
			guard shouldDismissOnOutsideClick(clickedWindow: event.window, locationInWindow: event.locationInWindow) else {
				return event
			}
			let swallow = evaluateToggleAnchorSuppression(for: event)
			hide(notify: true, reason: .outsideClick)
			return swallow ? nil : event
		case .outsideCardClickOnly:
			guard event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown else {
				return event
			}
			if isEventInsideActiveCard(event) { return event }
			guard shouldDismissOnOutsideClick(clickedWindow: event.window, locationInWindow: event.locationInWindow) else {
				return event
			}
			let swallow = evaluateToggleAnchorSuppression(for: event)
			hide(notify: true, reason: .outsideClick)
			return swallow ? nil : event
		}
	}

	// MARK: - Internal Presentation & Observers

	private func presentInternal(
		contentView: NSView,
		paddedFrame: NSRect,
		cardFrameInPanel: NSRect,
		contentFillsStage: Bool,
		parentWindow: NSWindow?,
		anchorControlView: NSView?,
		isDark: Bool,
		showWindow: Bool,
		installEventMonitors: Bool,
		beforeOrderFront: (() -> Void)? = nil
	) {
		let (panel, stageView) = ensurePanelAndStage(initialFrame: paddedFrame)
		self.anchorControlView = anchorControlView
		panel.level = (configuration.elevatesAboveParent && parentWindow != nil)
			? NSWindow.Level(rawValue: max(configuration.level.rawValue, (parentWindow?.level.rawValue ?? 0) + 1))
			: configuration.level
		stageView.installContentView(contentView)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		panel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		panel.setFrame(paddedFrame, display: true, animate: false)
		stageView.frame = NSRect(origin: .zero, size: paddedFrame.size)
		stageView.cardFrame = cardFrameInPanel
		stageView.updateShadowAppearance(isDark: isDark)
		contentView.frame = contentFillsStage ? stageView.bounds : cardFrameInPanel
		contentView.layoutSubtreeIfNeeded()
		stageView.layoutSubtreeIfNeeded()
		panel.alphaValue = 1.0
		CATransaction.commit()

		if configuration.attachesAsChildWindow {
			if attachedParentWindow !== parentWindow {
				attachedParentWindow?.removeChildWindow(panel)
				parentWindow?.addChildWindow(panel, ordered: .above)
				attachedParentWindow = parentWindow
			}
		} else if let previousParent = attachedParentWindow {
			previousParent.removeChildWindow(panel)
			attachedParentWindow = nil
		}

		if configuration.keyWithoutMain { keyPinnedParentWindow = parentWindow }
		acquireAutoHideLock(for: parentWindow)
		isVisible = true
		beforeOrderFront?()
		installDismissObservers(for: parentWindow, installEventMonitors: installEventMonitors)

		if showWindow && NSApp.activationPolicy() != .prohibited {
			if configuration.keyWithoutMain {
				isPresentingKeyPanel = true
				updateKeyStatePin(isKey: true)
				panel.makeKeyAndOrderFront(nil)
				isPresentingKeyPanel = false
				if !panel.isKeyWindow {
					updateKeyStatePin(isKey: false, restoreWebFocus: false)
				}
			} else {
				panel.orderFront(nil)
			}
		}
	}

	private func ensurePanelAndStage(initialFrame: NSRect) -> (AnchoredPanel, AnchoredPanelStageView) {
		if let panel, let stageView { return (panel, stageView) }
		let styleMask: NSWindow.StyleMask = configuration.keyWithoutMain ? [.borderless] : [.borderless, .nonactivatingPanel]
		let newPanel = AnchoredPanel(contentRect: initialFrame, styleMask: styleMask, backing: .buffered, defer: false)
		newPanel.allowsKeyWindow = configuration.keyWithoutMain
		newPanel.isOpaque = false
		newPanel.backgroundColor = .clear
		newPanel.hasShadow = false
		newPanel.ignoresMouseEvents = configuration.ignoresMouseEvents
		newPanel.acceptsMouseMovedEvents = configuration.acceptsMouseMovedEvents
		newPanel.isReleasedWhenClosed = false
		newPanel.hidesOnDeactivate = configuration.hidesOnDeactivate
		newPanel.isMovableByWindowBackground = false
		newPanel.animationBehavior = .none
		newPanel.level = configuration.level
		newPanel.collectionBehavior = configuration.collectionBehavior
		if let role = configuration.accessibilityRole { newPanel.setAccessibilityRole(role) }
		if let id = configuration.accessibilityIdentifier { newPanel.setAccessibilityIdentifier(id) }
		newPanel.onEscapeKey = { [weak self] in self?.hide(notify: true, reason: .escapeKey) }
		if configuration.supportsCommandWDismiss {
			newPanel.onCommandWKey = { [weak self] in self?.hide(notify: true, reason: .commandWKey) }
		}
		if configuration.keyWithoutMain {
			newPanel.delegate = self
			newPanel.onKeyStatusChanged = { [weak self] isKey in self?.updateKeyStatePin(isKey: isKey) }
		}
		let stage = AnchoredPanelStageView(frame: NSRect(origin: .zero, size: initialFrame.size), shadowStyle: configuration.shadowStyle)
		newPanel.contentView = stage
		self.panel = newPanel
		self.stageView = stage
		return (newPanel, stage)
	}

	private func isEventInsideActiveCard(_ event: NSEvent) -> Bool {
		guard let panel, let stageView, event.window === panel else { return false }
		return stageView.cardFrame.contains(event.locationInWindow)
	}

	private func isExemptChildOrMenuWindow(_ targetWindow: NSWindow) -> Bool {
		if let panel {
			if targetWindow === panel || targetWindow.parent === panel { return true }
			if panel.childWindows?.contains(where: { $0 === targetWindow }) == true { return true }
		}
		return targetWindow.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
	}

	private func evaluateToggleAnchorSuppression(for event: NSEvent) -> Bool {
		guard event.type == .leftMouseDown, !event.modifierFlags.contains(.control) else { return false }
		if let onWillDismissFromLocalMouseDown, onWillDismissFromLocalMouseDown(event) { return true }
		guard configuration.suppressesToggleAnchorClick, let anchor = anchorControlView, anchor.window === event.window else {
			return false
		}
		return anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
	}

	private func installDismissObservers(for parentWindow: NSWindow?, installEventMonitors: Bool) {
		removeDismissObservers()
		if installEventMonitors {
			let localMask: NSEvent.EventTypeMask
			switch configuration.dismissMode {
			case .anyInteraction:
				localMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
			case .outsideCardOrEscape:
				localMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
			case .outsideCardClickOnly:
				localMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
			}
			localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
				self?.handleLocalEvent(event) ?? event
			}
			if (configuration.dismissMode == .outsideCardClickOnly || configuration.dismissMode == .outsideCardOrEscape)
				&& NSApp.activationPolicy() != .prohibited {
				globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
					guard let self, self.isVisible, !self.isPinnedByInspector,
					      !(self.configuration.allowChildMenuWindows && self.menuTrackingDepth > 0) else { return }
					self.hide(notify: true, reason: .outsideClick)
				}
			}
		}
		let center = NotificationCenter.default
		if configuration.allowChildMenuWindows {
			observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
				self?.menuTrackingDepth += 1
			})
			observers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
				guard let self else { return }
				self.menuTrackingDepth = max(0, self.menuTrackingDepth - 1)
			})
		}
		if configuration.dismissOnAppResignActive {
			observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
				self?.hide(notify: true, reason: .appResignedActive)
			})
		}
		if let parentWindow {
			if configuration.dismissOnParentResignKey {
				observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: parentWindow, queue: .main) { [weak self] _ in
					guard let self else { return }
					if self.configuration.keyWithoutMain {
						if self.isPresentingKeyPanel { return }
						if let panel = self.panel, (panel.isKeyWindow || NSApp?.keyWindow === panel) { return }
					}
					self.hide(notify: true, reason: .parentResignedKey)
				})
			}
			observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parentWindow, queue: .main) { [weak self] _ in
				self?.hide(notify: true, reason: .parentClosed)
			})
		}
	}

	private func removeDismissObservers() {
		if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor); self.localEventMonitor = nil }
		if let globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor); self.globalEventMonitor = nil }
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers.removeAll()
	}

	private func updateKeyStatePin(isKey: Bool, restoreWebFocus: Bool = true) {
		guard configuration.keyWithoutMain, let parent = keyPinnedParentWindow else { return }
		let parentKey = ObjectIdentifier(parent)
		let selfKey = ObjectIdentifier(self)
		let hadKey = !(Self.keyPanelIDsByParent[parentKey]?.isEmpty ?? true)
		var set = Self.keyPanelIDsByParent[parentKey] ?? []
		if isKey { set.insert(selfKey) } else { set.remove(selfKey) }
		Self.keyPanelIDsByParent[parentKey] = set.isEmpty ? nil : set
		let hasKey = !set.isEmpty
		if !isKey && !isVisible { keyPinnedParentWindow = nil }
		if hadKey != hasKey {
			onKeyStatusChanged?(parent, hasKey)
			Self.onOwnedPanelKeyStateChanged?(parent, hasKey)
			NotificationCenter.default.post(
				name: Self.ownedPanelKeyStateDidChangeNotification,
				object: parent,
				userInfo: [
					"hasKeyOwnedPanel": hasKey,
					"restoreWebFocus": restoreWebFocus
				]
			)
		}
	}

	private func acquireAutoHideLock(for parentWindow: NSWindow?) {
		guard configuration.locksFloatingSidebarAutoHide, lockedAutoHideParentWindow !== parentWindow else { return }
		releaseAutoHideLock()
		guard let parentWindow else { return }
		lockedAutoHideParentWindow = parentWindow
		let key = ObjectIdentifier(parentWindow)
		let previousTotal = Self.floatingSidebarAutoHideLockCount(for: parentWindow)
		let next = (Self.autoHideLockCountByParent[key] ?? 0) + 1
		Self.autoHideLockCountByParent[key] = next
		if previousTotal == 0 {
			onFloatingSidebarAutoHideLockChanged?(parentWindow, true)
			Self.onFloatingSidebarAutoHideLockChanged?(parentWindow, true)
			NotificationCenter.default.post(
				name: Self.floatingSidebarAutoHideLockDidChangeNotification,
				object: parentWindow,
				userInfo: ["locked": true]
			)
		}
	}

	private func releaseAutoHideLock() {
		guard let parentWindow = lockedAutoHideParentWindow else { return }
		lockedAutoHideParentWindow = nil
		let key = ObjectIdentifier(parentWindow)
		let previousTotal = Self.floatingSidebarAutoHideLockCount(for: parentWindow)
		let next = max(0, (Self.autoHideLockCountByParent[key] ?? 1) - 1)
		Self.autoHideLockCountByParent[key] = next == 0 ? nil : next
		let nextTotal = Self.floatingSidebarAutoHideLockCount(for: parentWindow)
		if previousTotal > 0 && nextTotal == 0 {
			onFloatingSidebarAutoHideLockChanged?(parentWindow, false)
			Self.onFloatingSidebarAutoHideLockChanged?(parentWindow, false)
			NotificationCenter.default.post(
				name: Self.floatingSidebarAutoHideLockDidChangeNotification,
				object: parentWindow,
				userInfo: ["locked": false]
			)
		}
	}
}
