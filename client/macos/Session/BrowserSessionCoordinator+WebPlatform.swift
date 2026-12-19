import AppKit

struct SavePageDestination: Equatable, Sendable {
	let mainFilePath: String
	let resourcesDir: String?
	let saveType: ri_save_page_type
}

struct PendingAuthRequest {
	let requestID: UInt64
	let tabHandle: ri_handle
	let challenge: SDKAuthChallenge
}

struct PendingJsDialogRequest {
	let requestID: UInt64
	let tabHandle: ri_handle
	let dialog: SDKJsDialog
}

enum QueuedWebPlatformModal: Equatable {
	case auth(UInt64)
	case jsDialog(UInt64)
}

extension BrowserSessionCoordinator {
	// MARK: - Active Downloads

	var activeDownloadCount: Int {
		state.streams.downloads.reduce(0) { count, record in
			count + (record.state == .inProgress ? 1 : 0)
		}
	}

	var activeAuthModalRequestID: UInt64? {
		if case .auth(let id) = activeWebPlatformModal { return id }
		return nil
	}

	var activeJsDialogModalRequestID: UInt64? {
		if case .jsDialog(let id) = activeWebPlatformModal { return id }
		return nil
	}

	// MARK: - Unified FIFO Modal Queue

	private func enqueueWebPlatformModal(_ entry: QueuedWebPlatformModal) {
		if activeWebPlatformModal != entry && !webPlatformModalQueue.contains(entry) {
			webPlatformModalQueue.append(entry)
		}
		presentNextWebPlatformModalIfNeeded()
	}

	func presentNextWebPlatformModalIfNeeded() {
		guard !isStopped, activeWebPlatformModal == nil else { return }
		guard !ArcModalPresenter.isPresented(in: window) else { return }
		while !webPlatformModalQueue.isEmpty {
			let next = webPlatformModalQueue.removeFirst()
			switch next {
			case .auth(let requestID):
				guard let request = pendingAuthRequests[requestID] else { continue }
				presentAuthModal(for: request)
				return
			case .jsDialog(let requestID):
				guard let request = pendingJsDialogs[requestID] else { continue }
				presentJsDialogModal(for: request)
				return
			}
		}
	}

	private func removeQueuedModal(_ entry: QueuedWebPlatformModal) {
		webPlatformModalQueue.removeAll { $0 == entry }
	}

	private func dismissOverlayIfActive(for entry: QueuedWebPlatformModal) {
		guard let overlay = ArcModalPresenter.activeOverlay(in: window) else { return }
		let matches: Bool
		switch entry {
		case .auth(let requestID):
			matches = overlay.modalID == .httpAuth(requestID)
		case .jsDialog(let requestID):
			matches = overlay.modalID == .jsDialog(requestID) || overlay.modalID == .beforeUnload(requestID)
		}
		if matches {
			ArcModalPresenter.dismiss(in: window, animated: false, notify: false)
		}
	}

	// MARK: - HTTP Auth

	func handleAuthRequested(_ event: ri_event) {
		guard let challenge = SDKBridge.authChallenge(from: event) else {
			_ = sdkBridge.respondAuth(requestID: event.request_id, accept: false)
			return
		}
		let request = PendingAuthRequest(
			requestID: event.request_id,
			tabHandle: event.tab,
			challenge: challenge
		)
		pendingAuthRequests[event.request_id] = request
		enqueueWebPlatformModal(.auth(event.request_id))
	}

	func handleAuthCancelled(_ event: ri_event) {
		let entry = QueuedWebPlatformModal.auth(event.request_id)
		removeQueuedModal(entry)
		guard pendingAuthRequests.removeValue(forKey: event.request_id) != nil else { return }
		if activeWebPlatformModal == entry {
			activeWebPlatformModal = nil
			dismissOverlayIfActive(for: entry)
			presentNextWebPlatformModalIfNeeded()
		}
	}

