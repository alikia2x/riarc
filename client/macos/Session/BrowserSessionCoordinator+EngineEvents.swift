import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Favicon & Profile Subsystems Forwarding

	func faviconCacheDirectories(forProfileID profileID: UUID) -> (diskCache: URL?, chromiumProfile: URL?) {
		faviconService.faviconCacheDirectories(forProfileID: profileID)
	}

	@discardableResult
	func ensureFaviconStore(forProfileID profileID: UUID, profileHandle: ri_handle = 0) -> FaviconStore {
		faviconService.ensureFaviconStore(forProfileID: profileID, profileHandle: profileHandle)
	}

	func preloadStartupFaviconsFromDisk(for profileIDs: [UUID]) {
		_ = faviconService.preloadSynchronously(forProfileIDs: profileIDs)
	}

	func attachReadyProfileSubsystems(profileID: UUID, profileHandle: ri_handle) {
		_ = faviconService.ensureFaviconStore(forProfileID: profileID, profileHandle: profileHandle)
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

	func handleProfileReady(_ rawEvent: ri_event) {
		var copy = rawEvent
		withUnsafePointer(to: &copy) { ptr in
			guard let event = EngineEvent(
				rawEventPtr: ptr,
				hasExtendedContextMenuFields: sdkBridge.hasSavePageAPI
			) else { return }
			handleProfileReady(event)
		}
	}

	func handleProfileReady(_ event: EngineEvent) {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return }
		guard event.code == Int32(RI_OK.rawValue) else {
			extensionsController.cancelPrompts(forProfileHandle: EngineProfileHandle(rawValue: event.profile))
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
			if status == RI_OK, handle != 0,
			   insertTodayTab(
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
		if drainPendingExternalRoutes(forProfileID: profileID, profileHandle: event.profile) {
			openedQueuedURL = true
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
				profileHandle: EngineProfileHandle(rawValue: event.profile),
				tabHandle: .invalid
			)
		}
	}

	func handlePopupCreated(_ event: EngineEvent) {
		guard event.relatedTab != 0 else { return }
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) ?? state.activeSpace?.profileID else {
			closeUncommittedHandle(event.relatedTab, operation: "close popup with unknown profile")
			return
		}
		let sourceItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		let rawURL = event.url ?? ""
		let title = (rawURL.isEmpty || rawURL == "about:blank") ? "" : rawURL
		if event.code == 2 {
			_ = presentStandalonePopupWindow(
				handle: event.relatedTab,
				profileID: profileID,
				urlString: rawURL,
				title: title
			)
			return
		}
		if splitAndPeekController.shouldRouteToLittleArcOnOptionClick(
			targetURL: rawURL,
			modifierFlags: currentModifierFlagsProvider()
		) {
			closeUncommittedHandle(event.relatedTab, operation: "close transient popup routed to little arc")
			_ = openLittleArc(
				urlString: rawURL,
				preferredProfileID: profileID,
				preferredSpaceID: sourceItem?.spaceID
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
				handle: event.relatedTab,
				profileID: profileID,
				sourceItemID: sourceItem?.id,
				url: rawURL,
				title: title
			)
			return
		}
		let inBackground = event.booleanFlag != 0 || event.code == 1
		_ = insertTodayTab(
			handle: event.relatedTab,
			profileID: profileID,
			sourceItem: sourceItem,
			url: rawURL.isEmpty ? nil : rawURL,
			title: title,
			insertAtTopByDefault: false,
			inBackground: inBackground
		)
	}

	func handleNavigationPolicyRequest(_ event: EngineEvent) {
		let decision: ri_navigation_policy_decision
		if event.tab != 0,
		   !tabLifecycleService.isIntentionalClosing(event.tab),
		   (event.tab == state.activePeekTabHandle || isLittleArcTabHandle(event.tab)) {
			decision = RI_NAV_DECISION_ALLOW
		} else if event.tab != 0,
		          !tabLifecycleService.isIntentionalClosing(event.tab),
		          let itemID = state.tabRuntime.itemID(forHandle: event.tab),
		          let item = state.item(for: itemID) {
			let targetURL = event.url ?? ""
			if splitAndPeekController.shouldRouteToLittleArcOnOptionClick(
				targetURL: targetURL,
				modifierFlags: currentModifierFlagsProvider()
			), openLittleArc(
				urlString: targetURL,
				preferredProfileID: item.profileID,
				preferredSpaceID: item.spaceID
			) != nil {
				decision = RI_NAV_DECISION_CANCEL
			} else if shouldRouteToPeekOnNavigationPolicy(
				targetURL: targetURL,
				sourceItem: item,
				sourceVisibleURL: event.text
			), openURLInPeek(url: targetURL, profileID: item.profileID, sourceItemID: item.id) {
				decision = RI_NAV_DECISION_OPEN_IN_PEEK
			} else {
				decision = RI_NAV_DECISION_ALLOW
			}
		} else {
			decision = RI_NAV_DECISION_CANCEL
		}
		let status = api.pointee.tab_respond_navigation_policy?(event.requestID, decision) ?? RI_UNSUPPORTED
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
			if hasRealProvisional || hasRealExisting { return }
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
				state.tabRuntime.mutateRuntime(forItemID: item.id) { $0.faviconRevision &+= 1 }
				tabPreviewCache.remove(item.id)
				recordNavigationInMRU(for: item)
			} catch {
				reportStoreError(error, operation: "update navigation URL")
			}
		}
		updateUndockedDevToolsTitle(forTab: tabHandle, url: urlString)
	}

	private func handlePermissionCancelled(_ event: EngineEvent) {
		var changed = false
		if var peek = state.activePeek, event.tab == peek.handle {
			let before = peek.pendingPermissions.count
			peek.pendingPermissions.removeAll { $0.requestID == event.requestID }
			if peek.pendingPermissions.count != before {
				state.activePeek = peek
				changed = true
			}
		} else if handleLittleArcPermissionCancelled(event) {
			return
		} else if let popupController = standalonePopupWindows[event.tab] {
			_ = popupController.removePermission(requestID: event.requestID)
			return
		} else if let itemID = state.tabRuntime.itemID(forHandle: event.tab) {
			changed = tabLifecycleService.removePermission(itemID: itemID, requestID: event.requestID)
		}
		if changed {
			syncStageOverlays()
			refresh()
		}
	}

	// MARK: - Typed EngineEvent Dispatch

	func receive(_ rawEvent: ri_event) {
		var copy = rawEvent
		withUnsafePointer(to: &copy) { ptr in
			appCore.engineGateway.receiveRawEvent(ptr)
		}
	}

	func receive(_ event: EngineEvent) {
		if event.type == RI_PROFILE_READY {
			handleProfileReady(event)
			return
		}
		if extensionsController.handleEvent(event) {
			return
		}

		// 1. Process, profile, modal, download, DevTools, and fullscreen events.
		switch event.type {
		case RI_SITE_DATA_CLEARED:
			handleSiteDataCleared(event)
			return
		case RI_HISTORY_CLEARED:
			handleHistoryCleared(event)
			return
		case RI_PERMISSION_CANCELLED:
			handlePermissionCancelled(event)
			return
		case RI_AUTH_REQUESTED:
			handleAuthRequested(event)
			return
		case RI_AUTH_CANCELLED:
			handleAuthCancelled(event)
			return
		case RI_JS_DIALOG_REQUESTED:
			handleJsDialogRequested(event)
			return
		case RI_JS_DIALOG_CANCELLED:
			handleJsDialogCancelled(event)
			return
		case RI_COLOR_CHOOSER_REQUESTED:
			handleColorChooserRequested(event)
			return
		case RI_COLOR_CHOOSER_CANCELLED:
			handleColorChooserCancelled(event)
			return
		case RI_BEFOREUNLOAD_COMPLETED:
			handleBeforeUnloadCompleted(event)
			return
		case RI_PIP_STATE_CHANGED:
			handlePictureInPictureStateChanged(event)
			return
		case RI_PASSWORD_PROMPT_REQUESTED:
			handlePasswordPromptRequested(event)
			return
		case RI_PASSWORD_PROMPT_CANCELLED:
			handlePasswordPromptCancelled(event)
			return
		case RI_AUTOFILL_PROMPT_REQUESTED:
			handleAutofillPromptRequested(event)
			return
		case RI_AUTOFILL_PROMPT_CANCELLED:
			handleAutofillPromptCancelled(event)
			return
		case RI_NEW_TAB_REQUESTED:
			perform(.newTab)
			return
		case RI_APP_REOPEN_REQUESTED, RI_NEW_WINDOW_REQUESTED:
			if showWindow {
				window.makeKeyAndOrderFront(nil)
				NSApp.activate(ignoringOtherApps: true)
			}
			return
		case RI_OPEN_URL_REQUESTED:
			if let rawURL = event.url?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty {
				openExternalURL(rawURL)
			} else if showWindow {
				window.makeKeyAndOrderFront(nil)
				NSApp.activate(ignoringOtherApps: true)
			}
			return
		case RI_POPUP_CREATED:
			handlePopupCreated(event)
			return
		case RI_NAVIGATION_POLICY_REQUESTED:
			handleNavigationPolicyRequest(event)
			return
		case RI_CONTEXT_MENU_REQUESTED:
			handleContextMenu(event: event)
			return
		case RI_SCRIPT_RESULT:
			scriptTracker.handleScriptResult(
				requestID: event.requestID,
				tabHandle: event.tab,
				code: event.code,
				text: event.text
			)
			return
		case RI_DOWNLOAD_UPDATED:
			handleDownloadUpdated(event)
			return
		case RI_DEVTOOLS_STATE_CHANGED:
			handleDevToolsStateChanged(event)
			return
		case RI_DEVTOOLS_ACTIVATE_REQUESTED:
			handleDevToolsActivateRequested(event)
			return
		case RI_FULLSCREEN_CHANGED:
			handleFullscreenChanged(event)
			return
		default:
			break
		}

		if activeContextMenu?.tab == event.tab {
			switch event.type {
			case RI_NAVIGATION_STARTED, RI_NAVIGATION_COMMITTED, RI_RENDERER_TERMINATED, RI_CLOSE_REQUESTED:
				cancelContextMenu()
			default:
				break
			}
		}

		// 2. Auxiliary surface routing (Peek, Little Arc, Standalone Popup).
		let isAuxiliarySurfaceTab = event.tab != 0
			&& (event.tab == state.activePeekTabHandle
				|| isLittleArcTabHandle(event.tab)
				|| standalonePopupWindows[event.tab] != nil)
		if isAuxiliarySurfaceTab {
			switch event.type {
			case RI_NAVIGATION_COMMITTED:
				if event.navigation?.isSameDocument != true {
					cancelQueuedPromptsForNavigation(tabHandle: event.tab)
				}
			case RI_RENDERER_TERMINATED, RI_CLOSE_REQUESTED:
				cancelWebPlatformState(forTabHandle: event.tab)
			default:
				break
			}
		}

		if event.tab != 0 && event.tab == state.activePeekTabHandle {
			handlePeekEvent(event)
			return
		}
		if handleLittleArcEvent(event) || handleStandalonePopupEvent(event) {
			return
		}

		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab),
		      let currentItem = state.item(for: itemID) else {
			if event.type == RI_RENDERER_TERMINATED {
				_ = tabLifecycleService.consumeIntentionalClose(event.tab)
			}
			return
		}

		// 3. Regular workspace tab events via typed switch.
		if handleWorkspaceTabEvent(event, itemID: itemID, currentItem: currentItem) {
			refresh()
		}
	}

	/// Reduces a regular workspace tab event into `TabLifecycleService` / `FaviconService`
	/// and returns `true` when a full `refresh()` should follow.
	private func handleWorkspaceTabEvent(
		_ event: EngineEvent,
		itemID: UUID,
		currentItem: SidebarItemRecord
	) -> Bool {
		switch event.type {
		case RI_AUDIO_STATE_CHANGED:
			tabLifecycleService.applyAudioStateChanged(itemID: itemID, audible: event.booleanFlag != 0)
			return true

		case RI_LOAD_PROGRESS_CHANGED:
			let clamped = tabLifecycleService.applyLoadProgressChanged(itemID: itemID, rawProgress: event.progress)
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
			return false

		case RI_THEME_COLOR_CHANGED:
			let resolvedColor = event.themeColor?.nsColor
			tabLifecycleService.applyThemeColorChanged(itemID: itemID, color: resolvedColor)
			layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			return false

		case RI_ZOOM_CHANGED:
			if tabLifecycleService.applyZoomChanged(itemID: itemID, factor: event.progress),
			   itemID == state.activeItem?.id {
				scheduleActiveTabThumbnailCapture()
			}
			return true

		case RI_FIND_RESULT:
			if let findData = event.findResult {
				tabLifecycleService.applyFindResult(itemID: itemID, data: findData)
			}
			return true

		case RI_PERMISSION_REQUESTED:
			tabLifecycleService.applyPermissionRequested(itemID: itemID, event: event)
			return true

		case RI_NAV_STATE_CHANGED:
			tabLifecycleService.applyNavStateChanged(itemID: itemID, code: event.code)
			return true

		case RI_NAVIGATION_STARTED:
			cancelBackgroundThumbnailCapture(forTab: event.tab)
			tabLifecycleService.applyNavigationStarted(
				itemID: itemID,
				handle: event.tab,
				startedURL: event.url,
				currentItem: currentItem
			)
			if let startedURL = event.url, !startedURL.isEmpty, startedURL != "about:blank" {
				requestCachedFavicon(for: itemID, profileID: currentItem.profileID, url: startedURL)
			}
			return true

		case RI_NAVIGATION_COMMITTED:
			let outcome = tabLifecycleService.applyNavigationCommitted(
				itemID: itemID,
				handle: event.tab,
				event: event
			)
			if !outcome.isSameDocument {
				cancelQueuedPromptsForNavigation(tabHandle: event.tab)
				cancelBackgroundThumbnailCapture(forTab: event.tab)
			}
			if !outcome.committedURL.isEmpty {
				commitNavigationURL(outcome.committedURL, tabHandle: event.tab, item: currentItem)
			}
			let refreshedItem = state.item(for: itemID) ?? currentItem
			if !outcome.isErrorPage && outcome.netErrorCode == 0 {
				recordNavigationInMRU(for: refreshedItem)
				if Self.shouldRecordHistoryURL(outcome.committedURL) {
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
			if itemID == state.activeItem?.id && !outcome.isSameDocument {
				syncExtensionsForActiveContext(forceRefresh: true)
			}
			return true

		case RI_NAVIGATION_ABORTED:
			tabLifecycleService.applyNavigationAborted(itemID: itemID, abortedURL: event.url ?? "")
			return true

		case RI_NAVIGATION_FINISHED:
			handleTabNavigationFinished(event, itemID: itemID, currentItem: currentItem)
			return true

		case RI_RENDERER_TERMINATED:
			cancelWebPlatformState(forTabHandle: event.tab)
			_ = tabLifecycleService.applyRendererTerminated(
				itemID: itemID,
				handle: event.tab,
				code: event.code
			)
			layout.stage.setPageThemeColor(nil, for: itemID)
			return true

		case RI_RENDERER_UNRESPONSIVE:
			tabLifecycleService.markRendererUnresponsive(itemID: itemID)
			return true

		case RI_RENDERER_RESPONSIVE:
			tabLifecycleService.markRendererResponsive(itemID: itemID)
			return true

		case RI_FAVICON_CHANGED:
			guard let outcome = faviconService.handleFaviconChangedEvent(
				event,
				itemID: itemID,
				currentItem: currentItem,
				tabLifecycleService: tabLifecycleService
			) else {
				return false
			}
			if let image = outcome.image {
				tabSwitcherController.updateFavicon(image, for: itemID)
				for (canonicalURL, img) in outcome.omnibarUpdates {
					setActiveOmnibarFavicon(img, for: canonicalURL)
				}
			}
			return true

		case RI_TITLE_CHANGED:
			if let newTitle = event.text {
				handleTabTitleChanged(event, newTitle: newTitle, itemID: itemID, currentItem: currentItem)
			}
			return true

		case RI_CLOSE_REQUESTED:
			closeItem(itemID)
			return false

		default:
			return true
		}
	}

	private func handleTabNavigationFinished(
		_ event: EngineEvent,
		itemID: UUID,
		currentItem: SidebarItemRecord
	) {
		tabLifecycleService.applyNavigationFinishedReset(
			itemID: itemID,
			handle: event.tab,
			finishedURL: event.url,
			code: event.code
		)
		if sdkBridge.hasThemeColorAPI {
			let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
			if status == RI_OK {
				let resolvedColor = queried?.nsColor
				tabLifecycleService.applyThemeColorChanged(itemID: itemID, color: resolvedColor)
				layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			}
		}

		let runtime = state.tabRuntime.runtime(forItemID: itemID)
		let useLegacyFinishCommit = !sdkBridge.hasNavigationLifecycleAPI
			&& !(runtime?.hasObservedExplicitNavigationLifecycle ?? false)
		if useLegacyFinishCommit, event.code != -3, let url = event.url {
			commitNavigationURL(url, tabHandle: event.tab, item: currentItem)
		}
		let refreshedItem = state.item(for: itemID) ?? currentItem
		if event.code == 0 {
			recordNavigationInMRU(for: refreshedItem)
			if itemID == state.activeItem?.id {
				scheduleActiveTabThumbnailCapture()
			}
			if useLegacyFinishCommit {
				let visitedURL = event.url ?? refreshedItem.currentURL ?? ""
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

		if let scroll = state.tabRuntime.pendingScrollRestoreByItemID[itemID] {
			let finishedURL = event.url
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
					tabLifecycleService.recordSleepStateChanged(itemID: itemID, isSleeping: false)
				} catch {
					reportStoreError(error, operation: "clear saved scroll position after wake")
				}
			}
		}
	}

	private func handleTabTitleChanged(
		_ event: EngineEvent,
		newTitle: String,
		itemID: UUID,
		currentItem: SidebarItemRecord
	) {
		let rawEventURL = event.url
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
			shouldUpdateItemTitle = eventURL.isEmpty
				? (currentItem.currentURL != nil || currentItem.anchorURL == nil)
				: (isNonBlankEventURL || matchesCurrentNavigation)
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
				tabLifecycleService.recordTitleChanged(itemID: itemID, title: newTitle, url: eventURL.isEmpty ? nil : eventURL)
			} catch {
				reportStoreError(error, operation: "update navigation title")
			}
		}

		let historyTitleURL = hasEventURLField ? (eventURL.isEmpty ? nil : eventURL) : currentItem.currentURL
		if !newTitle.isEmpty, let pageURL = historyTitleURL, Self.shouldRecordHistoryURL(pageURL) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) {
				$0.observedPageTitle = ObservedPageTitle(url: pageURL, title: newTitle)
			}
			historySyncGeneration &+= 1
			historyViewModel.updateTitleInStream(newTitle, forURL: pageURL, profileID: currentItem.profileID)
		}
	}

	// MARK: - Downloads, Scroll, Favicon & JavaScript Forwarding

	static func scrollRestoreScript(for scroll: SavedScrollPosition) -> String? {
		guard scroll.x.isFinite && scroll.y.isFinite else { return nil }
		return "window.scrollTo(\(max(0, scroll.x)), \(max(0, scroll.y)));"
	}

	func handleDownloadUpdated(_ event: EngineEvent) {
		downloadsHistoryService.handleDownloadUpdated(event)
	}

	func flushPendingDownloadUpdates(performRefresh: Bool = true) {
		downloadsHistoryService.flushPendingDownloadUpdates(performRefresh: performRefresh)
	}

	func restoreScrollPosition(_ scroll: SavedScrollPosition, tabHandle: ri_handle, itemID: UUID) {
		guard let script = Self.scrollRestoreScript(for: scroll) else { return }
		_ = evaluateJavaScript(tabHandle: tabHandle, itemID: itemID, script: script) { _ in }
	}

	func requestCachedFavicon(for itemID: UUID, profileID: UUID, url: String) {
		faviconService.requestCachedFavicon(for: itemID, profileID: profileID, url: url) { [weak self] in
			self?.refresh()
		}
	}

	func hydrateDormantFavicons(for profileID: UUID) {
		faviconService.hydrateDormantFavicons(for: profileID) { [weak self] in
			self?.refresh()
		}
	}

	func evaluateJavaScript(
		tabHandle: ri_handle,
		itemID: UUID? = nil,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> (requestID: UInt64, status: ri_status) {
		tabLifecycleService.evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script,
			completion: completion
		)
	}

	func openExternalURL(_ urlString: String) {
		routeExternalURL(urlString)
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
