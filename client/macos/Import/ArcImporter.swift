import Foundation

enum ArcImporter {
	private struct ProfileSpec {
		let sourceKey: String
		let engineKey: String
		let displayName: String
	}

	private struct WindowMetadata {
		let expandedItemIDs: Set<String>?
		let focusedSpaceID: String?
	}

	static func buildPlan(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int
	) throws -> WorkspaceImportPlan {
		let input = try WorkspaceImporter.resolveInput(url)
		let sidebarURL: URL
		let baseDirectory: URL

		if input.isDirectory {
			baseDirectory = input.url
			sidebarURL = baseDirectory.appendingPathComponent("StorableSidebar.json", isDirectory: false)
		} else {
			sidebarURL = input.url
			baseDirectory = sidebarURL.deletingLastPathComponent()
		}

		guard FileManager.default.fileExists(atPath: sidebarURL.path) else {
			throw WorkspaceImporterError.fileNotFound(sidebarURL)
		}

		let rootAny = try readJSON(at: sidebarURL, label: "StorableSidebar.json")
		guard let root = rootAny as? [String: Any],
		      let sidebar = root["sidebar"] as? [String: Any],
		      let containers = sidebar["containers"] as? [[String: Any]],
		      let primaryContainer = containers.first(where: { $0["spaces"] != nil || $0["items"] != nil })
				?? (containers.count > 1 ? containers[1] : nil) else {
			throw WorkspaceImporterError.malformedData("Missing sidebar container in StorableSidebar.json.")
		}

		let windowMetadata = try loadWindowMetadata(in: baseDirectory)
		let itemsByID = buildItemsIndex(from: primaryContainer["items"])

		var importedItems: [SidebarItemRecord] = []
		var importedSplitGroups: [SplitGroupRecord] = []
		var profileBySourceKey: [String: ProfileRecord] = [:]

		let topAppsPairs = alternatingPairs(
			from: primaryContainer["topAppsContainerIDs"],
			transformKey: parseProfileSpec(_:),
			transformValue: { $0 as? String }
		)
		for (profileSpec, containerID) in topAppsPairs {
			guard let containerDict = itemsByID[containerID] else { continue }
			var pendingOrder = 0
			var pendingFavorites: [SidebarItemRecord] = []
			var visited: Set<String> = [containerID]
			let placeholderProfileID = UUID()
			let childIDs = stringArray(containerDict["childrenIds"])
			collectFlattenedTabs(
				childIDs: childIDs,
				itemsByID: itemsByID,
				profileID: placeholderProfileID,
				spaceID: nil,
				section: .favorite,
				nextSortOrder: &pendingOrder,
				visited: &visited,
				into: &pendingFavorites,
				splitGroups: &importedSplitGroups
			)
			guard !pendingFavorites.isEmpty else { continue }

			let profile = resolver.resolve(
				sourceKey: profileSpec.sourceKey,
				preferredEngineKey: profileSpec.engineKey,
				displayName: profileSpec.displayName
			)
			profileBySourceKey[profileSpec.sourceKey] = profile
			for index in pendingFavorites.indices {
				pendingFavorites[index].profileID = profile.id
				pendingFavorites[index].sortOrder = resolver.allocateFavoriteSortOrder(for: profile.id)
			}
			importedItems.append(contentsOf: pendingFavorites)
		}

		let spacePairs = alternatingPairs(
			from: primaryContainer["spaces"],
			transformKey: { $0 as? String },
			transformValue: { $0 as? [String: Any] }
		)

		var importedSpaces: [SpaceRecord] = []
		var spaceIDMap: [String: UUID] = [:]
		var nextSpaceSortOrder = baseSortOrder

		for (rawKey, spaceDict) in spacePairs {
			let rawSpaceID = (spaceDict["id"] as? String) ?? rawKey
			let profileSpec = parseProfileSpec(spaceDict["profile"]) ?? ProfileSpec(
				sourceKey: "default",
				engineKey: "default",
				displayName: "Default"
			)
			let profile = resolver.resolve(
				sourceKey: profileSpec.sourceKey,
				preferredEngineKey: profileSpec.engineKey,
				displayName: profileSpec.displayName
			)
			profileBySourceKey[profileSpec.sourceKey] = profile

			let rawTitle = (spaceDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let title = rawTitle.isEmpty ? "Untitled Space" : rawTitle
			let customInfo = spaceDict["customInfo"] as? [String: Any]
			let iconName = parseIconName(from: customInfo)
			let theme = parseTheme(from: customInfo)

			let spaceRecord = SpaceRecord(
				profileID: profile.id,
				name: title,
				iconName: iconName,
				theme: theme,
				sortOrder: nextSpaceSortOrder,
				activeItemID: nil,
				createdAt: Date()
			)
			nextSpaceSortOrder += 1
			importedSpaces.append(spaceRecord)
			spaceIDMap[rawSpaceID] = spaceRecord.id
			spaceIDMap[rawKey] = spaceRecord.id

			let (pinnedContainerID, unpinnedContainerID) = resolveSpaceContainers(spaceDict)

			if let pinnedContainerID, let containerDict = itemsByID[pinnedContainerID] {
				var visited: Set<String> = [pinnedContainerID]
				var nextPinnedOrder = 0
				let childIDs = stringArray(containerDict["childrenIds"])
				collectPinnedTree(
					childIDs: childIDs,
					itemsByID: itemsByID,
					profileID: profile.id,
					spaceID: spaceRecord.id,
					parentFolderID: nil,
					expandedItemIDs: windowMetadata.expandedItemIDs,
					sortOrder: &nextPinnedOrder,
					visited: &visited,
					into: &importedItems,
					splitGroups: &importedSplitGroups
				)
			}

			if let unpinnedContainerID, let containerDict = itemsByID[unpinnedContainerID] {
				var visited: Set<String> = [unpinnedContainerID]
				var nextOrder = 0
				let childIDs = stringArray(containerDict["childrenIds"])
				collectFlattenedTabs(
					childIDs: childIDs,
					itemsByID: itemsByID,
					profileID: profile.id,
					spaceID: spaceRecord.id,
					section: .today,
					nextSortOrder: &nextOrder,
					visited: &visited,
					into: &importedItems,
					splitGroups: &importedSplitGroups
				)
			}
		}

		let boosts = try loadBoosts(
			in: baseDirectory,
			defaultProfileID: profileBySourceKey["default"]?.id ?? resolver.createdProfiles.first?.id,
			profileBySourceKey: profileBySourceKey
		)

		let activeSpaceID = windowMetadata.focusedSpaceID.flatMap { spaceIDMap[$0] } ?? importedSpaces.first?.id
		let referencedProfiles = resolver.filterCreatedProfiles(
			referencedBy: importedSpaces,
			items: importedItems,
			boosts: boosts
		)

		return WorkspaceImportPlan(
			profiles: referencedProfiles,
			spaces: importedSpaces,
			items: importedItems,
			splitGroups: importedSplitGroups,
			boosts: boosts,
			activeSpaceID: activeSpaceID
		)
	}

	// MARK: - Alternating Arrays & Items

	static func alternatingPairs<Key, Value>(
		from raw: Any?,
		transformKey: (Any) -> Key?,
		transformValue: (Any) -> Value?
	) -> [(Key, Value)] {
		guard let array = raw as? [Any], array.count >= 2 else { return [] }
		var result: [(Key, Value)] = []
		result.reserveCapacity(array.count / 2)
		for index in stride(from: 0, to: array.count - 1, by: 2) {
			guard let key = transformKey(array[index]),
			      let value = transformValue(array[index + 1]) else {
				continue
			}
			result.append((key, value))
		}
		return result
	}

	private static func buildItemsIndex(from raw: Any?) -> [String: [String: Any]] {
		let pairs = alternatingPairs(
			from: raw,
			transformKey: { $0 as? String },
			transformValue: { $0 as? [String: Any] }
		)
		var index: [String: [String: Any]] = [:]
		index.reserveCapacity(pairs.count)
		for (key, value) in pairs {
			let itemID = (value["id"] as? String) ?? key
			index[itemID] = value
		}
		return index
	}

	private static func stringArray(_ raw: Any?) -> [String] {
		(raw as? [Any])?.compactMap { $0 as? String } ?? []
	}

	// MARK: - Profiles, Containers, and Windows

	private static func parseProfileSpec(_ raw: Any?) -> ProfileSpec? {
		guard let dict = raw as? [String: Any] else { return nil }
		if let isDefault = dict["default"] as? Bool, isDefault {
			return ProfileSpec(sourceKey: "default", engineKey: "default", displayName: "Default")
		}
		if let custom = dict["custom"] as? [String: Any],
		   let inner = custom["_0"] as? [String: Any],
		   let basename = (inner["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !basename.isEmpty {
			return ProfileSpec(
				sourceKey: "custom:\(basename)",
				engineKey: basename,
				displayName: basename
			)
		}
		return nil
	}

	private static func resolveSpaceContainers(_ spaceDict: [String: Any]) -> (pinned: String?, unpinned: String?) {
		var pinnedID: String?
		var unpinnedID: String?

		let containerPairs = alternatingPairs(
			from: spaceDict["containerIDs"],
			transformKey: { $0 as? String },
			transformValue: { $0 as? String }
		)
		for (kind, id) in containerPairs {
			if kind == "pinned" && pinnedID == nil {
				pinnedID = id
			} else if kind == "unpinned" && unpinnedID == nil {
				unpinnedID = id
			}
		}

		if pinnedID == nil || unpinnedID == nil {
			let newPairs = alternatingPairs(
				from: spaceDict["newContainerIDs"],
				transformKey: { $0 as? [String: Any] },
				transformValue: { $0 as? String }
			)
			for (kindDict, id) in newPairs {
				if kindDict["pinned"] != nil && pinnedID == nil {
					pinnedID = id
				} else if kindDict["unpinned"] != nil && unpinnedID == nil {
					unpinnedID = id
				}
			}
		}

		return (pinnedID, unpinnedID)
	}

	private static func loadWindowMetadata(in directory: URL) throws -> WindowMetadata {
		let windowsURL = directory.appendingPathComponent("StorableWindows.json", isDirectory: false)
		guard FileManager.default.fileExists(atPath: windowsURL.path) else {
			return WindowMetadata(expandedItemIDs: nil, focusedSpaceID: nil)
		}
		guard let root = try readJSON(at: windowsURL, label: "StorableWindows.json") as? [String: Any] else {
			throw WorkspaceImporterError.malformedData("StorableWindows.json root must be a JSON object.")
		}

		var expandedIDs: Set<String> = []
		var hasExpandedField = false
		var focusedSpaceID = root["lastFocusedSpaceID"] as? String

		if let windows = root["windows"] as? [[String: Any]] {
			for window in windows {
				if focusedSpaceID == nil, let focused = window["focusedSpaceID"] as? String {
					focusedSpaceID = focused
				}
				if let rawExpanded = window["expandedItems"] as? [Any] {
					hasExpandedField = true
					let pairs = alternatingPairs(
						from: rawExpanded,
						transformKey: { $0 as? String },
						transformValue: { $0 }
					)
					if !pairs.isEmpty {
						for (id, _) in pairs {
							expandedIDs.insert(id)
						}
					} else {
						for entry in rawExpanded {
							if let id = entry as? String {
								expandedIDs.insert(id)
							}
						}
					}
				}
			}
		}

		return WindowMetadata(
			expandedItemIDs: hasExpandedField ? expandedIDs : nil,
			focusedSpaceID: focusedSpaceID
		)
	}

	// MARK: - Item & Folder Tree Mapping

	private static func collectPinnedTree(
		childIDs: [String],
		itemsByID: [String: [String: Any]],
		profileID: UUID,
		spaceID: UUID,
		parentFolderID: UUID?,
		expandedItemIDs: Set<String>?,
		sortOrder: inout Int,
		visited: inout Set<String>,
		into output: inout [SidebarItemRecord],
		splitGroups: inout [SplitGroupRecord]
	) {
		for childID in childIDs {
			guard visited.insert(childID).inserted,
			      let itemDict = itemsByID[childID] else {
				continue
			}

			let dataDict = itemDict["data"] as? [String: Any] ?? [:]
			let createdAt = (itemDict["createdAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date()
			let isUnread = (itemDict["isUnread"] as? Bool) ?? false
			let rawTitle = (itemDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

			if let tabDict = dataDict["tab"] as? [String: Any] {
				if let tab = makeTabRecord(
					tabDict: tabDict,
					rawTitle: rawTitle,
					isUnread: isUnread,
					createdAt: createdAt,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: parentFolderID,
					section: .pinned,
					sortOrder: sortOrder
				) {
					output.append(tab)
					sortOrder += 1
				}
			} else if dataDict["list"] != nil {
				let folderTitle: String
				if let rawTitle, !rawTitle.isEmpty {
					folderTitle = rawTitle
				} else {
					folderTitle = "Untitled Folder"
				}
				let isCollapsed = expandedItemIDs.map { !$0.contains(childID) } ?? false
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
					isCollapsed: isCollapsed,
					isUnread: isUnread,
					sortOrder: sortOrder,
					createdAt: createdAt
				)
				output.append(folder)
				sortOrder += 1

				var folderChildOrder = 0
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectPinnedTree(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: folderID,
					expandedItemIDs: expandedItemIDs,
					sortOrder: &folderChildOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups
				)
			} else if let splitDict = dataDict["splitView"] as? [String: Any] {
				let splitChildIDs = resolveSplitViewChildIDs(itemDict: itemDict, splitDict: splitDict)
				var splitTabs: [SidebarItemRecord] = []
				for splitChildID in splitChildIDs {
					guard visited.insert(splitChildID).inserted,
					      let childDict = itemsByID[splitChildID],
					      let childData = childDict["data"] as? [String: Any],
					      let childTab = childData["tab"] as? [String: Any] else {
						continue
					}
					let childCreatedAt = (childDict["createdAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) } ?? createdAt
					let childUnread = (childDict["isUnread"] as? Bool) ?? false
					let childRawTitle = (childDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
					if let tab = makeTabRecord(
						tabDict: childTab,
						rawTitle: childRawTitle,
						isUnread: childUnread,
						createdAt: childCreatedAt,
						profileID: profileID,
						spaceID: spaceID,
						parentFolderID: parentFolderID,
						section: .pinned,
						sortOrder: sortOrder
					) {
						splitTabs.append(tab)
						sortOrder += 1
					}
				}
				let groupedCount = min(splitTabs.count, SplitGroupRecord.maxPaneCount)
				if groupedCount >= 2 {
					let ratios = parseSplitRatios(from: splitDict, count: groupedCount)
					let group = SplitGroupRecord(
						profileID: profileID,
						spaceID: spaceID,
						ratios: ratios,
						createdAt: createdAt
					)
					splitGroups.append(group)
					for idx in 0..<groupedCount {
						splitTabs[idx].splitGroupID = group.id
						splitTabs[idx].splitOrder = idx
					}
				}
				output.append(contentsOf: splitTabs)
			} else if dataDict["itemContainer"] != nil {
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectPinnedTree(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: parentFolderID,
					expandedItemIDs: expandedItemIDs,
					sortOrder: &sortOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups
				)
			}
		}
	}

	private static func collectFlattenedTabs(
		childIDs: [String],
		itemsByID: [String: [String: Any]],
		profileID: UUID,
		spaceID: UUID?,
		section: SidebarSection,
		nextSortOrder: inout Int,
		visited: inout Set<String>,
		into output: inout [SidebarItemRecord],
		splitGroups: inout [SplitGroupRecord]
	) {
		for childID in childIDs {
			guard visited.insert(childID).inserted,
			      let itemDict = itemsByID[childID] else {
				continue
			}

			let dataDict = itemDict["data"] as? [String: Any] ?? [:]
			let createdAt = (itemDict["createdAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date()
			let isUnread = (itemDict["isUnread"] as? Bool) ?? false
			let rawTitle = (itemDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

			if let tabDict = dataDict["tab"] as? [String: Any] {
				if let tab = makeTabRecord(
					tabDict: tabDict,
					rawTitle: rawTitle,
					isUnread: isUnread,
					createdAt: createdAt,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: nil,
					section: section,
					sortOrder: nextSortOrder
				) {
					output.append(tab)
					nextSortOrder += 1
				}
			} else if let splitDict = dataDict["splitView"] as? [String: Any] {
				let splitChildIDs = resolveSplitViewChildIDs(itemDict: itemDict, splitDict: splitDict)
				var splitTabs: [SidebarItemRecord] = []
				collectFlattenedTabs(
					childIDs: splitChildIDs,
					itemsByID: itemsByID,
					profileID: profileID,
					spaceID: spaceID,
					section: section,
					nextSortOrder: &nextSortOrder,
					visited: &visited,
					into: &splitTabs,
					splitGroups: &splitGroups
				)
				if section != .favorite {
					let groupedCount = min(splitTabs.count, SplitGroupRecord.maxPaneCount)
					if groupedCount >= 2 {
						let ratios = parseSplitRatios(from: splitDict, count: groupedCount)
						let group = SplitGroupRecord(
							profileID: profileID,
							spaceID: spaceID,
							ratios: ratios,
							createdAt: createdAt
						)
						splitGroups.append(group)
						for idx in 0..<groupedCount {
							splitTabs[idx].splitGroupID = group.id
							splitTabs[idx].splitOrder = idx
						}
					}
				}
				output.append(contentsOf: splitTabs)
			} else if dataDict["list"] != nil || dataDict["itemContainer"] != nil {
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectFlattenedTabs(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					profileID: profileID,
					spaceID: spaceID,
					section: section,
					nextSortOrder: &nextSortOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups
				)
			}
		}
	}

	private static func parseSplitRatios(from splitDict: [String: Any], count: Int) -> [Double] {
		let candidateArrays: [[Double]] = [
			(splitDict["ratios"] as? [Any])?.compactMap { $0 as? Double } ?? [],
			(splitDict["paneRatios"] as? [Any])?.compactMap { $0 as? Double } ?? [],
			(splitDict["fractions"] as? [Any])?.compactMap { $0 as? Double } ?? []
		]
		for raw in candidateArrays where raw.count == count {
			return SplitGroupRecord.normalizedRatios(raw, count: count)
		}
		return SplitGroupRecord.equalRatios(count: count)
	}

	private static func resolveSplitViewChildIDs(itemDict: [String: Any], splitDict: [String: Any]) -> [String] {
		var ids = stringArray(itemDict["childrenIds"])
		if ids.isEmpty {
			ids = stringArray(splitDict["tabIDs"])
		}
		if ids.isEmpty {
			ids = stringArray(splitDict["childrenIds"])
		}
		if ids.isEmpty, let nestedItems = splitDict["items"] as? [[String: Any]] {
			ids = nestedItems.compactMap { $0["id"] as? String }
		}
		return ids
	}

	private static func makeTabRecord(
		tabDict: [String: Any],
		rawTitle: String?,
		isUnread: Bool,
		createdAt: Date,
		profileID: UUID,
		spaceID: UUID?,
		parentFolderID: UUID?,
		section: SidebarSection,
		sortOrder: Int
	) -> SidebarItemRecord? {
		let savedURL = WorkspaceImporter.normalizedURL(tabDict["savedURL"] as? String)
		let savedTitle = (tabDict["savedTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
		let customTitle = (rawTitle?.isEmpty == false) ? rawTitle : nil
		let lastActiveAt = (tabDict["timeLastActiveAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) }

		let resolvedTitle: String
		if let savedTitle, !savedTitle.isEmpty {
			resolvedTitle = savedTitle
		} else if let customTitle {
			resolvedTitle = customTitle
		} else if let savedURL {
			resolvedTitle = savedURL
		} else {
			return nil
		}

		let anchorURL: String? = (section == .favorite || section == .pinned) ? savedURL : nil
		let currentURL: String? = (section == .today) ? savedURL : nil

		return SidebarItemRecord(
			profileID: profileID,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			section: section,
			kind: .tab,
			title: resolvedTitle,
			customTitle: customTitle,
			anchorURL: anchorURL,
			currentURL: currentURL,
			isUnread: isUnread,
			sortOrder: sortOrder,
			createdAt: createdAt,
			lastActiveAt: lastActiveAt
		)
	}

	// MARK: - Icons & Window Themes

	private static func parseIconName(from customInfo: [String: Any]?) -> String {
		guard let iconType = customInfo?["iconType"] as? [String: Any] else {
			return "sparkles"
		}
		if let emoji = iconType["emoji_v2"] as? String, !emoji.isEmpty {
			return emoji
		}
		if let rawIcon = iconType["icon"] as? String, !rawIcon.isEmpty {
			return mapArcIconName(rawIcon)
		}
		return "sparkles"
	}

	private static func mapArcIconName(_ raw: String) -> String {
		switch raw {
		case "planet": return "globe"
		case "musicalNote": return "music.note"
		case "terminal": return "terminal"
		case "copy": return "doc.on.doc"
		case "sparkles": return "sparkles"
		case "star": return "star"
		case "flame": return "flame"
		case "leaf": return "leaf"
		case "book": return "book"
		case "briefcase": return "briefcase"
		case "bolt": return "bolt"
		case "gamecontroller": return "gamecontroller"
		case "graduationcap": return "graduationcap"
		case "heart": return "heart"
		case "cloud": return "cloud"
		case "moon": return "moon"
		case "sun": return "sun.max"
		default: return "sparkles"
		}
	}

	private static func parseTheme(from customInfo: [String: Any]?) -> SpaceTheme {
		guard let windowTheme = customInfo?["windowTheme"] as? [String: Any] else {
			return .default
		}

		if let background = windowTheme["background"] as? [String: Any],
		   let single = background["single"] as? [String: Any],
		   let singleConfig = single["_0"] as? [String: Any] {
			let isVibrant = (singleConfig["isVibrant"] as? Bool) ?? true
			let appearance = singleConfig["contentOverBackgroundAppearance"] as? String

			if let styleDict = singleConfig["style"] as? [String: Any],
			   let colorWrapper = styleDict["color"] as? [String: Any],
			   let colorChoice = colorWrapper["_0"] as? [String: Any] {
				if let blendedGradient = colorChoice["blendedGradient"] as? [String: Any],
				   let gradientConfig = blendedGradient["_0"] as? [String: Any] {
					let baseColors = (gradientConfig["baseColors"] as? [[String: Any]] ?? [])
						.compactMap(parseRGBA(_:))
					let modifiers = gradientConfig["modifiers"] as? [String: Any]
					let intensity = (modifiers?["intensityFactor"] as? Double) ?? 0.7
					let noise = (modifiers?["noiseFactor"] as? Double) ?? 0.04
					if !baseColors.isEmpty {
						return SpaceTheme(
							style: .gradient,
							colors: baseColors,
							intensityFactor: intensity,
							noiseFactor: noise,
							isVibrant: isVibrant,
							appearance: appearance
						)
					}
				}

				if let blendedSingle = colorChoice["blendedSingleColor"] as? [String: Any],
				   let singleColorConfig = blendedSingle["_0"] as? [String: Any],
				   let color = parseRGBA(singleColorConfig["color"] as? [String: Any]) {
					let modifiers = singleColorConfig["modifiers"] as? [String: Any]
					let intensity = (modifiers?["intensityFactor"] as? Double) ?? 0.7
					let noise = (modifiers?["noiseFactor"] as? Double) ?? 0.04
					return SpaceTheme(
						style: .solid,
						colors: [color],
						intensityFactor: intensity,
						noiseFactor: noise,
						isVibrant: isVibrant,
						appearance: appearance
					)
				}
			}
		}

		if let palette = windowTheme["primaryColorPalette"] as? [String: Any],
		   let fallbackColor = parseRGBA(palette["midTone"] as? [String: Any])
			?? parseRGBA(palette["shaded"] as? [String: Any])
			?? parseRGBA(palette["tintedLight"] as? [String: Any]) {
			return SpaceTheme(
				style: .solid,
				colors: [fallbackColor],
				intensityFactor: 0.7,
				noiseFactor: 0.04,
				isVibrant: true,
				appearance: nil
			)
		}

		return .default
	}

	private static func parseRGBA(_ dict: [String: Any]?) -> ThemeColorRGBA? {
		guard let dict,
		      let red = dict["red"] as? Double,
		      let green = dict["green"] as? Double,
		      let blue = dict["blue"] as? Double else {
			return nil
		}
		let alpha = (dict["alpha"] as? Double) ?? 1.0
		return ThemeColorRGBA(
			red: min(1.0, max(0.0, red)),
			green: min(1.0, max(0.0, green)),
			blue: min(1.0, max(0.0, blue)),
			alpha: min(1.0, max(0.0, alpha))
		)
	}

	// MARK: - Optional Boosts & JSON Reader

	private static func readJSON(at url: URL, label: String) throws -> Any {
		let data: Data
		do {
			data = try Data(contentsOf: url)
		} catch {
			throw WorkspaceImporterError.malformedData("Unable to read \(label): \(error.localizedDescription)")
		}
		do {
			return try JSONSerialization.jsonObject(with: data, options: [])
		} catch {
			throw WorkspaceImporterError.malformedData("Invalid JSON in \(label): \(error.localizedDescription)")
		}
	}

	private static func loadBoosts(
		in directory: URL,
		defaultProfileID: UUID?,
		profileBySourceKey: [String: ProfileRecord]
	) throws -> [ImportedBoostRecord] {
		var result: [ImportedBoostRecord] = []
		let fm = FileManager.default

		let storableBoostsURL = directory.appendingPathComponent("StorableBoosts.json", isDirectory: false)
		if fm.fileExists(atPath: storableBoostsURL.path) {
			let json = try readJSON(at: storableBoostsURL, label: "StorableBoosts.json")
			try result.append(contentsOf: parseBoostJSON(
				json,
				baseDir: directory,
				defaultProfileID: defaultProfileID,
				profileBySourceKey: profileBySourceKey
			))
		}

		for dirName in ["Boosts", "CustomStyles"] {
			let boostsDir = directory.appendingPathComponent(dirName, isDirectory: true)
			var isDir: ObjCBool = false
			guard fm.fileExists(atPath: boostsDir.path, isDirectory: &isDir), isDir.boolValue else {
				continue
			}

			let entries: [URL]
			do {
				entries = try fm.contentsOfDirectory(
					at: boostsDir,
					includingPropertiesForKeys: [.isDirectoryKey],
					options: [.skipsHiddenFiles]
				)
			} catch {
				throw WorkspaceImporterError.malformedData("Unable to read \(dirName) directory: \(error.localizedDescription)")
			}

			for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
				let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
				if values?.isDirectory == true {
					if let boost = try parseBoostDirectory(entry, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey) {
						result.append(boost)
					}
				} else if entry.pathExtension.lowercased() == "json" {
					let json = try readJSON(at: entry, label: entry.lastPathComponent)
					try result.append(contentsOf: parseBoostJSON(
						json,
						baseDir: boostsDir,
						defaultProfileID: defaultProfileID,
						profileBySourceKey: profileBySourceKey
					))
				}
			}
		}

		return result
	}

	private static func parseBoostJSON(
		_ json: Any,
		baseDir: URL,
		defaultProfileID: UUID?,
		profileBySourceKey: [String: ProfileRecord]
	) throws -> [ImportedBoostRecord] {
		if let array = json as? [[String: Any]] {
			return try array.compactMap {
				try parseSingleBoostDict($0, baseDir: baseDir, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey)
			}
		}
		if let dict = json as? [String: Any] {
			if let nested = dict["boosts"] as? [[String: Any]] {
				return try nested.compactMap {
					try parseSingleBoostDict($0, baseDir: baseDir, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey)
				}
			}
			if let nested = dict["items"] as? [[String: Any]] {
				return try nested.compactMap {
					try parseSingleBoostDict($0, baseDir: baseDir, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey)
				}
			}
			if let single = try parseSingleBoostDict(dict, baseDir: baseDir, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey) {
				return [single]
			}
		}
		return []
	}

	private static func parseBoostDirectory(
		_ dir: URL,
		defaultProfileID: UUID?,
		profileBySourceKey: [String: ProfileRecord]
	) throws -> ImportedBoostRecord? {
		let fm = FileManager.default
		var manifestDict: [String: Any] = [:]
		for manifestName in ["manifest.json", "boost.json", "info.json"] {
			let candidate = dir.appendingPathComponent(manifestName, isDirectory: false)
			if fm.fileExists(atPath: candidate.path) {
				guard let parsed = try readJSON(at: candidate, label: manifestName) as? [String: Any] else {
					throw WorkspaceImporterError.malformedData("\(manifestName) must be a JSON object.")
				}
				manifestDict = parsed
				break
			}
		}

		if var boost = try parseSingleBoostDict(manifestDict, baseDir: dir, defaultProfileID: defaultProfileID, profileBySourceKey: profileBySourceKey) {
			if boost.css == nil {
				boost.css = try readOptionalText(in: dir, names: ["styles.css", "style.css", "boost.css"])
			}
			if boost.js == nil {
				boost.js = try readOptionalText(in: dir, names: ["script.js", "content.js", "boost.js"])
			}
			if boost.css != nil || boost.js != nil {
				return boost
			}
		}
		return nil
	}

	private static func parseSingleBoostDict(
		_ dict: [String: Any],
		baseDir: URL,
		defaultProfileID: UUID?,
		profileBySourceKey: [String: ProfileRecord]
	) throws -> ImportedBoostRecord? {
		let hostPattern: String? =
			(dict["hostPattern"] as? String)
			?? (dict["host"] as? String)
			?? (dict["urlPattern"] as? String)
			?? (dict["match"] as? String)
			?? (dict["hosts"] as? [String])?.first
			?? (dict["matches"] as? [String])?.first
			?? (dict["domains"] as? [String])?.first

		guard let resolvedHost = hostPattern?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !resolvedHost.isEmpty else {
			return nil
		}

		let rawName = (dict["name"] as? String) ?? (dict["title"] as? String) ?? resolvedHost
		let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? resolvedHost : rawName.trimmingCharacters(in: .whitespacesAndNewlines)

		var css = (dict["css"] as? String) ?? (dict["style"] as? String)
		if css == nil, let cssPath = dict["cssPath"] as? String {
			let cssURL = baseDir.appendingPathComponent(cssPath)
			do {
				css = try String(contentsOf: cssURL, encoding: .utf8)
			} catch {
				throw WorkspaceImporterError.malformedData("Unable to read boost CSS at \(cssURL.path): \(error.localizedDescription)")
			}
		}

		var js = (dict["js"] as? String) ?? (dict["script"] as? String)
		if js == nil, let jsPath = dict["jsPath"] as? String {
			let jsURL = baseDir.appendingPathComponent(jsPath)
			do {
				js = try String(contentsOf: jsURL, encoding: .utf8)
			} catch {
				throw WorkspaceImporterError.malformedData("Unable to read boost JS at \(jsURL.path): \(error.localizedDescription)")
			}
		}

		let isEnabled = (dict["isEnabled"] as? Bool) ?? (dict["enabled"] as? Bool) ?? true

		let resolvedProfileID: UUID?
		if let profileKey = dict["profileKey"] as? String {
			resolvedProfileID = profileBySourceKey[profileKey]?.id
				?? profileBySourceKey["custom:\(profileKey)"]?.id
				?? defaultProfileID
		} else {
			resolvedProfileID = defaultProfileID
		}

		return ImportedBoostRecord(
			profileID: resolvedProfileID,
			hostPattern: resolvedHost,
			name: name,
			css: css,
			js: js,
			isEnabled: isEnabled
		)
	}

	private static func readOptionalText(in dir: URL, names: [String]) throws -> String? {
		let fm = FileManager.default
		for name in names {
			let fileURL = dir.appendingPathComponent(name, isDirectory: false)
			if fm.fileExists(atPath: fileURL.path) {
				do {
					return try String(contentsOf: fileURL, encoding: .utf8)
				} catch {
					throw WorkspaceImporterError.malformedData("Unable to read boost file \(name): \(error.localizedDescription)")
				}
			}
		}
		return nil
	}
}
