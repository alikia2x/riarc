import AppKit
import Foundation

// MARK: - Extension C ABI v2 Models

enum SDKExtensionSiteAccess: Int, Equatable, Hashable, Sendable {
	case none = 0
	case onClick = 1
	case onSite = 2
	case onAllSites = 3

	init(cValue: ri_extension_site_access) {
		switch cValue {
		case RI_EXTENSION_SITE_ACCESS_ON_CLICK: self = .onClick
		case RI_EXTENSION_SITE_ACCESS_ON_SITE: self = .onSite
		case RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES: self = .onAllSites
		default: self = .none
		}
	}

	var cValue: ri_extension_site_access {
		switch self {
		case .none: return RI_EXTENSION_SITE_ACCESS_NONE
		case .onClick: return RI_EXTENSION_SITE_ACCESS_ON_CLICK
		case .onSite: return RI_EXTENSION_SITE_ACCESS_ON_SITE
		case .onAllSites: return RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES
		}
	}
}

struct SDKExtensionFlags: OptionSet, Equatable, Hashable, Sendable {
	let rawValue: UInt32

	static let enabled = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_ENABLED))
	static let pinned = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_PINNED))
	static let canPin = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_CAN_PIN))
	static let fromWebstore = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_FROM_WEBSTORE))
	static let unpacked = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_UNPACKED))
	static let hasOptionsPage = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_HAS_OPTIONS_PAGE))
	static let hasPopup = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_HAS_POPUP))
	static let actionEnabled = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_ACTION_ENABLED))
	static let wantsToRun = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_WANTS_TO_RUN))
	static let canUninstall = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_CAN_UNINSTALL))
	static let forcePinned = SDKExtensionFlags(rawValue: UInt32(RI_EXTENSION_FLAG_FORCE_PINNED))
}

struct SDKExtensionInfo: Identifiable, Equatable, Sendable {
	let id: String
	let name: String
	let shortName: String
	let version: String
	let description: String
	let homepageURL: String
	let actionTitle: String
	let badgeText: String
	let badgeTextColorARGB: UInt32
	let badgeBackgroundColorARGB: UInt32
	let flags: SDKExtensionFlags
	let pinnedIndex: Int
	let siteAccess: SDKExtensionSiteAccess
	let iconPNGData: Data

	var isEnabled: Bool { flags.contains(.enabled) }
	var isPinned: Bool { flags.contains(.pinned) }
	var canPin: Bool { flags.contains(.canPin) }
	var isFromWebstore: Bool { flags.contains(.fromWebstore) }
	var isUnpacked: Bool { flags.contains(.unpacked) }
	var hasOptionsPage: Bool { flags.contains(.hasOptionsPage) }
	var hasPopup: Bool { flags.contains(.hasPopup) }
	var isActionEnabled: Bool { flags.contains(.actionEnabled) }
	var wantsToRun: Bool { flags.contains(.wantsToRun) }
	var canUninstall: Bool { flags.contains(.canUninstall) }
	var isForcePinned: Bool { flags.contains(.forcePinned) }

	var displayTitle: String {
		let trimmedAction = actionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedAction.isEmpty {
			return trimmedAction
		}
		return name
	}

	var displayMenuName: String {
		let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedName.isEmpty {
			return trimmedName
		}
		return shortName.isEmpty ? id : shortName
	}

	var badgeTextColor: NSColor? {
		Self.nsColor(fromARGB: badgeTextColorARGB)
	}

	var badgeBackgroundColor: NSColor? {
		Self.nsColor(fromARGB: badgeBackgroundColorARGB)
	}

	static func nsColor(fromARGB argb: UInt32) -> NSColor? {
		guard argb != 0 else { return nil }
		let a = CGFloat((argb >> 24) & 0xFF) / 255.0
		guard a > 0 else { return nil }
		let r = CGFloat((argb >> 16) & 0xFF) / 255.0
		let g = CGFloat((argb >> 8) & 0xFF) / 255.0
		let b = CGFloat(argb & 0xFF) / 255.0
		return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
	}

	init(
		id: String,
		name: String,
		shortName: String = "",
		version: String = "",
		description: String = "",
		homepageURL: String = "",
		actionTitle: String = "",
		badgeText: String = "",
		badgeTextColorARGB: UInt32 = 0,
		badgeBackgroundColorARGB: UInt32 = 0,
		flags: SDKExtensionFlags = [.enabled, .canPin, .actionEnabled, .canUninstall],
		pinnedIndex: Int = -1,
		siteAccess: SDKExtensionSiteAccess = .none,
		iconPNGData: Data = Data()
	) {
		self.id = id
		self.name = name
		self.shortName = shortName.isEmpty ? name : shortName
		self.version = version
		self.description = description
		self.homepageURL = homepageURL
		self.actionTitle = actionTitle.isEmpty ? name : actionTitle
		self.badgeText = badgeText
		self.badgeTextColorARGB = badgeTextColorARGB
		self.badgeBackgroundColorARGB = badgeBackgroundColorARGB
		self.flags = flags
		self.pinnedIndex = pinnedIndex
		self.siteAccess = siteAccess
		self.iconPNGData = iconPNGData
	}

