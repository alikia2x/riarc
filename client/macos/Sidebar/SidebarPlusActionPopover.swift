import AppKit
import SwiftUI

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
		let halfCaret = caretWidth * 0.5
		let minCenterX = rect.minX + r + halfCaret
		let maxCenterX = max(minCenterX, rect.maxX - r - halfCaret)
		let caretCenterX = min(maxCenterX, max(minCenterX, rect.maxX - caretCenterFromTrailing))
		let caretLeftX = caretCenterX - halfCaret
		let caretRightX = caretCenterX + halfCaret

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
	static let cornerRadius: CGFloat = 13
	static let caretWidth: CGFloat = 14
	static let caretHeight: CGFloat = 7
	static let caretCenterFromTrailing: CGFloat = 14
	static let rowHeight: CGFloat = 36
	static let transitionDuration: TimeInterval = 0.20

	static func resolvedWidth(sidebarWidth: CGFloat) -> CGFloat {
		_ = sidebarWidth
		return preferredWidth
	}

	static func resolvedCaretCenterX(
		popoverWidth: CGFloat,
		caretCenterFromTrailing: CGFloat = Self.caretCenterFromTrailing
	) -> CGFloat {
		let halfCaret = caretWidth * 0.5
		let minCenter = cornerRadius + halfCaret
		let maxCenter = max(minCenter, popoverWidth - cornerRadius - halfCaret)
		return min(maxCenter, max(minCenter, popoverWidth - caretCenterFromTrailing))
	}

	static func plusButtonRotationDegrees(isPresented: Bool) -> Double {
		isPresented ? 45 : 0
	}

	static func transitionAnimation() -> Animation {
		.spring(duration: transitionDuration, bounce: 0.0)
	}

	@ObservedObject var model: SidebarViewModel
	let sidebarWidth: CGFloat
	var caretCenterFromTrailing: CGFloat = Self.caretCenterFromTrailing
	var explicitAppearance: NSAppearance? = nil
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var resolvedPalette: BrowserAppearance.PlusPopoverPalette {
		if let explicitAppearance {
			return BrowserAppearance.plusPopoverPalette(for: activeTheme, effectiveAppearance: explicitAppearance)
		}
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: colorScheme)
		let appearance = NSAppearance(named: sys == .dark ? .darkAqua : .aqua)
		return BrowserAppearance.plusPopoverPalette(for: activeTheme, effectiveAppearance: appearance)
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
		let palette = resolvedPalette
		let bubbleShape = ArcPlusPopoverBubbleShape(caretCenterFromTrailing: caretCenterFromTrailing)
		VStack(alignment: .leading, spacing: 2) {
			SidebarPlusActionRow(
				title: "New Space",
				glyph: .newSpace,
				shortcut: nil,
				palette: palette,
				isDisabled: false
			) {
				dismiss()
				model.beginCreateSpace()
			}

			SidebarPlusActionRow(
				title: "New Folder",
				glyph: .newFolder,
				shortcut: nil,
				palette: palette,
				isDisabled: model.snapshot.activeSpace == nil
			) {
				dismiss()
				model.createFolder(title: "New Folder", parentFolderID: nil)
			}

			Rectangle()
				.fill(Color(nsColor: palette.dividerColor))
				.frame(height: 1)
				.padding(.vertical, 5)
				.padding(.horizontal, 6)

			SidebarPlusActionRow(
				title: "New Split",
				glyph: .newSplit,
				shortcut: "⌃⇧=",
				palette: palette,
				isDisabled: !model.snapshot.canCreateSplit
			) {
				dismiss()
				model.perform(.newSplit)
			}

			SidebarPlusActionRow(
				title: "New Tab",
				glyph: .newTab,
				shortcut: "⌘T",
				palette: palette,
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
			bubbleShape
				.fill(Color(nsColor: palette.surfaceFill))
				.shadow(
					color: Color.black.opacity(palette.shadowOpacity),
					radius: palette.isDarkSurface ? 18 : 14,
					x: 0,
					y: palette.isDarkSurface ? 6 : 4
				)
		)
		.overlay(
			bubbleShape
				.stroke(Color(nsColor: palette.borderStroke), lineWidth: 0.75)
		)
	}
}

enum SidebarPlusActionPopoverLayout {
	static let shadowPadding: CGFloat = 24
	static let anchorGapY: CGFloat = 8

	struct Placement: Equatable {
		let cardFrameInScreen: NSRect
		let paddedFrameInScreen: NSRect
		let caretCenterFromTrailing: CGFloat
	}

