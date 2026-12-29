import AppKit

final class BrowserSessionCoordinator: NSObject, WindowCommandDelegate, SidebarActionDelegate, CommandBarDelegate, NSWindowDelegate, NSMenuItemValidation {
	let appCore: AppCore
	let primaryWindowID = WindowID()
	let api: UnsafePointer<ri_api_v2>
	let sdkBridge: SDKBridge
	let store: WorkspaceStore
	var engineGateway: EngineGateway { appCore.engineGateway }
	var windowTabPartitioner: WindowTabPartitioner { appCore.windowTabPartitioner }
	var omnibarController: OmnibarController { appCore.omnibarController }
	var splitAndPeekController: SplitAndPeekController { appCore.splitAndPeekController }
	var webPlatformModalController: WebPlatformModalController { appCore.webPlatformModalController }
	var extensionService: ExtensionService { appCore.extensionService }
	let state = WorkspaceSessionState()
	let faviconStoreFactory: (UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore
	let hasCustomFaviconStoreFactory: Bool
	let now: () -> Date
	let preferences: BrowserPreferences
	let clipboard: ClipboardClient
	var keyWindowProvider: () -> NSWindow? = { NSApp?.keyWindow }
	var isWindowInNativeFullScreenProvider: (() -> Bool)?
	var onToggleWindowFullScreen: ((NSWindow) -> Void)?
	var onBringMainWindowToFront: (() -> Void)?
	private var preferencesObserver: NSObjectProtocol?
	var appResignActiveObserver: NSObjectProtocol?
	private var modalDismissObserver: NSObjectProtocol?
	var tabSwitcherFlagsMonitor: Any?
	var pendingThumbnailCaptureTimer: Timer?
	var activeUserCaptureRequestIDs: Set<UInt64> = []
	let tabMRUHistory = TabMRUHistory()
	let tabPreviewCache = TabPreviewCache()
	let tabSwitcherController: TabSwitcherController
	var mainMenuController: MainMenuController?
	var dockMenuBuilder: DockMenuBuilder?
	var lastUseBothShortcutPress: (command: BrowserCommand, timestamp: Date)?
	static let useBothShortcutDoublePressWindow: TimeInterval = 0.65
	static let downloadProgressThrottleInterval: TimeInterval = 0.25
	static let defaultActivationPersistenceDebounceInterval: TimeInterval = 0.35

	struct PendingActivationPersistence {
		var activeSpaceID: UUID?
		var activeItemIDBySpaceID: [UUID: UUID?] = [:]
		var lastActiveAtByItemID: [UUID: Date] = [:]

		var isEmpty: Bool {
			activeSpaceID == nil && activeItemIDBySpaceID.isEmpty && lastActiveAtByItemID.isEmpty
		}

		mutating func mergeOlder(_ older: PendingActivationPersistence) {
			if activeSpaceID == nil {
				activeSpaceID = older.activeSpaceID
			}
			for (spaceID, itemID) in older.activeItemIDBySpaceID {
				if activeItemIDBySpaceID.index(forKey: spaceID) == nil {
					activeItemIDBySpaceID[spaceID] = itemID
				}
			}
			for (itemID, date) in older.lastActiveAtByItemID {
				if let existing = lastActiveAtByItemID[itemID] {
					lastActiveAtByItemID[itemID] = max(existing, date)
				} else {
					lastActiveAtByItemID[itemID] = date
				}
			}
		}
	}

	var autoArchiveTimer: Timer?
	var downloadFlushTimer: Timer?
	var activationPersistenceTimer: Timer?
	var activationPersistenceDebounceInterval: TimeInterval = BrowserSessionCoordinator.defaultActivationPersistenceDebounceInterval
	var pendingActivationPersistence = PendingActivationPersistence()
	private var isFlushingActivationPersistence = false
	var historySyncGeneration: UInt64 = 0
	var lastSyncedHistoryProfileID: UUID?
	var lastSyncedHistoryGeneration: UInt64?
	var lastSyncedHistoryLiveSupported: Bool?
	var isRestoringWindowState = false
	var lastUnzoomedWindowFrameDescriptor: String?
	var windowStatePersistenceWorkItem: DispatchWorkItem?
	var lastSyncedSearchEngineByProfileID: [UUID: BrowserPreferences.SearchEngineSyncSpec] = [:]
	var inFlightSearchEngineSyncByProfileID: [UUID: (requestID: UInt64, spec: BrowserPreferences.SearchEngineSyncSpec)] = [:]
	var nextSearchEngineSyncRequestID: UInt64 = UInt64(1) << 63
	var lastSyncedDownloadPrefsByProfileID: [UUID: BrowserPreferences.DownloadPrefsSyncSpec] = [:]
	private(set) var isStopped = false
	let developerModeCaptureController: DeveloperModeAndCaptureController
	let scriptTracker = JavaScriptRequestTracker()
	let tabSleepManager: TabSleepManager
	let recoveryMonitor: TabRecoveryMonitor
	let historyViewModel: SidebarHistoryViewModel
	var historyRequestProfilesByID: [UInt64: UUID] = [:]
	var backgroundImportOpenedProfileIDs: Set<UUID> = []
	var backgroundImportProfileWaiters: [UUID: [(ri_handle?) -> Void]] = [:]
	var activeImportWizardViewModel: ImportWizardViewModel?
	var lastRequestedImportBrowser: ImportBrowserKind?

	// MARK: - Forwarding Properties to Extracted Core Controllers

	typealias ActiveOmnibarSurface = OmnibarSurface
	typealias CommandBarEntry = OmnibarEntry
	typealias RankedSpaceMatch = OmnibarRankedSpaceMatch

	var queryID: UInt64 {
		get { omnibarController.queryID }
		set { omnibarController.queryID = newValue }
	}
	var snapshotGeneration: UInt64 {
		get { omnibarController.snapshotGeneration }
		set { omnibarController.snapshotGeneration = newValue }
	}
	var presentedQueryID: UInt64? {
		get { omnibarController.presentedQueryID }
		set { omnibarController.presentedQueryID = newValue }
	}
	var activeOmnibarSurface: ActiveOmnibarSurface {
		get { omnibarController.activeSurface }
		set { omnibarController.activeSurface = newValue }
	}
	var lastCommandBarQueryText: String {
		get { omnibarController.lastQueryText }
		set { omnibarController.lastQueryText = newValue }
	}
	var commandBarEntries: [CommandBarEntry] {
		get { omnibarController.entries }
		set { omnibarController.entries = newValue }
	}
	var commandBarEntryKeys: [String] {
		get { omnibarController.entryKeys }
		set { omnibarController.entryKeys = newValue }
	}
	var currentArchiveMatches: [ArchiveRecord] {
		get { omnibarController.currentArchiveMatches }
		set { omnibarController.currentArchiveMatches = newValue }
	}
	var pendingSubmit: Bool? {
		get { omnibarController.pendingSubmit }
		set { omnibarController.pendingSubmit = newValue }
	}
	var omnibarResultsDone: Bool {
		get { omnibarController.resultsDone }
		set { omnibarController.resultsDone = newValue }
	}

	var pendingAuthRequests: [UInt64: PendingAuthRequest] {
		get { webPlatformModalController.pendingAuthRequests }
		set { webPlatformModalController.pendingAuthRequests = newValue }
	}
	var pendingJsDialogs: [UInt64: PendingJsDialogRequest] {
		get { webPlatformModalController.pendingJsDialogs }
		set { webPlatformModalController.pendingJsDialogs = newValue }
	}
	var webPlatformModalQueue: [QueuedWebPlatformModal] {
		get { webPlatformModalController.modalQueue }
		set { webPlatformModalController.modalQueue = newValue }
	}
	var activeWebPlatformModal: QueuedWebPlatformModal? {
		get { webPlatformModalController.activeModal }
		set { webPlatformModalController.activeModal = newValue }
	}
	var pendingBeforeUnloadCloseItemIDs: [ri_handle: UUID] {
		get { webPlatformModalController.pendingBeforeUnloadCloseItemIDs }
		set { webPlatformModalController.pendingBeforeUnloadCloseItemIDs = newValue }
	}
	var pendingBeforeUnloadQuitQueue: [ri_handle] {
		get { webPlatformModalController.pendingBeforeUnloadQuitQueue }
		set { webPlatformModalController.pendingBeforeUnloadQuitQueue = newValue }
	}
	var activeBeforeUnloadQuitHandle: ri_handle? {
		get { webPlatformModalController.activeBeforeUnloadQuitHandle }
		set { webPlatformModalController.activeBeforeUnloadQuitHandle = newValue }
	}
	var pendingBeforeUnloadBypassHandles: Set<ri_handle> {
		get { webPlatformModalController.pendingBeforeUnloadBypassHandles }
		set { webPlatformModalController.pendingBeforeUnloadBypassHandles = newValue }
	}
	var pendingQuitAfterBeforeUnload: Bool {
		get { webPlatformModalController.pendingQuitAfterBeforeUnload }
		set { webPlatformModalController.pendingQuitAfterBeforeUnload = newValue }
	}
	var credentialPopoverController: StageCredentialPopoverController {
		webPlatformModalController.credentialPopoverController
	}
	var credentialPopoverModel: StageCredentialPopoverModel {
		webPlatformModalController.credentialPopoverModel
	}
	var savePagePanelProvider: (String, String) -> SavePageDestination? {
		get { webPlatformModalController.savePagePanelProvider }
		set { webPlatformModalController.savePagePanelProvider = newValue }
	}

	var extensionsController: ExtensionsController { extensionService.extensionsController }
	var extensionPopupController: ExtensionPopupPanelController { extensionService.extensionPopupController }
	var standalonePopupWindows: [ri_handle: StandalonePopupWindowController] {
		get { extensionService.standalonePopupWindows }
		set { extensionService.standalonePopupWindows = newValue }
	}
	var extensionAnchorViewsByID: [String: WeakNSViewBox] {
		get { extensionService.anchorViewsByExtensionID }
		set { extensionService.anchorViewsByExtensionID = newValue }
	}
	var activeExtensionPromptDelayGuard: ExtensionPromptDelayGuard? {
		get { extensionService.activePromptDelayGuard }
		set { extensionService.activePromptDelayGuard = newValue }
	}
	var activeExtensionUninstallPromptState: ExtensionUninstallPromptState? {
		get { extensionService.activeUninstallPromptState }
		set { extensionService.activeUninstallPromptState = newValue }
	}
	var extensionPromptAntiClickjackingDelay: TimeInterval {
		get { extensionService.promptAntiClickjackingDelay }
		set { extensionService.promptAntiClickjackingDelay = newValue }
	}

	let window = ArcWindow()
	let layout = ArcLayoutContainerView()
	let showWindow: Bool
	var activeContextMenu: ActiveContextMenu?
	let speechController = ContextSpeechController()
	var lastRequestedImportSource: ImportSource?
	var lastAppliedHasActiveTab: Bool?
	var lastAppliedSpaceTheme: SpaceTheme?
	var lastFullSidebarRefreshStructureGeneration: UInt64 = 0
	var previewingTheme: SpaceTheme?

	struct ActiveSitePermissionsCacheKey: Equatable {
		let profileID: UUID
		let origin: String
	}

	var cachedSitePermissionsKey: ActiveSitePermissionsCacheKey?
	var cachedSitePermissions: [SitePermissionRecord] = []
	let undoStack = WorkspaceUndoStack()

	// Pluggable hooks for Developer Mode / Capture and Site Controls.
	var developerModeStateProvider: (() -> Bool)?
	var onDeveloperModeRefresh: (() -> Void)?
	var onToggleDeveloperMode: (() -> Void)?
	var onStartCapturePortion: (() -> Void)?
	var onCapturePage: ((SDKCaptureMode, CGRect?) -> Void)?
	var onCaptureResult: ((SDKCaptureResult) -> Void)?
	var onShowCertificatePanel: ((SDKSecurityInfo) -> Void)?
	var onEscapeKey: (() -> Bool)?
	var onStopHooks: [() -> Void] = []

	static let zoomSteps: [Double] = [
		0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1.0,
		1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0
	]

	var snapshot: WorkspaceSnapshot { state.snapshot }
	var activeSpace: SpaceRecord? { state.activeSpace }
	var activeProfile: ProfileRecord? { state.activeProfile }
	var activeItem: SidebarItemRecord? { state.activeItem }
	var displayedItems: [SidebarItemRecord] { state.displayedTabItems(for: state.activeSpace) }
	var visibleTabItems: [SidebarItemRecord] {
		state.displayedTabItems(for: state.activeSpace, includeCollapsedFolders: false)
	}
	var sidebarView: SidebarContainerView { layout.sidebar }
	var stageView: ContentStageView { layout.stage }
	var stageRecoveryModel: StageRecoveryOverlayModel { layout.stage.recoveryModel }
	var stagePermissionModel: StagePermissionBannerModel { layout.stage.permissionModel }
	var stageFindModel: StageFindBarModel { layout.stage.findModel }
	var tabExemptions: [UUID: TabExemptionFlags] {
		get { state.tabRuntime.exemptionsByItemID }
		set { state.tabRuntime.exemptionsByItemID = newValue }
	}
	var undockedDevToolsWindows: [ri_handle: DevToolsWindowController] {
		get { state.tabRuntime.undockedDevToolsWindows }
		set { state.tabRuntime.undockedDevToolsWindows = newValue }
	}

	func hasAPIField<T>(_ keyPath: KeyPath<ri_api_v2, T>) -> Bool {
		sdkBridge.hasAPIField(keyPath)
	}

	var hasHangMonitorAPI: Bool {
		hasAPIField(\.tab_wait_for_renderer) && api.pointee.tab_wait_for_renderer != nil
	}

	var hasDevToolsStateAPI: Bool {
		hasAPIField(\.tab_is_devtools_open) && api.pointee.tab_is_devtools_open != nil
	}

	var hasSitePermissionsAPI: Bool {
		hasAPIField(\.profile_set_site_permission)
			&& api.pointee.profile_get_site_permission != nil
			&& api.pointee.profile_set_site_permission != nil
	}

	var hasSiteDataClearingAPI: Bool {
		hasAPIField(\.profile_clear_site_data) && api.pointee.profile_clear_site_data != nil
	}

	var hasHistoryDeleteURLAPI: Bool {
		hasAPIField(\.profile_delete_history_url) && api.pointee.profile_delete_history_url != nil
	}

	var hasHistoryClearAPI: Bool {
		hasAPIField(\.profile_clear_history) && api.pointee.profile_clear_history != nil
	}

	var hasPublicSuffixAPI: Bool {
		hasAPIField(\.url_same_registrable_domain) && api.pointee.url_same_registrable_domain != nil
	}

	var hasGranularSiteClearingAPI: Bool {
		hasAPIField(\.profile_clear_site_cache)
			&& hasAPIField(\.profile_clear_site_cookies)
			&& api.pointee.profile_clear_site_cache != nil
			&& api.pointee.profile_clear_site_cookies != nil
	}

	var hasDevToolsPanelsAPI: Bool { sdkBridge.hasDevToolsPanelsAPI }
	var hasPageCaptureAPI: Bool { sdkBridge.hasPageCaptureAPI }
	var hasSecurityInfoAPI: Bool { sdkBridge.hasSecurityInfoAPI }
	var hasNavigationStackAPI: Bool { sdkBridge.hasNavigationStackAPI }
	var hasGoToNavigationIndexAPI: Bool { sdkBridge.hasGoToNavigationIndexAPI }
	var hasPermissionDismissAPI: Bool { sdkBridge.hasPermissionDismissAPI }
	var hasThemeColorAPI: Bool { sdkBridge.hasThemeColorAPI }
	var hasOmnibarMetadataAPI: Bool { sdkBridge.hasOmnibarMetadataAPI }

	func liveHandle(for itemID: UUID) -> ri_handle? { state.tabRuntime.handle(forItemID: itemID) }
	func runtimeState(for itemID: UUID) -> LiveTabRuntimeState? { state.tabRuntime.runtime(forItemID: itemID) }
	func pageThemeColor(for itemID: UUID) -> NSColor? { state.pageThemeColor(for: itemID) }
	func cachedDevToolsOpen(for handle: ri_handle) -> Bool {
		if let cached = state.tabRuntime.devToolsState(forHandle: handle) {
			return cached.isOpen
		}
		if let legacyCached = state.tabRuntime.legacyDevToolsOpen(forHandle: handle) {
			return legacyCached
		}
		return false
	}
	func isDevToolsOpen(for handle: ri_handle) -> Bool {
		if let cached = state.tabRuntime.devToolsState(forHandle: handle) {
			return cached.isOpen
		}
		if sdkBridge.hasDevToolsHostingAPI {
			return false
		}
		guard hasDevToolsStateAPI, let query = api.pointee.tab_is_devtools_open else {
			return state.tabRuntime.legacyDevToolsOpen(forHandle: handle) ?? false
		}
		var open: Int32 = 0
		let isOpen = query(handle, &open) == RI_OK && open != 0
		state.tabRuntime.setLegacyDevToolsOpen(isOpen, forHandle: handle)
		return isOpen
	}
	var isActiveTabDevToolsOpen: Bool {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) else {
			return false
		}
		return isDevToolsOpen(for: handle)
	}
	var isCachedActiveTabDevToolsOpen: Bool {
		guard let handle = state.activeAttachedHandle ?? state.activeItem.flatMap({ state.tabRuntime.handle(forItemID: $0.id) }) else {
			return false
		}
		return cachedDevToolsOpen(for: handle)
	}
	func recoveryState(for itemID: UUID) -> TabRecoveryState { recoveryMonitor.state(for: itemID) }
	func profileHandle(for profileID: UUID) -> ri_handle? { state.profileRuntime.handle(forProfileID: profileID) }
	func omnibarHandle(for profileID: UUID) -> ri_handle? { state.profileRuntime.omnibarHandle(forProfileID: profileID) }
	func historyHandle(for profileID: UUID) -> ri_handle? { state.profileRuntime.historyHandle(forProfileID: profileID) }
	func windowHostHandle(for profileID: UUID) -> ri_handle? {
		appCore.windowTabPartitioner.windowHandle(for: primaryWindowID, profileID: profileID)
	}
	func faviconStore(for profileID: UUID) -> FaviconStore? { state.profileRuntime.faviconStore(forProfileID: profileID) }
	func faviconImage(for itemID: UUID) -> NSImage? {
		guard let item = state.item(for: itemID) else { return nil }
		return state.resolvedFavicon(for: item)
	}
	func isProfileReady(_ profileID: UUID) -> Bool { state.isProfileReady(profileID) }
	func associatedTabItemID(forDownloadRecordID id: UUID) -> UUID? { state.streams.downloadTabItemIDsByRecordID[id] }

