import AppKit
import Foundation

extension BrowserSessionCoordinator: ExtensionsControllerDelegate, ExtensionPopupPanelControllerDelegate, StandalonePopupWindowDelegate {
	// MARK: - Extensions Setup & Context Sync

	func wireExtensionsRuntime() {
		extensionsController.delegate = self
		extensionPopupController.delegate = self
		extensionsController.viewState.onOpenAddExtension = { [weak self] in
			self?.openAddExtensionPage()
		}
		extensionsController.viewState.onOpenManageExtensions = { [weak self] in
			self?.openManageExtensionsPage()
		}
		layout.sidebar.model.extensionsState = extensionsController.viewState
		layout.sidebar.model.onRegisterExtensionAnchor = { [weak self] extensionID, view in
			self?.registerExtensionAnchorView(view, forExtensionID: extensionID)
		}
	}

	func registerExtensionAnchorView(_ view: NSView?, forExtensionID extensionID: String) {
		guard !extensionID.isEmpty else { return }
		if let view {
			extensionAnchorViewsByID[extensionID] = WeakNSViewBox(view: view)
		} else if extensionAnchorViewsByID[extensionID]?.view == nil || extensionAnchorViewsByID[extensionID]?.view?.window == nil {
			extensionAnchorViewsByID.removeValue(forKey: extensionID)
		}
	}

	func syncExtensionsForActiveContext(forceRefresh: Bool = true) {
		extensionsController.syncActiveContext(forceRefresh: forceRefresh)
	}

	func dismissExtensionPopupIfPresented() {
		if extensionPopupController.isPresented {
			extensionPopupController.dismiss(initiatedBySDK: false)
		}
	}

	// MARK: - Load Unpacked & .crx Installation

	func presentLoadUnpackedExtensionPanel() {
		guard let activeProfile = state.activeProfile else { return }
		openProfileIfNeeded(activeProfile.id)
		guard showWindow, NSApp.activationPolicy() != .prohibited else { return }

		let panel = NSOpenPanel()
		panel.title = "Load Unpacked Extension"
		panel.message = "Select an unpacked Chrome extension folder containing manifest.json."
		panel.prompt = "Select"
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = false

		panel.beginSheetModal(for: window) { [weak self] response in
			guard let self, response == .OK, let selectedURL = panel.url else { return }
			_ = self.extensionsController.installUnpackedExtension(at: selectedURL.path)
		}
	}

	@discardableResult
	func installUnpackedExtension(at directoryPath: String) -> ri_status {
		extensionsController.installUnpackedExtension(at: directoryPath)
	}

	@discardableResult
	func installCrxExtension(at crxPath: String) -> ri_status {
		extensionsController.installCrxExtension(at: crxPath)
	}

	static func localCrxFilePath(from rawURL: String) -> String? {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let url = URL(string: trimmed), url.isFileURL {
			let path = url.path
			return url.pathExtension.lowercased() == "crx" ? path : nil
		}
		if trimmed.hasPrefix("/") && URL(fileURLWithPath: trimmed).pathExtension.lowercased() == "crx" {
			return trimmed
		}
		return nil
	}

	// MARK: - Top Menu Bar & Shortcut Helpers

	func invokeExtensionActionFromMenu(extensionID: String) {
		guard let activeTab = state.activeAttachedHandle, activeTab != 0 else {
			openExtensionDetailsPage(extensionID: extensionID)
			return
		}
		let anchorRect = extensionsControllerAnchorScreenRect(forExtensionID: extensionID, preferredView: nil)
		let status = extensionsController.invokeAction(
			extensionID: extensionID,
			tabHandle: activeTab,
			anchorScreenRect: anchorRect
		)
		if status != RI_OK {
			openExtensionDetailsPage(extensionID: extensionID)
		}
	}

	func handleExtensionShortcutEvent(_ event: NSEvent) -> Bool {
		guard !isAnyOmnibarOpen,
		      !ArcModalPresenter.isPresented(in: window),
		      !tabSwitcherController.isActive else {
			return false
		}
		// Avoid stealing keystrokes while typing inside an editable AppKit sidebar/overlay text field.
		if let text = window.firstResponder as? NSText, text.isEditable {
			return false
		}
		return extensionsController.handleKeyEquivalent(event)
	}

