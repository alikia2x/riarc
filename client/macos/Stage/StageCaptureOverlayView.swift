import AppKit

final class StageCaptureOverlayView: NSView {
	static let minimumSelectionDimension: CGFloat = 4.0

	private(set) var isActive: Bool = false
	private(set) var dragOrigin: NSPoint?
	private(set) var selectionRect: CGRect?

	var targetViewportViewProvider: (() -> NSView?)?
	var onCommitSelection: ((CGRect) -> Void)?
	var onCancel: (() -> Void)?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		isHidden = true
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override var acceptsFirstResponder: Bool { isActive }

	func activate() {
		isActive = true
		dragOrigin = nil
		selectionRect = nil
		isHidden = false
		window?.invalidateCursorRects(for: self)
		if let window {
			window.makeFirstResponder(self)
		}
		needsDisplay = true
	}

	func deactivate() {
		isActive = false
		dragOrigin = nil
		selectionRect = nil
		isHidden = true
		window?.invalidateCursorRects(for: self)
		if superview != nil {
			removeFromSuperview()
		}
		needsDisplay = true
	}

	func cancelCapture() {
		guard isActive else { return }
		deactivate()
		onCancel?()
	}

	func updateSelection(from start: NSPoint, to current: NSPoint) {
		guard isActive else { return }
		let clampedStart = clampedPoint(start)
		let clampedCurrent = clampedPoint(current)
		dragOrigin = clampedStart
		selectionRect = CGRect(
			x: min(clampedStart.x, clampedCurrent.x),
			y: min(clampedStart.y, clampedCurrent.y),
			width: abs(clampedCurrent.x - clampedStart.x),
			height: abs(clampedCurrent.y - clampedStart.y)
		).integral
		needsDisplay = true
	}

	@discardableResult
	func commitSelection(targetViewportView: NSView? = nil) -> CGRect? {
		guard isActive, let rect = selectionRect else { return nil }
		guard rect.width >= Self.minimumSelectionDimension,
		      rect.height >= Self.minimumSelectionDimension else {
			dragOrigin = nil
			selectionRect = nil
			needsDisplay = true
			return nil
		}
		let topLeftClip = Self.viewportTopLeftClipRect(
			forSelection: rect,
			inOverlay: self,
			targetViewportView: targetViewportView
		)
		deactivate()
		if let topLeftClip {
			onCommitSelection?(topLeftClip)
		}
		return topLeftClip
	}

	static func viewportTopLeftClipRect(
		forSelection selectionInOverlay: CGRect,
		inOverlay overlay: NSView,
		targetViewportView: NSView?
	) -> CGRect? {
		let viewportBounds: CGRect
		let rectInViewport: CGRect
		if let targetViewportView,
		   targetViewportView.window === overlay.window,
		   targetViewportView.bounds.width > 0,
		   targetViewportView.bounds.height > 0 {
			viewportBounds = targetViewportView.bounds
			rectInViewport = targetViewportView.convert(selectionInOverlay, from: overlay)
		} else {
			viewportBounds = overlay.bounds
			rectInViewport = selectionInOverlay
		}

		let clamped = rectInViewport.intersection(viewportBounds)
		guard !clamped.isNull,
		      clamped.width >= minimumSelectionDimension,
		      clamped.height >= minimumSelectionDimension else {
			return nil
		}

		// Convert AppKit bottom-left coordinates into Chromium top-left viewport DIP coordinates.
		let topLeftY = max(0, viewportBounds.height - clamped.maxY)
		return CGRect(
			x: clamped.minX.rounded(),
			y: topLeftY.rounded(),
			width: clamped.width.rounded(),
			height: clamped.height.rounded()
		)
	}

	private func clampedPoint(_ point: NSPoint) -> NSPoint {
		NSPoint(
			x: min(max(bounds.minX, point.x), bounds.maxX),
			y: min(max(bounds.minY, point.y), bounds.maxY)
		)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard isActive, !isHidden else { return nil }
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		return bounds.contains(localPoint) ? self : nil
	}

	override func resetCursorRects() {
		super.resetCursorRects()
		guard isActive else { return }
		addCursorRect(bounds, cursor: .crosshair)
	}

	override func mouseDown(with event: NSEvent) {
		guard isActive else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		updateSelection(from: localPoint, to: localPoint)
	}

	override func mouseDragged(with event: NSEvent) {
		guard isActive, let origin = dragOrigin else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		updateSelection(from: origin, to: localPoint)
	}

	override func mouseUp(with event: NSEvent) {
		guard isActive, let origin = dragOrigin else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		updateSelection(from: origin, to: localPoint)
		_ = commitSelection(targetViewportView: targetViewportViewProvider?())
	}

