import AppKit
import Foundation

enum WorkspaceImporterTests {
	static func runAll() {
		testArcSyntheticImportWithThemesAndWindows()
		testArcRealSchemaFixtureAndStoreRoundTrip()
		testChromeMultiProfileAndNestedFoldersImport()
		testSafariXMLAndBinaryPlistImport()
		testCoordinatorImportEndToEndKeepsTabsDormant()
		testImportErrors()
		testReviewerRegressionCases()
		testArcFidelityImportIconsThemesGrainAndEmptyStage()
		testArcFullWizardPipelineFreshAndReimportRepair()
		testArcExactSpaceOrderingFreshAndReimport()
		testArcReimportReplacesStarterClearsSparklesAndOrders()
		testV10ToV11MigrationRepairsImportedWorkspaceState()
		testImportedTodayTabsWithOldSourceTimestampsSurviveAutoArchive()
		testSpaceHoverPillGeometrySolidIconsAndDragReorder()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-import-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func writeJSON(_ object: Any, to url: URL) throws {
		let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
		try data.write(to: url)
	}

	// MARK: - Arc Synthetic Fixture

	static func testArcSyntheticImportWithThemesAndWindows() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [String: Any]()],
					[
						"topAppsContainerIDs": [
							["default": true],
							"top-default",
							["custom": ["_0": ["directoryBasename": "Profile 2"]]],
							"top-custom"
						],
						"spaces": [
							"space-default",
							[
								"id": "space-default",
								"title": "Personal",
								"profile": ["default": true],
								"containerIDs": [
									"pinned", "pin-default",
									"unpinned", "today-default"
								],
								"customInfo": [
									"iconType": ["icon": "planet"],
									"windowTheme": [
										"background": [
											"single": [
												"_0": [
													"isVibrant": true,
													"contentOverBackgroundAppearance": "dark",
													"style": [
														"color": [
															"_0": [
																"blendedGradient": [
																	"_0": [
																		"baseColors": [
																			["red": 0.1, "green": 0.2, "blue": 0.4, "alpha": 1.0],
																			["red": 0.3, "green": 0.5, "blue": 0.8, "alpha": 1.0]
																		],
																		"modifiers": [
																			"intensityFactor": 0.82,
																			"noiseFactor": 0.12
																		]
																	]
																]
															]
														]
													]
												]
											]
										]
									]
								]
							],
							"space-custom",
							[
								"id": "space-custom",
								"title": "Work",
								"profile": ["custom": ["_0": ["directoryBasename": "Profile 2"]]],
								"newContainerIDs": [
									["pinned": [String: Any]()], "pin-custom",
									["unpinned": ["_0": ["shared": [String: Any]()]]], "today-custom"
								],
								"customInfo": [
									"iconType": ["emoji_v2": "\u{1F680}"],
									"windowTheme": [
										"background": [
											"single": [
												"_0": [
													"isVibrant": false,
													"contentOverBackgroundAppearance": "light",
													"style": [
														"color": [
															"_0": [
																"blendedSingleColor": [
																	"_0": [
																		"color": ["red": 0.9, "green": 0.85, "blue": 0.6, "alpha": 1.0],
																		"modifiers": [
																			"intensityFactor": 0.6,
																			"noiseFactor": 0.05
																		]
																	]
																]
															]
														]
													]
												]
											]
										]
									]
								]
							]
						],
						"items": [
							"top-default",
							[
								"id": "top-default",
								"parentID": NSNull(),
								"createdAt": 800000000.0,
								"title": NSNull(),
								"childrenIds": ["fav-1", "fav-wrap"],
								"data": ["itemContainer": ["containerType": ["topApps": ["_0": ["default": true]]]]]
							],
							"fav-1",
							[
								"id": "fav-1",
								"parentID": "top-default",
								"createdAt": 800000010.0,
								"title": "Mail",
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://mail.example/",
										"savedTitle": "Inbox - Example Mail",
										"timeLastActiveAt": 800001000.0
									]
								]
							],
							"fav-wrap",
							[
								"id": "fav-wrap",
								"parentID": "top-default",
								"createdAt": 800000020.0,
								"title": NSNull(),
								"childrenIds": ["fav-2"],
								"data": ["itemContainer": [String: Any]()]
							],
							"fav-2",
							[
								"id": "fav-2",
								"parentID": "fav-wrap",
								"createdAt": 800000030.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://calendar.example/",
										"savedTitle": "Calendar"
									]
								]
							],
							"top-custom",
							[
								"id": "top-custom",
								"parentID": NSNull(),
								"createdAt": 800000040.0,
								"title": NSNull(),
								"childrenIds": ["fav-3"],
								"data": ["itemContainer": [String: Any]()]
							],
							"fav-3",
							[
								"id": "fav-3",
								"parentID": "top-custom",
								"createdAt": 800000050.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://work.example/",
										"savedTitle": "Work Portal"
									]
								]
							],
							"pin-default",
							[
								"id": "pin-default",
								"parentID": NSNull(),
								"createdAt": 800000100.0,
								"title": NSNull(),
								"childrenIds": ["folder-expanded", "folder-collapsed", "split-1", "unknown-1"],
								"data": ["itemContainer": [String: Any]()]
							],
							"folder-expanded",
							[
								"id": "folder-expanded",
								"parentID": "pin-default",
								"createdAt": 800000110.0,
								"title": "Docs",
								"childrenIds": ["nested-folder", "pin-1"],
								"data": ["list": [String: Any]()]
							],
							"nested-folder",
							[
								"id": "nested-folder",
								"parentID": "folder-expanded",
								"createdAt": 800000120.0,
								"title": "Specs",
								"childrenIds": ["pin-2"],
								"data": ["list": [String: Any]()]
							],
							"pin-1",
							[
								"id": "pin-1",
								"parentID": "folder-expanded",
								"createdAt": 800000130.0,
								"title": "Custom Spec Title",
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://docs.example/a",
										"savedTitle": "Original Spec Page"
									]
								]
							],
							"pin-2",
							[
								"id": "pin-2",
								"parentID": "nested-folder",
								"createdAt": 800000140.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://docs.example/b",
										"savedTitle": "Nested Spec"
									]
								]
							],
							"folder-collapsed",
							[
								"id": "folder-collapsed",
								"parentID": "pin-default",
								"createdAt": 800000150.0,
								"title": "Archive Ref",
								"childrenIds": ["pin-3"],
								"data": ["list": [String: Any]()]
							],
							"pin-3",
							[
								"id": "pin-3",
								"parentID": "folder-collapsed",
								"createdAt": 800000160.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://ref.example/",
										"savedTitle": "Reference"
									]
								]
							],
							"split-1",
							[
								"id": "split-1",
								"parentID": "pin-default",
								"createdAt": 800000170.0,
								"title": NSNull(),
								"childrenIds": ["split-tab-a", "split-tab-b"],
								"data": ["splitView": ["orientation": "vertical"]]
							],
							"split-tab-a",
							[
								"id": "split-tab-a",
								"parentID": "split-1",
								"createdAt": 800000180.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://split-a.example/",
										"savedTitle": "Split A"
									]
								]
							],
							"split-tab-b",
							[
								"id": "split-tab-b",
								"parentID": "split-1",
								"createdAt": 800000190.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://split-b.example/",
										"savedTitle": "Split B"
									]
								]
							],
							"unknown-1",
							[
								"id": "unknown-1",
								"parentID": "pin-default",
								"createdAt": 800000200.0,
								"title": "Future Arc Widget",
								"childrenIds": [],
								"data": ["futureNoteCard": ["body": "ignored"]]
							],
							"today-default",
							[
								"id": "today-default",
								"parentID": NSNull(),
								"createdAt": 800000210.0,
								"title": NSNull(),
								"childrenIds": ["today-1"],
								"data": ["itemContainer": [String: Any]()]
							],
							"today-1",
							[
								"id": "today-1",
								"parentID": "today-default",
								"createdAt": 800000220.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://news.example/",
										"savedTitle": "Daily News",
										"timeLastActiveAt": 800002000.0
									]
								]
							],
							"pin-custom",
							[
								"id": "pin-custom",
								"parentID": NSNull(),
								"createdAt": 800000230.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": ["itemContainer": [String: Any]()]
							],
							"today-custom",
							[
								"id": "today-custom",
								"parentID": NSNull(),
								"createdAt": 800000240.0,
								"title": NSNull(),
								"childrenIds": ["today-2"],
								"data": ["itemContainer": [String: Any]()]
							],
							"today-2",
							[
								"id": "today-2",
								"parentID": "today-custom",
								"createdAt": 800000250.0,
								"title": NSNull(),
								"childrenIds": [],
								"data": [
									"tab": [
										"savedURL": "https://tracker.example/",
										"savedTitle": "Issue Tracker"
									]
								]
							]
						]
					]
				]
			]
		]

		let windowsPayload: [String: Any] = [
			"lastFocusedSpaceID": "space-custom",
			"windows": [
				[
					"focusedSpaceID": "space-custom",
					"expandedItems": [
						"folder-expanded",
						["expanded": [String: Any]()]
					]
				]
			]
		]

		do {
			try writeJSON(sidebarPayload, to: tempDir.appendingPathComponent("StorableSidebar.json"))
			try writeJSON(windowsPayload, to: tempDir.appendingPathComponent("StorableWindows.json"))

			let existingDefault = ProfileRecord(engineKey: "default", name: "Existing Default", sortOrder: 0)
			let plan = try WorkspaceImporter.buildPlan(
				from: tempDir,
				source: .arc,
				existingProfileKeys: ["default"],
				existingProfiles: [existingDefault],
				baseSortOrder: 2
			)

			precondition(plan.profiles.count == 1, "existing default profile must be reused; only custom profile should be created")
			precondition(plan.profiles[0].engineKey == "Profile-2")
			precondition(plan.spaces.count == 2)
			precondition(plan.spaces[0].profileID == existingDefault.id)
			precondition(plan.spaces[0].sortOrder == 2)
			precondition(plan.spaces[0].iconName == "arc.planet")
			precondition(plan.spaces[0].theme.style == .gradient)
			precondition(plan.spaces[0].theme.colors.count == 2)
			precondition(plan.spaces[0].theme.appearance == "dark")
			precondition(plan.spaces[0].theme.isVibrant == true)

			precondition(plan.spaces[1].profileID == plan.profiles[0].id)
			precondition(plan.spaces[1].sortOrder == 3)
			precondition(plan.spaces[1].iconName == "\u{1F680}")
			precondition(plan.spaces[1].theme.style == .solid)
			precondition(plan.spaces[1].theme.colors.count == 1)
			precondition(plan.spaces[1].theme.appearance == "light")
			precondition(plan.spaces[1].theme.isVibrant == false)
			precondition(plan.activeSpaceID == plan.spaces[1].id, "activeSpaceID must follow StorableWindows lastFocusedSpaceID")

			precondition(plan.summary.favoritesCount == 3)
			precondition(plan.summary.foldersCount == 3)
			precondition(plan.summary.pinnedTabsCount == 5, "splitView tabs must unwrap cleanly into pinned tabs")
			precondition(plan.summary.todayTabsCount == 2)

			let docsFolder = plan.items.first { $0.kind == .folder && $0.title == "Docs" }!
			let specsFolder = plan.items.first { $0.kind == .folder && $0.title == "Specs" }!
			let archiveFolder = plan.items.first { $0.kind == .folder && $0.title == "Archive Ref" }!
			precondition(!docsFolder.isCollapsed, "folder present in expandedItems must stay expanded")
			precondition(specsFolder.isCollapsed, "nested folder absent from expandedItems must be collapsed")
			precondition(archiveFolder.isCollapsed, "folder absent from expandedItems must be collapsed")
			precondition(specsFolder.parentFolderID == docsFolder.id)

			let customTitlePin = plan.items.first { $0.anchorURL == "https://docs.example/a" }!
			precondition(customTitlePin.title == "Original Spec Page")
			precondition(customTitlePin.customTitle == "Custom Spec Title")
			precondition(customTitlePin.displayTitle == "Custom Spec Title")

			let plainPin = plan.items.first { $0.anchorURL == "https://docs.example/b" }!
			precondition(plainPin.title == "Nested Spec" && plainPin.customTitle == nil)

			let mailFav = plan.items.first { $0.section == .favorite && $0.anchorURL == "https://mail.example/" }!
			precondition(mailFav.spaceID == nil && mailFav.customTitle == "Mail")
			precondition(mailFav.createdAt == Date(timeIntervalSinceReferenceDate: 800000010.0))
			precondition(mailFav.lastActiveAt == Date(timeIntervalSinceReferenceDate: 800001000.0))

			precondition(plan.items.contains(where: { $0.anchorURL == "https://split-a.example/" }))
			precondition(plan.items.contains(where: { $0.anchorURL == "https://split-b.example/" }))

			// Without StorableWindows.json, folders default to expanded (isCollapsed = false)
			try FileManager.default.removeItem(at: tempDir.appendingPathComponent("StorableWindows.json"))
			let noWindowsPlan = try WorkspaceImporter.buildPlan(
				from: tempDir.appendingPathComponent("StorableSidebar.json"),
				source: .arc
			)
			precondition(noWindowsPlan.profiles.count == 2)
			precondition(noWindowsPlan.items.filter { $0.kind == .folder }.allSatisfy { !$0.isCollapsed },
			             "missing StorableWindows.json must default all folders to expanded")
		} catch {
			preconditionFailure("testArcSyntheticImportWithThemesAndWindows failed: \(error)")
		}
	}

	// MARK: - Real Arc Schema Fixture

	static func testArcRealSchemaFixtureAndStoreRoundTrip() {
		let repoRoot = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
		let fixtureDir = repoRoot.appendingPathComponent("tools/arc-archive/schemas", isDirectory: true)
		let sidebarFixture = fixtureDir.appendingPathComponent("StorableSidebar.json", isDirectory: false)
		guard FileManager.default.fileExists(atPath: sidebarFixture.path) else {
			return
		}

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		do {
			let plan = try WorkspaceImporter.buildPlan(
				from: fixtureDir,
				source: .arc,
				existingProfileKeys: [],
				existingProfiles: [],
				baseSortOrder: 0
			)
			precondition(!plan.profiles.isEmpty, "real Arc fixture must import profiles")
			precondition(!plan.spaces.isEmpty, "real Arc fixture must import spaces")
			precondition(plan.summary.favoritesCount > 0, "real Arc fixture must import favorites")
			precondition(plan.summary.foldersCount > 0, "real Arc fixture must import folders")
			precondition(plan.summary.pinnedTabsCount > 0, "real Arc fixture must import pinned tabs")
			precondition(plan.summary.todayTabsCount > 0, "real Arc fixture must import today tabs")

			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.applyImport(
				profiles: plan.profiles,
				spaces: plan.spaces,
				items: plan.items,
				setActiveSpaceID: plan.activeSpaceID
			)
			let loaded = try store.loadSnapshot()
			store.close()

			precondition(loaded.profiles.count == plan.profiles.count)
			precondition(loaded.spaces.count == plan.spaces.count)
			precondition(loaded.items.count == plan.items.count)
			precondition(loaded.activeSpaceID == plan.activeSpaceID)

			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let reloaded = try reopened.loadSnapshot()
			precondition(reloaded.spaces.map(\.id) == plan.spaces.map(\.id))
			precondition(reloaded.items.count == plan.items.count)
		} catch {
			preconditionFailure("testArcRealSchemaFixtureAndStoreRoundTrip failed: \(error)")
		}
	}

	// MARK: - Chrome Importer

	static func testChromeMultiProfileAndNestedFoldersImport() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let defaultDir = tempDir.appendingPathComponent("Default", isDirectory: true)
		let profile2Dir = tempDir.appendingPathComponent("Profile 2", isDirectory: true)

		let localState: [String: Any] = [
			"profile": [
				"info_cache": [
					"Default": ["name": "Personal"],
					"Profile 2": ["name": "Engineering"]
				]
			]
		]

		let defaultBookmarks: [String: Any] = [
			"roots": [
				"bookmark_bar": [
					"type": "folder",
					"name": "Bookmarks Bar",
					"children": [
						[
							"type": "url",
							"name": "Search",
							"url": "https://example.org/search",
							"date_added": "13350000000000000"
						],
						[
							"type": "folder",
							"name": "Reading",
							"children": [
								[
									"type": "folder",
									"name": "Systems",
									"children": [
										[
											"type": "url",
											"name": "Kernel Notes",
											"url": "https://example.org/kernel"
										]
									]
								]
							]
						]
					]
				],
				"other": [
					"type": "folder",
					"name": "Other Bookmarks",
					"children": [
						[
							"type": "url",
							"name": "Side Note",
							"url": "https://example.org/other"
						]
					]
				],
				"synced": [
					"type": "folder",
					"name": "Mobile Bookmarks",
					"children": []
				]
			]
		]

		let profile2Bookmarks: [String: Any] = [
			"roots": [
				"bookmark_bar": [
					"type": "folder",
					"name": "Bookmarks Bar",
					"children": [
						[
							"type": "url",
							"name": "Repo",
							"url": "https://code.example/repo"
						]
					]
				],
				"other": ["type": "folder", "name": "Other Bookmarks", "children": []],
				"synced": ["type": "folder", "name": "Mobile Bookmarks", "children": []]
			]
		]

		do {
			try FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
			try FileManager.default.createDirectory(at: profile2Dir, withIntermediateDirectories: true)
			try writeJSON(localState, to: tempDir.appendingPathComponent("Local State"))
			try writeJSON(defaultBookmarks, to: defaultDir.appendingPathComponent("Bookmarks"))
			try writeJSON(profile2Bookmarks, to: profile2Dir.appendingPathComponent("Bookmarks"))

			let plan = try WorkspaceImporter.buildPlan(
				from: tempDir,
				source: .chrome,
				existingProfileKeys: [],
				existingProfiles: [],
				baseSortOrder: 0
			)

			precondition(plan.profiles.count == 2)
			precondition(plan.profiles.map(\.engineKey) == ["default", "Profile-2"])
			precondition(plan.profiles.map(\.name) == ["Personal", "Engineering"])
			precondition(plan.spaces.count == 2)
			precondition(plan.spaces[0].name == "Personal" && plan.spaces[1].name == "Engineering")
			precondition(plan.summary.foldersCount == 3)
			precondition(plan.summary.pinnedTabsCount == 4)

			let readingFolder = plan.items.first { $0.kind == .folder && $0.title == "Reading" }!
			let systemsFolder = plan.items.first { $0.kind == .folder && $0.title == "Systems" }!
			let kernelTab = plan.items.first { $0.anchorURL == "https://example.org/kernel" }!
			precondition(systemsFolder.parentFolderID == readingFolder.id)
			precondition(kernelTab.parentFolderID == systemsFolder.id)
			precondition(kernelTab.section == .pinned)

			// Direct Bookmarks file import defaults to "default" profile
			let directPlan = try WorkspaceImporter.buildPlan(
				from: profile2Dir.appendingPathComponent("Bookmarks"),
				source: .chrome
			)
			precondition(directPlan.profiles.count == 1 && directPlan.profiles[0].engineKey == "default")
			precondition(directPlan.spaces.count == 1 && directPlan.items.count == 1)
		} catch {
			preconditionFailure("testChromeMultiProfileAndNestedFoldersImport failed: \(error)")
		}
	}

	// MARK: - Safari Importer

	static func testSafariXMLAndBinaryPlistImport() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let plistPayload: [String: Any] = [
			"WebBookmarkType": "WebBookmarkTypeList",
			"Title": "",
			"Children": [
				[
					"WebBookmarkType": "WebBookmarkTypeProxy",
					"WebBookmarkIdentifier": "History",
					"Title": "History"
				],
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "BookmarksBar",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://fav-one.example/",
							"URIDictionary": ["title": "Fav One"]
						],
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://fav-two.example/",
							"URIDictionary": ["title": "Fav Two"]
						],
						[
							"WebBookmarkType": "WebBookmarkTypeList",
							"Title": "Bar Folder",
							"Children": [
								[
									"WebBookmarkType": "WebBookmarkTypeLeaf",
									"URLString": "https://bar-child.example/",
									"URIDictionary": ["title": "Bar Child"]
								]
							]
						]
					]
				],
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "BookmarksMenu",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeList",
							"Title": "Design Links",
							"Children": [
								[
									"WebBookmarkType": "WebBookmarkTypeLeaf",
									"URLString": "https://design.example/",
									"URIDictionary": ["title": "Design Home"]
								]
							]
						]
					]
				]
			]
		]

		let xmlURL = tempDir.appendingPathComponent("Bookmarks-xml.plist")
		let binaryDir = tempDir.appendingPathComponent("SafariBinary", isDirectory: true)
		let binaryURL = binaryDir.appendingPathComponent("Bookmarks.plist")

		do {
			let xmlData = try PropertyListSerialization.data(fromPropertyList: plistPayload, format: .xml, options: 0)
			try xmlData.write(to: xmlURL)

			try FileManager.default.createDirectory(at: binaryDir, withIntermediateDirectories: true)
			let binaryData = try PropertyListSerialization.data(fromPropertyList: plistPayload, format: .binary, options: 0)
			try binaryData.write(to: binaryURL)

			for targetURL in [xmlURL, binaryDir] {
				let plan = try WorkspaceImporter.buildPlan(from: targetURL, source: .safari)
				precondition(plan.profiles.count == 1 && plan.profiles[0].engineKey == "default")
				precondition(plan.spaces.count == 1 && plan.spaces[0].name == "Safari")
				precondition(plan.summary.favoritesCount == 2)
				precondition(plan.summary.foldersCount == 3)
				precondition(plan.summary.pinnedTabsCount == 2)

				let favs = plan.items.filter { $0.section == .favorite }
				precondition(favs.allSatisfy { $0.spaceID == nil && $0.parentFolderID == nil })
				precondition(favs.map(\.title) == ["Fav One", "Fav Two"])

				let barFolder = plan.items.first { $0.kind == .folder && $0.title == "Bar Folder" }!
				let barChild = plan.items.first { $0.anchorURL == "https://bar-child.example/" }!
				precondition(barChild.parentFolderID == barFolder.id && barChild.section == .pinned)

				let menuFolder = plan.items.first { $0.kind == .folder && $0.title == "BookmarksMenu" }!
				let designFolder = plan.items.first { $0.kind == .folder && $0.title == "Design Links" }!
				let designTab = plan.items.first { $0.anchorURL == "https://design.example/" }!
				precondition(designFolder.parentFolderID == menuFolder.id)
				precondition(designTab.parentFolderID == designFolder.id)
			}
		} catch {
			preconditionFailure("testSafariXMLAndBinaryPlistImport failed: \(error)")
		}
	}

	// MARK: - End-to-End Coordinator Import

	static func testCoordinatorImportEndToEndKeepsTabsDormant() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")
		let safariDir = tempDir.appendingPathComponent("Safari", isDirectory: true)
		let plistURL = safariDir.appendingPathComponent("Bookmarks.plist")

		let plistPayload: [String: Any] = [
			"WebBookmarkType": "WebBookmarkTypeList",
			"Title": "",
			"Children": [
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "Favorites",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://fav.example/",
							"URIDictionary": ["title": "Example Favorite"]
						]
					]
				],
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "Work Links",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://pinned-1.example/",
							"URIDictionary": ["title": "Pinned One"]
						],
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://pinned-2.example/",
							"URIDictionary": ["title": "Pinned Two"]
						]
					]
				]
			]
		]

		ImporterMockSDK.reset()
		var api = ImporterMockSDK.makeAPI()

		do {
			try FileManager.default.createDirectory(at: safariDir, withIntermediateDirectories: true)
			let plistData = try PropertyListSerialization.data(fromPropertyList: plistPayload, format: .xml, options: 0)
			try plistData.write(to: plistURL)

			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.bootstrapIfNeeded()

			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let defaultProfile = coordinator.snapshot.profiles[0]
				let profileHandle = coordinator.profileHandle(for: defaultProfile.id)!
				ImporterMockSDK.emitProfileReady(profile: profileHandle)

				let summary = try coordinator.importWorkspace(from: plistURL, source: .safari)
				precondition(summary.profilesCount == 0, "coordinator import must reuse bootstrapped default profile")
				precondition(summary.spacesCount == 1)
				precondition(summary.favoritesCount == 1)
				precondition(summary.foldersCount == 1)
				precondition(summary.pinnedTabsCount == 2)

				precondition(ImporterMockSDK.createdTabs.isEmpty,
				             "dormant imported tabs must not invoke tab_create during import")

				let sidebarSnapshot = coordinator.sidebarView.model.snapshot
				precondition(sidebarSnapshot.spaces.contains(where: { $0.name == "Safari" }))
				precondition(sidebarSnapshot.activeSpace?.name == "Safari")
				precondition(sidebarSnapshot.favorites.map(\.title) == ["Example Favorite"])
				precondition(sidebarSnapshot.pinnedNodes.count == 1)
				precondition(sidebarSnapshot.pinnedNodes[0].title == "Work Links")
				precondition(sidebarSnapshot.pinnedNodes[0].children.map(\.title) == ["Pinned One", "Pinned Two"])
			}

			// Verify persistence across store reopen
			let reopened = try WorkspaceStore(databaseURL: dbURL)
			defer { reopened.close() }
			let persisted = try reopened.loadSnapshot()
			precondition(persisted.spaces.contains(where: { $0.name == "Safari" }))
			precondition(persisted.items.contains(where: { $0.section == .favorite && $0.anchorURL == "https://fav.example/" }))
			precondition(persisted.items.contains(where: { $0.section == .pinned && $0.anchorURL == "https://pinned-1.example/" }))
		} catch {
			preconditionFailure("testCoordinatorImportEndToEndKeepsTabsDormant failed: \(error)")
		}
	}

	// MARK: - Error Cases

	static func testImportErrors() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let missingURL = tempDir.appendingPathComponent("does-not-exist.json")
		var threwNotFound = false
		do {
			_ = try WorkspaceImporter.buildPlan(from: missingURL, source: .arc)
		} catch WorkspaceImporterError.fileNotFound {
			threwNotFound = true
		} catch {
			preconditionFailure("Expected fileNotFound, got \(error)")
		}
		precondition(threwNotFound)

		let malformedURL = tempDir.appendingPathComponent("bad.json")
		do {
			try "{not valid json".write(to: malformedURL, atomically: true, encoding: .utf8)
		} catch {
			preconditionFailure("Failed to write malformed test fixture: \(error)")
		}
		var threwMalformed = false
		do {
			_ = try WorkspaceImporter.buildPlan(from: malformedURL, source: .chrome)
		} catch WorkspaceImporterError.malformedData {
			threwMalformed = true
		} catch {
			preconditionFailure("Expected malformedData, got \(error)")
		}
		precondition(threwMalformed)

		let emptyPlistURL = tempDir.appendingPathComponent("Bookmarks.plist")
		do {
			let data = try PropertyListSerialization.data(
				fromPropertyList: ["WebBookmarkType": "WebBookmarkTypeList", "Children": []],
				format: .xml,
				options: 0
			)
			try data.write(to: emptyPlistURL)
		} catch {
			preconditionFailure("Failed to write empty plist fixture: \(error)")
		}
		var threwEmpty = false
		do {
			_ = try WorkspaceImporter.buildPlan(from: emptyPlistURL, source: .safari)
		} catch WorkspaceImporterError.emptyImport(.safari) {
			threwEmpty = true
		} catch {
			preconditionFailure("Expected emptyImport, got \(error)")
		}
		precondition(threwEmpty)
	}

	// MARK: - Regression Tests

	static func testReviewerRegressionCases() {
		testEmptyChromeAndArcTopAppsDoNotCreateOrphanProfiles()
		testReimportReusesSanitizedProfileAndAppendsFavoriteSortOrders()
		testArcNestedItemContainerUnwrapsListFolders()
		testSafariReadingListDisplayTitleMapping()
		testCorruptAuxiliaryFilesFailLoudly()
	}

	static func testEmptyChromeAndArcTopAppsDoNotCreateOrphanProfiles() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		// 1. Empty Chrome profile ("Profile 2") must not create an orphan profile
		let chromeDir = tempDir.appendingPathComponent("Chrome", isDirectory: true)
		let defaultDir = chromeDir.appendingPathComponent("Default", isDirectory: true)
		let emptyProfileDir = chromeDir.appendingPathComponent("Profile 2", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
			try FileManager.default.createDirectory(at: emptyProfileDir, withIntermediateDirectories: true)
			try writeJSON(
				[
					"profile": [
						"info_cache": [
							"Default": ["name": "Personal"],
							"Profile 2": ["name": "Empty Profile"]
						]
					]
				],
				to: chromeDir.appendingPathComponent("Local State")
			)
			try writeJSON(
				[
					"roots": [
						"bookmark_bar": [
							"type": "folder",
							"name": "Bookmarks Bar",
							"children": [
								["type": "url", "name": "Keep", "url": "https://keep.example/"]
							]
						]
					]
				],
				to: defaultDir.appendingPathComponent("Bookmarks")
			)
			try writeJSON(
				[
					"roots": [
						"bookmark_bar": ["type": "folder", "name": "Bookmarks Bar", "children": []],
						"other": ["type": "folder", "name": "Other Bookmarks", "children": []],
						"synced": ["type": "folder", "name": "Mobile Bookmarks", "children": []]
					]
				],
				to: emptyProfileDir.appendingPathComponent("Bookmarks")
			)

			let chromePlan = try WorkspaceImporter.buildPlan(from: chromeDir, source: .chrome)
			precondition(chromePlan.profiles.count == 1 && chromePlan.profiles[0].engineKey == "default",
			             "empty Chrome profile must not create an orphan ProfileRecord")
			precondition(chromePlan.spaces.count == 1)
		} catch {
			preconditionFailure("Empty Chrome profile regression failed: \(error)")
		}

		// 2. Empty Arc topAppsContainerIDs profile with no Spaces must not create an orphan profile
		let arcFile = tempDir.appendingPathComponent("StorableSidebar.json")
		do {
			try writeJSON(
				[
					"version": 1,
					"sidebar": [
						"containers": [
							["global": [String: Any]()],
							[
								"topAppsContainerIDs": [
									["default": true], "top-default",
									["custom": ["_0": ["directoryBasename": "Empty TopApps Profile"]]], "top-empty"
								],
								"spaces": [
									"space-1",
									[
										"id": "space-1",
										"title": "Main",
										"profile": ["default": true],
										"containerIDs": ["pinned", "pin-1"]
									]
								],
								"items": [
									"top-default",
									[
										"id": "top-default",
										"childrenIds": ["fav-1"],
										"data": ["itemContainer": [String: Any]()]
									],
									"fav-1",
									[
										"id": "fav-1",
										"childrenIds": [],
										"data": ["tab": ["savedURL": "https://fav.example/", "savedTitle": "Fav"]]
									],
									"top-empty",
									[
										"id": "top-empty",
										"childrenIds": [],
										"data": ["itemContainer": [String: Any]()]
									],
									"pin-1",
									[
										"id": "pin-1",
										"childrenIds": [],
										"data": ["itemContainer": [String: Any]()]
									]
								]
							]
						]
					]
				],
				to: arcFile
			)

			let arcPlan = try WorkspaceImporter.buildPlan(from: arcFile, source: .arc)
			precondition(arcPlan.profiles.count == 1 && arcPlan.profiles[0].engineKey == "default",
			             "empty topAppsContainerIDs profile must not create an orphan ProfileRecord")
		} catch {
			preconditionFailure("Empty Arc topApps regression failed: \(error)")
		}
	}

	static func testReimportReusesSanitizedProfileAndAppendsFavoriteSortOrders() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let arcDir = tempDir.appendingPathComponent("ArcImport", isDirectory: true)
		let sidebarURL = arcDir.appendingPathComponent("StorableSidebar.json")

		do {
			try FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)
			try writeJSON(
				[
					"version": 1,
					"sidebar": [
						"containers": [
							["global": [String: Any]()],
							[
								"topAppsContainerIDs": [
									["custom": ["_0": ["directoryBasename": "Profile 2"]]], "top-p2"
								],
								"spaces": [
									"sp-2",
									[
										"id": "sp-2",
										"title": "Work",
										"profile": ["custom": ["_0": ["directoryBasename": "Profile 2"]]],
										"containerIDs": ["pinned", "pin-p2"]
									]
								],
								"items": [
									"top-p2",
									[
										"id": "top-p2",
										"childrenIds": ["fav-new-1", "fav-new-2"],
										"data": ["itemContainer": [String: Any]()]
									],
									"fav-new-1",
									[
										"id": "fav-new-1",
										"childrenIds": [],
										"data": ["tab": ["savedURL": "https://new-1.example/", "savedTitle": "New One"]]
									],
									"fav-new-2",
									[
										"id": "fav-new-2",
										"childrenIds": [],
										"data": ["tab": ["savedURL": "https://new-2.example/", "savedTitle": "New Two"]]
									],
									"pin-p2",
									[
										"id": "pin-p2",
										"childrenIds": [],
										"data": ["itemContainer": [String: Any]()]
									]
								]
							]
						]
					]
				],
				to: sidebarURL
			)

			// Seed existing Profile-2 with two existing favorites (sortOrder 0 and 1)
			let existingProfile2 = ProfileRecord(engineKey: "Profile-2", name: "Profile 2", sortOrder: 1)
			let existingSpace = SpaceRecord(profileID: existingProfile2.id, name: "Existing Work", sortOrder: 0)
			let existingFav0 = SidebarItemRecord(
				profileID: existingProfile2.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Existing 0",
				anchorURL: "https://existing-0.example/",
				sortOrder: 0
			)
			let existingFav1 = SidebarItemRecord(
				profileID: existingProfile2.id,
				spaceID: nil,
				section: .favorite,
				kind: .tab,
				title: "Existing 1",
				anchorURL: "https://existing-1.example/",
				sortOrder: 1
			)

			let store = try WorkspaceStore(databaseURL: dbURL)
			try store.applyImport(
				profiles: [existingProfile2],
				spaces: [existingSpace],
				items: [existingFav0, existingFav1],
				setActiveSpaceID: existingSpace.id
			)

			ImporterMockSDK.reset()
			var api = ImporterMockSDK.makeAPI()
			try withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }

				let summary = try coordinator.importWorkspace(from: sidebarURL, source: .arc)
				precondition(summary.profilesCount == 0, "re-importing Profile 2 must reuse existing Profile-2")
				precondition(coordinator.snapshot.profiles.count == 1)
				precondition(coordinator.snapshot.profiles[0].id == existingProfile2.id)

				let favs = coordinator.snapshot.items
					.filter { $0.profileID == existingProfile2.id && $0.section == .favorite }
					.sorted { $0.sortOrder < $1.sortOrder }
				precondition(favs.map(\.title) == ["Existing 0", "Existing 1", "New One", "New Two"])
				precondition(favs.map(\.sortOrder) == [0, 1, 2, 3],
				             "imported favorites must append after existing favorites without sortOrder collision")
			}
		} catch {
			preconditionFailure("testReimportReusesSanitizedProfileAndAppendsFavoriteSortOrders failed: \(error)")
		}
	}

	static func testArcNestedItemContainerUnwrapsListFolders() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let sidebarURL = tempDir.appendingPathComponent("StorableSidebar.json")

		do {
			try writeJSON(
				[
					"version": 1,
					"sidebar": [
						"containers": [
							["global": [String: Any]()],
							[
								"topAppsContainerIDs": [],
								"spaces": [
									"sp-1",
									[
										"id": "sp-1",
										"title": "Nested",
										"profile": ["default": true],
										"containerIDs": ["pinned", "pin-root"]
									]
								],
								"items": [
									"pin-root",
									[
										"id": "pin-root",
										"childrenIds": ["nested-container"],
										"data": ["itemContainer": [String: Any]()]
									],
									"nested-container",
									[
										"id": "nested-container",
										"childrenIds": ["inner-folder", "after-tab"],
										"data": ["itemContainer": [String: Any]()]
									],
									"inner-folder",
									[
										"id": "inner-folder",
										"title": "Wrapped Folder",
										"childrenIds": ["folder-tab"],
										"data": ["list": [String: Any]()]
									],
									"folder-tab",
									[
										"id": "folder-tab",
										"childrenIds": [],
										"data": ["tab": ["savedURL": "https://wrapped.example/", "savedTitle": "Wrapped Tab"]]
									],
									"after-tab",
									[
										"id": "after-tab",
										"childrenIds": [],
										"data": ["tab": ["savedURL": "https://after.example/", "savedTitle": "After Tab"]]
									]
								]
							]
						]
					]
				],
				to: sidebarURL
			)

			let plan = try WorkspaceImporter.buildPlan(from: sidebarURL, source: .arc)
			precondition(plan.summary.foldersCount == 1)
			precondition(plan.summary.pinnedTabsCount == 2)
			let folder = plan.items.first { $0.kind == .folder && $0.title == "Wrapped Folder" }!
			let childTab = plan.items.first { $0.anchorURL == "https://wrapped.example/" }!
			let afterTab = plan.items.first { $0.anchorURL == "https://after.example/" }!
			precondition(childTab.parentFolderID == folder.id)
			precondition(folder.sortOrder == 0 && afterTab.sortOrder == 1)
		} catch {
			preconditionFailure("testArcNestedItemContainerUnwrapsListFolders failed: \(error)")
		}
	}

	static func testSafariReadingListDisplayTitleMapping() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let plistURL = tempDir.appendingPathComponent("Bookmarks.plist")

		let plistPayload: [String: Any] = [
			"WebBookmarkType": "WebBookmarkTypeList",
			"Title": "",
			"Children": [
				[
					"WebBookmarkType": "WebBookmarkTypeList",
					"Title": "com.apple.ReadingList",
					"Children": [
						[
							"WebBookmarkType": "WebBookmarkTypeLeaf",
							"URLString": "https://read-later.example/",
							"URIDictionary": ["title": "Read Later Article"]
						]
					]
				]
			]
		]

		do {
			let data = try PropertyListSerialization.data(fromPropertyList: plistPayload, format: .xml, options: 0)
			try data.write(to: plistURL)

			let plan = try WorkspaceImporter.buildPlan(from: plistURL, source: .safari)
			precondition(plan.summary.foldersCount == 1)
			precondition(plan.summary.pinnedTabsCount == 1)
			let readingFolder = plan.items.first { $0.kind == .folder }!
			precondition(readingFolder.title == "Reading List",
			             "com.apple.ReadingList must map to Reading List instead of raw identifier")
			let item = plan.items.first { $0.kind == .tab }!
			precondition(item.parentFolderID == readingFolder.id)
		} catch {
			preconditionFailure("testSafariReadingListDisplayTitleMapping failed: \(error)")
		}
	}

	static func testCorruptAuxiliaryFilesFailLoudly() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		// 1. Corrupt sibling StorableWindows.json in Arc import must throw malformedData
		let arcDir = tempDir.appendingPathComponent("ArcCorruptWindows", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)
			try writeJSON(
				[
					"version": 1,
					"sidebar": [
						"containers": [
							["global": [String: Any]()],
							[
								"topAppsContainerIDs": [],
								"spaces": ["sp-1", ["id": "sp-1", "title": "One", "profile": ["default": true], "containerIDs": []]],
								"items": []
							]
						]
					]
				],
				to: arcDir.appendingPathComponent("StorableSidebar.json")
			)
			try "{corrupt windows json".write(
				to: arcDir.appendingPathComponent("StorableWindows.json"),
				atomically: true,
				encoding: .utf8
			)

			var threwWindows = false
			do {
				_ = try WorkspaceImporter.buildPlan(from: arcDir, source: .arc)
			} catch WorkspaceImporterError.malformedData {
				threwWindows = true
			}
			precondition(threwWindows, "corrupt StorableWindows.json must throw malformedData")
		} catch {
			preconditionFailure("Corrupt StorableWindows.json setup failed: \(error)")
		}

		// 2. Unused sibling StorableBoosts.json in Arc import must not break workspace import
		let arcBoostDir = tempDir.appendingPathComponent("ArcCorruptBoosts", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: arcBoostDir, withIntermediateDirectories: true)
			try writeJSON(
				[
					"version": 1,
					"sidebar": [
						"containers": [
							["global": [String: Any]()],
							[
								"topAppsContainerIDs": [],
								"spaces": ["sp-1", ["id": "sp-1", "title": "One", "profile": ["default": true], "containerIDs": []]],
								"items": []
							]
						]
					]
				],
				to: arcBoostDir.appendingPathComponent("StorableSidebar.json")
			)
			try "[corrupt boosts json".write(
				to: arcBoostDir.appendingPathComponent("StorableBoosts.json"),
				atomically: true,
				encoding: .utf8
			)

			let plan = try WorkspaceImporter.buildPlan(from: arcBoostDir, source: .arc)
			precondition(plan.spaces.count == 1, "unused StorableBoosts.json must not block Arc workspace import")
		} catch {
			preconditionFailure("Unused StorableBoosts.json check failed: \(error)")
		}

		// 3. Corrupt Chrome Local State must throw malformedData
		let chromeDir = tempDir.appendingPathComponent("ChromeCorruptLocalState", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: chromeDir.appendingPathComponent("Default"), withIntermediateDirectories: true)
			try "{corrupt local state".write(
				to: chromeDir.appendingPathComponent("Local State"),
				atomically: true,
				encoding: .utf8
			)
			try writeJSON(["roots": [String: Any]()], to: chromeDir.appendingPathComponent("Default/Bookmarks"))

			var threwLocalState = false
			do {
				_ = try WorkspaceImporter.buildPlan(from: chromeDir, source: .chrome)
			} catch WorkspaceImporterError.malformedData {
				threwLocalState = true
			}
			precondition(threwLocalState, "corrupt Chrome Local State must throw malformedData")
		} catch {
			preconditionFailure("Corrupt Chrome Local State setup failed: \(error)")
		}
	}

	// MARK: - Arc 1:1 Fidelity Regressions

	static func testArcFidelityImportIconsThemesGrainAndEmptyStage() {
		// 1. Exact Arc Space iconType mapping with zero bogus sparkles fallback.
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "planet"]]) == "arc.planet")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "musicalNote"]]) == "arc.music")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "terminal"]]) == "arc.terminal")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "copy"]]) == "arc.copy")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["emoji_v2": "\u{1F1EC}\u{1F1E7}"]]) == "\u{1F1EC}\u{1F1E7}")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["emoji": 128640]]) == "\u{1F680}")
		precondition(ArcImporter.parseIconName(from: [:]) == "", "missing iconType must map to empty string (dot in switcher, no header icon)")
		precondition(ArcImporter.parseIconName(from: nil) == "", "nil customInfo must map to empty string")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "unknownFutureIcon"]]) == "", "unknown icon must never fall back to sparkles")
		precondition(ArcImporter.parseIconName(from: ["iconType": ["icon": "sparkles"]]) == "sparkles", "explicit sparkles must still be preserved")

		// 2. Solid-filled custom Arc icons render crisp non-empty alpha coverage.
		for customIcon in [ArcCustomSpaceIcon.planet, .music, .terminal, .copy] {
			let image = customIcon.renderTemplateNSImage(pointSize: 16)
			precondition(image.isTemplate, "\(customIcon.rawValue) must render as template image")
			guard let tiff = image.tiffRepresentation,
			      let rep = NSBitmapImageRep(data: tiff) else {
				preconditionFailure("failed to rasterize \(customIcon.rawValue)")
			}
			var opaquePixels = 0
			for y in 0..<rep.pixelsHigh {
				for x in 0..<rep.pixelsWide {
					if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.5 {
						opaquePixels += 1
					}
				}
			}
			let fraction = Double(opaquePixels) / Double(max(1, rep.pixelsWide * rep.pixelsHigh))
			precondition(fraction >= 0.15, "\(customIcon.rawValue) must render bold solid-filled geometry (opaque fraction=\(fraction))")
		}

		// 3. Real Arc theme schema parsing (extendedSRGB, translucencyStyle, scaled noiseFactor, palette fallback).
		let singleTheme = ArcImporter.parseTheme(from: [
			"windowTheme": [
				"background": [
					"single": [
						"_0": [
							"isVibrant": true,
							"contentOverBackgroundAppearance": "light",
							"style": [
								"color": [
									"_0": [
										"blendedSingleColor": [
											"_0": [
												"color": ["red": 0.843, "green": 0.701, "blue": 0.366, "alpha": 1.0, "colorSpace": "extendedSRGB"],
												"modifiers": ["intensityFactor": 0.8, "overlay": "grain", "noiseFactor": 0.4],
												"translucencyStyle": "light"
											]
										]
									]
								]
							]
						]
					]
				]
			]
		])
		precondition(singleTheme.style == .solid)
		precondition(singleTheme.appearance == "light")
		precondition(singleTheme.isVibrant)
		precondition(abs(singleTheme.intensityFactor - 0.8) < 0.001)
		precondition(abs(singleTheme.noiseFactor - 0.12) < 0.001, "Arc noiseFactor 0.4 must scale smoothly to 0.12 (got \(singleTheme.noiseFactor))")

		let gradientTheme = ArcImporter.parseTheme(from: [
			"windowTheme": [
				"background": [
					"single": [
						"_0": [
							"isVibrant": true,
							"style": [
								"color": [
									"_0": [
										"blendedGradient": [
											"_0": [
												"baseColors": [
													["red": 0.446, "green": 0.609, "blue": 0.474, "alpha": 1.0, "colorSpace": "extendedSRGB"],
													["red": 0.628, "green": 0.474, "blue": 0.607, "alpha": 1.0, "colorSpace": "extendedSRGB"]
												],
												"modifiers": ["intensityFactor": 0.805, "overlay": "grain", "noiseFactor": 0.2],
												"translucencyStyle": "light"
											]
										]
									]
								]
							]
						]
					]
				]
			]
		])
		precondition(gradientTheme.style == .gradient)
		precondition(gradientTheme.colors.count == 2)
		precondition(gradientTheme.appearance == "light", "translucencyStyle must supply appearance fallback when contentOverBackgroundAppearance is absent")
		precondition(abs(gradientTheme.noiseFactor - 0.06) < 0.001, "Arc noiseFactor 0.2 must scale smoothly to 0.06 (got \(gradientTheme.noiseFactor))")

		let paletteTheme = ArcImporter.parseTheme(from: [
			"windowTheme": [
				"primaryColorPalette": [
					"midTone": ["red": 0.5, "green": 0.4, "blue": 0.3, "alpha": 1.0]
				]
			]
		])
		precondition(paletteTheme.style == .solid && paletteTheme.noiseFactor == 0.0)

		// 4. Subtle velvety matte film grain calibration bounds.
		let lightAppearance = NSAppearance(named: .aqua)!
		let resolvedWarm = BrowserAppearance.resolveTheme(singleTheme, effectiveAppearance: lightAppearance)
		let maxLayerNoise = BrowserAppearance.layerNoiseOpacity(for: resolvedWarm.noiseOpacity)
		precondition(maxLayerNoise <= 0.14 && maxLayerNoise > 0.02, "calibrated noise layer opacity must stay subtle (got \(maxLayerNoise))")
		guard let rep2x = BrowserAppearance.noiseTileImage.representations
			.compactMap({ $0 as? NSBitmapImageRep })
			.first(where: { $0.pixelsWide == 256 }) else {
			preconditionFailure("noiseTileImage must provide a 256x256 @2x representation to avoid visible 64pt tiling")
		}
		var signedSum = 0.0
		var signedSqSum = 0.0
		let pixelCount = rep2x.pixelsWide * rep2x.pixelsHigh
		if let data = rep2x.bitmapData {
			for i in 0..<pixelCount {
				let white = Double(data[i * 2])
				let alpha = Double(data[i * 2 + 1])
				let signed = (white >= alpha * 0.5 ? alpha : -alpha) / 255.0
				signedSum += signed
				signedSqSum += signed * signed
			}
		}
		let tileMean = signedSum / Double(pixelCount)
		let tileRMS = sqrt(max(0, signedSqSum / Double(pixelCount) - tileMean * tileMean))
		precondition(abs(tileMean) < 0.03, "noise tile must remain zero-mean (mean=\(tileMean))")
		precondition(tileRMS < 0.50, "triangular-distributed grain tile must be softer than binary salt-and-pepper (rms=\(tileRMS))")

		// Vibrant mid-tone theme on light appearance must stay richer (lower luminance) than raw washed-out tint.
		let rawOchreLum = BrowserAppearance.relativeLuminance(r: 0.843, g: 0.701, b: 0.366)
		let calibratedStop = resolvedWarm.solidColor!.usingColorSpace(.sRGB)!
		let calibratedLum = BrowserAppearance.relativeLuminance(
			r: Double(calibratedStop.redComponent),
			g: Double(calibratedStop.greenComponent),
			b: Double(calibratedStop.blueComponent)
		)
		precondition(calibratedLum < rawOchreLum, "light-mode vibrant mid-tone theme must retain rich saturation instead of washing out")

		// 5. Empty stage keeps themed backdrop when hidden warm-pooled webviews are present.
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
		stage.appearance = NSAppearance(named: .darkAqua)
		stage.applyTheme(singleTheme)
		let pooledWebView = NSView(frame: stage.bounds)
		pooledWebView.isHidden = true
		stage.webHostView.pageHostView.addSubview(pooledWebView)
		stage.setHasAttachedWebView(false)
		precondition(stage.showsEmptyBackdrop, "hidden warm-pooled webview must not block empty-stage themed backdrop")
		precondition(!stage.emptyBackdropGradient.isHidden, "empty backdrop gradient must stay visible when no active tab is attached")

		// 6. Full Arc extraction + starter Favorite deduplication + starter Space replacement + Archive metadata.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [String: Any]()],
					[
						"topAppsContainerIDs": [
							["default": true], "top-default"
						],
						"spaces": [
							"sp-0",
							[
								"id": "sp-0", "title": "Personal", "profile": ["default": true],
								"containerIDs": ["pinned", "pin-0", "unpinned", "unpin-0"],
								"customInfo": ["iconType": ["icon": "planet"]]
							],
							"sp-1",
							[
								"id": "sp-1", "title": "Audio", "profile": ["default": true],
								"containerIDs": ["pinned", "pin-1", "unpinned", "unpin-1"],
								"customInfo": ["iconType": ["icon": "musicalNote"]]
							],
							"sp-2",
							[
								"id": "sp-2", "title": "Notes", "profile": ["default": true],
								"containerIDs": ["pinned", "pin-2", "unpinned", "unpin-2"],
								"customInfo": [String: Any]()
							]
						],
						"items": [
							"top-default", ["id": "top-default", "childrenIds": ["fav-google", "fav-example"], "data": ["itemContainer": [String: Any]()]],
							"fav-google", ["id": "fav-google", "childrenIds": [], "data": ["tab": ["savedURL": "https://www.google.com/", "savedTitle": "Google"]]],
							"fav-example", ["id": "fav-example", "childrenIds": [], "data": ["tab": ["savedURL": "https://alpha.example/", "savedTitle": "Alpha"]]],
							"pin-0", ["id": "pin-0", "childrenIds": ["fld-1"], "data": ["itemContainer": [String: Any]()]],
							"fld-1", ["id": "fld-1", "title": "Projects", "childrenIds": ["pin-tab-1"], "data": ["list": [String: Any]()]],
							"pin-tab-1", ["id": "pin-tab-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://proj.example/", "savedTitle": "Project"]]],
							"unpin-0", ["id": "unpin-0", "childrenIds": ["today-0"], "data": ["itemContainer": [String: Any]()]],
							"today-0", ["id": "today-0", "childrenIds": [], "data": ["tab": ["savedURL": "https://today0.example/", "savedTitle": "Today 0"]]],
							"pin-1", ["id": "pin-1", "childrenIds": [], "data": ["itemContainer": [String: Any]()]],
							"unpin-1", ["id": "unpin-1", "childrenIds": [], "data": ["itemContainer": [String: Any]()]],
							"pin-2", ["id": "pin-2", "childrenIds": [], "data": ["itemContainer": [String: Any]()]],
							"unpin-2", ["id": "unpin-2", "childrenIds": ["today-2"], "data": ["itemContainer": [String: Any]()]],
							"today-2", ["id": "today-2", "childrenIds": [], "data": ["tab": ["savedURL": "https://today2.example/", "savedTitle": "Today 2"]]]
						]
					]
				]
			]
		]
		let archivePayload: [String: Any] = [
			"version": 1,
			"items": [
				"arch-pair-1",
				[
					"reason": "manual",
					"archivedAt": 800000500.0,
					"source": ["space": ["_0": "sp-2"]],
					"sidebarItem": [
						"id": "arch-item-1",
						"title": "Closed Item",
						"data": ["tab": ["savedURL": "https://archived.example/", "savedTitle": "Archived Page"]]
					]
				]
			]
		]

		do {
			try writeJSON(sidebarPayload, to: tempDir.appendingPathComponent("StorableSidebar.json"))
			try writeJSON(archivePayload, to: tempDir.appendingPathComponent("StorableArchiveItems.json"))

			let store = try WorkspaceStore.inMemory()
			try store.bootstrapIfNeeded()
			let initial = try store.loadSnapshot()
			let defaultProfile = initial.profiles[0]
			// Seed a starter Favorite using non-www http form to prove equivalence dedup works.
			try store.insertItem(
				SidebarItemRecord(
					profileID: defaultProfile.id,
					spaceID: nil,
					section: .favorite,
					kind: .tab,
					title: "Google",
					anchorURL: "http://google.com",
					sortOrder: 0
				)
			)
			let withStarterFav = try store.loadSnapshot()

			let resolver = ProfileImportResolver(
				existingProfileKeys: [defaultProfile.engineKey],
				existingProfiles: withStarterFav.profiles
			)
			let rawBundle = try ArcImporter.buildBundle(
				from: tempDir,
				profiles: [],
				selectedCategories: ImportCategory.defaultWorkspaceCategories,
				resolver: resolver,
				baseSortOrder: 1
			)
			precondition(rawBundle.archives.count == 1)
			precondition(rawBundle.archives[0].reason == .closed)
			precondition(rawBundle.provenance.contains { $0.entityKind == .archive && $0.sourceItemID == "archive:arch-item-1" })

			let dedup = ImportDeduplicator.apply(
				bundle: rawBundle,
				browser: .arc,
				mode: .mergeSkipDuplicates,
				targetProfileID: nil,
				context: ImportDeduplicator.Context(
					existingProfiles: withStarterFav.profiles,
					existingSpaces: withStarterFav.spaces,
					existingItems: withStarterFav.items,
					existingProvenance: [],
					baseSpaceSortOrder: 1
				)
			)
			try store.applyImportBundle(dedup.bundle, setActiveSpaceID: dedup.bundle.activeSpaceID)
			let final = try store.loadSnapshot()

			// Untouched starter Personal space replaced -> exact Arc count, order, icons!
			precondition(final.spaces.count == 3, "starter Personal space must be replaced cleanly (got \(final.spaces.count))")
			precondition(final.spaces.map(\.name) == ["Personal", "Audio", "Notes"])
			precondition(final.spaces.map(\.iconName) == ["arc.planet", "arc.music", ""])
			precondition(final.spaces.map(\.sortOrder) == [0, 1, 2])

			// Starter Google favorite deduplicated cleanly against imported https://www.google.com/
			let favs = final.items.filter { $0.section == .favorite }
			precondition(favs.count == 2, "equivalent starter Google favorite must not duplicate (got \(favs.count))")
			precondition(final.items.filter { $0.kind == .folder }.count == 1)
			precondition(final.items.filter { $0.section == .pinned && $0.kind == .tab }.count == 1)
			precondition(final.items.filter { $0.section == .today && $0.kind == .tab }.count == 2)
			precondition(SidebarFavoritesGridView.columnCount(for: 6, containerWidth: 240) == 3,
			             "6 favorites at standard 240pt sidebar width must lay out 3+3")
		} catch {
			preconditionFailure("testArcFidelityImportIconsThemesGrainAndEmptyStage failed: \(error)")
		}
	}

	static func testArcFullWizardPipelineFreshAndReimportRepair() {
		// Verify legacy wireframe icon names resolve to solid-filled Arc icons immediately.
		precondition(ArcCustomSpaceIcon.resolved(from: "globe") == .planet)
		precondition(ArcCustomSpaceIcon.resolved(from: "terminal") == .terminal)
		precondition(ArcCustomSpaceIcon.resolved(from: "doc.on.doc") == .copy)
		precondition(ArcCustomSpaceIcon.resolved(from: "music.note") == .music)
		precondition(ArcCustomSpaceIcon.resolved(from: "arc.planet") == .planet)
		precondition(ArcCustomSpaceIcon.resolved(from: "sparkles") == nil)

		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let arcDir = tempDir.appendingPathComponent("Arc", isDirectory: true)
		try! FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)

		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [String: Any]()],
					[
						"topAppsContainerIDs": [
							["default": true], "top-default"
						],
						"spaces": [
							"sp-main",
							[
								"id": "sp-main", "title": "Main", "profile": ["default": true],
								"containerIDs": ["pinned", "pin-main", "unpinned", "unpin-main"],
								"customInfo": [
									"iconType": ["icon": "planet"],
									"windowTheme": [
										"background": [
											"single": [
												"_0": [
													"isVibrant": true,
													"contentOverBackgroundAppearance": "dark",
													"style": [
														"color": [
															"_0": [
																"blendedGradient": [
																	"_0": [
																		"baseColors": [
																			["red": 0.2, "green": 0.3, "blue": 0.5, "alpha": 1.0],
																			["red": 0.4, "green": 0.2, "blue": 0.6, "alpha": 1.0]
																		],
																		"modifiers": ["intensityFactor": 0.8, "noiseFactor": 0.1]
																	]
																]
															]
														]
													]
												]
											]
										]
									]
								]
							],
							"sp-dev",
							[
								"id": "sp-dev", "title": "Dev", "profile": ["default": true],
								"containerIDs": ["pinned", "pin-dev", "unpinned", "unpin-dev"],
								"customInfo": [
									"iconType": ["icon": "terminal"],
									"windowTheme": [
										"background": [
											"single": [
												"_0": [
													"isVibrant": true,
													"contentOverBackgroundAppearance": "dark",
													"style": [
														"color": [
															"_0": [
																"blendedSingleColor": [
																	"_0": [
																		"color": ["red": 0.15, "green": 0.25, "blue": 0.35, "alpha": 1.0],
																		"modifiers": ["intensityFactor": 0.75, "noiseFactor": 0.05]
																	]
																]
															]
														]
													]
												]
											]
										]
									]
								]
							]
						],
						"items": [
							"top-default", ["id": "top-default", "childrenIds": ["fav-1", "fav-2", "fav-3"], "data": ["itemContainer": [String: Any]()]],
							"fav-1", ["id": "fav-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://www.google.com/", "savedTitle": "Google"]]],
							"fav-2", ["id": "fav-2", "childrenIds": [], "data": ["tab": ["savedURL": "https://example.org/", "savedTitle": "Example"]]],
							"fav-3", ["id": "fav-3", "childrenIds": [], "data": ["tab": ["savedURL": "https://docs.example/", "savedTitle": "Docs"]]],
							"pin-main", ["id": "pin-main", "childrenIds": ["fld-work", "pin-1"], "data": ["itemContainer": [String: Any]()]],
							"fld-work", ["id": "fld-work", "title": "Work", "childrenIds": ["pin-in-fld"], "data": ["list": [String: Any]()]],
							"pin-in-fld", ["id": "pin-in-fld", "childrenIds": [], "data": ["tab": ["savedURL": "https://work.example/", "savedTitle": "Work Tab"]]],
							"pin-1", ["id": "pin-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://pin1.example/", "savedTitle": "Pin 1"]]],
							"unpin-main", ["id": "unpin-main", "childrenIds": ["today-1", "today-2"], "data": ["itemContainer": [String: Any]()]],
							"today-1", ["id": "today-1", "childrenIds": [], "data": ["tab": ["savedURL": "https://today1.example/", "savedTitle": "Today 1"]]],
							"today-2", ["id": "today-2", "childrenIds": [], "data": ["tab": ["savedURL": "https://today2.example/", "savedTitle": "Today 2"]]],
							"pin-dev", ["id": "pin-dev", "childrenIds": [], "data": ["itemContainer": [String: Any]()]],
							"unpin-dev", ["id": "unpin-dev", "childrenIds": ["split-1"], "data": ["itemContainer": [String: Any]()]],
							"split-1", ["id": "split-1", "childrenIds": ["sp-t1", "sp-t2"], "data": ["splitView": [String: Any]()]],
							"sp-t1", ["id": "sp-t1", "childrenIds": [], "data": ["tab": ["savedURL": "https://split1.example/", "savedTitle": "Split 1"]]],
							"sp-t2", ["id": "sp-t2", "childrenIds": [], "data": ["tab": ["savedURL": "https://split2.example/", "savedTitle": "Split 2"]]]
						]
					]
				]
			]
		]
		try! writeJSON(sidebarPayload, to: arcDir.appendingPathComponent("StorableSidebar.json"))

		final class NoOpKeychainProvider: KeychainSecretProvider {
			func fetchSecret(service: String, account: String) -> KeychainSecretResult {
				.denied("disabled in headless test")
			}
		}

		func runWizardImport(coordinator: BrowserSessionCoordinator, homeDir: URL) -> ImportWizardViewModel {
			let engine = ImportEngine(keychainProvider: NoOpKeychainProvider())
			let deps = ImportWizardDependencies.live(engine: engine, host: coordinator, homeDirectory: homeDir)
			let vm = ImportWizardViewModel(dependencies: deps, preselectedBrowserKind: .arc)
			let sem1 = DispatchSemaphore(value: 0)
			Task { @MainActor in
				await vm.runDiscovery()
				sem1.signal()
			}
			while sem1.wait(timeout: .now()) == .timedOut {
				RunLoop.main.run(until: Date().addingTimeInterval(0.005))
			}
			precondition(vm.canProceedFromSource, "wizard must discover synthetic Arc fixture")
			vm.proceedToConfigure()
			vm.startImport()
			let deadline = Date().addingTimeInterval(10.0)
			while vm.step != ImportWizardStep.summary && Date() < deadline {
				RunLoop.main.run(until: Date().addingTimeInterval(0.005))
			}
			precondition(vm.step == ImportWizardStep.summary, "wizard import must reach summary step")
			return vm
		}

		let fakeHome = tempDir.appendingPathComponent("Home", isDirectory: true)
		let fakeArcRoot = fakeHome.appendingPathComponent("Library/Application Support/Arc", isDirectory: true)
		try! FileManager.default.createDirectory(at: fakeArcRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
		try! FileManager.default.copyItem(at: arcDir, to: fakeArcRoot)

		// Case A: Fresh starter workspace through full wizard pipeline.
		ImporterMockSDK.reset()
		var apiA = ImporterMockSDK.makeAPI()
		withUnsafePointer(to: &apiA) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let vm = runWizardImport(coordinator: coordinator, homeDir: fakeHome)
			precondition(vm.result?.cancelled == false && vm.result?.totalFailed == 0)
			precondition(ImporterMockSDK.createdTabs.isEmpty, "imported tabs must remain dormant")

			let snap = try! store.loadSnapshot()
			precondition(snap.spaces.map(\.name) == ["Main", "Dev"])
			precondition(snap.spaces.map(\.iconName) == ["arc.planet", "arc.terminal"])
			precondition(snap.spaces.allSatisfy { $0.theme.style != .default })
			precondition(snap.items.filter { $0.section == .favorite }.count == 3)
			precondition(snap.items.filter { $0.kind == .folder }.count == 1)
			precondition(snap.items.filter { $0.section == .pinned && $0.kind == .tab }.count == 2)
			precondition(snap.items.filter { $0.section == .today && $0.kind == .tab }.count == 4)
			precondition(snap.splitGroups.count == 1)

			let sidebarModel = coordinator.layout.sidebar.model
			precondition(sidebarModel.snapshot.spaces.map(\.iconName) == ["arc.planet", "arc.terminal"])
			precondition(sidebarModel.favorites.count == 3)
			precondition(sidebarModel.pinnedNodes.count == 2)
			precondition(sidebarModel.todayNodes.count == 2)
		}

		// Case B: Re-import repair over an existing degraded workspace with legacy wireframe icons,
		// duplicate Favorites, default themes, and orphaned provenance rows blocking Today/Pinned/Folder items.
		ImporterMockSDK.reset()
		var apiB = ImporterMockSDK.makeAPI()
		withUnsafePointer(to: &apiB) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let baseSnap = try! store.loadSnapshot()
			let defaultProfile = baseSnap.profiles[0]
			let legacyMain = SpaceRecord(profileID: defaultProfile.id, name: "Main", iconName: "globe", theme: .default, sortOrder: 1)
			let legacyDev = SpaceRecord(profileID: defaultProfile.id, name: "Dev", iconName: "terminal", theme: .default, sortOrder: 2)
			try! store.createSpace(legacyMain)
			try! store.createSpace(legacyDev)
			try! store.insertItem(SidebarItemRecord(profileID: defaultProfile.id, spaceID: nil, section: .favorite, kind: .tab, title: "Google", anchorURL: "https://www.google.com/", sortOrder: 0))
			try! store.insertItem(SidebarItemRecord(profileID: defaultProfile.id, spaceID: nil, section: .favorite, kind: .tab, title: "Google Dup", anchorURL: "http://google.com", sortOrder: 1))
			try! store.recordImportProvenance([
				ImportProvenanceRecord(sourceBrowser: "arc", sourceProfile: "default", sourceItemID: "today-1", normalizedURL: "https://today1.example", entityKind: .todayTab, targetID: UUID().uuidString, profileID: defaultProfile.id),
				ImportProvenanceRecord(sourceBrowser: "arc", sourceProfile: "default", sourceItemID: "today-2", normalizedURL: "https://today2.example", entityKind: .todayTab, targetID: UUID().uuidString, profileID: defaultProfile.id),
				ImportProvenanceRecord(sourceBrowser: "arc", sourceProfile: "default", sourceItemID: "pin-1", normalizedURL: "https://pin1.example", entityKind: .pinnedTab, targetID: UUID().uuidString, profileID: defaultProfile.id),
				ImportProvenanceRecord(sourceBrowser: "arc", sourceProfile: "default", sourceItemID: "fld-work", normalizedURL: nil, entityKind: .folder, targetID: UUID().uuidString, profileID: defaultProfile.id),
				ImportProvenanceRecord(sourceBrowser: "arc", sourceProfile: "default", sourceItemID: "split-1", normalizedURL: nil, entityKind: .splitGroup, targetID: UUID().uuidString, profileID: defaultProfile.id)
			])

			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let vm = runWizardImport(coordinator: coordinator, homeDir: fakeHome)
			precondition(vm.result?.cancelled == false && vm.result?.totalFailed == 0)

			let repaired = try! store.loadSnapshot()
			let mainSpace = repaired.spaces.first { $0.id == legacyMain.id }!
			let devSpace = repaired.spaces.first { $0.id == legacyDev.id }!
			precondition(mainSpace.iconName == "arc.planet" && mainSpace.theme.style == .gradient,
			             "re-import must repair Main space icon and theme")
			precondition(devSpace.iconName == "arc.terminal" && devSpace.theme.style == .solid,
			             "re-import must repair Dev space icon and theme")
			precondition(repaired.items.filter { $0.section == .favorite }.count == 3,
			             "re-import must deduplicate existing duplicate favorites and add missing ones")
			precondition(repaired.items.filter { $0.kind == .folder && $0.spaceID == legacyMain.id }.count == 1,
			             "re-import must restore missing folder despite orphaned provenance")
			precondition(repaired.items.filter { $0.section == .pinned && $0.kind == .tab && $0.spaceID == legacyMain.id }.count == 2,
			             "re-import must restore missing pinned tabs despite orphaned provenance")
			precondition(repaired.items.filter { $0.section == .today && $0.kind == .tab && $0.spaceID == legacyMain.id }.count == 2,
			             "re-import must restore missing today tabs despite orphaned provenance")
			precondition(repaired.splitGroups.count == 1,
			             "re-import must restore missing split group despite orphaned provenance")
			precondition(coordinator.layout.sidebar.model.favorites.count == 3)
			precondition(coordinator.layout.sidebar.model.todayNodes.count == 2)
		}
	}

	static func testArcExactSpaceOrderingFreshAndReimport() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let arcDir = tempDir.appendingPathComponent("Arc", isDirectory: true)
		try! FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)

		// Intentionally store container.spaces in scrambled dictionary order while
		// firebaseSyncState.syncData.orderedSpaceIDs.value encodes the authoritative 1:1 Arc UI order.
		let spaceEntries: [(id: String, title: String, iconInfo: [String: Any])] = [
			("sp-planet", "Home", ["iconType": ["icon": "planet"]]),
			("sp-music", "Audio", ["iconType": ["icon": "musicalNote"]]),
			("sp-term", "Dev", ["iconType": ["icon": "terminal"]]),
			("sp-copy", "Docs", ["iconType": ["icon": "copy"]]),
			("sp-emoji", "UK", ["iconType": ["emoji_v2": "🇬🇧"]]),
			("sp-dot-1", "Scratch", [:])
		]
		let scrambledIndices = [5, 2, 0, 4, 1, 3]
		var scrambledSpacesArray: [Any] = []
		for idx in scrambledIndices {
			let entry = spaceEntries[idx]
			scrambledSpacesArray.append(entry.id)
			var spaceDict: [String: Any] = [
				"id": entry.id,
				"title": entry.title,
				"profile": ["default": true],
				"containerIDs": ["pinned", "p-\(entry.id)", "unpinned", "u-\(entry.id)"]
			]
			if !entry.iconInfo.isEmpty {
				spaceDict["customInfo"] = entry.iconInfo
			}
			scrambledSpacesArray.append(spaceDict)
		}

		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [:]],
					[
						"spaces": scrambledSpacesArray,
						"items": []
					]
				]
			],
			"firebaseSyncState": [
				"syncData": [
					"orderedSpaceIDs": [
						"value": spaceEntries.map(\.id),
						"lastChangeDate": 790000000.0
					]
				]
			]
		]
		try! writeJSON(sidebarPayload, to: arcDir.appendingPathComponent("StorableSidebar.json"))

		let expectedNames = ["Home", "Audio", "Dev", "Docs", "UK", "Scratch"]
		let expectedIcons = ["arc.planet", "arc.music", "arc.terminal", "arc.copy", "🇬🇧", ""]

		// Case 1: Fresh import over starter workspace yields exact 1:1 Arc order & icons.
		do {
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let snap = try! store.loadSnapshot()
			let resolver = ProfileImportResolver(
				existingProfileKeys: Set(snap.profiles.map(\.engineKey)),
				existingProfiles: snap.profiles
			)
			let rawBundle = try! ArcImporter.buildBundle(
				from: arcDir,
				profiles: [],
				selectedCategories: [.spacesAndTabs],
				resolver: resolver,
				baseSortOrder: 1
			)
			let dedup = ImportDeduplicator.apply(
				bundle: rawBundle,
				browser: .arc,
				mode: .mergeSkipDuplicates,
				targetProfileID: nil,
				context: ImportDeduplicator.Context(
					existingProfiles: snap.profiles,
					existingSpaces: snap.spaces,
					existingItems: snap.items,
					existingProvenance: []
				)
			)
			try! store.applyImportBundle(dedup.bundle, setActiveSpaceID: dedup.bundle.activeSpaceID)

			let after = try! store.loadSnapshot()
			precondition(after.spaces.map(\.name) == expectedNames,
			             "fresh Arc import must match exact 1:1 Arc Space order (got \(after.spaces.map(\.name)))")
			precondition(after.spaces.map(\.iconName) == expectedIcons,
			             "fresh Arc import must preserve solid icons, emoji, and iconless dot (got \(after.spaces.map(\.iconName)))")
			precondition(after.spaces.map(\.sortOrder) == [0, 1, 2, 3, 4, 5],
			             "fresh Arc import must assign contiguous sortOrder 0..5")
		}

		// Case 2: Re-import over existing workspace with scrambled sortOrders, stale icons, and missing Audio/Docs spaces.
		do {
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let base = try! store.loadSnapshot()
			let defaultProfile = base.profiles[0]

			// Seed existing spaces in scrambled order with stale icons (including sparkles on iconless Scratch).
			let existingScratch = SpaceRecord(profileID: defaultProfile.id, name: "Scratch", iconName: "sparkles", sortOrder: 1)
			let existingDev = SpaceRecord(profileID: defaultProfile.id, name: "Dev", iconName: "terminal", sortOrder: 2)
			let existingHome = SpaceRecord(profileID: defaultProfile.id, name: "Home", iconName: "globe", sortOrder: 3)
			let existingUK = SpaceRecord(profileID: defaultProfile.id, name: "UK", iconName: "🇬🇧", sortOrder: 4)
			try! store.createSpace(existingScratch)
			try! store.createSpace(existingDev)
			try! store.createSpace(existingHome)
			try! store.createSpace(existingUK)

			let snap = try! store.loadSnapshot()
			let resolver = ProfileImportResolver(
				existingProfileKeys: Set(snap.profiles.map(\.engineKey)),
				existingProfiles: snap.profiles
			)
			let rawBundle = try! ArcImporter.buildBundle(
				from: arcDir,
				profiles: [],
				selectedCategories: [.spacesAndTabs],
				resolver: resolver,
				baseSortOrder: (snap.spaces.map(\.sortOrder).max() ?? -1) + 1
			)
			let dedup = ImportDeduplicator.apply(
				bundle: rawBundle,
				browser: .arc,
				mode: .mergeSkipDuplicates,
				targetProfileID: nil,
				context: ImportDeduplicator.Context(
					existingProfiles: snap.profiles,
					existingSpaces: snap.spaces,
					existingItems: snap.items,
					existingProvenance: []
				)
			)
			try! store.applyImportBundle(dedup.bundle, setActiveSpaceID: dedup.bundle.activeSpaceID)

			let after = try! store.loadSnapshot()
			let arcPrefix = Array(after.spaces.prefix(expectedNames.count))
			precondition(arcPrefix.map(\.name) == expectedNames,
			             "Arc re-import must reorder existing + newly imported spaces to exact 1:1 Arc order (got \(after.spaces.map(\.name)))")
			precondition(arcPrefix.map(\.iconName) == expectedIcons,
			             "Arc re-import must refresh legacy/stale icons and clear iconless dot cleanly (got \(arcPrefix.map(\.iconName)))")
			precondition(arcPrefix.map(\.sortOrder) == [0, 1, 2, 3, 4, 5],
			             "Arc re-import must persist updated sort_order 0..5 in SQLite")
			precondition(after.spaces.last?.name == "Personal" && after.spaces.last?.sortOrder == 6,
			             "non-Arc surviving space must shift cleanly after reordered Arc spaces without sortOrder collision")
		}
	}

	static func testArcReimportReplacesStarterClearsSparklesAndOrders() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let arcDir = tempDir.appendingPathComponent("Arc", isDirectory: true)
		try! FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)

		let spaceEntries: [(id: String, title: String, iconInfo: [String: Any])] = [
			("arc-s0", "Home", ["iconType": ["icon": "planet"]]),
			("arc-s1", "Audio", ["iconType": ["icon": "musicalNote"]]),
			("arc-s2", "Dev", ["iconType": ["icon": "terminal"]]),
			("arc-s3", "Docs", ["iconType": ["icon": "copy"]]),
			("arc-s4", "Region", ["iconType": ["emoji_v2": "🇬🇧"]]),
			("arc-s5", "ExtraOne", [:]),
			("arc-s6", "ExtraTwo", [:]),
			("arc-s7", "ExtraThree", [:])
		]
		var spacesArray: [Any] = []
		for entry in spaceEntries.reversed() {
			spacesArray.append(entry.id)
			var spaceDict: [String: Any] = [
				"id": entry.id,
				"title": entry.title,
				"profile": ["default": true],
				"containerIDs": ["pinned", "p-\(entry.id)", "unpinned", "u-\(entry.id)"]
			]
			if !entry.iconInfo.isEmpty {
				spaceDict["customInfo"] = entry.iconInfo
			}
			spacesArray.append(spaceDict)
		}

		// Newer firebaseSyncState covers all 8 spaces while older sidebarSyncState covers only 3.
		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [:]],
					["spaces": spacesArray, "items": []]
				]
			],
			"firebaseSyncState": [
				"syncData": [
					"orderedSpaceIDs": [
						"value": spaceEntries.map(\.id),
						"lastChangeDate": 810000000.0
					]
				]
			],
			"sidebarSyncState": [
				"lastSuccessfulSyncDate": 760000000.0,
				"container": [
					"value": [
						"orderedSpaceIDs": ["arc-s2", "arc-s1", "arc-s0"]
					]
				]
			]
		]
		try! writeJSON(sidebarPayload, to: arcDir.appendingPathComponent("StorableSidebar.json"))

		let expectedNames = spaceEntries.map(\.title)
		let expectedIcons = ["arc.planet", "arc.music", "arc.terminal", "arc.copy", "🇬🇧", "", "", ""]

		// SpaceRecord defaults iconName to "" so iconless Spaces never silently gain "sparkles".
		let defaultIconSpace = SpaceRecord(profileID: UUID(), name: "Bare")
		precondition(defaultIconSpace.iconName.isEmpty,
		             "SpaceRecord default iconName must be empty rather than sparkles")

		// Re-import over a workspace mirroring an older import:
		// - untouched starter "Personal" at sort=0 (active, created earlier, no provenance, no items)
		// - legacy Arc space "Audio" at sort=1 with no provenance row
		// - remaining 7 Arc spaces with provenance, scrambled sort_order, and stale "sparkles" on iconless spaces
		let store = try! WorkspaceStore.inMemory()
		let tBootstrap = Date(timeIntervalSince1970: 1_700_000_000)
		let tLegacy = Date(timeIntervalSince1970: 1_700_100_000)
		let tImported = Date(timeIntervalSince1970: 1_700_500_000)
		let tUserAfter = Date(timeIntervalSince1970: 1_700_900_000)

		let defaultProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: tBootstrap)
		try! store.createProfile(defaultProfile)

		let starter = SpaceRecord(
			profileID: defaultProfile.id,
			name: "Personal",
			iconName: "sparkles",
			theme: SpaceTheme(
				style: .solid,
				colors: [ThemeColorRGBA(red: 0.2, green: 0.3, blue: 0.4, alpha: 1.0)],
				intensityFactor: 1.0,
				noiseFactor: 0.02
			),
			sortOrder: 0,
			createdAt: tBootstrap
		)
		let legacyAudio = SpaceRecord(
			profileID: defaultProfile.id,
			name: "Audio",
			iconName: "arc.music",
			theme: .default,
			sortOrder: 1,
			createdAt: tLegacy
		)
		try! store.createSpace(starter)
		try! store.createSpace(legacyAudio)
		try! store.setActiveSpace(id: starter.id)

		let importedSeeds: [(srcID: String, title: String, icon: String, sort: Int)] = [
			("arc-s0", "Home", "arc.planet", 3),
			("arc-s2", "Dev", "arc.terminal", 5),
			("arc-s3", "Docs", "arc.copy", 6),
			("arc-s4", "Region", "🇬🇧", 7),
			("arc-s5", "ExtraOne", "sparkles", 8),
			("arc-s6", "ExtraTwo", "sparkles", 9),
			("arc-s7", "ExtraThree", "sparkles", 10)
		]
		var seededProvenance: [ImportProvenanceRecord] = []
		for seed in importedSeeds {
			let sp = SpaceRecord(
				profileID: defaultProfile.id,
				name: seed.title,
				iconName: seed.icon,
				theme: seed.srcID == "arc-s4" ? .ocean : .default,
				sortOrder: seed.sort,
				createdAt: tImported
			)
			try! store.createSpace(sp)
			seededProvenance.append(
				ImportProvenanceRecord(
					sourceBrowser: ImportBrowserKind.arc.rawValue,
					sourceProfile: "default",
					sourceItemID: "space:\(seed.srcID)",
					normalizedURL: nil,
					entityKind: .space,
					targetID: sp.id.uuidString,
					profileID: defaultProfile.id,
					importedAt: tImported
				)
			)
		}
		try! store.recordImportProvenance(seededProvenance)

		let snap = try! store.loadSnapshot()
		let resolver = ProfileImportResolver(
			existingProfileKeys: Set(snap.profiles.map(\.engineKey)),
			existingProfiles: snap.profiles
		)
		let rawBundle = try! ArcImporter.buildBundle(
			from: arcDir,
			profiles: [],
			selectedCategories: [.spacesAndTabs],
			resolver: resolver,
			baseSortOrder: (snap.spaces.map(\.sortOrder).max() ?? -1) + 1
		)
		let prov = try! store.loadImportProvenance(sourceBrowser: ImportBrowserKind.arc.rawValue)
		let dedup = ImportDeduplicator.apply(
			bundle: rawBundle,
			browser: .arc,
			mode: .mergeSkipDuplicates,
			targetProfileID: nil,
			context: ImportDeduplicator.Context(
				existingProfiles: snap.profiles,
				existingSpaces: snap.spaces,
				existingItems: snap.items,
				existingProvenance: prov
			)
		)
		try! store.applyImportBundle(dedup.bundle)

		let after = try! store.loadSnapshot()
		precondition(after.spaces.map(\.name) == expectedNames,
		             "re-import must remove untouched starter Personal and restore exact Arc order (got \(after.spaces.map(\.name)))")
		precondition(after.spaces.map(\.iconName) == expectedIcons,
		             "re-import must clear stale sparkles on iconless Spaces (got \(after.spaces.map(\.iconName)))")
		precondition(after.spaces.map(\.sortOrder) == [0, 1, 2, 3, 4, 5, 6, 7],
		             "re-import must compact sort_order to 0..7 (got \(after.spaces.map(\.sortOrder)))")
		precondition(after.spaces[1].id == legacyAudio.id,
		             "re-import must merge legacy prov=0 Audio space in place without creating a duplicate")
		let provAfter = try! store.loadImportProvenance(sourceBrowser: ImportBrowserKind.arc.rawValue)
		precondition(provAfter.contains(where: {
			$0.entityKind == .space && $0.sourceItemID == "space:arc-s1" && $0.targetID == legacyAudio.id.uuidString
		}), "re-import must attach Arc provenance to matched legacy prov=0 Space")
		precondition(after.activeSpaceID != starter.id && after.activeSpaceID == after.spaces.first?.id,
		             "active_space_id must move off the replaced starter Space")
		let regionSpace = after.spaces.first(where: { $0.name == "Region" })
		precondition(regionSpace?.theme == .default,
		             "Arc re-import must reset stale Space theme when incoming Arc Space uses default theme")

		// A user-created empty Personal space added after the Arc import must survive a subsequent re-import.
		let userPersonal = SpaceRecord(
			profileID: defaultProfile.id,
			name: "Personal",
			iconName: "sparkles",
			theme: .default,
			sortOrder: 8,
			createdAt: tUserAfter
		)
		try! store.createSpace(userPersonal)
		let snap2 = try! store.loadSnapshot()
		let resolver2 = ProfileImportResolver(
			existingProfileKeys: Set(snap2.profiles.map(\.engineKey)),
			existingProfiles: snap2.profiles
		)
		let rawBundle2 = try! ArcImporter.buildBundle(
			from: arcDir,
			profiles: [],
			selectedCategories: [.spacesAndTabs],
			resolver: resolver2,
			baseSortOrder: 9
		)
		let prov2 = try! store.loadImportProvenance(sourceBrowser: ImportBrowserKind.arc.rawValue)
		let dedup2 = ImportDeduplicator.apply(
			bundle: rawBundle2,
			browser: .arc,
			mode: .mergeSkipDuplicates,
			targetProfileID: nil,
			context: ImportDeduplicator.Context(
				existingProfiles: snap2.profiles,
				existingSpaces: snap2.spaces,
				existingItems: snap2.items,
				existingProvenance: prov2
			)
		)
		try! store.applyImportBundle(dedup2.bundle)
		let after2 = try! store.loadSnapshot()
		precondition(after2.spaces.contains(where: { $0.id == userPersonal.id }),
		             "user-created Personal space added after Arc import must not be deleted on re-import")
		precondition(after2.spaces.last?.id == userPersonal.id && after2.spaces.last?.sortOrder == 8,
		             "surviving post-import Personal space must remain after Arc spaces")
	}

	static func testV10ToV11MigrationRepairsImportedWorkspaceState() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("legacy-v10.sqlite")

		let store = try! WorkspaceStore(databaseURL: dbURL)
		let tBootstrap = Date(timeIntervalSince1970: 1_700_000_000)
		let tImported = Date(timeIntervalSince1970: 1_700_500_000)
		let tUserAfter = Date(timeIntervalSince1970: 1_700_900_000)

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: tBootstrap)
		try! store.createProfile(profile)

		let starter = SpaceRecord(
			profileID: profile.id,
			name: "Personal",
			iconName: "sparkles",
			theme: SpaceTheme(
				style: .solid,
				colors: [ThemeColorRGBA(red: 0.25, green: 0.25, blue: 0.3, alpha: 1.0)],
				intensityFactor: 1.0,
				noiseFactor: 0.02
			),
			sortOrder: 0,
			createdAt: tBootstrap
		)
		let arcHome = SpaceRecord(
			profileID: profile.id,
			name: "Home",
			iconName: "arc.planet",
			theme: SpaceTheme(
				style: .solid,
				colors: [ThemeColorRGBA(red: 0.8, green: 0.6, blue: 0.2, alpha: 1.0)],
				intensityFactor: 0.8,
				noiseFactor: 0.40
			),
			sortOrder: 1,
			createdAt: tImported
		)
		let arcIconless = SpaceRecord(
			profileID: profile.id,
			name: "Scratch",
			iconName: "sparkles",
			theme: .default,
			sortOrder: 2,
			createdAt: tImported
		)
		let userPersonal = SpaceRecord(
			profileID: profile.id,
			name: "Personal",
			iconName: "sparkles",
			theme: .default,
			sortOrder: 3,
			createdAt: tUserAfter
		)
		try! store.createSpace(starter)
		try! store.createSpace(arcHome)
		try! store.createSpace(arcIconless)
		try! store.createSpace(userPersonal)
		try! store.setActiveSpace(id: starter.id)

		let dupFavOld = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Example Dup",
			anchorURL: "https://www.example.com/",
			sortOrder: 0,
			createdAt: tBootstrap
		)
		let favProvenanced = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Example Kept",
			anchorURL: "https://example.com",
			sortOrder: 1,
			createdAt: tImported
		)
		let favOther = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Other",
			anchorURL: "https://other.example.org",
			sortOrder: 2,
			createdAt: tImported
		)
		try! store.insertItem(dupFavOld)
		try! store.insertItem(favProvenanced)
		try! store.insertItem(favOther)

		try! store.recordImportProvenance([
			ImportProvenanceRecord(
				sourceBrowser: ImportBrowserKind.arc.rawValue,
				sourceProfile: "default",
				sourceItemID: "space:home",
				normalizedURL: nil,
				entityKind: .space,
				targetID: arcHome.id.uuidString,
				profileID: profile.id,
				importedAt: tImported
			),
			ImportProvenanceRecord(
				sourceBrowser: ImportBrowserKind.arc.rawValue,
				sourceProfile: "default",
				sourceItemID: "space:scratch",
				normalizedURL: nil,
				entityKind: .space,
				targetID: arcIconless.id.uuidString,
				profileID: profile.id,
				importedAt: tImported
			),
			ImportProvenanceRecord(
				sourceBrowser: ImportBrowserKind.arc.rawValue,
				sourceProfile: "default",
				sourceItemID: "fav:example",
				normalizedURL: "example.com",
				entityKind: .favorite,
				targetID: favProvenanced.id.uuidString,
				profileID: profile.id,
				importedAt: tImported
			)
		])

		// Roll schema_migrations back to v10 so reopening triggers the v11 migration.
		try! store.execute("DELETE FROM schema_migrations WHERE version >= 11;")
		store.close()

		let reopened = try! WorkspaceStore(databaseURL: dbURL)
		defer { reopened.close() }
		let migrated = try! reopened.loadSnapshot()

		precondition(migrated.spaces.map(\.id) == [arcHome.id, arcIconless.id, userPersonal.id],
		             "v11 migration must delete untouched pre-import starter Personal and keep Arc + post-import Personal")
		precondition(migrated.activeSpaceID == arcHome.id,
		             "v11 migration must move active_space_id off the deleted starter Space")
		let homeAfter = migrated.spaces.first(where: { $0.id == arcHome.id })!
		precondition(abs(homeAfter.theme.noiseFactor - 0.12) < 0.001,
		             "v11 migration must calibrate uncalibrated noiseFactor > 0.15 (got \(homeAfter.theme.noiseFactor))")
		let scratchAfter = migrated.spaces.first(where: { $0.id == arcIconless.id })!
		precondition(scratchAfter.iconName.isEmpty,
		             "v11 migration must clear stale sparkles icon on Arc-imported iconless Space")
		let favsAfter = migrated.items.filter { $0.section == .favorite && $0.kind == .tab }
		precondition(favsAfter.map(\.id) == [favProvenanced.id, favOther.id],
		             "v11 migration must deduplicate Favorites preferring provenanced rows")
		precondition(favsAfter.map(\.sortOrder) == [0, 1],
		             "v11 migration must compact Favorite sort_order after removing duplicates")
	}

	static func testSpaceHoverPillGeometrySolidIconsAndDragReorder() {
		// 1. Symmetric capsule hover pill placement & shortcut keycaps.
		precondition(SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: 0) == ["⌃", "1"])
		precondition(SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: 2) == ["⌃", "3"])
		precondition(SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: 8) == ["⌃", "9"])
		precondition(SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: 9).isEmpty)

		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let anchor = NSRect(x: 200, y: 20, width: 28, height: 28)
		let pad = SidebarSpaceHoverPillLayout.shadowPadding
		let panelSize = NSSize(width: 180 + pad * 2, height: 30 + pad * 2)
		let placed = SidebarSpaceHoverPillLayout.panelPlacement(
			anchorRectInScreen: anchor,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		precondition(placed.isAboveAnchor, "Space hover pill must appear above the hovered Space icon")
		let contentOriginX = placed.origin.x + pad
		let contentOriginY = placed.origin.y + pad
		let expectedCenteredX = (anchor.midX - 90).rounded()
		precondition(abs(contentOriginX - expectedCenteredX) <= 1.0,
		             "Space hover pill must be horizontally centered on the hovered icon")
		precondition(abs(contentOriginY - (anchor.maxY + SidebarSpaceHoverPillLayout.anchorGapY)) <= 1.0,
		             "Space hover pill must sit cleanly above the icon with anchorGapY spacing")

		// Edge clamping on far-left Space icon keeps pill inside visible screen safe bounds.
		let leftAnchor = NSRect(x: 12, y: 20, width: 28, height: 28)
		let clampedLeft = SidebarSpaceHoverPillLayout.panelPlacement(
			anchorRectInScreen: leftAnchor,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		precondition(clampedLeft.origin.x + pad >= screen.minX + 8,
		             "Space hover pill must clamp within left screen safe margin without clipping")

		// Headless controller presentation smoke check.
		let hostWindow = NSWindow(
			contentRect: NSRect(x: 100, y: 100, width: 320, height: 400),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		let anchorView = NSView(frame: NSRect(x: 120, y: 16, width: 28, height: 28))
		hostWindow.contentView?.addSubview(anchorView)
		let pillModel = SidebarSpaceHoverPillModel(
			spaceName: "Dev",
			profileName: "Default",
			shortcutKeycaps: ["⌃", "3"]
		)
		let ownerID = UUID()
		SidebarSpaceHoverPillController.shared.scheduleShow(
			ownerID: ownerID,
			model: pillModel,
			anchorView: anchorView,
			delay: 0
		)
		precondition(SidebarSpaceHoverPillController.shared.isVisible,
		             "Space hover pill controller must present synchronously when delay == 0")
		precondition(SidebarSpaceHoverPillController.shared.activeModel == pillModel)
		SidebarSpaceHoverPillController.shared.resetForTesting()
		precondition(!SidebarSpaceHoverPillController.shared.isVisible)

		// 2. Solid Space icon rendering verification (non-empty solid alpha coverage at 14pt/28px).
		for icon in [ArcCustomSpaceIcon.planet, .music, .terminal, .copy] {
			let pixelSize = 28
			var pixels = [UInt8](repeating: 0, count: pixelSize * pixelSize * 4)
			let colorSpace = CGColorSpaceCreateDeviceRGB()
			let ctx = CGContext(
				data: &pixels,
				width: pixelSize,
				height: pixelSize,
				bitsPerComponent: 8,
				bytesPerRow: pixelSize * 4,
				space: colorSpace,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)!
			icon.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize), fillColor: NSColor.black.cgColor)
			var solidPixels = 0
			for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] > 180 {
				solidPixels += 1
			}
			let coverage = Double(solidPixels) / Double(pixelSize * pixelSize)
			precondition(coverage >= 0.14 && coverage <= 0.85,
			             "solid Space icon \(icon.rawValue) must render bold solid fill (coverage=\(coverage))")
		}

		// 3. Horizontal Space icon drag-to-reorder geometry + SQLite persistence + Universal Undo.
		let idA = UUID()
		let idB = UUID()
		let idC = UUID()
		let stepRight = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: [idA, idB, idC],
			draggedID: idA,
			translationX: SidebarSpaceSwitcherView.spaceButtonStride * 1.1
		)
		precondition(stepRight.order == [idB, idA, idC] && stepRight.stepDelta == 1,
		             "dragging first Space icon right by one stride must swap with second Space")
		let stepLeft = SidebarSpaceSwitcherView.reorderedSpaceIDs(
			currentOrder: [idB, idA, idC],
			draggedID: idC,
			translationX: -SidebarSpaceSwitcherView.spaceButtonStride * 2.1
		)
		precondition(stepLeft.order == [idC, idB, idA] && stepLeft.stepDelta == -2,
		             "dragging last Space icon left by two strides must move it to front")

		ImporterMockSDK.reset()
		var api = ImporterMockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let base = try! store.loadSnapshot()
			let profileID = base.profiles[0].id
			let s1 = base.spaces[0]
			let s2 = SpaceRecord(profileID: profileID, name: "Dev", iconName: "arc.terminal", sortOrder: 1)
			let s3 = SpaceRecord(profileID: profileID, name: "Docs", iconName: "arc.copy", sortOrder: 2)
			try! store.createSpace(s2)
			try! store.createSpace(s3)

			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let targetOrder = [s3.id, s1.id, s2.id]
			coordinator.layout.sidebar.model.reorderSpaces(targetOrder)
			let persisted = try! store.loadSnapshot().spaces
			precondition(persisted.map(\.id) == targetOrder,
			             "Space switcher drag-reorder must persist new sortOrder in SQLite")
			precondition(persisted.map(\.sortOrder) == [0, 1, 2])

			precondition(coordinator.undoWorkspaceAction(), "Space switcher drag-reorder must record an undoable action")
			let undone = try! store.loadSnapshot().spaces
			precondition(undone.map(\.id) == [s1.id, s2.id, s3.id],
			             "Universal Undo must revert Space switcher icon drag-reorder cleanly")
		}
	}

	static func testImportedTodayTabsWithOldSourceTimestampsSurviveAutoArchive() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let arcDir = tempDir.appendingPathComponent("Arc", isDirectory: true)
		try! FileManager.default.createDirectory(at: arcDir, withIntermediateDirectories: true)

		// Source Today tabs with 7-day-old createdAt and timeLastActiveAt timestamps.
		let sevenDaysAgoCocoa = Date().addingTimeInterval(-7 * 24 * 3600).timeIntervalSinceReferenceDate
		let sidebarPayload: [String: Any] = [
			"version": 1,
			"sidebar": [
				"containers": [
					["global": [:]],
					[
						"spaces": [
							"sp-main",
							[
								"id": "sp-main",
								"title": "Main",
								"profile": ["default": true],
								"customInfo": ["iconType": ["icon": "planet"]],
								"containerIDs": ["pinned", "c-pinned", "unpinned", "c-today"]
							]
						],
						"items": [
							"c-pinned", ["id": "c-pinned", "childrenIds": [], "data": ["itemContainer": [:]]],
							"c-today", ["id": "c-today", "childrenIds": ["t-old-1", "t-old-2"], "data": ["itemContainer": [:]]],
							"t-old-1", [
								"id": "t-old-1",
								"createdAt": sevenDaysAgoCocoa,
								"data": ["tab": ["savedTitle": "Old Today 1", "savedURL": "https://old-today-1.example", "timeLastActiveAt": sevenDaysAgoCocoa]]
							],
							"t-old-2", [
								"id": "t-old-2",
								"createdAt": sevenDaysAgoCocoa,
								"data": ["tab": ["savedTitle": "Old Today 2", "savedURL": "https://old-today-2.example"]]
							]
						]
					]
				]
			]
		]
		let windowsPayload: [String: Any] = [
			"lastFocusedSpaceID": "sp-main",
			"windows": [[
				"focusedSpaceID": "sp-main",
				"itemLastActiveDates": ["t-old-1", sevenDaysAgoCocoa, "t-old-2", sevenDaysAgoCocoa]
			]]
		]
		try! writeJSON(sidebarPayload, to: arcDir.appendingPathComponent("StorableSidebar.json"))
		try! writeJSON(windowsPayload, to: arcDir.appendingPathComponent("StorableWindows.json"))

		ImporterMockSDK.reset()
		var api = ImporterMockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let store = try! WorkspaceStore.inMemory()
			try! store.bootstrapIfNeeded()
			let snap = try! store.loadSnapshot()
			let resolver = ProfileImportResolver(
				existingProfileKeys: Set(snap.profiles.map(\.engineKey)),
				existingProfiles: snap.profiles
			)
			let rawBundle = try! ArcImporter.buildBundle(
				from: arcDir,
				profiles: [],
				selectedCategories: [.spacesAndTabs],
				resolver: resolver,
				baseSortOrder: 1
			)
			let dedup = ImportDeduplicator.apply(
				bundle: rawBundle,
				browser: .arc,
				mode: .mergeSkipDuplicates,
				targetProfileID: nil,
				context: ImportDeduplicator.Context(
					existingProfiles: snap.profiles,
					existingSpaces: snap.spaces,
					existingItems: snap.items,
					existingProvenance: []
				)
			)
			try! store.applyImportBundle(dedup.bundle, setActiveSpaceID: dedup.bundle.activeSpaceID)

			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			// Running Auto-Archive sweep immediately after import (default 12h schedule) must NOT delete imported Today tabs.
			let archivedNow = coordinator.runAutoArchiveSweep(now: Date())
			precondition(archivedNow.isEmpty,
			             "newly imported Today tabs with old source timestamps must survive Auto-Archive sweep (archived=\(archivedNow.count))")

			let liveAfterSweep = try! store.loadSnapshot().items.filter { $0.section == .today && $0.kind == .tab }
			precondition(liveAfterSweep.count == 2,
			             "both imported Today tabs must remain live in sidebar_items after Auto-Archive sweep (got \(liveAfterSweep.count))")
			precondition(coordinator.layout.sidebar.model.todayNodes.count == 2,
			             "both imported Today tabs must remain visible in SidebarViewModel")
		}
	}
}

private enum ImporterMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 10
	static var createdTabs: [(profile: ri_handle, url: String, handle: ri_handle)] = []

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 10
		createdTabs.removeAll()
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.set_event_callback = { callback, context in
			ImporterMockSDK.callback = callback
			ImporterMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = ImporterMockSDK.nextHandle
			ImporterMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = ImporterMockSDK.nextHandle
			ImporterMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = ImporterMockSDK.nextHandle
			ImporterMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.tab_create = { profile, urlPtr, outTab in
			let handle = ImporterMockSDK.nextHandle
			ImporterMockSDK.nextHandle += 1
			let url = urlPtr.map { String(cString: $0) } ?? ""
			ImporterMockSDK.createdTabs.append((profile, url, handle))
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		return api
	}
}
