import AppKit
import SwiftUI

enum PermissionPopoverButton: Equatable {
	case notNow
	case allow
}

final class StagePermissionBannerModel: ObservableObject {
	@Published var prompt: PendingPermissionPrompt?
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)
	@Published var focusedButton: PermissionPopoverButton = .notNow

	var isPresented: Bool {
		prompt != nil
	}

	var onRespond: ((UInt64, ri_permission_decision) -> Void)?

	func respondNotNow(for requestID: UInt64) {
		onRespond?(requestID, RI_PERMISSION_DISMISS)
	}

	func respondAllow(for requestID: UInt64) {
		onRespond?(requestID, RI_PERMISSION_ALLOW_PERSISTENT)
	}

	static func symbolName(for permissionType: Int32) -> String {
		switch permissionType {
		case Int32(RI_PERMISSION_GEOLOCATION.rawValue):
			return "location.fill"
		case Int32(RI_PERMISSION_NOTIFICATIONS.rawValue):
			return "bell.fill"
		case Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue):
			return "mic.fill"
		case Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue):
			return "video.fill"
		case Int32(RI_PERMISSION_CLIPBOARD_READ_WRITE.rawValue):
			return "doc.on.clipboard.fill"
		case Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue):
			return "rectangle.inset.filled.and.person.filled"
		case Int32(RI_PERMISSION_AUTOMATIC_DOWNLOADS.rawValue):
			return "arrow.down.circle.fill"
		case Int32(RI_PERMISSION_MIDI_SYSEX.rawValue):
			return "pianokeys"
		case Int32(RI_PERMISSION_WINDOW_MANAGEMENT.rawValue):
			return "macwindow.on.rectangle"
		case Int32(RI_PERMISSION_IDLE_DETECTION.rawValue):
			return "moon.zzz.fill"
		case Int32(RI_PERMISSION_LOCAL_FONTS.rawValue):
			return "textformat"
		case Int32(RI_PERMISSION_KEYBOARD_LOCK.rawValue):
			return "keyboard.fill"
		case Int32(RI_PERMISSION_POINTER_LOCK.rawValue):
			return "cursorarrow.click"
		case Int32(RI_PERMISSION_LOCAL_NETWORK.rawValue), Int32(RI_PERMISSION_LOOPBACK_NETWORK.rawValue):
			return "network"
		case Int32(RI_PERMISSION_SENSORS.rawValue):
			return "gyroscope"
		case Int32(RI_PERMISSION_STORAGE_ACCESS.rawValue):
			return "externaldrive.fill"
		default:
			return "hand.raised.fill"
		}
	}

	static func actionPhrase(for permissionType: Int32) -> String {
		switch permissionType {
		case Int32(RI_PERMISSION_GEOLOCATION.rawValue):
			return "use your location"
		case Int32(RI_PERMISSION_NOTIFICATIONS.rawValue):
			return "send you notifications"
		case Int32(RI_PERMISSION_AUDIO_CAPTURE.rawValue):
			return "use your microphone"
		case Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue):
			return "use your camera"
		case Int32(RI_PERMISSION_CLIPBOARD_READ_WRITE.rawValue):
			return "read and write your clipboard"
		case Int32(RI_PERMISSION_DISPLAY_CAPTURE.rawValue):
			return "share your screen"
		case Int32(RI_PERMISSION_AUTOMATIC_DOWNLOADS.rawValue):
			return "download multiple files"
		case Int32(RI_PERMISSION_MIDI_SYSEX.rawValue):
			return "use your MIDI devices"
		case Int32(RI_PERMISSION_WINDOW_MANAGEMENT.rawValue):
			return "manage windows across displays"
		case Int32(RI_PERMISSION_IDLE_DETECTION.rawValue):
			return "know when you're actively using this device"
		case Int32(RI_PERMISSION_LOCAL_FONTS.rawValue):
			return "use fonts installed on your Mac"
		case Int32(RI_PERMISSION_KEYBOARD_LOCK.rawValue):
			return "capture keyboard shortcuts"
		case Int32(RI_PERMISSION_POINTER_LOCK.rawValue):
			return "lock your pointer"
		case Int32(RI_PERMISSION_LOCAL_NETWORK.rawValue):
			return "find devices on your local network"
		case Int32(RI_PERMISSION_LOOPBACK_NETWORK.rawValue):
			return "connect to apps on this device"
		case Int32(RI_PERMISSION_SENSORS.rawValue):
			return "use motion sensors"
		case Int32(RI_PERMISSION_STORAGE_ACCESS.rawValue):
			return "use cookies and site data"
		default:
			return "use this feature"
		}
	}

	static func displayOrigin(for origin: String) -> String {
		if let host = URL(string: origin)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return origin.isEmpty ? "This site" : origin
	}

	static func promptQuestion(for prompt: PendingPermissionPrompt) -> String {
		let host = displayOrigin(for: prompt.origin)
		let action = actionPhrase(for: prompt.permissionType)
		return "Allow \(host) to \(action)?"
	}
}

