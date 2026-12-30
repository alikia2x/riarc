import AppKit

final class ArcLayoutContainerView: NSView {
	static let stageInset: CGFloat = 8
	static let topStageInset: CGFloat = 9
	static let floatingSidebarInset: CGFloat = 5
	static let toastAnchorEdgeInset: CGFloat = WindowToastOverlayController.anchorEdgeInset
	static let toastEntranceScale: CGFloat = WindowToastOverlayController.entranceScale
	static let toastEntranceVerticalOffset: CGFloat = WindowToastOverlayController.entranceVerticalOffset
	static let toastExitScale: CGFloat = WindowToastOverlayController.exitScale
	static let toastExitVerticalOffset: CGFloat = WindowToastOverlayController.exitVerticalOffset
	static let toastEntranceFadeDuration: CFTimeInterval = WindowToastOverlayController.entranceFadeDuration
	static let toastExitTransformDuration: CFTimeInterval = WindowToastOverlayController.exitTransformDuration
	static let toastExitFadeDuration: CFTimeInterval = WindowToastOverlayController.exitFadeDuration
	static let windowBorderWidth: CGFloat = ArcLayoutChromeController.windowBorderWidth
	static let windowCornerRadius: CGFloat = ArcLayoutChromeController.windowCornerRadius
	static let modernWindowCornerRadius: CGFloat = ArcLayoutChromeController.modernWindowCornerRadius
	static let sidebarPresentationDidChangeNotification = Notification.Name("RiArcSidebarPresentationDidChange")
	static let nativeFullScreenStateDidChangeNotification = Notification.Name("RiArcNativeFullScreenStateDidChange")

	static func windowCornerMaskCapInset(for cornerRadius: CGFloat) -> CGFloat {
		ArcLayoutChromeController.windowCornerMaskCapInset(for: cornerRadius)
	}

	static func makeWindowCornerMaskImage(cornerRadius: CGFloat, scale: CGFloat) -> NSImage {
		ArcLayoutChromeController.makeWindowCornerMaskImage(cornerRadius: cornerRadius, scale: scale)
	}

	static func resolvedWindowCornerRadius(
		hostCornerRadius: CGFloat?,
		osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
	) -> CGFloat {
		ArcLayoutChromeController.resolvedWindowCornerRadius(
			hostCornerRadius: hostCornerRadius,
			osMajorVersion: osMajorVersion
		)
	}

	// MARK: - Core Layout Subviews & Controllers

	let stage = ContentStageView()
	let sidebar = SidebarContainerView()
	let sidebarResizeHandle = SidebarResizeHandle()
	let background = NSVisualEffectView()
	let tint = NSView()
	let themeGradientLayer = CAGradientLayer()
	let themeNoiseLayer = CALayer()
	let overlayController = WindowOverlayController()
	let chromeController = ArcLayoutChromeController()

	// MARK: - Preserved Overlay & Chrome Facade Properties

	var stageShadowView: NSView { chromeController.stageShadowView }
	var stageBorderView: NSView { chromeController.stageBorderView }
	var windowBorderView: NSView { chromeController.windowBorderView }
	var bezelProgressView: TopBezelLoadingIndicatorView { chromeController.bezelProgressView }
	var paneBezelProgressViews: [UUID: TopBezelLoadingIndicatorView] { chromeController.paneBezelProgressViews }
	var isBezelProgressActive: Bool { chromeController.isBezelProgressActive }
	var bezelProgressFraction: CGFloat { chromeController.bezelProgressFraction }

	var libraryStageDismissOverlay: LibraryStageDismissOverlayView { overlayController.libraryStageDismissOverlay }
	var stageSplitDropOverlay: StageSplitDropOverlayView { overlayController.stageSplitDropOverlay }
	var folderPreviewOverlay: SidebarFolderPreviewOverlayView { overlayController.folderPreviewOverlay }
	var inlineURLBar: SidebarInlineURLBarView { overlayController.inlineURLBar }
	var commandBar: CommandBarView { overlayController.commandBar }
	var tabSwitcherHUD: TabSwitcherHUDView { overlayController.tabSwitcherHUD }
	var permissionPopoverController: StagePermissionPopoverController { overlayController.permissionPopoverController }

	var stageSplitDropContextProvider: ((UUID, UUID?) -> StageSplitDropContext?)? {
		get { overlayController.stageSplitDropContextProvider }
		set { overlayController.stageSplitDropContextProvider = newValue }
	}
	var commandBarTargetPaneItemID: UUID? {
		get { overlayController.commandBarTargetPaneItemID }
		set { overlayController.commandBarTargetPaneItemID = newValue }
	}

	var toastContainer: PassThroughToastContainerView { overlayController.toastController.toastContainer }
	var toastVisualEffectView: NSVisualEffectView { overlayController.toastController.toastVisualEffectView }
	var toastSurfaceGradientLayer: CAGradientLayer { overlayController.toastController.toastSurfaceGradientLayer }
	var toastShareButton: ToastShareButton { overlayController.toastController.toastShareButton }
	var toastSaveButton: ToastShareButton { overlayController.toastController.toastSaveButton }
	var toastIcon: NSImageView { overlayController.toastController.toastIcon }
	var activeToastIconSymbolName: String? { overlayController.toastController.activeToastIconSymbolName }
	var isPointerHoveringToast: Bool { overlayController.toastController.isPointerHoveringToast }
	var onPresentToastSharePicker: ((URL, NSView) -> Bool)? {
		get { overlayController.toastController.onPresentToastSharePicker }
		set { overlayController.toastController.onPresentToastSharePicker = newValue }
	}
	var toastAnimationPhase: ToastAnimationPhase { overlayController.toastController.toastAnimationPhase }
	var activeToastMessage: String? { overlayController.toastController.activeToastMessage }
	var activeToastKeycapToken: String? { overlayController.toastController.activeToastKeycapToken }
	var activeToastShareURL: URL? { overlayController.toastController.activeToastShareURL }
	var isSharingToastURL: Bool { overlayController.toastController.isSharingToastURL }
	var isToastVisible: Bool { overlayController.toastController.isToastVisible }
	var isToastDarkStyle: Bool {
		BrowserAppearance.toastUsesDarkStyle(for: activeTheme, effectiveAppearance: effectiveAppearance)
	}
	var hasToastSaveAction: Bool { overlayController.toastController.hasToastSaveAction }
	var isToastAutoDismissTimerActive: Bool { overlayController.toastController.isToastAutoDismissTimerActive }

