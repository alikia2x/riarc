import AppKit

/// Bounded FIFO set used to track recently closed tab handles and removed
/// download IDs without unbounded memory growth.
struct BoundedFIFOIdentifierSet<ID: Hashable> {
	let capacity: Int
	private(set) var values: Set<ID> = []
	private var order: [ID] = []
	private var head = 0

	init(capacity: Int = 256) {
		self.capacity = max(1, capacity)
	}

	func contains(_ id: ID) -> Bool {
		values.contains(id)
	}

	mutating func insert(_ id: ID) {
		if values.insert(id).inserted {
			order.append(id)
		}
		pruneIfNeeded()
	}

	@discardableResult
	mutating func remove(_ id: ID) -> Bool {
		values.remove(id) != nil
	}

	mutating func removeAll() {
		values.removeAll()
		order.removeAll()
		head = 0
	}

	private mutating func pruneIfNeeded() {
		while values.count > capacity, head < order.count {
			let oldest = order[head]
			head += 1
			values.remove(oldest)
		}
		let remainingCount = order.count - head
		if head >= capacity || remainingCount > capacity * 2 {
			order = order[head...].filter { values.contains($0) }
			head = 0
		}
	}
}

/// Cohesive per-live-tab runtime record owned by `TabRuntimeRegistry`.
struct LiveTabRuntimeState {
	let itemID: UUID
	let profileID: UUID
	let handle: ri_handle

	// Navigation & lifecycle
	var canGoBack = false
	var canGoForward = false
	var isLoading = false
	var loadProgress: Double = 0.0
	var documentEpoch: UInt64 = 0
	var navigationGeneration: UInt64 = 0
	var hasObservedExplicitNavigationLifecycle = false
	var provisionalURL: String? = nil
	var committedURL: String? = nil
	var observedPageTitle: ObservedPageTitle? = nil

	// Media, zoom, find, permissions, prompts
	var isAudible: Bool = false
	var isMuted: Bool = false
	var isPictureInPicture: Bool = false
	var zoomFactor: Double = 1.0
	var findState: TabFindState = TabFindState()
	var pendingPermissions: [PendingPermissionPrompt] = []
	var pendingCredentialPrompts: [StageCredentialPrompt] = []

	// Visual / favicon / theme
	var faviconRevision: UInt64 = 0
	var liveFavicon: NSImage? = nil
	var pageThemeColor: NSColor? = nil

	// Stage attachment
	var attachedHostViewID: ObjectIdentifier? = nil

	// Security & DevTools
	var securityInfo: SDKSecurityInfo? = nil
	var devToolsState: SDKDevToolsState? = nil
	var legacyDevToolsOpen: Bool? = nil
	var activeDevToolsPanel: DeveloperModeDevToolsPanel? = nil
	var attachedDockedDevToolsHostID: ObjectIdentifier? = nil
	var pendingInspectDevTools: Bool = false

	// Per-tab capture gating
	var backgroundThumbnailCaptureRequestID: UInt64? = nil

	var isAttached: Bool { attachedHostViewID != nil }

	func observedTitle(matching url: String) -> String? {
		guard let observedPageTitle, observedPageTitle.url == url, !observedPageTitle.title.isEmpty else {
			return nil
		}
		return observedPageTitle.title
	}

	var displayProvisionalOrCommittedURL: String? {
		if let provisionalURL, !provisionalURL.isEmpty {
			return provisionalURL
		}
		if let committedURL, !committedURL.isEmpty {
			return committedURL
		}
		return nil
	}
}

/// Single authoritative registry for all per-tab runtime state, Peek runtime
/// state, DevTools hosting state, exemptions, scroll restores, and warm pool.
final class TabRuntimeRegistry {
	static let defaultWarmWebViewPoolCapacity = 8
	private static let maxTrackedIDs = 256

	private var runtimesByItemID: [UUID: LiveTabRuntimeState] = [:]
	private var itemIDsByHandle: [ri_handle: UUID] = [:]

	// Per-item runtime state that may outlive a single WebContents handle.
	var exemptionsByItemID: [UUID: TabExemptionFlags] = [:]
	var pendingScrollRestoreByItemID: [UUID: SavedScrollPosition] = [:]

