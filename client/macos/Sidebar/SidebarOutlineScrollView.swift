import AppKit
import Combine
import SwiftUI

// MARK: - ForwardingScrollView Cooperating with InteractiveSpaceSwipeController

final class ForwardingScrollView: NSScrollView {
	var axisLockController = InteractiveSpaceSwipeController()
	var onHorizontalSwipeEvent: ((NSEvent) -> Bool)?
	var onScrollOffsetChanged: ((CGFloat) -> Void)?
	var onBoundsOrFrameChanged: (() -> Void)?

	private var styleObserver: NSObjectProtocol?
	private var boundsObserver: NSObjectProtocol?
	private var lastIsDark: Bool = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		drawsBackground = false
		backgroundColor = .clear
		borderType = .noBorder
		hasVerticalScroller = true
		hasHorizontalScroller = false
		autohidesScrollers = true
		scrollerStyle = .overlay
		focusRingType = .none
		contentView.drawsBackground = false
		contentView.postsBoundsChangedNotifications = true
		applySubtleOverlayScrollerStyle(isDark: false)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		if let styleObserver { NotificationCenter.default.removeObserver(styleObserver) }
		if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			installObservers()
			applySubtleOverlayScrollerStyle(isDark: lastIsDark)
		} else {
			if let styleObserver { NotificationCenter.default.removeObserver(styleObserver); self.styleObserver = nil }
			if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver); self.boundsObserver = nil }
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		let changed = frame.size != newSize
		super.setFrameSize(newSize)
		if changed {
			onBoundsOrFrameChanged?()
		}
	}

	private func installObservers() {
		if styleObserver == nil {
			styleObserver = NotificationCenter.default.addObserver(
				forName: NSScroller.preferredScrollerStyleDidChangeNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.applySubtleOverlayScrollerStyle(isDark: self.lastIsDark)
			}
		}
		if boundsObserver == nil {
			boundsObserver = NotificationCenter.default.addObserver(
				forName: NSView.boundsDidChangeNotification,
				object: contentView,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				self.onBoundsOrFrameChanged?()
				self.onScrollOffsetChanged?(max(0, self.contentView.bounds.origin.y))
			}
		}
	}

	func applySubtleOverlayScrollerStyle(isDark: Bool) {
		lastIsDark = isDark
		if scrollerStyle != .overlay { scrollerStyle = .overlay }
		if !autohidesScrollers { autohidesScrollers = true }
		let targetKnob: NSScroller.KnobStyle = isDark ? .light : .dark
		if scrollerKnobStyle != targetKnob { scrollerKnobStyle = targetKnob }
		let targetAppName: NSAppearance.Name = isDark ? .darkAqua : .aqua
		if appearance?.name != targetAppName {
			appearance = NSAppearance(named: targetAppName)
		}
		if let verticalScroller {
			if verticalScroller.scrollerStyle != .overlay { verticalScroller.scrollerStyle = .overlay }
			if verticalScroller.knobStyle != targetKnob { verticalScroller.knobStyle = targetKnob }
			if verticalScroller.controlSize != .small { verticalScroller.controlSize = .small }
			let targetAlpha: CGFloat = isDark ? 0.55 : 0.72
			if abs(verticalScroller.alphaValue - targetAlpha) > 0.01 {
				verticalScroller.alphaValue = targetAlpha
			}
		}
	}

	/// Evaluates whether a trackpad scroll delta locks horizontally (forwarded to Space swipe)
	/// or vertically (owned by vertical outline scrolling). Discrete wheels always bypass swipe.
	func shouldForwardScrollToSpaceSwipe(
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase,
		timestamp: TimeInterval,
		hasPreciseScrollingDeltas: Bool,
		viewportWidth: CGFloat,
		canSwipePrevious: Bool,
		canSwipeNext: Bool
	) -> Bool {
		guard hasPreciseScrollingDeltas else { return false }
		let output = axisLockController.process(
			deltaX: deltaX,
			deltaY: deltaY,
			phase: phase,
			momentumPhase: momentumPhase,
			timestamp: timestamp,
			viewportWidth: max(1, viewportWidth),
			canSwipePrevious: canSwipePrevious,
			canSwipeNext: canSwipeNext
		)
		switch output {
		case .ignored:
			return false
		case .consumedIdle, .tracking, .snapBack, .commit:
			return true
		}
	}

	override func scrollWheel(with event: NSEvent) {
		if let handler = onHorizontalSwipeEvent {
			if handler(event) {
				return
			}
			// Authoritative swipe handler already evaluated this event; do not feed a
			// duplicate axisLockController that can retain stale state after monitor-swallowed swipes.
			if axisLockController.axisLock != .undecided || axisLockController.isTrackingHorizontal {
				axisLockController.reset()
			}
			super.scrollWheel(with: event)
			return
		}
		if !event.hasPreciseScrollingDeltas {
			super.scrollWheel(with: event)
			return
		}
		let shouldForward = shouldForwardScrollToSpaceSwipe(
			deltaX: event.scrollingDeltaX,
			deltaY: event.scrollingDeltaY,
			phase: event.phase,
			momentumPhase: event.momentumPhase,
			timestamp: event.timestamp,
			hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
			viewportWidth: max(1, bounds.width),
			canSwipePrevious: true,
			canSwipeNext: true
		)
		if shouldForward {
			nextResponder?.scrollWheel(with: event)
			return
		}
		super.scrollWheel(with: event)
	}
}

