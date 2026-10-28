import AppKit

final class ArcLayoutContainerView: NSView {
    let stage = ContentStageView()
    let sidebar = SidebarContainerView()
    let commandBar = CommandBarView()
    private let background = NSVisualEffectView()
    private let tint = NSView()
    private(set) var presentation = SidebarPresentation()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.72).cgColor
        addSubview(background)
        addSubview(tint)
        addSubview(stage)
        addSubview(sidebar)
        addSubview(commandBar)
        sidebar.layoutDelegate = self
        sidebar.installEdgeTracking(in: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(_ presentation: SidebarPresentation, animated: Bool = true) {
        let geometryChanged = self.presentation.width != presentation.width || self.presentation.pinned != presentation.pinned
        self.presentation = presentation
        if geometryChanged { needsLayout = true; layoutSubtreeIfNeeded() }
        sidebar.apply(presentation, animated: animated)
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        tint.frame = bounds
        let stageRect: NSRect
        if presentation.pinned {
            stageRect = NSRect(x: presentation.width + 6, y: 6,
                               width: max(0, bounds.width - presentation.width - 12), height: max(0, bounds.height - 12))
        } else {
            stageRect = bounds
        }
        if stage.frame != stageRect { stage.frame = stageRect }
        sidebar.frame = NSRect(x: 6, y: 6, width: presentation.width - 6, height: max(0, bounds.height - 12))
        sidebar.updatePresentationGeometry()
        commandBar.frame = bounds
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
        p.hovered = visible
        apply(p, animated: true)
    }

    func sidebarResizeInteractionChanged(_ resizing: Bool) {
        var p = presentation
        p.interacting = resizing
        apply(p, animated: false)
    }
}
