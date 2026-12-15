import AppKit
import SwiftUI

final class StageWebSubviewHost: NSView {
	private var frameObservers: [ObjectIdentifier: NSObjectProtocol] = [:]
	private var fittingContent = false
	var topSubviewOverrideFrame: NSRect? {
		didSet {
			if oldValue != topSubviewOverrideFrame {
				fitContent()
			}
		}
	}
	var onSubviewsChanged: ((Bool) -> Void)?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = false
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden, !subviews.isEmpty else { return nil }
		return super.hitTest(point)
	}

	override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		onSubviewsChanged?(!subviews.isEmpty)
		if subview.autoresizingMask.contains([.width, .height]) {
			subview.postsFrameChangedNotifications = true
			frameObservers[ObjectIdentifier(subview)] = NotificationCenter.default.addObserver(
				forName: NSView.frameDidChangeNotification, object: subview, queue: nil
			) { [weak self, weak subview] _ in
				guard let self, let subview, !subview.isHidden else { return }
				self.fitContent()
			}
		}
		fitContent()
	}

	override func willRemoveSubview(_ subview: NSView) {
		if let observer = frameObservers.removeValue(forKey: ObjectIdentifier(subview)) {
			NotificationCenter.default.removeObserver(observer)
		}
		super.willRemoveSubview(subview)
		onSubviewsChanged?(subviews.contains { $0 !== subview })
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		fitContent()
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		fitContent()
	}

	override func layout() {
		super.layout()
		fitContent()
	}

	func fitContent() {
		guard !fittingContent else { return }
		fittingContent = true
		defer { fittingContent = false }
		let contentFrame = NSRect(origin: .zero, size: bounds.size)
		var visibleCount = 0
		var topVisibleSubview: NSView?
		for subview in subviews where !subview.isHidden {
			visibleCount += 1
			topVisibleSubview = subview
		}
		let overrideFrame = (visibleCount >= 2) ? topSubviewOverrideFrame : nil
		for subview in subviews {
			guard !subview.isHidden, subview.autoresizingMask.contains([.width, .height]) else { continue }
			let targetFrame = (overrideFrame != nil && subview === topVisibleSubview) ? overrideFrame! : contentFrame
			if subview.frame != targetFrame {
				subview.frame = targetFrame
			}
		}
	}

	deinit { frameObservers.values.forEach { NotificationCenter.default.removeObserver($0) } }
}

final class StageWebHostView: NSView {
	let devtoolsHostView = StageWebSubviewHost()
	let pageHostView = StageWebSubviewHost()
	private(set) var devtoolsState: SDKDevToolsState = .closed
	private(set) var inspectedPageFrame: NSRect = .zero
	private var frameObservers: [ObjectIdentifier: NSObjectProtocol] = [:]
	private var fittingContent = false
	var onWebSubviewsChanged: ((Bool) -> Void)?
	var onPageFrameChanged: ((NSRect) -> Void)?

	var hasAnyWebSubviews: Bool {
		!pageHostView.subviews.isEmpty
			|| !devtoolsHostView.subviews.isEmpty
			|| subviews.contains { $0 !== pageHostView && $0 !== devtoolsHostView }
	}

	var isDevToolsFirstResponder: Bool {
		guard let responder = window?.firstResponder as? NSView else { return false }
		return responder === devtoolsHostView || responder.isDescendant(of: devtoolsHostView)
	}

	var isPageFirstResponder: Bool {
		guard let responder = window?.firstResponder as? NSView else { return false }
		return responder === pageHostView || responder.isDescendant(of: pageHostView)
	}

	var activePageViewportView: NSView {
		var visibleCount = 0
		var topVisible: NSView?
		for subview in pageHostView.subviews where !subview.isHidden {
			visibleCount += 1
			topVisible = subview
		}
		if !devtoolsState.isDocked && devtoolsState.hasToolbox && visibleCount >= 2,
		   let topWebView = topVisible {
			return topWebView
		}
		return pageHostView
	}

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = false
		devtoolsHostView.isHidden = true
		devtoolsHostView.frame = NSRect(origin: .zero, size: frame.size)
		pageHostView.frame = NSRect(origin: .zero, size: frame.size)
		inspectedPageFrame = NSRect(origin: .zero, size: frame.size)

		devtoolsHostView.onSubviewsChanged = { [weak self] _ in
			guard let self else { return }
			self.onWebSubviewsChanged?(self.hasAnyWebSubviews)
		}
		pageHostView.onSubviewsChanged = { [weak self] _ in
			guard let self else { return }
			self.onWebSubviewsChanged?(self.hasAnyWebSubviews)
			self.fitContent()
		}

		super.addSubview(devtoolsHostView)
		super.addSubview(pageHostView)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	static func computeInspectedPageFrame(in containerBounds: NSRect, state: SDKDevToolsState) -> NSRect {
		guard containerBounds.width > 0 && containerBounds.height > 0 else {
			return .zero
		}
		let full = NSRect(origin: .zero, size: containerBounds.size)
		guard state.needsCompositeLayout else {
			return full
		}
		if state.hideInspectedContents {
			return full
		}
		guard state.hasInspectedBounds else {
			return full
		}
		let raw = state.inspectedBounds
		guard raw.width > 0 && raw.height > 0 else {
			return full
		}
		let w = containerBounds.width
		let h = containerBounds.height
		let clampedMinX = min(max(0, raw.minX), w)
		let clampedMaxX = min(max(0, raw.maxX), w)
		let clampedMinY = min(max(0, raw.minY), h)
		let clampedMaxY = min(max(0, raw.maxY), h)
		let clampedWidth = max(0, clampedMaxX - clampedMinX)
		let clampedHeight = max(0, clampedMaxY - clampedMinY)
		guard clampedWidth > 0 && clampedHeight > 0 else {
			return full
		}
		// Convert Chromium top-left DIP coordinates into AppKit bottom-left coordinates.
		let appKitY = max(0, h - clampedMaxY)
		return NSRect(
			x: clampedMinX.rounded(),
			y: appKitY.rounded(),
			width: clampedWidth.rounded(),
			height: clampedHeight.rounded()
		)
	}

	func applyDevToolsState(_ newState: SDKDevToolsState) {
		guard devtoolsState != newState else { return }
		devtoolsState = newState
		fitContent()
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		for subview in subviews.reversed() where !subview.isHidden {
			if let hit = subview.hitTest(localPoint) {
				return hit
			}
		}
		return self
	}

