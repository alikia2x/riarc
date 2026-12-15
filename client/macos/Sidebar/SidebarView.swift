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
							SidebarSpaceSlideViewport(model: model)
						}
						SidebarSpaceSwitcherView(model: model)
					}
					.animation(
						allowsFavoritesSectionAnimation ? .spring(response: 0.28, dampingFraction: 0.86) : nil,
						value: favoritesSectionAnimationKey
					)

					if model.isLibraryHoverStackPresented
						&& !model.isCreatingSpace
						&& !model.quickStackItems.isEmpty {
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
		.onPreferenceChange(SpaceSwitcherButtonFramePreferenceKey.self) { frames in
			model.updateSpaceSwitcherButtonFrames(frames)
		}
		.onPreferenceChange(SidebarTabListContentOriginPreferenceKey.self) { minY in
			model.updateTabListScrollOffset(minY)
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

struct SidebarSpaceSlideViewport: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var animatedSlideToken: UInt64 = 0
	@State private var slideProgress: CGFloat = 1.0

	static func slideOffsets(
		direction: SidebarSpaceSlideDirection,
		width: CGFloat,
		progress: CGFloat
	) -> (outgoing: CGFloat, incoming: CGFloat) {
		let clamped = min(1, max(0, progress))
		switch direction {
		case .forward:
			return (outgoing: -width * clamped, incoming: width * (1 - clamped))
		case .backward:
			return (outgoing: width * clamped, incoming: -width * (1 - clamped))
		case .none:
			return (outgoing: 0, incoming: 0)
		}
	}

	var body: some View {
		GeometryReader { proxy in
			let width = max(1, proxy.size.width)
			let activeSlide = reduceMotion ? nil : model.activeSpaceSlide
			let effectiveProgress: CGFloat = {
				guard let activeSlide else { return 1.0 }
				return animatedSlideToken == activeSlide.token ? slideProgress : 0.0
			}()
			let offsets = activeSlide.map {
				Self.slideOffsets(direction: $0.direction, width: width, progress: effectiveProgress)
			} ?? (outgoing: 0, incoming: 0)

			ZStack(alignment: .top) {
				if let slide = activeSlide, slide.profileChanged {
					VStack(spacing: 0) {
						SidebarFavoritesGridView(model: slide.outgoingModel)
						SidebarSpaceHeaderView(model: slide.outgoingModel)
						SidebarTabListView(model: slide.outgoingModel)
							.padding(.top, 2)
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
					.offset(x: offsets.outgoing)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
					.transformPreference(FolderRowFramePreferenceKey.self) { $0 = [:] }
					.transformPreference(SpaceHeaderFramePreferenceKey.self) { $0 = nil }
					.transformPreference(SidebarTabListContentOriginPreferenceKey.self) { $0 = nil }
				}

				VStack(spacing: 0) {
					SidebarFavoritesGridView(model: model)
						.offset(x: (activeSlide?.profileChanged == true) ? offsets.incoming : 0)

					ZStack(alignment: .top) {
						if let slide = activeSlide, !slide.profileChanged {
							VStack(spacing: 0) {
								SidebarSpaceHeaderView(model: slide.outgoingModel)
								SidebarTabListView(model: slide.outgoingModel)
									.padding(.top, 2)
							}
							.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
							.offset(x: offsets.outgoing)
							.allowsHitTesting(false)
							.accessibilityHidden(true)
							.transformPreference(FolderRowFramePreferenceKey.self) { $0 = [:] }
							.transformPreference(SpaceHeaderFramePreferenceKey.self) { $0 = nil }
							.transformPreference(SidebarTabListContentOriginPreferenceKey.self) { $0 = nil }
						}

						VStack(spacing: 0) {
							SidebarSpaceHeaderView(model: model)
							SidebarTabListView(model: model)
								.padding(.top, 2)
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
						.offset(x: activeSlide != nil ? offsets.incoming : 0)
					}
					.clipped()
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
			}
			.clipped()
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.onValueChange(of: model.activeSpaceSlide?.token) { newToken in
			guard let token = newToken, !reduceMotion else { return }
			animatedSlideToken = token
			var instant = Transaction()
			instant.disablesAnimations = true
			withTransaction(instant) {
				slideProgress = 0.0
			}
			let duration = max(0.05, model.spaceSlideDuration)
			DispatchQueue.main.async {
				guard model.activeSpaceSlide?.token == token else { return }
				withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)) {
					slideProgress = 1.0
				}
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
	var buttonSize: CGFloat = 24
	var cornerRadius: CGFloat = 6
	var enabled = true
	var isActive = false
	var activeFill: NSColor? = nil
	var arcTooltip: ArcTooltipContent? = nil
	var onHoverChanged: ((Bool) -> Void)? = nil
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var backgroundColor: Color {
		guard enabled else { return .clear }
		if hovered {
			return Color(nsColor: hoverFill)
		}
		if isActive {
			return Color(nsColor: activeFill ?? hoverFill)
		}
		return .clear
	}

	var body: some View {
		let pillShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
		let button = Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: .regular))
				.foregroundColor(Color(nsColor: foreground))
				.opacity(enabled ? 1 : 0.35)
				.frame(width: buttonSize, height: buttonSize)
				.contentShape(pillShape)
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.disabled(!enabled)
		.background(pillShape.fill(backgroundColor))
		.onHover { inside in
			hovered = inside
			onHoverChanged?(inside)
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered || isActive)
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
