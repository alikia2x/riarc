import AppKit
import Foundation

/// Per-window stage attachment reconciler owning:
/// 1. A profile-scoped warm WebView pool (cap 8, strictly active `ProfileID`;
///    immediately evicted with `tab_detach` on profile switch, window close, or `profile_close`).
/// 2. Docked DevTools DIP `inspectedBounds` framing and `devtoolsHostView`/`pageHostView` z-order
///    via `StageWebHostView.applyDevToolsState(_:)`.
/// 3. Per-pane top bezel loading bar synchronization.
/// 4. Yielded pane placeholder presentation (never re-attaching yielded panes on resize/navigation).
final class StageReconciler {
	static let defaultWarmPoolCapacity = 8

	let windowID: WindowID
	private let engineGateway: EngineGateway
	private let tabLifecycleService: TabLifecycleService

	var warmPoolCapacity: Int = StageReconciler.defaultWarmPoolCapacity
	private(set) var warmPoolProfileID: UUID?
	private(set) var warmPooledHandles: [EngineTabHandle] = []
	private(set) var attachedHandles: Set<EngineTabHandle> = []
	private(set) var attachedHostViewIDByHandle: [EngineTabHandle: ObjectIdentifier] = [:]
	private(set) var attachedDockedDevToolsHostIDByHandle: [EngineTabHandle: ObjectIdentifier] = [:]
	private(set) var activeAttachedHandle: EngineTabHandle?
	private(set) var html5FullscreenTabHandle: EngineTabHandle?

	var yieldedPlaceholdersByItemID: [UUID: StageYieldedPlaceholderView] = [:]
	private var warmPoolProfileByHandle: [EngineTabHandle: UUID] = [:]

	var isFocusLocked = false
	var onHandleAttachedToWindow: ((EngineTabHandle, WindowID) -> Void)?
	var onHandleDetachedFromWindow: ((EngineTabHandle, WindowID) -> Void)?
	var onReportStatus: ((ri_status, String) -> Void)?

	private var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	private var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	init(windowID: WindowID, engineGateway: EngineGateway, tabLifecycleService: TabLifecycleService) {
		self.windowID = windowID
		self.engineGateway = engineGateway
		self.tabLifecycleService = tabLifecycleService
	}

	// MARK: - Queries

	func isAttached(_ handle: EngineTabHandle) -> Bool { attachedHandles.contains(handle) }
	func isWarmPooled(_ handle: EngineTabHandle) -> Bool { warmPooledHandles.contains(handle) }
	func isShowingYieldedPlaceholder(for itemID: UUID) -> Bool { yieldedPlaceholdersByItemID[itemID]?.superview != nil }
	func yieldedPlaceholderView(for itemID: UUID) -> StageYieldedPlaceholderView? { yieldedPlaceholdersByItemID[itemID] }

	func stageWebHostView(forTab handle: EngineTabHandle, itemID: UUID?, in stage: ContentStageView) -> StageWebHostView? {
		if let hostID = attachedHostViewIDByHandle[handle] {
			if ObjectIdentifier(stage.webHostView) == hostID { return stage.webHostView }
			for pane in stage.paneViews where ObjectIdentifier(pane.webHostView) == hostID {
				return pane.webHostView
			}
		}
		return itemID.map { stage.webHostView(for: $0) }
	}

	// MARK: - Declarative Stage Reconciliation