	init?(cInfo: ri_extension_info) {
		guard Int(cInfo.struct_size) >= MemoryLayout<ri_extension_info>.size,
		      let rawID = cInfo.extension_id else {
			return nil
		}
		let extID = String(cString: rawID)
		guard !extID.isEmpty else { return nil }
		self.id = extID
		self.name = cInfo.name.map { String(cString: $0) } ?? ""
		self.shortName = cInfo.short_name.map { String(cString: $0) } ?? self.name
		self.version = cInfo.version.map { String(cString: $0) } ?? ""
		self.description = cInfo.description.map { String(cString: $0) } ?? ""
		self.homepageURL = cInfo.homepage_url.map { String(cString: $0) } ?? ""
		self.actionTitle = cInfo.action_title.map { String(cString: $0) } ?? self.name
		self.badgeText = cInfo.badge_text.map { String(cString: $0) } ?? ""
		self.badgeTextColorARGB = cInfo.badge_text_color
		self.badgeBackgroundColorARGB = cInfo.badge_background_color
		self.flags = SDKExtensionFlags(rawValue: cInfo.flags)
		self.pinnedIndex = Int(cInfo.pinned_index)
		self.siteAccess = SDKExtensionSiteAccess(cValue: cInfo.site_access)
		if let png = cInfo.icon_png, cInfo.icon_png_size > 0 {
			self.iconPNGData = Data(bytes: png, count: cInfo.icon_png_size)
		} else {
			self.iconPNGData = Data()
		}
	}
}

struct SDKExtensionCommand: Identifiable, Equatable, Hashable, Sendable {
	let extensionID: String
	let commandName: String
	let description: String
	let shortcut: String
	let isActive: Bool
	let isGlobal: Bool
	let isActionCommand: Bool
	let keyCode: Int32
	let modifiers: UInt32

	var id: String { "\(extensionID):\(commandName)" }

	var menuKeyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
		guard isActive, keyCode != 0 else { return nil }
		guard let key = ExtensionKeyCodeMapper.menuKeyEquivalent(forChromiumVKey: keyCode) else {
			return nil
		}
		let flags = ExtensionKeyCodeMapper.nsModifiers(fromRIModifiers: modifiers)
		guard !flags.isEmpty else { return nil }
		return (key, flags)
	}

	var shortcutBinding: ShortcutBinding? {
		guard let eq = menuKeyEquivalent else { return nil }
		return ShortcutBinding(keyEquivalent: eq.key, modifiers: eq.modifiers)
	}

	init(
		extensionID: String,
		commandName: String,
		description: String = "",
		shortcut: String = "",
		isActive: Bool = true,
		isGlobal: Bool = false,
		isActionCommand: Bool = false,
		keyCode: Int32 = 0,
		modifiers: UInt32 = 0
	) {
		self.extensionID = extensionID
		self.commandName = commandName
		self.description = description
		self.shortcut = shortcut
		self.isActive = isActive
		self.isGlobal = isGlobal
		self.isActionCommand = isActionCommand
		self.keyCode = keyCode
		self.modifiers = modifiers
	}

	init?(cCommand: ri_extension_command) {
		guard Int(cCommand.struct_size) >= MemoryLayout<ri_extension_command>.size,
		      let rawExtID = cCommand.extension_id,
		      let rawCmdName = cCommand.command_name else {
			return nil
		}
		let extID = String(cString: rawExtID)
		let cmdName = String(cString: rawCmdName)
		guard !extID.isEmpty, !cmdName.isEmpty else { return nil }
		self.extensionID = extID
		self.commandName = cmdName
		self.description = cCommand.description.map { String(cString: $0) } ?? ""
		self.shortcut = cCommand.shortcut.map { String(cString: $0) } ?? ""
		self.isActive = cCommand.is_active != 0
		self.isGlobal = cCommand.is_global != 0
		self.isActionCommand = cCommand.is_action_command != 0
		self.keyCode = cCommand.key_code
		self.modifiers = cCommand.modifiers
	}
}

struct SDKExtensionPopupEvent: Equatable, Sendable {
	let popupHandle: ri_handle
	let profileHandle: ri_handle
	let tabHandle: ri_handle
	let extensionID: String
	let url: String
	let width: Int
	let height: Int
}

