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

	init(
		mode: SDKCaptureMode = .viewport,
		clipRect: CGRect? = nil,
		portraitSize: CGSize? = nil,
		deviceScaleFactor: Double = 0.0
	) {
		self.mode = mode
		self.clipRect = clipRect
		self.portraitSize = portraitSize
		self.deviceScaleFactor = deviceScaleFactor
	}

	static func viewport(clipRect: CGRect? = nil) -> SDKCaptureOptions {
		SDKCaptureOptions(mode: .viewport, clipRect: clipRect)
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

final class SDKBridge {
	private struct PendingCapture {
		let tab: ri_handle
		let completion: (SDKCaptureResult) -> Void
	}

	let api: UnsafePointer<ri_api_v2>
	let reportedCapabilities: UInt64?

	private var nextCaptureRequestID: UInt64 = 1
	private var pendingCaptures: [UInt64: PendingCapture] = [:]
	private var isInvalidated = false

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
		guard let offset = MemoryLayout<ri_api_v2>.offset(of: keyPath) else { return false }
		return Int(api.pointee.struct_size) >= offset + MemoryLayout<T>.size
	}

	func hasAPIField<T>(_ keyPath: KeyPath<ri_api_v2, T>) -> Bool {
		Self.apiStructHasField(api, keyPath)
	}

	func hasCapability(_ capability: UInt32) -> Bool {
		guard let reportedCapabilities else { return true }
		return (reportedCapabilities & UInt64(capability)) != 0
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

	var hasPendingCaptures: Bool {
		!pendingCaptures.isEmpty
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
		pendingCaptures[requestID] = PendingCapture(tab: tab, completion: completion)
		var cOptions = options.makeCOptions()
		let status: ri_status = withUnsafePointer(to: &cOptions) { optsPtr in
			fn(tab, requestID, optsPtr, receiveSDKCaptureResult, Unmanaged.passUnretained(self).toOpaque())
		}
		if status != RI_OK {
			pendingCaptures.removeValue(forKey: requestID)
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
			pending.completion(
				SDKCaptureResult(tab: pending.tab, requestID: requestID, status: RI_CANCELLED)
			)
		}
	}

	func invalidate() {
		isInvalidated = true
		pendingCaptures.removeAll()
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
	Unmanaged<SDKBridge>.fromOpaque(context).takeUnretainedValue().receiveCaptureResult(result.pointee)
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
