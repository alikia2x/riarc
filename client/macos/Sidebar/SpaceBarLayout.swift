import AppKit
import QuartzCore
import SwiftUI

// MARK: - 3-Tier Space Bar Layout, Color Harmonization & Reorder Math

extension SpaceBarView {
	static let topPadding: CGFloat = 6
	static let bottomPadding: CGFloat = 10
	static let height: CGFloat = 44
	static let spaceButtonSize: CGFloat = 28
	static let spaceButtonCornerRadius: CGFloat = 8
	static let spaceButtonSpacing: CGFloat = 2
	static let spaceButtonStride: CGFloat = spaceButtonSize + spaceButtonSpacing
	static let spaceIconGlyphSize: CGFloat = 15.5
	static let iconlessDotDiameter: CGFloat = 7.5
	static let horizontalEdgePadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let accessoryGap: CGFloat = 6
	static let spaceReorderHysteresisFraction: CGFloat = 0.08
	static let spaceDragStartThreshold: CGFloat = 5.0

	struct BarLayout: Equatable, Sendable {
		let spacing: CGFloat
		let itemWidths: [CGFloat]
		let compactAsDot: [Bool]
		let dragStride: CGFloat
	}

	struct SlotFrame: Equatable, Sendable {
		let spaceID: UUID
		let index: Int
		let frame: CGRect
		let compactAsDot: Bool
		let isActive: Bool
	}

	// MARK: - Color Harmonization

	static func activeSpaceIconNSColor(
		colors: BrowserColors,
		theme: SpaceTheme
	) -> NSColor {
		guard let accent = colors.themeAccentColor(for: theme) else {
			return colors.text.withAlphaComponent(colors.isDark ? 0.95 : 0.72)
		}
		// Harmonize muted low-saturation themes (such as sage/slate) so the bottom-bar active
		// icon keeps Original Arc's deep restrained tone instead of an over-saturated accent,
		// while leaving vibrant themes at their full derived theme accent.
		if let rep = BrowserAppearance.representativeThemeRGB(for: theme) {
			let raw = NSColor(srgbRed: CGFloat(rep.r), green: CGFloat(rep.g), blue: CGFloat(rep.b), alpha: 1.0)
			var rawHue: CGFloat = 0, rawSat: CGFloat = 0, rawBri: CGFloat = 0, rawAlpha: CGFloat = 1
			raw.getHue(&rawHue, saturation: &rawSat, brightness: &rawBri, alpha: &rawAlpha)
			if rawSat < 0.32 {
				let srgb = accent.usingColorSpace(.sRGB) ?? accent
				var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
				srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
				let harmonizedSat: CGFloat = min(s, max(rawSat * 1.95, 0.26))
				let harmonizedBri: CGFloat = colors.isDark ? min(b, 0.84) : min(b, 0.445)
				return NSColor(hue: h, saturation: harmonizedSat, brightness: harmonizedBri, alpha: 1.0)
					.usingColorSpace(.sRGB) ?? accent
			}
		}
		return accent
	}

	static func inactiveSpaceIconSaturation(isActive: Bool) -> Double {
		isActive ? 1.0 : 0.0
	}

	// MARK: - 3-Tier Bar Layout & Slot Frames

