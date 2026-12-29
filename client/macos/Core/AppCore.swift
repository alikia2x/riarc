import AppKit
import Foundation

/// Process-scoped runtime root owning `EngineGateway`, `WindowTabPartitioner`,
/// and core persistence/preference dependencies underneath the shrinking
/// `BrowserSessionCoordinator` facade.
final class AppCore {
	let engineGateway: EngineGateway
	let windowTabPartitioner: WindowTabPartitioner
	let omnibarController: OmnibarController
	let splitAndPeekController: SplitAndPeekController
	let webPlatformModalController: WebPlatformModalController
	let extensionService: ExtensionService
	let store: WorkspaceStore
	let preferences: BrowserPreferences
	let now: () -> Date

	private(set) var isShutdown = false

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	init(
		api: UnsafePointer<ri_api_v2>,
		store: WorkspaceStore,
		preferences: BrowserPreferences = .shared,
		showWindow: Bool = true,
		now: @escaping () -> Date = Date.init
	) {
		let gateway = EngineGateway(api: api)
		self.engineGateway = gateway
		self.windowTabPartitioner = WindowTabPartitioner(gateway: gateway)
		self.omnibarController = OmnibarController(engineGateway: gateway, preferences: preferences)
		self.splitAndPeekController = SplitAndPeekController(engineGateway: gateway, preferences: preferences)
		self.webPlatformModalController = WebPlatformModalController(engineGateway: gateway)
		self.extensionService = ExtensionService(
			engineGateway: gateway,
			preferences: preferences,
			showWindow: showWindow
		)
		self.store = store
		self.preferences = preferences
		self.now = now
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
		omnibarController.clearState()
		splitAndPeekController.reset()
		windowTabPartitioner.unregisterAll()
		engineGateway.invalidate()
	}
}
