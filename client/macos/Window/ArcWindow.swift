import AppKit

final class ArcWindow: NSWindow {
	weak var commandDelegate: WindowCommandDelegate?
	private var trafficLights: [NSButton] = []

	init() {
		super.init(
			contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
			styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		title = "riarc"
		titlebarAppearsTransparent = true
		titleVisibility = .hidden
		appearance = NSAppearance(named: .darkAqua)
		isOpaque = false
		backgroundColor = .clear
		hasShadow = true
		isReleasedWhenClosed = false
		minSize = NSSize(width: 620, height: 420)
		collectionBehavior = [.fullScreenPrimary]
		setFrameAutosaveName("RiarcBrowserWindow")
		if !setFrameUsingName("RiarcBrowserWindow") { center() }
	}

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	func placeTrafficLights(in header: NSView) {
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		for (index, kind) in kinds.enumerated() {
			guard let button = standardWindowButton(kind) else { continue }
			header.addSubview(button)
			button.frame = NSRect(x: 14 + CGFloat(index) * 20, y: header.bounds.height - 30, width: 14, height: 14)
			button.autoresizingMask = [.minYMargin]
			trafficLights.append(button)
		}
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if let command = BrowserCommand(event: event) {
			commandDelegate?.perform(command)
			return true
		}
		return super.performKeyEquivalent(with: event)
	}
}
