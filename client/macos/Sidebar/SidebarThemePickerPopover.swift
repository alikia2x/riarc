import AppKit
import QuartzCore
import SwiftUI

struct SidebarThemePickerPopover: View {
	@Binding var theme: SpaceTheme
	var onLiveChange: (SpaceTheme) -> Void
	var onCommit: ((SpaceTheme) -> Void)?

	@State private var rig: ThemePolarRig
	@State private var stopIDs: [UUID]
	@State private var bornStop: (id: UUID, from: CGPoint)?
	@State private var presetPage: Int
	@State private var hasUserEdited = false
	@State private var overHandle = false
	@State private var isDraggingPad = false
	@State private var activeCursor: PadCursor = .none
	@State private var lastEmittedColors: [ThemeColorRGBA]?
	@State private var pendingCloseUpWorkItem: DispatchWorkItem?
	@State private var closeUpToken: UInt64 = 0
	@State private var isDismissed = false
	@State private var hoveredAppearanceMode: String?
	@State private var isHoveringAuto = false
	@State private var hoveredStopControl: StopControlButton?
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private enum PadCursor {
		case none
		case open
		case closed
	}

	private enum StopControlButton {
		case remove
		case add
	}

	static let wheelRadiusRatio: Double = 0.45
	static let panelWidth: CGFloat = 286
	static let panelCornerRadius: CGFloat = 16
	private static let padWidth: CGFloat = 270
	private static let padHeight: CGFloat = 264
	private static let padCornerRadius: CGFloat = 11
	private static let primaryHandleDiameter: CGFloat = 36
	private static let secondaryHandleDiameter: CGFloat = 22
	private static let presetSettleSpring = Animation.spring(response: 0.27, dampingFraction: 0.65)
	private static let partSpring = Animation.spring(response: 0.22, dampingFraction: 0.74)
	private static let promotionSpring = Animation.spring(response: 0.20, dampingFraction: 0.72)

	init(
		theme: Binding<SpaceTheme>,
		onLiveChange: @escaping (SpaceTheme) -> Void,
		onCommit: ((SpaceTheme) -> Void)? = nil
	) {
		self._theme = theme
		self.onLiveChange = onLiveChange
		self.onCommit = onCommit
		let initial = theme.wrappedValue
		let initialRig = ThemePolarRig(colors: initial.colors)
		self._rig = State(initialValue: initialRig)
		self._stopIDs = State(initialValue: initialRig.stops.map { _ in UUID() })
		self._presetPage = State(initialValue: ThemePresetCatalog.initialPage(for: initial))
	}

	private var panelIsDark: Bool {
		Self.resolvedPanelIsDark(
			for: theme,
			systemColorScheme: SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		)
	}