	override func rightMouseDown(with event: NSEvent) {
		cancelCapture()
	}

	override func keyDown(with event: NSEvent) {
		if event.keyCode == 53 {
			cancelCapture()
			return
		}
		super.keyDown(with: event)
	}

	override func draw(_ dirtyRect: NSRect) {
		guard isActive else { return }
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }

		// Dim backdrop with a clear cutout for the active selection rectangle.
		ctx.saveGState()
		let dimPath = CGMutablePath()
		dimPath.addRect(bounds)
		if let rect = selectionRect, rect.width > 0, rect.height > 0 {
			dimPath.addRect(rect)
		}
		ctx.addPath(dimPath)
		ctx.setFillColor(NSColor.black.withAlphaComponent(0.36).cgColor)
		ctx.fillPath(using: .evenOdd)
		ctx.restoreGState()

		if let rect = selectionRect, rect.width >= 2, rect.height >= 2 {
			drawSelectionChrome(in: ctx, rect: rect)
		} else {
			drawInstructionPill(in: ctx)
		}
	}

	private func drawSelectionChrome(in ctx: CGContext, rect: CGRect) {
		ctx.saveGState()
		let strokeRect = rect.insetBy(dx: 0.5, dy: 0.5)
		ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
		ctx.setLineWidth(1.25)
		ctx.stroke(strokeRect)

		// Subtle outer contrast hairline for visibility on light pages.
		ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor)
		ctx.setLineWidth(0.75)
		ctx.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
		ctx.restoreGState()

		// Live dimension badge near bottom-right of selection
		let badgeText = "\(Int(rect.width.rounded())) \u{00D7} \(Int(rect.height.rounded()))"
		let attrs: [NSAttributedString.Key: Any] = [
			.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
			.foregroundColor: NSColor.white.withAlphaComponent(0.96)
		]
		let textSize = (badgeText as NSString).size(withAttributes: attrs)
		let pillWidth = textSize.width + 14
		let pillHeight = textSize.height + 6
		let pillX = min(max(bounds.minX + 8, rect.maxX - pillWidth), max(bounds.minX + 8, bounds.maxX - pillWidth - 8))
		let belowY = rect.minY - pillHeight - 6
		let pillY = belowY >= bounds.minY + 8 ? belowY : min(bounds.maxY - pillHeight - 8, rect.minY + 8)
		let pillRect = CGRect(x: pillX.rounded(), y: pillY.rounded(), width: pillWidth.rounded(), height: pillHeight.rounded())

		let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
		ctx.saveGState()
		ctx.addPath(pillPath)
		ctx.setFillColor(NSColor(srgbRed: 0.12, green: 0.125, blue: 0.14, alpha: 0.90).cgColor)
		ctx.fillPath()
		ctx.restoreGState()

		let textOrigin = NSPoint(
			x: pillRect.minX + (pillRect.width - textSize.width) / 2.0,
			y: pillRect.minY + (pillRect.height - textSize.height) / 2.0
		)
		(badgeText as NSString).draw(at: textOrigin, withAttributes: attrs)
	}

	private func drawInstructionPill(in ctx: CGContext) {
		let text = "Drag to capture a portion"
		let attrs: [NSAttributedString.Key: Any] = [
			.font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
			.foregroundColor: NSColor.white.withAlphaComponent(0.95)
		]
		let textSize = (text as NSString).size(withAttributes: attrs)
		let pillWidth = textSize.width + 24
		let pillHeight = textSize.height + 12
		let pillRect = CGRect(
			x: ((bounds.width - pillWidth) / 2.0).rounded(),
			y: max(16, bounds.maxY - pillHeight - 18).rounded(),
			width: pillWidth.rounded(),
			height: pillHeight.rounded()
		)
		let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillHeight / 2.0, cornerHeight: pillHeight / 2.0, transform: nil)
		ctx.saveGState()
		ctx.addPath(pillPath)
		ctx.setFillColor(NSColor(srgbRed: 0.13, green: 0.135, blue: 0.15, alpha: 0.92).cgColor)
		ctx.fillPath()
		ctx.addPath(pillPath)
		ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
		ctx.setLineWidth(0.75)
		ctx.strokePath()
		ctx.restoreGState()

		let textOrigin = NSPoint(
			x: pillRect.minX + (pillRect.width - textSize.width) / 2.0,
			y: pillRect.minY + (pillRect.height - textSize.height) / 2.0
		)
		(text as NSString).draw(at: textOrigin, withAttributes: attrs)
	}
}
