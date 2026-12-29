import CoreGraphics
import Foundation

// MARK: - Linked Multi-Stop Harmony Model (Public Contract Compatibility)

struct ThemeColorPoint: Equatable {
	var hue: Double
	var saturation: Double
	var brightness: Double

	init(hue: Double, saturation: Double, brightness: Double) {
		self.hue = Self.wrapHue(hue)
		self.saturation = min(1.0, max(0.0, saturation))
		self.brightness = min(1.0, max(0.0, brightness))
	}

	init(_ rgba: ThemeColorRGBA) {
		let hsb = SidebarThemePickerPopover.rgbToHSB(rgba)
		self.init(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness)
	}

	static func wrapHue(_ hue: Double) -> Double {
		let wrapped = hue.truncatingRemainder(dividingBy: 1.0)
		return wrapped < 0.0 ? wrapped + 1.0 : wrapped
	}

	var rgba: ThemeColorRGBA {
		SidebarThemePickerPopover.hsbToRGB(hue: hue, saturation: saturation, brightness: brightness)
	}

	func point(in size: CGSize) -> CGPoint {
		ThemePolarPoint(rgba).point(in: size)
	}

	mutating func move(to point: CGPoint, in size: CGSize) {
		var polar = ThemePolarPoint(rgba)
		polar.move(to: point, in: size)
		let hsb = SidebarThemePickerPopover.rgbToHSB(polar.rgba)
		hue = hsb.hue
		saturation = hsb.saturation
		brightness = hsb.brightness
	}
}

struct ThemeHarmony: Equatable {
	struct Link: Equatable {
		var hueOffset: Double
		var saturationOffset: Double = 0
		var brightnessOffset: Double = 0
	}

	var links: [Link]

	init(links: [Link] = []) {
		self.links = links
	}

	init(primary: ThemeColorPoint, secondaryColors: [ThemeColorRGBA]) {
		self.links = secondaryColors.prefix(2).map { rgba in
			let secondary = ThemeColorPoint(rgba)
			return Link(
				hueOffset: ThemeColorPoint.wrapHue(secondary.hue - primary.hue),
				saturationOffset: secondary.saturation - primary.saturation,
				brightnessOffset: secondary.brightness - primary.brightness
			)
		}
	}

	static func suggested(extras: Int) -> ThemeHarmony {
		switch extras {
		case 1:
			return ThemeHarmony(links: [Link(hueOffset: 0.5)])
		case 2:
			return ThemeHarmony(links: [
				Link(hueOffset: 1.0 / 3.0),
				Link(hueOffset: 2.0 / 3.0)
			])
		default:
			return ThemeHarmony(links: [])
		}
	}

	var isEven: Bool {
		let even = Self.suggested(extras: links.count).links
		guard even.count == links.count else { return false }
		return zip(links, even).allSatisfy { lhs, rhs in
			let apart = ThemeColorPoint.wrapHue(lhs.hueOffset - rhs.hueOffset)
			return min(apart, 1.0 - apart) < 0.005
				&& abs(lhs.saturationOffset) < 0.01
				&& abs(lhs.brightnessOffset) < 0.01
		}
	}

	func secondaryColors(from primary: ThemeColorPoint) -> [ThemeColorPoint] {
		links.map { link in
			ThemeColorPoint(
				hue: primary.hue + link.hueOffset,
				saturation: primary.saturation + link.saturationOffset,
				brightness: primary.brightness + link.brightnessOffset
			)
		}
	}

	mutating func moveSecondary(
		at index: Int,
		to point: CGPoint,
		in size: CGSize,
		from primary: ThemeColorPoint,
		fallbackBrightness: Double = 0.88
	) {
		guard links.indices.contains(index) else { return }
		var target = secondaryColors(from: primary)[index]
		target.move(to: point, in: size)
		if target.brightness < 0.12 && target.saturation > 0.08 {
			target.brightness = fallbackBrightness
		}
		links[index].hueOffset = ThemeColorPoint.wrapHue(target.hue - primary.hue)
		links[index].saturationOffset = target.saturation - primary.saturation
		links[index].brightnessOffset = target.brightness - primary.brightness
	}

	func removing(_ index: Int?) -> ThemeHarmony {
		var next = self
		guard !next.links.isEmpty else { return next }
		if let index, next.links.indices.contains(index) {
			next.links.remove(at: index)
		} else {
			next.links.removeLast()
		}
		return next
	}

	func closingUp(after removed: ThemeHarmony) -> ThemeHarmony {
		isEven ? .suggested(extras: removed.links.count) : removed
	}

	func addingStop(for primary: ThemeColorPoint, fallbackBrightness: Double = 0.88) -> ThemeHarmony {
		guard links.count < 2 else { return self }
		let isNearGray = primary.saturation < 0.08
		let seededSatOffset = isNearGray ? max(0.0, 0.58 - primary.saturation) : 0.0
		let seededBriOffset = (isNearGray && primary.brightness < 0.12)
			? max(0.0, fallbackBrightness - primary.brightness)
			: 0.0

		if links.isEmpty {
			return ThemeHarmony(links: [
				Link(
					hueOffset: 0.5,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				)
			])
		}

		if isEven {
			return ThemeHarmony(links: [
				Link(
					hueOffset: 1.0 / 3.0,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				),
				Link(
					hueOffset: 2.0 / 3.0,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				)
			])
		}

		let existingHue = ThemeColorPoint.wrapHue(links[0].hueOffset)
		let newHueOffset: Double = existingHue >= 0.5
			? (existingHue / 2.0)
			: ((existingHue + 1.0) / 2.0)
		var nextLinks = links
		nextLinks.append(
			Link(
				hueOffset: newHueOffset,
				saturationOffset: seededSatOffset,
				brightnessOffset: seededBriOffset
			)
		)
		return ThemeHarmony(links: nextLinks)
	}
}