	convenience init(api: UnsafePointer<ri_api_v2>, showWindow: Bool = true) {
		do {
			let memoryStore = try WorkspaceStore.inMemory()
			try memoryStore.bootstrapIfNeeded()
			self.init(api: api, store: memoryStore, showWindow: showWindow)
		} catch {
			fatalError("Failed to create in-memory WorkspaceStore: \(error)")
		}
	}

	init(
		api: UnsafePointer<ri_api_v2>,
		store: WorkspaceStore,
		showWindow: Bool = true,
		preferences: BrowserPreferences = .shared,
		faviconStoreFactory: ((UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore)? = nil,
		now: @escaping () -> Date = Date.init,
		tabSwitcherRevealDelay: TimeInterval = TabSwitcherController.defaultRevealDelay,
		tabSwitcherTimerScheduler: @escaping TabSwitcherTimerScheduler = { delay, handler in
			MainRunLoopTabSwitcherTimer(delay: delay, handler: handler)
		},
		tabSwitcherControlKeyPressed: @escaping () -> Bool = {
			NSEvent.modifierFlags.contains(.control)
		},
		clipboard: ClipboardClient = DefaultClipboard.make()
	) {
		let core = AppCore(
			api: api,
			store: store,
			preferences: preferences,
			showWindow: showWindow,
			now: now
		)
		self.appCore = core
		self.api = core.api
		let bridge = core.sdkBridge
		self.sdkBridge = bridge
		self.store = store
		self.showWindow = showWindow
		self.preferences = preferences
		self.hasCustomFaviconStoreFactory = (faviconStoreFactory != nil)
		self.faviconStoreFactory = faviconStoreFactory ?? { FaviconStore(api: $0, profile: $1) }
		self.now = now
		self.tabSwitcherController = TabSwitcherController(
			revealDelay: tabSwitcherRevealDelay,
			scheduleTimer: tabSwitcherTimerScheduler,
			isControlKeyPressed: tabSwitcherControlKeyPressed
		)
		self.clipboard = clipboard
		self.developerModeCaptureController = DeveloperModeAndCaptureController(clipboard: clipboard)
		self.tabSleepManager = TabSleepManager(now: now)
		self.recoveryMonitor = TabRecoveryMonitor()
		self.historyViewModel = SidebarHistoryViewModel(now: now)
		super.init()

		state.tabRuntime.splitAndPeekController = core.splitAndPeekController
		core.extensionService.extensionsController.defaultWindowID = primaryWindowID
		core.webPlatformModalController.isStoppedProvider = { [weak self] in self?.isStopped ?? true }
		core.webPlatformModalController.onPrepareForOverlayFocus = { [weak self] in self?.prepareForOverlayFocus() }

		tabSleepManager.delegate = self
		recoveryMonitor.delegate = self
		historyViewModel.dataSource = self
		historyViewModel.onVisibilityChanged = { [weak self] visible in
			guard let self, visible else { return }
			self.syncHistorySessionsAndViewModel(force: true)
		}
		store.onBeforeTransaction = { [weak self] in
			try self?.flushPendingActivationPersistenceThrowing()
		}
		layout.sidebar.model.configurePreferences(preferences)
		wireExtensionsRuntime()

		wireStageCallbacks()

		window.contentView = layout
		window.preferences = preferences
		restoreWindowState()
		var initialPresentation = layout.presentation
		initialPresentation.resize(to: preferences.sidebarWidth)
		initialPresentation.pinned = preferences.sidebarPinned
		layout.apply(initialPresentation, animated: false)
		layout.onSidebarWidthCommitted = { [weak self] width in
			self?.preferences.setSidebarWidth(width)
		}
		layout.layoutSubtreeIfNeeded()
		window.placeTrafficLights(in: layout.sidebar)
		window.commandDelegate = self
		window.delegate = self
		layout.sidebar.actionDelegate = self
		layout.commandBar.delegate = self
		layout.inlineURLBar.delegate = self

		if !sdkBridge.hasCapability(UInt32(RI_CAP_FAVICON)) {
			NSLog("RiArc: host SDK lacks RI_CAP_FAVICON; favicon events are unavailable. The host must be built with the current SDK overlay.")
		}

		_ = appCore.installEventHandler { [weak self] event in
			self?.receive(event)
		}
		installDockMenuProvider()

		do {
			_ = try? store.markInProgressDownloadsFailed(at: now())
			state.snapshot = try store.loadSnapshot()
			if state.snapshot.profiles.isEmpty {
				try store.bootstrapIfNeeded()
				state.snapshot = try store.loadSnapshot()
			}
			let profileIDs = state.snapshot.profiles.map(\.id)
			state.streams.archives = try store.loadArchivesSnapshot(profileIDs: profileIDs)
			state.streams.downloads = try store.loadDownloadsSnapshot(profileIDs: profileIDs)
			if let activeSpace = state.activeSpace, state.snapshot.activeSpaceID != activeSpace.id {
				try store.setActiveSpace(id: activeSpace.id)
				state.snapshot.activeSpaceID = activeSpace.id
			}
		} catch {
			reportStoreError(error, operation: "load workspace snapshot")
		}

		installDeveloperModeAndCaptureHooks()
		wireTabSwitcher()
		if let initialSpaceID = state.activeSpace?.id, let initialActiveID = state.activeItem?.id {
			tabMRUHistory.recordActivation(initialActiveID, in: initialSpaceID)
		}
		preloadStartupFaviconsFromDisk(for: state.snapshot.profiles.map(\.id))
		refresh()

		if let activeSpace = state.activeSpace {
			openProfileIfNeeded(activeSpace.profileID)
		}

		isRestoringWindowState = true
		if showWindow {
			window.makeKeyAndOrderFront(nil)
			if NSApp.activationPolicy() != .prohibited {
				NSApp.activate(ignoringOtherApps: true)
			}
		}
		isRestoringWindowState = false
		mainMenuController = MainMenuController.install(with: self, preferences: preferences)
		preferencesObserver = NotificationCenter.default.addObserver(
			forName: BrowserPreferences.didChangeNotification,
			object: preferences,
			queue: .main
		) { [weak self] _ in
			self?.syncSearchEngineToAllLoadedProfiles()
			self?.syncDownloadPrefsToAllLoadedProfiles()
			self?.refresh()
		}
		appResignActiveObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.cancelTabSwitcher()
		}
		modalDismissObserver = NotificationCenter.default.addObserver(
			forName: ArcModalPresenter.didDismissNotification,
			object: window,
			queue: nil
		) { [weak self] _ in
			guard let self, !self.isStopped else { return }
			self.presentNextWebPlatformModalIfNeeded()
			self.extensionsController.presentNextQueuedPromptIfNeeded()
		}
		start()
	}

