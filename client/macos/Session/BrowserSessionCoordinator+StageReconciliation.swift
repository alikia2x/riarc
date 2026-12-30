import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Declarative Stage Reconciler

	/// Single authoritative stage reconciler. Always invoked AFTER model updates
	/// (`state.snapshot`, `activeSpace`, `activeItem`, `activeSplitGroup`) so
	/// AppKit stage chrome, split pane themes, warm pool, DevTools hosting, and
	/// headless Chromium window host state stay strictly synchronized.
	func reconcileStage(focusActiveTab: Bool = true) {
		syncStagePanesOnly()
		let activeSpace = state.activeSpace
		guard let active = state.activeItem,
		      let activeSpace,
		      active.kind == .tab,
		      active.profileID == activeSpace.profileID,
		      active.section == .favorite || active.spaceID == activeSpace.id else {
			dismissExtensionPopupIfPresented()
			detachAllStageHandles()
			syncAllWindowHostTabs()
			let isReady = activeSpace.map { state.isProfileReady($0.profileID) } ?? false
			syncExtensionsForActiveContext(forceRefresh: isReady)
			return
		}

		openProfileIfNeeded(active.profileID)
		guard state.isProfileReady(active.profileID) else {
			state.profileRuntime.mutateSession(active.profileID) {
				$0.pendingActivationItemID = active.id
			}
			dismissExtensionPopupIfPresented()
			detachAllStageHandles()
			syncAllWindowHostTabs()
			syncExtensionsForActiveContext(forceRefresh: false)
			return
		}

		let singleHostID = ObjectIdentifier(layout.stage.webHostView)

		if let group = state.activeSplitGroup {
			let members = state.splitMembers(for: group.id)
			if members.count >= 2 {
				var targetHandles: Set<ri_handle> = []
				for member in members where state.isProfileReady(member.profileID) {
					guard let handle = ensureLiveHandle(for: member) else { continue }
					let hostView = layout.stage.webHostView(for: member.id)
					if attachHandleIfNeeded(handle, to: hostView) {
						_ = api.pointee.tab_set_visible?(handle, 1)
						hostView.pageHostView.fitContent()
						targetHandles.insert(handle)
						syncPageThemeColorOnStage(forItemID: member.id, handle: handle)
					}
				}
				hideOrDetachOutgoingHandles(excluding: targetHandles, singleHostID: singleHostID)
				evictOverflowWarmPooledHandles()

				if let focusedHandle = state.tabRuntime.handle(forItemID: active.id),
				   targetHandles.contains(focusedHandle) {
					state.activeAttachedHandle = focusedHandle
					if focusActiveTab && !layout.overlayController.hasActiveFocusLock {
						_ = api.pointee.tab_focus?(focusedHandle)
					}
				} else {
					state.activeAttachedHandle = targetHandles.first
				}
				syncDevToolsHostingForStageIfNeeded()
				syncWindowHostTabs(forProfile: active.profileID)
				if extensionPopupController.isPresented {
					if let focusedHandle = state.activeAttachedHandle {
						if extensionPopupController.activeTabHandle.isValid
							&& extensionPopupController.activeTabHandle != EngineTabHandle(rawValue: focusedHandle) {
							dismissExtensionPopupIfPresented()
						}
					} else {
						dismissExtensionPopupIfPresented()
					}
				}
				syncExtensionsForActiveContext(forceRefresh: true)
				return
			}
		}

		// Single-tab mode.
		guard let nextHandle = ensureLiveHandle(for: active) else {
			detachAllStageHandles()
			syncWindowHostTabs(forProfile: active.profileID)
			syncExtensionsForActiveContext(forceRefresh: true)
			return
		}
		if extensionPopupController.isPresented,
		   extensionPopupController.activeTabHandle.isValid,
		   extensionPopupController.activeTabHandle != EngineTabHandle(rawValue: nextHandle) {
			dismissExtensionPopupIfPresented()
		}
		if switchEngineToLiveHandle(nextHandle, focusTab: focusActiveTab) {
			syncPageThemeColorOnStage(forItemID: active.id, handle: nextHandle)
		} else {
			detachAllStageHandles()
		}
		syncWindowHostTabs(forProfile: active.profileID)
		syncExtensionsForActiveContext(forceRefresh: true)
	}

	private func syncPageThemeColorOnStage(forItemID itemID: UUID, handle: ri_handle) {
		if state.tabRuntime.runtime(forItemID: itemID)?.pageThemeColor == nil,
		   sdkBridge.hasThemeColorAPI,
		   let queriedColor = sdkBridge.themeColor(forTab: handle) {
			state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.pageThemeColor = queriedColor }
			layout.stage.setPageThemeColor(queriedColor, for: itemID)
		} else {
			layout.stage.setPageThemeColor(state.tabRuntime.runtime(forItemID: itemID)?.pageThemeColor, for: itemID)
		}
	}

	private func hideOrDetachOutgoingHandles(
		excluding targetHandles: Set<ri_handle>,
		singleHostID: ObjectIdentifier
	) {
		var outgoing = state.tabRuntime.attachedHandles
		if let current = state.activeAttachedHandle {
			outgoing.insert(current)
		}
		outgoing.subtract(targetHandles)
		for oldHandle in outgoing {
			let wasInSingleStageHost = (state.tabRuntime.attachedHostViewID(forHandle: oldHandle) == singleHostID)
			cancelBackgroundThumbnailCapture(forTab: oldHandle)
			exitHTML5FullScreenIfNeeded(forTab: oldHandle)
			_ = api.pointee.tab_set_visible?(oldHandle, 0)
			tabLifecycleService.markDetached(oldHandle)
			if wasInSingleStageHost
				&& state.tabRuntime.itemID(forHandle: oldHandle) != nil
				&& state.warmWebViewPoolCapacity > 0 {
				state.tabRuntime.recordWarmPooledHandle(oldHandle)
			} else {
				_ = api.pointee.tab_detach?(oldHandle)
			}
		}
	}

	@discardableResult
	func attachHandleIfNeeded(_ handle: ri_handle, to hostView: StageWebHostView) -> Bool {
		let hostID = ObjectIdentifier(hostView)
		if state.tabRuntime.attachedHostViewID(forHandle: handle) == hostID {
			state.tabRuntime.removeWarmPooledHandle(handle)
			return true
		}
		let viewPtr = Unmanaged.passUnretained(hostView.pageHostView).toOpaque()
		let status = api.pointee.tab_attach?(handle, viewPtr) ?? RI_FAILED
		report(status, operation: "attach tab")
		guard status == RI_OK else {
			return false
		}
		tabLifecycleService.markAttached(handle, to: hostID)
		return true
	}

	@discardableResult
	func switchEngineToLiveHandle(_ nextHandle: ri_handle, focusTab: Bool = true) -> Bool {
		let prev = state.activeAttachedHandle
		let singleHostID = ObjectIdentifier(layout.stage.webHostView)
		if prev == nextHandle
			&& state.tabRuntime.attachedHandles == [nextHandle]
			&& state.tabRuntime.attachedHostViewID(forHandle: nextHandle) == singleHostID {
			_ = api.pointee.tab_set_visible?(nextHandle, 1)
			layout.stage.webHostView.pageHostView.fitContent()
			if focusTab && !layout.overlayController.hasActiveFocusLock {
				_ = api.pointee.tab_focus?(nextHandle)
			}
			syncDevToolsHostingForStageIfNeeded()
			return true
		}

		if let prev, prev != nextHandle {
			cancelBackgroundThumbnailCapture(forTab: prev)
		}

		var outgoingHandles = state.tabRuntime.attachedHandles
		if let prev {
			outgoingHandles.insert(prev)
		}
		outgoingHandles.remove(nextHandle)

		for outgoing in outgoingHandles {
			exitHTML5FullScreenIfNeeded(forTab: outgoing)
		}

		// Attach/promote and reveal the incoming handle BEFORE hiding outgoing
		// handles so the stage never passes through a zero-visible-web-view frame.
		let view = Unmanaged.passUnretained(layout.stage.webHostView.pageHostView).toOpaque()
		let attachStatus = api.pointee.tab_attach?(nextHandle, view) ?? RI_FAILED
		report(attachStatus, operation: "attach tab")
		guard attachStatus == RI_OK else {
			return false
		}
		_ = api.pointee.tab_set_visible?(nextHandle, 1)
		layout.stage.webHostView.pageHostView.fitContent()
		if focusTab && !layout.overlayController.hasActiveFocusLock {
			_ = api.pointee.tab_focus?(nextHandle)
		}

		for outgoing in outgoingHandles {
			let wasInSingleStageHost = (state.tabRuntime.attachedHostViewID(forHandle: outgoing) == singleHostID)
			cancelBackgroundThumbnailCapture(forTab: outgoing)
			_ = api.pointee.tab_set_visible?(outgoing, 0)
			tabLifecycleService.markDetached(outgoing)
			if wasInSingleStageHost
				&& state.tabRuntime.itemID(forHandle: outgoing) != nil
				&& state.warmWebViewPoolCapacity > 0 {
				state.tabRuntime.recordWarmPooledHandle(outgoing)
			} else {
				_ = api.pointee.tab_detach?(outgoing)
			}
		}

		tabLifecycleService.markAttached(nextHandle, to: singleHostID, isActive: true)
		evictOverflowWarmPooledHandles()
		syncDevToolsHostingForStageIfNeeded()
		return true
	}

	func detachHandleFromStage(_ handle: ri_handle) {
		exitHTML5FullScreenIfNeeded(forTab: handle)
		cancelBackgroundThumbnailCapture(forTab: handle)
		_ = api.pointee.tab_set_visible?(handle, 0)
		_ = api.pointee.tab_detach?(handle)
		tabLifecycleService.markDetached(handle)
		state.tabRuntime.removeWarmPooledHandle(handle)
		syncDevToolsHostingForStageIfNeeded()
	}

	func detachAllStageHandles() {
		if let fsHandle = state.tabRuntime.fullscreenTabHandle, fsHandle != state.activePeekTabHandle {
			exitHTML5FullScreen(forTab: fsHandle)
		}
		let currentAttached = state.tabRuntime.attachedHandles
		for handle in currentAttached {
			cancelBackgroundThumbnailCapture(forTab: handle)
			_ = api.pointee.tab_set_visible?(handle, 0)
			_ = api.pointee.tab_detach?(handle)
		}
		if let single = state.activeAttachedHandle, !currentAttached.contains(single) {
			cancelBackgroundThumbnailCapture(forTab: single)
			_ = api.pointee.tab_set_visible?(single, 0)
			_ = api.pointee.tab_detach?(single)
		}
		for pooled in state.tabRuntime.takeAllWarmPooledHandles()
			where !currentAttached.contains(pooled) && pooled != state.activeAttachedHandle {
			_ = api.pointee.tab_detach?(pooled)
		}
		state.tabRuntime.clearAllAttachments()
		syncDevToolsHostingForStageIfNeeded()
	}

	func evictOverflowWarmPooledHandles() {
		for evicted in state.tabRuntime.takeOverflowWarmPooledHandles() {
			_ = api.pointee.tab_detach?(evicted)
		}
	}

	func evictWarmPooledHandles(forProfile profileID: UUID) {
		let matching = state.tabRuntime.warmPooledHandles.filter { handle in
			state.tabRuntime.runtime(forHandle: handle)?.profileID == profileID
		}
		for handle in matching {
			_ = state.tabRuntime.removeWarmPooledHandle(handle)
			_ = api.pointee.tab_detach?(handle)
		}
	}

	// MARK: - Live Tab Instantiation, Leak Guards & Single Cleanup Path

	/// Always closes an uncommitted Chromium tab handle when persistence or
	/// insertion fails so no orphaned WebContents leaks in the engine.
	func closeUncommittedHandle(_ handle: ri_handle, operation: String = "close uncommitted tab") {
		guard handle != 0 else { return }
		tabLifecycleService.markIntentionalClose(handle)
		let status = api.pointee.tab_close?(handle) ?? RI_FAILED
		if status != RI_OK {
			_ = tabLifecycleService.consumeIntentionalClose(handle)
			report(status, operation: operation)
		}
	}

	func ensureLiveHandle(for item: SidebarItemRecord) -> ri_handle? {
		if let existing = state.tabRuntime.handle(forItemID: item.id) {
			return existing
		}
		guard let profileHandle = state.profileRuntime.handle(forProfileID: item.profileID) else { return nil }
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
			state.tabRuntime.pendingScrollRestoreByItemID[item.id] = savedScroll
		}

		var runtime = LiveTabRuntimeState(itemID: item.id, profileID: item.profileID, handle: newHandle)
		runtime.provisionalURL = targetURL
		runtime.committedURL = (targetURL == "about:blank") ? "about:blank" : item.effectiveURL
		if item.isMuted {
			let muteStatus = api.pointee.tab_set_muted?(newHandle, 1) ?? RI_UNSUPPORTED
			if muteStatus == RI_OK {
				runtime.isMuted = true
			}
		}
		tabLifecycleService.registerLiveTab(runtime)
		syncWindowHostTabs(forProfile: item.profileID)
		return newHandle
	}

	struct LiveTabTeardownResult {
		let closedHandle: ri_handle?
		let wasAttached: Bool
		let succeeded: Bool
	}

	/// Single authoritative live-tab teardown path delegating all state cleanup
	/// to `TabRuntimeRegistry.removeLiveRuntime`.
	@discardableResult
	func teardownLiveTab(
		for itemID: UUID,
		operation: String = "close tab",
		abortOnCloseFailure: Bool = true,
		clearRecoveryState: Bool = true,
		clearAudioExemption: Bool = true,
		cancelSleepProbe: Bool = true
	) -> LiveTabTeardownResult {
		guard let runtime = state.tabRuntime.runtime(forItemID: itemID) else {
			if cancelSleepProbe {
				tabSleepManager.cancelProbe(for: itemID)
			}
			if clearRecoveryState {
				recoveryMonitor.clearState(for: itemID)
			}
			state.tabRuntime.removeLiveRuntime(
				forItemID: itemID,
				clearPendingScroll: true,
				clearAudioExemption: clearAudioExemption,
				clearDevToolsExemption: true
			)
			return LiveTabTeardownResult(closedHandle: nil, wasAttached: false, succeeded: true)
		}

		let handle = runtime.handle
		let profileID = runtime.profileID
		let wasAttached = (state.activeAttachedHandle == handle || runtime.isAttached)
		if activeContextMenu?.tab == handle {
			cancelContextMenu()
		}
		if extensionPopupController.isPresented && extensionPopupController.activeTabHandle == EngineTabHandle(rawValue: handle) {
			dismissExtensionPopupIfPresented()
		}
		tabLifecycleService.markIntentionalClose(handle)
		let status = api.pointee.tab_close?(handle) ?? RI_FAILED
		if abortOnCloseFailure {
			report(status, operation: operation)
			guard status == RI_OK else {
				_ = tabLifecycleService.consumeIntentionalClose(handle)
				return LiveTabTeardownResult(closedHandle: handle, wasAttached: wasAttached, succeeded: false)
			}
		} else if status != RI_OK {
			_ = tabLifecycleService.consumeIntentionalClose(handle)
		}

		scriptTracker.cancelRequests(forTabHandle: handle)
		cancelBackgroundThumbnailCapture(forTab: handle)
		sdkBridge.cancelPendingCaptures(forTab: handle)
		cancelWebPlatformState(forTabHandle: handle)
		cleanupDevToolsForClosedTab(handle, itemID: itemID)
		tabLifecycleService.removeLiveRuntime(
			forItemID: itemID,
			wasAttached: wasAttached,
			clearPendingScroll: true,
			clearAudioExemption: clearAudioExemption,
			clearDevToolsExemption: true
		)
		layout.stage.setPageThemeColor(nil, for: itemID)
		if cancelSleepProbe {
			tabSleepManager.cancelProbe(for: itemID)
		}
		if clearRecoveryState {
			recoveryMonitor.clearState(for: itemID)
		}
		syncWindowHostTabs(forProfile: profileID)
		return LiveTabTeardownResult(closedHandle: handle, wasAttached: wasAttached, succeeded: true)
	}

	func closeLiveHandleOnly(for itemID: UUID, clearRecoveryState: Bool = true) {
		_ = teardownLiveTab(
			for: itemID,
			operation: "close tab",
			abortOnCloseFailure: false,
			clearRecoveryState: clearRecoveryState
		)
	}

	// MARK: - Headless Browser Window Host Sync (via WindowTabPartitioner)

	func registerWindowHostIfNeeded(forProfile profileID: UUID) {
		guard sdkBridge.hasWindowHostAPI,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return
		}
		let isActiveSpaceProfile = (state.activeSpace?.profileID == profileID)
		let (orderedTabs, activeTab) = resolvedWindowHostTabList(forProfile: profileID)

		if isActiveSpaceProfile {
			// Replace any detached background host for this profile with the primary ArcWindow host.
			let existingWindows = appCore.windowTabPartitioner.registeredWindowIDs(forProfile: profileID)
			for existingID in existingWindows where existingID != primaryWindowID {
				appCore.windowTabPartitioner.unregisterWindow(existingID)
			}
			let previousProfileID = appCore.windowTabPartitioner.activeProfileID(for: primaryWindowID)
			let windowIsActive = !isStopped && (window.isKeyWindow || window.isMainWindow || !showWindow)
			let result = appCore.activateWindowHost(
				windowID: primaryWindowID,
				profileID: profileID,
				profileHandle: profileHandle,
				nativeWindow: window,
				isWindowActive: windowIsActive,
				orderedTabs: orderedTabs,
				activeTab: activeTab,
				onEvictWarmPool: { [weak self] _, evictedProfileID in
					self?.evictWarmPooledHandles(forProfile: evictedProfileID)
				}
			)
			if let previousProfileID, previousProfileID != profileID {
				state.profileRuntime.mutateSession(previousProfileID) { $0.windowHandle = nil }
			}
			if result.status == RI_OK, let handle = result.handle {
				state.profileRuntime.mutateSession(profileID) { $0.windowHandle = handle }
			} else if result.status != RI_UNSUPPORTED {
				report(result.status, operation: "register headless window host")
			}
			return
		}

		// Background profile not displayed in `primaryWindowID`: bind an inactive
		// windowless host (`nativeWindow: nil`) under its own `WindowID` so
		// `primaryWindowID` strictly holds at most 1 host and `IsActive()` stays false.
		guard appCore.windowTabPartitioner.windowHandle(forProfile: profileID) == nil else {
			return
		}
		let backgroundWindowID = WindowID(profileID)
		let result = appCore.activateWindowHost(
			windowID: backgroundWindowID,
			profileID: profileID,
			profileHandle: profileHandle,
			nativeWindow: nil,
			isWindowActive: false,
			orderedTabs: orderedTabs,
			activeTab: activeTab
		)
		if result.status == RI_OK, let handle = result.handle {
			state.profileRuntime.mutateSession(profileID) { $0.windowHandle = handle }
		} else if result.status != RI_UNSUPPORTED {
			report(result.status, operation: "register headless window host")
		}
	}

	func syncWindowHostActiveState() {
		guard sdkBridge.hasWindowHostAPI else { return }
		let activeProfileID = state.activeSpace?.profileID
		let windowIsActive = !isStopped && (window.isKeyWindow || window.isMainWindow || !showWindow)

		if let activeProfileID {
			if state.isProfileReady(activeProfileID),
			   appCore.windowTabPartitioner.windowHandle(for: primaryWindowID, profileID: activeProfileID) == nil {
				registerWindowHostIfNeeded(forProfile: activeProfileID)
				return
			}
			if let previousProfileID = appCore.windowTabPartitioner.activeProfileID(for: primaryWindowID),
			   previousProfileID != activeProfileID {
				appCore.windowTabPartitioner.unregisterWindow(
					primaryWindowID,
					onEvictWarmPool: { [weak self] _, evictedProfileID in
						self?.evictWarmPooledHandles(forProfile: evictedProfileID)
					}
				)
				state.profileRuntime.mutateSession(previousProfileID) { $0.windowHandle = nil }
			}
		}

		let status = appCore.syncWindowHostActiveState(
			windowID: primaryWindowID,
			activeProfileID: activeProfileID,
			isWindowActive: windowIsActive
		)
		if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "set headless window active")
		}
	}

	private func resolvedWindowHostTabList(forProfile profileID: UUID) -> (tabs: [ri_handle], activeTab: ri_handle) {
		let orderedTabs = state.orderedLiveTabHandles(forProfile: profileID)
		let activeTab: ri_handle
		if let activeItem = state.activeItem,
		   activeItem.profileID == profileID,
		   let handle = state.tabRuntime.handle(forItemID: activeItem.id),
		   orderedTabs.contains(handle) {
			activeTab = handle
		} else if let attached = state.activeAttachedHandle, orderedTabs.contains(attached) {
			activeTab = attached
		} else {
			activeTab = orderedTabs.first ?? 0
		}
		return (orderedTabs, activeTab)
	}

	func syncWindowHostTabs(forProfile profileID: UUID) {
		guard sdkBridge.hasWindowHostAPI,
		      appCore.windowTabPartitioner.windowHandle(for: primaryWindowID, profileID: profileID) != nil else {
			return
		}
		let (orderedTabs, activeTab) = resolvedWindowHostTabList(forProfile: profileID)
		let status = appCore.syncWindowHostTabs(
			windowID: primaryWindowID,
			profileID: profileID,
			tabs: orderedTabs,
			activeTab: activeTab
		)
		if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "sync headless window tabs")
		}
	}

	func syncAllWindowHostTabs() {
		guard sdkBridge.hasWindowHostAPI else { return }
		if let activeProfileID = appCore.windowTabPartitioner.activeProfileID(for: primaryWindowID) {
			syncWindowHostTabs(forProfile: activeProfileID)
		}
	}

	// MARK: - Profile Opening & Space Context Activation

	func openProfileIfNeeded(_ profileID: UUID) {
		guard state.profileRuntime.handle(forProfileID: profileID) == nil,
		      !state.profileRuntime.isOpening(profileID),
		      let profile = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			return
		}
		var handle: ri_handle = 0
		let status = profile.engineKey.withCString { api.pointee.profile_open?($0, &handle) ?? RI_FAILED }
		report(status, operation: "open profile")
		guard status == RI_OK, handle != 0 else { return }
		state.profileRuntime.registerOpening(profileID: profileID, handle: handle)
	}

	func activateSpaceContext(_ space: SpaceRecord) {
		openProfileIfNeeded(space.profileID)
		if state.isProfileReady(space.profileID) {
			hydrateDormantFavicons(for: space.profileID)
		}
		syncWindowHostActiveState()
		reconcileStage()
	}
}
