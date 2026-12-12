import AppKit
import SwiftUI

struct SidebarThemePickerPopover: View {
	@Binding var theme: SpaceTheme
	var onLiveChange: (SpaceTheme) -> Void
	var onCommit: ((SpaceTheme) -> Void)?

	@State private var selectedStopIndex: Int = 0
	@State private var presetPageOffset: Int = 0
	@State private var hasUserEdited = false
	@Environment(\.colorScheme) private var colorScheme

	private static let presetPalette: [ThemeColorRGBA?] = [
		nil,
		ThemeColorRGBA(red: 0.91, green: 0.56, blue: 0.69),
		ThemeColorRGBA(red: 0.56, green: 0.38, blue: 0.60),
		ThemeColorRGBA(red: 0.89, green: 0.34, blue: 0.39),
		ThemeColorRGBA(red: 0.94, green: 0.52, blue: 0.33),
		ThemeColorRGBA(red: 0.94, green: 0.78, blue: 0.35),
		ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56),
		ThemeColorRGBA(red: 0.41, green: 0.67, blue: 0.84),
		ThemeColorRGBA(red: 0.37, green: 0.42, blue: 0.55),
		ThemeColorRGBA(red: 0.24, green: 0.47, blue: 0.41),
		ThemeColorRGBA(red: 0.36, green: 0.34, blue: 0.78),
		ThemeColorRGBA(red: 0.95, green: 0.16, blue: 0.49)
	]

	private let visiblePresetCount = 9

	private var visiblePresets: [ThemeColorRGBA?] {
		let total = Self.presetPalette.count
		return (0..<min(visiblePresetCount, total)).map { idx in
			Self.presetPalette[(presetPageOffset + idx) % total]
		}
	}

	private var clampedSelectedIndex: Int {
		guard !theme.colors.isEmpty else { return 0 }
		return min(max(0, selectedStopIndex), theme.colors.count - 1)
	}

	var body: some View {
		VStack(spacing: 14) {
			colorPad
				.frame(width: 276, height: 256)

			presetStrip

			HStack(spacing: 14) {
				WavyIntensitySlider(
					value: Binding(
						get: { theme.intensityFactor },
						set: { next in
							var updated = theme
							updated.intensityFactor = min(1.0, max(0.0, next))
							applyLiveUpdate(updated)
						}
					)
				)
				.frame(height: 40)

				RotaryGrainDial(
					value: Binding(
						get: { theme.noiseFactor },
						set: { next in
							var updated = theme
							updated.noiseFactor = min(0.15, max(0.0, next))
							applyLiveUpdate(updated)
						}
					)
				)
				.frame(width: 54, height: 54)
			}
			.padding(.horizontal, 4)
		}
		.padding(14)
		.frame(width: 304)
		.onDisappear {
			if hasUserEdited {
				onCommit?(theme)
			}
		}
	}

	private var appearanceModeBar: some View {
		HStack(spacing: 10) {
			appearanceButton(symbol: "sparkles", label: "Auto Appearance", mode: nil)
			appearanceButton(symbol: "sun.max", label: "Light Appearance", mode: "light")
			appearanceButton(symbol: "moon.stars", label: "Dark Appearance", mode: "dark")
		}
	}

	private func appearanceButton(symbol: String, label: String, mode: String?) -> some View {
		let isSelected = (theme.appearance?.lowercased() == mode?.lowercased())
		return Button {
			var updated = theme
			updated.appearance = mode
			applyLiveUpdate(updated)
		} label: {
			Image(systemName: symbol)
				.font(.system(size: 15, weight: .medium))
				.foregroundColor(isSelected ? .primary : .secondary)
				.frame(width: 34, height: 34)
				.background(
					RoundedRectangle(cornerRadius: 7)
						.fill(isSelected ? Color.primary.opacity(0.08) : .clear)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 7)
						.strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.75)
				)
				.contentShape(RoundedRectangle(cornerRadius: 7))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(label)
		.accessibilityLabel(Text(label))
	}

	private var colorPad: some View {
		GeometryReader { proxy in
			let size = proxy.size
			ZStack {
				ZStack {
					RoundedRectangle(cornerRadius: 14)
						.fill(padBackdropGradient)

					DottedGridView()
						.clipShape(RoundedRectangle(cornerRadius: 14))
				}
				.contentShape(RoundedRectangle(cornerRadius: 14))
				.onTapGesture { location in
					let clampedPoint = CGPoint(
						x: min(max(18, location.x), size.width - 18),
						y: min(max(18, location.y), size.height - 18)
					)
					let nextColor = Self.color(at: clampedPoint, in: size, appearance: theme.appearance)
					if theme.colors.isEmpty {
						var updated = theme
						updated.style = .solid
						updated.colors = [nextColor]
						selectedStopIndex = 0
						applyLiveUpdate(updated)
					} else {
						let updated = Self.updatedTheme(theme, settingStopAt: clampedSelectedIndex, to: nextColor)
						applyLiveUpdate(updated)
					}
				}

				if theme.colors.isEmpty {
					Text("Click + or a swatch to add color")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.secondary)
						.allowsHitTesting(false)
				}

				VStack {
					appearanceModeBar
						.padding(.top, 12)
					Spacer()
					HStack(spacing: 18) {
						Button {
							let updated = Self.removingStop(from: theme, at: clampedSelectedIndex)
							selectedStopIndex = max(0, min(selectedStopIndex, max(0, updated.colors.count - 1)))
							applyLiveUpdate(updated)
						} label: {
							Image(systemName: "minus")
								.font(.system(size: 13.5, weight: .semibold))
								.foregroundColor(theme.colors.isEmpty ? .secondary.opacity(0.4) : .secondary)
								.frame(width: 28, height: 28)
								.contentShape(Circle())
						}
						.buttonStyle(.plain)
						.focusable(false)
						.disabled(theme.colors.isEmpty)
						.help("Remove Color Stop")
						.accessibilityLabel(Text("Remove Color Stop"))

						Button {
							let updated = Self.addingStop(to: theme)
							selectedStopIndex = max(0, updated.colors.count - 1)
							applyLiveUpdate(updated)
						} label: {
							Image(systemName: "plus")
								.font(.system(size: 13.5, weight: .semibold))
								.foregroundColor(theme.colors.count >= 3 ? .secondary.opacity(0.4) : .secondary)
								.frame(width: 28, height: 28)
								.contentShape(Circle())
						}
						.buttonStyle(.plain)
						.focusable(false)
						.disabled(theme.colors.count >= 3)
						.help("Add Color Stop")
						.accessibilityLabel(Text("Add Color Stop"))
					}
					.padding(.bottom, 10)
				}

				ForEach(Array(theme.colors.enumerated()), id: \.offset) { index, rgba in
					let point = Self.point(for: rgba, in: size)
					let isSelected = index == clampedSelectedIndex
					let diameter: CGFloat = isSelected ? 34 : 22
					Circle()
						.fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue))
						.frame(width: diameter, height: diameter)
						.overlay(
							Circle()
								.strokeBorder(Color.white, lineWidth: isSelected ? 3.5 : 2.5)
						)
						.shadow(color: Color.black.opacity(0.22), radius: 4, x: 0, y: 2)
						.position(point)
						.gesture(
							DragGesture(minimumDistance: 0)
								.onChanged { drag in
									selectedStopIndex = index
									let clampedPoint = CGPoint(
										x: min(max(18, drag.location.x), size.width - 18),
										y: min(max(18, drag.location.y), size.height - 18)
									)
									let nextColor = Self.color(at: clampedPoint, in: size, appearance: theme.appearance)
									let updated = Self.updatedTheme(theme, settingStopAt: index, to: nextColor)
									applyLiveUpdate(updated)
								}
						)
				}
			}
			.clipShape(RoundedRectangle(cornerRadius: 14))
		}
	}

	private var presetStrip: some View {
		HStack(spacing: 4) {
			Button {
				let total = Self.presetPalette.count
				presetPageOffset = (presetPageOffset - 1 + total) % total
			} label: {
				Image(systemName: "chevron.left")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 16, height: 24)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.accessibilityLabel(Text("Previous Color Presets"))

			HStack(spacing: 4.5) {
				ForEach(Array(visiblePresets.enumerated()), id: \.offset) { _, swatch in
					Button {
						if let swatch {
							if theme.colors.isEmpty {
								var updated = theme
								updated.style = .solid
								updated.colors = [swatch]
								selectedStopIndex = 0
								applyLiveUpdate(updated)
							} else {
								let updated = Self.updatedTheme(theme, settingStopAt: clampedSelectedIndex, to: swatch)
								applyLiveUpdate(updated)
							}
						} else {
							var updated = theme
							updated.style = .default
							updated.colors = []
							selectedStopIndex = 0
							applyLiveUpdate(updated)
						}
					} label: {
						if let swatch {
							Circle()
								.fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
								.frame(width: 22, height: 22)
								.overlay(
									Circle()
										.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
								)
						} else {
							Circle()
								.fill(Color.primary.opacity(0.08))
								.frame(width: 22, height: 22)
								.overlay(
									Circle()
										.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
								)
						}
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help(swatch == nil ? "Default Theme" : "Apply Color")
				}
			}

			Button {
				presetPageOffset = (presetPageOffset + 1) % Self.presetPalette.count
			} label: {
				Image(systemName: "chevron.right")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 16, height: 24)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)
			.accessibilityLabel(Text("Next Color Presets"))
		}
	}

	private var padBackdropGradient: LinearGradient {
		let colors: [Color]
		if theme.colors.isEmpty {
			let base = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
			colors = [base, base]
		} else if theme.colors.count == 1 {
			let c = Color(red: theme.colors[0].red, green: theme.colors[0].green, blue: theme.colors[0].blue)
			colors = [c.opacity(0.24), c.opacity(0.08)]
		} else {
			colors = theme.colors.map {
				Color(red: $0.red, green: $0.green, blue: $0.blue).opacity(0.20)
			}
		}
		return LinearGradient(colors: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
	}

	private func applyLiveUpdate(_ updated: SpaceTheme) {
		hasUserEdited = true
		theme = updated
		onLiveChange(updated)
	}

	// MARK: - Pure Deterministic sRGB HSB Helpers

	static func hsbToRGB(hue: Double, saturation: Double, brightness: Double) -> ThemeColorRGBA {
		let h = (hue.truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0)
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

	static func updatedTheme(_ theme: SpaceTheme, settingStopAt index: Int, to color: ThemeColorRGBA) -> SpaceTheme {
		var updated = theme
		if updated.colors.isEmpty {
			updated.colors = [color]
		} else {
			let safeIndex = min(max(0, index), updated.colors.count - 1)
			updated.colors[safeIndex] = color
		}
		updated.style = updated.colors.count > 1 ? .gradient : .solid
		return updated
	}

	static func addingStop(to theme: SpaceTheme) -> SpaceTheme {
		var updated = theme
		guard updated.colors.count < 3 else { return updated }
		let nextColor: ThemeColorRGBA
		if let last = updated.colors.last {
			let hsb = rgbToHSB(last)
			nextColor = hsbToRGB(
				hue: (hsb.hue + 0.35).truncatingRemainder(dividingBy: 1.0),
				saturation: max(0.55, hsb.saturation),
				brightness: max(0.65, hsb.brightness)
			)
		} else {
			nextColor = ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56)
		}
		updated.colors.append(nextColor)
		updated.style = updated.colors.count > 1 ? .gradient : .solid
		return updated
	}

	static func removingStop(from theme: SpaceTheme, at index: Int) -> SpaceTheme {
		var updated = theme
		guard !updated.colors.isEmpty else { return updated }
		let safeIndex = min(max(0, index), updated.colors.count - 1)
		updated.colors.remove(at: safeIndex)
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
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let dx = Double(point.x - center.x)
		let dy = Double(center.y - point.y)
		let maxRadius = max(1.0, Double(min(size.width, size.height)) * 0.44)
		let radius = hypot(dx, dy)
		let saturation = min(1.0, max(0.08, radius / maxRadius))
		var hue = atan2(dy, dx) / (2.0 * .pi)
		if hue < 0.0 { hue += 1.0 }
		let brightness: Double
		switch appearance?.lowercased() {
		case "dark": brightness = 0.62
		case "light": brightness = 0.94
		default: brightness = 0.88
		}
		return hsbToRGB(hue: hue, saturation: saturation, brightness: brightness)
	}

	static func point(for rgba: ThemeColorRGBA, in size: CGSize) -> CGPoint {
		let hsb = rgbToHSB(rgba)
		let maxRadius = max(1.0, Double(min(size.width, size.height)) * 0.44)
		let radius = min(maxRadius, max(0.0, hsb.saturation * maxRadius))
		let radians = hsb.hue * 2.0 * .pi
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		return CGPoint(
			x: center.x + CGFloat(cos(radians) * radius),
			y: center.y - CGFloat(sin(radians) * radius)
		)
	}
}

