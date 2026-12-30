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
		onSubviewsChanged?(subviews.contains { !$0.isHidden })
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
		onSubviewsChanged?(subviews.contains { $0 !== subview && !$0.isHidden })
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

	var hasVisibleWebSubviews: Bool {
		pageHostView.subviews.contains { !$0.isHidden }
			|| (!devtoolsHostView.isHidden && devtoolsHostView.subviews.contains { !$0.isHidden })
			|| subviews.contains { $0 !== pageHostView && $0 !== devtoolsHostView && !$0.isHidden }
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
			self.onWebSubviewsChanged?(self.hasVisibleWebSubviews)
		}
		pageHostView.onSubviewsChanged = { [weak self] _ in
			guard let self else { return }
			self.onWebSubviewsChanged?(self.hasVisibleWebSubviews)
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
		onWebSubviewsChanged?(hasVisibleWebSubviews)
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
		let remaining = pageHostView.subviews.contains { !$0.isHidden }
			|| (!devtoolsHostView.isHidden && devtoolsHostView.subviews.contains { !$0.isHidden })
			|| subviews.contains { $0 !== subview && $0 !== pageHostView && $0 !== devtoolsHostView && !$0.isHidden }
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
		let hasValidInspectedBounds = devtoolsState.hasInspectedBounds
			&& devtoolsState.inspectedBounds.width > 0
			&& devtoolsState.inspectedBounds.height > 0
		let shouldPlaceDevToolsAbovePage = devtoolsState.isOpen
			&& devtoolsState.isDocked
			&& (devtoolsState.hideInspectedContents || !hasValidInspectedBounds)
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
			hostingView.layer?.backgroundColor = NSColor.clear.cgColor
			hostingView.layer?.isOpaque = false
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
		model.isPresented || findModel.isPresented
	}

	func syncVisibilityAndLayout() {
		let nextRecovery = model.isPresented
		let nextFind = findModel.isPresented
		let targetOverlayHidden = !hasAnyPresentedOverlay
		if recoveryHostingView.isHidden == !nextRecovery
			&& findHostingView.isHidden == !nextFind
			&& isHidden == targetOverlayHidden {
			return
		}
		recoveryHostingView.isHidden = !nextRecovery
		findHostingView.isHidden = !nextFind
		isHidden = targetOverlayHidden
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
			if let editor = field.currentEditor() as? NSTextView {
				OmnibarFieldEditor.configureFieldEditor(editor, for: field)
				if !IMECompositionGuard.hasActiveMarkedText(in: field) {
					editor.selectAll(nil)
				}
			}
			if field.currentEditor() != nil || window.firstResponder === field {
				findModel.onFirstResponderChanged?(true)
			}
		} else {
			findModel.pendingFocusRequest = true
		}
	}

	func isFindBarDescendant(_ view: NSView) -> Bool {
		view.isDescendant(of: findHostingView)
	}

	func isPointInsideFindBar(_ pointInWindow: NSPoint) -> Bool {
		guard findModel.isPresented, !findHostingView.isHidden else { return false }
		let localPoint = convert(pointInWindow, from: nil)
		return findBarFrame.contains(localPoint)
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
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		if recoveryHostingView.frame != bounds {
			recoveryHostingView.frame = bounds
		}

		if findModel.shouldRenderContent {
			let pad = StageFindBarView.shadowPadding
			let fitting = findHostingView.fittingSize
			let width = min(380, max(260, bounds.width - 28))
			let height = min(max(fitting.height - pad * 2, 40), 56)
			let x = max(14, bounds.width - width - 14)
			let y = max(14, bounds.height - height - 14)
			findBarFrame = NSRect(x: x, y: y, width: width, height: height)
			let targetFrame = findBarFrame.insetBy(dx: -pad, dy: -pad)
			if findHostingView.frame != targetFrame {
				findHostingView.frame = targetFrame
			}
		} else {
			findBarFrame = .zero
			if findHostingView.frame != .zero {
				findHostingView.frame = .zero
			}
		}
	}
}

final class ContentStageView: NSView {
	static let cornerRadius: CGFloat = 6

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
	var onReloadPaneRecovery: ((UUID) -> Void)?
	var onClosePaneRecovery: ((UUID) -> Void)?
	var onWaitPaneRecovery: ((UUID) -> Void)?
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
	var onPeekPresentationChanged: (() -> Void)?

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

