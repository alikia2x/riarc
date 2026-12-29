import AppKit
import Combine
import Foundation

// MARK: - Decoupled Reactive Extensions View State

/// Decoupled observable state for all extension UI surfaces (URL bar, Split View
/// pane top bars, and Site Controls popover). Extension badge ticks, icon refreshes,
/// pin toggles, and installs publish exclusively through this object so sidebar
/// structural snapshots and tree caches are never invalidated.
final class ExtensionsViewState: ObservableObject {
	@Published private(set) var activeProfileID: UUID?
	@Published private(set) var extensions: [SDKExtensionInfo] = []
	@Published private(set) var pinnedExtensions: [SDKExtensionInfo] = []
	@Published private(set) var commands: [SDKExtensionCommand] = []
	@Published private(set) var activePopupExtensionID: String?
	@Published private(set) var activePopupTabHandle: ri_handle = 0
	@Published private(set) var extensionsByTabHandle: [ri_handle: [SDKExtensionInfo]] = [:]
	@Published private(set) var updateRevision: UInt64 = 0

	private var decodedIconsByExtensionID: [String: (data: Data, image: NSImage)] = [:]

	var onInvokeAction: ((String, ri_handle?, NSView?, NSRect?) -> Void)?
	var onPresentContextMenu: ((String, ri_handle?, NSView, NSEvent?) -> Void)?
	var onTogglePin: ((String, Bool) -> Void)?
	var onOpenAddExtension: (() -> Void)?
	var onOpenManageExtensions: (() -> Void)?

	var enabledExtensions: [SDKExtensionInfo] {
		extensions.filter(\.isEnabled)
	}

	func pinnedExtensions(forTabHandle tabHandle: ri_handle?) -> [SDKExtensionInfo] {
		if let tabHandle, tabHandle != 0, let tabExts = extensionsByTabHandle[tabHandle] {
			return tabExts.filter { $0.isEnabled && $0.isPinned }
		}
		return pinnedExtensions
	}

	func enabledExtensions(forTabHandle tabHandle: ri_handle?) -> [SDKExtensionInfo] {
		if let tabHandle, tabHandle != 0, let tabExts = extensionsByTabHandle[tabHandle] {
			return tabExts.filter(\.isEnabled)
		}
		return enabledExtensions
	}

	func iconImage(for extensionInfo: SDKExtensionInfo) -> NSImage? {
		guard !extensionInfo.iconPNGData.isEmpty else { return nil }
		if let cached = decodedIconsByExtensionID[extensionInfo.id],
		   cached.data == extensionInfo.iconPNGData {
			return cached.image
		}
		guard let image = NSImage(data: extensionInfo.iconPNGData) else { return nil }
		image.isTemplate = false
		decodedIconsByExtensionID[extensionInfo.id] = (extensionInfo.iconPNGData, image)
		return image
	}

	func iconImage(forExtensionID extensionID: String) -> NSImage? {
		if let ext = extensions.first(where: { $0.id == extensionID }) {
			return iconImage(for: ext)
		}
		return decodedIconsByExtensionID[extensionID]?.image
	}

	func actionCommand(forExtensionID extensionID: String) -> SDKExtensionCommand? {
		commands.first { $0.extensionID == extensionID && $0.isActionCommand && $0.isActive }
	}

	func apply(
		profileID: UUID?,
		extensions: [SDKExtensionInfo],
		commands: [SDKExtensionCommand],
		tabSnapshots: [ri_handle: [SDKExtensionInfo]]? = nil
	) {
		let nextPinned = extensions.filter { $0.isEnabled && $0.isPinned }
		let profileChanged = activeProfileID != profileID
		let extensionsChanged = self.extensions != extensions
		let pinnedChanged = self.pinnedExtensions != nextPinned
		let commandsChanged = self.commands != commands
		let tabSnapshotsChanged = tabSnapshots.map { $0 != self.extensionsByTabHandle } ?? false

		guard profileChanged || extensionsChanged || pinnedChanged || commandsChanged || tabSnapshotsChanged else {
			return
		}
		if profileChanged {
			activeProfileID = profileID
			decodedIconsByExtensionID.removeAll()
		}
		if extensionsChanged {
			self.extensions = extensions
		}
		if pinnedChanged {
			self.pinnedExtensions = nextPinned
		}
		if commandsChanged {
			self.commands = commands
		}
		if let tabSnapshots, tabSnapshotsChanged {
			self.extensionsByTabHandle = tabSnapshots
		} else if profileChanged {
			self.extensionsByTabHandle.removeAll()
		}
		updateRevision &+= 1
	}

