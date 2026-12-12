import AppKit

final class PassThroughToastContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

final class PassThroughBezelProgressView: NSView {
    let fillLayer = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 2
        layer?.masksToBounds = true
        fillLayer.cornerRadius = 2
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

final class ArcLayoutContainerView: NSView {
    static let stageInset: CGFloat = 8
    let stage = ContentStageView()
    let sidebar = SidebarContainerView()
    let inlineURLBar = SidebarInlineURLBarView()
    let commandBar = CommandBarView()
    private let background = NSVisualEffectView()
    private let tint = NSView()
    let themeGradientLayer = CAGradientLayer()
    let themeNoiseLayer = CALayer()
    let bezelProgressView = PassThroughBezelProgressView()
    let toastContainer: NSView = PassThroughToastContainerView()
    private let toastLabel = NSTextField(labelWithString: "")
    private let toastIcon = NSImageView()
    private var toastTimer: Timer?
    private var progressHideGeneration: UInt64 = 0
    private(set) var isBezelProgressActive = false
    private(set) var bezelProgressFraction: CGFloat = 0
    private(set) var activeToastMessage: String?
    var isToastVisible: Bool { !toastContainer.isHidden && activeToastMessage != nil }
    private(set) var activeTheme: SpaceTheme = .default
    private var backdropSwipeRecognizer = SpaceSwipeRecognizer()
    private(set) var presentation = SidebarPresentation()
    private var dockingProgress: CGFloat = 1
    private var dockingAnimation: SidebarDockingAnimation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        tint.wantsLayer = true
        themeGradientLayer.isHidden = true
        themeNoiseLayer.isHidden = true
        themeNoiseLayer.backgroundColor = BrowserAppearance.noisePatternCGColor
        tint.layer?.addSublayer(themeGradientLayer)
        tint.layer?.addSublayer(themeNoiseLayer)
        addSubview(background)
        addSubview(tint)
        addSubview(stage)
        addSubview(sidebar)
        configureBezelProgressView()
        addSubview(bezelProgressView)
        addSubview(inlineURLBar)
        configureToastView()
        addSubview(toastContainer)
        addSubview(commandBar)
        sidebar.layoutDelegate = self
        sidebar.installEdgeTracking(in: self)
        inlineURLBar.onOutsideMouseDown = { [weak self] windowPoint in
            self?.sidebar.recordPointerLocation(inWindow: windowPoint)
        }
        inlineURLBar.onPresentationChanged = { [weak self] visible in
            self?.handleInlineURLBarPresentationChanged(visible)
        }
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureBezelProgressView() {
        bezelProgressView.isHidden = true
        bezelProgressView.alphaValue = 0
    }

