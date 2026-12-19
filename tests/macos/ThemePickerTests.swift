import AppKit
import SwiftUI

enum ThemePickerTests {
	static func runAll() {
		testArcPolarCoordinateMapping()
		testMultiStopPromotionAndCoupledPolarRigging()
		testWavySliderAndRotaryGrainDialMath()
		testFivePresetPagesAndTrueGrayscale()
		testDarkEmptyStageBackdropAndPanelSurfaceTinting()
		testFloatingPanelPlacementAndClamping()
		testFloatingThemePickerBridgeLifecycleDismissalAndReopenRace()
		testThemeAccentTintingEmojiDesaturationAndAiryLightEmptyStage()
		testThreeAxisPolarityAcrossSidebarInputsInsertionMarkersCardsAndChromeOverlays()
		testDeferredThemePreviewClearDoesNotWipeNewerPreview()
	}

	private static func angularDistance(_ a: Double, _ b: Double) -> Double {
		let diff = ThemeColorPoint.wrapHue(a - b)
		return min(diff, 1.0 - diff)
	}

	static func testArcPolarCoordinateMapping() {
		let size = CGSize(width: 270, height: 264)
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let midRadius = CGFloat(ThemePolarPoint.maxPadRadius(in: size) * 0.5)

		// 12:00 = purple (hue ~ 0.75), 3:00 = red (0.00), 6:00 = lime (0.25), 9:00 = teal (0.50).
		let compassCases: [(name: String, point: CGPoint, expectedHue: Double)] = [
			("12:00 purple", CGPoint(x: center.x, y: center.y - midRadius), 0.75),
			("3:00 red", CGPoint(x: center.x + midRadius, y: center.y), 0.00),
			("6:00 lime", CGPoint(x: center.x, y: center.y + midRadius), 0.25),
			("9:00 teal", CGPoint(x: center.x - midRadius, y: center.y), 0.50)
		]

		for testCase in compassCases {
			let rgba = SidebarThemePickerPopover.color(at: testCase.point, in: size, appearance: nil)
			let hsl = SidebarThemePickerPopover.rgbToHSL(rgba)
			precondition(
				angularDistance(hsl.hue, testCase.expectedHue) < 0.005,
				"\(testCase.name) must map to hue \(testCase.expectedHue), got \(hsl.hue)"
			)
			precondition(
				abs(hsl.lightness - 0.5) < 0.01,
				"\(testCase.name) at mid-radius must have lightness ~0.5, got \(hsl.lightness)"
			)
			let roundtrip = SidebarThemePickerPopover.point(for: rgba, in: size)
			precondition(
				hypot(roundtrip.x - testCase.point.x, roundtrip.y - testCase.point.y) < 0.01,
				"\(testCase.name) must roundtrip cleanly on polar pad (expected \(testCase.point), got \(roundtrip))"
			)
		}

		// Radial axis: center = pure black, mid = vivid, outer edge = light pastel near white.
		let centerColor = SidebarThemePickerPopover.color(at: center, in: size, appearance: nil)
		precondition(
			centerColor.red < 0.001 && centerColor.green < 0.001 && centerColor.blue < 0.001,
			"center of polar pad must map to pure black"
		)
		let blackPoint = SidebarThemePickerPopover.point(for: ThemePresetCatalog.rgba(hex: "000000"), in: size)
		precondition(
			hypot(blackPoint.x - center.x, blackPoint.y - center.y) < 0.01,
			"pure black must map to the exact center of the pad"
		)

		let outerRadius = CGFloat(ThemePolarPoint.maxPadRadius(in: size) * 0.90)
		let outerPoint = CGPoint(x: center.x + outerRadius, y: center.y)
		let outerColor = SidebarThemePickerPopover.color(at: outerPoint, in: size, appearance: nil)
		let outerHSL = SidebarThemePickerPopover.rgbToHSL(outerColor)
		precondition(
			outerHSL.lightness > 0.88 && outerColor.red > 0.92 && outerColor.green > 0.80,
			"outer radius of polar pad must yield light pastel near white (got \(outerColor))"
		)
	}

