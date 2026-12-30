import AppKit
import QuartzCore
import SwiftUI

final class ArcModalOverlayHostView: NSView {
	/// Headless tests (`NSApp.activationPolicy() == .prohibited`) tear down dismissing overlays
	/// synchronously by default so automated tests never block on animation timers.
	/// Dedicated exit-animation interruption tests may opt in temporarily via this flag.
	static var allowHeadlessDismissTimerForTesting = false

	let modalID: ArcModalID
	let focusLockID = UUID()
	let transitionState: ArcModalTransitionState
	private(set) var isDismissing = false
	private(set) var activeTheme: SpaceTheme = .default
	private var presentTimer: Timer?
	private var dismissTimer: Timer?
	var onEscape: (() -> Void)?
	var onDisplacedCancel: (() -> Void)?
	var onConfirm: (() -> Void)?
	var canConfirm: (() -> Bool)?
	var onSecondaryAction: (() -> Void)?
	private let backdropView: NSView
	private(set) var hostingView: NSHostingView<AnyView>?

	deinit {
		presentTimer?.invalidate()
		dismissTimer?.invalidate()
	}

	init<Content: View>(
		modalID: ArcModalID,
		accessibilityIdentifier: String,
		rootView: Content,
		initiallyPresented: Bool = true,
		theme: SpaceTheme = .default,
		onEscape: @escaping () -> Void,
		onDisplacedCancel: (() -> Void)? = nil,
		onConfirm: (() -> Void)? = nil,
		canConfirm: (() -> Bool)? = nil,
		onSecondaryAction: (() -> Void)? = nil
	) {
		self.modalID = modalID
		self.activeTheme = theme
		self.transitionState = ArcModalTransitionState(
			isPresented: initiallyPresented,
			usesNativeLayerAnimation: true
		)
		self.onEscape = onEscape
		self.onDisplacedCancel = onDisplacedCancel
		self.onConfirm = onConfirm
		self.canConfirm = canConfirm
		self.onSecondaryAction = onSecondaryAction
		self.backdropView = NSView(frame: .zero)
		super.init(frame: .zero)
		translatesAutoresizingMaskIntoConstraints = false
		wantsLayer = true
		setAccessibilityIdentifier(accessibilityIdentifier)

		backdropView.translatesAutoresizingMaskIntoConstraints = false
		backdropView.wantsLayer = true
		addSubview(backdropView)
		NSLayoutConstraint.activate([
			backdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
			backdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
			backdropView.topAnchor.constraint(equalTo: topAnchor),
			backdropView.bottomAnchor.constraint(equalTo: bottomAnchor)
		])

		let wrapped = ArcModalAppearanceBridge(transitionState: transitionState, content: rootView)
			.environment(\.arcModalTransitionState, transitionState)
		let hosting = NSHostingView(rootView: AnyView(wrapped))
		hosting.translatesAutoresizingMaskIntoConstraints = false
		hosting.wantsLayer = true
		hosting.layer?.backgroundColor = NSColor.clear.cgColor
		addSubview(hosting)
		NSLayoutConstraint.activate([
			hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
			hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
			hosting.topAnchor.constraint(equalTo: topAnchor),
			hosting.bottomAnchor.constraint(equalTo: bottomAnchor)
		])
		self.hostingView = hosting
		syncChromeAppearance()
		if initiallyPresented {
			applyPresentedLayerPose()
		} else {
			applyHiddenLayerPose()
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		syncChromeAppearance()
	}

	override func viewWillMove(toSuperview newSuperview: NSView?) {
		super.viewWillMove(toSuperview: newSuperview)
		if newSuperview == nil {
			presentTimer?.invalidate()
			presentTimer = nil
			dismissTimer?.invalidate()
			dismissTimer = nil
		}
	}

	override func viewDidMoveToSuperview() {
		super.viewDidMoveToSuperview()
		syncChromeAppearance()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		syncChromeAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncChromeAppearance()
	}

	private func syncChromeAppearance() {
		let baseAppearance = superview?.effectiveAppearance
			?? window?.contentView?.effectiveAppearance
			?? window?.effectiveAppearance
			?? NSApp?.effectiveAppearance
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: activeTheme,
			effectiveAppearance: baseAppearance
		)
		let targetScheme: ColorScheme = isDark ? .dark : .light
		if transitionState.resolvedColorScheme != targetScheme {
			transitionState.resolvedColorScheme = targetScheme
		}
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if hostingView?.appearance?.name != targetAppearance?.name {
			hostingView?.appearance = targetAppearance
		}
		backdropView.layer?.backgroundColor = ArcModalPalette.backdropNSColor(isDark: isDark).cgColor
	}

