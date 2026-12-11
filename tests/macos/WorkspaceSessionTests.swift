import AppKit
import Foundation

enum WorkspaceSessionTests {
	static func runAll() {
		testColdStartupWithFiveHundredPinnedTabs()
		testMultiProfileIsolationAndSharing()
		testPinnedTabNavigationAnchorAndDormantCloseLifecycle()
		testFolderCollapsePreservesLiveTabsAndDeleteCleansUp()
		testClosingTodayTabArchivesAndDeletes()
		testTabPlacementAndBackgroundPopups()
		testPinUnpinPromoteDemotePreservesLiveHandle()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-session-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	// MARK: - Test 1

	static func testColdStartupWithFiveHundredPinnedTabs() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let pinnedItems: [SidebarItemRecord] = (0..<500).map { index in
			SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: "Pin \(index)",
				anchorURL: "https://pin-\(index).example/",
				sortOrder: index
			)
		}
		space.activeItemID = pinnedItems[42].id

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: pinnedItems,
				boosts: [],
				setActiveSpaceID: space.id
			)
			seedStore.close()
		} catch {
			preconditionFailure("Failed to seed 500-tab workspace: \(error)")
		}

		// Subcase A: activeItemID is set -> strictly 1 tab_create on RI_PROFILE_READY.
		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				precondition(coordinator.displayedItems.count == 500, "sidebar must hydrate all 500 items immediately from SQLite")
				precondition(WorkspaceMockSDK.createdTabs.isEmpty, "must not create tabs before RI_PROFILE_READY")

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)

				precondition(WorkspaceMockSDK.createdTabs.count == 1,
				             "cold startup with activeItemID must invoke tab_create strictly 1 time, got \(WorkspaceMockSDK.createdTabs.count)")
				precondition(WorkspaceMockSDK.createdTabs[0].url == "https://pin-42.example/")
				let activeHandle = WorkspaceMockSDK.createdTabs[0].handle
				precondition(WorkspaceMockSDK.attachedHandle == activeHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[42].id) == activeHandle)

				for (idx, item) in pinnedItems.enumerated() where idx != 42 {
					precondition(coordinator.liveHandle(for: item.id) == nil, "dormant item \(idx) must not have a live handle")
				}

				// Clicking a dormant pinned tab lazily instantiates it.
				coordinator.sidebarSelectItem(pinnedItems[7].id)
				precondition(WorkspaceMockSDK.createdTabs.count == 2)
				precondition(WorkspaceMockSDK.createdTabs[1].url == "https://pin-7.example/")
				let secondHandle = WorkspaceMockSDK.createdTabs[1].handle
				precondition(WorkspaceMockSDK.attachedHandle == secondHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[7].id) == secondHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[42].id) == activeHandle, "previously live tab must stay live")
				precondition(coordinator.activeSpace?.activeItemID == pinnedItems[7].id)
			}
		} catch {
			preconditionFailure("Cold startup subcase A failed: \(error)")
		}

		// Subcase B: activeItemID == nil -> strictly 0 tab_create calls, dormant favicons hydrated via favicon_query.
		WorkspaceMockSDK.reset()
		let emptyActiveDBURL = tempDir.appendingPathComponent("workspace-no-active.sqlite")
		var emptySpace = space
		emptySpace.activeItemID = nil
		do {
			let seedStore = try WorkspaceStore(databaseURL: emptyActiveDBURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [emptySpace],
				items: pinnedItems,
				boosts: [],
				setActiveSpaceID: emptySpace.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: emptyActiveDBURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)

				precondition(WorkspaceMockSDK.createdTabs.isEmpty,
				             "cold startup with activeItemID == nil must invoke tab_create 0 times")
				precondition(WorkspaceMockSDK.attachedHandle == nil)
				precondition(WorkspaceMockSDK.faviconQueries.count == 500,
				             "dormant pinned items must hydrate favicons via favicon_query without creating WebContents")
			}
		} catch {
			preconditionFailure("Cold startup subcase B failed: \(error)")
		}
	}

	// MARK: - Test 2

	static func testMultiProfileIsolationAndSharing() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let personalProfile = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let spaceWorkA = SpaceRecord(profileID: workProfile.id, name: "Engineering", sortOrder: 0)
		let spaceWorkB = SpaceRecord(profileID: workProfile.id, name: "Design", sortOrder: 1)
		let spacePersonal = SpaceRecord(profileID: personalProfile.id, name: "Home", sortOrder: 0)

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [workProfile, personalProfile],
				spaces: [spaceWorkA, spaceWorkB, spacePersonal],
				items: [],
				boosts: [],
				setActiveSpaceID: spaceWorkA.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				precondition(WorkspaceMockSDK.openedProfiles.count == 1)
				precondition(WorkspaceMockSDK.openedProfiles[0].key == "work")
				let workHandle = coordinator.profileHandle(for: workProfile.id)!
				WorkspaceMockSDK.emitProfileReady(profile: workHandle)

				let workOmnibar = coordinator.omnibarHandle(for: workProfile.id)!
				let workFavicons = coordinator.faviconStore(for: workProfile.id)!
				precondition(coordinator.profileHandle(for: personalProfile.id) == nil)

				// Switching to another Space on the same Profile must reuse the same handles.
				coordinator.switchToSpace(spaceWorkB.id)
				precondition(WorkspaceMockSDK.openedProfiles.count == 1,
				             "spaces sharing a profile must share 1 profile_open")
				precondition(coordinator.omnibarHandle(for: workProfile.id) == workOmnibar)
				precondition(coordinator.faviconStore(for: workProfile.id) === workFavicons)

				// Switching to a Space on a second Profile opens a second profile_open.
				coordinator.switchToSpace(spacePersonal.id)
				precondition(WorkspaceMockSDK.openedProfiles.count == 2)
				precondition(WorkspaceMockSDK.openedProfiles[1].key == "personal")
				let personalHandle = coordinator.profileHandle(for: personalProfile.id)!
				precondition(personalHandle != workHandle)
				WorkspaceMockSDK.emitProfileReady(profile: personalHandle)

				let personalOmnibar = coordinator.omnibarHandle(for: personalProfile.id)!
				let personalFavicons = coordinator.faviconStore(for: personalProfile.id)!
				precondition(personalOmnibar != workOmnibar)
				precondition(personalFavicons !== workFavicons)

				// Omnibar queries must route to the active Space's Profile omnibar.
				coordinator.perform(.newTab)
				coordinator.commandBarChanged("personal-query", cursorUTF8: 14)
				precondition(WorkspaceMockSDK.omnibarQueries.last?.session == personalOmnibar)
				coordinator.commandBarDismiss()

				// Open a tab in Personal, then delete Personal profile and verify clean teardown.
				let popupHandle = WorkspaceMockSDK.emitPopup(profile: personalHandle, sourceTab: 0, url: "https://personal.example/")
				precondition(WorkspaceMockSDK.liveTabs.contains(popupHandle))
				try coordinator.deleteProfile(personalProfile.id)
				precondition(!WorkspaceMockSDK.liveTabs.contains(popupHandle), "deleting profile must close its live tabs")
				precondition(WorkspaceMockSDK.closedOmnibars.contains(personalOmnibar))
				precondition(WorkspaceMockSDK.closedProfiles.contains(personalHandle))
				precondition(coordinator.activeSpace?.profileID == workProfile.id)

				// Space and profile CRUD methods.
				let extraProfile = try coordinator.createProfile(name: "Research Lab")
				try coordinator.renameProfile(extraProfile.id, name: "Research")
				let emptySpace = try coordinator.createSpace(profileID: workProfile.id, name: "Temp", iconName: "flame", theme: .sunset)
				try coordinator.renameSpace(emptySpace.id, name: "Reading")
				try coordinator.updateSpaceTheme(emptySpace.id, theme: .forest, iconName: "leaf")
				try coordinator.reassignSpaceProfile(emptySpace.id, to: extraProfile.id)
				precondition(coordinator.snapshot.spaces.first(where: { $0.id == emptySpace.id })?.profileID == extraProfile.id)
				try coordinator.deleteSpace(emptySpace.id)
				precondition(coordinator.snapshot.spaces.first(where: { $0.id == emptySpace.id }) == nil)
			}
		} catch {
			preconditionFailure("testMultiProfileIsolationAndSharing failed: \(error)")
		}
	}

	// MARK: - Test 3

	static func testPinnedTabNavigationAnchorAndDormantCloseLifecycle() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		let pinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "GitHub",
			anchorURL: "https://github.com/org",
			sortOrder: 0
		)
		space.activeItemID = pinned.id

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [profile], spaces: [space], items: [pinned], boosts: [], setActiveSpaceID: space.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)
				let tabHandle = coordinator.liveHandle(for: pinned.id)!

				// Transient about:blank must not overwrite a known anchorURL before navigation starts.
				WorkspaceMockSDK.emitNavigation(RI_NAVIGATION_STARTED, profile: profileHandle, tab: tabHandle, url: "about:blank")
				precondition(coordinator.activeItem?.currentURL == nil)

				// Real navigation updates currentURL without altering anchorURL.
				WorkspaceMockSDK.emitNavigation(RI_NAVIGATION_STARTED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/repo/issues/1")
				WorkspaceMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/repo/issues/1")
				WorkspaceMockSDK.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Issue #1")

				var current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.anchorURL == "https://github.com/org")
				precondition(current.currentURL == "https://github.com/org/repo/issues/1")
				precondition(current.isAwayFromAnchor)
				precondition(current.title == "Issue #1")

				// Custom title persists independently of page title updates.
				coordinator.renameItem(pinned.id, customTitle: "Tracker")
				WorkspaceMockSDK.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Issue #2")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.title == "Issue #2" && current.customTitle == "Tracker" && current.displayTitle == "Tracker")

				// Reset to anchor navigates live tab back to anchorURL.
				coordinator.resetItemToAnchor(pinned.id)
				precondition(WorkspaceMockSDK.navigatedTabs.last?.handle == tabHandle)
				precondition(WorkspaceMockSDK.navigatedTabs.last?.url == "https://github.com/org")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(!current.isAwayFromAnchor)

				// Navigate away again, then replace anchor URL.
				WorkspaceMockSDK.emitNavigation(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/pulls")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.isAwayFromAnchor)
				coordinator.replaceItemAnchorURL(pinned.id)
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.anchorURL == "https://github.com/org/pulls" && !current.isAwayFromAnchor)

				// Cmd+W closes WebContents, clears currentURL, keeps pinned entry dormant.
				coordinator.perform(.closeTab())
				precondition(WorkspaceMockSDK.closedTabs.contains(tabHandle))
				precondition(!WorkspaceMockSDK.liveTabs.contains(tabHandle))
				precondition(coordinator.liveHandle(for: pinned.id) == nil)
				precondition(WorkspaceMockSDK.attachedHandle == nil)
				precondition(coordinator.activeSpace?.activeItemID == nil)
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.currentURL == nil && current.anchorURL == "https://github.com/org/pulls")

				// Subsequent selection creates a new WebContents at anchorURL.
				let createCountBefore = WorkspaceMockSDK.createdTabs.count
				coordinator.sidebarSelectItem(pinned.id)
				precondition(WorkspaceMockSDK.createdTabs.count == createCountBefore + 1)
				precondition(WorkspaceMockSDK.createdTabs.last?.url == "https://github.com/org/pulls")
				let newHandle = coordinator.liveHandle(for: pinned.id)!
				precondition(newHandle != tabHandle && WorkspaceMockSDK.attachedHandle == newHandle)
			}
		} catch {
			preconditionFailure("testPinnedTabNavigationAnchorAndDormantCloseLifecycle failed: \(error)")
		}
	}

	// MARK: - Test 4

	static func testFolderCollapsePreservesLiveTabsAndDeleteCleansUp() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let space = coordinator.activeSpace!
				let profileHandle = coordinator.profileHandle(for: space.profileID)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)

				let folder = try coordinator.createFolder(title: "Engineering")
				try coordinator.renameFolder(folder.id, title: "Infra")
				try coordinator.updateFolderAppearance(folder.id, title: "Platform", iconName: "server.rack", colorTintHex: "#10B981")
				let updatedFolder = coordinator.snapshot.items.first(where: { $0.id == folder.id })!
				precondition(updatedFolder.title == "Platform" && updatedFolder.iconName == "server.rack" && updatedFolder.colorTintHex == "#10B981")
				let childLive = SidebarItemRecord(
					profileID: space.profileID,
					spaceID: space.id,
					parentFolderID: folder.id,
					section: .pinned,
					kind: .tab,
					title: "CI",
					anchorURL: "https://ci.example/",
					sortOrder: 0
				)
				let childDormant = SidebarItemRecord(
					profileID: space.profileID,
					spaceID: space.id,
					parentFolderID: folder.id,
					section: .pinned,
					kind: .tab,
					title: "Docs",
					anchorURL: "https://docs.example/",
					sortOrder: 1
				)
				try store.insertItem(childLive)
				try store.insertItem(childDormant)
				try coordinator.moveItem(childLive.id, toSection: .pinned, spaceID: space.id, parentFolderID: folder.id, index: 0)

				coordinator.activateItem(childLive.id)
				let liveHandle = coordinator.liveHandle(for: childLive.id)!

				coordinator.toggleFolderCollapsed(folder.id)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty, "collapsing a folder must NOT call tab_close on live child tabs")
				precondition(coordinator.liveHandle(for: childLive.id) == liveHandle)
				precondition(WorkspaceMockSDK.attachedHandle == liveHandle)
				let persisted = try store.loadSnapshot().items.first(where: { $0.id == folder.id })!
				precondition(persisted.isCollapsed, "folder collapse state must persist in SQLite")

				coordinator.toggleFolderCollapsed(folder.id)
				let expanded = try store.loadSnapshot().items.first(where: { $0.id == folder.id })!
				precondition(!expanded.isCollapsed)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty)

				// Deleting folder closes live descendant tabs and deletes subtree in SQLite.
				coordinator.deleteFolder(folder.id)
				precondition(WorkspaceMockSDK.closedTabs.contains(liveHandle))
				precondition(WorkspaceMockSDK.attachedHandle == nil)
				precondition(coordinator.snapshot.items.isEmpty)
				let persistedItems = try store.loadSnapshot().items
				precondition(persistedItems.isEmpty)
			}
		} catch {
			preconditionFailure("testFolderCollapsePreservesLiveTabsAndDeleteCleansUp failed: \(error)")
		}
	}

	// MARK: - Test 5

	static func testClosingTodayTabArchivesAndDeletes() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileID = coordinator.activeProfile!.id
				let profileHandle = coordinator.profileHandle(for: profileID)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)
				let omnibar = coordinator.omnibarHandle(for: profileID)!

				coordinator.perform(.newTab)
				coordinator.commandBarChanged("news", cursorUTF8: 4)
				let reqID = WorkspaceMockSDK.omnibarQueries.last!.requestID
				WorkspaceMockSDK.emitOmnibarSnapshot(session: omnibar, requestID: reqID, generation: 1, url: "https://news.example/story", title: "News")
				coordinator.commandBarSubmit("news", newTab: true)

				let todayItem = coordinator.displayedItems[0]
				let tabHandle = coordinator.liveHandle(for: todayItem.id)!
				WorkspaceMockSDK.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Top Story")

				coordinator.perform(.closeTab())
				precondition(WorkspaceMockSDK.closedTabs.contains(tabHandle))
				precondition(coordinator.snapshot.items.isEmpty)

				let archives = try store.listArchives(profileID: profileID)
				precondition(archives.count == 1)
				precondition(archives[0].reason == .closed)
				precondition(archives[0].url == "https://news.example/story")
				precondition(archives[0].title == "Top Story")
			}
		} catch {
			preconditionFailure("testClosingTodayTabArchivesAndDeletes failed: \(error)")
		}
	}

	// MARK: - Test 6

	static func testTabPlacementAndBackgroundPopups() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let space = coordinator.activeSpace!
				let profileHandle = coordinator.profileHandle(for: space.profileID)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)
				let omnibar = coordinator.omnibarHandle(for: space.profileID)!

				// Cmd+T opens command bar without creating an empty tab.
				coordinator.perform(.newTab)
				precondition(WorkspaceMockSDK.createdTabs.isEmpty && coordinator.snapshot.items.isEmpty)

				// Submit first URL -> Today tab T1 at sortOrder 0.
				coordinator.commandBarChanged("https://first.example", cursorUTF8: 21)
				let firstReqID = WorkspaceMockSDK.omnibarQueries.last!.requestID
				WorkspaceMockSDK.emitOmnibarSnapshot(session: omnibar, requestID: firstReqID, generation: 1, url: "https://first.example/", title: "First")
				coordinator.commandBarSubmit("https://first.example", newTab: true)
				let t1 = coordinator.displayedItems[0]

				// Submit second URL -> Today tab T2 inserted at sortOrder 0 (above T1).
				coordinator.perform(.newTab)
				coordinator.commandBarChanged("https://second.example", cursorUTF8: 22)
				let secondReqID = WorkspaceMockSDK.omnibarQueries.last!.requestID
				WorkspaceMockSDK.emitOmnibarSnapshot(session: omnibar, requestID: secondReqID, generation: 1, url: "https://second.example/", title: "Second")
				coordinator.commandBarSubmit("https://second.example", newTab: true)
				let t2 = coordinator.displayedItems[0]
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id])

				// Activate T1, then open foreground popup from T1 -> inserted immediately after T1: [T2, T1, C1].
				coordinator.activateItem(t1.id)
				let t1Handle = coordinator.liveHandle(for: t1.id)!
				let c1Handle = WorkspaceMockSDK.emitPopup(profile: profileHandle, sourceTab: t1Handle, url: "https://child1.example/", inBackground: false)
				let c1 = coordinator.snapshot.items.first(where: { coordinator.liveHandle(for: $0.id) == c1Handle })!
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id, c1.id])
				precondition(coordinator.activeItem?.id == c1.id && WorkspaceMockSDK.attachedHandle == c1Handle)

				// Open background popup (boolean_flag == 1) from T1 -> inserted after T1 ([T2, T1, C2, C1]) without stealing focus!
				let focusCountBefore = WorkspaceMockSDK.focusedTabs.count
				let c2Handle = WorkspaceMockSDK.emitPopup(profile: profileHandle, sourceTab: t1Handle, url: "https://child2.example/", inBackground: true)
				let c2 = coordinator.snapshot.items.first(where: { coordinator.liveHandle(for: $0.id) == c2Handle })!
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id, c2.id, c1.id])
				precondition(coordinator.activeItem?.id == c1.id, "background popup must not steal activeItemID")
				precondition(WorkspaceMockSDK.attachedHandle == c1Handle, "background popup must not steal stage attachment")
				precondition(WorkspaceMockSDK.focusedTabs.count == focusCountBefore, "background popup must not call tab_focus")

				// Open link from a Pinned tab -> inserted at sortOrder == 0 (top of Today).
				let pin = SidebarItemRecord(
					profileID: space.profileID,
					spaceID: space.id,
					section: .pinned,
					kind: .tab,
					title: "Pin",
					anchorURL: "https://pin.example/",
					sortOrder: 0
				)
				try store.insertItem(pin)
				try coordinator.moveItem(pin.id, toSection: .pinned, spaceID: space.id, parentFolderID: nil, index: 0)
				coordinator.activateItem(pin.id)
				let pinHandle = coordinator.liveHandle(for: pin.id)!

				let fromPinHandle = WorkspaceMockSDK.emitPopup(profile: profileHandle, sourceTab: pinHandle, url: "https://frompin.example/", inBackground: false)
				let fromPin = coordinator.snapshot.items.first(where: { coordinator.liveHandle(for: $0.id) == fromPinHandle })!
				let todayOrdered = coordinator.displayedItems.filter { $0.section == .today }
				precondition(todayOrdered.map(\.id) == [fromPin.id, t2.id, t1.id, c2.id, c1.id])

				let persistedToday = try store.loadSnapshot().items
					.filter { $0.section == .today }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(persistedToday.map(\.id) == [fromPin.id, t2.id, t1.id, c2.id, c1.id])
			}
		} catch {
			preconditionFailure("testTabPlacementAndBackgroundPopups failed: \(error)")
		}
	}

	// MARK: - Test 7

	static func testPinUnpinPromoteDemotePreservesLiveHandle() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		WorkspaceMockSDK.reset()
		var api = WorkspaceMockSDK.makeAPI()
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
				WorkspaceMockSDK.emitProfileReady(profile: profileHandle)

				let handle = WorkspaceMockSDK.emitPopup(profile: profileHandle, sourceTab: 0, url: "https://docs.example/")
				let itemID = coordinator.displayedItems[0].id
				let createdCount = WorkspaceMockSDK.createdTabs.count

				coordinator.pinItem(itemID)
				var item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .pinned && item.anchorURL == "https://docs.example/")
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty && WorkspaceMockSDK.createdTabs.count == createdCount)

				coordinator.promoteToFavorite(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .favorite && item.spaceID == nil)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty && WorkspaceMockSDK.createdTabs.count == createdCount)

				coordinator.demoteFromFavorite(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .pinned && item.spaceID == coordinator.activeSpace?.id)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty && WorkspaceMockSDK.createdTabs.count == createdCount)

				coordinator.unpinItem(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .today && item.spaceID == coordinator.activeSpace?.id)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(WorkspaceMockSDK.closedTabs.isEmpty && WorkspaceMockSDK.createdTabs.count == createdCount)
			}
		} catch {
			preconditionFailure("testPinUnpinPromoteDemotePreservesLiveHandle failed: \(error)")
		}
	}
}

