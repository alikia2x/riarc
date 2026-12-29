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
		extensionService.registerAnchorView(view, forExtensionID: extensionID)
	}

	func syncExtensionsForActiveContext(forceRefresh: Bool = true) {
		extensionsController.syncActiveContext(forceRefresh: forceRefresh)
	}

	func dismissExtensionPopupIfPresented() {
		extensionService.dismissPopupIfPresented()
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
		ExtensionService.localCrxFilePath(from: rawURL)
	}

	// MARK: - Top Menu Bar & Shortcut Helpers

	func invokeExtensionActionFromMenu(extensionID: String) {
		guard let activeTab = state.activeAttachedHandle, activeTab != 0 else {
			openExtensionDetailsPage(extensionID: extensionID)
			return
		}
		let anchorRect = extensionsControllerAnchorScreenRect(forExtensionID: extensionID, preferredView: nil)
		let status = extensionService.invokeAction(
			extensionID: extensionID,
			tabHandle: activeTab,
			windowID: primaryWindowID,
			anchorScreenRect: anchorRect
		)
		if status != RI_OK {
			openExtensionDetailsPage(extensionID: extensionID)
		}
	}

	func handleExtensionShortcutEvent(_ event: NSEvent) -> Bool {
		guard !isAnyOmnibarOpen,
		      !ArcModalPresenter.isPresented(in: window),
		      !tabSwitcherController.isActive else { return false }
		if let text = window.firstResponder as? NSText, text.isEditable { return false }
		return extensionService.handleKeyEquivalent(event)
	}

	// MARK: - Standalone Native Floating Popup Windows

	@discardableResult
	func presentStandalonePopupWindow(
		handle: ri_handle,
		profileID: UUID,
		urlString: String,
		title: String
	) -> StandalonePopupWindowController? {
		extensionService.presentStandalonePopupWindow(
			handle: handle,
			profileID: profileID,
			urlString: urlString,
			title: title,
			showWindow: showWindow,
			delegate: self,
			report: { report($0, operation: $1) },
			closeUncommittedHandle: { closeUncommittedHandle($0, operation: $1) }
		)
	}

	func handleStandalonePopupEvent(_ event: EngineEvent) -> Bool {
		extensionService.handleStandalonePopupEvent(
			event,
			markIntentionalClose: { state.tabRuntime.markIntentionalClose($0) },
			report: { report($0, operation: $1) }
		)
	}

	func closeStandalonePopupWindow(tabHandle: ri_handle, closeInSDK: Bool) {
		extensionService.closeStandalonePopupWindow(
			tabHandle: tabHandle,
			closeInSDK: closeInSDK,
			markIntentionalClose: { state.tabRuntime.markIntentionalClose($0) },
			report: { report($0, operation: $1) }
		)
	}

	func closeAllStandalonePopupWindows() {
		extensionService.closeAllStandalonePopupWindows(
			markIntentionalClose: { state.tabRuntime.markIntentionalClose($0) },
			report: { report($0, operation: $1) }
		)
	}

	func closeStandalonePopupWindows(forProfile profileID: UUID) {
		extensionService.closeStandalonePopupWindows(
			forProfile: profileID,
			markIntentionalClose: { state.tabRuntime.markIntentionalClose($0) },
			report: { report($0, operation: $1) }
		)
	}

	func standalonePopupWindowDidRequestClose(_ controller: StandalonePopupWindowController) {
		closeStandalonePopupWindow(tabHandle: controller.tabHandle.rawValue, closeInSDK: true)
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
		profileHandle: EngineProfileHandle?,
		windowHandle: EngineWindowHandle?,
		tabHandle: EngineTabHandle?,
		tabURL: String?,
		splitTabHandles: [EngineTabHandle]
	) {
		let profileID = state.activeSpace?.profileID ?? state.activeProfile?.id
		let profileHandle = profileID.flatMap { state.profileRuntime.handle(forProfileID: $0) }
			.map(EngineProfileHandle.init(rawValue:))
		let windowHandle = profileID.flatMap { windowHostHandle(for: $0) }
			.map(EngineWindowHandle.init(rawValue:))
		let activeTab = (state.activeAttachedHandle
			?? state.activeItem.flatMap { state.tabRuntime.handle(forItemID: $0.id) })
			.map(EngineTabHandle.init(rawValue:))
		let tabURL = state.activeItem?.effectiveURL
		let splitHandles: [EngineTabHandle] = state.activeSplitGroup.map { group in
			state.splitMembers(for: group.id)
				.compactMap { state.tabRuntime.handle(forItemID: $0.id) }
				.map(EngineTabHandle.init(rawValue:))
		} ?? []
		return (profileID, profileHandle, windowHandle, activeTab, tabURL, splitHandles)
	}

	func extensionsControllerProfileID(forHandle profileHandle: EngineProfileHandle) -> UUID? {
		state.profileRuntime.profileID(forHandle: profileHandle.rawValue)
	}

	func extensionsControllerProfileHandle(forID profileID: UUID) -> EngineProfileHandle? {
		state.profileRuntime.handle(forProfileID: profileID).map(EngineProfileHandle.init(rawValue:))
	}

	func extensionsControllerAnchorScreenRect(forExtensionID extensionID: String, preferredView: NSView?) -> NSRect? {
		extensionService.resolveAnchorScreenRect(
			forExtensionID: extensionID,
			preferredView: preferredView,
			siteControlsAnchorView: layout.sidebar.model.siteControlsAnchorView,
			sidebarView: layout.sidebar,
			window: window
		)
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

	func extensionsControllerClosePopup(popupHandle: EnginePopupHandle, initiatedBySDK: Bool) {
		if extensionPopupController.activePopupHandle == popupHandle {
			extensionPopupController.dismiss(initiatedBySDK: initiatedBySDK)
		}
	}

	func extensionsControllerActivePopupHandle() -> (handle: EnginePopupHandle, extensionID: String, tabHandle: EngineTabHandle)? {
		guard extensionPopupController.activePopupHandle.isValid,
		      let extID = extensionPopupController.activeExtensionID else { return nil }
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

		let clearGuardAndResolve: (SDKExtensionPromptDecision) -> Void = { [weak self] decision in
			if self?.activeExtensionPromptDelayGuard === delayGuard {
				self?.activeExtensionPromptDelayGuard = nil
			}
			self?.extensionsController.resolvePrompt(requestID: requestID, decision: decision)
		}

		switch request.kind {
		case .install, .reenable, .permissions:
			ArcModalPresenter.present(
				in: window, id: modalID, accessibilityIdentifier: "extensionInstallModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: { clearGuardAndResolve(.accept) },
				canConfirm: { delayGuard.isAcceptEnabled },
				onCancel: { clearGuardAndResolve(.cancel) }
			) { dismissOverlay in
				ExtensionInstallPromptModalView(
					request: request, delayGuard: delayGuard,
					onAccept: {
						guard delayGuard.isAcceptEnabled else { return }
						dismissOverlay()
						clearGuardAndResolve(.accept)
					},
					onCancel: {
						dismissOverlay()
						clearGuardAndResolve(.cancel)
					}
				)
			}

		case .uninstall:
			let uninstallState = ExtensionUninstallPromptState()
			activeExtensionUninstallPromptState = uninstallState
			let resolveUninstall: (SDKExtensionPromptDecision) -> Void = { [weak self] decision in
				if self?.activeExtensionPromptDelayGuard === delayGuard {
					self?.activeExtensionPromptDelayGuard = nil
				}
				if self?.activeExtensionUninstallPromptState === uninstallState {
					self?.activeExtensionUninstallPromptState = nil
				}
				self?.extensionsController.resolvePrompt(requestID: requestID, decision: decision)
			}
			let acceptHandler: () -> Void = {
				let reportAbuse = request.showCheckbox && uninstallState.isCheckboxChecked
				resolveUninstall(reportAbuse ? .acceptWithOption : .accept)
			}
			ArcModalPresenter.present(
				in: window, id: modalID, accessibilityIdentifier: "extensionUninstallModalOverlay",
				focusOverlayImmediately: true, onConfirm: acceptHandler,
				onCancel: { resolveUninstall(.cancel) }
			) { dismissOverlay in
				ExtensionUninstallPromptModalView(
					request: request, state: uninstallState,
					onAccept: { reportAbuse in
						uninstallState.isCheckboxChecked = reportAbuse
						dismissOverlay()
						acceptHandler()
					},
					onCancel: {
						dismissOverlay()
						resolveUninstall(.cancel)
					}
				)
			}

		case .blocked, .friction:
			let isBlocked = (request.kind == .blocked)
			let acceptDecision: SDKExtensionPromptDecision = isBlocked ? .cancel : .accept
			ArcModalPresenter.present(
				in: window, id: modalID,
				accessibilityIdentifier: isBlocked ? "extensionBlockedModalOverlay" : "extensionFrictionModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: { clearGuardAndResolve(acceptDecision) },
				canConfirm: { isBlocked || delayGuard.isAcceptEnabled },
				onCancel: { clearGuardAndResolve(.cancel) }
			) { dismissOverlay in
				ExtensionNoticePromptModalView(
					request: request, delayGuard: delayGuard,
					onAccept: {
						guard isBlocked || delayGuard.isAcceptEnabled else { return }
						dismissOverlay()
						clearGuardAndResolve(acceptDecision)
					},
					onCancel: {
						dismissOverlay()
						clearGuardAndResolve(.cancel)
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
				tabHandle: EngineTabHandle(rawValue: request.tabHandle),
				pageHost: pageHost.isEmpty ? "this page" : pageHost
			)
			ArcModalPresenter.present(
				in: window, id: modalID, accessibilityIdentifier: "extensionReloadPageModalOverlay",
				focusOverlayImmediately: true,
				onConfirm: { clearGuardAndResolve(.accept) },
				onCancel: { clearGuardAndResolve(.cancel) }
			) { dismissOverlay in
				ExtensionReloadPageModalView(
					info: info,
					onReload: {
						dismissOverlay()
						clearGuardAndResolve(.accept)
					},
					onCancel: {
						dismissOverlay()
						clearGuardAndResolve(.cancel)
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
		if !label.isEmpty { layout.showToast("Added \u{201C}\(label)\u{201D}") }
	}

	func extensionsControllerDidFailInstall(message: String, profileID: UUID) {
		guard profileID == state.activeProfile?.id else { return }
		let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty { layout.showToast(trimmed) }
	}

	func extensionsControllerDidUpdateActiveExtensions() {
		mainMenuController?.rebuildDynamicExtensionsSection()
	}

	func extensionsControllerIsWindowVisibleForMenus() -> Bool {
		showWindow && window.isVisible && NSApp.activationPolicy() != .prohibited
	}

	// MARK: - ExtensionPopupPanelControllerDelegate

	func extensionPopupPanelDidDismiss(popupHandle: EnginePopupHandle, initiatedBySDK: Bool) {
		extensionService.clearPopupAttribution(forPopupHandle: popupHandle.rawValue)
		extensionsController.viewState.updateActivePopup(extensionID: nil, tabHandle: .invalid)
		if !initiatedBySDK, let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
	}

	func extensionPopupPanelDidRequestInspect(popupHandle: EnginePopupHandle) {
		_ = sdkBridge.inspectExtensionPopup(popupHandle.rawValue)
	}

	func extensionPopupPanelShouldAllowOutsideDismiss(forClickedWindow clickedWindow: NSWindow?) -> Bool {
		extensionService.shouldAllowOutsideDismiss(
			forClickedWindow: clickedWindow,
			undockedDevToolsWindows: undockedDevToolsWindows
		)
	}

	func extensionPopupPanelActiveStageTabHandle() -> EngineTabHandle {
		EngineTabHandle(rawValue: state.activeAttachedHandle ?? 0)
	}
}
