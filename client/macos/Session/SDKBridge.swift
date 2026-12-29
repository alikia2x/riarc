import AppKit
import Security

enum SDKDevToolsAction: Equatable, Hashable, CaseIterable, Sendable {
	case toggle
	case show
	case showConsole
	case showNetwork
	case showElements
	case inspect

	var cValue: ri_devtools_action {
		switch self {
		case .toggle: return RI_DEVTOOLS_ACTION_TOGGLE
		case .show: return RI_DEVTOOLS_ACTION_SHOW
		case .showConsole: return RI_DEVTOOLS_ACTION_SHOW_CONSOLE
		case .showNetwork: return RI_DEVTOOLS_ACTION_SHOW_NETWORK
		case .showElements: return RI_DEVTOOLS_ACTION_SHOW_ELEMENTS
		case .inspect: return RI_DEVTOOLS_ACTION_INSPECT
		}
	}
}

enum SDKDevToolsDockSide: Equatable, Hashable, CaseIterable, Sendable {
	case undocked
	case right
	case bottom
	case left

	init(cValue: ri_devtools_dock_side) {
		switch cValue {
		case RI_DEVTOOLS_DOCK_RIGHT: self = .right
		case RI_DEVTOOLS_DOCK_BOTTOM: self = .bottom
		case RI_DEVTOOLS_DOCK_LEFT: self = .left
		default: self = .undocked
		}
	}

	var cValue: ri_devtools_dock_side {
		switch self {
		case .undocked: return RI_DEVTOOLS_DOCK_UNDOCKED
		case .right: return RI_DEVTOOLS_DOCK_RIGHT
		case .bottom: return RI_DEVTOOLS_DOCK_BOTTOM
		case .left: return RI_DEVTOOLS_DOCK_LEFT
		}
	}
}

struct SDKDevToolsState: Equatable, Sendable {
	let isOpen: Bool
	let isDocked: Bool
	let dockSide: SDKDevToolsDockSide
	let hasToolbox: Bool
	let hasInspectedBounds: Bool
	let hideInspectedContents: Bool
	let inspectedBounds: CGRect

	static let closed = SDKDevToolsState(
		isOpen: false,
		isDocked: false,
		dockSide: .undocked,
		hasToolbox: false,
		hasInspectedBounds: false,
		hideInspectedContents: false,
		inspectedBounds: .zero
	)

	var needsCompositeLayout: Bool {
		isOpen && (isDocked || hasToolbox)
	}

	init(
		isOpen: Bool,
		isDocked: Bool,
		dockSide: SDKDevToolsDockSide,
		hasToolbox: Bool = false,
		hasInspectedBounds: Bool = false,
		hideInspectedContents: Bool = false,
		inspectedBounds: CGRect = .zero
	) {
		self.isOpen = isOpen
		self.isDocked = isOpen && isDocked
		self.dockSide = (isOpen && isDocked) ? dockSide : .undocked
		self.hasToolbox = isOpen && !isDocked && hasToolbox
		self.hasInspectedBounds = isOpen && hasInspectedBounds
		self.hideInspectedContents = isOpen && hideInspectedContents
		self.inspectedBounds = inspectedBounds
	}

	init?(cState: ri_devtools_state) {
		guard Int(cState.struct_size) >= MemoryLayout<ri_devtools_state>.size else {
			return nil
		}
		let open = cState.is_open != 0
		let docked = open && cState.is_docked != 0
		let side: SDKDevToolsDockSide = docked ? SDKDevToolsDockSide(cValue: cState.dock_side) : .undocked
		let toolbox = open && !docked && cState.has_toolbox != 0
		let hasBounds = open && cState.has_inspected_bounds != 0
		let hideContents = open && cState.hide_inspected_contents != 0
		let rect = CGRect(
			x: CGFloat(cState.inspected_x),
			y: CGFloat(cState.inspected_y),
			width: CGFloat(cState.inspected_width),
			height: CGFloat(cState.inspected_height)
		)
		self.init(
			isOpen: open,
			isDocked: docked,
			dockSide: side,
			hasToolbox: toolbox,
			hasInspectedBounds: hasBounds,
			hideInspectedContents: hideContents,
			inspectedBounds: rect
		)
	}
}

enum SDKCaptureMode: Equatable, Hashable, CaseIterable, Sendable {
	case viewport
	case fullPage
	case portrait

	var cValue: ri_capture_mode {
		switch self {
		case .viewport: return RI_CAPTURE_VIEWPORT
		case .fullPage: return RI_CAPTURE_FULL_PAGE
		case .portrait: return RI_CAPTURE_PORTRAIT
		}
	}
}

struct SDKCaptureOptions: Equatable, Sendable {
	var mode: SDKCaptureMode
	var clipRect: CGRect?
	var portraitSize: CGSize?
	var deviceScaleFactor: Double
	var targetPixelSize: CGSize?

	init(
		mode: SDKCaptureMode = .viewport,
		clipRect: CGRect? = nil,
		portraitSize: CGSize? = nil,
		deviceScaleFactor: Double = 0.0,
		targetPixelSize: CGSize? = nil
	) {
		self.mode = mode
		self.clipRect = clipRect
		self.portraitSize = portraitSize
		self.deviceScaleFactor = deviceScaleFactor
		self.targetPixelSize = targetPixelSize
	}

	static func viewport(clipRect: CGRect? = nil, targetPixelSize: CGSize? = nil) -> SDKCaptureOptions {
		SDKCaptureOptions(mode: .viewport, clipRect: clipRect, targetPixelSize: targetPixelSize)
	}

	static var fullPage: SDKCaptureOptions {
		SDKCaptureOptions(mode: .fullPage)
	}

	static func portrait(
		width: Int32 = 0,
		height: Int32 = 0,
		deviceScaleFactor: Double = 0.0
	) -> SDKCaptureOptions {
		let size: CGSize? = (width > 0 || height > 0)
			? CGSize(width: CGFloat(width), height: CGFloat(height))
			: nil
		return SDKCaptureOptions(
			mode: .portrait,
			portraitSize: size,
			deviceScaleFactor: deviceScaleFactor
		)
	}

