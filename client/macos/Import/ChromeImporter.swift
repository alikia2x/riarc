import Foundation

enum ChromeImporter {
	private struct ChromeProfileSource {
		let dirKey: String
		let displayName: String
		let bookmarksURL: URL
	}

	// MARK: - Legacy Plan API (Preserved for Existing Callers & Tests)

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
			let parsed = try parseBookmarksFile(
				bookmarksURL: source.bookmarksURL,
				spaceName: source.displayName.caseInsensitiveCompare("Default") == .orderedSame ? "Chrome" : source.displayName,
				sortOrder: nextSpaceSortOrder,
				sourceBrowser: ImportBrowserKind.chrome.rawValue,
				sourceProfile: source.dirKey,
				recordProvenance: false
			)
			if !parsed.items.isEmpty {
				let preferredEngineKey = source.dirKey.caseInsensitiveCompare("Default") == .orderedSame
					? "default"
					: source.dirKey
				let profile = resolver.resolve(
					sourceKey: "chrome:\(source.dirKey)",
					preferredEngineKey: preferredEngineKey,
					displayName: source.displayName
				)
				var space = parsed.space
				space.profileID = profile.id
				var profileItems = parsed.items
				for index in profileItems.indices {
					profileItems[index].profileID = profile.id
				}
				spaces.append(space)
				items.append(contentsOf: profileItems)
				nextSpaceSortOrder += 1
			}
		}

		let referencedProfiles = resolver.filterCreatedProfiles(referencedBy: spaces, items: items)
		return WorkspaceImportPlan(
			profiles: referencedProfiles,
			spaces: spaces,
			items: items,
			activeSpaceID: spaces.first?.id
		)
	}

	// MARK: - Full Multi-Browser Chromium-Family Import Bundle API

	static func buildBundle(
		browser: ImportBrowserKind,
		profiles selectedProfiles: [DiscoveredBrowserProfile],
		selectedCategories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		keyCache: ChromiumKeyCache? = nil,
		allowKeychain: Bool = false,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		var bundle = ImportBundle()
		var nextSpaceSortOrder = baseSortOrder
		let wantBookmarks = selectedCategories.contains(.pinnedTabs)
			|| selectedCategories.contains(.folders)
			|| selectedCategories.contains(.spacesAndTabs)
		let wantSDKCategories = selectedCategories.contains(where: { $0.isSDKCategory })

		for sourceProfile in selectedProfiles {
			try cancellation?.throwIfCancelled()
			let preferredEngineKey = sourceProfile.isDefault ? "default" : sourceProfile.directoryBasename
			let targetProfile = resolver.resolve(
				sourceKey: "\(browser.rawValue):\(sourceProfile.sourceKey)",
				preferredEngineKey: preferredEngineKey,
				displayName: sourceProfile.displayName
			)

			let bookmarksURL = sourceProfile.profileDirectoryURL.appendingPathComponent("Bookmarks", isDirectory: false)
			if wantBookmarks && FileManager.default.fileExists(atPath: bookmarksURL.path) {
				let spaceName = sourceProfile.isDefault ? browser.displayName : sourceProfile.displayName
				let parsed = try parseBookmarksFile(
					bookmarksURL: bookmarksURL,
					spaceName: spaceName,
					sortOrder: nextSpaceSortOrder,
					sourceBrowser: browser.rawValue,
					sourceProfile: sourceProfile.sourceKey,
					recordProvenance: true
				)
				let filtered = BookmarkCategoryFilter.filter(
					items: parsed.items,
					provenance: parsed.provenance,
					selectedCategories: selectedCategories
				)
				if !filtered.items.isEmpty {
					var space = parsed.space
					space.profileID = targetProfile.id
					var profileItems = filtered.items
					for index in profileItems.indices {
						profileItems[index].profileID = targetProfile.id
					}
					let prov = filtered.provenance.map { p in
						ImportProvenanceRecord(
							id: p.id,
							sourceBrowser: p.sourceBrowser,
							sourceProfile: p.sourceProfile,
							sourceItemID: p.sourceItemID,
							normalizedURL: p.normalizedURL,
							entityKind: p.entityKind,
							targetID: p.targetID,
							profileID: targetProfile.id,
							importedAt: p.importedAt
						)
					}
					bundle.spaces.append(space)
					bundle.items.append(contentsOf: profileItems)
					bundle.provenance.append(contentsOf: prov)
					bundle.provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: browser.rawValue,
							sourceProfile: sourceProfile.sourceKey,
							sourceItemID: "space:\(sourceProfile.sourceKey)",
							normalizedURL: nil,
							entityKind: .space,
							targetID: space.id.uuidString,
							profileID: targetProfile.id
						)
					)
					if bundle.activeSpaceID == nil {
						bundle.activeSpaceID = space.id
					}
					nextSpaceSortOrder += 1
				}
			}

			if wantSDKCategories {
				let payload = try ArcImporter.readChromiumSDKPayload(
					for: sourceProfile,
					targetProfileID: targetProfile.id,
					browser: browser,
					selectedCategories: selectedCategories,
					keyCache: keyCache,
					allowKeychain: allowKeychain,
					cancellation: cancellation
				)
				bundle.profilePayloads.append(payload)
			}
		}

		bundle.profiles = resolver.filterCreatedProfiles(
			referencedBy: bundle.spaces,
			items: bundle.items,
			archives: bundle.archives,
			profilePayloads: bundle.profilePayloads
		)
		return bundle
	}

	// MARK: - Bookmarks Parsing

	private static func parseBookmarksFile(
		bookmarksURL: URL,
		spaceName: String,
		sortOrder: Int,
		sourceBrowser: String,
		sourceProfile: String,
		recordProvenance: Bool
	) throws -> (space: SpaceRecord, items: [SidebarItemRecord], provenance: [ImportProvenanceRecord]) {
		let data: Data
		do {
			data = try Data(contentsOf: bookmarksURL)
		} catch {
			throw WorkspaceImporterError.malformedData(
				"Unable to read Chrome bookmarks at \(bookmarksURL.path): \(error.localizedDescription)"
			)
		}

		let json: Any
		do {
			json = try JSONSerialization.jsonObject(with: data, options: [])
		} catch {
			throw WorkspaceImporterError.malformedData(
				"Invalid JSON in Chrome bookmarks at \(bookmarksURL.path): \(error.localizedDescription)"
			)
		}

		guard let root = json as? [String: Any],
		      let roots = root["roots"] as? [String: Any] else {
			throw WorkspaceImporterError.malformedData(
				"Missing roots dictionary in Chrome bookmarks at \(bookmarksURL.path)."
			)
		}

		let placeholderProfileID = UUID()
		let space = SpaceRecord(
			profileID: placeholderProfileID,
			name: spaceName,
			iconName: "globe",
			theme: .default,
			sortOrder: sortOrder,
			activeItemID: nil,
			createdAt: Date()
		)

		var profileItems: [SidebarItemRecord] = []
		var provenance: [ImportProvenanceRecord] = []
		var topSortOrder = 0

		if let bookmarkBar = roots["bookmark_bar"] as? [String: Any],
		   let children = bookmarkBar["children"] as? [[String: Any]] {
			collectNodes(
				children,
				profileID: placeholderProfileID,
				spaceID: space.id,
				parentFolderID: nil,
				sourceBrowser: sourceBrowser,
				sourceProfile: sourceProfile,
				recordProvenance: recordProvenance,
				startSortOrder: &topSortOrder,
				into: &profileItems,
				provenance: &provenance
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
				createdAt: ImportTimeConverter.dateFromWebKitRaw(rootNode["date_added"]) ?? Date()
			)
			var nestedStart = 0
			var nestedItems: [SidebarItemRecord] = []
			var nestedProv: [ImportProvenanceRecord] = []
			collectNodes(
				children,
				profileID: placeholderProfileID,
				spaceID: space.id,
				parentFolderID: folderID,
				sourceBrowser: sourceBrowser,
				sourceProfile: sourceProfile,
				recordProvenance: recordProvenance,
				startSortOrder: &nestedStart,
				into: &nestedItems,
				provenance: &nestedProv
			)
			if !nestedItems.isEmpty {
				profileItems.append(folder)
				profileItems.append(contentsOf: nestedItems)
				if recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: sourceBrowser,
							sourceProfile: sourceProfile,
							sourceItemID: (rootNode["guid"] as? String) ?? (rootNode["id"] as? String) ?? "root:\(rootKey)",
							normalizedURL: nil,
							entityKind: .folder,
							targetID: folderID.uuidString,
							profileID: placeholderProfileID
						)
					)
					provenance.append(contentsOf: nestedProv)
				}
				topSortOrder += 1
			}
		}

		return (space, profileItems, provenance)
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
		sourceBrowser: String,
		sourceProfile: String,
		recordProvenance: Bool,
		startSortOrder: inout Int,
		into output: inout [SidebarItemRecord],
		provenance: inout [ImportProvenanceRecord]
	) {
		for node in nodes {
			let type = node["type"] as? String
			let rawName = (node["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let createdAt = ImportTimeConverter.dateFromWebKitRaw(node["date_added"]) ?? Date()
			let sourceItemID = (node["guid"] as? String) ?? (node["id"] as? String)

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
				if recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: sourceBrowser,
							sourceProfile: sourceProfile,
							sourceItemID: sourceItemID,
							normalizedURL: nil,
							entityKind: .folder,
							targetID: folderID.uuidString,
							profileID: profileID
						)
					)
				}
				startSortOrder += 1

				if let children = node["children"] as? [[String: Any]] {
					var childSortOrder = 0
					collectNodes(
						children,
						profileID: profileID,
						spaceID: spaceID,
						parentFolderID: folderID,
						sourceBrowser: sourceBrowser,
						sourceProfile: sourceProfile,
						recordProvenance: recordProvenance,
						startSortOrder: &childSortOrder,
						into: &output,
						provenance: &provenance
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
				if recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: sourceBrowser,
							sourceProfile: sourceProfile,
							sourceItemID: sourceItemID,
							normalizedURL: ImportURLNormalizer.canonicalKey(resolvedURL),
							entityKind: .pinnedTab,
							targetID: tab.id.uuidString,
							profileID: profileID
						)
					)
				}
				startSortOrder += 1
			}
		}
	}
}
