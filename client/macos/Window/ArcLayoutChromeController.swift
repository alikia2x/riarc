import AppKit

final class PassThroughChromeView: NSView {
	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		clipsToBounds = false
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

final class SidebarDockingAnimation: NSObject {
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
		if let hostView, hostView.window?.isVisible == true {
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
		if let link = displayLinkStorage as? CADisplayLink {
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

final class ArcLayoutChromeController {
	static let windowBorderWidth: CGFloat = 1
	static let windowCornerRadius: CGFloat = 12
	static let modernWindowCornerRadius: CGFloat = 16

	private struct WindowCornerMaskKey: Hashable {
		let radiusTenths: Int
		let scaleHundredths: Int
	}

	private static var windowCornerMaskCache: [WindowCornerMaskKey: NSImage] = [:]

	static func windowCornerMaskCapInset(for cornerRadius: CGFloat) -> CGFloat {
		ceil(cornerRadius * 1.55) + 1
	}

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

	let stageShadowView: NSView = PassThroughChromeView()
	let stageBorderView: NSView = PassThroughChromeView()
	let windowBorderView: NSView = PassThroughChromeView()
	let bezelProgressView = TopBezelLoadingIndicatorView()
	private(set) var paneBezelProgressViews: [UUID: TopBezelLoadingIndicatorView] = [:]
	private var paneLoadingStatesByID: [UUID: Bool] = [:]
	private(set) var isBezelProgressActive = false
	private(set) var bezelProgressFraction: CGFloat = 0
	private var lastStageShadowPathSize: CGSize = .zero
	private var nativeFullScreenTransitionOverride: Bool?

	func setNativeFullScreenTransition(_ entering: Bool?) {
		nativeFullScreenTransitionOverride = entering
	}

	init() {
		configureChromeViews()
	}

	private func configureChromeViews() {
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
	}

	func installStageChrome(in host: NSView, stage: ContentStageView) {
		host.addSubview(stageShadowView)
		host.addSubview(stage)
		host.addSubview(stageBorderView)
	}

	func installBezelProgress(in host: NSView) {
		host.addSubview(bezelProgressView)
	}

	func installWindowBorder(in host: NSView) {
		host.addSubview(windowBorderView)
	}

	func syncWindowCornerChrome(
		host: NSView,
		background: NSVisualEffectView,
		tint: NSView,
		isHTML5FullScreen: Bool
	) {
		let inNativeFullScreen = nativeFullScreenTransitionOverride
			?? (host.window?.styleMask.contains(.fullScreen) == true)
		let activeCornerRadius: CGFloat = inNativeFullScreen
			? 0
			: Self.resolvedWindowCornerRadius(hostCornerRadius: host.superview?.layer?.cornerRadius)
		let scale = max(1.0, host.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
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

	func syncStageChromeVisibility(
		stage: ContentStageView,
		host: NSView,
		background: NSVisualEffectView,
		tint: NSView,
		isHTML5FullScreen: Bool
	) {
		let hideOuterChrome = stage.isSplitMode || isHTML5FullScreen
		stageShadowView.isHidden = hideOuterChrome || stage.showsEmptyBackdrop
		stageBorderView.isHidden = hideOuterChrome
		syncWindowCornerChrome(
			host: host,
			background: background,
			tint: tint,
			isHTML5FullScreen: isHTML5FullScreen
		)
	}

	func layoutChromeFrames(stageRect: NSRect, containerBounds: NSRect) {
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
		if windowBorderView.frame != containerBounds { windowBorderView.frame = containerBounds }
	}

	func updateStageChromeAppearance(theme: SpaceTheme, effectiveAppearance: NSAppearance) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		stageShadowView.layer?.shadowOpacity = colors.stageShadowOpacity
		stageBorderView.layer?.borderColor = BrowserAppearance.stageBorderColor(
			for: theme,
			effectiveAppearance: effectiveAppearance
		).cgColor
		windowBorderView.layer?.borderColor = BrowserAppearance.windowBorderColor(
			for: theme,
			effectiveAppearance: effectiveAppearance
		).cgColor
		CATransaction.commit()
	}

	func usesPerPaneBezelProgress(stage: ContentStageView) -> Bool {
		stage.isSplitMode && stage.splitOrientation == .horizontal
	}

	func setHTML5FullScreen(
		_ active: Bool,
		stage: ContentStageView,
		host: NSView,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		topStageInset: CGFloat
	) {
		if active {
			bezelProgressView.setLoading(false, animated: false)
			bezelProgressView.isHidden = true
			for indicator in paneBezelProgressViews.values {
				indicator.setLoading(false, animated: false)
				indicator.isHidden = true
			}
		} else if usesPerPaneBezelProgress(stage: stage) {
			bezelProgressView.setLoading(false, animated: false)
			bezelProgressView.isHidden = true
			syncSplitPaneBezelProgressViews(
				stage: stage,
				host: host,
				theme: theme,
				effectiveAppearance: effectiveAppearance,
				topStageInset: topStageInset,
				isHTML5FullScreen: false,
				animated: false
			)
		} else if isBezelProgressActive {
			updateBezelProgressAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
			bezelProgressView.updateStageGeometry(
				stageFrame: stage.frame,
				containerHeight: host.bounds.height,
				topBezelHeight: topStageInset
			)
			bezelProgressView.setLoading(true, animated: false)
		} else {
			bezelProgressView.setLoading(false, animated: false)
			bezelProgressView.isHidden = true
		}
	}

	func updateLoadingProgress(
		isLoading: Bool,
		progress: Double,
		animated: Bool,
		stage: ContentStageView,
		host: NSView,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		topStageInset: CGFloat,
		isHTML5FullScreen: Bool
	) {
		if usesPerPaneBezelProgress(stage: stage) {
			bezelProgressView.setLoading(false, animated: false)
			bezelProgressView.isHidden = true
			updateBezelProgressAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
			syncSplitPaneBezelProgressViews(
				stage: stage,
				host: host,
				theme: theme,
				effectiveAppearance: effectiveAppearance,
				topStageInset: topStageInset,
				isHTML5FullScreen: isHTML5FullScreen,
				animated: animated
			)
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
		updateBezelProgressAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
		bezelProgressView.updateStageGeometry(
			stageFrame: stage.frame,
			containerHeight: host.bounds.height,
			topBezelHeight: topStageInset
		)
		if isHTML5FullScreen {
			bezelProgressView.setLoading(false, animated: false)
			bezelProgressView.isHidden = true
		} else {
			bezelProgressView.setLoading(isLoading, animated: animated)
		}
	}

	func updateSplitPaneLoadingStates(
		_ states: [UUID: Bool],
		animated: Bool,
		stage: ContentStageView,
		host: NSView,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		topStageInset: CGFloat,
		isHTML5FullScreen: Bool
	) {
		paneLoadingStatesByID = states
		syncSplitPaneBezelProgressViews(
			stage: stage,
			host: host,
			theme: theme,
			effectiveAppearance: effectiveAppearance,
			topStageInset: topStageInset,
			isHTML5FullScreen: isHTML5FullScreen,
			animated: animated
		)
	}

	func syncSplitPaneBezelProgressViews(
		stage: ContentStageView,
		host: NSView,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		topStageInset: CGFloat,
		isHTML5FullScreen: Bool,
		animated: Bool
	) {
		guard usesPerPaneBezelProgress(stage: stage) else {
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
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		var anyLoading = false
		for pane in stage.paneViews {
			let indicator: TopBezelLoadingIndicatorView
			if let existing = paneBezelProgressViews[pane.itemID] {
				indicator = existing
			} else {
				let created = TopBezelLoadingIndicatorView()
				host.addSubview(created, positioned: .above, relativeTo: bezelProgressView)
				paneBezelProgressViews[pane.itemID] = created
				indicator = created
			}
			let paneFrameInContainer = stage.paneFrame(for: pane.itemID, in: host) ?? stage.frame
			indicator.setInkPolarity(usesLightInk: usesLightInk)
			indicator.updateStageGeometry(
				stageFrame: paneFrameInContainer,
				containerHeight: host.bounds.height,
				topBezelHeight: topStageInset
			)
			let paneLoading = paneLoadingStatesByID[pane.itemID] ?? pane.headerModel.isLoading
			if paneLoading {
				anyLoading = true
			}
			if isHTML5FullScreen {
				indicator.setLoading(false, animated: false)
				indicator.isHidden = true
			} else {
				indicator.setLoading(paneLoading, animated: animated)
			}
		}
		isBezelProgressActive = anyLoading
	}

	func updateBezelProgressAppearance(theme: SpaceTheme, effectiveAppearance: NSAppearance) {
		let usesLightInk = BrowserAppearance.usesLightBezelInk(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		bezelProgressView.setInkPolarity(usesLightInk: usesLightInk)
		for indicator in paneBezelProgressViews.values {
			indicator.setInkPolarity(usesLightInk: usesLightInk)
		}
	}

	func layoutBezelProgressView(stage: ContentStageView, host: NSView, topStageInset: CGFloat) {
		bezelProgressView.updateStageGeometry(
			stageFrame: stage.frame,
			containerHeight: host.bounds.height,
			topBezelHeight: topStageInset
		)
		guard usesPerPaneBezelProgress(stage: stage) else { return }
		for (itemID, indicator) in paneBezelProgressViews {
			guard let paneFrameInContainer = stage.paneFrame(for: itemID, in: host) else { continue }
			indicator.updateStageGeometry(
				stageFrame: paneFrameInContainer,
				containerHeight: host.bounds.height,
				topBezelHeight: topStageInset
			)
		}
	}
}
