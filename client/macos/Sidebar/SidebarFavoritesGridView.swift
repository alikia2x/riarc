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
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var containerWidth: CGFloat = 240

	static let gridColumnCount = 3

	static func columnCount(for containerWidth: CGFloat) -> Int {
		if containerWidth < 190 {
			return 2
		}
		if containerWidth >= 285 {
			return 4
		}
		return gridColumnCount
	}

	static func columnCount(for itemCount: Int, containerWidth: CGFloat) -> Int {
		guard itemCount > 0 else { return 1 }
		if itemCount == 1 {
			return 1
		}
		if itemCount == 2 {
			return 2
		}
		let maxColumns: Int
		if containerWidth < 190 {
			maxColumns = 2
		} else if containerWidth >= 285 || itemCount >= 7 {
			maxColumns = 4
		} else {
			maxColumns = gridColumnCount
		}
		return min(itemCount, maxColumns)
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
		let row = max(0, Int(floor(location.y / rowStride)))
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

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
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

	private var gridAnimationState: String {
		"\(columnCount)|" + slots.map(\.id).joined(separator: ",")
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
									? Color.black.opacity(isTargeted ? 0.42 : 0.34)
									: Color.black.opacity(isTargeted ? 0.09 : 0.055)
							)
							.overlay(
								RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
									.strokeBorder(
										isTargeted
											? Color(nsColor: colors.text).opacity(0.45)
											: Color(nsColor: colors.border),
										lineWidth: 1
									)
							)
							.frame(height: 112)
							.overlay(
								VStack(spacing: 5) {
									Image(systemName: "star.circle.fill")
										.font(.system(size: 18, weight: .medium))
										.foregroundColor(Color(nsColor: colors.secondaryText))
									Text("Drag to add Favorites")
										.font(.system(size: 13, weight: .semibold))
										.foregroundColor(Color(nsColor: colors.secondaryText))
									Text("Favorites keep your most\nused sites and apps close")
										.font(.system(size: 11.5, weight: .regular))
										.foregroundColor(Color(nsColor: colors.mutedText))
										.multilineTextAlignment(.center)
										.lineSpacing(1.5)
								}
								.padding(.horizontal, 12)
							)
							.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous))
							.transition(.opacity.combined(with: .move(edge: .top)))
					} else {
						let spacing = SidebarAppearance.favoriteGridSpacing
						let columns = Array(
							repeating: GridItem(.flexible(minimum: 42), spacing: spacing),
							count: columnCount
						)
						LazyVGrid(columns: columns, spacing: spacing) {
							ForEach(slots) { slot in
								switch slot {
								case .item(let favorite, let isDraggedPlaceholder):
									SidebarFavoriteTileView(
										item: favorite,
										model: model,
										isDraggedPlaceholder: isDraggedPlaceholder
									)
								case .placeholder:
									SidebarDraggedFavoritePlaceholderTile(
										metadata: model.draggedItemPreviewMetadata,
										colors: colors
									)
									.transition(.scale(scale: 0.88).combined(with: .opacity))
								}
							}
						}
						.animation(
							reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82),
							value: gridAnimationState
						)
					}
				}
				.contentShape(Rectangle())
				.onDrop(
					of: [SidebarViewModel.dragType],
					delegate: FavoriteGridDropDelegate(model: model, containerWidth: containerWidth)
				)
				.padding(.horizontal, 10)
				.padding(.bottom, 8)
				.background(
					GeometryReader { proxy in
						Color.clear
							.onAppear { containerWidth = max(1, proxy.size.width - 20) }
							.onValueChange(of: proxy.size.width) { newWidth in
								containerWidth = max(1, newWidth - 20)
							}
					}
				)
			}
		}
		.animation(
			reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84),
			value: model.shouldShowEmptyFavoritesDropZone
		)
	}
}

private struct SidebarDraggedFavoritePlaceholderTile: View {
	let metadata: (favicon: NSImage?, iconName: String?, title: String)?
	let colors: BrowserColors

