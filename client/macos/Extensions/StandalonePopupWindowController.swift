import AppKit
import Foundation

protocol StandalonePopupWindowDelegate: AnyObject {
	func standalonePopupWindowDidRequestClose(_ controller: StandalonePopupWindowController)
	func standalonePopupWindow(
		_ controller: StandalonePopupWindowController,
		didRespondToPermission requestID: UInt64,
		decision: ri_permission_decision
	)
}

final class StandalonePopupWindow: NSWindow {
	weak var popupController: StandalonePopupWindowController?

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

	override func orderFrontRegardless() {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFrontRegardless()
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.makeKeyAndOrderFront(sender)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		let hasMarkedText = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
		if !hasMarkedText, event.type == .keyDown {
			let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
			if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
				performClose(nil)
				return true
			}
		}
		return super.performKeyEquivalent(with: event)
	}
}

/// Native floating popup window hosting standalone tabs created by
/// `chrome.windows.create({type: 'popup'})`, `window.open(..., 'popup')`,
/// and standalone DevTools inspectors for extension popups/service workers.
final class StandalonePopupWindowController: NSWindowController, NSWindowDelegate {
	static let defaultPopupSize = NSSize(width: 520, height: 640)
	static let defaultDevToolsSize = NSSize(width: 960, height: 680)
	static let minimumWindowSize = NSSize(width: 260, height: 220)

	let tabHandle: EngineTabHandle
	let profileID: UUID
	let isDevToolsInspector: Bool
	let webHostView = StageWebSubviewHost()
	let permissionModel = StagePermissionBannerModel()
	let permissionPopoverController = StagePermissionPopoverController()
	let showWindow: Bool
	weak var delegate: StandalonePopupWindowDelegate?

	private(set) var currentURL: String
	private(set) var currentTitle: String
	private(set) var pendingPermissions: [PendingPermissionPrompt] = []
	private(set) var isClosingProgrammatically = false
	private(set) var didRequestClose = false

	init(
		tabHandle: EngineTabHandle,
		profileID: UUID,
		urlString: String,
		title: String = "",
		showWindow: Bool = true
	) {
		self.tabHandle = tabHandle
		self.profileID = profileID
		self.currentURL = urlString
		self.currentTitle = title
		self.isDevToolsInspector = Self.isDevToolsURL(urlString)
		self.showWindow = showWindow

		let initialSize = self.isDevToolsInspector ? Self.defaultDevToolsSize : Self.defaultPopupSize
		let popupWindow = StandalonePopupWindow(
			contentRect: NSRect(origin: .zero, size: initialSize),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		popupWindow.minSize = Self.minimumWindowSize
		popupWindow.isReleasedWhenClosed = false
		popupWindow.title = Self.resolvedWindowTitle(title: title, urlString: urlString, isDevTools: self.isDevToolsInspector)
		popupWindow.center()
		popupWindow.setAccessibilityIdentifier(
			self.isDevToolsInspector ? "standaloneDevToolsPopupWindow" : "standaloneExtensionPopupWindow"
		)

		webHostView.frame = NSRect(origin: .zero, size: popupWindow.contentLayoutRect.size)
		webHostView.autoresizingMask = [.width, .height]
		popupWindow.contentView = webHostView

		super.init(window: popupWindow)
		popupWindow.delegate = self
		popupWindow.popupController = self
		permissionModel.onRespond = { [weak self] requestID, decision in
			guard let self else { return }
			self.delegate?.standalonePopupWindow(self, didRespondToPermission: requestID, decision: decision)
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var popupWindow: StandalonePopupWindow? {
		window as? StandalonePopupWindow
	}

	static func isDevToolsURL(_ urlString: String) -> Bool {
		urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("devtools://")
	}

	static func resolvedWindowTitle(title: String, urlString: String, isDevTools: Bool) -> String {
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty {
			return trimmedTitle
		}
		if isDevTools {
			return "DevTools"
		}
		let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		if let host = URL(string: trimmedURL)?.host, !host.isEmpty {
			return host
		}
		return trimmedURL.isEmpty ? "RiArc Popup" : trimmedURL
	}

	func updateTitle(_ title: String) {
		currentTitle = title
		window?.title = Self.resolvedWindowTitle(title: title, urlString: currentURL, isDevTools: isDevToolsInspector)
	}

	func updateURL(_ urlString: String) {
		currentURL = urlString
		window?.title = Self.resolvedWindowTitle(title: currentTitle, urlString: urlString, isDevTools: isDevToolsInspector)
	}

	func enqueuePermission(_ prompt: PendingPermissionPrompt) {
		if !pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
			pendingPermissions.append(prompt)
		}
		syncPermissionPopover()
	}

	@discardableResult
	func removePermission(requestID: UInt64) -> Bool {
		let before = pendingPermissions.count
		pendingPermissions.removeAll { $0.requestID == requestID }
		if pendingPermissions.count != before {
			syncPermissionPopover()
			return true
		}
		return false
	}

	func takeAllPendingPermissions() -> [PendingPermissionPrompt] {
		let pending = pendingPermissions
		pendingPermissions.removeAll()
		syncPermissionPopover()
		return pending
	}

	func syncPermissionPopover() {
		let nextPrompt = pendingPermissions.first
		permissionModel.prompt = nextPrompt
		let anchorRect = NSRect(
			x: 16,
			y: max(0, webHostView.bounds.height - 2),
			width: 1,
			height: 1
		)
		permissionPopoverController.sync(
			prompt: nextPrompt,
			model: permissionModel,
			anchorView: webHostView,
			anchorRect: anchorRect,
			appearance: window?.effectiveAppearance
		)
	}

	func present() {
		didRequestClose = false
		isClosingProgrammatically = false
		guard showWindow, let window, NSApp.activationPolicy() != .prohibited else { return }
		window.makeKeyAndOrderFront(nil)
		if !pendingPermissions.isEmpty {
			syncPermissionPopover()
		}
	}

	func dismissProgrammatically() {
		isClosingProgrammatically = true
		delegate = nil
		permissionModel.onRespond = nil
		permissionModel.prompt = nil
		permissionPopoverController.dismiss()
		if let popupWindow {
			popupWindow.popupController = nil
			popupWindow.delegate = nil
			popupWindow.orderOut(nil)
			popupWindow.close()
		}
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		if !isClosingProgrammatically && !didRequestClose {
			didRequestClose = true
			delegate?.standalonePopupWindowDidRequestClose(self)
		}
		return true
	}

	func windowWillClose(_ notification: Notification) {
		if !isClosingProgrammatically && !didRequestClose {
			didRequestClose = true
			delegate?.standalonePopupWindowDidRequestClose(self)
		}
	}
}
