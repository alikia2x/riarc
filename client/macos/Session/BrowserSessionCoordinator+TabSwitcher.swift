import AppKit

private let tabSwitcherThumbnailQueue = DispatchQueue(
	label: "com.riarc.browser.tab-switcher-thumbnail",
	qos: .userInitiated
)

extension BrowserSessionCoordinator {
	func wireTabSwitcher() {
		tabSwitcherController.onStateChanged = { [weak self] in
			guard let self, !self.isRefreshingTabSwitcherItems else { return }
			self.syncTabSwitcherHUD()
		}
		tabSwitcherController.onHUDRevealed = { [weak self] in
			guard let self, !self.isRefreshingTabSwitcherItems else { return }
			self.captureActiveTabThumbnailIfNeeded(forceRefresh: false)
		}
		tabSwitcherController.onKeyboardSelectionChanged = { [weak self] in
			guard let self, !self.isRefreshingTabSwitcherItems else { return }
			self.layout.tabSwitcherHUD.recordKeyboardSelectionChange()
		}
		tabSwitcherController.onCommit = { [weak self] targetID in
			guard let self, !self.isStopped else { return }
			self.removeTabSwitcherFlagsMonitor()
			if self.state.activeItem?.id != targetID {
				self.captureActiveTabThumbnailIfNeeded(forceRefresh: false)
				self.activateItem(targetID)
			} else if let attached = self.state.activeAttachedHandle {
				_ = self.api.pointee.tab_focus?(attached)
			}
		}
		tabSwitcherController.onCancel = { [weak self] in
			guard let self, !self.isRefreshingTabSwitcherItems else { return }
			self.removeTabSwitcherFlagsMonitor()
			if !self.isStopped, let attached = self.state.activeAttachedHandle {
				_ = self.api.pointee.tab_focus?(attached)
			}
		}

		layout.tabSwitcherHUD.onHoverTile = { [weak self] index in
			self?.tabSwitcherController.hoverTile(at: index)
		}
		layout.tabSwitcherHUD.onSelectTile = { [weak self] index in
			self?.commitTabSwitcherSelection(at: index)
		}
		layout.tabSwitcherHUD.onOutsideClick = { [weak self] in
			self?.cancelTabSwitcher()
		}
	}

