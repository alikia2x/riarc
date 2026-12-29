import AppKit
import Foundation

/// Reusable, test-isolated C ABI v2 SDK mock host for macOS client tests.
///
/// C function pointers inside `ri_api_v2` cannot capture Swift instance state
/// directly. `TestSDKHost` bridges those trampolines to an instance scoped by
/// `withAPI(_:)` (restoring any prior active host on exit) so each test owns
/// isolated handles, recorded calls, and event delivery without sharing global
/// mutable mock enums.
final class TestSDKHost {
	final class StubWebView: NSView {
		private(set) var removeFromSuperviewCount = 0

		override func removeFromSuperview() {
			removeFromSuperviewCount += 1
			super.removeFromSuperview()
		}
	}

	struct OpenedProfile: Equatable {
		let key: String
		let handle: ri_handle
	}

	struct CreatedTab: Equatable {
		let profile: ri_handle
		let url: String
		let handle: ri_handle
	}

	struct NavigationCall: Equatable {
		let tab: ri_handle
		let url: String
	}

	struct ReloadCall: Equatable {
		let tab: ri_handle
		let ignoreCache: Bool
	}

	struct VisibilityCall: Equatable {
		let tab: ri_handle
		let visible: Bool
	}

	struct DevToolsAttachCall: Equatable {
		let tab: ri_handle
		let parentViewID: ObjectIdentifier?
	}

	struct EditCommandCall: Equatable {
		let tab: ri_handle
		let command: String
	}

	struct WindowSyncCall: Equatable {
		let window: ri_handle
		let tabs: [ri_handle]
		let activeTab: ri_handle
	}

	struct WindowActiveCall: Equatable {
		let window: ri_handle
		let active: Bool
	}

	struct OmnibarQueryCall: Equatable {
		let session: ri_handle
		let requestID: UInt64
		let text: String
		let cursorUTF8: Int
		let activeTab: ri_handle
	}

	struct FaviconQueryCall: Equatable {
		let session: ri_handle
		let requestID: UInt64
		let pageURL: String
	}

	struct HistoryQueryCall: Equatable {
		let session: ri_handle
		let requestID: UInt64
		let query: String
		let endTimeUs: Int64
		let maxCount: UInt32
	}

	struct NavigationPolicyResponse: Equatable {
		let requestID: UInt64
		let decision: ri_navigation_policy_decision
	}

	struct JsDialogResponse: Equatable {
		let requestID: UInt64
		let accept: Bool
		let promptText: String?
	}

	struct AuthResponse: Equatable {
		let requestID: UInt64
		let accept: Bool
		let username: String?
	}

	struct PermissionResponse: Equatable {
		let requestID: UInt64
		let decision: ri_permission_decision
	}

	struct ExtensionPromptResponse: Equatable {
		let requestID: UInt64
		let decision: ri_extension_prompt_decision
	}

	struct PendingImportCallback {
		let profile: ri_handle
		let requestID: UInt64
		let callback: ri_import_callback
		let context: UnsafeMutableRawPointer?
	}

