import AppKit
import Foundation

enum WorkspaceUndoTests {
	static func runAll() {
		testUndoStackCapacityRedoClearAndReentrancy()
		testUndoRedoClosedTodayTabAndFailedCloseSkip()
		testUndoRedoUnloadedPinnedAndFavoriteTab()
		testUndoRedoFolderMoveAndReorganizationWithoutReload()
		testUndoRedoRenameItemAndSpace()
		testUndoRedoPinPromoteDemoteUnpinWithoutReload()
		testUndoRedoTidyTabsBatch()
		testUndoRedoClearTodayBatch()
		testUndoRedoDeletedSpaceWithNestedHierarchy()
		testShortcutsAndEditMenuValidation()
		testCmdZUndoRedoWhileBrowsingWebHostView()
		testCrossSpaceMoveDetachesActiveTabAndUndoReconciles()
		testUndoTidyTabsIgnoresItemMovedOutOfToday()
		testUndoRedoSplitOrientationToggle()
		testDeleteFolderConfirmationModalArchivingUndoRedoAndToast()
		testUndoRedoPreservesInterveningLiveBrowsingStateOnSurvivingTabs()
		testWorkspacePatchTwoPassParentChildFolderSwap()
		testDeleteSpaceUndoRedoPreservesPreExistingArchiveSpaceID()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-undo-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func makeKeyEvent(_ chars: String, _ flags: NSEvent.ModifierFlags, _ keyCode: UInt16) -> NSEvent {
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

	// MARK: - Test 1: Stack Capacity, Redo Clear & Reentrancy

	static func testUndoStackCapacityRedoClearAndReentrancy() {
		let stack = WorkspaceUndoStack(capacity: 3)
		precondition(!stack.canUndo && !stack.canRedo)
		precondition(stack.undoActionName == nil && stack.redoActionName == nil)

		let profileID = UUID()
		let spaceID = UUID()
		let makeItemPatch: (Int) -> WorkspaceUndoPatch = { idx in
			let beforeItem = SidebarItemRecord(profileID: profileID, spaceID: spaceID, section: .today, kind: .tab, title: "Old \(idx)", sortOrder: idx)
			var afterItem = beforeItem
			afterItem.customTitle = "Name \(idx)"
			return WorkspaceUndoPatch(
				actionName: "Rename Tab",
				before: WorkspacePatchSlice(items: [beforeItem]),
				after: WorkspacePatchSlice(items: [afterItem])
			)
		}
		let makeSpacePatch: (String, String) -> WorkspaceUndoPatch = { oldName, newName in
			let beforeSpace = SpaceRecord(id: spaceID, profileID: profileID, name: oldName, sortOrder: 0)
			var afterSpace = beforeSpace
			afterSpace.name = newName
			return WorkspaceUndoPatch(
				actionName: "Rename Space",
				before: WorkspacePatchSlice(spaces: [beforeSpace]),
				after: WorkspacePatchSlice(spaces: [afterSpace])
			)
		}

		for idx in 0..<4 {
			stack.record(makeItemPatch(idx))
		}

		precondition(stack.undoCount == 3, "stack must evict oldest entry beyond capacity 3")
		precondition(stack.canUndo && !stack.canRedo)
		precondition(stack.undoActionName == "Rename Tab")

		var applied: [WorkspaceUndoPatch] = []
		precondition(stack.undo { entry in
			// Recording while performing undo/redo must be ignored.
			stack.record(makeSpacePatch("A", "B"))
			applied.append(entry)
			return true
		})
		precondition(stack.undoCount == 2 && stack.redoCount == 1)
		precondition(stack.redoActionName == "Rename Tab")

		// Recording a new mutation must clear the redo stack.
		stack.record(makeSpacePatch("Work", "Personal"))
		precondition(!stack.canRedo && stack.redoCount == 0 && stack.undoCount == 3)
		precondition(stack.undoActionName == "Rename Space")

		// Failing handler pops entry without pushing it to redo.
		precondition(!stack.undo { _ in false })
		precondition(stack.undoCount == 2 && !stack.canRedo)
	}

	// MARK: - Test 2: Closed Today Tab

	static func testUndoRedoClosedTodayTabAndFailedCloseSkip() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let folder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .folder, title: "Docs", sortOrder: 0)
		let tab0 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folder.id, section: .today, kind: .tab, title: "Tab 0", currentURL: "https://zero.example/", sortOrder: 0)
		let tab1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folder.id, section: .today, kind: .tab, title: "Tab 1", currentURL: "https://one.example/", sortOrder: 1)
		let tab2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folder.id, section: .today, kind: .tab, title: "Tab 2", currentURL: "https://two.example/", sortOrder: 2)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [folder, tab0, tab1, tab2],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(tab0.id)
				coordinator.activateItem(tab1.id)
				let tab1Handle = coordinator.liveHandle(for: tab1.id)!

				// Failed close must NOT record an undo entry.
				UndoMockSDK.failNextClose = true
				coordinator.closeItem(tab1.id)
				precondition(!coordinator.undoStack.canUndo, "failed tab close must not record undo")
				precondition(coordinator.snapshot.items.contains { $0.id == tab1.id })

				// Successful close records .closedTodayTab and switches active to neighbor.
				coordinator.closeItem(tab1.id)
				precondition(UndoMockSDK.closedTabs.contains(tab1Handle))
				precondition(!coordinator.snapshot.items.contains { $0.id == tab1.id })
				precondition(coordinator.searchArchives(query: "", limit: 10).count == 1)
				precondition(coordinator.undoStack.canUndo && coordinator.undoStack.undoActionName == "Close Tab")
				precondition(coordinator.activeItem?.id == tab2.id)

				// Undo restores exact folder, sortOrder=1, deletes archive, and reactivates tab1.
				precondition(coordinator.undoWorkspaceAction())
				let restored = coordinator.snapshot.items.first { $0.id == tab1.id }!
				precondition(restored.parentFolderID == folder.id && restored.sortOrder == 1)
				precondition(coordinator.searchArchives(query: "", limit: 10).isEmpty, "undo must delete the archive record")
				precondition(coordinator.activeItem?.id == tab1.id, "undo must reactivate wasActive tab")
				precondition(coordinator.liveHandle(for: tab1.id) != nil)
				let folderOrder = coordinator.snapshot.items
					.filter { $0.parentFolderID == folder.id }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(folderOrder.map(\.id) == [tab0.id, tab1.id, tab2.id])
				precondition(folderOrder.map(\.sortOrder) == [0, 1, 2])

				// Redo re-archives with same archive ID & closes live handle.
				let reopenedHandle = coordinator.liveHandle(for: tab1.id)!
				precondition(coordinator.redoWorkspaceAction())
				precondition(UndoMockSDK.closedTabs.contains(reopenedHandle))
				precondition(!coordinator.snapshot.items.contains { $0.id == tab1.id })
				precondition(coordinator.searchArchives(query: "", limit: 10).count == 1)

				// Second undo verifies archiveID consistency across redo -> undo cycle.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.searchArchives(query: "", limit: 10).isEmpty)
				precondition(coordinator.snapshot.items.contains { $0.id == tab1.id })
			}
		} catch {
			preconditionFailure("testUndoRedoClosedTodayTabAndFailedCloseSkip failed: \(error)")
		}
	}

	// MARK: - Test 3: Unloaded Pinned / Favorite Tab

	static func testUndoRedoUnloadedPinnedAndFavoriteTab() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let fav = SidebarItemRecord(
			profileID: profile.id,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			currentURL: "https://mail.example/inbox",
			sortOrder: 0
		)
		let pinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Repo",
			anchorURL: "https://github.com/org",
			currentURL: "https://github.com/org/pulls",
			sortOrder: 0
		)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [fav, pinned],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(fav.id)
				coordinator.activateItem(pinned.id)
				let pinnedHandle = coordinator.liveHandle(for: pinned.id)!

				// Failed close skips undo recording.
				UndoMockSDK.failNextClose = true
				coordinator.closeItem(pinned.id)
				precondition(!coordinator.undoStack.canUndo)

				// Unload active pinned tab -> becomes dormant with currentURL == nil, switches to fav.
				coordinator.closeItem(pinned.id)
				precondition(UndoMockSDK.closedTabs.contains(pinnedHandle))
				precondition(coordinator.liveHandle(for: pinned.id) == nil)
				precondition(coordinator.snapshot.items.first { $0.id == pinned.id }?.currentURL == nil)
				precondition(coordinator.activeItem?.id == fav.id)
				precondition(coordinator.undoStack.undoActionName == "Unload Tab")

				// Undo restores currentURL and reactivates pinned tab.
				precondition(coordinator.undoWorkspaceAction())
				let restoredPinned = coordinator.snapshot.items.first { $0.id == pinned.id }!
				precondition(restoredPinned.currentURL == "https://github.com/org/pulls")
				precondition(coordinator.activeItem?.id == pinned.id)
				let reactivatedHandle = coordinator.liveHandle(for: pinned.id)
				precondition(reactivatedHandle != nil && UndoMockSDK.attachedHandle == reactivatedHandle)

				// Redo returns pinned tab to dormant state with currentURL == nil.
				precondition(coordinator.redoWorkspaceAction())
				precondition(UndoMockSDK.closedTabs.contains(reactivatedHandle!))
				precondition(coordinator.liveHandle(for: pinned.id) == nil)
				precondition(coordinator.snapshot.items.first { $0.id == pinned.id }?.currentURL == nil)
				precondition(coordinator.activeItem?.id == fav.id)
			}
		} catch {
			preconditionFailure("testUndoRedoUnloadedPinnedAndFavoriteTab failed: \(error)")
		}
	}

	// MARK: - Test 4: Folder Move & Reorganization Without Reload

	static func testUndoRedoFolderMoveAndReorganizationWithoutReload() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let folderA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Folder A", sortOrder: 0)
		let folderB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Folder B", sortOrder: 1)
		let pin0 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folderA.id, section: .pinned, kind: .tab, title: "Pin 0", anchorURL: "https://p0.example/", sortOrder: 0)
		let pin1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folderA.id, section: .pinned, kind: .tab, title: "Pin 1", anchorURL: "https://p1.example/", sortOrder: 1)
		let pin2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folderB.id, section: .pinned, kind: .tab, title: "Pin 2", anchorURL: "https://p2.example/", sortOrder: 0)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [folderA, folderB, pin0, pin1, pin2],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(pin0.id)
				let liveHandle = coordinator.liveHandle(for: pin0.id)!
				let createdCount = UndoMockSDK.createdTabsCount

				// Move pin0 from Folder A (index 0) before pin2 in Folder B (index 0).
				coordinator.sidebarMoveItem(pin0.id, before: pin2.id)
				var moved = coordinator.snapshot.items.first { $0.id == pin0.id }!
				precondition(moved.parentFolderID == folderB.id && moved.sortOrder == 0)
				precondition(coordinator.liveHandle(for: pin0.id) == liveHandle)
				precondition(UndoMockSDK.closedTabs.isEmpty && UndoMockSDK.createdTabsCount == createdCount)

				// Undo move without reloading live tab.
				precondition(coordinator.undoWorkspaceAction())
				moved = coordinator.snapshot.items.first { $0.id == pin0.id }!
				precondition(moved.parentFolderID == folderA.id && moved.sortOrder == 0)
				let folderAChildren = coordinator.snapshot.items
					.filter { $0.parentFolderID == folderA.id }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(folderAChildren.map(\.id) == [pin0.id, pin1.id])
				precondition(coordinator.liveHandle(for: pin0.id) == liveHandle)
				precondition(UndoMockSDK.closedTabs.isEmpty && UndoMockSDK.createdTabsCount == createdCount)

				// Redo move without reloading live tab.
				precondition(coordinator.redoWorkspaceAction())
				moved = coordinator.snapshot.items.first { $0.id == pin0.id }!
				precondition(moved.parentFolderID == folderB.id && moved.sortOrder == 0)
				let folderBChildren = coordinator.snapshot.items
					.filter { $0.parentFolderID == folderB.id }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(folderBChildren.map(\.id) == [pin0.id, pin2.id])
				precondition(coordinator.liveHandle(for: pin0.id) == liveHandle)
				precondition(UndoMockSDK.closedTabs.isEmpty && UndoMockSDK.createdTabsCount == createdCount)
			}
		} catch {
			preconditionFailure("testUndoRedoFolderMoveAndReorganizationWithoutReload failed: \(error)")
		}
	}

	// MARK: - Test 5: Rename Item & Space

	static func testUndoRedoRenameItemAndSpace() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "Original Title", anchorURL: "https://example.com/", sortOrder: 0)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tab],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				coordinator.renameItem(tab.id, customTitle: "Custom Label")
				try coordinator.renameSpace(space.id, name: "Deep Work")

				precondition(coordinator.snapshot.items.first { $0.id == tab.id }?.customTitle == "Custom Label")
				precondition(coordinator.snapshot.spaces.first { $0.id == space.id }?.name == "Deep Work")

				// Undo rename space.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.snapshot.spaces.first { $0.id == space.id }?.name == "Work")

				// Undo rename item.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.snapshot.items.first { $0.id == tab.id }?.customTitle == nil)

				// Redo both.
				precondition(coordinator.redoWorkspaceAction())
				precondition(coordinator.snapshot.items.first { $0.id == tab.id }?.customTitle == "Custom Label")
				precondition(coordinator.redoWorkspaceAction())
				precondition(coordinator.snapshot.spaces.first { $0.id == space.id }?.name == "Deep Work")
			}
		} catch {
			preconditionFailure("testUndoRedoRenameItemAndSpace failed: \(error)")
		}
	}

	// MARK: - Test 6: Pin / Promote / Demote / Unpin Without Reload

	static func testUndoRedoPinPromoteDemoteUnpinWithoutReload() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let todayTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Docs",
			anchorURL: nil,
			currentURL: "https://docs.example/guide",
			sortOrder: 0
		)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [todayTab],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(todayTab.id)
				let liveHandle = coordinator.liveHandle(for: todayTab.id)!
				let createdCount = UndoMockSDK.createdTabsCount

				// 1. Pin Today -> Pinned (assigns anchorURL)
				coordinator.pinItem(todayTab.id)
				var current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .pinned && current.anchorURL == "https://docs.example/guide")

				// 2. Promote Pinned -> Favorite
				coordinator.promoteToFavorite(todayTab.id)
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .favorite && current.spaceID == nil && coordinator.activeItem?.id == todayTab.id)

				// 3. Demote Favorite -> Pinned
				coordinator.demoteFromFavorite(todayTab.id, toSection: .pinned, spaceID: space.id)
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .pinned && current.spaceID == space.id)

				// 4. Unpin Pinned -> Today
				coordinator.unpinItem(todayTab.id)
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .today && current.spaceID == space.id)

				// Undo all 4 steps in reverse, verifying anchorURL & live handle preservation.
				precondition(coordinator.undoWorkspaceAction()) // undo unpin -> pinned
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .pinned && current.anchorURL == "https://docs.example/guide")

				precondition(coordinator.undoWorkspaceAction()) // undo demote -> favorite
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .favorite && current.spaceID == nil && coordinator.activeItem?.id == todayTab.id)

				precondition(coordinator.undoWorkspaceAction()) // undo promote -> pinned
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .pinned && current.spaceID == space.id)

				precondition(coordinator.undoWorkspaceAction()) // undo pin -> today & clears anchorURL back to nil
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .today && current.anchorURL == nil)

				// Redo pin -> pinned & restores anchorURL
				precondition(coordinator.redoWorkspaceAction())
				current = coordinator.snapshot.items.first { $0.id == todayTab.id }!
				precondition(current.section == .pinned && current.anchorURL == "https://docs.example/guide")

				precondition(coordinator.liveHandle(for: todayTab.id) == liveHandle)
				precondition(UndoMockSDK.closedTabs.isEmpty && UndoMockSDK.createdTabsCount == createdCount)
			}
		} catch {
			preconditionFailure("testUndoRedoPinPromoteDemoteUnpinWithoutReload failed: \(error)")
		}
	}

	// MARK: - Test 7: Tidy Tabs Batch

	static func testUndoRedoTidyTabsBatch() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let existingFolder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .folder, title: "Manual", sortOrder: 0)
		let dev1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Repo", currentURL: "https://github.com/org/repo", sortOrder: 1)
		let doc1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Tokio Docs", currentURL: "https://docs.rs/tokio", sortOrder: 2)
		let dev2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Q&A", currentURL: "https://stackoverflow.com/questions/42", sortOrder: 3)
		let singleton = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Singleton", currentURL: "https://unique.example/", sortOrder: 4)
		let doc2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "MDN", currentURL: "https://developer.mozilla.org/en-US/docs/Web", sortOrder: 5)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [existingFolder, dev1, doc1, dev2, singleton, doc2],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)
				coordinator.activateItem(dev1.id)
				let liveDev1Handle = coordinator.liveHandle(for: dev1.id)!
				let createdCount = UndoMockSDK.createdTabsCount

				let result = coordinator.tidyTodayTabs(in: space.id)!
				precondition(result.createdFolderIDs.count == 2)
				precondition(coordinator.undoStack.undoActionName == "Tidy Tabs")

				// Undo Tidy Tabs: restores all root positions and deletes Tidy folders.
				precondition(coordinator.undoWorkspaceAction())
				let rootAfterUndo = coordinator.snapshot.items
					.filter { $0.spaceID == space.id && $0.section == .today && $0.parentFolderID == nil }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(rootAfterUndo.map(\.id) == [existingFolder.id, dev1.id, doc1.id, dev2.id, singleton.id, doc2.id])
				precondition(rootAfterUndo.map(\.sortOrder) == [0, 1, 2, 3, 4, 5])
				for createdID in result.createdFolderIDs {
					precondition(!coordinator.snapshot.items.contains { $0.id == createdID })
				}
				precondition(coordinator.liveHandle(for: dev1.id) == liveDev1Handle)
				precondition(UndoMockSDK.closedTabs.isEmpty && UndoMockSDK.createdTabsCount == createdCount)

				// Redo Tidy Tabs: recreates folders with original IDs and regroups.
				precondition(coordinator.redoWorkspaceAction())
				for createdID in result.createdFolderIDs {
					precondition(coordinator.snapshot.items.contains { $0.id == createdID && $0.kind == .folder })
				}
				let reloadedDev1 = coordinator.snapshot.items.first { $0.id == dev1.id }!
				let reloadedDev2 = coordinator.snapshot.items.first { $0.id == dev2.id }!
				precondition(reloadedDev1.parentFolderID != nil && reloadedDev1.parentFolderID == reloadedDev2.parentFolderID)
				precondition(coordinator.liveHandle(for: dev1.id) == liveDev1Handle)
			}

			// Confirm SQLite persistence on reopen.
			let verifyStore = try WorkspaceStore(databaseURL: dbURL)
			defer { verifyStore.close() }
			let persistedFolders = try verifyStore.loadSnapshot().items.filter { $0.kind == .folder }
			precondition(persistedFolders.count == 3)
		} catch {
			preconditionFailure("testUndoRedoTidyTabsBatch failed: \(error)")
		}
	}

	// MARK: - Test 8: Clear Today Batch

	static func testUndoRedoClearTodayBatch() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let pinnedTab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "Pinned", anchorURL: "https://pinned.example/", sortOrder: 0)
		let tab0 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Clear 0", currentURL: "https://c0.example/", sortOrder: 0)
		let audioTab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Audio", currentURL: "https://audio.example/", sortOrder: 1)
		let tab2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Clear 2", currentURL: "https://c2.example/", sortOrder: 2)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [pinnedTab, tab0, audioTab, tab2],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(audioTab.id)
				coordinator.setTabExemption(TabExemptionFlags(isPlayingAudio: true), for: audioTab.id)
				coordinator.activateItem(tab0.id)
				let tab0Handle = coordinator.liveHandle(for: tab0.id)!

				// 1. Active Today tab (tab0) stays open; Clear archives only unselected tab2 and Undo restores it.
				let clearedUnselected = coordinator.clearTodayTabs(in: space.id)
				precondition(clearedUnselected.map(\.title) == ["Clear 2"])
				precondition(!UndoMockSDK.closedTabs.contains(tab0Handle))
				precondition(coordinator.undoStack.undoActionName == "Clear Today Tabs")
				precondition(coordinator.undoWorkspaceAction())
				let restoredAfterUnselected = coordinator.snapshot.items
					.filter { $0.spaceID == space.id && $0.section == .today }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(restoredAfterUnselected.map(\.id) == [tab0.id, audioTab.id, tab2.id])

				// 2. Switching to Pinned tab clears all non-exempt Today tabs (tab0 & tab2) around audioTab, and Undo/Redo restores/re-archives both.
				coordinator.activateItem(pinnedTab.id)
				let cleared = coordinator.clearTodayTabs(in: space.id)
				precondition(cleared.count == 2)
				precondition(UndoMockSDK.closedTabs.contains(tab0Handle))
				precondition(coordinator.searchArchives(query: "", limit: 10).count == 2)
				precondition(coordinator.undoStack.undoActionName == "Clear Today Tabs")

				// Undo Clear Today restores both cleared tabs around protected audioTab and deletes archives.
				precondition(coordinator.undoWorkspaceAction())
				let todayAfterUndo = coordinator.snapshot.items
					.filter { $0.spaceID == space.id && $0.section == .today }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(todayAfterUndo.map(\.id) == [tab0.id, audioTab.id, tab2.id])
				precondition(todayAfterUndo.map(\.sortOrder) == [0, 1, 2])
				precondition(coordinator.searchArchives(query: "", limit: 10).isEmpty)

				// Redo Clear Today re-archives & removes both tabs again.
				precondition(coordinator.redoWorkspaceAction())
				let remaining = coordinator.snapshot.items.filter { $0.spaceID == space.id && $0.section == .today }
				precondition(remaining.map(\.id) == [audioTab.id])
				precondition(coordinator.searchArchives(query: "", limit: 10).count == 2)
			}
		} catch {
			preconditionFailure("testUndoRedoClearTodayBatch failed: \(error)")
		}
	}

	// MARK: - Test 9: Deleted Space With Nested Folders & Tabs

	static func testUndoRedoDeletedSpaceWithNestedHierarchy() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Space 1", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Space 2", sortOrder: 1)
		let s1Pin = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .pinned, kind: .tab, title: "S1 Pin", anchorURL: "https://s1.example/", sortOrder: 0)

		let outerFolder = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .pinned, kind: .folder, title: "Outer", sortOrder: 0)
		let innerFolder = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, parentFolderID: outerFolder.id, section: .pinned, kind: .folder, title: "Inner", sortOrder: 0)
		let nestedPin = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, parentFolderID: innerFolder.id, section: .pinned, kind: .tab, title: "Nested Pin", anchorURL: "https://nested.example/", sortOrder: 0)
		let s2Today = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "S2 Today", currentURL: "https://s2-today.example/", sortOrder: 0)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [s1Pin, outerFolder, innerFolder, nestedPin, s2Today],
				setActiveSpaceID: space1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.switchToSpace(space2.id)
				coordinator.activateItem(nestedPin.id)
				let s2Handle = coordinator.liveHandle(for: nestedPin.id)!

				// Delete active space2 -> closes s2Handle, switches to space1.
				try coordinator.deleteSpace(space2.id)
				precondition(UndoMockSDK.closedTabs.contains(s2Handle))
				precondition(coordinator.activeSpace?.id == space1.id)
				precondition(!coordinator.snapshot.spaces.contains { $0.id == space2.id })
				precondition(coordinator.undoStack.undoActionName == "Delete Space")

				// Undo restores space2, nested folder hierarchy, switches back to space2, and reactivates nestedPin.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.activeSpace?.id == space2.id)
				precondition(coordinator.activeItem?.id == nestedPin.id)
				let reactivatedHandle = coordinator.liveHandle(for: nestedPin.id)
				precondition(reactivatedHandle != nil && UndoMockSDK.attachedHandle == reactivatedHandle)

				let restoredItems = coordinator.snapshot.items.filter { $0.spaceID == space2.id }
				precondition(Set(restoredItems.map(\.id)) == [outerFolder.id, innerFolder.id, nestedPin.id, s2Today.id])
				precondition(restoredItems.first { $0.id == innerFolder.id }?.parentFolderID == outerFolder.id)
				precondition(restoredItems.first { $0.id == nestedPin.id }?.parentFolderID == innerFolder.id)

				// Redo deletes space2 again, closes live handle, and switches back to space1.
				precondition(coordinator.redoWorkspaceAction())
				precondition(UndoMockSDK.closedTabs.contains(reactivatedHandle!))
				precondition(coordinator.activeSpace?.id == space1.id)
				precondition(!coordinator.snapshot.spaces.contains { $0.id == space2.id })
				precondition(coordinator.snapshot.items.filter { $0.spaceID == space2.id }.isEmpty)
			}
		} catch {
			preconditionFailure("testUndoRedoDeletedSpaceWithNestedHierarchy failed: \(error)")
		}
	}

	// MARK: - Test 10: Shortcuts & Edit Menu Validation

	static func testShortcutsAndEditMenuValidation() {
		precondition(BrowserCommand(event: makeKeyEvent("T", [.command, .shift], 17)) == .reopenClosedTab)
		precondition(BrowserCommand(event: makeKeyEvent("z", .command, 6)) == .undoWorkspace)
		precondition(BrowserCommand(event: makeKeyEvent("Z", [.command, .shift], 6)) == .redoWorkspace)
		precondition(BrowserCommand(event: makeKeyEvent("z", [.command, .option], 6)) == nil)
		precondition(BrowserCommand(event: makeKeyEvent("Z", [.command, .option, .shift], 6)) == nil)

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Beta", currentURL: "https://beta.example/", sortOrder: 1)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tabA, tabB],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let mainMenu = NSApp.mainMenu!
				let fileMenu = mainMenu.items.compactMap(\.submenu).first { $0.title == "File" }!
				let editMenu = mainMenu.items.compactMap(\.submenu).first { $0.title == "Edit" }!

				let cmdZItems = editMenu.items.filter {
					$0.keyEquivalent.lowercased() == "z" && $0.keyEquivalentModifierMask == .command
				}
				let cmdShiftZItems = editMenu.items.filter {
					$0.keyEquivalent.lowercased() == "z" && $0.keyEquivalentModifierMask == [.command, .shift]
				}
				precondition(cmdZItems.count == 1 && cmdShiftZItems.count == 1,
				             "Edit menu must expose single Cmd+Z and Cmd+Shift+Z items without duplicates")

				let undoWorkspaceItem = editMenu.items.first { ($0.representedObject as? BrowserCommand) == .undoWorkspace }!
				let redoWorkspaceItem = editMenu.items.first { ($0.representedObject as? BrowserCommand) == .redoWorkspace }!
				let reopenClosedItem = fileMenu.items.first { ($0.representedObject as? BrowserCommand) == .reopenClosedTab }!

				precondition(!coordinator.validateMenuItem(undoWorkspaceItem) && undoWorkspaceItem.title == "Undo")
				precondition(!coordinator.validateMenuItem(redoWorkspaceItem) && redoWorkspaceItem.title == "Redo")
				precondition(!coordinator.validateMenuItem(reopenClosedItem))

				coordinator.closeItem(tabA.id)
				precondition(coordinator.validateMenuItem(undoWorkspaceItem) && undoWorkspaceItem.title == "Undo Close Tab")
				precondition(!coordinator.validateMenuItem(redoWorkspaceItem))
				precondition(coordinator.validateMenuItem(reopenClosedItem))

				// Cmd+Z undoes Close Tab via ArcWindow.performKeyEquivalent when no text editor is active.
				precondition(window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				precondition(coordinator.snapshot.items.contains { $0.id == tabA.id })
				precondition(!coordinator.validateMenuItem(undoWorkspaceItem))
				precondition(coordinator.validateMenuItem(redoWorkspaceItem) && redoWorkspaceItem.title == "Redo Close Tab")

				// Cmd+Shift+Z redoes Close Tab via ArcWindow.performKeyEquivalent when no text editor is active.
				precondition(window.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)))
				precondition(!coordinator.snapshot.items.contains { $0.id == tabA.id })
				precondition(coordinator.validateMenuItem(reopenClosedItem))

				// Cmd+Shift+T reopens last closed tab via ArcWindow.performKeyEquivalent.
				precondition(window.performKeyEquivalent(with: makeKeyEvent("T", [.command, .shift], 17)))
				let reopened = coordinator.snapshot.items.first { $0.title == "Alpha" && $0.currentURL == "https://alpha.example/" }
				precondition(reopened != nil)
				precondition(!coordinator.validateMenuItem(reopenClosedItem))

				// Smart Cmd+Z / Cmd+Shift+Z preserves native text undo/redo when an editable NSTextView is first responder.
				coordinator.closeItem(tabB.id)
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id })

				let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 220, height: 32))
				textView.isEditable = true
				textView.allowsUndo = true
				window.contentView?.addSubview(textView)
				defer {
					window.makeFirstResponder(nil)
					textView.removeFromSuperview()
				}
				precondition(window.makeFirstResponder(textView))

				// Empty editable text field must not fall through and undo the closed tab behind it.
				precondition(!coordinator.validateMenuItem(undoWorkspaceItem))
				precondition(!window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				_ = mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6))
				precondition(!undoWorkspaceItem.isEnabled)
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id },
				             "Cmd+Z in an empty editable NSTextView must not undo workspace actions")

				textView.undoManager?.groupsByEvent = false
				textView.undoManager?.beginUndoGrouping()
				textView.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
				textView.undoManager?.endUndoGrouping()
				precondition(textView.string == "hello")
				precondition(textView.undoManager?.canUndo == true)
				precondition(coordinator.validateMenuItem(undoWorkspaceItem))

				precondition(!window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)),
				             "ArcWindow must yield Cmd+Z when an editable NSTextView is first responder")
				precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				precondition(textView.string == "", "Cmd+Z must undo native text typing when editable NSTextView is focused")
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id },
				             "Cmd+Z while editing text must not reopen closed tab")

				precondition(coordinator.validateMenuItem(redoWorkspaceItem))
				precondition(!window.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)),
				             "ArcWindow must yield Cmd+Shift+Z when an editable NSTextView is first responder")
				precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)))
				precondition(textView.string == "hello", "Cmd+Shift+Z must redo native text typing when editable NSTextView is focused")
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id })

				// Leaving the text field restores workspace Cmd+Z undo.
				window.makeFirstResponder(nil)
				precondition(coordinator.validateMenuItem(undoWorkspaceItem) && undoWorkspaceItem.title == "Undo Close Tab")
				precondition(window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				precondition(coordinator.snapshot.items.contains { $0.id == tabB.id })
			}
		} catch {
			preconditionFailure("testShortcutsAndEditMenuValidation failed: \(error)")
		}
	}

	static func testCmdZUndoRedoWhileBrowsingWebHostView() {
		final class MockWebContentView: NSView {
			override var acceptsFirstResponder: Bool { true }
		}

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Beta", currentURL: "https://beta.example/", sortOrder: 1)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tabA, tabB],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)
				coordinator.activateItem(tabA.id)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let mainMenu = NSApp.mainMenu!
				let mockWebView = MockWebContentView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
				coordinator.stageView.webHostView.addSubview(mockWebView)
				defer {
					window.makeFirstResponder(nil)
					mockWebView.removeFromSuperview()
				}
				precondition(window.makeFirstResponder(mockWebView))
				precondition((window.firstResponder as? NSView) === mockWebView)

				// When no workspace undo exists, Cmd+Z yields to the web view responder.
				precondition(coordinator.shouldRouteKeyEquivalentToWebView(.undoWorkspace))
				precondition(!window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))

				// After closing a tab while browsing, Cmd+Z / Cmd+Shift+Z still yields to the web view first
				// so web inputs can undo/redo; unhandled events bounce back via mainMenu to restore/redo the tab.
				coordinator.closeItem(tabB.id)
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id })
				precondition((window.firstResponder as? NSView) === mockWebView)
				precondition(coordinator.shouldRouteKeyEquivalentToWebView(.undoWorkspace))
				precondition(coordinator.shouldRouteKeyEquivalentToWebView(.redoWorkspace))

				precondition(!window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)),
				             "Cmd+Z while focused in webHostView must yield to the web view first")
				precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)),
				             "unhandled Cmd+Z routed to mainMenu must restore closed tab")
				precondition(coordinator.snapshot.items.contains { $0.id == tabB.id })

				precondition(!window.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)),
				             "Cmd+Shift+Z while focused in webHostView must yield to the web view first")
				precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("Z", [.command, .shift], 6)),
				             "unhandled Cmd+Shift+Z routed to mainMenu must redo closing tab")
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id })

				// Focusing an editable NSTextView still preserves native text undo instead of restoring tabB.
				let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
				textView.isEditable = true
				textView.allowsUndo = true
				window.contentView?.addSubview(textView)
				defer {
					window.makeFirstResponder(nil)
					textView.removeFromSuperview()
				}
				precondition(window.makeFirstResponder(textView))
				textView.undoManager?.groupsByEvent = false
				textView.undoManager?.beginUndoGrouping()
				textView.insertText("draft", replacementRange: NSRange(location: 0, length: 0))
				textView.undoManager?.endUndoGrouping()
				precondition(!window.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				precondition(mainMenu.performKeyEquivalent(with: makeKeyEvent("z", .command, 6)))
				precondition(textView.string == "")
				precondition(!coordinator.snapshot.items.contains { $0.id == tabB.id })
			}
		} catch {
			preconditionFailure("testCmdZUndoRedoWhileBrowsingWebHostView failed: \(error)")
		}
	}

	// MARK: - Test 11: Cross-Space Move Detaches Active Tab

	static func testCrossSpaceMoveDetachesActiveTabAndUndoReconciles() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Space 1", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Space 2", sortOrder: 1)
		let fav = SidebarItemRecord(
			profileID: profile.id,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			currentURL: "https://mail.example/",
			sortOrder: 0
		)
		let s2Pinned = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space2.id,
			section: .pinned,
			kind: .tab,
			title: "S2 Pin",
			anchorURL: "https://s2.example/",
			currentURL: "https://s2.example/",
			sortOrder: 0
		)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [fav, s2Pinned],
				setActiveSpaceID: space1.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				// Activate Favorite in Space 1, then demote it to Space 2.
				coordinator.activateItem(fav.id)
				let favHandle = coordinator.liveHandle(for: fav.id)!
				precondition(UndoMockSDK.attachedHandle == favHandle)
				precondition(coordinator.activeSpace?.id == space1.id)
				precondition(coordinator.activeSpace?.activeItemID == fav.id)

				UndoMockSDK.detachedTabs.removeAll()
				coordinator.demoteFromFavorite(fav.id, toSection: .pinned, spaceID: space2.id)
				precondition(UndoMockSDK.detachedTabs.contains(favHandle), "moving active Favorite to another space must call tab_detach")
				precondition(UndoMockSDK.attachedHandle == nil, "layout.stage must not retain a tab moved to another space")
				precondition(coordinator.activeSpace?.id == space1.id)
				precondition(coordinator.activeSpace?.activeItemID == nil)

				// Undoing restores fav to Favorites and symmetrically restores active selection & attachment in Space 1.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.snapshot.items.first { $0.id == fav.id }?.section == .favorite)
				precondition(coordinator.activeSpace?.id == space1.id && coordinator.activeSpace?.activeItemID == fav.id)
				precondition(UndoMockSDK.attachedHandle == favHandle)

				// Switch to Space 2, activate s2Pinned, move it to Space 1 while Space 2 is active.
				coordinator.switchToSpace(space2.id)
				coordinator.activateItem(s2Pinned.id)
				let s2Handle = coordinator.liveHandle(for: s2Pinned.id)!
				precondition(UndoMockSDK.attachedHandle == s2Handle)

				UndoMockSDK.detachedTabs.removeAll()
				try coordinator.moveItem(s2Pinned.id, toSection: .pinned, spaceID: space1.id, parentFolderID: nil, index: 0)
				precondition(UndoMockSDK.detachedTabs.contains(s2Handle))
				precondition(UndoMockSDK.attachedHandle == nil)
				precondition(coordinator.activeSpace?.id == space2.id && coordinator.activeSpace?.activeItemID == nil)

				// Switch to Space 1, activate s2Pinned there, then undo move back to Space 2 -> must detach from Space 1.
				coordinator.switchToSpace(space1.id)
				coordinator.activateItem(s2Pinned.id)
				precondition(UndoMockSDK.attachedHandle == s2Handle)
				UndoMockSDK.detachedTabs.removeAll()
				precondition(coordinator.undoWorkspaceAction())
				precondition(UndoMockSDK.detachedTabs.contains(s2Handle), "undoing cross-space move of attached tab must call tab_detach")
				precondition(UndoMockSDK.attachedHandle == nil)
				precondition(coordinator.activeSpace?.id == space1.id && coordinator.activeSpace?.activeItemID == nil)
				precondition(coordinator.snapshot.items.first { $0.id == s2Pinned.id }?.spaceID == space2.id)
			}
		} catch {
			preconditionFailure("testCrossSpaceMoveDetachesActiveTabAndUndoReconciles failed: \(error)")
		}
	}

	// MARK: - Test 12: undoTidyTabs Guards Against Non-Today Items

	static func testUndoTidyTabsIgnoresItemMovedOutOfToday() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let pinnedExisting = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .tab, title: "Pinned", anchorURL: "https://pin.example/", sortOrder: 0)
		let pinnedFolder = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .pinned, kind: .folder, title: "Pinned Folder", sortOrder: 1)
		let dev1 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Repo", currentURL: "https://github.com/org/repo", sortOrder: 0)
		let dev2 = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Q&A", currentURL: "https://stackoverflow.com/questions/42", sortOrder: 1)
		let singleton = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Singleton", currentURL: "https://unique.example/", sortOrder: 2)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [pinnedExisting, pinnedFolder, dev1, dev2, singleton],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let tidyResult = coordinator.tidyTodayTabs(in: space.id)!
				precondition(tidyResult.createdFolderIDs.count == 1)

				// Move dev1 out of Today into a Pinned folder before running undoTidyTabs.
				try store.moveItem(
					itemID: dev1.id,
					toSection: .pinned,
					spaceID: space.id,
					parentFolderID: pinnedFolder.id,
					index: 0
				)
				try store.undoTidyTabs(
					spaceID: space.id,
					createdFolderIDs: tidyResult.createdFolderIDs,
					originalLocations: tidyResult.originalLocations
				)

				let snapshot = try store.loadSnapshot()
				let reloadedDev1 = snapshot.items.first { $0.id == dev1.id }!
				precondition(reloadedDev1.section == .pinned && reloadedDev1.parentFolderID == pinnedFolder.id && reloadedDev1.sortOrder == 0,
				             "undoTidyTabs must not touch items moved out of Today")

				let reloadedPinnedExisting = snapshot.items.first { $0.id == pinnedExisting.id }!
				let reloadedPinnedFolder = snapshot.items.first { $0.id == pinnedFolder.id }!
				precondition(reloadedPinnedExisting.sortOrder == 0 && reloadedPinnedFolder.sortOrder == 1)

				let todayItems = snapshot.items
					.filter { $0.spaceID == space.id && $0.section == .today }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(todayItems.map(\.id) == [singleton.id, dev2.id])
				precondition(todayItems.map(\.sortOrder) == [0, 1])
			}
		} catch {
			preconditionFailure("testUndoTidyTabsIgnoresItemMovedOutOfToday failed: \(error)")
		}
	}

	// MARK: - Test 13: Split Orientation Toggle Undo & Redo

	static func testUndoRedoSplitOrientationToggle() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Beta", currentURL: "https://beta.example/", sortOrder: 1)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tabA, tabB],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			var groupID: UUID?
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(tabA.id)
				let group = coordinator.splitItems([tabA.id, tabB.id])!
				groupID = group.id
				precondition(group.orientation == .horizontal)
				precondition(coordinator.stageView.splitOrientation == .horizontal)

				// Toggle to vertical split view -> records undoable .changedSplitOrientation.
				coordinator.toggleActiveSplitOrientation()
				precondition(coordinator.snapshot.splitGroups.first(where: { $0.id == group.id })?.orientation == .vertical)
				precondition(coordinator.stageView.splitOrientation == .vertical)
				precondition(coordinator.sidebarView.model.splitOrientation(for: group.id) == .vertical)
				precondition(coordinator.undoStack.undoActionName == "Convert to Vertical Split View")

				// Undo reverts to horizontal split view in store, stage, and sidebar model.
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.snapshot.splitGroups.first(where: { $0.id == group.id })?.orientation == .horizontal)
				precondition(coordinator.stageView.splitOrientation == .horizontal)
				precondition(coordinator.sidebarView.model.splitOrientation(for: group.id) == .horizontal)
				precondition(coordinator.undoStack.redoActionName == "Convert to Vertical Split View")

				// Redo restores vertical split view.
				precondition(coordinator.redoWorkspaceAction())
				precondition(coordinator.snapshot.splitGroups.first(where: { $0.id == group.id })?.orientation == .vertical)
				precondition(coordinator.stageView.splitOrientation == .vertical)
				precondition(coordinator.sidebarView.model.splitOrientation(for: group.id) == .vertical)
			}

			// Confirm SQLite persistence across reopen.
			let verifyStore = try WorkspaceStore(databaseURL: dbURL)
			defer { verifyStore.close() }
			let persisted = try verifyStore.loadSnapshot().splitGroups.first(where: { $0.id == groupID })
			precondition(persisted?.orientation == .vertical, "vertical split orientation must persist in SQLite")
		} catch {
			preconditionFailure("testUndoRedoSplitOrientationToggle failed: \(error)")
		}
	}

	// MARK: - 15. Delete Folder Confirmation Modal, Full Tab Archiving, Undo/Redo, and Undo Toast

	static func testDeleteFolderConfirmationModalArchivingUndoRedoAndToast() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()
		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
			let rootFolder = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .folder,
				title: "Projects",
				sortOrder: 0
			)
			let nestedFolder = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				parentFolderID: rootFolder.id,
				section: .pinned,
				kind: .folder,
				title: "Specs",
				sortOrder: 0
			)
			let directTab = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				parentFolderID: rootFolder.id,
				section: .pinned,
				kind: .tab,
				title: "Roadmap",
				anchorURL: "https://roadmap.example/",
				currentURL: "https://roadmap.example/",
				sortOrder: 1
			)
			let nestedTab = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				parentFolderID: nestedFolder.id,
				section: .pinned,
				kind: .tab,
				title: "Design Doc",
				anchorURL: "https://design.example/spec",
				currentURL: "https://design.example/spec",
				sortOrder: 0
			)
			let emptyFolder = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .folder,
				title: "Empty",
				sortOrder: 1
			)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [rootFolder, nestedFolder, directTab, nestedTab, emptyFolder],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)
				coordinator.activateItem(nestedTab.id)

				// 1. Deleting a non-empty folder from the sidebar presents the Arc confirmation modal.
				coordinator.sidebarDeleteFolder(rootFolder.id)
				precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .deleteFolder(rootFolder.id),
				             "deleting a non-empty folder must present DeleteFolderModalView")
				precondition(coordinator.snapshot.items.contains(where: { $0.id == rootFolder.id }),
				             "folder must remain intact until confirmation")

				// 2. Cancelling the confirmation modal leaves folder and children intact with zero archives.
				precondition(ArcModalPresenter.cancelActiveModal(in: coordinator.window))
				precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
				precondition(coordinator.snapshot.items.contains(where: { $0.id == rootFolder.id }) &&
				             coordinator.snapshot.items.contains(where: { $0.id == nestedTab.id }),
				             "cancelling Delete Folder modal must keep folder and descendants intact")
				let archivesAfterCancel = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(archivesAfterCancel.isEmpty)

				// 3. Confirming deletes the nested subtree, archives all descendant tabs, records Undo, and shows Undo toast.
				coordinator.sidebarDeleteFolder(rootFolder.id)
				precondition(ArcModalPresenter.confirmActiveModal(in: coordinator.window))
				precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
				precondition(!coordinator.snapshot.items.contains(where: { $0.id == rootFolder.id }) &&
				             !coordinator.snapshot.items.contains(where: { $0.id == nestedFolder.id }) &&
				             !coordinator.snapshot.items.contains(where: { $0.id == directTab.id }) &&
				             !coordinator.snapshot.items.contains(where: { $0.id == nestedTab.id }),
				             "confirming Delete Folder must remove the entire folder subtree")
				let archivesAfterDelete = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(archivesAfterDelete.count == 2,
				             "deleting a folder must archive all descendant tabs including pinned and nested tabs, got \(archivesAfterDelete.count)")
				let archivedURLs = Set(archivesAfterDelete.map(\.url))
				precondition(archivedURLs == Set(["https://roadmap.example/", "https://design.example/spec"]),
				             "archived URLs must match all descendant tabs")
				precondition(coordinator.undoStack.undoActionName == "Delete Folder",
				             "deleting a folder must push a Delete Folder undo entry")
				precondition(coordinator.layout.isToastVisible &&
				             coordinator.layout.activeToastMessage == "Folders deleted! Use \u{2318}Z to undo." &&
				             coordinator.layout.activeToastKeycapToken == "\u{2318}Z" &&
				             coordinator.layout.toastIcon.isHidden &&
				             coordinator.layout.activeToastIconSymbolName == nil,
				             "deleting a folder must show top-right Undo toast with Cmd+Z keycap and no leading checkmark")

				// 4. Undo (Cmd+Z) restores the full nested folder subtree, clears created archives, and reactivates tab.
				precondition(coordinator.undoWorkspaceAction(), "Delete Folder must support Undo")
				let restoredRoot = coordinator.snapshot.items.first(where: { $0.id == rootFolder.id })
				let restoredNested = coordinator.snapshot.items.first(where: { $0.id == nestedFolder.id })
				let restoredDirect = coordinator.snapshot.items.first(where: { $0.id == directTab.id })
				let restoredNestedTab = coordinator.snapshot.items.first(where: { $0.id == nestedTab.id })
				precondition(restoredRoot != nil &&
				             restoredNested?.parentFolderID == rootFolder.id &&
				             restoredDirect?.parentFolderID == rootFolder.id &&
				             restoredNestedTab?.parentFolderID == nestedFolder.id &&
				             restoredDirect?.section == .pinned &&
				             restoredNestedTab?.section == .pinned,
				             "Undo must restore the complete nested folder hierarchy and tab metadata")
				let archivesAfterUndo = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(archivesAfterUndo.isEmpty,
				             "Undo must remove the ArchiveRecords created by folder deletion")
				precondition(coordinator.activeItem?.id == nestedTab.id,
				             "Undo must restore active tab selection when active tab was inside deleted folder")

				// 5. Redo (Shift+Cmd+Z) re-deletes the folder subtree and re-archives its tabs cleanly.
				precondition(coordinator.redoWorkspaceAction(), "Delete Folder must support Redo")
				precondition(!coordinator.snapshot.items.contains(where: { $0.id == rootFolder.id }))
				let archivesAfterRedo = try store.listArchives(profileID: profile.id, limit: 20)
				precondition(archivesAfterRedo.count == 2)
				precondition(coordinator.layout.activeToastMessage == "Folders deleted! Use \u{2318}Z to undo.")

				// 6. Deleting an empty folder skips confirmation modal immediately while remaining undoable.
				coordinator.sidebarDeleteFolder(emptyFolder.id)
				precondition(!ArcModalPresenter.isPresented(in: coordinator.window),
				             "deleting an empty folder must not show confirmation modal")
				precondition(!coordinator.snapshot.items.contains(where: { $0.id == emptyFolder.id }))
				precondition(coordinator.undoWorkspaceAction(), "deleting an empty folder must still support Undo")
				precondition(coordinator.snapshot.items.contains(where: { $0.id == emptyFolder.id }))
			}
		} catch {
			preconditionFailure("testDeleteFolderConfirmationModalArchivingUndoRedoAndToast failed: \(error)")
		}
	}

	// MARK: - Test 16: Universal Undo Preserves Intervening Live Browsing State on Surviving Tabs

	static func testUndoRedoPreservesInterveningLiveBrowsingStateOnSurvivingTabs() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Initial Page",
			anchorURL: "https://anchor.example/",
			currentURL: "https://page1.example/",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Tab B",
			anchorURL: "https://b.example/",
			currentURL: "https://b.example/",
			sortOrder: 1
		)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [tabA, tabB],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				var clock = Date(timeIntervalSince1970: 1_700_000_000)
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					now: { clock }
				)
				defer { coordinator.stop() }
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				coordinator.activateItem(tabA.id)
				let handleA = coordinator.liveHandle(for: tabA.id)!

				// Perform unrelated structural action: rename customTitle of tabA.
				coordinator.renameItem(tabA.id, customTitle: "Renamed Label")
				precondition(coordinator.snapshot.items.first { $0.id == tabA.id }?.customTitle == "Renamed Label")

				// Now browse live in tabA: commit a new URL, page title, and newer lastActiveAt.
				clock = clock.addingTimeInterval(120)
				UndoMockSDK.emitNavigationCommitted(profile: profileHandle, tab: handleA, url: "https://page2.example/article")
				UndoMockSDK.emitTitleChanged(profile: profileHandle, tab: handleA, title: "Live Article Title", url: "https://page2.example/article")

				// Also put tabB to sleep with a saved scroll position after a structural reorder.
				coordinator.sidebarMoveItem(tabB.id, before: tabA.id)
				try! store.setTabSleeping(itemID: tabB.id, isSleeping: true, savedScroll: SavedScrollPosition(x: 12, y: 640))
				try! coordinator.reloadSnapshot()

				let navCountBeforeUndo = UndoMockSDK.navigatedTabs.count

				// 1. Undo reorder -> tabB keeps sleep & scroll state, tabA keeps page2 & live title!
				precondition(coordinator.undoWorkspaceAction())
				let tabBAfterUndo = coordinator.snapshot.items.first { $0.id == tabB.id }!
				precondition(tabBAfterUndo.isSleeping == true, "Unrelated structural undo must preserve sleep state")
				precondition(tabBAfterUndo.savedScrollX == 12 && tabBAfterUndo.savedScrollY == 640,
				             "Unrelated structural undo must preserve saved scroll position")

				// 2. Undo rename -> customTitle reverts to nil, while live URL, title, and lastActiveAt remain intact
				//    and tab_navigate is NOT called!
				precondition(coordinator.undoWorkspaceAction())
				let tabAAfterUndo = coordinator.snapshot.items.first { $0.id == tabA.id }!
				precondition(tabAAfterUndo.customTitle == nil)
				precondition(tabAAfterUndo.currentURL == "https://page2.example/article",
				             "Undo of unrelated rename must preserve intervening currentURL")
				precondition(tabAAfterUndo.title == "Live Article Title",
				             "Undo of unrelated rename must preserve intervening title")
				precondition(tabAAfterUndo.lastActiveAt == clock,
				             "Undo of unrelated rename must preserve intervening lastActiveAt")
				precondition(UndoMockSDK.navigatedTabs.count == navCountBeforeUndo,
				             "Undo of unrelated structural action must NOT navigate live WebContents")

				// 3. Redo rename -> customTitle returns, live browsing state still preserved!
				precondition(coordinator.redoWorkspaceAction())
				let tabAAfterRedo = coordinator.snapshot.items.first { $0.id == tabA.id }!
				precondition(tabAAfterRedo.customTitle == "Renamed Label")
				precondition(tabAAfterRedo.currentURL == "https://page2.example/article")
				precondition(tabAAfterRedo.title == "Live Article Title")
				precondition(UndoMockSDK.navigatedTabs.count == navCountBeforeUndo)

				// 4. By contrast, Reset Tab DOES mutate currentURL, so Undo Reset Tab MUST restore & navigate back!
				coordinator.resetItemToAnchor(tabA.id)
				precondition(coordinator.snapshot.items.first { $0.id == tabA.id }?.currentURL == "https://anchor.example/")
				let navCountBeforeResetUndo = UndoMockSDK.navigatedTabs.count
				precondition(coordinator.undoWorkspaceAction())
				precondition(coordinator.snapshot.items.first { $0.id == tabA.id }?.currentURL == "https://page2.example/article")
				precondition(UndoMockSDK.navigatedTabs.count == navCountBeforeResetUndo + 1)
				precondition(UndoMockSDK.navigatedTabs.last?.url == "https://page2.example/article")
			}
		} catch {
			preconditionFailure("testUndoRedoPreservesInterveningLiveBrowsingStateOnSurvivingTabs failed: \(error)")
		}
	}

	// MARK: - Test 17: Two-Pass Parent-Child Folder Swap in Workspace Patch Application

	static func testWorkspacePatchTwoPassParentChildFolderSwap() {
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Work", sortOrder: 0)
		let folderA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: nil, section: .pinned, kind: .folder, title: "Folder A", sortOrder: 0)
		let folderB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folderA.id, section: .pinned, kind: .folder, title: "Folder B", sortOrder: 0)
		let childTab = SidebarItemRecord(profileID: profile.id, spaceID: space.id, parentFolderID: folderB.id, section: .pinned, kind: .tab, title: "Child", anchorURL: "https://child.example/", sortOrder: 0)

		try! store.applyImport(
			profiles: [profile],
			spaces: [space],
			items: [folderA, folderB, childTab],
			setActiveSpaceID: space.id
		)

		// Invert parent-child relationship: before = (A root, B inside A), after = (B root, A inside B).
		var invertedA = folderA
		invertedA.parentFolderID = folderB.id
		var invertedB = folderB
		invertedB.parentFolderID = nil

		let beforeSlice = WorkspacePatchSlice(items: [folderA, folderB])
		let afterSlice = WorkspacePatchSlice(items: [invertedA, invertedB])

		// Forward swap (A -> B becomes B -> A) must succeed cleanly without FK conflicts.
		try! store.applyWorkspacePatch(from: beforeSlice, to: afterSlice)
		var snap = try! store.loadSnapshot()
		precondition(snap.items.first { $0.id == folderB.id }?.parentFolderID == nil)
		precondition(snap.items.first { $0.id == folderA.id }?.parentFolderID == folderB.id)
		precondition(snap.items.first { $0.id == childTab.id }?.parentFolderID == folderB.id)

		// Reverse swap (B -> A back to A -> B) must also succeed cleanly.
		try! store.applyWorkspacePatch(from: afterSlice, to: beforeSlice)
		snap = try! store.loadSnapshot()
		precondition(snap.items.first { $0.id == folderA.id }?.parentFolderID == nil)
		precondition(snap.items.first { $0.id == folderB.id }?.parentFolderID == folderA.id)
		precondition(snap.items.first { $0.id == childTab.id }?.parentFolderID == folderB.id)
	}

	// MARK: - Test 18: deleteSpace Preserves & Restores Pre-Existing Archive space_id Across Undo/Redo

	static func testDeleteSpaceUndoRedoPreservesPreExistingArchiveSpaceID() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space1 = SpaceRecord(profileID: profile.id, name: "Space 1", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profile.id, name: "Space 2", sortOrder: 1)
		let preArchivedTab = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "Old Archived", currentURL: "https://old-archive.example/", sortOrder: 0)
		let activeTab = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "Active In S2", currentURL: "https://active-s2.example/", sortOrder: 1)

		UndoMockSDK.reset()
		var api = UndoMockSDK.makeAPI()

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space1, space2],
				items: [preArchivedTab, activeTab],
				setActiveSpaceID: space2.id
			)
			let preExistingArchive = try seedStore.archiveAndDeleteTodayItem(itemID: preArchivedTab.id, reason: .closed)
			precondition(preExistingArchive.spaceID == space2.id)
			seedStore.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				UndoMockSDK.emitProfileReady(profile: profileHandle)

				// Delete space2: pre-existing archive's space_id becomes NULL via ON DELETE SET NULL.
				try coordinator.deleteSpace(space2.id)
				let archivesAfterDelete = try store.loadAllArchives(profileID: profile.id)
				let preArchiveAfterDelete = archivesAfterDelete.first { $0.id == preExistingArchive.id }!
				precondition(preArchiveAfterDelete.spaceID == nil)
				precondition(archivesAfterDelete.count == 2)

				// Undo deleteSpace: pre-existing archive's space_id MUST be restored to space2.id,
				// while the newly created deleteSpace archive is removed.
				precondition(coordinator.undoWorkspaceAction())
				let archivesAfterUndo = try store.loadAllArchives(profileID: profile.id)
				precondition(archivesAfterUndo.count == 1)
				precondition(archivesAfterUndo[0].id == preExistingArchive.id)
				precondition(archivesAfterUndo[0].spaceID == space2.id,
				             "Undo of deleteSpace must restore pre-existing archive space_id reference")

				// Redo deleteSpace: space2 is deleted again, pre-existing archive space_id becomes nil again,
				// and the space's tab archive is re-added.
				precondition(coordinator.redoWorkspaceAction())
				let archivesAfterRedo = try store.loadAllArchives(profileID: profile.id)
				precondition(archivesAfterRedo.count == 2)
				precondition(archivesAfterRedo.first { $0.id == preExistingArchive.id }?.spaceID == nil)

				// Second undo confirms stability across repeated undo/redo cycles.
				precondition(coordinator.undoWorkspaceAction())
				let archivesAfterSecondUndo = try store.loadAllArchives(profileID: profile.id)
				precondition(archivesAfterSecondUndo.count == 1)
				precondition(archivesAfterSecondUndo[0].spaceID == space2.id)
			}
		} catch {
			preconditionFailure("testDeleteSpaceUndoRedoPreservesPreExistingArchiveSpaceID failed: \(error)")
		}
	}
}

