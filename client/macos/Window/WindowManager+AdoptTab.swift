import AppKit
import Foundation

// MARK: - Atomic adoptTab Result

struct AdoptTabResult: Equatable {
	let itemID: UUID
	let tabHandle: ri_handle?
	let sourceWindowID: WindowID?
	let targetWindowID: WindowID
	let didDetachFromWarmPool: Bool
	let didTransferDockedDevTools: Bool
	let transferredModal: TransferredWebPlatformModal?
	let succeeded: Bool
}

extension WindowManager {
	// MARK: - Complete Atomic adoptTab Protocol (Steps 1-7)

	/// Atomically transfers live tab `itemID` from its source window (if any) into
	/// `targetWindowID`, enforcing all 7 steps of the multi-window adoption protocol:
	/// 1. Strip from source window warm pool & explicitly call `tab_detach` if warm-pooled.
	/// 2. Quiesce source window HTML5 fullscreen, Extension Popup, and context menu.
	/// 3. Detach docked DevTools in source window capturing side/`inspectedBounds` AND
	///    explicitly reset source `StageWebHostView.applyDevToolsState(.closed)`.
	/// 4. Transfer active modals with `notify: false` (never firing `onCancel`) + prompts/find state.
	/// 5. Mark `itemID` in source window `yieldedPaneItemIDs`, `tab_detach` that pane only,
	///    and display `"Active in Another Window — Bring Here"` leaving sibling Split panes live.
	/// 6. Attach in target window, update `attachedWindowByHandle`, re-attach docked DevTools
	///    if `wasDockedDevTools`, and present transferred prompts.
	/// 7. Call `WindowTabPartitioner.syncTransfer` destination-first.
	@discardableResult
	func adoptTab(
		_ itemID: UUID,
		into targetWindowID: WindowID,
		focusAdoptedTab: Bool = true,
		syncPartitioner: Bool = true,
		updateTargetSelection: Bool = true
	) -> AdoptTabResult {
		guard let targetWindow = sessionsByID[targetWindowID], !targetWindow.isClosed,
		      let item = appCore.state.item(for: itemID), item.kind == .tab else {
			return AdoptTabResult(
				itemID: itemID,
				tabHandle: nil,
				sourceWindowID: nil,
				targetWindowID: targetWindowID,
				didDetachFromWarmPool: false,
				didTransferDockedDevTools: false,
				transferredModal: nil,
				succeeded: false
			)
		}

		guard let handle = targetWindow.ensureLiveHandle(for: item) else {
			return AdoptTabResult(
				itemID: itemID,
				tabHandle: nil,
				sourceWindowID: nil,
				targetWindowID: targetWindowID,
				didDetachFromWarmPool: false,
				didTransferDockedDevTools: false,
				transferredModal: nil,
				succeeded: false
			)
		}

		let handleKey = EngineTabHandle(rawValue: handle)
		let attachedOwnerID = attachedWindowByHandle[handleKey]
		var sourceWindow: WindowSession?
		if let attachedOwnerID, attachedOwnerID != targetWindowID {
			sourceWindow = sessionsByID[attachedOwnerID]
		}

		// Step 1: Strip `handle` from any other window's warm pool and explicitly
		// call `tab_detach(handle)` if it was a hidden warm-pool subview.
		var didDetachFromWarmPool = false
		for otherSession in openSessions where otherSession.id != targetWindowID {
			if otherSession.stageReconciler.stripFromWarmPool(handle, detachFromEngine: true) {
				didDetachFromWarmPool = true
				if sourceWindow == nil {
					sourceWindow = otherSession
				}
			}
		}

		var capturedDockedDevTools: SDKDevToolsState?
		var transferredModal: TransferredWebPlatformModal?

		if let source = sourceWindow, !source.isClosed {
			// Step 2: Quiesce Window A fullscreen / extension popup / context menu for `handle`.
			source.quiesceAttachments(forTab: handle)

			// Step 3: Detach docked DevTools in Window A capturing side/`inspectedBounds`
			// AND explicitly reset Window A's `StageWebHostView.applyDevToolsState(.closed)`.
			let currentDevTools = appCore.state.tabRuntime.devToolsState(forHandle: handle)
			if let detachedState = source.stageReconciler.detachDockedDevTools(
				forTab: handle,
				in: source.layout.stage,
				state: currentDevTools,
				resetHostView: true
			), detachedState.isOpen && detachedState.isDocked {
				capturedDockedDevTools = detachedState
			} else if currentDevTools?.isOpen == true && currentDevTools?.isDocked == true {
				capturedDockedDevTools = currentDevTools
			}

			// Step 4: Transfer active prompts from Window A to Window B with `notify: false`
			// (NEVER firing `onCancel` or `tab_respond_*(accept: false)`).
			transferredModal = appCore.webPlatformModalController.dismissForWindowTransfer(
				forTabHandle: handle,
				in: source.window,
				notify: false
			)

			// Step 5: Mark `itemID` yielded in Window A, `tab_detach` that specific pane
			// only (leaving sibling Split panes live), and show placeholder in that pane.
			let sourceDisplaysItem = source.currentlyDisplayedItemIDs.contains(itemID)
				|| (item.spaceID != nil && source.activeSpaceID == item.spaceID)
			if sourceDisplaysItem {
				source.viewport.markPaneYielded(itemID, to: targetWindowID)
			}
			source.stageReconciler.detachTab(handle, in: source.layout.stage, resetDevToolsLayout: true)
			if sourceDisplaysItem {
				source.reconcileStage(focusActiveTab: false)
				source.syncStageOverlaysForActiveTab()
			}
		}

		// Step 6: Clear yield in Window B, update viewport/stage chrome, attach `WebContentsViewCocoa`,
		// update `attachedWindowByHandle`, re-attach docked DevTools, and present transferred prompts.
		_ = targetWindow.viewport.reclaimYieldedPane(itemID)
		if updateTargetSelection {
			let targetSpaceID = item.spaceID
				?? targetWindow.viewport.activeSpaceID
				?? appCore.state.firstSpace(forProfile: item.profileID)?.id
			if let targetSpaceID {
				let previousProfile = targetWindow.activeProfileID
				if targetWindow.viewport.activeSpaceID != targetSpaceID {
					targetWindow.viewport.selectSpace(targetSpaceID, fallbackActiveItemID: itemID)
					if previousProfile != item.profileID {
						targetWindow.handleProfileSwitch(from: previousProfile, to: item.profileID)
					}
				}
				let isSplit = item.splitGroupID.map { appCore.state.splitMembers(for: $0).count >= 2 } ?? false
				targetWindow.viewport.selectItem(itemID, inSpace: targetSpaceID, isSplitMember: isSplit)
			}
		}

		targetWindow.stageReconciler.syncSplitPanesChrome(
			viewport: targetWindow.viewport,
			state: appCore.state,
			layout: targetWindow.layout
		)
		let targetHostView = targetWindow.layout.stage.webHostView(for: itemID)
		let attached = targetWindow.stageReconciler.attachTab(
			handle,
			profileID: item.profileID,
			to: targetHostView,
			focus: focusAdoptedTab
		)
		guard attached else {
			return AdoptTabResult(
				itemID: itemID,
				tabHandle: handle,
				sourceWindowID: sourceWindow?.id,
				targetWindowID: targetWindowID,
				didDetachFromWarmPool: didDetachFromWarmPool,
				didTransferDockedDevTools: false,
				transferredModal: transferredModal,
				succeeded: false
			)
		}

		attachedWindowByHandle[handleKey] = targetWindowID
		targetWindow.layout.stage.setHasAttachedWebView(true)

		var didTransferDockedDevTools = false
		if let dtState = capturedDockedDevTools {
			targetWindow.stageReconciler.syncDockedDevTools(forTab: handle, state: dtState, in: targetHostView)
			didTransferDockedDevTools = true
		}

		if transferredModal != nil {
			appCore.webPlatformModalController.presentNextModalIfNeeded(in: targetWindow.window)
		}
		targetWindow.syncStageOverlaysForActiveTab()
		targetWindow.stageReconciler.syncBezelLoadingBars(
			viewport: targetWindow.viewport,
			state: appCore.state,
			layout: targetWindow.layout,
			animated: false
		)

		// Step 7: Destination-first `window_sync_tabs` via `WindowTabPartitioner`.
		if syncPartitioner {
			syncPartitionAfterTransfer(
				profileID: item.profileID,
				destination: targetWindowID,
				source: sourceWindow?.id
			)
		}

		return AdoptTabResult(
			itemID: itemID,
			tabHandle: handle,
			sourceWindowID: sourceWindow?.id,
			targetWindowID: targetWindowID,
			didDetachFromWarmPool: didDetachFromWarmPool,
			didTransferDockedDevTools: didTransferDockedDevTools,
			transferredModal: transferredModal,
			succeeded: true
		)
	}

