import AppKit
import SwiftUI

struct ArcTooltipContent: Equatable {
	let title: String
	let subtitle: String?
	let shortcutKeycaps: [String]

	init(title: String, subtitle: String? = nil, shortcutKeycaps: [String] = []) {
		self.title = title
		self.subtitle = subtitle
		self.shortcutKeycaps = shortcutKeycaps
	}

	static func action(
		_ title: String,
		commandID: String? = nil,
		fallbackCommand: BrowserCommand? = nil,
		preferences: BrowserPreferences = .shared
	) -> ArcTooltipContent {
		let keycaps: [String]
		if let commandID, let binding = preferences.effectiveBinding(forCommandID: commandID) {
			keycaps = binding.keycapTokens
		} else if let fallbackCommand {
			let fallbackBinding = ShortcutBinding(
				keyEquivalent: fallbackCommand.keyEquivalent,
				modifiers: fallbackCommand.keyEquivalentModifierMask
			)
			keycaps = fallbackBinding.keycapTokens
		} else {
			keycaps = []
		}
		return ArcTooltipContent(title: title, subtitle: nil, shortcutKeycaps: keycaps)
	}

	static func tabRow(title: String) -> ArcTooltipContent {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		return ArcTooltipContent(
			title: trimmed.isEmpty ? "New Tab" : trimmed,
			subtitle: "Double-click to rename",
			shortcutKeycaps: []
		)
	}
}

enum ArcTooltipLayout {
	static let shadowPadding: CGFloat = 30
	static let cursorOffsetX: CGFloat = 6
	static let cursorOffsetY: CGFloat = 14
	static let maxTwoLineContentWidth: CGFloat = 260
	static let twoLineHorizontalPadding: CGFloat = 12
	static let maxTwoLinePanelWidth: CGFloat = maxTwoLineContentWidth + twoLineHorizontalPadding * 2 + shadowPadding * 2
	static let maxSingleLineContentWidth: CGFloat = 492
	static let maxSingleLinePanelWidth: CGFloat = maxSingleLineContentWidth + shadowPadding * 2
	static let maxProposalHeight: CGFloat = 400

	static func measurementProposal(for content: ArcTooltipContent) -> CGSize {
		let hasSubtitle = content.subtitle.map { !$0.isEmpty } ?? false
		return CGSize(
			width: hasSubtitle ? maxTwoLinePanelWidth : maxSingleLinePanelWidth,
			height: maxProposalHeight
		)
	}

	static func panelOrigin(
		cursorInScreen: NSPoint,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> NSPoint {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)

		var contentX = cursorInScreen.x + cursorOffsetX
		var contentY = cursorInScreen.y - cursorOffsetY - contentHeight

		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)
		if contentX + contentWidth > safeBounds.maxX {
			contentX = cursorInScreen.x - contentWidth - cursorOffsetX
		}
		contentX = min(max(safeBounds.minX, contentX), max(safeBounds.minX, safeBounds.maxX - contentWidth))

		if contentY < safeBounds.minY {
			contentY = cursorInScreen.y + cursorOffsetY
		}
		contentY = min(max(safeBounds.minY, contentY), max(safeBounds.minY, safeBounds.maxY - contentHeight))

		return NSPoint(
			x: (contentX - shadowPadding).rounded(),
			y: (contentY - shadowPadding).rounded()
		)
	}
}

final class ArcPillTooltipPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}
}

final class ArcTooltipController {
	static let shared = ArcTooltipController()
	static let defaultHoverDelay: TimeInterval = 0.45

	private var panel: ArcPillTooltipPanel?
	private var hostingController: NSHostingController<ArcPillTooltipCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0
	private var animationToken: UInt64 = 0
	private var eventMonitor: Any?
	private var appResignObserver: NSObjectProtocol?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?

	private(set) var activeContent: ArcTooltipContent?
	private(set) var activeStyle: BrowserAppearance.ArcTooltipStyle?
	private(set) var pendingContent: ArcTooltipContent?
	private(set) var isVisible = false
	private(set) var isDismissing = false

	var activePanel: ArcPillTooltipPanel? {
		isVisible ? panel : nil
	}

	var contentLayer: CALayer? {
		hostingController?.view.layer
	}

