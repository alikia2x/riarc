import Foundation

// MARK: - Host Adapter Protocol (Decouples Engine From Coordinator / UI)

@MainActor
protocol ImportHostAdapter: AnyObject {
	var existingProfiles: [ProfileRecord] { get }
	var existingSpaces: [SpaceRecord] { get }
	var existingItems: [SidebarItemRecord] { get }
	var existingSplitGroups: [SplitGroupRecord] { get }
	var sdkBridge: SDKBridge { get }

	func loadExistingProvenance(sourceBrowser: String) throws -> [ImportProvenanceRecord]

	/// Persists workspace entities (profiles, spaces, items, split groups, archives,
	/// collapsed pinned sections, active tab state, and provenance) WITHOUT wiping
	/// Universal Undo history and WITHOUT waking/loading any newly imported tabs.
	func applyImportedWorkspaceBundle(
		_ bundle: ImportBundle,
		activateSpaceID: UUID?
	) throws

	/// Opens a Chromium profile asynchronously in the background if not already ready,
	/// returning `(handle, openedStrictlyForImport)`. Never switches active Space or window.
	func acquireBackgroundProfile(
		_ profileID: UUID,
		cancellation: ImportCancellationToken
	) async -> (handle: ri_handle, openedForImport: Bool)?

	/// Closes a profile handle opened strictly for background import if it is not
	/// currently active in any window and has no live tabs.
	func releaseBackgroundProfile(_ profileID: UUID)
}

extension ImportHostAdapter {
	var existingSplitGroups: [SplitGroupRecord] { [] }
}

// MARK: - Import Engine

final class ImportEngine: @unchecked Sendable {
	struct ChunkSizes: Sendable {
		var history: Int = 500
		var favicons: Int = 100
		var extensions: Int = 200
		var passwords: Int = 250
		var cookies: Int = 500
		var searchEngines: Int = 200
		var autofill: Int = 200
	}

	let keychainProvider: KeychainSecretProvider
	let chunkSizes: ChunkSizes
	private let workerQueue = DispatchQueue(label: "com.riarc.import-engine", qos: .userInitiated)
	private var nextRequestID: UInt64 = 1
	private let requestIDLock = NSLock()

	init(
		keychainProvider: KeychainSecretProvider = SystemKeychainSecretProvider.shared,
		chunkSizes: ChunkSizes = ChunkSizes()
	) {
		self.keychainProvider = keychainProvider
		self.chunkSizes = chunkSizes
	}

	private func allocateRequestID() -> UInt64 {
		requestIDLock.lock()
		defer { requestIDLock.unlock() }
		let id = nextRequestID
		nextRequestID &+= 1
		if nextRequestID == 0 { nextRequestID = 1 }
		return id
	}

	// MARK: - Off-Main-Thread Discovery (Read-Only, Zero Keychain Prompts)

	func discoverInstalledBrowsers(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
		cancellation: ImportCancellationToken? = nil
	) async -> [DiscoveredBrowser] {
		await withCheckedContinuation { continuation in
			workerQueue.async {
				let browsers = BrowserDiscovery.discoverInstalledBrowsers(
					homeDirectory: homeDirectory,
					cancellation: cancellation
				)
				continuation.resume(returning: browsers)
			}
		}
	}

	func recheckSafariAccess(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
	) -> ImportAccessStatus {
		BrowserDiscovery.recheckSafariAccess(homeDirectory: homeDirectory)
	}

	func recheckSafariAccessAsync(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
	) async -> ImportAccessStatus {
		await withCheckedContinuation { continuation in
			workerQueue.async {
				continuation.resume(returning: BrowserDiscovery.recheckSafariAccess(homeDirectory: homeDirectory))
			}
		}
	}

	func rediscoverSafari(
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
	) async -> DiscoveredBrowser {
		await withCheckedContinuation { continuation in
			workerQueue.async {
				let safariRoot = homeDirectory.appendingPathComponent("Library/Safari", isDirectory: true)
				continuation.resume(returning: BrowserDiscovery.discoverSafari(rootURL: safariRoot))
			}
		}
	}

	func discoverCustomSource(at url: URL) async -> DiscoveredBrowser {
		await withCheckedContinuation { continuation in
			workerQueue.async {
				let browser = BrowserDiscovery.discoverCustomSource(at: url)
				continuation.resume(returning: browser)
			}
		}
	}

	// MARK: - Off-Main-Thread Dry-Run Preview (ZERO Keychain Prompts!)

	func preview(
		request: ImportRequest,
		existingProfiles: [ProfileRecord] = [],
		existingSpaces: [SpaceRecord] = [],
		existingItems: [SidebarItemRecord] = [],
		existingProvenance: [ImportProvenanceRecord] = [],
		cancellation: ImportCancellationToken? = nil
	) async throws -> ImportPreviewSummary {
		try await withCheckedThrowingContinuation { continuation in
			workerQueue.async {
				do {
					let summary = try Self.buildPreviewSync(
						request: request,
						existingProfiles: existingProfiles,
						existingSpaces: existingSpaces,
						existingItems: existingItems,
						existingProvenance: existingProvenance,
						cancellation: cancellation
					)
					continuation.resume(returning: summary)
				} catch {
					continuation.resume(throwing: error)
				}
			}
		}
	}

