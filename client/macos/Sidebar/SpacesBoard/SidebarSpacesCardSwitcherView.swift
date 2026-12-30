import AppKit
import SwiftUI

struct SidebarSpacesCardSwitcherView: View {
	static let cardWidth: CGFloat = 240
	static let cardSpacing: CGFloat = 24
	static var cardStride: CGFloat { cardWidth + cardSpacing }
	static let cardCornerRadius: CGFloat = 12
	static let horizontalShadowPadding: CGFloat = 32
	static let topShadowPadding: CGFloat = 40
	static let bottomShadowPadding: CGFloat = 48
	static let newSpaceButtonDiameter: CGFloat = 28
	static let newSpaceButtonLeadingGap: CGFloat = 30

	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var orderedSpaceIDs: [UUID] = []
	@State private var draggedSpaceID: UUID?
	@State private var dragBaseTranslationX: CGFloat = 0
	@State private var dragCurrentOffsetX: CGFloat = 0
	@State private var activeTabDrag: SpaceCardDropPlanner.DragPayload?
	@State private var activeTabDropDestination: SpaceCardDropPlanner.DropDestination?

	private var activeColors: BrowserColors {
		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		return SidebarAppearance.adaptiveColors(
			for: theme,
			systemColorScheme: SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		)
	}

	private var previews: [SpaceCardPreviewData] {
		model.spaceCardPreviews()
	}

	private var displayedPreviews: [SpaceCardPreviewData] {
		let byID = Dictionary(uniqueKeysWithValues: previews.map { ($0.id, $0) })
		guard !orderedSpaceIDs.isEmpty else { return previews }
		var ordered: [SpaceCardPreviewData] = []
		var seen: Set<UUID> = []
		for id in orderedSpaceIDs {
			if let preview = byID[id] {
				ordered.append(preview)
				seen.insert(id)
			}
		}
		for preview in previews where !seen.contains(preview.id) {
			ordered.append(preview)
		}
		return ordered
	}

