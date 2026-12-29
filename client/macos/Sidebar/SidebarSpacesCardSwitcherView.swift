import AppKit
import ObjectiveC
import SwiftUI
import UniformTypeIdentifiers

struct SpaceCardProfilePillStyle {
	let isDarkCard: Bool
	let fill: NSColor
	let border: NSColor
	let text: NSColor
	let icon: NSColor
}

enum SpaceCardAppearance {
	static let headerHeight: CGFloat = 32
	static let headerCornerRadius: CGFloat = 8
	static let iconButtonSize: CGFloat = 22
	static let iconDashedFrameCornerRadius: CGFloat = 6
	static let spaceTitleFontSize: CGFloat = 12
	static let profilePillFontSize: CGFloat = 10.5
	static let clearActionFontSize: CGFloat = 10.5
	static let themeButtonSymbolName = "paintbrush.pointed.fill"
	static let rowHeight: CGFloat = 28
	static let rowCornerRadius: CGFloat = 7
	static let rowTitleFontSize: CGFloat = 12

	static func showsDashedIconFrame(
		isHeaderHovered: Bool,
		isIconHovered: Bool,
		isIconPickerPresented: Bool
	) -> Bool {
		isHeaderHovered || isIconHovered || isIconPickerPresented
	}

	static func profilePillStyle(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance?,
		isHovered: Bool
	) -> SpaceCardProfilePillStyle {
		let isDarkCard = BrowserAppearance.usesLightBezelInk(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		if isDarkCard {
			return SpaceCardProfilePillStyle(
				isDarkCard: true,
				fill: NSColor(white: 0.0, alpha: isHovered ? 0.36 : 0.25),
				border: NSColor(white: 1.0, alpha: isHovered ? 0.14 : 0.07),
				text: NSColor(white: 1.0, alpha: isHovered ? 0.88 : 0.64),
				icon: NSColor(white: 1.0, alpha: isHovered ? 0.92 : 0.78)
			)
		}
		let lightFill = theme.style == .default
			? NSColor(white: 0.0, alpha: isHovered ? 0.10 : 0.065)
			: NSColor(white: 1.0, alpha: isHovered ? 0.50 : 0.36)
		return SpaceCardProfilePillStyle(
			isDarkCard: false,
			fill: lightFill,
			border: NSColor(white: 0.0, alpha: isHovered ? 0.10 : 0.05),
			text: NSColor(white: 0.0, alpha: isHovered ? 0.78 : 0.56),
			icon: NSColor(white: 0.0, alpha: isHovered ? 0.86 : 0.74)
		)
	}

	static func headerHoverFillNSColor(isDarkCard: Bool) -> NSColor {
		isDarkCard
			? NSColor(white: 1.0, alpha: 0.08)
			: NSColor(white: 0.0, alpha: 0.05)
	}

	static func spaceTitleNSColor(isDarkCard: Bool) -> NSColor {
		isDarkCard
			? NSColor(white: 1.0, alpha: 0.72)
			: NSColor(white: 0.0, alpha: 0.62)
	}

	static func addSpacePlusFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color.black.opacity(hovered ? 0.96 : 0.88)
		}
		// Original Arc AddSpacePlus light token (#2702C2).
		return Color(nsColor: NSColor(srgbRed: 0x27 / 255.0, green: 0x02 / 255.0, blue: 0xC2 / 255.0, alpha: hovered ? 0.94 : 1.0))
	}

	static func addSpacePlusForeground(isDark: Bool) -> Color {
		Color.white
	}

	static func addSpacePlusBorder(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.08)
	}

	static func rowFillNSColor(
		isHovered: Bool,
		isActive: Bool = false,
		isDropTarget: Bool,
		colors: BrowserColors
	) -> NSColor {
		if isDropTarget {
			return colors.selected
		}
		if isActive {
			return colors.activeTabFill
		}
		return isHovered ? colors.hover : .clear
	}
}

enum SpaceCardDisplayRow: Identifiable {
	case single(SidebarTreeNode)
	case splitGroup(groupID: UUID, nodes: [SidebarTreeNode])

	var id: String {
		switch self {
		case .single(let node):
			return "single:\(node.id.uuidString)"
		case .splitGroup(let groupID, _):
			return "split:\(groupID.uuidString)"
		}
	}

	static func buildRows(from flattenedNodes: [SidebarTreeNode]) -> [SpaceCardDisplayRow] {
		var rows: [SpaceCardDisplayRow] = []
		var consumedSplitGroups: Set<UUID> = []

		for node in flattenedNodes {
			if node.kind == .tab, let groupID = node.splitGroupID {
				guard !consumedSplitGroups.contains(groupID) else { continue }
				let groupMembers = flattenedNodes
					.filter { $0.kind == .tab && $0.splitGroupID == groupID }
					.sorted { ($0.splitOrder ?? 0) < ($1.splitOrder ?? 0) }
				consumedSplitGroups.insert(groupID)
				if groupMembers.count >= 2 {
					rows.append(.splitGroup(groupID: groupID, nodes: groupMembers))
				} else if let first = groupMembers.first {
					rows.append(.single(first))
				}
			} else {
				rows.append(.single(node))
			}
		}
		return rows
	}
}

struct SpaceBoardLayoutMetrics: Equatable {
	let cardCount: Int
	let cardWidth: CGFloat
	let cardSpacing: CGFloat
	let cardHeight: CGFloat
	let newSpaceButtonDiameter: CGFloat
	let newSpaceButtonLeadingGap: CGFloat
	let horizontalPadding: CGFloat
	let topPadding: CGFloat
	let bottomPadding: CGFloat
	let groupWidth: CGFloat
	let contentWidth: CGFloat
	let isCentered: Bool

