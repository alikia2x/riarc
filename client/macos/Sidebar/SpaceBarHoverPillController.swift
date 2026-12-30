import AppKit
import SwiftUI

// MARK: - Original Arc Space Hover Capsule Pill (via AnchoredPanelPresenter)

struct SidebarSpaceHoverPillModel: Equatable {
	let spaceName: String
	let profileName: String
	let shortcutKeycaps: [String]

	static func shortcutKeycaps(forSpaceIndex index: Int) -> [String] {
		guard index >= 0 && index < 9 else { return [] }
		return ["⌃", "\(index + 1)"]
	}
}

enum SidebarSpaceHoverPillLayout {
	static let shadowPadding: CGFloat = 24
	static let anchorGapY: CGFloat = 8
	static let maxContentWidth: CGFloat = 340
	static let maxPanelWidth: CGFloat = maxContentWidth + shadowPadding * 2
	static let maxProposalHeight: CGFloat = 120

	struct ResolvedPlacement: Equatable {
		let origin: NSPoint
		let isAboveAnchor: Bool
	}

	static func panelPlacement(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> ResolvedPlacement {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)
		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)

		var contentX = anchorRectInScreen.midX - contentWidth * 0.5
		contentX = min(max(safeBounds.minX, contentX), max(safeBounds.minX, safeBounds.maxX - contentWidth))

		var isAboveAnchor = true
		var contentY = anchorRectInScreen.maxY + anchorGapY
		if contentY + contentHeight > safeBounds.maxY {
			contentY = anchorRectInScreen.minY - anchorGapY - contentHeight
			isAboveAnchor = false
		}
		contentY = min(max(safeBounds.minY, contentY), max(safeBounds.minY, safeBounds.maxY - contentHeight))

		return ResolvedPlacement(
			origin: NSPoint(
				x: (contentX - shadowPadding).rounded(),
				y: (contentY - shadowPadding).rounded()
			),
			isAboveAnchor: isAboveAnchor
		)
	}

	static func panelOrigin(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> NSPoint {
		panelPlacement(
			anchorRectInScreen: anchorRectInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreenFrame
		).origin
	}
}

typealias SidebarSpaceHoverPillPanel = AnchoredPanel

final class SidebarSpaceHoverPillController {
	static let shared = SidebarSpaceHoverPillController()
	static let initialHoverDelay: TimeInterval = 0.14

	private let presenter: AnchoredPanelPresenter
	private var hostingController: NSHostingController<SidebarSpaceHoverPillCardView>?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0

	private(set) var activeModel: SidebarSpaceHoverPillModel?
	private(set) var isVisible = false

	var activePanel: SidebarSpaceHoverPillPanel? {
		isVisible ? presenter.activePanel : nil
	}

	init() {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.elevatesAboveParent = true
		config.keyWithoutMain = false
		config.ignoresMouseEvents = true
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.shadowStyle = .none(padding: SidebarSpaceHoverPillLayout.shadowPadding)
		config.dismissMode = .anyInteraction
		config.dismissOnParentResignKey = true
		config.dismissOnAppResignActive = true
		self.presenter = AnchoredPanelPresenter(configuration: config)
		self.presenter.onDismiss = { [weak self] _ in
			self?.hideImmediately()
		}
	}

