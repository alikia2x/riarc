import AppKit
import Foundation

struct OmnibarBuildContext {
	let surface: OmnibarSurface
	let queryText: String
	let activeItem: SidebarItemRecord?
	let activeSpace: SpaceRecord?
	let activeProfileID: UUID?
	let activeSplitMembers: [SidebarItemRecord]
	let spaces: [SpaceRecord]
	let items: [SidebarItemRecord]
	let liveItemIDs: Set<UUID>
	let extensionNamesByID: [String: String]
	let builtInActions: [OmnibarBuiltInAction]
	let archiveMatches: [ArchiveRecord]
	let selectedKey: String?
	let selectedArchiveID: UUID?
}

struct OmnibarBuiltResults {
	let entries: [OmnibarEntry]
	let keys: [String]
	let suggestions: [CommandBarSuggestion]
	let selectedIndex: Int
	let preserveExplicitSelection: Bool
}

/// Unified Omnibar result assembly shared across Command Bar and Inline URL Bar.
enum OmnibarResultBuilder {
	private struct ResultAccumulator {
		var entries: [OmnibarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var includedItemIDs = Set<UUID>()
		var seenURLs = Set<String>()
		var seenTabURLs = Set<String>()

		mutating func append(entry: OmnibarEntry, key: String, suggestion: CommandBarSuggestion) {
			entries.append(entry)
			keys.append(key)
			suggestions.append(suggestion)
		}

		@discardableResult
		mutating func appendTab(
			_ candidate: OmnibarRankedTabCandidate,
			activeProfileID: UUID?,
			dedupeAgainstSeenURLs: Bool,
			dedupeAgainstTabURLs: Bool = false
		) -> Bool {
			let item = candidate.item
			guard includedItemIDs.insert(item.id).inserted else { return false }
			let url = item.effectiveURL ?? ""
			if let normalized = FaviconStore.canonicalURL(url) {
				if dedupeAgainstTabURLs && seenTabURLs.contains(normalized) { return false }
				if dedupeAgainstSeenURLs && seenURLs.contains(normalized) { return false }
				seenTabURLs.insert(normalized)
				seenURLs.insert(normalized)
			}
			let title = item.displayTitle
			let host = URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? ""
			let favKey = OmnibarRanking.faviconKey(
				for: url, itemProfileID: item.profileID, activeProfileID: activeProfileID
			) ?? "tab:\(item.id.uuidString)"
			append(
				entry: .switchToTab(itemID: item.id, title: title, url: url),
				key: "switch\n" + item.id.uuidString,
				suggestion: CommandBarSuggestion(
					title: title, detail: host,
					kind: .switchToTab(spaceName: candidate.spaceName), faviconKey: favKey
				)
			)
			return true
		}

		@discardableResult
		mutating func appendOmnibar(
			_ candidate: OmnibarParsedCandidate,
			extensionNamesByID: [String: String],
			normalizedActiveURL: String?,
			allowDuplicateSearch: Bool,
			checkExtensionOmnibox: Bool
		) -> Bool {
			let address = candidate.url
			let contents = candidate.contents
			let description = candidate.description
			let isSearch = candidate.isSearch
			let fillIntoEdit = candidate.fillIntoEdit

			if checkExtensionOmnibox, isSearch,
			   let components = URLComponents(string: address),
			   components.scheme?.lowercased() == "chrome-extension",
			   let extID = components.host, !extID.isEmpty {
				let extName = extensionNamesByID[extID] ?? "Extension"
				let title = !contents.isEmpty ? contents : (!description.isEmpty ? description : extName)
				let detail = (!description.isEmpty && description != title) ? description : ""
				append(
					entry: .omnibar(
						candidateID: candidate.candidateID, url: address, title: title,
						isSearch: false, isExtensionOmnibox: true
					),
					key: "extomnibar\n" + address + "\n" + fillIntoEdit + "\n" + title,
					suggestion: CommandBarSuggestion(
						title: title, detail: detail,
						kind: .extensionOmnibox(extensionName: extName),
						faviconKey: "ext:\(extID)",
						fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
						inlineAutocompletion: nil,
						matchCategory: candidate.category
					)
				)
				return true
			}

			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				if seenURLs.contains(normalized) { return false }
				seenURLs.insert(normalized)
			} else if isSearch, !allowDuplicateSearch,
			          OmnibarRanking.shouldSkipDuplicateSearchCandidate(
						contents: contents, seenURLs: seenURLs, normalizedActiveURL: normalizedActiveURL
			          ) {
				return false
			}

			let title = (isSearch || description.isEmpty) ? contents : description
			append(
				entry: .omnibar(candidateID: candidate.candidateID, url: address, title: title, isSearch: isSearch),
				key: "omnibar\n" + address + "\n" + fillIntoEdit,
				suggestion: CommandBarSuggestion(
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
			return true
		}

		func finalize(selectedKey: String?) -> OmnibarBuiltResults {
			let matchedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
			return OmnibarBuiltResults(
				entries: entries, keys: keys, suggestions: suggestions,
				selectedIndex: matchedIndex ?? 0, preserveExplicitSelection: matchedIndex != nil
			)
		}
	}

	static func buildZeroQueryResults(
		omnibarCandidates: [OmnibarParsedCandidate],
		context: OmnibarBuildContext
	) -> OmnibarBuiltResults {
		var acc = ResultAccumulator()
		let isInlinePopup = (context.surface == .inlineURLBar)
		let tabLimit = isInlinePopup ? 6 : 4
		for candidate in OmnibarRanking.rankedTabCandidates(matching: nil, context: context).prefix(tabLimit) {
			acc.appendTab(candidate, activeProfileID: context.activeProfileID, dedupeAgainstSeenURLs: false)
		}
		if !isInlinePopup {
			for action in context.builtInActions {
				acc.append(
					entry: .action(command: action.command, title: action.title),
					key: "action\n" + action.title,
					suggestion: CommandBarSuggestion(
						title: action.title, detail: "", kind: .action(symbol: action.symbol), faviconKey: nil
					)
				)
			}
		}
		let totalCap = isInlinePopup ? 6 : 8
		for candidate in omnibarCandidates where acc.entries.count < totalCap {
			acc.appendOmnibar(
				candidate, extensionNamesByID: context.extensionNamesByID,
				normalizedActiveURL: nil, allowDuplicateSearch: true, checkExtensionOmnibox: false
			)
		}
		return acc.finalize(selectedKey: context.selectedKey)
	}

	static func buildActiveURLZeroQueryResults(
		omnibarCandidates: [OmnibarParsedCandidate],
		context: OmnibarBuildContext
	) -> OmnibarBuiltResults {
		var acc = ResultAccumulator()
		let activeURL = context.activeItem?.effectiveURL ?? ""
		let normalizedActiveURL = FaviconStore.canonicalURL(activeURL)

		if let activeItem = context.activeItem {
			let isSplit = context.activeSplitMembers.count >= 2
			let splitSummaries: [CommandBarSplitPaneSummary]? = isSplit ? context.activeSplitMembers.map { member in
				let favKey = FaviconStore.canonicalURL(member.effectiveURL ?? "") ?? "tab:\(member.id.uuidString)"
				return CommandBarSplitPaneSummary(title: member.displayTitle, faviconKey: favKey)
			} : nil

			if isSplit {
				for member in context.activeSplitMembers {
					acc.includedItemIDs.insert(member.id)
					if let url = member.effectiveURL, let canonical = FaviconStore.canonicalURL(url) {
						acc.seenURLs.insert(canonical)
					}
				}
			} else {
				acc.includedItemIDs.insert(activeItem.id)
				if let normalizedActiveURL { acc.seenURLs.insert(normalizedActiveURL) }
			}

			let favKey = normalizedActiveURL ?? "tab:\(activeItem.id.uuidString)"
			let combinedSplitTitle = splitSummaries.map { $0.map(\.title).joined(separator: " | ") }
			if let matched = omnibarCandidates.first(where: {
				!$0.isSearch && normalizedActiveURL != nil && FaviconStore.canonicalURL($0.url) == normalizedActiveURL
			}) {
				let address = matched.url.isEmpty ? activeURL : matched.url
				let singleTitle = activeItem.displayTitle.isEmpty
					? (matched.description.isEmpty ? address : matched.description)
					: activeItem.displayTitle
				let title = combinedSplitTitle ?? singleTitle
				let fillIntoEdit = matched.fillIntoEdit.isEmpty ? address : matched.fillIntoEdit
				acc.append(
					entry: .omnibar(candidateID: matched.candidateID, url: address, title: title, isSearch: false),
					key: "omnibar\n" + address + "\n" + fillIntoEdit,
					suggestion: CommandBarSuggestion(
						title: title, detail: "", kind: .web, faviconKey: favKey,
						fillIntoEdit: fillIntoEdit.isEmpty ? nil : fillIntoEdit,
						inlineAutocompletion: matched.inlineAutocompletion,
						matchCategory: matched.category, splitPanes: splitSummaries
					)
				)
			} else {
				let title = combinedSplitTitle ?? activeItem.displayTitle
				acc.append(
					entry: .switchToTab(itemID: activeItem.id, title: title, url: activeURL),
					key: "switch\n" + activeItem.id.uuidString,
					suggestion: CommandBarSuggestion(
						title: title, detail: "", kind: .web, faviconKey: favKey, splitPanes: splitSummaries
					)
				)
			}
		}

		for candidate in OmnibarRanking.rankedTabCandidates(matching: nil, context: context) where acc.entries.count < 5 {
			acc.appendTab(candidate, activeProfileID: context.activeProfileID, dedupeAgainstSeenURLs: true)
		}
		for candidate in omnibarCandidates where acc.entries.count < 6 {
			acc.appendOmnibar(
				candidate, extensionNamesByID: context.extensionNamesByID,
				normalizedActiveURL: normalizedActiveURL, allowDuplicateSearch: false, checkExtensionOmnibox: false
			)
		}
		return acc.finalize(selectedKey: context.selectedKey)
	}

	static func buildQueryResults(
		omnibarCandidates: [OmnibarParsedCandidate],
		omnibarDone: Bool,
		context: OmnibarBuildContext
	) -> OmnibarBuiltResults? {
		let maxSuggestions = 6
		let trimmedQuery = context.queryText.trimmingCharacters(in: .whitespacesAndNewlines)
		let matchedTabs = trimmedQuery.isEmpty ? [] : OmnibarRanking.rankedTabCandidates(matching: trimmedQuery, context: context)
		let normalizedActiveURL = context.activeItem?.effectiveURL.flatMap { FaviconStore.canonicalURL($0) }
		let selectedArchive = context.selectedArchiveID.flatMap { id in context.archiveMatches.first { $0.id == id } }

		var acc = ResultAccumulator()
		let primaryIdx: Int?
		if !trimmedQuery.isEmpty, !omnibarCandidates.isEmpty {
			let idx = omnibarCandidates.firstIndex(where: { $0.isDefault }) ?? 0
			_ = acc.appendOmnibar(
				omnibarCandidates[idx], extensionNamesByID: context.extensionNamesByID,
				normalizedActiveURL: normalizedActiveURL, allowDuplicateSearch: true, checkExtensionOmnibox: true
			)
			primaryIdx = idx
		} else {
			primaryIdx = nil
		}

		let matchedSpaces = trimmedQuery.isEmpty
			? []
			: OmnibarRanking.rankedSpaceMatches(for: trimmedQuery, spaces: context.spaces, activeSpaceID: context.activeSpace?.id)
		var includedSpaceIDs = Set<UUID>()
		func appendFocusSpace(_ match: OmnibarRankedSpaceMatch) {
			guard acc.entries.count < maxSuggestions, includedSpaceIDs.insert(match.space.id).inserted else { return }
			let actionTitle = "Focus on \(match.space.name)"
			acc.append(
				entry: .action(command: .selectSpace(match.oneBasedIndex), title: actionTitle),
				key: "focus-space\n" + match.space.id.uuidString,
				suggestion: CommandBarSuggestion(
					title: actionTitle, detail: "", kind: .action(symbol: "arrow.right"),
					faviconKey: SidebarInlineURLBarView.encodeFocusSpacePayload(match.space)
				)
			)
		}

		let remainingOmnibar = omnibarCandidates.enumerated().filter { $0.offset != primaryIdx }.map(\.element)
		var consumedSearchFallbackIndex: Int?
		let hasStrongSpaceMatch = matchedSpaces.first?.isStrongPrefix == true
		if hasStrongSpaceMatch {
			if let pIdx = primaryIdx, !omnibarCandidates[pIdx].isSearch,
			   let searchIdx = remainingOmnibar.firstIndex(where: { $0.isSearch }),
			   acc.entries.count < maxSuggestions {
				if acc.appendOmnibar(
					remainingOmnibar[searchIdx], extensionNamesByID: context.extensionNamesByID,
					normalizedActiveURL: normalizedActiveURL, allowDuplicateSearch: false, checkExtensionOmnibox: true
				) {
					consumedSearchFallbackIndex = searchIdx
				}
			}
			if let topSpace = matchedSpaces.first { appendFocusSpace(topSpace) }
		}

		if !trimmedQuery.isEmpty && acc.entries.count < maxSuggestions {
			for action in context.builtInActions where acc.entries.count < maxSuggestions {
				let matches = (action.command == .openImportWizard)
					? OmnibarRanking.matchesImportWizardAction(query: trimmedQuery)
					: OmnibarRanking.matchesBuiltInAction(query: trimmedQuery, keywords: action.keywords)
				guard matches else { continue }
				let detail = action.command == .openImportWizard ? "Bring over data from another browser" : ""
				acc.append(
					entry: .action(command: action.command, title: action.title),
					key: "action\n" + action.title,
					suggestion: CommandBarSuggestion(
						title: action.title, detail: detail, kind: .action(symbol: action.symbol), faviconKey: nil
					)
				)
			}
		}

		let unconsumedOmnibar = remainingOmnibar.enumerated()
			.filter { $0.offset != consumedSearchFallbackIndex }.map(\.element)
		let hasTrailingSpaceMatch = !matchedSpaces.isEmpty && !hasStrongSpaceMatch
		let reservedForTrailingSpace = hasTrailingSpaceMatch ? 1 : 0
		let initialTabCap = unconsumedOmnibar.isEmpty
			? max(0, maxSuggestions - reservedForTrailingSpace - acc.entries.count)
			: min(matchedTabs.count, 3)

		let reservedForArchive = selectedArchive != nil ? 1 : 0
		let tabSlotLimit = min(acc.entries.count + initialTabCap, maxSuggestions - reservedForArchive - reservedForTrailingSpace)
		for candidate in matchedTabs where acc.entries.count < tabSlotLimit {
			acc.appendTab(candidate, activeProfileID: context.activeProfileID, dedupeAgainstSeenURLs: false, dedupeAgainstTabURLs: true)
		}

		let remainingForOmnibar = max(0, maxSuggestions - reservedForTrailingSpace - acc.entries.count)
		let omnibarPreviewLimit = max(0, remainingForOmnibar - 1)
		let selectedArchiveDuplicatedInPreview: Bool = selectedArchive.flatMap { FaviconStore.canonicalURL($0.url) }.map { norm in
			acc.seenURLs.contains(norm) || unconsumedOmnibar.prefix(omnibarPreviewLimit).contains {
				!$0.isSearch && FaviconStore.canonicalURL($0.url) == norm
			}
		} ?? false
		let omnibarLimit = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview)
			? omnibarPreviewLimit : remainingForOmnibar

		var addedOmnibar = 0
		for candidate in unconsumedOmnibar where addedOmnibar < omnibarLimit && acc.entries.count < maxSuggestions - reservedForTrailingSpace {
			if acc.appendOmnibar(
				candidate, extensionNamesByID: context.extensionNamesByID,
				normalizedActiveURL: normalizedActiveURL, allowDuplicateSearch: false, checkExtensionOmnibox: true
			) {
				addedOmnibar += 1
			}
		}

		let reserveSlotForArchive = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview) ? 1 : 0
		let remainingTabLimit = max(0, maxSuggestions - reserveSlotForArchive - reservedForTrailingSpace)
		for candidate in matchedTabs where acc.entries.count < remainingTabLimit {
			acc.appendTab(candidate, activeProfileID: context.activeProfileID, dedupeAgainstSeenURLs: false, dedupeAgainstTabURLs: true)
		}

