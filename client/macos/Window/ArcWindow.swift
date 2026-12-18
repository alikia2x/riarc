import AppKit

enum WindowEditableTextFocusCoordinator {
	@discardableResult
	static func resignEditableTextFocusIfNeeded(for event: NSEvent, in window: NSWindow) -> Bool {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			break
		default:
			return false
		}
		guard let textView = window.firstResponder as? NSTextView, textView.isEditable else {
			return false
		}
		let owningControl: NSView = (textView.delegate as? NSView) ?? textView
		guard owningControl.window === window else {
			return false
		}
		let controlRectInWindow = owningControl.convert(owningControl.bounds, to: nil)
		if controlRectInWindow.contains(event.locationInWindow) {
			return false
		}

		if let layout = window.contentView as? ArcLayoutContainerView {
			if !layout.commandBar.isHidden, owningControl.isDescendant(of: layout.commandBar) {
				return false
			}
			if !layout.inlineURLBar.isHidden, owningControl.isDescendant(of: layout.inlineURLBar) {
				return false
			}
			if !layout.folderPreviewOverlay.isHidden,
			   owningControl.isDescendant(of: layout.folderPreviewOverlay),
			   layout.folderPreviewOverlay.containsWindowPoint(event.locationInWindow) {
				return false
			}
			if layout.stage.isFindBarDescendant(owningControl),
			   layout.stage.isPointInsideFindBar(event.locationInWindow) {
				return false
			}
		}

		if ArcModalPresenter.isPresented(in: window),
		   let hitView = window.contentView?.hitTest(event.locationInWindow),
		   hasAncestor(of: hitView, matching: { $0 === owningControl || $0 is NSButton }) {
			return false
		}

		return window.makeFirstResponder(nil)
	}

	private static func hasAncestor(of view: NSView, matching predicate: (NSView) -> Bool) -> Bool {
		var cursor: NSView? = view
		while let current = cursor {
			if predicate(current) {
				return true
			}
			cursor = current.superview
		}
		return false
	}
}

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

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}

	override func orderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFront(sender)
	}

	override func orderBack(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderBack(sender)
	}

	override func orderFrontRegardless() {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFrontRegardless()
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.makeKeyAndOrderFront(sender)
	}

	override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.addChildWindow(childWin, ordered: place)
	}

	func placeTrafficLights(in sidebar: SidebarContainerView) {
		sidebar.trafficLightHost.install(in: self)
	}

	override func sendEvent(_ event: NSEvent) {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(for: event, in: self)
		case .flagsChanged:
			if commandDelegate?.handleTabSwitcherEvent(event) == true {
				return
			}
		case .keyDown:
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
		default:
			break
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
			if (command == .undoWorkspace || command == .redoWorkspace || command == .toggleDeveloperMode),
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
		if event.type == .keyDown, commandDelegate?.handleExtensionShortcutEvent(event) == true {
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
