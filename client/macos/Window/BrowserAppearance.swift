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

	var text: NSColor { ink(dark: 0.92, light: 0.88) }
	var secondaryText: NSColor { ink(dark: 0.66, light: 0.58) }
	var mutedText: NSColor { ink(dark: 0.50, light: 0.48) }
	var placeholder: NSColor { ink(dark: 0.52, light: 0.48) }
	var toolbarIcon: NSColor { ink(dark: 0.72, light: 0.62) }
	var tabIcon: NSColor { ink(dark: 0.60, light: 0.55) }
	var closeIcon: NSColor { ink(dark: 0.68, light: 0.56) }
	var insertionIndicator: NSColor { gray(dark: 0.82, light: 0.30) }
	var windowTint: NSColor {
		isDark
			? NSColor(white: 0.10, alpha: 0.18)
			: NSColor(white: 0.96, alpha: 0.14)
	}
	var stage: NSColor { gray(dark: 0.08, light: 1) }
	var commandGlassTint: NSColor { gray(dark: 0.08, light: 0.99, alpha: 0.38) }
	var inlineURLSurface: NSColor {
		isDark
			? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 0.985)
			: NSColor(srgbRed: 0.988, green: 0.988, blue: 0.988, alpha: 0.985)
	}
	var commandSelection: NSColor { gray(dark: 0.17, light: 0.86, alpha: 0.72) }
	var commandBorder: NSColor { gray(dark: 0.32, light: 0.73, alpha: 0.9) }
	var commandText: NSColor { gray(dark: 0.94, light: 0.10) }
	var hover: NSColor { overlay(dark: 0.09, light: 0.055) }
	var selected: NSColor { overlay(dark: 0.17, light: 0.10) }
	var selectedHover: NSColor { overlay(dark: 0.21, light: 0.13) }
	var location: NSColor { overlay(dark: 0.10, light: 0.065) }
	var locationHover: NSColor { overlay(dark: 0.14, light: 0.095) }
	var closeHover: NSColor { overlay(dark: 0.12, light: 0.08) }
	var border: NSColor { overlay(dark: 0.16, light: 0.13) }
	var popoverBackground: NSColor {
		isDark ? NSColor(srgbRed: 0.141, green: 0.141, blue: 0.153, alpha: 1.0) : NSColor(white: 1.0, alpha: 1.0)
	}
	var popoverBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.13) : NSColor(white: 0.0, alpha: 0.10) }
	var bezelProgressTrack: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.20) : NSColor(white: 0.0, alpha: 0.20) }
	var bezelProgressFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.72) : NSColor(white: 0.0, alpha: 0.72) }
	var stageBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.08) }
	var stageFocusedPaneBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 0.0, alpha: 0.18) }
	var stageShadowOpacity: Float { isDark ? 0.28 : 0.10 }
	var activeTabFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.18) : NSColor(white: 1.0, alpha: 0.95) }
	var activeTabHoverFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 1.0, alpha: 0.99) }
	var activeTabText: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.96) : NSColor(white: 0.0, alpha: 0.90) }
	var activeTabSecondaryText: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.72) : NSColor(white: 0.0, alpha: 0.55) }
	var toastFill: NSColor { isDark ? NSColor(white: 0.16, alpha: 0.94) : NSColor(white: 0.98, alpha: 0.95) }
	var toastText: NSColor { isDark ? NSColor(white: 0.95, alpha: 1.0) : NSColor(white: 0.12, alpha: 1.0) }
	var floatingShadowOpacity: Float { isDark ? 0.42 : 0.18 }
	var commandShadowOpacity: Float { isDark ? 0.55 : 0.20 }

	func bezelProgressFillColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let usesLightInk = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return NSColor(white: usesLightInk ? 1.0 : 0.0, alpha: 0.72)
	}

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
		guard theme.style != .default, let primary = theme.colors.first else {
			return commandSelection
		}
		let base: CGFloat = isDark ? 0.18 : 0.88
		let weight: CGFloat = isDark ? 0.62 : 0.42
		let r = min(1, max(0, CGFloat(primary.red) * weight + base * (1 - weight)))
		let g = min(1, max(0, CGFloat(primary.green) * weight + base * (1 - weight)))
		let b = min(1, max(0, CGFloat(primary.blue) * weight + base * (1 - weight)))
		return NSColor(srgbRed: r, green: g, blue: b, alpha: isDark ? 0.86 : 0.78)
	}

	func commandSelectionTextColor(for theme: SpaceTheme) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return commandText
		}
		let base: CGFloat = isDark ? 0.18 : 0.88
		let weight: CGFloat = isDark ? 0.62 : 0.42
		let r = min(1, max(0, CGFloat(primary.red) * weight + base * (1 - weight)))
		let g = min(1, max(0, CGFloat(primary.green) * weight + base * (1 - weight)))
		let b = min(1, max(0, CGFloat(primary.blue) * weight + base * (1 - weight)))
		let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
		return luminance < 0.56 ? NSColor(white: 0.98, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0)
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
			? (0.20 + 0.38 * clampedIntensity)
			: (0.62 + 0.30 * clampedIntensity)
	}

	static func backdropTintColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let resolvedAppearance = effectiveAppearance ?? NSApp?.effectiveAppearance
		let colors = BrowserAppearance.colors(for: resolvedAppearance ?? NSAppearance(named: .aqua)!)
		guard theme.style != .default, !theme.colors.isEmpty else {
			switch theme.appearance?.lowercased() {
			case "dark":
				return BrowserColors(isDark: true).windowTint
			case "light":
				return BrowserColors(isDark: false).windowTint
			default:
				return colors.windowTint
			}
		}
		// Colored themes sync NSVisualEffectView.appearance directly to SpaceTheme.appearance,
		// so no extra opaque neutral veil should stack beneath the translucent theme gradient.
		return .clear
	}

	static func bezelSurfaceLuminance(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Double {
		let resolvedAppearance = effectiveAppearance ?? NSApp?.effectiveAppearance
		let systemIsDark = resolvedAppearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let baseChannel: Double
		switch theme.appearance?.lowercased() {
		case "dark": baseChannel = 0.18
		case "light": baseChannel = 0.86
		default: baseChannel = systemIsDark ? 0.18 : 0.86
		}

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

	static func usesLightBezelInk(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Bool {
		switch theme.appearance?.lowercased() {
		case "dark": return true
		case "light": return false
		default:
			// WCAG contrast crossover between white (L=1) and black (L=0): sqrt(0.0525) - 0.05 ≈ 0.179.
			return bezelSurfaceLuminance(for: theme, effectiveAppearance: effectiveAppearance) < 0.179
		}
	}

	static func themeAccentColor(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> NSColor? {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return themeAccentColor(for: theme, isDark: usesLightInk)
	}

	static func themeAccentColor(for theme: SpaceTheme, isDark: Bool) -> NSColor? {
		guard theme.style != .default, let primary = theme.colors.first else {
			return nil
		}
		let raw = NSColor(
			srgbRed: CGFloat(min(1, max(0, primary.red))),
			green: CGFloat(min(1, max(0, primary.green))),
			blue: CGFloat(min(1, max(0, primary.blue))),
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
		return tinted.usingColorSpace(.sRGB) ?? tinted
	}

	static func stageBorderColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		let usesLightInk = usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)
		return NSColor(white: usesLightInk ? 1.0 : 0.0, alpha: usesLightInk ? 0.10 : 0.08)
	}

	static func emptyStageBackdropColors(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> [CGColor] {
		let usesLightInk = usesLightBezelInk(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		let clampedIntensity = CGFloat(min(1.0, max(0.0, theme.intensityFactor)))
		if theme.style != .default, !theme.colors.isEmpty {
			if usesLightInk {
				// Cohesive dark-mode tinted stage veil: blend theme chroma richly into a soft
				// dark-lifted base so the empty canvas glows with the Space's hue and grain
				// rather than collapsing to flat neutral charcoal.
				let darkBase: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.18, 0.18, 0.20)
				let themeWeight: CGFloat = 0.38 + 0.30 * clampedIntensity
				let lift: CGFloat = 0.055
				let alpha: CGFloat = theme.isVibrant ? 0.38 : 0.64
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

			let paperBase: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.985, 0.985, 0.992)
			let themeWeight: CGFloat = 0.06 + 0.14 * clampedIntensity
			let alpha: CGFloat = theme.isVibrant ? 0.34 : 0.52
			let tinted = theme.colors.map { rgba in
				NSColor(
					srgbRed: paperBase.r * (1 - themeWeight) + CGFloat(min(1, max(0, rgba.red))) * themeWeight,
					green: paperBase.g * (1 - themeWeight) + CGFloat(min(1, max(0, rgba.green))) * themeWeight,
					blue: paperBase.b * (1 - themeWeight) + CGFloat(min(1, max(0, rgba.blue))) * themeWeight,
					alpha: alpha
				).cgColor
			}
			return tinted.count == 1 ? [tinted[0], tinted[0]] : tinted
		}
		let solid = usesLightInk
			? NSColor(srgbRed: 0.20, green: 0.20, blue: 0.23, alpha: 0.42).cgColor
			: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 0.36).cgColor
		return [solid, solid]
	}

	static func themePickerSurfaceColors(
		for theme: SpaceTheme,
		isDark: Bool
	) -> [ThemeColorRGBA] {
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		if theme.style == .default || theme.colors.isEmpty {
			let neutral = isDark
				? ThemeColorRGBA(red: 0.20, green: 0.20, blue: 0.23, alpha: 1.0)
				: ThemeColorRGBA(red: 0.96, green: 0.955, blue: 0.95, alpha: 1.0)
			return [neutral, neutral]
		}

		if isDark {
			let darkBase = (r: 0.22, g: 0.215, b: 0.23)
			let themeWeight = 0.22 + 0.72 * clampedIntensity
			let stops = theme.colors.map { rgba -> ThemeColorRGBA in
				let tr = min(1.0, max(0.0, rgba.red))
				let tg = min(1.0, max(0.0, rgba.green))
				let tb = min(1.0, max(0.0, rgba.blue))
				let lum = relativeLuminance(r: tr, g: tg, b: tb)
				// Lift deep dark colors into a luminous dark-tinted surface (matching Arc's
				// dark theme panel) while capping bright pastels so white icons remain crisp.
				var sr = tr * 0.56 + 0.30
				var sg = tg * 0.56 + 0.30
				var sb = tb * 0.56 + 0.30
				if lum > 0.35 {
					let darken = 0.56 / max(0.56, max(sr, max(sg, sb)))
					sr *= darken
					sg *= darken
					sb *= darken
				}
				return ThemeColorRGBA(
					red: min(0.68, max(0.12, darkBase.r * (1.0 - themeWeight) + sr * themeWeight)),
					green: min(0.68, max(0.12, darkBase.g * (1.0 - themeWeight) + sg * themeWeight)),
					blue: min(0.68, max(0.12, darkBase.b * (1.0 - themeWeight) + sb * themeWeight)),
					alpha: 1.0
				)
			}
			return stops.count == 1 ? [stops[0], stops[0]] : stops
		}

		let lightBase = (r: 0.985, g: 0.976, b: 0.972)
		let themeWeight = 0.04 + 0.16 * clampedIntensity
		let stops = theme.colors.map { rgba in
			let tr = min(1.0, max(0.0, rgba.red))
			let tg = min(1.0, max(0.0, rgba.green))
			let tb = min(1.0, max(0.0, rgba.blue))
			// Softly brighten deep colors in Light mode so burgundy tints to warm blush-rose
			// rather than turning muddy gray-taupe.
			let sr = min(1.0, tr * 0.72 + 0.28)
			let sg = min(1.0, tg * 0.72 + 0.28)
			let sb = min(1.0, tb * 0.72 + 0.28)
			return ThemeColorRGBA(
				red: min(1.0, max(0.0, lightBase.r * (1.0 - themeWeight) + sr * themeWeight)),
				green: min(1.0, max(0.0, lightBase.g * (1.0 - themeWeight) + sg * themeWeight)),
				blue: min(1.0, max(0.0, lightBase.b * (1.0 - themeWeight) + sb * themeWeight)),
				alpha: 1.0
			)
		}
		return stops.count == 1 ? [stops[0], stops[0]] : stops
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

		let nsColors = theme.colors.map { rgba in
			NSColor(
				srgbRed: CGFloat(min(1, max(0, rgba.red))),
				green: CGFloat(min(1, max(0, rgba.green))),
				blue: CGFloat(min(1, max(0, rgba.blue))),
				alpha: CGFloat(min(1, max(0, rgba.alpha))) * baseAlpha
			)
		}

		let inferredDark = explicitDark ?? usesLightBezelInk(for: theme, effectiveAppearance: effectiveAppearance)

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

		let layerNoiseOpacity = Float(min(1.0, max(0.0, resolved.noiseOpacity * 1.5)))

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
			noiseLayer.opacity = layerNoiseOpacity
		case .gradient:
			gradientLayer.isHidden = false
			gradientLayer.colors = resolved.gradientColors.map(\.cgColor)
			gradientLayer.startPoint = CGPoint(x: 0, y: 1)
			gradientLayer.endPoint = CGPoint(x: 1, y: 0)
			noiseLayer.isHidden = resolved.noiseOpacity <= 0
			noiseLayer.opacity = layerNoiseOpacity
		}

		CATransaction.commit()
	}

	static let noiseTileImage: NSImage = {
		let side = 128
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

		// Deterministic xorshift zero-mean premultiplied monochrome micro-grain
		// at 2 pixels per point for crisp Retina paper texture without blotching.
		var seed: UInt32 = 0x2545_F491
		for i in 0..<(side * side) {
			seed ^= seed << 13
			seed ^= seed >> 17
			seed ^= seed << 5
			let alpha = UInt8((seed >> 8) & 0xFF)
			let isLight = (seed & 1) != 0
			data2x[i * 2] = isLight ? alpha : 0
			data2x[i * 2 + 1] = alpha
		}
		rep2x.size = tileSize
		image.addRepresentation(rep2x)

		// Dedicated 1x representation subsampled from the 2x tile so 1x displays
		// render stable 1-pixel grain without resampling shimmer on redraws.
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
					let src = (y * 2 * side + x * 2) * 2
					let dst = (y * half + x) * 2
					data1x[dst] = data2x[src]
					data1x[dst + 1] = data2x[src + 1]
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
