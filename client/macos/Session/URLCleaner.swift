import Foundation

enum URLCleaner {
	private static let exactTrackingParameterNames: Set<String> = [
		"fbclid",
		"gclid",
		"dclid",
		"gbraid",
		"wbraid",
		"msclkid",
		"mc_cid",
		"mc_eid",
		"igshid",
		"si",
		"ref_src",
		"ref_url",
		"spm",
		"_hsenc",
		"_hsmi",
		"yclid",
		"oly_enc_id",
		"oly_anon_id",
		"vero_id",
		"mkt_tok"
	]

	static func clean(_ rawURL: String) -> String {
		guard var components = URLComponents(string: rawURL),
		      let scheme = components.scheme?.lowercased(),
		      scheme == "http" || scheme == "https" else {
			return rawURL
		}
		guard let queryItems = components.percentEncodedQueryItems else {
			return rawURL
		}
		let filtered = queryItems.filter { !isTrackingParameter($0.name) }
		guard filtered.count != queryItems.count else {
			return rawURL
		}
		if filtered.isEmpty {
			components.queryItems = nil
		} else {
			components.percentEncodedQueryItems = filtered
		}
		return components.string ?? rawURL
	}

	static func normalizedOrigin(for rawURL: String) -> String? {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased(),
		      !scheme.isEmpty else {
			return nil
		}
		if scheme == "http" || scheme == "https" {
			guard let encodedHost = components.percentEncodedHost?.lowercased(), !encodedHost.isEmpty else {
				return nil
			}
			let effectivePort: Int?
			if (scheme == "http" && components.port == 80)
				|| (scheme == "https" && components.port == 443) {
				effectivePort = nil
			} else {
				effectivePort = components.port
			}
			var origin = URLComponents()
			origin.scheme = scheme
			origin.percentEncodedHost = encodedHost
			origin.port = effectivePort
			return origin.string
		}
		if scheme == "file" {
			return "file://"
		}
		return nil
	}

	private static func isTrackingParameter(_ rawName: String) -> Bool {
		let lowercased = (rawName.removingPercentEncoding ?? rawName).lowercased()
		if lowercased.hasPrefix("utm_") {
			return true
		}
		return exactTrackingParameterNames.contains(lowercased)
	}
}