private struct DottedGridView: View {
	var body: some View {
		Canvas { context, size in
			let step: CGFloat = 7
			var y: CGFloat = 7
			while y < size.height - 4 {
				var x: CGFloat = 7
				while x < size.width - 4 {
					let rect = CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)
					context.fill(Path(ellipseIn: rect), with: .color(Color.primary.opacity(0.14)))
					x += step
				}
				y += step
			}
		}
		.allowsHitTesting(false)
	}
}

private struct WavyIntensitySlider: View {
	@Binding var value: Double

	var body: some View {
		GeometryReader { proxy in
			let width = max(1, proxy.size.width)
			let height = proxy.size.height
			let thumbWidth: CGFloat = 16
			let trackPadding = thumbWidth / 2
			let usableWidth = max(1, width - thumbWidth)
			let thumbX = trackPadding + CGFloat(min(1, max(0, value))) * usableWidth

			ZStack(alignment: .leading) {
				Canvas { context, size in
					let midY = size.height / 2
					var inactivePath = Path()
					var activePath = Path()
					let samples = Int(max(24, usableWidth))
					for step in 0...samples {
						let t = CGFloat(step) / CGFloat(samples)
						let x = trackPadding + t * usableWidth
						let wave = sin(t * .pi * 11.0) * 7.5
						let pt = CGPoint(x: x, y: midY + wave)
						if step == 0 {
							inactivePath.move(to: pt)
							activePath.move(to: pt)
						} else {
							inactivePath.addLine(to: pt)
							if t <= CGFloat(value) {
								activePath.addLine(to: pt)
							}
						}
					}
					context.stroke(
						inactivePath,
						with: .color(Color.primary.opacity(0.18)),
						style: StrokeStyle(lineWidth: 2.75, lineCap: .round, lineJoin: .round)
					)
					context.stroke(
						activePath,
						with: .color(Color.primary.opacity(0.50)),
						style: StrokeStyle(lineWidth: 2.75, lineCap: .round, lineJoin: .round)
					)
				}

				RoundedRectangle(cornerRadius: 8)
					.fill(Color.white)
					.frame(width: thumbWidth, height: height)
					.shadow(color: Color.black.opacity(0.18), radius: 3, x: 0, y: 1)
					.position(x: thumbX, y: height / 2)
			}
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { drag in
						let normalized = (drag.location.x - trackPadding) / usableWidth
						value = Double(min(1, max(0, normalized)))
					}
			)
		}
		.accessibilityRepresentation {
			Slider(value: $value, in: 0...1) {
				Text("Theme Intensity")
			}
		}
		.accessibilityLabel(Text("Theme Intensity"))
		.accessibilityValue(Text("\(Int((min(1, max(0, value)) * 100).rounded()))%"))
	}
}

