import AppKit
import Foundation

/// Thin per-window session shell owning a single native `ArcWindow`,
/// `ArcLayoutContainerView`, `WindowViewportState`, and `StageReconciler`.
///
/// Receives `WorkspaceDelta` and `TabRuntimeDelta` broadcasts directly from
/// `WindowManager` without an intermediate projection coordinator, and enforces
/// profile-switch cleanup (evict warm pool -> destination-first failover sync ->
/// `window_unregister` -> `window_register` new profile).
final class WindowSession {
	let id: WindowID
	let appCore: AppCore
	weak var windowManager: WindowManager?

	let window: ArcWindow
	let layout: ArcLayoutContainerView
	let viewport: WindowViewportState
	let stageReconciler: StageReconciler
	let showWindow: Bool
	var managesStageChromeDirectly: Bool

	private(set) var isClosed = false
	private(set) var lastActivatedAt: Date

	// Optional per-window hooks used by `adoptTab` quiescing and facade integration.
	var onQuiesceExtensionPopupForTab: ((EngineTabHandle) -> Void)?
	var onCancelContextMenuForTab: ((EngineTabHandle) -> Void)?
	var onEnsureLiveHandle: ((SidebarItemRecord) -> EngineTabHandle?)?
	var onApplyWorkspaceDelta: ((WorkspaceDelta) -> Void)?
	var onApplyTabRuntimeDelta: ((TabRuntimeDelta) -> Void)?

	var activeSpaceID: UUID? { viewport.activeSpaceID }
	var activeSpace: SpaceRecord? { viewport.activeSpace(in: appCore.state) }
	var activeProfileID: UUID? { viewport.activeProfileID(in: appCore.state) }
	var activeItem: SidebarItemRecord? { viewport.activeItem(in: appCore.state) }
	var activeItemID: UUID? { activeItem?.id }
	var activeSplitGroup: SplitGroupRecord? { viewport.activeSplitGroup(in: appCore.state) }
	var activeSplitMembers: [SidebarItemRecord] { viewport.activeSplitMembers(in: appCore.state) }
	var isWindowActiveForHost: Bool { !isClosed && (window.isKeyWindow || window.isMainWindow || !showWindow) }

	var currentlyDisplayedItemIDs: Set<UUID> {
		if let group = activeSplitGroup {
			return Set(appCore.state.splitMembers(for: group.id).map(\.id))
		}
		if let active = activeItem {
			return [active.id]
		}
		return []
	}

	init(
		id: WindowID = WindowID(),
		appCore: AppCore,
		window: ArcWindow? = nil,
		layout: ArcLayoutContainerView? = nil,
		preferredSpaceID: UUID? = nil,
		showWindow: Bool = false,
		managesStageChromeDirectly: Bool = true
	) {
		self.id = id
		self.appCore = appCore
		let resolvedWindow = window ?? ArcWindow()
		let resolvedLayout = layout ?? ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		if resolvedWindow.contentView !== resolvedLayout {
			resolvedWindow.contentView = resolvedLayout
		}
		self.window = resolvedWindow
		self.layout = resolvedLayout
		self.viewport = WindowViewportState(windowID: id)
		self.stageReconciler = StageReconciler(
			windowID: id,
			engineGateway: appCore.engineGateway,
			tabLifecycleService: appCore.tabLifecycleService
		)
		self.showWindow = showWindow
		self.managesStageChromeDirectly = managesStageChromeDirectly
		self.lastActivatedAt = appCore.now()

		self.viewport.seedFromSnapshot(appCore.state.snapshot, preferredSpaceID: preferredSpaceID)
		wireInternalCallbacks()
	}

