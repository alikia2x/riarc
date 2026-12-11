import AppKit
import AVFoundation

private struct ActiveContextMenu {
	let tab: ri_handle
	let requestID: UInt64
	weak var menu: NSMenu?
}

private final class ContextMenuReceiver: NSObject {
	var selectedAction: ri_context_menu_action = RI_CONTEXT_ACTION_NONE
	var selectedDynamicCommandID: Int32?
	var speechAction: ((Int) -> Void)?

	@objc func handleAction(_ sender: NSMenuItem) {
		selectedAction = ri_context_menu_action(rawValue: UInt32(sender.tag))
	}

	@objc func handleDynamicAction(_ sender: NSMenuItem) {
		selectedDynamicCommandID = Int32(sender.tag)
	}

	@objc func handleSpeechAction(_ sender: NSMenuItem) {
		speechAction?(sender.tag)
	}
}

private final class ContextSpeechController {
	private let synthesizer = AVSpeechSynthesizer()

	var isSpeaking: Bool { synthesizer.isSpeaking }

	func speak(_ text: String) {
		synthesizer.stopSpeaking(at: .immediate)
		synthesizer.speak(AVSpeechUtterance(string: text))
	}

	func stop() {
		synthesizer.stopSpeaking(at: .immediate)
	}
}

