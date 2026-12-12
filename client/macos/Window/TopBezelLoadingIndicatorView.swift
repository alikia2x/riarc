import AppKit
import QuartzCore

struct BezelLoadingIndicatorFrame: Equatable {
	enum Phase: Equatable {
		case idle
		case phase1Pulse
		case phase2Sweep
		case phase3ExitFromPhase1
		case phase3ExitFromPhase2
		case reduceMotionActive
		case reduceMotionExit
	}

	let phase: Phase
	let isVisible: Bool
	let trackWidth: CGFloat
	let containerAlpha: CGFloat
	let trackBackgroundAlpha: CGFloat
	let fillStartFraction: CGFloat
	let fillEndFraction: CGFloat
	let fillBackgroundAlpha: CGFloat
	let flashAlpha: CGFloat

	static let hidden = BezelLoadingIndicatorFrame(
		phase: .idle,
		isVisible: false,
		trackWidth: BezelLoadingIndicatorState.compactWidth,
		containerAlpha: 0,
		trackBackgroundAlpha: 0,
		fillStartFraction: 0,
		fillEndFraction: 0,
		fillBackgroundAlpha: 0,
		flashAlpha: 0
	)
}

struct BezelLoadingIndicatorState: Equatable {
	static let barHeight: CGFloat = 4.0
	static let cornerRadius: CGFloat = 2.0
	static let compactWidth: CGFloat = 48.0
	static let expandedWidth: CGFloat = 128.0

	static let phase1RiseDuration: TimeInterval = 0.680
	static let phase1HoldDuration: TimeInterval = 0.090
	static let phase1FallDuration: TimeInterval = 0.660
	static let phase1PauseDuration: TimeInterval = 0.120
	static let phase1CycleDuration: TimeInterval = 1.550
	static let phase1CycleCount: Int = 2
	static let phase1TotalDuration: TimeInterval = 3.100
	static let phase1PeakAlpha: CGFloat = 0.70
	static let phase1ExitDuration: TimeInterval = 0.200

	static let expansionResponse: TimeInterval = 0.680
	static let sweepThirdDuration: TimeInterval = 0.375
	static let sweepCycleDuration: TimeInterval = 1.125
	static let phase2TrackAlpha: CGFloat = 0.20
	static let phase2FillAlpha: CGFloat = 0.72

	static let phase3FlashPeakAlpha: CGFloat = 0.60
	static let phase3FlashDuration: TimeInterval = 0.150
	static let phase3ExitDuration: TimeInterval = 0.300

	static let reduceMotionFadeInDuration: TimeInterval = 0.180
	static let reduceMotionFadeOutDuration: TimeInterval = 0.200
	static let reduceMotionFillAlpha: CGFloat = 0.55

	private enum Mode: Equatable {
		case idle
		case loading(startTime: TimeInterval)
		case exitingFromPhase1(startTime: TimeInterval, startTrackAlpha: CGFloat)
		case exitingFromPhase2(
			startTime: TimeInterval,
			phase2StartTime: TimeInterval,
			startWidth: CGFloat,
			startContainerAlpha: CGFloat
		)
		case exitingReduceMotion(startTime: TimeInterval, startContainerAlpha: CGFloat)
	}

	private var mode: Mode = .idle

	var isLoading: Bool {
		if case .loading = mode {
			return true
		}
		return false
	}

	var isActive: Bool {
		mode != .idle
	}

	mutating func setLoading(
		_ loading: Bool,
		at now: TimeInterval,
		reduceMotion: Bool,
		animated: Bool = true
	) {
		if loading {
			if case .loading = mode {
				return
			}
			mode = .loading(startTime: now)
			return
		}

		if !animated {
			mode = .idle
			return
		}

		switch mode {
		case .idle, .exitingFromPhase1, .exitingFromPhase2, .exitingReduceMotion:
			return
		case .loading(let startTime):
			if reduceMotion {
				let current = evaluate(at: now, reduceMotion: true)
				if current.containerAlpha <= 0.001 {
					mode = .idle
				} else {
					mode = .exitingReduceMotion(
						startTime: now,
						startContainerAlpha: current.containerAlpha
					)
				}
				return
			}

			let elapsed = max(0, now - startTime)
			if elapsed < Self.phase1TotalDuration {
				let current = evaluate(at: now, reduceMotion: false)
				if current.trackBackgroundAlpha <= 0.001 {
					mode = .idle
				} else {
					mode = .exitingFromPhase1(
						startTime: now,
						startTrackAlpha: current.trackBackgroundAlpha
					)
				}
			} else {
				let current = evaluate(at: now, reduceMotion: false)
				mode = .exitingFromPhase2(
					startTime: now,
					phase2StartTime: startTime + Self.phase1TotalDuration,
					startWidth: current.trackWidth,
					startContainerAlpha: current.containerAlpha
				)
			}
		}
	}

