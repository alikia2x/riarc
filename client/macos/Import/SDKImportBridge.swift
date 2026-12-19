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

// MARK: - Callback Lifetime Box

private final class SDKImportCallbackBox {
	let completion: (SDKImportBatchResult) -> Void

	init(completion: @escaping (SDKImportBatchResult) -> Void) {
		self.completion = completion
	}
}

private let receiveSDKImportResult: ri_import_callback = { context, resultPtr in
	guard let context else { return }
	let box = Unmanaged<SDKImportCallbackBox>.fromOpaque(context).takeRetainedValue()
	if let resultPtr, let parsed = SDKImportBatchResult(cResult: resultPtr.pointee) {
		box.completion(parsed)
	} else {
		box.completion(SDKImportBatchResult(status: RI_FAILED))
	}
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
			return c
		}
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cEntries.withUnsafeBufferPointer { buf in
			fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
		}
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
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
		if entries.isEmpty {
			completion(SDKImportBatchResult(profile: profile, requestID: requestID, status: RI_OK))
			return RI_OK
		}
		let arena = CStringArena()
		var retainedBuffers: [[UInt8]] = []
		retainedBuffers.reserveCapacity(entries.count)
		var cEntries: [ri_import_favicon_entry] = []
		cEntries.reserveCapacity(entries.count)

		for entry in entries {
			let bytes = Array(entry.imageBytes)
			retainedBuffers.append(bytes)
			var c = ri_import_favicon_entry()
			c.struct_size = UInt32(MemoryLayout<ri_import_favicon_entry>.size)
			c.page_url = arena.copy(entry.pageURL)
			c.icon_url = arena.copyOptional(entry.iconURL)
			c.image_bytes_size = bytes.count
			cEntries.append(c)
		}

		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		// Keep byte buffers pinned for the synchronous C ABI call (ri_import.cc copies/decodes before returning).
		func invoke(at index: Int) -> ri_status {
			if index == retainedBuffers.count {
				return cEntries.withUnsafeBufferPointer { buf in
					fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
				}
			}
			return retainedBuffers[index].withUnsafeBufferPointer { byteBuf in
				cEntries[index].image_bytes = byteBuf.baseAddress
				return invoke(at: index + 1)
			}
		}

		let status = invoke(at: 0)
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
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
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cEntries.withUnsafeBufferPointer { buf in
			fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
		}
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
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
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cEntries.withUnsafeBufferPointer { buf in
			fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
		}
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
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
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cEntries.withUnsafeBufferPointer { buf in
			fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
		}
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
	}

	@discardableResult
	func importSearchEngines(
		profile: ri_handle,
		requestID: UInt64,
		entries: [ImportedSearchEngineEntry],
		completion: @escaping (SDKImportBatchResult) -> Void
	) -> ri_status {
		guard hasAPIField(\.profile_import_search_engines),
		      let fn = api.pointee.profile_import_search_engines else {
			return RI_UNSUPPORTED
		}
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
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cEntries.withUnsafeBufferPointer { buf in
			fn(profile, requestID, buf.baseAddress, buf.count, receiveSDKImportResult, ctx)
		}
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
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
		let box = SDKImportCallbackBox(completion: completion)
		let ctx = Unmanaged.passRetained(box).toOpaque()
		let status = cAddresses.withUnsafeBufferPointer { addrBuf in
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
		if status != RI_OK {
			Unmanaged<SDKImportCallbackBox>.fromOpaque(ctx).release()
		}
		return status
	}
}
