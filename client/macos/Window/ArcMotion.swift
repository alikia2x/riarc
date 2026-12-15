import AppKit
import QuartzCore
import SwiftUI

enum ArcMotionAnchor: Equatable {
	case topCenter
	case center
	case bottomCenter
	case leadingCenter
	case trailingCenter
	case topLeading

	func normalizedPoint(isGeometryFlipped: Bool) -> CGPoint {
		let topY: CGFloat = isGeometryFlipped ? 0.0 : 1.0
		let bottomY: CGFloat = isGeometryFlipped ? 1.0 : 0.0
		switch self {
		case .topCenter:
			return CGPoint(x: 0.5, y: topY)
		case .center:
			return CGPoint(x: 0.5, y: 0.5)
		case .bottomCenter:
			return CGPoint(x: 0.5, y: bottomY)
		case .leadingCenter:
			return CGPoint(x: 0.0, y: 0.5)
		case .trailingCenter:
			return CGPoint(x: 1.0, y: 0.5)
		case .topLeading:
			return CGPoint(x: 0.0, y: topY)
		}
	}
}

struct ArcSpringSpec: Equatable {
	let stiffness: CGFloat
	let damping: CGFloat
	let mass: CGFloat

	var dampingRatio: CGFloat {
		let denom = 2.0 * sqrt(max(0.0001, stiffness * mass))
		return damping / denom
	}

	static func criticallyDamped(stiffness: CGFloat, mass: CGFloat = 1.0) -> ArcSpringSpec {
		let safeStiffness = max(1.0, stiffness)
		let safeMass = max(0.01, mass)
		let criticalDamping = 2.0 * sqrt(safeStiffness * safeMass)
		return ArcSpringSpec(stiffness: safeStiffness, damping: criticalDamping, mass: safeMass)
	}
}

enum ArcMotion {
	static var reduceMotionOverride: Bool?

	static var shouldReduceMotion: Bool {
		reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
	}

	static let toastPopIn = ArcSpringSpec.criticallyDamped(stiffness: 380)
	static let toastPulse = ArcSpringSpec.criticallyDamped(stiffness: 440)
	static let overlayPopIn = ArcSpringSpec.criticallyDamped(stiffness: 440)
	static let hudPopIn = ArcSpringSpec.criticallyDamped(stiffness: 480)
	static let commandBarPopIn = ArcSpringSpec.criticallyDamped(stiffness: 560)

	static let dismissTimingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.67, 1.0)
	static let fadeInTimingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.0, 0.30, 1.0)

	static func shouldAnimate(window: NSWindow?, animated: Bool = true) -> Bool {
		guard animated, !shouldReduceMotion else { return false }
		return window?.isVisible == true
	}

	/// Computes a transform that scales around a visual anchor point and applies a visual offset
	/// (positive `visualOffset.height` moves visually downward; negative moves visually upward)
	/// without mutating `layer.anchorPoint`.
	static func anchoredTransform(
		bounds: CGRect,
		currentAnchor: CGPoint,
		visualAnchor: ArcMotionAnchor,
		scale: CGFloat,
		visualOffset: CGSize = .zero,
		isGeometryFlipped: Bool = false
	) -> CATransform3D {
		let targetNormalized = visualAnchor.normalizedPoint(isGeometryFlipped: isGeometryFlipped)
		let anchorPointInLayer = CGPoint(
			x: bounds.width * targetNormalized.x,
			y: bounds.height * targetNormalized.y
		)
		return anchoredTransform(
			bounds: bounds,
			currentAnchor: currentAnchor,
			anchorPointInLayer: anchorPointInLayer,
			scale: scale,
			visualOffset: visualOffset,
			isGeometryFlipped: isGeometryFlipped
		)
	}

	static func anchoredTransform(
		bounds: CGRect,
		currentAnchor: CGPoint,
		anchorPointInLayer: CGPoint,
		scale: CGFloat,
		visualOffset: CGSize = .zero,
		isGeometryFlipped: Bool = false
	) -> CATransform3D {
		let currentPoint = CGPoint(
			x: bounds.width * currentAnchor.x,
			y: bounds.height * currentAnchor.y
		)
		let dx = anchorPointInLayer.x - currentPoint.x
		let dy = anchorPointInLayer.y - currentPoint.y
		let tx = visualOffset.width
		// In standard AppKit coordinates (isGeometryFlipped == false), +Y is visually up.
		let ty = isGeometryFlipped ? visualOffset.height : -visualOffset.height

		var transform = CATransform3DIdentity
		transform = CATransform3DTranslate(transform, dx + tx, dy + ty, 0)
		transform = CATransform3DScale(transform, scale, scale, 1)
		transform = CATransform3DTranslate(transform, -dx, -dy, 0)
		return transform
	}

	static func springAnimation(
		keyPath: String,
		spec: ArcSpringSpec,
		fromValue: Any?,
		toValue: Any?,
		initialVelocity: CGFloat = 0
	) -> CASpringAnimation {
		let anim = CASpringAnimation(keyPath: keyPath)
		anim.mass = spec.mass
		anim.stiffness = spec.stiffness
		anim.damping = spec.damping
		anim.initialVelocity = initialVelocity
		anim.fromValue = fromValue
		anim.toValue = toValue
		anim.duration = anim.settlingDuration
		anim.isRemovedOnCompletion = true
		return anim
	}

	static func basicAnimation(
		keyPath: String,
		duration: CFTimeInterval,
		fromValue: Any?,
		toValue: Any?,
		timingFunction: CAMediaTimingFunction = fadeInTimingFunction
	) -> CABasicAnimation {
		let anim = CABasicAnimation(keyPath: keyPath)
		anim.duration = duration
		anim.fromValue = fromValue
		anim.toValue = toValue
		anim.timingFunction = timingFunction
		anim.isRemovedOnCompletion = true
		return anim
	}

	/// Analytic normalized critically damped step response in [0, 1] with zero overshoot.
	static func criticallyDampedProgress(at normalizedTime: CGFloat, omega: CGFloat = 6.5) -> CGFloat {
		let t = min(1.0, max(0.0, normalizedTime))
		if t <= 0 { return 0 }
		if t >= 1 { return 1 }
		let safeOmega = max(1.0, omega)
		let raw = 1.0 - (1.0 + safeOmega * t) * exp(-safeOmega * t)
		let end = 1.0 - (1.0 + safeOmega) * exp(-safeOmega)
		guard end > 0.0001 else { return t }
		return min(1.0, max(0.0, raw / end))
	}

	static func swiftUISpring(response: Double = 0.24, reduceMotion: Bool) -> Animation? {
		guard !reduceMotion && !shouldReduceMotion else { return nil }
		return .spring(response: response, dampingFraction: 1.0, blendDuration: 0)
	}

	static func swiftUIQuickSpring(reduceMotion: Bool) -> Animation? {
		guard !reduceMotion && !shouldReduceMotion else { return nil }
		return .spring(response: 0.18, dampingFraction: 1.0, blendDuration: 0)
	}

	static func swiftUIGlideSpring(reduceMotion: Bool) -> Animation? {
		guard !reduceMotion && !shouldReduceMotion else { return nil }
		return .spring(response: 0.22, dampingFraction: 1.0, blendDuration: 0)
	}

	static func swiftUIDismiss(duration: Double = 0.14, reduceMotion: Bool) -> Animation? {
		guard !reduceMotion && !shouldReduceMotion else { return nil }
		return .easeOut(duration: duration)
	}
}