	private func wireStageCallbacks() {
		layout.stage.recoveryModel.onReload = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.reloadItem(activeID, ignoreCache: false)
		}
		layout.stage.recoveryModel.onClose = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.closeItem(activeID)
		}
		layout.stage.recoveryModel.onWait = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.recoveryMonitor.waitForUnresponsiveTab(itemID: activeID)
		}
		layout.stage.permissionModel.onRespond = { [weak self] requestID, decision in
			self?.respondToPermission(requestID: requestID, decision: decision)
		}
		credentialPopoverModel.onRespondPassword = { [weak self] requestID, decision, editedUsername in
			_ = self?.respondToPasswordPrompt(
				requestID: requestID,
				decision: decision,
				editedUsername: editedUsername
			)
		}
		credentialPopoverModel.onRespondAutofill = { [weak self] requestID, decision in
			_ = self?.respondToAutofillPrompt(
				requestID: requestID,
				decision: decision
			)
		}
		layout.stage.findModel.onQueryChanged = { [weak self] query, matchCase in
			self?.findInActiveTab(query: query, forward: true, matchCase: matchCase, findNext: false)
		}
		layout.stage.findModel.onFindNext = { [weak self] forward in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			let findState = self.state.tabRuntime.runtime(forItemID: activeID)?.findState ?? TabFindState()
			guard !findState.query.isEmpty else { return }
			self.findInActiveTab(query: findState.query, forward: forward, matchCase: findState.matchCase, findNext: true)
		}
		layout.stage.findModel.onToggleMatchCase = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			var findState = self.state.tabRuntime.runtime(forItemID: activeID)?.findState ?? TabFindState()
			findState.matchCase.toggle()
			self.state.tabRuntime.mutateRuntime(forItemID: activeID) { $0.findState = findState }
			if !findState.query.isEmpty {
				self.findInActiveTab(query: findState.query, forward: true, matchCase: findState.matchCase, findNext: false)
			} else {
				self.syncStageOverlays()
			}
		}
		layout.stage.findModel.onDismiss = { [weak self] in
			self?.dismissFindBar()
		}
		layout.stage.onFocusPane = { [weak self] itemID in
			self?.activateItem(itemID)
		}
		layout.stage.onClosePane = { [weak self] itemID in
			self?.closePaneFromStage(itemID)
		}
		layout.stage.onReloadPaneRecovery = { [weak self] itemID in
			self?.reloadItem(itemID, ignoreCache: false)
		}
		layout.stage.onClosePaneRecovery = { [weak self] itemID in
			self?.closePaneFromStage(itemID)
		}
		layout.stage.onWaitPaneRecovery = { [weak self] itemID in
			self?.recoveryMonitor.waitForUnresponsiveTab(itemID: itemID)
		}
		layout.stage.onCommitSplitRatios = { [weak self] ratios in
			guard let self, let groupID = self.state.activeSplitGroup?.id else { return }
			self.updateSplitRatios(groupID: groupID, ratios: ratios)
		}
		layout.stageSplitDropContextProvider = { [weak self] draggedItemID, dragToken in
			self?.stageSplitDropContext(for: draggedItemID, dragToken: dragToken)
		}
		layout.stageSplitDropOverlay.onCommitDrop = { [weak self] draggedItemID, target in
			guard let self else { return false }
			let fallbackRect = self.layout.stageSplitDropOverlay.currentHighlightScreenRect
			self.layout.sidebar.prepareForCommittedDrop(itemID: draggedItemID)
			let committed = self.commitStageSplitDrop(draggedItemID: draggedItemID, target: target)
			if committed {
				self.layout.sidebar.model.markDragCommittedInCurrentSession(
					itemID: draggedItemID,
					stageFallbackScreenRect: fallbackRect
				)
			} else {
				self.layout.sidebar.model.setLandingHiddenItemID(nil)
			}
			return committed
		}
		layout.stage.peekModel.onBack = { [weak self] in
			self?.navigatePeekBack()
		}
		layout.stage.peekModel.onForward = { [weak self] in
			self?.navigatePeekForward()
		}
		layout.stage.peekModel.onReload = { [weak self] in
			self?.reloadPeek()
		}
		layout.stage.peekModel.onWait = { [weak self] in
			guard let self, let peekHandle = self.state.activePeek?.handle else { return }
			guard self.hasHangMonitorAPI else { return }
			let status = self.api.pointee.tab_wait_for_renderer?(peekHandle) ?? RI_UNSUPPORTED
			if status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
				self.report(status, operation: "wait for unresponsive peek renderer")
			}
		}
		layout.stage.peekModel.onExpandToTab = { [weak self] in
			_ = self?.promotePeekToTodayTab()
		}
		layout.stage.peekModel.onOpenInSplit = { [weak self] in
			_ = self?.promotePeekToSplit()
		}
		layout.stage.peekModel.onCopyURL = { [weak self] in
			self?.copyPeekURL()
		}
		layout.stage.peekModel.onDismiss = { [weak self] in
			self?.dismissPeek(restoreFocus: true)
		}
	}

	deinit {
		if !isStopped {
			teardown(isDeinit: true)
		}
	}

	func start() {
		autoArchiveTimer?.invalidate()
		let timer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
			_ = self?.runAutoArchiveSweep()
		}
		timer.tolerance = 10.0
		autoArchiveTimer = timer
		tabSleepManager.start()
	}

	func stop() {
		teardown(isDeinit: false)
	}

	private func teardown(isDeinit: Bool) {
		guard !isStopped else { return }
		if !isDeinit {
			persistCurrentWindowState()
		} else {
			windowStatePersistenceWorkItem?.cancel()
			windowStatePersistenceWorkItem = nil
		}
		isStopped = true

		appCore.stopEventDeliveryAndCleanupQueue()
		for (_, waiters) in backgroundImportProfileWaiters {
			for waiter in waiters {
				waiter(nil)
			}
		}
		backgroundImportProfileWaiters.removeAll()
		backgroundImportOpenedProfileIDs.removeAll()
		activeImportWizardViewModel?.cancelAndCleanup()
		activeImportWizardViewModel = nil
		cancelAllWebPlatformState()
		uninstallDockMenuProvider()
		sdkBridge.invalidate()

		if let preferencesObserver {
			NotificationCenter.default.removeObserver(preferencesObserver)
			self.preferencesObserver = nil
		}
		if let appResignActiveObserver {
			NotificationCenter.default.removeObserver(appResignActiveObserver)
			self.appResignActiveObserver = nil
		}
		if let modalDismissObserver {
			NotificationCenter.default.removeObserver(modalDismissObserver)
			self.modalDismissObserver = nil
		}
		removeTabSwitcherFlagsMonitor()
		pendingThumbnailCaptureTimer?.invalidate()
		pendingThumbnailCaptureTimer = nil
		tabSwitcherController.onStateChanged = nil
		tabSwitcherController.onHUDRevealed = nil
		tabSwitcherController.onKeyboardSelectionChanged = nil
		tabSwitcherController.onCommit = nil
		tabSwitcherController.onCancel = nil
		tabSwitcherController.cancel()
		layout.tabSwitcherHUD.onHoverTile = nil
		layout.tabSwitcherHUD.onSelectTile = nil
		layout.tabSwitcherHUD.onOutsideClick = nil
		layout.tabSwitcherHUD.update(items: [], selectedIndex: 0, theme: .default, visible: false)
		tabMRUHistory.removeAll()
		tabPreviewCache.removeAll()
		activeUserCaptureRequestIDs.removeAll()
		autoArchiveTimer?.invalidate()
		autoArchiveTimer = nil
		downloadFlushTimer?.invalidate()
		downloadFlushTimer = nil
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		tabSleepManager.stop()
		recoveryMonitor.stop()
		scriptTracker.cancelAll()
		speechController.stop()

		let stopHooks = onStopHooks
		onStopHooks.removeAll()
		if !isDeinit {
			for hook in stopHooks {
				hook()
			}
		}
		developerModeStateProvider = nil
		onDeveloperModeRefresh = nil
		onToggleDeveloperMode = nil
		onStartCapturePortion = nil
		onCapturePage = nil
		onCaptureResult = nil
		onShowCertificatePanel = nil
		onEscapeKey = nil

		if !state.streams.pendingThrottledDownloads.isEmpty {
			flushPendingDownloadUpdates(performRefresh: false)
		}
		flushPendingActivationPersistence()
		store.onBeforeTransaction = nil

		developerModeCaptureController.cleanupStagedCaptures()
		developerModeCaptureController.reset()

		undoStack.clear()
		SettingsWindowController.shared.detachAndClose()
		mainMenuController = nil
		window.commandDelegate = nil
		window.delegate = nil
		layout.sidebar.actionDelegate = nil
		layout.commandBar.delegate = nil
		layout.inlineURLBar.delegate = nil
		tabSleepManager.delegate = nil
		recoveryMonitor.delegate = nil
		historyViewModel.onVisibilityChanged = nil
		historyViewModel.dataSource = nil
		ArcModalPresenter.dismiss(in: window, notify: false)
		extensionService.shutdown(
			markIntentionalClose: { state.tabRuntime.markIntentionalClose($0) },
			report: { report($0, operation: $1) }
		)
		cancelContextMenu()
		if !isDeinit && isAnyOmnibarOpen {
			commandBarDismiss()
		} else {
			clearCommandBarState()
		}

		if state.tabRuntime.fullscreenTabHandle != nil {
			layout.setHTML5FullScreen(false, targetItemID: nil)
		}
		closeAllUndockedDevToolsWindows()

		if let peek = state.tabRuntime.activePeek {
			state.tabRuntime.markIntentionalClose(peek.handle)
			_ = api.pointee.tab_set_visible?(peek.handle, 0)
			_ = api.pointee.tab_detach?(peek.handle)
			_ = api.pointee.tab_close?(peek.handle)
		}

		for runtime in state.tabRuntime.allRuntimes {
			state.tabRuntime.markIntentionalClose(runtime.handle)
			_ = api.pointee.tab_close?(runtime.handle)
		}
		state.tabRuntime.removeAll()
		state.streams.removeAll()

		lastAppliedHasActiveTab = nil
		lastAppliedSpaceTheme = nil
		invalidateActiveSitePermissionsCache()
		layout.stage.setCaptureOverlayActive(false)
		layout.stage.setDeveloperModeBar(visible: false, animated: false)
		layout.stage.setHasAttachedWebView(false)
		layout.stage.applyTheme(.default)
		layout.stage.setSplitPanes([], ratios: [], theme: .default)
		layout.stage.setPeekPresented(false)
		layout.stage.setRecoveryState(.healthy)
		layout.stage.setPermissionPrompt(nil, requestingItemID: nil)
		layout.permissionPopoverController.dismiss()
		layout.stage.setFindState(TabFindState())
		layout.sidebar.model.invalidateAllAsyncFavicons()

		historyViewModel.resetForShutdown()
		historyRequestProfilesByID.removeAll()
		state.isActiveTabDevToolsOpen = false
		state.isDeveloperModeEnabled = false
		state.isCapturingPage = false
		state.activeSecurityInfo = nil

		appCore.windowTabPartitioner.unregisterAll()
		for session in state.profileRuntime.removeAll() {
			lastSyncedSearchEngineByProfileID.removeValue(forKey: session.profileID)
			inFlightSearchEngineSyncByProfileID.removeValue(forKey: session.profileID)
			session.faviconStore?.close()
			if let historySession = session.historyHandle, hasAPIField(\.history_close) {
				_ = api.pointee.history_close?(historySession)
			}
			if let omnibar = session.omnibarHandle {
				_ = api.pointee.omnibar_close?(omnibar)
			}
			if session.handle != 0 {
				_ = api.pointee.profile_close?(session.handle)
			}
		}
		appCore.shutdown()

		store.close()
		window.orderOut(nil)
	}

	// MARK: - Window State & Search Engine Sync

	func restoreWindowState() {
		let wasRestoring = isRestoringWindowState
		isRestoringWindowState = true
		defer { isRestoringWindowState = wasRestoring }
		window.level = preferences.windowStayOnTop ? .floating : .normal
		let savedDescriptor = preferences.windowFrameDescriptor
		lastUnzoomedWindowFrameDescriptor = savedDescriptor
		let screens = NSScreen.screens.map(\.visibleFrame)
		let resolvedUnzoomed = savedDescriptor.flatMap {
			WindowFramePersistence.resolvedFrame(
				from: $0,
				minSize: window.minSize,
				screens: screens
			)
		}
		if preferences.windowZoomed {
			let targetVisibleFrame = resolvedUnzoomed.flatMap {
				WindowFramePersistence.targetScreenFrame(for: $0, screens: screens)
			} ?? (window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
			if let targetVisibleFrame {
				window.pendingUnzoomedRestoreFrame = resolvedUnzoomed ?? window.frame
				window.setFrame(targetVisibleFrame, display: false)
				return
			}
		}
		window.pendingUnzoomedRestoreFrame = nil
		if let resolvedUnzoomed {
			window.setFrame(resolvedUnzoomed, display: false)
		}
	}

	func scheduleWindowStatePersistence() {
		guard !isRestoringWindowState, !isStopped else { return }
		windowStatePersistenceWorkItem?.cancel()
		let workItem = DispatchWorkItem { [weak self] in
			guard let self else { return }
			self.windowStatePersistenceWorkItem = nil
			self.persistCurrentWindowState()
		}
		windowStatePersistenceWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: workItem)
	}

	func persistCurrentWindowState() {
		windowStatePersistenceWorkItem?.cancel()
		windowStatePersistenceWorkItem = nil
		guard !isRestoringWindowState, !isStopped else { return }
		guard !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
		let zoomed = window.isZoomed
		preferences.setWindowZoomed(zoomed)
		if !zoomed {
			let descriptor = window.frameDescriptor
			lastUnzoomedWindowFrameDescriptor = descriptor
			preferences.setWindowFrameDescriptor(descriptor)
		} else if let unzoomed = lastUnzoomedWindowFrameDescriptor {
			preferences.setWindowFrameDescriptor(unzoomed)
		}
	}

	func setWindowStayOnTop(_ stayOnTop: Bool) {
		window.level = stayOnTop ? .floating : .normal
		preferences.setWindowStayOnTop(stayOnTop)
	}

	func syncSearchEngineToProfile(profileID: UUID, profileHandle: ri_handle) {
		guard !isStopped, profileHandle != 0 else { return }
		let spec = preferences.searchEngineSyncSpec
		if let inFlight = inFlightSearchEngineSyncByProfileID[profileID] {
			if inFlight.spec == spec {
				return
			}
		} else if lastSyncedSearchEngineByProfileID[profileID] == spec {
			return
		}
		let requestID = nextSearchEngineSyncRequestID
		nextSearchEngineSyncRequestID &+= 1
		if nextSearchEngineSyncRequestID < (UInt64(1) << 63) {
			nextSearchEngineSyncRequestID = UInt64(1) << 63
		}
		let entry = ImportedSearchEngineEntry(
			shortName: spec.name,
			keyword: spec.keyword,
			searchURL: spec.searchURL,
			suggestURL: nil,
			faviconURL: nil,
			setAsDefault: true
		)
		inFlightSearchEngineSyncByProfileID[profileID] = (requestID: requestID, spec: spec)
		let status = sdkBridge.importSearchEngines(
			profile: profileHandle,
			requestID: requestID,
			entries: [entry],
			kind: .searchEngineSync
		) { [weak self] result in
			guard let self, !self.isStopped else { return }
			guard self.state.profileRuntime.handle(forProfileID: profileID) == profileHandle else { return }
			guard self.inFlightSearchEngineSyncByProfileID[profileID]?.requestID == requestID else { return }
			self.inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)
			if result.status == RI_OK {
				self.lastSyncedSearchEngineByProfileID[profileID] = spec
			} else if result.status != RI_UNSUPPORTED && result.status != RI_CANCELLED {
				self.report(result.status, operation: "sync default search engine")
			}
		}
		if status != RI_OK {
			if inFlightSearchEngineSyncByProfileID[profileID]?.requestID == requestID {
				inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)
			}
			if status != RI_UNSUPPORTED {
				report(status, operation: "sync default search engine")
			}
		}
	}

	func syncSearchEngineToAllLoadedProfiles() {
		guard !isStopped else { return }
		for profile in state.snapshot.profiles {
			guard state.isProfileReady(profile.id),
			      let handle = state.profileRuntime.handle(forProfileID: profile.id) else {
				continue
			}
			syncSearchEngineToProfile(profileID: profile.id, profileHandle: handle)
		}
	}

	// MARK: - Internal Lifecycle Helpers

	func report(_ status: ri_status, operation: String) {
		if status != RI_OK { NSLog("RiArc: %@ failed (%d)", operation, status.rawValue) }
	}

	func reportStoreError(_ error: Error, operation: String) {
		NSLog("RiArc: %@ failed (%@)", operation, String(describing: error))
	}

	func scheduleActivationPersistence(
		activeSpaceID: UUID? = nil,
		activeItemSpaceID: UUID? = nil,
		activeItemID: UUID? = nil,
		lastActiveItemIDs: [UUID] = [],
		at timestamp: Date? = nil
	) {
		if let activeSpaceID {
			pendingActivationPersistence.activeSpaceID = activeSpaceID
		}
		if let activeItemSpaceID {
			pendingActivationPersistence.activeItemIDBySpaceID[activeItemSpaceID] = activeItemID
		}
		if let timestamp {
			for itemID in lastActiveItemIDs {
				pendingActivationPersistence.lastActiveAtByItemID[itemID] = timestamp
			}
		}
		guard !pendingActivationPersistence.isEmpty else { return }
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		guard !isStopped else { return }
		if activationPersistenceDebounceInterval <= 0 {
			flushPendingActivationPersistence()
			return
		}
		let timer = Timer(
			timeInterval: activationPersistenceDebounceInterval,
			repeats: false
		) { [weak self] _ in
			self?.flushPendingActivationPersistence()
		}
		timer.tolerance = min(0.05, activationPersistenceDebounceInterval * 0.25)
		RunLoop.main.add(timer, forMode: .common)
		activationPersistenceTimer = timer
	}

	private func armActivationPersistenceTimerIfNeeded() {
		guard !isStopped,
		      activationPersistenceDebounceInterval > 0,
		      !pendingActivationPersistence.isEmpty else {
			return
		}
		activationPersistenceTimer?.invalidate()
		let timer = Timer(
			timeInterval: activationPersistenceDebounceInterval,
			repeats: false
		) { [weak self] _ in
			self?.flushPendingActivationPersistence()
		}
		timer.tolerance = min(0.05, activationPersistenceDebounceInterval * 0.25)
		RunLoop.main.add(timer, forMode: .common)
		activationPersistenceTimer = timer
	}

	func flushPendingActivationPersistenceThrowing() throws {
		activationPersistenceTimer?.invalidate()
		activationPersistenceTimer = nil
		guard !isFlushingActivationPersistence, !pendingActivationPersistence.isEmpty else { return }
		let batch = pendingActivationPersistence
		pendingActivationPersistence = PendingActivationPersistence()
		isFlushingActivationPersistence = true
		do {
			try store.flushActivationUpdates(
				activeSpaceID: batch.activeSpaceID,
				activeItemIDBySpaceID: batch.activeItemIDBySpaceID,
				lastActiveAtByItemID: batch.lastActiveAtByItemID
			)
			isFlushingActivationPersistence = false
		} catch {
			pendingActivationPersistence.mergeOlder(batch)
			isFlushingActivationPersistence = false
			armActivationPersistenceTimerIfNeeded()
			throw error
		}
	}

	func flushPendingActivationPersistence() {
		do {
			try flushPendingActivationPersistenceThrowing()
		} catch {
			reportStoreError(error, operation: "flush activation state")
		}
	}

	func reloadSnapshot(refreshing domains: WorkspaceSnapshotDomains = []) throws {
		try flushPendingActivationPersistenceThrowing()
		let structural = try store.loadSnapshot()
		state.snapshot = structural
		let profileIDs = structural.profiles.map(\.id)
		let validProfileIDs = Set(profileIDs)
		state.streams.pruneForValidProfiles(validProfileIDs)
		if domains.contains(.archives) {
			state.streams.archives = try store.loadArchivesSnapshot(profileIDs: profileIDs)
		}
		if domains.contains(.downloads) {
			state.streams.downloads = try store.loadDownloadsSnapshot(profileIDs: profileIDs)
		}
	}

	func refreshDownloadsStream() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			layout.sidebar.model.updateDownloads([], dismissedStackDownloadIDs: state.streams.dismissedStackDownloadIDs)
			return
		}
		let profileDownloads = state.streams.downloads(forProfile: profileID)
		layout.sidebar.model.updateDownloads(
			profileDownloads,
			dismissedStackDownloadIDs: state.streams.dismissedStackDownloadIDs
		)
	}

	func refreshArchivesStream() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			layout.sidebar.model.updateArchives([])
			return
		}
		let recentArchives = state.streams.archives(forProfile: profileID)
		layout.sidebar.model.updateArchives(recentArchives)
	}

	func refresh() {
		syncActiveTabExemption()
		state.isActiveTabDevToolsOpen = isCachedActiveTabDevToolsOpen
		if let developerModeStateProvider {
			state.isDeveloperModeEnabled = developerModeStateProvider()
		}
		state.isCapturingPage = !activeUserCaptureRequestIDs.isEmpty
		let space = state.activeSpace
		let activeItem = state.activeItem
		let activeItemID = activeItem?.id
		let activeHandle = activeItemID.flatMap { state.tabRuntime.handle(forItemID: $0) }
		state.activeSecurityInfo = activeSecurityInfoForRefresh(handle: activeHandle)
		syncHistorySessionsAndViewModel(force: false)

		let hasActiveTab = (activeHandle != nil)
		let hasAttachedWebView = activeHandle.map {
			state.activeAttachedHandle == $0 || state.tabRuntime.isAttached($0)
		} ?? false
		if lastAppliedHasActiveTab != hasActiveTab || layout.presentation.hasActiveTab != hasActiveTab {
			var p = layout.presentation
			p.hasActiveTab = hasActiveTab
			layout.apply(p)
			lastAppliedHasActiveTab = hasActiveTab
		}

		let targetTheme = previewingTheme ?? space?.theme ?? .default
		if lastAppliedSpaceTheme != targetTheme {
			layout.applyTheme(targetTheme, animated: previewingTheme == nil)
			lastAppliedSpaceTheme = targetTheme
		}
		layout.stage.setHasAttachedWebView(hasAttachedWebView)

		let focusTarget: CommandBarFocusTarget
		if !layout.commandBar.isHidden {
			focusTarget = layout.commandBar.model.newTab ? .newTab : .activeTab
		} else {
			focusTarget = .none
		}

		let sidebarSnapshot = state.sidebarSnapshot(
			animated: true,
			recoveryStates: recoveryMonitor.nonHealthyStates,
			activeSitePermissions: activeSitePermissionsForRefresh(),
			canUndoWorkspace: undoStack.canUndo,
			undoActionName: undoStack.undoActionName,
			commandBarFocusTarget: focusTarget,
			showFullURLInToolbar: preferences.showFullURLInToolbar,
			hapticFeedbackOnReorder: preferences.hapticFeedbackOnReorder
		)
		layout.sidebar.update(sidebarSnapshot)
		lastFullSidebarRefreshStructureGeneration = state.structureGeneration
		syncStagePanesOnly()
		syncBezelLoadingProgress(
			isLoading: sidebarSnapshot.isLoading,
			loadProgress: sidebarSnapshot.loadProgress,
			animated: sidebarSnapshot.animated
		)
		syncPeekUI()
		syncStageOverlays()
		layout.stage.setCreateSpaceBackdrop(
			visible: layout.sidebar.model.isCreatingSpace,
			theme: targetTheme
		)
		onDeveloperModeRefresh?()
	}

	func refreshForActiveTabSwitch(syncSplitPanes: Bool = false) {
		guard lastFullSidebarRefreshStructureGeneration == state.structureGeneration else {
			refresh()
			return
		}
		syncActiveTabExemption()
		let activeItem = state.activeItem
		let activeItemID = activeItem?.id
		let activeHandle = activeItemID.flatMap { state.tabRuntime.handle(forItemID: $0) }
		state.isActiveTabDevToolsOpen = activeHandle.map { cachedDevToolsOpen(for: $0) } ?? false
		if let developerModeStateProvider {
			state.isDeveloperModeEnabled = developerModeStateProvider()
		}
		state.isCapturingPage = !activeUserCaptureRequestIDs.isEmpty
		state.activeSecurityInfo = activeSecurityInfoForRefresh(handle: activeHandle)

		let hasActiveTab = (activeHandle != nil)
		let hasAttachedWebView = activeHandle.map {
			state.activeAttachedHandle == $0 || state.tabRuntime.isAttached($0)
		} ?? false
		if lastAppliedHasActiveTab != hasActiveTab || layout.presentation.hasActiveTab != hasActiveTab {
			var p = layout.presentation
			p.hasActiveTab = hasActiveTab
			layout.apply(p)
			lastAppliedHasActiveTab = hasActiveTab
		}
		layout.stage.setHasAttachedWebView(hasAttachedWebView)

		let focusTarget: CommandBarFocusTarget
		if !layout.commandBar.isHidden {
			focusTarget = layout.commandBar.model.newTab ? .newTab : .activeTab
		} else {
			focusTarget = .none
		}

		let selectionUpdate = state.sidebarActiveSelectionUpdate(
			animated: true,
			activeSitePermissions: activeSitePermissionsForRefresh(),
			commandBarFocusTarget: focusTarget
		)
		layout.sidebar.model.updateActiveSelection(selectionUpdate)
		if syncSplitPanes || layout.stage.isSplitMode {
			syncStagePanesOnly()
		}
		syncBezelLoadingProgress(
			isLoading: selectionUpdate.isLoading,
			loadProgress: selectionUpdate.loadProgress,
			animated: selectionUpdate.animated
		)
		syncStageOverlays()
		onDeveloperModeRefresh?()
	}

	private func syncBezelLoadingProgress(isLoading: Bool, loadProgress: Double, animated: Bool) {
		if layout.usesPerPaneBezelProgress {
			let paneLoadingStates = Dictionary(
				uniqueKeysWithValues: state.activeSplitMembers.map { member in
					(member.id, state.tabRuntime.runtime(forItemID: member.id)?.isLoading ?? false)
				}
			)
			layout.updateSplitPaneLoadingStates(paneLoadingStates, animated: animated)
		} else if layout.stage.isSplitMode {
			let anyLoading = state.activeSplitMembers.contains { state.tabRuntime.runtime(forItemID: $0.id)?.isLoading == true }
			let maxProgress = state.activeSplitMembers.compactMap { state.tabRuntime.runtime(forItemID: $0.id)?.loadProgress }.max() ?? 0
			layout.updateLoadingProgress(
				isLoading: anyLoading,
				progress: maxProgress,
				animated: animated
			)
		} else {
			layout.updateLoadingProgress(
				isLoading: isLoading,
				progress: loadProgress,
				animated: animated
			)
		}
	}

	func syncStageOverlays() {
		syncRecoveryOverlay()
		if let peek = state.activePeek {
			layout.stage.setPermissionPrompt(peek.pendingPermissions.first, requestingItemID: nil)
			layout.syncPermissionPopover(requestingItemID: nil)
			credentialPopoverController.dismiss()
			credentialPopoverModel.setPrompt(nil)
			layout.stage.setFindState(TabFindState())
			return
		}
		var resolvedPrompt: PendingPermissionPrompt?
		var requestingItemID: UUID?
		if let activeID = state.activeItem?.id, let runtime = state.tabRuntime.runtime(forItemID: activeID) {
			let isHealthy = recoveryMonitor.state(for: activeID) == .healthy
			if let activePrompt = runtime.pendingPermissions.first {
				resolvedPrompt = activePrompt
				requestingItemID = activeID
			}
			layout.stage.setFindState(isHealthy ? runtime.findState : TabFindState())
		} else {
			layout.stage.setFindState(TabFindState())
		}
		if resolvedPrompt == nil, state.activeSplitGroup != nil {
			for member in state.activeSplitMembers {
				if let panePrompt = state.tabRuntime.runtime(forItemID: member.id)?.pendingPermissions.first {
					resolvedPrompt = panePrompt
					requestingItemID = member.id
					break
				}
			}
		}
		layout.stage.setPermissionPrompt(resolvedPrompt, requestingItemID: requestingItemID)
		layout.syncPermissionPopover(requestingItemID: requestingItemID)
		syncCredentialPopover(requestingItemID: requestingItemID)
	}

	private func syncRecoveryOverlay() {
		if state.activeSplitGroup != nil && layout.stage.isSplitMode {
			layout.stage.setRecoveryState(.healthy)
			var paneStates: [UUID: TabRecoveryState] = [:]
			for member in state.activeSplitMembers {
				let memberState = recoveryMonitor.state(for: member.id)
				if memberState != .healthy {
					paneStates[member.id] = memberState
				}
			}
			layout.stage.setPaneRecoveryStates(paneStates)
			return
		}
		layout.stage.setPaneRecoveryStates([:])
		if let activeID = state.activeItem?.id,
		   state.tabRuntime.hasLiveTab(forItemID: activeID) || recoveryMonitor.state(for: activeID) != .healthy {
			layout.stage.setRecoveryState(recoveryMonitor.state(for: activeID))
		} else {
			layout.stage.setRecoveryState(.healthy)
		}
	}
}

