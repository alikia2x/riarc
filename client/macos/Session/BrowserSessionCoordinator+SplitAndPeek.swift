import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Link Peek Host Policy (Forwarded to SplitAndPeekController)

	static func normalizedHTTPURL(for rawURL: String?) -> String? {
		SplitAndPeekController.normalizedHTTPURL(for: rawURL)
	}

	static func normalizedHost(for rawURL: String?) -> String? {
		SplitAndPeekController.normalizedHost(for: rawURL)
	}

	func isExternalHost(
		_ targetURL: String,
		relativeTo item: SidebarItemRecord,
		sourceVisibleURL: String? = nil
	) -> Bool {
		splitAndPeekController.isExternalHost(targetURL, relativeTo: item, sourceVisibleURL: sourceVisibleURL)
	}

	func shouldRouteToPeekOnNavigationPolicy(
		targetURL: String,
		sourceItem: SidebarItemRecord,
		sourceVisibleURL: String? = nil
	) -> Bool {
		splitAndPeekController.shouldRouteToPeekOnNavigationPolicy(
			targetURL: targetURL, sourceItem: sourceItem, sourceVisibleURL: sourceVisibleURL
		)
	}

	func shouldRoutePopupToPeek(
		dispositionCode: Int32,
		targetURL: String,
		sourceItem: SidebarItemRecord?,
		sourceVisibleURL: String? = nil
	) -> Bool {
		splitAndPeekController.shouldRoutePopupToPeek(
			dispositionCode: dispositionCode, targetURL: targetURL,
			sourceItem: sourceItem, sourceVisibleURL: sourceVisibleURL
		)
	}

	// MARK: - Link Peek Lifecycle & Promotion

	@discardableResult
	func openURLInPeek(url: String, profileID: UUID, sourceItemID: UUID?) -> Bool {
		guard let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else { return false }
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }

		var peekHandle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &peekHandle) ?? RI_FAILED }
		report(status, operation: "create peek tab")
		guard status == RI_OK, peekHandle != 0 else { return false }

		presentPeek(handle: peekHandle, profileID: profileID, sourceItemID: sourceItemID, url: trimmed, title: trimmed)
		return state.activePeekTabHandle == peekHandle
	}

	func presentPeek(
		handle: ri_handle,
		profileID: UUID,
		sourceItemID: UUID?,
		url: String,
		title: String
	) {
		if let existing = splitAndPeekController.activePeek, existing.handle != handle {
			dismissPeek(restoreFocus: false)
		}
		cancelContextMenu()
		if isAnyOmnibarOpen { commandBarDismiss() }

		let hostPtr = Unmanaged.passUnretained(layout.stage.peekHostView.pageHostView).toOpaque()
		let attachStatus = api.pointee.tab_attach?(handle, hostPtr) ?? RI_FAILED
		report(attachStatus, operation: "attach peek tab")
		guard attachStatus == RI_OK else {
			closeUncommittedHandle(handle, operation: "close unattached peek tab")
			return
		}

		splitAndPeekController.beginPeekSession(
			handle: handle, profileID: profileID, sourceItemID: sourceItemID,
			sourceBounds: layout.stage.bounds, url: url, title: title
		)
		_ = api.pointee.tab_set_visible?(handle, 1)
		layout.stage.peekHostView.pageHostView.fitContent()
		_ = api.pointee.tab_focus?(handle)
		syncDevToolsHostingForStage()
		syncPeekUI()
		syncStageOverlays()
		refresh()
	}

	func dismissPeek(restoreFocus: Bool = true) {
		guard let peek = splitAndPeekController.activePeek else { return }
		if activeContextMenu?.tab == peek.handle { cancelContextMenu() }
		state.tabRuntime.markIntentionalClose(peek.handle)
		_ = api.pointee.tab_set_visible?(peek.handle, 0)
		_ = api.pointee.tab_detach?(peek.handle)
		let closeStatus = api.pointee.tab_close?(peek.handle) ?? RI_FAILED
		if closeStatus != RI_OK {
			_ = state.tabRuntime.consumeIntentionalClose(peek.handle)
		}
		scriptTracker.cancelRequests(forTabHandle: peek.handle)
		sdkBridge.cancelPendingCaptures(forTab: peek.handle)
		cancelWebPlatformState(forTabHandle: peek.handle)
		cleanupDevToolsForClosedTab(peek.handle, itemID: nil)
		splitAndPeekController.clearPeekMetadataOnly()
		layout.stage.setPeekPresented(false)
		syncDevToolsHostingForStage()
		if restoreFocus, let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
		syncStageOverlays()
		refresh()
	}

	func handlePeekEvent(_ event: EngineEvent) {
		let outcome = splitAndPeekController.reducePeekEvent(
			event,
			consumeIntentionalClose: { state.tabRuntime.consumeIntentionalClose($0) },
			faviconStoreForProfile: { state.profileRuntime.faviconStore(forProfileID: $0) }
		)
		guard outcome.handled else { return }
		if outcome.shouldCancelQueuedPromptsForNav {
			cancelQueuedPromptsForNavigation(tabHandle: event.tab)
		}
		if outcome.shouldCancelScripts {
			scriptTracker.cancelRequests(forTabHandle: event.tab)
		}
		if outcome.shouldCancelWebPlatformAndCaptures {
			cancelWebPlatformState(forTabHandle: event.tab)
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			sdkBridge.cancelPendingCaptures(forTab: event.tab)
		}
		if let updatedURL = outcome.updatedUndockedDevToolsURL {
			updateUndockedDevToolsTitle(forTab: event.tab, url: updatedURL)
		}
		if outcome.shouldDismiss {
			dismissPeek(restoreFocus: true)
			return
		}
		if outcome.shouldSyncUI { syncPeekUI() }
		if outcome.shouldSyncOverlays { syncStageOverlays() }
	}

	func syncPeekUI() {
		guard let peek = splitAndPeekController.activePeek else {
			layout.stage.setPeekPresented(false)
			return
		}
		let activeSplitMemberCount = state.activeItem
			.flatMap { state.splitGroup(forItem: $0.id) }
			.map { state.splitMembers(for: $0.id).count }
		let canOpenInSplit = splitAndPeekController.canPromotePeekToSplit(
			activeItem: state.activeItem,
			activeSplitMemberCount: activeSplitMemberCount
		)
		layout.stage.setPeekPresented(
			true,
			url: splitAndPeekController.peekProvisionalURL ?? peek.url,
			title: peek.title,
			isLoading: peek.isLoading,
			loadProgress: peek.loadProgress,
			canGoBack: peek.canGoBack,
			canGoForward: peek.canGoForward,
			favicon: peek.favicon,
			canOpenInSplit: canOpenInSplit,
			recoveryState: peek.recoveryState
		)
	}

	func reloadPeek() {
		guard var peek = splitAndPeekController.activePeek else { return }
		scriptTracker.cancelRequests(forTabHandle: peek.handle)
		let reloadStatus = api.pointee.tab_reload?(peek.handle, 0) ?? RI_FAILED
		if reloadStatus == RI_OK {
			let wasUnresponsive = (peek.recoveryState == .unresponsive)
			peek.recoveryState = .healthy
			peek.isLoading = true
			peek.loadProgress = 0.08
			if wasUnresponsive { peek.pendingPermissions.removeAll() }
			splitAndPeekController.activePeek = peek
			syncPeekUI()
			syncStageOverlays()
			return
		}
		report(reloadStatus, operation: "reload peek tab")

		guard let profileHandle = state.profileRuntime.handle(forProfileID: peek.profileID) else { return }
		let targetURL = peek.url.isEmpty ? "about:blank" : peek.url
		var nextHandle: ri_handle = 0
		let createStatus = targetURL.withCString { api.pointee.tab_create?(profileHandle, $0, &nextHandle) ?? RI_FAILED }
		report(createStatus, operation: "recreate peek tab")
		guard createStatus == RI_OK, nextHandle != 0 else { return }
		let hostPtr = Unmanaged.passUnretained(layout.stage.peekHostView.pageHostView).toOpaque()
		let attachStatus = api.pointee.tab_attach?(nextHandle, hostPtr) ?? RI_FAILED
		report(attachStatus, operation: "attach recreated peek tab")
		guard attachStatus == RI_OK else {
			closeUncommittedHandle(nextHandle, operation: "close unattached recreated peek tab")
			return
		}

		let oldHandle = peek.handle
		exitHTML5FullScreenIfNeeded(forTab: oldHandle)
		if activeContextMenu?.tab == oldHandle { cancelContextMenu() }
		state.tabRuntime.markIntentionalClose(oldHandle)
		_ = api.pointee.tab_set_visible?(oldHandle, 0)
		_ = api.pointee.tab_detach?(oldHandle)
		let closeStatus = api.pointee.tab_close?(oldHandle) ?? RI_FAILED
		if closeStatus != RI_OK { _ = state.tabRuntime.consumeIntentionalClose(oldHandle) }
		sdkBridge.cancelPendingCaptures(forTab: oldHandle)
		cleanupDevToolsForClosedTab(oldHandle, itemID: nil)

		splitAndPeekController.activePeek = PeekTabState(
			handle: nextHandle, profileID: peek.profileID, sourceItemID: peek.sourceItemID,
			url: peek.url, title: peek.title, isLoading: true, loadProgress: 0.08,
			favicon: peek.favicon, zoomFactor: peek.zoomFactor, recoveryState: .healthy
		)
		splitAndPeekController.peekProvisionalURL = (targetURL == "about:blank") ? nil : targetURL
		if peek.zoomFactor.isFinite, peek.zoomFactor > 0, abs(peek.zoomFactor - 1.0) > 0.001 {
			_ = api.pointee.tab_set_zoom?(nextHandle, peek.zoomFactor)
		}
		_ = api.pointee.tab_set_visible?(nextHandle, 1)
		layout.stage.peekHostView.pageHostView.fitContent()
		_ = api.pointee.tab_focus?(nextHandle)
		syncDevToolsHostingForStage()
		syncPeekUI()
		syncStageOverlays()
		refresh()
	}

	func copyPeekURL() {
		guard let peek = splitAndPeekController.activePeek, !peek.url.isEmpty else { return }
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(peek.url) : peek.url
		clipboard.writeString(output)
		layout.showToast("Copied Current URL", duration: 2.5, shareURL: SidebarSplitShareHelper.shareableURL(for: output))
	}

	func navigatePeekBack() {
		guard let peek = splitAndPeekController.activePeek, peek.canGoBack else { return }
		_ = api.pointee.tab_back?(peek.handle)
	}

	func navigatePeekForward() {
		guard let peek = splitAndPeekController.activePeek, peek.canGoForward else { return }
		_ = api.pointee.tab_forward?(peek.handle)
	}

	private func finishPeekPromotion(_ peek: PeekTabState, newItemID: UUID) {
		if activeContextMenu?.tab == peek.handle { cancelContextMenu() }
		_ = api.pointee.tab_set_visible?(peek.handle, 0)
		_ = api.pointee.tab_detach?(peek.handle)
		layout.stage.setPeekPresented(false)

		if var promoted = state.tabRuntime.promoteActivePeek(toItemID: newItemID) {
			if promoted.pageThemeColor == nil, let color = sdkBridge.themeColor(forTab: peek.handle) {
				promoted.pageThemeColor = color
				state.tabRuntime.registerLiveTab(promoted)
			}
			if promoted.devToolsState?.isOpen == true {
				syncDevToolsExemption(forTab: peek.handle, isOpen: true)
			}
		}
		switch peek.recoveryState {
		case .crashed(let reasonCode): recoveryMonitor.markCrashed(itemID: newItemID, reasonCode: reasonCode)
		case .unresponsive: recoveryMonitor.markUnresponsive(itemID: newItemID)
		case .healthy: break
		}
		exitHTML5FullScreenIfNeeded(forTab: peek.handle)
		reconcileStage()
		refresh()
	}

	@discardableResult
	func promotePeekToTodayTab() -> SidebarItemRecord? {
		guard let peek = splitAndPeekController.activePeek else { return nil }
		let sourceItem = peek.sourceItemID.flatMap { state.item(for: $0) }
		guard let targetSpace = sourceItem?.spaceID.flatMap({ state.space(for: $0) })
			?? state.activeSpace
			?? state.firstSpace(forProfile: peek.profileID) else { return nil }

		let normalizedURL: String? = peek.url.isEmpty ? nil : peek.url
		let title = peek.title.isEmpty ? peek.url : peek.title
		let targetParentFolderID: UUID?
		let targetIndex: Int?
		if let sourceItem, sourceItem.spaceID == targetSpace.id, sourceItem.section == .today {
			targetParentFolderID = sourceItem.parentFolderID
			let siblings = state.containerSiblings(
				profileID: peek.profileID, section: .today, spaceID: targetSpace.id, parentFolderID: targetParentFolderID
			)
			targetIndex = siblings.firstIndex(where: { $0.id == sourceItem.id }).map { $0 + 1 } ?? siblings.count
		} else {
			targetParentFolderID = nil
			targetIndex = 0
		}

		let siblings = state.containerSiblings(
			profileID: peek.profileID, section: .today, spaceID: targetSpace.id, parentFolderID: targetParentFolderID
		)
		let createdAt = now()
		let newItem = SidebarItemRecord(
			profileID: peek.profileID, spaceID: targetSpace.id, parentFolderID: targetParentFolderID,
			section: .today, kind: .tab, title: title, anchorURL: nil, currentURL: normalizedURL,
			sortOrder: siblings.count, createdAt: createdAt, lastActiveAt: createdAt
		)
		let isTargetSpaceActive = (state.activeSpace?.id == targetSpace.id)
		let committed = performUndoableMutation(actionTitle: "Open Peek Tab", operation: "promote peek to today tab") {
			try store.insertAndActivateTodayTabTransaction(
				item: newItem, targetIndex: targetIndex, spaceID: targetSpace.id,
				previousActiveItemID: state.activeItem?.id, activateInSpace: isTargetSpaceActive,
				setSpaceActiveItemOnly: !isTargetSpaceActive, timestamp: createdAt
			)
		}
		guard committed else { return nil }
		finishPeekPromotion(peek, newItemID: newItem.id)
		return state.item(for: newItem.id)
	}

	@discardableResult
	func promotePeekToSplit() -> SidebarItemRecord? {
		guard let peek = splitAndPeekController.activePeek else { return nil }
		guard preferences.peekAllowPromoteToSplit,
		      let anchorItem = state.activeItem,
		      anchorItem.kind == .tab, anchorItem.section != .favorite,
		      let anchorSpaceID = anchorItem.spaceID, anchorItem.profileID == peek.profileID else {
			return promotePeekToTodayTab()
		}
		let existingGroup = state.splitGroup(forItem: anchorItem.id)
		if let existingGroup, state.splitMembers(for: existingGroup.id).count >= SplitGroupRecord.maxPaneCount {
			return promotePeekToTodayTab()
		}

		let siblings = state.containerSiblings(
			profileID: peek.profileID, section: anchorItem.section,
			spaceID: anchorSpaceID, parentFolderID: anchorItem.parentFolderID
		)
		let createdAt = now()
		let normalizedURL = peek.url.isEmpty ? nil : peek.url
		let newItem = SidebarItemRecord(
			profileID: peek.profileID, spaceID: anchorSpaceID, parentFolderID: anchorItem.parentFolderID,
			section: anchorItem.section, kind: .tab,
			title: peek.title.isEmpty ? (normalizedURL ?? "New Tab") : peek.title,
			anchorURL: anchorItem.section == .pinned ? normalizedURL : nil,
			currentURL: normalizedURL, sortOrder: siblings.count, createdAt: createdAt, lastActiveAt: createdAt
		)
		let insertionIndex: Int? = existingGroup.map { group in
			let members = state.splitMembers(for: group.id)
			return (members.firstIndex(where: { $0.id == anchorItem.id }) ?? (members.count - 1)) + 1
		}
		let committed = performUndoableMutation(
			actionTitle: existingGroup == nil ? "Split View" : "Add to Split View",
			operation: "promote peek to split"
		) {
			_ = try store.createSplitPaneTransaction(
				firstItem: nil, secondItem: newItem, existingGroupID: existingGroup?.id,
				anchorItemID: anchorItem.id, insertionIndex: insertionIndex,
				spaceID: anchorSpaceID, previousActiveItemID: anchorItem.id, timestamp: createdAt
			)
		}
		guard committed else { return nil }
		finishPeekPromotion(peek, newItemID: newItem.id)
		return state.item(for: newItem.id)
	}

	// MARK: - Split View Operations

	@discardableResult
	func createNewSplitPane() -> SidebarItemRecord? {
		createNewSplitPane(direction: .right)
	}

	@discardableResult
	func createNewSplitPane(direction: DeveloperModeSplitDirection) -> SidebarItemRecord? {
		guard state.isActiveProfileReady,
		      let activeSpace = state.activeSpace,
		      let profileHandle = state.profileRuntime.handle(forProfileID: activeSpace.profileID) else { return nil }

		if let active = state.activeItem {
			guard active.section != .favorite, active.spaceID != nil else { return nil }
			if let group = state.splitGroup(forItem: active.id),
			   state.splitMembers(for: group.id).count >= SplitGroupRecord.maxPaneCount { return nil }
		}

		let createdAt = now()
		var createdFirstHandle: ri_handle?
		var pendingFirstItem: SidebarItemRecord?
		let anchor: SidebarItemRecord

		if let existingActive = state.activeItem {
			anchor = existingActive
		} else {
			var firstHandle: ri_handle = 0
			let status = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &firstHandle) ?? RI_FAILED }
			report(status, operation: "create initial split pane")
			guard status == RI_OK, firstHandle != 0 else { return nil }
			let firstSiblings = state.containerSiblings(
				profileID: activeSpace.profileID, section: .today, spaceID: activeSpace.id, parentFolderID: nil
			)
			let firstItem = SidebarItemRecord(
				profileID: activeSpace.profileID, spaceID: activeSpace.id, section: .today, kind: .tab,
				title: "New Tab", currentURL: "about:blank", sortOrder: firstSiblings.count,
				createdAt: createdAt, lastActiveAt: createdAt
			)
			createdFirstHandle = firstHandle
			pendingFirstItem = firstItem
			anchor = firstItem
		}

		var secondHandle: ri_handle = 0
		let secondStatus = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &secondHandle) ?? RI_FAILED }
		report(secondStatus, operation: "create split pane tab")
		guard secondStatus == RI_OK, secondHandle != 0 else {
			if let firstHandle = createdFirstHandle {
				closeUncommittedHandle(firstHandle, operation: "close uncommitted first split pane")
			}
			return nil
		}

		let targetSpaceID = anchor.spaceID ?? activeSpace.id
		let siblings = state.containerSiblings(
			profileID: activeSpace.profileID, section: anchor.section,
			spaceID: targetSpaceID, parentFolderID: anchor.parentFolderID
		)
		let secondItem = SidebarItemRecord(
			profileID: activeSpace.profileID, spaceID: targetSpaceID, parentFolderID: anchor.parentFolderID,
			section: anchor.section, kind: .tab, title: "New Tab",
			anchorURL: anchor.section == .pinned ? "about:blank" : nil, currentURL: "about:blank",
			sortOrder: siblings.count + (pendingFirstItem == nil ? 0 : 1),
			createdAt: createdAt, lastActiveAt: createdAt
		)

		let existingGroup = state.splitGroup(forItem: anchor.id)
		let insertionIndex: Int? = existingGroup.map { group in
			let members = state.splitMembers(for: group.id)
			let anchorIndex = members.firstIndex(where: { $0.id == anchor.id }) ?? (members.count - 1)
			return direction.insertsBeforeAnchor ? anchorIndex : (anchorIndex + 1)
		}
		let committed = performUndoableMutation(
			actionTitle: existingGroup == nil ? "Split View" : "Add to Split View",
			operation: "create split group"
		) {
			_ = try store.createSplitPaneTransaction(
				firstItem: pendingFirstItem, secondItem: secondItem, existingGroupID: existingGroup?.id,
				anchorItemID: anchor.id, insertionIndex: insertionIndex, orientation: direction.orientation,
				insertBeforeAnchor: direction.insertsBeforeAnchor, spaceID: targetSpaceID,
				previousActiveItemID: state.activeItem?.id, timestamp: createdAt
			)
		}
		guard committed else {
			if let firstHandle = createdFirstHandle {
				closeUncommittedHandle(firstHandle, operation: "close uncommitted first split pane")
			}
			closeUncommittedHandle(secondHandle, operation: "close uncommitted second split pane")
			return nil
		}

		if let firstHandle = createdFirstHandle, let firstItem = pendingFirstItem {
			var rt = LiveTabRuntimeState(itemID: firstItem.id, profileID: activeSpace.profileID, handle: firstHandle)
			rt.provisionalURL = "about:blank"
			rt.committedURL = "about:blank"
			state.tabRuntime.registerLiveTab(rt)
		}
		var secondRT = LiveTabRuntimeState(itemID: secondItem.id, profileID: activeSpace.profileID, handle: secondHandle)
		secondRT.provisionalURL = "about:blank"
		secondRT.committedURL = "about:blank"
		state.tabRuntime.registerLiveTab(secondRT)
		splitAndPeekController.focusSplitPane(secondItem.id, inGroup: state.splitGroup(forItem: secondItem.id)?.id)
		reconcileStage()
		refresh()
		return state.item(for: secondItem.id)
	}

	@discardableResult
	func splitItems(_ itemIDs: [UUID], ratios: [Double]? = nil) -> SplitGroupRecord? {
		let records = itemIDs.compactMap { state.item(for: $0) }
		guard records.count == itemIDs.count,
		      records.allSatisfy({ $0.kind == .tab && $0.section != .favorite && $0.spaceID != nil }) else { return nil }
		var createdGroup: SplitGroupRecord?
		let committed = performUndoableMutation(actionTitle: "Split View", operation: "create split group") {
			createdGroup = try store.createSplitGroup(itemIDs: itemIDs, ratios: ratios, createdAt: now())
		}
		guard committed, let group = createdGroup else { return nil }
		reconcileStage()
		refresh()
		return group
	}

	func addItemToSplit(
		_ itemID: UUID,
		with targetItemID: UUID,
		atSlotIndex slotIndex: Int? = nil,
		orientation: SplitOrientation = .horizontal
	) {
		guard itemID != targetItemID,
		      let dragged = state.item(for: itemID), let target = state.item(for: targetItemID),
		      dragged.kind == .tab, target.kind == .tab,
		      dragged.section != .favorite, target.section != .favorite,
		      dragged.spaceID != nil, target.spaceID != nil else { return }

		let existingGroup = state.splitGroup(forItem: targetItemID)
		if let existingGroup {
			let members = state.splitMembers(for: existingGroup.id)
			guard members.count < SplitGroupRecord.maxPaneCount,
			      !members.contains(where: { $0.id == itemID }) else { return }
		}

		let needsCrossProfileReset = (dragged.profileID != target.profileID)
		let committed = performUndoableMutation(
			actionTitle: existingGroup == nil ? "Split View" : "Add to Split View",
			operation: "add item to split"
		) {
			try store.withTransaction {
				if dragged.profileID != target.profileID || dragged.spaceID != target.spaceID {
					try performItemMoveSQLiteOnly(
						dragged, toSection: target.section, spaceID: target.spaceID,
						parentFolderID: target.parentFolderID, index: nil,
						targetProfileID: target.profileID, assignAnchorIfMissing: target.section == .pinned
					)
				}
				if let existingGroup {
					let members = state.splitMembers(for: existingGroup.id)
					let idx = slotIndex.map { max(0, min($0, members.count)) } ?? members.count
					_ = try store.addItemToSplitGroup(groupID: existingGroup.id, itemID: itemID, at: idx)
				} else {
					let orderedIDs = (slotIndex == 0) ? [itemID, targetItemID] : [targetItemID, itemID]
					_ = try store.createSplitGroup(
						itemIDs: orderedIDs,
						orientation: orientation,
						anchorItemID: targetItemID,
						createdAt: now()
					)
				}
			}
		}
		guard committed else { return }
		if needsCrossProfileReset { closeLiveHandleOnly(for: itemID) }
		reconcileStage()
		refresh()
	}

	func removeItemFromSplit(_ itemID: UUID) {
		guard let group = state.splitGroup(forItem: itemID) else { return }
		let title = state.splitMembers(for: group.id).count <= 2 ? "Unsplit Tabs" : "Remove from Split View"
		let committed = performUndoableMutation(actionTitle: title, operation: "remove item from split") {
			try store.removeItemFromSplitGroup(itemID: itemID)
		}
		guard committed else { return }
		if state.splitGroup(for: group.id) == nil {
			splitAndPeekController.clearSplitFocus(forGroupID: group.id)
		}
		reconcileStage()
		refresh()
	}

	func unsplitGroup(_ groupID: UUID) {
		guard state.splitGroup(for: groupID) != nil else { return }
		let committed = performUndoableMutation(actionTitle: "Unsplit Tabs", operation: "unsplit group") {
			try store.dissolveSplitGroup(groupID: groupID)
		}
		guard committed else { return }
		splitAndPeekController.clearSplitFocus(forGroupID: groupID)
		reconcileStage()
		refresh()
	}

	func updateSplitRatios(groupID: UUID, ratios: [Double], recordUndo: Bool = true) {
		guard let existing = state.splitGroup(for: groupID),
		      let normalizedNew = SplitAndPeekController.normalizedChangedRatios(
				existing: existing.ratios, proposed: ratios, paneCount: state.splitMembers(for: groupID).count
		      ) else { return }
		if recordUndo {
			let committed = performUndoableMutation(actionTitle: "Resize Split View", operation: "update split ratios") {
				_ = try store.updateSplitRatios(groupID: groupID, ratios: normalizedNew)
			}
			guard committed else { return }
		} else {
			do {
				let updated = try store.updateSplitRatios(groupID: groupID, ratios: normalizedNew)
				state.updateSplitGroupInMemory(groupID) { $0.ratios = updated.ratios }
			} catch {
				reportStoreError(error, operation: "update split ratios")
				return
			}
		}
		if state.activeSplitGroup?.id == groupID { syncStagePanesOnly() }
		refresh()
	}

	func equalizeSplitRatios(groupID: UUID) {
		guard state.splitGroup(for: groupID) != nil else { return }
		let count = state.splitMembers(for: groupID).count
		guard count >= 2 else { return }
		updateSplitRatios(groupID: groupID, ratios: SplitAndPeekController.equalizedRatios(paneCount: count))
	}

	func updateSplitOrientation(groupID: UUID, orientation: SplitOrientation) {
		guard let existing = state.splitGroup(for: groupID), existing.orientation != orientation else { return }
		let title = orientation == .vertical ? "Convert to Vertical Split View" : "Convert to Horizontal Split View"
		let committed = performUndoableMutation(actionTitle: title, operation: "update split orientation") {
			_ = try store.updateSplitOrientation(groupID: groupID, orientation: orientation)
		}
		guard committed else { return }
		if state.activeSplitGroup?.id == groupID { syncStagePanesOnly() }
		refresh()
	}

	func toggleSplitOrientation(groupID: UUID) {
		guard let group = state.splitGroup(for: groupID), state.splitMembers(for: group.id).count >= 2 else { return }
		updateSplitOrientation(groupID: group.id, orientation: group.orientation == .horizontal ? .vertical : .horizontal)
	}

	func toggleActiveSplitOrientation() {
		guard let group = state.activeSplitGroup else { return }
		toggleSplitOrientation(groupID: group.id)
	}

	func closeActiveSplitPane() {
		guard state.activeSplitGroup != nil, let activeID = state.activeItem?.id else { return }
		closeItem(activeID)
	}

	func isCurrentSplitExpanded() -> Bool {
		guard let group = state.activeSplitGroup, let activeID = state.activeItem?.id else { return false }
		return SplitAndPeekController.isSplitExpanded(
			group: group, members: state.splitMembers(for: group.id), activeItemID: activeID
		)
	}

	func expandOrRestoreCurrentSplit() {
		guard let group = state.activeSplitGroup, let activeID = state.activeItem?.id,
		      let ratios = SplitAndPeekController.toggledExpandRatios(
				group: group, members: state.splitMembers(for: group.id), activeItemID: activeID
		      ) else { return }
		updateSplitRatios(groupID: group.id, ratios: ratios)
	}

	@discardableResult
	func reorderSplitPane(groupID: UUID, itemID: UUID, toIndex: Int) -> Bool {
		guard state.splitGroup(for: groupID) != nil else { return false }
		let previousMembers = state.splitMembers(for: groupID).map(\.id)
		guard let currentIndex = previousMembers.firstIndex(of: itemID) else { return false }
		let clampedTarget = max(0, min(toIndex, previousMembers.count - 1))
		guard currentIndex != clampedTarget else { return false }
		let committed = performUndoableMutation(actionTitle: "Reorder Split View", operation: "reorder split pane") {
			_ = try store.reorderSplitGroup(groupID: groupID, itemID: itemID, toIndex: clampedTarget)
		}
		guard committed else { return false }
		reconcileStage()
		refresh()
		return true
	}

	@discardableResult
	func swapSplitPanes(groupID: UUID, firstItemID: UUID, secondItemID: UUID) -> Bool {
		let members = state.splitMembers(for: groupID)
		guard let targetIdx = splitAndPeekController.swapTargetIndex(
			members: members, firstItemID: firstItemID, secondItemID: secondItemID
		) else { return false }
		return reorderSplitPane(groupID: groupID, itemID: firstItemID, toIndex: targetIdx)
	}

	func stageSplitDropContext(for draggedItemID: UUID, dragToken: UUID?) -> StageSplitDropContext? {
		guard !layout.stage.isCreateSpaceBackdropVisible,
		      !layout.stage.peekModel.isPresented,
		      !layout.sidebar.model.isLibraryPresented,
		      !layout.sidebar.model.isCreatingSpace,
		      let dragged = state.item(for: draggedItemID),
		      dragged.kind == .tab, dragged.section != .favorite, let draggedSpaceID = dragged.spaceID,
		      let active = state.activeItem,
		      active.kind == .tab, active.section != .favorite, active.spaceID == draggedSpaceID else { return nil }

		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				let memberIDs = members.map(\.id)
				let paneFrames = layout.stage.paneViews.map(\.frame)
				let context = StageSplitDropContext(
					draggedItemID: draggedItemID, dragToken: dragToken, activeSplitGroupID: group.id,
					activePaneIDs: memberIDs, activePaneFrames: paneFrames.count == memberIDs.count ? paneFrames : [],
					orientation: group.orientation
				)
				return context.canAcceptAnyDrop ? context : nil
			}
		}

		guard active.id != draggedItemID else { return nil }
		return StageSplitDropContext(
			draggedItemID: draggedItemID, dragToken: dragToken, activeSplitGroupID: nil,
			activePaneIDs: [active.id], activePaneFrames: [layout.stage.bounds], orientation: .horizontal
		)
	}

	@discardableResult
	func commitStageSplitDrop(draggedItemID: UUID, target: StageSplitDropTarget) -> Bool {
		switch target {
		case let .createSplit(anchorItemID, slotIndex, orientation):
			guard draggedItemID != anchorItemID else { return false }
			addItemToSplit(draggedItemID, with: anchorItemID, atSlotIndex: slotIndex, orientation: orientation)
			if let gID = state.splitGroup(forItem: draggedItemID)?.id, gID == state.splitGroup(forItem: anchorItemID)?.id {
				activateItem(draggedItemID)
				return true
			}
			return false
		case let .insertIntoSplit(groupID, anchorItemID, slotIndex):
			guard state.splitGroup(for: groupID) != nil else { return false }
			addItemToSplit(draggedItemID, with: anchorItemID, atSlotIndex: slotIndex)
			if let gID = state.splitGroup(forItem: draggedItemID)?.id, gID == groupID,
			   gID == state.splitGroup(forItem: anchorItemID)?.id {
				activateItem(draggedItemID)
				return true
			}
			return false
		case let .reorderInSplit(groupID, memberItemID, targetSlotIndex):
			guard memberItemID == draggedItemID else { return false }
			return reorderSplitPane(groupID: groupID, itemID: memberItemID, toIndex: targetSlotIndex)
		}
	}

	// MARK: - Split Pane Toolbar Actions & Stage Sync

	func navigatePaneBack(_ itemID: UUID) {
		if state.activeItem?.id != itemID { activateItem(itemID) }
		guard let handle = state.tabRuntime.handle(forItemID: itemID),
		      state.tabRuntime.runtime(forItemID: itemID)?.canGoBack == true else { return }
		_ = api.pointee.tab_back?(handle)
	}

	func navigatePaneForward(_ itemID: UUID) {
		if state.activeItem?.id != itemID { activateItem(itemID) }
		guard let handle = state.tabRuntime.handle(forItemID: itemID),
		      state.tabRuntime.runtime(forItemID: itemID)?.canGoForward == true else { return }
		_ = api.pointee.tab_forward?(handle)
	}

	func reloadOrStopPane(_ itemID: UUID) {
		if state.activeItem?.id != itemID { activateItem(itemID) }
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return }
		if state.tabRuntime.runtime(forItemID: itemID)?.isLoading == true {
			_ = api.pointee.tab_stop?(handle)
		} else {
			reloadItem(itemID, ignoreCache: false)
		}
	}

	func editPaneURL(_ itemID: UUID) {
		if state.activeItem?.id != itemID { activateItem(itemID) }
		perform(.editLocation)
	}

	func copyPaneLink(_ itemID: UUID) { copyItemLink(itemID) }

	func openPaneSiteControls(_ itemID: UUID) {
		if state.activeItem?.id != itemID { activateItem(itemID) }
		layout.sidebar.model.prepareSiteControlsPresentation()
	}

	func shareActiveSplitView() {
		let urls = state.activeSplitMembers.compactMap { SidebarSplitShareHelper.shareableURL(for: $0.effectiveURL) }
		guard !urls.isEmpty else { return }
		SidebarSplitShareHelper.presentSharePicker(for: urls)
	}

	func ensureStageSplitPaneCallbacksWired() {
		layout.stage.siteControlsSidebarModel = layout.sidebar.model
		if layout.stage.onToggleSidebarFromPane == nil {
			layout.stage.onToggleSidebarFromPane = { [weak self] in self?.perform(.toggleSidebar) }
		}
		if layout.stage.onBackPane == nil {
			layout.stage.onBackPane = { [weak self] itemID in self?.navigatePaneBack(itemID) }
		}
		if layout.stage.onForwardPane == nil {
			layout.stage.onForwardPane = { [weak self] itemID in self?.navigatePaneForward(itemID) }
		}
		if layout.stage.onReloadPane == nil {
			layout.stage.onReloadPane = { [weak self] itemID in self?.reloadOrStopPane(itemID) }
		}
		if layout.stage.onEditURLPane == nil {
			layout.stage.onEditURLPane = { [weak self] itemID in self?.editPaneURL(itemID) }
		}
		if layout.stage.onCopyLinkPane == nil {
			layout.stage.onCopyLinkPane = { [weak self] itemID in self?.copyPaneLink(itemID) }
		}
		if layout.stage.onOpenSiteControlsPane == nil {
			layout.stage.onOpenSiteControlsPane = { [weak self] itemID in self?.openPaneSiteControls(itemID) }
		}
		if layout.stage.onNavigationStackPane == nil {
			layout.stage.onNavigationStackPane = { [weak self] itemID in self?.navigationStack(forItemID: itemID) ?? .empty }
		}
		if layout.stage.onSelectNavigationHistoryPane == nil {
			layout.stage.onSelectNavigationHistoryPane = { [weak self] itemID, index in
				self?.goToNavigationIndex(index, forItemID: itemID)
			}
		}
		if layout.stage.onMovePane == nil {
			layout.stage.onMovePane = { [weak self] itemID, targetIndex in
				guard let self, let group = self.state.splitGroup(forItem: itemID) else { return }
				_ = self.reorderSplitPane(groupID: group.id, itemID: itemID, toIndex: targetIndex)
			}
		}
		if layout.stage.onAddSplitPane == nil {
			layout.stage.onAddSplitPane = { [weak self] itemID, direction in
				guard let self else { return }
				if self.state.activeItem?.id != itemID { self.activateItem(itemID) }
				if self.createNewSplitPane(direction: direction) != nil { self.perform(.editLocation) }
			}
		}
		if layout.stage.onSeparatePaneFromSplit == nil {
			layout.stage.onSeparatePaneFromSplit = { [weak self] itemID in self?.removeItemFromSplit(itemID) }
		}
		if layout.stage.onToggleSplitOrientation == nil {
			layout.stage.onToggleSplitOrientation = { [weak self] in self?.toggleActiveSplitOrientation() }
		}
		if layout.stage.onShareSplitView == nil {
			layout.stage.onShareSplitView = { [weak self] in self?.shareActiveSplitView() }
		}
	}

	func makeStagePaneDescriptors(for members: [SidebarItemRecord], focusedItemID: UUID?) -> [StagePaneDescriptor] {
		splitAndPeekController.makeStagePaneDescriptors(for: members, focusedItemID: focusedItemID, state: state)
	}

	func syncStagePanesOnly() {
		ensureStageSplitPaneCallbacksWired()
		let theme = previewingTheme ?? state.activeSpace?.theme ?? .default
		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				if let activeID = state.activeItem?.id {
					splitAndPeekController.focusSplitPane(activeID, inGroup: group.id)
				}
				let descriptors = makeStagePaneDescriptors(for: members, focusedItemID: state.activeItem?.id)
				layout.stage.setSplitPanes(descriptors, ratios: group.ratios, orientation: group.orientation, theme: theme)
				return
			}
		}
		layout.stage.setSplitPanes([], ratios: [], theme: theme)
	}
}
