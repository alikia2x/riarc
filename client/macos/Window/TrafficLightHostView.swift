import AppKit

final class TrafficLightHostView: NSView {
	private var buttons: [NSButton] = []
	private weak var browserWindow: NSWindow?

	func install(in window: NSWindow) {
		guard browserWindow !== window || buttons.isEmpty else { return }
		buttons.forEach { $0.removeFromSuperview() }
		buttons.removeAll()
		browserWindow = window
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		for kind in kinds {
			// The titlebar retains layout ownership of its buttons even after reparenting.
			// Use independently created native controls so it cannot reposition this group.
			window.standardWindowButton(kind)?.isHidden = true
			guard let button = NSWindow.standardWindowButton(kind, for: window.styleMask) else { continue }
			button.refusesFirstResponder = true
			button.focusRingType = .none
			button.target = window
			switch kind {
			case .closeButton: button.action = #selector(NSWindow.performClose(_:))
			case .miniaturizeButton: button.action = #selector(NSWindow.performMiniaturize(_:))
			default:
				button.target = self
				button.action = #selector(zoom(_:))
			}
			addSubview(button)
			button.autoresizingMask = []
			buttons.append(button)
		}
		positionButtons()
	}

	@objc private func zoom(_ sender: NSButton) {
		if NSEvent.modifierFlags.contains(.option) {
			browserWindow?.performZoom(sender)
		} else {
			browserWindow?.toggleFullScreen(sender)
		}
	}

	override func layout() {
		super.layout()
		positionButtons()
	}

	private func positionButtons() {
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(NSPoint(x: CGFloat(index) * 20, y: ((bounds.height - button.frame.height) / 2).rounded()))
		}
	}
}
