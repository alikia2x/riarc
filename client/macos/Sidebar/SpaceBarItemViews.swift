import AppKit
import QuartzCore
import SwiftUI

// MARK: - Shared Space Bar Control Helpers

extension NSView {
	func installSpaceBarHoverTrackingArea(replacing existing: NSTrackingArea?) -> NSTrackingArea {
		if let existing {
			removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		return area
	}

	func animateSpaceBarBackgroundFill(
		to targetColor: NSColor,
		animated: Bool,
		animationKey: String
	) {
		guard let layer else { return }
		let targetCG = targetColor.cgColor
		if animated && window?.isVisible == true && layer.backgroundColor != targetCG {
			let anim = CABasicAnimation(keyPath: "backgroundColor")
			anim.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
			anim.toValue = targetCG
			anim.duration = SidebarAppearance.hoverTransitionDuration
			anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
			layer.add(anim, forKey: animationKey)
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.backgroundColor = targetCG
		CATransaction.commit()
	}
}

// MARK: - Pure-AppKit Library Button

final class SpaceBarLibraryButton: NSView {
	let tooltipOwnerID = UUID()
	var onClick: (() -> Void)?
	var onHoverChanged: ((Bool) -> Void)?

	private(set) var isHovered = false
	private var isMouseDownInside = false
	private var colors = BrowserColors(isDark: false)
	private var trackingArea: NSTrackingArea?

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.cornerRadius = SpaceBarView.spaceButtonCornerRadius
		layer?.cornerCurve = .continuous
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("View Library")
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		trackingArea = installSpaceBarHoverTrackingArea(replacing: trackingArea)
	}

	override func mouseEntered(with event: NSEvent) {
		setHovered(true)
	}

	override func mouseExited(with event: NSEvent) {
		setHovered(false)
	}

	override func mouseDown(with event: NSEvent) {
		let pt = convert(event.locationInWindow, from: nil)
		isMouseDownInside = bounds.contains(pt)
	}

	override func mouseUp(with event: NSEvent) {
		let wasDown = isMouseDownInside
		isMouseDownInside = false
		guard wasDown else { return }
		let pt = convert(event.locationInWindow, from: nil)
		if bounds.contains(pt) {
			onClick?()
		}
	}

	func setHovered(_ hovered: Bool) {
		guard isHovered != hovered else { return }
		isHovered = hovered
		animateSpaceBarBackgroundFill(
			to: isHovered ? colors.hover : .clear,
			animated: !DesignTokens.Motion.reduceMotion,
			animationKey: "libraryHoverFill"
		)
		needsDisplay = true
		onHoverChanged?(hovered)
	}

	func updateAppearance(colors: BrowserColors) {
		self.colors = colors
		animateSpaceBarBackgroundFill(
			to: isHovered ? colors.hover : .clear,
			animated: false,
			animationKey: "libraryHoverFill"
		)
		needsDisplay = true
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		let iconSize: CGFloat = 16.5
		let iconRect = CGRect(
			x: (bounds.width - iconSize) * 0.5,
			y: (bounds.height - iconSize) * 0.5,
			width: iconSize,
			height: iconSize
		)
		let tint = isHovered
			? colors.text.withAlphaComponent(colors.isDark ? 0.92 : 0.85)
			: (colors.isDark ? NSColor(white: 1.0, alpha: 0.48) : colors.toolbarIcon)
		let resolved = BrowserAppearance.resolveSRGB(tint)
		ArcLibraryIconView.draw(in: ctx, rect: iconRect, fillColor: resolved.cgColor)
	}
}

// MARK: - Pure-AppKit Plus Button (with 45° Rotation)

final class SpaceBarPlusButton: NSView {
	var onClick: (() -> Void)?
	var onHoverChanged: ((Bool) -> Void)?

	private(set) var isHovered = false
	private(set) var isPresented = false
	private var isMouseDownInside = false
	private var colors = BrowserColors(isDark: false)
	private var trackingArea: NSTrackingArea?
	private let glyphLayer = CALayer()
	private static let plusSymbolImage: NSImage? = {
		let symbol = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
		let config = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .regular)
		return symbol?.withSymbolConfiguration(config)
	}()

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.cornerRadius = SpaceBarView.spaceButtonCornerRadius
		layer?.cornerCurve = .continuous

		glyphLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
		glyphLayer.contentsGravity = .center
		layer?.addSublayer(glyphLayer)

		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("Create Menu")
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		ensureGlyphLayerAttached()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		glyphLayer.bounds = CGRect(origin: .zero, size: bounds.size)
		glyphLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
		CATransaction.commit()
	}

	private func ensureGlyphLayerAttached() {
		guard let layer else { return }
		if glyphLayer.superlayer !== layer {
			layer.addSublayer(glyphLayer)
		}
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		updateGlyphContents()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		trackingArea = installSpaceBarHoverTrackingArea(replacing: trackingArea)
	}

	override func mouseEntered(with event: NSEvent) {
		setHovered(true)
	}

	override func mouseExited(with event: NSEvent) {
		setHovered(false)
	}

	override func mouseDown(with event: NSEvent) {
		let pt = convert(event.locationInWindow, from: nil)
		isMouseDownInside = bounds.contains(pt)
	}

	override func mouseUp(with event: NSEvent) {
		let wasDown = isMouseDownInside
		isMouseDownInside = false
		guard wasDown else { return }
		let pt = convert(event.locationInWindow, from: nil)
		if bounds.contains(pt) {
			onClick?()
		}
	}

	func setHovered(_ hovered: Bool) {
		guard isHovered != hovered else { return }
		isHovered = hovered
		updateBackgroundAndTint(animated: !DesignTokens.Motion.reduceMotion)
		onHoverChanged?(hovered)
	}

	func setPresented(_ presented: Bool, animated: Bool) {
		guard isPresented != presented else { return }
		let previousDegrees = SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: isPresented)
		isPresented = presented
		setAccessibilityLabel(presented ? "Close Create Menu" : "Create Menu")
		let targetDegrees = SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: presented)
		// AppKit non-flipped layer rotates clockwise with negative Z radians.
		let fromRad = CGFloat(-previousDegrees * .pi / 180.0)
		let toRad = CGFloat(-targetDegrees * .pi / 180.0)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		glyphLayer.setValue(toRad, forKeyPath: "transform.rotation.z")
		CATransaction.commit()
		if animated && window?.isVisible == true && !DesignTokens.Motion.reduceMotion {
			let anim = SpaceBarView.plusRotationSpring(fromRadians: fromRad, toRadians: toRad)
			glyphLayer.add(anim, forKey: "plusRotation")
		}
		updateBackgroundAndTint(animated: animated)
	}

	func updateAppearance(colors: BrowserColors, isPresented: Bool) {
		self.colors = colors
		setPresented(isPresented, animated: false)
		updateBackgroundAndTint(animated: false)
	}

	private func updateBackgroundAndTint(animated: Bool) {
		updateGlyphContents()
		let bg: NSColor = isPresented ? colors.selected : (isHovered ? colors.hover : .clear)
		animateSpaceBarBackgroundFill(to: bg, animated: animated, animationKey: "plusHoverFill")
	}

	private func updateGlyphContents() {
		guard let symbol = Self.plusSymbolImage else { return }
		let tint = (isPresented || isHovered)
			? colors.text.withAlphaComponent(colors.isDark ? 0.95 : 0.85)
			: colors.toolbarIcon
		let resolved = BrowserAppearance.resolveSRGB(tint)
		let scale = max(1.0, window?.backingScaleFactor ?? 2.0)
		let size = symbol.size
		guard size.width > 0, size.height > 0 else { return }
		let pxW = max(1, Int(ceil(size.width * scale)))
		let pxH = max(1, Int(ceil(size.height * scale)))
		guard let ctx = CGContext(
			data: nil,
			width: pxW,
			height: pxH,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else {
			return
		}
		ctx.scaleBy(x: scale, y: scale)
		var proposed = NSRect(origin: .zero, size: size)
		let scaleTransform = NSAffineTransform()
		scaleTransform.scale(by: scale)
		let hints: [NSImageRep.HintKey: Any] = [.ctm: scaleTransform]
		let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
		guard let maskCG = symbol.cgImage(forProposedRect: &proposed, context: nsContext, hints: hints) else {
			return
		}
		ctx.clip(to: CGRect(origin: .zero, size: size), mask: maskCG)
		ctx.setFillColor(resolved.cgColor)
		ctx.fill(CGRect(origin: .zero, size: size))
		if let rendered = ctx.makeImage() {
			ensureGlyphLayerAttached()
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			glyphLayer.contentsScale = scale
			glyphLayer.contents = rendered
			CATransaction.commit()
		}
	}
}

