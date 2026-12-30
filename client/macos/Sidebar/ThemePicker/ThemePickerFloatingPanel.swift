import AppKit
import QuartzCore

// MARK: - Arrowless Floating Theme Picker Panel Presenter

enum FloatingThemePickerLayout {
	static func panelOrigin(
		anchorFrameInScreen: CGRect,
		sidebarFrameInScreen: CGRect?,
		windowFrameInScreen: CGRect,
		panelSize: CGSize,
		visibleScreenFrame: CGRect
	) -> CGPoint {
		let horizontalAnchorX: CGFloat
		if let sidebarFrameInScreen {
			horizontalAnchorX = sidebarFrameInScreen.maxX + 10
		} else {
			horizontalAnchorX = anchorFrameInScreen.maxX + 10
		}
		let preferredY = windowFrameInScreen.minY + 14
		let safeBounds = visibleScreenFrame.insetBy(dx: 10, dy: 10)
		let maxX = max(safeBounds.minX, safeBounds.maxX - panelSize.width)
		let maxY = max(safeBounds.minY, safeBounds.maxY - panelSize.height)
		let clampedX = min(maxX, max(safeBounds.minX, horizontalAnchorX))
		let clampedY = min(maxY, max(safeBounds.minY, preferredY))
		return CGPoint(x: clampedX.rounded(), y: clampedY.rounded())
	}
}

enum FloatingThemePickerMotion {
	// Measured at 60fps from original macOS Arc Theme Color panel:
	// Blooms from leading sidebar edge (0.10 -> 1.014 peak at ~217ms -> 1.000 settle at ~380ms)
	// and collapses back into the same leading anchor (1.00 -> 0.08 over 180ms).
	static let enterSpring = ArcSpringSpec(stiffness: 560, damping: 37.5, mass: 1.0)
	static let enterInitialScale: CGFloat = 0.10
	static let enterFadeDuration: CFTimeInterval = 0.16
	static let exitTargetScale: CGFloat = 0.08
	static let exitDuration: CFTimeInterval = 0.18
	static let panelPadding: CGFloat = 28
	static let defaultAnchorYFractionFromBottom: CGFloat = 0.435

	static func anchorPointInCard(
		anchorFrameInScreen: CGRect,
		cardFrameInScreen: CGRect,
		cardBounds: CGRect,
		isGeometryFlipped: Bool
	) -> CGPoint {
		let anchorOnTrailingEdge = !anchorFrameInScreen.isEmpty
			&& cardFrameInScreen.maxX <= anchorFrameInScreen.midX
		let anchorX: CGFloat = anchorOnTrailingEdge ? cardBounds.width : 0.0
		let fractionFromBottom: CGFloat
		if !anchorFrameInScreen.isEmpty && cardFrameInScreen.height > 1 {
			let raw = (anchorFrameInScreen.midY - cardFrameInScreen.minY) / cardFrameInScreen.height
			fractionFromBottom = min(0.82, max(0.18, raw))
		} else {
			fractionFromBottom = defaultAnchorYFractionFromBottom
		}
		let anchorY = isGeometryFlipped
			? cardBounds.height * (1.0 - fractionFromBottom)
			: cardBounds.height * fractionFromBottom
		return CGPoint(x: anchorX, y: anchorY)
	}
}

final class FloatingThemePickerStageView: NSView {
	weak var cardView: NSView?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.masksToBounds = false
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard let cardView else { return nil }
		let localPoint = convert(point, from: superview)
		guard cardView.frame.contains(localPoint) else { return nil }
		return super.hitTest(point)
	}
}

final class FloatingThemePickerCardContainerView: NSView {
	private let shadowHostLayer = CALayer()
	private let shadowLayer = CALayer()
	private let shadowCutoutMask = CAShapeLayer()

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.masksToBounds = false
		configureShadowLayer()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	private func configureShadowLayer() {
		shadowHostLayer.backgroundColor = NSColor.clear.cgColor
		shadowHostLayer.masksToBounds = false
		shadowLayer.backgroundColor = NSColor.clear.cgColor
		shadowLayer.masksToBounds = false
		shadowLayer.shadowColor = NSColor.black.cgColor
		shadowLayer.shadowRadius = 14
		shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
		shadowCutoutMask.fillRule = .evenOdd
		shadowHostLayer.addSublayer(shadowLayer)
		shadowHostLayer.mask = shadowCutoutMask
		layer?.addSublayer(shadowHostLayer)
		updateShadowStyle(isDark: false)
		updateShadowGeometry()
	}

	func updateShadowStyle(isDark: Bool) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowLayer.shadowOpacity = isDark ? 0.42 : 0.22
		CATransaction.commit()
	}

	override func layout() {
		super.layout()
		updateShadowGeometry()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		updateShadowGeometry()
	}

	private func updateShadowGeometry() {
		let cardRect = bounds
		let pad = FloatingThemePickerMotion.panelPadding
		let hostFrame = cardRect.insetBy(dx: -pad, dy: -pad)
		let innerCardRect = CGRect(x: pad, y: pad, width: cardRect.width, height: cardRect.height)
		let cornerRadius = SidebarThemePickerPopover.panelCornerRadius

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowHostLayer.frame = hostFrame
		shadowLayer.frame = shadowHostLayer.bounds
		let cardPath = CGPath(
			roundedRect: innerCardRect,
			cornerWidth: cornerRadius,
			cornerHeight: cornerRadius,
			transform: nil
		)
		shadowLayer.shadowPath = cardPath

		// Even-odd mask on the padded host layer restricts the drop shadow strictly outside
		// the card silhouette so it never clips at card edges or darkens the frosted glass.
		let cutoutPath = CGMutablePath()
		cutoutPath.addRect(shadowHostLayer.bounds)
		cutoutPath.addPath(cardPath)
		shadowCutoutMask.frame = shadowHostLayer.bounds
		shadowCutoutMask.path = cutoutPath
		CATransaction.commit()
	}
}

final class FloatingThemePickerPanel: NSPanel {
	var onDismissRequest: (() -> Void)?
	var onKeyStatusChanged: ((Bool) -> Void)?
	weak var shadowContainerView: FloatingThemePickerCardContainerView?

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

	override func becomeKey() {
		super.becomeKey()
		onKeyStatusChanged?(true)
	}

	override func resignKey() {
		super.resignKey()
		onKeyStatusChanged?(false)
	}

	func updateShadowAppearance(isDark: Bool) {
		shadowContainerView?.updateShadowStyle(isDark: isDark)
	}

	override func cancelOperation(_ sender: Any?) {
		guard !IMECompositionGuard.hasActiveMarkedText(in: self) else { return }
		onDismissRequest?()
	}

	override func keyDown(with event: NSEvent) {
		if !IMECompositionGuard.hasActiveMarkedText(in: self), event.keyCode == 53 {
			onDismissRequest?()
			return
		}
		super.keyDown(with: event)
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

final class FloatingThemePickerAnchorView: NSView {
	var onWindowChanged: ((NSWindow?) -> Void)?

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onWindowChanged?(nil)
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		onWindowChanged?(window)
	}
}
