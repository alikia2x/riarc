import AppKit
import SwiftUI

// MARK: - Deterministic URL Bar Folding Layout

enum ExtensionURLBarLayout {
	static let minimumDomainWidth: CGFloat = 76
	static let sidebarButtonSize: CGFloat = 24
	static let sidebarButtonSpacing: CGFloat = 2
	static let splitPaneButtonSize: CGFloat = 26
	static let splitPaneButtonSpacing: CGFloat = 8

	/// Computes how many pinned extension icons fit in the URL bar without
	/// starving the domain label. Excess pinned extensions automatically fold
	/// into Site Controls.
	static func visiblePinnedCount(
		availableURLBarWidth: CGFloat,
		totalPinnedCount: Int,
		trailingControlsWidth: CGFloat,
		leadingPadding: CGFloat = SidebarHeaderView.urlBarLeadingPadding,
		trailingPadding: CGFloat = SidebarHeaderView.urlBarTrailingPadding,
		buttonSize: CGFloat = sidebarButtonSize,
		spacing: CGFloat = sidebarButtonSpacing,
		minimumDomainWidth: CGFloat = minimumDomainWidth
	) -> Int {
		guard totalPinnedCount > 0, availableURLBarWidth > 0, buttonSize > 0 else {
			return 0
		}
		let fixedPadding = leadingPadding + trailingPadding + trailingControlsWidth + 4
		let remainingForExtensions = availableURLBarWidth - fixedPadding - minimumDomainWidth
		guard remainingForExtensions >= buttonSize else {
			return 0
		}
		let slotWidth = buttonSize + spacing
		let fitting = Int(floor((remainingForExtensions + spacing) / slotWidth))
		return min(totalPinnedCount, max(0, fitting))
	}

	static func shouldShowPinnedExtensions(
		isBlankURL: Bool,
		isCommandBarOpen: Bool,
		pinnedCount: Int
	) -> Bool {
		!isBlankURL && !isCommandBarOpen && pinnedCount > 0
	}
}

// MARK: - Extension Icon + Badge View

struct ExtensionIconWithBadgeView: View {
	let extensionInfo: SDKExtensionInfo
	let iconImage: NSImage?
	var iconSize: CGFloat = 16
	var fallbackColor: Color = .secondary

	private var badgeText: String {
		extensionInfo.badgeText.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var badgeBackground: Color {
		if let custom = extensionInfo.badgeBackgroundColor {
			return Color(nsColor: custom)
		}
		return Color(red: 0.25, green: 0.36, blue: 0.88)
	}

	private var badgeForeground: Color {
		if let custom = extensionInfo.badgeTextColor {
			return Color(nsColor: custom)
		}
		return Color.white
	}

	var body: some View {
		ZStack(alignment: .bottomTrailing) {
			Group {
				if let iconImage {
					Image(nsImage: iconImage)
						.renderingMode(.original)
						.resizable()
						.interpolation(.high)
						.scaledToFit()
				} else {
					Image(systemName: "puzzlepiece.extension.fill")
						.font(.system(size: iconSize * 0.78, weight: .medium))
						.foregroundColor(fallbackColor)
				}
			}
			.frame(width: iconSize, height: iconSize)
			.opacity(extensionInfo.isActionEnabled ? 1.0 : 0.45)

			if !badgeText.isEmpty {
				Text(String(badgeText.prefix(4)))
					.font(.system(size: 7.5, weight: .bold))
					.foregroundColor(badgeForeground)
					.lineLimit(1)
					.padding(.horizontal, 2.5)
					.frame(minWidth: 11, minHeight: 10)
					.background(
						RoundedRectangle(cornerRadius: 3, style: .continuous)
							.fill(badgeBackground)
					)
					.offset(x: 3, y: 2.5)
			}
		}
	}
}

// MARK: - AppKit Left-Click / Right-Click / Anchor Host

final class ExtensionActionTriggerNSView: NSView {
	var extensionID: String = ""
	var tabHandle: EngineTabHandle? = nil
	var onHoverChanged: ((Bool) -> Void)?
	var onLeftClick: ((NSView) -> Void)?
	var onRightClick: ((NSView, NSEvent) -> Void)?
	var onAnchorChanged: ((String, NSView?) -> Void)?

