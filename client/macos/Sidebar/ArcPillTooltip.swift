import AppKit
import SwiftUI

struct ArcTooltipContent: Equatable {
	let title: String
	let subtitle: String?
	let shortcutKeycaps: [String]

	init(title: String, subtitle: String? = nil, shortcutKeycaps: [String] = []) {
		self.title = title
		self.subtitle = subtitle
		self.shortcutKeycaps = shortcutKeycaps
	}

	static func action(
		_ title: String,
		commandID: String? = nil,
		fallbackCommand: BrowserCommand? = nil,
		preferences: BrowserPreferences = .shared
	) -> ArcTooltipContent {
		let keycaps: [String]
		if let commandID, let binding = preferences.effectiveBinding(forCommandID: commandID) {
			keycaps = binding.keycapTokens
		} else if let fallbackCommand {
			let fallbackBinding = ShortcutBinding(
				keyEquivalent: fallbackCommand.keyEquivalent,
				modifiers: fallbackCommand.keyEquivalentModifierMask
			)
			keycaps = fallbackBinding.keycapTokens
		} else {
			keycaps = []
		}
		return ArcTooltipContent(title: title, subtitle: nil, shortcutKeycaps: keycaps)
	}

	static func tabRow(title: String) -> ArcTooltipContent {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		return ArcTooltipContent(
			title: trimmed.isEmpty ? "New Tab" : trimmed,
			subtitle: "Double-click to rename",
			shortcutKeycaps: []
		)
	}
}

enum ArcTooltipPlacement: Equatable {
	case below
	case above
}

enum ArcTooltipLayout {
	static let shadowPadding: CGFloat = 30
	static let cursorOffsetX: CGFloat = 6
	static let cursorOffsetY: CGFloat = 14
	static let anchorGapX: CGFloat = 4
	static let anchorGapY: CGFloat = 6
	static let maxTwoLineContentWidth: CGFloat = 260
	static let twoLineHorizontalPadding: CGFloat = 12
	static let maxTwoLinePanelWidth: CGFloat = maxTwoLineContentWidth + twoLineHorizontalPadding * 2 + shadowPadding * 2
	static let maxSingleLineContentWidth: CGFloat = 492
	static let maxSingleLinePanelWidth: CGFloat = maxSingleLineContentWidth + shadowPadding * 2
	static let maxProposalHeight: CGFloat = 400

	struct ResolvedPlacement: Equatable {
		let origin: NSPoint
		let placement: ArcTooltipPlacement
		let flippedHorizontal: Bool
	}

	static func measurementProposal(for content: ArcTooltipContent) -> CGSize {
		let hasSubtitle = content.subtitle.map { !$0.isEmpty } ?? false
		return CGSize(
			width: hasSubtitle ? maxTwoLinePanelWidth : maxSingleLinePanelWidth,
			height: maxProposalHeight
		)
	}

	static func panelPlacement(
		cursorInScreen: NSPoint,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> ResolvedPlacement {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)

		var contentX = cursorInScreen.x + cursorOffsetX
		var contentY = cursorInScreen.y - cursorOffsetY - contentHeight
		var flippedHorizontal = false
		var resolvedVertical: ArcTooltipPlacement = .below

		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)
		if contentX + contentWidth > safeBounds.maxX {
			contentX = cursorInScreen.x - contentWidth - cursorOffsetX
			flippedHorizontal = true
		}
		contentX = min(max(safeBounds.minX, contentX), max(safeBounds.minX, safeBounds.maxX - contentWidth))

		if contentY < safeBounds.minY {
			contentY = cursorInScreen.y + cursorOffsetY
			resolvedVertical = .above
		}
		contentY = min(max(safeBounds.minY, contentY), max(safeBounds.minY, safeBounds.maxY - contentHeight))

