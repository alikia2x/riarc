import AppKit

enum HistoryLibraryTests {
	static func runAll() {
		testDateRangePresetFilteringAcrossMultiYearHistory()
		testSiteSearchOperatorAndDomainFiltering()
		testByDateBucketingAndSameDomainClustering()
		testBySiteGroupingAndNormalization()
		testMultiSelectStateMachine()
		testDeleteAllFromSiteRemovesOnlyMatchingDomain()
		testArchivedTabsCrossReferenceAndCrossSearch()
		testExpandedFullHistoryWindowHeadlessLifecycle()
	}

	// MARK: - Helpers

	private static func makeUTCCalendar() -> Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		return calendar
	}

	private static func makeEntry(
		url: String,
		title: String,
		visitedAt: Date,
		visitMicros: Int64,
		visitCount: Int = 1
	) -> HistoryStreamItem {
		HistoryStreamItem(
			url: url,
			title: title,
			visitedAt: visitedAt,
			visitTimeMicroseconds: visitMicros,
			visitCount: visitCount
		)
	}

	private final class StubHistoryDataSource: SidebarHistoryDataSource {
		var entries: [HistoryStreamItem]
		var openedURLs: [String] = []
		var deletedURLs: [(String, UUID)] = []
		var clearedProfiles: [UUID] = []
		var queries: [(String, Int64, UInt32)] = []
		weak var viewModel: SidebarHistoryViewModel?

		init(entries: [HistoryStreamItem]) {
			self.entries = entries
		}

		func supportsLiveHistoryQueries(for profileID: UUID) -> Bool { true }

		func queryHistory(
			requestID: UInt64,
			profileID: UUID,
			query: String,
			endTimeMicroseconds: Int64,
			maxCount: UInt32
		) -> Bool {
			queries.append((query, endTimeMicroseconds, maxCount))
			let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			let matching = entries.filter { item in
				guard !trimmed.isEmpty else { return true }
				let terms = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
				let title = item.title.lowercased()
				let url = item.url.lowercased()
				return terms.allSatisfy { title.contains($0) || url.contains($0) }
			}
			viewModel?.receiveHistoryPage(
				profileID: profileID,
				requestID: requestID,
				entries: Array(matching.prefix(Int(maxCount))),
				nextEndTimeMicroseconds: 0,
				hasMore: false
			)
			return true
		}

		func cancelHistoryQueries(for profileID: UUID) {}

		func openHistoryURL(_ url: String) {
			openedURLs.append(url)
		}

		func deleteHistoryURL(_ url: String, profileID: UUID) {
			deletedURLs.append((url, profileID))
			entries.removeAll { $0.url == url }
			viewModel?.removeURLFromStream(url, profileID: profileID)
		}

		func clearHistory(for profileID: UUID) {
			clearedProfiles.append(profileID)
			entries.removeAll()
			viewModel?.handleHistoryCleared(profileID: profileID)
		}

		func cachedFavicon(for url: String, profileID: UUID) -> NSImage? { nil }
	}

	// MARK: - 1. Date-range preset filtering (unlimited >90-day history)

	static func testDateRangePresetFilteringAcrossMultiYearHistory() {
		let calendar = makeUTCCalendar()
		let refDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15, minute: 0))!

		let today = makeEntry(
			url: "https://github.com/org/repo/pull/1",
			title: "Today PR",
			visitedAt: refDate.addingTimeInterval(-600),
			visitMicros: 600
		)
		let fiveDaysAgo = makeEntry(
			url: "https://swift.org/documentation",
			title: "Swift Docs",
			visitedAt: calendar.date(byAdding: .day, value: -5, to: refDate)!,
			visitMicros: 500
		)
		let twentyDaysAgo = makeEntry(
			url: "https://developer.apple.com/documentation/appkit",
			title: "AppKit",
			visitedAt: calendar.date(byAdding: .day, value: -20, to: refDate)!,
			visitMicros: 400
		)
		let hundredTwentyDaysAgo = makeEntry(
			url: "https://chromium.googlesource.com/chromium/src",
			title: "Chromium Source (120d ago)",
			visitedAt: calendar.date(byAdding: .day, value: -120, to: refDate)!,
			visitMicros: 300
		)
		let priorYear = makeEntry(
			url: "https://archive.example.org/2025-notes",
			title: "2025 Research Notes",
			visitedAt: calendar.date(from: DateComponents(year: 2025, month: 8, day: 12, hour: 10))!,
			visitMicros: 200
		)

		let allEntries = [today, fiveDaysAgo, twentyDaysAgo, hundredTwentyDaysAgo, priorYear]
		let emptyQuery = HistorySearchQuery.parse("")

		let allFiltered = HistoryBrowserEngine.filterEntries(allEntries, query: emptyQuery, dateRange: .all, relativeTo: refDate, calendar: calendar)
		precondition(allFiltered.count == 5, "All preset must preserve multi-year >90-day entries")

		let todayFiltered = HistoryBrowserEngine.filterEntries(allEntries, query: emptyQuery, dateRange: .today, relativeTo: refDate, calendar: calendar)
		precondition(todayFiltered.map(\.id) == [today.id], "Today preset must return only today's visits")

		let sevenDaysFiltered = HistoryBrowserEngine.filterEntries(allEntries, query: emptyQuery, dateRange: .past7Days, relativeTo: refDate, calendar: calendar)
		precondition(sevenDaysFiltered.map(\.id) == [today.id, fiveDaysAgo.id], "7 Days preset must return visits within 7 days")

		let thirtyDaysFiltered = HistoryBrowserEngine.filterEntries(allEntries, query: emptyQuery, dateRange: .past30Days, relativeTo: refDate, calendar: calendar)
		precondition(thirtyDaysFiltered.map(\.id) == [today.id, fiveDaysAgo.id, twentyDaysAgo.id], "30 Days preset must return visits within 30 days")

		let thisYearFiltered = HistoryBrowserEngine.filterEntries(allEntries, query: emptyQuery, dateRange: .thisYear, relativeTo: refDate, calendar: calendar)
		precondition(
			thisYearFiltered.map(\.id) == [today.id, fiveDaysAgo.id, twentyDaysAgo.id, hundredTwentyDaysAgo.id],
			"This Year preset must include >90-day entries from the same calendar year and exclude prior year"
		)
	}

	// MARK: - 3. site: search operator & domain filtering

	static func testSiteSearchOperatorAndDomainFiltering() {
		let now = Date(timeIntervalSince1970: 1_798_000_000)
		let ghRoot = makeEntry(url: "https://github.com/riarc/browser", title: "RiArc Repo", visitedAt: now, visitMicros: 5)
		let ghSub = makeEntry(url: "https://docs.github.com/en/actions", title: "GitHub Actions", visitedAt: now.addingTimeInterval(-10), visitMicros: 4)
		let ghWWW = makeEntry(url: "https://www.github.com/apple/swift", title: "Swift Compiler", visitedAt: now.addingTimeInterval(-20), visitMicros: 3)
		let lookalike = makeEntry(url: "https://mygithub.com/swift", title: "Lookalike Swift", visitedAt: now.addingTimeInterval(-30), visitMicros: 2)
		let other = makeEntry(url: "https://apple.com/swift", title: "Apple Swift", visitedAt: now.addingTimeInterval(-40), visitMicros: 1)

		let entries = [ghRoot, ghSub, ghWWW, lookalike, other]

		let siteOnly = HistorySearchQuery.parse("site:www.GitHub.com")
		precondition(siteOnly.siteFilters == ["github.com"], "site: parser must normalize www. and casing")
		precondition(siteOnly.textTerms.isEmpty)
		precondition(siteOnly.backendQuery(selectedSite: nil) == "github.com", "backendQuery must strip site: operator for Chromium HistoryService")

		let siteMatches = HistoryBrowserEngine.filterEntries(entries, query: siteOnly)
		precondition(
			siteMatches.map(\.id) == [ghRoot.id, ghSub.id, ghWWW.id],
			"site:github.com must match bare domain, www., and subdomains, while rejecting lookalike host mygithub.com"
		)

		let combined = HistorySearchQuery.parse("site:github.com swift")
		precondition(combined.backendQuery(selectedSite: nil) == "github.com swift")
		let combinedMatches = HistoryBrowserEngine.filterEntries(entries, query: combined)
		precondition(
			combinedMatches.map(\.id) == [ghWWW.id],
			"site:github.com swift must enforce both domain and text terms"
		)

		// Clicking a domain badge sets selectedSiteFilter, combining with free text search.
		let textOnly = HistorySearchQuery.parse("actions")
		let chipFiltered = HistoryBrowserEngine.filterEntries(entries, query: textOnly, selectedSite: "github.com")
		precondition(
			chipFiltered.map(\.id) == [ghSub.id],
			"selectedSiteFilter must narrow results to matching domain/subdomains"
		)
	}

	// MARK: - 4. By-Date bucketing & automatic same-domain visit clustering

	static func testByDateBucketingAndSameDomainClustering() {
		let calendar = makeUTCCalendar()
		let refDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 16, minute: 0))!
		let yesterday = calendar.date(byAdding: .day, value: -1, to: refDate)!
		let fourDaysAgo = calendar.date(byAdding: .day, value: -4, to: refDate)!
		let lastMonth = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
		let priorYear = calendar.date(from: DateComponents(year: 2025, month: 10, day: 5, hour: 9))!

		// Today: 3 consecutive github.com visits, then 1 apple.com, then 1 github.com (must NOT merge across apple.com).
		let t1 = makeEntry(url: "https://github.com/org/repo/pull/101", title: "PR #101", visitedAt: refDate.addingTimeInterval(-60), visitMicros: 100)
		let t2 = makeEntry(url: "https://www.github.com/org/repo/issues/42", title: "Issue #42", visitedAt: refDate.addingTimeInterval(-120), visitMicros: 99)
		let t3 = makeEntry(url: "https://github.com/org/repo/commits", title: "Commits", visitedAt: refDate.addingTimeInterval(-180), visitMicros: 98)
		let t4 = makeEntry(url: "https://developer.apple.com/swiftui", title: "SwiftUI", visitedAt: refDate.addingTimeInterval(-240), visitMicros: 97)
		let t5 = makeEntry(url: "https://github.com/notifications", title: "Notifications", visitedAt: refDate.addingTimeInterval(-300), visitMicros: 96)

		let y1 = makeEntry(url: "https://linear.app/issue/1", title: "Linear 1", visitedAt: yesterday, visitMicros: 80)
		let w1 = makeEntry(url: "https://figma.com/file/abc", title: "Figma Spec", visitedAt: fourDaysAgo, visitMicros: 70)
		let m1 = makeEntry(url: "https://arxiv.org/abs/2611.0001", title: "Paper 1", visitedAt: lastMonth, visitMicros: 60)
		let m2 = makeEntry(url: "https://arxiv.org/abs/2611.0002", title: "Paper 2", visitedAt: lastMonth.addingTimeInterval(-600), visitMicros: 59)
		let py1 = makeEntry(url: "https://sqlite.org/fts5.html", title: "SQLite FTS5", visitedAt: priorYear, visitMicros: 50)

		let sections = HistoryBrowserEngine.buildTimelineSections(
			[t1, t2, t3, t4, t5, y1, w1, m1, m2, py1],
			collapseSameDomainRuns: true,
			relativeTo: refDate,
			calendar: calendar
		)

		precondition(
			sections.map(\.title) == ["Today", "Yesterday", "Earlier This Week", "November 2026", "October 2025"],
			"Timeline must group into Today, Yesterday, Earlier This Week, and Month buckets; got \(sections.map(\.title))"
		)

		// Verify Today nodes: cluster(github.com, 3), entry(developer.apple.com), entry(github.com).
		let todayNodes = sections[0].nodes
		precondition(todayNodes.count == 3, "Expected 1 cluster + 2 single entries in Today; got \(todayNodes.count)")
		if case .cluster(let cluster) = todayNodes[0] {
			precondition(cluster.domain == "github.com" && cluster.pageCount == 3)
			precondition(cluster.entries.map(\.id) == [t1.id, t2.id, t3.id])
		} else {
			preconditionFailure("First Today node must be a collapsed github.com visit cluster")
		}
		if case .entry(let second) = todayNodes[1] {
			precondition(second.id == t4.id)
		} else {
			preconditionFailure("Second Today node must be an unclustered developer.apple.com visit")
		}
		if case .entry(let third) = todayNodes[2] {
			precondition(third.id == t5.id, "Interrupted same-domain run must not merge into earlier cluster")
		} else {
			preconditionFailure("Third Today node must remain a single github.com entry")
		}

		// Verify November 2026 collapsed 2 consecutive arxiv.org visits.
		if case .cluster(let arxivCluster) = sections[3].nodes.first {
			precondition(arxivCluster.domain == "arxiv.org" && arxivCluster.pageCount == 2)
		} else {
			preconditionFailure("Consecutive same-domain visits in month bucket must collapse into a cluster")
		}

		// When filtered to a single site (collapseSameDomainRuns: false), individual entries stay expanded.
		let flatSections = HistoryBrowserEngine.buildTimelineSections(
			[t1, t2, t3],
			collapseSameDomainRuns: false,
			relativeTo: refDate,
			calendar: calendar
		)
		precondition(flatSections.count == 1 && flatSections[0].nodes.count == 3)
	}

	// MARK: - 5. By-Site grouping & domain normalization

	static func testBySiteGroupingAndNormalization() {
		let now = Date(timeIntervalSince1970: 1_798_000_000)
		let e1 = makeEntry(url: "https://github.com/a", title: "A", visitedAt: now, visitMicros: 5, visitCount: 3)
		let e2 = makeEntry(url: "https://www.github.com/b", title: "B", visitedAt: now.addingTimeInterval(-60), visitMicros: 4, visitCount: 4)
		let e3 = makeEntry(url: "https://github.com/c", title: "C", visitedAt: now.addingTimeInterval(-120), visitMicros: 3, visitCount: 2)
		let e4 = makeEntry(url: "https://swift.org/blog", title: "Swift Blog", visitedAt: now.addingTimeInterval(-30), visitMicros: 6, visitCount: 10)
		let e5 = makeEntry(url: "https://apple.com/mac", title: "Mac", visitedAt: now.addingTimeInterval(-200), visitMicros: 1, visitCount: 1)

		let groups = HistoryBrowserEngine.buildSiteGroups([e3, e1, e5, e2, e4])
		precondition(groups.map(\.domain) == ["github.com", "swift.org", "apple.com"], "By-Site must sort by page count then visit count; got \(groups.map(\.domain))")
		precondition(groups[0].pageCount == 3 && groups[0].totalVisitCount == 9)
		precondition(groups[0].entries.map(\.id) == [e1.id, e2.id, e3.id], "Entries inside a site group must be ordered newest-first")
	}

	// MARK: - 6. Multi-select state machine (Cmd+Click / Shift+Click)

	static func testMultiSelectStateMachine() {
		let ordered = ["a", "b", "c", "d", "e"]
		var selection = HistorySelectionState()

		// Plain click is not a multi-select gesture (caller opens the item).
		precondition(!selection.handleClick(entryID: "b", modifiers: [], orderedVisibleIDs: ordered))
		precondition(selection.isEmpty)

		// Cmd+Click selects individual items.
		precondition(selection.handleClick(entryID: "b", modifiers: .command, orderedVisibleIDs: ordered))
		precondition(selection.selectedIDs == ["b"])
		precondition(selection.handleClick(entryID: "d", modifiers: .command, orderedVisibleIDs: ordered))
		precondition(selection.selectedIDs == ["b", "d"])

		// Shift+Click from anchor "d" back to "a" selects contiguous range a..d.
		precondition(selection.handleClick(entryID: "a", modifiers: .shift, orderedVisibleIDs: ordered))
		precondition(selection.selectedIDs == ["a", "b", "c", "d"])

		// Cmd+Click deselects a single item without losing others.
		precondition(selection.handleClick(entryID: "c", modifiers: .command, orderedVisibleIDs: ordered))
		precondition(selection.selectedIDs == ["a", "b", "d"])

		// Pruning drops deleted IDs cleanly.
		selection.prune(keeping: ["a", "e"])
		precondition(selection.selectedIDs == ["a"])
	}

	// MARK: - 7. Delete all from site

	static func testDeleteAllFromSiteRemovesOnlyMatchingDomain() {
		let now = Date(timeIntervalSince1970: 1_798_000_000)
		let profileID = UUID()
		let gh1 = makeEntry(url: "https://github.com/org/one", title: "One", visitedAt: now, visitMicros: 4)
		let gh2 = makeEntry(url: "https://docs.github.com/en/start", title: "Docs", visitedAt: now.addingTimeInterval(-10), visitMicros: 3)
		let ghDup = makeEntry(url: "https://github.com/org/one", title: "One (earlier)", visitedAt: now.addingTimeInterval(-20), visitMicros: 2)
		let other = makeEntry(url: "https://developer.apple.com/xcode", title: "Xcode", visitedAt: now.addingTimeInterval(-30), visitMicros: 1)

		let dataSource = StubHistoryDataSource(entries: [gh1, gh2, ghDup, other])
		let vm = SidebarHistoryViewModel(now: { now })
		vm.searchDebounceInterval = 0
		vm.dataSource = dataSource
		dataSource.viewModel = vm
		vm.syncContext(profileID: profileID, liveSupported: true)
		vm.setVisible(true)
		precondition(vm.entries.count == 4)

		let toDelete = HistoryBrowserEngine.entriesForDomain("github.com", in: vm.entries)
		precondition(toDelete.count == 3, "Domain deletion count must include bare domain and subdomains")

		HistoryBrowserEngine.deleteEntries(toDelete, from: vm)
		precondition(vm.entries.map(\.url) == [other.url], "Deleting all from github.com must remove all github.com visits and preserve other domains")
		precondition(dataSource.deletedURLs.count == 2, "Duplicate URLs in the stream must be deduplicated when invoking deleteHistoryURL")
	}

	// MARK: - 8. Archived Tabs <-> History cross-reference & cross-search

	static func testArchivedTabsCrossReferenceAndCrossSearch() {
		let now = Date(timeIntervalSince1970: 1_798_000_000)
		let profileID = UUID()
		let workSpaceID = UUID()
		let workSpace = SidebarSpaceItem(
			id: workSpaceID,
			profileID: profileID,
			profileName: "Default",
			name: "Work",
			iconName: "briefcase",
			theme: .ocean,
			isActive: true
		)

		let archive1 = ArchiveRecord(
			profileID: profileID,
			spaceID: workSpaceID,
			url: "https://github.com/riarc/browser/",
			title: "RiArc Repo",
			reason: .autoArchived,
			archivedAt: now.addingTimeInterval(-3600)
		)
		let archive2 = ArchiveRecord(
			profileID: profileID,
			spaceID: workSpaceID,
			url: "https://linear.app/team/ENG-42",
			title: "ENG-42",
			reason: .closed,
			archivedAt: now.addingTimeInterval(-7200)
		)

		// History -> Archived Space badge lookup normalizes trailing slashes.
		let lookup = HistoryBrowserEngine.archiveLookup(archives: [archive1, archive2], spaces: [workSpace])
		let matched = lookup[HistoryURLNormalizer.canonicalKey(for: "https://github.com/riarc/browser")]
		precondition(matched?.archive.id == archive1.id, "Trailing slash difference must still match archived tab")
		precondition(matched?.spaceName == "Work" && matched?.spaceIconName == "briefcase")

		// Archived Tabs cross-search activation threshold.
		precondition(!SidebarRecentArchivesView.shouldShowHistoryCrossSearch(query: "", matchingArchiveCount: 0))
		precondition(SidebarRecentArchivesView.shouldShowHistoryCrossSearch(query: "github", matchingArchiveCount: 0))
		precondition(SidebarRecentArchivesView.shouldShowHistoryCrossSearch(query: "github", matchingArchiveCount: 3))
		precondition(!SidebarRecentArchivesView.shouldShowHistoryCrossSearch(query: "github", matchingArchiveCount: 4))

		// Cross-search excludes URLs already present in matching archives and respects site: queries.
		let hSameAsArchive = makeEntry(url: "https://github.com/riarc/browser", title: "RiArc Repo", visitedAt: now, visitMicros: 3)
		let hNewMatch = makeEntry(url: "https://github.com/riarc/sdk", title: "RiArc SDK", visitedAt: now.addingTimeInterval(-60), visitMicros: 2)
		let hOtherSite = makeEntry(url: "https://swift.org/riarc", title: "Swift RiArc", visitedAt: now.addingTimeInterval(-120), visitMicros: 1)

		let crossResults = SidebarRecentArchivesView.crossSearchHistoryEntries(
			from: [hSameAsArchive, hNewMatch, hOtherSite],
			matching: "riarc",
			excludingArchives: [archive1]
		)
		precondition(
			crossResults.map(\.id) == [hNewMatch.id, hOtherSite.id],
			"Cross-search must exclude URLs already shown in matching archives"
		)

		let siteCrossResults = SidebarRecentArchivesView.crossSearchHistoryEntries(
			from: [hSameAsArchive, hNewMatch, hOtherSite],
			matching: "site:github.com riarc",
			excludingArchives: [archive1]
		)
		precondition(
			siteCrossResults.map(\.id) == [hNewMatch.id],
			"Archived Tabs cross-search must also honor site: domain queries"
		)
	}

	// MARK: - 9. Expanded Full-Width History Window Headless Safety

	static func testExpandedFullHistoryWindowHeadlessLifecycle() {
		let now = Date(timeIntervalSince1970: 1_798_000_000)
		let profileID = UUID()
		let dataSource = StubHistoryDataSource(entries: [
			makeEntry(url: "https://github.com/riarc/browser", title: "RiArc", visitedAt: now, visitMicros: 1)
		])
		let historyVM = SidebarHistoryViewModel(now: { now })
		historyVM.searchDebounceInterval = 0
		historyVM.dataSource = dataSource
		dataSource.viewModel = historyVM
		historyVM.syncContext(profileID: profileID, liveSupported: true)

		let sidebarVM = SidebarViewModel()
		let filterState = HistoryBrowserFilterState()

		let controller = StageFullHistoryWindowController.shared
		defer { controller.resetForTesting() }

		precondition(!historyVM.isVisible)
		controller.present(sidebarModel: sidebarVM, historyModel: historyVM, filterState: filterState)
		precondition(controller.isPresented, "Controller must construct hosting window when presented")
		precondition(!controller.isWindowVisibleOnDesktop, "Expanded History window must stay offscreen in headless tests")
		precondition(historyVM.isVisible, "Presenting expanded History must keep history stream visible")

		controller.close()
		precondition(!controller.isPresented)
		precondition(!historyVM.isVisible, "Closing expanded History must release its visibility token")
	}
}
