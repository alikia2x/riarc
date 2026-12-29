import AppKit
import SwiftUI

struct SidebarSpaceSwitcherView: View {
	static let topPadding: CGFloat = 4
	static let bottomPadding: CGFloat = 8
	static let height: CGFloat = 40
	static let spaceButtonSize: CGFloat = 28
	static let spaceButtonCornerRadius: CGFloat = 8
	static let spaceButtonSpacing: CGFloat = 2
	static let spaceButtonStride: CGFloat = spaceButtonSize + spaceButtonSpacing
	static let spaceIconGlyphSize: CGFloat = 14
	static let iconlessDotDiameter: CGFloat = 7.5

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var libraryButtonHovered = false
	@State private var plusButtonHovered = false
	@State private var orderedSpaceIDs: [UUID] = []
	@State private var draggedSpaceID: UUID?
	@State private var dragStartOriginX: CGFloat = 0
	@State private var draggedOriginX: CGFloat = 0
	@GestureState private var isSpaceDragGestureActive = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func activeSpaceIconNSColor(
		colors: BrowserColors,
		theme: SpaceTheme
	) -> NSColor {
		guard let accent = colors.themeAccentColor(for: theme) else {
			return colors.text.withAlphaComponent(colors.isDark ? 0.90 : 0.72)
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

	struct BarLayout: Equatable {
		let spacing: CGFloat
		let itemWidths: [CGFloat]
		let compactAsDot: [Bool]
		let dragStride: CGFloat
	}

	/// Computes non-clipping horizontal slot widths and dot-compression flags for the bottom Space bar.
	/// Guarantees every Space fits inside `availableWidth` without horizontal scrolling or sliced icons.
	static func resolvedBarLayout(
		availableWidth: CGFloat,
		spaceCount: Int,
		activeIndex: Int?,
		hoveredIndex: Int?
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

		// Tier 3: Narrow sidebar / many Spaces — keep ONLY the active Space full-sized and
		// collapse all inactive Spaces into evenly-spaced dots (matching Original Arc 00:15-00:19)
		// so hovering across dots never causes horizontal jitter or clipped icons.
		var fullIndices: Set<Int> = []
		if let activeIndex, activeIndex >= 0 && activeIndex < spaceCount {
			fullIndices.insert(activeIndex)
		}
		_ = hoveredIndex
		let fullCount = fullIndices.count
		let compactCount = spaceCount - fullCount
		let preferredFullWidth: CGFloat = min(24, safeWidth / max(1, CGFloat(fullCount)))
		let compactWidth: CGFloat
		let resolvedFullWidth: CGFloat
		if compactCount > 0 {
			let remaining = safeWidth - CGFloat(fullCount) * preferredFullWidth
			if remaining >= CGFloat(compactCount) * 10 {
				resolvedFullWidth = preferredFullWidth
				compactWidth = min(18, remaining / CGFloat(compactCount))
			} else {
				let equal = safeWidth / count
				resolvedFullWidth = equal
				compactWidth = equal
			}
		} else {
			resolvedFullWidth = safeWidth / count
			compactWidth = resolvedFullWidth
		}

		var widths: [CGFloat] = []
		var dots: [Bool] = []
		widths.reserveCapacity(spaceCount)
		dots.reserveCapacity(spaceCount)
		for idx in 0..<spaceCount {
			let isFull = fullIndices.contains(idx)
			widths.append(isFull ? resolvedFullWidth : compactWidth)
			dots.append(!isFull)
		}
		return BarLayout(
			spacing: 0,
			itemWidths: widths,
			compactAsDot: dots,
			dragStride: max(12, safeWidth / count)
		)
	}

	@State private var hoveredSpaceID: UUID?

	static let spaceReorderHysteresisFraction: CGFloat = 0.08

	static func spaceReorderSpringAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: 0.20, bounce: 0.0)
		}
		return .spring(response: 0.20, dampingFraction: 1.0)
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

