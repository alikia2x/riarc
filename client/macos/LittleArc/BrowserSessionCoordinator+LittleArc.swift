import AppKit
import ObjectiveC

private var littleArcRuntimeStoreKey: UInt8 = 0

enum PendingExternalRoute {
	case space(url: String, spaceID: UUID)
	case littleArc(url: String?, preferredSpaceID: UUID?)
}

final class LittleArcRuntimeStore {
	var windowsByHandle: [ri_handle: LittleArcWindowController] = [:]
	var lastActiveAtByHandle: [ri_handle: Date] = [:]
	var pendingRoutesByProfileID: [UUID: [PendingExternalRoute]] = [:]

	deinit {
		let controllers = Array(windowsByHandle.values)
		windowsByHandle.removeAll()
		lastActiveAtByHandle.removeAll()
		pendingRoutesByProfileID.removeAll()
		for controller in controllers {
			controller.dismissProgrammatically()
		}
	}
}

extension BrowserSessionCoordinator: LittleArcWindowDelegate {
	// MARK: - Associated Little Arc Runtime Store

	var littleArcStore: LittleArcRuntimeStore {
		if let existing = objc_getAssociatedObject(self, &littleArcRuntimeStoreKey) as? LittleArcRuntimeStore {
			return existing
		}
		let created = LittleArcRuntimeStore()
		objc_setAssociatedObject(self, &littleArcRuntimeStoreKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
		onStopHooks.append { [weak self] in
			self?.closeAllLittleArcWindows()
		}
		return created
	}

	var littleArcWindows: [ri_handle: LittleArcWindowController] {
		littleArcStore.windowsByHandle
	}

	func isLittleArcTabHandle(_ handle: ri_handle) -> Bool {
		handle != 0 && littleArcStore.windowsByHandle[handle] != nil
	}

	func littleArcSpaceOptions() -> [LittleArcSpaceOption] {
		let profilesByID = Dictionary(uniqueKeysWithValues: state.snapshot.profiles.map { ($0.id, $0) })
		let showProfileName = state.snapshot.profiles.count > 1
		let sortedSpaces = state.snapshot.spaces.sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		return sortedSpaces.map { space in
			let profileName = profilesByID[space.profileID]?.name ?? "Default"
			return LittleArcSpaceOption(
				id: space.id,
				profileID: space.profileID,
				name: space.name,
				profileName: profileName,
				iconName: space.iconName,
				theme: space.theme,
				showProfileName: showProfileName && profileName.caseInsensitiveCompare(space.name) != .orderedSame
			)
		}
	}

	func refreshLittleArcSpaceOptions() {
		let store = littleArcStore
		guard !store.windowsByHandle.isEmpty else { return }
		let options = littleArcSpaceOptions()
		for controller in store.windowsByHandle.values {
			controller.updateSpaces(options)
		}
	}

	// MARK: - Open & Present Little Arc

	@discardableResult
	func openLittleArc(
		urlString: String? = nil,
		preferredProfileID: UUID? = nil,
		preferredSpaceID: UUID? = nil
	) -> LittleArcWindowController? {
		let trimmedURL = urlString?.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedURL = (trimmedURL?.isEmpty == false) ? trimmedURL : nil

		let resolvedSpace: SpaceRecord? = {
			if let preferredSpaceID, let exact = state.space(for: preferredSpaceID) {
				return exact
			}
			if let preferredProfileID {
				if let active = state.activeSpace, active.profileID == preferredProfileID {
					return active
				}
				return state.firstSpace(forProfile: preferredProfileID)
			}
			return state.activeSpace ?? state.snapshot.spaces.first
		}()

		guard let profileID = preferredProfileID
			?? resolvedSpace?.profileID
			?? state.snapshot.profiles.first?.id else {
			return nil
		}

		guard state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			littleArcStore.pendingRoutesByProfileID[profileID, default: []].append(
				.littleArc(url: normalizedURL, preferredSpaceID: resolvedSpace?.id)
			)
			openProfileIfNeeded(profileID)
			return nil
		}

		let initialURL = normalizedURL ?? "about:blank"
		var handle: ri_handle = 0
		let status = initialURL.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
		report(status, operation: "create little arc tab")
		guard status == RI_OK, handle != 0 else { return nil }

		let options = littleArcSpaceOptions()
		let targetSpaceID: UUID? = {
			if let preferredSpaceID, options.contains(where: { $0.id == preferredSpaceID }) {
				return preferredSpaceID
			}
			if let resolvedSpace, resolvedSpace.profileID == profileID {
				return resolvedSpace.id
			}
			return options.first(where: { $0.profileID == profileID })?.id ?? options.first?.id
		}()

		let existingCount = littleArcStore.windowsByHandle.count
		let offset = CGPoint(
			x: CGFloat(existingCount) * LittleArcWindowController.cascadeStep.x,
			y: CGFloat(existingCount) * LittleArcWindowController.cascadeStep.y
		)
		let focusURLInputOnOpen = (normalizedURL == nil || normalizedURL?.lowercased() == "about:blank")

		let controller = LittleArcWindowController(
			tabHandle: EngineTabHandle(rawValue: handle),
			profileID: profileID,
			urlString: normalizedURL ?? "",
			title: "",
			availableSpaces: options,
			targetSpaceID: targetSpaceID,
			focusURLInputOnOpen: focusURLInputOnOpen,
			cascadeOffset: offset,
			showWindow: showWindow
		)
		controller.delegate = self

		let hostPtr = Unmanaged.passUnretained(controller.pageHostView).toOpaque()
		let attachStatus = api.pointee.tab_attach?(handle, hostPtr) ?? RI_FAILED
		report(attachStatus, operation: "attach little arc tab")
		guard attachStatus == RI_OK else {
			controller.dismissProgrammatically()
			closeUncommittedHandle(handle, operation: "close unattached little arc tab")
			return nil
		}

		if let normalizedURL, normalizedURL.lowercased() != "about:blank" {
			controller.updateProvisionalURL(normalizedURL)
			controller.updateNavigationState(canGoBack: false, canGoForward: false, isLoading: true)
			controller.updateLoadProgress(0.08)
		}

		_ = api.pointee.tab_set_visible?(handle, 1)
		controller.pageHostView.fitContent()

		littleArcStore.windowsByHandle[handle] = controller
		littleArcStore.lastActiveAtByHandle[handle] = now()
		controller.present()
		if !focusURLInputOnOpen {
			_ = api.pointee.tab_focus?(handle)
		}
		return controller
	}