		return ResolvedPlacement(
			origin: NSPoint(
				x: (contentX - shadowPadding).rounded(),
				y: (contentY - shadowPadding).rounded()
			),
			placement: resolvedVertical,
			flippedHorizontal: flippedHorizontal
		)
	}

	static func panelOrigin(
		cursorInScreen: NSPoint,
		panelSize: NSSize,
		visibleScreenFrame: NSRect
	) -> NSPoint {
		panelPlacement(
			cursorInScreen: cursorInScreen,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreenFrame
		).origin
	}

	static func panelPlacement(
		anchorRectInScreen: NSRect,
		panelSize: NSSize,
		visibleScreenFrame: NSRect,
		preferredPlacement: ArcTooltipPlacement
	) -> ResolvedPlacement {
		let contentWidth = max(1, panelSize.width - shadowPadding * 2)
		let contentHeight = max(1, panelSize.height - shadowPadding * 2)
		let safeBounds = visibleScreenFrame.insetBy(dx: 8, dy: 8)

		var resolvedVertical = preferredPlacement
		var contentY: CGFloat
		switch preferredPlacement {
		case .above:
			contentY = anchorRectInScreen.maxY + anchorGapY
			if contentY + contentHeight > safeBounds.maxY {
				contentY = anchorRectInScreen.minY - anchorGapY - contentHeight
				resolvedVertical = .below
			}
		case .below:
			contentY = anchorRectInScreen.minY - anchorGapY - contentHeight
			if contentY < safeBounds.minY {
				contentY = anchorRectInScreen.maxY + anchorGapY
				resolvedVertical = .above
			}
		}
		contentY = min(max(safeBounds.minY, contentY), max(safeBounds.minY, safeBounds.maxY - contentHeight))

		var flippedHorizontal = false
		var contentX: CGFloat
		if resolvedVertical == .above {
			contentX = anchorRectInScreen.maxX + anchorGapX
		} else {
			// Anchor cleanly under the trailing edge of compact buttons (e.g. Clear, toolbar icons)
			// or beside wide rows without obscuring the hovered trigger.
			contentX = anchorRectInScreen.width <= 84
				? max(anchorRectInScreen.midX + 4, anchorRectInScreen.maxX - 8)
				: (anchorRectInScreen.minX + 12)
		}
		if contentX + contentWidth > safeBounds.maxX {
			contentX = anchorRectInScreen.minX - anchorGapX - contentWidth
			flippedHorizontal = true
		}
		contentX = min(max(safeBounds.minX, contentX), max(safeBounds.minX, safeBounds.maxX - contentWidth))

		return ResolvedPlacement(
			origin: NSPoint(
				x: (contentX - shadowPadding).rounded(),
				y: (contentY - shadowPadding).rounded()
			),
			placement: resolvedVertical,
			flippedHorizontal: flippedHorizontal
		)
	}
}

typealias ArcPillTooltipPanel = AnchoredPanel

final class ArcTooltipController {
	static let shared = ArcTooltipController()
	static let defaultHoverDelay: TimeInterval = 0.45

	private let presenter: AnchoredPanelPresenter
	private var hostingController: NSHostingController<ArcPillTooltipCardView>?
	private var activeOwnerID: UUID?
	private var showWorkItem: DispatchWorkItem?
	private var generation: UInt64 = 0

	private(set) var activeContent: ArcTooltipContent?
	private(set) var activeStyle: BrowserAppearance.ArcTooltipStyle?
	private(set) var activePlacement: ArcTooltipPlacement?
	private(set) var pendingContent: ArcTooltipContent?
	private(set) var isVisible = false

	var activePanel: ArcPillTooltipPanel? {
		isVisible ? presenter.activePanel : nil
	}

	var contentLayer: CALayer? {
		hostingController?.view.layer ?? presenter.contentLayer
	}

	init() {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.elevatesAboveParent = true
		config.keyWithoutMain = false
		config.ignoresMouseEvents = true
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.shadowStyle = .none(padding: ArcTooltipLayout.shadowPadding)
		config.dismissMode = .anyInteraction
		config.dismissOnParentResignKey = true
		config.dismissOnAppResignActive = true
		self.presenter = AnchoredPanelPresenter(configuration: config)
		self.presenter.onDismiss = { [weak self] _ in
			self?.hideImmediately()
		}
	}

	static func resolveTooltipStyle(
		for anchorView: NSView,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) -> BrowserAppearance.ArcTooltipStyle {
		let window = anchorView.window
		let layout: ArcLayoutContainerView? = {
			if let direct = window?.contentView as? ArcLayoutContainerView {
				return direct
			}
			if let parentLayout = window?.parent?.contentView as? ArcLayoutContainerView {
				return parentLayout
			}
			var cursor: NSView? = anchorView
			while let current = cursor {
				if let container = current as? ArcLayoutContainerView {
					return container
				}
				cursor = current.superview
			}
			return nil
		}()
		let resolvedTheme = explicitTheme ?? layout?.activeTheme ?? .default
		let resolvedAppearance: NSAppearance? = {
			if let explicitAppearance {
				return explicitAppearance
			}
			if resolvedTheme.appearance == nil, let layout {
				return layout.effectiveAppearance
			}
			return window?.effectiveAppearance ?? anchorView.effectiveAppearance
		}()
		return BrowserAppearance.tooltipStyle(for: resolvedTheme, effectiveAppearance: resolvedAppearance)
	}