	/// Computes the next Space ID ordering for a horizontal drag gesture in the bottom Space switcher bar.
	static func reorderedSpaceIDs(
		currentOrder: [UUID],
		draggedID: UUID,
		translationX: CGFloat,
		stride: CGFloat = SidebarSpaceSwitcherView.spaceButtonStride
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
	static func reorderedSpaceIDs(
		currentOrder: [UUID],
		draggedID: UUID,
		draggedCenterX: CGFloat,
		availableWidth: CGFloat,
		layout: BarLayout,
		hysteresisFraction: CGFloat = SidebarSpaceSwitcherView.spaceReorderHysteresisFraction
	) -> (order: [UUID], stepDelta: Int) {
		guard currentOrder.count == layout.itemWidths.count,
		      let currentIndex = currentOrder.firstIndex(of: draggedID) else {
			return (currentOrder, 0)
		}
		let origins = slotOriginsX(availableWidth: availableWidth, layout: layout)
		guard origins.count == currentOrder.count else { return (currentOrder, 0) }
		let centers = zip(origins, layout.itemWidths).map { $0 + $1 * 0.5 }
		var targetIndex = currentIndex

		while targetIndex + 1 < centers.count {
			let leftCenter = centers[targetIndex]
			let rightCenter = centers[targetIndex + 1]
			let mid = (leftCenter + rightCenter) * 0.5
			let span = max(1, rightCenter - leftCenter)
			if draggedCenterX > mid + span * hysteresisFraction {
				targetIndex += 1
			} else {
				break
			}
		}

		if targetIndex == currentIndex {
			while targetIndex > 0 {
				let leftCenter = centers[targetIndex - 1]
				let rightCenter = centers[targetIndex]
				let mid = (leftCenter + rightCenter) * 0.5
				let span = max(1, rightCenter - leftCenter)
				if draggedCenterX < mid - span * hysteresisFraction {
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

	private var resolvedOrderedIDs: [UUID] {
		let snapshotIDs = model.snapshot.spaces.map(\.id)
		guard !orderedSpaceIDs.isEmpty else { return snapshotIDs }
		let valid = Set(snapshotIDs)
		var result: [UUID] = []
		result.reserveCapacity(snapshotIDs.count)
		var seen: Set<UUID> = []
		for id in orderedSpaceIDs where valid.contains(id) && seen.insert(id).inserted {
			result.append(id)
		}
		for id in snapshotIDs where seen.insert(id).inserted {
			result.append(id)
		}
		return result
	}

	private func syncOrderedSpaceIDs() {
		guard draggedSpaceID == nil else { return }
		let snapshotIDs = model.snapshot.spaces.map(\.id)
		if orderedSpaceIDs != snapshotIDs {
			orderedSpaceIDs = snapshotIDs
		}
	}

	private func handleSpaceDragChanged(
		spaceID: UUID,
		translationX: CGFloat,
		availableWidth: CGFloat,
		barLayout: BarLayout,
		slotOrigins: [CGFloat]
	) {
		guard model.snapshot.spaces.count > 1, !model.isCreatingSpace else { return }
		if draggedSpaceID == nil {
			SidebarSpaceHoverPillController.shared.hideImmediately()
			let initialOrder = resolvedOrderedIDs
			orderedSpaceIDs = initialOrder
			let startIndex = initialOrder.firstIndex(of: spaceID) ?? 0
			dragStartOriginX = startIndex < slotOrigins.count ? slotOrigins[startIndex] : 0
			draggedOriginX = dragStartOriginX
			draggedSpaceID = spaceID
		}
		guard draggedSpaceID == spaceID else { return }
		let currentIndex = orderedSpaceIDs.firstIndex(of: spaceID) ?? 0
		let draggedWidth = currentIndex < barLayout.itemWidths.count
			? barLayout.itemWidths[currentIndex]
			: Self.spaceButtonSize
		let clampedX = Self.clampedDraggedOriginX(
			startOriginX: dragStartOriginX,
			translationX: translationX,
			draggedWidth: draggedWidth,
			slotOrigins: slotOrigins,
			layout: barLayout
		)
		draggedOriginX = clampedX

		let (updated, stepDelta) = Self.reorderedSpaceIDs(
			currentOrder: orderedSpaceIDs,
			draggedID: spaceID,
			draggedCenterX: clampedX + draggedWidth * 0.5,
			availableWidth: availableWidth,
			layout: barLayout
		)
		if stepDelta != 0 {
			let applyReorder = {
				orderedSpaceIDs = updated
			}
			if reduceMotion {
				applyReorder()
			} else {
				withAnimation(Self.spaceReorderSpringAnimation()) {
					applyReorder()
				}
			}
			if model.snapshot.hapticFeedbackOnReorder {
				model.performHapticFeedback()
			}
		}
	}

	private func handleSpaceDragEnded() {
		guard draggedSpaceID != nil else { return }
		let finalOrder = resolvedOrderedIDs
		let originalOrder = model.snapshot.spaces.map(\.id)
		let finish = {
			draggedSpaceID = nil
			dragStartOriginX = 0
			draggedOriginX = 0
		}
		if reduceMotion {
			finish()
		} else {
			withAnimation(Self.spaceReorderSpringAnimation()) {
				finish()
			}
		}
		if !finalOrder.isEmpty && finalOrder != originalOrder {
			model.reorderSpaces(finalOrder)
		}
	}

	var body: some View {
		HStack(spacing: 6) {
			if !model.isCreatingSpace {
				Button {
					model.toggleLibrary()
				} label: {
					ArcLibraryIconView(
						size: 16.5,
						color: Color(nsColor: libraryButtonHovered ? colors.text.withAlphaComponent(colors.isDark ? 0.95 : 0.85) : colors.toolbarIcon)
					)
					.frame(width: 28, height: 28)
					.background(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(libraryButtonHovered ? Color(nsColor: colors.hover) : .clear)
					)
					.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.arcPillTooltip(
					ArcTooltipContent.action(
						"View Library",
						commandID: "openLibrary",
						fallbackCommand: .openLibrary
					),
					isHovered: SidebarViewModel.shouldShowLibraryButtonTooltip(
						isHovered: libraryButtonHovered,
						isHoverStackPresented: model.isLibraryHoverStackPresented,
						hasQuickStackItems: !model.quickStackItems.isEmpty,
						isCreatingSpace: model.isCreatingSpace
					),
					enabled: !model.isLibraryHoverStackPresented && model.quickStackItems.isEmpty,
					placement: .above
				)
				.accessibilityLabel(Text("View Library"))
				.onHover { hovering in
					libraryButtonHovered = hovering
					model.libraryButtonHoverChanged(hovering)
				}
				.arcHoverTransition(value: libraryButtonHovered)
			}

			GeometryReader { proxy in
				let snapshotSpaces = model.snapshot.spaces
				let orderedIDs = resolvedOrderedIDs
				let activeSpaceID = model.snapshot.activeSpaceID ?? snapshotSpaces.first(where: { $0.isActive })?.id
				let activeIdx = activeSpaceID.flatMap { orderedIDs.firstIndex(of: $0) }
				let hoveredIdx = hoveredSpaceID.flatMap { orderedIDs.firstIndex(of: $0) }
				let barLayout = Self.resolvedBarLayout(
					availableWidth: proxy.size.width,
					spaceCount: orderedIDs.count,
					activeIndex: activeIdx,
					hoveredIndex: hoveredIdx
				)
				let slotOrigins = Self.slotOriginsX(
					availableWidth: proxy.size.width,
					layout: barLayout
				)
				let visualIndexByID = Dictionary(
					uniqueKeysWithValues: orderedIDs.enumerated().map { ($0.element, $0.offset) }
				)
				let allowsSpaceDrag = snapshotSpaces.count > 1 && !model.isCreatingSpace
				ZStack(alignment: .leading) {
					ForEach(snapshotSpaces) { space in
						let visualIndex = visualIndexByID[space.id] ?? 0
						let isBeingDragged = draggedSpaceID == space.id
						let slotWidth = visualIndex < barLayout.itemWidths.count ? barLayout.itemWidths[visualIndex] : Self.spaceButtonSize
						let compactDot = visualIndex < barLayout.compactAsDot.count ? barLayout.compactAsDot[visualIndex] : false
						let restingOriginX = visualIndex < slotOrigins.count ? slotOrigins[visualIndex] : 0
						let buttonOriginX = isBeingDragged ? draggedOriginX : restingOriginX
						SidebarSpaceButton(
							space: space,
							spaceIndex: visualIndex,
							slotWidth: slotWidth,
							compactAsDot: compactDot,
							model: model,
							colors: colors,
							isDraggingSpace: draggedSpaceID != nil,
							isBeingDragged: isBeingDragged,
							onHoverChanged: { isHovered in
								if isHovered {
									hoveredSpaceID = space.id
								} else if hoveredSpaceID == space.id {
									hoveredSpaceID = nil
								}
							},
							onBeginRename: {
								model.requestRenameSpace(space.id)
							}
						)
						.offset(x: buttonOriginX)
						.transaction { transaction in
							if isBeingDragged {
								transaction.animation = nil
							}
						}
						.zIndex(isBeingDragged ? 1 : 0)
						.highPriorityGesture(
							DragGesture(minimumDistance: 5, coordinateSpace: .named("space-switcher-bar"))
								.updating($isSpaceDragGestureActive) { _, state, _ in
									state = true
								}
								.onChanged { value in
									handleSpaceDragChanged(
										spaceID: space.id,
										translationX: value.translation.width,
										availableWidth: proxy.size.width,
										barLayout: barLayout,
										slotOrigins: slotOrigins
									)
								}
								.onEnded { _ in
									handleSpaceDragEnded()
								},
							including: allowsSpaceDrag ? .all : .subviews
						)
					}
				}
				.frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
				.coordinateSpace(name: "space-switcher-bar")
			}
			.frame(height: Self.spaceButtonSize)
			.frame(maxWidth: .infinity)
			.onAppear { syncOrderedSpaceIDs() }
			.onValueChange(of: model.snapshot.spaces.map(\.id)) { _ in
				syncOrderedSpaceIDs()
			}
			.onValueChange(of: isSpaceDragGestureActive) { active in
				if !active && draggedSpaceID != nil {
					handleSpaceDragEnded()
				}
			}

			if !model.isCreatingSpace {
				let plusOpen = model.isPlusPopoverPresented
				Button {
					if reduceMotion {
						model.isPlusPopoverPresented.toggle()
					} else {
						withAnimation(SidebarPlusActionPopover.transitionAnimation()) {
							model.isPlusPopoverPresented.toggle()
						}
					}
				} label: {
					Image(systemName: "plus")
						.font(.system(size: 14.5, weight: .medium))
						.rotationEffect(
							.degrees(SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: plusOpen))
						)
						.foregroundColor(Color(nsColor: (plusOpen || plusButtonHovered) ? colors.text.withAlphaComponent(colors.isDark ? 0.95 : 0.85) : colors.toolbarIcon))
						.frame(width: 28, height: 28)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(plusOpen ? Color(nsColor: colors.selected) : (plusButtonHovered ? Color(nsColor: colors.hover) : .clear))
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.onHover { plusButtonHovered = $0 }
				.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: plusButtonHovered)
				.animation(reduceMotion ? nil : SidebarPlusActionPopover.transitionAnimation(), value: plusOpen)
				.accessibilityLabel(Text(plusOpen ? "Close Create Menu" : "Create Menu"))
			}
		}
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.padding(.top, Self.topPadding)
		.padding(.bottom, Self.bottomPadding)
		.frame(height: Self.height)
		.contentShape(Rectangle())
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceSwitcherFooterDropDelegate(model: model)
		)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.snapshot.activeSpaceID)
		.onValueChange(of: model.popoverDismissToken) { _ in
			model.isPlusPopoverPresented = false
		}
	}
}

struct ArcLibraryIconView: View {
	let size: CGFloat
	let color: Color

	static func draw(in ctx: CGContext, rect: CGRect, fillColor: CGColor) {
		let s = min(rect.width, rect.height)
		let ox = rect.midX - s * 0.5
		let oy = rect.midY - s * 0.5
		let p = { (x: CGFloat, y: CGFloat) -> CGPoint in
			CGPoint(x: ox + x * s, y: oy + y * s)
		}

		ctx.saveGState()
		let layerAlpha = fillColor.alpha
		let opaqueFill = fillColor.copy(alpha: 1.0) ?? fillColor
		ctx.setAlpha(layerAlpha)
		ctx.beginTransparencyLayer(auxiliaryInfo: nil)
		ctx.setFillColor(opaqueFill)

		// Solid storage box with crisp flat top edge, rounded bottom corners, and pill handle cutout
		// matching original macOS Arc (27×33px / 13.5×16.5pt).
		let boxLeft = ox + s * 0.16
		let boxTop = oy + s * 0.49
		let boxWidth = s * 0.68
		let boxHeight = s * 0.45
		let boxRight = boxLeft + boxWidth
		let boxBottom = boxTop + boxHeight
		let topR = s * 0.045
		let botR = s * 0.145

		let box = CGMutablePath()
		box.move(to: CGPoint(x: boxLeft + topR, y: boxTop))
		box.addLine(to: CGPoint(x: boxRight - topR, y: boxTop))
		box.addQuadCurve(to: CGPoint(x: boxRight, y: boxTop + topR), control: CGPoint(x: boxRight, y: boxTop))
		box.addLine(to: CGPoint(x: boxRight, y: boxBottom - botR))
		box.addQuadCurve(to: CGPoint(x: boxRight - botR, y: boxBottom), control: CGPoint(x: boxRight, y: boxBottom))
		box.addLine(to: CGPoint(x: boxLeft + botR, y: boxBottom))
		box.addQuadCurve(to: CGPoint(x: boxLeft, y: boxBottom - botR), control: CGPoint(x: boxLeft, y: boxBottom))
		box.addLine(to: CGPoint(x: boxLeft, y: boxTop + topR))
		box.addQuadCurve(to: CGPoint(x: boxLeft + topR, y: boxTop), control: CGPoint(x: boxLeft, y: boxTop))
		box.closeSubpath()
		ctx.addPath(box)
		ctx.fillPath()

		// Pill handle cutout near the top center of the box.
		ctx.setBlendMode(.clear)
		let slotRect = CGRect(
			x: rect.midX - s * 0.155,
			y: boxTop + s * 0.068,
			width: s * 0.31,
			height: s * 0.095
		)
		let slotPath = CGPath(
			roundedRect: slotRect,
			cornerWidth: slotRect.height * 0.45,
			cornerHeight: slotRect.height * 0.45,
			transform: nil
		)
		ctx.addPath(slotPath)
		ctx.fillPath()
		ctx.setBlendMode(.normal)

		// Three solid geometric items popping out above the box gap (matching original macOS Arc).
		// Left peeking shape: smooth soft-cornered ribbon/mountain silhouette.
		let leftShape = CGMutablePath()
		leftShape.move(to: p(0.09, 0.36))
		leftShape.addQuadCurve(to: p(0.11, 0.29), control: p(0.075, 0.31))
		leftShape.addLine(to: p(0.24, 0.26))
		leftShape.addLine(to: p(0.28, 0.15))
		leftShape.addQuadCurve(to: p(0.35, 0.15), control: p(0.315, 0.10))
		leftShape.addLine(to: p(0.40, 0.26))
		leftShape.addLine(to: p(0.53, 0.26))
		leftShape.addQuadCurve(to: p(0.56, 0.31), control: p(0.585, 0.27))
		leftShape.addLine(to: p(0.50, 0.38))
		leftShape.addQuadCurve(to: p(0.45, 0.40), control: p(0.48, 0.40))
		leftShape.addLine(to: p(0.13, 0.40))
		leftShape.addQuadCurve(to: p(0.09, 0.36), control: p(0.09, 0.40))
		leftShape.closeSubpath()
		ctx.addPath(leftShape)
		ctx.fillPath()

		// Center-right floating dot.
		ctx.fillEllipse(in: CGRect(x: ox + s * 0.56, y: oy + s * 0.06, width: s * 0.125, height: s * 0.125))

		// Right peeking soft rounded triangle.
		let rightTri = CGMutablePath()
		rightTri.move(to: p(0.71, 0.23))
		rightTri.addQuadCurve(to: p(0.76, 0.23), control: p(0.735, 0.195))
		rightTri.addLine(to: p(0.87, 0.32))
		rightTri.addQuadCurve(to: p(0.85, 0.38), control: p(0.90, 0.36))
		rightTri.addLine(to: p(0.73, 0.39))
		rightTri.addQuadCurve(to: p(0.69, 0.35), control: p(0.69, 0.39))
		rightTri.closeSubpath()
		ctx.addPath(rightTri)
		ctx.fillPath()

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}

	var body: some View {
		Canvas { context, canvasSize in
			let resolved = BrowserAppearance.resolveSRGB(NSColor(color))
			context.withCGContext { cgContext in
				Self.draw(in: cgContext, rect: CGRect(origin: .zero, size: canvasSize), fillColor: resolved.cgColor)
			}
		}
		.frame(width: size, height: size)
	}
}

enum ArcPlusMenuGlyph: String, CaseIterable, Equatable, Sendable {
	case newSpace
	case newFolder
	case newSplit
	case newTab
}

struct ArcPlusPopoverBubbleShape: Shape {
	var cornerRadius: CGFloat = SidebarPlusActionPopover.cornerRadius
	var caretWidth: CGFloat = SidebarPlusActionPopover.caretWidth
	var caretHeight: CGFloat = SidebarPlusActionPopover.caretHeight
	var caretCenterFromTrailing: CGFloat = SidebarPlusActionPopover.caretCenterFromTrailing

	func path(in rect: CGRect) -> Path {
		let r = min(cornerRadius, min(rect.width, max(1, rect.height - caretHeight)) * 0.5)
		let bodyMaxY = rect.maxY - caretHeight
		let caretCenterX = min(
			rect.maxX - r - caretWidth * 0.25,
			max(rect.minX + r + caretWidth * 0.5, rect.maxX - caretCenterFromTrailing)
		)
		let caretLeftX = max(rect.minX + r, caretCenterX - caretWidth * 0.5)
		let caretRightX = min(rect.maxX - r, caretCenterX + caretWidth * 0.5)

		var p = Path()
		p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
		p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
		p.addArc(
			center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
			radius: r,
			startAngle: .degrees(-90),
			endAngle: .degrees(0),
			clockwise: false
		)
		p.addLine(to: CGPoint(x: rect.maxX, y: bodyMaxY - r))
		p.addArc(
			center: CGPoint(x: rect.maxX - r, y: bodyMaxY - r),
			radius: r,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		if caretRightX < rect.maxX - r {
			p.addLine(to: CGPoint(x: caretRightX, y: bodyMaxY))
		}
		p.addQuadCurve(
			to: CGPoint(x: caretCenterX, y: rect.maxY),
			control: CGPoint(x: caretCenterX + caretWidth * 0.22, y: bodyMaxY + caretHeight * 0.55)
		)
		p.addQuadCurve(
			to: CGPoint(x: caretLeftX, y: bodyMaxY),
			control: CGPoint(x: caretCenterX - caretWidth * 0.22, y: bodyMaxY + caretHeight * 0.55)
		)
		p.addLine(to: CGPoint(x: rect.minX + r, y: bodyMaxY))
		p.addArc(
			center: CGPoint(x: rect.minX + r, y: bodyMaxY - r),
			radius: r,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
		p.addArc(
			center: CGPoint(x: rect.minX + r, y: rect.minY + r),
			radius: r,
			startAngle: .degrees(180),
			endAngle: .degrees(270),
			clockwise: false
		)
		p.closeSubpath()
		return p
	}
}

struct SidebarPlusActionPopover: View {
	static let preferredWidth: CGFloat = 212
	static let minimumWidth: CGFloat = 184
	static let cornerRadius: CGFloat = 14
	static let caretWidth: CGFloat = 16
	static let caretHeight: CGFloat = 8
	static let caretCenterFromTrailing: CGFloat = 14
	static let rowHeight: CGFloat = 36
	static let transitionDuration: TimeInterval = 0.20

	static func resolvedWidth(sidebarWidth: CGFloat) -> CGFloat {
		let maxFitting = max(1, sidebarWidth - SidebarAppearance.outerHorizontalPadding * 2)
		return min(preferredWidth, max(min(minimumWidth, maxFitting), maxFitting >= preferredWidth ? preferredWidth : maxFitting))
	}

	static func resolvedCaretCenterX(popoverWidth: CGFloat) -> CGFloat {
		max(cornerRadius, popoverWidth - caretCenterFromTrailing)
	}

	static func plusButtonRotationDegrees(isPresented: Bool) -> Double {
		isPresented ? 45 : 0
	}

	static func transitionAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: transitionDuration, bounce: 0.0)
		}
		return .spring(response: transitionDuration, dampingFraction: 1.0)
	}

	@ObservedObject var model: SidebarViewModel
	let sidebarWidth: CGFloat
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var isDarkSurface: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		return SidebarPopoverAppearance.isDark(for: activeTheme, systemColorScheme: sys)
	}

	private var surfaceFill: Color {
		isDarkSurface
			? Color(.sRGB, red: 0.03, green: 0.03, blue: 0.035, opacity: 1.0)
			: Color(.sRGB, red: 1.0, green: 1.0, blue: 1.0, opacity: 1.0)
	}

	private var borderStroke: Color {
		isDarkSurface ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
	}

	private var dividerColor: Color {
		isDarkSurface ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
	}

	private var popoverWidth: CGFloat {
		Self.resolvedWidth(sidebarWidth: sidebarWidth)
	}

	private func dismiss() {
		if reduceMotion {
			model.isPlusPopoverPresented = false
		} else {
			withAnimation(Self.transitionAnimation()) {
				model.isPlusPopoverPresented = false
			}
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			SidebarPlusActionRow(
				title: "New Space",
				glyph: .newSpace,
				shortcut: nil,
				isDarkSurface: isDarkSurface,
				isDisabled: false
			) {
				dismiss()
				model.beginCreateSpace()
			}

			SidebarPlusActionRow(
				title: "New Folder",
				glyph: .newFolder,
				shortcut: nil,
				isDarkSurface: isDarkSurface,
				isDisabled: model.snapshot.activeSpace == nil
			) {
				dismiss()
				model.createFolder(title: "New Folder", parentFolderID: nil)
			}

			Rectangle()
				.fill(dividerColor)
				.frame(height: 1)
				.padding(.vertical, 5)
				.padding(.horizontal, 6)

			SidebarPlusActionRow(
				title: "New Split",
				glyph: .newSplit,
				shortcut: "⌃⇧=",
				isDarkSurface: isDarkSurface,
				isDisabled: !model.snapshot.canCreateSplit
			) {
				dismiss()
				model.perform(.newSplit)
			}

			SidebarPlusActionRow(
				title: "New Tab",
				glyph: .newTab,
				shortcut: "⌘T",
				isDarkSurface: isDarkSurface,
				isDisabled: false
			) {
				dismiss()
				model.perform(.newTab)
			}
		}
		.padding(.horizontal, 8)
		.padding(.top, 8)
		.padding(.bottom, 8 + Self.caretHeight)
		.frame(width: popoverWidth)
		.background(
			ArcPlusPopoverBubbleShape()
				.fill(surfaceFill)
				.shadow(
					color: Color.black.opacity(isDarkSurface ? 0.48 : 0.18),
					radius: isDarkSurface ? 18 : 14,
					x: 0,
					y: isDarkSurface ? 6 : 4
				)
		)
		.overlay(
			ArcPlusPopoverBubbleShape()
				.stroke(borderStroke, lineWidth: 0.75)
		)
	}
}

private struct ArcPlusMenuGlyphView: View {
	let glyph: ArcPlusMenuGlyph
	let color: Color

