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
	static let shadowPadding: CGFloat = 14
	static let cursorOffsetX: CGFloat = 6
	static let cursorOffsetY: CGFloat = 6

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
}

final class ArcTooltipController {
	static let shared = ArcTooltipController()
	static let defaultHoverDelay: TimeInterval = 0.45

	private var panel: ArcPillTooltipPanel?
	private var hostingView: NSHostingView<ArcPillTooltipCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0
	private var eventMonitor: Any?
	private var appResignObserver: NSObjectProtocol?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?

	private(set) var activeContent: ArcTooltipContent?
	private(set) var pendingContent: ArcTooltipContent?
	private(set) var isVisible = false

	var activePanel: ArcPillTooltipPanel? {
		isVisible ? panel : nil
	}

	func scheduleShow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint? = nil,
		delay: TimeInterval = ArcTooltipController.defaultHoverDelay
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
				cursorInScreen: cursorInScreen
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
				cursorInScreen: pointerInScreen
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	func cancelOrHide(ownerID: UUID) {
		guard activeOwnerID == ownerID else { return }
		hideImmediately()
	}

	func hideImmediately() {
		generation &+= 1
		showWorkItem?.cancel()
		showWorkItem = nil
		activeOwnerID = nil
		pendingContent = nil
		activeContent = nil
		isVisible = false
		removeDismissMonitors()
		if let panel {
			if let parent = attachedParentWindow {
				parent.removeChildWindow(panel)
			}
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
	}

	private func presentNow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint?
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor else {
			hideImmediately()
			return
		}
		showWorkItem = nil
		pendingContent = nil
		activeOwnerID = ownerID
		activeContent = content

		let panel = ensurePanel(content: content)
		guard let hostingView else { return }
		hostingView.rootView = ArcPillTooltipCardView(content: content)
		let fitting = hostingView.fittingSize
		let panelSize = NSSize(
			width: max(40, fitting.width.rounded(.up)),
			height: max(32, fitting.height.rounded(.up))
		)
		hostingView.frame = NSRect(origin: .zero, size: panelSize)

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

		panel.setFrame(NSRect(origin: origin, size: panelSize), display: false)
		if attachedParentWindow !== parentWindow {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			parentWindow.addChildWindow(panel, ordered: .above)
			attachedParentWindow = parentWindow
		}
		installDismissMonitors(for: parentWindow)
		panel.orderFront(nil)
		isVisible = true
	}

	private func ensurePanel(content: ArcTooltipContent) -> ArcPillTooltipPanel {
		if let panel {
			return panel
		}
		let host = NSHostingView(rootView: ArcPillTooltipCardView(content: content))
		if #available(macOS 13.0, *) { host.sizingOptions = [] }
		if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
		host.wantsLayer = true
		host.layer?.backgroundColor = NSColor.clear.cgColor
		host.layer?.masksToBounds = false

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
		newPanel.contentView = host

		self.panel = newPanel
		self.hostingView = host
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

	var body: some View {
		Text(token)
			.font(.system(size: 11, weight: .semibold))
			.foregroundColor(Color(white: 0.11))
			.padding(.horizontal, token.count > 1 ? 5 : 0)
			.frame(minWidth: 20, minHeight: 20)
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(
						LinearGradient(
							colors: [
								Color(red: 0.90, green: 0.90, blue: 0.92),
								Color(red: 0.80, green: 0.80, blue: 0.83)
							],
							startPoint: .top,
							endPoint: .bottom
						)
					)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.strokeBorder(Color.black.opacity(0.38), lineWidth: 0.85)
			)
			.shadow(color: Color.black.opacity(0.24), radius: 0.5, x: 0, y: 1.0)
	}
}

private struct ArcPillTooltipCardView: View {
	let content: ArcTooltipContent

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
						.foregroundColor(Color(white: 0.10))
						.lineLimit(2)
						.truncationMode(.tail)
					Text(subtitle)
						.font(.system(size: 11.5, weight: .regular))
						.foregroundColor(Color(white: 0.28))
						.lineLimit(1)
				}
				.frame(maxWidth: 260, alignment: .leading)
				.padding(.horizontal, 12)
				.padding(.vertical, 8)
			} else {
				HStack(spacing: 8) {
					Text(content.title)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(Color(white: 0.10))
						.lineLimit(1)

					if !content.shortcutKeycaps.isEmpty {
						HStack(spacing: 3.5) {
							ForEach(Array(content.shortcutKeycaps.enumerated()), id: \.offset) { _, token in
								ArcTooltipKeycapView(token: token)
							}
						}
					}
				}
				.padding(.leading, 12)
				.padding(.trailing, content.shortcutKeycaps.isEmpty ? 12 : 8)
				.padding(.vertical, 6)
			}
		}
		.background(
			shape
				.fill(Color(red: 0.92, green: 0.92, blue: 0.935, opacity: 0.98))
		)
		.overlay(
			shape
				.stroke(Color.black.opacity(0.11), lineWidth: 0.5)
		)
		.shadow(color: Color.black.opacity(0.22), radius: 9, x: 0, y: 4)
		.padding(ArcTooltipLayout.shadowPadding)
		.fixedSize()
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
