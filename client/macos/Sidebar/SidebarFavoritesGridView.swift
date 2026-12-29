import AppKit
import SwiftUI

enum FavoriteGridSlot: Identifiable {
	case item(SidebarFavoriteItem, isDraggedPlaceholder: Bool = false)
	case placeholder(SidebarDropTarget)

	var id: String {
		switch self {
		case .item(let fav, _):
			return fav.id.uuidString
		case .placeholder:
			return "favorite-drop-placeholder"
		}
	}
}

struct SidebarFavoritesGridView: View {
	@ObservedObject var model: SidebarViewModel
	var availableWidth: CGFloat? = nil
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var measuredContainerWidth: CGFloat = 240

	private var containerWidth: CGFloat {
		if let availableWidth {
			return max(1, availableWidth - Self.horizontalPadding * 2)
		}
		return measuredContainerWidth
	}

	static let gridColumnCount = 3
	static let horizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding
	static let bottomPadding: CGFloat = 8
	static let emptyDropZoneHeight: CGFloat = 96
	static let oneColumnMaxWidth: CGFloat = 120
	static let twoColumnMaxWidth: CGFloat = 210

	static func slotFrames(count: Int, containerWidth: CGFloat) -> [CGRect] {
		guard count > 0 else { return [] }
		let width = max(1, containerWidth)
		let columns = columnCount(for: count, containerWidth: width)
		let spacing = SidebarAppearance.favoriteGridSpacing
		let tileHeight = SidebarAppearance.favoriteTileHeight
		let tileWidth = max(1, (width - CGFloat(max(0, columns - 1)) * spacing) / CGFloat(max(1, columns)))
		return (0..<count).map { index in
			let row = index / columns
			let col = index % columns
			return CGRect(
				x: CGFloat(col) * (tileWidth + spacing),
				y: CGFloat(row) * (tileHeight + spacing),
				width: tileWidth,
				height: tileHeight
			)
		}
	}

	static func gridHeight(for count: Int, containerWidth: CGFloat) -> CGFloat {
		guard count > 0 else { return 0 }
		let columns = columnCount(for: count, containerWidth: max(1, containerWidth))
		let rows = (count + columns - 1) / max(1, columns)
		let spacing = SidebarAppearance.favoriteGridSpacing
		return CGFloat(rows) * SidebarAppearance.favoriteTileHeight + CGFloat(max(0, rows - 1)) * spacing
	}

	static func columnCount(for containerWidth: CGFloat) -> Int {
		if containerWidth < oneColumnMaxWidth {
			return 1
		}
		if containerWidth < twoColumnMaxWidth {
			return 2
		}
		return gridColumnCount
	}

	static func columnCount(for itemCount: Int, containerWidth: CGFloat) -> Int {
		guard itemCount > 0 else { return 1 }
		let widthCapacity = columnCount(for: containerWidth)
		if widthCapacity <= 1 || itemCount == 1 {
			return 1
		}
		let minRows = (itemCount + widthCapacity - 1) / widthCapacity
		return max(1, (itemCount + minRows - 1) / minRows)
	}

	static func dropTarget(
		at location: CGPoint,
		containerWidth: CGFloat,
		favorites: [SidebarFavoriteItem],
		draggedItemID: UUID?
	) -> SidebarDropTarget {
		let remaining = favorites.filter { $0.id != draggedItemID }
		guard !remaining.isEmpty else {
			return .endOfSection(.favorite, parentFolderID: nil)
		}
		let totalSlots = remaining.count + 1
		let columns = columnCount(for: totalSlots, containerWidth: containerWidth)
		let spacing = SidebarAppearance.favoriteGridSpacing
		let rowStride = SidebarAppearance.favoriteTileHeight + spacing
		let colStride = max(1, (containerWidth + spacing) / CGFloat(columns))
		let row = max(0, Int(floor((location.y + spacing / 2) / rowStride)))
		let col = max(0, min(columns - 1, Int(floor((location.x + spacing / 2) / colStride))))
		let slotIndex = max(0, min(remaining.count, row * columns + col))
		if slotIndex < remaining.count {
			return .before(remaining[slotIndex].id)
		}
		return .endOfSection(.favorite, parentFolderID: nil)
	}

