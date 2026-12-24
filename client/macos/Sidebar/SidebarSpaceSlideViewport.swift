import AppKit
import QuartzCore

enum SpaceSwipeAxisLock: Equatable {
	case undecided
	case horizontal
	case vertical
}

enum SpaceSwipePhaseOutput: Equatable {
	case ignored
	case consumedIdle
	case tracking(offsetX: CGFloat)
	case snapBack(fromOffsetX: CGFloat, velocityX: CGFloat)
	case commit(direction: SpaceSwipeDirection, fromOffsetX: CGFloat, velocityX: CGFloat)
}

struct InteractiveSpaceSwipeController {
	let axisLockDistance: CGFloat
	let horizontalDominanceRatio: CGFloat
	let commitDistanceFraction: CGFloat
	let commitVelocityThreshold: CGFloat
	let minimumFlickDistance: CGFloat
	let minimumSwipeCooldown: TimeInterval

	private(set) var axisLock: SpaceSwipeAxisLock = .undecided
	private(set) var rawTranslationX: CGFloat = 0
	private(set) var liveOffsetX: CGFloat = 0
	private(set) var velocityX: CGFloat = 0
	private var accumulatedX: CGFloat = 0
	private var accumulatedY: CGFloat = 0
	private var lastEventTimestamp: TimeInterval?
	private var lastCommitTimestamp: TimeInterval?
	private var consumingResidualMomentum = false
	private var gestureActive = false

	init(
		axisLockDistance: CGFloat = 4.0,
		horizontalDominanceRatio: CGFloat = 1.35,
		commitDistanceFraction: CGFloat = 0.28,
		commitVelocityThreshold: CGFloat = 320.0,
		minimumFlickDistance: CGFloat = 14.0,
		minimumSwipeCooldown: TimeInterval = 0.16
	) {
		self.axisLockDistance = axisLockDistance
		self.horizontalDominanceRatio = horizontalDominanceRatio
		self.commitDistanceFraction = commitDistanceFraction
		self.commitVelocityThreshold = commitVelocityThreshold
		self.minimumFlickDistance = minimumFlickDistance
		self.minimumSwipeCooldown = minimumSwipeCooldown
	}

	var isTrackingHorizontal: Bool {
		gestureActive && axisLock == .horizontal
	}

	mutating func process(
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase,
		timestamp: TimeInterval,
		viewportWidth: CGFloat,
		canSwipePrevious: Bool,
		canSwipeNext: Bool
	) -> SpaceSwipePhaseOutput {
		let safeWidth = max(1, viewportWidth)

		// Momentum events follow finger lift; never start or advance a live drag from momentum,
		// and swallow trailing momentum from a horizontal swipe so it cannot scroll tabs or double-trigger.
		if !momentumPhase.isEmpty {
			let shouldConsume = consumingResidualMomentum
			if momentumPhase == .ended || momentumPhase == .cancelled {
				consumingResidualMomentum = false
			}
			return shouldConsume ? .consumedIdle : .ignored
		}

		if phase == .mayBegin || phase == .began {
			consumingResidualMomentum = false
			beginGesture(timestamp: timestamp)
			if deltaX == 0 && deltaY == 0 {
				return .ignored
			}
		}

		if phase == .cancelled {
			let wasHorizontal = (axisLock == .horizontal)
			let currentOffset = liveOffsetX
			let currentVelocity = velocityX
			endGesture(consumeMomentum: wasHorizontal)
			if wasHorizontal && abs(currentOffset) > 0.5 {
				return .snapBack(fromOffsetX: currentOffset, velocityX: currentVelocity)
			}
			return wasHorizontal ? .consumedIdle : .ignored
		}

		if phase == .ended {
			let wasHorizontal = (axisLock == .horizontal)
			let currentRaw = rawTranslationX
			let currentOffset = liveOffsetX
			let currentVelocity = velocityX
			endGesture(consumeMomentum: wasHorizontal)
			guard wasHorizontal else { return .ignored }

			let decision = evaluateRelease(
				rawTranslationX: currentRaw,
				velocityX: currentVelocity,
				viewportWidth: safeWidth,
				canSwipePrevious: canSwipePrevious,
				canSwipeNext: canSwipeNext,
				timestamp: timestamp
			)
			if let direction = decision {
				lastCommitTimestamp = timestamp
				return .commit(direction: direction, fromOffsetX: currentOffset, velocityX: currentVelocity)
			}
			if abs(currentOffset) > 0.5 {
				return .snapBack(fromOffsetX: currentOffset, velocityX: currentVelocity)
			}
			return .consumedIdle
		}

		// Ignore phase-less scroll events (e.g. non-trackpad synthetic ticks) unless already in a gesture.
		if !gestureActive {
			guard phase == .changed else { return .ignored }
			consumingResidualMomentum = false
			beginGesture(timestamp: timestamp)
		}

		if axisLock == .vertical {
			return .ignored
		}

		if axisLock == .undecided {
			accumulatedX += deltaX
			accumulatedY += deltaY
			let absX = abs(accumulatedX)
			let absY = abs(accumulatedY)
			let distance = hypot(absX, absY)
			guard distance >= axisLockDistance else {
				return .ignored
			}
			if absX > absY * horizontalDominanceRatio {
				axisLock = .horizontal
				rawTranslationX = accumulatedX
				updateVelocity(deltaX: accumulatedX, timestamp: timestamp)
				liveOffsetX = Self.resolvedDisplayOffset(
					for: rawTranslationX,
					viewportWidth: safeWidth,
					canSwipePrevious: canSwipePrevious,
					canSwipeNext: canSwipeNext
				)
				return .tracking(offsetX: liveOffsetX)
			} else {
				axisLock = .vertical
				return .ignored
			}
		}

		// Already locked horizontally: accumulate live translation and update smoothed velocity.
		rawTranslationX += deltaX
		updateVelocity(deltaX: deltaX, timestamp: timestamp)
		liveOffsetX = Self.resolvedDisplayOffset(
			for: rawTranslationX,
			viewportWidth: safeWidth,
			canSwipePrevious: canSwipePrevious,
			canSwipeNext: canSwipeNext
		)
		return .tracking(offsetX: liveOffsetX)
	}

