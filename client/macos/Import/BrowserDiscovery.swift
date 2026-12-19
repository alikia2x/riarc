import Foundation

enum BrowserDiscovery {
	/// Strictly read-only auto-discovery across all supported macOS browsers.
	/// Never accesses macOS Keychain and never opens live SQLite databases in place.
	static func discoverInstalledBrowsers(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
		cancellation: ImportCancellationToken? = nil
	) -> [DiscoveredBrowser] {
		var discovered: [DiscoveredBrowser] = []
		for kind in ImportBrowserKind.autoDiscoverableBrowsers {
			if cancellation?.isCancelled == true { break }
			guard let relative = kind.defaultRelativePath else { continue }
			let rootURL = homeDirectory.appendingPathComponent(relative, isDirectory: true)
			if let browser = inspectBrowser(kind: kind, rootURL: rootURL, cancellation: cancellation) {
				discovered.append(browser)
			}
		}
		return discovered
	}

	/// Re-checks macOS Full Disk Access / read permissions for Safari's protected data directory.
	static func recheckSafariAccess(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
	) -> ImportAccessStatus {
		let safariRoot = homeDirectory.appendingPathComponent("Library/Safari", isDirectory: true)
		return probeSafariDirectoryAccess(safariRoot)
	}

	/// Discovers a user-chosen file or custom browser data folder (fallback for non-standard paths).
	static func discoverCustomSource(at url: URL) -> DiscoveredBrowser {
		let standardized = url.standardizedFileURL
		let fm = FileManager.default
		var isDir: ObjCBool = false
		guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir) else {
			return DiscoveredBrowser(
				kind: .custom,
				displayName: standardized.lastPathComponent,
				rootURL: standardized,
				accessStatus: .notFound,
				profiles: []
			)
		}

		if !isDir.boolValue {
			let ext = standardized.pathExtension.lowercased()
			let fileName = standardized.lastPathComponent
			if ext == "zip" {
				return discoverSafariExportZip(at: standardized)
			}
			if ext == "html" || ext == "htm" {
				let profile = DiscoveredBrowserProfile(
					sourceBrowser: .htmlBookmarks,
					sourceKey: standardized.path,
					directoryBasename: fileName,
					displayName: standardized.deletingPathExtension().lastPathComponent,
					profileDirectoryURL: standardized.deletingLastPathComponent(),
					userDataRootURL: standardized.deletingLastPathComponent(),
					availableCategories: [.pinnedTabs, .folders, .favicons],
					isDefault: true,
					lastModified: modificationDate(of: standardized)
				)
				return DiscoveredBrowser(
					kind: .htmlBookmarks,
					displayName: fileName,
					rootURL: standardized,
					accessStatus: .accessible,
					profiles: [profile]
				)
			}
			if fileName == "StorableSidebar.json" {
				let dir = standardized.deletingLastPathComponent()
				if let arc = discoverArc(rootURL: dir, cancellation: nil) {
					return arc
				}
			}
			if fileName == "Bookmarks.plist" {
				let dir = standardized.deletingLastPathComponent()
				let profile = DiscoveredBrowserProfile(
					sourceBrowser: .safari,
					sourceKey: "default",
					directoryBasename: "Default",
					displayName: "Safari",
					profileDirectoryURL: dir,
					userDataRootURL: dir,
					availableCategories: [.pinnedTabs, .folders],
					isDefault: true,
					lastModified: modificationDate(of: standardized)
				)
				return DiscoveredBrowser(
					kind: .safari,
					displayName: "Safari",
					rootURL: standardized,
					accessStatus: .accessible,
					profiles: [profile]
				)
			}
			if fileName == "Bookmarks" {
				let dir = standardized.deletingLastPathComponent()
				let profile = DiscoveredBrowserProfile(
					sourceBrowser: .chrome,
					sourceKey: dir.lastPathComponent,
					directoryBasename: dir.lastPathComponent,
					displayName: dir.lastPathComponent,
					profileDirectoryURL: dir,
					userDataRootURL: dir.deletingLastPathComponent(),
					availableCategories: [.pinnedTabs, .folders],
					isDefault: true,
					lastModified: modificationDate(of: standardized)
				)
				return DiscoveredBrowser(
					kind: .chrome,
					displayName: "Chromium Bookmarks",
					rootURL: standardized,
					accessStatus: .accessible,
					profiles: [profile]
				)
			}
			return DiscoveredBrowser(
				kind: .custom,
				displayName: fileName,
				rootURL: standardized,
				accessStatus: .unsupported("Unsupported import file format: .\(ext.isEmpty ? "unknown" : ext)"),
				profiles: []
			)
		}

