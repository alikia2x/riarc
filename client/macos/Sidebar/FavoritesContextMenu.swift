import AppKit
import SwiftUI

// MARK: - Favorite Context Menu, Rename Popover & Icon Picker Controller

final class FavoritesMenuAndPopoverController {
	private var menuCoordinator: FavoriteTileContextMenuCoordinator?
	private var renamePresenter: AnchoredPanelPresenter?
	private var iconPickerPresenter: AnchoredPanelPresenter?
	private var pendingDraftIcon: String = ""

	var hasOpenPopover: Bool {
		renamePresenter != nil || iconPickerPresenter != nil
	}

	func dismissAllPopovers() {
		renamePresenter?.hide(notify: false)
		renamePresenter = nil
		iconPickerPresenter?.hide(notify: false)
		iconPickerPresenter = nil
	}

	func buildContextMenu(
		for item: SidebarFavoriteItem,
		anchorView: FavoriteTileCellView,
		in collectionView: FavoritesCollectionView
	) -> NSMenu? {
		guard let model = collectionView.model else { return nil }
		let coordinator = FavoriteTileContextMenuCoordinator(
			item: item,
			model: model,
			onChangeIcon: { [weak self, weak anchorView, weak collectionView] in
				DispatchQueue.main.async {
					guard let self, let anchorView, let collectionView else { return }
					self.presentIconPicker(for: item, anchorView: anchorView, in: collectionView)
				}
			},
			onRename: { [weak self, weak anchorView, weak collectionView] in
				DispatchQueue.main.async {
					guard let self, let anchorView, let collectionView else { return }
					self.presentRenamePopover(for: item, anchorView: anchorView, in: collectionView)
				}
			},
			onEditPinnedURL: { [weak model] in
				model?.requestEditPinnedURL(item.id)
			}
		)
		menuCoordinator = coordinator
		return coordinator.buildMenu()
	}

	private func presentRenamePopover(
		for item: SidebarFavoriteItem,
		anchorView: FavoriteTileCellView,
		in collectionView: FavoritesCollectionView
	) {
		guard let parentWindow = collectionView.window else { return }
		dismissAllPopovers()

		let theme = collectionView.activeTheme
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: collectionView.effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)