	static func solve(
		cardCount: Int,
		viewportSize: CGSize,
		cardWidth: CGFloat = SidebarSpacesCardSwitcherView.cardWidth,
		cardSpacing: CGFloat = SidebarSpacesCardSwitcherView.cardSpacing,
		horizontalShadowPadding: CGFloat = SidebarSpacesCardSwitcherView.horizontalShadowPadding,
		topShadowPadding: CGFloat = SidebarSpacesCardSwitcherView.topShadowPadding,
		bottomShadowPadding: CGFloat = SidebarSpacesCardSwitcherView.bottomShadowPadding,
		newSpaceButtonDiameter: CGFloat = SidebarSpacesCardSwitcherView.newSpaceButtonDiameter,
		newSpaceButtonLeadingGap: CGFloat = SidebarSpacesCardSwitcherView.newSpaceButtonLeadingGap
	) -> SpaceBoardLayoutMetrics {
		let clampedCount = max(0, cardCount)
		let cardsWidth: CGFloat
		if clampedCount > 0 {
			cardsWidth = CGFloat(clampedCount) * cardWidth + CGFloat(clampedCount - 1) * cardSpacing
		} else {
			cardsWidth = 0
		}
		let groupWidth = clampedCount > 0
			? cardsWidth + newSpaceButtonLeadingGap + newSpaceButtonDiameter
			: newSpaceButtonDiameter
		let minContentWidth = groupWidth + horizontalShadowPadding * 2
		let isCentered = minContentWidth <= viewportSize.width
		let horizontalPadding = isCentered
			? max(horizontalShadowPadding, (viewportSize.width - groupWidth) * 0.5)
			: horizontalShadowPadding
		let contentWidth = max(viewportSize.width, minContentWidth)
		let cardHeight = max(240, viewportSize.height - (topShadowPadding + bottomShadowPadding))
		return SpaceBoardLayoutMetrics(
			cardCount: clampedCount,
			cardWidth: cardWidth,
			cardSpacing: cardSpacing,
			cardHeight: cardHeight,
			newSpaceButtonDiameter: newSpaceButtonDiameter,
			newSpaceButtonLeadingGap: newSpaceButtonLeadingGap,
			horizontalPadding: horizontalPadding,
			topPadding: topShadowPadding,
			bottomPadding: bottomShadowPadding,
			groupWidth: groupWidth,
			contentWidth: contentWidth,
			isCentered: isCentered
		)
	}
}

enum SpaceCardDropPlanner {
	static let dragPayloadPrefix = "riarc-space-card-item:"

	struct DragPayload: Equatable {
		let itemID: UUID
		let sourceSpaceID: UUID
		let sourceSection: SidebarSection
		let sourceParentFolderID: UUID?
		let kind: SidebarItemKind
	}

	enum DropDestination: Equatable {
		case pinned(spaceID: UUID)
		case folder(spaceID: UUID, folderID: UUID)
		case today(spaceID: UUID)

		var spaceID: UUID {
			switch self {
			case .pinned(let id), .folder(let id, _), .today(let id):
				return id
			}
		}
	}

	struct ResolvedMove: Equatable {
		let itemID: UUID
		let targetSpaceID: UUID
		let section: SidebarSection
		let parentFolderID: UUID?
	}

	static func encodePayload(itemID: UUID) -> String {
		"\(dragPayloadPrefix)\(itemID.uuidString)"
	}

	static func decodeItemID(from raw: String) -> UUID? {
		guard raw.hasPrefix(dragPayloadPrefix) else { return nil }
		return UUID(uuidString: String(raw.dropFirst(dragPayloadPrefix.count)))
	}

	static func resolveMove(
		payload: DragPayload,
		destination: DropDestination
	) -> ResolvedMove? {
		if payload.kind == .folder {
			guard payload.sourceSection == .pinned else { return nil }
			switch destination {
			case .pinned(let spaceID), .today(let spaceID):
				if payload.sourceSpaceID == spaceID && payload.sourceParentFolderID == nil {
					return nil
				}
				return ResolvedMove(
					itemID: payload.itemID,
					targetSpaceID: spaceID,
					section: .pinned,
					parentFolderID: nil
				)
			case .folder(let spaceID, let folderID):
				guard payload.itemID != folderID else { return nil }
				if payload.sourceSpaceID == spaceID && payload.sourceParentFolderID == folderID {
					return nil
				}
				return ResolvedMove(
					itemID: payload.itemID,
					targetSpaceID: spaceID,
					section: .pinned,
					parentFolderID: folderID
				)
			}
		}

		switch destination {
		case .pinned(let spaceID):
			if payload.sourceSpaceID == spaceID
				&& payload.sourceSection == .pinned
				&& payload.sourceParentFolderID == nil {
				return nil
			}
			return ResolvedMove(
				itemID: payload.itemID,
				targetSpaceID: spaceID,
				section: .pinned,
				parentFolderID: nil
			)
		case .folder(let spaceID, let folderID):
			if payload.sourceSpaceID == spaceID
				&& payload.sourceSection == .pinned
				&& payload.sourceParentFolderID == folderID {
				return nil
			}
			return ResolvedMove(
				itemID: payload.itemID,
				targetSpaceID: spaceID,
				section: .pinned,
				parentFolderID: folderID
			)
		case .today(let spaceID):
			if payload.sourceSpaceID == spaceID
				&& payload.sourceSection == .today
				&& payload.sourceParentFolderID == nil {
				return nil
			}
			return ResolvedMove(
				itemID: payload.itemID,
				targetSpaceID: spaceID,
				section: .today,
				parentFolderID: nil
			)
		}
	}
}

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
	let reduceMotion: Bool
	let action: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var hovered = false

	private var isDark: Bool {
		colorScheme == .dark
	}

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
		.buttonStyle(ArcPressableButtonStyle())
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

