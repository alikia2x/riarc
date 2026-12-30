import AppKit
import Foundation

enum OmnibarQueryAction {
	case present(OmnibarBuiltResults)
	case markPending
}

enum OmnibarCompletionOutcome {
	case ignoredStale
	case markPending
	case present(results: OmnibarBuiltResults?, autoSubmitNewTab: Bool?)
}

enum OmnibarSubmitDecision {
	case ignore
	case waitForOmnibar(newTab: Bool)
	case switchToTab(itemID: UUID, openInSplit: Bool)
	case performAction(BrowserCommand)
	case restoreArchive(archiveID: UUID)
	case acceptOmnibarCandidate(
		generation: UInt64,
		candidateID: UInt64,
		url: String,
		title: String,
		newTab: Bool,
		isExtensionOmnibox: Bool
	)
	case navigateURL(url: String, title: String, newTab: Bool, openInSplit: Bool)
}

/// Process-scoped controller owning all Omnibar query, generation, surface,
/// site-search, and cached suggestion state shared across Command Bar and Inline URL Bar.
final class OmnibarController {
	private let engineGateway: EngineGateway
	private let preferences: BrowserPreferences

	var queryID: UInt64 = 0
	var snapshotGeneration: UInt64 = 0
	var presentedQueryID: UInt64?
	var activeSurface: OmnibarSurface = .commandBar
	var lastQueryText: String = ""
	var entries: [OmnibarEntry] = []
	var entryKeys: [String] = []
	var currentArchiveMatches: [ArchiveRecord] = []
	var pendingSubmit: Bool?
	var resultsDone: Bool = false
	var activeSiteSearch: CommandBarSiteSearchEngine?

	init(engineGateway: EngineGateway, preferences: BrowserPreferences) {
		self.engineGateway = engineGateway
		self.preferences = preferences
	}

	func clearState() {
		pendingSubmit = nil
		resultsDone = false
		snapshotGeneration = 0
		presentedQueryID = nil
		lastQueryText = ""
		entries = []
		entryKeys = []
		currentArchiveMatches = []
		activeSiteSearch = nil
	}

	func selectionContext(
		selectedIndex: Int,
		hasExplicitSelection: Bool
	) -> (selectedKey: String?, selectedArchiveID: UUID?) {
		let hadExplicitSelection = (presentedQueryID == queryID) && hasExplicitSelection
		let selectedKey = hadExplicitSelection && entryKeys.indices.contains(selectedIndex)
			? entryKeys[selectedIndex]
			: nil
		let selectedArchiveID: UUID?
		if hadExplicitSelection,
		   entries.indices.contains(selectedIndex),
		   case .archive(let archiveID, _, _) = entries[selectedIndex] {
			selectedArchiveID = archiveID
		} else {
			selectedArchiveID = nil
		}
		return (selectedKey, selectedArchiveID)
	}

	func beginQuery(
		text: String,
		cursorUTF8: Int,
		omnibarHandle: ri_handle?,
		activeTabHandle: ri_handle?,
		isProfileReady: Bool,
		activeURL: String?,
		archiveSearch: (String, Int) -> [ArchiveRecord],
		makeContext: () -> OmnibarBuildContext
	) -> (action: OmnibarQueryAction, queryStatus: ri_status?) {
		clearState()
		queryID &+= 1
		lastQueryText = text

		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let hasLiveOmnibar = isProfileReady && omnibarHandle != nil
		let action: OmnibarQueryAction

		if trimmed.isEmpty {
			let built = OmnibarResultBuilder.buildZeroQueryResults(omnibarCandidates: [], context: makeContext())
			commitBuiltResults(built, markDone: true)
			action = .present(built)
		} else if OmnibarRanking.isInitialActiveURLQuery(trimmed, activeURL: activeURL) {
			let built = OmnibarResultBuilder.buildActiveURLZeroQueryResults(omnibarCandidates: [], context: makeContext())
			commitBuiltResults(built, markDone: true)
			action = .present(built)
		} else {
			currentArchiveMatches = archiveSearch(trimmed, 4)
			if hasLiveOmnibar {
				action = .markPending
			} else if let built = OmnibarResultBuilder.buildQueryResults(
				omnibarCandidates: [], omnibarDone: true, context: makeContext()
			) {
				commitBuiltResults(built, markDone: true)
				action = .present(built)
			} else {
				entries = []
				entryKeys = []
				presentedQueryID = nil
				action = .markPending
			}
		}

		guard hasLiveOmnibar, let omnibar = omnibarHandle else {
			return (action, nil)
		}
		let status = text.withCString {
			engineGateway.api.pointee.omnibar_query?(
				omnibar, queryID, $0, cursorUTF8, activeTabHandle ?? 0
			) ?? RI_UNSUPPORTED
		}
		return (action, status)
	}

