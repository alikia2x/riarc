import Foundation

struct AppcastRelease: Equatable, Codable, Sendable {
	let title: String
	let version: String
	let shortVersionString: String
	let channel: UpdateChannel
	let publishedDate: Date?
	let releaseNotes: String
	let releaseNotesURL: URL?
	let downloadURL: URL
	let expectedByteLength: Int64?
	let sha256Hex: String?
	let edSignatureBase64: String?
	let minimumSystemVersion: String?
	let chromiumVersion: String?
	let os: String

	var displayVersion: String {
		if !shortVersionString.isEmpty {
			return shortVersionString
		}
		return version
	}
}

enum AppcastParserError: Error, Equatable, LocalizedError {
	case emptyFeed
	case malformedXML(String)

	var errorDescription: String? {
		switch self {
		case .emptyFeed:
			return "The update feed is empty."
		case .malformedXML(let detail):
			return "Could not read update information (\(detail))."
		}
	}
}

/// Parses standard Sparkle-compatible RSS 2.0 Appcast XML feeds without external dependencies.
final class AppcastParser: NSObject, XMLParserDelegate {
	private var releases: [AppcastRelease] = []
	private var parseError: Error?

	private var insideItem = false
	private var currentElement = ""
	private var currentText = ""

	private var itemTitle = ""
	private var itemVersion = ""
	private var itemShortVersion = ""
	private var itemChannel: String?
	private var itemPubDate: String?
	private var itemDescription = ""
	private var itemReleaseNotesLink: String?
	private var itemMinimumSystemVersion: String?
	private var itemChromiumVersion: String?

	private var enclosureURL: URL?
	private var enclosureLength: Int64?
	private var enclosureVersion: String?
	private var enclosureShortVersion: String?
	private var enclosureSHA256: String?
	private var enclosureEdSignature: String?
	private var enclosureOS: String?

	static func parse(data: Data) throws -> [AppcastRelease] {
		guard !data.isEmpty else {
			throw AppcastParserError.emptyFeed
		}
		let parser = AppcastParser()
		let xml = XMLParser(data: data)
		xml.delegate = parser
		xml.shouldProcessNamespaces = false
		xml.shouldReportNamespacePrefixes = false
		let success = xml.parse()
		if !success {
			let detail = parser.parseError?.localizedDescription
				?? xml.parserError?.localizedDescription
				?? "invalid XML"
			throw AppcastParserError.malformedXML(detail)
		}
		return parser.releases
	}

	/// Selects the highest-versioned release compatible with the current OS and channel
	/// that is strictly newer than `(currentVersion, currentBuild)`.
	static func selectBestUpdate(
		from releases: [AppcastRelease],
		currentVersion: String,
		currentBuild: String,
		channel: UpdateChannel,
		currentOSVersion: String? = nil
	) -> AppcastRelease? {
		let compatible = releases.filter { release in
			let normalizedOS = release.os.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard normalizedOS.isEmpty || normalizedOS == "macos" || normalizedOS == "osx" else {
				return false
			}
			guard channel.accepts(releaseChannel: release.channel) else {
				return false
			}
			if let minOS = release.minimumSystemVersion,
			   let currentOS = currentOSVersion,
			   SemanticVersion.compareVersionStrings(currentOS, minOS) == .orderedAscending {
				return false
			}
			return isReleaseNewer(
				release,
				thanVersion: currentVersion,
				currentBuild: currentBuild
			)
		}

		return compatible.max { lhs, rhs in
			compareReleases(lhs, rhs) == .orderedAscending
		}
	}

	static func isReleaseNewer(
		_ release: AppcastRelease,
		thanVersion currentVersion: String,
		currentBuild: String
	) -> Bool {
		let shortCompare = SemanticVersion.compareVersionStrings(
			release.shortVersionString,
			currentVersion
		)
		if shortCompare != .orderedSame {
			return shortCompare == .orderedDescending
		}
		let buildCompare = SemanticVersion.compareVersionStrings(
			release.version,
			currentBuild
		)
		return buildCompare == .orderedDescending
	}