	static func displaySlots(
		favorites: [SidebarFavoriteItem],
		draggedItemID: UUID?,
		dropTarget: SidebarDropTarget?
	) -> [FavoriteGridSlot] {
		guard let dropTarget else {
			return favorites.map { .item($0, isDraggedPlaceholder: false) }
		}
		let favoriteIDs = Set(favorites.map(\.id))
		let isTargetingFavorites: Bool
		switch dropTarget {
		case .before(let id), .after(let id):
			isTargetingFavorites = favoriteIDs.contains(id)
		case .endOfSection(.favorite, _):
			isTargetingFavorites = true
		default:
			isTargetingFavorites = false
		}
		guard isTargetingFavorites else {
			return favorites.map { .item($0, isDraggedPlaceholder: false) }
		}

		let draggedFavorite = draggedItemID.flatMap { id in
			favorites.first(where: { $0.id == id })
		}
		let remaining = favorites.filter { $0.id != draggedItemID }
		var slots: [FavoriteGridSlot] = remaining.map { .item($0, isDraggedPlaceholder: false) }
		let insertIndex: Int
		switch dropTarget {
		case .before(let targetID):
			insertIndex = remaining.firstIndex(where: { $0.id == targetID }) ?? remaining.count
		case .after(let targetID):
			insertIndex = remaining.firstIndex(where: { $0.id == targetID }).map { $0 + 1 } ?? remaining.count
		case .endOfSection(.favorite, _):
			insertIndex = remaining.count
		default:
			insertIndex = remaining.count
		}
		let clampedIndex = max(0, min(insertIndex, slots.count))
		if let draggedFavorite {
			// Keep the dragged Favorite tile in the grid under its own view identity
			// so SwiftUI never tears down its .onDrag source or drag lifecycle modifier.
			slots.insert(.item(draggedFavorite, isDraggedPlaceholder: true), at: clampedIndex)
		} else {
			slots.insert(.placeholder(dropTarget), at: clampedIndex)
		}
		return slots
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var columnCount: Int {
		Self.columnCount(for: slots.count, containerWidth: containerWidth)
	}

	private var slots: [FavoriteGridSlot] {
		Self.displaySlots(
			favorites: model.favorites,
			draggedItemID: model.hasActiveDrag ? model.draggedItemID : nil,
			dropTarget: model.dropTarget
		)
	}

	private var allowsGridAnimation: Bool {
		!reduceMotion
			&& !model.isFrozenSnapshot
			&& !model.isSpaceSlideActive
			&& (model.snapshot.animated || model.hasActiveDrag)
	}

	private var allowsEmptyZoneContainerAnimation: Bool {
		!reduceMotion
			&& !model.isFrozenSnapshot
			&& !model.isSpaceSlideActive
			&& model.hasActiveDrag
	}

	private static func gridSpringAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: 0.28, bounce: 0.0)
		}
		return .spring(response: 0.28, dampingFraction: 1.0)
	}

	private var gridAnimationState: String {
		"\(columnCount)|" + slots.map(\.id).joined(separator: ",")
	}

	private var containerAnimationState: String {
		"\(model.shouldShowEmptyFavoritesDropZone)|\(model.favorites.isEmpty)"
	}

	var body: some View {
		VStack(spacing: 0) {
			if !model.favorites.isEmpty || model.shouldShowEmptyFavoritesDropZone {
				VStack(spacing: 6) {
					if model.favorites.isEmpty {
						let isTargeted = model.dropTarget == .endOfSection(.favorite, parentFolderID: nil)
						RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
							.fill(
								colors.isDark
									? Color.black.opacity(isTargeted ? 0.32 : 0.24)
									: Color.black.opacity(isTargeted ? 0.085 : 0.045)
							)
							.overlay(
								RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
									.strokeBorder(
										colors.isDark
											? Color.white.opacity(isTargeted ? 0.44 : 0.22)
											: Color.black.opacity(isTargeted ? 0.34 : 0.18),
										style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4.5, 4])
									)
							)
							.frame(height: Self.emptyDropZoneHeight)
							.overlay(
								VStack(spacing: 4) {
									Image(systemName: "star.circle.fill")
										.font(.system(size: 16, weight: .medium))
										.foregroundColor(
											Color(nsColor: colors.text).opacity(isTargeted ? 0.94 : 0.80)
										)
										.padding(.bottom, 1)
									Text("Drag to add Favorites")
										.font(.system(size: 12.5, weight: .semibold))
										.foregroundColor(
											Color(nsColor: colors.text).opacity(isTargeted ? 0.96 : 0.88)
										)
									Text("Favorites keep your most\nused sites and apps close")
										.font(.system(size: 11, weight: .regular))
										.foregroundColor(
											Color(nsColor: colors.secondaryText).opacity(isTargeted ? 0.90 : 0.78)
										)
										.multilineTextAlignment(.center)
										.lineSpacing(1.5)
								}
								.padding(.horizontal, 12)
							)
							.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous))
							.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isTargeted)
							.transition(.opacity)
					} else {
						let frames = Self.slotFrames(count: slots.count, containerWidth: containerWidth)
						let totalHeight = Self.gridHeight(for: slots.count, containerWidth: containerWidth)
						ZStack(alignment: .topLeading) {
							ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
								let rect = index < frames.count
									? frames[index]
									: CGRect(x: 0, y: 0, width: 48, height: SidebarAppearance.favoriteTileHeight)
								Group {
									switch slot {
									case .item(let favorite, let isDraggedPlaceholder):
										let isFavActive = model.snapshot.activeItemID == favorite.id
										let isFavDraggedElsewhere = !isDraggedPlaceholder && model.isItemDragged(favorite.id)
										let isFavHiddenForLanding = model.isItemHiddenForDragLanding(favorite.id)
										let isFavHighlighted = !isDraggedPlaceholder && !isFavDraggedElsewhere && isFavActive && model.snapshot.commandBarFocusTarget != .newTab
										SidebarFavoriteTileView(
											item: favorite,
											model: model,
											isDraggedPlaceholder: isDraggedPlaceholder,
											activeTheme: activeTheme,
											colors: colors,
											isActive: isFavActive,
											isDraggedElsewhere: isFavDraggedElsewhere,
											isHiddenForLanding: isFavHiddenForLanding,
											isHighlightedActive: isFavHighlighted,
											popoverDismissToken: model.popoverDismissToken,
											allowsRowAnimation: !model.isFrozenSnapshot && !model.isSpaceSlideActive
										)
									case .placeholder:
										SidebarDraggedFavoritePlaceholderTile(
											colors: colors
										)
										.transition(.opacity)
									}
								}
								.frame(width: rect.width, height: rect.height)
								.offset(x: rect.minX, y: rect.minY)
							}
						}
						.frame(maxWidth: .infinity, alignment: .topLeading)
						.frame(height: totalHeight, alignment: .topLeading)
						.animation(
							allowsGridAnimation ? Self.gridSpringAnimation() : nil,
							value: gridAnimationState
						)
					}
				}
				.padding(.horizontal, Self.horizontalPadding)
				.padding(.bottom, Self.bottomPadding)
				.contentShape(Rectangle())
				.onDrop(
					of: [SidebarViewModel.dragType],
					delegate: FavoriteGridDropDelegate(model: model, containerWidth: containerWidth)
				)
			}
		}
		.frame(maxWidth: .infinity)
		.background(
			GeometryReader { proxy in
				Color.clear
					.onAppear {
						if availableWidth == nil {
							measuredContainerWidth = max(1, proxy.size.width - Self.horizontalPadding * 2)
						}
					}
					.onValueChange(of: proxy.size.width) { newWidth in
						if availableWidth == nil {
							measuredContainerWidth = max(1, newWidth - Self.horizontalPadding * 2)
						}
					}
			}
		)
		.animation(
			allowsEmptyZoneContainerAnimation ? Self.gridSpringAnimation() : nil,
			value: containerAnimationState
		)
	}
}

