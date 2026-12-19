import AppKit
import UniformTypeIdentifiers

enum DeveloperModeScopeKey: Hashable, Sendable {
	case origin(String)
	case tab(UUID)

	static func forItem(_ item: SidebarItemRecord) -> DeveloperModeScopeKey {
		if let url = item.effectiveURL, let origin = URLCleaner.normalizedOrigin(for: url) {
			return .origin(origin)
		}
		return .tab(item.id)
	}
}

enum PageCaptureKind: String, Equatable, Sendable {
	case portion
	case fullPage
	case portrait

	var filenamePrefix: String {
		switch self {
		case .portion: return "RiArc-Portion"
		case .fullPage: return "RiArc-FullPage"
		case .portrait: return "RiArc-Portrait"
		}
	}

	var copiedToastMessage: String {
		switch self {
		case .portion: return "Captured Portion"
		case .fullPage: return "Captured Full Page"
		case .portrait: return "Captured Portrait"
		}
	}
}

final class LazyCapturePasteboardDataProvider: NSObject, NSPasteboardItemDataProvider {
	private var pngData: Data?
	private(set) var didSynthesizeTIFF = false

	init(pngData: Data) {
		self.pngData = pngData
		super.init()
	}

	@discardableResult
	static func writePNG(_ pngData: Data, to pasteboard: NSPasteboard) -> LazyCapturePasteboardDataProvider {
		let provider = LazyCapturePasteboardDataProvider(pngData: pngData)
		let item = NSPasteboardItem()
		item.setData(pngData, forType: .png)
		item.setDataProvider(provider, forTypes: [.tiff])
		pasteboard.clearContents()
		pasteboard.writeObjects([item])
		return provider
	}

	func pasteboard(
		_ pasteboard: NSPasteboard?,
		item: NSPasteboardItem,
		provideDataForType type: NSPasteboard.PasteboardType
	) {
		guard let pngData else { return }
		if type == .png {
			item.setData(pngData, forType: .png)
		} else if type == .tiff {
			didSynthesizeTIFF = true
			if let tiff = NSImage(data: pngData)?.tiffRepresentation {
				item.setData(tiff, forType: .tiff)
			}
		}
	}

	func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
		pngData = nil
	}
}

private final class StagedCaptureFileStore {
	var fileOrder: [URL] = []
}

final class DeveloperModeAndCaptureController {
	static let sharedIOQueue = DispatchQueue(label: "com.riarc.browser.capture-io", qos: .userInitiated)

	let ioQueue: DispatchQueue
	private let clipboard: ClipboardClient
	private let stagedFileStore = StagedCaptureFileStore()

	private(set) var enabledScopes: Set<DeveloperModeScopeKey> = []
	private(set) var lastCapturedPNGData: Data?
	private(set) var lastCaptureKind: PageCaptureKind?
	private(set) var lastStagedCaptureURL: URL?

	var activePortraitContextTab: ri_handle?
	var activePortraitContextURL: String?
	var cachedPortraitSourceTab: ri_handle?
	var cachedPortraitSourceURL: String?
	var cachedPortraitImage: NSImage?
	var cachedPortraitPNGData: Data?
	private(set) var portraitCaptureGeneration: UInt64 = 0
	var portraitPreviewRequestID: UInt64 = 0

	lazy var copyPNGToPasteboard: (Data) -> Void = { [weak self] pngData in
		self?.clipboard.writePNG(pngData)
	}

	lazy var savePNGToDisk: (Data, String, NSWindow?, @escaping (URL?) -> Void) -> Void = { [ioQueue] pngData, suggestedName, window, completion in
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.png]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = suggestedName
		panel.title = "Save Page Capture"

		let finish: (NSApplication.ModalResponse) -> Void = { response in
			guard response == .OK, let destination = panel.url else {
				completion(nil)
				return
			}
			Self.writePNGToDiskAsync(pngData, to: destination, on: ioQueue, completion: completion)
		}

