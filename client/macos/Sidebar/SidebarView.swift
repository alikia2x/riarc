import AppKit
import SwiftUI

struct SidebarView: View {
	static let libraryTransitionDuration: TimeInterval = 0.24

	static func libraryTransitionAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: libraryTransitionDuration, bounce: 0.0)
		}
		return .spring(response: libraryTransitionDuration, dampingFraction: 1.0)
	}

	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		ZStack {
			if model.isLibraryPresented {
				SidebarLibraryView(model: model, isPresented: $model.isLibraryPresented)
					.transition(
						reduceMotion
							? .identity
							: .move(edge: .leading).combined(with: .opacity)
					)
			} else {
				let miniPlayerItem = model.isCreatingSpace ? nil : model.miniPlayerItem
				GeometryReader { proxy in
					ZStack(alignment: .bottomLeading) {
						VStack(spacing: 0) {
							SidebarHeaderView(model: model)
							ZStack {
								if model.isCreatingSpace {
									SidebarCreateSpaceView(model: model)
										.transition(
											reduceMotion
												? .identity
												: .move(edge: .trailing).combined(with: .opacity)
										)
								} else {
									SidebarSpaceSlideViewport(model: model)
										.transition(
											reduceMotion
												? .identity
												: .move(edge: .leading).combined(with: .opacity)
										)
								}
							}
							.clipped()
							.animation(
								reduceMotion ? nil : SidebarCreateSpaceView.presentationAnimation(),
								value: model.isCreatingSpace
							)
							if miniPlayerItem != nil {
								Color.clear
									.frame(height: SidebarMiniPlayerView.restingSlotHeight)
							}
							Color.clear
								.frame(height: SidebarSpaceSwitcherView.height)
						}

						if let miniPlayerItem {
							SidebarMiniPlayerView(model: model, item: miniPlayerItem)
								.padding(.bottom, SidebarSpaceSwitcherView.height + SidebarMiniPlayerView.bottomSpacing)
								.transition(
									reduceMotion
										? .identity
										: .move(edge: .bottom).combined(with: .opacity)
								)
						}

						if model.isLibraryHoverStackPresented
							&& !model.isCreatingSpace
							&& !model.quickStackItems.isEmpty {
							SidebarDownloadsStackView(model: model)
								.transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 10)))
						}

						SidebarSpaceSwitcherView(model: model)

						if model.isPlusPopoverPresented && !model.isCreatingSpace {
							Color.clear
								.contentShape(Rectangle())
								.onTapGesture {
									if reduceMotion {
										model.isPlusPopoverPresented = false
									} else {
										withAnimation(SidebarPlusActionPopover.transitionAnimation()) {
											model.isPlusPopoverPresented = false
										}
									}
								}
								.padding(.bottom, SidebarSpaceSwitcherView.height)

							VStack {
								Spacer(minLength: 0)
								HStack {
									Spacer(minLength: 0)
									SidebarPlusActionPopover(model: model, sidebarWidth: proxy.size.width)
								}
								.padding(.trailing, SidebarAppearance.outerHorizontalPadding)
								.padding(.bottom, SidebarSpaceSwitcherView.height + 2)
							}
							.transition(
								reduceMotion
									? .identity
									: .scale(scale: 0.88, anchor: .bottomTrailing).combined(with: .opacity)
							)
						}
					}
					.animation(reduceMotion ? nil : SidebarMiniPlayerView.visibilityAnimation(), value: miniPlayerItem?.itemID)
					.animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.isLibraryHoverStackPresented)
					.animation(reduceMotion ? nil : SidebarPlusActionPopover.transitionAnimation(), value: model.isPlusPopoverPresented)
				}
				.transition(
					reduceMotion
						? .identity
						: .move(edge: .trailing).combined(with: .opacity)
				)
			}
		}
		.clipped()
		.animation(reduceMotion ? nil : Self.libraryTransitionAnimation(), value: model.isLibraryPresented)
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