		// Directory auto-detection: Arc -> Firefox -> Safari -> Chromium-family.
		if fm.fileExists(atPath: standardized.appendingPathComponent("StorableSidebar.json").path) {
			return discoverArc(rootURL: standardized, cancellation: nil) ?? DiscoveredBrowser(
				kind: .arc,
				rootURL: standardized,
				accessStatus: .notFound,
				profiles: []
			)
		}
		if standardized.lastPathComponent == "User Data",
		   fm.fileExists(atPath: standardized.deletingLastPathComponent().appendingPathComponent("StorableSidebar.json").path) {
			return discoverArc(rootURL: standardized, cancellation: nil) ?? DiscoveredBrowser(
				kind: .arc,
				rootURL: standardized,
				accessStatus: .notFound,
				profiles: []
			)
		}
		if fm.fileExists(atPath: standardized.appendingPathComponent("profiles.ini").path)
			|| fm.fileExists(atPath: standardized.appendingPathComponent("places.sqlite").path) {
			return discoverFirefox(rootURL: standardized, cancellation: nil) ?? DiscoveredBrowser(
				kind: .firefox,
				rootURL: standardized,
				accessStatus: .notFound,
				profiles: []
			)
		}
		if fm.fileExists(atPath: standardized.appendingPathComponent("Bookmarks.plist").path) {
			return discoverSafari(rootURL: standardized)
		}
		if let chromium = discoverChromiumFamily(kind: .chromium, rootURL: standardized, displayName: standardized.lastPathComponent, cancellation: nil) {
			return chromium
		}

		// Also accept a single Chromium profile directory containing Bookmarks/History/etc.
		let singleCategories = detectChromiumProfileCategories(in: standardized)
		if !singleCategories.isEmpty {
			let name = readChromiumProfileDisplayName(fromProfileDir: standardized) ?? standardized.lastPathComponent
			let profile = DiscoveredBrowserProfile(
				sourceBrowser: .chromium,
				sourceKey: standardized.lastPathComponent,
				directoryBasename: standardized.lastPathComponent,
				displayName: name,
				profileDirectoryURL: standardized,
				userDataRootURL: standardized.deletingLastPathComponent(),
				availableCategories: singleCategories,
				isDefault: true,
				lastModified: modificationDate(of: standardized)
			)
			return DiscoveredBrowser(
				kind: .chromium,
				displayName: standardized.lastPathComponent,
				rootURL: standardized,
				accessStatus: .accessible,
				profiles: [profile]
			)
		}