    func updateLoadingProgress(isLoading: Bool, progress: Double, animated: Bool = true) {
        let clamped = CGFloat(min(1.0, max(0.0, progress.isFinite ? progress : 0.0)))
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isLoading && clamped < 1.0 {
            progressHideGeneration &+= 1
            let wasHidden = bezelProgressView.isHidden
            isBezelProgressActive = true
            bezelProgressFraction = max(0.08, clamped)
            bezelProgressView.isHidden = false
            updateBezelProgressAppearance()
            layoutBezelProgressView(animated: shouldAnimate && !wasHidden)
            if shouldAnimate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    bezelProgressView.animator().alphaValue = 1.0
                }
            } else {
                bezelProgressView.alphaValue = 1.0
            }
        } else {
            let wasActive = isBezelProgressActive
            isBezelProgressActive = false
            bezelProgressFraction = wasActive ? 1.0 : 0.0
            guard wasActive, !bezelProgressView.isHidden else {
                bezelProgressView.isHidden = true
                bezelProgressView.alphaValue = 0
                return
            }
            layoutBezelProgressView(animated: shouldAnimate)
            progressHideGeneration &+= 1
            let gen = progressHideGeneration
            if shouldAnimate {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.24
                    bezelProgressView.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self, self.progressHideGeneration == gen, !self.isBezelProgressActive else { return }
                    self.bezelProgressView.isHidden = true
                    self.bezelProgressFraction = 0
                })
            } else {
                bezelProgressView.alphaValue = 0
                bezelProgressView.isHidden = true
                bezelProgressFraction = 0
            }
        }
    }

    private func updateBezelProgressAppearance() {
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        bezelProgressView.layer?.backgroundColor = colors.bezelProgressTrack.cgColor
        bezelProgressView.fillLayer.backgroundColor = colors.bezelProgressFillColor(for: activeTheme).cgColor
    }

    private func layoutBezelProgressView(animated: Bool = false) {
        let trackWidth = min(148, max(60, bounds.width - 180))
        let trackHeight: CGFloat = 4
        let x = ((bounds.width - trackWidth) / 2).rounded()
        let y = bounds.height - Self.stageInset + ((Self.stageInset - trackHeight) / 2)
        bezelProgressView.frame = NSRect(x: x, y: y, width: trackWidth, height: trackHeight)
        let fillWidth = (trackWidth * min(1.0, max(0.0, bezelProgressFraction))).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.18)
        }
        bezelProgressView.fillLayer.frame = CGRect(x: 0, y: 0, width: fillWidth, height: trackHeight)
        CATransaction.commit()
    }

    private func configureToastView() {
        toastContainer.wantsLayer = true
        toastContainer.isHidden = true
        toastContainer.layer?.cornerRadius = 14
        toastContainer.layer?.borderWidth = 0.5
        toastContainer.layer?.shadowColor = NSColor.black.cgColor
        toastContainer.layer?.shadowRadius = 12
        toastContainer.layer?.shadowOffset = CGSize(width: 0, height: -4)

        if let symbol = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) {
            toastIcon.image = symbol
            toastIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            toastIcon.contentTintColor = .controlAccentColor
        }
        toastLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        toastLabel.lineBreakMode = .byTruncatingTail
        toastContainer.addSubview(toastIcon)
        toastContainer.addSubview(toastLabel)
    }

    func showToast(_ message: String, duration: TimeInterval = 2.0) {
        toastTimer?.invalidate()
        toastTimer = nil
        activeToastMessage = message
        toastLabel.stringValue = message
        toastContainer.isHidden = false
        updateToastAppearance()
        layoutToastView()
        if duration > 0 {
            toastTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
                self?.dismissToast()
            }
        }
    }

    func dismissToast() {
        toastTimer?.invalidate()
        toastTimer = nil
        activeToastMessage = nil
        toastContainer.isHidden = true
    }

    private func updateToastAppearance() {
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        toastContainer.layer?.backgroundColor = colors.toastFill.cgColor
        toastContainer.layer?.borderColor = colors.border.cgColor
        toastContainer.layer?.shadowOpacity = colors.floatingShadowOpacity
        toastLabel.textColor = colors.toastText
    }

    private func layoutToastView() {
        guard !toastContainer.isHidden else { return }
        toastLabel.sizeToFit()
        let iconSize: CGFloat = 14
        let spacing: CGFloat = 6
        let paddingX: CGFloat = 12
        let height: CGFloat = 28
        let width = min(max(120, paddingX * 2 + iconSize + spacing + toastLabel.frame.width), max(120, bounds.width - 32))
        let x = max(16, bounds.maxX - width - 20)
        let y = max(16, bounds.maxY - height - 20)
        toastContainer.frame = NSRect(x: x, y: y, width: width, height: height)
        toastIcon.frame = NSRect(x: paddingX, y: (height - iconSize) / 2, width: iconSize, height: iconSize)
        toastLabel.frame = NSRect(
            x: paddingX + iconSize + spacing,
            y: (height - toastLabel.frame.height) / 2,
            width: max(0, width - paddingX * 2 - iconSize - spacing),
            height: toastLabel.frame.height
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func applyTheme(_ theme: SpaceTheme, animated: Bool = true) {
        activeTheme = theme
        let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
        BrowserAppearance.applyTheme(
            resolved,
            gradientLayer: themeGradientLayer,
            noiseLayer: themeNoiseLayer,
            animated: animated
        )
        updateBezelProgressAppearance()
    }

    private func updateAppearance() {
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        tint.layer?.backgroundColor = colors.windowTint.cgColor
        updateToastAppearance()
        updateBezelProgressAppearance()
        applyTheme(activeTheme, animated: false)
    }

    override func scrollWheel(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        // Preserve WebContentsViewCocoa horizontal scrolling/navigation inside stage.
        if !stage.frame.contains(localPoint), event.hasPreciseScrollingDeltas {
            if let direction = backdropSwipeRecognizer.process(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                phase: event.phase,
                momentumPhase: event.momentumPhase,
                timestamp: event.timestamp
            ) {
                sidebar.model.perform(direction == .next ? .selectNextSpace : .selectPreviousSpace)
                return
            }
        }
        super.scrollWheel(with: event)
    }

    func apply(_ presentation: SidebarPresentation, animated: Bool = true) {
        var resolvedPresentation = presentation
        if !inlineURLBar.isHidden && !resolvedPresentation.explicitlyHidden {
            resolvedPresentation.setEditingInlineURLBar(true)
        }
        let geometryChanged = self.presentation.width != resolvedPresentation.width || self.presentation.pinned != resolvedPresentation.pinned
        self.presentation = resolvedPresentation
        let target: CGFloat = resolvedPresentation.pinned ? 1 : 0
        if geometryChanged || (!animated && dockingProgress != target) {
            dockingAnimation?.stop()
            dockingAnimation = nil
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && dockingProgress != target {
                let start = dockingProgress
                let animation = SidebarDockingAnimation { [weak self] progress in
                    guard let self else { return }
                    self.dockingProgress = start + (target - start) * progress
                    self.needsLayout = true
                    self.layoutSubtreeIfNeeded()
                }
                dockingAnimation = animation
                animation.start()
            } else {
                dockingProgress = target
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        sidebar.apply(resolvedPresentation, animated: animated)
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

    override func layout() {
        super.layout()
        background.frame = bounds
        tint.frame = bounds
        themeGradientLayer.frame = tint.bounds
        themeNoiseLayer.frame = tint.bounds
        // Update the native view frame on every tick so Chromium resizes its viewport too.
        // Sidebar transitions only change width. Keep the vertical viewport stable
        // and use whole points to match Chromium's integer viewport coordinates.
        let inset = Self.stageInset
        let leading = inset + (presentation.width * dockingProgress).rounded()
        let stageRect = NSRect(x: leading, y: inset, width: max(0, bounds.width - leading - inset),
                               height: max(0, bounds.height - 2 * inset))
        if stage.frame != stageRect { stage.frame = stageRect }
        sidebar.frame = NSRect(x: inset, y: inset, width: presentation.width - inset, height: max(0, bounds.height - 2 * inset))
        sidebar.updatePresentationGeometry()
        layoutBezelProgressView(animated: false)
        inlineURLBar.frame = bounds
        commandBar.frame = bounds
        layoutToastView()
    }

    deinit {
        toastTimer?.invalidate()
        dockingAnimation?.stop()
    }
}

private final class SidebarDockingAnimation: NSAnimation {
    private let update: (CGFloat) -> Void

    init(update: @escaping (CGFloat) -> Void) {
        self.update = update
        super.init(duration: 0.28, animationCurve: .easeInOut)
        animationBlockingMode = .nonblocking
        frameRate = 60
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var currentProgress: NSAnimation.Progress {
        didSet { update(CGFloat(currentValue)) }
    }

    func applyStep(_ progress: CGFloat) {
        stop()
        currentProgress = NSAnimation.Progress(progress)
    }
}

extension ArcLayoutContainerView: SidebarLayoutDelegate {
    func sidebarResize(to width: CGFloat) {
        var p = presentation
        p.resize(to: width)
        apply(p, animated: false)
    }

    func sidebarHoverChanged(_ visible: Bool) {
        var p = presentation
        p.setHovered(visible)
        apply(p, animated: true)
    }

    func sidebarResizeInteractionChanged(_ resizing: Bool) {
        var p = presentation
        p.interacting = resizing
        apply(p, animated: false)
    }
}
