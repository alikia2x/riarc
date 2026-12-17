import AppKit
import Foundation

struct HistoryStreamItem: Identifiable, Equatable, Hashable {
	let id: String
	let url: String
	let title: String
	let visitedAt: Date
	let visitTimeMicroseconds: Int64
	let visitCount: Int
	let fallbackRecordID: UUID?

	init(
		url: String,
		title: String,
		visitedAt: Date,
		visitTimeMicroseconds: Int64,
		visitCount: Int,
		fallbackRecordID: UUID? = nil
	) {
		self.url = url
		self.title = title
		self.visitedAt = visitedAt
		self.visitTimeMicroseconds = visitTimeMicroseconds
		self.visitCount = max(1, visitCount)
		self.fallbackRecordID = fallbackRecordID
		self.id = "\(visitTimeMicroseconds)|\(url)"
	}

	init(fallbackRecord: HistoryEntryRecord) {
		let micros = Int64((fallbackRecord.lastVisitedAt.timeIntervalSince1970 * 1_000_000.0).rounded())
		self.init(
			url: fallbackRecord.url,
			title: fallbackRecord.title,
			visitedAt: fallbackRecord.lastVisitedAt,
			visitTimeMicroseconds: micros,
			visitCount: fallbackRecord.visitCount,
			fallbackRecordID: fallbackRecord.id
		)
	}

	var displayTitle: String {
		title.isEmpty ? url : title
	}

	var hostDisplay: String {
		if let parsed = URL(string: url), let host = parsed.host, !host.isEmpty {
			return host
		}
		return url
	}
}

struct HistoryDaySection: Identifiable, Equatable {
	let id: Date
	let dayStart: Date
	let title: String
	let entries: [HistoryStreamItem]
}

protocol SidebarHistoryDataSource: AnyObject {
	func supportsLiveHistoryQueries(for profileID: UUID) -> Bool
	func queryHistory(
		requestID: UInt64,
		profileID: UUID,
		query: String,
		endTimeMicroseconds: Int64,
		maxCount: UInt32
	) -> Bool
	func cancelHistoryQueries(for profileID: UUID)
	func openHistoryURL(_ url: String)
	func deleteHistoryURL(_ url: String, fallbackRecordID: UUID?, profileID: UUID)
	func clearHistory(for profileID: UUID)
	func cachedFavicon(for url: String, profileID: UUID) -> NSImage?
	func requestFavicon(for url: String, profileID: UUID, completion: @escaping (NSImage?) -> Void)
}

extension SidebarHistoryDataSource {
	func requestFavicon(for url: String, profileID: UUID, completion: @escaping (NSImage?) -> Void) {
		completion(cachedFavicon(for: url, profileID: profileID))
	}
}

protocol SidebarHistoryProvider: AnyObject {
	var sidebarHistoryViewModel: SidebarHistoryViewModel { get }
}

final class SidebarHistoryViewModel: ObservableObject {
	static let defaultPageSize: UInt32 = 100

	weak var dataSource: SidebarHistoryDataSource?

	@Published private(set) var entries: [HistoryStreamItem] = []
	@Published private(set) var daySections: [HistoryDaySection] = []
	@Published var searchQuery: String = ""
	@Published private(set) var isLoadingInitial: Bool = false
	@Published private(set) var isLoadingMore: Bool = false
	@Published private(set) var hasMore: Bool = false
	@Published private(set) var isUsingFallback: Bool = false
	@Published private(set) var activeProfileID: UUID?
	@Published private(set) var faviconsByCanonicalURL: [String: NSImage] = [:]

	var pageSize: UInt32 = SidebarHistoryViewModel.defaultPageSize
	var searchDebounceInterval: TimeInterval = 0.12
	var mutationReloadDebounceInterval: TimeInterval = 0.25

	private let now: () -> Date
	private let calendar: Calendar
	private var requestedFaviconKeys: Set<String> = []
	private var faviconGeneration: UInt64 = 0
	private var nextRequestID: UInt64 = 1
	private var inFlightRequestID: UInt64?
	private var inFlightProfileID: UUID?
	private var inFlightIsAppend: Bool = false
	private var nextEndTimeMicroseconds: Int64 = 0
	private var seenEntryIDs: Set<String> = []
	private var fallbackRecords: [HistoryEntryRecord] = []
	private var isHistoryVisible: Bool = false
	var isVisible: Bool { isHistoryVisible }
	var onVisibilityChanged: ((Bool) -> Void)?
	private var isManuallyVisible: Bool = false
	private var visibilityTokens: Set<UUID> = []
	private var loadedPageCount: Int = 0
	private var needsReloadWhenVisible: Bool = false
	private var lastDispatchedSearchQuery: String?
	private var searchDebounceWorkItem: DispatchWorkItem?
	private var mutationReloadWorkItem: DispatchWorkItem?