private enum WorkspaceMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var omnibarCallbacks: [ri_handle: (ri_omnibar_callback, UnsafeMutableRawPointer?)] = [:]
	static var faviconCallbacks: [ri_handle: (ri_favicon_callback, UnsafeMutableRawPointer?)] = [:]

	static var nextHandle: ri_handle = 10
	static var openedProfiles: [(key: String, handle: ri_handle)] = []
	static var closedProfiles: [ri_handle] = []
	static var openedOmnibars: [(profile: ri_handle, handle: ri_handle)] = []
	static var closedOmnibars: [ri_handle] = []
	static var omnibarQueries: [(session: ri_handle, requestID: UInt64, text: String, activeTab: ri_handle)] = []
	static var faviconQueries: [(session: ri_handle, requestID: UInt64, pageURL: String)] = []
	static var createdTabs: [(profile: ri_handle, url: String, handle: ri_handle)] = []
	static var navigatedTabs: [(handle: ri_handle, url: String)] = []
	static var closedTabs: [ri_handle] = []
	static var attachedHandle: ri_handle?
	static var detachedTabs: [ri_handle] = []
	static var focusedTabs: [ri_handle] = []
	static var liveTabs: Set<ri_handle> = []

	static func reset() {
		callback = nil
		context = nil
		omnibarCallbacks.removeAll()
		faviconCallbacks.removeAll()
		nextHandle = 10
		openedProfiles.removeAll()
		closedProfiles.removeAll()
		openedOmnibars.removeAll()
		closedOmnibars.removeAll()
		omnibarQueries.removeAll()
		faviconQueries.removeAll()
		createdTabs.removeAll()
		navigatedTabs.removeAll()
		closedTabs.removeAll()
		attachedHandle = nil
		detachedTabs.removeAll()
		focusedTabs.removeAll()
		liveTabs.removeAll()
	}

	static func emitProfileReady(profile: ri_handle, code: Int32 = Int32(RI_OK.rawValue)) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = code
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

	static func emitTitleChanged(profile: ri_handle, tab: ri_handle, title: String) {
		title.withCString { cTitle in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_TITLE_CHANGED
			event.profile = profile
			event.tab = tab
			event.text = cTitle
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	@discardableResult
	static func emitPopup(profile: ri_handle, sourceTab: ri_handle, url: String, inBackground: Bool = false) -> ri_handle {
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
			event.boolean_flag = inBackground ? 1 : 0
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
		return handle
	}

	static func emitOmnibarSnapshot(session: ri_handle, requestID: UInt64, generation: UInt64, url: String, title: String) {
		guard let (cb, ctx) = omnibarCallbacks[session] else { return }
		url.withCString { cURL in
			title.withCString { cTitle in
				var candidate = ri_omnibar_candidate()
				candidate.candidate_id = 1
				candidate.url = cURL
				candidate.contents = cTitle
				candidate.description = cTitle
				candidate.fill_into_edit = cURL
				candidate.is_default = 1
				withUnsafePointer(to: &candidate) { candPtr in
					var snapshot = ri_omnibar_snapshot()
					snapshot.session = session
					snapshot.request_id = requestID
					snapshot.generation = generation
					snapshot.candidates = candPtr
					snapshot.count = 1
					snapshot.done = 1
					withUnsafePointer(to: &snapshot) { cb(ctx, $0) }
				}
			}
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { callback, context in
			WorkspaceMockSDK.callback = callback
			WorkspaceMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { keyPtr, outProfile in
			let key = keyPtr.map { String(cString: $0) } ?? ""
			let handle = WorkspaceMockSDK.nextHandle
			WorkspaceMockSDK.nextHandle += 1
			WorkspaceMockSDK.openedProfiles.append((key: key, handle: handle))
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { handle in
			WorkspaceMockSDK.closedProfiles.append(handle)
			return RI_OK
		}
		api.omnibar_open = { profile, cb, ctx, outSession in
			let handle = WorkspaceMockSDK.nextHandle
			WorkspaceMockSDK.nextHandle += 1
			WorkspaceMockSDK.openedOmnibars.append((profile: profile, handle: handle))
			if let cb {
				WorkspaceMockSDK.omnibarCallbacks[handle] = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { handle in
			WorkspaceMockSDK.closedOmnibars.append(handle)
			WorkspaceMockSDK.omnibarCallbacks.removeValue(forKey: handle)
			return RI_OK
		}
		api.omnibar_query = { session, requestID, textPtr, _, activeTab in
			let text = textPtr.map { String(cString: $0) } ?? ""
			WorkspaceMockSDK.omnibarQueries.append((session: session, requestID: requestID, text: text, activeTab: activeTab))
			return RI_OK
		}
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_accept = { session, _, _, targetTab, outTab in
			if targetTab == 0 {
				let handle = WorkspaceMockSDK.nextHandle
				WorkspaceMockSDK.nextHandle += 1
				WorkspaceMockSDK.liveTabs.insert(handle)
				WorkspaceMockSDK.createdTabs.append((profile: session, url: "omnibar", handle: handle))
				outTab?.pointee = handle
			} else {
				outTab?.pointee = targetTab
			}
			return RI_OK
		}
		api.favicon_open = { _, cb, ctx, outSession in
			let handle = WorkspaceMockSDK.nextHandle
			WorkspaceMockSDK.nextHandle += 1
			if let cb {
				WorkspaceMockSDK.faviconCallbacks[handle] = (cb, ctx)
			}
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { handle in
			WorkspaceMockSDK.faviconCallbacks.removeValue(forKey: handle)
			return RI_OK
		}
		api.favicon_query = { session, requestID, pageURLPtr in
			let pageURL = pageURLPtr.map { String(cString: $0) } ?? ""
			WorkspaceMockSDK.faviconQueries.append((session: session, requestID: requestID, pageURL: pageURL))
			return RI_OK
		}
		api.favicon_cancel = { _ in RI_OK }
		api.tab_create = { profile, urlPtr, outTab in
			let url = urlPtr.map { String(cString: $0) } ?? ""
			let handle = WorkspaceMockSDK.nextHandle
			WorkspaceMockSDK.nextHandle += 1
			WorkspaceMockSDK.liveTabs.insert(handle)
			WorkspaceMockSDK.createdTabs.append((profile: profile, url: url, handle: handle))
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			precondition(WorkspaceMockSDK.liveTabs.contains(handle), "must not close non-live tab \(handle)")
			WorkspaceMockSDK.liveTabs.remove(handle)
			WorkspaceMockSDK.closedTabs.append(handle)
			if WorkspaceMockSDK.attachedHandle == handle {
				WorkspaceMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			precondition(WorkspaceMockSDK.liveTabs.contains(handle), "must not attach non-live tab \(handle)")
			WorkspaceMockSDK.attachedHandle = handle
			return RI_OK
		}
		api.tab_detach = { handle in
			precondition(WorkspaceMockSDK.liveTabs.contains(handle), "must not detach non-live tab \(handle)")
			WorkspaceMockSDK.detachedTabs.append(handle)
			if WorkspaceMockSDK.attachedHandle == handle {
				WorkspaceMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_focus = { handle in
			precondition(WorkspaceMockSDK.liveTabs.contains(handle), "must not focus non-live tab \(handle)")
			WorkspaceMockSDK.focusedTabs.append(handle)
			return RI_OK
		}
		api.tab_navigate = { handle, urlPtr in
			precondition(WorkspaceMockSDK.liveTabs.contains(handle), "must not navigate non-live tab \(handle)")
			let url = urlPtr.map { String(cString: $0) } ?? ""
			WorkspaceMockSDK.navigatedTabs.append((handle: handle, url: url))
			return RI_OK
		}
		return api
	}
}