private struct HorizontalSlideClipShape: Shape {
	let verticalBleed: CGFloat = 24

	func path(in rect: CGRect) -> Path {
		Path(CGRect(
			x: rect.minX,
			y: rect.minY - verticalBleed,
			width: rect.width,
			height: rect.height + verticalBleed * 2
		))
	}
}

struct SidebarSpaceSlideViewport: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var animatedSlideToken: UInt64 = 0
	@State private var launchedSlideToken: UInt64 = 0
	@State private var cameraPosition: CGFloat = 0
	@State private var outgoingSlot: CGFloat = 0
	@State private var incomingSlot: CGFloat = 0

	static func slideAnimation(duration: TimeInterval) -> Animation {
		let clamped = max(0.05, duration)
		if #available(macOS 14.0, *) {
			return .spring(duration: clamped, bounce: 0.0)
		}
		return .spring(response: clamped, dampingFraction: 1.0)
	}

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

	static func stripOffsets(
		outgoingSlot: CGFloat,
		incomingSlot: CGFloat,
		cameraPosition: CGFloat,
		width: CGFloat
	) -> (outgoing: CGFloat, incoming: CGFloat) {
		(
			outgoing: (outgoingSlot - cameraPosition) * width,
			incoming: (incomingSlot - cameraPosition) * width
		)
	}

	private var activeProfileID: UUID? {
		model.snapshot.activeProfile?.id ?? model.snapshot.activeSpace?.profileID
	}

	private var activeSpaceID: UUID? {
		model.snapshot.activeSpaceID
	}

	private func resolvedSlots(for slide: SidebarSpaceSlideTransition) -> (outgoing: CGFloat, incoming: CGFloat) {
		if animatedSlideToken == slide.token {
			return (outgoingSlot, incomingSlot)
		}
		let baseSlot = (launchedSlideToken == animatedSlideToken) ? incomingSlot : cameraPosition
		let delta: CGFloat = slide.direction == .forward ? 1 : (slide.direction == .backward ? -1 : 0)
		return (outgoing: baseSlot, incoming: baseSlot + delta)
	}

	var body: some View {
		GeometryReader { proxy in
			let width = max(1, proxy.size.width)
			let activeSlide = reduceMotion ? nil : model.activeSpaceSlide
			let offsets: (outgoing: CGFloat, incoming: CGFloat) = {
				guard let activeSlide else { return (outgoing: 0, incoming: 0) }
				let slots = resolvedSlots(for: activeSlide)
				return Self.stripOffsets(
					outgoingSlot: slots.outgoing,
					incomingSlot: slots.incoming,
					cameraPosition: cameraPosition,
					width: width
				)
			}()

			ZStack(alignment: .top) {
				if let slide = activeSlide, slide.profileChanged {
					VStack(spacing: 0) {
						SidebarFavoritesGridView(model: slide.outgoingModel, availableWidth: width)
						SidebarSpaceHeaderView(model: slide.outgoingModel, isOutgoingTransition: true)
						SidebarTabListView(model: slide.outgoingModel)
							.padding(.top, 2)
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
					.compositingGroup()
					.offset(x: offsets.outgoing)
					.id("outgoing-profile-\(slide.token)")
					.transition(.identity)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
					.transformPreference(FolderRowFramePreferenceKey.self) { $0 = [:] }
					.transformPreference(SpaceHeaderFramePreferenceKey.self) { $0 = nil }
					.transformPreference(SidebarTabListContentOriginPreferenceKey.self) { $0 = nil }
				}

				VStack(spacing: 0) {
					SidebarFavoritesGridView(model: model, availableWidth: width)
						.compositingGroup()
						.offset(x: (activeSlide?.profileChanged == true) ? offsets.incoming : 0)
						.id(activeProfileID)
						.transition(.identity)

					ZStack(alignment: .top) {
						if let slide = activeSlide, !slide.profileChanged {
							VStack(spacing: 0) {
								SidebarSpaceHeaderView(model: slide.outgoingModel, isOutgoingTransition: true)
								SidebarTabListView(model: slide.outgoingModel)
									.padding(.top, 2)
							}
							.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
							.compositingGroup()
							.offset(x: offsets.outgoing)
							.id("outgoing-space-\(slide.token)")
							.transition(.identity)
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
						.compositingGroup()
						.offset(x: activeSlide != nil ? offsets.incoming : 0)
						.id(activeSpaceID)
						.transition(.identity)
					}
					.clipShape(HorizontalSlideClipShape())
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
			}
			.clipShape(HorizontalSlideClipShape())
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.onValueChange(of: model.activeSpaceSlide?.token) { newToken in
			guard let token = newToken,
			      let slide = model.activeSpaceSlide,
			      slide.token == token,
			      !reduceMotion else {
				if newToken == nil {
					var instant = Transaction()
					instant.disablesAnimations = true
					withTransaction(instant) {
						cameraPosition = incomingSlot
					}
				}
				return
			}
			let baseSlot = (launchedSlideToken == animatedSlideToken) ? incomingSlot : cameraPosition
			let delta: CGFloat = slide.direction == .forward ? 1 : (slide.direction == .backward ? -1 : 0)
			let nextOutgoing = baseSlot
			let nextIncoming = baseSlot + delta
			var instant = Transaction()
			instant.disablesAnimations = true
			withTransaction(instant) {
				animatedSlideToken = token
				outgoingSlot = nextOutgoing
				incomingSlot = nextIncoming
			}
			let duration = max(0.05, model.spaceSlideDuration)
			DispatchQueue.main.async {
				guard model.activeSpaceSlide?.token == token else { return }
				launchedSlideToken = token
				let anim = Self.slideAnimation(duration: duration)
				if #available(macOS 14.0, *) {
					withAnimation(anim, completionCriteria: .logicallyComplete) {
						cameraPosition = nextIncoming
					} completion: {
						model.completeSpaceSlide(token: token)
					}
				} else {
					withAnimation(anim) {
						cameraPosition = nextIncoming
					}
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
	var symbolWeight: Font.Weight = .medium
	var buttonSize: CGFloat = 24
	var cornerRadius: CGFloat = 6
	var enabled = true
	var arcTooltip: ArcTooltipContent? = nil
	var tooltipPlacement: ArcTooltipPlacement = .below
	var onHoverChanged: ((Bool) -> Void)? = nil
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var backgroundColor: Color {
		guard enabled, hovered else { return .clear }
		return Color(nsColor: hoverFill)
	}

	var body: some View {
		let pillShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
		let button = Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: symbolWeight))
				.foregroundColor(Color(nsColor: foreground))
				.opacity(enabled ? 1 : 0.35)
				.frame(width: buttonSize, height: buttonSize)
				.contentShape(pillShape)
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.disabled(!enabled)
		.background(
			pillShape
				.fill(backgroundColor)
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		)
		.onHover { inside in
			hovered = inside
			onHoverChanged?(inside)
		}
		.accessibilityLabel(Text(label))

		if let arcTooltip {
			button
				.arcPillTooltip(arcTooltip, isHovered: hovered, enabled: enabled, placement: tooltipPlacement)
		} else {
			button
		}
	}
}

struct SidebarFavicon: View {
	static let restingFallbackSymbol = "globe"
	static let restingFallbackOpacity: Double = 0.55
	static let restingFallbackWeight: Font.Weight = .regular
	static let favoriteRestingSymbolSize: CGFloat = 15
	static let tabRestingSymbolSize: CGFloat = 13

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
					.font(.system(size: Self.tabRestingSymbolSize, weight: Self.restingFallbackWeight))
					.foregroundColor(Color(nsColor: tint).opacity(Self.restingFallbackOpacity))
			}
		}
		.frame(width: 16, height: 16)
		.accessibilityHidden(true)
	}
}