	// MARK: - Presentation & Transition State

	private(set) var activeTheme: SpaceTheme = .default
	private(set) var presentation = SidebarPresentation()
	var onSidebarWidthCommitted: ((CGFloat) -> Void)?
	private var isResizingSidebar = false
	private var resizeStartWidth: CGFloat?
	private var isDraggingSidebarItem = false
	private var titlebarDragHandler = WindowTitlebarDragHandler()
	private var dockingProgress: CGFloat = 1
	private var dockingAnimation: SidebarDockingAnimation?
	private var isCollapsingFromDocked = false
	private var animatedSidebarWidth: CGFloat?
	private var libraryAnimation: SidebarDockingAnimation?
	var isLibraryTransitionAnimating: Bool { libraryAnimation != nil }
	private var isClosingLibraryFromApply = false
	private(set) var isHTML5FullScreen = false
	private(set) var nativeFullScreenTransitionOverride: Bool?
	var isNativeFullScreenActive: Bool {
		nativeFullScreenTransitionOverride ?? (window?.styleMask.contains(.fullScreen) ?? false)
	}
	private var popoverObservers: [NSObjectProtocol] = []
	private var fullScreenObservers: [NSObjectProtocol] = []
	private var activeOwnedPopoverIDs: Set<ObjectIdentifier> = []

	var isLibraryStageDismissOverlayVisible: Bool { !libraryStageDismissOverlay.isHidden }
	var usesPerPaneBezelProgress: Bool { chromeController.usesPerPaneBezelProgress(stage: stage) }

	// MARK: - Initialization

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		// Keep the root container unclipped so behind-window vibrancy is masked solely via
		// background.maskImage (avoiding CALayer corner halos); tint.layer clips tint/gradient/noise.
		background.material = .sidebar
		background.blendingMode = .behindWindow
		background.state = .followsWindowActiveState
		background.autoresizingMask = [.width, .height]
		tint.wantsLayer = true
		tint.autoresizingMask = [.width, .height]
		let nonAnimatedFrameActions: [String: CAAction] = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		themeGradientLayer.actions = nonAnimatedFrameActions
		themeNoiseLayer.actions = nonAnimatedFrameActions
		themeGradientLayer.isHidden = true
		themeNoiseLayer.isHidden = true
		themeNoiseLayer.backgroundColor = BrowserAppearance.noisePatternCGColor
		tint.layer?.addSublayer(themeGradientLayer)
		tint.layer?.addSublayer(themeNoiseLayer)

		// Install subviews in canonical bottom-to-top z-order.
		addSubview(background)
		addSubview(tint)
		chromeController.installStageChrome(in: self, stage: stage)
		overlayController.installStageOverlays(in: self)
		addSubview(sidebar)
		addSubview(sidebarResizeHandle)
		overlayController.installPreBezelOverlays(in: self)
		chromeController.installBezelProgress(in: self)
		overlayController.installTopOverlays(in: self)
		chromeController.installWindowBorder(in: self)
		overlayController.bindHost(self, stage: stage)
		overlayController.onRestoreWebFocus = { [weak self] in
			self?.sidebar.model.restoreWebFocus()
		}
		overlayController.onSidebarAutoHideLockChanged = { [weak self] locked in
			self?.handleExternalSidebarAutoHideLockChanged(locked)
		}

		wireStageCallbacks()
		wireSidebarAndOverlayCallbacks()
		syncStageChromeVisibility()
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	private func wireStageCallbacks() {
		stage.onSplitModeChanged = { [weak self] _ in
			guard let self else { return }
			self.syncStageChromeVisibility()
			self.chromeController.syncSplitPaneBezelProgressViews(
				stage: self.stage,
				host: self,
				theme: self.activeTheme,
				effectiveAppearance: self.effectiveAppearance,
				topStageInset: Self.topStageInset,
				isHTML5FullScreen: self.isHTML5FullScreen,
				animated: false
			)
			self.syncCommandBarTargetHorizontalBounds()
		}
		stage.onSplitLayoutChanged = { [weak self] in
			guard let self else { return }
			self.chromeController.layoutBezelProgressView(
				stage: self.stage,
				host: self,
				topStageInset: Self.topStageInset
			)
			self.syncCommandBarTargetHorizontalBounds()
			if self.stage.permissionModel.isPresented {
				DispatchQueue.main.async { [weak self] in
					guard let self, self.stage.permissionModel.isPresented else { return }
					self.syncPermissionPopover()
				}
			}
		}
		stage.onBackdropVisibilityChanged = { [weak self] in
			self?.syncStageChromeVisibility()
		}
		stage.onPeekPresentationChanged = { [weak self] in
			self?.updateSidebarResizeHandleLayout()
		}
		stage.findModel.onFirstResponderChanged = { [weak self] isFirstResponder in
			self?.overlayController.syncFindBarFirstResponderFocusLock(
				isFindFieldFirstResponder: isFirstResponder
			)
		}
	}