	init(now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
		self.now = now
		self.calendar = calendar
	}

	deinit {
		searchDebounceWorkItem?.cancel()
		mutationReloadWorkItem?.cancel()
	}

	var trimmedSearchQuery: String {
		searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	var canClearHistory: Bool {
		if isUsingFallback {
			return !fallbackRecords.isEmpty
		}
		return !entries.isEmpty || !trimmedSearchQuery.isEmpty
	}

	func setVisible(_ visible: Bool) {
		isManuallyVisible = visible
		updateCombinedVisibility()
	}

	@discardableResult
	func acquireVisibilityToken() -> UUID {
		let token = UUID()
		visibilityTokens.insert(token)
		updateCombinedVisibility()
		return token
	}

	func releaseVisibilityToken(_ token: UUID) {
		guard visibilityTokens.remove(token) != nil else { return }
		updateCombinedVisibility()
	}

	private func updateCombinedVisibility() {
		let nextVisible = isManuallyVisible || !visibilityTokens.isEmpty
		guard isHistoryVisible != nextVisible else { return }
		isHistoryVisible = nextVisible
		onVisibilityChanged?(nextVisible)
		if nextVisible {
			needsReloadWhenVisible = false
			reload()
		} else {
			searchDebounceWorkItem?.cancel()
			searchDebounceWorkItem = nil
			mutationReloadWorkItem?.cancel()
			mutationReloadWorkItem = nil
			cancelInFlightQuery()
		}
	}

	func updateSearchQuery(_ newValue: String, immediate: Bool = false) {
		if searchQuery != newValue {
			searchQuery = newValue
		}
		let trimmed = trimmedSearchQuery
		if !immediate && lastDispatchedSearchQuery == trimmed && searchDebounceWorkItem == nil {
			return
		}
		searchDebounceWorkItem?.cancel()
		searchDebounceWorkItem = nil

		if isUsingFallback {
			lastDispatchedSearchQuery = trimmed
			applyFallbackEntries()
			return
		}

		guard let profileID = activeProfileID,
		      dataSource?.supportsLiveHistoryQueries(for: profileID) == true else {
			lastDispatchedSearchQuery = trimmed
			applyFallbackEntries()
			return
		}

		if immediate || searchDebounceInterval <= 0 || trimmed.isEmpty {
			reload()
			return
		}

		let workItem = DispatchWorkItem { [weak self] in
			guard let self else { return }
			self.searchDebounceWorkItem = nil
			self.reload()
		}
		searchDebounceWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + searchDebounceInterval, execute: workItem)
	}

	func syncContext(
		profileID: UUID?,
		fallbackEntries: [HistoryEntryRecord],
		liveSupported: Bool
	) {
		let profileChanged = (activeProfileID != profileID)
		let fallbackChanged = (fallbackRecords != fallbackEntries)
		let transitionedToLive = isUsingFallback && liveSupported
		let transitionedToFallback = !isUsingFallback && !liveSupported

		if profileChanged {
			searchDebounceWorkItem?.cancel()
			searchDebounceWorkItem = nil
			mutationReloadWorkItem?.cancel()
			mutationReloadWorkItem = nil
			cancelInFlightQuery()
			activeProfileID = profileID
			clearFaviconCache()
			searchQuery = ""
			lastDispatchedSearchQuery = ""
			fallbackRecords = fallbackEntries
			clearStreamState()
			isUsingFallback = !liveSupported
			if liveSupported {
				if isHistoryVisible {
					needsReloadWhenVisible = false
					reload()
				} else {
					needsReloadWhenVisible = true
				}
			} else {
				applyFallbackEntries()
			}
			return
		}

		fallbackRecords = fallbackEntries

		if transitionedToLive {
			isUsingFallback = false
			if isHistoryVisible {
				needsReloadWhenVisible = false
				reload()
			} else {
				clearStreamState()
				needsReloadWhenVisible = true
			}
		} else if transitionedToFallback {
			cancelInFlightQuery()
			isUsingFallback = true
			applyFallbackEntries()
		} else if isUsingFallback {
			if fallbackChanged {
				applyFallbackEntries()
			}
		} else if isHistoryVisible && needsReloadWhenVisible {
			needsReloadWhenVisible = false
			reload()
		}
	}