private struct SpaceCardDropDelegate: DropDelegate {
	let destination: SpaceCardDropPlanner.DropDestination
	@Binding var activeTabDrag: SpaceCardDropPlanner.DragPayload?
	@Binding var activeTabDropDestination: SpaceCardDropPlanner.DropDestination?
	let onPerformDrop: (SpaceCardDropPlanner.DropDestination) -> Bool

	func validateDrop(info: DropInfo) -> Bool {
		guard let payload = activeTabDrag else { return false }
		return SpaceCardDropPlanner.resolveMove(payload: payload, destination: destination) != nil
	}

	func dropEntered(info: DropInfo) {
		guard validateDrop(info: info) else { return }
		activeTabDropDestination = destination
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard validateDrop(info: info) else {
			if activeTabDropDestination == destination {
				activeTabDropDestination = nil
			}
			return DropProposal(operation: .forbidden)
		}
		activeTabDropDestination = destination
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		if activeTabDropDestination == destination {
			activeTabDropDestination = nil
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		onPerformDrop(destination)
	}
}

private struct SpaceCardCursorRectView: NSViewRepresentable {
	let isDragging: Bool

	func makeNSView(context: Context) -> CursorRectHostView {
		let view = CursorRectHostView()
		view.isDragging = isDragging
		return view
	}

	func updateNSView(_ nsView: CursorRectHostView, context: Context) {
		nsView.isDragging = isDragging
	}

	final class CursorRectHostView: NSView {
		var isDragging = false {
			didSet {
				if oldValue != isDragging {
					window?.invalidateCursorRects(for: self)
				}
			}
		}

		override func hitTest(_ point: NSPoint) -> NSView? {
			nil
		}

		override func resetCursorRects() {
			addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
		}
	}
}

private struct SpaceCardColumnView: View {
	let preview: SpaceCardPreviewData
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	let isDraggingCard: Bool
	@Binding var activeTabDrag: SpaceCardDropPlanner.DragPayload?
	@Binding var activeTabDropDestination: SpaceCardDropPlanner.DropDestination?
	let onPerformTabDrop: (SpaceCardDropPlanner.DropDestination) -> Bool
	let onDragChanged: (CGFloat) -> Void
	let onDragEnded: () -> Void
	let onDragCancelled: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@GestureState private var isDragGestureActive = false
	@State private var hovered = false
	@State private var headerHovered = false
	@State private var iconHovered = false
	@State private var ellipsisHovered = false
	@State private var isMenuOpen = false
	@State private var isRenaming = false
	@State private var renameDraft = ""
	@State private var showingIconPicker = false
	@State private var draftIcon = ""
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false
	@State private var clearHovered = false
	@State private var themeButtonHovered = false
	@State private var profilePillHovered = false
	@State private var dragHandleHovered = false

	private var space: SidebarSpaceItem {
		preview.space
	}

	private var displayedTheme: SpaceTheme {
		if showingThemePicker {
			return draftTheme
		}
		if space.isActive, let previewed = model.previewedTheme {
			return previewed
		}
		return space.theme
	}

	private var resolvedSystemColorScheme: ColorScheme {
		SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
	}