	// MARK: - Standalone Native Floating Popup Windows

	@discardableResult
	func presentStandalonePopupWindow(
		handle: ri_handle,
		profileID: UUID,
		urlString: String,
		title: String
	) -> StandalonePopupWindowController? {
		let controller = StandalonePopupWindowController(
			tabHandle: handle,
			profileID: profileID,
			urlString: urlString,
			title: title,
			showWindow: showWindow
		)
		controller.delegate = self

		let hostPtr = Unmanaged.passUnretained(controller.webHostView).toOpaque()
		let attachStatus = api.pointee.tab_attach?(handle, hostPtr) ?? RI_FAILED
		report(attachStatus, operation: "attach standalone popup tab")
		guard attachStatus == RI_OK else {
			controller.dismissProgrammatically()
			closeUncommittedHandle(handle, operation: "close unattached standalone popup tab")
			return nil
		}
		_ = api.pointee.tab_set_visible?(handle, 1)
		controller.webHostView.fitContent()

		standalonePopupWindows[handle] = controller

		// If this is a DevTools inspector opened while an extension action popup is open,
		// keep the extension popup open while DevTools inspects it.
		if controller.isDevToolsInspector && extensionPopupController.isPresented {
			extensionPopupController.markInspectedByDevTools(inspectorTabHandle: handle)
		}

		controller.present()
		_ = api.pointee.tab_focus?(handle)
		return controller
	}

	func handleStandalonePopupEvent(_ event: ri_event) -> Bool {
		guard event.tab != 0, let controller = standalonePopupWindows[event.tab] else {
			return false
		}
		switch event.type {
		case RI_TITLE_CHANGED:
			if let rawTitle = event.text {
				controller.updateTitle(String(cString: rawTitle))
			}
		case RI_NAVIGATION_COMMITTED, RI_NAVIGATION_FINISHED:
			if event.type == RI_NAVIGATION_COMMITTED {
				let isSameDocument = SDKBridge.navigationData(from: event)?.isSameDocument ?? false
				if !isSameDocument {
					dismissPendingPermissions(forStandalonePopup: controller)
				}
			}
			if let rawURL = event.url {
				let url = String(cString: rawURL)
				if !url.isEmpty {
					controller.updateURL(url)
				}
			}
		case RI_PERMISSION_REQUESTED:
			let origin = event.url.map { String(cString: $0) }
				?? event.text.map { String(cString: $0) }
				?? controller.currentURL
			let prompt = PendingPermissionPrompt(
				requestID: event.request_id,
				tabHandle: event.tab,
				permissionType: event.code,
				origin: origin
			)
			controller.enqueuePermission(prompt)
		case RI_CLOSE_REQUESTED, RI_RENDERER_TERMINATED:
			closeStandalonePopupWindow(tabHandle: event.tab, closeInSDK: true)
		default:
			break
		}
		return true
	}

	private func dismissPendingPermissions(forStandalonePopup controller: StandalonePopupWindowController) {
		let pending = controller.takeAllPendingPermissions()
		guard !pending.isEmpty else { return }
		let decision: ri_permission_decision = sdkBridge.hasPermissionDismissAPI
			? RI_PERMISSION_DISMISS
			: RI_PERMISSION_DENY
		for prompt in pending {
			let status = api.pointee.tab_respond_permission?(prompt.requestID, decision) ?? RI_UNSUPPORTED
			if status != RI_INVALID_HANDLE && status != RI_UNSUPPORTED {
				report(status, operation: "dismiss standalone popup permission")
			}
		}
	}

	func closeStandalonePopupWindow(tabHandle: ri_handle, closeInSDK: Bool) {
		guard let controller = standalonePopupWindows.removeValue(forKey: tabHandle) else { return }
		dismissPendingPermissions(forStandalonePopup: controller)
		if controller.isDevToolsInspector {
			extensionPopupController.inspectorDidClose(inspectorTabHandle: tabHandle)
		}
		controller.dismissProgrammatically()
		if closeInSDK {
			state.tabRuntime.markIntentionalClose(tabHandle)
			_ = api.pointee.tab_set_visible?(tabHandle, 0)
			_ = api.pointee.tab_detach?(tabHandle)
			_ = api.pointee.tab_close?(tabHandle)
		}
	}

