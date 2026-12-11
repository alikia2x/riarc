import AppKit

final class ArcLayoutContainerView: NSView {
    let stage = ContentStageView()
    let sidebar = SidebarContainerView()
    let commandBar = CommandBarView()
    private let background = NSVisualEffectView()
    private let tint = NSView()
    let themeGradientLayer = CAGradientLayer()
    let themeNoiseLayer = CALayer()
    private(set) var activeTheme: SpaceTheme = .default
    private var backdropSwipeRecognizer = SpaceSwipeRecognizer()
    private(set) var presentation = SidebarPresentation()
    private(set) var themeApplyCount = 0
    private(set) var presentationApplyCount = 0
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
        addSubview(commandBar)
        sidebar.layoutDelegate = self
        sidebar.installEdgeTracking(in: self)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func applyTheme(_ theme: SpaceTheme, animated: Bool = true) {
        themeApplyCount += 1
        activeTheme = theme
        let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: effectiveAppearance)
        BrowserAppearance.applyTheme(
            resolved,
            gradientLayer: themeGradientLayer,
            noiseLayer: themeNoiseLayer,
            animated: animated
        )
    }

    private func updateAppearance() {
        let colors = BrowserAppearance.colors(for: effectiveAppearance)
        tint.layer?.backgroundColor = colors.windowTint.cgColor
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
        presentationApplyCount += 1
        let geometryChanged = self.presentation.width != presentation.width || self.presentation.pinned != presentation.pinned
        self.presentation = presentation
        let target: CGFloat = presentation.pinned ? 1 : 0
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
        sidebar.apply(presentation, animated: animated)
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
        let inset: CGFloat = 6
        let leading = inset + (presentation.width * dockingProgress).rounded()
        let stageRect = NSRect(x: leading, y: inset, width: max(0, bounds.width - leading - inset),
                               height: max(0, bounds.height - 2 * inset))
        if stage.frame != stageRect { stage.frame = stageRect }
        sidebar.frame = NSRect(x: 6, y: 6, width: presentation.width - 6, height: max(0, bounds.height - 12))
        sidebar.updatePresentationGeometry()
        commandBar.frame = bounds
    }

    deinit { dockingAnimation?.stop() }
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
