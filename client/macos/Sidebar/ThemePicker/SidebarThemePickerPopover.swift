import AppKit
import SwiftUI

struct SidebarThemePickerPopover: View {
	@Binding var theme: SpaceTheme
	var onLiveChange: (SpaceTheme) -> Void
	var onCommit: ((SpaceTheme) -> Void)?

	@State var rig: ThemePolarRig
	@State var stopIDs: [UUID]
	@State var bornStop: (id: UUID, from: CGPoint)?
	@State private var presetPage: Int
	@State private var hasUserEdited = false
	@State var overHandle = false
	@State var isDraggingPad = false
	@State private var activeCursor: PadCursor = .none
	@State private var lastEmittedColors: [ThemeColorRGBA]?
	@State private var pendingCloseUpWorkItem: DispatchWorkItem?
	@State private var closeUpToken: UInt64 = 0
	@State private var isDismissed = false
	@State var hoveredAppearanceMode: String?
	@State var isHoveringAuto = false
	@State var hoveredStopControl: StopControlButton?
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) var reduceMotion

	private enum PadCursor {
		case none
		case open
		case closed
	}

	enum StopControlButton {
		case remove
		case add
	}

	static let wheelRadiusRatio: Double = 0.45
	static let panelWidth: CGFloat = 286
	static let panelCornerRadius: CGFloat = 16
	private static let padWidth: CGFloat = 270
	private static let padHeight: CGFloat = 264
	static let padCornerRadius: CGFloat = 11
	static let padControlVerticalClearance: CGFloat = 60
	static let primaryHandleDiameter: CGFloat = 36
	static let secondaryHandleDiameter: CGFloat = 22
	private static let presetSettleSpring = Animation.spring(response: 0.27, dampingFraction: 0.65)
	private static let partSpring = Animation.spring(response: 0.22, dampingFraction: 0.74)
	static let promotionSpring = Animation.spring(response: 0.20, dampingFraction: 0.72)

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

	var panelIsDark: Bool {
		Self.resolvedPanelIsDark(
			for: theme,
			systemColorScheme: SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		)
	}

	static func resolvedPanelIsDark(for theme: SpaceTheme, systemColorScheme: ColorScheme) -> Bool {
		let appearance = NSAppearance(named: systemColorScheme == .dark ? .darkAqua : .aqua)
		return BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: appearance)
	}

	var foregroundInk: Color {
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

	func handlePadDrag(_ drag: DragGesture.Value, size: CGSize) {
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

	func addHarmoniousStop(in size: CGSize) {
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

	func removeSelectedOrLastStop() {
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

	func updateCursor() {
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

	func applyLiveUpdate(_ updated: SpaceTheme) {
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
}