	// Stage attachment & warm WebView pool
	var activeAttachedHandle: ri_handle? = nil
	var warmWebViewPoolCapacity: Int = TabRuntimeRegistry.defaultWarmWebViewPoolCapacity
	private(set) var warmPooledHandles: [ri_handle] = []

	// Peek tab & its DevTools/provisional metadata (delegated to SplitAndPeekController when attached)
	weak var splitAndPeekController: SplitAndPeekController?
	private var localActivePeek: PeekTabState?
	private var localPeekProvisionalURL: String?
	private var localPeekDevToolsState: SDKDevToolsState?
	private var localPeekLegacyDevToolsOpen: Bool?
	private var localPeekActiveDevToolsPanel: DeveloperModeDevToolsPanel?
	private var localPeekAttachedDockedDevToolsHostID: ObjectIdentifier?
	private var localPeekPendingInspectDevTools: Bool = false

	var activePeek: PeekTabState? {
		get { splitAndPeekController?.activePeek ?? localActivePeek }
		set {
			if let controller = splitAndPeekController { controller.activePeek = newValue }
			else { localActivePeek = newValue }
		}
	}
	var peekProvisionalURL: String? {
		get { splitAndPeekController?.peekProvisionalURL ?? localPeekProvisionalURL }
		set {
			if let controller = splitAndPeekController { controller.peekProvisionalURL = newValue }
			else { localPeekProvisionalURL = newValue }
		}
	}
	var peekDevToolsState: SDKDevToolsState? {
		get { splitAndPeekController?.peekDevToolsState ?? localPeekDevToolsState }
		set {
			if let controller = splitAndPeekController { controller.peekDevToolsState = newValue }
			else { localPeekDevToolsState = newValue }
		}
	}
	var peekLegacyDevToolsOpen: Bool? {
		get { splitAndPeekController?.peekLegacyDevToolsOpen ?? localPeekLegacyDevToolsOpen }
		set {
			if let controller = splitAndPeekController { controller.peekLegacyDevToolsOpen = newValue }
			else { localPeekLegacyDevToolsOpen = newValue }
		}
	}
	var peekActiveDevToolsPanel: DeveloperModeDevToolsPanel? {
		get { splitAndPeekController?.peekActiveDevToolsPanel ?? localPeekActiveDevToolsPanel }
		set {
			if let controller = splitAndPeekController { controller.peekActiveDevToolsPanel = newValue }
			else { localPeekActiveDevToolsPanel = newValue }
		}
	}
	var peekAttachedDockedDevToolsHostID: ObjectIdentifier? {
		get { splitAndPeekController?.peekAttachedDockedDevToolsHostID ?? localPeekAttachedDockedDevToolsHostID }
		set {
			if let controller = splitAndPeekController { controller.peekAttachedDockedDevToolsHostID = newValue }
			else { localPeekAttachedDockedDevToolsHostID = newValue }
		}
	}
	var peekPendingInspectDevTools: Bool {
		get { splitAndPeekController?.peekPendingInspectDevTools ?? localPeekPendingInspectDevTools }
		set {
			if let controller = splitAndPeekController { controller.peekPendingInspectDevTools = newValue }
			else { localPeekPendingInspectDevTools = newValue }
		}
	}

	// Undocked DevTools windows keyed by tab handle (regular tab or peek)
	var undockedDevToolsWindows: [ri_handle: DevToolsWindowController] = [:]

	// HTML5 fullscreen & native window fullscreen transition state
	var fullscreenTabHandle: ri_handle? = nil
	var savedSidebarPresentationBeforeFullScreen: SidebarPresentation? = nil
	var wasWindowFullScreenBeforeHTML5: Bool = false
	var windowFullScreenTransition: WindowFullScreenTransitionState = .idle
	var pendingExitWindowFullScreenAfterEnter: Bool = false
	var pendingEnterWindowFullScreenAfterExit: Bool = false

	// Intentional close guard (prevents crash recovery overlay on intentional close)
	private var intentionalClosingTracker = BoundedFIFOIdentifierSet<ri_handle>(capacity: maxTrackedIDs)

	// MARK: - Live Tab Registration & Lookup

	var allRuntimes: Dictionary<UUID, LiveTabRuntimeState>.Values {
		runtimesByItemID.values
	}

	var liveItemIDs: Set<UUID> {
		Set(runtimesByItemID.keys)
	}