	private func wireSidebarAndOverlayCallbacks() {
		sidebar.layoutDelegate = self
		sidebar.installEdgeTracking(in: self)
		sidebar.onDragSessionChanged = { [weak self] draggedItemID, dragToken in
			guard let self else { return }
			self.overlayController.handleSidebarDragSessionChanged(
				draggedItemID: draggedItemID,
				dragToken: dragToken,
				sidebar: self.sidebar,
				theme: self.activeTheme
			)
		}
		sidebar.onSpaceSwipeActiveChanged = { [weak self] active in
			guard let self else { return }
			if active {
				self.overlayController.acquireSidebarAutoHideLock(.spaceSwipe)
			} else {
				self.overlayController.releaseSidebarAutoHideLock(.spaceSwipe)
			}
		}
		sidebar.model.onFolderPreviewChanged = { [weak self] anchor in
			guard let self else { return }
			self.overlayController.syncFolderPreviewOverlay(
				anchor,
				sidebar: self.sidebar,
				presentation: self.presentation,
				theme: self.activeTheme
			)
			let shouldLockFolderPreview = anchor != nil
				&& !self.overlayController.folderPreviewOverlay.isHidden
				&& !self.presentation.pinned
				&& self.presentation.visible
			if shouldLockFolderPreview {
				self.overlayController.acquireSidebarAutoHideLock(.folderPreview)
			} else {
				self.overlayController.releaseSidebarAutoHideLock(.folderPreview)
			}
		}
		overlayController.wireOverlayCallbacks(
			sidebar: sidebar,
			onInlineURLBarPresentationChanged: { [weak self] visible in
				self?.handleInlineURLBarPresentationChanged(visible)
			},
			onLibraryDismiss: { [weak self] in
				self?.sidebar.model.closeLibrary()
			}
		)
		let existingAuxCheck = sidebar.isPointInAuxiliaryOverlay
		sidebar.isPointInAuxiliaryOverlay = { [weak self] pointInWindow in
			if existingAuxCheck?(pointInWindow) == true {
				return true
			}
			guard let self else { return false }
			return self.isWindowPointInsideOwnedPopoverOrPanel(pointInWindow)
		}
		installPopoverObservers()
		sidebar.model.onLibraryPresentationChanged = { [weak self] presented in
			self?.handleLibraryPresentationChanged(presented)
		}
		sidebar.model.onLibraryTabChanged = { [weak self] tab in
			self?.handleLibraryTabChanged(tab)
		}
		sidebarResizeHandle.onBegin = { [weak self] in
			guard let self else { return }
			self.resizeStartWidth = self.presentation.width
			self.sidebarResizeInteractionChanged(true)
		}
		sidebarResizeHandle.onResizeDelta = { [weak self] deltaX in
			guard let self else { return }
			let baseWidth = self.resizeStartWidth ?? self.presentation.width
			self.sidebarResize(to: baseWidth + deltaX)
		}
		sidebarResizeHandle.onEnd = { [weak self] in
			guard let self else { return }
			let hadActiveResize = self.resizeStartWidth != nil || self.isResizingSidebar
			self.resizeStartWidth = nil
			self.sidebarResizeInteractionChanged(false)
			if hadActiveResize {
				self.onSidebarWidthCommitted?(self.presentation.width)
			}
		}
		sidebarResizeHandle.onDoubleClickReset = { [weak self] in
			guard let self else { return }
			var p = self.presentation
			p.resize(to: SidebarPresentation.defaultWidth)
			self.apply(p, animated: true)
			self.onSidebarWidthCommitted?(p.width)
		}
	}