	private func wireInternalCallbacks() {
		let existingFocusLockChanged = layout.overlayController.onFocusLockChanged
		layout.overlayController.onFocusLockChanged = { [weak self] locked in
			existingFocusLockChanged?(locked)
			self?.stageReconciler.isFocusLocked = locked
		}
		stageReconciler.onHandleAttachedToWindow = { [weak self] handle, windowID in
			self?.windowManager?.recordAttachedHandle(handle, in: windowID)
		}
		stageReconciler.onHandleDetachedFromWindow = { [weak self] handle, windowID in
			self?.windowManager?.recordDetachedHandle(handle, from: windowID)
		}
	}

	func touchActivationTimestamp() {
		lastActivatedAt = appCore.now()
	}

	// MARK: - Space & Tab Selection

	func switchToSpace(_ spaceID: UUID, focusActiveTab: Bool = true) {
		guard !isClosed, let targetSpace = appCore.state.space(for: spaceID) else { return }
		let previousProfileID = activeProfileID
		let previousDisplayedIDs = currentlyDisplayedItemIDs

		viewport.selectSpace(spaceID, fallbackActiveItemID: targetSpace.activeItemID)
		if let activeInTarget = viewport.activeItem(in: appCore.state),
		   activeInTarget.splitGroupID != nil {
			viewport.setFocusedSplitPaneItemID(activeInTarget.id, inSpace: spaceID)
		} else {
			viewport.setFocusedSplitPaneItemID(nil)
		}

		if previousProfileID != targetSpace.profileID {
			handleProfileSwitch(from: previousProfileID, to: targetSpace.profileID)
		}

		reconcileStage(focusActiveTab: focusActiveTab)
		syncStageOverlaysForActiveTab()
		if let theme = activeSpace?.theme {
			layout.applyTheme(theme, animated: false)
		}

		let nextDisplayedIDs = currentlyDisplayedItemIDs
		let released = previousDisplayedIDs.subtracting(nextDisplayedIDs)
		if !released.isEmpty {
			windowManager?.broadcastAutoReclaim(releasedItemIDs: released, from: id)
		}
	}

	/// Selects `itemID` in this window. If `itemID` (or its Split Group) is currently
	/// attached in another window, performs atomic multi-window adoption via `WindowManager`.
	func selectItem(_ itemID: UUID, focusActiveTab: Bool = true) {
		guard !isClosed, let item = appCore.state.item(for: itemID), item.kind == .tab else { return }
		let previousDisplayedIDs = currentlyDisplayedItemIDs
		let previousProfileID = activeProfileID

		if let targetSpaceID = item.spaceID ?? viewport.activeSpaceID ?? appCore.state.firstSpace(forProfile: item.profileID)?.id,
		   targetSpaceID != viewport.activeSpaceID {
			viewport.selectSpace(targetSpaceID, fallbackActiveItemID: item.id)
			if previousProfileID != item.profileID {
				handleProfileSwitch(from: previousProfileID, to: item.profileID)
			}
		}

		if let groupID = item.splitGroupID,
		   appCore.state.splitMembers(for: groupID).count >= 2,
		   let manager = windowManager {
			let members = appCore.state.splitMembers(for: groupID)
			let anyOwnedElsewhere = members.contains { member in
				if let handle = appCore.state.tabRuntime.handle(forItemID: member.id),
				   let owner = manager.attachedWindowID(forTabHandle: EngineTabHandle(rawValue: handle)),
				   owner != id {
					return true
				}
				return viewport.isPaneYielded(member.id)
			}
			if anyOwnedElsewhere {
				_ = manager.adoptSplitGroup(groupID, focusedItemID: item.id, into: id)
				let released = previousDisplayedIDs.subtracting(currentlyDisplayedItemIDs)
				if !released.isEmpty {
					manager.broadcastAutoReclaim(releasedItemIDs: released, from: id)
				}
				return
			}
		}

		if let manager = windowManager,
		   let handle = appCore.state.tabRuntime.handle(forItemID: item.id),
		   let owner = manager.attachedWindowID(forTabHandle: EngineTabHandle(rawValue: handle)),
		   owner != id {
			_ = manager.adoptTab(item.id, into: id, focusAdoptedTab: focusActiveTab)
			let released = previousDisplayedIDs.subtracting(currentlyDisplayedItemIDs)
			if !released.isEmpty {
				manager.broadcastAutoReclaim(releasedItemIDs: released, from: id)
			}
			return
		}

		if let targetSpaceID = viewport.activeSpaceID {
			let isSplit = item.splitGroupID.map { appCore.state.splitMembers(for: $0).count >= 2 } ?? false
			viewport.selectItem(item.id, inSpace: targetSpaceID, isSplitMember: isSplit)
		}
		reconcileStage(focusActiveTab: focusActiveTab)
		syncStageOverlaysForActiveTab()
		if let profileID = activeProfileID {
			windowManager?.syncProfilePartition(forProfile: profileID)
		}

		let released = previousDisplayedIDs.subtracting(currentlyDisplayedItemIDs)
		if !released.isEmpty {
			windowManager?.broadcastAutoReclaim(releasedItemIDs: released, from: id)
		}
	}