	func reload() {
		searchDebounceWorkItem?.cancel()
		searchDebounceWorkItem = nil
		mutationReloadWorkItem?.cancel()
		mutationReloadWorkItem = nil

		guard let profileID = activeProfileID else {
			cancelInFlightQuery()
			clearStreamState()
			return
		}

		guard let dataSource, dataSource.supportsLiveHistoryQueries(for: profileID) else {
			cancelInFlightQuery()
			isUsingFallback = true
			applyFallbackEntries()
			return
		}

		isUsingFallback = false
		cancelInFlightQuery()

		let query = trimmedSearchQuery
		lastDispatchedSearchQuery = query
		let requestID = allocateRequestID()
		inFlightRequestID = requestID
		inFlightProfileID = profileID
		inFlightIsAppend = false
		isLoadingInitial = true
		isLoadingMore = false

		let dispatched = dataSource.queryHistory(
			requestID: requestID,
			profileID: profileID,
			query: query,
			endTimeMicroseconds: 0,
			maxCount: pageSize
		)
		if !dispatched {
			if inFlightRequestID == requestID {
				inFlightRequestID = nil
				inFlightProfileID = nil
				isLoadingInitial = false
			}
			isUsingFallback = true
			applyFallbackEntries()
		}
	}

	func loadMore() {
		guard !isUsingFallback,
		      hasMore,
		      !isLoadingInitial,
		      !isLoadingMore,
		      nextEndTimeMicroseconds > 0,
		      let profileID = activeProfileID,
		      let dataSource,
		      dataSource.supportsLiveHistoryQueries(for: profileID) else {
			return
		}

		mutationReloadWorkItem?.cancel()
		mutationReloadWorkItem = nil

		let requestID = allocateRequestID()
		inFlightRequestID = requestID
		inFlightProfileID = profileID
		inFlightIsAppend = true
		isLoadingMore = true

		let dispatched = dataSource.queryHistory(
			requestID: requestID,
			profileID: profileID,
			query: trimmedSearchQuery,
			endTimeMicroseconds: nextEndTimeMicroseconds,
			maxCount: pageSize
		)
		if !dispatched, inFlightRequestID == requestID {
			inFlightRequestID = nil
			inFlightProfileID = nil
			inFlightIsAppend = false
			isLoadingMore = false
		}
	}

	func receiveHistoryPage(
		profileID: UUID,
		requestID: UInt64,
		entries pageEntries: [HistoryStreamItem],
		nextEndTimeMicroseconds: Int64,
		hasMore: Bool
	) {
		guard activeProfileID == profileID,
		      inFlightProfileID == profileID,
		      inFlightRequestID == requestID else {
			return
		}

		let isAppend = inFlightIsAppend
		inFlightRequestID = nil
		inFlightProfileID = nil
		inFlightIsAppend = false
		isLoadingInitial = false
		isLoadingMore = false
		isUsingFallback = false

		if !isAppend {
			var deduplicated: [HistoryStreamItem] = []
			var seen: Set<String> = []
			deduplicated.reserveCapacity(pageEntries.count)
			for item in pageEntries where seen.insert(item.id).inserted {
				deduplicated.append(item)
			}
			self.entries = deduplicated
			self.seenEntryIDs = seen
			self.loadedPageCount = 1
		} else {
			for item in pageEntries where seenEntryIDs.insert(item.id).inserted {
				self.entries.append(item)
			}
			self.loadedPageCount += 1
		}

		let canContinue = hasMore && nextEndTimeMicroseconds > 0
		self.hasMore = canContinue
		self.nextEndTimeMicroseconds = canContinue ? nextEndTimeMicroseconds : 0
		rebuildSections()
	}

	func openEntry(_ entry: HistoryStreamItem) {
		dataSource?.openHistoryURL(entry.url)
	}

	func deleteEntry(_ entry: HistoryStreamItem) {
		guard let profileID = activeProfileID else { return }
		removeURLFromStream(entry.url, profileID: profileID)
		dataSource?.deleteHistoryURL(
			entry.url,
			fallbackRecordID: entry.fallbackRecordID,
			profileID: profileID
		)
	}

