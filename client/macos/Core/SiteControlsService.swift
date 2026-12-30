import AppKit
import Foundation

struct SitePermissionsCacheKey: Equatable {
	let profileID: UUID
	let origin: String
}

/// Outcome of handling an async `RI_SITE_DATA_CLEARED` event so the window layer
/// can reload affected tabs or show confirmation toasts without coupling UI into Core.
enum SiteDataClearedOutcome: Equatable {
	case none
	case finalizeAllDataCleared(profileID: UUID, normalizedOrigin: String)
	case reloadTab(itemID: UUID, ignoreCache: Bool, toastMessage: String?)
	case showToast(String)
}

/// Process-scoped service owning Site Controls, Site Permissions caching, Site Data/Cache/Cookies
/// clearing, Zoom step logic, Picture-in-Picture coordination, Developer Mode / Page Capture
/// state, and default Search Engine synchronization.
final class SiteControlsService {
	static let zoomSteps: [Double] = [
		0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1.0,
		1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0
	]

	static let managedPermissionTypes: [ri_permission_type] = [
		RI_PERMISSION_GEOLOCATION,
		RI_PERMISSION_NOTIFICATIONS,
		RI_PERMISSION_AUDIO_CAPTURE,
		RI_PERMISSION_VIDEO_CAPTURE,
		RI_PERMISSION_CLIPBOARD_READ_WRITE,
		RI_PERMISSION_AUTOMATIC_DOWNLOADS,
		RI_PERMISSION_MIDI_SYSEX,
		RI_PERMISSION_WINDOW_MANAGEMENT,
		RI_PERMISSION_IDLE_DETECTION,
		RI_PERMISSION_LOCAL_FONTS,
		RI_PERMISSION_KEYBOARD_LOCK,
		RI_PERMISSION_POINTER_LOCK,
		RI_PERMISSION_LOCAL_NETWORK,
		RI_PERMISSION_LOOPBACK_NETWORK,
		RI_PERMISSION_SENSORS,
		RI_PERMISSION_STORAGE_ACCESS
	]

	let engineGateway: EngineGateway
	let state: WorkspaceSessionState
	let tabLifecycleService: TabLifecycleService
	let preferences: BrowserPreferences
	let clipboard: ClipboardClient
	let now: () -> Date
	let developerModeCaptureController: DeveloperModeAndCaptureController

	var cachedSitePermissionsKey: SitePermissionsCacheKey?
	var cachedSitePermissions: [SitePermissionRecord] = []
	var activeUserCaptureRequestIDs: Set<UInt64> = []
	var lastSyncedSearchEngineByProfileID: [UUID: BrowserPreferences.SearchEngineSyncSpec] = [:]
	var inFlightSearchEngineSyncByProfileID: [UUID: (requestID: UInt64, spec: BrowserPreferences.SearchEngineSyncSpec)] = [:]
	var nextSearchEngineSyncRequestID: UInt64 = UInt64(1) << 63

	var onReportStatus: ((ri_status, String) -> Void)?

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	var hasSitePermissionsAPI: Bool {
		engineGateway.hasAPIField(\.profile_set_site_permission)
			&& api.pointee.profile_get_site_permission != nil
			&& api.pointee.profile_set_site_permission != nil
	}

	var hasSiteDataClearingAPI: Bool {
		engineGateway.hasAPIField(\.profile_clear_site_data)
			&& api.pointee.profile_clear_site_data != nil
	}

	var hasGranularSiteClearingAPI: Bool {
		engineGateway.hasAPIField(\.profile_clear_site_cache)
			&& engineGateway.hasAPIField(\.profile_clear_site_cookies)
			&& api.pointee.profile_clear_site_cache != nil
			&& api.pointee.profile_clear_site_cookies != nil
	}

	init(
		engineGateway: EngineGateway,
		state: WorkspaceSessionState,
		tabLifecycleService: TabLifecycleService,
		preferences: BrowserPreferences,
		clipboard: ClipboardClient = DefaultClipboard.make(),
		now: @escaping () -> Date = Date.init
	) {
		self.engineGateway = engineGateway
		self.state = state
		self.tabLifecycleService = tabLifecycleService
		self.preferences = preferences
		self.clipboard = clipboard
		self.now = now
		self.developerModeCaptureController = DeveloperModeAndCaptureController(clipboard: clipboard)
	}

