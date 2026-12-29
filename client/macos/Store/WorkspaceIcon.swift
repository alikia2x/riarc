import Foundation

/// Curated monochrome vector icons matching Original macOS Arc's custom Space glyphs.
///
/// Kept in pure `Foundation` so domain records (`SpaceRecord`, `SidebarItemRecord`) can
/// reference typed icons without depending on AppKit or CoreGraphics. Rendering extensions
/// live in UI files (`SidebarSpaceMenu.swift` and `ArcSpaceIcons.swift`).
enum ArcCustomSpaceIcon: String, CaseIterable, Codable, Hashable, Sendable {
	case planet = "arc.planet"
	case shapes = "arc.shapes"
	case database = "arc.database"
	case music = "arc.music"
	case code = "arc.code"
	case terminal = "arc.terminal"
	case copy = "arc.copy"
	case campfire = "arc.campfire"
	case pizza = "arc.pizza"
	case skull = "arc.skull"

	/// Resolves canonical `arc.*` icon identifiers as well as legacy wireframe SF Symbol
	/// names persisted by earlier imports so existing databases render solid-filled Arc icons.
	static func resolved(from rawName: String) -> ArcCustomSpaceIcon? {
		if let direct = ArcCustomSpaceIcon(rawValue: rawName) {
			return direct
		}
		switch rawName {
		case "globe": return .planet
		case "music.note": return .music
		case "terminal": return .terminal
		case "doc.on.doc": return .copy
		default: return nil
		}
	}

	var accessibilityTitle: String {
		switch self {
		case .planet: return "Planet"
		case .shapes: return "Shapes"
		case .database: return "Database"
		case .music: return "Music"
		case .code: return "Code"
		case .terminal: return "Terminal"
		case .copy: return "Copy"
		case .campfire: return "Campfire"
		case .pizza: return "Pizza"
		case .skull: return "Skull"
		}
	}
}

/// Strongly typed workspace icon representation with lossless round-trip serialization
/// to and from persisted `iconName: String` columns.
enum WorkspaceIcon: Hashable, Sendable {
	case none
	case custom(ArcCustomSpaceIcon)
	case symbol(String)
	case emoji(String)
	case raw(String)

	init(storageToken: String) {
		self = WorkspaceIconCodec.decode(storageToken)
	}

	/// Lossless persisted string token (`WorkspaceIcon(storageToken: s).storageToken == s`).
	var storageToken: String {
		WorkspaceIconCodec.encode(self)
	}

	/// Canonicalized icon resolving legacy wireframe SF Symbol names and Arc
	/// `SidebarIconType` identifiers to the authoritative 56-icon Space catalog.
	var canonical: WorkspaceIcon {
		WorkspaceIconCodec.canonicalize(self)
	}

	/// Canonical string token suitable for picker highlighting and glyph lookup.
	var canonicalToken: String {
		canonical.storageToken
	}

	var isEmpty: Bool {
		canonical == .none
	}

	var customIcon: ArcCustomSpaceIcon? {
		if case .custom(let icon) = canonical {
			return icon
		}
		return nil
	}

	var symbolName: String? {
		if case .symbol(let name) = canonical {
			return name
		}
		return nil
	}

	var emojiText: String? {
		if case .emoji(let value) = canonical {
			return value
		}
		return nil
	}
}

extension WorkspaceIcon: Codable {
	init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		let token = try container.decode(String.self)
		self = WorkspaceIconCodec.decode(token)
	}

	func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(WorkspaceIconCodec.encode(self))
	}
}

/// Lossless codec and canonicalizer between persisted `iconName: String` values
/// and typed `WorkspaceIcon` cases.
enum WorkspaceIconCodec {
	/// Exact canonical 56-icon token set matching Original macOS Arc's 8x7 Space picker.
	static let canonicalCatalogTokens: Set<String> = [
		// Row 1
		"star.fill", "bookmark.fill", "heart.fill", "flag.fill",
		"bolt.fill", "triangle.fill", "asterisk", "bell.fill",
		// Row 2
		"lightbulb.fill", "arc.shapes", "square.grid.2x2.fill", "circle.grid.3x3.fill",
		"square.stack.3d.up.fill", "arc.database", "square.stack.fill", "arc.copy",
		// Row 3
		"folder.fill", "tray.fill", "calendar", "envelope.fill",
		"checkmark.square.fill", "doc.fill", "book.fill", "ellipsis.bubble.fill",
		// Row 4
		"person.2.fill", "arc.terminal", "wrench.and.screwdriver.fill", "square.fill",
		"oval.portrait.fill", "circle.fill", "moon.fill", "sun.max.fill",
		// Row 5
		"arc.planet", "leaf.fill", "cloud.fill", "pawprint.fill",
		"basket.fill", "gift.fill", "bed.double.fill", "fork.knife",
		// Row 6
		"dumbbell.fill", "airplane", "arc.music", "paintpalette.fill",
		"video.fill", "bandage.fill", "arc.code", "baseball.fill",
		// Row 7
		"cloud", "map.fill", "arc.campfire", "arc.pizza",
		"arc.skull", "scroll.fill", "hand.thumbsup.fill", "tram.fill",
	]

