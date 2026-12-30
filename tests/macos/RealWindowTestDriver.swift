import AppKit
import QuartzCore

// MARK: - Headless-Safe Offscreen Real NSWindow

/// Real buffered `NSWindow` parked offscreen at `(-20000, -20000)` so UI interaction,
/// layout, CoreAnimation, and pixel rendering tests run through authentic AppKit pipelines
/// under `NSApp.activationPolicy() == .prohibited` with zero desktop flashes or focus theft.
final class OffscreenRealWindow: NSWindow {
	static let offscreenOrigin = NSPoint(x: -20000, y: -20000)

	private var simulatedVisible = false
	private var trackedChildren: [NSWindow] = []

	override var isVisible: Bool { simulatedVisible }
	override var childWindows: [NSWindow]? { trackedChildren }
	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	init(
		size: NSSize,
		styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable],
		backing: NSWindow.BackingStoreType = .buffered
	) {
		super.init(
			contentRect: NSRect(origin: Self.offscreenOrigin, size: size),
			styleMask: styleMask,
			backing: backing,
			defer: false
		)
		isReleasedWhenClosed = false
		animationBehavior = .none
		acceptsMouseMovedEvents = true
		setFrameOrigin(Self.offscreenOrigin)
	}

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
		if !trackedChildren.contains(where: { $0 === childWin }) {
			trackedChildren.append(childWin)
		}
	}

	override func removeChildWindow(_ childWin: NSWindow) {
		trackedChildren.removeAll { $0 === childWin }
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		simulatedVisible = (place != .out)
	}

	override func orderFront(_ sender: Any?) {
		simulatedVisible = true
	}

	override func orderBack(_ sender: Any?) {
		simulatedVisible = true
	}

	override func orderFrontRegardless() {
		simulatedVisible = true
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		simulatedVisible = true
	}

	override func makeKey() {}
	override func makeMain() {}

	override func orderOut(_ sender: Any?) {
		simulatedVisible = false
	}
}

// MARK: - Sampled RGBA & 2D Transform Primitives

struct SampledRGBA: Equatable {
	let r: CGFloat
	let g: CGFloat
	let b: CGFloat
	let a: CGFloat
}

struct DecomposedTransform2D: Equatable {
	let tx: CGFloat
	let ty: CGFloat
	let scaleX: CGFloat
	let scaleY: CGFloat
}

// MARK: - Reusable Real-Window AppKit Test Driver

final class RealWindowTestDriver {
	let window: NSWindow
	private weak var lastHoveredView: NSView?
	private var nextEventNumber: Int = 1