	// MARK: - Same-Space Split Group Policy (Impl TIGHTEN-4)

	/// Atomically adopts ALL panes of Split Group `groupID` into `targetWindowID`,
	/// leaving `"Active in Another Window — Bring Here"` placeholders in any source
	/// window displaying `groupID`, updating `focusedSplitPaneItemID`, and syncing
	/// `WindowTabPartitioner` destination-first.
	@discardableResult
	func adoptSplitGroup(
		_ groupID: UUID,
		focusedItemID: UUID? = nil,
		into targetWindowID: WindowID
	) -> [AdoptTabResult] {
		guard let targetWindow = sessionsByID[targetWindowID], !targetWindow.isClosed else { return [] }
		let members = appCore.state.splitMembers(for: groupID)
		guard members.count >= 2 else {
			if let solo = members.first {
				return [adoptTab(solo.id, into: targetWindowID)]
			}
			return []
		}

		let resolvedFocusID = focusedItemID.flatMap { id in members.contains(where: { $0.id == id }) ? id : nil }
			?? members[0].id
		let profileID = members[0].profileID
		if let spaceID = members[0].spaceID ?? targetWindow.viewport.activeSpaceID {
			let previousProfile = targetWindow.activeProfileID
			if targetWindow.viewport.activeSpaceID != spaceID {
				targetWindow.viewport.selectSpace(spaceID, fallbackActiveItemID: resolvedFocusID)
				if previousProfile != profileID {
					targetWindow.handleProfileSwitch(from: previousProfile, to: profileID)
				}
			}
			targetWindow.viewport.selectItem(resolvedFocusID, inSpace: spaceID, isSplitMember: true)
		}

		var results: [AdoptTabResult] = []
		var primarySourceWindowID: WindowID?
		for member in members {
			let result = adoptTab(
				member.id,
				into: targetWindowID,
				focusAdoptedTab: member.id == resolvedFocusID,
				syncPartitioner: false,
				updateTargetSelection: false
			)
			if primarySourceWindowID == nil {
				primarySourceWindowID = result.sourceWindowID
			}
			results.append(result)
		}

		targetWindow.viewport.setFocusedSplitPaneItemID(resolvedFocusID)
		targetWindow.reconcileStage(focusActiveTab: true)
		syncPartitionAfterTransfer(
			profileID: profileID,
			destination: targetWindowID,
			source: primarySourceWindowID
		)
		return results
	}

