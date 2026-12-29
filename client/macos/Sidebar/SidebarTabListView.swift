import AppKit
import SwiftUI

struct SidebarResolvedItemLayout: Equatable {
	let rectInTabListContent: CGRect
	let style: SidebarDragPreviewStyle
	let cornerRadius: CGFloat
	let depth: Int
}

struct ArcCollapsibleDrawerLayout: Layout, Animatable {
	var progress: CGFloat

	var animatableData: CGFloat {
		get { progress }
		set { progress = newValue }
	}

	static let springDuration: TimeInterval = 0.22

	static func springAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: springDuration, bounce: 0.0)
		}
		return .spring(response: springDuration, dampingFraction: 1.0)
	}

	static func resolvedHeight(naturalHeight: CGFloat, progress: CGFloat) -> CGFloat {
		max(0, naturalHeight * min(1, max(0, progress)))
	}

	static func resolvedChildOriginY(boundsMaxY: CGFloat, naturalHeight: CGFloat) -> CGFloat {
		boundsMaxY - naturalHeight
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let clamped = min(1, max(0, progress))
		guard let subview = subviews.first else {
			return CGSize(width: proposal.width ?? 0, height: 0)
		}
		let measured = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
		return CGSize(
			width: proposal.width ?? measured.width,
			height: Self.resolvedHeight(naturalHeight: measured.height, progress: clamped)
		)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		guard let subview = subviews.first else { return }
		let measured = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
		let originY = Self.resolvedChildOriginY(boundsMaxY: bounds.maxY, naturalHeight: measured.height)
		subview.place(
			at: CGPoint(x: bounds.minX, y: originY),
			anchor: .topLeading,
			proposal: ProposedViewSize(width: bounds.width, height: measured.height)
		)
	}
}

struct ArcCollapsibleDrawer<Content: View>: View {
	let isExpanded: Bool
	let animated: Bool
	@ViewBuilder let content: () -> Content
	@State private var keepsChildrenMounted: Bool
	@State private var unmountGeneration: UInt64 = 0

	init(isExpanded: Bool, animated: Bool, @ViewBuilder content: @escaping () -> Content) {
		self.isExpanded = isExpanded
		self.animated = animated
		self.content = content
		self._keepsChildrenMounted = State(initialValue: isExpanded)
	}

	var body: some View {
		ArcCollapsibleDrawerLayout(progress: isExpanded ? 1.0 : 0.0) {
			if isExpanded || keepsChildrenMounted {
				VStack(spacing: 0) {
					content()
				}
			}
		}
		.clipped()
		.allowsHitTesting(isExpanded)
		.accessibilityHidden(!isExpanded)
		.animation(animated ? ArcCollapsibleDrawerLayout.springAnimation() : nil, value: isExpanded)
		.onValueChange(of: isExpanded) { expanded in
			unmountGeneration &+= 1
			if expanded {
				keepsChildrenMounted = true
			} else if !animated {
				keepsChildrenMounted = false
			} else {
				let gen = unmountGeneration
				let delay = ArcCollapsibleDrawerLayout.springDuration + 0.06
				DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
					guard unmountGeneration == gen, !isExpanded else { return }
					keepsChildrenMounted = false
				}
			}
		}
	}
}

