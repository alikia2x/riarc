import Foundation

/// Deduplicates an `ImportBundle` against existing workspace items and persistent
/// `import_provenance` rows (with normalized URL fallback). Also supports the
/// `.intoNewSpace(name:)` mode.
enum ImportDeduplicator {
	struct Context {
		let existingProfiles: [ProfileRecord]
		let existingSpaces: [SpaceRecord]
		let existingItems: [SidebarItemRecord]
		let existingSplitGroups: [SplitGroupRecord]?
		let existingProvenance: [ImportProvenanceRecord]
		let baseSpaceSortOrder: Int

		init(
			existingProfiles: [ProfileRecord] = [],
			existingSpaces: [SpaceRecord] = [],
			existingItems: [SidebarItemRecord] = [],
			existingSplitGroups: [SplitGroupRecord]? = nil,
			existingProvenance: [ImportProvenanceRecord] = [],
			baseSpaceSortOrder: Int = 0
		) {
			self.existingProfiles = existingProfiles
			self.existingSpaces = existingSpaces
			self.existingItems = existingItems
			self.existingSplitGroups = existingSplitGroups
			self.existingProvenance = existingProvenance
			self.baseSpaceSortOrder = baseSpaceSortOrder
		}
	}

	struct DeduplicationResult {
		var bundle: ImportBundle
		var skippedCount: Int
	}

	static func apply(
		bundle rawBundle: ImportBundle,
		browser: ImportBrowserKind,
		mode: ImportMode,
		targetProfileID: UUID?,
		context: Context
	) -> DeduplicationResult {
		switch mode {
		case let .intoNewSpace(customName):
			return applyIntoNewSpace(
				bundle: rawBundle,
				browser: browser,
				spaceName: customName,
				targetProfileID: targetProfileID,
				context: context
			)
		case .mergeSkipDuplicates:
			return applyMergeSkipDuplicates(
				bundle: rawBundle,
				browser: browser,
				targetProfileID: targetProfileID,
				context: context
			)
		}
	}

	// MARK: - Mode: Import into New Space

	private static func applyIntoNewSpace(
		bundle rawBundle: ImportBundle,
		browser: ImportBrowserKind,
		spaceName: String?,
		targetProfileID: UUID?,
		context: Context
	) -> DeduplicationResult {
		var bundle = rawBundle
		let resolvedProfileID = targetProfileID
			?? bundle.spaces.first?.profileID
			?? bundle.items.first?.profileID
			?? bundle.archives.first?.profileID
			?? context.existingProfiles.first?.id
			?? bundle.profilePayloads.first(where: { $0.hasData })?.targetProfileID
			?? bundle.profiles.first?.id

		guard let ownerProfileID = resolvedProfileID else {
			return DeduplicationResult(bundle: bundle, skippedCount: 0)
		}

		let trimmedName = spaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		let resolvedSpaceName = trimmedName.isEmpty ? "Imported from \(browser.displayName)" : trimmedName

		let newSpace = SpaceRecord(
			profileID: ownerProfileID,
			name: resolvedSpaceName,
			iconName: bundle.spaces.first?.iconName ?? "tray.and.arrow.down",
			theme: bundle.spaces.first?.theme ?? .default,
			sortOrder: context.baseSpaceSortOrder
		)

		var remappedItems: [SidebarItemRecord] = []
		remappedItems.reserveCapacity(bundle.items.count)
		var pinnedOrder = 0
		var todayOrder = 0

		for var item in bundle.items {
			item.profileID = ownerProfileID
			if item.section == .favorite {
				// In "Import into new Space" mode, place favorites into the new space's pinned section
				// so the existing profile-wide Favorites grid stays untouched.
				item.section = .pinned
				item.spaceID = newSpace.id
				item.parentFolderID = nil
				item.sortOrder = pinnedOrder
				pinnedOrder += 1
			} else if item.section == .pinned {
				item.spaceID = newSpace.id
				if item.parentFolderID == nil {
					item.sortOrder = pinnedOrder
					pinnedOrder += 1
				}
			} else if item.section == .today {
				item.spaceID = newSpace.id
				item.parentFolderID = nil
				item.sortOrder = todayOrder
				todayOrder += 1
			}
			remappedItems.append(item)
		}

		var remappedSplits: [SplitGroupRecord] = []
		for var group in bundle.splitGroups {
			group.profileID = ownerProfileID
			group.spaceID = newSpace.id
			remappedSplits.append(group)
		}

		let oldSpaceIDs = Set(bundle.spaces.map(\.id))
		let wasCollapsed = !bundle.collapsedPinnedSpaceIDs.isDisjoint(with: oldSpaceIDs)
		bundle.collapsedPinnedSpaceIDs = wasCollapsed ? [newSpace.id] : []

		bundle.spaces = [newSpace]
		bundle.items = remappedItems
		bundle.splitGroups = remappedSplits
		bundle.activeSpaceID = newSpace.id
		if let firstActive = bundle.activeItemIDBySpaceID.values.first {
			bundle.activeItemIDBySpaceID = [newSpace.id: firstActive]
		} else {
			bundle.activeItemIDBySpaceID = [:]
		}
		bundle.profiles = resolvedTargetProfiles(
			from: bundle.profiles,
			ownerProfileID: ownerProfileID,
			existingProfiles: context.existingProfiles
		)
		// Keep archives attached to the new space.
		bundle.archives = bundle.archives.map { var a = $0; a.profileID = ownerProfileID; a.spaceID = newSpace.id; return a }
		// Retarget all SDK payloads consistently to the single persisted target profile.
		bundle.profilePayloads = bundle.profilePayloads.map { payload in
			ImportProfilePayload(
				sourceProfileKey: payload.sourceProfileKey,
				sourceProfileDisplayName: payload.sourceProfileDisplayName,
				targetProfileID: ownerProfileID,
				history: payload.history,
				favicons: payload.favicons,
				extensions: payload.extensions,
				searchEngines: payload.searchEngines,
				autofillAddresses: payload.autofillAddresses,
				autofillCards: payload.autofillCards,
				passwords: payload.passwords,
				cookies: payload.cookies,
				categoryFailures: payload.categoryFailures,
				warnings: payload.warnings
			)
		}
		// Tag provenance with the resolved target profile.
		bundle.provenance = bundle.provenance.map { p in
			ImportProvenanceRecord(
				id: p.id,
				sourceBrowser: p.sourceBrowser,
				sourceProfile: p.sourceProfile,
				sourceItemID: p.sourceItemID,
				normalizedURL: p.normalizedURL,
				entityKind: p.entityKind,
				targetID: p.targetID,
				profileID: ownerProfileID,
				importedAt: p.importedAt
			)
		}

		return DeduplicationResult(bundle: bundle, skippedCount: 0)
	}

