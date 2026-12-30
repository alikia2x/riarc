import AppKit
import SwiftUI

// MARK: - Space Context Menu & Icon/Theme Picker Controller

final class SpaceBarMenuAndPickerController {
	private(set) var activeContextMenuSpaceID: UUID?
	private(set) var activePickerSpaceID: UUID?

	private var iconPickerPresenter: AnchoredPanelPresenter?
	private var themePickerPresenter: AnchoredPanelPresenter?
	private var themePickerSpaceID: UUID?
	private var suppressThemeCommit = false
	private var pendingDraftTheme: SpaceTheme = .default
	private var pendingDraftIcon: String = ""
	private var spaceMenuCoordinator: SpaceBarContextMenuCoordinator?

	var hasActivePopoverOrMenu: Bool {
		activeContextMenuSpaceID != nil || activePickerSpaceID != nil
	}

	func isHighlighted(spaceID: UUID) -> Bool {
		activeContextMenuSpaceID == spaceID || activePickerSpaceID == spaceID
	}

	func handleActiveSpaceChanged(to activeSpaceID: UUID?, in bar: SpaceBarView) {
		if let openSpaceID = themePickerSpaceID, activeSpaceID != openSpaceID {
			dismissThemePicker(commit: false, in: bar)
		}
	}

	func buildSpaceContextMenu(
		for spaceID: UUID,
		anchorView: SpaceBarSlotView,
		in bar: SpaceBarView
	) -> NSMenu? {
		guard let model = bar.model,
		      let space = model.snapshot.spaces.first(where: { $0.id == spaceID }) else {
			return nil
		}
		SidebarSpaceHoverPillController.shared.hideImmediately()
		activeContextMenuSpaceID = spaceID
		bar.syncSlotViewsAppearance()

		let actions = SidebarSpaceMenuActions(
			onChangeIcon: { [weak self, weak bar, weak anchorView] in
				guard let self, let bar, let anchorView else { return }
				self.presentIconPicker(for: spaceID, anchorView: anchorView, in: bar)
			},
			onRename: { [weak bar] in
				bar?.model?.requestRenameSpace(spaceID)
			},
			onEditTheme: { [weak self, weak bar, weak anchorView] in
				guard let self, let bar, let anchorView else { return }
				self.presentThemePicker(for: spaceID, anchorView: anchorView, in: bar)
			},
			onSelectProfile: { [weak bar] profileID in
				bar?.model?.reassignSpaceProfile(spaceID, to: profileID)
			},
			onNewProfile: { [weak bar] in
				bar?.model?.requestCreateProfile(assigningToSpaceID: spaceID)
			},
			onNewFolder: { [weak bar] in
				bar?.model?.createFolder(title: "New Folder", spaceID: spaceID, parentFolderID: nil)
			},
			onExportIntoSpace: { [weak bar] targetSpaceID in
				bar?.model?.exportSpaceIntoFolder(spaceID, targetSpaceID: targetSpaceID)
			},
			onManageSpaces: { [weak bar] in
				bar?.model?.openLibrary(tab: .spaces)
			},
			onDeleteSpace: { [weak bar] in
				bar?.model?.deleteSpace(spaceID)
			}
		)

		let coordinator = SpaceBarContextMenuCoordinator(
			spaceName: space.name,
			currentProfileID: space.profileID,
			profiles: model.snapshot.profiles,
			exportTargetSpaces: model.sameProfileOtherSpaces(for: spaceID),
			canDeleteSpace: model.snapshot.spaces.count > 1,
			actions: actions,
			onDidClose: { [weak self, weak bar] in
				self?.activeContextMenuSpaceID = nil
				bar?.syncSlotViewsAppearance()
			}
		)
		spaceMenuCoordinator = coordinator
		return coordinator.buildMenu()
	}

	func dismissAllPickers(commitTheme: Bool, in bar: SpaceBarView?) {
		dismissIconPicker(in: bar)
		dismissThemePicker(commit: commitTheme, in: bar)
	}

	// MARK: - Icon Picker Presentation

