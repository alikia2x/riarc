import AppKit
import Foundation

// MARK: - Opaque Engine Handles

struct EngineTabHandle: Hashable, Sendable, ExpressibleByIntegerLiteral {
	let rawValue: UInt64
	init(rawValue: UInt64) { self.rawValue = rawValue }
	init(integerLiteral value: UInt64) { self.rawValue = value }
	static let invalid = EngineTabHandle(rawValue: 0)
	var isValid: Bool { rawValue != 0 }
}

struct EngineProfileHandle: Hashable, Sendable, ExpressibleByIntegerLiteral {
	let rawValue: UInt64
	init(rawValue: UInt64) { self.rawValue = rawValue }
	init(integerLiteral value: UInt64) { self.rawValue = value }
	static let invalid = EngineProfileHandle(rawValue: 0)
	var isValid: Bool { rawValue != 0 }
}

struct EnginePopupHandle: Hashable, Sendable, ExpressibleByIntegerLiteral {
	let rawValue: UInt64
	init(rawValue: UInt64) { self.rawValue = rawValue }
	init(integerLiteral value: UInt64) { self.rawValue = value }
	static let invalid = EnginePopupHandle(rawValue: 0)
	var isValid: Bool { rawValue != 0 }
}

struct EngineWindowHandle: Hashable, Sendable, ExpressibleByIntegerLiteral {
	let rawValue: UInt64
	init(rawValue: UInt64) { self.rawValue = rawValue }
	init(integerLiteral value: UInt64) { self.rawValue = value }
	static let invalid = EngineWindowHandle(rawValue: 0)
	var isValid: Bool { rawValue != 0 }
}

// MARK: - Centralized 64-bit Capability Constants

enum EngineCapabilities {
	static let nativeView: UInt64 = UInt64(RI_CAP_NATIVE_VIEW)
	static let persistentProfiles: UInt64 = UInt64(RI_CAP_PERSISTENT_PROFILES)
	static let navigation: UInt64 = UInt64(RI_CAP_NAVIGATION)
	static let javaScript: UInt64 = UInt64(RI_CAP_JAVASCRIPT)
	static let popupContents: UInt64 = UInt64(RI_CAP_POPUP_CONTENTS)
	static let applicationEvents: UInt64 = UInt64(RI_CAP_APPLICATION_EVENTS)
	static let favicon: UInt64 = UInt64(RI_CAP_FAVICON)
	static let audioMonitor: UInt64 = UInt64(RI_CAP_AUDIO_MONITOR)
	static let muting: UInt64 = UInt64(RI_CAP_MUTING)
	static let findInPage: UInt64 = UInt64(RI_CAP_FIND_IN_PAGE)
	static let downloads: UInt64 = UInt64(RI_CAP_DOWNLOADS)
	static let permissions: UInt64 = UInt64(RI_CAP_PERMISSIONS)
	static let contextMenu: UInt64 = UInt64(RI_CAP_CONTEXT_MENU)
	static let devTools: UInt64 = UInt64(RI_CAP_DEVTOOLS)
	static let zoom: UInt64 = UInt64(RI_CAP_ZOOM)
	static let navigationPolicy: UInt64 = UInt64(RI_CAP_NAVIGATION_POLICY)
	static let siteData: UInt64 = UInt64(RI_CAP_SITE_DATA)
	static let history: UInt64 = UInt64(RI_CAP_HISTORY)
	static let hangMonitor: UInt64 = UInt64(RI_CAP_HANG_MONITOR)
	static let publicSuffix: UInt64 = UInt64(RI_CAP_PUBLIC_SUFFIX)
	static let devToolsPanels: UInt64 = UInt64(RI_CAP_DEVTOOLS_PANELS)
	static let pageCapture: UInt64 = UInt64(RI_CAP_PAGE_CAPTURE)
	static let securityInfo: UInt64 = UInt64(RI_CAP_SECURITY_INFO)
	static let navigationStack: UInt64 = UInt64(RI_CAP_NAVIGATION_STACK)
	static let devToolsHosting: UInt64 = UInt64(RI_CAP_DEVTOOLS_HOSTING)
	static let permissionDismiss: UInt64 = UInt64(RI_CAP_PERMISSION_DISMISS)
	static let themeColor: UInt64 = UInt64(RI_CAP_THEME_COLOR)
	static let omnibarMetadata: UInt64 = UInt64(RI_CAP_OMNIBAR_METADATA)
	static let captureResize: UInt64 = UInt64(RI_CAP_CAPTURE_RESIZE)
	static let dockMenu: UInt64 = UInt64(RI_CAP_DOCK_MENU)
	static let windowHost: UInt64 = UInt64(RI_CAP_WINDOW_HOST)

