import AppKit
import Combine
import Foundation
import SwiftUI

enum WorkspaceUITests {
	static func runAll() {
		testViewModelProjectionFavoritesFoldersAndAnchorState()
		testDragDropTargetsIntoFolderAndAcrossSections()
		testSpaceSwitchingAndTabPinCommandsAndMenus()
		testCollapsedFolderSkipsHiddenTabsInKeyboardNavigation()
		testSpaceSwipeRecognizer()
		testSpaceThemeResolutionAndLayers()
		testSidebarDividerArchivesFilteringAndDelegateForwarding()
		testWorkspaceSessionStateProjectsArchivesSleepAndRecovery()
		testCommandBarZeroQueryTabsActionsFocusRingAndSpaceTint()
		testInlineURLBarAnchoredOpenSubmitDismiss()
		testSpaceTitleHeaderProjectionAndPinnedRemoval()
		testBezelProgressPillInlineURLDisambiguationAndThemePicker()
		testPinnedSectionCollapsePersistenceAndKeyboardNav()
		testCreateSpacePreviewClearedOnSwitchOrActivate()
		testWave1CommandBarShortcutsLifecycleAndRuntimeFixes()
		testWave3ArcFidelityBehaviors()
		testEmptyStageAndSplitPaneSpaceThemedBackdrop()
		testBatch3ArcSidebarVisualsFolderPreviewAndContextMenus()
		testSpatialDragProgressionFolderPreviewFixesAndStoreIntegrity()
		testReviewRegressionFixesForDragHistoryPopoversAndThemeHarmony()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-ui-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	static func testViewModelProjectionFavoritesFoldersAndAnchorState() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let personalProfile = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)

		let workSpaceA = SpaceRecord(profileID: workProfile.id, name: "Engineering", iconName: "hammer", theme: .ocean, sortOrder: 0)
		let workSpaceB = SpaceRecord(profileID: workProfile.id, name: "Design", iconName: "sparkles", theme: .sunset, sortOrder: 1)
		let personalSpace = SpaceRecord(profileID: personalProfile.id, name: "Home", iconName: "leaf", theme: .forest, sortOrder: 0)