	static func placement(
		plusButtonRectInScreen: NSRect,
		sidebarRectInScreen: NSRect,
		bubbleSize: NSSize,
		visibleScreenFrame: NSRect
	) -> Placement {
		let sidebarInsetMinX = sidebarRectInScreen.minX + SidebarAppearance.outerHorizontalPadding
		let rightAlignedMinX = plusButtonRectInScreen.maxX - bubbleSize.width
		let rawMinX = max(sidebarInsetMinX, rightAlignedMinX)
		let rawMinY = plusButtonRectInScreen.maxY + anchorGapY
		let rawCard = NSRect(
			x: rawMinX.rounded(),
			y: rawMinY.rounded(),
			width: bubbleSize.width.rounded(.up),
			height: bubbleSize.height.rounded(.up)
		)
		let cardFrame: NSRect
		if !visibleScreenFrame.isEmpty && visibleScreenFrame.intersects(plusButtonRectInScreen) {
			cardFrame = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreenFrame, margin: 8)
		} else {
			cardFrame = rawCard
		}
		let paddedFrame = AnchoredPlacementSolver.paddedFrame(fromCardFrame: cardFrame, padding: shadowPadding)
		let caretFromTrailing = cardFrame.maxX - plusButtonRectInScreen.midX
		return Placement(
			cardFrameInScreen: cardFrame,
			paddedFrameInScreen: paddedFrame,
			caretCenterFromTrailing: caretFromTrailing
		)
	}
}

private struct SidebarPlusActionPopoverPanelContent: View {
	@ObservedObject var model: SidebarViewModel
	let sidebarWidth: CGFloat
	let caretCenterFromTrailing: CGFloat
	let explicitAppearance: NSAppearance?

	var body: some View {
		SidebarPlusActionPopover(
			model: model,
			sidebarWidth: sidebarWidth,
			caretCenterFromTrailing: caretCenterFromTrailing,
			explicitAppearance: explicitAppearance
		)
		.padding(SidebarPlusActionPopoverLayout.shadowPadding)
	}
}

final class SidebarPlusActionPopoverController {
	private let presenter: AnchoredPanelPresenter
	private var hostingController: NSHostingController<SidebarPlusActionPopoverPanelContent>?
	private weak var boundModel: SidebarViewModel?
	private(set) var activeCaretCenterFromTrailing: CGFloat = SidebarPlusActionPopover.caretCenterFromTrailing

	var isVisible: Bool { presenter.isVisible }
	var activePanel: AnchoredPanel? { presenter.activePanel }
	var activeCardFrameInScreen: NSRect { presenter.activeCardFrameInScreen }

	init() {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.elevatesAboveParent = true
		config.keyWithoutMain = false
		config.ignoresMouseEvents = false
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.shadowStyle = .none(padding: SidebarPlusActionPopoverLayout.shadowPadding)
		config.dismissMode = .outsideCardOrEscape
		config.dismissOnParentResignKey = true
		config.dismissOnAppResignActive = true
		config.locksFloatingSidebarAutoHide = true
		config.suppressesToggleAnchorClick = true
		self.presenter = AnchoredPanelPresenter(configuration: config)
		self.presenter.onDismiss = { [weak self] _ in
			guard let self else { return }
			if self.boundModel?.isPlusPopoverPresented == true {
				self.boundModel?.isPlusPopoverPresented = false
			}
		}
	}

	deinit {
		presenter.closeAndRelease()
	}

	func present(
		model: SidebarViewModel,
		anchorButton: NSView,
		sidebarView: NSView,
		theme: SpaceTheme,
		appearance: NSAppearance
	) {
		guard let parentWindow = anchorButton.window,
		      !anchorButton.isHiddenOrHasHiddenAncestor else {
			return
		}
		boundModel = model
		let sidebarWidth = max(1, sidebarView.bounds.width)
		let controller = ensureHostingController(
			model: model,
			sidebarWidth: sidebarWidth,
			caretCenterFromTrailing: SidebarPlusActionPopover.caretCenterFromTrailing,
			appearance: appearance
		)
		let bubbleSize = Self.measureBubbleSize(using: controller)
		let placement = computePlacement(
			anchorButton: anchorButton,
			sidebarView: sidebarView,
			parentWindow: parentWindow,
			bubbleSize: bubbleSize
		)
		activeCaretCenterFromTrailing = placement.caretCenterFromTrailing
		controller.rootView = SidebarPlusActionPopoverPanelContent(
			model: model,
			sidebarWidth: sidebarWidth,
			caretCenterFromTrailing: placement.caretCenterFromTrailing,
			explicitAppearance: appearance
		)
		let isDark = BrowserAppearance.plusPopoverPalette(for: theme, effectiveAppearance: appearance).isDarkSurface
		let pad = SidebarPlusActionPopoverLayout.shadowPadding
		let cardInPanel = NSRect(
			x: pad,
			y: pad,
			width: placement.cardFrameInScreen.width,
			height: placement.cardFrameInScreen.height
		)
		presenter.present(
			contentView: controller.view,
			paddedFrame: placement.paddedFrameInScreen,
			cardFrameInPanel: cardInPanel,
			parentWindow: parentWindow,
			anchorControlView: anchorButton,
			isDark: isDark
		)
	}