	static func resolveTooltipStyle(
		for anchorView: NSView,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) -> BrowserAppearance.ArcTooltipStyle {
		let window = anchorView.window
		let layout: ArcLayoutContainerView? = {
			if let direct = window?.contentView as? ArcLayoutContainerView {
				return direct
			}
			if let parentLayout = window?.parent?.contentView as? ArcLayoutContainerView {
				return parentLayout
			}
			var cursor: NSView? = anchorView
			while let current = cursor {
				if let container = current as? ArcLayoutContainerView {
					return container
				}
				cursor = current.superview
			}
			return nil
		}()
		let resolvedTheme = explicitTheme ?? layout?.activeTheme ?? .default
		let resolvedAppearance: NSAppearance? = {
			if let explicitAppearance {
				return explicitAppearance
			}
			if resolvedTheme.appearance == nil, let layout {
				return layout.effectiveAppearance
			}
			return window?.effectiveAppearance ?? anchorView.effectiveAppearance
		}()
		return BrowserAppearance.tooltipStyle(for: resolvedTheme, effectiveAppearance: resolvedAppearance)
	}

	func scheduleShow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint? = nil,
		delay: TimeInterval = ArcTooltipController.defaultHoverDelay,
		theme: SpaceTheme? = nil,
		effectiveAppearance: NSAppearance? = nil
	) {
		showWorkItem?.cancel()
		showWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		pendingContent = content
		installDismissMonitors(for: anchorView.window)

		if delay <= 0 {
			presentNow(
				ownerID: ownerID,
				content: content,
				anchorView: anchorView,
				cursorInScreen: cursorInScreen,
				explicitTheme: theme,
				explicitAppearance: effectiveAppearance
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
			let pointerInScreen = cursorInScreen ?? NSEvent.mouseLocation
			let pointerInWindow = window.convertPoint(fromScreen: pointerInScreen)
			let localPoint = anchorView.convert(pointerInWindow, from: nil)
			guard anchorView.bounds.insetBy(dx: -2, dy: -2).contains(localPoint) else {
				self.cancelOrHide(ownerID: ownerID)
				return
			}
			self.presentNow(
				ownerID: ownerID,
				content: content,
				anchorView: anchorView,
				cursorInScreen: pointerInScreen,
				explicitTheme: theme,
				explicitAppearance: effectiveAppearance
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
		let previousParent = attachedParentWindow
		generation &+= 1
		animationToken &+= 1
		let expectedToken = animationToken
		showWorkItem?.cancel()
		showWorkItem = nil
		activeOwnerID = nil
		pendingContent = nil
		activeContent = nil
		activeStyle = nil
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
		let cardTopLeading = CGPoint(
			x: ArcTooltipLayout.shadowPadding,
			y: layer.isGeometryFlipped
				? ArcTooltipLayout.shadowPadding
				: max(0, contentView.bounds.height - ArcTooltipLayout.shadowPadding)
		)
		let endTransform = ArcMotion.anchoredTransform(
			bounds: contentView.bounds,
			currentAnchor: layer.anchorPoint,
			anchorPointInLayer: cardTopLeading,
			scale: 0.97,
			visualOffset: CGSize(width: 0, height: -2),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let currentTransform = layer.presentation()?.transform ?? layer.transform
		let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			self.finishDismissImmediately()
		}
		layer.removeAnimation(forKey: "tooltipTransform")
		layer.removeAnimation(forKey: "tooltipOpacity")
		layer.transform = endTransform
		layer.opacity = 0.0
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: 0.09,
				fromValue: NSValue(caTransform3D: currentTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "tooltipTransform"
		)
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.09,
				fromValue: currentOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "tooltipOpacity"
		)
		CATransaction.commit()
	}

	private func finishDismissImmediately() {
		isDismissing = false
		if let layer = hostingController?.view.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "tooltipTransform")
			layer.removeAnimation(forKey: "tooltipOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
		}
		if let panel {
			if let parent = attachedParentWindow {
				parent.removeChildWindow(panel)
			}
			panel.alphaValue = 1.0
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
	}

	private func presentNow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint?,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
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
		showWorkItem = nil
		pendingContent = nil
		activeOwnerID = ownerID
		activeContent = content

		let style = Self.resolveTooltipStyle(
			for: anchorView,
			explicitTheme: explicitTheme,
			explicitAppearance: explicitAppearance
		)
		activeStyle = style

		let panel = ensurePanel(content: content, style: style)
		panel.appearance = NSAppearance(named: style.isDark ? .darkAqua : .aqua)
		guard let hostingController else { return }
		let panelSize = Self.measurePanelSize(for: content, style: style, using: hostingController)

		let anchorPointInScreen: NSPoint
		if let cursorInScreen {
			anchorPointInScreen = cursorInScreen
		} else {
			let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
			let anchorRectInScreen = parentWindow.convertToScreen(anchorRectInWindow)
			anchorPointInScreen = NSPoint(x: anchorRectInScreen.midX, y: anchorRectInScreen.minY)
		}
		let visibleScreen = parentWindow.screen?.visibleFrame
			?? NSScreen.main?.visibleFrame
			?? NSRect(x: 0, y: 0, width: 1440, height: 900)
		let origin = ArcTooltipLayout.panelOrigin(
			cursorInScreen: anchorPointInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)

		panel.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, parentWindow.level.rawValue + 1))
		panel.setFrame(NSRect(origin: origin, size: panelSize), display: true)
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
			layer.removeAnimation(forKey: "tooltipTransform")
			layer.removeAnimation(forKey: "tooltipOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
		}
		panel.orderFront(nil)
		isVisible = true

		if shouldAnimate, let layer = hostingController.view.layer {
			let cardTopLeading = CGPoint(
				x: ArcTooltipLayout.shadowPadding,
				y: layer.isGeometryFlipped
					? ArcTooltipLayout.shadowPadding
					: max(0, hostingController.view.bounds.height - ArcTooltipLayout.shadowPadding)
			)
			let startTransform = ArcMotion.anchoredTransform(
				bounds: hostingController.view.bounds,
				currentAnchor: layer.anchorPoint,
				anchorPointInLayer: cardTopLeading,
				scale: 0.96,
				visualOffset: CGSize(width: 0, height: -3),
				isGeometryFlipped: layer.isGeometryFlipped
			)
			let startOpacity: Float = wasDismissing
				? (layer.presentation()?.opacity ?? layer.opacity)
				: 0.0
			CATransaction.begin()
			layer.removeAnimation(forKey: "tooltipTransform")
			layer.removeAnimation(forKey: "tooltipOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			layer.add(
				ArcMotion.springAnimation(
					keyPath: "transform",
					spec: ArcMotion.hudPopIn,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				),
				forKey: "tooltipTransform"
			)
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.11,
					fromValue: startOpacity,
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "tooltipOpacity"
			)
			CATransaction.commit()
		}
	}

	private static func measurePanelSize(
		for content: ArcTooltipContent,
		style: BrowserAppearance.ArcTooltipStyle,
		using hostingController: NSHostingController<ArcPillTooltipCardView>
	) -> NSSize {
		hostingController.rootView = ArcPillTooltipCardView(content: content, style: style)
		let proposal = ArcTooltipLayout.measurementProposal(for: content)
		let measured: CGSize
		if #available(macOS 13.0, *) {
			measured = hostingController.sizeThatFits(in: proposal)
		} else {
			hostingController.view.layoutSubtreeIfNeeded()
			measured = hostingController.view.fittingSize
		}
		return NSSize(
			width: max(40, measured.width.rounded(.up)),
			height: max(32, measured.height.rounded(.up))
		)
	}

	private func ensurePanel(
		content: ArcTooltipContent,
		style: BrowserAppearance.ArcTooltipStyle
	) -> ArcPillTooltipPanel {
		if let panel {
			return panel
		}
		let controller = NSHostingController(rootView: ArcPillTooltipCardView(content: content, style: style))
		if #available(macOS 13.0, *) { controller.sizingOptions = [] }
		if #available(macOS 13.3, *) { controller.safeAreaRegions = [] }

		let newPanel = ArcPillTooltipPanel(
			contentRect: NSRect(origin: .zero, size: NSSize(width: 120, height: 48)),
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

private struct AsymmetricRoundedRectShape: Shape {
	let topLeading: CGFloat
	let topTrailing: CGFloat
	let bottomTrailing: CGFloat
	let bottomLeading: CGFloat

	func path(in rect: CGRect) -> Path {
		let maxR = min(rect.width, rect.height) / 2
		let tl = min(maxR, topLeading)
		let tr = min(maxR, topTrailing)
		let br = min(maxR, bottomTrailing)
		let bl = min(maxR, bottomLeading)

		var path = Path()
		path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
		path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
		path.addArc(
			center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
			radius: tr,
			startAngle: .degrees(-90),
			endAngle: .degrees(0),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
		path.addArc(
			center: CGPoint(x: rect.maxX - br, y: rect.maxY - br),
			radius: br,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
		path.addArc(
			center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl),
			radius: bl,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
		path.addArc(
			center: CGPoint(x: rect.minX + tl, y: rect.minY + tl),
			radius: tl,
			startAngle: .degrees(180),
			endAngle: .degrees(270),
			clockwise: false
		)
		path.closeSubpath()
		return path
	}
}

private struct ArcTooltipKeycapView: View {
	let token: String
	let style: BrowserAppearance.ArcTooltipStyle

	var body: some View {
		Text(token)
			.font(.system(size: 11, weight: .semibold))
			.foregroundColor(Color(nsColor: style.keycapText))
			.padding(.horizontal, token.count > 1 ? 5 : 0)
			.frame(minWidth: 20, minHeight: 20)
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(
						LinearGradient(
							colors: [
								Color(nsColor: style.keycapTop),
								Color(nsColor: style.keycapBottom)
							],
							startPoint: .top,
							endPoint: .bottom
						)
					)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.strokeBorder(Color(nsColor: style.keycapBorder), lineWidth: 0.85)
			)
			.shadow(color: Color.black.opacity(style.isDark ? 0.34 : 0.24), radius: 0.5, x: 0, y: 1.0)
	}
}

private struct ArcPillTooltipCardView: View {
	let content: ArcTooltipContent
	let style: BrowserAppearance.ArcTooltipStyle

	private var shape: AsymmetricRoundedRectShape {
		AsymmetricRoundedRectShape(
			topLeading: 4,
			topTrailing: 14,
			bottomTrailing: 14,
			bottomLeading: 14
		)
	}

	var body: some View {
		Group {
			if let subtitle = content.subtitle, !subtitle.isEmpty {
				VStack(alignment: .leading, spacing: 2) {
					Text(content.title)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(Color(nsColor: style.titleText))
						.lineLimit(2)
						.truncationMode(.tail)
						.fixedSize(horizontal: false, vertical: true)
					Text(subtitle)
						.font(.system(size: 11.5, weight: .regular))
						.foregroundColor(Color(nsColor: style.subtitleText))
						.lineLimit(1)
						.truncationMode(.tail)
						.fixedSize(horizontal: false, vertical: true)
				}
				.padding(.horizontal, ArcTooltipLayout.twoLineHorizontalPadding)
				.padding(.vertical, 8)
			} else {
				HStack(spacing: 8) {
					Text(content.title)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(Color(nsColor: style.titleText))
						.lineLimit(1)
						.fixedSize(horizontal: true, vertical: true)

					if !content.shortcutKeycaps.isEmpty {
						HStack(spacing: 3.5) {
							ForEach(Array(content.shortcutKeycaps.enumerated()), id: \.offset) { _, token in
								ArcTooltipKeycapView(token: token, style: style)
							}
						}
						.fixedSize()
					}
				}
				.padding(.leading, 12)
				.padding(.trailing, content.shortcutKeycaps.isEmpty ? 12 : 8)
				.padding(.vertical, 6)
				.fixedSize()
			}
		}
		.background(
			shape
				.fill(Color(nsColor: style.background))
		)
		.overlay(
			shape
				.stroke(Color(nsColor: style.border), lineWidth: 0.5)
		)
		.shadow(color: Color.black.opacity(style.shadowOpacity), radius: 9, x: 0, y: 4)
		.padding(ArcTooltipLayout.shadowPadding)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private final class ArcTooltipAnchorNSView: NSView {
	let ownerID = UUID()
	var onDetach: ((UUID) -> Void)?

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onDetach?(ownerID)
		}
	}
}

private struct ArcTooltipBridge: NSViewRepresentable {
	let content: ArcTooltipContent?
	let isHovered: Bool
	let isEnabled: Bool

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeNSView(context: Context) -> ArcTooltipAnchorNSView {
		let view = ArcTooltipAnchorNSView(frame: .zero)
		view.onDetach = { ownerID in
			ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
		}
		return view
	}

	func updateNSView(_ nsView: ArcTooltipAnchorNSView, context: Context) {
		let shouldShow = isHovered && isEnabled && content != nil
		if shouldShow, let content {
			if !context.coordinator.isActive || context.coordinator.lastContent != content {
				context.coordinator.isActive = true
				context.coordinator.lastContent = content
				ArcTooltipController.shared.scheduleShow(
					ownerID: nsView.ownerID,
					content: content,
					anchorView: nsView
				)
			}
		} else if context.coordinator.isActive {
			context.coordinator.isActive = false
			context.coordinator.lastContent = nil
			ArcTooltipController.shared.cancelOrHide(ownerID: nsView.ownerID)
		}
	}

	static func dismantleNSView(_ nsView: ArcTooltipAnchorNSView, coordinator: Coordinator) {
		coordinator.isActive = false
		coordinator.lastContent = nil
		ArcTooltipController.shared.cancelOrHide(ownerID: nsView.ownerID)
	}

	final class Coordinator {
		var isActive = false
		var lastContent: ArcTooltipContent?
	}
}

extension View {
	func arcPillTooltip(
		_ content: ArcTooltipContent?,
		isHovered: Bool,
		enabled: Bool = true
	) -> some View {
		background(
			ArcTooltipBridge(
				content: content,
				isHovered: isHovered,
				isEnabled: enabled
			)
		)
	}
}
