import AppKit
import Foundation

/// Process-scoped runtime root owning `EngineGateway`, `WindowTabPartitioner`,
/// `WorkspaceController`, `TabLifecycleService`, `DownloadsHistoryService`,
/// `SiteControlsService`, `FaviconService`, and feature controllers underneath
/// the shrinking `BrowserSessionCoordinator` facade.
final class AppCore {
	let engineGateway: EngineGateway
	let windowTabPartitioner: WindowTabPartitioner
	let eventWindowRouter: EventWindowRouter
	weak var windowRouter: AppWindowRouting?
	let store: WorkspaceStore
	let state: WorkspaceSessionState
	let preferences: BrowserPreferences
	let clipboard: ClipboardClient
	let now: () -> Date

	let workspaceController: WorkspaceController
	let tabLifecycleService: TabLifecycleService
	let downloadsHistoryService: DownloadsHistoryService
	let siteControlsService: SiteControlsService
	let faviconService: FaviconService
	let omnibarController: OmnibarController
	let splitAndPeekController: SplitAndPeekController
	let webPlatformModalController: WebPlatformModalController
	let extensionService: ExtensionService

	private(set) var isShutdown = false

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	init(
		api: UnsafePointer<ri_api_v2>,
		store: WorkspaceStore,
		preferences: BrowserPreferences = .shared,
		clipboard: ClipboardClient = DefaultClipboard.make(),
		faviconStoreFactory: ((UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore)? = nil,
		showWindow: Bool = true,
		now: @escaping () -> Date = Date.init
	) {
		let gateway = EngineGateway(api: api)
		let sessionState = WorkspaceSessionState()
		let partitioner = WindowTabPartitioner(gateway: gateway)
		self.engineGateway = gateway
		self.windowTabPartitioner = partitioner
		self.eventWindowRouter = EventWindowRouter(windowTabPartitioner: partitioner, state: sessionState)
		self.store = store
		self.state = sessionState
		self.preferences = preferences
		self.clipboard = clipboard
		self.now = now

		let workspace = WorkspaceController(store: store, state: sessionState, now: now)
		let tabLifecycle = TabLifecycleService(
			engineGateway: gateway,
			tabRuntime: sessionState.tabRuntime,
			now: now
		)
		let downloadsHistory = DownloadsHistoryService(
			engineGateway: gateway,
			store: store,
			state: sessionState,
			preferences: preferences,
			now: now
		)
		let siteControls = SiteControlsService(
			engineGateway: gateway,
			state: sessionState,
			tabLifecycleService: tabLifecycle,
			preferences: preferences,
			clipboard: clipboard,
			now: now
		)
		let favicons = FaviconService(
			engineGateway: gateway,
			store: store,
			state: sessionState,
			faviconStoreFactory: faviconStoreFactory
		)
		let splitAndPeek = SplitAndPeekController(engineGateway: gateway, preferences: preferences)
		sessionState.tabRuntime.splitAndPeekController = splitAndPeek

		self.workspaceController = workspace
		self.tabLifecycleService = tabLifecycle
		self.downloadsHistoryService = downloadsHistory
		self.siteControlsService = siteControls
		self.faviconService = favicons
		self.omnibarController = OmnibarController(engineGateway: gateway, preferences: preferences)
		self.splitAndPeekController = splitAndPeek
		self.webPlatformModalController = WebPlatformModalController(engineGateway: gateway)
		self.extensionService = ExtensionService(
			engineGateway: gateway,
			preferences: preferences,
			showWindow: showWindow
		)
	}

	// MARK: - Engine Event Routing & Re-Entrancy

	@discardableResult
	func installEventHandler(_ handler: @escaping (EngineEvent) -> Void) -> ri_status {
		engineGateway.eventHandler = handler
		return engineGateway.installEventCallback()
	}

	func withEngineMutation<R>(_ body: () throws -> R) rethrows -> R {
		try engineGateway.withMutationScope(body)
	}

	func enqueuePostDrainModal(_ block: @escaping () -> Void) {
		engineGateway.enqueuePostDrainModal(block)
	}

	// MARK: - Window Host Partitioning

	/// Binds `windowID` strictly to `profileID`, activates it within `profileID`,
	/// and synchronizes its tab list.
	@discardableResult
	func activateWindowHost(
		windowID: WindowID,
		profileID: UUID,
		profileHandle: ri_handle,
		nativeWindow: NSWindow?,
		isWindowActive: Bool,
		orderedTabs: [ri_handle],
		activeTab: ri_handle,
		onEvictWarmPool: ((WindowID, UUID) -> Void)? = nil
	) -> (handle: ri_handle?, status: ri_status) {
		let bindResult = windowTabPartitioner.bindWindow(
			windowID,
			toProfile: profileID,
			profileHandle: profileHandle,
			nativeWindow: nativeWindow,
			onEvictWarmPool: onEvictWarmPool
		)
		guard bindResult.status == RI_OK, let handle = bindResult.handle else {
			return (nil, bindResult.status)
		}
		_ = windowTabPartitioner.setWindowActivity(
			windowID: windowID,
			profileID: profileID,
			isActive: isWindowActive
		)
		_ = windowTabPartitioner.syncTabs(
			for: windowID,
			profileID: profileID,
			tabs: orderedTabs,
			activeTab: activeTab
		)
		return (handle, RI_OK)
	}

	@discardableResult
	func syncWindowHostActiveState(
		windowID: WindowID,
		activeProfileID: UUID?,
		isWindowActive: Bool
	) -> ri_status {
		guard let activeProfileID else { return RI_OK }
		return windowTabPartitioner.setWindowActivity(
			windowID: windowID,
			profileID: activeProfileID,
			isActive: isWindowActive
		)
	}

	@discardableResult
	func syncWindowHostTabs(
		windowID: WindowID,
		profileID: UUID,
		tabs: [ri_handle],
		activeTab: ri_handle
	) -> ri_status {
		windowTabPartitioner.syncTabs(
			for: windowID,
			profileID: profileID,
			tabs: tabs,
			activeTab: activeTab
		)
	}

	/// Unregisters every window host for `profileID`, evicts warm-pool tabs, and
	/// discards any unconsumed queued events for `profileHandle` before `profile_close`.
	func prepareForProfileClose(
		profileID: UUID,
		profileHandle: ri_handle,
		onEvictWarmPool: ((WindowID, UUID) -> Void)? = nil
	) {
		windowTabPartitioner.prepareForProfileClose(
			profileID: profileID,
			onEvictWarmPool: onEvictWarmPool
		)
		if profileHandle != 0 {
			engineGateway.discardPendingEvents(forProfile: profileHandle)
		}
	}

	// MARK: - Teardown

	func stopEventDeliveryAndCleanupQueue() {
		engineGateway.stopEventDeliveryAndCleanupQueue()
	}

	func shutdown() {
		guard !isShutdown else { return }
		isShutdown = true
		windowRouter = nil
		eventWindowRouter.queryProvider = nil
		downloadsHistoryService.shutdown(flushPendingDownloads: true)
		workspaceController.shutdown()
		tabLifecycleService.shutdown()
		siteControlsService.shutdown()
		omnibarController.clearState()
		splitAndPeekController.reset()
		windowTabPartitioner.unregisterAll()
		engineGateway.invalidate()
	}
}
