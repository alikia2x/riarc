import AppKit
import Foundation

/// Stable process-wide identifier for a native `WindowSession` / `ArcWindow`.
struct WindowID: Hashable, Sendable {
	let rawValue: UUID

	init(_ rawValue: UUID = UUID()) {
		self.rawValue = rawValue
	}
}

/// Composite key pairing a native window with a Chromium profile.
struct WindowHostKey: Hashable, Sendable {
	let windowID: WindowID
	let profileID: UUID
}

/// Coordinates headless Chromium `SdkBrowserHost` window handles across windows
/// and profiles.
///
/// Enforced invariants (matching `sdk/chromium/ri_browser_host.cc` and `ri_engine.cc`):
/// 1. At most ONE live Chromium `windowHandle` per `WindowID`, strictly bound to that
///    window's currently active `ProfileID`. Switching profiles evicts warm-pool tabs,
///    runs optional destination-first failover sync, and unregisters the old host.
/// 2. Destination-first `window_sync_tabs`: whenever tabs move between windows in a
///    profile, `window_sync_tabs(destination)` is ALWAYS called before
///    `window_sync_tabs(source)` so `SdkTabList::SyncTabs` never bounces tabs through
///    the phantom `default_browser_host`.
/// 3. Single active host per profile: activating a window host for Profile `P` calls
///    `window_set_active(otherHost, 0)` on every other window in Profile `P` BEFORE
///    calling `window_set_active(activeHost, 1)`.
/// 4. `profile_close(P)` cleanup: unregisters every `(WindowID, ProfileID)` host for
///    Profile `P` and invokes the warm-pool eviction callback before `profile_close(P)`
///    so `CloseProfile` never fails with `RI_BUSY`.
final class WindowTabPartitioner {
	struct TabAssignment: Equatable {
		let windowID: WindowID
		let tabs: [ri_handle]
		let activeTab: ri_handle
	}

	struct FailoverSyncPlan: Equatable {
		let destinationWindowID: WindowID
		let tabs: [ri_handle]
		let activeTab: ri_handle
	}

	private struct SyncedSnapshot: Equatable {
		let tabs: [ri_handle]
		let activeTab: ri_handle
	}

	private let gateway: EngineGateway
	private var windowHandles: [WindowHostKey: ri_handle] = [:]
	private var activeProfileByWindowID: [WindowID: UUID] = [:]
	private var lastSyncedByHandle: [ri_handle: SyncedSnapshot] = [:]
	private var activeHostByProfileID: [UUID: WindowID] = [:]

	init(gateway: EngineGateway) {
		self.gateway = gateway
	}

	// MARK: - Queries

	var registeredHostCount: Int {
		windowHandles.count
	}

	func registeredHostCount(for windowID: WindowID) -> Int {
		windowHandles.keys.reduce(into: 0) { count, key in
			if key.windowID == windowID {
				count += 1
			}
		}
	}

	func windowHandle(for windowID: WindowID, profileID: UUID) -> ri_handle? {
		windowHandles[WindowHostKey(windowID: windowID, profileID: profileID)]
	}

	func windowHandle(for windowID: WindowID) -> ri_handle? {
		guard let profileID = activeProfileByWindowID[windowID] else { return nil }
		return windowHandles[WindowHostKey(windowID: windowID, profileID: profileID)]
	}

	func windowHandle(forProfile profileID: UUID) -> ri_handle? {
		if let activeWindowID = activeHostByProfileID[profileID],
		   let handle = windowHandles[WindowHostKey(windowID: activeWindowID, profileID: profileID)] {
			return handle
		}
		return windowHandles
			.filter { $0.key.profileID == profileID }
			.min(by: { $0.value < $1.value })?
			.value
	}

	func activeProfileID(for windowID: WindowID) -> UUID? {
		activeProfileByWindowID[windowID]
	}

	func activeWindowID(forProfile profileID: UUID) -> WindowID? {
		activeHostByProfileID[profileID]
	}

