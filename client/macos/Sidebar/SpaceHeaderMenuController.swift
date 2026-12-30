import AppKit
import SwiftUI

// MARK: - Space Header Context Menu & Icon/Theme Picker Controller

final class SpaceHeaderMenuController {
	private(set) var isMenuOpen: Bool = false
	private var menuCoordinator: SpaceHeaderContextMenuCoordinator?
	private var iconPickerPresenter: AnchoredPanelPresenter?
	private var themePickerPresenter: AnchoredPanelPresenter?
	private var themePickerSpaceID: UUID?
	private var suppressThemeCommit = false
	private var pendingDraftIcon: String = ""
	private var pendingDraftTheme: SpaceTheme = .default

	var onStateChanged: (() -> Void)?
	var onRequestRename: (() -> Void)?

	var isAnyPickerOpen: Bool {
		iconPickerPresenter != nil || themePickerPresenter != nil
	}

	func buildSpaceMenu(
		for space: SpaceRecord,
		anchorView: NSView,
		in headerView: SpaceHeaderView
	) -> NSMenu? {
		guard let model = headerView.model else { return nil }
		let actions = SidebarSpaceMenuActions(
			onChangeIcon: { [weak self, weak anchorView, weak headerView] in
				guard let self, let anchorView, let headerView else { return }
				self.presentIconPicker(for: space, anchorView: anchorView, in: headerView)
			},
			onRename: { [weak self] in
				self?.onRequestRename?()
			},
			onEditTheme: { [weak self, weak anchorView, weak headerView] in
				guard let self, let anchorView, let headerView else { return }
				self.presentThemePicker(for: space, anchorView: anchorView, in: headerView)
			},
			onSelectProfile: { [weak model] profileID in
				model?.reassignSpaceProfile(space.id, to: profileID)
			},
			onNewProfile: { [weak model] in
				model?.requestCreateProfile(assigningToSpaceID: space.id)
			},
			onNewFolder: { [weak model] in
				model?.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
			},
			onExportIntoSpace: { [weak model] targetSpaceID in
				model?.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
			},
			onManageSpaces: { [weak model] in
				model?.openLibrary(tab: .spaces)
			},
			onToggleSpaceHeaderHidden: { [weak model] in
				model?.toggleSpaceHeaderHidden(space.id)
			},
			onDeleteSpace: { [weak model] in
				model?.deleteSpace(space.id)
			}
		)

		let coordinator = SpaceHeaderContextMenuCoordinator(
			spaceName: space.name,
			currentProfileID: space.profileID,
			profiles: model.snapshot.profiles,
			exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
			canDeleteSpace: model.snapshot.spaces.count > 1,
			isSpaceHeaderHidden: model.isSpaceHeaderHidden(space.id),
			actions: actions,
			onOpenChanged: { [weak self] open in
				self?.isMenuOpen = open
				self?.onStateChanged?()
			}
		)
		menuCoordinator = coordinator
		return coordinator.buildMenu()
	}

