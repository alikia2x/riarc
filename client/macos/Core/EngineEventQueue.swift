import Foundation

/// Strict FIFO event and callback queue owned privately by `EngineGateway`.
///
/// Guarantees:
/// 1. Every `ri_event` is enqueued strictly FIFO (never bypassing the queue) and
///    drained only when `mutationDepth == 0 && !isDraining`.
/// 2. Synchronous `ri_import_callback` completions fired during `profile_close`
///    or mutations are queued whenever `mutationDepth > 0 || isDraining`.
/// 3. Modal / AppKit tracking runloops (`NSMenu.popUpContextMenu`, `NSSavePanel`,
///    sheets) are dispatched via `enqueuePostDrainModal(_:)` on `DispatchQueue.main.async`
///    after `isDraining` returns to `false`.
/// 4. Discarded or shutdown-aborted events explicitly call `tab_close` for unconsumed
///    `RI_POPUP_CREATED` `related_tab`s and cancel/deny all pending request IDs.
final class EngineEventQueue {
	struct TeardownResponder {
		let closeTab: (ri_handle) -> Void
		let cancelNavigationPolicy: (UInt64) -> Void
		let cancelJsDialog: (UInt64) -> Void
		let cancelAuth: (UInt64) -> Void
		let denyPermission: (UInt64) -> Void
		let cancelExtensionPrompt: (UInt64) -> Void
		let dismissContextMenu: (ri_handle, UInt64) -> Void
		let dismissPasswordPrompt: (UInt64) -> Void
		let dismissAutofillPrompt: (UInt64) -> Void
		let cancelColorChooser: (UInt64) -> Void
	}

	private enum QueueItem {
		case event(EngineEvent)
		case importCompletion(() -> Void)
	}

	private let teardownResponder: TeardownResponder
	private let scheduleAsync: (@escaping () -> Void) -> Void

	private var pending: [QueueItem] = []
	private var head = 0
	private var postDrainModals: [() -> Void] = []
	private var postDrainModalScheduled = false

	private(set) var mutationDepth: Int = 0
	private(set) var isDraining: Bool = false
	private(set) var isInvalidated: Bool = false

	var eventHandler: ((EngineEvent) -> Void)?

	var pendingCount: Int {
		max(0, pending.count - head)
	}

	var hasPendingItems: Bool {
		head < pending.count
	}

	var pendingPostDrainModalCount: Int {
		postDrainModals.count
	}

	init(
		teardownResponder: TeardownResponder,
		scheduleAsync: @escaping (@escaping () -> Void) -> Void = { block in
			DispatchQueue.main.async(execute: block)
		}
	) {
		self.teardownResponder = teardownResponder
		self.scheduleAsync = scheduleAsync
	}

	// MARK: - Mutation Scope & Re-Entrancy

	func beginMutation() {
		mutationDepth += 1
	}

	func endMutation() {
		precondition(mutationDepth > 0, "EngineEventQueue.endMutation() called without matching beginMutation()")
		mutationDepth -= 1
		if mutationDepth == 0 && !isDraining && !isInvalidated {
			drain()
			schedulePostDrainModalsIfNeeded()
		}
	}

	func withMutationScope<R>(_ body: () throws -> R) rethrows -> R {
		beginMutation()
		defer { endMutation() }
		return try body()
	}

	// MARK: - Enqueueing

	func enqueue(_ event: EngineEvent) {
		if isInvalidated {
			cleanupDiscardedEvent(event)
			return
		}
		pending.append(.event(event))
		if mutationDepth == 0 && !isDraining {
			drain()
		}
	}

	func enqueueImportCompletion(_ completion: @escaping () -> Void) {
		guard !isInvalidated else { return }
		if mutationDepth > 0 || isDraining || hasPendingItems {
			pending.append(.importCompletion(completion))
			if mutationDepth == 0 && !isDraining {
				drain()
			}
			return
		}
		// Run inside a drain turn so any re-entrant event or nested import callback
		// fired by the completion queues strictly FIFO behind it.
		pending.append(.importCompletion(completion))
		drain()
	}

	func enqueuePostDrainModal(_ block: @escaping () -> Void) {
		guard !isInvalidated else { return }
		postDrainModals.append(block)
		if !isDraining && mutationDepth == 0 {
			schedulePostDrainModalsIfNeeded()
		}
	}

