import CoreGraphics
import Foundation

// MARK: - Arc 2D Polar HSL Coordinate Space & Coupled Multi-Stop Rig

struct ThemePolarPoint: Equatable {
	// Arc's 2D pad sweeps hue clockwise from 12:00:
	// 12:00 = purple (0.75), 3:00 = red (0.00), 6:00 = lime (0.25), 9:00 = teal (0.50).
	static let topHueOffset: Double = 0.75
	static let defaultChromaticSaturation: Double = 0.78
	static let maxDraggedLightness: Double = 0.97

	var hue: Double
	var saturation: Double
	var lightness: Double

	init(hue: Double, saturation: Double, lightness: Double) {
		self.hue = ThemeColorPoint.wrapHue(hue)
		self.saturation = min(1.0, max(0.0, saturation))
		self.lightness = min(1.0, max(0.0, lightness))
	}

	init(_ rgba: ThemeColorRGBA) {
		let hsl = SidebarThemePickerPopover.rgbToHSL(rgba)
		self.init(hue: hsl.hue, saturation: hsl.saturation, lightness: hsl.lightness)
	}

	var rgba: ThemeColorRGBA {
		SidebarThemePickerPopover.hslToRGB(hue: hue, saturation: saturation, lightness: lightness)
	}

	/// Clockwise angle fraction in [0, 1) starting at 12:00 (0.0 = top, 0.25 = right, 0.5 = bottom, 0.75 = left).
	var clockwiseAngleFraction: Double {
		ThemeColorPoint.wrapHue(hue - Self.topHueOffset)
	}

	static func hue(forClockwiseAngleFraction fraction: Double) -> Double {
		ThemeColorPoint.wrapHue(Self.topHueOffset + fraction)
	}

	static func padRadii(in size: CGSize) -> (rx: Double, ry: Double) {
		let handleHalf = Double(SidebarThemePickerPopover.primaryHandleDiameter) * 0.5
		let rx = max(1.0, Double(size.width) * 0.5 - handleHalf - 4.0)
		let ry: Double
		if size.height > 140 {
			// Clear the top appearance bar (10pt pad + 28pt height = 38pt) and bottom stop bar (38pt)
			// plus the active handle radius (18pt) with 2pt breathing room.
			let verticalInset = 38.0 + handleHalf + 2.0
			ry = max(1.0, Double(size.height) * 0.5 - verticalInset)
		} else {
			ry = max(1.0, Double(size.height) * SidebarThemePickerPopover.wheelRadiusRatio)
		}
		return (rx: rx, ry: ry)
	}

	static func maxPadRadius(in size: CGSize) -> Double {
		let radii = padRadii(in: size)
		return max(radii.rx, radii.ry)
	}

	func point(in size: CGSize) -> CGPoint {
		let radii = Self.padRadii(in: size)
		let clampedLightness = min(1.0, max(0.0, lightness))
		let theta = clockwiseAngleFraction * 2.0 * .pi
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		return CGPoint(
			x: center.x + CGFloat(sin(theta) * clampedLightness * radii.rx),
			y: center.y - CGFloat(cos(theta) * clampedLightness * radii.ry)
		)
	}

	static func fromPad(
		point: CGPoint,
		in size: CGSize,
		saturation: Double = defaultChromaticSaturation
	) -> ThemePolarPoint {
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let radii = padRadii(in: size)
		let nx = Double(point.x - center.x) / radii.rx
		let ny = Double(point.y - center.y) / radii.ry
		let normalizedRadius = hypot(nx, ny)
		let lightness = min(1.0, max(0.0, normalizedRadius))
		let angleFraction: Double
		if normalizedRadius > 0.0001 {
			angleFraction = ThemeColorPoint.wrapHue(atan2(nx, -ny) / (2.0 * .pi))
		} else {
			angleFraction = 0.0
		}
		return ThemePolarPoint(
			hue: hue(forClockwiseAngleFraction: angleFraction),
			saturation: saturation,
			lightness: lightness
		)
	}

	mutating func move(to point: CGPoint, in size: CGSize) {
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let radii = Self.padRadii(in: size)
		let nx = Double(point.x - center.x) / radii.rx
		let ny = Double(point.y - center.y) / radii.ry
		let normalizedRadius = hypot(nx, ny)
		lightness = min(Self.maxDraggedLightness, max(0.0, normalizedRadius))
		if normalizedRadius > 0.001 {
			let angleFraction = ThemeColorPoint.wrapHue(atan2(nx, -ny) / (2.0 * .pi))
			hue = Self.hue(forClockwiseAngleFraction: angleFraction)
			if saturation < 0.12 && lightness > 0.03 {
				saturation = Self.defaultChromaticSaturation
			}
		}
	}
}

struct ThemePolarRig: Equatable {
	struct DragSnapshot: Equatable {
		let activeIndex: Int
		let grabOffset: CGSize
		let startActiveAngle: Double
		let startActiveLightness: Double
		let startLightnesses: [Double]
		let angleOffsets: [Double]
		let radiusRatios: [Double]
	}