	init(
		size: NSSize = NSSize(width: 960, height: 640),
		styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable],
		visible: Bool = true
	) {
		let win = OffscreenRealWindow(size: size, styleMask: styleMask)
		if visible {
			win.orderFront(nil)
		}
		self.window = win
	}

	init(existingWindow: NSWindow, size: NSSize? = nil) {
		if let size {
			existingWindow.setContentSize(size)
		}
		existingWindow.setFrameOrigin(OffscreenRealWindow.offscreenOrigin)
		existingWindow.acceptsMouseMovedEvents = true
		self.window = existingWindow
	}

	deinit {
		teardown()
	}

	// MARK: - Mounting, Sizing & Display Flushing

	func mount(_ view: NSView) {
		view.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
		window.contentView = view
		flushLayoutAndDisplay()
	}

	func resize(to size: NSSize) {
		window.setContentSize(size)
		window.setFrameOrigin(OffscreenRealWindow.offscreenOrigin)
		if let contentView = window.contentView {
			contentView.frame = NSRect(origin: .zero, size: size)
		}
		flushLayoutAndDisplay()
	}

	func flushLayoutAndDisplay() {
		if let contentView = window.contentView {
			contentView.needsLayout = true
			contentView.layoutSubtreeIfNeeded()
		}
		window.layoutIfNeeded()
		window.displayIfNeeded()
		CATransaction.flush()
	}

	func pumpMainRunLoop(for duration: TimeInterval = 0.01) {
		RunLoop.main.run(until: Date(timeIntervalSinceNow: duration))
	}

	func teardown() {
		lastHoveredView = nil
		window.makeFirstResponder(nil)
		window.contentView = nil
		window.orderOut(nil)
		pumpMainRunLoop(for: 0.002)
	}

	// MARK: - View Hierarchy & Coordinate Conversion

	static func findSubview<T: NSView>(ofType type: T.Type, in root: NSView) -> T? {
		if let match = root as? T { return match }
		for subview in root.subviews {
			if let found = findSubview(ofType: type, in: subview) {
				return found
			}
		}
		return nil
	}

	static func findAllSubviews<T: NSView>(ofType type: T.Type, in root: NSView) -> [T] {
		var matches: [T] = []
		if let match = root as? T {
			matches.append(match)
		}
		for subview in root.subviews {
			matches.append(contentsOf: findAllSubviews(ofType: type, in: subview))
		}
		return matches
	}

	static func findSubview(named className: String, in root: NSView) -> NSView? {
		if String(describing: type(of: root)) == className {
			return root
		}
		for subview in root.subviews {
			if let found = findSubview(named: className, in: subview) {
				return found
			}
		}
		return nil
	}

	func windowPoint(from localPoint: NSPoint, in view: NSView) -> NSPoint {
		view.convert(localPoint, to: nil)
	}

	func windowRect(of view: NSView) -> NSRect {
		view.convert(view.bounds, to: nil)
	}

	func hitTest(windowPoint: NSPoint) -> NSView? {
		guard let contentView = window.contentView else { return nil }
		let inContent = contentView.convert(windowPoint, from: nil)
		return contentView.hitTest(inContent)
	}

	// MARK: - Real NSEvent Synthesis & Hit-Tested Dispatch

	func makeMouseEvent(
		type: NSEvent.EventType,
		windowPoint: NSPoint,
		clickCount: Int = 1,
		modifiers: NSEvent.ModifierFlags = [],
		buttonNumber: Int = 0
	) -> NSEvent {
		let eventNumber = nextEventNumber
		nextEventNumber += 1
		if type == .mouseEntered || type == .mouseExited {
			guard let enterExit = NSEvent.enterExitEvent(
				with: type,
				location: windowPoint,
				modifierFlags: modifiers,
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: eventNumber,
				trackingNumber: 0,
				userData: nil
			) else {
				fatalError("Failed to synthesize enterExit NSEvent of type \(type)")
			}
			return enterExit
		}
		let pressure: Float = (type == .leftMouseDown || type == .leftMouseDragged || type == .rightMouseDown || type == .otherMouseDown) ? 1.0 : 0.0
		if type == .otherMouseDown || type == .otherMouseUp || type == .otherMouseDragged {
			guard let cgEvent = CGEvent(
				mouseEventSource: nil,
				mouseType: type == .otherMouseDown ? .otherMouseDown : (type == .otherMouseUp ? .otherMouseUp : .otherMouseDragged),
				mouseCursorPosition: CGPoint(x: windowPoint.x, y: windowPoint.y),
				mouseButton: CGMouseButton(rawValue: UInt32(buttonNumber)) ?? .center
			) else {
				fatalError("Failed to synthesize CGEvent for otherMouse event")
			}
			cgEvent.setIntegerValueField(.mouseEventButtonNumber, value: Int64(buttonNumber))
			cgEvent.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
			guard let base = NSEvent(cgEvent: cgEvent) else {
				fatalError("Failed to bridge otherMouse CGEvent to NSEvent")
			}
			// Re-create with exact windowNumber and windowPoint when buttonNumber == 2 via mouseEvent fallback if needed.
			if let matched = NSEvent.mouseEvent(
				with: type,
				location: windowPoint,
				modifierFlags: modifiers,
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: eventNumber,
				clickCount: clickCount,
				pressure: pressure
			) {
				if matched.buttonNumber == buttonNumber {
					return matched
				}
			}
			return base
		}
		guard let event = NSEvent.mouseEvent(
			with: type,
			location: windowPoint,
			modifierFlags: modifiers,
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: eventNumber,
			clickCount: clickCount,
			pressure: pressure
		) else {
			fatalError("Failed to synthesize NSEvent of type \(type)")
		}
		return event
	}

	func makeKeyEvent(
		keyCode: UInt16,
		characters: String,
		charactersIgnoringModifiers: String? = nil,
		modifiers: NSEvent.ModifierFlags = [],
		isARepeat: Bool = false
	) -> NSEvent {
		guard let event = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
			isARepeat: isARepeat,
			keyCode: keyCode
		) else {
			fatalError("Failed to synthesize keyDown NSEvent for keyCode \(keyCode)")
		}
		return event
	}

	func makeScrollWheelEvent(
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase = [],
		timestamp: TimeInterval,
		isContinuous: Bool = true
	) -> NSEvent {
		let cgScrollPhase: Int64
		switch phase {
		case .began: cgScrollPhase = 1
		case .changed: cgScrollPhase = 2
		case .ended: cgScrollPhase = 4
		case .cancelled: cgScrollPhase = 8
		case .mayBegin: cgScrollPhase = 128
		default: cgScrollPhase = 0
		}
		let cgMomentumPhase: Int64
		switch momentumPhase {
		case .began: cgMomentumPhase = 1
		case .changed: cgMomentumPhase = 2
		case .ended, .cancelled: cgMomentumPhase = 3
		default: cgMomentumPhase = 0
		}
		guard let cgEvent = CGEvent(
			scrollWheelEvent2Source: nil,
			units: .pixel,
			wheelCount: 2,
			wheel1: Int32(deltaY.rounded()),
			wheel2: Int32(deltaX.rounded()),
			wheel3: 0
		) else {
			fatalError("Failed to synthesize CGEvent scrollWheel")
		}
		cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: isContinuous ? 1 : 0)
		cgEvent.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(deltaY))
		cgEvent.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(deltaX))
		cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: cgScrollPhase)
		cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: cgMomentumPhase)
		cgEvent.timestamp = UInt64(max(0, timestamp) * 1_000_000_000)
		guard let event = NSEvent(cgEvent: cgEvent) else {
			fatalError("Failed to bridge CGEvent scrollWheel to NSEvent")
		}
		precondition(
			event.phase == phase
				&& event.hasPreciseScrollingDeltas == isContinuous
				&& abs(event.scrollingDeltaX - deltaX) <= 1.0,
			"Synthesized scrollWheel NSEvent mismatch: phase=\(event.phase.rawValue) (expected \(phase.rawValue)), dx=\(event.scrollingDeltaX) (expected \(deltaX)), precise=\(event.hasPreciseScrollingDeltas)"
		)
		return event
	}

	@discardableResult
	func moveMouse(toWindowPoint windowPoint: NSPoint, modifiers: NSEvent.ModifierFlags = []) -> NSView? {
		let hit = hitTest(windowPoint: windowPoint)
		if let prev = lastHoveredView, prev !== hit {
			let exitEvent = makeMouseEvent(type: .mouseExited, windowPoint: windowPoint, clickCount: 0, modifiers: modifiers)
			prev.mouseExited(with: exitEvent)
		}
		if let hit {
			if lastHoveredView !== hit {
				let enterEvent = makeMouseEvent(type: .mouseEntered, windowPoint: windowPoint, clickCount: 0, modifiers: modifiers)
				hit.mouseEntered(with: enterEvent)
			}
			let moveEvent = makeMouseEvent(type: .mouseMoved, windowPoint: windowPoint, clickCount: 0, modifiers: modifiers)
			hit.mouseMoved(with: moveEvent)
		}
		lastHoveredView = hit
		return hit
	}

	func exitMouse(atWindowPoint windowPoint: NSPoint = NSPoint(x: -100, y: -100)) {
		if let prev = lastHoveredView {
			let exitEvent = makeMouseEvent(type: .mouseExited, windowPoint: windowPoint, clickCount: 0)
			prev.mouseExited(with: exitEvent)
			lastHoveredView = nil
		}
	}

	/// Routes a synthesized left-click through real `NSWindow` hit-testing.
	/// Avoids entering modal `NSButton` tracking loops in headless mode while still returning
	/// the exact hit-tested `NSView` so callers can assert button hits vs background hits.
	@discardableResult
	func click(
		atWindowPoint windowPoint: NSPoint,
		clickCount: Int = 1,
		modifiers: NSEvent.ModifierFlags = []
	) -> NSView? {
		let hit = hitTest(windowPoint: windowPoint)
		guard let hit else { return nil }
		if hit is NSButton {
			return hit
		}
		let down = makeMouseEvent(type: .leftMouseDown, windowPoint: windowPoint, clickCount: clickCount, modifiers: modifiers)
		let up = makeMouseEvent(type: .leftMouseUp, windowPoint: windowPoint, clickCount: clickCount, modifiers: modifiers)
		hit.mouseDown(with: down)
		hit.mouseUp(with: up)
		return hit
	}

	@discardableResult
	func drag(
		fromWindowPoint start: NSPoint,
		toWindowPoint end: NSPoint,
		steps: Int = 12,
		modifiers: NSEvent.ModifierFlags = []
	) -> NSView? {
		let hit = hitTest(windowPoint: start)
		guard let hit else { return nil }
		let down = makeMouseEvent(type: .leftMouseDown, windowPoint: start, clickCount: 1, modifiers: modifiers)
		hit.mouseDown(with: down)
		let clampedSteps = max(1, steps)
		for step in 1...clampedSteps {
			let fraction = CGFloat(step) / CGFloat(clampedSteps)
			let pt = NSPoint(
				x: start.x + (end.x - start.x) * fraction,
				y: start.y + (end.y - start.y) * fraction
			)
			let dragged = makeMouseEvent(type: .leftMouseDragged, windowPoint: pt, clickCount: 1, modifiers: modifiers)
			hit.mouseDragged(with: dragged)
		}
		let up = makeMouseEvent(type: .leftMouseUp, windowPoint: end, clickCount: 1, modifiers: modifiers)
		hit.mouseUp(with: up)
		return hit
	}

	@discardableResult
	func middleClick(
		atWindowPoint windowPoint: NSPoint,
		modifiers: NSEvent.ModifierFlags = []
	) -> NSView? {
		let hit = hitTest(windowPoint: windowPoint)
		guard let hit else { return nil }
		let down = makeMouseEvent(type: .otherMouseDown, windowPoint: windowPoint, clickCount: 1, modifiers: modifiers, buttonNumber: 2)
		let up = makeMouseEvent(type: .otherMouseUp, windowPoint: windowPoint, clickCount: 1, modifiers: modifiers, buttonNumber: 2)
		hit.otherMouseDown(with: down)
		hit.otherMouseUp(with: up)
		return hit
	}

	// MARK: - CoreAnimation Timing & Presentation-Geometry Sampling

	static func evaluateTimingFunction(_ timingFunction: CAMediaTimingFunction?, linearProgress: Double) -> Double {
		let t = min(1.0, max(0.0, linearProgress))
		guard t > 0.0, t < 1.0 else { return t }
		guard let timingFunction else { return t }

		var p1: [Float] = [0, 0]
		var p2: [Float] = [0, 0]
		timingFunction.getControlPoint(at: 1, values: &p1)
		timingFunction.getControlPoint(at: 2, values: &p2)
		let cx1 = Double(p1[0]), cy1 = Double(p1[1])
		let cx2 = Double(p2[0]), cy2 = Double(p2[1])

		func sampleX(_ u: Double) -> Double {
			let inv = 1.0 - u
			return 3.0 * inv * inv * u * cx1 + 3.0 * inv * u * u * cx2 + u * u * u
		}
		func sampleY(_ u: Double) -> Double {
			let inv = 1.0 - u
			return 3.0 * inv * inv * u * cy1 + 3.0 * inv * u * u * cy2 + u * u * u
		}

		// Solve sampleX(u) == t via binary search (strictly monotonic for CSS/CA cubic-bezier curves).
		var lo = 0.0
		var hi = 1.0
		for _ in 0..<28 {
			let mid = (lo + hi) * 0.5
			if sampleX(mid) < t {
				lo = mid
			} else {
				hi = mid
			}
		}
		return sampleY((lo + hi) * 0.5)
	}

	static func activeBasicAnimation(on layer: CALayer, keyPath: String) -> CABasicAnimation? {
		guard let keys = layer.animationKeys() else { return nil }
		for key in keys {
			if let anim = layer.animation(forKey: key) as? CABasicAnimation,
			   anim.keyPath == keyPath {
				return anim
			}
		}
		return nil
	}

	static func evaluateScalarAnimation(
		on layer: CALayer,
		keyPath: String,
		at elapsed: TimeInterval,
		modelValue: CGFloat
	) -> CGFloat {
		guard let anim = activeBasicAnimation(on: layer, keyPath: keyPath) else {
			return modelValue
		}
		let duration = max(0.0001, anim.duration)
		let rawProgress = min(1.0, max(0.0, elapsed / duration))
		let eased = CGFloat(evaluateTimingFunction(anim.timingFunction, linearProgress: rawProgress))
		let fromVal = (anim.fromValue as? NSNumber).map { CGFloat($0.doubleValue) } ?? modelValue
		let toVal = (anim.toValue as? NSNumber).map { CGFloat($0.doubleValue) } ?? modelValue
		return fromVal + (toVal - fromVal) * eased
	}

	static func evaluateTransformAnimation(
		on layer: CALayer,
		at elapsed: TimeInterval
	) -> CATransform3D {
		if let anim = activeBasicAnimation(on: layer, keyPath: "transform") {
			let duration = max(0.0001, anim.duration)
			let rawProgress = min(1.0, max(0.0, elapsed / duration))
			let eased = CGFloat(evaluateTimingFunction(anim.timingFunction, linearProgress: rawProgress))
			let fromT = (anim.fromValue as? NSValue)?.caTransform3DValue ?? layer.transform
			let toT = (anim.toValue as? NSValue)?.caTransform3DValue ?? layer.transform
			return interpolateTransform(from: fromT, to: toT, progress: eased)
		}

		var result = layer.transform
		if activeBasicAnimation(on: layer, keyPath: "transform.translation.x") != nil {
			result.m41 = evaluateScalarAnimation(on: layer, keyPath: "transform.translation.x", at: elapsed, modelValue: result.m41)
		}
		if activeBasicAnimation(on: layer, keyPath: "transform.translation.y") != nil {
			result.m42 = evaluateScalarAnimation(on: layer, keyPath: "transform.translation.y", at: elapsed, modelValue: result.m42)
		}
		return result
	}

	static func interpolateTransform(from a: CATransform3D, to b: CATransform3D, progress t: CGFloat) -> CATransform3D {
		func lerp(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
		return CATransform3D(
			m11: lerp(a.m11, b.m11), m12: lerp(a.m12, b.m12), m13: lerp(a.m13, b.m13), m14: lerp(a.m14, b.m14),
			m21: lerp(a.m21, b.m21), m22: lerp(a.m22, b.m22), m23: lerp(a.m23, b.m23), m24: lerp(a.m24, b.m24),
			m31: lerp(a.m31, b.m31), m32: lerp(a.m32, b.m32), m33: lerp(a.m33, b.m33), m34: lerp(a.m34, b.m34),
			m41: lerp(a.m41, b.m41), m42: lerp(a.m42, b.m42), m43: lerp(a.m43, b.m43), m44: lerp(a.m44, b.m44)
		)
	}

	static func decomposeTransform2D(_ t: CATransform3D) -> DecomposedTransform2D {
		DecomposedTransform2D(
			tx: t.m41,
			ty: t.m42,
			scaleX: hypot(t.m11, t.m12),
			scaleY: hypot(t.m21, t.m22)
		)
	}

	static func hasAnyActiveAnimation(in rootView: NSView) -> Bool {
		func checkLayer(_ layer: CALayer?) -> Bool {
			guard let layer else { return false }
			if let keys = layer.animationKeys(), !keys.isEmpty {
				return true
			}
			if checkLayer(layer.mask) {
				return true
			}
			for sub in layer.sublayers ?? [] {
				if checkLayer(sub) { return true }
			}
			return false
		}
		if checkLayer(rootView.layer) {
			return true
		}
		for subview in rootView.subviews {
			if hasAnyActiveAnimation(in: subview) {
				return true
			}
		}
		return false
	}

	// MARK: - Real Rendered Frame Capture & Pixel/Alpha Inspection

	/// Renders a real `NSView` via AppKit `cacheDisplay(in:to:)` into a Retina RGBA `NSBitmapImageRep`
	/// normalized so visual top is bitmap row `y = 0`.
	static func captureDisplayBitmap(of view: NSView, scale: CGFloat = 2.0) -> NSBitmapImageRep {
		view.layoutSubtreeIfNeeded()
		let bounds = view.bounds
		let pxW = max(1, Int((bounds.width * scale).rounded()))
		let pxH = max(1, Int((bounds.height * scale).rounded()))
		guard let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: pxW,
			pixelsHigh: pxH,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 32
		) else {
			fatalError("Failed to allocate NSBitmapImageRep (\(pxW)x\(pxH))")
		}
		rep.size = bounds.size
		view.cacheDisplay(in: bounds, to: rep)
		return rep
	}

	/// Samples the CoreAnimation layer tree at exact `elapsed` seconds (evaluating every active
	/// `CABasicAnimation` on transforms, opacities, and clip-mask bounds) and renders the real
	/// composited frame into a 2x RGBA `NSBitmapImageRep` without mutating or cancelling animations.
	static func captureAnimatedLayerBitmap(
		of view: NSView,
		at elapsed: TimeInterval,
		scale: CGFloat = 2.0
	) -> NSBitmapImageRep {
		view.wantsLayer = true
		view.layoutSubtreeIfNeeded()
		guard let rootLayer = view.layer else {
			return captureDisplayBitmap(of: view, scale: scale)
		}

		struct SavedLayerState {
			let layer: CALayer
			let opacity: Float
			let transform: CATransform3D
			let bounds: CGRect
		}

		var saved: [SavedLayerState] = []
		func collectAndApply(_ layer: CALayer) {
			let hasAnim = !(layer.animationKeys() ?? []).isEmpty
			if hasAnim {
				saved.append(SavedLayerState(
					layer: layer,
					opacity: layer.opacity,
					transform: layer.transform,
					bounds: layer.bounds
				))
				let sampledOpacity = evaluateScalarAnimation(
					on: layer,
					keyPath: "opacity",
					at: elapsed,
					modelValue: CGFloat(layer.opacity)
				)
				let sampledTransform = evaluateTransformAnimation(on: layer, at: elapsed)
				var sampledBounds = layer.bounds
				if activeBasicAnimation(on: layer, keyPath: "bounds.size.height") != nil {
					sampledBounds.size.height = evaluateScalarAnimation(
						on: layer,
						keyPath: "bounds.size.height",
						at: elapsed,
						modelValue: layer.bounds.size.height
					)
				}
				layer.opacity = Float(min(1.0, max(0.0, sampledOpacity)))
				layer.transform = sampledTransform
				layer.bounds = sampledBounds
			}
			if let mask = layer.mask {
				collectAndApply(mask)
			}
			for sub in layer.sublayers ?? [] {
				collectAndApply(sub)
			}
		}

		let bounds = view.bounds
		let pxW = max(1, Int((bounds.width * scale).rounded()))
		let pxH = max(1, Int((bounds.height * scale).rounded()))
		guard let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: pxW,
			pixelsHigh: pxH,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 32
		) else {
			fatalError("Failed to allocate animated NSBitmapImageRep (\(pxW)x\(pxH))")
		}
		rep.size = bounds.size

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		collectAndApply(rootLayer)
		CATransaction.commit()

		let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
		if let bitmapData = rep.bitmapData,
		   let cgCtx = CGContext(
			data: bitmapData,
			width: pxW,
			height: pxH,
			bitsPerComponent: 8,
			bytesPerRow: rep.bytesPerRow,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: bitmapInfo.rawValue
		   ) {
			cgCtx.saveGState()
			cgCtx.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
			if view.isFlipped {
				cgCtx.translateBy(x: 0, y: CGFloat(pxH))
				cgCtx.scaleBy(x: scale, y: -scale)
			} else {
				cgCtx.scaleBy(x: scale, y: scale)
			}
			rootLayer.render(in: cgCtx)
			cgCtx.restoreGState()
		}

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for entry in saved {
			entry.layer.opacity = entry.opacity
			entry.layer.transform = entry.transform
			entry.layer.bounds = entry.bounds
		}
		CATransaction.commit()

		return rep
	}

	static func samplePixel(
		in rep: NSBitmapImageRep,
		at pointInView: NSPoint,
		viewBounds: NSRect,
		isFlipped: Bool
	) -> SampledRGBA {
		let scaleX = CGFloat(rep.pixelsWide) / max(1, viewBounds.width)
		let scaleY = CGFloat(rep.pixelsHigh) / max(1, viewBounds.height)
		let px = max(0, min(rep.pixelsWide - 1, Int(((pointInView.x - viewBounds.minX) * scaleX).rounded())))
		let visualY = isFlipped ? (pointInView.y - viewBounds.minY) : (viewBounds.maxY - pointInView.y)
		let py = max(0, min(rep.pixelsHigh - 1, Int((visualY * scaleY).rounded())))
		guard let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else {
			return SampledRGBA(r: 0, g: 0, b: 0, a: 0)
		}
		return SampledRGBA(
			r: color.redComponent,
			g: color.greenComponent,
			b: color.blueComponent,
			a: color.alphaComponent
		)
	}

	static func maxAlpha(
		in rep: NSBitmapImageRep,
		rectInView: NSRect,
		viewBounds: NSRect,
		isFlipped: Bool,
		step: Int = 2
	) -> CGFloat {
		let clamped = rectInView.intersection(viewBounds)
		guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return 0 }
		let scaleX = CGFloat(rep.pixelsWide) / max(1, viewBounds.width)
		let scaleY = CGFloat(rep.pixelsHigh) / max(1, viewBounds.height)
		let minX = max(0, min(rep.pixelsWide - 1, Int(((clamped.minX - viewBounds.minX) * scaleX).rounded(.down))))
		let maxX = max(minX, min(rep.pixelsWide - 1, Int(((clamped.maxX - viewBounds.minX) * scaleX).rounded(.up))))
		let topVisualY = isFlipped ? (clamped.minY - viewBounds.minY) : (viewBounds.maxY - clamped.maxY)
		let botVisualY = isFlipped ? (clamped.maxY - viewBounds.minY) : (viewBounds.maxY - clamped.minY)
		let minY = max(0, min(rep.pixelsHigh - 1, Int((topVisualY * scaleY).rounded(.down))))
		let maxY = max(minY, min(rep.pixelsHigh - 1, Int((botVisualY * scaleY).rounded(.up))))

		var best: CGFloat = 0
		var y = minY
		while y <= maxY {
			var x = minX
			while x <= maxX {
				if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
					best = max(best, c.alphaComponent)
				}
				x += max(1, step)
			}
			y += max(1, step)
		}
		return best
	}

	static func averageAlpha(
		in rep: NSBitmapImageRep,
		rectInView: NSRect,
		viewBounds: NSRect,
		isFlipped: Bool,
		step: Int = 2
	) -> CGFloat {
		let clamped = rectInView.intersection(viewBounds)
		guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return 0 }
		let scaleX = CGFloat(rep.pixelsWide) / max(1, viewBounds.width)
		let scaleY = CGFloat(rep.pixelsHigh) / max(1, viewBounds.height)
		let minX = max(0, min(rep.pixelsWide - 1, Int(((clamped.minX - viewBounds.minX) * scaleX).rounded(.down))))
		let maxX = max(minX, min(rep.pixelsWide - 1, Int(((clamped.maxX - viewBounds.minX) * scaleX).rounded(.up))))
		let topVisualY = isFlipped ? (clamped.minY - viewBounds.minY) : (viewBounds.maxY - clamped.maxY)
		let botVisualY = isFlipped ? (clamped.maxY - viewBounds.minY) : (viewBounds.maxY - clamped.minY)
		let minY = max(0, min(rep.pixelsHigh - 1, Int((topVisualY * scaleY).rounded(.down))))
		let maxY = max(minY, min(rep.pixelsHigh - 1, Int((botVisualY * scaleY).rounded(.up))))

		var total: CGFloat = 0
		var count = 0
		var y = minY
		while y <= maxY {
			var x = minX
			while x <= maxX {
				if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
					total += c.alphaComponent
					count += 1
				}
				x += max(1, step)
			}
			y += max(1, step)
		}
		return count > 0 ? (total / CGFloat(count)) : 0
	}

	static func pixelDiffFraction(
		between a: NSBitmapImageRep,
		and b: NSBitmapImageRep,
		rectInView: NSRect,
		viewBounds: NSRect,
		isFlipped: Bool,
		channelThreshold: CGFloat = 0.03,
		step: Int = 2
	) -> CGFloat {
		precondition(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh, "Bitmap dimensions must match")
		let clamped = rectInView.intersection(viewBounds)
		guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return 0 }
		let scaleX = CGFloat(a.pixelsWide) / max(1, viewBounds.width)
		let scaleY = CGFloat(a.pixelsHigh) / max(1, viewBounds.height)
		let minX = max(0, min(a.pixelsWide - 1, Int(((clamped.minX - viewBounds.minX) * scaleX).rounded(.down))))
		let maxX = max(minX, min(a.pixelsWide - 1, Int(((clamped.maxX - viewBounds.minX) * scaleX).rounded(.up))))
		let topVisualY = isFlipped ? (clamped.minY - viewBounds.minY) : (viewBounds.maxY - clamped.maxY)
		let botVisualY = isFlipped ? (clamped.maxY - viewBounds.minY) : (viewBounds.maxY - clamped.minY)
		let minY = max(0, min(a.pixelsHigh - 1, Int((topVisualY * scaleY).rounded(.down))))
		let maxY = max(minY, min(a.pixelsHigh - 1, Int((botVisualY * scaleY).rounded(.up))))

		var diffCount = 0
		var totalCount = 0
		var y = minY
		while y <= maxY {
			var x = minX
			while x <= maxX {
				if let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
				   let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
					let delta = max(
						abs(ca.redComponent - cb.redComponent),
						max(
							abs(ca.greenComponent - cb.greenComponent),
							max(abs(ca.blueComponent - cb.blueComponent), abs(ca.alphaComponent - cb.alphaComponent))
						)
					)
					if delta > channelThreshold {
						diffCount += 1
					}
					totalCount += 1
				}
				x += max(1, step)
			}
			y += max(1, step)
		}
		return totalCount > 0 ? (CGFloat(diffCount) / CGFloat(totalCount)) : 0
	}
}
