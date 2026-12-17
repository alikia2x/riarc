import AppKit
import SwiftUI

struct SidebarSpaceSwitcherView: View {
	static let topPadding: CGFloat = 4
	static let bottomPadding: CGFloat = 8
	static let height: CGFloat = 40

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var libraryButtonHovered = false
	@State private var plusButtonHovered = false
	@State private var renamingSpace: SidebarSpaceItem?
	@State private var renameDraft = ""

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func activeSpaceIconNSColor(
		colors: BrowserColors,
		theme: SpaceTheme
	) -> NSColor {
		colors.themeAccentColor(for: theme) ?? colors.text
	}

	static func inactiveSpaceIconSaturation(isActive: Bool) -> Double {
		isActive ? 1.0 : 0.0
	}

	var body: some View {
		HStack(spacing: 6) {
			if !model.isCreatingSpace {
				Button {
					model.toggleLibrary()
				} label: {
					Image(systemName: "archivebox")
						.font(.system(size: 14.5, weight: .semibold))
						.foregroundColor(Color(nsColor: libraryButtonHovered ? colors.text : colors.toolbarIcon))
						.frame(width: 28, height: 28)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(libraryButtonHovered ? Color(nsColor: colors.hover) : .clear)
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.arcPillTooltip(
					ArcTooltipContent.action(
						"View Library",
						commandID: "openLibrary",
						fallbackCommand: .openLibrary
					),
					isHovered: SidebarViewModel.shouldShowLibraryButtonTooltip(
						isHovered: libraryButtonHovered,
						isHoverStackPresented: model.isLibraryHoverStackPresented,
						hasQuickStackItems: !model.quickStackItems.isEmpty,
						isCreatingSpace: model.isCreatingSpace
					),
					enabled: !model.isLibraryHoverStackPresented && model.quickStackItems.isEmpty,
					placement: .above
				)
				.accessibilityLabel(Text("View Library"))
				.onHover { hovering in
					libraryButtonHovered = hovering
					model.libraryButtonHoverChanged(hovering)
				}
				.arcHoverTransition(value: libraryButtonHovered)
			}

			GeometryReader { proxy in
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 4) {
						ForEach(model.snapshot.spaces) { space in
							SidebarSpaceButton(
								space: space,
								model: model,
								colors: colors,
								onBeginRename: {
									renameDraft = space.name
									renamingSpace = space
								}
							)
						}
					}
					.padding(.vertical, 1)
					.frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .center)
				}
			}
			.frame(height: 26)
			.frame(maxWidth: .infinity)

			if !model.isCreatingSpace {
				let plusOpen = model.isPlusPopoverPresented
				Button {
					if reduceMotion {
						model.isPlusPopoverPresented.toggle()
					} else {
						withAnimation(SidebarPlusActionPopover.transitionAnimation()) {
							model.isPlusPopoverPresented.toggle()
						}
					}
				} label: {
					Image(systemName: "plus")
						.font(.system(size: 14.5, weight: .semibold))
						.rotationEffect(
							.degrees(SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: plusOpen))
						)
						.foregroundColor(Color(nsColor: (plusOpen || plusButtonHovered) ? colors.text : colors.toolbarIcon))
						.frame(width: 28, height: 28)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(plusButtonHovered ? Color(nsColor: colors.hover) : .clear)
						)
						.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.onHover { plusButtonHovered = $0 }
				.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: plusButtonHovered)
				.animation(reduceMotion ? nil : SidebarPlusActionPopover.transitionAnimation(), value: plusOpen)
				.accessibilityLabel(Text(plusOpen ? "Close Create Menu" : "Create Menu"))
			}
		}
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.padding(.top, Self.topPadding)
		.padding(.bottom, Self.bottomPadding)
		.frame(height: Self.height)
		.contentShape(Rectangle())
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceSwitcherFooterDropDelegate(model: model)
		)
		.popover(item: $renamingSpace, arrowEdge: .top) { space in
			VStack(alignment: .leading, spacing: 8) {
				Text("Rename Space")
					.font(.system(size: 12, weight: .semibold))
				SidebarInlineRenameTextField(
					text: $renameDraft,
					placeholder: "Space Name",
					font: .systemFont(ofSize: 13),
					textColor: colors.text,
					selectionFillColor: colors.commandSelectionColor(for: activeTheme),
					selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
					isBordered: true,
					commitOnFocusLoss: false,
					onCommit: { commitSpaceRename(space) },
					onCancel: { renamingSpace = nil }
				)
				.frame(width: 190, height: 22)
				HStack {
					Spacer()
					Button("Cancel") { renamingSpace = nil }
					Button("Save") { commitSpaceRename(space) }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(10)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.snapshot.activeSpaceID)
		.onValueChange(of: model.popoverDismissToken) { _ in
			model.isPlusPopoverPresented = false
			renamingSpace = nil
		}
	}

	private func commitSpaceRename(_ space: SidebarSpaceItem) {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		renamingSpace = nil
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}
}