struct SidebarTabListView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var showingEmptyMenuIconPicker = false
	@State private var emptyMenuDraftIcon = ""

	static func resolvedItemLayout(
		for itemID: UUID,
		in model: SidebarViewModel,
		sidebarWidth: CGFloat
	) -> SidebarResolvedItemLayout? {
		let outerPadding = SidebarAppearance.outerHorizontalPadding
		let rowWidth = max(1, sidebarWidth - outerPadding * 2)
		let spacing = SidebarAppearance.rowSpacing
		let halfSpacing = spacing / 2
		var cursorY: CGFloat = 0

		func traverse(_ entries: [SidebarListEntry]) -> SidebarResolvedItemLayout? {
			for entry in entries {
				switch entry {
				case .single(let node):
					if node.kind == .folder {
						let pillRect = CGRect(
							x: outerPadding,
							y: cursorY + halfSpacing,
							width: rowWidth,
							height: SidebarAppearance.rowHeight
						)
						if node.id == itemID {
							return SidebarResolvedItemLayout(
								rectInTabListContent: pillRect,
								style: .folderPill,
								cornerRadius: SidebarAppearance.rowRadius,
								depth: node.depth
							)
						}
						cursorY += SidebarAppearance.rowHeight + spacing
						if !node.isCollapsed,
						   let found = traverse(SidebarListEntry.group(node.children)) {
							return found
						}
					} else {
						let isHighlightedActive = model.snapshot.activeItemID == node.id
							&& model.snapshot.commandBarFocusTarget != .newTab
						let showsDeveloperModeChrome = isHighlightedActive && model.snapshot.isDeveloperModeEnabled
						let itemURLString = node.urlString ?? node.anchorURL ?? ""
						let devSubtitle = showsDeveloperModeChrome
							? SidebarTabRowView.developerModeDomainSubtitle(for: itemURLString)
							: nil
						let height = SidebarTabRowView.resolvedRowHeight(
							showsDeveloperModeChrome: showsDeveloperModeChrome,
							developerModeSubtitle: devSubtitle
						)
						let pillRect = CGRect(
							x: outerPadding,
							y: cursorY + halfSpacing,
							width: rowWidth,
							height: height
						)
						if node.id == itemID {
							return SidebarResolvedItemLayout(
								rectInTabListContent: pillRect,
								style: .tabPill,
								cornerRadius: SidebarAppearance.rowRadius,
								depth: node.depth
							)
						}
						cursorY += height + spacing
					}
				case .split(_, let nodes):
					let count = max(1, nodes.count)
					let containerHeight = SidebarAppearance.rowHeight
					if let slotIndex = nodes.firstIndex(where: { $0.id == itemID }) {
						let innerWidth = max(1, rowWidth - 4 - CGFloat(max(0, count - 1)))
						let segmentWidth = innerWidth / CGFloat(count)
						let segmentHeight = max(1, containerHeight - 4)
						let segmentX = outerPadding + 2 + CGFloat(slotIndex) * (segmentWidth + 1)
						let segmentY = cursorY + halfSpacing + 2
						return SidebarResolvedItemLayout(
							rectInTabListContent: CGRect(
								x: segmentX,
								y: segmentY,
								width: segmentWidth,
								height: segmentHeight
							),
							style: .splitHalf,
							cornerRadius: max(6, SidebarAppearance.rowRadius - 2),
							depth: 0
						)
					}
					cursorY += containerHeight + spacing
				}
			}
			return nil
		}

		if !model.snapshot.isPinnedSectionCollapsed && !model.snapshot.pinnedNodes.isEmpty {
			if let found = traverse(SidebarListEntry.group(model.snapshot.pinnedNodes)) {
				return found
			}
		}

		if SidebarViewModel.shouldShowDivider(
			pinnedNodes: model.snapshot.pinnedNodes,
			todayNodes: model.snapshot.todayNodes,
			hasActiveDrag: false
		) {
			cursorY += SidebarSectionDividerRow.rowHeight + spacing
		}

		cursorY += SidebarAppearance.rowHeight + spacing

		if let found = traverse(SidebarListEntry.group(model.todayNodes)) {
			return found
		}

		return nil
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var allowsListAnimation: Bool {
		!reduceMotion
			&& !model.isFrozenSnapshot
			&& !model.isSpaceSlideActive
			&& model.snapshot.animated
	}

	static let listSpringDuration: TimeInterval = 0.18
	static let listRowInsertionFadeDuration: TimeInterval = 0.14
	static let listRowRemovalFadeDuration: TimeInterval = 0.09

	static func listSpringAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: listSpringDuration, bounce: 0.0)
		}
		return .spring(response: listSpringDuration, dampingFraction: 1.0)
	}

	static func listRowTransition(animated: Bool) -> AnyTransition {
		guard animated else { return .identity }
		return .asymmetric(
			insertion: .opacity.animation(.easeOut(duration: listRowInsertionFadeDuration)),
			removal: .opacity.animation(.easeOut(duration: listRowRemovalFadeDuration))
		)
	}

	static func splitPreviewSpringAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: 0.22, bounce: 0.0)
		}
		return .spring(response: 0.22, dampingFraction: 1.0)
	}

	var body: some View {
		GeometryReader { geometry in
			let rowWidth = max(1, geometry.size.width - SidebarAppearance.outerHorizontalPadding * 2)
			if model.isFrozenSnapshot {
				tabListContent(rowWidth: rowWidth, viewportHeight: geometry.size.height)
					.offset(y: -model.tabListScrollOffsetY)
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
					.clipped()
			} else {
				ScrollViewReader { scrollProxy in
					ScrollView(.vertical) {
						tabListContent(rowWidth: rowWidth, viewportHeight: geometry.size.height)
							.arcOverlayScrollbars(isDark: colors.isDark, subtleSidebarScroller: true)
							.background(
								GeometryReader { contentProxy in
									Color.clear.preference(
										key: SidebarTabListContentOriginPreferenceKey.self,
										value: contentProxy.frame(in: .named("sidebar-tab-list-scroll")).minY
									)
								}
							)
							.animation(
								allowsListAnimation ? Self.listSpringAnimation() : nil,
								value: model.cachedStructuralNodeIDs
							)
					}
					.coordinateSpace(name: "sidebar-tab-list-scroll")
					.focusable(false)
					.onValueChange(of: model.revealActiveTabRequestToken) { _ in
						guard let activeID = model.snapshot.activeItemID else { return }
						if allowsListAnimation {
							withAnimation(Self.listSpringAnimation()) {
								scrollProxy.scrollTo(activeID, anchor: .center)
							}
						} else {
							scrollProxy.scrollTo(activeID, anchor: .center)
						}
					}
				}
			}
		}
	}

	@ViewBuilder
	private func tabListContent(rowWidth: CGFloat, viewportHeight: CGFloat) -> some View {
		let resolvedTheme = activeTheme
		let resolvedColors = colors
		let insertionStrokeColor = Color(
			nsColor: SidebarInsertionMarker.resolvedStrokeNSColor(
				colors: resolvedColors,
				theme: resolvedTheme,
				effectiveAppearance: NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
			) ?? resolvedColors.text
		)
		let allowsAnimation = allowsListAnimation
		let rowContext = SidebarRowRenderContext(
			theme: resolvedTheme,
			colors: resolvedColors,
			insertionStrokeColor: insertionStrokeColor,
			activeItemID: model.snapshot.activeItemID,
			commandBarFocusTarget: model.snapshot.commandBarFocusTarget,
			dropTarget: model.dropTarget,
			draggedItemID: model.hasActiveDrag ? model.draggedItemID : nil,
			landingHiddenItemID: model.landingHiddenItemID,
			hoveredPreviewFolderID: model.hoveredFolderPreview?.folderID,
			pendingRenameItemID: model.pendingRenameItemID,
			popoverDismissToken: model.popoverDismissToken,
			isDeveloperModeEnabled: model.snapshot.isDeveloperModeEnabled,
			isFrozenSnapshot: model.isFrozenSnapshot,
			isSpaceSlideActive: model.isSpaceSlideActive,
			hasActiveDrag: model.hasActiveDrag,
			allowsDrawerAnimation: allowsAnimation
		)
		VStack(spacing: 0) {
			if !model.cachedPinnedListEntries.isEmpty || rowContext.hasActiveDrag {
				ArcCollapsibleDrawer(
					isExpanded: !model.snapshot.isPinnedSectionCollapsed,
					animated: allowsAnimation
				) {
					ForEach(model.cachedPinnedListEntries) { entry in
						SidebarListEntryView(
							entry: entry,
							model: model,
							rowWidth: rowWidth,
							context: rowContext
						)
					}
				}
				.transition(Self.listRowTransition(animated: allowsAnimation))
			}

			if SidebarViewModel.shouldShowDivider(
				pinnedNodes: model.snapshot.pinnedNodes,
				todayNodes: model.snapshot.todayNodes,
				hasActiveDrag: rowContext.hasActiveDrag
			) {
				SidebarSectionDividerRow(
					model: model,
					colors: resolvedColors,
					theme: resolvedTheme,
					strokeColorOverride: insertionStrokeColor,
					hasActiveDragOverride: rowContext.hasActiveDrag
				)
				.transition(Self.listRowTransition(animated: allowsAnimation))
			}

			SidebarNewTabRowView(
				model: model,
				colors: resolvedColors,
				isCommandBarFocused: rowContext.commandBarFocusTarget == .newTab,
				hasActiveDrag: rowContext.hasActiveDrag,
				allowsAnimation: !rowContext.isFrozenSnapshot && !rowContext.isSpaceSlideActive
			)

			ForEach(model.cachedTodayListEntries) { entry in
				SidebarListEntryView(
					entry: entry,
					model: model,
					rowWidth: rowWidth,
					context: rowContext
				)
			}

			Color.clear
				.frame(height: max(40, viewportHeight - estimatedRowsHeight))
				.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
				.contentShape(Rectangle())
				.contextMenu {
					if let space = model.snapshot.activeSpace {
						SidebarSpaceMenuContent(
							spaceID: space.id,
							spaceName: space.name,
							currentProfileID: space.profileID,
							profiles: model.snapshot.profiles,
							exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
							canDeleteSpace: model.snapshot.spaces.count > 1,
							isSpaceHeaderHidden: model.isSpaceHeaderHidden(space.id),
							actions: SidebarSpaceMenuActions(
								onChangeIcon: {
									emptyMenuDraftIcon = space.iconName
									showingEmptyMenuIconPicker = true
								},
								onRename: { model.requestRenameSpace(space.id) },
								onEditTheme: { model.requestEditActiveSpaceTheme() },
								onSelectProfile: { profileID in model.reassignSpaceProfile(space.id, to: profileID) },
								onNewProfile: { model.requestCreateProfile(assigningToSpaceID: space.id) },
								onNewFolder: { model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil) },
								onExportIntoSpace: { targetID in model.exportSpaceIntoFolder(space.id, targetSpaceID: targetID) },
								onManageSpaces: { model.openLibrary(tab: .spaces) },
								onToggleSpaceHeaderHidden: { model.toggleSpaceHeaderHidden(space.id) },
								onDeleteSpace: { model.deleteSpace(space.id) }
							)
						)
					}
				}
				.popover(isPresented: $showingEmptyMenuIconPicker, arrowEdge: .trailing) {
					if let space = model.snapshot.activeSpace {
						SidebarIconPickerPopover(
							selectedIcon: $emptyMenuDraftIcon,
							showsReset: !emptyMenuDraftIcon.isEmpty,
							theme: activeTheme,
							onSelect: { symbol in
								showingEmptyMenuIconPicker = false
								model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
							},
							onReset: {
								showingEmptyMenuIconPicker = false
								model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
							}
						)
						.sidebarPopoverAppearance(for: activeTheme)
					}
				}
				.modifier(
					ConditionalSidebarDropModifier(enabled: rowContext.hasActiveDrag) {
						SidebarSectionEndDropDelegate(
							model: model,
							target: .endOfSection(.today, parentFolderID: nil)
						)
					}
				)
				.overlay(
					Group {
						if rowContext.dropTarget == .end
							|| rowContext.dropTarget == .endOfSection(.today, parentFolderID: nil) {
							SidebarInsertionMarker(
								visible: true,
								colors: resolvedColors,
								theme: resolvedTheme,
								strokeColorOverride: insertionStrokeColor
							)
							.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
							.offset(y: -3.25)
						}
					},
					alignment: .top
				)
		}
	}

	private var estimatedRowsHeight: CGFloat {
		let count = model.visiblePinnedNodes.count + model.visibleTodayNodes.count + 2
		return CGFloat(count) * (SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing)
	}
}

enum SidebarListEntry: Identifiable {
	case single(SidebarTreeNode)
	case split(groupID: UUID, nodes: [SidebarTreeNode])

	var id: String {
		switch self {
		case .single(let node):
			return "item-\(node.id.uuidString)"
		case .split(let groupID, _):
			return "split-\(groupID.uuidString)"
		}
	}

	static func group(_ nodes: [SidebarTreeNode]) -> [SidebarListEntry] {
		var byGroupID: [UUID: [SidebarTreeNode]] = [:]
		for node in nodes where node.kind == .tab {
			if let gid = node.splitGroupID {
				byGroupID[gid, default: []].append(node)
			}
		}

		var emittedGroups: Set<UUID> = []
		var entries: [SidebarListEntry] = []
		for node in nodes {
			if node.kind == .tab,
			   let gid = node.splitGroupID,
			   let members = byGroupID[gid],
			   members.count >= 2 {
				guard emittedGroups.insert(gid).inserted else { continue }
				let sorted = members.sorted { lhs, rhs in
					let lo = lhs.splitOrder ?? Int.max
					let ro = rhs.splitOrder ?? Int.max
					if lo != ro { return lo < ro }
					return lhs.id.uuidString < rhs.id.uuidString
				}
				entries.append(.split(groupID: gid, nodes: sorted))
			} else {
				entries.append(.single(node))
			}
		}
		return entries
	}
}