	private static func buildPreviewSync(
		request: ImportRequest,
		existingProfiles: [ProfileRecord],
		existingSpaces: [SpaceRecord],
		existingItems: [SidebarItemRecord],
		existingProvenance: [ImportProvenanceRecord],
		cancellation: ImportCancellationToken?
	) throws -> ImportPreviewSummary {
		try cancellation?.throwIfCancelled()

		let baseSortOrder = (existingSpaces.map(\.sortOrder).max() ?? -1) + 1
		let resolver = makeResolver(existingProfiles: existingProfiles, existingItems: existingItems)
		let profiles = request.selectedProfiles
		let categories = request.selectedCategories

		// Preview NEVER invokes macOS Keychain (`allowKeychain: false`).
		let rawBundle = try parseBundleSync(
			request: request,
			profiles: profiles,
			categories: categories,
			resolver: resolver,
			baseSortOrder: baseSortOrder,
			keyCache: nil,
			allowKeychain: false,
			cancellation: cancellation
		)

		let dedup = ImportDeduplicator.apply(
			bundle: rawBundle,
			browser: request.browser.kind,
			mode: request.mode,
			targetProfileID: request.targetProfileID,
			context: ImportDeduplicator.Context(
				existingProfiles: existingProfiles,
				existingSpaces: existingSpaces,
				existingItems: existingItems,
				existingSplitGroups: nil,
				existingProvenance: existingProvenance,
				baseSpaceSortOrder: baseSortOrder
			)
		)

		var counts = countsFromBundle(dedup.bundle)
		var profileCounts: [String: ImportCategoryCounts] = [:]
		var hasEncryptedCards = false

		// Populate fast read-only estimates for SDK categories (including encrypted DB row counts
		// without touching Keychain).
		for profile in profiles {
			try cancellation?.throwIfCancelled()
			var pCounts = ImportCategoryCounts()
			let dir = profile.profileDirectoryURL

			if categories.contains(.history) {
				if request.browser.kind == .safari {
					pCounts.history = SafariImporter.countHistory(at: dir.appendingPathComponent("History.db"))
				} else if request.browser.kind == .firefox {
					pCounts.history = FirefoxImporter.countHistory(in: dir)
				} else if request.browser.kind == .safariExport {
					pCounts.history = dedup.bundle.profilePayloads.first(where: { $0.sourceProfileKey == profile.sourceKey })?.history.count ?? 0
				} else {
					pCounts.history = ChromiumDataImporter.countHistory(in: dir)
				}
			}
			if categories.contains(.favicons) {
				if request.browser.kind == .firefox {
					pCounts.favicons = FirefoxImporter.countFavicons(in: dir)
				} else if request.browser.kind == .htmlBookmarks || request.browser.kind == .safariExport {
					pCounts.favicons = dedup.bundle.profilePayloads.first(where: { $0.sourceProfileKey == profile.sourceKey })?.favicons.count ?? 0
				} else if request.browser.kind != .safari {
					pCounts.favicons = ChromiumDataImporter.countFavicons(in: dir)
				}
			}
			if categories.contains(.extensions), request.browser.kind.usesChromiumCrypto {
				pCounts.extensions = ChromiumDataImporter.readExtensions(in: dir).count
			}
			if categories.contains(.searchEngines), request.browser.kind.usesChromiumCrypto {
				pCounts.searchEngines = ChromiumDataImporter.readSearchEngines(in: dir).count
			}
			if categories.contains(.autofill) {
				if request.browser.kind.usesChromiumCrypto {
					let af = ChromiumDataImporter.countAutofill(in: dir)
					pCounts.autofillAddresses = af.addresses
					pCounts.autofillCards = af.cards
					if af.cards > 0 && ChromiumDataImporter.hasEncryptedCreditCards(in: dir) {
						hasEncryptedCards = true
					}
				} else if request.browser.kind == .firefox {
					let af = FirefoxImporter.readAutofill(in: dir)
					pCounts.autofillAddresses = af.addresses.count
					pCounts.autofillCards = af.cards.count
				} else if request.browser.kind == .safariExport {
					pCounts.autofillCards = dedup.bundle.profilePayloads.first(where: { $0.sourceProfileKey == profile.sourceKey })?.autofillCards.count ?? 0
				}
			}
			if categories.contains(.passwords), request.browser.kind.usesChromiumCrypto {
				pCounts.passwords = ChromiumDataImporter.countPasswords(in: dir)
			}
			if categories.contains(.cookies) {
				if request.browser.kind.usesChromiumCrypto {
					pCounts.cookies = ChromiumDataImporter.countCookies(in: dir)
				} else if request.browser.kind == .firefox {
					pCounts.cookies = FirefoxImporter.countCookies(in: dir)
				}
			}

			profileCounts[profile.id] = pCounts
			counts.history += pCounts.history
			counts.favicons += pCounts.favicons
			counts.extensions += pCounts.extensions
			counts.searchEngines += pCounts.searchEngines
			counts.autofillAddresses += pCounts.autofillAddresses
			counts.autofillCards += pCounts.autofillCards
			counts.passwords += pCounts.passwords
			counts.cookies += pCounts.cookies
		}

		let needsKeychain = request.browser.kind.usesChromiumCrypto && (
			(categories.contains(.passwords) && counts.passwords > 0)
			|| (categories.contains(.cookies) && counts.cookies > 0)
			|| (categories.contains(.autofill) && hasEncryptedCards)
		)

		return ImportPreviewSummary(
			browser: request.browser.kind,
			counts: counts,
			profileCounts: profileCounts,
			duplicateItemsSkipped: dedup.skippedCount,
			blockedCategories: dedup.bundle.blockedCategories,
			warnings: dedup.bundle.warnings,
			requiresKeychainAuthorization: needsKeychain
		)
	}

