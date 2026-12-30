import Foundation

enum BookmarkCategoryFilter {
	private struct ContainerKey: Hashable {
		let spaceID: UUID?
		let section: SidebarSection
		let parentFolderID: UUID?
	}

	static func filter(
		items: [SidebarItemRecord],
		provenance: [ImportProvenanceRecord],
		selectedCategories: Set<ImportCategory>
	) -> (items: [SidebarItemRecord], provenance: [ImportProvenanceRecord]) {
		let hasExplicitSubcategory = selectedCategories.contains(.pinnedTabs)
			|| selectedCategories.contains(.folders)
			|| selectedCategories.contains(.favorites)
			|| selectedCategories.contains(.todayTabs)
		let fallbackUmbrella = !hasExplicitSubcategory && selectedCategories.contains(.spacesAndTabs)
		let wantPinnedTabs = fallbackUmbrella || selectedCategories.contains(.pinnedTabs)
		let wantFolders = fallbackUmbrella || selectedCategories.contains(.folders)
		let wantFavorites = fallbackUmbrella || selectedCategories.contains(.favorites)
		let wantToday = fallbackUmbrella || selectedCategories.contains(.todayTabs)

		guard wantPinnedTabs || wantFolders || wantFavorites || wantToday else {
			return ([], [])
		}

		let keptFolderIDs: Set<UUID> = wantFolders
			? Set(items.compactMap { $0.kind == .folder ? $0.id : nil })
			: []

		var nextSortOrderByContainer: [ContainerKey: Int] = [:]
		var filteredItems: [SidebarItemRecord] = []
		filteredItems.reserveCapacity(items.count)

		for var item in items {
			let shouldKeep: Bool
			switch item.kind {
			case .folder:
				shouldKeep = wantFolders
			case .tab:
				switch item.section {
				case .favorite:
					shouldKeep = wantFavorites
				case .pinned:
					shouldKeep = wantPinnedTabs
				case .today:
					shouldKeep = wantToday
				}
			}
			guard shouldKeep else { continue }

			if let parentID = item.parentFolderID, !keptFolderIDs.contains(parentID) {
				item.parentFolderID = nil
			}
			let key = ContainerKey(
				spaceID: item.spaceID,
				section: item.section,
				parentFolderID: item.parentFolderID
			)
			let sortOrder = nextSortOrderByContainer[key, default: 0]
			nextSortOrderByContainer[key] = sortOrder + 1
			item.sortOrder = sortOrder
			filteredItems.append(item)
		}

		let keptIDStrings = Set(filteredItems.map { $0.id.uuidString })
		let filteredProvenance = provenance.filter { record in
			guard let targetID = record.targetID else { return false }
			return keptIDStrings.contains(targetID)
		}
		return (filteredItems, filteredProvenance)
	}
}

enum HTMLBookmarksImporter {
	struct ParsedBookmarks {
		var items: [SidebarItemRecord]
		var favicons: [ImportedFaviconEntry]
		var provenance: [ImportProvenanceRecord]
	}

	static func buildBundle(
		from url: URL,
		targetProfile: ProfileRecord,
		spaceName: String = "Bookmarks",
		baseSortOrder: Int = 0,
		selectedCategories: Set<ImportCategory> = ImportCategory.allCategories
	) throws -> ImportBundle {
		let data: Data
		do {
			data = try Data(contentsOf: url)
		} catch {
			throw WorkspaceImporterError.malformedData("Unable to read HTML bookmarks at \(url.path): \(error.localizedDescription)")
		}
		let html = String(data: data, encoding: .utf8)
			?? String(data: data, encoding: .isoLatin1)
			?? ""
		return buildBundle(
			fromHTML: html,
			sourceBrowser: ImportBrowserKind.htmlBookmarks.rawValue,
			sourceProfile: url.lastPathComponent,
			targetProfile: targetProfile,
			spaceName: spaceName,
			baseSortOrder: baseSortOrder,
			selectedCategories: selectedCategories
		)
	}