extension BrowserSessionCoordinator: TabSleepDelegate {
	func sleepEvaluationSnapshot() -> TabSleepEvaluationSnapshot {
		let loadingIDs = Set(state.tabRuntime.allRuntimes.filter(\.isLoading).map(\.itemID))
		return TabSleepEvaluationSnapshot(
			schedule: state.snapshot.tabSleepSchedule,
			activeItemID: state.activeItem?.id,
			activeAttachedHandle: state.activeAttachedHandle,
			items: state.snapshot.items,
			tabHandles: state.tabRuntime.tabHandlesByItemID,
			loadingItemIDs: loadingIDs,
			exemptions: effectiveExemptions(),
			recoveryStates: recoveryMonitor.nonHealthyStates
		)
	}

	func dispatchSleepProbe(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> SleepProbeDispatchResult {
		let (requestID, status) = evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script,
			completion: completion
		)
		if status == RI_OK {
			return .dispatched(requestID: requestID)
		}
		if status == RI_UNSUPPORTED || status == RI_NOT_READY {
			return .nonInteractiveFallback
		}
		return .unavailable
	}

	func cancelScriptRequest(_ requestID: UInt64) {
		scriptTracker.cancelRequest(requestID)
	}

	func commitTabSleep(itemID: UUID, tabHandle: ri_handle, savedScroll: SavedScrollPosition?) {
		guard state.tabRuntime.handle(forItemID: itemID) == tabHandle else { return }
		do {
			try store.setTabSleeping(itemID: itemID, isSleeping: true, savedScroll: savedScroll)
		} catch {
			reportStoreError(error, operation: "persist sleeping tab state")
			return
		}

		let teardown = teardownLiveTab(
			for: itemID,
			operation: "close sleeping tab",
			abortOnCloseFailure: true,
			clearRecoveryState: true,
			clearAudioExemption: true,
			cancelSleepProbe: false
		)
		guard teardown.succeeded else {
			try? store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			return
		}

		state.updateItemInMemory(itemID) {
			$0.isSleeping = true
			$0.savedScrollX = savedScroll?.x
			$0.savedScrollY = savedScroll?.y
		}
		refresh()
	}
}

