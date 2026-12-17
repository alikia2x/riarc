import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Downloads

	func cancelDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_cancel?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "cancel download")
	}

	func pauseDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_pause?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "pause download")
	}

	func resumeDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_resume?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "resume download")
	}

	func revealDownloadInFinder(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      !record.targetPath.isEmpty,
		      FileManager.default.fileExists(atPath: record.targetPath) else {
			return
		}
		let url = URL(fileURLWithPath: record.targetPath)
		NSWorkspace.shared.activateFileViewerSelecting([url])
	}

	func openDownloadedFile(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      let url = record.finderDragURL else {
			return
		}
		NSWorkspace.shared.open(url)
	}

	func removeDownload(_ id: UUID) {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }) else { return }
		pendingThrottledDownloads.removeValue(forKey: id)
		lastDownloadFlushAtByRecordID.removeValue(forKey: id)
		if record.state == .inProgress {
			if let sdkID = record.sdkDownloadID, state.downloadRecordIDsBySDKID[sdkID] == id {
				state.markSDKDownloadRemoved(sdkID)
				cancelDownload(id)
				state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
		}
		let associatedTabID = state.downloadTabItemIDsByRecordID.removeValue(forKey: id)
		state.downloadProfileIDsByRecordID.removeValue(forKey: id)
		state.dismissedStackDownloadIDs.remove(id)
		do {
			try store.deleteDownload(id: id)
			state.snapshot.downloads.removeAll { $0.id == id }
			let refreshed = try store.loadSnapshotDownloads(
				profileID: record.profileID,
				limit: WorkspaceStore.snapshotDownloadLimitPerProfile
			)
			replaceProfileDownloads(profileID: record.profileID, downloads: refreshed)
			if let associatedTabID {
				syncDownloadExemption(forTabItemID: associatedTabID)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "remove download")
		}
	}

	func clearCompletedDownloads() {
		flushPendingDownloadUpdates(performRefresh: false)
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let survivingActiveIDs = Set(
			state.snapshot.downloads
				.filter { $0.profileID == profileID && $0.state == .inProgress }
				.map(\.id)
		)
		var clearedIDs = Set(
			state.snapshot.downloads
				.filter { $0.profileID == profileID && $0.state != .inProgress }
				.map(\.id)
		)
		for (recordID, trackedProfileID) in state.downloadProfileIDsByRecordID
			where trackedProfileID == profileID && !survivingActiveIDs.contains(recordID) {
			clearedIDs.insert(recordID)
		}
		do {
			try store.clearCompletedDownloads(profileID: profileID)
			state.snapshot.downloads.removeAll {
				$0.profileID == profileID && !survivingActiveIDs.contains($0.id)
			}
			state.dismissedStackDownloadIDs.subtract(clearedIDs)
			for recordID in clearedIDs {
				state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
				state.downloadProfileIDsByRecordID.removeValue(forKey: recordID)
			}
			for (sdkID, recordID) in state.downloadRecordIDsBySDKID where clearedIDs.contains(recordID) {
				state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "clear completed downloads")
		}
	}

	func dismissDownloadFromStack(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state != .inProgress else {
			return
		}
		state.downloadProfileIDsByRecordID[id] = record.profileID
		state.dismissedStackDownloadIDs.insert(id)
		refresh()
	}

	func clearDownloadTabAssociations<S: Sequence>(forItemIDs itemIDs: S) where S.Element == UUID {
		let itemIDSet = Set(itemIDs)
		guard !itemIDSet.isEmpty else { return }
		for (recordID, tabID) in state.downloadTabItemIDsByRecordID where itemIDSet.contains(tabID) {
			state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
		}
	}

	func hasActiveDownload(forTabItemID itemID: UUID) -> Bool {
		let inProgressIDs = Set(
			state.snapshot.downloads
				.filter { $0.state == .inProgress }
				.map(\.id)
		)
		return state.downloadTabItemIDsByRecordID.contains { recordID, tabID in
			tabID == itemID && inProgressIDs.contains(recordID)
		}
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
		guard let handle = state.tabHandles[itemID] else { return }
		var currentMuted: Int32 = (state.liveTabStates[itemID]?.isMuted == true) ? 1 : 0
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
		state.liveTabStates[itemID]?.isMuted = (nextMuted != 0)
		refresh()
	}

	func openFindBar() {
		guard let activeID = state.activeItem?.id,
		      state.tabHandles[activeID] != nil,
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		state.liveTabStates[activeID]?.findState.isVisible = true
		layout.stage.findModel.pendingFocusRequest = true
		syncStageOverlays()
		layout.stage.focusFindBar()
	}

	func findInActiveTab(query: String, forward: Bool = true, matchCase: Bool = false, findNext: Bool = false) {
		guard let activeID = state.activeItem?.id,
		      let handle = state.tabHandles[activeID],
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		var findState = state.liveTabStates[activeID]?.findState ?? TabFindState()
		findState.isVisible = true
		findState.query = query
		findState.matchCase = matchCase
		if query.isEmpty {
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
			_ = api.pointee.tab_stop_find?(handle, 1)
			syncStageOverlays()
			return
		}
		findState.isSearching = true
		state.liveTabStates[activeID]?.findState = findState
		let status = query.withCString {
			api.pointee.tab_find?(handle, $0, forward ? 1 : 0, matchCase ? 1 : 0, findNext ? 1 : 0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "find in page")
		syncStageOverlays()
	}

	func stopFindInActiveTab(clearSelection: Bool = true) {
		guard let activeID = state.activeItem?.id, let handle = state.tabHandles[activeID] else { return }
		_ = api.pointee.tab_stop_find?(handle, clearSelection ? 1 : 0)
		if var findState = state.liveTabStates[activeID]?.findState {
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
		}
		syncStageOverlays()
	}

	func dismissFindBar() {
		guard let activeID = state.activeItem?.id, let handle = state.tabHandles[activeID] else {
			layout.stage.setFindState(TabFindState())
			return
		}
		_ = api.pointee.tab_stop_find?(handle, 1)
		if var findState = state.liveTabStates[activeID]?.findState {
			findState.isVisible = false
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
		}
		syncStageOverlays()
		if state.activeAttachedHandle == handle {
			_ = api.pointee.tab_focus?(handle)
		}
	}

	private func currentZoomFactor(for itemID: UUID) -> Double {
		if let handle = state.tabHandles[itemID], let getZoom = api.pointee.tab_get_zoom {
			var queried = 0.0
			if getZoom(handle, &queried) == RI_OK, queried.isFinite, queried > 0 {
				return queried
			}
		}
		return state.liveTabStates[itemID]?.zoomFactor ?? 1.0
	}

	func zoomInActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabHandles[activeID] != nil else { return }
		let current = currentZoomFactor(for: activeID)
		let epsilon = 0.001
		let next = Self.zoomSteps.first(where: { $0 > current + epsilon }) ?? (Self.zoomSteps.last ?? 5.0)
		setZoomActiveTab(next)
	}

	func zoomOutActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabHandles[activeID] != nil else { return }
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
		      let handle = state.tabHandles[activeID] else { return }
		let status = api.pointee.tab_set_zoom?(handle, factor) ?? RI_UNSUPPORTED
		report(status, operation: "set tab zoom")
		guard status == RI_OK else { return }
		state.liveTabStates[activeID]?.zoomFactor = factor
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
		} else {
			for (itemID, var runtime) in state.liveTabStates {
				if let index = runtime.pendingPermissions.firstIndex(where: { $0.requestID == requestID }) {
					runtime.pendingPermissions.remove(at: index)
					state.liveTabStates[itemID] = runtime
					matchedItemID = itemID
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
		state.pendingInspectDevToolsHandles.remove(handle)
		let detached: Int32 = sdkBridge.hasDevToolsHostingAPI ? 0 : 1
		let status = api.pointee.tab_show_devtools?(handle, detached) ?? RI_UNSUPPORTED
		report(status, operation: "show devtools")
		if status == RI_OK {
			state.legacyDevToolsOpenByTabHandle[handle] = true
			updateMainMenuValidation()
			refresh()
		}
	}

	func closeDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		state.pendingInspectDevToolsHandles.remove(handle)
		state.activeDevToolsPanelByTabHandle.removeValue(forKey: handle)
		let status = api.pointee.tab_close_devtools?(handle) ?? RI_UNSUPPORTED
		report(status, operation: "close devtools")
		if status == RI_OK {
			state.legacyDevToolsOpenByTabHandle[handle] = false
			updateMainMenuValidation()
			refresh()
		}
	}

	func inspectElementInActiveTab(x: Int32, y: Int32) {
		guard let handle = state.activeAttachedHandle else { return }
		state.pendingInspectDevToolsHandles.remove(handle)
		let status = api.pointee.tab_inspect_element_at?(handle, x, y) ?? RI_UNSUPPORTED
		if status == RI_OK {
			state.legacyDevToolsOpenByTabHandle[handle] = true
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
		if action == .inspect {
			state.pendingInspectDevToolsHandles.insert(handle)
		} else {
			state.pendingInspectDevToolsHandles.remove(handle)
		}
		if hasDevToolsPanelsAPI {
			let status = sdkBridge.performDevToolsAction(action, forTab: handle)
			report(status, operation: "perform devtools action")
			if status == RI_OK {
				switch action {
				case .showConsole:
					state.activeDevToolsPanelByTabHandle[handle] = .console
				case .showNetwork:
					state.activeDevToolsPanelByTabHandle[handle] = .network
				case .inspect:
					state.activeDevToolsPanelByTabHandle[handle] = .inspect
				case .show, .showElements, .toggle:
					break
				}
				updateMainMenuValidation()
				refresh()
			} else if action == .inspect {
				state.pendingInspectDevToolsHandles.remove(handle)
			}
			return
		}
		switch action {
		case .toggle:
			toggleDevToolsForActiveTab()
		case .showConsole:
			state.activeDevToolsPanelByTabHandle[handle] = .console
			showDevToolsForActiveTab()
		case .showNetwork:
			state.activeDevToolsPanelByTabHandle[handle] = .network
			showDevToolsForActiveTab()
		case .inspect:
			state.activeDevToolsPanelByTabHandle[handle] = .inspect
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
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabHandles[$0.id] }) else {
			return nil
		}
		let info = sdkBridge.securityInfo(forTab: handle)
		if let info {
			state.cachedSecurityInfoByTabHandle[handle] = info
		} else {
			state.cachedSecurityInfoByTabHandle.removeValue(forKey: handle)
		}
		return info
	}

	func activeSecurityInfoForRefresh(handle: ri_handle?) -> SDKSecurityInfo? {
		guard let handle else { return nil }
		if let cached = state.cachedSecurityInfoByTabHandle[handle] {
			return cached
		}
		guard isAnySiteControlsSurfaceOpen || state.isDeveloperModeEnabled else {
			return nil
		}
		let info = sdkBridge.securityInfo(forTab: handle)
		if let info {
			state.cachedSecurityInfoByTabHandle[handle] = info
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
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabHandles[$0.id] }) else {
			return .empty
		}
		return sdkBridge.navigationStack(forTab: handle)
	}

	func navigationStack(forItemID itemID: UUID) -> SDKNavigationStack {
		guard let handle = state.tabHandles[itemID] else {
			return .empty
		}
		return sdkBridge.navigationStack(forTab: handle)
	}

	func goToNavigationIndexInActiveTab(_ index: Int) {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabHandles[$0.id] }) else {
			return
		}
		let status = sdkBridge.goToNavigationIndex(index, forTab: handle)
		report(status, operation: "go to navigation index")
	}

	func goToNavigationIndex(_ index: Int, forItemID itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		guard let handle = state.tabHandles[itemID] else { return }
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
		   let profileHandle = state.profileHandles[profileID] {
			let status = origin.withCString { cOrigin in
				api.pointee.profile_clear_site_cache?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
			}
			report(status, operation: "clear Chromium site cache before reload")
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
		      let profileHandle = state.profileHandles[profileID] else {
			return
		}
		let status = origin.withCString { cOrigin in
			api.pointee.profile_clear_site_cookies?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cookies before reload")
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
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(url) : url
		copyTextToPasteboard(output)
		state.copiedCleanURLToken &+= 1
		layout.showToast(
			"Copied Current URL",
			duration: 2.5,
			shareURL: SidebarSplitShareHelper.shareableURL(for: output)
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
		copyTextToPasteboard(markdown)
		layout.showToast("Copied Markdown URL")
	}

	func showHistoryView() {
		try? reloadSnapshot(refreshing: [.history])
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
			try? reloadSnapshot(refreshing: [.history])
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

	private static let managedPermissionTypes: [ri_permission_type] = [
		RI_PERMISSION_GEOLOCATION,
		RI_PERMISSION_NOTIFICATIONS,
		RI_PERMISSION_AUDIO_CAPTURE,
		RI_PERMISSION_VIDEO_CAPTURE
	]

	func invalidateActiveSitePermissionsCache() {
		cachedSitePermissionsKey = nil
		cachedSitePermissions = []
	}

	func refreshActiveSitePermissions() {
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		if let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabHandles[$0.id] }) {
			if let info = sdkBridge.securityInfo(forTab: handle) {
				state.cachedSecurityInfoByTabHandle[handle] = info
			} else {
				state.cachedSecurityInfoByTabHandle.removeValue(forKey: handle)
			}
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
		      let profileHandle = state.profileHandles[profileID],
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
		      let profileHandle = state.profileHandles[profileID],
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
		      let profileHandle = state.profileHandles[profileID],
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
		   let profileHandle = state.profileHandles[profileID] {
			let clearStatus = normalizedOrigin.withCString { cOrigin in
				api.pointee.profile_clear_site_data?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
			}
			report(clearStatus, operation: "clear Chromium site data")
		}
		do {
			try store.deleteOriginHistory(profileID: profileID, origin: normalizedOrigin)
			let refreshed = try store.listHistoryEntries(
				profileID: profileID,
				limit: WorkspaceStore.snapshotHistoryLimitPerProfile
			)
			replaceProfileHistoryEntries(profileID: profileID, entries: refreshed)
		} catch {
			reportStoreError(error, operation: "clear site data")
			return
		}

		for itemID in state.tabHandles.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
			guard let handle = state.tabHandles[itemID],
			      let item = state.item(for: itemID),
			      item.profileID == profileID,
			      let itemURL = item.effectiveURL,
			      URLCleaner.normalizedOrigin(for: itemURL) == normalizedOrigin else {
				continue
			}
			let zoomStatus = api.pointee.tab_set_zoom?(handle, 1.0) ?? RI_UNSUPPORTED
			if zoomStatus == RI_OK {
				state.liveTabStates[itemID]?.zoomFactor = 1.0
				tabPreviewCache.remove(itemID)
			}
		}
		state.faviconStores[profileID]?.clearOrigin(normalizedOrigin)
		for item in state.snapshot.items where item.profileID == profileID {
			let matchesEffective = item.effectiveURL.flatMap { URLCleaner.normalizedOrigin(for: $0) } == normalizedOrigin
			let matchesAnchor = item.anchorURL.flatMap { URLCleaner.normalizedOrigin(for: $0) } == normalizedOrigin
			let matchesCurrent = item.currentURL.flatMap { URLCleaner.normalizedOrigin(for: $0) } == normalizedOrigin
			if matchesEffective || matchesAnchor || matchesCurrent {
				state.faviconImagesByItemID.removeValue(forKey: item.id)
			}
		}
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

	func clearSiteCache(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      hasGranularSiteClearingAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileHandles[profileID] else {
			return
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_clear_site_cache?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cache")
		if status == RI_OK {
			layout.showToast("Cleared Site Cache")
		}
	}

	func clearSiteCookies(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      hasGranularSiteClearingAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileHandles[profileID] else {
			return
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_clear_site_cookies?(profileHandle, cOrigin) ?? RI_UNSUPPORTED
		}
		report(status, operation: "clear Chromium site cookies")
		if status == RI_OK {
			layout.showToast("Cleared Site Cookies")
		}
	}

	func openSiteSettings(origin: String) {
		guard let settingsURL = URLCleaner.siteDetailsSettingsURL(for: origin),
		      let profile = state.activeProfile ?? state.snapshot.profiles.first,
		      let profileHandle = state.profileHandles[profile.id] else {
			return
		}
		var newHandle: ri_handle = 0
		let status = settingsURL.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "open site settings")
		guard status == RI_OK, newHandle != 0 else { return }
		insertTodayTab(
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
		      let profileHandle = state.profileHandles[profile.id] else { return }
		let streamTitle = historyViewModel.entries.first { $0.url == trimmed }?.title
		let snapshotTitle = state.snapshot.historyEntries.first {
			$0.profileID == profile.id && $0.url == trimmed
		}?.title
		let matchingTitle = (streamTitle?.isEmpty == false ? streamTitle : nil) ?? snapshotTitle
		let title = matchingTitle.flatMap { $0.isEmpty ? nil : $0 } ?? trimmed
		var newHandle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "open history URL")
		guard status == RI_OK, newHandle != 0 else { return }
		insertTodayTab(
			handle: newHandle,
			profileID: profile.id,
			sourceItem: nil,
			url: trimmed,
			title: title,
			insertAtTopByDefault: true,
			inBackground: false
		)
	}

	func deleteHistoryEntry(_ id: UUID) {
		let existingEntry = state.snapshot.historyEntries.first(where: { $0.id == id })
		let entryProfileID = existingEntry?.profileID
			?? state.activeProfile?.id
			?? state.snapshot.profiles.first?.id
		let entryURL = existingEntry?.url
		if let entryProfileID, let entryURL, !entryURL.isEmpty {
			deleteHistoryURL(entryURL, fallbackRecordID: id, profileID: entryProfileID)
			return
		}
		do {
			try store.deleteHistoryEntry(id: id)
			state.snapshot.historyEntries.removeAll { $0.id == id }
			if let entryProfileID {
				let refreshed = try store.listHistoryEntries(
					profileID: entryProfileID,
					limit: WorkspaceStore.snapshotHistoryLimitPerProfile
				)
				replaceProfileHistoryEntries(profileID: entryProfileID, entries: refreshed)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "delete history entry")
		}
	}

	func deleteHistoryURL(_ url: String, fallbackRecordID: UUID?, profileID: UUID) {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty else { return }
		if hasHistoryDeleteURLAPI,
		   state.isProfileReady(profileID),
		   let profileHandle = state.profileHandles[profileID] {
			let status = trimmedURL.withCString { cURL in
				api.pointee.profile_delete_history_url?(profileHandle, cURL) ?? RI_UNSUPPORTED
			}
			report(status, operation: "delete Chromium history URL")
		}
		do {
			var idsToDelete: Set<UUID> = []
			if let fallbackRecordID {
				idsToDelete.insert(fallbackRecordID)
			}
			for entry in state.snapshot.historyEntries where entry.profileID == profileID && entry.url == trimmedURL {
				idsToDelete.insert(entry.id)
			}
			if idsToDelete.isEmpty {
				let matches = try store.searchHistory(profileID: profileID, query: trimmedURL, limit: 100)
				for match in matches where match.url == trimmedURL {
					idsToDelete.insert(match.id)
				}
			}
			for recordID in idsToDelete {
				try? store.deleteHistoryEntry(id: recordID)
			}
			state.snapshot.historyEntries.removeAll {
				idsToDelete.contains($0.id) || ($0.profileID == profileID && $0.url == trimmedURL)
			}
			let refreshed = try store.listHistoryEntries(
				profileID: profileID,
				limit: WorkspaceStore.snapshotHistoryLimitPerProfile
			)
			replaceProfileHistoryEntries(profileID: profileID, entries: refreshed)
		} catch {
			reportStoreError(error, operation: "delete history URL")
		}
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
		   let profileHandle = state.profileHandles[profileID] {
			let status = api.pointee.profile_clear_history?(profileHandle) ?? RI_UNSUPPORTED
			report(status, operation: "clear Chromium history")
		}
		do {
			try store.clearHistory(profileID: profileID)
			state.snapshot.historyEntries.removeAll { $0.profileID == profileID }
			historySyncGeneration &+= 1
		} catch {
			reportStoreError(error, operation: "clear history")
		}
		state.faviconStores[profileID]?.clearAllCachedAssociations()
		for item in state.snapshot.items where item.profileID == profileID && state.tabHandles[item.id] == nil {
			state.faviconImagesByItemID.removeValue(forKey: item.id)
		}
		historyViewModel.invalidateAllFavicons(profileID: profileID)
		if profileID == state.activeProfile?.id {
			layout.sidebar.model.invalidateAllAsyncFavicons()
		}
		historyViewModel.handleHistoryCleared(profileID: profileID)
		refresh()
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
		if let existing = state.historyHandles[profileID], existing != 0 {
			return existing
		}
		guard hasHistorySessionAPI,
		      let openHistory = api.pointee.history_open,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileHandles[profileID] else {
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
		state.historyHandles[profileID] = sessionHandle
		return sessionHandle
	}

	func syncHistorySessionsAndViewModel(force: Bool = false) {
		if !state.historyHandles.isEmpty {
			for (profileID, sessionHandle) in Array(state.historyHandles) {
				let profileStillOpen = state.profileHandles[profileID] != nil
				let profileReady = state.isProfileReady(profileID)
				if !profileStillOpen || !profileReady {
					state.historyHandles.removeValue(forKey: profileID)
					historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != profileID }
					if profileStillOpen {
						_ = api.pointee.history_close?(sessionHandle)
					}
				}
			}
		}

		let activeProfileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id
		let liveSupported: Bool
		if let activeProfileID, hasHistorySessionAPI, state.isProfileReady(activeProfileID) {
			if state.historyHandles[activeProfileID] != nil {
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

		let fallbackEntries: [HistoryEntryRecord]
		if let activeProfileID, (historyVisible || force || !liveSupported) {
			fallbackEntries = Array(
				state.snapshot.historyEntries
					.filter { $0.profileID == activeProfileID }
					.prefix(WorkspaceStore.snapshotHistoryLimitPerProfile)
			)
		} else {
			fallbackEntries = []
		}
		lastSyncedHistoryProfileID = activeProfileID
		lastSyncedHistoryGeneration = historySyncGeneration
		lastSyncedHistoryLiveSupported = liveSupported
		historyViewModel.syncContext(
			profileID: activeProfileID,
			fallbackEntries: fallbackEntries,
			liveSupported: liveSupported
		)
	}

	func receiveHistory(_ page: ri_history_page) {
		guard Int(page.struct_size) >= MemoryLayout<ri_history_page>.size else { return }
		guard let profileID = historyRequestProfilesByID.removeValue(forKey: page.request_id),
		      state.historyHandles[profileID] == page.session else {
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

	// MARK: - Incremental History & Permission Cache Helpers

	func applyIncrementalHistoryTitleUpdate(profileID: UUID, url: String, title: String) {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty, !title.isEmpty else { return }
		historySyncGeneration &+= 1
		for index in state.snapshot.historyEntries.indices {
			if state.snapshot.historyEntries[index].profileID == profileID
				&& state.snapshot.historyEntries[index].url == trimmedURL {
				state.snapshot.historyEntries[index].title = title
			}
		}
		historyViewModel.updateTitleInStream(title, forURL: trimmedURL, profileID: profileID)
	}

	func applyIncrementalHistoryVisit(_ entry: HistoryEntryRecord) {
		historySyncGeneration &+= 1
		state.snapshot.historyEntries.removeAll {
			$0.id == entry.id || ($0.profileID == entry.profileID && $0.url == entry.url)
		}
		var profileEntries = state.snapshot.historyEntries.filter { $0.profileID == entry.profileID }
		profileEntries.append(entry)
		profileEntries.sort {
			if $0.lastVisitedAt != $1.lastVisitedAt {
				return $0.lastVisitedAt > $1.lastVisitedAt
			}
			return $0.id.uuidString < $1.id.uuidString
		}
		if profileEntries.count > WorkspaceStore.snapshotHistoryLimitPerProfile {
			profileEntries = Array(profileEntries.prefix(WorkspaceStore.snapshotHistoryLimitPerProfile))
		}
		replaceProfileHistoryEntries(profileID: entry.profileID, entries: profileEntries)
		historyViewModel.notifyHistoryMutated(profileID: entry.profileID)
	}

	func applyIncrementalDownloadUpdate(_ record: DownloadRecord) {
		var profileDownloads = state.snapshot.downloads.filter {
			$0.profileID == record.profileID && $0.id != record.id
		}
		profileDownloads.append(record)
		let bounded = DownloadRecord.boundedForSnapshot(
			profileDownloads,
			limit: WorkspaceStore.snapshotDownloadLimitPerProfile
		)
		replaceProfileDownloads(profileID: record.profileID, downloads: bounded)
	}

	private func replaceProfileDownloads(profileID: UUID, downloads: [DownloadRecord]) {
		state.snapshot.downloads.removeAll { $0.profileID == profileID }
		state.snapshot.downloads.append(contentsOf: downloads)
	}

	private func replaceProfileHistoryEntries(profileID: UUID, entries: [HistoryEntryRecord]) {
		historySyncGeneration &+= 1
		state.snapshot.historyEntries.removeAll { $0.profileID == profileID }
		state.snapshot.historyEntries.append(contentsOf: entries)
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
		guard hasHistorySessionAPI, let session = state.historyHandles[profileID] else { return }
		let status = api.pointee.history_cancel?(session) ?? RI_UNSUPPORTED
		if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "cancel Chromium history query")
		}
	}

	func cachedFavicon(for url: String, profileID: UUID) -> NSImage? {
		state.faviconStores[profileID]?.image(forPageURL: url, allowOriginFallback: true)
	}

	func requestFavicon(for url: String, profileID: UUID, completion: @escaping (NSImage?) -> Void) {
		guard let favStore = state.faviconStores[profileID] else {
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
