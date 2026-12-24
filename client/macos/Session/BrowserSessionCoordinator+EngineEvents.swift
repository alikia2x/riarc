import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Event Handling

	func faviconCacheDirectories(forProfileID profileID: UUID) -> (diskCache: URL?, chromiumProfile: URL?) {
		let dbPath = store.databaseURL.path
		guard !dbPath.isEmpty, dbPath != "/",
		      let profile = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			return (nil, nil)
		}
		let userDataDir = store.databaseURL.deletingLastPathComponent()
		let diskCache = userDataDir
			.appendingPathComponent("FaviconCache", isDirectory: true)
			.appendingPathComponent(profile.engineKey, isDirectory: true)
		let chromiumProfile = userDataDir
			.appendingPathComponent("Riarc-\(profile.engineKey)", isDirectory: true)
		return (diskCache, chromiumProfile)
	}

	@discardableResult
	func ensureFaviconStore(forProfileID profileID: UUID, profileHandle: ri_handle = 0) -> FaviconStore {
		if let existing = state.profileRuntime.faviconStore(forProfileID: profileID) {
			if profileHandle != 0 {
				existing.attachProfile(profileHandle)
				existing.open()
			}
			return existing
		}
		let favStore: FaviconStore
		if hasCustomFaviconStoreFactory {
			favStore = faviconStoreFactory(api, profileHandle)
		} else {
			let dirs = faviconCacheDirectories(forProfileID: profileID)
			favStore = FaviconStore(
				api: api,
				profile: profileHandle,
				diskCacheDirectory: dirs.diskCache,
				chromiumProfileDirectory: dirs.chromiumProfile
			)
		}
		if profileHandle != 0 {
			favStore.open()
		}
		state.profileRuntime.mutateSession(profileID) { $0.faviconStore = favStore }
		return favStore
	}

	func preloadStartupFaviconsFromDisk(for profileIDs: [UUID]) {
		for profileID in profileIDs {
			let urls = startupFaviconURLs(for: profileID)
			guard !urls.isEmpty else { continue }
			let favStore = ensureFaviconStore(forProfileID: profileID)
			favStore.preloadSynchronously(forPageURLs: urls)
		}
	}

	private func startupFaviconURLs(for profileID: UUID) -> [String] {
		var urls: [String] = []
		urls.reserveCapacity(64)
		for item in state.snapshot.items where item.profileID == profileID && item.kind == .tab {
			let displayURL = state.effectiveDisplayURL(for: item)
			if !displayURL.isEmpty, displayURL != "about:blank" {
				urls.append(displayURL)
			}
			if let anchorURL = item.anchorURL,
			   !anchorURL.isEmpty,
			   anchorURL != "about:blank",
			   anchorURL != displayURL {
				urls.append(anchorURL)
			}
		}
		return urls
	}

	func attachReadyProfileSubsystems(profileID: UUID, profileHandle: ri_handle) {
		_ = ensureFaviconStore(forProfileID: profileID, profileHandle: profileHandle)
		if state.profileRuntime.omnibarHandle(forProfileID: profileID) == nil {
			var omnibarHandle: ri_handle = 0
			let status = api.pointee.omnibar_open?(
				profileHandle,
				receiveOmnibar,
				Unmanaged.passUnretained(self).toOpaque(),
				&omnibarHandle
			) ?? RI_UNSUPPORTED
			report(status, operation: "open omnibar")
			if status == RI_OK, omnibarHandle != 0 {
				state.profileRuntime.mutateSession(profileID) { $0.omnibarHandle = omnibarHandle }
			}
		}
		_ = ensureHistorySession(for: profileID)
		registerWindowHostIfNeeded(forProfile: profileID)
		syncSearchEngineToProfile(profileID: profileID, profileHandle: profileHandle)
		syncDownloadPrefsToProfile(profileID: profileID, profileHandle: profileHandle)
	}

	func handleProfileReady(_ event: ri_event) {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return }
		let ready = event.code == Int32(RI_OK.rawValue)
		guard ready else {
			extensionsController.cancelPrompts(forProfileHandle: event.profile)
			state.profileRuntime.markOpenFailed(profileID: profileID, handle: event.profile)
			_ = api.pointee.profile_close?(event.profile)
			resolveBackgroundImportWaiters(for: profileID, handle: nil)
			NSLog("RiArc: profile initialization failed (%d)", event.code)
			return
		}
		state.profileRuntime.markReady(profileID: profileID)
		invalidateActiveSitePermissionsCache()
		attachReadyProfileSubsystems(profileID: profileID, profileHandle: event.profile)
		historySyncGeneration &+= 1
		resolveBackgroundImportWaiters(for: profileID, handle: event.profile)

		hydrateDormantFavicons(for: profileID)

		var queuedURLs: [String] = []
		state.profileRuntime.mutateSession(profileID) {
			queuedURLs = $0.pendingOpenURLs
			$0.pendingOpenURLs.removeAll()
		}
		var openedQueuedURL = false
		for url in queuedURLs {
			if let crxPath = Self.localCrxFilePath(from: url) {
				_ = installCrxExtension(at: crxPath)
				continue
			}
			var handle: ri_handle = 0
			let status = url.withCString { api.pointee.tab_create?(event.profile, $0, &handle) ?? RI_FAILED }
			report(status, operation: "open queued external URL")
			if status == RI_OK, handle != 0 {
				if insertTodayTab(
					handle: handle,
					profileID: profileID,
					sourceItem: nil,
					url: url,
					title: url,
					insertAtTopByDefault: true,
					inBackground: false
				) {
					openedQueuedURL = true
				}
			}
		}

		if state.activeSpace?.profileID == profileID {
			if isAnyOmnibarOpen {
				let text = activeOmnibarQueryText
				commandBarChanged(text, cursorUTF8: text.utf8.count)
			}
			var pendingActivationItemID: UUID?
			state.profileRuntime.mutateSession(profileID) {
				pendingActivationItemID = $0.pendingActivationItemID
				$0.pendingActivationItemID = nil
			}
			if !openedQueuedURL {
				if let targetItemID = pendingActivationItemID,
				   targetItemID != state.activeSpace?.activeItemID,
				   let item = state.item(for: targetItemID),
				   item.kind == .tab,
				   item.profileID == profileID,
				   item.section == .favorite || item.spaceID == state.activeSpace?.id {
					activateItem(targetItemID)
					syncExtensionsForActiveContext(forceRefresh: true)
					return
				}
				reconcileStage()
			}
			syncExtensionsForActiveContext(forceRefresh: true)
			refresh()
		} else {
			extensionsController.refreshProfile(
				profileID: profileID,
				profileHandle: event.profile,
				tabHandle: 0
			)
		}
	}

	func handlePopupCreated(_ event: ri_event) {
		guard event.related_tab != 0 else { return }
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) ?? state.activeSpace?.profileID else {
			closeUncommittedHandle(event.related_tab, operation: "close popup with unknown profile")
			return
		}
		let sourceItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		let rawURL = event.url.map { String(cString: $0) } ?? ""
		let title = (rawURL.isEmpty || rawURL == "about:blank") ? "" : rawURL
		// WindowOpenDisposition::NEW_POPUP (code == 2): standalone native floating popup window
		// (e.g. chrome.windows.create({type: 'popup'}), window.open popup, or DevTools inspector).
		if event.code == 2 {
			_ = presentStandalonePopupWindow(
				handle: event.related_tab,
				profileID: profileID,
				urlString: rawURL,
				title: title
			)
			return
		}
		if shouldRoutePopupToPeek(
			dispositionCode: event.code,
			targetURL: rawURL,
			sourceItem: sourceItem,
			sourceVisibleURL: sourceItem?.effectiveURL
		) {
			presentPeek(
				handle: event.related_tab,
				profileID: profileID,
				sourceItemID: sourceItem?.id,
				url: rawURL,
				title: title
			)
			return
		}
		let inBackground = event.boolean_flag != 0 || event.code == 1
		_ = insertTodayTab(
			handle: event.related_tab,
			profileID: profileID,
			sourceItem: sourceItem,
			url: rawURL.isEmpty ? nil : rawURL,
			title: title,
			insertAtTopByDefault: false,
			inBackground: inBackground
		)
	}

	func handleNavigationPolicyRequest(_ event: ri_event) {
		let decision: ri_navigation_policy_decision
		if event.tab != 0,
		   !state.tabRuntime.intentionalClosingHandles.contains(event.tab),
		   event.tab == state.activePeekTabHandle {
			decision = RI_NAV_DECISION_ALLOW
		} else if event.tab != 0,
		          !state.tabRuntime.intentionalClosingHandles.contains(event.tab),
		          let itemID = state.tabRuntime.itemID(forHandle: event.tab),
		          let item = state.item(for: itemID) {
			let targetURL = event.url.map { String(cString: $0) } ?? ""
			let sourceVisibleURL = event.text.map { String(cString: $0) }
			if shouldRouteToPeekOnNavigationPolicy(
				targetURL: targetURL,
				sourceItem: item,
				sourceVisibleURL: sourceVisibleURL
			), openURLInPeek(url: targetURL, profileID: item.profileID, sourceItemID: item.id) {
				decision = RI_NAV_DECISION_OPEN_IN_PEEK
			} else {
				decision = RI_NAV_DECISION_ALLOW
			}
		} else {
			decision = RI_NAV_DECISION_CANCEL
		}
		let status = api.pointee.tab_respond_navigation_policy?(event.request_id, decision) ?? RI_UNSUPPORTED
		if status != RI_INVALID_HANDLE && status != RI_CANCELLED {
			report(status, operation: "respond to navigation policy")
		}
	}

	func commitNavigationURL(_ urlString: String, tabHandle: ri_handle, item: SidebarItemRecord) {
		guard !urlString.isEmpty else { return }
		if urlString == "about:blank" {
			let provisional = state.tabRuntime.provisionalURL(forHandle: tabHandle)
			let hasRealProvisional = provisional != nil && provisional != "about:blank"
			let hasRealExisting = (item.anchorURL.map { !$0.isEmpty && $0 != "about:blank" } ?? false)
				|| (item.currentURL.map { !$0.isEmpty && $0 != "about:blank" } ?? false)
			if hasRealProvisional || hasRealExisting {
				return
			}
		}
		state.tabRuntime.mutateRuntime(forItemID: item.id) { runtime in
			runtime.committedURL = urlString
			if runtime.provisionalURL == urlString || runtime.provisionalURL == "about:blank" {
				runtime.provisionalURL = nil
			}
		}
		if urlString != item.currentURL {
			do {
				let timestamp = now()
				try store.updateNavigation(itemID: item.id, currentURL: urlString, lastActiveAt: timestamp)
				state.updateItemInMemory(item.id) {
					$0.currentURL = urlString
					$0.lastActiveAt = timestamp
				}
				state.tabRuntime.mutateRuntime(forItemID: item.id) {
					$0.faviconRevision &+= 1
				}
				tabPreviewCache.remove(item.id)
				recordNavigationInMRU(for: item)
			} catch {
				reportStoreError(error, operation: "update navigation URL")
			}
		}
		updateUndockedDevToolsTitle(forTab: tabHandle, url: urlString)
	}

	private func handlePermissionCancelled(_ event: ri_event) {
		var changed = false
		if var peek = state.activePeek, event.tab == peek.handle {
			let before = peek.pendingPermissions.count
			peek.pendingPermissions.removeAll { $0.requestID == event.request_id }
			if peek.pendingPermissions.count != before {
				state.activePeek = peek
				changed = true
			}
		} else if let popupController = standalonePopupWindows[event.tab] {
			_ = popupController.removePermission(requestID: event.request_id)
			return
		} else if let itemID = state.tabRuntime.itemID(forHandle: event.tab) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				let before = runtime.pendingPermissions.count
				runtime.pendingPermissions.removeAll { $0.requestID == event.request_id }
				if runtime.pendingPermissions.count != before {
					changed = true
				}
			}
		}
		if changed {
			syncStageOverlays()
			refresh()
		}
	}

	func receive(_ event: ri_event) {
		if event.type == RI_PROFILE_READY {
			handleProfileReady(event)
			return
		}
		if extensionsController.handleEvent(event) {
			return
		}
		if event.type == RI_SITE_DATA_CLEARED {
			handleSiteDataCleared(event)
			return
		}
		if event.type == RI_HISTORY_CLEARED {
			handleHistoryCleared(event)
			return
		}
		if event.type == RI_PERMISSION_CANCELLED {
			handlePermissionCancelled(event)
			return
		}
		if event.type == RI_AUTH_REQUESTED {
			handleAuthRequested(event)
			return
		}
		if event.type == RI_AUTH_CANCELLED {
			handleAuthCancelled(event)
			return
		}
		if event.type == RI_JS_DIALOG_REQUESTED {
			handleJsDialogRequested(event)
			return
		}
		if event.type == RI_JS_DIALOG_CANCELLED {
			handleJsDialogCancelled(event)
			return
		}
		if event.type == RI_BEFOREUNLOAD_COMPLETED {
			handleBeforeUnloadCompleted(event)
			return
		}
		if event.type == RI_PIP_STATE_CHANGED {
			handlePictureInPictureStateChanged(event)
			return
		}
		if event.type == RI_PASSWORD_PROMPT_REQUESTED {
			handlePasswordPromptRequested(event)
			return
		}
		if event.type == RI_PASSWORD_PROMPT_CANCELLED {
			handlePasswordPromptCancelled(event)
			return
		}
		if event.type == RI_AUTOFILL_PROMPT_REQUESTED {
			handleAutofillPromptRequested(event)
			return
		}
		if event.type == RI_AUTOFILL_PROMPT_CANCELLED {
			handleAutofillPromptCancelled(event)
			return
		}
		if event.type == RI_NEW_TAB_REQUESTED {
			perform(.newTab)
			return
		}
		if event.type == RI_APP_REOPEN_REQUESTED || event.type == RI_NEW_WINDOW_REQUESTED {
			if showWindow {
				window.makeKeyAndOrderFront(nil)
				NSApp.activate(ignoringOtherApps: true)
			}
			return
		}
		if event.type == RI_OPEN_URL_REQUESTED {
			if showWindow {
				window.makeKeyAndOrderFront(nil)
				NSApp.activate(ignoringOtherApps: true)
			}
			if let rawURL = event.url.map({ String(cString: $0) })?.trimmingCharacters(in: .whitespacesAndNewlines),
			   !rawURL.isEmpty {
				openExternalURL(rawURL)
			}
			return
		}
		if event.type == RI_POPUP_CREATED {
			handlePopupCreated(event)
			return
		}
		if event.type == RI_NAVIGATION_POLICY_REQUESTED {
			handleNavigationPolicyRequest(event)
			return
		}
		if event.type == RI_CONTEXT_MENU_REQUESTED {
			handleContextMenu(event: event)
			return
		}
		if event.type == RI_SCRIPT_RESULT {
			let text = event.text.map { String(cString: $0) }
			scriptTracker.handleScriptResult(
				requestID: event.request_id,
				tabHandle: event.tab,
				code: event.code,
				text: text
			)
			return
		}
		if event.type == RI_DOWNLOAD_UPDATED {
			handleDownloadUpdated(event)
			return
		}
		if event.type == RI_DEVTOOLS_STATE_CHANGED {
			handleDevToolsStateChanged(event)
			return
		}
		if event.type == RI_DEVTOOLS_ACTIVATE_REQUESTED {
			handleDevToolsActivateRequested(event)
			return
		}
		if event.type == RI_FULLSCREEN_CHANGED {
			handleFullscreenChanged(event)
			return
		}
		if activeContextMenu?.tab == event.tab {
			if event.type == RI_NAVIGATION_STARTED ||
			   event.type == RI_NAVIGATION_COMMITTED ||
			   event.type == RI_RENDERER_TERMINATED ||
			   event.type == RI_CLOSE_REQUESTED {
				cancelContextMenu()
			}
		}

		if event.tab != 0 && event.tab == state.activePeekTabHandle {
			handlePeekEvent(event)
			return
		}
		if handleStandalonePopupEvent(event) {
			return
		}

		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab),
		      let currentItem = state.item(for: itemID) else {
			if event.type == RI_RENDERER_TERMINATED {
				_ = state.tabRuntime.consumeIntentionalClose(event.tab)
			}
			return
		}

		if event.type == RI_AUDIO_STATE_CHANGED {
			let audible = (event.boolean_flag != 0)
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			flags.isPlayingAudio = audible
			setTabExemption(flags, for: itemID)
			state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.isAudible = audible }
		}
		if event.type == RI_LOAD_PROGRESS_CHANGED {
			let raw = event.progress.isFinite ? event.progress : 0.0
			let clamped = min(1.0, max(0.0, raw))
			state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.loadProgress = clamped }
			if itemID == state.activeItem?.id {
				layout.sidebar.model.updateLoadProgressOnly(clamped)
			}
			if layout.usesPerPaneBezelProgress {
				if state.activeSplitMembers.contains(where: { $0.id == itemID }) {
					let paneLoadingStates = Dictionary(
						uniqueKeysWithValues: state.activeSplitMembers.map { member in
							(member.id, state.tabRuntime.runtime(forItemID: member.id)?.isLoading ?? false)
						}
					)
					layout.updateSplitPaneLoadingStates(paneLoadingStates, animated: true)
				}
			} else if itemID == state.activeItem?.id {
				let isLoading = state.tabRuntime.runtime(forItemID: itemID)?.isLoading ?? false
				layout.updateLoadingProgress(isLoading: isLoading, progress: clamped, animated: true)
			}
			return
		}
		if event.type == RI_THEME_COLOR_CHANGED {
			let resolvedColor = SDKBridge.themeColor(from: event)?.nsColor
			state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.pageThemeColor = resolvedColor }
			layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			return
		}
		if event.type == RI_ZOOM_CHANGED {
			if event.progress.isFinite && event.progress > 0 {
				state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.zoomFactor = event.progress }
				tabPreviewCache.remove(itemID)
				if itemID == state.activeItem?.id {
					scheduleActiveTabThumbnailCapture()
				}
			}
		}
		if event.type == RI_FIND_RESULT, let findData = event.find_result?.pointee {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				if runtime.findState.isVisible || !runtime.findState.query.isEmpty {
					runtime.findState.numberOfMatches = max(0, findData.number_of_matches)
					runtime.findState.activeMatchOrdinal = max(0, findData.active_match_ordinal)
					runtime.findState.isSearching = (findData.final_update == 0)
					runtime.findState.lastRequestID = findData.request_id
				}
			}
		}
		if event.type == RI_PERMISSION_REQUESTED {
			let origin = event.url.map { String(cString: $0) }
				?? event.text.map { String(cString: $0) }
				?? ""
			let prompt = PendingPermissionPrompt(
				requestID: event.request_id,
				tabHandle: event.tab,
				permissionType: event.code,
				origin: origin
			)
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				if !runtime.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
					runtime.pendingPermissions.append(prompt)
				}
			}
		}
		if event.type == RI_NAV_STATE_CHANGED {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.canGoBack = event.code & Int32(RI_NAV_CAN_GO_BACK) != 0
				runtime.canGoForward = event.code & Int32(RI_NAV_CAN_GO_FORWARD) != 0
				runtime.isLoading = event.code & Int32(RI_NAV_IS_LOADING) != 0
			}
		}
		if event.type == RI_NAVIGATION_STARTED {
			// Provisional navigation start: update live runtime only. Never persist
			// provisional URL to SQLite or record history until RI_NAVIGATION_COMMITTED.
			let startedURL = event.url.map { String(cString: $0) }
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.isLoading = true
				runtime.loadProgress = 0.0
				runtime.navigationGeneration &+= 1
				if let startedURL, !startedURL.isEmpty {
					let ignoreIntermediateBlank = (startedURL == "about:blank") && (
						(runtime.committedURL != nil && runtime.committedURL != "about:blank")
						|| (currentItem.effectiveURL != nil && currentItem.effectiveURL != "about:blank")
					)
					if !ignoreIntermediateBlank {
						runtime.provisionalURL = startedURL
					}
				}
				if !sdkBridge.hasNavigationLifecycleAPI && !runtime.hasObservedExplicitNavigationLifecycle {
					runtime.securityInfo = nil
					runtime.pendingPermissions.removeAll()
					if let startedURL,
					   !startedURL.isEmpty,
					   startedURL != "about:blank",
					   runtime.observedPageTitle?.url != startedURL {
						runtime.observedPageTitle = nil
					}
				}
			}
			cancelBackgroundThumbnailCapture(forTab: event.tab)
			if !sdkBridge.hasNavigationLifecycleAPI {
				scriptTracker.cancelRequests(forTabHandle: event.tab)
			}
			tabSleepManager.cancelProbe(for: itemID)
			recoveryMonitor.handleNavigationStarted(itemID: itemID)
			if let startedURL, !startedURL.isEmpty, startedURL != "about:blank" {
				requestCachedFavicon(for: itemID, profileID: currentItem.profileID, url: startedURL)
			}
		}
		if event.type == RI_NAVIGATION_COMMITTED {
			let navData = SDKBridge.navigationData(from: event)
			let committedURL = event.url.map { String(cString: $0) } ?? ""
			let isSameDocument = navData?.isSameDocument ?? false
			let isErrorPage = navData?.isErrorPage ?? (event.code != 0)
			let netErrorCode = navData?.netErrorCode ?? event.code
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.hasObservedExplicitNavigationLifecycle = true
				runtime.navigationGeneration &+= 1
				if let epoch = navData?.documentEpoch, epoch != 0 {
					runtime.documentEpoch = epoch
				}
				if !isSameDocument {
					runtime.securityInfo = nil
					runtime.pendingPermissions.removeAll()
					if !committedURL.isEmpty && runtime.observedPageTitle?.url != committedURL {
						runtime.observedPageTitle = nil
					}
				}
				if isErrorPage {
					runtime.observedPageTitle = nil
				}
				if runtime.provisionalURL == committedURL || !isSameDocument {
					runtime.provisionalURL = nil
				}
			}
			if !isSameDocument {
				cancelQueuedPromptsForNavigation(tabHandle: event.tab)
				cancelBackgroundThumbnailCapture(forTab: event.tab)
				scriptTracker.cancelRequests(forTabHandle: event.tab)
				tabSleepManager.cancelProbe(for: itemID)
			}
			if !committedURL.isEmpty {
				commitNavigationURL(committedURL, tabHandle: event.tab, item: currentItem)
			}
			let refreshedItem = state.item(for: itemID) ?? currentItem
			if !isErrorPage && netErrorCode == 0 {
				recordNavigationInMRU(for: refreshedItem)
				if Self.shouldRecordHistoryURL(committedURL) {
					historySyncGeneration &+= 1
					historyViewModel.notifyHistoryMutated(profileID: refreshedItem.profileID)
				}
				if itemID == state.activeItem?.id {
					scheduleActiveTabThumbnailCapture()
				}
			}
			if let effective = refreshedItem.effectiveURL {
				requestCachedFavicon(for: itemID, profileID: refreshedItem.profileID, url: effective)
			}
			if itemID == state.activeItem?.id && !isSameDocument {
				syncExtensionsForActiveContext(forceRefresh: true)
			}
		}
		if event.type == RI_NAVIGATION_ABORTED {
			let abortedURL = event.url.map { String(cString: $0) } ?? ""
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.hasObservedExplicitNavigationLifecycle = true
				let matchesProvisional = abortedURL.isEmpty || runtime.provisionalURL == abortedURL
				if matchesProvisional {
					runtime.provisionalURL = nil
					runtime.isLoading = false
					runtime.loadProgress = 0.0
				}
			}
			// Never overwrite committed URL, observedPageTitle, or committed error state on abort.
		}
		if event.type == RI_NAVIGATION_FINISHED || event.type == RI_RENDERER_TERMINATED {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.securityInfo = nil
				runtime.isLoading = false
				runtime.loadProgress = 0.0
				if event.type == RI_NAVIGATION_FINISHED {
					let finishedURL = event.url.map { String(cString: $0) } ?? ""
					if finishedURL.isEmpty || runtime.provisionalURL == finishedURL {
						runtime.provisionalURL = nil
					}
				}
			}
		}
		if event.type == RI_NAVIGATION_FINISHED && sdkBridge.hasThemeColorAPI {
			let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
			if status == RI_OK {
				let resolvedColor = queried?.nsColor
				state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.pageThemeColor = resolvedColor }
				layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			}
		}
		if event.type == RI_RENDERER_TERMINATED {
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			if flags.isPlayingAudio || flags.isPictureInPicture {
				flags.isPlayingAudio = false
				flags.isPictureInPicture = false
				setTabExemption(flags, for: itemID)
			}
			cancelWebPlatformState(forTabHandle: event.tab)
			state.tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
				runtime.isAudible = false
				runtime.isPictureInPicture = false
				runtime.pendingPermissions.removeAll()
				runtime.pendingCredentialPrompts.removeAll()
				runtime.observedPageTitle = nil
				runtime.provisionalURL = nil
				runtime.pageThemeColor = nil
				runtime.backgroundThumbnailCaptureRequestID = nil
			}
			layout.stage.setPageThemeColor(nil, for: itemID)
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			sdkBridge.cancelPendingCaptures(forTab: event.tab)
			tabSleepManager.cancelProbe(for: itemID)
			let wasIntentionalClose = state.tabRuntime.consumeIntentionalClose(event.tab)
			if !wasIntentionalClose &&
			   event.code != Int32(RI_RENDERER_EXIT_NORMAL.rawValue) {
				recoveryMonitor.markCrashed(itemID: itemID, reasonCode: event.code)
			}
		}
		if event.type == RI_RENDERER_UNRESPONSIVE {
			recoveryMonitor.markUnresponsive(itemID: itemID)
		}
		if event.type == RI_RENDERER_RESPONSIVE {
			recoveryMonitor.markResponsive(itemID: itemID)
		}
		if event.type == RI_FAVICON_CHANGED {
			guard SDKBridge.eventHasFaviconFields(event) else { return }
			let runtime = state.tabRuntime.runtime(forItemID: itemID)
			let pageURL = SDKBridge.faviconPageURL(from: event)
				?? runtime?.committedURL
				?? currentItem.effectiveURL
				?? ""
			let iconURL = event.url.map { String(cString: $0) }
			let favStore = state.profileRuntime.faviconStore(forProfileID: currentItem.profileID)
			if let bytes = event.favicon_png, event.favicon_png_size > 0 {
				let data = Data(bytes: bytes, count: event.favicon_png_size)
				let image = favStore?.ingest(data, pageURL: pageURL, iconURL: iconURL) ?? NSImage(data: data)
				state.tabRuntime.mutateRuntime(forItemID: itemID) {
					$0.faviconRevision &+= 1
					$0.liveFavicon = image
				}
				tabSwitcherController.updateFavicon(image, for: itemID)
				if let anchorURL = currentItem.anchorURL,
				   !anchorURL.isEmpty,
				   anchorURL != pageURL,
				   let anchorOrigin = FaviconStore.originKey(for: anchorURL),
				   anchorOrigin == FaviconStore.originKey(for: pageURL) {
					favStore?.associate(pageURL: anchorURL, withIconFrom: pageURL)
					if let image,
					   let anchorKey = FaviconStore.canonicalURL(anchorURL),
					   currentItem.profileID == state.activeSpace?.profileID {
						setActiveOmnibarFavicon(image, for: anchorKey)
					}
				}
				if let image,
				   let key = FaviconStore.canonicalURL(pageURL),
				   currentItem.profileID == state.activeSpace?.profileID {
					setActiveOmnibarFavicon(image, for: key)
				}
			} else {
				// Empty RI_FAVICON_CHANGED is emitted on DidStartNavigation; clear only
				// the live tab's slot without evicting the URL from FaviconStore.
				state.tabRuntime.mutateRuntime(forItemID: itemID) {
					$0.faviconRevision &+= 1
					$0.liveFavicon = nil
				}
			}
		}
		if event.type == RI_TITLE_CHANGED, let text = event.text {
			let newTitle = String(cString: text)
			let rawEventURL = event.url.map { String(cString: $0) }
			let hasEventURLField = (rawEventURL != nil)
			let eventURL = rawEventURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let isNonBlankEventURL = !eventURL.isEmpty && eventURL != "about:blank"
			let provisionalURL = state.tabRuntime.provisionalURL(forHandle: event.tab)
			let matchesCurrentNavigation: Bool = {
				guard !eventURL.isEmpty else { return false }
				if eventURL == currentItem.currentURL || eventURL == provisionalURL {
					return true
				}
				return eventURL == "about:blank"
					&& currentItem.currentURL == nil
					&& (currentItem.anchorURL == nil || currentItem.anchorURL == "about:blank")
			}()
			let shouldUpdateItemTitle: Bool
			if hasEventURLField {
				if eventURL.isEmpty {
					shouldUpdateItemTitle = currentItem.currentURL != nil || currentItem.anchorURL == nil
				} else {
					shouldUpdateItemTitle = isNonBlankEventURL || matchesCurrentNavigation
				}
			} else {
				shouldUpdateItemTitle = true
			}

			if shouldUpdateItemTitle, newTitle != currentItem.title {
				do {
					let timestamp = now()
					try store.updateNavigation(
						itemID: itemID,
						currentURL: currentItem.currentURL,
						title: newTitle,
						lastActiveAt: timestamp
					)
					state.updateItemInMemory(itemID) {
						$0.title = newTitle
						$0.lastActiveAt = timestamp
					}
				} catch {
					reportStoreError(error, operation: "update navigation title")
				}
			}

			let historyTitleURL: String?
			if hasEventURLField {
				historyTitleURL = eventURL.isEmpty ? nil : eventURL
			} else {
				historyTitleURL = currentItem.currentURL
			}
			if !newTitle.isEmpty, let pageURL = historyTitleURL, Self.shouldRecordHistoryURL(pageURL) {
				state.tabRuntime.mutateRuntime(forItemID: itemID) {
					$0.observedPageTitle = ObservedPageTitle(url: pageURL, title: newTitle)
				}
				historySyncGeneration &+= 1
				historyViewModel.updateTitleInStream(newTitle, forURL: pageURL, profileID: currentItem.profileID)
			}
		}
		if event.type == RI_NAVIGATION_FINISHED {
			let runtime = state.tabRuntime.runtime(forItemID: itemID)
			let useLegacyFinishCommit = !sdkBridge.hasNavigationLifecycleAPI
				&& !(runtime?.hasObservedExplicitNavigationLifecycle ?? false)
			if useLegacyFinishCommit, event.code != -3, let url = event.url {
				commitNavigationURL(String(cString: url), tabHandle: event.tab, item: currentItem)
			}
			let refreshedItem = state.item(for: itemID) ?? currentItem
			if event.code == 0 {
				recordNavigationInMRU(for: refreshedItem)
				if itemID == state.activeItem?.id {
					scheduleActiveTabThumbnailCapture()
				}
				if useLegacyFinishCommit {
					let visitedURL = event.url.map { String(cString: $0) } ?? refreshedItem.currentURL ?? ""
					if Self.shouldRecordHistoryURL(visitedURL) {
						historySyncGeneration &+= 1
						historyViewModel.notifyHistoryMutated(profileID: refreshedItem.profileID)
					}
				}
			} else if useLegacyFinishCommit {
				state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.observedPageTitle = nil }
			}
			if let effective = refreshedItem.effectiveURL {
				requestCachedFavicon(for: itemID, profileID: refreshedItem.profileID, url: effective)
			}
		}
		if event.type == RI_NAVIGATION_FINISHED, let scroll = state.tabRuntime.pendingScrollRestoreByItemID[itemID] {
			let finishedURL = event.url.map { String(cString: $0) }
			let expectedURL = state.tabRuntime.provisionalURL(forHandle: event.tab)
				?? state.item(for: itemID)?.effectiveURL
				?? ""
			let isIntermediateBlank = (finishedURL == "about:blank" && !expectedURL.isEmpty && expectedURL != "about:blank")
			if !isIntermediateBlank {
				state.tabRuntime.pendingScrollRestoreByItemID.removeValue(forKey: itemID)
				restoreScrollPosition(scroll, tabHandle: event.tab, itemID: itemID)
				do {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
					state.updateItemInMemory(itemID) {
						$0.isSleeping = false
						$0.savedScrollX = nil
						$0.savedScrollY = nil
					}
				} catch {
					reportStoreError(error, operation: "clear saved scroll position after wake")
				}
			}
		}
		if event.type == RI_CLOSE_REQUESTED {
			closeItem(itemID)
			return
		}
		refresh()
	}

	static func scrollRestoreScript(for scroll: SavedScrollPosition) -> String? {
		guard scroll.x.isFinite && scroll.y.isFinite else { return nil }
		let x = max(0, scroll.x)
		let y = max(0, scroll.y)
		return "window.scrollTo(\(x), \(y));"
	}

	func handleDownloadUpdated(_ event: ri_event) {
		guard let dl = event.download?.pointee else { return }
		let targetPath = dl.target_path.map { String(cString: $0) } ?? ""
		let mimeType = dl.mime_type.map { String(cString: $0) } ?? ""
		let rawFileName = dl.file_name.map { String(cString: $0) } ?? ""
		let rawSourceURL = event.url.map { String(cString: $0) } ?? ""
		let mappedState: DownloadState
		switch dl.state {
		case RI_DOWNLOAD_IN_PROGRESS:
			mappedState = .inProgress
		case RI_DOWNLOAD_COMPLETED:
			mappedState = .completed
		case RI_DOWNLOAD_CANCELLED:
			mappedState = .cancelled
		default:
			mappedState = .failed
		}
		if state.streams.removedSDKDownloadIDs.contains(dl.download_id) {
			if mappedState != .inProgress {
				state.streams.finishRemovedSDKDownload(dl.download_id)
			}
			return
		}
		let isPaused = (event.boolean_flag != 0)
		let tabItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) ?? tabItem?.profileID else {
			return
		}

		let timestamp = now()
		let existingID = state.streams.downloadRecordIDsBySDKID[dl.download_id]
		let existingRecord = existingID.flatMap { id in
			state.streams.pendingThrottledDownloads[id]?.record
				?? state.streams.downloads.first(where: { $0.id == id })
		}
		let fallbackName = (targetPath as NSString).lastPathComponent
		let resolvedFileName: String
		if !rawFileName.isEmpty {
			resolvedFileName = rawFileName
		} else if !fallbackName.isEmpty {
			resolvedFileName = fallbackName
		} else if let existingName = existingRecord?.fileName, !existingName.isEmpty {
			resolvedFileName = existingName
		} else {
			resolvedFileName = "Download"
		}

		let resolvedSourceURL = !rawSourceURL.isEmpty ? rawSourceURL : (existingRecord?.sourceURL ?? "")

		let record = DownloadRecord(
			id: existingID ?? UUID(),
			sdkDownloadID: dl.download_id,
			profileID: profileID,
			fileName: resolvedFileName,
			targetPath: targetPath,
			mimeType: mimeType,
			sourceURL: resolvedSourceURL,
			receivedBytes: max(0, dl.received_bytes),
			totalBytes: dl.total_bytes,
			state: mappedState,
			isPaused: isPaused,
			startedAt: existingRecord?.startedAt ?? timestamp,
			updatedAt: timestamp
		)

		state.streams.downloadRecordIDsBySDKID[dl.download_id] = record.id
		state.streams.downloadProfileIDsByRecordID[record.id] = profileID

		let associatedTabID: UUID?
		if mappedState == .inProgress {
			if let tabItem {
				state.streams.downloadTabItemIDsByRecordID[record.id] = tabItem.id
			}
			state.streams.dismissedStackDownloadIDs.remove(record.id)
			associatedTabID = tabItem?.id ?? state.streams.downloadTabItemIDsByRecordID[record.id]
		} else {
			let storedTabID = state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: record.id)
			associatedTabID = tabItem?.id ?? storedTabID
		}

		let isStateOrMetadataTransition: Bool = {
			guard let existingRecord else { return true }
			if mappedState != .inProgress { return true }
			if existingRecord.state != mappedState || existingRecord.isPaused != isPaused {
				return true
			}
			if existingRecord.targetPath != targetPath
				|| existingRecord.fileName != resolvedFileName
				|| existingRecord.sourceURL != resolvedSourceURL {
				return true
			}
			if existingRecord.totalBytes <= 0 && dl.total_bytes > 0 {
				return true
			}
			return false
		}()

		let lastFlush = state.streams.lastDownloadFlushAtByRecordID[record.id]
		let elapsedSinceFlush = lastFlush.map { timestamp.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
		let shouldFlushNow = isStateOrMetadataTransition
			|| elapsedSinceFlush >= Self.downloadProgressThrottleInterval

		guard shouldFlushNow else {
			state.streams.pendingThrottledDownloads[record.id] = WorkspaceStreamsState.PendingThrottledDownload(
				record: record,
				associatedTabID: associatedTabID
			)
			scheduleDownloadFlushTimerIfNeeded()
			return
		}

		state.streams.pendingThrottledDownloads.removeValue(forKey: record.id)
		if mappedState == .inProgress {
			state.streams.lastDownloadFlushAtByRecordID[record.id] = timestamp
		} else {
			state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: record.id)
		}
		if state.streams.pendingThrottledDownloads.isEmpty {
			downloadFlushTimer?.invalidate()
			downloadFlushTimer = nil
		}

		do {
			try store.upsertDownload(record)
		} catch {
			reportStoreError(error, operation: "upsert download")
			return
		}

		state.streams.applyIncrementalDownloadUpdate(record)
		if let associatedTabID {
			syncDownloadExemption(forTabItemID: associatedTabID)
		}
		// Stream-only UI update: never invalidates structural sidebar caches.
		refreshDownloadsStream()
	}

	private func scheduleDownloadFlushTimerIfNeeded() {
		guard downloadFlushTimer?.isValid != true else { return }
		let timer = Timer.scheduledTimer(
			withTimeInterval: Self.downloadProgressThrottleInterval,
			repeats: false
		) { [weak self] _ in
			self?.flushPendingDownloadUpdates(performRefresh: true)
		}
		timer.tolerance = 0.05
		downloadFlushTimer = timer
	}

	func flushPendingDownloadUpdates(performRefresh: Bool = true) {
		downloadFlushTimer?.invalidate()
		downloadFlushTimer = nil
		guard !state.streams.pendingThrottledDownloads.isEmpty else { return }
		let pending = state.streams.pendingThrottledDownloads
		state.streams.pendingThrottledDownloads.removeAll()

		var flushedAny = false
		let flushTimestamp = now()
		for (recordID, entry) in pending.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
			do {
				try store.upsertDownload(entry.record)
				flushedAny = true
				if entry.record.state == .inProgress {
					state.streams.lastDownloadFlushAtByRecordID[recordID] = flushTimestamp
				} else {
					state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: recordID)
				}
				state.streams.applyIncrementalDownloadUpdate(entry.record)
				if let tabID = entry.associatedTabID {
					syncDownloadExemption(forTabItemID: tabID)
				}
			} catch {
				reportStoreError(error, operation: "flush throttled download")
			}
		}
		if performRefresh && flushedAny {
			refreshDownloadsStream()
		}
	}

	func restoreScrollPosition(_ scroll: SavedScrollPosition, tabHandle: ri_handle, itemID: UUID) {
		guard let script = Self.scrollRestoreScript(for: scroll) else { return }
		_ = evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script
		) { _ in }
	}

	func requestCachedFavicon(for itemID: UUID, profileID: UUID, url: String) {
		guard !url.isEmpty, url != "about:blank",
		      let favicons = state.profileRuntime.faviconStore(forProfileID: profileID),
		      let key = FaviconStore.canonicalURL(url) else { return }
		if favicons.image(forPageURL: key) != nil {
			return
		}
		let revision = state.tabRuntime.runtime(forItemID: itemID)?.faviconRevision
		favicons.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
			guard let self, image != nil,
			      self.state.tabRuntime.runtime(forItemID: itemID)?.faviconRevision == revision,
			      let current = self.state.item(for: itemID),
			      current.profileID == profileID,
			      FaviconStore.canonicalURL(self.state.effectiveDisplayURL(for: current)) == key else { return }
			self.refresh()
		}
	}

	func hydrateDormantFavicons(for profileID: UUID) {
		guard let favStore = state.profileRuntime.faviconStore(forProfileID: profileID) else { return }
		let candidates = state.snapshot.items.filter {
			$0.profileID == profileID && $0.kind == .tab
		}
		var updatedSync = false
		var isBatching = true
		var requestedKeys = Set<String>()
		for item in candidates {
			guard let pageURL = item.effectiveURL,
			      !pageURL.isEmpty,
			      pageURL != "about:blank",
			      let key = FaviconStore.canonicalURL(pageURL),
			      requestedKeys.insert(key).inserted else { continue }
			if favStore.image(forPageURL: key) != nil {
				continue
			}
			favStore.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
				guard let self, image != nil else { return }
				if isBatching {
					updatedSync = true
				} else {
					self.refresh()
				}
			}
		}
		isBatching = false
		if updatedSync {
			refresh()
		}
	}

	func evaluateJavaScript(
		tabHandle: ri_handle,
		itemID: UUID? = nil,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> (requestID: UInt64, status: ri_status) {
		guard let evaluate = api.pointee.tab_evaluate_javascript else {
			return (0, RI_UNSUPPORTED)
		}
		let requestID = scriptTracker.allocateRequestID()
		scriptTracker.register(
			requestID: requestID,
			itemID: itemID,
			tabHandle: tabHandle,
			completion: completion
		)
		let status = script.withCString { evaluate(tabHandle, requestID, $0) }
		if status != RI_OK {
			scriptTracker.failPendingIfPresent(requestID: requestID, code: Int32(status.rawValue))
		}
		return (requestID, status)
	}

	func openExternalURL(_ urlString: String) {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let targetSpace = state.activeSpace ?? state.snapshot.spaces.first else { return }
		let profileID = targetSpace.profileID
		guard state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			state.profileRuntime.mutateSession(profileID) { $0.pendingOpenURLs.append(trimmed) }
			openProfileIfNeeded(profileID)
			return
		}
		if let crxPath = Self.localCrxFilePath(from: trimmed) {
			_ = installCrxExtension(at: crxPath)
			return
		}
		var handle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
		report(status, operation: "open external URL")
		guard status == RI_OK, handle != 0 else { return }
		_ = insertTodayTab(
			handle: handle,
			profileID: profileID,
			sourceItem: nil,
			url: trimmed,
			title: trimmed,
			insertAtTopByDefault: true,
			inBackground: false
		)
	}

	static func shouldRecordHistoryURL(_ rawURL: String) -> Bool {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased() else {
			return false
		}
		if scheme == "http" || scheme == "https" {
			return !(components.host ?? "").isEmpty
		}
		return scheme == "file"
	}
}