		let nonAnimatedFrameActions: [String: CAAction] = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		emptyBackdropGradient.actions = nonAnimatedFrameActions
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
		createSpaceBackdropGradient.actions = nonAnimatedFrameActions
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
		let nextVisibleSubviews = webHostView.hasVisibleWebSubviews
		guard hasAttachedWebView != hasAttached || hasWebHostSubviews != nextVisibleSubviews else { return }
		let wasShowingEmpty = showsEmptyBackdrop
		hasAttachedWebView = hasAttached
		hasWebHostSubviews = nextVisibleSubviews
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
			syncDeveloperModeBarAttachment()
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
			syncDeveloperModeBarAttachment()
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

	func setPaneRecoveryStates(_ statesByItemID: [UUID: TabRecoveryState]) {
		for pane in paneViews {
			pane.setRecoveryState(statesByItemID[pane.itemID] ?? .healthy)
		}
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
		if !findState.isVisible {
			if overlayHostView.findModel.pendingFocusRequest {
				overlayHostView.findModel.pendingFocusRequest = false
			}
			overlayHostView.findModel.onFirstResponderChanged?(false)
		}
		guard overlayHostView.findModel.findState != findState else { return }
		overlayHostView.findModel.findState = findState
		if !isHTML5FullScreen {
			overlayHostView.syncVisibilityAndLayout()
		}
	}

	func focusFindBar() {
		overlayHostView.focusFindBar()
	}

	func isFindBarDescendant(_ view: NSView) -> Bool {
		overlayHostView.isFindBarDescendant(view)
	}

