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
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }) else { return }
		if record.state == .inProgress {
			if let sdkID = record.sdkDownloadID, state.downloadRecordIDsBySDKID[sdkID] == id {
				state.markSDKDownloadRemoved(sdkID)
				cancelDownload(id)
				state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
		}
		let associatedTabID = state.downloadTabItemIDsByRecordID.removeValue(forKey: id)
		state.dismissedStackDownloadIDs.remove(id)
		do {
			try store.deleteDownload(id: id)
			state.snapshot.downloads.removeAll { $0.id == id }
			if let associatedTabID {
				syncDownloadExemption(forTabItemID: associatedTabID)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "remove download")
		}
	}

	func clearCompletedDownloads() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let clearedIDs = Set(
			state.snapshot.downloads
				.filter { $0.profileID == profileID && $0.state != .inProgress }
				.map(\.id)
		)
		do {
			try store.clearCompletedDownloads(profileID: profileID)
			state.snapshot.downloads.removeAll { clearedIDs.contains($0.id) }
			state.dismissedStackDownloadIDs.subtract(clearedIDs)
			for recordID in clearedIDs {
				state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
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
		refresh()
	}

	func respondToPermission(requestID: UInt64, decision: ri_permission_decision) {
		var matchedItemID: UUID?
		var matchedProfileID: UUID?
		var matchedPrompt: PendingPermissionPrompt?
		if var peek = state.activePeek,
		   let index = peek.pendingPermissions.firstIndex(where: { $0.requestID == requestID }) {
			matchedPrompt = peek.pendingPermissions.remove(at: index)
			matchedProfileID = peek.profileID
			state.activePeek = peek
		} else {
			for (itemID, var runtime) in state.liveTabStates {
				if let index = runtime.pendingPermissions.firstIndex(where: { $0.requestID == requestID }) {
					matchedPrompt = runtime.pendingPermissions.remove(at: index)
					state.liveTabStates[itemID] = runtime
					matchedItemID = itemID
					matchedProfileID = state.item(for: itemID)?.profileID ?? runtime.profileID
					break
				}
			}
		}
		let status = api.pointee.tab_respond_permission?(requestID, decision) ?? RI_UNSUPPORTED
		if status != RI_INVALID_HANDLE {
			report(status, operation: "respond to permission")
		}
		if let prompt = matchedPrompt,
		   let profileID = matchedProfileID,
		   decision == RI_PERMISSION_ALLOW_PERSISTENT || decision == RI_PERMISSION_DENY {
			let normalizedOrigin = URLCleaner.normalizedOrigin(for: prompt.origin)
				?? prompt.origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if !normalizedOrigin.isEmpty {
				do {
					let updatedAt = now()
					let rawDecision = Int32(decision.rawValue)
					try store.upsertSitePermission(
						profileID: profileID,
						origin: normalizedOrigin,
						permissionType: prompt.permissionType,
						decision: rawDecision,
						updatedAt: updatedAt
					)
					applyIncrementalSitePermissionUpsert(
						SitePermissionRecord(
							profileID: profileID,
							origin: normalizedOrigin,
							permissionType: prompt.permissionType,
							decision: rawDecision,
							updatedAt: updatedAt
						)
					)
					refresh()
				} catch {
					reportStoreError(error, operation: "persist site permission")
				}
			}
		}
		if matchedItemID == state.activeItem?.id || state.activePeek != nil || status == RI_INVALID_HANDLE {
			syncStageOverlays()
		}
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
		if devToolsOpenTabs.contains(handle) {
			closeDevToolsForActiveTab()
		} else {
			showDevToolsForActiveTab()
		}
	}

	func showDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = performDevToolsOpen(for: handle) {
			api.pointee.tab_show_devtools?(handle, 1) ?? RI_UNSUPPORTED
		}
		report(status, operation: "show devtools")
	}

	func closeDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = api.pointee.tab_close_devtools?(handle) ?? RI_UNSUPPORTED
		report(status, operation: "close devtools")
		if status == RI_OK {
			removeDevToolsTracking(for: handle)
			updateMainMenuValidation()
		}
	}

	func inspectElementInActiveTab(x: Int32, y: Int32) {
		guard let handle = state.activeAttachedHandle else { return }
		let status = performDevToolsOpen(for: handle) {
			api.pointee.tab_inspect_element_at?(handle, x, y) ?? RI_UNSUPPORTED
		}
		report(status, operation: "inspect element")
	}

	func performDevToolsOpen(for handle: ri_handle, action: () -> ri_status) -> ri_status {
		let windowsBefore = Set((NSApp?.windows ?? []).map(ObjectIdentifier.init))
		let status = action()
		guard status == RI_OK else { return status }
		devToolsOpenTabs.insert(handle)
		let newWindows = (NSApp?.windows ?? []).filter {
			$0 !== window && !windowsBefore.contains(ObjectIdentifier($0))
		}
		if !newWindows.isEmpty {
			observeDevToolsWindows(newWindows, for: handle)
		}
		updateMainMenuValidation()
		return status
	}

	private func observeDevToolsWindows(_ devToolsWindows: [NSWindow], for handle: ri_handle) {
		var observations = devToolsWindowObservations[handle] ?? []
		for devToolsWindow in devToolsWindows {
			let windowID = ObjectIdentifier(devToolsWindow)
			guard !observations.contains(where: { $0.windowID == windowID }) else { continue }
			let observer = NotificationCenter.default.addObserver(
				forName: NSWindow.willCloseNotification,
				object: devToolsWindow,
				queue: nil
			) { [weak self] _ in
				guard let self else { return }
				if Thread.isMainThread {
					self.handleDevToolsWindowWillClose(windowID: windowID, for: handle)
				} else {
					DispatchQueue.main.async {
						self.handleDevToolsWindowWillClose(windowID: windowID, for: handle)
					}
				}
			}
			observations.append(DevToolsWindowObservation(windowID: windowID, observer: observer))
		}
		devToolsWindowObservations[handle] = observations
	}

	private func handleDevToolsWindowWillClose(windowID: ObjectIdentifier, for handle: ri_handle) {
		guard var observations = devToolsWindowObservations[handle] else { return }
		observations.removeAll { observation in
			guard observation.windowID == windowID else { return false }
			NotificationCenter.default.removeObserver(observation.observer)
			return true
		}
		if observations.isEmpty {
			devToolsWindowObservations.removeValue(forKey: handle)
			devToolsOpenTabs.remove(handle)
			updateMainMenuValidation()
		} else {
			devToolsWindowObservations[handle] = observations
		}
	}

	func removeDevToolsTracking(for handle: ri_handle) {
		devToolsOpenTabs.remove(handle)
		if let observations = devToolsWindowObservations.removeValue(forKey: handle) {
			for observation in observations {
				NotificationCenter.default.removeObserver(observation.observer)
			}
		}
	}

	func removeAllDevToolsTracking() {
		for observations in devToolsWindowObservations.values {
			for observation in observations {
				NotificationCenter.default.removeObserver(observation.observer)
			}
		}
		devToolsWindowObservations.removeAll()
		devToolsOpenTabs.removeAll()
	}

	func updateMainMenuValidation() {
		NSApp?.mainMenu?.items.compactMap(\.submenu).forEach { $0.update() }
	}

	// MARK: - Site Controls, Permissions & History

	func copyCleanURLForActiveTab() {
		guard let url = state.activeItem?.effectiveURL, !url.isEmpty else { return }
		let cleaned = URLCleaner.clean(url)
		copyTextToPasteboard(cleaned)
		state.copiedCleanURLToken &+= 1
		layout.showToast("Copied Current URL")
		refresh()
	}

	func showHistoryView() {
		state.historyPresentationToken &+= 1
		refresh()
	}

	func showDownloadsView() {
		state.downloadsPresentationToken &+= 1
		refresh()
	}

	func openLibraryView() {
		state.libraryPresentationToken &+= 1
		refresh()
	}

	func setSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			let updatedAt = now()
			try store.upsertSitePermission(
				profileID: profileID,
				origin: normalizedOrigin,
				permissionType: permissionType,
				decision: decision,
				updatedAt: updatedAt
			)
			applyIncrementalSitePermissionUpsert(
				SitePermissionRecord(
					profileID: profileID,
					origin: normalizedOrigin,
					permissionType: permissionType,
					decision: decision,
					updatedAt: updatedAt
				)
			)
			refresh()
		} catch {
			reportStoreError(error, operation: "set site permission")
		}
	}

	func resetSitePermission(origin: String, permissionType: Int32) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			try store.deleteSitePermission(
				profileID: profileID,
				origin: normalizedOrigin,
				permissionType: permissionType
			)
			state.snapshot.sitePermissions.removeAll {
				$0.profileID == profileID && $0.origin == normalizedOrigin && $0.permissionType == permissionType
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "reset site permission")
		}
	}

	func toggleBoostEnabled(_ boostID: UUID) {
		guard let index = state.snapshot.boosts.firstIndex(where: { $0.id == boostID }) else { return }
		let nextEnabled = !state.snapshot.boosts[index].isEnabled
		do {
			try store.setBoostEnabled(boostID: boostID, isEnabled: nextEnabled)
			state.snapshot.boosts[index].isEnabled = nextEnabled
			refresh()
		} catch {
			reportStoreError(error, operation: "toggle boost")
		}
	}

	func clearSiteData(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			try store.deleteOriginHistory(profileID: profileID, origin: normalizedOrigin)
			try store.deleteOriginPermissions(profileID: profileID, origin: normalizedOrigin)
			state.snapshot.historyEntries.removeAll {
				$0.profileID == profileID && WorkspaceStore.normalizeSiteOrigin($0.url) == normalizedOrigin
			}
			state.snapshot.sitePermissions.removeAll {
				$0.profileID == profileID && $0.origin == normalizedOrigin
			}
		} catch {
			reportStoreError(error, operation: "clear site data")
			return
		}

		let clearStorageScript = "try{localStorage.clear();sessionStorage.clear();}catch(e){}"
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
			}
			_ = evaluateJavaScript(tabHandle: handle, itemID: itemID, script: clearStorageScript) { _ in }
		}
		refresh()
	}

	func openHistoryURL(_ url: String) {
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let profile = state.activeProfile ?? state.snapshot.profiles.first,
		      let profileHandle = state.profileHandles[profile.id] else { return }
		let matchingTitle = state.snapshot.historyEntries.first {
			$0.profileID == profile.id && $0.url == trimmed
		}?.title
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
		let entryProfileID = state.snapshot.historyEntries.first(where: { $0.id == id })?.profileID
			?? state.activeProfile?.id
			?? state.snapshot.profiles.first?.id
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

	func clearHistory() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		do {
			try store.clearHistory(profileID: profileID)
			state.snapshot.historyEntries.removeAll { $0.profileID == profileID }
			refresh()
		} catch {
			reportStoreError(error, operation: "clear history")
		}
	}

	// MARK: - Incremental History & Permission Cache Helpers

	func applyIncrementalHistoryTitleUpdate(profileID: UUID, url: String, title: String) {
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty, !title.isEmpty else { return }
		for index in state.snapshot.historyEntries.indices {
			if state.snapshot.historyEntries[index].profileID == profileID
				&& state.snapshot.historyEntries[index].url == trimmedURL {
				state.snapshot.historyEntries[index].title = title
			}
		}
	}

	func applyIncrementalHistoryVisit(_ entry: HistoryEntryRecord) {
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
	}

	private func replaceProfileHistoryEntries(profileID: UUID, entries: [HistoryEntryRecord]) {
		state.snapshot.historyEntries.removeAll { $0.profileID == profileID }
		state.snapshot.historyEntries.append(contentsOf: entries)
	}

	private func applyIncrementalSitePermissionUpsert(_ record: SitePermissionRecord) {
		state.snapshot.sitePermissions.removeAll {
			$0.profileID == record.profileID
				&& $0.origin == record.origin
				&& $0.permissionType == record.permissionType
		}
		state.snapshot.sitePermissions.append(record)
		state.snapshot.sitePermissions.sort {
			if $0.origin != $1.origin { return $0.origin < $1.origin }
			return $0.permissionType < $1.permissionType
		}
	}
}
