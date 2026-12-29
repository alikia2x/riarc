import AppKit

enum ToastAnimationPhase: Equatable {
    case hidden
    case presenting
    case visible
    case dismissing
}

final class PassThroughToastContainerView: NSView {
    weak var interactiveButton: NSView?
    var extraInteractiveButtons: [NSView] = []
    var isInteractive = true
    var onHoverChanged: ((Bool) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?
    private(set) var isPointerHovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHidden, !isPointerHovered else { return }
        isPointerHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isPointerHovered else { return }
        isPointerHovered = false
        onHoverChanged?(false)
    }

    override var isHidden: Bool {
        didSet {
            if isHidden && isPointerHovered {
                isPointerHovered = false
                onHoverChanged?(false)
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isInteractive else { return nil }
        let localPoint = convert(point, from: superview)
        let candidates: [NSView] = (interactiveButton.map { [$0] } ?? []) + extraInteractiveButtons
        for button in candidates where !button.isHidden && button.frame.contains(localPoint) {
            return button.hitTest(localPoint) ?? button
        }
        return nil
    }
}

final class ToastShareButton: NSButton {
    static let cornerRadius: CGFloat = 8.5

    private let bevelFillLayer = CAGradientLayer()
    private let topRimLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private(set) var usesDarkAppearance = true
    private var activePalette: BrowserAppearance.ToastPalette = BrowserAppearance.toastPalette(
        for: .default,
        effectiveAppearance: NSAppearance(named: .darkAqua)
    )
    private var isPressed = false
    private var isHovered = false {
        didSet { updateAppearanceLayers() }
    }

    init(
        frame frameRect: NSRect = .zero,
        symbolName: String = "square.and.arrow.up",
        accessibilityLabelText: String = "Share Current URL",
        tooltipText: String = "Share"
    ) {
        super.init(frame: frameRect)
        wantsLayer = true
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = CGSize(width: 0, height: -1.0)

        bevelFillLayer.cornerRadius = Self.cornerRadius
        bevelFillLayer.cornerCurve = .continuous
        bevelFillLayer.masksToBounds = true
        bevelFillLayer.borderWidth = 0.75
        bevelFillLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        bevelFillLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.insertSublayer(bevelFillLayer, at: 0)

        topRimLayer.cornerRadius = Self.cornerRadius - 0.75
        topRimLayer.cornerCurve = .continuous
        topRimLayer.borderWidth = 0.75
        topRimLayer.backgroundColor = NSColor.clear.cgColor
        bevelFillLayer.addSublayer(topRimLayer)

        isBordered = false
        title = ""
        focusRingType = .none
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabelText) {
            let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
            image = symbol.withSymbolConfiguration(config) ?? symbol
        }
        toolTip = tooltipText
        setAccessibilityLabel(accessibilityLabelText)
        updateAppearanceLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func applyPalette(_ palette: BrowserAppearance.ToastPalette) {
        activePalette = palette
        usesDarkAppearance = palette.isDark
        updateAppearanceLayers()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bevelFillLayer.frame = bounds
        topRimLayer.frame = bounds.insetBy(dx: 0.75, dy: 0.75)
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: Self.cornerRadius,
            cornerHeight: Self.cornerRadius,
            transform: nil
        )
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        isPressed = flag
        updateAppearanceLayers()
    }

    private func updateAppearanceLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let palette = activePalette
        contentTintColor = palette.foregroundColor
        let topColor: NSColor
        let bottomColor: NSColor
        if isPressed {
            topColor = palette.buttonPressedTopColor
            bottomColor = palette.buttonPressedBottomColor
        } else if isHovered {
            topColor = palette.buttonHoverTopColor
            bottomColor = palette.buttonHoverBottomColor
        } else {
            topColor = palette.buttonTopColor
            bottomColor = palette.buttonBottomColor
        }
        bevelFillLayer.colors = [topColor.cgColor, bottomColor.cgColor]
        bevelFillLayer.locations = [0.0, 1.0]
        bevelFillLayer.borderColor = (isHovered ? palette.buttonHoverBorderColor : palette.buttonBorderColor).cgColor
        topRimLayer.borderColor = palette.buttonInnerRimColor.withAlphaComponent(isPressed ? 0.08 : palette.buttonInnerRimColor.alphaComponent).cgColor
        if palette.isDark {
            layer?.shadowOpacity = isPressed ? 0.14 : 0.30
            layer?.shadowRadius = isPressed ? 1.0 : 2.2
        } else {
            layer?.shadowOpacity = isPressed ? 0.05 : 0.12
            layer?.shadowRadius = isPressed ? 1.0 : 1.8
        }
        CATransaction.commit()
    }
}

final class PassThroughChromeView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        layer?.masksToBounds = false
    }
}

final class ArcLayoutContainerView: NSView {
    static let stageInset: CGFloat = 8
    static let topStageInset: CGFloat = 9
    static let floatingSidebarInset: CGFloat = 5
    static let toastAnchorEdgeInset: CGFloat = 14
    static let toastEntranceScale: CGFloat = 0.55
    static let toastEntranceVerticalOffset: CGFloat = -34
    static let toastExitScale: CGFloat = 0.55
    static let toastExitVerticalOffset: CGFloat = -34
    static let toastEntranceFadeDuration: CFTimeInterval = 0.12
    static let toastExitTransformDuration: CFTimeInterval = 0.18
    static let toastExitFadeDuration: CFTimeInterval = 0.16
    static let windowBorderWidth: CGFloat = 1
    static let windowCornerRadius: CGFloat = 12
    static let modernWindowCornerRadius: CGFloat = 16

    static func windowCornerMaskCapInset(for cornerRadius: CGFloat) -> CGFloat {
        ceil(cornerRadius * 1.55) + 1
    }

    private struct WindowCornerMaskKey: Hashable {
        let radiusTenths: Int
        let scaleHundredths: Int
    }

    private static var windowCornerMaskCache: [WindowCornerMaskKey: NSImage] = [:]

