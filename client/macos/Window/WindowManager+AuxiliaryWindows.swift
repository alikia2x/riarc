import AppKit
import Foundation

// MARK: - Cross-Window Drag Session Metadata

/// Process-scoped metadata for an active cross-window drag session, ensuring
/// dragging from Window A into Window B's sidebar or Stage shares one immutable
/// `DragPayload` and a single floating `DragPreviewOverlay`.
struct ActiveDragSession {
	let dragToken: UUID
	let payload: DragPayload
	let originWindowID: WindowID
	let previewOverlay: DragPreviewOverlay?

	init(
		dragToken: UUID = UUID(),
		payload: DragPayload,
		originWindowID: WindowID,
		previewOverlay: DragPreviewOverlay? = nil
	) {
		self.dragToken = dragToken
		self.payload = payload
		self.originWindowID = originWindowID
		self.previewOverlay = previewOverlay
	}
}

extension WindowManager {
	// MARK: - Profile Tab Partitioning & Destination-First Failover

	/// Computes the canonical tab partition for `profileID` across open windows:
	/// `(attached in W) -> W`, `(background live tab in a Space displayed by W) -> W`,
	/// else `primaryWindow(forProfile: profileID)`.
	func computePartitionAssignments(
		forProfile profileID: UUID,
		excludingWindowID: WindowID? = nil
	) -> [WindowTabPartitioner.TabAssignment] {
		let candidates = openSessions.filter {
			!$0.isClosed
				&& $0.id != excludingWindowID
				&& appCore.windowTabPartitioner.windowHandle(for: $0.id, profileID: profileID) != nil
		}
		guard !candidates.isEmpty else { return [] }

		let candidateIDs = Set(candidates.map(\.id))
		let fallbackPrimaryID: WindowID
		if let primary = primaryWindow(forProfile: profileID), candidateIDs.contains(primary.id) {
			fallbackPrimaryID = primary.id
		} else {
			fallbackPrimaryID = candidates[0].id
		}

		let orderedHandles = appCore.state.orderedLiveTabHandles(forProfile: profileID)
		var tabsByWindow: [WindowID: [ri_handle]] = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, []) })

		for handle in orderedHandles {
			let ownerWindowID: WindowID
			if let attachedOwner = attachedWindowByHandle[EngineTabHandle(rawValue: handle)],
			   candidateIDs.contains(attachedOwner) {
				ownerWindowID = attachedOwner
			} else if let itemSpaceID = appCore.state.item(forHandle: handle)?.spaceID,
			          let spaceWindow = candidates.first(where: { $0.activeSpaceID == itemSpaceID }) {
				ownerWindowID = spaceWindow.id
			} else {
				ownerWindowID = fallbackPrimaryID
			}
			tabsByWindow[ownerWindowID, default: []].append(handle)
		}

		return candidates.map { session in
			let tabs = tabsByWindow[session.id] ?? []
			let activeTab: ri_handle
			if let activeItem = session.activeItem,
			   activeItem.profileID == profileID,
			   !session.viewport.isPaneYielded(activeItem.id),
			   let handle = appCore.state.tabRuntime.handle(forItemID: activeItem.id),
			   tabs.contains(handle) {
				activeTab = handle
			} else if let attached = session.stageReconciler.activeAttachedHandle, tabs.contains(attached) {
				activeTab = attached
			} else {
				activeTab = tabs.first ?? 0
			}
			return WindowTabPartitioner.TabAssignment(windowID: session.id, tabs: tabs, activeTab: activeTab)
		}
	}

	func failoverSyncPlan(
		forProfile profileID: UUID,
		excludingWindowID: WindowID
	) -> WindowTabPartitioner.FailoverSyncPlan? {
		let assignments = computePartitionAssignments(forProfile: profileID, excludingWindowID: excludingWindowID)
		guard let target = assignments.first(where: { $0.windowID == primaryWindow(forProfile: profileID)?.id })
			?? assignments.first else {
			return nil
		}
		return WindowTabPartitioner.FailoverSyncPlan(
			destinationWindowID: target.windowID,
			tabs: target.tabs,
			activeTab: target.activeTab
		)
	}

	func syncProfilePartition(forProfile profileID: UUID) {
		let assignments = computePartitionAssignments(forProfile: profileID)
		guard !assignments.isEmpty else { return }
		_ = appCore.windowTabPartitioner.syncProfilePartition(profileID: profileID, assignments: assignments)
	}

	func syncPartitionAfterTransfer(
		profileID: UUID,
		destination: WindowID,
		source: WindowID?
	) {
		let assignments = computePartitionAssignments(forProfile: profileID)
		let byWindow = Dictionary(uniqueKeysWithValues: assignments.map { ($0.windowID, $0) })
		guard let destAssignment = byWindow[destination] else {
			syncProfilePartition(forProfile: profileID)
			return
		}
		if let source, source != destination, let sourceAssignment = byWindow[source] {
			_ = appCore.windowTabPartitioner.syncTransfer(
				profileID: profileID,
				destinationWindowID: destination,
				destinationTabs: destAssignment.tabs,
				destinationActiveTab: destAssignment.activeTab,
				sourceWindowID: source,
				sourceTabs: sourceAssignment.tabs,
				sourceActiveTab: sourceAssignment.activeTab
			)
		} else {
			_ = appCore.windowTabPartitioner.syncTabs(
				for: destination,
				profileID: profileID,
				tabs: destAssignment.tabs,
				activeTab: destAssignment.activeTab
			)
		}
	}

	// MARK: - Process-Scoped Auxiliary Window Registries (Keyed by EngineTabHandle)

	func registerUndockedDevTools(_ controller: DevToolsWindowController, forTab handle: ri_handle) {
		guard handle != 0 else { return }
		undockedDevToolsWindows[EngineTabHandle(rawValue: handle)] = controller
		appCore.state.tabRuntime.undockedDevToolsWindows[handle] = controller
	}

	func undockedDevTools(forTab handle: ri_handle) -> DevToolsWindowController? {
		undockedDevToolsWindows[EngineTabHandle(rawValue: handle)]
	}

	@discardableResult
	func removeUndockedDevTools(forTab handle: ri_handle) -> DevToolsWindowController? {
		appCore.state.tabRuntime.undockedDevToolsWindows.removeValue(forKey: handle)
		return undockedDevToolsWindows.removeValue(forKey: EngineTabHandle(rawValue: handle))
	}

	func closeUndockedDevTools(forTab handle: ri_handle) {
		removeUndockedDevTools(forTab: handle)?.dismissProgrammatically()
	}

	func registerStandalonePopup(_ controller: StandalonePopupWindowController, forTab handle: ri_handle) {
		guard handle != 0 else { return }
		standalonePopupWindows[EngineTabHandle(rawValue: handle)] = controller
		appCore.extensionService.standalonePopupWindows[handle] = controller
	}

	func standalonePopup(forTab handle: ri_handle) -> StandalonePopupWindowController? {
		standalonePopupWindows[EngineTabHandle(rawValue: handle)]
	}

	@discardableResult
	func removeStandalonePopup(forTab handle: ri_handle) -> StandalonePopupWindowController? {
		appCore.extensionService.standalonePopupWindows.removeValue(forKey: handle)
		return standalonePopupWindows.removeValue(forKey: EngineTabHandle(rawValue: handle))
	}

	func closeStandalonePopup(forTab handle: ri_handle) {
		removeStandalonePopup(forTab: handle)?.dismissProgrammatically()
	}

	// MARK: - Cross-Window Drag Session

	@discardableResult
	func beginCrossWindowDrag(
		payload: DragPayload,
		originWindowID: WindowID,
		previewOverlay: DragPreviewOverlay? = nil
	) -> ActiveDragSession {
		let session = ActiveDragSession(
			payload: payload,
			originWindowID: originWindowID,
			previewOverlay: previewOverlay
		)
		activeDragSession = session
		return session
	}

	func endCrossWindowDrag(token: UUID? = nil) {
		if let token, activeDragSession?.dragToken != token { return }
		activeDragSession?.previewOverlay?.hideImmediately()
		activeDragSession = nil
	}
}
