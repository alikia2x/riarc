import AppKit
import Foundation

// MARK: - Typed Tab Runtime Delta

enum TabRuntimeDelta: Equatable {
	case tabRegistered(itemID: UUID, handle: ri_handle, profileID: UUID)
	case tabClosed(itemID: UUID, handle: ri_handle, wasAttached: Bool)
	case attachmentChanged(handle: ri_handle, hostViewID: ObjectIdentifier?, isActiveAttached: Bool)
	case audioStateChanged(itemID: UUID, isAudible: Bool)
	case muteStateChanged(itemID: UUID, isMuted: Bool)
	case pictureInPictureChanged(itemID: UUID, isPictureInPicture: Bool)
	case loadProgressChanged(itemID: UUID, progress: Double)
	case navStateChanged(itemID: UUID, canGoBack: Bool, canGoForward: Bool, isLoading: Bool)
	case navigationStarted(itemID: UUID, handle: ri_handle, url: String?)
	case navigationCommitted(itemID: UUID, handle: ri_handle, url: String, isSameDocument: Bool, isErrorPage: Bool)
	case navigationAborted(itemID: UUID, url: String)
	case navigationFinished(itemID: UUID, handle: ri_handle, url: String?, code: Int32)
	case titleChanged(itemID: UUID, title: String, url: String?)
	case faviconChanged(itemID: UUID, revision: UInt64, hasImage: Bool)
	case themeColorChanged(itemID: UUID, hasColor: Bool)
	case zoomChanged(itemID: UUID, zoomFactor: Double)
	case findResultUpdated(itemID: UUID, state: TabFindState)
	case permissionsChanged(itemID: UUID, count: Int)
	case sleepStateChanged(itemID: UUID, isSleeping: Bool)
	case rendererTerminated(itemID: UUID, handle: ri_handle, wasIntentional: Bool, reasonCode: Int32)
	case recoveryStateChanged(itemID: UUID, state: TabRecoveryState)
}

struct NavigationCommitOutcome {
	let committedURL: String
	let isSameDocument: Bool
	let isErrorPage: Bool
	let netErrorCode: Int32
}

// MARK: - TabLifecycleService

/// Process-scoped service owning live tab runtime records, attachment tracking,
/// intentional-close tracking, MRU/preview caches, JS script tracking, sleep/recovery
/// monitors, and typed `TabRuntimeDelta` emission.
final class TabLifecycleService {
	let engineGateway: EngineGateway
	let tabRuntime: TabRuntimeRegistry
	let tabMRUHistory = TabMRUHistory()
	let tabPreviewCache = TabPreviewCache()
	let scriptTracker = JavaScriptRequestTracker()
	let tabSleepManager: TabSleepManager
	let recoveryMonitor = TabRecoveryMonitor()

	var onDelta: ((TabRuntimeDelta) -> Void)?
	private var deltaObservers: [UUID: (TabRuntimeDelta) -> Void] = [:]

	var api: UnsafePointer<ri_api_v2> { engineGateway.api }
	var sdkBridge: SDKBridge { engineGateway.sdkBridge }

	init(
		engineGateway: EngineGateway,
		tabRuntime: TabRuntimeRegistry,
		now: @escaping () -> Date = Date.init
	) {
		self.engineGateway = engineGateway
		self.tabRuntime = tabRuntime
		self.tabSleepManager = TabSleepManager(now: now)
	}

	@discardableResult
	func addDeltaObserver(_ observer: @escaping (TabRuntimeDelta) -> Void) -> UUID {
		let id = UUID()
		deltaObservers[id] = observer
		return id
	}

	func removeDeltaObserver(_ id: UUID) {
		deltaObservers.removeValue(forKey: id)
	}

	func emitDelta(_ delta: TabRuntimeDelta) {
		onDelta?(delta)
		for observer in deltaObservers.values {
			observer(delta)
		}
	}

	// MARK: - Registration, Attachment & Intentional Close

	func registerLiveTab(_ runtime: LiveTabRuntimeState) {
		tabRuntime.registerLiveTab(runtime)
		emitDelta(.tabRegistered(itemID: runtime.itemID, handle: runtime.handle, profileID: runtime.profileID))
	}