	private func presentAuthModal(for request: PendingAuthRequest) {
		activeWebPlatformModal = .auth(request.requestID)
		prepareForOverlayFocus()
		let modalState = HTTPAuthModalState(requestID: request.requestID, challenge: request.challenge)
		HTTPAuthModalPresenter.present(
			in: window,
			state: modalState,
			onSubmit: { [weak self] username, password in
				self?.respondToAuthRequest(
					request.requestID,
					accept: true,
					username: username,
					password: password
				)
			},
			onCancel: { [weak self] in
				self?.respondToAuthRequest(request.requestID, accept: false)
			}
		)
	}

	@discardableResult
	func respondToAuthRequest(
		_ requestID: UInt64,
		accept: Bool,
		username: String? = nil,
		password: String? = nil
	) -> ri_status {
		return respondToAuthRequest(
			requestID,
			accept: accept,
			username: username,
			password: password,
			advanceQueue: true
		)
	}

	@discardableResult
	private func respondToAuthRequest(
		_ requestID: UInt64,
		accept: Bool,
		username: String?,
		password: String?,
		advanceQueue: Bool
	) -> ri_status {
		let entry = QueuedWebPlatformModal.auth(requestID)
		removeQueuedModal(entry)
		guard pendingAuthRequests.removeValue(forKey: requestID) != nil else {
			return RI_INVALID_HANDLE
		}
		let wasActive = (activeWebPlatformModal == entry)
		if wasActive {
			dismissOverlayIfActive(for: entry)
		}
		// Keep activeWebPlatformModal set during the SDK callback so any synchronous
		// re-entrant request appends to the FIFO queue instead of jumping ahead.
		let status = sdkBridge.respondAuth(
			requestID: requestID,
			accept: accept,
			username: username,
			password: password
		)
		if wasActive && activeWebPlatformModal == entry {
			activeWebPlatformModal = nil
		}
		if advanceQueue {
			presentNextWebPlatformModalIfNeeded()
		}
		return status
	}

	// MARK: - JavaScript Dialogs & beforeunload

	func handleJsDialogRequested(_ event: ri_event) {
		guard var dialog = SDKBridge.jsDialog(from: event) else {
			_ = sdkBridge.respondJsDialog(requestID: event.request_id, accept: false)
			return
		}
		let origin = event.url.map { String(cString: $0) } ?? ""
		if dialog.origin.isEmpty && !origin.isEmpty {
			dialog = SDKJsDialog(
				type: dialog.type,
				origin: origin,
				message: dialog.message,
				defaultPromptText: dialog.defaultPromptText,
				isReload: dialog.isReload
			)
		}
		let request = PendingJsDialogRequest(
			requestID: event.request_id,
			tabHandle: event.tab,
			dialog: dialog
		)
		pendingJsDialogs[event.request_id] = request
		enqueueWebPlatformModal(.jsDialog(event.request_id))
	}

	func handleJsDialogCancelled(_ event: ri_event) {
		let entry = QueuedWebPlatformModal.jsDialog(event.request_id)
		removeQueuedModal(entry)
		guard let removed = pendingJsDialogs.removeValue(forKey: event.request_id) else { return }
		if activeWebPlatformModal == entry {
			activeWebPlatformModal = nil
			dismissOverlayIfActive(for: entry)
		}
		if removed.dialog.type == .beforeUnload {
			pendingBeforeUnloadCloseItemIDs.removeValue(forKey: removed.tabHandle)
			removeBeforeUnloadQuitHandle(removed.tabHandle)
		}
		presentNextWebPlatformModalIfNeeded()
	}

	private func presentJsDialogModal(for request: PendingJsDialogRequest) {
		activeWebPlatformModal = .jsDialog(request.requestID)
		prepareForOverlayFocus()
		let modalState = JsDialogModalState(requestID: request.requestID, dialog: request.dialog)
		JsDialogModalPresenter.present(
			in: window,
			state: modalState,
			onAccept: { [weak self] promptText in
				self?.respondToJsDialog(request.requestID, accept: true, promptText: promptText)
			},
			onCancel: { [weak self] in
				self?.respondToJsDialog(request.requestID, accept: false)
			}
		)
	}

