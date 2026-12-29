import AppKit
import Foundation

/// Result produced when ingesting a `RI_FAVICON_CHANGED` event for a live tab.
struct FaviconIngestionOutcome {
	let image: NSImage?
	let omnibarUpdates: [(canonicalURL: String, image: NSImage)]
}

/// Process-scoped service coordinating per-profile `FaviconStore` lifecycle,
/// cold-boot synchronous frame-1 disk & Chromium `Favicons` DB preloading
/// (`Impl BLOCKER-9`), dormant tab hydration, and live favicon ingestion.
final class FaviconService {
	let engineGateway: EngineGateway
	let store: WorkspaceStore
	let state: WorkspaceSessionState
	let decodeWorker: FaviconDecodeWorker
	let faviconStoreFactory: (UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore
	let hasCustomFaviconStoreFactory: Bool

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }

	init(
		engineGateway: EngineGateway,
		store: WorkspaceStore,
		state: WorkspaceSessionState,
		decodeWorker: FaviconDecodeWorker = FaviconDecodeWorker(),
		faviconStoreFactory: ((UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore)? = nil
	) {
		self.engineGateway = engineGateway
		self.store = store
		self.state = state
		self.decodeWorker = decodeWorker
		self.hasCustomFaviconStoreFactory = (faviconStoreFactory != nil)
		self.faviconStoreFactory = faviconStoreFactory ?? { FaviconStore(api: $0, profile: $1) }
	}

	// MARK: - Directory Resolution & Per-Profile Store Management

	func faviconCacheDirectories(forProfileID profileID: UUID) -> (diskCache: URL?, chromiumProfile: URL?) {
		let dbPath = store.databaseURL.path
		guard !dbPath.isEmpty, dbPath != "/",
		      let profile = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			return (nil, nil)
		}
		let userDataDir = store.databaseURL.deletingLastPathComponent()
		let diskCache = userDataDir
			.appendingPathComponent("FaviconCache", isDirectory: true)
			.appendingPathComponent(profile.engineKey, isDirectory: true)
		let chromiumProfile = userDataDir
			.appendingPathComponent("Riarc-\(profile.engineKey)", isDirectory: true)
		return (diskCache, chromiumProfile)
	}

	@discardableResult
	func ensureFaviconStore(forProfileID profileID: UUID, profileHandle: ri_handle = 0) -> FaviconStore {
		if let existing = state.profileRuntime.faviconStore(forProfileID: profileID) {
			if profileHandle != 0 {
				existing.attachProfile(profileHandle)
				existing.open()
			}
			return existing
		}
		let favStore: FaviconStore
		if hasCustomFaviconStoreFactory {
			favStore = faviconStoreFactory(api, profileHandle)
		} else {
			let dirs = faviconCacheDirectories(forProfileID: profileID)
			favStore = FaviconStore(
				api: api,
				profile: profileHandle,
				diskCacheDirectory: dirs.diskCache,
				chromiumProfileDirectory: dirs.chromiumProfile
			)
		}
		if profileHandle != 0 {
			favStore.open()
		}
		state.profileRuntime.mutateSession(profileID) { $0.faviconStore = favStore }
		return favStore
	}

	func faviconStore(forProfileID profileID: UUID) -> FaviconStore? {
		state.profileRuntime.faviconStore(forProfileID: profileID)
	}

	// MARK: - Synchronous Frame-1 Cold-Boot Preload (Impl BLOCKER-9)

	/// Synchronously hydrates startup favicons on frame 1 from RiArc's local
	/// `FaviconCache/<engineKey>/favicons.sqlite` AND cold-boot Chromium
	/// `Riarc-<engineKey>/Favicons` DB before `RI_PROFILE_READY`.
	@discardableResult
	func preloadSynchronously(forProfileIDs profileIDs: [UUID]) -> Int {
		var totalHydrated = 0
		for profileID in profileIDs {
			let urls = startupFaviconURLs(for: profileID)
			guard !urls.isEmpty else { continue }
			let favStore = ensureFaviconStore(forProfileID: profileID)
			totalHydrated += favStore.preloadSynchronously(forPageURLs: urls)
		}
		return totalHydrated
	}

