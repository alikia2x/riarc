import AppKit
import SwiftUI

struct FavoriteTileRGBColor: Equatable, Sendable {
	let r: Double
	let g: Double
	let b: Double

	func color(alpha: Double = 1.0) -> Color {
		Color(.sRGB, red: r, green: g, blue: b, opacity: alpha)
	}

	func nsColor(alpha: Double = 1.0) -> NSColor {
		NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(alpha))
	}
}

struct FavoriteTileAccentPalette: Equatable, Sendable {
	enum Kind: Equatable, Sendable {
		case neutral
		case singleHue
		case multiHue
	}

	static let sectorCount = 8

	/// Neutral fallback used for missing, blank, or grayscale/monochrome favicons.
	static let neutral = FavoriteTileAccentPalette(
		kind: .neutral,
		ringColors: [],
		dominantColor: nil
	)

	let kind: Kind
	/// Eight directional sRGB stops in SwiftUI AngularGradient order:
	/// 0=right (0deg), 1=bottomRight (45deg), 2=bottom (90deg), 3=bottomLeft (135deg),
	/// 4=left (180deg), 5=topLeft (225deg), 6=top (270deg), 7=topRight (315deg).
	let ringColors: [FavoriteTileRGBColor]
	let dominantColor: FavoriteTileRGBColor?

	var isChromatic: Bool {
		kind != .neutral && ringColors.count == Self.sectorCount
	}

	func resolvedBorderStops(isDarkSurface: Bool) -> [FavoriteTileRGBColor] {
		guard isChromatic else { return [] }
		let isSingle = (kind == .singleHue)
		return ringColors.map { stop in
			let hsl = BrowserAppearance.rgbToHSL(r: stop.r, g: stop.g, b: stop.b)
			let targetSat: Double
			let targetLightness: Double
			if isDarkSurface {
				targetSat = min(0.92, max(0.56, hsl.saturation * 0.92))
				if isSingle {
					targetLightness = hsl.saturation > 0.78 ? 0.67 : 0.74
				} else {
					targetLightness = 0.76
				}
			} else {
				targetSat = min(0.86, max(0.50, hsl.saturation * 0.85))
				targetLightness = isSingle ? 0.56 : 0.58
			}
			return Self.hslToRGB(hue: hsl.hue, saturation: targetSat, lightness: targetLightness)
		}
	}

	func resolvedBorderGradientColors(isDarkSurface: Bool) -> [Color] {
		let stops = resolvedBorderStops(isDarkSurface: isDarkSurface)
		guard stops.count == Self.sectorCount else {
			if isDarkSurface {
				return [
					Color.white.opacity(0.36),
					Color.white.opacity(0.22),
					Color.white.opacity(0.18),
					Color.white.opacity(0.28),
					Color.white.opacity(0.36)
				]
			}
			return [
				Color.black.opacity(0.16),
				Color.black.opacity(0.10),
				Color.black.opacity(0.09),
				Color.black.opacity(0.13),
				Color.black.opacity(0.16)
			]
		}
		let alpha = isDarkSurface ? 0.94 : 0.82
		var colors = stops.map { $0.color(alpha: alpha) }
		colors.append(stops[0].color(alpha: alpha))
		return colors
	}

