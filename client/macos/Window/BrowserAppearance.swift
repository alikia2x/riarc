import AppKit

struct ResolvedSpaceTheme: Equatable {
	let style: SpaceTheme.Style
	let gradientColors: [NSColor]
	let solidColor: NSColor?
	let noiseOpacity: CGFloat
	let prefersDarkForeground: Bool?
}

struct BrowserColors {
	let isDark: Bool

	var text: NSColor { ink(dark: 0.94, light: 0.88) }
	var tabTitleText: NSColor { ink(dark: 0.90, light: 0.84) }
	var urlBarText: NSColor { ink(dark: 0.62, light: 0.64) }
	var spaceHeaderText: NSColor { ink(dark: 0.48, light: 0.52) }
	var clearButtonText: NSColor { ink(dark: 0.36, light: 0.38) }
	var secondaryText: NSColor { ink(dark: 0.64, light: 0.58) }
	var mutedText: NSColor { ink(dark: 0.50, light: 0.48) }
	var placeholder: NSColor { ink(dark: 0.50, light: 0.48) }
	var toolbarIcon: NSColor { ink(dark: 0.64, light: 0.62) }
	var tabIcon: NSColor { ink(dark: 0.60, light: 0.55) }
	var closeIcon: NSColor { ink(dark: 0.68, light: 0.56) }
	var windowTint: NSColor {
		isDark
			? NSColor(srgbRed: 0.122, green: 0.122, blue: 0.125, alpha: 0.82)
			: NSColor(white: 0.96, alpha: 0.14)
	}
	var stage: NSColor { gray(dark: 0.08, light: 1) }
	var commandGlassTint: NSColor { gray(dark: 0.08, light: 0.99, alpha: 0.38) }
	var inlineURLSurface: NSColor {
		isDark
			? NSColor(srgbRed: 0.135, green: 0.135, blue: 0.145, alpha: 0.78)
			: NSColor(srgbRed: 0.985, green: 0.985, blue: 0.990, alpha: 0.82)
	}
	var commandSelection: NSColor {
		isDark
			? NSColor(srgbRed: 0.36, green: 0.36, blue: 0.38, alpha: 0.86)
			: NSColor(srgbRed: 0.84, green: 0.84, blue: 0.87, alpha: 0.92)
	}
	var commandBorder: NSColor { gray(dark: 0.32, light: 0.73, alpha: 0.9) }
	var commandText: NSColor { gray(dark: 0.94, light: 0.10) }
	var hover: NSColor { overlay(dark: 0.09, light: 0.055) }
	var selected: NSColor { overlay(dark: 0.17, light: 0.10) }
	var selectedHover: NSColor { overlay(dark: 0.21, light: 0.13) }
	var location: NSColor { overlay(dark: 0.135, light: 0.065) }
	var locationHover: NSColor { overlay(dark: 0.175, light: 0.095) }
	var closeHover: NSColor { overlay(dark: 0.12, light: 0.08) }
	var border: NSColor { overlay(dark: 0.12, light: 0.13) }
	var popoverBackground: NSColor {
		isDark ? NSColor(srgbRed: 0.141, green: 0.141, blue: 0.153, alpha: 1.0) : NSColor(white: 1.0, alpha: 1.0)
	}
	var popoverBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.13) : NSColor(white: 0.0, alpha: 0.10) }
	var stageBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.08) }
	var windowBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.11) : NSColor(white: 0.0, alpha: 0.07) }
	var stageShadowOpacity: Float { isDark ? 0.28 : 0.10 }
	var activeTabFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.235) : NSColor(white: 1.0, alpha: 0.95) }
	var activeTabHoverFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.275) : NSColor(white: 1.0, alpha: 0.99) }
	var activeTabText: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.96) : NSColor(white: 0.0, alpha: 0.90) }
	var activeTabSecondaryText: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.72) : NSColor(white: 0.0, alpha: 0.55) }
	var floatingShadowOpacity: Float { isDark ? 0.42 : 0.18 }
	var commandShadowOpacity: Float { isDark ? 0.55 : 0.20 }

	func focusRingColor(for theme: SpaceTheme) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return .controlAccentColor
		}
		return NSColor(
			srgbRed: CGFloat(min(1, max(0, primary.red))),
			green: CGFloat(min(1, max(0, primary.green))),
			blue: CGFloat(min(1, max(0, primary.blue))),
			alpha: 1.0
		)
	}

	func themeAccentColor(for theme: SpaceTheme) -> NSColor? {
		BrowserAppearance.themeAccentColor(for: theme, isDark: isDark)
	}

	func commandSelectionColor(for theme: SpaceTheme) -> NSColor {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		guard theme.style != .default,
		      clampedIntensity > 0.01,
		      let rep = BrowserAppearance.representativeThemeRGB(for: theme) else {
			return commandSelection
		}
		let hsl = BrowserAppearance.rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
		let isChromatic = hsl.saturation >= 0.04
		if isDark {
			let targetSat = isChromatic
				? min(0.36, max(0.16, hsl.saturation * 0.52)) * clampedIntensity
				: 0.0
			var targetLightness = 0.36 + 0.06 * min(1.0, max(0.0, hsl.lightness))
			var candidate = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: targetSat,
				lightness: targetLightness,
				alpha: 0.94
			)
			for _ in 0..<4 {
				let srgb = candidate.usingColorSpace(.sRGB) ?? candidate
				let lum = BrowserAppearance.relativeLuminance(
					r: Double(srgb.redComponent),
					g: Double(srgb.greenComponent),
					b: Double(srgb.blueComponent)
				)
				guard lum > 0.165 else { break }
				targetLightness = max(0.30, targetLightness - (lum - 0.155) * 0.70)
				candidate = BrowserAppearance.hslToNSColor(
					hue: hsl.hue,
					saturation: targetSat,
					lightness: targetLightness,
					alpha: 0.94
				)
			}
			return candidate
		}
		let targetSat = isChromatic
			? min(0.48, max(0.24, hsl.saturation * 0.60)) * clampedIntensity
			: 0.0
		var targetLightness = 0.48 - 0.04 * min(1.0, max(0.0, hsl.lightness))
		var candidate = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: targetSat,
			lightness: targetLightness,
			alpha: 0.94
		)
		for _ in 0..<4 {
			let srgb = candidate.usingColorSpace(.sRGB) ?? candidate
			let lum = BrowserAppearance.relativeLuminance(
				r: Double(srgb.redComponent),
				g: Double(srgb.greenComponent),
				b: Double(srgb.blueComponent)
			)
			guard lum > 0.165 else { break }
			targetLightness = max(0.30, targetLightness - (lum - 0.155) * 0.70)
			candidate = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: targetSat,
				lightness: targetLightness,
				alpha: 0.94
			)
		}
		return candidate
	}

	func commandSelectionTextColor(for theme: SpaceTheme) -> NSColor {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		guard theme.style != .default,
		      clampedIntensity > 0.01,
		      BrowserAppearance.representativeThemeRGB(for: theme) != nil else {
			return isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0)
		}
		let fill = commandSelectionColor(for: theme)
		let srgb = fill.usingColorSpace(.sRGB) ?? fill
		let lum = BrowserAppearance.relativeLuminance(
			r: Double(srgb.redComponent),
			g: Double(srgb.greenComponent),
			b: Double(srgb.blueComponent)
		)
		return lum < 0.34 ? NSColor(white: 0.98, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0)
	}

	private func gray(dark: CGFloat, light: CGFloat, alpha: CGFloat = 1) -> NSColor {
		NSColor(white: isDark ? dark : light, alpha: alpha)
	}

	private func ink(dark: CGFloat, light: CGFloat) -> NSColor {
		NSColor(white: isDark ? 1 : 0, alpha: isDark ? dark : light)
	}

	private func overlay(dark: CGFloat, light: CGFloat) -> NSColor {
		NSColor(white: isDark ? 1 : 0, alpha: isDark ? dark : light)
	}
}