	static func testMultiStopPromotionAndCoupledPolarRigging() {
		let size = CGSize(width: 270, height: 264)
		let center = CGPoint(x: size.width / 2, y: size.height / 2)
		let maxR = CGFloat(ThemePolarPoint.maxPadRadius(in: size))

		// Start with 2 stops: primary at 3:00 (red, L=0.45), secondary at 9:00 (teal, L=0.45).
		let stop0 = ThemePolarPoint(hue: 0.00, saturation: 0.78, lightness: 0.45)
		let stop1 = ThemePolarPoint(hue: 0.50, saturation: 0.78, lightness: 0.45)
		var rig = ThemePolarRig(stops: [stop0, stop1], activeIndex: 0)

		// Clicking secondary dot immediately promotes it to the active handle.
		let secondaryPos = rig.points(in: size)[1]
		let promoted = rig.beginDrag(at: secondaryPos, in: size)
		precondition(promoted, "clicking a secondary handle must report promotion")
		precondition(rig.activeIndex == 1, "clicked secondary handle must immediately become activeIndex")

		// Drag promoted handle clockwise by 90 degrees (9:00 -> 12:00) and expand radius 0.45 -> 0.72.
		let target12OClock = CGPoint(x: center.x, y: center.y - maxR * 0.72)
		rig.updateDrag(to: target12OClock, in: size)

		precondition(
			angularDistance(rig.stops[1].clockwiseAngleFraction, 0.0) < 0.01,
			"promoted handle dragged to 12:00 must sit at angle 0.0"
		)
		precondition(
			angularDistance(rig.stops[0].clockwiseAngleFraction, 0.5) < 0.01,
			"coupled companion stop must rotate rigidly 180 degrees opposite to 6:00"
		)
		precondition(
			abs(rig.stops[1].lightness - 0.72) < 0.01 && abs(rig.stops[0].lightness - 0.72) < 0.01,
			"proportional radial scaling must expand both stops together to L=0.72"
		)

		// Dragging through center (L=0) and back out during the same drag preserves relative offsets & ratios.
		rig.updateDrag(to: center, in: size)
		precondition(
			rig.stops[0].lightness < 0.01 && rig.stops[1].lightness < 0.01,
			"dragging active handle into center must contract all stops proportionally to center"
		)
		let target3OClock = CGPoint(x: center.x + maxR * 0.60, y: center.y)
		rig.updateDrag(to: target3OClock, in: size)
		precondition(
			angularDistance(rig.stops[1].clockwiseAngleFraction, 0.25) < 0.01
				&& angularDistance(rig.stops[0].clockwiseAngleFraction, 0.75) < 0.01,
			"dragging back out from center must preserve 180-degree constellation separation"
		)
		precondition(
			abs(rig.stops[0].lightness - 0.60) < 0.01 && abs(rig.stops[1].lightness - 0.60) < 0.01,
			"dragging back out from center must restore proportional radii"
		)
		rig.endDrag()

		// 3-stop asymmetric constellation: verify proportional radial ratios and non-even angular deltas.
		var triRig = ThemePolarRig(
			stops: [
				ThemePolarPoint(hue: 0.75, saturation: 0.75, lightness: 0.60),
				ThemePolarPoint(hue: 0.85, saturation: 0.75, lightness: 0.45),
				ThemePolarPoint(hue: 0.95, saturation: 0.75, lightness: 0.30)
			],
			activeIndex: 0
		)
		let stop2Pos = triRig.points(in: size)[2]
		let promotedThird = triRig.beginDrag(at: stop2Pos, in: size)
		precondition(promotedThird && triRig.activeIndex == 2, "clicking third dot must promote index 2")
		// Double radius of stop 2 (0.30 -> 0.45 = 1.5x) while rotating +0.25 turn clockwise.
		let rotatedAngle = ThemeColorPoint.wrapHue(triRig.stops[2].clockwiseAngleFraction + 0.25)
		let theta = rotatedAngle * 2.0 * .pi
		let nextPos = CGPoint(
			x: center.x + CGFloat(sin(theta)) * maxR * 0.45,
			y: center.y - CGFloat(cos(theta)) * maxR * 0.45
		)
		triRig.updateDrag(to: nextPos, in: size)
		precondition(abs(triRig.stops[2].lightness - 0.45) < 0.01)
		precondition(
			abs(triRig.stops[1].lightness - 0.675) < 0.015,
			"stop 1 must scale proportionally by 1.5x (0.45 -> 0.675, got \(triRig.stops[1].lightness))"
		)
		precondition(
			abs(triRig.stops[0].lightness - 0.90) < 0.015,
			"stop 0 must scale proportionally by 1.5x (0.60 -> 0.90, got \(triRig.stops[0].lightness))"
		)
		precondition(
			angularDistance(
				ThemeColorPoint.wrapHue(triRig.stops[2].clockwiseAngleFraction - triRig.stops[0].clockwiseAngleFraction),
				0.20
			) < 0.01,
			"asymmetric angular spacing must remain locked during coupled rotation"
		)
		triRig.endDrag()

		// Adding and removing stops from a single stop produces complementary -> triadic -> complementary.
		var harmonyRig = ThemePolarRig(stops: [ThemePolarPoint(hue: 0.0, saturation: 0.8, lightness: 0.5)], activeIndex: 0)
		harmonyRig.addStop()
		precondition(harmonyRig.stops.count == 2 && harmonyRig.isEvenlySpaced)
		harmonyRig.addStop()
		precondition(harmonyRig.stops.count == 3 && harmonyRig.isEvenlySpaced)
		harmonyRig.removeStop(at: harmonyRig.removalIndex(), closeUpEven: true)
		precondition(harmonyRig.stops.count == 2 && harmonyRig.isEvenlySpaced)
	}

	static func testWavySliderAndRotaryGrainDialMath() {
		// Wavy intensity slider flattens cleanly to a straight horizontal line at 0%.
		precondition(WavyIntensitySlider.waveAmplitude(for: 0.0) == 0.0, "wave amplitude at 0% must be 0")
		precondition(WavyIntensitySlider.waveAmplitude(for: -0.5) == 0.0, "negative intensity must clamp to 0 amplitude")
		let amp25 = WavyIntensitySlider.waveAmplitude(for: 0.25)
		let amp50 = WavyIntensitySlider.waveAmplitude(for: 0.50)
		let amp100 = WavyIntensitySlider.waveAmplitude(for: 1.0)
		precondition(
			amp25 > 0 && amp50 > amp25 && amp100 > amp50 && amp100 == WavyIntensitySlider.maxWaveAmplitude,
			"wave amplitude must increase strictly monotonically from 0% to 100%"
		)
		precondition(
			WavyIntensitySlider.waveAmplitude(for: 2.0) == WavyIntensitySlider.maxWaveAmplitude,
			"intensity > 1.0 must clamp to maxWaveAmplitude"
		)

		// Rotary grain dial has 18 clockwise-graduated perimeter dots + live preview disc opacity + detent clamp.
		precondition(RotaryGrainDial.dotCount == 18, "Arc rotary grain dial must have exactly 18 perimeter dots")
		for idx in 1..<RotaryGrainDial.dotCount {
			precondition(
				RotaryGrainDial.dotRadius(at: idx) > RotaryGrainDial.dotRadius(at: idx - 1),
				"grain dial dot radius must increase clockwise from index \(idx - 1) to \(idx)"
			)
		}
		precondition(
			!(0..<RotaryGrainDial.dotCount).contains { RotaryGrainDial.isDotActive(at: $0, normalizedValue: 0.0) },
			"no perimeter dots should be active at 0% grain"
		)
		let halfActiveCount = (0..<RotaryGrainDial.dotCount).filter {
			RotaryGrainDial.isDotActive(at: $0, normalizedValue: 0.5)
		}.count
		precondition(halfActiveCount == 10, "50% grain should activate 12:00 through 6:00 inclusive (got \(halfActiveCount))")
		precondition(
			(0..<RotaryGrainDial.dotCount).allSatisfy { RotaryGrainDial.isDotActive(at: $0, normalizedValue: 1.0) },
			"100% grain must activate all 18 perimeter dots"
		)
		precondition(RotaryGrainDial.previewDiscOpacity(for: 0.0) == 0.0, "0% grain preview disc must be hollow/transparent")
		precondition(
			RotaryGrainDial.previewDiscOpacity(for: 0.8) > RotaryGrainDial.previewDiscOpacity(for: 0.3),
			"grain preview disc opacity must increase monotonically with grain"
		)
		precondition(
			RotaryGrainDial.updatedNormalizedValue(from: 0.92, angleFraction: 0.05) == 1.0,
			"dragging past 12:00 from high grain must clamp at 100% detent instead of wrapping to 0%"
		)
		precondition(
			RotaryGrainDial.updatedNormalizedValue(from: 0.06, angleFraction: 0.94) == 0.0,
			"dragging counter-clockwise past 12:00 from low grain must clamp at 0% detent instead of wrapping to 100%"
		)
	}