enum SDKExtensionPromptKind: Int, Equatable, Hashable, Sendable {
	case install = 1
	case uninstall = 2
	case blocked = 3
	case friction = 4
	case reenable = 5
	case permissions = 6
	case reloadPage = 7

	init?(cValue: ri_extension_prompt_kind) {
		switch cValue {
		case RI_EXTENSION_PROMPT_INSTALL: self = .install
		case RI_EXTENSION_PROMPT_UNINSTALL: self = .uninstall
		case RI_EXTENSION_PROMPT_BLOCKED: self = .blocked
		case RI_EXTENSION_PROMPT_FRICTION: self = .friction
		case RI_EXTENSION_PROMPT_REENABLE: self = .reenable
		case RI_EXTENSION_PROMPT_PERMISSIONS: self = .permissions
		case RI_EXTENSION_PROMPT_RELOAD_PAGE: self = .reloadPage
		default: return nil
		}
	}
}

enum SDKExtensionPromptDecision: Int, Equatable, Hashable, Sendable {
	case cancel = 0
	case accept = 1
	case acceptWithOption = 2

	var cValue: ri_extension_prompt_decision {
		switch self {
		case .cancel: return RI_EXTENSION_PROMPT_CANCEL
		case .accept: return RI_EXTENSION_PROMPT_ACCEPT
		case .acceptWithOption: return RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION
		}
	}
}

struct SDKExtensionPromptRequest: Identifiable, Equatable, Sendable {
	let requestID: UInt64
	let profileHandle: ri_handle
	let tabHandle: ri_handle
	let kind: SDKExtensionPromptKind
	let extensionID: String
	let extensionName: String
	let extensionVersion: String
	let title: String
	let message: String
	let acceptLabel: String
	let cancelLabel: String
	let permissionsHeading: String
	let permissionWarnings: [String]
	let iconPNGData: Data
	let showCheckbox: Bool
	let checkboxLabel: String

	var id: UInt64 { requestID }

	var requiresAntiClickjackingDelay: Bool {
		switch kind {
		case .install, .reenable, .permissions, .friction:
			return true
		case .uninstall, .blocked, .reloadPage:
			return false
		}
	}

	init(
		requestID: UInt64,
		profileHandle: ri_handle = 0,
		tabHandle: ri_handle = 0,
		kind: SDKExtensionPromptKind,
		extensionID: String = "",
		extensionName: String = "",
		extensionVersion: String = "",
		title: String = "",
		message: String = "",
		acceptLabel: String = "",
		cancelLabel: String = "",
		permissionsHeading: String = "",
		permissionWarnings: [String] = [],
		iconPNGData: Data = Data(),
		showCheckbox: Bool = false,
		checkboxLabel: String = ""
	) {
		self.requestID = requestID
		self.profileHandle = profileHandle
		self.tabHandle = tabHandle
		self.kind = kind
		self.extensionID = extensionID
		self.extensionName = extensionName
		self.extensionVersion = extensionVersion
		self.title = title
		self.message = message
		self.acceptLabel = acceptLabel
		self.cancelLabel = cancelLabel
		self.permissionsHeading = permissionsHeading
		self.permissionWarnings = permissionWarnings
		self.iconPNGData = iconPNGData
		self.showCheckbox = showCheckbox
		self.checkboxLabel = checkboxLabel
	}

	init?(event: ri_event, cData: ri_extension_prompt_data) {
		guard Int(cData.struct_size) >= MemoryLayout<ri_extension_prompt_data>.size,
		      let kind = SDKExtensionPromptKind(cValue: cData.kind) else {
			return nil
		}
		self.requestID = event.request_id
		self.profileHandle = event.profile
		self.tabHandle = event.tab
		self.kind = kind
		self.extensionID = cData.extension_id.map { String(cString: $0) }
			?? event.text.map { String(cString: $0) }
			?? ""
		self.extensionName = cData.extension_name.map { String(cString: $0) } ?? ""
		self.extensionVersion = cData.extension_version.map { String(cString: $0) } ?? ""
		self.title = cData.title.map { String(cString: $0) } ?? ""
		self.message = cData.message.map { String(cString: $0) } ?? ""
		self.acceptLabel = cData.accept_label.map { String(cString: $0) } ?? ""
		self.cancelLabel = cData.cancel_label.map { String(cString: $0) } ?? ""
		self.permissionsHeading = cData.permissions_heading.map { String(cString: $0) } ?? ""

		var warnings: [String] = []
		if let rawWarnings = cData.permission_warnings, cData.permission_warning_count > 0 {
			warnings.reserveCapacity(cData.permission_warning_count)
			let buffer = UnsafeBufferPointer(start: rawWarnings, count: cData.permission_warning_count)
			for ptr in buffer {
				if let ptr {
					let text = String(cString: ptr)
					if !text.isEmpty {
						warnings.append(text)
					}
				}
			}
		}
		self.permissionWarnings = warnings

		if let png = cData.icon_png, cData.icon_png_size > 0 {
			self.iconPNGData = Data(bytes: png, count: cData.icon_png_size)
		} else {
			self.iconPNGData = Data()
		}
		self.showCheckbox = cData.show_checkbox != 0
		self.checkboxLabel = cData.checkbox_label.map { String(cString: $0) } ?? ""
	}
}