	func removeURLFromStream(_ url: String, profileID: UUID) {
		guard activeProfileID == profileID else { return }
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		let beforeCount = entries.count
		entries.removeAll { $0.url == trimmed }
		fallbackRecords.removeAll { $0.url == trimmed }
		if entries.count != beforeCount {
			seenEntryIDs = Set(entries.map(\.id))
			rebuildSections()
		}
	}

	func clearHistory() {
		guard let profileID = activeProfileID else { return }
		handleHistoryCleared(profileID: profileID)
		dataSource?.clearHistory(for: profileID)
	}

	func handleHistoryCleared(profileID: UUID) {
		guard activeProfileID == profileID else { return }
		searchDebounceWorkItem?.cancel()
		searchDebounceWorkItem = nil
		mutationReloadWorkItem?.cancel()
		mutationReloadWorkItem = nil
		cancelInFlightQuery()
		clearFaviconCache()
		fallbackRecords.removeAll()
		clearStreamState()
	}

	func updateTitleInStream(_ title: String, forURL url: String, profileID: UUID) {
		guard activeProfileID == profileID, !isUsingFallback else { return }
		let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty, !title.isEmpty else { return }
		if !isHistoryVisible {
			needsReloadWhenVisible = true
			return
		}
		var didUpdate = false
		for index in entries.indices where entries[index].url == trimmedURL && entries[index].title != title {
			let current = entries[index]
			entries[index] = HistoryStreamItem(
				url: current.url,
				title: title,
				visitedAt: current.visitedAt,
				visitTimeMicroseconds: current.visitTimeMicroseconds,
				visitCount: current.visitCount,
				fallbackRecordID: current.fallbackRecordID
			)
			didUpdate = true
		}
		if didUpdate {
			rebuildSections()
		}
	}

