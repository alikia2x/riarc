import AppKit

final class TrafficLightHostView: NSView {
	private var buttons: [NSButton] = []
	private var frameObservers: [NSObjectProtocol] = []
	private var positioning = false

	func install(_ buttons: [NSButton]) {
		frameObservers.forEach { NotificationCenter.default.removeObserver($0) }
		frameObservers.removeAll()
		self.buttons = buttons
		for button in buttons {
			addSubview(button)
			button.autoresizingMask = []
			button.postsFrameChangedNotifications = true
			// AppKit can reposition standard buttons during titlebar and window layout.
			frameObservers.append(NotificationCenter.default.addObserver(
				forName: NSView.frameDidChangeNotification, object: button, queue: nil
			) { [weak self] _ in self?.positionButtons() })
		}
		positionButtons()
	}

	override func layout() {
		super.layout()
		positionButtons()
	}

	private func positionButtons() {
		guard !positioning else { return }
		positioning = true
		defer { positioning = false }
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(NSPoint(x: CGFloat(index) * 20, y: ((bounds.height - button.frame.height) / 2).rounded()))
		}
	}

	deinit { frameObservers.forEach { NotificationCenter.default.removeObserver($0) } }
}