	// MARK: - Strict FIFO Drain

	func drain() {
		guard !isDraining, mutationDepth == 0, !isInvalidated else { return }
		isDraining = true
		defer {
			isDraining = false
			schedulePostDrainModalsIfNeeded()
		}

		while head < pending.count && !isInvalidated && mutationDepth == 0 {
			let next = pending[head]
			head += 1
			compactIfNeeded()

			switch next {
			case .event(let event):
				eventHandler?(event)
			case .importCompletion(let completion):
				completion()
			}
		}
	}

	private func compactIfNeeded() {
		if head == pending.count {
			pending.removeAll(keepingCapacity: true)
			head = 0
		} else if head >= 64 && head * 2 >= pending.count {
			pending.removeFirst(head)
			head = 0
		}
	}

	private func schedulePostDrainModalsIfNeeded() {
		guard !isInvalidated,
		      !isDraining,
		      mutationDepth == 0,
		      !postDrainModals.isEmpty,
		      !postDrainModalScheduled else {
			return
		}
		postDrainModalScheduled = true
		scheduleAsync { [weak self] in
			self?.flushNextPostDrainModal()
		}
	}

	private func flushNextPostDrainModal() {
		postDrainModalScheduled = false
		guard !isInvalidated else {
			postDrainModals.removeAll()
			return
		}
		guard !isDraining, mutationDepth == 0 else {
			schedulePostDrainModalsIfNeeded()
			return
		}
		guard !postDrainModals.isEmpty else { return }
		let modal = postDrainModals.removeFirst()
		if !postDrainModals.isEmpty {
			schedulePostDrainModalsIfNeeded()
		}
		modal()
	}

	// MARK: - Profile Discard & Shutdown Teardown

	/// Discards all unconsumed queued events belonging to `profileHandle`, closing
	/// unconsumed `RI_POPUP_CREATED` tabs and cancelling/denying queued request IDs.
	func discardPending(forProfile profileHandle: ri_handle) {
		guard profileHandle != 0, head < pending.count else { return }
		var retained: [QueueItem] = []
		retained.reserveCapacity(pending.count - head)
		var discardedEvents: [EngineEvent] = []

		for index in head..<pending.count {
			let item = pending[index]
			if case .event(let event) = item, event.profile == profileHandle {
				discardedEvents.append(event)
			} else {
				retained.append(item)
			}
		}
		pending = retained
		head = 0

		for event in discardedEvents {
			cleanupDiscardedEvent(event)
		}
	}

	/// Invalidates the queue on shutdown, releasing all unconsumed queued events
	/// with explicit `tab_close` and request-ID cancel/deny responses.
	func invalidate() {
		guard !isInvalidated else { return }
		isInvalidated = true
		postDrainModals.removeAll()
		postDrainModalScheduled = false

		var remainingEvents: [EngineEvent] = []
		if head < pending.count {
			for index in head..<pending.count {
				if case .event(let event) = pending[index] {
					remainingEvents.append(event)
				}
			}
		}
		pending.removeAll()
		head = 0
		eventHandler = nil

		for event in remainingEvents {
			cleanupDiscardedEvent(event)
		}
	}

	private func cleanupDiscardedEvent(_ event: EngineEvent) {
		switch event.type {
		case RI_POPUP_CREATED:
			if event.relatedTab != 0 {
				teardownResponder.closeTab(event.relatedTab)
			}
		case RI_NAVIGATION_POLICY_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.cancelNavigationPolicy(event.requestID)
			}
		case RI_JS_DIALOG_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.cancelJsDialog(event.requestID)
			}
		case RI_AUTH_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.cancelAuth(event.requestID)
			}
		case RI_PERMISSION_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.denyPermission(event.requestID)
			}
		case RI_EXTENSION_PROMPT_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.cancelExtensionPrompt(event.requestID)
			}
		case RI_CONTEXT_MENU_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.dismissContextMenu(event.tab, event.requestID)
			}
		case RI_PASSWORD_PROMPT_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.dismissPasswordPrompt(event.requestID)
			}
		case RI_AUTOFILL_PROMPT_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.dismissAutofillPrompt(event.requestID)
			}
		case RI_COLOR_CHOOSER_REQUESTED:
			if event.requestID != 0 {
				teardownResponder.cancelColorChooser(event.requestID)
			}
		default:
			break
		}
	}
}