	static func resolvedPanelIsDark(for theme: SpaceTheme, systemColorScheme: ColorScheme) -> Bool {
		let appearance = NSAppearance(named: systemColorScheme == .dark ? .darkAqua : .aqua)
		return BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: appearance)
	}

	private var foregroundInk: Color {
		panelIsDark ? .white : .black
	}

	private var frostedSheenColor: Color {
		panelIsDark ? Color.black.opacity(0.06) : Color.white.opacity(0.14)
	}

	var body: some View {
		VStack(spacing: 0) {
			colorPad
				.frame(width: Self.padWidth, height: Self.padHeight)
				.padding(.top, 8)
				.padding(.horizontal, 8)

			ThemePresetStrip(
				page: $presetPage,
				isDark: panelIsDark,
				onSelectPreset: { preset in
					applyPreset(preset)
				},
				onSelectDefault: {
					applyDefaultTheme()
				}
			)
			.padding(.horizontal, 10)
			.padding(.top, 12)

			HStack(spacing: 12) {
				WavyIntensitySlider(
					value: Binding(
						get: { theme.intensityFactor },
						set: { next in
							var updated = theme
							updated.intensityFactor = min(1.0, max(0.0, next))
							applyLiveUpdate(updated)
						}
					),
					isDark: panelIsDark
				)
				.frame(height: 44)

				RotaryGrainDial(
					value: Binding(
						get: { theme.noiseFactor },
						set: { next in
							var updated = theme
							updated.noiseFactor = min(RotaryGrainDial.maxNoise, max(0.0, next))
							applyLiveUpdate(updated)
						}
					),
					isDark: panelIsDark
				)
				.frame(width: 56, height: 56)
			}
			.padding(.horizontal, 14)
			.padding(.top, 10)
			.padding(.bottom, 12)
		}
		.frame(width: Self.panelWidth)
		.background(
			ZStack {
				ThemePickerFrostedGlassBackground(
					isDark: panelIsDark,
					cornerRadius: Self.panelCornerRadius
				)

				RoundedRectangle(cornerRadius: Self.panelCornerRadius, style: .continuous)
					.fill(frostedSheenColor)
					.allowsHitTesting(false)
			}
		)
		.overlay(
			RoundedRectangle(cornerRadius: Self.panelCornerRadius, style: .continuous)
				.strokeBorder(
					panelIsDark ? Color.white.opacity(0.14) : Color.white.opacity(0.55),
					lineWidth: 0.5
				)
				.padding(0.5)
				.allowsHitTesting(false)
		)
		.overlay(
			RoundedRectangle(cornerRadius: Self.panelCornerRadius, style: .continuous)
				.strokeBorder(
					panelIsDark ? Color.black.opacity(0.45) : Color.black.opacity(0.14),
					lineWidth: 0.75
				)
				.allowsHitTesting(false)
		)
		.preferredColorScheme(panelIsDark ? .dark : .light)
		.onValueChange(of: theme.colors) { newColors in
			syncFromExternalColors(newColors)
		}
		.onAppear {
			isDismissed = false
		}
		.onDisappear {
			isDismissed = true
			cancelPendingCloseUp()
			resetCursor()
			if hasUserEdited {
				onCommit?(theme)
			}
		}
	}

	private var appearanceModeBar: some View {
		HStack(spacing: 8) {
			appearanceButton(symbol: "sparkles", label: "Automatic Appearance", mode: nil)
			appearanceButton(symbol: "sun.max.fill", label: "Light Appearance", mode: "light")
			appearanceButton(symbol: "moon.stars.fill", label: "Dark Appearance", mode: "dark")
		}
	}

	private func appearanceButton(symbol: String, label: String, mode: String?) -> some View {
		let isSelected = (theme.appearance?.lowercased() == mode?.lowercased())
		let isHovered = mode == nil ? isHoveringAuto : (hoveredAppearanceMode == mode)
		let fillOpacity: Double = {
			if isSelected {
				return panelIsDark ? 0.20 : 0.12
			}
			if isHovered {
				return panelIsDark ? 0.12 : 0.07
			}
			return 0.0
		}()
		return Button {
			var updated = theme
			updated.appearance = mode
			applyLiveUpdate(updated)
		} label: {
			Image(systemName: symbol)
				.font(.system(size: 13.5, weight: .medium))
				.foregroundColor(foregroundInk.opacity(isSelected ? 0.92 : (isHovered ? 0.80 : 0.60)))
				.frame(width: 28, height: 28)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(foregroundInk.opacity(fillOpacity))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovering in
			if mode == nil {
				isHoveringAuto = hovering
			} else if hovering {
				hoveredAppearanceMode = mode
			} else if hoveredAppearanceMode == mode {
				hoveredAppearanceMode = nil
			}
		}
		.arcPillTooltip(ArcTooltipContent(title: label), isHovered: isHovered)
		.accessibilityLabel(Text(label))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}

	private var colorPad: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let centers = rig.points(in: size)
			let hasColor = !rig.stops.isEmpty
			let topBarRect = CGRect(x: size.width / 2 - 56, y: 4, width: 112, height: 38)
			let bottomBarRect = CGRect(x: size.width / 2 - 40, y: size.height - 42, width: 80, height: 38)
			let handleCoversTopBar = centers.contains { topBarRect.insetBy(dx: -14, dy: -14).contains($0) }
			let handleCoversBottomBar = centers.contains { bottomBarRect.insetBy(dx: -14, dy: -14).contains($0) }

			ZStack {
				ZStack {
					RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous)
						.fill(panelIsDark ? Color.white.opacity(0.045) : Color.black.opacity(0.036))

					MonochromePaperDotGrid(isDark: panelIsDark)
						.equatable()
						.clipShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
				}
				.contentShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
				.onContinuousHover { phase in
					switch phase {
					case .active(let location):
						overHandle = hasColor && rig.hitHandleIndex(at: location, in: size) != nil
					case .ended:
						overHandle = false
					}
					updateCursor()
				}
				.gesture(
					DragGesture(minimumDistance: 0)
						.onChanged { drag in
							handlePadDrag(drag, size: size)
						}
						.onEnded { _ in
							rig.endDrag()
							isDraggingPad = false
							updateCursor()
						}
				)
				.zIndex(0)

				VStack {
					appearanceModeBar
						.padding(.top, 10)
						.allowsHitTesting(!handleCoversTopBar && !isDraggingPad)

					Spacer(minLength: 0)

					stopControlBar(padSize: size)
						.padding(.bottom, 10)
						.allowsHitTesting(!handleCoversBottomBar && !isDraggingPad)
				}
				.zIndex(1)

				if hasColor {
					ForEach(Array(zip(rig.stops, stopIDs).enumerated()), id: \.element.1) { index, pair in
						let stop = pair.0
						let stopID = pair.1
						let center = centers.indices.contains(index) ? centers[index] : CGPoint(x: size.width / 2, y: size.height / 2)
						let isActive = index == rig.activeIndex
						let isGrabbed = isDraggingPad && isActive
						let diameter = isActive ? Self.primaryHandleDiameter : Self.secondaryHandleDiameter
						let ringWidth: CGFloat = isActive ? 3.5 : 2.75
						let emergeFrom = bornStop.flatMap { $0.id == stopID ? $0.from : nil }
						let rgba = stop.rgba

						Circle()
							.fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue))
							.frame(width: diameter, height: diameter)
							.overlay(
								Circle()
									.strokeBorder(Color.white, lineWidth: ringWidth)
							)
							.overlay(
								Circle()
									.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
									.padding(-0.5)
							)
							.shadow(
								color: Color.black.opacity(isActive ? 0.22 : 0.18),
								radius: isActive ? 4.5 : 3.5,
								x: 0,
								y: isActive ? 2 : 1.5
							)
							.scaleEffect(isGrabbed ? 1.06 : 1.0)
							.animation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.promotionSpring, value: isActive)
							.animation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : .spring(response: 0.16, dampingFraction: 0.72), value: isGrabbed)
							.position(center)
							.allowsHitTesting(false)
							.zIndex(isActive ? 3 : 2)
							.transition(
								.asymmetric(
									insertion: emergeFrom.map { origin in
										AnyTransition.modifier(
											active: HandleEmergeModifier(
												offset: CGSize(
													width: origin.x - center.x,
													height: origin.y - center.y
												),
												scale: 0.72
											),
											identity: HandleEmergeModifier(offset: .zero, scale: 1.0)
										)
									} ?? AnyTransition.opacity.animation(nil),
									removal: AnyTransition.opacity.animation(nil)
								)
							)
					}
				}
			}
			.clipShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
		}
	}

	private func stopControlBar(padSize: CGSize) -> some View {
		let canRemove = !rig.stops.isEmpty
		let canAdd = rig.stops.count < 3
		return HStack(spacing: 8) {
			Button {
				removeSelectedOrLastStop()
			} label: {
				Image(systemName: "minus")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(foregroundInk.opacity(canRemove ? 0.72 : 0.26))
					.frame(width: 28, height: 28)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(
								foregroundInk.opacity(
									canRemove && hoveredStopControl == .remove
										? (panelIsDark ? 0.14 : 0.09)
										: 0.0
								)
							)
					)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(!canRemove)
			.onHover { hovering in
				if hovering {
					hoveredStopControl = .remove
				} else if hoveredStopControl == .remove {
					hoveredStopControl = nil
				}
			}
			.help("Remove Color Stop")
			.accessibilityLabel(Text("Remove Color Stop"))

			Button {
				addHarmoniousStop(in: padSize)
			} label: {
				Image(systemName: "plus")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(foregroundInk.opacity(canAdd ? 0.72 : 0.26))
					.frame(width: 28, height: 28)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(
								foregroundInk.opacity(
									canAdd && hoveredStopControl == .add
										? (panelIsDark ? 0.14 : 0.09)
										: 0.0
								)
							)
					)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(!canAdd)
			.onHover { hovering in
				if hovering {
					hoveredStopControl = .add
				} else if hoveredStopControl == .add {
					hoveredStopControl = nil
				}
			}
			.help("Add Color Stop")
			.accessibilityLabel(Text("Add Color Stop"))
		}
	}

	private func handlePadDrag(_ drag: DragGesture.Value, size: CGSize) {
		cancelPendingCloseUp()
		bornStop = nil

		if !isDraggingPad {
			let wasEmpty = rig.stops.isEmpty
			let promoted = rig.beginDrag(at: drag.startLocation, in: size)
			if wasEmpty {
				syncStopIDs()
			}
			isDraggingPad = true
			if promoted {
				withAnimation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.promotionSpring) {
					rig.updateDrag(to: drag.location, in: size)
				}
			} else {
				rig.updateDrag(to: drag.location, in: size)
			}
			updateCursor()
			emitThemeFromRig()
			return
		}

		rig.updateDrag(to: drag.location, in: size)
		emitThemeFromRig()
	}

	private func addHarmoniousStop(in size: CGSize) {
		guard rig.stops.count < 3 else { return }
		cancelPendingCloseUp()

		if rig.stops.isEmpty {
			let seed = ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56)
			rig = ThemePolarRig(colors: [seed])
			stopIDs = [UUID()]
			bornStop = nil
			emitThemeFromRig()
			return
		}

		let origin = rig.points(in: size).last ?? CGPoint(x: size.width / 2, y: size.height / 2)
		let newID = UUID()
		bornStop = (id: newID, from: origin)

		var nextRig = rig
		nextRig.addStop(fallbackLightness: Self.defaultLightness(for: theme.appearance))

		withAnimation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.partSpring) {
			rig = nextRig
			stopIDs.append(newID)
			syncStopIDs()
		}
		emitThemeFromRig()
	}

	private func removeSelectedOrLastStop() {
		guard !rig.stops.isEmpty else { return }
		cancelPendingCloseUp()
		bornStop = nil

		if rig.stops.count == 1 {
			applyDefaultTheme()
			return
		}

		let wasEven = rig.isEvenlySpaced
		let removedIndex = rig.removalIndex()
		var fewer = rig
		fewer.removeStop(at: removedIndex, closeUpEven: false)

		rig = fewer
		if stopIDs.indices.contains(removedIndex) {
			stopIDs.remove(at: removedIndex)
		}
		syncStopIDs()
		emitThemeFromRig()

		guard wasEven, rig.stops.count == 2 else { return }
		var closed = rig
		closed.rebalanceEvenly()
		guard closed.stops != rig.stops else { return }

		closeUpToken &+= 1
		let expectedToken = closeUpToken
		let expectedIDs = stopIDs
		let workItem = DispatchWorkItem {
			guard !isDismissed, closeUpToken == expectedToken, stopIDs == expectedIDs else { return }
			pendingCloseUpWorkItem = nil
			withAnimation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.partSpring) {
				rig = closed
			}
			emitThemeFromRig()
		}
		pendingCloseUpWorkItem = workItem
		DispatchQueue.main.async(execute: workItem)
	}

	private func cancelPendingCloseUp() {
		closeUpToken &+= 1
		pendingCloseUpWorkItem?.cancel()
		pendingCloseUpWorkItem = nil
	}

	private func applyPreset(_ preset: ThemePreset) {
		cancelPendingCloseUp()
		let colors = [preset.primary] + preset.secondaries
		let nextRig = ThemePolarRig(colors: colors)
		bornStop = nil
		if nextRig.stops.count != stopIDs.count {
			stopIDs = nextRig.stops.map { _ in UUID() }
		}
		withAnimation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.presetSettleSpring) {
			rig = nextRig
		}

		var updated = theme
		updated.colors = colors
		updated.style = colors.count > 1 ? .gradient : .solid
		lastEmittedColors = colors
		applyLiveUpdate(updated)
	}

	private func applyDefaultTheme() {
		cancelPendingCloseUp()
		bornStop = nil
		rig = ThemePolarRig(colors: [])
		stopIDs = []
		var updated = theme
		updated.style = .default
		updated.colors = []
		lastEmittedColors = []
		applyLiveUpdate(updated)
	}

	private func emitThemeFromRig() {
		let colors = rig.colors
		var updated = theme
		updated.colors = colors
		updated.style = colors.isEmpty ? .default : (colors.count > 1 ? .gradient : .solid)
		lastEmittedColors = colors
		applyLiveUpdate(updated)
	}

	private func syncFromExternalColors(_ newColors: [ThemeColorRGBA]) {
		if let emitted = lastEmittedColors, Self.colorsApproximatelyEqual(emitted, newColors) {
			return
		}
		cancelPendingCloseUp()
		bornStop = nil
		rig = ThemePolarRig(colors: newColors)
		syncStopIDs()
	}

	private func syncStopIDs() {
		if stopIDs.count > rig.stops.count {
			stopIDs.removeLast(stopIDs.count - rig.stops.count)
		}
		while stopIDs.count < rig.stops.count {
			stopIDs.append(UUID())
		}
	}

	private func updateCursor() {
		let next: PadCursor = isDraggingPad ? .closed : (overHandle ? .open : .none)
		guard next != activeCursor else { return }
		switch next {
		case .none:
			NSCursor.arrow.set()
		case .open:
			NSCursor.openHand.set()
		case .closed:
			NSCursor.closedHand.set()
		}
		activeCursor = next
	}

	private func resetCursor() {
		if activeCursor != .none {
			NSCursor.arrow.set()
			activeCursor = .none
		}
	}

	private func applyLiveUpdate(_ updated: SpaceTheme) {
		hasUserEdited = true
		theme = updated
		onLiveChange(updated)
	}

	private static func colorsApproximatelyEqual(_ lhs: [ThemeColorRGBA], _ rhs: [ThemeColorRGBA]) -> Bool {
		guard lhs.count == rhs.count else { return false }
		return zip(lhs, rhs).allSatisfy { a, b in
			abs(a.red - b.red) < 0.0005
				&& abs(a.green - b.green) < 0.0005
				&& abs(a.blue - b.blue) < 0.0005
				&& abs(a.alpha - b.alpha) < 0.0005
		}
	}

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

