import AppKit
import SwiftUI

protocol LittleArcWindowDelegate: AnyObject {
	func littleArcWindowDidRequestClose(_ controller: LittleArcWindowController)
	func littleArcWindowDidRequestPromote(_ controller: LittleArcWindowController, toSpaceID spaceID: UUID?)
	func littleArcWindowDidRequestPromote(
		_ controller: LittleArcWindowController,
		toSpaceID spaceID: UUID?,
		destination: LittleArcPromoteDestination
	)
	func littleArcWindowDidRequestNavigate(_ controller: LittleArcWindowController, input: String)
	func littleArcWindowDidRequestBack(_ controller: LittleArcWindowController)
	func littleArcWindowDidRequestForward(_ controller: LittleArcWindowController)
	func littleArcWindowDidRequestReload(_ controller: LittleArcWindowController, ignoreCache: Bool)
	func littleArcWindowDidRequestStop(_ controller: LittleArcWindowController)
	func littleArcWindowDidRequestCopyURL(_ controller: LittleArcWindowController)
	func littleArcWindowDidRequestNewLittleArc(_ controller: LittleArcWindowController)
	func littleArcWindow(
		_ controller: LittleArcWindowController,
		didRespondToPermission requestID: UInt64,
		decision: ri_permission_decision
	)
}

extension LittleArcWindowDelegate {
	func littleArcWindowDidRequestPromote(
		_ controller: LittleArcWindowController,
		toSpaceID spaceID: UUID?,
		destination: LittleArcPromoteDestination
	) {
		littleArcWindowDidRequestPromote(controller, toSpaceID: spaceID)
	}
}

final class LittleArcWindow: NSWindow {
	weak var littleArcController: LittleArcWindowController?

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}

	override func orderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFront(sender)
	}

	override func orderFrontRegardless() {
		if NSApp.activationPolicy() == .prohibited { return }
		super.orderFrontRegardless()
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		if NSApp.activationPolicy() == .prohibited { return }
		super.makeKeyAndOrderFront(sender)
	}

	override func sendEvent(_ event: NSEvent) {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(for: event, in: self)
		default:
			break
		}
		super.sendEvent(event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		let hasMarkedText = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
		if !hasMarkedText, event.type == .keyDown, let controller = littleArcController {
			if controller.handleKeyEquivalent(event) {
				return true
			}
		}
		return super.performKeyEquivalent(with: event)
	}
}

final class LittleArcTrafficLightsView: NSView {
	private static let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
	private static var buttonSpacing: CGFloat { TrafficLightHostView.buttonSpacing }

	private var buttons: [NSButton] = []
	private weak var targetWindow: NSWindow?
	private var isHovered = false
	private var trackingArea: NSTrackingArea?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func install(in window: NSWindow) {
		targetWindow = window
		buttons.forEach { $0.removeFromSuperview() }
		buttons.removeAll()

		for kind in Self.buttonTypes {
			window.standardWindowButton(kind)?.isHidden = true
			guard let button = NSWindow.standardWindowButton(kind, for: window.styleMask) else { continue }
			button.refusesFirstResponder = true
			button.focusRingType = .none
			button.target = window
			switch kind {
			case .closeButton:
				button.action = #selector(NSWindow.performClose(_:))
			case .miniaturizeButton:
				button.action = #selector(NSWindow.performMiniaturize(_:))
			default:
				button.action = #selector(NSWindow.performZoom(_:))
			}
			addSubview(button)
			buttons.append(button)
		}
		positionButtons()
		updateTrackingAreas()
	}

	@objc func _mouseInGroup(_ button: NSButton) -> Bool {
		isHovered
	}

	override func layout() {
		super.layout()
		positionButtons()
		updateTrackingAreas()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeAlways],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		refreshButtons()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		refreshButtons()
	}

	private func positionButtons() {
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(
				NSPoint(
					x: CGFloat(index) * Self.buttonSpacing,
					y: ((bounds.height - button.frame.height) / 2.0).rounded()
				)
			)
		}
	}

	private func refreshButtons() {
		let selector = NSSelectorFromString("mouseEnteredOrExited")
		for button in buttons {
			if button.responds(to: selector) {
				button.perform(selector)
			}
			button.needsDisplay = true
		}
	}
}

final class LittleArcContentView: NSView {
	static let cornerRadius: CGFloat = 12

	let model: LittleArcWindowModel
	let topBarHostingView: NSHostingView<LittleArcTopBarView>
	let blankStateHostingView: NSHostingView<LittleArcBlankStateView>
	let downloadsTrayHostingView: NSHostingView<LittleArcDownloadsTrayView>
	let webHostView = StageWebHostView()
	let recoveryModel = StageRecoveryOverlayModel()
	let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	let trafficLightsView = LittleArcTrafficLightsView()

