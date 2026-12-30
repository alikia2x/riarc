import AppKit

final class ActiveWebColorChooserSession: NSObject {
	let requestID: UInt64
	let tabHandle: ri_handle
	var r: UInt8
	var g: UInt8
	var b: UInt8
	var a: UInt8
	var hasUserSelection: Bool = false
	var presentedPanel: Bool = false
	private var closeObserver: NSObjectProtocol?
	private var onPanelClosed: ((ActiveWebColorChooserSession) -> Void)?

	init(requestID: UInt64, tabHandle: ri_handle, r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
		self.requestID = requestID
		self.tabHandle = tabHandle
		self.r = r
		self.g = g
		self.b = b
		self.a = a
		super.init()
	}

	func attachToSharedColorPanel(onClosed: @escaping (ActiveWebColorChooserSession) -> Void) {
		self.onPanelClosed = onClosed
		self.presentedPanel = true
		let panel = NSColorPanel.shared
		panel.showsAlpha = false
		panel.isContinuous = true
		panel.color = NSColor(
			srgbRed: CGFloat(r) / 255.0,
			green: CGFloat(g) / 255.0,
			blue: CGFloat(b) / 255.0,
			alpha: CGFloat(a) / 255.0
		)
		panel.setTarget(self)
		panel.setAction(#selector(colorPanelChanged(_:)))
		closeObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.willCloseNotification,
			object: panel,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			let callback = self.onPanelClosed
			self.detachFromSharedColorPanel(closePanel: false)
			callback?(self)
		}
		panel.orderFront(nil)
	}

	func detachFromSharedColorPanel(closePanel: Bool) {
		onPanelClosed = nil
		if let closeObserver {
			NotificationCenter.default.removeObserver(closeObserver)
			self.closeObserver = nil
		}
		guard presentedPanel else { return }
		presentedPanel = false
		let panel = NSColorPanel.shared
		panel.setTarget(nil)
		panel.setAction(nil)
		if closePanel && panel.isVisible {
			panel.orderOut(nil)
		}
	}

	@objc private func colorPanelChanged(_ sender: NSColorPanel) {
		let srgb = sender.color.usingColorSpace(.sRGB) ?? sender.color
		r = UInt8(clamping: Int((srgb.redComponent * 255.0).rounded()))
		g = UInt8(clamping: Int((srgb.greenComponent * 255.0).rounded()))
		b = UInt8(clamping: Int((srgb.blueComponent * 255.0).rounded()))
		a = UInt8(clamping: Int((srgb.alphaComponent * 255.0).rounded()))
		hasUserSelection = true
	}

	deinit {
		if let closeObserver {
			NotificationCenter.default.removeObserver(closeObserver)
		}
	}
}

private final class SavePageFormatAccessoryTarget: NSObject {
	private weak var panel: NSSavePanel?
	private weak var popup: NSPopUpButton?

	init(panel: NSSavePanel, popup: NSPopUpButton) {
		self.panel = panel
		self.popup = popup
	}

	@objc func formatChanged(_ sender: NSPopUpButton) {
		guard let panel else { return }
		let desiredExt = (sender.indexOfSelectedItem == 2) ? "mhtml" : "html"
		panel.nameFieldStringValue = BrowserSessionCoordinator.normalizedSavePageFilename(
			panel.nameFieldStringValue,
			targetExtension: desiredExt
		)
	}
}

extension BrowserSessionCoordinator {
	// MARK: - Active Downloads & Modal Queue Forwarding

	var activeDownloadCount: Int {
		downloadsHistoryService.activeDownloadCount
	}

	var activeAuthModalRequestID: UInt64? {
		webPlatformModalController.activeAuthModalRequestID
	}

	var activeJsDialogModalRequestID: UInt64? {
		webPlatformModalController.activeJsDialogModalRequestID
	}

	var activeColorChooserRequestID: UInt64? {
		activeColorChooserSession?.requestID
	}