	func reconcile(
		viewport: WindowViewportState,
		state: WorkspaceSessionState,
		layout: ArcLayoutContainerView,
		ensureLiveHandle: (SidebarItemRecord) -> EngineTabHandle?,
		focusActiveTab: Bool = true,
		onBringHere: ((UUID) -> Void)? = nil,
		onBringAllSplitPanesHere: ((UUID) -> Void)? = nil
	) {
		let activeSpace = viewport.activeSpace(in: state)
		let activeProfileID = activeSpace?.profileID

		// Enforce strict single-profile warm pool invariant.
		if let previousProfileID = warmPoolProfileID, previousProfileID != activeProfileID {
			evictWarmPoolForProfile(previousProfileID)
		}
		warmPoolProfileID = activeProfileID
		syncSplitPanesChrome(viewport: viewport, state: state, layout: layout)

		guard let active = viewport.activeItem(in: state),
		      let activeSpace,
		      active.kind == .tab,
		      active.profileID == activeSpace.profileID,
		      active.section == .favorite || active.spaceID == activeSpace.id,
		      state.isProfileReady(active.profileID) else {
			detachAllStageHandles(in: layout.stage)
			clearAllYieldedPlaceholders()
			layout.stage.setHasAttachedWebView(false)
			syncBezelLoadingBars(viewport: viewport, state: state, layout: layout, animated: false)
			return
		}

		let singleHostID = ObjectIdentifier(layout.stage.webHostView)
		let shouldFocus = focusActiveTab && !isFocusLocked

		if let group = viewport.activeSplitGroup(in: state), state.splitMembers(for: group.id).count >= 2 {
			reconcileSplitGroup(
				group: group, members: state.splitMembers(for: group.id), active: active,
				viewport: viewport, state: state, layout: layout,
				singleHostID: singleHostID, shouldFocus: shouldFocus,
				ensureLiveHandle: ensureLiveHandle,
				onBringHere: onBringHere, onBringAllSplitPanesHere: onBringAllSplitPanesHere
			)
			return
		}

		// Single-tab mode.
		if viewport.isPaneYielded(active.id) {
			if let rawHandle = state.tabRuntime.handle(forItemID: active.id) {
				let existingHandle = EngineTabHandle(rawValue: rawHandle)
				if attachedHandles.contains(existingHandle) {
					detachTab(existingHandle, in: layout.stage, resetDevToolsLayout: true)
				}
			}
			hideOrDetachOutgoingHandles(excluding: [], singleHostID: singleHostID, in: layout.stage)
			layout.stage.webHostView.applyDevToolsState(.closed)
			showYieldedPlaceholder(
				for: active.id, splitGroupID: nil, in: layout.stage.webHostView,
				onBringHere: onBringHere, onBringAllPanesHere: onBringAllSplitPanesHere
			)
			pruneYieldedPlaceholders(keeping: [active.id])
			layout.stage.setHasAttachedWebView(false)
			syncBezelLoadingBars(viewport: viewport, state: state, layout: layout, animated: false)
			return
		}

		clearAllYieldedPlaceholders()
		guard let nextHandle = ensureLiveHandle(active) else {
			detachAllStageHandles(in: layout.stage)
			layout.stage.setHasAttachedWebView(false)
			syncBezelLoadingBars(viewport: viewport, state: state, layout: layout, animated: false)
			return
		}

		if attachTab(nextHandle, profileID: active.profileID, to: layout.stage.webHostView, focus: shouldFocus) {
			activeAttachedHandle = nextHandle
			hideOrDetachOutgoingHandles(excluding: [nextHandle], singleHostID: singleHostID, in: layout.stage)
			evictOverflowWarmPooledHandles()
			syncDockedDevTools(forTab: nextHandle, state: state.tabRuntime.devToolsState(forHandle: nextHandle.rawValue), in: layout.stage.webHostView)
			layout.stage.setHasAttachedWebView(true)
		} else {
			detachAllStageHandles(in: layout.stage)
			layout.stage.setHasAttachedWebView(false)
		}
		syncBezelLoadingBars(viewport: viewport, state: state, layout: layout, animated: false)
	}

	private func reconcileSplitGroup(
		group: SplitGroupRecord, members: [SidebarItemRecord], active: SidebarItemRecord,
		viewport: WindowViewportState, state: WorkspaceSessionState, layout: ArcLayoutContainerView,
		singleHostID: ObjectIdentifier, shouldFocus: Bool,
		ensureLiveHandle: (SidebarItemRecord) -> EngineTabHandle?,
		onBringHere: ((UUID) -> Void)?, onBringAllSplitPanesHere: ((UUID) -> Void)?
	) {
		var targetHandles: Set<EngineTabHandle> = []
		var visibleItemIDs: Set<UUID> = []

		for member in members where state.isProfileReady(member.profileID) {
			visibleItemIDs.insert(member.id)
			let hostView = layout.stage.webHostView(for: member.id)
			// Never re-attach a yielded pane on resize or navigation.
			if viewport.isPaneYielded(member.id) {
				if let rawHandle = state.tabRuntime.handle(forItemID: member.id) {
					let existingHandle = EngineTabHandle(rawValue: rawHandle)
					if attachedHandles.contains(existingHandle) {
						detachTab(existingHandle, in: layout.stage, resetDevToolsLayout: true)
					}
				}
				hostView.applyDevToolsState(.closed)
				showYieldedPlaceholder(
					for: member.id, splitGroupID: group.id, in: hostView,
					onBringHere: onBringHere, onBringAllPanesHere: onBringAllSplitPanesHere
				)
				continue
			}
			removeYieldedPlaceholder(for: member.id)
			guard let handle = ensureLiveHandle(member) else { continue }
			if attachTab(handle, profileID: member.profileID, to: hostView, focus: false) {
				targetHandles.insert(handle)
				syncDockedDevTools(forTab: handle, state: state.tabRuntime.devToolsState(forHandle: handle.rawValue), in: hostView)
			}
		}

		pruneYieldedPlaceholders(keeping: visibleItemIDs)
		hideOrDetachOutgoingHandles(excluding: targetHandles, singleHostID: singleHostID, in: layout.stage)
		evictOverflowWarmPooledHandles()

		let focusedID = viewport.resolvedFocusedSplitPaneItemID(in: state) ?? active.id
		if !viewport.isPaneYielded(focusedID),
		   let rawFocused = state.tabRuntime.handle(forItemID: focusedID) {
			let focusedHandle = EngineTabHandle(rawValue: rawFocused)
			if targetHandles.contains(focusedHandle) {
				activeAttachedHandle = focusedHandle
				if shouldFocus { _ = api.pointee.tab_focus?(focusedHandle.rawValue) }
			} else {
				activeAttachedHandle = targetHandles.first
			}
		} else {
			activeAttachedHandle = targetHandles.first
		}
		layout.stage.setHasAttachedWebView(!targetHandles.isEmpty)
		syncBezelLoadingBars(viewport: viewport, state: state, layout: layout, animated: false)
	}