struct SidebarRowRenderContext {
	let theme: SpaceTheme
	let colors: BrowserColors
	let insertionStrokeColor: Color
	let activeItemID: UUID?
	let commandBarFocusTarget: CommandBarFocusTarget
	let dropTarget: SidebarDropTarget?
	let draggedItemID: UUID?
	let landingHiddenItemID: UUID?
	let hoveredPreviewFolderID: UUID?
	let pendingRenameItemID: UUID?
	let popoverDismissToken: Int
	let isDeveloperModeEnabled: Bool
	let isFrozenSnapshot: Bool
	let isSpaceSlideActive: Bool
	let hasActiveDrag: Bool
	let allowsDrawerAnimation: Bool

	func isDragged(_ itemID: UUID) -> Bool {
		hasActiveDrag && draggedItemID == itemID
	}

	func isHiddenForLanding(_ itemID: UUID) -> Bool {
		!isFrozenSnapshot && landingHiddenItemID == itemID
	}
}

private struct SidebarListEntryView: View {
	let entry: SidebarListEntry
	let model: SidebarViewModel
	let rowWidth: CGFloat
	let context: SidebarRowRenderContext

	var body: some View {
		switch entry {
		case .single(let node):
			SidebarTreeNodeView(
				node: node,
				model: model,
				rowWidth: rowWidth,
				context: context
			)
			.id(node.id)
			.transition(SidebarTabListView.listRowTransition(animated: context.allowsDrawerAnimation))
		case .split(let groupID, let nodes):
			SidebarSplitGroupRowView(
				groupID: groupID,
				nodes: nodes,
				model: model,
				rowWidth: rowWidth,
				context: context
			)
			.transition(SidebarTabListView.listRowTransition(animated: context.allowsDrawerAnimation))
		}
	}
}

private struct SidebarTreeNodeView: View {
	let node: SidebarTreeNode
	let model: SidebarViewModel
	let rowWidth: CGFloat
	let context: SidebarRowRenderContext

	var body: some View {
		if node.kind == .folder {
			let isDragged = context.isDragged(node.id)
			SidebarFolderRowView(
				node: node,
				model: model,
				theme: context.theme,
				colors: context.colors,
				dropTarget: context.dropTarget,
				isDraggedSource: isDragged,
				isHiddenForLanding: context.isHiddenForLanding(node.id),
				isPreviewing: context.hoveredPreviewFolderID == node.id,
				isPendingRename: context.pendingRenameItemID == node.id,
				popoverDismissToken: context.popoverDismissToken,
				insertionStrokeColor: context.insertionStrokeColor,
				hasActiveDrag: context.hasActiveDrag,
				allowsAnimation: !context.isFrozenSnapshot && !context.isSpaceSlideActive
			)
			if !node.children.isEmpty {
				ArcCollapsibleDrawer(
					isExpanded: !node.isCollapsed,
					animated: context.allowsDrawerAnimation
				) {
					ForEach(SidebarListEntry.group(node.children)) { childEntry in
						SidebarListEntryView(
							entry: childEntry,
							model: model,
							rowWidth: rowWidth,
							context: context
						)
						.opacity(isDragged ? 0.42 : 1.0)
					}
				}
			}
		} else {
			SidebarTabRowView(
				node: node,
				model: model,
				rowWidth: rowWidth,
				context: context
			)
		}
	}
}

private enum TabRowPopover: String, Identifiable {
	case icon

	var id: String { rawValue }
}

struct SidebarTabRowView: View {
	enum FaviconClickAction: Equatable {
		case resetToAnchor
		case selectTab
		case beginInlineRename
		case none
	}

	let node: SidebarTreeNode
	let model: SidebarViewModel
	let rowWidth: CGFloat
	private let context: SidebarRowRenderContext?
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var faviconHovered = false
	@State private var trailingButtonHovered = false
	@State private var isRenaming = false
	@State private var draftTitle = ""
	@State private var activePopover: TabRowPopover?
	@State private var draftIcon = ""

	init(node: SidebarTreeNode, model: SidebarViewModel, rowWidth: CGFloat = 220, context: SidebarRowRenderContext? = nil) {
		self.node = node
		self.model = model
		self.rowWidth = rowWidth
		self.context = context
	}

	private var activeTheme: SpaceTheme {
		context?.theme ?? model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		context?.colors ?? SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var active: Bool {
		(context?.activeItemID ?? model.snapshot.activeItemID) == node.id
	}

	private var isDraggedSource: Bool {
		context?.isDragged(node.id) ?? model.isItemDragged(node.id)
	}

	private var isHiddenForLanding: Bool {
		context?.isHiddenForLanding(node.id) ?? model.isItemHiddenForDragLanding(node.id)
	}

	private var effectiveCommandBarFocusTarget: CommandBarFocusTarget {
		context?.commandBarFocusTarget ?? model.snapshot.commandBarFocusTarget
	}

	private var effectiveDropTarget: SidebarDropTarget? {
		context != nil ? context!.dropTarget : model.dropTarget
	}

	private var effectiveHasActiveDrag: Bool {
		context?.hasActiveDrag ?? model.hasActiveDrag
	}

	private var effectiveIsDeveloperModeEnabled: Bool {
		context?.isDeveloperModeEnabled ?? model.snapshot.isDeveloperModeEnabled
	}

	private var effectiveIsFrozenSnapshot: Bool {
		context?.isFrozenSnapshot ?? model.isFrozenSnapshot
	}

	private var effectiveIsSpaceSlideActive: Bool {
		context?.isSpaceSlideActive ?? model.isSpaceSlideActive
	}

	private var effectivePopoverDismissToken: Int {
		context?.popoverDismissToken ?? model.popoverDismissToken
	}

	private var isHighlightedActive: Bool {
		!isDraggedSource && active && effectiveCommandBarFocusTarget != .newTab
	}

	private var fill: NSColor {
		if isDraggedSource {
			return colors.isDark
				? NSColor(white: 1.0, alpha: 0.05)
				: NSColor(white: 0.0, alpha: 0.04)
		}
		let effectiveHovered = hovered && !effectiveHasActiveDrag
		if isHighlightedActive {
			return effectiveHovered ? colors.activeTabHoverFill : colors.activeTabFill
		}
		return effectiveHovered ? colors.hover : .clear
	}

	private var isSplitDropTarget: Bool {
		effectiveDropTarget == .splitWith(node.id)
	}

	private var allowsSplitPreviewAnimation: Bool {
		!reduceMotion && !effectiveIsFrozenSnapshot && !effectiveIsSpaceSlideActive && effectiveHasActiveDrag
	}

	private var allowsRowTransition: Bool {
		!reduceMotion && !effectiveIsFrozenSnapshot && !effectiveIsSpaceSlideActive
	}

	private var isPinned: Bool {
		node.section == .pinned
	}

	static let developerModeRowHeight: CGFloat = 44

	static func developerModeDomainSubtitle(for rawURL: String?) -> String? {
		guard let rawURL else { return nil }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank" else { return nil }
		guard let components = URLComponents(string: trimmed) else { return nil }
		if let host = components.host?.lowercased(), !host.isEmpty {
			let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			if let port = components.port, port != 80, port != 443 {
				return "\(cleanHost):\(port)"
			}
			return cleanHost
		}
		if let scheme = components.scheme?.lowercased(), scheme == "file" {
			let filename = (components.path as NSString).lastPathComponent
			return filename.isEmpty ? "Local File" : filename
		}
		return nil
	}

	static func resolvedRowHeight(
		showsDeveloperModeChrome: Bool,
		developerModeSubtitle: String?
	) -> CGFloat {
		if showsDeveloperModeChrome && developerModeSubtitle != nil {
			return developerModeRowHeight
		}
		return SidebarAppearance.rowHeight
	}

	private var showsDeveloperModeChrome: Bool {
		isHighlightedActive && effectiveIsDeveloperModeEnabled && !isSplitDropTarget
	}

	private var developerModeSubtitle: String? {
		guard showsDeveloperModeChrome && !isRenaming else { return nil }
		return Self.developerModeDomainSubtitle(for: itemURLString)
	}

	private var rowHeight: CGFloat {
		Self.resolvedRowHeight(
			showsDeveloperModeChrome: showsDeveloperModeChrome,
			developerModeSubtitle: developerModeSubtitle
		)
	}

	static func shouldShowTrailingActionButton(
		isHovered: Bool,
		isRenaming: Bool,
		isSplitDropTarget: Bool,
		isDraggedSource: Bool = false
	) -> Bool {
		isHovered && !isRenaming && !isSplitDropTarget && !isDraggedSource
	}

	static func shouldBeginInlineRename(
		for section: SidebarSection,
		clickCount: Int,
		isRenaming: Bool
	) -> Bool {
		!isRenaming && (section == .pinned || section == .today) && clickCount >= 2
	}

	static func faviconClickAction(
		for section: SidebarSection,
		clickCount: Int,
		isRenaming: Bool,
		hasAnchorURL: Bool,
		isAwayFromAnchor: Bool = true
	) -> FaviconClickAction {
		guard !isRenaming else { return .none }
		if section == .pinned && hasAnchorURL && isAwayFromAnchor {
			return .resetToAnchor
		}
		if shouldBeginInlineRename(for: section, clickCount: clickCount, isRenaming: isRenaming) {
			return .beginInlineRename
		}
		return .selectTab
	}

	private var hasPinnedAnchorURL: Bool {
		guard let anchor = node.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines) else {
			return false
		}
		return !anchor.isEmpty
	}