enum SDKDynamicMenuItemType: Int, Equatable, Hashable, Sendable {
	case command = 0
	case check = 1
	case radio = 2
	case separator = 3
	case submenu = 4

	init(cValue: ri_context_menu_item_type) {
		switch cValue {
		case RI_CONTEXT_ITEM_CHECK: self = .check
		case RI_CONTEXT_ITEM_RADIO: self = .radio
		case RI_CONTEXT_ITEM_SEPARATOR: self = .separator
		case RI_CONTEXT_ITEM_SUBMENU: self = .submenu
		default: self = .command
		}
	}
}

struct SDKDynamicMenuItem: Equatable, Sendable {
	let commandID: Int32
	let type: SDKDynamicMenuItemType
	let label: String
	let enabled: Bool
	let checked: Bool
	let iconPNGData: Data
	let children: [SDKDynamicMenuItem]

	init(
		commandID: Int32 = 0,
		type: SDKDynamicMenuItemType = .command,
		label: String = "",
		enabled: Bool = true,
		checked: Bool = false,
		iconPNGData: Data = Data(),
		children: [SDKDynamicMenuItem] = []
	) {
		self.commandID = commandID
		self.type = type
		self.label = label
		self.enabled = enabled
		self.checked = checked
		self.iconPNGData = iconPNGData
		self.children = children
	}

	init(cItem: ri_context_menu_item) {
		self.commandID = cItem.command_id
		self.type = SDKDynamicMenuItemType(cValue: cItem.type)
		self.label = cItem.label.map { String(cString: $0) } ?? ""
		self.enabled = cItem.enabled != 0
		self.checked = cItem.checked != 0
		if let png = cItem.icon_png, cItem.icon_png_size > 0 {
			self.iconPNGData = Data(bytes: png, count: cItem.icon_png_size)
		} else {
			self.iconPNGData = Data()
		}
		if let rawChildren = cItem.children, cItem.child_count > 0 {
			let buffer = UnsafeBufferPointer(start: rawChildren, count: cItem.child_count)
			self.children = buffer.map { SDKDynamicMenuItem(cItem: $0) }
		} else {
			self.children = []
		}
	}
}

struct SDKExtensionActionMenuSnapshot: Equatable, Sendable {
	let requestID: UInt64
	let extensionID: String
	let items: [SDKDynamicMenuItem]

	init(requestID: UInt64, extensionID: String, items: [SDKDynamicMenuItem]) {
		self.requestID = requestID
		self.extensionID = extensionID
		self.items = items
	}

	init?(cMenu: ri_extension_action_menu) {
		guard Int(cMenu.struct_size) >= MemoryLayout<ri_extension_action_menu>.size else {
			return nil
		}
		self.requestID = cMenu.request_id
		self.extensionID = cMenu.extension_id.map { String(cString: $0) } ?? ""
		if let rawItems = cMenu.items, cMenu.item_count > 0 {
			let buffer = UnsafeBufferPointer(start: rawItems, count: cMenu.item_count)
			self.items = buffer.map { SDKDynamicMenuItem(cItem: $0) }
		} else {
			self.items = []
		}
	}
}

// MARK: - Chromium Virtual Key Mapping (ui::KeyboardCode <-> macOS NSEvent)