final class BrowserSessionCoordinator: NSObject, WindowCommandDelegate, SidebarActionDelegate, CommandBarDelegate, NSWindowDelegate, NSMenuItemValidation {
	private let api: UnsafePointer<ri_api_v2>
	private let store: WorkspaceStore
	private let state = WorkspaceSessionState()
	private let faviconStoreFactory: (UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore
	private let now: () -> Date
	private let copyTextToPasteboard: (String) -> Void
	private var autoArchiveTimer: Timer?
	private let scriptTracker = JavaScriptRequestTracker()
	let tabSleepManager: TabSleepManager
	let recoveryMonitor: TabRecoveryMonitor
	private(set) var tabExemptions: [UUID: TabExemptionFlags] = [:]

	private enum ActiveOmnibarSurface {
		case commandBar
		case inlineURLBar
	}

	private enum CommandBarEntry {
		case omnibar(candidateID: UInt64, url: String, title: String)
		case archive(archiveID: UUID, url: String, title: String)
		case switchToTab(itemID: UUID, title: String, url: String)
		case action(command: BrowserCommand, title: String)
	}

	private var queryID: UInt64 = 0
	private var snapshotGeneration: UInt64 = 0
	private var presentedQueryID: UInt64?
	private var activeOmnibarSurface: ActiveOmnibarSurface = .commandBar
	private var lastCommandBarQueryText = ""
	private var commandBarEntries: [CommandBarEntry] = []
	private var commandBarEntryKeys: [String] = []
	private var currentArchiveMatches: [ArchiveRecord] = []
	private var pendingSubmit: Bool?
	private var omnibarResultsDone = false

	private let window = ArcWindow()
	private let layout = ArcLayoutContainerView()
	private let showWindow: Bool
	private var activeContextMenu: ActiveContextMenu?
	private let speechController = ContextSpeechController()
	private(set) var lastRequestedImportSource: ImportSource?
	private var lastAppliedHasActiveTab: Bool?
	private var lastAppliedSpaceTheme: SpaceTheme?
	private struct DevToolsWindowObservation {
		let windowID: ObjectIdentifier
		let observer: NSObjectProtocol
	}
	private var devToolsOpenTabs: Set<ri_handle> = []
	private var devToolsWindowObservations: [ri_handle: [DevToolsWindowObservation]] = [:]
	let undoStack = WorkspaceUndoStack()

	static let zoomSteps: [Double] = [
		0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1.0,
		1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0
	]

	var snapshot: WorkspaceSnapshot { state.snapshot }
	var activeSpace: SpaceRecord? { state.activeSpace }
	var activeProfile: ProfileRecord? { state.activeProfile }
	var activeItem: SidebarItemRecord? { state.activeItem }
	var displayedItems: [SidebarItemRecord] { state.displayedTabItems(for: state.activeSpace) }
	private var visibleTabItems: [SidebarItemRecord] {
		state.displayedTabItems(for: state.activeSpace, includeCollapsedFolders: false)
	}
	var sidebarView: SidebarContainerView { layout.sidebar }
	var stageView: ContentStageView { layout.stage }
	var stageRecoveryModel: StageRecoveryOverlayModel { layout.stage.recoveryModel }
	var stagePermissionModel: StagePermissionBannerModel { layout.stage.permissionModel }
	var stageFindModel: StageFindBarModel { layout.stage.findModel }

	func liveHandle(for itemID: UUID) -> ri_handle? { state.tabHandles[itemID] }
	func runtimeState(for itemID: UUID) -> LiveTabRuntimeState? { state.liveTabStates[itemID] }
	func isDevToolsOpen(for handle: ri_handle) -> Bool { devToolsOpenTabs.contains(handle) }
	func recoveryState(for itemID: UUID) -> TabRecoveryState { recoveryMonitor.state(for: itemID) }
	func profileHandle(for profileID: UUID) -> ri_handle? { state.profileHandles[profileID] }
	func omnibarHandle(for profileID: UUID) -> ri_handle? { state.omnibarHandles[profileID] }
	func faviconStore(for profileID: UUID) -> FaviconStore? { state.faviconStores[profileID] }
	func faviconImage(for itemID: UUID) -> NSImage? { state.faviconImagesByItemID[itemID] }
	func isProfileReady(_ profileID: UUID) -> Bool { state.isProfileReady(profileID) }
	func associatedTabItemID(forDownloadRecordID id: UUID) -> UUID? { state.downloadTabItemIDsByRecordID[id] }

	convenience init(api: UnsafePointer<ri_api_v2>, showWindow: Bool = true) {
		do {
			let memoryStore = try WorkspaceStore.inMemory()
			try memoryStore.bootstrapIfNeeded()
			self.init(api: api, store: memoryStore, showWindow: showWindow)
		} catch {
			fatalError("Failed to create in-memory WorkspaceStore: \(error)")
		}
	}

	init(
		api: UnsafePointer<ri_api_v2>,
		store: WorkspaceStore,
		showWindow: Bool = true,
		faviconStoreFactory: ((UnsafePointer<ri_api_v2>, ri_handle) -> FaviconStore)? = nil,
		now: @escaping () -> Date = Date.init,
		hangTimeoutSeconds: TimeInterval = 10.0,
		copyTextToPasteboard: @escaping (String) -> Void = { text in
			let pasteboard = NSPasteboard.general
			pasteboard.clearContents()
			pasteboard.setString(text, forType: .string)
		}
	) {
		self.api = api
		self.store = store
		self.showWindow = showWindow
		self.faviconStoreFactory = faviconStoreFactory ?? { FaviconStore(api: $0, profile: $1) }
		self.now = now
		self.copyTextToPasteboard = copyTextToPasteboard
		self.tabSleepManager = TabSleepManager(now: now)
		self.recoveryMonitor = TabRecoveryMonitor(now: now, hangTimeoutSeconds: hangTimeoutSeconds)
		super.init()

		tabSleepManager.delegate = self
		recoveryMonitor.delegate = self

		layout.stage.recoveryModel.onReload = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.reloadItem(activeID, ignoreCache: false)
		}
		layout.stage.recoveryModel.onClose = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.closeItem(activeID)
		}
		layout.stage.recoveryModel.onWait = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			self.recoveryMonitor.waitForUnresponsiveTab(itemID: activeID)
		}
		layout.stage.permissionModel.onRespond = { [weak self] requestID, decision in
			self?.respondToPermission(requestID: requestID, decision: decision)
		}
		layout.stage.findModel.onQueryChanged = { [weak self] query, matchCase in
			self?.findInActiveTab(query: query, forward: true, matchCase: matchCase, findNext: false)
		}
		layout.stage.findModel.onFindNext = { [weak self] forward in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			let findState = self.state.liveTabStates[activeID]?.findState ?? TabFindState()
			guard !findState.query.isEmpty else { return }
			self.findInActiveTab(query: findState.query, forward: forward, matchCase: findState.matchCase, findNext: true)
		}
		layout.stage.findModel.onToggleMatchCase = { [weak self] in
			guard let self, let activeID = self.state.activeItem?.id else { return }
			var findState = self.state.liveTabStates[activeID]?.findState ?? TabFindState()
			findState.matchCase.toggle()
			self.state.liveTabStates[activeID]?.findState = findState
			if !findState.query.isEmpty {
				self.findInActiveTab(query: findState.query, forward: true, matchCase: findState.matchCase, findNext: false)
			} else {
				self.syncStageOverlays()
			}
		}
		layout.stage.findModel.onDismiss = { [weak self] in
			self?.dismissFindBar()
		}

		window.contentView = layout
		layout.layoutSubtreeIfNeeded()
		window.placeTrafficLights(in: layout.sidebar)
		window.commandDelegate = self
		window.delegate = self
		layout.sidebar.actionDelegate = self
		layout.commandBar.delegate = self
		layout.inlineURLBar.delegate = self

		if let getInfo = api.pointee.get_info {
			var info = ri_sdk_info()
			info.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			let status = getInfo(&info)
			report(status, operation: "read SDK capabilities")
			if status == RI_OK && info.capabilities & UInt64(RI_CAP_FAVICON) == 0 {
				NSLog("Riarc: host SDK lacks RI_CAP_FAVICON; favicon events are unavailable. The host must be built with the current SDK overlay.")
			}
		}

		_ = api.pointee.set_event_callback?(receiveEvent, Unmanaged.passUnretained(self).toOpaque())

		do {
			_ = try? store.markInProgressDownloadsFailed(at: now())
			state.snapshot = try store.loadSnapshot()
			if state.snapshot.profiles.isEmpty {
				try store.bootstrapIfNeeded()
				state.snapshot = try store.loadSnapshot()
			}
			if let activeSpace = state.activeSpace, state.snapshot.activeSpaceID != activeSpace.id {
				try store.setActiveSpace(id: activeSpace.id)
				state.snapshot.activeSpaceID = activeSpace.id
			}
		} catch {
			reportStoreError(error, operation: "load workspace snapshot")
		}

		refresh()

		if let activeSpace = state.activeSpace {
			openProfileIfNeeded(activeSpace.profileID)
		}

		if showWindow {
			window.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
		}
		MainMenuController.install(with: self)
		start()
	}

	func start() {
		autoArchiveTimer?.invalidate()
		let timer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
			_ = self?.runAutoArchiveSweep()
		}
		timer.tolerance = 10.0
		autoArchiveTimer = timer
		tabSleepManager.start()
		recoveryMonitor.start()
	}

	func stop() {
		autoArchiveTimer?.invalidate()
		autoArchiveTimer = nil
		tabSleepManager.stop()
		recoveryMonitor.stop()
		scriptTracker.cancelAll()
		state.pendingScrollRestore.removeAll()
		state.downloadRecordIDsBySDKID.removeAll()
		state.downloadTabItemIDsByRecordID.removeAll()
		state.dismissedStackDownloadIDs.removeAll()
		state.clearRemovedSDKDownloads()
		tabExemptions.removeAll()
		undoStack.clear()
		cancelContextMenu()
		speechController.stop()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		} else {
			clearCommandBarState()
		}
		_ = api.pointee.set_event_callback?(nil, nil)

		for (_, handle) in state.tabHandles {
			state.markIntentionalClose(handle)
			_ = api.pointee.tab_close?(handle)
		}
		state.tabHandles.removeAll()
		state.itemIDsByTabHandle.removeAll()
		state.liveTabStates.removeAll()
		state.pendingNavigations.removeAll()
		state.pendingActivationItemIDs.removeAll()
		state.clearIntentionalClosingHandles()
		state.activeAttachedHandle = nil
		lastAppliedHasActiveTab = nil
		lastAppliedSpaceTheme = nil
		for observations in devToolsWindowObservations.values {
			for observation in observations {
				NotificationCenter.default.removeObserver(observation.observer)
			}
		}
		devToolsWindowObservations.removeAll()
		devToolsOpenTabs.removeAll()
		layout.stage.setRecoveryState(.healthy)
		layout.stage.setPermissionPrompt(nil)
		layout.stage.setFindState(TabFindState())

		for (_, favStore) in state.faviconStores {
			favStore.close()
		}
		state.faviconStores.removeAll()

		for (_, omnibar) in state.omnibarHandles {
			_ = api.pointee.omnibar_close?(omnibar)
		}
		state.omnibarHandles.removeAll()

		for (_, profile) in state.profileHandles {
			_ = api.pointee.profile_close?(profile)
		}
		state.profileHandles.removeAll()
		state.profileIDsByHandle.removeAll()
		state.openingProfileIDs.removeAll()
		state.readyProfileIDs.removeAll()

		store.close()
		window.orderOut(nil)
	}

	// MARK: - Profile & Space Management

	@discardableResult
	func createProfile(name: String, engineKey: String? = nil) throws -> ProfileRecord {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Profile name must not be empty.")
		}
		let existingKeys = Set(state.snapshot.profiles.map(\.engineKey))
		let resolvedKey: String
		if let engineKey, ProfileKeySanitizer.isValid(engineKey), !existingKeys.contains(engineKey) {
			resolvedKey = engineKey
		} else {
			resolvedKey = ProfileKeySanitizer.sanitize(engineKey ?? trimmed, existingKeys: existingKeys)
		}
		let sortOrder = (state.snapshot.profiles.map(\.sortOrder).max() ?? -1) + 1
		let record = ProfileRecord(engineKey: resolvedKey, name: trimmed, sortOrder: sortOrder)
		try store.createProfile(record)
		try reloadSnapshot()
		refresh()
		return record
	}

	func renameProfile(_ profileID: UUID, name: String) throws {
		try store.renameProfile(id: profileID, name: name)
		try reloadSnapshot()
		refresh()
	}

	func deleteProfile(_ profileID: UUID) throws {
		let previousActiveSpaceID = state.activeSpace?.id
		if isAnyOmnibarOpen {
			commandBarDismiss()
		} else {
			clearCommandBarState()
		}
		let profileTabIDs = state.liveTabStates.values
			.filter { $0.profileID == profileID }
			.map(\.itemID)
		for itemID in profileTabIDs {
			closeLiveHandleOnly(for: itemID)
		}
		for item in state.items(inProfile: profileID) {
			state.faviconImagesByItemID.removeValue(forKey: item.id)
			tabExemptions.removeValue(forKey: item.id)
		}
		let profileDownloadIDs = Set(state.snapshot.downloads.filter { $0.profileID == profileID }.map(\.id))
		for recordID in profileDownloadIDs {
			state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
			state.dismissedStackDownloadIDs.remove(recordID)
		}
		for (sdkID, recordID) in state.downloadRecordIDsBySDKID where profileDownloadIDs.contains(recordID) {
			state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
		}
		state.pendingActivationItemIDs.removeValue(forKey: profileID)
		state.faviconStores.removeValue(forKey: profileID)?.close()
		if let omnibar = state.omnibarHandles.removeValue(forKey: profileID) {
			_ = api.pointee.omnibar_close?(omnibar)
		}
		if let profileHandle = state.profileHandles.removeValue(forKey: profileID) {
			state.profileIDsByHandle.removeValue(forKey: profileHandle)
			_ = api.pointee.profile_close?(profileHandle)
		}
		state.openingProfileIDs.remove(profileID)
		state.readyProfileIDs.remove(profileID)

		try store.deleteProfile(id: profileID)
		try reloadSnapshot()
		if state.activeSpace?.id != previousActiveSpaceID, let nextSpace = state.activeSpace {
			activateSpaceContext(nextSpace)
		}
		refresh()
	}

	@discardableResult
	func createSpace(
		profileID: UUID,
		name: String,
		iconName: String = "sparkles",
		theme: SpaceTheme = .default
	) throws -> SpaceRecord {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		let sortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		let record = SpaceRecord(
			profileID: profileID,
			name: trimmed,
			iconName: iconName,
			theme: theme,
			sortOrder: sortOrder
		)
		try store.createSpace(record)
		try reloadSnapshot()
		refresh()
		return record
	}

	func switchToSpace(_ spaceID: UUID) {
		guard let nextSpace = state.space(for: spaceID) else { return }
		if state.snapshot.activeSpaceID == spaceID {
			refresh()
			return
		}
		let liveNextItem: SidebarItemRecord?
		if state.isProfileReady(nextSpace.profileID),
		   let activeItemID = nextSpace.activeItemID,
		   let item = state.item(for: activeItemID),
		   item.kind == .tab,
		   item.profileID == nextSpace.profileID,
		   item.section == .favorite || item.spaceID == nextSpace.id,
		   state.tabHandles[item.id] != nil {
			liveNextItem = item
		} else {
			liveNextItem = nil
		}
		let previousAttachedHandle = state.activeAttachedHandle
		let switchedEngineHandle: ri_handle?
		if let liveNextItem, let nextHandle = state.tabHandles[liveNextItem.id] {
			switchEngineToLiveHandle(nextHandle)
			switchedEngineHandle = nextHandle
		} else {
			switchedEngineHandle = nil
		}
		cancelContextMenu()
		if isAnyOmnibarOpen {
			commandBarDismiss()
		}
		if liveNextItem == nil, let prev = state.activeAttachedHandle {
			_ = api.pointee.tab_set_visible?(prev, 0)
			_ = api.pointee.tab_detach?(prev)
			state.activeAttachedHandle = nil
		}
		do {
			try store.setActiveSpace(id: spaceID)
			state.snapshot.activeSpaceID = spaceID
		} catch {
			rollbackEngineAttachment(
				detachedHandle: switchedEngineHandle,
				previousHandle: previousAttachedHandle
			)
			reportStoreError(error, operation: "switch space")
			return
		}
		if liveNextItem != nil {
			hydrateDormantFavicons(for: nextSpace.profileID)
		} else {
			activateSpaceContext(nextSpace)
		}
		recoveryMonitor.handleActiveTabChanged(to: state.activeItem?.id)
		refresh()
	}

	func renameSpace(_ spaceID: UUID, name: String) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldName = space.name
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			throw WorkspaceStoreError.invalidInput("Space name must not be empty.")
		}
		space.name = trimmed
		try store.updateSpace(space)
		try reloadSnapshot()
		if oldName != trimmed {
			undoStack.record(.renamedSpace(spaceID: spaceID, oldName: oldName, newName: trimmed))
		}
		refresh()
	}

	func updateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String? = nil) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		space.theme = theme
		if let iconName {
			space.iconName = iconName
		}
		try store.updateSpace(space)
		try reloadSnapshot()
		refresh()
	}

	func reassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) throws {
		guard var space = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let oldProfileID = space.profileID
		if oldProfileID != profileID {
			space.activeItemID = nil
		}
		space.profileID = profileID
		try store.updateSpace(space)
		try reloadSnapshot()
		if state.activeSpace?.id == spaceID && oldProfileID != profileID {
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if let prev = state.activeAttachedHandle {
				_ = api.pointee.tab_detach?(prev)
				state.activeAttachedHandle = nil
			}
			state.pendingActivationItemIDs.removeValue(forKey: oldProfileID)
			if let updated = state.space(for: spaceID) {
				activateSpaceContext(updated)
			}
			recoveryMonitor.handleActiveTabChanged(to: state.activeItem?.id)
		}
		refresh()
	}

	func deleteSpace(_ spaceID: UUID) throws {
		guard let spaceBeforeDelete = state.space(for: spaceID) else {
			throw WorkspaceStoreError.notFound("space \(spaceID.uuidString)")
		}
		let itemsBeforeDelete = state.items(inSpace: spaceID)
		let wasActiveSpace = state.activeSpace?.id == spaceID
		if wasActiveSpace {
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
		}
		for item in itemsBeforeDelete {
			closeLiveHandleOnly(for: item.id)
			state.faviconImagesByItemID.removeValue(forKey: item.id)
			tabExemptions.removeValue(forKey: item.id)
		}
		try store.deleteSpace(id: spaceID)
		try reloadSnapshot()
		if wasActiveSpace {
			if let prev = state.activeAttachedHandle {
				_ = api.pointee.tab_detach?(prev)
				state.activeAttachedHandle = nil
			}
			if let nextSpace = state.activeSpace {
				activateSpaceContext(nextSpace)
			}
		}
		undoStack.record(
			.deletedSpace(
				space: spaceBeforeDelete,
				items: itemsBeforeDelete,
				wasActiveSpace: wasActiveSpace
			)
		)
		refresh()
	}

	// MARK: - Item & Folder Lifecycle

	func activateItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let targetSpace: SpaceRecord?
		if item.section == .favorite {
			if let current = state.activeSpace, current.profileID == item.profileID {
				targetSpace = current
			} else {
				targetSpace = state.firstSpace(forProfile: item.profileID)
			}
		} else {
			targetSpace = item.spaceID.flatMap { state.space(for: $0) }
		}
		guard let targetSpace else { return }

		let previousAttachedHandle = state.activeAttachedHandle
		let readyLiveHandle: ri_handle? = state.isProfileReady(item.profileID) ? state.tabHandles[item.id] : nil
		if let readyLiveHandle {
			switchEngineToLiveHandle(readyLiveHandle)
		}

		let didChangeSpace = state.activeSpace?.id != targetSpace.id
		let previousActiveSpaceID = state.snapshot.activeSpaceID
		if didChangeSpace {
			cancelContextMenu()
			if isAnyOmnibarOpen {
				commandBarDismiss()
			}
			if readyLiveHandle == nil, let prev = state.activeAttachedHandle {
				_ = api.pointee.tab_set_visible?(prev, 0)
				_ = api.pointee.tab_detach?(prev)
				state.activeAttachedHandle = nil
			}
			do {
				try store.setActiveSpace(id: targetSpace.id)
				state.snapshot.activeSpaceID = targetSpace.id
			} catch {
				rollbackEngineAttachment(
					detachedHandle: readyLiveHandle,
					previousHandle: previousAttachedHandle
				)
				reportStoreError(error, operation: "switch space for item activation")
				return
			}
		} else {
			cancelContextMenu()
		}

		let previousActiveItemID = state.activeItem?.id
		do {
			let activeTimestamp = now()
			if let previousActiveItemID, previousActiveItemID != item.id {
				try store.updateLastActiveAt(itemID: previousActiveItemID, at: activeTimestamp)
			}
			try store.setActiveItem(spaceID: targetSpace.id, itemID: item.id)
			try store.updateLastActiveAt(itemID: item.id, at: activeTimestamp)
			if let previousActiveItemID, previousActiveItemID != item.id {
				state.updateItemInMemory(previousActiveItemID) { $0.lastActiveAt = activeTimestamp }
			}
			state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = item.id }
			state.updateItemInMemory(item.id) { $0.lastActiveAt = activeTimestamp }
		} catch {
			if didChangeSpace {
				state.snapshot.activeSpaceID = previousActiveSpaceID
				try? store.setActiveSpace(id: previousActiveSpaceID)
			}
			rollbackEngineAttachment(
				detachedHandle: readyLiveHandle,
				previousHandle: previousAttachedHandle
			)
			reportStoreError(error, operation: "set active item")
			return
		}
		recoveryMonitor.handleActiveTabChanged(to: item.id)

		if readyLiveHandle != nil {
			refresh()
			return
		}

		openProfileIfNeeded(item.profileID)
		guard state.isProfileReady(item.profileID) else {
			state.pendingActivationItemIDs[item.profileID] = item.id
			if let prev = state.activeAttachedHandle {
				_ = api.pointee.tab_set_visible?(prev, 0)
				_ = api.pointee.tab_detach?(prev)
				state.activeAttachedHandle = nil
			}
			refresh()
			return
		}

		if !instantiateAndAttach(item), let prev = state.activeAttachedHandle {
			_ = api.pointee.tab_set_visible?(prev, 0)
			_ = api.pointee.tab_detach?(prev)
			state.activeAttachedHandle = nil
		}
		refresh()
	}

	func resetItemToAnchor(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned,
		      let anchorURL = item.anchorURL, !anchorURL.isEmpty else { return }

		state.pendingScrollRestore.removeValue(forKey: itemID)
		if let handle = state.tabHandles[itemID] {
			do {
				try store.resetToAnchor(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
				state.updateItemInMemory(itemID) {
					$0.currentURL = anchorURL
					$0.isSleeping = false
					$0.savedScrollX = nil
					$0.savedScrollY = nil
				}
			} catch {
				reportStoreError(error, operation: "reset item to anchor")
				return
			}
			state.pendingNavigations[handle] = anchorURL
			report(anchorURL.withCString { api.pointee.tab_navigate?(handle, $0) ?? RI_FAILED },
			       operation: "navigate to anchor")
			refresh()
		} else {
			do {
				try store.clearCurrentURL(itemID: itemID)
				if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
				}
				state.updateItemInMemory(itemID) {
					$0.currentURL = nil
					$0.isSleeping = false
					$0.savedScrollX = nil
					$0.savedScrollY = nil
				}
			} catch {
				reportStoreError(error, operation: "clear current URL on reset")
				return
			}
			activateItem(itemID)
		}
	}

	func replaceItemAnchorURL(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else { return }
		do {
			try store.replaceAnchorURL(itemID: itemID)
			if let current = item.currentURL, !current.isEmpty {
				state.updateItemInMemory(itemID) { $0.anchorURL = current }
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "replace anchor URL")
		}
	}

	func renameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		let oldTitle = item.customTitle
		do {
			try store.renameItem(itemID: itemID, customTitle: customTitle)
			let normalized: String?
			if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				normalized = customTitle
			} else {
				normalized = nil
			}
			state.updateItemInMemory(itemID) { $0.customTitle = normalized }
			if oldTitle != normalized {
				undoStack.record(.renamedItem(itemID: itemID, oldTitle: oldTitle, newTitle: normalized))
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "rename item")
		}
	}

	func closeItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let itemBeforeClose = item
		let activeSpaceBeforeClose = state.activeSpace
		let ownerSpaceBeforeClose = item.spaceID.flatMap { state.space(for: $0) }
		let wasActiveItem = (activeSpaceBeforeClose?.activeItemID == itemID) || (ownerSpaceBeforeClose?.activeItemID == itemID)
		let hadLiveHandle = state.tabHandles[itemID] != nil

		if item.section == .favorite || item.section == .pinned {
			guard unloadPinnedOrFavoriteItem(itemID) else { return }
			if hadLiveHandle || itemBeforeClose.currentURL != nil || wasActiveItem {
				undoStack.record(
					.unloadedPinnedOrFavorite(
						itemID: itemID,
						previousCurrentURL: itemBeforeClose.currentURL,
						wasActive: wasActiveItem
					)
				)
			}
			return
		}

		guard let archiveRecord = closeAndArchiveTodayItem(itemID, archiveID: nil) else { return }
		undoStack.record(
			.closedTodayTab(
				item: itemBeforeClose,
				archiveID: archiveRecord.id,
				wasActive: wasActiveItem
			)
		)
	}

	@discardableResult
	private func unloadPinnedOrFavoriteItem(_ itemID: UUID) -> Bool {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .favorite || item.section == .pinned else {
			return false
		}
		let liveHandle = state.tabHandles[itemID]
		let wasAttached = (liveHandle != nil && state.activeAttachedHandle == liveHandle)
		if let liveHandle {
			if activeContextMenu?.tab == liveHandle {
				cancelContextMenu()
			}
			state.markIntentionalClose(liveHandle)
			let status = api.pointee.tab_close?(liveHandle) ?? RI_FAILED
			report(status, operation: "close tab")
			guard status == RI_OK else {
				_ = state.consumeIntentionalClose(liveHandle)
				return false
			}
			scriptTracker.cancelRequests(forTabHandle: liveHandle)
			removeDevToolsTracking(for: liveHandle)
			state.tabHandles.removeValue(forKey: itemID)
			state.itemIDsByTabHandle.removeValue(forKey: liveHandle)
			state.liveTabStates.removeValue(forKey: itemID)
			state.pendingNavigations.removeValue(forKey: liveHandle)
			if wasAttached {
				state.activeAttachedHandle = nil
			}
		}
		tabSleepManager.cancelProbe(for: itemID)
		recoveryMonitor.clearState(for: itemID)
		state.pendingScrollRestore.removeValue(forKey: itemID)
		if var flags = tabExemptions[itemID], flags.isPlayingAudio {
			flags.isPlayingAudio = false
			setTabExemption(flags, for: itemID)
		}
		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}

		do {
			try store.clearCurrentURL(itemID: itemID)
			if item.isSleeping || item.savedScrollX != nil || item.savedScrollY != nil {
				try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			}
			state.updateItemInMemory(itemID) {
				$0.currentURL = nil
				$0.isSleeping = false
				$0.savedScrollX = nil
				$0.savedScrollY = nil
			}
			let activeSpaceID = state.activeSpace?.id
			let referencingSpaces = state.snapshot.spaces.filter { $0.activeItemID == itemID }
			for space in referencingSpaces {
				let nextLive = state.displayedTabItems(for: space).first {
					$0.id != itemID && state.tabHandles[$0.id] != nil
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive?.id }
				if space.id == activeSpaceID, let nextLive {
					if state.isProfileReady(nextLive.profileID) {
						instantiateAndAttach(nextLive)
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				}
			}
			if wasAttached, let space = state.activeSpace, !referencingSpaces.contains(where: { $0.id == space.id }) {
				let nextLive = state.displayedTabItems(for: space).first {
					$0.id != itemID && state.tabHandles[$0.id] != nil
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextLive?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive?.id }
				if let nextLive {
					if state.isProfileReady(nextLive.profileID) {
						instantiateAndAttach(nextLive)
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				}
			}
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "close pinned item")
			refresh()
			return false
		}
	}

	private func closeAndArchiveTodayItem(_ itemID: UUID, archiveID: UUID?) -> ArchiveRecord? {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .today,
		      let spaceID = item.spaceID else {
			return nil
		}
		let activeSpaceBeforeClose = state.activeSpace
		let ownerSpaceBeforeClose = state.space(for: spaceID)
		let wasActiveItem = (activeSpaceBeforeClose?.activeItemID == itemID) || (ownerSpaceBeforeClose?.activeItemID == itemID)
		let liveHandle = state.tabHandles[itemID]
		let wasAttached = (liveHandle != nil && state.activeAttachedHandle == liveHandle)

		let selectionSpace = ownerSpaceBeforeClose ?? activeSpaceBeforeClose
		let todayCandidates = state.displayedTabItems(for: selectionSpace).filter {
			$0.section == .today || state.tabHandles[$0.id] != nil
		}
		let closedCandidateIndex = todayCandidates.firstIndex(where: { $0.id == itemID })
		let activeCandidateIndex = selectionSpace?.activeItemID.flatMap { activeID in
			todayCandidates.firstIndex(where: { $0.id == activeID })
		}

		if let liveHandle {
			if activeContextMenu?.tab == liveHandle {
				cancelContextMenu()
			}
			state.markIntentionalClose(liveHandle)
			let status = api.pointee.tab_close?(liveHandle) ?? RI_FAILED
			report(status, operation: "close tab")
			guard status == RI_OK else {
				_ = state.consumeIntentionalClose(liveHandle)
				return nil
			}
			scriptTracker.cancelRequests(forTabHandle: liveHandle)
			removeDevToolsTracking(for: liveHandle)
			state.tabHandles.removeValue(forKey: itemID)
			state.itemIDsByTabHandle.removeValue(forKey: liveHandle)
			state.liveTabStates.removeValue(forKey: itemID)
			state.pendingNavigations.removeValue(forKey: liveHandle)
			if wasAttached {
				state.activeAttachedHandle = nil
			}
		}
		tabSleepManager.cancelProbe(for: itemID)
		recoveryMonitor.clearState(for: itemID)
		state.pendingScrollRestore.removeValue(forKey: itemID)

		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		state.faviconImagesByItemID.removeValue(forKey: itemID)
		tabExemptions.removeValue(forKey: itemID)
		clearDownloadTabAssociations(forItemIDs: [itemID])

		do {
			let archiveIDMap = archiveID.map { [itemID: $0] } ?? [:]
			let archived = try store.archiveTodayItems(
				spaceID: spaceID,
				itemIDs: [itemID],
				reason: .closed,
				archivedAt: now(),
				archiveIDsByItemID: archiveIDMap
			)
			guard let archiveRecord = archived.first else { return nil }
			try reloadSnapshot()
			if (wasActiveItem || wasAttached), let space = state.space(for: spaceID) {
				var nextItem: SidebarItemRecord?
				if let closedIdx = closedCandidateIndex {
					var remaining = todayCandidates
					remaining.remove(at: closedIdx)
					if let nextIdx = TabSelection.afterClosing(closedIdx, active: activeCandidateIndex, remaining: remaining.count) {
						nextItem = state.item(for: remaining[nextIdx].id)
					}
				}
				try store.setActiveItem(spaceID: space.id, itemID: nextItem?.id)
				state.updateSpaceInMemory(space.id) { $0.activeItemID = nextItem?.id }
				if state.activeSpace?.id == spaceID, let nextItem {
					if state.isProfileReady(nextItem.profileID) {
						instantiateAndAttach(nextItem)
					} else {
						state.pendingActivationItemIDs[nextItem.profileID] = nextItem.id
					}
				}
			}
			refresh()
			return archiveRecord
		} catch {
			reportStoreError(error, operation: "archive and close today item")
			refresh()
			return nil
		}
	}

	func pinItem(_ itemID: UUID, spaceID: UUID? = nil, parentFolderID: UUID? = nil, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let targetSpaceID = spaceID ?? item.spaceID ?? state.activeSpace?.id
		guard let targetSpaceID else { return }
		do {
			try performItemMove(
				item,
				toSection: .pinned,
				spaceID: targetSpaceID,
				parentFolderID: parentFolderID,
				index: index,
				assignAnchorIfMissing: true
			)
		} catch {
			reportStoreError(error, operation: "pin item")
		}
	}

	func unpinItem(_ itemID: UUID, spaceID: UUID? = nil, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		let targetSpaceID = spaceID ?? item.spaceID ?? state.activeSpace?.id
		guard let targetSpaceID else { return }
		do {
			try performItemMove(
				item,
				toSection: .today,
				spaceID: targetSpaceID,
				parentFolderID: nil,
				index: index ?? 0,
				assignAnchorIfMissing: false
			)
		} catch {
			reportStoreError(error, operation: "unpin item")
		}
	}

	func promoteToFavorite(_ itemID: UUID, index: Int? = nil) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		do {
			try performItemMove(
				item,
				toSection: .favorite,
				spaceID: nil,
				parentFolderID: nil,
				index: index,
				assignAnchorIfMissing: true
			)
		} catch {
			reportStoreError(error, operation: "promote item to favorite")
		}
	}

	func demoteFromFavorite(
		_ itemID: UUID,
		toSection section: SidebarSection = .pinned,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		index: Int? = nil
	) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      section == .pinned || section == .today else { return }
		let targetSpaceID = spaceID ?? state.firstSpace(forProfile: item.profileID)?.id
		guard let targetSpaceID else { return }
		do {
			try performItemMove(
				item,
				toSection: section,
				spaceID: targetSpaceID,
				parentFolderID: section == .pinned ? parentFolderID : nil,
				index: index,
				assignAnchorIfMissing: false
			)
		} catch {
			reportStoreError(error, operation: "demote item from favorite")
		}
	}

	@discardableResult
	func createFolder(
		title: String,
		spaceID: UUID? = nil,
		parentFolderID: UUID? = nil,
		iconName: String? = "folder",
		colorTintHex: String? = nil,
		index: Int? = nil
	) throws -> SidebarItemRecord {
		let targetSpaceID = spaceID ?? state.activeSpace?.id
		guard let targetSpaceID, let targetSpace = state.space(for: targetSpaceID) else {
			throw WorkspaceStoreError.notFound("active space")
		}
		let siblings = state.containerSiblings(
			profileID: targetSpace.profileID,
			section: .pinned,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID
		)
		let folder = SidebarItemRecord(
			profileID: targetSpace.profileID,
			spaceID: targetSpace.id,
			parentFolderID: parentFolderID,
			section: .pinned,
			kind: .folder,
			title: title,
			iconName: iconName,
			colorTintHex: colorTintHex,
			isCollapsed: false,
			sortOrder: siblings.count
		)
		try store.insertItem(folder)
		if let index {
			try store.moveItem(
				itemID: folder.id,
				toSection: .pinned,
				spaceID: targetSpace.id,
				parentFolderID: parentFolderID,
				index: index
			)
		}
		try reloadSnapshot()
		refresh()
		return state.item(for: folder.id) ?? folder
	}

	func renameFolder(_ folderID: UUID, title: String) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try store.updateFolderAppearance(
			itemID: folderID,
			title: title,
			iconName: folder.iconName,
			colorTintHex: folder.colorTintHex
		)
		try reloadSnapshot()
		refresh()
	}

	func updateFolderAppearance(
		_ folderID: UUID,
		title: String? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil
	) throws {
		guard let folder = state.item(for: folderID), folder.kind == .folder else {
			throw WorkspaceStoreError.notFound("folder \(folderID.uuidString)")
		}
		try store.updateFolderAppearance(
			itemID: folderID,
			title: title ?? folder.title,
			iconName: iconName ?? folder.iconName,
			colorTintHex: colorTintHex ?? folder.colorTintHex
		)
		try reloadSnapshot()
		refresh()
	}

	func moveItem(
		_ itemID: UUID,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int? = nil
	) throws {
		if state.item(for: itemID) == nil {
			try reloadSnapshot()
		}
		guard let item = state.item(for: itemID) else {
			throw WorkspaceStoreError.notFound("sidebar item \(itemID.uuidString)")
		}
		try performItemMove(
			item,
			toSection: section,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			index: index,
			assignAnchorIfMissing: false
		)
	}

	private func performItemMove(
		_ item: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?,
		assignAnchorIfMissing: Bool
	) throws {
		let fromLocation = ItemLocation(item: item)
		let previousAnchorURL = item.anchorURL
		let wasActiveInCurrentSpace = state.activeSpace?.activeItemID == item.id
			&& state.activeSpace?.profileID == item.profileID
		if assignAnchorIfMissing,
		   (section == .pinned || section == .favorite),
		   item.kind == .tab,
		   (item.anchorURL == nil || item.anchorURL?.isEmpty == true) {
			try store.replaceAnchorURL(itemID: item.id)
		}
		try store.moveItem(
			itemID: item.id,
			toSection: section,
			spaceID: spaceID,
			parentFolderID: parentFolderID,
			index: index
		)
		try reloadSnapshot()
		if wasActiveInCurrentSpace,
		   let currentSpace = state.activeSpace,
		   (section == .favorite || spaceID == currentSpace.id) {
			try store.setActiveItem(spaceID: currentSpace.id, itemID: item.id)
			state.updateSpaceInMemory(currentSpace.id) { $0.activeItemID = item.id }
		}
		reconcileAttachmentAfterMove()
		if let updated = state.item(for: item.id) {
			let toLocation = ItemLocation(item: updated)
			let newAnchorURL = updated.anchorURL
			if fromLocation != toLocation || previousAnchorURL != newAnchorURL {
				undoStack.record(
					.movedItem(
						itemID: item.id,
						from: fromLocation,
						to: toLocation,
						previousAnchorURL: previousAnchorURL,
						newAnchorURL: newAnchorURL
					)
				)
			}
		}
		refresh()
	}

	func toggleFolderCollapsed(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let nextCollapsed = !folder.isCollapsed
		do {
			try store.setFolderCollapsed(itemID: folderID, isCollapsed: nextCollapsed)
			state.updateItemInMemory(folderID) { $0.isCollapsed = nextCollapsed }
			refresh()
		} catch {
			reportStoreError(error, operation: "toggle folder collapsed")
		}
	}

	func deleteFolder(_ folderID: UUID) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		let subtreeIDs = state.descendantIDs(of: folderID)
		let subtreeSet = Set(subtreeIDs)
		let activeWasDeleted = state.activeSpace?.activeItemID.map { subtreeSet.contains($0) } ?? false

		var todayDescendants: [SidebarItemRecord] = []
		for id in subtreeIDs {
			closeLiveHandleOnly(for: id)
			state.faviconImagesByItemID.removeValue(forKey: id)
			tabExemptions.removeValue(forKey: id)
			if let item = state.item(for: id), item.section == .today, item.kind == .tab {
				todayDescendants.append(item)
			}
		}
		clearDownloadTabAssociations(forItemIDs: subtreeSet)

		do {
			for todayItem in todayDescendants {
				try store.archiveAndDeleteTodayItem(itemID: todayItem.id, reason: .closed)
			}
			if state.item(for: folderID) != nil {
				try store.deleteItem(itemID: folderID)
			}
			try reloadSnapshot()
			if activeWasDeleted, let space = state.activeSpace {
				let nextLive = state.displayedTabItems(for: space).first { state.tabHandles[$0.id] != nil }
				if let nextLive {
					try store.setActiveItem(spaceID: space.id, itemID: nextLive.id)
					state.updateSpaceInMemory(space.id) { $0.activeItemID = nextLive.id }
					if state.isProfileReady(nextLive.profileID) {
						instantiateAndAttach(nextLive)
					} else {
						state.pendingActivationItemIDs[nextLive.profileID] = nextLive.id
					}
				}
			}
		} catch {
			reportStoreError(error, operation: "delete folder")
		}
		refresh()
	}

	// MARK: - Auto-Archive, Clear, Tidy & Restore

	func setTabExemption(_ flags: TabExemptionFlags, for itemID: UUID) {
		if flags == TabExemptionFlags() {
			tabExemptions.removeValue(forKey: itemID)
		} else {
			tabExemptions[itemID] = flags
		}
	}

	func setAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {
		do {
			try store.setAutoArchiveSchedule(schedule)
			state.snapshot.autoArchiveSchedule = schedule
			refresh()
		} catch {
			reportStoreError(error, operation: "set auto-archive schedule")
		}
	}

	func setTabSleepSchedule(_ schedule: TabSleepSchedule) {
		do {
			try store.setTabSleepSchedule(schedule)
			state.snapshot.tabSleepSchedule = schedule
			refresh()
		} catch {
			reportStoreError(error, operation: "set tab sleep schedule")
		}
	}

	func runTabSleepSweep() {
		tabSleepManager.runSweep()
	}

	func runHangCheck() {
		recoveryMonitor.runHangCheck()
	}

	func reloadItem(_ itemID: UUID, ignoreCache: Bool = false) {
		guard let item = state.item(for: itemID), item.kind == .tab else { return }
		if let handle = state.tabHandles[itemID] {
			scriptTracker.cancelRequests(forTabHandle: handle)
			let status = api.pointee.tab_reload?(handle, ignoreCache ? 1 : 0) ?? RI_FAILED
			if status == RI_OK {
				recoveryMonitor.clearState(for: itemID)
				refresh()
				return
			}
			report(status, operation: ignoreCache ? "reload ignoring cache" : "reload")
			closeLiveHandleOnly(for: itemID, clearRecoveryState: false)
		}
		if state.isProfileReady(item.profileID) {
			if instantiateAndAttach(item) {
				recoveryMonitor.clearState(for: itemID)
			}
		} else {
			openProfileIfNeeded(item.profileID)
			state.pendingActivationItemIDs[item.profileID] = item.id
		}
		refresh()
	}

	@discardableResult
	func runAutoArchiveSweep(now overrideNow: Date? = nil) -> [ArchiveRecord] {
		let currentTime = overrideNow ?? now()
		let staleIDs = AutoArchiveEvaluator.staleTodayTabIDs(
			snapshot: state.snapshot,
			schedule: state.snapshot.autoArchiveSchedule,
			exemptionsByItemID: effectiveExemptions(),
			now: currentTime
		)
		guard !staleIDs.isEmpty else { return [] }

		var spaceOrder: [UUID] = []
		var idsBySpace: [UUID: [UUID]] = [:]
		for itemID in staleIDs {
			guard let spaceID = state.item(for: itemID)?.spaceID else { continue }
			if idsBySpace[spaceID] == nil {
				spaceOrder.append(spaceID)
			}
			idsBySpace[spaceID, default: []].append(itemID)
		}

		var archived: [ArchiveRecord] = []
		for spaceID in spaceOrder {
			guard let ids = idsBySpace[spaceID] else { continue }
			archived.append(
				contentsOf: archiveTodayBatch(
					in: spaceID,
					itemIDs: ids,
					reason: .autoArchived,
					archivedAt: currentTime
				)
			)
		}
		return archived
	}

	@discardableResult
	func clearTodayTabs(in spaceID: UUID? = nil) -> [ArchiveRecord] {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id,
		      let space = state.space(for: targetSpaceID) else {
			return []
		}
		let exemptions = effectiveExemptions()
		let clearableItems = state.snapshot.items
			.filter {
				$0.profileID == space.profileID
					&& $0.spaceID == targetSpaceID
					&& $0.section == .today
					&& $0.kind == .tab
					&& exemptions[$0.id]?.isProtectedFromClear != true
			}
			.sorted(by: WorkspaceSessionState.sortComparator)
		let clearableIDs = clearableItems.map(\.id)
		guard !clearableIDs.isEmpty else { return [] }
		let archived = archiveTodayBatch(
			in: targetSpaceID,
			itemIDs: clearableIDs,
			reason: .cleared,
			archivedAt: now()
		)
		if !archived.isEmpty {
			let archivedItems = clearableItems.filter { state.item(for: $0.id) == nil }
			if archivedItems.count == archived.count {
				undoStack.record(
					.clearedTodayTabs(
						spaceID: targetSpaceID,
						items: archivedItems,
						archiveIDs: archived.map(\.id)
					)
				)
			}
		}
		return archived
	}

	@discardableResult
	func tidyTodayTabs(in spaceID: UUID? = nil) -> TidyTabsResult? {
		guard let targetSpaceID = spaceID ?? state.activeSpace?.id else {
			return nil
		}
		let groups = TidyTabsOrganizer.organize(items: state.snapshot.items, spaceID: targetSpaceID)
		do {
			let result = try store.tidyTodayTabs(spaceID: targetSpaceID, groups: groups)
			try reloadSnapshot()
			if !result.createdFolderIDs.isEmpty {
				let folderSnapshots: [TidyFolderSnapshot] = result.createdFolderIDs.compactMap { folderID in
					guard let folderRecord = state.item(for: folderID) else { return nil }
					let childIDs = state.containerSiblings(
						profileID: folderRecord.profileID,
						section: .today,
						spaceID: targetSpaceID,
						parentFolderID: folderID
					).map(\.id)
					return TidyFolderSnapshot(folder: folderRecord, itemIDs: childIDs)
				}
				if folderSnapshots.count == result.createdFolderIDs.count {
					undoStack.record(
						.tidyTabs(
							spaceID: targetSpaceID,
							createdFolderIDs: result.createdFolderIDs,
							originalLocations: result.originalLocations,
							folderSnapshots: folderSnapshots
						)
					)
				}
			}
			refresh()
			return result
		} catch {
			reportStoreError(error, operation: "tidy today tabs")
			return nil
		}
	}

	@discardableResult
	func undoWorkspaceAction() -> Bool {
		undoStack.undo { entry in
			applyUndo(entry)
		}
	}

	@discardableResult
	func redoWorkspaceAction() -> Bool {
		undoStack.redo { entry in
			applyRedo(entry)
		}
	}

	private func applyUndo(_ entry: WorkspaceUndoEntry) -> Bool {
		switch entry {
		case let .closedTodayTab(item, archiveID, wasActive):
			guard let spaceID = item.spaceID, state.space(for: spaceID) != nil else { return false }
			do {
				try store.restoreSnapshotItems(
					[item],
					deletingArchiveIDs: [archiveID],
					setActiveItemID: wasActive ? item.id : nil,
					inSpaceID: wasActive ? spaceID : nil
				)
				try reloadSnapshot()
				if wasActive {
					activateItem(item.id)
				} else {
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo close today tab")
				return false
			}

		case let .unloadedPinnedOrFavorite(itemID, previousCurrentURL, wasActive):
			guard let item = state.item(for: itemID),
			      item.kind == .tab,
			      item.section == .favorite || item.section == .pinned else {
				return false
			}
			do {
				try store.updateNavigation(itemID: itemID, currentURL: previousCurrentURL, lastActiveAt: item.lastActiveAt)
				state.updateItemInMemory(itemID) { $0.currentURL = previousCurrentURL }
				if wasActive {
					activateItem(itemID)
				} else {
					refresh()
				}
				return true
			} catch {
				reportStoreError(error, operation: "undo unload pinned tab")
				return false
			}

		case let .movedItem(itemID, from, _, previousAnchorURL, _):
			return applyMoveUndoRedo(itemID: itemID, destination: from, anchorURL: previousAnchorURL)

		case let .renamedItem(itemID, oldTitle, _):
			guard state.item(for: itemID) != nil else { return false }
			do {
				try store.renameItem(itemID: itemID, customTitle: oldTitle)
				state.updateItemInMemory(itemID) { $0.customTitle = oldTitle }
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo rename item")
				return false
			}

		case let .renamedSpace(spaceID, oldName, _):
			guard var space = state.space(for: spaceID) else { return false }
			do {
				space.name = oldName
				try store.updateSpace(space)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo rename space")
				return false
			}

		case let .tidyTabs(spaceID, createdFolderIDs, originalLocations, _):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.undoTidyTabs(
					spaceID: spaceID,
					createdFolderIDs: createdFolderIDs,
					originalLocations: originalLocations
				)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo tidy tabs")
				return false
			}

		case let .clearedTodayTabs(spaceID, items, archiveIDs):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.restoreSnapshotItems(
					items,
					deletingArchiveIDs: archiveIDs,
					setActiveItemID: nil,
					inSpaceID: nil
				)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo clear today tabs")
				return false
			}

		case let .deletedSpace(space, items, wasActiveSpace):
			guard state.space(for: space.id) == nil else { return false }
			do {
				if wasActiveSpace {
					cancelContextMenu()
					if isAnyOmnibarOpen {
						commandBarDismiss()
					}
					if let prev = state.activeAttachedHandle {
						_ = api.pointee.tab_detach?(prev)
						state.activeAttachedHandle = nil
					}
				}
				try store.restoreDeletedSpace(space, items: items, setActive: wasActiveSpace)
				try reloadSnapshot()
				if wasActiveSpace, let restoredSpace = state.space(for: space.id) {
					activateSpaceContext(restoredSpace)
				}
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "undo delete space")
				return false
			}
		}
	}

	private func applyRedo(_ entry: WorkspaceUndoEntry) -> Bool {
		switch entry {
		case let .closedTodayTab(item, archiveID, _):
			return closeAndArchiveTodayItem(item.id, archiveID: archiveID) != nil

		case let .unloadedPinnedOrFavorite(itemID, _, _):
			return unloadPinnedOrFavoriteItem(itemID)

		case let .movedItem(itemID, _, to, _, newAnchorURL):
			return applyMoveUndoRedo(itemID: itemID, destination: to, anchorURL: newAnchorURL)

		case let .renamedItem(itemID, _, newTitle):
			guard state.item(for: itemID) != nil else { return false }
			do {
				try store.renameItem(itemID: itemID, customTitle: newTitle)
				state.updateItemInMemory(itemID) { $0.customTitle = newTitle }
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo rename item")
				return false
			}

		case let .renamedSpace(spaceID, _, newName):
			guard var space = state.space(for: spaceID) else { return false }
			do {
				space.name = newName
				try store.updateSpace(space)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo rename space")
				return false
			}

		case let .tidyTabs(spaceID, _, _, folderSnapshots):
			guard state.space(for: spaceID) != nil else { return false }
			do {
				try store.redoTidyTabs(
					spaceID: spaceID,
					folderRecords: folderSnapshots.map(\.folder),
					movedItemIDsByFolderID: folderSnapshots.map { ($0.folder.id, $0.itemIDs) }
				)
				try reloadSnapshot()
				refresh()
				return true
			} catch {
				reportStoreError(error, operation: "redo tidy tabs")
				return false
			}

		case let .clearedTodayTabs(spaceID, items, archiveIDs):
			guard state.space(for: spaceID) != nil else { return false }
			let pairs = zip(items, archiveIDs).filter { item, _ in state.item(for: item.id) != nil }
			let itemIDs = pairs.map { $0.0.id }
			guard !itemIDs.isEmpty else { return false }
			let archiveIDMap = Dictionary(uniqueKeysWithValues: pairs.map { ($0.0.id, $0.1) })
			let archived = archiveTodayBatch(
				in: spaceID,
				itemIDs: itemIDs,
				reason: .cleared,
				archivedAt: now(),
				archiveIDsByItemID: archiveIDMap
			)
			return !archived.isEmpty

		case let .deletedSpace(space, _, _):
			guard state.space(for: space.id) != nil else { return false }
			do {
				try deleteSpace(space.id)
				return true
			} catch {
				reportStoreError(error, operation: "redo delete space")
				return false
			}
		}
	}

	private func applyMoveUndoRedo(
		itemID: UUID,
		destination: ItemLocation,
		anchorURL: String?
	) -> Bool {
		guard let current = state.item(for: itemID), current.profileID == destination.profileID else {
			return false
		}
		let wasActiveInCurrentSpace = (state.activeSpace?.activeItemID == itemID
			|| (state.activeAttachedHandle != nil && state.tabHandles[itemID] == state.activeAttachedHandle))
			&& state.activeSpace?.profileID == current.profileID
		var resolvedParentID: UUID?
		if let targetParentID = destination.parentFolderID,
		   let parent = state.item(for: targetParentID),
		   parent.kind == .folder,
		   parent.profileID == destination.profileID,
		   parent.section == destination.section,
		   parent.spaceID == destination.spaceID {
			resolvedParentID = targetParentID
		}
		do {
			try store.moveItem(
				itemID: itemID,
				toSection: destination.section,
				spaceID: destination.spaceID,
				parentFolderID: resolvedParentID,
				index: destination.sortOrder
			)
			try store.setItemAnchorURL(itemID: itemID, anchorURL: anchorURL)
			try reloadSnapshot()
			if wasActiveInCurrentSpace,
			   let currentSpace = state.activeSpace,
			   (destination.section == .favorite || destination.spaceID == currentSpace.id) {
				try store.setActiveItem(spaceID: currentSpace.id, itemID: itemID)
				state.updateSpaceInMemory(currentSpace.id) { $0.activeItemID = itemID }
			}
			reconcileAttachmentAfterMove()
			refresh()
			return true
		} catch {
			reportStoreError(error, operation: "undo/redo move item")
			return false
		}
	}

	private func reconcileAttachmentAfterMove() {
		guard let attached = state.activeAttachedHandle else { return }
		guard let attachedItemID = state.itemIDsByTabHandle[attached],
		      let currentSpace = state.activeSpace,
		      currentSpace.activeItemID == attachedItemID,
		      let attachedItem = state.item(for: attachedItemID),
		      attachedItem.profileID == currentSpace.profileID,
		      attachedItem.section == .favorite || attachedItem.spaceID == currentSpace.id else {
			_ = api.pointee.tab_detach?(attached)
			state.activeAttachedHandle = nil
			return
		}
	}

	@discardableResult
	func restoreArchivedTab(_ archiveID: UUID) -> SidebarItemRecord? {
		do {
			let restored = try store.restoreArchivedItem(archiveID: archiveID)
			try reloadSnapshot()
			activateItem(restored.id)
			return state.item(for: restored.id) ?? restored
		} catch {
			reportStoreError(error, operation: "restore archived tab")
			return nil
		}
	}

	@discardableResult
	func reopenLastClosedTab() -> SidebarItemRecord? {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			return nil
		}
		do {
			guard let latest = try store.listArchives(profileID: profileID, limit: 1).first else {
				return nil
			}
			return restoreArchivedTab(latest.id)
		} catch {
			reportStoreError(error, operation: "reopen last closed tab")
			return nil
		}
	}

	func searchArchives(query: String, limit: Int = 20) -> [ArchiveRecord] {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
			return []
		}
		do {
			return try store.searchArchives(profileID: profileID, query: query, limit: limit)
		} catch {
			reportStoreError(error, operation: "search archives")
			return []
		}
	}

	func deleteArchive(_ archiveID: UUID) {
		do {
			try store.deleteArchive(archiveID: archiveID)
			try reloadSnapshot()
			refresh()
		} catch {
			reportStoreError(error, operation: "delete archive")
		}
	}

	func clearArchives() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		do {
			try store.clearArchives(profileID: profileID)
			try reloadSnapshot()
			refresh()
		} catch {
			reportStoreError(error, operation: "clear archives")
		}
	}

	// MARK: - Downloads

	func cancelDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_cancel?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "cancel download")
	}

	func pauseDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_pause?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "pause download")
	}

	func resumeDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state == .inProgress,
		      let sdkID = record.sdkDownloadID,
		      state.downloadRecordIDsBySDKID[sdkID] == id else {
			return
		}
		let status = api.pointee.download_resume?(sdkID) ?? RI_UNSUPPORTED
		report(status, operation: "resume download")
	}

	func revealDownloadInFinder(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      !record.targetPath.isEmpty,
		      FileManager.default.fileExists(atPath: record.targetPath) else {
			return
		}
		let url = URL(fileURLWithPath: record.targetPath)
		NSWorkspace.shared.activateFileViewerSelecting([url])
	}

	func openDownloadedFile(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      let url = record.finderDragURL else {
			return
		}
		NSWorkspace.shared.open(url)
	}

	func removeDownload(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }) else { return }
		if record.state == .inProgress {
			if let sdkID = record.sdkDownloadID, state.downloadRecordIDsBySDKID[sdkID] == id {
				state.markSDKDownloadRemoved(sdkID)
				cancelDownload(id)
				state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
		}
		let associatedTabID = state.downloadTabItemIDsByRecordID.removeValue(forKey: id)
		state.dismissedStackDownloadIDs.remove(id)
		do {
			try store.deleteDownload(id: id)
			state.snapshot.downloads.removeAll { $0.id == id }
			if let associatedTabID {
				syncDownloadExemption(forTabItemID: associatedTabID)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "remove download")
		}
	}

	func clearCompletedDownloads() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let clearedIDs = Set(
			state.snapshot.downloads
				.filter { $0.profileID == profileID && $0.state != .inProgress }
				.map(\.id)
		)
		do {
			try store.clearCompletedDownloads(profileID: profileID)
			state.snapshot.downloads.removeAll { clearedIDs.contains($0.id) }
			state.dismissedStackDownloadIDs.subtract(clearedIDs)
			for recordID in clearedIDs {
				state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
			}
			for (sdkID, recordID) in state.downloadRecordIDsBySDKID where clearedIDs.contains(recordID) {
				state.downloadRecordIDsBySDKID.removeValue(forKey: sdkID)
			}
			refresh()
		} catch {
			reportStoreError(error, operation: "clear completed downloads")
		}
	}

	func dismissDownloadFromStack(_ id: UUID) {
		guard let record = state.snapshot.downloads.first(where: { $0.id == id }),
		      record.state != .inProgress else {
			return
		}
		state.dismissedStackDownloadIDs.insert(id)
		refresh()
	}

	private func clearDownloadTabAssociations<S: Sequence>(forItemIDs itemIDs: S) where S.Element == UUID {
		let itemIDSet = Set(itemIDs)
		guard !itemIDSet.isEmpty else { return }
		for (recordID, tabID) in state.downloadTabItemIDsByRecordID where itemIDSet.contains(tabID) {
			state.downloadTabItemIDsByRecordID.removeValue(forKey: recordID)
		}
	}

	private func hasActiveDownload(forTabItemID itemID: UUID) -> Bool {
		let inProgressIDs = Set(
			state.snapshot.downloads
				.filter { $0.state == .inProgress }
				.map(\.id)
		)
		return state.downloadTabItemIDsByRecordID.contains { recordID, tabID in
			tabID == itemID && inProgressIDs.contains(recordID)
		}
	}

	private func syncDownloadExemption(forTabItemID itemID: UUID) {
		guard state.item(for: itemID) != nil else { return }
		let hasActive = hasActiveDownload(forTabItemID: itemID)
		var flags = tabExemptions[itemID] ?? TabExemptionFlags()
		if flags.hasActiveDownload != hasActive {
			flags.hasActiveDownload = hasActive
			setTabExemption(flags, for: itemID)
		}
	}

	private func archiveTodayBatch(
		in spaceID: UUID,
		itemIDs: [UUID],
		reason: ArchiveReason,
		archivedAt: Date,
		archiveIDsByItemID: [UUID: UUID] = [:]
	) -> [ArchiveRecord] {
		guard !itemIDs.isEmpty else { return [] }
		let spaceBefore = state.space(for: spaceID)
		let activeItemIDBefore = spaceBefore?.activeItemID

		var closableIDs: [UUID] = []
		closableIDs.reserveCapacity(itemIDs.count)
		var activeStageCleared = false

		for itemID in itemIDs {
			if let liveHandle = state.tabHandles[itemID] {
				if activeContextMenu?.tab == liveHandle {
					cancelContextMenu()
				}
				let wasAttached = (state.activeAttachedHandle == liveHandle)
				state.markIntentionalClose(liveHandle)
				let status = api.pointee.tab_close?(liveHandle) ?? RI_FAILED
				report(status, operation: "close archived today tab")
				guard status == RI_OK else {
					_ = state.consumeIntentionalClose(liveHandle)
					continue
				}
				scriptTracker.cancelRequests(forTabHandle: liveHandle)
				removeDevToolsTracking(for: liveHandle)
				state.tabHandles.removeValue(forKey: itemID)
				state.itemIDsByTabHandle.removeValue(forKey: liveHandle)
				state.liveTabStates.removeValue(forKey: itemID)
				state.pendingNavigations.removeValue(forKey: liveHandle)
				if wasAttached {
					state.activeAttachedHandle = nil
					activeStageCleared = true
				}
			}
			tabSleepManager.cancelProbe(for: itemID)
			recoveryMonitor.clearState(for: itemID)
			state.pendingScrollRestore.removeValue(forKey: itemID)
			for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
				state.pendingActivationItemIDs.removeValue(forKey: pid)
			}
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			tabExemptions.removeValue(forKey: itemID)
			clearDownloadTabAssociations(forItemIDs: [itemID])
			closableIDs.append(itemID)
		}

		guard !closableIDs.isEmpty else { return [] }
		let archivedSet = Set(closableIDs)
		let activeItemWasArchived = activeItemIDBefore.map { archivedSet.contains($0) } ?? false

		do {
			let archived = try store.archiveTodayItems(
				spaceID: spaceID,
				itemIDs: closableIDs,
				reason: reason,
				archivedAt: archivedAt,
				archiveIDsByItemID: archiveIDsByItemID
			)
			try reloadSnapshot()

			if (activeItemWasArchived || activeStageCleared),
			   let updatedSpace = state.space(for: spaceID) {
				let remainingLive = state.displayedTabItems(for: updatedSpace).first {
					state.tabHandles[$0.id] != nil
				}
				if let remainingLive {
					try store.setActiveItem(spaceID: spaceID, itemID: remainingLive.id)
					state.updateSpaceInMemory(spaceID) { $0.activeItemID = remainingLive.id }
					if state.activeSpace?.id == spaceID {
						if state.isProfileReady(remainingLive.profileID) {
							instantiateAndAttach(remainingLive)
						} else {
							state.pendingActivationItemIDs[remainingLive.profileID] = remainingLive.id
						}
					}
				} else {
					try store.setActiveItem(spaceID: spaceID, itemID: nil)
					state.updateSpaceInMemory(spaceID) { $0.activeItemID = nil }
				}
			}

			refresh()
			return archived
		} catch {
			reportStoreError(error, operation: "archive today batch")
			return []
		}
	}

	private func syncActiveTabExemption() {
		let activeID = state.activeItem?.id
		for key in Array(tabExemptions.keys) {
			guard var flags = tabExemptions[key] else { continue }
			let shouldBeActive = (key == activeID)
			if flags.isActiveTab != shouldBeActive {
				flags.isActiveTab = shouldBeActive
				if flags == TabExemptionFlags() {
					tabExemptions.removeValue(forKey: key)
				} else {
					tabExemptions[key] = flags
				}
			}
		}
		if let activeID {
			var flags = tabExemptions[activeID] ?? TabExemptionFlags()
			if !flags.isActiveTab {
				flags.isActiveTab = true
				tabExemptions[activeID] = flags
			}
		}
	}

	private func effectiveExemptions() -> [UUID: TabExemptionFlags] {
		syncActiveTabExemption()
		return tabExemptions
	}

	// MARK: - Internal Lifecycle Helpers

	private func report(_ status: ri_status, operation: String) {
		if status != RI_OK { NSLog("Riarc: %@ failed (%d)", operation, status.rawValue) }
	}

	private func reportStoreError(_ error: Error, operation: String) {
		NSLog("Riarc: %@ failed (%@)", operation, String(describing: error))
	}

	private func reloadSnapshot() throws {
		state.snapshot = try store.loadSnapshot()
	}

	private func openProfileIfNeeded(_ profileID: UUID) {
		guard state.profileHandles[profileID] == nil,
		      !state.openingProfileIDs.contains(profileID),
		      let profile = state.snapshot.profiles.first(where: { $0.id == profileID }) else {
			return
		}
		var handle: ri_handle = 0
		let status = profile.engineKey.withCString { api.pointee.profile_open?($0, &handle) ?? RI_FAILED }
		report(status, operation: "open profile")
		guard status == RI_OK, handle != 0 else { return }
		state.profileHandles[profileID] = handle
		state.profileIDsByHandle[handle] = profileID
		state.openingProfileIDs.insert(profileID)
	}

	private func activateSpaceContext(_ space: SpaceRecord) {
		openProfileIfNeeded(space.profileID)
		if state.isProfileReady(space.profileID) {
			hydrateDormantFavicons(for: space.profileID)
			if let activeItemID = space.activeItemID,
			   let item = state.item(for: activeItemID),
			   item.kind == .tab,
			   item.profileID == space.profileID,
			   item.section == .favorite || item.spaceID == space.id {
				instantiateAndAttach(item)
			}
		} else if let activeItemID = space.activeItemID {
			state.pendingActivationItemIDs[space.profileID] = activeItemID
		} else {
			state.pendingActivationItemIDs.removeValue(forKey: space.profileID)
		}
	}

	private func rollbackEngineAttachment(detachedHandle: ri_handle?, previousHandle: ri_handle?) {
		if let detachedHandle, detachedHandle != previousHandle {
			_ = api.pointee.tab_set_visible?(detachedHandle, 0)
			_ = api.pointee.tab_detach?(detachedHandle)
		}
		if let previousHandle {
			if state.activeAttachedHandle != previousHandle {
				let view = Unmanaged.passUnretained(layout.stage.webHostView).toOpaque()
				_ = api.pointee.tab_attach?(previousHandle, view)
				state.activeAttachedHandle = previousHandle
			}
			_ = api.pointee.tab_set_visible?(previousHandle, 1)
			_ = api.pointee.tab_focus?(previousHandle)
		} else {
			state.activeAttachedHandle = nil
		}
	}

	private func switchEngineToLiveHandle(_ nextHandle: ri_handle) {
		let prev = state.activeAttachedHandle
		if prev == nextHandle {
			_ = api.pointee.tab_set_visible?(nextHandle, 1)
			_ = api.pointee.tab_focus?(nextHandle)
			return
		}
		if let prev {
			_ = api.pointee.tab_set_visible?(prev, 0)
		}
		state.activeAttachedHandle = nextHandle
		let view = Unmanaged.passUnretained(layout.stage.webHostView).toOpaque()
		report(api.pointee.tab_attach?(nextHandle, view) ?? RI_FAILED, operation: "attach tab")
		_ = api.pointee.tab_set_visible?(nextHandle, 1)
		_ = api.pointee.tab_focus?(nextHandle)
		if let prev {
			_ = api.pointee.tab_detach?(prev)
		}
	}

	@discardableResult
	private func instantiateAndAttach(_ item: SidebarItemRecord) -> Bool {
		var handle = state.tabHandles[item.id]
		if handle == nil {
			guard let profileHandle = state.profileHandles[item.profileID] else { return false }
			let wasSleeping = item.isSleeping
			let savedScroll = item.savedScrollPosition
			let targetURL = (item.effectiveURL?.isEmpty == false) ? item.effectiveURL! : "about:blank"

			if wasSleeping {
				do {
					try store.setTabSleeping(itemID: item.id, isSleeping: false, savedScroll: savedScroll)
					state.updateItemInMemory(item.id) { $0.isSleeping = false }
				} catch {
					reportStoreError(error, operation: "clear sleeping state on wake")
				}
			}

			var newHandle: ri_handle = 0
			let status: ri_status
			if wasSleeping && targetURL != "about:blank" && api.pointee.tab_navigate != nil {
				status = "about:blank".withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
				if status == RI_OK && newHandle != 0 {
					let navStatus = targetURL.withCString { api.pointee.tab_navigate?(newHandle, $0) ?? RI_FAILED }
					report(navStatus, operation: "navigate woken sleeping tab")
				}
			} else {
				status = targetURL.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
			}
			report(status, operation: "create tab")
			guard status == RI_OK, newHandle != 0 else { return false }

			if wasSleeping, let savedScroll {
				state.pendingScrollRestore[item.id] = savedScroll
			}

			state.tabHandles[item.id] = newHandle
			state.itemIDsByTabHandle[newHandle] = item.id
			state.liveTabStates[item.id] = LiveTabRuntimeState(itemID: item.id, profileID: item.profileID, handle: newHandle)
			state.pendingNavigations[newHandle] = targetURL
			handle = newHandle
		}
		guard let liveHandle = handle else { return false }
		switchEngineToLiveHandle(liveHandle)
		return true
	}

	private func closeLiveHandleOnly(for itemID: UUID, clearRecoveryState: Bool = true) {
		guard let handle = state.tabHandles.removeValue(forKey: itemID) else {
			tabSleepManager.cancelProbe(for: itemID)
			if clearRecoveryState {
				recoveryMonitor.clearState(for: itemID)
			}
			state.pendingScrollRestore.removeValue(forKey: itemID)
			return
		}
		if activeContextMenu?.tab == handle {
			cancelContextMenu()
		}
		if state.activeAttachedHandle == handle {
			state.activeAttachedHandle = nil
		}
		removeDevToolsTracking(for: handle)
		state.markIntentionalClose(handle)
		let status = api.pointee.tab_close?(handle) ?? RI_FAILED
		if status != RI_OK {
			_ = state.consumeIntentionalClose(handle)
		}
		scriptTracker.cancelRequests(forTabHandle: handle)
		tabSleepManager.cancelProbe(for: itemID)
		if clearRecoveryState {
			recoveryMonitor.clearState(for: itemID)
		}
		state.pendingScrollRestore.removeValue(forKey: itemID)
		state.itemIDsByTabHandle.removeValue(forKey: handle)
		state.liveTabStates.removeValue(forKey: itemID)
		state.pendingNavigations.removeValue(forKey: handle)
	}

	private func hydrateDormantFavicons(for profileID: UUID) {
		guard let favStore = state.faviconStores[profileID] else { return }
		let candidates = state.snapshot.items.filter {
			$0.profileID == profileID && $0.kind == .tab && ($0.section == .favorite || $0.section == .pinned)
		}
		var updatedSync = false
		var isBatching = true
		for item in candidates {
			guard state.faviconImagesByItemID[item.id] == nil,
			      let pageURL = item.effectiveURL,
			      !pageURL.isEmpty,
			      pageURL != "about:blank",
			      let key = FaviconStore.canonicalURL(pageURL) else { continue }
			if let image = favStore.image(forPageURL: key) {
				state.faviconImagesByItemID[item.id] = image
				updatedSync = true
				continue
			}
			let itemID = item.id
			favStore.requestImage(forPageURL: key) { [weak self] image in
				guard let self, let image else { return }
				guard let current = self.state.item(for: itemID),
				      let currentURL = current.effectiveURL,
				      FaviconStore.canonicalURL(currentURL) == key else { return }
				self.state.faviconImagesByItemID[itemID] = image
				if isBatching {
					updatedSync = true
				} else {
					self.refresh()
				}
			}
		}
		isBatching = false
		if updatedSync {
			refresh()
		}
	}

	private func refresh() {
		syncActiveTabExemption()
		let space = state.activeSpace
		let activeItem = state.activeItem
		let activeItemID = activeItem?.id
		let activeHandle = activeItemID.flatMap { state.tabHandles[$0] }

		let hasActiveTab = (activeHandle != nil)
		if lastAppliedHasActiveTab != hasActiveTab || layout.presentation.hasActiveTab != hasActiveTab {
			var p = layout.presentation
			p.hasActiveTab = hasActiveTab
			layout.apply(p)
			lastAppliedHasActiveTab = hasActiveTab
		}

		let targetTheme = space?.theme ?? .default
		if lastAppliedSpaceTheme != targetTheme {
			layout.applyTheme(targetTheme, animated: true)
			lastAppliedSpaceTheme = targetTheme
		}

		let focusTarget: CommandBarFocusTarget
		if !layout.commandBar.isHidden {
			focusTarget = layout.commandBar.model.newTab ? .newTab : .activeTab
		} else {
			focusTarget = .none
		}

		let sidebarSnapshot = state.sidebarSnapshot(
			animated: true,
			recoveryStates: recoveryMonitor.nonHealthyStates,
			canUndoWorkspace: undoStack.canUndo,
			undoActionName: undoStack.undoActionName,
			commandBarFocusTarget: focusTarget
		)
		layout.sidebar.update(sidebarSnapshot)
		syncStageOverlays()
	}

	private func syncStageOverlays() {
		syncRecoveryOverlay()
		if let activeID = state.activeItem?.id, state.tabHandles[activeID] != nil {
			let runtime = state.liveTabStates[activeID]
			let isHealthy = recoveryMonitor.state(for: activeID) == .healthy
			layout.stage.setPermissionPrompt(runtime?.pendingPermissions.first)
			layout.stage.setFindState(isHealthy ? (runtime?.findState ?? TabFindState()) : TabFindState())
		} else {
			layout.stage.setPermissionPrompt(nil)
			layout.stage.setFindState(TabFindState())
		}
	}

	private func syncRecoveryOverlay() {
		if let activeID = state.activeItem?.id,
		   state.tabHandles[activeID] != nil || recoveryMonitor.state(for: activeID) != .healthy {
			layout.stage.setRecoveryState(recoveryMonitor.state(for: activeID))
		} else {
			layout.stage.setRecoveryState(.healthy)
		}
	}

	// MARK: - Tab Browsing Controls

	func toggleMuteItem(_ itemID: UUID) {
		guard let handle = state.tabHandles[itemID] else { return }
		var currentMuted: Int32 = (state.liveTabStates[itemID]?.isMuted == true) ? 1 : 0
		if let queryMuted = api.pointee.tab_is_muted {
			var queried: Int32 = 0
			if queryMuted(handle, &queried) == RI_OK {
				currentMuted = queried
			}
		}
		let nextMuted: Int32 = (currentMuted != 0) ? 0 : 1
		let status = api.pointee.tab_set_muted?(handle, nextMuted) ?? RI_UNSUPPORTED
		report(status, operation: "set tab muted")
		guard status == RI_OK else { return }
		state.liveTabStates[itemID]?.isMuted = (nextMuted != 0)
		refresh()
	}

	func openFindBar() {
		guard let activeID = state.activeItem?.id,
		      state.tabHandles[activeID] != nil,
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		state.liveTabStates[activeID]?.findState.isVisible = true
		layout.stage.findModel.pendingFocusRequest = true
		syncStageOverlays()
		layout.stage.focusFindBar()
	}

	func findInActiveTab(query: String, forward: Bool = true, matchCase: Bool = false, findNext: Bool = false) {
		guard let activeID = state.activeItem?.id,
		      let handle = state.tabHandles[activeID],
		      recoveryMonitor.state(for: activeID) == .healthy else { return }
		var findState = state.liveTabStates[activeID]?.findState ?? TabFindState()
		findState.isVisible = true
		findState.query = query
		findState.matchCase = matchCase
		if query.isEmpty {
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
			_ = api.pointee.tab_stop_find?(handle, 1)
			syncStageOverlays()
			return
		}
		findState.isSearching = true
		state.liveTabStates[activeID]?.findState = findState
		let status = query.withCString {
			api.pointee.tab_find?(handle, $0, forward ? 1 : 0, matchCase ? 1 : 0, findNext ? 1 : 0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "find in page")
		syncStageOverlays()
	}

	func stopFindInActiveTab(clearSelection: Bool = true) {
		guard let activeID = state.activeItem?.id, let handle = state.tabHandles[activeID] else { return }
		_ = api.pointee.tab_stop_find?(handle, clearSelection ? 1 : 0)
		if var findState = state.liveTabStates[activeID]?.findState {
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
		}
		syncStageOverlays()
	}

	func dismissFindBar() {
		guard let activeID = state.activeItem?.id, let handle = state.tabHandles[activeID] else {
			layout.stage.setFindState(TabFindState())
			return
		}
		_ = api.pointee.tab_stop_find?(handle, 1)
		if var findState = state.liveTabStates[activeID]?.findState {
			findState.isVisible = false
			findState.numberOfMatches = 0
			findState.activeMatchOrdinal = 0
			findState.isSearching = false
			state.liveTabStates[activeID]?.findState = findState
		}
		syncStageOverlays()
		if state.activeAttachedHandle == handle {
			_ = api.pointee.tab_focus?(handle)
		}
	}

	private func currentZoomFactor(for itemID: UUID) -> Double {
		if let handle = state.tabHandles[itemID], let getZoom = api.pointee.tab_get_zoom {
			var queried = 0.0
			if getZoom(handle, &queried) == RI_OK, queried.isFinite, queried > 0 {
				return queried
			}
		}
		return state.liveTabStates[itemID]?.zoomFactor ?? 1.0
	}

	func zoomInActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabHandles[activeID] != nil else { return }
		let current = currentZoomFactor(for: activeID)
		let epsilon = 0.001
		let next = Self.zoomSteps.first(where: { $0 > current + epsilon }) ?? Self.zoomSteps.last!
		setZoomActiveTab(next)
	}

	func zoomOutActiveTab() {
		guard let activeID = state.activeItem?.id, state.tabHandles[activeID] != nil else { return }
		let current = currentZoomFactor(for: activeID)
		let epsilon = 0.001
		let prev = Self.zoomSteps.last(where: { $0 < current - epsilon }) ?? Self.zoomSteps.first!
		setZoomActiveTab(prev)
	}

	func resetZoomActiveTab() {
		setZoomActiveTab(1.0)
	}

	func setZoomActiveTab(_ factor: Double) {
		guard factor.isFinite, factor > 0,
		      let activeID = state.activeItem?.id,
		      let handle = state.tabHandles[activeID] else { return }
		let status = api.pointee.tab_set_zoom?(handle, factor) ?? RI_UNSUPPORTED
		report(status, operation: "set tab zoom")
		guard status == RI_OK else { return }
		state.liveTabStates[activeID]?.zoomFactor = factor
		refresh()
	}

	func respondToPermission(requestID: UInt64, decision: ri_permission_decision) {
		var matchedItemID: UUID?
		var matchedPrompt: PendingPermissionPrompt?
		for (itemID, var runtime) in state.liveTabStates {
			if let index = runtime.pendingPermissions.firstIndex(where: { $0.requestID == requestID }) {
				matchedPrompt = runtime.pendingPermissions.remove(at: index)
				state.liveTabStates[itemID] = runtime
				matchedItemID = itemID
				break
			}
		}
		let status = api.pointee.tab_respond_permission?(requestID, decision) ?? RI_UNSUPPORTED
		if status != RI_INVALID_HANDLE {
			report(status, operation: "respond to permission")
		}
		if let prompt = matchedPrompt,
		   let itemID = matchedItemID,
		   let item = state.item(for: itemID),
		   decision == RI_PERMISSION_ALLOW_PERSISTENT || decision == RI_PERMISSION_DENY {
			let normalizedOrigin = URLCleaner.normalizedOrigin(for: prompt.origin)
				?? prompt.origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if !normalizedOrigin.isEmpty {
				do {
					try store.upsertSitePermission(
						profileID: item.profileID,
						origin: normalizedOrigin,
						permissionType: prompt.permissionType,
						decision: Int32(decision.rawValue),
						updatedAt: now()
					)
					state.snapshot.sitePermissions = try store.listAllSitePermissions()
					refresh()
				} catch {
					reportStoreError(error, operation: "persist site permission")
				}
			}
		}
		if matchedItemID == state.activeItem?.id || status == RI_INVALID_HANDLE {
			syncStageOverlays()
		}
	}

	func printActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = "Print".withCString {
			api.pointee.tab_execute_edit_command?(handle, $0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "print tab")
	}

	func toggleDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		if devToolsOpenTabs.contains(handle) {
			closeDevToolsForActiveTab()
		} else {
			showDevToolsForActiveTab()
		}
	}

	func showDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = performDevToolsOpen(for: handle) {
			api.pointee.tab_show_devtools?(handle, 1) ?? RI_UNSUPPORTED
		}
		report(status, operation: "show devtools")
	}

	func closeDevToolsForActiveTab() {
		guard let handle = state.activeAttachedHandle else { return }
		let status = api.pointee.tab_close_devtools?(handle) ?? RI_UNSUPPORTED
		report(status, operation: "close devtools")
		if status == RI_OK {
			removeDevToolsTracking(for: handle)
			updateMainMenuValidation()
		}
	}

	func inspectElementInActiveTab(x: Int32, y: Int32) {
		guard let handle = state.activeAttachedHandle else { return }
		let status = performDevToolsOpen(for: handle) {
			api.pointee.tab_inspect_element_at?(handle, x, y) ?? RI_UNSUPPORTED
		}
		report(status, operation: "inspect element")
	}

	private func performDevToolsOpen(for handle: ri_handle, action: () -> ri_status) -> ri_status {
		let windowsBefore = Set((NSApp?.windows ?? []).map(ObjectIdentifier.init))
		let status = action()
		guard status == RI_OK else { return status }
		devToolsOpenTabs.insert(handle)
		let newWindows = (NSApp?.windows ?? []).filter {
			$0 !== window && !windowsBefore.contains(ObjectIdentifier($0))
		}
		if !newWindows.isEmpty {
			observeDevToolsWindows(newWindows, for: handle)
		}
		updateMainMenuValidation()
		return status
	}

	private func observeDevToolsWindows(_ devToolsWindows: [NSWindow], for handle: ri_handle) {
		var observations = devToolsWindowObservations[handle] ?? []
		for devToolsWindow in devToolsWindows {
			let windowID = ObjectIdentifier(devToolsWindow)
			guard !observations.contains(where: { $0.windowID == windowID }) else { continue }
			let observer = NotificationCenter.default.addObserver(
				forName: NSWindow.willCloseNotification,
				object: devToolsWindow,
				queue: nil
			) { [weak self] _ in
				guard let self else { return }
				if Thread.isMainThread {
					self.handleDevToolsWindowWillClose(windowID: windowID, for: handle)
				} else {
					DispatchQueue.main.async {
						self.handleDevToolsWindowWillClose(windowID: windowID, for: handle)
					}
				}
			}
			observations.append(DevToolsWindowObservation(windowID: windowID, observer: observer))
		}
		devToolsWindowObservations[handle] = observations
	}

	private func handleDevToolsWindowWillClose(windowID: ObjectIdentifier, for handle: ri_handle) {
		guard var observations = devToolsWindowObservations[handle] else { return }
		observations.removeAll { observation in
			guard observation.windowID == windowID else { return false }
			NotificationCenter.default.removeObserver(observation.observer)
			return true
		}
		if observations.isEmpty {
			devToolsWindowObservations.removeValue(forKey: handle)
			devToolsOpenTabs.remove(handle)
			updateMainMenuValidation()
		} else {
			devToolsWindowObservations[handle] = observations
		}
	}

	private func removeDevToolsTracking(for handle: ri_handle) {
		devToolsOpenTabs.remove(handle)
		if let observations = devToolsWindowObservations.removeValue(forKey: handle) {
			for observation in observations {
				NotificationCenter.default.removeObserver(observation.observer)
			}
		}
	}

	private func updateMainMenuValidation() {
		NSApp?.mainMenu?.items.compactMap(\.submenu).forEach { $0.update() }
	}

	func copyCleanURLForActiveTab() {
		guard let url = state.activeItem?.effectiveURL, !url.isEmpty else { return }
		let cleaned = URLCleaner.clean(url)
		copyTextToPasteboard(cleaned)
		state.copiedCleanURLToken &+= 1
		layout.showToast("Copied Current URL")
		refresh()
	}

	func showHistoryView() {
		state.historyPresentationToken &+= 1
		refresh()
	}

	func showDownloadsView() {
		state.downloadsPresentationToken &+= 1
		refresh()
	}

	func openLibraryView() {
		state.libraryPresentationToken &+= 1
		refresh()
	}

	func removePinnedItem(_ itemID: UUID) {
		guard let item = state.item(for: itemID),
		      item.kind == .tab,
		      item.section == .pinned else {
			return
		}
		if state.tabHandles[itemID] != nil {
			guard unloadPinnedOrFavoriteItem(itemID) else { return }
		}
		for (pid, pendingID) in state.pendingActivationItemIDs where pendingID == itemID {
			state.pendingActivationItemIDs.removeValue(forKey: pid)
		}
		tabSleepManager.cancelProbe(for: itemID)
		recoveryMonitor.clearState(for: itemID)
		state.pendingScrollRestore.removeValue(forKey: itemID)
		clearDownloadTabAssociations(forItemIDs: [itemID])
		do {
			try store.deleteItem(itemID: itemID)
			state.faviconImagesByItemID.removeValue(forKey: itemID)
			tabExemptions.removeValue(forKey: itemID)
			try reloadSnapshot()
			refresh()
		} catch {
			reportStoreError(error, operation: "remove pinned item")
		}
	}

	func setSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			try store.upsertSitePermission(
				profileID: profileID,
				origin: normalizedOrigin,
				permissionType: permissionType,
				decision: decision,
				updatedAt: now()
			)
			state.snapshot.sitePermissions = try store.listAllSitePermissions()
			refresh()
		} catch {
			reportStoreError(error, operation: "set site permission")
		}
	}

	func resetSitePermission(origin: String, permissionType: Int32) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			try store.deleteSitePermission(
				profileID: profileID,
				origin: normalizedOrigin,
				permissionType: permissionType
			)
			state.snapshot.sitePermissions = try store.listAllSitePermissions()
			refresh()
		} catch {
			reportStoreError(error, operation: "reset site permission")
		}
	}

	func toggleBoostEnabled(_ boostID: UUID) {
		guard let index = state.snapshot.boosts.firstIndex(where: { $0.id == boostID }) else { return }
		let nextEnabled = !state.snapshot.boosts[index].isEnabled
		do {
			try store.setBoostEnabled(boostID: boostID, isEnabled: nextEnabled)
			state.snapshot.boosts[index].isEnabled = nextEnabled
			refresh()
		} catch {
			reportStoreError(error, operation: "toggle boost")
		}
	}

	func clearSiteData(origin: String) {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		let normalizedOrigin = URLCleaner.normalizedOrigin(for: origin)
			?? origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !normalizedOrigin.isEmpty else { return }
		do {
			try store.deleteOriginHistory(profileID: profileID, origin: normalizedOrigin)
			try store.deleteOriginPermissions(profileID: profileID, origin: normalizedOrigin)
			state.snapshot.historyEntries = try store.listHistoryEntries()
			state.snapshot.sitePermissions = try store.listAllSitePermissions()
		} catch {
			reportStoreError(error, operation: "clear site data")
			return
		}

		let clearStorageScript = "try{localStorage.clear();sessionStorage.clear();}catch(e){}"
		for itemID in state.tabHandles.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
			guard let handle = state.tabHandles[itemID],
			      let item = state.item(for: itemID),
			      item.profileID == profileID,
			      let itemURL = item.effectiveURL,
			      URLCleaner.normalizedOrigin(for: itemURL) == normalizedOrigin else {
				continue
			}
			let zoomStatus = api.pointee.tab_set_zoom?(handle, 1.0) ?? RI_UNSUPPORTED
			if zoomStatus == RI_OK {
				state.liveTabStates[itemID]?.zoomFactor = 1.0
			}
			_ = evaluateJavaScript(tabHandle: handle, itemID: itemID, script: clearStorageScript) { _ in }
		}
		refresh()
	}

	func openHistoryURL(_ url: String) {
		let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let profile = state.activeProfile ?? state.snapshot.profiles.first,
		      let profileHandle = state.profileHandles[profile.id] else { return }
		let matchingTitle = state.snapshot.historyEntries.first {
			$0.profileID == profile.id && $0.url == trimmed
		}?.title
		let title = (matchingTitle?.isEmpty == false) ? matchingTitle! : trimmed
		var newHandle: ri_handle = 0
		let status = trimmed.withCString { api.pointee.tab_create?(profileHandle, $0, &newHandle) ?? RI_FAILED }
		report(status, operation: "open history URL")
		guard status == RI_OK, newHandle != 0 else { return }
		insertTodayTab(
			handle: newHandle,
			profileID: profile.id,
			sourceItem: nil,
			url: trimmed,
			title: title,
			insertAtTopByDefault: true,
			inBackground: false
		)
	}

	func deleteHistoryEntry(_ id: UUID) {
		do {
			try store.deleteHistoryEntry(id: id)
			state.snapshot.historyEntries = try store.listHistoryEntries()
			refresh()
		} catch {
			reportStoreError(error, operation: "delete history entry")
		}
	}

	func clearHistory() {
		guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else { return }
		do {
			try store.clearHistory(profileID: profileID)
			state.snapshot.historyEntries = try store.listHistoryEntries()
			refresh()
		} catch {
			reportStoreError(error, operation: "clear history")
		}
	}

	static func shouldRecordHistoryURL(_ rawURL: String) -> Bool {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let components = URLComponents(string: trimmed),
		      let scheme = components.scheme?.lowercased() else {
			return false
		}
		if scheme == "http" || scheme == "https" {
			return !(components.host ?? "").isEmpty
		}
		return scheme == "file"
	}

	private func evaluateJavaScript(
		tabHandle: ri_handle,
		itemID: UUID,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> (requestID: UInt64, status: ri_status) {
		guard let evaluate = api.pointee.tab_evaluate_javascript else {
			return (0, RI_UNSUPPORTED)
		}
		let requestID = scriptTracker.allocateRequestID()
		scriptTracker.register(
			requestID: requestID,
			itemID: itemID,
			tabHandle: tabHandle,
			completion: completion
		)
		let status = script.withCString { evaluate(tabHandle, requestID, $0) }
		if status != RI_OK {
			scriptTracker.failPendingIfPresent(requestID: requestID, code: Int32(status.rawValue))
		}
		return (requestID, status)
	}

	private func insertTodayTab(
		handle: ri_handle,
		profileID: UUID,
		sourceItem: SidebarItemRecord?,
		url: String?,
		title: String,
		insertAtTopByDefault: Bool,
		inBackground: Bool
	) {
		guard let targetSpace = sourceItem?.spaceID.flatMap({ state.space(for: $0) }) ?? state.firstSpace(forProfile: profileID) else {
			return
		}
		let normalizedURL: String? = (url?.isEmpty == false) ? url : nil
		let targetParentFolderID: UUID?
		let targetIndex: Int?

		if let sourceItem, sourceItem.spaceID == targetSpace.id, sourceItem.section == .today {
			targetParentFolderID = sourceItem.parentFolderID
			let siblings = state.containerSiblings(
				profileID: profileID,
				section: .today,
				spaceID: targetSpace.id,
				parentFolderID: targetParentFolderID
			)
			if let sourcePos = siblings.firstIndex(where: { $0.id == sourceItem.id }) {
				targetIndex = sourcePos + 1
			} else {
				targetIndex = siblings.count
			}
		} else if let sourceItem, sourceItem.section == .favorite || sourceItem.section == .pinned {
			targetParentFolderID = nil
			targetIndex = 0
		} else if insertAtTopByDefault {
			targetParentFolderID = nil
			targetIndex = 0
		} else {
			targetParentFolderID = nil
			targetIndex = nil
		}

		let siblings = state.containerSiblings(
			profileID: profileID,
			section: .today,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID
		)
		let createdAt = now()
		let item = SidebarItemRecord(
			profileID: profileID,
			spaceID: targetSpace.id,
			parentFolderID: targetParentFolderID,
			section: .today,
			kind: .tab,
			title: title,
			anchorURL: nil,
			currentURL: normalizedURL,
			sortOrder: siblings.count,
			createdAt: createdAt,
			lastActiveAt: createdAt
		)

		do {
			try store.insertItem(item)
			if let targetIndex {
				try store.moveItem(
					itemID: item.id,
					toSection: .today,
					spaceID: targetSpace.id,
					parentFolderID: targetParentFolderID,
					index: targetIndex
				)
			}
			try reloadSnapshot()
		} catch {
			reportStoreError(error, operation: "insert today tab")
			return
		}

		state.tabHandles[item.id] = handle
		state.itemIDsByTabHandle[handle] = item.id
		state.liveTabStates[item.id] = LiveTabRuntimeState(itemID: item.id, profileID: profileID, handle: handle)
		if let normalizedURL {
			state.pendingNavigations[handle] = normalizedURL
		}

		if !inBackground {
			if state.activeSpace?.id == targetSpace.id {
				activateItem(item.id)
				return
			} else {
				do {
					try store.setActiveItem(spaceID: targetSpace.id, itemID: item.id)
					state.updateSpaceInMemory(targetSpace.id) { $0.activeItemID = item.id }
				} catch {
					reportStoreError(error, operation: "set background space active item")
				}
			}
		}
		refresh()
	}

	// MARK: - Command Bar

	private var isAnyOmnibarOpen: Bool {
		!layout.commandBar.isHidden || !layout.inlineURLBar.isHidden
	}

	private var activeOmnibarQueryText: String {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.queryText : layout.commandBar.queryText
	}

	private var activeOmnibarSelectedSuggestion: Int {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.selectedSuggestion : layout.commandBar.selectedSuggestion
	}

	private var activeOmnibarHasExplicitSelection: Bool {
		activeOmnibarSurface == .inlineURLBar ? layout.inlineURLBar.hasExplicitSelection : layout.commandBar.hasExplicitSelection
	}

	private func updateActiveOmnibarSuggestions(
		_ suggestions: [CommandBarSuggestion],
		selectedIndex: Int,
		preserveExplicitSelection: Bool
	) {
		switch activeOmnibarSurface {
		case .commandBar:
			layout.commandBar.updateSuggestions(
				suggestions,
				selectedIndex: selectedIndex,
				preserveExplicitSelection: preserveExplicitSelection
			)
		case .inlineURLBar:
			layout.inlineURLBar.updateSuggestions(
				suggestions,
				selectedIndex: selectedIndex,
				preserveExplicitSelection: preserveExplicitSelection
			)
		}
	}

	private func markActiveOmnibarPending() {
		switch activeOmnibarSurface {
		case .commandBar:
			layout.commandBar.markSuggestionsPending()
		case .inlineURLBar:
			layout.inlineURLBar.markSuggestionsPending()
		}
	}

	private func setActiveOmnibarFavicon(_ image: NSImage?, for key: String) {
		if !layout.commandBar.isHidden {
			layout.commandBar.setFavicon(image, for: key)
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.setFavicon(image, for: key)
		}
	}

	private func clearCommandBarState(resetModel: Bool = true) {
		pendingSubmit = nil
		omnibarResultsDone = false
		snapshotGeneration = 0
		presentedQueryID = nil
		lastCommandBarQueryText = ""
		commandBarEntries = []
		commandBarEntryKeys = []
		currentArchiveMatches = []
		if resetModel {
			layout.commandBar.model.reset()
			layout.inlineURLBar.model.reset()
		}
	}

	func commandBarChanged(_ text: String, cursorUTF8: Int) {
		clearCommandBarState(resetModel: false)
		queryID += 1
		lastCommandBarQueryText = text

		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			presentZeroQueryEntries()
		} else {
			currentArchiveMatches = searchArchives(query: trimmed, limit: 4)
			presentCommandBarEntries(omnibarCandidates: [], omnibarDone: false)
		}

		guard state.isActiveProfileReady, let omnibar = state.activeOmnibarHandle else { return }
		let status = text.withCString {
			api.pointee.omnibar_query?(omnibar, queryID, $0, cursorUTF8, state.activeAttachedHandle ?? 0) ?? RI_UNSUPPORTED
		}
		report(status, operation: "query omnibar")
	}

	func commandBarSubmit(_ text: String, newTab: Bool) {
		guard state.isActiveProfileReady,
		      let activeSpace = state.activeSpace else { return }
		let selected = activeOmnibarSelectedSuggestion
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty && !commandBarEntries.indices.contains(selected) {
			return
		}
		guard presentedQueryID == queryID,
		      commandBarEntries.indices.contains(selected),
		      omnibarResultsDone || activeOmnibarHasExplicitSelection || state.omnibarHandles[activeSpace.profileID] == nil else {
			if state.omnibarHandles[activeSpace.profileID] != nil {
				pendingSubmit = newTab
			}
			return
		}

		switch commandBarEntries[selected] {
		case .switchToTab(let itemID, _, _):
			commandBarDismiss()
			activateItem(itemID)
		case .action(let command, _):
			commandBarDismiss()
			perform(command)
		case .archive(let archiveID, _, _):
			_ = restoreArchivedTab(archiveID)
			commandBarDismiss()
		case .omnibar(let candidate, let candidateURL, let candidateTitle):
			guard let omnibar = state.omnibarHandles[activeSpace.profileID] else { return }
			var handle: ri_handle = 0
			let createNewTab = newTab || state.activeAttachedHandle == nil
			let target: ri_handle = createNewTab ? 0 : (state.activeAttachedHandle ?? 0)
			let status = api.pointee.omnibar_accept?(omnibar, snapshotGeneration, candidate, target, &handle) ?? RI_UNSUPPORTED
			report(status, operation: "accept omnibar candidate")
			guard status == RI_OK else { return }

			let resolvedHandle = handle != 0 ? handle : target
			if createNewTab {
				insertTodayTab(
					handle: resolvedHandle,
					profileID: activeSpace.profileID,
					sourceItem: nil,
					url: candidateURL.isEmpty ? nil : candidateURL,
					title: candidateTitle.isEmpty ? text : candidateTitle,
					insertAtTopByDefault: true,
					inBackground: false
				)
			} else if !candidateURL.isEmpty {
				state.pendingNavigations[resolvedHandle] = candidateURL
			}
			commandBarDismiss()
		}
	}

	func commandBarDismiss() {
		clearCommandBarState()
		queryID += 1
		if let omnibar = state.activeOmnibarHandle {
			_ = api.pointee.omnibar_cancel?(omnibar)
		}
		layout.commandBar.isHidden = true
		layout.inlineURLBar.isHidden = true
		if let attached = state.activeAttachedHandle {
			_ = api.pointee.tab_focus?(attached)
		}
		refresh()
	}

	fileprivate func receiveCompletion(_ snapshot: ri_omnibar_snapshot) {
		guard snapshot.session == state.activeOmnibarHandle,
		      snapshot.request_id == queryID,
		      snapshot.generation > snapshotGeneration,
		      isAnyOmnibarOpen else { return }
		snapshotGeneration = snapshot.generation
		let candidates = snapshot.candidates.map { Array(UnsafeBufferPointer(start: $0, count: snapshot.count)) } ?? []
		if lastCommandBarQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			omnibarResultsDone = true
			if !candidates.isEmpty {
				presentZeroQueryEntries(omnibarCandidates: candidates)
			}
			if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
				pendingSubmit = nil
				commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
			} else if snapshot.done != 0 && commandBarEntries.isEmpty {
				pendingSubmit = nil
			}
			return
		}
		if candidates.isEmpty && snapshot.done == 0 {
			if currentArchiveMatches.isEmpty {
				commandBarEntries = []
				commandBarEntryKeys = []
				presentedQueryID = nil
				markActiveOmnibarPending()
			}
			return
		}
		omnibarResultsDone = true
		presentCommandBarEntries(omnibarCandidates: candidates, omnibarDone: snapshot.done != 0)
		if let newTab = pendingSubmit, !commandBarEntries.isEmpty {
			pendingSubmit = nil
			commandBarSubmit(activeOmnibarQueryText, newTab: newTab)
		} else if snapshot.done != 0 && commandBarEntries.isEmpty {
			pendingSubmit = nil
		}
	}

	private func presentZeroQueryEntries(omnibarCandidates: [ri_omnibar_candidate] = []) {
		let previousIndex = activeOmnibarSelectedSuggestion
		let hadExplicitSelection = presentedQueryID == queryID && activeOmnibarHasExplicitSelection
		let selectedKey = hadExplicitSelection && commandBarEntryKeys.indices.contains(previousIndex)
			? commandBarEntryKeys[previousIndex]
			: nil

		var entries: [CommandBarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var includedItemIDs = Set<UUID>()
		var seenURLs = Set<String>()

		let activeItemID = state.activeItem?.id
		let activeSpaceID = state.activeSpace?.id
		let activeProfileID = state.activeSpace?.profileID
		let spacesByID = Dictionary(uniqueKeysWithValues: state.snapshot.spaces.map { ($0.id, $0) })

		func appendTabEntry(_ item: SidebarItemRecord, spaceName: String?) {
			guard includedItemIDs.insert(item.id).inserted else { return }
			let url = item.effectiveURL ?? ""
			if let normalized = FaviconStore.canonicalURL(url) {
				seenURLs.insert(normalized)
			}
			let title = item.displayTitle
			let host = URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? ""
			let favKey = FaviconStore.canonicalURL(url) ?? "tab:\(item.id.uuidString)"
			entries.append(.switchToTab(itemID: item.id, title: title, url: url))
			keys.append("switch\n" + item.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: host,
					kind: .switchToTab(spaceName: spaceName),
					faviconKey: favKey
				)
			)
		}

		// 1. Open and recent tabs in active Space (excluding active tab).
		if let activeSpace = state.activeSpace {
			let currentSpaceTabs = state.displayedTabItems(for: activeSpace)
				.filter { $0.id != activeItemID }
				.sorted { lhs, rhs in
					let lhsLive = state.tabHandles[lhs.id] != nil
					let rhsLive = state.tabHandles[rhs.id] != nil
					if lhsLive != rhsLive { return lhsLive }
					let lhsDate = lhs.lastActiveAt ?? lhs.createdAt
					let rhsDate = rhs.lastActiveAt ?? rhs.createdAt
					if lhsDate != rhsDate { return lhsDate > rhsDate }
					return WorkspaceSessionState.sortComparator(lhs, rhs)
				}
			for tab in currentSpaceTabs.prefix(3) {
				appendTabEntry(tab, spaceName: nil)
			}
		}

		// 2. Cross-space tabs (from other Spaces).
		var excludedIDs = includedItemIDs
		if let activeItemID {
			excludedIDs.insert(activeItemID)
		}
		var crossSpaceCount = 0
		for space in state.snapshot.spaces where space.id != activeSpaceID {
			let otherTabs = state.displayedTabItems(for: space)
				.filter { item in
					guard !excludedIDs.contains(item.id) else { return false }
					if item.section == .favorite && item.profileID == activeProfileID {
						return false
					}
					return true
				}
				.sorted { lhs, rhs in
					let lhsLive = state.tabHandles[lhs.id] != nil
					let rhsLive = state.tabHandles[rhs.id] != nil
					if lhsLive != rhsLive { return lhsLive }
					return WorkspaceSessionState.sortComparator(lhs, rhs)
				}
			for tab in otherTabs {
				guard crossSpaceCount < 2 else { break }
				appendTabEntry(tab, spaceName: spacesByID[space.id]?.name ?? space.name)
				excludedIDs.insert(tab.id)
				crossSpaceCount += 1
			}
			if crossSpaceCount >= 2 { break }
		}

		// 3. Built-in Arc actions.
		var builtInActions: [(command: BrowserCommand, title: String, symbol: String)] = [
			(.newFolder, "New Folder", "folder.badge.plus")
		]
		if let activeItem = state.activeItem, activeItem.kind == .tab {
			let pinTitle = activeItem.section == .pinned ? "Unpin Tab" : "Pin Tab"
			builtInActions.append((.togglePinActiveTab, pinTitle, "pin"))
		}
		if canPerform(.clearTodayTabs) {
			builtInActions.append((.clearTodayTabs, "Clear Today Tabs", "trash"))
		}
		builtInActions.append((.openLibrary, "Open Library", "archivebox"))
		builtInActions.append((.toggleSidebar, "Toggle Sidebar", "sidebar.left"))

		for action in builtInActions {
			entries.append(.action(command: action.command, title: action.title))
			keys.append("action\n" + action.title)
			suggestions.append(
				CommandBarSuggestion(
					title: action.title,
					detail: "",
					kind: .action(symbol: action.symbol),
					faviconKey: nil
				)
			)
		}

		// 4. Optional trailing omnibar candidates up to 8 total rows.
		for candidate in omnibarCandidates {
			guard entries.count < 8 else { break }
			let address = candidate.url.map { String(cString: $0) } ?? ""
			let contents = candidate.contents.map { String(cString: $0) } ?? ""
			let description = candidate.description.map { String(cString: $0) } ?? ""
			let isSearch = candidate.is_search != 0
			if !isSearch, let normalized = FaviconStore.canonicalURL(address), seenURLs.contains(normalized) {
				continue
			}
			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				seenURLs.insert(normalized)
			}
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fill_into_edit.map { String(cString: $0) } ?? ""
			entries.append(.omnibar(candidateID: candidate.candidate_id, url: address, title: title))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (URL(string: address)?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address)
				)
			)
		}

		let matchedSelectedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
		let selectedIndex = matchedSelectedIndex ?? 0
		commandBarEntries = entries
		commandBarEntryKeys = keys
		presentedQueryID = queryID
		omnibarResultsDone = true
		updateActiveOmnibarSuggestions(
			suggestions,
			selectedIndex: selectedIndex,
			preserveExplicitSelection: matchedSelectedIndex != nil
		)
		resolveFavicons(for: suggestions)
	}

	private func presentCommandBarEntries(omnibarCandidates: [ri_omnibar_candidate], omnibarDone: Bool) {
		let previousIndex = activeOmnibarSelectedSuggestion
		let hadExplicitSelection = presentedQueryID == queryID && activeOmnibarHasExplicitSelection
		let selectedKey = hadExplicitSelection && commandBarEntryKeys.indices.contains(previousIndex)
			? commandBarEntryKeys[previousIndex]
			: nil
		let selectedArchiveID: UUID?
		if hadExplicitSelection,
		   commandBarEntries.indices.contains(previousIndex),
		   case .archive(let archiveID, _, _) = commandBarEntries[previousIndex] {
			selectedArchiveID = archiveID
		} else {
			selectedArchiveID = nil
		}
		let selectedArchive = selectedArchiveID.flatMap { id in
			currentArchiveMatches.first { $0.id == id }
		}

		let maxSuggestions = 6
		let omnibarPreviewLimit = maxSuggestions - 1
		let selectedArchiveDuplicatedInPreview: Bool
		if let selectedArchive, let normalized = FaviconStore.canonicalURL(selectedArchive.url) {
			selectedArchiveDuplicatedInPreview = omnibarCandidates.prefix(omnibarPreviewLimit).contains { candidate in
				candidate.is_search == 0
					&& candidate.url.map { FaviconStore.canonicalURL(String(cString: $0)) } == normalized
			}
		} else {
			selectedArchiveDuplicatedInPreview = false
		}
		let omnibarLimit = (selectedArchive != nil && !selectedArchiveDuplicatedInPreview)
			? omnibarPreviewLimit
			: maxSuggestions
		let topOmnibar = Array(omnibarCandidates.prefix(omnibarLimit))
		var entries: [CommandBarEntry] = []
		var keys: [String] = []
		var suggestions: [CommandBarSuggestion] = []
		var seenURLs = Set<String>()

		for candidate in topOmnibar {
			let address = candidate.url.map { String(cString: $0) } ?? ""
			let contents = candidate.contents.map { String(cString: $0) } ?? ""
			let description = candidate.description.map { String(cString: $0) } ?? ""
			let isSearch = candidate.is_search != 0
			let title = (isSearch || description.isEmpty) ? contents : description
			let fillIntoEdit = candidate.fill_into_edit.map { String(cString: $0) } ?? ""
			if !isSearch, let normalized = FaviconStore.canonicalURL(address) {
				seenURLs.insert(normalized)
			}
			entries.append(.omnibar(candidateID: candidate.candidate_id, url: address, title: title))
			keys.append("omnibar\n" + address + "\n" + fillIntoEdit)
			let url = URL(string: address)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: isSearch ? "" : (url?.host ?? ""),
					kind: isSearch ? .search : .web,
					faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address)
				)
			)
		}

		var needsReservedSlotForSelectedArchive = false
		if let selectedArchive {
			let normalized = FaviconStore.canonicalURL(selectedArchive.url)
			needsReservedSlotForSelectedArchive = normalized.map { !seenURLs.contains($0) } ?? true
		}

		for archive in currentArchiveMatches {
			guard entries.count < maxSuggestions else { break }
			let isSelectedArchive = archive.id == selectedArchive?.id
			if !isSelectedArchive && needsReservedSlotForSelectedArchive && entries.count + 1 >= maxSuggestions {
				continue
			}
			let normalized = FaviconStore.canonicalURL(archive.url)
			if let normalized, seenURLs.contains(normalized) {
				if isSelectedArchive {
					needsReservedSlotForSelectedArchive = false
				}
				continue
			}
			if let normalized {
				seenURLs.insert(normalized)
			}
			if isSelectedArchive {
				needsReservedSlotForSelectedArchive = false
			}
			let title = archive.title.isEmpty ? archive.url : archive.title
			let host = URL(string: archive.url)?.host
			let detail = (host?.isEmpty == false) ? host! : archive.url
			entries.append(.archive(archiveID: archive.id, url: archive.url, title: title))
			keys.append("archive\n" + archive.id.uuidString)
			suggestions.append(
				CommandBarSuggestion(
					title: title,
					detail: detail,
					kind: .archive,
					faviconKey: normalized
				)
			)
		}

		if entries.isEmpty && !omnibarDone {
			commandBarEntries = []
			commandBarEntryKeys = []
			presentedQueryID = nil
			markActiveOmnibarPending()
			return
		}

		let matchedSelectedIndex = selectedKey.flatMap { keys.firstIndex(of: $0) }
		let selectedIndex = matchedSelectedIndex ?? 0
		commandBarEntries = entries
		commandBarEntryKeys = keys
		presentedQueryID = queryID
		updateActiveOmnibarSuggestions(
			suggestions,
			selectedIndex: selectedIndex,
			preserveExplicitSelection: matchedSelectedIndex != nil
		)
		resolveFavicons(for: suggestions)
	}

	private func resolveFavicons(for suggestions: [CommandBarSuggestion]) {
		for (index, suggestion) in suggestions.enumerated() {
			guard let key = suggestion.faviconKey else { continue }
			if commandBarEntries.indices.contains(index),
			   case .switchToTab(let itemID, _, _) = commandBarEntries[index],
			   let inMemory = state.faviconImagesByItemID[itemID] {
				setActiveOmnibarFavicon(inMemory, for: key)
				continue
			}
			guard let favicons = state.activeFaviconStore else { continue }
			if let image = favicons.image(forPageURL: key) {
				setActiveOmnibarFavicon(image, for: key)
				continue
			}
			favicons.requestImage(forPageURL: key) { [weak self] image in
				guard let self, let image else { return }
				self.setActiveOmnibarFavicon(image, for: key)
			}
		}
	}

	private func requestCachedFavicon(for itemID: UUID, profileID: UUID, url: String) {
		guard !url.isEmpty, url != "about:blank",
		      let favicons = state.faviconStores[profileID],
		      let key = FaviconStore.canonicalURL(url),
		      let revision = state.liveTabStates[itemID]?.faviconRevision else { return }
		if let image = favicons.image(forPageURL: key) {
			state.faviconImagesByItemID[itemID] = image
			return
		}
		favicons.requestImage(forPageURL: key) { [weak self] image in
			guard let self, let image,
			      self.state.liveTabStates[itemID]?.faviconRevision == revision,
			      let currentURL = self.state.item(for: itemID)?.effectiveURL,
			      FaviconStore.canonicalURL(currentURL) == key else { return }
			self.state.faviconImagesByItemID[itemID] = image
			self.refresh()
		}
	}

	// MARK: - Commands & Menus

	private func targetItemID(for targetHandle: ri_handle?) -> UUID? {
		if let targetHandle {
			return state.itemIDsByTabHandle[targetHandle]
		}
		if let attached = state.activeAttachedHandle {
			return state.itemIDsByTabHandle[attached]
		}
		return nil
	}

	private func targetLiveHandle(for targetHandle: ri_handle?) -> ri_handle? {
		if let targetHandle {
			return state.itemIDsByTabHandle[targetHandle] != nil ? targetHandle : nil
		}
		return state.activeAttachedHandle
	}

	private func canPerform(_ command: BrowserCommand) -> Bool {
		switch command {
		case .newTab, .editLocation:
			return state.isActiveProfileReady
		case .newWindow, .toggleSidebar, .quit, .importWorkspace:
			return true
		case .closeTab(let target):
			return (target == nil && isAnyOmnibarOpen) || targetItemID(for: target) != nil
		case .reload(let target), .reloadIgnoringCache(let target):
			if targetLiveHandle(for: target) != nil {
				return true
			}
			guard target == nil, let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) != .healthy
		case .back(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.canGoBack } ?? false
		case .forward(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.canGoForward } ?? false
		case .stop(let target):
			return targetItemID(for: target).flatMap { state.liveTabStates[$0]?.isLoading } ?? false
		case .selectNextTab, .selectPreviousTab:
			return visibleTabItems.count > 1
		case .selectTab(let index):
			let items = visibleTabItems
			guard (1...9).contains(index), !items.isEmpty else { return false }
			return index == 9 || index <= items.count
		case .selectSpace(let index):
			return index >= 1 && index <= state.snapshot.spaces.count
		case .selectPreviousSpace, .selectNextSpace:
			return state.snapshot.spaces.count > 1
		case .togglePinActiveTab:
			return state.activeItem != nil
		case .resetPinnedTab:
			guard let item = state.activeItem else { return false }
			return (item.section == .favorite || item.section == .pinned) && !(item.anchorURL ?? "").isEmpty
		case .clearTodayTabs:
			guard let space = state.activeSpace else { return false }
			let exemptions = effectiveExemptions()
			return state.snapshot.items.contains {
				$0.profileID == space.profileID
					&& $0.spaceID == space.id
					&& $0.section == .today
					&& $0.kind == .tab
					&& exemptions[$0.id]?.isProtectedFromClear != true
			}
		case .newFolder:
			return state.activeSpace != nil
		case .newSpace:
			return !state.snapshot.profiles.isEmpty
		case .reopenClosedTab:
			guard let profileID = state.activeProfile?.id ?? state.snapshot.profiles.first?.id else {
				return false
			}
			return state.snapshot.archives.contains { $0.profileID == profileID }
		case .undoWorkspace:
			return undoStack.canUndo
		case .redoWorkspace:
			return undoStack.canRedo
		case .find, .findNext, .findPrevious:
			guard state.activeAttachedHandle != nil,
			      let activeID = state.activeItem?.id else { return false }
			return recoveryMonitor.state(for: activeID) == .healthy
		case .zoomIn, .zoomOut, .resetZoom,
		     .toggleMuteTab, .print, .toggleDevTools:
			return state.activeAttachedHandle != nil
		case .copyCleanURL:
			return !(state.activeItem?.effectiveURL ?? "").isEmpty
		case .showHistory, .showDownloads, .openLibrary:
			return state.isActiveProfileReady
		}
	}

	@discardableResult
	func importWorkspace(from url: URL, source: ImportSource) throws -> ImportSummary {
		let existingKeys = Set(state.snapshot.profiles.map(\.engineKey))
		let baseSortOrder = (state.snapshot.spaces.map(\.sortOrder).max() ?? -1) + 1
		var baseFavoriteSortOrderByProfileID: [UUID: Int] = [:]
		for profile in state.snapshot.profiles {
			let existingMax = state.containerSiblings(
				profileID: profile.id,
				section: .favorite,
				spaceID: nil,
				parentFolderID: nil
			).map(\.sortOrder).max() ?? -1
			baseFavoriteSortOrderByProfileID[profile.id] = existingMax + 1
		}
		let plan = try WorkspaceImporter.buildPlan(
			from: url,
			source: source,
			existingProfileKeys: existingKeys,
			existingProfiles: state.snapshot.profiles,
			baseSortOrder: baseSortOrder,
			baseFavoriteSortOrderByProfileID: baseFavoriteSortOrderByProfileID
		)

		let previousActiveSpaceID = state.activeSpace?.id
		try store.applyImport(
			profiles: plan.profiles,
			spaces: plan.spaces,
			items: plan.items,
			boosts: plan.boosts,
			setActiveSpaceID: plan.activeSpaceID
		)
		try reloadSnapshot()

		if let importedActiveSpaceID = plan.activeSpaceID,
		   let targetSpace = state.space(for: importedActiveSpaceID) {
			if previousActiveSpaceID != importedActiveSpaceID {
				cancelContextMenu()
				if isAnyOmnibarOpen {
					commandBarDismiss()
				}
				if let prev = state.activeAttachedHandle {
					_ = api.pointee.tab_detach?(prev)
					state.activeAttachedHandle = nil
				}
			}
			activateSpaceContext(targetSpace)
		}

		refresh()
		return plan.summary
	}

	func importWorkspace(from source: ImportSource) {
		lastRequestedImportSource = source
		guard window.isVisible else { return }

		let panel = NSOpenPanel()
		panel.title = "Import from \(source.displayName)"
		panel.prompt = "Import"
		panel.canChooseFiles = true
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = false
		if let defaultDir = defaultImportDirectory(for: source) {
			panel.directoryURL = defaultDir
		}

		panel.beginSheetModal(for: window) { [weak self] response in
			guard let self, response == .OK, let selectedURL = panel.url else { return }
			do {
				let summary = try self.importWorkspace(from: selectedURL, source: source)
				self.presentImportSummaryAlert(source: source, summary: summary)
			} catch {
				self.presentImportErrorAlert(source: source, error: error)
			}
		}
	}

	private func defaultImportDirectory(for source: ImportSource) -> URL? {
		let fm = FileManager.default
		let home = fm.homeDirectoryForCurrentUser
		switch source {
		case .arc:
			let dir = home.appendingPathComponent("Library/Application Support/Arc/User Data", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		case .chrome:
			let dir = home.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		case .safari:
			let plist = home.appendingPathComponent("Library/Safari/Bookmarks.plist", isDirectory: false)
			if fm.fileExists(atPath: plist.path) {
				return plist.deletingLastPathComponent()
			}
			let dir = home.appendingPathComponent("Library/Safari", isDirectory: true)
			return fm.fileExists(atPath: dir.path) ? dir : nil
		}
	}

	private func presentImportSummaryAlert(source: ImportSource, summary: ImportSummary) {
		let alert = NSAlert()
		alert.messageText = "Imported from \(source.displayName)"
		alert.informativeText = "Imported \(summary.spacesCount) spaces, \(summary.favoritesCount) favorites, \(summary.pinnedTabsCount) pinned tabs, \(summary.foldersCount) folders, \(summary.todayTabsCount) today tabs, and \(summary.boostsCount) boosts."
		alert.addButton(withTitle: "OK")
		alert.beginSheetModal(for: window, completionHandler: nil)
	}

	private func presentImportErrorAlert(source: ImportSource, error: Error) {
		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = "Failed to Import from \(source.displayName)"
		alert.informativeText = error.localizedDescription
		alert.addButton(withTitle: "OK")
		alert.beginSheetModal(for: window, completionHandler: nil)
	}

	func perform(_ command: BrowserCommand) {
		guard canPerform(command) else { return }
		switch command {
		case .toggleSidebar:
			var p = layout.presentation
			p.togglePinned()
			if !p.visible && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			}
			layout.apply(p)
		case .newTab:
			cancelContextMenu()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			activeOmnibarSurface = .commandBar
			layout.commandBar.show(newTab: true, value: "", theme: state.activeSpace?.theme ?? .default)
			refresh()
		case .newWindow:
			if showWindow {
				window.makeKeyAndOrderFront(nil)
			}
		case .editLocation:
			cancelContextMenu()
			if !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.hideSilently()
			}
			activeOmnibarSurface = .commandBar
			let url = state.activeItem?.effectiveURL ?? ""
			let cached = state.activeFaviconStore?.image(forPageURL: url)
			let itemFavicon = state.activeItem.flatMap { state.faviconImagesByItemID[$0.id] }
			layout.commandBar.show(newTab: false, value: url, favicon: cached ?? itemFavicon, theme: state.activeSpace?.theme ?? .default)
			refresh()
		case .closeTab(let target):
			if target == nil && !layout.commandBar.isHidden {
				layout.commandBar.dismiss()
			} else if target == nil && !layout.inlineURLBar.isHidden {
				layout.inlineURLBar.dismiss()
			} else if let itemID = targetItemID(for: target) {
				closeItem(itemID)
			}
		case .reload(let target):
			if let itemID = targetItemID(for: target) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: false)
			}
		case .reloadIgnoringCache(let target):
			if let itemID = targetItemID(for: target) ?? (target == nil ? state.activeItem?.id : nil) {
				reloadItem(itemID, ignoreCache: true)
			}
		case .back(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_back?(handle)
			}
		case .forward(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_forward?(handle)
			}
		case .stop(let target):
			if let handle = targetLiveHandle(for: target) {
				_ = api.pointee.tab_stop?(handle)
			}
		case .selectNextTab:
			let items = visibleTabItems
			guard items.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { aid in items.firstIndex(where: { $0.id == aid }) } ?? 0
			let next = (current + 1) % items.count
			activateItem(items[next].id)
		case .selectPreviousTab:
			let items = visibleTabItems
			guard items.count > 1 else { return }
			let current = state.activeSpace?.activeItemID.flatMap { aid in items.firstIndex(where: { $0.id == aid }) } ?? 0
			let prev = (current - 1 + items.count) % items.count
			activateItem(items[prev].id)
		case .selectTab(let index):
			let items = visibleTabItems
			guard (1...9).contains(index), !items.isEmpty else { return }
			let targetIndex = index == 9 ? items.count - 1 : index - 1
			guard items.indices.contains(targetIndex) else { return }
			activateItem(items[targetIndex].id)
		case .selectSpace(let index):
			let spaces = state.snapshot.spaces
			guard index >= 1 && index <= spaces.count else { return }
			switchToSpace(spaces[index - 1].id)
		case .selectPreviousSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let prev = (current - 1 + spaces.count) % spaces.count
			switchToSpace(spaces[prev].id)
		case .selectNextSpace:
			let spaces = state.snapshot.spaces
			guard spaces.count > 1 else { return }
			let current = state.activeSpace.flatMap { active in spaces.firstIndex(where: { $0.id == active.id }) } ?? 0
			let next = (current + 1) % spaces.count
			switchToSpace(spaces[next].id)
		case .togglePinActiveTab:
			guard let activeItem = state.activeItem else { return }
			if activeItem.section == .today {
				pinItem(activeItem.id)
			} else {
				unpinItem(activeItem.id)
			}
		case .resetPinnedTab:
			guard let activeItem = state.activeItem else { return }
			resetItemToAnchor(activeItem.id)
		case .clearTodayTabs:
			_ = clearTodayTabs()
		case .newFolder:
			do {
				_ = try createFolder(title: "New Folder")
			} catch {
				reportStoreError(error, operation: "create folder")
			}
		case .newSpace:
			guard let profile = state.activeProfile ?? state.snapshot.profiles.first else { return }
			do {
				let created = try createSpace(
					profileID: profile.id,
					name: "Space \(state.snapshot.spaces.count + 1)"
				)
				switchToSpace(created.id)
			} catch {
				reportStoreError(error, operation: "create space")
			}
		case .reopenClosedTab:
			_ = reopenLastClosedTab()
		case .undoWorkspace:
			_ = undoWorkspaceAction()
		case .redoWorkspace:
			_ = redoWorkspaceAction()
		case .importWorkspace(let source):
			importWorkspace(from: source)
		case .find:
			openFindBar()
		case .findNext:
			if let activeID = state.activeItem?.id,
			   let query = state.liveTabStates[activeID]?.findState.query,
			   !query.isEmpty {
				let matchCase = state.liveTabStates[activeID]?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: true, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .findPrevious:
			if let activeID = state.activeItem?.id,
			   let query = state.liveTabStates[activeID]?.findState.query,
			   !query.isEmpty {
				let matchCase = state.liveTabStates[activeID]?.findState.matchCase ?? false
				findInActiveTab(query: query, forward: false, matchCase: matchCase, findNext: true)
			} else {
				openFindBar()
			}
		case .zoomIn:
			zoomInActiveTab()
		case .zoomOut:
			zoomOutActiveTab()
		case .resetZoom:
			resetZoomActiveTab()
		case .toggleMuteTab:
			if let activeID = state.activeItem?.id {
				toggleMuteItem(activeID)
			}
		case .print:
			printActiveTab()
		case .toggleDevTools:
			toggleDevToolsForActiveTab()
		case .copyCleanURL:
			copyCleanURLForActiveTab()
		case .showHistory:
			showHistoryView()
		case .showDownloads:
			showDownloadsView()
		case .openLibrary:
			openLibraryView()
		case .quit:
			_ = api.pointee.request_quit?()
		}
	}

	func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool {
		guard command == .undoWorkspace || command == .redoWorkspace else { return false }
		guard !canPerform(command) else { return false }
		guard let responderView = window.firstResponder as? NSView else { return false }
		return responderView.isDescendant(of: layout.stage.webHostView)
	}

	private func activeEditableTextResponder(in targetWindow: NSWindow? = nil) -> NSText? {
		let activeWindow = targetWindow ?? NSApp.keyWindow ?? window
		guard let text = activeWindow.firstResponder as? NSText, text.isEditable else {
			return nil
		}
		return text
	}

	func handleEscapeKey() -> Bool {
		if !layout.commandBar.isHidden {
			layout.commandBar.dismiss()
			return true
		}
		if !layout.inlineURLBar.isHidden {
			layout.inlineURLBar.dismiss()
			return true
		}
		if let responderView = window.firstResponder as? NSView,
		   responderView.isDescendant(of: layout.sidebar) {
			return false
		}
		if let activeID = state.activeItem?.id,
		   state.liveTabStates[activeID]?.findState.isVisible == true {
			dismissFindBar()
			return true
		}
		return false
	}

	func sidebarPerform(_ command: BrowserCommand) {
		perform(command)
	}

	@objc func performMenuCommand(_ item: NSMenuItem) {
		guard let command = item.representedObject as? BrowserCommand else { return }
		if command == .undoWorkspace, let text = activeEditableTextResponder() {
			let undoSelector = NSSelectorFromString("undo:")
			if text.responds(to: undoSelector) {
				NSApp.sendAction(undoSelector, to: text, from: item)
			} else {
				text.undoManager?.undo()
			}
			return
		}
		if command == .redoWorkspace, let text = activeEditableTextResponder() {
			let redoSelector = NSSelectorFromString("redo:")
			if text.responds(to: redoSelector) {
				NSApp.sendAction(redoSelector, to: text, from: item)
			} else {
				text.undoManager?.redo()
			}
			return
		}
		perform(command)
	}

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		guard let command = menuItem.representedObject as? BrowserCommand else { return false }
		switch command {
		case .undoWorkspace:
			if let text = activeEditableTextResponder() {
				if let undoManager = text.undoManager, undoManager.canUndo {
					let actionName = undoManager.undoActionName
					menuItem.title = actionName.isEmpty ? "Undo" : "Undo \(actionName)"
					return true
				}
				menuItem.title = "Undo"
				return false
			}
			if let actionName = undoStack.undoActionName {
				menuItem.title = "Undo \(actionName)"
			} else {
				menuItem.title = command.title
			}
		case .redoWorkspace:
			if let text = activeEditableTextResponder() {
				if let undoManager = text.undoManager, undoManager.canRedo {
					let actionName = undoManager.redoActionName
					menuItem.title = actionName.isEmpty ? "Redo" : "Redo \(actionName)"
					return true
				}
				menuItem.title = "Redo"
				return false
			}
			if let actionName = undoStack.redoActionName {
				menuItem.title = "Redo \(actionName)"
			} else {
				menuItem.title = command.title
			}
		case .toggleMuteTab:
			let isMuted = state.activeItem.flatMap { state.liveTabStates[$0.id]?.isMuted } ?? false
			menuItem.state = isMuted ? .on : .off
		case .toggleDevTools:
			let isOpen = state.activeAttachedHandle.map { devToolsOpenTabs.contains($0) } ?? false
			menuItem.state = isOpen ? .on : .off
		default:
			break
		}
		return canPerform(command)
	}

	private static func truncatedSelectionTitle(_ text: String, maxLength: Int = 25) -> String {
		let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
		guard collapsed.count > maxLength else { return collapsed }
		return String(collapsed.prefix(maxLength - 1)) + "…"
	}

	private func populateDynamicItems(_ items: UnsafePointer<ri_context_menu_item>,
	                                  count: Int,
	                                  into menu: NSMenu,
	                                  receiver: ContextMenuReceiver) {
		for index in 0..<count {
			let entry = items[index]
			switch entry.type {
			case RI_CONTEXT_ITEM_SEPARATOR:
				menu.addItem(NSMenuItem.separator())
			case RI_CONTEXT_ITEM_SUBMENU:
				let title = entry.label.map { String(cString: $0) } ?? ""
				let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
				item.isEnabled = entry.enabled != 0
				let submenu = NSMenu(title: title)
				submenu.autoenablesItems = false
				if let children = entry.children, entry.child_count > 0 {
					populateDynamicItems(children, count: entry.child_count, into: submenu, receiver: receiver)
				}
				item.submenu = submenu
				menu.addItem(item)
			default:
				let title = entry.label.map { String(cString: $0) } ?? ""
				let item = NSMenuItem(title: title,
				                      action: #selector(ContextMenuReceiver.handleDynamicAction(_:)),
				                      keyEquivalent: "")
				item.target = receiver
				item.tag = Int(entry.command_id)
				item.isEnabled = entry.enabled != 0
				if entry.type == RI_CONTEXT_ITEM_CHECK || entry.type == RI_CONTEXT_ITEM_RADIO {
					item.state = entry.checked != 0 ? .on : .off
				}
				if let png = entry.icon_png, entry.icon_png_size > 0 {
					let data = Data(bytes: png, count: entry.icon_png_size)
					if let image = NSImage(data: data) {
						image.size = NSSize(width: 16, height: 16)
						item.image = image
					}
				}
				menu.addItem(item)
			}
		}
	}

	private func buildContextMenu(data: ri_context_menu_data, receiver: ContextMenuReceiver) -> NSMenu {
		let menu = NSMenu(title: "Context Menu")
		menu.autoenablesItems = false

		let linkURL = data.link_url.map { String(cString: $0) } ?? ""
		let srcURL = data.src_url.map { String(cString: $0) } ?? ""
		let selectionText = data.selection_text.map { String(cString: $0) } ?? ""
		let providerName = data.search_provider_name.map { String(cString: $0) } ?? ""
		let flags = data.flags
		let isEditable = flags & UInt64(RI_CONTEXT_FLAG_EDITABLE) != 0
		let canUndo = flags & UInt64(RI_CONTEXT_FLAG_CAN_UNDO) != 0
		let canRedo = flags & UInt64(RI_CONTEXT_FLAG_CAN_REDO) != 0
		let canCut = flags & UInt64(RI_CONTEXT_FLAG_CAN_CUT) != 0
		let canCopy = flags & UInt64(RI_CONTEXT_FLAG_CAN_COPY) != 0
		let canPaste = flags & UInt64(RI_CONTEXT_FLAG_CAN_PASTE) != 0
		let canOpenImage = flags & UInt64(RI_CONTEXT_FLAG_CAN_OPEN_IMAGE) != 0
		let canLookUp = flags & UInt64(RI_CONTEXT_FLAG_CAN_LOOK_UP) != 0
		let canSearchWeb = flags & UInt64(RI_CONTEXT_FLAG_CAN_SEARCH_WEB) != 0
		let canCopyHighlight = flags & UInt64(RI_CONTEXT_FLAG_CAN_COPY_LINK_TO_HIGHLIGHT) != 0
		let canPrint = flags & UInt64(RI_CONTEXT_FLAG_CAN_PRINT) != 0
		let canInspect = flags & UInt64(RI_CONTEXT_FLAG_CAN_INSPECT) != 0
		let shortSelection = Self.truncatedSelectionTitle(selectionText)

		func addItem(title: String, action: ri_context_menu_action, enabled: Bool = true) {
			let item = NSMenuItem(title: title, action: #selector(ContextMenuReceiver.handleAction(_:)), keyEquivalent: "")
			item.target = receiver
			item.tag = Int(action.rawValue)
			item.isEnabled = enabled
			menu.addItem(item)
		}

		if canLookUp && !shortSelection.isEmpty {
			addItem(title: "Look Up “\(shortSelection)”", action: RI_CONTEXT_ACTION_LOOK_UP)
		}

		if !linkURL.isEmpty {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			addItem(title: "Open Link in New Tab", action: RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB)
			addItem(title: "Open Link", action: RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB)
			addItem(title: "Copy Link Address", action: RI_CONTEXT_ACTION_COPY_LINK_ADDRESS)
		}

		if !srcURL.isEmpty {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			if canOpenImage {
				addItem(title: "Open Image in New Tab", action: RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB)
			}
			addItem(title: canOpenImage ? "Copy Image Address" : "Copy Media Address",
			        action: RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS)
		}

		if isEditable {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			addItem(title: "Undo", action: RI_CONTEXT_ACTION_UNDO, enabled: canUndo)
			addItem(title: "Redo", action: RI_CONTEXT_ACTION_REDO, enabled: canRedo)
			menu.addItem(NSMenuItem.separator())
			addItem(title: "Cut", action: RI_CONTEXT_ACTION_CUT, enabled: canCut)
			addItem(title: "Copy", action: RI_CONTEXT_ACTION_COPY, enabled: canCopy)
			addItem(title: "Paste", action: RI_CONTEXT_ACTION_PASTE, enabled: canPaste)
			addItem(title: "Paste and Match Style", action: RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE, enabled: canPaste)
			addItem(title: "Delete", action: RI_CONTEXT_ACTION_DELETE, enabled: canCut || canCopy || isEditable)
			menu.addItem(NSMenuItem.separator())
			addItem(title: "Select All", action: RI_CONTEXT_ACTION_SELECT_ALL, enabled: true)
		} else if !selectionText.isEmpty {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			if canSearchWeb && !shortSelection.isEmpty {
				let engine = providerName.isEmpty ? "Web" : providerName
				addItem(title: "Search \(engine) for “\(shortSelection)”", action: RI_CONTEXT_ACTION_SEARCH_WEB)
			}
			addItem(title: "Copy", action: RI_CONTEXT_ACTION_COPY, enabled: true)
			if canCopyHighlight {
				addItem(title: "Copy Link to Highlight", action: RI_CONTEXT_ACTION_COPY_LINK_TO_HIGHLIGHT)
			}
			if canPrint {
				addItem(title: "Print…", action: RI_CONTEXT_ACTION_PRINT)
			}
		}

		if menu.numberOfItems == 0 {
			let activeRuntime = state.activeItem.flatMap { state.liveTabStates[$0.id] }
			let canGoBack = activeRuntime?.canGoBack ?? false
			let canGoForward = activeRuntime?.canGoForward ?? false
			addItem(title: "Back", action: RI_CONTEXT_ACTION_BACK, enabled: canGoBack)
			addItem(title: "Forward", action: RI_CONTEXT_ACTION_FORWARD, enabled: canGoForward)
			addItem(title: "Reload", action: RI_CONTEXT_ACTION_RELOAD, enabled: true)
			menu.addItem(NSMenuItem.separator())
			addItem(title: "Select All", action: RI_CONTEXT_ACTION_SELECT_ALL, enabled: true)
			if canPrint {
				addItem(title: "Print…", action: RI_CONTEXT_ACTION_PRINT)
			}
		}

		if let dynamicItems = data.dynamic_items, data.dynamic_item_count > 0 {
			menu.addItem(NSMenuItem.separator())
			populateDynamicItems(dynamicItems, count: data.dynamic_item_count, into: menu, receiver: receiver)
		}

		if canInspect {
			menu.addItem(NSMenuItem.separator())
			addItem(title: "Inspect", action: RI_CONTEXT_ACTION_INSPECT)
		}

		if !selectionText.isEmpty {
			menu.addItem(NSMenuItem.separator())
			let speechParent = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
			let speechMenu = NSMenu(title: "Speech")
			speechMenu.autoenablesItems = false
			let startItem = NSMenuItem(title: "Start Speaking",
			                           action: #selector(ContextMenuReceiver.handleSpeechAction(_:)),
			                           keyEquivalent: "")
			startItem.target = receiver
			startItem.tag = 0
			let stopItem = NSMenuItem(title: "Stop Speaking",
			                          action: #selector(ContextMenuReceiver.handleSpeechAction(_:)),
			                          keyEquivalent: "")
			stopItem.target = receiver
			stopItem.tag = 1
			stopItem.isEnabled = speechController.isSpeaking
			let speechText = selectionText
			let controller = speechController
			receiver.speechAction = { tag in
				if tag == 1 {
					controller.stop()
				} else {
					controller.speak(speechText)
				}
			}
			speechMenu.addItem(startItem)
			speechMenu.addItem(stopItem)
			speechParent.submenu = speechMenu
			menu.addItem(speechParent)
		}

		return menu
	}

	private func cancelContextMenu() {
		guard let active = activeContextMenu else { return }
		activeContextMenu = nil
		active.menu?.cancelTracking()
		_ = api.pointee.tab_context_menu_dismiss?(active.tab, active.requestID)
	}

	private func contextMenuAnchorEvent(windowPoint: NSPoint) -> NSEvent? {
		if let current = NSApp.currentEvent, current.window === window {
			switch current.type {
			case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
				return current
			default:
				break
			}
		}
		return NSEvent.mouseEvent(with: .rightMouseDown,
		                          location: windowPoint,
		                          modifierFlags: [],
		                          timestamp: ProcessInfo.processInfo.systemUptime,
		                          windowNumber: window.windowNumber,
		                          context: nil,
		                          eventNumber: 0,
		                          clickCount: 1,
		                          pressure: 0)
	}

	private func handleContextMenu(event: ri_event) {
		guard let contextData = event.context_menu?.pointee else {
			_ = api.pointee.tab_context_menu_dismiss?(event.tab, event.request_id)
			return
		}
		guard event.tab == state.activeAttachedHandle, window.isVisible, !isAnyOmnibarOpen else {
			_ = api.pointee.tab_context_menu_dismiss?(event.tab, event.request_id)
			return
		}

		let tabHandle = event.tab
		let reqID = event.request_id
		let linkURL = contextData.link_url.map { String(cString: $0) } ?? ""
		let mediaURL = contextData.src_url.map { String(cString: $0) } ?? ""
		let selectionText = contextData.selection_text.map { String(cString: $0) } ?? ""
		let receiver = ContextMenuReceiver()
		let menu = buildContextMenu(data: contextData, receiver: receiver)

		let webView = layout.stage.webHostView.subviews.first ?? layout.stage.webHostView
		let localPoint = webView.isFlipped
			? NSPoint(x: CGFloat(contextData.x), y: CGFloat(contextData.y))
			: NSPoint(x: CGFloat(contextData.x), y: webView.bounds.height - CGFloat(contextData.y))
		let windowPoint = webView.convert(localPoint, to: nil)

		cancelContextMenu()
		activeContextMenu = ActiveContextMenu(tab: tabHandle, requestID: reqID, menu: menu)

		let targetView: NSView
		if let responderView = window.firstResponder as? NSView, responderView.isDescendant(of: layout.stage.webHostView) {
			targetView = responderView
		} else {
			targetView = webView
		}

		if let anchorEvent = contextMenuAnchorEvent(windowPoint: windowPoint) {
			NSMenu.popUpContextMenu(menu, with: anchorEvent, for: targetView)
		} else {
			let stagePoint = layout.stage.convert(windowPoint, from: nil)
			menu.popUp(positioning: nil, at: stagePoint, in: layout.stage)
		}

		guard activeContextMenu?.requestID == reqID else { return }
		activeContextMenu = nil

		let action: ri_context_menu_action
		let dynamicID: Int32
		if let selectedDynamic = receiver.selectedDynamicCommandID {
			action = RI_CONTEXT_ACTION_DYNAMIC
			dynamicID = selectedDynamic
		} else {
			action = receiver.selectedAction
			dynamicID = 0
		}

		if action == RI_CONTEXT_ACTION_NONE {
			_ = api.pointee.tab_context_menu_dismiss?(tabHandle, reqID)
			return
		}

		executeContextMenuAction(
			tabHandle: tabHandle,
			requestID: reqID,
			action: action,
			dynamicCommandID: dynamicID,
			linkURL: linkURL,
			mediaURL: mediaURL,
			selectionText: selectionText
		)
	}

	func executeContextMenuAction(
		tabHandle: ri_handle,
		requestID: UInt64,
		action: ri_context_menu_action,
		dynamicCommandID: Int32 = 0,
		linkURL: String = "",
		mediaURL: String = "",
		selectionText: String = ""
	) {
		var outTab: ri_handle = 0
		let status: ri_status
		if action == RI_CONTEXT_ACTION_INSPECT {
			status = performDevToolsOpen(for: tabHandle) {
				api.pointee.tab_context_menu_execute?(tabHandle, requestID, action, dynamicCommandID, &outTab) ?? RI_FAILED
			}
		} else {
			status = api.pointee.tab_context_menu_execute?(tabHandle, requestID, action, dynamicCommandID, &outTab) ?? RI_FAILED
		}
		if status != RI_CANCELLED { report(status, operation: "execute context menu action") }
		if status == RI_OK && outTab != 0 && outTab != tabHandle {
			let url: String
			let title: String
			switch action {
			case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB:
				url = mediaURL
				title = mediaURL
			case RI_CONTEXT_ACTION_SEARCH_WEB, RI_CONTEXT_ACTION_DYNAMIC:
				url = ""
				title = Self.truncatedSelectionTitle(selectionText)
			default:
				url = linkURL
				title = linkURL
			}
			let sourceItem = state.item(forHandle: tabHandle)
			let profileID = sourceItem?.profileID ?? state.activeSpace?.profileID
			if let profileID {
				insertTodayTab(
					handle: outTab,
					profileID: profileID,
					sourceItem: sourceItem,
					url: url,
					title: title,
					insertAtTopByDefault: true,
					inBackground: false
				)
			}
		}
	}

	// MARK: - SidebarActionDelegate

	func sidebarSelectTab(_ index: Int) {
		let items = displayedItems
		guard items.indices.contains(index) else { return }
		activateItem(items[index].id)
	}

	func sidebarSelectItem(_ itemID: UUID) {
		activateItem(itemID)
	}

	func sidebarCloseTab(_ index: Int) {
		let items = displayedItems
		guard items.indices.contains(index) else { return }
		closeItem(items[index].id)
	}

	func sidebarCloseItem(_ itemID: UUID) {
		closeItem(itemID)
	}

	func sidebarToggleMute(_ itemID: UUID) {
		toggleMuteItem(itemID)
	}

	func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?) {
		guard handle != next,
		      let movedID = state.itemIDsByTabHandle[handle] else { return }
		if let next {
			guard let nextID = state.itemIDsByTabHandle[next] else { return }
			sidebarMoveItem(movedID, before: nextID)
		} else {
			sidebarMoveItem(movedID, before: nil)
		}
	}

	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
		guard itemID != nextItemID,
		      let movedItem = state.item(for: itemID) else { return }

		if let nextItemID {
			guard let nextItem = state.item(for: nextItemID) else { return }
			let targetSiblings = state.containerSiblings(
				profileID: nextItem.profileID,
				section: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID
			).filter { $0.id != itemID }
			let destination = targetSiblings.firstIndex(where: { $0.id == nextItemID }) ?? targetSiblings.count
			moveItemAcrossContainers(
				movedItem,
				toSection: nextItem.section,
				spaceID: nextItem.spaceID,
				parentFolderID: nextItem.parentFolderID,
				index: destination
			)
		} else {
			let siblings = state.containerSiblings(
				profileID: movedItem.profileID,
				section: movedItem.section,
				spaceID: movedItem.spaceID,
				parentFolderID: movedItem.parentFolderID
			).filter { $0.id != itemID }
			moveItemAcrossContainers(
				movedItem,
				toSection: movedItem.section,
				spaceID: movedItem.spaceID,
				parentFolderID: movedItem.parentFolderID,
				index: siblings.count
			)
		}
	}

	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {
		guard itemID != siblingID,
		      let movedItem = state.item(for: itemID),
		      let sibling = state.item(for: siblingID) else { return }
		let targetSiblings = state.containerSiblings(
			profileID: sibling.profileID,
			section: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID
		).filter { $0.id != itemID }
		let destination = (targetSiblings.firstIndex(where: { $0.id == siblingID }).map { $0 + 1 }) ?? targetSiblings.count
		moveItemAcrossContainers(
			movedItem,
			toSection: sibling.section,
			spaceID: sibling.spaceID,
			parentFolderID: sibling.parentFolderID,
			index: destination
		)
	}

	func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID) {
		guard itemID != folderID,
		      let movedItem = state.item(for: itemID),
		      let folder = state.item(for: folderID),
		      folder.kind == .folder else { return }
		moveItemAcrossContainers(
			movedItem,
			toSection: folder.section,
			spaceID: folder.spaceID,
			parentFolderID: folder.id,
			index: nil
		)
	}

	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		guard let movedItem = state.item(for: itemID) else { return }
		let targetSpaceID: UUID? = section == .favorite ? nil : (movedItem.spaceID ?? state.activeSpace?.id)
		let targetParentID: UUID? = (section == .pinned || section == .today) ? parentFolderID : nil
		moveItemAcrossContainers(
			movedItem,
			toSection: section,
			spaceID: targetSpaceID,
			parentFolderID: targetParentID,
			index: index
		)
	}

	private func moveItemAcrossContainers(
		_ movedItem: SidebarItemRecord,
		toSection section: SidebarSection,
		spaceID: UUID?,
		parentFolderID: UUID?,
		index: Int?
	) {
		do {
			try performItemMove(
				movedItem,
				toSection: section,
				spaceID: spaceID,
				parentFolderID: parentFolderID,
				index: index,
				assignAnchorIfMissing: true
			)
		} catch {
			reportStoreError(error, operation: "move sidebar item")
		}
	}

	func sidebarResetToAnchor(_ itemID: UUID) {
		resetItemToAnchor(itemID)
	}

	func sidebarReplaceAnchorURL(_ itemID: UUID) {
		replaceItemAnchorURL(itemID)
	}

	func sidebarRenameItem(_ itemID: UUID, customTitle: String?) {
		guard let item = state.item(for: itemID) else { return }
		if item.kind == .folder {
			let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			guard !trimmed.isEmpty else { return }
			do {
				if item.customTitle != nil {
					try store.renameItem(itemID: itemID, customTitle: nil)
				}
				try renameFolder(itemID, title: trimmed)
			} catch {
				reportStoreError(error, operation: "rename folder")
			}
		} else {
			renameItem(itemID, customTitle: customTitle)
		}
	}

	func sidebarToggleFolderCollapsed(_ folderID: UUID) {
		toggleFolderCollapsed(folderID)
	}

	func sidebarCreateFolder(title: String, parentFolderID: UUID?) {
		do {
			_ = try createFolder(title: title, parentFolderID: parentFolderID)
		} catch {
			reportStoreError(error, operation: "create folder")
		}
	}

	func sidebarDeleteFolder(_ folderID: UUID) {
		deleteFolder(folderID)
	}

	func sidebarUpdateFolderAppearance(_ folderID: UUID, title: String?, iconName: String?, colorTintHex: String?) {
		guard let folder = state.item(for: folderID), folder.kind == .folder else { return }
		do {
			try store.updateFolderAppearance(
				itemID: folderID,
				title: title ?? folder.title,
				iconName: iconName ?? folder.iconName,
				colorTintHex: colorTintHex
			)
			try reloadSnapshot()
			refresh()
		} catch {
			reportStoreError(error, operation: "update folder appearance")
		}
	}

	func sidebarPinItem(_ itemID: UUID, parentFolderID: UUID?, index: Int?) {
		pinItem(itemID, parentFolderID: parentFolderID, index: index)
	}

	func sidebarUnpinItem(_ itemID: UUID, index: Int?) {
		unpinItem(itemID, index: index)
	}

	func sidebarPromoteToFavorite(_ itemID: UUID, index: Int?) {
		promoteToFavorite(itemID, index: index)
	}

	func sidebarDemoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {
		demoteFromFavorite(itemID, toSection: section, parentFolderID: parentFolderID, index: index)
	}

	func sidebarSelectSpace(_ spaceID: UUID) {
		switchToSpace(spaceID)
	}

	func sidebarCreateSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?) {
		do {
			let resolvedProfileID: UUID
			if let newProfileName, !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				let profile = try createProfile(name: newProfileName)
				resolvedProfileID = profile.id
			} else if let profileID {
				resolvedProfileID = profileID
			} else if let fallback = state.activeProfile?.id ?? state.snapshot.profiles.first?.id {
				resolvedProfileID = fallback
			} else {
				return
			}
			let created = try createSpace(
				profileID: resolvedProfileID,
				name: name,
				iconName: iconName,
				theme: theme
			)
			switchToSpace(created.id)
		} catch {
			reportStoreError(error, operation: "create space from sidebar")
		}
	}

	func sidebarRenameSpace(_ spaceID: UUID, name: String) {
		do {
			try renameSpace(spaceID, name: name)
		} catch {
			reportStoreError(error, operation: "rename space")
		}
	}

	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?) {
		do {
			try updateSpaceTheme(spaceID, theme: theme, iconName: iconName)
		} catch {
			reportStoreError(error, operation: "update space theme")
		}
	}

	func sidebarReassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) {
		do {
			try reassignSpaceProfile(spaceID, to: profileID)
		} catch {
			reportStoreError(error, operation: "reassign space profile")
		}
	}

	func sidebarDeleteSpace(_ spaceID: UUID) {
		do {
			try deleteSpace(spaceID)
		} catch {
			reportStoreError(error, operation: "delete space")
		}
	}

	func sidebarClearTodayTabs() {
		_ = clearTodayTabs()
	}

	func sidebarTidyTodayTabs() {
		_ = tidyTodayTabs()
	}

	func sidebarRestoreArchivedTab(_ archiveID: UUID) {
		_ = restoreArchivedTab(archiveID)
	}

	func sidebarDeleteArchive(_ archiveID: UUID) {
		deleteArchive(archiveID)
	}

	func sidebarClearArchives() {
		clearArchives()
	}

	func sidebarSetAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {
		setAutoArchiveSchedule(schedule)
	}

	func sidebarSetTabSleepSchedule(_ schedule: TabSleepSchedule) {
		setTabSleepSchedule(schedule)
	}

	func sidebarCancelDownload(_ id: UUID) {
		cancelDownload(id)
	}

	func sidebarPauseDownload(_ id: UUID) {
		pauseDownload(id)
	}

	func sidebarResumeDownload(_ id: UUID) {
		resumeDownload(id)
	}

	func sidebarRevealDownload(_ id: UUID) {
		revealDownloadInFinder(id)
	}

	func sidebarOpenDownload(_ id: UUID) {
		openDownloadedFile(id)
	}

	func sidebarRemoveDownload(_ id: UUID) {
		removeDownload(id)
	}

	func sidebarClearCompletedDownloads() {
		clearCompletedDownloads()
	}

	func sidebarDismissStackDownload(_ id: UUID) {
		dismissDownloadFromStack(id)
	}

	func sidebarCopyCleanURL() {
		copyCleanURLForActiveTab()
	}

	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		setSitePermission(origin: origin, permissionType: permissionType, decision: decision)
	}

	func sidebarResetSitePermission(origin: String, permissionType: Int32) {
		resetSitePermission(origin: origin, permissionType: permissionType)
	}

	func sidebarClearSiteData(origin: String) {
		clearSiteData(origin: origin)
	}

	func sidebarToggleBoost(_ boostID: UUID) {
		toggleBoostEnabled(boostID)
	}

	func sidebarOpenHistoryURL(_ url: String) {
		openHistoryURL(url)
	}

	func sidebarDeleteHistoryEntry(_ id: UUID) {
		deleteHistoryEntry(id)
	}

	func sidebarClearHistory() {
		clearHistory()
	}

	func sidebarZoomIn() {
		zoomInActiveTab()
	}

	func sidebarZoomOut() {
		zoomOutActiveTab()
	}

	func sidebarResetZoom() {
		resetZoomActiveTab()
	}

	func sidebarFind() {
		openFindBar()
	}

	func sidebarPrint() {
		printActiveTab()
	}

	func sidebarToggleDevTools() {
		toggleDevToolsForActiveTab()
	}

	func sidebarOpenInlineURLBar() {
		guard state.isActiveProfileReady else { return }
		cancelContextMenu()
		if !layout.commandBar.isHidden {
			layout.commandBar.isHidden = true
			layout.commandBar.model.reset()
		}
		activeOmnibarSurface = .inlineURLBar
		let url = state.activeItem?.effectiveURL ?? ""
		let cached = state.activeFaviconStore?.image(forPageURL: url)
		let itemFavicon = state.activeItem.flatMap { state.faviconImagesByItemID[$0.id] }
		let anchorRect = layout.sidebar.urlBarAnchorFrameInSuperview
		layout.inlineURLBar.show(
			value: url,
			favicon: cached ?? itemFavicon,
			theme: state.activeSpace?.theme ?? .default,
			anchorRect: anchorRect,
			newTab: false
		)
		refresh()
	}

	func sidebarRemovePinnedItem(_ itemID: UUID) {
		removePinnedItem(itemID)
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		_ = api.pointee.request_quit?()
		return false
	}

	// MARK: - Event Handling

	private func handleProfileReady(_ event: ri_event) {
		guard let profileID = state.profileIDsByHandle[event.profile] else { return }
		state.openingProfileIDs.remove(profileID)
		let ready = event.code == Int32(RI_OK.rawValue)
		guard ready else {
			state.readyProfileIDs.remove(profileID)
			state.profileHandles.removeValue(forKey: profileID)
			state.profileIDsByHandle.removeValue(forKey: event.profile)
			state.pendingActivationItemIDs.removeValue(forKey: profileID)
			_ = api.pointee.profile_close?(event.profile)
			NSLog("Riarc: profile initialization failed (%d)", event.code)
			return
		}
		state.readyProfileIDs.insert(profileID)

		if state.faviconStores[profileID] == nil {
			let favStore = faviconStoreFactory(api, event.profile)
			favStore.open()
			state.faviconStores[profileID] = favStore
		}
		if state.omnibarHandles[profileID] == nil {
			var omnibarHandle: ri_handle = 0
			let status = api.pointee.omnibar_open?(
				event.profile,
				receiveOmnibar,
				Unmanaged.passUnretained(self).toOpaque(),
				&omnibarHandle
			) ?? RI_UNSUPPORTED
			report(status, operation: "open omnibar")
			if status == RI_OK, omnibarHandle != 0 {
				state.omnibarHandles[profileID] = omnibarHandle
			}
		}

		hydrateDormantFavicons(for: profileID)

		if state.activeSpace?.profileID == profileID {
			if isAnyOmnibarOpen {
				let text = activeOmnibarQueryText
				commandBarChanged(text, cursorUTF8: text.utf8.count)
			}
			let targetItemID = state.pendingActivationItemIDs.removeValue(forKey: profileID) ?? state.activeSpace?.activeItemID
			if let targetItemID,
			   let item = state.item(for: targetItemID),
			   item.kind == .tab,
			   item.profileID == profileID,
			   item.section == .favorite || item.spaceID == state.activeSpace?.id {
				instantiateAndAttach(item)
				refresh()
			}
		}
	}

	private func handlePopupCreated(_ event: ri_event) {
		guard event.related_tab != 0 else { return }
		guard let profileID = state.profileIDsByHandle[event.profile] ?? state.activeSpace?.profileID else { return }
		let sourceItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		let rawURL = event.url.map { String(cString: $0) } ?? ""
		let title = (rawURL.isEmpty || rawURL == "about:blank") ? "" : rawURL
		let inBackground = event.boolean_flag != 0
		insertTodayTab(
			handle: event.related_tab,
			profileID: profileID,
			sourceItem: sourceItem,
			url: rawURL.isEmpty ? nil : rawURL,
			title: title,
			insertAtTopByDefault: false,
			inBackground: inBackground
		)
	}

	private func updateURLFromNavigation(_ urlString: String, tabHandle: ri_handle, item: SidebarItemRecord) {
		guard !urlString.isEmpty else { return }
		if urlString == "about:blank" {
			let pending = state.pendingNavigations[tabHandle]
			let hasRealPending = pending != nil && pending != "about:blank"
			let hasRealExisting = (item.anchorURL != nil && !item.anchorURL!.isEmpty && item.anchorURL != "about:blank")
				|| (item.currentURL != nil && !item.currentURL!.isEmpty && item.currentURL != "about:blank")
			if hasRealPending || hasRealExisting {
				return
			}
		}
		if state.pendingNavigations[tabHandle] != nil {
			state.pendingNavigations.removeValue(forKey: tabHandle)
		}
		if urlString != item.currentURL {
			do {
				let timestamp = now()
				try store.updateNavigation(itemID: item.id, currentURL: urlString, lastActiveAt: timestamp)
				state.updateItemInMemory(item.id) {
					$0.currentURL = urlString
					$0.lastActiveAt = timestamp
				}
				state.liveTabStates[item.id]?.faviconRevision &+= 1
			} catch {
				reportStoreError(error, operation: "update navigation URL")
			}
		}
	}

	fileprivate func receive(_ event: ri_event) {
		if event.type == RI_PROFILE_READY {
			handleProfileReady(event)
			return
		}
		if event.type == RI_NEW_TAB_REQUESTED {
			perform(.newTab)
			return
		}
		if event.type == RI_POPUP_CREATED {
			handlePopupCreated(event)
			return
		}
		if event.type == RI_CONTEXT_MENU_REQUESTED {
			handleContextMenu(event: event)
			return
		}
		if event.type == RI_SCRIPT_RESULT {
			let text = event.text.map { String(cString: $0) }
			scriptTracker.handleScriptResult(
				requestID: event.request_id,
				tabHandle: event.tab,
				code: event.code,
				text: text
			)
			return
		}
		if event.type == RI_DOWNLOAD_UPDATED {
			handleDownloadUpdated(event)
			return
		}
		if activeContextMenu?.tab == event.tab {
			if event.type == RI_NAVIGATION_STARTED ||
			   event.type == RI_RENDERER_TERMINATED ||
			   event.type == RI_CLOSE_REQUESTED {
				cancelContextMenu()
			}
		}

		guard let itemID = state.itemIDsByTabHandle[event.tab],
		      let currentItem = state.item(for: itemID) else {
			if event.type == RI_RENDERER_TERMINATED {
				_ = state.consumeIntentionalClose(event.tab)
			}
			return
		}

		if event.type == RI_AUDIO_STATE_CHANGED {
			let audible = (event.boolean_flag != 0)
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			flags.isPlayingAudio = audible
			setTabExemption(flags, for: itemID)
			state.liveTabStates[itemID]?.isAudible = audible
		}
		if event.type == RI_LOAD_PROGRESS_CHANGED {
			let raw = event.progress.isFinite ? event.progress : 0.0
			state.liveTabStates[itemID]?.loadProgress = min(1.0, max(0.0, raw))
		}
		if event.type == RI_ZOOM_CHANGED {
			if event.progress.isFinite && event.progress > 0 {
				state.liveTabStates[itemID]?.zoomFactor = event.progress
			}
		}
		if event.type == RI_FIND_RESULT, let findData = event.find_result?.pointee {
			if var findState = state.liveTabStates[itemID]?.findState,
			   findState.isVisible || !findState.query.isEmpty {
				findState.numberOfMatches = max(0, findData.number_of_matches)
				findState.activeMatchOrdinal = max(0, findData.active_match_ordinal)
				findState.isSearching = (findData.final_update == 0)
				findState.lastRequestID = findData.request_id
				state.liveTabStates[itemID]?.findState = findState
			}
		}
		if event.type == RI_PERMISSION_REQUESTED {
			let origin = event.url.map { String(cString: $0) }
				?? event.text.map { String(cString: $0) }
				?? ""
			let prompt = PendingPermissionPrompt(
				requestID: event.request_id,
				tabHandle: event.tab,
				permissionType: event.code,
				origin: origin
			)
			if var runtime = state.liveTabStates[itemID],
			   !runtime.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
				runtime.pendingPermissions.append(prompt)
				state.liveTabStates[itemID] = runtime
			}
		}
		if event.type == RI_NAV_STATE_CHANGED {
			state.liveTabStates[itemID]?.canGoBack = event.code & Int32(RI_NAV_CAN_GO_BACK) != 0
			state.liveTabStates[itemID]?.canGoForward = event.code & Int32(RI_NAV_CAN_GO_FORWARD) != 0
			state.liveTabStates[itemID]?.isLoading = event.code & Int32(RI_NAV_IS_LOADING) != 0
		}
		if event.type == RI_NAVIGATION_STARTED {
			state.liveTabStates[itemID]?.isLoading = true
			state.liveTabStates[itemID]?.loadProgress = 0.0
			state.liveTabStates[itemID]?.pendingPermissions.removeAll()
			if let startedURL = event.url.map({ String(cString: $0) }),
			   !startedURL.isEmpty,
			   startedURL != "about:blank",
			   state.liveTabStates[itemID]?.observedPageTitle?.url != startedURL {
				state.liveTabStates[itemID]?.observedPageTitle = nil
			}
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			tabSleepManager.cancelProbe(for: itemID)
			recoveryMonitor.handleNavigationStarted(itemID: itemID)
		}
		if event.type == RI_NAVIGATION_FINISHED || event.type == RI_RENDERER_TERMINATED {
			state.liveTabStates[itemID]?.isLoading = false
			state.liveTabStates[itemID]?.loadProgress = 0.0
		}
		if event.type == RI_RENDERER_TERMINATED {
			var flags = tabExemptions[itemID] ?? TabExemptionFlags()
			if flags.isPlayingAudio {
				flags.isPlayingAudio = false
				setTabExemption(flags, for: itemID)
			}
			removeDevToolsTracking(for: event.tab)
			state.liveTabStates[itemID]?.isAudible = false
			state.liveTabStates[itemID]?.pendingPermissions.removeAll()
			state.liveTabStates[itemID]?.observedPageTitle = nil
			scriptTracker.cancelRequests(forTabHandle: event.tab)
			tabSleepManager.cancelProbe(for: itemID)
			let wasIntentionalClose = state.consumeIntentionalClose(event.tab)
			if !wasIntentionalClose &&
			   event.code != Int32(RI_RENDERER_EXIT_NORMAL.rawValue) {
				recoveryMonitor.markCrashed(itemID: itemID, reasonCode: event.code)
			}
		}
		if event.type == RI_FAVICON_CHANGED {
			guard event.struct_size >= MemoryLayout<ri_event>.size else { return }
			state.liveTabStates[itemID]?.faviconRevision &+= 1
			let pageURL = currentItem.effectiveURL ?? ""
			let iconURL = event.url.map { String(cString: $0) }
			let favStore = state.faviconStores[currentItem.profileID]
			if let bytes = event.favicon_png, event.favicon_png_size > 0 {
				let data = Data(bytes: bytes, count: event.favicon_png_size)
				let image = favStore?.ingest(data, pageURL: pageURL, iconURL: iconURL) ?? NSImage(data: data)
				state.faviconImagesByItemID[itemID] = image
				if let image,
				   let key = FaviconStore.canonicalURL(pageURL),
				   currentItem.profileID == state.activeSpace?.profileID {
					setActiveOmnibarFavicon(image, for: key)
				}
			} else {
				favStore?.clear(pageURL: pageURL)
				state.faviconImagesByItemID.removeValue(forKey: itemID)
			}
		}
		if event.type == RI_TITLE_CHANGED, let text = event.text {
			let newTitle = String(cString: text)
			let rawEventURL = event.url.map { String(cString: $0) }
			let hasEventURLField = (rawEventURL != nil)
			let eventURL = rawEventURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let isNonBlankEventURL = !eventURL.isEmpty && eventURL != "about:blank"
			let matchesCurrentNavigation: Bool = {
				guard !eventURL.isEmpty else { return false }
				if eventURL == currentItem.currentURL || eventURL == state.pendingNavigations[event.tab] {
					return true
				}
				return eventURL == "about:blank"
					&& currentItem.currentURL == nil
					&& (currentItem.anchorURL == nil || currentItem.anchorURL == "about:blank")
			}()
			let shouldUpdateItemTitle: Bool
			if hasEventURLField {
				if eventURL.isEmpty {
					shouldUpdateItemTitle = currentItem.currentURL != nil || currentItem.anchorURL == nil
				} else {
					shouldUpdateItemTitle = isNonBlankEventURL || matchesCurrentNavigation
				}
			} else {
				shouldUpdateItemTitle = true
			}

			if shouldUpdateItemTitle, newTitle != currentItem.title {
				do {
					let timestamp = now()
					try store.updateNavigation(
						itemID: itemID,
						currentURL: currentItem.currentURL,
						title: newTitle,
						lastActiveAt: timestamp
					)
					state.updateItemInMemory(itemID) {
						$0.title = newTitle
						$0.lastActiveAt = timestamp
					}
				} catch {
					reportStoreError(error, operation: "update navigation title")
				}
			}

			let historyTitleURL: String?
			if hasEventURLField {
				historyTitleURL = eventURL.isEmpty ? nil : eventURL
			} else {
				historyTitleURL = currentItem.currentURL
			}
			if !newTitle.isEmpty, let pageURL = historyTitleURL, Self.shouldRecordHistoryURL(pageURL) {
				state.liveTabStates[itemID]?.observedPageTitle = ObservedPageTitle(url: pageURL, title: newTitle)
				do {
					try store.updateHistoryTitle(profileID: currentItem.profileID, url: pageURL, title: newTitle)
					state.snapshot.historyEntries = try store.listHistoryEntries()
				} catch {
					reportStoreError(error, operation: "update history title")
				}
			}
		}
		if event.type == RI_NAVIGATION_STARTED || event.type == RI_NAVIGATION_FINISHED {
			if let url = event.url {
				updateURLFromNavigation(String(cString: url), tabHandle: event.tab, item: currentItem)
			}
			let refreshedItem = state.item(for: itemID) ?? currentItem
			if event.type == RI_NAVIGATION_FINISHED {
				if event.code == 0 {
					let visitedURL = event.url.map { String(cString: $0) } ?? refreshedItem.currentURL ?? ""
					if Self.shouldRecordHistoryURL(visitedURL) {
						let rawEventTitle = event.text.map { String(cString: $0) } ?? ""
						let nonEmptyEventTitle = rawEventTitle.isEmpty ? nil : rawEventTitle
						let observedTitle = state.liveTabStates[itemID]?.observedTitle(matching: visitedURL)
						let fallbackTitle = URL(string: visitedURL)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? visitedURL
						let visitTitle = nonEmptyEventTitle ?? observedTitle ?? fallbackTitle
						do {
							try store.recordHistoryVisit(
								profileID: refreshedItem.profileID,
								url: visitedURL,
								title: visitTitle,
								visitedAt: now()
							)
							state.snapshot.historyEntries = try store.listHistoryEntries()
						} catch {
							reportStoreError(error, operation: "record history visit")
						}
					}
				} else {
					state.liveTabStates[itemID]?.observedPageTitle = nil
				}
			}
			if let effective = refreshedItem.effectiveURL {
				requestCachedFavicon(for: itemID, profileID: refreshedItem.profileID, url: effective)
			}
		}
		if event.type == RI_NAVIGATION_FINISHED, let scroll = state.pendingScrollRestore[itemID] {
			let finishedURL = event.url.map { String(cString: $0) }
			let expectedURL = state.pendingNavigations[event.tab] ?? state.item(for: itemID)?.effectiveURL ?? ""
			let isIntermediateBlank = (finishedURL == "about:blank" && !expectedURL.isEmpty && expectedURL != "about:blank")
			if !isIntermediateBlank {
				state.pendingScrollRestore.removeValue(forKey: itemID)
				restoreScrollPosition(scroll, tabHandle: event.tab, itemID: itemID)
				do {
					try store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
					state.updateItemInMemory(itemID) {
						$0.isSleeping = false
						$0.savedScrollX = nil
						$0.savedScrollY = nil
					}
				} catch {
					reportStoreError(error, operation: "clear saved scroll position after wake")
				}
			}
		}
		if event.type == RI_CLOSE_REQUESTED {
			closeItem(itemID)
			return
		}
		refresh()
	}
	static func scrollRestoreScript(for scroll: SavedScrollPosition) -> String? {
		guard scroll.x.isFinite && scroll.y.isFinite else { return nil }
		let x = max(0, scroll.x)
		let y = max(0, scroll.y)
		return "window.scrollTo(\(x), \(y));"
	}

	private func handleDownloadUpdated(_ event: ri_event) {
		guard let dl = event.download?.pointee else { return }
		let targetPath = dl.target_path.map { String(cString: $0) } ?? ""
		let mimeType = dl.mime_type.map { String(cString: $0) } ?? ""
		let rawFileName = dl.file_name.map { String(cString: $0) } ?? ""
		let mappedState: DownloadState
		switch dl.state {
		case RI_DOWNLOAD_IN_PROGRESS:
			mappedState = .inProgress
		case RI_DOWNLOAD_COMPLETED:
			mappedState = .completed
		case RI_DOWNLOAD_CANCELLED:
			mappedState = .cancelled
		default:
			mappedState = .failed
		}
		if state.removedSDKDownloadIDs.contains(dl.download_id) {
			if mappedState != .inProgress {
				state.finishRemovedSDKDownload(dl.download_id)
			}
			return
		}
		let isPaused = (event.boolean_flag != 0)
		let tabItem = event.tab != 0 ? state.item(forHandle: event.tab) : nil
		guard let profileID = state.profileIDsByHandle[event.profile] ?? tabItem?.profileID else {
			return
		}

		let timestamp = now()
		let existingID = state.downloadRecordIDsBySDKID[dl.download_id]
		let existingRecord = existingID.flatMap { id in
			state.snapshot.downloads.first(where: { $0.id == id })
		}
		let fallbackName = (targetPath as NSString).lastPathComponent
		let resolvedFileName: String
		if !rawFileName.isEmpty {
			resolvedFileName = rawFileName
		} else if !fallbackName.isEmpty {
			resolvedFileName = fallbackName
		} else if let existingName = existingRecord?.fileName, !existingName.isEmpty {
			resolvedFileName = existingName
		} else {
			resolvedFileName = "Download"
		}

		let record = DownloadRecord(
			id: existingID ?? UUID(),
			sdkDownloadID: dl.download_id,
			profileID: profileID,
			fileName: resolvedFileName,
			targetPath: targetPath,
			mimeType: mimeType,
			receivedBytes: max(0, dl.received_bytes),
			totalBytes: dl.total_bytes,
			state: mappedState,
			isPaused: isPaused,
			startedAt: existingRecord?.startedAt ?? timestamp,
			updatedAt: timestamp
		)

		do {
			try store.upsertDownload(record)
		} catch {
			reportStoreError(error, operation: "upsert download")
			return
		}

		state.downloadRecordIDsBySDKID[dl.download_id] = record.id
		if let existingIndex = state.snapshot.downloads.firstIndex(where: { $0.id == record.id }) {
			state.snapshot.downloads[existingIndex] = record
		} else {
			state.snapshot.downloads.insert(record, at: 0)
		}
		state.snapshot.downloads.sort { $0.updatedAt > $1.updatedAt }

		let associatedTabID: UUID?
		if mappedState == .inProgress {
			if let tabItem {
				state.downloadTabItemIDsByRecordID[record.id] = tabItem.id
			}
			state.dismissedStackDownloadIDs.remove(record.id)
			associatedTabID = tabItem?.id ?? state.downloadTabItemIDsByRecordID[record.id]
		} else {
			let storedTabID = state.downloadTabItemIDsByRecordID.removeValue(forKey: record.id)
			associatedTabID = tabItem?.id ?? storedTabID
		}

		if let associatedTabID {
			syncDownloadExemption(forTabItemID: associatedTabID)
		}
		refresh()
	}

	private func restoreScrollPosition(_ scroll: SavedScrollPosition, tabHandle: ri_handle, itemID: UUID) {
		guard let script = Self.scrollRestoreScript(for: scroll) else { return }
		_ = evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script
		) { _ in }
	}
}

