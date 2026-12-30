import Foundation

/// Owns a heap-allocated NUL-terminated C string and frees it on deallocation.
/// Used for `ri_sdk_info` string pointers that must remain valid after `get_info` returns.
final class TestOwnedCString {
	private let rawPointer: UnsafeMutablePointer<CChar>

	var pointer: UnsafePointer<CChar> {
		UnsafePointer(rawPointer)
	}

	init(_ value: String) {
		guard let duplicated = strdup(value) else {
			preconditionFailure("strdup failed for TestOwnedCString")
		}
		self.rawPointer = duplicated
	}

	deinit {
		free(rawPointer)
	}
}

/// Scoped allocation arena for C strings, byte buffers, and C struct arrays borrowed
/// during synchronous `ri_api_v2` callbacks. All allocations are freed on `deinit`.
final class TestCStringArena {
	private var cleanups: [() -> Void] = []

	deinit {
		for cleanup in cleanups.reversed() {
			cleanup()
		}
	}

	func copy(_ string: String) -> UnsafePointer<CChar>? {
		guard let duplicated = strdup(string) else { return nil }
		cleanups.append { free(duplicated) }
		return UnsafePointer(duplicated)
	}

	func copyOptional(_ string: String?) -> UnsafePointer<CChar>? {
		guard let string else { return nil }
		return copy(string)
	}

	func copyBytes(_ data: Data) -> (UnsafePointer<UInt8>?, Int) {
		guard !data.isEmpty else { return (nil, 0) }
		let count = data.count
		let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
		data.copyBytes(to: buffer, count: count)
		cleanups.append { buffer.deallocate() }
		return (UnsafePointer(buffer), count)
	}

	func copyArray<T>(_ elements: [T]) -> (UnsafePointer<T>?, Int) {
		guard !elements.isEmpty else { return (nil, 0) }
		let buffer = UnsafeMutableBufferPointer<T>.allocate(capacity: elements.count)
		_ = buffer.initialize(from: elements)
		cleanups.append {
			buffer.deinitialize()
			buffer.deallocate()
		}
		return (UnsafePointer(buffer.baseAddress), elements.count)
	}
}

/// Pure, zero-leak C ABI v2 marshaling helpers shared by `TestSDKHost`.
enum TestSDKHostMarshaling {
	static func writeUTF8Buffer(
		_ value: String,
		buffer: UnsafeMutablePointer<CChar>?,
		bufferSize: Int,
		outLength: UnsafeMutablePointer<Int>?
	) -> ri_status {
		let utf8 = Array(value.utf8)
		outLength?.pointee = utf8.count
		guard let buffer else {
			return RI_OK
		}
		guard bufferSize > 0 else {
			return RI_INVALID_ARGUMENT
		}
		let copyCount = min(utf8.count, bufferSize - 1)
		for index in 0..<copyCount {
			buffer[index] = CChar(bitPattern: utf8[index])
		}
		buffer[copyCount] = 0
		return RI_OK
	}

	static func withCSecurityInfo(
		_ info: SDKSecurityInfo,
		_ body: (UnsafePointer<ri_security_info>) -> Void
	) {
		let arena = TestCStringArena()
		let cCerts: [ri_der_certificate] = info.derCertificates.map { der in
			let (ptr, count) = arena.copyBytes(der)
			return ri_der_certificate(der: ptr, der_size: count)
		}
		let (certsPtr, certCount) = arena.copyArray(cCerts)
		var cInfo = ri_security_info()
		cInfo.struct_size = UInt32(MemoryLayout<ri_security_info>.size)
		cInfo.state = info.state.cValue
		cInfo.has_cert_error = info.hasCertError ? 1 : 0
		cInfo.has_mixed_content = info.hasMixedContent ? 1 : 0
		cInfo.cert_status = info.certStatus
		cInfo.subject_name = arena.copy(info.subjectName)
		cInfo.issuer_name = arena.copy(info.issuerName)
		cInfo.valid_start_us = info.validStart.map { Int64(($0.timeIntervalSince1970 * 1_000_000.0).rounded()) } ?? 0
		cInfo.valid_expiry_us = info.validExpiry.map { Int64(($0.timeIntervalSince1970 * 1_000_000.0).rounded()) } ?? 0
		cInfo.certificates = certsPtr
		cInfo.cert_count = certCount
		withUnsafePointer(to: &cInfo) { body($0) }
	}

	static func withCNavigationStack(
		_ stack: SDKNavigationStack,
		_ body: (UnsafePointer<ri_navigation_stack>) -> Void
	) {
		let arena = TestCStringArena()
		let cEntries: [ri_navigation_entry] = stack.entries.map { entry in
			ri_navigation_entry(
				index: Int32(entry.index),
				title: arena.copy(entry.title),
				url: arena.copy(entry.url)
			)
		}
		let (entriesPtr, entryCount) = arena.copyArray(cEntries)
		var cStack = ri_navigation_stack()
		cStack.struct_size = UInt32(MemoryLayout<ri_navigation_stack>.size)
		cStack.current_index = Int32(stack.currentIndex)
		cStack.entries = entriesPtr
		cStack.entry_count = entryCount
		withUnsafePointer(to: &cStack) { body($0) }
	}

