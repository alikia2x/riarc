import AppKit

/// Per-profile SDK session state owned by `ProfileRuntimeRegistry`.
struct ProfileRuntimeSession {
	let profileID: UUID
	var handle: ri_handle = 0
	var isOpening: Bool = false
	var isReady: Bool = false
	var omnibarHandle: ri_handle? = nil
	var faviconStore: FaviconStore? = nil
	var historyHandle: ri_handle? = nil
	var windowHandle: ri_handle? = nil
	var pendingActivationItemID: UUID? = nil
	var pendingOpenURLs: [String] = []
	var pendingSiteDataReloadsByOriginAndScope: [PendingSiteClearKey: UUID] = [:]
	var pendingSiteDataOrigins: Set<String> = []
	var pendingHistoryClear: Bool = false
}

struct PendingSiteClearKey: Hashable {
	let origin: String
	let scope: Int32
}

/// Single authoritative registry for per-profile SDK handles, readiness,
/// omnibar/favicon/history sessions, headless window hosts, and pending queues.
final class ProfileRuntimeRegistry {
	private var sessionsByProfileID: [UUID: ProfileRuntimeSession] = [:]
	private var profileIDsByHandle: [ri_handle: UUID] = [:]

	var allSessions: Dictionary<UUID, ProfileRuntimeSession>.Values {
		sessionsByProfileID.values
	}

	func session(forProfileID profileID: UUID) -> ProfileRuntimeSession? {
		sessionsByProfileID[profileID]
	}

	func profileID(forHandle handle: ri_handle) -> UUID? {
		profileIDsByHandle[handle]
	}

	func handle(forProfileID profileID: UUID) -> ri_handle? {
		guard let h = sessionsByProfileID[profileID]?.handle, h != 0 else { return nil }
		return h
	}

	func isOpening(_ profileID: UUID) -> Bool {
		sessionsByProfileID[profileID]?.isOpening ?? false
	}

	func isReady(_ profileID: UUID) -> Bool {
		sessionsByProfileID[profileID]?.isReady ?? false
	}

	func omnibarHandle(forProfileID profileID: UUID) -> ri_handle? {
		sessionsByProfileID[profileID]?.omnibarHandle
	}

	func faviconStore(forProfileID profileID: UUID) -> FaviconStore? {
		sessionsByProfileID[profileID]?.faviconStore
	}

	func historyHandle(forProfileID profileID: UUID) -> ri_handle? {
		sessionsByProfileID[profileID]?.historyHandle
	}

	func windowHandle(forProfileID profileID: UUID) -> ri_handle? {
		sessionsByProfileID[profileID]?.windowHandle
	}

	func registerOpening(profileID: UUID, handle: ri_handle) {
		var session = sessionsByProfileID[profileID] ?? ProfileRuntimeSession(profileID: profileID)
		if session.handle != 0 && session.handle != handle {
			profileIDsByHandle.removeValue(forKey: session.handle)
		}
		session.handle = handle
		session.isOpening = true
		session.isReady = false
		sessionsByProfileID[profileID] = session
		profileIDsByHandle[handle] = profileID
	}

	func markReady(profileID: UUID) {
		mutateSession(profileID) {
			$0.isOpening = false
			$0.isReady = true
		}
	}

	func markOpenFailed(profileID: UUID, handle: ri_handle) {
		profileIDsByHandle.removeValue(forKey: handle)
		if var session = sessionsByProfileID[profileID] {
			session.handle = 0
			session.isOpening = false
			session.isReady = false
			session.pendingActivationItemID = nil
			session.pendingOpenURLs.removeAll()
			sessionsByProfileID[profileID] = session
		}
	}

	func mutateSession(_ profileID: UUID, _ mutate: (inout ProfileRuntimeSession) -> Void) {
		var session = sessionsByProfileID[profileID] ?? ProfileRuntimeSession(profileID: profileID)
		mutate(&session)
		sessionsByProfileID[profileID] = session
	}

	func clearPendingActivationItem(_ itemID: UUID) {
		for profileID in Array(sessionsByProfileID.keys) {
			if sessionsByProfileID[profileID]?.pendingActivationItemID == itemID {
				sessionsByProfileID[profileID]?.pendingActivationItemID = nil
			}
		}
	}

	@discardableResult
	func removeProfile(_ profileID: UUID) -> ProfileRuntimeSession? {
		guard let removed = sessionsByProfileID.removeValue(forKey: profileID) else {
			return nil
		}
		if removed.handle != 0 {
			profileIDsByHandle.removeValue(forKey: removed.handle)
		}
		return removed
	}

	@discardableResult
	func removeAll() -> [ProfileRuntimeSession] {
		let sessions = Array(sessionsByProfileID.values)
		sessionsByProfileID.removeAll()
		profileIDsByHandle.removeAll()
		return sessions
	}
}