	private func presentIconPicker(
		for spaceID: UUID,
		anchorView: SpaceBarSlotView,
		in bar: SpaceBarView
	) {
		guard let model = bar.model,
		      let space = model.snapshot.spaces.first(where: { $0.id == spaceID }),
		      let parentWindow = bar.window else {
			return
		}
		dismissAllPickers(commitTheme: false, in: bar)
		SidebarSpaceHoverPillController.shared.hideImmediately()
		activePickerSpaceID = spaceID
		pendingDraftIcon = space.iconName
		bar.syncSlotViewsAppearance()

		let theme = bar.activeTheme
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: bar.effectiveAppearance)
		let iconBinding = Binding<String>(
			get: { [weak self] in self?.pendingDraftIcon ?? space.iconName },
			set: { [weak self] in self?.pendingDraftIcon = $0 }
		)
		let pickerView = SidebarIconPickerPopover(
			selectedIcon: iconBinding,
			showsReset: !space.iconName.isEmpty,
			theme: theme,
			onSelect: { [weak self, weak bar] symbol in
				self?.dismissIconPicker(in: bar)
				bar?.model?.updateSpaceTheme(spaceID, theme: space.theme, iconName: symbol)
			},
			onReset: { [weak self, weak bar] in
				self?.dismissIconPicker(in: bar)
				bar?.model?.updateSpaceTheme(spaceID, theme: space.theme, iconName: "")
			},
			onPreferredSizeChange: { [weak self] newSize in
				self?.iconPickerPresenter?.resizeCard(to: newSize, preservingTopEdge: false)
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
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: anchorInScreen, parentWindow: parentWindow)
		let rawCard = NSRect(
			x: anchorInScreen.midX - cardSize.width * 0.5,
			y: anchorInScreen.maxY + 8,
			width: cardSize.width,
			height: cardSize.height
		)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreen, margin: 8)

		let presenter = AnchoredPanelPresenter(configuration: Self.pickerPanelConfiguration(cornerRadius: 12))
		presenter.onDismiss = { [weak self, weak bar] _ in
			self?.activePickerSpaceID = nil
			self?.iconPickerPresenter = nil
			bar?.syncSlotViewsAppearance()
		}
		iconPickerPresenter = presenter
		presenter.present(
			cardContentView: hosting,
			cardFrameInScreen: clampedCard,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
	}

	private func dismissIconPicker(in bar: SpaceBarView?) {
		iconPickerPresenter?.hide(notify: false)
		iconPickerPresenter = nil
		if themePickerPresenter == nil {
			activePickerSpaceID = nil
		}
		bar?.syncSlotViewsAppearance()
	}

	// MARK: - Theme Picker Presentation