		let workFav = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.work.example/",
			isUnread: true,
			badgeText: "3",
			sortOrder: 0
		)
		let personalFav = SidebarItemRecord(
			profileID: personalProfile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Music",
			anchorURL: "https://music.example/",
			sortOrder: 0
		)

		let folderA = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpaceA.id,
			section: .pinned,
			kind: .folder,
			title: "Backend",
			iconName: "terminal",
			colorTintHex: "#10B981",
			sortOrder: 0
		)
		let pinE = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpaceA.id,
			section: .pinned,
			kind: .tab,
			title: "RootPin",
			anchorURL: "https://root.example/",
			sortOrder: 1
		)
		let pinD = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpaceA.id,
			parentFolderID: folderA.id,
			section: .pinned,
			kind: .tab,
			title: "CI",
			anchorURL: "https://ci.example/",
			sortOrder: 0
		)
		let folderB = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpaceA.id,
			parentFolderID: folderA.id,
			section: .pinned,
			kind: .folder,
			title: "SubServices",
			sortOrder: 1
		)
		let pinC = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpaceA.id,
			parentFolderID: folderB.id,
			section: .pinned,
			kind: .tab,
			title: "Metrics",
			anchorURL: "https://metrics.example/",
			sortOrder: 0
		)

		var seededWorkSpaceA = workSpaceA
		seededWorkSpaceA.activeItemID = pinD.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [workProfile, personalProfile],
				spaces: [seededWorkSpaceA, workSpaceB, personalSpace],
				items: [workFav, personalFav, folderA, pinE, pinD, folderB, pinC],
				setActiveSpaceID: seededWorkSpaceA.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let window = NSApp.windows.first { $0.delegate === coordinator }!
				let layout = window.contentView as! ArcLayoutContainerView
				let model = layout.sidebar.model

				let workHandle = coordinator.profileHandle(for: workProfile.id)!
				UIMockSDK.emitProfileReady(profile: workHandle)

				// Shared Profile Favorites across Spaces
				precondition(model.favorites.map(\.id) == [workFav.id])
				precondition(model.favorites[0].isUnread && model.favorites[0].badgeText == "3")
				precondition(model.snapshot.activeSpaceID == workSpaceA.id)
				precondition(model.snapshot.activeTheme == .ocean)

				// Nested folder tree structure & collapse/expand visibility
				precondition(model.pinnedNodes.count == 2)
				precondition(model.pinnedNodes[0].id == folderA.id && model.pinnedNodes[0].depth == 0)
				precondition(model.pinnedNodes[0].children.map(\.id) == [pinD.id, folderB.id])
				precondition(model.pinnedNodes[0].children[1].depth == 1)
				precondition(model.pinnedNodes[0].children[1].children.map(\.id) == [pinC.id])
				precondition(model.pinnedNodes[0].children[1].children[0].depth == 2)
				precondition(model.visiblePinnedNodes.map(\.id) == [folderA.id, pinD.id, folderB.id, pinC.id, pinE.id])

				model.toggleFolderCollapsed(folderB.id)
				precondition(model.pinnedNodes[0].children[1].isCollapsed)
				precondition(model.pinnedNodes[0].children[1].children.map(\.id) == [pinC.id],
				             "collapsed folder must retain children in tree model")
				precondition(model.visiblePinnedNodes.map(\.id) == [folderA.id, pinD.id, folderB.id, pinE.id],
				             "collapsing inner folder must hide its children from visible nodes")

				model.toggleFolderCollapsed(folderA.id)
				precondition(model.visiblePinnedNodes.map(\.id) == [folderA.id, pinE.id],
				             "collapsing outer folder must hide nested subtree")

				model.toggleFolderCollapsed(folderA.id)
				model.toggleFolderCollapsed(folderB.id)
				precondition(model.visiblePinnedNodes.map(\.id) == [folderA.id, pinD.id, folderB.id, pinC.id, pinE.id])

				// Away-from-anchor flag projection and reset
				let pinDHandle = coordinator.liveHandle(for: pinD.id)!
				UIMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: workHandle, tab: pinDHandle, url: "https://ci.example/runs/99")
				precondition(model.node(for: pinD.id)?.isAwayFromAnchor == true)
				precondition(model.node(for: pinD.id)?.isLive == true)
				model.resetToAnchor(pinD.id)
				precondition(model.node(for: pinD.id)?.isAwayFromAnchor == false)

				// Switching to another Space in the same Profile keeps Work Favorites
				model.selectSpace(workSpaceB.id)
				precondition(model.snapshot.activeSpaceID == workSpaceB.id)
				precondition(model.snapshot.activeTheme == .sunset)
				precondition(model.favorites.map(\.id) == [workFav.id],
				             "Spaces sharing a Profile must share the same Favorites")
				precondition(model.pinnedNodes.isEmpty)

				// Switching to Personal Space shows Personal Favorites
				model.selectSpace(personalSpace.id)
				precondition(model.snapshot.activeSpaceID == personalSpace.id)
				precondition(model.snapshot.activeTheme == .forest)
				precondition(model.favorites.map(\.id) == [personalFav.id],
				             "switching to a different Profile's Space must project that Profile's Favorites")
			}
		} catch {
			preconditionFailure("testViewModelProjectionFavoritesFoldersAndAnchorState failed: \(error)")
		}
	}

	static func testDragDropTargetsIntoFolderAndAcrossSections() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let folder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Docs", sortOrder: 0)
		let subfolder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folder.id, section: .pinned, kind: .folder, title: "Sub", sortOrder: 0)
		let pin1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "Pin1", anchorURL: "https://pin1.example/", sortOrder: 1)
		let today1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Today1", currentURL: "https://today1.example/", sortOrder: 0)
		let today2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Today2", currentURL: "https://today2.example/", sortOrder: 1)

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [folder, subfolder, pin1, today1, today2],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let window = NSApp.windows.first { $0.delegate === coordinator }!
				let model = (window.contentView as! ArcLayoutContainerView).sidebar.model

				precondition(SidebarViewModel.dragType.identifier == "org.riarc.sidebar-item")

				// Folder cycle & cross-section restrictions
				let folderProvider = model.beginDrag(folder.id)
				_ = folderProvider
				precondition(!model.canDrop(folder.id, at: .intoFolder(folder.id)))
				precondition(!model.canDrop(folder.id, at: .intoFolder(subfolder.id)), "folder cannot drop into its own descendant")
				precondition(!model.canDrop(folder.id, at: .endOfSection(.favorite)), "folder cannot move into Favorites")
				precondition(!model.canDrop(folder.id, at: .endOfSection(.today)), "folder cannot move into Today")
				model.finishDrag()

				// Drag Today tab into folder
				let todayProvider = model.beginDrag(today1.id)
				precondition(model.target(for: folder.id, verticalFraction: 0.1) == .before(folder.id))
				precondition(model.target(for: folder.id, verticalFraction: 0.5) == .intoFolder(folder.id))
				precondition(model.target(for: folder.id, verticalFraction: 0.9) == .before(subfolder.id))
				precondition(model.acceptDrop(providers: [todayProvider], target: .intoFolder(folder.id)))
				model.endDragSession(cancelled: false)
				let deadline1 = Date(timeIntervalSinceNow: 1)
				while model.hasActiveDrag && Date() < deadline1 {
					RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				let movedToday = coordinator.snapshot.items.first(where: { $0.id == today1.id })!
				precondition(movedToday.section == .pinned && movedToday.parentFolderID == folder.id)
				precondition(movedToday.anchorURL == "https://today1.example/",
				             "dropping a Today tab into Pinned must establish anchorURL")

				// Drag Pinned tab into Favorites
				let pinProvider = model.beginDrag(pin1.id)
				let favTarget = model.targetForSectionEnd(.favorite)
				precondition(favTarget == .endOfSection(.favorite, parentFolderID: nil))
				precondition(model.acceptDrop(providers: [pinProvider], target: favTarget))
				model.endDragSession(cancelled: false)
				let deadline2 = Date(timeIntervalSinceNow: 1)
				while model.hasActiveDrag && Date() < deadline2 {
					RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				precondition(model.favorites.map(\.id) == [pin1.id])

				// Drag Today2 after Today1 inside folder
				let afterProvider = model.beginDrag(today2.id)
				let afterTarget = model.target(for: today1.id, verticalFraction: 0.8)
				precondition(afterTarget == .after(today1.id))
				precondition(model.acceptDrop(providers: [afterProvider], target: afterTarget))
				model.endDragSession(cancelled: false)
				let deadline3 = Date(timeIntervalSinceNow: 1)
				while model.hasActiveDrag && Date() < deadline3 {
					RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				let folderChildren = model.node(for: folder.id)!.children.map(\.id)
				precondition(folderChildren == [subfolder.id, today1.id, today2.id])
			}
		} catch {
			preconditionFailure("testDragDropTargetsIntoFolderAndAcrossSections failed: \(error)")
		}
	}

	static func testSpaceSwitchingAndTabPinCommandsAndMenus() {
		let makeEvent: (String, NSEvent.ModifierFlags, UInt16) -> NSEvent = { chars, flags, keyCode in
			NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
			                 timestamp: 0, windowNumber: 0, context: nil,
			                 characters: chars, charactersIgnoringModifiers: chars,
			                 isARepeat: false, keyCode: keyCode)!
		}

		for n in 1...9 {
			precondition(BrowserCommand(event: makeEvent(String(n), .control, UInt16(18 + n))) == .selectSpace(n),
			             "Ctrl+\(n) must parse to .selectSpace(\(n))")
			precondition(BrowserCommand(event: makeEvent(String(n), .command, UInt16(18 + n))) == .selectTab(n),
			             "Cmd+\(n) must parse to .selectTab(\(n))")
		}
		precondition(BrowserCommand(event: makeEvent("0", .control, 29)) == nil)
		precondition(BrowserCommand(event: makeEvent("0", .command, 29)) == .resetZoom)
		precondition(BrowserCommand(event: makeEvent("", [.control, .numericPad, .function], 123)) == nil)
		precondition(BrowserCommand(event: makeEvent("", [.control, .numericPad, .function], 124)) == nil)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 123)) == .selectPreviousSpace)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 124)) == .selectNextSpace)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 126)) == .selectPreviousTab)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 125)) == .selectNextTab)
		precondition(BrowserCommand(event: makeEvent("\t", .control, 48)) == .tabSwitcherForward)
		precondition(BrowserCommand(event: makeEvent("\t", [.control, .shift], 48)) == .tabSwitcherBackward)
		precondition(BrowserCommand(event: makeEvent("d", .command, 2)) == .togglePinActiveTab)
		precondition(BrowserCommand(event: makeEvent("n", .command, 45)) == nil)
		precondition(BrowserCommand(event: makeEvent("K", [.command, .shift], 40)) == .clearTodayTabs)
		precondition(BrowserCommand(event: makeEvent("J", [.command, .shift], 38)) == .showDownloads)
		precondition(BrowserCommand(event: makeEvent("n", [.command, .option], 45)) == .newLittleArc)
		precondition(BrowserCommand(event: makeEvent("m", [.command, .option], 46)) == nil)

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let p1 = coordinator.activeProfile!
				let pHandle = coordinator.profileHandle(for: p1.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let s1 = coordinator.activeSpace!
				let s2 = try coordinator.createSpace(profileID: p1.id, name: "Work", iconName: "briefcase", theme: .slate)
				let s3 = try coordinator.createSpace(profileID: p1.id, name: "Play", iconName: "flame", theme: .sunset)

				let mainMenu = NSApp.mainMenu!
				func findMenuItem(title: String, in menu: NSMenu = mainMenu) -> NSMenuItem? {
					for item in menu.items {
						if item.title == title { return item }
						if let sub = item.submenu, let found = findMenuItem(title: title, in: sub) {
							return found
						}
					}
					return nil
				}
				func findMenuItem(command: BrowserCommand, in menu: NSMenu = mainMenu) -> NSMenuItem? {
					for item in menu.items {
						if (item.representedObject as? BrowserCommand) == command, !item.isAlternate {
							return item
						}
						if let sub = item.submenu, let found = findMenuItem(command: command, in: sub) {
							return found
						}
					}
					return nil
				}

				let importWizardMenuItem = findMenuItem(command: .openImportWizard)!
				precondition(importWizardMenuItem.title == "Import From…")
				precondition(coordinator.validateMenuItem(importWizardMenuItem))
				precondition(findMenuItem(command: .resetPinnedTab) != nil)
				precondition(findMenuItem(command: .togglePinActiveTab) != nil)
				let newFolderItem = findMenuItem(command: .newFolder)!
				precondition(newFolderItem.keyEquivalent.isEmpty && newFolderItem.keyEquivalentModifierMask.isEmpty)
				let muteTabItem = findMenuItem(command: .toggleMuteTab)!
				precondition(muteTabItem.keyEquivalent.isEmpty && muteTabItem.keyEquivalentModifierMask.isEmpty)
				precondition(findMenuItem(command: .newSpace) != nil)
				precondition(findMenuItem(title: "New Window") == nil, "unsupported New Window stub must not appear in File menu")
				let clearTodayItem = findMenuItem(command: .clearTodayTabs)!
				precondition(!coordinator.validateMenuItem(clearTodayItem))
				let showDownloadsItem = findMenuItem(command: .showDownloads)!
				precondition(coordinator.validateMenuItem(showDownloadsItem))

				let initialDownloadsToken = coordinator.sidebarView.model.snapshot.downloadsPresentationToken
				coordinator.perform(.showDownloads)
				precondition(coordinator.sidebarView.model.snapshot.downloadsPresentationToken == initialDownloadsToken + 1)
				precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .downloads,
				             "Cmd+Shift+J must open Library to Downloads tab")
				coordinator.perform(.openLibrary)
				precondition(!coordinator.sidebarView.model.isLibraryPresented,
				             "openLibrary while Library is already open must toggle Library closed")
				coordinator.perform(.openLibrary)
				precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .downloads,
				             "openLibrary when closed must reopen Library to the persisted selectedLibraryTab")
				coordinator.sidebarView.model.selectedLibraryTab = .spaces
				coordinator.perform(.openLibrary)
				precondition(!coordinator.sidebarView.model.isLibraryPresented)
				coordinator.perform(.openLibrary)
				precondition(coordinator.sidebarView.model.isLibraryPresented && coordinator.sidebarView.model.selectedLibraryTab == .spaces,
				             "openLibrary must preserve the last selected Library tab across close/reopen")
				coordinator.perform(.openLibrary)
				precondition(!coordinator.sidebarView.model.isLibraryPresented)

				// Space switching commands
				coordinator.perform(.selectSpace(2))
				precondition(coordinator.activeSpace?.id == s2.id)
				coordinator.perform(.selectNextSpace)
				precondition(coordinator.activeSpace?.id == s3.id)
				coordinator.perform(.selectNextSpace)
				precondition(coordinator.activeSpace?.id == s1.id, "selectNextSpace must wrap to first Space")
				coordinator.perform(.selectPreviousSpace)
				precondition(coordinator.activeSpace?.id == s3.id, "selectPreviousSpace must wrap to last Space")

				// Cmd+D pin/unpin toggle + Reset Pinned Tab + New Folder + Import
				let tabHandle = UIMockSDK.emitPopup(profile: pHandle, sourceTab: 0, url: "https://anchor.example/")
				let tabID = coordinator.activeItem!.id
				precondition(coordinator.activeItem?.section == .today)
				precondition(coordinator.validateMenuItem(clearTodayItem),
				             "sole active Today tab must keep Clear Today Tabs enabled")
				coordinator.perform(.togglePinActiveTab)
				precondition(coordinator.activeItem?.id == tabID && coordinator.activeItem?.section == .pinned)
				precondition(!coordinator.validateMenuItem(clearTodayItem))

				UIMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: pHandle, tab: tabHandle, url: "https://anchor.example/other")
				precondition(coordinator.activeItem?.isAwayFromAnchor == true)
				precondition(coordinator.validateMenuItem(findMenuItem(command: .resetPinnedTab)!))
				coordinator.perform(.resetPinnedTab)
				precondition(coordinator.activeItem?.isAwayFromAnchor == false)

				coordinator.perform(.togglePinActiveTab)
				precondition(coordinator.activeItem?.section == .today)

				// Cmd+1..9 tab selection across Favorites + Pinned + Today
				_ = UIMockSDK.emitPopup(profile: pHandle, sourceTab: 0, url: "https://fav.example/")
				let favID = coordinator.activeItem!.id
				coordinator.promoteToFavorite(favID)
				_ = UIMockSDK.emitPopup(profile: pHandle, sourceTab: 0, url: "https://pin.example/")
				let pinID = coordinator.activeItem!.id
				coordinator.pinItem(pinID)
				for idx in 1...8 {
					_ = UIMockSDK.emitPopup(profile: pHandle, sourceTab: 0, url: "https://today\(idx).example/")
				}
				let orderedTabs = coordinator.displayedItems
				precondition(orderedTabs.count == 11)
				precondition(orderedTabs[0].id == favID && orderedTabs[1].id == pinID)
				coordinator.perform(.selectTab(1))
				precondition(coordinator.activeItem?.id == orderedTabs[0].id, "Cmd+1 must select first favorite tab")
				coordinator.perform(.selectTab(8))
				precondition(coordinator.activeItem?.id == orderedTabs[7].id, "Cmd+8 must select 8th displayed tab")
				coordinator.perform(.selectTab(9))
				precondition(coordinator.activeItem?.id == orderedTabs.last?.id, "Cmd+9 must select the last tab when count > 9")
				let selectTab8MenuItem = NSMenuItem(title: BrowserCommand.selectTab(8).title, action: nil, keyEquivalent: "")
				selectTab8MenuItem.representedObject = BrowserCommand.selectTab(8)
				let selectTab9MenuItem = NSMenuItem(title: BrowserCommand.selectTab(9).title, action: nil, keyEquivalent: "")
				selectTab9MenuItem.representedObject = BrowserCommand.selectTab(9)
				precondition(coordinator.validateMenuItem(selectTab8MenuItem))
				precondition(coordinator.validateMenuItem(selectTab9MenuItem))

				// Cmd+Shift+K while a Today tab is selected clears only unselected Today tabs and keeps the active Today tab open.
				let selectedTodayID = coordinator.activeItem!.id
				precondition(coordinator.validateMenuItem(clearTodayItem))
				precondition(coordinator.sidebarView.model.todayClearPresentation.mode == .clearUnselected)
				coordinator.perform(.clearTodayTabs)
				precondition(coordinator.displayedItems.count == 3,
				             "Cmd+Shift+K with an active Today tab must keep Favorites, Pinned, and the selected Today tab")
				precondition(coordinator.activeItem?.id == selectedTodayID)
				precondition(coordinator.validateMenuItem(clearTodayItem),
				             "Clear must remain enabled when the sole active Today tab remains")
				precondition(coordinator.sidebarView.model.todayClearPresentation.mode == .clearAll &&
				             coordinator.sidebarView.model.todayClearPresentation.showsArrow,
				             "sole remaining active Today tab must switch Clear to down-arrow Clear Today tabs")

				// Running Clear again archives the sole remaining active Today tab, then Undo restores it.
				coordinator.perform(.clearTodayTabs)
				precondition(coordinator.displayedItems.count == 2)
				precondition(!coordinator.validateMenuItem(clearTodayItem))
				precondition(coordinator.sidebarView.model.todayClearPresentation.mode == .hidden)
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.displayedItems.count == 3)
				precondition(coordinator.activeItem?.id == selectedTodayID)

				// Switching to Favorite (no Today tab selected) also keeps Clear enabled to archive the remaining Today tab.
				coordinator.perform(.selectTab(1))
				precondition(coordinator.activeItem?.id == favID)
				precondition(coordinator.validateMenuItem(clearTodayItem))
				precondition(coordinator.sidebarView.model.todayClearPresentation.mode == .clearAll)
				coordinator.perform(.clearTodayTabs)
				precondition(coordinator.displayedItems.count == 2)
				precondition(!coordinator.validateMenuItem(clearTodayItem))
				precondition(coordinator.validateMenuItem(selectTab9MenuItem), "Cmd+9 stays enabled when <= 9 tabs exist")
				precondition(!coordinator.validateMenuItem(selectTab8MenuItem), "Cmd+8 is disabled when fewer than 8 tabs exist")
				coordinator.perform(.selectTab(9))
				precondition(coordinator.activeItem?.id == pinID, "Cmd+9 must select last tab when count < 9")

				coordinator.perform(.newFolder)
				precondition(coordinator.snapshot.items.contains(where: { $0.kind == .folder && $0.spaceID == s3.id }))

				coordinator.perform(.importWorkspace(.arc))
				precondition(coordinator.lastRequestedImportSource == .arc)
				precondition(coordinator.lastRequestedImportBrowser == .arc)
				precondition(ImportWizardModalPresenter.isPresented(in: coordinator.window))
				coordinator.activeImportWizardViewModel?.finishAndDismiss()

				// Deleting all Spaces must not crash selectSpace(1) validation or execution
				for spaceID in coordinator.snapshot.spaces.map(\.id) {
					try coordinator.deleteSpace(spaceID)
				}
				precondition(coordinator.snapshot.spaces.isEmpty)
				let space1MenuItem = NSMenuItem(title: BrowserCommand.selectSpace(1).title, action: nil, keyEquivalent: "")
				space1MenuItem.representedObject = BrowserCommand.selectSpace(1)
				precondition(!coordinator.validateMenuItem(space1MenuItem),
				             "selectSpace(1) must be disabled when workspace has no spaces")
				coordinator.perform(.selectSpace(1))
				coordinator.perform(.selectSpace(0))
				precondition(coordinator.activeSpace == nil)
			}
		} catch {
			preconditionFailure("testSpaceSwitchingAndTabPinCommandsAndMenus failed: \(error)")
		}
	}

	static func testCollapsedFolderSkipsHiddenTabsInKeyboardNavigation() {
		let makeEvent: (String, NSEvent.ModifierFlags, UInt16) -> NSEvent = { chars, flags, keyCode in
			NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
			                 timestamp: 0, windowNumber: 0, context: nil,
			                 characters: chars, charactersIgnoringModifiers: chars,
			                 isARepeat: false, keyCode: keyCode)!
		}

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let fav = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			sortOrder: 0
		)
		let pinBefore = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/",
			sortOrder: 0
		)
		let collapsedFolder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .folder,
			title: "Collapsed",
			isCollapsed: true,
			sortOrder: 1
		)
		let hiddenPin1 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			parentFolderID: collapsedFolder.id,
			section: .pinned,
			kind: .tab,
			title: "Hidden One",
			anchorURL: "https://hidden1.example/",
			sortOrder: 0
		)
		let nestedSubfolder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			parentFolderID: collapsedFolder.id,
			section: .pinned,
			kind: .folder,
			title: "Nested",
			isCollapsed: false,
			sortOrder: 1
		)
		let hiddenNestedPin = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			parentFolderID: nestedSubfolder.id,
			section: .pinned,
			kind: .tab,
			title: "Hidden Nested",
			anchorURL: "https://hidden-nested.example/",
			sortOrder: 0
		)
		let pinAfter = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Tracker",
			anchorURL: "https://tracker.example/",
			sortOrder: 2
		)
		let todayTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Today",
			currentURL: "https://today.example/",
			sortOrder: 0
		)

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [fav, pinBefore, collapsedFolder, hiddenPin1, nestedSubfolder, hiddenNestedPin, pinAfter, todayTab],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let model = coordinator.sidebarView.model
				let visibleSidebarTabIDs = model.snapshot.favorites.map(\.id)
					+ model.visiblePinnedNodes.filter { $0.kind == .tab }.map(\.id)
					+ model.visibleTodayNodes.filter { $0.kind == .tab }.map(\.id)
				precondition(visibleSidebarTabIDs == [fav.id, pinBefore.id, pinAfter.id, todayTab.id])
				precondition(coordinator.displayedItems.count == 6,
				             "full tree order must still retain tabs inside collapsed folders for close fallback")

				// Cmd+1..9 selects visible sidebar rows only, skipping tabs inside collapsed folders.
				precondition(window.performKeyEquivalent(with: makeEvent("1", .command, 18)))
				precondition(coordinator.activeItem?.id == fav.id)
				precondition(window.performKeyEquivalent(with: makeEvent("2", .command, 19)))
				precondition(coordinator.activeItem?.id == pinBefore.id)
				precondition(window.performKeyEquivalent(with: makeEvent("3", .command, 20)))
				precondition(coordinator.activeItem?.id == pinAfter.id,
				             "Cmd+3 must skip tabs inside collapsed folders")
				precondition(window.performKeyEquivalent(with: makeEvent("4", .command, 21)))
				precondition(coordinator.activeItem?.id == todayTab.id)
				let mainMenu = NSApp.mainMenu!
				func findMenuItem(title: String, in menu: NSMenu = mainMenu) -> NSMenuItem? {
					for item in menu.items {
						if item.title == title { return item }
						if let sub = item.submenu, let found = findMenuItem(title: title, in: sub) {
							return found
						}
					}
					return nil
				}
				let selectTab5MenuItem = NSMenuItem(title: BrowserCommand.selectTab(5).title, action: nil, keyEquivalent: "")
				selectTab5MenuItem.representedObject = BrowserCommand.selectTab(5)
				precondition(!coordinator.validateMenuItem(selectTab5MenuItem),
				             "Cmd+5 must be disabled when only 4 visible tabs exist")
				precondition(!window.performKeyEquivalent(with: makeEvent("5", .command, 23)),
				             "performKeyEquivalent must not swallow Cmd+5 when canPerform is false")
				precondition(coordinator.activeItem?.id == todayTab.id)
				precondition(window.performKeyEquivalent(with: makeEvent("9", .command, 25)))
				precondition(coordinator.activeItem?.id == todayTab.id)

				// Option+Cmd+Down/Up skips collapsed folder tabs and cycles visible rows cleanly.
				precondition(window.performKeyEquivalent(with: makeEvent("2", .command, 19)))
				precondition(coordinator.activeItem?.id == pinBefore.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 125)))
				precondition(coordinator.activeItem?.id == pinAfter.id,
				             "Option+Cmd+Down must skip collapsed folder children")
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 125)))
				precondition(coordinator.activeItem?.id == todayTab.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 125)))
				precondition(coordinator.activeItem?.id == fav.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 126)))
				precondition(coordinator.activeItem?.id == todayTab.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 126)))
				precondition(coordinator.activeItem?.id == pinAfter.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 126)))
				precondition(coordinator.activeItem?.id == pinBefore.id,
				             "Option+Cmd+Up must skip collapsed folder children")

				// Expanding the folder restores those tabs to Cmd+1..9 and Option+Cmd+Down/Up.
				coordinator.toggleFolderCollapsed(collapsedFolder.id)
				precondition(window.performKeyEquivalent(with: makeEvent("3", .command, 20)))
				precondition(coordinator.activeItem?.id == hiddenPin1.id)
				precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 125)))
				precondition(coordinator.activeItem?.id == hiddenNestedPin.id)
			}
		} catch {
			preconditionFailure("testCollapsedFolderSkipsHiddenTabsInKeyboardNavigation failed: \(error)")
		}
	}

	static func testSpaceSwipeRecognizer() {
		var recognizer = SpaceSwipeRecognizer(threshold: 48, dominanceRatio: 1.6, cooldown: 0.35)

		// Pure vertical scroll must be rejected
		precondition(recognizer.process(deltaX: 0, deltaY: -80, phase: .began, timestamp: 1.0) == nil)
		precondition(recognizer.process(deltaX: 2, deltaY: -120, phase: .changed, timestamp: 1.02) == nil)
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 1.05) == nil)

		// Diagonal scroll with vertical dominance must be rejected
		precondition(recognizer.process(deltaX: -30, deltaY: -40, phase: .began, timestamp: 2.0) == nil)
		precondition(recognizer.process(deltaX: -30, deltaY: -40, phase: .changed, timestamp: 2.02) == nil)
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 2.05) == nil)

		// Small horizontal jitter below threshold must not trigger
		precondition(recognizer.process(deltaX: -20, deltaY: 0, phase: .began, timestamp: 3.0) == nil)
		precondition(recognizer.process(deltaX: -15, deltaY: 0, phase: .changed, timestamp: 3.02) == nil)
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 3.05) == nil)

		// Horizontal swipe crossing threshold triggers exactly once for the entire gesture + momentum
		precondition(recognizer.process(deltaX: -20, deltaY: 2, phase: .began, timestamp: 4.0) == nil)
		precondition(recognizer.process(deltaX: -32, deltaY: 3, phase: .changed, timestamp: 4.02) == .next)
		precondition(recognizer.process(deltaX: -40, deltaY: 0, phase: .changed, timestamp: 4.04) == nil,
		             "one swipe gesture must trigger at most one Space switch")
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 4.06) == nil)
		precondition(recognizer.process(deltaX: -60, deltaY: 0, phase: [], momentumPhase: .changed, timestamp: 4.08) == nil,
		             "momentum events must never trigger Space switch")
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: [], momentumPhase: .ended, timestamp: 4.10) == nil)

		// Immediate new gesture inside cooldown window is debounced
		precondition(recognizer.process(deltaX: 60, deltaY: 0, phase: .began, timestamp: 4.20) == nil,
		             "swipe within cooldown must be debounced")
		precondition(recognizer.process(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 4.22) == nil)

		// After cooldown, opposite horizontal swipe triggers .previous
		precondition(recognizer.process(deltaX: 30, deltaY: 0, phase: .began, timestamp: 4.60) == nil)
		precondition(recognizer.process(deltaX: 25, deltaY: 0, phase: .changed, timestamp: 4.62) == .previous)
	}

	static func testSpaceThemeResolutionAndLayers() {
		let defaultResolved = BrowserAppearance.resolveTheme(.default)
		precondition(defaultResolved.style == .default)
		precondition(defaultResolved.gradientColors.isEmpty && defaultResolved.solidColor == nil)
		precondition(defaultResolved.noiseOpacity == 0)

		let slateResolved = BrowserAppearance.resolveTheme(.slate)
		precondition(slateResolved.style == .solid && slateResolved.solidColor != nil)
		precondition(slateResolved.noiseOpacity > 0 && slateResolved.prefersDarkForeground == true)

		let oceanResolved = BrowserAppearance.resolveTheme(.ocean)
		precondition(oceanResolved.style == .gradient && oceanResolved.gradientColors.count == 2)
		precondition(oceanResolved.noiseOpacity > 0)

		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		container.layoutSubtreeIfNeeded()
		precondition(container.themeGradientLayer.isHidden && container.themeNoiseLayer.isHidden)

		container.applyTheme(.slate, animated: false)
		precondition(!container.themeGradientLayer.isHidden)
		precondition(!container.themeNoiseLayer.isHidden && container.themeNoiseLayer.opacity > 0)

		container.applyTheme(.ocean, animated: false)
		precondition(!container.themeGradientLayer.isHidden)
		precondition((container.themeGradientLayer.colors?.count ?? 0) == 2)

		container.applyTheme(.default, animated: false)
		precondition(container.themeGradientLayer.isHidden && container.themeNoiseLayer.isHidden)
	}

	static func testSidebarDividerArchivesFilteringAndDelegateForwarding() {
		let todayNode = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today Tab", section: .today)
		let pinnedNode = SidebarTreeNode(id: UUID(), kind: .tab, title: "Pinned Tab", section: .pinned)

		precondition(!SidebarViewModel.shouldShowDivider(pinnedNodes: [], todayNodes: [], hasActiveDrag: false))
		precondition(SidebarViewModel.shouldShowDivider(pinnedNodes: [], todayNodes: [todayNode], hasActiveDrag: false),
		             "divider must show when pinnedNodes is empty and todayNodes is non-empty")
		precondition(SidebarViewModel.shouldShowDivider(pinnedNodes: [pinnedNode], todayNodes: [], hasActiveDrag: false))
		precondition(SidebarViewModel.shouldShowDivider(pinnedNodes: [], todayNodes: [], hasActiveDrag: true))

		precondition(!SidebarViewModel.shouldShowTidyButton(todayCount: 0))
		precondition(!SidebarViewModel.shouldShowTidyButton(todayCount: 5))
		precondition(SidebarViewModel.shouldShowTidyButton(todayCount: 6))
		precondition(SidebarViewModel.shouldShowTidyButton(todayCount: 12))
		let folderWithToday = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Group",
			section: .today,
			children: [todayNode, SidebarTreeNode(id: UUID(), kind: .tab, title: "Child 2", section: .today)]
		)
		precondition(SidebarViewModel.todayTabCount(in: [folderWithToday, todayNode]) == 3)

		// Verify all Arc Today Clear visibility, arrow, label, and tooltip states.
		let today2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today 2", section: .today)
		let emptyClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: nil, pinnedNodes: [pinnedNode], todayNodes: [])
		)
		precondition(emptyClear.mode == .hidden && !emptyClear.showsButton && emptyClear.tooltipContent() == nil,
		             "Clear must hide when Today is empty")

		let pinnedActiveClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: pinnedNode.id, pinnedNodes: [pinnedNode], todayNodes: [todayNode, today2])
		)
		precondition(pinnedActiveClear.mode == .clearAll &&
		             pinnedActiveClear.showsButton &&
		             pinnedActiveClear.showsArrow &&
		             pinnedActiveClear.symbolName == "arrow.down" &&
		             pinnedActiveClear.buttonTitle == "Clear" &&
		             pinnedActiveClear.tooltipTitle == "Clear Today tabs",
		             "when a non-Today tab is active and Today tabs exist, Clear must show down arrow and Clear Today tabs")
		let clearAllTooltip = pinnedActiveClear.tooltipContent()
		precondition(clearAllTooltip?.title == "Clear Today tabs" &&
		             clearAllTooltip?.shortcutKeycaps == ["\u{21E7}", "\u{2318}", "K"],
		             "Clear Today tabs tooltip must carry Shift+Cmd+K keycaps")

		let favActiveClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: UUID(), pinnedNodes: [], todayNodes: [todayNode])
		)
		precondition(favActiveClear.mode == .clearAll && favActiveClear.showsArrow)

		let singleActiveTodayClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: todayNode.id, pinnedNodes: [], todayNodes: [todayNode])
		)
		precondition(singleActiveTodayClear.mode == .clearAll &&
		             singleActiveTodayClear.showsButton &&
		             singleActiveTodayClear.showsArrow &&
		             singleActiveTodayClear.symbolName == "arrow.down" &&
		             singleActiveTodayClear.buttonTitle == "Clear" &&
		             singleActiveTodayClear.tooltipTitle == "Clear Today tabs",
		             "Clear must show down-arrow Clear Today tabs when only a single active Today tab exists")
		let singleActiveTooltip = singleActiveTodayClear.tooltipContent()
		precondition(singleActiveTooltip?.title == "Clear Today tabs" &&
		             singleActiveTooltip?.shortcutKeycaps == ["\u{21E7}", "\u{2318}", "K"],
		             "single active Today tab Clear tooltip must carry Shift+Cmd+K keycaps")

		let activeTodayWithUnselected = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: todayNode.id, pinnedNodes: [], todayNodes: [todayNode, today2])
		)
		precondition(activeTodayWithUnselected.mode == .clearUnselected &&
		             activeTodayWithUnselected.showsButton &&
		             !activeTodayWithUnselected.showsArrow &&
		             activeTodayWithUnselected.symbolName == nil &&
		             activeTodayWithUnselected.buttonTitle == "Clear" &&
		             activeTodayWithUnselected.tooltipTitle == "Clear unselected Today tabs",
		             "when a Today tab is active and unselected Today tabs exist, Clear must hide arrow and show Clear unselected Today tabs")
		let clearUnselectedTooltip = activeTodayWithUnselected.tooltipContent()
		precondition(clearUnselectedTooltip?.title == "Clear unselected Today tabs" &&
		             clearUnselectedTooltip?.shortcutKeycaps == ["\u{21E7}", "\u{2318}", "K"],
		             "Clear unselected Today tabs tooltip must carry Shift+Cmd+K keycaps")

		// Split-pane Today tabs: both panes count as selected; when only the active split exists, show down-arrow Clear Today tabs.
		let splitGroupID = UUID()
		let splitTodayA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split A", section: .today, splitGroupID: splitGroupID, splitOrder: 0)
		let splitTodayB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split B", section: .today, splitGroupID: splitGroupID, splitOrder: 1)
		let splitOnlyClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: splitTodayA.id, pinnedNodes: [], todayNodes: [splitTodayA, splitTodayB])
		)
		precondition(splitOnlyClear.mode == .clearAll && splitOnlyClear.showsArrow,
		             "Clear must show down-arrow Clear Today tabs when only the active split-pane Today tabs exist")

		let splitPlusUnselectedClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: splitTodayA.id, pinnedNodes: [], todayNodes: [splitTodayA, splitTodayB, today2])
		)
		precondition(splitPlusUnselectedClear.mode == .clearUnselected && !splitPlusUnselectedClear.showsArrow,
		             "active Today split view with an unselected Today tab must show Clear unselected Today tabs")

		// Mixed Pinned + Today split view where the Pinned pane has focus still treats the visible Today pane as selected.
		let mixedSplitID = UUID()
		let mixedPinned = SidebarTreeNode(id: UUID(), kind: .tab, title: "Pinned Split", section: .pinned, splitGroupID: mixedSplitID, splitOrder: 0)
		let mixedToday = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today Split", section: .today, splitGroupID: mixedSplitID, splitOrder: 1)
		let mixedSplitOnlyClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: mixedPinned.id, pinnedNodes: [mixedPinned], todayNodes: [mixedToday])
		)
		precondition(mixedSplitOnlyClear.mode == .clearAll && mixedSplitOnlyClear.showsArrow,
		             "mixed Pinned+Today split view with no other Today tabs must show down-arrow Clear Today tabs")
		let mixedSplitWithExtraClear = SidebarViewModel.todayClearPresentation(
			for: SidebarSnapshot(activeItemID: mixedPinned.id, pinnedNodes: [mixedPinned], todayNodes: [mixedToday, today2])
		)
		precondition(mixedSplitWithExtraClear.mode == .clearUnselected,
		             "mixed Pinned+Today split view with extra Today tab must offer Clear unselected Today tabs")

		// Verify strictly constant divider row height and zero vertical layout shift across all Clear and Tidy states.
		let constantDividerHeight = SidebarSectionDividerRow.rowHeight
		precondition(constantDividerHeight == SidebarAppearance.dividerRowHeight)
		precondition(SidebarSectionDividerRow.resolvedRowHeight(showsClear: false, showsTidy: false) == constantDividerHeight)
		precondition(SidebarSectionDividerRow.resolvedRowHeight(showsClear: true, showsTidy: false) == constantDividerHeight)
		precondition(SidebarSectionDividerRow.resolvedRowHeight(showsClear: false, showsTidy: true) == constantDividerHeight)
		precondition(SidebarSectionDividerRow.resolvedRowHeight(showsClear: true, showsTidy: true) == constantDividerHeight)

		let layoutModel = SidebarViewModel()
		layoutModel.update(SidebarSnapshot(activeItemID: todayNode.id, pinnedNodes: [pinnedNode], todayNodes: [todayNode]))
		let ySingleUnhovered = SidebarTabListView.resolvedItemLayout(for: todayNode.id, in: layoutModel, sidebarWidth: 260)!.rectInTabListContent.minY
		layoutModel.setSidebarHovered(true)
		let ySingleHovered = SidebarTabListView.resolvedItemLayout(for: todayNode.id, in: layoutModel, sidebarWidth: 260)!.rectInTabListContent.minY
		layoutModel.update(SidebarSnapshot(activeItemID: todayNode.id, pinnedNodes: [pinnedNode], todayNodes: [todayNode, today2]))
		let yTwoTabsHovered = SidebarTabListView.resolvedItemLayout(for: todayNode.id, in: layoutModel, sidebarWidth: 260)!.rectInTabListContent.minY
		let extraTabs = (0..<6).map { SidebarTreeNode(id: UUID(), kind: .tab, title: "T\($0)", section: .today) }
		layoutModel.update(SidebarSnapshot(activeItemID: pinnedNode.id, pinnedNodes: [pinnedNode], todayNodes: [todayNode] + extraTabs))
		let yManyTabsTidy = SidebarTabListView.resolvedItemLayout(for: todayNode.id, in: layoutModel, sidebarWidth: 260)!.rectInTabListContent.minY
		precondition(ySingleUnhovered == ySingleHovered &&
		             ySingleHovered == yTwoTabsHovered &&
		             yTwoTabsHovered == yManyTabsTidy,
		             "Today tab Y position must never shift across Clear hidden/visible/arrow/Tidy states")
		precondition(SidebarAppearance.hoverRevealOpacity(isVisible: false) == 0.0 &&
		             SidebarAppearance.hoverRevealOpacity(isVisible: true) == 1.0,
		             "sidebar-hover reveal must use pure opacity fade without width/height layout animation")

		// Verify sidebar-hover reveal predicates for URL bar trailing buttons and divider Clear button.
		precondition(!SidebarViewModel.shouldShowURLBarTrailingButtons(isEmptyLocation: true, isSidebarHovered: true, isSiteControlsPresented: false))
		precondition(!SidebarViewModel.shouldShowURLBarTrailingButtons(isEmptyLocation: false, isSidebarHovered: false, isSiteControlsPresented: false))
		precondition(SidebarViewModel.shouldShowURLBarTrailingButtons(isEmptyLocation: false, isSidebarHovered: true, isSiteControlsPresented: false))
		precondition(SidebarViewModel.shouldShowURLBarTrailingButtons(isEmptyLocation: false, isSidebarHovered: false, isSiteControlsPresented: true),
		             "URL bar trailing buttons must stay visible while Site Controls popover is open even after pointer leaves sidebar")
		precondition(SidebarViewModel.shouldShowURLBarTrailingButtons(isEmptyLocation: false, isSidebarHovered: false, isSiteControlsPresented: false, isInteractionActive: true))

		precondition(!SidebarViewModel.shouldShowDividerClearButton(presentation: emptyClear, isSidebarHovered: true))
		precondition(!SidebarViewModel.shouldShowDividerClearButton(presentation: singleActiveTodayClear, isSidebarHovered: false))
		precondition(SidebarViewModel.shouldShowDividerClearButton(presentation: singleActiveTodayClear, isSidebarHovered: true))
		precondition(SidebarViewModel.shouldShowDividerClearButton(presentation: activeTodayWithUnselected, isSidebarHovered: true))
		precondition(SidebarViewModel.shouldShowDividerClearButton(presentation: singleActiveTodayClear, isSidebarHovered: false, isInteractionActive: true))

		// Verify SidebarContainerView pointer enter/exit/stage-exit/hidden tracking cleans up isSidebarHovered reliably.
		let container = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
		precondition(!container.model.isSidebarHovered)
		container.updateSidebarHover(locationInWindow: NSPoint(x: 120, y: 300))
		precondition(container.model.isSidebarHovered, "pointer inside sidebar bounds must set isSidebarHovered")
		container.updateSidebarHover(locationInWindow: NSPoint(x: 245, y: 300))
		precondition(!container.model.isSidebarHovered, "pointer entering web stage must clear isSidebarHovered")
		container.updateSidebarHover(locationInWindow: NSPoint(x: 10, y: 20))
		precondition(container.model.isSidebarHovered, "pointer over empty lower sidebar area must set isSidebarHovered")
		container.updateSidebarHover(locationInWindow: nil)
		precondition(!container.model.isSidebarHovered, "pointer exiting window must clear isSidebarHovered")
		container.updateSidebarHover(locationInWindow: NSPoint(x: 100, y: 100))
		precondition(container.model.isSidebarHovered)
		container.apply(SidebarPresentation(width: 240, pinned: false, hovered: false, hasActiveTab: true), animated: false)
		precondition(!container.model.isSidebarHovered, "hiding unpinned sidebar must clear isSidebarHovered")

		let model = SidebarViewModel()
		let delegate = MockSidebarActionDelegate()
		model.delegate = delegate
		let archiveID = UUID()

		model.clearTodayTabs()
		model.tidyTodayTabs()
		model.restoreArchivedTab(archiveID)
		model.deleteArchive(archiveID)
		model.clearArchives()

		precondition(delegate.clearedTodayTabsCount == 1)
		precondition(delegate.tidiedTodayTabsCount == 1)
		precondition(delegate.restoredArchiveIDs == [archiveID])
		precondition(delegate.deletedArchiveIDs == [archiveID])
		precondition(delegate.clearedArchivesCount == 1)

		let profileID = UUID()
		let archives = [
			ArchiveRecord(profileID: profileID, url: "https://docs.swift.org/book", title: "Swift Guide", reason: .closed),
			ArchiveRecord(profileID: profileID, url: "https://github.com/apple/swift", title: "Repository", reason: .cleared),
			ArchiveRecord(profileID: profileID, url: "https://example.org/notes", title: "Meeting Notes", reason: .autoArchived)
		]

		precondition(SidebarViewModel.filteredArchives(archives, matching: "  ").count == 3)
		precondition(SidebarViewModel.filteredArchives(archives, matching: "GUIDE").map(\.title) == ["Swift Guide"])
		precondition(SidebarViewModel.filteredArchives(archives, matching: "GITHUB.COM").map(\.title) == ["Repository"])
		precondition(SidebarViewModel.filteredArchives(archives, matching: "missing").isEmpty)
	}

	static func testWorkspaceSessionStateProjectsArchivesSleepAndRecovery() {
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let otherProfile = ProfileRecord(engineKey: "other", name: "Other", sortOrder: 1)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)

		let fav = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			sortOrder: 0,
			isSleeping: true
		)
		let pinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/",
			sortOrder: 0,
			isSleeping: true
		)
		let today = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Crashed Page",
			currentURL: "https://crash.example/",
			sortOrder: 0,
			isSleeping: false
		)
		let archiveActive = ArchiveRecord(
			profileID: profile.id,
			spaceID: space.id,
			url: "https://archived.example/",
			title: "Archived Page",
			reason: .closed
		)
		let archiveOther = ArchiveRecord(
			profileID: otherProfile.id,
			spaceID: nil,
			url: "https://other.example/",
			title: "Other Profile Archive",
			reason: .cleared
		)

		let state = WorkspaceSessionState()
		state.snapshot = WorkspaceSnapshot(
			profiles: [profile, otherProfile],
			spaces: [space],
			items: [fav, pinned, today],
			activeSpaceID: space.id,
			autoArchiveSchedule: .twentyFourHours,
			tabSleepSchedule: .fifteenMinutes
		)
		state.streams.archives = [archiveActive, archiveOther]

		let projected = state.sidebarSnapshot(
			animated: false,
			recoveryStates: [
				fav.id: .unresponsive,
				today.id: .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue))
			],
			canUndoWorkspace: true,
			undoActionName: "Clear Today Tabs"
		)

		precondition(projected.recentArchives == [archiveActive],
		             "recentArchives must only include archives belonging to the active profile")
		precondition(projected.canUndoWorkspace && projected.undoActionName == "Clear Today Tabs")

		precondition(projected.favorites.count == 1)
		precondition(projected.favorites[0].isSleeping)
		precondition(projected.favorites[0].recoveryState == .unresponsive)

		precondition(projected.pinnedNodes.count == 1)
		precondition(projected.pinnedNodes[0].isSleeping)
		precondition(projected.pinnedNodes[0].recoveryState == .healthy)

		precondition(projected.todayNodes.count == 1)
		precondition(!projected.todayNodes[0].isSleeping)
		precondition(projected.todayNodes[0].recoveryState == .crashed(reasonCode: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)))
	}

	static func testCommandBarZeroQueryTabsActionsFocusRingAndSpaceTint() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let baseDate = Date(timeIntervalSince1970: 1_760_005_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		var workSpace = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 0, createdAt: baseDate)
		let devSpace = SpaceRecord(profileID: profile.id, name: "Dev", iconName: "terminal", theme: .forest, sortOrder: 1, createdAt: baseDate.addingTimeInterval(1))

		let favActive = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Active Favorite",
			anchorURL: "https://mail.work.example/",
			sortOrder: 0,
			createdAt: baseDate.addingTimeInterval(1)
		)
		let favInactive = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Inactive Favorite",
			anchorURL: "https://calendar.work.example/",
			sortOrder: 1,
			createdAt: baseDate.addingTimeInterval(2)
		)
		let workTab1 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Docs Home",
			currentURL: "https://docs.work.example/",
			sortOrder: 0,
			createdAt: baseDate.addingTimeInterval(10)
		)
		let workTab2 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Mixkit Audio",
			currentURL: "https://mixkit.co/free-stock-music/",
			sortOrder: 1,
			createdAt: baseDate.addingTimeInterval(20)
		)
		let workTab3 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Release Notes",
			currentURL: "https://releases.work.example/",
			sortOrder: 2,
			createdAt: baseDate.addingTimeInterval(30)
		)
		let devTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: devSpace.id,
			section: .pinned,
			kind: .tab,
			title: "Crawler Control Panel",
			anchorURL: "https://dev.example/crawler",
			sortOrder: 0,
			createdAt: baseDate.addingTimeInterval(40)
		)
		workSpace.activeItemID = favActive.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [workSpace, devSpace],
				items: [favActive, favInactive, workTab1, workTab2, workTab3, devTab],
				setActiveSpaceID: workSpace.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let model = layout.sidebar.model

				// Cmd+T zero-query Command Bar
				precondition(model.snapshot.commandBarFocusTarget == .none)
				coordinator.perform(.newTab)
				precondition(!layout.commandBar.isHidden && layout.inlineURLBar.isHidden)
				precondition(model.snapshot.commandBarFocusTarget == .newTab,
				             "Cmd+T must highlight + New Tab row with focus target .newTab")
				precondition(layout.commandBar.model.activeTheme == .ocean)
				precondition(layout.commandBar.model.selectionFillColor != BrowserColors(isDark: false).commandSelection,
				             "Cmd+T Command Bar selection must tint with active Space theme")

				let suggestions = layout.commandBar.model.snapshot.suggestions
				precondition(!suggestions.contains { $0.title == "Active Favorite" },
				             "active Favorite must not appear in zero-query current or cross-space suggestions")
				precondition(!suggestions.contains { $0.kind == .switchToTab(spaceName: "Dev") && $0.title == "Inactive Favorite" },
				             "active-profile Favorites must not be duplicated under a sibling Space badge")
				let switchIdx = suggestions.firstIndex {
					$0.kind == .switchToTab(spaceName: nil) && $0.title == "Mixkit Audio"
				}!
				precondition(suggestions.contains {
					$0.kind == .switchToTab(spaceName: "Dev") && $0.title == "Crawler Control Panel"
				})
				precondition(suggestions.contains { $0.title == "New Folder" && $0.kind == .action(symbol: "folder.badge.plus") })
				precondition(suggestions.contains { $0.title == "Open Library" })
				precondition(suggestions.contains { $0.title == "Toggle Sidebar" })

				// Accepting Switch to Tab switches straight to workTab2 and clears focus target
				layout.commandBar.model.choose(switchIdx)
				precondition(layout.commandBar.isHidden)
				precondition(coordinator.activeItem?.id == workTab2.id)
				precondition(model.snapshot.commandBarFocusTarget == .none)

				// Reopen Cmd+T and accept cross-space tab -> switches Space + activates tab
				coordinator.perform(.newTab)
				let crossIdx2 = layout.commandBar.model.snapshot.suggestions.firstIndex {
					$0.kind == .switchToTab(spaceName: "Dev") && $0.title == "Crawler Control Panel"
				}!
				layout.commandBar.model.choose(crossIdx2)
				precondition(coordinator.activeSpace?.id == devSpace.id)
				precondition(coordinator.activeItem?.id == devTab.id)
				precondition(layout.commandBar.isHidden)

				// Reopen Cmd+T in Dev Space (forest theme) and execute New Folder built-in action
				coordinator.perform(.newTab)
				precondition(layout.commandBar.model.activeTheme == .forest)
				let newFolderIdx = layout.commandBar.model.snapshot.suggestions.firstIndex { $0.title == "New Folder" }!
				layout.commandBar.model.choose(newFolderIdx)
				precondition(layout.commandBar.isHidden)
				precondition(coordinator.snapshot.items.contains { $0.kind == .folder && $0.spaceID == devSpace.id },
				             "accepting New Folder action from Command Bar must create folder in active Space")

				// Cmd+L sets .activeTab focus target and dismiss resets to .none
				coordinator.perform(.editLocation)
				precondition(!layout.commandBar.isHidden)
				precondition(layout.commandBar.queryText == "https://dev.example/crawler")
				precondition(model.snapshot.commandBarFocusTarget == .activeTab,
				             "Cmd+L must focus active tab row in sidebar")
				precondition(coordinator.handleEscapeKey())
				precondition(layout.commandBar.isHidden && model.snapshot.commandBarFocusTarget == .none)
			}
		} catch {
			preconditionFailure("testCommandBarZeroQueryTabsActionsFocusRingAndSpaceTint failed: \(error)")
		}
	}

	static func testInlineURLBarAnchoredOpenSubmitDismiss() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Work", iconName: "sparkles", theme: .ocean, sortOrder: 0)
		let tab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Example",
			currentURL: "https://example.com/",
			sortOrder: 0
		)
		space.activeItemID = tab.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [profile], spaces: [space], items: [tab], setActiveSpaceID: space.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)
				let tabHandle = coordinator.liveHandle(for: tab.id)!

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				layout.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
				layout.layoutSubtreeIfNeeded()
				let model = layout.sidebar.model

				// Clicking sidebar URL bar opens anchored inline URL bar, NOT centered Command Bar
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden, "clicking URL capsule must open inline URL bar")
				precondition(layout.commandBar.isHidden, "inline URL bar must keep centered Command Bar hidden")
				precondition(model.snapshot.commandBarFocusTarget == .none)
				precondition(layout.inlineURLBar.queryText == "https://example.com/")
				precondition(layout.inlineURLBar.panelFrame.minX >= 8 && layout.inlineURLBar.panelFrame.width <= SidebarInlineURLBarView.preferredWidth)
				let trafficHostInLayout = layout.sidebar.convert(layout.sidebar.trafficLightHost.frame, to: layout)
				precondition(layout.inlineURLBar.panelFrame.maxY <= trafficHostInLayout.minY,
				             "inline URL bar must anchor strictly below traffic lights and toolbar")

				// Esc dismisses inline URL bar
				precondition(coordinator.handleEscapeKey())
				precondition(layout.inlineURLBar.isHidden)

				// Open inline URL bar, type query, receive omnibar suggestion, and submit in active tab
				model.openInlineURLBar()
				layout.inlineURLBar.model.text = "docs.swift.org"
				layout.inlineURLBar.model.textChanged("docs.swift.org")
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!
				if let (cb, ctx) = UIMockSDK.omnibarCallback {
					"https://docs.swift.org/".withCString { cURL in
						"docs.swift.org".withCString { cContents in
							"Swift Docs".withCString { cDesc in
								var candidate = ri_omnibar_candidate()
								candidate.candidate_id = 9
								candidate.url = cURL
								candidate.contents = cContents
								candidate.description = cDesc
								candidate.fill_into_edit = cURL
								candidate.is_default = 1
								candidate.is_search = 0
								withUnsafePointer(to: &candidate) { ptr in
									var snap = ri_omnibar_snapshot()
									snap.session = omnibarSession
									snap.request_id = UIMockSDK.queriedRequestID
									snap.generation = 1
									snap.candidates = ptr
									snap.count = 1
									snap.done = 1
									snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
									snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
									withUnsafePointer(to: &snap) { cb(ctx, $0) }
								}
							}
						}
					}
				}
				precondition(layout.inlineURLBar.model.snapshot.suggestions.count == 1)
				layout.inlineURLBar.model.submit()
				precondition(UIMockSDK.acceptedTargetTab == tabHandle, "inline URL bar submit must navigate the active tab")
				precondition(layout.inlineURLBar.isHidden)

				// Opening Cmd+T while inline URL bar is open hides inline URL bar cleanly
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden)
				coordinator.perform(.newTab)
				precondition(layout.inlineURLBar.isHidden && !layout.commandBar.isHidden)
				precondition(coordinator.handleEscapeKey())

				// Floating sidebar must remain locked open while inline URL bar is open even when pointer leaves sidebar width
				coordinator.perform(.toggleSidebar)
				precondition(!layout.presentation.pinned && !layout.presentation.visible)
				layout.sidebarHoverChanged(true)
				precondition(layout.presentation.visible)
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden && layout.presentation.visible)

				let moveOutsideEvent = NSEvent.mouseEvent(
					with: .mouseMoved,
					location: NSPoint(x: 600, y: 300),
					modifierFlags: [],
					timestamp: 1.0,
					windowNumber: window.windowNumber,
					context: nil,
					eventNumber: 1,
					clickCount: 0,
					pressure: 0
				)!
				layout.sidebar.mouseMoved(with: moveOutsideEvent)
				layout.sidebar.mouseExited(with: moveOutsideEvent)
				layout.sidebarHoverChanged(false)
				precondition(layout.presentation.visible,
				             "floating sidebar must not hide while inline URL bar is open")

				let clickOutsideEvent = NSEvent.mouseEvent(
					with: .leftMouseDown,
					location: NSPoint(x: 600, y: 300),
					modifierFlags: [],
					timestamp: 1.1,
					windowNumber: window.windowNumber,
					context: nil,
					eventNumber: 2,
					clickCount: 1,
					pressure: 1
				)!
				layout.inlineURLBar.mouseDown(with: clickOutsideEvent)
				precondition(layout.inlineURLBar.isHidden && !layout.presentation.visible,
				             "dismissing inline URL bar after pointer moved outside must hide floating sidebar")

				// Re-hovering with pointer inside sidebar keeps floating sidebar visible on Esc dismiss
				layout.sidebarHoverChanged(true)
				let moveInsideEvent = NSEvent.mouseEvent(
					with: .mouseMoved,
					location: NSPoint(x: 100, y: 300),
					modifierFlags: [],
					timestamp: 2.0,
					windowNumber: window.windowNumber,
					context: nil,
					eventNumber: 3,
					clickCount: 0,
					pressure: 0
				)!
				layout.sidebar.mouseMoved(with: moveInsideEvent)
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden)
				precondition(coordinator.handleEscapeKey())
				precondition(layout.inlineURLBar.isHidden && layout.presentation.visible,
				             "dismissing inline URL bar while pointer remains inside sidebar must keep floating sidebar visible")

				// Collapsing sidebar via .toggleSidebar must dismiss inline URL bar cleanly
				coordinator.perform(.toggleSidebar)
				precondition(layout.presentation.pinned && layout.presentation.visible)
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden)
				coordinator.perform(.toggleSidebar)
				precondition(!layout.presentation.visible && layout.inlineURLBar.isHidden,
				             "collapsing sidebar via .toggleSidebar must dismiss inline URL bar")

				// Toast pass-through hitTest while visible
				layout.showToast("Copied Current URL", duration: 0)
				layout.layoutSubtreeIfNeeded()
				precondition(layout.isToastVisible)
				let toastPoint = NSPoint(x: layout.toastContainer.frame.midX, y: layout.toastContainer.frame.midY)
				precondition(layout.toastContainer.hitTest(toastPoint) == nil,
				             "visible toastContainer must return nil from hitTest")
				layout.dismissToast()
			}
		} catch {
			preconditionFailure("testInlineURLBarAnchoredOpenSubmitDismiss failed: \(error)")
		}
	}

	static func testSpaceTitleHeaderProjectionAndPinnedRemoval() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let secondProfile = ProfileRecord(engineKey: "secondary", name: "Secondary", sortOrder: 1)
		var spaceA = SpaceRecord(profileID: profile.id, name: "Fun", iconName: "music.note", theme: .sunset, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Research", iconName: "book", theme: .ocean, sortOrder: 1)
		let secondarySpace = SpaceRecord(profileID: secondProfile.id, name: "Secondary", iconName: "tray", theme: .slate, sortOrder: 0)
		let pinnedTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceA.id,
			section: .pinned,
			kind: .tab,
			title: "Pinned Site",
			anchorURL: "https://pinned.example/",
			sortOrder: 0
		)
		let livePin2 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceA.id,
			section: .pinned,
			kind: .tab,
			title: "Second Pinned",
			anchorURL: "https://pinned2.example/",
			sortOrder: 1
		)
		let dormantPin = SidebarItemRecord(
			profileID: secondProfile.id,
			spaceID: secondarySpace.id,
			section: .pinned,
			kind: .tab,
			title: "Dormant Pin",
			anchorURL: "https://dormant.example/",
			sortOrder: 0,
			savedScrollX: 10,
			savedScrollY: 220,
			isSleeping: true
		)
		spaceA.activeItemID = pinnedTab.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile, secondProfile],
				spaces: [spaceA, spaceB, secondarySpace],
				items: [pinnedTab, livePin2, dormantPin],
				setActiveSpaceID: spaceA.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let model = coordinator.sidebarView.model
				let headerA = SidebarSpaceHeaderView.display(for: model.snapshot)!
				precondition(headerA.title == "Fun" && headerA.iconName == "music.note" && headerA.theme == .sunset)

				// Live pinned tab unload with download association; dormant removePinnedItem deletes it and clears download link
				precondition(model.node(for: pinnedTab.id)?.isLive == true)
				let pinHandle = coordinator.liveHandle(for: pinnedTab.id)!
				UIMockSDK.emitDownload(
					profile: pHandle,
					tab: pinHandle,
					downloadID: 777,
					url: "https://pinned.example/file.zip",
					filename: "file.zip",
					state: RI_DOWNLOAD_IN_PROGRESS
				)
				let dlRecordID = coordinator.state.streams.downloads.first!.id
				precondition(coordinator.associatedTabItemID(forDownloadRecordID: dlRecordID) == pinnedTab.id)
				model.closeItem(id: pinnedTab.id)
				precondition(model.node(for: pinnedTab.id)?.isLive == false, "unloading live pin must retain dormant pin")
				model.removePinnedItem(pinnedTab.id)
				precondition(model.node(for: pinnedTab.id) == nil, "removing dormant pin must delete it from pinned section")
				precondition(coordinator.associatedTabItemID(forDownloadRecordID: dlRecordID) == nil,
				             "removing dormant pin must clear download tab associations")

				// Live pin removePinnedItem must abort cleanly when tab_close fails without deleting SQLite row
				coordinator.activateItem(livePin2.id)
				let livePin2Handle = coordinator.liveHandle(for: livePin2.id)!
				UIMockSDK.failNextClose = true
				model.removePinnedItem(livePin2.id)
				precondition(coordinator.liveHandle(for: livePin2.id) == livePin2Handle,
				             "failed tab_close must not orphan live handle")
				precondition(UIMockSDK.liveTabs.contains(livePin2Handle))
				precondition(model.node(for: livePin2.id) != nil)
				let hasLivePin2AfterFail = try store.loadSnapshot().items.contains(where: { $0.id == livePin2.id })
				precondition(hasLivePin2AfterFail,
				             "failed tab_close must abort before deleting SQLite row")
				model.removePinnedItem(livePin2.id)
				precondition(coordinator.liveHandle(for: livePin2.id) == nil)
				let hasLivePin2AfterRetry = try store.loadSnapshot().items.contains(where: { $0.id == livePin2.id })
				precondition(!hasLivePin2AfterRetry,
				             "retrying removePinnedItem after tab_close recovers must delete row")

				// Dormant pin with pending activation & recovery state cleans up cleanly before deletion
				coordinator.activateItem(dormantPin.id)
				coordinator.recoveryMonitor.markCrashed(itemID: dormantPin.id, reasonCode: 9)
				precondition(coordinator.recoveryState(for: dormantPin.id) != .healthy)
				model.removePinnedItem(dormantPin.id)
				let hasDormantPinAfterDelete = try store.loadSnapshot().items.contains(where: { $0.id == dormantPin.id })
				precondition(!hasDormantPinAfterDelete)
				precondition(coordinator.recoveryState(for: dormantPin.id) == .healthy,
				             "removing dormant pin must clear recovery state")
				let secondHandle = coordinator.profileHandle(for: secondProfile.id)!
				let liveCountBeforeReady = UIMockSDK.liveTabs.count
				UIMockSDK.emitProfileReady(profile: secondHandle)
				precondition(coordinator.liveHandle(for: dormantPin.id) == nil && UIMockSDK.liveTabs.count == liveCountBeforeReady,
				             "removing dormant pin must clear pendingActivationItemIDs before profile ready")

				// Switching Spaces mid-rename resets rename state and guards against stale Space commit
				var renameState = SidebarSpaceRenameState()
				renameState.begin(space: spaceA)
				renameState.draftName = "Stale Space A Draft"
				precondition(renameState.isRenaming && renameState.editingSpaceID == spaceA.id)
				renameState.sync(activeSpace: spaceB)
				precondition(!renameState.isRenaming && renameState.draftName == spaceB.name && renameState.editingSpaceID == spaceB.id,
				             "switching Spaces mid-rename must reset isRenaming and sync draftName")
				renameState.begin(space: spaceA)
				renameState.draftName = "Stale Space A Draft"
				precondition(renameState.commitName(for: spaceB) == nil && !renameState.isRenaming,
				             "committing a draft started in Space A against Space B must be rejected")

				model.selectSpace(spaceB.id)
				let headerB = SidebarSpaceHeaderView.display(for: model.snapshot)!
				precondition(headerB.title == "Research" && headerB.iconName == "book" && headerB.theme == .ocean)
			}
		} catch {
			preconditionFailure("testSpaceTitleHeaderProjectionAndPinnedRemoval failed: \(error)")
		}
	}

	static func testBezelProgressPillInlineURLDisambiguationAndThemePicker() {
		let suggestions = [
			CommandBarSuggestion(title: "Google", detail: "google.com", kind: .web),
			CommandBarSuggestion(title: "Docs", detail: "alpha.example", kind: .web),
			CommandBarSuggestion(title: "Docs", detail: "beta.example", kind: .web),
			CommandBarSuggestion(title: "Search query", detail: "", kind: .search),
			CommandBarSuggestion(title: "Old Page", detail: "archive.example", kind: .archive)
		]
		precondition(SidebarInlineURLBarView.disambiguatedDetail(at: 0, in: suggestions) == nil,
		             "unique web suggestion in inline URL bar must omit redundant domain detail")
		precondition(SidebarInlineURLBarView.disambiguatedDetail(at: 1, in: suggestions) == "alpha.example",
		             "duplicate titles with distinct URLs must display disambiguating domain")
		precondition(SidebarInlineURLBarView.disambiguatedDetail(at: 2, in: suggestions) == "beta.example")
		precondition(SidebarInlineURLBarView.disambiguatedDetail(at: 3, in: suggestions) == nil)
		precondition(SidebarInlineURLBarView.disambiguatedDetail(at: 4, in: suggestions) == "archive.example")

		// Theme picker pure transformations
		var theme = SpaceTheme.default
		let c1 = SidebarThemePickerPopover.color(at: CGPoint(x: 40, y: 120), in: CGSize(width: 236, height: 214), appearance: "light")
		theme = SidebarThemePickerPopover.updatedTheme(theme, settingStopAt: 0, to: c1)
		precondition(theme.style == .solid && theme.colors.count == 1)
		theme = SidebarThemePickerPopover.addingStop(to: theme)
		precondition(theme.style == .gradient && theme.colors.count == 2)
		theme = SidebarThemePickerPopover.addingStop(to: theme)
		precondition(theme.style == .gradient && theme.colors.count == 3)
		theme = SidebarThemePickerPopover.removingStop(from: theme, at: 1)
		precondition(theme.style == .gradient && theme.colors.count == 2)
		theme = SidebarThemePickerPopover.removingStop(from: theme, at: 0)
		precondition(theme.style == .solid && theme.colors.count == 1)

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let model = layout.sidebar.model

				// Bezel loading progress pill synced from tab loading events
				let tabHandle = UIMockSDK.emitPopup(profile: pHandle, sourceTab: 0, url: "https://loading.example/")
				var navStart = ri_event()
				navStart.struct_size = UInt32(MemoryLayout<ri_event>.size)
				navStart.type = RI_NAVIGATION_STARTED
				navStart.profile = pHandle
				navStart.tab = tabHandle
				withUnsafePointer(to: &navStart) { UIMockSDK.callback?(UIMockSDK.context, $0) }
				precondition(layout.isBezelProgressActive && !layout.bezelProgressView.isHidden)

				var progressEvt = ri_event()
				progressEvt.struct_size = UInt32(MemoryLayout<ri_event>.size)
				progressEvt.type = RI_LOAD_PROGRESS_CHANGED
				progressEvt.profile = pHandle
				progressEvt.tab = tabHandle
				progressEvt.progress = 0.6
				withUnsafePointer(to: &progressEvt) { UIMockSDK.callback?(UIMockSDK.context, $0) }
				precondition(abs(layout.bezelProgressFraction - 0.6) < 0.01)

				UIMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: pHandle, tab: tabHandle, url: "https://loading.example/")
				precondition(!layout.isBezelProgressActive)

				// Full-sidebar Create a Space flow + live theme preview + cancel revert + create with new profile
				coordinator.perform(.newSpace)
				precondition(model.isCreatingSpace)
				model.previewTheme(.ocean)
				precondition(layout.activeTheme == .ocean)
				precondition(coordinator.handleEscapeKey(), "Escape must cancel Create a Space panel")
				precondition(!model.isCreatingSpace && layout.activeTheme == .default)

				coordinator.perform(.newSpace)
				precondition(model.isCreatingSpace)
				model.createSpace(
					name: "Studio",
					iconName: "🎨",
					theme: .sunset,
					profileID: nil,
					newProfileName: "Studio Profile"
				)
				precondition(!model.isCreatingSpace)
				precondition(coordinator.activeSpace?.name == "Studio" && coordinator.activeSpace?.iconName == "🎨")
				precondition(coordinator.activeSpace?.theme == .sunset && layout.activeTheme == .sunset)
				precondition(coordinator.activeProfile?.name == "Studio Profile")
			}
		} catch {
			preconditionFailure("testBezelProgressPillInlineURLDisambiguationAndThemePicker failed: \(error)")
		}
	}

	static func testPinnedSectionCollapsePersistenceAndKeyboardNav() {
		let makeEvent: (String, NSEvent.ModifierFlags, UInt16) -> NSEvent = { chars, flags, keyCode in
			NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
			                 timestamp: 0, windowNumber: 0, context: nil,
			                 characters: chars, charactersIgnoringModifiers: chars,
			                 isARepeat: false, keyCode: keyCode)!
		}

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Play", iconName: "flame", theme: .sunset, sortOrder: 1)
		let fav = SidebarItemRecord(profileID: profile.id, spaceID: nil, section: .favorite, kind: .tab, title: "Mail", anchorURL: "https://mail.example/", sortOrder: 0)
		let pin1 = SidebarItemRecord(profileID: profile.id, spaceID: spaceA.id, section: .pinned, kind: .tab, title: "Docs", anchorURL: "https://docs.example/", sortOrder: 0)
		let today1 = SidebarItemRecord(profileID: profile.id, spaceID: spaceA.id, section: .today, kind: .tab, title: "Today", currentURL: "https://today.example/", sortOrder: 0)

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [spaceA, spaceB],
				items: [fav, pin1, today1],
				setActiveSpaceID: spaceA.id
			)
			seedStore.close()

			do {
				let store = try WorkspaceStore(databaseURL: dbURL)
				withUnsafePointer(to: &api) { pointer in
					let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
					defer { coordinator.stop() }
					let pHandle = coordinator.profileHandle(for: profile.id)!
					UIMockSDK.emitProfileReady(profile: pHandle)

					let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
					let model = coordinator.sidebarView.model

					precondition(!model.snapshot.isPinnedSectionCollapsed)
					precondition(coordinator.visibleTabItems.map(\.id) == [fav.id, pin1.id, today1.id])

					// Collapse Pinned section in Space A
					model.togglePinnedSectionCollapsed(spaceA.id)
					precondition(model.snapshot.isPinnedSectionCollapsed)
					precondition(model.visiblePinnedNodes.isEmpty)
					precondition(coordinator.visibleTabItems.map(\.id) == [fav.id, today1.id],
					             "collapsed Pinned section must skip pinned tabs in visibleTabItems")
					precondition(coordinator.displayedItems.map(\.id) == [fav.id, pin1.id, today1.id],
					             "displayedItems must retain pinned tabs for close fallback")

					// Cmd+1..9 and Option+Cmd+Down skip collapsed Pinned section
					precondition(window.performKeyEquivalent(with: makeEvent("1", .command, 18)))
					precondition(coordinator.activeItem?.id == fav.id)
					precondition(window.performKeyEquivalent(with: makeEvent("2", .command, 19)))
					precondition(coordinator.activeItem?.id == today1.id,
					             "Cmd+2 must skip collapsed Pinned section and select Today tab")
					precondition(window.performKeyEquivalent(with: makeEvent("", [.command, .option, .numericPad], 126)))
					precondition(coordinator.activeItem?.id == fav.id)

					// Create Folder targeting non-active Space B from Unified Space Menu
					model.createFolder(title: "Play Folder", spaceID: spaceB.id)
					precondition(coordinator.snapshot.items.contains { $0.spaceID == spaceB.id && $0.kind == .folder && $0.title == "Play Folder" })
				}
			}

			// Reopen store to verify collapsed_pinned_space_ids persistence
			let reopened = try WorkspaceStore(databaseURL: dbURL)
			let reloadedSnapshot = try reopened.loadSnapshot()
			precondition(reloadedSnapshot.collapsedPinnedSpaceIDs.contains(spaceA.id),
			             "collapsed Pinned section state must persist in workspace_meta across restarts")
			reopened.close()
		} catch {
			preconditionFailure("testPinnedSectionCollapsePersistenceAndKeyboardNav failed: \(error)")
		}
	}

	static func testCreateSpacePreviewClearedOnSwitchOrActivate() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Play", iconName: "sparkles", theme: .forest, sortOrder: 1)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceB.id,
			section: .today,
			kind: .tab,
			title: "Play Tab",
			currentURL: "https://play.example/",
			sortOrder: 0
		)

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [spaceA, spaceB],
				items: [tabB],
				setActiveSpaceID: spaceA.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				UIMockSDK.emitProfileReady(profile: coordinator.profileHandle(for: profile.id)!)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let model = layout.sidebar.model

				// 1. Switching Space via keyboard/perform clears Create a Space + preview theme.
				model.beginCreateSpace()
				model.previewTheme(.sunset)
				precondition(model.isCreatingSpace && model.previewedTheme == .sunset)
				precondition(layout.activeTheme == .sunset)

				coordinator.perform(.selectSpace(2))
				precondition(coordinator.activeSpace?.id == spaceB.id)
				precondition(!model.isCreatingSpace && model.previewedTheme == nil,
				             "switching Space must exit Create a Space and clear theme preview")
				precondition(layout.activeTheme == .forest,
				             "switching Space must render destination Space theme, not stale preview theme")

				// 2. Activating an item in another Space clears Create a Space + preview theme.
				coordinator.perform(.selectSpace(1))
				precondition(layout.activeTheme == .ocean)
				model.beginCreateSpace()
				model.previewTheme(.sunset)
				precondition(layout.activeTheme == .sunset)

				coordinator.activateItem(tabB.id)
				precondition(coordinator.activeSpace?.id == spaceB.id)
				precondition(!model.isCreatingSpace && model.previewedTheme == nil,
				             "activateItem across Spaces must exit Create a Space and clear theme preview")
				precondition(layout.activeTheme == .forest)
			}
		} catch {
			preconditionFailure("testCreateSpacePreviewClearedOnSwitchOrActivate failed: \(error)")
		}
	}

	static func testWave1CommandBarShortcutsLifecycleAndRuntimeFixes() {
		// 1. Non-Latin layout physical keyCode fallback and normalized Ctrl+Shift+= / Cmd+Opt+Up/Down.
		func makeEvent(_ chars: String, _ flags: NSEvent.ModifierFlags, _ keyCode: UInt16) -> NSEvent {
			NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: flags,
				timestamp: 0,
				windowNumber: 0,
				context: nil,
				characters: chars,
				charactersIgnoringModifiers: chars,
				isARepeat: false,
				keyCode: keyCode
			)!
		}
		precondition(BrowserCommand(event: makeEvent("\u{0435}", .command, 17)) == .newTab,
		             "non-Latin Cmd+T must resolve via physical ANSI keyCode")
		precondition(BrowserCommand(event: makeEvent("\u{0434}", .command, 37)) == .editLocation,
		             "non-Latin Cmd+L must resolve via physical ANSI keyCode")
		precondition(BrowserCommand(event: makeEvent("\u{0446}", .command, 13)) == .closeTab(),
		             "non-Latin Cmd+W must resolve via physical ANSI keyCode")
		precondition(BrowserCommand(event: makeEvent("\u{044F}", .command, 6)) == .undoWorkspace,
		             "non-Latin Cmd+Z must resolve via physical ANSI keyCode")
		precondition(BrowserCommand(event: makeEvent("\u{3114}", .command, 17)) == .newTab,
		             "Bopomofo Cmd+T must resolve via physical ANSI keyCode")
		precondition(BrowserCommand(event: makeEvent("+", [.control, .shift], 24)) == .newSplit)
		precondition(BrowserCommand(event: makeEvent("+", .control, 24)) == .newSplit)
		precondition(BrowserCommand(event: makeEvent("=", [.control, .shift], 24)) == .newSplit)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option], 125)) == .selectNextTab)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option], 126)) == .selectPreviousTab)

		// 2. about:blank URL bar handling and relative archive timestamp clamping.
		precondition(SidebarHeaderView.isBlankOrEmptyURL(""))
		precondition(SidebarHeaderView.isBlankOrEmptyURL("about:blank"))
		precondition(SidebarHeaderView.isBlankOrEmptyURL("  ABOUT:BLANK "))
		precondition(!SidebarHeaderView.isBlankOrEmptyURL("https://example.com"))
		precondition(SidebarHeaderView.displayHost(for: "about:blank") == "Search or Enter URL...")
		let now = Date()
		precondition(SidebarRecentArchivesView.relativeTimestamp(for: now, relativeTo: now) == "Just now")
		precondition(SidebarRecentArchivesView.relativeTimestamp(for: now.addingTimeInterval(2), relativeTo: now) == "Just now")
		precondition(SidebarRecentArchivesView.relativeTimestamp(for: now.addingTimeInterval(-3), relativeTo: now) == "Just now")
		precondition(SidebarRecentArchivesView.relativeTimestamp(for: now.addingTimeInterval(-120), relativeTo: now) != "Just now")

		// 3. Fallback URL resolution.
		precondition(BrowserSessionCoordinator.fallbackNavigationURL(for: "https://example.com") == "https://example.com")
		precondition(BrowserSessionCoordinator.fallbackNavigationURL(for: "example.com") == "https://example.com")
		precondition(BrowserSessionCoordinator.fallbackNavigationURL(for: "localhost:3000") == "http://localhost:3000")
		precondition(BrowserSessionCoordinator.fallbackNavigationURL(for: "swift appkit")?.hasPrefix("https://www.google.com/search?q=") == true)

		// 4. Command Bar toggle on Cmd+T, popover dismissal, pre-profile-ready fallback, and RI_OPEN_URL_REQUESTED.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("wave1.sqlite")
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", iconName: "sparkles", theme: .ocean, sortOrder: 0)

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()

		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let model = layout.sidebar.model

				// Pre-profile-ready: Cmd+T is allowed, dismisses open Library popover, and toggles off on second Cmd+T.
				model.isLibraryPresented = true
				let dismissTokenBefore = model.popoverDismissToken
				precondition(coordinator.canPerform(.newTab), "Cmd+T must not block before RI_PROFILE_READY")
				precondition(coordinator.canPerform(.editLocation), "Cmd+L must not block before RI_PROFILE_READY")
				coordinator.perform(.newTab)
				precondition(!layout.commandBar.isHidden, "Cmd+T must open Command Bar before profile ready")
				precondition(!model.isLibraryPresented && model.popoverDismissToken == dismissTokenBefore + 1,
				             "opening Command Bar must dismiss open sidebar popovers")
				coordinator.perform(.newTab)
				precondition(layout.commandBar.isHidden, "second Cmd+T in .newTab mode must toggle Command Bar closed")

				// Pre-profile-ready RI_OPEN_URL_REQUESTED queues URL until RI_PROFILE_READY.
				UIMockSDK.emitOpenURL("https://queued.example/")
				precondition(UIMockSDK.createdURLs.isEmpty, "URL requested before profile ready must wait in pending queue")
				UIMockSDK.emitProfileReady(profile: coordinator.profileHandle(for: profile.id)!)
				precondition(UIMockSDK.createdURLs.contains("https://queued.example/"),
				             "RI_PROFILE_READY must drain queued RI_OPEN_URL_REQUESTED URLs")
				precondition(coordinator.activeItem?.effectiveURL == "https://queued.example/")

				// Opening Command Bar while a web tab is attached resigns web view focus.
				let resignBefore = UIMockSDK.resignedFocusCount
				coordinator.perform(.editLocation)
				precondition(!layout.commandBar.isHidden)
				precondition(UIMockSDK.resignedFocusCount == resignBefore + 1,
				             "opening Command Bar must resign focus from active web tab")
				coordinator.commandBarDismiss()

				// Post-profile-ready RI_OPEN_URL_REQUESTED opens immediately.
				UIMockSDK.emitOpenURL("https://immediate.example/")
				precondition(UIMockSDK.createdURLs.contains("https://immediate.example/"))
				precondition(coordinator.activeItem?.effectiveURL == "https://immediate.example/")
			}
		} catch {
			preconditionFailure("testWave1CommandBarShortcutsLifecycleAndRuntimeFixes failed: \(error)")
		}
	}

	static func testWave3ArcFidelityBehaviors() {
		// 1. Pure deterministic sRGB HSB orb roundtrip produces zero coordinate drift.
		let padSize = CGSize(width: 276, height: 256)
		let samplePoints = [
			CGPoint(x: 92, y: 146),
			CGPoint(x: 210, y: 88),
			CGPoint(x: 175, y: 192),
			CGPoint(x: 68, y: 90)
		]
		for appearance in [nil, "light", "dark"] as [String?] {
			for pt in samplePoints {
				let color = SidebarThemePickerPopover.color(at: pt, in: padSize, appearance: appearance)
				let roundtrip = SidebarThemePickerPopover.point(for: color, in: padSize)
				precondition(
					hypot(roundtrip.x - pt.x, roundtrip.y - pt.y) < 0.05,
					"2D theme color orb must roundtrip without drift (expected \(pt), got \(roundtrip))"
				)
			}
		}

		// 2. WCAG adaptive foreground contrast: bright mint uses dark ink even in system Dark Mode;
		// vibrant themes clear opaque neutral windowTint so colors stay luminous.
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let mintTheme = SpaceTheme(
			style: .gradient,
			colors: [
				ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56),
				ThemeColorRGBA(red: 0.72, green: 0.90, blue: 0.78)
			],
			intensityFactor: 0.75,
			noiseFactor: 0.04,
			isVibrant: true,
			appearance: nil
		)
		precondition(
			!BrowserAppearance.usesLightBezelInk(for: mintTheme, effectiveAppearance: darkAppearance),
			"bright mint Space must use dark foreground ink even in system Dark Mode"
		)
		let mintBackdrop = BrowserAppearance.backdropTintColor(for: mintTheme, effectiveAppearance: darkAppearance)
		precondition(mintBackdrop.alphaComponent == 0, "vibrant Auto Space theme must not layer opaque neutral gray beneath gradient")

		let darkColors = BrowserColors(isDark: true)
		precondition(
			darkColors.activeTabFill.alphaComponent < 0.30,
			"dark mode active tab pill must use translucent elevated surface rather than opaque white"
		)

		// 3. Create a Space blank stage backdrop & inline URL bar zero-query + SEARCH_WHAT_YOU_TYPED dedup.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "sparkles", theme: mintTheme, sortOrder: 0)
		let fav = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Google Gemini",
			anchorURL: "https://gemini.google.com/app",
			sortOrder: 0
		)
		let activeTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Google",
			currentURL: "https://www.google.com/",
			sortOrder: 0
		)
		let secondTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "ChatGPT",
			currentURL: "https://chatgpt.com/",
			sortOrder: 1
		)
		space.activeItemID = activeTab.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [fav, activeTab, secondTab],
				setActiveSpaceID: space.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				layout.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
				layout.layoutSubtreeIfNeeded()
				let model = layout.sidebar.model

				// Clicking URL pill immediately populates active page + favorites/open tabs without waiting for omnibar.
				model.openInlineURLBar()
				precondition(!layout.inlineURLBar.isHidden)
				let initialTitles = layout.inlineURLBar.model.snapshot.suggestions.map(\.title)
				precondition(initialTitles.first == "Google", "inline URL bar must lead with active page")
				precondition(initialTitles.contains("Google Gemini") && initialTitles.contains("ChatGPT"),
				             "inline URL bar must immediately populate favorites and open tabs")

				// Omnibar response containing SEARCH_WHAT_YOU_TYPED duplicating the active URL must be deduplicated.
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!
				if let (cb, ctx) = UIMockSDK.omnibarCallback {
					"https://www.google.com/".withCString { cURL in
						"https://www.google.com/search?q=https://www.google.com/".withCString { cSearchURL in
							"Google".withCString { cDesc in
								var c1 = ri_omnibar_candidate()
								c1.candidate_id = 1
								c1.url = cURL
								c1.contents = cURL
								c1.description = cDesc
								c1.fill_into_edit = cURL
								c1.is_default = 1
								c1.is_search = 0
								var c2 = ri_omnibar_candidate()
								c2.candidate_id = 2
								c2.url = cSearchURL
								c2.contents = cURL
								c2.description = cDesc
								c2.fill_into_edit = cURL
								c2.is_default = 0
								c2.is_search = 1
								let candidates = [c1, c2]
								candidates.withUnsafeBufferPointer { buf in
									var snap = ri_omnibar_snapshot()
									snap.session = omnibarSession
									snap.request_id = UIMockSDK.queriedRequestID
									snap.generation = 1
									snap.candidates = buf.baseAddress
									snap.count = buf.count
									snap.done = 1
									snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
									snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
									withUnsafePointer(to: &snap) { cb(ctx, $0) }
								}
							}
						}
					}
				}
				let mergedSuggestions = layout.inlineURLBar.model.snapshot.suggestions
				precondition(
					!mergedSuggestions.contains { $0.kind == .search && $0.title == "https://www.google.com/" },
					"SEARCH_WHAT_YOU_TYPED duplicating active URL must be filtered out"
				)
				precondition(
					mergedSuggestions.contains { $0.title == "Google Gemini" },
					"favorites must remain visible after omnibar completion"
				)
				coordinator.commandBarDismiss()

				// Create a Space displays blank tinted backdrop on ContentStageView and restores webHostView on Cancel.
				precondition(!layout.stage.isCreateSpaceBackdropVisible && !layout.stage.webHostView.isHidden)
				model.beginCreateSpace()
				precondition(layout.stage.isCreateSpaceBackdropVisible && layout.stage.webHostView.isHidden,
				             "Create a Space must display blank tinted stage backdrop over web content")
				model.cancelCreateSpace()
				precondition(!layout.stage.isCreateSpaceBackdropVisible && !layout.stage.webHostView.isHidden,
				             "canceling Create a Space must restore webHostView immediately")
			}
		} catch {
			preconditionFailure("testWave3ArcFidelityBehaviors failed: \(error)")
		}
	}

	static func testEmptyStageAndSplitPaneSpaceThemedBackdrop() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		UIMockSDK.reset()
		let mintTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.14, green: 0.84, blue: 0.56)],
			intensityFactor: 0.5,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)
		let lavenderTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.84, green: 0.84, blue: 0.96)],
			intensityFactor: 0.5,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			let initial = try store.loadSnapshot()
			let profile = initial.profiles[0]

			var api = UIMockSDK.makeAPI()
			try withUnsafePointer(to: &api) { apiPtr in
				let coordinator = BrowserSessionCoordinator(api: apiPtr, store: store, showWindow: false)
				defer { coordinator.stop() }
				let layout = coordinator.layout
				layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
				layout.layoutSubtreeIfNeeded()

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: profileHandle)

				let mintSpace = try coordinator.createSpace(
					profileID: profile.id,
					name: "Work",
					iconName: "",
					theme: mintTheme
				)
				coordinator.switchToSpace(mintSpace.id)

				// Empty themed Space displays Space-tinted backdrop instead of opaque dark stage box.
				precondition(layout.stage.activeTheme == mintTheme, "empty stage must track active Space theme")
				precondition(layout.stage.showsEmptyBackdrop, "empty Space with no attached web view must show empty backdrop")
				precondition(!layout.stage.emptyBackdropGradient.isHidden, "empty stage gradient layer must be visible")
				precondition(!layout.stageShadowView.isHidden && (layout.stageShadowView.layer?.shadowOpacity ?? 0) > 0,
				             "empty stage must keep subtle outer stage shadow visible")
				let expectedMintColors = BrowserAppearance.emptyStageBackdropColors(
					for: mintTheme,
					effectiveAppearance: layout.stage.effectiveAppearance
				)
				precondition(
					(layout.stage.emptyBackdropGradient.colors as? [CGColor]) == expectedMintColors,
					"empty stage backdrop colors must reflect active Space theme"
				)

				// Live theme preview updates empty stage backdrop immediately.
				coordinator.sidebarPreviewTheme(lavenderTheme)
				let expectedLavenderColors = BrowserAppearance.emptyStageBackdropColors(
					for: lavenderTheme,
					effectiveAppearance: layout.stage.effectiveAppearance
				)
				precondition(
					(layout.stage.emptyBackdropGradient.colors as? [CGColor]) == expectedLavenderColors,
					"previewing theme must update empty stage backdrop immediately"
				)
				coordinator.sidebarPreviewTheme(nil)
				precondition(
					(layout.stage.emptyBackdropGradient.colors as? [CGColor]) == expectedMintColors,
					"clearing theme preview must restore Space empty stage backdrop"
				)

				// Opening a real tab attaches a live web view and restores normal stage behavior.
				UIMockSDK.emitOpenURL("https://example.com/")
				let realTab = coordinator.activeItem
				precondition(realTab != nil)
				precondition(!layout.stage.showsEmptyBackdrop, "attached live tab must hide empty backdrop")
				precondition(layout.stage.emptyBackdropGradient.isHidden, "empty backdrop gradient must be hidden over live page")
				precondition(!layout.stageShadowView.isHidden, "outer stage shadow must restore for live page")

				// Creating a New Split keeps the loaded pane visible and renders themed empty backdrop on the blank pane.
				let splitTab = coordinator.createNewSplitPane()
				precondition(splitTab != nil && layout.stage.isSplitMode)
				let loadedPane = layout.stage.paneView(for: realTab!.id)!
				let blankPane = layout.stage.paneView(for: splitTab!.id)!
				precondition(!loadedPane.showsEmptyBackdrop && !loadedPane.webHostView.isHidden && loadedPane.emptyBackdropGradient.isHidden,
				             "loaded split pane must display live web view unobstructed")
				precondition(blankPane.showsEmptyBackdrop && blankPane.webHostView.isHidden && !blankPane.emptyBackdropGradient.isHidden,
				             "blank about:blank split pane must display Space-tinted empty backdrop")
				precondition(
					(blankPane.emptyBackdropGradient.colors as? [CGColor]) == expectedMintColors,
					"blank split pane backdrop must reflect active Space theme"
				)
			}
		} catch {
			preconditionFailure("testEmptyStageAndSplitPaneSpaceThemedBackdrop failed: \(error)")
		}
	}

	static func testBatch3ArcSidebarVisualsFolderPreviewAndContextMenus() {
		// 1. Adaptive Favorites column count (max 3 columns) and live drag reflow gap slots
		precondition(SidebarFavoritesGridView.columnCount(for: 170) == 2)
		precondition(SidebarFavoritesGridView.columnCount(for: 240) == 3)
		precondition(SidebarFavoritesGridView.columnCount(for: 310) == 3)

		let fav1 = SidebarFavoriteItem(id: UUID(), title: "One", urlString: "https://one.example/")
		let fav2 = SidebarFavoriteItem(id: UUID(), title: "Two", urlString: "https://two.example/")
		let fav3 = SidebarFavoriteItem(id: UUID(), title: "Three", urlString: "https://three.example/")
		let restingSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [fav1, fav2, fav3],
			draggedItemID: nil,
			dropTarget: nil
		)
		precondition(restingSlots.map(\.id) == [fav1.id.uuidString, fav2.id.uuidString, fav3.id.uuidString])

		let reflowedSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [fav1, fav2, fav3],
			draggedItemID: fav1.id,
			dropTarget: .after(fav2.id)
		)
		precondition(
			reflowedSlots.map(\.id) == [fav2.id.uuidString, fav1.id.uuidString, fav3.id.uuidString],
			"dragging a favorite over another favorite must reflow into the target slot while keeping its view identity alive"
		)
		if case .item(let movedFav, let isDraggedPlaceholder) = reflowedSlots[1] {
			precondition(movedFav.id == fav1.id && isDraggedPlaceholder)
		} else {
			preconditionFailure("reordered favorite must render in placeholder state under its own identity")
		}

		let externalDropSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [fav1, fav2],
			draggedItemID: UUID(),
			dropTarget: .before(fav2.id)
		)
		precondition(
			externalDropSlots.map(\.id) == [fav1.id.uuidString, "favorite-drop-placeholder", fav2.id.uuidString],
			"dragging a non-favorite tab over Favorites must insert a live reflow gap"
		)

		// 2. Folder preview filtering & full relative age text
		let referenceNow = Date(timeIntervalSince1970: 1_760_000_000)
		precondition(SidebarFolderPreviewLogic.relativeAgeText(for: referenceNow.addingTimeInterval(-10), relativeTo: referenceNow) == "Just now")
		let threeWeeksAgo = SidebarFolderPreviewLogic.relativeAgeText(
			for: referenceNow.addingTimeInterval(-21 * 86_400),
			relativeTo: referenceNow
		)
		precondition(threeWeeksAgo.contains("week"), "folder preview age text must use full relative units (got \(threeWeeksAgo))")

		let previewTabA = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Signals, Patterns, Waves",
			urlString: "https://video.example/signals",
			createdAt: referenceNow.addingTimeInterval(-60 * 86_400)
		)
		let previewTabB = SidebarTreeNode(
			id: UUID(),
			kind: .tab,
			title: "Developer Platform",
			urlString: "https://unkey.example/docs",
			createdAt: referenceNow.addingTimeInterval(-30 * 86_400)
		)
		let nestedSub = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Sub",
			isCollapsed: true,
			children: [previewTabB]
		)
		let rootFolder = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Research",
			isCollapsed: true,
			children: [previewTabA, nestedSub]
		)
		precondition(SidebarFolderPreviewLogic.flattenedTabs(in: rootFolder).map(\.id) == [previewTabA.id, previewTabB.id])
		precondition(SidebarFolderPreviewLogic.filteredTabs(in: rootFolder, matching: "unkey").map(\.id) == [previewTabB.id])
		precondition(SidebarFolderPreviewLogic.filteredTabs(in: rootFolder, matching: "SIGNALS").map(\.id) == [previewTabA.id])

		// 3. End-to-end collapsed folder preview overlay & real context menu actions
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("batch3.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceExplore = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "globe", theme: .forest, sortOrder: 0)
		let spaceWork = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 1)

		let favRecord = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Gemini",
			anchorURL: "https://gemini.google.com/?utm_source=test",
			currentURL: "https://gemini.google.com/app",
			sortOrder: 0
		)
		let collapsedFolder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceExplore.id,
			section: .pinned,
			kind: .folder,
			title: "Resources",
			isCollapsed: true,
			sortOrder: 0
		)
		let folderChild1 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceExplore.id,
			parentFolderID: collapsedFolder.id,
			section: .pinned,
			kind: .tab,
			title: "Design Guide",
			anchorURL: "https://design.example/guide?utm_medium=social",
			sortOrder: 0
		)
		let folderChild2 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceExplore.id,
			parentFolderID: collapsedFolder.id,
			section: .pinned,
			kind: .tab,
			title: "Typography",
			anchorURL: "https://type.example/handbook",
			sortOrder: 1
		)
		let todayTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceExplore.id,
			section: .today,
			kind: .tab,
			title: "Today Article",
			currentURL: "https://news.example/story?utm_campaign=feed",
			sortOrder: 0
		)

		var seededExplore = spaceExplore
		seededExplore.activeItemID = todayTab.id

		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [seededExplore, spaceWork],
				items: [favRecord, collapsedFolder, folderChild1, folderChild2, todayTab],
				setActiveSpaceID: seededExplore.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					clipboard: clipboard
				)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let layout = coordinator.layout
				layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
				layout.layoutSubtreeIfNeeded()
				let model = layout.sidebar.model

				// Collapsed folder hover preview opens flush to the right of sidebar & filters + activates tabs
				model.presentFolderPreviewImmediately(folderID: collapsedFolder.id, rowMidYFromTop: 260)
				precondition(!layout.folderPreviewOverlay.isHidden)
				precondition(
					layout.folderPreviewOverlay.panelFrame.minX >= layout.sidebar.frame.maxX,
					"collapsed folder hover preview must appear to the right of the sidebar"
				)
				precondition(layout.folderPreviewOverlay.previewModel.tabs.map(\.id) == [folderChild1.id, folderChild2.id])
				layout.folderPreviewOverlay.previewModel.query = "type"
				precondition(layout.folderPreviewOverlay.previewModel.filteredTabs.map(\.id) == [folderChild2.id])
				precondition(coordinator.handleEscapeKey(), "Escape must dismiss folder hover preview")
				precondition(layout.folderPreviewOverlay.isHidden && model.hoveredFolderPreview == nil)

				// Copy Link & Copy All Links clean tracking parameters
				model.copyItemLink(todayTab.id)
				precondition(clipboard.copiedStrings.last == "https://news.example/story")
				precondition(clipboard.string == "https://news.example/story")
				model.copyFolderLinks(collapsedFolder.id)
				precondition(clipboard.copiedStrings.last == "https://design.example/guide\nhttps://type.example/handbook")
				precondition(clipboard.string == "https://design.example/guide\nhttps://type.example/handbook")

				// Change Icon & Edit Pinned URL persist to SQLite and project to SidebarViewModel
				model.updateItemIcon(favRecord.id, iconName: "sparkles")
				precondition(model.favorite(for: favRecord.id)?.iconName == "sparkles")
				model.updateItemIcon(favRecord.id, iconName: nil)
				precondition(model.favorite(for: favRecord.id)?.iconName == nil)

				model.setAnchorURL(favRecord.id, anchorURL: "gemini.google.com/custom")
				precondition(model.favorite(for: favRecord.id)?.anchorURL == "https://gemini.google.com/custom")

				// Duplicate tab & Duplicate folder subtree
				model.duplicateItem(folderChild1.id)
				precondition(model.node(for: collapsedFolder.id)?.children.count == 3)
				model.duplicateItem(collapsedFolder.id)
				precondition(model.pinnedNodes.filter { $0.kind == .folder && $0.title == "Resources" }.count == 2)
				let duplicatedFolder = model.pinnedNodes.first { $0.kind == .folder && $0.id != collapsedFolder.id }!
				precondition(duplicatedFolder.children.count == 3, "duplicating a folder must deep-copy its children")

				// New Nested Folder auto-expands collapsed parent and sets pendingRenameItemID
				model.createNestedFolderAndRename(parentFolderID: collapsedFolder.id)
				precondition(model.node(for: collapsedFolder.id)?.isCollapsed == false)
				precondition(model.pendingRenameItemID != nil)
				model.pendingRenameItemID = nil

				// Open in Split View joins active Today tab with pinned tab
				model.openInSplitView(folderChild2.id)
				precondition(layout.stage.isSplitMode, "Open in Split View must enter split mode with the active tab")

				// Export Space into Folder copies pinned items into destination Space
				model.exportSpaceIntoFolder(spaceExplore.id, targetSpaceID: spaceWork.id)
				let exportedFolder = coordinator.snapshot.items.first {
					$0.spaceID == spaceWork.id && $0.kind == .folder && $0.title == "Explore"
				}
				precondition(exportedFolder != nil, "Export Space into Folder must create a folder in destination Space")

				// Turn Folder into Space moves duplicated folder children into a new Space and switches to it
				model.turnFolderIntoSpace(duplicatedFolder.id)
				precondition(coordinator.activeSpace?.name == "Resources")
				precondition(coordinator.snapshot.items.first(where: { $0.id == duplicatedFolder.id }) == nil)
				precondition(
					model.pinnedNodes.count == 3,
					"Turn Folder into Space must move folder children into the new Space's pinned section"
				)

				// Remove Favorite deletes favorite cleanly
				model.removeFavoriteItem(favRecord.id)
				precondition(model.favorite(for: favRecord.id) == nil)
				precondition(coordinator.snapshot.items.first(where: { $0.id == favRecord.id }) == nil)
			}
		} catch {
			preconditionFailure("testBatch3ArcSidebarVisualsFolderPreviewAndContextMenus failed: \(error)")
		}
	}

	static func testSpatialDragProgressionFolderPreviewFixesAndStoreIntegrity() {
		// 1. Dynamic Favorites column count (full-width for 1, 2 cols for 2 & 4, max 3 cols for 3, 5+)
		precondition(SidebarFavoritesGridView.columnCount(for: 1, containerWidth: 240) == 1)
		precondition(SidebarFavoritesGridView.columnCount(for: 2, containerWidth: 240) == 2)
		precondition(SidebarFavoritesGridView.columnCount(for: 3, containerWidth: 240) == 3)
		precondition(SidebarFavoritesGridView.columnCount(for: 6, containerWidth: 240) == 3)
		precondition(SidebarFavoritesGridView.columnCount(for: 7, containerWidth: 240) == 3,
		             "7+ favorites at standard sidebar width must remain capped at 3 columns")
		precondition(SidebarFavoritesGridView.columnCount(for: 1, containerWidth: 310) == 1)
		precondition(SidebarFavoritesGridView.columnCount(for: 2, containerWidth: 310) == 2)
		precondition(SidebarFavoritesGridView.columnCount(for: 8, containerWidth: 310) == 3,
		             "8 favorites at wide sidebar width must remain capped at 3 columns")

		// Single grid-level DropDelegate math: 6 existing favorites + 1 external dragged tab = 7 slots (3 cols, 3 rows)
		let sixFavs = (0..<6).map { idx in
			SidebarFavoriteItem(id: UUID(), title: "Fav\(idx)", urlString: "https://fav\(idx).example/")
		}
		let externalTabID = UUID()
		let firstSlotTarget = SidebarFavoritesGridView.dropTarget(
			at: CGPoint(x: 15, y: 20),
			containerWidth: 240,
			favorites: sixFavs,
			draggedItemID: externalTabID
		)
		precondition(firstSlotTarget == .before(sixFavs[0].id))
		let sevenSlotFrames = SidebarFavoritesGridView.slotFrames(count: 7, containerWidth: 240)
		let seventhSlotTarget = SidebarFavoritesGridView.dropTarget(
			at: CGPoint(x: sevenSlotFrames[6].midX, y: sevenSlotFrames[6].midY),
			containerWidth: 240,
			favorites: sixFavs,
			draggedItemID: externalTabID
		)
		precondition(seventhSlotTarget == .endOfSection(.favorite, parentFolderID: nil))

		// 2. End-to-end spatial drag, hover preview fixes, Today context menu, and store integrity
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("spatial-dnd.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let spaceOne = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "sparkles", theme: .forest, sortOrder: 0)
		let spaceTwo = SpaceRecord(profileID: profile.id, name: "Work", iconName: "", theme: .ocean, sortOrder: 1)

		let folderInSpaceTwo = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			section: .pinned,
			kind: .folder,
			title: "Projects",
			isCollapsed: true,
			sortOrder: 0
		)
		let projTab1 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			parentFolderID: folderInSpaceTwo.id,
			section: .pinned,
			kind: .tab,
			title: "Roadmap",
			anchorURL: "https://roadmap.example/",
			sortOrder: 0
		)
		let projTab2 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			parentFolderID: folderInSpaceTwo.id,
			section: .pinned,
			kind: .tab,
			title: "Specs",
			anchorURL: "https://specs.example/",
			sortOrder: 1
		)
		let projTab3 = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			parentFolderID: folderInSpaceTwo.id,
			section: .pinned,
			kind: .tab,
			title: "Design Notes",
			anchorURL: "https://design.example/",
			sortOrder: 2
		)
		let todayA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			section: .today,
			kind: .tab,
			title: "Alpha",
			currentURL: "https://alpha.example/",
			sortOrder: 0
		)
		let todayB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			section: .today,
			kind: .tab,
			title: "Beta",
			currentURL: "https://beta.example/",
			sortOrder: 1
		)
		let todayC = SidebarItemRecord(
			profileID: profile.id,
			spaceID: spaceTwo.id,
			section: .today,
			kind: .tab,
			title: "Gamma",
			currentURL: "https://gamma.example/",
			sortOrder: 2
		)

		var seededSpaceTwo = spaceTwo
		seededSpaceTwo.activeItemID = todayA.id

		UIMockSDK.reset()
		var api = UIMockSDK.makeAPI()
		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [spaceOne, seededSpaceTwo],
				items: [folderInSpaceTwo, projTab1, projTab2, projTab3, todayA, todayB, todayC],
				setActiveSpaceID: seededSpaceTwo.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				UIMockSDK.emitProfileReady(profile: pHandle)

				let layout = coordinator.layout
				layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
				layout.layoutSubtreeIfNeeded()
				let model = layout.sidebar.model

				// A. Spatial drag progression with 0 Favorites:
				// Starting drag does NOT expand empty Favorites drop zone.
				let dragProvider = model.beginDrag(todayA.id)
				precondition(!model.shouldShowEmptyFavoritesDropZone,
				             "dragging a Today tab with 0 Favorites must NOT immediately expand Favorites drop zone")

				// Dragging onto Space header highlights Space header and keeps Favorites collapsed.
				precondition(model.canDrop(todayA.id, at: .spaceHeader))
				model.setDropTarget(.spaceHeader)
				precondition(model.dropTarget == .spaceHeader && !model.shouldShowEmptyFavoritesDropZone)

				// Dragging up into header Favorites trigger zone expands empty Favorites drop zone.
				model.favoritesHeaderDragChanged(active: true)
				precondition(model.shouldShowEmptyFavoritesDropZone,
				             "dragging into upper Favorites trigger zone must expand empty Favorites drop zone")
				precondition(model.dropTarget == .endOfSection(.favorite, parentFolderID: nil))

				// Moving back down to Space header keeps empty Favorites drop zone open (no 120pt whiplash)
				// while switching active drop target to .spaceHeader; dropping collapses it cleanly.
				model.setDropTarget(.spaceHeader)
				precondition(model.shouldShowEmptyFavoritesDropZone && model.dropTarget == .spaceHeader,
				             "moving from empty Favorites to Space header must not immediately collapse 120pt out from under the cursor")

				// Dropping on Space header pins tab to index 0.
				precondition(model.acceptDrop(providers: [dragProvider], target: .spaceHeader))
				model.endDragSession(cancelled: false)
				let pinDeadline = Date(timeIntervalSinceNow: 1)
				while model.hasActiveDrag && Date() < pinDeadline {
					RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				let pinnedA = coordinator.snapshot.items.first(where: { $0.id == todayA.id })!
				precondition(pinnedA.section == .pinned && pinnedA.sortOrder == 0 && pinnedA.spaceID == spaceTwo.id)

				// B. Non-first-Space Favorite demotion: promote to Favorite and demote while Space 2 is active.
				model.promoteToFavorite(todayA.id)
				precondition(model.favorites.map(\.id) == [todayA.id])
				model.demoteFromFavorite(todayA.id, toSection: .pinned, parentFolderID: folderInSpaceTwo.id)
				let demotedA = coordinator.snapshot.items.first(where: { $0.id == todayA.id })!
				precondition(
					demotedA.section == .pinned && demotedA.spaceID == spaceTwo.id && demotedA.parentFolderID == folderInSpaceTwo.id,
					"demoting a Favorite while Space 2 is active must target Space 2, not Space 1"
				)

				// C. removeFavoriteItem records a single real undoable patch that restores and re-removes cleanly.
				model.promoteToFavorite(todayA.id)
				let undoCountBeforeRemove = coordinator.undoStack.undoCount
				model.removeFavoriteItem(todayA.id)
				precondition(model.favorites.isEmpty)
				precondition(coordinator.undoStack.undoCount == undoCountBeforeRemove + 1,
				             "removeFavoriteItem must record one undoable Remove Favorite patch")
				precondition(coordinator.undoWorkspaceAction())
				precondition(model.favorites.map(\.id) == [todayA.id])
				precondition(coordinator.redoWorkspaceAction())
				precondition(model.favorites.isEmpty)

				// D. Collapsed folder hover preview: real PreferenceKey geometry, auto-focus search field
				// on open, dynamic height on filter, hover-out dismiss with focus cleanup, and unpinned hide dismiss.
				model.updateFolderRowFrames([folderInSpaceTwo.id: CGRect(x: 6, y: 240, width: 220, height: 36)])
				precondition(model.folderRowMidY(for: folderInSpaceTwo.id) == 258)
				model.presentFolderPreviewImmediately(folderID: folderInSpaceTwo.id)
				precondition(!layout.folderPreviewOverlay.isHidden)
				precondition(layout.folderPreviewOverlay.isSearchFieldFocused,
				             "hovering open a collapsed folder preview must automatically focus its search field")
				let fullHeight = layout.folderPreviewOverlay.panelFrame.height
				layout.folderPreviewOverlay.previewModel.query = "Spec"
				let filteredHeight = layout.folderPreviewOverlay.panelFrame.height
				precondition(filteredHeight < fullHeight,
				             "filtering collapsed folder preview must dynamically shrink overlay height")

				// Live theme changes while folder preview is visible must refresh overlay surface polarity.
				let previousTheme = layout.activeTheme
				let darkTheme = SpaceTheme(style: .solid, colors: [ThemeColorRGBA(red: 0.10, green: 0.12, blue: 0.16)], appearance: "dark")
				layout.applyTheme(darkTheme, animated: false)
				precondition(layout.folderPreviewOverlay.previewModel.colors.isDark,
				             "applyTheme(dark) must refresh visible folderPreviewOverlay to dark surface")
				let lightTheme = SpaceTheme(style: .solid, colors: [ThemeColorRGBA(red: 0.94, green: 0.95, blue: 0.97)], appearance: "light")
				layout.applyTheme(lightTheme, animated: false)
				precondition(!layout.folderPreviewOverlay.previewModel.colors.isDark,
				             "applyTheme(light) must refresh visible folderPreviewOverlay to light surface")
				layout.applyTheme(previousTheme, animated: false)

				// Leaving both folder row and preview card dismisses cleanly even while search field was auto-focused.
				model.folderPreviewCardHoverChanged(false)
				let previewDismissDeadline = Date(timeIntervalSinceNow: 2.0)
				while (model.hoveredFolderPreview != nil || !layout.folderPreviewOverlay.isHidden) && Date() < previewDismissDeadline {
					RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				precondition(model.hoveredFolderPreview == nil && layout.folderPreviewOverlay.isHidden && !layout.folderPreviewOverlay.isSearchFieldFocused,
				             "leaving collapsed folder preview must dismiss and release search field focus cleanly")

				// Re-open and confirm hiding an unpinned sidebar also dismisses collapsed folder hover preview cleanly.
				model.presentFolderPreviewImmediately(folderID: folderInSpaceTwo.id)
				precondition(!layout.folderPreviewOverlay.isHidden)
				var hiddenPresentation = layout.presentation
				hiddenPresentation.pinned = false
				hiddenPresentation.hasActiveTab = true
				hiddenPresentation.setHovered(false)
				layout.apply(hiddenPresentation, animated: false)
				precondition(layout.folderPreviewOverlay.isHidden && model.hoveredFolderPreview == nil,
				             "hiding an unpinned sidebar must dismiss collapsed folder preview")
				var restoredPresentation = layout.presentation
				restoredPresentation.pinned = true
				layout.apply(restoredPresentation, animated: false)

				// E. Today Move to > Space menu helpers + Archive Tabs Below + Undo.
				let allSpaces = model.sameProfileSpaces()
				precondition(allSpaces.map(\.id) == [spaceOne.id, spaceTwo.id])
				let dotIcon = SidebarSpaceMenuIconImage.image(for: allSpaces[1])
				precondition(dotIcon.size.width > 0 && dotIcon.size.height > 0)
				precondition(model.hasTodayTabsBelow(todayB.id))
				precondition(!model.hasTodayTabsBelow(todayC.id))
				model.archiveTabsBelow(todayB.id)
				precondition(coordinator.snapshot.items.first(where: { $0.id == todayC.id }) == nil)
				precondition(coordinator.snapshot.items.first(where: { $0.id == todayB.id }) != nil)
				precondition(coordinator.undoWorkspaceAction(), "Archive Tabs Below must support Undo")
				precondition(coordinator.snapshot.items.first(where: { $0.id == todayC.id }) != nil)

				// F. exportSpaceIntoFolder includes Today tabs and uses standard folder icon atomically.
				let exported = coordinator.exportSpaceIntoFolder(spaceTwo.id, targetSpaceID: spaceOne.id)
				precondition(exported != nil && exported?.iconName == "folder",
				             "exportSpaceIntoFolder must create a folder using the folder icon")
				let exportedChildren = coordinator.snapshot.items.filter { $0.parentFolderID == exported?.id }
				precondition(exportedChildren.contains(where: { $0.title == "Projects" && $0.kind == .folder }),
				             "exportSpaceIntoFolder must include Pinned folders")
				precondition(exportedChildren.contains(where: { $0.title == "Beta" && $0.anchorURL == "https://beta.example/" }),
				             "exportSpaceIntoFolder must include Today tabs with anchorURL set")
				precondition(exportedChildren.contains(where: { $0.title == "Gamma" && $0.anchorURL == "https://gamma.example/" }))

				// G. Today Tidy folder guards (create nested folder, duplicate, turn into space, move to space, drag into pinned).
				let tidyResult = try! store.tidyTodayTabs(
					spaceID: spaceTwo.id,
					groups: [(folderTitle: "Grouped", itemIDs: [todayB.id, todayC.id])]
				)
				try! coordinator.reloadSnapshot()
				coordinator.refresh()
				let tidyFolderID = tidyResult.createdFolderIDs[0]
				var threwOnNestedInTidy = false
				do {
					_ = try coordinator.createFolder(title: "Invalid", spaceID: spaceTwo.id, parentFolderID: tidyFolderID)
				} catch {
					threwOnNestedInTidy = true
				}
				precondition(threwOnNestedInTidy, "creating a nested folder inside a Today Tidy folder must throw")
				precondition(coordinator.duplicateItem(tidyFolderID) == nil, "duplicating a Today Tidy folder must be rejected")
				precondition(coordinator.turnFolderIntoSpace(tidyFolderID) == nil, "turning a Today Tidy folder into a Space must be rejected")
				coordinator.moveItemToSpace(tidyFolderID, spaceID: spaceOne.id, section: .pinned)
				precondition(coordinator.snapshot.items.first(where: { $0.id == tidyFolderID })?.spaceID == spaceTwo.id,
				             "moving a Today Tidy folder to another Space must be rejected")
				_ = model.beginDrag(tidyFolderID)
				precondition(!model.canDrop(tidyFolderID, at: .spaceHeader), "Today Tidy folder must not drop into Pinned")
				precondition(!model.canDrop(tidyFolderID, at: .intoFolder(folderInSpaceTwo.id)))
				model.finishDrag()
			}
		} catch {
			preconditionFailure("testSpatialDragProgressionFolderPreviewFixesAndStoreIntegrity failed: \(error)")
		}
	}

	static func testReviewRegressionFixesForDragHistoryPopoversAndThemeHarmony() {
		// 1. Dragged Favorite keeps its view identity in displaySlots; external tab gets .placeholder.
		let favA = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/")
		let favB = SidebarFavoriteItem(id: UUID(), title: "Docs", urlString: "https://docs.example/")
		let favC = SidebarFavoriteItem(id: UUID(), title: "Chat", urlString: "https://chat.example/")
		let reorderSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [favA, favB, favC],
			draggedItemID: favA.id,
			dropTarget: .before(favC.id)
		)
		precondition(reorderSlots.map(\.id) == [favB.id.uuidString, favA.id.uuidString, favC.id.uuidString],
		             "reordering a Favorite must keep the dragged Favorite's view identity in place")
		if case .item(let slotFav, let isPlaceholder) = reorderSlots[1] {
			precondition(slotFav.id == favA.id && isPlaceholder)
		} else {
			preconditionFailure("dragged Favorite slot must remain .item(..., isDraggedPlaceholder: true)")
		}

		let externalID = UUID()
		let externalSlots = SidebarFavoritesGridView.displaySlots(
			favorites: [favA, favB],
			draggedItemID: externalID,
			dropTarget: .before(favB.id)
		)
		precondition(externalSlots.map(\.id) == [favA.id.uuidString, "favorite-drop-placeholder", favB.id.uuidString],
		             "dragging an external tab into Favorites must insert .placeholder slot")

		// 2. @Published draggedItemID, RunLoop.Mode.common collapse timer during .eventTracking,
		// targetForTopOfToday() for SidebarNewTabRowView, and previewOpenTimer library guard.
		let vm = SidebarViewModel()
		vm.favoritesZoneCollapseDelay = 0.03
		let spaceID = UUID()
		let folderNode = SidebarTreeNode(
			id: UUID(),
			kind: .folder,
			title: "Collapsed",
			isCollapsed: true,
			section: .pinned,
			children: [SidebarTreeNode(id: UUID(), kind: .tab, title: "Child", urlString: "https://child.example/", section: .pinned)]
		)
		let pinNode = SidebarTreeNode(id: UUID(), kind: .tab, title: "Pin", urlString: "https://pin.example/", section: .pinned)
		let today1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today 1", urlString: "https://t1.example/", section: .today)
		let today2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Today 2", urlString: "https://t2.example/", section: .today)
		var snap = SidebarSnapshot()
		snap.activeSpaceID = spaceID
		snap.pinnedNodes = [folderNode, pinNode]
		snap.todayNodes = [today1, today2]
		vm.update(snap)

		var publishedDragIDs: [UUID?] = []
		let cancellable = vm.$draggedItemID.dropFirst().sink { publishedDragIDs.append($0) }
		_ = vm.beginDrag(pinNode.id)
		precondition(publishedDragIDs == [pinNode.id], "draggedItemID must be @Published")
		precondition(vm.targetForTopOfToday() == .before(today1.id),
		             "dragging a Pinned tab over New Tab row must target top of Today")

		// Reveal empty Favorites, exit during .eventTracking mode, confirm RunLoop.Mode.common timer fires.
		vm.favoritesHeaderDragChanged(active: true)
		precondition(vm.shouldShowEmptyFavoritesDropZone)
		vm.favoritesHeaderDragChanged(active: false)
		let trackingDeadline = Date(timeIntervalSinceNow: 2.0)
		while vm.shouldShowEmptyFavoritesDropZone && Date() < trackingDeadline {
			RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(!vm.shouldShowEmptyFavoritesDropZone,
		             "favoritesZoneCollapseTimer must fire in RunLoop.Mode.eventTracking")

		// Leaving Space header after revealing empty Favorites also collapses on timer without whiplash.
		vm.favoritesHeaderDragChanged(active: true)
		vm.setDropTarget(.spaceHeader)
		precondition(vm.shouldShowEmptyFavoritesDropZone && vm.dropTarget == .spaceHeader)
		vm.clearDropTargetIfMatches { $0 == .spaceHeader }
		let leaveDeadline = Date(timeIntervalSinceNow: 2.0)
		while vm.shouldShowEmptyFavoritesDropZone && Date() < leaveDeadline {
			RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(!vm.shouldShowEmptyFavoritesDropZone)
		vm.finishDrag()
		precondition(publishedDragIDs == [pinNode.id, nil])
		cancellable.cancel()

		// Dragging first Today tab onto New Tab row returns nil; dragging second targets before first; folder returns nil.
		_ = vm.beginDrag(today1.id)
		precondition(vm.targetForTopOfToday() == nil)
		vm.finishDrag()
		_ = vm.beginDrag(today2.id)
		precondition(vm.targetForTopOfToday() == .before(today1.id))
		vm.finishDrag()
		_ = vm.beginDrag(folderNode.id)
		precondition(vm.targetForTopOfToday() == nil, "folders must not target Today via New Tab row")
		vm.finishDrag()

		// previewOpenTimer must not open folder hover preview if Library opened before the 0.24s delay expired.
		vm.folderRowHoverChanged(folderID: folderNode.id, isCollapsed: true, hovered: true, rowMidYFromTop: 180)
		vm.isLibraryPresented = true
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.30))
		precondition(vm.hoveredFolderPreview == nil,
		             "previewOpenTimer must be suppressed when Library is presented")
		vm.isLibraryPresented = false

		// 3. Create a Space effectiveTheme matches active Space contrast until a preview theme is set.
		let darkSpaceTheme = SpaceTheme(style: .solid, colors: [ThemeColorRGBA(red: 0.10, green: 0.12, blue: 0.16)], appearance: "dark")
		let lightSpaceTheme = SpaceTheme(style: .solid, colors: [ThemeColorRGBA(red: 0.94, green: 0.95, blue: 0.97)], appearance: "light")
		precondition(
			SidebarCreateSpaceView.effectiveTheme(previewedTheme: nil, activeTheme: darkSpaceTheme) == darkSpaceTheme,
			"Create a Space must follow active Space theme polarity when no preview theme is set"
		)
		precondition(
			SidebarCreateSpaceView.effectiveTheme(previewedTheme: lightSpaceTheme, activeTheme: darkSpaceTheme) == lightSpaceTheme,
			"Create a Space must follow previewedTheme once user selects a theme"
		)
		precondition(
			SidebarCreateSpaceView.presentationDuration > 0.15 && SidebarCreateSpaceView.presentationDuration <= 0.35,
			"Create a Space must define a crisp horizontal slide presentation duration"
		)

		// 3b. Bottom-right '+' popover stays strictly inside sidebar width, aligns caret over '+'/'×',
		//     rotates '+' 45deg cleanly without box chrome, and dismisses on beginCreateSpace/dismissAllPopovers.
		let standardPopoverWidth = SidebarPlusActionPopover.resolvedWidth(sidebarWidth: 280)
		precondition(
			standardPopoverWidth == SidebarPlusActionPopover.preferredWidth &&
			standardPopoverWidth <= 280 - SidebarAppearance.outerHorizontalPadding * 2,
			"plus popover must fit strictly inside sidebar width without spilling over stage"
		)
		let narrowPopoverWidth = SidebarPlusActionPopover.resolvedWidth(sidebarWidth: 220)
		precondition(
			narrowPopoverWidth <= 220 - SidebarAppearance.outerHorizontalPadding * 2,
			"plus popover must clamp cleanly on minimum-width sidebar without overflowing right edge"
		)
		let caretX = SidebarPlusActionPopover.resolvedCaretCenterX(popoverWidth: standardPopoverWidth)
		precondition(
			abs(caretX - (standardPopoverWidth - 14)) < 0.01,
			"plus popover bottom-right caret must align directly above the 28pt '+'/'×' button center"
		)
		precondition(
			SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: false) == 0 &&
			SidebarPlusActionPopover.plusButtonRotationDegrees(isPresented: true) == 45,
			"bottom-right '+' button must smoothly rotate 45deg to '×' when popover opens"
		)
		precondition(
			ArcPlusMenuGlyph.allCases == [.newSpace, .newFolder, .newSplit, .newTab],
			"plus popover must expose Arc-matched icons for New Space, New Folder, New Split, and New Tab"
		)
		vm.isPlusPopoverPresented = true
		vm.beginCreateSpace()
		precondition(!vm.isPlusPopoverPresented && vm.isCreatingSpace,
		             "entering Create a Space must dismiss the plus popover")
		vm.cancelCreateSpace()
		vm.isPlusPopoverPresented = true
		vm.dismissAllPopovers()
		precondition(!vm.isPlusPopoverPresented, "dismissAllPopovers must close the plus popover")

		// 4. FolderPreviewOverlayView automatically focuses search input on hover-open and cleans up/restores focus on dismiss.
		let testWindow = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		let priorField = NSTextField(frame: NSRect(x: 16, y: 16, width: 120, height: 24))
		let previewOverlay = SidebarFolderPreviewOverlayView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
		testWindow.contentView?.addSubview(priorField)
		testWindow.contentView?.addSubview(previewOverlay)
		_ = testWindow.makeFirstResponder(priorField)
		previewOverlay.present(folder: folderNode, theme: .default, sidebarRightX: 240, rowMidYFromTop: 180)
		previewOverlay.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(previewOverlay.isSearchFieldFocused,
		             "presenting collapsed folder hover preview must automatically focus its search input field")
		// Escape / hover-out dismiss with restoreFocus restores priorField cleanly.
		previewOverlay.hide(restoreFocus: true)
		precondition(!previewOverlay.isSearchFieldFocused && previewOverlay.isHidden)
		let restoredDelegate = (testWindow.firstResponder as? NSTextView)?.delegate as? NSView
		precondition(testWindow.firstResponder === priorField || restoredDelegate === priorField,
		             "dismissing folder preview with restoreFocus must restore previousFirstResponder")
		// Re-open with non-text responder (simulating web view) -> auto-focuses search -> hover-out fires web focus restoration.
		let webPlaceholder = NSView(frame: NSRect(x: 240, y: 0, width: 400, height: 480))
		testWindow.contentView?.addSubview(webPlaceholder)
		_ = testWindow.makeFirstResponder(webPlaceholder)
		var didRestoreWebFocus = false
		previewOverlay.onDidDismissWithFocus = { didRestoreWebFocus = true }
		previewOverlay.present(folder: folderNode, theme: .default, sidebarRightX: 240, rowMidYFromTop: 180)
		previewOverlay.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(previewOverlay.isSearchFieldFocused,
		             "re-presenting folder preview must auto-focus search input again")
		previewOverlay.hide(restoreFocus: true)
		precondition(didRestoreWebFocus,
		             "hover-out or Escape dismissal from non-text responder must trigger web focus restoration")
		// Click-outside dismiss resigns focus without forcing focus back to previousFirstResponder.
		didRestoreWebFocus = false
		_ = testWindow.makeFirstResponder(priorField)
		previewOverlay.present(folder: folderNode, theme: .default, sidebarRightX: 240, rowMidYFromTop: 180)
		previewOverlay.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(previewOverlay.isSearchFieldFocused)
		previewOverlay.hide(restoreFocus: false)
		precondition(!previewOverlay.isSearchFieldFocused && !didRestoreWebFocus,
		             "click-outside dismiss must cleanly resign search focus without snapping focus back")
		let afterOutsideDelegate = (testWindow.firstResponder as? NSTextView)?.delegate as? NSView
		precondition(testWindow.firstResponder !== priorField && afterOutsideDelegate !== priorField)

		// 4b. Folder & pinned-section physical drawer layout + continuous ArcFolderIconView flap geometry.
		precondition(ArcCollapsibleDrawerLayout.resolvedHeight(naturalHeight: 120, progress: 0.0) == 0 &&
		             abs(ArcCollapsibleDrawerLayout.resolvedHeight(naturalHeight: 120, progress: 0.25) - 30) < 0.01 &&
		             abs(ArcCollapsibleDrawerLayout.resolvedHeight(naturalHeight: 120, progress: 0.5) - 60) < 0.01 &&
		             abs(ArcCollapsibleDrawerLayout.resolvedHeight(naturalHeight: 120, progress: 1.0) - 120) < 0.01,
		             "ArcCollapsibleDrawerLayout must linearly scale clipped drawer height from 0 to natural height")
		precondition(ArcCollapsibleDrawerLayout.resolvedChildOriginY(boundsMaxY: 30, naturalHeight: 120) == -90 &&
		             ArcCollapsibleDrawerLayout.resolvedChildOriginY(boundsMaxY: 120, naturalHeight: 120) == 0,
		             "ArcCollapsibleDrawerLayout must anchor child stack to bottom edge so rows slide out from behind header")
		let iconClosed = ArcFolderIconView.geometryMetrics(for: 0.0)
		let iconMid = ArcFolderIconView.geometryMetrics(for: 0.5)
		let iconOpen = ArcFolderIconView.geometryMetrics(for: 1.0)
		precondition(iconClosed.flapTopYFraction < iconMid.flapTopYFraction && iconMid.flapTopYFraction < iconOpen.flapTopYFraction &&
		             iconClosed.flapTopLeftXFraction < iconMid.flapTopLeftXFraction && iconMid.flapTopLeftXFraction < iconOpen.flapTopLeftXFraction &&
		             iconClosed.backRightXFraction > iconMid.backRightXFraction && iconMid.backRightXFraction > iconOpen.backRightXFraction,
		             "ArcFolderIconView must continuously interpolate front flap and back tab geometry between closed and open")
		// Collapsing pinned section or folder preserves cachedPinnedListEntries and cachedStructuralNodeIDs for smooth drawer animation.
		let drawerModel = SidebarViewModel()
		let pinnedChild = SidebarTreeNode(id: UUID(), kind: .tab, title: "Child", isLive: false, depth: 1, section: .pinned)
		let expandedFolder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Docs", isCollapsed: false, isLive: false, depth: 0, section: .pinned, children: [pinnedChild])
		let collapsedFolder = SidebarTreeNode(id: expandedFolder.id, kind: .folder, title: "Docs", isCollapsed: true, isLive: false, depth: 0, section: .pinned, children: [pinnedChild])
		drawerModel.update(SidebarSnapshot(pinnedNodes: [expandedFolder], isPinnedSectionCollapsed: false, animated: true))
		let structuralBefore = drawerModel.cachedStructuralNodeIDs
		drawerModel.update(SidebarSnapshot(pinnedNodes: [collapsedFolder], isPinnedSectionCollapsed: false, animated: true))
		precondition(drawerModel.cachedStructuralNodeIDs == structuralBefore &&
		             drawerModel.cachedPinnedListEntries.count == 1,
		             "collapsing a folder must preserve structural node IDs so ArcCollapsibleDrawer drives the animation cleanly")
		drawerModel.update(SidebarSnapshot(pinnedNodes: [expandedFolder], isPinnedSectionCollapsed: true, animated: true))
		precondition(drawerModel.cachedStructuralNodeIDs == structuralBefore &&
		             drawerModel.cachedPinnedListEntries.count == 1 &&
		             drawerModel.visiblePinnedNodes.isEmpty,
		             "collapsing the Space pinned section must keep pinned list entries mounted for smooth drawer collapse while reporting 0 visible pinned nodes")

		// 5. Custom emoji search injection restricted to single emoji grapheme clusters.
		let singleEmojiResults = SidebarIconPickerCatalog.searchEmojis(query: "🫧")
		precondition(singleEmojiResults.first?.emoji == "🫧",
		             "single custom emoji grapheme cluster must be injected at top of search results")
		let multiCharResults = SidebarIconPickerCatalog.searchEmojis(query: "🔥 fire")
		precondition(!multiCharResults.contains(where: { $0.emoji == "🔥 fire" }),
		             "multi-character query containing emoji must not be injected as a custom emoji entry")
		let doubleEmojiResults = SidebarIconPickerCatalog.searchEmojis(query: "😀😀")
		precondition(!doubleEmojiResults.contains(where: { $0.emoji == "😀😀" }),
		             "two-emoji string must not be injected as a single custom emoji entry")

		// 5b. Featured Arc Space icon grid (8x7 = 56 solid icons) & custom Arc vector icons.
		let featuredIcons = SidebarIconPickerCatalog.symbols(in: .featured)
		precondition(featuredIcons.count == 56,
		             "featured Space icon grid must contain the full 8x7 (56) Arc solid icon set")
		precondition(featuredIcons.first?.name == "star.fill" && featuredIcons.last?.name == "tram.fill",
		             "featured Space icon grid must match original Arc ordering from star.fill to tram.fill")
		for customIcon in ArcCustomSpaceIcon.allCases {
			precondition(SidebarIconPickerCatalog.isValidSystemSymbol(customIcon.rawValue),
			             "custom Arc Space icon \(customIcon.rawValue) must validate as a selectable icon symbol")
			precondition(featuredIcons.contains(where: { $0.name == customIcon.rawValue }),
			             "custom Arc Space icon \(customIcon.rawValue) must appear in the featured grid")
			let rendered = customIcon.renderTemplateNSImage(pointSize: 14)
			precondition(rendered.isTemplate && rendered.size == NSSize(width: 14, height: 14),
			             "custom Arc Space icon must render a 14pt template NSImage for menus")
		}
		let planetResults = SidebarIconPickerCatalog.searchSymbols(query: "saturn")
		precondition(planetResults.contains(where: { $0.name == ArcCustomSpaceIcon.planet.rawValue }),
		             "searching 'saturn' must surface the custom Arc ringed planet icon")
		let planetSpace = SidebarSpaceItem(
			id: UUID(),
			profileID: UUID(),
			profileName: "Default",
			name: "Explore",
			iconName: ArcCustomSpaceIcon.planet.rawValue,
			theme: .default,
			isActive: true
		)
		let planetMenuImage = SidebarSpaceMenuIconImage.image(for: planetSpace)
		precondition(planetMenuImage.isTemplate && planetMenuImage.size.width > 0,
		             "SidebarSpaceMenuIconImage must render custom Arc icons as template images")

		// 6. ThemeHarmony.addingStop preserves custom offsets when !isEven and seeds non-zero saturation on Gray presets.
		let chromaticPrimary = ThemeColorPoint(hue: 0.20, saturation: 0.75, brightness: 0.88)
		let customLink = ThemeHarmony.Link(hueOffset: 0.14, saturationOffset: -0.22, brightnessOffset: -0.05)
		let customHarmony = ThemeHarmony(links: [customLink])
		precondition(!customHarmony.isEven)
		let expandedCustom = customHarmony.addingStop(for: chromaticPrimary)
		precondition(expandedCustom.links.count == 2)
		precondition(expandedCustom.links[0] == customLink,
		             "adding a stop to a custom non-even harmony must preserve existing secondary stop offsets")
		precondition(abs(expandedCustom.links[1].hueOffset - 0.57) < 0.001,
		             "new stop on custom harmony must bisect the larger hue arc")

		let grayPrimary = ThemeColorPoint(ThemePresetCatalog.rgba(hex: "808080"))
		precondition(grayPrimary.saturation < 0.08)
		let grayAdded = ThemeHarmony().addingStop(for: grayPrimary)
		let graySecondary = grayAdded.secondaryColors(from: grayPrimary)
		precondition(graySecondary.count == 1 && graySecondary[0].saturation >= 0.5,
		             "adding a stop to a Gray preset must seed non-zero saturation so the handle is visible and grabbable")

		let blackPrimary = ThemeColorPoint(ThemePresetCatalog.rgba(hex: "000000"))
		let blackAdded = ThemeHarmony().addingStop(for: blackPrimary, fallbackBrightness: 0.62)
		let blackSecondary = blackAdded.secondaryColors(from: blackPrimary)
		precondition(blackSecondary.count == 1 && blackSecondary[0].saturation >= 0.5 && blackSecondary[0].brightness >= 0.5,
		             "adding a stop to a pure Black preset must lift saturation and brightness so handle is visible")

		// 7. BrowserAppearance.applyTheme preserves 1x contentsScale on non-Retina displays.
		let parent1x = CALayer()
		parent1x.contentsScale = 1.0
		let grad1x = CAGradientLayer()
		let noise1x = CALayer()
		noise1x.contentsScale = 2.0
		parent1x.addSublayer(grad1x)
		parent1x.addSublayer(noise1x)
		BrowserAppearance.applyTheme(
			BrowserAppearance.resolveTheme(.slate),
			gradientLayer: grad1x,
			noiseLayer: noise1x,
			animated: false
		)
		precondition(noise1x.contentsScale == 1.0,
		             "1x superlayer must keep noiseLayer.contentsScale at 1.0 instead of falling back to 2x main screen")

		let parent2x = CALayer()
		parent2x.contentsScale = 2.0
		let grad2x = CAGradientLayer()
		let noise2x = CALayer()
		noise2x.contentsScale = 1.0
		parent2x.addSublayer(grad2x)
		parent2x.addSublayer(noise2x)
		BrowserAppearance.applyTheme(
			BrowserAppearance.resolveTheme(.slate),
			gradientLayer: grad2x,
			noiseLayer: noise2x,
			animated: false
		)
		precondition(noise2x.contentsScale == 2.0,
		             "2x superlayer must set noiseLayer.contentsScale to 2.0")
	}
}

