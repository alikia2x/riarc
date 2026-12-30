import AppKit
import Foundation

/// Outcome produced by reducing an engine event against the active Peek session.
struct PeekEventOutcome {
	var handled = false
	var shouldSyncUI = false
	var shouldSyncOverlays = false
	var shouldDismiss = false
	var shouldCancelScripts = false
	var shouldCancelQueuedPromptsForNav = false
	var shouldCancelWebPlatformAndCaptures = false
	var updatedUndockedDevToolsURL: String?
}

/// Process-scoped controller owning Link Peek session state/policy and
/// Split View layout, focus, equalization, swapping, and descriptor projection.
final class SplitAndPeekController {
	private let engineGateway: EngineGateway
	private let preferences: BrowserPreferences

	// Peek Session State
	var activePeek: PeekTabState?
	var peekProvisionalURL: String?
	var peekSourceBounds: NSRect?
	var peekDevToolsState: SDKDevToolsState?
	var peekLegacyDevToolsOpen: Bool?
	var peekActiveDevToolsPanel: DeveloperModeDevToolsPanel?
	var peekAttachedDockedDevToolsHostID: ObjectIdentifier?
	var peekPendingInspectDevTools: Bool = false

	// Split View Focus State
	private(set) var focusedSplitPaneItemID: UUID?
	private(set) var focusedSplitPaneByGroupID: [UUID: UUID] = [:]

	var activePeekTabHandle: ri_handle? { activePeek?.handle }

	init(engineGateway: EngineGateway, preferences: BrowserPreferences) {
		self.engineGateway = engineGateway
		self.preferences = preferences
	}

	// MARK: - Link Peek Host Policy