		if let window, window.isVisible {
			panel.beginSheetModal(for: window, completionHandler: finish)
		} else {
			finish(panel.runModal())
		}
	}

	var captureStagingDirectory: URL = FileManager.default.temporaryDirectory
		.appendingPathComponent("RiArc-Captures", isDirectory: true)
	var maxRetainedStagedCaptures: Int = 10

	init(
		ioQueue: DispatchQueue = DeveloperModeAndCaptureController.sharedIOQueue,
		clipboard: ClipboardClient = DefaultClipboard.make()
	) {
		self.ioQueue = ioQueue
		self.clipboard = clipboard
	}

	static func writePNGToDiskAsync(
		_ pngData: Data,
		to destination: URL,
		on queue: DispatchQueue = DeveloperModeAndCaptureController.sharedIOQueue,
		completion: @escaping (URL?) -> Void
	) {
		queue.async {
			do {
				try pngData.write(to: destination, options: .atomic)
				DispatchQueue.main.async {
					completion(destination)
				}
			} catch {
				NSLog("RiArc: failed to save captured PNG to %@: %@", destination.path, String(describing: error))
				DispatchQueue.main.async {
					completion(nil)
				}
			}
		}
	}

	func waitForPendingIO() {
		ioQueue.sync {}
	}

	static func waitForSharedIO() {
		sharedIOQueue.sync {}
	}

	func hydrateEnabledOrigins(_ origins: Set<String>) {
		for origin in origins where !origin.isEmpty {
			enabledScopes.insert(.origin(origin))
		}
	}

	func isEnabled(for scope: DeveloperModeScopeKey) -> Bool {
		enabledScopes.contains(scope)
	}

	@discardableResult
	func toggle(scope: DeveloperModeScopeKey) -> Bool {
		if enabledScopes.contains(scope) {
			enabledScopes.remove(scope)
			return false
		}
		enabledScopes.insert(scope)
		return true
	}

	func setEnabled(_ enabled: Bool, for scope: DeveloperModeScopeKey) {
		if enabled {
			enabledScopes.insert(scope)
		} else {
			enabledScopes.remove(scope)
		}
	}

	func stagePNGForSharing(
		_ pngData: Data,
		kind: PageCaptureKind,
		urlString: String?,
		timestamp: Date,
		completion: ((URL?) -> Void)? = nil
	) {
		let baseFileName = Self.suggestedFilename(kind: kind, urlString: urlString, timestamp: timestamp)
		let stagingDir = captureStagingDirectory
		let retentionLimit = maxRetainedStagedCaptures
		let store = stagedFileStore
		lastCapturedPNGData = nil
		lastCaptureKind = kind

		ioQueue.async { [weak self] in
			let fm = FileManager.default
			var stagedURL: URL?
			do {
				try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
				let fileURL = Self.uniqueStagedFileURL(baseFileName: baseFileName, in: stagingDir)
				try pngData.write(to: fileURL, options: .atomic)
				store.fileOrder.removeAll { $0.standardizedFileURL == fileURL.standardizedFileURL }
				store.fileOrder.append(fileURL)
				Self.pruneStagedCapturesOnIOQueue(
					in: stagingDir,
					maxFiles: retentionLimit,
					store: store
				)
				stagedURL = fileURL
			} catch {
				NSLog("RiArc: failed to stage capture PNG: %@", String(describing: error))
				stagedURL = nil
			}
			DispatchQueue.main.async {
				self?.lastStagedCaptureURL = stagedURL
				self?.lastCapturedPNGData = nil
				completion?(stagedURL)
			}
		}
	}

	private static func uniqueStagedFileURL(baseFileName: String, in directory: URL) -> URL {
		let fm = FileManager.default
		let initial = directory.appendingPathComponent(baseFileName)
		if !fm.fileExists(atPath: initial.path) {
			return initial
		}
		let stem = (baseFileName as NSString).deletingPathExtension
		let ext = (baseFileName as NSString).pathExtension
		for suffix in 1...1000 {
			let candidateName = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
			let candidate = directory.appendingPathComponent(candidateName)
			if !fm.fileExists(atPath: candidate.path) {
				return candidate
			}
		}
		return directory.appendingPathComponent("\(stem)-\(UUID().uuidString).\(ext)")
	}

	func pruneStagedCaptures(maxFiles: Int? = nil, completion: (() -> Void)? = nil) {
		let limit = max(0, maxFiles ?? maxRetainedStagedCaptures)
		let stagingDir = captureStagingDirectory
		let store = stagedFileStore
		ioQueue.async {
			Self.pruneStagedCapturesOnIOQueue(in: stagingDir, maxFiles: limit, store: store)
			if let completion {
				DispatchQueue.main.async(execute: completion)
			}
		}
	}

	private static func pruneStagedCapturesOnIOQueue(
		in stagingDir: URL,
		maxFiles: Int,
		store: StagedCaptureFileStore
	) {
		let limit = max(0, maxFiles)
		let fm = FileManager.default
		guard fm.fileExists(atPath: stagingDir.path) else {
			store.fileOrder.removeAll()
			return
		}
		store.fileOrder.removeAll { !fm.fileExists(atPath: $0.path) }
		let entries = (try? fm.contentsOfDirectory(
			at: stagingDir,
			includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
			options: [.skipsHiddenFiles]
		)) ?? []
		let managedFiles = entries.filter { url in
			let name = url.lastPathComponent
			return name.hasPrefix("RiArc-") && name.lowercased().hasSuffix(".png")
		}
		guard managedFiles.count > limit else { return }

		let trackedRank = Dictionary(
			uniqueKeysWithValues: store.fileOrder.enumerated().map { ($0.element.standardizedFileURL, $0.offset) }
		)
		let sortedNewestFirst = managedFiles.sorted { lhs, rhs in
			let lhsRank = trackedRank[lhs.standardizedFileURL]
			let rhsRank = trackedRank[rhs.standardizedFileURL]
			if let lhsRank, let rhsRank, lhsRank != rhsRank {
				return lhsRank > rhsRank
			}
			let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
			let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
			if lhsDate != rhsDate {
				return lhsDate > rhsDate
			}
			return lhs.lastPathComponent > rhs.lastPathComponent
		}
		for obsolete in sortedNewestFirst.dropFirst(limit) {
			try? fm.removeItem(at: obsolete)
			store.fileOrder.removeAll { $0.standardizedFileURL == obsolete.standardizedFileURL }
		}
	}

	func cleanupStagedCaptures(completion: (() -> Void)? = nil) {
		lastStagedCaptureURL = nil
		let stagingDir = captureStagingDirectory
		let store = stagedFileStore
		ioQueue.async {
			let fm = FileManager.default
			store.fileOrder.removeAll()
			if fm.fileExists(atPath: stagingDir.path) {
				let entries = (try? fm.contentsOfDirectory(
					at: stagingDir,
					includingPropertiesForKeys: nil,
					options: [.skipsHiddenFiles]
				)) ?? []
				for url in entries {
					let name = url.lastPathComponent
					if name.hasPrefix("RiArc-") && name.lowercased().hasSuffix(".png") {
						try? fm.removeItem(at: url)
					}
				}
				let remaining = (try? fm.contentsOfDirectory(atPath: stagingDir.path)) ?? []
				if remaining.isEmpty {
					try? fm.removeItem(at: stagingDir)
				}
			}
			if let completion {
				DispatchQueue.main.async(execute: completion)
			}
		}
	}

	func renderPortraitPNGAsync(
		fromPNGData pngData: Data,
		backdrop: PortraitBackdropStyle,
		scaleFactor: CGFloat? = nil,
		completion: @escaping (Data?) -> Void
	) {
		ioQueue.async {
			let rendered = PortraitCaptureComposer.renderPNG(
				fromPNGData: pngData,
				backdrop: backdrop,
				scaleFactor: scaleFactor
			)
			DispatchQueue.main.async {
				completion(rendered)
			}
		}
	}

	static func suggestedFilename(kind: PageCaptureKind, urlString: String?, timestamp: Date) -> String {
		let hostSegment: String = {
			guard let urlString,
			      let host = URLComponents(string: urlString)?.host?.lowercased(),
			      !host.isEmpty else {
				return "page"
			}
			let stripped = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			let sanitized = stripped.map { ch -> Character in
				(ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-")) ? ch : "-"
			}
			let result = String(sanitized).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
			return result.isEmpty ? "page" : result
		}()

		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone.current
		formatter.dateFormat = "yyyyMMdd-HHmmss"
		let stamp = formatter.string(from: timestamp)
		return "\(kind.filenamePrefix)-\(hostSegment)-\(stamp).png"
	}

	@discardableResult
	func storePortraitCache(
		tab: ri_handle,
		url: String,
		image: NSImage,
		pngData: Data
	) -> UInt64 {
		portraitCaptureGeneration &+= 1
		cachedPortraitSourceTab = tab
		cachedPortraitSourceURL = url
		cachedPortraitImage = image
		cachedPortraitPNGData = pngData
		return portraitCaptureGeneration
	}

	func clearPortraitCache() {
		portraitCaptureGeneration &+= 1
		cachedPortraitSourceTab = nil
		cachedPortraitSourceURL = nil
		cachedPortraitImage = nil
		cachedPortraitPNGData = nil
		portraitPreviewRequestID = 0
	}

	func clearPortraitCacheIfCurrent(generation: UInt64) {
		guard portraitCaptureGeneration == generation else { return }
		portraitCaptureGeneration &+= 1
		cachedPortraitSourceTab = nil
		cachedPortraitSourceURL = nil
		cachedPortraitImage = nil
		cachedPortraitPNGData = nil
	}

	func reset() {
		enabledScopes.removeAll()
		lastCapturedPNGData = nil
		lastCaptureKind = nil
		lastStagedCaptureURL = nil
		clipboard.releasePendingProviders()
		let store = stagedFileStore
		ioQueue.async {
			store.fileOrder.removeAll()
		}
		activePortraitContextTab = nil
		activePortraitContextURL = nil
		clearPortraitCache()
	}
}

