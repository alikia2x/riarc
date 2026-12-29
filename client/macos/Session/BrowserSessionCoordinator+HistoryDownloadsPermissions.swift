import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Downloads

	func cancelDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_cancel?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "cancel download")
	}

	func pauseDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_pause?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "pause download")
	}

	func resumeDownload(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.streams.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_resume?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "resume download")
	}

	func revealDownloadInFinder(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      !record.targetPath.isEmpty,
		      FileManager.default.fileExists(atPath: record.targetPath) else {
			return
		}
		let url = URL(fileURLWithPath: record.targetPath)
		NSWorkspace.shared.activateFileViewerSelecting([url])
	}

	func openDownloadedFile(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      let url = record.finderDragURL else {
			return
		}
		NSWorkspace.shared.open(url)
	}

	func removeDownload(_ id: UUID) {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let record = state.streams.downloads.first(where: { $0.id == id }) else { return }
		state.streams.pendingThrottledDownloads.removeValue(forKey: id)
		state.streams.lastDownloadFlushAtByRecordID.removeValue(forKey: id)
		if record.state == .inProgress {
			if let sdkID = record.sdkDownloadID, state.streams.downloadRecordIDsBySDKID[sdkID] == id {
				state.streams.markSDKDownloadRemoved(sdkID)
				cancelDownload(id)
				state.streams.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
		}
		let associatedTabID = state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: id)
		state.streams.downloadProfileIDsByRecordID.removeValue(forKey: id)
		state.streams.dismissedStackDownloadIDs.remove(id)
		do {
			try store.deleteDownload(id: id)
			let refreshed = try store.loadSnapshotDownloads(
				profileID: record.profileID,
				limit: WorkspaceStore.snapshotDownloadLimitPerProfile
			)
			state.streams.replaceDownloads(forProfile: record.profileID, records: refreshed)
			if let associatedTabID {
				syncDownloadExemption(forTabItemID: associatedTabID)
			}
			refreshDownloadsStream()
		} catch {
			reportStoreError(error, operation: "remove download")
		}
	}

	func clearCompletedDownloads() {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let survivingActiveIDs = Set(
			state.streams.downloads
				.filter { $0.profileID == profileID && $0.state == .inProgress }
				.map(\.id)
		)
		var clearedIDs = Set(
			state.streams.downloads
				.filter { $0.profileID == profileID && $0.state != .inProgress }
				.map(\.id)
		)
		for (recordID, trackedProfileID) in state.streams.downloadProfileIDsByRecordID
			where trackedProfileID == profileID && !survivingActiveIDs.contains(recordID) {
			clearedIDs.insert(recordID)
		}
		do {
			try store.clearCompletedDownloads(profileID: profileID)
			state.streams.downloads.removeAll {
				$0.profileID == profileID && !survivingActiveIDs.contains($0.id)
			}
			state.streams.dismissedStackDownloadIDs.subtract(clearedIDs)
			for recordID in clearedIDs {
				state.streams.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
				state.streams.downloadProfileIDsByRecordID.removeValue(forKey: recordID)
			}
			for (sdkID, recordID) in state.streams.downloadRecordIDsBySDKID where clearedIDs.contains(recordID) {
				state.streams.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
			refreshDownloadsStream()
		} catch {
			reportStoreError(error, operation: "clear completed downloads")
		}
	}

	func dismissDownloadFromStack(_ id: UUID) {
		guard let record = state.streams.downloads.first(where: { $0.id == id }),
		      record.state != .inProgress else {
			return
		}
		state.streams.downloadProfileIDsByRecordID[id] = record.profileID
		state.streams.dismissedStackDownloadIDs.insert(id)
		refreshDownloadsStream()
	}

	func clearDownloadTabAssociations<S: Sequence>(forItemIDs itemIDs: S) where S.Element == UUID {
		state.streams.clearDownloadTabAssociations(forItemIDs: itemIDs)
	}

	func hasActiveDownload(forTabItemID itemID: UUID) -> Bool {
		state.streams.hasActiveDownload(forTabItemID: itemID)
	}

	func syncDownloadExemption(forTabItemID itemID: UUID) {
		guard state.item(for: itemID) != nil else { return }
		let hasActive = hasActiveDownload(forTabItemID: itemID)
		var flags = tabExemptions[itemID] ?? TabExemptionFlags()
		if flags.hasActiveDownload != hasActive {
			flags.hasActiveDownload = hasActive
			setTabExemption(flags, for: itemID)
		}
	}

	// MARK: - Tab Browsing Controls (Mute, Find, Zoom, Print, DevTools)

	func toggleMuteItem(_ itemID: UUID) {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return }
		let fallbackMuted = state.tabRuntime.runtime(forItemID: itemID)?.isMuted
			?? state.item(for: itemID)?.isMuted
			?? false
		var currentMuted: Int32 = fallbackMuted ? 1 : 0
		if let queryMuted = api.pointee.tab_is_muted {
			var queried: Int32 = 0
			if queryMuted(handle, &queried) == RI_OK {
				currentMuted = queried
			}
		}
		let nextMuted: Int32 = (currentMuted != 0) ? 0 : 1
		let status = api.pointee.tab_set_muted?(handle, nextMuted) ?? RI_UNSUPPORTED
		report(status, operation: "set tab muted")
		guard status == RI_OK else { return }
		let isMuted = (nextMuted != 0)
		let existingRuntime = state.tabRuntime.runtime(forItemID: itemID)
		let existingItem = state.item(for: itemID)
		let wasAudibleOrControlled = (existingRuntime?.isAudible ?? false)
			|| (miniPlayerTracker.currentItem?.itemID == itemID)
		do {
			try store.setTabMuted(itemID: itemID, isMuted: isMuted)
		} catch {
			reportStoreError(error, operation: "persist tab mute state")
		}
		state.updateItemInMemory(itemID) { $0.isMuted = isMuted }
		state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.isMuted = isMuted }
		if let existingItem {
			let resolvedURL = state.tabRuntime.runtime(forItemID: itemID)?.committedURL
				?? existingItem.effectiveURL
				?? ""
			miniPlayerTracker.recordMuteToggle(
				itemID: itemID,
				handle: handle,
				profileID: existingItem.profileID,
				urlString: resolvedURL,
				nextMuted: isMuted,
				wasAudibleOrControlled: wasAudibleOrControlled
			)
		}
		refresh()
	}

	func openFindBar() {
		guard let activeID = state.activeItem?.id,
		      state.tabRuntime.hasLiveTab(forItemID: activeID),
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		state.tabRuntime.mutateRuntime(forItemID: activeID) { $0.findState.isVisible = true }
		layout.stage.findModel.pendingFocusRequest = true
		syncStageOverlays()
		layout.stage.focusFindBar()
	}

	func findInActiveTab(query: String, forward: Bool = true, matchCase: Bool = false, findNext: Bool = false) {
		guard let activeID = state.activeItem?.id,
		      let handle = state.tabRuntime.handle(forItemID: activeID),
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		var findState = state.tabRuntime.runtime(forItemID: activeID)?.findState ?? TabFindState()
		findState.isVisible = true
		findState.query = query
		findState.matchCase = matchCase
		if query.isEmpty {
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.tabRuntime.mutateRuntime(forItemID: activeID) { $0.findState = findState }
			_ = api.pointee.tab_stop_find?(handle, 1)
			syncStageOverlays()
			return
		}
		findState.isSearching = true
		state.tabRuntime.mutateRuntime(forItemID: activeID) { $0.findState = findState }
		let status = query.withCString {
			api.pointee.tab_find?(handle, $0, forward ? 1 : 0, matchCase ? 1 : 0, findNext ? 1 : 0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "find in page")
		syncStageOverlays()
	}

	func stopFindInActiveTab(clearSelection: Bool = true) {
		guard let activeID = state.activeItem?.id, let handle = state.tabRuntime.handle(forItemID: activeID) else { return }
		_ = api.pointee.tab_stop_find?(handle, clearSelection ? 1 : 0)
		state.tabRuntime.mutateRuntime(forItemID: activeID) {
			$0.findState.numberOfMatches = 0
			$0.findState.activeMatchOrdinal = 0
			$0.findState.isSearching = false
		}
		syncStageOverlays()
	}

	func dismissFindBar() {
		guard let activeID = state.activeItem?.id, let handle = state.tabRuntime.handle(forItemID: activeID) else {
			layout.stage.setFindState(TabFindState())
			return
		}
		_ = api.pointee.tab_stop_find?(handle, 1)
		state.tabRuntime.mutateRuntime(forItemID: activeID) {
			$0.findState.isVisible = false
			$0.findState.numberOfMatches = 0
			$0.findState.activeMatchOrdinal = 0
			$0.findState.isSearching = false
		}
		syncStageOverlays()
		if state.activeAttachedHandle == handle {
			_ = api.pointee.tab_focus?(handle)
		}
	}

	private func currentZoomFactor(for itemID: UUID) -> Double {
		if let handle = state.tabRuntime.handle(forItemID: itemID), let getZoom = api.pointee.tab_get_zoom {
			var queried = 0.0
			if getZoom(handle, &queried) == RI_OK, queried.isFinite, queried > 0 {
				return queried
			}
		}
		return state.tabRuntime.runtime(forItemID: itemID)?.zoomFactor ?? 1.0
	}

	func zoomInActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabRuntime.hasLiveTab(forItemID: activeID) else { return }
		let current = currentZoomFactor(for: activeID)
		let epsilon = 0.001
		let next = Self.zoomSteps.first(where: { $0 > current + epsilon }) ?? (Self.zoomSteps.last ?? 5.0)
		setZoomActiveTab(next)
	}

	func zoomOutActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabRuntime.hasLiveTab(forItemID: activeID) else { return }
		let current = currentZoomFactor(for: activeID)
		let epsilon = 0.001
		let prev = Self.zoomSteps.last(where: { $0 < current - epsilon }) ?? (Self.zoomSteps.first ?? 0.25)
		setZoomActiveTab(prev)
	}

	func resetZoomActiveTab() {
		setZoomActiveTab(1.0)
	}

	func setZoomActiveTab(_ factor: Double) {
		guard factor.isFinite, factor > 0,
		      let activeID = state.activeItem?.id,
		      let handle = state.tabRuntime.handle(forItemID: activeID) else { return }
		let status = api.pointee.tab_set_zoom?(handle, factor) ?? RI_UNSUPPORTED
		report(status, operation: "set tab zoom")
		guard status == RI_OK else { return }
		state.tabRuntime.mutateRuntime(forItemID: activeID) { $0.zoomFactor = factor }
		tabPreviewCache.remove(activeID)
		scheduleActiveTabThumbnailCapture()
		refresh()
	}

	func respondToPermission(requestID: UInt64, decision: ri_permission_decision) {
		var matchedItemID: UUID?
		if var peek = state.activePeek,
		   let index = peek.pendingPermissions.firstIndex(where: { $0.requestID == requestID }) {
			peek.pendingPermissions.remove(at: index)
			state.activePeek = peek
		} else if let popupController = standalonePopupWindows.values.first(where: { controller in
			controller.pendingPermissions.contains(where: { $0.requestID == requestID })
		}) {
			_ = popupController.removePermission(requestID: requestID)
		} else {
			for runtime in state.tabRuntime.allRuntimes {
				if runtime.pendingPermissions.contains(where: { $0.requestID == requestID }) {
					state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { rt in
						rt.pendingPermissions.removeAll { $0.requestID == requestID }
					}
					matchedItemID = runtime.itemID
					break
				}
			}
		}
		let resolvedDecision: ri_permission_decision
		if decision == RI_PERMISSION_DISMISS && !sdkBridge.hasPermissionDismissAPI {
			resolvedDecision = RI_PERMISSION_DENY
		} else {
			resolvedDecision = decision
		}
		let status = api.pointee.tab_respond_permission?(requestID, resolvedDecision) ?? RI_UNSUPPORTED
		if status != RI_INVALID_HANDLE {
			report(status, operation: "respond to permission")
		}
		let isVisibleSplitPane = matchedItemID.map { id in
			state.activeSplitMembers.contains(where: { $0.id == id })
		} ?? false
		if matchedItemID == state.activeItem?.id || isVisibleSplitPane || state.activePeek != nil || status == RI_INVALID_HANDLE {
			syncStageOverlays()
		}
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		refresh()
	}

	func printActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = "Print".withCString {
			api.pointee.tab_execute_edit_command?(handle, $0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "print tab")
	}

	func toggleDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		if hasDevToolsPanelsAPI {
			performDevToolsActionForActiveTab(.toggle)
			return
		}
		if isDevToolsOpen(for: handle) {
			closeDevToolsForActiveTab()
		} else {
			showDevToolsForActiveTab()
		}
	}

	func showDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
		let detached: Int32 = sdkBridge.hasDevToolsHostingAPI ? 0 : 1
		let status = api.pointee.tab_show_devtools?(handle, detached) ?? RI_UNSUPPORTED
		report(status, operation: "show devtools")
		if status == RI_OK {
			state.tabRuntime.setLegacyDevToolsOpen(true, forHandle: handle)
			updateMainMenuValidation()
			refresh()
		}
	}

	func closeDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
		state.tabRuntime.setActiveDevToolsPanel(nil, forHandle: handle)
		let status = api.pointee.tab_close_devtools?(handle) ?? RI_UNSUPPORTED
		report(status, operation: "close devtools")
		if status == RI_OK {
			state.tabRuntime.setLegacyDevToolsOpen(false, forHandle: handle)
			updateMainMenuValidation()
			refresh()
		}
	}

	func inspectElementInActiveTab(x: Int32, y: Int32) {
		guard let handle = state.activeAttachedHandle else { return }
		state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
		let status = api.pointee.tab_inspect_element_at?(handle, x, y) ?? RI_UNSUPPORTED
		if status == RI_OK {
			state.tabRuntime.setLegacyDevToolsOpen(true, forHandle: handle)
		}
		report(status, operation: "inspect element")
	}

	func toggleDeveloperModeForActiveTab() {
		if let onToggleDeveloperMode {
			onToggleDeveloperMode()
			return
		}
		guard state.activeAttachedHandle != nil else { return }
		state.isDeveloperModeEnabled.toggle()
		refresh()
	}

	func performDevToolsActionForActiveTab(_ action: SDKDevToolsAction) {
		guard let handle = state.activeAttachedHandle else { return }
		state.tabRuntime.setPendingInspectDevTools(action == .inspect, forHandle: handle)
		if hasDevToolsPanelsAPI {
			let status = sdkBridge.performDevToolsAction(action, forTab: handle)
			report(status, operation: "perform devtools action")
			if status == RI_OK {
				switch action {
				case .showConsole:
					state.tabRuntime.setActiveDevToolsPanel(.console, forHandle: handle)
				case .showNetwork:
					state.tabRuntime.setActiveDevToolsPanel(.network, forHandle: handle)
				case .inspect:
					state.tabRuntime.setActiveDevToolsPanel(.inspect, forHandle: handle)
				case .show, .showElements, .toggle:
					break
				}
				updateMainMenuValidation()
				refresh()
			} else if action == .inspect {
				state.tabRuntime.setPendingInspectDevTools(false, forHandle: handle)
			}
			return
		}
		switch action {
		case .toggle:
			toggleDevToolsForActiveTab()
		case .showConsole:
			state.tabRuntime.setActiveDevToolsPanel(.console, forHandle: handle)
			showDevToolsForActiveTab()
		case .showNetwork:
			state.tabRuntime.setActiveDevToolsPanel(.network, forHandle: handle)
			showDevToolsForActiveTab()
		case .inspect:
			state.tabRuntime.setActiveDevToolsPanel(.inspect, forHandle: handle)
			showDevToolsForActiveTab()
		case .show, .showElements:
			showDevToolsForActiveTab()
		}
	}

	func startCapturePortion() {
		if let onStartCapturePortion {
			onStartCapturePortion()
			return
		}
		_ = captureActiveTabPage(.viewport)
	}

	@discardableResult
	func captureActiveTabPage(
		_ mode: SDKCaptureMode,
		clipRect: CGRect? = nil,
		portraitSize: CGSize? = nil,
		deviceScaleFactor: Double = 0.0,
		completion: ((SDKCaptureResult) -> Void)? = nil
	) -> (requestID: UInt64, status: ri_status) {
		guard let handle = state.activeAttachedHandle else {
			return (0, RI_NOT_READY)
		}
		cancelBackgroundThumbnailCapture(forTab: handle)
		let options = SDKCaptureOptions(
			mode: mode,
			clipRect: clipRect,
			portraitSize: portraitSize,
			deviceScaleFactor: deviceScaleFactor
		)
		var completedSynchronously = false
		let result = sdkBridge.capturePage(tab: handle, options: options) { [weak self] captureResult in
			completedSynchronously = true
			guard let self else { return }
			self.activeUserCaptureRequestIDs.remove(captureResult.requestID)
			self.state.isCapturingPage = !self.activeUserCaptureRequestIDs.isEmpty
			self.refresh()
			completion?(captureResult)
			self.onCaptureResult?(captureResult)
		}
		if result.status == RI_OK, result.requestID != 0, !completedSynchronously {
			activeUserCaptureRequestIDs.insert(result.requestID)
		}
		state.isCapturingPage = !activeUserCaptureRequestIDs.isEmpty
		if result.status != RI_OK {
			report(result.status, operation: "capture page")
		}
		refresh()
		return result
	}

	var isAnySiteControlsSurfaceOpen: Bool {
		layout.sidebar.model.isSiteControlsPresented
			|| layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented
	}

	func activeTabSecurityInfo() -> SDKSecurityInfo? {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) else {
			return nil
		}
		let info = sdkBridge.securityInfo(forTab: handle)
		state.tabRuntime.setCachedSecurityInfo(info, forHandle: handle)
		return info
	}

	func activeSecurityInfoForRefresh(handle: ri_handle?) -> SDKSecurityInfo? {
		reconcileMiniPlayerState()
		guard let handle else { return nil }
		if let cached = state.tabRuntime.cachedSecurityInfo(forHandle: handle) {
			return cached
		}
		guard isAnySiteControlsSurfaceOpen || state.isDeveloperModeEnabled else {
			return nil
		}
		let info = sdkBridge.securityInfo(forTab: handle)
		if let info {
			state.tabRuntime.setCachedSecurityInfo(info, forHandle: handle)
		}
		return info
	}

	func showCertificatePanelForActiveTab() {
		let info = activeTabSecurityInfo()
		if let onShowCertificatePanel {
			guard let info else { return }
			onShowCertificatePanel(info)
			return
		}
		_ = presentCertificatePanel(for: info)
	}

	func activeTabNavigationStack() -> SDKNavigationStack {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) else {
			return .empty
		}
		return sdkBridge.navigationStack(forTab: handle)
	}

	func navigationStack(forItemID itemID: UUID) -> SDKNavigationStack {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else {
			return .empty
		}
		return sdkBridge.navigationStack(forTab: handle)
	}

	func goToNavigationIndexInActiveTab(_ index: Int) {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) else {
			return
		}
		let status = sdkBridge.goToNavigationIndex(index, forTab: handle)
		report(status, operation: "go to navigation index")
	}

	func goToNavigationIndex(_ index: Int, forItemID itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return }
		let status = sdkBridge.goToNavigationIndex(index, forTab: handle)
		report(status, operation: "go to navigation index")
	}

	func emptyCacheAndHardReloadActiveTab() {
		guard let activeID = state.activeItem?.id else { return }
		if let locationURL = state.activeItem?.effectiveURL,
		   let origin = URLCleaner.normalizedOrigin(for: locationURL),
		   let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		   hasGranularSiteClearingAPI,
		   state.isProfileReady(profileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
			let key = PendingSiteClearKey(origin: origin, scope: Int32(RI_SITE_DATA_SCOPE_CACHE.rawValue))
			if sdkBridge.hasNavigationLifecycleAPI {
				state.profileRuntime.mutateSession(profileID) {
					$0.pendingSiteDataReloadsByOriginAndScope[key] = activeID
				}
			}
			let status = origin.withCString { cOrigin in
				api.pointee.profile_clear_site_cache?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
			}
			report(status, operation: "clear Chromium site cache before reload")
			if sdkBridge.hasNavigationLifecycleAPI {
				if status == RI_OK {
					// Wait for async RI_SITE_DATA_CLEARED before hard-reloading the tab.
					return
				}
				state.profileRuntime.mutateSession(profileID) {
					$0.pendingSiteDataReloadsByOriginAndScope.removeValue(forKey: key)
				}
			}
		}
		reloadItem(activeID, ignoreCache: true)
	}

	func canClearCookiesAndRefreshActiveTab() -> Bool {
		guard state.activeAttachedHandle != nil,
		      hasGranularSiteClearingAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.isProfileReady(profileID),
		      let locationURL = state.activeItem?.effectiveURL,
		      URLCleaner.normalizedOrigin(for: locationURL) != nil else {
			return false
		}
		return true
	}

	func clearCookiesAndRefreshActiveTab() {
		guard let activeID = state.activeItem?.id,
		      let locationURL = state.activeItem?.effectiveURL,
		      let origin = URLCleaner.normalizedOrigin(for: locationURL),
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      hasGranularSiteClearingAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return
		}
		let key = PendingSiteClearKey(origin: origin, scope: Int32(RI_SITE_DATA_SCOPE_COOKIES.rawValue))
		if sdkBridge.hasNavigationLifecycleAPI {
			state.profileRuntime.mutateSession(profileID) {
				$0.pendingSiteDataReloadsByOriginAndScope[key] = activeID
			}
		}
		let status = origin.withCString { cOrigin in
			api.pointee.profile_clear_site_cookies?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cookies before reload")
		if sdkBridge.hasNavigationLifecycleAPI {
			if status == RI_OK {
				// Wait for async RI_SITE_DATA_CLEARED before showing toast and reloading.
				return
			}
			state.profileRuntime.mutateSession(profileID) {
				$0.pendingSiteDataReloadsByOriginAndScope.removeValue(forKey: key)
			}
			return
		}
		if status == RI_OK {
			layout.showToast("Cleared Site Cookies")
		}
		reloadItem(activeID, ignoreCache: false)
	}

	func viewableSourceURLForActiveTab() -> String? {
		guard let raw = state.activeItem?.effectiveURL?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !raw.isEmpty,
		      !raw.lowercased().hasPrefix("view-source:"),
		      let url = URL(string: raw),
		      let scheme = url.scheme?.lowercased(),
		      scheme == "http" || scheme == "https" || scheme == "file" else {
			return nil
		}
		return "view-source:\(raw)"
	}

	func openViewSourceForActiveTab() {
		guard let sourceURL = viewableSourceURLForActiveTab(),
		      let activeSpace = state.activeSpace else {
			return
		}
		openInternalSettingsURL(sourceURL, inProfileID: activeSpace.profileID)
	}

	func cachedFavicon(forURL url: String) -> NSImage? {
		state.activeFaviconStore?.image(forPageURL: url, allowOriginFallback: true)
	}

	func updateMainMenuValidation() {
		state.isActiveTabDevToolsOpen = isActiveTabDevToolsOpen
		func updateRecursively(_ menu: NSMenu) {
			menu.update()
			for item in menu.items {
				if let sub = item.submenu {
					updateRecursively(sub)
				}
			}
		}
		NSApp?.mainMenu?.items.compactMap(\.submenu).forEach(updateRecursively)
	}

	// MARK: - Site Controls, Permissions & History

	func copyCleanURLForActiveTab() {
		guard let url = state.activeItem?.effectiveURL, !url.isEmpty else { return }
		let cleaned = URLCleaner.clean(url)
		let output = preferences.stripTrackingParametersOnCopy ? cleaned : url
		let strippedTrackers = preferences.stripTrackingParametersOnCopy && (cleaned != url)
		clipboard.writeString(output)
		state.copiedCleanURLToken &+= 1
		layout.showToast(
			strippedTrackers ? "Copied a clean link without trackers" : "Copied Current URL",
			duration: 2.5,
			shareURL: SidebarSplitShareHelper.shareableURL(for: output),
			iconSymbolName: strippedTrackers ? "checkmark.shield.fill" : nil
		)
		refresh()
	}

	func copyURLAsMarkdownForActiveTab(stripTrackingParameters: Bool? = nil) {
		guard let item = state.activeItem,
		      let rawURL = item.effectiveURL,
		      !SidebarHeaderView.isBlankOrEmptyURL(rawURL) else {
			return
		}
		let markdown = MainMenuController.formatMarkdownLink(
			title: item.displayTitle,
			url: rawURL,
			stripTrackingParameters: stripTrackingParameters ?? preferences.stripTrackingParametersOnCopy
		)
		clipboard.writeString(markdown)
		layout.showToast("Copied URL as Markdown")
	}

	func showHistoryView() {
		state.historyPresentationToken &+= 1
		refresh()
		historyViewModel.reload()
	}

	func showDownloadsView() {
		flushPendingDownloadUpdates(performRefresh: false)
		try? reloadSnapshot(refreshing: [.downloads])
		state.downloadsPresentationToken &+= 1
		refresh()
	}

	func openLibraryView() {
		if layout.sidebar.model.isLibraryPresented {
			layout.sidebar.model.closeLibrary()
			refresh()
			return
		}
		try? reloadSnapshot(refreshing: .all)
		state.libraryPresentationToken &+= 1
		refresh()
	}

	func openLibraryTab(_ tab: SidebarLibraryTab) {
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		switch tab {
		case .downloads:
			flushPendingDownloadUpdates(performRefresh: false)
			try? reloadSnapshot(refreshing: [.downloads])
		case .history:
			break
		case .archives:
			try? reloadSnapshot(refreshing: [.archives])
		case .spaces, .media:
			try? reloadSnapshot(refreshing: .all)
		}
		layout.sidebar.model.openLibrary(tab: tab)
		refresh()
		if tab == .history {
			historyViewModel.reload()
		}
	}

	static let managedPermissionTypes: [ri_permission_type] = [
		RI_PERMISSION_GEOLOCATION,
		RI_PERMISSION_NOTIFICATIONS,
		RI_PERMISSION_AUDIO_CAPTURE,
		RI_PERMISSION_VIDEO_CAPTURE,
		RI_PERMISSION_CLIPBOARD_READ_WRITE,
		RI_PERMISSION_AUTOMATIC_DOWNLOADS,
		RI_PERMISSION_MIDI_SYSEX,
		RI_PERMISSION_WINDOW_MANAGEMENT,
		RI_PERMISSION_IDLE_DETECTION,
		RI_PERMISSION_LOCAL_FONTS,
		RI_PERMISSION_KEYBOARD_LOCK,
		RI_PERMISSION_POINTER_LOCK,
		RI_PERMISSION_LOCAL_NETWORK,
		RI_PERMISSION_LOOPBACK_NETWORK,
		RI_PERMISSION_SENSORS,
		RI_PERMISSION_STORAGE_ACCESS
	]

	func invalidateActiveSitePermissionsCache() {
		cachedSitePermissionsKey = nil
		cachedSitePermissions = []
	}

	func refreshActiveSitePermissions() {
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		if let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) {
			let info = sdkBridge.securityInfo(forTab: handle)
			state.tabRuntime.setCachedSecurityInfo(info, forHandle: handle)
		}
		refresh()
	}

	func activeSitePermissionsForRefresh() -> [SitePermissionRecord] {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.isProfileReady(profileID),
		      let locationURL = state.activeItem?.effectiveURL,
		      let activeOrigin = URLCleaner.normalizedOrigin(for: locationURL) else {
			return []
		}
		let key = ActiveSitePermissionsCacheKey(profileID: profileID, origin: activeOrigin)
		if cachedSitePermissionsKey == key {
			return cachedSitePermissions
		}
		guard isAnySiteControlsSurfaceOpen else {
			return []
		}
		return activeSitePermissionsForCurrentTab()
	}

	func activeSitePermissionsForCurrentTab() -> [SitePermissionRecord] {
		guard hasSitePermissionsAPI,
		      let queryPermission = api.pointee.profile_get_site_permission,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let locationURL = state.activeItem?.effectiveURL,
		      let activeOrigin = URLCleaner.normalizedOrigin(for: locationURL) else {
			invalidateActiveSitePermissionsCache()
			return []
		}
		let key = ActiveSitePermissionsCacheKey(profileID: profileID, origin: activeOrigin)
		if cachedSitePermissionsKey == key {
			return cachedSitePermissions
		}
		let timestamp = now()
		var records: [SitePermissionRecord] = []
		activeOrigin.withCString { cOrigin in
			for permType in Self.managedPermissionTypes {
				var setting = RI_SITE_PERMISSION_ASK
				let status = queryPermission(profileHandle, cOrigin, permType, &setting)
				guard status == RI_OK else { continue }
				let rawDecision: Int32
				switch setting {
				case RI_SITE_PERMISSION_ALLOW:
					rawDecision = Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
				case RI_SITE_PERMISSION_BLOCK:
					rawDecision = Int32(RI_PERMISSION_DENY.rawValue)
				default:
					continue
				}
				records.append(
					SitePermissionRecord(
						profileID: profileID,
						origin: activeOrigin,
						permissionType: Int32(permType.rawValue),
						decision: rawDecision,
						updatedAt: timestamp
					)
				)
			}
		}
		cachedSitePermissionsKey = key
		cachedSitePermissions = records
		return records
	}

	func setSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let permType = Self.managedPermissionTypes.first(where: { Int32($0.rawValue) == permissionType }) else {
			return
		}
		let setting: ri_site_permission_setting
		if decision == Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue) {
			setting = RI_SITE_PERMISSION_ALLOW
		} else if decision == Int32(RI_PERMISSION_DENY.rawValue) {
			setting = RI_SITE_PERMISSION_BLOCK
		} else {
			setting = RI_SITE_PERMISSION_ASK
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_set_site_permission?(profileHandle, cOrigin, permType, setting) ?? RI_UNSUPPORTED
		}
		report(status, operation: "set site permission")
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		refresh()
	}

	func resetSitePermission(origin: String, permissionType: Int32) {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let permType = Self.managedPermissionTypes.first(where: { Int32($0.rawValue) == permissionType }) else {
			return
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_set_site_permission?(profileHandle, cOrigin, permType, RI_SITE_PERMISSION_ASK) ?? RI_UNSUPPORTED
		}
		report(status, operation: "reset site permission")
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		refresh()
	}

	func clearSiteData(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin) else { return }
		if hasSiteDataClearingAPI,
		   state.isProfileReady(profileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
			if sdkBridge.hasNavigationLifecycleAPI {
				state.profileRuntime.mutateSession(profileID) {
					$0.pendingSiteDataOrigins.insert(normalizedOrigin)
				}
			}
			let clearStatus = normalizedOrigin.withCString { cOrigin in
				api.pointee.profile_clear_site_data?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
			}
			report(clearStatus, operation: "clear Chromium site data")
			if sdkBridge.hasNavigationLifecycleAPI {
				if clearStatus == RI_OK {
					// Wait for async RI_SITE_DATA_CLEARED before invalidating caches and reloading UI.
					return
				}
				state.profileRuntime.mutateSession(profileID) {
					$0.pendingSiteDataOrigins.remove(normalizedOrigin)
				}
				return
			}
		}
		finalizeSiteDataCleared(profileID: profileID, normalizedOrigin: normalizedOrigin)
	}

	private func finalizeSiteDataCleared(profileID: UUID, normalizedOrigin: String) {
		for runtime in state.tabRuntime.allRuntimes where runtime.profileID == profileID {
			guard let item = state.item(for: runtime.itemID),
			      let itemURL = item.effectiveURL,
			      URLCleaner.normalizedOrigin(for: itemURL) == normalizedOrigin else {
				continue
			}
			let zoomStatus = api.pointee.tab_set_zoom?(runtime.handle, 1.0) ?? RI_UNSUPPORTED
			if zoomStatus == RI_OK {
				state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { $0.zoomFactor = 1.0 }
				tabPreviewCache.remove(runtime.itemID)
			}
			state.tabRuntime.mutateRuntime(forItemID: runtime.itemID) { $0.liveFavicon = nil }
		}
		state.profileRuntime.faviconStore(forProfileID: profileID)?.clearOrigin(normalizedOrigin)
		historyViewModel.invalidateFavicons(forOrigin: normalizedOrigin, profileID: profileID)
		if profileID == state.activeProfile?.id {
			layout.sidebar.model.invalidateAsyncFavicons(forOrigin: normalizedOrigin)
		}
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		historySyncGeneration &+= 1
		historyViewModel.notifyHistoryMutated(profileID: profileID, allowWipingLoadedPages: true)
		refresh()
	}

	func handleSiteDataCleared(_ event: ri_event) {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return }
		let rawOrigin = event.url.map { String(cString: $0) } ?? ""
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: rawOrigin) ?? rawOrigin
		let scope = event.boolean_flag
		let succeeded = (event.code == Int32(RI_OK.rawValue))

		let key = PendingSiteClearKey(origin: normalizedOrigin, scope: scope)
		var pendingReloadTabID: UUID?
		var wasPendingAllOrigin = false
		state.profileRuntime.mutateSession(profileID) { session in
			pendingReloadTabID = session.pendingSiteDataReloadsByOriginAndScope.removeValue(forKey: key)
			if scope == Int32(RI_SITE_DATA_SCOPE_ALL.rawValue) {
				wasPendingAllOrigin = session.pendingSiteDataOrigins.remove(normalizedOrigin) != nil
			}
		}

		guard succeeded else {
			if let pendingReloadTabID, scope == Int32(RI_SITE_DATA_SCOPE_CACHE.rawValue) {
				reloadItem(pendingReloadTabID, ignoreCache: true)
			}
			return
		}

		if scope == Int32(RI_SITE_DATA_SCOPE_ALL.rawValue) || wasPendingAllOrigin {
			finalizeSiteDataCleared(profileID: profileID, normalizedOrigin: normalizedOrigin)
			return
		}
		if scope == Int32(RI_SITE_DATA_SCOPE_CACHE.rawValue) {
			if let pendingReloadTabID {
				reloadItem(pendingReloadTabID, ignoreCache: true)
			} else {
				layout.showToast("Cleared Site Cache")
			}
			return
		}
		if scope == Int32(RI_SITE_DATA_SCOPE_COOKIES.rawValue) {
			layout.showToast("Cleared Site Cookies")
			if let pendingReloadTabID {
				reloadItem(pendingReloadTabID, ignoreCache: false)
			}
		}
	}

	func handleHistoryCleared(_ event: ri_event) {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return }
		let clearedAll = (event.boolean_flag != 0)
		let succeeded = (event.code == Int32(RI_OK.rawValue))

		if clearedAll {
			state.profileRuntime.mutateSession(profileID) { $0.pendingHistoryClear = false }
			guard succeeded else { return }
			finalizeHistoryClearedAll(profileID: profileID)
			return
		}

		guard succeeded else { return }
		let deletedURL = event.url.map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		historySyncGeneration &+= 1
		if !deletedURL.isEmpty {
			historyViewModel.removeURLFromStream(deletedURL, profileID: profileID)
		} else {
			historyViewModel.notifyHistoryMutated(profileID: profileID, allowWipingLoadedPages: true)
		}
		refresh()
	}

	private func finalizeHistoryClearedAll(profileID: UUID) {
		historySyncGeneration &+= 1
		state.profileRuntime.faviconStore(forProfileID: profileID)?.clearAllCachedAssociations()
		historyViewModel.invalidateAllFavicons(profileID: profileID)
		if profileID == state.activeProfile?.id {
			layout.sidebar.model.invalidateAllAsyncFavicons()
		}
		historyViewModel.handleHistoryCleared(profileID: profileID)
		refresh()
	}

	func clearSiteCache(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      hasGranularSiteClearingAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_clear_site_cache?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cache")
		if status == RI_OK && !sdkBridge.hasNavigationLifecycleAPI {
			layout.showToast("Cleared Site Cache")
		}
	}

	func clearSiteCookies(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      hasGranularSiteClearingAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_clear_site_cookies?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cookies")
		if status == RI_OK {
			if let activeItem = state.activeItem,
			   let activeURL = activeItem.effectiveURL,
			   URLCleaner.normalizedOrigin(for: activeURL) == normalizedOrigin {
				reloadItem(activeItem.id, ignoreCache: true)
			}
			if !sdkBridge.hasNavigationLifecycleAPI {
				layout.showToast("Cleared Site Cookies")
			}
		}
	}

	func openSiteSettings(origin: String) {
		guard let settingsURL = URLCleaner.siteDetailsSettingsURL(for: origin),
		      let profile = state.activeProfile ?? state.snapshot.profiles.first,
		      let profileHandle = state.profileRuntime.handle(forProfileID: profile.id) else {
			return
		}
		var newHandle: ri_handle = 0
		let status = settingsURL.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "open site settings")
		guard status == RI_OK, newHandle != 0 else { return }
		_ = insertTodayTab(
			handle: newHandle,
			profileID: profile.id,
			sourceItem: nil,
			url: settingsURL,
			title: "Site Settings",
			insertAtTopByDefault: true,
			inBackground: false
		)
	}

	func sidebarClearSiteCache(origin: String) {
		clearSiteCache(origin: origin)
	}

	func sidebarClearSiteCookies(origin: String) {
		clearSiteCookies(origin: origin)
	}

	func sidebarOpenSiteSettings(origin: String) {
		openSiteSettings(origin: origin)
	}

	func openHistoryURL(_ url: String) {
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let profile = state.activeProfile ?? state.snapshot.profiles.first,
		      let profileHandle = state.profileRuntime.handle(forProfileID: profile.id) else { return }
		let streamTitle = historyViewModel.entries.first { $0.url == trimmed }?.title
		let title = (streamTitle?.isEmpty == false ? streamTitle : nil) ?? trimmed
		var newHandle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "open history URL")
		guard status == RI_OK, newHandle != 0 else { return }
		_ = insertTodayTab(
			handle: newHandle,
			profileID: profile.id,
			sourceItem: nil,
			url: trimmed,
			title: title,
			insertAtTopByDefault: true,
			inBackground: false
		)
	}

	func deleteHistoryURL(_ url: String, profileID: UUID) {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty else { return }
		if hasHistoryDeleteURLAPI,
		   state.isProfileReady(profileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
			let status = trimmedURL.withCString { cURL in
				api.pointee.profile_delete_history_url?(profileHandle, cURL) ?? RI_UNSUPPORTED
			}
			report(status, operation: "delete Chromium history URL")
			if sdkBridge.hasNavigationLifecycleAPI {
				// Wait for async RI_HISTORY_CLEARED before mutating history stream UI.
				return
			}
		}
		historySyncGeneration &+= 1
		historyViewModel.removeURLFromStream(trimmedURL, profileID: profileID)
		refresh()
	}

	func clearHistory() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		clearHistory(for: profileID)
	}

	func clearHistory(for profileID: UUID) {
		if hasHistoryClearAPI,
		   state.isProfileReady(profileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
			if sdkBridge.hasNavigationLifecycleAPI {
				state.profileRuntime.mutateSession(profileID) { $0.pendingHistoryClear = true }
			}
			let status = api.pointee.profile_clear_history?(profileHandle) ?? RI_UNSUPPORTED
			report(status, operation: "clear Chromium history")
			if sdkBridge.hasNavigationLifecycleAPI {
				if status == RI_OK {
					// Wait for async RI_HISTORY_CLEARED before clearing UI & caches.
					return
				}
				state.profileRuntime.mutateSession(profileID) { $0.pendingHistoryClear = false }
				return
			}
		}
		finalizeHistoryClearedAll(profileID: profileID)
	}

	// MARK: - Live Chromium History Sessions

	var hasHistorySessionAPI: Bool {
		hasAPIField(\.history_cancel)
			&& api.pointee.history_open != nil
			&& api.pointee.history_close != nil
			&& api.pointee.history_query != nil
			&& api.pointee.history_cancel != nil
	}

	@discardableResult
	func ensureHistorySession(for profileID: UUID) -> ri_handle? {
		if let existing = state.profileRuntime.historyHandle(forProfileID: profileID), existing != 0 {
			return existing
		}
		guard hasHistorySessionAPI,
		      let openHistory = api.pointee.history_open,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return nil
		}
		var sessionHandle: ri_handle = 0
		let status = openHistory(
			profileHandle,
			receiveHistoryPage,
			Unmanaged.passUnretained(self).toOpaque(),
			&sessionHandle
		)
		if status == RI_UNSUPPORTED {
			return nil
		}
		report(status, operation: "open history session")
		guard status == RI_OK, sessionHandle != 0 else { return nil }
		state.profileRuntime.mutateSession(profileID) { $0.historyHandle = sessionHandle }
		return sessionHandle
	}

	func syncHistorySessionsAndViewModel(force: Bool = false) {
		for session in state.profileRuntime.allSessions {
			guard let sessionHandle = session.historyHandle else { continue }
			let profileStillOpen = (session.handle != 0)
			if !profileStillOpen || !session.isReady {
				state.profileRuntime.mutateSession(session.profileID) { $0.historyHandle = nil }
				historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != session.profileID }
				if profileStillOpen {
					_ = api.pointee.history_close?(sessionHandle)
				}
			}
		}

		let activeProfileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id
		let liveSupported: Bool
		if let activeProfileID, hasHistorySessionAPI, state.isProfileReady(activeProfileID) {
			if state.profileRuntime.historyHandle(forProfileID: activeProfileID) != nil {
				liveSupported = true
			} else if force || historyViewModel.isVisible {
				liveSupported = ensureHistorySession(for: activeProfileID) != nil
			} else {
				liveSupported = false
			}
		} else {
			liveSupported = false
		}

		let historyVisible = historyViewModel.isVisible
		if !force
			&& !historyVisible
			&& activeProfileID == lastSyncedHistoryProfileID
			&& historySyncGeneration == lastSyncedHistoryGeneration
			&& liveSupported == lastSyncedHistoryLiveSupported {
			return
		}

		lastSyncedHistoryProfileID = activeProfileID
		lastSyncedHistoryGeneration = historySyncGeneration
		lastSyncedHistoryLiveSupported = liveSupported
		historyViewModel.syncContext(
			profileID: activeProfileID,
			liveSupported: liveSupported
		)
	}

	func receiveHistory(_ page: ri_history_page) {
		guard Int(page.struct_size) >= MemoryLayout<ri_history_page>.size else { return }
		guard let profileID = historyRequestProfilesByID.removeValue(forKey: page.request_id),
		      state.profileRuntime.historyHandle(forProfileID: profileID) == page.session else {
			return
		}
		var items: [HistoryStreamItem] = []
		if let entriesPtr = page.entries, page.count > 0 {
			items.reserveCapacity(page.count)
			let buffer = UnsafeBufferPointer(start: entriesPtr, count: page.count)
			for entry in buffer {
				let url = entry.url.map { String(cString: $0) } ?? ""
				guard !url.isEmpty else { continue }
				let title = entry.title.map { String(cString: $0) } ?? ""
				let visitDate = Date(timeIntervalSince1970: Double(entry.visit_time_us) / 1_000_000.0)
				items.append(
					HistoryStreamItem(
						url: url,
						title: title,
						visitedAt: visitDate,
						visitTimeMicroseconds: entry.visit_time_us,
						visitCount: Int(entry.visit_count)
					)
				)
			}
		}
		historyViewModel.receiveHistoryPage(
			profileID: profileID,
			requestID: page.request_id,
			entries: items,
			nextEndTimeMicroseconds: page.next_end_time_us,
			hasMore: page.has_more != 0
		)
	}
}

