import AppKit
import SwiftUI

final class StagePeekCardModel: ObservableObject {
	@Published var isPresented: Bool = false
	@Published var urlString: String = ""
	@Published var title: String = ""
	@Published var isLoading: Bool = false
	@Published var loadProgress: Double = 0.0
	@Published var canGoBack: Bool = false
	@Published var canGoForward: Bool = false
	@Published var favicon: NSImage? = nil
	@Published var canOpenInSplit: Bool = true
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)

	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onWait: (() -> Void)?
	var onExpandToTab: (() -> Void)?
	var onOpenInSplit: (() -> Void)?
	var onCopyURL: (() -> Void)?
	var onDismiss: (() -> Void)?
	var onSwipedRightToDismiss: (() -> Void)?

	var displayHost: String {
		if let host = URL(string: urlString)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? (urlString.isEmpty ? "Peek" : urlString) : trimmed
	}
}

/// Floating vertical action rail rendered outside on the right of the frameless Peek card.
struct StagePeekActionRailView: View {
	@ObservedObject var model: StagePeekCardModel
	var onRequestExpand: () -> Void
	var onRequestClose: () -> Void
	@State private var copiedRecently = false

	static let buttonSize: CGFloat = 36
	static let buttonSpacing: CGFloat = 12
	static let expandedMaxWidth: CGFloat = 156

	var body: some View {
		VStack(alignment: .trailing, spacing: Self.buttonSpacing) {
			PeekRailPillButton(
				symbol: "xmark",
				label: "Close",
				symbolSize: 12.5,
				symbolWeight: .semibold,
				accessibilityLabel: "Close Peek",
				isDark: model.colors.isDark,
				action: onRequestClose
			)

			PeekRailPillButton(
				symbol: "arrow.up.left.and.arrow.down.right",
				label: "Expand",
				symbolSize: 12,
				symbolWeight: .semibold,
				accessibilityLabel: "Expand Peek to Tab",
				isDark: model.colors.isDark,
				action: onRequestExpand
			)

			if model.canOpenInSplit {
				PeekRailPillButton(
					symbol: "square.split.2x1",
					label: "Split View",
					symbolSize: 13.5,
					symbolWeight: .medium,
					accessibilityLabel: "Open Peek in Split View",
					isDark: model.colors.isDark
				) {
					model.onOpenInSplit?()
				}
			}

			PeekRailPillButton(
				symbol: copiedRecently ? "checkmark" : "link",
				label: copiedRecently ? "Copied" : "Copy URL",
				symbolSize: 12.5,
				symbolWeight: .semibold,
				accessibilityLabel: "Copy Peek URL",
				isDark: model.colors.isDark
			) {
				model.onCopyURL?()
				copiedRecently = true
				DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
					copiedRecently = false
				}
			}
		}
		.padding(6)
		.frame(width: Self.expandedMaxWidth, alignment: .trailing)
	}
}

private struct PeekRailPillButton: View {
	let symbol: String
	let label: String
	let symbolSize: CGFloat
	let symbolWeight: Font.Weight
	let accessibilityLabel: String
	let isDark: Bool
	let action: () -> Void

	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var surfaceFill: Color {
		if isDark {
			return Color(red: 0.145, green: 0.145, blue: 0.158).opacity(hovered ? 0.96 : 0.86)
		}
		return Color.white.opacity(hovered ? 0.98 : 0.90)
	}

	private var borderColor: Color {
		isDark ? Color.white.opacity(hovered ? 0.24 : 0.16) : Color.black.opacity(hovered ? 0.14 : 0.09)
	}