extension BrowserSessionCoordinator: TabRecoveryMonitorDelegate {
	func requestWaitForUnresponsiveTab(itemID: UUID) {
		guard hasHangMonitorAPI, let handle = state.tabRuntime.handle(forItemID: itemID) else { return }
		let status = api.pointee.tab_wait_for_renderer?(handle) ?? RI_UNSUPPORTED
		if status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "wait for unresponsive renderer")
		}
	}

	func recoveryStateDidChange(for itemID: UUID) {
		if recoveryMonitor.state(for: itemID) != .healthy {
			if var findState = state.tabRuntime.runtime(forItemID: itemID)?.findState, findState.isVisible {
				findState.isVisible = false
				findState.isSearching = false
				state.tabRuntime.mutateRuntime(forItemID: itemID) { $0.findState = findState }
				if let handle = state.tabRuntime.handle(forItemID: itemID) {
					_ = api.pointee.tab_stop_find?(handle, 1)
				}
			}
		}
		refresh()
	}
}

private let receiveDockMenu: ri_dock_menu_callback = { context in
	guard let context else { return nil }
	let coordinator = Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue()
	guard let menu = coordinator.buildNativeDockMenu() else { return nil }
	return Unmanaged.passRetained(menu).toOpaque()
}

private var coordinator: BrowserSessionCoordinator?