		if hasTrailingSpaceMatch, let topSpace = matchedSpaces.first { appendFocusSpace(topSpace) }
		for extraSpace in matchedSpaces.dropFirst() where acc.entries.count < maxSuggestions - reserveSlotForArchive {
			appendFocusSpace(extraSpace)
		}

		var needsReservedArchiveSlot = selectedArchive.map { archive in
			FaviconStore.canonicalURL(archive.url).map { !acc.seenURLs.contains($0) } ?? true
		} ?? false

		for archive in context.archiveMatches where acc.entries.count < maxSuggestions {
			let isSelected = archive.id == selectedArchive?.id
			if !isSelected && needsReservedArchiveSlot && acc.entries.count + 1 >= maxSuggestions { continue }
			let normalized = FaviconStore.canonicalURL(archive.url)
			if let normalized, acc.seenURLs.contains(normalized) {
				if isSelected { needsReservedArchiveSlot = false }
				continue
			}
			if let normalized { acc.seenURLs.insert(normalized) }
			if isSelected { needsReservedArchiveSlot = false }
			let title = archive.title.isEmpty ? archive.url : archive.title
			let detail = URL(string: archive.url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? archive.url
			acc.append(
				entry: .archive(archiveID: archive.id, url: archive.url, title: title),
				key: "archive\n" + archive.id.uuidString,
				suggestion: CommandBarSuggestion(title: title, detail: detail, kind: .archive, faviconKey: normalized)
			)
		}

		if acc.entries.isEmpty && !omnibarDone { return nil }
		return acc.finalize(selectedKey: context.selectedKey)
	}
}