	private var trackingArea: NSTrackingArea?
	private var isPressed = false
	private var suppressNextLeftClickOnMouseUp = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	/// Suppresses the upcoming mouseUp action invocation when the mouseDown that started
	/// this click already dismissed the active popup for this same extension button.
	func suppressNextLeftClick() {
		suppressNextLeftClickOnMouseUp = true
		isPressed = false
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			onAnchorChanged?(extensionID, self)
		} else {
			isPressed = false
			suppressNextLeftClickOnMouseUp = false
			onHoverChanged?(false)
			onAnchorChanged?(extensionID, nil)
		}
	}

	override func mouseEntered(with event: NSEvent) {
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		isPressed = false
		suppressNextLeftClickOnMouseUp = false
		onHoverChanged?(false)
	}

	override func mouseDown(with event: NSEvent) {
		ArcTooltipController.shared.hideImmediately()
		if event.modifierFlags.contains(.control) {
			suppressNextLeftClickOnMouseUp = false
			onRightClick?(self, event)
			return
		}
		if suppressNextLeftClickOnMouseUp {
			isPressed = false
			return
		}
		isPressed = true
	}

	override func mouseUp(with event: NSEvent) {
		if suppressNextLeftClickOnMouseUp {
			suppressNextLeftClickOnMouseUp = false
			isPressed = false
			return
		}
		let wasPressed = isPressed
		isPressed = false
		guard wasPressed else { return }
		let local = convert(event.locationInWindow, from: nil)
		if bounds.contains(local) {
			onLeftClick?(self)
		}
	}

	override func rightMouseDown(with event: NSEvent) {
		ArcTooltipController.shared.hideImmediately()
		onRightClick?(self, event)
	}

	override func accessibilityPerformPress() -> Bool {
		onLeftClick?(self)
		return true
	}
}

private struct ExtensionActionTriggerBridge: NSViewRepresentable {
	let extensionID: String
	var tabHandle: EngineTabHandle? = nil
	let accessibilityLabel: String
	let onHoverChanged: (Bool) -> Void
	let onLeftClick: (NSView) -> Void
	let onRightClick: (NSView, NSEvent) -> Void
	var onAnchorChanged: ((String, NSView?) -> Void)? = nil

	func makeNSView(context: Context) -> ExtensionActionTriggerNSView {
		let view = ExtensionActionTriggerNSView(frame: .zero)
		apply(to: view)
		return view
	}

	func updateNSView(_ nsView: ExtensionActionTriggerNSView, context: Context) {
		apply(to: nsView)
	}

	static func dismantleNSView(_ nsView: ExtensionActionTriggerNSView, coordinator: ()) {
		nsView.onHoverChanged?(false)
		nsView.onAnchorChanged?(nsView.extensionID, nil)
	}

	private func apply(to view: ExtensionActionTriggerNSView) {
		if view.extensionID != extensionID && !view.extensionID.isEmpty {
			view.onAnchorChanged?(view.extensionID, nil)
		}
		view.extensionID = extensionID
		view.tabHandle = tabHandle
		view.setAccessibilityLabel(accessibilityLabel)
		view.onHoverChanged = onHoverChanged
		view.onLeftClick = onLeftClick
		view.onRightClick = onRightClick
		view.onAnchorChanged = onAnchorChanged
		if view.window != nil {
			onAnchorChanged?(extensionID, view)
		}
	}
}

// MARK: - URL Bar & Split View Pinned Extension Icons Cluster