// MARK: - Original Arc Library Icon & Profile Smiley Glyph

struct ArcLibraryIconView: View {
	let size: CGFloat
	let color: Color

	static func draw(in ctx: CGContext, rect: CGRect, fillColor: CGColor) {
		let s = min(rect.width, rect.height)
		let ox = rect.midX - s * 0.5
		let oy = rect.midY - s * 0.5
		let p = { (x: CGFloat, y: CGFloat) -> CGPoint in
			CGPoint(x: ox + x * s, y: oy + y * s)
		}

		ctx.saveGState()
		let layerAlpha = fillColor.alpha
		let opaqueFill = fillColor.copy(alpha: 1.0) ?? fillColor
		ctx.setAlpha(layerAlpha)
		ctx.beginTransparencyLayer(auxiliaryInfo: nil)
		ctx.setFillColor(opaqueFill)
		ctx.setStrokeColor(opaqueFill)
		ctx.setLineJoin(.round)
		ctx.setLineCap(.round)

		// Sleek archive box with crisp top lip, rounded bottom corners, and pill handle cutout.
		let boxLeft = ox + s * 0.17
		let boxTop = oy + s * 0.50
		let boxWidth = s * 0.66
		let boxHeight = s * 0.43
		let boxRight = boxLeft + boxWidth
		let boxBottom = boxTop + boxHeight
		let topR = s * 0.045
		let botR = s * 0.135

		let box = CGMutablePath()
		box.move(to: CGPoint(x: boxLeft + topR, y: boxTop))
		box.addLine(to: CGPoint(x: boxRight - topR, y: boxTop))
		box.addArc(tangent1End: CGPoint(x: boxRight, y: boxTop), tangent2End: CGPoint(x: boxRight, y: boxBottom), radius: topR)
		box.addLine(to: CGPoint(x: boxRight, y: boxBottom - botR))
		box.addArc(tangent1End: CGPoint(x: boxRight, y: boxBottom), tangent2End: CGPoint(x: boxLeft, y: boxBottom), radius: botR)
		box.addLine(to: CGPoint(x: boxLeft + botR, y: boxBottom))
		box.addArc(tangent1End: CGPoint(x: boxLeft, y: boxBottom), tangent2End: CGPoint(x: boxLeft, y: boxTop), radius: botR)
		box.addLine(to: CGPoint(x: boxLeft, y: boxTop + topR))
		box.addArc(tangent1End: CGPoint(x: boxLeft, y: boxTop), tangent2End: CGPoint(x: boxRight, y: boxTop), radius: topR)
		box.closeSubpath()
		ctx.addPath(box)
		ctx.fillPath()

		// Pill handle cutout centered near the top of the box.
		ctx.setBlendMode(.clear)
		let slotRect = CGRect(
			x: rect.midX - s * 0.145,
			y: boxTop + s * 0.095,
			width: s * 0.29,
			height: s * 0.088
		)
		let slotPath = CGPath(
			roundedRect: slotRect,
			cornerWidth: slotRect.height * 0.5,
			cornerHeight: slotRect.height * 0.5,
			transform: nil
		)
		ctx.addPath(slotPath)
		ctx.fillPath()
		ctx.setBlendMode(.normal)

		// Three crisp solid geometric items floating above the box (5-point star, circle, rounded triangle).
		let starCenter = p(0.28, 0.29)
		let starOuterR = s * 0.155
		let starInnerR = s * 0.070
		let starStartAngle: CGFloat = -.pi * 0.5 - 0.18
		let starPath = CGMutablePath()
		for i in 0..<10 {
			let angle = starStartAngle + CGFloat(i) * (.pi / 5.0)
			let radius = (i % 2 == 0) ? starOuterR : starInnerR
			let pt = CGPoint(x: starCenter.x + cos(angle) * radius, y: starCenter.y + sin(angle) * radius)
			if i == 0 {
				starPath.move(to: pt)
			} else {
				starPath.addLine(to: pt)
			}
		}
		starPath.closeSubpath()
		ctx.setLineWidth(max(0.45, s * 0.03))
		ctx.addPath(starPath)
		ctx.drawPath(using: .fillStroke)

		let dotD = s * 0.155
		ctx.fillEllipse(in: CGRect(x: ox + s * 0.55 - dotD * 0.5, y: oy + s * 0.165 - dotD * 0.5, width: dotD, height: dotD))

		let triCenter = p(0.74, 0.30)
		let triR = s * 0.135
		let triAngle: CGFloat = -.pi * 0.5 + 0.18
		let tv0 = CGPoint(x: triCenter.x + cos(triAngle) * triR, y: triCenter.y + sin(triAngle) * triR)
		let tv1 = CGPoint(x: triCenter.x + cos(triAngle + 2.0 * .pi / 3.0) * triR, y: triCenter.y + sin(triAngle + 2.0 * .pi / 3.0) * triR)
		let tv2 = CGPoint(x: triCenter.x + cos(triAngle + 4.0 * .pi / 3.0) * triR, y: triCenter.y + sin(triAngle + 4.0 * .pi / 3.0) * triR)
		let triPath = CGMutablePath()
		triPath.move(to: CGPoint(x: (tv0.x + tv2.x) * 0.5, y: (tv0.y + tv2.y) * 0.5))
		triPath.addArc(tangent1End: tv0, tangent2End: tv1, radius: s * 0.032)
		triPath.addArc(tangent1End: tv1, tangent2End: tv2, radius: s * 0.032)
		triPath.addArc(tangent1End: tv2, tangent2End: tv0, radius: s * 0.032)
		triPath.closeSubpath()
		ctx.addPath(triPath)
		ctx.fillPath()

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}