	var tabHandlesByItemID: [UUID: ri_handle] {
		runtimesByItemID.mapValues(\.handle)
	}

	var activePeekTabHandle: ri_handle? {
		activePeek?.handle
	}

	func handle(forItemID itemID: UUID) -> ri_handle? {
		runtimesByItemID[itemID]?.handle
	}

	func itemID(forHandle handle: ri_handle) -> UUID? {
		itemIDsByHandle[handle]
	}

	func runtime(forItemID itemID: UUID) -> LiveTabRuntimeState? {
		runtimesByItemID[itemID]
	}

	func runtime(forHandle handle: ri_handle) -> LiveTabRuntimeState? {
		guard let itemID = itemIDsByHandle[handle] else { return nil }
		return runtimesByItemID[itemID]
	}

	func hasLiveTab(forItemID itemID: UUID) -> Bool {
		runtimesByItemID[itemID] != nil
	}

	func registerLiveTab(_ runtime: LiveTabRuntimeState) {
		if let existing = runtimesByItemID[runtime.itemID], existing.handle != runtime.handle {
			itemIDsByHandle.removeValue(forKey: existing.handle)
		}
		runtimesByItemID[runtime.itemID] = runtime
		itemIDsByHandle[runtime.handle] = runtime.itemID
	}

	@discardableResult
	func mutateRuntime(forItemID itemID: UUID, _ mutate: (inout LiveTabRuntimeState) -> Void) -> Bool {
		guard var current = runtimesByItemID[itemID] else { return false }
		mutate(&current)
		runtimesByItemID[itemID] = current
		return true
	}

	@discardableResult
	func mutateRuntime(forHandle handle: ri_handle, _ mutate: (inout LiveTabRuntimeState) -> Void) -> Bool {
		guard let itemID = itemIDsByHandle[handle] else { return false }
		return mutateRuntime(forItemID: itemID, mutate)
	}

	// MARK: - Attachment & Warm Pool Queries

	var attachedHandles: Set<ri_handle> {
		var result: Set<ri_handle> = []
		for runtime in runtimesByItemID.values where runtime.attachedHostViewID != nil {
			result.insert(runtime.handle)
		}
		return result
	}

	func isAttached(_ handle: ri_handle) -> Bool {
		if let itemID = itemIDsByHandle[handle] {
			return runtimesByItemID[itemID]?.attachedHostViewID != nil
		}
		return false
	}

	func attachedHostViewID(forHandle handle: ri_handle) -> ObjectIdentifier? {
		guard let itemID = itemIDsByHandle[handle] else { return nil }
		return runtimesByItemID[itemID]?.attachedHostViewID
	}

	func markAttached(_ handle: ri_handle, to hostViewID: ObjectIdentifier) {
		_ = mutateRuntime(forHandle: handle) { $0.attachedHostViewID = hostViewID }
		removeWarmPooledHandle(handle)
	}

	func markDetached(_ handle: ri_handle) {
		_ = mutateRuntime(forHandle: handle) { $0.attachedHostViewID = nil }
		if activeAttachedHandle == handle {
			activeAttachedHandle = nil
		}
	}

	func clearAllAttachments() {
		for itemID in runtimesByItemID.keys {
			runtimesByItemID[itemID]?.attachedHostViewID = nil
		}
		activeAttachedHandle = nil
	}

	func isWarmPooled(_ handle: ri_handle) -> Bool {
		warmPooledHandles.contains(handle)
	}

	func recordWarmPooledHandle(_ handle: ri_handle) {
		guard handle != 0 else { return }
		if warmPooledHandles.first == handle { return }
		warmPooledHandles.removeAll { $0 == handle }
		warmPooledHandles.insert(handle, at: 0)
	}

	@discardableResult
	func removeWarmPooledHandle(_ handle: ri_handle) -> Bool {
		guard let idx = warmPooledHandles.firstIndex(of: handle) else { return false }
		warmPooledHandles.remove(at: idx)
		return true
	}

	func takeOverflowWarmPooledHandles() -> [ri_handle] {
		let limit = max(0, warmWebViewPoolCapacity)
		guard warmPooledHandles.count > limit else { return [] }
		let evicted = Array(warmPooledHandles[limit...])
		warmPooledHandles.removeSubrange(limit...)
		return evicted
	}