	func updateLayoutIfVisible(
		model: SidebarViewModel,
		anchorButton: NSView,
		sidebarView: NSView,
		theme: SpaceTheme,
		appearance: NSAppearance
	) {
		guard presenter.isVisible,
		      let parentWindow = anchorButton.window,
		      let controller = hostingController else {
			return
		}
		boundModel = model
		let sidebarWidth = max(1, sidebarView.bounds.width)
		let bubbleSize = Self.measureBubbleSize(using: controller)
		let placement = computePlacement(
			anchorButton: anchorButton,
			sidebarView: sidebarView,
			parentWindow: parentWindow,
			bubbleSize: bubbleSize
		)
		activeCaretCenterFromTrailing = placement.caretCenterFromTrailing
		controller.rootView = SidebarPlusActionPopoverPanelContent(
			model: model,
			sidebarWidth: sidebarWidth,
			caretCenterFromTrailing: placement.caretCenterFromTrailing,
			explicitAppearance: appearance
		)
		let isDark = BrowserAppearance.plusPopoverPalette(for: theme, effectiveAppearance: appearance).isDarkSurface
		presenter.activePanel?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		presenter.updateCardFrameInScreen(placement.cardFrameInScreen)
	}

	func dismiss(notify: Bool = false) {
		presenter.hide(notify: notify)
	}

	func resetForTesting() {
		boundModel = nil
		presenter.resetForTesting()
		hostingController = nil
	}

	private func computePlacement(
		anchorButton: NSView,
		sidebarView: NSView,
		parentWindow: NSWindow,
		bubbleSize: NSSize
	) -> SidebarPlusActionPopoverLayout.Placement {
		let plusRectInWindow = anchorButton.convert(anchorButton.bounds, to: nil)
		let plusRectInScreen = parentWindow.convertToScreen(plusRectInWindow)
		let sidebarRectInWindow = sidebarView.convert(sidebarView.bounds, to: nil)
		let sidebarRectInScreen = parentWindow.convertToScreen(sidebarRectInWindow)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: plusRectInScreen,
			parentWindow: parentWindow
		)
		return SidebarPlusActionPopoverLayout.placement(
			plusButtonRectInScreen: plusRectInScreen,
			sidebarRectInScreen: sidebarRectInScreen,
			bubbleSize: bubbleSize,
			visibleScreenFrame: visibleScreen
		)
	}

	private static func measureBubbleSize(
		using hostingController: NSHostingController<SidebarPlusActionPopoverPanelContent>
	) -> NSSize {
		let pad = SidebarPlusActionPopoverLayout.shadowPadding
		let proposal = CGSize(
			width: SidebarPlusActionPopover.preferredWidth + pad * 2,
			height: 400
		)
		let measured = hostingController.sizeThatFits(in: proposal)
		let height = max(120, measured.height.rounded(.up) - pad * 2)
		return NSSize(width: SidebarPlusActionPopover.preferredWidth, height: height)
	}

	private func ensureHostingController(
		model: SidebarViewModel,
		sidebarWidth: CGFloat,
		caretCenterFromTrailing: CGFloat,
		appearance: NSAppearance
	) -> NSHostingController<SidebarPlusActionPopoverPanelContent> {
		let content = SidebarPlusActionPopoverPanelContent(
			model: model,
			sidebarWidth: sidebarWidth,
			caretCenterFromTrailing: caretCenterFromTrailing,
			explicitAppearance: appearance
		)
		if let hostingController {
			hostingController.rootView = content
			return hostingController
		}
		let controller = NSHostingController(rootView: content)
		controller.sizingOptions = []
		controller.safeAreaRegions = []
		controller.view.wantsLayer = true
		controller.view.clipsToBounds = false
		controller.view.layer?.backgroundColor = NSColor.clear.cgColor
		controller.view.layer?.masksToBounds = false
		self.hostingController = controller
		return controller
	}
}

