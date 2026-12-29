import AppKit
import CoreGraphics
import Foundation

enum SpaceIconAndSwitcherTests {
	static func runAll() {
		testCustomSpaceIconsAndLibraryAvoidAlphaDoubleBlending()
		testCustomSpaceIconLegacyResolution()
		testActiveSpaceIconColorRespectsAccentAndSoftensNeutralLight()
		testResolvedBarLayoutPreventsOverflowAndPreservesActiveSpace()
		testSpaceReorderingClampsWithinBounds()
	}

	private static func maxAlpha(
		pixelSize: Int = 28,
		callerAlpha: CGFloat,
		draw: (CGContext, CGRect, CGColor) -> Void
	) -> (maxAlpha: UInt8, visiblePixels: Int) {
		var pixels = [UInt8](repeating: 0, count: pixelSize * pixelSize * 4)
		let colorSpace = CGColorSpaceCreateDeviceRGB()
		let ctx = CGContext(
			data: &pixels,
			width: pixelSize,
			height: pixelSize,
			bitsPerComponent: 8,
			bytesPerRow: pixelSize * 4,
			space: colorSpace,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)!
		let fill = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: callerAlpha).cgColor
		draw(ctx, CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize), fill)

		var highest: UInt8 = 0
		var visible = 0
		for i in stride(from: 3, to: pixels.count, by: 4) {
			let a = pixels[i]
			if a > highest { highest = a }
			if a > 10 { visible += 1 }
		}
		return (highest, visible)
	}

	static func testCustomSpaceIconsAndLibraryAvoidAlphaDoubleBlending() {
		// Semi-transparent inactive icons must composite in a single transparency layer so overlapping
		// subpaths (e.g. music beam + stems, campfire crossed logs, planet ring + sphere, library box + slot)
		// never darken past the requested caller alpha.
		let callerAlpha: CGFloat = 0.28
		let maxAllowed = UInt8((callerAlpha * 255.0).rounded()) + 3

		for icon in ArcCustomSpaceIcon.allCases {
			let result = maxAlpha(callerAlpha: callerAlpha) { ctx, rect, fill in
				icon.draw(in: ctx, rect: rect, fillColor: fill)
			}
			precondition(result.visiblePixels > 0, "\(icon.rawValue) must render visible pixels")
			precondition(
				result.maxAlpha <= maxAllowed,
				"\(icon.rawValue) must not double-blend semi-transparent subpaths (maxAlpha=\(result.maxAlpha), allowed<=\(maxAllowed))"
			)
		}

		let library = maxAlpha(pixelSize: 33, callerAlpha: callerAlpha) { ctx, rect, fill in
			ArcLibraryIconView.draw(in: ctx, rect: rect, fillColor: fill)
		}
		precondition(library.visiblePixels > 0, "ArcLibraryIconView must render visible pixels")
		precondition(
			library.maxAlpha <= maxAllowed,
			"ArcLibraryIconView must not double-blend semi-transparent subpaths (maxAlpha=\(library.maxAlpha), allowed<=\(maxAllowed))"
		)
	}

	static func testCustomSpaceIconLegacyResolution() {
		for icon in ArcCustomSpaceIcon.allCases {
			precondition(ArcCustomSpaceIcon.resolved(from: icon.rawValue) == icon)
		}
		precondition(ArcCustomSpaceIcon.resolved(from: "globe") == .planet)
		precondition(ArcCustomSpaceIcon.resolved(from: "music.note") == .music)
		precondition(ArcCustomSpaceIcon.resolved(from: "terminal") == .terminal)
		precondition(ArcCustomSpaceIcon.resolved(from: "doc.on.doc") == .copy)
		precondition(ArcCustomSpaceIcon.resolved(from: "star.fill") == nil)
		precondition(ArcCustomSpaceIcon.resolved(from: "") == nil)
	}

	static func testActiveSpaceIconColorRespectsAccentAndSoftensNeutralLight() {
		let lightColors = BrowserColors(isDark: false)
		let sand = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "C8A878")],
			intensityFactor: 0.65,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		let expectedSandAccent = lightColors.themeAccentColor(for: sand)
		precondition(expectedSandAccent != nil)
		precondition(
			SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: lightColors, theme: sand) == expectedSandAccent,
			"active Space icon must preserve the full theme accent on vibrant themes"
		)
		let neutral = SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: lightColors, theme: .default)
			.usingColorSpace(.sRGB)!
		precondition(
			neutral.alphaComponent < 0.85,
			"neutral light-theme active Space icon must stay softened charcoal rather than pure opaque black (alpha=\(neutral.alphaComponent))"
		)

		// Muted low-saturation theme (e.g. sage) harmonizes saturation downward rather than neon-boosting.
		let mutedSage = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "8DA994")],
			intensityFactor: 0.75,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		let rawSageAccent = lightColors.themeAccentColor(for: mutedSage)!.usingColorSpace(.sRGB)!
		let harmonizedSage = SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: lightColors, theme: mutedSage)
			.usingColorSpace(.sRGB)!
		precondition(
			harmonizedSage.saturationComponent < rawSageAccent.saturationComponent,
			"muted sage active Space icon must harmonize saturation below the raw boosted accent"
		)
		precondition(
			harmonizedSage.greenComponent > harmonizedSage.redComponent &&
			harmonizedSage.greenComponent > harmonizedSage.blueComponent,
			"harmonized sage active Space icon must retain its green hue"
		)
	}

	static func testResolvedBarLayoutPreventsOverflowAndPreservesActiveSpace() {
		let wide = SidebarSpaceSwitcherView.resolvedBarLayout(
			availableWidth: 260,
			spaceCount: 8,
			activeIndex: 0,
			hoveredIndex: nil
		)
		let wideTotal = wide.itemWidths.reduce(0, +) + wide.spacing * CGFloat(max(0, wide.itemWidths.count - 1))
		precondition(wideTotal <= 260.01 && wide.itemWidths.allSatisfy { $0 > 0 })
		precondition(wide.compactAsDot.allSatisfy { !$0 })

		let narrow = SidebarSpaceSwitcherView.resolvedBarLayout(
			availableWidth: 120,
			spaceCount: 10,
			activeIndex: 4,
			hoveredIndex: 7
		)
		let narrowTotal = narrow.itemWidths.reduce(0, +) + narrow.spacing * CGFloat(max(0, narrow.itemWidths.count - 1))
		precondition(narrowTotal <= 120.01 && narrow.itemWidths.allSatisfy { $0 > 0 })
		precondition(narrow.compactAsDot.count == 10)
		precondition(!narrow.compactAsDot[4], "active Space must remain uncollapsed when inactive Spaces compress to dots")
		precondition(narrow.compactAsDot.enumerated().allSatisfy { idx, isDot in idx == 4 || isDot })
	}

	static func testSpaceReorderingClampsWithinBounds() {
		let ids = (0..<4).map { _ in UUID() }
		let clampedLeft = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: ids,
			draggedID: ids[0],
			translationX: -SidebarSpaceSwitcherView.spaceButtonStride * 5
		)
		precondition(clampedLeft.order == ids && clampedLeft.stepDelta == 0)

		let clampedRight = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: ids,
			draggedID: ids[3],
			translationX: SidebarSpaceSwitcherView.spaceButtonStride * 5
		)
		precondition(clampedRight.order == ids && clampedRight.stepDelta == 0)

		let moved = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: ids,
			draggedID: ids[1],
			translationX: SidebarSpaceSwitcherView.spaceButtonStride * 2
		)
		precondition(moved.order == [ids[0], ids[2], ids[3], ids[1]] && moved.stepDelta == 2)
		precondition(Set(moved.order).count == ids.count)

		// Stationary-bar slot-geometry reorder: clamping, hysteresis anti-oscillation, and Tier 3 unequal widths.
		let availableWidth: CGFloat = 180
		let layout = SidebarSpaceSwitcherView.resolvedBarLayout(
			availableWidth: availableWidth,
			spaceCount: ids.count,
			activeIndex: 0,
			hoveredIndex: nil
		)
		let origins = SidebarSpaceSwitcherView.slotOriginsX(availableWidth: availableWidth, layout: layout)
		precondition(origins.count == ids.count)
		let barMinX = origins[0]
		let barMaxOrigin = origins[3]
		let clampedOriginLeft = SidebarSpaceSwitcherView.clampedDraggedOriginX(
			startOriginX: origins[0],
			translationX: -200,
			draggedWidth: layout.itemWidths[0],
			slotOrigins: origins,
			layout: layout
		)
		let clampedOriginRight = SidebarSpaceSwitcherView.clampedDraggedOriginX(
			startOriginX: origins[0],
			translationX: 400,
			draggedWidth: layout.itemWidths[0],
			slotOrigins: origins,
			layout: layout
		)
		precondition(abs(clampedOriginLeft - barMinX) < 0.01 && abs(clampedOriginRight - barMaxOrigin) < 0.01,
		             "dragged Space icon origin must stay strictly clamped within Space bar slot bounds")

		// Dragging right past slot 0/1 midpoint + hysteresis swaps once; hovering right back at midpoint must NOT ping-pong.
		let center0 = origins[0] + layout.itemWidths[0] * 0.5
		let center1 = origins[1] + layout.itemWidths[1] * 0.5
		let midpoint01 = (center0 + center1) * 0.5
		let justPastMid = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: ids,
			draggedID: ids[0],
			draggedCenterX: midpoint01 + 0.5,
			availableWidth: availableWidth,
			layout: layout
		)
		precondition(justPastMid.stepDelta == 0 && justPastMid.order == ids,
		             "hysteresis must hold order steady right at the midpoint")

		let swappedRight = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: ids,
			draggedID: ids[0],
			draggedCenterX: midpoint01 + 4.0,
			availableWidth: availableWidth,
			layout: layout
		)
		precondition(swappedRight.stepDelta == 1 && swappedRight.order == [ids[1], ids[0], ids[2], ids[3]],
		             "crossing midpoint + hysteresis must advance Space cleanly by one slot")

		let jitterAtMidAfterSwap = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: swappedRight.order,
			draggedID: ids[0],
			draggedCenterX: midpoint01,
			availableWidth: availableWidth,
			layout: layout
		)
		precondition(jitterAtMidAfterSwap.stepDelta == 0 && jitterAtMidAfterSwap.order == swappedRight.order,
		             "cursor jitter around the midpoint after swapping must never ping-pong Space back")

		let swappedBackLeft = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: swappedRight.order,
			draggedID: ids[0],
			draggedCenterX: midpoint01 - 4.0,
			availableWidth: availableWidth,
			layout: layout
		)
		precondition(swappedBackLeft.stepDelta == -1 && swappedBackLeft.order == ids,
		             "dragging deliberately left past midpoint - hysteresis must restore original slot")
	}
}
