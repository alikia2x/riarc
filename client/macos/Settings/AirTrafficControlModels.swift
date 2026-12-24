import Foundation

enum ExternalLinkDefaultDestination: String, Codable, CaseIterable, Identifiable, Equatable {
	case activeSpace
	case littleArc

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .activeSpace: return "Active Space"
		case .littleArc: return "Little Arc"
		}
	}

	var summaryText: String {
		switch self {
		case .activeSpace:
			return "Links open as a new tab in your active Space unless a route below matches."
		case .littleArc:
			return "Links open in a floating Little Arc window that you can move into any Space with ⌘O."
		}
	}
}

enum AirTrafficControlDestination: Codable, Equatable, Hashable {
	case space(UUID)
	case littleArc(profileID: UUID? = nil)

	private enum CodingKeys: String, CodingKey {
		case kind
		case spaceID
		case profileID
	}

	private enum Kind: String, Codable {
		case space
		case littleArc
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let kind = try container.decode(Kind.self, forKey: .kind)
		switch kind {
		case .space:
			let spaceID = try container.decode(UUID.self, forKey: .spaceID)
			self = .space(spaceID)
		case .littleArc:
			let profileID = try container.decodeIfPresent(UUID.self, forKey: .profileID)
			self = .littleArc(profileID: profileID)
		}
	}

	func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		switch self {
		case .space(let spaceID):
			try container.encode(Kind.space, forKey: .kind)
			try container.encode(spaceID, forKey: .spaceID)
		case .littleArc(let profileID):
			try container.encode(Kind.littleArc, forKey: .kind)
			try container.encodeIfPresent(profileID, forKey: .profileID)
		}
	}
}

struct AirTrafficControlRule: Codable, Identifiable, Equatable, Hashable {
	var id: UUID
	var pattern: String
	var destination: AirTrafficControlDestination
	var isEnabled: Bool

	init(
		id: UUID = UUID(),
		pattern: String,
		destination: AirTrafficControlDestination,
		isEnabled: Bool = true
	) {
		self.id = id
		self.pattern = AirTrafficControlMatcher.normalizedPattern(pattern)
		self.destination = destination
		self.isEnabled = isEnabled
	}
}

enum AirTrafficControlResolution: Equatable {
	case space(SpaceRecord, matchedRuleID: UUID?)
	case littleArc(preferredProfileID: UUID?, matchedRuleID: UUID?)
}

enum AirTrafficControlMatcher {
	struct ParsedPattern: Equatable {
		let scheme: String?
		let hostPattern: String
		let port: Int?
		let pathPattern: String?
	}

	static func normalizedPattern(_ raw: String) -> String {
		raw.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func isValidPattern(_ raw: String) -> Bool {
		parsePattern(raw) != nil
	}

	static func parsePattern(_ raw: String) -> ParsedPattern? {
		let trimmed = normalizedPattern(raw)
		guard !trimmed.isEmpty,
		      !trimmed.contains(where: { $0.isWhitespace }) else {
			return nil
		}

		var remainder = trimmed
		var scheme: String? = nil
		if let schemeRange = remainder.range(of: "://") {
			let candidateScheme = String(remainder[..<schemeRange.lowerBound]).lowercased()
			guard !candidateScheme.isEmpty,
			      candidateScheme.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) else {
				return nil
			}
			scheme = candidateScheme
			remainder = String(remainder[schemeRange.upperBound...])
		}

		guard !remainder.isEmpty else { return nil }

		let authorityPart: String
		let pathPattern: String?
		if let slashIndex = remainder.firstIndex(of: "/") {
			authorityPart = String(remainder[..<slashIndex])
			let rawPath = String(remainder[slashIndex...])
			pathPattern = rawPath == "/" ? nil : rawPath.lowercased()
		} else {
			authorityPart = remainder
			pathPattern = nil
		}

		guard !authorityPart.isEmpty else { return nil }

		let hostRaw: String
		let port: Int?
		if let colonIndex = authorityPart.lastIndex(of: ":"),
		   !authorityPart.contains("]") {
			let candidateHost = String(authorityPart[..<colonIndex])
			let portString = String(authorityPart[authorityPart.index(after: colonIndex)...])
			guard let parsedPort = Int(portString), (1...65535).contains(parsedPort) else {
				return nil
			}
			hostRaw = candidateHost
			port = parsedPort
		} else {
			hostRaw = authorityPart
			port = nil
		}

		let normalizedHost = hostRaw.lowercased()
		guard !normalizedHost.isEmpty,
		      normalizedHost != "*",
		      normalizedHost != "*.",
		      !normalizedHost.hasPrefix("."),
		      !normalizedHost.hasSuffix("."),
		      !normalizedHost.contains(".."),
		      normalizedHost.allSatisfy({ ch in
		      	ch.isLetter || ch.isNumber || ch == "-" || ch == "." || ch == "*" || ch == "?"
		      }) else {
			return nil
		}

		return ParsedPattern(
			scheme: scheme,
			hostPattern: normalizedHost,
			port: port,
			pathPattern: pathPattern
		)
	}