	// Extended 64-bit capability flags (bits 31..45).
	static let navigationLifecycle: UInt64 = 1 << 31
	static let editableState: UInt64 = 1 << 32
	static let extensions: UInt64 = 1 << 33
	static let extensionCommands: UInt64 = 1 << 34
	static let extensionOmnibox: UInt64 = 1 << 35
	static let unlimitedHistory: UInt64 = 1 << 36
	static let browserImport: UInt64 = 1 << 37
	static let httpAuth: UInt64 = 1 << 38
	static let jsDialogs: UInt64 = 1 << 39
	static let colorChooser: UInt64 = 1 << 40
	static let pictureInPicture: UInt64 = 1 << 41
	static let savePage: UInt64 = 1 << 42
	static let downloadPrefs: UInt64 = 1 << 43
	static let passwordPrompts: UInt64 = 1 << 44
	static let autofillPrompts: UInt64 = 1 << 45
}

// MARK: - Lifetime & Generation Registries

/// Per-tab navigation generation and document epoch snapshot used to reject stale
/// async callbacks (captures, probes, metadata) after cross-document navigation.
struct EngineTabNavigationVersion: Equatable, Sendable {
	var navigationGeneration: UInt64 = 0
	var documentEpoch: UInt64 = 0
}

/// Per-omnibar session generation and request ID guard.
struct EngineOmnibarGenerationState: Equatable, Sendable {
	var latestRequestID: UInt64 = 0
	var latestGeneration: UInt64 = 0
}

/// Thread-safe `NSLock`-protected integer token registry for C callback contexts,
/// ensuring raw object pointers never outlive gateway teardown.
final class GatewayTokenRegistry<Value> {
	private let lock = NSLock()
	private var nextTokenID: UInt = 1
	private var storage: [UInt: Value] = [:]

	@discardableResult
	func register(_ value: Value) -> UInt {
		lock.lock()
		defer { lock.unlock() }
		var id = nextTokenID
		nextTokenID &+= 1
		if nextTokenID == 0 { nextTokenID = 1 }
		if id == 0 { id = 1; nextTokenID = 2 }
		storage[id] = value
		return id
	}

	func lookup(_ tokenID: UInt) -> Value? {
		lock.lock()
		defer { lock.unlock() }
		return storage[tokenID]
	}

	@discardableResult
	func take(_ tokenID: UInt) -> Value? {
		lock.lock()
		defer { lock.unlock() }
		return storage.removeValue(forKey: tokenID)
	}

	@discardableResult
	func removeAll() -> [Value] {
		lock.lock()
		defer { lock.unlock() }
		let values = Array(storage.values)
		storage.removeAll()
		return values
	}

	var count: Int {
		lock.lock()
		defer { lock.unlock() }
		return storage.count
	}
}

private final class EngineGatewayCallbackBox {
	weak var gateway: EngineGateway?
	init(gateway: EngineGateway) { self.gateway = gateway }
}

private let gatewayCallbackRegistry = GatewayTokenRegistry<EngineGatewayCallbackBox>()