	private var cardColors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: displayedTheme, systemColorScheme: resolvedSystemColorScheme)
	}

	private var pinnedRows: [SpaceCardDisplayRow] {
		SpaceCardDisplayRow.buildRows(from: Self.flattenNodes(preview.pinnedNodes))
	}

	private var todayRows: [SpaceCardDisplayRow] {
		SpaceCardDisplayRow.buildRows(from: Self.flattenNodes(preview.todayNodes))
	}

	private var isCardDropTarget: Bool {
		activeTabDropDestination?.spaceID == space.id
	}

	private var isPinnedDropTarget: Bool {
		activeTabDropDestination == .pinned(spaceID: space.id)
	}

	private var isTodayDropTarget: Bool {
		activeTabDropDestination == .today(spaceID: space.id)
	}

	private static func flattenNodes(_ nodes: [SidebarTreeNode]) -> [SidebarTreeNode] {
		var result: [SidebarTreeNode] = []
		for node in nodes {
			result.append(node)
			if node.kind == .folder && !node.isCollapsed && !node.children.isEmpty {
				result.append(contentsOf: flattenNodes(node.children))
			}
		}
		return result
	}

	private var resolvedSystemAppearance: NSAppearance? {
		NSAppearance(named: resolvedSystemColorScheme == .dark ? .darkAqua : .aqua)
	}

	private var profilePillStyle: SpaceCardProfilePillStyle {
		SpaceCardAppearance.profilePillStyle(
			for: displayedTheme,
			effectiveAppearance: resolvedSystemAppearance,
			isHovered: profilePillHovered
		)
	}

	private var dropHighlightFill: Color {
		cardColors.isDark
			? Color.white.opacity(0.14)
			: Color.black.opacity(0.08)
	}

	var body: some View {
		let exportTargets = model.sameProfileOtherSpaces(for: space.id)
		let cornerRadius = SidebarSpacesCardSwitcherView.cardCornerRadius
		VStack(alignment: .leading, spacing: 0) {
			headerView
				.onDrop(
					of: [.utf8PlainText],
					delegate: SpaceCardDropDelegate(
						destination: .pinned(spaceID: space.id),
						activeTabDrag: $activeTabDrag,
						activeTabDropDestination: $activeTabDropDestination,
						onPerformDrop: onPerformTabDrop
					)
				)

			ScrollView(.vertical, showsIndicators: false) {
				VStack(alignment: .leading, spacing: 2) {
					if !pinnedRows.isEmpty || isPinnedDropTarget {
						VStack(alignment: .leading, spacing: 2) {
							ForEach(pinnedRows) { row in
								rowView(row, section: .pinned)
							}
							if isPinnedDropTarget && pinnedRows.isEmpty {
								Text("Drop to Pin")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(Color(nsColor: cardColors.secondaryText))
									.frame(maxWidth: .infinity, alignment: .leading)
									.padding(.horizontal, 8)
									.frame(height: 26)
							}
						}
						.padding(.vertical, isPinnedDropTarget ? 2 : 0)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(isPinnedDropTarget ? dropHighlightFill : Color.clear)
						)
						.onDrop(
							of: [.utf8PlainText],
							delegate: SpaceCardDropDelegate(
								destination: .pinned(spaceID: space.id),
								activeTabDrag: $activeTabDrag,
								activeTabDropDestination: $activeTabDropDestination,
								onPerformDrop: onPerformTabDrop
							)
						)
					}

					if !todayRows.isEmpty {
						HStack(spacing: 6) {
							Rectangle()
								.fill(Color(nsColor: cardColors.border).opacity(0.60))
								.frame(height: 1)

							Button {
								model.clearTodayTabs(inSpace: space.id)
							} label: {
								HStack(spacing: 2.5) {
									Image(systemName: "arrow.down")
										.font(.system(size: 8.5, weight: .semibold))
									Text("Clear")
										.font(.system(size: SpaceCardAppearance.clearActionFontSize, weight: .medium))
								}
								.foregroundColor(Color(nsColor: clearHovered ? cardColors.text : cardColors.secondaryText))
								.padding(.horizontal, 4)
								.padding(.vertical, 1.5)
								.background(
									RoundedRectangle(cornerRadius: 5, style: .continuous)
										.fill(clearHovered ? Color(nsColor: cardColors.hover) : Color.clear)
								)
							}
							.buttonStyle(.plain)
							.focusable(false)
							.onHover { clearHovered = $0 }
							.help("Clear Today Tabs in \(space.name)")
						}
						.padding(.horizontal, 8)
						.padding(.vertical, 3)

						ForEach(todayRows) { row in
							rowView(row, section: .today)
						}
					}

					if isTodayDropTarget {
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(dropHighlightFill)
							.frame(height: 28)
							.overlay(
								Text("Move to \(space.name)")
									.font(.system(size: 11, weight: .medium))
									.foregroundColor(Color(nsColor: cardColors.secondaryText))
									.padding(.horizontal, 8),
								alignment: .leading
							)
							.padding(.top, 2)
					}
				}
				.padding(.horizontal, 6)
				.padding(.bottom, 8)
				.frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.onDrop(
				of: [.utf8PlainText],
				delegate: SpaceCardDropDelegate(
					destination: .today(spaceID: space.id),
					activeTabDrag: $activeTabDrag,
					activeTabDropDestination: $activeTabDropDestination,
					onPerformDrop: onPerformTabDrop
				)
			)

			footerView(exportTargets: exportTargets)
		}
		.sidebarSurfaceColorScheme(isDark: cardColors.isDark)
		.background(SpaceThemeCardBackground(theme: displayedTheme, colorScheme: resolvedSystemColorScheme))
		.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.strokeBorder(
					isCardDropTarget
						? Color(nsColor: cardColors.text).opacity(0.65)
						: (isDraggingCard
							? Color(nsColor: cardColors.text).opacity(0.45)
							: (space.isActive
								? Color(nsColor: cardColors.text).opacity(hovered ? 0.62 : 0.42)
								: Color(nsColor: cardColors.border).opacity(hovered ? 0.85 : 0.45))),
					lineWidth: isCardDropTarget ? 2.0 : (isDraggingCard || space.isActive ? 1.5 : 0.75)
				)
		)
		.shadow(
			color: Color.black.opacity(isDraggingCard ? 0.42 : (space.isActive ? (cardColors.isDark ? 0.36 : 0.20) : (cardColors.isDark ? 0.28 : 0.14))),
			radius: isDraggingCard ? 16 : (hovered || space.isActive ? 9 : 5),
			x: 0,
			y: isDraggingCard ? 6 : 2
		)
		.arcHoverTransition(value: hovered)
		.contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.onTapGesture {
			guard !isRenaming && !isDraggingCard else { return }
			model.selectSpace(space.id)
			isPresented = false
		}
		.onHover { hovered = $0 }
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: exportTargets,
				canDeleteSpace: model.snapshot.spaces.count > 1,
				showsManageSpaces: false,
				actions: menuActions()
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .trailing) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				showsReset: !draftIcon.isEmpty,
				theme: displayedTheme,
				onSelect: { symbol in
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
				},
				onReset: {
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
				}
			)
			.sidebarPopoverAppearance(for: displayedTheme)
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
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
			isMenuOpen = false
		}
	}

	@ViewBuilder
	private var headerView: some View {
		let trimmedIcon = space.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		let showsDashedIconBox = SpaceCardAppearance.showsDashedIconFrame(
			isHeaderHovered: headerHovered,
			isIconHovered: iconHovered,
			isIconPickerPresented: showingIconPicker
		)
		HStack(spacing: 5) {
			Button {
				draftIcon = space.iconName
				showingIconPicker = true
			} label: {
				Group {
					if !trimmedIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: trimmedIcon,
							size: 12.5,
							weight: .semibold,
							color: Color(
								nsColor: SidebarSpaceHeaderView.resolvedIconNSColor(
									colors: cardColors,
									theme: displayedTheme,
									isDropTarget: isCardDropTarget
								)
							)
						)
					} else {
						Image(systemName: "sparkles")
							.font(.system(size: 11, weight: .medium))
							.foregroundColor(Color(nsColor: cardColors.secondaryText))
							.opacity(showsDashedIconBox ? 0.85 : 0.0)
					}
				}
				.frame(
					width: SpaceCardAppearance.iconButtonSize,
					height: SpaceCardAppearance.iconButtonSize
				)
				.overlay(
					RoundedRectangle(cornerRadius: SpaceCardAppearance.iconDashedFrameCornerRadius, style: .continuous)
						.strokeBorder(
							Color(nsColor: cardColors.secondaryText).opacity(
								showsDashedIconBox ? (iconHovered || showingIconPicker ? 0.88 : 0.56) : 0.0
							),
							style: StrokeStyle(lineWidth: 1, dash: [3, 2])
						)
				)
				.contentShape(RoundedRectangle(cornerRadius: SpaceCardAppearance.iconDashedFrameCornerRadius, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { iconHovered = $0 }
			.arcHoverTransition(value: iconHovered)
			.help("Change Space Icon")
			.accessibilityLabel(Text("Change Space Icon for \(space.name)"))

			if isRenaming {
				SidebarInlineRenameTextField(
					text: $renameDraft,
					placeholder: "Space Name",
					font: .systemFont(ofSize: SpaceCardAppearance.spaceTitleFontSize, weight: .semibold),
					textColor: cardColors.text,
					selectionFillColor: cardColors.commandSelectionColor(for: space.theme),
					selectionTextColor: cardColors.commandSelectionTextColor(for: space.theme),
					onCommit: { commitRename() },
					onCancel: { isRenaming = false }
				)
				.frame(height: 18)
			} else {
				Text(space.name)
					.font(.system(size: SpaceCardAppearance.spaceTitleFontSize, weight: .semibold))
					.foregroundColor(Color(nsColor: SpaceCardAppearance.spaceTitleNSColor(isDarkCard: cardColors.isDark)))
					.lineLimit(1)
					.truncationMode(.tail)
					.onTapGesture(count: 2) {
						beginRename()
					}
			}

			Spacer(minLength: 4)

			SpaceCardProfilePillMenuButton(
				profileName: space.profileName,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				style: profilePillStyle,
				onHoverChanged: { profilePillHovered = $0 },
				onSelectProfile: { profileID in
					if profileID != space.profileID {
						model.reassignSpaceProfile(space.id, to: profileID)
					}
				},
				onNewProfile: {
					model.requestCreateProfile(assigningToSpaceID: space.id)
				}
			)

			Button {
				suppressThemeCommit = false
				draftTheme = space.theme
				showingThemePicker = true
			} label: {
				Image(systemName: SpaceCardAppearance.themeButtonSymbolName)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(Color(nsColor: themeButtonHovered || showingThemePicker ? cardColors.text : cardColors.secondaryText))
					.frame(width: 22, height: 22)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(themeButtonHovered || showingThemePicker ? Color(nsColor: cardColors.hover) : Color.clear)
					)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { themeButtonHovered = $0 }
			.arcHoverTransition(value: themeButtonHovered)
			.arcPillTooltip(
				ArcTooltipContent(title: "Edit Theme Color"),
				isHovered: themeButtonHovered && !showingThemePicker,
				placement: .below
			)
			.accessibilityLabel(Text("Edit Theme Color for \(space.name)"))
		}
		.padding(.horizontal, 6)
		.frame(height: SpaceCardAppearance.headerHeight)
		.background(
			RoundedRectangle(cornerRadius: SpaceCardAppearance.headerCornerRadius, style: .continuous)
				.fill(
					headerHovered
						? Color(nsColor: SpaceCardAppearance.headerHoverFillNSColor(isDarkCard: cardColors.isDark))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: SpaceCardAppearance.headerCornerRadius, style: .continuous))
		.onHover { headerHovered = $0 }
		.arcHoverTransition(value: headerHovered)
		.gesture(
			DragGesture(minimumDistance: 5, coordinateSpace: .named("spaces-carousel"))
				.updating($isDragGestureActive) { _, state, _ in
					state = true
				}
				.onChanged { value in
					guard !isRenaming else { return }
					onDragChanged(value.translation.width)
				}
				.onEnded { _ in
					guard !isRenaming else { return }
					onDragEnded()
				}
		)
		.padding(.horizontal, 6)
		.padding(.top, 6)
		.padding(.bottom, 2)
	}

	@ViewBuilder
	private func footerView(exportTargets: [SidebarSpaceItem]) -> some View {
		HStack {
			Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(Color(nsColor: dragHandleHovered || isDraggingCard ? cardColors.text : cardColors.secondaryText))
				.frame(width: 24, height: 24)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(dragHandleHovered || isDraggingCard ? Color(nsColor: cardColors.hover) : Color.clear)
				)
				.background(SpaceCardCursorRectView(isDragging: isDraggingCard))
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
				.onHover { inside in
					dragHandleHovered = inside
				}
				.gesture(
					DragGesture(minimumDistance: 3, coordinateSpace: .named("spaces-carousel"))
						.updating($isDragGestureActive) { _, state, _ in
							state = true
						}
						.onChanged { value in
							onDragChanged(value.translation.width)
						}
						.onEnded { _ in
							onDragEnded()
						}
				)
				.onValueChange(of: isDragGestureActive) { active in
					if !active && isDraggingCard {
						onDragCancelled()
					}
				}
				.onDisappear {
					if isDraggingCard {
						onDragCancelled()
					}
				}
				.accessibilityLabel(Text("Drag to Reorder \(space.name)"))

			Spacer()

			SpaceMenuOptionsButton(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: exportTargets,
				canDeleteSpace: model.snapshot.spaces.count > 1,
				showsManageSpaces: false,
				foreground: cardColors.secondaryText,
				hoverFill: isMenuOpen ? cardColors.selected : (ellipsisHovered ? cardColors.hover : .clear),
				isMenuOpen: $isMenuOpen,
				actions: menuActions()
			)
			.frame(width: SidebarSpaceHeaderView.ellipsisButtonSize, height: SidebarSpaceHeaderView.ellipsisButtonSize)
			.onHover { ellipsisHovered = $0 }
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 8)
	}

	private func parentFolderID(for itemID: UUID) -> UUID? {
		model.snapshot.workspaceItems.first(where: { $0.id == itemID })?.parentFolderID
	}

	@ViewBuilder
	private func rowView(_ row: SpaceCardDisplayRow, section: SidebarSection) -> some View {
		switch row {
		case .single(let node):
			let isFolderDropTarget = node.kind == .folder
				&& activeTabDropDestination == .folder(spaceID: space.id, folderID: node.id)
			let canDragNode = (node.kind == .tab) || (node.kind == .folder && section == .pinned)
			let baseRow = SpaceCardNodeRow(
				node: node,
				isActive: node.id == preview.activeItemID,
				isDropTarget: isFolderDropTarget,
				colors: cardColors,
				onSelect: { handleNodeTap(node) },
				onClose: node.kind == .tab ? { model.closeItem(id: node.id) } : nil
			)
			let draggableRow = Group {
				if canDragNode {
					baseRow.onDrag {
						let payload = SpaceCardDropPlanner.DragPayload(
							itemID: node.id,
							sourceSpaceID: space.id,
							sourceSection: section,
							sourceParentFolderID: parentFolderID(for: node.id),
							kind: node.kind
						)
						activeTabDrag = payload
						return NSItemProvider(object: SpaceCardDropPlanner.encodePayload(itemID: node.id) as NSString)
					}
				} else {
					baseRow
				}
			}
			if node.kind == .folder && section == .pinned {
				draggableRow.onDrop(
					of: [.utf8PlainText],
					delegate: SpaceCardDropDelegate(
						destination: .folder(spaceID: space.id, folderID: node.id),
						activeTabDrag: $activeTabDrag,
						activeTabDropDestination: $activeTabDropDestination,
						onPerformDrop: onPerformTabDrop
					)
				)
			} else {
				draggableRow
			}
		case .splitGroup(_, let nodes):
			SpaceCardSplitRow(
				nodes: nodes,
				spaceID: space.id,
				section: section,
				activeItemID: preview.activeItemID,
				colors: cardColors,
				parentFolderIDProvider: { parentFolderID(for: $0) },
				onBeginDrag: { payload in
					activeTabDrag = payload
				},
				onSelect: { node in handleNodeTap(node) },
				onClose: { node in model.closeItem(id: node.id) }
			)
		}
	}

	private func handleNodeTap(_ node: SidebarTreeNode) {
		if node.kind == .folder {
			model.toggleFolderCollapsed(node.id)
			return
		}
		model.selectItem(id: node.id)
		isPresented = false
	}

	private func beginRename() {
		renameDraft = space.name
		isRenaming = true
	}

	private func commitRename() {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		isRenaming = false
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}

	private func menuActions() -> SidebarSpaceMenuActions {
		SidebarSpaceMenuActions(
			onChangeIcon: {
				draftIcon = space.iconName
				showingIconPicker = true
			},
			onRename: {
				beginRename()
			},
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
			onManageSpaces: nil,
			onDeleteSpace: {
				model.deleteSpace(space.id)
			}
		)
	}
}