	private static func compareReleases(_ lhs: AppcastRelease, _ rhs: AppcastRelease) -> ComparisonResult {
		let shortCompare = SemanticVersion.compareVersionStrings(
			lhs.shortVersionString,
			rhs.shortVersionString
		)
		if shortCompare != .orderedSame {
			return shortCompare
		}
		return SemanticVersion.compareVersionStrings(lhs.version, rhs.version)
	}

	// MARK: - XMLParserDelegate

	func parser(
		_ parser: XMLParser,
		didStartElement elementName: String,
		namespaceURI: String?,
		qualifiedName qName: String?,
		attributes attributeDict: [String: String] = [:]
	) {
		let normalized = elementName.lowercased()
		currentElement = normalized
		currentText = ""

		if normalized == "item" {
			resetItemState()
			insideItem = true
			return
		}

		guard insideItem, normalized == "enclosure" else { return }

		if let rawURL = attributeValue(in: attributeDict, keys: ["url"]),
		   let parsedURL = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)) {
			enclosureURL = parsedURL
		}
		if let rawLength = attributeValue(in: attributeDict, keys: ["length"]),
		   let parsedLength = Int64(rawLength.trimmingCharacters(in: .whitespacesAndNewlines)),
		   parsedLength >= 0 {
			enclosureLength = parsedLength
		}
		if let v = attributeValue(in: attributeDict, keys: ["sparkle:version", "version"]) {
			enclosureVersion = v
		}
		if let sv = attributeValue(in: attributeDict, keys: ["sparkle:shortVersionString", "shortVersionString"]) {
			enclosureShortVersion = sv
		}
		if let sha = attributeValue(in: attributeDict, keys: ["sparkle:sha256", "riarc:sha256", "sha256"]) {
			enclosureSHA256 = sha
		}
		if let sig = attributeValue(in: attributeDict, keys: ["sparkle:edSignature", "edSignature"]) {
			enclosureEdSignature = sig
		}
		if let os = attributeValue(in: attributeDict, keys: ["sparkle:os", "os"]) {
			enclosureOS = os
		}
	}

	func parser(_ parser: XMLParser, foundCharacters string: String) {
		guard insideItem else { return }
		currentText.append(string)
	}

	func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
		guard insideItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
		currentText.append(text)
	}

	func parser(
		_ parser: XMLParser,
		didEndElement elementName: String,
		namespaceURI: String?,
		qualifiedName qName: String?
	) {
		let normalized = elementName.lowercased()
		let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

		if insideItem {
			switch normalized {
			case "title":
				itemTitle = trimmed
			case "sparkle:version":
				itemVersion = trimmed
			case "sparkle:shortversionstring":
				itemShortVersion = trimmed
			case "sparkle:channel":
				itemChannel = trimmed
			case "pubdate":
				itemPubDate = trimmed
			case "description":
				itemDescription = trimmed
			case "sparkle:releasenoteslink":
				itemReleaseNotesLink = trimmed
			case "sparkle:minimumsystemversion":
				itemMinimumSystemVersion = trimmed
			case "riarc:chromiumversion":
				itemChromiumVersion = trimmed
			case "item":
				finalizeCurrentItem()
				insideItem = false
			default:
				break
			}
		}
		currentElement = ""
		currentText = ""
	}

	func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
		self.parseError = parseError
	}

	// MARK: - Helpers

	private func resetItemState() {
		itemTitle = ""
		itemVersion = ""
		itemShortVersion = ""
		itemChannel = nil
		itemPubDate = nil
		itemDescription = ""
		itemReleaseNotesLink = nil
		itemMinimumSystemVersion = nil
		itemChromiumVersion = nil
		enclosureURL = nil
		enclosureLength = nil
		enclosureVersion = nil
		enclosureShortVersion = nil
		enclosureSHA256 = nil
		enclosureEdSignature = nil
		enclosureOS = nil
	}

	private func finalizeCurrentItem() {
		guard let downloadURL = enclosureURL else { return }

		let resolvedVersion = firstNonEmpty(itemVersion, enclosureVersion, itemShortVersion, enclosureShortVersion)
		guard let version = resolvedVersion else { return }
		let resolvedShortVersion = firstNonEmpty(itemShortVersion, enclosureShortVersion, version) ?? version

		let releaseNotesURL: URL? = itemReleaseNotesLink
			.flatMap { $0.isEmpty ? nil : URL(string: $0) }
		let cleanedNotes = Self.plainTextReleaseNotes(from: itemDescription)
		let normalizedSHA = enclosureSHA256?
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased()
		let normalizedSig = enclosureEdSignature?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedOS = enclosureOS?
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased() ?? "macos"

		let release = AppcastRelease(
			title: itemTitle.isEmpty ? "RiArc \(resolvedShortVersion)" : itemTitle,
			version: version,
			shortVersionString: resolvedShortVersion,
			channel: UpdateChannel.fromAppcastTag(itemChannel),
			publishedDate: itemPubDate.flatMap(Self.parseDate),
			releaseNotes: cleanedNotes,
			releaseNotesURL: releaseNotesURL,
			downloadURL: downloadURL,
			expectedByteLength: enclosureLength,
			sha256Hex: (normalizedSHA?.isEmpty == false) ? normalizedSHA : nil,
			edSignatureBase64: (normalizedSig?.isEmpty == false) ? normalizedSig : nil,
			minimumSystemVersion: (itemMinimumSystemVersion?.isEmpty == false) ? itemMinimumSystemVersion : nil,
			chromiumVersion: (itemChromiumVersion?.isEmpty == false) ? itemChromiumVersion : nil,
			os: normalizedOS.isEmpty ? "macos" : normalizedOS
		)
		releases.append(release)
	}

	private func attributeValue(in dict: [String: String], keys: [String]) -> String? {
		for key in keys {
			if let exact = dict[key] {
				return exact
			}
			if let match = dict.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
				return match.value
			}
		}
		return nil
	}

	private func firstNonEmpty(_ candidates: String?...) -> String? {
		for candidate in candidates {
			if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
			   !trimmed.isEmpty {
				return trimmed
			}
		}
		return nil
	}

	static func plainTextReleaseNotes(from rawHTML: String) -> String {
		let trimmed = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }

		var text = trimmed
		let blockReplacements: [(String, String)] = [
			("(?i)<br\\s*/?>", "\n"),
			("(?i)</p>", "\n"),
			("(?i)</div>", "\n"),
			("(?i)</h[1-6]>", "\n"),
			("(?i)<li[^>]*>", "\u{2022} "),
			("(?i)</li>", "\n"),
			("<[^>]+>", "")
		]
		for (pattern, replacement) in blockReplacements {
			if let regex = try? NSRegularExpression(pattern: pattern) {
				let range = NSRange(text.startIndex..<text.endIndex, in: text)
				text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
			}
		}

		let entities: [(String, String)] = [
			("&amp;", "&"),
			("&lt;", "<"),
			("&gt;", ">"),
			("&quot;", "\""),
			("&#39;", "'"),
			("&apos;", "'"),
			("&nbsp;", " ")
		]
		for (entity, decoded) in entities {
			text = text.replacingOccurrences(of: entity, with: decoded)
		}

		let lines = text
			.components(separatedBy: .newlines)
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
		return lines.joined(separator: "\n")
	}

	private static func parseDate(_ string: String) -> Date? {
		let rfc2822 = DateFormatter()
		rfc2822.locale = Locale(identifier: "en_US_POSIX")
		rfc2822.timeZone = TimeZone(secondsFromGMT: 0)
		for format in [
			"EEE, dd MMM yyyy HH:mm:ss Z",
			"EEE, dd MMM yyyy HH:mm:ss zzz",
			"dd MMM yyyy HH:mm:ss Z"
		] {
			rfc2822.dateFormat = format
			if let date = rfc2822.date(from: string) {
				return date
			}
		}
		let iso = ISO8601DateFormatter()
		return iso.date(from: string)
	}
}