	static func testFivePresetPagesAndTrueGrayscale() {
		let pages = ThemePresetCatalog.pages
		precondition(pages.count == 5, "Arc theme picker must provide exactly 5 preset pages")
		precondition(pages.map(\.name) == ["Solid", "Gradients", "Pastels", "Muted", "Grays"])
		for page in pages {
			precondition(page.presets.count == 9, "preset page \(page.name) must contain exactly 9 swatches")
		}

		// Gradients page contains 3-stop gradients.
		for preset in pages[1].presets {
			precondition(preset.secondaries.count == 2, "Gradients page swatches must define 3-stop harmonies")
		}

		// Page 4 (Grays) is a true 9-swatch White-to-Black grayscale ramp with no split default swatch.
		let grays = pages[4].presets
		precondition(grays.allSatisfy { !$0.isDefault && $0.secondaries.isEmpty },
		             "Grays page must consist of 9 solid grayscale swatches without split default swatch")
		let white = grays.first!.primary
		let black = grays.last!.primary
		precondition(white.red == 1.0 && white.green == 1.0 && white.blue == 1.0, "Grays swatch 0 must be pure white #FFFFFF")
		precondition(black.red == 0.0 && black.green == 0.0 && black.blue == 0.0, "Grays swatch 8 must be pure black #000000")
		for idx in 1..<grays.count {
			let prev = grays[idx - 1].primary
			let curr = grays[idx].primary
			precondition(abs(curr.red - curr.green) < 0.001 && abs(curr.green - curr.blue) < 0.001,
			             "every Grays swatch must be achromatic")
			precondition(curr.red < prev.red, "Grays page must step monotonically from white to black")
		}

		// initialPage matches presets across all 5 pages including pure white and pure black on Grays.
		let pureWhiteTheme = SpaceTheme(style: .solid, colors: [ThemePresetCatalog.rgba(hex: "FFFFFF")])
		let pureBlackTheme = SpaceTheme(style: .solid, colors: [ThemePresetCatalog.rgba(hex: "000000")])
		let pastelTheme = SpaceTheme(style: .solid, colors: [ThemePresetCatalog.rgba(hex: "F1D1EC")])
		precondition(ThemePresetCatalog.initialPage(for: pureWhiteTheme) == 4)
		precondition(ThemePresetCatalog.initialPage(for: pureBlackTheme) == 4)
		precondition(ThemePresetCatalog.initialPage(for: pastelTheme) == 2)
		precondition(ThemePresetCatalog.initialPage(for: .default) == 0)
	}