	static func withCExtensionList(
		_ extensions: [SDKExtensionInfo],
		_ body: (UnsafePointer<ri_extension_list>) -> Void
	) {
		let arena = TestCStringArena()
		let cItems: [ri_extension_info] = extensions.map { item in
			let (iconPtr, iconSize) = arena.copyBytes(item.iconPNGData)
			var c = ri_extension_info()
			c.struct_size = UInt32(MemoryLayout<ri_extension_info>.size)
			c.extension_id = arena.copy(item.id)
			c.name = arena.copy(item.name)
			c.short_name = arena.copy(item.shortName)
			c.version = arena.copy(item.version)
			c.description = arena.copy(item.description)
			c.homepage_url = arena.copy(item.homepageURL)
			c.action_title = arena.copy(item.actionTitle)
			c.badge_text = arena.copy(item.badgeText)
			c.badge_text_color = item.badgeTextColorARGB
			c.badge_background_color = item.badgeBackgroundColorARGB
			c.flags = item.flags.rawValue
			c.pinned_index = Int32(item.pinnedIndex)
			c.site_access = item.siteAccess.cValue
			c.icon_png = iconPtr
			c.icon_png_size = iconSize
			return c
		}
		let (itemsPtr, itemCount) = arena.copyArray(cItems)
		var cList = ri_extension_list()
		cList.struct_size = UInt32(MemoryLayout<ri_extension_list>.size)
		cList.item_struct_size = UInt32(MemoryLayout<ri_extension_info>.size)
		cList.items = itemsPtr
		cList.count = itemCount
		withUnsafePointer(to: &cList) { body($0) }
	}

	private static func marshalContextMenuItem(
		_ item: SDKDynamicMenuItem,
		arena: TestCStringArena
	) -> ri_context_menu_item {
		let (iconPtr, iconSize) = arena.copyBytes(item.iconPNGData)
		let cChildren = item.children.map { marshalContextMenuItem($0, arena: arena) }
		let (childrenPtr, childCount) = arena.copyArray(cChildren)
		let cType: ri_context_menu_item_type
		switch item.type {
		case .command: cType = RI_CONTEXT_ITEM_COMMAND
		case .check: cType = RI_CONTEXT_ITEM_CHECK
		case .radio: cType = RI_CONTEXT_ITEM_RADIO
		case .separator: cType = RI_CONTEXT_ITEM_SEPARATOR
		case .submenu: cType = RI_CONTEXT_ITEM_SUBMENU
		}
		return ri_context_menu_item(
			command_id: item.commandID,
			type: cType,
			label: arena.copy(item.label),
			enabled: item.enabled ? 1 : 0,
			checked: item.checked ? 1 : 0,
			icon_png: iconPtr,
			icon_png_size: iconSize,
			children: childrenPtr,
			child_count: childCount
		)
	}

	static func withCExtensionActionMenu(
		_ menu: SDKExtensionActionMenuSnapshot,
		_ body: (UnsafePointer<ri_extension_action_menu>) -> Void
	) {
		let arena = TestCStringArena()
		let cItems = menu.items.map { marshalContextMenuItem($0, arena: arena) }
		let (itemsPtr, itemCount) = arena.copyArray(cItems)
		var cMenu = ri_extension_action_menu()
		cMenu.struct_size = UInt32(MemoryLayout<ri_extension_action_menu>.size)
		cMenu.request_id = menu.requestID
		cMenu.extension_id = arena.copy(menu.extensionID)
		cMenu.items = itemsPtr
		cMenu.item_count = itemCount
		withUnsafePointer(to: &cMenu) { body($0) }
	}

	static func withCExtensionCommandList(
		_ commands: [SDKExtensionCommand],
		_ body: (UnsafePointer<ri_extension_command_list>) -> Void
	) {
		let arena = TestCStringArena()
		let cCommands: [ri_extension_command] = commands.map { cmd in
			var c = ri_extension_command()
			c.struct_size = UInt32(MemoryLayout<ri_extension_command>.size)
			c.extension_id = arena.copy(cmd.extensionID)
			c.command_name = arena.copy(cmd.commandName)
			c.description = arena.copy(cmd.description)
			c.shortcut = arena.copy(cmd.shortcut)
			c.is_active = cmd.isActive ? 1 : 0
			c.is_global = cmd.isGlobal ? 1 : 0
			c.is_action_command = cmd.isActionCommand ? 1 : 0
			c.key_code = cmd.keyCode
			c.modifiers = cmd.modifiers
			return c
		}
		let (itemsPtr, itemCount) = arena.copyArray(cCommands)
		var cList = ri_extension_command_list()
		cList.struct_size = UInt32(MemoryLayout<ri_extension_command_list>.size)
		cList.item_struct_size = UInt32(MemoryLayout<ri_extension_command>.size)
		cList.items = itemsPtr
		cList.count = itemCount
		withUnsafePointer(to: &cList) { body($0) }
	}
}