	var body: some View {
		switch glyph {
		case .newSpace:
			Canvas { context, size in
				let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
				// Back tilted card offset top-left
				var back = Path()
				back.addRoundedRect(
					in: CGRect(x: 1.5, y: 1.5, width: 11.5, height: 11.5),
					cornerSize: CGSize(width: 2.5, height: 2.5)
				)
				context.stroke(back, with: .color(color.opacity(0.75)), style: stroke)
				// Front card with solid fill cutout via clean stroke & inner plus
				let frontRect = CGRect(x: 4.5, y: 4.5, width: 12.0, height: 12.0)
				var front = Path()
				front.addRoundedRect(in: frontRect, cornerSize: CGSize(width: 2.8, height: 2.8))
				context.stroke(front, with: .color(color), style: stroke)
				var plus = Path()
				let cx = frontRect.midX
				let cy = frontRect.midY
				plus.move(to: CGPoint(x: cx - 2.6, y: cy))
				plus.addLine(to: CGPoint(x: cx + 2.6, y: cy))
				plus.move(to: CGPoint(x: cx, y: cy - 2.6))
				plus.addLine(to: CGPoint(x: cx, y: cy + 2.6))
				context.stroke(plus, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
			}
			.frame(width: 18, height: 18)

		case .newFolder:
			Image(systemName: "folder")
				.font(.system(size: 14.5, weight: .medium))
				.foregroundColor(color)
				.frame(width: 18, height: 18)

		case .newSplit:
			Canvas { context, size in
				let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
				let outer = CGRect(x: 1.2, y: 2.2, width: 15.6, height: 13.6)
				var box = Path()
				box.addRoundedRect(in: outer, cornerSize: CGSize(width: 3.0, height: 3.0))
				context.stroke(box, with: .color(color), style: stroke)
				var divider = Path()
				divider.move(to: CGPoint(x: outer.midX - 0.8, y: outer.minY))
				divider.addLine(to: CGPoint(x: outer.midX - 0.8, y: outer.maxY))
				context.stroke(divider, with: .color(color), style: stroke)
				var plus = Path()
				let cx = outer.midX + 3.4
				let cy = outer.midY
				plus.move(to: CGPoint(x: cx - 2.2, y: cy))
				plus.addLine(to: CGPoint(x: cx + 2.2, y: cy))
				plus.move(to: CGPoint(x: cx, y: cy - 2.2))
				plus.addLine(to: CGPoint(x: cx, y: cy + 2.2))
				context.stroke(plus, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
			}
			.frame(width: 18, height: 18)

		case .newTab:
			Image(systemName: "plus.app")
				.font(.system(size: 15, weight: .medium))
				.foregroundColor(color)
				.frame(width: 18, height: 18)
		}
	}
}

private struct SidebarPlusActionRow: View {
	let title: String
	let glyph: ArcPlusMenuGlyph
	let shortcut: String?
	let isDarkSurface: Bool
	let isDisabled: Bool
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var primaryColor: Color {
		let base: Color = isDarkSurface ? .white : Color(white: 0.10)
		return isDisabled ? base.opacity(0.36) : base.opacity(0.95)
	}

	private var shortcutColor: Color {
		let base: Color = isDarkSurface ? .white : Color(white: 0.12)
		return isDisabled ? base.opacity(0.28) : base.opacity(0.50)
	}

	private var hoverFill: Color {
		guard hovered && !isDisabled else { return .clear }
		return isDarkSurface ? Color.white.opacity(0.14) : Color.black.opacity(0.07)
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: 11) {
				ArcPlusMenuGlyphView(glyph: glyph, color: primaryColor)

				Text(title)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(primaryColor)

				Spacer(minLength: 8)

				if let shortcut {
					Text(shortcut)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(shortcutColor)
				}
			}
			.padding(.horizontal, 10)
			.frame(height: SidebarPlusActionPopover.rowHeight)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(hoverFill)
			)
			.contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(isDisabled)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: hovered)
	}
}

