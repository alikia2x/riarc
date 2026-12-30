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
		testDeleteActiveSpaceWithFavoriteAcrossProfiles()
		testReassignSpaceProfileClearsStaleFavoriteActiveItem()
		testBackgroundSpaceCloseAndPreReadyPendingActivation()
		testFailedProfileReadyAllowsRetryAndLateReadyOnSwitchedSpace()
		testDormantDragDropAndCrossSpaceMoveClearsSourceActiveItem()
		testCrossProfileMoveClosesSourceHandleAndOpensCleanlyInTargetProfile()
	}

	private static let testCapabilities: UInt64 =
		EngineCapabilities.nativeView
		| EngineCapabilities.persistentProfiles
		| EngineCapabilities.navigation
		| EngineCapabilities.popupContents
		| EngineCapabilities.favicon
		| EngineCapabilities.publicSuffix

	private static func visibleAttachedHandle(in host: TestSDKHost) -> ri_handle? {
		host.attachedTabs.first { host.viewsByTab[$0]?.isHidden == false }
	}

	private static func emitOmnibarSnapshot(
		on host: TestSDKHost,
		session: ri_handle,
		requestID: UInt64,
		generation: UInt64,
		url: String,
		title: String
	) {
		guard let (cb, ctx) = host.omnibarCallbacks[session] else { return }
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
					snapshot.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
					snapshot.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
					withUnsafePointer(to: &snapshot) { cb(ctx, $0) }
				}
			}
		}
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
				setActiveSpaceID: space.id
			)
			seedStore.close()
		} catch {
			preconditionFailure("Failed to seed 500-tab workspace: \(error)")
		}

		// Subcase A: activeItemID is set -> strictly 1 tab_create on RI_PROFILE_READY.
		let hostA = TestSDKHost(capabilities: testCapabilities)
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			hostA.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				precondition(coordinator.displayedItems.count == 500, "sidebar must hydrate all 500 items immediately from SQLite")
				precondition(hostA.createdTabs.isEmpty, "must not create tabs before RI_PROFILE_READY")

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				hostA.emitProfileReady(profileHandle)

				precondition(hostA.createdTabs.count == 1,
				             "cold startup with activeItemID must invoke tab_create strictly 1 time, got \(hostA.createdTabs.count)")
				precondition(hostA.createdTabs[0].url == "https://pin-42.example/")
				let activeHandle = hostA.createdTabs[0].handle
				precondition(visibleAttachedHandle(in: hostA) == activeHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[42].id) == activeHandle)

				for (idx, item) in pinnedItems.enumerated() where idx != 42 {
					precondition(coordinator.liveHandle(for: item.id) == nil, "dormant item \(idx) must not have a live handle")
				}

				// Clicking a dormant pinned tab lazily instantiates it.
				coordinator.sidebarSelectItem(pinnedItems[7].id)
				precondition(hostA.createdTabs.count == 2)
				precondition(hostA.createdTabs[1].url == "https://pin-7.example/")
				let secondHandle = hostA.createdTabs[1].handle
				precondition(visibleAttachedHandle(in: hostA) == secondHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[7].id) == secondHandle)
				precondition(coordinator.liveHandle(for: pinnedItems[42].id) == activeHandle, "previously live tab must stay live")
				precondition(coordinator.activeSpace?.activeItemID == pinnedItems[7].id)
			}
		} catch {
			preconditionFailure("Cold startup subcase A failed: \(error)")
		}

		// Subcase B: activeItemID == nil -> strictly 0 tab_create calls, dormant favicons hydrated via favicon_query.
		let hostB = TestSDKHost(capabilities: testCapabilities)
		let emptyActiveDBURL = tempDir.appendingPathComponent("workspace-no-active.sqlite")
		var emptySpace = space
		emptySpace.activeItemID = nil
		do {
			let seedStore = try WorkspaceStore(databaseURL: emptyActiveDBURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [emptySpace],
				items: pinnedItems,
				setActiveSpaceID: emptySpace.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: emptyActiveDBURL)
			hostB.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				hostB.emitProfileReady(profileHandle)

				precondition(hostB.createdTabs.isEmpty,
				             "cold startup with activeItemID == nil must invoke tab_create 0 times")
				precondition(visibleAttachedHandle(in: hostB) == nil)
				precondition(hostB.faviconQueries.count == 500,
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [workProfile, personalProfile],
				spaces: [spaceWorkA, spaceWorkB, spacePersonal],
				items: [],
				setActiveSpaceID: spaceWorkA.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				precondition(host.openedProfiles.count == 1)
				precondition(host.openedProfiles[0].key == "work")
				let workHandle = coordinator.profileHandle(for: workProfile.id)!
				host.emitProfileReady(workHandle)

				let workOmnibar = coordinator.omnibarHandle(for: workProfile.id)!
				let workFavicons = coordinator.faviconStore(for: workProfile.id)!
				precondition(coordinator.profileHandle(for: personalProfile.id) == nil)

				// Switching to another Space on the same Profile must reuse the same handles.
				coordinator.switchToSpace(spaceWorkB.id)
				precondition(host.openedProfiles.count == 1,
				             "spaces sharing a profile must share 1 profile_open")
				precondition(coordinator.omnibarHandle(for: workProfile.id) == workOmnibar)
				precondition(coordinator.faviconStore(for: workProfile.id) === workFavicons)

				// Switching to a Space on a second Profile opens a second profile_open.
				coordinator.switchToSpace(spacePersonal.id)
				precondition(host.openedProfiles.count == 2)
				precondition(host.openedProfiles[1].key == "personal")
				let personalHandle = coordinator.profileHandle(for: personalProfile.id)!
				precondition(personalHandle != workHandle)
				host.emitProfileReady(personalHandle)

				let personalOmnibar = coordinator.omnibarHandle(for: personalProfile.id)!
				let personalFavicons = coordinator.faviconStore(for: personalProfile.id)!
				precondition(personalOmnibar != workOmnibar)
				precondition(personalFavicons !== workFavicons)

				// Omnibar queries must route to the active Space's Profile omnibar.
				coordinator.perform(.newTab)
				coordinator.commandBarChanged("personal-query", cursorUTF8: 14)
				precondition(host.omnibarQueries.last?.session == personalOmnibar)
				coordinator.commandBarDismiss()

				// Open a tab in Personal, then delete Personal profile and verify clean teardown.
				let popupHandle = host.emitPopupCreated(profile: personalHandle, sourceTab: 0, url: "https://personal.example/")
				precondition(host.liveTabs.contains(popupHandle))
				precondition(host.omnibarProfiles[personalOmnibar] == personalHandle)
				try coordinator.deleteProfile(personalProfile.id)
				precondition(!host.liveTabs.contains(popupHandle), "deleting profile must close its live tabs")
				precondition(host.omnibarProfiles[personalOmnibar] == nil)
				precondition(host.closedProfiles.contains(personalHandle))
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [profile], spaces: [space], items: [pinned], setActiveSpaceID: space.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				host.emitProfileReady(profileHandle)
				let tabHandle = coordinator.liveHandle(for: pinned.id)!

				// Transient about:blank must not overwrite a known anchorURL before navigation starts.
				host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: tabHandle, url: "about:blank")
				precondition(coordinator.activeItem?.currentURL == nil)

				// Real navigation updates currentURL without altering anchorURL.
				host.emit(RI_NAVIGATION_STARTED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/repo/issues/1")
				host.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/repo/issues/1")
				host.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Issue #1")

				var current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.anchorURL == "https://github.com/org")
				precondition(current.currentURL == "https://github.com/org/repo/issues/1")
				precondition(current.isAwayFromAnchor)
				precondition(current.title == "Issue #1")

				// Custom title persists independently of page title updates.
				coordinator.renameItem(pinned.id, customTitle: "Tracker")
				host.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Issue #2")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.title == "Issue #2" && current.customTitle == "Tracker" && current.displayTitle == "Tracker")

				// Reset to anchor navigates live tab back to anchorURL.
				coordinator.resetItemToAnchor(pinned.id)
				precondition(host.navigatedCalls.last?.tab == tabHandle)
				precondition(host.navigatedCalls.last?.url == "https://github.com/org")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(!current.isAwayFromAnchor)

				// Navigate away again, then replace anchor URL.
				host.emit(RI_NAVIGATION_FINISHED, profile: profileHandle, tab: tabHandle, url: "https://github.com/org/pulls")
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.isAwayFromAnchor)
				coordinator.replaceItemAnchorURL(pinned.id)
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.anchorURL == "https://github.com/org/pulls" && !current.isAwayFromAnchor)

				// Cmd+W closes WebContents, clears currentURL, keeps pinned entry dormant.
				coordinator.perform(.closeTab())
				precondition(host.closedTabs.contains(tabHandle))
				precondition(!host.liveTabs.contains(tabHandle))
				precondition(coordinator.liveHandle(for: pinned.id) == nil)
				precondition(visibleAttachedHandle(in: host) == nil)
				precondition(coordinator.activeSpace?.activeItemID == nil)
				current = coordinator.snapshot.items.first(where: { $0.id == pinned.id })!
				precondition(current.currentURL == nil && current.anchorURL == "https://github.com/org/pulls")

				// Subsequent selection creates a new WebContents at anchorURL.
				let createCountBefore = host.createdTabs.count
				coordinator.sidebarSelectItem(pinned.id)
				precondition(host.createdTabs.count == createCountBefore + 1)
				precondition(host.createdTabs.last?.url == "https://github.com/org/pulls")
				let newHandle = coordinator.liveHandle(for: pinned.id)!
				precondition(newHandle != tabHandle && visibleAttachedHandle(in: host) == newHandle)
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let space = coordinator.activeSpace!
				let profileHandle = coordinator.profileHandle(for: space.profileID)!
				host.emitProfileReady(profileHandle)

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
				precondition(host.closedTabs.isEmpty, "collapsing a folder must NOT call tab_close on live child tabs")
				precondition(coordinator.liveHandle(for: childLive.id) == liveHandle)
				precondition(visibleAttachedHandle(in: host) == liveHandle)
				let persisted = try store.loadSnapshot().items.first(where: { $0.id == folder.id })!
				precondition(persisted.isCollapsed, "folder collapse state must persist in SQLite")

				coordinator.toggleFolderCollapsed(folder.id)
				let expanded = try store.loadSnapshot().items.first(where: { $0.id == folder.id })!
				precondition(!expanded.isCollapsed)
				precondition(host.closedTabs.isEmpty)

				// Deleting folder closes live descendant tabs and deletes subtree in SQLite.
				coordinator.deleteFolder(folder.id)
				precondition(host.closedTabs.contains(liveHandle))
				precondition(visibleAttachedHandle(in: host) == nil)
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileID = coordinator.activeProfile!.id
				let profileHandle = coordinator.profileHandle(for: profileID)!
				host.emitProfileReady(profileHandle)
				let omnibar = coordinator.omnibarHandle(for: profileID)!

				coordinator.perform(.newTab)
				coordinator.commandBarChanged("news", cursorUTF8: 4)
				let reqID = host.omnibarQueries.last!.requestID
				emitOmnibarSnapshot(on: host, session: omnibar, requestID: reqID, generation: 1, url: "https://news.example/story", title: "News")
				coordinator.commandBarSubmit("news", newTab: true)

				let todayItem = coordinator.displayedItems[0]
				let tabHandle = coordinator.liveHandle(for: todayItem.id)!
				host.emitTitleChanged(profile: profileHandle, tab: tabHandle, title: "Top Story")

				coordinator.perform(.closeTab())
				precondition(host.closedTabs.contains(tabHandle))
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let space = coordinator.activeSpace!
				let profileHandle = coordinator.profileHandle(for: space.profileID)!
				host.emitProfileReady(profileHandle)
				let omnibar = coordinator.omnibarHandle(for: space.profileID)!

				// Cmd+T opens command bar without creating an empty tab.
				coordinator.perform(.newTab)
				precondition(host.createdTabs.isEmpty && coordinator.snapshot.items.isEmpty)

				// Submit first URL -> Today tab T1 at sortOrder 0.
				coordinator.commandBarChanged("https://first.example", cursorUTF8: 21)
				let firstReqID = host.omnibarQueries.last!.requestID
				emitOmnibarSnapshot(on: host, session: omnibar, requestID: firstReqID, generation: 1, url: "https://first.example/", title: "First")
				coordinator.commandBarSubmit("https://first.example", newTab: true)
				let t1 = coordinator.displayedItems[0]

				// Submit second URL -> Today tab T2 inserted at sortOrder 0 (above T1).
				coordinator.perform(.newTab)
				coordinator.commandBarChanged("https://second.example", cursorUTF8: 22)
				let secondReqID = host.omnibarQueries.last!.requestID
				emitOmnibarSnapshot(on: host, session: omnibar, requestID: secondReqID, generation: 1, url: "https://second.example/", title: "Second")
				coordinator.commandBarSubmit("https://second.example", newTab: true)
				let t2 = coordinator.displayedItems[0]
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id])

				// Activate T1, then open foreground popup from T1 -> inserted immediately after T1: [T2, T1, C1].
				coordinator.activateItem(t1.id)
				let t1Handle = coordinator.liveHandle(for: t1.id)!
				let c1Handle = host.emitPopupCreated(profile: profileHandle, sourceTab: t1Handle, url: "https://child1.example/", inBackground: false)
				let c1 = coordinator.snapshot.items.first(where: { coordinator.liveHandle(for: $0.id) == c1Handle })!
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id, c1.id])
				precondition(coordinator.activeItem?.id == c1.id && visibleAttachedHandle(in: host) == c1Handle)

				// Open background popup (boolean_flag == 1) from T1 -> inserted after T1 ([T2, T1, C2, C1]) without stealing focus!
				let focusCountBefore = host.focusedTabs.count
				let c2Handle = host.emitPopupCreated(profile: profileHandle, sourceTab: t1Handle, url: "https://child2.example/", inBackground: true)
				let c2 = coordinator.snapshot.items.first(where: { coordinator.liveHandle(for: $0.id) == c2Handle })!
				precondition(coordinator.displayedItems.map(\.id) == [t2.id, t1.id, c2.id, c1.id])
				precondition(coordinator.activeItem?.id == c1.id, "background popup must not steal activeItemID")
				precondition(visibleAttachedHandle(in: host) == c1Handle, "background popup must not steal stage attachment")
				precondition(host.focusedTabs.count == focusCountBefore, "background popup must not call tab_focus")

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

				// Open same-site popup link from a Pinned tab -> inserted at sortOrder == 0 (top of Today).
				let fromPinHandle = host.emitPopupCreated(profile: profileHandle, sourceTab: pinHandle, url: "https://docs.pin.example/", inBackground: false)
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

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()
			host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
				host.emitProfileReady(profileHandle)

				let handle = host.emitPopupCreated(profile: profileHandle, sourceTab: 0, url: "https://docs.example/")
				let itemID = coordinator.displayedItems[0].id
				let createdCount = host.createdTabs.count

				coordinator.pinItem(itemID)
				var item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .pinned && item.anchorURL == "https://docs.example/")
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(host.closedTabs.isEmpty && host.createdTabs.count == createdCount)

				coordinator.promoteToFavorite(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .favorite && item.spaceID == nil)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(host.closedTabs.isEmpty && host.createdTabs.count == createdCount)

				coordinator.demoteFromFavorite(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .pinned && item.spaceID == coordinator.activeSpace?.id)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(host.closedTabs.isEmpty && host.createdTabs.count == createdCount)

				coordinator.unpinItem(itemID)
				item = coordinator.snapshot.items.first(where: { $0.id == itemID })!
				precondition(item.section == .today && item.spaceID == coordinator.activeSpace?.id)
				precondition(coordinator.liveHandle(for: itemID) == handle)
				precondition(host.closedTabs.isEmpty && host.createdTabs.count == createdCount)
			}
		} catch {
			preconditionFailure("testPinUnpinPromoteDemotePreservesLiveHandle failed: \(error)")
		}
	}

	// MARK: - Test 8

	static func testDeleteActiveSpaceWithFavoriteAcrossProfiles() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let p1 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		let fav1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			sortOrder: 0
		)
		let s1 = SpaceRecord(profileID: p1.id, name: "WorkSpace", sortOrder: 0, activeItemID: fav1.id)
		let s2 = SpaceRecord(profileID: p2.id, name: "HomeSpace", sortOrder: 1, activeItemID: nil)

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [fav1], setActiveSpaceID: s1.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let p1Handle = coordinator.profileHandle(for: p1.id)!
				host.emitProfileReady(p1Handle)
				let favHandle = coordinator.liveHandle(for: fav1.id)!
				precondition(visibleAttachedHandle(in: host) == favHandle)

				try coordinator.deleteSpace(s1.id)
				precondition(coordinator.activeSpace?.id == s2.id)
				precondition(visibleAttachedHandle(in: host) == nil,
				             "deleting an active Space whose active item was a Favorite must detach it before switching profiles")
				precondition(host.detachCalls.contains(favHandle))
				precondition(host.liveTabs.contains(favHandle), "profile-wide Favorite must remain live")

				// Deleting the final Space must also leave stage detached and clean.
				try coordinator.deleteSpace(s2.id)
				precondition(coordinator.activeSpace == nil && visibleAttachedHandle(in: host) == nil)
			}
		} catch {
			preconditionFailure("testDeleteActiveSpaceWithFavoriteAcrossProfiles failed: \(error)")
		}
	}

	// MARK: - Test 9

	static func testReassignSpaceProfileClearsStaleFavoriteActiveItem() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let p1 = ProfileRecord(engineKey: "p1", name: "P1", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "p2", name: "P2", sortOrder: 1)
		let fav1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			sortOrder: 0
		)
		let s1 = SpaceRecord(profileID: p1.id, name: "Shared", sortOrder: 0, activeItemID: fav1.id)

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [p1, p2], spaces: [s1], items: [fav1], setActiveSpaceID: s1.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let p1Handle = coordinator.profileHandle(for: p1.id)!
				host.emitProfileReady(p1Handle)
				let favHandle = coordinator.liveHandle(for: fav1.id)!
				precondition(visibleAttachedHandle(in: host) == favHandle)

				try coordinator.reassignSpaceProfile(s1.id, to: p2.id)
				precondition(coordinator.activeSpace?.profileID == p2.id)
				precondition(coordinator.activeSpace?.activeItemID == nil,
				             "reassigning a Space to a new Profile must clear stale activeItemID")
				precondition(coordinator.activeItem == nil)
				precondition(visibleAttachedHandle(in: host) == nil)
				precondition(host.detachCalls.contains(favHandle))

				let persistedSpace = try store.loadSnapshot().spaces.first(where: { $0.id == s1.id })!
				precondition(persistedSpace.profileID == p2.id && persistedSpace.activeItemID == nil)

				// Also verify WorkspaceStore.updateSpace directly clears stale cross-profile activeItemID.
				var directSpace = persistedSpace
				directSpace.profileID = p1.id
				directSpace.activeItemID = nil
				try store.updateSpace(directSpace)
				directSpace.activeItemID = fav1.id
				try store.updateSpace(directSpace)
				directSpace.profileID = p2.id
				try store.updateSpace(directSpace)
				let reloaded = try store.loadSnapshot().spaces.first(where: { $0.id == s1.id })!
				precondition(reloaded.activeItemID == nil)
			}
		} catch {
			preconditionFailure("testReassignSpaceProfileClearsStaleFavoriteActiveItem failed: \(error)")
		}
	}

	// MARK: - Test 10

	static func testBackgroundSpaceCloseAndPreReadyPendingActivation() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let p1 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		var s1 = SpaceRecord(profileID: p1.id, name: "S1", sortOrder: 0)
		var s2 = SpaceRecord(profileID: p1.id, name: "S2", sortOrder: 1)
		let pin1 = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .tab, title: "Pin1", anchorURL: "https://one.example/", sortOrder: 0)
		let pin2 = SidebarItemRecord(profileID: p1.id, spaceID: s2.id, section: .pinned, kind: .tab, title: "Pin2", anchorURL: "https://two.example/", sortOrder: 0)
		s1.activeItemID = pin1.id
		s2.activeItemID = pin2.id

		let hostA = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [p1], spaces: [s1, s2], items: [pin1, pin2], setActiveSpaceID: s2.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			hostA.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let p1Handle = coordinator.profileHandle(for: p1.id)!
				hostA.emitProfileReady(p1Handle)
				let pin2Handle = coordinator.liveHandle(for: pin2.id)!

				// Switch to S1 so S2 becomes a background Space with a live pinned tab.
				coordinator.switchToSpace(s1.id)
				let pin1Handle = coordinator.liveHandle(for: pin1.id)!
				precondition(visibleAttachedHandle(in: hostA) == pin1Handle)

				// Emit RI_CLOSE_REQUESTED for background Space S2's pinned tab.
				hostA.emit(RI_CLOSE_REQUESTED, profile: p1Handle, tab: pin2Handle)
				precondition(hostA.closedTabs.contains(pin2Handle))
				precondition(coordinator.liveHandle(for: pin2.id) == nil)
				precondition(coordinator.snapshot.spaces.first(where: { $0.id == s2.id })?.activeItemID == nil,
				             "closing a background Space's active pinned tab must clear that Space's activeItemID")
				precondition(coordinator.activeSpace?.id == s1.id && visibleAttachedHandle(in: hostA) == pin1Handle)
			}
		} catch {
			preconditionFailure("testBackgroundSpaceCloseAndPreReadyPendingActivation part A failed: \(error)")
		}

		// Part B: closing a pending-activation item before RI_PROFILE_READY must cancel pending activation.
		let hostB = TestSDKHost(capabilities: testCapabilities)
		let dbURL2 = tempDir.appendingPathComponent("workspace-pre-ready.sqlite")
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL2)
			try seedStore.applyImport(profiles: [p1], spaces: [s1], items: [pin1], setActiveSpaceID: s1.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL2)
			hostB.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let p1Handle = coordinator.profileHandle(for: p1.id)!
				coordinator.activateItem(pin1.id)
				precondition(hostB.createdTabs.isEmpty, "must not create tab before RI_PROFILE_READY")
				coordinator.closeItem(pin1.id)
				hostB.emitProfileReady(p1Handle)
				precondition(hostB.createdTabs.isEmpty,
				             "closing a pre-ready item must cancel its pending activation")
			}
		} catch {
			preconditionFailure("testBackgroundSpaceCloseAndPreReadyPendingActivation part B failed: \(error)")
		}
	}

	// MARK: - Test 11

	static func testFailedProfileReadyAllowsRetryAndLateReadyOnSwitchedSpace() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let p1 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
		var s1 = SpaceRecord(profileID: p1.id, name: "WorkSpace", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "HomeSpace", sortOrder: 1, activeItemID: nil)
		let pin1 = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .tab, title: "Docs", anchorURL: "https://docs.example/", sortOrder: 0)
		s1.activeItemID = pin1.id

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [pin1], setActiveSpaceID: s1.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let failedHandle = coordinator.profileHandle(for: p1.id)!
				host.emit(RI_PROFILE_READY, profile: failedHandle, code: Int32(RI_NOT_READY.rawValue))
				precondition(!coordinator.isProfileReady(p1.id))
				precondition(coordinator.profileHandle(for: p1.id) == nil, "failed RI_PROFILE_READY must clear profile handle")
				precondition(host.closedProfiles.contains(failedHandle), "failed profile handle must be closed")
				precondition(host.createdTabs.isEmpty)

				// Retrying activation after failed ready must reopen the profile cleanly.
				coordinator.activateItem(pin1.id)
				let retryHandle = coordinator.profileHandle(for: p1.id)!
				precondition(retryHandle != failedHandle && host.openedProfiles.count == 2)

				// Switch away to S2 (on P2) before P1 finishes initializing.
				coordinator.switchToSpace(s2.id)
				let p2Handle = coordinator.profileHandle(for: p2.id)!

				// Late RI_PROFILE_READY for P1 must NOT instantiate S1's active item while S2 is active.
				host.emitProfileReady(retryHandle)
				precondition(coordinator.isProfileReady(p1.id))
				precondition(host.createdTabs.isEmpty,
				             "late RI_PROFILE_READY for non-active profile must not instantiate tabs")
				precondition(visibleAttachedHandle(in: host) == nil)

				host.emitProfileReady(p2Handle)
				precondition(host.createdTabs.isEmpty)
			}
		} catch {
			preconditionFailure("testFailedProfileReadyAllowsRetryAndLateReadyOnSwitchedSpace failed: \(error)")
		}
	}

	// MARK: - Test 12

	static func testDormantDragDropAndCrossSpaceMoveClearsSourceActiveItem() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let s1 = SpaceRecord(profileID: p1.id, name: "S1", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p1.id, name: "S2", sortOrder: 1)
		let pinA = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .tab, title: "A", anchorURL: "https://a.example/", sortOrder: 0)
		let pinB = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .tab, title: "B", anchorURL: "https://b.example/", sortOrder: 1)
		let folder = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .folder, title: "Folder", sortOrder: 2)
		let childPin = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, parentFolderID: folder.id, section: .pinned, kind: .tab, title: "Child", anchorURL: "https://child.example/", sortOrder: 0)

		var s1WithActive = s1
		s1WithActive.activeItemID = childPin.id

		let host = TestSDKHost(capabilities: testCapabilities)
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [p1],
				spaces: [s1WithActive, s2],
				items: [pinA, pinB, folder, childPin],
				setActiveSpaceID: s1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				// Dormant items (isLive == false) must drag-and-drop cleanly by UUID without handle collisions.
				let window = NSApp.windows.first { $0.delegate === coordinator }!
				let model = (window.contentView as! ArcLayoutContainerView).sidebar.model
				precondition(
					model.visiblePinnedNodes.allSatisfy { !$0.isLive }
						&& model.visibleTodayNodes.allSatisfy { !$0.isLive }
						&& !model.snapshot.hasActiveLiveTab
				)

				let provider = model.beginDrag(pinB.id)
				precondition(model.target(relativeTo: pinA.id, lowerHalf: false) == .before(pinA.id))
				precondition(model.acceptDrop(providers: [provider], target: .before(pinA.id)))
				model.endDragSession(cancelled: false)
				let deadline = Date(timeIntervalSinceNow: 1)
				while model.hasActiveDrag && Date() < deadline {
					RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
				}
				precondition(!model.hasActiveDrag)
				precondition(coordinator.displayedItems.map(\.id) == [pinB.id, pinA.id, childPin.id],
				             "dormant items must reorder cleanly by UUID")
				precondition(host.createdTabs.isEmpty)

				// Moving a folder subtree across Spaces must clear stale active_item_id on the source Space.
				try coordinator.moveItem(folder.id, toSection: .pinned, spaceID: s2.id, parentFolderID: nil)
				let updatedS1 = coordinator.snapshot.spaces.first(where: { $0.id == s1.id })!
				precondition(updatedS1.activeItemID == nil,
				             "moving a folder subtree to another Space must clear stale active_item_id on source Space")
				let persistedS1 = try store.loadSnapshot().spaces.first(where: { $0.id == s1.id })!
				precondition(persistedS1.activeItemID == nil)
				let movedChild = coordinator.snapshot.items.first(where: { $0.id == childPin.id })!
				precondition(movedChild.spaceID == s2.id)
			}
		} catch {
			preconditionFailure("testDormantDragDropAndCrossSpaceMoveClearsSourceActiveItem failed: \(error)")
		}
	}

	static func testCrossProfileMoveClosesSourceHandleAndOpensCleanlyInTargetProfile() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
			let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
			let spaceA = SpaceRecord(profileID: profileA.id, name: "Work", sortOrder: 0)
			let spaceB = SpaceRecord(profileID: profileB.id, name: "Home", sortOrder: 1)
			let tabA = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .today,
				kind: .tab,
				title: "Cross Move Tab",
				currentURL: "https://cross.example/path",
				iconName: "star",
				sortOrder: 0
			)
			let folderA = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .pinned,
				kind: .folder,
				title: "Cross Folder",
				sortOrder: 0
			)
			let folderChild = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				parentFolderID: folderA.id,
				section: .pinned,
				kind: .tab,
				title: "Folder Pin",
				anchorURL: "https://pin.example/anchor",
				sortOrder: 0
			)
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profileA, profileB],
				spaces: [spaceA, spaceB],
				items: [tabA, folderA, folderChild],
				setActiveSpaceID: spaceA.id
			)
			seedStore.close()

			let host = TestSDKHost(capabilities: testCapabilities)
			let store = try WorkspaceStore(databaseURL: dbURL)
			host.withAPI { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let handleA = host.openedProfiles.first(where: { $0.key == "work" })!.handle
				host.emitProfileReady(handleA)
				coordinator.activateItem(tabA.id)
				let sourceTabHandle = host.createdTabs.last!.handle
				precondition(host.liveTabs.contains(sourceTabHandle))

				// Switch to Space B (Profile B) and drop tabA into Space B's Today list.
				coordinator.switchToSpace(spaceB.id)
				let handleB = host.openedProfiles.first(where: { $0.key == "personal" })!.handle
				host.emitProfileReady(handleB)

				coordinator.sidebarMoveItem(tabA.id, toSection: .today, parentFolderID: nil, index: 0)

				precondition(host.closedTabs.contains(sourceTabHandle),
				             "cross-profile move must close the source-profile live ri_handle")
				let migratedTab = coordinator.snapshot.items.first(where: { $0.id == tabA.id })!
				precondition(migratedTab.profileID == profileB.id && migratedTab.spaceID == spaceB.id)
				precondition(migratedTab.currentURL == "https://cross.example/path" && migratedTab.iconName == "star")

				// Activating the moved tab opens a fresh live tab under Profile B with the preserved URL.
				let tabsBeforeActivate = host.createdTabs.count
				coordinator.activateItem(tabA.id)
				precondition(host.createdTabs.count == tabsBeforeActivate + 1)
				let reopenedTab = host.createdTabs.last!
				precondition(reopenedTab.profile == handleB && reopenedTab.url == "https://cross.example/path",
				             "activating cross-profile moved tab must open cleanly in target profile with preserved URL")

				// Undoing the cross-profile move closes the Profile B live handle and returns the tab to Profile A / Space A.
				precondition(coordinator.undoWorkspaceAction())
				precondition(host.closedTabs.contains(reopenedTab.handle),
				             "undoing cross-profile move must close target-profile live handle")
				let undoneTab = coordinator.snapshot.items.first(where: { $0.id == tabA.id })!
				precondition(undoneTab.profileID == profileA.id && undoneTab.spaceID == spaceA.id)

				// Moving a pinned folder subtree across profiles migrates the entire subtree cleanly.
				coordinator.moveItemToSpace(folderA.id, spaceID: spaceB.id, section: .pinned)
				let migratedFolder = coordinator.snapshot.items.first(where: { $0.id == folderA.id })!
				let migratedChild = coordinator.snapshot.items.first(where: { $0.id == folderChild.id })!
				precondition(migratedFolder.profileID == profileB.id && migratedFolder.spaceID == spaceB.id)
				precondition(migratedChild.profileID == profileB.id && migratedChild.spaceID == spaceB.id && migratedChild.anchorURL == "https://pin.example/anchor")
			}
		} catch {
			preconditionFailure("testCrossProfileMoveClosesSourceHandleAndOpensCleanlyInTargetProfile failed: \(error)")
		}
	}
}
