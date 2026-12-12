import AppKit
import SwiftUI

struct SidebarThemePickerPopover: View {
	@Binding var theme: SpaceTheme
	var onLiveChange: (SpaceTheme) -> Void
	var onCommit: ((SpaceTheme) -> Void)?

	@State private var selectedStopIndex: Int = 0
	@State private var presetPageOffset: Int = 0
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
			appearanceModeBar

			colorPad
				.frame(width: 236, height: 214)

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
				.frame(height: 32)
				.accessibilityLabel(Text("Theme Intensity"))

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
				.frame(width: 46, height: 46)
				.accessibilityLabel(Text("Theme Grain"))
			}
			.padding(.horizontal, 4)
		}
		.padding(14)
		.frame(width: 264)
		.onDisappear {
			onCommit?(theme)
		}
	}

	private var appearanceModeBar: some View {
		HStack(spacing: 10) {
			appearanceButton(symbol: "sparkles", label: "Auto Appearance", mode: nil)
			appearanceButton(symbol: "sun.max", label: "Light Appearance", mode: "light")
			appearanceButton(symbol: "moon.fill", label: "Dark Appearance", mode: "dark")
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
				.font(.system(size: 13.5, weight: .medium))
				.foregroundColor(isSelected ? .primary : .secondary)
				.frame(width: 30, height: 30)
				.background(
					RoundedRectangle(cornerRadius: 7)
						.fill(isSelected ? Color.primary.opacity(0.08) : .clear)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 7)
						.strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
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
				RoundedRectangle(cornerRadius: 12)
					.fill(padBackdropGradient)

				DottedGridView()
					.clipShape(RoundedRectangle(cornerRadius: 12))

				ForEach(Array(theme.colors.enumerated()), id: \.offset) { index, rgba in
					let point = Self.point(for: rgba, in: size)
					let isSelected = index == clampedSelectedIndex
					let diameter: CGFloat = isSelected ? 28 : 18
					Circle()
						.fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue))
						.frame(width: diameter, height: diameter)
						.overlay(
							Circle()
								.strokeBorder(Color.white, lineWidth: isSelected ? 3 : 2)
						)
						.shadow(color: Color.black.opacity(0.24), radius: 4, x: 0, y: 2)
						.position(point)
						.gesture(
							DragGesture(minimumDistance: 0)
								.onChanged { drag in
									selectedStopIndex = index
									let clampedPoint = CGPoint(
										x: min(max(12, drag.location.x), size.width - 12),
										y: min(max(12, drag.location.y), size.height - 12)
									)
									let nextColor = Self.color(at: clampedPoint, in: size, appearance: theme.appearance)
									let updated = Self.updatedTheme(theme, settingStopAt: index, to: nextColor)
									applyLiveUpdate(updated)
								}
						)
				}

				if theme.colors.isEmpty {
					Text("Click + or a swatch to add color")
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(.secondary)
						.allowsHitTesting(false)
				}

				VStack {
					Spacer()
					HStack(spacing: 14) {
						Button {
							let updated = Self.removingStop(from: theme, at: clampedSelectedIndex)
							selectedStopIndex = max(0, min(selectedStopIndex, max(0, updated.colors.count - 1)))
							applyLiveUpdate(updated)
						} label: {
							Image(systemName: "minus")
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(theme.colors.isEmpty ? .secondary.opacity(0.4) : .secondary)
								.frame(width: 24, height: 24)
								.contentShape(Circle())
						}
						.buttonStyle(.plain)
						.disabled(theme.colors.isEmpty)
						.help("Remove Color Stop")
						.accessibilityLabel(Text("Remove Color Stop"))

						Button {
							let updated = Self.addingStop(to: theme)
							selectedStopIndex = max(0, updated.colors.count - 1)
							applyLiveUpdate(updated)
						} label: {
							Image(systemName: "plus")
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(theme.colors.count >= 3 ? .secondary.opacity(0.4) : .secondary)
								.frame(width: 24, height: 24)
								.contentShape(Circle())
						}
						.buttonStyle(.plain)
						.disabled(theme.colors.count >= 3)
						.help("Add Color Stop")
						.accessibilityLabel(Text("Add Color Stop"))
					}
					.padding(.bottom, 8)
				}
			}
			.contentShape(RoundedRectangle(cornerRadius: 12))
			.onTapGesture { location in
				let clampedPoint = CGPoint(
					x: min(max(12, location.x), size.width - 12),
					y: min(max(12, location.y), size.height - 12)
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
		}
	}

	private var presetStrip: some View {
		HStack(spacing: 6) {
			Button {
				let total = Self.presetPalette.count
				presetPageOffset = (presetPageOffset - 1 + total) % total
			} label: {
				Image(systemName: "chevron.left")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 18, height: 22)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(Text("Previous Color Presets"))

			HStack(spacing: 5) {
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
								.frame(width: 18, height: 18)
								.overlay(
									Circle()
										.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
								)
						} else {
							Circle()
								.fill(Color.primary.opacity(0.08))
								.frame(width: 18, height: 18)
								.overlay(
									Circle()
										.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
								)
						}
					}
					.buttonStyle(.plain)
					.help(swatch == nil ? "Default Theme" : "Apply Color")
				}
			}

			Button {
				presetPageOffset = (presetPageOffset + 1) % Self.presetPalette.count
			} label: {
				Image(systemName: "chevron.right")
					.font(.system(size: 11, weight: .semibold))
					.foregroundColor(.secondary)
					.frame(width: 18, height: 22)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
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
			colors = [c.opacity(0.24), c.opacity(0.10)]
		} else {
			colors = theme.colors.map {
				Color(red: $0.red, green: $0.green, blue: $0.blue).opacity(0.22)
			}
		}
		return LinearGradient(colors: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
	}

	private func applyLiveUpdate(_ updated: SpaceTheme) {
		theme = updated
		onLiveChange(updated)
	}

	// MARK: - Pure Theme Helpers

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
			let ns = NSColor(srgbRed: last.red, green: last.green, blue: last.blue, alpha: 1.0)
			var h: CGFloat = 0
			var s: CGFloat = 0
			var b: CGFloat = 0
			var a: CGFloat = 1
			ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
			let shifted = NSColor(
				calibratedHue: (h + 0.35).truncatingRemainder(dividingBy: 1.0),
				saturation: max(0.45, s),
				brightness: max(0.55, b),
				alpha: 1.0
			)
			let srgb = BrowserAppearance.resolveSRGB(shifted)
			var r: CGFloat = 0
			var g: CGFloat = 0
			var bl: CGFloat = 0
			srgb.getRed(&r, green: &g, blue: &bl, alpha: &a)
			nextColor = ThemeColorRGBA(red: Double(r), green: Double(g), blue: Double(bl))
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
		let dx = point.x - center.x
		let dy = center.y - point.y
		let maxRadius = max(1, min(size.width, size.height) * 0.46)
		let radius = hypot(dx, dy)
		let saturation = min(1.0, max(0.08, radius / maxRadius))
		var angle = atan2(dy, dx) / (2 * .pi)
		if angle < 0 { angle += 1.0 }
		let brightness: CGFloat
		switch appearance?.lowercased() {
		case "dark": brightness = 0.62
		case "light": brightness = 0.94
		default: brightness = 0.88
		}
		let nsColor = NSColor(
			srgbRed: 0, green: 0, blue: 0, alpha: 1
		)
		_ = nsColor
		let hsb = NSColor(calibratedHue: angle, saturation: saturation, brightness: brightness, alpha: 1.0)
		let srgb = BrowserAppearance.resolveSRGB(hsb)
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 1
		srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
		return ThemeColorRGBA(red: Double(r), green: Double(g), blue: Double(b), alpha: 1.0)
	}

	static func point(for rgba: ThemeColorRGBA, in size: CGSize) -> CGPoint {
		let ns = NSColor(srgbRed: rgba.red, green: rgba.green, blue: rgba.blue, alpha: 1.0)
		var h: CGFloat = 0
		var s: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 1
		ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		let maxRadius = max(1, min(size.width, size.height) * 0.46)
		let radius = min(maxRadius, max(0, s * maxRadius))
		let radians = h * 2 * .pi
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		return CGPoint(
			x: center.x + cos(radians) * radius,
			y: center.y - sin(radians) * radius
		)
	}
}