	static let defaultCapabilities: UInt64 =
		UInt64(RI_CAP_NATIVE_VIEW)
		| UInt64(RI_CAP_PERSISTENT_PROFILES)
		| UInt64(RI_CAP_FAVICON)
		| UInt64(RI_CAP_HISTORY)
		| UInt64(RI_CAP_PERMISSIONS)
		| UInt64(RI_CAP_SECURITY_INFO)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_CAPTURE_RESIZE)
		| UInt64(RI_CAP_DEVTOOLS_HOSTING)
		| UInt64(RI_CAP_PERMISSION_DISMISS)
		| UInt64(RI_CAP_DOCK_MENU)
		| UInt64(RI_CAP_WINDOW_HOST)
		| SDKBridge.capabilityNavigationLifecycle
		| SDKBridge.capabilityEditableState

	private static var activeHost: TestSDKHost?

	static var current: TestSDKHost? { activeHost }

	var capabilities: UInt64
	var failNextTabClose = false
	var allowBusyProfileClose = false
	var editableByTab: [ri_handle: Bool] = [:]

	private(set) var nextHandle: ri_handle
	private(set) var eventCallback: ri_event_callback?
	private(set) var eventContext: UnsafeMutableRawPointer?
	private(set) var dockMenuCallback: ri_dock_menu_callback?
	private(set) var dockMenuContext: UnsafeMutableRawPointer?

	private(set) var openProfiles: Set<ri_handle> = []
	private(set) var openedProfiles: [OpenedProfile] = []
	private(set) var closedProfiles: [ri_handle] = []
	private(set) var deletedProfileKeys: [String] = []

	private(set) var liveTabs: Set<ri_handle> = []
	private(set) var tabProfiles: [ri_handle: ri_handle] = [:]
	private(set) var viewsByTab: [ri_handle: StubWebView] = [:]
	private(set) var attachedTabs: Set<ri_handle> = []
	private(set) var createdTabs: [CreatedTab] = []
	private(set) var closedTabs: [ri_handle] = []
	private(set) var attachCalls: [ri_handle] = []
	private(set) var detachCalls: [ri_handle] = []
	private(set) var visibilityCalls: [VisibilityCall] = []
	private(set) var focusedTabs: [ri_handle] = []
	private(set) var resignedFocusTabs: [ri_handle] = []
	private(set) var navigatedCalls: [NavigationCall] = []
	private(set) var reloadedCalls: [ReloadCall] = []
	private(set) var stoppedTabs: [ri_handle] = []
	private(set) var backTabs: [ri_handle] = []
	private(set) var forwardTabs: [ri_handle] = []
	private(set) var mutedTabs: Set<ri_handle> = []
	private(set) var zoomByTab: [ri_handle: Double] = [:]
	private(set) var editCommands: [EditCommandCall] = []
	private(set) var exitedFullscreenTabs: [ri_handle] = []
	private(set) var devtoolsAttachCalls: [DevToolsAttachCall] = []
	private(set) var devtoolsVisibilityCalls: [VisibilityCall] = []
	private(set) var devtoolsClosedTabs: [ri_handle] = []
	private(set) var quitRequestCount = 0

	private(set) var windowProfiles: [ri_handle: ri_handle] = [:]
	private(set) var registeredWindows: [(profile: ri_handle, window: ri_handle)] = []
	private(set) var unregisteredWindows: [ri_handle] = []
	private(set) var windowActiveCalls: [WindowActiveCall] = []
	private(set) var windowSyncCalls: [WindowSyncCall] = []

	private(set) var omnibarProfiles: [ri_handle: ri_handle] = [:]
	private(set) var omnibarCallbacks: [ri_handle: (ri_omnibar_callback, UnsafeMutableRawPointer?)] = [:]
	private(set) var omnibarQueries: [OmnibarQueryCall] = []
	private(set) var faviconProfiles: [ri_handle: ri_handle] = [:]
	private(set) var faviconCallbacks: [ri_handle: (ri_favicon_callback, UnsafeMutableRawPointer?)] = [:]
	private(set) var faviconQueries: [FaviconQueryCall] = []
	private(set) var historyProfiles: [ri_handle: ri_handle] = [:]
	private(set) var historyCallbacks: [ri_handle: (ri_history_callback, UnsafeMutableRawPointer?)] = [:]
	private(set) var historyQueries: [HistoryQueryCall] = []

	private(set) var navigationPolicyResponses: [NavigationPolicyResponse] = []
	private(set) var jsDialogResponses: [JsDialogResponse] = []
	private(set) var authResponses: [AuthResponse] = []
	private(set) var permissionResponses: [PermissionResponse] = []
	private(set) var extensionPromptResponses: [ExtensionPromptResponse] = []
	private(set) var pendingImportCallbacks: [PendingImportCallback] = []

	init(capabilities: UInt64 = TestSDKHost.defaultCapabilities, initialHandle: ri_handle = 100) {
		self.capabilities = capabilities
		self.nextHandle = initialHandle
	}

	deinit {
		if Self.activeHost === self {
			Self.activeHost = nil
		}
	}

	func resetRecordedCalls() {
		openedProfiles.removeAll()
		closedProfiles.removeAll()
		deletedProfileKeys.removeAll()
		createdTabs.removeAll()
		closedTabs.removeAll()
		attachCalls.removeAll()
		detachCalls.removeAll()
		visibilityCalls.removeAll()
		focusedTabs.removeAll()
		resignedFocusTabs.removeAll()
		navigatedCalls.removeAll()
		reloadedCalls.removeAll()
		stoppedTabs.removeAll()
		backTabs.removeAll()
		forwardTabs.removeAll()
		editCommands.removeAll()
		exitedFullscreenTabs.removeAll()
		devtoolsAttachCalls.removeAll()
		devtoolsVisibilityCalls.removeAll()
		devtoolsClosedTabs.removeAll()
		quitRequestCount = 0
		registeredWindows.removeAll()
		unregisteredWindows.removeAll()
		windowActiveCalls.removeAll()
		windowSyncCalls.removeAll()
		omnibarQueries.removeAll()
		faviconQueries.removeAll()
		historyQueries.removeAll()
		navigationPolicyResponses.removeAll()
		jsDialogResponses.removeAll()
		authResponses.removeAll()
		permissionResponses.removeAll()
		extensionPromptResponses.removeAll()
		pendingImportCallbacks.removeAll()
	}

	/// Runs `body` with this host installed as the active C-trampoline target,
	/// restoring any previously active host when `body` returns or throws.
	@discardableResult
	func withAPI<R>(
		customize: ((inout ri_api_v2) -> Void)? = nil,
		_ body: (UnsafePointer<ri_api_v2>) throws -> R
	) rethrows -> R {
		let previous = Self.activeHost
		Self.activeHost = self
		defer {
			Self.activeHost = previous
		}
		var api = makeAPI()
		customize?(&api)
		return try withUnsafePointer(to: &api) { pointer in
			try body(pointer)
		}
	}

	private func allocateHandle() -> ri_handle {
		let handle = nextHandle
		nextHandle += 1
		return handle
	}

	private static func requireActiveHost() -> TestSDKHost {
		guard let host = activeHost else {
			preconditionFailure("TestSDKHost C trampoline invoked outside withAPI(_:)")
		}
		return host
	}

	// MARK: - Event Emission

	func emitEvent(_ configure: (inout ri_event) -> Void) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.code = Int32(RI_OK.rawValue)
		configure(&event)
		withUnsafePointer(to: &event) { pointer in
			eventCallback?(eventContext, pointer)
		}
	}

	func emit(
		_ type: ri_event_type,
		profile: ri_handle = 0,
		tab: ri_handle = 0,
		relatedTab: ri_handle = 0,
		code: Int32 = Int32(RI_OK.rawValue),
		requestID: UInt64 = 0,
		url: String? = nil,
		text: String? = nil,
		booleanFlag: Bool = false
	) {
		withOptionalCString(url) { cURL in
			withOptionalCString(text) { cText in
				emitEvent { event in
					event.type = type
					event.profile = profile
					event.tab = tab
					event.related_tab = relatedTab
					event.code = code
					event.request_id = requestID
					event.url = cURL
					event.text = cText
					event.boolean_flag = booleanFlag ? 1 : 0
				}
			}
		}
	}

	func emitProfileReady(_ profile: ri_handle) {
		emit(RI_PROFILE_READY, profile: profile)
	}

	@discardableResult
	func emitPopupCreated(
		profile: ri_handle,
		sourceTab: ri_handle = 0,
		url: String = "https://example.com/",
		inBackground: Bool = false
	) -> ri_handle {
		let handle = allocateHandle()
		liveTabs.insert(handle)
		tabProfiles[handle] = profile
		let view = StubWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
		view.autoresizingMask = [.width, .height]
		viewsByTab[handle] = view
		emit(
			RI_POPUP_CREATED,
			profile: profile,
			tab: sourceTab,
			relatedTab: handle,
			url: url,
			booleanFlag: inBackground
		)
		return handle
	}

	func emitNavigationCommitted(
		profile: ri_handle,
		tab: ri_handle,
		url: String,
		documentEpoch: UInt64 = 1,
		isSameDocument: Bool = false,
		isErrorPage: Bool = false,
		netErrorCode: Int32 = 0
	) {
		url.withCString { cURL in
			var nav = ri_navigation_data()
			nav.struct_size = UInt32(MemoryLayout<ri_navigation_data>.size)
			nav.document_epoch = documentEpoch
			nav.is_same_document = isSameDocument ? 1 : 0
			nav.is_error_page = isErrorPage ? 1 : 0
			nav.net_error_code = netErrorCode
			withUnsafePointer(to: &nav) { navPtr in
				emitEvent { event in
					event.type = RI_NAVIGATION_COMMITTED
					event.profile = profile
					event.tab = tab
					event.url = cURL
					event.navigation = navPtr
				}
			}
		}
	}

	func emitTitleChanged(profile: ri_handle, tab: ri_handle, title: String) {
		emit(RI_TITLE_CHANGED, profile: profile, tab: tab, text: title)
	}

	func emitFaviconChanged(
		profile: ri_handle,
		tab: ri_handle,
		pngData: Data,
		iconURL: String? = nil,
		pageURL: String? = nil
	) {
		pngData.withUnsafeBytes { bytes in
			withOptionalCString(iconURL) { cIconURL in
				withOptionalCString(pageURL) { cPageURL in
					emitEvent { event in
						event.type = RI_FAVICON_CHANGED
						event.profile = profile
						event.tab = tab
						event.url = cIconURL
						event.page_url = cPageURL
						event.favicon_png = bytes.bindMemory(to: UInt8.self).baseAddress
						event.favicon_png_size = bytes.count
					}
				}
			}
		}
	}

	private func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
		if let string {
			return string.withCString { body($0) }
		}
		return body(nil)
	}

	// MARK: - C ABI Table

	func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			let host = TestSDKHost.requireActiveHost()
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.capabilities = host.capabilities
			return RI_OK
		}
		api.set_event_callback = { callback, context in
			let host = TestSDKHost.requireActiveHost()
			host.eventCallback = callback
			host.eventContext = context
			return RI_OK
		}
		api.request_quit = {
			let host = TestSDKHost.requireActiveHost()
			host.quitRequestCount += 1
			return RI_OK
		}
		api.set_dock_menu_callback = { callback, context in
			let host = TestSDKHost.requireActiveHost()
			host.dockMenuCallback = callback
			host.dockMenuContext = context
			return RI_OK
		}

		// Profiles
		api.profile_open = { keyPtr, outProfile in
			let host = TestSDKHost.requireActiveHost()
			let key = keyPtr.map { String(cString: $0) } ?? ""
			let handle = host.allocateHandle()
			host.openProfiles.insert(handle)
			host.openedProfiles.append(OpenedProfile(key: key, handle: handle))
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.openProfiles.contains(handle) else { return RI_INVALID_HANDLE }
			if !host.allowBusyProfileClose {
				let hasActiveResources =
					host.tabProfiles.values.contains(handle)
					|| host.windowProfiles.values.contains(handle)
					|| host.omnibarProfiles.values.contains(handle)
					|| host.faviconProfiles.values.contains(handle)
					|| host.historyProfiles.values.contains(handle)
				if hasActiveResources {
					return RI_BUSY
				}
			}
			host.openProfiles.remove(handle)
			host.closedProfiles.append(handle)
			return RI_OK
		}
		api.profile_delete_data = { keyPtr in
			guard let keyPtr else { return RI_INVALID_ARGUMENT }
			let host = TestSDKHost.requireActiveHost()
			host.deletedProfileKeys.append(String(cString: keyPtr))
			return RI_OK
		}

		// Tabs and view lifecycle
		api.tab_create = { profile, urlPtr, outTab in
			let host = TestSDKHost.requireActiveHost()
			let url = urlPtr.map { String(cString: $0) } ?? ""
			let handle = host.allocateHandle()
			host.liveTabs.insert(handle)
			host.tabProfiles[handle] = profile
			let view = StubWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
			view.autoresizingMask = [.width, .height]
			host.viewsByTab[handle] = view
			host.createdTabs.append(CreatedTab(profile: profile, url: url, handle: handle))
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			if host.failNextTabClose {
				host.failNextTabClose = false
				return RI_FAILED
			}
			host.liveTabs.remove(handle)
			host.tabProfiles.removeValue(forKey: handle)
			host.attachedTabs.remove(handle)
			host.viewsByTab[handle]?.removeFromSuperview()
			host.viewsByTab.removeValue(forKey: handle)
			host.mutedTabs.remove(handle)
			host.zoomByTab.removeValue(forKey: handle)
			host.editableByTab.removeValue(forKey: handle)
			host.closedTabs.append(handle)
			return RI_OK
		}
		api.tab_attach = { handle, parentPtr in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.attachCalls.append(handle)
			host.attachedTabs.insert(handle)
			if let parentPtr, let view = host.viewsByTab[handle] {
				let container = Unmanaged<NSView>.fromOpaque(parentPtr).takeUnretainedValue()
				if view.superview !== container {
					view.removeFromSuperview()
					view.frame = container.bounds
					container.addSubview(view)
				} else {
					if view.frame != container.bounds {
						view.frame = container.bounds
					}
					container.addSubview(view, positioned: .above, relativeTo: nil)
				}
				view.isHidden = false
			}
			return RI_OK
		}
		api.tab_detach = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.detachCalls.append(handle)
			host.attachedTabs.remove(handle)
			host.viewsByTab[handle]?.removeFromSuperview()
			return RI_OK
		}
		api.tab_set_visible = { handle, visible in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			let isVisible = visible != 0
			host.visibilityCalls.append(VisibilityCall(tab: handle, visible: isVisible))
			host.viewsByTab[handle]?.isHidden = !isVisible
			return RI_OK
		}
		api.tab_focus = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.focusedTabs.append(handle)
			return RI_OK
		}
		api.tab_resign_focus = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.resignedFocusTabs.append(handle)
			return RI_OK
		}

		// Navigation and commands
		api.tab_navigate = { handle, urlPtr in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			let url = urlPtr.map { String(cString: $0) } ?? ""
			host.navigatedCalls.append(NavigationCall(tab: handle, url: url))
			return RI_OK
		}
		api.tab_reload = { handle, ignoreCache in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.reloadedCalls.append(ReloadCall(tab: handle, ignoreCache: ignoreCache != 0))
			return RI_OK
		}
		api.tab_stop = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.stoppedTabs.append(handle)
			return RI_OK
		}
		api.tab_back = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.backTabs.append(handle)
			return RI_OK
		}
		api.tab_forward = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.forwardTabs.append(handle)
			return RI_OK
		}
		api.tab_set_muted = { handle, muted in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			if muted != 0 {
				host.mutedTabs.insert(handle)
			} else {
				host.mutedTabs.remove(handle)
			}
			return RI_OK
		}
		api.tab_is_muted = { handle, outMuted in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			outMuted?.pointee = host.mutedTabs.contains(handle) ? 1 : 0
			return RI_OK
		}
		api.tab_set_zoom = { handle, factor in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.zoomByTab[handle] = factor
			return RI_OK
		}
		api.tab_get_zoom = { handle, outFactor in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			outFactor?.pointee = host.zoomByTab[handle] ?? 1.0
			return RI_OK
		}
		api.tab_execute_edit_command = { handle, commandPtr in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle), let commandPtr else { return RI_INVALID_HANDLE }
			host.editCommands.append(EditCommandCall(tab: handle, command: String(cString: commandPtr)))
			return RI_OK
		}
		api.tab_exit_fullscreen = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.exitedFullscreenTabs.append(handle)
			return RI_OK
		}
		api.tab_get_devtools_state = { handle, outState in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle), let outState else { return RI_INVALID_HANDLE }
			outState.pointee.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
			return RI_OK
		}
		api.tab_attach_devtools = { handle, parentPtr in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			let viewID = parentPtr.map { ObjectIdentifier(Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue()) }
			host.devtoolsAttachCalls.append(DevToolsAttachCall(tab: handle, parentViewID: viewID))
			return RI_OK
		}
		api.tab_set_devtools_visible = { handle, visible in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.devtoolsVisibilityCalls.append(VisibilityCall(tab: handle, visible: visible != 0))
			return RI_OK
		}
		api.tab_focus_devtools = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			return RI_OK
		}
		api.tab_devtools_set_dock_side = { handle, _ in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			return RI_OK
		}
		api.tab_devtools_execute_edit_command = { handle, _ in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			return RI_OK
		}
		api.tab_close_devtools = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.devtoolsClosedTabs.append(handle)
			return RI_OK
		}
		api.tab_is_focused_element_editable = { handle, outEditable in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			outEditable?.pointee = (host.editableByTab[handle] == true) ? 1 : 0
			return RI_OK
		}

		// Headless window host
		api.window_register = { profile, _, outWindow in
			let host = TestSDKHost.requireActiveHost()
			guard host.openProfiles.contains(profile) else { return RI_INVALID_HANDLE }
			let handle = host.allocateHandle()
			host.windowProfiles[handle] = profile
			host.registeredWindows.append((profile: profile, window: handle))
			outWindow?.pointee = handle
			return RI_OK
		}
		api.window_unregister = { window in
			let host = TestSDKHost.requireActiveHost()
			guard host.windowProfiles.removeValue(forKey: window) != nil else { return RI_INVALID_HANDLE }
			host.unregisteredWindows.append(window)
			return RI_OK
		}
		api.window_set_active = { window, active in
			let host = TestSDKHost.requireActiveHost()
			guard host.windowProfiles[window] != nil else { return RI_INVALID_HANDLE }
			host.windowActiveCalls.append(WindowActiveCall(window: window, active: active != 0))
			return RI_OK
		}
		api.window_sync_tabs = { window, tabsPtr, tabCount, activeTab in
			let host = TestSDKHost.requireActiveHost()
			guard host.windowProfiles[window] != nil else { return RI_INVALID_HANDLE }
			var tabs: [ri_handle] = []
			if let tabsPtr, tabCount > 0 {
				tabs = Array(UnsafeBufferPointer(start: tabsPtr, count: tabCount))
			}
			host.windowSyncCalls.append(WindowSyncCall(window: window, tabs: tabs, activeTab: activeTab))
			return RI_OK
		}

		// Omnibar, favicon, and history sessions
		api.omnibar_open = { profile, cb, ctx, outSession in
			let host = TestSDKHost.requireActiveHost()
			let handle = host.allocateHandle()
			host.omnibarProfiles[handle] = profile
			if let cb {
				host.omnibarCallbacks[handle] = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { session in
			let host = TestSDKHost.requireActiveHost()
			host.omnibarProfiles.removeValue(forKey: session)
			host.omnibarCallbacks.removeValue(forKey: session)
			return RI_OK
		}
		api.omnibar_query = { session, requestID, textPtr, cursorUTF8, activeTab in
			let host = TestSDKHost.requireActiveHost()
			let text = textPtr.map { String(cString: $0) } ?? ""
			host.omnibarQueries.append(OmnibarQueryCall(
				session: session,
				requestID: requestID,
				text: text,
				cursorUTF8: cursorUTF8,
				activeTab: activeTab
			))
			return RI_OK
		}
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_accept = { session, _, _, targetTab, outTab in
			let host = TestSDKHost.requireActiveHost()
			if targetTab == 0 {
				let handle = host.allocateHandle()
				host.liveTabs.insert(handle)
				if let profile = host.omnibarProfiles[session] {
					host.tabProfiles[handle] = profile
				}
				let view = StubWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
				view.autoresizingMask = [.width, .height]
				host.viewsByTab[handle] = view
				outTab?.pointee = handle
			} else {
				outTab?.pointee = targetTab
			}
			return RI_OK
		}
		api.favicon_open = { profile, cb, ctx, outSession in
			let host = TestSDKHost.requireActiveHost()
			let handle = host.allocateHandle()
			host.faviconProfiles[handle] = profile
			if let cb {
				host.faviconCallbacks[handle] = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { session in
			let host = TestSDKHost.requireActiveHost()
			host.faviconProfiles.removeValue(forKey: session)
			host.faviconCallbacks.removeValue(forKey: session)
			return RI_OK
		}
		api.favicon_query = { session, requestID, pageURLPtr in
			let host = TestSDKHost.requireActiveHost()
			let pageURL = pageURLPtr.map { String(cString: $0) } ?? ""
			host.faviconQueries.append(FaviconQueryCall(session: session, requestID: requestID, pageURL: pageURL))
			return RI_OK
		}
		api.favicon_cancel = { _ in RI_OK }
		api.history_open = { profile, cb, ctx, outSession in
			let host = TestSDKHost.requireActiveHost()
			let handle = host.allocateHandle()
			host.historyProfiles[handle] = profile
			if let cb {
				host.historyCallbacks[handle] = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.history_close = { session in
			let host = TestSDKHost.requireActiveHost()
			host.historyProfiles.removeValue(forKey: session)
			host.historyCallbacks.removeValue(forKey: session)
			return RI_OK
		}
		api.history_query = { session, requestID, queryPtr, endTimeUs, maxCount in
			let host = TestSDKHost.requireActiveHost()
			let query = queryPtr.map { String(cString: $0) } ?? ""
			host.historyQueries.append(HistoryQueryCall(
				session: session,
				requestID: requestID,
				query: query,
				endTimeUs: endTimeUs,
				maxCount: maxCount
			))
			return RI_OK
		}
		api.history_cancel = { _ in RI_OK }

		// Domain helper
		api.url_same_registrable_domain = { urlAPtr, urlBPtr, outSame in
			guard let urlAPtr, let urlBPtr, let outSame,
			      let hostA = URLComponents(string: String(cString: urlAPtr))?.host?.lowercased(),
			      let hostB = URLComponents(string: String(cString: urlBPtr))?.host?.lowercased(),
			      !hostA.isEmpty, !hostB.isEmpty else {
				return RI_INVALID_ARGUMENT
			}
			let registrable: (String) -> String = { host in
				let parts = host.split(separator: ".")
				return parts.count >= 2 ? parts.suffix(2).joined(separator: ".") : host
			}
			outSame.pointee = registrable(hostA) == registrable(hostB) ? 1 : 0
			return RI_OK
		}

		// Request response & import callbacks
		api.tab_respond_navigation_policy = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			host.navigationPolicyResponses.append(NavigationPolicyResponse(requestID: requestID, decision: decision))
			return RI_OK
		}
		api.tab_respond_js_dialog = { requestID, accept, promptPtr in
			let host = TestSDKHost.requireActiveHost()
			let prompt = promptPtr.map { String(cString: $0) }
			host.jsDialogResponses.append(JsDialogResponse(requestID: requestID, accept: accept != 0, promptText: prompt))
			return RI_OK
		}
		api.tab_respond_auth = { requestID, accept, userPtr, _ in
			let host = TestSDKHost.requireActiveHost()
			let username = userPtr.map { String(cString: $0) }
			host.authResponses.append(AuthResponse(requestID: requestID, accept: accept != 0, username: username))
			return RI_OK
		}
		api.tab_respond_permission = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			host.permissionResponses.append(PermissionResponse(requestID: requestID, decision: decision))
			return RI_OK
		}
		api.extension_respond_prompt = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			host.extensionPromptResponses.append(ExtensionPromptResponse(requestID: requestID, decision: decision))
			return RI_OK
		}
		api.tab_save_page = { tab, _, _, _ in
			let host = TestSDKHost.requireActiveHost()
			return host.liveTabs.contains(tab) ? RI_OK : RI_INVALID_HANDLE
		}
		api.profile_import_history = { profile, requestID, _, _, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let cb {
				host.pendingImportCallbacks.append(
					PendingImportCallback(profile: profile, requestID: requestID, callback: cb, context: ctx)
				)
			}
			return RI_OK
		}

		return api
	}
}
