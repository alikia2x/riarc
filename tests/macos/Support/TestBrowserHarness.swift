import AppKit
import Foundation

/// Lightweight, self-contained multi-window test harness composing `TestSDKHost`,
/// in-memory `WorkspaceStore`, `AppCore`, `WindowManager`, and multiple `WindowSession`s.
///
/// Designed for deterministic, fast tests of multi-window routing, `adoptTab`,
/// Same-Space Split Group adoption, warm pool isolation, and profile-close cleanup
/// without touching `UserDefaults.standard` or `NSPasteboard.general`.
final class TestBrowserHarness {
	let host: TestSDKHost
	let store: WorkspaceStore
	let preferences: BrowserPreferences
	let clipboard: IsolatedTestClipboard
	let appCore: AppCore
	let windowManager: WindowManager

	private var currentDate: Date
	private(set) var isShutdown = false

	var state: WorkspaceSessionState { appCore.state }
	var eventWindowRouter: EventWindowRouter { appCore.eventWindowRouter }
	var windowTabPartitioner: WindowTabPartitioner { appCore.windowTabPartitioner }

	private init(
		host: TestSDKHost,
		api: UnsafePointer<ri_api_v2>,
		store: WorkspaceStore,
		preferences: BrowserPreferences,
		clipboard: IsolatedTestClipboard,
		startDate: Date
	) throws {
		self.host = host
		self.store = store
		self.preferences = preferences
		self.clipboard = clipboard
		self.currentDate = startDate

		var nowRef: (() -> Date)!
		let core = AppCore(
			api: api,
			store: store,
			preferences: preferences,
			clipboard: clipboard,
			showWindow: false,
			now: { nowRef() }
		)
		self.appCore = core
		self.windowManager = WindowManager(appCore: core)
		nowRef = { [weak self] in self?.currentDate ?? startDate }

		try core.workspaceController.loadInitialWorkspace()
		_ = core.installEventHandler { [weak self] event in
			self?.handleDefaultEngineEvent(event)
		}
	}

	/// Runs `body` inside a scoped `TestSDKHost.withAPI` with an initialized
	/// `TestBrowserHarness`, guaranteeing full teardown on exit.
	@discardableResult
	static func run<R>(
		capabilities: UInt64 = TestSDKHost.defaultCapabilities
			| EngineCapabilities.extensions
			| EngineCapabilities.httpAuth
			| EngineCapabilities.jsDialogs
			| EngineCapabilities.devToolsHosting,
		startDate: Date = Date(timeIntervalSince1970: 1_700_000_000),
		_ body: (TestBrowserHarness) throws -> R
	) throws -> R {
		let host = TestSDKHost(capabilities: capabilities)
		let suiteName = "riarc.test.harness.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let preferences = BrowserPreferences(userDefaults: defaults)
		let clipboard = IsolatedTestClipboard()
		let store = try WorkspaceStore.inMemory()
		try store.bootstrapIfNeeded()

		return try host.withAPI { api in
			let harness = try TestBrowserHarness(
				host: host,
				api: api,
				store: store,
				preferences: preferences,
				clipboard: clipboard,
				startDate: startDate
			)
			defer { harness.shutdown() }
			return try body(harness)
		}
	}

	func advanceClock(by seconds: TimeInterval) {
		currentDate = currentDate.addingTimeInterval(seconds)
	}

	// MARK: - Profiles, Spaces, Tabs & Split Groups

	@discardableResult
	func openProfileAndMarkReady(_ profileID: UUID) -> ri_handle {
		if let existing = state.profileRuntime.handle(forProfileID: profileID) {
			if !state.isProfileReady(profileID) {
				state.profileRuntime.markReady(profileID: profileID)
			}
			return existing
		}
		guard let profile = state.profile(for: profileID) else {
			preconditionFailure("Unknown profileID \(profileID)")
		}
		var handle: ri_handle = 0
		let status = profile.engineKey.withCString { appCore.api.pointee.profile_open?($0, &handle) ?? RI_FAILED }
		precondition(status == RI_OK && handle != 0, "profile_open failed with status \(status.rawValue)")
		state.profileRuntime.registerOpening(profileID: profileID, handle: handle)
		state.profileRuntime.markReady(profileID: profileID)
		return handle
	}

	@discardableResult
	func createProfile(name: String, engineKey: String? = nil, openAndReady: Bool = true) throws -> (profile: ProfileRecord, space: SpaceRecord, handle: ri_handle?) {
		let key = engineKey ?? "test-\(UUID().uuidString.prefix(8))"
		let profile = ProfileRecord(
			engineKey: key,
			name: name,
			sortOrder: state.snapshot.profiles.count,
			createdAt: currentDate
		)
		try store.createProfile(profile)
		let space = SpaceRecord(
			profileID: profile.id,
			name: "\(name) Space",
			iconName: "sparkles",
			sortOrder: state.snapshot.spaces.count,
			createdAt: currentDate
		)
		try store.createSpace(space)
		try appCore.workspaceController.reloadSnapshot()
		let handle = openAndReady ? openProfileAndMarkReady(profile.id) : nil
		return (profile, space, handle)
	}