	override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		guard subview !== devtoolsHostView && subview !== pageHostView else { return }
		onWebSubviewsChanged?(hasAnyWebSubviews)
		guard subview.autoresizingMask.contains([.width, .height]) else { return }
		subview.postsFrameChangedNotifications = true
		frameObservers[ObjectIdentifier(subview)] = NotificationCenter.default.addObserver(
			forName: NSView.frameDidChangeNotification, object: subview, queue: nil
		) { [weak self] _ in self?.fitContent() }
		fitContent()
	}

	override func willRemoveSubview(_ subview: NSView) {
		guard subview !== devtoolsHostView && subview !== pageHostView else {
			super.willRemoveSubview(subview)
			return
		}
		if let observer = frameObservers.removeValue(forKey: ObjectIdentifier(subview)) {
			NotificationCenter.default.removeObserver(observer)
		}
		super.willRemoveSubview(subview)
		let remaining = !pageHostView.subviews.isEmpty
			|| !devtoolsHostView.subviews.isEmpty
			|| subviews.contains { $0 !== subview && $0 !== pageHostView && $0 !== devtoolsHostView }
		onWebSubviewsChanged?(remaining)
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		fitContent()
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		fitContent()
	}

	override func layout() {
		super.layout()
		fitContent()
	}

	private func syncHostZOrder() {
		let shouldPlaceDevToolsAbovePage = devtoolsState.isOpen && devtoolsState.isDocked && devtoolsState.hideInspectedContents
		guard let dtIndex = subviews.firstIndex(where: { $0 === devtoolsHostView }),
		      let pageIndex = subviews.firstIndex(where: { $0 === pageHostView }) else {
			return
		}
		if shouldPlaceDevToolsAbovePage {
			if dtIndex < pageIndex {
				super.addSubview(devtoolsHostView, positioned: .above, relativeTo: pageHostView)
			}
		} else {
			if pageIndex < dtIndex {
				super.addSubview(pageHostView, positioned: .above, relativeTo: devtoolsHostView)
			}
		}
	}

	private func fitContent() {
		guard !fittingContent else { return }
		fittingContent = true
		defer { fittingContent = false }

		let fullFrame = NSRect(origin: .zero, size: bounds.size)
		let showDockedDevTools = devtoolsState.isOpen && devtoolsState.isDocked
		if devtoolsHostView.isHidden != !showDockedDevTools {
			devtoolsHostView.isHidden = !showDockedDevTools
		}
		if devtoolsHostView.frame != fullFrame {
			devtoolsHostView.frame = fullFrame
		}

		let computedPageFrame = Self.computeInspectedPageFrame(in: bounds, state: devtoolsState)
		var visiblePageCount = 0
		for subview in pageHostView.subviews where !subview.isHidden {
			visiblePageCount += 1
		}
		let hasToolboxSibling = !devtoolsState.isDocked && devtoolsState.hasToolbox && visiblePageCount >= 2
		if hasToolboxSibling {
			if pageHostView.frame != fullFrame {
				pageHostView.frame = fullFrame
			}
			pageHostView.topSubviewOverrideFrame = computedPageFrame
		} else {
			pageHostView.topSubviewOverrideFrame = nil
			if pageHostView.frame != computedPageFrame {
				pageHostView.frame = computedPageFrame
			}
		}

		syncHostZOrder()
		devtoolsHostView.fitContent()
		pageHostView.fitContent()

		for subview in subviews where subview !== devtoolsHostView && subview !== pageHostView {
			if !subview.isHidden && subview.autoresizingMask.contains([.width, .height]) && subview.frame != fullFrame {
				subview.frame = fullFrame
			}
		}

		if inspectedPageFrame != computedPageFrame {
			inspectedPageFrame = computedPageFrame
			onPageFrameChanged?(computedPageFrame)
		}
	}

	deinit { frameObservers.values.forEach { NotificationCenter.default.removeObserver($0) } }
}

final class StageOverlayHostView: NSView {
	let model: StageRecoveryOverlayModel
	let permissionModel: StagePermissionBannerModel
	let findModel: StageFindBarModel
	private let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	private let findHostingView: NSHostingView<StageFindBarView>
	private(set) var findBarFrame: NSRect = .zero
	private var wasFindPresented = false
	private var wasRecoveryPresented = false
	private var findAnimationToken: UInt64 = 0

	init(
		model: StageRecoveryOverlayModel = StageRecoveryOverlayModel(),
		permissionModel: StagePermissionBannerModel = StagePermissionBannerModel(),
		findModel: StageFindBarModel = StageFindBarModel()
	) {
		self.model = model
		self.permissionModel = permissionModel
		self.findModel = findModel
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: model))
		self.findHostingView = NSHostingView(rootView: StageFindBarView(model: findModel))
		super.init(frame: .zero)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		autoresizesSubviews = false
		autoresizingMask = [.width, .height]

		for hostingView in [recoveryHostingView as NSView, findHostingView as NSView] {
			hostingView.wantsLayer = true
			if #available(macOS 14.0, *) {
				hostingView.clipsToBounds = false
			}
			hostingView.layer?.masksToBounds = false
			if #available(macOS 13.0, *) {
				if let hosting = hostingView as? NSHostingView<StageRecoveryOverlayView> {
					hosting.sizingOptions = []
				} else if let hosting = hostingView as? NSHostingView<StageFindBarView> {
					hosting.sizingOptions = []
				}
			}
			if #available(macOS 13.3, *) {
				if let hosting = hostingView as? NSHostingView<StageRecoveryOverlayView> {
					hosting.safeAreaRegions = []
				} else if let hosting = hostingView as? NSHostingView<StageFindBarView> {
					hosting.safeAreaRegions = []
				}
			}
			addSubview(hostingView)
		}

		syncVisibilityAndLayout()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var hasAnyPresentedOverlay: Bool {
		model.isPresented || findModel.isPresented || findModel.isAnimatingDismissal
	}

	func syncVisibilityAndLayout() {
		let nextRecovery = model.isPresented
		let nextFind = findModel.isPresented
		let recoveryBecamePresented = nextRecovery && !wasRecoveryPresented
		let findBecamePresented = nextFind && !wasFindPresented
		let findBecameHidden = !nextFind && wasFindPresented
		let targetOverlayHidden = !hasAnyPresentedOverlay
		if !recoveryBecamePresented
			&& !findBecamePresented
			&& !findBecameHidden
			&& wasRecoveryPresented == nextRecovery
			&& wasFindPresented == nextFind
			&& recoveryHostingView.isHidden == !nextRecovery
			&& findHostingView.isHidden == !nextFind
			&& isHidden == targetOverlayHidden
			&& !findModel.isAnimatingDismissal {
			return
		}
		wasRecoveryPresented = nextRecovery
		wasFindPresented = nextFind

		recoveryHostingView.isHidden = !nextRecovery
		if recoveryBecamePresented, ArcMotion.shouldAnimate(window: window), let recoveryLayer = recoveryHostingView.layer {
			recoveryLayer.removeAnimation(forKey: "recoveryOpacity")
			recoveryLayer.opacity = 1.0
			recoveryLayer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.16,
					fromValue: Float(0.0),
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "recoveryOpacity"
			)
		}

		if nextFind {
			findAnimationToken &+= 1
			findModel.isAnimatingDismissal = false
			findHostingView.isHidden = false
			isHidden = false
			needsLayout = true
			if bounds.width > 0 && bounds.height > 0 {
				layoutSubtreeIfNeeded()
			}
			if findBecamePresented {
				animateFindBarEntrance()
			}
		} else if findBecameHidden && !findHostingView.isHidden && ArcMotion.shouldAnimate(window: window) {
			animateFindBarDismissal()
		} else if !findModel.isAnimatingDismissal {
			finishFindBarHideImmediately()
		}
	}

	private func animateFindBarEntrance() {
		guard let layer = findHostingView.layer else { return }
		guard ArcMotion.shouldAnimate(window: window) else {
			resetFindBarLayer()
			return
		}
		let pad = StageFindBarView.shadowPadding
		let cardTopCenter = CGPoint(
			x: findHostingView.bounds.midX,
			y: layer.isGeometryFlipped ? pad : max(0, findHostingView.bounds.maxY - pad)
		)
		let startTransform = ArcMotion.anchoredTransform(
			bounds: findHostingView.bounds,
			currentAnchor: layer.anchorPoint,
			anchorPointInLayer: cardTopCenter,
			scale: 0.98,
			visualOffset: CGSize(width: 0, height: -14),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		CATransaction.begin()
		layer.removeAnimation(forKey: "findBarTransform")
		layer.removeAnimation(forKey: "findBarOpacity")
		layer.transform = CATransform3DIdentity
		layer.opacity = 1.0
		layer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.overlayPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "findBarTransform"
		)
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.13,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "findBarOpacity"
		)
		CATransaction.commit()
	}

	private func animateFindBarDismissal() {
		findAnimationToken &+= 1
		let expectedToken = findAnimationToken
		guard let layer = findHostingView.layer else {
			finishFindBarHideImmediately()
			return
		}
		findModel.isAnimatingDismissal = true
		isHidden = false
		let pad = StageFindBarView.shadowPadding
		let cardTopCenter = CGPoint(
			x: findHostingView.bounds.midX,
			y: layer.isGeometryFlipped ? pad : max(0, findHostingView.bounds.maxY - pad)
		)
		let endTransform = ArcMotion.anchoredTransform(
			bounds: findHostingView.bounds,
			currentAnchor: layer.anchorPoint,
			anchorPointInLayer: cardTopCenter,
			scale: 0.98,
			visualOffset: CGSize(width: 0, height: -12),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let currentTransform = layer.presentation()?.transform ?? layer.transform
		let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.findAnimationToken == expectedToken else { return }
			self.finishFindBarHideImmediately()
		}
		layer.removeAnimation(forKey: "findBarTransform")
		layer.removeAnimation(forKey: "findBarOpacity")
		layer.transform = endTransform
		layer.opacity = 0.0
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: 0.13,
				fromValue: NSValue(caTransform3D: currentTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "findBarTransform"
		)
		layer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.12,
				fromValue: currentOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "findBarOpacity"
		)
		CATransaction.commit()
	}

	private func resetFindBarLayer() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		findHostingView.layer?.removeAnimation(forKey: "findBarTransform")
		findHostingView.layer?.removeAnimation(forKey: "findBarOpacity")
		findHostingView.layer?.transform = CATransform3DIdentity
		findHostingView.layer?.opacity = 1.0
		CATransaction.commit()
	}

	private func finishFindBarHideImmediately() {
		findModel.isAnimatingDismissal = false
		resetFindBarLayer()
		findHostingView.isHidden = true
		isHidden = !hasAnyPresentedOverlay
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	func focusFindBar() {
		if let field = firstTextField(in: findHostingView),
		   let window,
		   !field.isHiddenOrHasHiddenAncestor {
			findModel.pendingFocusRequest = false
			window.makeFirstResponder(field)
			field.currentEditor()?.selectAll(nil)
		} else {
			findModel.pendingFocusRequest = true
		}
	}

	private func firstTextField(in view: NSView) -> NSTextField? {
		if let field = view as? NSTextField {
			return field
		}
		for subview in view.subviews {
			if let match = firstTextField(in: subview) {
				return match
			}
		}
		return nil
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		if findModel.isPresented && !findHostingView.isHidden && findBarFrame.contains(localPoint) {
			return findHostingView.hitTest(localPoint) ?? findHostingView
		}
		if model.isPresented && !recoveryHostingView.isHidden && recoveryHostingView.frame.contains(localPoint) {
			return recoveryHostingView.hitTest(localPoint) ?? recoveryHostingView
		}
		return nil
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		layoutCards()
	}

	override func layout() {
		super.layout()
		layoutCards()
	}

	private func layoutCards() {
		recoveryHostingView.frame = bounds

		if findModel.shouldRenderContent {
			let pad = StageFindBarView.shadowPadding
			let fitting = findHostingView.fittingSize
			let width = min(380, max(260, bounds.width - 28))
			let height = min(max(fitting.height - pad * 2, 40), 56)
			let x = max(14, bounds.width - width - 14)
			let y = max(14, bounds.height - height - 14)
			findBarFrame = NSRect(x: x, y: y, width: width, height: height)
			findHostingView.frame = findBarFrame.insetBy(dx: -pad, dy: -pad)
		} else {
			findBarFrame = .zero
			findHostingView.frame = .zero
		}
	}
}