private struct SpaceCardProfilePillMenuButton: View {
	let profileName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let style: SpaceCardProfilePillStyle
	let onHoverChanged: (Bool) -> Void
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: () -> Void

	@State private var anchorView: NSView?

	var body: some View {
		Button {
			presentProfileMenu()
		} label: {
			HStack(spacing: 3.5) {
				ArcProfileSmileyGlyph(
					size: 10.5,
					color: Color(nsColor: style.icon)
				)
				Text(profileName)
					.font(.system(size: SpaceCardAppearance.profilePillFontSize, weight: .medium))
					.foregroundColor(Color(nsColor: style.text))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.padding(.horizontal, 6.5)
			.padding(.vertical, 2.5)
			.background(
				Capsule()
					.fill(Color(nsColor: style.fill))
			)
			.overlay(
				Capsule()
					.strokeBorder(Color(nsColor: style.border), lineWidth: 0.5)
			)
			.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.fixedSize(horizontal: true, vertical: false)
		.frame(maxWidth: 88)
		.background(SpaceCardMenuAnchorBridge { anchorView = $0 })
		.onHover { onHoverChanged($0) }
		.help("Profile: \(profileName)")
		.accessibilityLabel(Text("Profile: \(profileName)"))
	}

	private func presentProfileMenu() {
		guard let anchorView else { return }
		let menu = SpaceCardProfileMenuBuilder.buildMenu(
			profiles: profiles,
			currentProfileID: currentProfileID,
			onSelectProfile: onSelectProfile,
			onNewProfile: onNewProfile
		)
		menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchorView)
	}
}

private enum SpaceCardProfileMenuBuilder {
	private static var targetKey: UInt8 = 0