enum ExtensionKeyCodeMapper {
	static func riModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
		var result: UInt32 = 0
		if flags.contains(.shift) { result |= UInt32(RI_KEY_MOD_SHIFT) }
		if flags.contains(.control) { result |= UInt32(RI_KEY_MOD_CONTROL) }
		if flags.contains(.option) { result |= UInt32(RI_KEY_MOD_ALT) }
		if flags.contains(.command) { result |= UInt32(RI_KEY_MOD_COMMAND) }
		return result
	}

	static func nsModifiers(fromRIModifiers modifiers: UInt32) -> NSEvent.ModifierFlags {
		var flags: NSEvent.ModifierFlags = []
		if (modifiers & UInt32(RI_KEY_MOD_SHIFT)) != 0 { flags.insert(.shift) }
		if (modifiers & UInt32(RI_KEY_MOD_CONTROL)) != 0 { flags.insert(.control) }
		if (modifiers & UInt32(RI_KEY_MOD_ALT)) != 0 { flags.insert(.option) }
		if (modifiers & UInt32(RI_KEY_MOD_COMMAND)) != 0 { flags.insert(.command) }
		return flags
	}

	static func chromiumAccelerator(from event: NSEvent) -> (keyCode: Int32, modifiers: UInt32)? {
		guard event.type == .keyDown else { return nil }
		let mods = riModifiers(from: event.modifierFlags)
		guard mods != 0 else { return nil }
		guard let vkey = chromiumVKey(forMacKeyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers) else {
			return nil
		}
		return (vkey, mods)
	}

	static func chromiumVKey(forMacKeyCode keyCode: UInt16, charactersIgnoringModifiers: String? = nil) -> Int32? {
		// 1. Layout-independent control, navigation, and function keys always map from keyCode.
		switch keyCode {
		case 36, 76: return 0x0D // Return
		case 48: return 0x09 // Tab
		case 49: return 0x20 // Space
		case 51: return 0x08 // Backspace
		case 117: return 0x2E // Forward Delete
		case 53: return 0x1B // Escape
		case 123: return 0x25 // Left
		case 126: return 0x26 // Up
		case 124: return 0x27 // Right
		case 125: return 0x28 // Down
		case 115: return 0x24 // Home
		case 119: return 0x23 // End
		case 116: return 0x21 // PageUp
		case 121: return 0x22 // PageDown
		case 114: return 0x2D // Insert
		case 122: return 0x70 // F1
		case 120: return 0x71 // F2
		case 99: return 0x72 // F3
		case 118: return 0x73 // F4
		case 96: return 0x74 // F5
		case 97: return 0x75 // F6
		case 98: return 0x76 // F7
		case 100: return 0x77 // F8
		case 101: return 0x78 // F9
		case 109: return 0x79 // F10
		case 103: return 0x7A // F11
		case 111: return 0x7B // F12
		default:
			break
		}

		// 2. Respect charactersIgnoringModifiers for ASCII letters, digits, and unshifted
		// punctuation so non-QWERTY layouts (AZERTY, QWERTZ, Dvorak, Colemak) dispatch
		// the character on the pressed key rather than the US ANSI hardware position.
		if let scalar = charactersIgnoringModifiers?.unicodeScalars.first {
			switch scalar.value {
			case 0x41...0x5A: // A-Z
				return Int32(scalar.value)
			case 0x61...0x7A: // a-z
				return Int32(scalar.value - 0x20)
			case 0x30...0x39: // 0-9
				return Int32(scalar.value)
			case 0x2C: return 0xBC // ,
			case 0x2E: return 0xBE // .
			case 0x2F: return 0xBF // /
			case 0x3B: return 0xBA // ;
			case 0x27: return 0xDE // '
			case 0x5B: return 0xDB // [
			case 0x5D: return 0xDD // ]
			case 0x5C: return 0xDC // \
			case 0x2D: return 0xBD // -
			case 0x3D: return 0xBB // =
			case 0x60: return 0xC0 // `
			default:
				break
			}
		}

		// 3. Fallback to US ANSI hardware keyCode for shifted digits/punctuation (e.g.
		// Shift+1 -> "!") and non-Latin keyboard layouts (Cyrillic, Greek, Arabic, etc.).
		switch keyCode {
		case 0: return 0x41 // A
		case 11: return 0x42 // B
		case 8: return 0x43 // C
		case 2: return 0x44 // D
		case 14: return 0x45 // E
		case 3: return 0x46 // F
		case 5: return 0x47 // G
		case 4: return 0x48 // H
		case 34: return 0x49 // I
		case 38: return 0x4A // J
		case 40: return 0x4B // K
		case 37: return 0x4C // L
		case 46: return 0x4D // M
		case 45: return 0x4E // N
		case 31: return 0x4F // O
		case 35: return 0x50 // P
		case 12: return 0x51 // Q
		case 15: return 0x52 // R
		case 1: return 0x53 // S
		case 17: return 0x54 // T
		case 32: return 0x55 // U
		case 9: return 0x56 // V
		case 13: return 0x57 // W
		case 7: return 0x58 // X
		case 16: return 0x59 // Y
		case 6: return 0x5A // Z
		case 29: return 0x30 // 0
		case 18: return 0x31 // 1
		case 19: return 0x32 // 2
		case 20: return 0x33 // 3
		case 21: return 0x34 // 4
		case 23: return 0x35 // 5
		case 22: return 0x36 // 6
		case 26: return 0x37 // 7
		case 28: return 0x38 // 8
		case 25: return 0x39 // 9
		case 43: return 0xBC // Comma
		case 47: return 0xBE // Period
		case 44: return 0xBF // Slash
		case 41: return 0xBA // Semicolon
		case 39: return 0xDE // Quote
		case 33: return 0xDB // [
		case 30: return 0xDD // ]
		case 42: return 0xDC // Backslash
		case 27: return 0xBD // Minus
		case 24: return 0xBB // Equal
		case 50: return 0xC0 // Backquote
		default:
			return nil
		}
	}

	static func menuKeyEquivalent(forChromiumVKey vkey: Int32) -> String? {
		if vkey >= 0x41 && vkey <= 0x5A, let scalar = UnicodeScalar(Int(vkey) + 32) {
			return String(scalar)
		}
		if vkey >= 0x30 && vkey <= 0x39, let scalar = UnicodeScalar(Int(vkey)) {
			return String(scalar)
		}
		switch vkey {
		case 0x20: return " "
		case 0x09: return "\t"
		case 0x0D: return "\r"
		case 0x08: return "\u{08}"
		case 0x25: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
		case 0x26: return String(UnicodeScalar(NSUpArrowFunctionKey)!)
		case 0x27: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
		case 0x28: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
		case 0x24: return String(UnicodeScalar(NSHomeFunctionKey)!)
		case 0x23: return String(UnicodeScalar(NSEndFunctionKey)!)
		case 0x21: return String(UnicodeScalar(NSPageUpFunctionKey)!)
		case 0x22: return String(UnicodeScalar(NSPageDownFunctionKey)!)
		case 0x70: return String(UnicodeScalar(NSF1FunctionKey)!)
		case 0x71: return String(UnicodeScalar(NSF2FunctionKey)!)
		case 0x72: return String(UnicodeScalar(NSF3FunctionKey)!)
		case 0x73: return String(UnicodeScalar(NSF4FunctionKey)!)
		case 0x74: return String(UnicodeScalar(NSF5FunctionKey)!)
		case 0x75: return String(UnicodeScalar(NSF6FunctionKey)!)
		case 0x76: return String(UnicodeScalar(NSF7FunctionKey)!)
		case 0x77: return String(UnicodeScalar(NSF8FunctionKey)!)
		case 0x78: return String(UnicodeScalar(NSF9FunctionKey)!)
		case 0x79: return String(UnicodeScalar(NSF10FunctionKey)!)
		case 0x7A: return String(UnicodeScalar(NSF11FunctionKey)!)
		case 0x7B: return String(UnicodeScalar(NSF12FunctionKey)!)
		case 0xBC: return ","
		case 0xBE: return "."
		case 0xBF: return "/"
		case 0xBA: return ";"
		case 0xDE: return "'"
		case 0xDB: return "["
		case 0xDD: return "]"
		case 0xDC: return "\\"
		case 0xBD: return "-"
		case 0xBB: return "="
		case 0xC0: return "`"
		default: return nil
		}
	}
}