	// MARK: - Mode: Merge / Skip Duplicates (Default)

	private static func applyMergeSkipDuplicates(
		bundle rawBundle: ImportBundle,
		browser: ImportBrowserKind,
		targetProfileID: UUID?,
		context: Context
	) -> DeduplicationResult {
		var bundle = rawBundle
		var skippedCount = 0

		// When the user explicitly chose a target profile, retarget every entity and payload
		// so merge/skip-duplicates operates inside that profile instead of creating new ones.
		if let targetProfileID {
			bundle.spaces = bundle.spaces.map { var s = $0; s.profileID = targetProfileID; return s }
			bundle.items = bundle.items.map { var i = $0; i.profileID = targetProfileID; return i }
			bundle.splitGroups = bundle.splitGroups.map { var g = $0; g.profileID = targetProfileID; return g }
			bundle.archives = bundle.archives.map { var a = $0; a.profileID = targetProfileID; return a }
			bundle.profilePayloads = bundle.profilePayloads.map { payload in
				ImportProfilePayload(
					sourceProfileKey: payload.sourceProfileKey,
					sourceProfileDisplayName: payload.sourceProfileDisplayName,
					targetProfileID: targetProfileID,
					history: payload.history,
					favicons: payload.favicons,
					extensions: payload.extensions,
					searchEngines: payload.searchEngines,
					autofillAddresses: payload.autofillAddresses,
					autofillCards: payload.autofillCards,
					passwords: payload.passwords,
					cookies: payload.cookies,
					categoryFailures: payload.categoryFailures,
					warnings: payload.warnings
				)
			}
			bundle.provenance = bundle.provenance.map { p in
				ImportProvenanceRecord(
					id: p.id,
					sourceBrowser: p.sourceBrowser,
					sourceProfile: p.sourceProfile,
					sourceItemID: p.sourceItemID,
					normalizedURL: p.normalizedURL,
					entityKind: p.entityKind,
					targetID: p.targetID,
					profileID: targetProfileID,
					importedAt: p.importedAt
				)
			}
			bundle.profiles = resolvedTargetProfiles(
				from: bundle.profiles,
				ownerProfileID: targetProfileID,
				existingProfiles: context.existingProfiles
			)
		}

		// Build provenance lookup sets.
		struct SourceItemKey: Hashable {
			let browser: String
			let profile: String
			let kind: ImportEntityKind
			let sourceItemID: String
		}
		struct URLKey: Hashable {
			let profileID: UUID
			let kind: ImportEntityKind
			let normalizedURL: String
		}

		var seenSourceKeys: Set<SourceItemKey> = []
		var seenURLKeys: Set<URLKey> = []
		var liveProvenanceItemIDs: Set<UUID> = []
		var provenanceFolderTargetBySourceKey: [SourceItemKey: UUID] = [:]
		var provenanceSpaceTargetBySourceKey: [SourceItemKey: UUID] = [:]

		let existingSpaceIDSet = Set(context.existingSpaces.map(\.id))
		let existingSpaceByID = Dictionary(uniqueKeysWithValues: context.existingSpaces.map { ($0.id, $0) })
		let existingItemIDSet = Set(context.existingItems.map(\.id))
		let existingSplitGroupIDSet = context.existingSplitGroups.map { Set($0.map(\.id)) }

		for record in context.existingProvenance {
			let targetUUID = record.targetID.flatMap(UUID.init(uuidString:))
			let isLiveTarget: Bool
			switch record.entityKind {
			case .space:
				isLiveTarget = targetUUID.map { existingSpaceIDSet.contains($0) } ?? (record.targetID == nil)
			case .folder, .pinnedTab, .todayTab, .favorite:
				isLiveTarget = targetUUID.map { existingItemIDSet.contains($0) } ?? (record.targetID == nil)
			case .splitGroup:
				if let splitIDs = existingSplitGroupIDSet {
					isLiveTarget = targetUUID.map { splitIDs.contains($0) } ?? (record.targetID == nil)
				} else {
					isLiveTarget = true
				}
			case .archive:
				isLiveTarget = true
			default:
				isLiveTarget = true
			}
			guard isLiveTarget else { continue }

			if let targetUUID, record.entityKind == .favorite || record.entityKind == .pinnedTab || record.entityKind == .todayTab || record.entityKind == .folder {
				liveProvenanceItemIDs.insert(targetUUID)
			}
			if let srcID = record.sourceItemID, !srcID.isEmpty {
				let key = SourceItemKey(
					browser: record.sourceBrowser,
					profile: record.sourceProfile,
					kind: record.entityKind,
					sourceItemID: srcID
				)
				seenSourceKeys.insert(key)
				if record.entityKind == .folder, let tid = targetUUID {
					provenanceFolderTargetBySourceKey[key] = tid
				} else if record.entityKind == .space, let tid = targetUUID {
					provenanceSpaceTargetBySourceKey[key] = tid
				}
			}
			if let pid = record.profileID, let normURL = record.normalizedURL, !normURL.isEmpty {
				seenURLKeys.insert(URLKey(profileID: pid, kind: record.entityKind, normalizedURL: normURL))
			}
		}

		// Also seed normalized URL fallback from existing workspace items.
		var existingTabURLsByProfileAndSection: [String: Set<String>] = [:]
		var existingFavoriteDedupKeysByProfile: [UUID: Set<String>] = [:]
		var existingSpacesByProfileAndName: [String: SpaceRecord] = [:]

		let arcSpaceProvenanceIDs = Set(
			context.existingProvenance
				.filter { $0.entityKind == .space && $0.sourceBrowser == ImportBrowserKind.arc.rawValue }
				.compactMap { $0.targetID.flatMap(UUID.init(uuidString:)) }
		)
		let hasExistingArcSpaces = !arcSpaceProvenanceIDs.isEmpty
		let earliestArcSpaceCreatedAt = context.existingSpaces
			.filter { arcSpaceProvenanceIDs.contains($0.id) }
			.map(\.createdAt)
			.min()

		// Detect an untouched starter "Personal" space created by WorkspaceStore.bootstrapIfNeeded()
		// so Arc workspace imports replace it cleanly both on fresh import (single starter space)
		// and on re-import over an already Arc-imported workspace where the empty starter remained.
		let untouchedStarterSpaceIDs: Set<UUID> = {
			guard browser == .arc, !bundle.spaces.isEmpty else {
				return []
			}
			let candidateSpaces: [SpaceRecord]
			if context.existingSpaces.count == 1 {
				candidateSpaces = context.existingSpaces
			} else if hasExistingArcSpaces, let earliestArcSpaceCreatedAt {
				candidateSpaces = context.existingSpaces.filter { $0.createdAt <= earliestArcSpaceCreatedAt }
			} else {
				return []
			}
			var ids: Set<UUID> = []
			for space in candidateSpaces {
				let hasProvenance = context.existingProvenance.contains { record in
					record.entityKind == .space && record.targetID.flatMap(UUID.init(uuidString:)) == space.id
				}
				let isStarterAppearance = space.name == "Personal"
					&& space.iconName == "sparkles"
					&& !hasProvenance
				guard isStarterAppearance else { continue }
				let hasSpaceItems = context.existingItems.contains { $0.spaceID == space.id }
				if !hasSpaceItems {
					ids.insert(space.id)
				}
			}
			return ids
		}()
		var replacedStarterSpaceIDs: Set<UUID> = []

		for space in context.existingSpaces {
			if untouchedStarterSpaceIDs.contains(space.id) {
				continue
			}
			let key = "\(space.profileID.uuidString):\(space.name.lowercased())"
			if existingSpacesByProfileAndName[key] == nil {
				existingSpacesByProfileAndName[key] = space
			}
		}

		for item in context.existingItems where item.kind == .tab {
			if let normURL = ImportURLNormalizer.canonicalKey(item.effectiveURL) {
				let bucketKey = "\(item.profileID.uuidString):\(item.section.rawValue)"
				existingTabURLsByProfileAndSection[bucketKey, default: []].insert(normURL)
			}
			if item.section == .favorite,
			   let favKey = ImportURLNormalizer.favoriteComparisonKey(item.effectiveURL) {
				existingFavoriteDedupKeysByProfile[item.profileID, default: []].insert(favKey)
			}
		}

		// Map provenance records by targetID for fast lookup.
		var provByTargetID: [String: ImportProvenanceRecord] = [:]
		for p in bundle.provenance {
			if let tid = p.targetID {
				provByTargetID[tid] = p
			}
		}

		// 1. Deduplicate / reuse existing spaces (and refresh icons/themes/order on Arc re-import).
		var keptSpaces: [SpaceRecord] = []
		var updatedSpacesByID: [UUID: SpaceRecord] = [:]
		var spaceRemap: [UUID: UUID] = [:]
		var orderedArcTargetSpaceIDs: [UUID] = []
		var seenArcTargetSpaceIDs: Set<UUID> = []
		var backfilledSpaceProvenance: [ImportProvenanceRecord] = []

		func recordArcSpaceRefreshIfNeeded(existingSpace: SpaceRecord, incoming: SpaceRecord) {
			guard browser == .arc else { return }
			var updated = updatedSpacesByID[existingSpace.id] ?? existingSpace
			if incoming.iconName != updated.iconName {
				updated.iconName = incoming.iconName
			}
			if incoming.theme != updated.theme {
				updated.theme = incoming.theme
			}
			if updated.iconName != existingSpace.iconName
				|| updated.theme != existingSpace.theme
				|| updated.sortOrder != existingSpace.sortOrder {
				updatedSpacesByID[existingSpace.id] = updated
			}
		}

		for space in bundle.spaces {
			if let prov = provByTargetID[space.id.uuidString],
			   let srcID = prov.sourceItemID {
				let srcKey = SourceItemKey(browser: prov.sourceBrowser, profile: prov.sourceProfile, kind: .space, sourceItemID: srcID)
				if let existingSpaceID = provenanceSpaceTargetBySourceKey[srcKey],
				   let existingSpace = existingSpaceByID[existingSpaceID] {
					spaceRemap[space.id] = existingSpaceID
					recordArcSpaceRefreshIfNeeded(existingSpace: existingSpace, incoming: space)
					if browser == .arc && seenArcTargetSpaceIDs.insert(existingSpaceID).inserted {
						orderedArcTargetSpaceIDs.append(existingSpaceID)
					}
					skippedCount += 1
					continue
				}
			}
			let nameKey = "\(space.profileID.uuidString):\(space.name.lowercased())"
			if let existingSpace = existingSpacesByProfileAndName[nameKey] {
				spaceRemap[space.id] = existingSpace.id
				recordArcSpaceRefreshIfNeeded(existingSpace: existingSpace, incoming: space)
				if let prov = provByTargetID[space.id.uuidString],
				   let srcID = prov.sourceItemID, !srcID.isEmpty {
					let srcKey = SourceItemKey(browser: prov.sourceBrowser, profile: prov.sourceProfile, kind: .space, sourceItemID: srcID)
					if provenanceSpaceTargetBySourceKey[srcKey] == nil {
						backfilledSpaceProvenance.append(
							ImportProvenanceRecord(
								id: prov.id,
								sourceBrowser: prov.sourceBrowser,
								sourceProfile: prov.sourceProfile,
								sourceItemID: prov.sourceItemID,
								normalizedURL: prov.normalizedURL,
								entityKind: prov.entityKind,
								targetID: existingSpace.id.uuidString,
								profileID: existingSpace.profileID,
								importedAt: prov.importedAt
							)
						)
						provenanceSpaceTargetBySourceKey[srcKey] = existingSpace.id
					}
				}
				if browser == .arc && seenArcTargetSpaceIDs.insert(existingSpace.id).inserted {
					orderedArcTargetSpaceIDs.append(existingSpace.id)
				}
				skippedCount += 1
				continue
			}
			keptSpaces.append(space)
			if browser == .arc && seenArcTargetSpaceIDs.insert(space.id).inserted {
				orderedArcTargetSpaceIDs.append(space.id)
			}
		}

		// Replace untouched starter "Personal" space when importing or re-importing Arc spaces
		// so the redundant empty starter space never sits ahead of imported Arc spaces.
		if !untouchedStarterSpaceIDs.isEmpty && !orderedArcTargetSpaceIDs.isEmpty {
			replacedStarterSpaceIDs = untouchedStarterSpaceIDs.subtracting(orderedArcTargetSpaceIDs)
		}

		// Reconcile exact 1:1 Arc Space ordering across both newly imported and matched existing spaces.
		if browser == .arc && !orderedArcTargetSpaceIDs.isEmpty {
			var assignedSortOrderBySpaceID: [UUID: Int] = [:]
			for (index, spaceID) in orderedArcTargetSpaceIDs.enumerated() {
				assignedSortOrderBySpaceID[spaceID] = index
			}

			let trailingExistingSpaces = context.existingSpaces
				.filter { !replacedStarterSpaceIDs.contains($0.id) && assignedSortOrderBySpaceID[$0.id] == nil }
				.sorted { lhs, rhs in
					if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
					if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
					return lhs.id.uuidString < rhs.id.uuidString
				}
			var nextTrailingOrder = orderedArcTargetSpaceIDs.count
			for trailingSpace in trailingExistingSpaces {
				assignedSortOrderBySpaceID[trailingSpace.id] = nextTrailingOrder
				nextTrailingOrder += 1
			}

			for index in keptSpaces.indices {
				if let assigned = assignedSortOrderBySpaceID[keptSpaces[index].id] {
					keptSpaces[index].sortOrder = assigned
				}
			}

			for existingSpace in context.existingSpaces where !replacedStarterSpaceIDs.contains(existingSpace.id) {
				guard let assigned = assignedSortOrderBySpaceID[existingSpace.id] else { continue }
				var updated = updatedSpacesByID[existingSpace.id] ?? existingSpace
				updated.sortOrder = assigned
				if updated.iconName != existingSpace.iconName
					|| updated.theme != existingSpace.theme
					|| updated.sortOrder != existingSpace.sortOrder {
					updatedSpacesByID[existingSpace.id] = updated
				}
			}
		} else if !replacedStarterSpaceIDs.isEmpty {
			let remainingExistingSpaces = context.existingSpaces.filter { !replacedStarterSpaceIDs.contains($0.id) }
			let reindexBase = (remainingExistingSpaces.map(\.sortOrder).max() ?? -1) + 1
			for index in keptSpaces.indices {
				keptSpaces[index].sortOrder = reindexBase + index
			}
		}

		// 2. Deduplicate folders topologically (parents before children) so children can reparent into existing folders.
		var folderRemap: [UUID: UUID] = [:]
		var keptFolders: [SidebarItemRecord] = []
		var droppedItemIDs: Set<UUID> = []

		let sortedFolders = topologicallySortedFolders(bundle.items.filter { $0.kind == .folder })
		for var folder in sortedFolders {
			if let oldSpaceID = folder.spaceID, let mappedSpaceID = spaceRemap[oldSpaceID] {
				folder.spaceID = mappedSpaceID
			}
			if let parentID = folder.parentFolderID, let mappedParentID = folderRemap[parentID] {
				folder.parentFolderID = mappedParentID
			}

			if let prov = provByTargetID[folder.id.uuidString],
			   let srcID = prov.sourceItemID {
				let srcKey = SourceItemKey(browser: prov.sourceBrowser, profile: prov.sourceProfile, kind: .folder, sourceItemID: srcID)
				if let existingFolderID = provenanceFolderTargetBySourceKey[srcKey],
				   existingItemIDSet.contains(existingFolderID) {
					folderRemap[folder.id] = existingFolderID
					droppedItemIDs.insert(folder.id)
					skippedCount += 1
					continue
				}
			}
			// Fallback: match existing folder by (profileID, spaceID, parentFolderID, title).
			if let existingFolder = context.existingItems.first(where: {
				$0.kind == .folder
					&& $0.profileID == folder.profileID
					&& $0.spaceID == folder.spaceID
					&& $0.parentFolderID == folder.parentFolderID
					&& $0.title.caseInsensitiveCompare(folder.title) == .orderedSame
			}) {
				folderRemap[folder.id] = existingFolder.id
				droppedItemIDs.insert(folder.id)
				skippedCount += 1
				continue
			}
			keptFolders.append(folder)
		}

		// 3. Deduplicate tabs using exact provenance ID OR normalized URL fallback.
		var keptTabs: [SidebarItemRecord] = []
		var newURLsAdded: Set<String> = []
		var newFavoriteKeysAdded: [UUID: Set<String>] = [:]
		var keptFolderIDs = Set(keptFolders.map(\.id))
		keptFolderIDs.formUnion(existingItemIDSet)

		for var tab in bundle.items where tab.kind == .tab {
			if let oldSpaceID = tab.spaceID, let mappedSpaceID = spaceRemap[oldSpaceID] {
				tab.spaceID = mappedSpaceID
			}
			if let parentID = tab.parentFolderID, let mappedParentID = folderRemap[parentID] {
				tab.parentFolderID = mappedParentID
			}
			if let parentID = tab.parentFolderID, !keptFolderIDs.contains(parentID) {
				tab.parentFolderID = nil
			}

			let entityKind: ImportEntityKind
			switch tab.section {
			case .favorite: entityKind = .favorite
			case .pinned: entityKind = .pinnedTab
			case .today: entityKind = .todayTab
			}

			var isDuplicate = false
			if let prov = provByTargetID[tab.id.uuidString],
			   let srcID = prov.sourceItemID {
				let srcKey = SourceItemKey(browser: prov.sourceBrowser, profile: prov.sourceProfile, kind: entityKind, sourceItemID: srcID)
				if seenSourceKeys.contains(srcKey) {
					isDuplicate = true
				}
			}

			if !isDuplicate, let normURL = ImportURLNormalizer.canonicalKey(tab.effectiveURL) {
				let urlKey = URLKey(profileID: tab.profileID, kind: entityKind, normalizedURL: normURL)
				let bucketKey = "\(tab.profileID.uuidString):\(tab.section.rawValue)"
				let favKey = (tab.section == .favorite) ? ImportURLNormalizer.favoriteComparisonKey(tab.effectiveURL) : nil
				let favDuplicate = favKey.map { key in
					(existingFavoriteDedupKeysByProfile[tab.profileID]?.contains(key) == true)
						|| (newFavoriteKeysAdded[tab.profileID]?.contains(key) == true)
				} ?? false
				if seenURLKeys.contains(urlKey)
					|| (existingTabURLsByProfileAndSection[bucketKey]?.contains(normURL) == true)
					|| newURLsAdded.contains("\(bucketKey):\(normURL)")
					|| favDuplicate {
					isDuplicate = true
				} else {
					newURLsAdded.insert("\(bucketKey):\(normURL)")
					if let favKey {
						newFavoriteKeysAdded[tab.profileID, default: []].insert(favKey)
					}
				}
			}

			if isDuplicate {
				droppedItemIDs.insert(tab.id)
				skippedCount += 1
				continue
			}

			keptTabs.append(tab)
		}

		// 3b. Deduplicate existing duplicate Favorites in affected profiles on Arc re-import.
		var removedDuplicateItemIDs: Set<UUID> = []
		if browser == .arc && (!bundle.spaces.isEmpty || bundle.items.contains(where: { $0.section == .favorite })) {
			var touchedProfileIDs = Set(bundle.spaces.map(\.profileID))
			touchedProfileIDs.formUnion(bundle.items.map(\.profileID))
			if let targetProfileID {
				touchedProfileIDs.insert(targetProfileID)
			}
			let existingFavoritesByProfile = Dictionary(
				grouping: context.existingItems.filter {
					$0.kind == .tab && $0.section == .favorite && touchedProfileIDs.contains($0.profileID)
				},
				by: \.profileID
			)
			for (_, favorites) in existingFavoritesByProfile where favorites.count > 1 {
				let sorted = favorites.sorted { lhs, rhs in
					let lhsProv = liveProvenanceItemIDs.contains(lhs.id) ? 0 : 1
					let rhsProv = liveProvenanceItemIDs.contains(rhs.id) ? 0 : 1
					if lhsProv != rhsProv { return lhsProv < rhsProv }
					if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
					if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
					return lhs.id.uuidString < rhs.id.uuidString
				}
				var seenKeys: Set<String> = []
				for fav in sorted {
					guard let key = ImportURLNormalizer.favoriteComparisonKey(fav.effectiveURL) else { continue }
					if !seenKeys.insert(key).inserted {
						removedDuplicateItemIDs.insert(fav.id)
					}
				}
			}
		}

		// 4. Reconcile split groups: keep only groups with >= 2 surviving tabs.
		var keptTabCountsByGroup: [UUID: Int] = [:]
		for tab in keptTabs {
			if let gid = tab.splitGroupID {
				keptTabCountsByGroup[gid, default: 0] += 1
			}
		}
		var keptSplitGroups: [SplitGroupRecord] = []
		var validGroupIDs: Set<UUID> = []
		for var group in bundle.splitGroups {
			guard let count = keptTabCountsByGroup[group.id], count >= 2 else { continue }
			if let oldSpaceID = group.spaceID, let mappedSpaceID = spaceRemap[oldSpaceID] {
				group.spaceID = mappedSpaceID
			}
			keptSplitGroups.append(group)
			validGroupIDs.insert(group.id)
		}
		for index in keptTabs.indices {
			if let gid = keptTabs[index].splitGroupID, !validGroupIDs.contains(gid) {
				keptTabs[index].splitGroupID = nil
				keptTabs[index].splitOrder = nil
			}
		}

		// 5. Deduplicate archives by provenance ID or normalized URL (both existing and within this batch).
		let keptSpaceIDs = Set(keptSpaces.map(\.id))
		var keptArchives: [ArchiveRecord] = []
		var newArchiveSourceKeys: Set<SourceItemKey> = []
		var newArchiveURLKeys: Set<URLKey> = []
		for var archive in bundle.archives {
			if let oldSpaceID = archive.spaceID {
				let mappedSpaceID = spaceRemap[oldSpaceID] ?? oldSpaceID
				archive.spaceID = (keptSpaceIDs.contains(mappedSpaceID) || existingSpaceIDSet.contains(mappedSpaceID))
					? mappedSpaceID
					: nil
			}
			var isDup = false
			var currentSourceKey: SourceItemKey?
			if let prov = provByTargetID[archive.id.uuidString],
			   let srcID = prov.sourceItemID {
				let srcKey = SourceItemKey(browser: prov.sourceBrowser, profile: prov.sourceProfile, kind: .archive, sourceItemID: srcID)
				currentSourceKey = srcKey
				if seenSourceKeys.contains(srcKey) || newArchiveSourceKeys.contains(srcKey) {
					isDup = true
				}
			}
			var currentURLKey: URLKey?
			if !isDup, let normURL = ImportURLNormalizer.canonicalKey(archive.url) {
				let urlKey = URLKey(profileID: archive.profileID, kind: .archive, normalizedURL: normURL)
				currentURLKey = urlKey
				if seenURLKeys.contains(urlKey) || newArchiveURLKeys.contains(urlKey) {
					isDup = true
				}
			}
			if isDup {
				skippedCount += 1
			} else {
				if let currentSourceKey { newArchiveSourceKeys.insert(currentSourceKey) }
				if let currentURLKey { newArchiveURLKeys.insert(currentURLKey) }
				keptArchives.append(archive)
			}
		}

		// 6. Keep provenance records only for surviving entities.
		let survivingIDs = Set(keptSpaces.map(\.id.uuidString))
			.union(keptFolders.map(\.id.uuidString))
			.union(keptTabs.map(\.id.uuidString))
			.union(keptSplitGroups.map(\.id.uuidString))
			.union(keptArchives.map(\.id.uuidString))

		let keptProvenance = bundle.provenance.filter { record in
			guard let tid = record.targetID else { return false }
			return survivingIDs.contains(tid)
		} + backfilledSpaceProvenance

		// 7. Remap activeSpaceID, activeItemIDBySpaceID, and collapsedPinnedSpaceIDs.
		bundle.spaces = keptSpaces
		bundle.updatedSpaces = updatedSpacesByID.values.sorted { $0.sortOrder < $1.sortOrder }
		bundle.replacedSpaceIDs = replacedStarterSpaceIDs
		bundle.removedDuplicateItemIDs = removedDuplicateItemIDs
		bundle.items = keptFolders + keptTabs
		bundle.splitGroups = keptSplitGroups
		bundle.archives = keptArchives
		bundle.provenance = keptProvenance
		bundle.duplicateItemsSkipped = skippedCount

		var remappedCollapsed: Set<UUID> = []
		for spaceID in bundle.collapsedPinnedSpaceIDs {
			let resolved = spaceRemap[spaceID] ?? spaceID
			if keptSpaces.contains(where: { $0.id == resolved }) {
				remappedCollapsed.insert(resolved)
			}
		}
		bundle.collapsedPinnedSpaceIDs = remappedCollapsed

		if let activeSpaceID = bundle.activeSpaceID {
			if let mapped = spaceRemap[activeSpaceID] {
				bundle.activeSpaceID = mapped
			} else if !keptSpaces.contains(where: { $0.id == activeSpaceID }) {
				bundle.activeSpaceID = keptSpaces.first?.id ?? spaceRemap.values.first ?? keptTabs.compactMap(\.spaceID).first
			}
		} else {
			bundle.activeSpaceID = keptSpaces.first?.id ?? spaceRemap.values.first ?? keptTabs.compactMap(\.spaceID).first
		}

		var remappedActiveItems: [UUID: UUID] = [:]
		for (spaceID, itemID) in bundle.activeItemIDBySpaceID {
			guard !droppedItemIDs.contains(itemID) else { continue }
			let resolvedSpaceID = spaceRemap[spaceID] ?? spaceID
			if keptSpaces.contains(where: { $0.id == resolvedSpaceID }) || existingSpaceIDSet.contains(resolvedSpaceID) {
				remappedActiveItems[resolvedSpaceID] = itemID
			}
		}
		bundle.activeItemIDBySpaceID = remappedActiveItems

		let referencedProfileIDs = Set(bundle.spaces.map(\.profileID))
			.union(bundle.items.map(\.profileID))
			.union(bundle.archives.map(\.profileID))
			.union(bundle.profilePayloads.filter(\.hasData).map(\.targetProfileID))
		bundle.profiles = bundle.profiles.filter { referencedProfileIDs.contains($0.id) }

		// Note: browser parameter retained for clarity / future per-browser rules.
		_ = browser
		return DeduplicationResult(bundle: bundle, skippedCount: skippedCount)
	}