private let receiveEngineGatewayEvent: ri_event_callback = { context, eventPtr in
	guard let context, let eventPtr else { return }
	guard let gateway = gatewayCallbackRegistry.lookup(UInt(bitPattern: context))?.gateway else { return }
	gateway.receiveRawEvent(eventPtr)
}

// MARK: - EngineGateway

/// Sole C ABI boundary over `ri_api_v2` owning the private FIFO `EngineEventQueue`
/// and the four lifetime/generation registries.
final class EngineGateway {
	let api: UnsafePointer<ri_api_v2>
	let sdkBridge: SDKBridge

	private let eventQueue: EngineEventQueue
	private var eventCallbackTokenID: UInt?
	private(set) var isInvalidated = false

	// Registry 1: Live tab handle + intentional close guard (`RI_RENDERER_TERMINATED`).
	private var intentionalClosingTracker = BoundedFIFOIdentifierSet<ri_handle>(capacity: 256)

	// Registry 2: Per-tab `navigationGeneration` + `document_epoch`.
	private var navigationVersionsByTab: [ri_handle: EngineTabNavigationVersion] = [:]

	// Registry 3: Per-omnibar session `request_id` + `ri_omnibar_snapshot.generation`.
	private var omnibarGenerationsBySession: [ri_handle: EngineOmnibarGenerationState] = [:]

	// Registry 4: `NSLock`-protected integer token registry for gateway-scoped callbacks.
	let callbackTokens = GatewayTokenRegistry<AnyObject>()

	var reportedCapabilities: UInt64? { sdkBridge.reportedCapabilities }
	var hasWindowHostAPI: Bool { sdkBridge.hasWindowHostAPI }
	var isDrainingEvents: Bool { eventQueue.isDraining }
	var mutationDepth: Int { eventQueue.mutationDepth }
	var pendingEventCount: Int { eventQueue.pendingCount }
	var pendingPostDrainModalCount: Int { eventQueue.pendingPostDrainModalCount }

	var eventHandler: ((EngineEvent) -> Void)? {
		get { eventQueue.eventHandler }
		set { eventQueue.eventHandler = newValue }
	}

	init(
		api: UnsafePointer<ri_api_v2>,
		scheduleAsyncModal: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
	) {
		self.api = api
		let bridge = SDKBridge(api: api)
		self.sdkBridge = bridge
		self.eventQueue = EngineEventQueue(
			teardownResponder: Self.makeTeardownResponder(api: api),
			scheduleAsync: scheduleAsyncModal
		)
		bridge.importCompletionScheduler = { [weak self] block in
			self?.enqueueImportCompletion(block)
		}
	}

	deinit {
		invalidate()
	}