private struct SidebarDraggedFavoritePlaceholderTile: View {
	let colors: BrowserColors

	var body: some View {
		RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
			.fill(
				colors.isDark
					? Color.white.opacity(0.08)
					: Color.black.opacity(0.055)
			)
			.overlay(
				RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
					.strokeBorder(
						colors.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
						lineWidth: 0.75
					)
			)
			.frame(maxWidth: .infinity)
			.frame(height: SidebarAppearance.favoriteTileHeight)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}

private enum FavoriteTilePopover: String, Identifiable {
	case rename
	case icon

	var id: String { rawValue }
}

private struct FavoriteTilePressButtonStyle: ButtonStyle {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed ? 0.96 : 1.0)
			.animation(
				reduceMotion ? nil : .spring(response: 0.16, dampingFraction: 0.72),
				value: configuration.isPressed
			)
	}
}

private struct SidebarFavoriteTileView: View {
	let item: SidebarFavoriteItem
	let model: SidebarViewModel
	var isDraggedPlaceholder: Bool = false
	let activeTheme: SpaceTheme
	let colors: BrowserColors
	let isActive: Bool
	let isDraggedElsewhere: Bool
	let isHiddenForLanding: Bool
	let isHighlightedActive: Bool
	let popoverDismissToken: Int
	let allowsRowAnimation: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var hovered = false
	@State private var activePopover: FavoriteTilePopover?
	@State private var draftTitle = ""
	@State private var draftIcon = ""

