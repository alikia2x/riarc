import Foundation

enum FirefoxImporter {
	static func buildBundle(
		from profiles: [DiscoveredBrowserProfile],
		selectedCategories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		cancellation: ImportCancellationToken? = nil
	) throws -> ImportBundle {
		var bundle = ImportBundle()
		var nextSpaceSortOrder = baseSortOrder
		let wantBookmarks = selectedCategories.contains(.pinnedTabs) || selectedCategories.contains(.folders)

		for profile in profiles {
			try cancellation?.throwIfCancelled()
			let targetProfile = resolver.resolve(
				sourceKey: "firefox:\(profile.sourceKey)",
				preferredEngineKey: profile.isDefault ? "default" : profile.sourceKey,
				displayName: profile.displayName
			)

			var payload = ImportProfilePayload(
				sourceProfileKey: profile.sourceKey,
				sourceProfileDisplayName: profile.displayName,
				targetProfileID: targetProfile.id
			)

			let placesURL = profile.profileDirectoryURL.appendingPathComponent("places.sqlite", isDirectory: false)
			if wantBookmarks && FileManager.default.fileExists(atPath: placesURL.path) {
				let space = SpaceRecord(
					profileID: targetProfile.id,
					name: profile.isDefault ? "Firefox" : profile.displayName,
					iconName: "flame",
					theme: .default,
					sortOrder: nextSpaceSortOrder
				)
				let parsed = try readBookmarks(
					placesURL: placesURL,
					sourceProfile: profile.sourceKey,
					profileID: targetProfile.id,
					spaceID: space.id,
					cancellation: cancellation
				)
				if !parsed.items.isEmpty {
					bundle.spaces.append(space)
					bundle.items.append(contentsOf: parsed.items)
					bundle.provenance.append(contentsOf: parsed.provenance)
					if bundle.activeSpaceID == nil {
						bundle.activeSpaceID = space.id
					}
					nextSpaceSortOrder += 1
				}
			}

			if selectedCategories.contains(.history) && FileManager.default.fileExists(atPath: placesURL.path) {
				payload.history = (try? readHistory(placesURL: placesURL, cancellation: cancellation)) ?? []
			}

			if selectedCategories.contains(.favicons) {
				let faviconsURL = profile.profileDirectoryURL.appendingPathComponent("favicons.sqlite", isDirectory: false)
				if FileManager.default.fileExists(atPath: faviconsURL.path) {
					payload.favicons = (try? readFavicons(faviconsURL: faviconsURL, cancellation: cancellation)) ?? []
				}
			}

			if selectedCategories.contains(.cookies) {
				let cookiesURL = profile.profileDirectoryURL.appendingPathComponent("cookies.sqlite", isDirectory: false)
				if FileManager.default.fileExists(atPath: cookiesURL.path) {
					payload.cookies = (try? readCookies(cookiesURL: cookiesURL, cancellation: cancellation)) ?? []
				}
			}

			if selectedCategories.contains(.autofill) {
				let formHistory = readAutofill(in: profile.profileDirectoryURL)
				payload.autofillAddresses = formHistory.addresses
				payload.autofillCards = formHistory.cards
			}

			bundle.profilePayloads.append(payload)
		}

		bundle.profiles = resolver.filterCreatedProfiles(referencedBy: bundle.spaces, items: bundle.items)
		return bundle
	}

	// MARK: - Bookmarks (`places.sqlite`)

