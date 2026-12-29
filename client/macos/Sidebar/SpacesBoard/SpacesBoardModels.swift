import AppKit
import SwiftUI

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