	static func buildBundle(
		fromHTML html: String,
		sourceBrowser: String,
		sourceProfile: String,
		targetProfile: ProfileRecord,
		spaceName: String = "Bookmarks",
		baseSortOrder: Int = 0,
		selectedCategories: Set<ImportCategory> = ImportCategory.allCategories
	) -> ImportBundle {
		let space = SpaceRecord(
			profileID: targetProfile.id,
			name: spaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Bookmarks" : spaceName,
			iconName: "book",
			theme: .default,
			sortOrder: baseSortOrder
		)
		let parsed = parse(
			html: html,
			sourceBrowser: sourceBrowser,
			sourceProfile: sourceProfile,
			profileID: targetProfile.id,
			spaceID: space.id,
			includeFavicons: selectedCategories.contains(.favicons)
		)
		let filtered = BookmarkCategoryFilter.filter(
			items: parsed.items,
			provenance: parsed.provenance,
			selectedCategories: selectedCategories
		)
		var bundle = ImportBundle()
		if !filtered.items.isEmpty {
			bundle.spaces = [space]
			bundle.items = filtered.items
			bundle.activeSpaceID = space.id
			bundle.provenance = filtered.provenance
		}
		if !parsed.favicons.isEmpty && selectedCategories.contains(.favicons) {
			bundle.profilePayloads = [
				ImportProfilePayload(
					sourceProfileKey: sourceProfile,
					sourceProfileDisplayName: spaceName,
					targetProfileID: targetProfile.id,
					favicons: parsed.favicons
				)
			]
		}
		return bundle
	}