	private func presentThemePicker(
		for spaceID: UUID,
		anchorView: SpaceBarSlotView,
		in bar: SpaceBarView
	) {
		guard let model = bar.model,
		      let space = model.snapshot.spaces.first(where: { $0.id == spaceID }),
		      let parentWindow = bar.window else {
			return
		}
		dismissAllPickers(commitTheme: false, in: bar)
		SidebarSpaceHoverPillController.shared.hideImmediately()
		activePickerSpaceID = spaceID
		themePickerSpaceID = spaceID
		suppressThemeCommit = false
		pendingDraftTheme = space.theme
		bar.syncSlotViewsAppearance()

		let themeBinding = Binding<SpaceTheme>(
			get: { [weak self] in self?.pendingDraftTheme ?? space.theme },
			set: { [weak self] in self?.pendingDraftTheme = $0 }
		)
		let pickerView = SidebarThemePickerPopover(
			theme: themeBinding,
			onLiveChange: { [weak self, weak bar] updated in
				self?.pendingDraftTheme = updated
				if bar?.model?.snapshot.activeSpaceID == spaceID {
					bar?.model?.previewTheme(updated)
				}
			},
			onCommit: { [weak self, weak bar] finalTheme in
				guard let self else { return }
				if self.suppressThemeCommit {
					self.suppressThemeCommit = false
					self.themePickerSpaceID = nil
					bar?.model?.previewTheme(nil)
					return
				}
				guard let targetSpaceID = self.themePickerSpaceID else { return }
				self.themePickerSpaceID = nil
				bar?.model?.updateSpaceTheme(targetSpaceID, theme: finalTheme, iconName: nil)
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
		let sidebarInScreen = bar.superview.map { view in
			parentWindow.convertToScreen(view.convert(view.bounds, to: nil))
		}
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: anchorInScreen, parentWindow: parentWindow)
		let origin = FloatingThemePickerLayout.panelOrigin(
			anchorFrameInScreen: anchorInScreen,
			sidebarFrameInScreen: sidebarInScreen,
			windowFrameInScreen: parentWindow.frame,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		let cardFrame = NSRect(origin: origin, size: panelSize)
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(for: bar.activeTheme, effectiveAppearance: bar.effectiveAppearance)

		let presenter = AnchoredPanelPresenter(configuration: Self.pickerPanelConfiguration(cornerRadius: 16))
		presenter.onDismiss = { [weak self, weak bar] _ in
			guard let self else { return }
			let committedTheme = self.pendingDraftTheme
			let targetSpaceID = self.themePickerSpaceID
			let suppress = self.suppressThemeCommit
			self.themePickerSpaceID = nil
			self.themePickerPresenter = nil
			if self.iconPickerPresenter == nil {
				self.activePickerSpaceID = nil
			}
			self.suppressThemeCommit = false
			bar?.syncSlotViewsAppearance()
			if suppress {
				bar?.model?.previewTheme(nil)
			} else if let targetSpaceID {
				bar?.model?.updateSpaceTheme(targetSpaceID, theme: committedTheme, iconName: nil)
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
	}

	private func dismissThemePicker(commit: Bool, in bar: SpaceBarView?) {
		guard themePickerPresenter != nil else { return }
		let targetSpaceID = themePickerSpaceID
		let committedTheme = pendingDraftTheme
		suppressThemeCommit = !commit
		themePickerSpaceID = nil
		themePickerPresenter?.hide(notify: false)
		themePickerPresenter = nil
		if iconPickerPresenter == nil {
			activePickerSpaceID = nil
		}
		bar?.syncSlotViewsAppearance()
		if commit, let targetSpaceID {
			bar?.model?.updateSpaceTheme(targetSpaceID, theme: committedTheme, iconName: nil)
		} else if !commit {
			bar?.model?.previewTheme(nil)
		}
	}

	private static func pickerPanelConfiguration(cornerRadius: CGFloat) -> AnchoredPanelConfiguration {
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

// MARK: - Native AppKit Space Context Menu Coordinator

private final class SpaceBarContextMenuCoordinator: NSObject, NSMenuDelegate {
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
	let actions: SidebarSpaceMenuActions
	let onDidClose: () -> Void

	init(
		spaceName: String,
		currentProfileID: UUID,
		profiles: [ProfileRecord],
		exportTargetSpaces: [SidebarSpaceItem],
		canDeleteSpace: Bool,
		actions: SidebarSpaceMenuActions,
		onDidClose: @escaping () -> Void
	) {
		self.spaceName = spaceName
		self.currentProfileID = currentProfileID
		self.profiles = profiles
		self.exportTargetSpaces = exportTargetSpaces
		self.canDeleteSpace = canDeleteSpace
		self.actions = actions
		self.onDidClose = onDidClose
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
			let item = NSMenuItem(
				title: profile.name,
				action: #selector(handleSelectProfile(_:)),
				keyEquivalent: ""
			)
			item.target = self
			item.representedObject = profile.id
			item.state = (profile.id == currentProfileID) ? .on : .off
			profileMenu.addItem(item)
		}
		profileMenu.addItem(NSMenuItem.separator())
		let newProfileItem = NSMenuItem(title: "New Profile…", action: #selector(handleNewProfile), keyEquivalent: "")
		newProfileItem.target = self
		profileMenu.addItem(newProfileItem)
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
			for targetSpace in exportTargetSpaces {
				let item = NSMenuItem(
					title: targetSpace.name,
					action: #selector(handleExportIntoSpace(_:)),
					keyEquivalent: ""
				)
				item.target = self
				item.representedObject = targetSpace.id
				item.image = SidebarSpaceMenuIconImage.image(for: targetSpace)
				exportMenu.addItem(item)
			}
			exportParent.submenu = exportMenu
			menu.addItem(exportParent)
		} else {
			let disabledExport = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
			disabledExport.isEnabled = false
			menu.addItem(disabledExport)
		}

		if actions.onManageSpaces != nil {
			menu.addItem(NSMenuItem.separator())
			add("Manage Spaces…", selector: #selector(handleManageSpaces))
		}

		menu.addItem(NSMenuItem.separator())
		add("Delete Space", selector: #selector(handleDeleteSpace), enabled: canDeleteSpace)
		return menu
	}

	func menuDidClose(_ menu: NSMenu) {
		DispatchQueue.main.async { [onDidClose] in
			onDidClose()
		}
	}

	@objc private func handleChangeIcon() { actions.onChangeIcon() }
	@objc private func handleRename() { actions.onRename() }
	@objc private func handleEditTheme() { actions.onEditTheme() }
	@objc private func handleSelectProfile(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID {
			actions.onSelectProfile(id)
		}
	}
	@objc private func handleNewProfile() { actions.onNewProfile() }
	@objc private func handleNewFolder() { actions.onNewFolder() }
	@objc private func handleExportIntoSpace(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID {
			actions.onExportIntoSpace(id)
		}
	}
	@objc private func handleManageSpaces() { actions.onManageSpaces?() }
	@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
}