struct URLBarPinnedExtensionsView: View {
	@ObservedObject var extensionsState: ExtensionsViewState
	let availableWidth: CGFloat
	let trailingControlsWidth: CGFloat
	let isHidden: Bool
	let tabHandle: EngineTabHandle?
	let hoverFill: NSColor
	let activeFill: NSColor
	let fallbackIconColor: NSColor
	var buttonSize: CGFloat = ExtensionURLBarLayout.sidebarButtonSize
	var spacing: CGFloat = ExtensionURLBarLayout.sidebarButtonSpacing
	var cornerRadius: CGFloat = SidebarHeaderView.urlBarActionButtonCornerRadius
	var leadingPadding: CGFloat = SidebarHeaderView.urlBarLeadingPadding
	var trailingPadding: CGFloat = SidebarHeaderView.urlBarTrailingPadding
	var onRegisterAnchor: ((String, NSView?) -> Void)? = nil

	private var allPinned: [SDKExtensionInfo] {
		extensionsState.pinnedExtensions(forTabHandle: tabHandle)
	}

	private var visibleExtensions: [SDKExtensionInfo] {
		guard ExtensionURLBarLayout.shouldShowPinnedExtensions(
			isBlankURL: false,
			isCommandBarOpen: isHidden,
			pinnedCount: allPinned.count
		) else {
			return []
		}
		let count = ExtensionURLBarLayout.visiblePinnedCount(
			availableURLBarWidth: availableWidth,
			totalPinnedCount: allPinned.count,
			trailingControlsWidth: trailingControlsWidth,
			leadingPadding: leadingPadding,
			trailingPadding: trailingPadding,
			buttonSize: buttonSize,
			spacing: spacing
		)
		return Array(allPinned.prefix(count))
	}

	var body: some View {
		if !visibleExtensions.isEmpty {
			HStack(spacing: spacing) {
				ForEach(visibleExtensions) { ext in
					URLBarPinnedExtensionButton(
						extensionInfo: ext,
						tabHandle: tabHandle,
						iconImage: extensionsState.iconImage(for: ext),
						isPopupActive: extensionsState.isPopupActive(forExtensionID: ext.id, tabHandle: tabHandle),
						buttonSize: buttonSize,
						cornerRadius: cornerRadius,
						hoverFill: hoverFill,
						activeFill: activeFill,
						fallbackIconColor: fallbackIconColor,
						onLeftClick: { anchorView in
							extensionsState.onInvokeAction?(ext.id, tabHandle, anchorView, nil)
						},
						onRightClick: { anchorView, event in
							extensionsState.onPresentContextMenu?(ext.id, tabHandle, anchorView, event)
						},
						onRegisterAnchor: onRegisterAnchor
					)
				}
			}
			.fixedSize()
		}
	}
}

private struct URLBarPinnedExtensionButton: View {
	let extensionInfo: SDKExtensionInfo
	let tabHandle: EngineTabHandle?
	let iconImage: NSImage?
	let isPopupActive: Bool
	let buttonSize: CGFloat
	let cornerRadius: CGFloat
	let hoverFill: NSColor
	let activeFill: NSColor
	let fallbackIconColor: NSColor
	let onLeftClick: (NSView) -> Void
	let onRightClick: (NSView, NSEvent) -> Void
	var onRegisterAnchor: ((String, NSView?) -> Void)? = nil

	@State private var hovered = false

	var body: some View {
		ExtensionIconWithBadgeView(
			extensionInfo: extensionInfo,
			iconImage: iconImage,
			iconSize: 16,
			fallbackColor: Color(nsColor: fallbackIconColor)
		)
		.frame(width: buttonSize, height: buttonSize)
		.background(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.fill(Color(nsColor: isPopupActive ? activeFill : (hovered ? hoverFill : .clear)))
		)
		.overlay(
			ExtensionActionTriggerBridge(
				extensionID: extensionInfo.id,
				tabHandle: tabHandle,
				accessibilityLabel: extensionInfo.displayTitle,
				onHoverChanged: { hovered = $0 },
				onLeftClick: onLeftClick,
				onRightClick: onRightClick,
				onAnchorChanged: onRegisterAnchor
			)
		)
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(
			ArcTooltipContent(title: extensionInfo.displayTitle),
			isHovered: hovered && !isPopupActive,
			enabled: !isPopupActive
		)
	}
}