	static func testDarkEmptyStageBackdropAndPanelSurfaceTinting() {
		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let burgundy = ThemePresetCatalog.rgba(hex: "6D232A")
		let darkPurple = ThemePresetCatalog.rgba(hex: "4E3A5A")
		let warmCream = ThemePresetCatalog.rgba(hex: "F2E9E3")

		let darkBurgundyHigh = SpaceTheme(
			style: .solid,
			colors: [burgundy],
			intensityFactor: 0.85,
			noiseFactor: 0.08,
			isVibrant: true,
			appearance: "dark"
		)
		let darkBurgundyZero = SpaceTheme(
			style: .solid,
			colors: [burgundy],
			intensityFactor: 0.0,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "dark"
		)

		// 1. Space intensity scales backdrop alpha and empty-stage alpha smoothly down to 0%.
		precondition(BrowserAppearance.themeBaseAlpha(for: darkBurgundyZero) == 0.0,
		             "Space theme backdrop alpha must reach 0% at intensityFactor == 0")
		precondition(BrowserAppearance.themeBaseAlpha(for: darkBurgundyHigh) > 0.65,
		             "High-intensity Space theme must retain rich color strength")

		let stageHigh = BrowserAppearance.emptyStageBackdropColors(for: darkBurgundyHigh, effectiveAppearance: darkAppearance)
		let stageZero = BrowserAppearance.emptyStageBackdropColors(for: darkBurgundyZero, effectiveAppearance: darkAppearance)
		precondition(stageHigh.count == 2 && stageZero.count == 2)
		let highNS = NSColor(cgColor: stageHigh[0])!.usingColorSpace(.sRGB)!
		let zeroNS = NSColor(cgColor: stageZero[0])!.usingColorSpace(.sRGB)!
		let highChromaSpread = highNS.redComponent - highNS.greenComponent
		let zeroChromaSpread = zeroNS.redComponent - zeroNS.greenComponent
		precondition(
			zeroNS.alphaComponent == 0.0,
			"empty stage backdrop must reach 0% transparency at intensityFactor == 0 (got \(zeroNS.alphaComponent))"
		)
		precondition(
			highChromaSpread > 0.14,
			"dark-mode empty stage backdrop must retain strong theme hue tint instead of flat neutral charcoal (spread=\(highChromaSpread))"
		)
		precondition(
			highChromaSpread > zeroChromaSpread,
			"empty stage tint strength must increase with theme intensityFactor"
		)

		// 2. Axis 1: Chrome, popover, and Theme Picker polarity depend strictly on Auto/Light/Dark
		//    resolved against macOS system appearance, never on Space color luminance.
		let darkPurpleInLightMode = SpaceTheme(
			style: .solid,
			colors: [darkPurple],
			intensityFactor: 0.90,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		let warmCreamInDarkMode = SpaceTheme(
			style: .solid,
			colors: [warmCream],
			intensityFactor: 0.75,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "dark"
		)
		let darkPurpleAuto = SpaceTheme(
			style: .solid,
			colors: [darkPurple],
			intensityFactor: 0.90,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)
		let warmCreamAuto = SpaceTheme(
			style: .solid,
			colors: [warmCream],
			intensityFactor: 0.75,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)

		precondition(!BrowserAppearance.chromeUsesDarkAppearance(for: darkPurpleInLightMode, effectiveAppearance: darkAppearance),
		             "explicit Light mode on dark purple Space must resolve Light chrome/popover appearance")
		precondition(BrowserAppearance.chromeUsesDarkAppearance(for: warmCreamInDarkMode, effectiveAppearance: lightAppearance),
		             "explicit Dark mode on warm cream Space must resolve Dark chrome/popover appearance")
		precondition(!BrowserAppearance.chromeUsesDarkAppearance(for: darkPurpleAuto, effectiveAppearance: lightAppearance),
		             "Auto mode on dark purple Space under macOS Light must resolve Light chrome appearance")
		precondition(BrowserAppearance.chromeUsesDarkAppearance(for: warmCreamAuto, effectiveAppearance: darkAppearance),
		             "Auto mode on warm cream Space under macOS Dark must resolve Dark chrome appearance")

		precondition(!SidebarPopoverAppearance.isDark(for: darkPurpleInLightMode, systemColorScheme: .dark),
		             "SidebarPopoverAppearance must stay Light under explicit Light mode regardless of dark Space color")
		precondition(SidebarPopoverAppearance.isDark(for: warmCreamInDarkMode, systemColorScheme: .light),
		             "SidebarPopoverAppearance must stay Dark under explicit Dark mode regardless of light Space color")
		precondition(!SidebarPopoverAppearance.isDark(for: darkPurpleAuto, systemColorScheme: .light),
		             "SidebarPopoverAppearance in Auto mode must follow macOS Light appearance even on dark Space")
		precondition(SidebarPopoverAppearance.isDark(for: warmCreamAuto, systemColorScheme: .dark),
		             "SidebarPopoverAppearance in Auto mode must follow macOS Dark appearance even on light Space")

		// Empty stage glass flips via Axis 1 (Light vs Dark chrome) even when sidebar ink stays dark.
		let creamLightStage = NSColor(cgColor: BrowserAppearance.emptyStageBackdropColors(
			for: SpaceTheme(style: .solid, colors: [warmCream], intensityFactor: 0.55, isVibrant: true, appearance: "light"),
			effectiveAppearance: darkAppearance
		)[0])!.usingColorSpace(.sRGB)!
		let creamDarkStage = NSColor(cgColor: BrowserAppearance.emptyStageBackdropColors(
			for: SpaceTheme(style: .solid, colors: [warmCream], intensityFactor: 0.55, isVibrant: true, appearance: "dark"),
			effectiveAppearance: lightAppearance
		)[0])!.usingColorSpace(.sRGB)!
		precondition(creamLightStage.redComponent > 0.85 && creamDarkStage.redComponent < 0.70,
		             "empty stage backdrop must flip between light and dark translucent glass with Auto/Light/Dark")

		// 3. Axis 2: Sidebar foreground ink and active tab card polarity derive strictly from
		//    effective composited sidebar surface luminance (never hard-overridden by Light/Dark mode).
		precondition(BrowserAppearance.usesLightBezelInk(for: darkPurpleInLightMode, effectiveAppearance: lightAppearance),
		             "dark purple Space under explicit Light mode must keep white sidebar ink for legibility")
		let darkPurpleSidebarColors = SidebarAppearance.adaptiveColors(for: darkPurpleInLightMode, systemColorScheme: .light)
		precondition(darkPurpleSidebarColors.isDark && darkPurpleSidebarColors.activeTabFill.alphaComponent < 0.30,
		             "dark purple Space under explicit Light mode must keep dark-surface translucent active tab card")

		precondition(!BrowserAppearance.usesLightBezelInk(for: warmCreamInDarkMode, effectiveAppearance: darkAppearance),
		             "bright warm cream Space under explicit Dark mode must keep dark sidebar ink for legibility")
		let warmCreamSidebarColors = SidebarAppearance.adaptiveColors(for: warmCreamInDarkMode, systemColorScheme: .dark)
		precondition(!warmCreamSidebarColors.isDark && warmCreamSidebarColors.activeTabFill.alphaComponent > 0.85,
		             "bright warm cream Space under explicit Dark mode must keep bright white active tab card")

		// At 0% intensity, composited surface falls back to underlying frosted glass polarity.
		let zeroCreamDark = SpaceTheme(style: .solid, colors: [warmCream], intensityFactor: 0.0, isVibrant: true, appearance: "dark")
		let zeroPurpleLight = SpaceTheme(style: .solid, colors: [darkPurple], intensityFactor: 0.0, isVibrant: true, appearance: "light")
		precondition(BrowserAppearance.usesLightBezelInk(for: zeroCreamDark, effectiveAppearance: lightAppearance),
		             "0% intensity under Dark mode exposes dark glass and must use light ink")
		precondition(!BrowserAppearance.usesLightBezelInk(for: zeroPurpleLight, effectiveAppearance: darkAppearance),
		             "0% intensity under Light mode exposes light glass and must use dark ink")

		// 4. Theme Picker panel renders genuine translucent behind-window frosted glass (NSVisualEffectView)
		//    whose appearance tracks Axis 1 rather than painting an opaque Space-colored surface.
		precondition(SidebarThemePickerPopover.resolvedPanelIsDark(for: darkBurgundyHigh, systemColorScheme: .light))
		precondition(!SidebarThemePickerPopover.resolvedPanelIsDark(for: darkPurpleInLightMode, systemColorScheme: .dark))
		precondition(!SidebarThemePickerPopover.resolvedPanelIsDark(for: darkPurpleAuto, systemColorScheme: .light))
		precondition(SidebarThemePickerPopover.resolvedPanelIsDark(for: warmCreamAuto, systemColorScheme: .dark))

		var pickerTheme = darkPurpleInLightMode
		let pickerHost = NSHostingView(
			rootView: SidebarThemePickerPopover(
				theme: Binding(get: { pickerTheme }, set: { pickerTheme = $0 }),
				onLiveChange: { _ in }
			)
		)
		let pickerPanel = FloatingThemePickerPanel(
			contentRect: NSRect(x: -4000, y: -4000, width: SidebarThemePickerPopover.panelWidth, height: 406),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		pickerPanel.contentView = pickerHost
		pickerHost.frame = NSRect(origin: .zero, size: pickerPanel.frame.size)
		pickerHost.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))

		func findFrostedGlass(in view: NSView) -> ThemePickerFrostedGlassView? {
			if let glass = view as? ThemePickerFrostedGlassView {
				return glass
			}
			for subview in view.subviews {
				if let match = findFrostedGlass(in: subview) {
					return match
				}
			}
			return nil
		}

		guard let glass = findFrostedGlass(in: pickerHost) else {
			preconditionFailure("SidebarThemePickerPopover must embed a genuine ThemePickerFrostedGlassView (NSVisualEffectView)")
		}
		precondition(glass.material == .hudWindow,
		             "Theme Picker frosted glass must use vibrant .hudWindow material")
		precondition(glass.blendingMode == .behindWindow,
		             "Theme Picker frosted glass must blur behindWindow so live content behind the panel shows through")
		precondition(glass.state == .active,
		             "Theme Picker frosted glass must remain active")
		precondition(glass.maskImage != nil && glass.maskImage?.resizingMode == .stretch,
		             "Theme Picker frosted glass must round corners via stretchable maskImage")
		precondition(glass.appearance?.name == .aqua && pickerPanel.appearance?.name == .aqua,
		             "explicit Light mode on dark purple Space must set Theme Picker glass and panel to .aqua")

		pickerTheme = warmCreamInDarkMode
		pickerHost.rootView = SidebarThemePickerPopover(
			theme: Binding(get: { pickerTheme }, set: { pickerTheme = $0 }),
			onLiveChange: { _ in }
		)
		pickerHost.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(glass.appearance?.name == .darkAqua && pickerPanel.appearance?.name == .darkAqua,
		             "explicit Dark mode on warm cream Space must flip Theme Picker glass and panel to .darkAqua")
		pickerPanel.contentView = nil
	}

