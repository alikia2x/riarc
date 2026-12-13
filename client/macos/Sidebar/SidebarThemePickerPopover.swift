import AppKit
import SwiftUI

struct SidebarThemePickerPopover: View {
	@Binding var theme: SpaceTheme
	var onLiveChange: (SpaceTheme) -> Void
	var onCommit: ((SpaceTheme) -> Void)?

	@State private var primaryPoint: ThemeColorPoint
	@State private var harmony: ThemeHarmony
	@State private var secondaryIDs: [UUID]
	@State private var chosenSecondaryIndex: Int?
	@State private var activeGrab: ThemeGrab?
	@State private var bornStop: (id: UUID, from: CGPoint)?
	@State private var presetPage: Int
	@State private var hasUserEdited = false
	@State private var overHandle = false
	@State private var activeCursor: PadCursor = .none
	@State private var lastEmittedColors: [ThemeColorRGBA]?
	@State private var pendingCloseUpWorkItem: DispatchWorkItem?
	@State private var isDismissed = false
	@Environment(\.colorScheme) private var colorScheme

	private enum PadCursor {
		case none
		case open
		case closed
	}

	static let wheelRadiusRatio: Double = 0.37
	private static let primaryHandleDiameter: CGFloat = 36
	private static let secondaryHandleDiameter: CGFloat = 24
	private static let presetSettleSpring = Animation.spring(response: 0.27, dampingFraction: 0.65)
	private static let partSpring = Animation.spring(response: 0.22, dampingFraction: 0.75)

	init(
		theme: Binding<SpaceTheme>,
		onLiveChange: @escaping (SpaceTheme) -> Void,
		onCommit: ((SpaceTheme) -> Void)? = nil
	) {
		self._theme = theme
		self.onLiveChange = onLiveChange
		self.onCommit = onCommit
		let initial = theme.wrappedValue
		if let firstColor = initial.colors.first {
			let primary = ThemeColorPoint(firstColor)
			let initialHarmony = ThemeHarmony(
				primary: primary,
				secondaryColors: Array(initial.colors.dropFirst())
			)
			self._primaryPoint = State(initialValue: primary)
			self._harmony = State(initialValue: initialHarmony)
			self._secondaryIDs = State(initialValue: initialHarmony.links.map { _ in UUID() })
		} else {
			let fallbackBrightness = Self.defaultBrightness(for: initial.appearance)
			self._primaryPoint = State(
				initialValue: ThemeColorPoint(hue: 0.42, saturation: 0.72, brightness: fallbackBrightness)
			)
			self._harmony = State(initialValue: ThemeHarmony())
			self._secondaryIDs = State(initialValue: [])
		}
		self._presetPage = State(initialValue: ThemePresetCatalog.initialPage(for: initial))
	}

	private var secondaryPoints: [ThemeColorPoint] {
		harmony.secondaryColors(from: primaryPoint)
	}