// MARK: - Site Controls Extensions Grid Section

struct SiteControlsExtensionsSectionView: View {
	static let columnsCount = 4
	static let tileHeight: CGFloat = 40
	static let tileCornerRadius: CGFloat = 10
	static let tileSpacing: CGFloat = 8

	@ObservedObject var extensionsState: ExtensionsViewState
	let isDarkSurface: Bool
	let onDismissPopover: () -> Void
	let onAddExtension: () -> Void
	var onManageExtensions: (() -> Void)? = nil

	@State private var headerHovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var enabledExtensions: [SDKExtensionInfo] {
		extensionsState.enabledExtensions
	}

	private var gridColumns: [GridItem] {
		Array(repeating: GridItem(.flexible(), spacing: Self.tileSpacing), count: Self.columnsCount)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("Extensions")
					.font(.system(size: 13.5, weight: .semibold))
					.foregroundColor(.primary)

				Spacer(minLength: 4)

				Button("Manage") {
					ArcTooltipController.shared.hideImmediately()
					onDismissPopover()
					if let onManageExtensions {
						onManageExtensions()
					} else {
						extensionsState.onOpenManageExtensions?()
					}
				}
				.buttonStyle(.plain)
				.focusable(false)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(.secondary)
				.opacity(headerHovered ? 1 : 0)
				.allowsHitTesting(headerHovered)
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: headerHovered)
				.accessibilityLabel(Text("Manage Extensions"))
			}

			LazyVGrid(columns: gridColumns, alignment: .leading, spacing: Self.tileSpacing) {
				ForEach(enabledExtensions) { ext in
					SiteControlExtensionTile(
						extensionInfo: ext,
						iconImage: extensionsState.iconImage(for: ext),
						isDarkSurface: isDarkSurface,
						onLeftClick: { anchorView in
							let screenRect: NSRect? = anchorView.window.map { win in
								let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
								return win.convertToScreen(rectInWindow)
							}
							ArcTooltipController.shared.hideImmediately()
							onDismissPopover()
							DispatchQueue.main.async {
								extensionsState.onInvokeAction?(ext.id, nil, nil, screenRect)
							}
						},
						onRightClick: { anchorView, event in
							extensionsState.onPresentContextMenu?(ext.id, nil, anchorView, event)
						},
						onTogglePin: {
							extensionsState.onTogglePin?(ext.id, !ext.isPinned)
						}
					)
				}

				SiteControlAddExtensionTile(isDarkSurface: isDarkSurface) {
					ArcTooltipController.shared.hideImmediately()
					onDismissPopover()
					onAddExtension()
				}
			}
		}
		.contentShape(Rectangle())
		.onHover { headerHovered = $0 }
	}
}

private struct SiteControlExtensionTile: View {
	let extensionInfo: SDKExtensionInfo
	let iconImage: NSImage?
	let isDarkSurface: Bool
	let onLeftClick: (NSView) -> Void
	let onRightClick: (NSView, NSEvent) -> Void
	let onTogglePin: () -> Void

	@State private var hovered = false
	@State private var pinHovered = false

	private var tileFill: Color {
		if isDarkSurface {
			return Color.white.opacity(hovered || pinHovered ? 0.18 : 0.11)
		}
		return Color.black.opacity(hovered || pinHovered ? 0.13 : 0.08)
	}

	private var pinBadgeFill: Color {
		if extensionInfo.isPinned {
			return isDarkSurface ? Color.white.opacity(pinHovered ? 1.0 : 0.92) : Color.black.opacity(pinHovered ? 1.0 : 0.88)
		}
		return isDarkSurface ? Color(white: 0.28).opacity(pinHovered ? 1.0 : 0.92) : Color.white.opacity(pinHovered ? 1.0 : 0.95)
	}