extension BrowserSessionCoordinator: SidebarHistoryProvider {
	var sidebarHistoryViewModel: SidebarHistoryViewModel {
		historyViewModel
	}
}

extension BrowserSessionCoordinator: SidebarHistoryDataSource {
	func supportsLiveHistoryQueries(for profileID: UUID) -> Bool {
		guard hasHistorySessionAPI, state.isProfileReady(profileID) else { return false }
		return ensureHistorySession(for: profileID) != nil
	}

	func queryHistory(
		requestID: UInt64,
		profileID: UUID,
		query: String,
		endTimeMicroseconds: Int64,
		maxCount: UInt32
	) -> Bool {
		guard hasHistorySessionAPI,
		      let queryFn = api.pointee.history_query,
		      let session = ensureHistorySession(for: profileID) else {
			return false
		}
		historyRequestProfilesByID[requestID] = profileID
		let status = query.withCString { cQuery in
			queryFn(session, requestID, cQuery, endTimeMicroseconds, maxCount)
		}
		if status != RI_OK {
			historyRequestProfilesByID.removeValue(forKey: requestID)
			if status != RI_UNSUPPORTED {
				report(status, operation: "query Chromium history")
			}
			return false
		}
		return true
	}

	func cancelHistoryQueries(for profileID: UUID) {
		historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != profileID }
		guard hasHistorySessionAPI, let session = state.profileRuntime.historyHandle(forProfileID: profileID) else { return }
		let status = api.pointee.history_cancel?(session) ?? RI_UNSUPPORTED
		if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "cancel Chromium history query")
		}
	}

	func cachedFavicon(for url: String, profileID: UUID) -> NSImage? {
		state.profileRuntime.faviconStore(forProfileID: profileID)?.image(forPageURL: url, allowOriginFallback: true)
	}

	func requestFavicon(for url: String, profileID: UUID, completion: @escaping (NSImage?) -> Void) {
		guard let favStore = state.profileRuntime.faviconStore(forProfileID: profileID) else {
			completion(nil)
			return
		}
		favStore.requestImage(forPageURL: url, allowOriginFallback: true, completion: completion)
	}
}

