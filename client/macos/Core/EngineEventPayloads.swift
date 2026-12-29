import Foundation

/// Deep-copied, immutable Swift value representation of `ri_context_menu_data`.
/// All C strings, string arrays, and recursive `dynamic_items` trees are copied
/// eagerly at the C ABI boundary so zero raw `UnsafePointer` values are retained.
struct EngineEventContextMenuData: Equatable, Sendable {
	let x: Int32
	let y: Int32
	let flags: UInt64
	let linkURL: String
	let srcURL: String
	let selectionText: String
	let searchProviderName: String
	let dynamicItems: [SDKDynamicMenuItem]
	let pageURL: String
	let frameURL: String
	let misspelledWord: String
	let dictionarySuggestions: [String]

	private static let maxDynamicItemDepth = 32

	static func copy(
		from pointer: UnsafePointer<ri_context_menu_data>,
		hasExtendedFields: Bool
	) -> EngineEventContextMenuData {
		let raw = UnsafeRawPointer(pointer)
		func load<T>(_ keyPath: KeyPath<ri_context_menu_data, T>) -> T {
			raw.load(fromByteOffset: MemoryLayout<ri_context_menu_data>.offset(of: keyPath)!, as: T.self)
		}

		let dynamicItems = copyDynamicItems(load(\.dynamic_items), count: load(\.dynamic_item_count), depth: 0)
		var pageURL = ""
		var frameURL = ""
		var misspelledWord = ""
		var dictionarySuggestions: [String] = []

		if hasExtendedFields {
			let structSize = Int(load(\.struct_size))
			let structSizeEnd = MemoryLayout<ri_context_menu_data>.offset(of: \.struct_size)! + MemoryLayout<UInt32>.size
			if structSize >= structSizeEnd {
				func hasField<T>(_ keyPath: KeyPath<ri_context_menu_data, T>) -> Bool {
					structSize >= MemoryLayout<ri_context_menu_data>.offset(of: keyPath)! + MemoryLayout<T>.size
				}
				if hasField(\.page_url) { pageURL = load(\.page_url).map { String(cString: $0) } ?? "" }
				if hasField(\.frame_url) { frameURL = load(\.frame_url).map { String(cString: $0) } ?? "" }
				if hasField(\.misspelled_word) { misspelledWord = load(\.misspelled_word).map { String(cString: $0) } ?? "" }
				if hasField(\.dictionary_suggestions),
				   hasField(\.dictionary_suggestion_count),
				   let suggestionsPtr = load(\.dictionary_suggestions) {
					let count = load(\.dictionary_suggestion_count)
					if count > 0 {
						dictionarySuggestions.reserveCapacity(count)
						for index in 0..<count {
							if let rawWord = suggestionsPtr[index] {
								dictionarySuggestions.append(String(cString: rawWord))
							}
						}
					}
				}
			}
		}

		return EngineEventContextMenuData(
			x: load(\.x),
			y: load(\.y),
			flags: load(\.flags),
			linkURL: load(\.link_url).map { String(cString: $0) } ?? "",
			srcURL: load(\.src_url).map { String(cString: $0) } ?? "",
			selectionText: load(\.selection_text).map { String(cString: $0) } ?? "",
			searchProviderName: load(\.search_provider_name).map { String(cString: $0) } ?? "",
			dynamicItems: dynamicItems,
			pageURL: pageURL,
			frameURL: frameURL,
			misspelledWord: misspelledWord,
			dictionarySuggestions: dictionarySuggestions
		)
	}

	private static func copyDynamicItems(
		_ items: UnsafePointer<ri_context_menu_item>?,
		count: Int,
		depth: Int
	) -> [SDKDynamicMenuItem] {
		guard let items, count > 0, depth < maxDynamicItemDepth else { return [] }
		let buffer = UnsafeBufferPointer(start: items, count: count)
		return buffer.map { entry in
			let iconData: Data = (entry.icon_png != nil && entry.icon_png_size > 0)
				? Data(bytes: entry.icon_png!, count: entry.icon_png_size)
				: Data()
			return SDKDynamicMenuItem(
				commandID: entry.command_id,
				type: SDKDynamicMenuItemType(cValue: entry.type),
				label: entry.label.map { String(cString: $0) } ?? "",
				enabled: entry.enabled != 0,
				checked: entry.checked != 0,
				iconPNGData: iconData,
				children: copyDynamicItems(entry.children, count: entry.child_count, depth: depth + 1)
			)
		}
	}
}

/// Deep-copied representation of `ri_find_data`.
struct EngineFindResultData: Equatable, Sendable {
	let requestID: UInt64
	let numberOfMatches: Int32
	let activeMatchOrdinal: Int32
	let finalUpdate: Bool

