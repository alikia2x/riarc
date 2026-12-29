import AppKit
import SwiftUI

// MARK: - Anchored Icon Picker Popover Presenter for SidebarOutlineMenuController

final class SidebarOutlineIconPickerPresenter {
	weak var model: SidebarViewModel?
	private var presenter: AnchoredPanelPresenter?
	private var draftIcon: String = ""
	private var draftTintHex: String?

	deinit { dismiss() }

	func dismiss() {
		presenter?.hide(notify: false)
		presenter = nil
	}

	func presentTabIconPicker(for node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		draftIcon = node.iconName ?? ""
		let binding = Binding<String>(get: { [weak self] in self?.draftIcon ?? "" }, set: { [weak self] in self?.draftIcon = $0 })
		let picker = SidebarIconPickerPopover(
			selectedIcon: binding,
			showsReset: !(node.iconName?.isEmpty ?? true),
			theme: theme,
			onSelect: { [weak self] symbol in
				self?.dismiss()
				self?.model?.updateItemIcon(node.id, iconName: symbol)
			},
			onReset: { [weak self] in
				self?.dismiss()
				self?.model?.updateItemIcon(node.id, iconName: nil)
			}
		)
		present(picker, anchorView: anchorView, theme: theme, appearance: appearance)
	}

	func presentFolderIconPicker(for node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		draftIcon = (node.iconName == "folder" ? "" : (node.iconName ?? ""))
		draftTintHex = node.colorTintHex
		let iconBinding = Binding<String>(get: { [weak self] in self?.draftIcon ?? "" }, set: { [weak self] in self?.draftIcon = $0 })
		let tintBinding = Binding<String?>(get: { [weak self] in self?.draftTintHex }, set: { [weak self] in self?.draftTintHex = $0 })
		let picker = SidebarIconPickerPopover(
			selectedIcon: iconBinding,
			colorTintHex: tintBinding,
			showsReset: !draftIcon.isEmpty,
			theme: theme,
			onSelect: { [weak self] symbol in
				guard let self else { return }
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: symbol, colorTintHex: self.draftTintHex)
			},
			onReset: { [weak self] in
				guard let self else { return }
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: "folder", colorTintHex: self.draftTintHex)
			},
			onTintChange: { [weak self] hex in
				guard let self else { return }
				let icon = self.draftIcon.isEmpty ? "folder" : self.draftIcon
				self.model?.updateFolderAppearance(node.id, title: nil, iconName: icon, colorTintHex: hex)
			}
		)
		present(picker, anchorView: anchorView, theme: theme, appearance: appearance)
	}

	func presentSpaceIconPicker(for space: SpaceRecord, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		draftIcon = space.iconName
		let binding = Binding<String>(get: { [weak self] in self?.draftIcon ?? "" }, set: { [weak self] in self?.draftIcon = $0 })
		let picker = SidebarIconPickerPopover(
			selectedIcon: binding,
			showsReset: !space.iconName.isEmpty,
			theme: theme,
			onSelect: { [weak self] symbol in
				self?.dismiss()
				self?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
			},
			onReset: { [weak self] in
				self?.dismiss()
				self?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
			}
		)
		present(picker, anchorView: anchorView, theme: theme, appearance: appearance)
	}

	private func present<V: View>(_ rootView: V, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) {
		guard let parentWindow = anchorView.window else { return }
		dismiss()
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: appearance)
		let styled = rootView
			.background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isDark ? Color(.sRGB, red: 0.14, green: 0.14, blue: 0.16, opacity: 0.98) : Color.white))
			.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75))
		let hosting = NSHostingView(rootView: styled)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		let fitting = hosting.fittingSize
		let cardSize = NSSize(width: max(SidebarIconPickerLayout.popoverWidth, fitting.width.rounded(.up)), height: max(260, fitting.height.rounded(.up)))
		let anchorScreen = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: anchorScreen, parentWindow: parentWindow)
		let raw = NSRect(x: anchorScreen.maxX + 6, y: anchorScreen.midY - cardSize.height * 0.5, width: cardSize.width, height: cardSize.height)
		let clamped = AnchoredPlacementSolver.clampedCardFrame(raw, to: visibleScreen, margin: 8)

		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.keyWithoutMain = true
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.locksFloatingSidebarAutoHide = true
		config.shadowStyle = .evenOddCutout(padding: 24, cornerRadius: 12)
		config.dismissMode = .outsideCardOrEscape
		let nextPresenter = AnchoredPanelPresenter(configuration: config)
		nextPresenter.onDismiss = { [weak self] _ in self?.presenter = nil }
		presenter = nextPresenter
		nextPresenter.present(cardContentView: hosting, cardFrameInScreen: clamped, parentWindow: parentWindow, anchorControlView: anchorView, isDark: isDark)
	}
}
