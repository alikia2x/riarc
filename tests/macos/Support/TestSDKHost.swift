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

	// MARK: - Recorded Call & State Types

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

	struct FindCall: Equatable {
		let tab: ri_handle
		let query: String
		let forward: Bool
		let matchCase: Bool
		let findNext: Bool
	}

	struct StopFindCall: Equatable {
		let tab: ri_handle
		let clearSelection: Bool
	}

	struct ShowDevToolsCall: Equatable {
		let tab: ri_handle
		let detached: Bool
	}

	struct InspectElementCall: Equatable {
		let tab: ri_handle
		let x: Int32
		let y: Int32
	}

	struct EvaluateJavaScriptCall: Equatable {
		let tab: ri_handle
		let requestID: UInt64
		let script: String
	}

	struct ContextMenuExecuteCall: Equatable {
		let tab: ri_handle
		let requestID: UInt64
		let action: ri_context_menu_action
		let dynamicCommandID: Int32
	}

	struct ContextMenuDismissCall: Equatable {
		let tab: ri_handle
		let requestID: UInt64
	}

	struct DevToolsActionCall: Equatable {
		let tab: ri_handle
		let action: ri_devtools_action
	}

	struct DevToolsAttachCall: Equatable {
		let tab: ri_handle
		let parentViewID: ObjectIdentifier?
	}

	struct DevToolsDockSideCall: Equatable {
		let tab: ri_handle
		let dockSide: ri_devtools_dock_side
	}

	struct CapturePageCall: Equatable {
		let tab: ri_handle
		let requestID: UInt64
		let mode: ri_capture_mode
		let clipX: Double
		let clipY: Double
		let clipWidth: Double
		let clipHeight: Double
		let portraitWidth: Int32
		let portraitHeight: Int32
		let deviceScaleFactor: Double
		let targetPixelWidth: Int32
		let targetPixelHeight: Int32
	}

	struct PendingCaptureCallback {
		let tab: ri_handle
		let requestID: UInt64
		let callback: ri_capture_callback
		let context: UnsafeMutableRawPointer?
	}

	struct CancelCaptureCall: Equatable {
		let tab: ri_handle
		let requestID: UInt64
	}

	struct NavigationIndexCall: Equatable {
		let tab: ri_handle
		let index: Int32
	}

	struct EditCommandCall: Equatable {
		let tab: ri_handle
		let command: String
	}

	struct SitePermissionKey: Hashable {
		let profile: ri_handle
		let origin: String
		let typeRawValue: UInt32

		var type: ri_permission_type {
			ri_permission_type(rawValue: typeRawValue)
		}

		init(profile: ri_handle, origin: String, type: ri_permission_type) {
			self.profile = profile
			self.origin = origin
			self.typeRawValue = type.rawValue
		}
	}

	struct SitePermissionQueryCall: Equatable {
		let profile: ri_handle
		let origin: String
		let type: ri_permission_type
	}

	struct SitePermissionSetCall: Equatable {
		let profile: ri_handle
		let origin: String
		let type: ri_permission_type
		let setting: ri_site_permission_setting
	}

	struct ProfileOriginCall: Equatable {
		let profile: ri_handle
		let origin: String
	}

	struct DeleteHistoryURLCall: Equatable {
		let profile: ri_handle
		let url: String
	}

	struct DownloadPrefs: Equatable {
		var directory: String
		var promptForDownload: Bool
	}

	struct SetDownloadPrefsCall: Equatable {
		let profile: ri_handle
		let downloadDir: String?
		let promptForDownload: Int32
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

	struct ListExtensionsCall: Equatable {
		let profile: ri_handle
		let tab: ri_handle
	}

	struct SetExtensionPinnedCall: Equatable {
		let profile: ri_handle
		let extensionID: String
		let pinned: Bool
	}

	struct MovePinnedExtensionCall: Equatable {
		let profile: ri_handle
		let extensionID: String
		let targetIndex: Int
	}

	struct SetExtensionEnabledCall: Equatable {
		let profile: ri_handle
		let extensionID: String
		let enabled: Bool
	}

	struct UninstallExtensionCall: Equatable {
		let profile: ri_handle
		let extensionID: String
		let showPrompt: Bool
	}

	struct InstallExtensionPathCall: Equatable {
		let profile: ri_handle
		let path: String
	}

	struct InvokeExtensionActionCall: Equatable {
		let tab: ri_handle
		let extensionID: String
	}

	struct ExtensionPopupAttachCall: Equatable {
		let popup: ri_handle
		let parentViewID: ObjectIdentifier?
	}

	struct QueryExtensionActionMenuCall: Equatable {
		let tab: ri_handle
		let extensionID: String
	}

	struct ExtensionActionMenuExecuteCall: Equatable {
		let requestID: UInt64
		let commandID: Int32
	}

	struct DispatchExtensionCommandCall: Equatable {
		let profile: ri_handle
		let window: ri_handle
		let extensionID: String
		let commandName: String
	}

	struct DispatchExtensionAcceleratorCall: Equatable {
		let profile: ri_handle
		let window: ri_handle
		let keyCode: Int32
		let modifiers: UInt32
	}

	enum ImportBatchKind: Equatable, Hashable {
		case history
		case favicons
		case extensions
		case passwords
		case cookies
		case searchEngines
		case autofill
	}

	struct ImportBatchCall: Equatable {
		let kind: ImportBatchKind
		let profile: ri_handle
		let requestID: UInt64
		let itemCount: Int
		let secondaryItemCount: Int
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

	struct DispatchBeforeUnloadCall: Equatable {
		let tab: ri_handle
		let autoCancel: Bool
	}

	struct ColorChooserResponse: Equatable {
		let requestID: UInt64
		let accept: Bool
		let r: UInt8
		let g: UInt8
		let b: UInt8
		let a: UInt8
	}

	struct SavePageCall: Equatable {
		let tab: ri_handle
		let mainFilePath: String
		let resourcesDir: String?
		let saveType: ri_save_page_type
	}

	struct PasswordPromptResponse: Equatable {
		let requestID: UInt64
		let decision: ri_password_prompt_decision
		let editedUsername: String?
	}

	struct AutofillPromptResponse: Equatable {
		let requestID: UInt64
		let decision: ri_autofill_prompt_decision
	}

	struct PendingImportCallback {
		let profile: ri_handle
		let requestID: UInt64
		let callback: ri_import_callback
		let context: UnsafeMutableRawPointer?
	}

	// MARK: - Capability Bitmasks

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
		| UInt64(RI_CAP_OMNIBAR_METADATA)
		| UInt64(RI_CAP_DOCK_MENU)
		| UInt64(RI_CAP_WINDOW_HOST)
		| SDKBridge.capabilityNavigationLifecycle
		| SDKBridge.capabilityEditableState

	static let allCapabilities: UInt64 =
		EngineCapabilities.nativeView
		| EngineCapabilities.persistentProfiles
		| EngineCapabilities.navigation
		| EngineCapabilities.javaScript
		| EngineCapabilities.popupContents
		| EngineCapabilities.applicationEvents
		| EngineCapabilities.favicon
		| EngineCapabilities.audioMonitor
		| EngineCapabilities.muting
		| EngineCapabilities.findInPage
		| EngineCapabilities.downloads
		| EngineCapabilities.permissions
		| EngineCapabilities.contextMenu
		| EngineCapabilities.devTools
		| EngineCapabilities.zoom
		| EngineCapabilities.navigationPolicy
		| EngineCapabilities.siteData
		| EngineCapabilities.history
		| EngineCapabilities.hangMonitor
		| EngineCapabilities.publicSuffix
		| EngineCapabilities.devToolsPanels
		| EngineCapabilities.pageCapture
		| EngineCapabilities.securityInfo
		| EngineCapabilities.navigationStack
		| EngineCapabilities.devToolsHosting
		| EngineCapabilities.permissionDismiss
		| EngineCapabilities.themeColor
		| EngineCapabilities.omnibarMetadata
		| EngineCapabilities.captureResize
		| EngineCapabilities.dockMenu
		| EngineCapabilities.windowHost
		| EngineCapabilities.navigationLifecycle
		| EngineCapabilities.editableState
		| EngineCapabilities.extensions
		| EngineCapabilities.extensionCommands
		| EngineCapabilities.extensionOmnibox
		| EngineCapabilities.unlimitedHistory
		| EngineCapabilities.browserImport
		| EngineCapabilities.httpAuth
		| EngineCapabilities.jsDialogs
		| EngineCapabilities.colorChooser
		| EngineCapabilities.pictureInPicture
		| EngineCapabilities.savePage
		| EngineCapabilities.downloadPrefs
		| EngineCapabilities.passwordPrompts
		| EngineCapabilities.autofillPrompts

	private static var activeHost: TestSDKHost?

	static var current: TestSDKHost? { activeHost }

	// MARK: - Configurable Host State

	var capabilities: UInt64
	var failNextTabClose = false
	var allowBusyProfileClose = false
	var autoCompleteImports = false
	var defaultAcceleratorHandled = false
	var editableByTab: [ri_handle: Bool] = [:]
	var devToolsOpenTabs: Set<ri_handle> = []
	var devToolsStateByTab: [ri_handle: ri_devtools_state] = [:]
	var securityInfoByTab: [ri_handle: SDKSecurityInfo] = [:]
	var navigationStackByTab: [ri_handle: SDKNavigationStack] = [:]
	var themeColorByTab: [ri_handle: ri_theme_color] = [:]
	var sitePermissions: [SitePermissionKey: ri_site_permission_setting] = [:]
	var defaultDownloadPrefs = DownloadPrefs(directory: "", promptForDownload: false)
	var downloadPrefsByProfile: [ri_handle: DownloadPrefs] = [:]
	var extensionsByProfile: [ri_handle: [SDKExtensionInfo]] = [:]
	var extensionActionMenus: [String: SDKExtensionActionMenuSnapshot] = [:]
	var extensionCommandsByProfile: [ri_handle: [SDKExtensionCommand]] = [:]
	var beforeUnloadNeededByTab: [ri_handle: Bool] = [:]
	var pictureInPictureTabs: Set<ri_handle> = []
	var viewsByExtensionPopup: [ri_handle: StubWebView] = [:]

	private var engineNameCString: TestOwnedCString?
	private var engineVersionCString: TestOwnedCString?
	private var engineRevisionCString: TestOwnedCString?

	var engineName: String? {
		didSet { engineNameCString = engineName.map(TestOwnedCString.init) }
	}
	var engineVersion: String? {
		didSet { engineVersionCString = engineVersion.map(TestOwnedCString.init) }
	}
	var engineRevision: String? {
		didSet { engineRevisionCString = engineRevision.map(TestOwnedCString.init) }
	}

	// MARK: - Overridable Closure Hooks

	var onGetInfo: ((UnsafeMutablePointer<ri_sdk_info>) -> ri_status)?
	var onTabFind: ((FindCall) -> ri_status)?
	var onTabStopFind: ((StopFindCall) -> ri_status)?
	var onDownloadCancel: ((UInt64) -> ri_status)?
	var onDownloadPause: ((UInt64) -> ri_status)?
	var onDownloadResume: ((UInt64) -> ri_status)?
	var onGetDownloadPrefs: ((ri_handle) -> (DownloadPrefs, ri_status))?
	var onSetDownloadPrefs: ((SetDownloadPrefsCall) -> ri_status)?
	var onTabShowDevTools: ((ShowDevToolsCall) -> ri_status)?
	var onTabInspectElementAt: ((InspectElementCall) -> ri_status)?
	var onTabEvaluateJavaScript: ((EvaluateJavaScriptCall) -> ri_status)?
	var onTabContextMenuExecute: ((ContextMenuExecuteCall, UnsafeMutablePointer<ri_handle>?) -> ri_status)?
	var onTabContextMenuDismiss: ((ContextMenuDismissCall) -> ri_status)?
	var onTabWaitForRenderer: ((ri_handle) -> ri_status)?
	var onTabIsDevToolsOpen: ((ri_handle) -> (Bool, ri_status))?
	var onTabDevToolsAction: ((DevToolsActionCall) -> ri_status)?
	var onTabCapturePage: ((CapturePageCall, ri_capture_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onTabCancelCapture: ((CancelCaptureCall) -> ri_status)?
	var onTabGetSecurityInfo: ((ri_handle, ri_security_info_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onTabGetNavigationStack: ((ri_handle, ri_navigation_stack_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onTabGoToNavigationIndex: ((NavigationIndexCall) -> ri_status)?
	var onTabGetThemeColor: ((ri_handle, UnsafeMutablePointer<ri_theme_color>) -> ri_status)?
	var onGetSitePermission: ((SitePermissionQueryCall) -> (ri_site_permission_setting, ri_status))?
	var onSetSitePermission: ((SitePermissionSetCall) -> ri_status)?
	var onClearSiteData: ((ProfileOriginCall) -> ri_status)?
	var onClearSiteCache: ((ProfileOriginCall) -> ri_status)?
	var onClearSiteCookies: ((ProfileOriginCall) -> ri_status)?
	var onDeleteHistoryURL: ((DeleteHistoryURLCall) -> ri_status)?
	var onClearHistory: ((ri_handle) -> ri_status)?
	var onListExtensions: ((ListExtensionsCall) -> ([SDKExtensionInfo], ri_status))?
	var onSetExtensionPinned: ((SetExtensionPinnedCall) -> ri_status)?
	var onMovePinnedExtension: ((MovePinnedExtensionCall) -> ri_status)?
	var onSetExtensionEnabled: ((SetExtensionEnabledCall) -> ri_status)?
	var onUninstallExtension: ((UninstallExtensionCall) -> ri_status)?
	var onInstallUnpackedExtension: ((InstallExtensionPathCall) -> ri_status)?
	var onInstallCrxExtension: ((InstallExtensionPathCall) -> ri_status)?
	var onInvokeExtensionAction: ((InvokeExtensionActionCall) -> (popup: ri_handle, status: ri_status))?
	var onExtensionPopupAttach: ((ri_handle, UnsafeMutableRawPointer?) -> ri_status)?
	var onExtensionPopupDetach: ((ri_handle) -> ri_status)?
	var onExtensionPopupFocus: ((ri_handle) -> ri_status)?
	var onExtensionPopupClose: ((ri_handle) -> ri_status)?
	var onExtensionPopupInspect: ((ri_handle) -> ri_status)?
	var onQueryExtensionActionMenu: ((QueryExtensionActionMenuCall) -> (SDKExtensionActionMenuSnapshot?, ri_status))?
	var onExtensionActionMenuExecute: ((ExtensionActionMenuExecuteCall) -> ri_status)?
	var onExtensionActionMenuDismiss: ((UInt64) -> ri_status)?
	var onListExtensionCommands: ((ri_handle) -> ([SDKExtensionCommand], ri_status))?
	var onDispatchExtensionCommand: ((DispatchExtensionCommandCall) -> ri_status)?
	var onDispatchExtensionAccelerator: ((DispatchExtensionAcceleratorCall) -> (handled: Bool, status: ri_status))?
	var onImportHistory: ((ri_handle, UInt64, UnsafePointer<ri_import_history_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportFavicons: ((ri_handle, UInt64, UnsafePointer<ri_import_favicon_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportExtensions: ((ri_handle, UInt64, UnsafePointer<ri_import_extension_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportPasswords: ((ri_handle, UInt64, UnsafePointer<ri_import_password_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportCookies: ((ri_handle, UInt64, UnsafePointer<ri_import_cookie_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportSearchEngines: ((ri_handle, UInt64, UnsafePointer<ri_import_search_engine_entry>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onImportAutofill: ((ri_handle, UInt64, UnsafePointer<ri_import_autofill_address>?, Int, UnsafePointer<ri_import_autofill_card>?, Int, ri_import_callback?, UnsafeMutableRawPointer?) -> ri_status)?
	var onTabNeedBeforeUnload: ((ri_handle) -> (Bool, ri_status))?
	var onTabDispatchBeforeUnload: ((DispatchBeforeUnloadCall) -> ri_status)?
	var onRespondColorChooser: ((ColorChooserResponse) -> ri_status)?
	var onTabIsPictureInPicture: ((ri_handle) -> (Bool, ri_status))?
	var onTabExitPictureInPicture: ((ri_handle) -> ri_status)?
	var onTabSavePage: ((SavePageCall) -> ri_status)?
	var onRespondPasswordPrompt: ((PasswordPromptResponse) -> ri_status)?
	var onRespondAutofillPrompt: ((AutofillPromptResponse) -> ri_status)?

	// MARK: - Recorded State & Call Logs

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
	private(set) var findCalls: [FindCall] = []
	private(set) var stopFindCalls: [StopFindCall] = []
	private(set) var cancelledDownloads: [UInt64] = []
	private(set) var pausedDownloads: [UInt64] = []
	private(set) var resumedDownloads: [UInt64] = []
	private(set) var setDownloadPrefsCalls: [SetDownloadPrefsCall] = []
	private(set) var showDevToolsCalls: [ShowDevToolsCall] = []
	private(set) var inspectElementCalls: [InspectElementCall] = []
	private(set) var evaluateJavaScriptCalls: [EvaluateJavaScriptCall] = []
	private(set) var contextMenuExecuteCalls: [ContextMenuExecuteCall] = []
	private(set) var contextMenuDismissCalls: [ContextMenuDismissCall] = []
	private(set) var waitForRendererTabs: [ri_handle] = []
	private(set) var devtoolsActionCalls: [DevToolsActionCall] = []
	private(set) var devtoolsAttachCalls: [DevToolsAttachCall] = []
	private(set) var devtoolsVisibilityCalls: [VisibilityCall] = []
	private(set) var devtoolsFocusedTabs: [ri_handle] = []
	private(set) var devtoolsDockSideCalls: [DevToolsDockSideCall] = []
	private(set) var devtoolsEditCommands: [EditCommandCall] = []
	private(set) var devtoolsClosedTabs: [ri_handle] = []
	private(set) var capturePageCalls: [CapturePageCall] = []
	private(set) var pendingCaptureCallbacks: [PendingCaptureCallback] = []
	private(set) var cancelCaptureCalls: [CancelCaptureCall] = []
	private(set) var securityInfoQueries: [ri_handle] = []
	private(set) var navigationStackQueries: [ri_handle] = []
	private(set) var navigationIndexCalls: [NavigationIndexCall] = []
	private(set) var themeColorQueries: [ri_handle] = []
	private(set) var sitePermissionQueries: [SitePermissionQueryCall] = []
	private(set) var sitePermissionSets: [SitePermissionSetCall] = []
	private(set) var clearedSiteDataCalls: [ProfileOriginCall] = []
	private(set) var clearedSiteCacheCalls: [ProfileOriginCall] = []
	private(set) var clearedSiteCookiesCalls: [ProfileOriginCall] = []
	private(set) var deletedHistoryURLCalls: [DeleteHistoryURLCall] = []
	private(set) var clearedHistoryProfiles: [ri_handle] = []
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

	private(set) var listExtensionsCalls: [ListExtensionsCall] = []
	private(set) var setExtensionPinnedCalls: [SetExtensionPinnedCall] = []
	private(set) var movePinnedExtensionCalls: [MovePinnedExtensionCall] = []
	private(set) var setExtensionEnabledCalls: [SetExtensionEnabledCall] = []
	private(set) var uninstallExtensionCalls: [UninstallExtensionCall] = []
	private(set) var installUnpackedExtensionCalls: [InstallExtensionPathCall] = []
	private(set) var installCrxExtensionCalls: [InstallExtensionPathCall] = []
	private(set) var invokeExtensionActionCalls: [InvokeExtensionActionCall] = []
	private(set) var extensionPopupAttachCalls: [ExtensionPopupAttachCall] = []
	private(set) var extensionPopupDetachCalls: [ri_handle] = []
	private(set) var extensionPopupFocusCalls: [ri_handle] = []
	private(set) var extensionPopupCloseCalls: [ri_handle] = []
	private(set) var extensionPopupInspectCalls: [ri_handle] = []
	private(set) var queryExtensionActionMenuCalls: [QueryExtensionActionMenuCall] = []
	private(set) var extensionActionMenuExecuteCalls: [ExtensionActionMenuExecuteCall] = []
	private(set) var extensionActionMenuDismissCalls: [UInt64] = []
	private(set) var listExtensionCommandsProfiles: [ri_handle] = []
	private(set) var dispatchExtensionCommandCalls: [DispatchExtensionCommandCall] = []
	private(set) var dispatchExtensionAcceleratorCalls: [DispatchExtensionAcceleratorCall] = []

	private(set) var importBatchCalls: [ImportBatchCall] = []
	private(set) var pendingImportCallbacks: [PendingImportCallback] = []

	private(set) var navigationPolicyResponses: [NavigationPolicyResponse] = []
	private(set) var jsDialogResponses: [JsDialogResponse] = []
	private(set) var authResponses: [AuthResponse] = []
	private(set) var authPasswordsByRequestID: [UInt64: String?] = [:]
	private(set) var permissionResponses: [PermissionResponse] = []
	private(set) var extensionPromptResponses: [ExtensionPromptResponse] = []
	private(set) var beforeUnloadNeedQueries: [ri_handle] = []
	private(set) var dispatchBeforeUnloadCalls: [DispatchBeforeUnloadCall] = []
	private(set) var colorChooserResponses: [ColorChooserResponse] = []
	private(set) var pictureInPictureQueries: [ri_handle] = []
	private(set) var exitPictureInPictureTabs: [ri_handle] = []
	private(set) var savePageCalls: [SavePageCall] = []
	private(set) var passwordPromptResponses: [PasswordPromptResponse] = []
	private(set) var autofillPromptResponses: [AutofillPromptResponse] = []

	init(capabilities: UInt64 = TestSDKHost.defaultCapabilities, initialHandle: ri_handle = 100) {
		self.capabilities = capabilities
		self.nextHandle = initialHandle
	}

	deinit {
		if Self.activeHost === self {
			Self.activeHost = nil
		}
	}

	func registerLiveTab(_ handle: ri_handle, profile: ri_handle = 0) {
		liveTabs.insert(handle)
		if profile != 0 {
			tabProfiles[handle] = profile
		}
		if viewsByTab[handle] == nil {
			let view = StubWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
			view.autoresizingMask = [.width, .height]
			viewsByTab[handle] = view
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
		findCalls.removeAll()
		stopFindCalls.removeAll()
		cancelledDownloads.removeAll()
		pausedDownloads.removeAll()
		resumedDownloads.removeAll()
		setDownloadPrefsCalls.removeAll()
		showDevToolsCalls.removeAll()
		inspectElementCalls.removeAll()
		evaluateJavaScriptCalls.removeAll()
		contextMenuExecuteCalls.removeAll()
		contextMenuDismissCalls.removeAll()
		waitForRendererTabs.removeAll()
		devtoolsActionCalls.removeAll()
		devtoolsAttachCalls.removeAll()
		devtoolsVisibilityCalls.removeAll()
		devtoolsFocusedTabs.removeAll()
		devtoolsDockSideCalls.removeAll()
		devtoolsEditCommands.removeAll()
		devtoolsClosedTabs.removeAll()
		capturePageCalls.removeAll()
		pendingCaptureCallbacks.removeAll()
		cancelCaptureCalls.removeAll()
		securityInfoQueries.removeAll()
		navigationStackQueries.removeAll()
		navigationIndexCalls.removeAll()
		themeColorQueries.removeAll()
		sitePermissionQueries.removeAll()
		sitePermissionSets.removeAll()
		clearedSiteDataCalls.removeAll()
		clearedSiteCacheCalls.removeAll()
		clearedSiteCookiesCalls.removeAll()
		deletedHistoryURLCalls.removeAll()
		clearedHistoryProfiles.removeAll()
		quitRequestCount = 0
		registeredWindows.removeAll()
		unregisteredWindows.removeAll()
		windowActiveCalls.removeAll()
		windowSyncCalls.removeAll()
		omnibarQueries.removeAll()
		faviconQueries.removeAll()
		historyQueries.removeAll()
		listExtensionsCalls.removeAll()
		setExtensionPinnedCalls.removeAll()
		movePinnedExtensionCalls.removeAll()
		setExtensionEnabledCalls.removeAll()
		uninstallExtensionCalls.removeAll()
		installUnpackedExtensionCalls.removeAll()
		installCrxExtensionCalls.removeAll()
		invokeExtensionActionCalls.removeAll()
		extensionPopupAttachCalls.removeAll()
		extensionPopupDetachCalls.removeAll()
		extensionPopupFocusCalls.removeAll()
		extensionPopupCloseCalls.removeAll()
		extensionPopupInspectCalls.removeAll()
		queryExtensionActionMenuCalls.removeAll()
		extensionActionMenuExecuteCalls.removeAll()
		extensionActionMenuDismissCalls.removeAll()
		listExtensionCommandsProfiles.removeAll()
		dispatchExtensionCommandCalls.removeAll()
		dispatchExtensionAcceleratorCalls.removeAll()
		importBatchCalls.removeAll()
		pendingImportCallbacks.removeAll()
		navigationPolicyResponses.removeAll()
		jsDialogResponses.removeAll()
		authResponses.removeAll()
		authPasswordsByRequestID.removeAll()
		permissionResponses.removeAll()
		extensionPromptResponses.removeAll()
		beforeUnloadNeedQueries.removeAll()
		dispatchBeforeUnloadCalls.removeAll()
		colorChooserResponses.removeAll()
		pictureInPictureQueries.removeAll()
		exitPictureInPictureTabs.removeAll()
		savePageCalls.removeAll()
		passwordPromptResponses.removeAll()
		autofillPromptResponses.removeAll()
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

	// MARK: - Async Callback Completion Helpers

	func completeImport(
		_ pending: PendingImportCallback,
		status: ri_status = RI_OK,
		importedCount: UInt32 = 0,
		skippedCount: UInt32 = 0,
		failedCount: UInt32 = 0
	) {
		var result = ri_import_result()
		result.struct_size = UInt32(MemoryLayout<ri_import_result>.size)
		result.profile = pending.profile
		result.request_id = pending.requestID
		result.status = status
		result.imported_count = importedCount
		result.skipped_count = skippedCount
		result.failed_count = failedCount
		withUnsafePointer(to: &result) { ptr in
			pending.callback(pending.context, ptr)
		}
	}

	func completeCapture(
		_ pending: PendingCaptureCallback,
		status: ri_status = RI_OK,
		pngData: Data = Data(),
		pixelWidth: Int32 = 0,
		pixelHeight: Int32 = 0
	) {
		pngData.withUnsafeBytes { bytes in
			var result = ri_capture_result()
			result.struct_size = UInt32(MemoryLayout<ri_capture_result>.size)
			result.tab = pending.tab
			result.request_id = pending.requestID
			result.status = status
			result.png = bytes.bindMemory(to: UInt8.self).baseAddress
			result.png_size = bytes.count
			result.pixel_width = pixelWidth
			result.pixel_height = pixelHeight
			withUnsafePointer(to: &result) { ptr in
				pending.callback(pending.context, ptr)
			}
		}
	}

	private func recordImportCall(
		kind: ImportBatchKind,
		profile: ri_handle,
		requestID: UInt64,
		itemCount: Int,
		secondaryItemCount: Int = 0,
		callback: ri_import_callback?,
		context: UnsafeMutableRawPointer?
	) -> ri_status {
		importBatchCalls.append(
			ImportBatchCall(
				kind: kind,
				profile: profile,
				requestID: requestID,
				itemCount: itemCount,
				secondaryItemCount: secondaryItemCount
			)
		)
		if let callback {
			let pending = PendingImportCallback(
				profile: profile,
				requestID: requestID,
				callback: callback,
				context: context
			)
			if autoCompleteImports {
				completeImport(pending, status: RI_OK, importedCount: UInt32(itemCount + secondaryItemCount))
			} else {
				pendingImportCallbacks.append(pending)
			}
		}
		return RI_OK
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

		wireRuntimeAndProfiles(&api)
		wireTabsAndNavigation(&api)
		wireFindAndDownloads(&api)
		wireDevToolsCaptureAndPageInfo(&api)
		wireSitePermissionsAndHistory(&api)
		wireWindowsAndSessions(&api)
		wireExtensions(&api)
		wireBrowserImport(&api)
		wirePromptsAndWebPlatform(&api)

		return api
	}

	private func wireRuntimeAndProfiles(_ api: inout ri_api_v2) {
		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onGetInfo {
				return handler(outInfo)
			}
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.capabilities = host.capabilities
			outInfo.pointee.engine = host.engineNameCString?.pointer
			outInfo.pointee.engine_version = host.engineVersionCString?.pointer
			outInfo.pointee.engine_revision = host.engineRevisionCString?.pointer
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
	}

	private func wireTabsAndNavigation(_ api: inout ri_api_v2) {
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
			host.devToolsOpenTabs.remove(handle)
			host.devToolsStateByTab.removeValue(forKey: handle)
			host.securityInfoByTab.removeValue(forKey: handle)
			host.navigationStackByTab.removeValue(forKey: handle)
			host.themeColorByTab.removeValue(forKey: handle)
			host.beforeUnloadNeededByTab.removeValue(forKey: handle)
			host.pictureInPictureTabs.remove(handle)
			host.pendingCaptureCallbacks.removeAll { $0.tab == handle }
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
		api.tab_is_focused_element_editable = { handle, outEditable in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			outEditable?.pointee = (host.editableByTab[handle] == true) ? 1 : 0
			return RI_OK
		}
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
	}

	private func wireFindAndDownloads(_ api: inout ri_api_v2) {
		api.tab_find = { handle, queryPtr, forward, matchCase, findNext in
			let host = TestSDKHost.requireActiveHost()
			let call = FindCall(
				tab: handle,
				query: queryPtr.map { String(cString: $0) } ?? "",
				forward: forward != 0,
				matchCase: matchCase != 0,
				findNext: findNext != 0
			)
			if let handler = host.onTabFind {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.findCalls.append(call)
			return RI_OK
		}
		api.tab_stop_find = { handle, clearSelection in
			let host = TestSDKHost.requireActiveHost()
			let call = StopFindCall(tab: handle, clearSelection: clearSelection != 0)
			if let handler = host.onTabStopFind {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.stopFindCalls.append(call)
			return RI_OK
		}

		api.download_cancel = { downloadID in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onDownloadCancel {
				return handler(downloadID)
			}
			host.cancelledDownloads.append(downloadID)
			return RI_OK
		}
		api.download_pause = { downloadID in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onDownloadPause {
				return handler(downloadID)
			}
			host.pausedDownloads.append(downloadID)
			return RI_OK
		}
		api.download_resume = { downloadID in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onDownloadResume {
				return handler(downloadID)
			}
			host.resumedDownloads.append(downloadID)
			return RI_OK
		}
		api.profile_get_download_prefs = { profile, dirBuffer, dirBufferSize, outDirLen, outPrompt in
			let host = TestSDKHost.requireActiveHost()
			let prefs: DownloadPrefs
			if let handler = host.onGetDownloadPrefs {
				let (resolved, status) = handler(profile)
				guard status == RI_OK else { return status }
				prefs = resolved
			} else {
				guard profile != 0 else { return RI_INVALID_HANDLE }
				prefs = host.downloadPrefsByProfile[profile] ?? host.defaultDownloadPrefs
			}
			outPrompt?.pointee = prefs.promptForDownload ? 1 : 0
			return TestSDKHostMarshaling.writeUTF8Buffer(
				prefs.directory,
				buffer: dirBuffer,
				bufferSize: dirBufferSize,
				outLength: outDirLen
			)
		}
		api.profile_set_download_prefs = { profile, dirPtr, promptForDownload in
			let host = TestSDKHost.requireActiveHost()
			let dir = dirPtr.map { String(cString: $0) }
			let call = SetDownloadPrefsCall(profile: profile, downloadDir: dir, promptForDownload: promptForDownload)
			if let handler = host.onSetDownloadPrefs {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.setDownloadPrefsCalls.append(call)
			var current = host.downloadPrefsByProfile[profile] ?? host.defaultDownloadPrefs
			if let dir {
				current.directory = dir.isEmpty ? host.defaultDownloadPrefs.directory : dir
			}
			if promptForDownload >= 0 {
				current.promptForDownload = promptForDownload != 0
			}
			host.downloadPrefsByProfile[profile] = current
			return RI_OK
		}
	}

	private func wireDevToolsCaptureAndPageInfo(_ api: inout ri_api_v2) {
		api.tab_show_devtools = { handle, detached in
			let host = TestSDKHost.requireActiveHost()
			let call = ShowDevToolsCall(tab: handle, detached: detached != 0)
			if let handler = host.onTabShowDevTools {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.showDevToolsCalls.append(call)
			host.devToolsOpenTabs.insert(handle)
			return RI_OK
		}
		api.tab_close_devtools = { handle in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.devToolsOpenTabs.remove(handle)
			host.devtoolsClosedTabs.append(handle)
			return RI_OK
		}
		api.tab_inspect_element_at = { handle, x, y in
			let host = TestSDKHost.requireActiveHost()
			let call = InspectElementCall(tab: handle, x: x, y: y)
			if let handler = host.onTabInspectElementAt {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.inspectElementCalls.append(call)
			host.devToolsOpenTabs.insert(handle)
			return RI_OK
		}
		api.tab_is_devtools_open = { handle, outOpen in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabIsDevToolsOpen {
				let (isOpen, status) = handler(handle)
				if status == RI_OK {
					outOpen?.pointee = isOpen ? 1 : 0
				}
				return status
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			outOpen?.pointee = host.devToolsOpenTabs.contains(handle) ? 1 : 0
			return RI_OK
		}
		api.tab_devtools_action = { handle, action in
			let host = TestSDKHost.requireActiveHost()
			let call = DevToolsActionCall(tab: handle, action: action)
			if let handler = host.onTabDevToolsAction {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.devtoolsActionCalls.append(call)
			if action == RI_DEVTOOLS_ACTION_TOGGLE {
				if host.devToolsOpenTabs.contains(handle) {
					host.devToolsOpenTabs.remove(handle)
				} else {
					host.devToolsOpenTabs.insert(handle)
				}
			} else {
				host.devToolsOpenTabs.insert(handle)
			}
			return RI_OK
		}
		api.tab_get_devtools_state = { handle, outState in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle), let outState else { return RI_INVALID_HANDLE }
			if var custom = host.devToolsStateByTab[handle] {
				custom.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
				outState.pointee = custom
			} else {
				var state = ri_devtools_state()
				state.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
				state.is_open = host.devToolsOpenTabs.contains(handle) ? 1 : 0
				outState.pointee = state
			}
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
			host.devtoolsFocusedTabs.append(handle)
			return RI_OK
		}
		api.tab_devtools_set_dock_side = { handle, dockSide in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.devtoolsDockSideCalls.append(DevToolsDockSideCall(tab: handle, dockSide: dockSide))
			return RI_OK
		}
		api.tab_devtools_execute_edit_command = { handle, commandPtr in
			let host = TestSDKHost.requireActiveHost()
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			if let commandPtr {
				host.devtoolsEditCommands.append(EditCommandCall(tab: handle, command: String(cString: commandPtr)))
			}
			return RI_OK
		}

		api.tab_evaluate_javascript = { handle, requestID, scriptPtr in
			let host = TestSDKHost.requireActiveHost()
			let call = EvaluateJavaScriptCall(
				tab: handle,
				requestID: requestID,
				script: scriptPtr.map { String(cString: $0) } ?? ""
			)
			if let handler = host.onTabEvaluateJavaScript {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.evaluateJavaScriptCalls.append(call)
			return RI_OK
		}
		api.tab_context_menu_execute = { handle, requestID, action, dynamicCommandID, outTab in
			let host = TestSDKHost.requireActiveHost()
			let call = ContextMenuExecuteCall(
				tab: handle,
				requestID: requestID,
				action: action,
				dynamicCommandID: dynamicCommandID
			)
			if let handler = host.onTabContextMenuExecute {
				return handler(call, outTab)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.contextMenuExecuteCalls.append(call)
			outTab?.pointee = 0
			return RI_OK
		}
		api.tab_context_menu_dismiss = { handle, requestID in
			let host = TestSDKHost.requireActiveHost()
			let call = ContextMenuDismissCall(tab: handle, requestID: requestID)
			if let handler = host.onTabContextMenuDismiss {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.contextMenuDismissCalls.append(call)
			return RI_OK
		}
		api.tab_wait_for_renderer = { handle in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabWaitForRenderer {
				return handler(handle)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.waitForRendererTabs.append(handle)
			return RI_OK
		}

		api.tab_capture_page = { handle, requestID, optionsPtr, callback, context in
			let host = TestSDKHost.requireActiveHost()
			let opts = optionsPtr?.pointee ?? ri_capture_options()
			let call = CapturePageCall(
				tab: handle,
				requestID: requestID,
				mode: opts.mode,
				clipX: opts.clip_x,
				clipY: opts.clip_y,
				clipWidth: opts.clip_width,
				clipHeight: opts.clip_height,
				portraitWidth: opts.portrait_width,
				portraitHeight: opts.portrait_height,
				deviceScaleFactor: opts.device_scale_factor,
				targetPixelWidth: opts.target_pixel_width,
				targetPixelHeight: opts.target_pixel_height
			)
			if let handler = host.onTabCapturePage {
				return handler(call, callback, context)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.capturePageCalls.append(call)
			if let callback {
				host.pendingCaptureCallbacks.append(
					PendingCaptureCallback(tab: handle, requestID: requestID, callback: callback, context: context)
				)
			}
			return RI_OK
		}
		api.tab_cancel_capture = { handle, requestID in
			let host = TestSDKHost.requireActiveHost()
			let call = CancelCaptureCall(tab: handle, requestID: requestID)
			if let handler = host.onTabCancelCapture {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.cancelCaptureCalls.append(call)
			if requestID == 0 {
				host.pendingCaptureCallbacks.removeAll { $0.tab == handle }
			} else {
				host.pendingCaptureCallbacks.removeAll { $0.tab == handle && $0.requestID == requestID }
			}
			return RI_OK
		}
		api.tab_get_security_info = { handle, callback, context in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabGetSecurityInfo {
				return handler(handle, callback, context)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.securityInfoQueries.append(handle)
			if let callback {
				let info = host.securityInfoByTab[handle] ?? SDKSecurityInfo(state: .local)
				TestSDKHostMarshaling.withCSecurityInfo(info) { cPtr in
					callback(context, cPtr)
				}
			}
			return RI_OK
		}
		api.tab_get_navigation_stack = { handle, callback, context in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabGetNavigationStack {
				return handler(handle, callback, context)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.navigationStackQueries.append(handle)
			if let callback {
				let stack = host.navigationStackByTab[handle] ?? .empty
				TestSDKHostMarshaling.withCNavigationStack(stack) { cPtr in
					callback(context, cPtr)
				}
			}
			return RI_OK
		}
		api.tab_go_to_navigation_index = { handle, index in
			let host = TestSDKHost.requireActiveHost()
			let call = NavigationIndexCall(tab: handle, index: index)
			if let handler = host.onTabGoToNavigationIndex {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.navigationIndexCalls.append(call)
			return RI_OK
		}
		api.tab_get_theme_color = { handle, outColor in
			let host = TestSDKHost.requireActiveHost()
			guard let outColor else { return RI_INVALID_ARGUMENT }
			if let handler = host.onTabGetThemeColor {
				return handler(handle, outColor)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.themeColorQueries.append(handle)
			var color = host.themeColorByTab[handle] ?? ri_theme_color()
			color.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
			outColor.pointee = color
			return RI_OK
		}
	}

	private func wireSitePermissionsAndHistory(_ api: inout ri_api_v2) {
		api.profile_get_site_permission = { profile, originPtr, permType, outSetting in
			let host = TestSDKHost.requireActiveHost()
			guard let originPtr, let outSetting else { return RI_INVALID_ARGUMENT }
			let call = SitePermissionQueryCall(profile: profile, origin: String(cString: originPtr), type: permType)
			if let handler = host.onGetSitePermission {
				let (setting, status) = handler(call)
				if status == RI_OK {
					outSetting.pointee = setting
				}
				return status
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.sitePermissionQueries.append(call)
			let key = SitePermissionKey(profile: profile, origin: call.origin, type: permType)
			outSetting.pointee = host.sitePermissions[key] ?? RI_SITE_PERMISSION_ASK
			return RI_OK
		}
		api.profile_set_site_permission = { profile, originPtr, permType, setting in
			let host = TestSDKHost.requireActiveHost()
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let call = SitePermissionSetCall(
				profile: profile,
				origin: String(cString: originPtr),
				type: permType,
				setting: setting
			)
			if let handler = host.onSetSitePermission {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.sitePermissionSets.append(call)
			let key = SitePermissionKey(profile: profile, origin: call.origin, type: permType)
			host.sitePermissions[key] = setting
			return RI_OK
		}
		api.profile_clear_site_data = { profile, originPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let call = ProfileOriginCall(profile: profile, origin: String(cString: originPtr))
			if let handler = host.onClearSiteData {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.clearedSiteDataCalls.append(call)
			return RI_OK
		}
		api.profile_clear_site_cache = { profile, originPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let call = ProfileOriginCall(profile: profile, origin: String(cString: originPtr))
			if let handler = host.onClearSiteCache {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.clearedSiteCacheCalls.append(call)
			return RI_OK
		}
		api.profile_clear_site_cookies = { profile, originPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let originPtr else { return RI_INVALID_ARGUMENT }
			let call = ProfileOriginCall(profile: profile, origin: String(cString: originPtr))
			if let handler = host.onClearSiteCookies {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.clearedSiteCookiesCalls.append(call)
			return RI_OK
		}
		api.profile_delete_history_url = { profile, urlPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let urlPtr else { return RI_INVALID_ARGUMENT }
			let call = DeleteHistoryURLCall(profile: profile, url: String(cString: urlPtr))
			if let handler = host.onDeleteHistoryURL {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.deletedHistoryURLCalls.append(call)
			return RI_OK
		}
		api.profile_clear_history = { profile in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onClearHistory {
				return handler(profile)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.clearedHistoryProfiles.append(profile)
			return RI_OK
		}
	}

	private func wireWindowsAndSessions(_ api: inout ri_api_v2) {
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
	}

	private func wireExtensions(_ api: inout ri_api_v2) {
		api.profile_list_extensions = { profile, tab, callback, context in
			let host = TestSDKHost.requireActiveHost()
			let call = ListExtensionsCall(profile: profile, tab: tab)
			let items: [SDKExtensionInfo]
			if let handler = host.onListExtensions {
				let (resolved, status) = handler(call)
				guard status == RI_OK else { return status }
				items = resolved
			} else {
				guard profile != 0 else { return RI_INVALID_HANDLE }
				host.listExtensionsCalls.append(call)
				items = host.extensionsByProfile[profile] ?? []
			}
			if let callback {
				TestSDKHostMarshaling.withCExtensionList(items) { cPtr in
					callback(context, cPtr)
				}
			}
			return RI_OK
		}
		api.profile_set_extension_pinned = { profile, extIDPtr, pinned in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = SetExtensionPinnedCall(
				profile: profile,
				extensionID: String(cString: extIDPtr),
				pinned: pinned != 0
			)
			if let handler = host.onSetExtensionPinned {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.setExtensionPinnedCalls.append(call)
			return RI_OK
		}
		api.profile_move_pinned_extension = { profile, extIDPtr, targetIndex in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = MovePinnedExtensionCall(
				profile: profile,
				extensionID: String(cString: extIDPtr),
				targetIndex: targetIndex
			)
			if let handler = host.onMovePinnedExtension {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.movePinnedExtensionCalls.append(call)
			return RI_OK
		}
		api.profile_set_extension_enabled = { profile, extIDPtr, enabled in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = SetExtensionEnabledCall(
				profile: profile,
				extensionID: String(cString: extIDPtr),
				enabled: enabled != 0
			)
			if let handler = host.onSetExtensionEnabled {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.setExtensionEnabledCalls.append(call)
			return RI_OK
		}
		api.profile_uninstall_extension = { profile, extIDPtr, showPrompt in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = UninstallExtensionCall(
				profile: profile,
				extensionID: String(cString: extIDPtr),
				showPrompt: showPrompt != 0
			)
			if let handler = host.onUninstallExtension {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.uninstallExtensionCalls.append(call)
			return RI_OK
		}
		api.profile_install_unpacked_extension = { profile, dirPathPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let dirPathPtr else { return RI_INVALID_ARGUMENT }
			let call = InstallExtensionPathCall(profile: profile, path: String(cString: dirPathPtr))
			if let handler = host.onInstallUnpackedExtension {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.installUnpackedExtensionCalls.append(call)
			return RI_OK
		}
		api.profile_install_crx_extension = { profile, crxPathPtr in
			let host = TestSDKHost.requireActiveHost()
			guard let crxPathPtr else { return RI_INVALID_ARGUMENT }
			let call = InstallExtensionPathCall(profile: profile, path: String(cString: crxPathPtr))
			if let handler = host.onInstallCrxExtension {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.installCrxExtensionCalls.append(call)
			return RI_OK
		}
		api.tab_invoke_extension_action = { tab, extIDPtr, outPopup in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = InvokeExtensionActionCall(tab: tab, extensionID: String(cString: extIDPtr))
			if let handler = host.onInvokeExtensionAction {
				let (popup, status) = handler(call)
				if status == RI_OK {
					outPopup?.pointee = popup
				}
				return status
			}
			guard host.liveTabs.contains(tab) else { return RI_INVALID_HANDLE }
			host.invokeExtensionActionCalls.append(call)
			outPopup?.pointee = 0
			return RI_OK
		}

		api.extension_popup_attach = { popup, parentPtr in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionPopupAttach {
				return handler(popup, parentPtr)
			}
			guard popup != 0 else { return RI_INVALID_HANDLE }
			let viewID = parentPtr.map { ObjectIdentifier(Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue()) }
			host.extensionPopupAttachCalls.append(ExtensionPopupAttachCall(popup: popup, parentViewID: viewID))
			if let parentPtr, let view = host.viewsByExtensionPopup[popup] {
				let container = Unmanaged<NSView>.fromOpaque(parentPtr).takeUnretainedValue()
				if view.superview !== container {
					view.removeFromSuperview()
					view.frame = container.bounds
					container.addSubview(view)
				}
			}
			return RI_OK
		}
		api.extension_popup_detach = { popup in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionPopupDetach {
				return handler(popup)
			}
			guard popup != 0 else { return RI_INVALID_HANDLE }
			host.extensionPopupDetachCalls.append(popup)
			host.viewsByExtensionPopup[popup]?.removeFromSuperview()
			return RI_OK
		}
		api.extension_popup_focus = { popup in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionPopupFocus {
				return handler(popup)
			}
			guard popup != 0 else { return RI_INVALID_HANDLE }
			host.extensionPopupFocusCalls.append(popup)
			return RI_OK
		}
		api.extension_popup_close = { popup in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionPopupClose {
				return handler(popup)
			}
			guard popup != 0 else { return RI_INVALID_HANDLE }
			host.extensionPopupCloseCalls.append(popup)
			host.viewsByExtensionPopup[popup]?.removeFromSuperview()
			host.viewsByExtensionPopup.removeValue(forKey: popup)
			return RI_OK
		}
		api.extension_popup_inspect = { popup in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionPopupInspect {
				return handler(popup)
			}
			guard popup != 0 else { return RI_INVALID_HANDLE }
			host.extensionPopupInspectCalls.append(popup)
			return RI_OK
		}

		api.tab_query_extension_action_menu = { tab, extIDPtr, callback, context in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr else { return RI_INVALID_ARGUMENT }
			let call = QueryExtensionActionMenuCall(tab: tab, extensionID: String(cString: extIDPtr))
			let menu: SDKExtensionActionMenuSnapshot?
			if let handler = host.onQueryExtensionActionMenu {
				let (resolved, status) = handler(call)
				guard status == RI_OK else { return status }
				menu = resolved
			} else {
				guard host.liveTabs.contains(tab) else { return RI_INVALID_HANDLE }
				host.queryExtensionActionMenuCalls.append(call)
				menu = host.extensionActionMenus[call.extensionID]
					?? SDKExtensionActionMenuSnapshot(requestID: 0, extensionID: call.extensionID, items: [])
			}
			if let callback, let menu {
				TestSDKHostMarshaling.withCExtensionActionMenu(menu) { cPtr in
					callback(context, cPtr)
				}
			}
			return RI_OK
		}
		api.extension_action_menu_execute = { requestID, commandID in
			let host = TestSDKHost.requireActiveHost()
			let call = ExtensionActionMenuExecuteCall(requestID: requestID, commandID: commandID)
			if let handler = host.onExtensionActionMenuExecute {
				return handler(call)
			}
			host.extensionActionMenuExecuteCalls.append(call)
			return RI_OK
		}
		api.extension_action_menu_dismiss = { requestID in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onExtensionActionMenuDismiss {
				return handler(requestID)
			}
			host.extensionActionMenuDismissCalls.append(requestID)
			return RI_OK
		}
		api.extension_respond_prompt = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			host.extensionPromptResponses.append(ExtensionPromptResponse(requestID: requestID, decision: decision))
			return RI_OK
		}

		api.profile_list_extension_commands = { profile, callback, context in
			let host = TestSDKHost.requireActiveHost()
			let commands: [SDKExtensionCommand]
			if let handler = host.onListExtensionCommands {
				let (resolved, status) = handler(profile)
				guard status == RI_OK else { return status }
				commands = resolved
			} else {
				guard profile != 0 else { return RI_INVALID_HANDLE }
				host.listExtensionCommandsProfiles.append(profile)
				commands = host.extensionCommandsByProfile[profile] ?? []
			}
			if let callback {
				TestSDKHostMarshaling.withCExtensionCommandList(commands) { cPtr in
					callback(context, cPtr)
				}
			}
			return RI_OK
		}
		api.profile_dispatch_extension_command = { profile, window, extIDPtr, cmdNamePtr in
			let host = TestSDKHost.requireActiveHost()
			guard let extIDPtr, let cmdNamePtr else { return RI_INVALID_ARGUMENT }
			let call = DispatchExtensionCommandCall(
				profile: profile,
				window: window,
				extensionID: String(cString: extIDPtr),
				commandName: String(cString: cmdNamePtr)
			)
			if let handler = host.onDispatchExtensionCommand {
				return handler(call)
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.dispatchExtensionCommandCalls.append(call)
			return RI_OK
		}
		api.profile_dispatch_extension_accelerator = { profile, window, keyCode, modifiers, outHandled in
			let host = TestSDKHost.requireActiveHost()
			let call = DispatchExtensionAcceleratorCall(
				profile: profile,
				window: window,
				keyCode: keyCode,
				modifiers: modifiers
			)
			if let handler = host.onDispatchExtensionAccelerator {
				let (handled, status) = handler(call)
				if status == RI_OK {
					outHandled?.pointee = handled ? 1 : 0
				}
				return status
			}
			guard profile != 0 else { return RI_INVALID_HANDLE }
			host.dispatchExtensionAcceleratorCalls.append(call)
			outHandled?.pointee = host.defaultAcceleratorHandled ? 1 : 0
			return RI_OK
		}
	}

	private func wireBrowserImport(_ api: inout ri_api_v2) {
		api.profile_import_history = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportHistory {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .history,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_favicons = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportFavicons {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .favicons,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_extensions = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportExtensions {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .extensions,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_passwords = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportPasswords {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .passwords,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_cookies = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportCookies {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .cookies,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_search_engines = { profile, requestID, entries, count, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportSearchEngines {
				return handler(profile, requestID, entries, count, cb, ctx)
			}
			return host.recordImportCall(
				kind: .searchEngines,
				profile: profile,
				requestID: requestID,
				itemCount: count,
				callback: cb,
				context: ctx
			)
		}
		api.profile_import_autofill = { profile, requestID, addresses, addressCount, cards, cardCount, cb, ctx in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onImportAutofill {
				return handler(profile, requestID, addresses, addressCount, cards, cardCount, cb, ctx)
			}
			return host.recordImportCall(
				kind: .autofill,
				profile: profile,
				requestID: requestID,
				itemCount: addressCount,
				secondaryItemCount: cardCount,
				callback: cb,
				context: ctx
			)
		}
	}

	private func wirePromptsAndWebPlatform(_ api: inout ri_api_v2) {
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
		api.tab_respond_auth = { requestID, accept, userPtr, passPtr in
			let host = TestSDKHost.requireActiveHost()
			let username = userPtr.map { String(cString: $0) }
			let password = passPtr.map { String(cString: $0) }
			host.authResponses.append(AuthResponse(requestID: requestID, accept: accept != 0, username: username))
			host.authPasswordsByRequestID[requestID] = password
			return RI_OK
		}
		api.tab_respond_permission = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			host.permissionResponses.append(PermissionResponse(requestID: requestID, decision: decision))
			return RI_OK
		}

		api.tab_need_beforeunload = { handle, outNeeded in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabNeedBeforeUnload {
				let (needed, status) = handler(handle)
				if status == RI_OK {
					outNeeded?.pointee = needed ? 1 : 0
				}
				return status
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.beforeUnloadNeedQueries.append(handle)
			outNeeded?.pointee = (host.beforeUnloadNeededByTab[handle] == true) ? 1 : 0
			return RI_OK
		}
		api.tab_dispatch_beforeunload = { handle, autoCancel in
			let host = TestSDKHost.requireActiveHost()
			let call = DispatchBeforeUnloadCall(tab: handle, autoCancel: autoCancel != 0)
			if let handler = host.onTabDispatchBeforeUnload {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.dispatchBeforeUnloadCalls.append(call)
			return RI_OK
		}
		api.tab_respond_color_chooser = { requestID, accept, r, g, b, a in
			let host = TestSDKHost.requireActiveHost()
			let response = ColorChooserResponse(
				requestID: requestID,
				accept: accept != 0,
				r: r,
				g: g,
				b: b,
				a: a
			)
			if let handler = host.onRespondColorChooser {
				return handler(response)
			}
			host.colorChooserResponses.append(response)
			return RI_OK
		}
		api.tab_is_picture_in_picture = { handle, outIsPiP in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabIsPictureInPicture {
				let (isPiP, status) = handler(handle)
				if status == RI_OK {
					outIsPiP?.pointee = isPiP ? 1 : 0
				}
				return status
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.pictureInPictureQueries.append(handle)
			outIsPiP?.pointee = host.pictureInPictureTabs.contains(handle) ? 1 : 0
			return RI_OK
		}
		api.tab_exit_picture_in_picture = { handle in
			let host = TestSDKHost.requireActiveHost()
			if let handler = host.onTabExitPictureInPicture {
				return handler(handle)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.exitPictureInPictureTabs.append(handle)
			host.pictureInPictureTabs.remove(handle)
			return RI_OK
		}
		api.tab_save_page = { handle, mainFilePathPtr, resourcesDirPtr, saveType in
			let host = TestSDKHost.requireActiveHost()
			let call = SavePageCall(
				tab: handle,
				mainFilePath: mainFilePathPtr.map { String(cString: $0) } ?? "",
				resourcesDir: resourcesDirPtr.map { String(cString: $0) },
				saveType: saveType
			)
			if let handler = host.onTabSavePage {
				return handler(call)
			}
			guard host.liveTabs.contains(handle) else { return RI_INVALID_HANDLE }
			host.savePageCalls.append(call)
			return RI_OK
		}
		api.tab_respond_password_prompt = { requestID, decision, editedUsernamePtr in
			let host = TestSDKHost.requireActiveHost()
			let response = PasswordPromptResponse(
				requestID: requestID,
				decision: decision,
				editedUsername: editedUsernamePtr.map { String(cString: $0) }
			)
			if let handler = host.onRespondPasswordPrompt {
				return handler(response)
			}
			host.passwordPromptResponses.append(response)
			return RI_OK
		}
		api.tab_respond_autofill_prompt = { requestID, decision in
			let host = TestSDKHost.requireActiveHost()
			let response = AutofillPromptResponse(requestID: requestID, decision: decision)
			if let handler = host.onRespondAutofillPrompt {
				return handler(response)
			}
			host.autofillPromptResponses.append(response)
			return RI_OK
		}
	}
}