	func makeCOptions() -> ri_capture_options {
		var options = ri_capture_options()
		options.struct_size = UInt32(MemoryLayout<ri_capture_options>.size)
		options.mode = mode.cValue
		if let clipRect {
			options.clip_x = Double(clipRect.origin.x)
			options.clip_y = Double(clipRect.origin.y)
			options.clip_width = Double(clipRect.size.width)
			options.clip_height = Double(clipRect.size.height)
		}
		if let portraitSize {
			options.portrait_width = Int32(portraitSize.width.rounded())
			options.portrait_height = Int32(portraitSize.height.rounded())
		}
		options.device_scale_factor = deviceScaleFactor
		if let targetPixelSize, targetPixelSize.width > 0, targetPixelSize.height > 0 {
			options.target_pixel_width = Int32(targetPixelSize.width.rounded())
			options.target_pixel_height = Int32(targetPixelSize.height.rounded())
		}
		return options
	}
}

struct SDKCaptureResult: Equatable, Sendable {
	let tab: ri_handle
	let requestID: UInt64
	let status: ri_status
	let pngData: Data
	let pixelWidth: Int
	let pixelHeight: Int

	var isSuccess: Bool {
		status == RI_OK && !pngData.isEmpty
	}

	init(
		tab: ri_handle,
		requestID: UInt64,
		status: ri_status,
		pngData: Data = Data(),
		pixelWidth: Int = 0,
		pixelHeight: Int = 0
	) {
		self.tab = tab
		self.requestID = requestID
		self.status = status
		self.pngData = pngData
		self.pixelWidth = pixelWidth
		self.pixelHeight = pixelHeight
	}

	init?(cResult: ri_capture_result) {
		guard Int(cResult.struct_size) >= MemoryLayout<ri_capture_result>.size else {
			return nil
		}
		self.tab = cResult.tab
		self.requestID = cResult.request_id
		self.status = cResult.status
		if let png = cResult.png, cResult.png_size > 0 {
			self.pngData = Data(bytes: png, count: cResult.png_size)
		} else {
			self.pngData = Data()
		}
		self.pixelWidth = Int(cResult.pixel_width)
		self.pixelHeight = Int(cResult.pixel_height)
	}
}

enum SDKSecurityState: Equatable, Hashable, CaseIterable, Sendable {
	case local
	case secure
	case mixed
	case insecure

	init(cState: ri_security_state) {
		switch cState {
		case RI_SECURITY_STATE_LOCAL: self = .local
		case RI_SECURITY_STATE_SECURE: self = .secure
		case RI_SECURITY_STATE_MIXED: self = .mixed
		case RI_SECURITY_STATE_INSECURE: self = .insecure
		default: self = .insecure
		}
	}

	var cValue: ri_security_state {
		switch self {
		case .local: return RI_SECURITY_STATE_LOCAL
		case .secure: return RI_SECURITY_STATE_SECURE
		case .mixed: return RI_SECURITY_STATE_MIXED
		case .insecure: return RI_SECURITY_STATE_INSECURE
		}
	}
}

struct SDKSecurityInfo: Equatable, Sendable {
	let state: SDKSecurityState
	let hasCertError: Bool
	let hasMixedContent: Bool
	let certStatus: UInt32
	let subjectName: String
	let issuerName: String
	let validStart: Date?
	let validExpiry: Date?
	let derCertificates: [Data]

	var hasCertificateChain: Bool {
		!derCertificates.isEmpty
	}

	init(
		state: SDKSecurityState = .local,
		hasCertError: Bool = false,
		hasMixedContent: Bool = false,
		certStatus: UInt32 = 0,
		subjectName: String = "",
		issuerName: String = "",
		validStart: Date? = nil,
		validExpiry: Date? = nil,
		derCertificates: [Data] = []
	) {
		self.state = state
		self.hasCertError = hasCertError
		self.hasMixedContent = hasMixedContent
		self.certStatus = certStatus
		self.subjectName = subjectName
		self.issuerName = issuerName
		self.validStart = validStart
		self.validExpiry = validExpiry
		self.derCertificates = derCertificates
	}

	init?(cInfo: ri_security_info) {
		guard Int(cInfo.struct_size) >= MemoryLayout<ri_security_info>.size else {
			return nil
		}
		self.state = SDKSecurityState(cState: cInfo.state)
		self.hasCertError = cInfo.has_cert_error != 0
		self.hasMixedContent = cInfo.has_mixed_content != 0
		self.certStatus = cInfo.cert_status
		self.subjectName = cInfo.subject_name.map { String(cString: $0) } ?? ""
		self.issuerName = cInfo.issuer_name.map { String(cString: $0) } ?? ""
		self.validStart = cInfo.valid_start_us != 0
			? Date(timeIntervalSince1970: Double(cInfo.valid_start_us) / 1_000_000.0)
			: nil
		self.validExpiry = cInfo.valid_expiry_us != 0
			? Date(timeIntervalSince1970: Double(cInfo.valid_expiry_us) / 1_000_000.0)
			: nil
		var certs: [Data] = []
		if let rawCerts = cInfo.certificates, cInfo.cert_count > 0 {
			certs.reserveCapacity(cInfo.cert_count)
			let buffer = UnsafeBufferPointer(start: rawCerts, count: cInfo.cert_count)
			for cert in buffer {
				if let der = cert.der, cert.der_size > 0 {
					certs.append(Data(bytes: der, count: cert.der_size))
				}
			}
		}
		self.derCertificates = certs
	}

	func makeSecCertificates() -> [SecCertificate] {
		derCertificates.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
	}
}

struct SDKNavigationEntry: Equatable, Identifiable, Sendable {
	let index: Int
	let title: String
	let url: String

	var id: Int { index }

	var displayTitle: String {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty { return trimmed }
		if let host = URL(string: url)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return url
	}

	init(index: Int, title: String, url: String) {
		self.index = index
		self.title = title
		self.url = url
	}

	init(cEntry: ri_navigation_entry) {
		self.index = Int(cEntry.index)
		self.title = cEntry.title.map { String(cString: $0) } ?? ""
		self.url = cEntry.url.map { String(cString: $0) } ?? ""
	}
}

struct SDKNavigationStack: Equatable, Sendable {
	let currentIndex: Int
	let entries: [SDKNavigationEntry]