extension BrowserSessionCoordinator: TabSleepDelegate {
	func sleepEvaluationSnapshot() -> TabSleepEvaluationSnapshot {
		let loadingIDs = Set(state.liveTabStates.values.filter(\.isLoading).map(\.itemID))
		return TabSleepEvaluationSnapshot(
			schedule: state.snapshot.tabSleepSchedule,
			activeItemID: state.activeItem?.id,
			activeAttachedHandle: state.activeAttachedHandle,
			items: state.snapshot.items,
			tabHandles: state.tabHandles,
			loadingItemIDs: loadingIDs,
			exemptions: effectiveExemptions(),
			recoveryStates: recoveryMonitor.nonHealthyStates
		)
	}

	func dispatchSleepProbe(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> SleepProbeDispatchResult {
		let (requestID, status) = evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script,
			completion: completion
		)
		if status == RI_OK {
			return .dispatched(requestID: requestID)
		}
		if status == RI_UNSUPPORTED || status == RI_NOT_READY {
			return .nonInteractiveFallback
		}
		return .unavailable
	}

	func cancelScriptRequest(_ requestID: UInt64) {
		scriptTracker.cancelRequest(requestID)
	}

	func commitTabSleep(itemID: UUID, tabHandle: ri_handle, savedScroll: SavedScrollPosition?) {
		guard state.tabHandles[itemID] == tabHandle else { return }
		do {
			try store.setTabSleeping(itemID: itemID, isSleeping: true, savedScroll: savedScroll)
		} catch {
			reportStoreError(error, operation: "persist sleeping tab state")
			return
		}

		state.markIntentionalClose(tabHandle)
		if activeContextMenu?.tab == tabHandle {
			cancelContextMenu()
		}
		let status = api.pointee.tab_close?(tabHandle) ?? RI_FAILED
		report(status, operation: "close sleeping tab")
		guard status == RI_OK else {
			_ = state.consumeIntentionalClose(tabHandle)
			try? store.setTabSleeping(itemID: itemID, isSleeping: false, savedScroll: nil)
			return
		}

		scriptTracker.cancelRequests(forTabHandle: tabHandle)
		removeDevToolsTracking(for: tabHandle)
		recoveryMonitor.clearState(for: itemID)
		state.pendingScrollRestore.removeValue(forKey: itemID)
		state.tabHandles.removeValue(forKey: itemID)
		state.itemIDsByTabHandle.removeValue(forKey: tabHandle)
		state.liveTabStates.removeValue(forKey: itemID)
		state.pendingNavigations.removeValue(forKey: tabHandle)
		if state.activeAttachedHandle == tabHandle {
			state.activeAttachedHandle = nil
		}
		if var flags = tabExemptions[itemID], flags.isPlayingAudio {
			flags.isPlayingAudio = false
			setTabExemption(flags, for: itemID)
		}
		state.updateItemInMemory(itemID) {
			$0.isSleeping = true
			$0.savedScrollX = savedScroll?.x
			$0.savedScrollY = savedScroll?.y
		}
		refresh()
	}
}