	private func report(_ status: ri_status, operation: String) {
		if let onReportStatus {
			onReportStatus(status, operation)
		} else if status != RI_OK {
			NSLog("RiArc: %@ failed (%d)", operation, status.rawValue)
		}
	}

	// MARK: - Zoom & Picture-in-Picture

	func currentZoomFactor(for itemID: UUID) -> Double {
		if let handle = state.tabRuntime.handle(forItemID: itemID), let getZoom = api.pointee.tab_get_zoom {
			var queried = 0.0
			if getZoom(handle, &queried) == RI_OK, queried.isFinite, queried > 0 {
				return queried
			}
		}
		return state.tabRuntime.runtime(forItemID: itemID)?.zoomFactor ?? 1.0
	}

	func nextZoomInFactor(from current: Double) -> Double {
		let epsilon = 0.001
		return Self.zoomSteps.first(where: { $0 > current + epsilon }) ?? (Self.zoomSteps.last ?? 5.0)
	}

	func nextZoomOutFactor(from current: Double) -> Double {
		let epsilon = 0.001
		return Self.zoomSteps.last(where: { $0 < current - epsilon }) ?? (Self.zoomSteps.first ?? 0.25)
	}

	@discardableResult
	func setZoom(_ factor: Double, forItemID itemID: UUID) -> Bool {
		guard factor.isFinite, factor > 0,
		      let handle = state.tabRuntime.handle(forItemID: itemID) else { return false }
		let status = api.pointee.tab_set_zoom?(handle, factor) ?? RI_UNSUPPORTED
		report(status, operation: "set tab zoom")
		guard status == RI_OK else { return false }
		_ = tabLifecycleService.applyZoomChanged(itemID: itemID, factor: factor)
		return true
	}

	func handlePictureInPictureStateChanged(_ event: EngineEvent) -> Bool {
		guard let itemID = state.tabRuntime.itemID(forHandle: event.tab) else { return false }
		tabLifecycleService.applyPictureInPictureChanged(itemID: itemID, isPictureInPicture: event.booleanFlag != 0)
		return true
	}

	@discardableResult
	func exitPictureInPicture(forItemID itemID: UUID) -> ri_status {
		guard let handle = state.tabRuntime.handle(forItemID: itemID) else { return RI_INVALID_HANDLE }
		return sdkBridge.exitPictureInPicture(forTab: handle)
	}

	// MARK: - Site Permissions Cache & Queries

	func invalidateActiveSitePermissionsCache() {
		cachedSitePermissionsKey = nil
		cachedSitePermissions = []
	}

	func activeSitePermissionsForRefresh(isSiteControlsOpen: Bool) -> [SitePermissionRecord] {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.isProfileReady(profileID),
		      let locationURL = state.activeItem?.effectiveURL,
		      let activeOrigin = URLCleaner.normalizedOrigin(for: locationURL) else {
			return []
		}
		let key = SitePermissionsCacheKey(profileID: profileID, origin: activeOrigin)
		if cachedSitePermissionsKey == key {
			return cachedSitePermissions
		}
		guard isSiteControlsOpen else { return [] }
		return activeSitePermissionsForCurrentTab()
	}

