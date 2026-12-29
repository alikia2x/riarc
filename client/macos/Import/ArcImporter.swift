import Foundation

enum ArcImporter {
	private struct ProfileSpec {
		let sourceKey: String
		let engineKey: String
		let displayName: String
		let directoryBasename: String
	}

	private struct WindowMetadata {
		let expandedItemIDs: Set<String>?
		let focusedSpaceID: String?
		let collapsedPinnedSpaceIDs: Set<String>
		let activeItemIDBySpaceID: [String: String]
		let focusedSidebarItemID: String?
		let itemLastActiveDates: [String: Date]
	}

	private struct ItemBuildContext {
		let profileID: UUID
		let spaceID: UUID?
		let sourceProfileKey: String
		let selectedCategories: Set<ImportCategory>
		let windowMetadata: WindowMetadata
		let recordProvenance: Bool
	}

	// MARK: - Legacy Plan API (Preserved for Existing Callers & Tests)

	static func buildPlan(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int
	) throws -> WorkspaceImportPlan {
		let bundle = try buildWorkspaceBundle(
			from: url,
			resolver: resolver,
			baseSortOrder: baseSortOrder,
			selectedCategories: ImportCategory.defaultWorkspaceCategories,
			selectedSourceProfileKeys: nil,
			recordProvenance: false
		)
		return WorkspaceImportPlan(
			profiles: bundle.profiles,
			spaces: bundle.spaces,
			items: bundle.items,
			splitGroups: bundle.splitGroups,
			activeSpaceID: bundle.activeSpaceID
		)
	}

	// MARK: - Full Multi-Browser Import Bundle API

	static func buildBundle(
		from rootURL: URL,
		profiles selectedProfiles: [DiscoveredBrowserProfile],
		selectedCategories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		keyCache: ChromiumKeyCache? = nil,
		allowKeychain: Bool = false,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		let selectedKeys = Set(selectedProfiles.map(\.sourceKey))
		let wantsSidebarWorkspace = selectedCategories.contains(where: { $0.isWorkspaceCategory && $0 != .archivedTabs })
		let wantsArchivedTabs = selectedCategories.contains(.archivedTabs)
		let wantsSDKCategories = selectedCategories.contains(where: { $0.isSDKCategory })

		var bundle = ImportBundle()
		if wantsSidebarWorkspace {
			bundle = try buildWorkspaceBundle(
				from: rootURL,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				selectedCategories: selectedCategories,
				selectedSourceProfileKeys: selectedKeys.isEmpty ? nil : selectedKeys,
				recordProvenance: true,
				cancellation: cancellation
			)
		} else if wantsArchivedTabs {
			let baseDirectory: URL
			if let input = try? WorkspaceImporter.resolveInput(rootURL) {
				let rawDir = input.isDirectory ? input.url : input.url.deletingLastPathComponent()
				baseDirectory = BrowserDiscovery.resolveArcDirectories(from: rawDir).sidebarDirectory
			} else {
				baseDirectory = BrowserDiscovery.resolveArcDirectories(from: rootURL).sidebarDirectory
			}
			var archivedProvenance: [ImportProvenanceRecord] = []
			let archives = loadArchivedTabs(
				in: baseDirectory,
				spaceIDMap: [:],
				spaceProfileIDMap: [:],
				defaultProfileID: resolver.createdProfiles.first?.id,
				resolver: resolver,
				recordProvenance: true,
				provenance: &archivedProvenance
			)
			bundle.archives = archives
			bundle.provenance = archivedProvenance
		}

		if wantsSDKCategories {
			for profile in selectedProfiles {
				try cancellation?.throwIfCancelled()
				let canonicalSourceKey = (profile.isDefault || profile.directoryBasename == "Default")
					? "default"
					: "custom:\(profile.directoryBasename)"
				let targetProfile = resolver.resolve(
					sourceKey: canonicalSourceKey,
					preferredEngineKey: profile.isDefault ? "default" : profile.directoryBasename,
					displayName: profile.displayName
				)
				let payload = try readChromiumSDKPayload(
					for: profile,
					targetProfileID: targetProfile.id,
					browser: .arc,
					selectedCategories: selectedCategories,
					keyCache: keyCache,
					allowKeychain: allowKeychain,
					cancellation: cancellation
				)
				bundle.profilePayloads.append(payload)
			}
		}

		// Filter created profiles AFTER resolving workspace, archive, and SDK target profiles
		// so newly created secondary or SDK-only profiles are never dropped.
		bundle.profiles = resolver.filterCreatedProfiles(
			referencedBy: bundle.spaces,
			items: bundle.items,
			archives: bundle.archives,
			profilePayloads: bundle.profilePayloads
		)

		return bundle
	}

	static func readChromiumSDKPayload(
		for profile: DiscoveredBrowserProfile,
		targetProfileID: UUID,
		browser: ImportBrowserKind,
		selectedCategories: Set<ImportCategory>,
		keyCache: ChromiumKeyCache?,
		allowKeychain: Bool,
		cancellation: ImportCancellationToken?
	) throws -> ImportProfilePayload {
		var payload = ImportProfilePayload(
			sourceProfileKey: profile.sourceKey,
			sourceProfileDisplayName: profile.displayName,
			targetProfileID: targetProfileID
		)
		let dir = profile.profileDirectoryURL
		guard FileManager.default.fileExists(atPath: dir.path) else {
			return payload
		}

		if selectedCategories.contains(.history) {
			try cancellation?.throwIfCancelled()
			do {
				payload.history = try ChromiumDataImporter.readHistory(in: dir, cancellation: cancellation)
			} catch is CancellationError {
				throw CancellationError()
			} catch {
				payload.categoryFailures[.history] = .failed(error.localizedDescription)
				payload.warnings.append("Failed to read history for \(profile.displayName): \(error.localizedDescription)")
			}
		}
		if selectedCategories.contains(.favicons) {
			try cancellation?.throwIfCancelled()
			do {
				payload.favicons = try ChromiumDataImporter.readFavicons(in: dir, cancellation: cancellation)
			} catch is CancellationError {
				throw CancellationError()
			} catch {
				payload.categoryFailures[.favicons] = .failed(error.localizedDescription)
				payload.warnings.append("Failed to read favicons for \(profile.displayName): \(error.localizedDescription)")
			}
		}
		if selectedCategories.contains(.extensions) {
			try cancellation?.throwIfCancelled()
			payload.extensions = ChromiumDataImporter.readExtensions(in: dir)
		}
		if selectedCategories.contains(.searchEngines) {
			try cancellation?.throwIfCancelled()
			payload.searchEngines = ChromiumDataImporter.readSearchEngines(in: dir)
		}
		if selectedCategories.contains(.autofill) {
			try cancellation?.throwIfCancelled()
			let autofill = ChromiumDataImporter.readAutofill(
				in: dir,
				browser: browser,
				keyCache: keyCache,
				allowKeychainForCards: allowKeychain
			)
			payload.autofillAddresses = autofill.addresses
			payload.autofillCards = autofill.cards
			payload.warnings.append(contentsOf: autofill.warnings)
		}
		if allowKeychain, let keyCache, selectedCategories.contains(.passwords) {
			try cancellation?.throwIfCancelled()
			switch ChromiumDataImporter.readPasswords(in: dir, browser: browser, keyCache: keyCache, cancellation: cancellation) {
			case let .success(res):
				payload.passwords = res.entries
				if res.failedCount > 0 {
					payload.categoryFailures[.passwords] = .completed(imported: 0, skipped: 0, failed: res.failedCount)
				}
			case let .failure(status):
				payload.categoryFailures[.passwords] = status
			}
		}
		if allowKeychain, let keyCache, selectedCategories.contains(.cookies) {
			try cancellation?.throwIfCancelled()
			switch ChromiumDataImporter.readCookies(in: dir, browser: browser, keyCache: keyCache, cancellation: cancellation) {
			case let .success(res):
				payload.cookies = res.entries
				if res.failedCount > 0 {
					payload.categoryFailures[.cookies] = .completed(imported: 0, skipped: 0, failed: res.failedCount)
				}
			case let .failure(status):
				payload.categoryFailures[.cookies] = status
			}
		}

		return payload
	}