// MARK: - Translucent Frosted Glass Backdrop

final class ThemePickerFrostedGlassView: NSVisualEffectView {
	var isDarkAppearance: Bool = false {
		didSet { syncAppearance() }
	}
	var cornerRadius: CGFloat = SidebarThemePickerPopover.panelCornerRadius {
		didSet {
			if abs(oldValue - cornerRadius) > 0.01 {
				maskImage = Self.makeMaskImage(cornerRadius: cornerRadius)
			}
		}
	}

	static func makeMaskImage(cornerRadius: CGFloat) -> NSImage {
		let side = cornerRadius * 2 + 4
		let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
			return true
		}
		let cap = cornerRadius + 1
		image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
		image.resizingMode = .stretch
		return image
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		material = .hudWindow
		blendingMode = .behindWindow
		state = .active
		maskImage = Self.makeMaskImage(cornerRadius: cornerRadius)
		syncAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		syncAppearance()
	}

	func syncAppearance() {
		let target = NSAppearance(named: isDarkAppearance ? .darkAqua : .aqua)
		if appearance?.name != target?.name {
			appearance = target
		}
		if let panel = window as? FloatingThemePickerPanel {
			if panel.appearance?.name != target?.name {
				panel.appearance = target
			}
			panel.updateShadowAppearance(isDark: isDarkAppearance)
		}
	}
}

private struct ThemePickerFrostedGlassBackground: NSViewRepresentable {
	let isDark: Bool
	let cornerRadius: CGFloat

	func makeNSView(context: Context) -> ThemePickerFrostedGlassView {
		let view = ThemePickerFrostedGlassView(frame: .zero)
		view.cornerRadius = cornerRadius
		view.isDarkAppearance = isDark
		return view
	}

	func updateNSView(_ nsView: ThemePickerFrostedGlassView, context: Context) {
		nsView.cornerRadius = cornerRadius
		nsView.isDarkAppearance = isDark
		nsView.syncAppearance()
	}
}

// MARK: - Arrowless Floating Theme Picker Panel Presenter

enum FloatingThemePickerLayout {
	static func panelOrigin(
		anchorFrameInScreen: CGRect,
		sidebarFrameInScreen: CGRect?,
		windowFrameInScreen: CGRect,
		panelSize: CGSize,
		visibleScreenFrame: CGRect
	) -> CGPoint {
		let horizontalAnchorX: CGFloat
		if let sidebarFrameInScreen {
			horizontalAnchorX = sidebarFrameInScreen.maxX + 10
		} else {
			horizontalAnchorX = anchorFrameInScreen.maxX + 10
		}
		let preferredY = windowFrameInScreen.minY + 14
		let safeBounds = visibleScreenFrame.insetBy(dx: 10, dy: 10)
		let maxX = max(safeBounds.minX, safeBounds.maxX - panelSize.width)
		let maxY = max(safeBounds.minY, safeBounds.maxY - panelSize.height)
		let clampedX = min(maxX, max(safeBounds.minX, horizontalAnchorX))
		let clampedY = min(maxY, max(safeBounds.minY, preferredY))
		return CGPoint(x: clampedX.rounded(), y: clampedY.rounded())
	}
}

enum FloatingThemePickerMotion {
	// Measured at 60fps from original macOS Arc Theme Color panel:
	// Blooms from leading sidebar edge (0.10 -> 1.014 peak at ~217ms -> 1.000 settle at ~380ms)
	// and collapses back into the same leading anchor (1.00 -> 0.08 over 180ms).
	static let enterSpring = ArcSpringSpec(stiffness: 560, damping: 37.5, mass: 1.0)
	static let enterInitialScale: CGFloat = 0.10
	static let enterFadeDuration: CFTimeInterval = 0.16
	static let exitTargetScale: CGFloat = 0.08
	static let exitDuration: CFTimeInterval = 0.18
	static let panelPadding: CGFloat = 28
	static let defaultAnchorYFractionFromBottom: CGFloat = 0.435

	static func anchorPointInCard(
		anchorFrameInScreen: CGRect,
		cardFrameInScreen: CGRect,
		cardBounds: CGRect,
		isGeometryFlipped: Bool
	) -> CGPoint {
		let anchorOnTrailingEdge = !anchorFrameInScreen.isEmpty
			&& cardFrameInScreen.maxX <= anchorFrameInScreen.midX
		let anchorX: CGFloat = anchorOnTrailingEdge ? cardBounds.width : 0.0
		let fractionFromBottom: CGFloat
		if !anchorFrameInScreen.isEmpty && cardFrameInScreen.height > 1 {
			let raw = (anchorFrameInScreen.midY - cardFrameInScreen.minY) / cardFrameInScreen.height
			fractionFromBottom = min(0.82, max(0.18, raw))
		} else {
			fractionFromBottom = defaultAnchorYFractionFromBottom
		}
		let anchorY = isGeometryFlipped
			? cardBounds.height * (1.0 - fractionFromBottom)
			: cardBounds.height * fractionFromBottom
		return CGPoint(x: anchorX, y: anchorY)
	}
}

private final class FloatingThemePickerStageView: NSView {
	weak var cardView: NSView?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.masksToBounds = false
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard let cardView else { return nil }
		let localPoint = convert(point, from: superview)
		guard cardView.frame.contains(localPoint) else { return nil }
		return super.hitTest(point)
	}
}

private final class FloatingThemePickerCardContainerView: NSView {
	private let shadowHostLayer = CALayer()
	private let shadowLayer = CALayer()
	private let shadowCutoutMask = CAShapeLayer()

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.masksToBounds = false
		configureShadowLayer()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	private func configureShadowLayer() {
		shadowHostLayer.backgroundColor = NSColor.clear.cgColor
		shadowHostLayer.masksToBounds = false
		shadowLayer.backgroundColor = NSColor.clear.cgColor
		shadowLayer.masksToBounds = false
		shadowLayer.shadowColor = NSColor.black.cgColor
		shadowLayer.shadowRadius = 14
		shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
		shadowCutoutMask.fillRule = .evenOdd
		shadowHostLayer.addSublayer(shadowLayer)
		shadowHostLayer.mask = shadowCutoutMask
		layer?.addSublayer(shadowHostLayer)
		updateShadowStyle(isDark: false)
		updateShadowGeometry()
	}

	func updateShadowStyle(isDark: Bool) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowLayer.shadowOpacity = isDark ? 0.42 : 0.22
		CATransaction.commit()
	}

	override func layout() {
		super.layout()
		updateShadowGeometry()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		updateShadowGeometry()
	}

	private func updateShadowGeometry() {
		let cardRect = bounds
		let pad = FloatingThemePickerMotion.panelPadding
		let hostFrame = cardRect.insetBy(dx: -pad, dy: -pad)
		let innerCardRect = CGRect(x: pad, y: pad, width: cardRect.width, height: cardRect.height)
		let cornerRadius = SidebarThemePickerPopover.panelCornerRadius

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		shadowHostLayer.frame = hostFrame
		shadowLayer.frame = shadowHostLayer.bounds
		let cardPath = CGPath(
			roundedRect: innerCardRect,
			cornerWidth: cornerRadius,
			cornerHeight: cornerRadius,
			transform: nil
		)
		shadowLayer.shadowPath = cardPath

		// Even-odd mask on the padded host layer restricts the drop shadow strictly outside
		// the card silhouette so it never clips at card edges or darkens the frosted glass.
		let cutoutPath = CGMutablePath()
		cutoutPath.addRect(shadowHostLayer.bounds)
		cutoutPath.addPath(cardPath)
		shadowCutoutMask.frame = shadowHostLayer.bounds
		shadowCutoutMask.path = cutoutPath
		CATransaction.commit()
	}
}

final class FloatingThemePickerPanel: NSPanel {
	var onDismissRequest: (() -> Void)?
	fileprivate weak var shadowContainerView: FloatingThemePickerCardContainerView?

	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { false }

	func updateShadowAppearance(isDark: Bool) {
		shadowContainerView?.updateShadowStyle(isDark: isDark)
	}

	override func cancelOperation(_ sender: Any?) {
		onDismissRequest?()
	}