	static func normalizedHTTPURL(for rawURL: String?) -> String? {
		guard let rawURL else { return nil }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return nil }
		guard let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      let host = components.host?.lowercased(), !host.isEmpty else { return nil }
		return trimmed
	}

	static func normalizedHost(for rawURL: String?) -> String? {
		guard let trimmed = normalizedHTTPURL(for: rawURL),
		      let host = URLComponents(string: trimmed)?.host?.lowercased(),
		      !host.isEmpty else { return nil }
		return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
	}

	func isExternalHost(_ targetURL: String, relativeTo item: SidebarItemRecord, sourceVisibleURL: String? = nil) -> Bool {
		guard let targetHTTPURL = Self.normalizedHTTPURL(for: targetURL) else { return false }
		let referenceHTTPURL = Self.normalizedHTTPURL(for: item.anchorURL)
			?? Self.normalizedHTTPURL(for: item.currentURL)
			?? Self.normalizedHTTPURL(for: sourceVisibleURL)
		guard let referenceHTTPURL else { return false }

		if engineGateway.sdkBridge.hasAPIField(\.url_same_registrable_domain),
		   let sameDomainFn = engineGateway.api.pointee.url_same_registrable_domain {
			var sameSite: Int32 = 0
			let status = targetHTTPURL.withCString { cTarget in
				referenceHTTPURL.withCString { cRef in sameDomainFn(cTarget, cRef, &sameSite) }
			}
			if status == RI_OK { return sameSite == 0 }
		}
		guard let targetHost = Self.normalizedHost(for: targetHTTPURL),
		      let referenceHost = Self.normalizedHost(for: referenceHTTPURL) else { return false }
		return targetHost != referenceHost
	}

	func shouldRouteToLittleArcOnOptionClick(
		targetURL: String,
		modifierFlags: NSEvent.ModifierFlags
	) -> Bool {
		guard preferences.optionClickOpensLittleArc,
		      modifierFlags.contains(.option),
		      !modifierFlags.contains(.command),
		      !modifierFlags.contains(.control) else {
			return false
		}
		return Self.normalizedHTTPURL(for: targetURL) != nil
	}

	func shouldRouteToPeekOnNavigationPolicy(
		targetURL: String, sourceItem: SidebarItemRecord, sourceVisibleURL: String? = nil
	) -> Bool {
		guard preferences.peekFromPinnedAndFavorites,
		      sourceItem.section == .pinned || sourceItem.section == .favorite else { return false }
		return isExternalHost(targetURL, relativeTo: sourceItem, sourceVisibleURL: sourceVisibleURL)
	}

	func shouldRoutePopupToPeek(
		dispositionCode: Int32, targetURL: String, sourceItem: SidebarItemRecord?, sourceVisibleURL: String? = nil
	) -> Bool {
		if dispositionCode == 3 {
			return sourceItem != nil && preferences.peekOnShiftClick
		}
		if (dispositionCode == 0 || dispositionCode == 1),
		   preferences.peekFromPinnedAndFavorites,
		   let sourceItem,
		   sourceItem.section == .pinned || sourceItem.section == .favorite {
			return isExternalHost(targetURL, relativeTo: sourceItem, sourceVisibleURL: sourceVisibleURL)
		}
		return false
	}

	// MARK: - Peek Lifecycle & Event Reduction

	func beginPeekSession(
		handle: ri_handle, profileID: UUID, sourceItemID: UUID?, sourceBounds: NSRect? = nil, url: String, title: String
	) {
		activePeek = PeekTabState(
			handle: handle, profileID: profileID, sourceItemID: sourceItemID,
			url: url, title: title.isEmpty ? url : title, isLoading: true, loadProgress: 0.08
		)
		peekSourceBounds = sourceBounds
		peekProvisionalURL = (!url.isEmpty && url != "about:blank") ? url : nil
	}

	func clearPeekMetadataOnly() {
		activePeek = nil
		peekProvisionalURL = nil
		peekSourceBounds = nil
		clearPeekDevToolsState()
	}

	func clearPeekDevToolsState() {
		peekDevToolsState = nil
		peekLegacyDevToolsOpen = nil
		peekActiveDevToolsPanel = nil
		peekAttachedDockedDevToolsHostID = nil
		peekPendingInspectDevTools = false
	}

	func promoteActivePeek(toItemID itemID: UUID) -> LiveTabRuntimeState? {
		guard let peek = activePeek else { return nil }
		var runtime = LiveTabRuntimeState(itemID: itemID, profileID: peek.profileID, handle: peek.handle)
		runtime.canGoBack = peek.canGoBack
		runtime.canGoForward = peek.canGoForward
		runtime.isLoading = peek.isLoading
		runtime.loadProgress = peek.loadProgress
		runtime.zoomFactor = peek.zoomFactor
		runtime.pendingPermissions = peek.pendingPermissions
		runtime.pageThemeColor = peek.pageThemeColor
		runtime.liveFavicon = peek.favicon
		runtime.provisionalURL = peekProvisionalURL
		runtime.committedURL = peek.url.isEmpty ? nil : peek.url
		runtime.devToolsState = peekDevToolsState
		runtime.legacyDevToolsOpen = peekLegacyDevToolsOpen
		runtime.activeDevToolsPanel = peekActiveDevToolsPanel
		runtime.attachedDockedDevToolsHostID = peekAttachedDockedDevToolsHostID
		runtime.pendingInspectDevTools = peekPendingInspectDevTools
		clearPeekMetadataOnly()
		return runtime
	}

	func canPromotePeekToSplit(activeItem: SidebarItemRecord?, activeSplitMemberCount: Int?) -> Bool {
		guard preferences.peekAllowPromoteToSplit,
		      let activeItem, activeItem.section != .favorite, activeItem.spaceID != nil else { return false }
		return activeSplitMemberCount.map { $0 < SplitGroupRecord.maxPaneCount } ?? true
	}

	func reducePeekEvent(
		_ event: EngineEvent,
		consumeIntentionalClose: (ri_handle) -> Bool,
		faviconStoreForProfile: (UUID) -> FaviconStore?
	) -> PeekEventOutcome {
		guard var peek = activePeek, event.tab == peek.handle else { return PeekEventOutcome() }
		var outcome = PeekEventOutcome(handled: true, shouldSyncUI: true, shouldSyncOverlays: true)
		let sdkBridge = engineGateway.sdkBridge

		switch event.type {
		case RI_AUDIO_STATE_CHANGED:
			break
		case RI_LOAD_PROGRESS_CHANGED:
			peek.loadProgress = min(1.0, max(0.0, event.progress.isFinite ? event.progress : 0.0))
			activePeek = peek
		case RI_ZOOM_CHANGED:
			if event.progress.isFinite && event.progress > 0 {
				peek.zoomFactor = event.progress
				activePeek = peek
			}
		case RI_NAV_STATE_CHANGED:
			peek.canGoBack = (event.code & Int32(RI_NAV_CAN_GO_BACK)) != 0
			peek.canGoForward = (event.code & Int32(RI_NAV_CAN_GO_FORWARD)) != 0
			peek.isLoading = (event.code & Int32(RI_NAV_IS_LOADING)) != 0
			activePeek = peek
		case RI_NAVIGATION_STARTED:
			peek.isLoading = true
			peek.loadProgress = 0.08
			if !sdkBridge.hasNavigationLifecycleAPI {
				peek.pendingPermissions.removeAll()
				outcome.shouldCancelScripts = true
			}
			if let startedURL = event.url, !startedURL.isEmpty,
			   !(startedURL == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peekProvisionalURL = startedURL
				if !sdkBridge.hasNavigationLifecycleAPI { peek.url = startedURL }
				outcome.updatedUndockedDevToolsURL = startedURL
			}
			activePeek = peek
		case RI_NAVIGATION_COMMITTED:
			let isSameDocument = event.navigation?.isSameDocument ?? false
			if !isSameDocument {
				peek.pendingPermissions.removeAll()
				outcome.shouldCancelQueuedPromptsForNav = true
				outcome.shouldCancelScripts = true
			}
			if let committedURL = event.url, !committedURL.isEmpty,
			   !(committedURL == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peek.url = committedURL
				if peekProvisionalURL == committedURL || !isSameDocument { peekProvisionalURL = nil }
				outcome.updatedUndockedDevToolsURL = committedURL
			}
			activePeek = peek
		case RI_NAVIGATION_ABORTED:
			let abortedURL = event.url ?? ""
			if abortedURL.isEmpty || peekProvisionalURL == abortedURL {
				peekProvisionalURL = nil
				peek.isLoading = false
				peek.loadProgress = 0.0
				activePeek = peek
			}
		case RI_NAVIGATION_FINISHED:
			peek.isLoading = false
			peek.loadProgress = 0.0
			if !sdkBridge.hasNavigationLifecycleAPI, event.code != -3,
			   let finishedURL = event.url, !finishedURL.isEmpty,
			   !(finishedURL == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peek.url = finishedURL
				peekProvisionalURL = nil
				outcome.updatedUndockedDevToolsURL = finishedURL
			} else {
				peekProvisionalURL = nil
			}
			if sdkBridge.hasThemeColorAPI {
				let (queried, status) = sdkBridge.queryThemeColor(forTab: event.tab)
				if status == RI_OK { peek.pageThemeColor = queried?.nsColor }
			}
			activePeek = peek
		case RI_TITLE_CHANGED:
			if let title = event.text, !title.isEmpty,
			   !(title == "about:blank" && !peek.url.isEmpty && peek.url != "about:blank") {
				peek.title = title
				activePeek = peek
			}
		case RI_FAVICON_CHANGED:
			guard event.hasFaviconFields else {
				outcome.shouldSyncUI = false
				outcome.shouldSyncOverlays = false
				return outcome
			}
			let pageURL = event.trimmedFaviconPageURL ?? peek.url
			let favStore = faviconStoreForProfile(peek.profileID)
			if let data = event.faviconPNG, !data.isEmpty {
				peek.favicon = favStore?.ingest(data, pageURL: pageURL, iconURL: event.url) ?? NSImage(data: data)
			} else {
				peek.favicon = nil
			}
			activePeek = peek
		case RI_THEME_COLOR_CHANGED:
			peek.pageThemeColor = event.themeColor?.nsColor
			activePeek = peek
		case RI_PERMISSION_REQUESTED:
			let prompt = PendingPermissionPrompt(
				requestID: event.requestID, tabHandle: event.tab,
				permissionType: event.code, origin: event.url ?? event.text ?? ""
			)
			if !peek.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
				peek.pendingPermissions.append(prompt)
				activePeek = peek
			}
		case RI_RENDERER_TERMINATED:
			if consumeIntentionalClose(event.tab) {
				outcome.shouldSyncUI = false
				outcome.shouldSyncOverlays = false
				return outcome
			}
			outcome.shouldCancelWebPlatformAndCaptures = true
			if event.code != Int32(RI_RENDERER_EXIT_NORMAL.rawValue) {
				peek.recoveryState = .crashed(reasonCode: event.code)
				peek.isLoading = false
				peek.loadProgress = 0.0
				peek.pendingPermissions.removeAll()
				peek.pageThemeColor = nil
				peekProvisionalURL = nil
				activePeek = peek
			} else {
				outcome.shouldDismiss = true
				outcome.shouldSyncUI = false
				outcome.shouldSyncOverlays = false
			}
		case RI_RENDERER_UNRESPONSIVE:
			peek.recoveryState = .unresponsive
			activePeek = peek
		case RI_RENDERER_RESPONSIVE:
			peek.recoveryState = .healthy
			activePeek = peek
		case RI_CLOSE_REQUESTED:
			outcome.shouldDismiss = true
			outcome.shouldSyncUI = false
			outcome.shouldSyncOverlays = false
		default:
			break
		}
		return outcome
	}

	// MARK: - Split View Layout, Focus, Equalize & Swap

	static func expandedSplitRatio(paneCount: Int) -> Double {
		min(0.75, 1.0 - Double(max(1, paneCount - 1)) * SplitGroupRecord.minPaneRatio)
	}

	static func equalizedRatios(paneCount: Int) -> [Double] {
		SplitGroupRecord.equalRatios(count: max(2, paneCount))
	}

	static func isSplitExpanded(group: SplitGroupRecord, members: [SidebarItemRecord], activeItemID: UUID) -> Bool {
		guard members.count >= 2,
		      let activeIndex = members.firstIndex(where: { $0.id == activeItemID }) else { return false }
		let normalized = SplitGroupRecord.normalizedRatios(group.ratios, count: members.count)
		return normalized[activeIndex] >= expandedSplitRatio(paneCount: members.count) - 0.02
	}

	static func toggledExpandRatios(group: SplitGroupRecord, members: [SidebarItemRecord], activeItemID: UUID) -> [Double]? {
		let count = members.count
		guard count >= 2, let activeIndex = members.firstIndex(where: { $0.id == activeItemID }) else { return nil }
		if isSplitExpanded(group: group, members: members, activeItemID: activeItemID) {
			return equalizedRatios(paneCount: count)
		}
		let expandedShare = expandedSplitRatio(paneCount: count)
		let otherShare = (1.0 - expandedShare) / Double(count - 1)
		return (0..<count).map { $0 == activeIndex ? expandedShare : otherShare }
	}

	static func normalizedChangedRatios(existing: [Double], proposed: [Double], paneCount: Int) -> [Double]? {
		let count = max(2, paneCount)
		let normalizedNew = SplitGroupRecord.normalizedRatios(proposed, count: count)
		let normalizedOld = SplitGroupRecord.normalizedRatios(existing, count: count)
		return zip(normalizedOld, normalizedNew).contains(where: { abs($0 - $1) > 0.0005 }) ? normalizedNew : nil
	}

	func focusSplitPane(_ itemID: UUID, inGroup groupID: UUID?) {
		focusedSplitPaneItemID = itemID
		if let groupID { focusedSplitPaneByGroupID[groupID] = itemID }
	}

	func clearSplitFocus(forGroupID groupID: UUID) {
		if let tracked = focusedSplitPaneByGroupID.removeValue(forKey: groupID),
		   focusedSplitPaneItemID == tracked {
			focusedSplitPaneItemID = nil
		}
	}

	func nextSplitPaneItemID(in members: [SidebarItemRecord], currentItemID: UUID?, forward: Bool = true) -> UUID? {
		guard members.count >= 2 else { return members.first?.id }
		guard let currentItemID, let idx = members.firstIndex(where: { $0.id == currentItemID }) else {
			return members.first?.id
		}
		return members[(idx + (forward ? 1 : members.count - 1)) % members.count].id
	}

	func swapTargetIndex(members: [SidebarItemRecord], firstItemID: UUID, secondItemID: UUID) -> Int? {
		guard firstItemID != secondItemID,
		      members.contains(where: { $0.id == firstItemID }),
		      let secondIndex = members.firstIndex(where: { $0.id == secondItemID }) else { return nil }
		return secondIndex
	}

	func makeStagePaneDescriptors(
		for members: [SidebarItemRecord],
		focusedItemID: UUID?,
		state: WorkspaceSessionState
	) -> [StagePaneDescriptor] {
		members.map { member in
			let runtime = state.tabRuntime.runtime(forItemID: member.id)
			return StagePaneDescriptor(
				itemID: member.id,
				title: member.displayTitle,
				urlString: state.effectiveDisplayURL(for: member),
				isFocused: member.id == focusedItemID,
				hasAttachedWebView: runtime != nil,
				canGoBack: runtime?.canGoBack ?? false,
				canGoForward: runtime?.canGoForward ?? false,
				isLoading: runtime?.isLoading ?? false,
				pageThemeColor: runtime?.pageThemeColor,
				tabHandle: EngineTabHandle(rawValue: runtime?.handle ?? 0)
			)
		}
	}

	func reset() {
		clearPeekMetadataOnly()
		focusedSplitPaneItemID = nil
		focusedSplitPaneByGroupID.removeAll()
	}
}