extension BrowserSessionCoordinator: SidebarSpacesDataProvider {
	func allSpaceCardPreviews() -> [SpaceCardPreviewData] {
		let spaceItems = state.sidebarSpaces()
		let recordsByID = Dictionary(uniqueKeysWithValues: state.snapshot.spaces.map { ($0.id, $0) })
		let recoveryStates = recoveryMonitor.nonHealthyStates
		return spaceItems.map { item in
			let record = recordsByID[item.id]
			return SpaceCardPreviewData(
				space: item,
				activeItemID: record?.activeItemID,
				pinnedNodes: state.sidebarTreeNodes(for: record, section: .pinned, recoveryStates: recoveryStates),
				todayNodes: state.sidebarTreeNodes(for: record, section: .today, recoveryStates: recoveryStates)
			)
		}
	}
}

// MARK: - Sidebar Mini Media Player

private var miniPlayerTrackerAssociationKey: UInt8 = 0

extension BrowserSessionCoordinator: SidebarMiniPlayerDelegate {
	var miniPlayerTracker: SidebarMiniPlayerTracker {
		if let existing = objc_getAssociatedObject(self, &miniPlayerTrackerAssociationKey) as? SidebarMiniPlayerTracker {
			return existing
		}
		let created = SidebarMiniPlayerTracker()
		objc_setAssociatedObject(
			self,
			&miniPlayerTrackerAssociationKey,
			created,
			.OBJC_ASSOCIATION_RETAIN_NONATOMIC
		)
		return created
	}