	mutating func reset() {
		endGesture(consumeMomentum: false)
		consumingResidualMomentum = false
		lastCommitTimestamp = nil
	}

	private mutating func beginGesture(timestamp: TimeInterval) {
		gestureActive = true
		axisLock = .undecided
		rawTranslationX = 0
		liveOffsetX = 0
		velocityX = 0
		accumulatedX = 0
		accumulatedY = 0
		lastEventTimestamp = timestamp
	}

	private mutating func endGesture(consumeMomentum: Bool) {
		gestureActive = false
		axisLock = .undecided
		rawTranslationX = 0
		liveOffsetX = 0
		velocityX = 0
		accumulatedX = 0
		accumulatedY = 0
		lastEventTimestamp = nil
		consumingResidualMomentum = consumeMomentum
	}

	private mutating func updateVelocity(deltaX: CGFloat, timestamp: TimeInterval) {
		defer { lastEventTimestamp = timestamp }
		guard let prev = lastEventTimestamp else { return }
		let dt = timestamp - prev
		guard dt > 0.001 && dt < 0.25 else { return }
		let instantaneous = deltaX / CGFloat(dt)
		if velocityX == 0 {
			velocityX = instantaneous
		} else {
			velocityX = velocityX * 0.65 + instantaneous * 0.35
		}
	}

	private func evaluateRelease(
		rawTranslationX: CGFloat,
		velocityX: CGFloat,
		viewportWidth: CGFloat,
		canSwipePrevious: Bool,
		canSwipeNext: Bool,
		timestamp: TimeInterval
	) -> SpaceSwipeDirection? {
		if let lastCommitTimestamp, timestamp - lastCommitTimestamp < minimumSwipeCooldown {
			return nil
		}
		let absDistance = abs(rawTranslationX)
		guard absDistance > 0.5 else { return nil }
		let direction: SpaceSwipeDirection = rawTranslationX < 0 ? .next : .previous
		let canCommitInDirection = (direction == .next) ? canSwipeNext : canSwipePrevious
		guard canCommitInDirection else { return nil }

		let distanceThreshold = viewportWidth * commitDistanceFraction
		if absDistance >= distanceThreshold {
			return direction
		}

		let sameDirectionVelocity = (rawTranslationX * velocityX) > 0
		if sameDirectionVelocity
			&& abs(velocityX) >= commitVelocityThreshold
			&& absDistance >= minimumFlickDistance {
			return direction
		}
		return nil
	}

	static func resolvedDisplayOffset(
		for rawOffset: CGFloat,
		viewportWidth: CGFloat,
		canSwipePrevious: Bool,
		canSwipeNext: Bool
	) -> CGFloat {
		let safeWidth = max(1, viewportWidth)
		if rawOffset > 0 {
			if canSwipePrevious {
				return min(safeWidth, rawOffset)
			}
			return SidebarSpaceSlideViewport.rubberBandOffset(for: rawOffset, dimension: safeWidth)
		} else if rawOffset < 0 {
			if canSwipeNext {
				return max(-safeWidth, rawOffset)
			}
			return SidebarSpaceSlideViewport.rubberBandOffset(for: rawOffset, dimension: safeWidth)
		}
		return 0
	}
}

extension SidebarSpaceSlideViewport {
	static let rubberBandCoefficient: CGFloat = 0.55
	static let rubberBandMaxFraction: CGFloat = 0.35
	static let snapSpringStiffness: CGFloat = 380.0

	/// Classic Apple asymptotic rubber-band resistance for first/last Space edge drag.
	static func rubberBandOffset(for rawOffset: CGFloat, dimension: CGFloat) -> CGFloat {
		let safeDim = max(1, dimension)
		let absOffset = abs(rawOffset)
		guard absOffset > 0 else { return 0 }
		let maxTravel = safeDim * rubberBandMaxFraction
		let damped = (1.0 - (1.0 / ((absOffset * rubberBandCoefficient / safeDim) + 1.0))) * maxTravel
		return rawOffset < 0 ? -damped : damped
	}

	/// Apple-style smooth critically damped (zero-bounce) spring curve for Space swipe snap/commit.
	static func snapSpringAnimation(
		from: CGFloat,
		to: CGFloat,
		initialVelocityPointsPerSecond: CGFloat = 0
	) -> CASpringAnimation {
		let spring = CASpringAnimation(keyPath: "transform.translation.x")
		spring.mass = 1.0
		spring.stiffness = snapSpringStiffness
		spring.damping = 2.0 * sqrt(spring.mass * spring.stiffness)
		let delta = to - from
		if abs(delta) > 1.0 && initialVelocityPointsPerSecond != 0 {
			let normalized = initialVelocityPointsPerSecond / delta
			spring.initialVelocity = min(12.0, max(-12.0, normalized))
		} else {
			spring.initialVelocity = 0
		}
		spring.fromValue = from
		spring.toValue = to
		spring.duration = max(0.18, min(0.42, spring.settlingDuration))
		return spring
	}
}
