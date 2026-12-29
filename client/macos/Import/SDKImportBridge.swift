import Foundation

// MARK: - Import C ABI v2 Result Model

struct SDKImportBatchResult: Equatable, Sendable {
	let profile: ri_handle
	let requestID: UInt64
	let status: ri_status
	let importedCount: Int
	let skippedCount: Int
	let failedCount: Int

	init(
		profile: ri_handle = 0,
		requestID: UInt64 = 0,
		status: ri_status,
		importedCount: Int = 0,
		skippedCount: Int = 0,
		failedCount: Int = 0
	) {
		self.profile = profile
		self.requestID = requestID
		self.status = status
		self.importedCount = importedCount
		self.skippedCount = skippedCount
		self.failedCount = failedCount
	}

	init?(cResult: ri_import_result) {
		guard Int(cResult.struct_size) >= MemoryLayout<ri_import_result>.size else {
			return nil
		}
		self.profile = cResult.profile
		self.requestID = cResult.request_id
		self.status = cResult.status
		self.importedCount = Int(cResult.imported_count)
		self.skippedCount = Int(cResult.skipped_count)
		self.failedCount = Int(cResult.failed_count)
	}
}

// MARK: - Import Callback Lifetime Registry

private final class ImportLiveToken: @unchecked Sendable {
	weak var bridge: SDKBridge?
	let profile: ri_handle
	let requestID: UInt64
	var isCancelled = false

	init(bridge: SDKBridge, profile: ri_handle, requestID: UInt64) {
		self.bridge = bridge
		self.profile = profile
		self.requestID = requestID
	}
}

private enum ImportTokenRegistry {
	private static let lock = NSLock()
	private static var nextTokenID: UInt = 1
	private static var tokens: [UInt: ImportLiveToken] = [:]

	static func register(_ token: ImportLiveToken) -> UInt {
		lock.lock()
		defer { lock.unlock() }
		var id = nextTokenID
		nextTokenID &+= 1
		if nextTokenID == 0 {
			nextTokenID = 1
		}
		if id == 0 {
			id = 1
			nextTokenID = 2
		}
		tokens[id] = token
		return id
	}

	static func take(_ tokenID: UInt) -> ImportLiveToken? {
		lock.lock()
		defer { lock.unlock() }
		return tokens.removeValue(forKey: tokenID)
	}

	static func cancelAndRemove(_ tokenID: UInt) {
		lock.lock()
		let removed = tokens.removeValue(forKey: tokenID)
		removed?.isCancelled = true
		lock.unlock()
	}

	static var activeCount: Int {
		lock.lock()
		defer { lock.unlock() }
		return tokens.count
	}
}

private let receiveSDKImportResult: ri_import_callback = { context, resultPtr in
	guard let context else { return }
	let tokenID = UInt(bitPattern: context)
	guard let token = ImportTokenRegistry.take(tokenID), !token.isCancelled else {
		return
	}
	guard let bridge = token.bridge,
	      let pending = bridge.takePendingImport(tokenID: tokenID) else {
		return
	}
	let parsedResult: SDKImportBatchResult
	if let resultPtr, let parsed = SDKImportBatchResult(cResult: resultPtr.pointee) {
		parsedResult = parsed
	} else {
		parsedResult = SDKImportBatchResult(
			profile: token.profile,
			requestID: token.requestID,
			status: RI_FAILED
		)
	}
	bridge.deliverImportCompletion(parsedResult, completion: pending.completion)
}

// MARK: - C String Arena

private final class CStringArena {
	private var pointers: [UnsafeMutablePointer<CChar>] = []

	deinit {
		for ptr in pointers {
			let length = strlen(ptr)
			if length > 0 {
				_ = memset_s(ptr, length, 0, length)
			}
			free(ptr)
		}
	}

	func copy(_ string: String) -> UnsafePointer<CChar>? {
		guard let dup = strdup(string) else { return nil }
		pointers.append(dup)
		return UnsafePointer(dup)
	}

	func copyOptional(_ string: String?) -> UnsafePointer<CChar>? {
		guard let string, !string.isEmpty else { return nil }
		return copy(string)
	}
}

// MARK: - SDKBridge Batch Import Extension

extension SDKBridge {
	static let capabilityUnlimitedHistory: UInt64 = 1 << 36
	static let capabilityBrowserImport: UInt64 = 1 << 37

	var hasUnlimitedHistoryAPI: Bool {
		hasCapability(Self.capabilityUnlimitedHistory)
	}