// MARK: - SDKBridge Extensions C ABI v2 Wiring

extension SDKBridge {
	static let capabilityExtensions: UInt64 = 1 << 33
	static let capabilityExtensionCommands: UInt64 = 1 << 34
	static let capabilityExtensionOmnibox: UInt64 = 1 << 35

	var hasExtensionsAPI: Bool {
		hasAPIField(\.extension_respond_prompt)
			&& hasCapability(Self.capabilityExtensions)
			&& api.pointee.profile_list_extensions != nil
			&& api.pointee.tab_invoke_extension_action != nil
			&& api.pointee.extension_popup_attach != nil
			&& api.pointee.extension_popup_close != nil
	}

	var hasExtensionCommandsAPI: Bool {
		hasAPIField(\.profile_dispatch_extension_accelerator)
			&& hasCapability(Self.capabilityExtensionCommands)
			&& api.pointee.profile_list_extension_commands != nil
			&& api.pointee.profile_dispatch_extension_command != nil
			&& api.pointee.profile_dispatch_extension_accelerator != nil
	}

	var hasExtensionOmniboxAPI: Bool {
		hasCapability(Self.capabilityExtensionOmnibox)
	}

	static func extensionPopupData(from event: ri_event) -> SDKExtensionPopupEvent? {
		guard eventHasField(event, \.extension_popup),
		      let raw = event.extension_popup else {
			return nil
		}
		let data = raw.pointee
		guard Int(data.struct_size) >= MemoryLayout<ri_extension_popup_data>.size else {
			return nil
		}
		let extID = data.extension_id.map { String(cString: $0) }
			?? event.text.map { String(cString: $0) }
			?? ""
		let url = event.url.map { String(cString: $0) } ?? ""
		return SDKExtensionPopupEvent(
			popupHandle: data.popup != 0 ? data.popup : event.related_tab,
			profileHandle: event.profile,
			tabHandle: event.tab,
			extensionID: extID,
			url: url,
			width: Int(data.width),
			height: Int(data.height)
		)
	}

	static func extensionPromptRequest(from event: ri_event) -> SDKExtensionPromptRequest? {
		guard eventHasField(event, \.extension_prompt),
		      let raw = event.extension_prompt else {
			return nil
		}
		return SDKExtensionPromptRequest(event: event, cData: raw.pointee)
	}