	// MARK: - Live WebContents Promotion Without Reload

	@discardableResult
	func promoteLittleArcWindow(
		_ controller: LittleArcWindowController,
		toSpaceID requestedSpaceID: UUID? = nil
	) -> SidebarItemRecord? {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return nil }

		let targetSpace: SpaceRecord? = {
			if let requestedSpaceID, let exact = state.space(for: requestedSpaceID) {
				return exact
			}
			if let modelSpaceID = controller.model.targetSpaceID,
			   let match = state.space(for: modelSpaceID) {
				return match
			}
			if let active = state.activeSpace, active.profileID == controller.profileID {
				return active
			}
			return state.firstSpace(forProfile: controller.profileID)
				?? state.activeSpace
				?? state.snapshot.spaces.first
		}()
		guard let targetSpace else { return nil }

		// If the user explicitly chose a Space in a different Profile, open the URL in that
		// Space's Profile (Chromium WebContents are bound to a single BrowserContext) and
		// destroy the ephemeral Little Arc tab cleanly.
		if targetSpace.profileID != controller.profileID {
			let urlToOpen = controller.currentURL.trimmingCharacters(in: .whitespacesAndNewlines)
			closeLittleArcWindow(tabHandle: handle, closeInSDK: true)
			let resolvedURL = urlToOpen.isEmpty ? "about:blank" : urlToOpen
			return openURLInTargetSpace(resolvedURL, targetSpace: targetSpace)
		}

		let rawURL = controller.provisionalURL ?? controller.currentURL
		let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedURL: String? = trimmedURL.isEmpty ? nil : trimmedURL
		let title = controller.effectiveTitle
		let createdAt = now()