	/// Convenience alias matching the architecture spec method name.
	@discardableResult
	func preloadSynchronously(forVisibleURLs urls: [String], profileID: UUID) -> Int {
		guard !urls.isEmpty else { return 0 }
		let favStore = ensureFaviconStore(forProfileID: profileID)
		return favStore.preloadSynchronously(forPageURLs: urls)
	}

	func startupFaviconURLs(for profileID: UUID) -> [String] {
		var urls: [String] = []
		urls.reserveCapacity(64)
		for item in state.snapshot.items where item.profileID == profileID && item.kind == .tab {
			let displayURL = state.effectiveDisplayURL(for: item)
			if !displayURL.isEmpty, displayURL != "about:blank" {
				urls.append(displayURL)
			}
			if let anchorURL = item.anchorURL,
			   !anchorURL.isEmpty,
			   anchorURL != "about:blank",
			   anchorURL != displayURL {
				urls.append(anchorURL)
			}
		}
		return urls
	}

	// MARK: - Synchronous Live Event Ingestion & Dormant Hydration

	/// Processes a `RI_FAVICON_CHANGED` event using synchronous `FaviconStore.ingest(_:pageURL:iconURL:)`
	/// (`Impl BLOCKER-9`), updating `TabLifecycleService` and returning omnibar cache updates.
	func handleFaviconChangedEvent(
		_ event: EngineEvent,
		itemID: UUID,
		currentItem: SidebarItemRecord,
		tabLifecycleService: TabLifecycleService
	) -> FaviconIngestionOutcome? {
		guard event.hasFaviconFields else { return nil }
		let runtime = state.tabRuntime.runtime(forItemID: itemID)
		let pageURL = event.trimmedFaviconPageURL
			?? runtime?.committedURL
			?? currentItem.effectiveURL
			?? ""
		let iconURL = event.url
		let favStore = state.profileRuntime.faviconStore(forProfileID: currentItem.profileID)

		if let data = event.faviconPNG, !data.isEmpty {
			let image = favStore?.ingest(data, pageURL: pageURL, iconURL: iconURL) ?? NSImage(data: data)
			tabLifecycleService.applyFaviconUpdated(itemID: itemID, image: image)

			var omnibarUpdates: [(String, NSImage)] = []
			let isActiveProfile = (currentItem.profileID == state.activeSpace?.profileID)
			if let anchorURL = currentItem.anchorURL,
			   !anchorURL.isEmpty,
			   anchorURL != pageURL,
			   let anchorOrigin = FaviconStore.originKey(for: anchorURL),
			   anchorOrigin == FaviconStore.originKey(for: pageURL) {
				favStore?.associate(pageURL: anchorURL, withIconFrom: pageURL)
				if let image, isActiveProfile, let anchorKey = FaviconStore.canonicalURL(anchorURL) {
					omnibarUpdates.append((anchorKey, image))
				}
			}
			if let image, isActiveProfile, let key = FaviconStore.canonicalURL(pageURL) {
				omnibarUpdates.append((key, image))
			}
			return FaviconIngestionOutcome(image: image, omnibarUpdates: omnibarUpdates)
		}

		// Empty RI_FAVICON_CHANGED is emitted on DidStartNavigation; clear only
		// the live tab's slot without evicting the URL from FaviconStore.
		tabLifecycleService.applyFaviconUpdated(itemID: itemID, image: nil)
		return FaviconIngestionOutcome(image: nil, omnibarUpdates: [])
	}

	// MARK: - Off-Main Async Decode & Post-Boot Chromium Hydration (Impl BLOCKER-9)