	private var showsTrailingActionButton: Bool {
		Self.shouldShowTrailingActionButton(
			isHovered: hovered && !effectiveHasActiveDrag,
			isRenaming: isRenaming,
			isSplitDropTarget: isSplitDropTarget,
			isDraggedSource: isDraggedSource
		)
	}

	private var itemURLString: String {
		node.urlString ?? node.anchorURL ?? ""
	}

	private var isResettableFaviconHovered: Bool {
		isPinned && hasPinnedAnchorURL && node.isAwayFromAnchor && faviconHovered && !isRenaming && !effectiveHasActiveDrag
	}

	var body: some View {
		HStack(spacing: 0) {
			HStack(spacing: isSplitDropTarget ? 5 : 9) {
				Group {
					if isResettableFaviconHovered {
						Image(systemName: "arrow.counterclockwise")
							.font(.system(size: 12, weight: .semibold))
							.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text))
							.frame(width: 16, height: 16)
					} else if let customIcon = node.iconName, !customIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: customIcon,
							size: 13.5,
							weight: .medium,
							color: Color(nsColor: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
						)
						.frame(width: 16, height: 16)
					} else {
						SidebarFavicon(image: node.favicon, fallback: "globe", tint: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
					}
				}
				.frame(width: 16, height: 16)
				.background(
					RoundedRectangle(cornerRadius: 5, style: .continuous)
						.fill(
							isResettableFaviconHovered
								? Color(nsColor: colors.closeHover)
								: .clear
						)
						.padding(-3)
						.arcHoverTransition(value: isResettableFaviconHovered)
				)
				.contentShape(Rectangle())
				.onHover { inside in
					faviconHovered = inside
				}
				.arcPillTooltip(
					ArcTooltipContent(title: "Back to Pinned URL"),
					isHovered: isResettableFaviconHovered,
					enabled: isResettableFaviconHovered,
					placement: .below
				)
				.onTapGesture {
					let clickCount = NSApp.currentEvent?.clickCount ?? 1
					switch Self.faviconClickAction(
						for: node.section,
						clickCount: clickCount,
						isRenaming: isRenaming,
						hasAnchorURL: hasPinnedAnchorURL,
						isAwayFromAnchor: node.isAwayFromAnchor
					) {
					case .resetToAnchor:
						model.resetToAnchor(node.id)
					case .beginInlineRename:
						beginRename()
					case .selectTab:
						model.selectItem(id: node.id)
					case .none:
						break
					}
				}

				if isRenaming {
					SidebarInlineRenameTextField(
						text: $draftTitle,
						placeholder: "Tab Title",
						font: .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: isHighlightedActive ? .medium : .regular),
						textColor: isHighlightedActive ? colors.activeTabText : colors.tabTitleText,
						selectionFillColor: colors.commandSelectionColor(for: activeTheme),
						selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
						onCommit: { commitRename() },
						onCancel: { cancelRename() }
					)
					.frame(height: 20)
				} else {
					VStack(alignment: .leading, spacing: 1) {
						Text(node.title.isEmpty ? "New Tab" : node.title)
							.font(.system(
								size: isSplitDropTarget ? SidebarAppearance.splitTabTitleFontSize : SidebarAppearance.tabTitleFontSize,
								weight: isHighlightedActive ? .medium : .regular
							))
							.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.tabTitleText))
							.lineLimit(1)
							.truncationMode(.tail)

