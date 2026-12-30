import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Command Bar & Inline URL Bar Forwarding Shell

	var isAnyOmnibarOpen: Bool {
		!layout.commandBar.isHidden || !layout.inlineURLBar.isHidden
	}

	var activeOmnibarModel: CommandBarViewModel {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.model : layout.commandBar.model
	}

	var activeOmnibarQueryText: String {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.queryText : layout.commandBar.queryText
	}

	var activeOmnibarSelectedSuggestion: Int {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.selectedSuggestion : layout.commandBar.selectedSuggestion
	}

	var activeOmnibarHasExplicitSelection: Bool {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.hasExplicitSelection : layout.commandBar.hasExplicitSelection
	}

	func updateActiveOmnibarSuggestions(
		_ suggestions: [CommandBarSuggestion],
		selectedIndex: Int,
		preserveExplicitSelection: Bool
	) {
		switch activeOmnibarSurface {
		case .commandBar:
			layout.commandBar.updateSuggestions(
				suggestions,
				selectedIndex: selectedIndex,
				preserveExplicitSelection: preserveExplicitSelection
			)
		case .inlineURLBar:
			layout.inlineURLBar.updateSuggestions(
				suggestions,
				selectedIndex: selectedIndex,
				preserveExplicitSelection: preserveExplicitSelection
			)
		}
	}

	func markActiveOmnibarPending() {
		switch activeOmnibarSurface {
		case .commandBar:
			layout.commandBar.markSuggestionsPending()
		case .inlineURLBar:
			layout.inlineURLBar.markSuggestionsPending()
		}
	}

	func setActiveOmnibarFavicon(_ image: NSImage?, for key: String) {
		if !layout.commandBar.isHidden {
			layout.commandBar.setFavicon(image, for: key)
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.setFavicon(image, for: key)
		}
	}

	func clearCommandBarState(resetModel: Bool = true) {
		omnibarController.clearState()
		if resetModel {
			layout.commandBar.model.reset()
			layout.inlineURLBar.model.reset()
		}
	}

	static func commandBarFaviconKey(for url: String, itemProfileID: UUID, activeProfileID: UUID?) -> String? {
		OmnibarRanking.faviconKey(for: url, itemProfileID: itemProfileID, activeProfileID: activeProfileID)
	}

	static func isDirectURLInput(_ input: String) -> Bool {
		OmnibarRanking.isDirectURLInput(input)
	}

	static func fallbackNavigationURL(
		for input: String,
		preferences: BrowserPreferences = .shared
	) -> String? {
		OmnibarRanking.fallbackNavigationURL(for: input, preferences: preferences)
	}

	static func rankedSpaceMatches(
		for query: String,
		spaces: [SpaceRecord],
		activeSpaceID: UUID?
	) -> [RankedSpaceMatch] {
		OmnibarRanking.rankedSpaceMatches(for: query, spaces: spaces, activeSpaceID: activeSpaceID)
	}

	static func matchesBuiltInAction(query: String, keywords: [String]) -> Bool {
		OmnibarRanking.matchesBuiltInAction(query: query, keywords: keywords)
	}

	static func matchesImportWizardAction(query: String) -> Bool {
		OmnibarRanking.matchesImportWizardAction(query: query)
	}

	private func availableBuiltInActions() -> [OmnibarBuiltInAction] {
		var actions: [OmnibarBuiltInAction] = [
			OmnibarBuiltInAction(command: .newFolder, title: "New Folder", symbol: "folder.badge.plus", keywords: ["new", "folder", "create", "group"])
		]
		if let activeItem = state.activeItem, activeItem.kind == .tab {
			let pinTitle = activeItem.section == .pinned ? "Unpin Tab" : "Pin Tab"
			actions.append(OmnibarBuiltInAction(command: .togglePinActiveTab, title: pinTitle, symbol: "pin", keywords: ["pin", "unpin", "tab"]))
		}
		if canPerform(.newSplit) {
			actions.append(OmnibarBuiltInAction(command: .newSplit, title: "Add Split View", symbol: "square.split.2x1", keywords: ["split", "view", "side", "pane", "add"]))
		}
		if canPerform(.toggleSplitOrientation) {
			actions.append(OmnibarBuiltInAction(command: .toggleSplitOrientation, title: "Convert Split View", symbol: "square.split.1x2", keywords: ["convert", "split", "horizontal", "vertical", "orientation"]))
		}
		if canPerform(.duplicateTab) {
			actions.append(OmnibarBuiltInAction(command: .duplicateTab, title: "Duplicate Tab", symbol: "plus.square.on.square", keywords: ["duplicate", "clone", "copy", "tab"]))
		}
		if canPerform(.renameCurrentItem) {
			actions.append(OmnibarBuiltInAction(command: .renameCurrentItem, title: "Rename Current Item", symbol: "pencil", keywords: ["rename", "title", "edit", "tab"]))
		}
		if canPerform(.resetPinnedTab) {
			actions.append(OmnibarBuiltInAction(command: .resetPinnedTab, title: "Reset Pinned Tab", symbol: "arrow.counterclockwise", keywords: ["reset", "pinned", "anchor", "url", "back"]))
		}
		if canPerform(.toggleMuteTab) {
			let isMuted = state.activeItem?.isMuted == true
			actions.append(OmnibarBuiltInAction(
				command: .toggleMuteTab,
				title: isMuted ? "Unmute Tab" : "Mute Tab",
				symbol: isMuted ? "speaker.wave.2" : "speaker.slash",
				keywords: ["mute", "unmute", "audio", "sound", "silence"]
			))
		}
		if canPerform(.clearTodayTabs) {
			actions.append(OmnibarBuiltInAction(command: .clearTodayTabs, title: "Clear Today Tabs", symbol: "trash", keywords: ["clear", "today", "tabs", "archive"]))
		}
		if canPerform(.capturePortion) {
			actions.append(OmnibarBuiltInAction(command: .capturePortion, title: "Capture Portion of Page", symbol: "camera.viewfinder", keywords: ["capture", "screenshot", "portion", "snap"]))
		}
		if canPerform(.captureFullPage) {
			actions.append(OmnibarBuiltInAction(command: .captureFullPage, title: "Capture Full Page", symbol: "camera", keywords: ["capture", "screenshot", "full", "page"]))
		}
		if canPerform(.savePage) {
			actions.append(OmnibarBuiltInAction(command: .savePage, title: "Save Page As…", symbol: "square.and.arrow.down", keywords: ["save", "page", "download", "html", "mhtml"]))
		}
		if canPerform(.expandAllFolders) {
			actions.append(OmnibarBuiltInAction(command: .expandAllFolders, title: "Expand All Folders", symbol: "chevron.down.circle", keywords: ["expand", "all", "folders", "open"]))
		}
		if canPerform(.collapseAllFolders) {
			actions.append(OmnibarBuiltInAction(command: .collapseAllFolders, title: "Collapse All Folders", symbol: "chevron.right.circle", keywords: ["collapse", "all", "folders", "close"]))
		}
		actions.append(OmnibarBuiltInAction(command: .openSettings, title: "Open Settings…", symbol: "gearshape", keywords: ["settings", "preferences", "options"]))
		actions.append(OmnibarBuiltInAction(command: .openAirTrafficControl, title: "Air Traffic Control…", symbol: "arrow.triangle.branch", keywords: ["air", "traffic", "control", "links", "routes"]))
		actions.append(OmnibarBuiltInAction(command: .openShortcutsSettings, title: "Keyboard Shortcuts…", symbol: "keyboard", keywords: ["shortcuts", "keyboard", "hotkeys", "keybindings"]))
		if state.activeSpace != nil {
			actions.append(OmnibarBuiltInAction(command: .editActiveSpaceTheme, title: "Edit Theme…", symbol: "paintpalette", keywords: ["theme", "color", "appearance", "space"]))
		}
		actions.append(OmnibarBuiltInAction(command: .manageExtensions, title: "Manage Extensions…", symbol: "puzzlepiece.extension", keywords: ["extensions", "addons", "manage", "plugins"]))
		actions.append(OmnibarBuiltInAction(command: .openLibrary, title: "Open Library", symbol: "archivebox", keywords: ["open", "library", "media", "downloads", "archive"]))
		actions.append(OmnibarBuiltInAction(command: .openImportWizard, title: "Import from Browser…", symbol: "arrow.down.circle", keywords: ["import", "browser", "bookmarks", "migrate"]))
		actions.append(OmnibarBuiltInAction(command: .revealDataDirectory, title: "Reveal RiArc Data", symbol: "folder", keywords: ["reveal", "data", "finder", "profile", "storage"]))
		actions.append(OmnibarBuiltInAction(command: .toggleSidebar, title: "Toggle Sidebar", symbol: "sidebar.left", keywords: ["toggle", "sidebar", "hide", "show"]))
		return actions
	}

	private func makeOmnibarBuildContext() -> OmnibarBuildContext {
		let sel = omnibarController.selectionContext(
			selectedIndex: activeOmnibarSelectedSuggestion,
			hasExplicitSelection: activeOmnibarHasExplicitSelection
		)
		let extensionNames = Dictionary(
			extensionsController.viewState.extensions.map { ($0.id, $0.displayMenuName) },
			uniquingKeysWith: { first, _ in first }
		)
		return OmnibarBuildContext(
			surface: activeOmnibarSurface,
			queryText: omnibarController.lastQueryText,
			activeItem: state.activeItem,
			activeSpace: state.activeSpace,
			activeProfileID: state.activeProfile?.id,
			activeSplitMembers: state.activeSplitGroup != nil ? state.activeSplitMembers : [],
			spaces: state.snapshot.spaces,
			items: state.snapshot.items,
			liveItemIDs: state.tabRuntime.liveItemIDs,
			extensionNamesByID: extensionNames,
			builtInActions: availableBuiltInActions(),
			archiveMatches: omnibarController.currentArchiveMatches,
			selectedKey: sel.selectedKey,
			selectedArchiveID: sel.selectedArchiveID
		)
	}

	private func applyBuiltOmnibarResults(_ built: OmnibarBuiltResults) {
		updateActiveOmnibarSuggestions(
			built.suggestions,
			selectedIndex: built.selectedIndex,
			preserveExplicitSelection: built.preserveExplicitSelection
		)
		resolveFavicons(for: built.suggestions)
	}

	func commandBarChanged(_ text: String, cursorUTF8: Int) {
		let (action, status) = omnibarController.beginQuery(
			text: text,
			cursorUTF8: cursorUTF8,
			omnibarHandle: state.activeOmnibarHandle,
			activeTabHandle: state.activeAttachedHandle,
			isProfileReady: state.isActiveProfileReady,
			activeURL: state.activeItem?.effectiveURL,
			archiveSearch: { searchArchives(query: $0, limit: $1) },
			makeContext: { makeOmnibarBuildContext() }
		)
		switch action {
		case .present(let built):
			applyBuiltOmnibarResults(built)
		case .markPending:
			if state.isActiveProfileReady && state.activeOmnibarHandle != nil {
				markActiveOmnibarPending()
			} else {
				updateActiveOmnibarSuggestions([], selectedIndex: 0, preserveExplicitSelection: false)
				markActiveOmnibarPending()
			}
		}
		if let status {
			report(status, operation: "query omnibar")
		}
	}

	private func navigateToConfiguredURL(
		_ targetURL: String,
		title: String,
		newTab: Bool,
		in activeSpace: SpaceRecord
	) {
		if state.isProfileReady(activeSpace.profileID),
		   let profileHandle = state.profileRuntime.handle(forProfileID: activeSpace.profileID) {
			let createNewTab = newTab || state.activeAttachedHandle == nil
			if createNewTab {
				var handle: ri_handle = 0
				let status = targetURL.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
				report(status, operation: "create fallback navigation tab")
				guard status == RI_OK, handle != 0 else { return }
				_ = insertTodayTab(
					handle: handle, profileID: activeSpace.profileID, sourceItem: nil,
					url: targetURL, title: title, insertAtTopByDefault: true, inBackground: false
				)
			} else if let attached = state.activeAttachedHandle {
				let status = targetURL.withCString { api.pointee.tab_navigate?(attached, $0) ?? RI_FAILED }
				report(status, operation: "navigate fallback URL")
				guard status == RI_OK else { return }
				state.tabRuntime.setProvisionalURL(targetURL, forHandle: attached)
			}
			commandBarDismiss()
		} else {
			state.profileRuntime.mutateSession(activeSpace.profileID) { $0.pendingOpenURLs.append(targetURL) }
			openProfileIfNeeded(activeSpace.profileID)
			commandBarDismiss()
		}
	}

	func commandBarSubmit(_ text: String, newTab: Bool) {
		commandBarSubmit(text, newTab: newTab, disposition: .defaultAction)
	}

	func commandBarSubmit(_ text: String, newTab: Bool, disposition: CommandBarSubmitDisposition) {
		guard let activeSpace = state.activeSpace else { return }
		let omnibarHandle = state.profileRuntime.omnibarHandle(forProfileID: activeSpace.profileID)
		let decision = omnibarController.resolveSubmission(
			text: text,
			newTab: newTab,
			disposition: disposition,
			canOpenInSplit: canPerform(.newSplit),
			siteSearch: activeOmnibarModel.activeSiteSearch,
			selectedIndex: activeOmnibarSelectedSuggestion,
			hasExplicitSelection: activeOmnibarHasExplicitSelection,
			didRejectInlineCompletion: activeOmnibarModel.didRejectInlineCompletion,
			suppressInlineAutocomplete: activeOmnibarModel.suppressInlineAutocomplete,
			suggestions: activeOmnibarModel.snapshot.suggestions,
			hasOmnibarHandle: omnibarHandle != nil,
			isProfileReady: state.isActiveProfileReady,
			profileID: activeSpace.profileID
		)

		switch decision {
		case .ignore, .waitForOmnibar:
			return
		case .switchToTab(let itemID, let openInSplit):
			commandBarDismiss()
			if openInSplit, let activeID = state.activeItem?.id, activeID != itemID {
				addItemToSplit(itemID, with: activeID)
			} else {
				activateItem(itemID)
			}
		case .performAction(let command):
			commandBarDismiss()
			perform(command)
		case .restoreArchive(let archiveID):
			_ = restoreArchivedTab(archiveID)
			commandBarDismiss()
		case .acceptOmnibarCandidate(let generation, let candidateID, let candidateURL, let candidateTitle, let effectiveNewTab, let isExtensionOmnibox):
			guard let omnibarHandle else { return }
			var handle: ri_handle = 0
			let createNewTab = effectiveNewTab || state.activeAttachedHandle == nil
			let target: ri_handle = createNewTab ? 0 : (state.activeAttachedHandle ?? 0)
			let status = api.pointee.omnibar_accept?(omnibarHandle, generation, candidateID, target, &handle) ?? RI_UNSUPPORTED
			report(status, operation: "accept omnibar candidate")
			guard status == RI_OK else { return }
			let resolvedHandle = handle != 0 ? handle : target
			if createNewTab {
				_ = insertTodayTab(
					handle: resolvedHandle, profileID: activeSpace.profileID, sourceItem: nil,
					url: isExtensionOmnibox ? nil : (candidateURL.isEmpty ? nil : candidateURL),
					title: candidateTitle, insertAtTopByDefault: true, inBackground: false
				)
			} else if !isExtensionOmnibox && !candidateURL.isEmpty {
				state.tabRuntime.setProvisionalURL(candidateURL, forHandle: resolvedHandle)
			}
			commandBarDismiss()
		case .navigateURL(let url, let title, let effectiveNewTab, let openInSplit):
			if openInSplit, let created = createNewSplitPane(),
			   let handle = state.tabRuntime.handle(forItemID: created.id) {
				_ = url.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED }
				state.tabRuntime.setProvisionalURL(url, forHandle: handle)
				commandBarDismiss()
				return
			}
			navigateToConfiguredURL(url, title: title, newTab: effectiveNewTab, in: activeSpace)
		}
	}

	func commandBarDismiss() {
		omnibarController.cancelQuery(omnibarHandle: state.activeOmnibarHandle)
		layout.commandBar.model.reset()
		layout.inlineURLBar.model.reset()
		layout.commandBarTargetPaneItemID = nil
		layout.stage.setEditingURLPane(nil)
		layout.commandBar.isHidden = true
		layout.inlineURLBar.isHidden = true
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
		refresh()
	}

	func receiveCompletion(_ snapshot: ri_omnibar_snapshot) {
		var copy = snapshot
		withUnsafePointer(to: &copy) { receiveCompletion($0) }
	}

	func receiveCompletion(_ snapshotPtr: UnsafePointer<ri_omnibar_snapshot>) {
		let outcome = omnibarController.receiveCompletion(
			snapshotPtr,
			activeOmnibarHandle: state.activeOmnibarHandle,
			isAnyOmnibarOpen: isAnyOmnibarOpen,
			activeURL: state.activeItem?.effectiveURL,
			makeContext: { makeOmnibarBuildContext() }
		)
		switch outcome {
		case .ignoredStale:
			return
		case .markPending:
			markActiveOmnibarPending()
		case .present(let results, let autoSubmitNewTab):
			if let results {
				applyBuiltOmnibarResults(results)
			}
			if let autoSubmitNewTab {
				commandBarSubmit(activeOmnibarQueryText, newTab: autoSubmitNewTab)
			}
		}
	}

	private func resolveFavicons(for suggestions: [CommandBarSuggestion]) {
		let expectedQueryID = queryID
		let expectedProfileID = state.activeProfile?.id
		let expectedSurface = activeOmnibarSurface
		let expectedPresentationID = activeOmnibarModel.presentationID
		let trimmedQuery = lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
		let initialActiveURLQuery = OmnibarRanking.isInitialActiveURLQuery(
			trimmedQuery, activeURL: state.activeItem?.effectiveURL
		)
		let normalizedActiveURL = state.activeItem?.effectiveURL.flatMap { FaviconStore.canonicalURL($0) }

		var splitMemberByFavKey: [String: SidebarItemRecord] = [:]
		for member in state.activeSplitMembers {
			let key = member.effectiveURL.flatMap { FaviconStore.canonicalURL($0) } ?? "tab:\(member.id.uuidString)"
			splitMemberByFavKey[key] = member
		}

		func deliverFavicon(_ image: NSImage, for key: String) {
			switch expectedSurface {
			case .commandBar:
				if !layout.commandBar.isHidden { layout.commandBar.setFavicon(image, for: key) }
			case .inlineURLBar:
				if !layout.inlineURLBar.isHidden { layout.inlineURLBar.setFavicon(image, for: key) }
			}
		}

		func resolveKey(_ key: String, lookupURL: String?, itemID: UUID?) {
			if key.hasPrefix(SidebarInlineURLBarView.focusSpaceKeyPrefix) { return }
			if key.hasPrefix("ext:") {
				let extID = String(key.dropFirst(4))
				if let extImage = extensionsController.viewState.iconImage(forExtensionID: extID) {
					deliverFavicon(extImage, for: key)
				}
				return
			}
			let preferredStore: FaviconStore?
			if let itemID {
				if let inMemory = state.tabRuntime.runtime(forItemID: itemID)?.liveFavicon {
					deliverFavicon(inMemory, for: key)
					return
				}
				preferredStore = state.item(for: itemID).flatMap { state.profileRuntime.faviconStore(forProfileID: $0.profileID) }
			} else {
				preferredStore = state.activeFaviconStore
			}
			guard let favicons = preferredStore, let targetURL = lookupURL, !targetURL.isEmpty else { return }
			if let image = favicons.image(forPageURL: targetURL, allowOriginFallback: true) {
				deliverFavicon(image, for: key)
				return
			}
			favicons.requestImage(forPageURL: targetURL, allowOriginFallback: true) { [weak self] image in
				guard let self, let image,
				      self.isAnyOmnibarOpen,
				      self.activeOmnibarSurface == expectedSurface,
				      self.activeOmnibarModel.presentationID == expectedPresentationID,
				      self.queryID == expectedQueryID,
				      self.state.activeProfile?.id == expectedProfileID else { return }
				deliverFavicon(image, for: key)
			}
		}

		for (index, suggestion) in suggestions.enumerated() {
			var entryItemID: UUID?
			var lookupURL = suggestion.faviconKey
			if commandBarEntries.indices.contains(index),
			   case .switchToTab(let itemID, _, let itemURL) = commandBarEntries[index] {
				entryItemID = itemID
				lookupURL = FaviconStore.canonicalURL(itemURL)
			} else if index == 0, initialActiveURLQuery,
			          let activeItem = state.activeItem,
			          let normalizedActiveURL,
			          suggestion.faviconKey == normalizedActiveURL {
				entryItemID = activeItem.id
				lookupURL = normalizedActiveURL
			}
			if let key = suggestion.faviconKey {
				resolveKey(key, lookupURL: lookupURL, itemID: entryItemID)
			}
			if let splitPanes = suggestion.splitPanes {
				for pane in splitPanes {
					guard let paneKey = pane.faviconKey else { continue }
					let member = splitMemberByFavKey[paneKey]
					let paneLookupURL = member?.effectiveURL.flatMap { FaviconStore.canonicalURL($0) } ?? paneKey
					resolveKey(paneKey, lookupURL: paneLookupURL, itemID: member?.id)
				}
			}
		}
	}
}