	static func testFloatingPanelPlacementAndClamping() {
		let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
		let window = CGRect(x: 100, y: 80, width: 1100, height: 760)
		let sidebar = CGRect(x: 100, y: 80, width: 240, height: 760)
		let anchor = CGRect(x: 180, y: 92, width: 24, height: 24)
		let panelSize = CGSize(width: 286, height: 406)

		let normalOrigin = FloatingThemePickerLayout.panelOrigin(
			anchorFrameInScreen: anchor,
			sidebarFrameInScreen: sidebar,
			windowFrameInScreen: window,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		precondition(normalOrigin.x == sidebar.maxX + 10, "floating panel must appear immediately beside the sidebar")
		precondition(normalOrigin.y == window.minY + 14, "floating panel must float cleanly near the bottom of the window")

		// Near right display edge: must clamp safely inside visible screen bounds.
		let farRightSidebar = CGRect(x: 1180, y: 80, width: 240, height: 760)
		let clampedOrigin = FloatingThemePickerLayout.panelOrigin(
			anchorFrameInScreen: CGRect(x: 1260, y: 92, width: 24, height: 24),
			sidebarFrameInScreen: farRightSidebar,
			windowFrameInScreen: CGRect(x: 1180, y: 80, width: 260, height: 760),
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		precondition(
			clampedOrigin.x + panelSize.width <= screen.maxX - 10,
			"floating panel must clamp horizontally inside visible screen bounds"
		)
	}

	private final class FloatingPanelTestController: ObservableObject {
		@Published var isPresented = false
		@Published var compactContent = false
		@Published var commitCount = 0
		var onDisappearTriggerSync: (() -> Void)?
	}

	private struct FloatingPanelHostTestView: View {
		@ObservedObject var controller: FloatingPanelTestController

		var body: some View {
			Color.clear
				.frame(width: 40, height: 40)
				.floatingThemePickerPanel(isPresented: $controller.isPresented) {
					VStack {
						Text(controller.compactContent ? "Compact" : "Full")
					}
					.frame(width: controller.compactContent ? 120 : 286, height: controller.compactContent ? 100 : 406)
					.onDisappear {
						controller.commitCount += 1
						controller.onDisappearTriggerSync?()
					}
				}
		}
	}

	static func testFloatingThemePickerBridgeLifecycleDismissalAndReopenRace() {
		let controller = FloatingPanelTestController()
		let host = NSHostingView(rootView: FloatingPanelHostTestView(controller: controller))
		host.frame = NSRect(x: 0, y: 0, width: 200, height: 200)

		// 1. Detached view (window == nil): setting isPresented = true must NOT spin an infinite async loop.
		controller.isPresented = true
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))

		// Attaching the host to a headless test window must present the deferred floating panel automatically.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 520),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		window.contentView = host
		window.orderBack(nil)
		defer { window.orderOut(nil) }
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))

		func activePanels(in parent: NSWindow) -> [FloatingThemePickerPanel] {
			(parent.childWindows ?? []).compactMap { $0 as? FloatingThemePickerPanel }
		}

		let initialPanels = activePanels(in: window)
		precondition(initialPanels.count == 1,
		             "attaching a deferred floating theme picker anchor to a window must present exactly 1 panel (got \(initialPanels.count))")
		let panel1 = initialPanels[0]
		precondition(panel1.frame.width >= SidebarThemePickerPopover.panelWidth && panel1.frame.height >= 396,
		             "initial panel size must honor minimum dimensions (got \(panel1.frame.size))")

		// 2. Sizing floor in sync(): shrinking SwiftUI content must preserve the minimum panel size floor.
		controller.compactContent = true
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
		precondition(
			panel1.frame.width >= SidebarThemePickerPopover.panelWidth && panel1.frame.height >= 396,
			"sync() must preserve panel width/height floor when content fittingSize shrinks (got \(panel1.frame.size))"
		)

		// 3. Synchronous SwiftUI update triggered during dismissal (e.g. onDisappear -> onCommit -> model update)
		//    must NOT ghost-reopen the panel while isPresented binding is still draining to false.
		controller.onDisappearTriggerSync = {
			controller.compactContent.toggle()
		}
		panel1.cancelOperation(nil)
		host.layoutSubtreeIfNeeded()
		precondition(activePanels(in: window).isEmpty,
		             "Escape dismissal must detach panel immediately and ignore re-entrant sync while dismissal is pending")
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
		precondition(!controller.isPresented && activePanels(in: window).isEmpty,
		             "after dismissal drains, isPresented must be false and panel must stay closed")
		controller.onDisappearTriggerSync = nil

		// 4. Dismiss-then-reopen race: dismissing via Escape and immediately toggling false -> true
		//    before the queued async binding update executes must keep the reopened panel open.
		controller.isPresented = true
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
		guard let panel2 = activePanels(in: window).first else {
			preconditionFailure("reopening theme picker must present a floating panel")
		}
		panel2.cancelOperation(nil)
		precondition(activePanels(in: window).isEmpty)

		// Immediately transition binding false -> true before RunLoop executes the queued async dismissal block.
		controller.isPresented = false
		host.layoutSubtreeIfNeeded()
		controller.isPresented = true
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
		precondition(
			controller.isPresented && activePanels(in: window).count == 1,
			"dismissing and immediately reopening before RunLoop drains must keep the reopened panel alive"
		)

		// 5. Detaching the host view from the window while panel is open must cleanly dismiss the child panel.
		host.removeFromSuperview()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(activePanels(in: window).isEmpty,
		             "detaching anchor view from its window must dismiss any attached floating theme picker panel")
	}

	static func testThemeAccentTintingEmojiDesaturationAndAiryLightEmptyStage() {
		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let lightColors = BrowserColors(isDark: false)
		let darkColors = BrowserColors(isDark: true)

		// 1. Default and achromatic themes yield nil accent (neutral monochrome fallback).
		precondition(BrowserAppearance.themeAccentColor(for: .default, effectiveAppearance: lightAppearance) == nil)
		precondition(BrowserAppearance.themeAccentColor(for: .default, effectiveAppearance: darkAppearance) == nil)
		let grayTheme = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "808080")],
			intensityFactor: 0.7,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		precondition(BrowserAppearance.themeAccentColor(for: grayTheme, effectiveAppearance: lightAppearance) == nil)

		// 2. Colored themes produce saturated, contrast-safe accent colors for insertion marker and active Space icons.
		let sandLightTheme = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "C8A878")],
			intensityFactor: 0.65,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		let lightAccent = BrowserAppearance.themeAccentColor(for: sandLightTheme, effectiveAppearance: lightAppearance)
		precondition(lightAccent != nil, "colored light theme must derive an accent color")
		let lightAccentSRGB = lightAccent!.usingColorSpace(.sRGB)!
		precondition(lightAccentSRGB.redComponent > lightAccentSRGB.blueComponent + 0.15,
		             "warm sand light accent must retain warm hue separation")
		precondition(lightAccentSRGB.brightnessComponent <= 0.60,
		             "light-mode accent must stay dark enough for crisp contrast on pale light sidebars")

		let markerColor = SidebarInsertionMarker.resolvedStrokeNSColor(colors: lightColors, theme: sandLightTheme)
		precondition(markerColor == lightAccent, "SidebarInsertionMarker must tint in Space theme accent on colored themes")
		let headerIconColor = SidebarSpaceHeaderView.resolvedIconNSColor(colors: lightColors, theme: sandLightTheme, isDropTarget: false)
		precondition(headerIconColor == lightAccent, "active Space header custom icon must tint in Space theme accent")
		let switcherIconColor = SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: lightColors, theme: sandLightTheme)
		precondition(switcherIconColor == lightAccent, "active Space switcher custom icon must tint in Space theme accent")

		// Default theme keeps neutral monochrome marker and icon colors.
		let defaultMarker = SidebarInsertionMarker.resolvedStrokeNSColor(colors: darkColors, theme: .default)!
		let defaultMarkerSRGB = defaultMarker.usingColorSpace(.sRGB)!
		precondition(abs(defaultMarkerSRGB.redComponent - defaultMarkerSRGB.blueComponent) < 0.01)

		// 3. Inactive custom emoji icons in the bottom Space Switcher are desaturated; active stays full saturation.
		precondition(SidebarSpaceSwitcherView.inactiveSpaceIconSaturation(isActive: false) == 0.0)
		precondition(SidebarSpaceSwitcherView.inactiveSpaceIconSaturation(isActive: true) == 1.0)

		// 4. Light-mode empty Space stage backdrops use airy translucent frosted glass alpha.
		let vibrantLightBackdrop = BrowserAppearance.emptyStageBackdropColors(
			for: sandLightTheme,
			effectiveAppearance: lightAppearance
		)
		let vibrantLightAlpha = NSColor(cgColor: vibrantLightBackdrop[0])!.usingColorSpace(.sRGB)!.alphaComponent
		precondition(vibrantLightAlpha <= 0.45 && vibrantLightAlpha >= 0.20,
		             "light-mode vibrant empty stage backdrop must be airy translucent frosted glass (got alpha=\(vibrantLightAlpha))")

		let defaultLightBackdrop = BrowserAppearance.emptyStageBackdropColors(
			for: .default,
			effectiveAppearance: lightAppearance
		)
		let defaultLightAlpha = NSColor(cgColor: defaultLightBackdrop[0])!.usingColorSpace(.sRGB)!.alphaComponent
		precondition(defaultLightAlpha <= 0.45 && defaultLightAlpha >= 0.20,
		             "light-mode default empty stage backdrop must be airy translucent frosted glass (got alpha=\(defaultLightAlpha))")
	}

	private static func findFirstTextField(in view: NSView) -> NSTextField? {
		if let field = view as? NSTextField {
			return field
		}
		for subview in view.subviews {
			if let found = findFirstTextField(in: subview) {
				return found
			}
		}
		return nil
	}

	static func testThreeAxisPolarityAcrossSidebarInputsInsertionMarkersCardsAndChromeOverlays() {
		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!

		// Disagreement case A: dark purple Space surface + explicit Light chrome appearance.
		let darkPurpleInLight = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.306, green: 0.227, blue: 0.353, alpha: 1.0)],
			intensityFactor: 0.90,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		// Disagreement case B: bright warm cream Space surface + explicit Dark chrome appearance.
		let warmCreamInDark = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.980, green: 0.941, blue: 0.863, alpha: 1.0)],
			intensityFactor: 0.90,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "dark"
		)

		precondition(!BrowserAppearance.chromeUsesDarkAppearance(for: darkPurpleInLight, effectiveAppearance: darkAppearance),
		             "Explicit Light Space appearance must keep chrome light even under dark host appearance")
		precondition(BrowserAppearance.usesLightBezelInk(for: darkPurpleInLight, effectiveAppearance: lightAppearance),
		             "Dark purple Space surface must still use light ink on Axis 2")
		precondition(BrowserAppearance.chromeUsesDarkAppearance(for: warmCreamInDark, effectiveAppearance: lightAppearance),
		             "Explicit Dark Space appearance must keep chrome dark even under light host appearance")
		precondition(!BrowserAppearance.usesLightBezelInk(for: warmCreamInDark, effectiveAppearance: darkAppearance),
		             "Warm cream Space surface must still use dark ink on Axis 2")

		// 1. In-sidebar TextField legibility under opposing host appearance via .sidebarSurfaceColorScheme.
		let offscreenWindow = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 120),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		defer { offscreenWindow.close() }

		struct SidebarInputProbe: View {
			let surfaceIsDark: Bool
			@State private var text = "Rename Me"

			var body: some View {
				TextField("Placeholder", text: $text)
					.textFieldStyle(.plain)
					.sidebarSurfaceColorScheme(isDark: surfaceIsDark)
					.frame(width: 220, height: 28)
			}
		}

		let darkInputHost = NSHostingView(rootView: SidebarInputProbe(surfaceIsDark: true))
		darkInputHost.frame = NSRect(x: 0, y: 0, width: 260, height: 44)
		darkInputHost.appearance = lightAppearance
		offscreenWindow.contentView = darkInputHost
		offscreenWindow.layoutIfNeeded()
		darkInputHost.layoutSubtreeIfNeeded()
		if let darkSurfaceField = findFirstTextField(in: darkInputHost) {
			precondition(
				darkSurfaceField.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
				"In-sidebar TextField on a dark Space surface must resolve darkAqua even inside a light chrome host"
			)
		}

		let lightInputHost = NSHostingView(rootView: SidebarInputProbe(surfaceIsDark: false))
		lightInputHost.frame = NSRect(x: 0, y: 0, width: 260, height: 44)
		lightInputHost.appearance = darkAppearance
		offscreenWindow.contentView = lightInputHost
		offscreenWindow.layoutIfNeeded()
		lightInputHost.layoutSubtreeIfNeeded()
		if let lightSurfaceField = findFirstTextField(in: lightInputHost) {
			precondition(
				lightSurfaceField.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua,
				"In-sidebar TextField on a light Space surface must resolve aqua even inside a dark chrome host"
			)
		}

		// 2. Insertion markers stay legible even when colors == nil, on deep indigo dark themes, and at 0% intensity.
		let nilColorsMarker = SidebarInsertionMarker.resolvedStrokeNSColor(
			colors: nil,
			theme: darkPurpleInLight,
			effectiveAppearance: lightAppearance
		)!
		let nilColorsSRGB = BrowserAppearance.resolveSRGB(nilColorsMarker)
		let nilColorsLum = BrowserAppearance.relativeLuminance(
			r: Double(nilColorsSRGB.redComponent),
			g: Double(nilColorsSRGB.greenComponent),
			b: Double(nilColorsSRGB.blueComponent)
		)
		precondition(nilColorsLum > 0.30,
		             "Insertion marker on dark purple Space with colors==nil must lift to legible light ink (got lum=\(nilColorsLum))")

		let indigoDarkTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.322, green: 0.349, blue: 0.753, alpha: 1.0)],
			intensityFactor: 0.90,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "dark"
		)
		let indigoMarker = SidebarInsertionMarker.resolvedStrokeNSColor(
			colors: BrowserColors(isDark: true),
			theme: indigoDarkTheme,
			effectiveAppearance: darkAppearance
		)!
		let indigoSRGB = BrowserAppearance.resolveSRGB(indigoMarker)
		let indigoLum = BrowserAppearance.relativeLuminance(
			r: Double(indigoSRGB.redComponent),
			g: Double(indigoSRGB.greenComponent),
			b: Double(indigoSRGB.blueComponent)
		)
		precondition(indigoLum >= 0.30,
		             "Deep indigo accent on dark surface must be lifted for insertion marker legibility (got lum=\(indigoLum))")

		let zeroIntensityDark = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.90, green: 0.25, blue: 0.25, alpha: 1.0)],
			intensityFactor: 0.0,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "dark"
		)
		let zeroMarker = SidebarInsertionMarker.resolvedStrokeNSColor(
			colors: BrowserColors(isDark: true),
			theme: zeroIntensityDark,
			effectiveAppearance: darkAppearance
		)!
		let zeroSRGB = BrowserAppearance.resolveSRGB(zeroMarker)
		precondition(abs(zeroSRGB.redComponent - zeroSRGB.blueComponent) < 0.02,
		             "0% intensity Space theme must fall back to neutral monochrome insertion marker")

		// 3. Library Space card previews follow Space chrome appearance instead of disagreeing with OS polarity.
		precondition(!SpaceThemeCardBackground.usesDarkBaseFill(for: darkPurpleInLight, effectiveAppearance: darkAppearance),
		             "Explicit Light Space card preview must use light base fill even under dark OS appearance")
		precondition(SpaceThemeCardBackground.usesDarkBaseFill(for: warmCreamInDark, effectiveAppearance: lightAppearance),
		             "Explicit Dark Space card preview must use dark base fill even under light OS appearance")
		precondition(SpaceThemeCardBackground.usesDarkBaseFill(for: .default, effectiveAppearance: darkAppearance),
		             "Auto Space card preview must follow dark OS appearance")
		precondition(!SpaceThemeCardBackground.usesDarkBaseFill(for: .default, effectiveAppearance: lightAppearance),
		             "Auto Space card preview must follow light OS appearance")

		// 4. All chrome/overlay surfaces consistently follow Axis 1 resolved chrome appearance without split mismatches.
		let window = ArcWindow()
		window.setFrame(NSRect(x: -4000, y: -4000, width: 1100, height: 760), display: false)
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let pane1 = StagePaneDescriptor(
			itemID: UUID(),
			title: "Pane One",
			urlString: "https://one.example/",
			isFocused: true
		)
		let pane2 = StagePaneDescriptor(
			itemID: UUID(),
			title: "Pane Two",
			urlString: "https://two.example/",
			isFocused: false
		)
		let pane3 = StagePaneDescriptor(
			itemID: UUID(),
			title: "Pane Three",
			urlString: "https://three.example/",
			isFocused: false
		)

		// Scenario A: Dark window + darkPurpleInLight -> every chrome/overlay surface must resolve Light (.aqua).
		window.appearance = darkAppearance
		container.appearance = darkAppearance
		container.applyTheme(darkPurpleInLight, animated: false)
		container.stage.setDeveloperModeBar(visible: true, animated: false)
		container.stage.setSplitPanes([pane1, pane2], ratios: [0.5, 0.5], orientation: .horizontal, theme: darkPurpleInLight)
		container.tabSwitcherHUD.applyTheme(darkPurpleInLight)
		container.commandBar.show(newTab: false, value: "arc", theme: darkPurpleInLight)
		container.inlineURLBar.show(
			value: "https://one.example/",
			theme: darkPurpleInLight,
			anchorRect: NSRect(x: 8, y: 650, width: 240, height: 36)
		)
		let modalHost = ArcModalPresenter.present(
			in: window,
			id: .quitConfirmation,
			accessibilityIdentifier: "polarityTestModal",
			onCancel: {}
		) { _ in
			QuitConfirmationModalView(onQuitDontAskAgain: {}, onCancel: {}, onQuit: {})
		}!

		precondition(!container.tabSwitcherHUD.model.isDarkSurface,
		             "Tab Switcher HUD must follow Axis 1 light chrome on darkPurpleInLight")
		let hudPanel = container.tabSwitcherHUD.subviews[0]
		for sub in hudPanel.subviews {
			precondition(sub.appearance?.name == .aqua, "Tab Switcher HUD glass/content must match .aqua")
		}
		precondition(!container.stage.developerModeTopBarModel.colors.isDark,
		             "Developer Mode top bar colors must follow Axis 1 light chrome")
		precondition(container.stage.developerModeTopBarHostView.appearance?.name == .aqua,
		             "Developer Mode top bar host view appearance must match .aqua")
		precondition(container.stage.paneViews.count == 2)
		for pane in container.stage.paneViews {
			precondition(!pane.headerModel.colors.isDark, "Newly created Split Pane header must follow Axis 1 light chrome")
			precondition(pane.headerHostingView.appearance?.name == NSAppearance.Name.aqua, "Split Pane header hosting view must match .aqua")
		}
		precondition(!container.commandBar.model.colors.isDark, "Command Bar colors must follow Axis 1 light chrome")
		precondition(container.commandBar.glass.appearance?.name == .aqua, "Command Bar glass must match .aqua")
		for sub in container.commandBar.glass.subviews {
			precondition(sub.appearance?.name == .aqua, "Command Bar content hosting view must match .aqua")
		}
		precondition(!container.inlineURLBar.model.colors.isDark, "Inline URL Bar colors must follow Axis 1 light chrome")
		precondition(container.inlineURLBar.panelContent.appearance?.name == .aqua, "Inline URL Bar panel must match .aqua")
		for sub in container.inlineURLBar.panelContent.subviews {
			precondition(sub.appearance?.name == .aqua, "Inline URL Bar content hosting view must match .aqua")
		}
		precondition(modalHost.transitionState.resolvedColorScheme == .light
			&& modalHost.hostingView?.appearance?.name == NSAppearance.Name.aqua,
		             "Arc modal must follow Axis 1 light chrome")

		// Scenario B: Light window + warmCreamInDark -> all surfaces (including open modal and newly added 3rd pane) flip to Dark (.darkAqua).
		window.appearance = lightAppearance
		container.appearance = lightAppearance
		container.applyTheme(warmCreamInDark, animated: false)
		container.stage.setSplitPanes([pane1, pane2, pane3], ratios: [0.34, 0.33, 0.33], orientation: .horizontal, theme: warmCreamInDark)
		container.tabSwitcherHUD.applyTheme(warmCreamInDark)

		precondition(container.tabSwitcherHUD.model.isDarkSurface,
		             "Tab Switcher HUD must follow Axis 1 dark chrome on warmCreamInDark")
		for sub in hudPanel.subviews {
			precondition(sub.appearance?.name == .darkAqua, "Tab Switcher HUD glass/content must match .darkAqua")
		}
		precondition(container.stage.developerModeTopBarModel.colors.isDark,
		             "Developer Mode top bar colors must follow Axis 1 dark chrome")
		precondition(container.stage.developerModeTopBarHostView.appearance?.name == .darkAqua,
		             "Developer Mode top bar host view appearance must match .darkAqua")
		precondition(container.stage.paneViews.count == 3)
		for pane in container.stage.paneViews {
			precondition(pane.headerModel.colors.isDark, "All Split Pane headers (including newly created pane 3) must follow Axis 1 dark chrome")
			precondition(pane.headerHostingView.appearance?.name == NSAppearance.Name.darkAqua, "Split Pane header hosting view must match .darkAqua")
		}
		precondition(container.commandBar.model.colors.isDark, "Command Bar colors must follow Axis 1 dark chrome")
		precondition(container.commandBar.glass.appearance?.name == .darkAqua, "Command Bar glass must match .darkAqua")
		for sub in container.commandBar.glass.subviews {
			precondition(sub.appearance?.name == .darkAqua, "Command Bar content hosting view must match .darkAqua")
		}
		precondition(container.inlineURLBar.model.colors.isDark, "Inline URL Bar colors must follow Axis 1 dark chrome")
		precondition(container.inlineURLBar.panelContent.appearance?.name == .darkAqua, "Inline URL Bar panel must match .darkAqua")
		for sub in container.inlineURLBar.panelContent.subviews {
			precondition(sub.appearance?.name == .darkAqua, "Inline URL Bar content hosting view must match .darkAqua")
		}
		precondition(modalHost.transitionState.resolvedColorScheme == .dark
			&& modalHost.hostingView?.appearance?.name == NSAppearance.Name.darkAqua,
		             "Open Arc modal must live-update to Axis 1 dark chrome on theme change")

		ArcModalPresenter.dismiss(in: window, animated: false)
		container.commandBar.dismiss()
		container.inlineURLBar.dismiss()
	}

	static func testDeferredThemePreviewClearDoesNotWipeNewerPreview() {
		func drainMainQueue() {
			var drained = false
			DispatchQueue.main.async { drained = true }
			let deadline = Date(timeIntervalSinceNow: 2.0)
			while !drained && Date() < deadline {
				RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
			}
			precondition(drained, "main queue must drain")
		}

		let model = SidebarViewModel()
		let spy = MockSidebarActionDelegate()
		model.delegate = spy

		let themeA = SpaceTheme.ocean
		let themeB = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.9, green: 0.2, blue: 0.2, alpha: 1.0)]
		)

		// Start preview A, schedule deferred clear, then immediately start preview B before drain.
		model.previewTheme(themeA)
		model.scheduleDeferredThemePreviewClear()
		model.previewTheme(themeB)
		drainMainQueue()

		precondition(model.previewedTheme == themeB,
		             "stale deferred theme preview clear must not wipe out a newer active preview")
		precondition(spy.previewedThemes.last == .some(themeB),
		             "delegate must not receive stale nil clear after newer preview started")

		// A deferred clear scheduled for preview B with no newer preview clears cleanly.
		model.scheduleDeferredThemePreviewClear()
		drainMainQueue()
		precondition(model.previewedTheme == nil,
		             "current deferred theme preview clear must clear the active preview when no newer preview began")
	}
}