	override func keyDown(with event: NSEvent) {
		if event.keyCode == 53 {
			onDismissRequest?()
			return
		}
		super.keyDown(with: event)
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

private final class FloatingThemePickerAnchorView: NSView {
	var onWindowChanged: ((NSWindow?) -> Void)?

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onWindowChanged?(nil)
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		onWindowChanged?(window)
	}
}

private struct FloatingThemePickerPanelBridge<PanelContent: View>: NSViewRepresentable {
	@Binding var isPresented: Bool
	let panelContent: () -> PanelContent

	func makeCoordinator() -> Coordinator {
		Coordinator(isPresented: $isPresented)
	}

	func makeNSView(context: Context) -> FloatingThemePickerAnchorView {
		let anchor = FloatingThemePickerAnchorView(frame: .zero)
		context.coordinator.attachAnchor(anchor)
		return anchor
	}

	func updateNSView(_ nsView: FloatingThemePickerAnchorView, context: Context) {
		context.coordinator.attachAnchor(nsView)
		context.coordinator.isPresentedBinding = $isPresented
		context.coordinator.sync(isPresented: isPresented, content: panelContent)
	}

	static func dismantleNSView(_ nsView: FloatingThemePickerAnchorView, coordinator: Coordinator) {
		nsView.onWindowChanged = nil
		coordinator.dismissPanel(updateBinding: false, animated: false)
	}

	final class Coordinator {
		private static var minimumPanelHeight: CGFloat { 396 }

		var isPresentedBinding: Binding<Bool>
		weak var anchorView: FloatingThemePickerAnchorView?
		private var panel: FloatingThemePickerPanel?
		private var cardContainer: FloatingThemePickerCardContainerView?
		private var hostingView: NSHostingView<PanelContent>?
		private var activeAnchorPointInCard: CGPoint = .zero
		private var exitingPanel: FloatingThemePickerPanel?
		private weak var exitingParentWindow: NSWindow?
		private var exitDismissTimer: Timer?
		private var localMouseMonitor: Any?
		private var resignObserver: NSObjectProtocol?
		private weak var attachedParentWindow: NSWindow?
		private var presentationGeneration: UInt64 = 0
		private var isAwaitingDismissalSync = false
		private var pendingContentBuilder: (() -> PanelContent)?

		init(isPresented: Binding<Bool>) {
			self.isPresentedBinding = isPresented
		}

		deinit {
			teardownExitingPanel()
			dismissPanel(updateBinding: false, animated: false)
		}

		static func resolvedPanelSize(for fittingSize: CGSize) -> CGSize {
			CGSize(
				width: max(SidebarThemePickerPopover.panelWidth, fittingSize.width),
				height: max(minimumPanelHeight, fittingSize.height)
			)
		}

		func attachAnchor(_ anchor: FloatingThemePickerAnchorView) {
			if anchorView !== anchor {
				anchorView?.onWindowChanged = nil
				anchorView = anchor
			}
			anchor.onWindowChanged = { [weak self] newWindow in
				self?.handleAnchorWindowChanged(newWindow)
			}
		}

		private func handleAnchorWindowChanged(_ newWindow: NSWindow?) {
			if newWindow == nil {
				pendingContentBuilder = nil
				teardownExitingPanel()
				if panel != nil {
					dismissPanel(updateBinding: false, animated: false)
				}
				return
			}
			if panel == nil,
			   !isAwaitingDismissalSync,
			   isPresentedBinding.wrappedValue,
			   let builder = pendingContentBuilder {
				pendingContentBuilder = nil
				presentPanel(content: builder())
			}
		}

		func sync(isPresented: Bool, content: @escaping () -> PanelContent) {
			if isPresented {
				if isAwaitingDismissalSync {
					return
				}
				if let hostingView, let panel, let cardContainer {
					hostingView.rootView = content()
					let targetSize = Self.resolvedPanelSize(for: hostingView.fittingSize)
					let pad = FloatingThemePickerMotion.panelPadding
					let paddedSize = CGSize(
						width: targetSize.width + pad * 2,
						height: targetSize.height + pad * 2
					)
					if panel.frame.size != paddedSize {
						var frame = panel.frame
						frame.size = paddedSize
						panel.setFrame(frame, display: true)
						cardContainer.frame = CGRect(x: pad, y: pad, width: targetSize.width, height: targetSize.height)
						hostingView.frame = cardContainer.bounds
					}
				} else {
					presentPanel(content: content(), deferredBuilder: content)
				}
			} else {
				isAwaitingDismissalSync = false
				pendingContentBuilder = nil
				presentationGeneration &+= 1
				if panel != nil {
					dismissPanel(updateBinding: false, animated: true)
				}
			}
		}

		private func teardownExitingPanel() {
			exitDismissTimer?.invalidate()
			exitDismissTimer = nil
			if let stalePanel = exitingPanel {
				let staleParent = exitingParentWindow
				exitingPanel = nil
				exitingParentWindow = nil
				staleParent?.removeChildWindow(stalePanel)
				stalePanel.orderOut(nil)
				stalePanel.contentView = nil
			}
		}

		private func presentPanel(content: PanelContent, deferredBuilder: (() -> PanelContent)? = nil) {
			guard let anchorView, let parentWindow = anchorView.window else {
				pendingContentBuilder = deferredBuilder ?? { content }
				return
			}
			teardownExitingPanel()
			pendingContentBuilder = nil
			isAwaitingDismissalSync = false
			presentationGeneration &+= 1

			let hosting = NSHostingView(rootView: content)
			if #available(macOS 13.0, *) {
				hosting.sizingOptions = .preferredContentSize
			}
			hosting.wantsLayer = true
			hosting.layer?.backgroundColor = NSColor.clear.cgColor
			let panelSize = Self.resolvedPanelSize(for: hosting.fittingSize)

			let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
			let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
			let sidebarView = findSidebarAncestor(from: anchorView)
			let sidebarInScreen = sidebarView.map { view in
				parentWindow.convertToScreen(view.convert(view.bounds, to: nil))
			}
			let visibleScreen = parentWindow.screen?.visibleFrame
				?? NSScreen.main?.visibleFrame
				?? CGRect(x: 0, y: 0, width: 1440, height: 900)

			let visualOrigin = FloatingThemePickerLayout.panelOrigin(
				anchorFrameInScreen: anchorInScreen,
				sidebarFrameInScreen: sidebarInScreen,
				windowFrameInScreen: parentWindow.frame,
				panelSize: panelSize,
				visibleScreenFrame: visibleScreen
			)
			let visualCardFrame = CGRect(origin: visualOrigin, size: panelSize)
			let pad = FloatingThemePickerMotion.panelPadding
			let paddedRect = CGRect(
				x: visualOrigin.x - pad,
				y: visualOrigin.y - pad,
				width: panelSize.width + pad * 2,
				height: panelSize.height + pad * 2
			)

			let stageView = FloatingThemePickerStageView(frame: CGRect(origin: .zero, size: paddedRect.size))
			let cardContainer = FloatingThemePickerCardContainerView(
				frame: CGRect(x: pad, y: pad, width: panelSize.width, height: panelSize.height)
			)
			hosting.frame = cardContainer.bounds
			hosting.autoresizingMask = [.width, .height]
			cardContainer.addSubview(hosting)
			stageView.cardView = cardContainer
			stageView.addSubview(cardContainer)

			let panel = FloatingThemePickerPanel(
				contentRect: paddedRect,
				styleMask: [.borderless],
				backing: .buffered,
				defer: false
			)
			panel.isOpaque = false
			panel.backgroundColor = .clear
			panel.hasShadow = false
			panel.isMovable = false
			panel.isMovableByWindowBackground = false
			panel.animationBehavior = .none
			panel.level = .popUpMenu
			panel.collectionBehavior = [.transient, .ignoresCycle]
			panel.acceptsMouseMovedEvents = true
			panel.shadowContainerView = cardContainer
			panel.contentView = stageView
			panel.onDismissRequest = { [weak self] in
				self?.dismissPanel(updateBinding: true, animated: true)
			}

			let isFlipped = cardContainer.layer?.isGeometryFlipped ?? false
			let anchorPointInCard = FloatingThemePickerMotion.anchorPointInCard(
				anchorFrameInScreen: anchorInScreen,
				cardFrameInScreen: visualCardFrame,
				cardBounds: cardContainer.bounds,
				isGeometryFlipped: isFlipped
			)

			self.panel = panel
			self.cardContainer = cardContainer
			self.hostingView = hosting
			self.activeAnchorPointInCard = anchorPointInCard
			self.attachedParentWindow = parentWindow
			installMonitors()

			let shouldAnimate = NSApp.activationPolicy() != .prohibited
				&& ArcMotion.shouldAnimate(window: parentWindow, animated: true)

			panel.alphaValue = 1.0
			parentWindow.addChildWindow(panel, ordered: .above)
			if NSApp.activationPolicy() != .prohibited {
				panel.makeKeyAndOrderFront(nil)
			}
			stageView.layoutSubtreeIfNeeded()

