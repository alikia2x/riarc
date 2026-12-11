import AppKit
import Foundation

enum WorkspaceImporterTests {
	static func runAll() {
		testArcSyntheticImportWithThemesWindowsAndBoosts()
		testArcRealSchemaFixtureAndStoreRoundTrip()
		testChromeMultiProfileAndNestedFoldersImport()
		testSafariXMLAndBinaryPlistImport()
		testCoordinatorImportEndToEndKeepsTabsDormant()
		testImportErrors()
		testReviewerRegressionCases()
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

	static func testArcSyntheticImportWithThemesWindowsAndBoosts() {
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

		let boostsDir = tempDir.appendingPathComponent("Boosts", isDirectory: true)
		let singleBoostDir = boostsDir.appendingPathComponent("github-clean", isDirectory: true)

		do {
			try FileManager.default.createDirectory(at: singleBoostDir, withIntermediateDirectories: true)
			try writeJSON(sidebarPayload, to: tempDir.appendingPathComponent("StorableSidebar.json"))
			try writeJSON(windowsPayload, to: tempDir.appendingPathComponent("StorableWindows.json"))

			try writeJSON(
				[
					"hostPattern": "github.com",
					"name": "Clean GitHub",
					"isEnabled": true
				],
				to: singleBoostDir.appendingPathComponent("manifest.json")
			)
			try "header { display: none; }".write(
				to: singleBoostDir.appendingPathComponent("styles.css"),
				atomically: true,
				encoding: .utf8
			)
			try "console.log('clean');".write(
				to: singleBoostDir.appendingPathComponent("script.js"),
				atomically: true,
				encoding: .utf8
			)

			try writeJSON(
				[
					[
						"host": "*.example.org",
						"title": "Disabled Boost",
						"css": "body { color: red; }",
						"enabled": false
					]
				],
				to: tempDir.appendingPathComponent("StorableBoosts.json")
			)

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
			precondition(plan.spaces[0].iconName == "globe")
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
			precondition(plan.summary.boostsCount == 2)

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

			let enabledBoost = plan.boosts.first { $0.hostPattern == "github.com" }!
			precondition(enabledBoost.isEnabled && enabledBoost.css == "header { display: none; }" && enabledBoost.js == "console.log('clean');")
			let disabledBoost = plan.boosts.first { $0.hostPattern == "*.example.org" }!
			precondition(!disabledBoost.isEnabled && disabledBoost.css == "body { color: red; }")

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
			preconditionFailure("testArcSyntheticImportWithThemesWindowsAndBoosts failed: \(error)")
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
				boosts: plan.boosts,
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
				boosts: [],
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

		// 2. Corrupt sibling StorableBoosts.json in Arc import must throw malformedData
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

			var threwBoosts = false
			do {
				_ = try WorkspaceImporter.buildPlan(from: arcBoostDir, source: .arc)
			} catch WorkspaceImporterError.malformedData {
				threwBoosts = true
			}
			precondition(threwBoosts, "corrupt StorableBoosts.json must throw malformedData")
		} catch {
			preconditionFailure("Corrupt StorableBoosts.json setup failed: \(error)")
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