private struct SidebarSpaceButton: View {
	let space: SidebarSpaceItem
	let spaceIndex: Int
	let slotWidth: CGFloat
	let compactAsDot: Bool
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	let isDraggingSpace: Bool
	let isBeingDragged: Bool
	let onHoverChanged: (Bool) -> Void
	let onBeginRename: () -> Void

	@State private var hovered = false
	@State private var showingIconPicker = false
	@State private var draftIcon = ""
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var hasCustomIcon: Bool {
		!space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	private var isPopoverOpen: Bool {
		showingIconPicker || showingThemePicker
	}

	private var activeHighlighted: Bool {
		space.isActive && !model.isCreatingSpace
	}

	private var isDragDropHovered: Bool {
		model.hasActiveDrag && model.springLoadHoveredSpaceID == space.id
	}

	private var buttonBackgroundColor: NSColor {
		if isBeingDragged || isDragDropHovered || isPopoverOpen {
			return colors.selected
		}
		return (!isDraggingSpace && hovered) ? colors.hover : .clear
	}

	private var customIconNSColor: NSColor {
		if activeHighlighted {
			return SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: colors, theme: activeTheme)
		}
		return colors.text
	}

	private var hoverPillModel: SidebarSpaceHoverPillModel {
		SidebarSpaceHoverPillModel(
			spaceName: space.name,
			profileName: space.profileName,
			shortcutKeycaps: SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: spaceIndex)
		)
	}

	private var isEmojiIcon: Bool {
		guard hasCustomIcon else { return false }
		if ArcCustomSpaceIcon.resolved(from: space.iconName) != nil { return false }
		return NSImage(systemSymbolName: space.iconName, accessibilityDescription: nil) == nil
	}

	var body: some View {
		Button {
			guard !isDraggingSpace else { return }
			model.selectSpace(space.id)
		} label: {
			Group {
				if hasCustomIcon && !compactAsDot {
					let inactiveOpacity = isEmojiIcon
						? (colors.isDark ? 0.58 : 0.50)
						: (colors.isDark ? 0.38 : 0.28)
					SidebarSpaceIconView(
						iconName: space.iconName,
						size: min(SidebarSpaceSwitcherView.spaceIconGlyphSize, max(11.5, slotWidth - 7)),
						weight: activeHighlighted ? .bold : .semibold,
						color: Color(nsColor: customIconNSColor)
					)
					.saturation(SidebarSpaceSwitcherView.inactiveSpaceIconSaturation(isActive: activeHighlighted))
					.opacity(activeHighlighted ? 1.0 : ((hovered || isDragDropHovered || isBeingDragged) ? 0.88 : inactiveOpacity))
				} else {
					let dotSize: CGFloat = compactAsDot ? min(5.5, max(4.5, slotWidth - 4)) : SidebarSpaceSwitcherView.iconlessDotDiameter
					Circle()
						.fill(
							Color(nsColor: activeHighlighted ? customIconNSColor : colors.text)
								.opacity(activeHighlighted ? 0.92 : ((hovered || isDragDropHovered || isBeingDragged) ? 0.72 : (colors.isDark ? 0.38 : 0.28)))
						)
						.frame(width: dotSize, height: dotSize)
				}
			}
			.frame(
				width: slotWidth,
				height: SidebarSpaceSwitcherView.spaceButtonSize
			)
			.background(
				RoundedRectangle(cornerRadius: SidebarSpaceSwitcherView.spaceButtonCornerRadius, style: .continuous)
					.fill(Color(nsColor: buttonBackgroundColor))
			)
			.background(
				GeometryReader { proxy in
					Color.clear.preference(
						key: SpaceSwitcherButtonFramePreferenceKey.self,
						value: [space.id: proxy.frame(in: .named("sidebar-root"))]
					)
				}
			)
			.contentShape(
				RoundedRectangle(cornerRadius: SidebarSpaceSwitcherView.spaceButtonCornerRadius, style: .continuous)
			)
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { isHovering in
			hovered = !isDraggingSpace && isHovering
			onHoverChanged(!isDraggingSpace && isHovering)
		}
		.onValueChange(of: isDraggingSpace) { dragging in
			if dragging && hovered {
				hovered = false
				onHoverChanged(false)
			}
		}
		.arcHoverTransition(value: hovered)
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceButtonDropDelegate(model: model, spaceID: space.id)
		)
		.animation(.easeInOut(duration: 0.12), value: isDragDropHovered)
		.sidebarSpaceHoverPill(
			hoverPillModel,
			isHovered: hovered,
			enabled: !model.hasActiveDrag && !isDraggingSpace && !isPopoverOpen
		)
		.accessibilityLabel(Text("\(space.name), \(space.profileName)"))
		.accessibilityAddTraits(space.isActive ? .isSelected : [])
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
				canDeleteSpace: model.snapshot.spaces.count > 1,
				actions: SidebarSpaceMenuActions(
					onChangeIcon: {
						draftIcon = space.iconName
						showingIconPicker = true
					},
					onRename: onBeginRename,
					onEditTheme: {
						suppressThemeCommit = false
						draftTheme = space.theme
						showingThemePicker = true
					},
					onSelectProfile: { profileID in
						model.reassignSpaceProfile(space.id, to: profileID)
					},
					onNewProfile: {
						model.requestCreateProfile(assigningToSpaceID: space.id)
					},
					onNewFolder: {
						model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
					},
					onExportIntoSpace: { targetSpaceID in
						model.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
					},
					onManageSpaces: {
						model.openLibrary(tab: .spaces)
					},
					onDeleteSpace: {
						model.deleteSpace(space.id)
					}
				)
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .top) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				showsReset: !draftIcon.isEmpty,
				theme: activeTheme,
				onSelect: { symbol in
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
				},
				onReset: {
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
				}
			)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.floatingThemePickerPanel(isPresented: $showingThemePicker) {
			SidebarThemePickerPopover(
				theme: $draftTheme,
				onLiveChange: { updated in
					if space.isActive {
						model.previewTheme(updated)
					}
				},
				onCommit: { finalTheme in
					guard !suppressThemeCommit else {
						suppressThemeCommit = false
						model.previewTheme(nil)
						return
					}
					model.updateSpaceTheme(space.id, theme: finalTheme, iconName: nil)
				}
			)
		}
		.onValueChange(of: model.snapshot.activeSpaceID) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				showingThemePicker = false
				model.previewTheme(nil)
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
		}
	}
}

private struct SidebarSpaceSwitcherFooterDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: true)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherFooterDragChanged(active: true)
		return DropProposal(operation: .cancel)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: false)
	}

	func performDrop(info: DropInfo) -> Bool {
		model.spaceSwitcherFooterDragChanged(active: false)
		return false
	}
}

private struct SidebarSpaceButtonDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let spaceID: UUID

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else {
			return DropProposal(operation: .cancel)
		}
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return DropProposal(operation: .cancel)
		}
		return model.canDrop(draggedID, at: .spaceSwitcher(spaceID))
			? DropProposal(operation: .move)
			: DropProposal(operation: .cancel)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherButtonDragExited(spaceID: spaceID)
	}

	func performDrop(info: DropInfo) -> Bool {
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else { return false }
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return false
		}
		return model.acceptInProcessDrop(info: info, target: .spaceSwitcher(spaceID))
	}
}

// MARK: - Original Arc Space Hover Capsule Pill

struct SidebarSpaceHoverPillModel: Equatable {
	let spaceName: String
	let profileName: String
	let shortcutKeycaps: [String]

	static func shortcutKeycaps(forSpaceIndex index: Int) -> [String] {
		guard index >= 0 && index < 9 else { return [] }
		return ["⌃", "\(index + 1)"]
	}
}