	private static func makeTeardownResponder(api: UnsafePointer<ri_api_v2>) -> EngineEventQueue.TeardownResponder {
		EngineEventQueue.TeardownResponder(
			closeTab: { tab in
				if tab != 0, apiStructHasField(api, \.tab_close) { _ = api.pointee.tab_close?(tab) }
			},
			cancelNavigationPolicy: { reqID in
				if apiStructHasField(api, \.tab_respond_navigation_policy) {
					_ = api.pointee.tab_respond_navigation_policy?(reqID, RI_NAV_DECISION_CANCEL)
				}
			},
			cancelJsDialog: { reqID in
				if apiStructHasField(api, \.tab_respond_js_dialog) {
					_ = api.pointee.tab_respond_js_dialog?(reqID, 0, nil)
				}
			},
			cancelAuth: { reqID in
				if apiStructHasField(api, \.tab_respond_auth) {
					_ = api.pointee.tab_respond_auth?(reqID, 0, nil, nil)
				}
			},
			denyPermission: { reqID in
				if apiStructHasField(api, \.tab_respond_permission) {
					_ = api.pointee.tab_respond_permission?(reqID, RI_PERMISSION_DENY)
				}
			},
			cancelExtensionPrompt: { reqID in
				if apiStructHasField(api, \.extension_respond_prompt) {
					_ = api.pointee.extension_respond_prompt?(reqID, RI_EXTENSION_PROMPT_CANCEL)
				}
			},
			dismissContextMenu: { tab, reqID in
				if apiStructHasField(api, \.tab_context_menu_dismiss) {
					_ = api.pointee.tab_context_menu_dismiss?(tab, reqID)
				}
			},
			dismissPasswordPrompt: { reqID in
				if apiStructHasField(api, \.tab_respond_password_prompt) {
					_ = api.pointee.tab_respond_password_prompt?(reqID, RI_PASSWORD_PROMPT_DISMISS, nil)
				}
			},
			dismissAutofillPrompt: { reqID in
				if apiStructHasField(api, \.tab_respond_autofill_prompt) {
					_ = api.pointee.tab_respond_autofill_prompt?(reqID, RI_AUTOFILL_PROMPT_DISMISS)
				}
			},
			cancelColorChooser: { reqID in
				if apiStructHasField(api, \.tab_respond_color_chooser) {
					_ = api.pointee.tab_respond_color_chooser?(reqID, 0, 0, 0, 0, 0)
				}
			}
		)
	}

	// MARK: - C ABI Field & Capability Inspection

	static func apiStructHasField<T>(_ api: UnsafePointer<ri_api_v2>, _ keyPath: KeyPath<ri_api_v2, T>) -> Bool {
		guard let offset = MemoryLayout<ri_api_v2>.offset(of: keyPath) else { return false }
		return Int(api.pointee.struct_size) >= offset + MemoryLayout<T>.size
	}

	func hasAPIField<T>(_ keyPath: KeyPath<ri_api_v2, T>) -> Bool {
		Self.apiStructHasField(api, keyPath)
	}

	func hasCapability(_ capability: UInt64) -> Bool {
		sdkBridge.hasCapability(capability)
	}

	// MARK: - Event Callback & Queue Controls