	init(model: LittleArcWindowModel, frame: NSRect) {
		self.model = model
		self.topBarHostingView = NSHostingView(rootView: LittleArcTopBarView(model: model))
		self.blankStateHostingView = NSHostingView(rootView: LittleArcBlankStateView(model: model))
		self.downloadsTrayHostingView = NSHostingView(rootView: LittleArcDownloadsTrayView(model: model))
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: recoveryModel))
		super.init(frame: frame)

		wantsLayer = true
		autoresizesSubviews = false
		layer?.cornerRadius = Self.cornerRadius
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = true

		if #available(macOS 13.0, *) {
			topBarHostingView.sizingOptions = []
			blankStateHostingView.sizingOptions = []
			downloadsTrayHostingView.sizingOptions = []
			recoveryHostingView.sizingOptions = []
		}
		if #available(macOS 13.3, *) {
			topBarHostingView.safeAreaRegions = []
			blankStateHostingView.safeAreaRegions = []
			downloadsTrayHostingView.safeAreaRegions = []
			recoveryHostingView.safeAreaRegions = []
		}

		recoveryHostingView.isHidden = true
		downloadsTrayHostingView.isHidden = model.downloads.isEmpty
		addSubview(webHostView)
		addSubview(blankStateHostingView)
		addSubview(recoveryHostingView)
		addSubview(downloadsTrayHostingView)
		addSubview(topBarHostingView)
		addSubview(trafficLightsView)
		updateBlankStateVisibility()
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateDownloadsTrayVisibility() {
		let shouldHide = model.downloads.isEmpty
		if downloadsTrayHostingView.isHidden != shouldHide {
			downloadsTrayHostingView.isHidden = shouldHide
			needsLayout = true
		}
	}

	func updateBlankStateVisibility() {
		let shouldShowBlank = model.isBlankPage && !recoveryModel.isPresented
		blankStateHostingView.isHidden = !shouldShowBlank
	}

	func setRecoveryState(_ state: TabRecoveryState) {
		if recoveryModel.state != state {
			recoveryModel.state = state
		}
		recoveryHostingView.isHidden = !recoveryModel.isPresented
		updateBlankStateVisibility()
		needsLayout = true
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		recoveryModel.colors = colors
		recoveryHostingView.appearance = effectiveAppearance
		layer?.backgroundColor = colors.stage.cgColor
	}

	override func layout() {
		super.layout()
		guard bounds.width > 0 && bounds.height > 0 else { return }
		let barHeight = min(LittleArcTopBarView.height, bounds.height)
		let trayHeight = model.downloads.isEmpty ? 0 : min(LittleArcDownloadsTrayView.trayHeight, max(0, bounds.height - barHeight))
		let contentHeight = max(0, bounds.height - barHeight - trayHeight)

		topBarHostingView.frame = NSRect(
			x: 0,
			y: bounds.height - barHeight,
			width: bounds.width,
			height: barHeight
		)
		trafficLightsView.frame = NSRect(
			x: SidebarContainerView.trafficLightHostOriginX,
			y: bounds.height - barHeight + ((barHeight - 16) / 2.0).rounded(),
			width: SidebarContainerView.trafficLightHostWidth,
			height: 16
		)
		downloadsTrayHostingView.frame = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: trayHeight
		)
		let stageRect = NSRect(x: 0, y: trayHeight, width: bounds.width, height: contentHeight)
		webHostView.frame = stageRect
		blankStateHostingView.frame = stageRect
		recoveryHostingView.frame = stageRect
	}
}

final class LittleArcWindowController: NSWindowController, NSWindowDelegate {
	static let defaultContentSize = NSSize(width: 860, height: 680)
	static let blankContentSize = NSSize(width: 490, height: 329)
	static let minimumWindowSize = NSSize(width: 600, height: 490)
	static let cascadeStep = CGPoint(x: 30, y: -30)

	static func clampedInitialSize(isBlank: Bool, visibleScreenFrame: NSRect) -> NSSize {
		let desired = isBlank ? blankContentSize : defaultContentSize
		guard visibleScreenFrame.width > 0 && visibleScreenFrame.height > 0 else {
			return desired
		}
		let maxW = max(320, visibleScreenFrame.width - 24)
		let maxH = max(240, visibleScreenFrame.height - 24)
		return NSSize(
			width: min(desired.width, maxW).rounded(),
			height: min(desired.height, maxH).rounded()
		)
	}