	// MARK: - Tab Attachment & Warm Pool Operations

	@discardableResult
	func attachTab(_ handle: EngineTabHandle, profileID: UUID, to hostView: StageWebHostView, focus: Bool) -> Bool {
		let hostID = ObjectIdentifier(hostView)
		_ = removeFromWarmPoolTracking(handle)

		if !(attachedHostViewIDByHandle[handle] == hostID && attachedHandles.contains(handle)) {
			let viewPtr = Unmanaged.passUnretained(hostView.pageHostView).toOpaque()
			let status = api.pointee.tab_attach?(handle.rawValue, viewPtr) ?? RI_FAILED
			if status != RI_OK {
				onReportStatus?(status, "attach tab")
				return false
			}
			attachedHandles.insert(handle)
			attachedHostViewIDByHandle[handle] = hostID
			warmPoolProfileByHandle[handle] = profileID
			tabLifecycleService.markAttached(handle.rawValue, to: hostID, isActive: focus)
			onHandleAttachedToWindow?(handle, windowID)
		}
		_ = api.pointee.tab_set_visible?(handle.rawValue, 1)
		hostView.pageHostView.fitContent()
		if focus && !isFocusLocked {
			_ = api.pointee.tab_focus?(handle.rawValue)
		}
		return true
	}

	func detachTab(_ handle: EngineTabHandle, in stage: ContentStageView, resetDevToolsLayout: Bool = true) {
		if resetDevToolsLayout {
			_ = detachDockedDevTools(forTab: handle, in: stage, resetHostView: true)
		}
		let wasAttachedOrPooled = attachedHandles.remove(handle) != nil || removeFromWarmPoolTracking(handle)
		attachedHostViewIDByHandle.removeValue(forKey: handle)
		if activeAttachedHandle == handle { activeAttachedHandle = nil }
		if wasAttachedOrPooled {
			_ = api.pointee.tab_set_visible?(handle.rawValue, 0)
			_ = api.pointee.tab_detach?(handle.rawValue)
			tabLifecycleService.markDetached(handle.rawValue)
			onHandleDetachedFromWindow?(handle, windowID)
		}
	}

	/// Strips `handle` from this window's warm pool. When `detachFromEngine` is true
	/// (`adoptTab` step 1), explicitly calls `tab_detach(handle)` for hidden warm-pool subviews.
	@discardableResult
	func stripFromWarmPool(_ handle: EngineTabHandle, detachFromEngine: Bool = true) -> Bool {
		guard removeFromWarmPoolTracking(handle) else { return false }
		if detachFromEngine {
			_ = api.pointee.tab_detach?(handle.rawValue)
		}
		return true
	}

	func evictWarmPoolForProfile(_ profileID: UUID) {
		for handle in warmPooledHandles where warmPoolProfileByHandle[handle] == profileID {
			_ = stripFromWarmPool(handle, detachFromEngine: true)
		}
		if warmPoolProfileID == profileID { warmPoolProfileID = nil }
	}

	func evictAllWarmPooledHandles() {
		let pooled = warmPooledHandles
		warmPooledHandles.removeAll()
		for handle in pooled {
			warmPoolProfileByHandle.removeValue(forKey: handle)
			_ = api.pointee.tab_detach?(handle.rawValue)
		}
		warmPoolProfileID = nil
	}