	private var activeAccentPalette: FavoriteTileAccentPalette {
		guard isHighlightedActive,
		      item.iconName?.isEmpty != false,
		      let favicon = item.favicon else {
			return .neutral
		}
		return FavoriteFaviconColorAnalyzer.palette(for: favicon)
	}

	private var fillColor: NSColor {
		if isDraggedElsewhere {
			return colors.isDark
				? NSColor(white: 1.0, alpha: 0.05)
				: NSColor(white: 0.0, alpha: 0.04)
		}
		if isHighlightedActive {
			if activeAccentPalette.isChromatic {
				return colors.isDark
					? NSColor(white: 1.0, alpha: 0.28)
					: NSColor(white: 1.0, alpha: 0.93)
			}
			return colors.isDark ? colors.activeTabFill : NSColor(white: 1.0, alpha: 0.96)
		}
		return hovered ? colors.locationHover : colors.location
	}

	private var hostDisplay: String {
		if let url = URL(string: item.urlString), let host = url.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return item.urlString
	}

	private var normalizedBadgeText: String? {
		guard let raw = item.badgeText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
			return nil
		}
		return raw
	}

	private var tooltipContent: ArcTooltipContent {
		let primaryTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
		let title = primaryTitle.isEmpty ? hostDisplay : primaryTitle
		if item.isAwayFromAnchor && !(item.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
			return ArcTooltipContent(title: title, subtitle: "Double-click to return to pinned URL")
		}
		let subtitle = (primaryTitle.isEmpty || hostDisplay == primaryTitle) ? nil : hostDisplay
		return ArcTooltipContent(title: title, subtitle: subtitle)
	}

	private var activeBorderRingGradient: AngularGradient {
		AngularGradient(
			colors: activeAccentPalette.resolvedBorderGradientColors(isDarkSurface: colors.isDark),
			center: .center,
			startAngle: .degrees(0),
			endAngle: .degrees(360)
		)
	}

	@ViewBuilder
	private var activeInteriorTintOverlay: some View {
		if !isDraggedPlaceholder && isHighlightedActive,
		   let corners = activeAccentPalette.resolvedInteriorCornerColors(isDarkSurface: colors.isDark) {
			ZStack {
				LinearGradient(
					colors: [corners.topLeading, corners.bottomTrailing],
					startPoint: .topLeading,
					endPoint: .bottomTrailing
				)
				LinearGradient(
					colors: [corners.topTrailing, corners.bottomLeading],
					startPoint: .topTrailing,
					endPoint: .bottomLeading
				)
				LinearGradient(
					colors: [
						Color.white.opacity(colors.isDark ? 0.10 : 0.16),
						Color.clear
					],
					startPoint: .top,
					endPoint: .bottom
				)
			}
			.clipShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous))
			.allowsHitTesting(false)
		}
	}

	var body: some View {
		ZStack(alignment: .topTrailing) {
			Button {
				let clickCount = NSApp.currentEvent?.clickCount ?? 1
				let hasAnchor = !(item.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
				if clickCount >= 2 && hasAnchor && item.isAwayFromAnchor {
					model.resetToAnchor(item.id)
				} else {
					model.selectItem(id: item.id)
				}
			} label: {
				ZStack {
					if let customIcon = item.iconName, !customIcon.isEmpty {
						SidebarSpaceIconView(
							iconName: customIcon,
							size: 16,
							weight: .medium,
							color: Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text)
						)
					} else if let favicon = item.favicon {
						let adaptMonochrome = FavoriteFaviconColorAnalyzer
							.monochromeTone(for: favicon)
							.needsTemplateAdaptation(isDarkSurface: colors.isDark)
						Image(nsImage: favicon)
							.renderingMode(adaptMonochrome ? .template : .original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text))
							.frame(
								width: SidebarAppearance.favoriteIconSize,
								height: SidebarAppearance.favoriteIconSize
							)
					} else {
						Image(systemName: SidebarFavicon.restingFallbackSymbol)
							.font(.system(size: SidebarFavicon.favoriteRestingSymbolSize, weight: SidebarFavicon.restingFallbackWeight))
							.foregroundColor(
								Color(nsColor: isHighlightedActive ? colors.activeTabSecondaryText : colors.tabIcon)
									.opacity(SidebarFavicon.restingFallbackOpacity)
							)
					}
				}
				.opacity(isDraggedPlaceholder ? 0.0 : 1.0)
				.frame(maxWidth: .infinity)
				.frame(height: SidebarAppearance.favoriteTileHeight)
				.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous))
			}
			.buttonStyle(FavoriteTilePressButtonStyle())
			.focusable(false)
			.accessibilityLabel(Text(item.title.isEmpty ? hostDisplay : item.title))
			.accessibilityAddTraits(isActive ? .isSelected : [])

			if !isDraggedPlaceholder && (normalizedBadgeText != nil || item.isUnread) {
				if let badge = normalizedBadgeText {
					Text(badge)
						.font(.system(size: 9.5, weight: .bold))
						.foregroundColor(.white)
						.lineLimit(1)
						.padding(.horizontal, 4.5)
						.frame(minWidth: 16, minHeight: 16)
						.background(
							Capsule(style: .continuous)
								.fill(Color(nsColor: colors.focusRingColor(for: activeTheme)))
						)
						.overlay(
							Capsule(style: .continuous)
								.strokeBorder(Color(nsColor: colors.stage).opacity(0.65), lineWidth: 1.0)
						)
						.padding(3)
						.allowsHitTesting(false)
						.accessibilityLabel(Text("\(badge) notifications"))
				} else {
					Circle()
						.fill(Color(nsColor: colors.focusRingColor(for: activeTheme)))
						.frame(width: 7, height: 7)
						.overlay(
							Circle()
								.strokeBorder(Color(nsColor: colors.stage).opacity(0.75), lineWidth: 1.0)
						)
						.padding(5)
						.allowsHitTesting(false)
						.accessibilityLabel(Text("Unread"))
				}
			}

			if !isDraggedPlaceholder && (item.isAudible || item.isMuted) {
				VStack {
					Spacer(minLength: 0)
					HStack {
						Spacer(minLength: 0)
						Button {
							model.toggleMute(item.id)
						} label: {
							Image(systemName: item.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
								.font(.system(size: 9.5, weight: .medium))
								.foregroundColor(Color(nsColor: item.isMuted ? colors.mutedText : colors.secondaryText))
								.frame(width: 18, height: 18)
								.background(
									Circle()
										.fill(Color(nsColor: colors.stage).opacity(0.82))
								)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.background(SidebarNoDragRegion())
						.accessibilityLabel(Text(item.isMuted ? "Unmute Tab" : "Mute Tab"))
						.padding(3)
					}
				}
			}
		}
		.background(
			ZStack {
				RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
					.fill(
						isDraggedPlaceholder
							? (colors.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
							: Color(nsColor: fillColor)
					)
				activeInteriorTintOverlay
			}
			.animation(
				(!reduceMotion && allowsRowAnimation) ? .easeInOut(duration: 0.12) : nil,
				value: (hovered ? 1 : 0) | (isActive ? 2 : 0) | (isDraggedElsewhere ? 4 : 0)
			)
		)
		.modifier(
			OptionalRowShadowModifier(
				enabled: !isDraggedPlaceholder && isHighlightedActive,
				color: Color.black.opacity(colors.isDark ? 0.26 : 0.09),
				radius: 5,
				y: 1.5
			)
		)
		.overlay(
			Group {
				if isDraggedPlaceholder {
					RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
						.strokeBorder(
							colors.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
							lineWidth: 0.75
						)
				} else if isHighlightedActive {
					RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
						.strokeBorder(
							activeBorderRingGradient,
							lineWidth: activeAccentPalette.isChromatic ? 1.85 : 1.25
						)
				}
			}
			.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isActive)
		)
		.opacity(isDraggedElsewhere ? 0.30 : 1.0)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isDraggedElsewhere)
		.background(
			SidebarMiddleClickTarget(
				itemID: item.id,
				supportsMiddleClick: true,
				isDraggable: activePopover == nil,
				isLiveSidebarItem: !model.isFrozenSnapshot
			) {
				model.middleClickItem(id: item.id)
			}
		)
		.onHover { inside in
			hovered = inside
		}
		.arcPillTooltip(
			tooltipContent,
			isHovered: hovered && activePopover == nil && !isDraggedPlaceholder && !isDraggedElsewhere,
			enabled: activePopover == nil && !isDraggedPlaceholder && !isDraggedElsewhere,
			placement: .below
		)
		.opacity(isHiddenForLanding ? 0 : 1)
		.animation(nil, value: isHiddenForLanding)
		.popover(item: $activePopover, arrowEdge: .bottom) { popover in
			Group {
				switch popover {
				case .rename:
					VStack(alignment: .leading, spacing: 6) {
						HStack(spacing: 8) {
							Group {
								if let customIcon = item.iconName, !customIcon.isEmpty {
									SidebarSpaceIconView(
										iconName: customIcon,
										size: 14,
										weight: .medium,
										color: Color(nsColor: colors.text)
									)
								} else if let favicon = item.favicon {
									Image(nsImage: favicon)
										.renderingMode(.original)
										.resizable()
										.interpolation(.high)
										.scaledToFit()
								} else {
									Image(systemName: SidebarFavicon.restingFallbackSymbol)
										.font(.system(size: 13, weight: .regular))
										.foregroundColor(Color(nsColor: colors.secondaryText))
								}
							}
							.frame(width: 18, height: 18)

							SidebarInlineRenameTextField(
								text: $draftTitle,
								placeholder: hostDisplay,
								font: .systemFont(ofSize: 13.5, weight: .medium),
								textColor: colors.text,
								selectionFillColor: colors.commandSelectionColor(for: activeTheme),
								selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
								isBordered: false,
								commitOnFocusLoss: true,
								onCommit: { commitRename() },
								onCancel: { activePopover = nil }
							)
							.frame(width: 196, height: 22)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(colors.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
						)

						HStack(spacing: 6) {
							Text(hostDisplay)
								.font(.system(size: 11, weight: .regular))
								.foregroundColor(Color(nsColor: colors.mutedText))
								.lineLimit(1)
								.truncationMode(.tail)
							Spacer(minLength: 4)
							Text("Return to save")
								.font(.system(size: 10.5, weight: .medium))
								.foregroundColor(Color(nsColor: colors.mutedText).opacity(0.75))
						}
						.padding(.horizontal, 4)
					}
					.padding(10)
				case .icon:
					SidebarIconPickerPopover(
						selectedIcon: $draftIcon,
						showsReset: !draftIcon.isEmpty,
						theme: activeTheme,
						onSelect: { symbol in
							activePopover = nil
							model.updateItemIcon(item.id, iconName: symbol)
						},
						onReset: {
							activePopover = nil
							model.updateItemIcon(item.id, iconName: nil)
						}
					)
				}
			}
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.contextMenu {
			SidebarFavoriteContextMenuContent(
				item: item,
				model: model,
				onChangeIcon: {
					draftIcon = item.iconName ?? ""
					activePopover = .icon
				},
				onRename: {
					draftTitle = item.title
					activePopover = .rename
				},
				onEditPinnedURL: {
					model.requestEditPinnedURL(item.id)
				}
			)
		}
		.onValueChange(of: popoverDismissToken) { _ in
			activePopover = nil
		}
	}

	private func commitRename() {
		activePopover = nil
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		model.renameItem(item.id, customTitle: trimmed.isEmpty ? nil : trimmed)
	}
}

