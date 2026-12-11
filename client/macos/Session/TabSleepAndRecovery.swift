import Foundation

enum ScriptEvaluationOutcome: Equatable {
	case succeeded(String?)
	case failed(Int32)
	case cancelled
}

final class JavaScriptRequestTracker {
	private struct PendingRequest {
		let requestID: UInt64
		let itemID: UUID
		let tabHandle: ri_handle
		let completion: (ScriptEvaluationOutcome) -> Void
	}

	private var nextRequestID: UInt64 = 1
	private var pending: [UInt64: PendingRequest] = [:]

	func allocateRequestID() -> UInt64 {
		let id = nextRequestID
		nextRequestID &+= 1
		if nextRequestID == 0 {
			nextRequestID = 1
		}
		return id
	}

	func register(
		requestID: UInt64,
		itemID: UUID,
		tabHandle: ri_handle,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) {
		pending[requestID] = PendingRequest(
			requestID: requestID,
			itemID: itemID,
			tabHandle: tabHandle,
			completion: completion
		)
	}

	func failPendingIfPresent(requestID: UInt64, code: Int32) {
		guard let entry = pending.removeValue(forKey: requestID) else { return }
		entry.completion(.failed(code))
	}

	func handleScriptResult(requestID: UInt64, tabHandle: ri_handle, code: Int32, text: String?) {
		guard let entry = pending[requestID], entry.tabHandle == tabHandle else { return }
		pending.removeValue(forKey: requestID)
		if code == Int32(RI_OK.rawValue) {
			entry.completion(.succeeded(text))
		} else {
			entry.completion(.failed(code))
		}
	}

	func cancelRequest(_ requestID: UInt64) {
		if let entry = pending.removeValue(forKey: requestID) {
			entry.completion(.cancelled)
		}
	}

	func cancelRequests(forTabHandle tabHandle: ri_handle) {
		let matchingIDs = pending.values.filter { $0.tabHandle == tabHandle }.map(\.requestID)
		for requestID in matchingIDs {
			if let entry = pending.removeValue(forKey: requestID) {
				entry.completion(.cancelled)
			}
		}
	}

	func cancelRequests(forItemID itemID: UUID) {
		let matchingIDs = pending.values.filter { $0.itemID == itemID }.map(\.requestID)
		for requestID in matchingIDs {
			if let entry = pending.removeValue(forKey: requestID) {
				entry.completion(.cancelled)
			}
		}
	}

	func cancelAll() {
		let entries = Array(pending.values)
		pending.removeAll()
		for entry in entries {
			entry.completion(.cancelled)
		}
	}
}

struct TabSleepProbeResult: Decodable, Equatable {
	let scrollX: Double
	let scrollY: Double
	let hasPiP: Bool
	let hasUnsavedDraft: Bool

	static func parse(jsonText: String?) -> TabSleepProbeResult? {
		guard let jsonText,
		      let data = jsonText.data(using: .utf8),
		      !data.isEmpty else {
			return nil
		}
		return try? JSONDecoder().decode(TabSleepProbeResult.self, from: data)
	}
}

struct TabSleepEvaluationSnapshot {
	let schedule: TabSleepSchedule
	let activeItemID: UUID?
	let activeAttachedHandle: ri_handle?
	let items: [SidebarItemRecord]
	let tabHandles: [UUID: ri_handle]
	let loadingItemIDs: Set<UUID>
	let exemptions: [UUID: TabExemptionFlags]
	let recoveryStates: [UUID: TabRecoveryState]

	init(
		schedule: TabSleepSchedule,
		activeItemID: UUID?,
		activeAttachedHandle: ri_handle?,
		items: [SidebarItemRecord],
		tabHandles: [UUID: ri_handle],
		loadingItemIDs: Set<UUID>,
		exemptions: [UUID: TabExemptionFlags],
		recoveryStates: [UUID: TabRecoveryState] = [:]
	) {
		self.schedule = schedule
		self.activeItemID = activeItemID
		self.activeAttachedHandle = activeAttachedHandle
		self.items = items
		self.tabHandles = tabHandles
		self.loadingItemIDs = loadingItemIDs
		self.exemptions = exemptions
		self.recoveryStates = recoveryStates
	}
}