	init(cData: ri_find_data) {
		self.requestID = cData.request_id
		self.numberOfMatches = cData.number_of_matches
		self.activeMatchOrdinal = cData.active_match_ordinal
		self.finalUpdate = cData.final_update != 0
	}
}

/// Deep-copied representation of `ri_download_data`.
struct EngineDownloadData: Equatable, Sendable {
	let downloadID: UInt64
	let state: ri_download_state
	let receivedBytes: Int64
	let totalBytes: Int64
	let targetPath: String
	let mimeType: String
	let fileName: String

	init(cData: ri_download_data) {
		self.downloadID = cData.download_id
		self.state = cData.state
		self.receivedBytes = cData.received_bytes
		self.totalBytes = cData.total_bytes
		self.targetPath = cData.target_path.map { String(cString: $0) } ?? ""
		self.mimeType = cData.mime_type.map { String(cString: $0) } ?? ""
		self.fileName = cData.file_name.map { String(cString: $0) } ?? ""
	}
}

/// Deep-copied representation of `ri_color_chooser_data`.
struct EngineColorChooserData: Equatable, Sendable {
	let r: UInt8
	let g: UInt8
	let b: UInt8
	let a: UInt8

	init?(rawPointer: UnsafePointer<ri_color_chooser_data>) {
		let structSize = UnsafeRawPointer(rawPointer).load(as: UInt32.self)
		guard Int(structSize) >= MemoryLayout<ri_color_chooser_data>.size else { return nil }
		let cData = rawPointer.pointee
		self.r = cData.r
		self.g = cData.g
		self.b = cData.b
		self.a = cData.a
	}
}

/// Fully owned, immutable Swift value-type copy of a C ABI `ri_event` and all
/// stack-borrowed sub-structs, byte buffers, and string arrays.
struct EngineEvent: Equatable, Sendable {
	let type: ri_event_type
	let profile: ri_handle
	let tab: ri_handle
	let relatedTab: ri_handle
	let requestID: UInt64
	let code: Int32
	let text: String?
	let url: String?
	let progress: Double
	let booleanFlag: Int32
	let hasFaviconFields: Bool
	let faviconPNG: Data?
	let pageURL: String?
	let contextMenu: EngineEventContextMenuData?
	let findResult: EngineFindResultData?
	let download: EngineDownloadData?
	let devtools: SDKDevToolsState?
	let themeColor: SDKThemeColor?
	let navigation: SDKNavigationData?
	let extensionPopup: SDKExtensionPopupEvent?
	let extensionPrompt: SDKExtensionPromptRequest?
	let authChallenge: SDKAuthChallenge?
	let jsDialog: SDKJsDialog?
	let colorChooser: EngineColorChooserData?
	let passwordPrompt: SDKPasswordPrompt?
	let autofillPrompt: SDKAutofillPrompt?

	var trimmedFaviconPageURL: String? {
		guard let pageURL else { return nil }
		let trimmed = pageURL.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? nil : trimmed
	}

	init(
		type: ri_event_type,
		profile: ri_handle = 0,
		tab: ri_handle = 0,
		relatedTab: ri_handle = 0,
		requestID: UInt64 = 0,
		code: Int32 = Int32(RI_OK.rawValue),
		text: String? = nil,
		url: String? = nil,
		progress: Double = 0.0,
		booleanFlag: Int32 = 0,
		hasFaviconFields: Bool = false,
		faviconPNG: Data? = nil,
		pageURL: String? = nil,
		contextMenu: EngineEventContextMenuData? = nil,
		findResult: EngineFindResultData? = nil,
		download: EngineDownloadData? = nil,
		devtools: SDKDevToolsState? = nil,
		themeColor: SDKThemeColor? = nil,
		navigation: SDKNavigationData? = nil,
		extensionPopup: SDKExtensionPopupEvent? = nil,
		extensionPrompt: SDKExtensionPromptRequest? = nil,
		authChallenge: SDKAuthChallenge? = nil,
		jsDialog: SDKJsDialog? = nil,
		colorChooser: EngineColorChooserData? = nil,
		passwordPrompt: SDKPasswordPrompt? = nil,
		autofillPrompt: SDKAutofillPrompt? = nil
	) {
		self.type = type
		self.profile = profile
		self.tab = tab
		self.relatedTab = relatedTab
		self.requestID = requestID
		self.code = code
		self.text = text
		self.url = url
		self.progress = progress
		self.booleanFlag = booleanFlag
		self.hasFaviconFields = hasFaviconFields
		self.faviconPNG = faviconPNG
		self.pageURL = pageURL
		self.contextMenu = contextMenu
		self.findResult = findResult
		self.download = download
		self.devtools = devtools
		self.themeColor = themeColor
		self.navigation = navigation
		self.extensionPopup = extensionPopup
		self.extensionPrompt = extensionPrompt
		self.authChallenge = authChallenge
		self.jsDialog = jsDialog
		self.colorChooser = colorChooser
		self.passwordPrompt = passwordPrompt
		self.autofillPrompt = autofillPrompt
	}

