import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Link Peek Host Policy

	static func normalizedHTTPURL(for rawURL: String?) -> String? {
		guard let rawURL else { return nil }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return nil }
		guard let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      let host = components.host?.lowercased(),
		      !host.isEmpty else {
			return nil
		}
		return trimmed
	}

	static func normalizedHost(for rawURL: String?) -> String? {
		guard let trimmed = normalizedHTTPURL(for: rawURL),
		      let host = URLComponents(string: trimmed)?.host?.lowercased(),
		      !host.isEmpty else {
			return nil
		}
		return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
	}

	func isExternalHost(
		_ targetURL: String,
		relativeTo item: SidebarItemRecord,
		sourceVisibleURL: String? = nil
	) -> Bool {
		guard let targetHTTPURL = Self.normalizedHTTPURL(for: targetURL) else {
			return false
		}
		let referenceHTTPURL = Self.normalizedHTTPURL(for: item.anchorURL)
			?? Self.normalizedHTTPURL(for: item.currentURL)
			?? Self.normalizedHTTPURL(for: sourceVisibleURL)
		guard let referenceHTTPURL else {
			return false
		}
		if hasPublicSuffixAPI, let sameDomainFn = api.pointee.url_same_registrable_domain {
			var sameSite: Int32 = 0
			let status = targetHTTPURL.withCString { cTarget in
				referenceHTTPURL.withCString { cRef in
					sameDomainFn(cTarget, cRef, &sameSite)
				}
			}
			if status == RI_OK {
				return sameSite == 0
			}
		}
		guard let targetHost = Self.normalizedHost(for: targetHTTPURL),
		      let referenceHost = Self.normalizedHost(for: referenceHTTPURL) else {
			return false
		}
		return targetHost != referenceHost
	}

	func shouldRouteToPeekOnNavigationPolicy(
		targetURL: String,
		sourceItem: SidebarItemRecord,
		sourceVisibleURL: String? = nil
	) -> Bool {
		guard preferences.peekFromPinnedAndFavorites else {
			return false
		}
		guard sourceItem.section == .pinned || sourceItem.section == .favorite else {
			return false
		}
		return isExternalHost(targetURL, relativeTo: sourceItem, sourceVisibleURL: sourceVisibleURL)
	}

	func shouldRoutePopupToPeek(
		dispositionCode: Int32,
		targetURL: String,
		sourceItem: SidebarItemRecord?,
		sourceVisibleURL: String? = nil
	) -> Bool {
		// WindowOpenDisposition::NEW_WINDOW (code == 3, Shift-click) opens in Peek when enabled.
		if dispositionCode == 3 {
			return preferences.peekOnShiftClick
		}
		// target="_blank" (NEW_FOREGROUND_TAB = 0, NEW_BACKGROUND_TAB = 1) on external links
		// from Pinned or Favorite tabs opens in Peek when enabled.
		if dispositionCode == 0 || dispositionCode == 1,
		   preferences.peekFromPinnedAndFavorites,
		   let sourceItem,
		   sourceItem.section == .pinned || sourceItem.section == .favorite {
			return isExternalHost(targetURL, relativeTo: sourceItem, sourceVisibleURL: sourceVisibleURL)
		}
		return false
	}

	// MARK: - Link Peek Lifecycle & Promotion

	@discardableResult
	func openURLInPeek(url: String, profileID: UUID, sourceItemID: UUID?) -> Bool {
		guard let profileHandle = state.profileHandles[profileID] else { return false }
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }

		var peekHandle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &peekHandle) ?? RI_FAILED }
		report(status, operation: "create peek tab")
		guard status == RI_OK, peekHandle != 0 else { return false }

		presentPeek(
			handle: peekHandle,
			profileID: profileID,
			sourceItemID: sourceItemID,
			url: trimmed,
			title: trimmed
		)
		return true
	}

	func presentPeek(
		handle: ri_handle,
		profileID: UUID,
		sourceItemID: UUID?,
		url: String,
		title: String
	) {
		if let existing = state.activePeek, existing.handle != handle {
			dismissPeek(restoreFocus: false)
		}
		cancelContextMenu()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}

		let resolvedTitle = title.isEmpty ? url : title
		state.activePeek = PeekTabState(
			handle: handle,
			profileID: profileID,
			sourceItemID: sourceItemID,
			url: url,
			title: resolvedTitle,
			isLoading: true,
			loadProgress: 0.08
		)
		if !url.isEmpty && url != "about:blank" {
			state.pendingNavigations[handle] = url
		}

		let hostPtr = Unmanaged.passUnretained(layout.stage.peekHostView.pageHostView).toOpaque()
		report(api.pointee.tab_attach?(handle, hostPtr) ?? RI_FAILED, operation: "attach peek tab")
		_ = api.pointee.tab_set_visible?(handle, 1)
		layout.stage.peekHostView.pageHostView.fitContent()
		_ = api.pointee.tab_focus?(handle)
		syncDevToolsHostingForStage()
		syncPeekUI()
		syncStageOverlays()
		refresh()
	}

	func dismissPeek(restoreFocus: Bool = true) {
		guard let peek = state.activePeek else { return }
		if activeContextMenu?.tab == peek.handle {
			cancelContextMenu()
		}
		state.markIntentionalClose(peek.handle)
		_ = api.pointee.tab_set_visible?(peek.handle, 0)
		_ = api.pointee.tab_detach?(peek.handle)
		let closeStatus = api.pointee.tab_close?(peek.handle) ?? RI_FAILED
		if closeStatus != RI_OK {
			_ = state.consumeIntentionalClose(peek.handle)
		}
		scriptTracker.cancelRequests(forTabHandle: peek.handle)
		sdkBridge.cancelPendingCaptures(forTab: peek.handle)
		cleanupDevToolsForClosedTab(peek.handle, itemID: nil)
		state.pendingNavigations.removeValue(forKey: peek.handle)
		state.activePeek = nil
		layout.stage.setPeekPresented(false)
		syncDevToolsHostingForStage()
		if restoreFocus, let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
		syncStageOverlays()
		refresh()
	}

	func handlePeekEvent(_ event: ri_event) {
		guard var peek = state.activePeek, event.tab == peek.handle else { return }

		switch event.type {
		case RI_AUDIO_STATE_CHANGED:
			break
		case RI_LOAD_PROGRESS_CHANGED:
			let raw = event.progress.isFinite ? event.progress : 0.0
			peek.loadProgress = min(1.0, max(0.0, raw))
			state.activePeek = peek
		case RI_ZOOM_CHANGED:
			if event.progress.isFinite && event.progress > 0 {
				peek.zoomFactor = event.progress
				state.activePeek = peek
			}
		case RI_NAV_STATE_CHANGED:
			peek.canGoBack = (event.code & Int32(RI_NAV_CAN_GO_BACK)) != 0
			peek.canGoForward = (event.code & Int32(RI_NAV_CAN_GO_FORWARD)) != 0
			peek.isLoading = (event.code & Int32(RI_NAV_IS_LOADING)) != 0
			state.activePeek = peek
		case RI_NAVIGATION_STARTED:
			peek.isLoading = true
			peek.loadProgress = 0.08
			peek.pendingPermissions.removeAll()
			if let startedURL = event.url.map({ String(cString: $0) }),
			   !startedURL.isEmpty,
			   !(startedURL == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peek.url = startedURL
				updateUndockedDevToolsTitle(forTab: event.tab, url: startedURL)
			}
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			state.activePeek = peek
		case RI_NAVIGATION_FINISHED:
			peek.isLoading = false
			peek.loadProgress = 0.0
			if let finishedURL = event.url.map({ String(cString: $0) }),
			   !finishedURL.isEmpty,
			   !(finishedURL == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peek.url = finishedURL
				state.pendingNavigations.removeValue(forKey: event.tab)
				updateUndockedDevToolsTitle(forTab: event.tab, url: finishedURL)
			}
			if sdkBridge.hasThemeColorAPI {
				let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
				if status == RI_OK {
					peek.pageThemeColor = queried?.nsColor
				}
			}
			state.activePeek = peek
		case RI_TITLE_CHANGED:
			if let textPtr = event.text {
				let title = String(cString: textPtr)
				if !title.isEmpty && !(title == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
					peek.title = title
					state.activePeek = peek
				}
			}
		case RI_FAVICON_CHANGED:
			guard SDKBridge.eventHasFaviconFields(event) else { return }
			if let bytes = event.favicon_png, event.favicon_png_size > 0 {
				let data = Data(bytes: bytes, count: event.favicon_png_size)
				peek.favicon = NSImage(data: data)
			} else {
				peek.favicon = nil
			}
			state.activePeek = peek
		case RI_THEME_COLOR_CHANGED:
			peek.pageThemeColor = SDKBridge.themeColor(from: event)?.nsColor
			state.activePeek = peek
		case RI_PERMISSION_REQUESTED:
			let origin = event.url.map { String(cString: $0) }
				?? event.text.map { String(cString: $0) }
				?? ""
			let prompt = PendingPermissionPrompt(
				requestID: event.request_id,
				tabHandle: event.tab,
				permissionType: event.code,
				origin: origin
			)
			if !peek.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
				peek.pendingPermissions.append(prompt)
				state.activePeek = peek
			}
		case RI_RENDERER_TERMINATED:
			let wasIntentional = state.consumeIntentionalClose(event.tab)
			if !wasIntentional {
				dismissPeek(restoreFocus: true)
			}
			return
		case RI_CLOSE_REQUESTED:
			dismissPeek(restoreFocus: true)
			return
		default:
			break
		}

		syncPeekUI()
		syncStageOverlays()
	}

	func syncPeekUI() {
		guard let peek = state.activePeek else {
			layout.stage.setPeekPresented(false)
			return
		}
		let canOpenInSplit: Bool = {
			guard preferences.peekAllowPromoteToSplit,
			      let active = state.activeItem,
			      active.section != .favorite,
			      active.spaceID != nil else { return false }
			if let group = state.splitGroup(forItem: active.id) {
				return state.splitMembers(for: group.id).count < SplitGroupRecord.maxPaneCount
			}
			return true
		}()
		layout.stage.setPeekPresented(
			true,
			url: peek.url,
			title: peek.title,
			isLoading: peek.isLoading,
			loadProgress: peek.loadProgress,
			canGoBack: peek.canGoBack,
			canGoForward: peek.canGoForward,
			favicon: peek.favicon,
			canOpenInSplit: canOpenInSplit
		)
	}

	func copyPeekURL() {
		guard let peek = state.activePeek, !peek.url.isEmpty else { return }
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(peek.url) : peek.url
		copyTextToPasteboard(output)
		layout.showToast(
			"Copied Current URL",
			duration: 2.5,
			shareURL: SidebarSplitShareHelper.shareableURL(for: output)
		)
	}

	func navigatePeekBack() {
		guard let peek = state.activePeek, peek.canGoBack else { return }
		_ = api.pointee.tab_back?(peek.handle)
	}

	func navigatePeekForward() {
		guard let peek = state.activePeek, peek.canGoForward else { return }
		_ = api.pointee.tab_forward?(peek.handle)
	}

	@discardableResult
	func promotePeekToTodayTab() -> SidebarItemRecord? {
		guard let peek = state.activePeek else { return nil }
		let sourceItem = peek.sourceItemID.flatMap { state.item(for: $0) }
		guard let targetSpace = sourceItem?.spaceID.flatMap({ state.space(for: $0) })
			?? state.activeSpace
			?? state.firstSpace(forProfile: peek.profileID) else {
			return nil
		}

		let normalizedURL: String? = peek.url.isEmpty ? nil : peek.url
		let title = peek.title.isEmpty ? peek.url : peek.title
		let targetParentFolderID: UUID?
		let targetIndex: Int?
		if let sourceItem, sourceItem.spaceID == targetSpace.id, sourceItem.section == .today {
			targetParentFolderID = sourceItem.parentFolderID
			let siblings = state.containerSiblings(
				profileID: peek.profileID,
				section: .today,
				spaceID: targetSpace.id,
				parentFolderID: targetParentFolderID
			)
			targetIndex = siblings.firstIndex(where: { $0.id == sourceItem.id }).map { $0 + 1 } ?? siblings.count
		} else {
			targetParentFolderID = nil
			targetIndex = 0
		}

		let siblings = state.containerSiblings(
			profileID: peek.profileID,
			section: .today,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID
		)
		let createdAt = now()
		let newItem = SidebarItemRecord(
			profileID: peek.profileID,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID,
			section: .today,
			kind: .tab,
			title: title,
			anchorURL: nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		let isTargetSpaceActive = (state.activeSpace?.id == targetSpace.id)
		do {
			try store.insertAndActivateTodayTabTransaction(
				item: newItem,
				targetIndex: targetIndex,
				spaceID: targetSpace.id,
				previousActiveItemID: state.activeItem?.id,
				activateInSpace: isTargetSpaceActive,
				setSpaceActiveItemOnly: !isTargetSpaceActive,
				timestamp: createdAt
			)
			try reloadSnapshot()
		} catch {
			reportStoreError(error, operation: "promote peek to today tab")
			return nil
		}

		if activeContextMenu?.tab == peek.handle {
			cancelContextMenu()
		}
		_ = api.pointee.tab_set_visible?(peek.handle, 0)
		_ = api.pointee.tab_detach?(peek.handle)
		state.activePeek = nil
		layout.stage.setPeekPresented(false)

		state.tabHandles[newItem.id] = peek.handle
		state.itemIDsByTabHandle[peek.handle] = newItem.id
		var runtime = LiveTabRuntimeState(itemID: newItem.id, profileID: peek.profileID, handle: peek.handle)
		runtime.canGoBack = peek.canGoBack
		runtime.canGoForward = peek.canGoForward
		runtime.isLoading = peek.isLoading
		runtime.loadProgress = peek.loadProgress
		runtime.zoomFactor = peek.zoomFactor
		runtime.pendingPermissions = peek.pendingPermissions
		runtime.pageThemeColor = peek.pageThemeColor ?? sdkBridge.themeColor(forTab: peek.handle)
		state.liveTabStates[newItem.id] = runtime
		if let favicon = peek.favicon {
			state.faviconImagesByItemID[newItem.id] = favicon
		}
		if state.devtoolsStatesByTabHandle[peek.handle]?.isOpen == true {
			syncDevToolsExemption(forTab: peek.handle, isOpen: true)
		}
		exitHTML5FullScreenIfNeeded(forTab: peek.handle)

		if isTargetSpaceActive {
			syncStageForActiveSelection()
		} else {
			syncDevToolsHostingForStage()
		}
		refresh()
		return state.item(for: newItem.id)
	}

	@discardableResult
	func promotePeekToSplit() -> SidebarItemRecord? {
		guard let peek = state.activePeek else { return nil }
		guard preferences.peekAllowPromoteToSplit else {
			return promotePeekToTodayTab()
		}
		guard let anchorItem = state.activeItem,
		      anchorItem.kind == .tab,
		      anchorItem.section != .favorite,
		      let anchorSpaceID = anchorItem.spaceID,
		      anchorItem.profileID == peek.profileID else {
			return promotePeekToTodayTab()
		}

		let existingGroup = state.splitGroup(forItem: anchorItem.id)
		if let existingGroup,
		   state.splitMembers(for: existingGroup.id).count >= SplitGroupRecord.maxPaneCount {
			return promotePeekToTodayTab()
		}

		let targetSection = anchorItem.section
		let targetParentID = anchorItem.parentFolderID
		let siblings = state.containerSiblings(
			profileID: peek.profileID,
			section: targetSection,
			spaceID: anchorSpaceID,
			parentFolderID: targetParentID
		)
		let createdAt = now()
		let normalizedURL = peek.url.isEmpty ? nil : peek.url
		let newItem = SidebarItemRecord(
			profileID: peek.profileID,
			spaceID: anchorSpaceID,
			parentFolderID: targetParentID,
			section: targetSection,
			kind: .tab,
			title: peek.title.isEmpty ? (normalizedURL ?? "New Tab") : peek.title,
			anchorURL: targetSection == .pinned ? normalizedURL : nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		let insertionIndex: Int? = existingGroup.map { group in
			let members = state.splitMembers(for: group.id)
			return (members.firstIndex(where: { $0.id == anchorItem.id }) ?? (members.count - 1)) + 1
		}

		let commitResult: WorkspaceStore.SplitPaneCommitResult
		do {
			commitResult = try store.createSplitPaneTransaction(
				firstItem: nil,
				secondItem: newItem,
				existingGroupID: existingGroup?.id,
				anchorItemID: anchorItem.id,
				insertionIndex: insertionIndex,
				spaceID: anchorSpaceID,
				previousActiveItemID: anchorItem.id,
				timestamp: createdAt
			)
			try reloadSnapshot()
		} catch {
			reportStoreError(error, operation: "promote peek to split")
			return nil
		}

		if activeContextMenu?.tab == peek.handle {
			cancelContextMenu()
		}
		_ = api.pointee.tab_set_visible?(peek.handle, 0)
		_ = api.pointee.tab_detach?(peek.handle)
		state.activePeek = nil
		layout.stage.setPeekPresented(false)

		state.tabHandles[newItem.id] = peek.handle
		state.itemIDsByTabHandle[peek.handle] = newItem.id
		var runtime = LiveTabRuntimeState(itemID: newItem.id, profileID: peek.profileID, handle: peek.handle)
		runtime.canGoBack = peek.canGoBack
		runtime.canGoForward = peek.canGoForward
		runtime.isLoading = peek.isLoading
		runtime.loadProgress = peek.loadProgress
		runtime.zoomFactor = peek.zoomFactor
		runtime.pendingPermissions = peek.pendingPermissions
		runtime.pageThemeColor = peek.pageThemeColor ?? sdkBridge.themeColor(forTab: peek.handle)
		state.liveTabStates[newItem.id] = runtime
		if let favicon = peek.favicon {
			state.faviconImagesByItemID[newItem.id] = favicon
		}
		if state.devtoolsStatesByTabHandle[peek.handle]?.isOpen == true {
			syncDevToolsExemption(forTab: peek.handle, isOpen: true)
		}
		exitHTML5FullScreenIfNeeded(forTab: peek.handle)

		if commitResult.createdNewGroup {
			undoStack.record(.createdSplitGroup(group: commitResult.group, memberIDs: [anchorItem.id, newItem.id]))
		} else if let prevGroup = commitResult.previousGroup {
			undoStack.record(
				.addedItemToSplit(
					itemID: newItem.id,
					previousGroup: prevGroup,
					previousMemberIDs: commitResult.previousMemberIDs,
					insertionIndex: commitResult.insertionIndex
				)
			)
		}

		syncStageForActiveSelection()
		refresh()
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
		      let profileHandle = state.profileHandles[activeSpace.profileID] else {
			return nil
		}

		if let active = state.activeItem {
			guard active.section != .favorite, active.spaceID != nil else {
				return nil
			}
			if let group = state.splitGroup(forItem: active.id),
			   state.splitMembers(for: group.id).count >= SplitGroupRecord.maxPaneCount {
				return nil
			}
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
				profileID: activeSpace.profileID,
				section: .today,
				spaceID: activeSpace.id,
				parentFolderID: nil
			)
			let firstItem = SidebarItemRecord(
				profileID: activeSpace.profileID,
				spaceID: activeSpace.id,
				section: .today,
				kind: .tab,
				title: "New Tab",
				currentURL: "about:blank",
				sortOrder: firstSiblings.count,
				createdAt: createdAt,
				lastActiveAt: createdAt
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
				state.markIntentionalClose(firstHandle)
				_ = api.pointee.tab_close?(firstHandle)
			}
			return nil
		}

		let targetSection = anchor.section
		let targetSpaceID = anchor.spaceID ?? activeSpace.id
		let targetParentID = anchor.parentFolderID
		let siblings = state.containerSiblings(
			profileID: activeSpace.profileID,
			section: targetSection,
			spaceID: targetSpaceID,
			parentFolderID: targetParentID
		)
		let secondItem = SidebarItemRecord(
			profileID: activeSpace.profileID,
			spaceID: targetSpaceID,
			parentFolderID: targetParentID,
			section: targetSection,
			kind: .tab,
			title: "New Tab",
			anchorURL: targetSection == .pinned ? "about:blank" : nil,
			currentURL: "about:blank",
			sortOrder: siblings.count + (pendingFirstItem == nil ? 0 : 1),
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		let existingGroup = state.splitGroup(forItem: anchor.id)
		let insertionIndex: Int? = existingGroup.map { group in
			let members = state.splitMembers(for: group.id)
			let anchorIndex = members.firstIndex(where: { $0.id == anchor.id }) ?? (members.count - 1)
			return direction.insertsBeforeAnchor ? anchorIndex : (anchorIndex + 1)
		}

		let commitResult: WorkspaceStore.SplitPaneCommitResult
		do {
			commitResult = try store.createSplitPaneTransaction(
				firstItem: pendingFirstItem,
				secondItem: secondItem,
				existingGroupID: existingGroup?.id,
				anchorItemID: anchor.id,
				insertionIndex: insertionIndex,
				orientation: direction.orientation,
				insertBeforeAnchor: direction.insertsBeforeAnchor,
				spaceID: targetSpaceID,
				previousActiveItemID: state.activeItem?.id,
				timestamp: createdAt
			)
			try reloadSnapshot()
		} catch {
			if let firstHandle = createdFirstHandle {
				state.markIntentionalClose(firstHandle)
				_ = api.pointee.tab_close?(firstHandle)
			}
			state.markIntentionalClose(secondHandle)
			_ = api.pointee.tab_close?(secondHandle)
			reportStoreError(error, operation: "create split group")
			return nil
		}

		if let firstHandle = createdFirstHandle, let firstItem = pendingFirstItem {
			state.tabHandles[firstItem.id] = firstHandle
			state.itemIDsByTabHandle[firstHandle] = firstItem.id
			state.liveTabStates[firstItem.id] = LiveTabRuntimeState(
				itemID: firstItem.id,
				profileID: activeSpace.profileID,
				handle: firstHandle
			)
			state.pendingNavigations[firstHandle] = "about:blank"
		}

		state.tabHandles[secondItem.id] = secondHandle
		state.itemIDsByTabHandle[secondHandle] = secondItem.id
		state.liveTabStates[secondItem.id] = LiveTabRuntimeState(
			itemID: secondItem.id,
			profileID: activeSpace.profileID,
			handle: secondHandle
		)
		state.pendingNavigations[secondHandle] = "about:blank"

		if commitResult.createdNewGroup {
			let orderedIDs = direction.insertsBeforeAnchor ? [secondItem.id, anchor.id] : [anchor.id, secondItem.id]
			undoStack.record(.createdSplitGroup(group: commitResult.group, memberIDs: orderedIDs))
		} else if let prevGroup = commitResult.previousGroup {
			undoStack.record(
				.addedItemToSplit(
					itemID: secondItem.id,
					previousGroup: prevGroup,
					previousMemberIDs: commitResult.previousMemberIDs,
					insertionIndex: commitResult.insertionIndex
				)
			)
		}

		syncStageForActiveSelection()
		refresh()
		return state.item(for: secondItem.id)
	}

	@discardableResult
	func splitItems(_ itemIDs: [UUID], ratios: [Double]? = nil) -> SplitGroupRecord? {
		let records = itemIDs.compactMap { state.item(for: $0) }
		guard records.count == itemIDs.count,
		      records.allSatisfy({ $0.kind == .tab && $0.section != .favorite && $0.spaceID != nil }) else {
			return nil
		}
		do {
			let group = try store.createSplitGroup(itemIDs: itemIDs, ratios: ratios, createdAt: now())
			try reloadSnapshot()
			let orderedIDs = state.splitMembers(for: group.id).map(\.id)
			undoStack.record(.createdSplitGroup(group: group, memberIDs: orderedIDs))
			if let activeID = state.activeItem?.id, orderedIDs.contains(activeID) {
				syncStageForActiveSelection()
			}
			refresh()
			return group
		} catch {
			reportStoreError(error, operation: "create split group")
			return nil
		}
	}

	func addItemToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int? = nil) {
		guard itemID != targetItemID,
		      let dragged = state.item(for: itemID),
		      let target = state.item(for: targetItemID),
		      dragged.kind == .tab,
		      target.kind == .tab,
		      dragged.section != .favorite,
		      target.section != .favorite,
		      dragged.spaceID != nil,
		      target.spaceID != nil else { return }

		if let existingGroup = state.splitGroup(forItem: targetItemID) {
			let currentMembers = state.splitMembers(for: existingGroup.id)
			guard currentMembers.count < SplitGroupRecord.maxPaneCount,
			      !currentMembers.contains(where: { $0.id == itemID }) else { return }
		}

		do {
			var priorMove: CrossSpaceSplitMoveUndo?
			if dragged.profileID != target.profileID || dragged.spaceID != target.spaceID {
				if let moveEntry = try performItemMove(
					dragged,
					toSection: target.section,
					spaceID: target.spaceID,
					parentFolderID: target.parentFolderID,
					index: nil,
					targetProfileID: target.profileID,
					assignAnchorIfMissing: target.section == .pinned,
					recordUndo: false
				), case let .movedItem(movedItemID, from, to, prevAnchor, newAnchor, prevSplit) = moveEntry {
					priorMove = CrossSpaceSplitMoveUndo(
						itemID: movedItemID,
						from: from,
						to: to,
						previousAnchorURL: prevAnchor,
						newAnchorURL: newAnchor,
						previousSplitContext: prevSplit
					)
				}
			}
			if let existingGroup = state.splitGroup(forItem: targetItemID) {
				let currentMembers = state.splitMembers(for: existingGroup.id)
				guard currentMembers.count < SplitGroupRecord.maxPaneCount,
				      !currentMembers.contains(where: { $0.id == itemID }) else { return }
				let previousMembers = currentMembers.map(\.id)
				let insertionIndex = slotIndex.map { max(0, min($0, previousMembers.count)) } ?? previousMembers.count
				_ = try store.addItemToSplitGroup(groupID: existingGroup.id, itemID: itemID, at: insertionIndex)
				try reloadSnapshot()
				undoStack.record(
					.addedItemToSplit(
						itemID: itemID,
						previousGroup: existingGroup,
						previousMemberIDs: previousMembers,
						insertionIndex: insertionIndex,
						priorMove: priorMove
					)
				)
			} else {
				let orderedIDs = (slotIndex == 0) ? [itemID, targetItemID] : [targetItemID, itemID]
				let group = try store.createSplitGroup(
					itemIDs: orderedIDs,
					anchorItemID: targetItemID,
					createdAt: now()
				)
				try reloadSnapshot()
				undoStack.record(
					.createdSplitGroup(
						group: group,
						memberIDs: orderedIDs,
						priorMove: priorMove
					)
				)
			}
			if let activeID = state.activeItem?.id,
			   let activeGroup = state.splitGroup(forItem: activeID),
			   state.splitMembers(for: activeGroup.id).contains(where: { $0.id == itemID || $0.id == targetItemID }) {
				syncStageForActiveSelection()
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "add item to split")
		}
	}

	func removeItemFromSplit(_ itemID: UUID) {
		guard let group = state.splitGroup(forItem: itemID) else { return }
		let previousMembers = state.splitMembers(for: group.id).map(\.id)
		do {
			try store.removeItemFromSplitGroup(itemID: itemID)
			try reloadSnapshot()
			if previousMembers.count <= 2 {
				undoStack.record(.dissolvedSplitGroup(group: group, memberIDs: previousMembers))
			} else {
				undoStack.record(
					.removedItemFromSplit(
						itemID: itemID,
						previousGroup: group,
						previousMemberIDs: previousMembers
					)
				)
			}
			syncStageForActiveSelection()
			refresh()
		} catch {
			reportStoreError(error, operation: "remove item from split")
		}
	}

	func unsplitGroup(_ groupID: UUID) {
		guard let group = state.splitGroup(for: groupID) else { return }
		let members = state.splitMembers(for: groupID).map(\.id)
		do {
			try store.dissolveSplitGroup(groupID: groupID)
			try reloadSnapshot()
			undoStack.record(.dissolvedSplitGroup(group: group, memberIDs: members))
			syncStageForActiveSelection()
			refresh()
		} catch {
			reportStoreError(error, operation: "unsplit group")
		}
	}

	func updateSplitRatios(groupID: UUID, ratios: [Double]) {
		do {
			let updated = try store.updateSplitRatios(groupID: groupID, ratios: ratios)
			state.updateSplitGroupInMemory(groupID) { $0.ratios = updated.ratios }
			if state.activeSplitGroup?.id == groupID {
				syncStagePanesOnly()
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "update split ratios")
		}
	}

	func updateSplitOrientation(groupID: UUID, orientation: SplitOrientation) {
		guard let existing = state.splitGroup(for: groupID),
		      existing.orientation != orientation else {
			return
		}
		let oldOrientation = existing.orientation
		do {
			let updated = try store.updateSplitOrientation(groupID: groupID, orientation: orientation)
			state.updateSplitGroupInMemory(groupID) { $0.orientation = updated.orientation }
			undoStack.record(
				.changedSplitOrientation(
					groupID: groupID,
					oldOrientation: oldOrientation,
					newOrientation: updated.orientation
				)
			)
			if state.activeSplitGroup?.id == groupID {
				syncStagePanesOnly()
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "update split orientation")
		}
	}

	func toggleSplitOrientation(groupID: UUID) {
		guard let group = state.splitGroup(for: groupID),
		      state.splitMembers(for: group.id).count >= 2 else {
			return
		}
		let nextOrientation: SplitOrientation = (group.orientation == .horizontal) ? .vertical : .horizontal
		updateSplitOrientation(groupID: group.id, orientation: nextOrientation)
	}

	func toggleActiveSplitOrientation() {
		guard let group = state.activeSplitGroup else {
			return
		}
		toggleSplitOrientation(groupID: group.id)
	}

	func closeActiveSplitPane() {
		guard state.activeSplitGroup != nil, let activeID = state.activeItem?.id else {
			return
		}
		closeItem(activeID)
	}

	func isCurrentSplitExpanded() -> Bool {
		guard let group = state.activeSplitGroup,
		      let activeID = state.activeItem?.id else {
			return false
		}
		let members = state.splitMembers(for: group.id)
		guard members.count >= 2,
		      let activeIndex = members.firstIndex(where: { $0.id == activeID }) else {
			return false
		}
		let normalized = SplitGroupRecord.normalizedRatios(group.ratios, count: members.count)
		let expandedShare = Self.expandedSplitRatio(paneCount: members.count)
		return normalized[activeIndex] >= expandedShare - 0.02
	}

	func expandOrRestoreCurrentSplit() {
		guard let group = state.activeSplitGroup,
		      let activeID = state.activeItem?.id else {
			return
		}
		let members = state.splitMembers(for: group.id)
		let count = members.count
		guard count >= 2,
		      let activeIndex = members.firstIndex(where: { $0.id == activeID }) else {
			return
		}
		if isCurrentSplitExpanded() {
			updateSplitRatios(groupID: group.id, ratios: SplitGroupRecord.equalRatios(count: count))
			return
		}
		let expandedShare = Self.expandedSplitRatio(paneCount: count)
		let otherShare = (1.0 - expandedShare) / Double(count - 1)
		let targetRatios = (0..<count).map { index in
			index == activeIndex ? expandedShare : otherShare
		}
		updateSplitRatios(groupID: group.id, ratios: targetRatios)
	}

	private static func expandedSplitRatio(paneCount: Int) -> Double {
		let maxAllowed = 1.0 - Double(max(1, paneCount - 1)) * SplitGroupRecord.minPaneRatio
		return min(0.75, maxAllowed)
	}

	@discardableResult
	func reorderSplitPane(groupID: UUID, itemID: UUID, toIndex: Int) -> Bool {
		guard let previousGroup = state.splitGroup(for: groupID) else { return false }
		let previousMembers = state.splitMembers(for: groupID).map(\.id)
		guard let currentIndex = previousMembers.firstIndex(of: itemID) else { return false }
		let clampedTarget = max(0, min(toIndex, previousMembers.count - 1))
		guard currentIndex != clampedTarget else { return false }
		do {
			let updatedGroup = try store.reorderSplitGroup(groupID: groupID, itemID: itemID, toIndex: clampedTarget)
			try reloadSnapshot()
			let newMembers = state.splitMembers(for: groupID).map(\.id)
			undoStack.record(
				.reorderedSplitGroup(
					previousGroup: previousGroup,
					previousMemberIDs: previousMembers,
					newGroup: updatedGroup,
					newMemberIDs: newMembers
				)
			)
			syncStageForActiveSelection()
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "reorder split pane")
			return false
		}
	}

	func stageSplitDropContext(for draggedItemID: UUID, dragToken: UUID?) -> StageSplitDropContext? {
		guard !layout.stage.isCreateSpaceBackdropVisible,
		      !layout.stage.peekModel.isPresented,
		      !layout.sidebar.model.isLibraryPresented,
		      !layout.sidebar.model.isCreatingSpace,
		      let dragged = state.item(for: draggedItemID),
		      dragged.kind == .tab,
		      dragged.section != .favorite,
		      let draggedSpaceID = dragged.spaceID,
		      let active = state.activeItem,
		      active.kind == .tab,
		      active.section != .favorite,
		      active.spaceID == draggedSpaceID else {
			return nil
		}

		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				let memberIDs = members.map(\.id)
				let paneFrames = layout.stage.paneViews.map(\.frame)
				let context = StageSplitDropContext(
					draggedItemID: draggedItemID,
					dragToken: dragToken,
					activeSplitGroupID: group.id,
					activePaneIDs: memberIDs,
					activePaneFrames: paneFrames.count == memberIDs.count ? paneFrames : [],
					orientation: group.orientation
				)
				return context.canAcceptAnyDrop ? context : nil
			}
		}

		guard active.id != draggedItemID else { return nil }
		return StageSplitDropContext(
			draggedItemID: draggedItemID,
			dragToken: dragToken,
			activeSplitGroupID: nil,
			activePaneIDs: [active.id],
			activePaneFrames: [layout.stage.bounds],
			orientation: .horizontal
		)
	}

	@discardableResult
	func commitStageSplitDrop(draggedItemID: UUID, target: StageSplitDropTarget) -> Bool {
		switch target {
		case let .createSplit(anchorItemID, slotIndex):
			guard draggedItemID != anchorItemID else { return false }
			addItemToSplit(draggedItemID, with: anchorItemID, atSlotIndex: slotIndex)
			if let draggedGroupID = state.splitGroup(forItem: draggedItemID)?.id,
			   draggedGroupID == state.splitGroup(forItem: anchorItemID)?.id {
				activateItem(draggedItemID)
				return true
			}
			return false

		case let .insertIntoSplit(groupID, anchorItemID, slotIndex):
			guard state.splitGroup(for: groupID) != nil else { return false }
			addItemToSplit(draggedItemID, with: anchorItemID, atSlotIndex: slotIndex)
			if let draggedGroupID = state.splitGroup(forItem: draggedItemID)?.id,
			   draggedGroupID == groupID,
			   draggedGroupID == state.splitGroup(forItem: anchorItemID)?.id {
				activateItem(draggedItemID)
				return true
			}
			return false

		case let .reorderInSplit(groupID, memberItemID, targetSlotIndex):
			guard memberItemID == draggedItemID else { return false }
			return reorderSplitPane(groupID: groupID, itemID: memberItemID, toIndex: targetSlotIndex)
		}
	}

	// MARK: - Split Pane Toolbar Actions

	func navigatePaneBack(_ itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		guard let handle = state.tabHandles[itemID],
		      state.liveTabStates[itemID]?.canGoBack == true else {
			return
		}
		_ = api.pointee.tab_back?(handle)
	}

	func navigatePaneForward(_ itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		guard let handle = state.tabHandles[itemID],
		      state.liveTabStates[itemID]?.canGoForward == true else {
			return
		}
		_ = api.pointee.tab_forward?(handle)
	}

	func reloadOrStopPane(_ itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		guard let handle = state.tabHandles[itemID] else { return }
		if state.liveTabStates[itemID]?.isLoading == true {
			_ = api.pointee.tab_stop?(handle)
		} else {
			reloadItem(itemID, ignoreCache: false)
		}
	}

	func editPaneURL(_ itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		perform(.editLocation)
	}

	func copyPaneLink(_ itemID: UUID) {
		copyItemLink(itemID)
	}

	func openPaneSiteControls(_ itemID: UUID) {
		if state.activeItem?.id != itemID {
			activateItem(itemID)
		}
		layout.sidebar.model.prepareSiteControlsPresentation()
	}

	func shareActiveSplitView() {
		let urls = state.activeSplitMembers.compactMap {
			SidebarSplitShareHelper.shareableURL(for: $0.effectiveURL)
		}
		guard !urls.isEmpty else { return }
		SidebarSplitShareHelper.presentSharePicker(for: urls)
	}

	func ensureStageSplitPaneCallbacksWired() {
		layout.stage.siteControlsSidebarModel = layout.sidebar.model
		if layout.stage.onToggleSidebarFromPane == nil {
			layout.stage.onToggleSidebarFromPane = { [weak self] in
				self?.perform(.toggleSidebar)
			}
		}
		if layout.stage.onBackPane == nil {
			layout.stage.onBackPane = { [weak self] itemID in
				self?.navigatePaneBack(itemID)
			}
		}
		if layout.stage.onForwardPane == nil {
			layout.stage.onForwardPane = { [weak self] itemID in
				self?.navigatePaneForward(itemID)
			}
		}
		if layout.stage.onReloadPane == nil {
			layout.stage.onReloadPane = { [weak self] itemID in
				self?.reloadOrStopPane(itemID)
			}
		}
		if layout.stage.onEditURLPane == nil {
			layout.stage.onEditURLPane = { [weak self] itemID in
				self?.editPaneURL(itemID)
			}
		}
		if layout.stage.onCopyLinkPane == nil {
			layout.stage.onCopyLinkPane = { [weak self] itemID in
				self?.copyPaneLink(itemID)
			}
		}
		if layout.stage.onOpenSiteControlsPane == nil {
			layout.stage.onOpenSiteControlsPane = { [weak self] itemID in
				self?.openPaneSiteControls(itemID)
			}
		}
		if layout.stage.onNavigationStackPane == nil {
			layout.stage.onNavigationStackPane = { [weak self] itemID in
				self?.navigationStack(forItemID: itemID) ?? .empty
			}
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
				if self.state.activeItem?.id != itemID {
					self.activateItem(itemID)
				}
				if self.createNewSplitPane(direction: direction) != nil {
					self.perform(.editLocation)
				}
			}
		}
		if layout.stage.onSeparatePaneFromSplit == nil {
			layout.stage.onSeparatePaneFromSplit = { [weak self] itemID in
				self?.removeItemFromSplit(itemID)
			}
		}
		if layout.stage.onToggleSplitOrientation == nil {
			layout.stage.onToggleSplitOrientation = { [weak self] in
				self?.toggleActiveSplitOrientation()
			}
		}
		if layout.stage.onShareSplitView == nil {
			layout.stage.onShareSplitView = { [weak self] in
				self?.shareActiveSplitView()
			}
		}
	}

	func makeStagePaneDescriptors(
		for members: [SidebarItemRecord],
		focusedItemID: UUID?
	) -> [StagePaneDescriptor] {
		members.map { member in
			let handle = state.tabHandles[member.id]
			let runtime = state.liveTabStates[member.id]
			let pendingURL = handle.flatMap { state.pendingNavigations[$0] }
			let effectiveURL = (pendingURL?.isEmpty == false ? pendingURL : nil) ?? member.effectiveURL ?? ""
			return StagePaneDescriptor(
				itemID: member.id,
				title: member.displayTitle,
				urlString: effectiveURL,
				isFocused: member.id == focusedItemID,
				hasAttachedWebView: handle != nil,
				canGoBack: runtime?.canGoBack ?? false,
				canGoForward: runtime?.canGoForward ?? false,
				isLoading: runtime?.isLoading ?? false,
				pageThemeColor: runtime?.pageThemeColor
			)
		}
	}

	// MARK: - Stage Multi-Pane Attachment Helpers

	func splitUndoSnapshot(for itemID: UUID) -> SplitUndoSnapshot? {
		guard let group = state.splitGroup(forItem: itemID) else { return nil }
		let members = state.splitMembers(for: group.id).map(\.id)
		guard members.count >= 2 else { return nil }
		return SplitUndoSnapshot(group: group, orderedMemberIDs: members)
	}

	func splitUndoSnapshots(for itemIDs: [UUID]) -> [SplitUndoSnapshot] {
		var seenGroupIDs: Set<UUID> = []
		var snapshots: [SplitUndoSnapshot] = []
		for itemID in itemIDs {
			guard let group = state.splitGroup(forItem: itemID),
			      seenGroupIDs.insert(group.id).inserted else { continue }
			let members = state.splitMembers(for: group.id).map(\.id)
			if members.count >= 2 {
				snapshots.append(SplitUndoSnapshot(group: group, orderedMemberIDs: members))
			}
		}
		return snapshots
	}

	func syncStagePanesOnly() {
		ensureStageSplitPaneCallbacksWired()
		let theme = previewingTheme ?? state.activeSpace?.theme ?? .default
		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				let descriptors = makeStagePaneDescriptors(for: members, focusedItemID: state.activeItem?.id)
				layout.stage.setSplitPanes(
					descriptors,
					ratios: group.ratios,
					orientation: group.orientation,
					theme: theme
				)
				return
			}
		}
		layout.stage.setSplitPanes([], ratios: [], theme: theme)
	}

	func syncStageForActiveSelection() {
		syncStagePanesOnly()
		guard let active = state.activeItem else {
			detachAllStageHandles()
			return
		}
		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				let singleHostID = ObjectIdentifier(layout.stage.webHostView)
				var targetHandles: Set<ri_handle> = []
				for member in members {
					guard state.isProfileReady(member.profileID) else { continue }
					if let handle = ensureLiveHandle(for: member) {
						state.removeWarmPooledHandle(handle)
						let hostView = layout.stage.webHostView(for: member.id)
						attachHandleIfNeeded(handle, to: hostView)
						_ = api.pointee.tab_set_visible?(handle, 1)
						hostView.pageHostView.fitContent()
						targetHandles.insert(handle)
						if state.liveTabStates[member.id]?.pageThemeColor == nil,
						   sdkBridge.hasThemeColorAPI,
						   let queriedColor = sdkBridge.themeColor(forTab: handle) {
							state.liveTabStates[member.id]?.pageThemeColor = queriedColor
							layout.stage.setPageThemeColor(queriedColor, for: member.id)
						} else {
							layout.stage.setPageThemeColor(state.liveTabStates[member.id]?.pageThemeColor, for: member.id)
						}
					}
				}
				for oldHandle in Array(state.attachedHandles) where !targetHandles.contains(oldHandle) {
					let wasInSingleStageHost = (state.attachedHostViewsByHandle[oldHandle] == singleHostID)
					exitHTML5FullScreenIfNeeded(forTab: oldHandle)
					_ = api.pointee.tab_set_visible?(oldHandle, 0)
					state.attachedHandles.remove(oldHandle)
					state.attachedHostViewsByHandle.removeValue(forKey: oldHandle)
					if wasInSingleStageHost
						&& state.itemIDsByTabHandle[oldHandle] != nil
						&& state.warmWebViewPoolCapacity > 0 {
						state.recordWarmPooledHandle(oldHandle)
					} else {
						_ = api.pointee.tab_detach?(oldHandle)
					}
				}
				evictOverflowWarmPooledHandles()
				if let focusedHandle = state.tabHandles[active.id], targetHandles.contains(focusedHandle) {
					state.activeAttachedHandle = focusedHandle
					_ = api.pointee.tab_focus?(focusedHandle)
				} else {
					state.activeAttachedHandle = targetHandles.first
				}
				syncDevToolsHostingForStageIfNeeded()
				return
			}
		}
		if state.isProfileReady(active.profileID), let handle = state.tabHandles[active.id] {
			switchEngineToLiveHandle(handle)
		} else if state.isProfileReady(active.profileID) {
			_ = instantiateAndAttach(active)
		}
	}

	func attachHandleIfNeeded(_ handle: ri_handle, to hostView: StageWebHostView) {
		let hostID = ObjectIdentifier(hostView)
		if state.attachedHandles.contains(handle) && state.attachedHostViewsByHandle[handle] == hostID {
			return
		}
		let viewPtr = Unmanaged.passUnretained(hostView.pageHostView).toOpaque()
		report(api.pointee.tab_attach?(handle, viewPtr) ?? RI_FAILED, operation: "attach tab")
		state.attachedHandles.insert(handle)
		state.attachedHostViewsByHandle[handle] = hostID
	}

	func detachHandleFromStage(_ handle: ri_handle) {
		exitHTML5FullScreenIfNeeded(forTab: handle)
		_ = api.pointee.tab_set_visible?(handle, 0)
		_ = api.pointee.tab_detach?(handle)
		state.attachedHandles.remove(handle)
		state.attachedHostViewsByHandle.removeValue(forKey: handle)
		state.removeWarmPooledHandle(handle)
		if state.activeAttachedHandle == handle {
			state.activeAttachedHandle = nil
		}
		syncDevToolsHostingForStageIfNeeded()
	}

	func detachAllStageHandles() {
		if let fsHandle = state.fullscreenTabHandle, fsHandle != state.activePeekTabHandle {
			exitHTML5FullScreen(forTab: fsHandle)
		}
		for handle in state.attachedHandles {
			_ = api.pointee.tab_set_visible?(handle, 0)
			_ = api.pointee.tab_detach?(handle)
		}
		if let single = state.activeAttachedHandle, !state.attachedHandles.contains(single) {
			_ = api.pointee.tab_set_visible?(single, 0)
			_ = api.pointee.tab_detach?(single)
		}
		for pooled in state.takeAllWarmPooledHandles() where !state.attachedHandles.contains(pooled) && pooled != state.activeAttachedHandle {
			_ = api.pointee.tab_detach?(pooled)
		}
		state.attachedHandles.removeAll()
		state.attachedHostViewsByHandle.removeAll()
		state.activeAttachedHandle = nil
		syncDevToolsHostingForStageIfNeeded()
	}

	func ensureLiveHandle(for item: SidebarItemRecord) -> ri_handle? {
		if let existing = state.tabHandles[item.id] {
			return existing
		}
		guard let profileHandle = state.profileHandles[item.profileID] else { return nil }
		let wasSleeping = item.isSleeping
		let savedScroll = item.savedScrollPosition
		let targetURL = item.effectiveURL.flatMap { $0.isEmpty ? nil : $0 } ?? "about:blank"

		if wasSleeping {
			do {
				try store.setTabSleeping(itemID: item.id, isSleeping: false, savedScroll: savedScroll)
				state.updateItemInMemory(item.id) { $0.isSleeping = false }
			} catch {
				reportStoreError(error, operation: "clear sleeping state on wake")
			}
		}

		var newHandle: ri_handle = 0
		let status: ri_status
		if wasSleeping && targetURL != "about:blank" && api.pointee.tab_navigate != nil {
			status = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
			if status == RI_OK && newHandle != 0 {
				let navStatus = targetURL.withCString { api.pointee.tab_navigate?(newHandle, $0) ?? RI_FAILED }
				report(navStatus, operation: "navigate woken sleeping tab")
			}
		} else {
			status = targetURL.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		}
		report(status, operation: "create tab")
		guard status == RI_OK, newHandle != 0 else { return nil }

		if wasSleeping, let savedScroll {
			state.pendingScrollRestore[item.id] = savedScroll
		}

		state.tabHandles[item.id] = newHandle
		state.itemIDsByTabHandle[newHandle] = item.id
		state.liveTabStates[item.id] = LiveTabRuntimeState(itemID: item.id, profileID: item.profileID, handle: newHandle)
		state.pendingNavigations[newHandle] = targetURL
		return newHandle
	}
}