	static let empty = SDKNavigationStack(currentIndex: -1, entries: [])

	var backEntries: [SDKNavigationEntry] {
		guard currentIndex > 0 else { return [] }
		return entries
			.filter { $0.index < currentIndex }
			.sorted { $0.index > $1.index }
	}

	var forwardEntries: [SDKNavigationEntry] {
		guard currentIndex >= 0 else { return [] }
		return entries
			.filter { $0.index > currentIndex }
			.sorted { $0.index < $1.index }
	}

	init(currentIndex: Int, entries: [SDKNavigationEntry]) {
		self.currentIndex = currentIndex
		self.entries = entries
	}

	init?(cStack: ri_navigation_stack) {
		guard Int(cStack.struct_size) >= MemoryLayout<ri_navigation_stack>.size else {
			return nil
		}
		self.currentIndex = Int(cStack.current_index)
		var parsed: [SDKNavigationEntry] = []
		if let rawEntries = cStack.entries, cStack.entry_count > 0 {
			parsed.reserveCapacity(cStack.entry_count)
			let buffer = UnsafeBufferPointer(start: rawEntries, count: cStack.entry_count)
			for entry in buffer {
				parsed.append(SDKNavigationEntry(cEntry: entry))
			}
		}
		self.entries = parsed
	}
}

struct SDKNavigationData: Equatable, Sendable {
	let documentEpoch: UInt64
	let isSameDocument: Bool
	let isErrorPage: Bool
	let netErrorCode: Int32

	init(
		documentEpoch: UInt64 = 0,
		isSameDocument: Bool = false,
		isErrorPage: Bool = false,
		netErrorCode: Int32 = 0
	) {
		self.documentEpoch = documentEpoch
		self.isSameDocument = isSameDocument
		self.isErrorPage = isErrorPage
		self.netErrorCode = netErrorCode
	}

	init?(cData: ri_navigation_data) {
		guard Int(cData.struct_size) >= MemoryLayout<ri_navigation_data>.size else {
			return nil
		}
		self.documentEpoch = cData.document_epoch
		self.isSameDocument = cData.is_same_document != 0
		self.isErrorPage = cData.is_error_page != 0
		self.netErrorCode = cData.net_error_code
	}
}

struct SDKThemeColor: Equatable, Sendable {
	let hasColor: Bool
	let r: UInt8
	let g: UInt8
	let b: UInt8
	let a: UInt8

	var nsColor: NSColor? {
		guard hasColor, a > 0 else { return nil }
		return NSColor(
			srgbRed: CGFloat(r) / 255.0,
			green: CGFloat(g) / 255.0,
			blue: CGFloat(b) / 255.0,
			alpha: CGFloat(a) / 255.0
		)
	}

	init(hasColor: Bool, r: UInt8 = 0, g: UInt8 = 0, b: UInt8 = 0, a: UInt8 = 0) {
		self.hasColor = hasColor
		self.r = r
		self.g = g
		self.b = b
		self.a = a
	}

	init?(cColor: ri_theme_color) {
		guard Int(cColor.struct_size) >= MemoryLayout<ri_theme_color>.size else {
			return nil
		}
		self.hasColor = cColor.has_color != 0
		self.r = cColor.r
		self.g = cColor.g
		self.b = cColor.b
		self.a = cColor.a
	}
}

private final class CaptureLiveToken {
	weak var bridge: SDKBridge?
	let tab: ri_handle
	let requestID: UInt64
	var isCancelled = false

	init(bridge: SDKBridge, tab: ri_handle, requestID: UInt64) {
		self.bridge = bridge
		self.tab = tab
		self.requestID = requestID
	}
}

private enum CaptureTokenRegistry {
	private static let lock = NSLock()
	private static var nextTokenID: UInt = 1
	private static var tokens: [UInt: CaptureLiveToken] = [:]

	static func register(_ token: CaptureLiveToken) -> UInt {
		lock.lock()
		defer { lock.unlock() }
		var id = nextTokenID
		nextTokenID &+= 1
		if nextTokenID == 0 {
			nextTokenID = 1
		}
		if id == 0 {
			id = 1
			nextTokenID = 2
		}
		tokens[id] = token
		return id
	}

	static func take(_ tokenID: UInt) -> CaptureLiveToken? {
		lock.lock()
		defer { lock.unlock() }
		return tokens.removeValue(forKey: tokenID)
	}

	static func cancelAndRemove(_ tokenID: UInt) {
		lock.lock()
		let removed = tokens.removeValue(forKey: tokenID)
		removed?.isCancelled = true
		lock.unlock()
	}
}

final class SDKBridge {
	private struct PendingCapture {
		let tab: ri_handle
		let tokenID: UInt
		let completion: (SDKCaptureResult) -> Void
	}

	enum PendingImportKind: Equatable, Sendable {
		case browserImport
		case searchEngineSync
	}

	struct PendingImport {
		let profile: ri_handle
		let requestID: UInt64
		let tokenID: UInt
		let kind: PendingImportKind
		let completion: (SDKImportBatchResult) -> Void
	}

	let api: UnsafePointer<ri_api_v2>
	let reportedCapabilities: UInt64?

	private var nextCaptureRequestID: UInt64 = 1
	private var pendingCaptures: [UInt64: PendingCapture] = [:]
	private let pendingImportsLock = NSLock()
	private var pendingImports: [UInt: PendingImport] = [:]
	private var isInvalidated = false
	var importCompletionScheduler: ((@escaping () -> Void) -> Void)?

	init(api: UnsafePointer<ri_api_v2>) {
		self.api = api
		if Self.apiStructHasField(api, \.get_info), let getInfo = api.pointee.get_info {
			var info = ri_sdk_info()
			info.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			if getInfo(&info) == RI_OK {
				self.reportedCapabilities = info.capabilities
			} else {
				self.reportedCapabilities = 0
			}
		} else {
			self.reportedCapabilities = nil
		}
	}

	deinit {
		invalidate()
	}

	static func apiStructHasField<T>(
		_ api: UnsafePointer<ri_api_v2>,
		_ keyPath: KeyPath<ri_api_v2, T>
	) -> Bool {
		EngineGateway.apiStructHasField(api, keyPath)
	}