	// MARK: - Window Chrome, Fullscreen & Bezel Progress

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		installFullScreenObservers(for: window)
		syncWindowCornerChrome()
	}

	private func isWindowPointInsideOwnedPopoverOrPanel(_ pointInWindow: NSPoint) -> Bool {
		guard let window, let children = window.childWindows, !children.isEmpty else {
			return false
		}
		let screenPoint = window.convertPoint(toScreen: pointInWindow)
		for child in children where child.isVisible && !child.ignoresMouseEvents {
			if child.frame.contains(screenPoint) {
				return true
			}
		}
		return false
	}

	private func installPopoverObservers() {
		removePopoverObservers()
		let center = NotificationCenter.default
		let didShow = center.addObserver(
			forName: NSPopover.didShowNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			guard let self,
			      let popover = notification.object as? NSPopover,
			      let window = self.window,
			      popover.contentViewController?.view.window?.parent === window else {
				return
			}
			guard !self.presentation.pinned && self.presentation.visible else { return }
			let id = ObjectIdentifier(popover)
			if self.activeOwnedPopoverIDs.insert(id).inserted {
				self.overlayController.acquireSidebarAutoHideLock(.custom("ownedPopover:\(UInt(bitPattern: id))"))
			}
		}
		let didClose = center.addObserver(
			forName: NSPopover.didCloseNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			guard let self, let popover = notification.object as? NSPopover else { return }
			let id = ObjectIdentifier(popover)
			if self.activeOwnedPopoverIDs.remove(id) != nil {
				self.overlayController.releaseSidebarAutoHideLock(.custom("ownedPopover:\(UInt(bitPattern: id))"))
			}
		}
		popoverObservers = [didShow, didClose]
	}

	private func removePopoverObservers() {
		popoverObservers.forEach { NotificationCenter.default.removeObserver($0) }
		popoverObservers.removeAll()
		for id in activeOwnedPopoverIDs {
			overlayController.releaseSidebarAutoHideLock(.custom("ownedPopover:\(UInt(bitPattern: id))"))
		}
		activeOwnedPopoverIDs.removeAll()
	}

	private func installFullScreenObservers(for window: NSWindow?) {
		fullScreenObservers.forEach { NotificationCenter.default.removeObserver($0) }
		fullScreenObservers.removeAll()
		nativeFullScreenTransitionOverride = nil
		chromeController.setNativeFullScreenTransition(nil)
		guard let window else { return }
		let center = NotificationCenter.default
		fullScreenObservers = [
			center.addObserver(
				forName: NSWindow.willEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self, weak window] _ in
				guard let self else { return }
				self.nativeFullScreenTransitionOverride = true
				self.chromeController.setNativeFullScreenTransition(true)
				self.syncWindowCornerChrome()
				NotificationCenter.default.post(
					name: Self.nativeFullScreenStateDidChangeNotification,
					object: window,
					userInfo: ["inFullScreen": true]
				)
			},
			center.addObserver(
				forName: NSWindow.didEnterFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self, weak window] _ in
				guard let self else { return }
				self.nativeFullScreenTransitionOverride = nil
				self.chromeController.setNativeFullScreenTransition(nil)
				self.syncWindowCornerChrome()
				NotificationCenter.default.post(
					name: Self.nativeFullScreenStateDidChangeNotification,
					object: window,
					userInfo: ["inFullScreen": window?.styleMask.contains(.fullScreen) ?? true]
				)
			},
			center.addObserver(
				forName: NSWindow.willExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self, weak window] _ in
				guard let self else { return }
				self.nativeFullScreenTransitionOverride = false
				self.chromeController.setNativeFullScreenTransition(false)
				self.syncWindowCornerChrome()
				NotificationCenter.default.post(
					name: Self.nativeFullScreenStateDidChangeNotification,
					object: window,
					userInfo: ["inFullScreen": false]
				)
			},
			center.addObserver(
				forName: NSWindow.didExitFullScreenNotification,
				object: window,
				queue: .main
			) { [weak self, weak window] _ in
				guard let self else { return }
				self.nativeFullScreenTransitionOverride = nil
				self.chromeController.setNativeFullScreenTransition(nil)
				self.syncWindowCornerChrome()
				NotificationCenter.default.post(
					name: Self.nativeFullScreenStateDidChangeNotification,
					object: window,
					userInfo: ["inFullScreen": window?.styleMask.contains(.fullScreen) ?? false]
				)
			}
		]
	}

	func resetNativeFullScreenTransitionOverride() {
		nativeFullScreenTransitionOverride = nil
		chromeController.setNativeFullScreenTransition(nil)
		syncWindowCornerChrome()
		NotificationCenter.default.post(
			name: Self.nativeFullScreenStateDidChangeNotification,
			object: window,
			userInfo: ["inFullScreen": window?.styleMask.contains(.fullScreen) ?? false]
		)
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		syncWindowCornerChrome()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	func syncWindowCornerChrome() {
		chromeController.syncWindowCornerChrome(
			host: self,
			background: background,
			tint: tint,
			isHTML5FullScreen: isHTML5FullScreen
		)
	}

	private func syncStageChromeVisibility() {
		chromeController.syncStageChromeVisibility(
			stage: stage,
			host: self,
			background: background,
			tint: tint,
			isHTML5FullScreen: isHTML5FullScreen
		)
	}

	func setHTML5FullScreen(_ active: Bool, targetItemID: UUID? = nil) {
		let changed = (isHTML5FullScreen != active)
		isHTML5FullScreen = active
		if active {
			overlayController.setHTML5FullScreen(true, sidebar: sidebar)
			overlayController.permissionPopoverController.dismiss()
			overlayController.toastController.dismissToast(animated: false)
			overlayController.releaseAllFocusLocks(restoreWebFocusIfAppropriate: false)
			sidebar.isHidden = true
			sidebarResizeHandle.isHidden = true
		} else {
			sidebar.isHidden = false
		}
		chromeController.setHTML5FullScreen(
			active,
			stage: stage,
			host: self,
			theme: activeTheme,
			effectiveAppearance: effectiveAppearance,
			topStageInset: Self.topStageInset
		)
		stage.setHTML5FullScreen(active, targetItemID: targetItemID)
		syncStageChromeVisibility()
		if changed {
			NotificationCenter.default.post(
				name: Self.sidebarPresentationDidChangeNotification,
				object: self
			)
		}
		if changed || bounds.width > 0 {
			needsLayout = true
			if bounds.width > 0 && bounds.height > 0 {
				layoutSubtreeIfNeeded()
			}
		}
	}

	func updateLoadingProgress(isLoading: Bool, progress: Double, animated: Bool = true) {
		chromeController.updateLoadingProgress(
			isLoading: isLoading,
			progress: progress,
			animated: animated,
			stage: stage,
			host: self,
			theme: activeTheme,
			effectiveAppearance: effectiveAppearance,
			topStageInset: Self.topStageInset,
			isHTML5FullScreen: isHTML5FullScreen
		)
	}

	func updateSplitPaneLoadingStates(_ states: [UUID: Bool], animated: Bool = true) {
		chromeController.updateSplitPaneLoadingStates(
			states,
			animated: animated,
			stage: stage,
			host: self,
			theme: activeTheme,
			effectiveAppearance: effectiveAppearance,
			topStageInset: Self.topStageInset,
			isHTML5FullScreen: isHTML5FullScreen
		)
	}

	// MARK: - Overlay Forwarding API

	func resolvePermissionPopoverAnchor(requestingItemID: UUID? = nil) -> (view: NSView?, rect: NSRect?) {
		overlayController.resolvePermissionPopoverAnchor(
			stage: stage,
			sidebar: sidebar,
			presentation: presentation,
			requestingItemID: requestingItemID
		)
	}

	func syncPermissionPopover(requestingItemID: UUID? = nil) {
		overlayController.syncPermissionPopover(
			stage: stage,
			sidebar: sidebar,
			presentation: presentation,
			theme: activeTheme,
			effectiveAppearance: effectiveAppearance,
			requestingItemID: requestingItemID
		)
	}

	func syncCommandBarTargetHorizontalBounds() {
		overlayController.syncCommandBarTargetHorizontalBounds(stage: stage, in: self)
	}

	func showToast(
		_ message: String,
		duration: TimeInterval = 2.0,
		shareURL: URL? = nil,
		onSave: (() -> Void)? = nil,
		iconSymbolName: String? = nil,
		showsDefaultIcon: Bool = true,
		keycapToken: String? = nil
	) {
		overlayController.toastController.showToast(
			message,
			duration: duration,
			shareURL: shareURL,
			onSave: onSave,
			iconSymbolName: iconSymbolName,
			showsDefaultIcon: showsDefaultIcon,
			keycapToken: keycapToken
		)
	}

	func dismissToast(animated: Bool = true) {
		overlayController.toastController.dismissToast(animated: animated)
	}

	@objc func handleToastSaveButtonClicked() {
		overlayController.toastController.handleSaveButtonClicked()
	}

	@objc func handleToastShareButtonClicked() {
		overlayController.toastController.handleShareButtonClicked()
	}

	func finishToastSharePresentation(didChooseService: Bool) {
		overlayController.toastController.finishSharePresentation(didChooseService: didChooseService)
	}

	// MARK: - Theme & Appearance

	func applyTheme(_ theme: SpaceTheme, animated: Bool = true) {
		activeTheme = theme
		let targetEffectAppearance = BrowserAppearance.visualEffectAppearance(for: theme)
		if background.appearance?.name != targetEffectAppearance?.name {
			background.appearance = targetEffectAppearance
		}
		let backdropTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: effectiveAppearance)
		tint.layer?.backgroundColor = backdropTint.cgColor
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
		BrowserAppearance.applyTheme(
			resolved,
			gradientLayer: themeGradientLayer,
			noiseLayer: themeNoiseLayer,
			animated: animated
		)
		sidebar.applyTheme(theme, animated: animated)
		stage.applyTheme(theme)
		chromeController.updateStageChromeAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
		chromeController.updateBezelProgressAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
		overlayController.applyTheme(
			theme,
			effectiveAppearance: effectiveAppearance,
			stage: stage,
			sidebar: sidebar,
			presentation: presentation,
			in: self
		)
	}

	private func updateAppearance() {
		chromeController.updateStageChromeAppearance(theme: activeTheme, effectiveAppearance: effectiveAppearance)
		chromeController.updateBezelProgressAppearance(theme: activeTheme, effectiveAppearance: effectiveAppearance)
		applyTheme(activeTheme, animated: false)
	}

	// MARK: - Backdrop Input & Titlebar Dragging

	@discardableResult
	func processBackdropScrollSwipe(
		at localPoint: NSPoint,
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase = [],
		timestamp: TimeInterval,
		hasPreciseScrollingDeltas: Bool = true
	) -> Bool {
		// Preserve WebContentsViewCocoa horizontal scrolling/navigation inside stage.
		guard !stage.frame.contains(localPoint),
		      hasPreciseScrollingDeltas,
		      (!presentation.visible || !sidebar.frame.contains(localPoint)) else {
			return false
		}
		return sidebar.processScrollSwipe(
			deltaX: deltaX,
			deltaY: deltaY,
			phase: phase,
			momentumPhase: momentumPhase,
			timestamp: timestamp,
			hasPreciseScrollingDeltas: hasPreciseScrollingDeltas
		)
	}

	override func scrollWheel(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if processBackdropScrollSwipe(
			at: localPoint,
			deltaX: event.scrollingDeltaX,
			deltaY: event.scrollingDeltaY,
			phase: event.phase,
			momentumPhase: event.momentumPhase,
			timestamp: event.timestamp,
			hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas
		) {
			return
		}
		super.scrollWheel(with: event)
	}

	func isPointInTitlebarDragRegion(_ localPoint: NSPoint) -> Bool {
		guard !isHTML5FullScreen,
		      bounds.contains(localPoint),
		      !overlayController.isPointBlockedForTitlebarDrag(localPoint, in: self) else {
			return false
		}
		if localPoint.y >= stage.frame.maxY {
			return true
		}
		if presentation.effectiveStageDocked
			&& sidebar.frame.contains(localPoint)
			&& localPoint.y >= bounds.height - SidebarHeaderView.topPadding {
			return true
		}
		return false
	}

	override func mouseDown(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if let window, isPointInTitlebarDragRegion(localPoint) {
			titlebarDragHandler.mouseDown(with: event, in: window)
			return
		}
		super.mouseDown(with: event)
	}

	override func mouseUp(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if let window, isPointInTitlebarDragRegion(localPoint) {
			_ = titlebarDragHandler.mouseUp(with: event, in: window)
			return
		}
		super.mouseUp(with: event)
	}

	// MARK: - Sidebar Presentation & Layout Geometry

	func apply(_ presentation: SidebarPresentation, animated: Bool = true) {
		var resolvedPresentation = presentation
		if !inlineURLBar.isHidden && !resolvedPresentation.explicitlyHidden {
			resolvedPresentation.setEditingInlineURLBar(true)
		}
		if overlayController.hasExternalSidebarAutoHideLock && !resolvedPresentation.explicitlyHidden {
			resolvedPresentation.interacting = true
		}
		let shouldCloseLibrary = resolvedPresentation.explicitlyHidden && sidebar.model.isLibraryPresented
		if sidebar.model.isLibraryPresented && !resolvedPresentation.explicitlyHidden {
			resolvedPresentation.setLibraryPresented(
				true,
				expandsFullWindow: sidebar.model.selectedLibraryTab.expandsFullWindow
			)
		} else if shouldCloseLibrary {
			resolvedPresentation.libraryPresented = false
			resolvedPresentation.libraryExpandsFullWindow = false
		}
		let previousWidth = animatedSidebarWidth
			?? self.presentation.effectiveWidth(containerWidth: bounds.width > 0 ? bounds.width : nil)
		let targetWidth = resolvedPresentation.effectiveWidth(containerWidth: bounds.width > 0 ? bounds.width : nil)
		let previousVisible = self.presentation.visible
		let previousPinned = self.presentation.pinned
		let previousEffectiveStageDocked = self.presentation.effectiveStageDocked
		let geometryChanged = self.presentation.width != resolvedPresentation.width
			|| self.presentation.pinned != resolvedPresentation.pinned
			|| self.presentation.libraryPresented != resolvedPresentation.libraryPresented
			|| self.presentation.libraryExpandsFullWindow != resolvedPresentation.libraryExpandsFullWindow
			|| abs(previousWidth - targetWidth) > 0.5
		self.presentation = resolvedPresentation
		if shouldCloseLibrary {
			isClosingLibraryFromApply = true
			sidebar.model.closeLibrary()
			isClosingLibraryFromApply = false
		}
		let targetDocking: CGFloat = resolvedPresentation.effectiveStageDocked ? 1 : 0
		let allowAnimation = animated && !ArcMotion.shouldReduceMotion
		var drivingDockingSlideExternally = false
		var needsGeometryLayout = false

		if geometryChanged || (!animated && (dockingProgress != targetDocking || animatedSidebarWidth != targetWidth)) {
			if dockingProgress != targetDocking {
				dockingAnimation?.stop()
				dockingAnimation = nil
				if allowAnimation {
					drivingDockingSlideExternally = true
					isCollapsingFromDocked = previousEffectiveStageDocked
						&& !resolvedPresentation.effectiveStageDocked
						&& !resolvedPresentation.visible
					let start = dockingProgress
					let animation = SidebarDockingAnimation(hostView: self, update: { [weak self] progress in
						guard let self else { return }
						self.dockingProgress = start + (targetDocking - start) * progress
						self.applyAnimatedLayoutStep()
					}, onEnd: { [weak self] finished in
						guard let self, self.dockingAnimation === finished else { return }
						self.dockingAnimation = nil
						self.isCollapsingFromDocked = false
						self.dockingProgress = self.presentation.effectiveStageDocked ? 1 : 0
						self.applyAnimatedLayoutStep()
						self.sidebar.finalizeDockingSlide()
						self.window?.invalidateCursorRects(for: self.sidebarResizeHandle)
					})
					dockingAnimation = animation
					animation.start()
				} else {
					isCollapsingFromDocked = false
					dockingProgress = targetDocking
				}
			} else if !animated {
				dockingAnimation?.stop()
				dockingAnimation = nil
				isCollapsingFromDocked = false
			}
			if abs(previousWidth - targetWidth) > 0.5 {
				libraryAnimation?.stop()
				libraryAnimation = nil
				if allowAnimation && bounds.width > 0 {
					let startWidth = previousWidth
					let animation = SidebarDockingAnimation(hostView: self, duration: 0.24, update: { [weak self] progress in
						guard let self else { return }
						let latestTarget = self.presentation.effectiveWidth(
							containerWidth: self.bounds.width > 0 ? self.bounds.width : nil
						)
						self.animatedSidebarWidth = startWidth + (latestTarget - startWidth) * progress
						self.applyAnimatedLayoutStep()
					}, onEnd: { [weak self] finished in
						guard let self, self.libraryAnimation === finished else { return }
						self.libraryAnimation = nil
						self.animatedSidebarWidth = self.presentation.effectiveWidth(
							containerWidth: self.bounds.width > 0 ? self.bounds.width : nil
						)
						self.applyAnimatedLayoutStep()
						self.window?.invalidateCursorRects(for: self.sidebarResizeHandle)
					})
					libraryAnimation = animation
					animation.start()
				} else {
					animatedSidebarWidth = targetWidth
				}
			} else {
				animatedSidebarWidth = targetWidth
			}
			needsGeometryLayout = true
		}
		if !resolvedPresentation.visible {
			sidebar.model.dismissFolderPreview()
			sidebar.model.dismissLibraryHoverStack()
		}
		stage.setSidebarCollapsed(!resolvedPresentation.pinned)
		overlayController.syncLibraryStageDismissOverlay(
			presentation: resolvedPresentation,
			isHTML5FullScreen: isHTML5FullScreen
		)
		sidebar.apply(
			resolvedPresentation,
			animated: animated,
			driveDockingSlideExternally: drivingDockingSlideExternally,
			keepDockedChromeDuringSlide: isCollapsingFromDocked
		)
		if needsGeometryLayout {
			needsLayout = true
			layoutSubtreeIfNeeded()
		}
		updateSidebarResizeHandleLayout()
		if stage.permissionModel.isPresented {
			syncPermissionPopover()
		}
		if previousVisible != resolvedPresentation.visible || previousPinned != resolvedPresentation.pinned {
			NotificationCenter.default.post(
				name: Self.sidebarPresentationDidChangeNotification,
				object: self
			)
		}
	}

	func stepLibraryTransition(progress: CGFloat) {
		guard let animation = libraryAnimation else { return }
		animation.applyStep(min(max(progress, 0), 1))
	}

	func stepDockingTransition(progress: CGFloat) {
		guard let animation = dockingAnimation else { return }
		let clamped = min(max(progress, 0), 1)
		animation.applyStep(clamped)
		if clamped >= 1 {
			dockingAnimation = nil
			isCollapsingFromDocked = false
		}
	}

	private func handleLibraryPresentationChanged(_ presented: Bool) {
		guard !isClosingLibraryFromApply else { return }
		var p = presentation
		p.setLibraryPresented(
			presented,
			expandsFullWindow: presented ? sidebar.model.selectedLibraryTab.expandsFullWindow : false
		)
		if !presented && !p.pinned && p.hasActiveTab && p.hovered {
			let targetWidth = p.effectiveWidth(containerWidth: bounds.width > 0 ? bounds.width : nil)
			if !sidebar.shouldRetainHover(forTargetSidebarWidth: targetWidth) {
				p.setHovered(false)
			}
		}
		apply(p, animated: window?.isVisible == true)
	}

	private func handleLibraryTabChanged(_ tab: SidebarLibraryTab) {
		guard presentation.libraryPresented || sidebar.model.isLibraryPresented else { return }
		var p = presentation
		p.setLibraryPresented(true, expandsFullWindow: tab.expandsFullWindow)
		apply(p, animated: window?.isVisible == true)
	}

	private func handleInlineURLBarPresentationChanged(_ visible: Bool) {
		var p = presentation
		if visible {
			p.setEditingInlineURLBar(true)
			apply(p, animated: true)
		} else {
			p.setEditingInlineURLBar(false)
			if !p.pinned && p.hasActiveTab && p.hovered && !sidebar.shouldRetainHoverAfterInlineURLBar() {
				p.setHovered(false)
			}
			if p != presentation {
				apply(p, animated: true)
			}
		}
	}

	private func handleExternalSidebarAutoHideLockChanged(_ locked: Bool) {
		var p = presentation
		p.interacting = isResizingSidebar || isDraggingSidebarItem || locked
		if !locked && !p.pinned && p.hasActiveTab && p.hovered && !sidebar.shouldRetainHoverAfterInlineURLBar() {
			p.setHovered(false)
		}
		if p != presentation {
			apply(p, animated: !locked)
		}
	}

	private func syncBackdropLayerFrames() {
		if background.frame != bounds { background.frame = bounds }
		if tint.frame != bounds { tint.frame = bounds }
		let tintBounds = tint.bounds
		if themeGradientLayer.frame != tintBounds || themeNoiseLayer.frame != tintBounds {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			if themeGradientLayer.frame != tintBounds { themeGradientLayer.frame = tintBounds }
			if themeNoiseLayer.frame != tintBounds { themeNoiseLayer.frame = tintBounds }
			CATransaction.commit()
		}
	}

	private func applyAnimatedLayoutStep() {
		syncPrimaryLayoutFrames()
		updateSidebarResizeHandleLayout(invalidateCursorRects: false)
		if isBezelProgressActive || usesPerPaneBezelProgress {
			chromeController.layoutBezelProgressView(stage: stage, host: self, topStageInset: Self.topStageInset)
		}
		if isToastVisible {
			overlayController.toastController.layoutToast()
		}
		if stage.permissionModel.isPresented {
			syncPermissionPopover()
		}
	}

	private func syncPrimaryLayoutFrames() {
		let inset = Self.stageInset
		let topInset = Self.topStageInset
		let targetSidebarWidth = presentation.effectiveWidth(containerWidth: bounds.width > 0 ? bounds.width : nil)
		if libraryAnimation == nil {
			animatedSidebarWidth = targetSidebarWidth
		}
		let activeSidebarWidth = (animatedSidebarWidth ?? targetSidebarWidth).rounded()
		let stageRect: NSRect
		if isHTML5FullScreen {
			stageRect = bounds
		} else {
			let leading = (inset * (1 - dockingProgress) + activeSidebarWidth * dockingProgress).rounded()
			stageRect = NSRect(
				x: leading,
				y: inset,
				width: max(0, bounds.width - leading - inset),
				height: max(0, bounds.height - inset - topInset)
			)
		}
		let sidebarInset = Self.floatingSidebarInset
		let useDockedSidebarGeometry = presentation.effectiveStageDocked || isCollapsingFromDocked
		let sidebarOriginX: CGFloat = useDockedSidebarGeometry ? 0 : sidebarInset
		let sidebarOriginY: CGFloat = useDockedSidebarGeometry ? 0 : sidebarInset
		let sidebarTopInset: CGFloat = useDockedSidebarGeometry ? 0 : sidebarInset
		let sidebarRect = NSRect(
			x: sidebarOriginX,
			y: sidebarOriginY,
			width: activeSidebarWidth,
			height: max(0, bounds.height - sidebarOriginY - sidebarTopInset)
		)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		syncBackdropLayerFrames()
		// Update the native view frame synchronously so Chromium resizes its viewport without lag.
		// Sidebar transitions only change width. Keep the vertical viewport stable
		// and use whole points to match Chromium's integer viewport coordinates.
		if stage.frame != stageRect { stage.frame = stageRect }
		chromeController.layoutChromeFrames(stageRect: stageRect, containerBounds: bounds)
		overlayController.layoutStageOverlays(stageRect: stageRect)
		if sidebar.frame != sidebarRect { sidebar.frame = sidebarRect }
		if dockingAnimation != nil && !isHTML5FullScreen {
			let lockedTranslationX: CGFloat
			if useDockedSidebarGeometry {
				lockedTranslationX = (-activeSidebarWidth * (1 - dockingProgress)).rounded()
			} else {
				let leading = (inset * (1 - dockingProgress) + activeSidebarWidth * dockingProgress).rounded()
				lockedTranslationX = leading - activeSidebarWidth - sidebarOriginX
			}
			sidebar.setDockingTranslationX(lockedTranslationX)
		}
		CATransaction.commit()
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		syncPrimaryLayoutFrames()
		sidebar.updatePresentationGeometry()
	}

	override func layout() {
		super.layout()
		syncPrimaryLayoutFrames()
		syncStageChromeVisibility()
		overlayController.syncLibraryStageDismissOverlay(
			presentation: presentation,
			isHTML5FullScreen: isHTML5FullScreen
		)
		sidebar.updatePresentationGeometry()
		updateSidebarResizeHandleLayout()
		chromeController.layoutBezelProgressView(stage: stage, host: self, topStageInset: Self.topStageInset)
		overlayController.layoutOverlays(
			in: self,
			stage: stage,
			sidebar: sidebar,
			presentation: presentation,
			theme: activeTheme
		)
	}

	private func updateSidebarResizeHandleLayout(invalidateCursorRects: Bool = true) {
		let shouldShow = !isHTML5FullScreen
			&& !presentation.libraryPresented
			&& !stage.peekModel.isPresented
			&& presentation.visible
		let visibilityChanged = (sidebarResizeHandle.isHidden == shouldShow)
		sidebarResizeHandle.isHidden = !shouldShow
		guard shouldShow else {
			if visibilityChanged {
				window?.invalidateCursorRects(for: sidebarResizeHandle)
			}
			return
		}
		let handleWidth = SidebarResizeHandle.hitWidth
		let edgeX: CGFloat = presentation.effectiveStageDocked ? stage.frame.minX : sidebar.frame.maxX
		let handleY: CGFloat = presentation.effectiveStageDocked ? stage.frame.minY : sidebar.frame.minY
		let handleHeight: CGFloat = presentation.effectiveStageDocked ? stage.frame.height : sidebar.frame.height
		let nextFrame = NSRect(
			x: (edgeX - handleWidth * 0.5).rounded(),
			y: handleY,
			width: handleWidth,
			height: handleHeight
		)
		if sidebarResizeHandle.frame != nextFrame || visibilityChanged {
			sidebarResizeHandle.frame = nextFrame
			if invalidateCursorRects || visibilityChanged {
				window?.invalidateCursorRects(for: sidebarResizeHandle)
			}
		}
	}

	deinit {
		removePopoverObservers()
		fullScreenObservers.forEach { NotificationCenter.default.removeObserver($0) }
		fullScreenObservers.removeAll()
		overlayController.teardown()
		dockingAnimation?.stop()
		libraryAnimation?.stop()
	}
}

