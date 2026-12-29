import AppKit
import Foundation

final class WeakNSViewBox {
	weak var view: NSView?
	init(view: NSView) {
		self.view = view
	}
}

/// Synchronous popup attribution captured the instant `tab_invoke_extension_action`
/// returns `out_popup`, surviving asynchronous `EngineEventQueue` drain of
/// `RI_EXTENSION_POPUP_OPENED` across windows.
struct ExtensionPopupAttribution: Equatable, Sendable {
	let popupHandle: ri_handle
	let extensionID: String
	let tabHandle: ri_handle
	let invokingWindowID: WindowID
	let anchorScreenRect: NSRect?
}

/// Process-scoped service owning extension popup tracking, synchronous popup
/// window/anchor attribution (`Impl BLOCKER-8`), standalone popup windows,
/// action invocation, keyboard command routing, and extension prompt state.
final class ExtensionService {
	private let engineGateway: EngineGateway
	let preferences: BrowserPreferences
	let extensionsController: ExtensionsController
	let extensionPopupController: ExtensionPopupPanelController

	var standalonePopupWindows: [ri_handle: StandalonePopupWindowController] = [:]
	var anchorViewsByExtensionID: [String: WeakNSViewBox] = [:]
	var activePromptDelayGuard: ExtensionPromptDelayGuard?
	var activeUninstallPromptState: ExtensionUninstallPromptState?
	var promptAntiClickjackingDelay: TimeInterval = ExtensionPromptDelayGuard.defaultDelay

	private var pendingPopupAttributionsByHandle: [ri_handle: ExtensionPopupAttribution] = [:]
	private(set) var activePopupAttribution: ExtensionPopupAttribution?

	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	init(
		engineGateway: EngineGateway,
		preferences: BrowserPreferences = .shared,
		showWindow: Bool = true
	) {
		self.engineGateway = engineGateway
		self.preferences = preferences
		self.extensionsController = ExtensionsController(
			sdkBridge: engineGateway.sdkBridge,
			preferences: preferences
		)
		self.extensionPopupController = ExtensionPopupPanelController(
			sdkBridge: engineGateway.sdkBridge,
			showWindow: showWindow
		)
		wireAttributionHooks()
	}

	private func wireAttributionHooks() {
		extensionsController.onPopupActionInvoked = { [weak self] popupHandle, extensionID, tabHandle, windowID, anchorRect in
			self?.recordPopupAttribution(
				popupHandle: popupHandle.rawValue,
				extensionID: extensionID,
				tabHandle: tabHandle.rawValue,
				windowID: windowID,
				anchorScreenRect: anchorRect
			)
		}
		extensionsController.onConsumePopupAttribution = { [weak self] popupHandle in
			self?.consumePopupAttribution(forPopupHandle: popupHandle.rawValue)
		}
		extensionsController.onPopupClosed = { [weak self] popupHandle in
			self?.clearPopupAttribution(forPopupHandle: popupHandle.rawValue)
		}
	}

	// MARK: - Synchronous Popup Attribution (Impl BLOCKER-8)

	func recordPopupAttribution(
		popupHandle: ri_handle,
		extensionID: String,
		tabHandle: ri_handle,
		windowID: WindowID,
		anchorScreenRect: NSRect?
	) {
		guard popupHandle != 0 else { return }
		pendingPopupAttributionsByHandle[popupHandle] = ExtensionPopupAttribution(
			popupHandle: popupHandle,
			extensionID: extensionID,
			tabHandle: tabHandle,
			invokingWindowID: windowID,
			anchorScreenRect: anchorScreenRect
		)
	}

	func pendingPopupAttribution(forPopupHandle popupHandle: ri_handle) -> ExtensionPopupAttribution? {
		pendingPopupAttributionsByHandle[popupHandle]
	}

	@discardableResult
	func consumePopupAttribution(forPopupHandle popupHandle: ri_handle) -> ExtensionPopupAttribution? {
		guard let attribution = pendingPopupAttributionsByHandle.removeValue(forKey: popupHandle) else {
			return nil
		}
		activePopupAttribution = attribution
		return attribution
	}

	func clearPopupAttribution(forPopupHandle popupHandle: ri_handle) {
		pendingPopupAttributionsByHandle.removeValue(forKey: popupHandle)
		if activePopupAttribution?.popupHandle == popupHandle {
			activePopupAttribution = nil
		}
	}

	// MARK: - Action Invocation & Shortcuts

	@discardableResult
	func invokeAction(
		extensionID: String,
		tabHandle explicitTabHandle: ri_handle? = nil,
		windowID: WindowID? = nil,
		anchorScreenRect: NSRect? = nil
	) -> ri_status {
		extensionsController.invokeAction(
			extensionID: extensionID,
			tabHandle: explicitTabHandle.map(EngineTabHandle.init(rawValue:)),
			windowID: windowID,
			anchorScreenRect: anchorScreenRect
		)
	}

