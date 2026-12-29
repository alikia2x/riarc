import AppKit
import Foundation

struct SavePageDestination: Equatable, Sendable {
	let mainFilePath: String
	let resourcesDir: String?
	let saveType: ri_save_page_type
}

struct PendingAuthRequest {
	let requestID: UInt64
	let tabHandle: ri_handle
	let challenge: SDKAuthChallenge
}

struct PendingJsDialogRequest {
	let requestID: UInt64
	let tabHandle: ri_handle
	let dialog: SDKJsDialog
}

enum QueuedWebPlatformModal: Equatable {
	case auth(UInt64)
	case jsDialog(UInt64)
}

/// Snapshot of an active modal dismissed from a source window with `notify: false`
/// during cross-window tab transfer (`adoptTab`), ready to present in the target window.
struct TransferredWebPlatformModal: Equatable {
	let entry: QueuedWebPlatformModal
	let tabHandle: ri_handle
}

struct BeforeUnloadCompletionOutcome: Equatable {
	var closeItemID: UUID?
	var shouldRequestQuit = false
}

/// Process-scoped controller owning JS dialogs, HTTP Auth challenges,
/// Permission Prompts, Password/Autofill prompt state, and `beforeunload` modal queue.
final class WebPlatformModalController {
	private let engineGateway: EngineGateway

	var pendingAuthRequests: [UInt64: PendingAuthRequest] = [:]
	var pendingJsDialogs: [UInt64: PendingJsDialogRequest] = [:]
	var modalQueue: [QueuedWebPlatformModal] = []
	var activeModal: QueuedWebPlatformModal?

	var pendingBeforeUnloadCloseItemIDs: [ri_handle: UUID] = [:]
	var pendingBeforeUnloadQuitQueue: [ri_handle] = []
	var activeBeforeUnloadQuitHandle: ri_handle?
	var pendingBeforeUnloadBypassHandles: Set<ri_handle> = []
	var pendingQuitAfterBeforeUnload = false

	let credentialPopoverController = StageCredentialPopoverController()
	let credentialPopoverModel = StageCredentialPopoverModel()
	var savePagePanelProvider: (String, String) -> SavePageDestination?
	var isStoppedProvider: () -> Bool = { false }
	var onPrepareForOverlayFocus: () -> Void = {}

	private var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	var activeAuthModalRequestID: UInt64? {
		if case .auth(let id) = activeModal { return id }
		return nil
	}

	var activeJsDialogModalRequestID: UInt64? {
		if case .jsDialog(let id) = activeModal { return id }
		return nil
	}

	init(
		engineGateway: EngineGateway,
		savePagePanelProvider: @escaping (String, String) -> SavePageDestination? = { title, url in
			BrowserSessionCoordinator.defaultSavePageDestination(suggestedTitle: title, currentURL: url)
		}
	) {
		self.engineGateway = engineGateway
		self.savePagePanelProvider = savePagePanelProvider
	}

	// MARK: - Unified FIFO Modal Queue & Window Transfer

	private func enqueueModal(_ entry: QueuedWebPlatformModal, in window: NSWindow) {
		if activeModal != entry && !modalQueue.contains(entry) {
			modalQueue.append(entry)
		}
		presentNextModalIfNeeded(in: window)
	}

	func presentNextModalIfNeeded(in window: NSWindow) {
		guard !isStoppedProvider(), activeModal == nil, !ArcModalPresenter.isPresented(in: window) else { return }
		while !modalQueue.isEmpty {
			let next = modalQueue.removeFirst()
			switch next {
			case .auth(let id):
				guard let request = pendingAuthRequests[id] else { continue }
				presentAuthModal(for: request, in: window)
				return
			case .jsDialog(let id):
				guard let request = pendingJsDialogs[id] else { continue }
				presentJsDialogModal(for: request, in: window)
				return
			}
		}
	}

	private func dismissOverlayIfActive(for entry: QueuedWebPlatformModal, in window: NSWindow) {
		guard let overlay = ArcModalPresenter.activeOverlay(in: window) else { return }
		let matches: Bool
		switch entry {
		case .auth(let id):
			matches = overlay.modalID == .httpAuth(id)
		case .jsDialog(let id):
			matches = overlay.modalID == .jsDialog(id) || overlay.modalID == .beforeUnload(id)
		}
		if matches {
			ArcModalPresenter.dismiss(in: window, animated: false, notify: false)
		}
	}