			if shouldAnimate, let cardLayer = cardContainer.layer {
				let startTransform = ArcMotion.anchoredTransform(
					bounds: cardLayer.bounds,
					currentAnchor: cardLayer.anchorPoint,
					anchorPointInLayer: anchorPointInCard,
					scale: FloatingThemePickerMotion.enterInitialScale,
					visualOffset: .zero,
					isGeometryFlipped: cardLayer.isGeometryFlipped
				)
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				cardLayer.removeAnimation(forKey: "themePickerTransform")
				cardLayer.removeAnimation(forKey: "themePickerOpacity")
				cardLayer.transform = CATransform3DIdentity
				cardLayer.opacity = 1.0

				let scaleAnim = ArcMotion.springAnimation(
					keyPath: "transform",
					spec: FloatingThemePickerMotion.enterSpring,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				)
				let fadeAnim = ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: FloatingThemePickerMotion.enterFadeDuration,
					fromValue: NSNumber(value: 0.0),
					toValue: NSNumber(value: 1.0),
					timingFunction: CAMediaTimingFunction(name: .easeOut)
				)
				cardLayer.add(scaleAnim, forKey: "themePickerTransform")
				cardLayer.add(fadeAnim, forKey: "themePickerOpacity")
				CATransaction.commit()
			} else if let cardLayer = cardContainer.layer {
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				cardLayer.removeAllAnimations()
				cardLayer.transform = CATransform3DIdentity
				cardLayer.opacity = 1.0
				CATransaction.commit()
			}
		}

		private func findSidebarAncestor(from view: NSView) -> NSView? {
			var cursor: NSView? = view
			while let current = cursor {
				if current is SidebarContainerView {
					return current
				}
				cursor = current.superview
			}
			return nil
		}

		private func installMonitors() {
			removeMonitors()
			localMouseMonitor = NSEvent.addLocalMonitorForEvents(
				matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
			) { [weak self] event in
				guard let self, let panel = self.panel else { return event }
				if event.window !== panel {
					self.dismissPanel(updateBinding: true, animated: true)
				} else if let cardContainer = self.cardContainer {
					let pointInCard = cardContainer.convert(event.locationInWindow, from: nil)
					if !cardContainer.bounds.contains(pointInCard) {
						self.dismissPanel(updateBinding: true, animated: true)
					}
				}
				return event
			}
			resignObserver = NotificationCenter.default.addObserver(
				forName: NSApplication.didResignActiveNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				self?.dismissPanel(updateBinding: true, animated: true)
			}
		}

		private func removeMonitors() {
			if let localMouseMonitor {
				NSEvent.removeMonitor(localMouseMonitor)
				self.localMouseMonitor = nil
			}
			if let resignObserver {
				NotificationCenter.default.removeObserver(resignObserver)
				self.resignObserver = nil
			}
		}

		func dismissPanel(updateBinding: Bool, animated: Bool = true) {
			removeMonitors()
			pendingContentBuilder = nil
			presentationGeneration &+= 1
			let dismissalGeneration = presentationGeneration
			let needsBindingUpdate = updateBinding && isPresentedBinding.wrappedValue
			if needsBindingUpdate {
				isAwaitingDismissalSync = true
			} else {
				isAwaitingDismissalSync = false
			}
			let closingPanel = panel
			let closingCard = cardContainer
			let closingParent = attachedParentWindow
			let closingAnchor = activeAnchorPointInCard
			attachedParentWindow = nil
			cardContainer = nil
			hostingView = nil
			panel = nil

			if let closingPanel {
				closingPanel.onDismissRequest = nil
				let isHeadlessProhibited = NSApp.activationPolicy() == .prohibited
				let shouldAnimateExit = animated
					&& !isHeadlessProhibited
					&& ArcMotion.shouldAnimate(window: closingParent, animated: true)
					&& closingCard?.layer != nil
				if shouldAnimateExit, let cardLayer = closingCard?.layer {
					teardownExitingPanel()
					closingPanel.ignoresMouseEvents = true
					let currentTransform = cardLayer.presentation()?.transform ?? cardLayer.transform
					let currentOpacity = cardLayer.presentation()?.opacity ?? cardLayer.opacity
					let endTransform = ArcMotion.anchoredTransform(
						bounds: cardLayer.bounds,
						currentAnchor: cardLayer.anchorPoint,
						anchorPointInLayer: closingAnchor,
						scale: FloatingThemePickerMotion.exitTargetScale,
						visualOffset: .zero,
						isGeometryFlipped: cardLayer.isGeometryFlipped
					)

					CATransaction.begin()
					CATransaction.setDisableActions(true)
					cardLayer.removeAnimation(forKey: "themePickerTransform")
					cardLayer.removeAnimation(forKey: "themePickerOpacity")
					cardLayer.transform = endTransform
					cardLayer.opacity = 0.0

					let scaleAnim = ArcMotion.basicAnimation(
						keyPath: "transform",
						duration: FloatingThemePickerMotion.exitDuration,
						fromValue: NSValue(caTransform3D: currentTransform),
						toValue: NSValue(caTransform3D: endTransform),
						timingFunction: ArcMotion.dismissTimingFunction
					)
					let fadeAnim = ArcMotion.basicAnimation(
						keyPath: "opacity",
						duration: FloatingThemePickerMotion.exitDuration,
						fromValue: NSNumber(value: currentOpacity),
						toValue: NSNumber(value: 0.0),
						timingFunction: ArcMotion.dismissTimingFunction
					)
					cardLayer.add(scaleAnim, forKey: "themePickerTransform")
					cardLayer.add(fadeAnim, forKey: "themePickerOpacity")
					CATransaction.commit()

					exitingPanel = closingPanel
					exitingParentWindow = closingParent
					let timer = Timer(
						timeInterval: FloatingThemePickerMotion.exitDuration + 0.02,
						repeats: false
					) { [weak self] _ in
						self?.teardownExitingPanel()
					}
					exitDismissTimer = timer
					RunLoop.main.add(timer, forMode: .common)
				} else {
					closingParent?.removeChildWindow(closingPanel)
					closingPanel.orderOut(nil)
					closingPanel.contentView = nil
				}
			}
			if needsBindingUpdate {
				DispatchQueue.main.async { [weak self] in
					guard let self, self.presentationGeneration == dismissalGeneration else { return }
					self.isAwaitingDismissalSync = false
					if self.isPresentedBinding.wrappedValue {
						self.isPresentedBinding.wrappedValue = false
					}
				}
			}
		}
	}
}

extension View {
	func floatingThemePickerPanel<PanelContent: View>(
		isPresented: Binding<Bool>,
		@ViewBuilder content: @escaping () -> PanelContent
	) -> some View {
		background(
			FloatingThemePickerPanelBridge(
				isPresented: isPresented,
				panelContent: content
			)
		)
	}
}

// MARK: - Arc 2D Polar HSL Coordinate Space & Coupled Multi-Stop Rig

struct ThemePolarPoint: Equatable {
	// Arc's 2D pad sweeps hue clockwise from 12:00:
	// 12:00 = purple (0.75), 3:00 = red (0.00), 6:00 = lime (0.25), 9:00 = teal (0.50).
	static let topHueOffset: Double = 0.75
	static let defaultChromaticSaturation: Double = 0.78
	static let maxDraggedLightness: Double = 0.97

	var hue: Double
	var saturation: Double
	var lightness: Double

	init(hue: Double, saturation: Double, lightness: Double) {
		self.hue = ThemeColorPoint.wrapHue(hue)
		self.saturation = min(1.0, max(0.0, saturation))
		self.lightness = min(1.0, max(0.0, lightness))
	}

	init(_ rgba: ThemeColorRGBA) {
		let hsl = SidebarThemePickerPopover.rgbToHSL(rgba)
		self.init(hue: hsl.hue, saturation: hsl.saturation, lightness: hsl.lightness)
	}

	var rgba: ThemeColorRGBA {
		SidebarThemePickerPopover.hslToRGB(hue: hue, saturation: saturation, lightness: lightness)
	}

	/// Clockwise angle fraction in [0, 1) starting at 12:00 (0.0 = top, 0.25 = right, 0.5 = bottom, 0.75 = left).
	var clockwiseAngleFraction: Double {
		ThemeColorPoint.wrapHue(hue - Self.topHueOffset)
	}

	static func hue(forClockwiseAngleFraction fraction: Double) -> Double {
		ThemeColorPoint.wrapHue(Self.topHueOffset + fraction)
	}

	static func maxPadRadius(in size: CGSize) -> Double {
		max(1.0, Double(min(size.width, size.height)) * SidebarThemePickerPopover.wheelRadiusRatio)
	}

	func point(in size: CGSize) -> CGPoint {
		let maxRadius = Self.maxPadRadius(in: size)
		let radius = min(maxRadius, max(0.0, lightness * maxRadius))
		let theta = clockwiseAngleFraction * 2.0 * .pi
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		return CGPoint(
			x: center.x + CGFloat(sin(theta) * radius),
			y: center.y - CGFloat(cos(theta) * radius)
		)
	}