	func takeAllWarmPooledHandles() -> [ri_handle] {
		let handles = warmPooledHandles
		warmPooledHandles.removeAll()
		return handles
	}

	func clearWarmPooledHandles() {
		warmPooledHandles.removeAll()
	}

	// MARK: - DevTools Accessors (Unified Across Regular & Peek Tabs)

	func devToolsState(forHandle handle: ri_handle) -> SDKDevToolsState? {
		if handle != 0 && handle == activePeek?.handle {
			return peekDevToolsState
		}
		return runtime(forHandle: handle)?.devToolsState
	}

	func setDevToolsState(_ state: SDKDevToolsState?, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekDevToolsState = state
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.devToolsState = state }
	}

	func legacyDevToolsOpen(forHandle handle: ri_handle) -> Bool? {
		if handle != 0 && handle == activePeek?.handle {
			return peekLegacyDevToolsOpen
		}
		return runtime(forHandle: handle)?.legacyDevToolsOpen
	}

	func setLegacyDevToolsOpen(_ open: Bool?, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekLegacyDevToolsOpen = open
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.legacyDevToolsOpen = open }
	}

	func activeDevToolsPanel(forHandle handle: ri_handle) -> DeveloperModeDevToolsPanel? {
		if handle != 0 && handle == activePeek?.handle {
			return peekActiveDevToolsPanel
		}
		return runtime(forHandle: handle)?.activeDevToolsPanel
	}

	func setActiveDevToolsPanel(_ panel: DeveloperModeDevToolsPanel?, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekActiveDevToolsPanel = panel
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.activeDevToolsPanel = panel }
	}

	func attachedDockedDevToolsHostID(forHandle handle: ri_handle) -> ObjectIdentifier? {
		if handle != 0 && handle == activePeek?.handle {
			return peekAttachedDockedDevToolsHostID
		}
		return runtime(forHandle: handle)?.attachedDockedDevToolsHostID
	}

	func setAttachedDockedDevToolsHostID(_ hostID: ObjectIdentifier?, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekAttachedDockedDevToolsHostID = hostID
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.attachedDockedDevToolsHostID = hostID }
	}

	func isPendingInspectDevTools(forHandle handle: ri_handle) -> Bool {
		if handle != 0 && handle == activePeek?.handle {
			return peekPendingInspectDevTools
		}
		return runtime(forHandle: handle)?.pendingInspectDevTools ?? false
	}

	func setPendingInspectDevTools(_ pending: Bool, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekPendingInspectDevTools = pending
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.pendingInspectDevTools = pending }
	}

	var allAttachedDockedDevToolsEntries: [(handle: ri_handle, hostID: ObjectIdentifier)] {
		var result: [(ri_handle, ObjectIdentifier)] = []
		for runtime in runtimesByItemID.values {
			if let hostID = runtime.attachedDockedDevToolsHostID {
				result.append((runtime.handle, hostID))
			}
		}
		if let peekHandle = activePeek?.handle, let hostID = peekAttachedDockedDevToolsHostID {
			result.append((peekHandle, hostID))
		}
		return result
	}

	var hasAnyDevToolsState: Bool {
		if peekDevToolsState != nil || peekAttachedDockedDevToolsHostID != nil {
			return true
		}
		return runtimesByItemID.values.contains {
			$0.devToolsState != nil || $0.attachedDockedDevToolsHostID != nil
		}
	}

	// MARK: - Provisional URL & Security Info Helpers

	func provisionalURL(forHandle handle: ri_handle) -> String? {
		if handle != 0 && handle == activePeek?.handle {
			return peekProvisionalURL
		}
		return runtime(forHandle: handle)?.provisionalURL
	}

	func setProvisionalURL(_ url: String?, forHandle handle: ri_handle) {
		if handle != 0 && handle == activePeek?.handle {
			peekProvisionalURL = url
			return
		}
		_ = mutateRuntime(forHandle: handle) { $0.provisionalURL = url }
	}

	func cachedSecurityInfo(forHandle handle: ri_handle) -> SDKSecurityInfo? {
		runtime(forHandle: handle)?.securityInfo
	}

	func setCachedSecurityInfo(_ info: SDKSecurityInfo?, forHandle handle: ri_handle) {
		_ = mutateRuntime(forHandle: handle) { $0.securityInfo = info }
	}

	// MARK: - Intentional Close Tracking

	var intentionalClosingHandles: Set<ri_handle> {
		intentionalClosingTracker.values
	}

	func markIntentionalClose(_ handle: ri_handle) {
		intentionalClosingTracker.insert(handle)
	}

	@discardableResult
	func consumeIntentionalClose(_ handle: ri_handle) -> Bool {
		intentionalClosingTracker.remove(handle)
	}

	func clearIntentionalClosingHandles() {
		intentionalClosingTracker.removeAll()
	}

	// MARK: - Single Authoritative Cleanup Path

	struct RemovedLiveTab {
		let runtime: LiveTabRuntimeState
		let undockedDevTools: DevToolsWindowController?
	}

	/// Atomically removes all live-handle runtime state for `itemID` in one
	/// place so no parallel map can drift out of sync.
	@discardableResult
	func removeLiveRuntime(
		forItemID itemID: UUID,
		clearPendingScroll: Bool = true,
		clearAudioExemption: Bool = true,
		clearDevToolsExemption: Bool = true,
		clearPictureInPictureExemption: Bool = true
	) -> RemovedLiveTab? {
		if clearPendingScroll {
			pendingScrollRestoreByItemID.removeValue(forKey: itemID)
		}
		if clearAudioExemption || clearDevToolsExemption || clearPictureInPictureExemption {
			if var flags = exemptionsByItemID[itemID] {
				if clearAudioExemption { flags.isPlayingAudio = false }
				if clearDevToolsExemption { flags.hasOpenDevTools = false }
				if clearPictureInPictureExemption { flags.isPictureInPicture = false }
				if flags == TabExemptionFlags() {
					exemptionsByItemID.removeValue(forKey: itemID)
				} else {
					exemptionsByItemID[itemID] = flags
				}
			}
		}
		guard let removed = runtimesByItemID.removeValue(forKey: itemID) else {
			return nil
		}
		itemIDsByHandle.removeValue(forKey: removed.handle)
		removeWarmPooledHandle(removed.handle)
		if activeAttachedHandle == removed.handle {
			activeAttachedHandle = nil
		}
		let undocked = undockedDevToolsWindows.removeValue(forKey: removed.handle)
		return RemovedLiveTab(runtime: removed, undockedDevTools: undocked)
	}

	/// Promotes the active Peek tab into a regular `LiveTabRuntimeState`,
	/// transferring its live DevTools state seamlessly.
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

		clearActivePeekMetadataOnly()
		registerLiveTab(runtime)
		return runtime
	}

	func clearActivePeekMetadataOnly() {
		activePeek = nil
		peekProvisionalURL = nil
		peekDevToolsState = nil
		peekLegacyDevToolsOpen = nil
		peekActiveDevToolsPanel = nil
		peekAttachedDockedDevToolsHostID = nil
		peekPendingInspectDevTools = false
	}

	func clearAllDevToolsState() {
		for itemID in runtimesByItemID.keys {
			runtimesByItemID[itemID]?.devToolsState = nil
			runtimesByItemID[itemID]?.legacyDevToolsOpen = nil
			runtimesByItemID[itemID]?.activeDevToolsPanel = nil
			runtimesByItemID[itemID]?.attachedDockedDevToolsHostID = nil
			runtimesByItemID[itemID]?.pendingInspectDevTools = false
		}
		peekDevToolsState = nil
		peekLegacyDevToolsOpen = nil
		peekActiveDevToolsPanel = nil
		peekAttachedDockedDevToolsHostID = nil
		peekPendingInspectDevTools = false
	}

	func removeAll() {
		runtimesByItemID.removeAll()
		itemIDsByHandle.removeAll()
		exemptionsByItemID.removeAll()
		pendingScrollRestoreByItemID.removeAll()
		activeAttachedHandle = nil
		warmPooledHandles.removeAll()
		clearActivePeekMetadataOnly()
		undockedDevToolsWindows.removeAll()
		fullscreenTabHandle = nil
		savedSidebarPresentationBeforeFullScreen = nil
		wasWindowFullScreenBeforeHTML5 = false
		windowFullScreenTransition = .idle
		pendingExitWindowFullScreenAfterEnter = false
		pendingEnterWindowFullScreenAfterExit = false
		intentionalClosingTracker.removeAll()
	}
}
