import AppKit
import Foundation

/// Process-scoped manager owning all open `WindowSession`s, per-profile primary-window
/// failover, process-scoped undocked `DevToolsWindowController` &
/// `StandalonePopupWindowController` registries (keyed by `EngineTabHandle`),
/// cross-window `ActiveDragSession` metadata, `AppWindowRouting`, and atomic `adoptTab`.
final class WindowManager: AppWindowRouting, WindowRoutingQueryProvider {
	let appCore: AppCore

	private(set) var sessionsByID: [WindowID: WindowSession] = [:]
	private(set) var mruWindowOrder: [WindowID] = []
	var attachedWindowByHandle: [EngineTabHandle: WindowID] = [:]
	private(set) var primaryWindowByProfile: [UUID: WindowID] = [:]

	// Process-scoped auxiliary windows keyed by `EngineTabHandle` so closing
	// Window A never destroys Window B's undocked DevTools or standalone popups.
	var undockedDevToolsWindows: [EngineTabHandle: DevToolsWindowController] = [:]
	var standalonePopupWindows: [EngineTabHandle: StandalonePopupWindowController] = [:]

	// Cross-window drag session state.
	var activeDragSession: ActiveDragSession?

	// Narrow routing hooks for facade / app-level command integration.
	var onOpenURL: ((String, WindowID?) -> Void)?
	var onNewWindow: ((UUID?) -> WindowID?)?
	var onNewTab: ((WindowID?, String?) -> Void)?
	var onReopen: (() -> Void)?
	var onRequestQuitConfirmation: (() -> Void)?

	private var workspaceDeltaObserverID: UUID?
	private var tabRuntimeDeltaObserverID: UUID?
	private(set) var isShutdown = false

	init(appCore: AppCore) {
		self.appCore = appCore
		appCore.windowRouter = self
		appCore.eventWindowRouter.queryProvider = self
		installDeltaObservers()
	}

	deinit {
		removeDeltaObservers()
	}

	private func installDeltaObservers() {
		workspaceDeltaObserverID = appCore.workspaceController.addDeltaObserver { [weak self] delta in
			self?.broadcastWorkspaceDelta(delta)
		}
		tabRuntimeDeltaObserverID = appCore.tabLifecycleService.addDeltaObserver { [weak self] delta in
			self?.broadcastTabRuntimeDelta(delta)
		}
	}

	private func removeDeltaObservers() {
		if let id = workspaceDeltaObserverID {
			appCore.workspaceController.removeDeltaObserver(id)
			workspaceDeltaObserverID = nil
		}
		if let id = tabRuntimeDeltaObserverID {
			appCore.tabLifecycleService.removeDeltaObserver(id)
			tabRuntimeDeltaObserverID = nil
		}
	}

	// MARK: - Window Session Ownership & Queries

	var openSessions: [WindowSession] {
		mruWindowOrder.compactMap { sessionsByID[$0] }
	}

	var openWindowCount: Int { sessionsByID.count }

	func session(for windowID: WindowID) -> WindowSession? {
		sessionsByID[windowID]
	}

	@discardableResult
	func registerSession(_ session: WindowSession, makeActive: Bool = true) -> WindowSession {
		session.windowManager = self
		sessionsByID[session.id] = session
		mruWindowOrder.removeAll { $0 == session.id }
		if makeActive {
			mruWindowOrder.insert(session.id, at: 0)
			session.touchActivationTimestamp()
			if let profileID = session.activeProfileID {
				primaryWindowByProfile[profileID] = session.id
			}
		} else {
			mruWindowOrder.append(session.id)
			if let profileID = session.activeProfileID, primaryWindowByProfile[profileID] == nil {
				primaryWindowByProfile[profileID] = session.id
			}
		}
		return session
	}

	@discardableResult
	func openWindow(
		id: WindowID = WindowID(),
		spaceID: UUID? = nil,
		showWindow: Bool = false,
		makeActive: Bool = true,
		activateHost: Bool = true
	) -> WindowSession {
		let session = WindowSession(
			id: id,
			appCore: appCore,
			preferredSpaceID: spaceID,
			showWindow: showWindow
		)
		registerSession(session, makeActive: makeActive)
		if activateHost {
			_ = session.activateWindowHostIfReady(isWindowActive: makeActive)
		}
		if makeActive {
			markWindowActive(session.id)
		}
		return session
	}