	/// Legacy wireframe SF Symbol names and raw Original Arc `SidebarIconType` names mapped
	/// to their canonical 8x7 catalog token.
	private static let legacyAliases: [String: String] = [
		// Custom Arc vector aliases
		"globe": "arc.planet",
		"planet": "arc.planet",
		"shapes": "arc.shapes",
		"server": "arc.database",
		"music.note": "arc.music",
		"musicalNote": "arc.music",
		"code": "arc.code",
		"terminal": "arc.terminal",
		"doc.on.doc": "arc.copy",
		"copy": "arc.copy",
		"bonfire": "arc.campfire",
		"pizza": "arc.pizza",
		"skull": "arc.skull",
		// Catalog symbol aliases
		"star": "star.fill",
		"bookmark": "bookmark.fill",
		"heart": "heart.fill",
		"flag": "flag.fill",
		"bolt": "bolt.fill",
		"flash": "bolt.fill",
		"triangle": "triangle.fill",
		"medical": "asterisk",
		"bell": "bell.fill",
		"notifications": "bell.fill",
		"lightbulb": "lightbulb.fill",
		"bulb": "lightbulb.fill",
		"grid": "square.grid.2x2.fill",
		"apps": "circle.grid.3x3.fill",
		"layers": "square.stack.3d.up.fill",
		"albums": "square.stack.fill",
		"folder": "folder.fill",
		"tray": "tray.fill",
		"fileTrayFull": "tray.fill",
		"envelope": "envelope.fill",
		"mail": "envelope.fill",
		"checkbox": "checkmark.square.fill",
		"doc": "doc.fill",
		"document": "doc.fill",
		"book": "book.fill",
		"bubble.left": "ellipsis.bubble.fill",
		"chatBubbleEllipses": "ellipsis.bubble.fill",
		"people": "person.2.fill",
		"wrench": "wrench.and.screwdriver.fill",
		"construction": "wrench.and.screwdriver.fill",
		"square": "square.fill",
		"egg": "oval.portrait.fill",
		"circle": "circle.fill",
		"ellipse": "circle.fill",
		"moon": "moon.fill",
		"sun.max": "sun.max.fill",
		"sunny": "sun.max.fill",
		"leaf": "leaf.fill",
		"pawprint": "pawprint.fill",
		"paw": "pawprint.fill",
		"basket": "basket.fill",
		"bag": "basket.fill",
		"gift": "gift.fill",
		"bed": "bed.double.fill",
		"restaurant": "fork.knife",
		"barbell": "dumbbell.fill",
		"paintpalette": "paintpalette.fill",
		"colorPallete": "paintpalette.fill",
		"video": "video.fill",
		"bandage": "bandage.fill",
		"baseball": "baseball.fill",
		"cloudOutline": "cloud",
		"map": "map.fill",
		"receipt": "scroll.fill",
		"thumbsUp": "hand.thumbsup.fill",
		"train": "tram.fill",
	]

	/// Losslessly decodes any persisted `iconName` string into a typed `WorkspaceIcon`.
	///
	/// Guaranteed invariant: `encode(decode(raw)) == raw` for every `String`.
	static func decode(_ raw: String) -> WorkspaceIcon {
		if raw.isEmpty {
			return .none
		}
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed != raw {
			return .raw(raw)
		}
		if let custom = ArcCustomSpaceIcon(rawValue: raw) {
			return .custom(custom)
		}
		if containsEmojiScalar(raw) {
			return .emoji(raw)
		}
		if canonicalCatalogTokens.contains(raw) || isSymbolIdentifier(raw) {
			return .symbol(raw)
		}
		return .raw(raw)
	}

	static func encode(_ icon: WorkspaceIcon) -> String {
		switch icon {
		case .none:
			return ""
		case .custom(let custom):
			return custom.rawValue
		case .symbol(let name):
			return name
		case .emoji(let value):
			return value
		case .raw(let value):
			return value
		}
	}

	static func canonicalToken(for rawToken: String) -> String {
		let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		if let custom = ArcCustomSpaceIcon.resolved(from: trimmed) {
			return custom.rawValue
		}
		if canonicalCatalogTokens.contains(trimmed) {
			return trimmed
		}
		if let mapped = legacyAliases[trimmed] {
			return mapped
		}
		return trimmed
	}

	static func canonicalize(_ icon: WorkspaceIcon) -> WorkspaceIcon {
		switch icon {
		case .none, .custom, .emoji:
			return icon
		case .symbol(let raw), .raw(let raw):
			let resolved = canonicalToken(for: raw)
			if resolved.isEmpty {
				return .none
			}
			return decode(resolved)
		}
	}

	static func containsEmojiScalar(_ text: String) -> Bool {
		var hasAnyEmoji = false
		var hasEmojiModifierOrKeycap = false
		for scalar in text.unicodeScalars {
			if scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x238C) {
				return true
			}
			if scalar.properties.isEmoji {
				hasAnyEmoji = true
			}
			if scalar.value == 0xFE0F || scalar.value == 0x20E3 {
				hasEmojiModifierOrKeycap = true
			}
		}
		return hasAnyEmoji && hasEmojiModifierOrKeycap
	}

	/// Matches standard SF Symbol naming syntax (dot-separated lowercase ASCII alphanumeric
	/// segments containing at least one letter, excluding unrecognized `arc.*` tokens).
	static func isSymbolIdentifier(_ value: String) -> Bool {
		guard !value.isEmpty, !value.hasPrefix("arc.") else { return false }
		var hasLetter = false
		var segmentLength = 0
		for scalar in value.unicodeScalars {
			if scalar == "." {
				if segmentLength == 0 {
					return false
				}
				segmentLength = 0
			} else if scalar.value >= 0x61 && scalar.value <= 0x7A {
				hasLetter = true
				segmentLength += 1
			} else if scalar.value >= 0x30 && scalar.value <= 0x39 {
				segmentLength += 1
			} else {
				return false
			}
		}
		return hasLetter && segmentLength > 0
	}
}