enum SidebarSpaceHoverPillLayout {
	static let shadowPadding: CGFloat = 24
	static let anchorGapY: CGFloat = 8
	static let maxContentWidth: CGFloat = 340
	static let maxPanelWidth: CGFloat = maxContentWidth + shadowPadding * 2
	static let maxProposalHeight: CGFloat = 120

	struct ResolvedPlacement: Equatable {
		let origin: NSPoint
		let isAboveAnchor: Bool
	}

	static func panelPlacement(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> ResolvedPlacement {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)
		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)

		var contentX = anchorRectInScreen.midX - contentWidth * 0.5
		contentX = min(max(safeBounds.minX, contentX), max(safeBounds.minX, safeBounds.maxX - contentWidth))

		var isAboveAnchor = true
		var contentY = anchorRectInScreen.maxY + anchorGapY
		if contentY + contentHeight > safeBounds.maxY {
			contentY = anchorRectInScreen.minY - anchorGapY - contentHeight
			isAboveAnchor = false
		}
		contentY = min(max(safeBounds.minY, contentY), max(safeBounds.minY, safeBounds.maxY - contentHeight))

		return ResolvedPlacement(
			origin: NSPoint(
				x: (contentX - shadowPadding).rounded(),
				y: (contentY - shadowPadding).rounded()
			),
			isAboveAnchor: isAboveAnchor
		)
	}

	static func panelOrigin(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> NSPoint {
		panelPlacement(
			anchorRectInScreen: anchorRectInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreenFrame
		).origin
	}
}

final class SidebarSpaceHoverPillPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		if place != .out && NSApp.activationPolicy() == .prohibited { return }
		super.order(place, relativeTo: otherWin)
	}
}

final class SidebarSpaceHoverPillController {
	static let shared = SidebarSpaceHoverPillController()
	static let initialHoverDelay: TimeInterval = 0.14

	private var panel: SidebarSpaceHoverPillPanel?
	private var hostingController: NSHostingController<SidebarSpaceHoverPillCardView>?
	private weak var attachedParentWindow: NSWindow?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0
	private var eventMonitor: Any?
	private var appResignObserver: NSObjectProtocol?
	private var windowResignObserver: NSObjectProtocol?
	private var windowCloseObserver: NSObjectProtocol?

	private(set) var activeModel: SidebarSpaceHoverPillModel?
	private(set) var isVisible = false

	var activePanel: SidebarSpaceHoverPillPanel? {
		isVisible ? panel : nil
	}