	func hasAPIField<T>(_ keyPath: KeyPath<ri_api_v2, T>) -> Bool {
		Self.apiStructHasField(api, keyPath)
	}

	func hasCapability(_ capability: UInt64) -> Bool {
		guard let reportedCapabilities else { return true }
		return (reportedCapabilities & capability) != 0
	}

	func hasCapability(_ capability: UInt32) -> Bool {
		hasCapability(UInt64(capability))
	}

	var hasDevToolsPanelsAPI: Bool {
		hasAPIField(\.tab_devtools_action)
			&& hasCapability(UInt32(RI_CAP_DEVTOOLS_PANELS))
			&& api.pointee.tab_devtools_action != nil
	}

	var hasPageCaptureAPI: Bool {
		hasAPIField(\.tab_capture_page)
			&& hasCapability(UInt32(RI_CAP_PAGE_CAPTURE))
			&& api.pointee.tab_capture_page != nil
	}

	var hasSecurityInfoAPI: Bool {
		hasAPIField(\.tab_get_security_info)
			&& hasCapability(UInt32(RI_CAP_SECURITY_INFO))
			&& api.pointee.tab_get_security_info != nil
	}

	var hasNavigationStackAPI: Bool {
		hasAPIField(\.tab_get_navigation_stack)
			&& hasCapability(UInt32(RI_CAP_NAVIGATION_STACK))
			&& api.pointee.tab_get_navigation_stack != nil
	}

	var hasGoToNavigationIndexAPI: Bool {
		hasAPIField(\.tab_go_to_navigation_index)
			&& hasCapability(UInt32(RI_CAP_NAVIGATION_STACK))
			&& api.pointee.tab_go_to_navigation_index != nil
	}

	var hasDevToolsHostingAPI: Bool {
		hasAPIField(\.tab_devtools_execute_edit_command)
			&& hasCapability(UInt32(RI_CAP_DEVTOOLS_HOSTING))
			&& api.pointee.tab_get_devtools_state != nil
			&& api.pointee.tab_attach_devtools != nil
			&& api.pointee.tab_set_devtools_visible != nil
			&& api.pointee.tab_focus_devtools != nil
			&& api.pointee.tab_devtools_set_dock_side != nil
			&& api.pointee.tab_devtools_execute_edit_command != nil
	}

	var hasCancelCaptureAPI: Bool {
		hasAPIField(\.tab_cancel_capture)
			&& hasCapability(UInt32(RI_CAP_PAGE_CAPTURE))
			&& api.pointee.tab_cancel_capture != nil
	}

	var hasProfileDeleteDataAPI: Bool {
		hasAPIField(\.profile_delete_data)
			&& api.pointee.profile_delete_data != nil
	}

	var hasExitFullscreenAPI: Bool {
		hasAPIField(\.tab_exit_fullscreen)
			&& api.pointee.tab_exit_fullscreen != nil
	}

	var hasPermissionDismissAPI: Bool {
		hasCapability(UInt32(RI_CAP_PERMISSION_DISMISS))
	}

	var hasThemeColorAPI: Bool {
		hasAPIField(\.tab_get_theme_color)
			&& hasCapability(UInt32(RI_CAP_THEME_COLOR))
			&& api.pointee.tab_get_theme_color != nil
	}

	var hasOmnibarMetadataAPI: Bool {
		hasCapability(UInt32(RI_CAP_OMNIBAR_METADATA))
	}

	var hasCaptureResizeAPI: Bool {
		hasPageCaptureAPI && hasCapability(UInt32(RI_CAP_CAPTURE_RESIZE))
	}

	var hasDockMenuAPI: Bool {
		hasAPIField(\.set_dock_menu_callback)
			&& hasCapability(UInt64(RI_CAP_DOCK_MENU))
			&& api.pointee.set_dock_menu_callback != nil
	}

	var hasWindowHostAPI: Bool {
		hasAPIField(\.window_sync_tabs)
			&& hasCapability(UInt64(RI_CAP_WINDOW_HOST))
			&& api.pointee.window_register != nil
			&& api.pointee.window_unregister != nil
			&& api.pointee.window_set_active != nil
			&& api.pointee.window_sync_tabs != nil
	}

	// Extended 64-bit capability constants forwarded from `EngineCapabilities`.
	static let capabilityNavigationLifecycle: UInt64 = EngineCapabilities.navigationLifecycle
	static let capabilityEditableState: UInt64 = EngineCapabilities.editableState
	static let capabilityHTTPAuth: UInt64 = EngineCapabilities.httpAuth
	static let capabilityJsDialogs: UInt64 = EngineCapabilities.jsDialogs
	static let capabilityColorChooser: UInt64 = EngineCapabilities.colorChooser
	static let capabilityPictureInPicture: UInt64 = EngineCapabilities.pictureInPicture
	static let capabilitySavePage: UInt64 = EngineCapabilities.savePage
	static let capabilityDownloadPrefs: UInt64 = EngineCapabilities.downloadPrefs
	static let capabilityPasswordPrompts: UInt64 = EngineCapabilities.passwordPrompts
	static let capabilityAutofillPrompts: UInt64 = EngineCapabilities.autofillPrompts

	var hasNavigationLifecycleAPI: Bool {
		guard let reportedCapabilities else { return false }
		return (reportedCapabilities & Self.capabilityNavigationLifecycle) != 0
	}

	var hasEditableStateAPI: Bool {
		hasAPIField(\.tab_is_focused_element_editable)
			&& (reportedCapabilities.map { ($0 & Self.capabilityEditableState) != 0 } ?? false)
			&& api.pointee.tab_is_focused_element_editable != nil
	}

	var hasHTTPAuthAPI: Bool {
		hasAPIField(\.tab_respond_auth)
			&& hasCapability(Self.capabilityHTTPAuth)
			&& api.pointee.tab_respond_auth != nil
	}

	var hasJsDialogsAPI: Bool {
		hasAPIField(\.tab_dispatch_beforeunload)
			&& hasCapability(Self.capabilityJsDialogs)
			&& api.pointee.tab_respond_js_dialog != nil
			&& api.pointee.tab_need_beforeunload != nil
			&& api.pointee.tab_dispatch_beforeunload != nil
	}