	/// Dismisses active modal UI in `window` during cross-window `adoptTab` transfer.
	/// When `notify == false`, neither `onCancel` nor `tab_respond_*(accept: false)` is fired,
	/// and the pending request stays alive at the head of `modalQueue` for the destination window.
	@discardableResult
	func dismissForWindowTransfer(
		forTabHandle tabHandle: ri_handle? = nil,
		in window: NSWindow,
		notify: Bool = false
	) -> TransferredWebPlatformModal? {
		credentialPopoverController.dismiss()
		credentialPopoverModel.setPrompt(nil)

		guard let current = activeModal else { return nil }
		let currentTabHandle: ri_handle
		switch current {
		case .auth(let id):
			guard let req = pendingAuthRequests[id] else { activeModal = nil; return nil }
			currentTabHandle = req.tabHandle
		case .jsDialog(let id):
			guard let req = pendingJsDialogs[id] else { activeModal = nil; return nil }
			currentTabHandle = req.tabHandle
		}
		if let tabHandle, tabHandle != 0, currentTabHandle != tabHandle { return nil }

		if notify {
			switch current {
			case .auth(let id):
				_ = respondToAuthRequest(id, accept: false, in: window, advanceQueue: false)
			case .jsDialog(let id):
				_ = respondToJsDialog(id, accept: false, in: window, advanceQueue: false)
			}
			return nil
		}

		dismissOverlayIfActive(for: current, in: window)
		activeModal = nil
		modalQueue.removeAll { $0 == current }
		modalQueue.insert(current, at: 0)
		return TransferredWebPlatformModal(entry: current, tabHandle: currentTabHandle)
	}

	// MARK: - HTTP Auth

	func handleAuthRequested(_ event: EngineEvent, in window: NSWindow) {
		guard let challenge = event.authChallenge else {
			_ = sdkBridge.respondAuth(requestID: event.requestID, accept: false)
			return
		}
		pendingAuthRequests[event.requestID] = PendingAuthRequest(
			requestID: event.requestID, tabHandle: event.tab, challenge: challenge
		)
		enqueueModal(.auth(event.requestID), in: window)
	}

	func handleAuthCancelled(_ event: EngineEvent, in window: NSWindow) {
		let entry = QueuedWebPlatformModal.auth(event.requestID)
		modalQueue.removeAll { $0 == entry }
		guard pendingAuthRequests.removeValue(forKey: event.requestID) != nil else { return }
		if activeModal == entry {
			activeModal = nil
			dismissOverlayIfActive(for: entry, in: window)
			presentNextModalIfNeeded(in: window)
		}
	}

	private func presentAuthModal(for request: PendingAuthRequest, in window: NSWindow) {
		activeModal = .auth(request.requestID)
		onPrepareForOverlayFocus()
		let modalState = HTTPAuthModalState(requestID: request.requestID, challenge: request.challenge)
		HTTPAuthModalPresenter.present(
			in: window,
			state: modalState,
			onSubmit: { [weak self, weak window] username, password in
				guard let self, let window else { return }
				self.respondToAuthRequest(
					request.requestID, accept: true, username: username, password: password, in: window, advanceQueue: true
				)
			},
			onCancel: { [weak self, weak window] in
				guard let self, let window else { return }
				self.respondToAuthRequest(request.requestID, accept: false, in: window, advanceQueue: true)
			}
		)
	}

	@discardableResult
	func respondToAuthRequest(
		_ requestID: UInt64,
		accept: Bool,
		username: String? = nil,
		password: String? = nil,
		in window: NSWindow,
		advanceQueue: Bool = true
	) -> ri_status {
		let entry = QueuedWebPlatformModal.auth(requestID)
		modalQueue.removeAll { $0 == entry }
		guard pendingAuthRequests.removeValue(forKey: requestID) != nil else { return RI_INVALID_HANDLE }
		let wasActive = (activeModal == entry)
		if wasActive { dismissOverlayIfActive(for: entry, in: window) }
		// Keep activeModal set across the SDK callback so synchronous re-entrant
		// requests append to modalQueue instead of preempting the current modal.
		let status = sdkBridge.respondAuth(requestID: requestID, accept: accept, username: username, password: password)
		if wasActive && activeModal == entry { activeModal = nil }
		if advanceQueue { presentNextModalIfNeeded(in: window) }
		return status
	}

	// MARK: - JavaScript Dialogs & beforeunload

	func handleJsDialogRequested(_ event: EngineEvent, in window: NSWindow) {
		guard var dialog = event.jsDialog else {
			_ = sdkBridge.respondJsDialog(requestID: event.requestID, accept: false)
			return
		}
		let origin = event.url ?? ""
		if dialog.origin.isEmpty && !origin.isEmpty {
			dialog = SDKJsDialog(
				type: dialog.type, origin: origin, message: dialog.message,
				defaultPromptText: dialog.defaultPromptText, isReload: dialog.isReload
			)
		}
		pendingJsDialogs[event.requestID] = PendingJsDialogRequest(
			requestID: event.requestID, tabHandle: event.tab, dialog: dialog
		)
		enqueueModal(.jsDialog(event.requestID), in: window)
	}

