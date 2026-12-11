import AppKit
import Foundation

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
				boosts: [],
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
				boosts: [],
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
		precondition(BrowserCommand(event: makeEvent("\t", .control, 48)) == .selectNextTab)
		precondition(BrowserCommand(event: makeEvent("\t", [.control, .shift], 48)) == .selectPreviousTab)
		precondition(BrowserCommand(event: makeEvent("d", .command, 2)) == .togglePinActiveTab)
		precondition(BrowserCommand(event: makeEvent("n", .command, 45)) == .newWindow)
		precondition(BrowserCommand(event: makeEvent("K", [.command, .shift], 40)) == .clearTodayTabs)
		precondition(BrowserCommand(event: makeEvent("J", [.command, .shift], 38)) == .showDownloads)
		precondition(BrowserCommand(event: makeEvent("n", [.command, .option], 45)) == nil)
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

				for source in ImportSource.allCases {
					let item = findMenuItem(title: source.displayName)!
					precondition(coordinator.validateMenuItem(item))
				}
				precondition(findMenuItem(title: BrowserCommand.resetPinnedTab.title) != nil)
				precondition(findMenuItem(title: BrowserCommand.togglePinActiveTab.title) != nil)
				let newFolderItem = findMenuItem(title: BrowserCommand.newFolder.title)!
				precondition(newFolderItem.keyEquivalent.isEmpty && newFolderItem.keyEquivalentModifierMask.isEmpty)
				let muteTabItem = findMenuItem(title: BrowserCommand.toggleMuteTab.title)!
				precondition(muteTabItem.keyEquivalent.isEmpty && muteTabItem.keyEquivalentModifierMask.isEmpty)
				precondition(findMenuItem(title: BrowserCommand.newSpace.title) != nil)
				let newWindowItem = findMenuItem(title: BrowserCommand.newWindow.title)!
				precondition(coordinator.validateMenuItem(newWindowItem))
				coordinator.perform(.newWindow)
				let clearTodayItem = findMenuItem(title: BrowserCommand.clearTodayTabs.title)!
				precondition(!coordinator.validateMenuItem(clearTodayItem))
				let showDownloadsItem = findMenuItem(title: BrowserCommand.showDownloads.title)!
				precondition(coordinator.validateMenuItem(showDownloadsItem))

				let initialDownloadsToken = coordinator.sidebarView.model.snapshot.downloadsPresentationToken
				coordinator.perform(.showDownloads)
				precondition(coordinator.sidebarView.model.snapshot.downloadsPresentationToken == initialDownloadsToken + 1)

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
				precondition(coordinator.validateMenuItem(clearTodayItem))
				coordinator.perform(.togglePinActiveTab)
				precondition(coordinator.activeItem?.id == tabID && coordinator.activeItem?.section == .pinned)
				precondition(!coordinator.validateMenuItem(clearTodayItem))

				UIMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: pHandle, tab: tabHandle, url: "https://anchor.example/other")
				precondition(coordinator.activeItem?.isAwayFromAnchor == true)
				precondition(coordinator.validateMenuItem(findMenuItem(title: BrowserCommand.resetPinnedTab.title)!))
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
				let selectTab8MenuItem = findMenuItem(title: BrowserCommand.selectTab(8).title)!
				let selectTab9MenuItem = findMenuItem(title: BrowserCommand.selectTab(9).title)!
				precondition(coordinator.validateMenuItem(selectTab8MenuItem))
				precondition(coordinator.validateMenuItem(selectTab9MenuItem))

				// Cmd+Shift+K clears Today tabs while preserving Favorites and Pinned tabs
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

				// Deleting all Spaces must not crash selectSpace(1) validation or execution
				for spaceID in coordinator.snapshot.spaces.map(\.id) {
					try coordinator.deleteSpace(spaceID)
				}
				precondition(coordinator.snapshot.spaces.isEmpty)
				let space1MenuItem = findMenuItem(title: BrowserCommand.selectSpace(1).title)!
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
				boosts: [],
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
				let selectTab5MenuItem = findMenuItem(title: BrowserCommand.selectTab(5).title)!
				precondition(!coordinator.validateMenuItem(selectTab5MenuItem),
				             "Cmd+5 must be disabled when only 4 visible tabs exist")
				precondition(window.performKeyEquivalent(with: makeEvent("5", .command, 23)))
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

		let model = SidebarViewModel()
		let delegate = MockSidebarActionDelegate()
		model.delegate = delegate
		let archiveID = UUID()

		model.clearTodayTabs()
		model.tidyTodayTabs()
		model.restoreArchivedTab(archiveID)
		model.deleteArchive(archiveID)
		model.clearArchives()
		model.setAutoArchiveSchedule(.sevenDays)
		model.setTabSleepSchedule(.oneHour)

		precondition(delegate.clearedTodayTabsCount == 1)
		precondition(delegate.tidiedTodayTabsCount == 1)
		precondition(delegate.restoredArchiveIDs == [archiveID])
		precondition(delegate.deletedArchiveIDs == [archiveID])
		precondition(delegate.clearedArchivesCount == 1)
		precondition(delegate.autoArchiveSchedules == [.sevenDays])
		precondition(delegate.tabSleepSchedules == [.oneHour])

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
			archives: [archiveActive, archiveOther],
			activeSpaceID: space.id,
			autoArchiveSchedule: .twentyFourHours,
			tabSleepSchedule: .fifteenMinutes
		)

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
		precondition(projected.autoArchiveSchedule == .twentyFourHours)
		precondition(projected.tabSleepSchedule == .fifteenMinutes)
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
}

private enum UIMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 100
	static var liveTabs: Set<ri_handle> = []
	static var attachedHandle: ri_handle?

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 100
		liveTabs.removeAll()
		attachedHandle = nil
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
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
		api.omnibar_open = { _, _, _, outSession in
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			outSession?.pointee = handle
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
		api.tab_create = { _, _, outTab in
			let handle = UIMockSDK.nextHandle
			UIMockSDK.nextHandle += 1
			UIMockSDK.liveTabs.insert(handle)
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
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
		api.tab_navigate = { _, _ in RI_OK }
		return api
	}
}