private enum UIMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 100
	static var liveTabs: Set<ri_handle> = []
	static var attachedHandle: ri_handle?
	static var omnibarCallback: (ri_omnibar_callback, UnsafeMutableRawPointer?)?
	static var queriedRequestID: UInt64 = 0
	static var acceptedTargetTab: ri_handle?
	static var failNextClose = false
	static var resignedFocusCount = 0
	static var createdURLs: [String] = []

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 100
		liveTabs.removeAll()
		attachedHandle = nil
		omnibarCallback = nil
		queriedRequestID = 0
		acceptedTargetTab = nil
		failNextClose = false
		resignedFocusCount = 0
		createdURLs.removeAll()
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitOpenURL(_ url: String) {
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_OPEN_URL_REQUESTED
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitNavigation(_ type: ri_event_type, profile: ri_handle, tab: ri_handle, url: String) {
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = type
			event.profile = profile
			event.tab = tab
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	@discardableResult
	static func emitPopup(profile: ri_handle, sourceTab: ri_handle, url: String) -> ri_handle {
		let handle = nextHandle
		nextHandle += 1
		liveTabs.insert(handle)
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_POPUP_CREATED
			event.profile = profile
			event.tab = sourceTab
			event.related_tab = handle
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
		return handle
	}

	static func emitDownload(
		profile: ri_handle,
		tab: ri_handle,
		downloadID: UInt64,
		url: String,
		filename: String,
		state: ri_download_state
	) {
		url.withCString { cURL in
			filename.withCString { cName in
				"/tmp/\(filename)".withCString { cPath in
					var dl = ri_download_data(
						download_id: downloadID,
						state: state,
						received_bytes: 64,
						total_bytes: 256,
						target_path: cPath,
						mime_type: nil,
						file_name: cName
					)
					withUnsafePointer(to: &dl) { dlPtr in
						var event = ri_event()
						event.struct_size = UInt32(MemoryLayout<ri_event>.size)
						event.type = RI_DOWNLOAD_UPDATED
						event.profile = profile
						event.tab = tab
						event.url = cURL
						event.download = dlPtr
						withUnsafePointer(to: &event) { callback?(context, $0) }
					}
				}
			}
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.set_event_callback = { callback, context in
			UIMockSDK.callback = callback
			UIMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, cb, ctx, outSession in
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			if let cb {
				UIMockSDK.omnibarCallback = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_query = { _, reqID, _, _, _ in
			UIMockSDK.queriedRequestID = reqID
			return RI_OK
		}
		api.omnibar_accept = { _, _, _, targetTab, outTab in
			UIMockSDK.acceptedTargetTab = targetTab
			outTab?.pointee = targetTab
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.tab_create = { _, rawURL, outTab in
			if let rawURL {
				UIMockSDK.createdURLs.append(String(cString: rawURL))
			}
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			UIMockSDK.liveTabs.insert(handle)
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			if UIMockSDK.failNextClose {
				UIMockSDK.failNextClose = false
				return RI_FAILED
			}
			UIMockSDK.liveTabs.remove(handle)
			if UIMockSDK.attachedHandle == handle { UIMockSDK.attachedHandle = nil }
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			UIMockSDK.attachedHandle = handle
			return RI_OK
		}
		api.tab_detach = { handle in
			if UIMockSDK.attachedHandle == handle { UIMockSDK.attachedHandle = nil }
			return RI_OK
		}
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in
			UIMockSDK.resignedFocusCount += 1
			return RI_OK
		}
		api.tab_navigate = { _, _ in RI_OK }
		return api
	}
}