		let siblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: .today,
			spaceID: targetSpace.id,
			parentFolderID: nil
		)
		let newItem = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: nil,
			section: .today,
			kind: .tab,
			title: title,
			anchorURL: nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		let previousSpaceID = state.activeSpace?.id
		let committed = performUndoableMutation(
			actionTitle: "Open in \(targetSpace.name)",
			operation: "promote little arc to today tab"
		) {
			try store.withTransaction {
				try store.insertItem(newItem)
				try store.moveItem(
					itemID: newItem.id,
					toSection: .today,
					spaceID: targetSpace.id,
					parentFolderID: nil,
					index: 0
				)
				try store.setActiveSpace(id: targetSpace.id)
				try store.activateItemTransaction(
					spaceID: targetSpace.id,
					itemID: newItem.id,
					previousItemID: state.activeItem?.id,
					at: createdAt
				)
			}
		}
		guard committed else { return nil }

		// Detach the live WebContents from Little Arc WITHOUT closing or reloading it.
		if activeContextMenu?.tab == handle {
			cancelContextMenu()
		}
		_ = api.pointee.tab_set_visible?(handle, 0)
		_ = api.pointee.tab_detach?(handle)

		let transferredPermissions = controller.takeAllPendingPermissions()
		let transferredRecovery = controller.recoveryState
		let transferredFavicon = controller.model.favicon
		let transferredThemeColor = controller.pageThemeColor ?? sdkBridge.themeColor(forTab: handle)

		var runtime = LiveTabRuntimeState(
			itemID: newItem.id,
			profileID: targetSpace.profileID,
			handle: handle
		)
		runtime.canGoBack = controller.model.canGoBack
		runtime.canGoForward = controller.model.canGoForward
		runtime.isLoading = controller.model.isLoading
		runtime.loadProgress = controller.model.loadProgress
		runtime.provisionalURL = controller.provisionalURL
		runtime.committedURL = normalizedURL
		runtime.liveFavicon = transferredFavicon
		runtime.pageThemeColor = transferredThemeColor
		runtime.zoomFactor = controller.zoomFactor
		runtime.pendingPermissions = transferredPermissions

		littleArcStore.windowsByHandle.removeValue(forKey: handle)
		littleArcStore.lastActiveAtByHandle.removeValue(forKey: handle)
		controller.dismissProgrammatically()

		state.tabRuntime.registerLiveTab(runtime)
		switch transferredRecovery {
		case .crashed(let reasonCode):
			recoveryMonitor.markCrashed(itemID: newItem.id, reasonCode: reasonCode)
		case .unresponsive:
			recoveryMonitor.markUnresponsive(itemID: newItem.id)
		case .healthy:
			break
		}

		state.setActiveSpaceIDInMemory(targetSpace.id)
		state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = newItem.id }
		tabMRUHistory.recordActivation(newItem.id, in: targetSpace.id)
		if previousSpaceID != targetSpace.id {
			syncWindowHostActiveState()
		}
		reconcileStage()
		if showWindow && NSApp.activationPolicy() != .prohibited {
			window.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
		}
		refresh()
		return state.item(for: newItem.id)
	}

	// MARK: - Ephemeral Teardown (Zero DB / Undo Pollution)

	func closeLittleArcWindow(tabHandle: ri_handle, closeInSDK: Bool) {
		littleArcStore.lastActiveAtByHandle.removeValue(forKey: tabHandle)
		guard let controller = littleArcStore.windowsByHandle.removeValue(forKey: tabHandle) else {
			return
		}
		let pending = controller.takeAllPendingPermissions()
		for prompt in pending {
			let status = api.pointee.tab_respond_permission?(prompt.requestID, RI_PERMISSION_DISMISS) ?? RI_UNSUPPORTED
			if status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE && status != RI_CANCELLED {
				report(status, operation: "dismiss little arc permission prompt")
			}
		}
		controller.dismissProgrammatically()

		if activeContextMenu?.tab == tabHandle {
			cancelContextMenu()
		}
		scriptTracker.cancelRequests(forTabHandle: tabHandle)
		sdkBridge.cancelPendingCaptures(forTab: tabHandle)
		cancelWebPlatformState(forTabHandle: tabHandle)

		if closeInSDK {
			state.tabRuntime.markIntentionalClose(tabHandle)
			_ = api.pointee.tab_set_visible?(tabHandle, 0)
			_ = api.pointee.tab_detach?(tabHandle)
			let status = api.pointee.tab_close?(tabHandle) ?? RI_FAILED
			if status != RI_OK {
				_ = state.tabRuntime.consumeIntentionalClose(tabHandle)
			}
		}
	}

	func closeAllLittleArcWindows() {
		let handles = Array(littleArcStore.windowsByHandle.keys)
		for handle in handles {
			closeLittleArcWindow(tabHandle: handle, closeInSDK: true)
		}
		littleArcStore.pendingRoutesByProfileID.removeAll()
	}

	// MARK: - Engine Events for Little Arc Tabs

	func handleLittleArcEvent(_ event: EngineEvent) -> Bool {
		guard event.tab != 0, let controller = littleArcStore.windowsByHandle[event.tab] else {
			return false
		}
		switch event.type {
		case RI_LOAD_PROGRESS_CHANGED:
			controller.updateLoadProgress(event.progress)
		case RI_NAV_STATE_CHANGED:
			controller.updateNavigationState(
				canGoBack: (event.code & Int32(RI_NAV_CAN_GO_BACK)) != 0,
				canGoForward: (event.code & Int32(RI_NAV_CAN_GO_FORWARD)) != 0,
				isLoading: (event.code & Int32(RI_NAV_IS_LOADING)) != 0
			)
		case RI_NAVIGATION_STARTED:
			controller.updateNavigationState(
				canGoBack: controller.model.canGoBack,
				canGoForward: controller.model.canGoForward,
				isLoading: true
			)
			controller.updateLoadProgress(0.08)
			if let startedURL = event.url, !startedURL.isEmpty {
				controller.updateProvisionalURL(startedURL)
			}
			if !sdkBridge.hasNavigationLifecycleAPI {
				scriptTracker.cancelRequests(forTabHandle: event.tab)
			}
		case RI_NAVIGATION_COMMITTED:
			let isSameDocument = event.navigation?.isSameDocument ?? false
			if !isSameDocument {
				let pending = controller.takeAllPendingPermissions()
				for prompt in pending {
					_ = api.pointee.tab_respond_permission?(prompt.requestID, RI_PERMISSION_DISMISS)
				}
				cancelQueuedPromptsForNavigation(tabHandle: event.tab)
				scriptTracker.cancelRequests(forTabHandle: event.tab)
			}
			if let committedURL = event.url, !committedURL.isEmpty {
				controller.updateCommittedURL(committedURL)
			}
		case RI_NAVIGATION_ABORTED:
			let abortedURL = event.url ?? ""
			if abortedURL.isEmpty || controller.provisionalURL == abortedURL {
				controller.updateProvisionalURL(nil)
				controller.updateNavigationState(
					canGoBack: controller.model.canGoBack,
					canGoForward: controller.model.canGoForward,
					isLoading: false
				)
			}
		case RI_NAVIGATION_FINISHED:
			controller.updateNavigationState(
				canGoBack: controller.model.canGoBack,
				canGoForward: controller.model.canGoForward,
				isLoading: false
			)
			if !sdkBridge.hasNavigationLifecycleAPI,
			   event.code != -3,
			   let finishedURL = event.url,
			   !finishedURL.isEmpty {
				controller.updateCommittedURL(finishedURL)
			}
			if sdkBridge.hasThemeColorAPI {
				let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
				if status == RI_OK {
					controller.updatePageThemeColor(queried?.nsColor)
				}
			}
		case RI_TITLE_CHANGED:
			if let title = event.text {
				controller.updateTitle(title)
			}
		case RI_FAVICON_CHANGED:
			guard event.hasFaviconFields else { return true }
			let pageURL = event.trimmedFaviconPageURL ?? controller.currentURL
			let iconURL = event.url
			let favStore = state.profileRuntime.faviconStore(forProfileID: controller.profileID)
			if let data = event.faviconPNG, !data.isEmpty {
				let image = favStore?.ingest(data, pageURL: pageURL, iconURL: iconURL) ?? NSImage(data: data)
				controller.updateFavicon(image)
			} else {
				controller.updateFavicon(nil)
			}
		case RI_THEME_COLOR_CHANGED:
			controller.updatePageThemeColor(event.themeColor?.nsColor)
		case RI_ZOOM_CHANGED:
			controller.updateZoomFactor(event.progress)
		case RI_PERMISSION_REQUESTED:
			let origin = event.url ?? event.text ?? controller.currentURL
			let prompt = PendingPermissionPrompt(
				requestID: event.requestID,
				tabHandle: event.tab,
				permissionType: event.code,
				origin: origin
			)
			controller.enqueuePermission(prompt)
		case RI_RENDERER_UNRESPONSIVE:
			controller.updateRecoveryState(.unresponsive)
		case RI_RENDERER_RESPONSIVE:
			controller.updateRecoveryState(.healthy)
		case RI_RENDERER_TERMINATED:
			let wasIntentional = state.tabRuntime.consumeIntentionalClose(event.tab)
			if !wasIntentional {
				cancelWebPlatformState(forTabHandle: event.tab)
				scriptTracker.cancelRequests(forTabHandle: event.tab)
				sdkBridge.cancelPendingCaptures(forTab: event.tab)
				if event.code != Int32(RI_RENDERER_EXIT_NORMAL.rawValue) {
					controller.updateRecoveryState(.crashed(reasonCode: event.code))
					controller.updateNavigationState(
						canGoBack: controller.model.canGoBack,
						canGoForward: controller.model.canGoForward,
						isLoading: false
					)
				} else {
					closeLittleArcWindow(tabHandle: event.tab, closeInSDK: false)
				}
			}
		case RI_CLOSE_REQUESTED:
			closeLittleArcWindow(tabHandle: event.tab, closeInSDK: true)
		default:
			break
		}
		return true
	}

	func handleLittleArcPermissionCancelled(_ event: EngineEvent) -> Bool {
		guard event.tab != 0, let controller = littleArcStore.windowsByHandle[event.tab] else {
			return false
		}
		_ = controller.removePermission(requestID: event.requestID)
		return true
	}

	// MARK: - External URL Routing via Air Traffic Control

	func routeExternalURL(_ urlString: String) {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }

		if let crxPath = Self.localCrxFilePath(from: trimmed) {
			if let profileID = state.activeSpace?.profileID ?? state.snapshot.spaces.first?.profileID {
				if state.isProfileReady(profileID) {
					_ = installCrxExtension(at: crxPath)
				} else {
					state.profileRuntime.mutateSession(profileID) { $0.pendingOpenURLs.append(trimmed) }
					openProfileIfNeeded(profileID)
				}
			}
			return
		}

		guard let resolution = AirTrafficControlRouter.resolve(
			urlString: trimmed,
			rules: preferences.airTrafficControlRules,
			defaultDestination: preferences.externalLinkDefaultDestination,
			spaces: state.snapshot.spaces,
			activeSpaceID: state.activeSpace?.id
		) else {
			return
		}

		switch resolution {
		case .littleArc(let preferredProfileID, _):
			let preferredSpaceID = preferredProfileID.flatMap { profileID in
				(state.activeSpace?.profileID == profileID ? state.activeSpace?.id : nil)
					?? state.firstSpace(forProfile: profileID)?.id
			} ?? state.activeSpace?.id
			_ = openLittleArc(
				urlString: trimmed,
				preferredProfileID: preferredProfileID,
				preferredSpaceID: preferredSpaceID
			)

		case .space(let targetSpace, _):
			if showWindow && NSApp.activationPolicy() != .prohibited {
				window.makeKeyAndOrderFront(nil)
				NSApp.activate(ignoringOtherApps: true)
			}
			_ = openURLInTargetSpace(trimmed, targetSpace: targetSpace)
		}
	}

	@discardableResult
	func openURLInTargetSpace(_ urlString: String, targetSpace: SpaceRecord) -> SidebarItemRecord? {
		let profileID = targetSpace.profileID
		guard state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			littleArcStore.pendingRoutesByProfileID[profileID, default: []].append(
				.space(url: urlString, spaceID: targetSpace.id)
			)
			openProfileIfNeeded(profileID)
			return nil
		}

		var handle: ri_handle = 0
		let status = urlString.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
		report(status, operation: "open routed external URL")
		guard status == RI_OK, handle != 0 else { return nil }

		return insertRoutedTodayTab(
			handle: handle,
			targetSpace: targetSpace,
			url: urlString,
			title: urlString
		)
	}

	@discardableResult
	func drainPendingExternalRoutes(forProfileID profileID: UUID, profileHandle: ri_handle) -> Bool {
		guard let queued = littleArcStore.pendingRoutesByProfileID.removeValue(forKey: profileID),
		      !queued.isEmpty else {
			return false
		}
		var openedSpaceTab = false
		for route in queued {
			switch route {
			case .littleArc(let url, let preferredSpaceID):
				_ = openLittleArc(
					urlString: url,
					preferredProfileID: profileID,
					preferredSpaceID: preferredSpaceID
				)
			case .space(let url, let spaceID):
				guard let targetSpace = state.space(for: spaceID) ?? state.firstSpace(forProfile: profileID) else {
					continue
				}
				var handle: ri_handle = 0
				let status = url.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
				report(status, operation: "open queued routed external URL")
				if status == RI_OK, handle != 0 {
					if insertRoutedTodayTab(handle: handle, targetSpace: targetSpace, url: url, title: url) != nil {
						openedSpaceTab = true
					}
				}
			}
		}
		return openedSpaceTab
	}

	@discardableResult
	private func insertRoutedTodayTab(
		handle: ri_handle,
		targetSpace: SpaceRecord,
		url: String,
		title: String
	) -> SidebarItemRecord? {
		let normalizedURL: String? = url.isEmpty ? nil : url
		let siblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: .today,
			spaceID: targetSpace.id,
			parentFolderID: nil
		)
		let createdAt = now()
		let item = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: nil,
			section: .today,
			kind: .tab,
			title: title,
			anchorURL: nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		do {
			try store.withTransaction {
				try store.insertItem(item)
				try store.moveItem(
					itemID: item.id,
					toSection: .today,
					spaceID: targetSpace.id,
					parentFolderID: nil,
					index: 0
				)
			}
			try reloadSnapshot()
		} catch {
			closeUncommittedHandle(handle, operation: "close uncommitted routed tab on store failure")
			reportStoreError(error, operation: "insert routed today tab")
			return nil
		}

		var runtime = LiveTabRuntimeState(itemID: item.id, profileID: targetSpace.profileID, handle: handle)
		runtime.provisionalURL = normalizedURL
		runtime.committedURL = normalizedURL
		state.tabRuntime.registerLiveTab(runtime)
		syncWindowHostTabs(forProfile: targetSpace.profileID)

		activateItem(item.id)
		return state.item(for: item.id)
	}

	// MARK: - LittleArcWindowDelegate

	func littleArcWindowDidRequestClose(_ controller: LittleArcWindowController) {
		closeLittleArcWindow(tabHandle: controller.tabHandle.rawValue, closeInSDK: true)
	}

	func littleArcWindowDidRequestPromote(_ controller: LittleArcWindowController, toSpaceID spaceID: UUID?) {
		_ = promoteLittleArcWindow(controller, toSpaceID: spaceID)
	}

	func littleArcWindowDidRequestPromote(
		_ controller: LittleArcWindowController,
		toSpaceID spaceID: UUID?,
		destination: LittleArcPromoteDestination
	) {
		guard let promoted = promoteLittleArcWindow(controller, toSpaceID: spaceID) else { return }
		if destination == .pinned {
			pinItem(promoted.id)
		}
	}

	@discardableResult
	func runLittleArcAutoArchiveSweep(now overrideNow: Date? = nil) -> [ArchiveRecord] {
		guard let threshold = preferences.littleArcAutoArchiveSchedule.timeInterval else {
			return []
		}
		let currentTime = overrideNow ?? now()
		let staleHandles = littleArcStore.windowsByHandle.compactMap { handle, controller -> ri_handle? in
			if showWindow && controller.window?.isKeyWindow == true {
				littleArcStore.lastActiveAtByHandle[handle] = currentTime
				return nil
			}
			let lastActive = littleArcStore.lastActiveAtByHandle[handle] ?? currentTime
			return currentTime.timeIntervalSince(lastActive) > threshold ? handle : nil
		}
		guard !staleHandles.isEmpty else { return [] }

		var archived: [ArchiveRecord] = []
		for handle in staleHandles {
			guard let controller = littleArcStore.windowsByHandle[handle] else { continue }
			let rawURL = (controller.provisionalURL ?? controller.currentURL).trimmingCharacters(in: .whitespacesAndNewlines)
			let targetSpaceID = controller.model.targetSpaceID
				?? state.firstSpace(forProfile: controller.profileID)?.id
				?? state.activeSpace?.id
			if !rawURL.isEmpty,
			   rawURL.lowercased() != "about:blank",
			   let targetSpaceID {
				let title = controller.currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
				let record = ArchiveRecord(
					profileID: controller.profileID,
					spaceID: targetSpaceID,
					url: rawURL,
					title: title.isEmpty ? rawURL : title,
					reason: .autoArchived,
					originalSection: .today,
					archivedAt: currentTime
				)
				do {
					try store.insertArchiveRow(record)
					archived.append(record)
				} catch {
					reportStoreError(error, operation: "auto-archive little arc window")
				}
			}
			closeLittleArcWindow(tabHandle: handle, closeInSDK: true)
		}
		if !archived.isEmpty {
			try? reloadSnapshot(refreshing: [.archives])
			refresh()
		}
		return archived
	}

	func littleArcWindowDidRequestNavigate(_ controller: LittleArcWindowController, input: String) {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return }
		littleArcStore.lastActiveAtByHandle[handle] = now()
		let resolved = Self.resolveLittleArcInput(input, preferences: preferences, profileID: controller.profileID)
		guard !resolved.isEmpty else { return }
		controller.updateProvisionalURL(resolved)
		controller.updateNavigationState(
			canGoBack: controller.model.canGoBack,
			canGoForward: controller.model.canGoForward,
			isLoading: true
		)
		controller.updateLoadProgress(0.08)
		let status = resolved.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED }
		report(status, operation: "navigate little arc tab")
		_ = api.pointee.tab_focus?(handle)
	}

	func littleArcWindowDidRequestBack(_ controller: LittleArcWindowController) {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return }
		_ = api.pointee.tab_back?(handle)
	}

	func littleArcWindowDidRequestForward(_ controller: LittleArcWindowController) {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return }
		_ = api.pointee.tab_forward?(handle)
	}

	func littleArcWindowDidRequestReload(_ controller: LittleArcWindowController, ignoreCache: Bool) {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return }
		let status = api.pointee.tab_reload?(handle, ignoreCache ? 1 : 0) ?? RI_FAILED
		if status == RI_OK {
			controller.updateRecoveryState(.healthy)
			controller.updateNavigationState(
				canGoBack: controller.model.canGoBack,
				canGoForward: controller.model.canGoForward,
				isLoading: true
			)
			controller.updateLoadProgress(0.08)
		}
	}

	func littleArcWindowDidRequestStop(_ controller: LittleArcWindowController) {
		let handle = controller.tabHandle.rawValue
		guard littleArcStore.windowsByHandle[handle] === controller else { return }
		_ = api.pointee.tab_stop?(handle)
	}

	func littleArcWindowDidRequestCopyURL(_ controller: LittleArcWindowController) {
		let raw = (controller.provisionalURL ?? controller.currentURL).trimmingCharacters(in: .whitespacesAndNewlines)
		guard !raw.isEmpty, raw.lowercased() != "about:blank" else { return }
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(raw) : raw
		clipboard.writeString(output)
		controller.model.flashCopiedFeedback()
	}

	func littleArcWindowDidRequestNewLittleArc(_ controller: LittleArcWindowController) {
		_ = openLittleArc(
			urlString: nil,
			preferredProfileID: controller.profileID,
			preferredSpaceID: controller.model.targetSpaceID
		)
	}

	func littleArcWindow(
		_ controller: LittleArcWindowController,
		didRespondToPermission requestID: UInt64,
		decision: ri_permission_decision
	) {
		_ = controller.removePermission(requestID: requestID)
		let status = api.pointee.tab_respond_permission?(requestID, decision) ?? RI_UNSUPPORTED
		if status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE && status != RI_CANCELLED {
			report(status, operation: "respond to little arc permission")
		}
	}

	static func resolveLittleArcInput(
		_ raw: String,
		preferences: BrowserPreferences,
		profileID: UUID? = nil
	) -> String {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		if trimmed.contains("://") {
			return trimmed
		}
		if !trimmed.contains(where: { $0.isWhitespace }) {
			let lower = trimmed.lowercased()
			if lower == "localhost" || lower.hasPrefix("localhost:") || lower.hasPrefix("localhost/") {
				return "http://\(trimmed)"
			}
			if trimmed.contains("."), !trimmed.hasPrefix("."), !trimmed.hasSuffix(".") {
				return "https://\(trimmed)"
			}
		}
		return preferences.searchURL(for: trimmed, profileID: profileID) ?? "https://www.google.com/search?q=\(trimmed)"
	}
}