	/// Offloads `RI_FAVICON_CHANGED` `CGImageSource` decoding and PNG normalization
	/// to `FaviconDecodeWorker`, then commits the decoded `NSImage` on `@MainActor`.
	@discardableResult
	func ingestFaviconChangedAsync(
		_ event: EngineEvent,
		itemID: UUID,
		currentItem: SidebarItemRecord,
		tabLifecycleService: TabLifecycleService,
		completion: @escaping @MainActor (FaviconIngestionOutcome?) -> Void
	) -> Task<Void, Never> {
		guard event.hasFaviconFields else {
			return Task { @MainActor in completion(nil) }
		}
		let runtime = state.tabRuntime.runtime(forItemID: itemID)
		let expectedRevision = runtime?.faviconRevision
		let pageURL = event.trimmedFaviconPageURL
			?? runtime?.committedURL
			?? currentItem.effectiveURL
			?? ""
		let iconURL = event.url

		guard let data = event.faviconPNG, !data.isEmpty else {
			tabLifecycleService.applyFaviconUpdated(itemID: itemID, image: nil)
			return Task { @MainActor in
				completion(FaviconIngestionOutcome(image: nil, omnibarUpdates: []))
			}
		}

		let worker = decodeWorker
		let profileID = currentItem.profileID
		let anchorURL = currentItem.anchorURL
		return Task { @MainActor [weak self] in
			let payload = await worker.decodeFavicon(data, reencodePNG: true)
			guard let self, let payload else {
				completion(nil)
				return
			}
			if let expectedRevision,
			   self.state.tabRuntime.runtime(forItemID: itemID)?.faviconRevision != expectedRevision {
				completion(nil)
				return
			}
			let image = payload.makeNSImage()
			let favStore = self.state.profileRuntime.faviconStore(forProfileID: profileID)
			favStore?.ingestDecoded(image, pngData: payload.normalizedPNGData, pageURL: pageURL, iconURL: iconURL)
			tabLifecycleService.applyFaviconUpdated(itemID: itemID, image: image)

			var omnibarUpdates: [(String, NSImage)] = []
			let isActiveProfile = (profileID == self.state.activeSpace?.profileID)
			if let anchorURL,
			   !anchorURL.isEmpty,
			   anchorURL != pageURL,
			   let anchorOrigin = FaviconStore.originKey(for: anchorURL),
			   anchorOrigin == FaviconStore.originKey(for: pageURL) {
				favStore?.associate(pageURL: anchorURL, withIconFrom: pageURL)
				if isActiveProfile, let anchorKey = FaviconStore.canonicalURL(anchorURL) {
					omnibarUpdates.append((anchorKey, image))
				}
			}
			if isActiveProfile, let key = FaviconStore.canonicalURL(pageURL) {
				omnibarUpdates.append((key, image))
			}
			completion(FaviconIngestionOutcome(image: image, omnibarUpdates: omnibarUpdates))
		}
	}

	/// Post-boot off-main fallback read against Chromium's `Favicons` DB using
	/// `FaviconDecodeWorker`'s dedicated read-only SQLite connection.
	@discardableResult
	func hydratePostBootChromiumFaviconsAsync(
		forProfileID profileID: UUID,
		pageURLs rawURLs: [String],
		completion: (@MainActor (Int) -> Void)? = nil
	) -> Task<Int, Never> {
		let favStore = ensureFaviconStore(forProfileID: profileID)
		var missingPages: [String] = []
		var seenPages: Set<String> = []
		var missingOrigins: [String] = []
		var seenOrigins: Set<String> = []
		for raw in rawURLs {
			guard !raw.isEmpty, raw != "about:blank",
			      let pageKey = FaviconStore.canonicalURL(raw),
			      seenPages.insert(pageKey).inserted else { continue }
			if favStore.image(forPageURL: pageKey) == nil {
				missingPages.append(pageKey)
				if let origin = FaviconStore.originKey(for: pageKey),
				   seenOrigins.insert(origin).inserted {
					missingOrigins.append(origin)
				}
			}
		}
		let dirs = faviconCacheDirectories(forProfileID: profileID)
		guard !missingPages.isEmpty,
		      let chromiumDBURL = dirs.chromiumProfile?.appendingPathComponent("Favicons", isDirectory: false) else {
			return Task { @MainActor in
				completion?(0)
				return 0
			}
		}

		let worker = decodeWorker
		let targetPages = missingPages
		let targetOrigins = missingOrigins
		return Task { @MainActor [weak self] in
			let batch = await worker.readChromiumFaviconsPostBoot(
				from: chromiumDBURL,
				pageKeys: targetPages,
				originKeys: targetOrigins,
				useSnapshot: true
			)
			var decodedPages: [(pageKey: String, iconURL: String?, payload: DecodedFaviconPayload)] = []
			for entry in batch.pageEntries {
				guard let pageKey = entry.pageKey,
				      let payload = await worker.decodeFavicon(entry.pngData, reencodePNG: false) else { continue }
				decodedPages.append((pageKey, entry.iconURL, payload))
			}
			var decodedOrigins: [(originKey: String, iconURL: String?, payload: DecodedFaviconPayload)] = []
			for entry in batch.originEntries {
				guard let originKey = entry.originKey,
				      let payload = await worker.decodeFavicon(entry.pngData, reencodePNG: false) else { continue }
				decodedOrigins.append((originKey, entry.iconURL, payload))
			}
			guard let self, let store = self.state.profileRuntime.faviconStore(forProfileID: profileID) else {
				completion?(0)
				return 0
			}
			for item in decodedPages {
				store.ingestDecoded(
					item.payload.makeNSImage(),
					pngData: item.payload.normalizedPNGData,
					pageURL: item.pageKey,
					iconURL: item.iconURL
				)
			}
			for item in decodedOrigins {
				store.ingestDecodedOriginFallback(
					item.payload.makeNSImage(),
					pngData: item.payload.normalizedPNGData,
					originKey: item.originKey,
					iconURL: item.iconURL
				)
			}
			let hydratedCount = targetPages.filter {
				store.image(forPageURL: $0, allowOriginFallback: true) != nil
			}.count
			completion?(hydratedCount)
			return hydratedCount
		}
	}