	// MARK: - Core Arc Workspace Parser

	private static func buildWorkspaceBundle(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		selectedCategories: Set<ImportCategory>,
		selectedSourceProfileKeys: Set<String>?,
		recordProvenance: Bool,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		let input = try WorkspaceImporter.resolveInput(url)
		let sidebarURL: URL
		let baseDirectory: URL
		let userDataDirectory: URL

		if input.isDirectory {
			let dirs = BrowserDiscovery.resolveArcDirectories(from: input.url)
			baseDirectory = dirs.sidebarDirectory
			userDataDirectory = dirs.userDataDirectory
			sidebarURL = baseDirectory.appendingPathComponent("StorableSidebar.json", isDirectory: false)
		} else {
			sidebarURL = input.url
			let dirs = BrowserDiscovery.resolveArcDirectories(from: sidebarURL.deletingLastPathComponent())
			baseDirectory = dirs.sidebarDirectory
			userDataDirectory = dirs.userDataDirectory
		}

		guard FileManager.default.fileExists(atPath: sidebarURL.path) else {
			throw WorkspaceImporterError.fileNotFound(sidebarURL)
		}

		try cancellation?.throwIfCancelled()
		let rootAny = try readJSON(at: sidebarURL, label: "StorableSidebar.json")
		guard let root = rootAny as? [String: Any],
		      let sidebar = root["sidebar"] as? [String: Any],
		      let containers = sidebar["containers"] as? [[String: Any]],
		      let primaryContainer = containers.first(where: { $0["spaces"] != nil || $0["items"] != nil })
				?? (containers.count > 1 ? containers[1] : nil) else {
			throw WorkspaceImporterError.malformedData("Missing sidebar container in StorableSidebar.json.")
		}

		let localStateInfo = BrowserDiscovery.readChromiumLocalStateInfoCache(in: userDataDirectory)
		let windowMetadata = try loadWindowMetadata(in: baseDirectory)
		let itemsByID = buildItemsIndex(from: primaryContainer["items"])

		var bundle = ImportBundle()
		var importedItems: [SidebarItemRecord] = []
		var importedSplitGroups: [SplitGroupRecord] = []
		var importedProvenance: [ImportProvenanceRecord] = []
		var sourceItemIDToRiArcID: [String: UUID] = [:]

		let wantSpaces = selectedCategories.contains(.spacesAndTabs)
		let wantFavorites = selectedCategories.contains(.favorites) || wantSpaces
		let wantPinned = selectedCategories.contains(.pinnedTabs) || selectedCategories.contains(.folders) || wantSpaces
		let wantToday = selectedCategories.contains(.todayTabs) || wantSpaces

		func isProfileSelected(_ spec: ProfileSpec) -> Bool {
			guard let selectedSourceProfileKeys else { return true }
			return selectedSourceProfileKeys.contains(spec.sourceKey)
				|| selectedSourceProfileKeys.contains(spec.directoryBasename)
				|| selectedSourceProfileKeys.contains(spec.engineKey)
		}

		// Favorites (topAppsContainerIDs)
		if wantFavorites {
			let topAppsPairs = alternatingPairs(
				from: primaryContainer["topAppsContainerIDs"],
				transformKey: { parseProfileSpec($0, baseDirectory: userDataDirectory, localStateInfo: localStateInfo) },
				transformValue: { $0 as? String }
			)
			for (profileSpec, containerID) in topAppsPairs {
				try cancellation?.throwIfCancelled()
				guard isProfileSelected(profileSpec),
				      let containerDict = itemsByID[containerID] else { continue }
				var pendingOrder = 0
				var pendingFavorites: [SidebarItemRecord] = []
				var pendingProv: [ImportProvenanceRecord] = []
				var visited: Set<String> = [containerID]
				let placeholderProfileID = UUID()
				let ctx = ItemBuildContext(
					profileID: placeholderProfileID,
					spaceID: nil,
					sourceProfileKey: profileSpec.sourceKey,
					selectedCategories: selectedCategories,
					windowMetadata: windowMetadata,
					recordProvenance: recordProvenance
				)
				let childIDs = stringArray(containerDict["childrenIds"])
				collectFlattenedTabs(
					childIDs: childIDs,
					itemsByID: itemsByID,
					context: ctx,
					section: .favorite,
					nextSortOrder: &pendingOrder,
					visited: &visited,
					into: &pendingFavorites,
					splitGroups: &importedSplitGroups,
					provenance: &pendingProv,
					sourceIDMap: &sourceItemIDToRiArcID
				)
				guard !pendingFavorites.isEmpty else { continue }

				let profile = resolver.resolve(
					sourceKey: profileSpec.sourceKey,
					preferredEngineKey: profileSpec.engineKey,
					displayName: profileSpec.displayName
				)
				for index in pendingFavorites.indices {
					pendingFavorites[index].profileID = profile.id
					pendingFavorites[index].sortOrder = resolver.allocateFavoriteSortOrder(for: profile.id)
				}
				for index in pendingProv.indices {
					let old = pendingProv[index]
					pendingProv[index] = ImportProvenanceRecord(
						id: old.id,
						sourceBrowser: old.sourceBrowser,
						sourceProfile: old.sourceProfile,
						sourceItemID: old.sourceItemID,
						normalizedURL: old.normalizedURL,
						entityKind: old.entityKind,
						targetID: old.targetID,
						profileID: profile.id,
						importedAt: old.importedAt
					)
				}
				importedItems.append(contentsOf: pendingFavorites)
				importedProvenance.append(contentsOf: pendingProv)
			}
		}

		// Spaces & their pinned/today containers (respecting Arc's authoritative space order).
		let spacePairs = orderedSpacePairs(from: root, primaryContainer: primaryContainer)

		var importedSpaces: [SpaceRecord] = []
		var spaceIDMap: [String: UUID] = [:]
		var spaceProfileIDMap: [String: UUID] = [:]
		var nextSpaceSortOrder = baseSortOrder

		for (rawKey, spaceDict) in spacePairs {
			try cancellation?.throwIfCancelled()
			let rawSpaceID = (spaceDict["id"] as? String) ?? rawKey
			let profileSpec = parseProfileSpec(spaceDict["profile"], baseDirectory: userDataDirectory, localStateInfo: localStateInfo)
				?? ProfileSpec(sourceKey: "default", engineKey: "default", displayName: "Default", directoryBasename: "Default")
			guard isProfileSelected(profileSpec) else { continue }

			let profile = resolver.resolve(
				sourceKey: profileSpec.sourceKey,
				preferredEngineKey: profileSpec.engineKey,
				displayName: profileSpec.displayName
			)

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
			spaceProfileIDMap[rawSpaceID] = profile.id
			spaceProfileIDMap[rawKey] = profile.id

			if windowMetadata.collapsedPinnedSpaceIDs.contains(rawSpaceID)
				|| windowMetadata.collapsedPinnedSpaceIDs.contains(rawKey) {
				bundle.collapsedPinnedSpaceIDs.insert(spaceRecord.id)
			}

			if recordProvenance {
				importedProvenance.append(
					ImportProvenanceRecord(
						sourceBrowser: ImportBrowserKind.arc.rawValue,
						sourceProfile: profileSpec.sourceKey,
						sourceItemID: "space:\(rawSpaceID)",
						normalizedURL: nil,
						entityKind: .space,
						targetID: spaceRecord.id.uuidString,
						profileID: profile.id
					)
				)
			}

			let ctx = ItemBuildContext(
				profileID: profile.id,
				spaceID: spaceRecord.id,
				sourceProfileKey: profileSpec.sourceKey,
				selectedCategories: selectedCategories,
				windowMetadata: windowMetadata,
				recordProvenance: recordProvenance
			)

			let (pinnedContainerID, unpinnedContainerID) = resolveSpaceContainers(spaceDict)

			if wantPinned, let pinnedContainerID, let containerDict = itemsByID[pinnedContainerID] {
				var visited: Set<String> = [pinnedContainerID]
				var nextPinnedOrder = 0
				let childIDs = stringArray(containerDict["childrenIds"])
				collectPinnedTree(
					childIDs: childIDs,
					itemsByID: itemsByID,
					context: ctx,
					parentFolderID: nil,
					sortOrder: &nextPinnedOrder,
					visited: &visited,
					into: &importedItems,
					splitGroups: &importedSplitGroups,
					provenance: &importedProvenance,
					sourceIDMap: &sourceItemIDToRiArcID
				)
			}

			if wantToday, let unpinnedContainerID, let containerDict = itemsByID[unpinnedContainerID] {
				var visited: Set<String> = [unpinnedContainerID]
				var nextOrder = 0
				let childIDs = stringArray(containerDict["childrenIds"])
				collectFlattenedTabs(
					childIDs: childIDs,
					itemsByID: itemsByID,
					context: ctx,
					section: .today,
					nextSortOrder: &nextOrder,
					visited: &visited,
					into: &importedItems,
					splitGroups: &importedSplitGroups,
					provenance: &importedProvenance,
					sourceIDMap: &sourceItemIDToRiArcID
				)
			}
		}

		// Map active tab state per space from StorableWindows.json.
		for (rawSpaceID, rawItemID) in windowMetadata.activeItemIDBySpaceID {
			if let riSpaceID = spaceIDMap[rawSpaceID],
			   let riItemID = sourceItemIDToRiArcID[rawItemID] {
				bundle.activeItemIDBySpaceID[riSpaceID] = riItemID
			}
		}
		if let focusedItemRawID = windowMetadata.focusedSidebarItemID,
		   let riItemID = sourceItemIDToRiArcID[focusedItemRawID],
		   let item = importedItems.first(where: { $0.id == riItemID }),
		   let riSpaceID = item.spaceID ?? windowMetadata.focusedSpaceID.flatMap({ spaceIDMap[$0] }) {
			if bundle.activeItemIDBySpaceID[riSpaceID] == nil {
				bundle.activeItemIDBySpaceID[riSpaceID] = riItemID
			}
		}

		// Archived Tabs (StorableArchiveItems.json / StorableArchive.json)
		if selectedCategories.contains(.archivedTabs) {
			let archives = loadArchivedTabs(
				in: baseDirectory,
				spaceIDMap: spaceIDMap,
				spaceProfileIDMap: spaceProfileIDMap,
				defaultProfileID: importedSpaces.first?.profileID ?? resolver.createdProfiles.first?.id,
				resolver: resolver,
				recordProvenance: recordProvenance,
				provenance: &importedProvenance
			)
			bundle.archives = archives
		}

		let activeSpaceID = windowMetadata.focusedSpaceID.flatMap { spaceIDMap[$0] } ?? importedSpaces.first?.id
		let referencedProfiles = resolver.filterCreatedProfiles(
			referencedBy: importedSpaces,
			items: importedItems,
			archives: bundle.archives
		)

		bundle.profiles = referencedProfiles
		bundle.spaces = importedSpaces
		bundle.items = importedItems
		bundle.splitGroups = importedSplitGroups
		bundle.activeSpaceID = activeSpaceID
		bundle.provenance = importedProvenance
		return bundle
	}