	func modalHostWindow(forTabHandle tabHandle: ri_handle) -> NSWindow {
		if tabHandle != 0 {
			if let littleArcWindow = littleArcStore.windowsByHandle[tabHandle]?.window {
				return littleArcWindow
			}
			if let popupWindow = standalonePopupWindows[tabHandle]?.window {
				return popupWindow
			}
		}
		return window
	}

	func isOwnedModalHostWindow(_ candidate: NSWindow) -> Bool {
		if candidate === window {
			return true
		}
		if littleArcStore.windowsByHandle.values.contains(where: { $0.window === candidate }) {
			return true
		}
		if standalonePopupWindows.values.contains(where: { $0.window === candidate }) {
			return true
		}
		return false
	}

	func isLiveWebPlatformTabHandle(_ handle: ri_handle) -> Bool {
		guard handle != 0 else { return false }
		if state.tabRuntime.itemID(forHandle: handle) != nil { return true }
		if state.activePeekTabHandle == handle { return true }
		if isLittleArcTabHandle(handle) { return true }
		if standalonePopupWindows[handle] != nil { return true }
		return false
	}

	private func resolvedNextQueuedModalWindow() -> NSWindow {
		if let next = webPlatformModalController.modalQueue.first {
			switch next {
			case .auth(let id):
				if let handle = webPlatformModalController.pendingAuthRequests[id]?.tabHandle {
					return modalHostWindow(forTabHandle: handle)
				}
			case .jsDialog(let id):
				if let handle = webPlatformModalController.pendingJsDialogs[id]?.tabHandle {
					return modalHostWindow(forTabHandle: handle)
				}
			}
		}
		return window
	}

	func presentNextWebPlatformModalIfNeeded() {
		webPlatformModalController.presentNextModalIfNeeded(in: resolvedNextQueuedModalWindow())
	}

	// MARK: - HTTP Auth

	func handleAuthRequested(_ event: EngineEvent) {
		let targetWindow = modalHostWindow(forTabHandle: event.tab)
		webPlatformModalController.handleAuthRequested(event, in: targetWindow)
	}

	func handleAuthCancelled(_ event: EngineEvent) {
		let handle = webPlatformModalController.pendingAuthRequests[event.requestID]?.tabHandle ?? event.tab
		let targetWindow = modalHostWindow(forTabHandle: handle)
		webPlatformModalController.handleAuthCancelled(event, in: targetWindow)
		presentNextWebPlatformModalIfNeeded()
	}

	@discardableResult
	func respondToAuthRequest(
		_ requestID: UInt64,
		accept: Bool,
		username: String? = nil,
		password: String? = nil
	) -> ri_status {
		let handle = webPlatformModalController.pendingAuthRequests[requestID]?.tabHandle ?? 0
		let targetWindow = modalHostWindow(forTabHandle: handle)
		let status = webPlatformModalController.respondToAuthRequest(
			requestID,
			accept: accept,
			username: username,
			password: password,
			in: targetWindow,
			advanceQueue: false
		)
		presentNextWebPlatformModalIfNeeded()
		return status
	}

	// MARK: - JavaScript Dialogs & beforeunload

	func handleJsDialogRequested(_ event: EngineEvent) {
		let targetWindow = modalHostWindow(forTabHandle: event.tab)
		webPlatformModalController.handleJsDialogRequested(event, in: targetWindow)
	}

	func handleJsDialogCancelled(_ event: EngineEvent) {
		let handle = webPlatformModalController.pendingJsDialogs[event.requestID]?.tabHandle ?? event.tab
		let targetWindow = modalHostWindow(forTabHandle: handle)
		webPlatformModalController.handleJsDialogCancelled(
			event,
			in: targetWindow,
			hasLiveTab: { isLiveWebPlatformTabHandle($0) }
		)
		presentNextWebPlatformModalIfNeeded()
	}