	private var monogram: String {
		let trimmed = (metadata?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.first.map { String($0).uppercased() } ?? "•"
	}

	var body: some View {
		ZStack {
			if let customIcon = metadata?.iconName, !customIcon.isEmpty {
				SidebarSpaceIconView(
					iconName: customIcon,
					size: 16,
					weight: .medium,
					color: Color(nsColor: colors.isDark ? colors.activeTabText : colors.text)
				)
			} else if let favicon = metadata?.favicon {
				Image(nsImage: favicon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: 19, height: 19)
			} else if metadata != nil {
				Text(monogram)
					.font(.system(size: 13, weight: .semibold, design: .rounded))
					.foregroundColor(Color(nsColor: colors.isDark ? colors.activeTabText : colors.text))
			}
		}
		.frame(maxWidth: .infinity)
		.frame(height: SidebarAppearance.favoriteTileHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
				.fill(
					colors.isDark
						? Color.white.opacity(0.24)
						: Color.white.opacity(0.86)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
				.strokeBorder(
					colors.isDark ? Color.white.opacity(0.32) : Color.accentColor.opacity(0.38),
					lineWidth: 1.25
				)
		)
		.shadow(color: Color.black.opacity(colors.isDark ? 0.28 : 0.10), radius: 6, x: 0, y: 2)
		.allowsHitTesting(false)
	}
}

private enum FavoriteTilePopover: String, Identifiable {
	case rename
	case icon
	case editURL

	var id: String { rawValue }
}

private struct SidebarFavoriteTileView: View {
	let item: SidebarFavoriteItem
	@ObservedObject var model: SidebarViewModel
	var isDraggedPlaceholder: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var hovered = false
	@State private var activePopover: FavoriteTilePopover?
	@State private var draftTitle = ""
	@State private var draftIcon = ""
	@State private var draftAnchorURL = ""

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var isActive: Bool {
		model.snapshot.activeItemID == item.id
	}

	private var isHighlightedActive: Bool {
		!isDraggedPlaceholder && isActive && model.snapshot.commandBarFocusTarget != .newTab
	}

	private var isDraggedElsewhere: Bool {
		!isDraggedPlaceholder && model.hasActiveDrag && model.draggedItemID == item.id
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var fillColor: NSColor {
		if isHighlightedActive {
			return colors.isDark ? colors.activeTabFill : NSColor(white: 1.0, alpha: 0.96)
		}
		return hovered ? colors.locationHover : colors.location
	}

	private var hostDisplay: String {
		if let url = URL(string: item.urlString), let host = url.host, !host.isEmpty {
			return host
		}
		return item.urlString
	}

	private var monogram: String {
		let source = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
		if let first = source.first {
			return String(first).uppercased()
		}
		if let hostFirst = hostDisplay.first {
			return String(hostFirst).uppercased()
		}
		return "?"
	}

	private var canMute: Bool {
		item.isLive && (item.isAudible || item.isMuted)
	}

	private var activeBorderGradient: LinearGradient {
		if colors.isDark {
			return LinearGradient(
				colors: [Color.white.opacity(0.28), Color.white.opacity(0.14)],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)
		}
		return LinearGradient(
			colors: [
				Color(red: 0.94, green: 0.88, blue: 0.98).opacity(0.9),
				Color(red: 0.80, green: 0.89, blue: 0.99).opacity(0.9)
			],
			startPoint: .topLeading,
			endPoint: .bottomTrailing
		)
	}

	var body: some View {
		ZStack(alignment: .topTrailing) {
			Button {
				model.selectItem(id: item.id)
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
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 19, height: 19)
					} else if !item.title.isEmpty || !hostDisplay.isEmpty {
						Text(monogram)
							.font(.system(size: 13, weight: .semibold, design: .rounded))
							.foregroundColor(Color(nsColor: isHighlightedActive ? colors.activeTabText : colors.text))
							.frame(width: 22, height: 22)
							.background(Circle().fill(Color(nsColor: colors.hover)))
					} else {
						Image(systemName: "globe")
							.font(.system(size: 15))
							.foregroundColor(Color(nsColor: colors.tabIcon))
					}
				}
				.opacity(item.isSleeping && !isHighlightedActive ? 0.55 : 1.0)
				.frame(maxWidth: .infinity)
				.frame(height: SidebarAppearance.favoriteTileHeight)
				.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous))
			}
			.buttonStyle(PlainButtonStyle())
			.focusable(false)
			.accessibilityLabel(Text(item.title.isEmpty ? hostDisplay : item.title))
			.accessibilityAddTraits(isActive ? .isSelected : [])