enum SleepProbeDispatchResult {
	case dispatched(requestID: UInt64)
	case nonInteractiveFallback
	case unavailable
}

protocol TabSleepDelegate: AnyObject {
	func sleepEvaluationSnapshot() -> TabSleepEvaluationSnapshot
	func dispatchSleepProbe(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> SleepProbeDispatchResult
	func cancelScriptRequest(_ requestID: UInt64)
	func commitTabSleep(itemID: UUID, tabHandle: ri_handle, savedScroll: SavedScrollPosition?)
}

final class TabSleepManager {
	static let probeScript = """
	(() => {
		const pip = Boolean(document.pictureInPictureElement) ||
			Array.from(document.querySelectorAll('video')).some(v => v.webkitPresentationMode === 'picture-in-picture');
		let dirty = false;
		const fields = document.querySelectorAll('input, textarea, [contenteditable]');
		for (let i = 0; i < fields.length; i++) {
			const el = fields[i];
			if (el.isContentEditable) {
				if (el.textContent && el.textContent.trim().length > 0) {
					dirty = true;
					break;
				}
				continue;
			}
			if (el.tagName === 'TEXTAREA') {
				if (el.value !== el.defaultValue && el.value.length > 0) {
					dirty = true;
					break;
				}
			} else if (el.tagName === 'INPUT') {
				const type = (el.type || 'text').toLowerCase();
				if (type === 'checkbox' || type === 'radio') {
					if (el.checked !== el.defaultChecked) {
						dirty = true;
						break;
					}
				} else if (type !== 'hidden' && type !== 'submit' && type !== 'button' && type !== 'reset') {
					if (el.value !== el.defaultValue && el.value.length > 0) {
						dirty = true;
						break;
					}
				}
			}
		}
		return {
			scrollX: Number(window.scrollX || window.pageXOffset || 0),
			scrollY: Number(window.scrollY || window.pageYOffset || 0),
			hasPiP: pip,
			hasUnsavedDraft: dirty
		};
	})();
	"""

	private struct PendingProbe {
		let itemID: UUID
		let tabHandle: ri_handle
		let sentAt: Date
		var requestID: UInt64?
	}

	weak var delegate: TabSleepDelegate?
	private let now: () -> Date
	private let sweepIntervalSeconds: TimeInterval
	private let probeTimeoutSeconds: TimeInterval
	private var timer: Timer?
	private var inFlightProbes: [UUID: PendingProbe] = [:]

	init(
		now: @escaping () -> Date = Date.init,
		sweepIntervalSeconds: TimeInterval = 30.0,
		probeTimeoutSeconds: TimeInterval = 5.0
	) {
		self.now = now
		self.sweepIntervalSeconds = sweepIntervalSeconds
		self.probeTimeoutSeconds = probeTimeoutSeconds
	}

	func start() {
		stop()
		let timer = Timer.scheduledTimer(withTimeInterval: sweepIntervalSeconds, repeats: true) { [weak self] _ in
			self?.runSweep()
		}
		timer.tolerance = min(5.0, sweepIntervalSeconds * 0.2)
		self.timer = timer
	}

	func stop() {
		timer?.invalidate()
		timer = nil
		inFlightProbes.removeAll()
	}

	func cancelProbe(for itemID: UUID) {
		if let removed = inFlightProbes.removeValue(forKey: itemID),
		   let requestID = removed.requestID {
			delegate?.cancelScriptRequest(requestID)
		}
	}