	/// Computes non-clipping horizontal slot widths and dot-compression flags for the bottom Space bar.
	/// Guarantees every Space fits inside `availableWidth` without horizontal scrolling or sliced icons.
	static func resolvedBarLayout(
		availableWidth: CGFloat,
		spaceCount: Int,
		activeIndex: Int?,
		hoveredIndex: Int?,
		draggedIndex: Int? = nil
	) -> BarLayout {
		guard spaceCount > 0 else {
			return BarLayout(spacing: spaceButtonSpacing, itemWidths: [], compactAsDot: [], dragStride: spaceButtonStride)
		}
		let safeWidth = max(1, availableWidth)
		let count = CGFloat(spaceCount)
		let gapCount = CGFloat(max(0, spaceCount - 1))

		// Tier 1: Full 28pt buttons fit comfortably.
		let fullTotal = count * spaceButtonSize + gapCount * spaceButtonSpacing
		if fullTotal <= safeWidth {
			return BarLayout(
				spacing: spaceButtonSpacing,
				itemWidths: Array(repeating: spaceButtonSize, count: spaceCount),
				compactAsDot: Array(repeating: false, count: spaceCount),
				dragStride: spaceButtonStride
			)
		}

		// Tier 2: Compress button width down to 20pt while keeping every icon full-featured and unclipped.
		let minFullIconButtonWidth: CGFloat = 20
		if count * minFullIconButtonWidth <= safeWidth {
			let perSlot = safeWidth / count
			let spacing: CGFloat = perSlot >= 24 ? 1.5 : 0
			let width = max(minFullIconButtonWidth, min(spaceButtonSize, (safeWidth - gapCount * spacing) / count))
			return BarLayout(
				spacing: spacing,
				itemWidths: Array(repeating: width, count: spaceCount),
				compactAsDot: Array(repeating: false, count: spaceCount),
				dragStride: max(16, width + spacing)
			)
		}

		// Tier 3: Narrow sidebar / many Spaces — keep the active Space (and any Space currently
		// being reordered) full-sized so icons remain readable and never collide with neighboring
		// dots, while collapsing inactive stationary Spaces into compact evenly-spaced dots.
		_ = hoveredIndex
		let validDraggedIndex: Int? = draggedIndex.flatMap { ($0 >= 0 && $0 < spaceCount) ? $0 : nil }
		let validActiveIndex: Int? = activeIndex.flatMap { ($0 >= 0 && $0 < spaceCount) ? $0 : nil }
		let hasDragged = validDraggedIndex != nil
		let hasDistinctActive = validActiveIndex != nil && validActiveIndex != validDraggedIndex
		let compactCount = spaceCount - (hasDragged ? 1 : 0) - (hasDistinctActive ? 1 : 0)

		var draggedWidth: CGFloat = hasDragged ? min(24, safeWidth) : 0
		var activeWidth: CGFloat = hasDistinctActive ? min(24, safeWidth) : 0
		var compactWidth: CGFloat = 0

		if compactCount > 0 {
			let preferredCompactFloor: CGFloat = 6.5
			let minCompactFloor: CGFloat = 4.5
			let preferredActiveMin: CGFloat = 20
			let minActiveWidth: CGFloat = 18
			let minDraggedWidth: CGFloat = 22

			var remaining = safeWidth - draggedWidth - activeWidth
			if remaining >= CGFloat(compactCount) * preferredCompactFloor {
				compactWidth = min(18, remaining / CGFloat(compactCount))
			} else {
				if hasDistinctActive {
					let neededForPreferredDots = CGFloat(compactCount) * preferredCompactFloor
					let candidateActive = safeWidth - draggedWidth - neededForPreferredDots
					activeWidth = min(24, max(preferredActiveMin, candidateActive))
				}
				remaining = safeWidth - draggedWidth - activeWidth
				if remaining >= CGFloat(compactCount) * minCompactFloor {
					compactWidth = remaining / CGFloat(compactCount)
				} else {
					if hasDistinctActive {
						let neededForMinDots = CGFloat(compactCount) * minCompactFloor
						let candidateActive = safeWidth - draggedWidth - neededForMinDots
						activeWidth = min(preferredActiveMin, max(minActiveWidth, candidateActive))
					}
					if hasDragged && (safeWidth - draggedWidth - activeWidth) < CGFloat(compactCount) * minCompactFloor {
						let neededForMinDots = CGFloat(compactCount) * minCompactFloor
						let candidateDragged = safeWidth - activeWidth - neededForMinDots
						draggedWidth = min(24, max(minDraggedWidth, candidateDragged))
					}
					remaining = safeWidth - draggedWidth - activeWidth
					if remaining >= CGFloat(compactCount) * 3.5 {
						compactWidth = remaining / CGFloat(compactCount)
					} else {
						let dotBudget = CGFloat(compactCount) * 3.5
						let fullBudget = max(0, safeWidth - dotBudget)
						if hasDragged && hasDistinctActive {
							draggedWidth = fullBudget * 0.55
							activeWidth = fullBudget * 0.45
						} else if hasDragged {
							draggedWidth = fullBudget
						} else if hasDistinctActive {
							activeWidth = fullBudget
						}
						compactWidth = max(1, (safeWidth - draggedWidth - activeWidth) / CGFloat(compactCount))
					}
				}
			}
		} else if hasDragged && hasDistinctActive {
			let totalDesired = draggedWidth + activeWidth
			if totalDesired > safeWidth {
				let scale = safeWidth / max(1, totalDesired)
				draggedWidth *= scale
				activeWidth *= scale
			}
		} else if hasDragged {
			draggedWidth = min(24, safeWidth)
		} else if hasDistinctActive {
			activeWidth = min(24, safeWidth)
		}

		var widths: [CGFloat] = []
		var dots: [Bool] = []
		widths.reserveCapacity(spaceCount)
		dots.reserveCapacity(spaceCount)
		for idx in 0..<spaceCount {
			if idx == validDraggedIndex {
				widths.append(draggedWidth)
				dots.append(false)
			} else if idx == validActiveIndex {
				widths.append(activeWidth)
				dots.append(false)
			} else {
				widths.append(compactWidth)
				dots.append(true)
			}
		}
		return BarLayout(
			spacing: 0,
			itemWidths: widths,
			compactAsDot: dots,
			dragStride: max(12, safeWidth / count)
		)
	}