	private static func readBookmarks(
		placesURL: URL,
		sourceProfile: String,
		profileID: UUID,
		spaceID: UUID,
		cancellation: ImportCancellationToken?
	) throws -> (items: [SidebarItemRecord], provenance: [ImportProvenanceRecord]) {
		struct BookmarkRow {
			let id: Int64
			let type: Int32 // 1 = bookmark, 2 = folder, 3 = separator
			let parent: Int64
			let position: Int32
			let title: String
			let url: String?
			let dateAddedUS: Int64
			let lastModifiedUS: Int64
		}

		return try SQLiteSnapshotReader.withSnapshot(of: placesURL) { reader in
			guard reader.hasTable("moz_bookmarks"), reader.hasTable("moz_places") else {
				return ([], [])
			}

			var rows: [BookmarkRow] = []
			let sql = """
			SELECT b.id, b.type, b.parent, b.position, b.title, p.url, b.dateAdded, b.lastModified
			FROM moz_bookmarks b
			LEFT JOIN moz_places p ON p.id = b.fk
			ORDER BY b.parent ASC, b.position ASC, b.id ASC;
			"""
			try reader.query(sql) { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				rows.append(
					BookmarkRow(
						id: SQLiteSnapshotReader.int64(stmt, index: 0),
						type: SQLiteSnapshotReader.int32(stmt, index: 1),
						parent: SQLiteSnapshotReader.int64(stmt, index: 2),
						position: SQLiteSnapshotReader.int32(stmt, index: 3),
						title: SQLiteSnapshotReader.string(stmt, index: 4) ?? "",
						url: SQLiteSnapshotReader.string(stmt, index: 5),
						dateAddedUS: SQLiteSnapshotReader.int64(stmt, index: 6),
						lastModifiedUS: SQLiteSnapshotReader.int64(stmt, index: 7)
					)
				)
			}

			var childrenByParent: [Int64: [BookmarkRow]] = [:]
			var rootIDsByTitle: [String: Int64] = [:]
			for row in rows {
				childrenByParent[row.parent, default: []].append(row)
				if row.parent == 1 && row.type == 2 {
					rootIDsByTitle[row.title.lowercased()] = row.id
				}
			}

			var items: [SidebarItemRecord] = []
			var provenance: [ImportProvenanceRecord] = []
			var topSortOrder = 0

			func collectChildren(parentRowID: Int64, targetFolderID: UUID?, nextSortOrder: inout Int) {
				let children = (childrenByParent[parentRowID] ?? []).sorted { $0.position < $1.position }
				for child in children {
					if child.type == 3 { continue } // separator
					let createdAt = child.dateAddedUS > 0
						? Date(timeIntervalSince1970: Double(child.dateAddedUS) / 1_000_000.0)
						: Date()
					let lastActive = child.lastModifiedUS > 0
						? Date(timeIntervalSince1970: Double(child.lastModifiedUS) / 1_000_000.0)
						: nil

					if child.type == 2 {
						let folderID = UUID()
						let title = child.title.trimmingCharacters(in: .whitespacesAndNewlines)
						let folder = SidebarItemRecord(
							id: folderID,
							profileID: profileID,
							spaceID: spaceID,
							parentFolderID: targetFolderID,
							section: .pinned,
							kind: .folder,
							title: title.isEmpty ? "Untitled Folder" : title,
							iconName: "folder",
							isCollapsed: false,
							sortOrder: nextSortOrder,
							createdAt: createdAt
						)
						items.append(folder)
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.firefox.rawValue,
								sourceProfile: sourceProfile,
								sourceItemID: "bm:\(child.id)",
								normalizedURL: nil,
								entityKind: .folder,
								targetID: folderID.uuidString,
								profileID: profileID
							)
						)
						nextSortOrder += 1
						var nestedOrder = 0
						collectChildren(parentRowID: child.id, targetFolderID: folderID, nextSortOrder: &nestedOrder)
					} else if child.type == 1 {
						guard let rawURL = child.url,
						      ImportURLNormalizer.isImportableWebURL(rawURL),
						      let normalizedURL = WorkspaceImporter.normalizedURL(rawURL) else {
							continue
						}
						let title = child.title.trimmingCharacters(in: .whitespacesAndNewlines)
						let tab = SidebarItemRecord(
							profileID: profileID,
							spaceID: spaceID,
							parentFolderID: targetFolderID,
							section: .pinned,
							kind: .tab,
							title: title.isEmpty ? normalizedURL : title,
							anchorURL: normalizedURL,
							sortOrder: nextSortOrder,
							createdAt: createdAt,
							lastActiveAt: lastActive
						)
						items.append(tab)
						provenance.append(
							ImportProvenanceRecord(
								sourceBrowser: ImportBrowserKind.firefox.rawValue,
								sourceProfile: sourceProfile,
								sourceItemID: "bm:\(child.id)",
								normalizedURL: ImportURLNormalizer.canonicalKey(normalizedURL),
								entityKind: .pinnedTab,
								targetID: tab.id.uuidString,
								profileID: profileID
							)
						)
						nextSortOrder += 1
					}
				}
			}

