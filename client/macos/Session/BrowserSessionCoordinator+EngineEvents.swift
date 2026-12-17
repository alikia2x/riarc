import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Event Handling

	func handleProfileReady(_ event: ri_event) {
		guard let profileID = state.profileIDsByHandle[event.profile] else { return }
		state.openingProfileIDs.remove(profileID)
		let ready = event.code == Int32(RI_OK.rawValue)
		guard ready else {
			state.readyProfileIDs.remove(profileID)
			state.profileHandles.removeValue(forKey: profileID)
			state.profileIDsByHandle.removeValue(forKey: event.profile)
			state.pendingActivationItemIDs.removeValue(forKey: profileID)
			state.pendingOpenURLs.removeValue(forKey: profileID)
			_ = api.pointee.profile_close?(event.profile)
			NSLog("RiArc: profile initialization failed (%d)", event.code)
			return
		}
		state.readyProfileIDs.insert(profileID)
		invalidateActiveSitePermissionsCache()

		if state.faviconStores[profileID] == nil {
			let favStore = faviconStoreFactory(api, event.profile)
			favStore.open()
			state.faviconStores[profileID] = favStore
		}
		if state.omnibarHandles[profileID] == nil {
			var omnibarHandle: ri_handle = 0
			let status = api.pointee.omnibar_open?(
				event.profile,
				receiveOmnibar,
				Unmanaged.passUnretained(self).toOpaque(),
				&omnibarHandle
			) ?? RI_UNSUPPORTED
			report(status, operation: "open omnibar")
			if status == RI_OK, omnibarHandle != 0 {
				state.omnibarHandles[profileID] = omnibarHandle
			}
		}
		_ = ensureHistorySession(for: profileID)
		historySyncGeneration &+= 1

		hydrateDormantFavicons(for: profileID)

		let queuedURLs = state.pendingOpenURLs.removeValue(forKey: profileID) ?? []
		var openedQueuedURL = false
		for url in queuedURLs {
			var handle: ri_handle = 0
			let status = url.withCString { api.pointee.tab_create?(event.profile, $0, &handle) ?? RI_FAILED }
			report(status, operation: "open queued external URL")
			if status == RI_OK, handle != 0 {
				insertTodayTab(
					handle: handle,
					profileID: profileID,
					sourceItem: nil,
					url: url,
					title: url,
					insertAtTopByDefault: true,
					inBackground: false
				)
				openedQueuedURL = true
			}
		}

		if state.activeSpace?.profileID == profileID {
			if isAnyOmnibarOpen {
				let text = activeOmnibarQueryText
				commandBarChanged(text, cursorUTF8: text.utf8.count)
			}
			if !openedQueuedURL {
				let targetItemID = state.pendingActivationItemIDs.removeValue(forKey: profileID) ?? state.activeSpace?.activeItemID
				if let targetItemID,
				   let item = state.item(for: targetItemID),
				   item.kind == .tab,
				   item.profileID == profileID,
				   item.section == .favorite || item.spaceID == state.activeSpace?.id {
					if state.splitGroup(forItem: item.id) != nil {
						syncStageForActiveSelection()
					} else {
						instantiateAndAttach(item)
					}
				}
			} else {
				state.pendingActivationItemIDs.removeValue(forKey: profileID)
			}
			refresh()
		}
	}

	func handlePopupCreated(_ event: ri_event) {
		guard event.related_tab != 0 else { return }
		guard let profileID = state.profileIDsByHandle[event.profile] ?? state.activeSpace?.profileID else { return }
		let sourceItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		let rawURL = event.url.map { String(cString: $0) } ?? ""
		let title = (rawURL.isEmpty || rawURL == "about:blank") ? "" : rawURL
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
		let inBackground = event.boolean_flag != 0
		insertTodayTab(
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
		   !state.intentionalClosingHandles.contains(event.tab),
		   event.tab == state.activePeekTabHandle {
			decision = RI_NAV_DECISION_ALLOW
		} else if event.tab != 0,
		          !state.intentionalClosingHandles.contains(event.tab),
		          let itemID = state.itemIDsByTabHandle[event.tab],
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

	func updateURLFromNavigation(_ urlString: String, tabHandle: ri_handle, item: SidebarItemRecord) {
		guard !urlString.isEmpty else { return }
		if urlString == "about:blank" {
			let pending = state.pendingNavigations[tabHandle]
			let hasRealPending = pending != nil && pending != "about:blank"
			let hasRealExisting = (item.anchorURL.map { !$0.isEmpty && $0 != "about:blank" } ?? false)
				|| (item.currentURL.map { !$0.isEmpty && $0 != "about:blank" } ?? false)
			if hasRealPending || hasRealExisting {
				return
			}
		}
		if state.pendingNavigations[tabHandle] != nil {
			state.pendingNavigations.removeValue(forKey: tabHandle)
		}
		if urlString != item.currentURL {
			do {
				let timestamp = now()
				try store.updateNavigation(itemID: item.id, currentURL: urlString, lastActiveAt: timestamp)
				state.updateItemInMemory(item.id) {
					$0.currentURL = urlString
					$0.lastActiveAt = timestamp
				}
				state.liveTabStates[item.id]?.faviconRevision &+= 1
				tabPreviewCache.remove(item.id)
				recordNavigationInMRU(for: item)
			} catch {
				reportStoreError(error, operation: "update navigation URL")
			}
		}
		updateUndockedDevToolsTitle(forTab: tabHandle, url: urlString)
	}

	func receive(_ event: ri_event) {
		if event.type == RI_PROFILE_READY {
			handleProfileReady(event)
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
			   event.type == RI_RENDERER_TERMINATED ||
			   event.type == RI_CLOSE_REQUESTED {
				cancelContextMenu()
			}
		}

		if event.tab != 0 && event.tab == state.activePeekTabHandle {
			handlePeekEvent(event)
			return
		}

		guard let itemID = state.itemIDsByTabHandle[event.tab],
		      let currentItem = state.item(for: itemID) else {
			if event.type == RI_RENDERER_TERMINATED {
				_ = state.consumeIntentionalClose(event.tab)
			}
			return
		}

		if event.type == RI_AUDIO_STATE_CHANGED {
			let audible = (event.boolean_flag != 0)
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			flags.isPlayingAudio = audible
			setTabExemption(flags, for: itemID)
			state.liveTabStates[itemID]?.isAudible = audible
		}
		if event.type == RI_LOAD_PROGRESS_CHANGED {
			let raw = event.progress.isFinite ? event.progress : 0.0
			let clamped = min(1.0, max(0.0, raw))
			state.liveTabStates[itemID]?.loadProgress = clamped
			if itemID == state.activeItem?.id {
				layout.sidebar.model.updateLoadProgressOnly(clamped)
			}
			if layout.usesPerPaneBezelProgress {
				if state.activeSplitMembers.contains(where: { $0.id == itemID }) {
					let paneLoadingStates = Dictionary(
						uniqueKeysWithValues: state.activeSplitMembers.map { member in
							(member.id, state.liveTabStates[member.id]?.isLoading ?? false)
						}
					)
					layout.updateSplitPaneLoadingStates(paneLoadingStates, animated: true)
				}
			} else if itemID == state.activeItem?.id {
				let isLoading = state.liveTabStates[itemID]?.isLoading ?? false
				layout.updateLoadingProgress(isLoading: isLoading, progress: clamped, animated: true)
			}
			return
		}
		if event.type == RI_THEME_COLOR_CHANGED {
			let resolvedColor = SDKBridge.themeColor(from: event)?.nsColor
			state.liveTabStates[itemID]?.pageThemeColor = resolvedColor
			layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			return
		}
		if event.type == RI_ZOOM_CHANGED {
			if event.progress.isFinite && event.progress > 0 {
				state.liveTabStates[itemID]?.zoomFactor = event.progress
				tabPreviewCache.remove(itemID)
				if itemID == state.activeItem?.id {
					scheduleActiveTabThumbnailCapture()
				}
			}
		}
		if event.type == RI_FIND_RESULT, let findData = event.find_result?.pointee {
			if var findState = state.liveTabStates[itemID]?.findState,
			   findState.isVisible || !findState.query.isEmpty {
				findState.numberOfMatches = max(0, findData.number_of_matches)
				findState.activeMatchOrdinal = max(0, findData.active_match_ordinal)
				findState.isSearching = (findData.final_update == 0)
				findState.lastRequestID = findData.request_id
				state.liveTabStates[itemID]?.findState = findState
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
			if var runtime = state.liveTabStates[itemID],
			   !runtime.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
				runtime.pendingPermissions.append(prompt)
				state.liveTabStates[itemID] = runtime
			}
		}
		if event.type == RI_NAV_STATE_CHANGED {
			state.liveTabStates[itemID]?.canGoBack = event.code & Int32(RI_NAV_CAN_GO_BACK) != 0
			state.liveTabStates[itemID]?.canGoForward = event.code & Int32(RI_NAV_CAN_GO_FORWARD) != 0
			state.liveTabStates[itemID]?.isLoading = event.code & Int32(RI_NAV_IS_LOADING) != 0
		}
		if event.type == RI_NAVIGATION_STARTED {
			state.cachedSecurityInfoByTabHandle.removeValue(forKey: event.tab)
			state.liveTabStates[itemID]?.isLoading = true
			state.liveTabStates[itemID]?.loadProgress = 0.0
			state.liveTabStates[itemID]?.pendingPermissions.removeAll()
			if let startedURL = event.url.map({ String(cString: $0) }),
			   !startedURL.isEmpty,
			   startedURL != "about:blank",
			   state.liveTabStates[itemID]?.observedPageTitle?.url != startedURL {
				state.liveTabStates[itemID]?.observedPageTitle = nil
			}
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			tabSleepManager.cancelProbe(for: itemID)
			recoveryMonitor.handleNavigationStarted(itemID: itemID)
		}
		if event.type == RI_NAVIGATION_FINISHED || event.type == RI_RENDERER_TERMINATED {
			state.cachedSecurityInfoByTabHandle.removeValue(forKey: event.tab)
			state.liveTabStates[itemID]?.isLoading = false
			state.liveTabStates[itemID]?.loadProgress = 0.0
		}
		if event.type == RI_NAVIGATION_FINISHED && sdkBridge.hasThemeColorAPI {
			let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
			if status == RI_OK {
				let resolvedColor = queried?.nsColor
				state.liveTabStates[itemID]?.pageThemeColor = resolvedColor
				layout.stage.setPageThemeColor(resolvedColor, for: itemID)
			}
		}
		if event.type == RI_RENDERER_TERMINATED {
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			if flags.isPlayingAudio {
				flags.isPlayingAudio = false
				setTabExemption(flags, for: itemID)
			}
			state.liveTabStates[itemID]?.isAudible = false
			state.liveTabStates[itemID]?.pendingPermissions.removeAll()
			state.liveTabStates[itemID]?.observedPageTitle = nil
			state.liveTabStates[itemID]?.pageThemeColor = nil
			layout.stage.setPageThemeColor(nil, for: itemID)
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			backgroundThumbnailCaptureRequestIDsByTab.removeValue(forKey: event.tab)
			sdkBridge.cancelPendingCaptures(forTab: event.tab)
			tabSleepManager.cancelProbe(for: itemID)
			let wasIntentionalClose = state.consumeIntentionalClose(event.tab)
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
			state.liveTabStates[itemID]?.faviconRevision &+= 1
			let pageURL = currentItem.effectiveURL ?? ""
			let iconURL = event.url.map { String(cString: $0) }
			let favStore = state.faviconStores[currentItem.profileID]
			if let bytes = event.favicon_png, event.favicon_png_size > 0 {
				let data = Data(bytes: bytes, count: event.favicon_png_size)
				let image = favStore?.ingest(data, pageURL: pageURL, iconURL: iconURL) ?? NSImage(data: data)
				state.faviconImagesByItemID[itemID] = image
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
				state.faviconImagesByItemID.removeValue(forKey: itemID)
			}
		}
		if event.type == RI_TITLE_CHANGED, let text = event.text {
			let newTitle = String(cString: text)
			let rawEventURL = event.url.map { String(cString: $0) }
			let hasEventURLField = (rawEventURL != nil)
			let eventURL = rawEventURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let isNonBlankEventURL = !eventURL.isEmpty && eventURL != "about:blank"
			let matchesCurrentNavigation: Bool = {
				guard !eventURL.isEmpty else { return false }
				if eventURL == currentItem.currentURL || eventURL == state.pendingNavigations[event.tab] {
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
				state.liveTabStates[itemID]?.observedPageTitle = ObservedPageTitle(url: pageURL, title: newTitle)
				do {
					try store.updateHistoryTitle(profileID: currentItem.profileID, url: pageURL, title: newTitle)
					applyIncrementalHistoryTitleUpdate(profileID: currentItem.profileID, url: pageURL, title: newTitle)
				} catch {
					reportStoreError(error, operation: "update history title")
				}
			}
		}
		if event.type == RI_NAVIGATION_STARTED || (event.type == RI_NAVIGATION_FINISHED && event.code != -3) {
			if let url = event.url {
				updateURLFromNavigation(String(cString: url), tabHandle: event.tab, item: currentItem)
			}
		}
		if event.type == RI_NAVIGATION_STARTED || event.type == RI_NAVIGATION_FINISHED {
			let refreshedItem = state.item(for: itemID) ?? currentItem
			if event.type == RI_NAVIGATION_FINISHED {
				if event.code == 0 {
					recordNavigationInMRU(for: refreshedItem)
					if itemID == state.activeItem?.id {
						scheduleActiveTabThumbnailCapture()
					}
					let visitedURL = event.url.map { String(cString: $0) } ?? refreshedItem.currentURL ?? ""
					if Self.shouldRecordHistoryURL(visitedURL) {
						let rawEventTitle = event.text.map { String(cString: $0) } ?? ""
						let nonEmptyEventTitle = rawEventTitle.isEmpty ? nil : rawEventTitle
						let observedTitle = state.liveTabStates[itemID]?.observedTitle(matching: visitedURL)
						let fallbackTitle = URL(string: visitedURL)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? visitedURL
						let visitTitle = nonEmptyEventTitle ?? observedTitle ?? fallbackTitle
						do {
							let entry = try store.recordHistoryVisit(
								profileID: refreshedItem.profileID,
								url: visitedURL,
								title: visitTitle,
								visitedAt: now()
							)
							applyIncrementalHistoryVisit(entry)
						} catch {
							reportStoreError(error, operation: "record history visit")
						}
					}
				} else {
					state.liveTabStates[itemID]?.observedPageTitle = nil
				}
			}
			if let effective = refreshedItem.effectiveURL {
				requestCachedFavicon(for: itemID, profileID: refreshedItem.profileID, url: effective)
			}
		}
		if event.type == RI_NAVIGATION_FINISHED, let scroll = state.pendingScrollRestore[itemID] {
			let finishedURL = event.url.map { String(cString: $0) }
			let expectedURL = state.pendingNavigations[event.tab] ?? state.item(for: itemID)?.effectiveURL ?? ""
			let isIntermediateBlank = (finishedURL == "about:blank" && !expectedURL.isEmpty && expectedURL != "about:blank")
			if !isIntermediateBlank {
				state.pendingScrollRestore.removeValue(forKey: itemID)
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
		if state.removedSDKDownloadIDs.contains(dl.download_id) {
			if mappedState != .inProgress {
				state.finishRemovedSDKDownload(dl.download_id)
			}
			return
		}
		let isPaused = (event.boolean_flag != 0)
		let tabItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		guard let profileID = state.profileIDsByHandle[event.profile] ?? tabItem?.profileID else {
			return
		}

		let timestamp = now()
		let existingID = state.downloadRecordIDsBySDKID[dl.download_id]
		let existingRecord = existingID.flatMap { id in
			pendingThrottledDownloads[id]?.record
				?? state.snapshot.downloads.first(where: { $0.id == id })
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

		state.downloadRecordIDsBySDKID[dl.download_id] = record.id
		state.downloadProfileIDsByRecordID[record.id] = profileID

		let associatedTabID: UUID?
		if mappedState == .inProgress {
			if let tabItem {
				state.downloadTabItemIDsByRecordID[record.id] = tabItem.id
			}
			state.dismissedStackDownloadIDs.remove(record.id)
			associatedTabID = tabItem?.id ?? state.downloadTabItemIDsByRecordID[record.id]
		} else {
			let storedTabID = state.downloadTabItemIDsByRecordID.removeValue(forKey: record.id)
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

		let lastFlush = lastDownloadFlushAtByRecordID[record.id]
		let elapsedSinceFlush = lastFlush.map { timestamp.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
		let shouldFlushNow = isStateOrMetadataTransition
			|| elapsedSinceFlush >= Self.downloadProgressThrottleInterval

		guard shouldFlushNow else {
			pendingThrottledDownloads[record.id] = PendingThrottledDownload(
				record: record,
				associatedTabID: associatedTabID
			)
			scheduleDownloadFlushTimerIfNeeded()
			return
		}

		pendingThrottledDownloads.removeValue(forKey: record.id)
		if mappedState == .inProgress {
			lastDownloadFlushAtByRecordID[record.id] = timestamp
		} else {
			lastDownloadFlushAtByRecordID.removeValue(forKey: record.id)
		}
		if pendingThrottledDownloads.isEmpty {
			downloadFlushTimer?.invalidate()
			downloadFlushTimer = nil
		}

		do {
			try store.upsertDownload(record)
		} catch {
			reportStoreError(error, operation: "upsert download")
			return
		}

		applyIncrementalDownloadUpdate(record)
		if let associatedTabID {
			syncDownloadExemption(forTabItemID: associatedTabID)
		}
		refresh()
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
		guard !pendingThrottledDownloads.isEmpty else { return }
		let pending = pendingThrottledDownloads
		pendingThrottledDownloads.removeAll()

		var flushedAny = false
		let flushTimestamp = now()
		for (recordID, entry) in pending.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
			do {
				try store.upsertDownload(entry.record)
				flushedAny = true
				if entry.record.state == .inProgress {
					lastDownloadFlushAtByRecordID[recordID] = flushTimestamp
				} else {
					lastDownloadFlushAtByRecordID.removeValue(forKey: recordID)
				}
				applyIncrementalDownloadUpdate(entry.record)
				if let tabID = entry.associatedTabID {
					syncDownloadExemption(forTabItemID: tabID)
				}
			} catch {
				reportStoreError(error, operation: "flush throttled download")
			}
		}
		if performRefresh && flushedAny {
			refresh()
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
		      let favicons = state.faviconStores[profileID],
		      let key = FaviconStore.canonicalURL(url) else { return }
		let revision = state.liveTabStates[itemID]?.faviconRevision
		if let exact = favicons.image(forPageURL: key) {
			state.faviconImagesByItemID[itemID] = exact
			return
		}
		if let originImage = favicons.image(forPageURL: key, allowOriginFallback: true) {
			state.faviconImagesByItemID[itemID] = originImage
		}
		favicons.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
			guard let self, let image,
			      self.state.liveTabStates[itemID]?.faviconRevision == revision,
			      let current = self.state.item(for: itemID),
			      current.profileID == profileID,
			      let currentURL = current.effectiveURL,
			      FaviconStore.canonicalURL(currentURL) == key else { return }
			guard self.state.faviconImagesByItemID[itemID] !== image else { return }
			self.state.faviconImagesByItemID[itemID] = image
			self.refresh()
		}
	}

	func hydrateDormantFavicons(for profileID: UUID) {
		guard let favStore = state.faviconStores[profileID] else { return }
		let candidates = state.snapshot.items.filter {
			$0.profileID == profileID && $0.kind == .tab
		}
		var updatedSync = false
		var isBatching = true
		for item in candidates {
			guard state.faviconImagesByItemID[item.id] == nil,
			      let pageURL = item.effectiveURL,
			      !pageURL.isEmpty,
			      pageURL != "about:blank",
			      let key = FaviconStore.canonicalURL(pageURL) else { continue }
			if let exact = favStore.image(forPageURL: key) {
				state.faviconImagesByItemID[item.id] = exact
				updatedSync = true
				continue
			}
			if let originImage = favStore.image(forPageURL: key, allowOriginFallback: true) {
				state.faviconImagesByItemID[item.id] = originImage
				updatedSync = true
			}
			let itemID = item.id
			favStore.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
				guard let self, let image else { return }
				guard let current = self.state.item(for: itemID),
				      current.profileID == profileID,
				      let currentURL = current.effectiveURL,
				      FaviconStore.canonicalURL(currentURL) == key else { return }
				guard self.state.faviconImagesByItemID[itemID] !== image else { return }
				self.state.faviconImagesByItemID[itemID] = image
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
		      let profileHandle = state.profileHandles[profileID] else {
			state.pendingOpenURLs[profileID, default: []].append(trimmed)
			openProfileIfNeeded(profileID)
			return
		}
		var handle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
		report(status, operation: "open external URL")
		guard status == RI_OK, handle != 0 else { return }
		insertTodayTab(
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