enum ArcPlusMenuGlyph: String, CaseIterable, Equatable, Sendable {
	case newSpace
	case newFolder
	case newSplit
	case newTab
}

struct ArcPlusPopoverBubbleShape: Shape {
	var cornerRadius: CGFloat = SidebarPlusActionPopover.cornerRadius
	var caretWidth: CGFloat = SidebarPlusActionPopover.caretWidth
	var caretHeight: CGFloat = SidebarPlusActionPopover.caretHeight
	var caretCenterFromTrailing: CGFloat = SidebarPlusActionPopover.caretCenterFromTrailing

	func path(in rect: CGRect) -> Path {
		let r = min(cornerRadius, min(rect.width, max(1, rect.height - caretHeight)) * 0.5)
		let bodyMaxY = rect.maxY - caretHeight
		let caretCenterX = min(
			rect.maxX - r - caretWidth * 0.25,
			max(rect.minX + r + caretWidth * 0.5, rect.maxX - caretCenterFromTrailing)
		)
		let caretLeftX = max(rect.minX + r, caretCenterX - caretWidth * 0.5)
		let caretRightX = min(rect.maxX - r, caretCenterX + caretWidth * 0.5)

		var p = Path()
		p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
		p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
		p.addArc(
			center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
			radius: r,
			startAngle: .degrees(-90),
			endAngle: .degrees(0),
			clockwise: false
		)
		p.addLine(to: CGPoint(x: rect.maxX, y: bodyMaxY - r))
		p.addArc(
			center: CGPoint(x: rect.maxX - r, y: bodyMaxY - r),
			radius: r,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		if caretRightX < rect.maxX - r {
			p.addLine(to: CGPoint(x: caretRightX, y: bodyMaxY))
		}
		p.addQuadCurve(
			to: CGPoint(x: caretCenterX, y: rect.maxY),
			control: CGPoint(x: caretCenterX + caretWidth * 0.22, y: bodyMaxY + caretHeight * 0.55)
		)
		p.addQuadCurve(
			to: CGPoint(x: caretLeftX, y: bodyMaxY),
			control: CGPoint(x: caretCenterX - caretWidth * 0.22, y: bodyMaxY + caretHeight * 0.55)
		)
		p.addLine(to: CGPoint(x: rect.minX + r, y: bodyMaxY))
		p.addArc(
			center: CGPoint(x: rect.minX + r, y: bodyMaxY - r),
			radius: r,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
		p.addArc(
			center: CGPoint(x: rect.minX + r, y: rect.minY + r),
			radius: r,
			startAngle: .degrees(180),
			endAngle: .degrees(270),
			clockwise: false
		)
		p.closeSubpath()
		return p
	}
}

struct SidebarPlusActionPopover: View {
	static let preferredWidth: CGFloat = 212
	static let minimumWidth: CGFloat = 184
	static let cornerRadius: CGFloat = 14
	static let caretWidth: CGFloat = 16
	static let caretHeight: CGFloat = 8
	static let caretCenterFromTrailing: CGFloat = 14
	static let rowHeight: CGFloat = 36
	static let transitionDuration: TimeInterval = 0.20

	static func resolvedWidth(sidebarWidth: CGFloat) -> CGFloat {
		let maxFitting = max(1, sidebarWidth - SidebarAppearance.outerHorizontalPadding * 2)
		return min(preferredWidth, max(min(minimumWidth, maxFitting), maxFitting >= preferredWidth ? preferredWidth : maxFitting))
	}

	static func resolvedCaretCenterX(popoverWidth: CGFloat) -> CGFloat {
		max(cornerRadius, popoverWidth - caretCenterFromTrailing)
	}

	static func plusButtonRotationDegrees(isPresented: Bool) -> Double {
		isPresented ? 45 : 0
	}

	static func transitionAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: transitionDuration, bounce: 0.0)
		}
		return .spring(response: transitionDuration, dampingFraction: 1.0)
	}

	@ObservedObject var model: SidebarViewModel
	let sidebarWidth: CGFloat
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var isDarkSurface: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		return SidebarPopoverAppearance.isDark(for: activeTheme, systemColorScheme: sys)
	}

	private var surfaceFill: Color {
		isDarkSurface
			? Color(.sRGB, red: 0.03, green: 0.03, blue: 0.035, opacity: 1.0)
			: Color(.sRGB, red: 1.0, green: 1.0, blue: 1.0, opacity: 1.0)
	}

	private var borderStroke: Color {
		isDarkSurface ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
	}

	private var dividerColor: Color {
		isDarkSurface ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
	}

	private var popoverWidth: CGFloat {
		Self.resolvedWidth(sidebarWidth: sidebarWidth)
	}

	private func dismiss() {
		if reduceMotion {
			model.isPlusPopoverPresented = false
		} else {
			withAnimation(Self.transitionAnimation()) {
				model.isPlusPopoverPresented = false
			}
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			SidebarPlusActionRow(
				title: "New Space",
				glyph: .newSpace,
				shortcut: nil,
				isDarkSurface: isDarkSurface,
				isDisabled: false
			) {
				dismiss()
				model.beginCreateSpace()
			}

			SidebarPlusActionRow(
				title: "New Folder",
				glyph: .newFolder,
				shortcut: nil,
				isDarkSurface: isDarkSurface,
				isDisabled: model.snapshot.activeSpace == nil
			) {
				dismiss()
				model.createFolder(title: "New Folder", parentFolderID: nil)
			}

			Rectangle()
				.fill(dividerColor)
				.frame(height: 1)
				.padding(.vertical, 5)
				.padding(.horizontal, 6)

			SidebarPlusActionRow(
				title: "New Split",
				glyph: .newSplit,
				shortcut: "⌃⇧=",
				isDarkSurface: isDarkSurface,
				isDisabled: !model.snapshot.canCreateSplit
			) {
				dismiss()
				model.perform(.newSplit)
			}

			SidebarPlusActionRow(
				title: "New Tab",
				glyph: .newTab,
				shortcut: "⌘T",
				isDarkSurface: isDarkSurface,
				isDisabled: false
			) {
				dismiss()
				model.perform(.newTab)
			}
		}
		.padding(.horizontal, 8)
		.padding(.top, 8)
		.padding(.bottom, 8 + Self.caretHeight)
		.frame(width: popoverWidth)
		.background(
			ArcPlusPopoverBubbleShape()
				.fill(surfaceFill)
				.shadow(
					color: Color.black.opacity(isDarkSurface ? 0.48 : 0.18),
					radius: isDarkSurface ? 18 : 14,
					x: 0,
					y: isDarkSurface ? 6 : 4
				)
		)
		.overlay(
			ArcPlusPopoverBubbleShape()
				.stroke(borderStroke, lineWidth: 0.75)
		)
	}
}