	func evaluate(at now: TimeInterval, reduceMotion: Bool) -> BezelLoadingIndicatorFrame {
		switch mode {
		case .idle:
			return .hidden

		case .loading(let startTime):
			let elapsed = max(0, now - startTime)
			if reduceMotion {
				let alpha = CGFloat(min(1.0, elapsed / Self.reduceMotionFadeInDuration))
				return BezelLoadingIndicatorFrame(
					phase: .reduceMotionActive,
					isVisible: true,
					trackWidth: Self.expandedWidth,
					containerAlpha: alpha,
					trackBackgroundAlpha: Self.phase2TrackAlpha,
					fillStartFraction: 0,
					fillEndFraction: 1,
					fillBackgroundAlpha: Self.reduceMotionFillAlpha,
					flashAlpha: 0
				)
			}

			if elapsed < Self.phase1TotalDuration {
				let pulse = Self.phase1PulseFactor(at: elapsed)
				return BezelLoadingIndicatorFrame(
					phase: .phase1Pulse,
					isVisible: true,
					trackWidth: Self.compactWidth,
					containerAlpha: 1.0,
					trackBackgroundAlpha: Self.phase1PeakAlpha * pulse,
					fillStartFraction: 0,
					fillEndFraction: 0,
					fillBackgroundAlpha: 0,
					flashAlpha: 0
				)
			}

			let dt = elapsed - Self.phase1TotalDuration
			let spring = Self.criticallyDampedSpring(dt: dt, response: Self.expansionResponse)
			let width = Self.compactWidth + (Self.expandedWidth - Self.compactWidth) * spring
			let (fillStart, fillEnd) = Self.sweepFractions(at: dt)
			return BezelLoadingIndicatorFrame(
				phase: .phase2Sweep,
				isVisible: true,
				trackWidth: width,
				containerAlpha: spring,
				trackBackgroundAlpha: Self.phase2TrackAlpha,
				fillStartFraction: fillStart,
				fillEndFraction: fillEnd,
				fillBackgroundAlpha: Self.phase2FillAlpha,
				flashAlpha: 0
			)

		case .exitingFromPhase1(let startTime, let startTrackAlpha):
			let dt = max(0, now - startTime)
			guard dt < Self.phase1ExitDuration else {
				return .hidden
			}
			let progress = CGFloat(dt / Self.phase1ExitDuration)
			return BezelLoadingIndicatorFrame(
				phase: .phase3ExitFromPhase1,
				isVisible: true,
				trackWidth: Self.compactWidth,
				containerAlpha: 1.0,
				trackBackgroundAlpha: startTrackAlpha * (1.0 - progress),
				fillStartFraction: 0,
				fillEndFraction: 0,
				fillBackgroundAlpha: 0,
				flashAlpha: 0
			)

		case .exitingFromPhase2(let startTime, let phase2StartTime, let startWidth, let startContainerAlpha):
			let dt = max(0, now - startTime)
			guard dt < Self.phase3ExitDuration else {
				return .hidden
			}
			let t = dt / Self.phase3ExitDuration
			let shrinkCurve = CGFloat(1.0 - pow(1.0 - t, 3.0))
			let width = startWidth + (Self.compactWidth - startWidth) * shrinkCurve
			let containerAlpha = startContainerAlpha * CGFloat(1.0 - t)
			let flashAlpha: CGFloat
			if dt < Self.phase3FlashDuration {
				flashAlpha = Self.phase3FlashPeakAlpha * CGFloat(1.0 - dt / Self.phase3FlashDuration)
			} else {
				flashAlpha = 0
			}
			let sweepElapsed = max(0, now - phase2StartTime)
			let (fillStart, fillEnd) = Self.sweepFractions(at: sweepElapsed)
			return BezelLoadingIndicatorFrame(
				phase: .phase3ExitFromPhase2,
				isVisible: true,
				trackWidth: width,
				containerAlpha: containerAlpha,
				trackBackgroundAlpha: Self.phase2TrackAlpha,
				fillStartFraction: fillStart,
				fillEndFraction: fillEnd,
				fillBackgroundAlpha: Self.phase2FillAlpha,
				flashAlpha: flashAlpha
			)

		case .exitingReduceMotion(let startTime, let startContainerAlpha):
			let dt = max(0, now - startTime)
			guard dt < Self.reduceMotionFadeOutDuration else {
				return .hidden
			}
			let alpha = startContainerAlpha * CGFloat(1.0 - dt / Self.reduceMotionFadeOutDuration)
			return BezelLoadingIndicatorFrame(
				phase: .reduceMotionExit,
				isVisible: true,
				trackWidth: Self.expandedWidth,
				containerAlpha: alpha,
				trackBackgroundAlpha: Self.phase2TrackAlpha,
				fillStartFraction: 0,
				fillEndFraction: 1,
				fillBackgroundAlpha: Self.reduceMotionFillAlpha,
				flashAlpha: 0
			)
		}
	}