	func markAttached(_ handle: ri_handle, to hostViewID: ObjectIdentifier, isActive: Bool = false) {
		tabRuntime.markAttached(handle, to: hostViewID)
		if isActive {
			tabRuntime.activeAttachedHandle = handle
		}
		emitDelta(.attachmentChanged(handle: handle, hostViewID: hostViewID, isActiveAttached: tabRuntime.activeAttachedHandle == handle))
	}

	func markDetached(_ handle: ri_handle) {
		tabRuntime.markDetached(handle)
		emitDelta(.attachmentChanged(handle: handle, hostViewID: nil, isActiveAttached: false))
	}

	func markIntentionalClose(_ handle: ri_handle) {
		tabRuntime.markIntentionalClose(handle)
		engineGateway.markIntentionalClose(handle)
	}

	@discardableResult
	func consumeIntentionalClose(_ handle: ri_handle) -> Bool {
		let fromRuntime = tabRuntime.consumeIntentionalClose(handle)
		let fromGateway = engineGateway.consumeIntentionalClose(handle)
		return fromRuntime || fromGateway
	}

	func isIntentionalClosing(_ handle: ri_handle) -> Bool {
		tabRuntime.intentionalClosingHandles.contains(handle) || engineGateway.isIntentionalClosing(handle)
	}

	@discardableResult
	func removeLiveRuntime(
		forItemID itemID: UUID,
		wasAttached: Bool = false,
		clearPendingScroll: Bool = true,
		clearAudioExemption: Bool = true,
		clearDevToolsExemption: Bool = true,
		clearPictureInPictureExemption: Bool = true
	) -> TabRuntimeRegistry.RemovedLiveTab? {
		let removed = tabRuntime.removeLiveRuntime(
			forItemID: itemID,
			clearPendingScroll: clearPendingScroll,
			clearAudioExemption: clearAudioExemption,
			clearDevToolsExemption: clearDevToolsExemption,
			clearPictureInPictureExemption: clearPictureInPictureExemption
		)
		if let removed {
			engineGateway.removeNavigationVersion(for: removed.runtime.handle)
			emitDelta(.tabClosed(itemID: itemID, handle: removed.runtime.handle, wasAttached: wasAttached))
		}
		return removed
	}

	// MARK: - Exemptions, Sleep, Recovery & JavaScript

	func setTabExemption(_ flags: TabExemptionFlags, for itemID: UUID) {
		if flags == TabExemptionFlags() {
			tabRuntime.exemptionsByItemID.removeValue(forKey: itemID)
		} else {
			tabRuntime.exemptionsByItemID[itemID] = flags
		}
	}

	func syncActiveTabExemption(activeItemID: UUID?, activeSplitItemIDs: [UUID]) {
		var activeIDs = Set(activeSplitItemIDs)
		if let activeItemID {
			activeIDs.insert(activeItemID)
		}
		for key in Array(tabRuntime.exemptionsByItemID.keys) {
			guard var flags = tabRuntime.exemptionsByItemID[key] else { continue }
			let shouldBeActive = activeIDs.contains(key)
			if flags.isActiveTab != shouldBeActive {
				flags.isActiveTab = shouldBeActive
				setTabExemption(flags, for: key)
			}
		}
		for activeID in activeIDs {
			var flags = tabRuntime.exemptionsByItemID[activeID] ?? TabExemptionFlags()
			if !flags.isActiveTab {
				flags.isActiveTab = true
				tabRuntime.exemptionsByItemID[activeID] = flags
			}
		}
	}

	func recordSleepStateChanged(itemID: UUID, isSleeping: Bool) {
		emitDelta(.sleepStateChanged(itemID: itemID, isSleeping: isSleeping))
	}

	func evaluateJavaScript(
		tabHandle: ri_handle,
		itemID: UUID? = nil,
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

	func shutdown() {
		tabSleepManager.stop()
		recoveryMonitor.stop()
		scriptTracker.cancelAll()
		tabMRUHistory.removeAll()
		tabPreviewCache.removeAll()
		deltaObservers.removeAll()
		onDelta = nil
	}
}