	static func buildMenu(
		profiles: [ProfileRecord],
		currentProfileID: UUID,
		onSelectProfile: @escaping (UUID) -> Void,
		onNewProfile: @escaping () -> Void
	) -> NSMenu {
		let menu = NSMenu(title: "Profile")
		menu.autoenablesItems = false
		let target = SpaceCardProfileMenuTarget(
			onSelectProfile: onSelectProfile,
			onNewProfile: onNewProfile
		)
		objc_setAssociatedObject(menu, &targetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

		for profile in profiles {
			let item = NSMenuItem(
				title: profile.name,
				action: #selector(SpaceCardProfileMenuTarget.selectProfile(_:)),
				keyEquivalent: ""
			)
			item.target = target
			item.representedObject = profile.id
			item.state = profile.id == currentProfileID ? .on : .off
			item.isEnabled = true
			menu.addItem(item)
		}

		menu.addItem(.separator())

		let newProfileItem = NSMenuItem(
			title: "New Profile…",
			action: #selector(SpaceCardProfileMenuTarget.createNewProfile(_:)),
			keyEquivalent: ""
		)
		newProfileItem.target = target
		newProfileItem.isEnabled = true
		menu.addItem(newProfileItem)

		return menu
	}
}

private final class SpaceCardProfileMenuTarget: NSObject {
	private let onSelectProfile: (UUID) -> Void
	private let onNewProfile: () -> Void