	private func sheetHiddenTransform(for cardLayer: CALayer, visualOffsetY: CGFloat) -> CATransform3D {
		let superlayerFlipped = cardLayer.superlayer?.isGeometryFlipped ?? isFlipped
		let ty = superlayerFlipped ? visualOffsetY : -visualOffsetY
		return CATransform3DMakeTranslation(0, ty, 0)
	}

	private func applyHiddenLayerPose() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		backdropView.layer?.removeAllAnimations()
		backdropView.layer?.opacity = 0.0
		if let cardLayer = hostingView?.layer {
			cardLayer.removeAllAnimations()
			cardLayer.opacity = 0.0
			cardLayer.transform = sheetHiddenTransform(
				for: cardLayer,
				visualOffsetY: ArcModalPalette.enterCardOffsetY
			)
		}
		CATransaction.commit()
	}

	private func applyPresentedLayerPose() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		backdropView.layer?.removeAllAnimations()
		backdropView.layer?.opacity = 1.0
		if let cardLayer = hostingView?.layer {
			cardLayer.removeAllAnimations()
			cardLayer.opacity = 1.0
			cardLayer.transform = CATransform3DIdentity
		}
		CATransaction.commit()
	}

	private func runEnterLayerAnimation() {
		let easeInOut = CAMediaTimingFunction(name: .easeInEaseOut)
		let easeOut = CAMediaTimingFunction(name: .easeOut)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if let backdropLayer = backdropView.layer {
			backdropLayer.removeAnimation(forKey: "modalBackdropOpacity")
			backdropLayer.opacity = 1.0
			let backdropFade = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: ArcModalPalette.presentDuration,
				fromValue: NSNumber(value: 0.0),
				toValue: NSNumber(value: 1.0),
				timingFunction: easeInOut
			)
			backdropLayer.add(backdropFade, forKey: "modalBackdropOpacity")
		}
		if let cardLayer = hostingView?.layer {
			let startTransform = sheetHiddenTransform(
				for: cardLayer,
				visualOffsetY: ArcModalPalette.enterCardOffsetY
			)
			cardLayer.removeAnimation(forKey: "modalCardTransform")
			cardLayer.removeAnimation(forKey: "modalCardOpacity")
			cardLayer.transform = CATransform3DIdentity
			cardLayer.opacity = 1.0

			let slideAnim = ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: ArcModalPalette.presentDuration,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity),
				timingFunction: easeInOut
			)
			let fadeAnim = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: ArcModalPalette.presentCardFadeDuration,
				fromValue: NSNumber(value: 0.0),
				toValue: NSNumber(value: 1.0),
				timingFunction: easeOut
			)
			cardLayer.add(slideAnim, forKey: "modalCardTransform")
			cardLayer.add(fadeAnim, forKey: "modalCardOpacity")
		}
		CATransaction.commit()
	}

	private func runExitLayerAnimation() {
		let easeInOut = CAMediaTimingFunction(name: .easeInEaseOut)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if let backdropLayer = backdropView.layer {
			let currentOpacity = backdropLayer.presentation()?.opacity ?? backdropLayer.opacity
			backdropLayer.removeAnimation(forKey: "modalBackdropOpacity")
			backdropLayer.opacity = 0.0
			let backdropFade = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: ArcModalPalette.dismissDuration,
				fromValue: NSNumber(value: currentOpacity),
				toValue: NSNumber(value: 0.0),
				timingFunction: easeInOut
			)
			backdropLayer.add(backdropFade, forKey: "modalBackdropOpacity")
		}
		if let cardLayer = hostingView?.layer {
			let currentOpacity = cardLayer.presentation()?.opacity ?? cardLayer.opacity
			let currentTransform = cardLayer.presentation()?.transform ?? cardLayer.transform
			let endTransform = sheetHiddenTransform(
				for: cardLayer,
				visualOffsetY: ArcModalPalette.exitCardOffsetY
			)
			cardLayer.removeAnimation(forKey: "modalCardTransform")
			cardLayer.removeAnimation(forKey: "modalCardOpacity")
			cardLayer.transform = endTransform
			cardLayer.opacity = 0.0

			let slideAnim = ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: ArcModalPalette.dismissDuration,
				fromValue: NSValue(caTransform3D: currentTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: easeInOut
			)
			let fadeAnim = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: ArcModalPalette.dismissDuration,
				fromValue: NSNumber(value: currentOpacity),
				toValue: NSNumber(value: 0.0),
				timingFunction: easeInOut
			)
			cardLayer.add(slideAnim, forKey: "modalCardTransform")
			cardLayer.add(fadeAnim, forKey: "modalCardOpacity")
		}
		CATransaction.commit()
	}

	override var acceptsFirstResponder: Bool { !isDismissing }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isDismissing else { return nil }
		return super.hitTest(point)
	}

	func beginPresentation(animated: Bool = true) {
		presentTimer?.invalidate()
		presentTimer = nil
		dismissTimer?.invalidate()
		dismissTimer = nil
		let animate = ArcMotion.shouldAnimate(window: window, animated: animated)
		if animate {
			transitionState.animatesTransitions = false
			transitionState.setPhase(.entering)
			applyHiddenLayerPose()
			let timer = Timer(timeInterval: 0.001, repeats: false) { [weak self] _ in
				guard let self, !self.isDismissing else { return }
				self.presentTimer = nil
				self.transitionState.animatesTransitions = true
				self.transitionState.setPhase(.presented)
				self.runEnterLayerAnimation()
			}
			presentTimer = timer
			RunLoop.main.add(timer, forMode: .common)
		} else {
			transitionState.animatesTransitions = false
			transitionState.setPhase(.presented)
			applyPresentedLayerPose()
		}
	}

	func dismiss(animated: Bool = true) {
		presentTimer?.invalidate()
		presentTimer = nil
		if isDismissing {
			if !animated {
				dismissTimer?.invalidate()
				dismissTimer = nil
				if superview != nil {
					removeFromSuperview()
				}
			}
			return
		}
		let wasVisible = transitionState.phase == .presented
		isDismissing = true
		detachHandlers()
		let isHeadlessProhibited = NSApp?.activationPolicy() == .prohibited
			&& !Self.allowHeadlessDismissTimerForTesting
		let animate = wasVisible
			&& !isHeadlessProhibited
			&& ArcMotion.shouldAnimate(window: window, animated: animated)
		if animate {
			transitionState.animatesTransitions = true
			transitionState.setPhase(.dismissing)
			runExitLayerAnimation()
			let timer = Timer(timeInterval: ArcModalPalette.dismissDuration + 0.02, repeats: false) { [weak self] _ in
				guard let self else { return }
				self.dismissTimer = nil
				if self.superview != nil {
					self.removeFromSuperview()
				}
			}
			dismissTimer = timer
			RunLoop.main.add(timer, forMode: .common)
		} else {
			dismissTimer?.invalidate()
			dismissTimer = nil
			transitionState.animatesTransitions = false
			transitionState.setPhase(.dismissing)
			if superview != nil {
				removeFromSuperview()
			}
		}
	}

	private var isEditableTextFirstResponder: Bool {
		guard let responder = window?.firstResponder as? NSText else { return false }
		return responder.isEditable
	}

	private func isPlainEscape(_ event: NSEvent) -> Bool {
		event.type == .keyDown
			&& event.keyCode == 53
			&& event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
	}

	private func isPlainReturn(_ event: NSEvent) -> Bool {
		event.type == .keyDown
			&& (event.keyCode == 36 || event.keyCode == 76)
			&& event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
	}

	override func keyDown(with event: NSEvent) {
		if IMECompositionGuard.hasActiveMarkedText(in: window) {
			super.keyDown(with: event)
			return
		}
		if isPlainEscape(event) {
			onEscape?()
			return
		}
		if isPlainReturn(event), !isEditableTextFirstResponder, let onConfirm {
			if canConfirm?() != false {
				onConfirm()
			}
			return
		}
		super.keyDown(with: event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if IMECompositionGuard.hasActiveMarkedText(in: window) {
			return super.performKeyEquivalent(with: event)
		}
		if isPlainEscape(event) {
			onEscape?()
			return true
		}
		if isPlainReturn(event), !isEditableTextFirstResponder, let onConfirm {
			if canConfirm?() != false {
				onConfirm()
			}
			return true
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		guard !IMECompositionGuard.hasActiveMarkedText(in: window) else { return }
		onEscape?()
	}

	override func insertNewline(_ sender: Any?) {
		if let onConfirm, canConfirm?() != false {
			onConfirm()
		}
	}

	var hasPendingTimersForTesting: Bool {
		presentTimer != nil || dismissTimer != nil
	}

	func flushPendingPresentationForTesting() {
		presentTimer?.fire()
	}

	func detachHandlers() {
		onEscape = nil
		onDisplacedCancel = nil
		onConfirm = nil
		canConfirm = nil
		onSecondaryAction = nil
	}
}