	func updateActivePopup(extensionID: String?, tabHandle: ri_handle) {
		if activePopupExtensionID != extensionID || activePopupTabHandle != tabHandle {
			activePopupExtensionID = extensionID
			activePopupTabHandle = tabHandle
		}
	}

	func isPopupActive(forExtensionID extensionID: String, tabHandle: ri_handle?) -> Bool {
		guard activePopupExtensionID == extensionID else { return false }
		if let tabHandle, tabHandle != 0 {
			return activePopupTabHandle == tabHandle
		}
		return true
	}

	func reset() {
		activeProfileID = nil
		extensions = []
		pinnedExtensions = []
		commands = []
		activePopupExtensionID = nil
		activePopupTabHandle = 0
		extensionsByTabHandle.removeAll()
		decodedIconsByExtensionID.removeAll()
	}
}

// MARK: - Reload Page Prompt Info

struct ExtensionReloadPromptInfo: Equatable, Sendable {
	let extensionID: String
	let extensionName: String
	let iconPNGData: Data
	let tabHandle: ri_handle
	let pageHost: String
}

// MARK: - Extensions Controller

protocol ExtensionsControllerDelegate: AnyObject {
	func extensionsControllerActiveTabContext() -> (
		profileID: UUID?,
		profileHandle: ri_handle?,
		windowHandle: ri_handle?,
		tabHandle: ri_handle?,
		tabURL: String?,
		splitTabHandles: [ri_handle]
	)
	func extensionsControllerProfileID(forHandle profileHandle: ri_handle) -> UUID?
	func extensionsControllerProfileHandle(forID profileID: UUID) -> ri_handle?
	func extensionsControllerAnchorScreenRect(forExtensionID extensionID: String, preferredView: NSView?) -> NSRect?
	func extensionsControllerPresentPopup(event: SDKExtensionPopupEvent, anchorScreenRect: NSRect?)
	func extensionsControllerResizePopup(event: SDKExtensionPopupEvent)
	func extensionsControllerClosePopup(popupHandle: ri_handle, initiatedBySDK: Bool)
	func extensionsControllerActivePopupHandle() -> (handle: ri_handle, extensionID: String, tabHandle: ri_handle)?
	func extensionsControllerCanPresentPrompt() -> Bool
	func extensionsControllerPresentPrompt(_ request: SDKExtensionPromptRequest)
	func extensionsControllerDismissPrompt(requestID: UInt64)
	func extensionsControllerDidCompleteInstall(extensionID: String, extensionName: String, profileID: UUID)
	func extensionsControllerDidFailInstall(message: String, profileID: UUID)
	func extensionsControllerDidUpdateActiveExtensions()
	func extensionsControllerIsWindowVisibleForMenus() -> Bool
}

final class ExtensionsController {
	private struct ProfileCache {
		var extensions: [SDKExtensionInfo] = []
		var commands: [SDKExtensionCommand] = []
		var lastTabHandle: ri_handle = 0
	}

	let sdkBridge: SDKBridge
	let preferences: BrowserPreferences
	let viewState = ExtensionsViewState()
	weak var delegate: ExtensionsControllerDelegate?

	private var cacheByProfileID: [UUID: ProfileCache] = [:]
	private var pendingPromptQueue: [SDKExtensionPromptRequest] = []
	private(set) var presentedPrompt: SDKExtensionPromptRequest?
	private var pendingPopupAnchorRect: NSRect?
	private var pendingPopupAnchorExtensionID: String?
	private var activeActionMenuRequestID: UInt64?