	func activeSitePermissionsForCurrentTab() -> [SitePermissionRecord] {
		guard hasSitePermissionsAPI,
		      let queryPermission = api.pointee.profile_get_site_permission,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let locationURL = state.activeItem?.effectiveURL,
		      let activeOrigin = URLCleaner.normalizedOrigin(for: locationURL) else {
			invalidateActiveSitePermissionsCache()
			return []
		}
		let key = SitePermissionsCacheKey(profileID: profileID, origin: activeOrigin)
		if cachedSitePermissionsKey == key {
			return cachedSitePermissions
		}
		let timestamp = now()
		var records: [SitePermissionRecord] = []
		activeOrigin.withCString { cOrigin in
			for permType in Self.managedPermissionTypes {
				var setting = RI_SITE_PERMISSION_ASK
				let status = queryPermission(profileHandle, cOrigin, permType, &setting)
				guard status == RI_OK else { continue }
				let rawDecision: Int32
				switch setting {
				case RI_SITE_PERMISSION_ALLOW:
					rawDecision = Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
				case RI_SITE_PERMISSION_BLOCK:
					rawDecision = Int32(RI_PERMISSION_DENY.rawValue)
				default:
					continue
				}
				records.append(
					SitePermissionRecord(
						profileID: profileID,
						origin: activeOrigin,
						permissionType: Int32(permType.rawValue),
						decision: rawDecision,
						updatedAt: timestamp
					)
				)
			}
		}
		cachedSitePermissionsKey = key
		cachedSitePermissions = records
		return records
	}