	func handleJsDialogCancelled(_ event: EngineEvent, in window: NSWindow, hasLiveTab: (ri_handle) -> Bool) {
		let entry = QueuedWebPlatformModal.jsDialog(event.requestID)
		modalQueue.removeAll { $0 == entry }
		guard let removed = pendingJsDialogs.removeValue(forKey: event.requestID) else { return }
		if activeModal == entry {
			activeModal = nil
			dismissOverlayIfActive(for: entry, in: window)
		}
		if removed.dialog.type == .beforeUnload {
			pendingBeforeUnloadCloseItemIDs.removeValue(forKey: removed.tabHandle)
			removeBeforeUnloadQuitHandle(removed.tabHandle, hasLiveTab: hasLiveTab)
		}
		presentNextModalIfNeeded(in: window)
	}

	private func presentJsDialogModal(for request: PendingJsDialogRequest, in window: NSWindow) {
		activeModal = .jsDialog(request.requestID)
		onPrepareForOverlayFocus()
		let modalState = JsDialogModalState(requestID: request.requestID, dialog: request.dialog)
		JsDialogModalPresenter.present(
			in: window,
			state: modalState,
			onAccept: { [weak self, weak window] promptText in
				guard let self, let window else { return }
				self.respondToJsDialog(request.requestID, accept: true, promptText: promptText, in: window, advanceQueue: true)
			},
			onCancel: { [weak self, weak window] in
				guard let self, let window else { return }
				self.respondToJsDialog(request.requestID, accept: false, in: window, advanceQueue: true)
			}
		)
	}

	@discardableResult
	func respondToJsDialog(
		_ requestID: UInt64,
		accept: Bool,
		promptText: String? = nil,
		in window: NSWindow,
		advanceQueue: Bool = true
	) -> ri_status {
		let entry = QueuedWebPlatformModal.jsDialog(requestID)
		modalQueue.removeAll { $0 == entry }
		guard pendingJsDialogs.removeValue(forKey: requestID) != nil else { return RI_INVALID_HANDLE }
		let wasActive = (activeModal == entry)
		if wasActive { dismissOverlayIfActive(for: entry, in: window) }
		let status = sdkBridge.respondJsDialog(requestID: requestID, accept: accept, promptText: promptText)
		if wasActive && activeModal == entry { activeModal = nil }
		if advanceQueue { presentNextModalIfNeeded(in: window) }
		return status
	}