	var hasPictureInPictureAPI: Bool {
		hasAPIField(\.tab_exit_picture_in_picture)
			&& hasCapability(Self.capabilityPictureInPicture)
			&& api.pointee.tab_is_picture_in_picture != nil
			&& api.pointee.tab_exit_picture_in_picture != nil
	}

	var hasSavePageAPI: Bool {
		hasAPIField(\.tab_save_page)
			&& hasCapability(Self.capabilitySavePage)
			&& api.pointee.tab_save_page != nil
	}

	var hasDownloadPrefsAPI: Bool {
		hasAPIField(\.profile_set_download_prefs)
			&& hasCapability(Self.capabilityDownloadPrefs)
			&& api.pointee.profile_get_download_prefs != nil
			&& api.pointee.profile_set_download_prefs != nil
	}

	var hasPasswordPromptsAPI: Bool {
		hasAPIField(\.tab_respond_password_prompt)
			&& hasCapability(Self.capabilityPasswordPrompts)
			&& api.pointee.tab_respond_password_prompt != nil
	}

	var hasAutofillPromptsAPI: Bool {
		hasAPIField(\.tab_respond_autofill_prompt)
			&& hasCapability(Self.capabilityAutofillPrompts)
			&& api.pointee.tab_respond_autofill_prompt != nil
	}

	var hasPendingCaptures: Bool {
		!pendingCaptures.isEmpty
	}

	var hasPendingImports: Bool {
		pendingImportsLock.lock()
		defer { pendingImportsLock.unlock() }
		return !pendingImports.isEmpty
	}

	var isBridgeInvalidated: Bool {
		pendingImportsLock.lock()
		defer { pendingImportsLock.unlock() }
		return isInvalidated
	}

	@discardableResult
	func registerPendingImport(
		profile: ri_handle,
		requestID: UInt64,
		tokenID: UInt,
		kind: PendingImportKind = .browserImport,
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> Bool {
		pendingImportsLock.lock()
		defer { pendingImportsLock.unlock() }
		guard !isInvalidated else { return false }
		pendingImports[tokenID] = PendingImport(
			profile: profile,
			requestID: requestID,
			tokenID: tokenID,
			kind: kind,
			completion: completion
		)
		return true
	}

	@discardableResult
	func takePendingImport(tokenID: UInt) -> PendingImport? {
		pendingImportsLock.lock()
		defer { pendingImportsLock.unlock() }
		return pendingImports.removeValue(forKey: tokenID)
	}

	func deliverImportCompletion(
		_ result: SDKImportBatchResult,
		completion: @escaping (SDKImportBatchResult) -> Void
	) {
		if let scheduler = importCompletionScheduler {
			scheduler {
				completion(result)
			}
		} else {
			completion(result)
		}
	}

	func takePendingImports(requestID: UInt64, kind: PendingImportKind = .browserImport) -> [PendingImport] {
		pendingImportsLock.lock()
		defer { pendingImportsLock.unlock() }
		let matchingKeys = pendingImports.compactMap { key, value in
			(value.requestID == requestID && value.kind == kind) ? key : nil
		}
		var removed: [PendingImport] = []
		removed.reserveCapacity(matchingKeys.count)
		for key in matchingKeys {
			if let entry = pendingImports.removeValue(forKey: key) {
				removed.append(entry)
			}
		}
		return removed
	}

	func hasPendingCapture(forTab tab: ri_handle) -> Bool {
		pendingCaptures.values.contains { $0.tab == tab }
	}

	static func eventHasField<T>(_ event: ri_event, _ keyPath: KeyPath<ri_event, T>) -> Bool {
		guard let offset = MemoryLayout<ri_event>.offset(of: keyPath) else { return false }
		return Int(event.struct_size) >= offset + MemoryLayout<T>.size
	}

	static func eventHasFaviconFields(_ event: ri_event) -> Bool {
		eventHasField(event, \.favicon_png_size)
	}

	static func devToolsState(from event: ri_event) -> SDKDevToolsState? {
		guard eventHasField(event, \.devtools),
		      let rawState = event.devtools else {
			return nil
		}
		return SDKDevToolsState(cState: rawState.pointee)
	}

	static func themeColor(from event: ri_event) -> SDKThemeColor? {
		guard eventHasField(event, \.theme_color),
		      let rawColor = event.theme_color else {
			return nil
		}
		return SDKThemeColor(cColor: rawColor.pointee)
	}

	static func navigationData(from event: ri_event) -> SDKNavigationData? {
		guard eventHasField(event, \.navigation),
		      let rawData = event.navigation else {
			return nil
		}
		return SDKNavigationData(cData: rawData.pointee)
	}

	static func faviconPageURL(from event: ri_event) -> String? {
		guard eventHasField(event, \.page_url),
		      let cURL = event.page_url else {
			return nil
		}
		let url = String(cString: cURL).trimmingCharacters(in: .whitespacesAndNewlines)
		return url.isEmpty ? nil : url
	}

	static func authChallenge(from event: ri_event) -> SDKAuthChallenge? {
		guard eventHasField(event, \.auth_challenge),
		      let raw = event.auth_challenge else {
			return nil
		}
		return SDKAuthChallenge(cData: raw.pointee)
	}

	static func jsDialog(from event: ri_event) -> SDKJsDialog? {
		guard eventHasField(event, \.js_dialog),
		      let raw = event.js_dialog else {
			return nil
		}
		return SDKJsDialog(cData: raw.pointee)
	}

	static func passwordPrompt(from event: ri_event) -> SDKPasswordPrompt? {
		guard eventHasField(event, \.password_prompt),
		      let raw = event.password_prompt else {
			return nil
		}
		return SDKPasswordPrompt(requestID: event.request_id, tabHandle: event.tab, cData: raw.pointee)
	}

	static func autofillPrompt(from event: ri_event) -> SDKAutofillPrompt? {
		guard eventHasField(event, \.autofill_prompt),
		      let raw = event.autofill_prompt else {
			return nil
		}
		return SDKAutofillPrompt(requestID: event.request_id, tabHandle: event.tab, cData: raw.pointee)
	}

	@discardableResult
	func respondAuth(
		requestID: UInt64,
		accept: Bool,
		username: String? = nil,
		password: String? = nil
	) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasHTTPAuthAPI, let fn = api.pointee.tab_respond_auth else {
			return RI_UNSUPPORTED
		}
		if accept {
			let user = username ?? ""
			let pass = password ?? ""
			return user.withCString { cUser in
				pass.withCString { cPass in
					fn(requestID, 1, cUser, cPass)
				}
			}
		}
		return fn(requestID, 0, nil, nil)
	}