extension BrowserSessionCoordinator: TabRecoveryMonitorDelegate {
	func activeRecoveryTarget() -> TabRecoveryTarget? {
		guard let activeItem = state.activeItem,
		      let handle = state.tabHandles[activeItem.id] else {
			return nil
		}
		let isLoading = state.liveTabStates[activeItem.id]?.isLoading ?? false
		return TabRecoveryTarget(
			itemID: activeItem.id,
			tabHandle: handle,
			isLoading: isLoading,
			isSleeping: activeItem.isSleeping
		)
	}

	func dispatchHangHeartbeat(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> UInt64? {
		let (requestID, status) = evaluateJavaScript(
			tabHandle: tabHandle,
			itemID: itemID,
			script: script,
			completion: completion
		)
		return status == RI_OK ? requestID : nil
	}

	func recoveryStateDidChange(for itemID: UUID) {
		if recoveryMonitor.state(for: itemID) != .healthy {
			if var findState = state.liveTabStates[itemID]?.findState, findState.isVisible {
				findState.isVisible = false
				findState.isSearching = false
				state.liveTabStates[itemID]?.findState = findState
				if let handle = state.tabHandles[itemID] {
					_ = api.pointee.tab_stop_find?(handle, 1)
				}
			}
		}
		refresh()
	}
}

private let receiveEvent: ri_event_callback = { context, event in
	guard let context, let event else { return }
	Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receive(event.pointee)
}
private var coordinator: BrowserSessionCoordinator?

@_cdecl("riarc_client_stop")
public func riarcClientStop() {
	coordinator?.stop()
	coordinator = nil
}

private let receiveOmnibar: ri_omnibar_callback = { context, snapshot in
	guard let context, let snapshot else { return }
	Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receiveCompletion(snapshot.pointee)
}

@_cdecl("riarc_client_start_v2")
public func riarcClientStart(_ api: UnsafePointer<ri_api_v2>?) -> Int32 {
	guard let api, api.pointee.api_version == RI_API_VERSION_2,
	      api.pointee.omnibar_open != nil, api.pointee.omnibar_query != nil,
	      api.pointee.omnibar_accept != nil, api.pointee.omnibar_cancel != nil,
	      api.pointee.omnibar_close != nil else { return 1 }
	let databaseURL = WorkspaceStoragePath.resolveDatabaseURL()
	do {
		let store = try WorkspaceStore(databaseURL: databaseURL)
		try store.bootstrapIfNeeded()
		coordinator = BrowserSessionCoordinator(api: api, store: store)
		return 0
	} catch {
		NSLog("Riarc: failed to open workspace store at %@: %@", databaseURL.path, String(describing: error))
		return 1
	}
}