	/// Marks `windowID` as the most recently active window, updates primary-window
	/// failover for its active profile, and activates its Chromium `SdkBrowserHost`
	/// (deactivating sibling hosts in the same profile first).
	func markWindowActive(_ windowID: WindowID) {
		guard let session = sessionsByID[windowID], !session.isClosed else { return }
		mruWindowOrder.removeAll { $0 == windowID }
		mruWindowOrder.insert(windowID, at: 0)
		session.touchActivationTimestamp()
		if let profileID = session.activeProfileID {
			primaryWindowByProfile[profileID] = windowID
			if appCore.windowTabPartitioner.windowHandle(for: windowID, profileID: profileID) != nil {
				_ = appCore.windowTabPartitioner.setActiveWindow(windowID, forProfile: profileID)
			}
		}
	}

	func primaryWindow(forProfile profileID: UUID) -> WindowSession? {
		if let primaryID = primaryWindowByProfile[profileID],
		   let session = sessionsByID[primaryID],
		   !session.isClosed,
		   session.activeProfileID == profileID {
			return session
		}
		if let matching = mruWindowOrder.compactMap({ sessionsByID[$0] })
			.first(where: { !$0.isClosed && $0.activeProfileID == profileID }) {
			primaryWindowByProfile[profileID] = matching.id
			return matching
		}
		return mruWindowOrder.compactMap { sessionsByID[$0] }.first { !$0.isClosed }
	}

	func closeWindow(_ windowID: WindowID) {
		guard let closing = sessionsByID.removeValue(forKey: windowID) else { return }
		let closingProfileID = closing.activeProfileID
		var releasedItemIDs = closing.currentlyDisplayedItemIDs
		for handle in closing.stageReconciler.attachedHandles {
			if let itemID = appCore.state.tabRuntime.itemID(forHandle: handle) {
				releasedItemIDs.insert(itemID)
			}
		}

		mruWindowOrder.removeAll { $0 == windowID }
		for (profileID, primaryID) in Array(primaryWindowByProfile) where primaryID == windowID {
			primaryWindowByProfile.removeValue(forKey: profileID)
			if let replacement = primaryWindow(forProfile: profileID) {
				primaryWindowByProfile[profileID] = replacement.id
			}
		}

		// Clear attachment ownership pointing to the closing window BEFORE computing failover plan.
		for (handleKey, ownerID) in Array(attachedWindowByHandle) where ownerID == windowID {
			attachedWindowByHandle.removeValue(forKey: handleKey)
		}

		// Failover-sync remaining tabs for `closingProfileID` destination-first BEFORE `window_unregister`.
		let failoverPlan = closingProfileID.flatMap {
			failoverSyncPlan(forProfile: $0, excludingWindowID: windowID)
		}
		appCore.windowTabPartitioner.unregisterWindow(
			windowID,
			onEvictWarmPool: { _, evictedProfileID in
				closing.stageReconciler.evictWarmPoolForProfile(evictedProfileID)
			},
			failoverPlanForProfile: { profileID in
				profileID == closingProfileID ? failoverPlan : nil
			}
		)

		// Detach stage and warm pool handles without touching process-scoped
		// undocked DevTools or standalone popup windows.
		closing.detachForWindowClose()

		// Auto-reclaim any tabs that surviving windows had yielded to `windowID`.
		broadcastAutoReclaim(releasedItemIDs: releasedItemIDs, from: windowID)

		if let activeRemaining = mruWindowOrder.first {
			markWindowActive(activeRemaining)
		}
	}

	func recordAttachedHandle(_ handle: ri_handle, in windowID: WindowID) {
		guard handle != 0 else { return }
		attachedWindowByHandle[EngineTabHandle(rawValue: handle)] = windowID
	}

	func recordDetachedHandle(_ handle: ri_handle, from windowID: WindowID) {
		let key = EngineTabHandle(rawValue: handle)
		if attachedWindowByHandle[key] == windowID {
			attachedWindowByHandle.removeValue(forKey: key)
		}
	}

	// MARK: - Profile Close Cleanup