	func detachAllStageHandles(in stage: ContentStageView) {
		for handle in Array(attachedHandles) {
			detachTab(handle, in: stage, resetDevToolsLayout: true)
		}
		evictAllWarmPooledHandles()
		activeAttachedHandle = nil
	}

	// MARK: - Docked DevTools & HTML5 Fullscreen Helpers

	@discardableResult
	func detachDockedDevTools(
		forTab handle: EngineTabHandle,
		in stage: ContentStageView,
		state fallbackState: SDKDevToolsState? = nil,
		resetHostView: Bool = true
	) -> SDKDevToolsState? {
		let previousHostID = attachedDockedDevToolsHostIDByHandle.removeValue(forKey: handle)
		if previousHostID != nil || fallbackState?.isDocked == true {
			if sdkBridge.hasDevToolsHostingAPI {
				_ = sdkBridge.setDevToolsVisible(false, forTab: handle.rawValue)
				_ = sdkBridge.attachDevTools(forTab: handle.rawValue, to: nil)
			}
		}
		if resetHostView {
			if let previousHostID {
				for candidate in stage.allStageWebHostViews where ObjectIdentifier(candidate) == previousHostID {
					candidate.applyDevToolsState(.closed)
				}
			}
			stageWebHostView(forTab: handle, itemID: nil, in: stage)?.applyDevToolsState(.closed)
		}
		return (previousHostID != nil || fallbackState?.isDocked == true) ? fallbackState : nil
	}

	func syncDockedDevTools(forTab handle: EngineTabHandle, state dtState: SDKDevToolsState?, in hostView: StageWebHostView) {
		guard let dtState, dtState.isOpen else {
			if attachedDockedDevToolsHostIDByHandle.removeValue(forKey: handle) != nil, sdkBridge.hasDevToolsHostingAPI {
				_ = sdkBridge.setDevToolsVisible(false, forTab: handle.rawValue)
				_ = sdkBridge.attachDevTools(forTab: handle.rawValue, to: nil)
			}
			hostView.applyDevToolsState(.closed)
			return
		}
		hostView.applyDevToolsState(dtState)
		guard dtState.isDocked, sdkBridge.hasDevToolsHostingAPI else { return }
		let hostID = ObjectIdentifier(hostView)
		if attachedDockedDevToolsHostIDByHandle[handle] != hostID {
			_ = sdkBridge.attachDevTools(forTab: handle.rawValue, to: hostView.devtoolsHostView)
			attachedDockedDevToolsHostIDByHandle[handle] = hostID
		}
		_ = sdkBridge.setDevToolsVisible(true, forTab: handle.rawValue)
	}

	func setHTML5FullScreen(active: Bool, forTab handle: EngineTabHandle, targetItemID: UUID?, layout: ArcLayoutContainerView) {
		if active {
			html5FullscreenTabHandle = handle
			layout.setHTML5FullScreen(true, targetItemID: targetItemID)
		} else if html5FullscreenTabHandle == handle {
			html5FullscreenTabHandle = nil
			layout.setHTML5FullScreen(false, targetItemID: nil)
		}
	}

	func quiesceHTML5FullScreen(forTab handle: EngineTabHandle, layout: ArcLayoutContainerView) {
		guard html5FullscreenTabHandle == handle else { return }
		html5FullscreenTabHandle = nil
		layout.setHTML5FullScreen(false, targetItemID: nil)
		_ = sdkBridge.exitFullscreen(forTab: handle.rawValue)
	}

	// MARK: - Split Panes & Per-Pane Bezel Loading Bars

	func syncSplitPanesChrome(viewport: WindowViewportState, state: WorkspaceSessionState, layout: ArcLayoutContainerView) {
		let theme = viewport.activeSpace(in: state)?.theme ?? .default
		guard let group = viewport.activeSplitGroup(in: state) else {
			layout.stage.setSplitPanes([], ratios: [], theme: theme)
			return
		}
		let members = state.splitMembers(for: group.id)
		guard members.count >= 2 else {
			layout.stage.setSplitPanes([], ratios: [], theme: theme)
			return
		}
		let focusedID = viewport.resolvedFocusedSplitPaneItemID(in: state)
		let descriptors = members.map { member in
			let runtime = state.tabRuntime.runtime(forItemID: member.id)
			let isYielded = viewport.isPaneYielded(member.id)
			return StagePaneDescriptor(
				itemID: member.id,
				title: member.displayTitle,
				urlString: state.effectiveDisplayURL(for: member),
				isFocused: member.id == focusedID,
				hasAttachedWebView: isYielded || runtime != nil,
				canGoBack: runtime?.canGoBack ?? false,
				canGoForward: runtime?.canGoForward ?? false,
				isLoading: !isYielded && (runtime?.isLoading ?? false),
				pageThemeColor: runtime?.pageThemeColor,
				tabHandle: EngineTabHandle(rawValue: runtime?.handle ?? 0)
			)
		}
		layout.stage.setSplitPanes(descriptors, ratios: group.ratios, orientation: group.orientation, theme: theme)
	}