	func scheduleShow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint? = nil,
		anchorToCursor: Bool = false,
		placement: ArcTooltipPlacement = .below,
		delay: TimeInterval = ArcTooltipController.defaultHoverDelay,
		theme: SpaceTheme? = nil,
		effectiveAppearance: NSAppearance? = nil
	) {
		showWorkItem?.cancel()
		showWorkItem = nil
		generation &+= 1
		let expectedGeneration = generation
		activeOwnerID = ownerID
		pendingContent = content
		presenter.armPendingDismissMonitors(for: anchorView.window)

		if delay <= 0 {
			let resolvedCursor = anchorToCursor ? (cursorInScreen ?? NSEvent.mouseLocation) : cursorInScreen
			presentNow(
				ownerID: ownerID,
				content: content,
				anchorView: anchorView,
				cursorInScreen: resolvedCursor,
				placement: placement,
				explicitTheme: theme,
				explicitAppearance: effectiveAppearance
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
			let pointerInScreen = cursorInScreen ?? NSEvent.mouseLocation
			let pointerInWindow = window.convertPoint(fromScreen: pointerInScreen)
			let localPoint = anchorView.convert(pointerInWindow, from: nil)
			guard anchorView.bounds.insetBy(dx: -2, dy: -2).contains(localPoint) else {
				self.cancelOrHide(ownerID: ownerID)
				return
			}
			let resolvedCursor = anchorToCursor ? pointerInScreen : cursorInScreen
			self.presentNow(
				ownerID: ownerID,
				content: content,
				anchorView: anchorView,
				cursorInScreen: resolvedCursor,
				placement: placement,
				explicitTheme: theme,
				explicitAppearance: effectiveAppearance
			)
		}
		showWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
		pendingContent = nil
		activeContent = nil
		activeStyle = nil
		activePlacement = nil
		isVisible = false
		presenter.hide(notify: false)
	}

	private func presentNow(
		ownerID: UUID,
		content: ArcTooltipContent,
		anchorView: NSView,
		cursorInScreen: NSPoint?,
		placement: ArcTooltipPlacement = .below,
		explicitTheme: SpaceTheme? = nil,
		explicitAppearance: NSAppearance? = nil
	) {
		guard let parentWindow = anchorView.window,
		      !anchorView.isHiddenOrHasHiddenAncestor else {
			hideImmediately()
			return
		}
		showWorkItem = nil
		pendingContent = nil
		activeOwnerID = ownerID
		activeContent = content

		let style = Self.resolveTooltipStyle(
			for: anchorView,
			explicitTheme: explicitTheme,
			explicitAppearance: explicitAppearance
		)
		activeStyle = style

		let controller = ensureHostingController(content: content, style: style)
		let panelSize = Self.measurePanelSize(for: content, style: style, flippedHorizontal: false, using: controller)

		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: nil, parentWindow: parentWindow)
		let origin: NSPoint
		let flippedHorizontal: Bool
		let resolvedPlacement: ArcTooltipPlacement
		if let cursorInScreen {
			let resolved = ArcTooltipLayout.panelPlacement(
				cursorInScreen: cursorInScreen,
				panelSize: panelSize,
				visibleScreenFrame: visibleScreen
			)
			origin = resolved.origin
			resolvedPlacement = resolved.placement
			activePlacement = resolvedPlacement
			flippedHorizontal = resolved.flippedHorizontal
		} else {
			let anchorRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
			let anchorRectInScreen = parentWindow.convertToScreen(anchorRectInWindow)
			let resolved = ArcTooltipLayout.panelPlacement(
				anchorRectInScreen: anchorRectInScreen,
				panelSize: panelSize,
				visibleScreenFrame: visibleScreen,
				preferredPlacement: placement
			)
			origin = resolved.origin
			resolvedPlacement = resolved.placement
			activePlacement = resolvedPlacement
			flippedHorizontal = resolved.flippedHorizontal
		}
		if flippedHorizontal || resolvedPlacement != .below {
			controller.rootView = ArcPillTooltipCardView(
				content: content,
				style: style,
				flippedHorizontal: flippedHorizontal,
				placement: resolvedPlacement
			)
		}

		presenter.present(
			contentView: controller.view,
			paddedFrame: NSRect(origin: origin, size: panelSize),
			parentWindow: parentWindow,
			isDark: style.isDark
		)
		isVisible = true
	}

	private static func measurePanelSize(
		for content: ArcTooltipContent,
		style: BrowserAppearance.ArcTooltipStyle,
		flippedHorizontal: Bool = false,
		using hostingController: NSHostingController<ArcPillTooltipCardView>
	) -> NSSize {
		hostingController.rootView = ArcPillTooltipCardView(
			content: content,
			style: style,
			flippedHorizontal: flippedHorizontal
		)
		let proposal = ArcTooltipLayout.measurementProposal(for: content)
		let measured = hostingController.sizeThatFits(in: proposal)
		return NSSize(
			width: max(40, measured.width.rounded(.up)),
			height: max(32, measured.height.rounded(.up))
		)
	}

	private func ensureHostingController(
		content: ArcTooltipContent,
		style: BrowserAppearance.ArcTooltipStyle
	) -> NSHostingController<ArcPillTooltipCardView> {
		if let hostingController {
			return hostingController
		}
		let controller = NSHostingController(rootView: ArcPillTooltipCardView(content: content, style: style))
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

private struct AsymmetricRoundedRectShape: Shape {
	let topLeading: CGFloat
	let topTrailing: CGFloat
	let bottomTrailing: CGFloat
	let bottomLeading: CGFloat

	func path(in rect: CGRect) -> Path {
		let maxR = min(rect.width, rect.height) / 2
		let tl = min(maxR, topLeading)
		let tr = min(maxR, topTrailing)
		let br = min(maxR, bottomTrailing)
		let bl = min(maxR, bottomLeading)

		var path = Path()
		path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
		path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
		path.addArc(
			center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
			radius: tr,
			startAngle: .degrees(-90),
			endAngle: .degrees(0),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
		path.addArc(
			center: CGPoint(x: rect.maxX - br, y: rect.maxY - br),
			radius: br,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
		path.addArc(
			center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl),
			radius: bl,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
		path.addArc(
			center: CGPoint(x: rect.minX + tl, y: rect.minY + tl),
			radius: tl,
			startAngle: .degrees(180),
			endAngle: .degrees(270),
			clockwise: false
		)
		path.closeSubpath()
		return path
	}
}

private struct ArcTooltipKeycapView: View {
	let token: String
	let style: BrowserAppearance.ArcTooltipStyle

	var body: some View {
		Text(token)
			.font(.system(size: 11.5, weight: .bold))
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
			.shadow(color: Color.black.opacity(style.isDark ? 0.36 : 0.24), radius: 0.6, x: 0, y: 1.1)
	}
}

struct ArcPillTooltipCardView: View {
	let content: ArcTooltipContent
	let style: BrowserAppearance.ArcTooltipStyle
	var flippedHorizontal: Bool = false
	var placement: ArcTooltipPlacement = .below

	static func cornerRadii(
		placement: ArcTooltipPlacement,
		flippedHorizontal: Bool
	) -> (topLeading: CGFloat, topTrailing: CGFloat, bottomTrailing: CGFloat, bottomLeading: CGFloat) {
		let isAbove = (placement == .above)
		let sharpLeading = !flippedHorizontal
		return (
			topLeading: (!isAbove && sharpLeading) ? 5 : 16,
			topTrailing: (!isAbove && !sharpLeading) ? 5 : 16,
			bottomTrailing: (isAbove && !sharpLeading) ? 5 : 16,
			bottomLeading: (isAbove && sharpLeading) ? 5 : 16
		)
	}

	private var shape: AsymmetricRoundedRectShape {
		let radii = Self.cornerRadii(placement: placement, flippedHorizontal: flippedHorizontal)
		return AsymmetricRoundedRectShape(
			topLeading: radii.topLeading,
			topTrailing: radii.topTrailing,
			bottomTrailing: radii.bottomTrailing,
			bottomLeading: radii.bottomLeading
		)
	}

	var body: some View {
		Group {
			if let subtitle = content.subtitle, !subtitle.isEmpty {
				VStack(alignment: .leading, spacing: 2) {
					Text(content.title)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color(nsColor: style.titleText))
						.lineLimit(2)
						.truncationMode(.tail)
						.fixedSize(horizontal: false, vertical: true)
					Text(subtitle)
						.font(.system(size: 11.5, weight: .regular))
						.foregroundColor(Color(nsColor: style.subtitleText))
						.lineLimit(1)
						.truncationMode(.tail)
						.fixedSize(horizontal: false, vertical: true)
				}
				.padding(.horizontal, ArcTooltipLayout.twoLineHorizontalPadding)
				.padding(.vertical, 8)
			} else {
				HStack(spacing: 9) {
					Text(content.title)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(Color(nsColor: style.titleText))
						.lineLimit(1)
						.fixedSize(horizontal: true, vertical: true)

					if !content.shortcutKeycaps.isEmpty {
						HStack(spacing: 4) {
							ForEach(Array(content.shortcutKeycaps.enumerated()), id: \.offset) { _, token in
								ArcTooltipKeycapView(token: token, style: style)
							}
						}
						.fixedSize()
					}
				}
				.padding(.leading, 13)
				.padding(.trailing, content.shortcutKeycaps.isEmpty ? 13 : 8)
				.padding(.vertical, 6.5)
				.fixedSize()
			}
		}
		.background(
			shape
				.fill(Color(nsColor: style.background))
		)
		.overlay(
			shape
				.stroke(Color(nsColor: style.border), lineWidth: 0.5)
		)
		.shadow(color: Color.black.opacity(style.shadowOpacity), radius: 9, x: 0, y: 4)
		.padding(ArcTooltipLayout.shadowPadding)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private final class ArcTooltipAnchorNSView: NSView {
	let ownerID = UUID()
	var onDetach: ((UUID) -> Void)?

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			onDetach?(ownerID)
		}
	}
}

private struct ArcTooltipBridge: NSViewRepresentable {
	let content: ArcTooltipContent?
	let isHovered: Bool
	let isEnabled: Bool
	let placement: ArcTooltipPlacement
	let anchorToCursor: Bool

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeNSView(context: Context) -> ArcTooltipAnchorNSView {
		let view = ArcTooltipAnchorNSView(frame: .zero)
		view.onDetach = { ownerID in
			ArcTooltipController.shared.cancelOrHide(ownerID: ownerID)
		}
		return view
	}

	func updateNSView(_ nsView: ArcTooltipAnchorNSView, context: Context) {
		let shouldShow = isHovered && isEnabled && content != nil
		if shouldShow, let content {
			if !context.coordinator.isActive
				|| context.coordinator.lastContent != content
				|| context.coordinator.lastPlacement != placement
				|| context.coordinator.lastAnchorToCursor != anchorToCursor {
				context.coordinator.isActive = true
				context.coordinator.lastContent = content
				context.coordinator.lastPlacement = placement
				context.coordinator.lastAnchorToCursor = anchorToCursor
				ArcTooltipController.shared.scheduleShow(
					ownerID: nsView.ownerID,
					content: content,
					anchorView: nsView,
					anchorToCursor: anchorToCursor,
					placement: placement
				)
			}
		} else if context.coordinator.isActive {
			context.coordinator.isActive = false
			context.coordinator.lastContent = nil
			context.coordinator.lastPlacement = nil
			context.coordinator.lastAnchorToCursor = nil
			ArcTooltipController.shared.cancelOrHide(ownerID: nsView.ownerID)
		}
	}

	static func dismantleNSView(_ nsView: ArcTooltipAnchorNSView, coordinator: Coordinator) {
		coordinator.isActive = false
		coordinator.lastContent = nil
		coordinator.lastPlacement = nil
		coordinator.lastAnchorToCursor = nil
		ArcTooltipController.shared.cancelOrHide(ownerID: nsView.ownerID)
	}

	final class Coordinator {
		var isActive = false
		var lastContent: ArcTooltipContent?
		var lastPlacement: ArcTooltipPlacement?
		var lastAnchorToCursor: Bool?
	}
}

extension View {
	func arcPillTooltip(
		_ content: ArcTooltipContent?,
		isHovered: Bool,
		enabled: Bool = true,
		placement: ArcTooltipPlacement = .below,
		anchorToCursor: Bool = false
	) -> some View {
		background(
			Group {
				if isHovered && enabled && content != nil {
					ArcTooltipBridge(
						content: content,
						isHovered: true,
						isEnabled: true,
						placement: placement,
						anchorToCursor: anchorToCursor
					)
				}
			}
		)
	}
}
