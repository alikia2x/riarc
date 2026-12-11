import Foundation

enum SafariImporter {
	static func buildPlan(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int
	) throws -> WorkspaceImportPlan {
		let input = try WorkspaceImporter.resolveInput(url)
		let plistURL = input.isDirectory
			? input.url.appendingPathComponent("Bookmarks.plist", isDirectory: false)
			: input.url

		guard FileManager.default.fileExists(atPath: plistURL.path) else {
			throw WorkspaceImporterError.fileNotFound(plistURL)
		}

		let data: Data
		do {
			data = try Data(contentsOf: plistURL)
		} catch {
			throw WorkspaceImporterError.malformedData(
				"Unable to read Safari Bookmarks.plist: \(error.localizedDescription)"
			)
		}

		let plistObject: Any
		do {
			plistObject = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
		} catch {
			throw WorkspaceImporterError.malformedData(
				"Invalid property list in Safari Bookmarks.plist: \(error.localizedDescription)"
			)
		}

		guard let root = plistObject as? [String: Any] else {
			throw WorkspaceImporterError.malformedData("Safari Bookmarks.plist root must be a dictionary.")
		}

		let profile = resolver.resolve(
			sourceKey: "safari:default",
			preferredEngineKey: "default",
			displayName: "Default"
		)

		let safariSpace = SpaceRecord(
			profileID: profile.id,
			name: "Safari",
			iconName: "safari",
			theme: .default,
			sortOrder: baseSortOrder,
			activeItemID: nil,
			createdAt: Date()
		)

		var items: [SidebarItemRecord] = []
		var pinnedSortOrder = 0

		let topChildren = root["Children"] as? [[String: Any]] ?? []
		for child in topChildren {
			let bookmarkType = child["WebBookmarkType"] as? String
			if bookmarkType == "WebBookmarkTypeProxy" {
				continue
			}

			if bookmarkType == "WebBookmarkTypeList" {
				let title = (child["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let nestedChildren = child["Children"] as? [[String: Any]] ?? []

				if title == "Favorites" || title == "BookmarksBar" {
					for entry in nestedChildren {
						let entryType = entry["WebBookmarkType"] as? String
						if entryType == "WebBookmarkTypeProxy" {
							continue
						} else if entryType == "WebBookmarkTypeLeaf" {
							let nextOrder = resolver.allocateFavoriteSortOrder(for: profile.id)
							if let fav = makeLeafRecord(
								entry,
								profileID: profile.id,
								spaceID: nil,
								parentFolderID: nil,
								section: .favorite,
								sortOrder: nextOrder
							) {
								items.append(fav)
							}
						} else if entryType == "WebBookmarkTypeList" {
							collectPinnedList(
								entry,
								profileID: profile.id,
								spaceID: safariSpace.id,
								parentFolderID: nil,
								sortOrder: &pinnedSortOrder,
								into: &items
							)
						}
					}
				} else {
					collectPinnedList(
						child,
						profileID: profile.id,
						spaceID: safariSpace.id,
						parentFolderID: nil,
						sortOrder: &pinnedSortOrder,
						into: &items
					)
				}
			} else if bookmarkType == "WebBookmarkTypeLeaf" {
				if let pinned = makeLeafRecord(
					child,
					profileID: profile.id,
					spaceID: safariSpace.id,
					parentFolderID: nil,
					section: .pinned,
					sortOrder: pinnedSortOrder
				) {
					items.append(pinned)
					pinnedSortOrder += 1
				}
			}
		}

		let spaces = items.isEmpty ? [] : [safariSpace]
		let referencedProfiles = resolver.filterCreatedProfiles(referencedBy: spaces, items: items, boosts: [])

		return WorkspaceImportPlan(
			profiles: referencedProfiles,
			spaces: spaces,
			items: items,
			boosts: [],
			activeSpaceID: spaces.first?.id
		)
	}

	private static func collectPinnedList(
		_ listNode: [String: Any],
		profileID: UUID,
		spaceID: UUID,
		parentFolderID: UUID?,
		sortOrder: inout Int,
		into output: inout [SidebarItemRecord]
	) {
		let rawTitle = (listNode["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		let children = listNode["Children"] as? [[String: Any]] ?? []
		guard !children.isEmpty else { return }

		let folderTitle: String
		if rawTitle == "com.apple.ReadingList" {
			folderTitle = "Reading List"
		} else if !rawTitle.isEmpty {
			folderTitle = rawTitle
		} else {
			folderTitle = "Untitled Folder"
		}
		let folderID = UUID()
		let folder = SidebarItemRecord(
			id: folderID,
			profileID: profileID,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			section: .pinned,
			kind: .folder,
			title: folderTitle,
			iconName: "folder",
			isCollapsed: false,
			sortOrder: sortOrder
		)

		var childItems: [SidebarItemRecord] = []
		var childSortOrder = 0
		for child in children {
			let childType = child["WebBookmarkType"] as? String
			if childType == "WebBookmarkTypeProxy" {
				continue
			} else if childType == "WebBookmarkTypeList" {
				collectPinnedList(
					child,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: folderID,
					sortOrder: &childSortOrder,
					into: &childItems
				)
			} else if childType == "WebBookmarkTypeLeaf" {
				if let leaf = makeLeafRecord(
					child,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: folderID,
					section: .pinned,
					sortOrder: childSortOrder
				) {
					childItems.append(leaf)
					childSortOrder += 1
				}
			}
		}

		guard !childItems.isEmpty else { return }
		output.append(folder)
		output.append(contentsOf: childItems)
		sortOrder += 1
	}

	private static func makeLeafRecord(
		_ node: [String: Any],
		profileID: UUID,
		spaceID: UUID?,
		parentFolderID: UUID?,
		section: SidebarSection,
		sortOrder: Int
	) -> SidebarItemRecord? {
		guard let urlString = WorkspaceImporter.normalizedURL(node["URLString"] as? String) else {
			return nil
		}
		let uriDict = node["URIDictionary"] as? [String: Any]
		let rawTitle = (uriDict?["title"] as? String)
			?? (node["Title"] as? String)
			?? urlString
		let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		let title = trimmedTitle.isEmpty ? urlString : trimmedTitle

		return SidebarItemRecord(
			profileID: profileID,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			section: section,
			kind: .tab,
			title: title,
			anchorURL: urlString,
			currentURL: nil,
			sortOrder: sortOrder
		)
	}
}