	static func parse(
		html: String,
		sourceBrowser: String,
		sourceProfile: String,
		profileID: UUID,
		spaceID: UUID,
		includeFavicons: Bool = true
	) -> ParsedBookmarks {
		var items: [SidebarItemRecord] = []
		var favicons: [ImportedFaviconEntry] = []
		var provenance: [ImportProvenanceRecord] = []

		struct FolderFrame {
			let folderID: UUID?
			var nextSortOrder: Int
		}

		var stack: [FolderFrame] = [FolderFrame(folderID: nil, nextSortOrder: 0)]
		var pendingFolderTitle: String?
		var pendingFolderCreatedAt: Date?

		let tokenPattern = #"<(/?)(DL|H3|A)\b([^>]*)>"#
		guard let tokenRegex = try? NSRegularExpression(pattern: tokenPattern, options: [.caseInsensitive]) else {
			return ParsedBookmarks(items: [], favicons: [], provenance: [])
		}

		let nsHTML = html as NSString
		let matches = tokenRegex.matches(in: html, options: [], range: NSRange(location: 0, length: nsHTML.length))

		for (index, match) in matches.enumerated() {
			let isClosing = nsHTML.substring(with: match.range(at: 1)) == "/"
			let tag = nsHTML.substring(with: match.range(at: 2)).uppercased()
			let rawAttrs = nsHTML.substring(with: match.range(at: 3))

			if tag == "DL" {
				if !isClosing {
					if let folderTitle = pendingFolderTitle {
						let parentID = stack.last?.folderID
						let sortOrder = stack[stack.count - 1].nextSortOrder
						stack[stack.count - 1].nextSortOrder += 1

						let folderID = UUID()
						let folder = SidebarItemRecord(
							id: folderID,
							profileID: profileID,
							spaceID: spaceID,
							parentFolderID: parentID,
							section: .pinned,
							kind: .folder,
							title: folderTitle.isEmpty ? "Untitled Folder" : folderTitle,
							iconName: "folder",
							isCollapsed: false,
							sortOrder: sortOrder,
							createdAt: pendingFolderCreatedAt ?? Date()
						)
						items.append(folder)
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: sourceBrowser,
								sourceProfile: sourceProfile,
								sourceItemID: "folder:\(folderTitle):\(parentID?.uuidString ?? "root")",
								normalizedURL: nil,
								entityKind: .folder,
								targetID: folderID.uuidString,
								profileID: profileID
							)
						)
						stack.append(FolderFrame(folderID: folderID, nextSortOrder: 0))
						pendingFolderTitle = nil
						pendingFolderCreatedAt = nil
					} else {
						// Root <DL> container or untitled list
						stack.append(FolderFrame(folderID: stack.last?.folderID, nextSortOrder: stack.last?.nextSortOrder ?? 0))
					}
				} else {
					if stack.count > 1 {
						let popped = stack.removeLast()
						if popped.folderID == stack.last?.folderID {
							stack[stack.count - 1].nextSortOrder = popped.nextSortOrder
						}
					}
					pendingFolderTitle = nil
					pendingFolderCreatedAt = nil
				}
			} else if tag == "H3" && !isClosing {
				let attrs = parseAttributes(rawAttrs)
				let innerText = extractInnerText(in: nsHTML, after: match, nextMatch: index + 1 < matches.count ? matches[index + 1] : nil)
				pendingFolderTitle = decodeHTMLEntities(innerText).trimmingCharacters(in: .whitespacesAndNewlines)
				pendingFolderCreatedAt = attrs["add_date"].flatMap(parseUnixDate)
			} else if tag == "A" && !isClosing {
				let attrs = parseAttributes(rawAttrs)
				guard let rawHref = attrs["href"],
				      let resolvedURL = WorkspaceImporter.normalizedURL(decodeHTMLEntities(rawHref)) else {
					continue
				}
				let innerText = extractInnerText(in: nsHTML, after: match, nextMatch: index + 1 < matches.count ? matches[index + 1] : nil)
				let title = decodeHTMLEntities(innerText).trimmingCharacters(in: .whitespacesAndNewlines)
				let createdAt = attrs["add_date"].flatMap(parseUnixDate) ?? Date()
				let lastActiveAt = attrs["last_modified"].flatMap(parseUnixDate)

				let parentID = stack.last?.folderID
				let sortOrder = stack[stack.count - 1].nextSortOrder
				stack[stack.count - 1].nextSortOrder += 1

				let item = SidebarItemRecord(
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: parentID,
					section: .pinned,
					kind: .tab,
					title: title.isEmpty ? resolvedURL : title,
					anchorURL: resolvedURL,
					currentURL: nil,
					sortOrder: sortOrder,
					createdAt: createdAt,
					lastActiveAt: lastActiveAt
				)
				items.append(item)
				provenance.append(
					ImportProvenanceRecord(
						sourceBrowser: sourceBrowser,
						sourceProfile: sourceProfile,
						sourceItemID: nil,
						normalizedURL: ImportURLNormalizer.canonicalKey(resolvedURL),
						entityKind: .pinnedTab,
						targetID: item.id.uuidString,
						profileID: profileID
					)
				)

				if includeFavicons, let iconAttr = attrs["icon"],
				   let iconBytes = decodeDataURIImage(decodeHTMLEntities(iconAttr)) {
					favicons.append(ImportedFaviconEntry(pageURL: resolvedURL, iconURL: nil, imageBytes: iconBytes))
				}
			}
		}

		return ParsedBookmarks(items: items, favicons: favicons, provenance: provenance)
	}

	private static func extractInnerText(in nsHTML: NSString, after match: NSTextCheckingResult, nextMatch: NSTextCheckingResult?) -> String {
		let start = match.range.location + match.range.length
		let end = nextMatch?.range.location ?? nsHTML.length
		guard end > start else { return "" }
		let raw = nsHTML.substring(with: NSRange(location: start, length: end - start))
		// Strip trailing closing tags and <DD> descriptions if present.
		if let ddRange = raw.range(of: "<dd", options: [.caseInsensitive]) {
			return String(raw[..<ddRange.lowerBound]).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
		}
		return raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
	}

	private static func parseAttributes(_ raw: String) -> [String: String] {
		var result: [String: String] = [:]
		let pattern = #"([A-Za-z0-9_:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return result }
		let ns = raw as NSString
		for match in regex.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length)) {
			let key = ns.substring(with: match.range(at: 1)).lowercased()
			var value = ""
			for group in 2...4 {
				let r = match.range(at: group)
				if r.location != NSNotFound {
					value = ns.substring(with: r)
					break
				}
			}
			result[key] = value
		}
		return result
	}

	private static func parseUnixDate(_ raw: String) -> Date? {
		guard let seconds = TimeInterval(raw.trimmingCharacters(in: .whitespacesAndNewlines)), seconds > 0 else {
			return nil
		}
		return Date(timeIntervalSince1970: seconds)
	}

	private static func decodeDataURIImage(_ uri: String) -> Data? {
		guard uri.lowercased().hasPrefix("data:image/"),
		      let commaIndex = uri.firstIndex(of: ",") else {
			return nil
		}
		let meta = uri[..<commaIndex].lowercased()
		guard meta.contains(";base64") else { return nil }
		let payload = String(uri[uri.index(after: commaIndex)...])
		return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
	}

	static func decodeHTMLEntities(_ text: String) -> String {
		var output = text
		let named: [(String, String)] = [
			("&amp;", "&"),
			("&lt;", "<"),
			("&gt;", ">"),
			("&quot;", "\""),
			("&#39;", "'"),
			("&apos;", "'"),
			("&nbsp;", " ")
		]
		for (entity, replacement) in named {
			output = output.replacingOccurrences(of: entity, with: replacement)
		}

		// Numeric decimal & hex entities
		let numericPattern = #"&#(x[0-9A-Fa-f]+|[0-9]+);"#
		guard let regex = try? NSRegularExpression(pattern: numericPattern, options: []) else {
			return output
		}
		let ns = output as NSString
		let matches = regex.matches(in: output, options: [], range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else { return output }

		var result = output
		for match in matches.reversed() {
			let token = ns.substring(with: match.range(at: 1))
			let codePoint: UInt32?
			if token.hasPrefix("x") || token.hasPrefix("X") {
				codePoint = UInt32(token.dropFirst(), radix: 16)
			} else {
				codePoint = UInt32(token, radix: 10)
			}
			if let codePoint, let scalar = UnicodeScalar(codePoint),
			   let range = Range(match.range, in: result) {
				result.replaceSubrange(range, with: String(scalar))
			}
		}
		return result
	}
}
