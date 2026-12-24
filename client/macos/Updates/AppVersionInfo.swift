import Foundation

/// SemVer and dotted-numeric version comparator supporting Sparkle version strings
/// (e.g. `1.2.3`, `1.2.3.4`, `1.2.3-beta.2`, `v2.0.0+build.5`).
struct SemanticVersion: Comparable, Equatable, Hashable, Codable, CustomStringConvertible, Sendable {
	let rawValue: String
	let components: [Int]
	let prerelease: [String]

	init?(_ string: String) {
		var trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
			trimmed.removeFirst()
		}
		guard !trimmed.isEmpty else { return nil }

		// Strip build metadata (+...) before comparing per SemVer 2.0.0.
		let withoutBuild: String
		if let plusIndex = trimmed.firstIndex(of: "+") {
			withoutBuild = String(trimmed[..<plusIndex])
		} else {
			withoutBuild = trimmed
		}

		let corePart: String
		let prereleasePart: String?
		if let dashIndex = withoutBuild.firstIndex(of: "-") {
			corePart = String(withoutBuild[..<dashIndex])
			let suffix = String(withoutBuild[withoutBuild.index(after: dashIndex)...])
			prereleasePart = suffix.isEmpty ? nil : suffix
		} else {
			corePart = withoutBuild
			prereleasePart = nil
		}

		let rawParts = corePart.split(separator: ".", omittingEmptySubsequences: false)
		guard !rawParts.isEmpty else { return nil }

		var parsed: [Int] = []
		parsed.reserveCapacity(rawParts.count)
		for part in rawParts {
			guard !part.isEmpty, part.allSatisfy(\.isASCII), let value = Int(part), value >= 0 else {
				return nil
			}
			parsed.append(value)
		}

		self.rawValue = string.trimmingCharacters(in: .whitespacesAndNewlines)
		self.components = parsed
		if let prereleasePart {
			self.prerelease = prereleasePart
				.split(separator: ".", omittingEmptySubsequences: true)
				.map(String.init)
		} else {
			self.prerelease = []
		}
	}

	var description: String { rawValue }

	static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
		let maxCount = max(lhs.components.count, rhs.components.count)
		for index in 0..<maxCount {
			let l = index < lhs.components.count ? lhs.components[index] : 0
			let r = index < rhs.components.count ? rhs.components[index] : 0
			if l != r {
				return l < r
			}
		}

		// Stable release is newer than a prerelease of the same numeric version.
		if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty {
			return false
		}
		if lhs.prerelease.isEmpty {
			return false
		}
		if rhs.prerelease.isEmpty {
			return true
		}

		let preCount = min(lhs.prerelease.count, rhs.prerelease.count)
		for index in 0..<preCount {
			let l = lhs.prerelease[index]
			let r = rhs.prerelease[index]
			if l == r { continue }
			if let li = Int(l), let ri = Int(r) {
				return li < ri
			}
			if Int(l) != nil {
				return true
			}
			if Int(r) != nil {
				return false
			}
			return l.localizedStandardCompare(r) == .orderedAscending
		}
		return lhs.prerelease.count < rhs.prerelease.count
	}

	static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
		!(lhs < rhs) && !(rhs < lhs)
	}

	func hash(into hasher: inout Hasher) {
		var normalized = components
		while normalized.count > 1 && normalized.last == 0 {
			normalized.removeLast()
		}
		hasher.combine(normalized)
		hasher.combine(prerelease)
	}

	/// Compares two version strings numerically when parseable, falling back to
	/// `localizedStandardCompare` for non-numeric identifiers.
	static func compareVersionStrings(_ lhs: String, _ rhs: String) -> ComparisonResult {
		if let left = SemanticVersion(lhs), let right = SemanticVersion(rhs) {
			if left < right { return .orderedAscending }
			if right < left { return .orderedDescending }
			return .orderedSame
		}
		return lhs.localizedStandardCompare(rhs)
	}
}