	var hasBrowserImportAPI: Bool {
		hasAPIField(\.profile_import_autofill)
			&& hasCapability(Self.capabilityBrowserImport)
			&& api.pointee.profile_import_history != nil
			&& api.pointee.profile_import_favicons != nil
			&& api.pointee.profile_import_extensions != nil
			&& api.pointee.profile_import_passwords != nil
			&& api.pointee.profile_import_cookies != nil
			&& api.pointee.profile_import_search_engines != nil
			&& api.pointee.profile_import_autofill != nil
	}

	func cancelImportToken(_ tokenID: UInt) {
		ImportTokenRegistry.cancelAndRemove(tokenID)
	}

	func cancelPendingImport(requestID: UInt64, kind: PendingImportKind = .browserImport) {
		let cancelled = takePendingImports(requestID: requestID, kind: kind)
		for pending in cancelled {
			ImportTokenRegistry.cancelAndRemove(pending.tokenID)
			pending.completion(
				SDKImportBatchResult(
					profile: pending.profile,
					requestID: pending.requestID,
					status: RI_CANCELLED
				)
			)
		}
	}

	private func submitTrackedImport(
		profile: ri_handle,
		requestID: UInt64,
		kind: PendingImportKind = .browserImport,
		completion: @escaping (SDKImportBatchResult) -> Void,
		invoke: (UnsafeMutableRawPointer?) -> ri_status
	) -> ri_status {
		guard !isBridgeInvalidated else {
			return RI_NOT_READY
		}
		let token = ImportLiveToken(bridge: self, profile: profile, requestID: requestID)
		let tokenID = ImportTokenRegistry.register(token)
		guard registerPendingImport(
			profile: profile,
			requestID: requestID,
			tokenID: tokenID,
			kind: kind,
			completion: completion
		) else {
			ImportTokenRegistry.cancelAndRemove(tokenID)
			return RI_NOT_READY
		}
		let ctx = UnsafeMutableRawPointer(bitPattern: tokenID)
		let status = invoke(ctx)
		if status != RI_OK {
			_ = takePendingImport(tokenID: tokenID)
			ImportTokenRegistry.cancelAndRemove(tokenID)
		}
		return status
	}

	@discardableResult
	func importHistory(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedHistoryEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_history),
		      let fn = api.pointee.profile_import_history else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cEntries: [ri_import_history_entry] = entries.map { entry in
			var c = ri_import_history_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_history_entry>.size)
			c.url = arena.copy(entry.url)
			c.title = arena.copy(entry.title)
			c.visit_time_us = entry.visitTimeUS
			c.visit_count = entry.visitCount
			c.typed_count = entry.typedCount
			c.hidden = entry.hidden ? 1 : 0
			c.transition = entry.transition.cValue
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importFavicons(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedFaviconEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_favicons),
		      let fn = api.pointee.profile_import_favicons else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		var totalBytes = 0
		for entry in entries {
			totalBytes += entry.imageBytes.count
		}
		// Copy all favicon payloads into one contiguous slab so pinning uses O(1) stack depth.
		let slab = UnsafeMutableRawBufferPointer.allocate(byteCount: max(1, totalBytes), alignment: 1)
		defer { slab.deallocate() }