	func notifyHistoryMutated(profileID: UUID, allowWipingLoadedPages: Bool = false) {
		guard activeProfileID == profileID, !isUsingFallback else { return }
		if !isHistoryVisible {
			needsReloadWhenVisible = true
			return
		}
		if !allowWipingLoadedPages && (loadedPageCount > 1 || isLoadingMore || !trimmedSearchQuery.isEmpty) {
			needsReloadWhenVisible = true
			return
		}
		mutationReloadWorkItem?.cancel()
		if mutationReloadDebounceInterval <= 0 {
			reload()
			return
		}
		let workItem = DispatchWorkItem { [weak self] in
			guard let self, self.isHistoryVisible, self.activeProfileID == profileID else { return }
			self.mutationReloadWorkItem = nil
			if !allowWipingLoadedPages && (self.loadedPageCount > 1 || self.isLoadingMore || !self.trimmedSearchQuery.isEmpty) {
				self.needsReloadWhenVisible = true
				return
			}
			self.reload()
		}
		mutationReloadWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + mutationReloadDebounceInterval, execute: workItem)
	}

	func cachedFavicon(for url: String) -> NSImage? {
		guard let profileID = activeProfileID else { return nil }
		if let key = FaviconStore.canonicalURL(url), let loaded = faviconsByCanonicalURL[key] {
			return loaded
		}
		return dataSource?.cachedFavicon(for: url, profileID: profileID)
	}

	func requestFaviconIfNeeded(for url: String) {
		guard let profileID = activeProfileID,
		      let key = FaviconStore.canonicalURL(url) else { return }
		if faviconsByCanonicalURL[key] != nil || requestedFaviconKeys.contains(key) {
			return
		}
		if let cached = dataSource?.cachedFavicon(for: url, profileID: profileID) {
			faviconsByCanonicalURL[key] = cached
			return
		}
		requestedFaviconKeys.insert(key)
		let expectedGeneration = faviconGeneration
		dataSource?.requestFavicon(for: url, profileID: profileID) { [weak self] image in
			guard let self,
			      self.activeProfileID == profileID,
			      self.faviconGeneration == expectedGeneration,
			      let image else { return }
			guard self.faviconsByCanonicalURL[key] !== image else { return }
			self.faviconsByCanonicalURL[key] = image
		}
	}

	func invalidateFavicons(forOrigin origin: String, profileID: UUID) {
		guard activeProfileID == profileID,
		      let normalizedOrigin = FaviconStore.originKey(for: origin) else { return }
		faviconGeneration &+= 1
		faviconsByCanonicalURL = faviconsByCanonicalURL.filter {
			FaviconStore.originKey(for: $0.key) != normalizedOrigin
		}
		requestedFaviconKeys = requestedFaviconKeys.filter {
			FaviconStore.originKey(for: $0) != normalizedOrigin
		}
	}

	func invalidateAllFavicons(profileID: UUID) {
		guard activeProfileID == profileID else { return }
		clearFaviconCache()
	}

	private func clearFaviconCache() {
		faviconGeneration &+= 1
		if !faviconsByCanonicalURL.isEmpty {
			faviconsByCanonicalURL.removeAll()
		}
		requestedFaviconKeys.removeAll()
	}

	func resetForShutdown() {
		searchDebounceWorkItem?.cancel()
		searchDebounceWorkItem = nil
		mutationReloadWorkItem?.cancel()
		mutationReloadWorkItem = nil
		inFlightRequestID = nil
		inFlightProfileID = nil
		inFlightIsAppend = false
		isHistoryVisible = false
		isManuallyVisible = false
		visibilityTokens.removeAll()
		needsReloadWhenVisible = false
		isLoadingInitial = false
		isLoadingMore = false
		clearFaviconCache()
		fallbackRecords.removeAll()
		clearStreamState()
	}

	private func allocateRequestID() -> UInt64 {
		let id = nextRequestID
		nextRequestID &+= 1
		if nextRequestID == 0 {
			nextRequestID = 1
		}
		return id
	}

	private func cancelInFlightQuery() {
		if let profileID = inFlightProfileID ?? activeProfileID, inFlightRequestID != nil {
			dataSource?.cancelHistoryQueries(for: profileID)
		}
		inFlightRequestID = nil
		inFlightProfileID = nil
		inFlightIsAppend = false
		isLoadingInitial = false
		isLoadingMore = false
	}

	private func clearStreamState() {
		entries = []
		daySections = []
		seenEntryIDs = []
		loadedPageCount = 0
		nextEndTimeMicroseconds = 0
		hasMore = false
		isLoadingInitial = false
		isLoadingMore = false
	}

	private func applyFallbackEntries() {
		let filtered = SidebarViewModel.filteredHistory(fallbackRecords, matching: searchQuery)
		let converted = filtered.map(HistoryStreamItem.init(fallbackRecord:))
		entries = converted
		seenEntryIDs = Set(converted.map(\.id))
		nextEndTimeMicroseconds = 0
		hasMore = false
		isLoadingInitial = false
		isLoadingMore = false
		rebuildSections()
	}

	private func rebuildSections() {
		daySections = Self.groupByDay(entries, relativeTo: now(), calendar: calendar)
	}

	static func groupByDay(
		_ entries: [HistoryStreamItem],
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryDaySection] {
		guard !entries.isEmpty else { return [] }
		let referenceDayStart = calendar.startOfDay(for: referenceDate)
		let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: referenceDayStart)
		let referenceYear = calendar.component(.year, from: referenceDate)

		let sameYearFormatter = DateFormatter()
		sameYearFormatter.calendar = calendar
		sameYearFormatter.timeZone = calendar.timeZone
		sameYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		sameYearFormatter.dateFormat = "EEEE, MMM d"

		let priorYearFormatter = DateFormatter()
		priorYearFormatter.calendar = calendar
		priorYearFormatter.timeZone = calendar.timeZone
		priorYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		priorYearFormatter.dateFormat = "MMM d, yyyy"

		var sections: [HistoryDaySection] = []
		var indexByDay: [Date: Int] = [:]

		for entry in entries {
			let dayStart = calendar.startOfDay(for: entry.visitedAt)
			if let existingIndex = indexByDay[dayStart] {
				let current = sections[existingIndex]
				var updatedEntries = current.entries
				updatedEntries.append(entry)
				sections[existingIndex] = HistoryDaySection(
					id: current.id,
					dayStart: current.dayStart,
					title: current.title,
					entries: updatedEntries
				)
			} else {
				let title: String
				if dayStart == referenceDayStart {
					title = "Today"
				} else if let yesterdayStart, dayStart == yesterdayStart {
					title = "Yesterday"
				} else if calendar.component(.year, from: dayStart) == referenceYear {
					title = sameYearFormatter.string(from: dayStart)
				} else {
					title = priorYearFormatter.string(from: dayStart)
				}
				indexByDay[dayStart] = sections.count
				sections.append(
					HistoryDaySection(
						id: dayStart,
						dayStart: dayStart,
						title: title,
						entries: [entry]
					)
				)
			}
		}

		return sections
	}
}