@_cdecl("riarc_client_stop")
public func riarcClientStop() {
	coordinator?.stop()
	coordinator = nil
}

let receiveOmnibar: ri_omnibar_callback = { context, snapshot in
	guard let context, let snapshot else { return }
	Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receiveCompletion(snapshot)
}

let receiveHistoryPage: ri_history_callback = { context, page in
	guard let context, let page else { return }
	Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receiveHistory(page.pointee)
}

enum RiArcStartup {
	static var lastFailureDetail: String?

	@discardableResult
	static func handleEngineReady(
		api: UnsafePointer<ri_api_v2>?,
		startClient: (UnsafePointer<ri_api_v2>?) -> Int32 = riarcClientStart,
		presentFailureAlert: (String, String) -> Void = defaultPresentFailureAlert
	) -> Int32 {
		lastFailureDetail = nil
		let result = startClient(api)
		guard result != 0 else { return 0 }
		let detail = lastFailureDetail
			?? "RiArc couldn't start. Try reopening the app."
		presentFailureAlert("RiArc Could Not Start", detail)
		if let api,
		   SDKBridge.apiStructHasField(api, \.request_quit),
		   let requestQuit = api.pointee.request_quit {
			_ = requestQuit()
		} else {
			NSApp?.terminate(nil)
		}
		return result
	}