extension BrowserSessionCoordinator {
	func installDeveloperModeAndCaptureHooks() {
		developerModeCaptureController.hydrateEnabledOrigins(preferences.developerModeEnabledOrigins)
		developerModeStateProvider = { [weak self] in
			self?.isDeveloperModeEnabledForActiveTab() ?? false
		}
		onToggleDeveloperMode = { [weak self] in
			self?.toggleDeveloperModeForActiveScope()
		}
		onDeveloperModeRefresh = { [weak self] in
			self?.syncDeveloperModeTopBar()
		}
		onStartCapturePortion = { [weak self] in
			self?.beginCapturePortionOverlay()
		}
		onCapturePage = { [weak self] mode, clipRect in
			self?.performNativePageCapture(mode: mode, clipRect: clipRect)
		}
		onEscapeKey = { [weak self] in
			self?.handleDeveloperModeAndCaptureEscapeKey() ?? false
		}
		onStopHooks.append { [weak self] in
			guard let self else { return }
			self.layout.stage.setCaptureOverlayActive(false)
			self.layout.stage.setDeveloperModeBar(visible: false, animated: false)
			self.layout.stage.developerModeTopBarModel.portraitPreviewImage = nil
			self.layout.stage.developerModeTopBarModel.isLoadingPortraitPreview = false
			self.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
			self.layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented = false
		}

		wireDeveloperModeTopBarAndCaptureOverlay()
	}