private enum UndoMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 200
	static var attachedHandle: ri_handle?
	static var closedTabs: [ri_handle] = []
	static var detachedTabs: [ri_handle] = []
	static var navigatedTabs: [(tab: ri_handle, url: String)] = []
	static var liveTabs: Set<ri_handle> = []
	static var createdTabsCount = 0
	static var failNextClose = false

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 200
		attachedHandle = nil
		closedTabs.removeAll()
		detachedTabs.removeAll()
		navigatedTabs.removeAll()
		liveTabs.removeAll()
		createdTabsCount = 0
		failNextClose = false
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitNavigationCommitted(profile: ri_handle, tab: ri_handle, url: String) {
		url.withCString { cURL in
			var nav = ri_navigation_data()
			nav.struct_size = UInt32(MemoryLayout<ri_navigation_data>.size)
			nav.document_epoch = 1
			withUnsafePointer(to: &nav) { navPtr in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_NAVIGATION_COMMITTED
				event.profile = profile
				event.tab = tab
				event.url = cURL
				event.navigation = navPtr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}
	}

	static func emitTitleChanged(profile: ri_handle, tab: ri_handle, title: String, url: String) {
		title.withCString { cTitle in
			url.withCString { cURL in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_TITLE_CHANGED
				event.profile = profile
				event.tab = tab
				event.text = cTitle
				event.url = cURL
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { callback, context in
			UndoMockSDK.callback = callback
			UndoMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = UndoMockSDK.nextHandle
			UndoMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = UndoMockSDK.nextHandle
			UndoMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = UndoMockSDK.nextHandle
			UndoMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.tab_create = { _, _, outTab in
			let handle = UndoMockSDK.nextHandle
			UndoMockSDK.nextHandle += 1
			UndoMockSDK.liveTabs.insert(handle)
			UndoMockSDK.createdTabsCount += 1
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			precondition(UndoMockSDK.liveTabs.contains(handle), "must not close non-live tab \(handle)")
			if UndoMockSDK.failNextClose {
				UndoMockSDK.failNextClose = false
				return RI_FAILED
			}
			UndoMockSDK.liveTabs.remove(handle)
			UndoMockSDK.closedTabs.append(handle)
			if UndoMockSDK.attachedHandle == handle {
				UndoMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			precondition(UndoMockSDK.liveTabs.contains(handle), "must not attach non-live tab \(handle)")
			UndoMockSDK.attachedHandle = handle
			return RI_OK
		}
		api.tab_detach = { handle in
			precondition(UndoMockSDK.liveTabs.contains(handle), "must not detach non-live tab \(handle)")
			UndoMockSDK.detachedTabs.append(handle)
			if UndoMockSDK.attachedHandle == handle {
				UndoMockSDK.attachedHandle = nil
			}
			return RI_OK
		}
		api.tab_focus = { _ in RI_OK }
		api.tab_navigate = { tab, urlPtr in
			if let urlPtr {
				UndoMockSDK.navigatedTabs.append((tab, String(cString: urlPtr)))
			}
			return RI_OK
		}
		return api
	}
}