	func requestCachedFavicon(
		for itemID: UUID,
		profileID: UUID,
		url: String,
		onHydrated: @escaping () -> Void
	) {
		guard !url.isEmpty, url != "about:blank",
		      let favicons = state.profileRuntime.faviconStore(forProfileID: profileID),
		      let key = FaviconStore.canonicalURL(url) else { return }
		if favicons.image(forPageURL: key) != nil { return }
		let revision = state.tabRuntime.runtime(forItemID: itemID)?.faviconRevision
		favicons.requestImage(forPageURL: key, allowOriginFallback: true) { [weak self] image in
			guard let self, image != nil,
			      self.state.tabRuntime.runtime(forItemID: itemID)?.faviconRevision == revision,
			      let current = self.state.item(for: itemID),
			      current.profileID == profileID,
			      FaviconStore.canonicalURL(self.state.effectiveDisplayURL(for: current)) == key else { return }
			onHydrated()
		}
	}

	func hydrateDormantFavicons(for profileID: UUID, onHydrated: @escaping () -> Void) {
		guard let favStore = state.profileRuntime.faviconStore(forProfileID: profileID) else { return }
		let candidates = state.snapshot.items.filter {
			$0.profileID == profileID && $0.kind == .tab
		}
		var updatedSync = false
		var isBatching = true
		var requestedKeys = Set<String>()
		for item in candidates {
			guard let pageURL = item.effectiveURL,
			      !pageURL.isEmpty,
			      pageURL != "about:blank",
			      let key = FaviconStore.canonicalURL(pageURL),
			      requestedKeys.insert(key).inserted else { continue }
			if favStore.image(forPageURL: key) != nil { continue }
			favStore.requestImage(forPageURL: key, allowOriginFallback: true) { image in
				guard image != nil else { return }
				if isBatching {
					updatedSync = true
				} else {
					onHydrated()
				}
			}
		}
		isBatching = false
		if updatedSync {
			onHydrated()
		}
	}

	func cachedFavicon(for url: String, profileID: UUID) -> NSImage? {
		state.profileRuntime.faviconStore(forProfileID: profileID)?.image(forPageURL: url, allowOriginFallback: true)
	}

	func requestFavicon(for url: String, profileID: UUID, completion: @escaping (NSImage?) -> Void) {
		guard let favStore = state.profileRuntime.faviconStore(forProfileID: profileID) else {
			completion(nil)
			return
		}
		favStore.requestImage(forPageURL: url, allowOriginFallback: true, completion: completion)
	}

	func clearOrigin(_ normalizedOrigin: String, profileID: UUID) {
		state.profileRuntime.faviconStore(forProfileID: profileID)?.clearOrigin(normalizedOrigin)
	}

	func clearAllCachedAssociations(profileID: UUID) {
		state.profileRuntime.faviconStore(forProfileID: profileID)?.clearAllCachedAssociations()
	}

	func closeStore(forProfileID profileID: UUID) {
		state.profileRuntime.faviconStore(forProfileID: profileID)?.close()
		state.profileRuntime.mutateSession(profileID) { $0.faviconStore = nil }
	}
}