	private func wireDeveloperModeTopBarAndCaptureOverlay() {
		let topBar = layout.stage.developerModeTopBarModel
		topBar.sidebarModel = layout.sidebar.model
		topBar.onEditURL = { [weak self] in
			guard let self else { return }
			self.layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented = false
			self.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
			if self.layout.presentation.visible {
				self.sidebarOpenInlineURLBar()
			} else {
				self.perform(.editLocation)
			}
		}
		topBar.onOpenSiteControls = { [weak self] in
			guard let self else { return }
			self.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
			self.layout.sidebar.model.prepareSiteControlsPresentation()
		}
		topBar.onCopyLink = { [weak self] in
			self?.copyCleanURLForActiveTab()
		}
		topBar.onRequestPortraitPreview = { [weak self] in
			self?.requestPortraitPreviewCapture()
		}
		topBar.onCopyPortraitPNG = { [weak self] backdrop in
			self?.exportPortraitCapture(backdrop: backdrop, saveDirectly: false)
		}
		topBar.onSavePortraitPNG = { [weak self] backdrop in
			self?.exportPortraitCapture(backdrop: backdrop, saveDirectly: true)
		}
		topBar.onCapturePortion = { [weak self] in
			self?.beginCapturePortionOverlay()
		}
		topBar.onToggleConsole = { [weak self] in
			self?.performDevToolsActionForActiveTab(.showConsole)
		}
		topBar.onToggleNetwork = { [weak self] in
			self?.performDevToolsActionForActiveTab(.showNetwork)
		}
		topBar.onInspectElement = { [weak self] in
			self?.performDevToolsActionForActiveTab(.inspect)
		}
		topBar.onAddSplit = { [weak self] direction in
			_ = self?.createNewSplitPane(direction: direction)
		}

		layout.stage.captureOverlayView.onCommitSelection = { [weak self] clipRect in
			guard let self else { return }
			self.syncDeveloperModeTopBar()
			self.performNativePageCapture(mode: .viewport, clipRect: clipRect)
		}
		layout.stage.captureOverlayView.onCancel = { [weak self] in
			guard let self else { return }
			self.syncDeveloperModeTopBar()
			if let attached = self.state.activeAttachedHandle {
				_ = self.api.pointee.tab_focus?(attached)
			}
		}
	}