final class ContentStageView: NSView {
	static let cornerRadius: CGFloat = 10

	let webHostView: StageWebHostView
	let splitContainerView = NSView()
	let peekContainerView = StagePeekContainerView()
	let developerModeTopBarModel = DeveloperModeTopBarModel()
	let developerModeTopBarHostView: NSHostingView<DeveloperModeTopBarView>
	let overlayHostView: StageOverlayHostView
	let captureOverlayView = StageCaptureOverlayView()
	let createSpaceBackdropView = NSView()
	let emptyBackdropGradient = CAGradientLayer()
	private let createSpaceBackdropGradient = CAGradientLayer()
	private(set) var isCreateSpaceBackdropVisible = false
	private var createSpaceBackdropTheme: SpaceTheme = .default
	private(set) var developerModeBarProgress: CGFloat = 0
	private var developerModeBarAnimation: StageTopBarSlideAnimation?
	private(set) var isHTML5FullScreen = false
	private(set) var html5FullScreenItemID: UUID?
	var recoveryModel: StageRecoveryOverlayModel { overlayHostView.model }
	var permissionModel: StagePermissionBannerModel { overlayHostView.permissionModel }
	var findModel: StageFindBarModel { overlayHostView.findModel }
	var peekModel: StagePeekCardModel { peekContainerView.model }
	var peekHostView: StageWebHostView { peekContainerView.peekHostView }
	var isDeveloperModeBarPresented: Bool { developerModeTopBarModel.isPresented }
	var isCaptureOverlayActive: Bool { captureOverlayView.isActive }
	var developerModeBarOccupiedHeight: CGFloat {
		guard !isCreateSpaceBackdropVisible && !isHTML5FullScreen else { return 0 }
		return (DeveloperModeTopBarView.barHeight * developerModeBarProgress).rounded()
	}

	private(set) var paneViews: [StagePaneView] = []
	private(set) var splitDividerViews: [StageSplitDividerView] = []
	private(set) var splitRatios: [Double] = []
	private(set) var splitOrientation: SplitOrientation = .horizontal
	private(set) var activeTheme: SpaceTheme = .default
	private(set) var hasAttachedWebView = false
	private var hasWebHostSubviews = false
	private(set) var isSidebarCollapsed = false
	private(set) var editingURLPaneItemID: UUID?
	private(set) var permissionPromptItemID: UUID?

	var showsEmptyBackdrop: Bool {
		if isCreateSpaceBackdropVisible {
			return true
		}
		if isSplitMode {
			return false
		}
		return !hasAttachedWebView && !hasWebHostSubviews
	}

	weak var siteControlsSidebarModel: SidebarViewModel?
	var onFocusPane: ((UUID) -> Void)?
	var onToggleSidebarFromPane: (() -> Void)?
	var onBackPane: ((UUID) -> Void)?
	var onForwardPane: ((UUID) -> Void)?
	var onReloadPane: ((UUID) -> Void)?
	var onEditURLPane: ((UUID) -> Void)?
	var onCopyLinkPane: ((UUID) -> Void)?
	var onOpenSiteControlsPane: ((UUID) -> Void)?
	var onClosePane: ((UUID) -> Void)?
	var onNavigationStackPane: ((UUID) -> SDKNavigationStack)?
	var onSelectNavigationHistoryPane: ((UUID, Int) -> Void)?
	var onMovePane: ((UUID, Int) -> Void)?
	var onAddSplitPane: ((UUID, DeveloperModeSplitDirection) -> Void)?
	var onSeparatePaneFromSplit: ((UUID) -> Void)?
	var onToggleSplitOrientation: (() -> Void)?
	var onShareSplitView: (() -> Void)?
	var onCommitSplitRatios: (([Double]) -> Void)?
	var onSplitModeChanged: ((Bool) -> Void)?
	var onSplitLayoutChanged: (() -> Void)?
	var onBackdropVisibilityChanged: (() -> Void)?