	/// Validates `ri_event.struct_size` and every sub-struct's `struct_size`, then
	/// eagerly deep-copies all stack-borrowed pointers into Swift value types.
	init?(rawEventPtr: UnsafePointer<ri_event>, hasExtendedContextMenuFields: Bool) {
		let raw = UnsafeRawPointer(rawEventPtr)
		let rawStructSize = Int(raw.load(fromByteOffset: MemoryLayout<ri_event>.offset(of: \.struct_size)!, as: UInt32.self))
		let minHeaderEnd = MemoryLayout<ri_event>.offset(of: \.url)! + MemoryLayout<UnsafePointer<CChar>?>.size
		if rawStructSize > 0 && rawStructSize < minHeaderEnd {
			return nil
		}

		// Legacy zero-initialized test structs (`struct_size == 0`) expose base v2 fields up
		// through `download` while keeping appended v2 fields gated off (matching `eventHasField`).
		let baseLimit = rawStructSize == 0
			? MemoryLayout<ri_event>.offset(of: \.download)! + MemoryLayout<UnsafePointer<ri_download_data>?>.size
			: rawStructSize
		let extendedLimit = rawStructSize

		func loadBase<T>(_ keyPath: KeyPath<ri_event, T>, fallback: T) -> T {
			let offset = MemoryLayout<ri_event>.offset(of: keyPath)!
			return baseLimit >= offset + MemoryLayout<T>.size ? raw.load(fromByteOffset: offset, as: T.self) : fallback
		}
		func hasExtended<T>(_ keyPath: KeyPath<ri_event, T>) -> Bool {
			extendedLimit >= MemoryLayout<ri_event>.offset(of: keyPath)! + MemoryLayout<T>.size
		}
		func loadExtended<T>(_ keyPath: KeyPath<ri_event, T>) -> T? {
			let offset = MemoryLayout<ri_event>.offset(of: keyPath)!
			return extendedLimit >= offset + MemoryLayout<T>.size ? raw.load(fromByteOffset: offset, as: T.self) : nil
		}
		func hasValidSubStructSize<T>(_ ptr: UnsafePointer<T>) -> Bool {
			Int(UnsafeRawPointer(ptr).load(as: UInt32.self)) >= MemoryLayout<T>.size
		}

		let type = loadBase(\.type, fallback: ri_event_type(rawValue: 0))
		let profile = loadBase(\.profile, fallback: 0)
		let tab = loadBase(\.tab, fallback: 0)
		let relatedTab = loadBase(\.related_tab, fallback: 0)
		let requestID = loadBase(\.request_id, fallback: 0)
		let code = loadBase(\.code, fallback: 0)
		let text = loadBase(\.text, fallback: nil).map { String(cString: $0) }
		let url = loadBase(\.url, fallback: nil).map { String(cString: $0) }
		let progress = loadBase(\.progress, fallback: 0.0)
		let booleanFlag = loadBase(\.boolean_flag, fallback: 0)

		let contextMenu = loadBase(\.context_menu, fallback: nil).map {
			EngineEventContextMenuData.copy(from: $0, hasExtendedFields: hasExtendedContextMenuFields)
		}
		let findResult = loadBase(\.find_result, fallback: nil).map { EngineFindResultData(cData: $0.pointee) }
		let download = loadBase(\.download, fallback: nil).map { EngineDownloadData(cData: $0.pointee) }

		let hasFaviconFields = hasExtended(\.favicon_png_size)
		let faviconPNG: Data?
		if hasFaviconFields,
		   let rawBytes = loadExtended(\.favicon_png) ?? nil,
		   let byteCount = loadExtended(\.favicon_png_size),
		   byteCount > 0 {
			faviconPNG = Data(bytes: rawBytes, count: byteCount)
		} else {
			faviconPNG = nil
		}

		let pageURL: String? = (loadExtended(\.page_url) ?? nil).map { String(cString: $0) }
		let devtools = (loadExtended(\.devtools) ?? nil).flatMap { hasValidSubStructSize($0) ? SDKDevToolsState(cState: $0.pointee) : nil }
		let themeColor = (loadExtended(\.theme_color) ?? nil).flatMap { hasValidSubStructSize($0) ? SDKThemeColor(cColor: $0.pointee) : nil }
		let navigation = (loadExtended(\.navigation) ?? nil).flatMap { hasValidSubStructSize($0) ? SDKNavigationData(cData: $0.pointee) : nil }

		let extensionPopup: SDKExtensionPopupEvent? = (loadExtended(\.extension_popup) ?? nil).flatMap { ptr in
			guard hasValidSubStructSize(ptr) else { return nil }
			let data = ptr.pointee
			return SDKExtensionPopupEvent(
				popupHandle: data.popup != 0 ? data.popup : relatedTab,
				profileHandle: profile,
				tabHandle: tab,
				extensionID: data.extension_id.map { String(cString: $0) } ?? text ?? "",
				url: url ?? "",
				width: Int(data.width),
				height: Int(data.height)
			)
		}
		let extensionPrompt = (loadExtended(\.extension_prompt) ?? nil).flatMap { ptr in
			hasValidSubStructSize(ptr)
				? Self.copyExtensionPrompt(requestID: requestID, profile: profile, tab: tab, fallbackExtensionID: text, cData: ptr.pointee)
				: nil
		}
		let authChallenge = (loadExtended(\.auth_challenge) ?? nil).flatMap { hasValidSubStructSize($0) ? SDKAuthChallenge(cData: $0.pointee) : nil }
		let jsDialog = (loadExtended(\.js_dialog) ?? nil).flatMap { hasValidSubStructSize($0) ? SDKJsDialog(cData: $0.pointee, origin: url ?? "") : nil }
		let colorChooser = (loadExtended(\.color_chooser) ?? nil).flatMap { EngineColorChooserData(rawPointer: $0) }
		let passwordPrompt = (loadExtended(\.password_prompt) ?? nil).flatMap {
			hasValidSubStructSize($0) ? SDKPasswordPrompt(requestID: requestID, tabHandle: tab, cData: $0.pointee) : nil
		}
		let autofillPrompt = (loadExtended(\.autofill_prompt) ?? nil).flatMap {
			hasValidSubStructSize($0) ? SDKAutofillPrompt(requestID: requestID, tabHandle: tab, cData: $0.pointee) : nil
		}

		self.init(
			type: type,
			profile: profile,
			tab: tab,
			relatedTab: relatedTab,
			requestID: requestID,
			code: code,
			text: text,
			url: url,
			progress: progress,
			booleanFlag: booleanFlag,
			hasFaviconFields: hasFaviconFields,
			faviconPNG: faviconPNG,
			pageURL: pageURL,
			contextMenu: contextMenu,
			findResult: findResult,
			download: download,
			devtools: devtools,
			themeColor: themeColor,
			navigation: navigation,
			extensionPopup: extensionPopup,
			extensionPrompt: extensionPrompt,
			authChallenge: authChallenge,
			jsDialog: jsDialog,
			colorChooser: colorChooser,
			passwordPrompt: passwordPrompt,
			autofillPrompt: autofillPrompt
		)
	}

