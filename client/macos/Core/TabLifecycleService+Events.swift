import AppKit
import Foundation

extension TabLifecycleService {
	// MARK: - Engine Event State Reducers

	func applyAudioStateChanged(itemID: UUID, audible: Bool) {
		var flags = tabRuntime.exemptionsByItemID[itemID] ?? TabExemptionFlags()
		flags.isPlayingAudio = audible
		setTabExemption(flags, for: itemID)
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.isAudible = audible }
		emitDelta(.audioStateChanged(itemID: itemID, isAudible: audible))
	}

	func applyMuteStateChanged(itemID: UUID, isMuted: Bool) {
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.isMuted = isMuted }
		emitDelta(.muteStateChanged(itemID: itemID, isMuted: isMuted))
	}

	func applyPictureInPictureChanged(itemID: UUID, isPictureInPicture: Bool) {
		var flags = tabRuntime.exemptionsByItemID[itemID] ?? TabExemptionFlags()
		flags.isPictureInPicture = isPictureInPicture
		setTabExemption(flags, for: itemID)
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.isPictureInPicture = isPictureInPicture }
		emitDelta(.pictureInPictureChanged(itemID: itemID, isPictureInPicture: isPictureInPicture))
	}

	@discardableResult
	func applyLoadProgressChanged(itemID: UUID, rawProgress: Double) -> Double {
		let raw = rawProgress.isFinite ? rawProgress : 0.0
		let clamped = min(1.0, max(0.0, raw))
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.loadProgress = clamped }
		emitDelta(.loadProgressChanged(itemID: itemID, progress: clamped))
		return clamped
	}

	func applyThemeColorChanged(itemID: UUID, color: NSColor?) {
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.pageThemeColor = color }
		emitDelta(.themeColorChanged(itemID: itemID, hasColor: color != nil))
	}

	@discardableResult
	func applyZoomChanged(itemID: UUID, factor: Double) -> Bool {
		guard factor.isFinite && factor > 0 else { return false }
		tabRuntime.mutateRuntime(forItemID: itemID) { $0.zoomFactor = factor }
		tabPreviewCache.remove(itemID)
		emitDelta(.zoomChanged(itemID: itemID, zoomFactor: factor))
		return true
	}

	func applyFindResult(itemID: UUID, data: EngineFindResultData) {
		var updatedState: TabFindState?
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			if runtime.findState.isVisible || !runtime.findState.query.isEmpty {
				runtime.findState.numberOfMatches = max(0, data.numberOfMatches)
				runtime.findState.activeMatchOrdinal = max(0, data.activeMatchOrdinal)
				runtime.findState.isSearching = !data.finalUpdate
				runtime.findState.lastRequestID = data.requestID
				updatedState = runtime.findState
			}
		}
		if let updatedState {
			emitDelta(.findResultUpdated(itemID: itemID, state: updatedState))
		}
	}

	func applyPermissionRequested(itemID: UUID, event: EngineEvent) {
		let origin = event.url ?? event.text ?? ""
		let prompt = PendingPermissionPrompt(
			requestID: event.requestID,
			tabHandle: event.tab,
			permissionType: event.code,
			origin: origin
		)
		var count: Int?
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			if !runtime.pendingPermissions.contains(where: { $0.requestID == prompt.requestID }) {
				runtime.pendingPermissions.append(prompt)
				count = runtime.pendingPermissions.count
			}
		}
		if let count {
			emitDelta(.permissionsChanged(itemID: itemID, count: count))
		}
	}

	@discardableResult
	func removePermission(itemID: UUID, requestID: UInt64) -> Bool {
		var changed = false
		var remainingCount = 0
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			let before = runtime.pendingPermissions.count
			runtime.pendingPermissions.removeAll { $0.requestID == requestID }
			remainingCount = runtime.pendingPermissions.count
			changed = remainingCount != before
		}
		if changed {
			emitDelta(.permissionsChanged(itemID: itemID, count: remainingCount))
		}
		return changed
	}

	func applyNavStateChanged(itemID: UUID, code: Int32) {
		let canGoBack = (code & Int32(RI_NAV_CAN_GO_BACK)) != 0
		let canGoForward = (code & Int32(RI_NAV_CAN_GO_FORWARD)) != 0
		let isLoading = (code & Int32(RI_NAV_IS_LOADING)) != 0
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.canGoBack = canGoBack
			runtime.canGoForward = canGoForward
			runtime.isLoading = isLoading
		}
		emitDelta(.navStateChanged(itemID: itemID, canGoBack: canGoBack, canGoForward: canGoForward, isLoading: isLoading))
	}

	func applyNavigationStarted(
		itemID: UUID,
		handle: ri_handle,
		startedURL: String?,
		currentItem: SidebarItemRecord
	) {
		_ = engineGateway.recordNavigationAdvance(for: handle)
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.isLoading = true
			runtime.loadProgress = 0.0
			runtime.navigationGeneration &+= 1
			if let startedURL, !startedURL.isEmpty {
				let ignoreIntermediateBlank = (startedURL == "about:blank") && (
					(runtime.committedURL != nil && runtime.committedURL != "about:blank")
					|| (currentItem.effectiveURL != nil && currentItem.effectiveURL != "about:blank")
				)
				if !ignoreIntermediateBlank {
					runtime.provisionalURL = startedURL
				}
			}
			if !sdkBridge.hasNavigationLifecycleAPI && !runtime.hasObservedExplicitNavigationLifecycle {
				runtime.securityInfo = nil
				runtime.pendingPermissions.removeAll()
				if let startedURL,
				   !startedURL.isEmpty,
				   startedURL != "about:blank",
				   runtime.observedPageTitle?.url != startedURL {
					runtime.observedPageTitle = nil
				}
			}
		}
		if !sdkBridge.hasNavigationLifecycleAPI {
			scriptTracker.cancelRequests(forTabHandle: handle)
		}
		tabSleepManager.cancelProbe(for: itemID)
		recoveryMonitor.handleNavigationStarted(itemID: itemID)
		emitDelta(.navigationStarted(itemID: itemID, handle: handle, url: startedURL))
	}

	func applyNavigationCommitted(
		itemID: UUID,
		handle: ri_handle,
		event: EngineEvent
	) -> NavigationCommitOutcome {
		let navData = event.navigation
		let committedURL = event.url ?? ""
		let isSameDocument = navData?.isSameDocument ?? false
		let isErrorPage = navData?.isErrorPage ?? (event.code != 0)
		let netErrorCode = navData?.netErrorCode ?? event.code
		_ = engineGateway.recordNavigationAdvance(for: handle, documentEpoch: navData?.documentEpoch)
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.hasObservedExplicitNavigationLifecycle = true
			runtime.navigationGeneration &+= 1
			if let epoch = navData?.documentEpoch, epoch != 0 {
				runtime.documentEpoch = epoch
			}
			if !isSameDocument {
				runtime.securityInfo = nil
				runtime.pendingPermissions.removeAll()
				if !committedURL.isEmpty && runtime.observedPageTitle?.url != committedURL {
					runtime.observedPageTitle = nil
				}
			}
			if isErrorPage {
				runtime.observedPageTitle = nil
			}
			if runtime.provisionalURL == committedURL || !isSameDocument {
				runtime.provisionalURL = nil
			}
		}
		if !isSameDocument {
			scriptTracker.cancelRequests(forTabHandle: handle)
			tabSleepManager.cancelProbe(for: itemID)
		}
		emitDelta(
			.navigationCommitted(
				itemID: itemID,
				handle: handle,
				url: committedURL,
				isSameDocument: isSameDocument,
				isErrorPage: isErrorPage
			)
		)
		return NavigationCommitOutcome(
			committedURL: committedURL,
			isSameDocument: isSameDocument,
			isErrorPage: isErrorPage,
			netErrorCode: netErrorCode
		)
	}

	func applyNavigationAborted(itemID: UUID, abortedURL: String) {
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.hasObservedExplicitNavigationLifecycle = true
			let matchesProvisional = abortedURL.isEmpty || runtime.provisionalURL == abortedURL
			if matchesProvisional {
				runtime.provisionalURL = nil
				runtime.isLoading = false
				runtime.loadProgress = 0.0
			}
		}
		emitDelta(.navigationAborted(itemID: itemID, url: abortedURL))
	}

	func applyNavigationFinishedReset(itemID: UUID, handle: ri_handle, finishedURL: String?, code: Int32) {
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.securityInfo = nil
			runtime.isLoading = false
			runtime.loadProgress = 0.0
			let resolvedURL = finishedURL ?? ""
			if resolvedURL.isEmpty || runtime.provisionalURL == resolvedURL {
				runtime.provisionalURL = nil
			}
		}
		emitDelta(.navigationFinished(itemID: itemID, handle: handle, url: finishedURL, code: code))
	}

	func applyFaviconUpdated(itemID: UUID, image: NSImage?) {
		var revision: UInt64 = 0
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.faviconRevision &+= 1
			runtime.liveFavicon = image
			revision = runtime.faviconRevision
		}
		emitDelta(.faviconChanged(itemID: itemID, revision: revision, hasImage: image != nil))
	}

	func recordTitleChanged(itemID: UUID, title: String, url: String?) {
		emitDelta(.titleChanged(itemID: itemID, title: title, url: url))
	}

	@discardableResult
	func applyRendererTerminated(itemID: UUID, handle: ri_handle, code: Int32) -> Bool {
		var flags = tabRuntime.exemptionsByItemID[itemID] ?? TabExemptionFlags()
		if flags.isPlayingAudio || flags.isPictureInPicture {
			flags.isPlayingAudio = false
			flags.isPictureInPicture = false
			setTabExemption(flags, for: itemID)
		}
		tabRuntime.mutateRuntime(forItemID: itemID) { runtime in
			runtime.securityInfo = nil
			runtime.isLoading = false
			runtime.loadProgress = 0.0
			runtime.isAudible = false
			runtime.isPictureInPicture = false
			runtime.pendingPermissions.removeAll()
			runtime.pendingCredentialPrompts.removeAll()
			runtime.observedPageTitle = nil
			runtime.provisionalURL = nil
			runtime.pageThemeColor = nil
			runtime.backgroundThumbnailCaptureRequestID = nil
		}
		scriptTracker.cancelRequests(forTabHandle: handle)
		sdkBridge.cancelPendingCaptures(forTab: handle)
		tabSleepManager.cancelProbe(for: itemID)
		let wasIntentional = consumeIntentionalClose(handle)
		let shouldMarkCrashed = !wasIntentional && code != Int32(RI_RENDERER_EXIT_NORMAL.rawValue)
		if shouldMarkCrashed {
			recoveryMonitor.markCrashed(itemID: itemID, reasonCode: code)
		}
		emitDelta(.rendererTerminated(itemID: itemID, handle: handle, wasIntentional: wasIntentional, reasonCode: code))
		if shouldMarkCrashed {
			emitDelta(.recoveryStateChanged(itemID: itemID, state: recoveryMonitor.state(for: itemID)))
		}
		return shouldMarkCrashed
	}

	func markRendererUnresponsive(itemID: UUID) {
		recoveryMonitor.markUnresponsive(itemID: itemID)
		emitDelta(.recoveryStateChanged(itemID: itemID, state: recoveryMonitor.state(for: itemID)))
	}

	func markRendererResponsive(itemID: UUID) {
		recoveryMonitor.markResponsive(itemID: itemID)
		emitDelta(.recoveryStateChanged(itemID: itemID, state: recoveryMonitor.state(for: itemID)))
	}
}
