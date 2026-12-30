import AppKit
import SwiftUI

// MARK: - Pure-AppKit Context Menu & Anchored Icon Picker Controller for SidebarOutlineView

final class SidebarOutlineMenuController: NSObject, NSMenuDelegate {
	weak var model: SidebarViewModel? {
		didSet { iconPicker.model = model }
	}
	var onHighlightChanged: ((SidebarHighlightTarget?) -> Void)?
	var onRequestInlineRename: ((UUID) -> Void)?
	var onMenuDidClose: (() -> Void)?

	private var activeActions: [() -> Void] = []
	private let iconPicker = SidebarOutlineIconPickerPresenter()
	private var isMenuOpen = false

	deinit {
		if isMenuOpen {
			model?.setContextMenuOpen(false)
		}
		dismissPopovers()
	}

	func dismissPopovers() { iconPicker.dismiss() }

	func menuDidClose(_ menu: NSMenu) {
		isMenuOpen = false
		model?.setContextMenuOpen(false)
		onHighlightChanged?(nil)
		DispatchQueue.main.async { [weak self] in
			self?.onMenuDidClose?()
		}
	}

	// MARK: - Entry Points

	func buildTabMenu(node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) -> NSMenu? {
		guard let model else { return nil }
		activeActions.removeAll()
		let menu = NSMenu(title: "Tab Options"); menu.autoenablesItems = false; menu.delegate = self
		appendTabMenuItems(to: menu, node: node, model: model, splitGroupID: nil, splitPaneCount: 1, anchorView: anchorView, theme: theme, appearance: appearance)
		isMenuOpen = true
		model.setContextMenuOpen(true)
		onHighlightChanged?(.item(node.id))
		return menu
	}

	func buildSplitMenu(
		groupID: UUID,
		groupNodes: [SidebarTreeNode],
		clickedNode: SidebarTreeNode,
		anchorView: NSView,
		anchorViewForPane: ((UUID) -> NSView?)? = nil,
		theme: SpaceTheme,
		appearance: NSAppearance
	) -> NSMenu? {
		guard let model else { return nil }
		activeActions.removeAll()
		let menu = NSMenu(title: "Split Options"); menu.autoenablesItems = false; menu.delegate = self

		let shareURLs = SidebarSplitShareHelper.shareableURLs(for: groupNodes)
		addItem("Share Split View…", to: menu, enabled: !shareURLs.isEmpty) {
			SidebarSplitShareHelper.presentSharePicker(for: shareURLs)
		}
		menu.addItem(.separator())
		addItem("Separate All Tabs", to: menu) { [weak model] in model?.unsplitGroup(groupID) }
		addItem("Add Tab…", to: menu, enabled: groupNodes.count < SplitGroupRecord.maxPaneCount) { [weak model] in
			model?.selectItem(id: clickedNode.id)
			model?.perform(.newSplit)
		}
		let orientTitle = SidebarSplitGroupContextMenuContent.orientationMenuTitle(for: model.splitOrientation(for: groupID))
		addItem(orientTitle, to: menu) { [weak model] in model?.toggleSplitOrientation(groupID) }
		menu.addItem(.separator())

		let header = NSMenuItem(title: "Tab Options", action: nil, keyEquivalent: "")
		header.isEnabled = false
		menu.addItem(header)

		for pane in groupNodes {
			let paneItem = NSMenuItem(title: pane.title.isEmpty ? "New Tab" : pane.title, action: nil, keyEquivalent: "")
			paneItem.image = SidebarTabMenuIconImage.image(for: pane)
			let sub = NSMenu(title: pane.title)
			sub.autoenablesItems = false
			let paneAnchor = anchorViewForPane?(pane.id) ?? anchorView
			appendSplitPaneSubmenuItems(to: sub, pane: pane, model: model, anchorView: paneAnchor, theme: theme, appearance: appearance)
			paneItem.submenu = sub
			menu.addItem(paneItem)
		}

		menu.addItem(.separator())
		addItem("Change Icon…", to: menu) { [weak self, weak anchorView] in
			DispatchQueue.main.async {
				guard let self, let anchorView else { return }
				self.iconPicker.presentTabIconPicker(for: clickedNode, anchorView: anchorView, theme: theme, appearance: appearance)
			}
		}
		addItem("Rename…", to: menu) { [weak self] in
			DispatchQueue.main.async {
				self?.onRequestInlineRename?(clickedNode.id)
			}
		}
		menu.addItem(.separator())
		addItem("Duplicate", to: menu) { [weak model] in model?.duplicateItem(clickedNode.id) }
		menu.addItem(buildTabMoveToSubmenu(node: clickedNode, model: model))
		menu.addItem(.separator())

		if clickedNode.isLive && !clickedNode.isSleeping {
			addItem("Sleep Tab", to: menu) { [weak model] in model?.sleepItem(clickedNode.id) }
		}
		if clickedNode.section == .pinned {
			if clickedNode.isLive {
				addItem("Close Tab", to: menu) { [weak model] in model?.closeItem(id: clickedNode.id) }
			}
			addItem("Remove Pin", to: menu) { [weak model] in model?.removePinnedItem(clickedNode.id) }
		} else {
			let trailingID = groupNodes.last?.id ?? clickedNode.id
			let leadingID = groupNodes.first?.id ?? clickedNode.id
			addItem("Archive Tab", to: menu) { [weak model] in model?.closeItem(id: clickedNode.id) }
			addItem("Archive Other Tabs", to: menu, enabled: model.hasOtherTodayTabs(clickedNode.id)) { [weak model] in model?.archiveOtherTabs(clickedNode.id) }
			addItem("Archive Tabs Above", to: menu, enabled: model.hasTodayTabsAbove(leadingID)) { [weak model] in model?.archiveTabsAbove(leadingID) }
			addItem("Archive Tabs Below", to: menu, enabled: model.hasTodayTabsBelow(trailingID)) { [weak model] in model?.archiveTabsBelow(trailingID) }
		}

		isMenuOpen = true
		model.setContextMenuOpen(true)
		onHighlightChanged?(.splitSlot(groupID: groupID, itemID: clickedNode.id))
		return menu
	}

