import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Active Downloads & Modal Queue Forwarding

	var activeDownloadCount: Int {
		state.streams.downloads.reduce(0) { count, record in
			count + (record.state == .inProgress ? 1 : 0)
		}
	}

	var activeAuthModalRequestID: UInt64? {
		webPlatformModalController.activeAuthModalRequestID
	}

	var activeJsDialogModalRequestID: UInt64? {
		webPlatformModalController.activeJsDialogModalRequestID
	}

	func presentNextWebPlatformModalIfNeeded() {
		webPlatformModalController.presentNextModalIfNeeded(in: window)
	}

	// MARK: - HTTP Auth

	func handleAuthRequested(_ event: EngineEvent) {
		webPlatformModalController.handleAuthRequested(event, in: window)
	}

	func handleAuthCancelled(_ event: EngineEvent) {
		webPlatformModalController.handleAuthCancelled(event, in: window)
	}

	@discardableResult
	func respondToAuthRequest(
		_ requestID: UInt64,
		accept: Bool,
		username: String? = nil,
		password: String? = nil
	) -> ri_status {
		webPlatformModalController.respondToAuthRequest(
			requestID,
			accept: accept,
			username: username,
			password: password,
			in: window,
			advanceQueue: true
		)
	}

	// MARK: - JavaScript Dialogs & beforeunload

	func handleJsDialogRequested(_ event: EngineEvent) {
		webPlatformModalController.handleJsDialogRequested(event, in: window)
	}

	func handleJsDialogCancelled(_ event: EngineEvent) {
		webPlatformModalController.handleJsDialogCancelled(
			event,
			in: window,
			hasLiveTab: { state.tabRuntime.itemID(forHandle: $0) != nil }
		)
	}

	@discardableResult
	func respondToJsDialog(
		_ requestID: UInt64,
		accept: Bool,
		promptText: String? = nil
	) -> ri_status {
		webPlatformModalController.respondToJsDialog(
			requestID,
			accept: accept,
			promptText: promptText,
			in: window,
			advanceQueue: true
		)
	}

	func dispatchBeforeUnloadForCloseIfNeeded(itemID: UUID) -> Bool {
		webPlatformModalController.dispatchBeforeUnloadForCloseIfNeeded(
			itemID: itemID,
			handle: state.tabRuntime.handle(forItemID: itemID)
		)
	}

	func dispatchBeforeUnloadForQuitIfNeeded() -> Bool {
		webPlatformModalController.dispatchBeforeUnloadForQuitIfNeeded(
			liveHandles: state.tabRuntime.allRuntimes.map(\.handle),
			hasLiveTab: { state.tabRuntime.itemID(forHandle: $0) != nil }
		)
	}

	func handleBeforeUnloadCompleted(_ event: EngineEvent) {
		let outcome = webPlatformModalController.handleBeforeUnloadCompleted(
			event,
			hasLiveTab: { state.tabRuntime.itemID(forHandle: $0) != nil }
		)
		if let closeItemID = outcome.closeItemID {
			closeItem(closeItemID)
		}
		if outcome.shouldRequestQuit {
			_ = api.pointee.request_quit?()
		}
	}

	// MARK: - Password & Autofill Prompts

	func handlePasswordPromptRequested(_ event: EngineEvent) {
		guard let prompt = event.passwordPrompt,
		      let itemID = state.tabRuntime.itemID(forHandle: event.tab) else {
			_ = sdkBridge.respondPasswordPrompt(
				requestID: event.requestID, decision: RI_PASSWORD_PROMPT_DISMISS, editedUsername: nil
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

	func handlePasswordPromptCancelled(_ event: EngineEvent) {
		removeCredentialPrompt(id: "password:\(event.requestID)", tabHandle: event.tab)
	}

	func handleAutofillPromptRequested(_ event: EngineEvent) {
		guard let prompt = event.autofillPrompt,
		      let itemID = state.tabRuntime.itemID(forHandle: event.tab) else {
			_ = sdkBridge.respondAutofillPrompt(
				requestID: event.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS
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

	func handleAutofillPromptCancelled(_ event: EngineEvent) {
		removeCredentialPrompt(id: "autofill:\(event.requestID)", tabHandle: event.tab)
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
			for runtime in state.tabRuntime.allRuntimes where runtime.pendingCredentialPrompts.contains(where: { $0.id == id }) {
				state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { rt in
					rt.pendingCredentialPrompts.removeAll { $0.id == id }
				}
				changed = true
				break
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

	// MARK: - Picture-in-Picture

	func handlePictureInPictureStateChanged(_ event: EngineEvent) {
		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab) else { return }
		let isPiP = event.booleanFlag != 0
		var flags = tabExemptions[itemID] ?? TabExemptionFlags()
		flags.isPictureInPicture = isPiP
		setTabExemption(flags, for: itemID)
		state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.isPictureInPicture = isPiP }
		refresh()
	}

	@discardableResult
	func exitPictureInPicture(forItemID itemID: UUID) -> ri_status {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return RI_INVALID_HANDLE }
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
		guard !isStopped, profileHandle != 0, sdkBridge.hasDownloadPrefsAPI else { return }
		let spec = preferences.downloadPrefsSyncSpec
		guard lastSyncedDownloadPrefsByProfileID[profileID] != spec else { return }
		let status = sdkBridge.setDownloadPrefs(
			forProfile: profileHandle, downloadDir: spec.directory,
			promptForDownload: spec.promptForDownload ? 1 : 0
		)
		if status == RI_OK { lastSyncedDownloadPrefsByProfileID[profileID] = spec }
	}

	func syncDownloadPrefsToAllLoadedProfiles() {
		guard !isStopped, sdkBridge.hasDownloadPrefsAPI else { return }
		for profile in state.snapshot.profiles {
			guard state.isProfileReady(profile.id),
			      let handle = state.profileRuntime.handle(forProfileID: profile.id) else { continue }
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
		webPlatformModalController.cancelQueuedPromptsForNavigation(tabHandle: handle, in: window)
	}

	func cancelWebPlatformState(forTabHandle handle: ri_handle) {
		webPlatformModalController.cancelState(
			forTabHandle: handle,
			in: window,
			hasLiveTab: { state.tabRuntime.itemID(forHandle: $0) != nil }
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
	}

	func cancelAllWebPlatformState() {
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
	}
}