	var body: some View {
		Canvas { context, canvasSize in
			let resolved = BrowserAppearance.resolveSRGB(NSColor(color))
			context.withCGContext { cgContext in
				Self.draw(in: cgContext, rect: CGRect(origin: .zero, size: canvasSize), fillColor: resolved.cgColor)
			}
		}
		.frame(width: size, height: size)
	}
}

struct ArcProfileSmileyGlyph: View {
	let size: CGFloat
	let color: Color

	var body: some View {
		Canvas { context, canvasSize in
			let s = min(canvasSize.width, canvasSize.height)
			let ox = (canvasSize.width - s) * 0.5
			let oy = (canvasSize.height - s) * 0.5
			let eyeW = max(1.3, s * 0.13)
			let eyeH = max(3.2, s * 0.31)
			let leftEye = CGRect(x: ox + s * 0.27, y: oy + s * 0.18, width: eyeW, height: eyeH)
			let rightEye = CGRect(x: ox + s * 0.73 - eyeW, y: oy + s * 0.18, width: eyeW, height: eyeH)
			context.fill(Path(roundedRect: leftEye, cornerRadius: eyeW * 0.5), with: .color(color))
			context.fill(Path(roundedRect: rightEye, cornerRadius: eyeW * 0.5), with: .color(color))

			var smile = Path()
			smile.move(to: CGPoint(x: ox + s * 0.20, y: oy + s * 0.64))
			smile.addQuadCurve(
				to: CGPoint(x: ox + s * 0.80, y: oy + s * 0.64),
				control: CGPoint(x: ox + s * 0.50, y: oy + s * 0.88)
			)
			context.stroke(
				smile,
				with: .color(color),
				style: StrokeStyle(lineWidth: max(1.3, s * 0.125), lineCap: .round)
			)
		}
		.frame(width: size, height: size)
	}
}