	// MARK: - Profile Switch & Headless Window Host Lifecycle

	/// Enforces the exact multi-profile window host sequence:
	/// 1. Evict old profile warm pool (`tab_detach`),
	/// 2. Destination-first failover sync of remaining old-profile tabs,
	/// 3. `window_unregister` old host,
	/// 4. `window_register` new profile host (at-most-1 `windowHandle` per window).
	func handleProfileSwitch(from oldProfileID: UUID?, to newProfileID: UUID?) {
		if let oldProfileID, oldProfileID != newProfileID {
			stageReconciler.evictWarmPoolForProfile(oldProfileID)
			for handle in Array(stageReconciler.attachedHandles) {
				if appCore.state.tabRuntime.runtime(forHandle: handle.rawValue)?.profileID == oldProfileID {
					stageReconciler.detachTab(handle, in: layout.stage, resetDevToolsLayout: true)
				}
			}
			let failoverPlan = windowManager?.failoverSyncPlan(forProfile: oldProfileID, excludingWindowID: id)
			appCore.windowTabPartitioner.unregisterWindow(
				id,
				onEvictWarmPool: { [weak self] _, evictedProfileID in
					self?.stageReconciler.evictWarmPoolForProfile(evictedProfileID)
				},
				failoverPlanForProfile: { profileID in
					profileID == oldProfileID ? failoverPlan : nil
				}
			)
		}

		guard let newProfileID else { return }
		activateWindowHostIfReady(forProfile: newProfileID)
	}

	@discardableResult
	func activateWindowHostIfReady(
		forProfile explicitProfileID: UUID? = nil,
		isWindowActive: Bool? = nil
	) -> (handle: EngineWindowHandle?, status: ri_status) {
		guard !isClosed,
		      let profileID = explicitProfileID ?? activeProfileID,
		      appCore.state.isProfileReady(profileID),
		      let profileHandle = appCore.state.profileRuntime.handle(forProfileID: profileID) else {
			return (nil, RI_NOT_READY)
		}
		let activeFlag = isWindowActive ?? isWindowActiveForHost
		let failoverProvider: (UUID) -> WindowTabPartitioner.FailoverSyncPlan? = { [weak self] oldProfileID in
			guard let self else { return nil }
			return self.windowManager?.failoverSyncPlan(forProfile: oldProfileID, excludingWindowID: self.id)
		}
		let bindResult = appCore.windowTabPartitioner.bindWindow(
			id,
			toProfile: profileID,
			profileHandle: profileHandle,
			nativeWindow: window,
			onEvictWarmPool: { [weak self] _, evictedProfileID in
				self?.stageReconciler.evictWarmPoolForProfile(evictedProfileID)
			},
			failoverPlanForOldProfile: failoverProvider
		)
		guard bindResult.status == RI_OK, let handle = bindResult.handle else {
			return (nil, bindResult.status)
		}
		_ = appCore.windowTabPartitioner.setWindowActivity(
			windowID: id,
			profileID: profileID,
			isActive: activeFlag
		)
		windowManager?.syncProfilePartition(forProfile: profileID)
		return (EngineWindowHandle(rawValue: handle), RI_OK)
	}