	let tabHandle: EngineTabHandle
	let profileID: UUID
	let model = LittleArcWindowModel()
	let contentContainer: LittleArcContentView
	let permissionModel = StagePermissionBannerModel()
	let permissionPopoverController = StagePermissionPopoverController()
	let showWindow: Bool
	weak var delegate: LittleArcWindowDelegate?

	private(set) var currentURL: String
	private(set) var provisionalURL: String?
	private(set) var currentTitle: String
	private(set) var pageThemeColor: NSColor?
	private(set) var zoomFactor: Double = 1.0
	private(set) var recoveryState: TabRecoveryState = .healthy
	private(set) var pendingPermissions: [PendingPermissionPrompt] = []
	private(set) var isClosingProgrammatically = false
	private(set) var didRequestClose = false

	init(
		tabHandle: EngineTabHandle,
		profileID: UUID,
		urlString: String,
		title: String = "",
		availableSpaces: [LittleArcSpaceOption],
		targetSpaceID: UUID?,
		focusURLInputOnOpen: Bool = false,
		cascadeOffset: CGPoint = .zero,
		showWindow: Bool = true
	) {
		self.tabHandle = tabHandle
		self.profileID = profileID
		self.currentURL = urlString
		self.currentTitle = title
		self.showWindow = showWindow

		model.urlString = urlString
		model.title = title
		model.availableSpaces = availableSpaces
		model.targetSpaceID = targetSpaceID ?? availableSpaces.first?.id
		if focusURLInputOnOpen {
			model.beginEditingURL()
		}

		let isBlankLaunch = urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			|| urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "about:blank"
		let screenFrame = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
		let initialSize = Self.clampedInitialSize(isBlank: isBlankLaunch, visibleScreenFrame: screenFrame)
		let initialRect = NSRect(origin: .zero, size: initialSize)
		self.contentContainer = LittleArcContentView(model: model, frame: initialRect)

		let littleWindow = LittleArcWindow(
			contentRect: initialRect,
			styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		littleWindow.titleVisibility = .hidden
		littleWindow.titlebarAppearsTransparent = true
		littleWindow.isMovableByWindowBackground = true
		littleWindow.minSize = isBlankLaunch ? Self.blankContentSize : Self.minimumWindowSize
		littleWindow.isReleasedWhenClosed = false
		littleWindow.title = Self.resolvedWindowTitle(title: title, urlString: urlString)
		littleWindow.contentView = contentContainer
		littleWindow.setAccessibilityIdentifier("littleArcWindow")
		littleWindow.center()
		if cascadeOffset != .zero {
			let shifted = NSPoint(
				x: littleWindow.frame.origin.x + cascadeOffset.x,
				y: littleWindow.frame.origin.y + cascadeOffset.y
			)
			littleWindow.setFrameOrigin(shifted)
		}

		super.init(window: littleWindow)

		littleWindow.delegate = self
		littleWindow.littleArcController = self
		contentContainer.trafficLightsView.install(in: littleWindow)
		contentContainer.layoutSubtreeIfNeeded()
		wireCallbacks()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var littleArcWindow: LittleArcWindow? {
		window as? LittleArcWindow
	}

	var pageHostView: StageWebSubviewHost {
		contentContainer.webHostView.pageHostView
	}

	var effectiveTitle: String {
		let trimmedTitle = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty && trimmedTitle.lowercased() != "about:blank" {
			return trimmedTitle
		}
		let trimmedURL = currentURL.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedURL.isEmpty && trimmedURL.lowercased() != "about:blank" {
			return trimmedURL
		}
		return "New Tab"
	}

	private func wireCallbacks() {
		model.onBack = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestBack(self)
		}
		model.onForward = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestForward(self)
		}
		model.onReload = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestReload(self, ignoreCache: false)
		}
		model.onStop = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestStop(self)
		}
		model.onCopyURL = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestCopyURL(self)
		}
		model.onSubmitURL = { [weak self] input in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestNavigate(self, input: input)
		}
		model.onPromoteToSpace = { [weak self] spaceID in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestPromote(self, toSpaceID: spaceID)
		}
		model.onPromoteToSpaceWithDestination = { [weak self] spaceID, destination in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestPromote(self, toSpaceID: spaceID, destination: destination)
		}
		model.onDismissDownload = { [weak self] id in
			guard let self else { return }
			self.model.downloads.removeAll { $0.id == id }
			self.contentContainer.updateDownloadsTrayVisibility()
		}
		model.onCancelEmptyOrClose = { [weak self] in
			self?.requestClose()
		}
		contentContainer.recoveryModel.onReload = { [weak self] in
			guard let self else { return }
			self.delegate?.littleArcWindowDidRequestReload(self, ignoreCache: false)
		}
		contentContainer.recoveryModel.onClose = { [weak self] in
			self?.requestClose()
		}
		permissionModel.onRespond = { [weak self] requestID, decision in
			guard let self else { return }
			self.delegate?.littleArcWindow(self, didRespondToPermission: requestID, decision: decision)
		}
	}

	static func resolvedWindowTitle(title: String, urlString: String) -> String {
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty && trimmedTitle.lowercased() != "about:blank" {
			return trimmedTitle
		}
		let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		if let host = URL(string: trimmedURL)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return "Little Arc"
	}

	func updateSpaces(_ spaces: [LittleArcSpaceOption], preferredTargetSpaceID: UUID? = nil) {
		model.availableSpaces = spaces
		if let preferredTargetSpaceID,
		   spaces.contains(where: { $0.id == preferredTargetSpaceID }) {
			model.targetSpaceID = preferredTargetSpaceID
		} else if let current = model.targetSpaceID,
		          spaces.contains(where: { $0.id == current }) {
			// Keep existing selection.
		} else {
			model.targetSpaceID = spaces.first?.id
		}
	}

	func updateNavigationState(canGoBack: Bool, canGoForward: Bool, isLoading: Bool) {
		model.canGoBack = canGoBack
		model.canGoForward = canGoForward
		model.isLoading = isLoading
		if !isLoading {
			model.loadProgress = 0.0
		}
	}

	func updateLoadProgress(_ progress: Double) {
		let clamped = progress.isFinite ? min(1.0, max(0.0, progress)) : 0.0
		model.loadProgress = clamped
	}

	func updateDownloads(_ items: [LittleArcDownloadItem]) {
		model.downloads = items
		contentContainer.updateDownloadsTrayVisibility()
	}

	func expandFromBlankIfNeeded() {
		guard let window, !model.isBlankPage else { return }
		if window.minSize != Self.minimumWindowSize {
			window.minSize = Self.minimumWindowSize
		}
		let screenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
		let current = window.frame
		if current.width <= Self.blankContentSize.width + 40 && current.height <= Self.blankContentSize.height + 40 {
			let targetSize = Self.clampedInitialSize(isBlank: false, visibleScreenFrame: screenFrame)
			let nextOriginX = max(screenFrame.minX + 12, min(screenFrame.maxX - 12 - targetSize.width, current.midX - targetSize.width / 2))
			let nextOriginY = max(screenFrame.minY + 12, min(screenFrame.maxY - 12 - targetSize.height, current.maxY - targetSize.height))
			let nextFrame = NSRect(x: nextOriginX.rounded(), y: nextOriginY.rounded(), width: targetSize.width, height: targetSize.height)
			window.setFrame(nextFrame, display: true, animate: ArcMotion.shouldAnimate(window: window))
		}
	}

	func updateProvisionalURL(_ urlString: String?) {
		provisionalURL = urlString
		if let urlString, !urlString.isEmpty, urlString.lowercased() != "about:blank" {
			model.urlString = urlString
			contentContainer.updateBlankStateVisibility()
			expandFromBlankIfNeeded()
			window?.title = Self.resolvedWindowTitle(title: currentTitle, urlString: urlString)
		}
	}

	func updateCommittedURL(_ urlString: String) {
		guard !urlString.isEmpty else { return }
		if urlString.lowercased() == "about:blank" && !currentURL.isEmpty && currentURL.lowercased() != "about:blank" {
			return
		}
		currentURL = urlString
		if provisionalURL == urlString || urlString.lowercased() != "about:blank" {
			provisionalURL = nil
		}
		model.urlString = urlString
		contentContainer.updateBlankStateVisibility()
		expandFromBlankIfNeeded()
		window?.title = Self.resolvedWindowTitle(title: currentTitle, urlString: urlString)
	}

	func updateTitle(_ title: String) {
		if title.lowercased() == "about:blank" && !currentURL.isEmpty && currentURL.lowercased() != "about:blank" {
			return
		}
		currentTitle = title
		model.title = title
		window?.title = Self.resolvedWindowTitle(title: title, urlString: currentURL)
	}

	func updateFavicon(_ image: NSImage?) {
		model.favicon = image
	}

	func updatePageThemeColor(_ color: NSColor?) {
		pageThemeColor = color
	}

	func updateZoomFactor(_ factor: Double) {
		if factor.isFinite && factor > 0 {
			zoomFactor = factor
		}
	}

	func updateRecoveryState(_ state: TabRecoveryState) {
		recoveryState = state
		contentContainer.setRecoveryState(state)
	}

	func enqueuePermission(_ prompt: PendingPermissionPrompt) {
		if !pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
			pendingPermissions.append(prompt)
		}
		syncPermissionPopover()
	}

	@discardableResult
	func removePermission(requestID: UInt64) -> Bool {
		let before = pendingPermissions.count
		pendingPermissions.removeAll { $0.requestID == requestID }
		if pendingPermissions.count != before {
			syncPermissionPopover()
			return true
		}
		return false
	}

	func takeAllPendingPermissions() -> [PendingPermissionPrompt] {
		let pending = pendingPermissions
		pendingPermissions.removeAll()
		syncPermissionPopover()
		return pending
	}

	func syncPermissionPopover() {
		let nextPrompt = pendingPermissions.first
		permissionModel.prompt = nextPrompt
		let anchorRect = NSRect(
			x: 16,
			y: max(0, pageHostView.bounds.height - 2),
			width: 1,
			height: 1
		)
		permissionPopoverController.sync(
			prompt: nextPrompt,
			model: permissionModel,
			anchorView: pageHostView,
			anchorRect: anchorRect,
			appearance: window?.effectiveAppearance
		)
	}

	@discardableResult
	func handleKeyEquivalent(_ event: NSEvent) -> Bool {
		guard event.type == .keyDown else { return false }
		let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
		let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

		// Escape closes open popovers, cancels URL editing, or closes blank Little Arc windows.
		if event.keyCode == 53 && mods.isEmpty {
			if model.hasAnyOpenPopover {
				model.dismissAllPopovers()
				return true
			}
			if model.isEditingURL {
				if model.isBlankPage {
					requestClose()
				} else {
					model.cancelEditingURL()
				}
				return true
			}
			if model.isBlankPage {
				requestClose()
				return true
			}
			return false
		}

		// Cmd+W closes Little Arc cleanly.
		if mods == .command && (key == "w" || event.keyCode == 13) {
			requestClose()
			return true
		}

		// Cmd+O or Cmd+Shift+O promotes live WebContents into target Space without reload.
		if (mods == .command || mods == [.command, .shift]) && (key == "o" || event.keyCode == 31) {
			delegate?.littleArcWindowDidRequestPromote(self, toSpaceID: model.targetSpace?.id)
			return true
		}

		// Cmd+Opt+N opens another Little Arc window.
		if mods == [.command, .option] && (key == "n" || event.keyCode == 45) {
			delegate?.littleArcWindowDidRequestNewLittleArc(self)
			return true
		}

		// Cmd+L focuses the URL pill for editing.
		if mods == .command && (key == "l" || event.keyCode == 37) {
			model.beginEditingURL()
			return true
		}

		// Cmd+R / Cmd+Shift+R reloads.
		if (mods == .command || mods == [.command, .shift]) && (key == "r" || event.keyCode == 15) {
			delegate?.littleArcWindowDidRequestReload(self, ignoreCache: mods.contains(.shift))
			return true
		}

		// Cmd+[ / Cmd+] navigates Back / Forward.
		if mods == .command && (key == "[" || event.keyCode == 33) {
			if model.canGoBack {
				delegate?.littleArcWindowDidRequestBack(self)
			}
			return true
		}
		if mods == .command && (key == "]" || event.keyCode == 30) {
			if model.canGoForward {
				delegate?.littleArcWindowDidRequestForward(self)
			}
			return true
		}

		// Cmd+Shift+C copies current clean URL.
		if mods == [.command, .shift] && (key == "c" || event.keyCode == 8) {
			delegate?.littleArcWindowDidRequestCopyURL(self)
			return true
		}

		return false
	}

	func requestClose() {
		guard !isClosingProgrammatically, !didRequestClose else { return }
		didRequestClose = true
		delegate?.littleArcWindowDidRequestClose(self)
	}

	func present() {
		didRequestClose = false
		isClosingProgrammatically = false
		guard showWindow, let window, NSApp.activationPolicy() != .prohibited else { return }
		window.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
		if !pendingPermissions.isEmpty {
			syncPermissionPopover()
		}
	}

	func dismissProgrammatically() {
		isClosingProgrammatically = true
		delegate = nil
		permissionModel.onRespond = nil
		permissionModel.prompt = nil
		permissionPopoverController.dismiss()
		if let littleArcWindow {
			littleArcWindow.littleArcController = nil
			littleArcWindow.delegate = nil
			littleArcWindow.orderOut(nil)
			littleArcWindow.close()
		}
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		requestClose()
		return true
	}

	func windowWillClose(_ notification: Notification) {
		requestClose()
	}
}