			// Toolbar items map straight into Pinned root.
			if let toolbarID = rootIDsByTitle["toolbar"] {
				collectChildren(parentRowID: toolbarID, targetFolderID: nil, nextSortOrder: &topSortOrder)
			}

			// Other Firefox root folders ("menu", "unfiled", "mobile") wrap cleanly in folders.
			let wrappedRoots: [(key: String, label: String)] = [
				("menu", "Bookmarks Menu"),
				("unfiled", "Other Bookmarks"),
				("mobile", "Mobile Bookmarks")
			]
			for (rootKey, label) in wrappedRoots {
				guard let rootRowID = rootIDsByTitle[rootKey],
				      let children = childrenByParent[rootRowID], !children.isEmpty else {
					continue
				}
				let folderID = UUID()
				var nestedItems: [SidebarItemRecord] = []
				var nestedProv: [ImportProvenanceRecord] = []
				let itemsStart = items.count
				let provStart = provenance.count
				var nestedOrder = 0
				collectChildren(parentRowID: rootRowID, targetFolderID: folderID, nextSortOrder: &nestedOrder)
				nestedItems = Array(items[itemsStart...])
				nestedProv = Array(provenance[provStart...])
				items.removeSubrange(itemsStart...)
				provenance.removeSubrange(provStart...)
				guard !nestedItems.isEmpty else { continue }

				let folder = SidebarItemRecord(
					id: folderID,
					profileID: profileID,
					spaceID: spaceID,
					parentFolderID: nil,
					section: .pinned,
					kind: .folder,
					title: label,
					iconName: "folder",
					isCollapsed: false,
					sortOrder: topSortOrder
				)
				items.append(folder)
				items.append(contentsOf: nestedItems)
				provenance.append(
					ImportProvenanceRecord(
						sourceBrowser: ImportBrowserKind.firefox.rawValue,
						sourceProfile: sourceProfile,
						sourceItemID: "bm:\(rootRowID)",
						normalizedURL: nil,
						entityKind: .folder,
						targetID: folderID.uuidString,
						profileID: profileID
					)
				)
				provenance.append(contentsOf: nestedProv)
				topSortOrder += 1
			}

