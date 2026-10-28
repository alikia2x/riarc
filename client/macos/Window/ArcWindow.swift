import AppKit

final class ArcWindow: NSWindow {
	weak var commandDelegate: WindowCommandDelegate?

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

	func placeTrafficLights(in sidebar: SidebarContainerView) {
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		sidebar.trafficLightHost.install(kinds.compactMap { standardWindowButton($0) })
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if let command = BrowserCommand(event: event) {
			commandDelegate?.perform(command)
			return true
		}
		return super.performKeyEquivalent(with: event)
	}
}