			if !isDraggedPlaceholder {
				if item.recoveryState != .healthy {
					Image(systemName: "exclamationmark.triangle.fill")
						.font(.system(size: 10))
						.foregroundColor(item.recoveryState == .unresponsive ? .orange : .red)
						.padding(5)
						.allowsHitTesting(false)
				} else if let badge = item.badgeText, !badge.isEmpty {
					Text(badge)
						.font(.system(size: 9.5, weight: .bold))
						.foregroundColor(.white)
						.padding(.horizontal, 5)
						.padding(.vertical, 1)
						.background(Capsule().fill(Color.accentColor))
						.padding(4)
						.allowsHitTesting(false)
				} else if item.isUnread {
					Circle()
						.fill(Color.accentColor)
						.frame(width: 6, height: 6)
						.padding(6)
						.allowsHitTesting(false)
				}

				if item.isAudible || item.isMuted {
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
							.help(item.isMuted ? "Unmute Tab" : "Mute Tab")
							.accessibilityLabel(Text(item.isMuted ? "Unmute Tab" : "Mute Tab"))
							.padding(3)
						}
					}
				}
			}
		}
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
				.fill(
					isDraggedPlaceholder
						? (colors.isDark ? Color.white.opacity(0.24) : Color.white.opacity(0.86))
						: Color(nsColor: fillColor)
				)
		)
		.shadow(
			color: isDraggedPlaceholder
				? Color.black.opacity(colors.isDark ? 0.28 : 0.10)
				: (isHighlightedActive ? Color.black.opacity(colors.isDark ? 0.26 : 0.09) : .clear),
			radius: isDraggedPlaceholder ? 6 : (isHighlightedActive ? 5 : 0),
			x: 0,
			y: isDraggedPlaceholder ? 2 : (isHighlightedActive ? 1.5 : 0)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius, style: .continuous)
				.strokeBorder(
					isDraggedPlaceholder
						? LinearGradient(
							colors: [
								colors.isDark ? Color.white.opacity(0.32) : Color.accentColor.opacity(0.38),
								colors.isDark ? Color.white.opacity(0.32) : Color.accentColor.opacity(0.38)
							],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
						: activeBorderGradient,
					lineWidth: isDraggedPlaceholder ? 1.25 : (isHighlightedActive ? 1.25 : 0)
				)
		)
		.opacity(isDraggedElsewhere ? 0.45 : 1.0)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isActive)
		.onDrag {
			model.beginDrag(item.id)
		} preview: {
			SidebarDragPreviewTile(
				favicon: item.favicon,
				customIconName: item.iconName,
				fallbackTitle: item.title.isEmpty ? hostDisplay : item.title,
				isFavoriteStyle: true,
				colors: colors
			)
		}
		.modifier(SidebarDragLifecycle(model: model))
		.popover(item: $activePopover, arrowEdge: .bottom) { popover in
			Group {
				switch popover {
				case .rename:
					VStack(alignment: .leading, spacing: 8) {
						Text("Rename Favorite")
							.font(.system(size: 12, weight: .semibold))
						TextField("Title", text: $draftTitle)
							.textFieldStyle(.roundedBorder)
							.frame(width: 190)
							.onSubmit { commitRename() }
						HStack {
							Spacer()
							Button("Cancel") { activePopover = nil }
							Button("Save") { commitRename() }
								.keyboardShortcut(.defaultAction)
						}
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
				case .editURL:
					SidebarEditPinnedURLPopover(
						draftURL: $draftAnchorURL,
						isPresented: Binding(
							get: { activePopover == .editURL },
							set: { if !$0 { activePopover = nil } }
						)
					) { updatedURL in
						model.setAnchorURL(item.id, anchorURL: updatedURL)
					}
				}
			}
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.contextMenu {
			Button("Copy Link") { model.copyItemLink(item.id) }
				.disabled(SidebarHeaderView.isBlankOrEmptyURL(item.urlString))
			SidebarShareMenu(urlString: item.urlString)
			Divider()
			Button("Change Icon…") {
				draftIcon = item.iconName ?? ""
				activePopover = .icon
			}
			Button("Rename…") {
				draftTitle = item.title
				activePopover = .rename
			}
			Button(item.isMuted ? "Unmute" : "Mute") {
				model.toggleMute(item.id)
			}
			.disabled(!canMute)
			Menu("Edit Pinned Page") {
				Button("Edit Pinned URL…") {
					draftAnchorURL = item.anchorURL ?? item.urlString
					activePopover = .editURL
				}
				Button("Reset to Pinned URL") { model.resetToAnchor(item.id) }
					.disabled(!item.isAwayFromAnchor || item.anchorURL == nil || item.anchorURL?.isEmpty == true)
				Button("Replace Pinned URL") { model.replaceAnchorURL(item.id) }
					.disabled(!item.isAwayFromAnchor)
			}
			Divider()
			Button("Duplicate") { model.duplicateItem(item.id) }
			Menu("Move to") {
				Button("Pinned") { model.demoteFromFavorite(item.id, toSection: .pinned) }
				Button("Today") { model.demoteFromFavorite(item.id, toSection: .today) }
				let folders = model.availableMoveTargetFolders(excluding: item.id)
				if !folders.isEmpty {
					Divider()
					ForEach(folders) { folder in
						Button(folder.title.isEmpty ? "Folder" : folder.title) {
							model.demoteFromFavorite(item.id, toSection: .pinned, parentFolderID: folder.id)
						}
					}
				}
				let otherSpaces = model.sameProfileOtherSpaces()
				if !otherSpaces.isEmpty {
					Divider()
					ForEach(otherSpaces) { space in
						Button {
							model.moveItem(item.id, toSpace: space.id, section: .pinned)
						} label: {
							Label {
								Text(space.name)
							} icon: {
								Image(nsImage: SidebarSpaceMenuIconImage.image(for: space))
							}
						}
					}
				}
			}
			Divider()
			if item.isLive {
				Button("Close Tab") { model.closeItem(id: item.id) }
			}
			Button("Remove Favorite") { model.removeFavoriteItem(item.id) }
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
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
		let target = resolvedTarget(for: info)
		return model.acceptDrop(
			providers: info.itemProviders(for: [SidebarViewModel.dragType]),
			target: target
		)
	}

	private func updateTarget(_ info: DropInfo) {
		model.favoritesGridDragUpdated(target: resolvedTarget(for: info))
	}

	private func resolvedTarget(for info: DropInfo) -> SidebarDropTarget? {
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else { return nil }
		let candidate = SidebarFavoritesGridView.dropTarget(
			at: info.location,
			containerWidth: max(1, containerWidth),
			favorites: model.favorites,
			draggedItemID: draggedID
		)
		return model.canDrop(draggedID, at: candidate) ? candidate : nil
	}
}