	private static func copyExtensionPrompt(
		requestID: UInt64,
		profile: ri_handle,
		tab: ri_handle,
		fallbackExtensionID: String?,
		cData: ri_extension_prompt_data
	) -> SDKExtensionPromptRequest? {
		guard Int(cData.struct_size) >= MemoryLayout<ri_extension_prompt_data>.size,
		      let kind = SDKExtensionPromptKind(cValue: cData.kind) else {
			return nil
		}
		var warnings: [String] = []
		if let rawWarnings = cData.permission_warnings, cData.permission_warning_count > 0 {
			warnings.reserveCapacity(cData.permission_warning_count)
			for ptr in UnsafeBufferPointer(start: rawWarnings, count: cData.permission_warning_count) {
				if let ptr {
					let entry = String(cString: ptr)
					if !entry.isEmpty { warnings.append(entry) }
				}
			}
		}
		let iconData = (cData.icon_png != nil && cData.icon_png_size > 0)
			? Data(bytes: cData.icon_png!, count: cData.icon_png_size)
			: Data()
		return SDKExtensionPromptRequest(
			requestID: requestID,
			profileHandle: profile,
			tabHandle: tab,
			kind: kind,
			extensionID: cData.extension_id.map { String(cString: $0) } ?? fallbackExtensionID ?? "",
			extensionName: cData.extension_name.map { String(cString: $0) } ?? "",
			extensionVersion: cData.extension_version.map { String(cString: $0) } ?? "",
			title: cData.title.map { String(cString: $0) } ?? "",
			message: cData.message.map { String(cString: $0) } ?? "",
			acceptLabel: cData.accept_label.map { String(cString: $0) } ?? "",
			cancelLabel: cData.cancel_label.map { String(cString: $0) } ?? "",
			permissionsHeading: cData.permissions_heading.map { String(cString: $0) } ?? "",
			permissionWarnings: warnings,
			iconPNGData: iconData,
			showCheckbox: cData.show_checkbox != 0,
			checkboxLabel: cData.checkbox_label.map { String(cString: $0) } ?? ""
		)
	}
}