	static func defaultPresentFailureAlert(title: String, message: String) {
		let alert = NSAlert()
		alert.alertStyle = .critical
		alert.messageText = title
		alert.informativeText = message
		alert.addButton(withTitle: "Quit RiArc")
		NSApp?.activate(ignoringOtherApps: true)
		_ = alert.runModal()
	}
}

@_cdecl("riarc_client_start_v2")
public func riarcClientStart(_ api: UnsafePointer<ri_api_v2>?) -> Int32 {
	guard let api, api.pointee.api_version == RI_API_VERSION_2,
	      SDKBridge.apiStructHasField(api, \.omnibar_accept),
	      api.pointee.omnibar_open != nil, api.pointee.omnibar_query != nil,
	      api.pointee.omnibar_accept != nil, api.pointee.omnibar_cancel != nil,
	      api.pointee.omnibar_close != nil else {
		RiArcStartup.lastFailureDetail = "This version of RiArc isn't compatible with the installed browser engine."
		return 1
	}
	let databaseURL = WorkspaceStoragePath.resolveDatabaseURL()
	do {
		let store = try WorkspaceStore(databaseURL: databaseURL)
		try store.bootstrapIfNeeded()
		coordinator = BrowserSessionCoordinator(api: api, store: store)
		return 0
	} catch {
		RiArcStartup.lastFailureDetail = "Failed to open the RiArc workspace database at \(databaseURL.path): \(error.localizedDescription)"
		NSLog("RiArc: failed to open workspace store at %@: %@", databaseURL.path, String(describing: error))
		return 1
	}
}

