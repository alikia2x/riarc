import AppKit
import Foundation
import SQLite3

enum WorkspaceStoreTests {
	static func runAll() {
		testWALModeAndBootstrap()
		testFullWorkspaceRoundTrip()
		testFolderCyclePreventionAndSortOrderIntegrity()
		testFiveHundredPinnedTabsPersistence()
		testStoragePathResolution()
		testProfileKeySanitization()
		testValidationAndBoundaryGuards()
		testBusyTimeoutBoundedSnapshotsAndColdDomainPreservation()
		testSchemaV7MigrationAndSplitOrientationPersistence()
		testBrowserCommandSettingsMarkdownLibraryAndSplitOrientation()
		testCrossProfileTabAndFolderSubtreeMovePersistence()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-store-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	static func testWALModeAndBootstrap() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			let journalMode = try store.queryJournalMode()
			precondition(journalMode == "wal", "file-backed workspace store must run in WAL mode, got \(journalMode)")

			try store.bootstrapIfNeeded()
			let firstSnapshot = try store.loadSnapshot()
			precondition(firstSnapshot.profiles.count == 1, "bootstrap must create one default profile")
			precondition(firstSnapshot.profiles[0].engineKey == "default" && firstSnapshot.profiles[0].name == "Default")
			precondition(firstSnapshot.spaces.count == 1, "bootstrap must create one default space")
			precondition(firstSnapshot.spaces[0].name == "Personal" && firstSnapshot.spaces[0].profileID == firstSnapshot.profiles[0].id)
			precondition(firstSnapshot.activeSpaceID == firstSnapshot.spaces[0].id, "bootstrap must set activeSpaceID")

			try store.bootstrapIfNeeded()
			let secondSnapshot = try store.loadSnapshot()
			precondition(secondSnapshot == firstSnapshot, "bootstrapIfNeeded must be idempotent")
			store.close()

			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let reloaded = try reopened.loadSnapshot()
			precondition(reloaded == firstSnapshot, "bootstrapped workspace must persist across close and reopen")
		} catch {
			preconditionFailure("testWALModeAndBootstrap failed: \(error)")
		}
	}

	static func testFullWorkspaceRoundTrip() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
			let personalProfile = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
			let tempProfile = ProfileRecord(engineKey: "temp", name: "Temp", sortOrder: 2)

			let spaceA = SpaceRecord(
				profileID: workProfile.id,
				name: "Engineering",
				iconName: "hammer",
				theme: .ocean,
				sortOrder: 0
			)
			let spaceB = SpaceRecord(
				profileID: workProfile.id,
				name: "Design",
				iconName: "paintbrush",
				theme: .sunset,
				sortOrder: 1
			)
			let spaceC = SpaceRecord(
				profileID: personalProfile.id,
				name: "Home",
				iconName: "house",
				theme: .forest,
				sortOrder: 0
			)

			let favoriteItem = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Mail",
				anchorURL: "https://EXAMPLE.COM",
				currentURL: "https://example.com/",
				sortOrder: 0
			)
			precondition(!favoriteItem.isAwayFromAnchor, "normalized case/empty-path URLs must not count as away from anchor")

			let rootFolder = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: spaceA.id,
				section: .pinned,
				kind: .folder,
				title: "Docs",
				iconName: "folder",
				colorTintHex: "#3B82F6",
				isCollapsed: false,
				sortOrder: 0
			)
			let nestedFolder = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: spaceA.id,
				parentFolderID: rootFolder.id,
				section: .pinned,
				kind: .folder,
				title: "RFCs",
				iconName: "doc.text",
				colorTintHex: "#10B981",
				isCollapsed: true,
				sortOrder: 0
			)
			let pinnedTab = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: spaceA.id,
				parentFolderID: nestedFolder.id,
				section: .pinned,
				kind: .tab,
				title: "Chromium Design",
				customTitle: "Engine Notes",
				anchorURL: "https://chromium.org/developers",
				currentURL: "https://chromium.org/developers",
				sortOrder: 0
			)
			precondition(pinnedTab.displayTitle == "Engine Notes")
			precondition(pinnedTab.effectiveURL == "https://chromium.org/developers")
			precondition(!pinnedTab.isAwayFromAnchor)

			let today1 = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: spaceA.id,
				section: .today,
				kind: .tab,
				title: "Pull Request #42",
				currentURL: "https://github.com/org/repo/pull/42",
				sortOrder: 0
			)
			let today2 = SidebarItemRecord(
				profileID: workProfile.id,
				spaceID: spaceA.id,
				section: .today,
				kind: .tab,
				title: "Issue #99",
				currentURL: "https://github.com/org/repo/issues/99",
				sortOrder: 1
			)

			do {
				let store = try WorkspaceStore(databaseURL: dbURL)
				try store.createProfile(workProfile)
				try store.createProfile(personalProfile)
				try store.createProfile(tempProfile)
				try store.renameProfile(id: personalProfile.id, name: "Home Profile")
				try store.deleteProfile(id: tempProfile.id)

				try store.createSpace(spaceA)
				try store.createSpace(spaceB)
				try store.createSpace(spaceC)

				var updatedSpaceB = spaceB
				updatedSpaceB.name = "Product Design"
				updatedSpaceB.theme = .slate
				try store.updateSpace(updatedSpaceB)
				try store.reorderSpaces(profileID: workProfile.id, orderedSpaceIDs: [spaceB.id, spaceA.id])
				try store.setActiveSpace(id: spaceA.id)

				try store.insertItem(favoriteItem)
				try store.insertItem(rootFolder)
				try store.insertItem(nestedFolder)
				try store.insertItem(pinnedTab)
				try store.insertItem(today1)
				try store.insertItem(today2)
				try store.setActiveItem(spaceID: spaceA.id, itemID: pinnedTab.id)

				// Navigate pinned tab away from anchor, verify customTitle and anchorURL stay intact
				try store.updateNavigation(
					itemID: pinnedTab.id,
					currentURL: "https://chromium.org/developers/design-documents",
					title: "Design Docs",
					lastActiveAt: Date(timeIntervalSince1970: 1_700_000_123)
				)
				var snapshot = try store.loadSnapshot()
				var loadedPinned = snapshot.items.first { $0.id == pinnedTab.id }!
				precondition(loadedPinned.anchorURL == "https://chromium.org/developers")
				precondition(loadedPinned.currentURL == "https://chromium.org/developers/design-documents")
				precondition(loadedPinned.customTitle == "Engine Notes")
				precondition(loadedPinned.displayTitle == "Engine Notes")
				precondition(loadedPinned.isAwayFromAnchor)

				// Reset back to anchor
				try store.resetToAnchor(itemID: pinnedTab.id)
				snapshot = try store.loadSnapshot()
				loadedPinned = snapshot.items.first { $0.id == pinnedTab.id }!
				precondition(!loadedPinned.isAwayFromAnchor)
				precondition(loadedPinned.effectiveURL == "https://chromium.org/developers")

				// Navigate again and replace anchor URL
				try store.updateNavigation(itemID: pinnedTab.id, currentURL: "https://chromium.org/new-anchor", title: "New Anchor")
				try store.replaceAnchorURL(itemID: pinnedTab.id)
				snapshot = try store.loadSnapshot()
				loadedPinned = snapshot.items.first { $0.id == pinnedTab.id }!
				precondition(loadedPinned.anchorURL == "https://chromium.org/new-anchor")
				precondition(!loadedPinned.isAwayFromAnchor)

				// Clear currentURL (closing a pinned tab to dormant state)
				try store.clearCurrentURL(itemID: pinnedTab.id)
				snapshot = try store.loadSnapshot()
				loadedPinned = snapshot.items.first { $0.id == pinnedTab.id }!
				precondition(loadedPinned.currentURL == nil && loadedPinned.effectiveURL == "https://chromium.org/new-anchor")
				precondition(!loadedPinned.isAwayFromAnchor)

				// Rename & update folder appearance + collapsed state
				try store.renameItem(itemID: pinnedTab.id, customTitle: nil)
				try store.updateFolderAppearance(itemID: nestedFolder.id, title: "Specs", iconName: "book", colorTintHex: "#F59E0B")
				try store.setFolderCollapsed(itemID: nestedFolder.id, isCollapsed: false)

				// Archive first Today tab and verify remaining Today tab reindexes to 0
				let archived = try store.archiveAndDeleteTodayItem(itemID: today1.id, reason: .closed)
				precondition(archived.url == "https://github.com/org/repo/pull/42" && archived.reason == .closed)

				// Import out-of-order parent/child items into personal profile
				let importedChild = SidebarItemRecord(
					profileID: personalProfile.id,
					spaceID: spaceC.id,
					parentFolderID: nil,
					section: .pinned,
					kind: .tab,
					title: "Child",
					anchorURL: "https://example.org/child",
					sortOrder: 0
				)
				let importedParent = SidebarItemRecord(
					profileID: personalProfile.id,
					spaceID: spaceC.id,
					section: .pinned,
					kind: .folder,
					title: "Imported Folder",
					sortOrder: 0
				)
				var childWithParent = importedChild
				childWithParent.parentFolderID = importedParent.id
				try store.applyImport(
					profiles: [],
					spaces: [],
					items: [childWithParent, importedParent],
					setActiveSpaceID: spaceB.id
				)

				// Move rootFolder to spaceB and verify descendants move with it
				try store.moveItem(
					itemID: rootFolder.id,
					toSection: .pinned,
					spaceID: spaceB.id,
					parentFolderID: nil,
					index: 0
				)

				store.close()
			}

			// Reopen from disk and validate every persisted record
			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let reloaded = try reopened.loadSnapshot()

			precondition(reloaded.profiles.map(\.engineKey) == ["work", "personal"])
			precondition(reloaded.profiles[1].name == "Home Profile")
			precondition(reloaded.activeSpaceID == spaceB.id)

			let workSpaces = reloaded.spaces.filter { $0.profileID == workProfile.id }
			precondition(workSpaces.map(\.id) == [spaceB.id, spaceA.id], "reordered spaces must persist in sortOrder")
			precondition(workSpaces[0].name == "Product Design" && workSpaces[0].theme == .slate)
			precondition(workSpaces[1].activeItemID == nil)

			let fav = reloaded.items.first { $0.id == favoriteItem.id }!
			precondition(fav.spaceID == nil && fav.section == .favorite)

			let reloadedRoot = reloaded.items.first { $0.id == rootFolder.id }!
			let reloadedNested = reloaded.items.first { $0.id == nestedFolder.id }!
			let reloadedPinned = reloaded.items.first { $0.id == pinnedTab.id }!
			precondition(reloadedRoot.spaceID == spaceB.id)
			precondition(reloadedNested.spaceID == spaceB.id && reloadedNested.title == "Specs" && reloadedNested.iconName == "book" && reloadedNested.colorTintHex == "#F59E0B" && !reloadedNested.isCollapsed)
			precondition(reloadedPinned.spaceID == spaceB.id && reloadedPinned.displayTitle == "New Anchor" && reloadedPinned.anchorURL == "https://chromium.org/new-anchor")

			let reloadedToday2 = reloaded.items.first { $0.id == today2.id }!
			precondition(reloadedToday2.sortOrder == 0, "deleting first Today item must reindex sibling to 0")

			let archives = try reopened.listArchives(profileID: workProfile.id, limit: 10)
			precondition(archives.count == 1 && archives[0].url == "https://github.com/org/repo/pull/42")
		} catch {
			preconditionFailure("testFullWorkspaceRoundTrip failed: \(error)")
		}
	}

	static func testFolderCyclePreventionAndSortOrderIntegrity() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }
			try store.bootstrapIfNeeded()
			let initial = try store.loadSnapshot()
			let profile = initial.profiles[0]
			let space = initial.spaces[0]

			let folderA = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .folder,
				title: "Folder A",
				sortOrder: 0
			)
			let tabD = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: "Tab D",
				anchorURL: "https://example.com/d",
				sortOrder: 1
			)
			let folderB = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				parentFolderID: folderA.id,
				section: .pinned,
				kind: .folder,
				title: "Folder B",
				sortOrder: 0
			)
			let folderC = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				parentFolderID: folderB.id,
				section: .pinned,
				kind: .folder,
				title: "Folder C",
				sortOrder: 0
			)

			try store.insertItem(folderA)
			try store.insertItem(tabD)
			try store.insertItem(folderB)
			try store.insertItem(folderC)

			let beforeSnapshot = try store.loadSnapshot()

			for targetParentID in [folderA.id, folderB.id, folderC.id] {
				var threwCycle = false
				do {
					try store.moveItem(
						itemID: folderA.id,
						toSection: .pinned,
						spaceID: space.id,
						parentFolderID: targetParentID,
						index: 0
					)
				} catch WorkspaceStoreError.folderCycleDetected {
					threwCycle = true
				}
				precondition(threwCycle, "moving folder into itself or descendant must throw folderCycleDetected")
				let afterFailedMove = try store.loadSnapshot()
				precondition(afterFailedMove == beforeSnapshot, "rejected cycle move must leave sort orders and hierarchy untouched")
			}
		} catch {
			preconditionFailure("testFolderCyclePreventionAndSortOrderIntegrity failed: \(error)")
		}
	}

	static func testFiveHundredPinnedTabsPersistence() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let profileID: UUID
			let spaceID: UUID
			do {
				let store = try WorkspaceStore(databaseURL: dbURL)
				try store.bootstrapIfNeeded()
				let snapshot = try store.loadSnapshot()
				profileID = snapshot.profiles[0].id
				spaceID = snapshot.spaces[0].id

				let items = (0..<500).map { index in
					SidebarItemRecord(
						profileID: profileID,
						spaceID: spaceID,
						section: .pinned,
						kind: .tab,
						title: "Pinned \(index)",
						anchorURL: "https://example.com/pin/\(index)",
						sortOrder: index
					)
				}
				try store.applyImport(profiles: [], spaces: [], items: items)
				store.close()
			}

			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let reloaded = try reopened.loadSnapshot()
			let pinned = reloaded.items.filter { $0.spaceID == spaceID && $0.section == .pinned }
			precondition(pinned.count == 500, "all 500 pinned tabs must reload cleanly, got \(pinned.count)")
			for index in 0..<500 {
				precondition(pinned[index].sortOrder == index)
				precondition(pinned[index].anchorURL == "https://example.com/pin/\(index)")
			}
		} catch {
			preconditionFailure("testFiveHundredPinnedTabsPersistence failed: \(error)")
		}
	}

	static func testStoragePathResolution() {
		let equalsURL = WorkspaceStoragePath.resolveDatabaseURL(arguments: ["RiArc", "--user-data-dir=/tmp/x"])
		precondition(equalsURL.path == "/tmp/x/workspace.sqlite", "expected /tmp/x/workspace.sqlite, got \(equalsURL.path)")

		let separateURL = WorkspaceStoragePath.resolveDatabaseURL(arguments: ["RiArc", "--user-data-dir", "/tmp/y"])
		precondition(separateURL.path == "/tmp/y/workspace.sqlite", "expected /tmp/y/workspace.sqlite, got \(separateURL.path)")

		let fallbackURL = WorkspaceStoragePath.resolveDatabaseURL(arguments: ["RiArc", "--user-data-dir="], infoDictionary: nil)
		let expectedSuffix = "Library/Application Support/RiArc/workspace.sqlite"
		precondition(fallbackURL.path.hasSuffix(expectedSuffix), "expected suffix \(expectedSuffix), got \(fallbackURL.path)")

		let plistURL = WorkspaceStoragePath.resolveDatabaseURL(
			arguments: ["Riarc"],
			infoDictionary: ["CrProductDirName": "RiArc"]
		)
		precondition(plistURL.path.hasSuffix(expectedSuffix), "expected CrProductDirName suffix \(expectedSuffix), got \(plistURL.path)")

		let customPlistURL = WorkspaceStoragePath.resolveDatabaseURL(
			arguments: ["Riarc"],
			infoDictionary: ["CrProductDirName": "RiArc Canary"]
		)
		let expectedCustomSuffix = "Library/Application Support/RiArc Canary/workspace.sqlite"
		precondition(
			customPlistURL.path.hasSuffix(expectedCustomSuffix),
			"expected custom CrProductDirName suffix \(expectedCustomSuffix), got \(customPlistURL.path)"
		)

		let explicitOverridesPlist = WorkspaceStoragePath.resolveDatabaseURL(
			arguments: ["Riarc", "--user-data-dir=/tmp/override"],
			infoDictionary: ["CrProductDirName": "RiArc Canary"]
		)
		precondition(
			explicitOverridesPlist.path == "/tmp/override/workspace.sqlite",
			"explicit --user-data-dir must override CrProductDirName, got \(explicitOverridesPlist.path)"
		)
	}

	static func testProfileKeySanitization() {
		precondition(ProfileKeySanitizer.sanitize("Work Profile", existingKeys: []) == "Work-Profile")
		precondition(ProfileKeySanitizer.sanitize("alikia.dev@outlook.com", existingKeys: []) == "alikia-dev-outlook-com")
		precondition(ProfileKeySanitizer.sanitize("   ...   ", existingKeys: []) == "profile")
		precondition(ProfileKeySanitizer.sanitize("\u{4E2D}\u{6587}", existingKeys: []) == "profile")

		let longInput = String(repeating: "a", count: 80)
		let firstLong = ProfileKeySanitizer.sanitize(longInput, existingKeys: [])
		precondition(firstLong.count == 64 && ProfileKeySanitizer.isValid(firstLong))

		let existing: Set<String> = [
			firstLong,
			String(firstLong.prefix(62)) + "-2"
		]
		let deduplicated = ProfileKeySanitizer.sanitize(longInput, existingKeys: existing)
		precondition(deduplicated == String(firstLong.prefix(62)) + "-3")
		precondition(!existing.contains(deduplicated) && deduplicated.count <= 64 && ProfileKeySanitizer.isValid(deduplicated))

		let collision = ProfileKeySanitizer.sanitize("Default", existingKeys: ["Default", "Default-2"])
		precondition(collision == "Default-3" && ProfileKeySanitizer.isValid(collision))
	}

	static func testValidationAndBoundaryGuards() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }

			let profileA = ProfileRecord(engineKey: "profile-a", name: "Profile A", sortOrder: 0)
			let profileB = ProfileRecord(engineKey: "profile-b", name: "Profile B", sortOrder: 1)
			let spaceA1 = SpaceRecord(profileID: profileA.id, name: "A1", sortOrder: 0)
			let spaceA2 = SpaceRecord(profileID: profileA.id, name: "A2", sortOrder: 1)
			let spaceB1 = SpaceRecord(profileID: profileB.id, name: "B1", sortOrder: 0)

			try store.createProfile(profileA)
			try store.createProfile(profileB)
			try store.createSpace(spaceA1)
			try store.createSpace(spaceA2)
			try store.createSpace(spaceB1)

			// 1. Duplicate item IDs in applyImport must throw invalidInput cleanly without crashing
			let duplicateID = UUID()
			let dup1 = SidebarItemRecord(
				id: duplicateID,
				profileID: profileA.id,
				spaceID: spaceA1.id,
				section: .pinned,
				kind: .tab,
				title: "Dup 1",
				anchorURL: "https://example.com/1",
				sortOrder: 0
			)
			let dup2 = SidebarItemRecord(
				id: duplicateID,
				profileID: profileA.id,
				spaceID: spaceA1.id,
				section: .pinned,
				kind: .tab,
				title: "Dup 2",
				anchorURL: "https://example.com/2",
				sortOrder: 1
			)
			var threwDuplicate = false
			do {
				try store.applyImport(profiles: [], spaces: [], items: [dup1, dup2])
			} catch WorkspaceStoreError.invalidInput {
				threwDuplicate = true
			}
			precondition(threwDuplicate, "duplicate item IDs in applyImport must throw invalidInput")
			let postDupItems = try store.loadSnapshot().items
			precondition(postDupItems.isEmpty, "failed applyImport must not insert partial items")

			// 2. Favorite item with non-nil spaceID must be rejected
			let scopedFavorite = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA1.id,
				section: .favorite,
				kind: .tab,
				title: "Scoped Fav",
				anchorURL: "https://example.com/fav"
			)
			var threwScopedFavorite = false
			do {
				try store.insertItem(scopedFavorite)
			} catch WorkspaceStoreError.invalidContainer {
				threwScopedFavorite = true
			}
			precondition(threwScopedFavorite, "favorite item with non-nil spaceID must throw invalidContainer")

			// 3. Cross-profile spaceID on pinned item must be rejected
			let crossProfileItem = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceB1.id,
				section: .pinned,
				kind: .tab,
				title: "Cross Profile",
				anchorURL: "https://example.com/cross"
			)
			var threwCrossProfile = false
			do {
				try store.insertItem(crossProfileItem)
			} catch WorkspaceStoreError.invalidContainer {
				threwCrossProfile = true
			}
			precondition(threwCrossProfile, "pinned item referencing another profile's space must throw invalidContainer")

			// 4. setActiveItem validation: rejects folders, cross-profile items, and cross-space items
			let folderA1 = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA1.id,
				section: .pinned,
				kind: .folder,
				title: "Folder A1"
			)
			let tabA2 = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA2.id,
				section: .pinned,
				kind: .tab,
				title: "Tab A2",
				anchorURL: "https://example.com/a2"
			)
			let tabB1 = SidebarItemRecord(
				profileID: profileB.id,
				spaceID: spaceB1.id,
				section: .pinned,
				kind: .tab,
				title: "Tab B1",
				anchorURL: "https://example.com/b1"
			)
			let favA = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Fav A",
				anchorURL: "https://example.com/fav-a"
			)
			try store.insertItem(folderA1)
			try store.insertItem(tabA2)
			try store.insertItem(tabB1)
			try store.insertItem(favA)

			var threwFolderActive = false
			do {
				try store.setActiveItem(spaceID: spaceA1.id, itemID: folderA1.id)
			} catch WorkspaceStoreError.invalidInput {
				threwFolderActive = true
			}
			precondition(threwFolderActive, "setActiveItem must reject folder items")

			var threwCrossSpaceActive = false
			do {
				try store.setActiveItem(spaceID: spaceA1.id, itemID: tabA2.id)
			} catch WorkspaceStoreError.invalidContainer {
				threwCrossSpaceActive = true
			}
			precondition(threwCrossSpaceActive, "setActiveItem must reject pinned item from another space")

			var threwCrossProfileActive = false
			do {
				try store.setActiveItem(spaceID: spaceA1.id, itemID: tabB1.id)
			} catch WorkspaceStoreError.invalidContainer {
				threwCrossProfileActive = true
			}
			precondition(threwCrossProfileActive, "setActiveItem must reject item from another profile")

			try store.setActiveItem(spaceID: spaceA1.id, itemID: favA.id)
			let snapshotWithFavActive = try store.loadSnapshot()
			precondition(snapshotWithFavActive.spaces.first { $0.id == spaceA1.id }?.activeItemID == favA.id,
			             "setActiveItem must allow profile-wide favorite item in space of same profile")

			// 5. Reassigning a non-empty space to another profile must be rejected
			var movedSpace = spaceA2
			movedSpace.profileID = profileB.id
			var threwReassignSpace = false
			do {
				try store.updateSpace(movedSpace)
			} catch WorkspaceStoreError.invalidInput {
				threwReassignSpace = true
			}
			precondition(threwReassignSpace, "updateSpace must reject changing profileID when space still has items")
		} catch {
			preconditionFailure("testValidationAndBoundaryGuards failed: \(error)")
		}
	}

	static func testBusyTimeoutBoundedSnapshotsAndColdDomainPreservation() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }

			let busyTimeout = try store.queryBusyTimeout()
			precondition(busyTimeout == WorkspaceStore.busyTimeoutMilliseconds && busyTimeout >= 1000 && busyTimeout < 5000,
			             "SQLite busy_timeout must safely survive relaunch checkpoints while avoiding a 5s freeze, got \(busyTimeout)ms")

			let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
			let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
			let s2 = SpaceRecord(profileID: p2.id, name: "Work", sortOrder: 1)
			try store.createProfile(p1)
			try store.createProfile(p2)
			try store.createSpace(s1)
			try store.createSpace(s2)

			let baseDate = Date(timeIntervalSince1970: 1_760_100_000)
			let totalP1Archives = WorkspaceStore.snapshotArchiveLimitPerProfile + 25
			let totalP1CompletedDownloads = WorkspaceStore.snapshotDownloadLimitPerProfile + 25

			try store.withTransaction {
				for i in 0..<totalP1Archives {
					let record = ArchiveRecord(
						profileID: p1.id,
						spaceID: s1.id,
						url: "https://archive.example/\(i)",
						title: "Archive \(i)",
						reason: .closed,
						archivedAt: baseDate.addingTimeInterval(TimeInterval(i))
					)
					try store.insertArchiveRow(record)
				}
				try store.insertArchiveRow(
					ArchiveRecord(
						profileID: p2.id,
						spaceID: s2.id,
						url: "https://work-archive.example/0",
						title: "Work Archive",
						reason: .closed,
						archivedAt: baseDate
					)
				)
			}

			// Seed an older active .inProgress download PLUS >200 newer completed downloads.
			let olderActiveDownload = DownloadRecord(
				profileID: p1.id,
				fileName: "active-stream.iso",
				targetPath: "/tmp/active-stream.iso",
				mimeType: "application/octet-stream",
				receivedBytes: 50,
				totalBytes: 1000,
				state: .inProgress,
				startedAt: baseDate.addingTimeInterval(-100),
				updatedAt: baseDate.addingTimeInterval(-100)
			)
			try store.upsertDownload(olderActiveDownload)
			for i in 0..<totalP1CompletedDownloads {
				try store.upsertDownload(
					DownloadRecord(
						profileID: p1.id,
						fileName: "file-\(i).zip",
						targetPath: "/tmp/file-\(i).zip",
						mimeType: "application/zip",
						receivedBytes: 100,
						totalBytes: 100,
						state: .completed,
						startedAt: baseDate.addingTimeInterval(TimeInterval(i)),
						updatedAt: baseDate.addingTimeInterval(TimeInterval(i))
					)
				)
			}
			try store.upsertDownload(
				DownloadRecord(
					profileID: p2.id,
					fileName: "work-file.zip",
					targetPath: "/tmp/work-file.zip",
					mimeType: "application/zip",
					receivedBytes: 50,
					totalBytes: 50,
					state: .completed,
					startedAt: baseDate,
					updatedAt: baseDate
				)
			)

			let snapshot = try store.loadSnapshot()
			let profileIDs = snapshot.profiles.map(\.id)
			let snapshotArchives = try store.loadArchivesSnapshot(profileIDs: profileIDs)
			let p1SnapshotArchives = snapshotArchives.filter { $0.profileID == p1.id }
			let p2SnapshotArchives = snapshotArchives.filter { $0.profileID == p2.id }
			precondition(p1SnapshotArchives.count == WorkspaceStore.snapshotArchiveLimitPerProfile,
			             "loadArchivesSnapshot must bound archives per profile to \(WorkspaceStore.snapshotArchiveLimitPerProfile)")
			precondition(p1SnapshotArchives.first?.title == "Archive \(totalP1Archives - 1)",
			             "bounded archive snapshot must return newest archives first")
			precondition(p2SnapshotArchives.count == 1, "per-profile archive cap must not starve other profiles")

			let snapshotDownloads = try store.loadDownloadsSnapshot(profileIDs: profileIDs)
			let p1SnapshotDownloads = snapshotDownloads.filter { $0.profileID == p1.id }
			let p2SnapshotDownloads = snapshotDownloads.filter { $0.profileID == p2.id }
			precondition(p1SnapshotDownloads.count == WorkspaceStore.snapshotDownloadLimitPerProfile,
			             "loadDownloadsSnapshot must bound downloads per profile to \(WorkspaceStore.snapshotDownloadLimitPerProfile)")
			precondition(p1SnapshotDownloads.contains(where: { $0.id == olderActiveDownload.id }),
			             "bounded download snapshot must never evict active .inProgress downloads even when older than 200 completed downloads")
			precondition(p1SnapshotDownloads.first?.fileName == "file-\(totalP1CompletedDownloads - 1).zip",
			             "bounded download snapshot must return newest downloads first")
			precondition(p2SnapshotDownloads.count == 1, "per-profile download cap must not starve other profiles")

			// Verify WorkspaceSessionState.sidebarSnapshot also never evicts older .inProgress downloads.
			let sessionState = WorkspaceSessionState()
			sessionState.snapshot = snapshot
			sessionState.streams.archives = snapshotArchives
			sessionState.streams.downloads = snapshotDownloads
			sessionState.snapshot.activeSpaceID = s1.id
			let sidebarSnap = sessionState.sidebarSnapshot(animated: false)
			precondition(sidebarSnap.downloads.contains(where: { $0.id == olderActiveDownload.id }),
			             "sidebarSnapshot must preserve active .inProgress downloads without truncating them")

			// Verify structural loadSnapshot is decoupled from archive churn and loadArchivesSnapshot reloads archives on demand.
			let newArchive = ArchiveRecord(
				profileID: p1.id,
				spaceID: s1.id,
				url: "https://archive.example/extra",
				title: "Extra Archive",
				reason: .closed,
				archivedAt: baseDate.addingTimeInterval(9999)
			)
			try store.withTransaction {
				try store.insertArchiveRow(newArchive)
			}
			let hotReload = try store.loadSnapshot()
			precondition(hotReload == snapshot,
			             "structural loadSnapshot must be unaffected by archive stream writes")
			let archiveReload = try store.loadArchivesSnapshot(profileIDs: profileIDs)
			precondition(archiveReload.first(where: { $0.profileID == p1.id })?.id == newArchive.id,
			             "loadArchivesSnapshot must load updated archives")
		} catch {
			preconditionFailure("testBusyTimeoutBoundedSnapshotsAndColdDomainPreservation failed: \(error)")
		}
	}

	static func testSchemaV7MigrationAndSplitOrientationPersistence() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace-v6.sqlite")

		let profileID = UUID()
		let spaceID = UUID()
		let tab1ID = UUID()
		let tab2ID = UUID()
		let v6GroupID = UUID()
		let now = Date().timeIntervalSince1970

		// Build a realistic v6 database without split_groups.orientation.
		var rawDB: OpaquePointer?
		precondition(sqlite3_open(dbURL.path, &rawDB) == SQLITE_OK, "must open raw v6 sqlite db")
		let execRaw: (String) -> Void = { sql in
			var errMsg: UnsafeMutablePointer<CChar>?
			let rc = sqlite3_exec(rawDB, sql, nil, nil, &errMsg)
			if rc != SQLITE_OK {
				let msg = errMsg.map { String(cString: $0) } ?? "unknown sqlite error"
				sqlite3_free(errMsg)
				preconditionFailure("raw v6 sqlite setup failed: \(msg)")
			}
		}
		execRaw(
			"""
			PRAGMA foreign_keys = ON;
			CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);
			CREATE TABLE workspace_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
			CREATE TABLE profiles (
				id TEXT PRIMARY KEY,
				engine_key TEXT NOT NULL UNIQUE,
				name TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				created_at REAL NOT NULL
			);
			CREATE TABLE spaces (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				name TEXT NOT NULL,
				icon_name TEXT NOT NULL,
				theme_json TEXT NOT NULL,
				sort_order INTEGER NOT NULL,
				active_item_id TEXT,
				created_at REAL NOT NULL
			);
			CREATE TABLE split_groups (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
				ratios_json TEXT NOT NULL,
				created_at REAL NOT NULL
			);
			CREATE TABLE sidebar_items (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE CASCADE,
				parent_folder_id TEXT REFERENCES sidebar_items(id) ON DELETE CASCADE,
				section TEXT NOT NULL,
				kind TEXT NOT NULL,
				title TEXT NOT NULL,
				custom_title TEXT,
				anchor_url TEXT,
				current_url TEXT,
				icon_name TEXT,
				color_tint_hex TEXT,
				is_collapsed INTEGER NOT NULL DEFAULT 0,
				is_unread INTEGER NOT NULL DEFAULT 0,
				badge_text TEXT,
				sort_order INTEGER NOT NULL,
				created_at REAL NOT NULL,
				last_active_at REAL,
				saved_scroll_x REAL,
				saved_scroll_y REAL,
				is_sleeping INTEGER NOT NULL DEFAULT 0,
				split_group_id TEXT REFERENCES split_groups(id) ON DELETE SET NULL,
				split_order INTEGER
			);
			CREATE TABLE archives (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				space_id TEXT REFERENCES spaces(id) ON DELETE SET NULL,
				url TEXT NOT NULL,
				title TEXT NOT NULL,
				reason TEXT NOT NULL,
				original_parent_folder_id TEXT,
				original_sort_order INTEGER,
				archived_at REAL NOT NULL,
				original_section TEXT NOT NULL DEFAULT 'today',
				original_folder_title TEXT
			);
			CREATE TABLE downloads (
				id TEXT PRIMARY KEY,
				sdk_download_id INTEGER,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				file_name TEXT NOT NULL,
				target_path TEXT NOT NULL,
				mime_type TEXT NOT NULL,
				received_bytes INTEGER NOT NULL,
				total_bytes INTEGER NOT NULL,
				state TEXT NOT NULL,
				is_paused INTEGER NOT NULL DEFAULT 0,
				started_at REAL NOT NULL,
				updated_at REAL NOT NULL
			);
			CREATE TABLE history_entries (
				id TEXT PRIMARY KEY,
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				url TEXT NOT NULL,
				title TEXT NOT NULL,
				visit_count INTEGER NOT NULL DEFAULT 1,
				last_visited_at REAL NOT NULL,
				UNIQUE(profile_id, url)
			);
			CREATE TABLE site_permissions (
				profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
				origin TEXT NOT NULL,
				permission_type INTEGER NOT NULL,
				decision INTEGER NOT NULL,
				updated_at REAL NOT NULL,
				PRIMARY KEY(profile_id, origin, permission_type)
			);
			INSERT INTO schema_migrations (version, applied_at) VALUES (1, \(now)), (2, \(now)), (3, \(now)), (4, \(now)), (5, \(now)), (6, \(now));
			INSERT INTO profiles (id, engine_key, name, sort_order, created_at)
			VALUES ('\(profileID.uuidString)', 'default', 'Default', 0, \(now));
			INSERT INTO spaces (id, profile_id, name, icon_name, theme_json, sort_order, active_item_id, created_at)
			VALUES ('\(spaceID.uuidString)', '\(profileID.uuidString)', 'Personal', 'sparkles', '{"style":"default","colors":[],"intensityFactor":0.7,"noiseFactor":0.04,"isVibrant":true}', 0, '\(tab1ID.uuidString)', \(now));
			INSERT INTO split_groups (id, profile_id, space_id, ratios_json, created_at)
			VALUES ('\(v6GroupID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', '[0.5,0.5]', \(now));
			INSERT INTO sidebar_items (id, profile_id, space_id, section, kind, title, current_url, sort_order, created_at, split_group_id, split_order)
			VALUES
				('\(tab1ID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Left', 'https://example.com/1', 0, \(now), '\(v6GroupID.uuidString)', 0),
				('\(tab2ID.uuidString)', '\(profileID.uuidString)', '\(spaceID.uuidString)', 'today', 'tab', 'Right', 'https://example.com/2', 1, \(now), '\(v6GroupID.uuidString)', 1);
			"""
		)
		sqlite3_close(rawDB)

		do {
			let tab3ID = UUID()
			let tab4ID = UUID()
			let verticalGroupID = UUID()

			do {
				let store = try WorkspaceStore(databaseURL: dbURL)
				defer { store.close() }

				let schemaVersion = try store.querySingleInt("SELECT MAX(version) FROM schema_migrations;")
				precondition(
					schemaVersion == WorkspaceStore.currentSchemaVersion,
					"v6 database must migrate to schema version \(WorkspaceStore.currentSchemaVersion), got \(String(describing: schemaVersion))"
				)

				let dlRecord = DownloadRecord(
					profileID: profileID,
					fileName: "installer.dmg",
					targetPath: "/tmp/installer.dmg",
					mimeType: "application/x-apple-diskimage",
					sourceURL: "https://deepseek.com/downloads/installer.dmg",
					receivedBytes: 1024,
					totalBytes: 1024,
					state: .completed
				)
				try store.upsertDownload(dlRecord)
				let loadedDownloads = try store.listDownloads(profileID: profileID)
				precondition(
					loadedDownloads.first?.sourceURL == "https://deepseek.com/downloads/installer.dmg",
					"v8 migration must persist downloads.source_url"
				)

				let migrated = try store.fetchSplitGroup(id: v6GroupID)
				precondition(migrated != nil, "migrated v6 split group must exist")
				precondition(migrated?.orientation == .horizontal,
				             "v6 split group must default to horizontal orientation after v7 migration")

				let toggled = try store.updateSplitOrientation(groupID: v6GroupID, orientation: .vertical)
				precondition(toggled.orientation == .vertical)

				let tab3 = SidebarItemRecord(
					id: tab3ID,
					profileID: profileID,
					spaceID: spaceID,
					section: .today,
					kind: .tab,
					title: "Top",
					currentURL: "https://example.com/3",
					sortOrder: 2
				)
				let tab4 = SidebarItemRecord(
					id: tab4ID,
					profileID: profileID,
					spaceID: spaceID,
					section: .today,
					kind: .tab,
					title: "Bottom",
					currentURL: "https://example.com/4",
					sortOrder: 3
				)
				try store.insertItem(tab3)
				try store.insertItem(tab4)

				let createdVertical = try store.createSplitGroup(
					itemIDs: [tab3ID, tab4ID],
					ratios: [0.4, 0.6],
					orientation: .vertical,
					groupID: verticalGroupID
				)
				precondition(createdVertical.orientation == .vertical)

				// Verify restoreSplitGroup preserves orientation across dissolve and restore.
				try store.dissolveSplitGroup(groupID: verticalGroupID)
				try store.restoreSplitGroup(createdVertical, memberItemIDs: [tab3ID, tab4ID])
			}

			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let reloaded = try reopened.loadSnapshot()
			let reloadedV6 = reloaded.splitGroups.first { $0.id == v6GroupID }
			let reloadedVertical = reloaded.splitGroups.first { $0.id == verticalGroupID }
			precondition(reloadedV6?.orientation == .vertical,
			             "updated split group orientation must persist across close and reopen")
			precondition(reloadedVertical?.orientation == .vertical,
			             "created and restored vertical split group must persist across close and reopen")

			// Verify SplitGroupRecord JSON decoding defaults legacy payloads without orientation to horizontal.
			let legacyJSON = """
			{"id":"\(v6GroupID.uuidString)","profileID":"\(profileID.uuidString)","spaceID":"\(spaceID.uuidString)","ratios":[0.5,0.5],"createdAt":0}
			""".data(using: .utf8)!
			let decodedLegacy = try JSONDecoder().decode(SplitGroupRecord.self, from: legacyJSON)
			precondition(decodedLegacy.orientation == .horizontal,
			             "SplitGroupRecord JSON decoding without orientation must default to horizontal")
		} catch {
			preconditionFailure("testSchemaV7MigrationAndSplitOrientationPersistence failed: \(error)")
		}
	}

	static func testBrowserCommandSettingsMarkdownLibraryAndSplitOrientation() {
		let makeEvent: (String, NSEvent.ModifierFlags, UInt16) -> NSEvent = { chars, flags, keyCode in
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

		precondition(BrowserCommand.openSettings.keyEquivalent == ",")
		precondition(BrowserCommand.openSettings.keyEquivalentModifierMask == .command)
		precondition(BrowserCommand.openSettings.scope == .application)
		precondition(BrowserCommand(event: makeEvent(",", .command, 43)) == .openSettings,
		             "Cmd+, must resolve to .openSettings")
		precondition(BrowserCommand(event: makeEvent("\u{0431}", .command, 43)) == .openSettings,
		             "Non-ASCII keyCode 43 with Cmd must resolve to .openSettings")

		precondition(BrowserCommand.copyURLAsMarkdown.keyEquivalent == "C")
		precondition(BrowserCommand.copyURLAsMarkdown.keyEquivalentModifierMask == [.command, .option, .shift])
		precondition(BrowserCommand.copyURLAsMarkdown.scope == .tab)
		precondition(BrowserCommand(event: makeEvent("C", [.command, .option, .shift], 8)) == .copyURLAsMarkdown,
		             "Opt+Shift+Cmd+C must resolve to .copyURLAsMarkdown")

		precondition(BrowserCommand.openLibrary.keyEquivalent == "L")
		precondition(BrowserCommand.openLibrary.keyEquivalentModifierMask == [.command, .shift])
		precondition(BrowserCommand.openLibrary.scope == .window)
		precondition(BrowserCommand(event: makeEvent("L", [.command, .shift], 37)) == .openLibrary,
		             "Shift+Cmd+L must resolve to .openLibrary")

		precondition(BrowserCommand.toggleSplitOrientation.keyEquivalent == "")
		precondition(BrowserCommand.toggleSplitOrientation.keyEquivalentModifierMask == [])
		precondition(BrowserCommand.toggleSplitOrientation.scope == .window)
	}

	static func testCrossProfileTabAndFolderSubtreeMovePersistence() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let store = try WorkspaceStore(databaseURL: dbURL)
			defer { store.close() }

			let profileA = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 0)
			let profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
			try store.createProfile(profileA)
			try store.createProfile(profileB)

			let spaceA = SpaceRecord(profileID: profileA.id, name: "Work Space", sortOrder: 0)
			let spaceB = SpaceRecord(profileID: profileB.id, name: "Home Space", sortOrder: 1)
			try store.createSpace(spaceA)
			try store.createSpace(spaceB)

			let todayA1 = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .today,
				kind: .tab,
				title: "Alpha Docs",
				customTitle: "Custom Alpha",
				currentURL: "https://docs.alpha.example/guide",
				iconName: "doc.text",
				sortOrder: 0,
				savedScrollX: 10,
				savedScrollY: 250,
				isSleeping: true
			)
			let todayA2 = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .today,
				kind: .tab,
				title: "Split Partner",
				currentURL: "https://partner.example/",
				sortOrder: 1
			)
			let rootFolder = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .pinned,
				kind: .folder,
				title: "Projects",
				iconName: "briefcase",
				colorTintHex: "#3B82F6",
				sortOrder: 0
			)
			let nestedFolder = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				parentFolderID: rootFolder.id,
				section: .pinned,
				kind: .folder,
				title: "Specs",
				sortOrder: 0
			)
			let nestedPin = SidebarItemRecord(
				profileID: profileA.id,
				spaceID: spaceA.id,
				parentFolderID: nestedFolder.id,
				section: .pinned,
				kind: .tab,
				title: "RFC",
				customTitle: "Core RFC",
				anchorURL: "https://rfc.example/root",
				currentURL: "https://rfc.example/root/section-2",
				iconName: "book",
				sortOrder: 0
			)

			try store.insertItem(todayA1)
			try store.insertItem(todayA2)
			try store.insertItem(rootFolder)
			try store.insertItem(nestedFolder)
			try store.insertItem(nestedPin)
			_ = try store.createSplitGroup(itemIDs: [todayA1.id, todayA2.id], anchorItemID: todayA1.id)
			try store.setActiveItem(spaceID: spaceA.id, itemID: todayA1.id)

			// 1. Move split Today tab from Profile A / Space A into Profile B / Space B.
			try store.moveItem(
				itemID: todayA1.id,
				toSection: .today,
				spaceID: spaceB.id,
				parentFolderID: nil,
				index: 0
			)
			let afterTabMove = try store.loadSnapshot()
			let movedTab = afterTabMove.items.first(where: { $0.id == todayA1.id })!
			precondition(movedTab.profileID == profileB.id && movedTab.spaceID == spaceB.id)
			precondition(movedTab.section == .today && movedTab.sortOrder == 0)
			precondition(movedTab.currentURL == "https://docs.alpha.example/guide")
			precondition(movedTab.customTitle == "Custom Alpha" && movedTab.iconName == "doc.text")
			precondition(movedTab.splitGroupID == nil && !movedTab.isSleeping && movedTab.savedScrollY == nil)
			precondition(afterTabMove.splitGroups.isEmpty, "moving one half of a 2-pane split across profiles must dissolve the split group")
			precondition(afterTabMove.spaces.first(where: { $0.id == spaceA.id })?.activeItemID == nil)

			// 2. Move pinned folder subtree from Profile A / Space A into Profile B / Space B.
			try store.moveItem(
				itemID: rootFolder.id,
				toSection: .pinned,
				spaceID: spaceB.id,
				parentFolderID: nil,
				index: 0
			)
			let afterFolderMove = try store.loadSnapshot()
			let movedRoot = afterFolderMove.items.first(where: { $0.id == rootFolder.id })!
			let movedNested = afterFolderMove.items.first(where: { $0.id == nestedFolder.id })!
			let movedPin = afterFolderMove.items.first(where: { $0.id == nestedPin.id })!
			precondition(movedRoot.profileID == profileB.id && movedRoot.spaceID == spaceB.id && movedRoot.colorTintHex == "#3B82F6")
			precondition(movedNested.profileID == profileB.id && movedNested.spaceID == spaceB.id && movedNested.parentFolderID == rootFolder.id)
			precondition(movedPin.profileID == profileB.id && movedPin.spaceID == spaceB.id && movedPin.parentFolderID == nestedFolder.id)
			precondition(movedPin.anchorURL == "https://rfc.example/root" && movedPin.currentURL == "https://rfc.example/root/section-2")
			precondition(movedPin.customTitle == "Core RFC" && movedPin.iconName == "book")
		} catch {
			preconditionFailure("testCrossProfileTabAndFolderSubtreeMovePersistence failed: \(error)")
		}
	}
}