	func closeAllStandalonePopupWindows() {
		let handles = Array(standalonePopupWindows.keys)
		for handle in handles {
			closeStandalonePopupWindow(tabHandle: handle, closeInSDK: true)
		}
	}

	func closeStandalonePopupWindows(forProfile profileID: UUID) {
		let matching = standalonePopupWindows.values
			.filter { $0.profileID == profileID }
			.map(\.tabHandle)
		for handle in matching {
			closeStandalonePopupWindow(tabHandle: handle, closeInSDK: true)
		}
	}

	func standalonePopupWindowDidRequestClose(_ controller: StandalonePopupWindowController) {
		closeStandalonePopupWindow(tabHandle: controller.tabHandle, closeInSDK: true)
	}

	func standalonePopupWindow(
		_ controller: StandalonePopupWindowController,
		didRespondToPermission requestID: UInt64,
		decision: ri_permission_decision
	) {
		respondToPermission(requestID: requestID, decision: decision)
	}

	// MARK: - ExtensionsControllerDelegate

	func extensionsControllerActiveTabContext() -> (
		profileID: UUID?,
		profileHandle: ri_handle?,
		windowHandle: ri_handle?,
		tabHandle: ri_handle?,
		tabURL: String?,
		splitTabHandles: [ri_handle]
	) {
		let profileID = state.activeSpace?.profileID ?? state.activeProfile?.id
		let profileHandle = profileID.flatMap { state.profileRuntime.handle(forProfileID: $0) }
		let windowHandle = profileID.flatMap { state.profileRuntime.windowHandle(forProfileID: $0) }
		let activeTab = state.activeAttachedHandle
			?? state.activeItem.flatMap { state.tabRuntime.handle(forItemID: $0.id) }
		let tabURL = state.activeItem?.effectiveURL
		let splitHandles: [ri_handle]
		if let group = state.activeSplitGroup {
			splitHandles = state.splitMembers(for: group.id).compactMap { state.tabRuntime.handle(forItemID: $0.id) }
		} else {
			splitHandles = []
		}
		return (profileID, profileHandle, windowHandle, activeTab, tabURL, splitHandles)
	}

	func extensionsControllerProfileID(forHandle profileHandle: ri_handle) -> UUID? {
		state.profileRuntime.profileID(forHandle: profileHandle)
	}

	func extensionsControllerProfileHandle(forID profileID: UUID) -> ri_handle? {
		state.profileRuntime.handle(forProfileID: profileID)
	}

	func extensionsControllerAnchorScreenRect(forExtensionID extensionID: String, preferredView: NSView?) -> NSRect? {
		if let preferredView, let win = preferredView.window {
			let rectInWindow = preferredView.convert(preferredView.bounds, to: nil)
			return win.convertToScreen(rectInWindow)
		}
		if let anchor = extensionAnchorViewsByID[extensionID]?.view,
		   let win = anchor.window,
		   !anchor.isHiddenOrHasHiddenAncestor {
			let rectInWindow = anchor.convert(anchor.bounds, to: nil)
			return win.convertToScreen(rectInWindow)
		}
		if let siteControlsAnchor = layout.sidebar.model.siteControlsAnchorView,
		   let win = siteControlsAnchor.window {
			let rectInWindow = siteControlsAnchor.convert(siteControlsAnchor.bounds, to: nil)
			return win.convertToScreen(rectInWindow)
		}
		let urlRectInWindow = layout.sidebar.convert(layout.sidebar.bounds, to: nil)
		let screenRect = window.convertToScreen(urlRectInWindow)
		return NSRect(x: screenRect.maxX - 36, y: screenRect.maxY - 82, width: 28, height: 28)
	}

