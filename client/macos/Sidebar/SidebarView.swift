import AppKit
import SwiftUI

struct SidebarView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var favoritesSectionAnimationKey: String {
		"\(model.shouldShowEmptyFavoritesDropZone)|\(model.favorites.isEmpty)|\(model.favorites.count)|\(model.isTargetingFavorites)"
	}

	private var allowsFavoritesSectionAnimation: Bool {
		!reduceMotion && (model.snapshot.animated || model.hasActiveDrag)
	}

	var body: some View {
		Group {
			if model.isLibraryPresented {
				SidebarLibraryView(model: model, isPresented: $model.isLibraryPresented)
			} else {
				ZStack(alignment: .bottomLeading) {
					VStack(spacing: 0) {
						SidebarHeaderView(model: model)
						if model.isCreatingSpace {
							SidebarCreateSpaceView(model: model)
						} else {
							SidebarFavoritesGridView(model: model)
							SidebarSpaceHeaderView(model: model)
							SidebarTabListView(model: model)
								.padding(.top, 2)
						}
						SidebarSpaceSwitcherView(model: model)
					}
					.animation(
						allowsFavoritesSectionAnimation ? .spring(response: 0.28, dampingFraction: 0.86) : nil,
						value: favoritesSectionAnimationKey
					)

					if model.isLibraryHoverStackPresented
						&& !model.isCreatingSpace
						&& !model.snapshot.stackDownloads.isEmpty {
						SidebarDownloadsStackView(model: model)
							.padding(.bottom, 34)
							.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
					}
				}
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.isLibraryHoverStackPresented)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.background(Color.clear)
		.ignoresSafeArea(.container)
		.coordinateSpace(name: "sidebar-root")
		.onPreferenceChange(FolderRowFramePreferenceKey.self) { frames in
			model.updateFolderRowFrames(frames)
		}
		.onPreferenceChange(SpaceHeaderFramePreferenceKey.self) { frame in
			model.updateSpaceHeaderFrame(frame)
		}
		.onHover { inside in
			if !inside && !model.hasActiveDrag {
				model.dropTarget = nil
			}
			if !inside {
				model.libraryButtonHoverChanged(false)
				model.libraryHoverStackHoverChanged(false)
			}
		}
	}
}

struct SidebarIconButton: View {
	let symbol: String
	let label: String
	let foreground: NSColor
	let hoverFill: NSColor
	var symbolSize: CGFloat = 14
	var enabled = true
	var arcTooltip: ArcTooltipContent? = nil
	var onHoverChanged: ((Bool) -> Void)? = nil
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	var body: some View {
		let button = Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: .regular))
				.foregroundColor(Color(nsColor: foreground))
				.opacity(enabled ? 1 : 0.35)
				.frame(width: 24, height: 24)
				.contentShape(RoundedRectangle(cornerRadius: 6))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.disabled(!enabled)
		.background(RoundedRectangle(cornerRadius: 6).fill(hovered && enabled ? Color(nsColor: hoverFill) : .clear))
		.onHover { inside in
			hovered = inside
			onHoverChanged?(inside)
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.accessibilityLabel(Text(label))

		if let arcTooltip {
			button
				.arcPillTooltip(arcTooltip, isHovered: hovered, enabled: enabled)
		} else {
			button
				.help(label)
		}
	}
}

struct SidebarFavicon: View {
	let image: NSImage?
	let fallback: String
	let tint: NSColor

	var body: some View {
		Group {
			if let image {
				Image(nsImage: image)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.clipShape(RoundedRectangle(cornerRadius: 4))
			} else {
				Image(systemName: fallback)
					.font(.system(size: 13.5))
					.foregroundColor(Color(nsColor: tint))
			}
		}
		.frame(width: 16, height: 16)
		.accessibilityHidden(true)
	}
}