	// MARK: - Full Import Execution

	func execute(
		request: ImportRequest,
		host: ImportHostAdapter,
		cancellation: ImportCancellationToken = ImportCancellationToken(),
		progress: (@Sendable (ImportProgress) -> Void)? = nil
	) async -> ImportResult {
		let startTime = Date()
		var statuses: [ImportCategory: ImportCategoryStatus] = [:]
		for category in request.selectedCategories {
			statuses[category] = .pending
		}

		func emit(
			_ phase: ImportPhase,
			category: ImportCategory? = nil,
			profileName: String? = nil,
			fraction: Double,
			message: String
		) {
			progress?(ImportProgress(
				phase: phase,
				currentCategory: category,
				currentProfileName: profileName,
				overallFraction: min(1.0, max(0.0, fraction)),
				categoryStatuses: statuses,
				message: message
			))
		}

		let existingProfiles = await host.existingProfiles
		let existingSpaces = await host.existingSpaces
		let existingItems = await host.existingItems
		let existingSplitGroups = await host.existingSplitGroups
		let existingProvenance = (try? await host.loadExistingProvenance(sourceBrowser: request.browser.kind.rawValue)) ?? []
		let baseSortOrder = (existingSpaces.map(\.sortOrder).max() ?? -1) + 1

		let keyCache = ChromiumKeyCache(provider: keychainProvider)
		defer { keyCache.zeroize() }

		let baseWantsKeychain = request.browser.kind.usesChromiumCrypto
			&& (request.selectedCategories.contains(.passwords) || request.selectedCategories.contains(.cookies))
		let checkAutofillCardsForKeychain = request.browser.kind.usesChromiumCrypto
			&& !baseWantsKeychain
			&& request.selectedCategories.contains(.autofill)

		if baseWantsKeychain {
			emit(.authorizingKeychain, fraction: 0.05, message: "Waiting for Keychain access…")
		} else {
			emit(.readingSource, fraction: 0.05, message: "Reading \(request.browser.displayName) data…")
		}

		let selectedProfiles = request.selectedProfiles
		var rawBundle: ImportBundle
		do {
			rawBundle = try await withCheckedThrowingContinuation { continuation in
				workerQueue.async {
					do {
						let wantsKeychain: Bool
						if baseWantsKeychain {
							wantsKeychain = true
						} else if checkAutofillCardsForKeychain {
							let hasEncrypted = selectedProfiles.contains {
								ChromiumDataImporter.hasEncryptedCreditCards(in: $0.profileDirectoryURL)
							}
							wantsKeychain = hasEncrypted
							if hasEncrypted {
								emit(.authorizingKeychain, category: nil, profileName: nil, fraction: 0.05, message: "Waiting for Keychain access…")
							}
						} else {
							wantsKeychain = false
						}
						let resolver = Self.makeResolver(existingProfiles: existingProfiles, existingItems: existingItems)
						let parsed = try Self.parseBundleSync(
							request: request,
							profiles: selectedProfiles,
							categories: request.selectedCategories,
							resolver: resolver,
							baseSortOrder: baseSortOrder,
							keyCache: wantsKeychain ? keyCache : nil,
							allowKeychain: wantsKeychain,
							cancellation: cancellation
						)
						continuation.resume(returning: parsed)
					} catch {
						continuation.resume(throwing: error)
					}
				}
			}
		} catch is CancellationError {
			keyCache.zeroize()
			for cat in request.selectedCategories { statuses[cat] = .cancelled }
			emit(.cancelled, fraction: 0.0, message: "Import cancelled.")
			return ImportResult(
				summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 0, foldersCount: 0, todayTabsCount: 0),
				counts: ImportCategoryCounts(),
				categoryStatuses: statuses,
				duplicateItemsSkipped: 0,
				totalImported: 0,
				totalSkipped: 0,
				totalFailed: 0,
				warnings: [],
				cancelled: true,
				durationSeconds: Date().timeIntervalSince(startTime),
				importedActiveSpaceID: nil,
				createdProfileIDs: []
			)
		} catch {
			keyCache.zeroize()
			for cat in request.selectedCategories { statuses[cat] = .failed(error.localizedDescription) }
			emit(.failed, fraction: 0.0, message: error.localizedDescription)
			return ImportResult(
				summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 0, foldersCount: 0, todayTabsCount: 0),
				counts: ImportCategoryCounts(),
				categoryStatuses: statuses,
				duplicateItemsSkipped: 0,
				totalImported: 0,
				totalSkipped: 0,
				totalFailed: 1,
				warnings: [error.localizedDescription],
				cancelled: false,
				durationSeconds: Date().timeIntervalSince(startTime),
				importedActiveSpaceID: nil,
				createdProfileIDs: []
			)
		}

		// Ensure sensitive buffers are wiped on every exit path from here on.
		defer {
			rawBundle.clearSensitiveData()
			keyCache.zeroize()
		}

		// Apply blocked statuses reported during parsing (e.g. Safari FDA denial).
		for (cat, access) in rawBundle.blockedCategories where request.selectedCategories.contains(cat) {
			statuses[cat] = .blocked(access)
		}

		// Isolate per-category Keychain denials/failures so all other categories proceed cleanly.
		var totalFailed = 0
		for payload in rawBundle.profilePayloads {
			if !payload.warnings.isEmpty {
				rawBundle.warnings.append(contentsOf: payload.warnings)
			}
			for (cat, failureStatus) in payload.categoryFailures {
				switch failureStatus {
				case .keychainDenied:
					statuses[cat] = failureStatus
				case let .completed(_, _, failed):
					totalFailed += failed
				case .failed, .cancelled:
					if statuses[cat] == .pending {
						statuses[cat] = failureStatus
					}
				default:
					break
				}
			}
		}

		// Deduplicate and transform workspace bundle.
		let dedup = ImportDeduplicator.apply(
			bundle: rawBundle,
			browser: request.browser.kind,
			mode: request.mode,
			targetProfileID: request.targetProfileID,
			context: ImportDeduplicator.Context(
				existingProfiles: existingProfiles,
				existingSpaces: existingSpaces,
				existingItems: existingItems,
				existingSplitGroups: existingSplitGroups,
				existingProvenance: existingProvenance,
				baseSpaceSortOrder: baseSortOrder
			)
		)
		var bundle = dedup.bundle
		defer { bundle.clearSensitiveData() }

		if cancellation.isCancelled {
			for cat in request.selectedCategories where statuses[cat]?.isTerminal != true {
				statuses[cat] = .cancelled
			}
			emit(.cancelled, fraction: 0.2, message: "Import cancelled.")
			return ImportResult(
				summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 0, foldersCount: 0, todayTabsCount: 0),
				counts: ImportCategoryCounts(),
				categoryStatuses: statuses,
				duplicateItemsSkipped: 0,
				totalImported: 0,
				totalSkipped: 0,
				totalFailed: 0,
				warnings: bundle.warnings,
				cancelled: true,
				durationSeconds: Date().timeIntervalSince(startTime),
				importedActiveSpaceID: nil,
				createdProfileIDs: []
			)
		}

		// Persist workspace structure on the main thread (preserves Universal Undo & keeps all tabs dormant).
		emit(.persistingWorkspace, fraction: 0.30, message: "Saving spaces, bookmarks, and tabs...")
		var counts = Self.countsFromBundle(bundle)
		var totalImported = 0
		var totalSkipped = dedup.skippedCount
		var createdProfileIDs: [UUID] = []

		var workspacePersistenceFailed = false
		do {
			let activateSpaceID = request.activateImportedSpace
				? (bundle.activeSpaceID ?? bundle.spaces.first?.id ?? bundle.items.compactMap(\.spaceID).first)
				: nil
			try await host.applyImportedWorkspaceBundle(bundle, activateSpaceID: activateSpaceID)
			createdProfileIDs = bundle.profiles.map(\.id)

			let workspaceRepairedCount = bundle.updatedSpaces.count + bundle.replacedSpaceIDs.count + bundle.removedDuplicateItemIDs.count
			let workspaceImportedCount = bundle.spaces.count + bundle.items.count + bundle.splitGroups.count + bundle.archives.count + workspaceRepairedCount
			totalImported += workspaceImportedCount

			for cat in request.selectedCategories where cat.isWorkspaceCategory {
				if statuses[cat]?.isTerminal == true { continue }
				let catCount: Int
				switch cat {
				case .spacesAndTabs: catCount = bundle.spaces.count + bundle.items.count + bundle.updatedSpaces.count + bundle.replacedSpaceIDs.count
				case .favorites: catCount = bundle.items.filter { $0.section == .favorite }.count + bundle.removedDuplicateItemIDs.count
				case .pinnedTabs: catCount = bundle.items.filter { $0.section == .pinned && $0.kind == .tab }.count
				case .folders: catCount = bundle.items.filter { $0.kind == .folder }.count
				case .todayTabs: catCount = bundle.items.filter { $0.section == .today && $0.kind == .tab }.count
				case .splitViews: catCount = bundle.splitGroups.count
				case .archivedTabs: catCount = bundle.archives.count
				default: catCount = 0
				}
				statuses[cat] = .completed(imported: catCount, skipped: 0, failed: 0)
			}
		} catch {
			workspacePersistenceFailed = true
			counts.profiles = 0
			totalFailed += 1
			for cat in request.selectedCategories where cat.isWorkspaceCategory && statuses[cat]?.isTerminal != true {
				statuses[cat] = .failed(error.localizedDescription)
			}
			bundle.warnings.append("Workspace persistence failed: \(error.localizedDescription)")
		}

		// Dispatch SDK-backed profile-scoped batch imports (History, Favicons, Extensions,
		// Search Engines, Autofill, Passwords, Cookies).
		let persistedProfileIDs = Set(existingProfiles.map(\.id)).union(createdProfileIDs)
		let activeSDKPayloads = bundle.profilePayloads.filter { $0.hasData }

		if !activeSDKPayloads.isEmpty && !cancellation.isCancelled {
			let sdkBridge = await host.sdkBridge
			if !sdkBridge.hasBrowserImportAPI {
				for cat in request.selectedCategories where cat.isSDKCategory && statuses[cat]?.isTerminal != true {
					statuses[cat] = .skipped(reason: "Not supported in this build.")
				}
			} else {
				let totalPayloads = Double(activeSDKPayloads.count)
				for (payloadIdx, payload) in activeSDKPayloads.enumerated() {
					if cancellation.isCancelled { break }
					guard persistedProfileIDs.contains(payload.targetProfileID) else {
						let reason = workspacePersistenceFailed
							? "Couldn't save profile for \(payload.sourceProfileDisplayName)."
							: "Target profile for \(payload.sourceProfileDisplayName) wasn't saved."
						bundle.warnings.append(reason)
						for cat in payload.nonEmptyCategories(in: request.selectedCategories) {
							if statuses[cat]?.isTerminal != true {
								statuses[cat] = .failed(reason)
							}
						}
						totalFailed += payload.itemCount(for: request.selectedCategories)
						continue
					}
					let baseFrac = 0.40 + (Double(payloadIdx) / totalPayloads) * 0.55
					emit(.openingBackgroundProfile, profileName: payload.sourceProfileDisplayName, fraction: baseFrac, message: "Preparing \(payload.sourceProfileDisplayName)…")

					guard let acquired = await host.acquireBackgroundProfile(payload.targetProfileID, cancellation: cancellation) else {
						if cancellation.isCancelled { break }
						totalFailed += 1
						for cat in request.selectedCategories where cat.isSDKCategory && statuses[cat]?.isTerminal != true {
							statuses[cat] = .failed("Couldn't open this profile.")
						}
						continue
					}

					let profileHandle = acquired.handle

					// 1. History
					if request.selectedCategories.contains(.history), !payload.history.isEmpty {
						let res = await dispatchChunked(
							entries: payload.history,
							chunkSize: chunkSizes.history,
							category: .history,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importHistory(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.history, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.history += res.imported
					}

					// 2. Favicons
					if request.selectedCategories.contains(.favicons), !payload.favicons.isEmpty, !cancellation.isCancelled {
						let res = await dispatchChunked(
							entries: payload.favicons,
							chunkSize: chunkSizes.favicons,
							category: .favicons,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.08 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importFavicons(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.favicons, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.favicons += res.imported
					}

					// 3. Extensions
					if request.selectedCategories.contains(.extensions), !payload.extensions.isEmpty, !cancellation.isCancelled {
						let res = await dispatchChunked(
							entries: payload.extensions,
							chunkSize: chunkSizes.extensions,
							category: .extensions,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.16 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importExtensions(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.extensions, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.extensions += res.imported
					}

					// 4. Search Engines
					if request.selectedCategories.contains(.searchEngines), !payload.searchEngines.isEmpty, !cancellation.isCancelled {
						let res = await dispatchChunked(
							entries: payload.searchEngines,
							chunkSize: chunkSizes.searchEngines,
							category: .searchEngines,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.24 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importSearchEngines(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.searchEngines, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.searchEngines += res.imported
					}

					// 5. Autofill (addresses and local payment cards dispatched separately for exact SDK counts)
					if request.selectedCategories.contains(.autofill),
					   (!payload.autofillAddresses.isEmpty || !payload.autofillCards.isEmpty),
					   !cancellation.isCancelled {
						let res = await dispatchAutofill(
							addresses: payload.autofillAddresses,
							cards: payload.autofillCards,
							chunkSize: chunkSizes.autofill,
							profileHandle: profileHandle,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.32 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						)
						mergeCategoryStatus(.autofill, result: res.tally, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.autofillAddresses += res.importedAddresses
						counts.autofillCards += res.importedCards
					}

					// 6. Passwords
					if request.selectedCategories.contains(.passwords),
					   !payload.passwords.isEmpty,
					   !cancellation.isCancelled,
					   case .keychainDenied? = statuses[.passwords] {
						// Already isolated as denied.
					} else if request.selectedCategories.contains(.passwords),
					          !payload.passwords.isEmpty,
					          !cancellation.isCancelled {
						let res = await dispatchChunked(
							entries: payload.passwords,
							chunkSize: chunkSizes.passwords,
							category: .passwords,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.40 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importPasswords(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.passwords, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.passwords += res.imported
					}

					// 7. Cookies
					if request.selectedCategories.contains(.cookies),
					   !payload.cookies.isEmpty,
					   !cancellation.isCancelled,
					   case .keychainDenied? = statuses[.cookies] {
						// Already isolated as denied.
					} else if request.selectedCategories.contains(.cookies),
					          !payload.cookies.isEmpty,
					          !cancellation.isCancelled {
						let res = await dispatchChunked(
							entries: payload.cookies,
							chunkSize: chunkSizes.cookies,
							category: .cookies,
							profileName: payload.sourceProfileDisplayName,
							baseFraction: baseFrac + 0.48 / totalPayloads,
							sdkBridge: sdkBridge,
							cancellation: cancellation,
							emit: emit
						) { reqID, chunk, done in
							await self.runOnMain {
								sdkBridge.importCookies(profile: profileHandle, requestID: reqID, entries: chunk, completion: done)
							}
						}
						mergeCategoryStatus(.cookies, result: res, into: &statuses, totalImported: &totalImported, totalSkipped: &totalSkipped, totalFailed: &totalFailed)
						counts.cookies += res.imported
					}

					if acquired.openedForImport {
						emit(.closingBackgroundProfile, profileName: payload.sourceProfileDisplayName, fraction: baseFrac + 0.54 / totalPayloads, message: "Closing background profile \(payload.sourceProfileDisplayName)...")
						await host.releaseBackgroundProfile(payload.targetProfileID)
					}
				}
			}
		}

		// Finalize any still-pending selected categories.
		for cat in request.selectedCategories where statuses[cat]?.isTerminal != true {
			if cancellation.isCancelled {
				statuses[cat] = .cancelled
			} else {
				statuses[cat] = .completed(imported: 0, skipped: 0, failed: 0)
			}
		}

		let finalPhase: ImportPhase = cancellation.isCancelled ? .cancelled : .completed
		emit(finalPhase, fraction: 1.0, message: cancellation.isCancelled ? "Import cancelled." : "Import complete.")

		return ImportResult(
			summary: bundle.summary,
			counts: counts,
			categoryStatuses: statuses,
			duplicateItemsSkipped: dedup.skippedCount,
			totalImported: totalImported,
			totalSkipped: totalSkipped,
			totalFailed: totalFailed,
			warnings: bundle.warnings,
			cancelled: cancellation.isCancelled,
			durationSeconds: Date().timeIntervalSince(startTime),
			importedActiveSpaceID: bundle.activeSpaceID,
			createdProfileIDs: createdProfileIDs
		)
	}

	// MARK: - Chunked Async SDK Dispatcher

	private struct CategoryTally {
		var imported = 0
		var skipped = 0
		var failed = 0
		var cancelled = false
		var errorMessage: String?
	}

	@MainActor
	private func runOnMain<T>(_ body: () -> T) -> T {
		body()
	}

	private func dispatchChunked<Entry>(
		entries: [Entry],
		chunkSize: Int,
		category: ImportCategory,
		profileName: String,
		baseFraction: Double,
		sdkBridge: SDKBridge,
		cancellation: ImportCancellationToken,
		emit: (ImportPhase, ImportCategory?, String?, Double, String) -> Void,
		submit: @escaping (UInt64, [Entry], @escaping (SDKImportBatchResult) -> Void) async -> ri_status
	) async -> CategoryTally {
		let size = max(1, chunkSize)
		var tally = CategoryTally()
		var offset = 0

		while offset < entries.count {
			if cancellation.isCancelled {
				tally.cancelled = true
				break
			}
			let end = min(offset + size, entries.count)
			let chunk = Array(entries[offset..<end])
			let reqID = allocateRequestID()

			let batchResult: SDKImportBatchResult = await withCheckedContinuation { continuation in
				var resumed = false
				let lock = NSLock()
				let completeOnce: (SDKImportBatchResult) -> Void = { result in
					lock.lock()
					guard !resumed else {
						lock.unlock()
						return
					}
					resumed = true
					lock.unlock()
					continuation.resume(returning: result)
				}

				let cancelHandlerID = cancellation.onCancel {
					sdkBridge.cancelPendingImport(requestID: reqID)
					completeOnce(SDKImportBatchResult(requestID: reqID, status: RI_CANCELLED))
				}

				Task { @MainActor in
					if cancellation.isCancelled {
						cancellation.removeHandler(cancelHandlerID)
						completeOnce(SDKImportBatchResult(requestID: reqID, status: RI_CANCELLED))
						return
					}
					let submitStatus = await submit(reqID, chunk) { result in
						cancellation.removeHandler(cancelHandlerID)
						completeOnce(result)
					}
					if submitStatus != RI_OK {
						cancellation.removeHandler(cancelHandlerID)
						completeOnce(SDKImportBatchResult(requestID: reqID, status: submitStatus, failedCount: chunk.count))
					}
				}
			}

			if batchResult.status == RI_OK {
				tally.imported += batchResult.importedCount
				tally.skipped += batchResult.skippedCount
				tally.failed += batchResult.failedCount
			} else if batchResult.status == RI_CANCELLED {
				tally.cancelled = true
				break
			} else {
				tally.failed += max(batchResult.failedCount, chunk.count)
				tally.errorMessage = "Couldn't import \(category.displayName)."
			}

			offset = end
			emit(
				.importingBrowserData,
				category,
				profileName,
				baseFraction,
				"Importing \(category.displayName) (\(offset)/\(entries.count))..."
			)
		}

		return tally
	}

	private struct AutofillDispatchResult {
		var tally = CategoryTally()
		var importedAddresses = 0
		var importedCards = 0
	}

	private func dispatchAutofill(
		addresses: [ImportedAutofillAddress],
		cards: [ImportedAutofillCard],
		chunkSize: Int,
		profileHandle: ri_handle,
		profileName: String,
		baseFraction: Double,
		sdkBridge: SDKBridge,
		cancellation: ImportCancellationToken,
		emit: (ImportPhase, ImportCategory?, String?, Double, String) -> Void
	) async -> AutofillDispatchResult {
		var result = AutofillDispatchResult()

		if !addresses.isEmpty {
			let addrTally = await dispatchChunked(
				entries: addresses,
				chunkSize: chunkSize,
				category: .autofill,
				profileName: profileName,
				baseFraction: baseFraction,
				sdkBridge: sdkBridge,
				cancellation: cancellation,
				emit: emit
			) { reqID, chunk, done in
				await self.runOnMain {
					sdkBridge.importAutofill(
						profile: profileHandle,
						requestID: reqID,
						addresses: chunk,
						cards: [],
						completion: done
					)
				}
			}
			result.importedAddresses += addrTally.imported
			result.tally.imported += addrTally.imported
			result.tally.skipped += addrTally.skipped
			result.tally.failed += addrTally.failed
			if addrTally.cancelled {
				result.tally.cancelled = true
				return result
			}
			if let err = addrTally.errorMessage {
				result.tally.errorMessage = err
			}
		}

		if !cards.isEmpty && !cancellation.isCancelled {
			let cardTally = await dispatchChunked(
				entries: cards,
				chunkSize: chunkSize,
				category: .autofill,
				profileName: profileName,
				baseFraction: baseFraction,
				sdkBridge: sdkBridge,
				cancellation: cancellation,
				emit: emit
			) { reqID, chunk, done in
				await self.runOnMain {
					sdkBridge.importAutofill(
						profile: profileHandle,
						requestID: reqID,
						addresses: [],
						cards: chunk,
						completion: done
					)
				}
			}
			result.importedCards += cardTally.imported
			result.tally.imported += cardTally.imported
			result.tally.skipped += cardTally.skipped
			result.tally.failed += cardTally.failed
			if cardTally.cancelled {
				result.tally.cancelled = true
			}
			if let err = cardTally.errorMessage {
				result.tally.errorMessage = err
			}
		}

		return result
	}

	private func mergeCategoryStatus(
		_ category: ImportCategory,
		result: CategoryTally,
		into statuses: inout [ImportCategory: ImportCategoryStatus],
		totalImported: inout Int,
		totalSkipped: inout Int,
		totalFailed: inout Int
	) {
		totalImported += result.imported
		totalSkipped += result.skipped
		totalFailed += result.failed

		if result.cancelled {
			statuses[category] = .cancelled
			return
		}
		guard let existing = statuses[category] else {
			if let err = result.errorMessage, result.imported == 0 {
				statuses[category] = .failed(err)
			} else {
				statuses[category] = .completed(
					imported: result.imported,
					skipped: result.skipped,
					failed: result.failed
				)
			}
			return
		}
		switch existing {
		case .failed, .keychainDenied, .blocked, .cancelled:
			// Preserve an earlier profile's failure, denial, block, or cancellation status.
			return
		case let .completed(imp, skip, fail):
			statuses[category] = .completed(
				imported: imp + result.imported,
				skipped: skip + result.skipped,
				failed: fail + result.failed
			)
		case .pending, .inProgress, .skipped:
			if let err = result.errorMessage, result.imported == 0 {
				statuses[category] = .failed(err)
			} else {
				statuses[category] = .completed(
					imported: result.imported,
					skipped: result.skipped,
					failed: result.failed
				)
			}
		}
	}

	// MARK: - Parser Dispatch & Helpers

	private static func makeResolver(
		existingProfiles: [ProfileRecord],
		existingItems: [SidebarItemRecord]
	) -> ProfileImportResolver {
		let existingKeys = Set(existingProfiles.map(\.engineKey))
		var baseFavoriteOrders: [UUID: Int] = [:]
		for profile in existingProfiles {
			let maxOrder = existingItems
				.filter { $0.profileID == profile.id && $0.section == .favorite && $0.parentFolderID == nil }
				.map(\.sortOrder)
				.max() ?? -1
			baseFavoriteOrders[profile.id] = maxOrder + 1
		}
		return ProfileImportResolver(
			existingProfileKeys: existingKeys,
			existingProfiles: existingProfiles,
			baseFavoriteSortOrderByProfileID: baseFavoriteOrders
		)
	}

	private static func parseBundleSync(
		request: ImportRequest,
		profiles: [DiscoveredBrowserProfile],
		categories: Set<ImportCategory>,
		resolver: ProfileImportResolver,
		baseSortOrder: Int,
		keyCache: ChromiumKeyCache?,
		allowKeychain: Bool,
		cancellation: ImportCancellationToken?
	) throws -> ImportBundle {
		switch request.browser.kind {
		case .arc:
			return try ArcImporter.buildBundle(
				from: request.browser.rootURL,
				profiles: profiles,
				selectedCategories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				keyCache: keyCache,
				allowKeychain: allowKeychain,
				cancellation: cancellation
			)
		case .chrome, .chromeBeta, .chromeCanary, .chromium, .brave, .edge, .vivaldi:
			return try ChromeImporter.buildBundle(
				browser: request.browser.kind,
				profiles: profiles,
				selectedCategories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				keyCache: keyCache,
				allowKeychain: allowKeychain,
				cancellation: cancellation
			)
		case .safari:
			return try SafariImporter.buildDirectBundle(
				from: request.browser.rootURL,
				profiles: profiles,
				selectedCategories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				mapBookmarksBarToPinned: request.mapSafariBookmarksBarToPinned,
				cancellation: cancellation
			)
		case .safariExport:
			return try SafariImporter.buildExportZipBundle(
				from: request.browser.rootURL,
				selectedCategories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				mapBookmarksBarToPinned: request.mapSafariBookmarksBarToPinned,
				cancellation: cancellation
			)
		case .firefox:
			return try FirefoxImporter.buildBundle(
				from: profiles,
				selectedCategories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				cancellation: cancellation
			)
		case .htmlBookmarks:
			let targetProfile = resolver.resolve(
				sourceKey: "html:\(request.browser.rootURL.lastPathComponent)",
				preferredEngineKey: "default",
				displayName: "Default"
			)
			var bundle = try HTMLBookmarksImporter.buildBundle(
				from: request.browser.rootURL,
				targetProfile: targetProfile,
				spaceName: request.browser.rootURL.deletingPathExtension().lastPathComponent,
				baseSortOrder: baseSortOrder,
				selectedCategories: categories
			)
			bundle.profiles = resolver.filterCreatedProfiles(
				referencedBy: bundle.spaces,
				items: bundle.items,
				archives: bundle.archives,
				profilePayloads: bundle.profilePayloads
			)
			return bundle
		case .custom:
			let detected = BrowserDiscovery.discoverCustomSource(at: request.browser.rootURL)
			guard detected.kind != .custom else {
				throw WorkspaceImporterError.unsupportedFormat("Could not identify browser format at \(request.browser.rootURL.path).")
			}
			let remappedRequest = ImportRequest(
				browser: detected,
				selectedProfileIDs: Set(detected.profiles.map(\.id)),
				selectedCategories: categories,
				mode: request.mode,
				targetProfileID: request.targetProfileID,
				mapSafariBookmarksBarToPinned: request.mapSafariBookmarksBarToPinned,
				activateImportedSpace: request.activateImportedSpace
			)
			return try parseBundleSync(
				request: remappedRequest,
				profiles: detected.profiles,
				categories: categories,
				resolver: resolver,
				baseSortOrder: baseSortOrder,
				keyCache: keyCache,
				allowKeychain: allowKeychain,
				cancellation: cancellation
			)
		}
	}

	private static func countsFromBundle(_ bundle: ImportBundle) -> ImportCategoryCounts {
		ImportCategoryCounts(
			profiles: bundle.profiles.count,
			spaces: bundle.spaces.count,
			favorites: bundle.items.filter { $0.section == .favorite && $0.kind == .tab }.count,
			pinnedTabs: bundle.items.filter { $0.section == .pinned && $0.kind == .tab }.count,
			folders: bundle.items.filter { $0.kind == .folder }.count,
			todayTabs: bundle.items.filter { $0.section == .today && $0.kind == .tab }.count,
			splitGroups: bundle.splitGroups.count,
			archivedTabs: bundle.archives.count
		)
	}
}