	var body: some View {
		VStack(spacing: 12) {
			colorPad
				.frame(width: 276, height: 256)

			ThemePresetStrip(
				page: $presetPage,
				onSelectPreset: { preset in
					applyPreset(preset)
				},
				onSelectDefault: {
					applyDefaultTheme()
				}
			)
			.frame(width: 276)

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
		.onChange(of: theme.colors) { newColors in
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
		HStack(spacing: 3) {
			appearanceButton(symbol: "sparkles", label: "Auto Appearance", mode: nil)
			appearanceButton(symbol: "sun.max", label: "Light Appearance", mode: "light")
			appearanceButton(symbol: "moon.stars", label: "Dark Appearance", mode: "dark")
		}
		.padding(3)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(.thinMaterial)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
		)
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
				.frame(width: 28, height: 26)
				.background(
					RoundedRectangle(cornerRadius: 6.5, style: .continuous)
						.fill(isSelected ? Color.primary.opacity(0.11) : .clear)
				)
				.overlay(
					RoundedRectangle(cornerRadius: 6.5, style: .continuous)
						.strokeBorder(isSelected ? Color.accentColor.opacity(0.9) : Color.clear, lineWidth: 1.5)
				)
				.contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(label)
		.accessibilityLabel(Text(label))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}

	private var colorPad: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let hasColor = !theme.colors.isEmpty
			let primaryCenter = primaryPoint.point(in: size)
			let secondaries = secondaryPoints
			let secondaryCenters = secondaries.map { $0.point(in: size) }
			let lensTarget: CGPoint? = {
				guard hasColor else { return nil }
				if case let .secondary(idx) = activeGrab?.handle, secondaryCenters.indices.contains(idx) {
					return secondaryCenters[idx]
				}
				return primaryCenter
			}()
			let passiveLensCenters: [CGPoint] = {
				guard hasColor else { return [] }
				if case let .secondary(idx) = activeGrab?.handle {
					return [primaryCenter] + secondaryCenters.enumerated().compactMap { $0.offset == idx ? nil : $0.element }
				}
				return secondaryCenters
			}()

			ZStack {
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.fill(padBackdropGradient)

				ColoredLensDotField(
					lensCenter: lensTarget,
					secondaryLensCenters: passiveLensCenters,
					activeBrightness: hasColor
						? primaryPoint.brightness
						: (colorScheme == .dark ? 0.72 : 0.86),
					isEmpty: !hasColor,
					isDarkScheme: colorScheme == .dark
				)
				.equatable()
				.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

				if !hasColor {
					Text("Click + or a swatch to add color")
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.secondary)
						.padding(.horizontal, 10)
						.padding(.vertical, 5)
						.background(
							Capsule(style: .continuous)
								.fill(.thinMaterial)
						)
						.allowsHitTesting(false)
				}

				if hasColor {
					ForEach(Array(zip(secondaries, secondaryIDs).enumerated()), id: \.element.1) { index, pair in
						let secondary = pair.0
						let stopID = pair.1
						let center = secondaryCenters[index]
						let isGrabbed = activeGrab?.handle == .secondary(index)
						let isChosen = chosenSecondaryIndex == index
						let emergeFrom = bornStop.flatMap { $0.id == stopID ? $0.from : nil }
						let rgba = secondary.rgba

						Circle()
							.fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue))
							.frame(width: Self.secondaryHandleDiameter, height: Self.secondaryHandleDiameter)
							.overlay(
								Circle()
									.strokeBorder(Color.white, lineWidth: isChosen || isGrabbed ? 3.25 : 2.75)
							)
							.overlay(
								Circle()
									.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
									.padding(-0.5)
							)
							.shadow(color: Color.black.opacity(0.22), radius: 4, x: 0, y: 2)
							.scaleEffect(isGrabbed ? 1.12 : 1.0)
							.animation(.spring(response: 0.16, dampingFraction: 0.72), value: isGrabbed)
							.position(center)
							.allowsHitTesting(false)
							.zIndex(emergeFrom == nil ? 1 : 0)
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

					let primaryRGBA = primaryPoint.rgba
					let isPrimaryGrabbed = activeGrab?.handle == .primary
					Circle()
						.fill(Color(red: primaryRGBA.red, green: primaryRGBA.green, blue: primaryRGBA.blue))
						.frame(width: Self.primaryHandleDiameter, height: Self.primaryHandleDiameter)
						.overlay(
							Circle()
								.strokeBorder(Color.white, lineWidth: 3.5)
						)
						.overlay(
							Circle()
								.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
								.padding(-0.5)
						)
						.shadow(color: Color.black.opacity(0.24), radius: 5, x: 0, y: 2)
						.scaleEffect(isPrimaryGrabbed ? 1.08 : 1.0)
						.animation(.spring(response: 0.16, dampingFraction: 0.72), value: isPrimaryGrabbed)
						.position(primaryCenter)
						.allowsHitTesting(false)
						.zIndex(2)
				}
			}
			.contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
			.onContinuousHover { phase in
				switch phase {
				case .active(let location):
					overHandle = hasColor && ThemeGrab.hit(
						at: location,
						primary: primaryCenter,
						secondaries: secondaryCenters
					) != nil
				case .ended:
					overHandle = false
				}
				updateCursor()
			}
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { drag in
						handlePadDrag(drag, size: size, primaryCenter: primaryCenter, secondaryCenters: secondaryCenters)
					}
					.onEnded { _ in
						activeGrab = nil
						updateCursor()
					}
			)
			.overlay(alignment: .top) {
				appearanceModeBar
					.padding(.top, 8)
			}
			.overlay(alignment: .bottom) {
				stopControlBar(padSize: size)
					.padding(.bottom, 8)
			}
			.overlay(
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
					.allowsHitTesting(false)
			)
			.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
		}
	}

	private func stopControlBar(padSize: CGSize) -> some View {
		HStack(spacing: 4) {
			Button {
				removeSelectedOrLastStop()
			} label: {
				Image(systemName: "minus")
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(theme.colors.isEmpty ? .secondary.opacity(0.35) : .primary.opacity(0.82))
					.frame(width: 28, height: 24)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(theme.colors.isEmpty)
			.help("Remove Color Stop")
			.accessibilityLabel(Text("Remove Color Stop"))

			Button {
				addHarmoniousStop(in: padSize)
			} label: {
				Image(systemName: "plus")
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(theme.colors.count >= 3 ? .secondary.opacity(0.35) : .primary.opacity(0.82))
					.frame(width: 28, height: 24)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(theme.colors.count >= 3)
			.help("Add Color Stop")
			.accessibilityLabel(Text("Add Color Stop"))
		}
		.padding(3)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(.thinMaterial)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
		)
	}

	private func handlePadDrag(
		_ drag: DragGesture.Value,
		size: CGSize,
		primaryCenter: CGPoint,
		secondaryCenters: [CGPoint]
	) {
		cancelPendingCloseUp()
		bornStop = nil

		if theme.colors.isEmpty {
			let startColor = Self.color(at: drag.location, in: size, appearance: theme.appearance)
			primaryPoint = ThemeColorPoint(startColor)
			harmony = ThemeHarmony()
			secondaryIDs = []
			chosenSecondaryIndex = nil
			activeGrab = ThemeGrab(handle: .primary, offset: .zero)
			updateCursor()
			emitThemeFromHarmony()
			return
		}

		let grab: ThemeGrab
		if let existing = activeGrab {
			grab = existing
		} else {
			let started = ThemeGrab(
				at: drag.startLocation,
				primary: primaryCenter,
				secondaries: secondaryCenters
			)
			activeGrab = started
			switch started.handle {
			case .primary:
				chosenSecondaryIndex = nil
			case .secondary(let index):
				chosenSecondaryIndex = index
			}
			grab = started
			updateCursor()
		}

		let targetPoint = CGPoint(
			x: drag.location.x - grab.offset.width,
			y: drag.location.y - grab.offset.height
		)

		switch grab.handle {
		case .primary:
			var nextPrimary = primaryPoint
			nextPrimary.move(to: targetPoint, in: size)
			// Lifting pure black slightly when dragged outward onto the color wheel
			// keeps dragging from grayscale presets responsive.
			if nextPrimary.brightness < 0.12 && nextPrimary.saturation > 0.08 {
				nextPrimary.brightness = Self.defaultBrightness(for: theme.appearance)
			}
			primaryPoint = nextPrimary
		case .secondary(let index):
			harmony.moveSecondary(
				at: index,
				to: targetPoint,
				in: size,
				from: primaryPoint,
				fallbackBrightness: Self.defaultBrightness(for: theme.appearance)
			)
		}

		emitThemeFromHarmony()
	}

	private func addHarmoniousStop(in size: CGSize) {
		guard theme.colors.count < 3 else { return }
		cancelPendingCloseUp()

		if theme.colors.isEmpty {
			let seed = ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56)
			primaryPoint = ThemeColorPoint(seed)
			harmony = ThemeHarmony()
			secondaryIDs = []
			chosenSecondaryIndex = nil
			bornStop = nil
			emitThemeFromHarmony()
			return
		}

		let origin = secondaryPoints.last?.point(in: size) ?? primaryPoint.point(in: size)
		let newID = UUID()
		bornStop = (id: newID, from: origin)
		let nextHarmony = harmony.addingStop(
			for: primaryPoint,
			fallbackBrightness: Self.defaultBrightness(for: theme.appearance)
		)

		withAnimation(Self.partSpring) {
			harmony = nextHarmony
			secondaryIDs.append(newID)
			syncSecondaryIDs()
			chosenSecondaryIndex = nil
		}
		emitThemeFromHarmony()
	}

	private func removeSelectedOrLastStop() {
		guard !theme.colors.isEmpty else { return }
		cancelPendingCloseUp()
		bornStop = nil

		if harmony.links.isEmpty {
			applyDefaultTheme()
			return
		}

		let removeIdx = chosenSecondaryIndex.flatMap { harmony.links.indices.contains($0) ? $0 : nil }
			?? (harmony.links.count - 1)
		let fewer = harmony.removing(removeIdx)
		let closed = harmony.closingUp(after: fewer)

		harmony = fewer
		if secondaryIDs.indices.contains(removeIdx) {
			secondaryIDs.remove(at: removeIdx)
		}
		syncSecondaryIDs()
		chosenSecondaryIndex = nil
		emitThemeFromHarmony()

		guard closed != fewer else { return }
		let expectedIDs = secondaryIDs
		var workItem: DispatchWorkItem?
		workItem = DispatchWorkItem {
			guard let current = workItem, !current.isCancelled else { return }
			pendingCloseUpWorkItem = nil
			guard !isDismissed, secondaryIDs == expectedIDs else { return }
			withAnimation(Self.partSpring) {
				harmony = closed
			}
			emitThemeFromHarmony()
		}
		pendingCloseUpWorkItem = workItem
		if let workItem {
			DispatchQueue.main.async(execute: workItem)
		}
	}

	private func cancelPendingCloseUp() {
		pendingCloseUpWorkItem?.cancel()
		pendingCloseUpWorkItem = nil
	}

	private func applyPreset(_ preset: ThemePreset) {
		cancelPendingCloseUp()
		let nextPrimary = ThemeColorPoint(preset.primary)
		let nextHarmony = ThemeHarmony(primary: nextPrimary, secondaryColors: preset.secondaries)
		bornStop = nil
		chosenSecondaryIndex = nil
		if nextHarmony.links.count != secondaryIDs.count {
			secondaryIDs = nextHarmony.links.map { _ in UUID() }
		}
		withAnimation(Self.presetSettleSpring) {
			primaryPoint = nextPrimary
			harmony = nextHarmony
		}

		var updated = theme
		let colors = [preset.primary] + preset.secondaries
		updated.colors = colors
		updated.style = colors.count > 1 ? .gradient : .solid
		lastEmittedColors = colors
		applyLiveUpdate(updated)
	}

	private func applyDefaultTheme() {
		cancelPendingCloseUp()
		bornStop = nil
		chosenSecondaryIndex = nil
		harmony = ThemeHarmony()
		secondaryIDs = []
		var updated = theme
		updated.style = .default
		updated.colors = []
		lastEmittedColors = []
		applyLiveUpdate(updated)
	}

	private func emitThemeFromHarmony() {
		let colors = [primaryPoint.rgba] + secondaryPoints.map(\.rgba)
		var updated = theme
		updated.colors = colors
		updated.style = colors.count > 1 ? .gradient : .solid
		lastEmittedColors = colors
		applyLiveUpdate(updated)
	}

	private func syncFromExternalColors(_ newColors: [ThemeColorRGBA]) {
		if let emitted = lastEmittedColors, Self.colorsApproximatelyEqual(emitted, newColors) {
			return
		}
		cancelPendingCloseUp()
		bornStop = nil
		chosenSecondaryIndex = nil
		if let first = newColors.first {
			let nextPrimary = ThemeColorPoint(first)
			let nextHarmony = ThemeHarmony(primary: nextPrimary, secondaryColors: Array(newColors.dropFirst()))
			primaryPoint = nextPrimary
			harmony = nextHarmony
			syncSecondaryIDs()
		} else {
			harmony = ThemeHarmony()
			secondaryIDs = []
		}
	}

	private func syncSecondaryIDs() {
		if secondaryIDs.count > harmony.links.count {
			secondaryIDs.removeLast(secondaryIDs.count - harmony.links.count)
		}
		while secondaryIDs.count < harmony.links.count {
			secondaryIDs.append(UUID())
		}
		if let chosen = chosenSecondaryIndex, chosen >= secondaryIDs.count {
			chosenSecondaryIndex = nil
		}
	}

	private func updateCursor() {
		let next: PadCursor = activeGrab != nil ? .closed : (overHandle ? .open : .none)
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

	private var padBackdropGradient: LinearGradient {
		let colors: [Color]
		if theme.colors.isEmpty {
			let base = colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035)
			colors = [base, base]
		} else if theme.colors.count == 1 {
			let c = Color(red: theme.colors[0].red, green: theme.colors[0].green, blue: theme.colors[0].blue)
			colors = [c.opacity(0.18), c.opacity(0.07)]
		} else {
			colors = theme.colors.map {
				Color(red: $0.red, green: $0.green, blue: $0.blue).opacity(0.16)
			}
		}
		return LinearGradient(colors: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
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

	static func defaultBrightness(for appearance: String?) -> Double {
		switch appearance?.lowercased() {
		case "dark": return 0.62
		case "light": return 0.94
		default: return 0.88
		}
	}

	// MARK: - Pure Deterministic sRGB HSB Helpers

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
		if let primaryRGBA = updated.colors.first {
			let primary = ThemeColorPoint(primaryRGBA)
			let existing = ThemeHarmony(
				primary: primary,
				secondaryColors: Array(updated.colors.dropFirst())
			)
			let nextHarmony = existing.addingStop(
				for: primary,
				fallbackBrightness: defaultBrightness(for: theme.appearance)
			)
			updated.colors = [primary.rgba] + nextHarmony.secondaryColors(from: primary).map(\.rgba)
		} else {
			updated.colors = [ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56)]
		}
		updated.style = updated.colors.count > 1 ? .gradient : .solid
		return updated
	}

	static func removingStop(from theme: SpaceTheme, at index: Int) -> SpaceTheme {
		var updated = theme
		guard !updated.colors.isEmpty else { return updated }
		let safeIndex = min(max(0, index), updated.colors.count - 1)
		if safeIndex > 0, let primaryRGBA = updated.colors.first {
			let primary = ThemeColorPoint(primaryRGBA)
			let existing = ThemeHarmony(
				primary: primary,
				secondaryColors: Array(updated.colors.dropFirst())
			)
			let fewer = existing.removing(safeIndex - 1)
			let closed = existing.closingUp(after: fewer)
			updated.colors = [primary.rgba] + closed.secondaryColors(from: primary).map(\.rgba)
		} else {
			updated.colors.remove(at: safeIndex)
		}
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
		let maxRadius = max(1.0, Double(min(size.width, size.height)) * wheelRadiusRatio)
		let radius = hypot(dx, dy)
		let saturation = min(1.0, max(0.0, radius / maxRadius))
		var hue = atan2(dy, dx) / (2.0 * .pi)
		if hue < 0.0 { hue += 1.0 }
		return hsbToRGB(hue: hue, saturation: saturation, brightness: defaultBrightness(for: appearance))
	}

	static func point(for rgba: ThemeColorRGBA, in size: CGSize) -> CGPoint {
		ThemeColorPoint(rgba).point(in: size)
	}
}

