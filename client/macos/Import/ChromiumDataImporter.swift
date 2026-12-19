import Foundation

/// Reads Chromium-family (Arc, Chrome, Beta, Canary, Chromium, Brave, Edge, Vivaldi)
/// profile databases safely via `SQLiteSnapshotReader`. Never opens live DBs in place
/// and never queries macOS Keychain unless explicitly called during authorized import.
enum ChromiumDataImporter {
	// MARK: - History (Preserves ALL Timestamps, Including > 90 Days)

	static func readHistory(in profileURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedHistoryEntry] {
		let historyURL = profileURL.appendingPathComponent("History", isDirectory: false)
		guard FileManager.default.fileExists(atPath: historyURL.path) else { return [] }

		return try SQLiteSnapshotReader.withSnapshot(of: historyURL) { reader in
			guard reader.hasTable("urls") else { return [] }
			var entries: [ImportedHistoryEntry] = []

			if reader.hasTable("visits") {
				let visitCols = reader.columns(in: "visits")
				let hasTransition = visitCols.contains("transition")
				let transitionExpr = hasTransition ? "v.transition" : "-1"
				let sql = """
				SELECT u.url, u.title, v.visit_time, u.visit_count, u.typed_count, u.hidden, \(transitionExpr)
				FROM visits v
				JOIN urls u ON u.id = v.url
				ORDER BY v.visit_time DESC;
				"""
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					guard let url = SQLiteSnapshotReader.string(stmt, index: 0),
					      ImportURLNormalizer.isImportableWebURL(url) else { return }
					let title = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let webkitMicros = SQLiteSnapshotReader.int64(stmt, index: 2)
					let unixMicros = ImportTimeConverter.unixMicrosFromWebKitMicros(webkitMicros)
					guard unixMicros > 0 else { return }
					let visitCount = SQLiteSnapshotReader.int32(stmt, index: 3)
					let typedCount = SQLiteSnapshotReader.int32(stmt, index: 4)
					let hidden = SQLiteSnapshotReader.int32(stmt, index: 5) != 0
					let rawTransition = SQLiteSnapshotReader.int32(stmt, index: 6)
					let transition: ImportedHistoryTransition
					if hasTransition && rawTransition >= 0 {
						// Chromium core page transition mask (ui::PAGE_TRANSITION_CORE_MASK = 0xFF);
						// PAGE_TRANSITION_TYPED = 1, PAGE_TRANSITION_LINK = 0.
						transition = (rawTransition & 0xFF) == 1 ? .typed : .link
					} else {
						transition = .unspecified
					}
					entries.append(
						ImportedHistoryEntry(
							url: url,
							title: title,
							visitTimeUS: unixMicros,
							visitCount: max(1, visitCount),
							typedCount: max(0, typedCount),
							hidden: hidden,
							transition: transition
						)
					)
				}
			}

			// Fallback for URL rows without explicit visit records.
			if entries.isEmpty {
				let sql = "SELECT url, title, last_visit_time, visit_count, typed_count, hidden FROM urls ORDER BY last_visit_time DESC;"
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					guard let url = SQLiteSnapshotReader.string(stmt, index: 0),
					      ImportURLNormalizer.isImportableWebURL(url) else { return }
					let title = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let unixMicros = ImportTimeConverter.unixMicrosFromWebKitMicros(SQLiteSnapshotReader.int64(stmt, index: 2))
					guard unixMicros > 0 else { return }
					entries.append(
						ImportedHistoryEntry(
							url: url,
							title: title,
							visitTimeUS: unixMicros,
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

	static func countHistory(in profileURL: URL) -> Int {
		let historyURL = profileURL.appendingPathComponent("History", isDirectory: false)
		guard FileManager.default.fileExists(atPath: historyURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: historyURL) { reader in
			if reader.hasTable("visits") {
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM visits;") ?? 0)
			}
			if reader.hasTable("urls") {
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM urls;") ?? 0)
			}
			return 0
		}) ?? 0
	}

	// MARK: - Favicons

	static func readFavicons(in profileURL: URL, cancellation: ImportCancellationToken? = nil) throws -> [ImportedFaviconEntry] {
		let faviconsURL = profileURL.appendingPathComponent("Favicons", isDirectory: false)
		guard FileManager.default.fileExists(atPath: faviconsURL.path) else { return [] }

		return try SQLiteSnapshotReader.withSnapshot(of: faviconsURL) { reader in
			guard reader.hasTable("icon_mapping"),
			      reader.hasTable("favicons"),
			      reader.hasTable("favicon_bitmaps") else {
				return []
			}

			// Pick the highest-quality bitmap (<= 256px, preferring 32px or larger) per icon_id.
			var bestBitmapByIconID: [Int64: (width: Int32, bytes: Data)] = [:]
			let bitmapSQL = "SELECT icon_id, width, image_data FROM favicon_bitmaps WHERE image_data IS NOT NULL AND LENGTH(image_data) > 0;"
			try reader.query(bitmapSQL) { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				let iconID = SQLiteSnapshotReader.int64(stmt, index: 0)
				let width = SQLiteSnapshotReader.int32(stmt, index: 1)
				guard width <= 256, let bytes = SQLiteSnapshotReader.blob(stmt, index: 2), !bytes.isEmpty else { return }
				if let existing = bestBitmapByIconID[iconID] {
					let existingScore = abs(existing.width - 32)
					let newScore = abs(width - 32)
					if newScore < existingScore || (newScore == existingScore && width > existing.width) {
						bestBitmapByIconID[iconID] = (width, bytes)
					}
				} else {
					bestBitmapByIconID[iconID] = (width, bytes)
				}
			}

			var iconURLByID: [Int64: String] = [:]
			try reader.query("SELECT id, url FROM favicons;") { stmt in
				let id = SQLiteSnapshotReader.int64(stmt, index: 0)
				if let url = SQLiteSnapshotReader.string(stmt, index: 1), !url.isEmpty {
					iconURLByID[id] = url
				}
			}

			var entries: [ImportedFaviconEntry] = []
			var seenPages: Set<String> = []
			try reader.query("SELECT page_url, icon_id FROM icon_mapping;") { stmt in
				if cancellation?.isCancelled == true { throw CancellationError() }
				guard let pageURL = SQLiteSnapshotReader.string(stmt, index: 0),
				      ImportURLNormalizer.isImportableWebURL(pageURL),
				      seenPages.insert(pageURL).inserted else { return }
				let iconID = SQLiteSnapshotReader.int64(stmt, index: 1)
				guard let bitmap = bestBitmapByIconID[iconID] else { return }
				entries.append(
					ImportedFaviconEntry(
						pageURL: pageURL,
						iconURL: iconURLByID[iconID],
						imageBytes: bitmap.bytes
					)
				)
			}
			return entries
		}
	}

	static func countFavicons(in profileURL: URL) -> Int {
		let faviconsURL = profileURL.appendingPathComponent("Favicons", isDirectory: false)
		guard FileManager.default.fileExists(atPath: faviconsURL.path) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: faviconsURL) { reader in
			guard reader.hasTable("icon_mapping") else { return 0 }
			return Int(reader.querySingleInt64("SELECT COUNT(DISTINCT page_url) FROM icon_mapping;") ?? 0)
		}) ?? 0
	}

	// MARK: - Extensions (Chrome Web Store IDs + Toolbar Pin State)

	static func readExtensions(in profileURL: URL) -> [ImportedExtensionEntry] {
		let prefsDict = readMergedPreferences(in: profileURL)
		guard let extensionsDict = prefsDict["extensions"] as? [String: Any] else {
			return []
		}

		let pinnedIDs = (extensionsDict["pinned_extensions"] as? [Any])?.compactMap { $0 as? String } ?? []
		var pinnedOrderByID: [String: Int32] = [:]
		for (index, id) in pinnedIDs.enumerated() where ImportURLNormalizer.isValidChromeExtensionID(id) {
			if pinnedOrderByID[id] == nil {
				pinnedOrderByID[id] = Int32(index)
			}
		}

		let settings = extensionsDict["settings"] as? [String: [String: Any]] ?? [:]
		var entries: [ImportedExtensionEntry] = []
		var seenIDs: Set<String> = []

		for (extID, meta) in settings.sorted(by: { $0.key < $1.key }) {
			guard ImportURLNormalizer.isValidChromeExtensionID(extID) else { continue }
			// Exclude internal component extensions (location 5 or 10) and themes.
			if let location = meta["location"] as? Int, location == 5 || location == 10 {
				continue
			}
			if let manifest = meta["manifest"] as? [String: Any], manifest["theme"] != nil {
				continue
			}
			let manifest = meta["manifest"] as? [String: Any]
			let rawUpdateURL = (manifest?["update_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
			let updateURL = (rawUpdateURL?.isEmpty == false) ? rawUpdateURL : nil
			let isWebstoreURL = updateURL.map { ImportURLNormalizer.isAllowedChromeWebstoreUpdateURL($0) } ?? false
			if updateURL != nil && !isWebstoreURL {
				continue
			}
			let fromWebstore = (meta["from_webstore"] as? Bool) ?? false
			let hasNoCustomPath = (meta["path"] as? String)?.hasPrefix("/") != true
			guard fromWebstore || isWebstoreURL || hasNoCustomPath else { continue }

			let name = manifest?["name"] as? String
			let pinnedIndex = pinnedOrderByID[extID]
			seenIDs.insert(extID)
			entries.append(
				ImportedExtensionEntry(
					extensionID: extID,
					updateURL: updateURL,
					isPinned: pinnedIndex != nil,
					pinnedIndex: pinnedIndex ?? -1,
					name: name
				)
			)
		}

		// Preserve pinned IDs listed even if settings metadata was pruned.
		for (index, extID) in pinnedIDs.enumerated() where ImportURLNormalizer.isValidChromeExtensionID(extID) && !seenIDs.contains(extID) {
			seenIDs.insert(extID)
			entries.append(
				ImportedExtensionEntry(
					extensionID: extID,
					updateURL: nil,
					isPinned: true,
					pinnedIndex: Int32(index),
					name: nil
				)
			)
		}

		return entries
	}

	// MARK: - Search Engines

	static func readSearchEngines(in profileURL: URL) -> [ImportedSearchEngineEntry] {
		let prefsDict = readMergedPreferences(in: profileURL)
		var defaultKeyword: String?
		var defaultURL: String?
		if let dspData = prefsDict["default_search_provider_data"] as? [String: Any],
		   let template = dspData["template_url_data"] as? [String: Any] {
			defaultKeyword = (template["keyword"] as? String)?.lowercased()
			defaultURL = template["url"] as? String
		}

		let webDataURL = profileURL.appendingPathComponent("Web Data", isDirectory: false)
		guard FileManager.default.fileExists(atPath: webDataURL.path) else { return [] }

		return (try? SQLiteSnapshotReader.withSnapshot(of: webDataURL) { reader in
			guard reader.hasTable("keywords") else { return [] }
			let cols = reader.columns(in: "keywords")
			let activeExpr = cols.contains("is_active") ? "is_active" : "1"
			let suggestExpr = cols.contains("suggestions_url") ? "suggestions_url" : "''"
			let faviconExpr = cols.contains("favicon_url") ? "favicon_url" : "''"

			let sql = "SELECT short_name, keyword, url, \(suggestExpr), \(faviconExpr), \(activeExpr) FROM keywords;"
			var entries: [ImportedSearchEngineEntry] = []
			var seenKeywords: Set<String> = []
			try reader.query(sql) { stmt in
				let isActive = SQLiteSnapshotReader.int32(stmt, index: 5)
				// Chromium uses 0=unspecified, 1=active, 2=disabled for is_active.
				if isActive == 2 { return }
				let shortName = SQLiteSnapshotReader.string(stmt, index: 0)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let keyword = SQLiteSnapshotReader.string(stmt, index: 1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let searchURL = SQLiteSnapshotReader.string(stmt, index: 2)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
				let suggestURL = SQLiteSnapshotReader.string(stmt, index: 3)?.trimmingCharacters(in: .whitespacesAndNewlines)
				let faviconURL = SQLiteSnapshotReader.string(stmt, index: 4)?.trimmingCharacters(in: .whitespacesAndNewlines)

				guard !keyword.isEmpty,
				      searchURL.contains("{searchTerms}"),
				      searchURL.lowercased().hasPrefix("http://") || searchURL.lowercased().hasPrefix("https://") else {
					return
				}
				let normalizedKW = keyword.lowercased()
				guard seenKeywords.insert(normalizedKW).inserted else { return }
				let isDefault = (defaultKeyword != nil && normalizedKW == defaultKeyword)
					|| (defaultURL != nil && searchURL == defaultURL)
				entries.append(
					ImportedSearchEngineEntry(
						shortName: shortName.isEmpty ? keyword : shortName,
						keyword: keyword,
						searchURL: searchURL,
						suggestURL: (suggestURL?.isEmpty == false) ? suggestURL : nil,
						faviconURL: (faviconURL?.isEmpty == false) ? faviconURL : nil,
						setAsDefault: isDefault
					)
				)
			}
			return entries
		}) ?? []
	}

	// MARK: - Autofill Addresses & Local Payment Cards

	static func readAutofill(
		in profileURL: URL,
		browser: ImportBrowserKind,
		keyCache: ChromiumKeyCache?,
		allowKeychainForCards: Bool
	) -> (addresses: [ImportedAutofillAddress], cards: [ImportedAutofillCard], warnings: [String]) {
		let webDataURL = profileURL.appendingPathComponent("Web Data", isDirectory: false)
		guard FileManager.default.fileExists(atPath: webDataURL.path) else {
			return ([], [], [])
		}

		var warnings: [String] = []
		let result: ([ImportedAutofillAddress], [ImportedAutofillCard])
		do {
			result = try SQLiteSnapshotReader.withSnapshot(of: webDataURL) { reader in
				var addresses: [ImportedAutofillAddress] = []
				var seenAddressKeys: Set<String> = []

				// Modern Chromium address tables (`addresses` + `address_type_tokens` and/or `contact_info`).
				if reader.hasTable("addresses") && reader.hasTable("address_type_tokens") {
					addresses.append(contentsOf: readTokenizedAddresses(
						reader: reader,
						table: "address_type_tokens",
						idColumn: "guid"
					))
				} else if reader.hasTable("contact_info") && reader.hasTable("contact_info_type_tokens") {
					addresses.append(contentsOf: readTokenizedAddresses(
						reader: reader,
						table: "contact_info_type_tokens",
						idColumn: "guid"
					))
				} else if reader.hasTable("autofill_profiles") {
					addresses.append(contentsOf: readLegacyAutofillProfiles(reader: reader))
				}

				addresses = addresses.filter { addr in
					let key = "\(addr.fullName)|\(addr.streetAddress)|\(addr.postalCode)|\(addr.emailAddress)".lowercased()
					return seenAddressKeys.insert(key).inserted
				}

				var cards: [ImportedAutofillCard] = []
				var skippedEncryptedCards = 0
				var keyEntry: ChromiumKeyCache.CacheEntry?
				var didResolveKey = false
				if reader.hasTable("credit_cards") {
					let cols = reader.columns(in: "credit_cards")
					let nicknameExpr = cols.contains("nickname") ? "nickname" : "''"
					let sql = "SELECT name_on_card, expiration_month, expiration_year, card_number_encrypted, \(nicknameExpr) FROM credit_cards;"
					try reader.query(sql) { stmt in
						let nameOnCard = SQLiteSnapshotReader.string(stmt, index: 0) ?? ""
						let expMonth = SQLiteSnapshotReader.int32(stmt, index: 1)
						let expYear = SQLiteSnapshotReader.int32(stmt, index: 2)
						let encrypted = SQLiteSnapshotReader.blob(stmt, index: 3) ?? Data()
						let nickname = SQLiteSnapshotReader.string(stmt, index: 4) ?? ""

						var cardNumber = ""
						if !encrypted.isEmpty {
							if ChromiumCrypto.isVersionedEncryptedBlob(encrypted) {
								if !didResolveKey {
									didResolveKey = true
									if allowKeychainForCards, let keyCache, browser.usesChromiumCrypto {
										keyEntry = keyCache.key(for: browser)
									}
								}
								if case let .ready(derivedKey) = keyEntry,
								   let decrypted = try? ChromiumCrypto.decryptString(encrypted, key: derivedKey) {
									cardNumber = decrypted
								} else {
									skippedEncryptedCards += 1
								}
							} else if let plain = String(data: encrypted, encoding: .utf8) {
								cardNumber = plain
							}
						}
						let digits = cardNumber.filter(\.isNumber)
						if digits.count >= 12 && digits.count <= 19 {
							cards.append(
								ImportedAutofillCard(
									nameOnCard: nameOnCard,
									cardNumber: digits,
									expirationMonth: expMonth,
									expirationYear: expYear,
									nickname: nickname
								)
							)
						}
					}
					if case let .denied(reason) = keyEntry {
						warnings.append("Payment cards skipped: \(reason)")
					} else if case .notFound = keyEntry {
						warnings.append("Payment cards skipped: Keychain entry not found for \(browser.displayName).")
					} else if case let .failed(message) = keyEntry {
						warnings.append("Payment cards skipped: \(message)")
					} else if skippedEncryptedCards > 0 {
						if !allowKeychainForCards || keyCache == nil {
							warnings.append("Skipped \(skippedEncryptedCards) encrypted payment card(s) because Keychain authorization was not requested.")
						} else {
							warnings.append("Skipped \(skippedEncryptedCards) payment card(s) that could not be decrypted.")
						}
					}
				}

				return (addresses, cards)
			}
		} catch {
			warnings.append("Failed to read autofill data: \(error.localizedDescription)")
			result = ([], [])
		}

		return (result.0, result.1, warnings)
	}

	static func hasEncryptedCreditCards(in profileURL: URL) -> Bool {
		let webDataURL = profileURL.appendingPathComponent("Web Data", isDirectory: false)
		guard FileManager.default.fileExists(atPath: webDataURL.path) else { return false }
		return (try? SQLiteSnapshotReader.withSnapshot(of: webDataURL) { reader in
			guard reader.hasTable("credit_cards") else { return false }
			var foundEncrypted = false
			try reader.query("SELECT card_number_encrypted FROM credit_cards WHERE card_number_encrypted IS NOT NULL AND LENGTH(card_number_encrypted) > 0;") { stmt in
				if foundEncrypted { return }
				if let blob = SQLiteSnapshotReader.blob(stmt, index: 0),
				   ChromiumCrypto.isVersionedEncryptedBlob(blob) {
					foundEncrypted = true
				}
			}
			return foundEncrypted
		}) ?? false
	}

	static func countAutofill(in profileURL: URL) -> (addresses: Int, cards: Int) {
		let webDataURL = profileURL.appendingPathComponent("Web Data", isDirectory: false)
		guard FileManager.default.fileExists(atPath: webDataURL.path) else { return (0, 0) }
		return (try? SQLiteSnapshotReader.withSnapshot(of: webDataURL) { reader in
			let addrCount: Int
			if reader.hasTable("addresses") {
				addrCount = Int(reader.querySingleInt64("SELECT COUNT(*) FROM addresses;") ?? 0)
			} else if reader.hasTable("contact_info") {
				addrCount = Int(reader.querySingleInt64("SELECT COUNT(*) FROM contact_info;") ?? 0)
			} else if reader.hasTable("autofill_profiles") {
				addrCount = Int(reader.querySingleInt64("SELECT COUNT(*) FROM autofill_profiles;") ?? 0)
			} else {
				addrCount = 0
			}
			let cardCount = reader.hasTable("credit_cards")
				? Int(reader.querySingleInt64("SELECT COUNT(*) FROM credit_cards;") ?? 0)
				: 0
			return (addrCount, cardCount)
		}) ?? (0, 0)
	}

	private static func readTokenizedAddresses(
		reader: SQLiteSnapshotReader,
		table: String,
		idColumn: String
	) -> [ImportedAutofillAddress] {
		// Chromium autofill::FieldType numeric constants:
		// 7=NAME_FULL, 9=EMAIL_ADDRESS, 14=PHONE_HOME_WHOLE_NUMBER,
		// 33=ADDRESS_HOME_CITY, 34=ADDRESS_HOME_STATE, 35=ADDRESS_HOME_ZIP,
		// 36=ADDRESS_HOME_COUNTRY, 60=COMPANY_NAME, 77=ADDRESS_HOME_STREET_ADDRESS.
		var fieldsByGUID: [String: [Int32: String]] = [:]
		let sql = "SELECT \(idColumn), type, value FROM \(table);"
		try? reader.query(sql) { stmt in
			guard let guid = SQLiteSnapshotReader.string(stmt, index: 0),
			      let value = SQLiteSnapshotReader.string(stmt, index: 2),
			      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
			let fieldType = SQLiteSnapshotReader.int32(stmt, index: 1)
			fieldsByGUID[guid, default: [:]][fieldType] = value.trimmingCharacters(in: .whitespacesAndNewlines)
		}

		return fieldsByGUID.keys.sorted().compactMap { guid in
			guard let map = fieldsByGUID[guid] else { return nil }
			let fullName = map[7] ?? ""
			let email = map[9] ?? ""
			let phone = map[14] ?? ""
			let city = map[33] ?? ""
			let state = map[34] ?? ""
			let postal = map[35] ?? ""
			let country = map[36] ?? ""
			let company = map[60] ?? ""
			let street = map[77] ?? ""
			guard !fullName.isEmpty || !company.isEmpty || !street.isEmpty || !city.isEmpty || !phone.isEmpty || !email.isEmpty else {
				return nil
			}
			return ImportedAutofillAddress(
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
		}
	}

	private static func readLegacyAutofillProfiles(reader: SQLiteSnapshotReader) -> [ImportedAutofillAddress] {
		var namesByGUID: [String: String] = [:]
		if reader.hasTable("autofill_profile_names") {
			try? reader.query("SELECT guid, full_name FROM autofill_profile_names;") { stmt in
				if let guid = SQLiteSnapshotReader.string(stmt, index: 0),
				   let val = SQLiteSnapshotReader.string(stmt, index: 1) {
					namesByGUID[guid] = val
				}
			}
		}
		var emailsByGUID: [String: String] = [:]
		if reader.hasTable("autofill_profile_emails") {
			try? reader.query("SELECT guid, email FROM autofill_profile_emails;") { stmt in
				if let guid = SQLiteSnapshotReader.string(stmt, index: 0),
				   let val = SQLiteSnapshotReader.string(stmt, index: 1) {
					emailsByGUID[guid] = val
				}
			}
		}
		var phonesByGUID: [String: String] = [:]
		if reader.hasTable("autofill_profile_phones") {
			try? reader.query("SELECT guid, number FROM autofill_profile_phones;") { stmt in
				if let guid = SQLiteSnapshotReader.string(stmt, index: 0),
				   let val = SQLiteSnapshotReader.string(stmt, index: 1) {
					phonesByGUID[guid] = val
				}
			}
		}

		var result: [ImportedAutofillAddress] = []
		let sql = "SELECT guid, company_name, street_address, city, state, zipcode, country_code FROM autofill_profiles;"
		try? reader.query(sql) { stmt in
			guard let guid = SQLiteSnapshotReader.string(stmt, index: 0) else { return }
			let fullName = namesByGUID[guid] ?? ""
			let company = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
			let street = SQLiteSnapshotReader.string(stmt, index: 2) ?? ""
			let city = SQLiteSnapshotReader.string(stmt, index: 3) ?? ""
			let state = SQLiteSnapshotReader.string(stmt, index: 4) ?? ""
			let postal = SQLiteSnapshotReader.string(stmt, index: 5) ?? ""
			let country = SQLiteSnapshotReader.string(stmt, index: 6) ?? ""
			let phone = phonesByGUID[guid] ?? ""
			let email = emailsByGUID[guid] ?? ""
			guard !fullName.isEmpty || !company.isEmpty || !street.isEmpty || !city.isEmpty || !phone.isEmpty || !email.isEmpty else {
				return
			}
			result.append(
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
		return result
	}

	// MARK: - Passwords (Direct Keychain Authorization Only; Zero CSV)

	static func countPasswords(in profileURL: URL) -> Int {
		var total = 0
		for name in ["Login Data", "Login Data For Account"] {
			let dbURL = profileURL.appendingPathComponent(name, isDirectory: false)
			guard FileManager.default.fileExists(atPath: dbURL.path) else { continue }
			total += (try? SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
				guard reader.hasTable("logins") else { return 0 }
				return Int(reader.querySingleInt64("SELECT COUNT(*) FROM logins;") ?? 0)
			}) ?? 0
		}
		return total
	}

	enum CategoryReadResult<Value> {
		case success(Value)
		case failure(ImportCategoryStatus)
	}

	static func readPasswords(
		in profileURL: URL,
		browser: ImportBrowserKind,
		keyCache: ChromiumKeyCache,
		cancellation: ImportCancellationToken? = nil
	) -> CategoryReadResult<(entries: [ImportedPasswordEntry], failedCount: Int)> {
		let candidateURLs = ["Login Data", "Login Data For Account"]
			.map { profileURL.appendingPathComponent($0, isDirectory: false) }
			.filter { FileManager.default.fileExists(atPath: $0.path) }
		guard !candidateURLs.isEmpty else {
			return .success(([], 0))
		}

		let derivedKey: SecureKeyBuffer
		switch keyCache.key(for: browser) {
		case let .ready(key):
			derivedKey = key
		case let .denied(reason):
			return .failure(.keychainDenied(reason))
		case .notFound:
			return .failure(.failed("Keychain entry not found for \(browser.displayName)."))
		case let .failed(message):
			return .failure(.failed(message))
		}

		var entries: [ImportedPasswordEntry] = []
		var failedCount = 0

		for dbURL in candidateURLs {
			do {
				try SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
					guard reader.hasTable("logins") else { return }
					var notesByParentID: [Int64: String] = [:]
					if reader.hasTable("password_notes") {
						try? reader.query("SELECT parent_id, value FROM password_notes;") { stmt in
							let parentID = SQLiteSnapshotReader.int64(stmt, index: 0)
							if let encNote = SQLiteSnapshotReader.blob(stmt, index: 1), !encNote.isEmpty {
								if ChromiumCrypto.isVersionedEncryptedBlob(encNote) {
									if let note = try? ChromiumCrypto.decryptString(encNote, key: derivedKey) {
										notesByParentID[parentID] = note
									}
								} else if let plainNote = String(data: encNote, encoding: .utf8) {
									notesByParentID[parentID] = plainNote
								}
							}
						}
					}

					let cols = reader.columns(in: "logins")
					let hasID = cols.contains("id")
					let idExpr = hasID ? "id" : "rowid"
					let sql = """
					SELECT \(idExpr), origin_url, signon_realm, action_url,
					       username_element, username_value, password_element,
					       password_value, date_created, date_last_used, blacklisted_by_user
					FROM logins;
					"""
					try reader.query(sql) { stmt in
						if cancellation?.isCancelled == true { throw CancellationError() }
						let rowID = SQLiteSnapshotReader.int64(stmt, index: 0)
						let originURL = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
						let signonRealm = SQLiteSnapshotReader.string(stmt, index: 2) ?? ""
						let actionURL = SQLiteSnapshotReader.string(stmt, index: 3) ?? ""
						let usernameElement = SQLiteSnapshotReader.string(stmt, index: 4) ?? ""
						let username = SQLiteSnapshotReader.string(stmt, index: 5) ?? ""
						let passwordElement = SQLiteSnapshotReader.string(stmt, index: 6) ?? ""
						let encPassword = SQLiteSnapshotReader.blob(stmt, index: 7) ?? Data()
						let createdMicros = ImportTimeConverter.unixMicrosFromWebKitMicros(SQLiteSnapshotReader.int64(stmt, index: 8))
						let lastUsedMicros = ImportTimeConverter.unixMicrosFromWebKitMicros(SQLiteSnapshotReader.int64(stmt, index: 9))
						let blocked = SQLiteSnapshotReader.int32(stmt, index: 10) != 0

						guard !originURL.isEmpty else {
							failedCount += 1
							return
						}

						var password = ""
						if !blocked && !encPassword.isEmpty {
							if ChromiumCrypto.isVersionedEncryptedBlob(encPassword) {
								do {
									password = try ChromiumCrypto.decryptString(encPassword, key: derivedKey)
								} catch {
									failedCount += 1
									return
								}
							} else if let plain = String(data: encPassword, encoding: .utf8) {
								password = plain
							} else {
								failedCount += 1
								return
							}
						}

						entries.append(
							ImportedPasswordEntry(
								originURL: originURL,
								signonRealm: signonRealm,
								actionURL: actionURL,
								usernameElement: usernameElement,
								username: username,
								passwordElement: passwordElement,
								password: password,
								note: notesByParentID[rowID] ?? "",
								dateCreatedUS: createdMicros,
								dateLastUsedUS: lastUsedMicros,
								blockedByUser: blocked
							)
						)
					}
				}
			} catch is CancellationError {
				return .failure(.cancelled)
			} catch {
				return .failure(.failed(error.localizedDescription))
			}
		}

		return .success((entries, failedCount))
	}

	// MARK: - Cookies (With Chromium v24 32-Byte Host SHA-256 Prefix Verification)

	static func locateCookiesDB(in profileURL: URL) -> URL? {
		let modern = profileURL.appendingPathComponent("Network/Cookies", isDirectory: false)
		if FileManager.default.fileExists(atPath: modern.path) { return modern }
		let legacy = profileURL.appendingPathComponent("Cookies", isDirectory: false)
		if FileManager.default.fileExists(atPath: legacy.path) { return legacy }
		return nil
	}

	static func countCookies(in profileURL: URL) -> Int {
		guard let dbURL = locateCookiesDB(in: profileURL) else { return 0 }
		return (try? SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
			guard reader.hasTable("cookies") else { return 0 }
			return Int(reader.querySingleInt64("SELECT COUNT(*) FROM cookies;") ?? 0)
		}) ?? 0
	}

	static func readCookies(
		in profileURL: URL,
		browser: ImportBrowserKind,
		keyCache: ChromiumKeyCache,
		cancellation: ImportCancellationToken? = nil
	) -> CategoryReadResult<(entries: [ImportedCookieEntry], failedCount: Int)> {
		guard let dbURL = locateCookiesDB(in: profileURL) else {
			return .success(([], 0))
		}

		let derivedKey: SecureKeyBuffer
		switch keyCache.key(for: browser) {
		case let .ready(key):
			derivedKey = key
		case let .denied(reason):
			return .failure(.keychainDenied(reason))
		case .notFound:
			return .failure(.failed("Keychain entry not found for \(browser.displayName)."))
		case let .failed(message):
			return .failure(.failed(message))
		}

		var entries: [ImportedCookieEntry] = []
		var failedCount = 0

		do {
			try SQLiteSnapshotReader.withSnapshot(of: dbURL) { reader in
				guard reader.hasTable("cookies") else { return }
				let metaVersion = reader.hasTable("meta")
					? (Int64(reader.querySingleString("SELECT value FROM meta WHERE key = 'version' LIMIT 1;") ?? "0") ?? 0)
					: 0

				let cols = reader.columns(in: "cookies")
				let hasPartition = cols.contains("top_frame_site_key")
				let hasCrossSite = cols.contains("has_cross_site_ancestor")
				let hasSourceScheme = cols.contains("source_scheme")

				let partExpr = hasPartition ? "top_frame_site_key" : "''"
				let crossExpr = hasCrossSite ? "has_cross_site_ancestor" : "0"
				let schemeExpr = hasSourceScheme ? "source_scheme" : "0"

				let sql = """
				SELECT host_key, name, value, encrypted_value, path,
				       creation_utc, expires_utc, last_access_utc,
				       is_secure, is_httponly, samesite,
				       \(partExpr), \(crossExpr), \(schemeExpr)
				FROM cookies;
				"""
				try reader.query(sql) { stmt in
					if cancellation?.isCancelled == true { throw CancellationError() }
					let hostKey = SQLiteSnapshotReader.string(stmt, index: 0) ?? ""
					let name = SQLiteSnapshotReader.string(stmt, index: 1) ?? ""
					let plainValue = SQLiteSnapshotReader.string(stmt, index: 2) ?? ""
					let encryptedValue = SQLiteSnapshotReader.blob(stmt, index: 3) ?? Data()
					let path = SQLiteSnapshotReader.string(stmt, index: 4) ?? "/"
					let creationUS = ImportTimeConverter.unixMicrosFromWebKitMicros(SQLiteSnapshotReader.int64(stmt, index: 5))
					let rawExpiry = SQLiteSnapshotReader.int64(stmt, index: 6)
					let expiryUS: Int64
					if rawExpiry == 0 {
						expiryUS = 0
					} else {
						let converted = ImportTimeConverter.unixMicrosFromWebKitMicros(rawExpiry)
						// Positive (or negative) stored expiry at or before the Unix epoch is an expired tombstone,
						// not a live session cookie.
						if converted <= 0 {
							return
						}
						expiryUS = converted
					}
					let lastAccessUS = ImportTimeConverter.unixMicrosFromWebKitMicros(SQLiteSnapshotReader.int64(stmt, index: 7))
					let secure = SQLiteSnapshotReader.int32(stmt, index: 8) != 0
					let httpOnly = SQLiteSnapshotReader.int32(stmt, index: 9) != 0
					let rawSameSite = SQLiteSnapshotReader.int32(stmt, index: 10)
					let partitionSite = SQLiteSnapshotReader.string(stmt, index: 11)
					let crossSiteAncestor = SQLiteSnapshotReader.int32(stmt, index: 12) != 0
					let sourceScheme = SQLiteSnapshotReader.int32(stmt, index: 13)

					guard !hostKey.isEmpty, !name.isEmpty else {
						failedCount += 1
						return
					}

					var finalValue = plainValue
					if finalValue.isEmpty && !encryptedValue.isEmpty {
						do {
							finalValue = try ChromiumCrypto.decryptCookieValue(
								encryptedValue,
								hostKey: hostKey,
								dbMetaVersion: metaVersion,
								key: derivedKey
							)
						} catch {
							failedCount += 1
							return
						}
					}

					let cleanHost = hostKey.hasPrefix(".") ? String(hostKey.dropFirst()) : hostKey
					// Pass an empty domain for host-only cookies (no leading dot) and preserve the leading dot
					// for domain cookies so host-only cookies are never widened and __Host- cookies succeed.
					let cookieDomain = hostKey.hasPrefix(".") ? hostKey : ""
					let useHTTPS = secure || sourceScheme == 2
					let scheme = useHTTPS ? "https" : "http"
					let resolvedPath = path.isEmpty ? "/" : path
					let cookieURL = "\(scheme)://\(cleanHost)\(resolvedPath)"

					let sameSite: ImportedCookieSameSite
					switch rawSameSite {
					case 0: sameSite = .noRestriction
					case 1: sameSite = .lax
					case 2: sameSite = .strict
					default: sameSite = .unspecified
					}

					entries.append(
						ImportedCookieEntry(
							url: cookieURL,
							name: name,
							value: finalValue,
							domain: cookieDomain,
							path: resolvedPath,
							creationTimeUS: creationUS,
							expiryTimeUS: expiryUS,
							lastAccessTimeUS: lastAccessUS,
							secure: secure,
							httpOnly: httpOnly,
							sameSite: sameSite,
							partitionTopLevelSite: (partitionSite?.isEmpty == false) ? partitionSite : nil,
							partitionHasCrossSiteAncestor: crossSiteAncestor
						)
					)
				}
			}
		} catch is CancellationError {
			return .failure(.cancelled)
		} catch {
			return .failure(.failed(error.localizedDescription))
		}

		return .success((entries, failedCount))
	}

	// MARK: - Preferences Merger

	private static func readMergedPreferences(in profileURL: URL) -> [String: Any] {
		var merged: [String: Any] = [:]
		for fileName in ["Preferences", "Secure Preferences"] {
			let url = profileURL.appendingPathComponent(fileName, isDirectory: false)
			guard let data = try? Data(contentsOf: url),
			      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
				continue
			}
			merged = deepMerge(base: merged, overlay: dict)
		}
		return merged
	}

	private static func deepMerge(base: [String: Any], overlay: [String: Any]) -> [String: Any] {
		var result = base
		for (key, value) in overlay {
			if let existingDict = result[key] as? [String: Any],
			   let overlayDict = value as? [String: Any] {
				result[key] = deepMerge(base: existingDict, overlay: overlayDict)
			} else {
				result[key] = value
			}
		}
		return result
	}
}