	init(
		onSelectProfile: @escaping (UUID) -> Void,
		onNewProfile: @escaping () -> Void
	) {
		self.onSelectProfile = onSelectProfile
		self.onNewProfile = onNewProfile
	}

	@objc func selectProfile(_ sender: NSMenuItem) {
		guard let profileID = sender.representedObject as? UUID else { return }
		onSelectProfile(profileID)
	}

	@objc func createNewProfile(_ sender: NSMenuItem) {
		onNewProfile()
	}
}

private final class SpaceCardMenuAnchorNSView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}
}

private struct SpaceCardMenuAnchorBridge: NSViewRepresentable {
	let onResolve: (NSView) -> Void

	func makeNSView(context: Context) -> SpaceCardMenuAnchorNSView {
		let view = SpaceCardMenuAnchorNSView(frame: .zero)
		DispatchQueue.main.async { onResolve(view) }
		return view
	}

	func updateNSView(_ nsView: SpaceCardMenuAnchorNSView, context: Context) {
		DispatchQueue.main.async { onResolve(nsView) }
	}
}

private struct SpaceCardNodeRow: View {
	let node: SidebarTreeNode
	let isActive: Bool
	let isDropTarget: Bool
	let colors: BrowserColors
	let onSelect: () -> Void
	let onClose: (() -> Void)?
	@State private var hovered = false

	private var folderIconTint: NSColor {
		SidebarAppearance.color(fromHex: node.colorTintHex) ?? colors.tabIcon
	}