	var stops: [ThemePolarPoint]
	var activeIndex: Int
	private(set) var dragSnapshot: DragSnapshot?

	init(stops: [ThemePolarPoint], activeIndex: Int = 0) {
		self.stops = Array(stops.prefix(3))
		if self.stops.isEmpty {
			self.activeIndex = 0
		} else {
			self.activeIndex = min(max(0, activeIndex), self.stops.count - 1)
		}
		self.dragSnapshot = nil
	}

	init(colors: [ThemeColorRGBA], activeIndex: Int = 0) {
		self.init(stops: colors.prefix(3).map { ThemePolarPoint($0) }, activeIndex: activeIndex)
	}

	var colors: [ThemeColorRGBA] {
		stops.map(\.rgba)
	}

	func points(in size: CGSize) -> [CGPoint] {
		stops.map { $0.point(in: size) }
	}

	func hitHandleIndex(at location: CGPoint, in size: CGSize) -> Int? {
		guard !stops.isEmpty else { return nil }
		let centers = points(in: size)
		if centers.indices.contains(activeIndex),
		   hypot(location.x - centers[activeIndex].x, location.y - centers[activeIndex].y) <= 21 {
			return activeIndex
		}
		let hitSecondary = centers.indices
			.filter { $0 != activeIndex && hypot(location.x - centers[$0].x, location.y - centers[$0].y) <= 16 }
			.min {
				hypot(location.x - centers[$0].x, location.y - centers[$0].y)
					< hypot(location.x - centers[$1].x, location.y - centers[$1].y)
			}
		return hitSecondary
	}

	/// Begins a drag at `location`. Clicking/dragging any secondary dot immediately promotes it
	/// to the active handle and snapshots the constellation for coupled polar rotation & scaling.
	/// Returns `true` if a secondary stop was promoted to active.
	@discardableResult
	mutating func beginDrag(at location: CGPoint, in size: CGSize) -> Bool {
		if stops.isEmpty {
			let created = ThemePolarPoint.fromPad(point: location, in: size)
			stops = [created]
			activeIndex = 0
			captureSnapshot(grabOffset: .zero)
			return false
		}

		let centers = points(in: size)
		let hitIndex = hitHandleIndex(at: location, in: size)
		let previousActive = activeIndex
		let targetIndex = hitIndex ?? activeIndex
		activeIndex = targetIndex

		let grabOffset: CGSize
		if let hitIndex, centers.indices.contains(hitIndex) {
			grabOffset = CGSize(
				width: location.x - centers[hitIndex].x,
				height: location.y - centers[hitIndex].y
			)
		} else {
			grabOffset = .zero
		}

		captureSnapshot(grabOffset: grabOffset)
		return hitIndex != nil && targetIndex != previousActive
	}

	mutating func updateDrag(to location: CGPoint, in size: CGSize) {
		guard !stops.isEmpty else { return }
		if dragSnapshot == nil {
			captureSnapshot(grabOffset: .zero)
		}
		guard let snapshot = dragSnapshot, stops.indices.contains(snapshot.activeIndex) else { return }

		let targetPoint = CGPoint(
			x: location.x - snapshot.grabOffset.width,
			y: location.y - snapshot.grabOffset.height
		)

		var activeStop = stops[snapshot.activeIndex]
		activeStop.move(to: targetPoint, in: size)
		stops[snapshot.activeIndex] = activeStop

		let newActiveAngle = activeStop.clockwiseAngleFraction
		let newActiveLightness = activeStop.lightness
		let deltaLightness = newActiveLightness - snapshot.startActiveLightness

		for idx in stops.indices where idx != snapshot.activeIndex {
			let coupledAngle = ThemeColorPoint.wrapHue(newActiveAngle + snapshot.angleOffsets[idx])
			let coupledHue = ThemePolarPoint.hue(forClockwiseAngleFraction: coupledAngle)
			let startOther = snapshot.startLightnesses[idx]
			let coupledLightness = min(
				ThemePolarPoint.maxDraggedLightness,
				max(0.0, startOther + deltaLightness * snapshot.radiusRatios[idx])
			)
			var other = stops[idx]
			other.hue = coupledHue
			other.lightness = coupledLightness
			if other.saturation < 0.12 && coupledLightness > 0.03 {
				other.saturation = ThemePolarPoint.defaultChromaticSaturation
			}
			stops[idx] = other
		}
	}

	mutating func endDrag() {
		dragSnapshot = nil
	}