	func buildFolderMenu(node: SidebarTreeNode, anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) -> NSMenu? {
		guard let model else { return nil }
		activeActions.removeAll()
		let menu = NSMenu(title: "Folder Options"); menu.autoenablesItems = false; menu.delegate = self

		let displayTitle = node.title.isEmpty ? "Folder" : node.title
		let isPinnedFolder = node.section == .pinned

		addItem("New Tab", to: menu) { [weak model] in model?.newTabInFolder(node.id) }
		if isPinnedFolder {
			addItem("New Nested Folder…", to: menu) { [weak model] in model?.createNestedFolderAndRename(parentFolderID: node.id) }
			addItem("Turn “\(displayTitle)” into Space", to: menu) { [weak model] in model?.turnFolderIntoSpace(node.id) }
		}
		let hasLinks = model.folderHasLinks(node.id)
		addItem("Copy All Links", to: menu, enabled: hasLinks) { [weak model] in model?.copyFolderLinks(node.id) }
		addItem("Copy All Links as Markdown", to: menu, enabled: hasLinks) { [weak model] in model?.copyFolderLinksAsMarkdown(node.id) }
		menu.addItem(.separator())

		addItem("Change Icon…", to: menu) { [weak self, weak anchorView] in
			DispatchQueue.main.async {
				guard let self, let anchorView else { return }
				self.model?.dismissFolderPreview()
				self.iconPicker.presentFolderIconPicker(for: node, anchorView: anchorView, theme: theme, appearance: appearance)
			}
		}
		addItem("Rename…", to: menu) { [weak self] in
			DispatchQueue.main.async {
				self?.model?.dismissFolderPreview()
				self?.onRequestInlineRename?(node.id)
			}
		}

		if isPinnedFolder {
			menu.addItem(.separator())
			addItem("Duplicate", to: menu) { [weak model] in model?.duplicateItem(node.id) }
			menu.addItem(buildFolderMoveToSubmenu(node: node, model: model))
		}
		menu.addItem(.separator())
		addItem("Delete", to: menu) { [weak model] in
			model?.dismissFolderPreview()
			model?.deleteFolder(node.id)
		}

		isMenuOpen = true
		model.setContextMenuOpen(true)
		onHighlightChanged?(.item(node.id))
		return menu
	}