private struct ArcPlusMenuGlyphView: View {
	let glyph: ArcPlusMenuGlyph
	let color: Color

	var body: some View {
		Canvas { context, size in
			let resolved = BrowserAppearance.resolveSRGB(NSColor(color))
			context.withCGContext { ctx in
				Self.draw(glyph: glyph, in: ctx, rect: CGRect(origin: .zero, size: size), strokeColor: resolved.cgColor)
			}
		}
		.frame(width: 18, height: 18)
	}

	/// Renders all `+` menu icons with unified 1.6pt stroke weight inside a single
	/// transparency layer so occluded layers (like `New Space`'s tilted back card) never
	/// bleed strokes inside the front card or double-blend semi-transparent colors.
	static func draw(
		glyph: ArcPlusMenuGlyph,
		in ctx: CGContext,
		rect: CGRect,
		strokeColor: CGColor
	) {
		let s = min(rect.width, rect.height)
		let ox = rect.midX - s * 0.5
		let oy = rect.midY - s * 0.5
		let lineW = max(1.2, s * (1.6 / 18.0))

		ctx.saveGState()
		let layerAlpha = strokeColor.alpha
		let opaque = strokeColor.copy(alpha: 1.0) ?? strokeColor
		ctx.setAlpha(layerAlpha)
		ctx.beginTransparencyLayer(auxiliaryInfo: nil)
		ctx.setStrokeColor(opaque)
		ctx.setFillColor(opaque)
		ctx.setLineWidth(lineW)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)