	private static func resolvedTargetProfiles(
		from profiles: [ProfileRecord],
		ownerProfileID: UUID,
		existingProfiles: [ProfileRecord]
	) -> [ProfileRecord] {
		if existingProfiles.contains(where: { $0.id == ownerProfileID }) {
			return []
		}
		if let matching = profiles.first(where: { $0.id == ownerProfileID }) {
			return [matching]
		}
		if let seed = profiles.first {
			return [
				ProfileRecord(
					id: ownerProfileID,
					engineKey: seed.engineKey,
					name: seed.name,
					sortOrder: seed.sortOrder,
					createdAt: seed.createdAt
				)
			]
		}
		return []
	}

	private static func topologicallySortedFolders(_ folders: [SidebarItemRecord]) -> [SidebarItemRecord] {
		guard folders.count > 1 else { return folders }
		var folderByID: [UUID: SidebarItemRecord] = [:]
		folderByID.reserveCapacity(folders.count)
		for folder in folders {
			folderByID[folder.id] = folder
		}

		var ordered: [SidebarItemRecord] = []
		ordered.reserveCapacity(folders.count)
		var visited: Set<UUID> = []
		var visiting: Set<UUID> = []

		func visit(_ folder: SidebarItemRecord) {
			if visited.contains(folder.id) || visiting.contains(folder.id) {
				return
			}
			visiting.insert(folder.id)
			if let parentID = folder.parentFolderID, let parent = folderByID[parentID] {
				visit(parent)
			}
			visiting.remove(folder.id)
			visited.insert(folder.id)
			ordered.append(folder)
		}

		for folder in folders {
			visit(folder)
		}
		return ordered
	}
}