	func runSweep() {
		guard let delegate else { return }
		let currentTime = now()

		var expiredRequestIDs: [UInt64] = []
		let expiredIDs = inFlightProbes.values
			.filter { currentTime.timeIntervalSince($0.sentAt) >= probeTimeoutSeconds }
			.map(\.itemID)
		for itemID in expiredIDs {
			if let expired = inFlightProbes.removeValue(forKey: itemID),
			   let requestID = expired.requestID {
				expiredRequestIDs.append(requestID)
			}
		}
		for requestID in expiredRequestIDs {
			delegate.cancelScriptRequest(requestID)
		}

		let snapshot = delegate.sleepEvaluationSnapshot()
		guard let threshold = snapshot.schedule.timeInterval else { return }

		for item in snapshot.items {
			guard isEligibleCandidate(item, snapshot: snapshot, threshold: threshold, now: currentTime),
			      let handle = snapshot.tabHandles[item.id],
			      inFlightProbes[item.id] == nil else {
				continue
			}

			if isNonInteractiveURL(item.effectiveURL) {
				delegate.commitTabSleep(itemID: item.id, tabHandle: handle, savedScroll: nil)
				continue
			}

			inFlightProbes[item.id] = PendingProbe(
				itemID: item.id,
				tabHandle: handle,
				sentAt: currentTime,
				requestID: nil
			)

			let itemID = item.id
			var capturedRequestID: UInt64?
			var completedSynchronously = false
			let dispatchResult = delegate.dispatchSleepProbe(
				itemID: itemID,
				tabHandle: handle,
				script: Self.probeScript
			) { [weak self] outcome in
				completedSynchronously = true
				self?.handleProbeOutcome(
					outcome,
					itemID: itemID,
					tabHandle: handle,
					requestID: capturedRequestID
				)
			}

			switch dispatchResult {
			case .dispatched(let requestID):
				capturedRequestID = requestID
				if !completedSynchronously {
					inFlightProbes[itemID]?.requestID = requestID
				}
			case .nonInteractiveFallback:
				inFlightProbes.removeValue(forKey: itemID)
				delegate.commitTabSleep(itemID: itemID, tabHandle: handle, savedScroll: nil)
			case .unavailable:
				inFlightProbes.removeValue(forKey: itemID)
			}
		}
	}

	private func handleProbeOutcome(
		_ outcome: ScriptEvaluationOutcome,
		itemID: UUID,
		tabHandle: ri_handle,
		requestID: UInt64?
	) {
		guard let existingProbe = inFlightProbes[itemID],
		      existingProbe.tabHandle == tabHandle,
		      existingProbe.requestID == requestID,
		      let delegate else {
			return
		}
		inFlightProbes.removeValue(forKey: itemID)

		guard case .succeeded(let jsonText) = outcome,
		      let result = TabSleepProbeResult.parse(jsonText: jsonText),
		      !result.hasPiP,
		      !result.hasUnsavedDraft else {
			return
		}

		let snapshot = delegate.sleepEvaluationSnapshot()
		guard let threshold = snapshot.schedule.timeInterval,
		      let currentItem = snapshot.items.first(where: { $0.id == itemID }),
		      isEligibleCandidate(currentItem, snapshot: snapshot, threshold: threshold, now: now()),
		      snapshot.tabHandles[itemID] == tabHandle else {
			return
		}

		let savedScroll: SavedScrollPosition?
		if result.scrollX.isFinite && result.scrollY.isFinite {
			savedScroll = SavedScrollPosition(x: max(0, result.scrollX), y: max(0, result.scrollY))
		} else {
			savedScroll = nil
		}

		delegate.commitTabSleep(
			itemID: itemID,
			tabHandle: tabHandle,
			savedScroll: savedScroll
		)
	}

	private func isEligibleCandidate(
		_ item: SidebarItemRecord,
		snapshot: TabSleepEvaluationSnapshot,
		threshold: TimeInterval,
		now currentTime: Date
	) -> Bool {
		let recoveryState = snapshot.recoveryStates[item.id] ?? .healthy
		guard item.kind == .tab,
		      !item.isSleeping,
		      let handle = snapshot.tabHandles[item.id],
		      item.id != snapshot.activeItemID,
		      handle != snapshot.activeAttachedHandle,
		      !snapshot.loadingItemIDs.contains(item.id),
		      recoveryState == .healthy,
		      snapshot.exemptions[item.id]?.isProtected != true else {
			return false
		}
		let referenceDate = item.lastActiveAt ?? item.createdAt
		return currentTime.timeIntervalSince(referenceDate) > threshold
	}