	func resolvedBorderCGColors(isDarkSurface: Bool) -> [CGColor] {
		let stops = resolvedBorderStops(isDarkSurface: isDarkSurface)
		guard stops.count == Self.sectorCount else {
			if isDarkSurface {
				return [
					NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.36).cgColor,
					NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22).cgColor,
					NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18).cgColor,
					NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28).cgColor,
					NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.36).cgColor
				]
			}
			return [
				NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.16).cgColor,
				NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10).cgColor,
				NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09).cgColor,
				NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.13).cgColor,
				NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.16).cgColor
			]
		}
		let alpha = isDarkSurface ? 0.94 : 0.82
		var colors = stops.map { $0.nsColor(alpha: alpha).cgColor }
		colors.append(stops[0].nsColor(alpha: alpha).cgColor)
		return colors
	}

	func resolvedInteriorCornerNSColors(
		isDarkSurface: Bool
	) -> (topLeading: NSColor, topTrailing: NSColor, bottomTrailing: NSColor, bottomLeading: NSColor)? {
		guard isChromatic else { return nil }
		let alpha = isDarkSurface ? 0.25 : 0.14
		func tintColor(for stop: FavoriteTileRGBColor) -> NSColor {
			let hsl = BrowserAppearance.rgbToHSL(r: stop.r, g: stop.g, b: stop.b)
			let sat = min(0.58, max(0.28, hsl.saturation * 0.64))
			let lightness = isDarkSurface ? 0.70 : 0.74
			return Self.hslToRGB(hue: hsl.hue, saturation: sat, lightness: lightness).nsColor(alpha: alpha)
		}
		return (
			topLeading: tintColor(for: ringColors[5]),
			topTrailing: tintColor(for: ringColors[7]),
			bottomTrailing: tintColor(for: ringColors[1]),
			bottomLeading: tintColor(for: ringColors[3])
		)
	}

	func resolvedInteriorCornerColors(
		isDarkSurface: Bool
	) -> (topLeading: Color, topTrailing: Color, bottomTrailing: Color, bottomLeading: Color)? {
		guard isChromatic else { return nil }
		let alpha = isDarkSurface ? 0.25 : 0.14
		func tintColor(for stop: FavoriteTileRGBColor) -> Color {
			let hsl = BrowserAppearance.rgbToHSL(r: stop.r, g: stop.g, b: stop.b)
			let sat = min(0.58, max(0.28, hsl.saturation * 0.64))
			let lightness = isDarkSurface ? 0.70 : 0.74
			return Self.hslToRGB(hue: hsl.hue, saturation: sat, lightness: lightness).color(alpha: alpha)
		}
		// ringColors indices: 1=bottomRight, 3=bottomLeft, 5=topLeft, 7=topRight.
		return (
			topLeading: tintColor(for: ringColors[5]),
			topTrailing: tintColor(for: ringColors[7]),
			bottomTrailing: tintColor(for: ringColors[1]),
			bottomLeading: tintColor(for: ringColors[3])
		)
	}

	static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> FavoriteTileRGBColor {
		let ns = BrowserAppearance.hslToNSColor(
			hue: hue,
			saturation: saturation,
			lightness: lightness,
			alpha: 1.0
		)
		let srgb = ns.usingColorSpace(.sRGB) ?? ns
		return FavoriteTileRGBColor(
			r: Double(srgb.redComponent),
			g: Double(srgb.greenComponent),
			b: Double(srgb.blueComponent)
		)
	}
}

enum FaviconMonochromeTone: Equatable, Sendable {
	case none
	case dark
	case light

	func needsTemplateAdaptation(isDarkSurface: Bool) -> Bool {
		switch self {
		case .dark:
			return isDarkSurface
		case .light:
			return !isDarkSurface
		case .none:
			return false
		}
	}
}

final class FavoriteFaviconColorAnalyzer {
	private struct CachedAnalysis {
		let palette: FavoriteTileAccentPalette
		let monochromeTone: FaviconMonochromeTone
	}

	private final class AnalysisBox: NSObject {
		let analysis: CachedAnalysis
		init(_ analysis: CachedAnalysis) {
			self.analysis = analysis
		}
	}

	private static let sampleDimension = 16
	private static let hueBinCount = 12
	private static let cacheLock = NSLock()
	private static let cache: NSCache<NSImage, AnalysisBox> = {
		let store = NSCache<NSImage, AnalysisBox>()
		store.countLimit = 128
		return store
	}()
	private(set) static var extractionCount: Int = 0

	static func clearCache() {
		cacheLock.lock()
		cache.removeAllObjects()
		extractionCount = 0
		cacheLock.unlock()
	}

	static func palette(for image: NSImage?) -> FavoriteTileAccentPalette {
		guard let image else { return .neutral }
		return cachedAnalysis(for: image).palette
	}

	static func monochromeTone(for image: NSImage?) -> FaviconMonochromeTone {
		guard let image else { return .none }
		return cachedAnalysis(for: image).monochromeTone
	}

	private static func cachedAnalysis(for image: NSImage) -> CachedAnalysis {
		cacheLock.lock()
		if let cached = cache.object(forKey: image) {
			cacheLock.unlock()
			return cached.analysis
		}
		cacheLock.unlock()

		let extracted = extractAnalysis(from: image)

		cacheLock.lock()
		cache.setObject(AnalysisBox(extracted), forKey: image)
		extractionCount += 1
		cacheLock.unlock()
		return extracted
	}

	static func extractPalette(from image: NSImage) -> FavoriteTileAccentPalette {
		extractAnalysis(from: image).palette
	}