	@discardableResult
	func setSitePermission(origin: String, permissionType: Int32, decision: Int32) -> Bool {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let permType = Self.managedPermissionTypes.first(where: { Int32($0.rawValue) == permissionType }) else {
			return false
		}
		let setting: ri_site_permission_setting
		if decision == Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue) {
			setting = RI_SITE_PERMISSION_ALLOW
		} else if decision == Int32(RI_PERMISSION_DENY.rawValue) {
			setting = RI_SITE_PERMISSION_BLOCK
		} else {
			setting = RI_SITE_PERMISSION_ASK
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_set_site_permission?(profileHandle, cOrigin, permType, setting) ?? RI_UNSUPPORTED
		}
		report(status, operation: "set site permission")
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		return true
	}

	@discardableResult
	func resetSitePermission(origin: String, permissionType: Int32) -> Bool {
		guard hasSitePermissionsAPI,
		      let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id,
		      let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin),
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID),
		      let permType = Self.managedPermissionTypes.first(where: { Int32($0.rawValue) == permissionType }) else {
			return false
		}
		let status = normalizedOrigin.withCString { cOrigin in
			api.pointee.profile_set_site_permission?(profileHandle, cOrigin, permType, RI_SITE_PERMISSION_ASK) ?? RI_UNSUPPORTED
		}
		report(status, operation: "reset site permission")
		invalidateActiveSitePermissionsCache()
		_ = activeSitePermissionsForCurrentTab()
		return true
	}

	// MARK: - Site Data, Cache & Cookies Clearing

	/// Evaluates an async `RI_SITE_DATA_CLEARED` event and returns the exact
	/// follow-up action (`finalizeAllDataCleared`, `reloadTab`, or `showToast`).
	func handleSiteDataCleared(_ event: EngineEvent) -> SiteDataClearedOutcome {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return .none }
		let rawOrigin = event.url ?? ""
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: rawOrigin) ?? rawOrigin
		let scope = event.booleanFlag
		let succeeded = (event.code == Int32(RI_OK.rawValue))

		let key = PendingSiteClearKey(origin: normalizedOrigin, scope: scope)
		var pendingReloadTabID: UUID?
		var wasPendingAllOrigin = false
		state.profileRuntime.mutateSession(profileID) { session in
			pendingReloadTabID = session.pendingSiteDataReloadsByOriginAndScope.removeValue(forKey: key)
			if scope == Int32(RI_SITE_DATA_SCOPE_ALL.rawValue) {
				wasPendingAllOrigin = session.pendingSiteDataOrigins.remove(normalizedOrigin) != nil
			}
		}

		guard succeeded else {
			if let pendingReloadTabID, scope == Int32(RI_SITE_DATA_SCOPE_CACHE.rawValue) {
				return .reloadTab(itemID: pendingReloadTabID, ignoreCache: true, toastMessage: nil)
			}
			return .none
		}
		if scope == Int32(RI_SITE_DATA_SCOPE_ALL.rawValue) || wasPendingAllOrigin {
			return .finalizeAllDataCleared(profileID: profileID, normalizedOrigin: normalizedOrigin)
		}
		if scope == Int32(RI_SITE_DATA_SCOPE_CACHE.rawValue) {
			if let pendingReloadTabID {
				return .reloadTab(itemID: pendingReloadTabID, ignoreCache: true, toastMessage: nil)
			}
			return .showToast("Cleared Site Cache")
		}
		if scope == Int32(RI_SITE_DATA_SCOPE_COOKIES.rawValue) {
			if let pendingReloadTabID {
				return .reloadTab(itemID: pendingReloadTabID, ignoreCache: false, toastMessage: "Cleared Site Cookies")
			}
			return .showToast("Cleared Site Cookies")
		}
		return .none
	}

	func resetZoomAndFaviconForClearedOrigin(profileID: UUID, normalizedOrigin: String) {
		for runtime in state.tabRuntime.allRuntimes where runtime.profileID == profileID {
			guard let item = state.item(for: runtime.itemID),
			      let itemURL = item.effectiveURL,
			      URLCleaner.normalizedOrigin(for: itemURL) == normalizedOrigin else {
				continue
			}
			let zoomStatus = api.pointee.tab_set_zoom?(runtime.handle, 1.0) ?? RI_UNSUPPORTED
			if zoomStatus == RI_OK {
				_ = tabLifecycleService.applyZoomChanged(itemID: runtime.itemID, factor: 1.0)
			}
			tabLifecycleService.applyFaviconUpdated(itemID: runtime.itemID, image: nil)
		}
	}

	// MARK: - Search Engine Synchronization

	func syncSearchEngineToProfile(profileID: UUID, profileHandle: ri_handle, isStopped: @escaping () -> Bool) {
		guard !isStopped(), profileHandle != 0 else { return }
		let spec = preferences.searchEngineSyncSpec(forProfileID: profileID)
		if let inFlight = inFlightSearchEngineSyncByProfileID[profileID] {
			if inFlight.spec == spec { return }
		} else if lastSyncedSearchEngineByProfileID[profileID] == spec {
			return
		}
		let requestID = nextSearchEngineSyncRequestID
		nextSearchEngineSyncRequestID &+= 1
		if nextSearchEngineSyncRequestID < (UInt64(1) << 63) {
			nextSearchEngineSyncRequestID = UInt64(1) << 63
		}
		let entry = ImportedSearchEngineEntry(
			shortName: spec.name,
			keyword: spec.keyword,
			searchURL: spec.searchURL,
			suggestURL: nil,
			faviconURL: nil,
			setAsDefault: true
		)
		inFlightSearchEngineSyncByProfileID[profileID] = (requestID: requestID, spec: spec)
		let status = sdkBridge.importSearchEngines(
			profile: profileHandle,
			requestID: requestID,
			entries: [entry],
			kind: .searchEngineSync
		) { [weak self] result in
			guard let self, !isStopped() else { return }
			guard self.state.profileRuntime.handle(forProfileID: profileID) == profileHandle else { return }
			guard self.inFlightSearchEngineSyncByProfileID[profileID]?.requestID == requestID else { return }
			self.inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)
			if result.status == RI_OK {
				self.lastSyncedSearchEngineByProfileID[profileID] = spec
			} else if result.status != RI_UNSUPPORTED && result.status != RI_CANCELLED {
				self.report(result.status, operation: "sync default search engine")
			}
		}
		if status != RI_OK {
			if inFlightSearchEngineSyncByProfileID[profileID]?.requestID == requestID {
				inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)
			}
			if status != RI_UNSUPPORTED {
				report(status, operation: "sync default search engine")
			}
		}
	}

	func removeProfileSyncState(_ profileID: UUID) {
		lastSyncedSearchEngineByProfileID.removeValue(forKey: profileID)
		inFlightSearchEngineSyncByProfileID.removeValue(forKey: profileID)
	}

	func shutdown() {
		activeUserCaptureRequestIDs.removeAll()
		developerModeCaptureController.cleanupStagedCaptures()
		developerModeCaptureController.reset()
		invalidateActiveSitePermissionsCache()
		lastSyncedSearchEngineByProfileID.removeAll()
		inFlightSearchEngineSyncByProfileID.removeAll()
	}
}