	func buildEmptySpaceMenu(anchorView: NSView, theme: SpaceTheme, appearance: NSAppearance) -> NSMenu? {
		guard let model, let space = model.snapshot.activeSpace else { return nil }
		activeActions.removeAll()
		let menu = NSMenu(title: "Space Options")
		menu.autoenablesItems = false
		menu.delegate = self

		addItem("Change Space Icon…", to: menu) { [weak self, weak anchorView] in
			DispatchQueue.main.async {
				guard let self, let anchorView else { return }
				self.iconPicker.presentSpaceIconPicker(for: space, anchorView: anchorView, theme: theme, appearance: appearance)
			}
		}
		addItem("Rename Space…", to: menu) { [weak model] in
			DispatchQueue.main.async {
				model?.requestRenameSpace(space.id)
			}
		}
		addItem("Edit Theme Color…", to: menu) { [weak model] in
			DispatchQueue.main.async {
				model?.requestEditActiveSpaceTheme()
			}
		}

		let profileItem = NSMenuItem(title: "Set Profile", action: nil, keyEquivalent: "")
		let profileMenu = NSMenu(title: "Set Profile")
		profileMenu.autoenablesItems = false
		for profile in model.snapshot.profiles {
			let entry = makeItem(profile.name) { [weak model] in model?.reassignSpaceProfile(space.id, to: profile.id) }
			entry.state = (profile.id == space.profileID) ? .on : .off
			profileMenu.addItem(entry)
		}
		profileMenu.addItem(.separator())
		profileMenu.addItem(makeItem("New Profile…") { [weak model] in model?.requestCreateProfile(assigningToSpaceID: space.id) })
		profileItem.submenu = profileMenu
		menu.addItem(profileItem)

		menu.addItem(.separator())
		addItem("New Folder", to: menu) { [weak model] in
			model?.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
		}
		let exportTargets = model.sameProfileOtherSpaces(for: space.id)
		if !exportTargets.isEmpty {
			let expItem = NSMenuItem(title: "Export “\(space.name)” into Folder", action: nil, keyEquivalent: "")
			let expMenu = NSMenu(title: "Export")
			expMenu.autoenablesItems = false
			for target in exportTargets {
				let entry = makeItem(target.name) { [weak model] in model?.exportSpaceIntoFolder(space.id, targetSpaceID: target.id) }
				entry.image = SidebarSpaceMenuIconImage.image(for: target)
				expMenu.addItem(entry)
			}
			expItem.submenu = expMenu
			menu.addItem(expItem)
		}
		menu.addItem(.separator())
		addItem("Manage Spaces…", to: menu) { [weak model] in model?.openLibrary(tab: .spaces) }
		let hideTitle = model.isSpaceHeaderHidden(space.id) ? "Show Space Header" : "Hide Space Header"
		addItem(hideTitle, to: menu) { [weak model] in model?.toggleSpaceHeaderHidden(space.id) }
		if model.snapshot.spaces.count > 1 {
			menu.addItem(.separator())
			addItem("Delete Space", to: menu) { [weak model] in model?.deleteSpace(space.id) }
		}
		isMenuOpen = true
		model.setContextMenuOpen(true)
		return menu
	}

	// MARK: - Submenu Builders

	private func appendTabMenuItems(
		to menu: NSMenu,
		node: SidebarTreeNode,
		model: SidebarViewModel,
		splitGroupID: UUID?,
		splitPaneCount: Int,
		anchorView: NSView,
		theme: SpaceTheme,
		appearance: NSAppearance
	) {
		let isPinned = node.section == .pinned
		let urlString = node.urlString ?? node.anchorURL ?? ""
		let isBlank = SidebarHeaderView.isBlankOrEmptyURL(urlString)
		let canMute = node.isLive && (node.isAudible || node.isMuted)

		if isPinned && node.isAwayFromAnchor {
			addItem("Back to Pinned URL", to: menu) { [weak model] in model?.resetToAnchor(node.id) }
			menu.addItem(.separator())
		}
		addItem("Copy Link", to: menu, enabled: !isBlank) { [weak model] in model?.copyItemLink(node.id) }
		addItem("Copy URL as Markdown", to: menu, enabled: !isBlank) { [weak model] in model?.copyItemLinkAsMarkdown(node.id) }
		appendShareItem(to: menu, urlString: urlString)
		menu.addItem(.separator())

		addItem("Change Icon…", to: menu) { [weak self, weak anchorView] in
			DispatchQueue.main.async {
				guard let self, let anchorView else { return }
				self.iconPicker.presentTabIconPicker(for: node, anchorView: anchorView, theme: theme, appearance: appearance)
			}
		}
		addItem("Rename…", to: menu) { [weak self] in
			DispatchQueue.main.async {
				self?.onRequestInlineRename?(node.id)
			}
		}
		addItem(node.isMuted ? "Unmute" : "Mute", to: menu, enabled: canMute) { [weak model] in model?.toggleMute(node.id) }

		if isPinned {
			menu.addItem(buildEditPinnedSubmenu(node: node, model: model))
		}
		menu.addItem(.separator())

		if splitGroupID == nil {
			let splitTitle = model.snapshot.activeItemID == node.id ? "Add Split View" : "Open in Split View"
			addItem(splitTitle, to: menu, enabled: model.canOpenInSplitView(node.id)) { [weak model] in model?.openInSplitView(node.id) }
		}
		addItem("Duplicate", to: menu) { [weak model] in model?.duplicateItem(node.id) }
		menu.addItem(buildTabMoveToSubmenu(node: node, model: model))
		menu.addItem(.separator())

		if node.isLive && !node.isSleeping {
			addItem("Sleep Tab", to: menu) { [weak model] in model?.sleepItem(node.id) }
		}
		if isPinned {
			if node.isLive { addItem("Close Tab", to: menu) { [weak model] in model?.closeItem(id: node.id) } }
			addItem("Remove Pin", to: menu) { [weak model] in model?.removePinnedItem(node.id) }
		} else {
			addItem("Archive Tab", to: menu) { [weak model] in model?.closeItem(id: node.id) }
			addItem("Archive Other Tabs", to: menu, enabled: model.hasOtherTodayTabs(node.id)) { [weak model] in model?.archiveOtherTabs(node.id) }
			addItem("Archive Tabs Above", to: menu, enabled: model.hasTodayTabsAbove(node.id)) { [weak model] in model?.archiveTabsAbove(node.id) }
			addItem("Archive Tabs Below", to: menu, enabled: model.hasTodayTabsBelow(node.id)) { [weak model] in model?.archiveTabsBelow(node.id) }
		}
	}

