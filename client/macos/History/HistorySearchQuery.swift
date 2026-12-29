import Foundation

enum HistoryURLNormalizer {
	static func canonicalKey(for rawURL: String) -> String {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		guard var components = URLComponents(string: trimmed) else {
			return trimmed.lowercased()
		}
		if let scheme = components.scheme {
			components.scheme = scheme.lowercased()
		}
		if let host = components.host {
			components.host = host.lowercased()
		}
		if components.path == "/" {
			components.path = ""
		} else if components.path.hasSuffix("/") && components.path.count > 1 {
			components.path = String(components.path.dropLast())
		}
		return components.string ?? trimmed.lowercased()
	}

	static func normalizedDomain(for rawInput: String) -> String {
		let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }

		var candidate = trimmed
		if let url = URL(string: candidate), let host = url.host, !host.isEmpty {
			candidate = host
		} else if !candidate.contains("://"),
		          let url = URL(string: "https://\(candidate)"),
		          let host = url.host,
		          !host.isEmpty {
			candidate = host
		} else {
			if let slash = candidate.firstIndex(of: "/") {
				candidate = String(candidate[..<slash])
			}
			if let colon = candidate.firstIndex(of: ":") {
				candidate = String(candidate[..<colon])
			}
		}

		var lower = candidate.lowercased()
		if lower.hasPrefix("www.") && lower.count > 4 {
			lower = String(lower.dropFirst(4))
		}
		while lower.hasSuffix(".") {
			lower.removeLast()
		}
		return lower
	}

	static func domainMatches(host: String, filter: String) -> Bool {
		let normalizedHost = normalizedDomain(for: host)
		let normalizedFilter = normalizedDomain(for: filter)
		guard !normalizedHost.isEmpty, !normalizedFilter.isEmpty else { return false }
		return normalizedHost == normalizedFilter || normalizedHost.hasSuffix(".\(normalizedFilter)")
	}
}

struct HistorySearchQuery: Equatable, Sendable {
	let rawQuery: String
	let siteFilters: [String]
	let textTerms: [String]

	var primarySiteFilter: String? {
		siteFilters.first
	}

	var textQuery: String {
		textTerms.joined(separator: " ")
	}

	var isEmpty: Bool {
		siteFilters.isEmpty && textTerms.isEmpty
	}

	static func parse(_ raw: String) -> HistorySearchQuery {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return HistorySearchQuery(rawQuery: raw, siteFilters: [], textTerms: [])
		}

		var sites: [String] = []
		var seenSites: Set<String> = []
		var terms: [String] = []

		for token in trimmed.split(whereSeparator: \.isWhitespace) {
			let word = String(token)
			let lower = word.lowercased()
			if lower.hasPrefix("site:") {
				let rawDomain = String(word.dropFirst("site:".count))
				let normalized = HistoryURLNormalizer.normalizedDomain(for: rawDomain)
				if !normalized.isEmpty && seenSites.insert(normalized).inserted {
					sites.append(normalized)
				}
			} else {
				terms.append(word)
			}
		}

		return HistorySearchQuery(
			rawQuery: raw,
			siteFilters: sites,
			textTerms: terms
		)
	}

	func effectiveSiteFilters(selectedSite: String?) -> [String] {
		var combined = siteFilters
		if let selectedSite {
			let normalized = HistoryURLNormalizer.normalizedDomain(for: selectedSite)
			if !normalized.isEmpty && !combined.contains(normalized) {
				combined.append(normalized)
			}
		}
		return combined
	}

	/// Produces a query string compatible with Chromium's HistoryService text search
	/// (stripping the `site:` operator prefix so multi-year entries match on disk).
	func backendQuery(selectedSite: String?) -> String {
		var parts: [String] = []
		var seen: Set<String> = []
		for site in effectiveSiteFilters(selectedSite: selectedSite) {
			if seen.insert(site.lowercased()).inserted {
				parts.append(site)
			}
		}
		for term in textTerms {
			let lower = term.lowercased()
			if seen.insert(lower).inserted {
				parts.append(term)
			}
		}
		return parts.joined(separator: " ")
	}

	func matches(_ entry: HistoryStreamItem, selectedSite: String? = nil) -> Bool {
		let sites = effectiveSiteFilters(selectedSite: selectedSite)
		if !sites.isEmpty {
			let entryHost = HistoryURLNormalizer.normalizedDomain(for: entry.url)
			for site in sites {
				if !HistoryURLNormalizer.domainMatches(host: entryHost, filter: site) {
					return false
				}
			}
		}

		if !textTerms.isEmpty {
			let haystackTitle = entry.title.lowercased()
			let haystackURL = entry.url.lowercased()
			for term in textTerms {
				let needle = term.lowercased()
				if !haystackTitle.contains(needle) && !haystackURL.contains(needle) {
					return false
				}
			}
		}

		return true
	}
}