	@discardableResult
	func installEventCallback() -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		uninstallEventCallback()
		guard hasAPIField(\.set_event_callback), let fn = api.pointee.set_event_callback else {
			return RI_UNSUPPORTED
		}
		let tokenID = gatewayCallbackRegistry.register(EngineGatewayCallbackBox(gateway: self))
		eventCallbackTokenID = tokenID
		let status = fn(receiveEngineGatewayEvent, UnsafeMutableRawPointer(bitPattern: tokenID))
		if status != RI_OK {
			_ = gatewayCallbackRegistry.take(tokenID)
			eventCallbackTokenID = nil
		}
		return status
	}

	func uninstallEventCallback() {
		if let tokenID = eventCallbackTokenID {
			eventCallbackTokenID = nil
			_ = gatewayCallbackRegistry.take(tokenID)
		}
		if hasAPIField(\.set_event_callback) {
			_ = api.pointee.set_event_callback?(nil, nil)
		}
	}

	/// Deep-copies a C ABI `ri_event` at the callback edge and enqueues it FIFO.
	func receiveRawEvent(_ rawEventPtr: UnsafePointer<ri_event>) {
		guard let copied = EngineEvent(
			rawEventPtr: rawEventPtr,
			hasExtendedContextMenuFields: sdkBridge.hasSavePageAPI
		) else {
			return
		}
		eventQueue.enqueue(copied)
	}

	func enqueueEvent(_ event: EngineEvent) { eventQueue.enqueue(event) }
	func enqueueImportCompletion(_ block: @escaping () -> Void) { eventQueue.enqueueImportCompletion(block) }
	func enqueuePostDrainModal(_ block: @escaping () -> Void) { eventQueue.enqueuePostDrainModal(block) }
	func beginMutation() { eventQueue.beginMutation() }
	func endMutation() { eventQueue.endMutation() }
	func withMutationScope<R>(_ body: () throws -> R) rethrows -> R { try eventQueue.withMutationScope(body) }
	func discardPendingEvents(forProfile profileHandle: ri_handle) { eventQueue.discardPending(forProfile: profileHandle) }

	func stopEventDeliveryAndCleanupQueue() {
		uninstallEventCallback()
		eventQueue.invalidate()
	}

	func invalidate() {
		guard !isInvalidated else { return }
		isInvalidated = true
		stopEventDeliveryAndCleanupQueue()
		sdkBridge.importCompletionScheduler = nil
		sdkBridge.invalidate()
		intentionalClosingTracker.removeAll()
		navigationVersionsByTab.removeAll()
		omnibarGenerationsBySession.removeAll()
		_ = callbackTokens.removeAll()
	}

	// MARK: - Lifetime & Generation Guard Registries

	func markIntentionalClose(_ tabHandle: ri_handle) {
		guard tabHandle != 0 else { return }
		intentionalClosingTracker.insert(tabHandle)
	}

	@discardableResult
	func consumeIntentionalClose(_ tabHandle: ri_handle) -> Bool {
		intentionalClosingTracker.remove(tabHandle)
	}

	func isIntentionalClosing(_ tabHandle: ri_handle) -> Bool {
		intentionalClosingTracker.contains(tabHandle)
	}

	func navigationVersion(for tabHandle: ri_handle) -> EngineTabNavigationVersion {
		navigationVersionsByTab[tabHandle] ?? EngineTabNavigationVersion()
	}

	@discardableResult
	func recordNavigationAdvance(for tabHandle: ri_handle, documentEpoch: UInt64? = nil) -> EngineTabNavigationVersion {
		var version = navigationVersionsByTab[tabHandle] ?? EngineTabNavigationVersion()
		version.navigationGeneration &+= 1
		if let documentEpoch, documentEpoch != 0 { version.documentEpoch = documentEpoch }
		navigationVersionsByTab[tabHandle] = version
		return version
	}

	func removeNavigationVersion(for tabHandle: ri_handle) {
		navigationVersionsByTab.removeValue(forKey: tabHandle)
	}

	@discardableResult
	func allocateOmnibarRequestID(forSession session: ri_handle) -> UInt64 {
		var state = omnibarGenerationsBySession[session] ?? EngineOmnibarGenerationState()
		state.latestRequestID &+= 1
		state.latestGeneration = 0
		omnibarGenerationsBySession[session] = state
		return state.latestRequestID
	}

	func acceptOmnibarSnapshot(session: ri_handle, requestID: UInt64, generation: UInt64) -> Bool {
		guard var state = omnibarGenerationsBySession[session],
		      state.latestRequestID == requestID,
		      generation >= state.latestGeneration else {
			return false
		}
		state.latestGeneration = generation
		omnibarGenerationsBySession[session] = state
		return true
	}

	func removeOmnibarSession(_ session: ri_handle) {
		omnibarGenerationsBySession.removeValue(forKey: session)
	}

	// MARK: - Window Host Forwarding

	func registerWindow(profile: ri_handle, nativeWindow: NSWindow?) -> (handle: ri_handle, status: ri_status) {
		sdkBridge.registerWindow(profile: profile, nativeWindow: nativeWindow)
	}

	@discardableResult
	func unregisterWindow(_ windowHandle: ri_handle) -> ri_status {
		sdkBridge.unregisterWindow(windowHandle)
	}

	@discardableResult
	func setWindowActive(_ windowHandle: ri_handle, active: Bool) -> ri_status {
		sdkBridge.setWindowActive(windowHandle, active: active)
	}

	@discardableResult
	func syncWindowTabs(_ windowHandle: ri_handle, tabs: [ri_handle], activeTab: ri_handle) -> ri_status {
		sdkBridge.syncWindowTabs(windowHandle, tabs: tabs, activeTab: activeTab)
	}
}