	private var foregroundColor: Color {
		isDark ? Color.white.opacity(hovered ? 0.96 : 0.86) : Color(white: hovered ? 0.08 : 0.18)
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: hovered ? 7 : 0) {
				if hovered {
					Text(label)
						.font(.system(size: 12, weight: .semibold))
						.foregroundColor(foregroundColor)
						.lineLimit(1)
						.padding(.leading, 12)
						.transition(.opacity.combined(with: .move(edge: .trailing)))
				}

				Image(systemName: symbol)
					.font(.system(size: symbolSize, weight: symbolWeight))
					.foregroundColor(foregroundColor)
					.frame(
						width: StagePeekActionRailView.buttonSize,
						height: StagePeekActionRailView.buttonSize
					)
			}
			.frame(height: StagePeekActionRailView.buttonSize)
			.background(
				Capsule(style: .continuous)
					.fill(surfaceFill)
			)
			.overlay(
				Capsule(style: .continuous)
					.strokeBorder(borderColor, lineWidth: 0.75)
			)
			.shadow(
				color: Color.black.opacity(isDark ? 0.42 : 0.18),
				radius: hovered ? 10 : 6,
				x: 0,
				y: 3
			)
			.contentShape(Capsule(style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovering in
			if reduceMotion {
				hovered = hovering
			} else {
				withAnimation(.spring(response: 0.20, dampingFraction: 0.84)) {
					hovered = hovering
				}
			}
		}
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

final class StagePeekContainerView: NSView {
	static let topBarHeight: CGFloat = 0
	static let cardCornerRadius: CGFloat = 12
	static let verticalMargin: CGFloat = 20
	static let widthFraction: CGFloat = 0.80
	static let railCardGap: CGFloat = 14
	static let shadowRadius: CGFloat = 22
	static let swipeDismissThreshold: CGFloat = 110

	let model = StagePeekCardModel()
	let recoveryModel = StageRecoveryOverlayModel()
	let peekHostView = StageWebHostView()
	let cardView = NSView()
	let cardClipView = NSView()
	private let loadingBarLayer = CALayer()
	let actionRailHostingView: NSHostingView<StagePeekActionRailView>
	let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	private(set) var isHTML5FullScreen = false
	private(set) var isDismissing = false
	private(set) var isExpanding = false
	private(set) var swipeOffsetX: CGFloat = 0
	private var animationToken: UInt64 = 0
	private var restingCardFrame: NSRect = .zero

	override init(frame: NSRect) {
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: recoveryModel))
		var expandAction: (() -> Void)?
		var closeAction: (() -> Void)?
		let railModel = model
		self.actionRailHostingView = NSHostingView(
			rootView: StagePeekActionRailView(
				model: railModel,
				onRequestExpand: { expandAction?() },
				onRequestClose: { closeAction?() }
			)
		)
		super.init(frame: frame)
		expandAction = { [weak self] in
			guard let self else { return }
			self.performExpandedAnimation { [weak self] in
				self?.model.onExpandToTab?()
			}
		}
		closeAction = { [weak self] in
			self?.model.onDismiss?()
		}

		wantsLayer = true
		autoresizesSubviews = false
		isHidden = true

		cardView.wantsLayer = true
		if #available(macOS 14.0, *) {
			cardView.clipsToBounds = false
		}
		cardView.autoresizesSubviews = false
		cardView.layer?.cornerRadius = Self.cardCornerRadius
		cardView.layer?.cornerCurve = .continuous
		cardView.layer?.masksToBounds = false
		cardView.layer?.shadowColor = NSColor.black.cgColor
		cardView.layer?.shadowRadius = Self.shadowRadius
		cardView.layer?.shadowOffset = CGSize(width: 0, height: -6)

		cardClipView.wantsLayer = true
		cardClipView.autoresizesSubviews = false
		cardClipView.layer?.cornerRadius = Self.cardCornerRadius
		cardClipView.layer?.cornerCurve = .continuous
		cardClipView.layer?.masksToBounds = true
		cardClipView.layer?.borderWidth = 0.5

		loadingBarLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
		loadingBarLayer.zPosition = 100
		loadingBarLayer.isHidden = true