	/// Purges `profileID`'s warm pools across every open window, closes standalone
	/// popups and undocked DevTools for `profileID`, and unregisters all
	/// `(WindowID, ProfileID)` Chromium hosts before `profile_close`.
	func prepareForProfileClose(profileID: UUID, profileHandle: ri_handle) {
		for session in openSessions {
			session.stageReconciler.evictWarmPoolForProfile(profileID)
			for handle in Array(session.stageReconciler.attachedHandles) {
				if appCore.state.tabRuntime.runtime(forHandle: handle)?.profileID == profileID {
					session.stageReconciler.detachTab(handle, in: session.layout.stage, resetDevToolsLayout: true)
				}
			}
		}

		for (key, popup) in Array(standalonePopupWindows) where popup.profileID == profileID {
			standalonePopupWindows.removeValue(forKey: key)
			popup.dismissProgrammatically()
		}
		for (key, devTools) in Array(undockedDevToolsWindows) {
			if appCore.state.tabRuntime.runtime(forHandle: key.rawValue)?.profileID == profileID {
				undockedDevToolsWindows.removeValue(forKey: key)
				devTools.dismissProgrammatically()
			}
		}

		appCore.prepareForProfileClose(
			profileID: profileID,
			profileHandle: profileHandle,
			onEvictWarmPool: { [weak self] windowID, evictedProfileID in
				self?.sessionsByID[windowID]?.stageReconciler.evictWarmPoolForProfile(evictedProfileID)
			}
		)
	}

	// MARK: - Delta Broadcasts

	private func broadcastWorkspaceDelta(_ delta: WorkspaceDelta) {
		for session in openSessions {
			session.applyWorkspaceDelta(delta)
		}
	}

	private func broadcastTabRuntimeDelta(_ delta: TabRuntimeDelta) {
		if case .tabClosed(_, let handle, _) = delta {
			attachedWindowByHandle.removeValue(forKey: EngineTabHandle(rawValue: handle))
			closeUndockedDevTools(forTab: handle)
		}
		for session in openSessions {
			session.applyTabRuntimeDelta(delta)
		}
	}

	// MARK: - WindowRoutingQueryProvider

	func attachedWindowID(forTabHandle tabHandle: ri_handle) -> WindowID? {
		guard tabHandle != 0 else { return nil }
		return attachedWindowByHandle[EngineTabHandle(rawValue: tabHandle)]
	}

	func windowIDDisplayingSpace(_ spaceID: UUID) -> WindowID? {
		mruWindowOrder.first { id in
			guard let session = sessionsByID[id], !session.isClosed else { return false }
			return session.activeSpaceID == spaceID
		}
	}

	func primaryWindowID(forProfile profileID: UUID) -> WindowID? {
		primaryWindow(forProfile: profileID)?.id
	}

	func mostRecentlyActiveWindowID() -> WindowID? {
		mruWindowOrder.first { sessionsByID[$0]?.isClosed == false }
	}

	func isWindowOpen(_ windowID: WindowID) -> Bool {
		sessionsByID[windowID]?.isClosed == false
	}

	// MARK: - AppWindowRouting

	func openURL(_ url: String, inWindow windowID: WindowID?) {
		onOpenURL?(url, windowID)
	}

	@discardableResult
	func newWindow(spaceID: UUID?) -> WindowID? {
		if let onNewWindow { return onNewWindow(spaceID) }
		return openWindow(spaceID: spaceID, showWindow: false).id
	}

	func newTab(inWindow windowID: WindowID?, url: String?) {
		onNewTab?(windowID, url)
	}

	func reopen() {
		onReopen?()
	}

	func requestQuitConfirmation() {
		onRequestQuitConfirmation?()
	}

	// MARK: - Shutdown

	func shutdown(closeAuxiliaryWindows: Bool = true) {
		guard !isShutdown else { return }
		isShutdown = true
		removeDeltaObservers()
		endCrossWindowDrag()

		if closeAuxiliaryWindows {
			for controller in undockedDevToolsWindows.values { controller.dismissProgrammatically() }
			undockedDevToolsWindows.removeAll()
			for controller in standalonePopupWindows.values { controller.dismissProgrammatically() }
			standalonePopupWindows.removeAll()
		}

		for session in Array(sessionsByID.values) {
			session.detachForWindowClose()
		}
		sessionsByID.removeAll()
		mruWindowOrder.removeAll()
		attachedWindowByHandle.removeAll()
		primaryWindowByProfile.removeAll()

		if appCore.windowRouter === self { appCore.windowRouter = nil }
		if appCore.eventWindowRouter.queryProvider === self { appCore.eventWindowRouter.queryProvider = nil }
	}
}