	func cancelQuery(omnibarHandle: ri_handle?) {
		clearState()
		queryID &+= 1
		if let omnibarHandle, omnibarHandle != 0 {
			_ = engineGateway.api.pointee.omnibar_cancel?(omnibarHandle)
		}
	}

	func receiveCompletion(
		_ snapshotPtr: UnsafePointer<ri_omnibar_snapshot>,
		activeOmnibarHandle: ri_handle?,
		isAnyOmnibarOpen: Bool,
		activeURL: String?,
		makeContext: () -> OmnibarBuildContext
	) -> OmnibarCompletionOutcome {
		let hasMetadata = engineGateway.sdkBridge.hasOmnibarMetadataAPI
		let header = OmnibarRanking.parseSnapshotHeader(from: snapshotPtr, hasOmnibarMetadataAPI: hasMetadata)
		guard header.session == activeOmnibarHandle,
		      header.requestID == queryID,
		      header.generation > snapshotGeneration,
		      isAnyOmnibarOpen else {
			return .ignoredStale
		}
		snapshotGeneration = header.generation
		let candidates = OmnibarRanking.parseCandidates(from: header, hasOmnibarMetadataAPI: hasMetadata)
		let trimmedQuery = lastQueryText.trimmingCharacters(in: .whitespacesAndNewlines)

		if trimmedQuery.isEmpty {
			resultsDone = true
			var built: OmnibarBuiltResults?
			if !candidates.isEmpty {
				let res = OmnibarResultBuilder.buildZeroQueryResults(omnibarCandidates: candidates, context: makeContext())
				commitBuiltResults(res, markDone: true)
				built = res
			}
			return .present(results: built, autoSubmitNewTab: consumePendingSubmit(done: header.done))
		}

		if OmnibarRanking.isInitialActiveURLQuery(trimmedQuery, activeURL: activeURL) {
			let res = OmnibarResultBuilder.buildActiveURLZeroQueryResults(omnibarCandidates: candidates, context: makeContext())
			commitBuiltResults(res, markDone: true)
			return .present(results: res, autoSubmitNewTab: consumePendingSubmit(done: header.done))
		}

		if candidates.isEmpty && !header.done {
			return .markPending
		}

		resultsDone = true
		guard let res = OmnibarResultBuilder.buildQueryResults(
			omnibarCandidates: candidates, omnibarDone: header.done, context: makeContext()
		) else {
			entries = []
			entryKeys = []
			presentedQueryID = nil
			return .markPending
		}
		commitBuiltResults(res, markDone: true)
		return .present(results: res, autoSubmitNewTab: consumePendingSubmit(done: header.done))
	}

