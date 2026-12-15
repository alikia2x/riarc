import AppKit

final class ArcWindow: NSWindow {
	weak var commandDelegate: WindowCommandDelegate?
	var preferences: BrowserPreferences = .shared

	init() {
		super.init(
			contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
			styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		title = "RiArc"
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

	override func sendEvent(_ event: NSEvent) {
		if event.type == .flagsChanged {
			if commandDelegate?.handleTabSwitcherEvent(event) == true {
				return
			}
		} else if event.type == .keyDown {
			let hasMarkedText = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
			if !hasMarkedText, commandDelegate?.handleTabSwitcherEvent(event) == true {
				return
			}
			if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
				if event.keyCode == 53, !hasMarkedText, commandDelegate?.handleEscapeKey() == true {
					return
				}
				if (event.keyCode == 36 || event.keyCode == 76),
				   !hasMarkedText,
				   ArcModalPresenter.isPresented(in: self),
				   (firstResponder as? NSText)?.isEditable != true,
				   ArcModalPresenter.confirmActiveModal(in: self) {
					return
				}
			}
		}
		super.sendEvent(event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if let textInputClient = firstResponder as? NSTextInputClient, textInputClient.hasMarkedText() {
			return super.performKeyEquivalent(with: event)
		}
		if event.type == .keyDown, commandDelegate?.handleTabSwitcherEvent(event) == true {
			return true
		}
		if event.type == .keyDown,
		   event.keyCode == 53,
		   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
		   commandDelegate?.handleEscapeKey() == true {
			return true
		}
		if ArcModalPresenter.isPresented(in: self) {
			if event.type == .keyDown,
			   (event.keyCode == 36 || event.keyCode == 76),
			   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
			   (firstResponder as? NSText)?.isEditable != true,
			   ArcModalPresenter.confirmActiveModal(in: self) {
				return true
			}
			if let command = preferences.resolvedCommand(for: event) ?? BrowserCommand(event: event) {
				if (command == .undoWorkspace || command == .redoWorkspace),
				   let text = firstResponder as? NSText, text.isEditable {
					return super.performKeyEquivalent(with: event)
				}
				if command == .quit,
				   ArcModalPresenter.activeModalID(in: self) != .quitConfirmation,
				   commandDelegate?.canPerform(.quit) == true {
					commandDelegate?.perform(.quit)
					return true
				}
				return true
			}
			return super.performKeyEquivalent(with: event)
		}
		if let command = preferences.resolvedCommand(for: event) {
			if (command == .undoWorkspace || command == .redoWorkspace),
			   let text = firstResponder as? NSText, text.isEditable {
				return super.performKeyEquivalent(with: event)
			}
			if commandDelegate?.shouldRouteKeyEquivalentToWebView(command) == true {
				return super.performKeyEquivalent(with: event)
			}
			guard commandDelegate?.canPerform(command) == true else {
				return super.performKeyEquivalent(with: event)
			}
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