private struct FavoriteGridDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let containerWidth: CGFloat

	func validateDrop(info: DropInfo) -> Bool {
		model.isDraggedItemTab && (model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType]))
	}

	func dropEntered(info: DropInfo) {
		updateTarget(info)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard model.isDraggedItemTab else { return DropProposal(operation: .forbidden) }
		updateTarget(info)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.favoritesGridDragExited()
	}

	func performDrop(info: DropInfo) -> Bool {
		guard model.isDraggedItemTab else { return false }
		let fallbackTarget = model.isTargetingFavorites ? model.dropTarget : nil
		let target = resolvedTarget(for: info) ?? fallbackTarget
		return model.acceptInProcessDrop(info: info, target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		model.favoritesGridDragUpdated(target: resolvedTarget(for: info))
	}

	private func resolvedTarget(for info: DropInfo) -> SidebarDropTarget? {
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else { return nil }
		let adjustedLocation = CGPoint(
			x: max(0, info.location.x - SidebarFavoritesGridView.horizontalPadding),
			y: max(0, info.location.y)
		)
		let candidate = SidebarFavoritesGridView.dropTarget(
			at: adjustedLocation,
			containerWidth: max(1, containerWidth),
			favorites: model.favorites,
			draggedItemID: draggedID
		)
		return model.canDrop(draggedID, at: candidate) ? candidate : nil
	}
}