	func handleKeyEquivalent(_ event: NSEvent) -> Bool {
		extensionsController.handleKeyEquivalent(event)
	}

	func handleEvent(_ event: EngineEvent) -> Bool {
		extensionsController.handleEvent(event)
	}

	// MARK: - Anchor Registration & Resolution

	func registerAnchorView(_ view: NSView?, forExtensionID extensionID: String) {
		guard !extensionID.isEmpty else { return }
		if let view {
			anchorViewsByExtensionID[extensionID] = WeakNSViewBox(view: view)
		} else if anchorViewsByExtensionID[extensionID]?.view == nil
			|| anchorViewsByExtensionID[extensionID]?.view?.window == nil {
			anchorViewsByExtensionID.removeValue(forKey: extensionID)
		}
	}

	func resolveAnchorScreenRect(
		forExtensionID extensionID: String,
		preferredView: NSView?,
		siteControlsAnchorView: NSView?,
		sidebarView: NSView,
		window: NSWindow
	) -> NSRect? {
		if let preferredView, let win = preferredView.window {
			return win.convertToScreen(preferredView.convert(preferredView.bounds, to: nil))
		}
		if let anchor = anchorViewsByExtensionID[extensionID]?.view,
		   let win = anchor.window,
		   !anchor.isHiddenOrHasHiddenAncestor {
			return win.convertToScreen(anchor.convert(anchor.bounds, to: nil))
		}
		if let siteControlsAnchorView, let win = siteControlsAnchorView.window {
			return win.convertToScreen(siteControlsAnchorView.convert(siteControlsAnchorView.bounds, to: nil))
		}
		let screenRect = window.convertToScreen(sidebarView.convert(sidebarView.bounds, to: nil))
		return NSRect(x: screenRect.maxX - 36, y: screenRect.maxY - 82, width: 28, height: 28)
	}

	func dismissPopupIfPresented() {
		if extensionPopupController.isPresented {
			let activeHandle = extensionPopupController.activePopupHandle
			extensionPopupController.dismiss(initiatedBySDK: false)
			if activeHandle.isValid {
				clearPopupAttribution(forPopupHandle: activeHandle.rawValue)
			}
		}
	}

	// MARK: - Local .crx Parsing

	static func localCrxFilePath(from rawURL: String) -> String? {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let url = URL(string: trimmed), url.isFileURL {
			return url.pathExtension.lowercased() == "crx" ? url.path : nil
		}
		if trimmed.hasPrefix("/") && URL(fileURLWithPath: trimmed).pathExtension.lowercased() == "crx" {
			return trimmed
		}
		return nil
	}

	// MARK: - Standalone Native Floating Popup Windows

	@discardableResult
	func presentStandalonePopupWindow(
		handle: ri_handle,
		profileID: UUID,
		urlString: String,
		title: String,
		showWindow: Bool,
		delegate: StandalonePopupWindowDelegate?,
		report: (ri_status, String) -> Void,
		closeUncommittedHandle: (ri_handle, String) -> Void
	) -> StandalonePopupWindowController? {
		let controller = StandalonePopupWindowController(
			tabHandle: EngineTabHandle(rawValue: handle),
			profileID: profileID,
			urlString: urlString,
			title: title,
			showWindow: showWindow
		)
		controller.delegate = delegate

		let hostPtr = Unmanaged.passUnretained(controller.webHostView).toOpaque()
		let attachStatus = engineGateway.api.pointee.tab_attach?(handle, hostPtr) ?? RI_FAILED
		report(attachStatus, "attach standalone popup tab")
		guard attachStatus == RI_OK else {
			controller.dismissProgrammatically()
			closeUncommittedHandle(handle, "close unattached standalone popup tab")
			return nil
		}
		_ = engineGateway.api.pointee.tab_set_visible?(handle, 1)
		controller.webHostView.fitContent()

		standalonePopupWindows[handle] = controller

		if controller.isDevToolsInspector && extensionPopupController.isPresented {
			extensionPopupController.markInspectedByDevTools(inspectorTabHandle: EngineTabHandle(rawValue: handle))
		}

		controller.present()
		_ = engineGateway.api.pointee.tab_focus?(handle)
		return controller
	}