	static func slotOriginsX(
		availableWidth: CGFloat,
		layout: BarLayout
	) -> [CGFloat] {
		let count = layout.itemWidths.count
		guard count > 0 else { return [] }
		let totalWidth = layout.itemWidths.reduce(0, +)
			+ layout.spacing * CGFloat(max(0, count - 1))
		var cursorX = max(0, (availableWidth - totalWidth) * 0.5)
		var origins: [CGFloat] = []
		origins.reserveCapacity(count)
		for width in layout.itemWidths {
			origins.append(cursorX)
			cursorX += width + layout.spacing
		}
		return origins
	}

	/// Computes full slot geometry in stationary track coordinates for the current Space order,
	/// dynamically updating Tier-3 widths and centers whenever the active Space shifts index.
	static func computeSlotFrames(
		orderedSpaceIDs: [UUID],
		activeSpaceID: UUID?,
		availableWidth: CGFloat,
		barHeight: CGFloat = spaceButtonSize,
		hoveredSpaceID: UUID? = nil,
		draggedSpaceID: UUID? = nil
	) -> (layout: BarLayout, slots: [SlotFrame]) {
		guard !orderedSpaceIDs.isEmpty else {
			return (
				BarLayout(spacing: spaceButtonSpacing, itemWidths: [], compactAsDot: [], dragStride: spaceButtonStride),
				[]
			)
		}
		let activeIndex = activeSpaceID.flatMap { orderedSpaceIDs.firstIndex(of: $0) }
		let hoveredIndex = hoveredSpaceID.flatMap { orderedSpaceIDs.firstIndex(of: $0) }
		let draggedIndex = draggedSpaceID.flatMap { orderedSpaceIDs.firstIndex(of: $0) }
		let layout = resolvedBarLayout(
			availableWidth: availableWidth,
			spaceCount: orderedSpaceIDs.count,
			activeIndex: activeIndex,
			hoveredIndex: hoveredIndex,
			draggedIndex: draggedIndex
		)
		let origins = slotOriginsX(availableWidth: availableWidth, layout: layout)
		var slots: [SlotFrame] = []
		slots.reserveCapacity(orderedSpaceIDs.count)
		for idx in orderedSpaceIDs.indices {
			let spaceID = orderedSpaceIDs[idx]
			let originX = idx < origins.count ? origins[idx] : 0
			let width = idx < layout.itemWidths.count ? layout.itemWidths[idx] : spaceButtonSize
			let isDot = idx < layout.compactAsDot.count ? layout.compactAsDot[idx] : false
			slots.append(
				SlotFrame(
					spaceID: spaceID,
					index: idx,
					frame: CGRect(x: originX, y: 0, width: width, height: barHeight),
					compactAsDot: isDot,
					isActive: activeIndex == idx
				)
			)
		}
		return (layout, slots)
	}

	// MARK: - Drag Clamping & Reorder Math

