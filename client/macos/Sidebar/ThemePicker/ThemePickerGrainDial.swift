import AppKit
import SwiftUI

// MARK: - Rotary Grain Dial

struct RotaryGrainDial: View {
	@Binding var value: Double
	var isDark: Bool = false

	@State private var isHovering = false
	@State private var isDragging = false

	init(value: Binding<Double>, isDark: Bool = false) {
		self._value = value
		self.isDark = isDark
	}

	static let maxNoise: Double = 0.15
	static let dotCount: Int = 18
	static let minDotRadius: CGFloat = 1.1
	static let maxDotRadius: CGFloat = 2.15

	static func dotRadius(at index: Int) -> CGFloat {
		guard dotCount > 1 else { return minDotRadius }
		let clampedIndex = min(max(0, index), dotCount - 1)
		let t = CGFloat(clampedIndex) / CGFloat(dotCount - 1)
		return minDotRadius + (maxDotRadius - minDotRadius) * t
	}

	static func isDotActive(at index: Int, normalizedValue: Double) -> Bool {
		let clamped = min(1.0, max(0.0, normalizedValue))
		guard clamped > 0.001, dotCount > 0 else { return false }
		let dotFraction = Double(index) / Double(dotCount)
		return dotFraction <= clamped
	}

	static func previewDiscOpacity(for normalizedValue: Double) -> Double {
		let clamped = min(1.0, max(0.0, normalizedValue))
		return clamped <= 0.001 ? 0.0 : (0.06 + 0.22 * clamped)
	}

	/// Prevents unintended full-turn wrap jumps when dragging slightly past the 12:00 detent.
	static func updatedNormalizedValue(from current: Double, angleFraction: Double) -> Double {
		let cur = min(1.0, max(0.0, current))
		let next = min(1.0, max(0.0, angleFraction))
		if cur > 0.78 && next < 0.22 {
			return 1.0
		}
		if cur < 0.22 && next > 0.78 {
			return 0.0
		}
		return next
	}

	private var ink: Color {
		isDark ? .white : .black
	}

	var body: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let center = CGPoint(x: size.width / 2, y: size.height / 2)
			let outerRadius = min(size.width, size.height) / 2 - 3.0
			let discDiameter = outerRadius * 1.18
			let normalized = min(1.0, max(0.0, value / Self.maxNoise))
			let angle = -CGFloat.pi / 2 + CGFloat(normalized) * 2 * .pi
			let knobX = center.x + cos(angle) * (outerRadius - 1.5)
			let knobY = center.y + sin(angle) * (outerRadius - 1.5)
			let discOpacity = Self.previewDiscOpacity(for: normalized)

			ZStack {
				Canvas { context, _ in
					for i in 0..<Self.dotCount {
						let theta = -CGFloat.pi / 2 + (CGFloat(i) / CGFloat(Self.dotCount)) * 2 * .pi
						let dx = center.x + cos(theta) * outerRadius
						let dy = center.y + sin(theta) * outerRadius
						let r = Self.dotRadius(at: i)
						let active = Self.isDotActive(at: i, normalizedValue: normalized)
						let rect = CGRect(x: dx - r, y: dy - r, width: r * 2, height: r * 2)
						context.fill(
							Path(ellipseIn: rect),
							with: .color(
								ink.opacity(
									active
										? (isDark ? 0.76 : 0.56)
										: (isDark ? 0.24 : 0.18)
								)
							)
						)
					}
				}

				ZStack {
					if discOpacity > 0.001 {
						Circle()
							.fill(
								isDark
									? Color.black.opacity(0.18 + 0.16 * normalized)
									: Color.black.opacity(0.06 + 0.16 * normalized)
							)

						Image(nsImage: BrowserAppearance.noiseTileImage)
							.resizable(resizingMode: .tile)
							.opacity(discOpacity)
							.clipShape(Circle())
					}

					Circle()
						.strokeBorder(
							ink.opacity(normalized > 0.001 ? 0.22 : 0.18),
							lineWidth: 1.0
						)
				}
				.frame(width: discDiameter, height: discDiameter)
				.allowsHitTesting(false)

				Capsule(style: .continuous)
					.fill(Color.white)
					.frame(width: 5.5, height: 11)
					.rotationEffect(.radians(Double(angle + .pi / 2)))
					.shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)
					.position(x: knobX, y: knobY)
			}
			.overlay(
				RotaryDialScrollWheelOverlay { delta in
					let step = Double(delta) * 0.003 * Self.maxNoise
					value = min(Self.maxNoise, max(0.0, value + step))
				}
				.allowsHitTesting(false)
			)
			.contentShape(Circle())
			.onHover { hovering in
				isHovering = hovering
				syncCursor()
			}
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { drag in
						let wasDragging = isDragging
						if !isDragging {
							isDragging = true
							syncCursor()
						}
						let dx = drag.location.x - center.x
						let dy = drag.location.y - center.y
						var theta = atan2(dy, dx) + .pi / 2
						if theta < 0 { theta += 2 * .pi }
						let angleFraction = min(1.0, max(0.0, Double(theta / (2 * .pi))))
						let nextNormalized = wasDragging
							? Self.updatedNormalizedValue(from: normalized, angleFraction: angleFraction)
							: angleFraction
						value = nextNormalized * Self.maxNoise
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
			Slider(value: $value, in: 0...Self.maxNoise) {
				Text("Theme Grain")
			}
		}
		.accessibilityLabel(Text("Theme Grain"))
		.accessibilityValue(Text("\(Int((min(1, max(0, value / Self.maxNoise)) * 100).rounded()))%"))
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

private struct RotaryDialScrollWheelOverlay: NSViewRepresentable {
	let onScroll: (CGFloat) -> Void

	func makeNSView(context: Context) -> ScrollWheelMonitorView {
		let view = ScrollWheelMonitorView()
		view.onScroll = onScroll
		return view
	}

	func updateNSView(_ nsView: ScrollWheelMonitorView, context: Context) {
		nsView.onScroll = onScroll
	}

	final class ScrollWheelMonitorView: NSView {
		var onScroll: ((CGFloat) -> Void)?
		private var monitor: Any?

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let monitor {
				NSEvent.removeMonitor(monitor)
				self.monitor = nil
			}
			guard let window else { return }
			monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
				guard let self, event.window === window else { return event }
				let local = self.convert(event.locationInWindow, from: nil)
				guard self.bounds.contains(local) else { return event }
				let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
					? event.scrollingDeltaY
					: event.scrollingDeltaX
				if abs(delta) > 0.01 {
					self.onScroll?(delta)
					return nil
				}
				return event
			}
		}

		deinit {
			if let monitor {
				NSEvent.removeMonitor(monitor)
			}
		}
	}
}