						if let subtitle = developerModeSubtitle {
							Text(subtitle)
								.font(.system(size: 11, weight: .regular))
								.foregroundColor(Color(nsColor: colors.activeTabSecondaryText).opacity(0.76))
								.lineLimit(1)
								.truncationMode(.tail)
								.transition(.opacity)
						}
					}
				}

				Spacer(minLength: 0)

				if (node.isAudible || node.isMuted) && !isRenaming && !isSplitDropTarget {
					SidebarIconButton(
						symbol: node.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
						label: node.isMuted ? "Unmute Tab" : "Mute Tab",
						foreground: isHighlightedActive ? colors.activeTabSecondaryText : (node.isMuted ? colors.mutedText : colors.secondaryText),
						hoverFill: colors.closeHover,
						symbolSize: 10.5
					) {
						model.toggleMute(node.id)
					}
					.background(SidebarNoDragRegion())
				}
			}
			.opacity(isDraggedSource ? 0.30 : 1.0)
			.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isDraggedSource)
			.padding(.leading, isSplitDropTarget ? 7 : (SidebarAppearance.tabRowLeadingInset + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth))
			.padding(.trailing, isSplitDropTarget ? 7 : (showsTrailingActionButton ? 6 : 12))
			.frame(maxWidth: .infinity)
			.frame(height: isSplitDropTarget ? rowHeight - 4 : rowHeight)
			.background(
				RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2))
					.fill(Color(nsColor: isSplitDropTarget && isHighlightedActive ? colors.activeTabFill : .clear))
			)
			.contentShape(Rectangle())
			.onTapGesture {
				guard !isRenaming else { return }
				let clickCount = NSApp.currentEvent?.clickCount ?? 1
				if Self.shouldBeginInlineRename(for: node.section, clickCount: clickCount, isRenaming: isRenaming) {
					beginRename()
				} else {
					model.selectItem(id: node.id)
				}
			}
			.accessibilityAddTraits(active ? .isSelected : [])

			if isSplitDropTarget, effectiveHasActiveDrag {
				Rectangle()
					.fill(Color(nsColor: colors.border).opacity(0.50))
					.frame(width: 1, height: 18)
					.padding(.horizontal, 1)

				SidebarSplitPreviewSegmentView(colors: colors)
					.frame(height: rowHeight - 4)
					.transition(.opacity)
			}

			if showsTrailingActionButton {
				Group {
					if isPinned {
						if node.isLive {
							SidebarIconButton(
								symbol: "minus",
								label: "Close and Keep Pinned",
								foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
								hoverFill: colors.closeHover,
								symbolSize: 11,
								arcTooltip: ArcTooltipContent.action("Close and Keep Pinned", commandID: "closeTab"),
								onHoverChanged: { trailingButtonHovered = $0 }
							) {
								model.closeItem(id: node.id)
							}
							.padding(.trailing, 6)
						} else {
							SidebarIconButton(
								symbol: "xmark",
								label: "Remove Pin",
								foreground: colors.closeIcon,
								hoverFill: colors.closeHover,
								symbolSize: 11,
								arcTooltip: ArcTooltipContent.action("Remove pin"),
								onHoverChanged: { trailingButtonHovered = $0 }
							) {
								model.removePinnedItem(node.id)
							}
							.padding(.trailing, 6)
						}
					} else {
						SidebarIconButton(
							symbol: "xmark",
							label: "Archive Tab",
							foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
							hoverFill: colors.closeHover,
							symbolSize: 11,
							arcTooltip: ArcTooltipContent.action("Archive this tab", commandID: "closeTab"),
							onHoverChanged: { trailingButtonHovered = $0 }
						) {
							model.closeItem(id: node.id)
						}
						.padding(.trailing, 6)
					}
				}
				.background(SidebarNoDragRegion())
			}
		}
		.padding(isSplitDropTarget ? 2 : 0)
		.frame(height: rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(
					isSplitDropTarget
						? SidebarAppearance.splitDropContainerFill(colors: colors)
						: Color(nsColor: fill)
				)
				.animation(nil, value: isHighlightedActive)
				.animation(
					allowsRowTransition ? .easeInOut(duration: 0.12) : nil,
					value: (hovered ? 1 : 0) | (isDraggedSource ? 2 : 0)
				)
		)
		.overlay(
			Group {
				if isSplitDropTarget {
					RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
						.strokeBorder(
							SidebarAppearance.splitDropContainerBorder(colors: colors),
							lineWidth: 0.75
						)
				} else if showsDeveloperModeChrome {
					DeveloperModeCautionBorderView(cornerRadius: SidebarAppearance.rowRadius)
						.transition(.opacity)
				}
			}
		)
		.background(
			SidebarMiddleClickTarget(
				itemID: node.id,
				supportsMiddleClick: true,
				isDraggable: !isRenaming,
				isLiveSidebarItem: !effectiveIsFrozenSnapshot
			) {
				if !isRenaming {
					model.middleClickItem(id: node.id)
				}
			}
		)
		.modifier(
			OptionalRowShadowModifier(
				enabled: isHighlightedActive && !isSplitDropTarget,
				color: Color.black.opacity(colors.isDark ? 0.24 : 0.08),
				radius: 4,
				y: 1
			)
		)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onHover { inside in
			hovered = inside
			if !inside {
				trailingButtonHovered = false
				faviconHovered = false
			}
		}
		.modifier(
			ConditionalTabRowTooltipModifier(
				contentData: ArcTooltipContent.tabRow(title: node.title),
				active: hovered && !trailingButtonHovered && !isResettableFaviconHovered && !isRenaming && !effectiveHasActiveDrag && !isSplitDropTarget && !isDraggedSource
			)
		)
		.animation(allowsRowTransition ? .easeInOut(duration: 0.16) : nil, value: showsDeveloperModeChrome)
		.animation(allowsSplitPreviewAnimation ? SidebarTabListView.splitPreviewSpringAnimation() : nil, value: isSplitDropTarget)
		.opacity(isHiddenForLanding ? 0 : 1)
		.animation(nil, value: isHiddenForLanding)
		.modifier(SidebarAtomicRowGeometryModifier())
		.popover(item: $activePopover, arrowEdge: .trailing) { popover in
			Group {
				switch popover {
				case .icon:
					SidebarIconPickerPopover(
						selectedIcon: $draftIcon,
						showsReset: !draftIcon.isEmpty,
						theme: activeTheme,
						onSelect: { symbol in
							activePopover = nil
							model.updateItemIcon(node.id, iconName: symbol)
						},
						onReset: {
							activePopover = nil
							model.updateItemIcon(node.id, iconName: nil)
						}
					)
				}
			}
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.contextMenu {
			SidebarTabContextMenuContent(
				node: node,
				model: model,
				splitGroupID: nil,
				splitPaneCount: 1,
				onChangeIcon: {
					draftIcon = node.iconName ?? ""
					activePopover = .icon
				},
				onRename: {
					beginRename()
				},
				onEditPinnedURL: {
					model.requestEditPinnedURL(node.id)
				}
			)
		}
		.onValueChange(of: effectivePopoverDismissToken) { _ in
			activePopover = nil
		}
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.modifier(
			ConditionalSidebarDropModifier(enabled: effectiveHasActiveDrag) {
				SidebarTabDropDelegate(
					model: model,
					target: node.id,
					rowHeight: rowHeight,
					rowWidth: rowWidth
				)
			}
		)
		.overlay(
			Group {
				if effectiveDropTarget == .before(node.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: context?.insertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: -3.25)
				}
			},
			alignment: .top
		)
		.overlay(
			Group {
				if effectiveDropTarget == .after(node.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: context?.insertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: 3.25)
				}
			},
			alignment: .bottom
		)
	}

	private func beginRename() {
		ArcTooltipController.shared.hideImmediately()
		draftTitle = node.title
		isRenaming = true
	}

	private func commitRename() {
		isRenaming = false
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		model.renameItem(node.id, customTitle: trimmed.isEmpty ? nil : trimmed)
	}

	private func cancelRename() {
		isRenaming = false
	}
}

private struct SidebarSplitGroupRowView: View {
	let groupID: UUID
	let nodes: [SidebarTreeNode]
	let model: SidebarViewModel
	let rowWidth: CGFloat
	let context: SidebarRowRenderContext
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hoveredSegmentID: UUID?
	@State private var activePopover: SplitSegmentPopover?
	@State private var renamingSegmentID: UUID?
	@State private var draftIcon = ""
	@State private var draftTitle = ""

	private var activeTheme: SpaceTheme { context.theme }
	private var colors: BrowserColors { context.colors }

	private var containsHighlightedActive: Bool {
		context.commandBarFocusTarget != .newTab
			&& nodes.contains { $0.id == context.activeItemID && !context.isDragged($0.id) }
	}

	private var showsSplitDivider: Bool {
		containsHighlightedActive || hoveredSegmentID != nil || isSplitDropTarget
	}

	private var splitPreviewSlotIndex: Int? {
		guard let dropTarget = context.dropTarget else { return nil }
		let memberIDs = Set(nodes.map(\.id))
		switch dropTarget {
		case .splitWith(let id) where memberIDs.contains(id):
			return nodes.count
		case .splitAt(let id, let slotIndex) where memberIDs.contains(id):
			return max(0, min(nodes.count, slotIndex))
		default:
			return nil
		}
	}

	private var isSplitDropTarget: Bool {
		splitPreviewSlotIndex != nil
	}

	private var allowsSplitPreviewAnimation: Bool {
		!reduceMotion && !context.isFrozenSnapshot && !context.isSpaceSlideActive && context.hasActiveDrag
	}

	private var allowsRowTransition: Bool {
		!reduceMotion && !context.isFrozenSnapshot && !context.isSpaceSlideActive
	}

	var body: some View {
		HStack(spacing: 0) {
			if let slotIndex = splitPreviewSlotIndex,
			   slotIndex == 0,
			   model.hasActiveDrag {
				SidebarSplitPreviewSegmentView(colors: colors)
					.transition(.opacity)
				Rectangle()
					.fill(Color(nsColor: colors.border).opacity(0.50))
					.frame(width: 1, height: 18)
					.padding(.horizontal, 1)
			}

			ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
				if index > 0 {
					Rectangle()
						.fill(Color(nsColor: colors.border).opacity(showsSplitDivider ? 0.65 : 0.0))
						.frame(width: 1, height: 18)
						.animation(allowsRowTransition ? .easeInOut(duration: 0.12) : nil, value: showsSplitDivider)
				}

				SidebarSplitSegmentView(
					node: node,
					groupID: groupID,
					groupNodes: nodes,
					paneCount: nodes.count + (isSplitDropTarget ? 1 : 0),
					isHovered: hoveredSegmentID == node.id,
					isRenaming: renamingSegmentID == node.id,
					draftTitle: $draftTitle,
					colors: colors,
					model: model,
					context: context,
					onHoverChanged: { inside in
						if inside {
							hoveredSegmentID = node.id
						} else if hoveredSegmentID == node.id {
							hoveredSegmentID = nil
						}
					},
					onRequestIconPopover: { target in
						draftIcon = target.iconName ?? ""
						activePopover = .icon(target.id)
					},
					onRequestRenameInline: { target in
						ArcTooltipController.shared.hideImmediately()
						draftTitle = target.title
						renamingSegmentID = target.id
					},
					onCommitRename: { targetID in
						commitRename(for: targetID)
					},
					onCancelRename: {
						if renamingSegmentID == node.id {
							renamingSegmentID = nil
						}
					},
					onRequestEditURLModal: { target in
						model.requestEditPinnedURL(target.id)
					}
				)

				if let slotIndex = splitPreviewSlotIndex,
				   slotIndex == index + 1,
				   model.hasActiveDrag {
					Rectangle()
						.fill(Color(nsColor: colors.border).opacity(0.50))
						.frame(width: 1, height: 18)
						.padding(.horizontal, 1)
					SidebarSplitPreviewSegmentView(colors: colors)
						.transition(.opacity)
				}
			}
		}
		.padding(2)
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(
					isSplitDropTarget
						? SidebarAppearance.splitDropContainerFill(colors: colors)
						: Color(
							nsColor: containsHighlightedActive
								? colors.hover
								: (hoveredSegmentID != nil ? colors.hover : .clear)
						)
				)
				.animation(nil, value: containsHighlightedActive)
				.animation(allowsRowTransition ? .easeInOut(duration: 0.12) : nil, value: hoveredSegmentID != nil)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(
					isSplitDropTarget
						? SidebarAppearance.splitDropContainerBorder(colors: colors)
						: Color.clear,
					lineWidth: isSplitDropTarget ? 0.75 : 0
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.animation(allowsSplitPreviewAnimation ? SidebarTabListView.splitPreviewSpringAnimation() : nil, value: splitPreviewSlotIndex)
		.modifier(SidebarAtomicRowGeometryModifier())
		.popover(item: $activePopover, arrowEdge: .trailing) { popover in
			Group {
				switch popover {
				case .icon(let targetID):
					SidebarIconPickerPopover(
						selectedIcon: $draftIcon,
						showsReset: !draftIcon.isEmpty,
						theme: activeTheme,
						onSelect: { symbol in
							activePopover = nil
							model.updateItemIcon(targetID, iconName: symbol)
						},
						onReset: {
							activePopover = nil
							model.updateItemIcon(targetID, iconName: nil)
						}
					)
				}
			}
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.onValueChange(of: context.popoverDismissToken) { _ in
			activePopover = nil
			renamingSegmentID = nil
		}
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.modifier(
			ConditionalSidebarDropModifier(enabled: context.hasActiveDrag) {
				SidebarSplitRowDropDelegate(model: model, nodes: nodes, rowWidth: rowWidth)
			}
		)
		.overlay(
			Group {
				if let first = nodes.first, context.dropTarget == .before(first.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: context.insertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: -3.25)
				}
			},
			alignment: .top
		)
		.overlay(
			Group {
				if let last = nodes.last, context.dropTarget == .after(last.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: context.insertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: 3.25)
				}
			},
			alignment: .bottom
		)
	}

	private func commitRename(for targetID: UUID) {
		renamingSegmentID = nil
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		model.renameItem(targetID, customTitle: trimmed.isEmpty ? nil : trimmed)
	}
}