	@discardableResult
	func respondJsDialog(
		requestID: UInt64,
		accept: Bool,
		promptText: String? = nil
	) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasJsDialogsAPI, let fn = api.pointee.tab_respond_js_dialog else {
			return RI_UNSUPPORTED
		}
		if let promptText {
			return promptText.withCString { cText in
				fn(requestID, accept ? 1 : 0, cText)
			}
		}
		return fn(requestID, accept ? 1 : 0, nil)
	}

	func needBeforeUnload(forTab tab: ri_handle) -> Bool {
		guard !isInvalidated, tab != 0 else { return false }
		guard hasJsDialogsAPI, let fn = api.pointee.tab_need_beforeunload else {
			return false
		}
		var needed: Int32 = 0
		guard fn(tab, &needed) == RI_OK else { return false }
		return needed != 0
	}

	@discardableResult
	func dispatchBeforeUnload(forTab tab: ri_handle, autoCancel: Bool = false) -> ri_status {
		guard !isInvalidated, tab != 0 else { return RI_NOT_READY }
		guard hasJsDialogsAPI, let fn = api.pointee.tab_dispatch_beforeunload else {
			return RI_UNSUPPORTED
		}
		return fn(tab, autoCancel ? 1 : 0)
	}

	func isPictureInPicture(forTab tab: ri_handle) -> Bool? {
		guard !isInvalidated, tab != 0 else { return nil }
		guard hasPictureInPictureAPI, let fn = api.pointee.tab_is_picture_in_picture else {
			return nil
		}
		var isPiP: Int32 = 0
		guard fn(tab, &isPiP) == RI_OK else { return nil }
		return isPiP != 0
	}

	@discardableResult
	func exitPictureInPicture(forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated, tab != 0 else { return RI_NOT_READY }
		guard hasPictureInPictureAPI, let fn = api.pointee.tab_exit_picture_in_picture else {
			return RI_UNSUPPORTED
		}
		return fn(tab)
	}

	@discardableResult
	func savePage(
		forTab tab: ri_handle,
		mainFilePath: String,
		resourcesDir: String?,
		saveType: ri_save_page_type
	) -> ri_status {
		guard !isInvalidated, tab != 0 else { return RI_NOT_READY }
		guard hasSavePageAPI, let fn = api.pointee.tab_save_page else {
			return RI_UNSUPPORTED
		}
		return mainFilePath.withCString { cMain in
			if let resourcesDir, !resourcesDir.isEmpty {
				return resourcesDir.withCString { cRes in
					fn(tab, cMain, cRes, saveType)
				}
			}
			return fn(tab, cMain, nil, saveType)
		}
	}

	func getDownloadPrefs(forProfile profile: ri_handle) -> SDKDownloadPrefs? {
		guard !isInvalidated, profile != 0 else { return nil }
		guard hasDownloadPrefsAPI, let fn = api.pointee.profile_get_download_prefs else {
			return nil
		}
		var needed: Int = 0
		var promptFlag: Int32 = 0
		let probeStatus = fn(profile, nil, 0, &needed, &promptFlag)
		guard probeStatus == RI_OK else { return nil }
		var dir = ""
		if needed > 0 {
			var buf = [CChar](repeating: 0, count: needed + 1)
			var written: Int = 0
			let status = buf.withUnsafeMutableBufferPointer { ptr in
				fn(profile, ptr.baseAddress, ptr.count, &written, &promptFlag)
			}
			guard status == RI_OK else { return nil }
			dir = String(cString: buf)
		}
		return SDKDownloadPrefs(directory: dir, promptForDownload: promptFlag != 0)
	}

	@discardableResult
	func setDownloadPrefs(
		forProfile profile: ri_handle,
		downloadDir: String?,
		promptForDownload: Int32
	) -> ri_status {
		guard !isInvalidated, profile != 0 else { return RI_NOT_READY }
		guard hasDownloadPrefsAPI, let fn = api.pointee.profile_set_download_prefs else {
			return RI_UNSUPPORTED
		}
		if let downloadDir {
			return downloadDir.withCString { cDir in
				fn(profile, cDir, promptForDownload)
			}
		}
		return fn(profile, nil, promptForDownload)
	}

	@discardableResult
	func respondPasswordPrompt(
		requestID: UInt64,
		decision: ri_password_prompt_decision,
		editedUsername: String? = nil
	) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasPasswordPromptsAPI, let fn = api.pointee.tab_respond_password_prompt else {
			return RI_UNSUPPORTED
		}
		if let editedUsername {
			return editedUsername.withCString { cUser in
				fn(requestID, decision, cUser)
			}
		}
		return fn(requestID, decision, nil)
	}

	@discardableResult
	func respondAutofillPrompt(
		requestID: UInt64,
		decision: ri_autofill_prompt_decision
	) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasAutofillPromptsAPI, let fn = api.pointee.tab_respond_autofill_prompt else {
			return RI_UNSUPPORTED
		}
		return fn(requestID, decision)
	}

	@discardableResult
	func setDockMenuCallback(
		_ callback: ri_dock_menu_callback?,
		context: UnsafeMutableRawPointer?
	) -> ri_status {
		guard hasDockMenuAPI, let fn = api.pointee.set_dock_menu_callback else {
			return RI_UNSUPPORTED
		}
		return fn(callback, context)
	}

	func registerWindow(
		profile: ri_handle,
		nativeWindow: NSWindow?
	) -> (handle: ri_handle, status: ri_status) {
		guard !isInvalidated else { return (0, RI_NOT_READY) }
		guard hasWindowHostAPI, let fn = api.pointee.window_register else {
			return (0, RI_UNSUPPORTED)
		}
		var outHandle: ri_handle = 0
		let windowPtr = nativeWindow.map { Unmanaged.passUnretained($0).toOpaque() }
		let status = fn(profile, windowPtr, &outHandle)
		return (status == RI_OK ? outHandle : 0, status)
	}

	@discardableResult
	func unregisterWindow(_ windowHandle: ri_handle) -> ri_status {
		guard windowHandle != 0 else { return RI_INVALID_HANDLE }
		guard hasWindowHostAPI, let fn = api.pointee.window_unregister else {
			return RI_UNSUPPORTED
		}
		return fn(windowHandle)
	}

	@discardableResult
	func setWindowActive(_ windowHandle: ri_handle, active: Bool) -> ri_status {
		guard !isInvalidated, windowHandle != 0 else { return RI_NOT_READY }
		guard hasWindowHostAPI, let fn = api.pointee.window_set_active else {
			return RI_UNSUPPORTED
		}
		return fn(windowHandle, active ? 1 : 0)
	}

	@discardableResult
	func syncWindowTabs(
		_ windowHandle: ri_handle,
		tabs: [ri_handle],
		activeTab: ri_handle
	) -> ri_status {
		guard !isInvalidated, windowHandle != 0 else { return RI_NOT_READY }
		guard hasWindowHostAPI, let fn = api.pointee.window_sync_tabs else {
			return RI_UNSUPPORTED
		}
		if tabs.isEmpty {
			return fn(windowHandle, nil, 0, activeTab)
		}
		return tabs.withUnsafeBufferPointer { buffer in
			fn(windowHandle, buffer.baseAddress, buffer.count, activeTab)
		}
	}

	func isFocusedElementEditable(forTab tab: ri_handle) -> Bool? {
		guard !isInvalidated, tab != 0 else { return nil }
		guard hasEditableStateAPI, let fn = api.pointee.tab_is_focused_element_editable else {
			return nil
		}
		var isEditable: Int32 = 0
		let status = fn(tab, &isEditable)
		guard status == RI_OK else { return nil }
		return isEditable != 0
	}

	func queryDevToolsState(forTab tab: ri_handle) -> (state: SDKDevToolsState?, status: ri_status) {
		guard !isInvalidated else { return (nil, RI_NOT_READY) }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_get_devtools_state else {
			return (nil, RI_UNSUPPORTED)
		}
		var rawState = ri_devtools_state()
		rawState.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
		let status = fn(tab, &rawState)
		guard status == RI_OK else {
			return (nil, status)
		}
		return (SDKDevToolsState(cState: rawState), status)
	}

	func devToolsState(forTab tab: ri_handle) -> SDKDevToolsState? {
		queryDevToolsState(forTab: tab).state
	}

	@discardableResult
	func attachDevTools(forTab tab: ri_handle, to parentView: NSView?) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_attach_devtools else {
			return RI_UNSUPPORTED
		}
		let parentPtr = parentView.map { Unmanaged.passUnretained($0).toOpaque() }
		return fn(tab, parentPtr)
	}

	@discardableResult
	func setDevToolsVisible(_ visible: Bool, forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_set_devtools_visible else {
			return RI_UNSUPPORTED
		}
		return fn(tab, visible ? 1 : 0)
	}

	@discardableResult
	func focusDevTools(forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_focus_devtools else {
			return RI_UNSUPPORTED
		}
		return fn(tab)
	}

	@discardableResult
	func setDevToolsDockSide(_ dockSide: SDKDevToolsDockSide, forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_devtools_set_dock_side else {
			return RI_UNSUPPORTED
		}
		return fn(tab, dockSide.cValue)
	}

	@discardableResult
	func executeDevToolsEditCommand(_ command: String, forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsHostingAPI, let fn = api.pointee.tab_devtools_execute_edit_command else {
			return RI_UNSUPPORTED
		}
		return command.withCString { fn(tab, $0) }
	}

	@discardableResult
	func cancelCapture(forTab tab: ri_handle, requestID: UInt64 = 0) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		if requestID != 0 {
			if let pending = pendingCaptures[requestID], pending.tab == tab {
				pendingCaptures.removeValue(forKey: requestID)
				CaptureTokenRegistry.cancelAndRemove(pending.tokenID)
			}
		} else {
			let matchingIDs = pendingCaptures
				.filter { $0.value.tab == tab }
				.map(\.key)
			for id in matchingIDs {
				if let pending = pendingCaptures.removeValue(forKey: id) {
					CaptureTokenRegistry.cancelAndRemove(pending.tokenID)
				}
			}
		}
		guard hasCancelCaptureAPI, let fn = api.pointee.tab_cancel_capture else {
			return RI_UNSUPPORTED
		}
		return fn(tab, requestID)
	}

	@discardableResult
	func deleteProfileData(profileKey: String) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasProfileDeleteDataAPI, let fn = api.pointee.profile_delete_data else {
			return RI_UNSUPPORTED
		}
		return profileKey.withCString { fn($0) }
	}

	@discardableResult
	func exitFullscreen(forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasExitFullscreenAPI, let fn = api.pointee.tab_exit_fullscreen else {
			return RI_UNSUPPORTED
		}
		return fn(tab)
	}

	func queryThemeColor(forTab tab: ri_handle) -> (color: SDKThemeColor?, status: ri_status) {
		guard !isInvalidated else { return (nil, RI_NOT_READY) }
		guard hasThemeColorAPI, let fn = api.pointee.tab_get_theme_color else {
			return (nil, RI_UNSUPPORTED)
		}
		var rawColor = ri_theme_color()
		rawColor.struct_size = UInt32(MemoryLayout<ri_theme_color>.size)
		let status = fn(tab, &rawColor)
		guard status == RI_OK else {
			return (nil, status)
		}
		return (SDKThemeColor(cColor: rawColor), status)
	}

	func themeColor(forTab tab: ri_handle) -> NSColor? {
		queryThemeColor(forTab: tab).color?.nsColor
	}

	@discardableResult
	func performDevToolsAction(_ action: SDKDevToolsAction, forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasDevToolsPanelsAPI, let fn = api.pointee.tab_devtools_action else {
			return RI_UNSUPPORTED
		}
		return fn(tab, action.cValue)
	}

	@discardableResult
	func capturePage(
		tab: ri_handle,
		options: SDKCaptureOptions,
		completion: @escaping (SDKCaptureResult) -> Void
	) -> (requestID: UInt64, status: ri_status) {
		guard !isInvalidated else { return (0, RI_NOT_READY) }
		guard hasPageCaptureAPI, let fn = api.pointee.tab_capture_page else {
			return (0, RI_UNSUPPORTED)
		}
		let requestID = nextCaptureRequestID
		nextCaptureRequestID &+= 1
		if nextCaptureRequestID == 0 {
			nextCaptureRequestID = 1
		}
		let token = CaptureLiveToken(bridge: self, tab: tab, requestID: requestID)
		let tokenID = CaptureTokenRegistry.register(token)
		pendingCaptures[requestID] = PendingCapture(tab: tab, tokenID: tokenID, completion: completion)
		var cOptions = options.makeCOptions()
		let contextPtr = UnsafeMutableRawPointer(bitPattern: tokenID)
		let status: ri_status = withUnsafePointer(to: &cOptions) { optsPtr in
			fn(tab, requestID, optsPtr, receiveSDKCaptureResult, contextPtr)
		}
		if status != RI_OK {
			pendingCaptures.removeValue(forKey: requestID)
			CaptureTokenRegistry.cancelAndRemove(tokenID)
		}
		return (requestID, status)
	}

	func cancelPendingCaptures(forTab tab: ri_handle) {
		let matchingIDs = pendingCaptures
			.filter { $0.value.tab == tab }
			.map(\.key)
			.sorted()
		for requestID in matchingIDs {
			guard let pending = pendingCaptures.removeValue(forKey: requestID) else { continue }
			CaptureTokenRegistry.cancelAndRemove(pending.tokenID)
			if hasCancelCaptureAPI, let cancelFn = api.pointee.tab_cancel_capture {
				_ = cancelFn(pending.tab, requestID)
			}
			pending.completion(
				SDKCaptureResult(tab: pending.tab, requestID: requestID, status: RI_CANCELLED)
			)
		}
	}

	func invalidate() {
		pendingImportsLock.lock()
		guard !isInvalidated else {
			pendingImportsLock.unlock()
			return
		}
		isInvalidated = true
		let remainingImports = Array(pendingImports.values)
		pendingImports.removeAll()
		pendingImportsLock.unlock()

		let remaining = pendingCaptures
		pendingCaptures.removeAll()
		let cancelFn = hasCancelCaptureAPI ? api.pointee.tab_cancel_capture : nil
		for (requestID, pending) in remaining {
			CaptureTokenRegistry.cancelAndRemove(pending.tokenID)
			if let cancelFn {
				_ = cancelFn(pending.tab, requestID)
			}
		}

		for pending in remainingImports {
			cancelImportToken(pending.tokenID)
			pending.completion(
				SDKImportBatchResult(
					profile: pending.profile,
					requestID: pending.requestID,
					status: RI_CANCELLED
				)
			)
		}
	}

	func querySecurityInfo(forTab tab: ri_handle) -> (info: SDKSecurityInfo?, status: ri_status) {
		guard !isInvalidated else { return (nil, RI_NOT_READY) }
		guard hasSecurityInfoAPI, let fn = api.pointee.tab_get_security_info else {
			return (nil, RI_UNSUPPORTED)
		}
		var captured: SDKSecurityInfo?
		let status: ri_status = withUnsafeMutablePointer(to: &captured) { boxPtr in
			fn(tab, receiveSDKSecurityInfo, boxPtr)
		}
		return (status == RI_OK ? captured : nil, status)
	}

	func securityInfo(forTab tab: ri_handle) -> SDKSecurityInfo? {
		querySecurityInfo(forTab: tab).info
	}

	func queryNavigationStack(forTab tab: ri_handle) -> (stack: SDKNavigationStack?, status: ri_status) {
		guard !isInvalidated else { return (nil, RI_NOT_READY) }
		guard hasNavigationStackAPI, let fn = api.pointee.tab_get_navigation_stack else {
			return (nil, RI_UNSUPPORTED)
		}
		var captured: SDKNavigationStack?
		let status: ri_status = withUnsafeMutablePointer(to: &captured) { boxPtr in
			fn(tab, receiveSDKNavigationStack, boxPtr)
		}
		return (status == RI_OK ? captured : nil, status)
	}

	func navigationStack(forTab tab: ri_handle) -> SDKNavigationStack {
		queryNavigationStack(forTab: tab).stack ?? .empty
	}

	@discardableResult
	func goToNavigationIndex(_ index: Int, forTab tab: ri_handle) -> ri_status {
		guard !isInvalidated else { return RI_NOT_READY }
		guard hasGoToNavigationIndexAPI, let fn = api.pointee.tab_go_to_navigation_index else {
			return RI_UNSUPPORTED
		}
		guard index >= 0, index <= Int(Int32.max) else {
			return RI_INVALID_ARGUMENT
		}
		return fn(tab, Int32(index))
	}

	fileprivate func receiveCaptureResult(_ cResult: ri_capture_result) {
		guard !isInvalidated,
		      let pending = pendingCaptures.removeValue(forKey: cResult.request_id) else {
			return
		}
		if let parsed = SDKCaptureResult(cResult: cResult) {
			pending.completion(parsed)
		} else {
			pending.completion(
				SDKCaptureResult(tab: pending.tab, requestID: cResult.request_id, status: RI_FAILED)
			)
		}
	}
}

private let receiveSDKCaptureResult: ri_capture_callback = { context, result in
	guard let context, let result else { return }
	let tokenID = UInt(bitPattern: context)
	guard let token = CaptureTokenRegistry.take(tokenID),
	      !token.isCancelled,
	      let bridge = token.bridge else {
		return
	}
	bridge.receiveCaptureResult(result.pointee)
}

private let receiveSDKSecurityInfo: ri_security_info_callback = { context, info in
	guard let context, let info else { return }
	let out = context.assumingMemoryBound(to: SDKSecurityInfo?.self)
	out.pointee = SDKSecurityInfo(cInfo: info.pointee)
}

private let receiveSDKNavigationStack: ri_navigation_stack_callback = { context, stack in
	guard let context, let stack else { return }
	let out = context.assumingMemoryBound(to: SDKNavigationStack?.self)
	out.pointee = SDKNavigationStack(cStack: stack.pointee)
}
