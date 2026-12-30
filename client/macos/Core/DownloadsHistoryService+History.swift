import Foundation

extension DownloadsHistoryService {
	// MARK: - Live Chromium History Sessions & Mutations

	var hasHistorySessionAPI: Bool {
		engineGateway.hasAPIField(\.history_cancel)
			&& api.pointee.history_open != nil
			&& api.pointee.history_close != nil
			&& api.pointee.history_query != nil
			&& api.pointee.history_cancel != nil
	}

	var hasHistoryDeleteURLAPI: Bool {
		engineGateway.hasAPIField(\.profile_delete_history_url)
			&& api.pointee.profile_delete_history_url != nil
	}

	var hasHistoryClearAPI: Bool {
		engineGateway.hasAPIField(\.profile_clear_history)
			&& api.pointee.profile_clear_history != nil
	}

	@discardableResult
	func ensureHistorySession(
		for profileID: UUID,
		callback: ri_history_callback,
		context: UnsafeMutableRawPointer?
	) -> ri_handle? {
		if let existing = state.profileRuntime.historyHandle(forProfileID: profileID), existing != 0 {
			return existing
		}
		guard hasHistorySessionAPI,
		      let openHistory = api.pointee.history_open,
		      state.isProfileReady(profileID),
		      let profileHandle = state.profileRuntime.handle(forProfileID: profileID) else {
			return nil
		}
		var sessionHandle: ri_handle = 0
		let status = openHistory(profileHandle, callback, context, &sessionHandle)
		if status == RI_UNSUPPORTED { return nil }
		report(status, operation: "open history session")
		guard status == RI_OK, sessionHandle != 0 else { return nil }
		state.profileRuntime.mutateSession(profileID) { $0.historyHandle = sessionHandle }
		return sessionHandle
	}

	func syncHistorySessionsAndViewModel(
		force: Bool = false,
		ensureSession: (UUID) -> ri_handle?
	) {
		for session in state.profileRuntime.allSessions {
			guard let sessionHandle = session.historyHandle else { continue }
			let profileStillOpen = (session.handle != 0)
			if !profileStillOpen || !session.isReady {
				state.profileRuntime.mutateSession(session.profileID) { $0.historyHandle = nil }
				historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != session.profileID }
				if profileStillOpen {
					_ = api.pointee.history_close?(sessionHandle)
				}
			}
		}

		if let overrideID = selectedHistoryProfileOverrideID,
		   !state.snapshot.profiles.contains(where: { $0.id == overrideID }) {
			selectedHistoryProfileOverrideID = nil
		}
		let activeProfileID = selectedHistoryProfileOverrideID
			?? state.activeProfile?.id
			?? state.snapshot.profiles.first?.id
		let liveSupported: Bool
		if let activeProfileID, hasHistorySessionAPI, state.isProfileReady(activeProfileID) {
			if state.profileRuntime.historyHandle(forProfileID: activeProfileID) != nil {
				liveSupported = true
			} else if force || historyViewModel.isVisible {
				liveSupported = ensureSession(activeProfileID) != nil
			} else {
				liveSupported = false
			}
		} else {
			liveSupported = false
		}

		if !force
			&& !historyViewModel.isVisible
			&& activeProfileID == lastSyncedHistoryProfileID
			&& historySyncGeneration == lastSyncedHistoryGeneration
			&& liveSupported == lastSyncedHistoryLiveSupported {
			return
		}
		lastSyncedHistoryProfileID = activeProfileID
		lastSyncedHistoryGeneration = historySyncGeneration
		lastSyncedHistoryLiveSupported = liveSupported
		historyViewModel.syncContext(profileID: activeProfileID, liveSupported: liveSupported)
	}

	func receiveHistory(_ page: ri_history_page) {
		guard Int(page.struct_size) >= MemoryLayout<ri_history_page>.size else { return }
		guard let profileID = historyRequestProfilesByID.removeValue(forKey: page.request_id),
		      state.profileRuntime.historyHandle(forProfileID: profileID) == page.session else {
			return
		}
		var items: [HistoryStreamItem] = []
		if let entriesPtr = page.entries, page.count > 0 {
			items.reserveCapacity(page.count)
			for entry in UnsafeBufferPointer(start: entriesPtr, count: page.count) {
				let url = entry.url.map { String(cString: $0) } ?? ""
				guard !url.isEmpty else { continue }
				let title = entry.title.map { String(cString: $0) } ?? ""
				let visitDate = Date(timeIntervalSince1970: Double(entry.visit_time_us) / 1_000_000.0)
				items.append(
					HistoryStreamItem(
						url: url,
						title: title,
						visitedAt: visitDate,
						visitTimeMicroseconds: entry.visit_time_us,
						visitCount: Int(entry.visit_count)
					)
				)
			}
		}
		historyViewModel.receiveHistoryPage(
			profileID: profileID,
			requestID: page.request_id,
			entries: items,
			nextEndTimeMicroseconds: page.next_end_time_us,
			hasMore: page.has_more != 0
		)
	}

	func queryHistory(
		requestID: UInt64,
		profileID: UUID,
		query: String,
		endTimeMicroseconds: Int64,
		maxCount: UInt32,
		ensureSession: (UUID) -> ri_handle?
	) -> Bool {
		guard hasHistorySessionAPI,
		      let queryFn = api.pointee.history_query,
		      let session = ensureSession(profileID) else {
			return false
		}
		historyRequestProfilesByID[requestID] = profileID
		let status = query.withCString { cQuery in
			queryFn(session, requestID, cQuery, endTimeMicroseconds, maxCount)
		}
		if status != RI_OK {
			historyRequestProfilesByID.removeValue(forKey: requestID)
			if status != RI_UNSUPPORTED {
				report(status, operation: "query Chromium history")
			}
			return false
		}
		return true
	}

	func cancelHistoryQueries(for profileID: UUID) {
		historyRequestProfilesByID = historyRequestProfilesByID.filter { $0.value != profileID }
		guard hasHistorySessionAPI, let session = state.profileRuntime.historyHandle(forProfileID: profileID) else { return }
		let status = api.pointee.history_cancel?(session) ?? RI_UNSUPPORTED
		if status != RI_OK && status != RI_UNSUPPORTED && status != RI_INVALID_HANDLE {
			report(status, operation: "cancel Chromium history query")
		}
	}

	/// Returns `true` if `finalizeHistoryClearedAll` should run immediately
	/// (for example when async `RI_HISTORY_CLEARED` is not awaited).
	func handleHistoryCleared(
		_ event: EngineEvent,
		onFinalizeClearedAll: (UUID) -> Void,
		onDidMutate: () -> Void
	) {
		guard let profileID = state.profileRuntime.profileID(forHandle: event.profile) else { return }
		let clearedAll = (event.booleanFlag != 0)
		let succeeded = (event.code == Int32(RI_OK.rawValue))

		if clearedAll {
			state.profileRuntime.mutateSession(profileID) { $0.pendingHistoryClear = false }
			guard succeeded else { return }
			onFinalizeClearedAll(profileID)
			return
		}

		guard succeeded else { return }
		let deletedURL = event.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		historySyncGeneration &+= 1
		if !deletedURL.isEmpty {
			historyViewModel.removeURLFromStream(deletedURL, profileID: profileID)
		} else {
			historyViewModel.notifyHistoryMutated(profileID: profileID, allowWipingLoadedPages: true)
		}
		onDidMutate()
	}
}
