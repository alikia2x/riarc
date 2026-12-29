import AppKit

extension BrowserSessionCoordinator {
	// MARK: - Command Bar & Inline URL Bar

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

	static func commandBarFaviconKey(for url: String, itemProfileID: UUID, activeProfileID: UUID?) -> String? {
		guard let canonical = FaviconStore.canonicalURL(url) else { return nil }
		if let activeProfileID, itemProfileID != activeProfileID {
			return "profile:\(itemProfileID.uuidString):\(canonical)"
		}
		return canonical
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
					isLive: state.tabRuntime.hasLiveTab(forItemID: item.id),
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

	static func isDirectURLInput(_ input: String) -> Bool {
		let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		if let components = URLComponents(string: trimmed),
		   let scheme = components.scheme?.lowercased(),
		   ["http", "https", "file", "about", "chrome", "chrome-extension", "data"].contains(scheme) {
			return true
		}
		if !trimmed.contains(where: \.isWhitespace) {
			let lower = trimmed.lowercased()
			if lower == "localhost" || lower.hasPrefix("localhost:") {
				return true
			}
			if trimmed.contains("."),
			   let url = URL(string: "https://" + trimmed),
			   let host = url.host,
			   !host.isEmpty {
				return true
			}
		}
		return false
	}

	static func fallbackNavigationURL(
		for input: String,
		preferences: BrowserPreferences = .shared
	) -> String? {
		let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if let components = URLComponents(string: trimmed),
		   let scheme = components.scheme?.lowercased(),
		   ["http", "https", "file", "about", "chrome", "chrome-extension", "data"].contains(scheme) {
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
		return preferences.searchURL(for: trimmed)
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
					handle: handle,
					profileID: activeSpace.profileID,
					sourceItem: nil,
					url: targetURL,
					title: title,
					insertAtTopByDefault: true,
					inBackground: false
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
		let effectiveNewTab = (disposition == .newTab) ? true : newTab
		let openInSplit = (disposition == .splitView) && canPerform(.newSplit)
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

		if let siteSearch = activeOmnibarModel.activeSiteSearch {
			guard !trimmed.isEmpty, let searchURL = siteSearch.searchURL(for: trimmed) else { return }
			if openInSplit, let created = createNewSplitPane() {
				if let handle = state.tabRuntime.handle(forItemID: created.id) {
					_ = searchURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED }
					state.tabRuntime.setProvisionalURL(searchURL, forHandle: handle)
				}
				commandBarDismiss()
				return
			}
			navigateToConfiguredURL(searchURL, title: trimmed, newTab: effectiveNewTab, in: activeSpace)
			return
		}

		let selected = activeOmnibarSelectedSuggestion
		let hasOmnibarHandle = state.profileRuntime.omnibarHandle(forProfileID: activeSpace.profileID) != nil
		if trimmed.isEmpty && !commandBarEntries.indices.contains(selected) {
			return
		}
		let hasReadyEntry = presentedQueryID == queryID
			&& commandBarEntries.indices.contains(selected)
			&& (omnibarResultsDone || activeOmnibarHasExplicitSelection || !hasOmnibarHandle)

		let rejectedInlineCompletion = !activeOmnibarHasExplicitSelection
			&& (activeOmnibarModel.didRejectInlineCompletion || activeOmnibarModel.suppressInlineAutocomplete)
		var shouldBypassOmnibarWait = false

		if hasReadyEntry {
			switch commandBarEntries[selected] {
			case .switchToTab(let itemID, _, _):
				commandBarDismiss()
				if openInSplit, let activeID = state.activeItem?.id, activeID != itemID {
					addItemToSplit(itemID, with: activeID)
				} else {
					activateItem(itemID)
				}
				return
			case .action(let command, _):
				commandBarDismiss()
				perform(command)
				return
			case .archive(let archiveID, _, _):
				_ = restoreArchivedTab(archiveID)
				commandBarDismiss()
				return
			case .omnibar(let candidate, let candidateURL, let candidateTitle, let entryIsSearch, let isExtensionOmnibox):
				let suggestions = activeOmnibarModel.snapshot.suggestions
				let selectedSuggestion = suggestions.indices.contains(selected) ? suggestions[selected] : nil
				let isSearchCandidate = !isExtensionOmnibox && (entryIsSearch || selectedSuggestion?.kind == .search)
				let isRejectedURLCandidate: Bool = {
					guard !isExtensionOmnibox, rejectedInlineCompletion, !trimmed.isEmpty else { return false }
					if isSearchCandidate { return false }
					if Self.isDirectURLInput(trimmed),
					   let directURL = Self.fallbackNavigationURL(for: trimmed, preferences: preferences),
					   let directCanonical = FaviconStore.canonicalURL(directURL),
					   let candidateCanonical = FaviconStore.canonicalURL(candidateURL),
					   directCanonical == candidateCanonical {
						return false
					}
					return true
				}()

				if openInSplit, !isExtensionOmnibox, !candidateURL.isEmpty,
				   let created = createNewSplitPane(),
				   let handle = state.tabRuntime.handle(forItemID: created.id) {
					_ = candidateURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED }
					state.tabRuntime.setProvisionalURL(candidateURL, forHandle: handle)
					commandBarDismiss()
					return
				}

				if isRejectedURLCandidate {
					if !Self.isDirectURLInput(trimmed),
					   preferences.usesCustomSearchURLRouting,
					   let configuredSearchURL = preferences.searchURL(for: trimmed) {
						navigateToConfiguredURL(configuredSearchURL, title: trimmed, newTab: effectiveNewTab, in: activeSpace)
						return
					}
					if !Self.isDirectURLInput(trimmed),
					   state.isActiveProfileReady,
					   let omnibar = state.profileRuntime.omnibarHandle(forProfileID: activeSpace.profileID),
					   let searchIndex = suggestions.indices.first(where: { idx in
					   	guard commandBarEntries.indices.contains(idx),
					   	      case .omnibar = commandBarEntries[idx] else { return false }
					   	let s = suggestions[idx]
					   	return s.kind == .search
					   		&& s.title.trimmingCharacters(in: .whitespacesAndNewlines)
					   			.caseInsensitiveCompare(trimmed) == .orderedSame
					   }),
					   case let .omnibar(searchCandidateID, searchURL, searchTitle, _, _) = commandBarEntries[searchIndex] {
						var handle: ri_handle = 0
						let createNewTab = effectiveNewTab || state.activeAttachedHandle == nil
						let target: ri_handle = createNewTab ? 0 : (state.activeAttachedHandle ?? 0)
						let status = api.pointee.omnibar_accept?(omnibar, snapshotGeneration, searchCandidateID, target, &handle) ?? RI_UNSUPPORTED
						report(status, operation: "accept omnibar search candidate")
						guard status == RI_OK else { return }
						let resolvedHandle = handle != 0 ? handle : target
						if createNewTab {
							_ = insertTodayTab(
								handle: resolvedHandle,
								profileID: activeSpace.profileID,
								sourceItem: nil,
								url: searchURL.isEmpty ? nil : searchURL,
								title: searchTitle.isEmpty ? trimmed : searchTitle,
								insertAtTopByDefault: true,
								inBackground: false
							)
						} else if !searchURL.isEmpty {
							state.tabRuntime.setProvisionalURL(searchURL, forHandle: resolvedHandle)
						}
						commandBarDismiss()
						return
					}
					shouldBypassOmnibarWait = true
					break
				}

				if isSearchCandidate, preferences.usesCustomSearchURLRouting {
					let queryText = candidateTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
						? trimmed
						: candidateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
					if let configuredSearchURL = preferences.searchURL(for: queryText) {
						navigateToConfiguredURL(configuredSearchURL, title: queryText, newTab: effectiveNewTab, in: activeSpace)
						return
					}
				}

				guard state.isActiveProfileReady,
				      let omnibar = state.profileRuntime.omnibarHandle(forProfileID: activeSpace.profileID) else { break }
				var handle: ri_handle = 0
				let createNewTab = effectiveNewTab || state.activeAttachedHandle == nil
				let target: ri_handle = createNewTab ? 0 : (state.activeAttachedHandle ?? 0)
				let status = api.pointee.omnibar_accept?(omnibar, snapshotGeneration, candidate, target, &handle) ?? RI_UNSUPPORTED
				report(status, operation: "accept omnibar candidate")
				guard status == RI_OK else { return }

				let resolvedHandle = handle != 0 ? handle : target
				if createNewTab {
					_ = insertTodayTab(
						handle: resolvedHandle,
						profileID: activeSpace.profileID,
						sourceItem: nil,
						url: isExtensionOmnibox ? nil : (candidateURL.isEmpty ? nil : candidateURL),
						title: candidateTitle.isEmpty ? text : candidateTitle,
						insertAtTopByDefault: true,
						inBackground: false
					)
				} else if !isExtensionOmnibox && !candidateURL.isEmpty {
					state.tabRuntime.setProvisionalURL(candidateURL, forHandle: resolvedHandle)
				}
				commandBarDismiss()
				return
			}
		}

		if !shouldBypassOmnibarWait && hasOmnibarHandle && state.isActiveProfileReady {
			pendingSubmit = effectiveNewTab
			return
		}

		guard let fallbackURL = Self.fallbackNavigationURL(for: trimmed, preferences: preferences) else { return }
		if openInSplit, let created = createNewSplitPane(),
		   let handle = state.tabRuntime.handle(forItemID: created.id) {
			_ = fallbackURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED }
			state.tabRuntime.setProvisionalURL(fallbackURL, forHandle: handle)
			commandBarDismiss()
			return
		}
		navigateToConfiguredURL(fallbackURL, title: trimmed, newTab: effectiveNewTab, in: activeSpace)
	}

	func commandBarDismiss() {
		clearCommandBarState()
		queryID += 1
		if let omnibar = state.activeOmnibarHandle {
			_ = api.pointee.omnibar_cancel?(omnibar)
		}
		layout.commandBarTargetPaneItemID = nil
		layout.stage.setEditingURLPane(nil)
		if !layout.commandBar.isDismissAnimating {
			layout.commandBar.isHidden = true
		}
		layout.inlineURLBar.isHidden = true
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
		refresh()
	}

	private struct ParsedOmnibarCandidate {
		let candidateID: UInt64
		let url: String
		let contents: String
		let description: String
		let fillIntoEdit: String
		let isDefault: Bool
		let isSearch: Bool
		let inlineAutocompletion: String?
		let category: CommandBarMatchCategory?
	}

	private struct ParsedOmnibarSnapshotHeader {
		let session: ri_handle
		let requestID: UInt64
		let generation: UInt64
		let candidates: UnsafePointer<ri_omnibar_candidate>?
		let count: Int
		let done: Bool
		let structSize: Int
		let candidateStructSize: Int
	}

	private func parseOmnibarSnapshotHeader(from snapshotPtr: UnsafePointer<ri_omnibar_snapshot>) -> ParsedOmnibarSnapshotHeader {
		let raw = UnsafeRawPointer(snapshotPtr)
		let sessionOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.session)!
		let requestIDOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.request_id)!
		let generationOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.generation)!
		let candidatesOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidates)!
		let countOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.count)!
		let doneOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.done)!

		let session = raw.load(fromByteOffset: sessionOffset, as: ri_handle.self)
		let requestID = raw.load(fromByteOffset: requestIDOffset, as: UInt64.self)
		let generation = raw.load(fromByteOffset: generationOffset, as: UInt64.self)
		let candidates = raw.load(fromByteOffset: candidatesOffset, as: UnsafePointer<ri_omnibar_candidate>?.self)
		let count = raw.load(fromByteOffset: countOffset, as: Int.self)
		let done = raw.load(fromByteOffset: doneOffset, as: Int32.self) != 0

		let structSize: Int
		let candidateStructSize: Int
		if sdkBridge.hasOmnibarMetadataAPI {
			let structSizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.struct_size)!
			let candidateSizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidate_struct_size)!
			let loadedStructSize = Int(raw.load(fromByteOffset: structSizeOffset, as: UInt32.self))
			structSize = loadedStructSize
			if loadedStructSize >= candidateSizeOffset + MemoryLayout<UInt32>.size {
				candidateStructSize = Int(raw.load(fromByteOffset: candidateSizeOffset, as: UInt32.self))
			} else {
				candidateStructSize = 0
			}
		} else {
			structSize = 0
			candidateStructSize = 0
		}

		return ParsedOmnibarSnapshotHeader(
			session: session,
			requestID: requestID,
			generation: generation,
			candidates: candidates,
			count: count,
			done: done,
			structSize: structSize,
			candidateStructSize: candidateStructSize
		)
	}

	private func parseOmnibarCandidates(from header: ParsedOmnibarSnapshotHeader) -> [ParsedOmnibarCandidate] {
		guard let rawBase = header.candidates, header.count > 0 else {
			return []
		}
		let candidateSizeOffset = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidate_struct_size)!
		let snapshotHasSizes = sdkBridge.hasOmnibarMetadataAPI
			&& header.structSize >= candidateSizeOffset + MemoryLayout<UInt32>.size
		let candidateSize = snapshotHasSizes ? header.candidateStructSize : 0
		let inlineOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.inline_autocompletion)!
		let categoryOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.category)!
		let hasInlineField = snapshotHasSizes
			&& candidateSize >= inlineOffset + MemoryLayout<UnsafePointer<CChar>?>.size
		let hasCategoryField = snapshotHasSizes
			&& candidateSize >= categoryOffset + MemoryLayout<ri_omnibar_match_category>.size
		let stride = candidateSize >= inlineOffset ? candidateSize : inlineOffset

		let baseAddress = UnsafeRawPointer(rawBase)
		var result: [ParsedOmnibarCandidate] = []
		result.reserveCapacity(header.count)

		let candidateIDOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.candidate_id)!
		let urlOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.url)!
		let contentsOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.contents)!
		let descriptionOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.description)!
		let fillOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.fill_into_edit)!
		let isDefaultOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_default)!
		let isSearchOffset = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_search)!

		for index in 0..<header.count {
			let ptr = baseAddress.advanced(by: index * stride)
			let candidateID = ptr.load(fromByteOffset: candidateIDOffset, as: UInt64.self)
			let urlPtr = ptr.load(fromByteOffset: urlOffset, as: UnsafePointer<CChar>?.self)
			let contentsPtr = ptr.load(fromByteOffset: contentsOffset, as: UnsafePointer<CChar>?.self)
			let descPtr = ptr.load(fromByteOffset: descriptionOffset, as: UnsafePointer<CChar>?.self)
			let fillPtr = ptr.load(fromByteOffset: fillOffset, as: UnsafePointer<CChar>?.self)
			let isDefaultRaw = ptr.load(fromByteOffset: isDefaultOffset, as: Int32.self)
			let isSearchRaw = ptr.load(fromByteOffset: isSearchOffset, as: Int32.self)

			let inlineAutocompletion: String?
			if hasInlineField {
				let inlinePtr = ptr.load(fromByteOffset: inlineOffset, as: UnsafePointer<CChar>?.self)
				inlineAutocompletion = inlinePtr.map { String(cString: $0) }
			} else {
				inlineAutocompletion = nil
			}

			let category: CommandBarMatchCategory?
			if hasCategoryField {
				let rawCategory = ptr.load(fromByteOffset: categoryOffset, as: ri_omnibar_match_category.self)
				category = CommandBarMatchCategory(cCategory: rawCategory)
			} else {
				category = nil
			}

			let isSearch = (isSearchRaw != 0) || (category == .search)
			result.append(
				ParsedOmnibarCandidate(
					candidateID: candidateID,
					url: urlPtr.map { String(cString: $0) } ?? "",
					contents: contentsPtr.map { String(cString: $0) } ?? "",
					description: descPtr.map { String(cString: $0) } ?? "",
					fillIntoEdit: fillPtr.map { String(cString: $0) } ?? "",
					isDefault: isDefaultRaw != 0,
					isSearch: isSearch,
					inlineAutocompletion: inlineAutocompletion,
					category: category
				)
			)
		}
		return result
	}

	func receiveCompletion(_ snapshot: ri_omnibar_snapshot) {
		var copy = snapshot
		withUnsafePointer(to: &copy) { receiveCompletion($0) }
	}

	func receiveCompletion(_ snapshotPtr: UnsafePointer<ri_omnibar_snapshot>) {
		let header = parseOmnibarSnapshotHeader(from: snapshotPtr)
		guard header.session == state.activeOmnibarHandle,
		      header.requestID == queryID,
		      header.generation > snapshotGeneration,
		      isAnyOmnibarOpen else { return }
		snapshotGeneration = header.generation
		let candidates = parseOmnibarCandidates(from: header)
		let trimmedQuery = lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmedQuery.isEmpty {
			omnibarResultsDone = true
			if !candidates.isEmpty {
				presentZeroQueryEntries(omnibarCandidates: candidates)
			}
			if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
				pendingSubmit = nil
				commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
			} else if header.done && commandBarEntries.isEmpty {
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
			} else if header.done && commandBarEntries.isEmpty {
				pendingSubmit = nil
			}
			return
		}
		if candidates.isEmpty && !header.done {
			markActiveOmnibarPending()
			return
		}
		omnibarResultsDone = true
		presentCommandBarEntries(omnibarCandidates: candidates, omnibarDone: header.done)
		if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
			pendingSubmit = nil
			commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
		} else if header.done && commandBarEntries.isEmpty {
			pendingSubmit = nil
		}
	}

	private func presentActiveURLZeroQueryEntries(omnibarCandidates: [ParsedOmnibarCandidate] = []) {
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
				guard !candidate.isSearch,
				      let candidateCanonical = FaviconStore.canonicalURL(candidate.url),
				      let normalizedActiveURL else {
					return false
				}
				return candidateCanonical == normalizedActiveURL
			}) {
				let address = matched.url.isEmpty ? activeURL : matched.url
				let desc = matched.description
				let singleTitle = activeItem.displayTitle.isEmpty ? (desc.isEmpty ? address : desc) : activeItem.displayTitle
				let title = combinedSplitTitle ?? singleTitle
				let fillIntoEdit = matched.fillIntoEdit.isEmpty ? address : matched.fillIntoEdit
				entries.append(.omnibar(candidateID: matched.candidateID, url: address, title: title, isSearch: false))
				keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
				suggestions.append(
					CommandBarSuggestion(
						title: title,
						detail: "",
						kind: .web,
						faviconKey: favKey,
						fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
						inlineAutocompletion: matched.inlineAutocompletion,
						matchCategory: matched.category,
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
			let favKey = Self.commandBarFaviconKey(
				for: url,
				itemProfileID: item.profileID,
				activeProfileID: state.activeProfile?.id
			) ?? "tab:\(item.id.uuidString)"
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
			let address = candidate.url
			let contents = candidate.contents
			let description = candidate.description
			let isSearch = candidate.isSearch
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
			let fillIntoEdit = candidate.fillIntoEdit
			entries.append(.omnibar(candidateID: candidate.candidateID, url: address, title: title, isSearch: isSearch))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (URL(string: address)?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					inlineAutocompletion: candidate.inlineAutocompletion,
					matchCategory: candidate.category,
					usesClockFallbackIcon: candidate.category.map { $0 == .history } ?? !isSearch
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

	private func availableBuiltInActions() -> [(command: BrowserCommand, title: String, symbol: String, keywords: [String])] {
		var builtInActions: [(command: BrowserCommand, title: String, symbol: String, keywords: [String])] = [
			(.newFolder, "New Folder", "folder.badge.plus", ["new", "folder", "create", "group"])
		]
		if let activeItem = state.activeItem, activeItem.kind == .tab {
			let pinTitle = activeItem.section == .pinned ? "Unpin Tab" : "Pin Tab"
			builtInActions.append((.togglePinActiveTab, pinTitle, "pin", ["pin", "unpin", "tab"]))
		}
		if canPerform(.newSplit) {
			builtInActions.append((.newSplit, "Add Split View", "square.split.2x1", ["split", "view", "side", "pane", "add"]))
		}
		if canPerform(.toggleSplitOrientation) {
			builtInActions.append((.toggleSplitOrientation, "Convert Split View", "square.split.1x2", ["convert", "split", "horizontal", "vertical", "orientation"]))
		}
		if canPerform(.duplicateTab) {
			builtInActions.append((.duplicateTab, "Duplicate Tab", "plus.square.on.square", ["duplicate", "clone", "copy", "tab"]))
		}
		if canPerform(.renameCurrentItem) {
			builtInActions.append((.renameCurrentItem, "Rename Current Item", "pencil", ["rename", "title", "edit", "tab"]))
		}
		if canPerform(.resetPinnedTab) {
			builtInActions.append((.resetPinnedTab, "Reset Pinned Tab", "arrow.counterclockwise", ["reset", "pinned", "anchor", "url", "back"]))
		}
		if canPerform(.toggleMuteTab) {
			let isMuted = state.activeItem?.isMuted == true
			let muteTitle = isMuted ? "Unmute Tab" : "Mute Tab"
			let muteSymbol = isMuted ? "speaker.wave.2" : "speaker.slash"
			builtInActions.append((.toggleMuteTab, muteTitle, muteSymbol, ["mute", "unmute", "audio", "sound", "silence"]))
		}
		if canPerform(.clearTodayTabs) {
			builtInActions.append((.clearTodayTabs, "Clear Today Tabs", "trash", ["clear", "today", "tabs", "archive"]))
		}
		if canPerform(.capturePortion) {
			builtInActions.append((.capturePortion, "Capture Portion of Page", "camera.viewfinder", ["capture", "screenshot", "portion", "snap"]))
		}
		if canPerform(.captureFullPage) {
			builtInActions.append((.captureFullPage, "Capture Full Page", "camera", ["capture", "screenshot", "full", "page"]))
		}
		if canPerform(.savePage) {
			builtInActions.append((.savePage, "Save Page As…", "square.and.arrow.down", ["save", "page", "download", "html", "mhtml"]))
		}
		if canPerform(.expandAllFolders) {
			builtInActions.append((.expandAllFolders, "Expand All Folders", "chevron.down.circle", ["expand", "all", "folders", "open"]))
		}
		if canPerform(.collapseAllFolders) {
			builtInActions.append((.collapseAllFolders, "Collapse All Folders", "chevron.right.circle", ["collapse", "all", "folders", "close"]))
		}
		builtInActions.append((.openSettings, "Open Settings…", "gearshape", ["settings", "preferences", "options"]))
		builtInActions.append((.openAirTrafficControl, "Air Traffic Control…", "arrow.triangle.branch", ["air", "traffic", "control", "links", "routes"]))
		builtInActions.append((.openShortcutsSettings, "Keyboard Shortcuts…", "keyboard", ["shortcuts", "keyboard", "hotkeys", "keybindings"]))
		if state.activeSpace != nil {
			builtInActions.append((.editActiveSpaceTheme, "Edit Theme…", "paintpalette", ["theme", "color", "appearance", "space"]))
		}
		builtInActions.append((.manageExtensions, "Manage Extensions…", "puzzlepiece.extension", ["extensions", "addons", "manage", "plugins"]))
		builtInActions.append((.openLibrary, "Open Library", "archivebox", ["open", "library", "media", "downloads", "archive"]))
		builtInActions.append((.openImportWizard, "Import from Browser…", "arrow.down.circle", ["import", "browser", "bookmarks", "migrate"]))
		builtInActions.append((.revealDataDirectory, "Reveal RiArc Data", "folder", ["reveal", "data", "finder", "profile", "storage"]))
		builtInActions.append((.toggleSidebar, "Toggle Sidebar", "sidebar.left", ["toggle", "sidebar", "hide", "show"]))
		return builtInActions
	}

	private func presentZeroQueryEntries(omnibarCandidates: [ParsedOmnibarCandidate] = []) {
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
			let favKey = Self.commandBarFaviconKey(
				for: url,
				itemProfileID: item.profileID,
				activeProfileID: state.activeProfile?.id
			) ?? "tab:\(item.id.uuidString)"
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
		let isInlinePopup = (activeOmnibarSurface == .inlineURLBar)
		let zeroQueryTabLimit = isInlinePopup ? 6 : 4
		for candidate in rankedTabCandidates(matching: nil).prefix(zeroQueryTabLimit) {
			appendTabEntry(candidate)
		}

		// 2. Built-in actions are shown in Cmd+T Command Bar zero-query only;
		// the inline URL popup stays focused on open tabs and relevant items.
		if !isInlinePopup {
			for action in availableBuiltInActions() {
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
		}

		// 3. Optional trailing omnibar candidates up to total cap.
		let zeroQueryTotalCap = isInlinePopup ? 6 : 8
		for candidate in omnibarCandidates {
			guard entries.count < zeroQueryTotalCap else { break }
			let address = candidate.url
			let contents = candidate.contents
			let description = candidate.description
			let isSearch = candidate.isSearch
			if !isSearch, let normalized = FaviconStore.canonicalURL(address), seenURLs.contains(normalized) {
				continue
			}
			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				seenURLs.insert(normalized)
			}
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fillIntoEdit
			entries.append(.omnibar(candidateID: candidate.candidateID, url: address, title: title, isSearch: isSearch))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (URL(string: address)?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					inlineAutocompletion: candidate.inlineAutocompletion,
					matchCategory: candidate.category,
					usesClockFallbackIcon: candidate.category.map { $0 == .history } ?? !isSearch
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

	private func presentCommandBarEntries(omnibarCandidates: [ParsedOmnibarCandidate], omnibarDone: Bool) {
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

		func extensionOmniboxInfo(for candidate: ParsedOmnibarCandidate) -> (extensionID: String, extensionName: String)? {
			guard candidate.isSearch,
			      let components = URLComponents(string: candidate.url),
			      components.scheme?.lowercased() == "chrome-extension",
			      let extID = components.host,
			      !extID.isEmpty else {
				return nil
			}
			let matchedName = extensionsController.viewState.extensions
				.first(where: { $0.id == extID })?
				.displayMenuName
			return (extID, matchedName ?? "Extension")
		}

		func appendOmnibarCandidate(_ candidate: ParsedOmnibarCandidate, allowDuplicateSearch: Bool) -> Bool {
			let address = candidate.url
			let contents = candidate.contents
			let description = candidate.description
			let isSearch = candidate.isSearch
			let fillIntoEdit = candidate.fillIntoEdit

			if let extOmnibox = extensionOmniboxInfo(for: candidate) {
				let title = !contents.isEmpty ? contents : (!description.isEmpty ? description : extOmnibox.extensionName)
				let detail = (!description.isEmpty && description != title) ? description : ""
				entries.append(.omnibar(
					candidateID: candidate.candidateID,
					url: address,
					title: title,
					isSearch: false,
					isExtensionOmnibox: true
				))
				keys.append("extomnibar\n" + address + "\n" + fillIntoEdit + "\n" + title)
				suggestions.append(
					CommandBarSuggestion(
						title: title,
						detail: detail,
						kind: .extensionOmnibox(extensionName: extOmnibox.extensionName),
						faviconKey: "ext:\(extOmnibox.extensionID)",
						fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
						inlineAutocompletion: nil,
						matchCategory: candidate.category
					)
				)
				return true
			}

			let title = (isSearch || description.isEmpty) ? contents : description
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
			entries.append(.omnibar(candidateID: candidate.candidateID, url: address, title: title, isSearch: isSearch))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			let url = URL(string: address)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (url?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address),
					fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
					inlineAutocompletion: candidate.inlineAutocompletion,
					matchCategory: candidate.category,
					usesClockFallbackIcon: candidate.category.map { $0 == .history } ?? !isSearch
				)
			)
			return true
		}

		// Keep Chromium's primary typed URL/search candidate at index 0 so Enter
		// always executes what the user typed rather than hijacking into a tab switch.
		let primaryCandidateIndex: Int?
		if !trimmedQuery.isEmpty, !omnibarCandidates.isEmpty {
			let idx = omnibarCandidates.firstIndex(where: { $0.isDefault }) ?? 0
			_ = appendOmnibarCandidate(omnibarCandidates[idx], allowDuplicateSearch: true)
			primaryCandidateIndex = idx
		} else {
			primaryCandidateIndex = nil
		}

		let matchedSpaces = trimmedQuery.isEmpty
			? []
			: Self.rankedSpaceMatches(
				for: trimmedQuery,
				spaces: state.snapshot.spaces,
				activeSpaceID: state.activeSpace?.id
			)
		var includedSpaceIDs = Set<UUID>()
		func appendFocusSpace(_ match: RankedSpaceMatch) {
			guard entries.count < maxSuggestions, includedSpaceIDs.insert(match.space.id).inserted else { return }
			let actionTitle = "Focus on \(match.space.name)"
			entries.append(.action(command: .selectSpace(match.oneBasedIndex), title: actionTitle))
			keys.append("focus-space\n" + match.space.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: actionTitle,
					detail: "",
					kind: .action(symbol: "arrow.right"),
					faviconKey: SidebarInlineURLBarView.encodeFocusSpacePayload(match.space)
				)
			)
		}

		let remainingOmnibarCandidates = omnibarCandidates.enumerated()
			.filter { $0.offset != primaryCandidateIndex }
			.map(\.element)

		// When the query strongly matches a Space name (e.g. "wavwon" -> "WavWonder"),
		// place the primary search fallback (if present) then promote "Focus on [Space]"
		// right behind it, matching original Arc's inline URL bar ranking.
		var consumedSearchFallbackIndex: Int?
		let hasStrongSpaceMatch = matchedSpaces.first?.isStrongPrefix == true
		if hasStrongSpaceMatch {
			if let primaryIdx = primaryCandidateIndex, !omnibarCandidates[primaryIdx].isSearch,
			   let searchIdx = remainingOmnibarCandidates.firstIndex(where: { $0.isSearch }),
			   entries.count < maxSuggestions {
				if appendOmnibarCandidate(remainingOmnibarCandidates[searchIdx], allowDuplicateSearch: false) {
					consumedSearchFallbackIndex = searchIdx
				}
			}
			if let topSpace = matchedSpaces.first {
				appendFocusSpace(topSpace)
			}
		}

		// Surface matching built-in commands when typing a query.
		if !trimmedQuery.isEmpty && entries.count < maxSuggestions {
			for action in availableBuiltInActions() where entries.count < maxSuggestions {
				let matches: Bool
				if action.command == .openImportWizard {
					matches = Self.matchesImportWizardAction(query: trimmedQuery)
				} else {
					matches = Self.matchesBuiltInAction(query: trimmedQuery, keywords: action.keywords)
				}
				guard matches else { continue }
				let detail = action.command == .openImportWizard ? "Bring over data from another browser" : ""
				entries.append(.action(command: action.command, title: action.title))
				keys.append("action\n" + action.title)
				suggestions.append(
					CommandBarSuggestion(
						title: action.title,
						detail: detail,
						kind: .action(symbol: action.symbol),
						faviconKey: nil
					)
				)
			}
		}

		let unconsumedOmnibarCandidates: [ParsedOmnibarCandidate] = remainingOmnibarCandidates.enumerated()
			.filter { $0.offset != consumedSearchFallbackIndex }
			.map(\.element)

		let hasTrailingSpaceMatch = !matchedSpaces.isEmpty && !hasStrongSpaceMatch
		let reservedForTrailingSpace = hasTrailingSpaceMatch ? 1 : 0

		let initialTabCap = unconsumedOmnibarCandidates.isEmpty
			? max(0, maxSuggestions - reservedForTrailingSpace - entries.count)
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
			let favKey = Self.commandBarFaviconKey(
				for: url,
				itemProfileID: item.profileID,
				activeProfileID: state.activeProfile?.id
			) ?? "tab:\(item.id.uuidString)"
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
		let tabSlotLimit = min(entries.count + initialTabCap, maxSuggestions - reservedForArchive - reservedForTrailingSpace)
		for candidate in matchedTabs {
			guard entries.count < tabSlotLimit else { break }
			appendMatchedTab(candidate, limit: tabSlotLimit)
		}

		let remainingForOmnibar = max(0, maxSuggestions - reservedForTrailingSpace - entries.count)
		let omnibarPreviewLimit = max(0, remainingForOmnibar - 1)
		let selectedArchiveDuplicatedInPreview: Bool
		if let selectedArchive, let normalized = FaviconStore.canonicalURL(selectedArchive.url) {
			selectedArchiveDuplicatedInPreview = seenURLs.contains(normalized)
				|| unconsumedOmnibarCandidates.prefix(omnibarPreviewLimit).contains { candidate in
					!candidate.isSearch
						&& FaviconStore.canonicalURL(candidate.url) == normalized
				}
		} else {
			selectedArchiveDuplicatedInPreview = false
		}
		let omnibarLimit = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview)
			? omnibarPreviewLimit
			: remainingForOmnibar

		var addedOmnibar = 0
		for candidate in unconsumedOmnibarCandidates {
			guard addedOmnibar < omnibarLimit, entries.count < maxSuggestions - reservedForTrailingSpace else { break }
			if appendOmnibarCandidate(candidate, allowDuplicateSearch: false) {
				addedOmnibar += 1
			}
		}

		// Fill any remaining slots with additional matched tabs before trailing spaces/archives.
		let reserveSlotForArchive = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview) ? 1 : 0
		let remainingTabLimit = max(0, maxSuggestions - reserveSlotForArchive - reservedForTrailingSpace)
		for candidate in matchedTabs where entries.count < remainingTabLimit {
			appendMatchedTab(candidate, limit: remainingTabLimit)
		}

		if hasTrailingSpaceMatch, let topSpace = matchedSpaces.first {
			appendFocusSpace(topSpace)
		}
		for extraSpace in matchedSpaces.dropFirst() where entries.count < maxSuggestions - reserveSlotForArchive {
			appendFocusSpace(extraSpace)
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

	struct RankedSpaceMatch: Equatable {
		let space: SpaceRecord
		let oneBasedIndex: Int
		let score: Int
		let isStrongPrefix: Bool
	}

	static func rankedSpaceMatches(
		for query: String,
		spaces: [SpaceRecord],
		activeSpaceID: UUID?
	) -> [RankedSpaceMatch] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard trimmed.count >= 2 else { return [] }
		var matches: [RankedSpaceMatch] = []
		for (offset, space) in spaces.enumerated() {
			guard space.id != activeSpaceID else { continue }
			let nameLower = space.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !nameLower.isEmpty else { continue }
			let score: Int
			let isStrongPrefix: Bool
			if nameLower.hasPrefix(trimmed) {
				score = 3
				let coverage = Double(trimmed.count) / Double(max(1, nameLower.count))
				isStrongPrefix = trimmed.count >= 4 || coverage >= 0.45
			} else if nameLower.split(whereSeparator: \.isWhitespace).contains(where: { $0.hasPrefix(trimmed) }) {
				score = 2
				isStrongPrefix = trimmed.count >= 4
			} else if trimmed.count >= 3 && nameLower.contains(trimmed) {
				score = 1
				isStrongPrefix = false
			} else {
				continue
			}
			matches.append(
				RankedSpaceMatch(
					space: space,
					oneBasedIndex: offset + 1,
					score: score,
					isStrongPrefix: isStrongPrefix
				)
			)
		}
		return matches.sorted { lhs, rhs in
			if lhs.score != rhs.score { return lhs.score > rhs.score }
			if lhs.isStrongPrefix != rhs.isStrongPrefix { return lhs.isStrongPrefix }
			if lhs.space.sortOrder != rhs.space.sortOrder { return lhs.space.sortOrder < rhs.space.sortOrder }
			return lhs.oneBasedIndex < rhs.oneBasedIndex
		}
	}

	static func matchesBuiltInAction(query: String, keywords: [String]) -> Bool {
		let tokens = query
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased()
			.split(whereSeparator: \.isWhitespace)
		guard !tokens.isEmpty else { return false }
		return tokens.allSatisfy { token in
			guard token.count >= 2 else { return false }
			return keywords.contains { $0.hasPrefix(token) }
		}
	}

	static func matchesImportWizardAction(query: String) -> Bool {
		matchesBuiltInAction(query: query, keywords: ["import", "browser", "bookmarks", "migrate"])
	}

	private func resolveFavicons(for suggestions: [CommandBarSuggestion]) {
		let expectedQueryID = queryID
		let expectedProfileID = state.activeProfile?.id
		let expectedSurface = activeOmnibarSurface
		let expectedPresentationID = activeOmnibarModel.presentationID
		let trimmedQuery = lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
		let initialActiveURLQuery = isInitialActiveURLQuery(trimmedQuery)
		let normalizedActiveURL = state.activeItem?.effectiveURL.flatMap { FaviconStore.canonicalURL($0) }

		var splitMemberByFavKey: [String: SidebarItemRecord] = [:]
		for member in state.activeSplitMembers {
			let key = member.effectiveURL.flatMap { FaviconStore.canonicalURL($0) } ?? "tab:\(member.id.uuidString)"
			splitMemberByFavKey[key] = member
		}

		func deliverFavicon(_ image: NSImage, for key: String) {
			switch expectedSurface {
			case .commandBar:
				if !layout.commandBar.isHidden {
					layout.commandBar.setFavicon(image, for: key)
				}
			case .inlineURLBar:
				if !layout.inlineURLBar.isHidden {
					layout.inlineURLBar.setFavicon(image, for: key)
				}
			}
		}

		func resolveKey(_ key: String, lookupURL: String?, itemID: UUID?) {
			if key.hasPrefix(SidebarInlineURLBarView.focusSpaceKeyPrefix) {
				return
			}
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
				if let item = state.item(for: itemID) {
					preferredStore = state.profileRuntime.faviconStore(forProfileID: item.profileID)
				} else {
					preferredStore = nil
				}
			} else {
				preferredStore = state.activeFaviconStore
			}
			guard let favicons = preferredStore,
			      let targetURL = lookupURL,
			      !targetURL.isEmpty else { return }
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
			} else if index == 0,
			          initialActiveURLQuery,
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