	var body: some View {
		let currentPreviews = displayedPreviews
		GeometryReader { geometry in
			let boardLayout = SpaceBoardLayoutMetrics.solve(
				cardCount: currentPreviews.count,
				viewportSize: geometry.size
			)
			ScrollView(.horizontal, showsIndicators: !boardLayout.isCentered) {
				HStack(alignment: .center, spacing: 0) {
					HStack(alignment: .top, spacing: Self.cardSpacing) {
						ForEach(currentPreviews) { preview in
							let isBeingDragged = draggedSpaceID == preview.id
							SpaceCardColumnView(
								preview: preview,
								model: model,
								isPresented: $isPresented,
								isDraggingCard: isBeingDragged,
								activeTabDrag: $activeTabDrag,
								activeTabDropDestination: $activeTabDropDestination,
								onPerformTabDrop: { destination in
									performTabDrop(to: destination)
								},
								onDragChanged: { translationX in
									handleCardDragChanged(spaceID: preview.id, translationX: translationX)
								},
								onDragEnded: {
									handleCardDragEnded()
								},
								onDragCancelled: {
									handleCardDragCancelled()
								}
							)
							.frame(
								width: boardLayout.cardWidth,
								height: boardLayout.cardHeight
							)
							.offset(x: isBeingDragged ? dragCurrentOffsetX : 0)
							.scaleEffect(isBeingDragged ? 1.015 : 1.0)
							.zIndex(isBeingDragged ? 20 : 0)
							.transition(
								reduceMotion
									? .identity
									: .opacity.combined(with: .scale(scale: 0.96))
							)
						}
					}
					.animation(
						reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86),
						value: currentPreviews.map(\.id)
					)

					SpaceBoardNewSpaceButton(
						diameter: Self.newSpaceButtonDiameter,
						isDark: activeColors.isDark,
						reduceMotion: reduceMotion
					) {
						model.beginCreateSpace()
					}
					.padding(.leading, currentPreviews.isEmpty ? 0 : Self.newSpaceButtonLeadingGap)
				}
				.padding(.horizontal, boardLayout.horizontalPadding)
				.padding(.top, boardLayout.topPadding)
				.padding(.bottom, boardLayout.bottomPadding)
				.frame(
					minWidth: geometry.size.width,
					minHeight: geometry.size.height,
					alignment: boardLayout.isCentered ? .center : .leading
				)
			}
			.coordinateSpace(name: "spaces-carousel")
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.onAppear {
			if draggedSpaceID == nil {
				orderedSpaceIDs = previews.map(\.id)
			}
		}
		.onValueChange(of: previews.map(\.id)) { newIDs in
			if draggedSpaceID == nil {
				orderedSpaceIDs = newIDs
			}
		}
		.onDisappear {
			handleCardDragCancelled()
			clearTabDragState()
		}
		.onValueChange(of: isPresented) { presented in
			if !presented {
				handleCardDragCancelled()
				clearTabDragState()
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
			handleCardDragCancelled()
			clearTabDragState()
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
			handleCardDragCancelled()
			clearTabDragState()
		}
	}

	private func performTabDrop(to destination: SpaceCardDropPlanner.DropDestination) -> Bool {
		defer { clearTabDragState() }
		guard let payload = activeTabDrag,
		      let move = SpaceCardDropPlanner.resolveMove(payload: payload, destination: destination) else {
			return false
		}
		model.moveItem(
			move.itemID,
			toSpace: move.targetSpaceID,
			section: move.section,
			parentFolderID: move.parentFolderID
		)
		if model.snapshot.hapticFeedbackOnReorder {
			model.performHapticFeedback()
		}
		return true
	}

	private func clearTabDragState() {
		activeTabDrag = nil
		activeTabDropDestination = nil
	}

	private func handleCardDragChanged(spaceID: UUID, translationX: CGFloat) {
		if draggedSpaceID == nil {
			orderedSpaceIDs = previews.map(\.id)
			draggedSpaceID = spaceID
			dragBaseTranslationX = 0
		}
		guard draggedSpaceID == spaceID,
		      let currentIndex = orderedSpaceIDs.firstIndex(of: spaceID) else {
			return
		}
		let relativeOffset = translationX - dragBaseTranslationX
		let rawStep = Int((relativeOffset / Self.cardStride).rounded())
		if rawStep != 0 {
			let targetIndex = max(0, min(orderedSpaceIDs.count - 1, currentIndex + rawStep))
			if targetIndex != currentIndex {
				let actualStep = targetIndex - currentIndex
				let applyReorder = {
					var updated = orderedSpaceIDs
					let moved = updated.remove(at: currentIndex)
					updated.insert(moved, at: targetIndex)
					orderedSpaceIDs = updated
				}
				if reduceMotion {
					applyReorder()
				} else {
					withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
						applyReorder()
					}
				}
				dragBaseTranslationX += CGFloat(actualStep) * Self.cardStride
				if model.snapshot.hapticFeedbackOnReorder {
					model.performHapticFeedback()
				}
			}
		}
		dragCurrentOffsetX = translationX - dragBaseTranslationX
	}

	private func handleCardDragEnded() {
		let finalOrder = orderedSpaceIDs
		let originalOrder = previews.map(\.id)
		let finish = {
			draggedSpaceID = nil
			dragBaseTranslationX = 0
			dragCurrentOffsetX = 0
		}
		if reduceMotion {
			finish()
		} else {
			withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
				finish()
			}
		}
		if !finalOrder.isEmpty && finalOrder != originalOrder {
			model.reorderSpaces(finalOrder)
		}
	}

	private func handleCardDragCancelled() {
		guard draggedSpaceID != nil else { return }
		draggedSpaceID = nil
		dragBaseTranslationX = 0
		dragCurrentOffsetX = 0
		orderedSpaceIDs = previews.map(\.id)
	}
}

private struct SpaceBoardNewSpaceButton: View {
	let diameter: CGFloat
	let isDark: Bool
	let reduceMotion: Bool
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			ZStack {
				Circle()
					.fill(SpaceCardAppearance.addSpacePlusFill(isDark: isDark, hovered: hovered))
					.overlay(
						Circle()
							.strokeBorder(SpaceCardAppearance.addSpacePlusBorder(isDark: isDark), lineWidth: 0.75)
					)
					.shadow(
						color: Color.black.opacity(hovered ? 0.28 : 0.18),
						radius: hovered ? 6 : 3,
						x: 0,
						y: 1.5
					)

				Image(systemName: "plus")
					.font(.system(size: 12.5, weight: .bold))
					.foregroundColor(SpaceCardAppearance.addSpacePlusForeground(isDark: isDark))
			}
			.frame(width: diameter, height: diameter)
			.scaleEffect(hovered && !reduceMotion ? 1.06 : 1.0)
			.animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
			.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcPillTooltip(
			ArcTooltipContent(title: "New Space"),
			isHovered: hovered,
			placement: .below
		)
		.accessibilityLabel(Text("New Space"))
	}
}