	func dispatchBeforeUnloadForCloseIfNeeded(itemID: UUID, handle: ri_handle?) -> Bool {
		guard let handle else { return false }
		if pendingBeforeUnloadBypassHandles.remove(handle) != nil { return false }
		guard sdkBridge.hasJsDialogsAPI, sdkBridge.needBeforeUnload(forTab: handle) else { return false }
		if pendingBeforeUnloadCloseItemIDs[handle] != nil { return true }
		pendingBeforeUnloadCloseItemIDs[handle] = itemID
		if sdkBridge.dispatchBeforeUnload(forTab: handle, autoCancel: false) != RI_OK {
			pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle)
			return false
		}
		return true
	}

	func dispatchBeforeUnloadForQuitIfNeeded(liveHandles: [ri_handle], hasLiveTab: (ri_handle) -> Bool) -> Bool {
		guard sdkBridge.hasJsDialogsAPI else { return false }
		let needing = liveHandles.filter { sdkBridge.needBeforeUnload(forTab: $0) }.sorted()
		guard !needing.isEmpty else { return false }
		pendingBeforeUnloadQuitQueue = needing
		activeBeforeUnloadQuitHandle = nil
		pendingQuitAfterBeforeUnload = true
		if !dispatchNextBeforeUnloadForQuit(hasLiveTab: hasLiveTab) {
			pendingQuitAfterBeforeUnload = false
			return false
		}
		return true
	}

	@discardableResult
	private func dispatchNextBeforeUnloadForQuit(hasLiveTab: (ri_handle) -> Bool) -> Bool {
		while !pendingBeforeUnloadQuitQueue.isEmpty {
			let nextHandle = pendingBeforeUnloadQuitQueue.removeFirst()
			guard hasLiveTab(nextHandle) else { continue }
			activeBeforeUnloadQuitHandle = nextHandle
			if sdkBridge.dispatchBeforeUnload(forTab: nextHandle, autoCancel: false) == RI_OK { return true }
			activeBeforeUnloadQuitHandle = nil
		}
		return false
	}

	func removeBeforeUnloadQuitHandle(_ handle: ri_handle, hasLiveTab: (ri_handle) -> Bool) {
		pendingBeforeUnloadQuitQueue.removeAll { $0 == handle }
		if activeBeforeUnloadQuitHandle == handle {
			activeBeforeUnloadQuitHandle = nil
			if pendingQuitAfterBeforeUnload && !dispatchNextBeforeUnloadForQuit(hasLiveTab: hasLiveTab) {
				pendingQuitAfterBeforeUnload = false
			}
		} else if pendingBeforeUnloadQuitQueue.isEmpty && activeBeforeUnloadQuitHandle == nil {
			pendingQuitAfterBeforeUnload = false
		}
	}

	func handleBeforeUnloadCompleted(_ event: EngineEvent, hasLiveTab: (ri_handle) -> Bool) -> BeforeUnloadCompletionOutcome {
		var outcome = BeforeUnloadCompletionOutcome()
		let proceed = event.booleanFlag != 0
		let handle = event.tab
		if let closeItemID = pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle), proceed {
			pendingBeforeUnloadBypassHandles.insert(handle)
			outcome.closeItemID = closeItemID
		}
		if activeBeforeUnloadQuitHandle == handle || pendingBeforeUnloadQuitQueue.contains(handle) {
			if proceed {
				pendingBeforeUnloadQuitQueue.removeAll { $0 == handle }
				if activeBeforeUnloadQuitHandle == handle { activeBeforeUnloadQuitHandle = nil }
				if activeBeforeUnloadQuitHandle == nil && !dispatchNextBeforeUnloadForQuit(hasLiveTab: hasLiveTab)
					&& pendingQuitAfterBeforeUnload {
					pendingQuitAfterBeforeUnload = false
					outcome.shouldRequestQuit = true
				}
			} else {
				activeBeforeUnloadQuitHandle = nil
				pendingBeforeUnloadQuitQueue.removeAll()
				pendingQuitAfterBeforeUnload = false
			}
		}
		return outcome
	}

	// MARK: - Permissions & Cancellation

	@discardableResult
	func respondToPermission(requestID: UInt64, decision: ri_permission_decision) -> ri_status {
		let resolved = (decision == RI_PERMISSION_DISMISS && !sdkBridge.hasPermissionDismissAPI)
			? RI_PERMISSION_DENY : decision
		return engineGateway.api.pointee.tab_respond_permission?(requestID, resolved) ?? RI_UNSUPPORTED
	}

	func cancelQueuedPromptsForNavigation(tabHandle handle: ri_handle, in window: NSWindow) {
		let authIDs = pendingAuthRequests.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in authIDs { _ = respondToAuthRequest(id, accept: false, in: window, advanceQueue: false) }
		let dialogIDs = pendingJsDialogs.filter { $0.value.tabHandle == handle }.map(\.key)
		for id in dialogIDs { _ = respondToJsDialog(id, accept: false, in: window, advanceQueue: false) }
		if !authIDs.isEmpty || !dialogIDs.isEmpty {
			presentNextModalIfNeeded(in: window)
		}
	}

	func cancelState(forTabHandle handle: ri_handle, in window: NSWindow, hasLiveTab: (ri_handle) -> Bool) {
		pendingBeforeUnloadBypassHandles.remove(handle)
		pendingBeforeUnloadCloseItemIDs.removeValue(forKey: handle)
		removeBeforeUnloadQuitHandle(handle, hasLiveTab: hasLiveTab)
		cancelQueuedPromptsForNavigation(tabHandle: handle, in: window)
	}

	func cancelAllState(in window: NSWindow) {
		modalQueue.removeAll()
		activeBeforeUnloadQuitHandle = nil
		pendingBeforeUnloadQuitQueue.removeAll()
		pendingQuitAfterBeforeUnload = false
		pendingBeforeUnloadBypassHandles.removeAll()
		pendingBeforeUnloadCloseItemIDs.removeAll()
		for id in Array(pendingAuthRequests.keys) {
			_ = respondToAuthRequest(id, accept: false, in: window, advanceQueue: false)
		}
		for id in Array(pendingJsDialogs.keys) {
			_ = respondToJsDialog(id, accept: false, in: window, advanceQueue: false)
		}
		activeModal = nil
		credentialPopoverController.dismiss()
		credentialPopoverModel.setPrompt(nil)
	}
}
