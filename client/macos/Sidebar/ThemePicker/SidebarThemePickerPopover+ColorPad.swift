import SwiftUI

extension SidebarThemePickerPopover {
	private var appearanceModeBar: some View {
		HStack(spacing: 8) {
			appearanceButton(symbol: "sparkles", label: "Automatic Appearance", mode: nil)
			appearanceButton(symbol: "sun.max.fill", label: "Light Appearance", mode: "light")
			appearanceButton(symbol: "moon.stars.fill", label: "Dark Appearance", mode: "dark")
		}
	}

	private func appearanceButton(symbol: String, label: String, mode: String?) -> some View {
		let isSelected = (theme.appearance?.lowercased() == mode?.lowercased())
		let isHovered = mode == nil ? isHoveringAuto : (hoveredAppearanceMode == mode)
		let fillOpacity: Double = {
			if isSelected {
				return panelIsDark ? 0.20 : 0.12
			}
			if isHovered {
				return panelIsDark ? 0.12 : 0.07
			}
			return 0.0
		}()
		return Button {
			var updated = theme
			updated.appearance = mode
			applyLiveUpdate(updated)
		} label: {
			Image(systemName: symbol)
				.font(.system(size: 13.5, weight: .medium))
				.foregroundColor(foregroundInk.opacity(isSelected ? 0.92 : (isHovered ? 0.80 : 0.60)))
				.frame(width: 28, height: 28)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(foregroundInk.opacity(fillOpacity))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovering in
			if mode == nil {
				isHoveringAuto = hovering
			} else if hovering {
				hoveredAppearanceMode = mode
			} else if hoveredAppearanceMode == mode {
				hoveredAppearanceMode = nil
			}
		}
		.arcPillTooltip(ArcTooltipContent(title: label), isHovered: isHovered)
		.accessibilityLabel(Text(label))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}

	var colorPad: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let centers = rig.points(in: size)
			let hasColor = !rig.stops.isEmpty
			let topBarRect = CGRect(x: size.width / 2 - 56, y: 4, width: 112, height: 38)
			let bottomBarRect = CGRect(x: size.width / 2 - 40, y: size.height - 42, width: 80, height: 38)
			let handleCoversTopBar = centers.contains { topBarRect.insetBy(dx: -14, dy: -14).contains($0) }
			let handleCoversBottomBar = centers.contains { bottomBarRect.insetBy(dx: -14, dy: -14).contains($0) }

			ZStack {
				ZStack {
					RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous)
						.fill(panelIsDark ? Color.white.opacity(0.045) : Color.black.opacity(0.036))

					MonochromePaperDotGrid(isDark: panelIsDark)
						.equatable()
						.clipShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
				}
				.contentShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
				.onContinuousHover { phase in
					switch phase {
					case .active(let location):
						overHandle = hasColor && rig.hitHandleIndex(at: location, in: size) != nil
					case .ended:
						overHandle = false
					}
					updateCursor()
				}
				.gesture(
					DragGesture(minimumDistance: 0)
						.onChanged { drag in
							handlePadDrag(drag, size: size)
						}
						.onEnded { _ in
							rig.endDrag()
							isDraggingPad = false
							updateCursor()
						}
				)
				.zIndex(0)

				VStack {
					appearanceModeBar
						.padding(.top, 10)
						.allowsHitTesting(!handleCoversTopBar && !isDraggingPad)

					Spacer(minLength: 0)

					stopControlBar(padSize: size)
						.padding(.bottom, 10)
						.allowsHitTesting(!handleCoversBottomBar && !isDraggingPad)
				}
				.zIndex(1)