	private func isNonInteractiveURL(_ rawURL: String?) -> Bool {
		guard let rawURL else { return true }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return trimmed.isEmpty || trimmed == "about:blank"
	}
}

struct TabRecoveryTarget {
	let itemID: UUID
	let tabHandle: ri_handle
	let isLoading: Bool
	let isSleeping: Bool
}

protocol TabRecoveryMonitorDelegate: AnyObject {
	func activeRecoveryTarget() -> TabRecoveryTarget?
	func dispatchHangHeartbeat(
		itemID: UUID,
		tabHandle: ri_handle,
		script: String,
		completion: @escaping (ScriptEvaluationOutcome) -> Void
	) -> UInt64?
	func recoveryStateDidChange(for itemID: UUID)
}

final class TabRecoveryMonitor {
	static let heartbeatScript = "1"

	private struct ActiveHeartbeat {
		let itemID: UUID
		let tabHandle: ri_handle
		let requestID: UInt64
		let sentAt: Date
	}

	weak var delegate: TabRecoveryMonitorDelegate?
	private let now: () -> Date
	let hangTimeoutSeconds: TimeInterval
	private let checkIntervalSeconds: TimeInterval
	private let heartbeatCooldownSeconds: TimeInterval

	private var statesByItemID: [UUID: TabRecoveryState] = [:]
	private var activeHeartbeat: ActiveHeartbeat?
	private var outstandingHeartbeatIDsByItemID: [UUID: Set<UInt64>] = [:]
	private var lastCompletedAtByItemID: [UUID: Date] = [:]
	private var timer: Timer?

	init(
		now: @escaping () -> Date = Date.init,
		hangTimeoutSeconds: TimeInterval = 10.0,
		checkIntervalSeconds: TimeInterval = 1.0,
		heartbeatCooldownSeconds: TimeInterval = 2.0
	) {
		self.now = now
		self.hangTimeoutSeconds = hangTimeoutSeconds
		self.checkIntervalSeconds = checkIntervalSeconds
		self.heartbeatCooldownSeconds = heartbeatCooldownSeconds
	}

	func start() {
		stop()
		let timer = Timer.scheduledTimer(withTimeInterval: checkIntervalSeconds, repeats: true) { [weak self] _ in
			self?.runHangCheck()
		}
		timer.tolerance = min(0.25, checkIntervalSeconds * 0.25)
		self.timer = timer
	}

	func stop() {
		timer?.invalidate()
		timer = nil
		activeHeartbeat = nil
		outstandingHeartbeatIDsByItemID.removeAll()
		lastCompletedAtByItemID.removeAll()
		statesByItemID.removeAll()
	}

	var nonHealthyStates: [UUID: TabRecoveryState] {
		statesByItemID
	}

	func state(for itemID: UUID) -> TabRecoveryState {
		statesByItemID[itemID] ?? .healthy
	}

	func markCrashed(itemID: UUID, reasonCode: Int32) {
		if activeHeartbeat?.itemID == itemID {
			activeHeartbeat = nil
		}
		outstandingHeartbeatIDsByItemID.removeValue(forKey: itemID)
		lastCompletedAtByItemID.removeValue(forKey: itemID)
		let nextState: TabRecoveryState = .crashed(reasonCode: reasonCode)
		if statesByItemID[itemID] != nextState {
			statesByItemID[itemID] = nextState
			delegate?.recoveryStateDidChange(for: itemID)
		}
	}

	func clearState(for itemID: UUID) {
		if activeHeartbeat?.itemID == itemID {
			activeHeartbeat = nil
		}
		outstandingHeartbeatIDsByItemID.removeValue(forKey: itemID)
		lastCompletedAtByItemID.removeValue(forKey: itemID)
		if statesByItemID.removeValue(forKey: itemID) != nil {
			delegate?.recoveryStateDidChange(for: itemID)
		}
	}

	func handleNavigationStarted(itemID: UUID) {
		if activeHeartbeat?.itemID == itemID {
			activeHeartbeat = nil
		}
		outstandingHeartbeatIDsByItemID.removeValue(forKey: itemID)
		lastCompletedAtByItemID.removeValue(forKey: itemID)
		if statesByItemID.removeValue(forKey: itemID) != nil {
			delegate?.recoveryStateDidChange(for: itemID)
		}
	}