		let cardView = FavoriteRenamePopoverCardView(
			initialTitle: item.title,
			colors: colors,
			theme: theme,
			onCancel: { [weak self] in
				self?.dismissAllPopovers()
			},
			onSave: { [weak self, weak collectionView] newTitle in
				self?.dismissAllPopovers()
				let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
				collectionView?.model?.renameItem(item.id, customTitle: trimmed.isEmpty ? nil : trimmed)
			}
		)
		let cardSize = NSSize(width: 224, height: 96)
		let anchorInScreen = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(forAnchorRect: anchorInScreen, parentWindow: parentWindow)
		let rawCard = NSRect(x: anchorInScreen.midX - cardSize.width * 0.5, y: anchorInScreen.minY - cardSize.height - 6, width: cardSize.width, height: cardSize.height)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreen, margin: 8)

		let presenter = AnchoredPanelPresenter(configuration: Self.popoverConfiguration(cornerRadius: 12))
		presenter.onDismiss = { [weak self] _ in
			self?.renamePresenter = nil
		}
		renamePresenter = presenter
		presenter.present(
			cardContentView: cardView,
			cardFrameInScreen: clampedCard,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
		cardView.focusField()
	}

	private func presentIconPicker(
		for item: SidebarFavoriteItem,
		anchorView: FavoriteTileCellView,
		in collectionView: FavoritesCollectionView
	) {
		guard let parentWindow = collectionView.window else { return }
		dismissAllPopovers()
		pendingDraftIcon = item.iconName ?? ""

		let theme = collectionView.activeTheme
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: collectionView.effectiveAppearance
		)
		let iconBinding = Binding<String>(
			get: { [weak self] in self?.pendingDraftIcon ?? (item.iconName ?? "") },
			set: { [weak self] in self?.pendingDraftIcon = $0 }
		)
		let pickerView = SidebarIconPickerPopover(
			selectedIcon: iconBinding,
			showsReset: !(item.iconName?.isEmpty ?? true),
			theme: theme,
			isDarkSurfaceOverride: isDark,
			onSelect: { [weak self, weak collectionView] symbol in
				self?.dismissAllPopovers()
				collectionView?.model?.updateItemIcon(item.id, iconName: symbol)
			},
			onReset: { [weak self, weak collectionView] in
				self?.dismissAllPopovers()
				collectionView?.model?.updateItemIcon(item.id, iconName: nil)
			},
			onPreferredSizeChange: { [weak self] newSize in
				self?.iconPickerPresenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		.preferredColorScheme(isDark ? .dark : .light)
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
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: item.iconName ?? "")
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
			x: anchorInScreen.midX - cardSize.width * 0.5,
			y: anchorInScreen.minY - cardSize.height - 6,
			width: cardSize.width,
			height: cardSize.height
		)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreen, margin: 8)

		let presenter = AnchoredPanelPresenter(configuration: Self.popoverConfiguration(cornerRadius: 12))
		presenter.onDismiss = { [weak self] _ in
			self?.iconPickerPresenter = nil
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

	private static func popoverConfiguration(cornerRadius: CGFloat) -> AnchoredPanelConfiguration {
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

// MARK: - Pure-AppKit Rename Favorite Popover Card (Cancel / Save)

private final class FavoriteRenamePopoverCardView: NSView, NSTextFieldDelegate {
	private let titleLabel = NSTextField(labelWithString: "Rename Favorite")
	private let textField = OmnibarNSTextField(frame: .zero)
	private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
	private let saveButton = NSButton(title: "Save", target: nil, action: nil)
	private let colors: BrowserColors
	private let theme: SpaceTheme
	private let onCancel: () -> Void
	private let onSave: (String) -> Void
	private var didFinish = false

	override var isFlipped: Bool { true }

	init(
		initialTitle: String,
		colors: BrowserColors,
		theme: SpaceTheme,
		onCancel: @escaping () -> Void,
		onSave: @escaping (String) -> Void
	) {
		self.colors = colors
		self.theme = theme
		self.onCancel = onCancel
		self.onSave = onSave
		super.init(frame: NSRect(x: 0, y: 0, width: 224, height: 96))
		wantsLayer = true
		layer?.cornerRadius = 12
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = true
		layer?.backgroundColor = (colors.isDark
			? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 0.98)
			: NSColor.white).cgColor
		layer?.borderWidth = 0.75
		layer?.borderColor = (colors.isDark
			? NSColor(white: 1.0, alpha: 0.12)
			: NSColor(white: 0.0, alpha: 0.10)).cgColor

		titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
		titleLabel.textColor = colors.text
		addSubview(titleLabel)

		OmnibarFieldEditor.configureTextField(
			textField,
			bordered: true,
			font: .systemFont(ofSize: 13),
			textColor: colors.text,
			placeholder: "Title"
		)
		textField.stringValue = initialTitle
		textField.delegate = self
		addSubview(textField)

		cancelButton.bezelStyle = .rounded
		cancelButton.target = self
		cancelButton.action = #selector(handleCancel)
		cancelButton.keyEquivalent = "\u{1B}"
		addSubview(cancelButton)

		saveButton.bezelStyle = .rounded
		saveButton.target = self
		saveButton.action = #selector(handleSave)
		saveButton.keyEquivalent = "\r"
		addSubview(saveButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		titleLabel.frame = NSRect(x: 12, y: 10, width: bounds.width - 24, height: 16)
		textField.frame = NSRect(x: 12, y: 32, width: bounds.width - 24, height: 22)
		let saveSize = NSSize(width: 60, height: 24)
		let cancelSize = NSSize(width: 68, height: 24)
		let btnY = bounds.height - 34
		saveButton.frame = NSRect(x: bounds.width - 12 - saveSize.width, y: btnY, width: saveSize.width, height: saveSize.height)
		cancelButton.frame = NSRect(x: saveButton.frame.minX - 8 - cancelSize.width, y: btnY, width: cancelSize.width, height: cancelSize.height)
	}

	func focusField() {
		_ = OmnibarFieldEditor.focus(
			textField,
			textColor: colors.text,
			selectionFillColor: colors.commandSelectionColor(for: theme),
			selectionTextColor: colors.commandSelectionTextColor(for: theme),
			selectAll: true,
			onlySelectIfFocusing: false
		)
	}

	@objc private func handleCancel() {
		guard !didFinish else { return }
		didFinish = true
		onCancel()
	}

	@objc private func handleSave() {
		guard !didFinish else { return }
		didFinish = true
		onSave(textField.stringValue)
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		if textView.hasMarkedText() { return false }
		if commandSelector == #selector(NSResponder.insertNewline(_:)) {
			handleSave()
			return true
		}
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
			handleCancel()
			return true
		}
		return false
	}
}

// MARK: - Native AppKit Favorite Context Menu Coordinator

private final class FavoriteTileContextMenuCoordinator: NSObject {
	let item: SidebarFavoriteItem
	weak var model: SidebarViewModel?
	let onChangeIcon: () -> Void
	let onRename: () -> Void
	let onEditPinnedURL: () -> Void

	init(
		item: SidebarFavoriteItem,
		model: SidebarViewModel,
		onChangeIcon: @escaping () -> Void,
		onRename: @escaping () -> Void,
		onEditPinnedURL: @escaping () -> Void
	) {
		self.item = item
		self.model = model
		self.onChangeIcon = onChangeIcon
		self.onRename = onRename
		self.onEditPinnedURL = onEditPinnedURL
	}