enum BrowserAppearance {
	static func colors(for appearance: NSAppearance) -> BrowserColors {
		BrowserColors(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
	}

	static func resolveDeviceRGB(_ color: NSColor, appearance: NSAppearance? = nil) -> NSColor {
		var converted: NSColor?
		let resolve = {
			converted = color.usingColorSpace(.deviceRGB) ?? color.usingColorSpace(.sRGB)
		}
		if let appearance {
			appearance.performAsCurrentDrawingAppearance(resolve)
		} else if let current = NSApp?.effectiveAppearance {
			current.performAsCurrentDrawingAppearance(resolve)
		} else {
			resolve()
		}
		if let converted {
			var r: CGFloat = 0
			var g: CGFloat = 0
			var b: CGFloat = 0
			var a: CGFloat = 1
			converted.getRed(&r, green: &g, blue: &b, alpha: &a)
			return NSColor(deviceRed: r, green: g, blue: b, alpha: a)
		}
		if let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
		   let cgConverted = color.cgColor.converted(to: srgbSpace, intent: .defaultIntent, options: nil),
		   let components = cgConverted.components,
		   components.count >= 3 {
			let a = components.count >= 4 ? components[3] : cgConverted.alpha
			return NSColor(deviceRed: components[0], green: components[1], blue: components[2], alpha: a)
		}
		return NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
	}

	static func resolveSRGB(_ color: NSColor, appearance: NSAppearance? = nil) -> NSColor {
		let device = resolveDeviceRGB(color, appearance: appearance)
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 1
		device.getRed(&r, green: &g, blue: &b, alpha: &a)
		return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
	}

	static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
		func linearize(_ channel: Double) -> Double {
			let c = min(1.0, max(0.0, channel))
			return c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
		}
		return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
	}

	/// Perceptual brightness (CIE L* normalized to 0...1, derived from WCAG relative luminance).
	static func perceptualBrightness(r: Double, g: Double, b: Double) -> Double {
		let y = relativeLuminance(r: r, g: g, b: b)
		if y <= 0.008856 {
			return (903.3 * y) / 100.0
		}
		return (116.0 * cbrt(y) - 16.0) / 100.0
	}

	static func representativeThemeRGB(for theme: SpaceTheme) -> (r: Double, g: Double, b: Double)? {
		guard theme.style != .default, !theme.colors.isEmpty else {
			return nil
		}
		var totalR = 0.0
		var totalG = 0.0
		var totalB = 0.0
		for rgba in theme.colors {
			totalR += min(1.0, max(0.0, rgba.red))
			totalG += min(1.0, max(0.0, rgba.green))
			totalB += min(1.0, max(0.0, rgba.blue))
		}
		let count = Double(theme.colors.count)
		return (totalR / count, totalG / count, totalB / count)
	}

	struct ToastPalette: Equatable {
		let isDark: Bool
		let topColor: NSColor
		let bottomColor: NSColor
		let borderColor: NSColor
		let innerRimColor: NSColor
		let foregroundColor: NSColor
		let buttonTopColor: NSColor
		let buttonBottomColor: NSColor
		let buttonHoverTopColor: NSColor
		let buttonHoverBottomColor: NSColor
		let buttonPressedTopColor: NSColor
		let buttonPressedBottomColor: NSColor
		let buttonBorderColor: NSColor
		let buttonHoverBorderColor: NSColor
		let buttonInnerRimColor: NSColor
	}

	struct ArcTooltipStyle: Equatable {
		let isDark: Bool
		let background: NSColor
		let border: NSColor
		let titleText: NSColor
		let subtitleText: NSColor
		let keycapTop: NSColor
		let keycapBottom: NSColor
		let keycapBorder: NSColor
		let keycapText: NSColor
		let shadowOpacity: Double
	}

	struct PlusPopoverPalette: Equatable {
		let isDarkSurface: Bool
		let surfaceFill: NSColor
		let borderStroke: NSColor
		let dividerColor: NSColor
		let primaryText: NSColor
		let disabledText: NSColor
		let shortcutText: NSColor
		let disabledShortcutText: NSColor
		let hoverFill: NSColor
		let shadowOpacity: Double
	}