	var miniPlayerItem: SidebarMiniPlayerItem? {
		miniPlayerTracker.currentItem
	}

	func reconcileMiniPlayerState() {
		let activeProfileID = state.activeProfile?.id
			?? state.activeSpace?.profileID
			?? state.snapshot.profiles.first?.id
		let activeItemID = state.activeItem?.id
		let spacesByID = Dictionary(uniqueKeysWithValues: state.snapshot.spaces.map { ($0.id, $0) })
		var candidates: [SidebarMiniPlayerCandidate] = []
		candidates.reserveCapacity(state.tabRuntime.allRuntimes.count)
		for runtime in state.tabRuntime.allRuntimes {
			guard let item = state.item(for: runtime.itemID), item.kind == .tab else { continue }
			let resolvedURL = runtime.committedURL ?? item.effectiveURL ?? ""
			let observedTitle = runtime.observedTitle(matching: resolvedURL)
			let resolvedTitle = observedTitle ?? item.displayTitle
			let spaceName = item.spaceID.flatMap { spacesByID[$0]?.name }
			candidates.append(
				SidebarMiniPlayerCandidate(
					itemID: item.id,
					handle: runtime.handle,
					profileID: item.profileID,
					spaceID: item.spaceID,
					spaceName: spaceName,
					title: resolvedTitle,
					urlString: resolvedURL,
					favicon: state.resolvedFavicon(for: item),
					isAudible: runtime.isAudible,
					isMuted: runtime.isMuted,
					isPictureInPicture: runtime.isPictureInPicture,
					lastActiveAt: item.lastActiveAt
				)
			)
		}
		miniPlayerTracker.reconcile(
			activeProfileID: activeProfileID,
			activeItemID: activeItemID,
			candidates: candidates
		)
	}