	/// Default window identifier used when `invokeAction` is called without an explicit window ID.
	var defaultWindowID: WindowID = WindowID()
	/// Synchronous callback invoked immediately when `tab_invoke_extension_action` returns a valid `out_popup`.
	var onPopupActionInvoked: ((ri_handle, String, ri_handle, WindowID, NSRect?) -> Void)?
	/// Lookup/consumption callback invoked when `RI_EXTENSION_POPUP_OPENED` drains asynchronously.
	var onConsumePopupAttribution: ((ri_handle) -> ExtensionPopupAttribution?)?
	/// Cleanup callback invoked when `RI_EXTENSION_POPUP_CLOSED` drains.
	var onPopupClosed: ((ri_handle) -> Void)?

	/// Test hook allowing headless menu selection verification without opening an AppKit tracking loop.
	var actionMenuPresenterOverride: ((SDKExtensionActionMenuSnapshot, NSView) -> Int32?)?

	init(sdkBridge: SDKBridge, preferences: BrowserPreferences = .shared) {
		self.sdkBridge = sdkBridge
		self.preferences = preferences
		wireViewStateCallbacks()
	}

	private func wireViewStateCallbacks() {
		viewState.onInvokeAction = { [weak self] extensionID, explicitTabHandle, anchorView, explicitRect in
			guard let self else { return }
			let anchorRect = explicitRect ?? self.delegate?.extensionsControllerAnchorScreenRect(
				forExtensionID: extensionID,
				preferredView: anchorView
			)
			_ = self.invokeAction(
				extensionID: extensionID,
				tabHandle: explicitTabHandle,
				anchorScreenRect: anchorRect
			)
		}
		viewState.onPresentContextMenu = { [weak self] extensionID, explicitTabHandle, anchorView, event in
			self?.presentActionContextMenu(
				extensionID: extensionID,
				tabHandle: explicitTabHandle,
				anchorView: anchorView,
				event: event
			)
		}
		viewState.onTogglePin = { [weak self] extensionID, pinned in
			guard let self else { return }
			_ = self.setPinned(pinned, extensionID: extensionID)
		}
	}

	// MARK: - Active Context & Refresh

	func syncActiveContext(forceRefresh: Bool = true) {
		guard let ctx = delegate?.extensionsControllerActiveTabContext(),
		      let profileID = ctx.profileID else {
			viewState.reset()
			return
		}

		// Immediately swap viewState to cached profile extensions so Space/Profile switch is instant.
		if let cached = cacheByProfileID[profileID] {
			viewState.apply(
				profileID: profileID,
				extensions: cached.extensions,
				commands: cached.commands
			)
		} else if viewState.activeProfileID != profileID {
			viewState.apply(profileID: profileID, extensions: [], commands: [])
		}

		guard forceRefresh,
		      let profileHandle = ctx.profileHandle,
		      profileHandle != 0,
		      sdkBridge.hasExtensionsAPI else {
			delegate?.extensionsControllerDidUpdateActiveExtensions()
			return
		}

		refreshProfile(
			profileID: profileID,
			profileHandle: profileHandle,
			tabHandle: ctx.tabHandle ?? 0,
			tabURL: ctx.tabURL,
			splitTabHandles: ctx.splitTabHandles
		)
	}