private struct ArcPlusMenuGlyphView: View {
	let glyph: ArcPlusMenuGlyph
	let color: Color

	var body: some View {
		switch glyph {
		case .newSpace:
			Canvas { context, size in
				let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
				// Back tilted card offset top-left
				var back = Path()
				back.addRoundedRect(
					in: CGRect(x: 1.5, y: 1.5, width: 11.5, height: 11.5),
					cornerSize: CGSize(width: 2.5, height: 2.5)
				)
				context.stroke(back, with: .color(color.opacity(0.75)), style: stroke)
				// Front card with solid fill cutout via clean stroke & inner plus
				let frontRect = CGRect(x: 4.5, y: 4.5, width: 12.0, height: 12.0)
				var front = Path()
				front.addRoundedRect(in: frontRect, cornerSize: CGSize(width: 2.8, height: 2.8))
				context.stroke(front, with: .color(color), style: stroke)
				var plus = Path()
				let cx = frontRect.midX
				let cy = frontRect.midY
				plus.move(to: CGPoint(x: cx - 2.6, y: cy))
				plus.addLine(to: CGPoint(x: cx + 2.6, y: cy))
				plus.move(to: CGPoint(x: cx, y: cy - 2.6))
				plus.addLine(to: CGPoint(x: cx, y: cy + 2.6))
				context.stroke(plus, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
			}
			.frame(width: 18, height: 18)

		case .newFolder:
			Image(systemName: "folder")
				.font(.system(size: 14.5, weight: .medium))
				.foregroundColor(color)
				.frame(width: 18, height: 18)

		case .newSplit:
			Canvas { context, size in
				let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
				let outer = CGRect(x: 1.2, y: 2.2, width: 15.6, height: 13.6)
				var box = Path()
				box.addRoundedRect(in: outer, cornerSize: CGSize(width: 3.0, height: 3.0))
				context.stroke(box, with: .color(color), style: stroke)
				var divider = Path()
				divider.move(to: CGPoint(x: outer.midX - 0.8, y: outer.minY))
				divider.addLine(to: CGPoint(x: outer.midX - 0.8, y: outer.maxY))
				context.stroke(divider, with: .color(color), style: stroke)
				var plus = Path()
				let cx = outer.midX + 3.4
				let cy = outer.midY
				plus.move(to: CGPoint(x: cx - 2.2, y: cy))
				plus.addLine(to: CGPoint(x: cx + 2.2, y: cy))
				plus.move(to: CGPoint(x: cx, y: cy - 2.2))
				plus.addLine(to: CGPoint(x: cx, y: cy + 2.2))
				context.stroke(plus, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
			}
			.frame(width: 18, height: 18)

		case .newTab:
			Image(systemName: "plus.app")
				.font(.system(size: 15, weight: .medium))
				.foregroundColor(color)
				.frame(width: 18, height: 18)
		}
	}
}

private struct SidebarPlusActionRow: View {
	let title: String
	let glyph: ArcPlusMenuGlyph
	let shortcut: String?
	let isDarkSurface: Bool
	let isDisabled: Bool
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var primaryColor: Color {
		let base: Color = isDarkSurface ? .white : Color(white: 0.10)
		return isDisabled ? base.opacity(0.36) : base.opacity(0.95)
	}

	private var shortcutColor: Color {
		let base: Color = isDarkSurface ? .white : Color(white: 0.12)
		return isDisabled ? base.opacity(0.28) : base.opacity(0.50)
	}

	private var hoverFill: Color {
		guard hovered && !isDisabled else { return .clear }
		return isDarkSurface ? Color.white.opacity(0.14) : Color.black.opacity(0.07)
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: 11) {
				ArcPlusMenuGlyphView(glyph: glyph, color: primaryColor)

				Text(title)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(primaryColor)

				Spacer(minLength: 8)

				if let shortcut {
					Text(shortcut)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(shortcutColor)
				}
			}
			.padding(.horizontal, 10)
			.frame(height: SidebarPlusActionPopover.rowHeight)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(hoverFill)
			)
			.contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(isDisabled)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : SidebarAppearance.hoverTransitionAnimation(), value: hovered)
	}
}

