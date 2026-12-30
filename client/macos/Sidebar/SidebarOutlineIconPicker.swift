import AppKit
import SwiftUI

// MARK: - Anchored Icon Picker Popover Presenter for SidebarOutlineMenuController

private final class OutlineIconPickerDraftState: ObservableObject {
	@Published var selectedIcon: String
	@Published var colorTintHex: String?

	init(selectedIcon: String, colorTintHex: String? = nil) {
		self.selectedIcon = selectedIcon
		self.colorTintHex = colorTintHex
	}
}

private struct OutlineIconPickerRootView: View {
	@ObservedObject var draft: OutlineIconPickerDraftState
	let hasFolderTint: Bool
	let allowsReset: Bool
	let theme: SpaceTheme
	let onSelect: (String) -> Void
	let onReset: () -> Void
	let onTintChange: ((String?) -> Void)?
	let onPreferredSizeChange: (CGSize) -> Void

	var body: some View {
		SidebarIconPickerPopover(
			selectedIcon: $draft.selectedIcon,
			colorTintHex: hasFolderTint ? $draft.colorTintHex : nil,
			showsReset: allowsReset && !draft.selectedIcon.isEmpty,
			theme: theme,
			onSelect: onSelect,
			onReset: onReset,
			onTintChange: onTintChange,
			onPreferredSizeChange: onPreferredSizeChange
		)
	}
}

final class SidebarOutlineIconPickerPresenter {
	weak var model: SidebarViewModel?
	private(set) var presenter: AnchoredPanelPresenter?
	private var draftState: OutlineIconPickerDraftState?

	deinit { dismiss() }

	func dismiss() {
		presenter?.hide(notify: false)
		presenter = nil
		draftState = nil
	}

	func presentTabIconPicker(for node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		let draft = OutlineIconPickerDraftState(selectedIcon: node.iconName ?? "")
		let picker = OutlineIconPickerRootView(
			draft: draft,
			hasFolderTint: false,
			allowsReset: true,
			theme: theme,
			onSelect: { [weak self] symbol in
				self?.dismiss()
				self?.model?.updateItemIcon(node.id, iconName: symbol)
			},
			onReset: { [weak self] in
				self?.dismiss()
				self?.model?.updateItemIcon(node.id, iconName: nil)
			},
			onTintChange: nil,
			onPreferredSizeChange: { [weak self] newSize in
				self?.presenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: draft.selectedIcon)
		present(
			picker,
			draft: draft,
			preferredSize: SidebarIconPickerLayout.preferredSize(for: initialTab, hasFolderTint: false),
			anchorView: anchorView,
			theme: theme,
			appearance: appearance
		)
	}

	func presentFolderIconPicker(for node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		let initialIcon = (node.iconName == "folder" ? "" : (node.iconName ?? ""))
		let draft = OutlineIconPickerDraftState(selectedIcon: initialIcon, colorTintHex: node.colorTintHex)
		let picker = OutlineIconPickerRootView(
			draft: draft,
			hasFolderTint: true,
			allowsReset: true,
			theme: theme,
			onSelect: { [weak self, weak draft] symbol in
				guard let self, let draft else { return }
				draft.selectedIcon = symbol
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: symbol, colorTintHex: draft.colorTintHex)
			},
			onReset: { [weak self, weak draft] in
				guard let self, let draft else { return }
				draft.selectedIcon = ""
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: "folder", colorTintHex: draft.colorTintHex)
			},
			onTintChange: { [weak self, weak draft] hex in
				guard let self, let draft else { return }
				draft.colorTintHex = hex
				let icon = draft.selectedIcon.isEmpty ? "folder" : draft.selectedIcon
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: icon, colorTintHex: hex)
			},
			onPreferredSizeChange: { [weak self] newSize in
				self?.presenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: draft.selectedIcon)
		present(
			picker,
			draft: draft,
			preferredSize: SidebarIconPickerLayout.preferredSize(for: initialTab, hasFolderTint: true),
			anchorView: anchorView,
			theme: theme,
			appearance: appearance
		)
	}

	func presentSpaceIconPicker(for space: SpaceRecord, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		let draft = OutlineIconPickerDraftState(selectedIcon: space.iconName)
		let picker = OutlineIconPickerRootView(
			draft: draft,
			hasFolderTint: false,
			allowsReset: true,
			theme: theme,
			onSelect: { [weak self] symbol in
				self?.dismiss()
				self?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
			},
			onReset: { [weak self] in
				self?.dismiss()
				self?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
			},
			onTintChange: nil,
			onPreferredSizeChange: { [weak self] newSize in
				self?.presenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: draft.selectedIcon)
		present(
			picker,
			draft: draft,
			preferredSize: SidebarIconPickerLayout.preferredSize(for: initialTab, hasFolderTint: false),
			anchorView: anchorView,
			theme: theme,
			appearance: appearance
		)
	}

	private func present<V: View>(
		_ rootView: V,
		draft: OutlineIconPickerDraftState,
		preferredSize: CGSize,
		anchorView: NSView,
		theme: SpaceTheme,
		appearance: NSAppearance
	) {
		guard let parentWindow = anchorView.window else { return }
		dismiss()
		draftState = draft
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: appearance)
		let styled = rootView
			.background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isDark ? Color(.sRGB, red: 0.14, green: 0.14, blue: 0.16, opacity: 0.98) : Color.white))
			.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75))
		let hosting = NSHostingView(rootView: styled)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		let fitting = hosting.fittingSize
		let cardSize = NSSize(
			width: max(preferredSize.width, fitting.width.rounded(.up)),
			height: max(preferredSize.height, fitting.height.rounded(.up))
		)
		let anchorScreen = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: anchorScreen, parentWindow: parentWindow)
		let raw = NSRect(x: anchorScreen.maxX + 6, y: anchorScreen.midY - cardSize.height * 0.5, width: cardSize.width, height: cardSize.height)
		let clamped = AnchoredPlacementSolver.clampedCardFrame(raw, to: visibleScreen, margin: 8)

		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.keyWithoutMain = true
		config.dismissOnParentResignKey = false
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.locksFloatingSidebarAutoHide = true
		config.shadowStyle = .evenOddCutout(padding: 24, cornerRadius: 12)
		config.dismissMode = .outsideCardClickOnly
		let nextPresenter = AnchoredPanelPresenter(configuration: config)
		nextPresenter.onDismiss = { [weak self] _ in
			self?.presenter = nil
			self?.draftState = nil
		}
		presenter = nextPresenter
		nextPresenter.present(cardContentView: hosting, cardFrameInScreen: clamped, parentWindow: parentWindow, anchorControlView: anchorView, isDark: isDark)
	}
}
