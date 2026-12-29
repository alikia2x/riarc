import CoreGraphics
import Foundation

extension SidebarThemePickerPopover {
	static func defaultLightness(for appearance: String?) -> Double {
		switch appearance?.lowercased() {
		case "dark": return 0.42
		case "light": return 0.56
		default: return 0.52
		}
	}

	// MARK: - Pure Deterministic sRGB HSB & HSL Helpers

	static func hsbToRGB(hue: Double, saturation: Double, brightness: Double) -> ThemeColorRGBA {
		let h = ThemeColorPoint.wrapHue(hue)
		let s = min(1.0, max(0.0, saturation))
		let v = min(1.0, max(0.0, brightness))
		if s <= 0.0 {
			return ThemeColorRGBA(red: v, green: v, blue: v, alpha: 1.0)
		}
		let sector = h * 6.0
		let i = Int(floor(sector)) % 6
		let f = sector - floor(sector)
		let p = v * (1.0 - s)
		let q = v * (1.0 - s * f)
		let t = v * (1.0 - s * (1.0 - f))
		switch i {
		case 0: return ThemeColorRGBA(red: v, green: t, blue: p, alpha: 1.0)
		case 1: return ThemeColorRGBA(red: q, green: v, blue: p, alpha: 1.0)
		case 2: return ThemeColorRGBA(red: p, green: v, blue: t, alpha: 1.0)
		case 3: return ThemeColorRGBA(red: p, green: q, blue: v, alpha: 1.0)
		case 4: return ThemeColorRGBA(red: t, green: p, blue: v, alpha: 1.0)
		default: return ThemeColorRGBA(red: v, green: p, blue: q, alpha: 1.0)
		}
	}

	static func rgbToHSB(_ rgba: ThemeColorRGBA) -> (hue: Double, saturation: Double, brightness: Double) {
		let r = min(1.0, max(0.0, rgba.red))
		let g = min(1.0, max(0.0, rgba.green))
		let b = min(1.0, max(0.0, rgba.blue))
		let maxC = max(r, max(g, b))
		let minC = min(r, min(g, b))
		let delta = maxC - minC
		let brightness = maxC
		let saturation = maxC > 0.0 ? (delta / maxC) : 0.0
		var hue = 0.0
		if delta > 0.0 {
			if maxC == r {
				hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
			} else if maxC == g {
				hue = ((b - r) / delta) + 2.0
			} else {
				hue = ((r - g) / delta) + 4.0
			}
			hue /= 6.0
			if hue < 0.0 { hue += 1.0 }
		}
		return (hue, saturation, brightness)
	}

	static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> ThemeColorRGBA {
		let h = ThemeColorPoint.wrapHue(hue)
		let s = min(1.0, max(0.0, saturation))
		let l = min(1.0, max(0.0, lightness))
		if s <= 0.0 {
			return ThemeColorRGBA(red: l, green: l, blue: l, alpha: 1.0)
		}
		let c = (1.0 - abs(2.0 * l - 1.0)) * s
		let hPrime = h * 6.0
		let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
		let m = l - c / 2.0
		let (r1, g1, b1): (Double, Double, Double)
		switch Int(floor(hPrime)) % 6 {
		case 0: (r1, g1, b1) = (c, x, 0)
		case 1: (r1, g1, b1) = (x, c, 0)
		case 2: (r1, g1, b1) = (0, c, x)
		case 3: (r1, g1, b1) = (0, x, c)
		case 4: (r1, g1, b1) = (x, 0, c)
		default: (r1, g1, b1) = (c, 0, x)
		}
		return ThemeColorRGBA(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: 1.0)
	}

	static func rgbToHSL(_ rgba: ThemeColorRGBA) -> (hue: Double, saturation: Double, lightness: Double) {
		let r = min(1.0, max(0.0, rgba.red))
		let g = min(1.0, max(0.0, rgba.green))
		let b = min(1.0, max(0.0, rgba.blue))
		let maxC = max(r, max(g, b))
		let minC = min(r, min(g, b))
		let delta = maxC - minC
		let lightness = (maxC + minC) / 2.0
		var saturation = 0.0
		var hue = 0.0
		if delta > 0.0 {
			let denom = 1.0 - abs(2.0 * lightness - 1.0)
			saturation = denom > 0.0 ? min(1.0, delta / denom) : 0.0
			if maxC == r {
				hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
			} else if maxC == g {
				hue = ((b - r) / delta) + 2.0
			} else {
				hue = ((r - g) / delta) + 4.0
			}
			hue /= 6.0
			if hue < 0.0 { hue += 1.0 }
		}
		return (hue, saturation, lightness)
	}

	static func updatedTheme(_ theme: SpaceTheme, settingStopAt index: Int, to color: ThemeColorRGBA) -> SpaceTheme {
		var updated = theme
		if updated.colors.isEmpty {
			updated.colors = [color]
		} else {
			let safeIndex = min(max(0, index), updated.colors.count - 1)
			if safeIndex == 0 && updated.colors.count > 1 {
				let oldPrimary = ThemeColorPoint(updated.colors[0])
				let harmony = ThemeHarmony(
					primary: oldPrimary,
					secondaryColors: Array(updated.colors.dropFirst())
				)
				let nextPrimary = ThemeColorPoint(color)
				updated.colors = [nextPrimary.rgba] + harmony.secondaryColors(from: nextPrimary).map(\.rgba)
			} else {
				updated.colors[safeIndex] = color
			}
		}
		updated.style = updated.colors.count > 1 ? .gradient : .solid
		return updated
	}

	static func addingStop(to theme: SpaceTheme) -> SpaceTheme {
		var updated = theme
		guard updated.colors.count < 3 else { return updated }
		var nextRig = ThemePolarRig(colors: updated.colors)
		nextRig.addStop(fallbackLightness: defaultLightness(for: theme.appearance))
		updated.colors = nextRig.colors
		updated.style = updated.colors.count > 1 ? .gradient : .solid
		return updated
	}

	static func removingStop(from theme: SpaceTheme, at index: Int) -> SpaceTheme {
		var updated = theme
		guard !updated.colors.isEmpty else { return updated }
		let safeIndex = min(max(0, index), updated.colors.count - 1)
		var nextRig = ThemePolarRig(colors: updated.colors)
		nextRig.removeStop(at: safeIndex, closeUpEven: true)
		updated.colors = nextRig.colors
		if updated.colors.isEmpty {
			updated.style = .default
		} else if updated.colors.count == 1 {
			updated.style = .solid
		} else {
			updated.style = .gradient
		}
		return updated
	}

	static func color(at point: CGPoint, in size: CGSize, appearance: String?) -> ThemeColorRGBA {
		_ = appearance
		return ThemePolarPoint.fromPad(point: point, in: size).rgba
	}

	static func point(for rgba: ThemeColorRGBA, in size: CGSize) -> CGPoint {
		ThemePolarPoint(rgba).point(in: size)
	}
}