	func listExtensions(
		profile: ri_handle,
		tab: ri_handle = 0
	) -> (extensions: [SDKExtensionInfo], status: ri_status) {
		guard hasExtensionsAPI, let fn = api.pointee.profile_list_extensions else {
			return ([], RI_UNSUPPORTED)
		}
		var captured: [SDKExtensionInfo] = []
		let status: ri_status = withUnsafeMutablePointer(to: &captured) { boxPtr in
			fn(profile, tab, receiveSDKExtensionList, boxPtr)
		}
		return (status == RI_OK ? captured : [], status)
	}

	@discardableResult
	func setExtensionPinned(
		profile: ri_handle,
		extensionID: String,
		pinned: Bool
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.profile_set_extension_pinned else {
			return RI_UNSUPPORTED
		}
		return extensionID.withCString { fn(profile, $0, pinned ? 1 : 0) }
	}

	@discardableResult
	func movePinnedExtension(
		profile: ri_handle,
		extensionID: String,
		targetIndex: Int
	) -> ri_status {
		guard targetIndex >= 0 else { return RI_INVALID_ARGUMENT }
		guard hasExtensionsAPI, let fn = api.pointee.profile_move_pinned_extension else {
			return RI_UNSUPPORTED
		}
		return extensionID.withCString { fn(profile, $0, targetIndex) }
	}

	@discardableResult
	func setExtensionEnabled(
		profile: ri_handle,
		extensionID: String,
		enabled: Bool
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.profile_set_extension_enabled else {
			return RI_UNSUPPORTED
		}
		return extensionID.withCString { fn(profile, $0, enabled ? 1 : 0) }
	}

	@discardableResult
	func uninstallExtension(
		profile: ri_handle,
		extensionID: String,
		showPrompt: Bool
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.profile_uninstall_extension else {
			return RI_UNSUPPORTED
		}
		return extensionID.withCString { fn(profile, $0, showPrompt ? 1 : 0) }
	}

	@discardableResult
	func installUnpackedExtension(
		profile: ri_handle,
		directoryPath: String
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.profile_install_unpacked_extension else {
			return RI_UNSUPPORTED
		}
		return directoryPath.withCString { fn(profile, $0) }
	}

	@discardableResult
	func installCrxExtension(
		profile: ri_handle,
		crxPath: String
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.profile_install_crx_extension else {
			return RI_UNSUPPORTED
		}
		return crxPath.withCString { fn(profile, $0) }
	}

	func invokeExtensionAction(
		tab: ri_handle,
		extensionID: String
	) -> (popup: ri_handle, status: ri_status) {
		guard hasExtensionsAPI, let fn = api.pointee.tab_invoke_extension_action else {
			return (0, RI_UNSUPPORTED)
		}
		var outPopup: ri_handle = 0
		let status = extensionID.withCString { fn(tab, $0, &outPopup) }
		return (status == RI_OK ? outPopup : 0, status)
	}