    static func makeWindowCornerMaskImage(cornerRadius: CGFloat, scale: CGFloat) -> NSImage {
        let resolvedScale = max(1.0, scale)
        let cap = windowCornerMaskCapInset(for: cornerRadius)
        let side = cap * 2 + 4
        let pixelSide = Int((side * resolvedScale).rounded(.up))
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: side, height: side)
        if let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
            ctx.saveGState()
            ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
            let maskLayer = CALayer()
            maskLayer.frame = CGRect(x: 0, y: 0, width: side, height: side)
            maskLayer.backgroundColor = NSColor.black.cgColor
            maskLayer.cornerRadius = cornerRadius
            maskLayer.cornerCurve = .continuous
            maskLayer.contentsScale = resolvedScale
            maskLayer.render(in: ctx)
            ctx.restoreGState()
        }
        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }

    private static func cachedWindowCornerMaskImage(cornerRadius: CGFloat, scale: CGFloat) -> NSImage {
        let key = WindowCornerMaskKey(
            radiusTenths: Int((cornerRadius * 10).rounded()),
            scaleHundredths: Int((max(1.0, scale) * 100).rounded())
        )
        if let cached = windowCornerMaskCache[key] {
            return cached
        }
        let created = makeWindowCornerMaskImage(cornerRadius: cornerRadius, scale: scale)
        windowCornerMaskCache[key] = created
        return created
    }

    static func resolvedWindowCornerRadius(
        hostCornerRadius: CGFloat?,
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> CGFloat {
        if let hostCornerRadius, hostCornerRadius > 0 {
            return hostCornerRadius
        }
        return osMajorVersion >= 26 ? modernWindowCornerRadius : windowCornerRadius
    }
    let stage = ContentStageView()
    let stageShadowView: NSView = PassThroughChromeView()
    let stageBorderView: NSView = PassThroughChromeView()
    let windowBorderView: NSView = PassThroughChromeView()
    let libraryStageDismissOverlay = LibraryStageDismissOverlayView()
    let stageSplitDropOverlay = StageSplitDropOverlayView()
    var stageSplitDropContextProvider: ((UUID, UUID?) -> StageSplitDropContext?)?
    let sidebar = SidebarContainerView()
    let sidebarResizeHandle = SidebarResizeHandle()
    let folderPreviewOverlay = SidebarFolderPreviewOverlayView()
    let inlineURLBar = SidebarInlineURLBarView()
    let commandBar = CommandBarView()
    let tabSwitcherHUD = TabSwitcherHUDView()
    let background = NSVisualEffectView()
    let tint = NSView()
    let themeGradientLayer = CAGradientLayer()
    let themeNoiseLayer = CALayer()
    let bezelProgressView = TopBezelLoadingIndicatorView()
    private(set) var paneBezelProgressViews: [UUID: TopBezelLoadingIndicatorView] = [:]
    private var paneLoadingStatesByID: [UUID: Bool] = [:]
    let permissionPopoverController = StagePermissionPopoverController()
    var commandBarTargetPaneItemID: UUID?
    let toastContainer = PassThroughToastContainerView()
    let toastVisualEffectView = NSVisualEffectView()
    private let toastSurfaceOverlayView = NSView()
    let toastSurfaceGradientLayer = CAGradientLayer()
    private let toastInnerRimLayer = CALayer()
    let toastShareButton = ToastShareButton(frame: .zero)
    let toastSaveButton = ToastShareButton(
        frame: .zero,
        symbolName: "square.and.arrow.down",
        accessibilityLabelText: "Save PNG",
        tooltipText: "Save PNG"
    )
    private let toastLabel = NSTextField(labelWithString: "")
    let toastIcon = NSImageView()
    private(set) var activeToastIconSymbolName: String?
    private var toastTimer: Timer?
    private var toastTimerFireDate: Date?
    private var toastRemainingDuration: TimeInterval = 0
    private(set) var isPointerHoveringToast = false
    private var noiseTextureObserver: NSObjectProtocol?
    private var activeToastDuration: TimeInterval = 2.0
    private var activeSharePicker: NSSharingServicePicker?
    var onPresentToastSharePicker: ((URL, NSView) -> Bool)?
    private var activeToastSaveAction: (() -> Void)?
    private(set) var toastAnimationPhase: ToastAnimationPhase = .hidden
    private var toastAnimationToken: UInt64 = 0
    private var toastCurrentCornerRadius: CGFloat = 14
    private(set) var isBezelProgressActive = false
    private(set) var bezelProgressFraction: CGFloat = 0
    private(set) var activeToastMessage: String?
    private(set) var activeToastKeycapToken: String?
    private(set) var activeToastShareURL: URL?
    private(set) var isSharingToastURL = false
    var isToastVisible: Bool { !toastContainer.isHidden && activeToastMessage != nil }
    var isToastDarkStyle: Bool {
        BrowserAppearance.toastUsesDarkStyle(for: activeTheme, effectiveAppearance: effectiveAppearance)
    }
    var hasToastSaveAction: Bool { activeToastSaveAction != nil }
    var isToastAutoDismissTimerActive: Bool { toastTimer?.isValid == true }
    private(set) var activeTheme: SpaceTheme = .default
    private(set) var presentation = SidebarPresentation()
    var onSidebarWidthCommitted: ((CGFloat) -> Void)?
    private var isResizingSidebar = false
    private var resizeStartWidth: CGFloat?
    private var isDraggingSidebarItem = false
    private var titlebarDragHandler = WindowTitlebarDragHandler()
    private var dockingProgress: CGFloat = 1
    private var dockingAnimation: SidebarDockingAnimation?
    private var animatedSidebarWidth: CGFloat?
    private var libraryAnimation: SidebarDockingAnimation?
    private var lastStageShadowPathSize: CGSize = .zero
    var isLibraryTransitionAnimating: Bool { libraryAnimation != nil }
    private var isClosingLibraryFromApply = false
    private(set) var isHTML5FullScreen = false

    var isLibraryStageDismissOverlayVisible: Bool {
        !libraryStageDismissOverlay.isHidden
    }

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
        addSubview(background)
        addSubview(tint)
        configureStageChromeViews()
        addSubview(stageShadowView)
        addSubview(stage)
        addSubview(stageBorderView)
        addSubview(libraryStageDismissOverlay)
        addSubview(stageSplitDropOverlay)
        addSubview(sidebar)
        addSubview(sidebarResizeHandle)
        addSubview(folderPreviewOverlay)
        addSubview(bezelProgressView)
        addSubview(inlineURLBar)
        configureToastView()
        toastContainer.onHoverChanged = { [weak self] hovered in
            self?.handleToastHoverChanged(hovered)
        }
        addSubview(toastContainer)
        noiseTextureObserver = NotificationCenter.default.addObserver(
            forName: BrowserAppearance.noiseTextureDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.themeNoiseLayer.backgroundColor = BrowserAppearance.noisePatternCGColor
            CATransaction.commit()
        }
        addSubview(commandBar)
        addSubview(tabSwitcherHUD)
        addSubview(windowBorderView)
        stage.onSplitModeChanged = { [weak self] _ in
            guard let self else { return }
            self.syncStageChromeVisibility()
            self.syncSplitPaneBezelProgressViews(animated: false)
            self.syncCommandBarTargetHorizontalBounds()
        }
        stage.onSplitLayoutChanged = { [weak self] in
            guard let self else { return }
            self.layoutBezelProgressView()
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
        sidebar.layoutDelegate = self
        sidebar.installEdgeTracking(in: self)
        sidebar.onDragSessionChanged = { [weak self] draggedItemID, dragToken in
            self?.handleSidebarDragSessionChanged(draggedItemID: draggedItemID, dragToken: dragToken)
        }
        stageSplitDropOverlay.onDragOverStageChanged = { [weak self] overStage in
            self?.sidebar.model.setDraggingOverStage(overStage)
        }
        sidebar.isPointInAuxiliaryOverlay = { [weak self] pointInWindow in
            guard let self else { return false }
            return self.folderPreviewOverlay.containsWindowPoint(pointInWindow)
        }
        sidebar.model.onFolderPreviewChanged = { [weak self] anchor in
            self?.syncFolderPreviewOverlay(anchor)
        }
        folderPreviewOverlay.onHoverChanged = { [weak self] hovered in
            self?.sidebar.model.folderPreviewCardHoverChanged(hovered)
        }
        folderPreviewOverlay.onSearchFocusChanged = { [weak self] focused in
            self?.sidebar.model.folderPreviewSearchFocusChanged(focused)
        }
        folderPreviewOverlay.onDidDismissWithFocus = { [weak self] in
            self?.sidebar.model.restoreWebFocus()
        }
        folderPreviewOverlay.onSelectTab = { [weak self] tabID in
            guard let self else { return }
            self.folderPreviewOverlay.hide(restoreFocus: false)
            self.sidebar.model.dismissFolderPreview()
            self.sidebar.model.selectItem(id: tabID)
        }
        folderPreviewOverlay.onRequestDismiss = { [weak self] restoreFocus in
            guard let self else { return }
            self.folderPreviewOverlay.hide(restoreFocus: restoreFocus)
            self.sidebar.model.dismissFolderPreview()
        }
        inlineURLBar.onOutsideMouseDown = { [weak self] windowPoint in
            self?.sidebar.recordPointerLocation(inWindow: windowPoint)
        }
        inlineURLBar.onPresentationChanged = { [weak self] visible in
            self?.handleInlineURLBarPresentationChanged(visible)
        }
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
        libraryStageDismissOverlay.onClickDismiss = { [weak self] in
            self?.sidebar.model.closeLibrary()
        }
        libraryStageDismissOverlay.isHidden = true
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureStageChromeViews() {
        stageShadowView.wantsLayer = true
        stageShadowView.layer?.masksToBounds = false
        stageShadowView.layer?.backgroundColor = NSColor.clear.cgColor
        stageShadowView.layer?.cornerRadius = ContentStageView.cornerRadius
        stageShadowView.layer?.cornerCurve = .continuous
        stageShadowView.layer?.shadowColor = NSColor.black.cgColor
        stageShadowView.layer?.shadowRadius = 4.0
        stageShadowView.layer?.shadowOffset = CGSize(width: 0, height: -1.0)

        stageBorderView.wantsLayer = true
        stageBorderView.layer?.masksToBounds = false
        stageBorderView.layer?.backgroundColor = NSColor.clear.cgColor
        stageBorderView.layer?.cornerRadius = ContentStageView.cornerRadius
        stageBorderView.layer?.cornerCurve = .continuous
        stageBorderView.layer?.borderWidth = 0.5

        windowBorderView.wantsLayer = true
        windowBorderView.layer?.masksToBounds = false
        windowBorderView.layer?.backgroundColor = NSColor.clear.cgColor
        windowBorderView.layer?.cornerRadius = Self.resolvedWindowCornerRadius(hostCornerRadius: nil)
        windowBorderView.layer?.cornerCurve = .continuous
        windowBorderView.layer?.borderWidth = Self.windowBorderWidth
        syncStageChromeVisibility()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncWindowCornerChrome()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncWindowCornerChrome()
    }

    func syncWindowCornerChrome() {
        let inNativeFullScreen = window?.styleMask.contains(.fullScreen) == true
        let activeCornerRadius: CGFloat = inNativeFullScreen
            ? 0
            : Self.resolvedWindowCornerRadius(hostCornerRadius: superview?.layer?.cornerRadius)
        let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        let nextMask = activeCornerRadius > 0
            ? Self.cachedWindowCornerMaskImage(cornerRadius: activeCornerRadius, scale: scale)
            : nil
        if background.maskImage !== nextMask {
            background.maskImage = nextMask
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shouldClipTint = activeCornerRadius > 0
        if tint.layer?.cornerRadius != activeCornerRadius {
            tint.layer?.cornerRadius = activeCornerRadius
        }
        if tint.layer?.cornerCurve != .continuous {
            tint.layer?.cornerCurve = .continuous
        }
        if tint.layer?.masksToBounds != shouldClipTint {
            tint.layer?.masksToBounds = shouldClipTint
        }
        if windowBorderView.layer?.cornerRadius != activeCornerRadius {
            windowBorderView.layer?.cornerRadius = activeCornerRadius
        }
        if windowBorderView.layer?.cornerCurve != .continuous {
            windowBorderView.layer?.cornerCurve = .continuous
        }
        CATransaction.commit()
        windowBorderView.isHidden = isHTML5FullScreen || inNativeFullScreen
    }

    private func syncStageChromeVisibility() {
        let hideOuterChrome = stage.isSplitMode || isHTML5FullScreen
        stageShadowView.isHidden = hideOuterChrome
        stageBorderView.isHidden = hideOuterChrome
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageShadowView.layer?.shadowOpacity = stage.showsEmptyBackdrop
            ? colors.stageShadowOpacity * 0.55
            : colors.stageShadowOpacity
        CATransaction.commit()
        syncWindowCornerChrome()
    }

    func setHTML5FullScreen(_ active: Bool, targetItemID: UUID? = nil) {
        let changed = (isHTML5FullScreen != active)
        isHTML5FullScreen = active
        if active {
            sidebar.model.dismissFolderPreview()
            sidebar.model.dismissLibraryHoverStack()
            sidebar.isHidden = true
            bezelProgressView.isHidden = true
            for indicator in paneBezelProgressViews.values {
                indicator.isHidden = true
            }
            sidebarResizeHandle.isHidden = true
            libraryStageDismissOverlay.isHidden = true
        } else {
            sidebar.isHidden = false
            if usesPerPaneBezelProgress {
                bezelProgressView.isHidden = true
                syncSplitPaneBezelProgressViews(animated: false)
            } else {
                bezelProgressView.isHidden = !isBezelProgressActive
            }
        }
        stage.setHTML5FullScreen(active, targetItemID: targetItemID)
        syncStageChromeVisibility()
        if changed || bounds.width > 0 {
            needsLayout = true
            if bounds.width > 0 && bounds.height > 0 {
                layoutSubtreeIfNeeded()
            }
        }
    }

    private func updateStageChromeAppearance() {
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageShadowView.layer?.shadowOpacity = colors.stageShadowOpacity
        stageBorderView.layer?.borderColor = BrowserAppearance.stageBorderColor(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        ).cgColor
        windowBorderView.layer?.borderColor = BrowserAppearance.windowBorderColor(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        ).cgColor
        CATransaction.commit()
    }

    var usesPerPaneBezelProgress: Bool {
        stage.isSplitMode && stage.splitOrientation == .horizontal
    }

    func updateLoadingProgress(isLoading: Bool, progress: Double, animated: Bool = true) {
        if usesPerPaneBezelProgress {
            bezelProgressView.setLoading(false, animated: false)
            updateBezelProgressAppearance()
            syncSplitPaneBezelProgressViews(animated: animated)
            return
        }
        let clamped = CGFloat(min(1.0, max(0.0, progress.isFinite ? progress : 0.0)))
        if !isLoading && !isBezelProgressActive && bezelProgressFraction == 0 && bezelProgressView.isHidden {
            return
        }
        if isLoading {
            isBezelProgressActive = true
            bezelProgressFraction = max(0.08, clamped)
        } else {
            let wasActive = isBezelProgressActive
            isBezelProgressActive = false
            bezelProgressFraction = wasActive ? (animated ? 1.0 : 0.0) : 0.0
        }
        updateBezelProgressAppearance()
        bezelProgressView.updateStageGeometry(
            stageFrame: stage.frame,
            containerHeight: bounds.height,
            topBezelHeight: Self.topStageInset
        )
        bezelProgressView.setLoading(isLoading, animated: animated)
    }

    func updateSplitPaneLoadingStates(_ states: [UUID: Bool], animated: Bool = true) {
        paneLoadingStatesByID = states
        syncSplitPaneBezelProgressViews(animated: animated)
    }

    private func syncSplitPaneBezelProgressViews(animated: Bool) {
        guard usesPerPaneBezelProgress else {
            if !paneBezelProgressViews.isEmpty {
                for indicator in paneBezelProgressViews.values {
                    indicator.setLoading(false, animated: false)
                    indicator.removeFromSuperview()
                }
                paneBezelProgressViews.removeAll()
            }
            return
        }

        bezelProgressView.setLoading(false, animated: false)
        let activePaneIDs = Set(stage.paneViews.map(\.itemID))
        for (itemID, indicator) in paneBezelProgressViews where !activePaneIDs.contains(itemID) {
            indicator.setLoading(false, animated: false)
            indicator.removeFromSuperview()
            paneBezelProgressViews.removeValue(forKey: itemID)
        }

        let usesLightInk = BrowserAppearance.usesLightBezelInk(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        )
        var anyLoading = false
        for pane in stage.paneViews {
            let indicator: TopBezelLoadingIndicatorView
            if let existing = paneBezelProgressViews[pane.itemID] {
                indicator = existing
            } else {
                let created = TopBezelLoadingIndicatorView()
                addSubview(created, positioned: .above, relativeTo: bezelProgressView)
                paneBezelProgressViews[pane.itemID] = created
                indicator = created
            }
            let paneFrameInContainer = stage.paneFrame(for: pane.itemID, in: self) ?? stage.frame
            indicator.setInkPolarity(usesLightInk: usesLightInk)
            indicator.updateStageGeometry(
                stageFrame: paneFrameInContainer,
                containerHeight: bounds.height,
                topBezelHeight: Self.topStageInset
            )
            let paneLoading = paneLoadingStatesByID[pane.itemID] ?? pane.headerModel.isLoading
            if paneLoading {
                anyLoading = true
            }
            if isHTML5FullScreen {
                indicator.isHidden = true
            } else {
                indicator.setLoading(paneLoading, animated: animated)
            }
        }
        isBezelProgressActive = anyLoading
    }

    private func updateBezelProgressAppearance() {
        let usesLightInk = BrowserAppearance.usesLightBezelInk(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        )
        bezelProgressView.setInkPolarity(usesLightInk: usesLightInk)
        for indicator in paneBezelProgressViews.values {
            indicator.setInkPolarity(usesLightInk: usesLightInk)
        }
    }

    private func layoutBezelProgressView() {
        bezelProgressView.updateStageGeometry(
            stageFrame: stage.frame,
            containerHeight: bounds.height,
            topBezelHeight: Self.topStageInset
        )
        guard usesPerPaneBezelProgress else { return }
        for (itemID, indicator) in paneBezelProgressViews {
            guard let paneFrameInContainer = stage.paneFrame(for: itemID, in: self) else { continue }
            indicator.updateStageGeometry(
                stageFrame: paneFrameInContainer,
                containerHeight: bounds.height,
                topBezelHeight: Self.topStageInset
            )
        }
    }

    func resolvePermissionPopoverAnchor(requestingItemID: UUID? = nil) -> (view: NSView?, rect: NSRect?) {
        if stage.peekModel.isPresented {
            let peekCard = stage.peekContainerView.cardClipView
            if !peekCard.isHiddenOrHasHiddenAncestor,
               peekCard.bounds.width > 0,
               peekCard.bounds.height > 0 {
                let anchorHeight = min(28, peekCard.bounds.height)
                let peekRect = NSRect(
                    x: 16,
                    y: max(0, peekCard.bounds.maxY - anchorHeight),
                    width: 24,
                    height: max(1, anchorHeight)
                )
                return (peekCard, peekRect)
            }
            let fallbackRect = NSRect(
                x: 24,
                y: max(0, stage.bounds.maxY - 6),
                width: 24,
                height: 6
            )
            return (stage, fallbackRect)
        }
        let targetItemID = requestingItemID ?? stage.permissionPromptItemID
        if stage.isSplitMode {
            let pane = targetItemID.flatMap { stage.paneView(for: $0) }
                ?? stage.paneViews.first(where: { $0.headerModel.isFocused })
                ?? stage.paneViews.first
            if let pane {
                if let anchor = pane.headerModel.siteControlsAnchorView,
                   !anchor.isHiddenOrHasHiddenAncestor {
                    return (anchor, nil)
                }
                let header = pane.headerHostingView
                if !header.isHiddenOrHasHiddenAncestor {
                    let fallbackRect = NSRect(
                        x: max(0, header.bounds.maxX - 72),
                        y: 0,
                        width: 24,
                        height: max(1, header.bounds.height)
                    )
                    return (header, fallbackRect)
                }
            }
        }
        if presentation.visible,
           let sidebarAnchor = sidebar.model.siteControlsAnchorView,
           !sidebarAnchor.isHiddenOrHasHiddenAncestor {
            return (sidebarAnchor, nil)
        }
        let fallbackRect = NSRect(
            x: 24,
            y: max(0, stage.bounds.maxY - 6),
            width: 24,
            height: 6
        )
        return (stage, fallbackRect)
    }

    func syncPermissionPopover(requestingItemID: UUID? = nil) {
        let prompt = stage.permissionModel.prompt
        guard prompt != nil else {
            permissionPopoverController.dismiss()
            return
        }
        let anchor = resolvePermissionPopoverAnchor(requestingItemID: requestingItemID)
        let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        )
        permissionPopoverController.sync(
            prompt: prompt,
            model: stage.permissionModel,
            anchorView: anchor.view,
            anchorRect: anchor.rect,
            appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
        )
    }

    func syncCommandBarTargetHorizontalBounds() {
        guard !commandBar.isHidden,
              !commandBar.model.newTab,
              stage.isSplitMode,
              stage.splitOrientation == .horizontal,
              let targetPaneID = commandBarTargetPaneItemID,
              let targetPane = stage.paneView(for: targetPaneID),
              let paneFrame = stage.paneFrame(for: targetPane.itemID, in: self) else {
            commandBar.setTargetHorizontalBounds(nil)
            return
        }
        commandBar.setTargetHorizontalBounds(paneFrame)
    }

    private static let toastActionMaskImage = makeToastMaskImage(cornerRadius: 14)
    private static let toastCompactMaskImage = makeToastMaskImage(cornerRadius: 12)

    private static func makeToastMaskImage(cornerRadius: CGFloat) -> NSImage {
        let side = cornerRadius * 2 + 4
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        let cap = cornerRadius + 1
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }

    private func configureToastView() {
        toastContainer.wantsLayer = true
        if #available(macOS 14.0, *) {
            toastContainer.clipsToBounds = false
        }
        toastContainer.isHidden = true
        toastContainer.isInteractive = false
        toastContainer.layer?.masksToBounds = false
        toastContainer.layer?.backgroundColor = NSColor.clear.cgColor
        toastContainer.layer?.shadowColor = NSColor.black.cgColor
        toastContainer.layer?.shadowRadius = 18
        toastContainer.layer?.shadowOffset = CGSize(width: 0, height: -5)

        toastVisualEffectView.material = .hudWindow
        toastVisualEffectView.blendingMode = .withinWindow
        toastVisualEffectView.state = .active
        toastVisualEffectView.wantsLayer = true
        toastVisualEffectView.layer?.cornerRadius = toastCurrentCornerRadius
        toastVisualEffectView.layer?.cornerCurve = .continuous
        toastVisualEffectView.layer?.masksToBounds = true
        toastVisualEffectView.maskImage = Self.toastActionMaskImage

        toastSurfaceOverlayView.wantsLayer = true
        toastSurfaceOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
        toastSurfaceOverlayView.layer?.cornerRadius = toastCurrentCornerRadius
        toastSurfaceOverlayView.layer?.cornerCurve = .continuous
        toastSurfaceOverlayView.layer?.masksToBounds = true
        toastSurfaceOverlayView.layer?.borderWidth = 0.75

        toastSurfaceGradientLayer.cornerRadius = toastCurrentCornerRadius
        toastSurfaceGradientLayer.cornerCurve = .continuous
        toastSurfaceGradientLayer.masksToBounds = true
        toastSurfaceGradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        toastSurfaceGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        toastSurfaceOverlayView.layer?.insertSublayer(toastSurfaceGradientLayer, at: 0)

        toastInnerRimLayer.cornerRadius = toastCurrentCornerRadius - 0.75
        toastInnerRimLayer.cornerCurve = .continuous
        toastInnerRimLayer.borderWidth = 0.75
        toastInnerRimLayer.backgroundColor = NSColor.clear.cgColor
        toastSurfaceOverlayView.layer?.addSublayer(toastInnerRimLayer)

        toastIcon.imageScaling = .scaleProportionallyDown
        toastIcon.isHidden = true
        activeToastIconSymbolName = nil
        toastLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        toastLabel.lineBreakMode = .byTruncatingTail
        toastShareButton.isHidden = true
        toastShareButton.target = self
        toastShareButton.action = #selector(handleToastShareButtonClicked)
        toastSaveButton.isHidden = true
        toastSaveButton.target = self
        toastSaveButton.action = #selector(handleToastSaveButtonClicked)
        toastContainer.interactiveButton = toastShareButton
        toastContainer.extraInteractiveButtons = [toastSaveButton]
        toastContainer.addSubview(toastVisualEffectView)
        toastContainer.addSubview(toastSurfaceOverlayView)
        toastContainer.addSubview(toastIcon)
        toastContainer.addSubview(toastLabel)
        toastContainer.addSubview(toastSaveButton)
        toastContainer.addSubview(toastShareButton)
        updateToastAppearance()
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
        let wasVisible = isToastVisible && toastAnimationPhase != .dismissing
        toastTimer?.invalidate()
        toastTimer = nil
        activeSharePicker = nil
        isSharingToastURL = false
        toastAnimationToken &+= 1
        let expectedToken = toastAnimationToken

        activeToastMessage = message
        activeToastKeycapToken = keycapToken
        activeToastShareURL = shareURL
        activeToastSaveAction = onSave
        activeToastDuration = duration
        let showsShareButton = (shareURL != nil)
        let showsSaveButton = (onSave != nil)
        let showsActionButtons = showsShareButton || showsSaveButton
        let resolvedSymbol: String?
        if let explicitSymbol = iconSymbolName {
            resolvedSymbol = explicitSymbol
        } else if showsActionButtons || !showsDefaultIcon {
            resolvedSymbol = nil
        } else {
            resolvedSymbol = "checkmark.circle.fill"
        }
        if let resolvedSymbol,
           let symbol = NSImage(systemSymbolName: resolvedSymbol, accessibilityDescription: nil) {
            toastIcon.image = symbol
            toastIcon.symbolConfiguration = NSImage.SymbolConfiguration(
                pointSize: showsActionButtons ? 15.0 : 13.5,
                weight: .semibold
            )
            toastIcon.isHidden = false
            activeToastIconSymbolName = resolvedSymbol
        } else {
            toastIcon.image = nil
            toastIcon.isHidden = true
            activeToastIconSymbolName = nil
        }
        toastShareButton.isHidden = !showsShareButton
        toastSaveButton.isHidden = !showsSaveButton
        toastContainer.isInteractive = true
        toastContainer.isHidden = false
        toastAnimationPhase = .visible
        updateToastAppearance()
        layoutToastView()
        animateToastEntrance(isReplacement: wasVisible, token: expectedToken)
        if duration > 0 {
            scheduleToastAutoDismiss(duration: duration)
        }
    }

    func dismissToast(animated: Bool = true) {
        toastTimer?.invalidate()
        toastTimer = nil
        activeSharePicker = nil
        isSharingToastURL = false
        activeToastMessage = nil
        activeToastKeycapToken = nil
        activeToastShareURL = nil
        activeToastSaveAction = nil
        toastContainer.isInteractive = false
        toastAnimationToken &+= 1
        let expectedToken = toastAnimationToken

        guard animated,
              !toastContainer.isHidden,
              ArcMotion.shouldAnimate(window: window),
              let layer = toastContainer.layer else {
            finishToastDismissImmediately()
            return
        }

        toastAnimationPhase = .dismissing
        let endTransform = ArcMotion.anchoredTransform(
            bounds: toastContainer.bounds,
            currentAnchor: layer.anchorPoint,
            visualAnchor: .topCenter,
            scale: Self.toastExitScale,
            visualOffset: CGSize(width: 0, height: Self.toastExitVerticalOffset),
            isGeometryFlipped: layer.isGeometryFlipped
        )
        let currentTransform = layer.presentation()?.transform ?? layer.transform
        let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.toastAnimationToken == expectedToken else { return }
            self.finishToastDismissImmediately()
        }
        let transformAnim = ArcMotion.basicAnimation(
            keyPath: "transform",
            duration: Self.toastExitTransformDuration,
            fromValue: NSValue(caTransform3D: currentTransform),
            toValue: NSValue(caTransform3D: endTransform),
            timingFunction: ArcMotion.dismissTimingFunction
        )
        let opacityAnim = ArcMotion.basicAnimation(
            keyPath: "opacity",
            duration: Self.toastExitFadeDuration,
            fromValue: currentOpacity,
            toValue: Float(0.0),
            timingFunction: ArcMotion.dismissTimingFunction
        )
        layer.removeAnimation(forKey: "toastTransform")
        layer.removeAnimation(forKey: "toastOpacity")
        layer.transform = endTransform
        layer.opacity = 0.0
        layer.add(transformAnim, forKey: "toastTransform")
        layer.add(opacityAnim, forKey: "toastOpacity")
        CATransaction.commit()
    }

    private func animateToastEntrance(isReplacement: Bool, token expectedToken: UInt64) {
        guard let layer = toastContainer.layer else {
            toastAnimationPhase = .visible
            return
        }
        guard ArcMotion.shouldAnimate(window: window) else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: "toastTransform")
            layer.removeAnimation(forKey: "toastOpacity")
            layer.transform = CATransform3DIdentity
            layer.opacity = 1.0
            CATransaction.commit()
            toastAnimationPhase = .visible
            return
        }

        toastAnimationPhase = .presenting
        let startTransform = ArcMotion.anchoredTransform(
            bounds: toastContainer.bounds,
            currentAnchor: layer.anchorPoint,
            visualAnchor: .topCenter,
            scale: isReplacement ? 0.92 : Self.toastEntranceScale,
            visualOffset: CGSize(width: 0, height: isReplacement ? -6 : Self.toastEntranceVerticalOffset),
            isGeometryFlipped: layer.isGeometryFlipped
        )
        let spec = isReplacement ? ArcMotion.toastPulse : ArcMotion.toastPopIn

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.toastAnimationToken == expectedToken else { return }
            self.toastAnimationPhase = .visible
        }
        layer.removeAnimation(forKey: "toastTransform")
        layer.removeAnimation(forKey: "toastOpacity")
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0

        let spring = ArcMotion.springAnimation(
            keyPath: "transform",
            spec: spec,
            fromValue: NSValue(caTransform3D: startTransform),
            toValue: NSValue(caTransform3D: CATransform3DIdentity)
        )
        layer.add(spring, forKey: "toastTransform")

        if !isReplacement {
            let fade = ArcMotion.basicAnimation(
                keyPath: "opacity",
                duration: Self.toastEntranceFadeDuration,
                fromValue: Float(0.0),
                toValue: Float(1.0),
                timingFunction: ArcMotion.fadeInTimingFunction
            )
            layer.add(fade, forKey: "toastOpacity")
        }
        CATransaction.commit()
    }

    private func finishToastDismissImmediately() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        toastContainer.layer?.removeAnimation(forKey: "toastTransform")
        toastContainer.layer?.removeAnimation(forKey: "toastOpacity")
        toastContainer.layer?.transform = CATransform3DIdentity
        toastContainer.layer?.opacity = 1.0
        CATransaction.commit()
        toastShareButton.isHidden = true
        toastSaveButton.isHidden = true
        toastContainer.isInteractive = false
        toastContainer.isHidden = true
        toastAnimationPhase = .hidden
    }

    private func scheduleToastAutoDismiss(duration: TimeInterval) {
        toastTimer?.invalidate()
        toastTimer = nil
        toastTimerFireDate = nil
        toastRemainingDuration = duration
        guard duration > 0 else { return }
        guard !isPointerHoveringToast else { return }
        toastTimerFireDate = Date().addingTimeInterval(duration)
        toastTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            guard let self, !self.isSharingToastURL, !self.isPointerHoveringToast else { return }
            self.toastTimerFireDate = nil
            self.toastRemainingDuration = 0
            self.dismissToast()
        }
    }

    private func handleToastHoverChanged(_ hovered: Bool) {
        guard isPointerHoveringToast != hovered else { return }
        isPointerHoveringToast = hovered
        guard isToastVisible, !isSharingToastURL else { return }
        if hovered {
            if let fireDate = toastTimerFireDate {
                toastRemainingDuration = max(0.35, fireDate.timeIntervalSinceNow)
            }
            toastTimer?.invalidate()
            toastTimer = nil
            toastTimerFireDate = nil
        } else if activeToastDuration > 0 {
            let resumeDelay = toastRemainingDuration > 0 ? toastRemainingDuration : activeToastDuration
            scheduleToastAutoDismiss(duration: resumeDelay)
        }
    }

    @objc func handleToastSaveButtonClicked() {
        guard let action = activeToastSaveAction, isToastVisible else { return }
        dismissToast()
        action()
    }

    @objc func handleToastShareButtonClicked() {
        guard let url = activeToastShareURL, isToastVisible else { return }
        toastTimer?.invalidate()
        toastTimer = nil
        isSharingToastURL = true
        if onPresentToastSharePicker?(url, toastShareButton) == true {
            return
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        activeSharePicker = picker
        picker.show(relativeTo: toastShareButton.bounds, of: toastShareButton, preferredEdge: .minY)
    }

    func finishToastSharePresentation(didChooseService: Bool) {
        isSharingToastURL = false
        activeSharePicker = nil
        if didChooseService {
            dismissToast()
        } else if activeToastMessage != nil && activeToastDuration > 0 {
            scheduleToastAutoDismiss(duration: activeToastDuration)
        }
    }

    private func updateToastAppearance() {
        let palette = BrowserAppearance.toastPalette(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        )
        let targetAppearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        if toastVisualEffectView.appearance?.name != targetAppearance?.name {
            toastVisualEffectView.appearance = targetAppearance
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        toastSurfaceOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
        toastSurfaceGradientLayer.colors = [palette.topColor.cgColor, palette.bottomColor.cgColor]
        toastSurfaceGradientLayer.locations = [0.0, 1.0]
        toastSurfaceOverlayView.layer?.borderColor = palette.borderColor.cgColor
        toastInnerRimLayer.borderColor = palette.innerRimColor.cgColor
        toastContainer.layer?.shadowOpacity = palette.isDark ? 0.42 : 0.24
        toastContainer.layer?.shadowRadius = palette.isDark ? 18 : 16
        toastContainer.layer?.shadowOffset = CGSize(width: 0, height: palette.isDark ? -6 : -5)
        toastLabel.textColor = palette.foregroundColor
        toastIcon.contentTintColor = palette.foregroundColor
        CATransaction.commit()
        applyToastLabelContent(palette: palette)
        toastShareButton.applyPalette(palette)
        toastSaveButton.applyPalette(palette)
    }

    private func applyToastLabelContent(palette: BrowserAppearance.ToastPalette? = nil) {
        let resolvedPalette = palette ?? BrowserAppearance.toastPalette(
            for: activeTheme,
            effectiveAppearance: effectiveAppearance
        )
        let showsActionButtons = !toastShareButton.isHidden || !toastSaveButton.isHidden
        let font = NSFont.systemFont(ofSize: showsActionButtons ? 14.5 : 13.5, weight: .semibold)
        let message = activeToastMessage ?? ""
        if let keycap = activeToastKeycapToken,
           !keycap.isEmpty,
           let range = message.range(of: keycap) {
            let attributed = NSMutableAttributedString()
            let textAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: resolvedPalette.foregroundColor
            ]
            let prefix = String(message[..<range.lowerBound])
            let suffix = String(message[range.upperBound...])
            if !prefix.isEmpty {
                attributed.append(NSAttributedString(string: prefix, attributes: textAttrs))
            }
            let attachment = makeToastKeycapAttachment(token: keycap, baseFont: font, palette: resolvedPalette)
            attributed.append(NSAttributedString(attachment: attachment))
            if !suffix.isEmpty {
                attributed.append(NSAttributedString(string: suffix, attributes: textAttrs))
            }
            toastLabel.attributedStringValue = attributed
        } else {
            toastLabel.font = font
            toastLabel.textColor = resolvedPalette.foregroundColor
            toastLabel.stringValue = message
        }
    }

    private func makeToastKeycapAttachment(
        token: String,
        baseFont: NSFont,
        palette: BrowserAppearance.ToastPalette
    ) -> NSTextAttachment {
        let keycapFont = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: keycapFont,
            .foregroundColor: palette.foregroundColor
        ]
        let textSize = (token as NSString).size(withAttributes: textAttrs)
        let horizontalInset: CGFloat = 7
        let pillWidth = max(28, (textSize.width + horizontalInset * 2).rounded(.up))
        let pillHeight: CGFloat = 24
        let size = NSSize(width: pillWidth, height: pillHeight)
        let image = NSImage(size: size, flipped: false) { rect in
            let pillRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)
            let fill = palette.isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.08)
            let stroke = palette.isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(0.08)
            fill.setFill()
            path.fill()
            stroke.setStroke()
            path.lineWidth = 0.75
            path.stroke()
            let drawRect = NSRect(
                x: ((rect.width - textSize.width) / 2).rounded(),
                y: ((rect.height - textSize.height) / 2).rounded(),
                width: textSize.width,
                height: textSize.height
            )
            (token as NSString).draw(in: drawRect, withAttributes: textAttrs)
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(
            x: 0,
            y: ((baseFont.capHeight - pillHeight) / 2).rounded(),
            width: pillWidth,
            height: pillHeight
        )
        return attachment
    }

    private func layoutToastView() {
        guard !toastContainer.isHidden, toastAnimationPhase != .dismissing else { return }
        let showsShareButton = !toastShareButton.isHidden
        let showsSaveButton = !toastSaveButton.isHidden
        let showsActionButtons = showsShareButton || showsSaveButton
        applyToastLabelContent()
        toastLabel.sizeToFit()
        let rightEdge = stage.frame.width > 160 ? stage.frame.maxX : bounds.maxX
        let topEdge = stage.frame.height > 80
            ? (stage.frame.maxY - stage.developerModeBarOccupiedHeight)
            : bounds.maxY
        let maxAvailableWidth = max(140, bounds.width - 32)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cornerRadius: CGFloat = showsActionButtons ? 14 : 12
        toastCurrentCornerRadius = cornerRadius

        if showsActionButtons {
            let showsIcon = !toastIcon.isHidden
            let paddingLeft: CGFloat = showsIcon ? 14 : 16
            let paddingRight: CGFloat = 8
            let iconSize: CGFloat = 17
            let iconToLabelSpacing: CGFloat = 9
            let labelToButtonSpacing: CGFloat = 14
            let buttonSpacing: CGFloat = 6
            let buttonWidth: CGFloat = 34
            let buttonHeight: CGFloat = 30
            let height: CGFloat = 46
            let buttonCount = (showsShareButton ? 1 : 0) + (showsSaveButton ? 1 : 0)
            let buttonsTotalWidth = CGFloat(buttonCount) * buttonWidth + CGFloat(max(0, buttonCount - 1)) * buttonSpacing
            let leadingBlockWidth = showsIcon ? (paddingLeft + iconSize + iconToLabelSpacing) : paddingLeft
            let contentWidth = leadingBlockWidth + toastLabel.frame.width + labelToButtonSpacing + buttonsTotalWidth + paddingRight
            let minWidth: CGFloat = showsIcon ? 188 : 168
            let width = min(max(minWidth, contentWidth.rounded(.up)), maxAvailableWidth)
            let x = max(16, (rightEdge - width - Self.toastAnchorEdgeInset).rounded())
            let y = max(16, (topEdge - height - Self.toastAnchorEdgeInset).rounded())
            toastContainer.frame = NSRect(x: x, y: y, width: width, height: height)
            toastIcon.frame = showsIcon
                ? NSRect(
                    x: paddingLeft,
                    y: ((height - iconSize) / 2).rounded(),
                    width: iconSize,
                    height: iconSize
                )
                : .zero
            let labelWidth = max(0, width - leadingBlockWidth - labelToButtonSpacing - buttonsTotalWidth - paddingRight)
            toastLabel.frame = NSRect(
                x: leadingBlockWidth,
                y: ((height - toastLabel.frame.height) / 2).rounded(),
                width: labelWidth,
                height: toastLabel.frame.height
            )
            var trailingX = width - paddingRight
            if showsShareButton {
                trailingX -= buttonWidth
                toastShareButton.frame = NSRect(
                    x: trailingX,
                    y: ((height - buttonHeight) / 2).rounded(),
                    width: buttonWidth,
                    height: buttonHeight
                )
                trailingX -= buttonSpacing
            }
            if showsSaveButton {
                trailingX -= buttonWidth
                toastSaveButton.frame = NSRect(
                    x: trailingX,
                    y: ((height - buttonHeight) / 2).rounded(),
                    width: buttonWidth,
                    height: buttonHeight
                )
            }
        } else {
            let showsIcon = !toastIcon.isHidden
            let iconSize: CGFloat = 15
            let spacing: CGFloat = 8
            let paddingX: CGFloat = showsIcon ? 14 : 16
            let height: CGFloat = showsIcon ? 38 : (activeToastKeycapToken != nil ? 44 : 38)
            let leadingBlockWidth = showsIcon ? (paddingX + iconSize + spacing) : paddingX
            let width = min(max(128, (leadingBlockWidth + toastLabel.frame.width + paddingX).rounded(.up)), maxAvailableWidth)
            let x = max(16, (rightEdge - width - Self.toastAnchorEdgeInset).rounded())
            let y = max(16, (topEdge - height - Self.toastAnchorEdgeInset).rounded())
            toastContainer.frame = NSRect(x: x, y: y, width: width, height: height)
            toastIcon.frame = showsIcon
                ? NSRect(x: paddingX, y: ((height - iconSize) / 2).rounded(), width: iconSize, height: iconSize)
                : .zero
            toastLabel.frame = NSRect(
                x: leadingBlockWidth,
                y: ((height - toastLabel.frame.height) / 2).rounded(),
                width: max(0, width - leadingBlockWidth - paddingX),
                height: toastLabel.frame.height
            )
        }

        let pillBounds = toastContainer.bounds
        toastVisualEffectView.frame = pillBounds
        toastVisualEffectView.layer?.cornerRadius = cornerRadius
        toastVisualEffectView.maskImage = showsActionButtons ? Self.toastActionMaskImage : Self.toastCompactMaskImage
        toastSurfaceOverlayView.frame = pillBounds
        toastSurfaceOverlayView.layer?.cornerRadius = cornerRadius
        toastSurfaceGradientLayer.frame = pillBounds
        toastSurfaceGradientLayer.cornerRadius = cornerRadius
        toastInnerRimLayer.frame = pillBounds.insetBy(dx: 0.75, dy: 0.75)
        toastInnerRimLayer.cornerRadius = max(0, cornerRadius - 0.75)
        toastContainer.layer?.shadowPath = CGPath(
            roundedRect: pillBounds,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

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
        stageSplitDropOverlay.applyTheme(theme)
        updateStageChromeAppearance()
        updateBezelProgressAppearance()
        updateToastAppearance()
        if stage.permissionModel.isPresented {
            syncPermissionPopover()
        }
        if !folderPreviewOverlay.isHidden {
            folderPreviewOverlay.applyTheme(theme)
        }
        inlineURLBar.applyTheme(theme)
        commandBar.applyTheme(theme)
        tabSwitcherHUD.applyTheme(theme)
        for subview in subviews {
            if let modalOverlay = subview as? ArcModalOverlayHostView {
                modalOverlay.applyTheme(theme)
            }
        }
    }

    private func updateAppearance() {
        updateStageChromeAppearance()
        updateToastAppearance()
        updateBezelProgressAppearance()
        applyTheme(activeTheme, animated: false)
    }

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
              commandBar.isHidden,
              inlineURLBar.isHidden else {
            return false
        }
        let windowPoint = convert(localPoint, to: nil)
        if !folderPreviewOverlay.isHidden && folderPreviewOverlay.containsWindowPoint(windowPoint) {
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

    func apply(_ presentation: SidebarPresentation, animated: Bool = true) {
        var resolvedPresentation = presentation
        if !inlineURLBar.isHidden && !resolvedPresentation.explicitlyHidden {
            resolvedPresentation.setEditingInlineURLBar(true)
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

        if geometryChanged || (!animated && (dockingProgress != targetDocking || animatedSidebarWidth != targetWidth)) {
            if dockingProgress != targetDocking {
                dockingAnimation?.stop()
                dockingAnimation = nil
                if allowAnimation {
                    drivingDockingSlideExternally = true
                    let start = dockingProgress
                    let animation = SidebarDockingAnimation(hostView: self, update: { [weak self] progress in
                        guard let self else { return }
                        self.dockingProgress = start + (targetDocking - start) * progress
                        self.applyAnimatedLayoutStep()
                    }, onEnd: { [weak self] finished in
                        guard let self, self.dockingAnimation === finished else { return }
                        self.dockingAnimation = nil
                        self.dockingProgress = self.presentation.effectiveStageDocked ? 1 : 0
                        self.applyAnimatedLayoutStep()
                        self.sidebar.finalizeDockingSlide()
                        self.window?.invalidateCursorRects(for: self.sidebarResizeHandle)
                    })
                    dockingAnimation = animation
                    animation.start()
                } else {
                    dockingProgress = targetDocking
                }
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
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        if !resolvedPresentation.visible {
            sidebar.model.dismissFolderPreview()
            sidebar.model.dismissLibraryHoverStack()
        }
        stage.setSidebarCollapsed(!resolvedPresentation.pinned)
        syncLibraryStageDismissOverlay()
        sidebar.apply(
            resolvedPresentation,
            animated: animated,
            driveDockingSlideExternally: drivingDockingSlideExternally
        )
        updateSidebarResizeHandleLayout()
        if stage.permissionModel.isPresented {
            syncPermissionPopover()
        }
    }

    func stepLibraryTransition(progress: CGFloat) {
        guard let animation = libraryAnimation else { return }
        let clamped = min(max(progress, 0), 1)
        animation.applyStep(clamped)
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

    private func syncLibraryStageDismissOverlay() {
        let shouldShow = presentation.libraryPresented
            && presentation.libraryExpandsFullWindow
            && !isHTML5FullScreen
        libraryStageDismissOverlay.isHidden = !shouldShow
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

    func stepDockingTransition(progress: CGFloat) {
        guard let animation = dockingAnimation else { return }
        let clamped = min(max(progress, 0), 1)
        animation.applyStep(clamped)
        if clamped >= 1 {
            dockingAnimation = nil
        }
    }

    private func syncFolderPreviewOverlay(_ anchor: FolderHoverPreviewAnchor?) {
        guard let anchor,
              inlineURLBar.isHidden,
              commandBar.isHidden,
              presentation.visible,
              !sidebar.model.isCreatingSpace,
              !sidebar.model.isLibraryPresented,
              let folder = sidebar.model.node(for: anchor.folderID),
              folder.kind == .folder,
              folder.isCollapsed else {
            let shouldRestoreFocus = inlineURLBar.isHidden
                && commandBar.isHidden
                && sidebar.model.lastFolderPreviewDismissShouldRestoreFocus
            folderPreviewOverlay.hide(restoreFocus: shouldRestoreFocus)
            return
        }
        folderPreviewOverlay.present(
            folder: folder,
            theme: activeTheme,
            sidebarRightX: sidebar.frame.maxX,
            rowMidYFromTop: anchor.rowMidYFromTop
        )
    }

    private func handleSidebarDragSessionChanged(draggedItemID: UUID?, dragToken: UUID?) {
        guard let draggedItemID else {
            stageSplitDropOverlay.deactivate()
            return
        }
        stageSplitDropOverlay.hapticFeedbackEnabled = sidebar.model.snapshot.hapticFeedbackOnReorder
        let context = stageSplitDropContextProvider?(draggedItemID, dragToken)
        stageSplitDropOverlay.activate(context: context, theme: activeTheme)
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
            layoutBezelProgressView()
        }
        if isToastVisible {
            layoutToastView()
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
            stageRect = NSRect(x: leading, y: inset, width: max(0, bounds.width - leading - inset),
                               height: max(0, bounds.height - inset - topInset))
        }
        let sidebarInset = Self.floatingSidebarInset
        let sidebarOriginX: CGFloat = presentation.effectiveStageDocked ? 0 : sidebarInset
        let sidebarOriginY: CGFloat = presentation.effectiveStageDocked ? 0 : sidebarInset
        let sidebarTopInset: CGFloat = presentation.effectiveStageDocked ? 0 : sidebarInset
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
        if stageShadowView.frame != stageRect { stageShadowView.frame = stageRect }
        if stageShadowView.bounds.size != lastStageShadowPathSize {
            lastStageShadowPathSize = stageShadowView.bounds.size
            stageShadowView.layer?.shadowPath = CGPath(
                roundedRect: stageShadowView.bounds,
                cornerWidth: ContentStageView.cornerRadius,
                cornerHeight: ContentStageView.cornerRadius,
                transform: nil
            )
        }
        if stageBorderView.frame != stageRect { stageBorderView.frame = stageRect }
        if windowBorderView.frame != bounds { windowBorderView.frame = bounds }
        if libraryStageDismissOverlay.frame != stageRect { libraryStageDismissOverlay.frame = stageRect }
        if stageSplitDropOverlay.frame != stageRect { stageSplitDropOverlay.frame = stageRect }
        if sidebar.frame != sidebarRect { sidebar.frame = sidebarRect }
        if dockingAnimation != nil && !isHTML5FullScreen {
            let leading = (inset * (1 - dockingProgress) + activeSidebarWidth * dockingProgress).rounded()
            let lockedTranslationX = leading - activeSidebarWidth - sidebarOriginX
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
        syncLibraryStageDismissOverlay()
        sidebar.updatePresentationGeometry()
        updateSidebarResizeHandleLayout()
        if folderPreviewOverlay.frame != bounds { folderPreviewOverlay.frame = bounds }
        if let anchor = sidebar.model.hoveredFolderPreview {
            syncFolderPreviewOverlay(anchor)
        }
        layoutBezelProgressView()
        if inlineURLBar.frame != bounds { inlineURLBar.frame = bounds }
        if commandBar.frame != bounds { commandBar.frame = bounds }
        if tabSwitcherHUD.frame != bounds { tabSwitcherHUD.frame = bounds }
        if !commandBar.isHidden {
            syncCommandBarTargetHorizontalBounds()
        }
        if stage.permissionModel.isPresented {
            syncPermissionPopover()
        }
        layoutToastView()
    }

    private func updateSidebarResizeHandleLayout(invalidateCursorRects: Bool = true) {
        let shouldShow = !isHTML5FullScreen
            && !presentation.libraryPresented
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
        if let noiseTextureObserver {
            NotificationCenter.default.removeObserver(noiseTextureObserver)
        }
        permissionPopoverController.dismiss()
        toastTimer?.invalidate()
        dockingAnimation?.stop()
        libraryAnimation?.stop()
    }
}

private final class SidebarDockingAnimation: NSObject {
    private let duration: TimeInterval
    private let update: (CGFloat) -> Void
    private let onEnd: ((SidebarDockingAnimation) -> Void)?
    private weak var hostView: NSView?
    private var displayLinkStorage: AnyObject?
    private var fallbackAnimation: NSAnimation?
    private var startTime: CFTimeInterval = 0
    private var isStopped = false

    init(
        hostView: NSView? = nil,
        duration: TimeInterval = 0.28,
        update: @escaping (CGFloat) -> Void,
        onEnd: ((SidebarDockingAnimation) -> Void)? = nil
    ) {
        self.hostView = hostView
        self.duration = max(0.01, duration)
        self.update = update
        self.onEnd = onEnd
        super.init()
    }

    func start() {
        isStopped = false
        if #available(macOS 14.0, *),
           let hostView,
           hostView.window?.isVisible == true {
            startTime = CACurrentMediaTime()
            let link = hostView.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            if #available(macOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLinkStorage = link
            return
        }
        let fallback = FallbackDockingNSAnimation(duration: duration, update: { [weak self] value in
            guard let self, !self.isStopped else { return }
            self.update(value)
        }, onEnd: { [weak self] in
            guard let self, !self.isStopped else { return }
            self.isStopped = true
            self.fallbackAnimation = nil
            self.onEnd?(self)
        })
        fallbackAnimation = fallback
        fallback.start()
    }

    func stop() {
        isStopped = true
        if #available(macOS 14.0, *), let link = displayLinkStorage as? CADisplayLink {
            link.invalidate()
        }
        displayLinkStorage = nil
        fallbackAnimation?.stop()
        fallbackAnimation = nil
    }

    func applyStep(_ progress: CGFloat) {
        stop()
        let clamped = min(max(progress, 0), 1)
        let eased = ArcMotion.criticallyDampedProgress(at: clamped, omega: 6.5)
        update(eased)
        if clamped >= 1 {
            onEnd?(self)
        }
    }

    @available(macOS 14.0, *)
    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard !isStopped else {
            link.invalidate()
            return
        }
        let elapsed = CACurrentMediaTime() - startTime
        let linear = CGFloat(min(1.0, max(0.0, elapsed / duration)))
        let eased = ArcMotion.criticallyDampedProgress(at: linear, omega: 6.5)
        update(eased)
        if linear >= 1.0 {
            stop()
            onEnd?(self)
        }
    }

    deinit {
        stop()
    }
}

private final class FallbackDockingNSAnimation: NSAnimation, NSAnimationDelegate {
    private let update: (CGFloat) -> Void
    private let onEnd: () -> Void

    init(duration: TimeInterval, update: @escaping (CGFloat) -> Void, onEnd: @escaping () -> Void) {
        self.update = update
        self.onEnd = onEnd
        super.init(duration: duration, animationCurve: .easeInOut)
        self.delegate = self
        animationBlockingMode = .nonblocking
        frameRate = 60
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var currentProgress: NSAnimation.Progress {
        didSet { update(CGFloat(currentValue)) }
    }

    func animationDidEnd(_ animation: NSAnimation) {
        onEnd()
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
        p.interacting = isResizingSidebar || isDraggingSidebarItem
        apply(p, animated: false)
    }

    func sidebarDragInteractionChanged(_ dragging: Bool) {
        isDraggingSidebarItem = dragging
        var p = presentation
        p.interacting = isResizingSidebar || isDraggingSidebarItem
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

final class LibraryStageDismissOverlayView: NSView {
    var onClickDismiss: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        onClickDismiss?()
    }
}

final class SidebarResizeHandle: NSView {
    static let hitWidth: CGFloat = 8

    var onBegin: (() -> Void)?
    var onResizeDelta: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onDoubleClickReset: (() -> Void)?
    private var startWindowX: CGFloat?
    private var windowResignObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var appResignObserver: NSObjectProtocol?

    var isDragging: Bool {
        startWindowX != nil
    }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                cancelDragIfNeeded()
            }
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            cancelDragIfNeeded()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            cancelDragIfNeeded()
            onDoubleClickReset?()
            return
        }
        if startWindowX != nil {
            cancelDragIfNeeded()
        }
        startWindowX = event.locationInWindow.x
        installDragCancellationObservers()
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startWindowX else { return }
        onResizeDelta?(event.locationInWindow.x - startWindowX)
    }

    override func mouseUp(with event: NSEvent) {
        cancelDragIfNeeded()
    }

    func cancelDragIfNeeded() {
        guard startWindowX != nil else { return }
        startWindowX = nil
        removeDragCancellationObservers()
        onEnd?()
    }

    private func installDragCancellationObservers() {
        removeDragCancellationObservers()
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cancelDragIfNeeded()
        }
        if let window {
            windowResignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.cancelDragIfNeeded()
            }
            windowCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.cancelDragIfNeeded()
            }
        }
    }

    private func removeDragCancellationObservers() {
        if let appResignObserver {
            NotificationCenter.default.removeObserver(appResignObserver)
            self.appResignObserver = nil
        }
        if let windowResignObserver {
            NotificationCenter.default.removeObserver(windowResignObserver)
            self.windowResignObserver = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    deinit {
        removeDragCancellationObservers()
    }
}