	@discardableResult
	mutating func advance(to now: TimeInterval, reduceMotion: Bool) -> BezelLoadingIndicatorFrame {
		let frame = evaluate(at: now, reduceMotion: reduceMotion)
		if !frame.isVisible && mode != .idle {
			mode = .idle
		}
		return frame
	}

	static func phase1PulseFactor(at elapsed: TimeInterval) -> CGFloat {
		let cycleTime = max(0, elapsed).truncatingRemainder(dividingBy: phase1CycleDuration)
		if cycleTime < phase1RiseDuration {
			let p = cycleTime / phase1RiseDuration
			return CGFloat(0.5 * (1.0 - cos(Double.pi * p)))
		}
		let holdEnd = phase1RiseDuration + phase1HoldDuration
		if cycleTime < holdEnd {
			return 1.0
		}
		let fallEnd = holdEnd + phase1FallDuration
		if cycleTime < fallEnd {
			let p = (cycleTime - holdEnd) / phase1FallDuration
			return CGFloat(0.5 * (1.0 + cos(Double.pi * p)))
		}
		return 0.0
	}

	static func criticallyDampedSpring(dt: TimeInterval, response: TimeInterval) -> CGFloat {
		guard dt > 0 else { return 0 }
		let omega = (2.0 * Double.pi) / response
		let wt = omega * dt
		let value = 1.0 - (1.0 + wt) * exp(-wt)
		return CGFloat(min(1.0, max(0.0, value)))
	}

	static func sweepFractions(at elapsed: TimeInterval) -> (start: CGFloat, end: CGFloat) {
		let cycleTime = max(0, elapsed).truncatingRemainder(dividingBy: sweepCycleDuration)
		if cycleTime < sweepThirdDuration {
			let p = CGFloat(cycleTime / sweepThirdDuration)
			return (0, p)
		}
		let wipeEnd = sweepThirdDuration * 2.0
		if cycleTime < wipeEnd {
			let p = CGFloat((cycleTime - sweepThirdDuration) / sweepThirdDuration)
			return (p, 1.0)
		}
		return (1.0, 1.0)
	}
}

private final class BezelDisplayLinkProxy: NSObject {
	weak var target: TopBezelLoadingIndicatorView?

	init(target: TopBezelLoadingIndicatorView) {
		self.target = target
	}

	@objc func handleTick() {
		target?.stepDisplayLoop()
	}
}

final class TopBezelLoadingIndicatorView: NSView {
	let fillLayer = CALayer()
	let flashLayer = CALayer()

	private(set) var state = BezelLoadingIndicatorState()
	private(set) var currentFrame: BezelLoadingIndicatorFrame = .hidden
	private(set) var usesLightInk: Bool = false

	private var stageFrame: NSRect = .zero
	private var containerHeight: CGFloat = 0
	private var topBezelHeight: CGFloat = ArcLayoutContainerView.topStageInset
	private var displayTimer: Timer?
	private var displayLinkObject: AnyObject?
	private var displayLinkProxy: BezelDisplayLinkProxy?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		isHidden = true
		layer?.cornerRadius = BezelLoadingIndicatorState.cornerRadius
		layer?.cornerCurve = .circular
		layer?.masksToBounds = true

		// Inner fill bar keeps crisp 90-degree vertical edges; trackLayer clips endcaps.
		fillLayer.cornerRadius = 0
		flashLayer.cornerRadius = 0
		flashLayer.isHidden = true