	static func matches(urlString: String, pattern rawPattern: String) -> Bool {
		guard let parsed = parsePattern(rawPattern) else { return false }
		let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedURL.isEmpty,
		      let components = URLComponents(string: trimmedURL),
		      let rawHost = components.host?.lowercased(),
		      !rawHost.isEmpty else {
			return false
		}

		if let requiredScheme = parsed.scheme {
			guard components.scheme?.lowercased() == requiredScheme else {
				return false
			}
		} else if let urlScheme = components.scheme?.lowercased(),
		          urlScheme != "http" && urlScheme != "https" {
			return false
		}

		if let requiredPort = parsed.port {
			let resolvedPort = components.port ?? defaultPort(for: components.scheme?.lowercased())
			guard resolvedPort == requiredPort else {
				return false
			}
		}

		guard hostMatches(host: rawHost, pattern: parsed.hostPattern) else {
			return false
		}

		if let pathPattern = parsed.pathPattern {
			let rawPath = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
			let decodedPath = components.path.isEmpty ? rawPath : components.path
			let normalizedPath = decodedPath.lowercased()
			return pathMatches(path: normalizedPath, pattern: pathPattern)
		}

		return true
	}

	private static func defaultPort(for scheme: String?) -> Int? {
		switch scheme {
		case "http": return 80
		case "https": return 443
		default: return nil
		}
	}

	private static func hostMatches(host: String, pattern: String) -> Bool {
		if pattern.hasPrefix("*.") {
			let baseDomain = String(pattern.dropFirst(2))
			guard !baseDomain.isEmpty else { return false }
			if baseDomain.contains("*") || baseDomain.contains("?") {
				return globMatches(text: host, pattern: pattern)
					|| globMatches(text: host, pattern: baseDomain)
			}
			return host == baseDomain || host.hasSuffix("." + baseDomain)
		}

		if pattern.contains("*") || pattern.contains("?") {
			return globMatches(text: host, pattern: pattern)
		}

		if host == pattern {
			return true
		}
		if !pattern.hasPrefix("www.") && host == "www." + pattern {
			return true
		}
		return false
	}

	private static func pathMatches(path: String, pattern: String) -> Bool {
		if pattern.contains("*") || pattern.contains("?") {
			return globMatches(text: path, pattern: pattern)
		}
		let cleanPattern = pattern.hasSuffix("/") ? String(pattern.dropLast()) : pattern
		let cleanPath = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
		if cleanPath == cleanPattern {
			return true
		}
		return cleanPath.hasPrefix(cleanPattern + "/")
	}

	private static func globMatches(text: String, pattern: String) -> Bool {
		let t = Array(text)
		let p = Array(pattern)
		var ti = 0
		var pi = 0
		var starIndex: Int? = nil
		var matchIndex = 0

		while ti < t.count {
			if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
				ti += 1
				pi += 1
			} else if pi < p.count && p[pi] == "*" {
				starIndex = pi
				matchIndex = ti
				pi += 1
			} else if let sIdx = starIndex {
				pi = sIdx + 1
				matchIndex += 1
				ti = matchIndex
			} else {
				return false
			}
		}

		while pi < p.count && p[pi] == "*" {
			pi += 1
		}
		return pi == p.count
	}
}

enum AirTrafficControlRouter {
	static func resolve(
		urlString: String,
		rules: [AirTrafficControlRule],
		defaultDestination: ExternalLinkDefaultDestination,
		spaces: [SpaceRecord],
		activeSpaceID: UUID?
	) -> AirTrafficControlResolution? {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }

		let activeSpace = activeSpaceID.flatMap { id in spaces.first(where: { $0.id == id }) } ?? spaces.first

		for rule in rules where rule.isEnabled {
			guard AirTrafficControlMatcher.matches(urlString: trimmed, pattern: rule.pattern) else {
				continue
			}
			switch rule.destination {
			case .space(let spaceID):
				if let space = spaces.first(where: { $0.id == spaceID }) {
					return .space(space, matchedRuleID: rule.id)
				}
			case .littleArc(let preferredProfileID):
				let resolvedProfileID = preferredProfileID ?? activeSpace?.profileID
				return .littleArc(preferredProfileID: resolvedProfileID, matchedRuleID: rule.id)
			}
		}

		switch defaultDestination {
		case .activeSpace:
			guard let targetSpace = activeSpace else { return nil }
			return .space(targetSpace, matchedRuleID: nil)
		case .littleArc:
			return .littleArc(preferredProfileID: activeSpace?.profileID, matchedRuleID: nil)
		}
	}
}