	@discardableResult
	func respondToJsDialog(
		_ requestID: UInt64,
		accept: Bool,
		promptText: String? = nil
	) -> ri_status {
		let handle = webPlatformModalController.pendingJsDialogs[requestID]?.tabHandle ?? 0
		let targetWindow = modalHostWindow(forTabHandle: handle)
		let status = webPlatformModalController.respondToJsDialog(
			requestID,
			accept: accept,
			promptText: promptText,
			in: targetWindow,
			advanceQueue: false
		)
		presentNextWebPlatformModalIfNeeded()
		return status
	}

	func dispatchBeforeUnloadForCloseIfNeeded(itemID: UUID) -> Bool {
		webPlatformModalController.dispatchBeforeUnloadForCloseIfNeeded(
			itemID: itemID,
			handle: state.tabRuntime.handle(forItemID: itemID)
		)
	}

	func dispatchBeforeUnloadForQuitIfNeeded() -> Bool {
		var handles = state.tabRuntime.allRuntimes.map(\.handle)
		if let peekHandle = state.activePeekTabHandle, peekHandle != 0 {
			handles.append(peekHandle)
		}
		handles.append(contentsOf: littleArcStore.windowsByHandle.keys)
		handles.append(contentsOf: standalonePopupWindows.keys)
		return webPlatformModalController.dispatchBeforeUnloadForQuitIfNeeded(
			liveHandles: handles,
			hasLiveTab: { isLiveWebPlatformTabHandle($0) }
		)
	}

	func handleBeforeUnloadCompleted(_ event: EngineEvent) {
		let outcome = webPlatformModalController.handleBeforeUnloadCompleted(
			event,
			hasLiveTab: { isLiveWebPlatformTabHandle($0) }
		)
		if let closeItemID = outcome.closeItemID {
			closeItem(closeItemID)
		}
		if outcome.shouldRequestQuit {
			_ = api.pointee.request_quit?()
		}
	}

	// MARK: - HTML5 Color Chooser

	@discardableResult
	func respondToColorChooser(
		requestID: UInt64,
		accept: Bool,
		r: UInt8 = 0,
		g: UInt8 = 0,
		b: UInt8 = 0,
		a: UInt8 = 255
	) -> ri_status {
		if let active = activeColorChooserSession, active.requestID == requestID {
			activeColorChooserSession = nil
			active.detachFromSharedColorPanel(closePanel: true)
		}
		guard sdkBridge.hasAPIField(\.tab_respond_color_chooser),
		      let respond = api.pointee.tab_respond_color_chooser else {
			return RI_UNSUPPORTED
		}
		return respond(requestID, accept ? 1 : 0, r, g, b, a)
	}

	func handleColorChooserRequested(_ event: EngineEvent) {
		guard event.requestID != 0 else { return }
		if let previous = activeColorChooserSession {
			_ = respondToColorChooser(requestID: previous.requestID, accept: false)
		}
		guard sdkBridge.hasAPIField(\.tab_respond_color_chooser),
		      api.pointee.tab_respond_color_chooser != nil else {
			return
		}
		let initial = event.colorChooser
		let session = ActiveWebColorChooserSession(
			requestID: event.requestID,
			tabHandle: event.tab,
			r: initial?.r ?? 0,
			g: initial?.g ?? 0,
			b: initial?.b ?? 0,
			a: initial?.a ?? 255
		)
		activeColorChooserSession = session
		if showWindow && NSApp?.activationPolicy() != .prohibited {
			session.attachToSharedColorPanel { [weak self] closedSession in
				guard let self else { return }
				guard self.activeColorChooserSession === closedSession else { return }
				_ = self.respondToColorChooser(
					requestID: closedSession.requestID,
					accept: closedSession.hasUserSelection,
					r: closedSession.r,
					g: closedSession.g,
					b: closedSession.b,
					a: closedSession.a
				)
			}
		}
	}