	static func fromPad(
		point: CGPoint,
		in size: CGSize,
		saturation: Double = defaultChromaticSaturation
	) -> ThemePolarPoint {
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let dx = Double(point.x - center.x)
		let dy = Double(point.y - center.y)
		let maxRadius = maxPadRadius(in: size)
		let radius = hypot(dx, dy)
		let lightness = min(1.0, max(0.0, radius / maxRadius))
		let angleFraction: Double
		if radius > 0.0001 {
			angleFraction = ThemeColorPoint.wrapHue(atan2(dx, -dy) / (2.0 * .pi))
		} else {
			angleFraction = 0.0
		}
		return ThemePolarPoint(
			hue: hue(forClockwiseAngleFraction: angleFraction),
			saturation: saturation,
			lightness: lightness
		)
	}

	mutating func move(to point: CGPoint, in size: CGSize) {
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let dx = Double(point.x - center.x)
		let dy = Double(point.y - center.y)
		let maxRadius = Self.maxPadRadius(in: size)
		let radius = hypot(dx, dy)
		lightness = min(Self.maxDraggedLightness, max(0.0, radius / maxRadius))
		if radius > 0.001 {
			let angleFraction = ThemeColorPoint.wrapHue(atan2(dx, -dy) / (2.0 * .pi))
			hue = Self.hue(forClockwiseAngleFraction: angleFraction)
			if saturation < 0.12 && lightness > 0.03 {
				saturation = Self.defaultChromaticSaturation
			}
		}
	}
}

struct ThemePolarRig: Equatable {
	struct DragSnapshot: Equatable {
		let activeIndex: Int
		let grabOffset: CGSize
		let startActiveAngle: Double
		let startActiveLightness: Double
		let angleOffsets: [Double]
		let radiusRatios: [Double]
	}

	var stops: [ThemePolarPoint]
	var activeIndex: Int
	private(set) var dragSnapshot: DragSnapshot?

	init(stops: [ThemePolarPoint], activeIndex: Int = 0) {
		self.stops = Array(stops.prefix(3))
		if self.stops.isEmpty {
			self.activeIndex = 0
		} else {
			self.activeIndex = min(max(0, activeIndex), self.stops.count - 1)
		}
		self.dragSnapshot = nil
	}

	init(colors: [ThemeColorRGBA], activeIndex: Int = 0) {
		self.init(stops: colors.prefix(3).map { ThemePolarPoint($0) }, activeIndex: activeIndex)
	}

	var colors: [ThemeColorRGBA] {
		stops.map(\.rgba)
	}

	func points(in size: CGSize) -> [CGPoint] {
		stops.map { $0.point(in: size) }
	}

	func hitHandleIndex(at location: CGPoint, in size: CGSize) -> Int? {
		guard !stops.isEmpty else { return nil }
		let centers = points(in: size)
		if centers.indices.contains(activeIndex),
		   hypot(location.x - centers[activeIndex].x, location.y - centers[activeIndex].y) <= 21 {
			return activeIndex
		}
		let hitSecondary = centers.indices
			.filter { $0 != activeIndex && hypot(location.x - centers[$0].x, location.y - centers[$0].y) <= 16 }
			.min {
				hypot(location.x - centers[$0].x, location.y - centers[$0].y)
					< hypot(location.x - centers[$1].x, location.y - centers[$1].y)
			}
		return hitSecondary
	}

	/// Begins a drag at `location`. Clicking/dragging any secondary dot immediately promotes it
	/// to the active handle and snapshots the constellation for coupled polar rotation & scaling.
	/// Returns `true` if a secondary stop was promoted to active.
	@discardableResult
	mutating func beginDrag(at location: CGPoint, in size: CGSize) -> Bool {
		if stops.isEmpty {
			let created = ThemePolarPoint.fromPad(point: location, in: size)
			stops = [created]
			activeIndex = 0
			captureSnapshot(grabOffset: .zero)
			return false
		}

		let centers = points(in: size)
		let hitIndex = hitHandleIndex(at: location, in: size)
		let previousActive = activeIndex
		let targetIndex = hitIndex ?? activeIndex
		activeIndex = targetIndex

		let grabOffset: CGSize
		if let hitIndex, centers.indices.contains(hitIndex) {
			grabOffset = CGSize(
				width: location.x - centers[hitIndex].x,
				height: location.y - centers[hitIndex].y
			)
		} else {
			grabOffset = .zero
		}

		captureSnapshot(grabOffset: grabOffset)
		return hitIndex != nil && targetIndex != previousActive
	}

	mutating func updateDrag(to location: CGPoint, in size: CGSize) {
		guard !stops.isEmpty else { return }
		if dragSnapshot == nil {
			captureSnapshot(grabOffset: .zero)
		}
		guard let snapshot = dragSnapshot, stops.indices.contains(snapshot.activeIndex) else { return }

		let targetPoint = CGPoint(
			x: location.x - snapshot.grabOffset.width,
			y: location.y - snapshot.grabOffset.height
		)

		var activeStop = stops[snapshot.activeIndex]
		activeStop.move(to: targetPoint, in: size)
		stops[snapshot.activeIndex] = activeStop

		let newActiveAngle = activeStop.clockwiseAngleFraction
		let newActiveLightness = activeStop.lightness

		for idx in stops.indices where idx != snapshot.activeIndex {
			let coupledAngle = ThemeColorPoint.wrapHue(newActiveAngle + snapshot.angleOffsets[idx])
			let coupledHue = ThemePolarPoint.hue(forClockwiseAngleFraction: coupledAngle)
			let coupledLightness = min(
				ThemePolarPoint.maxDraggedLightness,
				max(0.0, newActiveLightness * snapshot.radiusRatios[idx])
			)
			var other = stops[idx]
			other.hue = coupledHue
			other.lightness = coupledLightness
			if other.saturation < 0.12 && coupledLightness > 0.03 {
				other.saturation = ThemePolarPoint.defaultChromaticSaturation
			}
			stops[idx] = other
		}
	}

	mutating func endDrag() {
		dragSnapshot = nil
	}

	private mutating func captureSnapshot(grabOffset: CGSize) {
		guard stops.indices.contains(activeIndex) else {
			dragSnapshot = nil
			return
		}
		let active = stops[activeIndex]
		let startAngle = active.clockwiseAngleFraction
		let denomLightness = max(0.05, active.lightness)
		let angleOffsets = stops.map { stop in
			ThemeColorPoint.wrapHue(stop.clockwiseAngleFraction - startAngle)
		}
		let radiusRatios = stops.map { stop -> Double in
			if active.lightness < 0.05 && stop.lightness < 0.05 {
				return 1.0
			}
			return stop.lightness / denomLightness
		}
		dragSnapshot = DragSnapshot(
			activeIndex: activeIndex,
			grabOffset: grabOffset,
			startActiveAngle: startAngle,
			startActiveLightness: active.lightness,
			angleOffsets: angleOffsets,
			radiusRatios: radiusRatios
		)
	}

	var isEvenlySpaced: Bool {
		guard stops.count >= 2, stops.indices.contains(activeIndex) else { return true }
		let anchor = stops[activeIndex]
		let expectedStep = 1.0 / Double(stops.count)
		let others = stops.indices.filter { $0 != activeIndex }.map { stops[$0] }
		let sortedOffsets = others
			.map { ThemeColorPoint.wrapHue($0.clockwiseAngleFraction - anchor.clockwiseAngleFraction) }
			.sorted()
		for (slot, offset) in sortedOffsets.enumerated() {
			let expected = expectedStep * Double(slot + 1)
			let diff = ThemeColorPoint.wrapHue(offset - expected)
			if min(diff, 1.0 - diff) > 0.025 {
				return false
			}
		}
		return others.allSatisfy { abs($0.lightness - anchor.lightness) < 0.03 }
	}

	mutating func addStop(fallbackLightness: Double = 0.52) {
		guard stops.count < 3 else { return }
		if stops.isEmpty {
			stops = [ThemePolarPoint(ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56))]
			activeIndex = 0
			return
		}

		let safeActiveIndex = stops.indices.contains(activeIndex) ? activeIndex : 0
		activeIndex = safeActiveIndex
		let anchor = stops[safeActiveIndex]
		let seedSaturation = anchor.saturation < 0.12 ? ThemePolarPoint.defaultChromaticSaturation : anchor.saturation
		let seedLightness = (anchor.lightness < 0.12 || anchor.lightness > 0.94)
			? fallbackLightness
			: anchor.lightness