	func isPointInsideFindBar(_ pointInWindow: NSPoint) -> Bool {
		overlayHostView.isPointInsideFindBar(pointInWindow)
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
		if active {
			overlayHostView.isHidden = true
		} else if !isCreateSpaceBackdropVisible {
			overlayHostView.syncVisibilityAndLayout()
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
			pane.recoveryModel.onReload = { [weak self] in
				self?.onReloadPaneRecovery?(paneID)
			}
			pane.recoveryModel.onClose = { [weak self] in
				self?.onClosePaneRecovery?(paneID)
			}
			pane.recoveryModel.onWait = { [weak self] in
				self?.onWaitPaneRecovery?(paneID)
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
			divider.onDoubleClick = { [weak self] in
				self?.equalizeSplitRatios()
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
	}

	func equalizeSplitRatios() {
		guard paneViews.count >= 2 else { return }
		splitRatios = SplitGroupRecord.equalRatios(count: paneViews.count)
		layoutSplitPanes()
		onCommitSplitRatios?(splitRatios)
	}

	func applyDividerDragDelta(leftIndex: Int, deltaX: CGFloat) {
		applyDividerDragDelta(paneIndex: leftIndex, delta: deltaX)
	}

	static func resolvedHorizontalPaneWidths(
		ratios: [Double],
		availableWidth: CGFloat,
		minPaneWidth: CGFloat = SplitGroupRecord.minPaneWidth
	) -> [CGFloat] {
		let count = ratios.count
		guard count > 0 else { return [] }
		guard availableWidth > 0 else { return Array(repeating: 0, count: count) }
		let normalized = SplitGroupRecord.normalizedRatios(ratios, count: count)
		let effectiveFloor = min(minPaneWidth, availableWidth / CGFloat(count))
		var widths = normalized.map { availableWidth * CGFloat($0) }
		var locked = Array(repeating: false, count: count)
		while true {
			var lockedSum: CGFloat = 0
			var unlockedRatioSum: Double = 0
			var newlyLocked = false
			for index in 0..<count {
				if locked[index] {
					lockedSum += widths[index]
				} else if widths[index] < effectiveFloor - 0.001 {
					widths[index] = effectiveFloor
					locked[index] = true
					lockedSum += effectiveFloor
					newlyLocked = true
				} else {
					unlockedRatioSum += normalized[index]
				}
			}
			if !newlyLocked {
				break
			}
			let remainingWidth = max(0, availableWidth - lockedSum)
			let unlockedCount = locked.filter { !$0 }.count
			for index in 0..<count where !locked[index] {
				if unlockedRatioSum > 0 {
					widths[index] = remainingWidth * CGFloat(normalized[index] / unlockedRatioSum)
				} else if unlockedCount > 0 {
					widths[index] = remainingWidth / CGFloat(unlockedCount)
				} else {
					widths[index] = 0
				}
			}
		}

		var rounded = Array(repeating: CGFloat(0), count: count)
		var usedWidth: CGFloat = 0
		let minRounded = effectiveFloor.rounded(.down)
		for index in 0..<count {
			if index == count - 1 {
				rounded[index] = max(0, availableWidth - usedWidth)
			} else {
				let remainingPanesAfter = CGFloat(count - 1 - index)
				let maxAllowed = max(minRounded, availableWidth - usedWidth - remainingPanesAfter * minRounded)
				let candidate = min(maxAllowed, max(minRounded, widths[index].rounded()))
				rounded[index] = candidate
				usedWidth += candidate
			}
		}
		return rounded
	}

	func applyDividerDragDelta(paneIndex: Int, delta: CGFloat) {
		guard paneViews.count >= 2,
		      splitRatios.indices.contains(paneIndex),
		      splitRatios.indices.contains(paneIndex + 1) else { return }
		let totalDividerThickness = CGFloat(paneViews.count - 1) * StageSplitDividerView.dividerWidth
		let containerBounds = splitContainerView.bounds.width > 0 ? splitContainerView.bounds : bounds
		let totalAxis = (splitOrientation == .vertical) ? containerBounds.height : containerBounds.width
		let availableAxis = max(1, totalAxis - totalDividerThickness)
		if splitOrientation == .horizontal {
			let clampedWidths = Self.resolvedHorizontalPaneWidths(
				ratios: splitRatios,
				availableWidth: availableAxis
			)
			let widthSum = clampedWidths.reduce(0, +)
			if widthSum > 0 {
				splitRatios = clampedWidths.map { Double($0 / widthSum) }
			}
		}
		let deltaRatio = Double(delta / availableAxis)
		let pairSum = splitRatios[paneIndex] + splitRatios[paneIndex + 1]
		let minRatio = (splitOrientation == .horizontal)
			? SplitGroupRecord.minPaneRatio(forAvailableExtent: availableAxis, pairSum: pairSum)
			: min(SplitGroupRecord.minPaneRatio, pairSum * 0.45)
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
		canOpenInSplit: Bool = true,
		recoveryState: TabRecoveryState = .healthy
	) {
		if !isPresented
			&& !peekContainerView.model.isPresented
			&& peekContainerView.superview == nil
			&& !peekContainerView.isDismissing {
			peekContainerView.setRecoveryState(.healthy)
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
		peekContainerView.setRecoveryState(isPresented ? recoveryState : .healthy)

		if isPresented {
			if peekContainerView.superview !== self {
				addSubview(peekContainerView, positioned: .below, relativeTo: overlayHostView)
			}
			if peekContainerView.frame != bounds {
				peekContainerView.frame = bounds
			}
			if !wasPresented {
				peekContainerView.updateAppearance()
				peekContainerView.presentAnimated()
			} else if !peekContainerView.isExpanding {
				peekContainerView.syncVisibilityAndLayout()
			}
		} else if peekContainerView.superview === self {
			if peekContainerView.isExpanding {
				return
			}
			peekContainerView.dismissAnimated { [weak self] in
				guard let self, !self.peekContainerView.model.isPresented else { return }
				if self.peekContainerView.superview === self {
					self.peekContainerView.removeFromSuperview()
				}
			}
		} else {
			peekContainerView.syncVisibilityAndLayout()
		}
		if wasPresented != isPresented {
			onPeekPresentationChanged?()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateStageBackground() {
		let chromeDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: chromeDark)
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
				pane.setHTML5FullScreen(isTarget, layoutNow: false)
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
			pane.setHTML5FullScreen(false, layoutNow: false)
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
		let paneWidths = Self.resolvedHorizontalPaneWidths(
			ratios: normalized,
			availableWidth: availableWidth
		)
		var x: CGFloat = 0
		for (index, pane) in paneViews.enumerated() {
			let paneWidth = paneWidths.indices.contains(index) ? paneWidths[index] : max(0, totalWidth - x)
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