		layer?.addSublayer(fillLayer)
		layer?.addSublayer(flashLayer)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if state.isActive {
			restartDisplayLoopIfNeeded()
		}
	}

	func setInkPolarity(usesLightInk: Bool) {
		guard self.usesLightInk != usesLightInk else { return }
		self.usesLightInk = usesLightInk
		applyFrame(currentFrame)
	}

	func updateStageGeometry(stageFrame: NSRect, containerHeight: CGFloat, topBezelHeight: CGFloat) {
		self.stageFrame = stageFrame
		self.containerHeight = containerHeight
		self.topBezelHeight = topBezelHeight
		if !isHidden {
			applyFrame(currentFrame)
		}
	}

	func setLoading(
		_ isLoading: Bool,
		animated: Bool = true,
		now: TimeInterval = CACurrentMediaTime(),
		reduceMotion: Bool? = nil
	) {
		let resolvedReduceMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		state.setLoading(isLoading, at: now, reduceMotion: resolvedReduceMotion, animated: animated)
		let frame = state.advance(to: now, reduceMotion: resolvedReduceMotion)
		applyFrame(frame)
		if state.isActive {
			startDisplayLoopIfNeeded()
		} else {
			stopDisplayLoop()
		}
	}

	func render(at now: TimeInterval, reduceMotion: Bool? = nil) {
		let resolvedReduceMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let frame = state.advance(to: now, reduceMotion: resolvedReduceMotion)
		applyFrame(frame)
		if !state.isActive {
			stopDisplayLoop()
		}
	}

	fileprivate func stepDisplayLoop() {
		render(at: CACurrentMediaTime())
	}

	private func startDisplayLoopIfNeeded() {
		guard displayLinkObject == nil && displayTimer == nil else { return }
		if #available(macOS 14.0, *), window != nil {
			let proxy = BezelDisplayLinkProxy(target: self)
			let link = displayLink(target: proxy, selector: #selector(BezelDisplayLinkProxy.handleTick))
			link.add(to: .main, forMode: .common)
			displayLinkProxy = proxy
			displayLinkObject = link
			return
		}
		let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
			self?.stepDisplayLoop()
		}
		timer.tolerance = 0
		RunLoop.main.add(timer, forMode: .common)
		displayTimer = timer
	}

	private func restartDisplayLoopIfNeeded() {
		stopDisplayLoop()
		startDisplayLoopIfNeeded()
	}

	private func stopDisplayLoop() {
		if #available(macOS 14.0, *), let link = displayLinkObject as? CADisplayLink {
			link.invalidate()
		}
		displayLinkObject = nil
		displayLinkProxy = nil
		displayTimer?.invalidate()
		displayTimer = nil
	}

	private func clampedTrackWidth(for targetWidth: CGFloat) -> CGFloat {
		guard stageFrame.width > 0 else { return targetWidth }
		let limit = min(stageFrame.width, max(24.0, stageFrame.width - 32.0))
		return min(targetWidth, limit)
	}

	private func applyFrame(_ frame: BezelLoadingIndicatorFrame) {
		currentFrame = frame
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }

		guard frame.isVisible else {
			isHidden = true
			layer?.opacity = 0
			fillLayer.isHidden = true
			flashLayer.isHidden = true
			return
		}

		isHidden = false
		let barHeight = BezelLoadingIndicatorState.barHeight
		let width = clampedTrackWidth(for: frame.trackWidth)
		let x = stageFrame.midX - (width / 2.0)
		let y = containerHeight - topBezelHeight + ((topBezelHeight - barHeight) / 2.0)
		self.frame = NSRect(x: x, y: y, width: width, height: barHeight)

		let inkWhite: CGFloat = usesLightInk ? 1.0 : 0.0
		layer?.cornerRadius = BezelLoadingIndicatorState.cornerRadius
		layer?.cornerCurve = .circular
		layer?.masksToBounds = true
		layer?.opacity = Float(frame.containerAlpha)
		layer?.backgroundColor = NSColor(white: inkWhite, alpha: frame.trackBackgroundAlpha).cgColor

		let fillFractionSpan = max(0, frame.fillEndFraction - frame.fillStartFraction)
		if frame.fillBackgroundAlpha > 0.001 && fillFractionSpan > 0.0001 {
			fillLayer.isHidden = false
			fillLayer.backgroundColor = NSColor(white: inkWhite, alpha: frame.fillBackgroundAlpha).cgColor
			fillLayer.frame = CGRect(
				x: width * frame.fillStartFraction,
				y: 0,
				width: width * fillFractionSpan,
				height: barHeight
			)
		} else {
			fillLayer.isHidden = true
			fillLayer.frame = .zero
		}

		if frame.flashAlpha > 0.001 {
			flashLayer.isHidden = false
			flashLayer.backgroundColor = NSColor(white: inkWhite, alpha: frame.flashAlpha).cgColor
			flashLayer.frame = CGRect(x: 0, y: 0, width: width, height: barHeight)
		} else {
			flashLayer.isHidden = true
			flashLayer.frame = .zero
		}
	}

	deinit {
		stopDisplayLoop()
	}
}