	func registeredWindowIDs(forProfile profileID: UUID) -> [WindowID] {
		windowHandles
			.filter { $0.key.profileID == profileID }
			.sorted { $0.value < $1.value }
			.map(\.key.windowID)
	}

	// MARK: - Profile Binding (At-Most-1 Host Per Window)

	/// Binds `windowID` strictly to `profileID`. If `windowID` currently holds a
	/// host for a different profile, that old profile's warm pool is evicted,
	/// remaining tabs are failover-synced destination-first, and the old host is
	/// unregistered before registering the new profile host.
	@discardableResult
	func bindWindow(
		_ windowID: WindowID,
		toProfile profileID: UUID,
		profileHandle: ri_handle,
		nativeWindow: NSWindow?,
		onEvictWarmPool: ((WindowID, UUID) -> Void)? = nil,
		failoverPlanForOldProfile: ((UUID) -> FailoverSyncPlan?)? = nil
	) -> (handle: ri_handle?, status: ri_status) {
		// Unregister any host bound to a different profile on this window first.
		let staleKeys = windowHandles.keys.filter { $0.windowID == windowID && $0.profileID != profileID }
		for staleKey in staleKeys {
			unregisterKey(
				staleKey,
				onEvictWarmPool: onEvictWarmPool,
				failoverPlan: failoverPlanForOldProfile?(staleKey.profileID)
			)
		}

		let targetKey = WindowHostKey(windowID: windowID, profileID: profileID)
		if let existing = windowHandles[targetKey] {
			activeProfileByWindowID[windowID] = profileID
			return (existing, RI_OK)
		}

		guard gateway.hasWindowHostAPI, profileHandle != 0 else {
			activeProfileByWindowID.removeValue(forKey: windowID)
			return (nil, gateway.hasWindowHostAPI ? RI_NOT_READY : RI_UNSUPPORTED)
		}

		let result = gateway.registerWindow(profile: profileHandle, nativeWindow: nativeWindow)
		guard result.status == RI_OK, result.handle != 0 else {
			activeProfileByWindowID.removeValue(forKey: windowID)
			return (nil, result.status)
		}

		windowHandles[targetKey] = result.handle
		activeProfileByWindowID[windowID] = profileID
		return (result.handle, RI_OK)
	}

	/// Unregisters the active host (if any) for `windowID` (e.g. on window close or
	/// while switching to a profile that is not yet ready).
	func unregisterWindow(
		_ windowID: WindowID,
		onEvictWarmPool: ((WindowID, UUID) -> Void)? = nil,
		failoverPlanForProfile: ((UUID) -> FailoverSyncPlan?)? = nil
	) {
		let matchingKeys = windowHandles.keys.filter { $0.windowID == windowID }
		for key in matchingKeys {
			unregisterKey(
				key,
				onEvictWarmPool: onEvictWarmPool,
				failoverPlan: failoverPlanForProfile?(key.profileID)
			)
		}
		activeProfileByWindowID.removeValue(forKey: windowID)
	}

	// MARK: - Single Active Host Per Profile

	/// Sets `activeWindowID` as the sole active Chromium host for `profileID`.
	/// Always calls `window_set_active(otherHost, 0)` on all sibling hosts in
	/// `profileID` BEFORE calling `window_set_active(activeHost, 1)`.
	@discardableResult
	func setActiveWindow(_ activeWindowID: WindowID?, forProfile profileID: UUID) -> ri_status {
		guard gateway.hasWindowHostAPI else { return RI_UNSUPPORTED }
		let profileHosts = windowHandles
			.filter { $0.key.profileID == profileID }
			.sorted { $0.value < $1.value }

		var lastError: ri_status = RI_OK

		// Deactivate all other windows in this profile first.
		for (key, handle) in profileHosts where key.windowID != activeWindowID {
			let status = gateway.setWindowActive(handle, active: false)
			if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
				lastError = status
			}
		}