	func scheduleShow(
		ownerID: UUID,
		model: SidebarSpaceHoverPillModel,
		anchorView: NSView,
		delay: TimeInterval? = nil,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) {
		showWorkItem?.cancel()
		showWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		installDismissMonitors(for: anchorView.window)

		let effectiveDelay = delay ?? (isVisible ? 0 : Self.initialHoverDelay)
		if effectiveDelay <= 0 {
			presentNow(
				ownerID: ownerID,
				model: model,
				anchorView: anchorView,
				explicitTheme: explicitTheme,
				explicitAppearance: explicitAppearance
			)
			return
		}

		let work = DispatchWorkItem { [weak self, weak anchorView] in
			guard let self,
			      self.generation == expectedGeneration,
			      self.activeOwnerID == ownerID,
			      let anchorView,
			      let window = anchorView.window,
			      !anchorView.isHiddenOrHasHiddenAncestor else {
				return
			}
			let pointerInScreen = NSEvent.mouseLocation
			let pointerInWindow = window.convertPoint(fromScreen: pointerInScreen)
			let localPoint = anchorView.convert(pointerInWindow, from: nil)
			guard anchorView.bounds.insetBy(dx: -2, dy: -2).contains(localPoint) else {
				self.cancelOrHide(ownerID: ownerID)
				return
			}
			self.presentNow(
				ownerID: ownerID,
				model: model,
				anchorView: anchorView,
				explicitTheme: explicitTheme,
				explicitAppearance: explicitAppearance
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: work)
	}

	func cancelOrHide(ownerID: UUID) {
		guard activeOwnerID == ownerID else { return }
		hideImmediately()
	}

	func resetForTesting() {
		hideImmediately()
		if let panel {
			if let parent = attachedParentWindow {
				parent.removeChildWindow(panel)
			}
			panel.orderOut(nil)
			panel.contentViewController = nil
		}
		attachedParentWindow = nil
		hostingController = nil
		panel = nil
	}

	func hideImmediately() {
		generation &+= 1
		showWorkItem?.cancel()
		showWorkItem = nil
		activeOwnerID = nil
		activeModel = nil
		isVisible = false
		removeDismissMonitors()
		if let panel {
			if let parent = attachedParentWindow {
				parent.removeChildWindow(panel)
			}
			panel.orderOut(nil)
		}
		attachedParentWindow = nil
	}

	private func presentNow(
		ownerID: UUID,
		model: SidebarSpaceHoverPillModel,
		anchorView: NSView,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor else {
			hideImmediately()
			return
		}
		showWorkItem = nil
		activeOwnerID = ownerID
		activeModel = model

		let style = ArcTooltipController.resolveTooltipStyle(
			for: anchorView,
			explicitTheme: explicitTheme,
			explicitAppearance: explicitAppearance
		)
		let panel = ensurePanel(model: model, style: style)
		panel.appearance = NSAppearance(named: style.isDark ? .darkAqua : .aqua)
		guard let hostingController else { return }

		let panelSize = Self.measurePanelSize(for: model, style: style, using: hostingController)
		let visibleScreen = parentWindow.screen?.visibleFrame
			?? NSScreen.main?.visibleFrame
			?? NSRect(x: 0, y: 0, width: 1440, height: 900)
		let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorRectInScreen = parentWindow.convertToScreen(anchorRectInWindow)
		let origin = SidebarSpaceHoverPillLayout.panelOrigin(
			anchorRectInScreen: anchorRectInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)

		panel.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, parentWindow.level.rawValue + 1))
		panel.setFrame(NSRect(origin: origin, size: panelSize), display: true)
		hostingController.view.frame = NSRect(origin: .zero, size: panelSize)
		hostingController.view.layoutSubtreeIfNeeded()
		if attachedParentWindow !== parentWindow {
			if let previousParent = attachedParentWindow {
				previousParent.removeChildWindow(panel)
			}
			parentWindow.addChildWindow(panel, ordered: .above)
			attachedParentWindow = parentWindow
		}
		installDismissMonitors(for: parentWindow)
		panel.alphaValue = 1.0
		if NSApp.activationPolicy() != .prohibited {
			panel.orderFront(nil)
		}
		isVisible = true
	}

	private static func measurePanelSize(
		for model: SidebarSpaceHoverPillModel,
		style: BrowserAppearance.ArcTooltipStyle,
		using hostingController: NSHostingController<SidebarSpaceHoverPillCardView>
	) -> NSSize {
		hostingController.rootView = SidebarSpaceHoverPillCardView(model: model, style: style)
		let proposal = CGSize(
			width: SidebarSpaceHoverPillLayout.maxPanelWidth,
			height: SidebarSpaceHoverPillLayout.maxProposalHeight
		)
		let measured: CGSize
		if #available(macOS 13.0, *) {
			measured = hostingController.sizeThatFits(in: proposal)
		} else {
			hostingController.view.layoutSubtreeIfNeeded()
			measured = hostingController.view.fittingSize
		}
		return NSSize(
			width: max(60, measured.width.rounded(.up)),
			height: max(36, measured.height.rounded(.up))
		)
	}

	private func ensurePanel(
		model: SidebarSpaceHoverPillModel,
		style: BrowserAppearance.ArcTooltipStyle
	) -> SidebarSpaceHoverPillPanel {
		if let panel {
			return panel
		}
		let controller = NSHostingController(rootView: SidebarSpaceHoverPillCardView(model: model, style: style))
		if #available(macOS 13.0, *) { controller.sizingOptions = [] }
		if #available(macOS 13.3, *) { controller.safeAreaRegions = [] }

		let newPanel = SidebarSpaceHoverPillPanel(
			contentRect: NSRect(origin: .zero, size: NSSize(width: 160, height: 64)),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		newPanel.isOpaque = false
		newPanel.backgroundColor = .clear
		newPanel.hasShadow = false
		newPanel.ignoresMouseEvents = true
		newPanel.isReleasedWhenClosed = false
		newPanel.hidesOnDeactivate = true
		newPanel.animationBehavior = .none
		newPanel.level = .popUpMenu
		newPanel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
		newPanel.contentViewController = controller
		controller.view.wantsLayer = true
		if #available(macOS 14.0, *) {
			controller.view.clipsToBounds = false
		}
		controller.view.layer?.backgroundColor = NSColor.clear.cgColor
		controller.view.layer?.masksToBounds = false

		self.panel = newPanel
		self.hostingController = controller
		return newPanel
	}

	private func installDismissMonitors(for window: NSWindow?) {
		removeDismissMonitors()
		eventMonitor = NSEvent.addLocalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
		) { [weak self] event in
			self?.hideImmediately()
			return event
		}
		appResignObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.hideImmediately()
		}
		if let window {
			windowResignObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.didResignKeyNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.hideImmediately()
			}
			windowCloseObserver = NotificationCenter.default.addObserver(
				forName: NSWindow.willCloseNotification,
				object: window,
				queue: .main
			) { [weak self] _ in
				self?.hideImmediately()
			}
		}
	}

	private func removeDismissMonitors() {
		if let eventMonitor {
			NSEvent.removeMonitor(eventMonitor)
			self.eventMonitor = nil
		}
		if let appResignObserver {
			NotificationCenter.default.removeObserver(appResignObserver)
			self.appResignObserver = nil
		}
		if let windowResignObserver {
			NotificationCenter.default.removeObserver(windowResignObserver)
			self.windowResignObserver = nil
		}
		if let windowCloseObserver {
			NotificationCenter.default.removeObserver(windowCloseObserver)
			self.windowCloseObserver = nil
		}
	}

	deinit {
		hideImmediately()
	}
}

struct ArcProfileSmileyGlyph: View {
	let size: CGFloat
	let color: Color