		if #available(macOS 13.0, *) {
			actionRailHostingView.sizingOptions = []
			recoveryHostingView.sizingOptions = []
		}
		if #available(macOS 13.3, *) {
			actionRailHostingView.safeAreaRegions = []
			recoveryHostingView.safeAreaRegions = []
		}
		actionRailHostingView.wantsLayer = true
		if #available(macOS 14.0, *) {
			actionRailHostingView.clipsToBounds = false
		}
		actionRailHostingView.layer?.masksToBounds = false
		recoveryHostingView.wantsLayer = true
		recoveryHostingView.isHidden = true

		recoveryModel.onReload = { [weak self] in
			self?.model.onReload?()
		}
		recoveryModel.onClose = { [weak self] in
			self?.model.onDismiss?()
		}
		recoveryModel.onWait = { [weak self] in
			self?.model.onWait?()
		}

		cardClipView.addSubview(peekHostView)
		cardClipView.addSubview(recoveryHostingView)
		cardClipView.layer?.addSublayer(loadingBarLayer)
		cardView.addSubview(cardClipView)
		addSubview(cardView)
		addSubview(actionRailHostingView)
		updateAppearance()
	}

	func setRecoveryState(_ state: TabRecoveryState) {
		if recoveryModel.state != state {
			recoveryModel.state = state
		}
		let shouldHide = !recoveryModel.isPresented
		if recoveryHostingView.isHidden != shouldHide {
			recoveryHostingView.isHidden = shouldHide
			needsLayout = true
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func syncVisibilityAndLayout() {
		if model.isPresented {
			cancelAnimationsAndResetLayers()
			isDismissing = false
			isExpanding = false
			swipeOffsetX = 0
			isHidden = false
		} else if !isDismissing && !isExpanding {
			cancelAnimationsAndResetLayers()
			swipeOffsetX = 0
			isHidden = true
		}
		updateLoadingBar()
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	func presentAnimated() {
		animationToken &+= 1
		let expectedToken = animationToken
		isDismissing = false
		isExpanding = false
		swipeOffsetX = 0
		isHidden = false
		updateLoadingBar()
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}

		guard !isHTML5FullScreen,
		      ArcMotion.shouldAnimate(window: window),
		      let backdropLayer = layer,
		      let cardLayer = cardView.layer,
		      let railLayer = actionRailHostingView.layer else {
			cancelAnimationsAndResetLayers()
			return
		}

		let startTransform = ArcMotion.anchoredTransform(
			bounds: cardView.bounds,
			currentAnchor: cardLayer.anchorPoint,
			visualAnchor: .center,
			scale: 0.94,
			visualOffset: CGSize(width: 0, height: 10),
			isGeometryFlipped: cardLayer.isGeometryFlipped
		)

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
		}
		backdropLayer.removeAnimation(forKey: "peekBackdropOpacity")
		cardLayer.removeAnimation(forKey: "peekCardTransform")
		cardLayer.removeAnimation(forKey: "peekCardOpacity")
		railLayer.removeAnimation(forKey: "peekRailOpacity")

		backdropLayer.opacity = 1.0
		cardLayer.transform = CATransform3DIdentity
		cardLayer.opacity = 1.0
		railLayer.opacity = 1.0

		backdropLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.18,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "peekBackdropOpacity"
		)
		cardLayer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.overlayPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "peekCardTransform"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.14,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "peekCardOpacity"
		)
		railLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.18,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "peekRailOpacity"
		)
		CATransaction.commit()
	}

	/// Animates the Peek card expanding into the full stage bounds before promoting it to a tab.
	func performExpandedAnimation(completion: @escaping () -> Void) {
		guard !isExpanding else { return }
		animationToken &+= 1
		let expectedToken = animationToken
		isExpanding = true
		isDismissing = false

		guard !isHidden,
		      !isHTML5FullScreen,
		      ArcMotion.shouldAnimate(window: window),
		      bounds.width > 0,
		      bounds.height > 0 else {
			cancelAnimationsAndResetLayers()
			isExpanding = false
			completion()
			return
		}

		let startFrame = cardView.frame
		let targetFrame = bounds
		let targetRadius = ContentStageView.cornerRadius

		NSAnimationContext.runAnimationGroup({ context in
			context.duration = 0.22
			context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
			context.allowsImplicitAnimation = true
			cardView.animator().frame = targetFrame
			cardClipView.animator().frame = NSRect(origin: .zero, size: targetFrame.size)
			peekHostView.animator().frame = NSRect(origin: .zero, size: targetFrame.size)
			actionRailHostingView.animator().alphaValue = 0.0
			layer?.backgroundColor = NSColor.clear.cgColor
			cardView.layer?.cornerRadius = targetRadius
			cardClipView.layer?.cornerRadius = targetRadius
			cardView.layer?.shadowOpacity = 0.0
		}, completionHandler: { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			self.isExpanding = false
			self.cancelAnimationsAndResetLayers()
			self.cardView.frame = startFrame
			completion()
		})
	}

	func dismissAnimated(completion: @escaping () -> Void) {
		animationToken &+= 1
		let expectedToken = animationToken
		guard !isHidden,
		      !isHTML5FullScreen,
		      ArcMotion.shouldAnimate(window: window),
		      let backdropLayer = layer,
		      let cardLayer = cardView.layer,
		      let railLayer = actionRailHostingView.layer else {
			cancelAnimationsAndResetLayers()
			isDismissing = false
			isExpanding = false
			isHidden = true
			completion()
			return
		}

		isDismissing = true
		let endTransform = ArcMotion.anchoredTransform(
			bounds: cardView.bounds,
			currentAnchor: cardLayer.anchorPoint,
			visualAnchor: .center,
			scale: 0.95,
			visualOffset: CGSize(width: 0, height: 6),
			isGeometryFlipped: cardLayer.isGeometryFlipped
		)
		let currentBackdropOpacity = backdropLayer.presentation()?.opacity ?? backdropLayer.opacity
		let currentCardTransform = cardLayer.presentation()?.transform ?? cardLayer.transform
		let currentCardOpacity = cardLayer.presentation()?.opacity ?? cardLayer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			self.cancelAnimationsAndResetLayers()
			self.isDismissing = false
			self.isHidden = true
			completion()
		}
		backdropLayer.removeAnimation(forKey: "peekBackdropOpacity")
		cardLayer.removeAnimation(forKey: "peekCardTransform")
		cardLayer.removeAnimation(forKey: "peekCardOpacity")
		railLayer.removeAnimation(forKey: "peekRailOpacity")

		backdropLayer.opacity = 0.0
		cardLayer.transform = endTransform
		cardLayer.opacity = 0.0
		railLayer.opacity = 0.0

		backdropLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.14,
				fromValue: currentBackdropOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekBackdropOpacity"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: 0.14,
				fromValue: NSValue(caTransform3D: currentCardTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekCardTransform"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.13,
				fromValue: currentCardOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekCardOpacity"
		)
		railLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.10,
				fromValue: railLayer.presentation()?.opacity ?? railLayer.opacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekRailOpacity"
		)
		CATransaction.commit()
	}

	// MARK: - Horizontal Two-Finger Rubberband & Swipe-Right Dismiss

	override func scrollWheel(with event: NSEvent) {
		guard model.isPresented, !isHTML5FullScreen, !isDismissing, !isExpanding else {
			super.scrollWheel(with: event)
			return
		}
		guard event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
			super.scrollWheel(with: event)
			return
		}
		let phase = event.phase != [] ? event.phase : event.momentumPhase
		handleSwipeGesture(deltaX: event.scrollingDeltaX, phase: phase)
	}

	func handleSwipeGesture(deltaX: CGFloat, phase: NSEvent.Phase) {
		guard model.isPresented, !isHTML5FullScreen, !isDismissing, !isExpanding else { return }
		if phase.contains(.began) {
			swipeOffsetX = 0
		}
		if phase.contains(.began) || phase.contains(.changed) {
			let nextRaw = swipeOffsetX + deltaX
			// Rightward swipe moves card smoothly; leftward swipe applies tight rubberband resistance.
			if nextRaw >= 0 {
				swipeOffsetX = nextRaw
			} else {
				swipeOffsetX = nextRaw * 0.22
			}
			applySwipeVisualOffset(swipeOffsetX)
		} else if phase.contains(.ended) || phase.contains(.cancelled) {
			let threshold = max(Self.swipeDismissThreshold, bounds.width * 0.18)
			if swipeOffsetX >= threshold {
				swipeRightToDismiss()
			} else {
				springBackSwipeOffset()
			}
		}
	}

	private func applySwipeVisualOffset(_ offsetX: CGFloat) {
		let base = restingCardFrame
		guard base.width > 0 else { return }
		let progress = min(1.0, max(0.0, offsetX / max(1, bounds.width * 0.5)))
		let colors = model.colors
		let baseDim: CGFloat = colors.isDark ? 0.48 : 0.32
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		cardView.frame = NSRect(x: base.minX + offsetX, y: base.minY, width: base.width, height: base.height)
		layer?.backgroundColor = NSColor.black.withAlphaComponent(baseDim * (1.0 - progress * 0.85)).cgColor
		actionRailHostingView.alphaValue = max(0, 1.0 - progress * 2.2)
		CATransaction.commit()
	}

	private func springBackSwipeOffset() {
		swipeOffsetX = 0
		let colors = model.colors
		let baseDim: CGFloat = colors.isDark ? 0.48 : 0.32
		guard ArcMotion.shouldAnimate(window: window) else {
			applySwipeVisualOffset(0)
			return
		}
		NSAnimationContext.runAnimationGroup { context in
			context.duration = 0.20
			context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
			cardView.animator().frame = restingCardFrame
			actionRailHostingView.animator().alphaValue = 1.0
			layer?.backgroundColor = NSColor.black.withAlphaComponent(baseDim).cgColor
		}
	}

	private func swipeRightToDismiss() {
		animationToken &+= 1
		let expectedToken = animationToken
		isDismissing = true
		let finish = { [weak self] in
			guard let self else { return }
			self.swipeOffsetX = 0
			self.isDismissing = false
			if let onSwiped = self.model.onSwipedRightToDismiss {
				onSwiped()
			} else {
				self.model.onDismiss?()
			}
		}
		guard ArcMotion.shouldAnimate(window: window) else {
			finish()
			return
		}
		let exitFrame = NSRect(
			x: bounds.maxX + 28,
			y: restingCardFrame.minY,
			width: restingCardFrame.width,
			height: restingCardFrame.height
		)
		NSAnimationContext.runAnimationGroup({ context in
			context.duration = 0.18
			context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
			cardView.animator().frame = exitFrame
			actionRailHostingView.animator().alphaValue = 0.0
			layer?.backgroundColor = NSColor.clear.cgColor
		}, completionHandler: { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			finish()
		})
	}

	func cancelAnimationsAndResetLayers() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer?.removeAnimation(forKey: "peekBackdropOpacity")
		layer?.opacity = 1.0
		cardView.layer?.removeAnimation(forKey: "peekCardTransform")
		cardView.layer?.removeAnimation(forKey: "peekCardOpacity")
		cardView.layer?.transform = CATransform3DIdentity
		cardView.layer?.opacity = 1.0
		cardView.layer?.cornerRadius = isHTML5FullScreen ? 0 : Self.cardCornerRadius
		cardClipView.layer?.cornerRadius = isHTML5FullScreen ? 0 : Self.cardCornerRadius
		actionRailHostingView.layer?.removeAnimation(forKey: "peekRailOpacity")
		actionRailHostingView.layer?.opacity = 1.0
		actionRailHostingView.alphaValue = 1.0
		CATransaction.commit()
	}

	private func updateLoadingBar() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		let showBar = model.isPresented && !isHTML5FullScreen && model.isLoading && model.loadProgress < 1.0
		loadingBarLayer.isHidden = !showBar
		if showBar && cardClipView.bounds.width > 0 {
			let progress = CGFloat(max(0.05, min(1.0, model.loadProgress)))
			let width = max(24, cardClipView.bounds.width * progress)
			loadingBarLayer.frame = CGRect(x: 0, y: cardClipView.bounds.height - 2, width: width, height: 2)
		}
		CATransaction.commit()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		model.colors = colors
		recoveryModel.colors = colors
		recoveryHostingView.appearance = effectiveAppearance
		actionRailHostingView.appearance = effectiveAppearance
		layer?.backgroundColor = NSColor.black.withAlphaComponent(colors.isDark ? 0.48 : 0.32).cgColor
		cardView.layer?.shadowOpacity = colors.isDark ? 0.47 : 0.30
		cardClipView.layer?.backgroundColor = colors.stage.cgColor
		cardClipView.layer?.borderColor = colors.popoverBorder.cgColor
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard model.isPresented, !isHidden, !isDismissing, !isExpanding else { return nil }
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		if !isHTML5FullScreen && !actionRailHostingView.isHidden && actionRailHostingView.frame.contains(localPoint) {
			if let hit = actionRailHostingView.hitTest(localPoint) {
				// Only intercept clicks over the actual circular/pill buttons, letting empty rail gutter pass through to backdrop dismiss.
				if hit !== actionRailHostingView {
					return hit
				}
			}
		}
		if cardView.frame.contains(localPoint) {
			let cardPoint = cardClipView.convert(localPoint, from: self)
			if recoveryModel.isPresented && !recoveryHostingView.isHidden && recoveryHostingView.frame.contains(cardPoint) {
				return recoveryHostingView.hitTest(cardPoint) ?? recoveryHostingView
			}
			return peekHostView.hitTest(cardPoint) ?? peekHostView
		}
		return self
	}

	override func mouseDown(with event: NSEvent) {
		guard model.isPresented else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		if !cardView.frame.contains(localPoint) {
			model.onDismiss?()
		}
	}

	func setHTML5FullScreen(_ active: Bool) {
		guard isHTML5FullScreen != active else { return }
		isHTML5FullScreen = active
		cardView.layer?.cornerRadius = active ? 0 : Self.cardCornerRadius
		cardClipView.layer?.cornerRadius = active ? 0 : Self.cardCornerRadius
		cardClipView.layer?.borderWidth = active ? 0 : 0.5
		actionRailHostingView.isHidden = active
		updateLoadingBar()
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	override func layout() {
		super.layout()
		guard !isExpanding else { return }
		guard bounds.width > 0 && bounds.height > 0 else {
			cardView.frame = .zero
			cardClipView.frame = .zero
			restingCardFrame = .zero
			cardView.layer?.shadowPath = nil
			return
		}
		if isHTML5FullScreen {
			cardView.frame = bounds
			restingCardFrame = bounds
			cardClipView.frame = cardView.bounds
			cardView.layer?.shadowPath = nil
			actionRailHostingView.frame = .zero
			peekHostView.frame = cardClipView.bounds
			recoveryHostingView.frame = cardClipView.bounds
			updateLoadingBar()
			return
		}

		// Arc ModalV2HostView proportions: 80% stage width, full height minus 24pt (12pt top/bottom margin).
		let maxCardWidthForRail = max(280, bounds.width - (Self.railCardGap + StagePeekActionRailView.buttonSize + 20) * 2)
		let desiredWidth = (bounds.width * Self.widthFraction).rounded()
		let cardWidth = min(max(320, bounds.width - 36), max(desiredWidth, min(320, maxCardWidthForRail)))
		let clampedCardWidth = bounds.width >= 520 ? min(cardWidth, bounds.width - 108) : cardWidth
		let cardHeight = max(240, bounds.height - Self.verticalMargin * 2)
		let x = ((bounds.width - clampedCardWidth) / 2).rounded()
		let y = Self.verticalMargin
		restingCardFrame = NSRect(x: x, y: y, width: clampedCardWidth, height: cardHeight)
		cardView.frame = NSRect(x: x + swipeOffsetX, y: y, width: clampedCardWidth, height: cardHeight)
		cardClipView.frame = cardView.bounds
		cardView.layer?.shadowPath = CGPath(
			roundedRect: cardView.bounds,
			cornerWidth: Self.cardCornerRadius,
			cornerHeight: Self.cardCornerRadius,
			transform: nil
		)

		peekHostView.frame = cardClipView.bounds
		recoveryHostingView.frame = cardClipView.bounds
		updateLoadingBar()

		// Float the vertical action rail outside on the right of the Peek card.
		let buttonCount = model.canOpenInSplit ? 4 : 3
		let railHeight = CGFloat(buttonCount) * StagePeekActionRailView.buttonSize
			+ CGFloat(max(0, buttonCount - 1)) * StagePeekActionRailView.buttonSpacing
			+ 12
		let railWidth = StagePeekActionRailView.expandedMaxWidth
		let railButtonRightEdge = min(
			bounds.maxX - 8,
			restingCardFrame.maxX + Self.railCardGap + StagePeekActionRailView.buttonSize + 6
		)
		let railOriginX = railButtonRightEdge - railWidth
		let railOriginY = max(Self.verticalMargin, restingCardFrame.maxY - railHeight)
		actionRailHostingView.frame = NSRect(
			x: railOriginX.rounded(),
			y: railOriginY.rounded(),
			width: railWidth,
			height: railHeight
		)
	}
}