			return (items, provenance)
		}
	}

	// MARK: - History (`places.sqlite`)

	static func readHistory(placesURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedHistoryEntry] {
		try SQLiteSnapshotReader.withSnapshot(of: placesURL) { reader in
			guard reader.hasTable("moz_places") else { return [] }
			var entries: [ImportedHistoryEntry] = []

			if reader.hasTable("moz_historyvisits") {
				let sql = """
				SELECT p.url, p.title, v.visit_date, p.visit_count, p.typed, p.hidden
				FROM moz_historyvisits v
				JOIN moz_places p ON p.id = v.place_id
				ORDER BY v.visit_date DESC;
				"""
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					guard let url = SQLiteSnapshotReader.string(stmt, index: 0),
					      ImportURLNormalizer.isImportableWebURL(url) else { return }
					let title = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let visitUS = SQLiteSnapshotReader.int64(stmt, index: 2)
					guard visitUS > 0 else { return }
					entries.append(
						ImportedHistoryEntry(
							url: url,
							title: title,
							visitTimeUS: visitUS,
							visitCount: max(1, SQLiteSnapshotReader.int32(stmt, index: 3)),
							typedCount: max(0, SQLiteSnapshotReader.int32(stmt, index: 4)),
							hidden: SQLiteSnapshotReader.int32(stmt, index: 5) != 0
						)
					)
				}
			}

			if entries.isEmpty {
				let sql = "SELECT url, title, last_visit_date, visit_count, typed, hidden FROM moz_places WHERE last_visit_date > 0 ORDER BY last_visit_date DESC;"
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					guard let url = SQLiteSnapshotReader.string(stmt, index: 0),
					      ImportURLNormalizer.isImportableWebURL(url) else { return }
					let title = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let visitUS = SQLiteSnapshotReader.int64(stmt, index: 2)
					guard visitUS > 0 else { return }
					entries.append(
						ImportedHistoryEntry(
							url: url,
							title: title,
							visitTimeUS: visitUS,
							visitCount: max(1, SQLiteSnapshotReader.int32(stmt, index: 3)),
							typedCount: max(0, SQLiteSnapshotReader.int32(stmt, index: 4)),
							hidden: SQLiteSnapshotReader.int32(stmt, index: 5) != 0
						)
					)
				}
			}
			return entries
		}
	}

	// MARK: - Favicons (`favicons.sqlite`)

	static func readFavicons(faviconsURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedFaviconEntry] {
		try SQLiteSnapshotReader.withSnapshot(of: faviconsURL) { reader in
			guard reader.hasTable("moz_pages_w_icons"),
			      reader.hasTable("moz_icons_to_pages"),
			      reader.hasTable("moz_icons") else {
				return []
			}

			var entries: [ImportedFaviconEntry] = []
			var seenPages: Set<String> = []
			let sql = """
			SELECT p.page_url, i.icon_url, i.data, i.width
			FROM moz_icons_to_pages m
			JOIN moz_pages_w_icons p ON p.id = m.page_id
			JOIN moz_icons i ON i.id = m.icon_id
			WHERE i.data IS NOT NULL AND LENGTH(i.data) > 0 AND i.width <= 256
			ORDER BY ABS(i.width - 32) ASC, i.width DESC;
			"""
			try reader.query(sql) { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				guard let pageURL = SQLiteSnapshotReader.string(stmt, index: 0),
				      ImportURLNormalizer.isImportableWebURL(pageURL),
				      seenPages.insert(pageURL).inserted else { return }
				let iconURL = SQLiteSnapshotReader.string(stmt, index: 1)
				guard let bytes = SQLiteSnapshotReader.blob(stmt, index: 2), !bytes.isEmpty else { return }
				entries.append(
					ImportedFaviconEntry(
						pageURL: pageURL,
						iconURL: (iconURL?.isEmpty == false) ? iconURL : nil,
						imageBytes: bytes
					)
				)
			}
			return entries
		}
	}

	// MARK: - Cookies (`cookies.sqlite`)

	static func readCookies(cookiesURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedCookieEntry] {
		try SQLiteSnapshotReader.withSnapshot(of: cookiesURL) { reader in
			guard reader.hasTable("moz_cookies") else { return [] }
			let cols = reader.columns(in: "moz_cookies")
			let sameSiteExpr = cols.contains("samesite") ? "sameSite" : "0"
			let sql = """
			SELECT host, name, value, path, creationTime, expiry, lastAccessed,
			       isSecure, isHttpOnly, \(sameSiteExpr)
			FROM moz_cookies;
			"""
			var entries: [ImportedCookieEntry] = []
			try reader.query(sql) { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				let host = SQLiteSnapshotReader.string(stmt, index: 0) ?? ""
				let name = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
				let value = SQLiteSnapshotReader.string(stmt, index: 2) ?? ""
				let path = SQLiteSnapshotReader.string(stmt, index: 3) ?? "/"
				let creationUS = SQLiteSnapshotReader.int64(stmt, index: 4)
				let rawExpiry = SQLiteSnapshotReader.int64(stmt, index: 5)
				// Firefox stores expiry in seconds on older builds and milliseconds on newer builds.
				let expiryUS: Int64
				if rawExpiry <= 0 {
					expiryUS = 0
				} else if rawExpiry > 100_000_000_000 { // milliseconds
					expiryUS = rawExpiry * 1_000
				} else {
					expiryUS = rawExpiry * 1_000_000
				}
				let lastAccessUS = SQLiteSnapshotReader.int64(stmt, index: 6)
				let secure = SQLiteSnapshotReader.int32(stmt, index: 7) != 0
				let httpOnly = SQLiteSnapshotReader.int32(stmt, index: 8) != 0
				let rawSameSite = SQLiteSnapshotReader.int32(stmt, index: 9)

				guard !host.isEmpty, !name.isEmpty else { return }
				let cleanHost = host.hasPrefix(".") ? String(host.dropFirst()) : host
				let resolvedPath = path.isEmpty ? "/" : path
				let url = "\(secure ? "https" : "http")://\(cleanHost)\(resolvedPath)"

				let sameSite: ImportedCookieSameSite
				switch rawSameSite {
				case 0: sameSite = .noRestriction
				case 1: sameSite = .lax
				case 2: sameSite = .strict
				default: sameSite = .unspecified
				}

				entries.append(
					ImportedCookieEntry(
						url: url,
						name: name,
						value: value,
						domain: host,
						path: resolvedPath,
						creationTimeUS: creationUS,
						expiryTimeUS: expiryUS,
						lastAccessTimeUS: lastAccessUS,
						secure: secure,
						httpOnly: httpOnly,
						sameSite: sameSite,
						partitionTopLevelSite: nil,
						partitionHasCrossSiteAncestor: false
					)
				)
			}
			return entries
		}
	}

	// MARK: - Form History & Autofill (`formhistory.sqlite` + `autofill-profiles.json`)

	static func readAutofill(in profileURL: URL) -> (addresses: [ImportedAutofillAddress], cards: [ImportedAutofillCard]) {
		var addresses: [ImportedAutofillAddress] = []
		var cards: [ImportedAutofillCard] = []

		let autofillJSON = profileURL.appendingPathComponent("autofill-profiles.json", isDirectory: false)
		if let data = try? Data(contentsOf: autofillJSON),
		   let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
			if let rawAddresses = root["addresses"] as? [[String: Any]] {
				for dict in rawAddresses {
					let fullName = (dict["name"] as? String) ?? ""
					let company = (dict["organization"] as? String) ?? ""
					let street = (dict["street-address"] as? String) ?? ""
					let city = (dict["address-level2"] as? String) ?? ""
					let state = (dict["address-level1"] as? String) ?? ""
					let postal = (dict["postal-code"] as? String) ?? ""
					let country = (dict["country"] as? String) ?? ""
					let phone = (dict["tel"] as? String) ?? ""
					let email = (dict["email"] as? String) ?? ""
					if !fullName.isEmpty || !company.isEmpty || !street.isEmpty || !city.isEmpty || !phone.isEmpty || !email.isEmpty {
						addresses.append(
							ImportedAutofillAddress(
								fullName: fullName,
								companyName: company,
								streetAddress: street,
								city: city,
								state: state,
								postalCode: postal,
								countryCode: country,
								phoneNumber: phone,
								emailAddress: email
							)
						)
					}
				}
			}
			if let rawCards = root["creditCards"] as? [[String: Any]] {
				for dict in rawCards {
					let name = (dict["cc-name"] as? String) ?? ""
					let number = ((dict["cc-number"] as? String) ?? "").filter(\.isNumber)
					let month = Int32((dict["cc-exp-month"] as? Int) ?? 0)
					let year = Int32((dict["cc-exp-year"] as? Int) ?? 0)
					if number.count >= 12 && number.count <= 19 {
						cards.append(
							ImportedAutofillCard(
								nameOnCard: name,
								cardNumber: number,
								expirationMonth: month,
								expirationYear: year,
								nickname: ""
							)
						)
					}
				}
			}
		}

		let formHistoryURL = profileURL.appendingPathComponent("formhistory.sqlite", isDirectory: false)
		if addresses.isEmpty && FileManager.default.fileExists(atPath: formHistoryURL.path) {
			var valuesByField: [String: String] = [:]
			try? SQLiteSnapshotReader.withSnapshot(of: formHistoryURL) { reader in
				guard reader.hasTable("moz_formhistory") else { return }
				let sql = "SELECT fieldname, value FROM moz_formhistory ORDER BY timesUsed DESC, lastUsed DESC;"
				try reader.query(sql) { stmt in
					guard let field = SQLiteSnapshotReader.string(stmt, index: 0)?.lowercased(),
					      let value = SQLiteSnapshotReader.string(stmt, index: 1)?.trimmingCharacters(in: .whitespacesAndNewlines),
					      !value.isEmpty else { return }
					if valuesByField[field] == nil {
						valuesByField[field] = value
					}
				}
			}

			func pick(_ keys: [String]) -> String {
				for key in keys {
					if let v = valuesByField[key], !v.isEmpty { return v }
				}
				return ""
			}

			let fullName = pick(["name", "fullname", "full_name", "full-name", "your-name"])
			let company = pick(["organization", "company", "company_name"])
			let street = pick(["street-address", "address", "address1", "street"])
			let city = pick(["address-level2", "city", "locality"])
			let state = pick(["address-level1", "state", "region", "province"])
			let postal = pick(["postal-code", "zip", "zipcode", "postal", "postcode"])
			let country = pick(["country", "country-code", "country_code"])
			let phone = pick(["tel", "phone", "telephone", "phone_number"])
			let email = pick(["email", "e-mail", "email_address"])

			if !fullName.isEmpty || !company.isEmpty || !street.isEmpty || !city.isEmpty || !phone.isEmpty || !email.isEmpty {
				addresses.append(
					ImportedAutofillAddress(
						fullName: fullName,
						companyName: company,
						streetAddress: street,
						city: city,
						state: state,
						postalCode: postal,
						countryCode: country,
						phoneNumber: phone,
						emailAddress: email
					)
				)
			}
		}

		return (addresses, cards)
	}

	// MARK: - Counts for Fast Preview

	static func countBookmarks(in profileURL: URL) -> Int {
		let placesURL = profileURL.appendingPathComponent("places.sqlite", isDirectory: false)
		guard FileManager.default.fileExists(atPath: placesURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: placesURL) { reader in
			guard reader.hasTable("moz_bookmarks") else { return 0 }
			return Int(reader.querySingleInt64("SELECT COUNT(*) FROM moz_bookmarks WHERE type = 1;") ?? 0)
		}) ?? 0
	}

	static func countHistory(in profileURL: URL) -> Int {
		let placesURL = profileURL.appendingPathComponent("places.sqlite", isDirectory: false)
		guard FileManager.default.fileExists(atPath: placesURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: placesURL) { reader in
			if reader.hasTable("moz_historyvisits") {
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM moz_historyvisits;") ?? 0)
			}
			if reader.hasTable("moz_places") {
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM moz_places WHERE last_visit_date > 0;") ?? 0)
			}
			return 0
		}) ?? 0
	}

	static func countFavicons(in profileURL: URL) -> Int {
		let faviconsURL = profileURL.appendingPathComponent("favicons.sqlite", isDirectory: false)
		guard FileManager.default.fileExists(atPath: faviconsURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: faviconsURL) { reader in
			guard reader.hasTable("moz_pages_w_icons") else { return 0 }
			return Int(reader.querySingleInt64("SELECT COUNT(*) FROM moz_pages_w_icons;") ?? 0)
		}) ?? 0
	}

	static func countCookies(in profileURL: URL) -> Int {
		let cookiesURL = profileURL.appendingPathComponent("cookies.sqlite", isDirectory: false)
		guard FileManager.default.fileExists(atPath: cookiesURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: cookiesURL) { reader in
			guard reader.hasTable("moz_cookies") else { return 0 }
			return Int(reader.querySingleInt64("SELECT COUNT(*) FROM moz_cookies;") ?? 0)
		}) ?? 0
	}
}