	func presentIconPicker(for space: SpaceRecord, anchorView: NSView, in headerView: SpaceHeaderView) {
		guard let parentWindow = headerView.window else { return }
		dismissAllPickers(commitTheme: false, in: headerView)
		pendingDraftIcon = space.iconName

		let theme = headerView.activeTheme
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: headerView.effectiveAppearance
		)
		let iconBinding = Binding<String>(
			get: { [weak self] in self?.pendingDraftIcon ?? space.iconName },
			set: { [weak self] in self?.pendingDraftIcon = $0 }
		)
		let pickerView = SidebarIconPickerPopover(
			selectedIcon: iconBinding,
			showsReset: !space.iconName.isEmpty,
			theme: theme,
			onSelect: { [weak self, weak headerView] symbol in
				self?.dismissIconPicker()
				headerView?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
			},
			onReset: { [weak self, weak headerView] in
				self?.dismissIconPicker()
				headerView?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
			},
			onPreferredSizeChange: { [weak self] newSize in
				self?.iconPickerPresenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(isDark ? Color(.sRGB, red: 0.14, green: 0.14, blue: 0.16, opacity: 0.98) : Color.white)
		)
		.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75)
		)

		let hosting = NSHostingView(rootView: pickerView)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		let fitting = hosting.fittingSize
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: space.iconName)
		let preferredSize = SidebarIconPickerLayout.preferredSize(for: initialTab, hasFolderTint: false)
		let cardSize = NSSize(
			width: max(preferredSize.width, fitting.width.rounded(.up)),
			height: max(preferredSize.height, fitting.height.rounded(.up))
		)
		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: anchorInScreen,
			parentWindow: parentWindow
		)
		let rawCard = NSRect(
			x: anchorInScreen.maxX + 8,
			y: anchorInScreen.midY - cardSize.height * 0.5,
			width: cardSize.width,
			height: cardSize.height
		)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreen, margin: 8)

		let presenter = AnchoredPanelPresenter(configuration: Self.pickerConfiguration(cornerRadius: 12))
		presenter.onDismiss = { [weak self] _ in
			self?.iconPickerPresenter = nil
			self?.onStateChanged?()
		}
		iconPickerPresenter = presenter
		presenter.present(
			cardContentView: hosting,
			cardFrameInScreen: clampedCard,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
		onStateChanged?()
	}

	func presentThemePicker(for space: SpaceRecord, anchorView: NSView, in headerView: SpaceHeaderView) {
		guard let parentWindow = headerView.window else { return }
		dismissAllPickers(commitTheme: false, in: headerView)
		themePickerSpaceID = space.id
		suppressThemeCommit = false
		pendingDraftTheme = space.theme

		let themeBinding = Binding<SpaceTheme>(
			get: { [weak self] in self?.pendingDraftTheme ?? space.theme },
			set: { [weak self] in self?.pendingDraftTheme = $0 }
		)
		let pickerView = SidebarThemePickerPopover(
			theme: themeBinding,
			onLiveChange: { [weak self, weak headerView] updated in
				self?.pendingDraftTheme = updated
				headerView?.model?.previewTheme(updated)
			},
			onCommit: { [weak self, weak headerView] finalTheme in
				guard let self else { return }
				if self.suppressThemeCommit {
					self.suppressThemeCommit = false
					self.themePickerSpaceID = nil
					headerView?.model?.previewTheme(nil)
					return
				}
				guard let targetID = self.themePickerSpaceID else { return }
				self.themePickerSpaceID = nil
				headerView?.model?.updateSpaceTheme(targetID, theme: finalTheme, iconName: nil)
			}
		)

		let hosting = NSHostingView(rootView: pickerView)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		let fitting = hosting.fittingSize
		let panelSize = CGSize(
			width: max(SidebarThemePickerPopover.panelWidth, fitting.width),
			height: max(396, fitting.height)
		)
		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: anchorInScreen,
			parentWindow: parentWindow
		)
		let origin = FloatingThemePickerLayout.panelOrigin(
			anchorFrameInScreen: anchorInScreen,
			sidebarFrameInScreen: nil,
			windowFrameInScreen: parentWindow.frame,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		let cardFrame = NSRect(origin: origin, size: panelSize)
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: headerView.activeTheme,
			effectiveAppearance: headerView.effectiveAppearance
		)

		let presenter = AnchoredPanelPresenter(configuration: Self.pickerConfiguration(cornerRadius: 16))
		presenter.onDismiss = { [weak self, weak headerView] _ in
			guard let self else { return }
			let committed = self.pendingDraftTheme
			let targetID = self.themePickerSpaceID
			let suppress = self.suppressThemeCommit
			self.themePickerSpaceID = nil
			self.themePickerPresenter = nil
			self.suppressThemeCommit = false
			self.onStateChanged?()
			if suppress {
				headerView?.model?.previewTheme(nil)
			} else if let targetID {
				headerView?.model?.updateSpaceTheme(targetID, theme: committed, iconName: nil)
			}
		}
		themePickerPresenter = presenter
		presenter.present(
			cardContentView: hosting,
			cardFrameInScreen: cardFrame,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
		onStateChanged?()
	}

	func dismissAllPickers(commitTheme: Bool, in headerView: SpaceHeaderView?) {
		dismissIconPicker()
		if themePickerPresenter != nil {
			let targetID = themePickerSpaceID
			let committed = pendingDraftTheme
			suppressThemeCommit = !commitTheme
			themePickerSpaceID = nil
			themePickerPresenter?.hide(notify: false)
			themePickerPresenter = nil
			if commitTheme, let targetID {
				headerView?.model?.updateSpaceTheme(targetID, theme: committed, iconName: nil)
			} else if !commitTheme {
				headerView?.model?.scheduleDeferredThemePreviewClear()
			}
		}
		onStateChanged?()
	}

	private func dismissIconPicker() {
		iconPickerPresenter?.hide(notify: false)
		iconPickerPresenter = nil
		onStateChanged?()
	}

	private static func pickerConfiguration(cornerRadius: CGFloat) -> AnchoredPanelConfiguration {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.keyWithoutMain = true
		config.dismissOnParentResignKey = false
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.locksFloatingSidebarAutoHide = true
		config.shadowStyle = .evenOddCutout(padding: 24, cornerRadius: cornerRadius)
		config.dismissMode = .outsideCardClickOnly
		return config
	}
}

// MARK: - Space Header Native Context Menu Coordinator