	static func clampedDraggedOriginX(
		startOriginX: CGFloat,
		translationX: CGFloat,
		draggedWidth: CGFloat,
		slotOrigins: [CGFloat],
		layout: BarLayout
	) -> CGFloat {
		let minX = slotOrigins.first ?? 0
		let lastOrigin = slotOrigins.last ?? minX
		let lastWidth = layout.itemWidths.last ?? draggedWidth
		let maxX = max(minX, lastOrigin + lastWidth - draggedWidth)
		return min(maxX, max(minX, startOriginX + translationX))
	}

	static func clampedDraggedOriginX(
		desiredOriginX: CGFloat,
		draggedWidth: CGFloat,
		trackWidth: CGFloat,
		slotOrigins: [CGFloat],
		layout: BarLayout
	) -> CGFloat {
		let slotMinX = slotOrigins.first ?? 0
		let lastOrigin = slotOrigins.last ?? slotMinX
		let lastWidth = layout.itemWidths.last ?? draggedWidth
		let slotSpanMaxX = max(slotMinX, lastOrigin + lastWidth - draggedWidth)
		let barMinX = max(0, min(slotMinX, max(0, trackWidth - draggedWidth)))
		let barMaxX = min(max(0, trackWidth - draggedWidth), max(barMinX, slotSpanMaxX))
		return min(barMaxX, max(barMinX, desiredOriginX))
	}

	/// Computes the next Space ID ordering for a horizontal drag gesture using uniform stride.
	static func reorderedSpaceIDs(
		currentOrder: [UUID],
		draggedID: UUID,
		translationX: CGFloat,
		stride: CGFloat = SpaceBarView.spaceButtonStride
	) -> (order: [UUID], stepDelta: Int) {
		guard stride > 0,
		      let currentIndex = currentOrder.firstIndex(of: draggedID) else {
			return (currentOrder, 0)
		}
		let rawStep = Int((translationX / stride).rounded())
		guard rawStep != 0 else { return (currentOrder, 0) }
		let targetIndex = max(0, min(currentOrder.count - 1, currentIndex + rawStep))
		guard targetIndex != currentIndex else { return (currentOrder, 0) }
		var updated = currentOrder
		let moved = updated.remove(at: currentIndex)
		updated.insert(moved, at: targetIndex)
		return (updated, targetIndex - currentIndex)
	}

	/// Slot-geometry reorder with hysteresis in stationary bar coordinates so dragging across
	/// equal-width or uneven Tier-3 Space slots never oscillates around a midpoint.
	///
	/// Uses the swap-invariant pair midpoint `(leftOrigin + rightOrigin + rightWidth) * 0.5`
	/// and invariant pair span `(leftWidth + rightWidth) * 0.5 + spacing`, which matches
	/// `(leftCenter + rightCenter) * 0.5` identically on equal-width slots and stays invariant
	/// when swapping an unequal Tier-3 active icon with a compact dot.
	static func reorderedSpaceIDs(
		currentOrder: [UUID],
		draggedID: UUID,
		draggedCenterX: CGFloat,
		availableWidth: CGFloat,
		layout: BarLayout,
		hysteresisFraction: CGFloat = SpaceBarView.spaceReorderHysteresisFraction
	) -> (order: [UUID], stepDelta: Int) {
		guard currentOrder.count == layout.itemWidths.count,
		      let currentIndex = currentOrder.firstIndex(of: draggedID) else {
			return (currentOrder, 0)
		}
		let origins = slotOriginsX(availableWidth: availableWidth, layout: layout)
		guard origins.count == currentOrder.count else { return (currentOrder, 0) }
		var targetIndex = currentIndex

		while targetIndex + 1 < origins.count {
			let leftOrigin = origins[targetIndex]
			let leftWidth = layout.itemWidths[targetIndex]
			let rightOrigin = origins[targetIndex + 1]
			let rightWidth = layout.itemWidths[targetIndex + 1]
			let pairMid = (leftOrigin + rightOrigin + rightWidth) * 0.5
			let span = max(1, (leftWidth + rightWidth) * 0.5 + layout.spacing)
			if draggedCenterX > pairMid + span * hysteresisFraction {
				targetIndex += 1
			} else {
				break
			}
		}

		if targetIndex == currentIndex {
			while targetIndex > 0 {
				let leftOrigin = origins[targetIndex - 1]
				let leftWidth = layout.itemWidths[targetIndex - 1]
				let rightOrigin = origins[targetIndex]
				let rightWidth = layout.itemWidths[targetIndex]
				let pairMid = (leftOrigin + rightOrigin + rightWidth) * 0.5
				let span = max(1, (leftWidth + rightWidth) * 0.5 + layout.spacing)
				if draggedCenterX < pairMid - span * hysteresisFraction {
					targetIndex -= 1
				} else {
					break
				}
			}
		}

		guard targetIndex != currentIndex else { return (currentOrder, 0) }
		var updated = currentOrder
		let moved = updated.remove(at: currentIndex)
		updated.insert(moved, at: targetIndex)
		return (updated, targetIndex - currentIndex)
	}