private enum SplitSegmentPopover: Identifiable {
	case icon(UUID)

	var id: String {
		switch self {
		case .icon(let id): return "icon-\(id.uuidString)"
		}
	}
}

private struct SidebarSplitSegmentView: View {
	let node: SidebarTreeNode
	let groupID: UUID
	let groupNodes: [SidebarTreeNode]
	let paneCount: Int
	let isHovered: Bool
	let isRenaming: Bool
	@Binding var draftTitle: String
	let colors: BrowserColors
	let model: SidebarViewModel
	let context: SidebarRowRenderContext
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var faviconHovered = false
	let onHoverChanged: (Bool) -> Void
	let onRequestIconPopover: (SidebarTreeNode) -> Void
	let onRequestRenameInline: (SidebarTreeNode) -> Void
	let onCommitRename: (UUID) -> Void
	let onCancelRename: () -> Void
	let onRequestEditURLModal: (SidebarTreeNode) -> Void

	private var active: Bool {
		context.activeItemID == node.id
	}

	private var isDraggedSource: Bool {
		context.isDragged(node.id)
	}

	private var isHiddenForLanding: Bool {
		context.isHiddenForLanding(node.id)
	}

	private var isHighlightedActive: Bool {
		!isDraggedSource && active && context.commandBarFocusTarget != .newTab
	}

	private var showsDeveloperModeChrome: Bool {
		isHighlightedActive && context.isDeveloperModeEnabled
	}

	private var allowsRowTransition: Bool {
		!reduceMotion && !context.isFrozenSnapshot && !context.isSpaceSlideActive
	}

	private var isPinned: Bool {
		node.section == .pinned
	}

	private var showTitle: Bool {
		paneCount <= 2 || isHighlightedActive || isHovered
	}

	private var segmentFill: NSColor {
		if isDraggedSource {
			return colors.isDark
				? NSColor(white: 1.0, alpha: 0.05)
				: NSColor(white: 0.0, alpha: 0.04)
		}
		return isHighlightedActive ? colors.activeTabFill : (isHovered ? colors.hover : .clear)
	}

	private var hasPinnedAnchor: Bool {
		!(node.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
	}

	private var isResettableFaviconHovered: Bool {
		isPinned && hasPinnedAnchor && node.isAwayFromAnchor && faviconHovered && !isRenaming && !context.hasActiveDrag
	}

	var body: some View {
		HStack(spacing: 5) {
			Group {
				if isResettableFaviconHovered {
					Image(systemName: "arrow.counterclockwise")
						.font(.system(size: 12, weight: .semibold))
						.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text))
						.frame(width: 16, height: 16)
				} else if let customIcon = node.iconName, !customIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: customIcon,
						size: 13.5,
						weight: .medium,
						color: Color(nsColor: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
					)
					.frame(width: 16, height: 16)
				} else {
					SidebarFavicon(image: node.favicon, fallback: "globe", tint: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
				}
			}
			.frame(width: 16, height: 16)
			.background(
				RoundedRectangle(cornerRadius: 4, style: .continuous)
					.fill(isResettableFaviconHovered ? Color(nsColor: colors.closeHover) : .clear)
					.padding(-2)
					.arcHoverTransition(value: isResettableFaviconHovered)
			)
			.contentShape(Rectangle())
			.onHover { faviconHovered = $0 }
			.arcPillTooltip(
				ArcTooltipContent(title: "Back to Pinned URL"),
				isHovered: isResettableFaviconHovered,
				enabled: isResettableFaviconHovered,
				placement: .below
			)
			.onTapGesture {
				guard !isRenaming else { return }
				if isPinned && hasPinnedAnchor && node.isAwayFromAnchor {
					model.resetToAnchor(node.id)
				} else {
					model.selectItem(id: node.id)
				}
			}

			if isRenaming {
				SidebarInlineRenameTextField(
					text: $draftTitle,
					placeholder: "Tab Title",
					font: .systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: isHighlightedActive ? .medium : .regular),
					textColor: isHighlightedActive ? colors.activeTabText : colors.tabTitleText,
					selectionFillColor: colors.commandSelectionColor(for: context.theme),
					selectionTextColor: colors.commandSelectionTextColor(for: context.theme),
					onCommit: { onCommitRename(node.id) },
					onCancel: { onCancelRename() }
				)
				.frame(height: 18)
			} else if showTitle {
				Text(node.title.isEmpty ? "New Tab" : node.title)
					.font(.system(size: SidebarAppearance.splitTabTitleFontSize, weight: isHighlightedActive ? .medium : .regular))
					.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.tabTitleText))
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)

			if isHovered && !isRenaming && !isDraggedSource && !context.hasActiveDrag {
				let isOptionHeld = NSEvent.modifierFlags.contains(.option)
				SidebarIconButton(
					symbol: (isPinned && node.isLive && !isOptionHeld) ? "minus" : "xmark",
					label: isOptionHeld ? "Remove from Split" : (isPinned ? (node.isLive ? "Close and Keep Pinned" : "Remove from Split") : "Close Tab"),
					foreground: isHighlightedActive ? colors.activeTabSecondaryText : colors.closeIcon,
					hoverFill: colors.closeHover,
					symbolSize: 10,
					arcTooltip: isPinned && node.isLive && !isOptionHeld
						? ArcTooltipContent.action("Close and Keep Pinned", commandID: "closeTab")
						: nil
				) {
					if NSEvent.modifierFlags.contains(.option) || (isPinned && !node.isLive) {
						model.removeFromSplit(node.id)
					} else {
						model.closeItem(id: node.id)
					}
				}
				.background(SidebarNoDragRegion())
			}
		}
		.opacity(isDraggedSource ? 0.30 : 1.0)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isDraggedSource)
		.padding(.horizontal, 7)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(
			RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2))
				.fill(Color(nsColor: segmentFill))
				.animation(nil, value: isHighlightedActive)
				.animation(allowsRowTransition ? .easeInOut(duration: 0.12) : nil, value: isHovered)
		)
		.overlay(
			Group {
				if showsDeveloperModeChrome {
					DeveloperModeCautionBorderView(cornerRadius: max(6, SidebarAppearance.rowRadius - 2))
				}
			}
		)
		.modifier(
			OptionalRowShadowModifier(
				enabled: isHighlightedActive,
				color: Color.black.opacity(colors.isDark ? 0.24 : 0.08),
				radius: 3,
				y: 1
			)
		)
		.background(
			SidebarMiddleClickTarget(
				itemID: node.id,
				supportsMiddleClick: true,
				isDraggable: !isRenaming,
				isLiveSidebarItem: !context.isFrozenSnapshot
			) {
				if !isRenaming {
					model.middleClickItem(id: node.id)
				}
			}
		)
		.opacity(isHiddenForLanding ? 0 : 1)
		.animation(nil, value: isHiddenForLanding)
		.contentShape(RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2)))
		.onTapGesture {
			guard !isRenaming else { return }
			let clickCount = NSApp.currentEvent?.clickCount ?? 1
			if SidebarTabRowView.shouldBeginInlineRename(for: node.section, clickCount: clickCount, isRenaming: isRenaming) {
				onRequestRenameInline(node)
			} else {
				model.selectItem(id: node.id)
			}
		}
		.onHover { inside in
			if !inside {
				faviconHovered = false
			}
			onHoverChanged(inside)
		}
		.accessibilityAddTraits(active ? .isSelected : [])
		.contextMenu {
			SidebarSplitGroupContextMenuContent(
				groupID: groupID,
				groupNodes: groupNodes,
				clickedNode: node,
				model: model,
				onChangeIcon: { target in
					onRequestIconPopover(target)
				},
				onRename: { target in
					onRequestRenameInline(target)
				},
				onEditPinnedURL: { target in
					onRequestEditURLModal(target)
				}
			)
		}
	}
}