	func extensionsControllerPresentPopup(event: SDKExtensionPopupEvent, anchorScreenRect: NSRect?) {
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: state.activeSpace?.theme ?? .default,
			effectiveAppearance: window.effectiveAppearance
		)
		extensionPopupController.present(
			event: event,
			anchorScreenRect: anchorScreenRect,
			parentWindow: window,
			isDarkAppearance: isDark
		)
	}

	func extensionsControllerResizePopup(event: SDKExtensionPopupEvent) {
		extensionPopupController.resize(event: event, parentWindow: window)
	}

	func extensionsControllerClosePopup(popupHandle: ri_handle, initiatedBySDK: Bool) {
		if extensionPopupController.activePopupHandle == popupHandle {
			extensionPopupController.dismiss(initiatedBySDK: initiatedBySDK)
		}
	}

	func extensionsControllerActivePopupHandle() -> (handle: ri_handle, extensionID: String, tabHandle: ri_handle)? {
		guard extensionPopupController.activePopupHandle != 0,
		      let extID = extensionPopupController.activeExtensionID else {
			return nil
		}
		return (extensionPopupController.activePopupHandle, extID, extensionPopupController.activeTabHandle)
	}

	func extensionsControllerCanPresentPrompt() -> Bool {
		!isStopped && !ArcModalPresenter.isPresented(in: window)
	}

	func extensionsControllerPresentPrompt(_ request: SDKExtensionPromptRequest) {
		dismissExtensionPopupIfPresented()
		prepareForOverlayFocus()
		bringMainWindowToFrontForModal()

		let delayGuard = ExtensionPromptDelayGuard(
			requiresDelay: request.requiresAntiClickjackingDelay,
			delay: extensionPromptAntiClickjackingDelay
		)
		activeExtensionPromptDelayGuard = delayGuard
		activeExtensionUninstallPromptState = nil

		let requestID = request.requestID
		let modalID = ArcModalID.extensionPrompt(requestID)

		switch request.kind {
		case .install, .reenable, .permissions:
			let acceptHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .accept)
			}
			let cancelHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .cancel)
			}
			ArcModalPresenter.present(
				in: window,
				id: modalID,
				accessibilityIdentifier: "extensionInstallModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: acceptHandler,
				canConfirm: { delayGuard.isAcceptEnabled },
				onCancel: cancelHandler
			) { dismissOverlay in
				ExtensionInstallPromptModalView(
					request: request,
					delayGuard: delayGuard,
					onAccept: {
						guard delayGuard.isAcceptEnabled else { return }
						dismissOverlay()
						acceptHandler()
					},
					onCancel: {
						dismissOverlay()
						cancelHandler()
					}
				)
			}

		case .uninstall:
			let uninstallState = ExtensionUninstallPromptState()
			activeExtensionUninstallPromptState = uninstallState
			let cancelHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				if self?.activeExtensionUninstallPromptState === uninstallState {
					self?.activeExtensionUninstallPromptState = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .cancel)
			}
			let acceptHandler: () -> Void = { [weak self] in
				let reportAbuse = request.showCheckbox && uninstallState.isCheckboxChecked
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				if self?.activeExtensionUninstallPromptState === uninstallState {
					self?.activeExtensionUninstallPromptState = nil
				}
				self?.extensionsController.resolvePrompt(
					requestID: requestID,
					decision: reportAbuse ? .acceptWithOption : .accept
				)
			}
			ArcModalPresenter.present(
				in: window,
				id: modalID,
				accessibilityIdentifier: "extensionUninstallModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: acceptHandler,
				onCancel: cancelHandler
			) { dismissOverlay in
				ExtensionUninstallPromptModalView(
					request: request,
					state: uninstallState,
					onAccept: { reportAbuse in
						uninstallState.isCheckboxChecked = reportAbuse
						dismissOverlay()
						acceptHandler()
					},
					onCancel: {
						dismissOverlay()
						cancelHandler()
					}
				)
			}

		case .blocked, .friction:
			let isBlocked = (request.kind == .blocked)
			let acceptHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(
					requestID: requestID,
					decision: isBlocked ? .cancel : .accept
				)
			}
			let cancelHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .cancel)
			}
			ArcModalPresenter.present(
				in: window,
				id: modalID,
				accessibilityIdentifier: isBlocked ? "extensionBlockedModalOverlay" : "extensionFrictionModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: acceptHandler,
				canConfirm: { isBlocked || delayGuard.isAcceptEnabled },
				onCancel: cancelHandler
			) { dismissOverlay in
				ExtensionNoticePromptModalView(
					request: request,
					delayGuard: delayGuard,
					onAccept: {
						guard isBlocked || delayGuard.isAcceptEnabled else { return }
						dismissOverlay()
						acceptHandler()
					},
					onCancel: {
						dismissOverlay()
						cancelHandler()
					}
				)
			}

		case .reloadPage:
			let targetItem = request.tabHandle != 0 ? state.item(forHandle: request.tabHandle) : nil
			let pageHost = SidebarHeaderView.displayHost(for: targetItem?.effectiveURL ?? "")
			let extName = request.extensionName.trimmingCharacters(in: .whitespacesAndNewlines)
			let info = ExtensionReloadPromptInfo(
				extensionID: request.extensionID,
				extensionName: extName.isEmpty ? "Extension" : extName,
				iconPNGData: request.iconPNGData,
				tabHandle: request.tabHandle,
				pageHost: pageHost.isEmpty ? "this page" : pageHost
			)
			let acceptHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .accept)
			}
			let cancelHandler: () -> Void = { [weak self] in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: .cancel)
			}
			ArcModalPresenter.present(
				in: window,
				id: modalID,
				accessibilityIdentifier: "extensionReloadPageModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: acceptHandler,
				onCancel: cancelHandler
			) { dismissOverlay in
				ExtensionReloadPageModalView(
					info: info,
					onReload: {
						dismissOverlay()
						acceptHandler()
					},
					onCancel: {
						dismissOverlay()
						cancelHandler()
					}
				)
			}
		}
	}

	func extensionsControllerDismissPrompt(requestID: UInt64) {
		if ArcModalPresenter.activeModalID(in: window) == .extensionPrompt(requestID) {
			activeExtensionPromptDelayGuard = nil
			activeExtensionUninstallPromptState = nil
			ArcModalPresenter.dismiss(in: window, notify: false)
		}
	}

	func extensionsControllerDidCompleteInstall(extensionID: String, extensionName: String, profileID: UUID) {
		guard profileID == state.activeProfile?.id else { return }
		let label = extensionName.trimmingCharacters(in: .whitespacesAndNewlines)
		if !label.isEmpty {
			layout.showToast("Added \u{201C}\(label)\u{201D}")
		}
	}

	func extensionsControllerDidFailInstall(message: String, profileID: UUID) {
		guard profileID == state.activeProfile?.id else { return }
		let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty {
			layout.showToast(trimmed)
		}
	}

	func extensionsControllerDidUpdateActiveExtensions() {
		mainMenuController?.rebuildDynamicExtensionsSection()
	}

	func extensionsControllerIsWindowVisibleForMenus() -> Bool {
		showWindow && window.isVisible && NSApp.activationPolicy() != .prohibited
	}

	// MARK: - ExtensionPopupPanelControllerDelegate

	func extensionPopupPanelDidDismiss(popupHandle: ri_handle, initiatedBySDK: Bool) {
		extensionsController.viewState.updateActivePopup(extensionID: nil, tabHandle: 0)
		if !initiatedBySDK, let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
	}

	func extensionPopupPanelDidRequestInspect(popupHandle: ri_handle) {
		_ = sdkBridge.inspectExtensionPopup(popupHandle)
	}

	func extensionPopupPanelShouldAllowOutsideDismiss(forClickedWindow clickedWindow: NSWindow?) -> Bool {
		guard let clickedWindow else { return true }
		// Keep extension popup open when clicking inside any standalone DevTools inspector window.
		for controller in standalonePopupWindows.values where controller.isDevToolsInspector {
			if controller.window === clickedWindow {
				return false
			}
		}
		for controller in undockedDevToolsWindows.values {
			if controller.window === clickedWindow {
				return false
			}
		}
		return true
	}

	func extensionPopupPanelActiveStageTabHandle() -> ri_handle {
		state.activeAttachedHandle ?? 0
	}
}

final class WeakNSViewBox {
	weak var view: NSView?
	init(view: NSView) {
		self.view = view
	}
}