private struct SidebarSpaceButton: View {
	let space: SidebarSpaceItem
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	let onBeginRename: () -> Void

	@State private var hovered = false
	@State private var showingIconPicker = false
	@State private var draftIcon = "sparkles"
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var hasCustomIcon: Bool {
		!space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	private var isPopoverOpen: Bool {
		showingIconPicker || showingThemePicker
	}

	private var activeHighlighted: Bool {
		space.isActive && !model.isCreatingSpace
	}

	private var isDragDropHovered: Bool {
		model.hasActiveDrag && model.springLoadHoveredSpaceID == space.id
	}

	private var buttonBackgroundColor: NSColor {
		if isDragDropHovered || isPopoverOpen {
			return colors.selected
		}
		return hovered ? colors.hover : .clear
	}

	private var customIconNSColor: NSColor {
		if activeHighlighted {
			return SidebarSpaceSwitcherView.activeSpaceIconNSColor(colors: colors, theme: activeTheme)
		}
		if hovered || isDragDropHovered {
			return colors.text.withAlphaComponent(0.75)
		}
		return colors.text.withAlphaComponent(0.46)
	}

	var body: some View {
		Button {
			model.selectSpace(space.id)
		} label: {
			Group {
				if hasCustomIcon {
					SidebarSpaceIconView(
						iconName: space.iconName,
						size: 13,
						weight: activeHighlighted ? .bold : .semibold,
						color: Color(nsColor: customIconNSColor)
					)
					.saturation(SidebarSpaceSwitcherView.inactiveSpaceIconSaturation(isActive: activeHighlighted))
					.opacity(activeHighlighted ? 1.0 : ((hovered || isDragDropHovered) ? 0.80 : 0.50))
				} else {
					Circle()
						.fill(
							Color(nsColor: colors.text)
								.opacity(activeHighlighted ? 0.88 : ((hovered || isDragDropHovered) ? 0.68 : 0.36))
						)
						.frame(width: 5, height: 5)
				}
			}
			.frame(width: 24, height: 24)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(Color(nsColor: buttonBackgroundColor))
			)
			.background(
				GeometryReader { proxy in
					Color.clear.preference(
						key: SpaceSwitcherButtonFramePreferenceKey.self,
						value: [space.id: proxy.frame(in: .named("sidebar-root"))]
					)
				}
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarSpaceButtonDropDelegate(model: model, spaceID: space.id)
		)
		.animation(.easeInOut(duration: 0.12), value: isDragDropHovered)
		.arcPillTooltip(
			ArcTooltipContent(title: space.name, subtitle: space.profileName),
			isHovered: hovered,
			enabled: !model.hasActiveDrag && !isPopoverOpen,
			placement: .above
		)
		.accessibilityLabel(Text("\(space.name), \(space.profileName)"))
		.accessibilityAddTraits(space.isActive ? .isSelected : [])
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
				canDeleteSpace: model.snapshot.spaces.count > 1,
				actions: SidebarSpaceMenuActions(
					onChangeIcon: {
						draftIcon = space.iconName
						showingIconPicker = true
					},
					onRename: onBeginRename,
					onEditTheme: {
						suppressThemeCommit = false
						draftTheme = space.theme
						showingThemePicker = true
					},
					onSelectProfile: { profileID in
						model.reassignSpaceProfile(space.id, to: profileID)
					},
					onNewProfile: {
						model.requestCreateProfile(assigningToSpaceID: space.id)
					},
					onNewFolder: {
						model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
					},
					onExportIntoSpace: { targetSpaceID in
						model.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
					},
					onManageSpaces: {
						model.openLibrary(tab: .spaces)
					},
					onDeleteSpace: {
						model.deleteSpace(space.id)
					}
				)
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .top) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				showsReset: !draftIcon.isEmpty,
				theme: activeTheme,
				onSelect: { symbol in
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
				},
				onReset: {
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
				}
			)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.floatingThemePickerPanel(isPresented: $showingThemePicker) {
			SidebarThemePickerPopover(
				theme: $draftTheme,
				onLiveChange: { updated in
					if space.isActive {
						model.previewTheme(updated)
					}
				},
				onCommit: { finalTheme in
					guard !suppressThemeCommit else {
						suppressThemeCommit = false
						model.previewTheme(nil)
						return
					}
					model.updateSpaceTheme(space.id, theme: finalTheme, iconName: nil)
				}
			)
		}
		.onValueChange(of: model.snapshot.activeSpaceID) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				showingThemePicker = false
				model.previewTheme(nil)
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
		}
	}
}

private struct SidebarSpaceSwitcherFooterDropDelegate: DropDelegate {
	let model: SidebarViewModel

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: true)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherFooterDragChanged(active: true)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherFooterDragChanged(active: false)
	}

	func performDrop(info: DropInfo) -> Bool {
		model.spaceSwitcherFooterDragChanged(active: false)
		return false
	}
}

private struct SidebarSpaceButtonDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let spaceID: UUID

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		model.spaceSwitcherButtonDragEntered(spaceID: spaceID)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.spaceSwitcherButtonDragExited(spaceID: spaceID)
	}

	func performDrop(info: DropInfo) -> Bool {
		guard let draggedID = model.draggedItemID, model.hasActiveDrag else { return false }
		let isFavorite = model.resolvedItemSection(for: draggedID) == .favorite
		if !isFavorite && model.draggedItemSourceSpaceID == spaceID {
			return false
		}
		return model.acceptInProcessDrop(info: info, target: .spaceSwitcher(spaceID))
	}
}