	@discardableResult
	func attachExtensionPopup(_ popup: ri_handle, to parentView: NSView?) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_popup_attach else {
			return RI_UNSUPPORTED
		}
		let ptr = parentView.map { Unmanaged.passUnretained($0).toOpaque() }
		return fn(popup, ptr)
	}

	@discardableResult
	func detachExtensionPopup(_ popup: ri_handle) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_popup_detach else {
			return RI_UNSUPPORTED
		}
		return fn(popup)
	}

	@discardableResult
	func focusExtensionPopup(_ popup: ri_handle) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_popup_focus else {
			return RI_UNSUPPORTED
		}
		return fn(popup)
	}

	@discardableResult
	func closeExtensionPopup(_ popup: ri_handle) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_popup_close else {
			return RI_UNSUPPORTED
		}
		return fn(popup)
	}

	@discardableResult
	func inspectExtensionPopup(_ popup: ri_handle) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_popup_inspect else {
			return RI_UNSUPPORTED
		}
		return fn(popup)
	}

	func queryExtensionActionMenu(
		tab: ri_handle,
		extensionID: String
	) -> (menu: SDKExtensionActionMenuSnapshot?, status: ri_status) {
		guard hasExtensionsAPI, let fn = api.pointee.tab_query_extension_action_menu else {
			return (nil, RI_UNSUPPORTED)
		}
		var captured: SDKExtensionActionMenuSnapshot?
		let status: ri_status = withUnsafeMutablePointer(to: &captured) { boxPtr in
			extensionID.withCString { fn(tab, $0, receiveSDKExtensionActionMenu, boxPtr) }
		}
		return (status == RI_OK ? captured : nil, status)
	}

	@discardableResult
	func executeExtensionActionMenu(requestID: UInt64, commandID: Int32) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_action_menu_execute else {
			return RI_UNSUPPORTED
		}
		return fn(requestID, commandID)
	}

	@discardableResult
	func dismissExtensionActionMenu(requestID: UInt64) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_action_menu_dismiss else {
			return RI_UNSUPPORTED
		}
		return fn(requestID)
	}

	@discardableResult
	func respondExtensionPrompt(
		requestID: UInt64,
		decision: SDKExtensionPromptDecision
	) -> ri_status {
		guard hasExtensionsAPI, let fn = api.pointee.extension_respond_prompt else {
			return RI_UNSUPPORTED
		}
		return fn(requestID, decision.cValue)
	}

	func listExtensionCommands(
		profile: ri_handle
	) -> (commands: [SDKExtensionCommand], status: ri_status) {
		guard hasExtensionCommandsAPI, let fn = api.pointee.profile_list_extension_commands else {
			return ([], RI_UNSUPPORTED)
		}
		var captured: [SDKExtensionCommand] = []
		let status: ri_status = withUnsafeMutablePointer(to: &captured) { boxPtr in
			fn(profile, receiveSDKExtensionCommandList, boxPtr)
		}
		return (status == RI_OK ? captured : [], status)
	}

	@discardableResult
	func dispatchExtensionCommand(
		profile: ri_handle,
		window: ri_handle,
		extensionID: String,
		commandName: String
	) -> ri_status {
		guard hasExtensionCommandsAPI, let fn = api.pointee.profile_dispatch_extension_command else {
			return RI_UNSUPPORTED
		}
		return extensionID.withCString { extPtr in
			commandName.withCString { cmdPtr in
				fn(profile, window, extPtr, cmdPtr)
			}
		}
	}

	func dispatchExtensionAccelerator(
		profile: ri_handle,
		window: ri_handle,
		keyCode: Int32,
		modifiers: UInt32
	) -> (handled: Bool, status: ri_status) {
		guard hasExtensionCommandsAPI, let fn = api.pointee.profile_dispatch_extension_accelerator else {
			return (false, RI_UNSUPPORTED)
		}
		var outHandled: Int32 = 0
		let status = fn(profile, window, keyCode, modifiers, &outHandled)
		return (status == RI_OK && outHandled != 0, status)
	}
}

private let receiveSDKExtensionList: ri_extension_list_callback = { context, listPtr in
	guard let context, let listPtr else { return }
	let list = listPtr.pointee
	guard Int(list.struct_size) >= MemoryLayout<ri_extension_list>.size,
	      Int(list.item_struct_size) >= MemoryLayout<ri_extension_info>.size,
	      let rawItems = list.items,
	      list.count > 0 else {
		return
	}
	let out = context.assumingMemoryBound(to: [SDKExtensionInfo].self)
	let stride = max(Int(list.item_struct_size), MemoryLayout<ri_extension_info>.stride)
	let base = UnsafeRawPointer(rawItems)
	var parsed: [SDKExtensionInfo] = []
	parsed.reserveCapacity(list.count)
	for index in 0..<list.count {
		let infoPtr = base.advanced(by: index * stride).assumingMemoryBound(to: ri_extension_info.self)
		if let item = SDKExtensionInfo(cInfo: infoPtr.pointee) {
			parsed.append(item)
		}
	}
	out.pointee = parsed
}

private let receiveSDKExtensionActionMenu: ri_extension_action_menu_callback = { context, menuPtr in
	guard let context, let menuPtr else { return }
	let out = context.assumingMemoryBound(to: SDKExtensionActionMenuSnapshot?.self)
	out.pointee = SDKExtensionActionMenuSnapshot(cMenu: menuPtr.pointee)
}

private let receiveSDKExtensionCommandList: ri_extension_command_list_callback = { context, listPtr in
	guard let context, let listPtr else { return }
	let list = listPtr.pointee
	guard Int(list.struct_size) >= MemoryLayout<ri_extension_command_list>.size,
	      Int(list.item_struct_size) >= MemoryLayout<ri_extension_command>.size,
	      let rawItems = list.items,
	      list.count > 0 else {
		return
	}
	let out = context.assumingMemoryBound(to: [SDKExtensionCommand].self)
	let stride = max(Int(list.item_struct_size), MemoryLayout<ri_extension_command>.stride)
	let base = UnsafeRawPointer(rawItems)
	var parsed: [SDKExtensionCommand] = []
	parsed.reserveCapacity(list.count)
	for index in 0..<list.count {
		let cmdPtr = base.advanced(by: index * stride).assumingMemoryBound(to: ri_extension_command.self)
		if let item = SDKExtensionCommand(cCommand: cmdPtr.pointee) {
			parsed.append(item)
		}
	}
	out.pointee = parsed
}
