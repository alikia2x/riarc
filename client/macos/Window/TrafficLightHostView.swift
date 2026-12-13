import AppKit

/// Layout observer inside the sidebar header that tracks the window's native
/// standard traffic-light buttons without moving them or touching AppKit SPI.
/// Leaving AppKit in full control of button frames and tracking areas preserves
/// native macOS spacing, group hover, Option-key zoom toggling, and green-button
/// window-tiling hover menus on a plain `.titled, .fullSizeContentView` window.
final class TrafficLightHostView: NSView {
	private static let buttonTypes: [NSWindow.ButtonType] = [
		.closeButton,
		.miniaturizeButton,
		.zoomButton
	]

	private weak var browserWindow: NSWindow?
	private var observers: [NSObjectProtocol] = []
	private var isTransitioningFullScreen = false
	private(set) var isSidebarPresented = true
	private var lastReportedClusterRect: NSRect = .null
	private var lastReportedContainerHeight: CGFloat = -1

	var onMetricsChanged: ((NSRect) -> Void)?

	var managedButtons: [NSButton] {
		guard let window = browserWindow else { return [] }
		return Self.buttonTypes.compactMap { window.standardWindowButton($0) }
	}

	func install(in window: NSWindow) {
		if browserWindow === window && !observers.isEmpty {
			syncVisibilityAndMetrics()
			return
		}
		removeObservers()
		browserWindow = window
		installObservers(for: window)
		syncVisibilityAndMetrics()
	}

	func setSidebarPresented(_ presented: Bool) {
		guard isSidebarPresented != presented else { return }
		isSidebarPresented = presented
		syncVisibilityAndMetrics()
	}

	func endFullScreenTransition() {
		isTransitioningFullScreen = false
		syncVisibilityAndMetrics()
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			removeObservers()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if let window, window === browserWindow {
			if observers.isEmpty {
				installObservers(for: window)
			}
			syncVisibilityAndMetrics()
		}
	}

	func measuredClusterRect(in targetView: NSView) -> NSRect? {
		guard let window = browserWindow, window === targetView.window else { return nil }
		let buttons = Self.buttonTypes.compactMap { window.standardWindowButton($0) }
		guard !buttons.isEmpty else { return nil }
		var union = NSRect.null
		for button in buttons {
			let rectInWindow = button.convert(button.bounds, to: nil)
			let rectInTarget = targetView.convert(rectInWindow, from: nil)
			union = union.union(rectInTarget)
		}
		guard !union.isNull, union.width > 0, union.height > 0 else { return nil }
		return union
	}

	func syncVisibilityAndMetrics() {
		guard let window = browserWindow, window === self.window else { return }
		let buttons = Self.buttonTypes.compactMap { window.standardWindowButton($0) }
		guard !buttons.isEmpty else { return }

		let inFullScreen = window.styleMask.contains(.fullScreen) || isTransitioningFullScreen
		let shouldHide = !inFullScreen && !isSidebarPresented
		for button in buttons where button.isHidden != shouldHide {
			button.isHidden = shouldHide
		}

		guard !inFullScreen, let container = superview else { return }
		if let clusterRect = measuredClusterRect(in: container) {
			if frame != clusterRect {
				frame = clusterRect
			}
			let containerHeight = container.bounds.height
			if lastReportedClusterRect != clusterRect || lastReportedContainerHeight != containerHeight {
				lastReportedClusterRect = clusterRect
				lastReportedContainerHeight = containerHeight
				onMetricsChanged?(clusterRect)
			}
		}
	}

	private func installObservers(for window: NSWindow) {
		let center = NotificationCenter.default
		var created: [NSObjectProtocol] = []

		if let titlebarView = Self.buttonTypes.compactMap({ window.standardWindowButton($0) }).first?.superview {
			titlebarView.postsFrameChangedNotifications = true
			created.append(
				center.addObserver(
					forName: NSView.frameDidChangeNotification,
					object: titlebarView,
					queue: .main
				) { [weak self] _ in
					self?.syncVisibilityAndMetrics()
				}
			)
			if let titlebarContainer = titlebarView.superview {
				titlebarContainer.postsFrameChangedNotifications = true
				created.append(
					center.addObserver(
						forName: NSView.frameDidChangeNotification,
						object: titlebarContainer,
						queue: .main
					) { [weak self] _ in
						self?.syncVisibilityAndMetrics()
					}
				)
			}
		}

		let metricNames: [Notification.Name] = [
			NSWindow.didResizeNotification,
			NSWindow.didEndLiveResizeNotification,
			NSWindow.didChangeBackingPropertiesNotification,
			NSWindow.didBecomeKeyNotification
		]
		for name in metricNames {
			created.append(
				center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
					self?.syncVisibilityAndMetrics()
				}
			)
		}

		created.append(
			center.addObserver(
				forName: NSWindow.willEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.isTransitioningFullScreen = true
				self.syncVisibilityAndMetrics()
			}
		)

		created.append(
			center.addObserver(
				forName: NSWindow.didEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.endFullScreenTransition()
			}
		)

		created.append(
			center.addObserver(
				forName: NSWindow.willExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.isTransitioningFullScreen = true
				self.syncVisibilityAndMetrics()
			}
		)

		created.append(
			center.addObserver(
				forName: NSWindow.didExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.endFullScreenTransition()
				DispatchQueue.main.async { [weak self] in
					self?.syncVisibilityAndMetrics()
				}
			}
		)

		observers = created
	}

	private func removeObservers() {
		observers.forEach { NotificationCenter.default.removeObserver($0) }
		observers.removeAll()
	}

	deinit {
		removeObservers()
	}
}
