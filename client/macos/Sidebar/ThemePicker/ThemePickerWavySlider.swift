import AppKit
import SwiftUI

// MARK: - Wavy Intensity Slider

struct WavyIntensitySlider: View {
	@Binding var value: Double
	var isDark: Bool = false

	@State private var isHovering = false
	@State private var isDragging = false

	init(value: Binding<Double>, isDark: Bool = false) {
		self._value = value
		self.isDark = isDark
	}

	static let maxWaveAmplitude: CGFloat = 8.0
	static let waveHalfCycles: CGFloat = 11.0

	static func waveAmplitude(for value: Double) -> CGFloat {
		let clamped = min(1.0, max(0.0, value))
		return CGFloat(clamped) * maxWaveAmplitude
	}

	private var ink: Color {
		isDark ? .white : .black
	}

	var body: some View {
		GeometryReader { proxy in
			let width = max(1, proxy.size.width)
			let height = proxy.size.height
			let thumbWidth: CGFloat = 15
			let thumbHeight: CGFloat = min(38, max(30, height - 4))
			let trackPadding = thumbWidth / 2
			let usableWidth = max(1, width - thumbWidth)
			let clampedValue = min(1.0, max(0.0, value))
			let thumbX = trackPadding + CGFloat(clampedValue) * usableWidth
			let amplitude = Self.waveAmplitude(for: clampedValue)

			ZStack(alignment: .leading) {
				Canvas { context, size in
					let midY = size.height / 2
					var inactivePath = Path()
					var activePath = Path()
					if amplitude <= 0.001 {
						let start = CGPoint(x: trackPadding, y: midY)
						let end = CGPoint(x: trackPadding + usableWidth, y: midY)
						inactivePath.move(to: start)
						inactivePath.addLine(to: end)
					} else {
						let samples = Int(max(48, usableWidth * 1.5))
						for step in 0...samples {
							let t = CGFloat(step) / CGFloat(samples)
							let x = trackPadding + t * usableWidth
							let wave = sin(t * .pi * Self.waveHalfCycles) * amplitude
							let pt = CGPoint(x: x, y: midY - wave)
							if step == 0 {
								inactivePath.move(to: pt)
								activePath.move(to: pt)
							} else {
								inactivePath.addLine(to: pt)
								if t <= CGFloat(clampedValue) {
									activePath.addLine(to: pt)
								}
							}
						}
					}
					context.stroke(
						inactivePath,
						with: .color(ink.opacity(isDark ? 0.24 : 0.18)),
						style: StrokeStyle(lineWidth: 2.75, lineCap: .round, lineJoin: .round)
					)
					if clampedValue > 0.001 {
						context.stroke(
							activePath,
							with: .color(ink.opacity(isDark ? 0.68 : 0.46)),
							style: StrokeStyle(lineWidth: 2.75, lineCap: .round, lineJoin: .round)
						)
					}
				}

				Capsule(style: .continuous)
					.fill(Color.white)
					.frame(width: thumbWidth, height: thumbHeight)
					.shadow(color: Color.black.opacity(0.18), radius: 3, x: 0, y: 1.5)
					.position(x: thumbX, y: height / 2)
			}
			.contentShape(Rectangle())
			.onHover { hovering in
				isHovering = hovering
				syncCursor()
			}
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { drag in
						if !isDragging {
							isDragging = true
							syncCursor()
						}
						let normalized = (drag.location.x - trackPadding) / usableWidth
						value = Double(min(1, max(0, normalized)))
					}
					.onEnded { _ in
						isDragging = false
						syncCursor()
					}
			)
			.onDisappear {
				if isHovering || isDragging {
					isHovering = false
					isDragging = false
					NSCursor.arrow.set()
				}
			}
		}
		.accessibilityRepresentation {
			Slider(value: $value, in: 0...1) {
				Text("Theme Intensity")
			}
		}
		.accessibilityLabel(Text("Theme Intensity"))
		.accessibilityValue(Text("\(Int((min(1, max(0, value)) * 100).rounded()))%"))
	}

	private func syncCursor() {
		if isDragging {
			NSCursor.closedHand.set()
		} else if isHovering {
			NSCursor.openHand.set()
		} else {
			NSCursor.arrow.set()
		}
	}
}