	// MARK: - Stage Reconciliation & Attachment Quiescing

	func reconcileStage(focusActiveTab: Bool = true) {
		guard !isClosed else { return }
		stageReconciler.reconcile(
			viewport: viewport,
			state: appCore.state,
			layout: layout,
			ensureLiveHandle: { [weak self] item in
				self?.ensureLiveHandle(for: item)
			},
			focusActiveTab: focusActiveTab,
			onBringHere: { [weak self] itemID in
				guard let self else { return }
				_ = self.windowManager?.bringHereSinglePane(itemID, in: self.id)
			},
			onBringAllSplitPanesHere: { [weak self] groupID in
				guard let self else { return }
				_ = self.windowManager?.bringAllSplitPanesHere(for: groupID, in: self.id)
			}
		)
	}

	func ensureLiveHandle(for item: SidebarItemRecord) -> EngineTabHandle? {
		if let custom = onEnsureLiveHandle {
			return custom(item)
		}
		if let existing = appCore.state.tabRuntime.handle(forItemID: item.id) {
			return EngineTabHandle(rawValue: existing)
		}
		guard let profileHandle = appCore.state.profileRuntime.handle(forProfileID: item.profileID) else {
			return nil
		}
		let targetURL = item.effectiveURL.flatMap { $0.isEmpty ? nil : $0 } ?? "about:blank"
		var newHandle: UInt64 = 0
		let status = targetURL.withCString { appCore.api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		guard status == RI_OK, newHandle != 0 else { return nil }
		var runtime = LiveTabRuntimeState(itemID: item.id, profileID: item.profileID, handle: newHandle)
		runtime.provisionalURL = targetURL
		runtime.committedURL = (targetURL == "about:blank") ? "about:blank" : item.effectiveURL
		appCore.tabLifecycleService.registerLiveTab(runtime)
		return EngineTabHandle(rawValue: newHandle)
	}

	/// Quiesces transient window-scoped attachments for `handle` (Step 2 of `adoptTab`):
	/// HTML5 fullscreen, Extension Popup hold, and active context menu.
	func quiesceAttachments(forTab handle: EngineTabHandle) {
		stageReconciler.quiesceHTML5FullScreen(forTab: handle, layout: layout)
		if let onQuiesceExtensionPopupForTab {
			onQuiesceExtensionPopupForTab(handle)
		} else {
			let popupController = appCore.extensionService.extensionPopupController
			if popupController.isPresented && popupController.activeTabHandle == handle {
				appCore.extensionService.dismissPopupIfPresented()
			}
		}
		onCancelContextMenuForTab?(handle)
	}

	func syncStageOverlaysForActiveTab() {
		guard !isClosed else { return }
		let state = appCore.state
		var resolvedPrompt: PendingPermissionPrompt?
		var requestingItemID: UUID?

		if let active = viewport.activeItem(in: state), !viewport.isPaneYielded(active.id),
		   let runtime = state.tabRuntime.runtime(forItemID: active.id) {
			if let prompt = runtime.pendingPermissions.first {
				resolvedPrompt = prompt
				requestingItemID = active.id
			}
			layout.stage.setFindState(runtime.findState)
		} else {
			layout.stage.setFindState(TabFindState())
		}

		if resolvedPrompt == nil, activeSplitGroup != nil {
			for member in activeSplitMembers where !viewport.isPaneYielded(member.id) {
				if let prompt = state.tabRuntime.runtime(forItemID: member.id)?.pendingPermissions.first {
					resolvedPrompt = prompt
					requestingItemID = member.id
					break
				}
			}
		}
		layout.stage.setPermissionPrompt(resolvedPrompt, requestingItemID: requestingItemID)
		layout.syncPermissionPopover(requestingItemID: requestingItemID)
	}

	// MARK: - Direct Delta Receivers (Zero Projection Coordinator)

	func applyWorkspaceDelta(_ delta: WorkspaceDelta) {
		guard !isClosed else { return }
		let snapshot = appCore.state.snapshot

		// Multi-window Universal Undo (§3.4 #6): restore selection ONLY in originatingWindowID;
		// sibling windows reconcile their own viewports independently.
		switch delta.kind {
		case .undoApplied, .redoApplied:
			if delta.originatingWindowID == nil || delta.originatingWindowID == id {
				if let snapSpaceID = snapshot.activeSpaceID {
					let spaceActive = snapshot.spaces.first(where: { $0.id == snapSpaceID })?.activeItemID
					viewport.selectSpace(snapSpaceID, fallbackActiveItemID: spaceActive)
					if let spaceActive {
						let isSplit = appCore.state.item(for: spaceActive)?.splitGroupID != nil
						viewport.selectItem(spaceActive, inSpace: snapSpaceID, isSplitMember: isSplit)
					}
				}
			}
			viewport.reconcile(against: snapshot)
		default:
			viewport.reconcile(against: snapshot)
		}

		if managesStageChromeDirectly {
			stageReconciler.syncSplitPanesChrome(viewport: viewport, state: appCore.state, layout: layout)
			stageReconciler.syncBezelLoadingBars(viewport: viewport, state: appCore.state, layout: layout, animated: false)
		}
		onApplyWorkspaceDelta?(delta)
	}

	func applyTabRuntimeDelta(_ delta: TabRuntimeDelta) {
		guard !isClosed else { return }
		guard managesStageChromeDirectly else {
			onApplyTabRuntimeDelta?(delta)
			return
		}
		let visibleIDs = currentlyDisplayedItemIDs
		switch delta {
		case .loadProgressChanged(let itemID, _),
		     .navStateChanged(let itemID, _, _, _):
			if visibleIDs.contains(itemID) {
				stageReconciler.syncSplitPanesChrome(viewport: viewport, state: appCore.state, layout: layout)
				stageReconciler.syncBezelLoadingBars(viewport: viewport, state: appCore.state, layout: layout, animated: true)
			}
		case .findResultUpdated(let itemID, _),
		     .permissionsChanged(let itemID, _):
			if visibleIDs.contains(itemID) {
				syncStageOverlaysForActiveTab()
			}
		case .tabClosed(let itemID, let handle, _):
			_ = viewport.reclaimYieldedPane(itemID)
			let tabHandle = EngineTabHandle(rawValue: handle)
			if stageReconciler.isAttached(tabHandle) || stageReconciler.isWarmPooled(tabHandle) {
				stageReconciler.detachTab(tabHandle, in: layout.stage, resetDevToolsLayout: true)
			}
			if visibleIDs.contains(itemID) {
				stageReconciler.syncSplitPanesChrome(viewport: viewport, state: appCore.state, layout: layout)
				stageReconciler.syncBezelLoadingBars(viewport: viewport, state: appCore.state, layout: layout, animated: false)
			}
		default:
			break
		}
		onApplyTabRuntimeDelta?(delta)
	}

	// MARK: - Teardown

	/// Detaches all stage and warm-pool handles owned by this window without
	/// destroying process-scoped undocked DevTools or standalone popup windows.
	func detachForWindowClose() {
		guard !isClosed else { return }
		isClosed = true
		stageReconciler.detachAllStageHandles(in: layout.stage)
		layout.overlayController.releaseAllFocusLocks(restoreWebFocusIfAppropriate: false)
		layout.permissionPopoverController.dismiss()
		ArcModalPresenter.dismiss(in: window, animated: false, notify: false)
		if showWindow {
			window.orderOut(nil)
		}
	}
}