	private func appendSplitPaneSubmenuItems(
		to menu: NSMenu,
		pane: SidebarTreeNode,
		model: SidebarViewModel,
		anchorView: NSView,
		theme: SpaceTheme,
		appearance: NSAppearance
	) {
		addItem("Separate from Split View", to: menu) { [weak model] in model?.removeFromSplit(pane.id) }
		if pane.section == .pinned && pane.isAwayFromAnchor {
			addItem("Back to Pinned URL", to: menu) { [weak model] in model?.resetToAnchor(pane.id) }
		}
		menu.addItem(.separator())
		let urlString = pane.urlString ?? pane.anchorURL ?? ""
		let isBlank = SidebarHeaderView.isBlankOrEmptyURL(urlString)
		addItem("Copy Link", to: menu, enabled: !isBlank) { [weak model] in model?.copyItemLink(pane.id) }
		addItem("Copy URL as Markdown", to: menu, enabled: !isBlank) { [weak model] in model?.copyItemLinkAsMarkdown(pane.id) }
		appendShareItem(to: menu, urlString: urlString)
		menu.addItem(.separator())
		addItem("Change Icon…", to: menu) { [weak self, weak anchorView] in
			DispatchQueue.main.async {
				guard let self, let anchorView else { return }
				self.iconPicker.presentTabIconPicker(for: pane, anchorView: anchorView, theme: theme, appearance: appearance)
			}
		}
		addItem("Rename…", to: menu) { [weak self] in
			DispatchQueue.main.async {
				self?.onRequestInlineRename?(pane.id)
			}
		}
		let canMute = pane.isLive && (pane.isAudible || pane.isMuted)
		addItem(pane.isMuted ? "Unmute" : "Mute", to: menu, enabled: canMute) { [weak model] in model?.toggleMute(pane.id) }
		if pane.section == .pinned { menu.addItem(buildEditPinnedSubmenu(node: pane, model: model)) }
		menu.addItem(.separator())
		menu.addItem(buildTabMoveToSubmenu(node: pane, model: model))
		menu.addItem(.separator())
		if pane.isLive && !pane.isSleeping { addItem("Sleep Tab", to: menu) { [weak model] in model?.sleepItem(pane.id) } }
		if pane.section == .pinned {
			if pane.isLive { addItem("Close Tab", to: menu) { [weak model] in model?.closeItem(id: pane.id) } }
			addItem("Remove Pin", to: menu) { [weak model] in model?.removePinnedItem(pane.id) }
		} else {
			addItem("Archive Tab", to: menu) { [weak model] in model?.closeItem(id: pane.id) }
		}
	}

	private func buildEditPinnedSubmenu(node: SidebarTreeNode, model: SidebarViewModel) -> NSMenuItem {
		let parent = NSMenuItem(title: "Edit Pinned Page", action: nil, keyEquivalent: "")
		let sub = NSMenu(title: "Edit Pinned Page")
		sub.autoenablesItems = false
		sub.addItem(makeItem("Replace Pinned URL with Current", enabled: node.isAwayFromAnchor) { [weak model] in model?.replaceAnchorURL(node.id) })
		sub.addItem(makeItem("Edit…") { [weak model] in model?.requestEditPinnedURL(node.id) })
		parent.submenu = sub
		return parent
	}