extension ArcLayoutContainerView: SidebarLayoutDelegate {
	func sidebarResize(to width: CGFloat) {
		var p = presentation
		p.resize(to: width)
		apply(p, animated: false)
		if !isResizingSidebar {
			onSidebarWidthCommitted?(p.width)
		}
	}

	func sidebarHoverChanged(_ visible: Bool) {
		if isHTML5FullScreen {
			return
		}
		var p = presentation
		p.setHovered(visible)
		apply(p, animated: true)
	}

	func sidebarResizeInteractionChanged(_ resizing: Bool) {
		isResizingSidebar = resizing
		var p = presentation
		p.interacting = isResizingSidebar || isDraggingSidebarItem || overlayController.hasExternalSidebarAutoHideLock
		if !resizing && !p.pinned && !p.interacting && p.hasActiveTab && p.hovered {
			let shouldRetain: Bool
			if window?.isVisible == true {
				shouldRetain = sidebar.shouldRetainHover(forTargetSidebarWidth: p.width)
			} else {
				shouldRetain = sidebar.shouldRetainHoverAfterInlineURLBar()
			}
			if !shouldRetain {
				p.setHovered(false)
			}
		}
		apply(p, animated: !resizing)
	}

	func sidebarDragInteractionChanged(_ dragging: Bool) {
		isDraggingSidebarItem = dragging
		var p = presentation
		p.interacting = isResizingSidebar || isDraggingSidebarItem || overlayController.hasExternalSidebarAutoHideLock
		if !dragging && !p.pinned && p.hasActiveTab && p.hovered && !sidebar.shouldRetainHoverAfterInlineURLBar() {
			p.setHovered(false)
		}
		apply(p, animated: !dragging)
	}
}

extension ArcLayoutContainerView: NSSharingServicePickerDelegate {
	func sharingServicePicker(
		_ sharingServicePicker: NSSharingServicePicker,
		didChoose service: NSSharingService?
	) {
		finishToastSharePresentation(didChooseService: service != nil)
	}
}