	static func rgbToHSL(r: Double, g: Double, b: Double) -> (hue: Double, saturation: Double, lightness: Double) {
		let cr = min(1.0, max(0.0, r))
		let cg = min(1.0, max(0.0, g))
		let cb = min(1.0, max(0.0, b))
		let maxC = max(cr, max(cg, cb))
		let minC = min(cr, min(cg, cb))
		let delta = maxC - minC
		let lightness = (maxC + minC) * 0.5
		var saturation = 0.0
		var hue = 0.0
		if delta > 0.0 {
			let denom = 1.0 - abs(2.0 * lightness - 1.0)
			saturation = denom > 0.0 ? min(1.0, delta / denom) : 0.0
			if maxC == cr {
				hue = ((cg - cb) / delta).truncatingRemainder(dividingBy: 6.0)
			} else if maxC == cg {
				hue = ((cb - cr) / delta) + 2.0
			} else {
				hue = ((cr - cg) / delta) + 4.0
			}
			hue /= 6.0
			if hue < 0.0 { hue += 1.0 }
		}
		return (hue, saturation, lightness)
	}

	static func hslToNSColor(
		hue: Double,
		saturation: Double,
		lightness: Double,
		alpha: Double = 1.0
	) -> NSColor {
		var h = hue.truncatingRemainder(dividingBy: 1.0)
		if h < 0.0 { h += 1.0 }
		let s = min(1.0, max(0.0, saturation))
		let l = min(1.0, max(0.0, lightness))
		let a = min(1.0, max(0.0, alpha))
		if s <= 0.0 {
			return NSColor(srgbRed: l, green: l, blue: l, alpha: a)
		}
		let c = (1.0 - abs(2.0 * l - 1.0)) * s
		let hPrime = h * 6.0
		let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
		let m = l - c * 0.5
		let (r1, g1, b1): (Double, Double, Double)
		switch Int(floor(hPrime)) % 6 {
		case 0: (r1, g1, b1) = (c, x, 0)
		case 1: (r1, g1, b1) = (x, c, 0)
		case 2: (r1, g1, b1) = (0, c, x)
		case 3: (r1, g1, b1) = (0, x, c)
		case 4: (r1, g1, b1) = (x, 0, c)
		default: (r1, g1, b1) = (c, 0, x)
		}
		return NSColor(
			srgbRed: min(1.0, max(0.0, r1 + m)),
			green: min(1.0, max(0.0, g1 + m)),
			blue: min(1.0, max(0.0, b1 + m)),
			alpha: a
		)
	}

	/// Axis 1: Chrome, popover, menu, and empty-stage glass appearance.
	/// Strictly resolves Auto/Light/Dark against macOS system appearance and never depends
	/// on Space color luminance.
	static func chromeUsesDarkAppearance(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> Bool {
		switch theme.appearance?.lowercased() {
		case "dark":
			return true
		case "light":
			return false
		default:
			let resolved = effectiveAppearance ?? NSApp?.effectiveAppearance
			return resolved?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		}
	}

	static func visualEffectAppearance(for theme: SpaceTheme) -> NSAppearance? {
		switch theme.appearance?.lowercased() {
		case "light":
			return NSAppearance(named: .aqua)
		case "dark":
			return NSAppearance(named: .darkAqua)
		default:
			return nil
		}
	}

	static func themeBaseAlpha(for theme: SpaceTheme) -> Double {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		return theme.isVibrant
			? (0.87 * clampedIntensity)
			: (0.94 * clampedIntensity)
	}

	static func calibratedThemeStopColor(
		_ rgba: ThemeColorRGBA,
		theme: SpaceTheme,
		chromeIsDark: Bool,
		baseAlpha: CGFloat
	) -> NSColor {
		let r = min(1.0, max(0.0, rgba.red))
		let g = min(1.0, max(0.0, rgba.green))
		let b = min(1.0, max(0.0, rgba.blue))
		let a = CGFloat(min(1.0, max(0.0, rgba.alpha))) * baseAlpha
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))

		// Keep vibrant mid-tone colors rich and saturated on light frosted glass instead of
		// washing out toward pale beige over bright behind-window NSVisualEffectView material.
		if theme.isVibrant && !chromeIsDark && clampedIntensity > 0.01 {
			let hsl = rgbToHSL(r: r, g: g, b: b)
			if hsl.saturation >= 0.25 && hsl.lightness >= 0.30 && hsl.lightness <= 0.78 {
				let targetSat = min(0.92, hsl.saturation + 0.08 * clampedIntensity)
				let targetLightness = max(0.24, hsl.lightness - 0.11 * clampedIntensity)
				return hslToNSColor(
					hue: hsl.hue,
					saturation: targetSat,
					lightness: targetLightness,
					alpha: Double(a)
				)
			}
		}

		// Preserve Original Arc's elevated dark charcoal floor (~#1E1E1E) for dark neutral
		// Space themes instead of crushing the sidebar backdrop to pitch-black.
		if chromeIsDark && clampedIntensity > 0.01 {
			let hsl = rgbToHSL(r: r, g: g, b: b)
			if hsl.saturation < 0.04 && hsl.lightness < 0.118 {
				return hslToNSColor(
					hue: hsl.hue,
					saturation: hsl.saturation,
					lightness: 0.118,
					alpha: Double(a)
				)
			}
		}