	private static func extractAnalysis(from image: NSImage) -> CachedAnalysis {
		let dim = sampleDimension
		var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
		guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
		      let context = CGContext(
		      	data: &pixels,
		      	width: dim,
		      	height: dim,
		      	bitsPerComponent: 8,
		      	bytesPerRow: dim * 4,
		      	space: colorSpace,
		      	bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		      ) else {
			return CachedAnalysis(palette: .neutral, monochromeTone: .none)
		}

		// Flip coordinate system so byte row 0 corresponds to visual top of the favicon.
		context.translateBy(x: 0, y: CGFloat(dim))
		context.scaleBy(x: 1, y: -1)
		context.interpolationQuality = .medium

		let graphicsContext = NSGraphicsContext(cgContext: context, flipped: true)
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = graphicsContext
		image.draw(
			in: NSRect(x: 0, y: 0, width: dim, height: dim),
			from: .zero,
			operation: .copy,
			fraction: 1.0,
			respectFlipped: true,
			hints: nil
		)
		NSGraphicsContext.restoreGraphicsState()

		struct ChromaticSample {
			let r: Double
			let g: Double
			let b: Double
			let hue: Double
			let weight: Double
			let angle: Double
			let bin: Int
		}

		var samples: [ChromaticSample] = []
		samples.reserveCapacity(dim * dim)
		var hueHistogram = [Double](repeating: 0, count: hueBinCount)
		var totalWeight = 0.0
		var opaqueWeight = 0.0
		var achromaticWeight = 0.0
		var weightedLuminance = 0.0
		var darkWeight = 0.0
		var lightWeight = 0.0
		let center = Double(dim) * 0.5

		for row in 0..<dim {
			for col in 0..<dim {
				let offset = (row * dim + col) * 4
				let a = Double(pixels[offset + 3]) / 255.0
				guard a >= 0.20 else { continue }
				let r = min(1.0, (Double(pixels[offset]) / 255.0) / a)
				let g = min(1.0, (Double(pixels[offset + 1]) / 255.0) / a)
				let b = min(1.0, (Double(pixels[offset + 2]) / 255.0) / a)

				opaqueWeight += a
				let chroma = max(r, max(g, b)) - min(r, min(g, b))
				if chroma <= 0.14 {
					achromaticWeight += a
				}
				let luminance = BrowserAppearance.relativeLuminance(r: r, g: g, b: b)
				weightedLuminance += luminance * a
				if luminance <= 0.22 {
					darkWeight += a
				}
				if luminance >= 0.72 {
					lightWeight += a
				}

				guard a >= 0.25 else { continue }
				let hsl = BrowserAppearance.rgbToHSL(r: r, g: g, b: b)
				guard hsl.saturation >= 0.16, hsl.lightness >= 0.08, hsl.lightness <= 0.94 else {
					continue
				}
				let weight = a * (0.35 + 0.65 * hsl.saturation)
				let dx = (Double(col) + 0.5) - center
				let dy = (Double(row) + 0.5) - center
				var angle = atan2(dy, dx)
				if angle < 0 { angle += 2.0 * Double.pi }
				let bin = Int(floor(hsl.hue * Double(hueBinCount))) % hueBinCount

				samples.append(
					ChromaticSample(
						r: r,
						g: g,
						b: b,
						hue: hsl.hue,
						weight: weight,
						angle: angle,
						bin: bin
					)
				)
				hueHistogram[bin] += weight
				totalWeight += weight
			}
		}

		let monochromeTone: FaviconMonochromeTone = {
			let pixelCapacity = Double(dim * dim)
			guard opaqueWeight >= 4.0,
			      opaqueWeight / pixelCapacity <= 0.82,
			      achromaticWeight / opaqueWeight >= 0.94 else {
				return .none
			}
			let avgLuminance = weightedLuminance / opaqueWeight
			if avgLuminance <= 0.16 && darkWeight / opaqueWeight >= 0.88 {
				return .dark
			}
			if avgLuminance >= 0.80 && lightWeight / opaqueWeight >= 0.88 {
				return .light
			}
			return .none
		}()

		guard totalWeight >= 2.2, !samples.isEmpty else {
			return CachedAnalysis(palette: .neutral, monochromeTone: monochromeTone)
		}

		var peakBin = 0
		var peakClusterWeight = -1.0
		for bin in 0..<hueBinCount {
			let prev = (bin + hueBinCount - 1) % hueBinCount
			let next = (bin + 1) % hueBinCount
			let cluster = hueHistogram[prev] + hueHistogram[bin] + hueHistogram[next]
			if cluster > peakClusterWeight {
				peakClusterWeight = cluster
				peakBin = bin
			}
		}

		let dominantCoverage = peakClusterWeight / totalWeight
		let dominantColor = weightedColor(
			from: samples.filter { circularBinDistance($0.bin, peakBin) <= 1 }.map { ($0.r, $0.g, $0.b, $0.weight) }
		) ?? weightedColor(from: samples.map { ($0.r, $0.g, $0.b, $0.weight) }) ?? FavoriteTileRGBColor(r: 0.5, g: 0.5, b: 0.5)

		if dominantCoverage >= 0.80 {
			let stops = Array(repeating: dominantColor, count: FavoriteTileAccentPalette.sectorCount)
			return CachedAnalysis(
				palette: FavoriteTileAccentPalette(
					kind: .singleHue,
					ringColors: stops,
					dominantColor: dominantColor
				),
				monochromeTone: monochromeTone
			)
		}

		// Multi-hue favicon: sample each of the 8 angular sectors using the strongest local hue
		// cluster within that sector so opposing hues stay vivid and never average to gray/brown.
		let sectorCount = FavoriteTileAccentPalette.sectorCount
		var rawSectorColors: [FavoriteTileRGBColor?] = Array(repeating: nil, count: sectorCount)

		for sector in 0..<sectorCount {
			let sectorAngle = Double(sector) * (2.0 * Double.pi / Double(sectorCount))
			var localBins = [Double](repeating: 0, count: hueBinCount)
			var sectorSamples: [(sample: ChromaticSample, w: Double)] = []
			var localTotal = 0.0

			for sample in samples {
				let delta = angularDistance(sample.angle, sectorAngle)
				guard delta <= (Double.pi * 0.42) else { continue }
				let angularFactor = pow(max(0.0, cos(delta * 1.1)), 2.0)
				let w = sample.weight * angularFactor
				guard w > 0.0001 else { continue }
				localBins[sample.bin] += w
				localTotal += w
				sectorSamples.append((sample, w))
			}

			guard localTotal > 0.05 else { continue }

			var bestLocalBin = 0
			var bestLocalCluster = -1.0
			for bin in 0..<hueBinCount {
				let prev = (bin + hueBinCount - 1) % hueBinCount
				let next = (bin + 1) % hueBinCount
				let cluster = localBins[prev] + localBins[bin] + localBins[next]
				if cluster > bestLocalCluster {
					bestLocalCluster = cluster
					bestLocalBin = bin
				}
			}

			var sumR = 0.0
			var sumG = 0.0
			var sumB = 0.0
			var sumW = 0.0
			for entry in sectorSamples where circularBinDistance(entry.sample.bin, bestLocalBin) <= 1 {
				sumR += entry.sample.r * entry.w
				sumG += entry.sample.g * entry.w
				sumB += entry.sample.b * entry.w
				sumW += entry.w
			}
			if sumW > 0.0001 {
				rawSectorColors[sector] = FavoriteTileRGBColor(
					r: sumR / sumW,
					g: sumG / sumW,
					b: sumB / sumW
				)
			}
		}

		// Fill any sparse/empty angular sector from nearest populated neighbors.
		var filled = [FavoriteTileRGBColor](repeating: dominantColor, count: sectorCount)
		for sector in 0..<sectorCount {
			if let direct = rawSectorColors[sector] {
				filled[sector] = direct
				continue
			}
			var found: FavoriteTileRGBColor?
			for offset in 1...(sectorCount / 2) {
				let left = rawSectorColors[(sector - offset + sectorCount) % sectorCount]
				let right = rawSectorColors[(sector + offset) % sectorCount]
				if let l = left, let r = right {
					found = FavoriteTileRGBColor(
						r: (l.r + r.r) * 0.5,
						g: (l.g + r.g) * 0.5,
						b: (l.b + r.b) * 0.5
					)
					break
				} else if let l = left {
					found = l
					break
				} else if let r = right {
					found = r
					break
				}
			}
			filled[sector] = found ?? dominantColor
		}

		// Gentle cyclic smoothing so transitions around the rounded border feel continuous.
		var smoothed = [FavoriteTileRGBColor](repeating: dominantColor, count: sectorCount)
		for sector in 0..<sectorCount {
			let prev = filled[(sector - 1 + sectorCount) % sectorCount]
			let curr = filled[sector]
			let next = filled[(sector + 1) % sectorCount]
			smoothed[sector] = FavoriteTileRGBColor(
				r: curr.r * 0.76 + (prev.r + next.r) * 0.12,
				g: curr.g * 0.76 + (prev.g + next.g) * 0.12,
				b: curr.b * 0.76 + (prev.b + next.b) * 0.12
			)
		}

		return CachedAnalysis(
			palette: FavoriteTileAccentPalette(
				kind: .multiHue,
				ringColors: smoothed,
				dominantColor: dominantColor
			),
			monochromeTone: monochromeTone
		)
	}

	private static func circularBinDistance(_ a: Int, _ b: Int) -> Int {
		let raw = abs(a - b)
		return min(raw, hueBinCount - raw)
	}

	private static func angularDistance(_ a: Double, _ b: Double) -> Double {
		let raw = abs(a - b)
		return min(raw, 2.0 * Double.pi - raw)
	}

	private static func weightedColor(
		from samples: [(r: Double, g: Double, b: Double, weight: Double)]
	) -> FavoriteTileRGBColor? {
		var sumR = 0.0
		var sumG = 0.0
		var sumB = 0.0
		var sumW = 0.0
		for s in samples {
			sumR += s.r * s.weight
			sumG += s.g * s.weight
			sumB += s.b * s.weight
			sumW += s.weight
		}
		guard sumW > 0.0001 else { return nil }
		return FavoriteTileRGBColor(r: sumR / sumW, g: sumG / sumW, b: sumB / sumW)
	}
}