enum UpdateChannel: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
	case stable
	case beta
	case nightly

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .stable: return "Stable"
		case .beta: return "Beta"
		case .nightly: return "Nightly"
		}
	}

	var detailDescription: String {
		switch self {
		case .stable: return "Recommended releases with verified stability."
		case .beta: return "Early access to upcoming features before stable release."
		case .nightly: return "Latest development builds with frequent updates."
		}
	}

	/// Returns true when a release published on `releaseChannel` is eligible for
	/// a user subscribed to this channel.
	func accepts(releaseChannel: UpdateChannel) -> Bool {
		switch self {
		case .stable:
			return releaseChannel == .stable
		case .beta:
			return releaseChannel == .stable || releaseChannel == .beta
		case .nightly:
			return true
		}
	}

	static func fromAppcastTag(_ rawTag: String?) -> UpdateChannel {
		guard let trimmed = rawTag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
		      !trimmed.isEmpty else {
			return .stable
		}
		switch trimmed {
		case "beta", "rc", "preview":
			return .beta
		case "nightly", "canary", "dev", "alpha":
			return .nightly
		default:
			return .stable
		}
	}
}

struct AppVersionInfo: Equatable, Sendable {
	let appVersion: String
	let buildVersion: String
	let engineName: String
	let chromiumVersion: String?
	let chromiumRevision: String?

	init(
		appVersion: String,
		buildVersion: String? = nil,
		engineName: String = "Chromium",
		chromiumVersion: String? = nil,
		chromiumRevision: String? = nil
	) {
		let trimmedApp = appVersion.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedApp = trimmedApp.isEmpty ? "1.0" : trimmedApp
		let trimmedBuild = buildVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedBuild = (trimmedBuild?.isEmpty == false) ? trimmedBuild! : normalizedApp
		let trimmedEngine = engineName.trimmingCharacters(in: .whitespacesAndNewlines)
		self.appVersion = normalizedApp
		self.buildVersion = normalizedBuild
		self.engineName = trimmedEngine.isEmpty ? "Chromium" : trimmedEngine
		let trimmedChromium = chromiumVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
		self.chromiumVersion = (trimmedChromium?.isEmpty == false) ? trimmedChromium : nil
		let trimmedRevision = chromiumRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
		self.chromiumRevision = (trimmedRevision?.isEmpty == false) ? trimmedRevision : nil
	}

	var displayAppVersion: String {
		if buildVersion != appVersion {
			return "\(appVersion) (\(buildVersion))"
		}
		return appVersion
	}

	var displayChromiumVersion: String? {
		guard let chromiumVersion else { return nil }
		return "\(engineName) \(chromiumVersion)"
	}

	var combinedVersionSummary: String {
		if let engineLine = displayChromiumVersion {
			return "Version \(displayAppVersion) \u{2022} \(engineLine)"
		}
		return "Version \(displayAppVersion)"
	}

	static func resolve(
		api: UnsafePointer<ri_api_v2>?,
		bundle: Bundle = .main
	) -> AppVersionInfo {
		let infoDict = bundle.infoDictionary ?? [:]
		let shortVersion = (infoDict["CFBundleShortVersionString"] as? String)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let buildNumber = (infoDict["CFBundleVersion"] as? String)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let fallbackChromium = ((infoDict["RiArcChromiumVersion"] as? String)
			?? (infoDict["RIChromiumVersion"] as? String))?
			.trimmingCharacters(in: .whitespacesAndNewlines)

		var engineName = "Chromium"
		var chromiumVersion: String? = (fallbackChromium?.isEmpty == false) ? fallbackChromium : nil
		var chromiumRevision: String? = nil

		if let api,
		   SDKBridge.apiStructHasField(api, \.get_info),
		   let getInfo = api.pointee.get_info {
			var sdkInfo = ri_sdk_info()
			sdkInfo.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			if getInfo(&sdkInfo) == RI_OK {
				if let enginePtr = sdkInfo.engine {
					let parsed = String(cString: enginePtr).trimmingCharacters(in: .whitespacesAndNewlines)
					if !parsed.isEmpty {
						engineName = parsed.prefix(1).uppercased() + parsed.dropFirst()
					}
				}
				if let versionPtr = sdkInfo.engine_version {
					let parsed = String(cString: versionPtr).trimmingCharacters(in: .whitespacesAndNewlines)
					if !parsed.isEmpty {
						chromiumVersion = parsed
					}
				}
				if let revPtr = sdkInfo.engine_revision {
					let parsed = String(cString: revPtr).trimmingCharacters(in: .whitespacesAndNewlines)
					if !parsed.isEmpty {
						chromiumRevision = parsed
					}
				}
			}
		}

		return AppVersionInfo(
			appVersion: (shortVersion?.isEmpty == false) ? shortVersion! : "1.0",
			buildVersion: (buildNumber?.isEmpty == false) ? buildNumber : nil,
			engineName: engineName,
			chromiumVersion: chromiumVersion,
			chromiumRevision: chromiumRevision
		)
	}
}