	var body: some View {
		Canvas { context, canvasSize in
			let s = min(canvasSize.width, canvasSize.height)
			let ox = (canvasSize.width - s) * 0.5
			let oy = (canvasSize.height - s) * 0.5
			let eyeW = max(1.3, s * 0.13)
			let eyeH = max(3.2, s * 0.31)
			let leftEye = CGRect(x: ox + s * 0.27, y: oy + s * 0.18, width: eyeW, height: eyeH)
			let rightEye = CGRect(x: ox + s * 0.73 - eyeW, y: oy + s * 0.18, width: eyeW, height: eyeH)
			context.fill(Path(roundedRect: leftEye, cornerRadius: eyeW * 0.5), with: .color(color))
			context.fill(Path(roundedRect: rightEye, cornerRadius: eyeW * 0.5), with: .color(color))

			var smile = Path()
			smile.move(to: CGPoint(x: ox + s * 0.20, y: oy + s * 0.64))
			smile.addQuadCurve(
				to: CGPoint(x: ox + s * 0.80, y: oy + s * 0.64),
				control: CGPoint(x: ox + s * 0.50, y: oy + s * 0.88)
			)
			context.stroke(
				smile,
				with: .color(color),
				style: StrokeStyle(lineWidth: max(1.3, s * 0.125), lineCap: .round)
			)
		}
		.frame(width: size, height: size)
	}
}

private struct SidebarSpaceProfileSmileyBadge: View {
	let isDark: Bool
	let foreground: Color

	var body: some View {
		ZStack {
			Circle()
				.fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
			ArcProfileSmileyGlyph(size: 11.5, color: foreground)
		}
		.frame(width: 16, height: 16)
	}
}

private struct SidebarSpaceHoverKeycapView: View {
	let token: String
	let style: BrowserAppearance.ArcTooltipStyle

	var body: some View {
		Text(token)
			.font(.system(size: 11.5, weight: .semibold))
			.foregroundColor(Color(nsColor: style.keycapText))
			.padding(.horizontal, token.count > 1 ? 5 : 0)
			.frame(minWidth: 21, minHeight: 21)
			.background(
				RoundedRectangle(cornerRadius: 5.5, style: .continuous)
					.fill(
						LinearGradient(
							colors: [
								Color(nsColor: style.keycapTop),
								Color(nsColor: style.keycapBottom)
							],
							startPoint: .top,
							endPoint: .bottom
						)
					)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 5.5, style: .continuous)
					.strokeBorder(Color(nsColor: style.keycapBorder), lineWidth: 0.85)
			)
			.shadow(color: Color.black.opacity(style.isDark ? 0.36 : 0.22), radius: 0.5, x: 0, y: 1.0)
	}
}

struct SidebarSpaceHoverPillCardView: View {
	let model: SidebarSpaceHoverPillModel
	let style: BrowserAppearance.ArcTooltipStyle

	private var surfaceFill: Color {
		style.isDark
			? Color(nsColor: style.background)
			: Color(.sRGB, red: 0.965, green: 0.968, blue: 0.965, opacity: 0.98)
	}

	private var borderColor: Color {
		style.isDark ? Color(nsColor: style.border) : Color.black.opacity(0.08)
	}

	private var titleColor: Color {
		style.isDark ? Color(nsColor: style.titleText) : Color.black.opacity(0.90)
	}

	private var profilePillFill: Color {
		style.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
	}

	private var profileTextColor: Color {
		style.isDark ? Color(nsColor: style.titleText).opacity(0.86) : Color.black.opacity(0.76)
	}

	var body: some View {
		HStack(spacing: 7) {
			Text(model.spaceName)
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(titleColor)
				.lineLimit(1)
				.truncationMode(.tail)

			if !model.profileName.isEmpty {
				HStack(spacing: 4.5) {
					SidebarSpaceProfileSmileyBadge(
						isDark: style.isDark,
						foreground: profileTextColor
					)
					Text(model.profileName)
						.font(.system(size: 12.5, weight: .regular))
						.foregroundColor(profileTextColor)
						.lineLimit(1)
						.truncationMode(.tail)
				}
				.padding(.leading, 3.5)
				.padding(.trailing, 8)
				.padding(.vertical, 3)
				.background(
					Capsule(style: .continuous)
						.fill(profilePillFill)
				)
			}

			if !model.shortcutKeycaps.isEmpty {
				HStack(spacing: 4) {
					ForEach(Array(model.shortcutKeycaps.enumerated()), id: \.offset) { _, token in
						SidebarSpaceHoverKeycapView(token: token, style: style)
					}
				}
				.fixedSize()
			}
		}
		.padding(.leading, 12)
		.padding(.trailing, model.shortcutKeycaps.isEmpty ? 10 : 7)
		.padding(.vertical, 5)
		.fixedSize(horizontal: true, vertical: true)
		.background(
			Capsule(style: .continuous)
				.fill(surfaceFill)
		)
		.overlay(
			Capsule(style: .continuous)
				.stroke(borderColor, lineWidth: 0.6)
		)
		.shadow(
			color: Color.black.opacity(style.isDark ? 0.44 : 0.18),
			radius: style.isDark ? 11 : 9,
			x: 0,
			y: 4
		)
		.padding(SidebarSpaceHoverPillLayout.shadowPadding)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private final class SidebarSpaceHoverPillAnchorNSView: NSView {
	let ownerID = UUID()
	var onDetach: ((UUID) -> Void)?

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onDetach?(ownerID)
		}
	}
}

private struct SidebarSpaceHoverPillBridge: NSViewRepresentable {
	let model: SidebarSpaceHoverPillModel
	let isHovered: Bool
	let isEnabled: Bool

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeNSView(context: Context) -> SidebarSpaceHoverPillAnchorNSView {
		let view = SidebarSpaceHoverPillAnchorNSView(frame: .zero)
		view.onDetach = { ownerID in
			SidebarSpaceHoverPillController.shared.cancelOrHide(ownerID: ownerID)
		}
		return view
	}

	func updateNSView(_ nsView: SidebarSpaceHoverPillAnchorNSView, context: Context) {
		let shouldShow = isHovered && isEnabled
		if shouldShow {
			if !context.coordinator.isActive || context.coordinator.lastModel != model {
				context.coordinator.isActive = true
				context.coordinator.lastModel = model
				SidebarSpaceHoverPillController.shared.scheduleShow(
					ownerID: nsView.ownerID,
					model: model,
					anchorView: nsView
				)
			}
		} else if context.coordinator.isActive {
			context.coordinator.isActive = false
			context.coordinator.lastModel = nil
			SidebarSpaceHoverPillController.shared.cancelOrHide(ownerID: nsView.ownerID)
		}
	}

	static func dismantleNSView(_ nsView: SidebarSpaceHoverPillAnchorNSView, coordinator: Coordinator) {
		coordinator.isActive = false
		coordinator.lastModel = nil
		SidebarSpaceHoverPillController.shared.cancelOrHide(ownerID: nsView.ownerID)
	}

	final class Coordinator {
		var isActive = false
		var lastModel: SidebarSpaceHoverPillModel?
	}
}

private extension View {
	func sidebarSpaceHoverPill(
		_ model: SidebarSpaceHoverPillModel,
		isHovered: Bool,
		enabled: Bool = true
	) -> some View {
		background(
			SidebarSpaceHoverPillBridge(
				model: model,
				isHovered: isHovered,
				isEnabled: enabled
			)
		)
	}
}