	/// Reclaims ONE yielded pane (`itemID`) back into `requestingWindowID` while
	/// leaving sibling Split panes live in the other window.
	@discardableResult
	func bringHereSinglePane(
		_ itemID: UUID,
		in requestingWindowID: WindowID
	) -> AdoptTabResult {
		guard let requestingWindow = sessionsByID[requestingWindowID], !requestingWindow.isClosed else {
			return AdoptTabResult(
				itemID: itemID,
				tabHandle: nil,
				sourceWindowID: nil,
				targetWindowID: requestingWindowID,
				didDetachFromWarmPool: false,
				didTransferDockedDevTools: false,
				transferredModal: nil,
				succeeded: false
			)
		}

		let result = adoptTab(
			itemID,
			into: requestingWindowID,
			focusAdoptedTab: true,
			syncPartitioner: true,
			updateTargetSelection: false
		)
		if result.succeeded {
			let isSplit = appCore.state.item(for: itemID)?.splitGroupID != nil
			if isSplit {
				requestingWindow.viewport.setFocusedSplitPaneItemID(itemID)
			}
			requestingWindow.reconcileStage(focusActiveTab: true)
		}
		return result
	}

	/// Reclaims ALL panes of Split Group `groupID` atomically back into `requestingWindowID`.
	@discardableResult
	func bringAllSplitPanesHere(
		for groupID: UUID,
		focusedItemID: UUID? = nil,
		in requestingWindowID: WindowID
	) -> [AdoptTabResult] {
		adoptSplitGroup(groupID, focusedItemID: focusedItemID, into: requestingWindowID)
	}

	// MARK: - Auto-Reclaim Broadcast

	/// Automatically reclaims yielded panes in surviving windows whenever the window
	/// that adopted them closes or navigates/switches away, so no window is ever
	/// stranded on an `"Active in Another Window — Bring Here"` placeholder.
	func broadcastAutoReclaim(
		releasedItemIDs: Set<UUID>,
		from releasingWindowID: WindowID
	) {
		for session in openSessions where session.id != releasingWindowID && !session.isClosed {
			var reclaimedIDs = session.viewport.reclaimYieldedPanes(releasedItemIDs)
			// Also reclaim any pane explicitly recorded as owned by `releasingWindowID` if that window closed.
			if sessionsByID[releasingWindowID] == nil {
				reclaimedIDs.formUnion(session.viewport.reclaimYieldedPanesOwnedBy(releasingWindowID))
			}
			guard !reclaimedIDs.isEmpty else { continue }

			// Only re-attach items that are not currently attached in a third window.
			var profilesToSync: Set<UUID> = []
			for itemID in reclaimedIDs {
				if let handle = appCore.state.tabRuntime.handle(forItemID: itemID),
				   let currentOwner = attachedWindowByHandle[EngineTabHandle(rawValue: handle)],
				   currentOwner != session.id,
				   sessionsByID[currentOwner]?.isClosed == false {
					session.viewport.markPaneYielded(itemID, to: currentOwner)
					continue
				}
				if let profileID = appCore.state.item(for: itemID)?.profileID {
					profilesToSync.insert(profileID)
				}
			}

			session.reconcileStage(focusActiveTab: false)
			session.syncStageOverlaysForActiveTab()
			for profileID in profilesToSync {
				syncProfilePartition(forProfile: profileID)
			}
		}
	}
}