	func scheduleShow(
		ownerID: UUID,
		model: SidebarSpaceHoverPillModel,
		anchorView: NSView,
		delay: TimeInterval? = nil,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) {
		showWorkItem?.cancel()
		showWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		presenter.armPendingDismissMonitors(for: anchorView.window)

		let effectiveDelay = delay ?? (isVisible ? 0 : Self.initialHoverDelay)
		if effectiveDelay <= 0 {
			presentNow(
				ownerID: ownerID,
				model: model,
				anchorView: anchorView,
				explicitTheme: explicitTheme,
				explicitAppearance: explicitAppearance
			)
			return
		}

		let work = DispatchWorkItem { [weak self, weak anchorView] in
			guard let self,
			      self.generation == expectedGeneration,
			      self.activeOwnerID == ownerID,
			      let anchorView,
			      let window = anchorView.window,
			      !anchorView.isHiddenOrHasHiddenAncestor else {
				return
			}
			let pointerInScreen = NSEvent.mouseLocation
			let pointerInWindow = window.convertPoint(fromScreen: pointerInScreen)
			let localPoint = anchorView.convert(pointerInWindow, from: nil)
			guard anchorView.bounds.insetBy(dx: -2, dy: -2).contains(localPoint) else {
				self.cancelOrHide(ownerID: ownerID)
				return
			}
			self.presentNow(
				ownerID: ownerID,
				model: model,
				anchorView: anchorView,
				explicitTheme: explicitTheme,
				explicitAppearance: explicitAppearance
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: work)
	}

	func cancelOrHide(ownerID: UUID) {
		guard activeOwnerID == ownerID else { return }
		hideImmediately()
	}

	func resetForTesting() {
		hideImmediately()
		presenter.resetForTesting()
		hostingController = nil
	}

	func hideImmediately() {
		generation &+= 1
		showWorkItem?.cancel()
		showWorkItem = nil
		activeOwnerID = nil
		activeModel = nil
		isVisible = false
		presenter.hide(notify: false)
	}

	private func presentNow(
		ownerID: UUID,
		model: SidebarSpaceHoverPillModel,
		anchorView: NSView,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor else {
			hideImmediately()
			return
		}
		showWorkItem = nil
		activeOwnerID = ownerID
		activeModel = model

		let style = ArcTooltipController.resolveTooltipStyle(
			for: anchorView,
			explicitTheme: explicitTheme,
			explicitAppearance: explicitAppearance
		)
		let controller = ensureHostingController(model: model, style: style)
		let panelSize = Self.measurePanelSize(for: model, style: style, using: controller)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: nil, parentWindow: parentWindow)
		let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorRectInScreen = parentWindow.convertToScreen(anchorRectInWindow)
		let origin = SidebarSpaceHoverPillLayout.panelOrigin(
			anchorRectInScreen: anchorRectInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)

		presenter.present(
			contentView: controller.view,
			paddedFrame: NSRect(origin: origin, size: panelSize),
			parentWindow: parentWindow,
			isDark: style.isDark
		)
		isVisible = true
	}

	private static func measurePanelSize(
		for model: SidebarSpaceHoverPillModel,
		style: BrowserAppearance.ArcTooltipStyle,
		using hostingController: NSHostingController<SidebarSpaceHoverPillCardView>
	) -> NSSize {
		hostingController.rootView = SidebarSpaceHoverPillCardView(model: model, style: style)
		let proposal = CGSize(
			width: SidebarSpaceHoverPillLayout.maxPanelWidth,
			height: SidebarSpaceHoverPillLayout.maxProposalHeight
		)
		let measured = hostingController.sizeThatFits(in: proposal)
		return NSSize(
			width: min(SidebarSpaceHoverPillLayout.maxPanelWidth, max(60, measured.width.rounded(.up))),
			height: max(36, measured.height.rounded(.up))
		)
	}

	private func ensureHostingController(
		model: SidebarSpaceHoverPillModel,
		style: BrowserAppearance.ArcTooltipStyle
	) -> NSHostingController<SidebarSpaceHoverPillCardView> {
		if let hostingController {
			return hostingController
		}
		let controller = NSHostingController(rootView: SidebarSpaceHoverPillCardView(model: model, style: style))
		controller.sizingOptions = []
		controller.safeAreaRegions = []
		controller.view.wantsLayer = true
		controller.view.clipsToBounds = false
		controller.view.layer?.backgroundColor = NSColor.clear.cgColor
		controller.view.layer?.masksToBounds = false
		self.hostingController = controller
		return controller
	}

	deinit {
		hideImmediately()
	}
}

