import Foundation

enum SafariImporter {
	// MARK: - Legacy Plan API (Preserved for Existing Callers & Tests)

	static func buildPlan(
		from url: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		mapBookmarksBarToPinned: Bool = false
	) throws -> WorkspaceImportPlan {
		let input = try WorkspaceImporter.resolveInput(url)
		let plistURL = input.isDirectory
			? input.url.appendingPathComponent("Bookmarks.plist", isDirectory: false)
			: input.url

		guard FileManager.default.fileExists(atPath: plistURL.path) else {
			throw WorkspaceImporterError.fileNotFound(plistURL)
		}

		let bundle = try parseBookmarksPlist(
			at: plistURL,
			resolver: resolver,
			baseSortOrder: baseSortOrder,
			mapBookmarksBarToPinned: mapBookmarksBarToPinned,
			selectedSourceProfileKeys: nil,
			recordProvenance: false
		)

		return WorkspaceImportPlan(
			profiles: bundle.profiles,
			spaces: bundle.spaces,
			items: bundle.items,
			activeSpaceID: bundle.activeSpaceID
		)
	}

	// MARK: - Full Direct Safari & Safari Export `.zip` Bundle API

	/// Builds an `ImportBundle` from direct macOS Safari data (including modern
	/// Safari Profiles). Defaults `mapBookmarksBarToPinned` to `true` so Safari's
	/// Bookmarks Bar does not flood RiArc's profile-wide Favorites grid.
	static func buildDirectBundle(
		from safariRootURL: URL,
		profiles selectedProfiles: [DiscoveredBrowserProfile],
		selectedCategories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		mapBookmarksBarToPinned: Bool = true,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		let access = BrowserDiscovery.probeSafariDirectoryAccess(safariRootURL)
		guard access.isAccessible else {
			var blocked = ImportBundle()
			for category in selectedCategories {
				blocked.blockedCategories[category] = access
			}
			return blocked
		}

		var bundle = ImportBundle()
		let wantBookmarks = selectedCategories.contains(.pinnedTabs)
			|| selectedCategories.contains(.folders)
			|| selectedCategories.contains(.favorites)
			|| selectedCategories.contains(.spacesAndTabs)
		let selectedKeys = Set(selectedProfiles.map(\.sourceKey))

		let plistURL = safariRootURL.appendingPathComponent("Bookmarks.plist", isDirectory: false)
		if wantBookmarks && FileManager.default.fileExists(atPath: plistURL.path) {
			try cancellation?.throwIfCancelled()
			bundle = try parseBookmarksPlist(
				at: plistURL,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				mapBookmarksBarToPinned: mapBookmarksBarToPinned,
				selectedSourceProfileKeys: selectedKeys.isEmpty ? nil : selectedKeys,
				selectedCategories: selectedCategories,
				recordProvenance: true
			)
		}

		let wantHistory = selectedCategories.contains(.history)
		let wantFavicons = selectedCategories.contains(.favicons)
		if wantHistory || wantFavicons {
			for sourceProfile in selectedProfiles {
				try cancellation?.throwIfCancelled()
				let targetProfile = resolver.resolve(
					sourceKey: "safari:\(sourceProfile.sourceKey)",
					preferredEngineKey: sourceProfile.isDefault ? "default" : sourceProfile.directoryBasename,
					displayName: sourceProfile.displayName
				)
				var payload = ImportProfilePayload(
					sourceProfileKey: sourceProfile.sourceKey,
					sourceProfileDisplayName: sourceProfile.displayName,
					targetProfileID: targetProfile.id
				)

				if wantHistory {
					let historyURL = sourceProfile.profileDirectoryURL.appendingPathComponent("History.db", isDirectory: false)
					if FileManager.default.fileExists(atPath: historyURL.path) {
						do {
							payload.history = try readHistory(at: historyURL, cancellation: cancellation)
						} catch SQLiteSnapshotError.permissionDenied(_, let isFDA) {
							bundle.blockedCategories[.history] = isFDA ? .fullDiskAccessRequired : .permissionDenied("History.db is not readable.")
						} catch is CancellationError {
							throw CancellationError()
						} catch {
							payload.categoryFailures[.history] = .failed(error.localizedDescription)
							bundle.warnings.append("Failed to read Safari history for \(sourceProfile.displayName): \(error.localizedDescription)")
						}
					}
				}

				if wantFavicons {
					let faviconDir = sourceProfile.profileDirectoryURL.appendingPathComponent("Favicon Cache", isDirectory: true)
					if FileManager.default.fileExists(atPath: faviconDir.appendingPathComponent("favicons.db").path) {
						do {
							payload.favicons = try readFavicons(in: faviconDir, cancellation: cancellation)
						} catch SQLiteSnapshotError.permissionDenied(_, let isFDA) {
							bundle.blockedCategories[.favicons] = isFDA ? .fullDiskAccessRequired : .permissionDenied("favicons.db is not readable.")
						} catch is CancellationError {
							throw CancellationError()
						} catch {
							payload.categoryFailures[.favicons] = .failed(error.localizedDescription)
							bundle.warnings.append("Failed to read Safari favicons for \(sourceProfile.displayName): \(error.localizedDescription)")
						}
					}
				}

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

	/// Builds an `ImportBundle` from a Safari Export `.zip` archive containing any
	/// combination of `Bookmarks.html` / `Bookmarks.plist` / `Bookmarks.json`,
	/// `History.json`, `PaymentCards.json`, and `Extensions.json`.
	static func buildExportZipBundle(
		from zipURL: URL,
		selectedCategories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		mapBookmarksBarToPinned: Bool = true,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		try cancellation?.throwIfCancelled()
		let entries = try SafariArchiveReader.readAllEntries(in: zipURL)
		let targetProfile = resolver.resolve(
			sourceKey: "safari-export:\(zipURL.lastPathComponent)",
			preferredEngineKey: "default",
			displayName: "Default"
		)

		var bundle = ImportBundle()
		var payload = ImportProfilePayload(
			sourceProfileKey: zipURL.lastPathComponent,
			sourceProfileDisplayName: "Safari Export",
			targetProfileID: targetProfile.id
		)

		let wantBookmarks = selectedCategories.contains(.pinnedTabs)
			|| selectedCategories.contains(.folders)
			|| selectedCategories.contains(.favorites)
			|| selectedCategories.contains(.spacesAndTabs)

		for (entryName, data) in entries.sorted(by: { $0.key < $1.key }) {
			try cancellation?.throwIfCancelled()
			let lower = (entryName as NSString).lastPathComponent.lowercased()

			if wantBookmarks && lower == "bookmarks.html" {
				let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
				let htmlBundle = HTMLBookmarksImporter.buildBundle(
					fromHTML: html,
					sourceBrowser: ImportBrowserKind.safariExport.rawValue,
					sourceProfile: zipURL.lastPathComponent,
					targetProfile: targetProfile,
					spaceName: "Safari",
					baseSortOrder: baseSortOrder,
					selectedCategories: selectedCategories
				)
				bundle.spaces.append(contentsOf: htmlBundle.spaces)
				bundle.items.append(contentsOf: htmlBundle.items)
				bundle.provenance.append(contentsOf: htmlBundle.provenance)
				if bundle.activeSpaceID == nil { bundle.activeSpaceID = htmlBundle.activeSpaceID }
				if let htmlPayload = htmlBundle.profilePayloads.first {
					payload.favicons.append(contentsOf: htmlPayload.favicons)
				}
			} else if wantBookmarks && lower == "bookmarks.plist" {
				let tempFile = FileManager.default.temporaryDirectory
					.appendingPathComponent("riarc-safari-export-\(UUID().uuidString).plist")
				defer { try? FileManager.default.removeItem(at: tempFile) }
				try data.write(to: tempFile)
				let plistBundle = try parseBookmarksPlist(
					at: tempFile,
					resolver: resolver,
					baseSortOrder: baseSortOrder,
					mapBookmarksBarToPinned: mapBookmarksBarToPinned,
					selectedSourceProfileKeys: nil,
					selectedCategories: selectedCategories,
					recordProvenance: true
				)
				bundle.spaces.append(contentsOf: plistBundle.spaces)
				bundle.items.append(contentsOf: plistBundle.items)
				bundle.provenance.append(contentsOf: plistBundle.provenance)
				if bundle.activeSpaceID == nil { bundle.activeSpaceID = plistBundle.activeSpaceID }
			} else if (selectedCategories.contains(.pinnedTabs)
				|| (selectedCategories.contains(.spacesAndTabs)
					&& !selectedCategories.contains(.folders)
					&& !selectedCategories.contains(.favorites))) && lower == "bookmarks.json" {
				let parsed = parseSafariExportBookmarksJSON(
					data: data,
					sourceProfile: zipURL.lastPathComponent,
					profileID: targetProfile.id,
					sortOrder: baseSortOrder
				)
				if let space = parsed.space, !parsed.items.isEmpty {
					bundle.spaces.append(space)
					bundle.items.append(contentsOf: parsed.items)
					bundle.provenance.append(contentsOf: parsed.provenance)
					if bundle.activeSpaceID == nil { bundle.activeSpaceID = space.id }
				}
			} else if selectedCategories.contains(.history) && lower == "history.json" {
				payload.history.append(contentsOf: parseSafariExportHistoryJSON(data: data))
			} else if selectedCategories.contains(.autofill) && (lower == "paymentcards.json" || lower == "payment cards.json") {
				let cardsResult = parseSafariExportPaymentCardsJSON(data: data)
				payload.autofillCards.append(contentsOf: cardsResult.cards)
				bundle.warnings.append(contentsOf: cardsResult.warnings)
			} else if selectedCategories.contains(.extensions) && lower == "extensions.json" {
				let extWarnings = parseSafariExportExtensionsJSON(data: data)
				bundle.warnings.append(contentsOf: extWarnings)
			}
		}

		bundle.profilePayloads = [payload]
		bundle.profiles = resolver.filterCreatedProfiles(
			referencedBy: bundle.spaces,
			items: bundle.items,
			archives: bundle.archives,
			profilePayloads: bundle.profilePayloads
		)
		return bundle
	}

	// MARK: - Modern Safari Profile Discovery

	static func discoverModernProfiles(in safariRootURL: URL) -> [DiscoveredBrowserProfile] {
		let fm = FileManager.default
		var profiles: [DiscoveredBrowserProfile] = []
		var seenKeys: Set<String> = []

		// 1. Check ~/Library/Safari/Profiles/<UUID> subdirectories.
		let profilesDir = safariRootURL.appendingPathComponent("Profiles", isDirectory: true)
		if let entries = try? fm.contentsOfDirectory(
			at: profilesDir,
			includingPropertiesForKeys: [.isDirectoryKey],
			options: [.skipsHiddenFiles]
		) {
			for entry in entries {
				guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
				let key = entry.lastPathComponent
				var cats: Set<ImportCategory> = []
				if fm.fileExists(atPath: entry.appendingPathComponent("History.db").path) {
					cats.insert(.history)
				}
				if fm.fileExists(atPath: entry.appendingPathComponent("Favicon Cache/favicons.db").path) {
					cats.insert(.favicons)
				}
				if fm.fileExists(atPath: entry.appendingPathComponent("Bookmarks.plist").path) {
					cats.insert(.pinnedTabs)
					cats.insert(.folders)
				}
				if !cats.isEmpty && seenKeys.insert(key).inserted {
					profiles.append(
						DiscoveredBrowserProfile(
							sourceBrowser: .safari,
							sourceKey: key,
							directoryBasename: key,
							displayName: key,
							profileDirectoryURL: entry,
							userDataRootURL: safariRootURL,
							availableCategories: cats,
							isDefault: false
						)
					)
				}
			}
		}

		// 2. Also inspect Bookmarks.plist for named Safari profile bookmark lists.
		let plistURL = safariRootURL.appendingPathComponent("Bookmarks.plist", isDirectory: false)
		if let data = try? Data(contentsOf: plistURL),
		   let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
		   let topChildren = root["Children"] as? [[String: Any]] {
			for child in topChildren {
				if let profileID = child["ProfileIdentifier"] as? String ?? child["CustomRootBookmarkListProfileIdentifier"] as? String,
				   !profileID.isEmpty,
				   profileID.lowercased() != "default",
				   seenKeys.insert(profileID).inserted {
					let rawTitle = (child["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
					let displayName = rawTitle.isEmpty ? profileID : rawTitle
					profiles.append(
						DiscoveredBrowserProfile(
							sourceBrowser: .safari,
							sourceKey: profileID,
							directoryBasename: profileID,
							displayName: displayName,
							profileDirectoryURL: safariRootURL.appendingPathComponent("Profiles/\(profileID)", isDirectory: true),
							userDataRootURL: safariRootURL,
							availableCategories: [.pinnedTabs, .folders],
							isDefault: false
						)
					)
				}
			}
		}

		return profiles
	}

	// MARK: - Safari History (`History.db`)

	static func readHistory(at historyDBURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedHistoryEntry] {
		try SQLiteSnapshotReader.withSnapshot(of: historyDBURL, isSafariProtectedPath: true) { reader in
			guard reader.hasTable("history_items") else { return [] }
			var entries: [ImportedHistoryEntry] = []

			if reader.hasTable("history_visits") {
				let sql = """
				SELECT i.url, v.title, v.visit_time, i.visit_count
				FROM history_visits v
				JOIN history_items i ON i.id = v.history_item
				ORDER BY v.visit_time DESC;
				"""
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					guard let url = SQLiteSnapshotReader.string(stmt, index: 0),
					      ImportURLNormalizer.isImportableWebURL(url) else { return }
					let title = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let cocoaSeconds = SQLiteSnapshotReader.double(stmt, index: 2)
					let unixMicros = ImportTimeConverter.unixMicrosFromCocoaSeconds(cocoaSeconds)
					guard unixMicros > 0 else { return }
					let visitCount = max(1, SQLiteSnapshotReader.int32(stmt, index: 3))
					entries.append(
						ImportedHistoryEntry(
							url: url,
							title: title,
							visitTimeUS: unixMicros,
							visitCount: visitCount,
							typedCount: 0,
							hidden: false
						)
					)
				}
			}
			return entries
		}
	}

	static func countHistory(at historyDBURL: URL) -> Int {
		guard FileManager.default.fileExists(atPath: historyDBURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: historyDBURL, isSafariProtectedPath: true) { reader in
			if reader.hasTable("history_visits") {
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM history_visits;") ?? 0)
			}
			return 0
		}) ?? 0
	}

	// MARK: - Safari Favicons (`Favicon Cache/favicons.db`)

	static func readFavicons(in faviconCacheDir: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedFaviconEntry] {
		let dbURL = faviconCacheDir.appendingPathComponent("favicons.db", isDirectory: false)
		guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }
		let imagesDir = faviconCacheDir.appendingPathComponent("favicons", isDirectory: true)

		return try SQLiteSnapshotReader.withSnapshot(of: dbURL, isSafariProtectedPath: true) { reader in
			guard reader.hasTable("page_url"), reader.hasTable("icon_info") else { return [] }
			var iconInfoByUUID: [String: String] = [:]
			try reader.query("SELECT uuid, url FROM icon_info;") { stmt in
				if let uuid = SQLiteSnapshotReader.string(stmt, index: 0),
				   let url = SQLiteSnapshotReader.string(stmt, index: 1) {
					iconInfoByUUID[uuid] = url
				}
			}

			var entries: [ImportedFaviconEntry] = []
			var seenPages: Set<String> = []
			try reader.query("SELECT url, uuid FROM page_url;") { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				guard let pageURL = SQLiteSnapshotReader.string(stmt, index: 0),
				      let uuid = SQLiteSnapshotReader.string(stmt, index: 1),
				      ImportURLNormalizer.isImportableWebURL(pageURL),
				      seenPages.insert(pageURL).inserted else { return }

				let imageCandidates = [
					imagesDir.appendingPathComponent(uuid),
					imagesDir.appendingPathComponent("\(uuid).png"),
					imagesDir.appendingPathComponent("\(uuid).ico")
				]
				guard let imageURL = imageCandidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
				      let bytes = try? Data(contentsOf: imageURL), !bytes.isEmpty else {
					return
				}
				entries.append(
					ImportedFaviconEntry(
						pageURL: pageURL,
						iconURL: iconInfoByUUID[uuid],
						imageBytes: bytes
					)
				)
			}
			return entries
		}
	}

	// MARK: - Safari Bookmarks.plist Parser

	private static func parseBookmarksPlist(
		at plistURL: URL,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		mapBookmarksBarToPinned: Bool,
		selectedSourceProfileKeys: Set<String>?,
		selectedCategories: Set<ImportCategory>? = nil,
		recordProvenance: Bool
	) throws -> ImportBundle {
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

		var bundle = ImportBundle()
		var nextSortOrder = baseSortOrder

		let defaultProfile = resolver.resolve(
			sourceKey: "safari:default",
			preferredEngineKey: "default",
			displayName: "Default"
		)

		let safariSpace = SpaceRecord(
			profileID: defaultProfile.id,
			name: "Safari",
			iconName: "safari",
			theme: .default,
			sortOrder: nextSortOrder,
			activeItemID: nil,
			createdAt: Date()
		)
		nextSortOrder += 1

		var defaultItems: [SidebarItemRecord] = []
		var pinnedSortOrder = 0
		let includeDefault = selectedSourceProfileKeys?.contains("default") ?? true

		let topChildren = root["Children"] as? [[String: Any]] ?? []
		for child in topChildren {
			let bookmarkType = child["WebBookmarkType"] as? String
			if bookmarkType == "WebBookmarkTypeProxy" {
				continue
			}

			// Handle modern macOS Safari Profile sections if tagged with a non-default ProfileIdentifier.
			if let profileID = (child["ProfileIdentifier"] as? String)
				?? (child["CustomRootBookmarkListProfileIdentifier"] as? String),
			   !profileID.isEmpty,
			   profileID.lowercased() != "default" {
				if let selectedSourceProfileKeys, !selectedSourceProfileKeys.contains(profileID) {
					continue
				}
				let rawTitle = (child["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let displayName = rawTitle.isEmpty ? profileID : rawTitle
				let targetProfile = resolver.resolve(
					sourceKey: "safari:\(profileID)",
					preferredEngineKey: profileID,
					displayName: displayName
				)
				let profileSpace = SpaceRecord(
					profileID: targetProfile.id,
					name: displayName,
					iconName: "safari",
					theme: .default,
					sortOrder: nextSortOrder
				)
				var profileItems: [SidebarItemRecord] = []
				var profileProvenance: [ImportProvenanceRecord] = []
				var profOrder = 0
				let nestedChildren = child["Children"] as? [[String: Any]] ?? []
				for entry in nestedChildren {
					appendSafariBookmarkNode(
						entry,
						profileID: targetProfile.id,
						spaceID: profileSpace.id,
						sourceProfileKey: profileID,
						mapBookmarksBarToPinned: mapBookmarksBarToPinned,
						resolver: resolver,
						pinnedSortOrder: &profOrder,
						recordProvenance: recordProvenance,
						items: &profileItems,
						provenance: &profileProvenance
					)
				}
				if let selectedCategories {
					let filtered = BookmarkCategoryFilter.filter(
						items: profileItems,
						provenance: profileProvenance,
						selectedCategories: selectedCategories
					)
					profileItems = filtered.items
					profileProvenance = filtered.provenance
				}
				if !profileItems.isEmpty {
					if profileItems.contains(where: { $0.spaceID == profileSpace.id }) {
						bundle.spaces.append(profileSpace)
						if bundle.activeSpaceID == nil { bundle.activeSpaceID = profileSpace.id }
						nextSortOrder += 1
					}
					bundle.items.append(contentsOf: profileItems)
					bundle.provenance.append(contentsOf: profileProvenance)
				}
				continue
			}

			guard includeDefault else { continue }
			appendSafariBookmarkNode(
				child,
				profileID: defaultProfile.id,
				spaceID: safariSpace.id,
				sourceProfileKey: "default",
				mapBookmarksBarToPinned: mapBookmarksBarToPinned,
				resolver: resolver,
				pinnedSortOrder: &pinnedSortOrder,
				recordProvenance: recordProvenance,
				items: &defaultItems,
				provenance: &bundle.provenance
			)
		}

		if let selectedCategories {
			let existingProfileIDs = Set(bundle.items.map { $0.id.uuidString })
			let defaultProvenance = bundle.provenance.filter { record in
				guard let targetID = record.targetID else { return false }
				return !existingProfileIDs.contains(targetID)
			}
			let otherProvenance = bundle.provenance.filter { record in
				guard let targetID = record.targetID else { return false }
				return existingProfileIDs.contains(targetID)
			}
			let filtered = BookmarkCategoryFilter.filter(
				items: defaultItems,
				provenance: defaultProvenance,
				selectedCategories: selectedCategories
			)
			defaultItems = filtered.items
			bundle.provenance = otherProvenance + filtered.provenance
		}

		if !defaultItems.isEmpty {
			if defaultItems.contains(where: { $0.spaceID == safariSpace.id }) {
				bundle.spaces.insert(safariSpace, at: 0)
				bundle.activeSpaceID = safariSpace.id
			}
			bundle.items.insert(contentsOf: defaultItems, at: 0)
		}
		bundle.profiles = resolver.filterCreatedProfiles(referencedBy: bundle.spaces, items: bundle.items)
		return bundle
	}

	private static func appendSafariBookmarkNode(
		_ child: [String: Any],
		profileID: UUID,
		spaceID: UUID,
		sourceProfileKey: String,
		mapBookmarksBarToPinned: Bool,
		resolver: ProfileImportResolver,
		pinnedSortOrder: inout Int,
		recordProvenance: Bool,
		items: inout [SidebarItemRecord],
		provenance: inout [ImportProvenanceRecord]
	) {
		let bookmarkType = child["WebBookmarkType"] as? String
		if bookmarkType == "WebBookmarkTypeProxy" { return }

		if bookmarkType == "WebBookmarkTypeList" {
			let title = (child["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let nestedChildren = child["Children"] as? [[String: Any]] ?? []

			if title == "Favorites" || title == "BookmarksBar" {
				for entry in nestedChildren {
					let entryType = entry["WebBookmarkType"] as? String
					if entryType == "WebBookmarkTypeProxy" {
						continue
					} else if entryType == "WebBookmarkTypeLeaf" {
						let targetSection: SidebarSection = mapBookmarksBarToPinned ? .pinned : .favorite
						let targetSpaceID: UUID? = mapBookmarksBarToPinned ? spaceID : nil
						let nextOrder: Int
						if mapBookmarksBarToPinned {
							nextOrder = pinnedSortOrder
							pinnedSortOrder += 1
						} else {
							nextOrder = resolver.allocateFavoriteSortOrder(for: profileID)
						}
						if let record = makeLeafRecord(
							entry,
							profileID: profileID,
							spaceID: targetSpaceID,
							parentFolderID: nil,
							section: targetSection,
							sortOrder: nextOrder
						) {
							items.append(record)
							if recordProvenance {
								provenance.append(
									ImportProvenanceRecord(
										sourceBrowser: ImportBrowserKind.safari.rawValue,
										sourceProfile: sourceProfileKey,
										sourceItemID: entry["WebBookmarkUUID"] as? String,
										normalizedURL: ImportURLNormalizer.canonicalKey(record.effectiveURL),
										entityKind: targetSection == .favorite ? .favorite : .pinnedTab,
										targetID: record.id.uuidString,
										profileID: profileID
									)
								)
							}
						}
					} else if entryType == "WebBookmarkTypeList" {
						collectPinnedList(
							entry,
							profileID: profileID,
							spaceID: spaceID,
							parentFolderID: nil,
							sourceProfileKey: sourceProfileKey,
							recordProvenance: recordProvenance,
							sortOrder: &pinnedSortOrder,
							into: &items,
							provenance: &provenance
						)
					}
				}
			} else {
				collectPinnedList(
					child,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: nil,
					sourceProfileKey: sourceProfileKey,
					recordProvenance: recordProvenance,
					sortOrder: &pinnedSortOrder,
					into: &items,
					provenance: &provenance
				)
			}
		} else if bookmarkType == "WebBookmarkTypeLeaf" {
			if let pinned = makeLeafRecord(
				child,
				profileID: profileID,
				spaceID: spaceID,
				parentFolderID: nil,
				section: .pinned,
				sortOrder: pinnedSortOrder
			) {
				items.append(pinned)
				if recordProvenance {
					provenance.append(
						ImportProvenanceRecord(
							sourceBrowser: ImportBrowserKind.safari.rawValue,
							sourceProfile: sourceProfileKey,
							sourceItemID: child["WebBookmarkUUID"] as? String,
							normalizedURL: ImportURLNormalizer.canonicalKey(pinned.effectiveURL),
							entityKind: .pinnedTab,
							targetID: pinned.id.uuidString,
							profileID: profileID
						)
					)
				}
				pinnedSortOrder += 1
			}
		}
	}

	private static func collectPinnedList(
		_ listNode: [String: Any],
		profileID: UUID,
		spaceID: UUID,
		parentFolderID: UUID?,
		sourceProfileKey: String,
		recordProvenance: Bool,
		sortOrder: inout Int,
		into output: inout [SidebarItemRecord],
		provenance: inout [ImportProvenanceRecord]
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
		var childProv: [ImportProvenanceRecord] = []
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
					sourceProfileKey: sourceProfileKey,
					recordProvenance: recordProvenance,
					sortOrder: &childSortOrder,
					into: &childItems,
					provenance: &childProv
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
					if recordProvenance {
						childProv.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.safari.rawValue,
								sourceProfile: sourceProfileKey,
								sourceItemID: child["WebBookmarkUUID"] as? String,
								normalizedURL: ImportURLNormalizer.canonicalKey(leaf.effectiveURL),
								entityKind: .pinnedTab,
								targetID: leaf.id.uuidString,
								profileID: profileID
							)
						)
					}
					childSortOrder += 1
				}
			}
		}

		guard !childItems.isEmpty else { return }
		output.append(folder)
		output.append(contentsOf: childItems)
		if recordProvenance {
			provenance.append(
				ImportProvenanceRecord(
					sourceBrowser: ImportBrowserKind.safari.rawValue,
					sourceProfile: sourceProfileKey,
					sourceItemID: listNode["WebBookmarkUUID"] as? String,
					normalizedURL: nil,
					entityKind: .folder,
					targetID: folderID.uuidString,
					profileID: profileID
				)
			)
			provenance.append(contentsOf: childProv)
		}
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

	// MARK: - Safari Export JSON Parsers

	private static func parseSafariExportBookmarksJSON(
		data: Data,
		sourceProfile: String,
		profileID: UUID,
		sortOrder: Int
	) -> (space: SpaceRecord?, items: [SidebarItemRecord], provenance: [ImportProvenanceRecord]) {
		guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let rawItems = root["bookmarks"] as? [[String: Any]] ?? root["items"] as? [[String: Any]] else {
			return (nil, [], [])
		}
		let space = SpaceRecord(profileID: profileID, name: "Safari", iconName: "safari", sortOrder: sortOrder)
		var items: [SidebarItemRecord] = []
		var provenance: [ImportProvenanceRecord] = []
		var order = 0
		for entry in rawItems {
			guard let url = WorkspaceImporter.normalizedURL(entry["url"] as? String) else { continue }
			let title = ((entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? url
			let tab = SidebarItemRecord(
				profileID: profileID,
				spaceID: space.id,
				section: .pinned,
				kind: .tab,
				title: title,
				anchorURL: url,
				sortOrder: order
			)
			items.append(tab)
			provenance.append(
				ImportProvenanceRecord(
					sourceBrowser: ImportBrowserKind.safariExport.rawValue,
					sourceProfile: sourceProfile,
					sourceItemID: entry["id"] as? String,
					normalizedURL: ImportURLNormalizer.canonicalKey(url),
					entityKind: .pinnedTab,
					targetID: tab.id.uuidString,
					profileID: profileID
				)
			)
			order += 1
		}
		return (items.isEmpty ? nil : space, items, provenance)
	}

	private static func parseSafariExportHistoryJSON(data: Data) -> [ImportedHistoryEntry] {
		guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let list = root["history"] as? [[String: Any]] else {
			return []
		}
		var entries: [ImportedHistoryEntry] = []
		for item in list {
			guard let url = item["url"] as? String,
			      ImportURLNormalizer.isImportableWebURL(url) else { continue }
			let title = (item["title"] as? String) ?? ""
			let timeUS: Int64
			if let usec = item["time_usec"] as? Int64 {
				timeUS = usec
			} else if let usecDouble = item["time_usec"] as? Double {
				timeUS = Int64(usecDouble)
			} else if let lastVisit = item["last_visit_time"] as? Double {
				timeUS = Int64((lastVisit * 1_000_000.0).rounded())
			} else {
				continue
			}
			guard timeUS > 0 else { continue }
			let visitCount = Int32((item["visit_count"] as? Int) ?? 1)
			entries.append(
				ImportedHistoryEntry(url: url, title: title, visitTimeUS: timeUS, visitCount: max(1, visitCount))
			)
		}
		return entries
	}

	private static func parseSafariExportPaymentCardsJSON(data: Data) -> (cards: [ImportedAutofillCard], warnings: [String]) {
		guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let list = root["payment_cards"] as? [[String: Any]] ?? root["cards"] as? [[String: Any]] else {
			return ([], [])
		}
		var cards: [ImportedAutofillCard] = []
		var maskedSkipped = 0
		for item in list {
			let name = (item["card_holder_name"] as? String) ?? (item["name_on_card"] as? String) ?? ""
			let rawNumber = (item["card_number"] as? String) ?? (item["number"] as? String) ?? ""
			let digits = rawNumber.filter(\.isNumber)
			let expMonth = Int32((item["expiration_month"] as? Int) ?? (item["card_expiration_month"] as? Int) ?? 0)
			let expYear = Int32((item["expiration_year"] as? Int) ?? (item["card_expiration_year"] as? Int) ?? 0)
			let nickname = (item["nickname"] as? String) ?? (item["card_name"] as? String) ?? ""
			if digits.count >= 12 && digits.count <= 19 {
				cards.append(
					ImportedAutofillCard(
						nameOnCard: name,
						cardNumber: digits,
						expirationMonth: expMonth,
						expirationYear: expYear,
						nickname: nickname
					)
				)
			} else {
				maskedSkipped += 1
			}
		}
		var warnings: [String] = []
		if maskedSkipped > 0 {
			warnings.append("Skipped \(maskedSkipped) masked Safari payment card entries without full card numbers.")
		}
		return (cards, warnings)
	}

	private static func parseSafariExportExtensionsJSON(data: Data) -> [String] {
		guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let list = root["extensions"] as? [[String: Any]] else {
			return []
		}
		let names = list.compactMap { ($0["name"] as? String) ?? ($0["display_name"] as? String) }
		guard !names.isEmpty else { return [] }
		return ["Detected \(names.count) Safari extension(s) in export (\(names.prefix(5).joined(separator: ", "))). Safari extensions cannot be auto-installed from the Chrome Web Store."]
	}
}