	@discardableResult
	func respondToJsDialog(
		_ requestID: UInt64,
		accept: Bool,
		promptText: String? = nil
	) -> ri_status {
		return respondToJsDialog(
			requestID,
			accept: accept,
			promptText: promptText,
			advanceQueue: true
		)
	}

	@discardableResult
	private func respondToJsDialog(
		_ requestID: UInt64,
		accept: Bool,
		promptText: String?,
		advanceQueue: Bool
	) -> ri_status {
		let entry = QueuedWebPlatformModal.jsDialog(requestID)
		removeQueuedModal(entry)
		guard pendingJsDialogs.removeValue(forKey: requestID) != nil else {
			return RI_INVALID_HANDLE
		}
		let wasActive = (activeWebPlatformModal == entry)
		if wasActive {
			dismissOverlayIfActive(for: entry)
		}
		let status = sdkBridge.respondJsDialog(
			requestID: requestID,
			accept: accept,
			promptText: promptText
		)
		if wasActive && activeWebPlatformModal == entry {
			activeWebPlatformModal = nil
		}
		if advanceQueue {
			presentNextWebPlatformModalIfNeeded()
		}
		return status
	}

	func dispatchBeforeUnloadForCloseIfNeeded(itemID: UUID) -> Bool {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return false }
		if pendingBeforeUnloadBypassHandles.remove(handle) != nil {
			return false
		}
		guard sdkBridge.hasJsDialogsAPI, sdkBridge.needBeforeUnload(forTab: handle) else {
			return false
		}
		if pendingBeforeUnloadCloseItemIDs[handle] != nil {
			return true
		}
		pendingBeforeUnloadCloseItemIDs[handle] = itemID
		let status = sdkBridge.dispatchBeforeUnload(forTab: handle, autoCancel: false)
		if status != RI_OK {
			pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle)
			return false
		}
		return true
	}

	func dispatchBeforeUnloadForQuitIfNeeded() -> Bool {
		guard sdkBridge.hasJsDialogsAPI else { return false }
		let needingHandles = state.tabRuntime.allRuntimes
			.map(\.handle)
			.filter { sdkBridge.needBeforeUnload(forTab: $0) }
			.sorted()
		guard !needingHandles.isEmpty else {
			return false
		}
		pendingBeforeUnloadQuitQueue = needingHandles
		activeBeforeUnloadQuitHandle = nil
		pendingQuitAfterBeforeUnload = true
		let dispatched = dispatchNextBeforeUnloadForQuit()
		if !dispatched {
			pendingQuitAfterBeforeUnload = false
		}
		return dispatched
	}

	@discardableResult
	private func dispatchNextBeforeUnloadForQuit() -> Bool {
		while !pendingBeforeUnloadQuitQueue.isEmpty {
			let nextHandle = pendingBeforeUnloadQuitQueue.removeFirst()
			guard state.tabRuntime.itemID(forHandle: nextHandle) != nil else { continue }
			activeBeforeUnloadQuitHandle = nextHandle
			let status = sdkBridge.dispatchBeforeUnload(forTab: nextHandle, autoCancel: false)
			if status == RI_OK {
				return true
			}
			activeBeforeUnloadQuitHandle = nil
		}
		return false
	}

	private func removeBeforeUnloadQuitHandle(_ handle: ri_handle) {
		pendingBeforeUnloadQuitQueue.removeAll { $0 == handle }
		if activeBeforeUnloadQuitHandle == handle {
			activeBeforeUnloadQuitHandle = nil
			if pendingQuitAfterBeforeUnload && !dispatchNextBeforeUnloadForQuit() {
				pendingQuitAfterBeforeUnload = false
			}
		} else if pendingBeforeUnloadQuitQueue.isEmpty && activeBeforeUnloadQuitHandle == nil {
			pendingQuitAfterBeforeUnload = false
		}
	}

	func handleBeforeUnloadCompleted(_ event: ri_event) {
		let proceed = event.boolean_flag != 0
		let handle = event.tab
		if let closeItemID = pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle) {
			if proceed {
				pendingBeforeUnloadBypassHandles.insert(handle)
				closeItem(closeItemID)
			}
		}
		let isTrackedQuitHandle = (activeBeforeUnloadQuitHandle == handle)
			|| pendingBeforeUnloadQuitQueue.contains(handle)
		if isTrackedQuitHandle {
			if proceed {
				pendingBeforeUnloadQuitQueue.removeAll { $0 == handle }
				if activeBeforeUnloadQuitHandle == handle {
					activeBeforeUnloadQuitHandle = nil
				}
				if activeBeforeUnloadQuitHandle == nil && !dispatchNextBeforeUnloadForQuit() && pendingQuitAfterBeforeUnload {
					pendingQuitAfterBeforeUnload = false
					_ = api.pointee.request_quit?()
				}
			} else {
				activeBeforeUnloadQuitHandle = nil
				pendingBeforeUnloadQuitQueue.removeAll()
				pendingQuitAfterBeforeUnload = false
			}
		}
	}

	// MARK: - Password & Autofill Prompts

	func handlePasswordPromptRequested(_ event: ri_event) {
		guard let prompt = SDKBridge.passwordPrompt(from: event) else {
			_ = sdkBridge.respondPasswordPrompt(
				requestID: event.request_id,
				decision: RI_PASSWORD_PROMPT_DISMISS,
				editedUsername: nil
			)
			return
		}
		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab) else {
			_ = sdkBridge.respondPasswordPrompt(
				requestID: event.request_id,
				decision: RI_PASSWORD_PROMPT_DISMISS,
				editedUsername: nil
			)
			return
		}
		let wrapped = StageCredentialPrompt.password(prompt)
		state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			if !runtime.pendingCredentialPrompts.contains(where: { $0.id == wrapped.id }) {
				runtime.pendingCredentialPrompts.append(wrapped)
			}
		}
		syncStageOverlays()
		refresh()
	}

	func handlePasswordPromptCancelled(_ event: ri_event) {
		removeCredentialPrompt(id: "password:\(event.request_id)", tabHandle: event.tab)
	}

	func handleAutofillPromptRequested(_ event: ri_event) {
		guard let prompt = SDKBridge.autofillPrompt(from: event) else {
			_ = sdkBridge.respondAutofillPrompt(
				requestID: event.request_id,
				decision: RI_AUTOFILL_PROMPT_DISMISS
			)
			return
		}
		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab) else {
			_ = sdkBridge.respondAutofillPrompt(
				requestID: event.request_id,
				decision: RI_AUTOFILL_PROMPT_DISMISS
			)
			return
		}
		let wrapped = StageCredentialPrompt.autofill(prompt)
		state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			if !runtime.pendingCredentialPrompts.contains(where: { $0.id == wrapped.id }) {
				runtime.pendingCredentialPrompts.append(wrapped)
			}
		}
		syncStageOverlays()
		refresh()
	}

	func handleAutofillPromptCancelled(_ event: ri_event) {
		removeCredentialPrompt(id: "autofill:\(event.request_id)", tabHandle: event.tab)
	}

	private func removeCredentialPrompt(id: String, tabHandle: ri_handle) {
		var changed = false
		if let itemID = state.tabRuntime.itemID(forHandle: tabHandle) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				let before = runtime.pendingCredentialPrompts.count
				runtime.pendingCredentialPrompts.removeAll { $0.id == id }
				changed = runtime.pendingCredentialPrompts.count != before
			}
		} else {
			for runtime in state.tabRuntime.allRuntimes {
				if runtime.pendingCredentialPrompts.contains(where: { $0.id == id }) {
					state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { rt in
						rt.pendingCredentialPrompts.removeAll { $0.id == id }
					}
					changed = true
					break
				}
			}
		}
		if changed {
			syncStageOverlays()
			refresh()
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
			requestID: requestID,
			decision: decision,
			editedUsername: editedUsername
		)
	}

	@discardableResult
	func respondToAutofillPrompt(
		requestID: UInt64,
		decision: ri_autofill_prompt_decision
	) -> ri_status {
		removeCredentialPrompt(id: "autofill:\(requestID)", tabHandle: 0)
		return sdkBridge.respondAutofillPrompt(
			requestID: requestID,
			decision: decision
		)
	}

	func syncCredentialPopover(requestingItemID: UUID? = nil) {
		if layout.stage.permissionModel.isPresented {
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			return
		}
		var resolvedPrompt: StageCredentialPrompt?
		var resolvedItemID: UUID?
		if state.activePeek == nil,
		   let activeID = state.activeItem?.id,
		   let runtime = state.tabRuntime.runtime(forItemID: activeID),
		   let first = runtime.pendingCredentialPrompts.first {
			resolvedPrompt = first
			resolvedItemID = activeID
		}
		guard let resolvedPrompt else {
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			return
		}
		let anchor = layout.resolvePermissionPopoverAnchor(requestingItemID: requestingItemID ?? resolvedItemID)
		let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
			for: layout.activeTheme,
			effectiveAppearance: layout.effectiveAppearance
		)
		credentialPopoverController.sync(
			prompt: resolvedPrompt,
			model: credentialPopoverModel,
			anchorView: anchor.view,
			anchorRect: anchor.rect,
			appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
		)
	}

	// MARK: - Picture-in-Picture

	func handlePictureInPictureStateChanged(_ event: ri_event) {
		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab) else { return }
		let isPiP = event.boolean_flag != 0
		var flags = tabExemptions[itemID] ?? TabExemptionFlags()
		flags.isPictureInPicture = isPiP
		setTabExemption(flags, for: itemID)
		state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.isPictureInPicture = isPiP }
		refresh()
	}

	@discardableResult
	func exitPictureInPicture(forItemID itemID: UUID) -> ri_status {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else {
			return RI_INVALID_HANDLE
		}
		return sdkBridge.exitPictureInPicture(forTab: handle)
	}

	// MARK: - Save Page As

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
		let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 34))
		let label = NSTextField(labelWithString: "Format:")
		label.frame = NSRect(x: 8, y: 8, width: 56, height: 18)
		formatPopup.frame = NSRect(x: 68, y: 4, width: 224, height: 26)
		accessory.addSubview(label)
		accessory.addSubview(formatPopup)
		panel.accessoryView = accessory

		guard panel.runModal() == .OK, let url = panel.url else { return nil }
		let saveType: ri_save_page_type
		let resourcesDir: String?
		switch formatPopup.indexOfSelectedItem {
		case 1:
			saveType = RI_SAVE_PAGE_HTML_ONLY
			resourcesDir = nil
		case 2:
			saveType = RI_SAVE_PAGE_MHTML
			resourcesDir = nil
		default:
			saveType = RI_SAVE_PAGE_COMPLETE_HTML
			let stem = url.deletingPathExtension().lastPathComponent
			resourcesDir = url.deletingLastPathComponent().appendingPathComponent("\(stem)_files").path
		}
		return SavePageDestination(
			mainFilePath: url.path,
			resourcesDir: resourcesDir,
			saveType: saveType
		)
	}

	@discardableResult
	func savePageAsForActiveTab() -> ri_status {
		guard let handle = state.activeAttachedHandle,
		      sdkBridge.hasSavePageAPI else {
			return RI_UNSUPPORTED
		}
		let item = state.activeItem
		let suggestedTitle = item?.displayTitle ?? "page"
		let currentURL = item?.effectiveURL ?? ""
		guard let destination = savePagePanelProvider(suggestedTitle, currentURL) else {
			return RI_CANCELLED
		}
		let status = sdkBridge.savePage(
			forTab: handle,
			mainFilePath: destination.mainFilePath,
			resourcesDir: destination.resourcesDir,
			saveType: destination.saveType
		)
		if status != RI_CANCELLED {
			report(status, operation: "save page")
		}
		return status
	}

	// MARK: - Download Prefs Sync

	func syncDownloadPrefsToProfile(profileID: UUID, profileHandle: ri_handle) {
		guard !isStopped, profileHandle != 0, sdkBridge.hasDownloadPrefsAPI else { return }
		let spec = preferences.downloadPrefsSyncSpec
		guard lastSyncedDownloadPrefsByProfileID[profileID] != spec else { return }
		let status = sdkBridge.setDownloadPrefs(
			forProfile: profileHandle,
			downloadDir: spec.directory,
			promptForDownload: spec.promptForDownload ? 1 : 0
		)
		if status == RI_OK {
			lastSyncedDownloadPrefsByProfileID[profileID] = spec
		}
	}

	func syncDownloadPrefsToAllLoadedProfiles() {
		guard !isStopped, sdkBridge.hasDownloadPrefsAPI else { return }
		for profile in state.snapshot.profiles {
			guard state.isProfileReady(profile.id),
			      let handle = state.profileRuntime.handle(forProfileID: profile.id) else {
				continue
			}
			syncDownloadPrefsToProfile(profileID: profile.id, profileHandle: handle)
		}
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
		      anchor.kind == .tab,
		      anchor.section != .favorite,
		      anchor.spaceID != nil,
		      anchor.profileID == profileID else {
			return false
		}
		if let existingGroup = state.splitGroup(forItem: anchor.id),
		   state.splitMembers(for: existingGroup.id).count >= SplitGroupRecord.maxPaneCount {
			return false
		}
		let resolvedTitle = title.isEmpty ? url : title
		let createdItem = insertTodayTab(
			handle: handle,
			profileID: profileID,
			sourceItem: anchor,
			url: url.isEmpty ? nil : url,
			title: resolvedTitle,
			insertAtTopByDefault: false,
			inBackground: false
		)
		guard createdItem, let newItemID = state.tabRuntime.itemID(forHandle: handle) else {
			return false
		}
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
		let authIDs = pendingAuthRequests.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in authIDs {
			_ = respondToAuthRequest(id, accept: false, username: nil, password: nil, advanceQueue: false)
		}
		let dialogIDs = pendingJsDialogs.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in dialogIDs {
			_ = respondToJsDialog(id, accept: false, promptText: nil, advanceQueue: false)
		}
		if !authIDs.isEmpty || !dialogIDs.isEmpty {
			presentNextWebPlatformModalIfNeeded()
		}
	}

	func cancelWebPlatformState(forTabHandle handle: ri_handle) {
		pendingBeforeUnloadBypassHandles.remove(handle)
		pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle)
		removeBeforeUnloadQuitHandle(handle)

		let authIDs = pendingAuthRequests.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in authIDs {
			_ = respondToAuthRequest(id, accept: false, username: nil, password: nil, advanceQueue: false)
		}

		let dialogIDs = pendingJsDialogs.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in dialogIDs {
			_ = respondToJsDialog(id, accept: false, promptText: nil, advanceQueue: false)
		}

		if let itemID = state.tabRuntime.itemID(forHandle: handle),
		   let runtime = state.tabRuntime.runtime(forItemID: itemID) {
			let credentials = runtime.pendingCredentialPrompts
			for prompt in credentials {
				switch prompt {
				case .password(let pw):
					_ = respondToPasswordPrompt(requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS)
				case .autofill(let af):
					_ = respondToAutofillPrompt(requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS)
				}
			}
		}

		if !authIDs.isEmpty || !dialogIDs.isEmpty {
			presentNextWebPlatformModalIfNeeded()
		}
	}

	func cancelAllWebPlatformState() {
		webPlatformModalQueue.removeAll()
		activeBeforeUnloadQuitHandle = nil
		pendingBeforeUnloadQuitQueue.removeAll()
		pendingQuitAfterBeforeUnload = false
		pendingBeforeUnloadBypassHandles.removeAll()
		pendingBeforeUnloadCloseItemIDs.removeAll()

		let authIDs = Array(pendingAuthRequests.keys)
		for id in authIDs {
			_ = respondToAuthRequest(id, accept: false, username: nil, password: nil, advanceQueue: false)
		}
		let dialogIDs = Array(pendingJsDialogs.keys)
		for id in dialogIDs {
			_ = respondToJsDialog(id, accept: false, promptText: nil, advanceQueue: false)
		}
		activeWebPlatformModal = nil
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
		credentialPopoverController.dismiss()
		credentialPopoverModel.setPrompt(nil)
	}
}