final class SiteControlsAnchorNSView: NSView {
	var onDetach: (() -> Void)?

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onDetach?()
		}
	}
}

struct SiteControlsAnchorBridge: NSViewRepresentable {
	let onAnchorChanged: (NSView?) -> Void

	func makeNSView(context: Context) -> SiteControlsAnchorNSView {
		let view = SiteControlsAnchorNSView(frame: .zero)
		view.onDetach = { [onAnchorChanged] in
			onAnchorChanged(nil)
		}
		onAnchorChanged(view)
		return view
	}

	func updateNSView(_ nsView: SiteControlsAnchorNSView, context: Context) {
		nsView.onDetach = { [onAnchorChanged] in
			onAnchorChanged(nil)
		}
		onAnchorChanged(nsView)
	}

	static func dismantleNSView(_ nsView: SiteControlsAnchorNSView, coordinator: ()) {
		nsView.onDetach = nil
	}
}

struct StagePermissionPopoverView: View {
	static let popoverWidth: CGFloat = 286

	@ObservedObject var model: StagePermissionBannerModel
	@Environment(\.colorScheme) private var colorScheme
	@State private var notNowHovered = false
	@State private var allowHovered = false

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var focusRingColor: Color {
		Color(nsColor: .controlAccentColor)
	}

	private var iconForeground: Color {
		isDark ? Color.white.opacity(0.90) : Color.primary.opacity(0.86)
	}

