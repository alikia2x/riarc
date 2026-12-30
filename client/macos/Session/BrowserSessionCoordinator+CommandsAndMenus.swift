import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Commands, Import & Modals

	func targetItemID(for targetHandle: ri_handle?) -> UUID? {
		if let targetHandle {
			return state.tabRuntime.itemID(forHandle: targetHandle)
		}
		if let attached = state.activeAttachedHandle {
			return state.tabRuntime.itemID(forHandle: attached)
		}
		return nil
	}

	private func targetLiveHandle(for targetHandle: ri_handle?) -> ri_handle? {
		if let targetHandle {
			return state.tabRuntime.itemID(forHandle: targetHandle) != nil ? targetHandle : nil
		}
		return state.activeAttachedHandle
	}

	func canPerform(_ command: BrowserCommand) -> Bool {
		switch command {
		case .newTab, .newLittleArc, .editLocation:
			return state.activeSpace != nil
		case .newSplit:
			guard state.isActiveProfileReady,
			      state.activeSpace != nil,
			      state.activeItem?.section != .favorite else { return false }
			if let group = state.activeSplitGroup {
				return state.splitMembers(for: group.id).count < SplitGroupRecord.maxPaneCount
			}
			return true
		case .closeSplitPane, .separateFromSplit:
			return state.activeSplitGroup != nil && state.activeItem != nil
		case .expandCurrentSplit:
			guard let group = state.activeSplitGroup, state.activeItem != nil else { return false }
			return state.splitMembers(for: group.id).count >= 2
		case .toggleSidebar, .quit, .importWorkspace, .openImportWizard:
			return true
		case .togglePinnedTabsCollapsed:
			guard let spaceID = state.activeSpace?.id else { return false }
			return state.snapshot.items.contains { $0.spaceID == spaceID && $0.section == .pinned }
		case .closeTab(let target):
			if target == nil {
				return isAnyOmnibarOpen
					|| state.activePeek != nil
					|| targetItemID(for: nil) != nil
					|| window.styleMask.contains(.closable)
			}
			return targetItemID(for: target?.rawValue) != nil
		case .reload(let target), .reloadIgnoringCache(let target):
			if targetLiveHandle(for: target?.rawValue) != nil {
				return true
			}
			guard target == nil, let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) != .healthy
		case .clearCookiesAndRefresh:
			return canClearCookiesAndRefreshActiveTab()
		case .clearCacheAndRefresh:
			return canPerform(.reloadIgnoringCache())
		case .back(let target):
			return targetItemID(for: target?.rawValue).flatMap { state.tabRuntime.runtime(forItemID: $0)?.canGoBack } ?? false
		case .forward(let target):
			return targetItemID(for: target?.rawValue).flatMap { state.tabRuntime.runtime(forItemID: $0)?.canGoForward } ?? false
		case .stop(let target):
			return targetItemID(for: target?.rawValue).flatMap { state.tabRuntime.runtime(forItemID: $0)?.isLoading } ?? false
		case .selectNextTab, .selectPreviousTab:
			return state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false).count > 1
		case .tabSwitcherForward, .tabSwitcherBackward:
			return displayedItems.count > 1
		case .selectTab(let index):
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard (1...9).contains(index), !itemIDs.isEmpty else { return false }
			return index == 9 || index <= itemIDs.count
		case .revealTabInSidebar:
			return state.activeItem != nil
		case .selectSpace(let index):
			return index >= 1 && index <= state.snapshot.spaces.count
		case .selectPreviousSpace, .selectNextSpace:
			return state.snapshot.spaces.count > 1
		case .togglePinActiveTab:
			return state.activeItem != nil
		case .resetPinnedTab:
			guard let item = state.activeItem else { return false }
			return (item.section == .favorite || item.section == .pinned) && !(item.anchorURL ?? "").isEmpty
		case .resetAllTabsInSpace:
			return hasResettableTabsInActiveSpace()
		case .clearTodayTabs:
			return !clearableTodayItems().isEmpty
		case .newFolder:
			return state.activeSpace != nil
		case .expandAllFolders, .collapseAllFolders:
			guard let spaceID = state.activeSpace?.id else { return false }
			return state.snapshot.items.contains { $0.spaceID == spaceID && $0.kind == .folder }
		case .duplicateTab, .renameCurrentItem:
			return state.activeItem != nil
		case .openPeekOrLittleArc:
			return state.activePeek != nil || !littleArcStore.windowsByHandle.isEmpty
		case .newSpace:
			return !state.snapshot.profiles.isEmpty
		case .editActiveSpaceTheme:
			return state.activeSpace != nil
		case .reopenClosedTab:
			guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
				return false
			}
			return state.streams.archives.contains { $0.profileID == profileID }
		case .undoWorkspace:
			if let editable = focusedWebEditableState(), editable.isEditable {
				return api.pointee.tab_execute_edit_command != nil
			}
			return undoStack.canUndo
		case .redoWorkspace:
			if let editable = focusedWebEditableState(), editable.isEditable {
				return api.pointee.tab_execute_edit_command != nil
			}
			return undoStack.canRedo
		case .find, .findNext, .findPrevious:
			guard state.activeAttachedHandle != nil,
			      let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) == .healthy
		case .viewSource:
			return state.activeSpace != nil && state.isActiveProfileReady && viewableSourceURLForActiveTab() != nil
		case .savePage:
			return state.activeAttachedHandle != nil && sdkBridge.hasSavePageAPI
		case .zoomIn, .zoomOut, .resetZoom,
		     .toggleMuteTab, .print, .toggleDevTools,
		     .toggleConsole, .showNetworkInspector, .inspectElement,
		     .toggleDeveloperMode, .capturePortion:
			return state.activeAttachedHandle != nil
		case .capturePortrait:
			return state.activeAttachedHandle != nil && hasPageCaptureAPI
		case .captureFullPage:
			return state.activeAttachedHandle != nil && hasPageCaptureAPI
		case .sleepTab:
			guard let active = state.activeItem,
			      active.kind == .tab,
			      !active.isSleeping else {
				return false
			}
			return state.tabRuntime.hasLiveTab(forItemID: active.id)
		case .copyCleanURL, .copyURLAsMarkdown, .copyURLAsQuote:
			return !SidebarHeaderView.isBlankOrEmptyURL(state.activeItem?.effectiveURL ?? "")
		case .showHistory, .showDownloads:
			return state.isActiveProfileReady
		case .openLibrary:
			return state.isActiveProfileReady || layout.sidebar.model.isLibraryPresented
		case .openSettings, .openAirTrafficControl, .openShortcutsSettings, .manageExtensions, .revealDataDirectory:
			return true
		case .toggleSplitOrientation:
			guard let group = state.activeSplitGroup else { return false }
			return state.splitMembers(for: group.id).count >= 2
		}
	}

	@discardableResult
	func importWorkspace(from url: URL, source: ImportSource) throws -> ImportSummary {
		let existingKeys = Set(state.snapshot.profiles.map(\.engineKey))
		let baseSortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		var baseFavoriteSortOrderByProfileID: [UUID: Int] = [:]
		for profile in state.snapshot.profiles {
			let existingMax = state.containerSiblings(
				profileID: profile.id,
				section: .favorite,
				spaceID: nil,
				parentFolderID: nil
			).map(\.sortOrder).max() ?? -1
			baseFavoriteSortOrderByProfileID[profile.id] = existingMax + 1
		}
		let plan = try WorkspaceImporter.buildPlan(
			from: url,
			source: source,
			existingProfileKeys: existingKeys,
			existingProfiles: state.snapshot.profiles,
			baseSortOrder: baseSortOrder,
			baseFavoriteSortOrderByProfileID: baseFavoriteSortOrderByProfileID
		)

		let previousActiveSpaceID = state.activeSpace?.id
		try store.applyImport(
			profiles: plan.profiles,
			spaces: plan.spaces,
			items: plan.items,
			splitGroups: plan.splitGroups,
			setActiveSpaceID: plan.activeSpaceID
		)
		try reloadSnapshot(refreshing: .all)

		if let importedActiveSpaceID = plan.activeSpaceID,
		   let targetSpace = state.space(for: importedActiveSpaceID) {
			if previousActiveSpaceID != importedActiveSpaceID {
				if state.activePeek != nil {
					dismissPeek(restoreFocus: false)
				}
				cancelContextMenu()
				if isAnyOmnibarOpen {
					commandBarDismiss()
				}
				detachAllStageHandles()
			}
			activateSpaceContext(targetSpace)
		}

		refresh()
		return plan.summary
	}

	func importWorkspace(from source: ImportSource) {
		lastRequestedImportSource = source
		presentImportWizard(preselectedBrowser: ImportBrowserKind.fromLegacySource(source))
	}

	func presentImportWizard(
		preselectedBrowser: ImportBrowserKind? = nil,
		dependencies: ImportWizardDependencies? = nil
	) {
		lastRequestedImportBrowser = preselectedBrowser
		bringMainWindowToFrontForModal()
		prepareForOverlayFocus()

		if let existing = ArcModalPresenter.activeOverlay(in: window), existing.modalID == .importWizard {
			window.makeFirstResponder(existing)
			return
		}

		activeImportWizardViewModel?.cancelAndCleanup()
		let engine = ImportEngine()
		let resolvedDeps = dependencies ?? ImportWizardDependencies.live(engine: engine, host: self)
		let viewModel = ImportWizardViewModel(
			dependencies: resolvedDeps,
			preselectedBrowserKind: preselectedBrowser
		)
		activeImportWizardViewModel = viewModel

		ImportWizardModalPresenter.present(
			in: window,
			viewModel: viewModel,
			onDismiss: { [weak self, weak viewModel] in
				guard let self else { return }
				if self.activeImportWizardViewModel === viewModel {
					self.activeImportWizardViewModel = nil
				}
			}
		)
		viewModel.start()
	}

	func bringMainWindowToFrontForModal() {
		onBringMainWindowToFront?()
		guard showWindow else { return }
		if window.isMiniaturized {
			window.deminiaturize(nil)
		}
		window.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
	}

	func prepareForOverlayFocus() {
		cancelContextMenu()
		dismissExtensionPopupIfPresented()
		layout.sidebar.model.dismissAllPopovers()
		if showWindow {
			if window.isMiniaturized {
				window.deminiaturize(nil)
			}
			if !window.isVisible || !window.isKeyWindow {
				window.makeKeyAndOrderFront(nil)
			}
		}
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_resign_focus?(attached)
		}
		if let peek = state.activePeek {
			_ = api.pointee.tab_resign_focus?(peek.handle)
		}
	}

	func perform(_ command: BrowserCommand) {
		guard canPerform(command) else { return }
		switch command {
		case .toggleSidebar:
			layout.sidebar.model.dismissFolderPreview()
			var p = layout.presentation
			p.togglePinned()
			if !p.visible && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			}
			layout.apply(p)
			preferences.setSidebarPinned(p.pinned)
		case .togglePinnedTabsCollapsed:
			if let spaceID = state.activeSpace?.id {
				togglePinnedSectionCollapsed(spaceID)
			}
		case .newTab:
			if !layout.commandBar.isHidden && layout.commandBar.model.newTab {
				layout.commandBar.dismiss()
				return
			}
			guard let activeSpace = state.activeSpace else { return }
			prepareForOverlayFocus()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			if !state.isActiveProfileReady {
				openProfileIfNeeded(activeSpace.profileID)
			}
			activeOmnibarSurface = .commandBar
			layout.commandBarTargetPaneItemID = nil
			layout.stage.setEditingURLPane(nil)
			layout.commandBar.show(
				newTab: true,
				value: "",
				theme: activeSpace.theme,
				targetHorizontalBounds: nil
			)
			refresh()
		case .newLittleArc:
			_ = openLittleArc(
				urlString: nil,
				preferredProfileID: state.activeSpace?.profileID,
				preferredSpaceID: state.activeSpace?.id
			)
		case .newSplit:
			if createNewSplitPane() != nil {
				perform(.editLocation)
			}
		case .closeSplitPane:
			closeActiveSplitPane()
		case .separateFromSplit:
			if let activeID = state.activeItem?.id {
				removeItemFromSplit(activeID)
			}
		case .expandCurrentSplit:
			expandOrRestoreCurrentSplit()
		case .editLocation:
			guard let activeSpace = state.activeSpace else { return }
			prepareForOverlayFocus()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			if !state.isActiveProfileReady {
				openProfileIfNeeded(activeSpace.profileID)
			}
			activeOmnibarSurface = .commandBar
			let rawURL = state.activeItem?.effectiveURL ?? ""
			let url = SidebarHeaderView.isBlankOrEmptyURL(rawURL) ? "" : rawURL
			let favicon = url.isEmpty ? nil : state.activeItem.flatMap { state.resolvedFavicon(for: $0) }
			let editTargetPaneID: UUID? = layout.stage.isSplitMode ? state.activeItem?.id : nil
			layout.commandBarTargetPaneItemID = (layout.stage.isSplitMode && layout.stage.splitOrientation == .horizontal)
				? editTargetPaneID
				: nil
			layout.stage.setEditingURLPane(editTargetPaneID)
			let editTargetBounds = layout.commandBarTargetPaneItemID.flatMap { layout.stage.paneFrame(for: $0, in: layout) }
			layout.commandBar.show(
				newTab: false,
				value: url,
				favicon: favicon,
				theme: activeSpace.theme,
				targetHorizontalBounds: editTargetBounds
			)
			refresh()
		case .closeTab(let target):
			if target == nil && !layout.commandBar.isHidden {
				layout.commandBar.dismiss()
			} else if target == nil && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			} else if target == nil && state.activePeek != nil {
				dismissPeek(restoreFocus: true)
			} else if let itemID = targetItemID(for: target?.rawValue) {
				closeItem(itemID)
			} else if target == nil, window.styleMask.contains(.closable) {
				window.performClose(nil)
			}
		case .reload(let target):
			if let itemID = targetItemID(for: target?.rawValue) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: false)
			}
		case .reloadIgnoringCache(let target):
			if let itemID = targetItemID(for: target?.rawValue) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: true)
			}
		case .clearCookiesAndRefresh:
			clearCookiesAndRefreshActiveTab()
		case .clearCacheAndRefresh:
			emptyCacheAndHardReloadActiveTab()
		case .back(let target):
			if let handle = targetLiveHandle(for: target?.rawValue) {
				_ = api.pointee.tab_back?(handle)
			}
		case .forward(let target):
			if let handle = targetLiveHandle(for: target?.rawValue) {
				_ = api.pointee.tab_forward?(handle)
			}
		case .stop(let target):
			if let handle = targetLiveHandle(for: target?.rawValue) {
				_ = api.pointee.tab_stop?(handle)
			}
		case .selectNextTab:
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard itemIDs.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { itemIDs.firstIndex(of: $0) } ?? 0
			let next = (current + 1) % itemIDs.count
			activateItem(itemIDs[next])
		case .selectPreviousTab:
			let itemIDs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
			guard itemIDs.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { itemIDs.firstIndex(of: $0) } ?? 0
			let prev = (current - 1 + itemIDs.count) % itemIDs.count
			activateItem(itemIDs[prev])
		case .tabSwitcherForward:
			_ = beginTabSwitcher(backward: false)
		case .tabSwitcherBackward:
			_ = beginTabSwitcher(backward: true)
		case .selectTab(let index):
			let itemIDs = numberShortcutTargetIDs()
			guard (1...9).contains(index), !itemIDs.isEmpty else { return }
			let targetIndex = (index == 9 && !preferences.ninthShortcutSelectsNinthTab) ? itemIDs.count - 1 : index - 1
			guard itemIDs.indices.contains(targetIndex) else { return }
			activateItem(itemIDs[targetIndex])
		case .expandAllFolders:
			setAllFoldersCollapsed(false)
		case .collapseAllFolders:
			setAllFoldersCollapsed(true)
		case .duplicateTab:
			if let activeID = state.activeItem?.id {
				_ = duplicateItem(activeID)
			}
		case .renameCurrentItem:
			if let activeID = state.activeItem?.id {
				layout.sidebar.model.pendingRenameItemID = activeID
			}
		case .openPeekOrLittleArc:
			promoteActivePeekOrLittleArc()
		case .editActiveSpaceTheme:
			beginEditActiveSpaceTheme()
		case .revealTabInSidebar:
			revealActiveTabInSidebar()
		case .selectSpace(let index):
			let spaces = state.snapshot.spaces
			guard index >= 1 && index <= spaces.count else { return }
			switchToSpace(spaces[index - 1].id)
		case .selectPreviousSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let prev = (current - 1 + spaces.count) % spaces.count
			switchToSpace(spaces[prev].id)
		case .selectNextSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let next = (current + 1) % spaces.count
			switchToSpace(spaces[next].id)
		case .togglePinActiveTab:
			guard let activeItem = state.activeItem else { return }
			if activeItem.section == .today {
				pinItem(activeItem.id)
			} else {
				unpinItem(activeItem.id)
			}
		case .resetPinnedTab:
			guard let activeItem = state.activeItem else { return }
			resetItemToAnchor(activeItem.id)
		case .resetAllTabsInSpace:
			resetAllTabsInActiveSpace()
		case .clearTodayTabs:
			_ = clearTodayTabs()
		case .newFolder:
			do {
				_ = try createFolder(title: "New Folder")
			} catch {
				reportStoreError(error, operation: "create folder")
			}
		case .newSpace:
			guard !state.snapshot.profiles.isEmpty else { return }
			prepareForOverlayFocus()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if !layout.presentation.visible {
				var p = layout.presentation
				p.setHovered(true)
				layout.apply(p)
			}
			layout.sidebar.model.beginCreateSpace()
		case .reopenClosedTab:
			_ = reopenLastClosedTab()
		case .undoWorkspace:
			if let editable = focusedWebEditableState(), editable.isEditable {
				_ = "Undo".withCString { api.pointee.tab_execute_edit_command?(editable.handle, $0) ?? RI_UNSUPPORTED }
				return
			}
			_ = undoWorkspaceAction()
		case .redoWorkspace:
			if let editable = focusedWebEditableState(), editable.isEditable {
				_ = "Redo".withCString { api.pointee.tab_execute_edit_command?(editable.handle, $0) ?? RI_UNSUPPORTED }
				return
			}
			_ = redoWorkspaceAction()
		case .importWorkspace(let source):
			importWorkspace(from: source)
		case .openImportWizard:
			presentImportWizard()
		case .find:
			openFindBar()
		case .findNext:
			if let activeID = state.activeItem?.id,
			   let query = state.tabRuntime.runtime(forItemID: activeID)?.findState.query,
			   !query.isEmpty {
				let matchCase = state.tabRuntime.runtime(forItemID: activeID)?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: true, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .findPrevious:
			if let activeID = state.activeItem?.id,
			   let query = state.tabRuntime.runtime(forItemID: activeID)?.findState.query,
			   !query.isEmpty {
				let matchCase = state.tabRuntime.runtime(forItemID: activeID)?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: false, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .zoomIn:
			zoomInActiveTab()
		case .zoomOut:
			zoomOutActiveTab()
		case .resetZoom:
			resetZoomActiveTab()
		case .toggleMuteTab:
			if let activeID = state.activeItem?.id {
				toggleMuteItem(activeID)
			}
		case .sleepTab:
			sleepActiveTab()
		case .savePage:
			savePageAsForActiveTab()
		case .print:
			printActiveTab()
		case .viewSource:
			openViewSourceForActiveTab()
		case .toggleDevTools:
			toggleDevToolsForActiveTab()
		case .toggleConsole:
			performDevToolsActionForActiveTab(.showConsole)
		case .showNetworkInspector:
			performDevToolsActionForActiveTab(.showNetwork)
		case .inspectElement:
			performDevToolsActionForActiveTab(.inspect)
		case .toggleDeveloperMode:
			sidebarToggleDeveloperMode()
		case .capturePortion:
			startCapturePortion()
		case .captureFullPage:
			sidebarCapturePage(.fullPage, clipRect: nil)
		case .capturePortrait:
			sidebarCapturePage(.portrait, clipRect: nil)
		case .copyCleanURL:
			copyCleanURLForActiveTab()
		case .showHistory:
			showHistoryView()
		case .showDownloads:
			showDownloadsView()
		case .openLibrary:
			openLibraryView()
		case .openSettings:
			openSettingsWindow(tab: nil)
		case .openAirTrafficControl:
			openSettingsWindow(tab: .links)
		case .openShortcutsSettings:
			openSettingsWindow(tab: .shortcuts)
		case .manageExtensions:
			openManageExtensionsPage()
		case .revealDataDirectory:
			revealDataDirectoryInFinder()
		case .copyURLAsMarkdown:
			copyURLAsMarkdownForActiveTab()
		case .copyURLAsQuote:
			copyURLAsQuoteForActiveTab()
		case .toggleSplitOrientation:
			toggleActiveSplitOrientation()
		case .quit:
			requestApplicationQuit()
		}
	}

	func handleEscapeKey() -> Bool {
		if tabSwitcherController.isActive {
			cancelTabSwitcher()
			return true
		}
		if extensionPopupController.isPresented {
			dismissExtensionPopupIfPresented()
			return true
		}
		if let onEscapeKey, onEscapeKey() {
			return true
		}
		if !layout.commandBar.isHidden {
			layout.commandBar.dismiss()
			return true
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.dismiss()
			return true
		}
		if layout.sidebar.model.hoveredFolderPreview != nil {
			layout.folderPreviewOverlay.hide(restoreFocus: true)
			layout.sidebar.model.dismissFolderPreview()
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		if credentialPopoverController.isPopoverShown {
			if let prompt = credentialPopoverModel.prompt {
				switch prompt {
				case .password(let pw):
					_ = respondToPasswordPrompt(requestID: pw.requestID, decision: RI_PASSWORD_PROMPT_DISMISS)
				case .autofill(let af):
					_ = respondToAutofillPrompt(requestID: af.requestID, decision: RI_AUTOFILL_PROMPT_DISMISS)
				}
			} else {
				credentialPopoverController.dismiss()
			}
			return true
		}
		if ArcModalPresenter.cancelActiveModal(in: window) {
			return true
		}
		if layout.sidebar.model.isPlusPopoverPresented {
			layout.sidebar.model.isPlusPopoverPresented = false
			return true
		}
		if layout.sidebar.model.isCreatingSpace {
			layout.sidebar.model.cancelCreateSpace()
			return true
		}
		if isDockedDevToolsFirstResponderInMainWindow() {
			return false
		}
		if state.tabRuntime.fullscreenTabHandle != nil {
			return false
		}
		if state.activePeek != nil {
			dismissPeek(restoreFocus: true)
			return true
		}
		if let responderView = window.firstResponder as? NSView,
		   (window.firstResponder as? NSText)?.isEditable == true,
		   responderView.isDescendant(of: layout.sidebar) {
			if layout.sidebar.model.isLibraryPresented && layout.sidebar.model.selectedLibraryTab != .spaces {
				window.makeFirstResponder(nil)
				layout.sidebar.model.closeLibrary()
				if let attached = state.activeAttachedHandle {
					_ = api.pointee.tab_focus?(attached)
				}
				return true
			}
			return false
		}
		if let activeID = state.activeItem?.id,
		   state.tabRuntime.runtime(forItemID: activeID)?.findState.isVisible == true {
			dismissFindBar()
			return true
		}
		if layout.sidebar.model.isLibraryPresented {
			layout.sidebar.model.closeLibrary()
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		return false
	}

	// MARK: - SidebarActionDelegate

	func sidebarPerform(_ command: BrowserCommand) {
		perform(command)
	}

	func sidebarSelectItem(_ itemID: UUID) {
		activateItem(itemID)
	}

	func sidebarCloseItem(_ itemID: UUID) {
		closeItem(itemID)
	}

	func sidebarSleepItem(_ itemID: UUID) {
		_ = sleepItem(itemID)
	}

	func sidebarReloadItem(_ itemID: UUID) {
		reloadItem(itemID, ignoreCache: false)
	}

	func sidebarToggleMute(_ itemID: UUID) {
		toggleMuteItem(itemID)
	}

	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
		guard itemID != nextItemID,
		      let movedItem = state.item(for: itemID) else { return }

		if let nextItemID {
			guard let nextItem = state.item(for: nextItemID) else { return }
			let targetSiblings = state.containerSiblings(
				profileID: nextItem.profileID,
				section: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID
			).filter { $0.id != itemID }
			let destination: Int
			if let splitGroupID = nextItem.splitGroupID,
			   let firstGroupIndex = targetSiblings.firstIndex(where: { $0.splitGroupID == splitGroupID }) {
				destination = firstGroupIndex
			} else {
				destination = targetSiblings.firstIndex(where: { $0.id == nextItemID }) ?? targetSiblings.count
			}
			moveItemAcrossContainers(
				movedItem,
				toSection: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID,
				index: destination,
				targetProfileID: nextItem.profileID
			)
		} else {
			let targetSpace = state.activeSpace
			let targetSection: SidebarSection = movedItem.kind == .folder
				? .pinned
				: (movedItem.section == .favorite && targetSpace != nil && targetSpace?.profileID != movedItem.profileID ? .today : movedItem.section)
			let targetSpaceID: UUID? = targetSection == .favorite ? nil : (targetSpace?.id ?? movedItem.spaceID)
			let targetProfileID = targetSpace?.profileID ?? movedItem.profileID
			let targetParentFolderID: UUID? = (targetSpaceID == movedItem.spaceID && targetProfileID == movedItem.profileID)
				? movedItem.parentFolderID
				: nil
			let siblings = state.containerSiblings(
				profileID: targetProfileID,
				section: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID
			).filter { $0.id != itemID }
			moveItemAcrossContainers(
				movedItem,
				toSection: targetSection,
				spaceID: targetSpaceID,
				parentFolderID: targetParentFolderID,
				index: siblings.count,
				targetProfileID: targetProfileID
			)
		}
	}

	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {
		guard itemID != siblingID,
		      let movedItem = state.item(for: itemID),
		      let sibling = state.item(for: siblingID) else { return }
		let targetSiblings = state.containerSiblings(
			profileID: sibling.profileID,
			section: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID
		).filter { $0.id != itemID }
		let destination: Int
		if let splitGroupID = sibling.splitGroupID,
		   let lastGroupIndex = targetSiblings.lastIndex(where: { $0.splitGroupID == splitGroupID }) {
			destination = lastGroupIndex + 1
		} else {
			destination = (targetSiblings.firstIndex(where: { $0.id == siblingID }).map { $0 + 1 }) ?? targetSiblings.count
		}
		moveItemAcrossContainers(
			movedItem,
			toSection: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID,
			index: destination,
			targetProfileID: sibling.profileID
		)
	}

	func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID) {
		guard itemID != folderID,
		      let movedItem = state.item(for: itemID),
		      let folder = state.item(for: folderID),
		      folder.kind == .folder else { return }
		moveItemAcrossContainers(
			movedItem,
			toSection: folder.section,
			spaceID: folder.spaceID,
			parentFolderID: folder.id,
			index: nil,
			targetProfileID: folder.profileID
		)
	}

	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		guard let movedItem = state.item(for: itemID) else { return }
		let targetParentID: UUID? = (section == .pinned || section == .today) ? parentFolderID : nil
		let targetSpaceID: UUID?
		let targetProfileID: UUID
		if section == .favorite {
			targetSpaceID = nil
			targetProfileID = state.activeSpace?.profileID ?? movedItem.profileID
		} else if let targetParentID, let parentFolder = state.item(for: targetParentID) {
			targetSpaceID = parentFolder.spaceID
			targetProfileID = parentFolder.profileID
		} else if let activeSpace = state.activeSpace {
			targetSpaceID = activeSpace.id
			targetProfileID = activeSpace.profileID
		} else {
			let fallbackSpaceID = movedItem.spaceID ?? state.firstSpace(forProfile: movedItem.profileID)?.id
			targetSpaceID = fallbackSpaceID
			targetProfileID = fallbackSpaceID.flatMap { state.space(for: $0)?.profileID } ?? movedItem.profileID
		}
		moveItemAcrossContainers(
			movedItem,
			toSection: section,
			spaceID: targetSpaceID,
			parentFolderID: targetParentID,
			index: index,
			targetProfileID: targetProfileID
		)
	}

	private func moveItemAcrossContainers(
		_ movedItem: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		targetProfileID: UUID? = nil
	) {
		do {
			try performItemMove(
				movedItem,
				toSection: section,
				spaceID: spaceID,
				parentFolderID: parentFolderID,
				index: index,
				targetProfileID: targetProfileID,
				assignAnchorIfMissing: true
			)
		} catch {
			reportStoreError(error, operation: "move sidebar item")
		}
	}

	func sidebarResetToAnchor(_ itemID: UUID) {
		resetItemToAnchor(itemID)
	}

	func sidebarReplaceAnchorURL(_ itemID: UUID) {
		replaceItemAnchorURL(itemID)
	}

	func sidebarRenameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		if item.kind == .folder {
			let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			guard !trimmed.isEmpty else { return }
			do {
				try renameFolder(itemID, title: trimmed)
			} catch {
				reportStoreError(error, operation: "rename folder")
			}
		} else {
			renameItem(itemID, customTitle: customTitle)
		}
	}

	func sidebarToggleFolderCollapsed(_ folderID: UUID) {
		toggleFolderCollapsed(folderID)
	}

	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) {
		togglePinnedSectionCollapsed(spaceID)
	}

	func sidebarCreateFolder(title: String, parentFolderID: UUID?) {
		sidebarCreateFolder(title: title, spaceID: nil, parentFolderID: parentFolderID)
	}

	func sidebarCreateFolder(title: String, spaceID: UUID?, parentFolderID: UUID?) {
		do {
			_ = try createFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
		} catch {
			reportStoreError(error, operation: "create folder")
		}
	}

	func sidebarDeleteFolder(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let hasDescendantTabs = state.descendantIDs(of: folderID).contains {
			state.item(for: $0)?.kind == .tab
		}
		if hasDescendantTabs {
			presentDeleteFolderModal(for: folderID)
		} else {
			deleteFolder(folderID)
		}
	}

	func presentDeleteFolderModal(for folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		prepareForOverlayFocus()
		let confirmDelete: () -> Void = { [weak self] in
			self?.deleteFolder(folderID)
		}
		ArcModalPresenter.present(
			in: window,
			id: .deleteFolder(folderID),
			accessibilityIdentifier: "deleteFolderModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmDelete
		) { dismissOverlay in
			DeleteFolderModalView(
				onDelete: {
					dismissOverlay()
					confirmDelete()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func sidebarUpdateFolderAppearance(_ folderID: UUID, title: String?, iconName: String?, colorTintHex: String?) {
		do {
			try updateFolderAppearance(
				folderID,
				title: title,
				iconName: iconName,
				colorTintHex: colorTintHex,
				overrideColorTint: true
			)
		} catch {
			reportStoreError(error, operation: "update folder appearance")
		}
	}

	func sidebarPinItem(_ itemID: UUID, parentFolderID: UUID?, index: Int?) {
		pinItem(itemID, parentFolderID: parentFolderID, index: index)
	}

	func sidebarUnpinItem(_ itemID: UUID, index: Int?) {
		unpinItem(itemID, index: index)
	}

	func sidebarPromoteToFavorite(_ itemID: UUID, index: Int?) {
		promoteToFavorite(itemID, index: index)
	}

	func sidebarDemoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		demoteFromFavorite(itemID, toSection: section, parentFolderID: parentFolderID, index: index)
	}

	func sidebarSelectSpace(_ spaceID: UUID) {
		switchToSpace(spaceID)
	}

	func sidebarCreateSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?) {
		do {
			let resolvedProfileID: UUID
			if let newProfileName, !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				let profile = try createProfile(name: newProfileName)
				resolvedProfileID = profile.id
			} else if let profileID {
				resolvedProfileID = profileID
			} else if let fallback = state.activeProfile?.id ?? state.snapshot.profiles.first?.id {
				resolvedProfileID = fallback
			} else {
				return
			}
			let created = try createSpace(
				profileID: resolvedProfileID,
				name: name,
				iconName: iconName,
				theme: theme
			)
			switchToSpace(created.id)
		} catch {
			reportStoreError(error, operation: "create space from sidebar")
		}
	}

	func sidebarRenameSpace(_ spaceID: UUID, name: String) {
		do {
			try renameSpace(spaceID, name: name)
		} catch {
			reportStoreError(error, operation: "rename space")
		}
	}

	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?) {
		let wasActiveSpace = (state.activeSpace?.id == spaceID)
		if wasActiveSpace {
			previewingTheme = theme
			lastAppliedSpaceTheme = theme
		}
		do {
			try updateSpaceTheme(spaceID, theme: theme, iconName: iconName)
		} catch {
			reportStoreError(error, operation: "update space theme")
		}
		if previewingTheme != nil {
			previewingTheme = nil
			let resolvedTheme = state.activeSpace?.theme ?? .default
			if lastAppliedSpaceTheme != resolvedTheme {
				lastAppliedSpaceTheme = resolvedTheme
				layout.applyTheme(resolvedTheme, animated: false)
				layout.sidebar.applyTheme(resolvedTheme, animated: false)
			}
		}
	}

	func sidebarPreviewTheme(_ theme: SpaceTheme?) {
		previewingTheme = theme
		let targetTheme = theme ?? state.activeSpace?.theme ?? .default
		lastAppliedSpaceTheme = targetTheme
		layout.applyTheme(targetTheme, animated: false)
		layout.sidebar.applyTheme(targetTheme, animated: false)
		if layout.sidebar.model.isCreatingSpace {
			layout.stage.setCreateSpaceBackdrop(visible: true, theme: targetTheme)
		}
	}

	func sidebarCreatingSpaceChanged(_ isCreating: Bool) {
		let targetTheme = previewingTheme ?? state.activeSpace?.theme ?? .default
		layout.stage.setCreateSpaceBackdrop(visible: isCreating, theme: targetTheme)
	}

	func sidebarReassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) {
		do {
			try reassignSpaceProfile(spaceID, to: profileID)
		} catch {
			reportStoreError(error, operation: "reassign space profile")
		}
	}

	func sidebarCreateProfileAndAssignSpace(_ spaceID: UUID, profileName: String) {
		do {
			let created = try createProfile(name: profileName)
			try reassignSpaceProfile(spaceID, to: created.id)
		} catch {
			reportStoreError(error, operation: "create profile and assign space")
		}
	}

	func sidebarRequestCreateProfile(assigningToSpaceID spaceID: UUID) {
		presentCreateProfileModal(assigningToSpaceID: spaceID)
	}

	func presentCreateProfileModal(assigningToSpaceID spaceID: UUID? = nil) {
		prepareForOverlayFocus()
		let existingNames = state.snapshot.profiles.map(\.name)
		CreateProfileModalPresenter.present(
			in: window,
			existingProfileNames: existingNames,
			onCreate: { [weak self] createdName in
				guard let self else { return }
				if let spaceID {
					self.sidebarCreateProfileAndAssignSpace(spaceID, profileName: createdName)
				} else {
					do {
						let created = try self.createProfile(name: createdName)
						self.layout.showToast("Created Profile \"\(created.name)\"")
					} catch {
						self.reportStoreError(error, operation: "create profile")
					}
				}
			}
		)
	}

	func setActiveSpaceAppearance(_ mode: String?) {
		guard let space = state.activeSpace else { return }
		let normalized = mode?.lowercased()
		guard space.theme.appearance?.lowercased() != normalized else { return }
		var updatedTheme = space.theme
		updatedTheme.appearance = normalized
		sidebarUpdateSpaceTheme(space.id, theme: updatedTheme, iconName: nil)
	}

	func beginEditActiveSpaceTheme() {
		guard state.activeSpace != nil else { return }
		prepareForOverlayFocus()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		layout.sidebar.model.requestEditActiveSpaceTheme()
	}

	func beginRenameActiveSpace() {
		guard state.activeSpace != nil else { return }
		prepareForOverlayFocus()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		layout.sidebar.model.requestRenameActiveSpace()
	}

	func revealActiveTabInSidebar() {
		guard let activeItem = state.activeItem else { return }
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if !layout.presentation.visible {
			var p = layout.presentation
			p.pinned = true
			layout.apply(p)
		}
		var didMutate = false
		if activeItem.section == .pinned,
		   let spaceID = activeItem.spaceID,
		   state.snapshot.collapsedPinnedSpaceIDs.contains(spaceID) {
			var nextSet = state.snapshot.collapsedPinnedSpaceIDs
			nextSet.remove(spaceID)
			do {
				try store.setCollapsedPinnedSpaceIDs(nextSet)
				state.snapshot.collapsedPinnedSpaceIDs = nextSet
				didMutate = true
			} catch {
				reportStoreError(error, operation: "expand pinned section for reveal")
			}
		}
		var cursorParentID = activeItem.parentFolderID
		while let folderID = cursorParentID, let folder = state.item(for: folderID) {
			if folder.isCollapsed {
				do {
					try store.setFolderCollapsed(itemID: folderID, isCollapsed: false)
					state.updateItemInMemory(folderID) { $0.isCollapsed = false }
					didMutate = true
				} catch {
					reportStoreError(error, operation: "expand folder for reveal")
				}
			}
			cursorParentID = folder.parentFolderID
		}
		if didMutate {
			refresh()
		}
		layout.sidebar.model.requestRevealActiveTab()
	}

	func shareActiveTab() {
		guard let url = SidebarSplitShareHelper.shareableURL(for: state.activeItem?.effectiveURL) else {
			return
		}
		if showWindow {
			SidebarSplitShareHelper.presentSharePicker(for: [url])
		}
	}

	func openAddExtensionPage() {
		openInternalSettingsURL("https://chromewebstore.google.com/", inProfileID: state.activeProfile?.id)
	}

	func openManageExtensionsPage() {
		openInternalSettingsURL("chrome://extensions", inProfileID: state.activeProfile?.id)
	}

	func openExtensionDetailsPage(extensionID: String) {
		let trimmed = extensionID.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			openManageExtensionsPage()
			return
		}
		openInternalSettingsURL("chrome://extensions/?id=\(trimmed)", inProfileID: state.activeProfile?.id)
	}

	func presentEditPinnedURLModal(for itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else {
			return
		}
		prepareForOverlayFocus()
		let initialURL = (item.anchorURL?.isEmpty == false ? item.anchorURL : item.currentURL) ?? ""
		let resolvedFavicon = state.resolvedFavicon(for: item)
		let customIconName = item.iconName
		ArcModalPresenter.present(
			in: window,
			id: .editPinnedURL(itemID),
			accessibilityIdentifier: "editPinnedURLModalOverlay",
			focusOverlayImmediately: false
		) { dismissOverlay in
			EditPinnedURLModalView(
				initialURL: initialURL,
				favicon: resolvedFavicon,
				iconName: customIconName,
				onSave: { [weak self] updatedURL in
					dismissOverlay()
					self?.setItemAnchorURL(itemID, anchorURL: updatedURL)
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func presentDeleteSpaceModal(for spaceID: UUID) {
		guard state.snapshot.spaces.count > 1,
		      let space = state.space(for: spaceID) else {
			return
		}
		prepareForOverlayFocus()
		let confirmDelete: () -> Void = { [weak self] in
			guard let self else { return }
			do {
				try self.deleteSpace(spaceID)
			} catch {
				self.reportStoreError(error, operation: "delete space")
			}
		}
		ArcModalPresenter.present(
			in: window,
			id: .deleteSpace(spaceID),
			accessibilityIdentifier: "deleteSpaceModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmDelete
		) { dismissOverlay in
			DeleteSpaceModalView(
				spaceName: space.name,
				iconName: space.iconName,
				theme: space.theme,
				onDelete: {
					dismissOverlay()
					confirmDelete()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func presentQuitConfirmationModal(activeDownloadCount: Int = 0) {
		bringMainWindowToFrontForModal()
		if let existing = ArcModalPresenter.activeOverlay(in: window), existing.modalID == .quitConfirmation {
			window.makeFirstResponder(existing)
			return
		}
		prepareForOverlayFocus()
		let performQuit: () -> Void = { [weak self] in
			self?.performImmediateQuit()
		}
		let performQuitDontAskAgain: () -> Void = { [weak self] in
			guard let self else { return }
			if activeDownloadCount == 0 {
				self.preferences.warnBeforeQuitting = false
			}
			self.performImmediateQuit()
		}
		ArcModalPresenter.present(
			in: window,
			id: .quitConfirmation,
			accessibilityIdentifier: "quitConfirmationModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: performQuit,
			onSecondaryAction: activeDownloadCount == 0 ? performQuitDontAskAgain : nil
		) { dismissOverlay in
			QuitConfirmationModalView(
				activeDownloadCount: activeDownloadCount,
				onQuitDontAskAgain: {
					dismissOverlay()
					performQuitDontAskAgain()
				},
				onCancel: {
					dismissOverlay()
				},
				onQuit: {
					dismissOverlay()
					performQuit()
				}
			)
		}
	}

	func performImmediateQuit() {
		if dispatchBeforeUnloadForQuitIfNeeded() {
			return
		}
		_ = api.pointee.request_quit?()
	}

	func openSettingsWindow(tab: SettingsTab? = nil) {
		if let mainMenuController {
			mainMenuController.presentSettings(tab: tab, orderFront: showWindow)
			return
		}
		let controller = SettingsWindowController.shared(for: preferences)
		if showWindow {
			controller.show(tab: tab)
		} else if let tab {
			controller.selectTab(tab, animated: false)
		}
	}

	func openInternalSettingsURL(_ urlString: String, inProfileID profileID: UUID?) {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }

		let targetSpace: SpaceRecord
		if let profileID {
			if let active = state.activeSpace, active.profileID == profileID {
				targetSpace = active
			} else if let matched = state.snapshot.spaces
				.sorted(by: { $0.sortOrder < $1.sortOrder })
				.first(where: { $0.profileID == profileID }) {
				targetSpace = matched
			} else {
				return
			}
		} else if let active = state.activeSpace ?? state.snapshot.spaces.first {
			targetSpace = active
		} else {
			return
		}

		if state.activeSpace?.id != targetSpace.id {
			switchToSpace(targetSpace.id)
		}

		let targetProfileID = targetSpace.profileID
		if state.isProfileReady(targetProfileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: targetProfileID) {
			var handle: ri_handle = 0
			let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
			report(status, operation: "open internal settings URL")
			if status == RI_OK, handle != 0 {
				_ = insertTodayTab(
					handle: handle,
					profileID: targetProfileID,
					sourceItem: nil,
					url: trimmed,
					title: trimmed,
					insertAtTopByDefault: true,
					inBackground: false
				)
			}
		} else {
			state.profileRuntime.mutateSession(targetProfileID) { $0.pendingOpenURLs.append(trimmed) }
			openProfileIfNeeded(targetProfileID)
		}

		if showWindow {
			window.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
		}
	}

	func requestApplicationQuit() {
		let activeCount = activeDownloadCount
		if activeCount > 0 || preferences.warnBeforeQuitting {
			presentQuitConfirmationModal(activeDownloadCount: activeCount)
			return
		}
		performImmediateQuit()
	}

	func sidebarDeleteSpace(_ spaceID: UUID) {
		presentDeleteSpaceModal(for: spaceID)
	}

	func sidebarReorderSpaces(_ orderedSpaceIDs: [UUID]) {
		do {
			try reorderSpaces(orderedSpaceIDs: orderedSpaceIDs)
		} catch {
			reportStoreError(error, operation: "reorder spaces")
		}
	}

	func sidebarClearTodayTabs() {
		_ = clearTodayTabs()
	}

	func sidebarClearTodayTabs(inSpace spaceID: UUID?) {
		_ = clearTodayTabs(in: spaceID)
	}

	func sidebarTidyTodayTabs() {
		_ = tidyTodayTabs()
	}

	func sidebarRestoreArchivedTab(_ archiveID: UUID) {
		_ = restoreArchivedTab(archiveID)
	}

	func sidebarDeleteArchive(_ archiveID: UUID) {
		deleteArchive(archiveID)
	}

	func sidebarClearArchives() {
		presentClearArchivesModal()
	}

	func presentClearArchivesModal() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.streams.archives.contains(where: { $0.profileID == profileID }) else {
			return
		}
		prepareForOverlayFocus()
		let confirmClear: () -> Void = { [weak self] in
			guard let self else { return }
			self.clearArchives()
			self.layout.showToast("Archive cleared")
		}
		ArcModalPresenter.present(
			in: window,
			id: .clearArchives,
			accessibilityIdentifier: "clearArchivesModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmClear
		) { dismissOverlay in
			ClearArchivesModalView(
				onConfirm: {
					dismissOverlay()
					confirmClear()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func sidebarRequestClearHistory() {
		presentClearHistoryModal()
	}

	func presentClearHistoryModal() {
		prepareForOverlayFocus()
		let profileName = state.activeProfile?.name
		let confirmClear: () -> Void = { [weak self] in
			guard let self else { return }
			self.clearHistory()
			self.layout.showToast("History cleared")
		}
		ArcModalPresenter.present(
			in: window,
			id: .clearHistory,
			accessibilityIdentifier: "clearHistoryModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: confirmClear
		) { dismissOverlay in
			ClearHistoryModalView(
				profileName: profileName,
				onConfirm: {
					dismissOverlay()
					confirmClear()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	func sidebarCancelDownload(_ id: UUID) {
		cancelDownload(id)
	}

	func sidebarPauseDownload(_ id: UUID) {
		pauseDownload(id)
	}

	func sidebarResumeDownload(_ id: UUID) {
		resumeDownload(id)
	}

	func sidebarRevealDownload(_ id: UUID) {
		revealDownloadInFinder(id)
	}

	func sidebarOpenDownload(_ id: UUID) {
		openDownloadedFile(id)
	}

	func sidebarRemoveDownload(_ id: UUID) {
		removeDownload(id)
	}

	func sidebarClearCompletedDownloads() {
		clearCompletedDownloads()
	}

	func sidebarDismissStackDownload(_ id: UUID) {
		dismissDownloadFromStack(id)
	}

	func sidebarCopyCleanURL() {
		copyCleanURLForActiveTab()
	}

	func sidebarRefreshSiteControls() {
		refreshActiveSitePermissions()
	}

	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		setSitePermission(origin: origin, permissionType: permissionType, decision: decision)
	}

	func sidebarResetSitePermission(origin: String, permissionType: Int32) {
		resetSitePermission(origin: origin, permissionType: permissionType)
	}

	func sidebarClearSiteData(origin: String) {
		clearSiteData(origin: origin)
	}

	func sidebarOpenHistoryURL(_ url: String) {
		openHistoryURL(url)
	}

	func sidebarDeleteHistoryURL(_ url: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		deleteHistoryURL(url, profileID: profileID)
	}

	func sidebarClearHistory() {
		clearHistory()
	}

	func sidebarZoomIn() {
		zoomInActiveTab()
	}

	func sidebarZoomOut() {
		zoomOutActiveTab()
	}

	func sidebarResetZoom() {
		resetZoomActiveTab()
	}

	func sidebarFind() {
		openFindBar()
	}

	func sidebarPrint() {
		printActiveTab()
	}

	func sidebarToggleDevTools() {
		toggleDevToolsForActiveTab()
	}

	func sidebarToggleDeveloperMode() {
		toggleDeveloperModeForActiveTab()
	}

	func sidebarPerformDevToolsAction(_ action: SDKDevToolsAction) {
		performDevToolsActionForActiveTab(action)
	}

	func sidebarCapturePage(_ mode: SDKCaptureMode, clipRect: CGRect?) {
		if let onCapturePage {
			onCapturePage(mode, clipRect)
			return
		}
		_ = captureActiveTabPage(mode, clipRect: clipRect)
	}

	func sidebarStartCapturePortion() {
		startCapturePortion()
	}

	func sidebarShowCertificatePanel() {
		showCertificatePanelForActiveTab()
	}

	func sidebarNavigationStack() -> SDKNavigationStack {
		activeTabNavigationStack()
	}

	func sidebarGoToNavigationIndex(_ index: Int) {
		goToNavigationIndexInActiveTab(index)
	}

	func sidebarEmptyCacheAndHardReload() {
		emptyCacheAndHardReloadActiveTab()
	}

	func sidebarCachedFavicon(forURL url: String) -> NSImage? {
		cachedFavicon(forURL: url)
	}

	func sidebarRequestFavicon(forURL url: String, completion: @escaping (NSImage?) -> Void) {
		guard let favStore = state.activeFaviconStore else {
			completion(nil)
			return
		}
		favStore.requestImage(forPageURL: url, allowOriginFallback: true, completion: completion)
	}

	func sidebarOpenInlineURLBar() {
		guard let activeSpace = state.activeSpace else { return }
		prepareForOverlayFocus()
		if !layout.commandBar.isHidden {
			layout.commandBar.isHidden = true
			layout.commandBar.model.reset()
		}
		if !state.isActiveProfileReady {
			openProfileIfNeeded(activeSpace.profileID)
		}
		activeOmnibarSurface = .inlineURLBar
		let rawURL = state.activeItem?.effectiveURL ?? ""
		let url = SidebarHeaderView.isBlankOrEmptyURL(rawURL) ? "" : rawURL
		let favicon = url.isEmpty ? nil : state.activeItem.flatMap { state.resolvedFavicon(for: $0) }
		let anchorRect = layout.sidebar.urlBarAnchorFrameInSuperview
		layout.inlineURLBar.show(
			value: url,
			favicon: favicon,
			theme: activeSpace.theme,
			anchorRect: anchorRect,
			newTab: false
		)
		refresh()
	}

	func sidebarRemovePinnedItem(_ itemID: UUID) {
		removePinnedItem(itemID)
	}

	func sidebarRemoveFavoriteItem(_ itemID: UUID) {
		removeFavoriteItem(itemID)
	}

	func sidebarCopyItemLink(_ itemID: UUID) {
		copyItemLink(itemID)
	}

	func sidebarCopyItemLinkAsMarkdown(_ itemID: UUID) {
		copyItemLinkAsMarkdown(itemID)
	}

	func sidebarCopyFolderLinks(_ folderID: UUID) {
		copyFolderLinks(folderID)
	}

	func sidebarCopyFolderLinksAsMarkdown(_ folderID: UUID) {
		copyFolderLinksAsMarkdown(folderID)
	}

	func sidebarNewTabInFolder(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		if folder.isCollapsed {
			toggleFolderCollapsed(folderID)
		}
		guard let profileHandle = state.profileRuntime.handle(forProfileID: folder.profileID) else { return }
		var newHandle: ri_handle = 0
		let status = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "create tab in folder")
		guard status == RI_OK, newHandle != 0 else { return }
		guard insertTodayTab(
			handle: newHandle,
			profileID: folder.profileID,
			sourceItem: nil,
			url: nil,
			title: "New Tab",
			insertAtTopByDefault: false,
			inBackground: false
		),
		let createdID = state.tabRuntime.itemID(forHandle: newHandle) else {
			return
		}
		try? store.moveItem(
			itemID: createdID,
			toSection: folder.section,
			spaceID: folder.spaceID,
			parentFolderID: folder.id,
			index: nil
		)
		try? reloadSnapshot(refreshing: [])
		refresh()
	}

	func sidebarRefreshLibraryData() {
		try? reloadSnapshot(refreshing: .all)
		refresh()
		if layout.sidebar.model.selectedLibraryTab == .history {
			historyViewModel.reload()
		}
	}

	func sidebarUpdateItemIcon(_ itemID: UUID, iconName: String?) {
		updateItemIcon(itemID, iconName: iconName)
	}

	func sidebarSetAnchorURL(_ itemID: UUID, anchorURL: String) {
		setItemAnchorURL(itemID, anchorURL: anchorURL)
	}

	func sidebarRequestEditPinnedURL(_ itemID: UUID) {
		presentEditPinnedURLModal(for: itemID)
	}

	func sidebarDuplicateItem(_ itemID: UUID) {
		_ = duplicateItem(itemID)
	}

	func sidebarOpenInSplitView(_ itemID: UUID) {
		openItemInSplitView(itemID)
	}

	func sidebarOpenInPeek(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      let url = item.effectiveURL ?? item.anchorURL,
		      !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			return
		}
		_ = openURLInPeek(url: url, profileID: item.profileID, sourceItemID: item.id)
	}

	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {
		moveItemToSpace(itemID, spaceID: spaceID, section: section, parentFolderID: parentFolderID)
	}

	func sidebarMoveFavorite(_ itemID: UUID, toProfile profileID: UUID) {
		moveFavorite(itemID, toProfile: profileID)
	}

	func sidebarTurnFolderIntoSpace(_ folderID: UUID) {
		_ = turnFolderIntoSpace(folderID)
	}

	func sidebarExportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID) {
		_ = exportSpaceIntoFolder(sourceSpaceID, targetSpaceID: targetSpaceID)
	}

	func sidebarCreateFolderReturningID(title: String, spaceID: UUID?, parentFolderID: UUID?) -> UUID? {
		do {
			if let parentFolderID,
			   let parent = state.item(for: parentFolderID),
			   parent.kind == .folder,
			   parent.isCollapsed {
				try store.setFolderCollapsed(itemID: parentFolderID, isCollapsed: false)
				state.updateItemInMemory(parentFolderID) { $0.isCollapsed = false }
			}
			let created = try createFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
			return created.id
		} catch {
			reportStoreError(error, operation: "create nested folder")
			return nil
		}
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID) {
		addItemToSplit(itemID, with: targetItemID, atSlotIndex: nil)
	}

	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
		addItemToSplit(itemID, with: targetItemID, atSlotIndex: slotIndex)
	}

	func sidebarRemoveFromSplit(_ itemID: UUID) {
		removeItemFromSplit(itemID)
	}

	func sidebarUnsplitGroup(_ groupID: UUID) {
		unsplitGroup(groupID)
	}

	func sidebarToggleSplitOrientation(_ groupID: UUID) {
		toggleSplitOrientation(groupID: groupID)
	}

	func sidebarArchiveTabsBelow(_ itemID: UUID) {
		_ = archiveTabsBelow(itemID)
	}

	func sidebarArchiveTabsAbove(_ itemID: UUID) {
		_ = archiveTabsAbove(itemID)
	}

	func sidebarArchiveOtherTabs(_ itemID: UUID) {
		_ = archiveOtherTabs(itemID)
	}

	func sidebarToggleSpaceHeaderHidden(_ spaceID: UUID) {
		refresh()
	}

	func numberShortcutTargetIDs() -> [UUID] {
		let spaceTabs = state.visibleTabIDs(for: state.activeSpace, includeCollapsedFolders: false)
		guard preferences.includeFavoritesInNumberShortcuts,
		      let profileID = state.activeSpace?.profileID else {
			return spaceTabs
		}
		let favoriteIDs = state.containerSiblings(
			profileID: profileID,
			section: .favorite,
			spaceID: nil,
			parentFolderID: nil
		)
		.filter { $0.kind == .tab }
		.map(\.id)
		return favoriteIDs + spaceTabs
	}

	func promoteActivePeekOrLittleArc() {
		if state.activePeek != nil {
			layout.stage.peekContainerView.performExpandedAnimation { [weak self] in
				_ = self?.promotePeekToTodayTab()
			}
			return
		}
		if let keyLittleArc = littleArcStore.windowsByHandle.values.first(where: { $0.window?.isKeyWindow == true })
			?? littleArcStore.windowsByHandle.values.first {
			_ = promoteLittleArcWindow(keyLittleArc, toSpaceID: keyLittleArc.model.targetSpace?.id)
		}
	}

	func copyURLAsQuoteForActiveTab() {
		guard let item = state.activeItem,
		      let rawURL = item.effectiveURL,
		      !SidebarHeaderView.isBlankOrEmptyURL(rawURL) else {
			return
		}
		let output = preferences.stripTrackingParametersOnCopy ? URLCleaner.clean(rawURL) : rawURL
		let title = item.displayTitle
		let quote = "> \(title)\n> \(output)"
		clipboard.writeString(quote)
		layout.showToast("Copied URL as Quote")
	}

	func revealDataDirectoryInFinder() {
		let dirURL = store.databaseURL.deletingLastPathComponent()
		NSWorkspace.shared.activateFileViewerSelecting([store.databaseURL.path.isEmpty ? dirURL : store.databaseURL])
	}

	func sidebarRestoreWebFocus() {
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
	}

	func closePaneFromStage(_ itemID: UUID) {
		guard let item = state.item(for: itemID) else { return }
		if item.section == .today {
			closeItem(itemID)
		} else {
			removeItemFromSplit(itemID)
		}
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		requestApplicationQuit()
		return false
	}
}