	func handleStandalonePopupEvent(
		_ event: EngineEvent,
		markIntentionalClose: (ri_handle) -> Void,
		report: (ri_status, String) -> Void
	) -> Bool {
		guard event.tab != 0, let controller = standalonePopupWindows[event.tab] else {
			return false
		}
		switch event.type {
		case RI_TITLE_CHANGED:
			if let title = event.text {
				controller.updateTitle(title)
			}
		case RI_NAVIGATION_COMMITTED, RI_NAVIGATION_FINISHED:
			if event.type == RI_NAVIGATION_COMMITTED {
				let isSameDocument = event.navigation?.isSameDocument ?? false
				if !isSameDocument {
					dismissPendingPermissions(forStandalonePopup: controller, report: report)
				}
			}
			if let url = event.url, !url.isEmpty {
				controller.updateURL(url)
			}
		case RI_PERMISSION_REQUESTED:
			let origin = event.url ?? event.text ?? controller.currentURL
			controller.enqueuePermission(
				PendingPermissionPrompt(
					requestID: event.requestID,
					tabHandle: event.tab,
					permissionType: event.code,
					origin: origin
				)
			)
		case RI_CLOSE_REQUESTED, RI_RENDERER_TERMINATED:
			closeStandalonePopupWindow(
				tabHandle: event.tab,
				closeInSDK: true,
				markIntentionalClose: markIntentionalClose,
				report: report
			)
		default:
			break
		}
		return true
	}

	func dismissPendingPermissions(
		forStandalonePopup controller: StandalonePopupWindowController,
		report: (ri_status, String) -> Void
	) {
		let pending = controller.takeAllPendingPermissions()
		guard !pending.isEmpty else { return }
		let decision: ri_permission_decision = sdkBridge.hasPermissionDismissAPI
			? RI_PERMISSION_DISMISS
			: RI_PERMISSION_DENY
		for prompt in pending {
			let status = engineGateway.api.pointee.tab_respond_permission?(prompt.requestID, decision) ?? RI_UNSUPPORTED
			if status != RI_INVALID_HANDLE && status != RI_UNSUPPORTED {
				report(status, "dismiss standalone popup permission")
			}
		}
	}

	func closeStandalonePopupWindow(
		tabHandle: ri_handle,
		closeInSDK: Bool,
		markIntentionalClose: (ri_handle) -> Void,
		report: (ri_status, String) -> Void
	) {
		guard let controller = standalonePopupWindows.removeValue(forKey: tabHandle) else { return }
		dismissPendingPermissions(forStandalonePopup: controller, report: report)
		if controller.isDevToolsInspector {
			extensionPopupController.inspectorDidClose(inspectorTabHandle: EngineTabHandle(rawValue: tabHandle))
		}
		controller.dismissProgrammatically()
		if closeInSDK {
			markIntentionalClose(tabHandle)
			_ = engineGateway.api.pointee.tab_set_visible?(tabHandle, 0)
			_ = engineGateway.api.pointee.tab_detach?(tabHandle)
			_ = engineGateway.api.pointee.tab_close?(tabHandle)
		}
	}

	func closeAllStandalonePopupWindows(
		markIntentionalClose: (ri_handle) -> Void,
		report: (ri_status, String) -> Void
	) {
		for handle in Array(standalonePopupWindows.keys) {
			closeStandalonePopupWindow(
				tabHandle: handle,
				closeInSDK: true,
				markIntentionalClose: markIntentionalClose,
				report: report
			)
		}
	}

	func closeStandalonePopupWindows(
		forProfile profileID: UUID,
		markIntentionalClose: (ri_handle) -> Void,
		report: (ri_status, String) -> Void
	) {
		let matching = standalonePopupWindows.values.filter { $0.profileID == profileID }.map(\.tabHandle.rawValue)
		for handle in matching {
			closeStandalonePopupWindow(
				tabHandle: handle,
				closeInSDK: true,
				markIntentionalClose: markIntentionalClose,
				report: report
			)
		}
	}

	func shouldAllowOutsideDismiss(
		forClickedWindow clickedWindow: NSWindow?,
		undockedDevToolsWindows: [ri_handle: DevToolsWindowController]
	) -> Bool {
		guard let clickedWindow else { return true }
		for controller in standalonePopupWindows.values where controller.isDevToolsInspector {
			if controller.window === clickedWindow { return false }
		}
		for controller in undockedDevToolsWindows.values {
			if controller.window === clickedWindow { return false }
		}
		return true
	}

	func shutdown(
		markIntentionalClose: (ri_handle) -> Void = { _ in },
		report: (ri_status, String) -> Void = { _, _ in }
	) {
		activePromptDelayGuard = nil
		activeUninstallPromptState = nil
		dismissPopupIfPresented()
		closeAllStandalonePopupWindows(markIntentionalClose: markIntentionalClose, report: report)
		extensionsController.shutdown()
		anchorViewsByExtensionID.removeAll()
		pendingPopupAttributionsByHandle.removeAll()
		activePopupAttribution = nil
	}
}