				if hasColor {
					ForEach(Array(zip(rig.stops, stopIDs).enumerated()), id: \.element.1) { index, pair in
						let stop = pair.0
						let stopID = pair.1
						let center = centers.indices.contains(index) ? centers[index] : CGPoint(x: size.width / 2, y: size.height / 2)
						let isActive = index == rig.activeIndex
						let isGrabbed = isDraggingPad && isActive
						let diameter = isActive ? Self.primaryHandleDiameter : Self.secondaryHandleDiameter
						let ringWidth: CGFloat = isActive ? 3.5 : 2.75
						let emergeFrom = bornStop.flatMap { $0.id == stopID ? $0.from : nil }
						let rgba = stop.rgba

						Circle()
							.fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue))
							.frame(width: diameter, height: diameter)
							.overlay(
								Circle()
									.strokeBorder(Color.white, lineWidth: ringWidth)
							)
							.overlay(
								Circle()
									.strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
									.padding(-0.5)
							)
							.shadow(
								color: Color.black.opacity(isActive ? 0.22 : 0.18),
								radius: isActive ? 4.5 : 3.5,
								x: 0,
								y: isActive ? 2 : 1.5
							)
							.scaleEffect(isGrabbed ? 1.06 : 1.0)
							.animation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : Self.promotionSpring, value: isActive)
							.animation((reduceMotion || ArcMotion.shouldReduceMotion) ? nil : .spring(response: 0.16, dampingFraction: 0.72), value: isGrabbed)
							.position(center)
							.allowsHitTesting(false)
							.zIndex(isActive ? 3 : 2)
							.transition(
								.asymmetric(
									insertion: emergeFrom.map { origin in
										AnyTransition.modifier(
											active: HandleEmergeModifier(
												offset: CGSize(
													width: origin.x - center.x,
													height: origin.y - center.y
												),
												scale: 0.72
											),
											identity: HandleEmergeModifier(offset: .zero, scale: 1.0)
										)
									} ?? AnyTransition.opacity.animation(nil),
									removal: AnyTransition.opacity.animation(nil)
								)
							)
					}
				}
			}
			.clipShape(RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
		}
	}

	private func stopControlBar(padSize: CGSize) -> some View {
		let canRemove = !rig.stops.isEmpty
		let canAdd = rig.stops.count < 3
		return HStack(spacing: 8) {
			Button {
				removeSelectedOrLastStop()
			} label: {
				Image(systemName: "minus")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(foregroundInk.opacity(canRemove ? 0.72 : 0.26))
					.frame(width: 28, height: 28)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(
								foregroundInk.opacity(
									canRemove && hoveredStopControl == .remove
										? (panelIsDark ? 0.14 : 0.09)
										: 0.0
								)
							)
					)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(!canRemove)
			.onHover { hovering in
				if hovering {
					hoveredStopControl = .remove
				} else if hoveredStopControl == .remove {
					hoveredStopControl = nil
				}
			}
			.help("Remove Color Stop")
			.accessibilityLabel(Text("Remove Color Stop"))

			Button {
				addHarmoniousStop(in: padSize)
			} label: {
				Image(systemName: "plus")
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(foregroundInk.opacity(canAdd ? 0.72 : 0.26))
					.frame(width: 28, height: 28)
					.background(
						RoundedRectangle(cornerRadius: 6, style: .continuous)
							.fill(
								foregroundInk.opacity(
									canAdd && hoveredStopControl == .add
										? (panelIsDark ? 0.14 : 0.09)
										: 0.0
								)
							)
					)
					.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
			}
			.buttonStyle(.plain)
			.focusable(false)
			.disabled(!canAdd)
			.onHover { hovering in
				if hovering {
					hoveredStopControl = .add
				} else if hoveredStopControl == .add {
					hoveredStopControl = nil
				}
			}
			.help("Add Color Stop")
			.accessibilityLabel(Text("Add Color Stop"))
		}
	}
}

// MARK: - Subtle Monochrome Neutral Micro-Dot Paper Grid

private struct MonochromePaperDotGrid: View, Equatable {
	let isDark: Bool

	var body: some View {
		Canvas { context, size in
			let pitch: CGFloat = 4.8
			let dotRadius: CGFloat = 0.65
			let dotColor = isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
			let startX = pitch / 2
			let startY = pitch / 2

			var path = Path()
			var y = startY
			while y < size.height {
				var x = startX
				while x < size.width {
					path.addEllipse(
						in: CGRect(
							x: x - dotRadius,
							y: y - dotRadius,
							width: dotRadius * 2,
							height: dotRadius * 2
						)
					)
					x += pitch
				}
				y += pitch
			}
			context.fill(path, with: .color(dotColor))
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct HandleEmergeModifier: ViewModifier {
	let offset: CGSize
	let scale: CGFloat

	func body(content: Content) -> some View {
		content
			.scaleEffect(scale)
			.offset(offset)
	}
}