	func isDeveloperModeEnabledForActiveTab() -> Bool {
		guard state.activeAttachedHandle != nil,
		      let activeItem = state.activeItem else {
			return false
		}
		let scope = DeveloperModeScopeKey.forItem(activeItem)
		return developerModeCaptureController.isEnabled(for: scope)
	}

	func toggleDeveloperModeForActiveScope() {
		guard state.activeAttachedHandle != nil,
		      let activeItem = state.activeItem else {
			return
		}
		let scope = DeveloperModeScopeKey.forItem(activeItem)
		let enabled = developerModeCaptureController.toggle(scope: scope)
		if case .origin(let origin) = scope {
			preferences.setDeveloperModeEnabled(enabled, forOrigin: origin)
		}
		updateMainMenuValidation()
		refresh()
	}

	func syncDeveloperModeTopBar() {
		let topBar = layout.stage.developerModeTopBarModel
		let controller = developerModeCaptureController
		let activeHandle = state.activeAttachedHandle
		let isEnabled = state.isDeveloperModeEnabled && activeHandle != nil
		let urlString = state.activeItem?.effectiveURL ?? ""

		if topBar.urlString != urlString {
			topBar.urlString = urlString
		}
		if topBar.securityInfo != state.activeSecurityInfo {
			topBar.securityInfo = state.activeSecurityInfo
		}
		if topBar.isDevToolsOpen != state.isActiveTabDevToolsOpen {
			topBar.isDevToolsOpen = state.isActiveTabDevToolsOpen
		}
		let resolvedPanel = state.isActiveTabDevToolsOpen
			? activeHandle.flatMap { state.tabRuntime.activeDevToolsPanel(forHandle: $0) }
			: nil
		if topBar.activeDevToolsPanel != resolvedPanel {
			topBar.activeDevToolsPanel = resolvedPanel
		}
		let capturing = state.isCapturingPage || layout.stage.isCaptureOverlayActive
		if topBar.isCapturing != capturing {
			topBar.isCapturing = capturing
		}
		let canSplit = layout.sidebar.model.snapshot.canCreateSplit
		if topBar.canCreateSplit != canSplit {
			topBar.canCreateSplit = canSplit
		}

		if controller.activePortraitContextTab != activeHandle || controller.activePortraitContextURL != urlString {
			controller.activePortraitContextTab = activeHandle
			controller.activePortraitContextURL = urlString
			controller.clearPortraitCache()
			if topBar.portraitPreviewImage != nil {
				topBar.portraitPreviewImage = nil
			}
			if topBar.isLoadingPortraitPreview {
				topBar.isLoadingPortraitPreview = false
			}
		}

		if activeHandle == nil && layout.stage.isCaptureOverlayActive {
			layout.stage.setCaptureOverlayActive(false)
		}

		layout.stage.setDeveloperModeBar(
			visible: isEnabled,
			animated: showWindow && window.isVisible
		)
	}

