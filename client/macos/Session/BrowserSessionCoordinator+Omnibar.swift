import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Command Bar & Inline URL Bar

	var isAnyOmnibarOpen: Bool {
		!layout.commandBar.isHidden || !layout.inlineURLBar.isHidden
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
		pendingSubmit = nil
		omnibarResultsDone = false
		snapshotGeneration = 0
		presentedQueryID = nil
		lastCommandBarQueryText = ""
		commandBarEntries = []
		commandBarEntryKeys = []
		currentArchiveMatches = []
		if resetModel {
			layout.commandBar.model.reset()
			layout.inlineURLBar.model.reset()
		}
	}

	private func isInitialActiveURLQuery(_ trimmed: String) -> Bool {
		guard !trimmed.isEmpty,
		      let activeURL = state.activeItem?.effectiveURL,
		      !SidebarHeaderView.isBlankOrEmptyURL(activeURL) else {
			return false
		}
		if trimmed == activeURL {
			return true
		}
		if let queryCanonical = FaviconStore.canonicalURL(trimmed),
		   let activeCanonical = FaviconStore.canonicalURL(activeURL) {
			return queryCanonical == activeCanonical
		}
		return false
	}

	private func shouldSkipDuplicateSearchCandidate(
		contents: String,
		seenURLs: Set<String>,
		normalizedActiveURL: String?
	) -> Bool {
		let trimmedContents = contents.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedContents.isEmpty else { return false }
		if let normalizedContents = FaviconStore.canonicalURL(trimmedContents) {
			if seenURLs.contains(normalizedContents) {
				return true
			}
			if let normalizedActiveURL, normalizedContents == normalizedActiveURL {
				return true
			}
		}
		return false
	}

	private struct RankedTabCandidate {
		let item: SidebarItemRecord
		let spaceName: String?
		let isLive: Bool
		let recencyDate: Date
		let matchTier: Int
	}

	private func rankedTabCandidates(matching query: String?) -> [RankedTabCandidate] {
		let activeItemID = state.activeItem?.id
		let activeSpaceID = state.activeSpace?.id
		let activeProfileID = state.activeSpace?.profileID
		let spacesByID = Dictionary(uniqueKeysWithValues: state.snapshot.spaces.map { ($0.id, $0) })
		var firstSpaceNameByProfileID: [UUID: String] = [:]
		for space in state.snapshot.spaces.sorted(by: { $0.sortOrder < $1.sortOrder }) {
			if firstSpaceNameByProfileID[space.profileID] == nil {
				firstSpaceNameByProfileID[space.profileID] = space.name
			}
		}

		let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let queryTokens: [String] = normalizedQuery.map {
			$0.split(whereSeparator: \.isWhitespace).map(String.init)
		} ?? []

		var candidates: [RankedTabCandidate] = []
		for item in state.snapshot.items where item.kind == .tab && item.id != activeItemID {
			let spaceName: String?
			if item.section == .favorite {
				if item.profileID == activeProfileID {
					spaceName = nil
				} else {
					spaceName = firstSpaceNameByProfileID[item.profileID]
				}
			} else if item.spaceID == activeSpaceID {
				spaceName = nil
			} else if let sid = item.spaceID, let space = spacesByID[sid] {
				spaceName = space.name
			} else {
				continue
			}

			let urlString = item.effectiveURL ?? ""
			var matchTier = 0
			if let lowerQuery = normalizedQuery, !queryTokens.isEmpty {
				let titleLower = item.displayTitle.lowercased()
				let rawTitleLower = item.title.lowercased()
				let parsedURL = URLComponents(string: urlString)
				let hostLower = (parsedURL?.host ?? URL(string: urlString)?.host ?? "").lowercased()
				let bareHost = hostLower.hasPrefix("www.") ? String(hostLower.dropFirst(4)) : hostLower
				let hostWithoutTLD: String
				if let lastDot = bareHost.lastIndex(of: "."), lastDot > bareHost.startIndex {
					hostWithoutTLD = String(bareHost[..<lastDot])
				} else {
					hostWithoutTLD = bareHost
				}
				let pathLower = (parsedURL?.path ?? URL(string: urlString)?.path ?? "").lowercased()
				let schemelessURL: String
				if !bareHost.isEmpty {
					schemelessURL = bareHost + pathLower
				} else if let schemeRange = urlString.range(of: "://") {
					schemelessURL = String(urlString[schemeRange.upperBound...]).lowercased()
				} else {
					schemelessURL = urlString.lowercased()
				}
				let wordSearchableURL = (hostWithoutTLD.isEmpty ? schemelessURL : hostWithoutTLD + pathLower)

				func normalizedURLToken(_ token: String) -> String? {
					if let schemeRange = token.range(of: "://") {
						let afterScheme = String(token[schemeRange.upperBound...])
						let stripped = afterScheme.hasPrefix("www.") ? String(afterScheme.dropFirst(4)) : afterScheme
						return stripped.isEmpty ? nil : stripped
					}
					let stripped = token.hasPrefix("www.") ? String(token.dropFirst(4)) : token
					return stripped.isEmpty ? nil : stripped
				}

				let allTokensMatch = queryTokens.allSatisfy { token in
					if titleLower.contains(token) || rawTitleLower.contains(token) {
						return true
					}
					if token.contains(".") || token.contains("/") {
						guard let normalizedToken = normalizedURLToken(token) else { return false }
						return schemelessURL.contains(normalizedToken)
					}
					return wordSearchableURL.contains(token)
				}
				guard allTokensMatch else { continue }

				let normalizedQueryForURL = normalizedURLToken(lowerQuery) ?? lowerQuery
				let hostContainsQuery = (lowerQuery.contains(".") || lowerQuery.contains("/"))
					? (bareHost.contains(normalizedQueryForURL) || schemelessURL.contains(normalizedQueryForURL))
					: hostWithoutTLD.contains(lowerQuery)
				if titleLower.hasPrefix(lowerQuery)
					|| bareHost.hasPrefix(normalizedQueryForURL)
					|| hostLower.hasPrefix(normalizedQueryForURL)
					|| schemelessURL.hasPrefix(normalizedQueryForURL) {
					matchTier = 3
				} else if titleLower.contains(" " + lowerQuery) || hostContainsQuery {
					matchTier = 2
				} else {
					matchTier = 1
				}
			}

			candidates.append(
				RankedTabCandidate(
					item: item,
					spaceName: spaceName,
					isLive: state.tabHandles[item.id] != nil,
					recencyDate: item.lastActiveAt ?? item.createdAt,
					matchTier: matchTier
				)
			)
		}

		return candidates.sorted { lhs, rhs in
			if lhs.matchTier != rhs.matchTier {
				return lhs.matchTier > rhs.matchTier
			}
			if lhs.recencyDate != rhs.recencyDate {
				return lhs.recencyDate > rhs.recencyDate
			}
			if lhs.isLive != rhs.isLive {
				return lhs.isLive
			}
			let lhsActiveSpace = (lhs.spaceName == nil)
			let rhsActiveSpace = (rhs.spaceName == nil)
			if lhsActiveSpace != rhsActiveSpace {
				return lhsActiveSpace
			}
			return WorkspaceSessionState.sortComparator(lhs.item, rhs.item)
		}
	}

	func commandBarChanged(_ text: String, cursorUTF8: Int) {
		clearCommandBarState(resetModel: false)
		queryID += 1
		lastCommandBarQueryText = text

		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let hasLiveOmnibar = state.isActiveProfileReady && state.activeOmnibarHandle != nil
		if trimmed.isEmpty {
			presentZeroQueryEntries()
		} else if isInitialActiveURLQuery(trimmed) {
			presentActiveURLZeroQueryEntries(omnibarCandidates: [])
		} else {
			currentArchiveMatches = searchArchives(query: trimmed, limit: 4)
			if hasLiveOmnibar {
				// Preserve previous visible suggestions until Chromium responds so
				// keystrokes never collapse the panel to an intermediate archive-only list.
				markActiveOmnibarPending()
			} else {
				presentCommandBarEntries(omnibarCandidates: [], omnibarDone: true)
			}
		}

		guard hasLiveOmnibar, let omnibar = state.activeOmnibarHandle else { return }
		let status = text.withCString {
			api.pointee.omnibar_query?(omnibar, queryID, $0, cursorUTF8, state.activeAttachedHandle ?? 0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "query omnibar")
	}

	static func fallbackNavigationURL(for input: String) -> String? {
		let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let components = URLComponents(string: trimmed),
		   let scheme = components.scheme?.lowercased(),
		   ["http", "https", "file", "about", "chrome", "data"].contains(scheme) {
			return trimmed
		}
		if !trimmed.contains(where: \.isWhitespace) {
			let lower = trimmed.lowercased()
			if lower == "localhost" || lower.hasPrefix("localhost:") {
				return "http://" + trimmed
			}
			if trimmed.contains("."),
			   let url = URL(string: "https://" + trimmed),
			   let host = url.host,
			   !host.isEmpty {
				return url.absoluteString
			}
		}
		var search = URLComponents(string: "https://www.google.com/search")
		search?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
		return search?.url?.absoluteString
	}

	func commandBarSubmit(_ text: String, newTab: Bool) {
		guard let activeSpace = state.activeSpace else { return }
		let selected = activeOmnibarSelectedSuggestion
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let hasOmnibarHandle = state.omnibarHandles[activeSpace.profileID] != nil
		if trimmed.isEmpty && !commandBarEntries.indices.contains(selected) {
			return
		}
		let hasReadyEntry = presentedQueryID == queryID
			&& commandBarEntries.indices.contains(selected)
			&& (omnibarResultsDone || activeOmnibarHasExplicitSelection || !hasOmnibarHandle)

		if hasReadyEntry {
			switch commandBarEntries[selected] {
			case .switchToTab(let itemID, _, _):
				commandBarDismiss()
				activateItem(itemID)
				return
			case .action(let command, _):
				commandBarDismiss()
				perform(command)
				return
			case .archive(let archiveID, _, _):
				_ = restoreArchivedTab(archiveID)
				commandBarDismiss()
				return
			case .omnibar(let candidate, let candidateURL, let candidateTitle):
				guard state.isActiveProfileReady,
				      let omnibar = state.omnibarHandles[activeSpace.profileID] else { break }
				var handle: ri_handle = 0
				let createNewTab = newTab || state.activeAttachedHandle == nil
				let target: ri_handle = createNewTab ? 0 : (state.activeAttachedHandle ?? 0)
				let status = api.pointee.omnibar_accept?(omnibar, snapshotGeneration, candidate, target, &handle) ?? RI_UNSUPPORTED
				report(status, operation: "accept omnibar candidate")
				guard status == RI_OK else { return }

				let resolvedHandle = handle != 0 ? handle : target
				if createNewTab {
					insertTodayTab(
						handle: resolvedHandle,
						profileID: activeSpace.profileID,
						sourceItem: nil,
						url: candidateURL.isEmpty ? nil : candidateURL,
						title: candidateTitle.isEmpty ? text : candidateTitle,
						insertAtTopByDefault: true,
						inBackground: false
					)
				} else if !candidateURL.isEmpty {
					state.pendingNavigations[resolvedHandle] = candidateURL
				}
				commandBarDismiss()
				return
			}
		}

		if hasOmnibarHandle && state.isActiveProfileReady {
			pendingSubmit = newTab
			return
		}

		guard let fallbackURL = Self.fallbackNavigationURL(for: trimmed) else { return }
		if state.isProfileReady(activeSpace.profileID),
		   let profileHandle = state.profileHandles[activeSpace.profileID] {
			let createNewTab = newTab || state.activeAttachedHandle == nil
			if createNewTab {
				var handle: ri_handle = 0
				let status = fallbackURL.withCString { api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
				report(status, operation: "create fallback navigation tab")
				guard status == RI_OK, handle != 0 else { return }
				insertTodayTab(
					handle: handle,
					profileID: activeSpace.profileID,
					sourceItem: nil,
					url: fallbackURL,
					title: trimmed,
					insertAtTopByDefault: true,
					inBackground: false
				)
			} else if let attached = state.activeAttachedHandle {
				let status = fallbackURL.withCString { api.pointee.tab_navigate?(attached, $0) ?? RI_FAILED }
				report(status, operation: "navigate fallback URL")
				guard status == RI_OK else { return }
				state.pendingNavigations[attached] = fallbackURL
			}
			commandBarDismiss()
		} else {
			state.pendingOpenURLs[activeSpace.profileID, default: []].append(fallbackURL)
			openProfileIfNeeded(activeSpace.profileID)
			commandBarDismiss()
		}
	}

	func commandBarDismiss() {
		clearCommandBarState()
		queryID += 1
		if let omnibar = state.activeOmnibarHandle {
			_ = api.pointee.omnibar_cancel?(omnibar)
		}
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
		guard snapshot.session == state.activeOmnibarHandle,
		      snapshot.request_id == queryID,
		      snapshot.generation > snapshotGeneration,
		      isAnyOmnibarOpen else { return }
		snapshotGeneration = snapshot.generation
		let candidates = snapshot.candidates.map { Array(UnsafeBufferPointer(start: $0, count: snapshot.count)) } ?? []
		let trimmedQuery = lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmedQuery.isEmpty {
			omnibarResultsDone = true
			if !candidates.isEmpty {
				presentZeroQueryEntries(omnibarCandidates: candidates)
			}
			if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
				pendingSubmit = nil
				commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
			} else if snapshot.done != 0 && commandBarEntries.isEmpty {
				pendingSubmit = nil
			}
			return
		}
		if isInitialActiveURLQuery(trimmedQuery) {
			omnibarResultsDone = true
			presentActiveURLZeroQueryEntries(omnibarCandidates: candidates)
			if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
				pendingSubmit = nil
				commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
			} else if snapshot.done != 0 && commandBarEntries.isEmpty {
				pendingSubmit = nil
			}
			return
		}
		if candidates.isEmpty && snapshot.done == 0 {
			markActiveOmnibarPending()
			return
		}
		omnibarResultsDone = true
		presentCommandBarEntries(omnibarCandidates: candidates, omnibarDone: snapshot.done != 0)
		if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
			pendingSubmit = nil
			commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
		} else if snapshot.done != 0 && commandBarEntries.isEmpty {
			pendingSubmit = nil
		}
	}

	private func presentActiveURLZeroQueryEntries(omnibarCandidates: [ri_omnibar_candidate] = []) {
		let previousIndex = activeOmnibarSelectedSuggestion
		let hadExplicitSelection = presentedQueryID == queryID && activeOmnibarHasExplicitSelection
		let selectedKey = hadExplicitSelection && commandBarEntryKeys.indices.contains(previousIndex)
			? commandBarEntryKeys[previousIndex]
			: nil

		var entries: [CommandBarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var includedItemIDs = Set<UUID>()
		var seenURLs = Set<String>()

		let activeItem = state.activeItem
		let activeURL = activeItem?.effectiveURL ?? ""
		let normalizedActiveURL = FaviconStore.canonicalURL(activeURL)

		// 1. Row 0: the active page (or active Split View group) itself, never showing Switch to Tab.
		if let activeItem {
			let splitMembers = state.activeSplitGroup != nil ? state.activeSplitMembers : []
			let isSplitView = splitMembers.count >= 2
			let splitSummaries: [CommandBarSplitPaneSummary]? = isSplitView ? splitMembers.map { member in
				let memberURL = member.effectiveURL ?? ""
				let memberFavKey = FaviconStore.canonicalURL(memberURL) ?? "tab:\(member.id.uuidString)"
				return CommandBarSplitPaneSummary(title: member.displayTitle, faviconKey: memberFavKey)
			} : nil

			if isSplitView {
				for member in splitMembers {
					includedItemIDs.insert(member.id)
					if let memberURL = member.effectiveURL, let memberCanonical = FaviconStore.canonicalURL(memberURL) {
						seenURLs.insert(memberCanonical)
					}
				}
			} else {
				includedItemIDs.insert(activeItem.id)
				if let normalizedActiveURL {
					seenURLs.insert(normalizedActiveURL)
				}
			}

			let favKey = normalizedActiveURL ?? "tab:\(activeItem.id.uuidString)"
			let combinedSplitTitle = splitSummaries.map { $0.map(\.title).joined(separator: " | ") }
			if let matched = omnibarCandidates.first(where: { candidate in
				guard candidate.is_search == 0,
				      let raw = candidate.url.map({ String(cString: $0) }),
				      let candidateCanonical = FaviconStore.canonicalURL(raw),
				      let normalizedActiveURL else {
					return false
				}
				return candidateCanonical == normalizedActiveURL
			}) {
				let address = matched.url.map { String(cString: $0) } ?? activeURL
				let desc = matched.description.map { String(cString: $0) } ?? ""
				let singleTitle = activeItem.displayTitle.isEmpty ? (desc.isEmpty ? address : desc) : activeItem.displayTitle
				let title = combinedSplitTitle ?? singleTitle
				let fillIntoEdit = matched.fill_into_edit.map { String(cString: $0) } ?? address
				entries.append(.omnibar(candidateID: matched.candidate_id, url: address, title: title))
				keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
				suggestions.append(
					CommandBarSuggestion(
						title: title,
						detail: "",
						kind: .web,
						faviconKey: favKey,
						fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
						splitPanes: splitSummaries
					)
				)
			} else {
				let title = combinedSplitTitle ?? activeItem.displayTitle
				entries.append(.switchToTab(itemID: activeItem.id, title: title, url: activeURL))
				keys.append("switch\n" + activeItem.id.uuidString)
				suggestions.append(
					CommandBarSuggestion(
						title: title,
						detail: "",
						kind: .web,
						faviconKey: favKey,
						splitPanes: splitSummaries
					)
				)
			}
		}

		func appendTabEntry(_ candidate: RankedTabCandidate) {
			let item = candidate.item
			guard entries.count < 6, includedItemIDs.insert(item.id).inserted else { return }
			let url = item.effectiveURL ?? ""
			if let normalized = FaviconStore.canonicalURL(url) {
				if seenURLs.contains(normalized) { return }
				seenURLs.insert(normalized)
			}
			let title = item.displayTitle
			let host = URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? ""
			let favKey = FaviconStore.canonicalURL(url) ?? "tab:\(item.id.uuidString)"
			entries.append(.switchToTab(itemID: item.id, title: title, url: url))
			keys.append("switch\n" + item.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: host,
					kind: .switchToTab(spaceName: candidate.spaceName),
					faviconKey: favKey
				)
			)
		}

		// 2. Globally most-recent tabs across all Spaces.
		for candidate in rankedTabCandidates(matching: nil) where entries.count < 5 {
			appendTabEntry(candidate)
		}

		// 3. Non-duplicate web omnibar candidates (skipping SEARCH_WHAT_YOU_TYPED duplicating the URL).
		for candidate in omnibarCandidates where entries.count < 6 {
			let address = candidate.url.map { String(cString: $0) } ?? ""
			let contents = candidate.contents.map { String(cString: $0) } ?? ""
			let description = candidate.description.map { String(cString: $0) } ?? ""
			let isSearch = candidate.is_search != 0
			if isSearch {
				if shouldSkipDuplicateSearchCandidate(
					contents: contents,
					seenURLs: seenURLs,
					normalizedActiveURL: normalizedActiveURL
				) {
					continue
				}
			} else if let normalized = FaviconStore.canonicalURL(address) {
				if seenURLs.contains(normalized) { continue }
				seenURLs.insert(normalized)
			}
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fill_into_edit.map { String(cString: $0) } ?? ""
			entries.append(.omnibar(candidateID: candidate.candidate_id, url: address, title: title))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (URL(string: address)?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					usesClockFallbackIcon: !isSearch
				)
			)
		}

		let matchedSelectedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
		let selectedIndex = matchedSelectedIndex ?? 0
		commandBarEntries = entries
		commandBarEntryKeys = keys
		presentedQueryID = queryID
		omnibarResultsDone = true
		updateActiveOmnibarSuggestions(
			suggestions,
			selectedIndex: selectedIndex,
			preserveExplicitSelection: matchedSelectedIndex != nil
		)
		resolveFavicons(for: suggestions)
	}

	private func presentZeroQueryEntries(omnibarCandidates: [ri_omnibar_candidate] = []) {
		let previousIndex = activeOmnibarSelectedSuggestion
		let hadExplicitSelection = presentedQueryID == queryID && activeOmnibarHasExplicitSelection
		let selectedKey = hadExplicitSelection && commandBarEntryKeys.indices.contains(previousIndex)
			? commandBarEntryKeys[previousIndex]
			: nil

		var entries: [CommandBarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var includedItemIDs = Set<UUID>()
		var seenURLs = Set<String>()

		func appendTabEntry(_ candidate: RankedTabCandidate) {
			let item = candidate.item
			guard includedItemIDs.insert(item.id).inserted else { return }
			let url = item.effectiveURL ?? ""
			if let normalized = FaviconStore.canonicalURL(url) {
				seenURLs.insert(normalized)
			}
			let title = item.displayTitle
			let host = URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? ""
			let favKey = FaviconStore.canonicalURL(url) ?? "tab:\(item.id.uuidString)"
			entries.append(.switchToTab(itemID: item.id, title: title, url: url))
			keys.append("switch\n" + item.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: host,
					kind: .switchToTab(spaceName: candidate.spaceName),
					faviconKey: favKey
				)
			)
		}

		// 1. Globally most-recent tabs across all Spaces (excluding active tab).
		for candidate in rankedTabCandidates(matching: nil).prefix(4) {
			appendTabEntry(candidate)
		}

		// 2. Built-in Arc actions.
		var builtInActions: [(command: BrowserCommand, title: String, symbol: String)] = [
			(.newFolder, "New Folder", "folder.badge.plus")
		]
		if let activeItem = state.activeItem, activeItem.kind == .tab {
			let pinTitle = activeItem.section == .pinned ? "Unpin Tab" : "Pin Tab"
			builtInActions.append((.togglePinActiveTab, pinTitle, "pin"))
		}
		if canPerform(.clearTodayTabs) {
			builtInActions.append((.clearTodayTabs, "Clear Today Tabs", "trash"))
		}
		builtInActions.append((.openLibrary, "Open Library", "archivebox"))
		builtInActions.append((.toggleSidebar, "Toggle Sidebar", "sidebar.left"))

		for action in builtInActions {
			entries.append(.action(command: action.command, title: action.title))
			keys.append("action\n" + action.title)
			suggestions.append(
				CommandBarSuggestion(
					title: action.title,
					detail: "",
					kind: .action(symbol: action.symbol),
					faviconKey: nil
				)
			)
		}

		// 3. Optional trailing omnibar candidates up to 8 total rows.
		for candidate in omnibarCandidates {
			guard entries.count < 8 else { break }
			let address = candidate.url.map { String(cString: $0) } ?? ""
			let contents = candidate.contents.map { String(cString: $0) } ?? ""
			let description = candidate.description.map { String(cString: $0) } ?? ""
			let isSearch = candidate.is_search != 0
			if !isSearch, let normalized = FaviconStore.canonicalURL(address), seenURLs.contains(normalized) {
				continue
			}
			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				seenURLs.insert(normalized)
			}
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fill_into_edit.map { String(cString: $0) } ?? ""
			entries.append(.omnibar(candidateID: candidate.candidate_id, url: address, title: title))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (URL(string: address)?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					usesClockFallbackIcon: !isSearch
				)
			)
		}

		let matchedSelectedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
		let selectedIndex = matchedSelectedIndex ?? 0
		commandBarEntries = entries
		commandBarEntryKeys = keys
		presentedQueryID = queryID
		omnibarResultsDone = true
		updateActiveOmnibarSuggestions(
			suggestions,
			selectedIndex: selectedIndex,
			preserveExplicitSelection: matchedSelectedIndex != nil
		)
		resolveFavicons(for: suggestions)
	}

	private func presentCommandBarEntries(omnibarCandidates: [ri_omnibar_candidate], omnibarDone: Bool) {
		let previousIndex = activeOmnibarSelectedSuggestion
		let hadExplicitSelection = presentedQueryID == queryID && activeOmnibarHasExplicitSelection
		let selectedKey = hadExplicitSelection && commandBarEntryKeys.indices.contains(previousIndex)
			? commandBarEntryKeys[previousIndex]
			: nil
		let selectedArchiveID: UUID?
		if hadExplicitSelection,
		   commandBarEntries.indices.contains(previousIndex),
		   case .archive(let archiveID, _, _) = commandBarEntries[previousIndex] {
			selectedArchiveID = archiveID
		} else {
			selectedArchiveID = nil
		}
		let selectedArchive = selectedArchiveID.flatMap { id in
			currentArchiveMatches.first { $0.id == id }
		}

		let maxSuggestions = 6
		let trimmedQuery = lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
		let matchedTabs = trimmedQuery.isEmpty ? [] : rankedTabCandidates(matching: trimmedQuery)

		var entries: [CommandBarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var includedItemIDs = Set<UUID>()
		var seenURLs = Set<String>()
		var seenTabURLs = Set<String>()
		let normalizedActiveURL = state.activeItem?.effectiveURL.flatMap { FaviconStore.canonicalURL($0) }

		func appendOmnibarCandidate(_ candidate: ri_omnibar_candidate, allowDuplicateSearch: Bool) -> Bool {
			let address = candidate.url.map { String(cString: $0) } ?? ""
			let contents = candidate.contents.map { String(cString: $0) } ?? ""
			let description = candidate.description.map { String(cString: $0) } ?? ""
			let isSearch = candidate.is_search != 0
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fill_into_edit.map { String(cString: $0) } ?? ""
			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				if seenURLs.contains(normalized) {
					return false
				}
				seenURLs.insert(normalized)
			} else if isSearch,
			          !allowDuplicateSearch,
			          shouldSkipDuplicateSearchCandidate(
						contents: contents,
						seenURLs: seenURLs,
						normalizedActiveURL: normalizedActiveURL
			          ) {
				return false
			}
			entries.append(.omnibar(candidateID: candidate.candidate_id, url: address, title: title))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			let url = URL(string: address)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (url?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					usesClockFallbackIcon: !isSearch
				)
			)
			return true
		}

		// Keep Chromium's primary typed URL/search candidate at index 0 so Enter
		// always executes what the user typed rather than hijacking into a tab switch.
		let primaryCandidateIndex: Int?
		if !trimmedQuery.isEmpty, !omnibarCandidates.isEmpty {
			let idx = omnibarCandidates.firstIndex(where: { $0.is_default != 0 }) ?? 0
			_ = appendOmnibarCandidate(omnibarCandidates[idx], allowDuplicateSearch: true)
			primaryCandidateIndex = idx
		} else {
			primaryCandidateIndex = nil
		}

		let remainingOmnibarCandidates = omnibarCandidates.enumerated()
			.filter { $0.offset != primaryCandidateIndex }
			.map(\.element)

		let initialTabCap = remainingOmnibarCandidates.isEmpty
			? max(0, maxSuggestions - entries.count)
			: min(matchedTabs.count, 3)

		func appendMatchedTab(_ candidate: RankedTabCandidate, limit: Int) {
			guard entries.count < limit else { return }
			let item = candidate.item
			guard includedItemIDs.insert(item.id).inserted else { return }
			let url = item.effectiveURL ?? ""
			if let normalized = FaviconStore.canonicalURL(url) {
				if seenTabURLs.contains(normalized) { return }
				seenTabURLs.insert(normalized)
				seenURLs.insert(normalized)
			}
			let title = item.displayTitle
			let host = URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? ""
			let favKey = FaviconStore.canonicalURL(url) ?? "tab:\(item.id.uuidString)"
			entries.append(.switchToTab(itemID: item.id, title: title, url: url))
			keys.append("switch\n" + item.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: host,
					kind: .switchToTab(spaceName: candidate.spaceName),
					faviconKey: favKey
				)
			)
		}

		let reservedForArchive = selectedArchive != nil ? 1 : 0
		let tabSlotLimit = min(entries.count + initialTabCap, maxSuggestions - reservedForArchive)
		for candidate in matchedTabs {
			guard entries.count < tabSlotLimit else { break }
			appendMatchedTab(candidate, limit: tabSlotLimit)
		}

		let remainingForOmnibar = max(0, maxSuggestions - entries.count)
		let omnibarPreviewLimit = max(0, remainingForOmnibar - 1)
		let selectedArchiveDuplicatedInPreview: Bool
		if let selectedArchive, let normalized = FaviconStore.canonicalURL(selectedArchive.url) {
			selectedArchiveDuplicatedInPreview = seenURLs.contains(normalized)
				|| remainingOmnibarCandidates.prefix(omnibarPreviewLimit).contains { candidate in
					candidate.is_search == 0
						&& candidate.url.map { FaviconStore.canonicalURL(String(cString: $0)) } == normalized
				}
		} else {
			selectedArchiveDuplicatedInPreview = false
		}
		let omnibarLimit = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview)
			? omnibarPreviewLimit
			: remainingForOmnibar

		var addedOmnibar = 0
		for candidate in remainingOmnibarCandidates {
			guard addedOmnibar < omnibarLimit, entries.count < maxSuggestions else { break }
			if appendOmnibarCandidate(candidate, allowDuplicateSearch: false) {
				addedOmnibar += 1
			}
		}

		// Fill any remaining slots with additional matched tabs before trailing archives.
		let reserveSlotForArchive = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview) ? 1 : 0
		for candidate in matchedTabs where entries.count < maxSuggestions - reserveSlotForArchive {
			appendMatchedTab(candidate, limit: maxSuggestions - reserveSlotForArchive)
		}

		var needsReservedSlotForSelectedArchive = false
		if let selectedArchive {
			let normalized = FaviconStore.canonicalURL(selectedArchive.url)
			needsReservedSlotForSelectedArchive = normalized.map { !seenURLs.contains($0) } ?? true
		}

		for archive in currentArchiveMatches {
			guard entries.count < maxSuggestions else { break }
			let isSelectedArchive = archive.id == selectedArchive?.id
			if !isSelectedArchive && needsReservedSlotForSelectedArchive && entries.count + 1 >= maxSuggestions {
				continue
			}
			let normalized = FaviconStore.canonicalURL(archive.url)
			if let normalized, seenURLs.contains(normalized) {
				if isSelectedArchive {
					needsReservedSlotForSelectedArchive = false
				}
				continue
			}
			if let normalized {
				seenURLs.insert(normalized)
			}
			if isSelectedArchive {
				needsReservedSlotForSelectedArchive = false
			}
			let title = archive.title.isEmpty ? archive.url : archive.title
			let host = URL(string: archive.url)?.host
			let detail = host.flatMap { $0.isEmpty ? nil : $0 } ?? archive.url
			entries.append(.archive(archiveID: archive.id, url: archive.url, title: title))
			keys.append("archive\n" + archive.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: detail,
					kind: .archive,
					faviconKey: normalized
				)
			)
		}

		if entries.isEmpty && !omnibarDone {
			commandBarEntries = []
			commandBarEntryKeys = []
			presentedQueryID = nil
			markActiveOmnibarPending()
			return
		}

		let matchedSelectedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
		let selectedIndex = matchedSelectedIndex ?? 0
		commandBarEntries = entries
		commandBarEntryKeys = keys
		presentedQueryID = queryID
		updateActiveOmnibarSuggestions(
			suggestions,
			selectedIndex: selectedIndex,
			preserveExplicitSelection: matchedSelectedIndex != nil
		)
		resolveFavicons(for: suggestions)
	}

	private func resolveFavicons(for suggestions: [CommandBarSuggestion]) {
		var splitMemberByFavKey: [String: SidebarItemRecord] = [:]
		for member in state.activeSplitMembers {
			let key = member.effectiveURL.flatMap { FaviconStore.canonicalURL($0) } ?? "tab:\(member.id.uuidString)"
			splitMemberByFavKey[key] = member
		}

		func resolveKey(_ key: String, itemID: UUID?) {
			var preferredStore = state.activeFaviconStore
			if let itemID {
				if let inMemory = state.faviconImagesByItemID[itemID] {
					setActiveOmnibarFavicon(inMemory, for: key)
					return
				}
				if let item = state.item(for: itemID),
				   let itemStore = state.faviconStores[item.profileID] {
					preferredStore = itemStore
				}
			}
			guard let favicons = preferredStore else { return }
			if let image = favicons.image(forPageURL: key, allowOriginFallback: true) {
				setActiveOmnibarFavicon(image, for: key)
				return
			}
			favicons.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
				guard let self, let image else { return }
				self.setActiveOmnibarFavicon(image, for: key)
			}
		}

		for (index, suggestion) in suggestions.enumerated() {
			var entryItemID: UUID?
			if commandBarEntries.indices.contains(index),
			   case .switchToTab(let itemID, _, _) = commandBarEntries[index] {
				entryItemID = itemID
			} else if index == 0, let activeItem = state.activeItem {
				entryItemID = activeItem.id
			}
			if let key = suggestion.faviconKey {
				resolveKey(key, itemID: entryItemID)
			}
			if let splitPanes = suggestion.splitPanes {
				for pane in splitPanes {
					guard let paneKey = pane.faviconKey else { continue }
					resolveKey(paneKey, itemID: splitMemberByFavKey[paneKey]?.id)
				}
			}
		}
	}
}
