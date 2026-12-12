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

	var text: NSColor { gray(dark: 0.86, light: 0.14) }
	var secondaryText: NSColor { gray(dark: 0.65, light: 0.40) }
	var mutedText: NSColor { gray(dark: 0.50, light: 0.46) }
	var placeholder: NSColor { gray(dark: 0.55, light: 0.46) }
	var toolbarIcon: NSColor { gray(dark: 0.72, light: 0.38) }
	var tabIcon: NSColor { gray(dark: 0.55, light: 0.43) }
	var closeIcon: NSColor { gray(dark: 0.68, light: 0.42) }
	var insertionIndicator: NSColor { gray(dark: 0.82, light: 0.30) }
	var windowTint: NSColor { gray(dark: 0.12, light: 0.91, alpha: 0.72) }
	var stage: NSColor { gray(dark: 0.08, light: 1) }
	var commandGlassTint: NSColor { gray(dark: 0.08, light: 0.99, alpha: 0.38) }
	var commandSelection: NSColor { gray(dark: 0.17, light: 0.86, alpha: 0.72) }
	var commandBorder: NSColor { gray(dark: 0.32, light: 0.73, alpha: 0.9) }
	var commandText: NSColor { gray(dark: 0.94, light: 0.10) }
	var hover: NSColor { overlay(dark: 0.09, light: 0.045) }
	var selected: NSColor { overlay(dark: 0.18, light: 0.09) }
	var selectedHover: NSColor { overlay(dark: 0.21, light: 0.12) }
	var location: NSColor { overlay(dark: 0.04, light: 0.04) }
	var locationHover: NSColor { overlay(dark: 0.07, light: 0.07) }
	var closeHover: NSColor { overlay(dark: 0.10, light: 0.07) }
	var border: NSColor { overlay(dark: 0.18, light: 0.12) }
	var popoverBackground: NSColor {
		isDark ? NSColor(srgbRed: 0.141, green: 0.141, blue: 0.153, alpha: 1.0) : NSColor(white: 1.0, alpha: 1.0)
	}
	var popoverBorder: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.13) : NSColor(white: 0.0, alpha: 0.10) }
	var bezelProgressTrack: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.14) : NSColor(white: 0.0, alpha: 0.14) }
	var bezelProgressFill: NSColor { isDark ? NSColor(white: 1.0, alpha: 0.68) : NSColor(white: 0.0, alpha: 0.65) }
	var activeTabFill: NSColor { isDark ? NSColor(white: 0.94, alpha: 0.96) : NSColor(white: 0.99, alpha: 0.96) }
	var activeTabHoverFill: NSColor { isDark ? NSColor(white: 0.97, alpha: 0.98) : NSColor(white: 1.0, alpha: 0.99) }
	var activeTabText: NSColor { NSColor(white: 0.11, alpha: 1.0) }
	var activeTabSecondaryText: NSColor { NSColor(white: 0.42, alpha: 1.0) }
	var toastFill: NSColor { isDark ? NSColor(white: 0.16, alpha: 0.94) : NSColor(white: 0.98, alpha: 0.95) }
	var toastText: NSColor { isDark ? NSColor(white: 0.95, alpha: 1.0) : NSColor(white: 0.12, alpha: 1.0) }
	var floatingShadowOpacity: Float { isDark ? 0.42 : 0.18 }
	var commandShadowOpacity: Float { isDark ? 0.55 : 0.20 }

	func bezelProgressFillColor(for theme: SpaceTheme) -> NSColor {
		guard theme.style != .default, let primary = theme.colors.first else {
			return bezelProgressFill
		}
		let ink: CGFloat = isDark ? 0.88 : 0.15
		let weight: CGFloat = 0.45
		let r = min(1, max(0, CGFloat(primary.red) * weight + ink * (1 - weight)))
		let g = min(1, max(0, CGFloat(primary.green) * weight + ink * (1 - weight)))
		let b = min(1, max(0, CGFloat(primary.blue) * weight + ink * (1 - weight)))
		return NSColor(srgbRed: r, green: g, blue: b, alpha: 0.68)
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
			? (0.35 + 0.55 * clampedIntensity)
			: (0.65 + 0.35 * clampedIntensity)

		let nsColors = theme.colors.map { rgba in
			NSColor(
				srgbRed: CGFloat(min(1, max(0, rgba.red))),
				green: CGFloat(min(1, max(0, rgba.green))),
				blue: CGFloat(min(1, max(0, rgba.blue))),
				alpha: CGFloat(min(1, max(0, rgba.alpha))) * baseAlpha
			)
		}

		let inferredDark: Bool
		if let explicitDark {
			inferredDark = explicitDark
		} else {
			let avgLuminance = theme.colors.reduce(0.0) { partial, rgba in
				partial + (0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue)
			} / Double(theme.colors.count)
			inferredDark = avgLuminance < 0.55
		}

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
			noiseLayer.opacity = Float(resolved.noiseOpacity)
		case .gradient:
			gradientLayer.isHidden = false
			gradientLayer.colors = resolved.gradientColors.map(\.cgColor)
			gradientLayer.startPoint = CGPoint(x: 0, y: 1)
			gradientLayer.endPoint = CGPoint(x: 1, y: 0)
			noiseLayer.isHidden = resolved.noiseOpacity <= 0
			noiseLayer.opacity = Float(resolved.noiseOpacity)
		}

		CATransaction.commit()
	}

	static let noisePatternCGColor: CGColor? = {
		let size = 64
		var pixels = [UInt8](repeating: 0, count: size * size)
		var state: UInt32 = 0x1357_9BDF
		for i in 0..<pixels.count {
			state = state &* 1664525 &+ 1013904223
			pixels[i] = UInt8(state >> 24)
		}
		guard let provider = CGDataProvider(data: Data(pixels) as CFData),
		      let cgImage = CGImage(
				width: size,
				height: size,
				bitsPerComponent: 8,
				bitsPerPixel: 8,
				bytesPerRow: size,
				space: CGColorSpaceCreateDeviceGray(),
				bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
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