	func resolveSubmission(
		text: String,
		newTab: Bool,
		disposition: CommandBarSubmitDisposition,
		canOpenInSplit: Bool,
		siteSearch: CommandBarSiteSearchEngine?,
		selectedIndex: Int,
		hasExplicitSelection: Bool,
		didRejectInlineCompletion: Bool,
		suppressInlineAutocomplete: Bool,
		suggestions: [CommandBarSuggestion],
		hasOmnibarHandle: Bool,
		isProfileReady: Bool,
		profileID: UUID? = nil
	) -> OmnibarSubmitDecision {
		let effectiveNewTab = (disposition == .newTab) ? true : newTab
		let openInSplit = (disposition == .splitView) && canOpenInSplit
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

		if let activeSearch = siteSearch ?? activeSiteSearch {
			guard !trimmed.isEmpty, let searchURL = activeSearch.searchURL(for: trimmed) else { return .ignore }
			return .navigateURL(url: searchURL, title: trimmed, newTab: effectiveNewTab, openInSplit: openInSplit)
		}

		if trimmed.isEmpty && !entries.indices.contains(selectedIndex) { return .ignore }

		let hasReadyEntry = presentedQueryID == queryID
			&& entries.indices.contains(selectedIndex)
			&& (resultsDone || hasExplicitSelection || !hasOmnibarHandle)
		let rejectedInline = !hasExplicitSelection && (didRejectInlineCompletion || suppressInlineAutocomplete)
		var shouldBypassOmnibarWait = false

		if hasReadyEntry {
			switch entries[selectedIndex] {
			case .switchToTab(let itemID, _, _):
				return .switchToTab(itemID: itemID, openInSplit: openInSplit)
			case .action(let command, _):
				return .performAction(command)
			case .archive(let archiveID, _, _):
				return .restoreArchive(archiveID: archiveID)
			case .omnibar(let candidateID, let candidateURL, let candidateTitle, let entryIsSearch, let isExtensionOmnibox):
				let selectedSuggestion = suggestions.indices.contains(selectedIndex) ? suggestions[selectedIndex] : nil
				let isSearchCandidate = !isExtensionOmnibox && (entryIsSearch || selectedSuggestion?.kind == .search)
				let isRejectedURLCandidate: Bool = {
					guard !isExtensionOmnibox, rejectedInline, !trimmed.isEmpty, !isSearchCandidate else { return false }
					if OmnibarRanking.isDirectURLInput(trimmed),
					   let directURL = OmnibarRanking.fallbackNavigationURL(for: trimmed, preferences: preferences, profileID: profileID),
					   let directCanonical = FaviconStore.canonicalURL(directURL),
					   let candidateCanonical = FaviconStore.canonicalURL(candidateURL),
					   directCanonical == candidateCanonical {
						return false
					}
					return true
				}()

				if openInSplit, !isExtensionOmnibox, !candidateURL.isEmpty {
					return .navigateURL(url: candidateURL, title: candidateTitle, newTab: effectiveNewTab, openInSplit: true)
				}

				if isRejectedURLCandidate {
					if !OmnibarRanking.isDirectURLInput(trimmed),
					   preferences.usesCustomSearchURLRouting(forProfileID: profileID),
					   let configuredURL = preferences.searchURL(for: trimmed, profileID: profileID) {
						return .navigateURL(url: configuredURL, title: trimmed, newTab: effectiveNewTab, openInSplit: false)
					}
					if !OmnibarRanking.isDirectURLInput(trimmed),
					   isProfileReady, hasOmnibarHandle,
					   let searchIndex = suggestions.indices.first(where: { idx in
					   	guard entries.indices.contains(idx), case .omnibar = entries[idx] else { return false }
					   	return suggestions[idx].kind == .search
					   		&& suggestions[idx].title.trimmingCharacters(in: .whitespacesAndNewlines)
					   			.caseInsensitiveCompare(trimmed) == .orderedSame
					   }),
					   case let .omnibar(searchCandidateID, searchURL, searchTitle, _, _) = entries[searchIndex] {
						return .acceptOmnibarCandidate(
							generation: snapshotGeneration, candidateID: searchCandidateID,
							url: searchURL, title: searchTitle.isEmpty ? trimmed : searchTitle,
							newTab: effectiveNewTab, isExtensionOmnibox: false
						)
					}
					shouldBypassOmnibarWait = true
					break
				}

				if isSearchCandidate, preferences.usesCustomSearchURLRouting(forProfileID: profileID) {
					let queryText = candidateTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
						? trimmed : candidateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
					if let configuredURL = preferences.searchURL(for: queryText, profileID: profileID) {
						return .navigateURL(url: configuredURL, title: queryText, newTab: effectiveNewTab, openInSplit: false)
					}
				}

				if isProfileReady && hasOmnibarHandle {
					return .acceptOmnibarCandidate(
						generation: snapshotGeneration, candidateID: candidateID,
						url: candidateURL, title: candidateTitle.isEmpty ? text : candidateTitle,
						newTab: effectiveNewTab, isExtensionOmnibox: isExtensionOmnibox
					)
				}
			}
		}

		if !shouldBypassOmnibarWait && hasOmnibarHandle && isProfileReady {
			pendingSubmit = effectiveNewTab
			return .waitForOmnibar(newTab: effectiveNewTab)
		}

		guard let fallbackURL = OmnibarRanking.fallbackNavigationURL(for: trimmed, preferences: preferences, profileID: profileID) else {
			return .ignore
		}
		return .navigateURL(url: fallbackURL, title: trimmed, newTab: effectiveNewTab, openInSplit: openInSplit)
	}

	private func commitBuiltResults(_ built: OmnibarBuiltResults, markDone: Bool) {
		entries = built.entries
		entryKeys = built.keys
		presentedQueryID = queryID
		if markDone { resultsDone = true }
	}

	private func consumePendingSubmit(done: Bool) -> Bool? {
		if let newTab = pendingSubmit, !entries.isEmpty {
			pendingSubmit = nil
			return newTab
		}
		if done && entries.isEmpty { pendingSubmit = nil }
		return nil
	}
}