// MARK: - Container View Hosting ForwardingScrollView + SidebarOutlineView

final class SidebarOutlineContainerView: NSView {
	let scrollView = ForwardingScrollView(frame: .zero)
	let outlineView = SidebarOutlineView(frame: .zero)
	private var cancellables: Set<AnyCancellable> = []
	private weak var model: SidebarViewModel?
	private var observingModelChanges = false
	private var pendingCombineSyncGeneration: UInt64 = 0
	private var lastSyncedGeneration: UInt64 = 0

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false

		scrollView.documentView = outlineView
		addSubview(scrollView)

		scrollView.onBoundsOrFrameChanged = { [weak self] in
			guard let self else { return }
			self.outlineView.cancelInFlightFolderDrawerAnimation()
			self.outlineView.publishFolderRowFrames()
			self.outlineView.syncHoverToCurrentMouseLocation()
		}
		scrollView.onScrollOffsetChanged = { [weak self] offsetY in
			guard let self, let model = self.model, !model.isFrozenSnapshot else { return }
			model.updateTabListScrollOffset(-offsetY)
		}
		scrollView.onHorizontalSwipeEvent = { [weak self] event in
			guard let self, let sidebar = self.enclosingSidebarContainer() else { return false }
			return sidebar.processScrollSwipe(event)
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func bind(model: SidebarViewModel, observeModelChanges: Bool = true) {
		let sameModel = (self.model === model)
		let observationChanged = (self.observingModelChanges != observeModelChanges)
		self.model = model
		self.observingModelChanges = observeModelChanges
		outlineView.bind(model: model)
		if !sameModel || observationChanged {
			cancellables.removeAll()
			if observeModelChanges {
				model.objectWillChange
					.sink { [weak self] _ in
						guard let self else { return }
						self.pendingCombineSyncGeneration &+= 1
						let gen = self.pendingCombineSyncGeneration
						DispatchQueue.main.async { [weak self] in
							guard let self, self.lastSyncedGeneration < gen else { return }
							self.syncFromModel(animated: true)
						}
					}
					.store(in: &cancellables)
			}
			model.$revealActiveTabRequestToken
				.dropFirst()
				.sink { [weak self] _ in
					self?.outlineView.revealActiveTabIfNeeded()
				}
				.store(in: &cancellables)
			model.$popoverDismissToken
				.dropFirst()
				.sink { [weak self] _ in
					self?.outlineView.menuController.dismissPopovers()
				}
				.store(in: &cancellables)
			if !sameModel {
				syncFromModel(animated: false)
			}
		}
	}

	func syncFromModel(animated: Bool) {
		lastSyncedGeneration = pendingCombineSyncGeneration
		guard let model else { return }
		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		scrollView.applySubtleOverlayScrollerStyle(isDark: isDark)
		outlineView.syncFromModel(animated: animated)
		if model.isFrozenSnapshot && model.tabListScrollOffsetY > 0 {
			scrollView.contentView.scroll(to: NSPoint(x: 0, y: model.tabListScrollOffsetY))
			scrollView.reflectScrolledClipView(scrollView.contentView)
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncFromModel(animated: false)
	}

	override func layout() {
		super.layout()
		if scrollView.frame != bounds {
			scrollView.frame = bounds
		}
		outlineView.clampWidthToClipView()
		outlineView.publishFolderRowFrames()
	}

	private func enclosingSidebarContainer() -> SidebarContainerView? {
		var cursor = superview
		while let view = cursor {
			if let sidebar = view as? SidebarContainerView { return sidebar }
			cursor = view.superview
		}
		return nil
	}
}

// MARK: - Temporary SwiftUI Bridge (Removed in Phase 2D)

struct SidebarTabListView: NSViewRepresentable {
	@ObservedObject var model: SidebarViewModel

	static func resolvedItemLayout(
		for itemID: UUID,
		in model: SidebarViewModel,
		sidebarWidth: CGFloat
	) -> SidebarResolvedItemLayout? {
		SidebarOutlineNodeStore.resolvedItemLayout(for: itemID, in: model, sidebarWidth: sidebarWidth)
	}

	func makeNSView(context: Context) -> SidebarOutlineContainerView {
		let view = SidebarOutlineContainerView(frame: .zero)
		view.bind(model: model, observeModelChanges: false)
		return view
	}

	func updateNSView(_ nsView: SidebarOutlineContainerView, context: Context) {
		nsView.bind(model: model, observeModelChanges: false)
		nsView.syncFromModel(animated: true)
	}
}