	func buildMenu() -> NSMenu {
		let menu = NSMenu(title: "Favorite Options")
		menu.autoenablesItems = false
		let isBlankURL = SidebarHeaderView.isBlankOrEmptyURL(item.urlString)
		let canMute = item.isLive && (item.isAudible || item.isMuted)
		let currentProfileID = model?.snapshot.activeProfile?.id ?? model?.snapshot.activeSpace?.profileID

		func add(_ title: String, selector: Selector, enabled: Bool = true, represented: Any? = nil) {
			let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: "")
			menuItem.target = self
			menuItem.isEnabled = enabled
			menuItem.representedObject = represented
			menu.addItem(menuItem)
		}

		if item.isAwayFromAnchor {
			add("Back to Pinned URL", selector: #selector(handleResetToAnchor))
			menu.addItem(NSMenuItem.separator())
		}
		add("Copy Link", selector: #selector(handleCopyLink), enabled: !isBlankURL)
		add("Copy URL as Markdown", selector: #selector(handleCopyMarkdown), enabled: !isBlankURL)
		if !isBlankURL, let url = URL(string: item.urlString) {
			let shareItem = NSSharingServicePicker(items: [url]).standardShareMenuItem
			shareItem.title = "Share"
			menu.addItem(shareItem)
		}
		menu.addItem(NSMenuItem.separator())
		add("Change Icon…", selector: #selector(handleChangeIcon))
		add("Rename…", selector: #selector(handleRename))
		add(item.isMuted ? "Unmute" : "Mute", selector: #selector(handleToggleMute), enabled: canMute)

		let editPinnedParent = NSMenuItem(title: "Edit Pinned Page", action: nil, keyEquivalent: "")
		let editPinnedMenu = NSMenu(title: "Edit Pinned Page")
		editPinnedMenu.autoenablesItems = false
		if item.isAwayFromAnchor {
			let replaceItem = NSMenuItem(title: "Replace with Current URL", action: #selector(handleReplaceAnchor), keyEquivalent: "")
			replaceItem.target = self
			editPinnedMenu.addItem(replaceItem)
		}
		let editURLItem = NSMenuItem(title: "Edit URL…", action: #selector(handleEditPinnedURL), keyEquivalent: "")
		editURLItem.target = self
		editPinnedMenu.addItem(editURLItem)
		editPinnedParent.submenu = editPinnedMenu
		menu.addItem(editPinnedParent)

		menu.addItem(NSMenuItem.separator())
		add("Duplicate", selector: #selector(handleDuplicate))

		let moveParent = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
		let moveMenu = NSMenu(title: "Move to")
		let profileParent = NSMenuItem(title: "Profile", action: nil, keyEquivalent: "")
		let profileMenu = NSMenu(title: "Profile")
		profileMenu.autoenablesItems = false
		for profile in model?.snapshot.profiles ?? [] {
			let entry = NSMenuItem(title: profile.name, action: #selector(handleMoveToProfile(_:)), keyEquivalent: "")
			entry.target = self
			entry.representedObject = profile.id
			entry.state = (profile.id == currentProfileID) ? .on : .off
			profileMenu.addItem(entry)
		}
		profileParent.submenu = profileMenu
		moveMenu.addItem(profileParent)
		moveParent.submenu = moveMenu
		menu.addItem(moveParent)

		menu.addItem(NSMenuItem.separator())
		if item.isLive && !item.isSleeping {
			add("Sleep Tab", selector: #selector(handleSleep))
		}
		if item.isLive {
			add("Close Tab", selector: #selector(handleClose))
		}
		add("Remove Favorite", selector: #selector(handleRemove))
		return menu
	}

	@objc private func handleResetToAnchor() { model?.resetToAnchor(item.id) }
	@objc private func handleCopyLink() { model?.copyItemLink(item.id) }
	@objc private func handleCopyMarkdown() { model?.copyItemLinkAsMarkdown(item.id) }
	@objc private func handleChangeIcon() { onChangeIcon() }
	@objc private func handleRename() { onRename() }
	@objc private func handleToggleMute() { model?.toggleMute(item.id) }
	@objc private func handleReplaceAnchor() { model?.replaceAnchorURL(item.id) }
	@objc private func handleEditPinnedURL() { onEditPinnedURL() }
	@objc private func handleDuplicate() { model?.duplicateItem(item.id) }
	@objc private func handleMoveToProfile(_ sender: NSMenuItem) {
		guard let targetProfileID = sender.representedObject as? UUID else { return }
		let current = model?.snapshot.activeProfile?.id ?? model?.snapshot.activeSpace?.profileID
		if targetProfileID != current {
			model?.moveFavorite(item.id, toProfile: targetProfileID)
		}
	}
	@objc private func handleSleep() { model?.sleepItem(item.id) }
	@objc private func handleClose() { model?.closeItem(id: item.id) }
	@objc private func handleRemove() { model?.removeFavoriteItem(item.id) }
}