	/// Dynamic Tier-3-aware reorder that recomputes `computeSlotFrames` after each single-slot
	/// swap so multi-slot fast drags across an uneven active icon + dot strip stay strictly
	/// aligned with live slot geometry without oscillation.
	static func reorderedSpaceIDsDynamic(
		currentOrder: [UUID],
		activeSpaceID: UUID?,
		draggedID: UUID,
		draggedCenterX: CGFloat,
		availableWidth: CGFloat,
		hysteresisFraction: CGFloat = SpaceBarView.spaceReorderHysteresisFraction
	) -> (order: [UUID], stepDelta: Int) {
		guard let startIndex = currentOrder.firstIndex(of: draggedID) else {
			return (currentOrder, 0)
		}
		var order = currentOrder
		var index = startIndex

		while index + 1 < order.count {
			let (layout, slots) = computeSlotFrames(
				orderedSpaceIDs: order,
				activeSpaceID: activeSpaceID,
				availableWidth: availableWidth,
				draggedSpaceID: draggedID
			)
			let left = slots[index].frame
			let right = slots[index + 1].frame
			let pairMid = (left.minX + right.maxX) * 0.5
			let span = max(1, (left.width + right.width) * 0.5 + layout.spacing)
			if draggedCenterX > pairMid + span * hysteresisFraction {
				order.swapAt(index, index + 1)
				index += 1
			} else {
				break
			}
		}

		if index == startIndex {
			while index > 0 {
				let (layout, slots) = computeSlotFrames(
					orderedSpaceIDs: order,
					activeSpaceID: activeSpaceID,
					availableWidth: availableWidth,
					draggedSpaceID: draggedID
				)
				let left = slots[index - 1].frame
				let right = slots[index].frame
				let pairMid = (left.minX + right.maxX) * 0.5
				let span = max(1, (left.width + right.width) * 0.5 + layout.spacing)
				if draggedCenterX < pairMid - span * hysteresisFraction {
					order.swapAt(index - 1, index)
					index -= 1
				} else {
					break
				}
			}
		}

		return (order, index - startIndex)
	}

	// MARK: - Springs

	static func spaceReorderSpringAnimation() -> Animation {
		.spring(duration: 0.20, bounce: 0.0)
	}

	static func siblingPositionSpring(from: CGPoint, to: CGPoint) -> CASpringAnimation {
		let spring = CASpringAnimation(keyPath: "position")
		spring.mass = 1.0
		spring.stiffness = 380.0
		spring.damping = 2.0 * sqrt(spring.mass * spring.stiffness)
		spring.fromValue = NSValue(point: from)
		spring.toValue = NSValue(point: to)
		spring.duration = min(0.24, spring.settlingDuration)
		return spring
	}

	static func plusRotationSpring(fromRadians: CGFloat, toRadians: CGFloat) -> CASpringAnimation {
		let spring = CASpringAnimation(keyPath: "transform.rotation.z")
		spring.mass = 1.0
		spring.stiffness = 380.0
		spring.damping = 2.0 * sqrt(spring.mass * spring.stiffness)
		spring.fromValue = NSNumber(value: Double(fromRadians))
		spring.toValue = NSNumber(value: Double(toRadians))
		spring.duration = min(0.24, spring.settlingDuration)
		return spring
	}
}