	func refreshProfile(
		profileID: UUID,
		profileHandle: ri_handle,
		tabHandle: ri_handle,
		tabURL: String? = nil,
		splitTabHandles: [ri_handle] = []
	) {
		guard profileHandle != 0, sdkBridge.hasExtensionsAPI else { return }
		let (listed, listStatus) = sdkBridge.listExtensions(profile: profileHandle, tab: tabHandle)
		guard listStatus == RI_OK else { return }

		let commands: [SDKExtensionCommand]
		if sdkBridge.hasExtensionCommandsAPI {
			let (listedCommands, cmdStatus) = sdkBridge.listExtensionCommands(profile: profileHandle)
			commands = (cmdStatus == RI_OK) ? listedCommands : (cacheByProfileID[profileID]?.commands ?? [])
		} else {
			commands = []
		}

		var cache = cacheByProfileID[profileID] ?? ProfileCache()
		cache.extensions = listed
		cache.commands = commands
		cache.lastTabHandle = tabHandle
		cacheByProfileID[profileID] = cache

		if delegate?.extensionsControllerActiveTabContext().profileID == profileID {
			var tabSnapshots: [ri_handle: [SDKExtensionInfo]] = [:]
			if tabHandle != 0 {
				tabSnapshots[tabHandle] = listed
			}
			for splitTab in splitTabHandles where splitTab != 0 && splitTab != tabHandle {
				let (paneExts, paneStatus) = sdkBridge.listExtensions(profile: profileHandle, tab: splitTab)
				if paneStatus == RI_OK {
					tabSnapshots[splitTab] = paneExts
				}
			}
			viewState.apply(
				profileID: profileID,
				extensions: listed,
				commands: commands,
				tabSnapshots: tabSnapshots
			)
			delegate?.extensionsControllerDidUpdateActiveExtensions()
		}
	}

	func cachedExtensions(forProfileID profileID: UUID) -> [SDKExtensionInfo] {
		cacheByProfileID[profileID]?.extensions ?? []
	}

	func cachedCommands(forProfileID profileID: UUID) -> [SDKExtensionCommand] {
		cacheByProfileID[profileID]?.commands ?? []
	}

	func removeProfileCache(_ profileID: UUID) {
		cacheByProfileID.removeValue(forKey: profileID)
		if viewState.activeProfileID == profileID {
			viewState.reset()
		}
	}

	func cancelPrompts(forProfileHandle profileHandle: ri_handle) {
		guard profileHandle != 0 else { return }
		let matchingQueued = pendingPromptQueue.filter { $0.profileHandle == profileHandle }
		pendingPromptQueue.removeAll { $0.profileHandle == profileHandle }
		for req in matchingQueued {
			_ = sdkBridge.respondExtensionPrompt(requestID: req.requestID, decision: .cancel)
		}
		if let active = presentedPrompt, active.profileHandle == profileHandle {
			presentedPrompt = nil
			delegate?.extensionsControllerDismissPrompt(requestID: active.requestID)
			_ = sdkBridge.respondExtensionPrompt(requestID: active.requestID, decision: .cancel)
			presentNextQueuedPromptIfNeeded()
		}
	}

	// MARK: - Profile Mutations (Chromium Profile as Single Source of Truth)

	@discardableResult
	func setPinned(_ pinned: Bool, extensionID: String, profileID: UUID? = nil) -> ri_status {
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		let status = sdkBridge.setExtensionPinned(
			profile: targetProfileHandle,
			extensionID: extensionID,
			pinned: pinned
		)
		if status == RI_OK {
			syncActiveContext(forceRefresh: true)
		}
		return status
	}

	@discardableResult
	func movePinnedExtension(extensionID: String, toIndex targetIndex: Int, profileID: UUID? = nil) -> ri_status {
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		let status = sdkBridge.movePinnedExtension(
			profile: targetProfileHandle,
			extensionID: extensionID,
			targetIndex: targetIndex
		)
		if status == RI_OK {
			syncActiveContext(forceRefresh: true)
		}
		return status
	}

	@discardableResult
	func setEnabled(_ enabled: Bool, extensionID: String, profileID: UUID? = nil) -> ri_status {
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		let status = sdkBridge.setExtensionEnabled(
			profile: targetProfileHandle,
			extensionID: extensionID,
			enabled: enabled
		)
		if status == RI_OK {
			syncActiveContext(forceRefresh: true)
		}
		return status
	}

	@discardableResult
	func uninstallExtension(extensionID: String, showPrompt: Bool = true, profileID: UUID? = nil) -> ri_status {
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		return sdkBridge.uninstallExtension(
			profile: targetProfileHandle,
			extensionID: extensionID,
			showPrompt: showPrompt
		)
	}

