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
		sidebar.trafficLightHost.install(in: self)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if let textInputClient = firstResponder as? NSTextInputClient, textInputClient.hasMarkedText() {
			return super.performKeyEquivalent(with: event)
		}
		if event.type == .keyDown,
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
		   commandDelegate?.handleEscapeKey() == true {
			return true
		}
		if let command = BrowserCommand(event: event) {
			commandDelegate?.perform(command)
			return true
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		if commandDelegate?.handleEscapeKey() == true {
			return
		}
		super.cancelOperation(sender)
	}
}