		switch glyph {
		case .newSpace:
			// Original Arc `New Space`: crisp portrait rounded card in front with centered `+`,
			// and an identical back card peeking ONLY from behind top-left tilted ~-10deg,
			// cleanly occluded behind the front card with zero crossing lines.
			let cardW = s * (10.2 / 18.0)
			let cardH = s * (12.4 / 18.0)
			let corner = s * (2.2 / 18.0)
			let frontRect = CGRect(
				x: ox + s * (6.2 / 18.0),
				y: oy + s * (4.2 / 18.0),
				width: cardW,
				height: cardH
			)

			// 1. Tilted back portrait card behind top-left.
			ctx.saveGState()
			let backCenter = CGPoint(x: ox + s * (7.2 / 18.0), y: oy + s * (7.5 / 18.0))
			ctx.translateBy(x: backCenter.x, y: backCenter.y)
			ctx.rotate(by: -0.175)
			let backLocalRect = CGRect(x: -cardW * 0.5, y: -cardH * 0.5, width: cardW, height: cardH)
			ctx.addPath(CGPath(roundedRect: backLocalRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.strokePath()
			ctx.restoreGState()

			// 2. Occlude any back-card stroke inside the front card silhouette (with hairline outer clearance).
			let clearRect = frontRect.insetBy(dx: -lineW * 0.45, dy: -lineW * 0.45)
			ctx.setBlendMode(.clear)
			ctx.addPath(CGPath(
				roundedRect: clearRect,
				cornerWidth: corner + lineW * 0.35,
				cornerHeight: corner + lineW * 0.35,
				transform: nil
			))
			ctx.fillPath()

			// 3. Crisp front card outline + centered `+`.
			ctx.setBlendMode(.normal)
			ctx.addPath(CGPath(roundedRect: frontRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.strokePath()

			let plusHalf = s * (2.55 / 18.0)
			let cx = frontRect.midX
			let cy = frontRect.midY
			ctx.move(to: CGPoint(x: cx - plusHalf, y: cy))
			ctx.addLine(to: CGPoint(x: cx + plusHalf, y: cy))
			ctx.move(to: CGPoint(x: cx, y: cy - plusHalf))
			ctx.addLine(to: CGPoint(x: cx, y: cy + plusHalf))
			ctx.strokePath()

		case .newFolder:
			// Original Arc `New Folder`: crisp outlined folder with left tab and top crease line
			// sharing exact 1.6pt weight with `New Space`.
			let left = ox + s * (1.5 / 18.0)
			let right = ox + s * (16.5 / 18.0)
			let topTab = oy + s * (3.2 / 18.0)
			let bodyTop = oy + s * (5.5 / 18.0)
			let bottom = oy + s * (14.8 / 18.0)
			let tabEndX = ox + s * (7.5 / 18.0)
			let tabDropX = ox + s * (9.1 / 18.0)
			let r = s * (2.1 / 18.0)
			let tabR = s * (1.4 / 18.0)

			let folder = CGMutablePath()
			folder.move(to: CGPoint(x: left, y: bodyTop))
			folder.addLine(to: CGPoint(x: left, y: topTab + tabR))
			folder.addQuadCurve(to: CGPoint(x: left + tabR, y: topTab), control: CGPoint(x: left, y: topTab))
			folder.addLine(to: CGPoint(x: tabEndX - tabR * 0.5, y: topTab))
			folder.addQuadCurve(to: CGPoint(x: tabEndX + tabR * 0.4, y: topTab + tabR * 0.5), control: CGPoint(x: tabEndX, y: topTab))
			folder.addLine(to: CGPoint(x: tabDropX, y: bodyTop))
			folder.addLine(to: CGPoint(x: right - r, y: bodyTop))
			folder.addQuadCurve(to: CGPoint(x: right, y: bodyTop + r), control: CGPoint(x: right, y: bodyTop))
			folder.addLine(to: CGPoint(x: right, y: bottom - r))
			folder.addQuadCurve(to: CGPoint(x: right - r, y: bottom), control: CGPoint(x: right, y: bottom))
			folder.addLine(to: CGPoint(x: left + r, y: bottom))
			folder.addQuadCurve(to: CGPoint(x: left, y: bottom - r), control: CGPoint(x: left, y: bottom))
			folder.closeSubpath()
			ctx.addPath(folder)
			ctx.strokePath()

			let creaseY = oy + s * (7.2 / 18.0)
			ctx.move(to: CGPoint(x: left + lineW * 0.25, y: creaseY))
			ctx.addLine(to: CGPoint(x: right - lineW * 0.25, y: creaseY))
			ctx.strokePath()

		case .newSplit:
			let outer = CGRect(
				x: ox + s * (1.7 / 18.0),
				y: oy + s * (2.6 / 18.0),
				width: s * (14.6 / 18.0),
				height: s * (12.8 / 18.0)
			)
			let corner = s * (2.6 / 18.0)
			ctx.addPath(CGPath(roundedRect: outer, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.strokePath()

			let dividerX = outer.midX - s * (0.7 / 18.0)
			ctx.move(to: CGPoint(x: dividerX, y: outer.minY))
			ctx.addLine(to: CGPoint(x: dividerX, y: outer.maxY))
			ctx.strokePath()

			let plusHalf = s * (2.05 / 18.0)
			let cx = (dividerX + outer.maxX) * 0.5
			let cy = outer.midY
			ctx.move(to: CGPoint(x: cx - plusHalf, y: cy))
			ctx.addLine(to: CGPoint(x: cx + plusHalf, y: cy))
			ctx.move(to: CGPoint(x: cx, y: cy - plusHalf))
			ctx.addLine(to: CGPoint(x: cx, y: cy + plusHalf))
			ctx.strokePath()

		case .newTab:
			let box = CGRect(
				x: ox + s * (2.2 / 18.0),
				y: oy + s * (2.2 / 18.0),
				width: s * (13.6 / 18.0),
				height: s * (13.6 / 18.0)
			)
			let corner = s * (3.0 / 18.0)
			ctx.addPath(CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil))
			ctx.strokePath()

			let plusHalf = s * (2.8 / 18.0)
			let cx = box.midX
			let cy = box.midY
			ctx.move(to: CGPoint(x: cx - plusHalf, y: cy))
			ctx.addLine(to: CGPoint(x: cx + plusHalf, y: cy))
			ctx.move(to: CGPoint(x: cx, y: cy - plusHalf))
			ctx.addLine(to: CGPoint(x: cx, y: cy + plusHalf))
			ctx.strokePath()
		}

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}
}

private struct SidebarPlusActionRow: View {
	let title: String
	let glyph: ArcPlusMenuGlyph
	let shortcut: String?
	let palette: BrowserAppearance.PlusPopoverPalette
	let isDisabled: Bool
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var primaryColor: Color {
		Color(nsColor: isDisabled ? palette.disabledText : palette.primaryText)
	}

	private var shortcutColor: Color {
		Color(nsColor: isDisabled ? palette.disabledShortcutText : palette.shortcutText)
	}

	private var hoverFill: Color {
		guard hovered && !isDisabled else { return .clear }
		return Color(nsColor: palette.hoverFill)
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: 11) {
				ArcPlusMenuGlyphView(glyph: glyph, color: primaryColor)

				Text(title)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(primaryColor)
					.lineLimit(1)
					.truncationMode(.tail)

				Spacer(minLength: 8)

				if let shortcut {
					Text(shortcut)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(shortcutColor)
						.lineLimit(1)
						.fixedSize(horizontal: true, vertical: false)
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