	private func buildTabMoveToSubmenu(node: SidebarTreeNode, model: SidebarViewModel) -> NSMenuItem {
		let parent = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
		let sub = NSMenu(title: "Move to")
		sub.autoenablesItems = false
		let isPinned = node.section == .pinned
		sub.addItem(makeItem("Favorites") { [weak model] in model?.promoteToFavorite(node.id) })
		if isPinned {
			sub.addItem(makeItem("Today") { [weak model] in model?.unpinItem(node.id) })
		} else {
			sub.addItem(makeItem("Pinned") { [weak model] in model?.pinItem(node.id) })
		}
		let isNested = isPinned && model.isItemNestedInFolder(node.id)
		let folders = model.availableMoveTargetFolders(excluding: node.id)
		if isNested || !folders.isEmpty {
			sub.addItem(.separator())
			if isNested, let spaceID = model.snapshot.activeSpaceID {
				sub.addItem(makeItem("Top Level") { [weak model] in model?.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: nil) })
			}
			for folder in folders {
				sub.addItem(makeItem(folder.title.isEmpty ? "Folder" : folder.title) { [weak model] in model?.pinItem(node.id, parentFolderID: folder.id) })
			}
		}
		let spaces = model.sameProfileSpaces()
		if !spaces.isEmpty {
			sub.addItem(.separator())
			for space in spaces {
				let entry = makeItem(space.name) { [weak model] in
					if space.id != model?.snapshot.activeSpaceID {
						model?.moveItem(node.id, toSpace: space.id, section: isPinned ? .pinned : .today)
					}
				}
				entry.image = SidebarSpaceMenuIconImage.image(for: space)
				entry.state = (space.id == model.snapshot.activeSpaceID) ? .on : .off
				sub.addItem(entry)
			}
			sub.addItem(.separator())
			sub.addItem(makeItem("New Space…") { [weak model] in model?.beginCreateSpace() })
		}
		parent.submenu = sub
		return parent
	}

	private func buildFolderMoveToSubmenu(node: SidebarTreeNode, model: SidebarViewModel) -> NSMenuItem {
		let parent = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
		let isNested = model.isItemNestedInFolder(node.id)
		let folders = model.availableMoveTargetFolders(excluding: node.id, isFolder: true)
		let otherSpaces = model.sameProfileOtherSpaces()
		if !isNested && folders.isEmpty && otherSpaces.isEmpty {
			parent.isEnabled = false
			return parent
		}
		let sub = NSMenu(title: "Move to")
		sub.autoenablesItems = false
		if isNested, let spaceID = model.snapshot.activeSpaceID {
			sub.addItem(makeItem("Top Level") { [weak model] in model?.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: nil) })
		}
		if !folders.isEmpty {
			if isNested { sub.addItem(.separator()) }
			for folder in folders {
				sub.addItem(makeItem(folder.title.isEmpty ? "Folder" : folder.title) { [weak model] in
					if let spaceID = model?.snapshot.activeSpaceID {
						model?.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: folder.id)
					}
				})
			}
		}
		if !otherSpaces.isEmpty {
			if isNested || !folders.isEmpty { sub.addItem(.separator()) }
			for space in otherSpaces {
				let entry = makeItem(space.name) { [weak model] in model?.moveItem(node.id, toSpace: space.id, section: .pinned, parentFolderID: nil) }
				entry.image = SidebarSpaceMenuIconImage.image(for: space)
				sub.addItem(entry)
			}
		}
		parent.submenu = sub
		return parent
	}

	private func appendShareItem(to menu: NSMenu, urlString: String) {
		if let url = SidebarSplitShareHelper.shareableURL(for: urlString) {
			let shareItem = NSSharingServicePicker(items: [url]).standardShareMenuItem
			shareItem.title = "Share"
			menu.addItem(shareItem)
		} else {
			let disabled = NSMenuItem(title: "Share", action: nil, keyEquivalent: "")
			disabled.isEnabled = false
			menu.addItem(disabled)
		}
	}

	private func addItem(_ title: String, to menu: NSMenu, enabled: Bool = true, action: @escaping () -> Void) {
		menu.addItem(makeItem(title, enabled: enabled, action: action))
	}

	private func makeItem(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> NSMenuItem {
		let idx = activeActions.count
		activeActions.append(action)
		let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
		item.target = self
		item.tag = idx
		item.isEnabled = enabled
		return item
	}

	@objc private func handleMenuAction(_ sender: NSMenuItem) {
		let idx = sender.tag
		guard activeActions.indices.contains(idx) else { return }
		activeActions[idx]()
	}
}