private struct SidebarSpaceProfileSmileyBadge: View {
	let isDark: Bool
	let foreground: Color

	var body: some View {
		ZStack {
			Circle()
				.fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
			ArcProfileSmileyGlyph(size: 11.5, color: foreground)
		}
		.frame(width: 16, height: 16)
	}
}

private struct SidebarSpaceHoverKeycapView: View {
	let token: String
	let style: BrowserAppearance.ArcTooltipStyle

	var body: some View {
		Text(token)
			.font(.system(size: 11.5, weight: .semibold))
			.foregroundColor(Color(nsColor: style.keycapText))
			.padding(.horizontal, token.count > 1 ? 5 : 0)
			.frame(minWidth: 21, minHeight: 21)
			.background(
				RoundedRectangle(cornerRadius: 5.5, style: .continuous)
					.fill(
						LinearGradient(
							colors: [
								Color(nsColor: style.keycapTop),
								Color(nsColor: style.keycapBottom)
							],
							startPoint: .top,
							endPoint: .bottom
						)
					)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 5.5, style: .continuous)
					.strokeBorder(Color(nsColor: style.keycapBorder), lineWidth: 0.85)
			)
			.shadow(color: Color.black.opacity(style.isDark ? 0.36 : 0.22), radius: 0.5, x: 0, y: 1.0)
	}
}

struct SidebarSpaceHoverPillCardView: View {
	let model: SidebarSpaceHoverPillModel
	let style: BrowserAppearance.ArcTooltipStyle

	private var surfaceFill: Color {
		style.isDark
			? Color(nsColor: style.background)
			: Color(.sRGB, red: 0.965, green: 0.968, blue: 0.965, opacity: 0.98)
	}

	private var borderColor: Color {
		style.isDark ? Color(nsColor: style.border) : Color.black.opacity(0.08)
	}

	private var titleColor: Color {
		style.isDark ? Color(nsColor: style.titleText) : Color.black.opacity(0.90)
	}

	private var profilePillFill: Color {
		style.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
	}

	private var profileTextColor: Color {
		style.isDark ? Color(nsColor: style.titleText).opacity(0.86) : Color.black.opacity(0.76)
	}

	var body: some View {
		HStack(spacing: 7) {
			Text(model.spaceName)
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(titleColor)
				.lineLimit(1)
				.truncationMode(.tail)

			if !model.profileName.isEmpty {
				HStack(spacing: 4.5) {
					SidebarSpaceProfileSmileyBadge(
						isDark: style.isDark,
						foreground: profileTextColor
					)
					Text(model.profileName)
						.font(.system(size: 12.5, weight: .regular))
						.foregroundColor(profileTextColor)
						.lineLimit(1)
						.truncationMode(.tail)
				}
				.padding(.leading, 3.5)
				.padding(.trailing, 8)
				.padding(.vertical, 3)
				.background(
					Capsule(style: .continuous)
						.fill(profilePillFill)
				)
			}

			if !model.shortcutKeycaps.isEmpty {
				HStack(spacing: 4) {
					ForEach(Array(model.shortcutKeycaps.enumerated()), id: \.offset) { _, token in
						SidebarSpaceHoverKeycapView(token: token, style: style)
					}
				}
				.fixedSize()
				.layoutPriority(1)
			}
		}
		.padding(.leading, 12)
		.padding(.trailing, model.shortcutKeycaps.isEmpty ? 10 : 7)
		.padding(.vertical, 5)
		.fixedSize(horizontal: false, vertical: true)
		.background(
			Capsule(style: .continuous)
				.fill(surfaceFill)
		)
		.overlay(
			Capsule(style: .continuous)
				.stroke(borderColor, lineWidth: 0.6)
		)
		.shadow(
			color: Color.black.opacity(style.isDark ? 0.44 : 0.18),
			radius: style.isDark ? 11 : 9,
			x: 0,
			y: 4
		)
		.padding(SidebarSpaceHoverPillLayout.shadowPadding)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}
