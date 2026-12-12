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
	var windowTint: NSColor { gray(dark: 0.12, light: 0.91, alpha: 0.72) }
	var stage: NSColor { gray(dark: 0.08, light: 1) }
	var commandSurface: NSColor {
		isDark
			? NSColor(srgbRed: 0.110, green: 0.110, blue: 0.118, alpha: 0.985)
			: NSColor(srgbRed: 0.984, green: 0.984, blue: 0.984, alpha: 0.985)
	}
	var commandGlassTint: NSColor { commandSurface }
	var inlineURLSurface: NSColor {
		isDark
			? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 0.985)
			: NSColor(srgbRed: 0.988, green: 0.988, blue: 0.988, alpha: 0.985)
	}
	var commandSelection: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.15)
			: NSColor(srgbRed: 0.35, green: 0.46, blue: 0.90, alpha: 0.16)
	}
	var commandBorder: NSColor {
		isDark ? NSColor(white: 1.0, alpha: 0.12) : NSColor(white: 0.0, alpha: 0.10)
	}
	var commandText: NSColor { gray(dark: 0.95, light: 0.10) }
	var hover: NSColor { overlay(dark: 0.09, light: 0.055) }
	var selected: NSColor { overlay(dark: 0.17, light: 0.10) }
	var selectedHover: NSColor { overlay(dark: 0.21, light: 0.13) }
	var location: NSColor { overlay(dark: 0.07, light: 0.065) }
	var locationHover: NSColor { overlay(dark: 0.11, light: 0.095) }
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
	var commandShadowOpacity: Float { isDark ? 0.55 : 0.22 }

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

	func commandSelectionColor(for theme: SpaceTheme) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return commandSelection
		}
		let base: CGFloat = isDark ? 0.16 : 0.52
		let weight: CGFloat = isDark ? 0.62 : 0.60
		let r = min(1, max(0, CGFloat(primary.red) * weight + base * (1 - weight)))
		let g = min(1, max(0, CGFloat(primary.green) * weight + base * (1 - weight)))
		let b = min(1, max(0, CGFloat(primary.blue) * weight + base * (1 - weight)))
		return NSColor(srgbRed: r, green: g, blue: b, alpha: isDark ? 0.88 : 0.86)
	}

	func commandSelectionTextColor(for theme: SpaceTheme) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return commandText
		}
		let base: CGFloat = isDark ? 0.16 : 0.52
		let weight: CGFloat = isDark ? 0.62 : 0.60
		let r = min(1, max(0, Double(primary.red) * Double(weight) + Double(base) * (1 - Double(weight))))
		let g = min(1, max(0, Double(primary.green) * Double(weight) + Double(base) * (1 - Double(weight))))
		let b = min(1, max(0, Double(primary.blue) * Double(weight) + Double(base) * (1 - Double(weight))))
		let luminance = BrowserAppearance.relativeLuminance(r: r, g: g, b: b)
		return luminance < 0.36 ? NSColor(white: 0.98, alpha: 1.0) : NSColor(white: 0.08, alpha: 1.0)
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
		switch theme.appearance?.lowercased() {
		case "light":
			return NSColor(white: 0.96, alpha: 0.28)
		case "dark":
			return NSColor(white: 0.08, alpha: 0.28)
		default:
			return .clear
		}
	}

	static func bezelSurfaceLuminance(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Double {
		let resolvedAppearance = effectiveAppearance ?? NSApp?.effectiveAppearance
		let systemIsDark = resolvedAppearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let baseChannel: Double
		switch theme.appearance?.lowercased() {
		case "dark": baseChannel = 0.12
		case "light": baseChannel = 0.91
		default: baseChannel = systemIsDark ? 0.12 : 0.91
		}

		guard theme.style != .default, !theme.colors.isEmpty else {
			return relativeLuminance(r: baseChannel, g: baseChannel, b: baseChannel)
		}

		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		let baseAlpha = theme.isVibrant
			? (0.42 + 0.52 * clampedIntensity)
			: (0.72 + 0.28 * clampedIntensity)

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
		if theme.style != .default, !theme.colors.isEmpty {
			let paperBase: (r: CGFloat, g: CGFloat, b: CGFloat) = usesLightInk
				? (0.14, 0.14, 0.17)
				: (0.975, 0.975, 0.985)
			let blendWeight: CGFloat = usesLightInk ? 0.24 : 0.14
			let alpha: CGFloat = usesLightInk
				? (theme.isVibrant ? 0.46 : 0.72)
				: (theme.isVibrant ? 0.84 : 0.93)
			let tinted = theme.colors.map { rgba in
				NSColor(
					srgbRed: paperBase.r * (1 - blendWeight) + CGFloat(min(1, max(0, rgba.red))) * blendWeight,
					green: paperBase.g * (1 - blendWeight) + CGFloat(min(1, max(0, rgba.green))) * blendWeight,
					blue: paperBase.b * (1 - blendWeight) + CGFloat(min(1, max(0, rgba.blue))) * blendWeight,
					alpha: alpha
				).cgColor
			}
			return tinted.count == 1 ? [tinted[0], tinted[0]] : tinted
		}
		let solid = usesLightInk
			? NSColor(srgbRed: 0.20, green: 0.20, blue: 0.23, alpha: 0.42).cgColor
			: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 0.78).cgColor
		return [solid, solid]
	}

	static func resolveTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> ResolvedSpaceTheme {
		let explicitDark: Bool?
		switch theme.appearance?.lowercased() {
		case "dark": explicitDark = true
		case "light": explicitDark = false
		default: explicitDark = nil
		}

		let clampedIntensity = CGFloat(min(1.0, max(0.0, theme.intensityFactor)))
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

		let baseAlpha: CGFloat = theme.isVibrant
			? (0.42 + 0.52 * clampedIntensity)
			: (0.72 + 0.28 * clampedIntensity)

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
			CATransaction.setAnimationDuration(0.24)
		}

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
			noiseLayer.opacity = Float(min(1.0, resolved.noiseOpacity * 3.2))
		case .gradient:
			gradientLayer.isHidden = false
			gradientLayer.colors = resolved.gradientColors.map(\.cgColor)
			gradientLayer.startPoint = CGPoint(x: 0, y: 1)
			gradientLayer.endPoint = CGPoint(x: 1, y: 0)
			noiseLayer.isHidden = resolved.noiseOpacity <= 0
			noiseLayer.opacity = Float(min(1.0, resolved.noiseOpacity * 3.2))
		}

		CATransaction.commit()
	}

	static let noisePatternCGColor: CGColor? = {
		let size = 96
		var pixels = [UInt8](repeating: 0, count: size * size * 4)
		var state: UInt32 = 0x1357_9BDF
		for i in 0..<(size * size) {
			state = state &* 1664525 &+ 1013904223
			let sample = state >> 24
			state = state &* 1664525 &+ 1013904223
			let intensity = state >> 24
			let offset = i * 4
			// Sparse zero-mean alpha paper grain: dark and bright micro-speckles without a flat gray veil.
			if sample < 86 {
				let alpha = UInt8((UInt32(intensity) * 90) / 255)
				pixels[offset] = 0
				pixels[offset + 1] = 0
				pixels[offset + 2] = 0
				pixels[offset + 3] = alpha
			} else if sample > 178 {
				let alpha = UInt8((UInt32(intensity) * 68) / 255)
				pixels[offset] = alpha
				pixels[offset + 1] = alpha
				pixels[offset + 2] = alpha
				pixels[offset + 3] = alpha
			}
		}
		guard let provider = CGDataProvider(data: Data(pixels) as CFData),
		      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
		      let cgImage = CGImage(
				width: size,
				height: size,
				bitsPerComponent: 8,
				bitsPerPixel: 32,
				bytesPerRow: size * 4,
				space: colorSpace,
				bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
				provider: provider,
				decode: nil,
				shouldInterpolate: false,
				intent: .defaultIntent
		      ) else {
			return nil
		}
		let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
		return NSColor(patternImage: nsImage).cgColor
	}()
}