private struct DottedGridView: View {
	var body: some View {
		Canvas { context, size in
			let step: CGFloat = 8
			var y: CGFloat = 8
			while y < size.height - 4 {
				var x: CGFloat = 8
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
			let thumbWidth: CGFloat = 14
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
						let wave = sin(t * .pi * 11.0) * 6.0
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
						style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
					)
					context.stroke(
						activePath,
						with: .color(Color.primary.opacity(0.50)),
						style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
					)
				}

				RoundedRectangle(cornerRadius: 7)
					.fill(Color.white)
					.frame(width: thumbWidth, height: height - 2)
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
	}
}

private struct RotaryGrainDial: View {
	@Binding var value: Double
	private let maxNoise: Double = 0.15

	var body: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let center = CGPoint(x: size.width / 2, y: size.height / 2)
			let outerRadius = min(size.width, size.height) / 2 - 2
			let normalized = min(1.0, max(0.0, value / maxNoise))
			let angle = -CGFloat.pi / 2 + CGFloat(normalized) * 2 * .pi
			let knobX = center.x + cos(angle) * (outerRadius - 2)
			let knobY = center.y + sin(angle) * (outerRadius - 2)

			ZStack {
				Canvas { context, _ in
					let dots = 20
					for i in 0..<dots {
						let theta = -CGFloat.pi / 2 + (CGFloat(i) / CGFloat(dots)) * 2 * .pi
						let dx = center.x + cos(theta) * outerRadius
						let dy = center.y + sin(theta) * outerRadius
						let active = Double(i) / Double(dots) <= normalized
						let rect = CGRect(x: dx - 1.4, y: dy - 1.4, width: 2.8, height: 2.8)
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
					.frame(width: 5, height: 10)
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
	}
}