// MARK: - Linked Multi-Stop Harmony Model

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
		let maxRadius = max(1.0, Double(min(size.width, size.height)) * SidebarThemePickerPopover.wheelRadiusRatio)
		let radius = min(maxRadius, max(0.0, saturation * maxRadius))
		let radians = hue * 2.0 * .pi
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		return CGPoint(
			x: center.x + CGFloat(cos(radians) * radius),
			y: center.y - CGFloat(sin(radians) * radius)
		)
	}

	mutating func move(to point: CGPoint, in size: CGSize) {
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let dx = Double(point.x - center.x)
		let dy = Double(center.y - point.y)
		let maxRadius = max(1.0, Double(min(size.width, size.height)) * SidebarThemePickerPopover.wheelRadiusRatio)
		let radius = hypot(dx, dy)
		saturation = min(1.0, max(0.0, radius / maxRadius))
		if radius > 0.001 {
			hue = Self.wrapHue(atan2(dy, dx) / (2.0 * .pi))
		}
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

private struct ThemeGrab: Equatable {
	enum Handle: Equatable {
		case primary
		case secondary(Int)
	}

	let handle: Handle
	let offset: CGSize

	init(handle: Handle, offset: CGSize) {
		self.handle = handle
		self.offset = offset
	}

	static func hit(at point: CGPoint, primary: CGPoint, secondaries: [CGPoint]) -> Handle? {
		if hypot(point.x - primary.x, point.y - primary.y) <= 20 {
			return .primary
		}
		let hitSecondary = secondaries.indices
			.filter { hypot(point.x - secondaries[$0].x, point.y - secondaries[$0].y) <= 15 }
			.min {
				hypot(point.x - secondaries[$0].x, point.y - secondaries[$0].y)
					< hypot(point.x - secondaries[$1].x, point.y - secondaries[$1].y)
			}
		return hitSecondary.map { .secondary($0) }
	}

	init(at point: CGPoint, primary: CGPoint, secondaries: [CGPoint]) {
		let hitHandle = Self.hit(at: point, primary: primary, secondaries: secondaries)
		self.handle = hitHandle ?? .primary
		if let hitHandle {
			let center: CGPoint
			switch hitHandle {
			case .primary:
				center = primary
			case .secondary(let index):
				center = secondaries[index]
			}
			self.offset = CGSize(width: point.x - center.x, height: point.y - center.y)
		} else {
			self.offset = .zero
		}
	}
}

// MARK: - Colored Lens-Magnified Dot Field

private struct ColoredLensDotField: View, Equatable {
	let lensCenter: CGPoint?
	let secondaryLensCenters: [CGPoint]
	let activeBrightness: Double
	let isEmpty: Bool
	let isDarkScheme: Bool

	var body: some View {
		Canvas { context, size in
			let pitch: CGFloat = 10.0
			let center = CGPoint(x: size.width / 2, y: size.height / 2)
			let maxRadius = max(1.0, Double(min(size.width, size.height)) * SidebarThemePickerPopover.wheelRadiusRatio)
			let displayBrightness = min(0.94, max(0.56, activeBrightness))
			let baseAlpha = isEmpty ? (isDarkScheme ? 0.42 : 0.48) : (isDarkScheme ? 0.86 : 0.90)

			var x = pitch / 2
			while x < size.width {
				let dx = Double(x - center.x)
				var y = pitch / 2
				while y < size.height {
					let dy = Double(center.y - y)
					let dist = hypot(dx, dy)
					let saturation = min(1.0, max(0.0, dist / maxRadius))
					var hue = atan2(dy, dx) / (2.0 * .pi)
					if hue < 0.0 { hue += 1.0 }

					let rgb = SidebarThemePickerPopover.hsbToRGB(
						hue: hue,
						saturation: saturation,
						brightness: displayBrightness
					)

					var swell: CGFloat = 0
					if let lensCenter {
						let near = hypot(x - lensCenter.x, y - lensCenter.y)
						swell = max(swell, 2.25 * exp(-(near * near) / (2 * 24 * 24)))
					}
					for sec in secondaryLensCenters {
						let near = hypot(x - sec.x, y - sec.y)
						swell = max(swell, 1.15 * exp(-(near * near) / (2 * 18 * 18)))
					}

					let radius = 1.55 + swell
					let rect = CGRect(
						x: x - radius,
						y: y - radius,
						width: radius * 2,
						height: radius * 2
					)
					context.fill(
						Path(ellipseIn: rect),
						with: .color(Color(red: rgb.red, green: rgb.green, blue: rgb.blue).opacity(baseAlpha))
					)
					y += pitch
				}
				x += pitch
			}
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
			["F2E9E3", "EC8FBB", "A0689A", "E54C6E", "F37C5A", "F3D85E", "44FE96", "74BFD6", "666587"]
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
		ThemePresetPage(
			name: "Grays",
			presets: [
				.defaultTheme,
				ThemePreset(hex: "E5E5E5"),
				ThemePreset(hex: "CCCCCC"),
				ThemePreset(hex: "B2B2B2"),
				ThemePreset(hex: "808080"),
				ThemePreset(hex: "666666"),
				ThemePreset(hex: "333333"),
				ThemePreset(hex: "1A1A1A"),
				ThemePreset(hex: "000000")
			]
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
		for (pageIndex, page) in pages.enumerated() {
			for preset in page.presets where !preset.isDefault {
				let presetColors = [preset.primary] + preset.secondaries
				guard presetColors.count == theme.colors.count else { continue }
				let matches = zip(presetColors, theme.colors).allSatisfy { a, b in
					abs(a.red - b.red) < 0.02
						&& abs(a.green - b.green) < 0.02
						&& abs(a.blue - b.blue) < 0.02
				}
				if matches {
					return pageIndex
				}
			}
		}
		return theme.colors.count > 1 ? 1 : 0
	}
}

private struct ThemePresetStrip: View {
	@Binding var page: Int
	var onSelectPreset: (ThemePreset) -> Void
	var onSelectDefault: () -> Void

	private static let dotSize: CGFloat = 21
	private static let dotGap: CGFloat = 5
	private static let chevronWidth: CGFloat = 20
	private static let pageSlideSpring = Animation.spring(response: 0.32, dampingFraction: 1.0)

	var body: some View {
		GeometryReader { proxy in
			let totalWidth = max(1, proxy.size.width)
			let trackWidth = max(1, totalWidth - Self.chevronWidth * 2)
			let clampedPage = min(max(0, page), ThemePresetCatalog.pages.count - 1)
			let fadeRatio = min(0.08, 4.0 / trackWidth)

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
		return Button {
			guard canStep else { return }
			withAnimation(Self.pageSlideSpring) {
				page = targetPage
			}
		} label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(canStep ? .secondary : .secondary.opacity(0.28))
				.frame(width: Self.chevronWidth, height: 24)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!canStep)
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
			if preset.isDefault {
				Circle()
					.fill(
						LinearGradient(
							stops: [
								.init(color: .white, location: 0.5),
								.init(color: Color(white: 0.12), location: 0.5)
							],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.frame(width: Self.dotSize, height: Self.dotSize)
					.overlay(
						Circle()
							.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.0)
					)
					.contentShape(Circle())
			} else {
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
							.strokeBorder(Color.black.opacity(0.12), lineWidth: 1.0)
					)
					.contentShape(Circle())
			}
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(label)
		.accessibilityLabel(Text(label))
	}
}

// MARK: - Wavy Intensity Slider & Rotary Grain Dial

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