	var body: some View {
		HStack(spacing: 6) {
			Button(action: onSelect) {
				HStack(spacing: 7) {
					if node.kind == .folder {
						if let customIcon = node.iconName, !customIcon.isEmpty, customIcon != "folder" {
							SidebarSpaceIconView(
								iconName: customIcon,
								size: 12.5,
								weight: .medium,
								color: Color(nsColor: folderIconTint)
							)
							.frame(width: 15, height: 15)
						} else {
							ArcFolderIconView(
								isOpen: !node.isCollapsed,
								colors: colors,
								tintColor: SidebarAppearance.color(fromHex: node.colorTintHex)
							)
							.frame(width: 15, height: 15)
						}
					} else if let customIcon = node.iconName, !customIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: customIcon,
							size: 12,
							weight: .medium,
							color: Color(nsColor: colors.tabIcon)
						)
						.frame(width: 15, height: 15)
					} else {
						SidebarFavicon(
							image: node.favicon,
							fallback: "globe",
							tint: colors.tabIcon
						)
						.scaleEffect(0.90)
					}

					Text(node.title.isEmpty ? (node.urlString ?? "Tab") : node.title)
						.font(.system(size: SpaceCardAppearance.rowTitleFontSize, weight: node.kind == .folder || isActive ? .semibold : .regular))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					Spacer(minLength: 2)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.focusable(false)

			if hovered, let onClose {
				Button(action: onClose) {
					Image(systemName: "xmark")
						.font(.system(size: 9.5, weight: .semibold))
						.foregroundColor(Color(nsColor: colors.closeIcon))
						.frame(width: 18, height: 18)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("Close Tab")
				.accessibilityLabel(Text("Close \(node.title.isEmpty ? "Tab" : node.title)"))
			}
		}
		.padding(.leading, CGFloat(min(node.depth, 3)) * 10 + 8)
		.padding(.trailing, 6)
		.frame(height: SpaceCardAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SpaceCardAppearance.rowCornerRadius, style: .continuous)
				.fill(
					Color(
						nsColor: SpaceCardAppearance.rowFillNSColor(
							isHovered: hovered,
							isActive: isActive,
							isDropTarget: isDropTarget,
							colors: colors
						)
					)
				)
		)
		.shadow(
			color: isActive ? Color.black.opacity(colors.isDark ? 0.0 : 0.14) : Color.clear,
			radius: isActive ? 2 : 0,
			x: 0,
			y: isActive ? 1 : 0
		)
		.overlay(
			RoundedRectangle(cornerRadius: SpaceCardAppearance.rowCornerRadius, style: .continuous)
				.strokeBorder(
					isDropTarget ? Color(nsColor: colors.text).opacity(0.45) : Color.clear,
					lineWidth: 1
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: SpaceCardAppearance.rowCornerRadius, style: .continuous))
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct SpaceCardSplitRow: View {
	let nodes: [SidebarTreeNode]
	let spaceID: UUID
	let section: SidebarSection
	let activeItemID: UUID?
	let colors: BrowserColors
	let parentFolderIDProvider: (UUID) -> UUID?
	let onBeginDrag: (SpaceCardDropPlanner.DragPayload) -> Void
	let onSelect: (SidebarTreeNode) -> Void
	let onClose: (SidebarTreeNode) -> Void

	@State private var hoveredNodeID: UUID?

	var body: some View {
		HStack(spacing: 2) {
			ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
				let isHovered = hoveredNodeID == node.id
				let isNodeActive = node.id == activeItemID

				if index > 0 {
					Rectangle()
						.fill(Color(nsColor: colors.border).opacity(0.6))
						.frame(width: 1, height: 14)
				}

				HStack(spacing: 4) {
					Button {
						onSelect(node)
					} label: {
						HStack(spacing: 5) {
							SidebarFavicon(
								image: node.favicon,
								fallback: "globe",
								tint: colors.tabIcon
							)
							.scaleEffect(0.84)

							Text(node.title.isEmpty ? (node.urlString ?? "Tab") : node.title)
								.font(.system(size: 11.5, weight: isNodeActive ? .semibold : .regular))
								.foregroundColor(Color(nsColor: colors.text))
								.lineLimit(1)
								.truncationMode(.tail)

							Spacer(minLength: 0)
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.focusable(false)

					if isHovered {
						Button {
							onClose(node)
						} label: {
							Image(systemName: "xmark")
								.font(.system(size: 9, weight: .semibold))
								.foregroundColor(Color(nsColor: colors.closeIcon))
								.frame(width: 16, height: 16)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.help("Close Tab")
					}
				}
				.padding(.horizontal, 6)
				.frame(maxWidth: .infinity)
				.frame(height: SpaceCardAppearance.rowHeight)
				.background(
					RoundedRectangle(cornerRadius: SpaceCardAppearance.rowCornerRadius, style: .continuous)
						.fill(
							Color(
								nsColor: SpaceCardAppearance.rowFillNSColor(
									isHovered: isHovered,
									isActive: isNodeActive,
									isDropTarget: false,
									colors: colors
								)
							)
						)
				)
				.onDrag {
					onBeginDrag(
						SpaceCardDropPlanner.DragPayload(
							itemID: node.id,
							sourceSpaceID: spaceID,
							sourceSection: section,
							sourceParentFolderID: parentFolderIDProvider(node.id),
							kind: .tab
						)
					)
					return NSItemProvider(object: SpaceCardDropPlanner.encodePayload(itemID: node.id) as NSString)
				}
				.onHover { inside in
					if inside {
						hoveredNodeID = node.id
					} else if hoveredNodeID == node.id {
						hoveredNodeID = nil
					}
				}
			}
		}
		.padding(.horizontal, 2)
		.frame(height: SpaceCardAppearance.rowHeight)
	}
}

struct SpaceThemeCardBackground: View {
	let theme: SpaceTheme
	let colorScheme: ColorScheme

	private var appearance: NSAppearance? {
		NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
	}

	static func usesDarkBaseFill(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> Bool {
		BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: effectiveAppearance)
	}

	static func baseFillNSColor(for theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) -> NSColor {
		usesDarkBaseFill(for: theme, effectiveAppearance: effectiveAppearance)
			? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 0.92)
			: NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 0.92)
	}

	var body: some View {
		let resolved = BrowserAppearance.resolveTheme(theme, effectiveAppearance: appearance)
		let baseTint = BrowserAppearance.backdropTintColor(for: theme, effectiveAppearance: appearance)
		let baseFill = Self.baseFillNSColor(for: theme, effectiveAppearance: appearance)
		ZStack {
			Color(nsColor: baseFill)

			Color(nsColor: baseTint)

			switch resolved.style {
			case .default:
				Color.clear
			case .solid:
				if let solid = resolved.solidColor {
					Color(nsColor: solid)
				}
			case .gradient:
				if !resolved.gradientColors.isEmpty {
					LinearGradient(
						colors: resolved.gradientColors.map { Color(nsColor: $0) },
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)
				}
			}
		}
	}
}