private struct SidebarSplitRowDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let nodes: [SidebarTreeNode]
	let rowWidth: CGFloat

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { _ = updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget(info) else { return DropProposal(operation: .cancel) }
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		let memberIDs = Set(nodes.map(\.id))
		model.clearDropTargetIfMatches { target in
			switch target {
			case .before(let id), .after(let id), .splitWith(let id), .splitAt(let id, _):
				return memberIDs.contains(id)
			default:
				return false
			}
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		let target = resolvedTarget(info)
		return model.acceptInProcessDrop(info: info, target: target)
	}

	@discardableResult
	private func updateTarget(_ info: DropInfo) -> Bool {
		let resolved = resolvedTarget(info)
		model.setDropTarget(resolved)
		return resolved != nil
	}

	private func resolvedTarget(_ info: DropInfo) -> SidebarDropTarget? {
		let halfSpacing = SidebarAppearance.rowSpacing / 2
		let verticalFraction = min(1, max(0, (info.location.y - halfSpacing) / SidebarAppearance.rowHeight))
		let horizontalFraction = min(1, max(0, (info.location.x - SidebarAppearance.outerHorizontalPadding) / max(1, rowWidth)))
		return model.targetForSplitRow(
			nodes: nodes,
			verticalFraction: verticalFraction,
			horizontalFraction: horizontalFraction
		)
	}
}

private struct SidebarDividerActionButton: View {
	let title: String?
	let symbol: String?
	let arcTooltip: ArcTooltipContent?
	let accessibilityLabel: String
	let colors: BrowserColors
	var showsHoverPill: Bool = false
	var isEnabled: Bool = true
	var onHoverChanged: ((Bool) -> Void)? = nil
	let action: () -> Void

	@State private var isHovered = false

	var body: some View {
		Button {
			ArcTooltipController.shared.hideImmediately()
			action()
		} label: {
			HStack(spacing: 3) {
				if let symbol {
					Image(systemName: symbol)
						.font(.system(size: SidebarAppearance.dividerActionFontSize - 1, weight: .medium))
				}
				if let title {
					Text(title)
						.font(.system(size: SidebarAppearance.dividerActionFontSize, weight: .semibold))
						.lineLimit(1)
				}
			}
			.foregroundColor(Color(nsColor: isHovered ? colors.text : colors.clearButtonText))
			.padding(.horizontal, title == nil ? 5 : 4)
			.frame(height: SidebarSectionDividerRow.rowHeight)
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(showsHoverPill && isHovered ? Color(nsColor: colors.hover) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { inside in
			let effective = isEnabled && inside
			isHovered = effective
			onHoverChanged?(effective)
		}
		.arcHoverTransition(value: isHovered)
		.onValueChange(of: isEnabled) { enabled in
			if !enabled && isHovered {
				isHovered = false
				onHoverChanged?(false)
			}
		}
		.arcPillTooltip(arcTooltip, isHovered: isHovered && isEnabled, enabled: isEnabled && arcTooltip != nil)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

struct SidebarSectionDividerRow: View {
	static let rowHeight: CGFloat = SidebarAppearance.dividerRowHeight

	static func resolvedRowHeight(showsClear: Bool, showsTidy: Bool) -> CGFloat {
		rowHeight
	}

	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	var theme: SpaceTheme = .default
	var strokeColorOverride: Color? = nil
	var hasActiveDragOverride: Bool? = nil
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isClearButtonHovered = false
	@State private var isDividerHovered = false
	@State private var isTidyButtonHovered = false

	private var todayCount: Int {
		SidebarViewModel.todayTabCount(in: model.todayNodes)
	}

	private var clearPresentation: SidebarViewModel.TodayClearPresentation {
		model.todayClearPresentation
	}

	private var showsTidy: Bool {
		SidebarViewModel.shouldShowTidyButton(todayCount: todayCount)
	}

	private var isTidyVisible: Bool {
		showsTidy && (isDividerHovered || isTidyButtonHovered) && model.isSidebarHovered
	}

	private var showsClear: Bool {
		SidebarViewModel.shouldShowDividerClearButton(
			presentation: clearPresentation,
			isSidebarHovered: model.isSidebarHovered,
			isInteractionActive: isClearButtonHovered && model.isSidebarHovered
		)
	}

	private var allowsHoverRevealAnimation: Bool {
		!reduceMotion && !model.isFrozenSnapshot && !model.isSpaceSlideActive
	}

	var body: some View {
		HStack(alignment: .center, spacing: 0) {
			Rectangle()
				.fill(Color(nsColor: colors.border))
				.frame(height: 1)
				.frame(maxWidth: .infinity)

			if showsTidy {
				ZStack(alignment: .trailing) {
					Rectangle()
						.fill(Color(nsColor: colors.border))
						.frame(height: 1)
						.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: !isTidyVisible))
						.allowsHitTesting(false)

					SidebarDividerActionButton(
						title: nil,
						symbol: "paintbrush",
						arcTooltip: ArcTooltipContent(title: "Tidy Today tabs"),
						accessibilityLabel: "Tidy Today Tabs",
						colors: colors,
						showsHoverPill: true,
						isEnabled: isTidyVisible,
						onHoverChanged: { isTidyButtonHovered = $0 }
					) {
						model.tidyTodayTabs()
					}
					.fixedSize()
					.padding(.leading, 6)
					.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: isTidyVisible))
					.allowsHitTesting(isTidyVisible)
					.accessibilityHidden(!isTidyVisible)
				}
				.fixedSize(horizontal: true, vertical: false)
				.animation(
					allowsHoverRevealAnimation ? SidebarAppearance.hoverRevealAnimation() : nil,
					value: isTidyVisible
				)
			}

			if clearPresentation.showsButton {
				ZStack(alignment: .trailing) {
					Rectangle()
						.fill(Color(nsColor: colors.border))
						.frame(height: 1)
						.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: !showsClear))
						.allowsHitTesting(false)

					SidebarDividerActionButton(
						title: clearPresentation.buttonTitle,
						symbol: clearPresentation.symbolName,
						arcTooltip: clearPresentation.tooltipContent(),
						accessibilityLabel: clearPresentation.tooltipTitle,
						colors: colors,
						showsHoverPill: false,
						isEnabled: showsClear,
						onHoverChanged: { isClearButtonHovered = $0 }
					) {
						model.clearTodayTabs()
					}
					.fixedSize()
					.padding(.leading, isTidyVisible ? 4 : 6)
					.opacity(SidebarAppearance.hoverRevealOpacity(isVisible: showsClear))
					.allowsHitTesting(showsClear)
					.accessibilityHidden(!showsClear)
				}
				.fixedSize(horizontal: true, vertical: false)
				.animation(
					allowsHoverRevealAnimation ? SidebarAppearance.hoverRevealAnimation() : nil,
					value: showsClear
				)
			}
		}
		.onHover { inside in
			isDividerHovered = inside
			if !inside {
				isTidyButtonHovered = false
			}
		}
		.onValueChange(of: model.isSidebarHovered) { hovered in
			if !hovered {
				if isClearButtonHovered { isClearButtonHovered = false }
				if isDividerHovered { isDividerHovered = false }
				if isTidyButtonHovered { isTidyButtonHovered = false }
			}
		}
		.padding(.leading, 10)
		.padding(.trailing, 4)
		.frame(height: Self.rowHeight)
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.modifier(
			ConditionalSidebarDropModifier(enabled: hasActiveDragOverride ?? model.hasActiveDrag) {
				SidebarSectionEndDropDelegate(
					model: model,
					target: .endOfSection(.pinned, parentFolderID: nil)
				)
			}
		)
		.overlay(
			SidebarInsertionMarker(
				visible: model.dropTarget == .endOfSection(.pinned, parentFolderID: nil),
				colors: colors,
				theme: theme,
				strokeColorOverride: strokeColorOverride
			)
			.padding(.horizontal, SidebarAppearance.outerHorizontalPadding),
			alignment: .center
		)
		.modifier(SidebarAtomicRowGeometryModifier())
	}
}