		return DiscoveredBrowser(
			kind: .custom,
			displayName: standardized.lastPathComponent,
			rootURL: standardized,
			accessStatus: .notFound,
			profiles: []
		)
	}

	// MARK: - Per-Browser Discovery

	static func inspectBrowser(
		kind: ImportBrowserKind,
		rootURL: URL,
		cancellation: ImportCancellationToken?
	) -> DiscoveredBrowser? {
		let fm = FileManager.default
		var isDir: ObjCBool = false
		guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
			return nil
		}

		switch kind {
		case .arc:
			return discoverArc(rootURL: rootURL, cancellation: cancellation)
		case .chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi:
			return discoverChromiumFamily(kind: kind, rootURL: rootURL, displayName: kind.displayName, cancellation: cancellation)
		case .safari:
			return discoverSafari(rootURL: rootURL)
		case .firefox:
			return discoverFirefox(rootURL: rootURL, cancellation: cancellation)
		case .safariExport, .htmlBookmarks, .custom:
			return nil
		}
	}

	struct ArcDirectories {
		let sidebarDirectory: URL
		let userDataDirectory: URL
	}

	/// Resolves Arc's split macOS layout (`Arc/` holding `Storable*.json` and
	/// `Arc/User Data/` holding `Local State` and Chromium profile folders),
	/// while also supporting a flat directory containing both (e.g. test fixtures).
	static func resolveArcDirectories(from rootURL: URL) -> ArcDirectories {
		let fm = FileManager.default
		let standardized = rootURL.standardizedFileURL
		let sidebarInRoot = standardized.appendingPathComponent("StorableSidebar.json", isDirectory: false)
		let userDataChild = standardized.appendingPathComponent("User Data", isDirectory: true)
		let parent = standardized.deletingLastPathComponent()
		let sidebarInParent = parent.appendingPathComponent("StorableSidebar.json", isDirectory: false)

		if fm.fileExists(atPath: sidebarInRoot.path) {
			var isDir: ObjCBool = false
			let hasUserDataChild = fm.fileExists(atPath: userDataChild.path, isDirectory: &isDir) && isDir.boolValue
			return ArcDirectories(
				sidebarDirectory: standardized,
				userDataDirectory: hasUserDataChild ? userDataChild : standardized
			)
		}

		if standardized.lastPathComponent == "User Data",
		   fm.fileExists(atPath: sidebarInParent.path) {
			return ArcDirectories(
				sidebarDirectory: parent,
				userDataDirectory: standardized
			)
		}

		var isDir: ObjCBool = false
		let hasUserDataChild = fm.fileExists(atPath: userDataChild.path, isDirectory: &isDir) && isDir.boolValue
		return ArcDirectories(
			sidebarDirectory: standardized,
			userDataDirectory: hasUserDataChild ? userDataChild : standardized
		)
	}

	static func discoverArc(rootURL: URL, cancellation: ImportCancellationToken?) -> DiscoveredBrowser? {
		let fm = FileManager.default
		let access = probeDirectoryReadAccess(rootURL)
		if !access.isAccessible {
			return access == .notFound ? nil : DiscoveredBrowser(
				kind: .arc,
				rootURL: rootURL,
				accessStatus: access,
				profiles: []
			)
		}

		let dirs = resolveArcDirectories(from: rootURL)
		let sidebarDir = dirs.sidebarDirectory
		let userDataDir = dirs.userDataDirectory
		let sidebarURL = sidebarDir.appendingPathComponent("StorableSidebar.json", isDirectory: false)
		let hasSidebar = fm.fileExists(atPath: sidebarURL.path)
		let infoCache = readChromiumLocalStateInfoCache(in: userDataDir)

		var profileDirs: [String: URL] = [:]
		if let entries = try? fm.contentsOfDirectory(
			at: userDataDir,
			includingPropertiesForKeys: [.isDirectoryKey],
			options: [.skipsHiddenFiles]
		) {
			for entry in entries {
				guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
				let name = entry.lastPathComponent
				if name == "Default" || name.hasPrefix("Profile ") || infoCache[name] != nil {
					profileDirs[name] = entry
				}
			}
		}

		// Also gather custom profile basenames referenced in StorableSidebar.json.
		var sidebarDisplayNames: [String: String] = [:]
		var arcWorkspaceCategories: Set<ImportCategory> = []
		if hasSidebar, let data = try? Data(contentsOf: sidebarURL),
		   let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		   let sidebar = root["sidebar"] as? [String: Any],
		   let containers = sidebar["containers"] as? [[String: Any]],
		   let primary = containers.first(where: { $0["spaces"] != nil || $0["items"] != nil })
		       ?? (containers.count > 1 ? containers[1] : nil) {
			arcWorkspaceCategories.insert(.spacesAndTabs)
			arcWorkspaceCategories.insert(.favorites)
			arcWorkspaceCategories.insert(.pinnedTabs)
			arcWorkspaceCategories.insert(.folders)
			arcWorkspaceCategories.insert(.todayTabs)
			arcWorkspaceCategories.insert(.splitViews)

			let spaces = ArcImporter.alternatingPairs(
				from: primary["spaces"],
				transformKey: { $0 as? String },
				transformValue: { $0 as? [String: Any] }
			)
			for (_, spaceDict) in spaces {
				if let profileDict = spaceDict["profile"] as? [String: Any] {
					if profileDict["default"] as? Bool == true {
						sidebarDisplayNames["Default"] = sidebarDisplayNames["Default"] ?? "Default"
						let defaultDir = userDataDir.appendingPathComponent("Default", isDirectory: true)
						if fm.fileExists(atPath: defaultDir.path) {
							profileDirs["Default"] = defaultDir
						}
					} else if let custom = profileDict["custom"] as? [String: Any],
					          let inner = custom["_0"] as? [String: Any],
					          let basename = (inner["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
					          !basename.isEmpty {
						sidebarDisplayNames[basename] = basename
						let dir = userDataDir.appendingPathComponent(basename, isDirectory: true)
						if fm.fileExists(atPath: dir.path) {
							profileDirs[basename] = dir
						}
					}
				}
			}
		}

		let archiveURL = sidebarDir.appendingPathComponent("StorableArchiveItems.json", isDirectory: false)
		let legacyArchiveURL = sidebarDir.appendingPathComponent("StorableArchive.json", isDirectory: false)
		if fm.fileExists(atPath: archiveURL.path) || fm.fileExists(atPath: legacyArchiveURL.path) {
			arcWorkspaceCategories.insert(.archivedTabs)
		}

		var allKeys = Set(profileDirs.keys)
		allKeys.formUnion(sidebarDisplayNames.keys)
		if hasSidebar && infoCache["Default"] != nil {
			allKeys.insert("Default")
		}
		if hasSidebar && allKeys.isEmpty {
			allKeys.insert("Default")
		}
		guard !allKeys.isEmpty || hasSidebar else { return nil }

		let sortedKeys = allKeys.sorted { lhs, rhs in
			if lhs == "Default" && rhs != "Default" { return true }
			if rhs == "Default" && lhs != "Default" { return false }
			return lhs.localizedStandardCompare(rhs) == .orderedAscending
		}

		var profiles: [DiscoveredBrowserProfile] = []
		for dirKey in sortedKeys {
			if cancellation?.isCancelled == true { break }
			let profileURL = profileDirs[dirKey] ?? userDataDir.appendingPathComponent(dirKey, isDirectory: true)
			var categories = arcWorkspaceCategories
			if fm.fileExists(atPath: profileURL.path) {
				let chromiumCats = detectChromiumProfileCategories(in: profileURL)
				categories.formUnion(chromiumCats.filter { $0.isSDKCategory })
			}
			let cachedName = (infoCache[dirKey]?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
			let prefsName = fm.fileExists(atPath: profileURL.path) ? readChromiumProfileDisplayName(fromProfileDir: profileURL) : nil
			let displayName: String
			if let cachedName, !cachedName.isEmpty {
				displayName = cachedName
			} else if let prefsName, !prefsName.isEmpty {
				displayName = prefsName
			} else if let fallback = sidebarDisplayNames[dirKey], !fallback.isEmpty {
				displayName = fallback
			} else {
				displayName = dirKey
			}
			profiles.append(
				DiscoveredBrowserProfile(
					sourceBrowser: .arc,
					sourceKey: dirKey == "Default" ? "default" : dirKey,
					directoryBasename: dirKey,
					displayName: displayName,
					profileDirectoryURL: profileURL,
					userDataRootURL: sidebarDir,
					availableCategories: categories,
					isDefault: dirKey == "Default",
					lastModified: modificationDate(of: hasSidebar ? sidebarURL : profileURL)
				)
			)
		}

		guard !profiles.isEmpty else { return nil }
		return DiscoveredBrowser(
			kind: .arc,
			rootURL: sidebarDir,
			accessStatus: .accessible,
			profiles: profiles
		)
	}

	static func discoverChromiumFamily(
		kind: ImportBrowserKind,
		rootURL: URL,
		displayName: String,
		cancellation: ImportCancellationToken?
	) -> DiscoveredBrowser? {
		let fm = FileManager.default
		let access = probeDirectoryReadAccess(rootURL)
		if !access.isAccessible {
			return access == .notFound ? nil : DiscoveredBrowser(
				kind: kind,
				displayName: displayName,
				rootURL: rootURL,
				accessStatus: access,
				profiles: []
			)
		}

		let infoCache = readChromiumLocalStateInfoCache(in: rootURL)
		var candidateKeys: Set<String> = Set(infoCache.keys)

		if let entries = try? fm.contentsOfDirectory(
			at: rootURL,
			includingPropertiesForKeys: [.isDirectoryKey],
			options: [.skipsHiddenFiles]
		) {
			for entry in entries {
				guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
				let name = entry.lastPathComponent
				if name == "Default" || name.hasPrefix("Profile ") {
					candidateKeys.insert(name)
				}
			}
		}

		let sortedKeys = candidateKeys.sorted { lhs, rhs in
			if lhs == "Default" && rhs != "Default" { return true }
			if rhs == "Default" && lhs != "Default" { return false }
			return lhs.localizedStandardCompare(rhs) == .orderedAscending
		}

		var profiles: [DiscoveredBrowserProfile] = []
		for dirKey in sortedKeys {
			if cancellation?.isCancelled == true { break }
			let profileURL = rootURL.appendingPathComponent(dirKey, isDirectory: true)
			var isDir: ObjCBool = false
			guard fm.fileExists(atPath: profileURL.path, isDirectory: &isDir), isDir.boolValue else {
				continue
			}
			let categories = detectChromiumProfileCategories(in: profileURL)
			guard !categories.isEmpty else { continue }

			let cachedName = (infoCache[dirKey]?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
			let prefsName = readChromiumProfileDisplayName(fromProfileDir: profileURL)
			let resolvedName: String
			if let cachedName, !cachedName.isEmpty {
				resolvedName = cachedName
			} else if let prefsName, !prefsName.isEmpty {
				resolvedName = prefsName
			} else {
				resolvedName = dirKey
			}

			profiles.append(
				DiscoveredBrowserProfile(
					sourceBrowser: kind,
					sourceKey: dirKey,
					directoryBasename: dirKey,
					displayName: resolvedName,
					profileDirectoryURL: profileURL,
					userDataRootURL: rootURL,
					availableCategories: categories,
					isDefault: dirKey == "Default",
					lastModified: modificationDate(of: profileURL.appendingPathComponent("Bookmarks"))
						?? modificationDate(of: profileURL.appendingPathComponent("History"))
						?? modificationDate(of: profileURL)
				)
			)
		}

		guard !profiles.isEmpty else { return nil }
		return DiscoveredBrowser(
			kind: kind,
			displayName: displayName,
			rootURL: rootURL,
			accessStatus: .accessible,
			profiles: profiles
		)
	}

	static func discoverSafari(rootURL: URL) -> DiscoveredBrowser {
		let access = probeSafariDirectoryAccess(rootURL)
		guard access.isAccessible else {
			return DiscoveredBrowser(
				kind: .safari,
				rootURL: rootURL,
				accessStatus: access,
				profiles: []
			)
		}

		let fm = FileManager.default
		var baseCategories: Set<ImportCategory> = []
		let bookmarksURL = rootURL.appendingPathComponent("Bookmarks.plist", isDirectory: false)
		let historyURL = rootURL.appendingPathComponent("History.db", isDirectory: false)
		let faviconDBURL = rootURL.appendingPathComponent("Favicon Cache/favicons.db", isDirectory: false)

		if fm.fileExists(atPath: bookmarksURL.path) {
			baseCategories.insert(.pinnedTabs)
			baseCategories.insert(.folders)
		}
		if fm.fileExists(atPath: historyURL.path) {
			baseCategories.insert(.history)
		}
		if fm.fileExists(atPath: faviconDBURL.path) {
			baseCategories.insert(.favicons)
		}

		var profiles: [DiscoveredBrowserProfile] = []
		profiles.append(
			DiscoveredBrowserProfile(
				sourceBrowser: .safari,
				sourceKey: "default",
				directoryBasename: "Default",
				displayName: "Personal",
				profileDirectoryURL: rootURL,
				userDataRootURL: rootURL,
				availableCategories: baseCategories,
				accessStatus: .accessible,
				isDefault: true,
				lastModified: modificationDate(of: bookmarksURL) ?? modificationDate(of: historyURL)
			)
		)

		// Modern macOS Safari Profiles live under ~/Library/Safari/Profiles/<UUID>
		// (or ~/Library/Containers/com.apple.Safari/Data/Library/Safari/Profiles/<UUID>)
		// and also as named sections inside Bookmarks.plist.
		let discoveredSafariProfiles = SafariImporter.discoverModernProfiles(in: rootURL)
		for profile in discoveredSafariProfiles where profile.sourceKey != "default" {
			profiles.append(profile)
		}

		return DiscoveredBrowser(
			kind: .safari,
			rootURL: rootURL,
			accessStatus: .accessible,
			profiles: profiles
		)
	}

	static func discoverSafariExportZip(at zipURL: URL) -> DiscoveredBrowser {
		do {
			let entryNames = try SafariArchiveReader.listEntries(in: zipURL)
			let lowerNames = entryNames.map { $0.lowercased() }
			var categories: Set<ImportCategory> = []
			if lowerNames.contains(where: { $0.hasSuffix("bookmarks.html") || $0.hasSuffix("bookmarks.plist") || $0.hasSuffix("bookmarks.json") }) {
				categories.insert(.pinnedTabs)
				categories.insert(.folders)
			}
			if lowerNames.contains(where: { $0.hasSuffix("history.json") }) {
				categories.insert(.history)
			}
			if lowerNames.contains(where: { $0.hasSuffix("paymentcards.json") || $0.hasSuffix("payment cards.json") }) {
				categories.insert(.autofill)
			}
			if lowerNames.contains(where: { $0.hasSuffix("extensions.json") }) {
				categories.insert(.extensions)
			}
			let profile = DiscoveredBrowserProfile(
				sourceBrowser: .safariExport,
				sourceKey: zipURL.lastPathComponent,
				directoryBasename: zipURL.lastPathComponent,
				displayName: zipURL.deletingPathExtension().lastPathComponent,
				profileDirectoryURL: zipURL.deletingLastPathComponent(),
				userDataRootURL: zipURL,
				availableCategories: categories,
				isDefault: true,
				lastModified: modificationDate(of: zipURL)
			)
			return DiscoveredBrowser(
				kind: .safariExport,
				displayName: "Safari Export (\(zipURL.lastPathComponent))",
				rootURL: zipURL,
				accessStatus: .accessible,
				profiles: [profile]
			)
		} catch {
			return DiscoveredBrowser(
				kind: .safariExport,
				displayName: "Safari Export",
				rootURL: zipURL,
				accessStatus: .unsupported(error.localizedDescription),
				profiles: []
			)
		}
	}

	static func discoverFirefox(
		rootURL: URL,
		cancellation: ImportCancellationToken?
	) -> DiscoveredBrowser? {
		let fm = FileManager.default
		let access = probeDirectoryReadAccess(rootURL)
		if !access.isAccessible {
			return access == .notFound ? nil : DiscoveredBrowser(
				kind: .firefox,
				rootURL: rootURL,
				accessStatus: access,
				profiles: []
			)
		}

		var profileSpecs: [(key: String, name: String, url: URL, isDefault: Bool)] = []
		var seenPaths: Set<String> = []

		let iniURL = rootURL.appendingPathComponent("profiles.ini", isDirectory: false)
		if fm.fileExists(atPath: iniURL.path), let content = try? String(contentsOf: iniURL, encoding: .utf8) {
			for section in parseFirefoxProfilesINI(content) {
				guard let rawPath = section["path"], !rawPath.isEmpty else { continue }
				let isRelative = section["isrelative"] != "0"
				let profileURL = isRelative
					? rootURL.appendingPathComponent(rawPath, isDirectory: true).standardizedFileURL
					: URL(fileURLWithPath: rawPath, isDirectory: true).standardizedFileURL
				guard fm.fileExists(atPath: profileURL.path) else { continue }
				guard seenPaths.insert(profileURL.path).inserted else { continue }
				let name = section["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
				let dirName = profileURL.lastPathComponent
				let isDefault = section["default"] == "1"
				profileSpecs.append((
					key: dirName,
					name: name.flatMap { $0.isEmpty ? nil : $0 } ?? dirName,
					url: profileURL,
					isDefault: isDefault
				))
			}
		}

		// Fallback: scan rootURL/Profiles/* and rootURL itself if places.sqlite sits directly there.
		if fm.fileExists(atPath: rootURL.appendingPathComponent("places.sqlite").path),
		   seenPaths.insert(rootURL.standardizedFileURL.path).inserted {
			profileSpecs.append((
				key: rootURL.lastPathComponent,
				name: "Default",
				url: rootURL.standardizedFileURL,
				isDefault: true
			))
		}
		let profilesDir = rootURL.appendingPathComponent("Profiles", isDirectory: true)
		if let entries = try? fm.contentsOfDirectory(
			at: profilesDir,
			includingPropertiesForKeys: [.isDirectoryKey],
			options: [.skipsHiddenFiles]
		) {
			for entry in entries {
				guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
				let standardized = entry.standardizedFileURL
				guard seenPaths.insert(standardized.path).inserted else { continue }
				profileSpecs.append((
					key: standardized.lastPathComponent,
					name: standardized.lastPathComponent,
					url: standardized,
					isDefault: false
				))
			}
		}

		var profiles: [DiscoveredBrowserProfile] = []
		for spec in profileSpecs {
			if cancellation?.isCancelled == true { break }
			let categories = detectFirefoxProfileCategories(in: spec.url)
			guard !categories.isEmpty else { continue }
			profiles.append(
				DiscoveredBrowserProfile(
					sourceBrowser: .firefox,
					sourceKey: spec.key,
					directoryBasename: spec.key,
					displayName: spec.name,
					profileDirectoryURL: spec.url,
					userDataRootURL: rootURL,
					availableCategories: categories,
					isDefault: spec.isDefault,
					lastModified: modificationDate(of: spec.url.appendingPathComponent("places.sqlite"))
						?? modificationDate(of: spec.url)
				)
			)
		}

		profiles.sort { lhs, rhs in
			if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
			return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
		}

		guard !profiles.isEmpty else { return nil }
		return DiscoveredBrowser(
			kind: .firefox,
			rootURL: rootURL,
			accessStatus: .accessible,
			profiles: profiles
		)
	}

	// MARK: - Helpers

	static func detectChromiumProfileCategories(in profileURL: URL) -> Set<ImportCategory> {
		let fm = FileManager.default
		var categories: Set<ImportCategory> = []
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Bookmarks").path) {
			categories.insert(.pinnedTabs)
			categories.insert(.folders)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("History").path) {
			categories.insert(.history)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Favicons").path) {
			categories.insert(.favicons)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Preferences").path)
			|| fm.fileExists(atPath: profileURL.appendingPathComponent("Secure Preferences").path) {
			categories.insert(.extensions)
			categories.insert(.searchEngines)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Web Data").path) {
			categories.insert(.searchEngines)
			categories.insert(.autofill)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Login Data").path)
			|| fm.fileExists(atPath: profileURL.appendingPathComponent("Login Data For Account").path) {
			categories.insert(.passwords)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("Cookies").path)
			|| fm.fileExists(atPath: profileURL.appendingPathComponent("Network/Cookies").path) {
			categories.insert(.cookies)
		}
		return categories
	}

	static func detectFirefoxProfileCategories(in profileURL: URL) -> Set<ImportCategory> {
		let fm = FileManager.default
		var categories: Set<ImportCategory> = []
		if fm.fileExists(atPath: profileURL.appendingPathComponent("places.sqlite").path) {
			categories.insert(.pinnedTabs)
			categories.insert(.folders)
			categories.insert(.history)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("favicons.sqlite").path) {
			categories.insert(.favicons)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("cookies.sqlite").path) {
			categories.insert(.cookies)
		}
		if fm.fileExists(atPath: profileURL.appendingPathComponent("autofill-profiles.json").path) {
			categories.insert(.autofill)
		}
		return categories
	}

	static func readChromiumLocalStateInfoCache(in rootURL: URL) -> [String: [String: Any]] {
		let localStateURL = rootURL.appendingPathComponent("Local State", isDirectory: false)
		guard let data = try? Data(contentsOf: localStateURL),
		      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let profile = root["profile"] as? [String: Any],
		      let infoCache = profile["info_cache"] as? [String: [String: Any]] else {
			return [:]
		}
		return infoCache
	}

	static func readChromiumProfileDisplayName(fromProfileDir profileURL: URL) -> String? {
		let prefsURL = profileURL.appendingPathComponent("Preferences", isDirectory: false)
		guard let data = try? Data(contentsOf: prefsURL),
		      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let profile = root["profile"] as? [String: Any],
		      let name = (profile["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !name.isEmpty else {
			return nil
		}
		return name
	}

	static func probeDirectoryReadAccess(_ directoryURL: URL) -> ImportAccessStatus {
		let fm = FileManager.default
		var isDir: ObjCBool = false
		guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue else {
			return .notFound
		}
		do {
			_ = try fm.contentsOfDirectory(atPath: directoryURL.path)
			return .accessible
		} catch {
			let nsErr = error as NSError
			if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileReadNoPermissionError {
				return .fullDiskAccessRequired
			}
			if nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES)) {
				return .fullDiskAccessRequired
			}
			return .permissionDenied(error.localizedDescription)
		}
	}

	static func probeSafariDirectoryAccess(_ safariRoot: URL) -> ImportAccessStatus {
		let fm = FileManager.default
		var isDir: ObjCBool = false
		guard fm.fileExists(atPath: safariRoot.path, isDirectory: &isDir), isDir.boolValue else {
			return .notFound
		}
		// Probe Bookmarks.plist and History.db directly using open(O_RDONLY) so
		// macOS Full Disk Access denial returns EPERM/EACCES cleanly.
		let probeFiles = [
			safariRoot.appendingPathComponent("Bookmarks.plist"),
			safariRoot.appendingPathComponent("History.db")
		]
		var sawAnyFile = false
		for fileURL in probeFiles where fm.fileExists(atPath: fileURL.path) {
			sawAnyFile = true
			let fd = Darwin.open(fileURL.path, O_RDONLY)
			if fd >= 0 {
				Darwin.close(fd)
				return .accessible
			}
			let err = errno
			if err == EPERM || err == EACCES {
				return .fullDiskAccessRequired
			}
		}
		if !sawAnyFile {
			do {
				_ = try fm.contentsOfDirectory(atPath: safariRoot.path)
				return .accessible
			} catch {
				let nsErr = error as NSError
				if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileReadNoPermissionError {
					return .fullDiskAccessRequired
				}
				if nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES)) {
					return .fullDiskAccessRequired
				}
				return .permissionDenied(error.localizedDescription)
			}
		}
		return .notFound
	}

	static func parseFirefoxProfilesINI(_ content: String) -> [[String: String]] {
		var sections: [[String: String]] = []
		var currentHeader = ""
		var currentValues: [String: String] = [:]

		func flush() {
			if currentHeader.lowercased().hasPrefix("profile"), !currentValues.isEmpty {
				sections.append(currentValues)
			}
			currentValues = [:]
		}

		for rawLine in content.components(separatedBy: .newlines) {
			let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
			if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") {
				continue
			}
			if line.hasPrefix("[") && line.hasSuffix("]") {
				flush()
				currentHeader = String(line.dropFirst().dropLast())
				continue
			}
			if let eqIndex = line.firstIndex(of: "=") {
				let key = line[..<eqIndex].trimmingCharacters(in: .whitespaces).lowercased()
				let value = line[line.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)
				currentValues[key] = value
			}
		}
		flush()
		return sections
	}

	private static func modificationDate(of url: URL) -> Date? {
		(try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
	}
}