	@discardableResult
	func createSpace(in profileID: UUID, name: String) throws -> SpaceRecord {
		let space = SpaceRecord(
			profileID: profileID,
			name: name,
			iconName: "star",
			sortOrder: state.snapshot.spaces.count,
			createdAt: currentDate
		)
		try store.createSpace(space)
		try appCore.workspaceController.reloadSnapshot()
		return space
	}

	@discardableResult
	func createTab(
		in spaceID: UUID,
		title: String = "Tab",
		url: String = "https://example.com/",
		section: SidebarSection = .today,
		instantiateLiveHandle: Bool = true
	) throws -> (item: SidebarItemRecord, handle: ri_handle?) {
		guard let space = state.space(for: spaceID) else {
			preconditionFailure("Unknown spaceID \(spaceID)")
		}
		let existingCount = state.containerSiblings(
			profileID: space.profileID,
			section: section,
			spaceID: section == .favorite ? nil : space.id,
			parentFolderID: nil
		).count
		let item = SidebarItemRecord(
			profileID: space.profileID,
			spaceID: section == .favorite ? nil : space.id,
			parentFolderID: nil,
			section: section,
			kind: .tab,
			title: title,
			anchorURL: section == .today ? nil : url,
			currentURL: url,
			sortOrder: existingCount,
			createdAt: currentDate,
			lastActiveAt: currentDate
		)
		try store.insertItem(item)
		try appCore.workspaceController.reloadSnapshot()

		var liveHandle: ri_handle?
		if instantiateLiveHandle {
			let profileHandle = openProfileAndMarkReady(space.profileID)
			var handle: ri_handle = 0
			let status = url.withCString { appCore.api.pointee.tab_create?(profileHandle, $0, &handle) ?? RI_FAILED }
			precondition(status == RI_OK && handle != 0, "tab_create failed")
			var runtime = LiveTabRuntimeState(itemID: item.id, profileID: space.profileID, handle: handle)
			runtime.provisionalURL = url
			runtime.committedURL = url
			appCore.tabLifecycleService.registerLiveTab(runtime)
			liveHandle = handle
		}
		return (item, liveHandle)
	}

	@discardableResult
	func createSplitGroup(
		memberItemIDs: [UUID],
		orientation: SplitOrientation = .horizontal
	) throws -> SplitGroupRecord {
		let group = try store.createSplitGroup(itemIDs: memberItemIDs, orientation: orientation)
		try appCore.workspaceController.reloadSnapshot()
		return group
	}

	// MARK: - Window Helpers

	@discardableResult
	func openWindow(
		spaceID: UUID? = nil,
		makeActive: Bool = true,
		activateHost: Bool = true
	) -> WindowSession {
		let resolvedSpaceID = spaceID ?? state.snapshot.spaces.first?.id
		if let resolvedSpaceID, let space = state.space(for: resolvedSpaceID), activateHost {
			_ = openProfileAndMarkReady(space.profileID)
		}
		let session = windowManager.openWindow(
			spaceID: resolvedSpaceID,
			showWindow: false,
			makeActive: makeActive,
			activateHost: activateHost
		)
		session.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
		session.layout.layoutSubtreeIfNeeded()
		return session
	}

	// MARK: - Default Event Dispatch & Teardown

	private func handleDefaultEngineEvent(_ event: EngineEvent) {
		guard let route = eventWindowRouter.route(event: event),
		      let targetWindow = windowManager.session(for: route.windowID) else {
			return
		}
		switch event.type {
		case RI_JS_DIALOG_REQUESTED:
			appCore.webPlatformModalController.handleJsDialogRequested(event, in: targetWindow.window)
		case RI_AUTH_REQUESTED:
			appCore.webPlatformModalController.handleAuthRequested(event, in: targetWindow.window)
		default:
			break
		}
	}

	func shutdown() {
		guard !isShutdown else { return }
		isShutdown = true
		for session in windowManager.openSessions {
			appCore.webPlatformModalController.cancelAllState(in: session.window)
		}
		windowManager.shutdown(closeAuxiliaryWindows: true)
		for runtime in state.tabRuntime.allRuntimes {
			appCore.tabLifecycleService.markIntentionalClose(runtime.handle)
			_ = appCore.api.pointee.tab_close?(runtime.handle)
		}
		state.tabRuntime.removeAll()
		appCore.windowTabPartitioner.unregisterAll()
		for profileSession in state.profileRuntime.removeAll() where profileSession.handle != 0 {
			_ = appCore.api.pointee.profile_close?(profileSession.handle)
		}
		appCore.shutdown()
		store.close()
		clipboard.release()
	}
}