	func handleColorChooserCancelled(_ event: EngineEvent) {
		guard let active = activeColorChooserSession,
		      (event.requestID == 0 || active.requestID == event.requestID) else {
			return
		}
		activeColorChooserSession = nil
		active.detachFromSharedColorPanel(closePanel: true)
	}

	private func cancelColorChooser(forTabHandle handle: ri_handle) {
		guard let active = activeColorChooserSession, active.tabHandle == handle else { return }
		_ = respondToColorChooser(requestID: active.requestID, accept: false)
	}

	private func cancelAllColorChooserState() {
		guard let active = activeColorChooserSession else { return }
		_ = respondToColorChooser(requestID: active.requestID, accept: false)
	}

	// MARK: - Password & Autofill Prompts

	func handlePasswordPromptRequested(_ event: EngineEvent) {
		guard let prompt = event.passwordPrompt else {
			_ = sdkBridge.respondPasswordPrompt(
				requestID: event.requestID, decision: RI_PASSWORD_PROMPT_DISMISS, editedUsername: nil
			)
			return
		}
		let wrapped = StageCredentialPrompt.password(prompt)
		if let itemID = state.tabRuntime.itemID(forHandle: event.tab) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				if !runtime.pendingCredentialPrompts.contains(where: { $0.id == wrapped.id }) {
					runtime.pendingCredentialPrompts.append(wrapped)
				}
			}
			syncStageOverlays()
			refresh()
			return
		}
		if event.tab != 0 && isLiveWebPlatformTabHandle(event.tab) {
			var list = auxiliaryCredentialPromptsByTabHandle[event.tab] ?? []
			if !list.contains(where: { $0.id == wrapped.id }) {
				list.append(wrapped)
				auxiliaryCredentialPromptsByTabHandle[event.tab] = list
			}
			syncCredentialPopover()
			return
		}
		_ = sdkBridge.respondPasswordPrompt(
			requestID: event.requestID, decision: RI_PASSWORD_PROMPT_DISMISS, editedUsername: nil
		)
	}

	func handlePasswordPromptCancelled(_ event: EngineEvent) {
		removeCredentialPrompt(id: "password:\(event.requestID)", tabHandle: event.tab)
	}

	func handleAutofillPromptRequested(_ event: EngineEvent) {
		guard let prompt = event.autofillPrompt else {
			_ = sdkBridge.respondAutofillPrompt(
				requestID: event.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS
			)
			return
		}
		let wrapped = StageCredentialPrompt.autofill(prompt)
		if let itemID = state.tabRuntime.itemID(forHandle: event.tab) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				if !runtime.pendingCredentialPrompts.contains(where: { $0.id == wrapped.id }) {
					runtime.pendingCredentialPrompts.append(wrapped)
				}
			}
			syncStageOverlays()
			refresh()
			return
		}
		if event.tab != 0 && isLiveWebPlatformTabHandle(event.tab) {
			var list = auxiliaryCredentialPromptsByTabHandle[event.tab] ?? []
			if !list.contains(where: { $0.id == wrapped.id }) {
				list.append(wrapped)
				auxiliaryCredentialPromptsByTabHandle[event.tab] = list
			}
			syncCredentialPopover()
			return
		}
		_ = sdkBridge.respondAutofillPrompt(
			requestID: event.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS
		)
	}

	func handleAutofillPromptCancelled(_ event: EngineEvent) {
		removeCredentialPrompt(id: "autofill:\(event.requestID)", tabHandle: event.tab)
	}

	private func removeCredentialPrompt(id: String, tabHandle: ri_handle) {
		var changedWorkspace = false
		var changedAuxiliary = false
		if let itemID = state.tabRuntime.itemID(forHandle: tabHandle) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				let before = runtime.pendingCredentialPrompts.count
				runtime.pendingCredentialPrompts.removeAll { $0.id == id }
				changedWorkspace = runtime.pendingCredentialPrompts.count != before
			}
		} else if tabHandle != 0, var list = auxiliaryCredentialPromptsByTabHandle[tabHandle] {
			let before = list.count
			list.removeAll { $0.id == id }
			if list.count != before {
				changedAuxiliary = true
				if list.isEmpty {
					auxiliaryCredentialPromptsByTabHandle.removeValue(forKey: tabHandle)
				} else {
					auxiliaryCredentialPromptsByTabHandle[tabHandle] = list
				}
			}
		} else {
			for runtime in state.tabRuntime.allRuntimes where runtime.pendingCredentialPrompts.contains(where: { $0.id == id }) {
				state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { rt in
					rt.pendingCredentialPrompts.removeAll { $0.id == id }
				}
				changedWorkspace = true
				break
			}
			if !changedWorkspace {
				for (handle, var list) in auxiliaryCredentialPromptsByTabHandle where list.contains(where: { $0.id == id }) {
					list.removeAll { $0.id == id }
					if list.isEmpty {
						auxiliaryCredentialPromptsByTabHandle.removeValue(forKey: handle)
					} else {
						auxiliaryCredentialPromptsByTabHandle[handle] = list
					}
					changedAuxiliary = true
					break
				}
			}
		}
		if changedWorkspace {
			syncStageOverlays()
			refresh()
		} else if changedAuxiliary {
			syncCredentialPopover()
		}
	}

	@discardableResult
	func respondToPasswordPrompt(
		requestID: UInt64,
		decision: ri_password_prompt_decision,
		editedUsername: String? = nil
	) -> ri_status {
		removeCredentialPrompt(id: "password:\(requestID)", tabHandle: 0)
		return sdkBridge.respondPasswordPrompt(
			requestID: requestID, decision: decision, editedUsername: editedUsername
		)
	}

	@discardableResult
	func respondToAutofillPrompt(
		requestID: UInt64,
		decision: ri_autofill_prompt_decision
	) -> ri_status {
		removeCredentialPrompt(id: "autofill:\(requestID)", tabHandle: 0)
		return sdkBridge.respondAutofillPrompt(requestID: requestID, decision: decision)
	}

	func syncCredentialPopover(requestingItemID: UUID? = nil) {
		if let peek = state.activePeek {
			if layout.stage.permissionModel.isPresented {
				credentialPopoverController.dismiss()
				credentialPopoverModel.setPrompt(nil)
				return
			}
			if let peekPrompt = auxiliaryCredentialPromptsByTabHandle[peek.handle]?.first {
				let anchor = layout.resolvePermissionPopoverAnchor(requestingItemID: nil)
				let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
					for: layout.activeTheme, effectiveAppearance: layout.effectiveAppearance
				)
				credentialPopoverController.sync(
					prompt: peekPrompt,
					model: credentialPopoverModel,
					anchorView: anchor.view,
					anchorRect: anchor.rect,
					appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
				)
				return
			}
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			return
		}

		if let (auxPrompt, auxAnchorView, auxAppearance) = resolveAuxiliaryWindowCredentialPrompt() {
			let bounds = auxAnchorView.bounds
			let rect = NSRect(
				x: max(12, bounds.maxX - 36),
				y: max(12, bounds.maxY - 12),
				width: 24,
				height: 12
			)
			credentialPopoverController.sync(
				prompt: auxPrompt,
				model: credentialPopoverModel,
				anchorView: auxAnchorView,
				anchorRect: rect,
				appearance: auxAppearance
			)
			return
		}

		if layout.stage.permissionModel.isPresented {
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			return
		}

		var resolvedPrompt: StageCredentialPrompt?
		var resolvedItemID: UUID?
		if let activeID = state.activeItem?.id,
		   let runtime = state.tabRuntime.runtime(forItemID: activeID),
		   let first = runtime.pendingCredentialPrompts.first {
			resolvedPrompt = first
			resolvedItemID = activeID
		} else if state.activeSplitGroup != nil {
			for member in state.activeSplitMembers {
				if let runtime = state.tabRuntime.runtime(forItemID: member.id),
				   let first = runtime.pendingCredentialPrompts.first {
					resolvedPrompt = first
					resolvedItemID = member.id
					break
				}
			}
		}
		guard let resolvedPrompt else {
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			return
		}
		let anchor = layout.resolvePermissionPopoverAnchor(requestingItemID: requestingItemID ?? resolvedItemID)
		let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
			for: layout.activeTheme, effectiveAppearance: layout.effectiveAppearance
		)
		credentialPopoverController.sync(
			prompt: resolvedPrompt,
			model: credentialPopoverModel,
			anchorView: anchor.view,
			anchorRect: anchor.rect,
			appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
		)
	}

	private func resolveAuxiliaryWindowCredentialPrompt() -> (StageCredentialPrompt, NSView, NSAppearance?)? {
		// Prefer a key Little Arc or Standalone Popup window with a pending credential prompt.
		let orderedLittleArc = littleArcStore.windowsByHandle.sorted { lhs, rhs in
			let lhsKey = lhs.value.window?.isKeyWindow == true
			let rhsKey = rhs.value.window?.isKeyWindow == true
			if lhsKey != rhsKey { return lhsKey }
			return lhs.key < rhs.key
		}
		for (handle, controller) in orderedLittleArc {
			if let prompt = auxiliaryCredentialPromptsByTabHandle[handle]?.first,
			   let anchorView = controller.window?.contentView {
				return (prompt, anchorView, controller.window?.effectiveAppearance)
			}
		}
		let orderedPopups = standalonePopupWindows.sorted { lhs, rhs in
			let lhsKey = lhs.value.window?.isKeyWindow == true
			let rhsKey = rhs.value.window?.isKeyWindow == true
			if lhsKey != rhsKey { return lhsKey }
			return lhs.key < rhs.key
		}
		for (handle, controller) in orderedPopups {
			if let prompt = auxiliaryCredentialPromptsByTabHandle[handle]?.first,
			   let anchorView = controller.window?.contentView {
				return (prompt, anchorView, controller.window?.effectiveAppearance)
			}
		}
		return nil
	}

	// MARK: - Picture-in-Picture

	func handlePictureInPictureStateChanged(_ event: EngineEvent) {
		guard siteControlsService.handlePictureInPictureStateChanged(event) else { return }
		refresh()
	}

	@discardableResult
	func exitPictureInPicture(forItemID itemID: UUID) -> ri_status {
		siteControlsService.exitPictureInPicture(forItemID: itemID)
	}

	// MARK: - Save Page As

	static func normalizedSavePageFilename(_ filename: String, targetExtension: String) -> String {
		let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
		let base = trimmed.isEmpty ? "page" : trimmed
		let lower = base.lowercased()
		let stem: String
		if lower.hasSuffix(".mhtml") {
			stem = String(base.dropLast(6))
		} else if lower.hasSuffix(".html") {
			stem = String(base.dropLast(5))
		} else if lower.hasSuffix(".htm") {
			stem = String(base.dropLast(4))
		} else {
			stem = base
		}
		let cleanStem = stem.isEmpty ? "page" : stem
		return "\(cleanStem).\(targetExtension)"
	}

	static func defaultSavePageDestination(suggestedTitle: String, currentURL: String) -> SavePageDestination? {
		guard NSApp?.activationPolicy() != .prohibited else { return nil }
		let panel = NSSavePanel()
		panel.title = "Save Page As"
		panel.prompt = "Save"
		panel.canCreateDirectories = true
		let sanitizedBase = suggestedTitle
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.replacingOccurrences(of: "/", with: "-")
			.replacingOccurrences(of: ":", with: "-")
		let fallbackBase = URL(string: currentURL)?.host ?? "page"
		let baseName = sanitizedBase.isEmpty ? fallbackBase : sanitizedBase
		panel.nameFieldStringValue = "\(baseName).html"

		let formatPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
		formatPopup.addItems(withTitles: [
			"Webpage, Complete",
			"Webpage, HTML Only",
			"Webpage, Single File (MHTML)"
		])
		let accessoryTarget = SavePageFormatAccessoryTarget(panel: panel, popup: formatPopup)
		formatPopup.target = accessoryTarget
		formatPopup.action = #selector(SavePageFormatAccessoryTarget.formatChanged(_:))

		let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 34))
		let label = NSTextField(labelWithString: "Format:")
		label.frame = NSRect(x: 8, y: 8, width: 56, height: 18)
		formatPopup.frame = NSRect(x: 68, y: 4, width: 224, height: 26)
		accessory.addSubview(label)
		accessory.addSubview(formatPopup)
		panel.accessoryView = accessory

		let response = withExtendedLifetime(accessoryTarget) {
			panel.runModal()
		}
		guard response == .OK, var url = panel.url else { return nil }
		let saveType: ri_save_page_type
		let resourcesDir: String?
		switch formatPopup.indexOfSelectedItem {
		case 1:
			saveType = RI_SAVE_PAGE_HTML_ONLY
			resourcesDir = nil
		case 2:
			saveType = RI_SAVE_PAGE_MHTML
			resourcesDir = nil
			if url.pathExtension.lowercased() != "mhtml" {
				let normalizedName = normalizedSavePageFilename(url.lastPathComponent, targetExtension: "mhtml")
				url = url.deletingLastPathComponent().appendingPathComponent(normalizedName)
			}
		default:
			saveType = RI_SAVE_PAGE_COMPLETE_HTML
			let stem = url.deletingPathExtension().lastPathComponent
			resourcesDir = url.deletingLastPathComponent().appendingPathComponent("\(stem)_files").path
		}
		return SavePageDestination(mainFilePath: url.path, resourcesDir: resourcesDir, saveType: saveType)
	}

	@discardableResult
	func savePageAsForActiveTab() -> ri_status {
		guard let handle = state.activeAttachedHandle, sdkBridge.hasSavePageAPI else { return RI_UNSUPPORTED }
		let item = state.activeItem
		guard let destination = savePagePanelProvider(item?.displayTitle ?? "page", item?.effectiveURL ?? "") else {
			return RI_CANCELLED
		}
		let status = sdkBridge.savePage(
			forTab: handle, mainFilePath: destination.mainFilePath,
			resourcesDir: destination.resourcesDir, saveType: destination.saveType
		)
		if status != RI_CANCELLED { report(status, operation: "save page") }
		return status
	}

	// MARK: - Download Prefs Sync

	func syncDownloadPrefsToProfile(profileID: UUID, profileHandle: ri_handle) {
		downloadsHistoryService.syncDownloadPrefsToProfile(
			profileID: profileID,
			profileHandle: profileHandle,
			isStopped: isStopped
		)
	}

	func syncDownloadPrefsToAllLoadedProfiles() {
		downloadsHistoryService.syncDownloadPrefsToAllLoadedProfiles(isStopped: isStopped)
	}

	// MARK: - Context Menu Open Link in Split View

	@discardableResult
	func adoptTabIntoSplitView(
		handle: ri_handle,
		profileID: UUID,
		sourceItem: SidebarItemRecord?,
		url: String,
		title: String
	) -> Bool {
		guard let anchor = sourceItem ?? state.activeItem,
		      anchor.kind == .tab, anchor.section != .favorite,
		      anchor.spaceID != nil, anchor.profileID == profileID else { return false }
		if let existingGroup = state.splitGroup(forItem: anchor.id),
		   state.splitMembers(for: existingGroup.id).count >= SplitGroupRecord.maxPaneCount { return false }
		let createdItem = insertTodayTab(
			handle: handle, profileID: profileID, sourceItem: anchor,
			url: url.isEmpty ? nil : url, title: title.isEmpty ? url : title,
			insertAtTopByDefault: false, inBackground: false
		)
		guard createdItem, let newItemID = state.tabRuntime.itemID(forHandle: handle) else { return false }
		do {
			if let existingGroup = state.splitGroup(forItem: anchor.id) {
				let members = state.splitMembers(for: existingGroup.id)
				_ = try store.addItemToSplitGroup(groupID: existingGroup.id, itemID: newItemID, at: members.count)
			} else {
				_ = try store.createSplitGroup(itemIDs: [anchor.id, newItemID], anchorItemID: anchor.id)
			}
			try reloadSnapshot(refreshing: .all)
			reconcileStage()
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "open link in split view")
			return false
		}
	}

	// MARK: - Teardown & Cancellation

	func cancelQueuedPromptsForNavigation(tabHandle handle: ri_handle) {
		cancelColorChooser(forTabHandle: handle)
		let targetWindow = modalHostWindow(forTabHandle: handle)
		webPlatformModalController.cancelQueuedPromptsForNavigation(tabHandle: handle, in: targetWindow)
		presentNextWebPlatformModalIfNeeded()
	}

	func cancelWebPlatformState(forTabHandle handle: ri_handle) {
		cancelColorChooser(forTabHandle: handle)
		let targetWindow = modalHostWindow(forTabHandle: handle)
		webPlatformModalController.cancelState(
			forTabHandle: handle,
			in: targetWindow,
			hasLiveTab: { isLiveWebPlatformTabHandle($0) }
		)
		if let itemID = state.tabRuntime.itemID(forHandle: handle),
		   let runtime = state.tabRuntime.runtime(forItemID: itemID) {
			for prompt in runtime.pendingCredentialPrompts {
				switch prompt {
				case .password(let pw):
					_ = respondToPasswordPrompt(requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS)
				case .autofill(let af):
					_ = respondToAutofillPrompt(requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS)
				}
			}
		}
		if let auxPrompts = auxiliaryCredentialPromptsByTabHandle.removeValue(forKey: handle) {
			for prompt in auxPrompts {
				switch prompt {
				case .password(let pw):
					_ = sdkBridge.respondPasswordPrompt(
						requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS, editedUsername: nil
					)
				case .autofill(let af):
					_ = sdkBridge.respondAutofillPrompt(
						requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS
					)
				}
			}
			syncCredentialPopover()
		}
		presentNextWebPlatformModalIfNeeded()
	}

	func cancelAllWebPlatformState() {
		cancelAllColorChooserState()
		for controller in littleArcStore.windowsByHandle.values {
			if let win = controller.window {
				ArcModalPresenter.dismiss(in: win, animated: false, notify: false)
			}
		}
		for controller in standalonePopupWindows.values {
			if let win = controller.window {
				ArcModalPresenter.dismiss(in: win, animated: false, notify: false)
			}
		}
		webPlatformModalController.cancelAllState(in: window)
		for runtime in state.tabRuntime.allRuntimes {
			for prompt in runtime.pendingCredentialPrompts {
				switch prompt {
				case .password(let pw):
					_ = respondToPasswordPrompt(requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS)
				case .autofill(let af):
					_ = respondToAutofillPrompt(requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS)
				}
			}
		}
		let pendingAux = auxiliaryCredentialPromptsByTabHandle
		auxiliaryCredentialPromptsByTabHandle.removeAll()
		for (_, prompts) in pendingAux {
			for prompt in prompts {
				switch prompt {
				case .password(let pw):
					_ = sdkBridge.respondPasswordPrompt(
						requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS, editedUsername: nil
					)
				case .autofill(let af):
					_ = sdkBridge.respondAutofillPrompt(
						requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS
					)
				}
			}
		}
	}
}