	private var iconCircleFill: Color {
		isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)
	}

	private var primaryText: Color {
		isDark ? Color.white.opacity(0.92) : Color.primary
	}

	private var notNowFill: Color {
		if isDark {
			return Color.white.opacity(notNowHovered ? 0.16 : 0.10)
		}
		return Color.black.opacity(notNowHovered ? 0.10 : 0.06)
	}

	private var notNowBorder: Color {
		isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
	}

	private var allowFill: Color {
		if isDark {
			return Color.white.opacity(allowHovered ? 0.36 : 0.28)
		}
		return Color.black.opacity(allowHovered ? 0.18 : 0.12)
	}

	private var allowBorder: Color {
		isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
	}

	var body: some View {
		if let prompt = model.prompt {
			let question = StagePermissionBannerModel.promptQuestion(for: prompt)
			let symbolName = StagePermissionBannerModel.symbolName(for: prompt.permissionType)

			VStack(alignment: .leading, spacing: 15) {
				HStack(alignment: .center, spacing: 12) {
					Image(systemName: symbolName)
						.font(.system(size: 16.5, weight: .medium))
						.foregroundColor(iconForeground)
						.frame(width: 38, height: 38)
						.background(
							Circle()
								.fill(iconCircleFill)
						)

					Text(question)
						.font(.system(size: 14.5, weight: .regular))
						.foregroundColor(primaryText)
						.lineSpacing(2)
						.multilineTextAlignment(.leading)
						.lineLimit(3)
						.fixedSize(horizontal: false, vertical: true)

					Spacer(minLength: 0)
				}

				HStack(spacing: 10) {
					Button {
						model.focusedButton = .notNow
						model.respondNotNow(for: prompt.requestID)
					} label: {
						Text("Not Now")
							.font(.system(size: 13.5, weight: .semibold))
							.foregroundColor(primaryText)
							.frame(maxWidth: .infinity)
							.frame(height: 34)
							.background(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.fill(notNowFill)
							)
							.overlay(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.strokeBorder(
										model.focusedButton == .notNow
											? focusRingColor.opacity(0.95)
											: notNowBorder,
										lineWidth: model.focusedButton == .notNow ? 2.5 : 0.5
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { notNowHovered = $0 }
					.arcHoverTransition(value: notNowHovered)
					.accessibilityLabel(Text("Not Now"))

					Button {
						model.focusedButton = .allow
						model.respondAllow(for: prompt.requestID)
					} label: {
						Text("Allow")
							.font(.system(size: 13.5, weight: .semibold))
							.foregroundColor(primaryText)
							.frame(maxWidth: .infinity)
							.frame(height: 34)
							.background(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.fill(allowFill)
							)
							.overlay(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.strokeBorder(
										model.focusedButton == .allow
											? focusRingColor.opacity(0.95)
											: allowBorder,
										lineWidth: model.focusedButton == .allow ? 2.5 : 0.5
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { allowHovered = $0 }
					.arcHoverTransition(value: allowHovered)
					.accessibilityLabel(Text("Allow"))
				}
			}
			.padding(.horizontal, 15)
			.padding(.vertical, 14)
			.frame(width: Self.popoverWidth)
		}
	}
}

final class StagePermissionPopoverController: NSObject {
	private var popover: NSPopover?
	private var hostingController: NSHostingController<StagePermissionPopoverView>?
	private weak var model: StagePermissionBannerModel?
	private weak var hostedModel: StagePermissionBannerModel?
	private(set) weak var anchoredView: NSView?
	private(set) var anchoredRect: NSRect = .zero
	private(set) var presentedRequestID: UInt64?
	private(set) var showCount: Int = 0
	private var keyEventMonitor: Any?
	private var layoutObserver: NSObjectProtocol?
	private var headlessShown = false

	var isPopoverShown: Bool {
		headlessShown || popover?.isShown == true
	}

	var popoverWindow: NSWindow? {
		hostingController?.view.window
	}

	var popoverAppearance: NSAppearance? {
		popover?.appearance
	}

	static func preferredEdgeBelow(for anchorView: NSView) -> NSRectEdge {
		anchorView.isFlipped ? .maxY : .minY
	}

	func sync(
		prompt: PendingPermissionPrompt?,
		model: StagePermissionBannerModel,
		anchorView: NSView?,
		anchorRect: NSRect? = nil,
		appearance: NSAppearance? = nil
	) {
		self.model = model
		guard let prompt else {
			dismiss()
			return
		}

		if presentedRequestID != prompt.requestID {
			model.focusedButton = .notNow
			presentedRequestID = prompt.requestID
		}

		let previousAnchor = anchoredView
		let resolvedRect = anchorRect ?? anchorView?.bounds ?? .zero
		let anchorViewChanged = (previousAnchor !== anchorView)
		let anchorRectChanged = (anchoredRect != resolvedRect)
		anchoredView = anchorView
		anchoredRect = resolvedRect

		guard let anchorView,
		      let window = anchorView.window,
		      window.isVisible,
		      !anchorView.isHiddenOrHasHiddenAncestor,
		      anchorView.bounds.width > 0,
		      anchorView.bounds.height > 0 else {
			closePopoverOnly()
			return
		}

		let popover = ensurePopover(model: model)
		if popover.appearance?.name != appearance?.name {
			popover.appearance = appearance
		}
		updatePopoverContentSize(popover)

		let positioningRect = resolvedRect.isEmpty ? anchorView.bounds : resolvedRect
		if isPopoverShown {
			if !anchorViewChanged {
				if NSApp.activationPolicy() != .prohibited,
				   anchorRectChanged || popover.positioningRect != positioningRect {
					popover.positioningRect = positioningRect
				}
				installKeyMonitorIfNeeded()
				installLayoutObserverIfNeeded(for: window)
				return
			}
			let wasAnimated = popover.animates
			popover.animates = false
			popover.close()
			let edge = Self.preferredEdgeBelow(for: anchorView)
			if NSApp.activationPolicy() == .prohibited {
				headlessShown = true
			} else {
				popover.show(relativeTo: positioningRect, of: anchorView, preferredEdge: edge)
			}
			popover.animates = wasAnimated
			showCount += 1
			installKeyMonitorIfNeeded()
			installLayoutObserverIfNeeded(for: window)
			return
		}

		let edge = Self.preferredEdgeBelow(for: anchorView)
		if NSApp.activationPolicy() == .prohibited {
			headlessShown = true
		} else {
			popover.show(relativeTo: positioningRect, of: anchorView, preferredEdge: edge)
		}
		showCount += 1
		installKeyMonitorIfNeeded()
		installLayoutObserverIfNeeded(for: window)
		scheduleDeferredContentSizeUpdate(for: prompt.requestID)
	}

	func dismiss() {
		presentedRequestID = nil
		anchoredView = nil
		anchoredRect = .zero
		closePopoverOnly()
	}

	private func closePopoverOnly() {
		removeKeyMonitor()
		removeLayoutObserver()
		headlessShown = false
		if let popover, popover.isShown {
			popover.close()
		}
	}

	private func ensurePopover(model: StagePermissionBannerModel) -> NSPopover {
		if let popover, let hostingController {
			if self.hostedModel !== model {
				self.hostedModel = model
				hostingController.rootView = StagePermissionPopoverView(model: model)
			}
			return popover
		}
		self.hostedModel = model
		let hosting = NSHostingController(rootView: StagePermissionPopoverView(model: model))
		if #available(macOS 13.0, *) {
			hosting.sizingOptions = .preferredContentSize
		}
		let newPopover = NSPopover()
		newPopover.behavior = .applicationDefined
		newPopover.animates = true
		newPopover.appearance = nil
		newPopover.contentViewController = hosting
		self.hostingController = hosting
		self.popover = newPopover
		return newPopover
	}

	private func updatePopoverContentSize(_ popover: NSPopover) {
		guard let hostingView = hostingController?.view else { return }
		hostingView.layoutSubtreeIfNeeded()
		let fitting = hostingView.fittingSize
		let width = max(StagePermissionPopoverView.popoverWidth, fitting.width.rounded(.up))
		let height = max(112, fitting.height.rounded(.up))
		let size = NSSize(width: width, height: height)
		if popover.contentSize != size {
			popover.contentSize = size
		}
	}

	private func scheduleDeferredContentSizeUpdate(for requestID: UInt64) {
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      self.presentedRequestID == requestID,
			      self.isPopoverShown,
			      let popover = self.popover else {
				return
			}
			self.updatePopoverContentSize(popover)
		}
	}

	func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
		guard isPopoverShown,
		      event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
		      let model,
		      let prompt = model.prompt else {
			return event
		}
		let isPopoverWindow = (popoverWindow != nil && event.window === popoverWindow)
		let isAnchorWindow = (anchoredView?.window != nil && event.window === anchoredView?.window)
		guard isPopoverWindow || isAnchorWindow else {
			return event
		}
		if IMECompositionGuard.hasActiveMarkedText(in: event.window ?? NSApp?.keyWindow) {
			return event
		}
		if isAnchorWindow && !isPopoverWindow {
			if let layout = event.window?.contentView as? ArcLayoutContainerView,
			   layout.overlayController.hasActiveFocusLock
				|| !layout.commandBar.isHidden
				|| !layout.inlineURLBar.isHidden
				|| layout.stage.findModel.isPresented {
				return event
			}
			// When the main browser window holds focus (e.g. Chromium web inputs), only Escape
			// dismisses the non-modal permission prompt; Tab, Arrows, and Return pass through untouched.
			if event.keyCode == 53 {
				model.respondNotNow(for: prompt.requestID)
				return nil
			}
			return event
		}
		switch event.keyCode {
		case 53: // Escape -> Not Now
			model.respondNotNow(for: prompt.requestID)
			return nil
		case 48, 123, 124: // Tab / Left / Right -> toggle focus between Not Now and Allow
			model.focusedButton = (model.focusedButton == .notNow) ? .allow : .notNow
			return nil
		case 36, 76: // Return / Enter -> activate focused button
			if model.focusedButton == .allow {
				model.respondAllow(for: prompt.requestID)
			} else {
				model.respondNotNow(for: prompt.requestID)
			}
			return nil
		default:
			return event
		}
	}

	private func installKeyMonitorIfNeeded() {
		guard keyEventMonitor == nil else { return }
		keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			self?.handleKeyEvent(event) ?? event
		}
	}

	private func removeKeyMonitor() {
		if let keyEventMonitor {
			NSEvent.removeMonitor(keyEventMonitor)
			self.keyEventMonitor = nil
		}
	}

	private func installLayoutObserverIfNeeded(for window: NSWindow) {
		guard let layout = window.contentView as? ArcLayoutContainerView else {
			removeLayoutObserver()
			return
		}
		removeLayoutObserver()
		layoutObserver = NotificationCenter.default.addObserver(
			forName: ArcLayoutContainerView.sidebarPresentationDidChangeNotification,
			object: layout,
			queue: .main
		) { [weak self, weak layout] _ in
			guard let self,
			      let layout,
			      let model = self.model,
			      let prompt = model.prompt else {
				return
			}
			if layout.isHTML5FullScreen {
				self.closePopoverOnly()
				return
			}
			let nextAnchor = layout.resolvePermissionPopoverAnchor()
			let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
				for: layout.activeTheme,
				effectiveAppearance: layout.effectiveAppearance
			)
			self.sync(
				prompt: prompt,
				model: model,
				anchorView: nextAnchor.view,
				anchorRect: nextAnchor.rect,
				appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
			)
		}
	}

	private func removeLayoutObserver() {
		if let layoutObserver {
			NotificationCenter.default.removeObserver(layoutObserver)
			self.layoutObserver = nil
		}
	}

	deinit {
		dismiss()
	}
}