extension BrowserSessionCoordinator {
	func installDockMenuProvider() {
		let builder = DockMenuBuilder(
			snapshotProvider: { [weak self] in
				guard let self else {
					return DockMenuBuilder.Snapshot(spaces: [], activeSpaceID: nil)
				}
				return DockMenuBuilder.Snapshot(
					spaces: self.state.snapshot.spaces,
					activeSpaceID: self.state.activeSpace?.id
				)
			},
			onNewTab: { [weak self] in
				guard let self, !self.isStopped else { return }
				self.bringMainWindowToFrontForModal()
				self.perform(.newTab)
			},
			onNewWindow: { [weak self] in
				guard let self, !self.isStopped else { return }
				self.bringMainWindowToFrontForModal()
			},
			onSelectSpace: { [weak self] spaceID in
				guard let self, !self.isStopped else { return }
				self.bringMainWindowToFrontForModal()
				self.switchToSpace(spaceID)
			}
		)
		dockMenuBuilder = builder
		if sdkBridge.hasDockMenuAPI {
			let status = sdkBridge.setDockMenuCallback(
				receiveDockMenu,
				context: Unmanaged.passUnretained(self).toOpaque()
			)
			if status != RI_UNSUPPORTED {
				report(status, operation: "register Dock menu callback")
			}
		}
	}

	func uninstallDockMenuProvider() {
		if sdkBridge.hasDockMenuAPI {
			_ = sdkBridge.setDockMenuCallback(nil, context: nil)
		}
		dockMenuBuilder = nil
	}

	func buildNativeDockMenu() -> NSMenu? {
		guard !isStopped else { return nil }
		return dockMenuBuilder?.buildMenu()
	}
}