	@discardableResult
	func installUnpackedExtension(at directoryPath: String, profileID: UUID? = nil) -> ri_status {
		let trimmed = directoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return RI_INVALID_ARGUMENT }
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		return sdkBridge.installUnpackedExtension(profile: targetProfileHandle, directoryPath: trimmed)
	}

	@discardableResult
	func installCrxExtension(at crxPath: String, profileID: UUID? = nil) -> ri_status {
		let trimmed = crxPath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return RI_INVALID_ARGUMENT }
		guard let targetProfileHandle = resolveProfileHandle(for: profileID) else {
			return RI_NOT_READY
		}
		return sdkBridge.installCrxExtension(profile: targetProfileHandle, crxPath: trimmed)
	}

	// MARK: - Action Invocation & Right-Click Context Menu

	@discardableResult
	func invokeAction(
		extensionID: String,
		tabHandle explicitTabHandle: ri_handle? = nil,
		windowID: WindowID? = nil,
		anchorScreenRect: NSRect? = nil
	) -> ri_status {
		guard sdkBridge.hasExtensionsAPI else { return RI_UNSUPPORTED }

		guard let ctx = delegate?.extensionsControllerActiveTabContext(),
		      let targetTab = explicitTabHandle ?? ctx.tabHandle,
		      targetTab != 0 else {
			return RI_NOT_READY
		}

		// Clicking the currently open popup's toolbar icon for the same (extensionID, tabHandle)
		// toggles it closed. Clicking the same extension on a different Split View pane switches to that pane.
		if let activePopup = delegate?.extensionsControllerActivePopupHandle(),
		   activePopup.extensionID == extensionID,
		   activePopup.tabHandle == 0 || activePopup.tabHandle == targetTab {
			delegate?.extensionsControllerClosePopup(popupHandle: activePopup.handle, initiatedBySDK: false)
			return RI_OK
		}

		pendingPopupAnchorRect = anchorScreenRect
		pendingPopupAnchorExtensionID = extensionID

		let (popupHandle, status) = sdkBridge.invokeExtensionAction(tab: targetTab, extensionID: extensionID)
		if status == RI_OK && popupHandle != 0 {
			onPopupActionInvoked?(popupHandle, extensionID, targetTab, windowID ?? defaultWindowID, anchorScreenRect)
		} else {
			if pendingPopupAnchorExtensionID == extensionID {
				pendingPopupAnchorRect = nil
				pendingPopupAnchorExtensionID = nil
			}
		}
		return status
	}

	func presentActionContextMenu(
		extensionID: String,
		tabHandle explicitTabHandle: ri_handle? = nil,
		anchorView: NSView,
		event: NSEvent? = nil
	) {
		guard sdkBridge.hasExtensionsAPI else { return }
		guard let ctx = delegate?.extensionsControllerActiveTabContext(),
		      let targetTab = explicitTabHandle ?? ctx.tabHandle,
		      targetTab != 0 else {
			return
		}

		dismissActiveActionMenuIfNeeded()

		let (menuSnapshot, status) = sdkBridge.queryExtensionActionMenu(tab: targetTab, extensionID: extensionID)
		guard status == RI_OK, let menuSnapshot else { return }

		activeActionMenuRequestID = menuSnapshot.requestID

		if let override = actionMenuPresenterOverride {
			let selected = override(menuSnapshot, anchorView)
			completeActionMenu(requestID: menuSnapshot.requestID, selectedCommandID: selected)
			return
		}

		guard delegate?.extensionsControllerIsWindowVisibleForMenus() == true else {
			completeActionMenu(requestID: menuSnapshot.requestID, selectedCommandID: nil)
			return
		}

		let receiver = ExtensionActionMenuReceiver()
		let menu = ExtensionActionMenuBuilder.buildMenu(from: menuSnapshot, receiver: receiver)
		if menu.numberOfItems == 0 {
			completeActionMenu(requestID: menuSnapshot.requestID, selectedCommandID: nil)
			return
		}

		if let event {
			NSMenu.popUpContextMenu(menu, with: event, for: anchorView)
		} else {
			menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorView.bounds.minY - 4), in: anchorView)
		}

		completeActionMenu(requestID: menuSnapshot.requestID, selectedCommandID: receiver.selectedCommandID)
	}

	private func completeActionMenu(requestID: UInt64, selectedCommandID: Int32?) {
		guard activeActionMenuRequestID == requestID else { return }
		activeActionMenuRequestID = nil
		if let selectedCommandID {
			_ = sdkBridge.executeExtensionActionMenu(requestID: requestID, commandID: selectedCommandID)
			syncActiveContext(forceRefresh: true)
		} else {
			_ = sdkBridge.dismissExtensionActionMenu(requestID: requestID)
		}
	}

	func dismissActiveActionMenuIfNeeded() {
		guard let requestID = activeActionMenuRequestID else { return }
		activeActionMenuRequestID = nil
		_ = sdkBridge.dismissExtensionActionMenu(requestID: requestID)
	}

	// MARK: - Keyboard Commands (chrome.commands)

	func handleKeyEquivalent(_ event: NSEvent) -> Bool {
		guard sdkBridge.hasExtensionCommandsAPI else { return false }
		guard let accel = ExtensionKeyCodeMapper.chromiumAccelerator(from: event) else {
			return false
		}
		guard let ctx = delegate?.extensionsControllerActiveTabContext(),
		      let profileID = ctx.profileID,
		      let profileHandle = ctx.profileHandle,
		      profileHandle != 0 else {
			return false
		}

		// Never override a user-customized RiArc shortcut.
		if let binding = ShortcutBinding(event: event),
		   preferences.isCustomizedShortcutBinding(binding) {
			return false
		}

		// Fast in-memory check against active profile's registered commands so unrelated
		// keystrokes incur zero C ABI overhead.
		let commands = cacheByProfileID[profileID]?.commands ?? viewState.commands
		guard commands.contains(where: { $0.isActive && $0.keyCode == accel.keyCode && $0.modifiers == accel.modifiers }) else {
			return false
		}

		let windowHandle = ctx.windowHandle ?? 0
		let (handled, status) = sdkBridge.dispatchExtensionAccelerator(
			profile: profileHandle,
			window: windowHandle,
			keyCode: accel.keyCode,
			modifiers: accel.modifiers
		)
		return status == RI_OK && handled
	}

	@discardableResult
	func dispatchNamedCommand(extensionID: String, commandName: String) -> ri_status {
		guard sdkBridge.hasExtensionCommandsAPI else { return RI_UNSUPPORTED }
		guard let ctx = delegate?.extensionsControllerActiveTabContext(),
		      let profileHandle = ctx.profileHandle,
		      profileHandle != 0 else {
			return RI_NOT_READY
		}
		return sdkBridge.dispatchExtensionCommand(
			profile: profileHandle,
			window: ctx.windowHandle ?? 0,
			extensionID: extensionID,
			commandName: commandName
		)
	}

	/// Returns an NSMenuItem key equivalent for an extension's action shortcut only when
	/// it does not collide with any effective RiArc shortcut binding.
	func safeMenuKeyEquivalent(forExtensionID extensionID: String) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
		guard let cmd = viewState.actionCommand(forExtensionID: extensionID),
		      let eq = cmd.menuKeyEquivalent,
		      let binding = cmd.shortcutBinding else {
			return nil
		}
		if preferences.matchesAnyEffectiveRiArcShortcut(binding) {
			return nil
		}
		return eq
	}

	// MARK: - SDK Event Handling

	func handleEvent(_ rawEvent: ri_event) -> Bool {
		var copy = rawEvent
		return withUnsafePointer(to: &copy) { ptr in
			guard let event = EngineEvent(
				rawEventPtr: ptr,
				hasExtendedContextMenuFields: sdkBridge.hasSavePageAPI
			) else {
				return false
			}
			return handleEvent(event)
		}
	}

	func handleEvent(_ event: EngineEvent) -> Bool {
		switch event.type {
		case RI_EXTENSIONS_CHANGED:
			handleExtensionsChanged(event)
			return true
		case RI_EXTENSION_POPUP_OPENED:
			handlePopupOpened(event)
			return true
		case RI_EXTENSION_POPUP_RESIZED:
			handlePopupResized(event)
			return true
		case RI_EXTENSION_POPUP_CLOSED:
			handlePopupClosed(event)
			return true
		case RI_EXTENSION_PROMPT_REQUESTED:
			handlePromptRequested(event)
			return true
		case RI_EXTENSION_PROMPT_CANCELLED:
			handlePromptCancelled(event)
			return true
		case RI_EXTENSION_INSTALL_COMPLETED:
			handleInstallCompleted(event)
			return true
		case RI_EXTENSION_INSTALL_FAILED:
			handleInstallFailed(event)
			return true
		default:
			return false
		}
	}

	private func handleExtensionsChanged(_ event: EngineEvent) {
		guard let profileID = delegate?.extensionsControllerProfileID(forHandle: event.profile) else {
			return
		}
		let ctx = delegate?.extensionsControllerActiveTabContext()
		let isActiveProfile = (ctx?.profileID == profileID)
		let tabHandle = isActiveProfile ? (ctx?.tabHandle ?? 0) : (event.tab != 0 ? event.tab : 0)
		let tabURL = isActiveProfile ? ctx?.tabURL : nil
		let splitTabs = isActiveProfile ? (ctx?.splitTabHandles ?? []) : []
		refreshProfile(
			profileID: profileID,
			profileHandle: event.profile,
			tabHandle: tabHandle,
			tabURL: tabURL,
			splitTabHandles: splitTabs
		)
	}

	private func handlePopupOpened(_ event: EngineEvent) {
		guard let popupEvent = event.extensionPopup,
		      popupEvent.popupHandle != 0 else {
			return
		}
		let attribution = onConsumePopupAttribution?(popupEvent.popupHandle)
		let anchorRect: NSRect?
		if let attributedRect = attribution?.anchorScreenRect {
			anchorRect = attributedRect
		} else if attribution != nil {
			anchorRect = delegate?.extensionsControllerAnchorScreenRect(
				forExtensionID: popupEvent.extensionID,
				preferredView: nil
			)
		} else if pendingPopupAnchorExtensionID == popupEvent.extensionID, let saved = pendingPopupAnchorRect {
			anchorRect = saved
		} else {
			anchorRect = delegate?.extensionsControllerAnchorScreenRect(
				forExtensionID: popupEvent.extensionID,
				preferredView: nil
			)
		}
		if pendingPopupAnchorExtensionID == popupEvent.extensionID {
			pendingPopupAnchorRect = nil
			pendingPopupAnchorExtensionID = nil
		}
		viewState.updateActivePopup(extensionID: popupEvent.extensionID, tabHandle: popupEvent.tabHandle)
		delegate?.extensionsControllerPresentPopup(event: popupEvent, anchorScreenRect: anchorRect)
	}

	private func handlePopupResized(_ event: EngineEvent) {
		guard let popupEvent = event.extensionPopup,
		      popupEvent.popupHandle != 0 else {
			return
		}
		delegate?.extensionsControllerResizePopup(event: popupEvent)
	}

	private func handlePopupClosed(_ event: EngineEvent) {
		let popupHandle = event.extensionPopup?.popupHandle ?? event.relatedTab
		guard popupHandle != 0 else { return }
		onPopupClosed?(popupHandle)
		if let active = delegate?.extensionsControllerActivePopupHandle(), active.handle == popupHandle {
			viewState.updateActivePopup(extensionID: nil, tabHandle: 0)
		}
		delegate?.extensionsControllerClosePopup(popupHandle: popupHandle, initiatedBySDK: true)
	}

	private func handlePromptRequested(_ event: EngineEvent) {
		guard let request = event.extensionPrompt else {
			_ = sdkBridge.respondExtensionPrompt(requestID: event.requestID, decision: .cancel)
			return
		}
		if presentedPrompt == nil && delegate?.extensionsControllerCanPresentPrompt() != false {
			presentedPrompt = request
			delegate?.extensionsControllerPresentPrompt(request)
		} else {
			pendingPromptQueue.append(request)
		}
	}

	private func handlePromptCancelled(_ event: EngineEvent) {
		let requestID = event.requestID
		if presentedPrompt?.requestID == requestID {
			presentedPrompt = nil
			delegate?.extensionsControllerDismissPrompt(requestID: requestID)
			presentNextQueuedPromptIfNeeded()
			return
		}
		pendingPromptQueue.removeAll { $0.requestID == requestID }
	}

	func resolvePrompt(requestID: UInt64, decision: SDKExtensionPromptDecision) {
		guard presentedPrompt?.requestID == requestID else {
			if let idx = pendingPromptQueue.firstIndex(where: { $0.requestID == requestID }) {
				pendingPromptQueue.remove(at: idx)
				_ = sdkBridge.respondExtensionPrompt(requestID: requestID, decision: decision)
			}
			return
		}
		presentedPrompt = nil
		delegate?.extensionsControllerDismissPrompt(requestID: requestID)
		_ = sdkBridge.respondExtensionPrompt(requestID: requestID, decision: decision)
		presentNextQueuedPromptIfNeeded()
	}

	func presentNextQueuedPromptIfNeeded() {
		guard presentedPrompt == nil,
		      !pendingPromptQueue.isEmpty,
		      delegate?.extensionsControllerCanPresentPrompt() != false else {
			return
		}
		let next = pendingPromptQueue.removeFirst()
		presentedPrompt = next
		delegate?.extensionsControllerPresentPrompt(next)
	}

	private func handleInstallCompleted(_ event: EngineEvent) {
		let extID = event.text ?? ""
		let extName = event.url ?? extID
		if !extID.isEmpty && preferences.pinNewExtensionsToToolbar && event.profile != 0 {
			_ = sdkBridge.setExtensionPinned(profile: event.profile, extensionID: extID, pinned: true)
		}
		if let profileID = delegate?.extensionsControllerProfileID(forHandle: event.profile) {
			let ctx = delegate?.extensionsControllerActiveTabContext()
			let isActiveProfile = (ctx?.profileID == profileID)
			refreshProfile(
				profileID: profileID,
				profileHandle: event.profile,
				tabHandle: isActiveProfile ? (ctx?.tabHandle ?? 0) : 0,
				tabURL: isActiveProfile ? ctx?.tabURL : nil,
				splitTabHandles: isActiveProfile ? (ctx?.splitTabHandles ?? []) : []
			)
			delegate?.extensionsControllerDidCompleteInstall(
				extensionID: extID,
				extensionName: extName,
				profileID: profileID
			)
		}
	}

	private func handleInstallFailed(_ event: EngineEvent) {
		let message = event.text ?? "Extension installation failed."
		if let profileID = delegate?.extensionsControllerProfileID(forHandle: event.profile) {
			delegate?.extensionsControllerDidFailInstall(message: message, profileID: profileID)
		}
	}

	// MARK: - Shutdown

	func shutdown() {
		dismissActiveActionMenuIfNeeded()
		if let active = presentedPrompt {
			presentedPrompt = nil
			_ = sdkBridge.respondExtensionPrompt(requestID: active.requestID, decision: .cancel)
		}
		let queued = pendingPromptQueue
		pendingPromptQueue.removeAll()
		for req in queued {
			_ = sdkBridge.respondExtensionPrompt(requestID: req.requestID, decision: .cancel)
		}
		pendingPopupAnchorRect = nil
		pendingPopupAnchorExtensionID = nil
		cacheByProfileID.removeAll()
		viewState.reset()
	}

	// MARK: - Helpers

	private func resolveProfileHandle(for profileID: UUID?) -> ri_handle? {
		if let profileID {
			return delegate?.extensionsControllerProfileHandle(forID: profileID)
		}
		return delegate?.extensionsControllerActiveTabContext().profileHandle
	}
}