	func handleActiveTabChanged(to newActiveItemID: UUID?) {
		if let current = activeHeartbeat, current.itemID != newActiveItemID {
			if state(for: current.itemID) == .healthy {
				activeHeartbeat = nil
			}
		}
	}

	func waitForUnresponsiveTab(itemID: UUID) {
		if activeHeartbeat?.itemID == itemID {
			activeHeartbeat = nil
		}
		lastCompletedAtByItemID.removeValue(forKey: itemID)
		if statesByItemID[itemID] == .unresponsive {
			statesByItemID.removeValue(forKey: itemID)
			delegate?.recoveryStateDidChange(for: itemID)
		}

		guard let target = delegate?.activeRecoveryTarget(),
		      target.itemID == itemID,
		      !target.isSleeping,
		      !target.isLoading else {
			return
		}
		if case .crashed = state(for: itemID) {
			return
		}
		sendHeartbeat(itemID: target.itemID, tabHandle: target.tabHandle, at: now())
	}

	func runHangCheck() {
		guard let target = delegate?.activeRecoveryTarget(),
		      !target.isSleeping,
		      !target.isLoading else {
			return
		}
		if case .crashed = state(for: target.itemID) {
			return
		}

		let currentTime = now()
		if let active = activeHeartbeat {
			if active.itemID == target.itemID && active.tabHandle == target.tabHandle {
				if currentTime.timeIntervalSince(active.sentAt) >= hangTimeoutSeconds {
					if state(for: target.itemID) != .unresponsive {
						statesByItemID[target.itemID] = .unresponsive
						delegate?.recoveryStateDidChange(for: target.itemID)
					}
				}
				return
			}
			activeHeartbeat = nil
		}

		if let lastCompleted = lastCompletedAtByItemID[target.itemID],
		   currentTime.timeIntervalSince(lastCompleted) < heartbeatCooldownSeconds {
			return
		}

		sendHeartbeat(itemID: target.itemID, tabHandle: target.tabHandle, at: currentTime)
	}

	private func sendHeartbeat(itemID: UUID, tabHandle: ri_handle, at sentAt: Date) {
		guard let delegate else { return }
		var completedSynchronously = false
		var capturedRequestID: UInt64?
		guard let requestID = delegate.dispatchHangHeartbeat(
			itemID: itemID,
			tabHandle: tabHandle,
			script: Self.heartbeatScript,
			completion: { [weak self] outcome in
				completedSynchronously = true
				self?.handleHeartbeatOutcome(
					outcome,
					itemID: itemID,
					tabHandle: tabHandle,
					requestID: capturedRequestID
				)
			}
		) else {
			return
		}
		if completedSynchronously {
			return
		}
		capturedRequestID = requestID
		outstandingHeartbeatIDsByItemID[itemID, default: []].insert(requestID)
		activeHeartbeat = ActiveHeartbeat(
			itemID: itemID,
			tabHandle: tabHandle,
			requestID: requestID,
			sentAt: sentAt
		)
	}

	private func handleHeartbeatOutcome(
		_ outcome: ScriptEvaluationOutcome,
		itemID: UUID,
		tabHandle: ri_handle,
		requestID: UInt64?
	) {
		if let requestID {
			outstandingHeartbeatIDsByItemID[itemID]?.remove(requestID)
			if outstandingHeartbeatIDsByItemID[itemID]?.isEmpty == true {
				outstandingHeartbeatIDsByItemID.removeValue(forKey: itemID)
			}
			if activeHeartbeat?.requestID == requestID {
				activeHeartbeat = nil
			}
		}

		switch outcome {
		case .succeeded:
			lastCompletedAtByItemID[itemID] = now()
			if statesByItemID[itemID] == .unresponsive {
				statesByItemID.removeValue(forKey: itemID)
				delegate?.recoveryStateDidChange(for: itemID)
			}
		case .failed, .cancelled:
			break
		}
	}
}