	private var pinBadgeForeground: Color {
		if extensionInfo.isPinned {
			return isDarkSurface ? Color.black : Color.white
		}
		return isDarkSurface ? Color.white.opacity(0.9) : Color.black.opacity(0.75)
	}

	private var showPinButton: Bool {
		extensionInfo.isPinned || hovered || pinHovered
	}

	var body: some View {
		ZStack(alignment: .topTrailing) {
			ExtensionIconWithBadgeView(
				extensionInfo: extensionInfo,
				iconImage: iconImage,
				iconSize: 18,
				fallbackColor: .primary
			)
			.frame(maxWidth: .infinity)
			.frame(height: SiteControlsExtensionsSectionView.tileHeight)
			.background(
				RoundedRectangle(cornerRadius: SiteControlsExtensionsSectionView.tileCornerRadius, style: .continuous)
					.fill(tileFill)
			)
			.overlay(
				ExtensionActionTriggerBridge(
					extensionID: extensionInfo.id,
					accessibilityLabel: extensionInfo.isPinned
						? "\(extensionInfo.displayTitle), Pinned"
						: extensionInfo.displayTitle,
					onHoverChanged: { hovered = $0 },
					onLeftClick: onLeftClick,
					onRightClick: onRightClick
				)
			)
			.arcHoverTransition(value: hovered)
			.arcPillTooltip(
				ArcTooltipContent(title: extensionInfo.displayTitle),
				isHovered: hovered && !pinHovered,
				enabled: !pinHovered
			)

			if showPinButton {
				Button {
					ArcTooltipController.shared.hideImmediately()
					onTogglePin()
				} label: {
					Image(systemName: extensionInfo.isPinned ? "pin.fill" : "pin")
						.font(.system(size: 8.5, weight: .bold))
						.foregroundColor(pinBadgeForeground)
						.rotationEffect(.degrees(45))
						.frame(width: 18, height: 18)
						.background(Circle().fill(pinBadgeFill))
						.overlay(
							Circle()
								.strokeBorder(
									isDarkSurface ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
									lineWidth: extensionInfo.isPinned ? 0 : 0.5
								)
						)
						.shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.focusable(false)
				.offset(x: 4, y: -4)
				.onHover { pinHovered = $0 }
				.arcPillTooltip(
					ArcTooltipContent(title: extensionInfo.isPinned ? "Unpin Extension" : "Pin Extension"),
					isHovered: pinHovered,
					enabled: true
				)
				.accessibilityLabel(Text(extensionInfo.isPinned ? "Unpin \(extensionInfo.displayTitle)" : "Pin \(extensionInfo.displayTitle)"))
			}
		}
	}
}

private struct SiteControlAddExtensionTile: View {
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	private var tileFill: Color {
		if isDarkSurface {
			return Color.white.opacity(hovered ? 0.18 : 0.11)
		}
		return Color.black.opacity(hovered ? 0.13 : 0.08)
	}

	var body: some View {
		Button(action: action) {
			Image(systemName: "plus")
				.font(.system(size: 14, weight: .medium))
				.foregroundColor(.primary)
				.frame(maxWidth: .infinity)
				.frame(height: SiteControlsExtensionsSectionView.tileHeight)
				.background(
					RoundedRectangle(cornerRadius: SiteControlsExtensionsSectionView.tileCornerRadius, style: .continuous)
						.fill(tileFill)
				)
				.contentShape(
					RoundedRectangle(cornerRadius: SiteControlsExtensionsSectionView.tileCornerRadius, style: .continuous)
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(
			ArcTooltipContent(title: "Add Extension"),
			isHovered: hovered,
			enabled: true
		)
		.accessibilityLabel(Text("Add Extension"))
	}
}