	func handleDeveloperModeAndCaptureEscapeKey() -> Bool {
		if layout.stage.isCaptureOverlayActive {
			layout.stage.captureOverlayView.cancelCapture()
			return true
		}
		if layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented {
			layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented = false
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		if layout.stage.developerModeTopBarModel.isPortraitPopoverPresented {
			layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
			if let attached = state.activeAttachedHandle {
				_ = api.pointee.tab_focus?(attached)
			}
			return true
		}
		return false
	}

	// MARK: - Native Page Capture Suite

	func beginCapturePortionOverlay() {
		guard state.activeAttachedHandle != nil else { return }
		guard hasPageCaptureAPI else {
			layout.showToast("Page Capture Unavailable")
			return
		}
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
		layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented = false
		layout.stage.setCaptureOverlayActive(true)
		syncDeveloperModeTopBar()
	}

	func performNativePageCapture(mode: SDKCaptureMode, clipRect: CGRect?) {
		guard state.activeAttachedHandle != nil else { return }
		guard hasPageCaptureAPI else {
			layout.showToast("Page Capture Unavailable")
			return
		}
		let urlString = state.activeItem?.effectiveURL
		let kind: PageCaptureKind
		switch mode {
		case .viewport:
			kind = .portion
		case .fullPage:
			kind = .fullPage
		case .portrait:
			kind = .portrait
		}

		let started = captureActiveTabPage(mode, clipRect: clipRect) { [weak self] result in
			guard let self, !self.isStopped else { return }
			guard result.isSuccess else {
				if result.status != RI_CANCELLED {
					self.layout.showToast("Page Capture Failed")
				}
				return
			}
			if mode == .portrait {
				let backdrop = self.layout.stage.developerModeTopBarModel.portraitBackdrop
				let rawPNG = result.pngData
				if let image = NSImage(data: rawPNG) {
					self.developerModeCaptureController.cachedPortraitSourceTab = result.tab
					self.developerModeCaptureController.cachedPortraitSourceURL = urlString ?? ""
					self.developerModeCaptureController.cachedPortraitImage = image
					self.developerModeCaptureController.cachedPortraitPNGData = rawPNG
					self.layout.stage.developerModeTopBarModel.portraitPreviewImage = image
				}
				self.developerModeCaptureController.renderPortraitPNGAsync(
					fromPNGData: rawPNG,
					backdrop: backdrop
				) { [weak self] composed in
					guard let self, !self.isStopped else { return }
					self.deliverCapturedPNG(composed ?? rawPNG, kind: .portrait, urlString: urlString, saveDirectly: false)
					if !self.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented {
						self.developerModeCaptureController.cachedPortraitPNGData = nil
					}
				}
			} else {
				self.deliverCapturedPNG(result.pngData, kind: kind, urlString: urlString, saveDirectly: false)
			}
		}

		if started.status != RI_OK {
			layout.showToast("Page Capture Failed")
		}
	}

	func requestPortraitPreviewCapture() {
		guard let activeHandle = state.activeAttachedHandle else { return }
		guard hasPageCaptureAPI else {
			layout.showToast("Page Capture Unavailable")
			return
		}
		let controller = developerModeCaptureController
		let topBar = layout.stage.developerModeTopBarModel
		let urlString = state.activeItem?.effectiveURL ?? ""
		if controller.cachedPortraitSourceTab == activeHandle,
		   controller.cachedPortraitSourceURL == urlString,
		   let cached = controller.cachedPortraitImage {
			topBar.portraitPreviewImage = cached
			topBar.isLoadingPortraitPreview = false
			return
		}

		controller.activePortraitContextTab = activeHandle
		controller.activePortraitContextURL = urlString
		topBar.isLoadingPortraitPreview = true
		let started = captureActiveTabPage(.portrait) { [weak self] result in
			guard let self, !self.isStopped else { return }
			let ctrl = self.developerModeCaptureController
			let bar = self.layout.stage.developerModeTopBarModel
			if ctrl.portraitPreviewRequestID == result.requestID {
				bar.isLoadingPortraitPreview = false
			}
			guard result.isSuccess,
			      let image = NSImage(data: result.pngData) else {
				return
			}
			guard self.state.activeAttachedHandle == result.tab else { return }
			_ = ctrl.storePortraitCache(
				tab: result.tab,
				url: self.state.activeItem?.effectiveURL ?? urlString,
				image: image,
				pngData: result.pngData
			)
			bar.portraitPreviewImage = image
		}
		controller.portraitPreviewRequestID = started.requestID
		if started.status != RI_OK {
			topBar.isLoadingPortraitPreview = false
		}
	}

	func exportPortraitCapture(backdrop: PortraitBackdropStyle, saveDirectly: Bool) {
		let controller = developerModeCaptureController
		let urlString = state.activeItem?.effectiveURL
		if let activeHandle = state.activeAttachedHandle,
		   controller.cachedPortraitSourceTab == activeHandle,
		   controller.cachedPortraitSourceURL == (urlString ?? ""),
		   let cachedPNGData = controller.cachedPortraitPNGData {
			controller.renderPortraitPNGAsync(
				fromPNGData: cachedPNGData,
				backdrop: backdrop
			) { [weak self] composedPNG in
				guard let self, !self.isStopped else { return }
				self.deliverCapturedPNG(composedPNG ?? cachedPNGData, kind: .portrait, urlString: urlString, saveDirectly: saveDirectly)
			}
			return
		}

		guard state.activeAttachedHandle != nil, hasPageCaptureAPI else {
			layout.showToast("Page Capture Unavailable")
			return
		}
		let started = captureActiveTabPage(.portrait) { [weak self] result in
			guard let self, !self.isStopped else { return }
			guard result.isSuccess,
			      let image = NSImage(data: result.pngData) else {
				if result.status != RI_CANCELLED {
					self.layout.showToast("Page Capture Failed")
				}
				return
			}
			let rawPNG = result.pngData
			let captureGeneration = self.developerModeCaptureController.storePortraitCache(
				tab: result.tab,
				url: urlString ?? "",
				image: image,
				pngData: rawPNG
			)
			self.layout.stage.developerModeTopBarModel.portraitPreviewImage = image
			self.developerModeCaptureController.renderPortraitPNGAsync(
				fromPNGData: rawPNG,
				backdrop: backdrop
			) { [weak self] composedPNG in
				guard let self, !self.isStopped else { return }
				self.deliverCapturedPNG(composedPNG ?? rawPNG, kind: .portrait, urlString: urlString, saveDirectly: saveDirectly)
				if !self.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented {
					self.developerModeCaptureController.clearPortraitCacheIfCurrent(generation: captureGeneration)
				}
			}
		}
		if started.status != RI_OK {
			layout.showToast("Page Capture Failed")
		}
	}

	private func deliverCapturedPNG(
		_ pngData: Data,
		kind: PageCaptureKind,
		urlString: String?,
		saveDirectly: Bool
	) {
		let controller = developerModeCaptureController
		let timestamp = now()
		let suggestedName = DeveloperModeAndCaptureController.suggestedFilename(
			kind: kind,
			urlString: urlString,
			timestamp: timestamp
		)

		if saveDirectly {
			let hostWindow = showWindow ? window : nil
			controller.savePNGToDisk(pngData, suggestedName, hostWindow) { [weak self] savedURL in
				guard let self, !self.isStopped, let savedURL else { return }
				self.layout.showToast(
					"Saved Capture",
					duration: 3.0,
					shareURL: savedURL,
					iconSymbolName: "checkmark.circle.fill"
				)
			}
			return
		}

		controller.copyPNGToPasteboard(pngData)
		controller.stagePNGForSharing(
			pngData,
			kind: kind,
			urlString: urlString,
			timestamp: timestamp
		) { [weak self] stagedURL in
			guard let self, !self.isStopped else { return }
			self.layout.showToast(
				kind.copiedToastMessage,
				duration: 4.0,
				shareURL: stagedURL,
				onSave: { [weak self] in
					guard let self, !self.isStopped else { return }
					let hostWindow = self.showWindow ? self.window : nil
					self.developerModeCaptureController.savePNGToDisk(pngData, suggestedName, hostWindow) { [weak self] savedURL in
						guard let self, !self.isStopped, let savedURL else { return }
						self.layout.showToast(
							"Saved Capture",
							duration: 3.0,
							shareURL: savedURL,
							iconSymbolName: "checkmark.circle.fill"
						)
					}
				}
			)
		}
	}
}