		// Activate the target window last.
		if let activeWindowID,
		   let activeHandle = windowHandles[WindowHostKey(windowID: activeWindowID, profileID: profileID)] {
			activeHostByProfileID[profileID] = activeWindowID
			let status = gateway.setWindowActive(activeHandle, active: true)
			if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
				lastError = status
			}
		} else {
			activeHostByProfileID.removeValue(forKey: profileID)
		}

		return lastError
	}

	/// Updates active state for a single window while enforcing single-active-host
	/// ordering across siblings in `profileID`.
	@discardableResult
	func setWindowActivity(
		windowID: WindowID,
		profileID: UUID,
		isActive: Bool
	) -> ri_status {
		if isActive {
			return setActiveWindow(windowID, forProfile: profileID)
		}
		guard gateway.hasWindowHostAPI else { return RI_UNSUPPORTED }
		guard let handle = windowHandles[WindowHostKey(windowID: windowID, profileID: profileID)] else {
			return RI_OK
		}
		if activeHostByProfileID[profileID] == windowID {
			activeHostByProfileID.removeValue(forKey: profileID)
		}
		return gateway.setWindowActive(handle, active: false)
	}

	// MARK: - Destination-First Tab Synchronization

	@discardableResult
	func syncTabs(
		for windowID: WindowID,
		profileID: UUID,
		tabs: [ri_handle],
		activeTab: ri_handle
	) -> ri_status {
		guard gateway.hasWindowHostAPI else { return RI_UNSUPPORTED }
		guard let handle = windowHandles[WindowHostKey(windowID: windowID, profileID: profileID)] else {
			return RI_INVALID_HANDLE
		}
		let status = gateway.syncWindowTabs(handle, tabs: tabs, activeTab: activeTab)
		if status == RI_OK {
			lastSyncedByHandle[handle] = SyncedSnapshot(tabs: tabs, activeTab: activeTab)
		}
		return status
	}

	/// Explicitly transfers tabs from `sourceWindowID` to `destinationWindowID`
	/// within `profileID`, ALWAYS calling `window_sync_tabs(destination)` BEFORE
	/// `window_sync_tabs(source)` so Chromium moves tabs directly in one hop.
	@discardableResult
	func syncTransfer(
		profileID: UUID,
		destinationWindowID: WindowID,
		destinationTabs: [ri_handle],
		destinationActiveTab: ri_handle,
		sourceWindowID: WindowID,
		sourceTabs: [ri_handle],
		sourceActiveTab: ri_handle
	) -> ri_status {
		guard gateway.hasWindowHostAPI else { return RI_UNSUPPORTED }
		var lastError: ri_status = RI_OK

		let destStatus = syncTabs(
			for: destinationWindowID,
			profileID: profileID,
			tabs: destinationTabs,
			activeTab: destinationActiveTab
		)
		if destStatus != RI_OK && destStatus != RI_INVALID_HANDLE && destStatus != RI_UNSUPPORTED {
			lastError = destStatus
		}

		if sourceWindowID != destinationWindowID {
			let sourceStatus = syncTabs(
				for: sourceWindowID,
				profileID: profileID,
				tabs: sourceTabs,
				activeTab: sourceActiveTab
			)
			if sourceStatus != RI_OK && sourceStatus != RI_INVALID_HANDLE && sourceStatus != RI_UNSUPPORTED {
				lastError = sourceStatus
			}
		}

		return lastError
	}

	/// Synchronizes a full profile tab partition across all participating windows,
	/// ordering destination windows (gaining tabs) strictly BEFORE source windows
	/// (losing tabs) so zero tabs bounce through `default_browser_host`.
	@discardableResult
	func syncProfilePartition(
		profileID: UUID,
		assignments: [TabAssignment]
	) -> ri_status {
		guard gateway.hasWindowHostAPI else { return RI_UNSUPPORTED }

		var destinationsFirst: [TabAssignment] = []
		var sourcesOrUnchanged: [TabAssignment] = []

		for assignment in assignments {
			let key = WindowHostKey(windowID: assignment.windowID, profileID: profileID)
			guard let handle = windowHandles[key] else { continue }
			let previousSet = Set(lastSyncedByHandle[handle]?.tabs ?? [])
			let nextSet = Set(assignment.tabs)
			let gainsTabs = !nextSet.subtracting(previousSet).isEmpty
			if gainsTabs {
				destinationsFirst.append(assignment)
			} else {
				sourcesOrUnchanged.append(assignment)
			}
		}

		var lastError: ri_status = RI_OK
		for assignment in destinationsFirst + sourcesOrUnchanged {
			let status = syncTabs(
				for: assignment.windowID,
				profileID: profileID,
				tabs: assignment.tabs,
				activeTab: assignment.activeTab
			)
			if status != RI_OK && status != RI_INVALID_HANDLE && status != RI_UNSUPPORTED {
				lastError = status
			}
		}
		return lastError
	}

	// MARK: - Profile Close & Shutdown Cleanup

	/// Unregisters every `(WindowID, ProfileID)` host registered for `profileID`
	/// and invokes `onEvictWarmPool` before `profile_close(P)` so `CloseProfile`
	/// never fails with `RI_BUSY`.
	func prepareForProfileClose(
		profileID: UUID,
		onEvictWarmPool: ((WindowID, UUID) -> Void)? = nil
	) {
		let matchingEntries = windowHandles
			.filter { $0.key.profileID == profileID }
			.sorted { $0.value < $1.value }

		var notifiedWindows: Set<WindowID> = []
		for (key, handle) in matchingEntries {
			onEvictWarmPool?(key.windowID, profileID)
			notifiedWindows.insert(key.windowID)
			_ = gateway.unregisterWindow(handle)
			windowHandles.removeValue(forKey: key)
			lastSyncedByHandle.removeValue(forKey: handle)
			if activeProfileByWindowID[key.windowID] == profileID {
				activeProfileByWindowID.removeValue(forKey: key.windowID)
			}
		}

		// Also notify any open window whose active profile was tracked even if not registered.
		for (windowID, activeProfile) in activeProfileByWindowID
			where activeProfile == profileID && !notifiedWindows.contains(windowID) {
			onEvictWarmPool?(windowID, profileID)
			activeProfileByWindowID.removeValue(forKey: windowID)
		}
		activeHostByProfileID.removeValue(forKey: profileID)
	}

	/// Unregisters all registered window hosts cleanly on shutdown.
	func unregisterAll() {
		let allEntries = windowHandles.sorted { $0.value < $1.value }
		windowHandles.removeAll()
		activeProfileByWindowID.removeAll()
		lastSyncedByHandle.removeAll()
		activeHostByProfileID.removeAll()
		for (_, handle) in allEntries {
			_ = gateway.unregisterWindow(handle)
		}
	}

	// MARK: - Internal Helpers

	private func unregisterKey(
		_ key: WindowHostKey,
		onEvictWarmPool: ((WindowID, UUID) -> Void)?,
		failoverPlan: FailoverSyncPlan?
	) {
		onEvictWarmPool?(key.windowID, key.profileID)

		if let failoverPlan, failoverPlan.destinationWindowID != key.windowID {
			_ = syncTabs(
				for: failoverPlan.destinationWindowID,
				profileID: key.profileID,
				tabs: failoverPlan.tabs,
				activeTab: failoverPlan.activeTab
			)
		}

		guard let handle = windowHandles.removeValue(forKey: key) else { return }
		lastSyncedByHandle.removeValue(forKey: handle)
		if activeProfileByWindowID[key.windowID] == key.profileID {
			activeProfileByWindowID.removeValue(forKey: key.windowID)
		}
		if activeHostByProfileID[key.profileID] == key.windowID {
			activeHostByProfileID.removeValue(forKey: key.profileID)
		}
		_ = gateway.unregisterWindow(handle)
	}
}