	func sidebarMiniPlayerItem() -> SidebarMiniPlayerItem? {
		miniPlayerTracker.currentItem
	}

	func sidebarMiniPlayerActivateTab(_ itemID: UUID) {
		activateItem(itemID)
	}

	func sidebarMiniPlayerPerform(_ action: SidebarMiniPlayerAction, forItemID itemID: UUID) {
		guard let runtime = state.tabRuntime.runtime(forItemID: itemID),
		      let item = state.item(for: itemID),
		      item.kind == .tab else {
			return
		}
		let handle = runtime.handle
		let resolvedURL = runtime.committedURL ?? item.effectiveURL ?? ""

		switch action {
		case .togglePlayPause:
			let currentlyPlaying = miniPlayerTracker.currentItem?.itemID == itemID
				? (miniPlayerTracker.currentItem?.isPlaying ?? runtime.isAudible)
				: runtime.isAudible
			miniPlayerTracker.recordPlayPauseIntent(
				itemID: itemID,
				handle: handle,
				profileID: item.profileID,
				urlString: resolvedURL,
				currentlyPlaying: currentlyPlaying
			)
			let script = SidebarMiniPlayerMediaScript.togglePlayPauseScript(preferPause: currentlyPlaying)
			_ = evaluateJavaScript(tabHandle: handle, itemID: itemID, script: script) { [weak self] outcome in
				guard let self,
				      case .succeeded(let payload) = outcome,
				      let reportedPlaying = SidebarMiniPlayerMediaScript.parseReportedPlaybackState(from: payload) else {
					return
				}
				guard self.state.tabRuntime.handle(forItemID: itemID) == handle else { return }
				self.miniPlayerTracker.applyPlayPauseScriptResult(
					itemID: itemID,
					handle: handle,
					reportedPlaying: reportedPlaying
				)
				self.refresh()
			}
			refresh()

		case .previousTrack:
			miniPlayerTracker.recordTrackControl(
				itemID: itemID,
				handle: handle,
				profileID: item.profileID,
				urlString: resolvedURL
			)
			_ = evaluateJavaScript(
				tabHandle: handle,
				itemID: itemID,
				script: SidebarMiniPlayerMediaScript.previousTrackScript
			) { _ in }
			refresh()

		case .nextTrack:
			miniPlayerTracker.recordTrackControl(
				itemID: itemID,
				handle: handle,
				profileID: item.profileID,
				urlString: resolvedURL
			)
			_ = evaluateJavaScript(
				tabHandle: handle,
				itemID: itemID,
				script: SidebarMiniPlayerMediaScript.nextTrackScript
			) { _ in }
			refresh()

		case .togglePictureInPicture:
			if runtime.isPictureInPicture {
				_ = exitPictureInPicture(forItemID: itemID)
				return
			}
			_ = evaluateJavaScript(
				tabHandle: handle,
				itemID: itemID,
				script: SidebarMiniPlayerMediaScript.togglePictureInPictureScript
			) { _ in }
		}
	}

	func sidebarMiniPlayerToggleMute(_ itemID: UUID) {
		toggleMuteItem(itemID)
	}

	func sidebarMiniPlayerCloseTab(_ itemID: UUID) {
		let runtime = state.tabRuntime.runtime(forItemID: itemID)
		if let handle = runtime?.handle {
			let pauseScript = "document.querySelectorAll('video,audio').forEach(el => { try { el.pause(); } catch (_) {} });"
			_ = evaluateJavaScript(tabHandle: handle, itemID: itemID, script: pauseScript) { _ in }
			if !(runtime?.isMuted ?? false) {
				_ = api.pointee.tab_set_muted?(handle, 1)
				state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.isMuted = true }
			}
		}
		miniPlayerTracker.recordDismissed(itemID, handle: runtime?.handle)
		refresh()
	}
}