		var offset = 0
		var cEntries: [ri_import_favicon_entry] = []
		cEntries.reserveCapacity(entries.count)
		for entry in entries {
			let byteCount = entry.imageBytes.count
			let bytePtr: UnsafePointer<UInt8>?
			if byteCount > 0, let base = slab.baseAddress {
				let dest = base.advanced(by: offset)
				entry.imageBytes.copyBytes(to: UnsafeMutableRawBufferPointer(start: dest, count: byteCount))
				bytePtr = UnsafePointer(dest.assumingMemoryBound(to: UInt8.self))
				offset += byteCount
			} else {
				bytePtr = nil
			}
			var c = ri_import_favicon_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_favicon_entry>.size)
			c.page_url = arena.copy(entry.pageURL)
			c.icon_url = arena.copyOptional(entry.iconURL)
			c.image_bytes = bytePtr
			c.image_bytes_size = byteCount
			cEntries.append(c)
		}

		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importExtensions(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedExtensionEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_extensions),
		      let fn = api.pointee.profile_import_extensions else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cEntries: [ri_import_extension_entry] = entries.map { entry in
			var c = ri_import_extension_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_extension_entry>.size)
			c.extension_id = arena.copy(entry.extensionID)
			c.update_url = arena.copyOptional(entry.updateURL)
			c.pinned = entry.isPinned ? 1 : 0
			c.pinned_index = entry.pinnedIndex
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importPasswords(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedPasswordEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_passwords),
		      let fn = api.pointee.profile_import_passwords else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cEntries: [ri_import_password_entry] = entries.map { entry in
			var c = ri_import_password_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_password_entry>.size)
			c.origin_url = arena.copy(entry.originURL)
			c.signon_realm = arena.copyOptional(entry.signonRealm)
			c.action_url = arena.copyOptional(entry.actionURL)
			c.username_element = arena.copy(entry.usernameElement)
			c.username = arena.copy(entry.username)
			c.password_element = arena.copy(entry.passwordElement)
			c.password = arena.copy(entry.password)
			c.note = arena.copyOptional(entry.note)
			c.date_created_us = entry.dateCreatedUS
			c.date_last_used_us = entry.dateLastUsedUS
			c.blocked_by_user = entry.blockedByUser ? 1 : 0
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importCookies(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedCookieEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_cookies),
		      let fn = api.pointee.profile_import_cookies else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cEntries: [ri_import_cookie_entry] = entries.map { entry in
			var c = ri_import_cookie_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_cookie_entry>.size)
			c.url = arena.copy(entry.url)
			c.name = arena.copy(entry.name)
			c.value = arena.copy(entry.value)
			c.domain = arena.copy(entry.domain)
			c.path = arena.copy(entry.path)
			c.creation_time_us = entry.creationTimeUS
			c.expiry_time_us = entry.expiryTimeUS
			c.last_access_time_us = entry.lastAccessTimeUS
			c.secure = entry.secure ? 1 : 0
			c.http_only = entry.httpOnly ? 1 : 0
			c.same_site = entry.sameSite.cValue
			c.partition_top_level_site = arena.copyOptional(entry.partitionTopLevelSite)
			c.partition_has_cross_site_ancestor = entry.partitionHasCrossSiteAncestor ? 1 : 0
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importSearchEngines(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedSearchEngineEntry],
		kind: PendingImportKind = .browserImport,
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_search_engines),
		      let fn = api.pointee.profile_import_search_engines else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cEntries: [ri_import_search_engine_entry] = entries.map { entry in
			var c = ri_import_search_engine_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_search_engine_entry>.size)
			c.short_name = arena.copy(entry.shortName)
			c.keyword = arena.copy(entry.keyword)
			c.search_url = arena.copy(entry.searchURL)
			c.suggest_url = arena.copyOptional(entry.suggestURL)
			c.favicon_url = arena.copyOptional(entry.faviconURL)
			c.set_as_default = entry.setAsDefault ? 1 : 0
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, kind: kind, completion: completion) { ctx in
			cEntries.withUnsafeBufferPointer { buf in
				fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
			}
		}
	}

	@discardableResult
	func importAutofill(
		profile: ri_handle,
		requestID: UInt64,
		addresses: [ImportedAutofillAddress],
		cards: [ImportedAutofillCard],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_autofill),
		      let fn = api.pointee.profile_import_autofill else {
			return RI_UNSUPPORTED
		}
		guard !isBridgeInvalidated else { return RI_NOT_READY }
		if addresses.isEmpty && cards.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		let cAddresses: [ri_import_autofill_address] = addresses.map { addr in
			var c = ri_import_autofill_address()
			c.struct_size = UInt32(MemoryLayout<ri_import_autofill_address>.size)
			c.full_name = arena.copy(addr.fullName)
			c.company_name = arena.copy(addr.companyName)
			c.street_address = arena.copy(addr.streetAddress)
			c.city = arena.copy(addr.city)
			c.state = arena.copy(addr.state)
			c.postal_code = arena.copy(addr.postalCode)
			c.country_code = arena.copy(addr.countryCode)
			c.phone_number = arena.copy(addr.phoneNumber)
			c.email_address = arena.copy(addr.emailAddress)
			return c
		}
		let cCards: [ri_import_autofill_card] = cards.map { card in
			var c = ri_import_autofill_card()
			c.struct_size = UInt32(MemoryLayout<ri_import_autofill_card>.size)
			c.name_on_card = arena.copy(card.nameOnCard)
			c.card_number = arena.copy(card.cardNumber)
			c.expiration_month = card.expirationMonth
			c.expiration_year = card.expirationYear
			c.nickname = arena.copy(card.nickname)
			return c
		}
		return submitTrackedImport(profile: profile, requestID: requestID, completion: completion) { ctx in
			cAddresses.withUnsafeBufferPointer { addrBuf in
				cCards.withUnsafeBufferPointer { cardBuf in
					fn(
						profile,
						requestID,
						addrBuf.isEmpty ? nil : addrBuf.baseAddress,
						addrBuf.count,
						cardBuf.isEmpty ? nil : cardBuf.baseAddress,
						cardBuf.count,
						receiveSDKImportResult,
						ctx
					)
				}
			}
		}
	}
}