	override init(frame: NSRect) {
		let webHost = StageWebHostView(frame: NSRect(origin: .zero, size: frame.size))
		webHost.autoresizingMask = [.width, .height]
		let overlayHost = StageOverlayHostView()
		self.webHostView = webHost
		self.overlayHostView = overlayHost
		self.developerModeTopBarHostView = NSHostingView(rootView: DeveloperModeTopBarView(model: developerModeTopBarModel))
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = true
		layer?.cornerRadius = Self.cornerRadius
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = true

		if #available(macOS 13.0, *) {
			developerModeTopBarHostView.sizingOptions = []
		}
		if #available(macOS 13.3, *) {
			developerModeTopBarHostView.safeAreaRegions = []
		}
		developerModeTopBarHostView.isHidden = true
		captureOverlayView.targetViewportViewProvider = { [weak self] in
			self?.activeStageWebHostView.activePageViewportView
		}

		emptyBackdropGradient.startPoint = CGPoint(x: 0, y: 1)
		emptyBackdropGradient.endPoint = CGPoint(x: 1, y: 0)
		emptyBackdropGradient.isHidden = true
		layer?.insertSublayer(emptyBackdropGradient, at: 0)

		webHost.onWebSubviewsChanged = { [weak self] hasSubviews in
			guard let self, self.hasWebHostSubviews != hasSubviews else { return }
			let wasShowingEmpty = self.showsEmptyBackdrop
			self.hasWebHostSubviews = hasSubviews
			self.updateStageBackground()
			if wasShowingEmpty != self.showsEmptyBackdrop {
				self.onBackdropVisibilityChanged?()
			}
		}
		webHost.onPageFrameChanged = { [weak self] _ in
			self?.syncOverlayAlignment()
		}
		peekContainerView.peekHostView.onPageFrameChanged = { [weak self] _ in
			self?.syncOverlayAlignment()
		}

		splitContainerView.wantsLayer = true
		splitContainerView.autoresizesSubviews = false
		splitContainerView.isHidden = true

		createSpaceBackdropView.wantsLayer = true
		createSpaceBackdropView.isHidden = true
		createSpaceBackdropGradient.startPoint = CGPoint(x: 0, y: 1)
		createSpaceBackdropGradient.endPoint = CGPoint(x: 1, y: 0)
		createSpaceBackdropView.layer?.addSublayer(createSpaceBackdropGradient)

		addSubview(webHostView)
		addSubview(overlayHostView)
		updateAppearance()
	}

	deinit {
		developerModeBarAnimation?.stop()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		syncStageChromeAppearance()
		updateStageBackground()
		if isCreateSpaceBackdropVisible {
			createSpaceBackdropTheme = theme
			updateCreateSpaceBackdropAppearance()
		}
		if isSplitMode {
			for pane in paneViews {
				pane.applyTheme(theme)
			}
			for divider in splitDividerViews {
				divider.applyTheme(theme)
			}
		}
	}

	func setHasAttachedWebView(_ hasAttached: Bool) {
		guard hasAttachedWebView != hasAttached else { return }
		let wasShowingEmpty = showsEmptyBackdrop
		hasAttachedWebView = hasAttached
		updateStageBackground()
		if wasShowingEmpty != showsEmptyBackdrop {
			onBackdropVisibilityChanged?()
		}
	}

	func setCreateSpaceBackdrop(visible: Bool, theme: SpaceTheme) {
		if !visible && !isCreateSpaceBackdropVisible && createSpaceBackdropView.superview == nil {
			createSpaceBackdropTheme = theme
			return
		}
		if visible && isCreateSpaceBackdropVisible && createSpaceBackdropTheme == theme {
			return
		}
		let wasShowingEmpty = showsEmptyBackdrop
		isCreateSpaceBackdropVisible = visible
		createSpaceBackdropTheme = theme
		if visible {
			if createSpaceBackdropView.superview !== self {
				addSubview(createSpaceBackdropView)
			}
			createSpaceBackdropView.frame = bounds
			createSpaceBackdropView.isHidden = false
			updateCreateSpaceBackdropAppearance()
			webHostView.isHidden = true
			splitContainerView.isHidden = true
			developerModeTopBarHostView.isHidden = true
			if developerModeTopBarHostView.superview === self {
				developerModeTopBarHostView.removeFromSuperview()
			}
			peekContainerView.isHidden = true
			overlayHostView.isHidden = true
			setCaptureOverlayActive(false)
		} else {
			createSpaceBackdropView.isHidden = true
			if createSpaceBackdropView.superview === self {
				createSpaceBackdropView.removeFromSuperview()
			}
			webHostView.isHidden = isSplitMode
			splitContainerView.isHidden = !isSplitMode
			if developerModeBarProgress > 0.001 {
				if developerModeTopBarHostView.superview !== self {
					addSubview(developerModeTopBarHostView, positioned: .below, relativeTo: overlayHostView)
				}
				developerModeTopBarHostView.isHidden = false
			} else {
				developerModeTopBarHostView.isHidden = true
				if developerModeTopBarHostView.superview === self {
					developerModeTopBarHostView.removeFromSuperview()
				}
			}
			peekContainerView.isHidden = !peekContainerView.model.isPresented
			overlayHostView.syncVisibilityAndLayout()
		}
		updateStageBackground()
		if wasShowingEmpty != showsEmptyBackdrop {
			onBackdropVisibilityChanged?()
		}
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	private func updateCreateSpaceBackdropAppearance() {
		guard isCreateSpaceBackdropVisible else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		createSpaceBackdropGradient.colors = BrowserAppearance.emptyStageBackdropColors(
			for: createSpaceBackdropTheme,
			effectiveAppearance: effectiveAppearance
		)
		CATransaction.commit()
	}

	func setRecoveryState(_ state: TabRecoveryState) {
		guard overlayHostView.model.state != state else { return }
		overlayHostView.model.state = state
		overlayHostView.syncVisibilityAndLayout()
	}

	func setPermissionPrompt(_ prompt: PendingPermissionPrompt?, requestingItemID: UUID? = nil) {
		var changed = false
		if overlayHostView.permissionModel.prompt != prompt {
			overlayHostView.permissionModel.prompt = prompt
			changed = true
		}
		let nextItemID = (prompt != nil) ? requestingItemID : nil
		if permissionPromptItemID != nextItemID {
			permissionPromptItemID = nextItemID
			changed = true
			for pane in paneViews {
				let hasPrompt = (pane.itemID == nextItemID)
				if pane.headerModel.hasPendingPermissionPrompt != hasPrompt {
					pane.headerModel.hasPendingPermissionPrompt = hasPrompt
				}
			}
		}
		if changed {
			overlayHostView.syncVisibilityAndLayout()
		}
	}

	func setSidebarCollapsed(_ collapsed: Bool) {
		guard isSidebarCollapsed != collapsed else { return }
		isSidebarCollapsed = collapsed
		for pane in paneViews where pane.headerModel.isSidebarCollapsed != collapsed {
			pane.headerModel.isSidebarCollapsed = collapsed
		}
	}

	func setEditingURLPane(_ itemID: UUID?) {
		guard editingURLPaneItemID != itemID else { return }
		editingURLPaneItemID = itemID
		for pane in paneViews {
			let isEditing = (pane.itemID == itemID)
			if pane.headerModel.isEditingURL != isEditing {
				pane.headerModel.isEditingURL = isEditing
			}
		}
	}

	func setPageThemeColor(_ color: NSColor?, for itemID: UUID) {
		paneView(for: itemID)?.setPageThemeColor(color)
	}

	func paneFrame(for itemID: UUID, in targetView: NSView) -> NSRect? {
		guard isSplitMode, let pane = paneView(for: itemID), pane.superview === splitContainerView else {
			return nil
		}
		return targetView.convert(pane.frame, from: splitContainerView)
	}

	func setFindState(_ findState: TabFindState) {
		if !findState.isVisible && overlayHostView.findModel.pendingFocusRequest {
			overlayHostView.findModel.pendingFocusRequest = false
		}
		guard overlayHostView.findModel.findState != findState else { return }
		overlayHostView.findModel.findState = findState
		overlayHostView.syncVisibilityAndLayout()
	}

	func focusFindBar() {
		overlayHostView.focusFindBar()
	}

	func setDeveloperModeBar(visible: Bool, animated: Bool = true) {
		if developerModeTopBarModel.isPresented != visible {
			developerModeTopBarModel.isPresented = visible
		}
		if !visible {
			if developerModeTopBarModel.isPortraitPopoverPresented {
				developerModeTopBarModel.isPortraitPopoverPresented = false
			}
			if developerModeTopBarModel.isSiteControlsPopoverPresented {
				developerModeTopBarModel.isSiteControlsPopoverPresented = false
			}
		}
		let targetProgress: CGFloat = visible ? 1.0 : 0.0
		guard developerModeBarProgress != targetProgress else {
			syncDeveloperModeBarAttachment()
			return
		}
		developerModeBarAnimation?.stop()
		developerModeBarAnimation = nil
		let allowAnimation = ArcMotion.shouldAnimate(window: window, animated: animated)
		if allowAnimation {
			let start = developerModeBarProgress
			let animation = StageTopBarSlideAnimation(duration: 0.24) { [weak self] progress in
				guard let self else { return }
				self.developerModeBarProgress = start + (targetProgress - start) * progress
				self.syncDeveloperModeBarAttachment()
				self.needsLayout = true
				self.layoutSubtreeIfNeeded()
			}
			developerModeBarAnimation = animation
			animation.start()
		} else {
			developerModeBarProgress = targetProgress
			syncDeveloperModeBarAttachment()
			needsLayout = true
			if bounds.width > 0 && bounds.height > 0 {
				layoutSubtreeIfNeeded()
			}
		}
	}

	private func syncDeveloperModeBarAttachment() {
		let shouldAttach = !isCreateSpaceBackdropVisible && !isHTML5FullScreen && developerModeBarProgress > 0.001
		if shouldAttach {
			if developerModeTopBarHostView.superview !== self {
				addSubview(developerModeTopBarHostView, positioned: .below, relativeTo: overlayHostView)
			}
			if developerModeTopBarHostView.isHidden {
				developerModeTopBarHostView.isHidden = false
			}
			let targetAlpha = min(1.0, developerModeBarProgress * 1.45)
			if abs(developerModeTopBarHostView.alphaValue - targetAlpha) > 0.001 {
				developerModeTopBarHostView.alphaValue = targetAlpha
			}
		} else {
			if developerModeTopBarHostView.isHidden
				&& developerModeTopBarHostView.superview == nil
				&& developerModeTopBarHostView.alphaValue == 0.0 {
				return
			}
			developerModeTopBarHostView.isHidden = true
			developerModeTopBarHostView.alphaValue = 0.0
			if developerModeTopBarHostView.superview === self {
				developerModeTopBarHostView.removeFromSuperview()
			}
		}
	}

	func setHTML5FullScreen(_ active: Bool, targetItemID: UUID? = nil) {
		let nextTarget = active ? targetItemID : nil
		guard isHTML5FullScreen != active || html5FullScreenItemID != nextTarget else { return }
		isHTML5FullScreen = active
		html5FullScreenItemID = nextTarget
		layer?.cornerRadius = active ? 0 : Self.cornerRadius
		peekContainerView.setHTML5FullScreen(active && peekModel.isPresented)
		if !active {
			for pane in paneViews {
				pane.isHidden = false
				pane.setHTML5FullScreen(false)
			}
			for divider in splitDividerViews {
				divider.isHidden = false
			}
		}
		syncDeveloperModeBarAttachment()
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	func stepDeveloperModeBarTransition(progress: CGFloat) {
		guard let animation = developerModeBarAnimation else { return }
		let clamped = min(max(progress, 0), 1)
		animation.applyStep(clamped)
		if clamped >= 1 {
			developerModeBarAnimation = nil
		}
	}

	func setCaptureOverlayActive(_ active: Bool) {
		if active {
			if captureOverlayView.superview !== self {
				addSubview(captureOverlayView, positioned: .above, relativeTo: overlayHostView)
			}
			captureOverlayView.frame = activeOverlayPageFrame
			captureOverlayView.activate()
		} else {
			captureOverlayView.deactivate()
			if captureOverlayView.superview === self {
				captureOverlayView.removeFromSuperview()
			}
		}
	}

	var isSplitMode: Bool {
		paneViews.count >= 2
	}

	func paneView(for itemID: UUID) -> StagePaneView? {
		paneViews.first(where: { $0.itemID == itemID })
	}

	func webHostView(for itemID: UUID) -> StageWebHostView {
		if isSplitMode, let pane = paneView(for: itemID) {
			return pane.webHostView
		}
		return webHostView
	}

	var activeWebHostView: StageWebHostView {
		if isSplitMode {
			return (paneViews.first(where: { $0.headerModel.isFocused }) ?? paneViews.first)?.webHostView ?? webHostView
		}
		return webHostView
	}

	var activeStageWebHostView: StageWebHostView {
		if peekModel.isPresented {
			return peekHostView
		}
		return activeWebHostView
	}

	var allStageWebHostViews: [StageWebHostView] {
		[webHostView, peekHostView] + paneViews.map(\.webHostView)
	}

	var activeOverlayPageFrame: NSRect {
		let fallback = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: max(0, bounds.height - min(bounds.height, developerModeBarOccupiedHeight))
		)
		let host = activeStageWebHostView
		guard host.bounds.width > 0 && host.bounds.height > 0 else {
			return fallback
		}
		let localPageRect = host.inspectedPageFrame.isEmpty ? host.bounds : host.inspectedPageFrame
		guard localPageRect.width > 0 && localPageRect.height > 0 else {
			return fallback
		}
		let converted = convert(localPageRect, from: host)
		let clamped = converted.intersection(bounds)
		return (!clamped.isNull && clamped.width > 0 && clamped.height > 0) ? clamped : fallback
	}

	func syncOverlayAlignment() {
		let targetFrame = activeOverlayPageFrame
		if overlayHostView.frame != targetFrame {
			overlayHostView.frame = targetFrame
		}
		if captureOverlayView.superview === self && captureOverlayView.frame != targetFrame {
			captureOverlayView.frame = targetFrame
		}
	}

	func setSplitPanes(
		_ descriptors: [StagePaneDescriptor],
		ratios: [Double],
		orientation: SplitOrientation = .horizontal,
		theme: SpaceTheme
	) {
		let themeChanged = activeTheme != theme
		activeTheme = theme
		let wasSplitMode = isSplitMode
		let previousOrientation = splitOrientation
		let wasShowingEmpty = showsEmptyBackdrop
		guard descriptors.count >= 2 else {
			if !wasSplitMode
				&& paneViews.isEmpty
				&& splitDividerViews.isEmpty
				&& splitContainerView.superview == nil
				&& webHostView.isHidden == isCreateSpaceBackdropVisible
				&& splitContainerView.isHidden
				&& !themeChanged
				&& wasShowingEmpty == showsEmptyBackdrop {
				return
			}
			if !paneViews.isEmpty || !splitDividerViews.isEmpty {
				paneViews.forEach { $0.removeFromSuperview() }
				splitDividerViews.forEach { $0.removeFromSuperview() }
				paneViews.removeAll()
				splitDividerViews.removeAll()
				splitRatios = []
				splitOrientation = .horizontal
			}
			webHostView.isHidden = isCreateSpaceBackdropVisible
			splitContainerView.isHidden = true
			if splitContainerView.superview === self {
				splitContainerView.removeFromSuperview()
			}
			if wasSplitMode != isSplitMode || themeChanged {
				updateStageBackground()
			}
			if wasSplitMode != isSplitMode {
				onSplitModeChanged?(isSplitMode)
			} else if wasShowingEmpty != showsEmptyBackdrop {
				onBackdropVisibilityChanged?()
			}
			needsLayout = true
			if bounds.width > 0 && bounds.height > 0 {
				layoutSubtreeIfNeeded()
			}
			if wasSplitMode && !isCreateSpaceBackdropVisible {
				animateSplitSettle(on: webHostView, scale: 0.988, startOpacity: 0.92)
			}
			return
		}

		let normalized = SplitGroupRecord.normalizedRatios(ratios, count: descriptors.count)
		splitRatios = normalized
		splitOrientation = orientation

		let existingByID = Dictionary(uniqueKeysWithValues: paneViews.map { ($0.itemID, $0) })
		let newIDs = Set(descriptors.map(\.itemID))
		for pane in paneViews where !newIDs.contains(pane.itemID) {
			pane.removeFromSuperview()
		}

		let canShareSplitView = descriptors.contains {
			SidebarSplitShareHelper.shareableURL(for: $0.urlString) != nil
		}
		var nextPanes: [StagePaneView] = []
		var newlyAddedPanes: [(index: Int, pane: StagePaneView)] = []
		nextPanes.reserveCapacity(descriptors.count)
		for (index, descriptor) in descriptors.enumerated() {
			let pane: StagePaneView
			if let existing = existingByID[descriptor.itemID] {
				pane = existing
				pane.update(descriptor: descriptor, theme: theme)
			} else {
				pane = StagePaneView(descriptor: descriptor)
				pane.webHostView.onPageFrameChanged = { [weak self] _ in
					self?.syncOverlayAlignment()
				}
				splitContainerView.addSubview(pane)
				pane.update(descriptor: descriptor, theme: theme)
				newlyAddedPanes.append((index: index, pane: pane))
			}
			let paneID = descriptor.itemID
			pane.headerModel.sidebarModel = siteControlsSidebarModel
			if pane.headerModel.isLeadingPane != (index == 0) {
				pane.headerModel.isLeadingPane = (index == 0)
			}
			if pane.headerModel.isSidebarCollapsed != isSidebarCollapsed {
				pane.headerModel.isSidebarCollapsed = isSidebarCollapsed
			}
			if pane.headerModel.paneIndex != index {
				pane.headerModel.paneIndex = index
			}
			if pane.headerModel.paneCount != descriptors.count {
				pane.headerModel.paneCount = descriptors.count
			}
			if pane.headerModel.splitOrientation != orientation {
				pane.headerModel.splitOrientation = orientation
			}
			if pane.headerModel.canShareSplitView != canShareSplitView {
				pane.headerModel.canShareSplitView = canShareSplitView
			}
			let isEditing = (editingURLPaneItemID == paneID)
			if pane.headerModel.isEditingURL != isEditing {
				pane.headerModel.isEditingURL = isEditing
			}
			let hasPrompt = (permissionPromptItemID == paneID)
			if pane.headerModel.hasPendingPermissionPrompt != hasPrompt {
				pane.headerModel.hasPendingPermissionPrompt = hasPrompt
			}
			pane.headerModel.onFocus = { [weak self] in
				self?.onFocusPane?(paneID)
			}
			pane.headerModel.onToggleSidebar = { [weak self] in
				self?.onToggleSidebarFromPane?()
			}
			pane.headerModel.onBack = { [weak self] in
				self?.onBackPane?(paneID)
			}
			pane.headerModel.onForward = { [weak self] in
				self?.onForwardPane?(paneID)
			}
			pane.headerModel.onReload = { [weak self] in
				self?.onReloadPane?(paneID)
			}
			pane.headerModel.onEditURL = { [weak self] in
				self?.onEditURLPane?(paneID)
			}
			pane.headerModel.onCopyLink = { [weak self] in
				self?.onCopyLinkPane?(paneID)
			}
			pane.headerModel.onOpenSiteControls = { [weak self] in
				self?.onOpenSiteControlsPane?(paneID)
			}
			pane.headerModel.onClose = { [weak self] in
				self?.onClosePane?(paneID)
			}
			pane.headerModel.navigationStackProvider = { [weak self] in
				self?.onNavigationStackPane?(paneID) ?? .empty
			}
			pane.headerModel.onSelectNavigationHistoryIndex = { [weak self] historyIndex in
				self?.onSelectNavigationHistoryPane?(paneID, historyIndex)
			}
			pane.headerModel.onMovePane = { [weak self] targetIndex in
				self?.onMovePane?(paneID, targetIndex)
			}
			pane.headerModel.onAddSplitPane = { [weak self] direction in
				self?.onAddSplitPane?(paneID, direction)
			}
			pane.headerModel.onSeparateFromSplit = { [weak self] in
				self?.onSeparatePaneFromSplit?(paneID)
			}
			pane.headerModel.onToggleSplitOrientation = { [weak self] in
				self?.onToggleSplitOrientation?()
			}
			pane.headerModel.onShareSplitView = { [weak self] in
				self?.onShareSplitView?()
			}
			nextPanes.append(pane)
		}
		paneViews = nextPanes

		let neededDividers = max(0, descriptors.count - 1)
		if splitDividerViews.count != neededDividers {
			splitDividerViews.forEach { $0.removeFromSuperview() }
			splitDividerViews = (0..<neededDividers).map { index in
				let divider = StageSplitDividerView(leftPaneIndex: index, orientation: splitOrientation)
				splitContainerView.addSubview(divider)
				return divider
			}
		}
		for (index, divider) in splitDividerViews.enumerated() {
			divider.setOrientation(splitOrientation)
			divider.applyTheme(theme)
			divider.onDragDelta = { [weak self] delta in
				self?.applyDividerDragDelta(paneIndex: index, delta: delta)
			}
			divider.onDragFinished = { [weak self] in
				guard let self else { return }
				self.onCommitSplitRatios?(self.splitRatios)
			}
		}

		if splitContainerView.superview !== self {
			let topAnchor: NSView
			if peekContainerView.superview === self {
				topAnchor = peekContainerView
			} else if developerModeTopBarHostView.superview === self {
				topAnchor = developerModeTopBarHostView
			} else {
				topAnchor = overlayHostView
			}
			addSubview(splitContainerView, positioned: .below, relativeTo: topAnchor)
		}
		webHostView.isHidden = true
		splitContainerView.isHidden = isCreateSpaceBackdropVisible
		splitContainerView.frame = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: max(0, bounds.height - developerModeBarOccupiedHeight)
		)
		if wasSplitMode != isSplitMode {
			updateStageBackground()
			onSplitModeChanged?(isSplitMode)
		} else if wasShowingEmpty != showsEmptyBackdrop {
			onBackdropVisibilityChanged?()
		}
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
		if !isCreateSpaceBackdropVisible && !isHTML5FullScreen {
			if wasSplitMode && previousOrientation != orientation {
				animateSplitSettle(on: splitContainerView, scale: 0.985, startOpacity: 0.88)
			} else if !newlyAddedPanes.isEmpty {
				animateNewSplitPanes(newlyAddedPanes, totalCount: nextPanes.count, orientation: orientation)
			}
		}
	}

	private func animateNewSplitPanes(
		_ additions: [(index: Int, pane: StagePaneView)],
		totalCount: Int,
		orientation: SplitOrientation
	) {
		guard ArcMotion.shouldAnimate(window: window) else { return }
		for entry in additions {
			guard let paneLayer = entry.pane.layer else { continue }
			let isLeading = entry.index == 0 && totalCount > 1
			let offset: CGSize
			switch orientation {
			case .horizontal:
				offset = CGSize(width: isLeading ? -12 : 12, height: 0)
			case .vertical:
				offset = CGSize(width: 0, height: isLeading ? -12 : 12)
			}
			let startTransform = ArcMotion.anchoredTransform(
				bounds: entry.pane.bounds,
				currentAnchor: paneLayer.anchorPoint,
				visualAnchor: .center,
				scale: 0.975,
				visualOffset: offset,
				isGeometryFlipped: paneLayer.isGeometryFlipped
			)
			CATransaction.begin()
			paneLayer.removeAnimation(forKey: "splitPaneTransform")
			paneLayer.removeAnimation(forKey: "splitPaneOpacity")
			paneLayer.transform = CATransform3DIdentity
			paneLayer.opacity = 1.0
			paneLayer.add(
				ArcMotion.springAnimation(
					keyPath: "transform",
					spec: ArcMotion.overlayPopIn,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				),
				forKey: "splitPaneTransform"
			)
			paneLayer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.15,
					fromValue: Float(0.0),
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "splitPaneOpacity"
			)
			CATransaction.commit()
		}
	}

	private func animateSplitSettle(on view: NSView, scale: CGFloat, startOpacity: Float) {
		guard ArcMotion.shouldAnimate(window: window), let targetLayer = view.layer else { return }
		let startTransform = ArcMotion.anchoredTransform(
			bounds: view.bounds,
			currentAnchor: targetLayer.anchorPoint,
			visualAnchor: .center,
			scale: scale,
			isGeometryFlipped: targetLayer.isGeometryFlipped
		)
		CATransaction.begin()
		targetLayer.removeAnimation(forKey: "splitSettleTransform")
		targetLayer.removeAnimation(forKey: "splitSettleOpacity")
		targetLayer.transform = CATransform3DIdentity
		targetLayer.opacity = 1.0
		targetLayer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.overlayPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "splitSettleTransform"
		)
		targetLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.14,
				fromValue: startOpacity,
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "splitSettleOpacity"
		)
		CATransaction.commit()
	}

	func applyDividerDragDelta(leftIndex: Int, deltaX: CGFloat) {
		applyDividerDragDelta(paneIndex: leftIndex, delta: deltaX)
	}

	func applyDividerDragDelta(paneIndex: Int, delta: CGFloat) {
		guard paneViews.count >= 2,
		      splitRatios.indices.contains(paneIndex),
		      splitRatios.indices.contains(paneIndex + 1) else { return }
		let totalDividerThickness = CGFloat(paneViews.count - 1) * StageSplitDividerView.dividerWidth
		let containerBounds = splitContainerView.bounds.width > 0 ? splitContainerView.bounds : bounds
		let totalAxis = (splitOrientation == .vertical) ? containerBounds.height : containerBounds.width
		let availableAxis = max(1, totalAxis - totalDividerThickness)
		let deltaRatio = Double(delta / availableAxis)
		let pairSum = splitRatios[paneIndex] + splitRatios[paneIndex + 1]
		let minRatio = min(SplitGroupRecord.minPaneRatio, pairSum * 0.45)
		let newFirst = min(pairSum - minRatio, max(minRatio, splitRatios[paneIndex] + deltaRatio))
		let newSecond = pairSum - newFirst
		splitRatios[paneIndex] = newFirst
		splitRatios[paneIndex + 1] = newSecond
		layoutSplitPanes()
	}

	func setPeekPresented(
		_ isPresented: Bool,
		url: String = "",
		title: String = "",
		isLoading: Bool = false,
		loadProgress: Double = 0,
		canGoBack: Bool = false,
		canGoForward: Bool = false,
		favicon: NSImage? = nil,
		canOpenInSplit: Bool = true
	) {
		if !isPresented
			&& !peekContainerView.model.isPresented
			&& peekContainerView.superview == nil
			&& !peekContainerView.isDismissing {
			return
		}
		let wasPresented = peekContainerView.model.isPresented && !peekContainerView.isDismissing
		if peekContainerView.model.isPresented != isPresented { peekContainerView.model.isPresented = isPresented }
		if peekContainerView.model.urlString != url { peekContainerView.model.urlString = url }
		if peekContainerView.model.title != title { peekContainerView.model.title = title }
		if peekContainerView.model.isLoading != isLoading { peekContainerView.model.isLoading = isLoading }
		if peekContainerView.model.loadProgress != loadProgress { peekContainerView.model.loadProgress = loadProgress }
		if peekContainerView.model.canGoBack != canGoBack { peekContainerView.model.canGoBack = canGoBack }
		if peekContainerView.model.canGoForward != canGoForward { peekContainerView.model.canGoForward = canGoForward }
		if peekContainerView.model.favicon !== favicon { peekContainerView.model.favicon = favicon }
		if peekContainerView.model.canOpenInSplit != canOpenInSplit { peekContainerView.model.canOpenInSplit = canOpenInSplit }

		if isPresented {
			if peekContainerView.superview !== self {
				addSubview(peekContainerView, positioned: .below, relativeTo: overlayHostView)
			}
			peekContainerView.frame = bounds
			if !wasPresented {
				peekContainerView.presentAnimated()
			} else {
				peekContainerView.syncVisibilityAndLayout()
			}
		} else if peekContainerView.superview === self {
			peekContainerView.dismissAnimated { [weak self] in
				guard let self, !self.peekContainerView.model.isPresented else { return }
				if self.peekContainerView.superview === self {
					self.peekContainerView.removeFromSuperview()
				}
			}
		} else {
			peekContainerView.syncVisibilityAndLayout()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateStageBackground() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		let showEmpty = !isCreateSpaceBackdropVisible && !isSplitMode && !hasAttachedWebView && !hasWebHostSubviews
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if isCreateSpaceBackdropVisible || isSplitMode {
			emptyBackdropGradient.isHidden = true
			layer?.backgroundColor = NSColor.clear.cgColor
		} else if showEmpty {
			layer?.backgroundColor = NSColor.clear.cgColor
			emptyBackdropGradient.colors = BrowserAppearance.emptyStageBackdropColors(
				for: activeTheme,
				effectiveAppearance: effectiveAppearance
			)
			emptyBackdropGradient.frame = bounds
			emptyBackdropGradient.isHidden = false
		} else {
			emptyBackdropGradient.isHidden = true
			layer?.backgroundColor = colors.stage.cgColor
		}
		CATransaction.commit()
	}

	private func syncStageChromeAppearance() {
		let chromeDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let chromeColors = BrowserColors(isDark: chromeDark)
		let targetAppearance = NSAppearance(named: chromeDark ? .darkAqua : .aqua)
		if developerModeTopBarHostView.appearance?.name != targetAppearance?.name {
			developerModeTopBarHostView.appearance = targetAppearance
		}
		if developerModeTopBarModel.colors.isDark != chromeColors.isDark {
			developerModeTopBarModel.colors = chromeColors
		}
		if overlayHostView.appearance?.name != targetAppearance?.name {
			overlayHostView.appearance = targetAppearance
		}
		if overlayHostView.model.colors.isDark != chromeColors.isDark {
			overlayHostView.model.colors = chromeColors
		}
		if overlayHostView.permissionModel.colors.isDark != chromeColors.isDark {
			overlayHostView.permissionModel.colors = chromeColors
		}
		if overlayHostView.findModel.colors.isDark != chromeColors.isDark {
			overlayHostView.findModel.colors = chromeColors
		}
		if peekContainerView.appearance?.name != targetAppearance?.name {
			peekContainerView.appearance = targetAppearance
		}
		peekContainerView.updateAppearance()
	}

	private func updateAppearance() {
		updateStageBackground()
		updateCreateSpaceBackdropAppearance()
		syncStageChromeAppearance()
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		fitHosts()
	}

	override func layout() {
		super.layout()
		fitHosts()
	}

	private func fitHosts() {
		let contentFrame = NSRect(origin: .zero, size: bounds.size)
		let barOccupiedHeight = min(bounds.height, developerModeBarOccupiedHeight)
		let contentBelowBar = NSRect(
			x: 0,
			y: 0,
			width: bounds.width,
			height: max(0, bounds.height - barOccupiedHeight)
		)
		syncDeveloperModeBarAttachment()
		let barFrame = NSRect(
			x: 0,
			y: bounds.height - barOccupiedHeight,
			width: bounds.width,
			height: DeveloperModeTopBarView.barHeight
		)
		if developerModeTopBarHostView.superview === self && developerModeTopBarHostView.frame != barFrame {
			developerModeTopBarHostView.frame = barFrame
		}
		if webHostView.frame != contentBelowBar {
			webHostView.frame = contentBelowBar
		}
		if splitContainerView.frame != contentBelowBar {
			splitContainerView.frame = contentBelowBar
		}
		if peekContainerView.frame != contentFrame {
			peekContainerView.frame = contentFrame
		}
		if createSpaceBackdropView.frame != contentFrame {
			createSpaceBackdropView.frame = contentFrame
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		emptyBackdropGradient.frame = bounds
		createSpaceBackdropGradient.frame = createSpaceBackdropView.bounds
		CATransaction.commit()
		if isSplitMode {
			layoutSplitPanes()
		}
		syncOverlayAlignment()
	}

	private func layoutSplitPanes() {
		guard paneViews.count >= 2 else { return }
		let containerBounds = splitContainerView.bounds.width > 0 ? splitContainerView.bounds : bounds
		if isHTML5FullScreen {
			let targetPane = html5FullScreenItemID.flatMap { id in paneViews.first(where: { $0.itemID == id }) }
				?? paneViews.first(where: { $0.headerModel.isFocused })
				?? paneViews.first
			for pane in paneViews {
				let isTarget = (pane === targetPane)
				pane.isHidden = !isTarget
				pane.setHTML5FullScreen(isTarget)
				if isTarget && pane.frame != containerBounds {
					pane.frame = containerBounds
				}
			}
			for divider in splitDividerViews {
				divider.isHidden = true
			}
			return
		}
		for pane in paneViews {
			if pane.isHidden { pane.isHidden = false }
			pane.setHTML5FullScreen(false)
		}
		for divider in splitDividerViews where divider.isHidden {
			divider.isHidden = false
		}
		let totalWidth = containerBounds.width
		let totalHeight = containerBounds.height
		let dividerThickness = StageSplitDividerView.dividerWidth
		let totalDividerThickness = CGFloat(paneViews.count - 1) * dividerThickness
		let normalized = SplitGroupRecord.normalizedRatios(splitRatios, count: paneViews.count)

		if splitOrientation == .vertical {
			let availableHeight = max(0, totalHeight - totalDividerThickness)
			var topY = totalHeight
			for (index, pane) in paneViews.enumerated() {
				let paneHeight: CGFloat
				if index == paneViews.count - 1 {
					paneHeight = max(0, topY)
				} else {
					paneHeight = max(0, (availableHeight * CGFloat(normalized[index])).rounded())
				}
				topY -= paneHeight
				let paneFrame = NSRect(x: 0, y: max(0, topY), width: totalWidth, height: paneHeight)
				if pane.frame != paneFrame {
					pane.frame = paneFrame
				}
				if index < splitDividerViews.count {
					topY -= dividerThickness
					let divider = splitDividerViews[index]
					let dividerFrame = NSRect(x: 0, y: max(0, topY), width: totalWidth, height: dividerThickness)
					if divider.frame != dividerFrame {
						divider.frame = dividerFrame
					}
				}
			}
			onSplitLayoutChanged?()
			return
		}

		let availableWidth = max(0, totalWidth - totalDividerThickness)
		var x: CGFloat = 0
		for (index, pane) in paneViews.enumerated() {
			let paneWidth: CGFloat
			if index == paneViews.count - 1 {
				paneWidth = max(0, totalWidth - x)
			} else {
				paneWidth = max(0, (availableWidth * CGFloat(normalized[index])).rounded())
			}
			let paneFrame = NSRect(x: x, y: 0, width: paneWidth, height: totalHeight)
			if pane.frame != paneFrame {
				pane.frame = paneFrame
			}
			x += paneWidth
			if index < splitDividerViews.count {
				let divider = splitDividerViews[index]
				let dividerFrame = NSRect(x: x, y: 0, width: dividerThickness, height: totalHeight)
				if divider.frame != dividerFrame {
					divider.frame = dividerFrame
				}
				x += dividerThickness
			}
		}
		onSplitLayoutChanged?()
	}
}

private final class StageTopBarSlideAnimation: NSAnimation {
	private let update: (CGFloat) -> Void

	init(duration: TimeInterval = 0.24, update: @escaping (CGFloat) -> Void) {
		self.update = update
		super.init(duration: duration, animationCurve: .linear)
		animationBlockingMode = .nonblocking
		frameRate = 120
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override var currentProgress: NSAnimation.Progress {
		didSet {
			let curved = ArcMotion.criticallyDampedProgress(at: CGFloat(currentProgress))
			update(curved)
		}
	}

	func applyStep(_ progress: CGFloat) {
		stop()
		currentProgress = NSAnimation.Progress(progress)
	}
}