	func syncBezelLoadingBars(viewport: WindowViewportState, state: WorkspaceSessionState, layout: ArcLayoutContainerView, animated: Bool = true) {
		let splitMembers = viewport.activeSplitMembers(in: state)
		if layout.usesPerPaneBezelProgress && splitMembers.count >= 2 {
			let paneLoadingStates = Dictionary(uniqueKeysWithValues: splitMembers.map { member in
				(member.id, !viewport.isPaneYielded(member.id) && (state.tabRuntime.runtime(forItemID: member.id)?.isLoading ?? false))
			})
			layout.updateSplitPaneLoadingStates(paneLoadingStates, animated: animated)
		} else if layout.stage.isSplitMode && splitMembers.count >= 2 {
			let anyLoading = splitMembers.contains { !viewport.isPaneYielded($0.id) && (state.tabRuntime.runtime(forItemID: $0.id)?.isLoading == true) }
			let maxProgress = splitMembers.filter { !viewport.isPaneYielded($0.id) }
				.compactMap { state.tabRuntime.runtime(forItemID: $0.id)?.loadProgress }.max() ?? 0
			layout.updateLoadingProgress(isLoading: anyLoading, progress: maxProgress, animated: animated)
		} else if let active = viewport.activeItem(in: state), !viewport.isPaneYielded(active.id) {
			let runtime = state.tabRuntime.runtime(forItemID: active.id)
			layout.updateLoadingProgress(isLoading: runtime?.isLoading ?? false, progress: runtime?.loadProgress ?? 0, animated: animated)
		} else {
			layout.updateLoadingProgress(isLoading: false, progress: 0, animated: animated)
		}
	}

	// MARK: - Private Helpers

	private func hideOrDetachOutgoingHandles(excluding targetHandles: Set<EngineTabHandle>, singleHostID: ObjectIdentifier, in stage: ContentStageView) {
		var outgoing = attachedHandles
		if let current = activeAttachedHandle { outgoing.insert(current) }
		outgoing.subtract(targetHandles)
		for oldHandle in outgoing {
			let wasInSingleHost = (attachedHostViewIDByHandle[oldHandle] == singleHostID)
			let profileMatches = (warmPoolProfileID != nil && warmPoolProfileByHandle[oldHandle] == warmPoolProfileID)
			_ = detachDockedDevTools(forTab: oldHandle, in: stage, resetHostView: true)
			attachedHandles.remove(oldHandle)
			attachedHostViewIDByHandle.removeValue(forKey: oldHandle)
			if activeAttachedHandle == oldHandle { activeAttachedHandle = nil }
			_ = api.pointee.tab_set_visible?(oldHandle.rawValue, 0)
			tabLifecycleService.markDetached(oldHandle.rawValue)
			onHandleDetachedFromWindow?(oldHandle, windowID)
			if wasInSingleHost && profileMatches && warmPoolCapacity > 0 {
				warmPooledHandles.removeAll { $0 == oldHandle }
				warmPooledHandles.insert(oldHandle, at: 0)
			} else {
				_ = api.pointee.tab_detach?(oldHandle.rawValue)
			}
		}
	}

	@discardableResult
	private func removeFromWarmPoolTracking(_ handle: EngineTabHandle) -> Bool {
		guard let index = warmPooledHandles.firstIndex(of: handle) else { return false }
		warmPooledHandles.remove(at: index)
		return true
	}

	private func evictOverflowWarmPooledHandles() {
		let limit = max(0, warmPoolCapacity)
		guard warmPooledHandles.count > limit else { return }
		let evicted = Array(warmPooledHandles[limit...])
		warmPooledHandles.removeSubrange(limit...)
		for handle in evicted {
			warmPoolProfileByHandle.removeValue(forKey: handle)
			_ = api.pointee.tab_detach?(handle.rawValue)
		}
	}
}
