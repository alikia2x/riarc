import AppKit
import SwiftUI

struct SpaceCardNodeRow: View {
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

struct SpaceCardSplitRow: View {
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
