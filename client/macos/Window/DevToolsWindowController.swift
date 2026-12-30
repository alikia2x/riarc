import AppKit

protocol DevToolsWindowDelegate: AnyObject {
	func devToolsWindowDidRequestClose(_ controller: DevToolsWindowController)
	func devToolsWindow(_ controller: DevToolsWindowController, performCommand command: BrowserCommand) -> Bool
}

final class DevToolsWindow: NSWindow {
	weak var devToolsController: DevToolsWindowController?
	var preferences: BrowserPreferences = .shared

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if let textInputClient = firstResponder as? NSTextInputClient, textInputClient.hasMarkedText() {
			return super.performKeyEquivalent(with: event)
		}
		if let command = preferences.resolvedCommand(for: event) ?? BrowserCommand(event: event) {
			switch command {
			case .closeTab:
				performClose(nil)
				return true
			case .toggleDevTools, .toggleConsole, .inspectElement,
			     .reload, .reloadIgnoringCache, .quit:
				if devToolsController?.handleWindowCommand(command) == true {
					return true
				}
			case .find, .findNext, .findPrevious, .print, .back, .forward,
			     .zoomIn, .zoomOut, .resetZoom, .undoWorkspace, .redoWorkspace:
				return super.performKeyEquivalent(with: event)
			default:
				break
			}
		}
		return super.performKeyEquivalent(with: event)
	}
}

final class DevToolsWindowController: NSWindowController, NSWindowDelegate {
	static let defaultContentSize = NSSize(width: 960, height: 680)
	static let minimumWindowSize = NSSize(width: 400, height: 400)
	static let frameAutosaveName = WindowFrameAutosave.devToolsWindowName

	let tabHandle: EngineTabHandle
	let devtoolsHostView = StageWebSubviewHost()
	let showWindow: Bool
	weak var delegate: DevToolsWindowDelegate?
	var onDetachDevToolsView: (() -> Void)?

	private(set) var isClosingProgrammatically = false
	private(set) var didRequestClose = false
	private(set) var lastPresentedKeyWindow = false
	private var isHandlingWindowShouldClose = false

	init(
		tabHandle: EngineTabHandle,
		urlString: String?,
		preferences: BrowserPreferences = .shared,
		showWindow: Bool = true
	) {
		self.tabHandle = tabHandle
		self.showWindow = showWindow
		let devWindow = DevToolsWindow(
			contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		devWindow.preferences = preferences
		devWindow.minSize = Self.minimumWindowSize
		devWindow.isReleasedWhenClosed = false
		devWindow.title = Self.windowTitle(for: urlString)
		if !WindowFrameAutosave.apply(to: devWindow, name: Self.frameAutosaveName) {
			devWindow.center()
		}
		devtoolsHostView.frame = NSRect(origin: .zero, size: devWindow.contentLayoutRect.size)
		devtoolsHostView.autoresizingMask = [.width, .height]
		devWindow.contentView = devtoolsHostView

		super.init(window: devWindow)
		devWindow.delegate = self
		devWindow.devToolsController = self
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var devToolsWindow: DevToolsWindow? {
		window as? DevToolsWindow
	}

	static func windowTitle(for urlString: String?) -> String {
		let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		if trimmed.isEmpty {
			return "DevTools"
		}
		return "DevTools - \(trimmed)"
	}

	func updateTitle(forURL urlString: String?) {
		window?.title = Self.windowTitle(for: urlString)
	}

	func present(activate: Bool, keepBrowserWindowKey: Bool = false) {
		didRequestClose = false
		isClosingProgrammatically = false
		lastPresentedKeyWindow = activate && !keepBrowserWindowKey
		guard showWindow, let window, NSApp.activationPolicy() != .prohibited else { return }
		if keepBrowserWindowKey || !activate {
			window.orderFront(nil)
		} else {
			window.makeKeyAndOrderFront(nil)
		}
	}

	func detachHostedDevToolsViews() {
		onDetachDevToolsView?()
		for subview in devtoolsHostView.subviews {
			subview.isHidden = true
			subview.removeFromSuperview()
		}
	}

	func dismissProgrammatically() {
		isClosingProgrammatically = true
		delegate = nil
		detachHostedDevToolsViews()
		onDetachDevToolsView = nil
		if let devWindow = devToolsWindow {
			devWindow.devToolsController = nil
			devWindow.delegate = nil
			devWindow.orderOut(nil)
			if !isHandlingWindowShouldClose {
				devWindow.close()
			}
		}
	}

	fileprivate func handleWindowCommand(_ command: BrowserCommand) -> Bool {
		delegate?.devToolsWindow(self, performCommand: command) ?? false
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		isHandlingWindowShouldClose = true
		defer { isHandlingWindowShouldClose = false }
		detachHostedDevToolsViews()
		if !isClosingProgrammatically && !didRequestClose {
			didRequestClose = true
			delegate?.devToolsWindowDidRequestClose(self)
		}
		return true
	}

	func windowWillClose(_ notification: Notification) {
		detachHostedDevToolsViews()
		if !isClosingProgrammatically && !didRequestClose {
			didRequestClose = true
			delegate?.devToolsWindowDidRequestClose(self)
		}
	}
}