	func handleTabSwitcherEvent(_ event: NSEvent) -> Bool {
		if event.type == .flagsChanged {
			guard tabSwitcherController.isActive else { return false }
			if !event.modifierFlags.contains(.control) {
				commitTabSwitcherSelection()
			}
			// Always allow flagsChanged to continue so Chromium never retains a stale modifier state.
			return false
		}

		guard event.type == .keyDown else { return false }
		let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])

		if tabSwitcherController.isActive {
			if flags.contains(.command) {
				cancelTabSwitcher()
				return false
			}
			switch event.keyCode {
			case 53: // Escape
				cancelTabSwitcher()
				return true
			case 36, 76: // Return / Enter
				commitTabSwitcherSelection()
				return true
			default:
				break
			}
			guard flags.contains(.control) else {
				// Control is no longer held (missed flagsChanged): commit immediately and pass key through.
				commitTabSwitcherSelection()
				return false
			}
			switch event.keyCode {
			case 13: // Ctrl+W: close highlighted tab live inside Tab Switcher
				if tabSwitcherController.items.indices.contains(tabSwitcherController.selectedIndex) {
					let previousIndex = tabSwitcherController.selectedIndex
					let targetID = tabSwitcherController.items[previousIndex].id
					isClosingTabInsideTabSwitcher = true
					closeItem(targetID)
					isClosingTabInsideTabSwitcher = false
					if tabSwitcherController.isActive {
						if webPlatformModalController.pendingBeforeUnloadCloseItemIDs.values.contains(targetID)
							|| ArcModalPresenter.isPresented(in: window) {
							cancelTabSwitcher()
						} else {
							let updated = buildTabSwitcherItems()
							if updated.count < 2 {
								cancelTabSwitcher()
							} else {
								refreshTabSwitcherItemsInPlace(updated, preferredIndex: previousIndex)
							}
						}
					}
				}
				return true
			case 48: // Tab
				_ = tabSwitcherController.handleTabPress(backward: flags.contains(.shift), makeItems: { [] })
				return true
			case 50: // Grave / Tilde (` / ~) backward stepping matching macOS Cmd+Tab
				_ = tabSwitcherController.stepSelection(delta: -1)
				return true
			case 124, 125: // Right / Down arrow
				_ = tabSwitcherController.stepSelection(delta: 1)
				return true
			case 123, 126: // Left / Up arrow
				_ = tabSwitcherController.stepSelection(delta: -1)
				return true
			default:
				if event.charactersIgnoringModifiers == "`" || event.charactersIgnoringModifiers == "~" {
					_ = tabSwitcherController.stepSelection(delta: -1)
				}
				return true
			}
		}

		guard event.keyCode == 48,
		      (flags == .control || flags == [.control, .shift]),
		      !ArcModalPresenter.isPresented(in: window) else {
			return false
		}

		let resolved = preferences.resolvedCommand(for: event)
		guard resolved == .tabSwitcherForward || resolved == .tabSwitcherBackward else {
			return false
		}

		let backward = (resolved == .tabSwitcherBackward)
		return beginTabSwitcher(backward: backward)
	}

	@discardableResult
	func beginTabSwitcher(backward: Bool) -> Bool {
		let candidates = buildTabSwitcherItems()
		guard candidates.count > 1 else { return false }

		cancelContextMenu()
		layout.sidebar.model.dismissAllPopovers()
		if !layout.commandBar.isHidden {
			layout.commandBar.dismiss()
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.dismiss()
		}
		if layout.sidebar.model.hoveredFolderPreview != nil {
			layout.folderPreviewOverlay.hide(restoreFocus: false)
			layout.sidebar.model.dismissFolderPreview()
		}

		let started = tabSwitcherController.handleTabPress(backward: backward, makeItems: { candidates })
		if started {
			installTabSwitcherFlagsMonitorIfNeeded()
		}
		return started
	}

	func commitTabSwitcherSelection(at overrideIndex: Int? = nil) {
		_ = tabSwitcherController.commitSelection(at: overrideIndex)
	}

	func cancelTabSwitcher() {
		tabSwitcherController.cancel()
	}

	private func refreshTabSwitcherItemsInPlace(_ updated: [TabSwitcherItem], preferredIndex: Int) {
		guard updated.count >= 2 else {
			cancelTabSwitcher()
			return
		}
		let targetIndex = max(0, min(preferredIndex, updated.count - 1))
		isRefreshingTabSwitcherItems = true
		tabSwitcherController.cancel()
		let restarted = tabSwitcherController.handleTabPress(backward: false, makeItems: { updated })
		if restarted {
			let delta = targetIndex - tabSwitcherController.selectedIndex
			_ = tabSwitcherController.stepSelection(delta: delta)
		}
		isRefreshingTabSwitcherItems = false
		if restarted {
			installTabSwitcherFlagsMonitorIfNeeded()
			syncTabSwitcherHUD()
		} else {
			removeTabSwitcherFlagsMonitor()
			syncTabSwitcherHUD()
		}
	}

	func syncTabSwitcherHUD() {
		let theme = previewingTheme ?? state.activeSpace?.theme ?? .default
		layout.tabSwitcherHUD.update(
			items: tabSwitcherController.items,
			selectedIndex: tabSwitcherController.selectedIndex,
			theme: theme,
			visible: tabSwitcherController.isActive && tabSwitcherController.isHUDVisible
		)
	}

	func buildTabSwitcherItems() -> [TabSwitcherItem] {
		guard let activeSpaceID = state.activeSpace?.id else { return [] }
		let availableTabs = displayedItems
		guard availableTabs.count > 1 else { return [] }
		let liveTabIDs = state.tabRuntime.liveItemIDs
		let recentTabs = tabMRUHistory.resolveRecentTabs(
			in: activeSpaceID,
			availableTabs: availableTabs,
			activeItemID: state.activeItem?.id,
			liveTabIDs: liveTabIDs,
			maxCount: TabSwitcherController.maxVisibleItems
		)

		return recentTabs.map { item in
			let splitGroup = state.splitGroup(forItem: item.id).flatMap { group in
				state.splitMembers(for: group.id).count >= 2 ? group : nil
			}
			let splitPanes: [TabSwitcherSplitPane]
			let displayTitle: String
			if let splitGroup {
				let members = state.splitMembers(for: splitGroup.id)
				splitPanes = members.map { member in
					TabSwitcherSplitPane(
						itemID: member.id,
						title: member.displayTitle,
						urlString: member.effectiveURL ?? "",
						favicon: state.resolvedFavicon(for: member),
						thumbnail: tabPreviewCache.image(for: member.id),
						pageThemeColor: state.pageThemeColor(for: member.id)
					)
				}
				displayTitle = members.map(\.displayTitle).joined(separator: " + ")
			} else {
				splitPanes = []
				displayTitle = item.displayTitle
			}

			return TabSwitcherItem(
				id: item.id,
				title: displayTitle,
				urlString: item.effectiveURL ?? "",
				favicon: state.resolvedFavicon(for: item),
				thumbnail: tabPreviewCache.image(for: item.id),
				pageThemeColor: state.pageThemeColor(for: item.id),
				isLive: state.tabRuntime.hasLiveTab(forItemID: item.id),
				isSleeping: item.isSleeping,
				splitGroupID: splitGroup?.id,
				splitOrientation: splitGroup?.orientation,
				splitPanes: splitPanes
			)
		}
	}

	func installTabSwitcherFlagsMonitorIfNeeded() {
		guard showWindow, tabSwitcherFlagsMonitor == nil else { return }
		tabSwitcherFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
			guard let self, self.tabSwitcherController.isActive else { return event }
			if !event.modifierFlags.contains(.control) {
				self.commitTabSwitcherSelection()
			}
			return event
		}
	}

	func removeTabSwitcherFlagsMonitor() {
		if let monitor = tabSwitcherFlagsMonitor {
			NSEvent.removeMonitor(monitor)
			tabSwitcherFlagsMonitor = nil
		}
	}

	// MARK: - NSWindowDelegate Resign / Active / Lifecycle Sync

	func windowDidBecomeKey(_ notification: Notification) {
		syncWindowHostActiveState()
	}

	func windowDidBecomeMain(_ notification: Notification) {
		syncWindowHostActiveState()
	}

	func windowDidResignKey(_ notification: Notification) {
		cancelTabSwitcher()
		syncWindowHostActiveState()
	}

	func windowDidResignMain(_ notification: Notification) {
		syncWindowHostActiveState()
	}

	func windowWillMiniaturize(_ notification: Notification) {
		cancelTabSwitcher()
	}

	func windowDidMove(_ notification: Notification) {
		if !window.inLiveResize {
			scheduleWindowStatePersistence()
		}
	}

	func windowDidResize(_ notification: Notification) {
		if !window.inLiveResize {
			scheduleWindowStatePersistence()
		}
	}

	func windowDidEndLiveResize(_ notification: Notification) {
		persistCurrentWindowState()
	}

	func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
		if !window.isZoomed,
		   !window.styleMask.contains(.fullScreen),
		   !window.isMiniaturized,
		   !isRestoringWindowState,
		   !isStopped {
			lastUnzoomedWindowFrameDescriptor = window.frameDescriptor
		}
		return true
	}

	func windowWillClose(_ notification: Notification) {
		persistCurrentWindowState()
		cancelTabSwitcher()
	}

	// MARK: - Tab Preview Thumbnail Capture

	func recordNavigationInMRU(for item: SidebarItemRecord) {
		if item.section == .favorite {
			if let activeSpace = state.activeSpace,
			   activeSpace.profileID == item.profileID,
			   state.activeItem?.id == item.id {
				tabMRUHistory.recordNavigation(item.id, in: activeSpace.id, isActive: true)
			}
		} else if let spaceID = item.spaceID {
			let isActive = state.activeSpace?.id == spaceID && state.activeItem?.id == item.id
			tabMRUHistory.recordNavigation(item.id, in: spaceID, isActive: isActive)
		}
	}

	func cancelBackgroundThumbnailCapture(forTab handle: ri_handle) {
		pendingThumbnailCaptureTimer?.invalidate()
		pendingThumbnailCaptureTimer = nil
		guard let requestID = state.tabRuntime.runtime(forHandle: handle)?.backgroundThumbnailCaptureRequestID else {
			return
		}
		state.tabRuntime.mutateRuntime(forHandle: handle) {
			$0.backgroundThumbnailCaptureRequestID = nil
		}
		_ = sdkBridge.cancelCapture(forTab: handle, requestID: requestID)
	}

	func scheduleActiveTabThumbnailCapture(delay: TimeInterval = 0.5) {
		pendingThumbnailCaptureTimer?.invalidate()
		pendingThumbnailCaptureTimer = nil
		guard showWindow, window.isVisible, hasPageCaptureAPI else { return }
		pendingThumbnailCaptureTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
			guard let self else { return }
			self.pendingThumbnailCaptureTimer = nil
			guard !self.tabSwitcherController.isActive || self.tabSwitcherController.isHUDVisible else { return }
			self.captureActiveTabThumbnailIfNeeded(forceRefresh: true)
		}
	}

	func captureActiveTabThumbnailIfNeeded(forceRefresh: Bool, requireVisibleWindow: Bool = true) {
		guard (!requireVisibleWindow || (showWindow && window.isVisible)),
		      !isStopped,
		      hasPageCaptureAPI,
		      activeUserCaptureRequestIDs.isEmpty,
		      let activeItem = state.activeItem,
		      let runtime = state.tabRuntime.runtime(forItemID: activeItem.id),
		      !sdkBridge.hasPendingCapture(forTab: runtime.handle),
		      runtime.backgroundThumbnailCaptureRequestID == nil,
		      runtime.isAttached,
		      recoveryMonitor.state(for: activeItem.id) == .healthy else {
			return
		}
		let handle = runtime.handle
		let expectedNavGeneration = runtime.navigationGeneration
		let currentURL = activeItem.effectiveURL ?? ""
		if !forceRefresh,
		   let cached = tabPreviewCache.entry(for: activeItem.id),
		   cached.url == currentURL,
		   now().timeIntervalSince(cached.capturedAt) < 10.0 {
			return
		}

		let itemID = activeItem.id
		let capturedURL = currentURL
		let backingScale = window.backingScaleFactor
		let scaleFactor = Double(backingScale > 0 ? backingScale : 1.0)
		let targetPixelSize: CGSize?
		if sdkBridge.hasCaptureResizeAPI {
			let viewportBounds = layout.stage.activeWebHostView.activePageViewportView.bounds.size
			let resolvedViewport = (viewportBounds.width > 0 && viewportBounds.height > 0)
				? viewportBounds
				: layout.stage.bounds.size
			targetPixelSize = TabPreviewCache.captureTargetPixelSize(forViewportSize: resolvedViewport)
		} else {
			targetPixelSize = nil
		}
		let options = SDKCaptureOptions(
			mode: .viewport,
			deviceScaleFactor: scaleFactor,
			targetPixelSize: targetPixelSize
		)
		var completedSynchronously = false
		let result = sdkBridge.capturePage(tab: handle, options: options) { [weak self] captureResult in
			completedSynchronously = true
			guard let self else { return }
			self.state.tabRuntime.mutateRuntime(forHandle: handle) { rt in
				if rt.backgroundThumbnailCaptureRequestID == captureResult.requestID {
					rt.backgroundThumbnailCaptureRequestID = nil
				}
			}
			guard !self.isStopped, captureResult.isSuccess, !captureResult.pngData.isEmpty else { return }
			guard let currentRuntime = self.state.tabRuntime.runtime(forItemID: itemID),
			      currentRuntime.handle == handle,
			      currentRuntime.navigationGeneration == expectedNavGeneration,
			      let currentItem = self.state.item(for: itemID),
			      (currentItem.effectiveURL ?? "") == capturedURL else {
				return
			}
			let pngData = captureResult.pngData
			let timestamp = self.now()
			tabSwitcherThumbnailQueue.async { [weak self] in
				guard let cgThumb = TabPreviewCache.makeThumbnailCGImage(fromPNGData: pngData) else { return }
				let targetSize = TabPreviewCache.thumbnailPixelSize
				let pointSize = NSSize(
					width: CGFloat(max(1, Int(targetSize.width.rounded()))) * 0.5,
					height: CGFloat(max(1, Int(targetSize.height.rounded()))) * 0.5
				)
				DispatchQueue.main.async { [weak self] in
					guard let self, !self.isStopped else { return }
					guard let liveRuntime = self.state.tabRuntime.runtime(forItemID: itemID),
					      liveRuntime.handle == handle,
					      liveRuntime.navigationGeneration == expectedNavGeneration,
					      let liveItem = self.state.item(for: itemID),
					      (liveItem.effectiveURL ?? "") == capturedURL else {
						return
					}
					let thumb = NSImage(cgImage: cgThumb, size: pointSize)
					self.tabPreviewCache.store(thumb, for: itemID, url: capturedURL, at: timestamp)
					self.tabSwitcherController.updateThumbnail(thumb, for: itemID)
				}
			}
		}
		if result.status == RI_OK, result.requestID != 0, !completedSynchronously {
			state.tabRuntime.mutateRuntime(forHandle: handle) {
				$0.backgroundThumbnailCaptureRequestID = result.requestID
			}
		}
	}
}