private final class SpaceHeaderContextMenuCoordinator: NSObject, NSMenuDelegate {
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
	let isSpaceHeaderHidden: Bool
	let actions: SidebarSpaceMenuActions
	let onOpenChanged: (Bool) -> Void

	init(
		spaceName: String,
		currentProfileID: UUID,
		profiles: [ProfileRecord],
		exportTargetSpaces: [SidebarSpaceItem],
		canDeleteSpace: Bool,
		isSpaceHeaderHidden: Bool,
		actions: SidebarSpaceMenuActions,
		onOpenChanged: @escaping (Bool) -> Void
	) {
		self.spaceName = spaceName
		self.currentProfileID = currentProfileID
		self.profiles = profiles
		self.exportTargetSpaces = exportTargetSpaces
		self.canDeleteSpace = canDeleteSpace
		self.isSpaceHeaderHidden = isSpaceHeaderHidden
		self.actions = actions
		self.onOpenChanged = onOpenChanged
	}

	func buildMenu() -> NSMenu {
		let menu = NSMenu(title: "Space Options")
		menu.autoenablesItems = false
		menu.delegate = self

		func add(_ title: String, selector: Selector, enabled: Bool = true, represented: Any? = nil) {
			let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
			item.target = self
			item.isEnabled = enabled
			item.representedObject = represented
			menu.addItem(item)
		}

		add("Change Space Icon…", selector: #selector(handleChangeIcon))
		add("Rename Space…", selector: #selector(handleRename))
		add("Edit Theme Color…", selector: #selector(handleEditTheme))

		let profileParent = NSMenuItem(title: "Set Profile", action: nil, keyEquivalent: "")
		let profileMenu = NSMenu(title: "Set Profile")
		profileMenu.autoenablesItems = false
		for profile in profiles {
			let item = NSMenuItem(title: profile.name, action: #selector(handleSelectProfile(_:)), keyEquivalent: "")
			item.target = self
			item.representedObject = profile.id
			item.state = (profile.id == currentProfileID) ? .on : .off
			profileMenu.addItem(item)
		}
		profileMenu.addItem(NSMenuItem.separator())
		let newProfile = NSMenuItem(title: "New Profile…", action: #selector(handleNewProfile), keyEquivalent: "")
		newProfile.target = self
		profileMenu.addItem(newProfile)
		profileParent.submenu = profileMenu
		menu.addItem(profileParent)

		menu.addItem(NSMenuItem.separator())
		add("New Folder", selector: #selector(handleNewFolder))

		menu.addItem(NSMenuItem.separator())
		let exportTitle = "Export “\(spaceName)” into Folder"
		if !exportTargetSpaces.isEmpty {
			let exportParent = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
			let exportMenu = NSMenu(title: "Export")
			exportMenu.autoenablesItems = false
			for target in exportTargetSpaces {
				let item = NSMenuItem(title: target.name, action: #selector(handleExport(_:)), keyEquivalent: "")
				item.target = self
				item.representedObject = target.id
				item.image = SidebarSpaceMenuIconImage.image(for: target)
				exportMenu.addItem(item)
			}
			exportParent.submenu = exportMenu
			menu.addItem(exportParent)
		} else {
			let disabled = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
			disabled.isEnabled = false
			menu.addItem(disabled)
		}

		if actions.onToggleSpaceHeaderHidden != nil {
			add(isSpaceHeaderHidden ? "Show Space Header" : "Hide Space Header", selector: #selector(handleToggleHeaderHidden))
		}
		if actions.onManageSpaces != nil {
			menu.addItem(NSMenuItem.separator())
			add("Manage Spaces…", selector: #selector(handleManageSpaces))
		}
		menu.addItem(NSMenuItem.separator())
		add("Delete Space", selector: #selector(handleDeleteSpace), enabled: canDeleteSpace)
		return menu
	}

	func menuWillOpen(_ menu: NSMenu) { onOpenChanged(true) }
	func menuDidClose(_ menu: NSMenu) {
		DispatchQueue.main.async { [onOpenChanged] in onOpenChanged(false) }
	}

	@objc private func handleChangeIcon() { actions.onChangeIcon() }
	@objc private func handleRename() { actions.onRename() }
	@objc private func handleEditTheme() { actions.onEditTheme() }
	@objc private func handleSelectProfile(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID { actions.onSelectProfile(id) }
	}
	@objc private func handleNewProfile() { actions.onNewProfile() }
	@objc private func handleNewFolder() { actions.onNewFolder() }
	@objc private func handleExport(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID { actions.onExportIntoSpace(id) }
	}
	@objc private func handleToggleHeaderHidden() { actions.onToggleSpaceHeaderHidden?() }
	@objc private func handleManageSpaces() { actions.onManageSpaces?() }
	@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
}