		return NSColor(
			srgbRed: CGFloat(r),
			green: CGFloat(g),
			blue: CGFloat(b),
			alpha: a
		)
	}

	static func backdropTintColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let isDark = chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)
		guard theme.style != .default, !theme.colors.isEmpty else {
			return BrowserColors(isDark: isDark).windowTint
		}
		// Colored themes sync NSVisualEffectView.appearance directly to SpaceTheme.appearance,
		// so no extra opaque neutral veil should stack beneath the translucent theme gradient.
		return .clear
	}

	static func bezelSurfaceLuminance(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Double {
		let baseChannel: Double = chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: effectiveAppearance
		) ? 0.18 : 0.86

		guard theme.style != .default, !theme.colors.isEmpty else {
			return relativeLuminance(r: baseChannel, g: baseChannel, b: baseChannel)
		}

		let baseAlpha = themeBaseAlpha(for: theme)

		let totalLuminance = theme.colors.reduce(0.0) { partial, rgba in
			let r = min(1.0, max(0.0, rgba.red))
			let g = min(1.0, max(0.0, rgba.green))
			let b = min(1.0, max(0.0, rgba.blue))
			let effectiveAlpha = min(1.0, max(0.0, rgba.alpha)) * baseAlpha
			let cr = r * effectiveAlpha + baseChannel * (1.0 - effectiveAlpha)
			let cg = g * effectiveAlpha + baseChannel * (1.0 - effectiveAlpha)
			let cb = b * effectiveAlpha + baseChannel * (1.0 - effectiveAlpha)
			return partial + relativeLuminance(r: cr, g: cg, b: cb)
		}
		return totalLuminance / Double(theme.colors.count)
	}

	/// Axis 2: Sidebar foreground ink and active tab card polarity.
	/// Strictly derived from the effective composited sidebar surface luminance
	/// (WCAG contrast crossover between white L=1 and black L=0: sqrt(0.0525) - 0.05 ≈ 0.179).
	/// Never hard-overridden by explicit Light or Dark mode.
	static func usesLightBezelInk(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Bool {
		bezelSurfaceLuminance(for: theme, effectiveAppearance: effectiveAppearance) < 0.179
	}

	static func themeAccentColor(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> NSColor? {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return themeAccentColor(for: theme, isDark: usesLightInk)
	}

	static func themeAccentColor(for theme: SpaceTheme, isDark: Bool) -> NSColor? {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		guard clampedIntensity > 0.01, let rep = representativeThemeRGB(for: theme) else {
			return nil
		}
		let raw = NSColor(
			srgbRed: CGFloat(rep.r),
			green: CGFloat(rep.g),
			blue: CGFloat(rep.b),
			alpha: 1.0
		)
		var hue: CGFloat = 0
		var saturation: CGFloat = 0
		var brightness: CGFloat = 0
		var alpha: CGFloat = 1
		raw.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
		guard saturation >= 0.05 else {
			return nil
		}
		let adjustedSaturation: CGFloat
		let adjustedBrightness: CGFloat
		if isDark {
			adjustedSaturation = min(0.90, max(saturation * 1.10, 0.45))
			adjustedBrightness = min(0.96, max(brightness, 0.80))
		} else {
			adjustedSaturation = min(0.92, max(saturation * 1.35, 0.58))
			adjustedBrightness = max(0.32, min(brightness, 0.56))
		}
		let tinted = NSColor(
			hue: hue,
			saturation: adjustedSaturation,
			brightness: adjustedBrightness,
			alpha: 1.0
		)
		let srgb = tinted.usingColorSpace(.sRGB) ?? tinted
		if isDark {
			let lum = relativeLuminance(
				r: Double(srgb.redComponent),
				g: Double(srgb.greenComponent),
				b: Double(srgb.blueComponent)
			)
			if lum < 0.32 {
				let lift = CGFloat(min(0.62, max(0.25, (0.38 - lum) * 1.65)))
				return NSColor(
					srgbRed: min(1.0, srgb.redComponent + (1.0 - srgb.redComponent) * lift),
					green: min(1.0, srgb.greenComponent + (1.0 - srgb.greenComponent) * lift),
					blue: min(1.0, srgb.blueComponent + (1.0 - srgb.blueComponent) * lift),
					alpha: 1.0
				)
			}
		}
		return srgb
	}

	static func stageBorderColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return NSColor(white: usesLightInk ? 1.0 : 0.0, alpha: usesLightInk ? 0.10 : 0.08)
	}

	static func windowBorderColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return BrowserColors(isDark: usesLightInk).windowBorder
	}

	static func emptyStageBackdropColors(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> [CGColor] {
		let chromeIsDark = chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		let clampedIntensity = CGFloat(min(1.0, max(0.0, theme.intensityFactor)))
		if theme.style != .default, !theme.colors.isEmpty {
			if chromeIsDark {
				let darkBase: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.18, 0.18, 0.20)
				let themeWeight: CGFloat = 0.72 * clampedIntensity
				let lift: CGFloat = 0.04 * clampedIntensity
				let alpha: CGFloat = (theme.isVibrant ? 0.40 : 0.58) * clampedIntensity
				let tinted = theme.colors.map { rgba in
					let tr = CGFloat(min(1, max(0, rgba.red)))
					let tg = CGFloat(min(1, max(0, rgba.green)))
					let tb = CGFloat(min(1, max(0, rgba.blue)))
					let r = min(1, max(0, darkBase.r * (1 - themeWeight) + tr * themeWeight + lift))
					let g = min(1, max(0, darkBase.g * (1 - themeWeight) + tg * themeWeight + lift))
					let b = min(1, max(0, darkBase.b * (1 - themeWeight) + tb * themeWeight + lift))
					return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha).cgColor
				}
				return tinted.count == 1 ? [tinted[0], tinted[0]] : tinted
			}

			let paperBase: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.94, 0.94, 0.95)
			let themeWeight: CGFloat = min(1.0, 0.80 * clampedIntensity)
			let alpha: CGFloat = (theme.isVibrant ? 0.56 : 0.66) * clampedIntensity
			let tinted = theme.colors.map { rgba in
				let calibrated = calibratedThemeStopColor(
					rgba,
					theme: theme,
					chromeIsDark: false,
					baseAlpha: 1.0
				).usingColorSpace(.sRGB) ?? NSColor(
					srgbRed: CGFloat(min(1, max(0, rgba.red))),
					green: CGFloat(min(1, max(0, rgba.green))),
					blue: CGFloat(min(1, max(0, rgba.blue))),
					alpha: 1.0
				)
				return NSColor(
					srgbRed: paperBase.r * (1 - themeWeight) + calibrated.redComponent * themeWeight,
					green: paperBase.g * (1 - themeWeight) + calibrated.greenComponent * themeWeight,
					blue: paperBase.b * (1 - themeWeight) + calibrated.blueComponent * themeWeight,
					alpha: alpha
				).cgColor
			}
			return tinted.count == 1 ? [tinted[0], tinted[0]] : tinted
		}
		let solid = chromeIsDark
			? NSColor(srgbRed: 0.18, green: 0.18, blue: 0.21, alpha: 0.26).cgColor
			: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 0.30).cgColor
		return [solid, solid]
	}

	/// Axis 3: Copy-URL toast light/dark polarity.
	/// For colored Spaces with non-zero intensity, derived strictly from the Space stops'
	/// perceptual brightness (CIE L*) independently of Auto/Light/Dark chrome appearance and
	/// sidebar WCAG ink. Falls back to chrome appearance for default or 0%-intensity themes.
	static func toastUsesDarkStyle(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> Bool {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		guard theme.style != .default, !theme.colors.isEmpty, clampedIntensity > 0.001 else {
			return chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)
		}
		let meanBrightness = theme.colors.reduce(0.0) { partial, rgba in
			let r = min(1.0, max(0.0, rgba.red))
			let g = min(1.0, max(0.0, rgba.green))
			let b = min(1.0, max(0.0, rgba.blue))
			return partial + perceptualBrightness(r: r, g: g, b: b)
		} / Double(theme.colors.count)
		return meanBrightness < 0.38
	}

	static func toastPalette(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> ToastPalette {
		let isDark = toastUsesDarkStyle(for: theme, effectiveAppearance: effectiveAppearance)
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		guard clampedIntensity > 0.001, let rep = representativeThemeRGB(for: theme) else {
			if isDark {
				return ToastPalette(
					isDark: true,
					topColor: NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 0.90),
					bottomColor: NSColor(srgbRed: 0.15, green: 0.15, blue: 0.17, alpha: 0.92),
					borderColor: NSColor.white.withAlphaComponent(0.16),
					innerRimColor: NSColor.white.withAlphaComponent(0.08),
					foregroundColor: NSColor.white.withAlphaComponent(0.96),
					buttonTopColor: NSColor(white: 0.38, alpha: 0.90),
					buttonBottomColor: NSColor(white: 0.30, alpha: 0.88),
					buttonHoverTopColor: NSColor(white: 0.46, alpha: 0.92),
					buttonHoverBottomColor: NSColor(white: 0.36, alpha: 0.90),
					buttonPressedTopColor: NSColor(white: 0.25, alpha: 0.92),
					buttonPressedBottomColor: NSColor(white: 0.29, alpha: 0.90),
					buttonBorderColor: NSColor.white.withAlphaComponent(0.24),
					buttonHoverBorderColor: NSColor.white.withAlphaComponent(0.32),
					buttonInnerRimColor: NSColor.white.withAlphaComponent(0.14)
				)
			}
			return ToastPalette(
				isDark: false,
				topColor: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 0.90),
				bottomColor: NSColor(srgbRed: 0.88, green: 0.88, blue: 0.90, alpha: 0.92),
				borderColor: NSColor.black.withAlphaComponent(0.15),
				innerRimColor: NSColor.white.withAlphaComponent(0.38),
				foregroundColor: NSColor(white: 0.04, alpha: 0.95),
				buttonTopColor: NSColor(white: 0.97, alpha: 0.96),
				buttonBottomColor: NSColor(white: 0.91, alpha: 0.95),
				buttonHoverTopColor: NSColor(white: 0.99, alpha: 0.98),
				buttonHoverBottomColor: NSColor(white: 0.94, alpha: 0.96),
				buttonPressedTopColor: NSColor(white: 0.84, alpha: 0.96),
				buttonPressedBottomColor: NSColor(white: 0.88, alpha: 0.95),
				buttonBorderColor: NSColor.black.withAlphaComponent(0.16),
				buttonHoverBorderColor: NSColor.black.withAlphaComponent(0.22),
				buttonInnerRimColor: NSColor.white.withAlphaComponent(0.55)
			)
		}

		let hsl = rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
		let isChromatic = hsl.saturation >= 0.03

		if isDark {
			let sat = isChromatic ? min(0.45, max(hsl.saturation * 1.15, 0.18)) * clampedIntensity : 0.0
			let btnSat = sat * 0.78
			return ToastPalette(
				isDark: true,
				topColor: hslToNSColor(hue: hsl.hue, saturation: sat, lightness: 0.25, alpha: 0.96),
				bottomColor: hslToNSColor(hue: hsl.hue, saturation: sat, lightness: 0.19, alpha: 0.96),
				borderColor: NSColor.white.withAlphaComponent(0.16),
				innerRimColor: NSColor.white.withAlphaComponent(0.08),
				foregroundColor: NSColor.white.withAlphaComponent(0.96),
				buttonTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.39, alpha: 0.92),
				buttonBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.32, alpha: 0.90),
				buttonHoverTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.45, alpha: 0.94),
				buttonHoverBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.37, alpha: 0.92),
				buttonPressedTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.26, alpha: 0.92),
				buttonPressedBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.30, alpha: 0.90),
				buttonBorderColor: NSColor.white.withAlphaComponent(0.22),
				buttonHoverBorderColor: NSColor.white.withAlphaComponent(0.32),
				buttonInnerRimColor: NSColor.white.withAlphaComponent(0.14)
			)
		}

		let sat = isChromatic ? min(0.78, hsl.saturation * 1.35 + 0.12) * clampedIntensity : 0.0
		let btnSat = sat * 0.86
		return ToastPalette(
			isDark: false,
			topColor: hslToNSColor(hue: hsl.hue, saturation: sat * 0.96, lightness: 0.80, alpha: 0.96),
			bottomColor: hslToNSColor(hue: hsl.hue, saturation: sat, lightness: 0.74, alpha: 0.96),
			borderColor: isChromatic
				? hslToNSColor(hue: hsl.hue, saturation: sat * 0.75, lightness: 0.56, alpha: 0.45)
				: NSColor.black.withAlphaComponent(0.15),
			innerRimColor: NSColor.white.withAlphaComponent(0.36),
			foregroundColor: NSColor(white: 0.04, alpha: 0.95),
			buttonTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.92, alpha: 0.96),
			buttonBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.87, alpha: 0.95),
			buttonHoverTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.96, alpha: 0.98),
			buttonHoverBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.91, alpha: 0.96),
			buttonPressedTopColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.82, alpha: 0.96),
			buttonPressedBottomColor: hslToNSColor(hue: hsl.hue, saturation: btnSat, lightness: 0.86, alpha: 0.95),
			buttonBorderColor: isChromatic
				? hslToNSColor(hue: hsl.hue, saturation: sat * 0.65, lightness: 0.62, alpha: 0.42)
				: NSColor.black.withAlphaComponent(0.16),
			buttonHoverBorderColor: isChromatic
				? hslToNSColor(hue: hsl.hue, saturation: sat * 0.70, lightness: 0.54, alpha: 0.54)
				: NSColor.black.withAlphaComponent(0.24),
			buttonInnerRimColor: NSColor.white.withAlphaComponent(0.55)
		)
	}

	static func plusPopoverPalette(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> PlusPopoverPalette {
		let chromeIsDark = chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		if clampedIntensity > 0.01, let rep = representativeThemeRGB(for: theme) {
			let hsl = rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
			if hsl.saturation * clampedIntensity >= 0.035 {
				// Original Arc's `+` menu uses a rich deep Space-tinted surface on chromatic
				// Spaces (e.g. deep plum `#140619` with `#5B3268` hairline divider and crisp
				// white labels on purple Spaces, deep forest on sage Spaces, deep navy on blue).
				let bgSat = min(0.72, max(0.48, hsl.saturation * 1.35)) * clampedIntensity
				let bgLightness = chromeIsDark ? 0.068 : 0.062
				let surface = hslToNSColor(
					hue: hsl.hue,
					saturation: bgSat,
					lightness: bgLightness,
					alpha: 1.0
				)
				let dividerSat = min(0.52, max(0.32, bgSat * 0.65))
				let divider = hslToNSColor(
					hue: hsl.hue,
					saturation: dividerSat,
					lightness: 0.30,
					alpha: 1.0
				)
				let border = hslToNSColor(
					hue: hsl.hue,
					saturation: min(0.46, bgSat * 0.60),
					lightness: 0.34,
					alpha: 0.45
				)
				let hover = hslToNSColor(
					hue: hsl.hue,
					saturation: min(0.52, bgSat * 0.72),
					lightness: 0.21,
					alpha: 0.88
				)
				return PlusPopoverPalette(
					isDarkSurface: true,
					surfaceFill: surface,
					borderStroke: border,
					dividerColor: divider,
					primaryText: NSColor.white.withAlphaComponent(0.96),
					disabledText: NSColor.white.withAlphaComponent(0.38),
					shortcutText: NSColor.white.withAlphaComponent(0.56),
					disabledShortcutText: NSColor.white.withAlphaComponent(0.28),
					hoverFill: hover,
					shadowOpacity: 0.48
				)
			}
		}

		if chromeIsDark {
			return PlusPopoverPalette(
				isDarkSurface: true,
				surfaceFill: NSColor(srgbRed: 0.086, green: 0.086, blue: 0.094, alpha: 1.0),
				borderStroke: NSColor.white.withAlphaComponent(0.14),
				dividerColor: NSColor.white.withAlphaComponent(0.15),
				primaryText: NSColor.white.withAlphaComponent(0.96),
				disabledText: NSColor.white.withAlphaComponent(0.38),
				shortcutText: NSColor.white.withAlphaComponent(0.54),
				disabledShortcutText: NSColor.white.withAlphaComponent(0.28),
				hoverFill: NSColor.white.withAlphaComponent(0.13),
				shadowOpacity: 0.48
			)
		}

		return PlusPopoverPalette(
			isDarkSurface: false,
			surfaceFill: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
			borderStroke: NSColor.black.withAlphaComponent(0.10),
			dividerColor: NSColor.black.withAlphaComponent(0.09),
			primaryText: NSColor(white: 0.10, alpha: 0.95),
			disabledText: NSColor(white: 0.10, alpha: 0.36),
			shortcutText: NSColor(white: 0.12, alpha: 0.50),
			disabledShortcutText: NSColor(white: 0.12, alpha: 0.28),
			hoverFill: NSColor.black.withAlphaComponent(0.07),
			shadowOpacity: 0.18
		)
	}

	static func tooltipStyle(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> ArcTooltipStyle {
		let isDark = chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		if clampedIntensity > 0.001, let rep = representativeThemeRGB(for: theme) {
			let hsl = rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
			let isChromatic = hsl.saturation >= 0.04
			if isDark {
				let bgSat = isChromatic ? min(0.55, max(hsl.saturation * 0.95, 0.22)) * clampedIntensity : 0.0
				let bg = isChromatic
					? hslToNSColor(hue: hsl.hue, saturation: bgSat, lightness: 0.15, alpha: 0.97)
					: NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 0.97)
				let keySat = isChromatic ? min(0.75, hsl.saturation * 0.85) * clampedIntensity : 0.0
				let keyTextSat = isChromatic ? min(0.50, hsl.saturation * 0.60) * clampedIntensity : 0.0
				return ArcTooltipStyle(
					isDark: true,
					background: bg,
					border: NSColor.white.withAlphaComponent(0.15),
					titleText: NSColor.white.withAlphaComponent(0.96),
					subtitleText: NSColor.white.withAlphaComponent(0.64),
					keycapTop: hslToNSColor(hue: hsl.hue, saturation: keySat, lightness: 0.94, alpha: 1.0),
					keycapBottom: hslToNSColor(hue: hsl.hue, saturation: keySat, lightness: 0.87, alpha: 1.0),
					keycapBorder: NSColor.black.withAlphaComponent(0.35),
					keycapText: isChromatic
						? hslToNSColor(hue: hsl.hue, saturation: keyTextSat, lightness: 0.12, alpha: 1.0)
						: NSColor(white: 0.10, alpha: 1.0),
					shadowOpacity: 0.38
				)
			}
			let bgSat = isChromatic ? min(0.42, hsl.saturation * 0.65) * clampedIntensity : 0.0
			let bg = isChromatic
				? hslToNSColor(hue: hsl.hue, saturation: bgSat, lightness: 0.93, alpha: 0.98)
				: NSColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 0.98)
			let keySat = isChromatic ? min(0.28, hsl.saturation * 0.45) * clampedIntensity : 0.0
			return ArcTooltipStyle(
				isDark: false,
				background: bg,
				border: NSColor.black.withAlphaComponent(0.12),
				titleText: NSColor(white: 0.09, alpha: 0.96),
				subtitleText: NSColor(white: 0.28, alpha: 0.90),
				keycapTop: hslToNSColor(hue: hsl.hue, saturation: keySat, lightness: 0.98, alpha: 1.0),
				keycapBottom: hslToNSColor(hue: hsl.hue, saturation: keySat, lightness: 0.90, alpha: 1.0),
				keycapBorder: NSColor.black.withAlphaComponent(0.28),
				keycapText: NSColor(white: 0.10, alpha: 1.0),
				shadowOpacity: 0.22
			)
		}

		if isDark {
			return ArcTooltipStyle(
				isDark: true,
				background: NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 0.97),
				border: NSColor.white.withAlphaComponent(0.15),
				titleText: NSColor.white.withAlphaComponent(0.96),
				subtitleText: NSColor.white.withAlphaComponent(0.64),
				keycapTop: NSColor(srgbRed: 0.92, green: 0.92, blue: 0.94, alpha: 1.0),
				keycapBottom: NSColor(srgbRed: 0.84, green: 0.84, blue: 0.87, alpha: 1.0),
				keycapBorder: NSColor.black.withAlphaComponent(0.35),
				keycapText: NSColor(white: 0.10, alpha: 1.0),
				shadowOpacity: 0.38
			)
		}
		return ArcTooltipStyle(
			isDark: false,
			background: NSColor(srgbRed: 0.935, green: 0.935, blue: 0.95, alpha: 0.98),
			border: NSColor.black.withAlphaComponent(0.11),
			titleText: NSColor(white: 0.10, alpha: 1.0),
			subtitleText: NSColor(white: 0.28, alpha: 1.0),
			keycapTop: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1.0),
			keycapBottom: NSColor(srgbRed: 0.90, green: 0.90, blue: 0.92, alpha: 1.0),
			keycapBorder: NSColor.black.withAlphaComponent(0.28),
			keycapText: NSColor(white: 0.11, alpha: 1.0),
			shadowOpacity: 0.22
		)
	}

	struct TrafficLightRestingStyle: Equatable {
		let usesLightInk: Bool
		let nativeButtonAlpha: CGFloat
		let coreFillColor: NSColor
		let coreStrokeColor: NSColor
	}

	static func trafficLightRestingStyle(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> TrafficLightRestingStyle {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		var baseR: CGFloat = usesLightInk ? 0.155 : 0.96
		var baseG: CGFloat = usesLightInk ? 0.155 : 0.96
		var baseB: CGFloat = usesLightInk ? 0.165 : 0.97

		if theme.style != .default, let rep = representativeThemeRGB(for: theme) {
			let blend = CGFloat(min(1.0, max(0.0, themeBaseAlpha(for: theme))))
			baseR = baseR * (1.0 - blend) + CGFloat(rep.r) * blend
			baseG = baseG * (1.0 - blend) + CGFloat(rep.g) * blend
			baseB = baseB * (1.0 - blend) + CGFloat(rep.b) * blend
		}

		if usesLightInk {
			let mixWhite: CGFloat = 0.26
			let r = min(1.0, baseR * (1.0 - mixWhite) + mixWhite)
			let g = min(1.0, baseG * (1.0 - mixWhite) + mixWhite)
			let b = min(1.0, baseB * (1.0 - mixWhite) + mixWhite)
			return TrafficLightRestingStyle(
				usesLightInk: true,
				nativeButtonAlpha: 0.001,
				coreFillColor: NSColor(srgbRed: r, green: g, blue: b, alpha: 0.94),
				coreStrokeColor: NSColor.white.withAlphaComponent(0.08)
			)
		}

		let mixBlack: CGFloat = 0.14
		let r = max(0.0, baseR * (1.0 - mixBlack))
		let g = max(0.0, baseG * (1.0 - mixBlack))
		let b = max(0.0, baseB * (1.0 - mixBlack))
		return TrafficLightRestingStyle(
			usesLightInk: false,
			nativeButtonAlpha: 0.001,
			coreFillColor: NSColor(srgbRed: r, green: g, blue: b, alpha: 0.95),
			coreStrokeColor: NSColor.black.withAlphaComponent(0.07)
		)
	}

	static func resolveTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> ResolvedSpaceTheme {
		let explicitDark: Bool?
		switch theme.appearance?.lowercased() {
		case "dark": explicitDark = true
		case "light": explicitDark = false
		default: explicitDark = nil
		}

		let clampedNoise = CGFloat(min(0.15, max(0.0, theme.noiseFactor)))

		guard theme.style != .default, !theme.colors.isEmpty else {
			return ResolvedSpaceTheme(
				style: .default,
				gradientColors: [],
				solidColor: nil,
				noiseOpacity: 0,
				prefersDarkForeground: explicitDark
			)
		}

		let baseAlpha = CGFloat(themeBaseAlpha(for: theme))
		let chromeIsDark = chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)

		let nsColors = theme.colors.map { rgba in
			calibratedThemeStopColor(
				rgba,
				theme: theme,
				chromeIsDark: chromeIsDark,
				baseAlpha: baseAlpha
			)
		}

		let inferredDark = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)

		switch theme.style {
		case .default:
			return ResolvedSpaceTheme(
				style: .default,
				gradientColors: [],
				solidColor: nil,
				noiseOpacity: 0,
				prefersDarkForeground: explicitDark
			)
		case .solid:
			let color = nsColors[0]
			return ResolvedSpaceTheme(
				style: .solid,
				gradientColors: [color],
				solidColor: color,
				noiseOpacity: clampedNoise,
				prefersDarkForeground: inferredDark
			)
		case .gradient:
			let gradient = nsColors.count == 1 ? [nsColors[0], nsColors[0]] : nsColors
			return ResolvedSpaceTheme(
				style: .gradient,
				gradientColors: gradient,
				solidColor: nil,
				noiseOpacity: clampedNoise,
				prefersDarkForeground: inferredDark
			)
		}
	}

	static func layerNoiseOpacity(for resolvedNoiseOpacity: CGFloat) -> Float {
		Float(min(0.14, max(0.0, resolvedNoiseOpacity * 0.55)))
	}

	static func applyTheme(_ resolved: ResolvedSpaceTheme,
	                       gradientLayer: CAGradientLayer,
	                       noiseLayer: CALayer,
	                       animated: Bool) {
		let disableActions = !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		CATransaction.begin()
		CATransaction.setDisableActions(disableActions)
		if !disableActions {
			CATransaction.setAnimationDuration(0.20)
		}

		let superlayerScale = noiseLayer.superlayer?.contentsScale ?? 0
		let targetScale = superlayerScale >= 1.0
			? superlayerScale
			: (NSScreen.main?.backingScaleFactor ?? 2.0)
		if targetScale >= 1.0, noiseLayer.contentsScale != targetScale {
			noiseLayer.contentsScale = targetScale
		}

		let noiseAlpha = layerNoiseOpacity(for: resolved.noiseOpacity)

		switch resolved.style {
		case .default:
			gradientLayer.isHidden = true
			gradientLayer.colors = nil
			noiseLayer.isHidden = true
			noiseLayer.opacity = 0
		case .solid:
			gradientLayer.isHidden = false
			let cgColor = (resolved.solidColor ?? .clear).cgColor
			gradientLayer.colors = [cgColor, cgColor]
			gradientLayer.startPoint = CGPoint(x: 0, y: 1)
			gradientLayer.endPoint = CGPoint(x: 1, y: 0)
			noiseLayer.isHidden = resolved.noiseOpacity <= 0
			noiseLayer.opacity = noiseAlpha
		case .gradient:
			gradientLayer.isHidden = false
			gradientLayer.colors = resolved.gradientColors.map(\.cgColor)
			gradientLayer.startPoint = CGPoint(x: 0, y: 1)
			gradientLayer.endPoint = CGPoint(x: 1, y: 0)
			noiseLayer.isHidden = resolved.noiseOpacity <= 0
			noiseLayer.opacity = noiseAlpha
		}

		CATransaction.commit()
	}

	static let noiseTileImage: NSImage = {
		let side = 256
		let half = side / 2
		let tileSize = NSSize(width: half, height: half)
		let image = NSImage(size: tileSize)

		guard let rep2x = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: side,
			pixelsHigh: side,
			bitsPerSample: 8,
			samplesPerPixel: 2,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceWhite,
			bytesPerRow: side * 2,
			bitsPerPixel: 16
		), let data2x = rep2x.bitmapData else {
			return image
		}

		// Deterministic xorshift zero-mean triangular-distributed monochrome film grain
		// at 2 pixels per point (128x128pt tile) for subtle velvety matte texture without
		// visible tile repetition or harsh binary salt-and-pepper speckles.
		var seed: UInt32 = 0x2545_F491
		func nextByte() -> Double {
			seed ^= seed << 13
			seed ^= seed >> 17
			seed ^= seed << 5
			return Double((seed >> 8) & 0xFF) / 255.0
		}
		for i in 0..<(side * side) {
			let centered = (nextByte() + nextByte()) - 1.0 // Triangular in [-1, 1], mean 0.
			let alpha = UInt8(min(255.0, max(0.0, (abs(centered) * 255.0).rounded())))
			data2x[i * 2] = centered >= 0.0 ? alpha : 0
			data2x[i * 2 + 1] = alpha
		}
		rep2x.size = tileSize
		image.addRepresentation(rep2x)

		// Dedicated 1x representation averaged 2x2 from the 2x tile so 1x displays
		// render smooth velvety matte grain without harsh aliasing.
		if let rep1x = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: half,
			pixelsHigh: half,
			bitsPerSample: 8,
			samplesPerPixel: 2,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceWhite,
			bytesPerRow: half * 2,
			bitsPerPixel: 16
		), let data1x = rep1x.bitmapData {
			for y in 0..<half {
				for x in 0..<half {
					let i0 = ((y * 2) * side + (x * 2)) * 2
					let i1 = ((y * 2) * side + (x * 2 + 1)) * 2
					let i2 = ((y * 2 + 1) * side + (x * 2)) * 2
					let i3 = ((y * 2 + 1) * side + (x * 2 + 1)) * 2
					let avgWhite = (Int(data2x[i0]) + Int(data2x[i1]) + Int(data2x[i2]) + Int(data2x[i3])) / 4
					let avgAlpha = (Int(data2x[i0 + 1]) + Int(data2x[i1 + 1]) + Int(data2x[i2 + 1]) + Int(data2x[i3 + 1])) / 4
					let dst = (y * half + x) * 2
					data1x[dst] = UInt8(avgWhite)
					data1x[dst + 1] = UInt8(avgAlpha)
				}
			}
			rep1x.size = tileSize
			image.addRepresentation(rep1x)
		}

		return image
	}()

	static let noisePatternCGColor: CGColor? = {
		guard !noiseTileImage.representations.isEmpty else { return nil }
		return NSColor(patternImage: noiseTileImage).cgColor
	}()
}