	// MARK: - Archived Tabs

	private static func loadArchivedTabs(
		in baseDirectory: URL,
		spaceIDMap: [String: UUID],
		spaceProfileIDMap: [String: UUID],
		defaultProfileID: UUID?,
		resolver: ProfileImportResolver,
		recordProvenance: Bool,
		provenance: inout [ImportProvenanceRecord]
	) -> [ArchiveRecord] {
		let candidateFiles = ["StorableArchiveItems.json", "StorableArchive.json"]
		var records: [ArchiveRecord] = []
		var seenIDs: Set<String> = []

		for fileName in candidateFiles {
			let url = baseDirectory.appendingPathComponent(fileName, isDirectory: false)
			guard FileManager.default.fileExists(atPath: url.path),
			      let data = try? Data(contentsOf: url),
			      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
				continue
			}

			var rawEntries: [(pairKey: String?, dict: [String: Any])] = []
			if let items = root["items"] as? [[String: Any]] {
				for item in items {
					rawEntries.append((nil, item))
				}
			} else if let items = root["items"] as? [Any] {
				for (key, val) in alternatingPairs(from: items, transformKey: { $0 as? String }, transformValue: { $0 as? [String: Any] }) {
					rawEntries.append((key, val))
				}
			}
			if let archivedItems = root["archivedItems"] as? [[String: Any]] {
				for item in archivedItems {
					rawEntries.append((nil, item))
				}
			}
			if let sidebar = root["sidebar"] as? [String: Any],
			   let containers = sidebar["containers"] as? [[String: Any]] {
				for container in containers {
					for (key, val) in alternatingPairs(from: container["items"], transformKey: { $0 as? String }, transformValue: { $0 as? [String: Any] }) {
						rawEntries.append((key, val))
					}
				}
			}

			guard !rawEntries.isEmpty else { continue }
			let fallbackProfileID = defaultProfileID ?? resolver.resolve(
				sourceKey: "default",
				preferredEngineKey: "default",
				displayName: "Default"
			).id

			for (pairKey, entry) in rawEntries {
				let sidebarItemDict = (entry["sidebarItem"] as? [String: Any]) ?? [:]
				let rawID = (entry["id"] as? String)
					?? (sidebarItemDict["id"] as? String)
					?? pairKey
					?? ""
				if !rawID.isEmpty && !seenIDs.insert(rawID).inserted {
					continue
				}
				let dataDict = (entry["data"] as? [String: Any]) ?? entry
				let tabDict = (dataDict["tab"] as? [String: Any]) ?? dataDict
				let nestedTab = (sidebarItemDict["data"] as? [String: Any])?["tab"] as? [String: Any]

				let rawURL = (tabDict["savedURL"] as? String)
					?? (nestedTab?["savedURL"] as? String)
					?? (entry["url"] as? String)
				guard let resolvedURL = WorkspaceImporter.normalizedURL(rawURL),
				      !resolvedURL.isEmpty else {
					continue
				}
				let rawTitle = (tabDict["savedTitle"] as? String)
					?? (nestedTab?["savedTitle"] as? String)
					?? (entry["title"] as? String)
					?? (sidebarItemDict["title"] as? String)
					?? resolvedURL
				let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
				let archivedAt = (entry["archivedAt"] as? Double)
					.orNil(entry["timeArchived"] as? Double)
					.orNil(entry["createdAt"] as? Double)
					.flatMap { ImportTimeConverter.dateFromCocoaSeconds($0) }
					?? Date()
				let rawSpaceID = (entry["spaceID"] as? String)
					?? ((entry["source"] as? [String: Any])?["space"] as? [String: Any])?["_0"] as? String
				let spaceID = rawSpaceID.flatMap { spaceIDMap[$0] }
				let resolvedProfileID = rawSpaceID.flatMap { spaceProfileIDMap[$0] } ?? fallbackProfileID
				let reason: ArchiveReason
				if let rawReason = (entry["reason"] as? String)?.lowercased() {
					switch rawReason {
					case "manual": reason = .closed
					case "cleared": reason = .cleared
					default: reason = .autoArchived
					}
				} else if let reasonDict = entry["reason"] as? [String: Any] {
					if reasonDict["manual"] != nil {
						reason = .closed
					} else if reasonDict["cleared"] != nil {
						reason = .cleared
					} else {
						reason = .autoArchived
					}
				} else {
					reason = .autoArchived
				}
				let record = ArchiveRecord(
					profileID: resolvedProfileID,
					spaceID: spaceID,
					url: resolvedURL,
					title: title.isEmpty ? resolvedURL : title,
					reason: reason,
					originalSection: .today,
					archivedAt: archivedAt
				)
				records.append(record)
				if recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: ImportBrowserKind.arc.rawValue,
							sourceProfile: "default",
							sourceItemID: rawID.isEmpty ? nil : "archive:\(rawID)",
							normalizedURL: ImportURLNormalizer.canonicalKey(resolvedURL),
							entityKind: .archive,
							targetID: record.id.uuidString,
							profileID: resolvedProfileID
						)
					)
				}
			}
		}

		return records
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

	/// Extracts Space pairs from `primaryContainer["spaces"]` and orders them according to
	/// Arc's authoritative ordered Space ID list when present (`orderedSpaceIDs` / `spaceIDs`
	/// on the container, `firebaseSyncState.syncData.orderedSpaceIDs.value`, or
	/// `sidebarSyncState.container.value.orderedSpaceIDs`).
	/// When an external ordered list only covers a subset of spaces (e.g. synced-only spaces),
	/// only those matched slots are permuted in-place so unsynced local spaces keep their positions.
	static func orderedSpacePairs(
		from root: [String: Any],
		primaryContainer: [String: Any]
	) -> [(String, [String: Any])] {
		let rawPairs = alternatingPairs(
			from: primaryContainer["spaces"],
			transformKey: { $0 as? String },
			transformValue: { $0 as? [String: Any] }
		)
		guard rawPairs.count > 1 else { return rawPairs }

		let pairIDs = rawPairs.map { ($0.1["id"] as? String) ?? $0.0 }
		let pairIDSet = Set(pairIDs)

		let containerOrderedIDs = stringArray(primaryContainer["orderedSpaceIDs"])
		let containerSpaceIDs = stringArray(primaryContainer["spaceIDs"])

		let fbSyncData = (root["firebaseSyncState"] as? [String: Any])?["syncData"] as? [String: Any]
		let fbOrderedDict = fbSyncData?["orderedSpaceIDs"] as? [String: Any]
		let fbOrderedIDs = stringArray(fbOrderedDict?["value"])
		let fbChangeDate = fbOrderedDict?["lastChangeDate"] as? Double ?? -.infinity

		let ssSync = root["sidebarSyncState"] as? [String: Any]
		let ssContainer = (ssSync?["container"] as? [String: Any])?["value"] as? [String: Any]
		let ssOrderedIDs = stringArray(ssContainer?["orderedSpaceIDs"])
		let ssSyncDate = ssSync?["lastSuccessfulSyncDate"] as? Double ?? -.infinity

		let chosenOrder: [String]
		if !containerOrderedIDs.isEmpty {
			chosenOrder = containerOrderedIDs
		} else if !containerSpaceIDs.isEmpty {
			chosenOrder = containerSpaceIDs
		} else {
			let fbMatches = fbOrderedIDs.filter { pairIDSet.contains($0) }.count
			let ssMatches = ssOrderedIDs.filter { pairIDSet.contains($0) }.count
			if fbMatches >= 2 && ssMatches >= 2 {
				if fbMatches != ssMatches {
					chosenOrder = fbMatches > ssMatches ? fbOrderedIDs : ssOrderedIDs
				} else {
					chosenOrder = fbChangeDate >= ssSyncDate ? fbOrderedIDs : ssOrderedIDs
				}
			} else if fbMatches >= 2 {
				chosenOrder = fbOrderedIDs
			} else if ssMatches >= 2 {
				chosenOrder = ssOrderedIDs
			} else {
				return rawPairs
			}
		}

		var rankByID: [String: Int] = [:]
		for (index, id) in chosenOrder.enumerated() where rankByID[id] == nil {
			rankByID[id] = index
		}

		var matchedSlotIndices: [Int] = []
		var matchedPairs: [(rank: Int, originalIndex: Int, pair: (String, [String: Any]))] = []
		for (idx, pair) in rawPairs.enumerated() {
			let spaceID = (pair.1["id"] as? String) ?? pair.0
			if let rank = rankByID[spaceID] ?? rankByID[pair.0] {
				matchedSlotIndices.append(idx)
				matchedPairs.append((rank: rank, originalIndex: idx, pair: pair))
			}
		}
		guard matchedPairs.count >= 2 else { return rawPairs }

		matchedPairs.sort { lhs, rhs in
			if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
			return lhs.originalIndex < rhs.originalIndex
		}

		var result = rawPairs
		for (slotPos, targetIndex) in matchedSlotIndices.enumerated() {
			result[targetIndex] = matchedPairs[slotPos].pair
		}
		return result
	}

	// MARK: - Profiles, Containers, and Windows

	private static func parseProfileSpec(
		_ raw: Any?,
		baseDirectory: URL,
		localStateInfo: [String: [String: Any]]
	) -> ProfileSpec? {
		guard let dict = raw as? [String: Any] else { return nil }
		if let isDefault = dict["default"] as? Bool, isDefault {
			let cachedName = (localStateInfo["Default"]?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
			let prefsName = BrowserDiscovery.readChromiumProfileDisplayName(
				fromProfileDir: baseDirectory.appendingPathComponent("Default", isDirectory: true)
			)
			let displayName = [cachedName, prefsName].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Default"
			return ProfileSpec(
				sourceKey: "default",
				engineKey: "default",
				displayName: displayName,
				directoryBasename: "Default"
			)
		}
		if let custom = dict["custom"] as? [String: Any],
		   let inner = custom["_0"] as? [String: Any],
		   let basename = (inner["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !basename.isEmpty {
			let cachedName = (localStateInfo[basename]?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
			let prefsName = BrowserDiscovery.readChromiumProfileDisplayName(
				fromProfileDir: baseDirectory.appendingPathComponent(basename, isDirectory: true)
			)
			let displayName = [cachedName, prefsName].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? basename
			return ProfileSpec(
				sourceKey: "custom:\(basename)",
				engineKey: basename,
				displayName: displayName,
				directoryBasename: basename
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
			return WindowMetadata(
				expandedItemIDs: nil,
				focusedSpaceID: nil,
				collapsedPinnedSpaceIDs: [],
				activeItemIDBySpaceID: [:],
				focusedSidebarItemID: nil,
				itemLastActiveDates: [:]
			)
		}
		guard let root = try readJSON(at: windowsURL, label: "StorableWindows.json") as? [String: Any] else {
			throw WorkspaceImporterError.malformedData("StorableWindows.json root must be a JSON object.")
		}

		var expandedIDs: Set<String> = []
		var hasExpandedField = false
		var focusedSpaceID = root["lastFocusedSpaceID"] as? String
		var collapsedPinnedSpaceIDs: Set<String> = []
		var activeItemIDBySpaceID: [String: String] = [:]
		var focusedSidebarItemID: String?
		var itemLastActiveDates: [String: Date] = [:]

		if let windows = root["windows"] as? [[String: Any]] {
			for window in windows {
				let winFocusedSpace = window["focusedSpaceID"] as? String
				if focusedSpaceID == nil, let winFocusedSpace {
					focusedSpaceID = winFocusedSpace
				}

				if let collapsedSpaces = window["spacesWithCollapsedPinnedSections"] as? [Any] {
					for entry in collapsedSpaces {
						if let id = entry as? String, !id.isEmpty {
							collapsedPinnedSpaceIDs.insert(id)
						}
					}
				}

				if let rawExpanded = window["expandedItems"] as? [Any] {
					hasExpandedField = true
					let pairs = alternatingPairs(
						from: rawExpanded,
						transformKey: { $0 as? String },
						transformValue: { $0 }
					)
					if !pairs.isEmpty {
						for (id, rawState) in pairs {
							if let stateDict = rawState as? [String: Any] {
								if stateDict["collapsed"] != nil {
									continue
								}
								if stateDict["expanded"] != nil || stateDict.isEmpty {
									expandedIDs.insert(id)
								}
							} else if let boolVal = rawState as? Bool {
								if boolVal { expandedIDs.insert(id) }
							} else {
								expandedIDs.insert(id)
							}
						}
					} else {
						for entry in rawExpanded {
							if let id = entry as? String {
								expandedIDs.insert(id)
							}
						}
					}
				}

				// Parse itemLastActiveDates (alternating array of itemID -> CFAbsoluteTime).
				let datePairs = alternatingPairs(
					from: window["itemLastActiveDates"],
					transformKey: { $0 as? String },
					transformValue: { $0 as? Double }
				)
				for (itemID, cocoaSeconds) in datePairs {
					if let date = ImportTimeConverter.dateFromCocoaSeconds(cocoaSeconds) {
						if let existing = itemLastActiveDates[itemID] {
							itemLastActiveDates[itemID] = max(existing, date)
						} else {
							itemLastActiveDates[itemID] = date
						}
					}
				}

				// Parse focused active tab from window.contents.
				if let contents = window["contents"] as? [String: Any] {
					var contentToSidebarItem: [String: String] = [:]
					if let mapDict = contents["windowContentSidebarItemMap"] as? [String: Any] {
						for (contentID, itemID) in alternatingPairs(
							from: mapDict["keysToValues"],
							transformKey: { $0 as? String },
							transformValue: { $0 as? String }
						) {
							contentToSidebarItem[contentID] = itemID
						}
					}
					if let splitState = contents["splitViewState"] as? [String: Any],
					   let focusedContentID = splitState["focusedContentID"] as? String,
					   let resolvedItemID = contentToSidebarItem[focusedContentID] {
						if focusedSidebarItemID == nil {
							focusedSidebarItemID = resolvedItemID
						}
						if let winFocusedSpace, activeItemIDBySpaceID[winFocusedSpace] == nil {
							activeItemIDBySpaceID[winFocusedSpace] = resolvedItemID
						}
					}
				}
			}
		}

		return WindowMetadata(
			expandedItemIDs: hasExpandedField ? expandedIDs : nil,
			focusedSpaceID: focusedSpaceID,
			collapsedPinnedSpaceIDs: collapsedPinnedSpaceIDs,
			activeItemIDBySpaceID: activeItemIDBySpaceID,
			focusedSidebarItemID: focusedSidebarItemID,
			itemLastActiveDates: itemLastActiveDates
		)
	}

	// MARK: - Item & Folder Tree Mapping

	private static func collectPinnedTree(
		childIDs: [String],
		itemsByID: [String: [String: Any]],
		context: ItemBuildContext,
		parentFolderID: UUID?,
		sortOrder: inout Int,
		visited: inout Set<String>,
		into output: inout [SidebarItemRecord],
		splitGroups: inout [SplitGroupRecord],
		provenance: inout [ImportProvenanceRecord],
		sourceIDMap: inout [String: UUID]
	) {
		guard let spaceID = context.spaceID else { return }
		let wantFolders = context.selectedCategories.contains(.folders) || context.selectedCategories.contains(.spacesAndTabs)
		let wantPinnedTabs = context.selectedCategories.contains(.pinnedTabs) || context.selectedCategories.contains(.spacesAndTabs)
		let wantSplits = context.selectedCategories.contains(.splitViews) || context.selectedCategories.contains(.spacesAndTabs)

		for childID in childIDs {
			guard visited.insert(childID).inserted,
			      let itemDict = itemsByID[childID] else {
				continue
			}

			let dataDict = itemDict["data"] as? [String: Any] ?? [:]
			let createdAt = (itemDict["createdAt"] as? Double).flatMap(ImportTimeConverter.dateFromCocoaSeconds) ?? Date()
			let isUnread = (itemDict["isUnread"] as? Bool) ?? false
			let rawTitle = (itemDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

			if let tabDict = dataDict["tab"] as? [String: Any] {
				guard wantPinnedTabs else { continue }
				if let tab = makeTabRecord(
					sourceItemID: childID,
					tabDict: tabDict,
					rawTitle: rawTitle,
					isUnread: isUnread,
					createdAt: createdAt,
					context: context,
					parentFolderID: parentFolderID,
					section: .pinned,
					sortOrder: sortOrder
				) {
					output.append(tab)
					sourceIDMap[childID] = tab.id
					if context.recordProvenance {
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.arc.rawValue,
								sourceProfile: context.sourceProfileKey,
								sourceItemID: childID,
								normalizedURL: ImportURLNormalizer.canonicalKey(tab.effectiveURL),
								entityKind: .pinnedTab,
								targetID: tab.id.uuidString,
								profileID: context.profileID
							)
						)
					}
					sortOrder += 1
				}
			} else if dataDict["list"] != nil {
				guard wantFolders else { continue }
				let folderTitle: String
				if let rawTitle, !rawTitle.isEmpty {
					folderTitle = rawTitle
				} else {
					folderTitle = "Untitled Folder"
				}
				let isCollapsed = context.windowMetadata.expandedItemIDs.map { !$0.contains(childID) } ?? false
				let folderID = UUID()
				let folder = SidebarItemRecord(
					id: folderID,
					profileID: context.profileID,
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
				sourceIDMap[childID] = folderID
				if context.recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: ImportBrowserKind.arc.rawValue,
							sourceProfile: context.sourceProfileKey,
							sourceItemID: childID,
							normalizedURL: nil,
							entityKind: .folder,
							targetID: folderID.uuidString,
							profileID: context.profileID
						)
					)
				}
				sortOrder += 1

				var folderChildOrder = 0
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectPinnedTree(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					context: context,
					parentFolderID: folderID,
					sortOrder: &folderChildOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups,
					provenance: &provenance,
					sourceIDMap: &sourceIDMap
				)
			} else if let splitDict = dataDict["splitView"] as? [String: Any] {
				let splitChildIDs = resolveSplitViewChildIDs(itemDict: itemDict, splitDict: splitDict)
				var splitTabs: [SidebarItemRecord] = []
				var splitSourceIDs: [String] = []
				for splitChildID in splitChildIDs {
					guard visited.insert(splitChildID).inserted,
					      let childDict = itemsByID[splitChildID],
					      let childData = childDict["data"] as? [String: Any],
					      let childTab = childData["tab"] as? [String: Any] else {
						continue
					}
					let childCreatedAt = (childDict["createdAt"] as? Double).flatMap(ImportTimeConverter.dateFromCocoaSeconds) ?? createdAt
					let childUnread = (childDict["isUnread"] as? Bool) ?? false
					let childRawTitle = (childDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
					if let tab = makeTabRecord(
						sourceItemID: splitChildID,
						tabDict: childTab,
						rawTitle: childRawTitle,
						isUnread: childUnread,
						createdAt: childCreatedAt,
						context: context,
						parentFolderID: parentFolderID,
						section: .pinned,
						sortOrder: sortOrder
					) {
						splitTabs.append(tab)
						splitSourceIDs.append(splitChildID)
						sourceIDMap[splitChildID] = tab.id
						sortOrder += 1
					}
				}
				let groupedCount = min(splitTabs.count, SplitGroupRecord.maxPaneCount)
				if wantSplits && groupedCount >= 2 {
					let ratios = parseSplitRatios(from: splitDict, childIDs: Array(splitSourceIDs.prefix(groupedCount)), count: groupedCount)
					let orientation = parseSplitOrientation(from: splitDict)
					let group = SplitGroupRecord(
						profileID: context.profileID,
						spaceID: spaceID,
						ratios: ratios,
						orientation: orientation,
						createdAt: createdAt
					)
					splitGroups.append(group)
					for idx in 0..<groupedCount {
						splitTabs[idx].splitGroupID = group.id
						splitTabs[idx].splitOrder = idx
					}
					if context.recordProvenance {
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.arc.rawValue,
								sourceProfile: context.sourceProfileKey,
								sourceItemID: childID,
								normalizedURL: nil,
								entityKind: .splitGroup,
								targetID: group.id.uuidString,
								profileID: context.profileID
							)
						)
					}
				}
				if context.recordProvenance {
					for (idx, tab) in splitTabs.enumerated() {
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.arc.rawValue,
								sourceProfile: context.sourceProfileKey,
								sourceItemID: splitSourceIDs[idx],
								normalizedURL: ImportURLNormalizer.canonicalKey(tab.effectiveURL),
								entityKind: .pinnedTab,
								targetID: tab.id.uuidString,
								profileID: context.profileID
							)
						)
					}
				}
				output.append(contentsOf: splitTabs)
			} else if dataDict["itemContainer"] != nil {
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectPinnedTree(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					context: context,
					parentFolderID: parentFolderID,
					sortOrder: &sortOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups,
					provenance: &provenance,
					sourceIDMap: &sourceIDMap
				)
			}
		}
	}

	private static func collectFlattenedTabs(
		childIDs: [String],
		itemsByID: [String: [String: Any]],
		context: ItemBuildContext,
		section: SidebarSection,
		nextSortOrder: inout Int,
		visited: inout Set<String>,
		into output: inout [SidebarItemRecord],
		splitGroups: inout [SplitGroupRecord],
		provenance: inout [ImportProvenanceRecord],
		sourceIDMap: inout [String: UUID]
	) {
		let wantSplits = context.selectedCategories.contains(.splitViews) || context.selectedCategories.contains(.spacesAndTabs)
		for childID in childIDs {
			guard visited.insert(childID).inserted,
			      let itemDict = itemsByID[childID] else {
				continue
			}

			let dataDict = itemDict["data"] as? [String: Any] ?? [:]
			let createdAt = (itemDict["createdAt"] as? Double).flatMap(ImportTimeConverter.dateFromCocoaSeconds) ?? Date()
			let isUnread = (itemDict["isUnread"] as? Bool) ?? false
			let rawTitle = (itemDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

			if let tabDict = dataDict["tab"] as? [String: Any] {
				if let tab = makeTabRecord(
					sourceItemID: childID,
					tabDict: tabDict,
					rawTitle: rawTitle,
					isUnread: isUnread,
					createdAt: createdAt,
					context: context,
					parentFolderID: nil,
					section: section,
					sortOrder: nextSortOrder
				) {
					output.append(tab)
					sourceIDMap[childID] = tab.id
					if context.recordProvenance {
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.arc.rawValue,
								sourceProfile: context.sourceProfileKey,
								sourceItemID: childID,
								normalizedURL: ImportURLNormalizer.canonicalKey(tab.effectiveURL),
								entityKind: section == .favorite ? .favorite : .todayTab,
								targetID: tab.id.uuidString,
								profileID: context.profileID
							)
						)
					}
					nextSortOrder += 1
				}
			} else if let splitDict = dataDict["splitView"] as? [String: Any] {
				let splitChildIDs = resolveSplitViewChildIDs(itemDict: itemDict, splitDict: splitDict)
				var splitTabs: [SidebarItemRecord] = []
				collectFlattenedTabs(
					childIDs: splitChildIDs,
					itemsByID: itemsByID,
					context: context,
					section: section,
					nextSortOrder: &nextSortOrder,
					visited: &visited,
					into: &splitTabs,
					splitGroups: &splitGroups,
					provenance: &provenance,
					sourceIDMap: &sourceIDMap
				)
				if section != .favorite && wantSplits {
					let groupedCount = min(splitTabs.count, SplitGroupRecord.maxPaneCount)
					if groupedCount >= 2 {
						let ratios = parseSplitRatios(from: splitDict, childIDs: Array(splitChildIDs.prefix(groupedCount)), count: groupedCount)
						let orientation = parseSplitOrientation(from: splitDict)
						let group = SplitGroupRecord(
							profileID: context.profileID,
							spaceID: context.spaceID,
							ratios: ratios,
							orientation: orientation,
							createdAt: createdAt
						)
						splitGroups.append(group)
						for idx in 0..<groupedCount {
							splitTabs[idx].splitGroupID = group.id
							splitTabs[idx].splitOrder = idx
						}
						if context.recordProvenance {
							provenance.append(
								ImportProvenanceRecord(
									sourceBrowser: ImportBrowserKind.arc.rawValue,
									sourceProfile: context.sourceProfileKey,
									sourceItemID: childID,
									normalizedURL: nil,
									entityKind: .splitGroup,
									targetID: group.id.uuidString,
									profileID: context.profileID
								)
							)
						}
					}
				}
				output.append(contentsOf: splitTabs)
			} else if dataDict["list"] != nil || dataDict["itemContainer"] != nil {
				let nestedChildIDs = stringArray(itemDict["childrenIds"])
				collectFlattenedTabs(
					childIDs: nestedChildIDs,
					itemsByID: itemsByID,
					context: context,
					section: section,
					nextSortOrder: &nextSortOrder,
					visited: &visited,
					into: &output,
					splitGroups: &splitGroups,
					provenance: &provenance,
					sourceIDMap: &sourceIDMap
				)
			}
		}
	}

	private static func parseSplitRatios(from splitDict: [String: Any], childIDs: [String] = [], count: Int) -> [Double] {
		let itemWidthPairs = alternatingPairs(
			from: splitDict["itemWidthFactors"],
			transformKey: { $0 as? String },
			transformValue: { $0 as? Double }
		)
		let orderedWidthValues: [Double]
		if !childIDs.isEmpty && !itemWidthPairs.isEmpty {
			let byID = Dictionary(itemWidthPairs, uniquingKeysWith: { first, _ in first })
			let matched = childIDs.compactMap { byID[$0] }
			orderedWidthValues = matched.count == count ? matched : itemWidthPairs.map(\.1)
		} else {
			orderedWidthValues = itemWidthPairs.map(\.1)
		}
		let candidateArrays: [[Double]] = [
			(splitDict["ratios"] as? [Any])?.compactMap { $0 as? Double } ?? [],
			(splitDict["paneRatios"] as? [Any])?.compactMap { $0 as? Double } ?? [],
			(splitDict["fractions"] as? [Any])?.compactMap { $0 as? Double } ?? [],
			orderedWidthValues
		]
		for raw in candidateArrays where raw.count == count {
			return SplitGroupRecord.normalizedRatios(raw, count: count)
		}
		return SplitGroupRecord.equalRatios(count: count)
	}

	static func parseSplitOrientation(from splitDict: [String: Any]) -> SplitOrientation {
		if let isVertical = splitDict["isVertical"] as? Bool {
			return isVertical ? .vertical : .horizontal
		}
		if let isHorizontal = splitDict["isHorizontal"] as? Bool {
			return isHorizontal ? .horizontal : .vertical
		}
		for key in ["layoutOrientation", "orientation", "axis", "layout", "direction", "splitOrientation"] {
			if let raw = (splitDict[key] as? String)?.lowercased() {
				if raw.contains("vert") || raw == "topbottom" || raw == "column" {
					return .vertical
				}
				if raw.contains("horiz") || raw == "leftright" || raw == "row" {
					return .horizontal
				}
			}
			if let dict = splitDict[key] as? [String: Any] {
				if dict["vertical"] != nil || dict["topToBottom"] != nil {
					return .vertical
				}
				if dict["horizontal"] != nil || dict["leftToRight"] != nil {
					return .horizontal
				}
			}
		}
		return .horizontal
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
		sourceItemID: String,
		tabDict: [String: Any],
		rawTitle: String?,
		isUnread: Bool,
		createdAt: Date,
		context: ItemBuildContext,
		parentFolderID: UUID?,
		section: SidebarSection,
		sortOrder: Int
	) -> SidebarItemRecord? {
		let savedURL = WorkspaceImporter.normalizedURL(tabDict["savedURL"] as? String)
		let savedTitle = (tabDict["savedTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
		let customTitle = (rawTitle?.isEmpty == false) ? rawTitle : nil

		let tabLastActive = (tabDict["timeLastActiveAt"] as? Double).flatMap(ImportTimeConverter.dateFromCocoaSeconds)
		let windowLastActive = context.windowMetadata.itemLastActiveDates[sourceItemID]
		let lastActiveAt: Date?
		switch (tabLastActive, windowLastActive) {
		case let (lhs?, rhs?): lastActiveAt = max(lhs, rhs)
		case let (lhs?, nil): lastActiveAt = lhs
		case let (nil, rhs?): lastActiveAt = rhs
		case (nil, nil): lastActiveAt = nil
		}

		let isMuted = parseMuteStatus(tabDict["savedMuteStatus"])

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
			profileID: context.profileID,
			spaceID: context.spaceID,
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
			lastActiveAt: lastActiveAt,
			isMuted: isMuted
		)
	}

	static func parseMuteStatus(_ raw: Any?) -> Bool {
		if let str = raw as? String {
			let lower = str.lowercased()
			return lower.contains("mute") && !lower.contains("unmute")
		}
		if let dict = raw as? [String: Any] {
			if dict["muted"] != nil || dict["muteAudio"] != nil || dict["alwaysMute"] != nil {
				return true
			}
		}
		if let flag = raw as? Bool {
			return flag
		}
		return false
	}

	// MARK: - Icons (Full Arc Catalog + Legacy Emoji) & Window Themes

	/// Scales Arc's raw `noiseFactor` (0.0...1.0, commonly 0.05/0.2/0.4) into RiArc's
	/// calibrated 0.0...0.15 film-grain range without collapsing distinct levels to the ceiling.
	static func calibratedNoiseFactor(fromArc rawNoise: Double?) -> Double {
		guard let rawNoise, rawNoise.isFinite, rawNoise > 0 else { return 0.0 }
		return min(0.15, max(0.0, rawNoise * 0.30))
	}

	static func parseIconName(from customInfo: [String: Any]?) -> String {
		guard let iconType = customInfo?["iconType"] as? [String: Any] else {
			return ""
		}
		if let emoji = iconType["emoji_v2"] as? String, !emoji.isEmpty {
			return emoji
		}
		if let legacyEmojiCode = iconType["emoji"] as? Int, legacyEmojiCode > 0,
		   let scalar = UnicodeScalar(legacyEmojiCode) {
			return String(scalar)
		}
		if let legacyEmojiStr = iconType["emoji"] as? String, !legacyEmojiStr.isEmpty {
			if let parsed = Int(legacyEmojiStr), let scalar = UnicodeScalar(parsed) {
				return String(scalar)
			}
			return legacyEmojiStr
		}
		if let rawIcon = iconType["icon"] as? String, !rawIcon.isEmpty {
			return mapArcIconName(rawIcon)
		}
		return ""
	}

	static func mapArcIconName(_ raw: String) -> String {
		switch raw {
		// Solid-filled custom Arc icons matching original macOS Arc.
		case "planet": return "arc.planet"
		case "musicalNote": return "arc.music"
		case "terminal": return "arc.terminal"
		case "copy": return "arc.copy"
		case "shapes": return "arc.shapes"
		case "database": return "arc.database"
		case "code": return "arc.code"
		case "campfire": return "arc.campfire"
		case "pizza": return "arc.pizza"
		case "skull": return "arc.skull"
		// Expanded Arc built-in icon catalog -> SF Symbols.
		case "sparkles": return "sparkles"
		case "star": return "star"
		case "flame", "fire": return "flame"
		case "leaf": return "leaf"
		case "book", "books": return "book"
		case "briefcase", "work": return "briefcase"
		case "bolt", "lightning": return "bolt"
		case "gamecontroller", "game": return "gamecontroller"
		case "graduationcap", "school", "education": return "graduationcap"
		case "heart": return "heart"
		case "cloud": return "cloud"
		case "moon": return "moon"
		case "sun": return "sun.max"
		case "home", "house": return "house"
		case "folder": return "folder"
		case "globe", "world": return "arc.planet"
		case "compass": return "compass.drawing"
		case "camera": return "camera"
		case "video", "film": return "video"
		case "photo", "image": return "photo"
		case "headphones": return "headphones"
		case "mic", "microphone": return "mic"
		case "mail", "envelope": return "envelope"
		case "chat", "message", "bubble": return "bubble.left"
		case "calendar": return "calendar"
		case "clock", "time": return "clock"
		case "bell": return "bell"
		case "bookmark": return "bookmark"
		case "tag": return "tag"
		case "flag": return "flag"
		case "pin": return "pin"
		case "link": return "link"
		case "lock": return "lock"
		case "key": return "key"
		case "shield": return "shield"
		case "gear", "settings": return "gearshape"
		case "wrench": return "wrench"
		case "hammer": return "hammer"
		case "pencil", "edit": return "pencil"
		case "scissors": return "scissors"
		case "paintpalette", "palette", "art": return "paintpalette"
		case "wand": return "wand.and.stars"
		case "lightbulb", "idea": return "lightbulb"
		case "puzzle": return "puzzlepiece"
		case "cpu", "chip": return "cpu"
		case "cube", "box": return "cube"
		case "desktop", "computer": return "desktopcomputer"
		case "laptop": return "laptopcomputer"
		case "phone", "mobile": return "iphone"
		case "airplane", "plane", "travel": return "airplane"
		case "car": return "car"
		case "bicycle", "bike": return "bicycle"
		case "cart", "shopping": return "cart"
		case "gift": return "gift"
		case "cup", "coffee": return "cup.and.saucer"
		case "dollar", "money": return "dollarsign.circle"
		case "creditcard", "card": return "creditcard"
		case "chart", "analytics": return "chart.bar"
		case "search", "magnifyingglass": return "magnifyingglass"
		case "paw", "pet": return "pawprint"
		case "tree": return "tree"
		case "drop", "water": return "drop"
		case "snow", "snowflake": return "snowflake"
		case "umbrella": return "umbrella"
		case "paperplane", "send": return "paperplane"
		case "archive", "archivebox": return "archivebox"
		case "tray", "inbox": return "tray"
		case "doc", "document": return "doc"
		case "tv": return "tv"
		case "note", "notes": return "note.text"
		case "smile", "face": return "face.smiling"
		case "trophy": return "trophy"
		case "atom": return "atom"
		case "eyeglasses", "glasses": return "eyeglasses"
		case "flask", "lab", "science": return "flask"
		case "newspaper", "news": return "newspaper"
		case "rocket": return "paperplane"
		case "map": return "map"
		case "medical": return "asterisk"
		case "albums": return "square.stack.fill"
		case "fileTrayFull": return "tray.fill"
		case "egg": return "oval.portrait.fill"
		case "ellipse": return "circle.fill"
		case "bag": return "basket.fill"
		case "restaurant": return "fork.knife"
		case "barbell": return "dumbbell.fill"
		case "receipt": return "scroll.fill"
		case "thumbsUp": return "hand.thumbsup.fill"
		case "train": return "tram.fill"
		default: return ""
		}
	}

	static func parseTheme(from customInfo: [String: Any]?) -> SpaceTheme {
		guard let windowTheme = customInfo?["windowTheme"] as? [String: Any] else {
			return .default
		}

		if let background = windowTheme["background"] as? [String: Any],
		   let single = background["single"] as? [String: Any],
		   let singleConfig = single["_0"] as? [String: Any] {
			let isVibrant = (singleConfig["isVibrant"] as? Bool) ?? true
			let explicitAppearance = parseThemeAppearance(singleConfig["contentOverBackgroundAppearance"])

			if let styleDict = singleConfig["style"] as? [String: Any],
			   let colorWrapper = styleDict["color"] as? [String: Any],
			   let colorChoice = colorWrapper["_0"] as? [String: Any] {
				if let blendedGradient = colorChoice["blendedGradient"] as? [String: Any],
				   let gradientConfig = blendedGradient["_0"] as? [String: Any] {
					let baseColors = (gradientConfig["baseColors"] as? [[String: Any]] ?? [])
						.compactMap(parseRGBA(_:))
					let modifiers = gradientConfig["modifiers"] as? [String: Any]
					let intensity = (modifiers?["intensityFactor"] as? Double) ?? 0.7
					let noise = calibratedNoiseFactor(fromArc: modifiers?["noiseFactor"] as? Double)
					let appearance = explicitAppearance ?? parseThemeAppearance(gradientConfig["translucencyStyle"])
					if !baseColors.isEmpty {
						return SpaceTheme(
							style: .gradient,
							colors: baseColors,
							intensityFactor: min(1.0, max(0.0, intensity)),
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
					let noise = calibratedNoiseFactor(fromArc: modifiers?["noiseFactor"] as? Double)
					let appearance = explicitAppearance ?? parseThemeAppearance(singleColorConfig["translucencyStyle"])
					return SpaceTheme(
						style: .solid,
						colors: [color],
						intensityFactor: min(1.0, max(0.0, intensity)),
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
				noiseFactor: 0.0,
				isVibrant: true,
				appearance: nil
			)
		}

		return .default
	}

	private static func parseThemeAppearance(_ raw: Any?) -> String? {
		guard let raw = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
		      !raw.isEmpty else {
			return nil
		}
		if raw == "light" || raw == "dark" {
			return raw
		}
		return nil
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

	// MARK: - JSON Reader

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
}

private extension Optional where Wrapped == Double {
	func orNil(_ fallback: Double?) -> Double? {
		self ?? fallback
	}
}
