import Foundation

enum ChromeImporter {
	private struct ChromeProfileSource {
		let dirKey: String
		let displayName: String
		let bookmarksURL: URL
	}

	static func buildPlan(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int
	) throws -> WorkspaceImportPlan {
		let input = try WorkspaceImporter.resolveInput(url)
		let sources = try discoverProfileSources(from: input.url, isDirectory: input.isDirectory)

		var spaces: [SpaceRecord] = []
		var items: [SidebarItemRecord] = []
		var nextSpaceSortOrder = baseSortOrder

		for source in sources {
			let data: Data
			do {
				data = try Data(contentsOf: source.bookmarksURL)
			} catch {
				throw WorkspaceImporterError.malformedData(
					"Unable to read Chrome bookmarks at \(source.bookmarksURL.path): \(error.localizedDescription)"
				)
			}

			let json: Any
			do {
				json = try JSONSerialization.jsonObject(with: data, options: [])
			} catch {
				throw WorkspaceImporterError.malformedData(
					"Invalid JSON in Chrome bookmarks at \(source.bookmarksURL.path): \(error.localizedDescription)"
				)
			}

			guard let root = json as? [String: Any],
			      let roots = root["roots"] as? [String: Any] else {
				throw WorkspaceImporterError.malformedData(
					"Missing roots dictionary in Chrome bookmarks at \(source.bookmarksURL.path)."
				)
			}

			let placeholderProfileID = UUID()
			let spaceName = source.displayName.caseInsensitiveCompare("Default") == .orderedSame
				? "Chrome"
				: source.displayName
			var space = SpaceRecord(
				profileID: placeholderProfileID,
				name: spaceName,
				iconName: "globe",
				theme: .default,
				sortOrder: nextSpaceSortOrder,
				activeItemID: nil,
				createdAt: Date()
			)

			var profileItems: [SidebarItemRecord] = []
			var topSortOrder = 0

			if let bookmarkBar = roots["bookmark_bar"] as? [String: Any],
			   let children = bookmarkBar["children"] as? [[String: Any]] {
				collectNodes(
					children,
					profileID: placeholderProfileID,
					spaceID: space.id,
					parentFolderID: nil,
					startSortOrder: &topSortOrder,
					into: &profileItems
				)
			}

			for (rootKey, fallbackTitle) in [("other", "Other Bookmarks"), ("synced", "Mobile Bookmarks")] {
				guard let rootNode = roots[rootKey] as? [String: Any],
				      let children = rootNode["children"] as? [[String: Any]],
				      !children.isEmpty else {
					continue
				}
				let rawTitle = (rootNode["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let folderTitle = rawTitle.isEmpty ? fallbackTitle : rawTitle
				let folderID = UUID()
				let folder = SidebarItemRecord(
					id: folderID,
					profileID: placeholderProfileID,
					spaceID: space.id,
					parentFolderID: nil,
					section: .pinned,
					kind: .folder,
					title: folderTitle,
					iconName: "folder",
					isCollapsed: false,
					sortOrder: topSortOrder,
					createdAt: parseChromeDate(rootNode["date_added"]) ?? Date()
				)
				var nestedStart = 0
				var nestedItems: [SidebarItemRecord] = []
				collectNodes(
					children,
					profileID: placeholderProfileID,
					spaceID: space.id,
					parentFolderID: folderID,
					startSortOrder: &nestedStart,
					into: &nestedItems
				)
				if !nestedItems.isEmpty {
					profileItems.append(folder)
					profileItems.append(contentsOf: nestedItems)
					topSortOrder += 1
				}
			}

			if !profileItems.isEmpty {
				let preferredEngineKey = source.dirKey.caseInsensitiveCompare("Default") == .orderedSame
					? "default"
					: source.dirKey
				let profile = resolver.resolve(
					sourceKey: "chrome:\(source.dirKey)",
					preferredEngineKey: preferredEngineKey,
					displayName: source.displayName
				)
				space.profileID = profile.id
				for index in profileItems.indices {
					profileItems[index].profileID = profile.id
				}
				spaces.append(space)
				items.append(contentsOf: profileItems)
				nextSpaceSortOrder += 1
			}
		}

		let referencedProfiles = resolver.filterCreatedProfiles(referencedBy: spaces, items: items, boosts: [])
		return WorkspaceImportPlan(
			profiles: referencedProfiles,
			spaces: spaces,
			items: items,
			boosts: [],
			activeSpaceID: spaces.first?.id
		)
	}

	private static func discoverProfileSources(from url: URL, isDirectory: Bool) throws -> [ChromeProfileSource] {
		let fm = FileManager.default
		if !isDirectory {
			return [ChromeProfileSource(dirKey: "Default", displayName: "Default", bookmarksURL: url)]
		}

		let directBookmarks = url.appendingPathComponent("Bookmarks", isDirectory: false)
		let localStateURL = url.appendingPathComponent("Local State", isDirectory: false)

		if fm.fileExists(atPath: directBookmarks.path) && !fm.fileExists(atPath: localStateURL.path) {
			let dirKey = url.lastPathComponent.isEmpty ? "Default" : url.lastPathComponent
			return [ChromeProfileSource(dirKey: dirKey, displayName: dirKey, bookmarksURL: directBookmarks)]
		}

		var sources: [ChromeProfileSource] = []
		var seenDirKeys: Set<String> = []

		if fm.fileExists(atPath: localStateURL.path) {
			let data: Data
			do {
				data = try Data(contentsOf: localStateURL)
			} catch {
				throw WorkspaceImporterError.malformedData("Unable to read Chrome Local State: \(error.localizedDescription)")
			}

			let localStateAny: Any
			do {
				localStateAny = try JSONSerialization.jsonObject(with: data, options: [])
			} catch {
				throw WorkspaceImporterError.malformedData("Invalid JSON in Chrome Local State: \(error.localizedDescription)")
			}
			guard let root = localStateAny as? [String: Any] else {
				throw WorkspaceImporterError.malformedData("Chrome Local State root must be a JSON object.")
			}

			if let profileDict = root["profile"] as? [String: Any],
			   let infoCache = profileDict["info_cache"] as? [String: [String: Any]] {
				let sortedKeys = infoCache.keys.sorted { lhs, rhs in
					if lhs == "Default" && rhs != "Default" { return true }
					if rhs == "Default" && lhs != "Default" { return false }
					return lhs.localizedStandardCompare(rhs) == .orderedAscending
				}
				for dirKey in sortedKeys {
					let bookmarksURL = url.appendingPathComponent(dirKey, isDirectory: true)
						.appendingPathComponent("Bookmarks", isDirectory: false)
					guard fm.fileExists(atPath: bookmarksURL.path) else { continue }
					let info = infoCache[dirKey]
					let rawName = (info?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
					let displayName = rawName.isEmpty ? dirKey : rawName
					seenDirKeys.insert(dirKey)
					sources.append(ChromeProfileSource(dirKey: dirKey, displayName: displayName, bookmarksURL: bookmarksURL))
				}
			}
		}

		let entries: [URL]
		do {
			entries = try fm.contentsOfDirectory(
				at: url,
				includingPropertiesForKeys: [.isDirectoryKey],
				options: [.skipsHiddenFiles]
			)
		} catch {
			throw WorkspaceImporterError.malformedData("Unable to read Chrome directory at \(url.path): \(error.localizedDescription)")
		}
		let sortedEntries = entries.sorted { lhs, rhs in
			let lName = lhs.lastPathComponent
			let rName = rhs.lastPathComponent
			if lName == "Default" && rName != "Default" { return true }
			if rName == "Default" && lName != "Default" { return false }
			return lName.localizedStandardCompare(rName) == .orderedAscending
		}
		for entry in sortedEntries {
			let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
			guard values?.isDirectory == true else { continue }
			let dirKey = entry.lastPathComponent
			guard !seenDirKeys.contains(dirKey) else { continue }
			let bookmarksURL = entry.appendingPathComponent("Bookmarks", isDirectory: false)
			if fm.fileExists(atPath: bookmarksURL.path) {
				seenDirKeys.insert(dirKey)
				sources.append(ChromeProfileSource(dirKey: dirKey, displayName: dirKey, bookmarksURL: bookmarksURL))
			}
		}

		if sources.isEmpty {
			throw WorkspaceImporterError.fileNotFound(url.appendingPathComponent("Bookmarks", isDirectory: false))
		}
		return sources
	}

	private static func collectNodes(
		_ nodes: [[String: Any]],
		profileID: UUID,
		spaceID: UUID,
		parentFolderID: UUID?,
		startSortOrder: inout Int,
		into output: inout [SidebarItemRecord]
	) {
		for node in nodes {
			let type = node["type"] as? String
			let rawName = (node["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let createdAt = parseChromeDate(node["date_added"]) ?? Date()

			if type == "folder" {
				let folderTitle = rawName.isEmpty ? "Untitled Folder" : rawName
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
					sortOrder: startSortOrder,
					createdAt: createdAt
				)
				output.append(folder)
				startSortOrder += 1

				if let children = node["children"] as? [[String: Any]] {
					var childSortOrder = 0
					collectNodes(
						children,
						profileID: profileID,
						spaceID: spaceID,
						parentFolderID: folderID,
						startSortOrder: &childSortOrder,
						into: &output
					)
				}
			} else if type == "url" {
				guard let resolvedURL = WorkspaceImporter.normalizedURL(node["url"] as? String) else {
					continue
				}
				let title = rawName.isEmpty ? resolvedURL : rawName
				let tab = SidebarItemRecord(
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: parentFolderID,
					section: .pinned,
					kind: .tab,
					title: title,
					anchorURL: resolvedURL,
					currentURL: nil,
					sortOrder: startSortOrder,
					createdAt: createdAt
				)
				output.append(tab)
				startSortOrder += 1
			}
		}
	}

	private static func parseChromeDate(_ raw: Any?) -> Date? {
		let micros: Double?
		if let str = raw as? String {
			micros = Double(str)
		} else if let num = raw as? Double {
			micros = num
		} else if let num = raw as? Int64 {
			micros = Double(num)
		} else {
			micros = nil
		}
		guard let micros, micros > 0 else { return nil }
		let unixSeconds = (micros / 1_000_000.0) - 11_644_473_600.0
		guard unixSeconds > 0 else { return nil }
		return Date(timeIntervalSince1970: unixSeconds)
	}
}