		if stops.count == 1 {
			let oppositeAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 0.5)
			stops.append(
				ThemePolarPoint(
					hue: ThemePolarPoint.hue(forClockwiseAngleFraction: oppositeAngle),
					saturation: seedSaturation,
					lightness: seedLightness
				)
			)
			return
		}

		guard let otherIdx = stops.indices.first(where: { $0 != safeActiveIndex }) else { return }
		if isEvenlySpaced {
			let angle1 = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 1.0 / 3.0)
			let angle2 = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 2.0 / 3.0)
			stops[otherIdx].hue = ThemePolarPoint.hue(forClockwiseAngleFraction: angle1)
			stops[otherIdx].lightness = seedLightness
			stops.append(
				ThemePolarPoint(
					hue: ThemePolarPoint.hue(forClockwiseAngleFraction: angle2),
					saturation: seedSaturation,
					lightness: seedLightness
				)
			)
			return
		}

		let existingOffset = ThemeColorPoint.wrapHue(
			stops[otherIdx].clockwiseAngleFraction - anchor.clockwiseAngleFraction
		)
		let bisectOffset = existingOffset >= 0.5 ? (existingOffset / 2.0) : ((existingOffset + 1.0) / 2.0)
		let newAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + bisectOffset)
		stops.append(
			ThemePolarPoint(
				hue: ThemePolarPoint.hue(forClockwiseAngleFraction: newAngle),
				saturation: seedSaturation,
				lightness: seedLightness
			)
		)
	}

	func removalIndex() -> Int {
		guard stops.count > 1 else { return 0 }
		if let lastNonActive = stops.indices.last(where: { $0 != activeIndex }) {
			return lastNonActive
		}
		return stops.count - 1
	}

	mutating func removeStop(at index: Int, closeUpEven: Bool) {
		guard stops.indices.contains(index) else { return }
		let wasEven = isEvenlySpaced
		stops.remove(at: index)
		if stops.isEmpty {
			activeIndex = 0
			dragSnapshot = nil
			return
		}
		if activeIndex == index {
			activeIndex = min(index, stops.count - 1)
		} else if index < activeIndex {
			activeIndex -= 1
		}
		if closeUpEven && wasEven && stops.count == 2 {
			rebalanceEvenly()
		}
		dragSnapshot = nil
	}

	mutating func rebalanceEvenly() {
		guard stops.count == 2, stops.indices.contains(activeIndex) else { return }
		let anchor = stops[activeIndex]
		let otherIdx = activeIndex == 0 ? 1 : 0
		let oppositeAngle = ThemeColorPoint.wrapHue(anchor.clockwiseAngleFraction + 0.5)
		stops[otherIdx].hue = ThemePolarPoint.hue(forClockwiseAngleFraction: oppositeAngle)
		stops[otherIdx].lightness = anchor.lightness
	}
}

// MARK: - Linked Multi-Stop Harmony Model (Public Contract Compatibility)

struct ThemeColorPoint: Equatable {
	var hue: Double
	var saturation: Double
	var brightness: Double

	init(hue: Double, saturation: Double, brightness: Double) {
		self.hue = Self.wrapHue(hue)
		self.saturation = min(1.0, max(0.0, saturation))
		self.brightness = min(1.0, max(0.0, brightness))
	}

	init(_ rgba: ThemeColorRGBA) {
		let hsb = SidebarThemePickerPopover.rgbToHSB(rgba)
		self.init(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness)
	}

	static func wrapHue(_ hue: Double) -> Double {
		let wrapped = hue.truncatingRemainder(dividingBy: 1.0)
		return wrapped < 0.0 ? wrapped + 1.0 : wrapped
	}

	var rgba: ThemeColorRGBA {
		SidebarThemePickerPopover.hsbToRGB(hue: hue, saturation: saturation, brightness: brightness)
	}

	func point(in size: CGSize) -> CGPoint {
		ThemePolarPoint(rgba).point(in: size)
	}

	mutating func move(to point: CGPoint, in size: CGSize) {
		var polar = ThemePolarPoint(rgba)
		polar.move(to: point, in: size)
		let hsb = SidebarThemePickerPopover.rgbToHSB(polar.rgba)
		hue = hsb.hue
		saturation = hsb.saturation
		brightness = hsb.brightness
	}
}

struct ThemeHarmony: Equatable {
	struct Link: Equatable {
		var hueOffset: Double
		var saturationOffset: Double = 0
		var brightnessOffset: Double = 0
	}

	var links: [Link]

	init(links: [Link] = []) {
		self.links = links
	}

	init(primary: ThemeColorPoint, secondaryColors: [ThemeColorRGBA]) {
		self.links = secondaryColors.prefix(2).map { rgba in
			let secondary = ThemeColorPoint(rgba)
			return Link(
				hueOffset: ThemeColorPoint.wrapHue(secondary.hue - primary.hue),
				saturationOffset: secondary.saturation - primary.saturation,
				brightnessOffset: secondary.brightness - primary.brightness
			)
		}
	}

	static func suggested(extras: Int) -> ThemeHarmony {
		switch extras {
		case 1:
			return ThemeHarmony(links: [Link(hueOffset: 0.5)])
		case 2:
			return ThemeHarmony(links: [
				Link(hueOffset: 1.0 / 3.0),
				Link(hueOffset: 2.0 / 3.0)
			])
		default:
			return ThemeHarmony(links: [])
		}
	}

	var isEven: Bool {
		let even = Self.suggested(extras: links.count).links
		guard even.count == links.count else { return false }
		return zip(links, even).allSatisfy { lhs, rhs in
			let apart = ThemeColorPoint.wrapHue(lhs.hueOffset - rhs.hueOffset)
			return min(apart, 1.0 - apart) < 0.005
				&& abs(lhs.saturationOffset) < 0.01
				&& abs(lhs.brightnessOffset) < 0.01
		}
	}

	func secondaryColors(from primary: ThemeColorPoint) -> [ThemeColorPoint] {
		links.map { link in
			ThemeColorPoint(
				hue: primary.hue + link.hueOffset,
				saturation: primary.saturation + link.saturationOffset,
				brightness: primary.brightness + link.brightnessOffset
			)
		}
	}

	mutating func moveSecondary(
		at index: Int,
		to point: CGPoint,
		in size: CGSize,
		from primary: ThemeColorPoint,
		fallbackBrightness: Double = 0.88
	) {
		guard links.indices.contains(index) else { return }
		var target = secondaryColors(from: primary)[index]
		target.move(to: point, in: size)
		if target.brightness < 0.12 && target.saturation > 0.08 {
			target.brightness = fallbackBrightness
		}
		links[index].hueOffset = ThemeColorPoint.wrapHue(target.hue - primary.hue)
		links[index].saturationOffset = target.saturation - primary.saturation
		links[index].brightnessOffset = target.brightness - primary.brightness
	}

	func removing(_ index: Int?) -> ThemeHarmony {
		var next = self
		guard !next.links.isEmpty else { return next }
		if let index, next.links.indices.contains(index) {
			next.links.remove(at: index)
		} else {
			next.links.removeLast()
		}
		return next
	}

	func closingUp(after removed: ThemeHarmony) -> ThemeHarmony {
		isEven ? .suggested(extras: removed.links.count) : removed
	}

	func addingStop(for primary: ThemeColorPoint, fallbackBrightness: Double = 0.88) -> ThemeHarmony {
		guard links.count < 2 else { return self }
		let isNearGray = primary.saturation < 0.08
		let seededSatOffset = isNearGray ? max(0.0, 0.58 - primary.saturation) : 0.0
		let seededBriOffset = (isNearGray && primary.brightness < 0.12)
			? max(0.0, fallbackBrightness - primary.brightness)
			: 0.0

		if links.isEmpty {
			return ThemeHarmony(links: [
				Link(
					hueOffset: 0.5,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				)
			])
		}

		if isEven {
			return ThemeHarmony(links: [
				Link(
					hueOffset: 1.0 / 3.0,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				),
				Link(
					hueOffset: 2.0 / 3.0,
					saturationOffset: seededSatOffset,
					brightnessOffset: seededBriOffset
				)
			])
		}

		let existingHue = ThemeColorPoint.wrapHue(links[0].hueOffset)
		let newHueOffset: Double = existingHue >= 0.5
			? (existingHue / 2.0)
			: ((existingHue + 1.0) / 2.0)
		var nextLinks = links
		nextLinks.append(
			Link(
				hueOffset: newHueOffset,
				saturationOffset: seededSatOffset,
				brightnessOffset: seededBriOffset
			)
		)
		return ThemeHarmony(links: nextLinks)
	}
}

// MARK: - Subtle Monochrome Neutral Micro-Dot Paper Grid

private struct MonochromePaperDotGrid: View, Equatable {
	let isDark: Bool