struct ConditionalSidebarDropModifier<D: DropDelegate>: ViewModifier {
	let enabled: Bool
	let delegate: () -> D

	func body(content: Content) -> some View {
		content.overlay {
			if enabled {
				Color.clear
					.contentShape(Rectangle())
					.onDrop(of: [SidebarViewModel.dragType], delegate: delegate())
			}
		}
	}
}

struct ConditionalTabRowTooltipModifier: ViewModifier {
	let contentData: ArcTooltipContent
	let active: Bool

	func body(content: Content) -> some View {
		content.arcPillTooltip(
			contentData,
			isHovered: active,
			enabled: active,
			anchorToCursor: true
		)
	}
}

struct SidebarAtomicRowGeometryModifier: ViewModifier {
	func body(content: Content) -> some View {
		if #available(macOS 14.0, *) {
			content
				.geometryGroup()
				.compositingGroup()
		} else {
			content
				.compositingGroup()
		}
	}
}

struct OptionalRowShadowModifier: ViewModifier {
	let enabled: Bool
	let color: Color
	let radius: CGFloat
	var x: CGFloat = 0
	var y: CGFloat = 0

	func body(content: Content) -> some View {
		content
			.shadow(
				color: enabled ? color : .clear,
				radius: enabled ? radius : 0,
				x: enabled ? x : 0,
				y: enabled ? y : 0
			)
			.animation(nil, value: enabled)
	}
}

private struct SidebarNewTabRowView: View {
	let model: SidebarViewModel
	let colors: BrowserColors
	let isCommandBarFocused: Bool
	let hasActiveDrag: Bool
	let allowsAnimation: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	var body: some View {
		Button { model.perform(.newTab) } label: {
			HStack(alignment: .center, spacing: 9) {
				Image(systemName: "plus")
					.font(.system(size: 13, weight: .regular))
					.frame(width: 16, height: 16)
				Text("New Tab")
					.font(.system(size: SidebarAppearance.tabTitleFontSize, weight: .regular))
					.lineLimit(1)
					.animation(nil, value: isCommandBarFocused)
				Spacer(minLength: 0)
			}
			.foregroundColor(Color(nsColor: isCommandBarFocused ? colors.activeTabText : colors.mutedText))
			.padding(.horizontal, SidebarAppearance.tabRowLeadingInset)
			.frame(height: SidebarAppearance.rowHeight)
			.frame(maxWidth: .infinity)
			.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(Color(nsColor: isCommandBarFocused ? colors.activeTabFill : (hovered ? colors.hover : .clear)))
				.animation((!reduceMotion && allowsAnimation) ? .easeInOut(duration: 0.12) : nil, value: hovered)
		)
		.modifier(
			OptionalRowShadowModifier(
				enabled: isCommandBarFocused,
				color: Color.black.opacity(colors.isDark ? 0.24 : 0.08),
				radius: 4,
				y: 1
			)
		)
		.modifier(SidebarAtomicRowGeometryModifier())
		.onHover { hovered = $0 }
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.modifier(
			ConditionalSidebarDropModifier(enabled: hasActiveDrag) {
				SidebarNewTabRowDropDelegate(model: model)
			}
		)
	}
}

struct DeveloperModeCautionBorderView: View {
	let cornerRadius: CGFloat

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
		ZStack {
			shape
				.stroke(Color(red: 0.11, green: 0.11, blue: 0.12), lineWidth: 2.0)
			shape
				.stroke(
					Color(red: 0.96, green: 0.82, blue: 0.18),
					style: StrokeStyle(lineWidth: 2.0, lineCap: .butt, dash: [8, 8])
				)
		}
		.padding(1.0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

struct SidebarInsertionMarker: View {
	let visible: Bool
	var colors: BrowserColors? = nil
	var theme: SpaceTheme = .default
	var strokeColorOverride: Color? = nil
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	static func resolvedStrokeNSColor(
		colors: BrowserColors?,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> NSColor? {
		let resolvedColors = colors ?? BrowserColors(
			isDark: BrowserAppearance.usesLightBezelInk(
				for: theme,
				effectiveAppearance: effectiveAppearance
			)
		)
		if let accent = resolvedColors.themeAccentColor(for: theme) {
			return accent
		}
		return resolvedColors.isDark
			? NSColor(white: 1.0, alpha: 0.86)
			: NSColor(white: 0.0, alpha: 0.62)
	}

	private var strokeColor: Color {
		if let strokeColorOverride {
			return strokeColorOverride
		}
		let systemScheme = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		let appearance = NSAppearance(named: systemScheme == .dark ? .darkAqua : .aqua)
		if let nsColor = Self.resolvedStrokeNSColor(
			colors: colors,
			theme: theme,
			effectiveAppearance: appearance
		) {
			return Color(nsColor: nsColor)
		}
		return Color(nsColor: BrowserColors(isDark: systemScheme == .dark).text)
	}

	var body: some View {
		Group {
			if visible {
				let resolvedStroke = strokeColor
				HStack(spacing: 0) {
					Circle()
						.strokeBorder(resolvedStroke, lineWidth: 1.5)
						.frame(width: 6.5, height: 6.5)
					Rectangle()
						.fill(resolvedStroke)
						.frame(height: 1.5)
				}
				.padding(.horizontal, 6)
				.frame(height: 6.5)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
				.transition(.opacity)
			}
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.10), value: visible)
	}
}

private struct SidebarTabDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let target: UUID
	let rowHeight: CGFloat
	let rowWidth: CGFloat

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { _ = updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget(info) else { return DropProposal(operation: .cancel) }
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.clearDropTargetIfMatches { dropTarget in
			switch dropTarget {
			case .before(target), .after(target), .splitWith(target), .splitAt(target, _):
				return true
			default:
				return false
			}
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		let insertion = resolvedTarget(info)
		return model.acceptInProcessDrop(info: info, target: insertion)
	}

	@discardableResult
	private func updateTarget(_ info: DropInfo) -> Bool {
		let resolved = resolvedTarget(info)
		model.setDropTarget(resolved)
		return resolved != nil
	}

	private func resolvedTarget(_ info: DropInfo) -> SidebarDropTarget? {
		let halfSpacing = SidebarAppearance.rowSpacing / 2
		let verticalFraction = min(1, max(0, (info.location.y - halfSpacing) / max(1, rowHeight)))
		let horizontalFraction = min(1, max(0, (info.location.x - SidebarAppearance.outerHorizontalPadding) / max(1, rowWidth)))
		return model.target(
			for: target,
			verticalFraction: verticalFraction,
			horizontalFraction: horizontalFraction
		)
	}
}

private struct SidebarSectionEndDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let target: SidebarDropTarget

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		_ = updateTarget()
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget() else { return DropProposal(operation: .cancel) }
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.clearDropTargetIfMatches { $0 == target }
	}

	func performDrop(info: DropInfo) -> Bool {
		guard let draggedID = model.draggedItemID, model.canDrop(draggedID, at: target) else { return false }
		return model.acceptInProcessDrop(info: info, target: target)
	}

	@discardableResult
	private func updateTarget() -> Bool {
		if let draggedID = model.draggedItemID, model.canDrop(draggedID, at: target) {
			model.setDropTarget(target)
			return true
		}
		model.clearDropTargetIfMatches { $0 == target }
		return false
	}
}

private struct SidebarNewTabRowDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		_ = updateTarget()
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget() else { return DropProposal(operation: .cancel) }
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		let topTarget = model.targetForTopOfToday()
		model.clearDropTargetIfMatches { target in
			if let topTarget, target == topTarget {
				return true
			}
			return target == .endOfSection(.today, parentFolderID: nil)
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		guard let target = model.targetForTopOfToday() else { return false }
		return model.acceptInProcessDrop(info: info, target: target)
	}

	@discardableResult
	private func updateTarget() -> Bool {
		if let target = model.targetForTopOfToday() {
			model.setDropTarget(target)
			return true
		}
		model.clearDropTargetIfMatches { $0 == .endOfSection(.today, parentFolderID: nil) }
		return false
	}
}
