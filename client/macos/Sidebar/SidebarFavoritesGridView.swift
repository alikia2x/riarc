import AppKit
import SwiftUI

struct SidebarFavoritesGridView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@State private var containerWidth: CGFloat = 260

	static let gridColumnCount = 3

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var columnCount: Int {
		Self.gridColumnCount
	}

	var body: some View {
		Group {
			if !model.favorites.isEmpty || model.hasActiveDrag {
				VStack(spacing: 6) {
					if model.favorites.isEmpty {
						RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius)
							.strokeBorder(
								model.dropTarget == .endOfSection(.favorite, parentFolderID: nil)
									? Color.accentColor
									: Color(nsColor: colors.border),
								style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
							)
							.frame(height: SidebarAppearance.favoriteTileHeight)
							.overlay(
								HStack(spacing: 6) {
									Image(systemName: "star")
										.font(.system(size: 12))
									Text("Drop to Favorite")
										.font(.system(size: 11.5, weight: .medium))
								}
								.foregroundColor(Color(nsColor: colors.mutedText))
							)
							.contentShape(Rectangle())
							.onDrop(of: [SidebarViewModel.dragType],
							        delegate: FavoriteSectionDropDelegate(model: model))
					} else {
						let spacing = SidebarAppearance.favoriteGridSpacing
						let columns = Array(
							repeating: GridItem(.flexible(minimum: 42), spacing: spacing),
							count: columnCount
						)
						let tileWidth = max(44, (containerWidth - CGFloat(columnCount - 1) * spacing) / CGFloat(columnCount))
						LazyVGrid(columns: columns, spacing: spacing) {
							ForEach(model.favorites) { favorite in
								SidebarFavoriteTileView(
									item: favorite,
									tileWidth: tileWidth,
									model: model
								)
							}
						}
					}
				}
				.padding(.horizontal, 10)
				.padding(.bottom, 8)
				.background(
					GeometryReader { proxy in
						Color.clear
							.onAppear { containerWidth = proxy.size.width }
							.onValueChange(of: proxy.size.width) { newWidth in
								containerWidth = newWidth
							}
					}
				)
			}
		}
	}
}

private struct SidebarFavoriteTileView: View {
	let item: SidebarFavoriteItem
	let tileWidth: CGFloat
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var hovered = false
	@State private var showingRename = false
	@State private var draftTitle = ""

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var isActive: Bool {
		model.snapshot.activeItemID == item.id
	}

	private var isHighlightedActive: Bool {
		isActive && model.snapshot.commandBarFocusTarget != .newTab
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var fillColor: NSColor {
		if isHighlightedActive {
			return SidebarAppearance.favoriteActiveFill(for: activeTheme, colors: colors)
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

	var body: some View {
		ZStack(alignment: .topTrailing) {
			Button {
				model.selectItem(id: item.id)
			} label: {
				ZStack {
					if let favicon = item.favicon {
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 18, height: 18)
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
				.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius))
			}
			.buttonStyle(PlainButtonStyle())
			.focusable(false)
			.accessibilityLabel(Text(item.title.isEmpty ? hostDisplay : item.title))
			.accessibilityAddTraits(isActive ? .isSelected : [])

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
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius)
				.fill(Color(nsColor: fillColor))
		)
		.shadow(
			color: isHighlightedActive ? Color.black.opacity(colors.isDark ? 0.24 : 0.08) : .clear,
			radius: isHighlightedActive ? 4 : 0,
			x: 0,
			y: isHighlightedActive ? 1 : 0
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.favoriteTileRadius)
				.strokeBorder(
					isHighlightedActive ? Color(nsColor: colors.border).opacity(0.45) : Color.clear,
					lineWidth: isHighlightedActive ? 0.5 : 0
				)
		)
		.overlay(
			FavoriteDropIndicator(
				leading: model.dropTarget == .before(item.id),
				trailing: model.dropTarget == .after(item.id)
			)
		)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isActive)
		.onDrag {
			return model.beginDrag(item.id)
		}
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType],
		        delegate: FavoriteTileDropDelegate(model: model, itemID: item.id, tileWidth: tileWidth))
		.popover(isPresented: $showingRename, arrowEdge: .bottom) {
			VStack(alignment: .leading, spacing: 8) {
				Text("Rename Favorite")
					.font(.system(size: 12, weight: .semibold))
				TextField("Title", text: $draftTitle)
					.textFieldStyle(.roundedBorder)
					.frame(width: 190)
					.onSubmit { commitRename() }
				HStack {
					Spacer()
					Button("Cancel") { showingRename = false }
					Button("Save") { commitRename() }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(10)
		}
		.contextMenu {
			Button("Reset to Anchor") { model.resetToAnchor(item.id) }
				.disabled(item.anchorURL == nil || item.anchorURL?.isEmpty == true)
			Button("Replace Pinned URL") { model.replaceAnchorURL(item.id) }
			Divider()
			Button("Move to Pinned") { model.demoteFromFavorite(item.id, toSection: .pinned) }
			Button("Unpin to Today") { model.demoteFromFavorite(item.id, toSection: .today) }
			Divider()
			Button("Rename…") {
				draftTitle = item.title
				showingRename = true
			}
			Button(item.isLive ? "Unload Tab" : "Close") { model.closeItem(id: item.id) }
				.disabled(!item.isLive)
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingRename = false
		}
	}

	private func commitRename() {
		showingRename = false
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		model.renameItem(item.id, customTitle: trimmed.isEmpty ? nil : trimmed)
	}
}

private struct FavoriteDropIndicator: View {
	let leading: Bool
	let trailing: Bool

	var body: some View {
		HStack {
			RoundedRectangle(cornerRadius: 1.5)
				.fill(Color.accentColor)
				.frame(width: 3)
				.opacity(leading ? 1 : 0)
			Spacer()
			RoundedRectangle(cornerRadius: 1.5)
				.fill(Color.accentColor)
				.frame(width: 3)
				.opacity(trailing ? 1 : 0)
		}
		.padding(.vertical, 4)
		.allowsHitTesting(false)
	}
}

private struct FavoriteTileDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let itemID: UUID
	let tileWidth: CGFloat

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		updateTarget(info)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		let fraction = min(1, max(0, info.location.x / max(1, tileWidth)))
		let target = model.target(for: itemID, verticalFraction: fraction)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		let fraction = min(1, max(0, info.location.x / max(1, tileWidth)))
		model.dropTarget = model.target(for: itemID, verticalFraction: fraction)
	}
}

private struct FavoriteSectionDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.dropTarget = model.targetForSectionEnd(.favorite)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.dropTarget = model.targetForSectionEnd(.favorite)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		let target = model.targetForSectionEnd(.favorite)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}
}