	var body: some View {
		Canvas { context, size in
			let pitch: CGFloat = 4.8
			let dotRadius: CGFloat = 0.65
			let dotColor = isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
			let startX = pitch / 2
			let startY = pitch / 2

			var path = Path()
			var y = startY
			while y < size.height {
				var x = startX
				while x < size.width {
					path.addEllipse(
						in: CGRect(
							x: x - dotRadius,
							y: y - dotRadius,
							width: dotRadius * 2,
							height: dotRadius * 2
						)
					)
					x += pitch
				}
				y += pitch
			}
			context.fill(path, with: .color(dotColor))
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct HandleEmergeModifier: ViewModifier {
	let offset: CGSize
	let scale: CGFloat

	func body(content: Content) -> some View {
		content
			.scaleEffect(scale)
			.offset(offset)
	}
}

// MARK: - Multi-Page Preset Catalog & Strip

struct ThemePreset: Equatable {
	let primary: ThemeColorRGBA
	let secondaries: [ThemeColorRGBA]
	let isDefault: Bool

	init(hex: String, secondaryHexes: [String] = []) {
		self.primary = ThemePresetCatalog.rgba(hex: hex)
		self.secondaries = secondaryHexes.map { ThemePresetCatalog.rgba(hex: $0) }
		self.isDefault = false
	}

	static let defaultTheme = ThemePreset()

	private init() {
		self.primary = ThemeColorRGBA(red: 1.0, green: 1.0, blue: 1.0)
		self.secondaries = []
		self.isDefault = true
	}
}

struct ThemePresetPage: Equatable {
	let name: String
	let presets: [ThemePreset]
}

enum ThemePresetCatalog {
	static let pages: [ThemePresetPage] = [
		flatPage(
			"Solid",
			["F2EAE4", "F29BBB", "A6729D", "F25E6B", "FF3C19", "F2D66D", "73E59C", "7FB8D6", "666786"]
		),
		ThemePresetPage(
			name: "Gradients",
			presets: [
				ThemePreset(hex: "F2E9E3", secondaryHexes: ["F1E2E7", "EFF2E5"]),
				ThemePreset(hex: "EC8FBB", secondaryHexes: ["E68CE7", "E9AA9C"]),
				ThemePreset(hex: "A0689A", secondaryHexes: ["9F6A80", "886E9D"]),
				ThemePreset(hex: "F37C5A", secondaryHexes: ["F23B97", "EDF349"]),
				ThemePreset(hex: "F3ED6E", secondaryHexes: ["F6BB6D", "FAA68E"]),
				ThemePreset(hex: "B7FF79", secondaryHexes: ["DDEB78", "E3BD78"]),
				ThemePreset(hex: "72F2E6", secondaryHexes: ["69E7B9", "8C95E0"]),
				ThemePreset(hex: "938EDC", secondaryHexes: ["8DABDA", "8DBCD0"]),
				ThemePreset(hex: "666587", secondaryHexes: ["7D5F88", "628087"])
			]
		),
		flatPage(
			"Pastels",
			["FEFBFA", "FFE9F3", "F1D1EC", "FFCBD1", "FFE0D3", "FFF9E5", "DEFDEB", "DCF3FC", "C5C6E5"]
		),
		flatPage(
			"Muted",
			["4E3A5A", "693558", "8F4042", "B16D40", "D7B35D", "CDCCA4", "7AA982", "226149", "26456B"]
		),
		flatPage(
			"Grays",
			["FFFFFF", "E5E5E5", "CCCCCC", "B2B2B2", "808080", "666666", "333333", "1A1A1A", "000000"]
		)
	]

	private static func flatPage(_ name: String, _ hexes: [String]) -> ThemePresetPage {
		ThemePresetPage(name: name, presets: hexes.map { ThemePreset(hex: $0) })
	}

	static func rgba(hex: String) -> ThemeColorRGBA {
		var value: UInt64 = 0
		Scanner(string: hex).scanHexInt64(&value)
		let r = Double((value >> 16) & 0xFF) / 255.0
		let g = Double((value >> 8) & 0xFF) / 255.0
		let b = Double(value & 0xFF) / 255.0
		return ThemeColorRGBA(red: r, green: g, blue: b, alpha: 1.0)
	}

	static func initialPage(for theme: SpaceTheme) -> Int {
		if theme.style == .default || theme.colors.isEmpty {
			return 0
		}
		var bestPage: Int?
		var bestError = Double.greatestFiniteMagnitude
		for (pageIndex, page) in pages.enumerated() {
			for preset in page.presets where !preset.isDefault {
				let presetColors = [preset.primary] + preset.secondaries
				guard presetColors.count == theme.colors.count else { continue }
				var maxChannelDiff = 0.0
				var totalDiff = 0.0
				for (a, b) in zip(presetColors, theme.colors) {
					let dr = abs(a.red - b.red)
					let dg = abs(a.green - b.green)
					let db = abs(a.blue - b.blue)
					maxChannelDiff = max(maxChannelDiff, max(dr, max(dg, db)))
					totalDiff += dr + dg + db
				}
				if maxChannelDiff < 0.02 && totalDiff < bestError {
					bestError = totalDiff
					bestPage = pageIndex
				}
			}
		}
		if let bestPage {
			return bestPage
		}
		return theme.colors.count > 1 ? 1 : 0
	}
}

private struct ThemePresetStrip: View {
	@Binding var page: Int
	let isDark: Bool
	var onSelectPreset: (ThemePreset) -> Void
	var onSelectDefault: () -> Void

	@State private var hoveredChevronDelta: Int?

	private static let dotSize: CGFloat = 20
	private static let dotGap: CGFloat = 4.5
	private static let chevronWidth: CGFloat = 22
	private static let pageSlideSpring = Animation.spring(response: 0.30, dampingFraction: 0.92)

	private var ink: Color {
		isDark ? .white : .black
	}

	var body: some View {
		GeometryReader { proxy in
			let totalWidth = max(1, proxy.size.width)
			let trackWidth = max(1, totalWidth - Self.chevronWidth * 2)
			let clampedPage = min(max(0, page), ThemePresetCatalog.pages.count - 1)
			let fadeRatio = min(0.06, 4.0 / trackWidth)

			HStack(spacing: 0) {
				chevronButton(delta: -1, clampedPage: clampedPage)

				HStack(spacing: 0) {
					ForEach(ThemePresetCatalog.pages.indices, id: \.self) { pageIdx in
						let presetPage = ThemePresetCatalog.pages[pageIdx]
						let isActivePage = pageIdx == clampedPage
						HStack(spacing: Self.dotGap) {
							ForEach(presetPage.presets.indices, id: \.self) { itemIdx in
								let preset = presetPage.presets[itemIdx]
								presetSwatchButton(
									preset: preset,
									label: preset.isDefault
										? "Default Theme"
										: "\(presetPage.name) \(itemIdx + 1)"
								)
								.allowsHitTesting(isActivePage)
								.accessibilityHidden(!isActivePage)
							}
						}
						.frame(width: trackWidth)
					}
				}
				.fixedSize()
				.offset(x: -CGFloat(clampedPage) * trackWidth)
				.frame(width: trackWidth, alignment: .leading)
				.mask {
					LinearGradient(
						stops: [
							.init(color: .clear, location: 0),
							.init(color: .black, location: fadeRatio),
							.init(color: .black, location: 1 - fadeRatio),
							.init(color: .clear, location: 1)
						],
						startPoint: .leading,
						endPoint: .trailing
					)
				}

				chevronButton(delta: 1, clampedPage: clampedPage)
			}
		}
		.frame(height: 26)
	}

	private func chevronButton(delta: Int, clampedPage: Int) -> some View {
		let targetPage = clampedPage + delta
		let canStep = ThemePresetCatalog.pages.indices.contains(targetPage)
		let isHovered = canStep && hoveredChevronDelta == delta
		return Button {
			guard canStep else { return }
			withAnimation(Self.pageSlideSpring) {
				page = targetPage
			}
		} label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(ink.opacity(canStep ? 0.68 : 0.24))
				.frame(width: Self.chevronWidth, height: 24)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(ink.opacity(isHovered ? (isDark ? 0.14 : 0.08) : 0.0))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!canStep)
		.onHover { hovering in
			if hovering {
				hoveredChevronDelta = delta
			} else if hoveredChevronDelta == delta {
				hoveredChevronDelta = nil
			}
		}
		.accessibilityLabel(Text(delta < 0 ? "Previous Color Presets" : "Next Color Presets"))
	}

	private func presetSwatchButton(preset: ThemePreset, label: String) -> some View {
		Button {
			if preset.isDefault {
				onSelectDefault()
			} else {
				onSelectPreset(preset)
			}
		} label: {
			let main = Color(red: preset.primary.red, green: preset.primary.green, blue: preset.primary.blue)
			let stops = [main] + preset.secondaries.reversed().map {
				Color(red: $0.red, green: $0.green, blue: $0.blue)
			}
			Circle()
				.fill(
					LinearGradient(
						colors: stops.count == 1 ? [main, main] : stops,
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)
				)
				.frame(width: Self.dotSize, height: Self.dotSize)
				.overlay(
					Circle()
						.strokeBorder(Color.black.opacity(isDark ? 0.20 : 0.14), lineWidth: 1.0)
				)
				.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(label)
		.accessibilityLabel(Text(label))
	}
}

// MARK: - Wavy Intensity Slider & Rotary Grain Dial

struct WavyIntensitySlider: View {
	@Binding var value: Double
	var isDark: Bool = false

	@State private var isHovering = false
	@State private var isDragging = false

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

struct RotaryGrainDial: View {
	@Binding var value: Double
	var isDark: Bool = false

	@State private var isHovering = false
	@State private var isDragging = false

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