	private mutating func captureSnapshot(grabOffset: CGSize) {
		guard stops.indices.contains(activeIndex) else {
			dragSnapshot = nil
			return
		}
		let active = stops[activeIndex]
		let startAngle = active.clockwiseAngleFraction
		let startLightnesses = stops.map(\.lightness)
		let angleOffsets = stops.map { stop in
			ThemeColorPoint.wrapHue(stop.clockwiseAngleFraction - startAngle)
		}
		// Smoothly transition from 1:1 additive tracking near black (startActiveLightness <= 0.10)
		// to proportional radial scaling (capped at 2x slope) so dragging out from near-black never
		// blows out secondary stops to white.
		let proportionalWeight = min(1.0, max(0.0, (active.lightness - 0.10) / 0.20))
		let radiusRatios = stops.map { stop -> Double in
			let rawSlope = active.lightness > 0.001 ? (stop.lightness / active.lightness) : 1.0
			let cappedSlope = min(2.0, max(0.0, rawSlope))
			return 1.0 + proportionalWeight * (cappedSlope - 1.0)
		}
		dragSnapshot = DragSnapshot(
			activeIndex: activeIndex,
			grabOffset: grabOffset,
			startActiveAngle: startAngle,
			startActiveLightness: active.lightness,
			startLightnesses: startLightnesses,
			angleOffsets: angleOffsets,
			radiusRatios: radiusRatios
		)
	}

	var isEvenlySpaced: Bool {
		guard stops.count >= 2, stops.indices.contains(activeIndex) else { return true }
		let anchor = stops[activeIndex]
		let expectedStep = 1.0 / Double(stops.count)
		let others = stops.indices.filter { $0 != activeIndex }.map { stops[$0] }
		let sortedOffsets = others
			.map { ThemeColorPoint.wrapHue($0.clockwiseAngleFraction - anchor.clockwiseAngleFraction) }
			.sorted()
		for (slot, offset) in sortedOffsets.enumerated() {
			let expected = expectedStep * Double(slot + 1)
			let diff = ThemeColorPoint.wrapHue(offset - expected)
			if min(diff, 1.0 - diff) > 0.025 {
				return false
			}
		}
		return others.allSatisfy { abs($0.lightness - anchor.lightness) < 0.03 }
	}

	mutating func addStop(fallbackLightness: Double = 0.52) {
		guard stops.count < 3 else { return }
		if stops.isEmpty {
			stops = [ThemePolarPoint(ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56))]
			activeIndex = 0
			return
		}

		let safeActiveIndex = stops.indices.contains(activeIndex) ? activeIndex : 0
		activeIndex = safeActiveIndex
		let anchor = stops[safeActiveIndex]
		let seedSaturation = anchor.saturation < 0.12 ? ThemePolarPoint.defaultChromaticSaturation : anchor.saturation
		let seedLightness = (anchor.lightness < 0.12 || anchor.lightness > 0.94)
			? fallbackLightness
			: anchor.lightness

		if stops.count == 1 {
			let oppositeAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 0.5)
			stops.append(
				ThemePolarPoint(
					hue: ThemePolarPoint.hue(forClockwiseAngleFraction: oppositeAngle),
					saturation: seedSaturation,
					lightness: seedLightness
				)
			)
			return
		}

		guard let otherIdx = stops.indices.first(where: { $0 != safeActiveIndex }) else { return }
		if isEvenlySpaced {
			let angle1 = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 1.0 / 3.0)
			let angle2 = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 2.0 / 3.0)
			stops[otherIdx].hue = ThemePolarPoint.hue(forClockwiseAngleFraction: angle1)
			stops[otherIdx].lightness = seedLightness
			stops.append(
				ThemePolarPoint(
					hue: ThemePolarPoint.hue(forClockwiseAngleFraction: angle2),
					saturation: seedSaturation,
					lightness: seedLightness
				)
			)
			return
		}

		let existingOffset = ThemeColorPoint.wrapHue(
			stops[otherIdx].clockwiseAngleFraction - anchor.clockwiseAngleFraction
		)
		let bisectOffset = existingOffset >= 0.5 ? (existingOffset / 2.0) : ((existingOffset + 1.0) / 2.0)
		let newAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + bisectOffset)
		stops.append(
			ThemePolarPoint(
				hue: ThemePolarPoint.hue(forClockwiseAngleFraction: newAngle),
				saturation: seedSaturation,
				lightness: seedLightness
			)
		)
	}

	func removalIndex() -> Int {
		guard stops.count > 1 else { return 0 }
		if let lastNonActive = stops.indices.last(where: { $0 != activeIndex }) {
			return lastNonActive
		}
		return stops.count - 1
	}

	mutating func removeStop(at index: Int, closeUpEven: Bool) {
		guard stops.indices.contains(index) else { return }
		let wasEven = isEvenlySpaced
		stops.remove(at: index)
		if stops.isEmpty {
			activeIndex = 0
			dragSnapshot = nil
			return
		}
		if activeIndex == index {
			activeIndex = min(index, stops.count - 1)
		} else if index < activeIndex {
			activeIndex -= 1
		}
		if closeUpEven && wasEven && stops.count == 2 {
			rebalanceEvenly()
		}
		dragSnapshot = nil
	}

	mutating func rebalanceEvenly() {
		guard stops.count == 2, stops.indices.contains(activeIndex) else { return }
		let anchor = stops[activeIndex]
		let otherIdx = activeIndex == 0 ? 1 : 0
		let oppositeAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 0.5)
		stops[otherIdx].hue = ThemePolarPoint.hue(forClockwiseAngleFraction: oppositeAngle)
		stops[otherIdx].lightness = anchor.lightness
	}
}