private struct RotaryGrainDial: View {
	@Binding var value: Double
	private let maxNoise: Double = 0.15

	var body: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let center = CGPoint(x: size.width / 2, y: size.height / 2)
			let outerRadius = min(size.width, size.height) / 2 - 2.5
			let normalized = min(1.0, max(0.0, value / maxNoise))
			let angle = -CGFloat.pi / 2 + CGFloat(normalized) * 2 * .pi
			let knobX = center.x + cos(angle) * (outerRadius - 2)
			let knobY = center.y + sin(angle) * (outerRadius - 2)

			ZStack {
				Canvas { context, _ in
					let dots = 24
					for i in 0..<dots {
						let theta = -CGFloat.pi / 2 + (CGFloat(i) / CGFloat(dots)) * 2 * .pi
						let dx = center.x + cos(theta) * outerRadius
						let dy = center.y + sin(theta) * outerRadius
						let active = Double(i) / Double(dots) <= normalized
						let rect = CGRect(x: dx - 1.5, y: dy - 1.5, width: 3.0, height: 3.0)
						context.fill(
							Path(ellipseIn: rect),
							with: .color(Color.primary.opacity(active ? 0.48 : 0.16))
						)
					}
				}

				Circle()
					.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
					.frame(width: outerRadius * 1.15, height: outerRadius * 1.15)

				Capsule()
					.fill(Color.white)
					.frame(width: 5.5, height: 11)
					.rotationEffect(.radians(Double(angle + .pi / 2)))
					.shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
					.position(x: knobX, y: knobY)
			}
			.contentShape(Circle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { drag in
						let dx = drag.location.x - center.x
						let dy = drag.location.y - center.y
						var theta = atan2(dy, dx) + .pi / 2
						if theta < 0 { theta += 2 * .pi }
						let fraction = min(1.0, max(0.0, Double(theta / (2 * .pi))))
						value = fraction * maxNoise
					}
			)
		}
		.accessibilityRepresentation {
			Slider(value: $value, in: 0...maxNoise) {
				Text("Theme Grain")
			}
		}
		.accessibilityLabel(Text("Theme Grain"))
		.accessibilityValue(Text("\(Int((min(1, max(0, value / maxNoise)) * 100).rounded()))%"))
	}
}
