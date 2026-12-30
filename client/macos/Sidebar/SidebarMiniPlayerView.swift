import AppKit
import SwiftUI

struct SidebarMiniPlayerItem {
	let itemID: UUID
	let profileID: UUID
	let spaceID: UUID?
	let spaceName: String?
	let title: String
	let urlString: String
	let favicon: NSImage?
	let isPlaying: Bool
	let isMuted: Bool
	let isPictureInPicture: Bool

	var displayTitle: String {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty {
			return trimmed
		}
		if let host = URL(string: urlString)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return "Media"
	}
}

enum SidebarMiniPlayerAction: Equatable {
	case togglePlayPause
	case previousTrack
	case nextTrack
	case togglePictureInPicture
}

protocol SidebarMiniPlayerDelegate: AnyObject {
	func sidebarMiniPlayerItem() -> SidebarMiniPlayerItem?
	func sidebarMiniPlayerActivateTab(_ itemID: UUID)
	func sidebarMiniPlayerPerform(_ action: SidebarMiniPlayerAction, forItemID itemID: UUID)
	func sidebarMiniPlayerToggleMute(_ itemID: UUID)
	func sidebarMiniPlayerCloseTab(_ itemID: UUID)
}

enum SidebarMiniPlayerMediaScript {
	private static let collectMediaElementsJS = """
	function collectMedia(root, out) {
		if (!root) return;
		var nodes = [];
		try {
			nodes = root.querySelectorAll('video, audio');
		} catch (e) {}
		for (var i = 0; i < nodes.length; i++) {
			out.push(nodes[i]);
		}
		var all = [];
		try {
			all = root.querySelectorAll('*');
		} catch (e) {}
		for (var j = 0; j < all.length; j++) {
			var el = all[j];
			if (el.shadowRoot) {
				collectMedia(el.shadowRoot, out);
			}
			if (el.tagName === 'IFRAME') {
				try {
					if (el.contentDocument) {
						collectMedia(el.contentDocument, out);
					}
				} catch (e) {}
			}
		}
	}
	function isUsableMedia(el) {
		return Boolean(el && (el.readyState > 0 || el.currentSrc || el.getAttribute('src') || el.srcObject));
	}
	function mediaArea(el) {
		try {
			var rect = el.getBoundingClientRect();
			return Math.max(0, rect.width) * Math.max(0, rect.height);
		} catch (e) {
			return 0;
		}
	}
	function pickPrimaryMedia(list) {
		if (!list.length) return null;
		var playing = list.filter(function(el) { return !el.paused && !el.ended; });
		if (playing.length) {
			playing.sort(function(a, b) { return mediaArea(b) - mediaArea(a); });
			return playing[0];
		}
		var usable = list.filter(isUsableMedia);
		var pool = usable.length ? usable : list;
		pool.sort(function(a, b) {
			var aStarted = a.currentTime > 0 ? 1 : 0;
			var bStarted = b.currentTime > 0 ? 1 : 0;
			if (aStarted !== bStarted) return bStarted - aStarted;
			if (a.readyState !== b.readyState) return b.readyState - a.readyState;
			return mediaArea(b) - mediaArea(a);
		});
		return pool[0];
	}
	function isClickableButton(btn) {
		if (!btn) return false;
		if (btn.disabled) return false;
		if (btn.getAttribute && btn.getAttribute('aria-disabled') === 'true') return false;
		try {
			var style = window.getComputedStyle(btn);
			if (style.display === 'none' || style.visibility === 'hidden') return false;
		} catch (e) {}
		return true;
	}
	function clickFirstMatchingSelector(selectors) {
		for (var i = 0; i < selectors.length; i++) {
			var matches = [];
			try {
				matches = document.querySelectorAll(selectors[i]);
			} catch (e) {}
			for (var j = 0; j < matches.length; j++) {
				var btn = matches[j];
				if (isClickableButton(btn)) {
					btn.click();
					return true;
				}
			}
		}
		return false;
	}
	"""

	static let pauseAllMediaScript: String = """
	(function() {
		try {
			\(collectMediaElementsJS)
			var media = [];
			collectMedia(document, media);
			var pausedCount = 0;
			for (var i = 0; i < media.length; i++) {
				try {
					media[i].pause();
					pausedCount++;
				} catch (e) {}
			}
			return JSON.stringify({ ok: true, state: 'paused', count: pausedCount });
		} catch (e) {
			return JSON.stringify({ ok: false });
		}
	})()
	"""

	static func togglePlayPauseScript(preferPause: Bool? = nil) -> String {
		let preferLiteral: String
		switch preferPause {
		case .some(true): preferLiteral = "true"
		case .some(false): preferLiteral = "false"
		case .none: preferLiteral = "null"
		}
		return """
		(function() {
			try {
				\(collectMediaElementsJS)
				var preferPause = \(preferLiteral);
				var media = [];
				collectMedia(document, media);
				var playing = media.filter(function(el) { return !el.paused && !el.ended; });
				if (playing.length > 0 && preferPause !== false) {
					for (var i = 0; i < playing.length; i++) {
						try { playing[i].pause(); } catch (e) {}
					}
					return JSON.stringify({ ok: true, state: 'paused', count: playing.length });
				}
				var target = pickPrimaryMedia(media);
				if (target) {
					if (preferPause === true) {
						try { target.pause(); } catch (e) {}
						return JSON.stringify({ ok: true, state: 'paused', count: 1 });
					}
					try {
						var res = target.play();
						if (res && typeof res.catch === 'function') {
							res.catch(function() {});
						}
					} catch (e) {
						return JSON.stringify({ ok: false, state: 'paused', count: 1 });
					}
					return JSON.stringify({ ok: true, state: 'playing', count: 1 });
				}
				var fallbackClicked = clickFirstMatchingSelector([
					'[data-testid="control-button-playpause"]',
					'.ytp-play-button',
					'.bpx-player-ctrl-play',
					'.playControl',
					'button[aria-label="Pause"]',
					'button[aria-label="Play"]'
				]);
				return JSON.stringify({ ok: fallbackClicked, state: fallbackClicked ? (preferPause === true ? 'paused' : 'playing') : 'paused', fallback: true });
			} catch (e) {
				return JSON.stringify({ ok: false, state: 'paused' });
			}
		})()
		"""
	}

	static let previousTrackScript: String = """
	(function() {
		try {
			\(collectMediaElementsJS)
			var clicked = clickFirstMatchingSelector([
				'[data-testid="control-button-skip-back"]',
				'ytmusic-player-bar .previous-button',
				'.ytp-prev-button',
				'.bpx-player-ctrl-prev',
				'.bilibili-player-video-btn-prev',
				'.skipControl__previous',
				'amp-chrome-player .playback-controls__previous',
				'button[aria-label*="Previous track" i]',
				'button[aria-label*="Previous video" i]',
				'button[aria-label="Previous" i]'
			]);
			if (clicked) {
				return JSON.stringify({ ok: true, method: 'button' });
			}
			var media = [];
			collectMedia(document, media);
			var usable = media.filter(isUsableMedia);
			var pool = usable.length ? usable : media;
			var active = pickPrimaryMedia(pool);
			if (!active) {
				return JSON.stringify({ ok: false });
			}
			var idx = pool.indexOf(active);
			if (idx > 0 && active.currentTime <= 3) {
				try { active.pause(); } catch (e) {}
				var prev = pool[idx - 1];
				try { prev.currentTime = 0; } catch (e) {}
				try {
					var res = prev.play();
					if (res && typeof res.catch === 'function') {
						res.catch(function() {});
					}
				} catch (e) {}
				return JSON.stringify({ ok: true, method: 'previous-element' });
			}
			try { active.currentTime = 0; } catch (e) {}
			return JSON.stringify({ ok: true, method: 'restart' });
		} catch (e) {
			return JSON.stringify({ ok: false });
		}
	})()
	"""

	static let nextTrackScript: String = """
	(function() {
		try {
			\(collectMediaElementsJS)
			var clicked = clickFirstMatchingSelector([
				'[data-testid="control-button-skip-forward"]',
				'ytmusic-player-bar .next-button',
				'.ytp-next-button',
				'.bpx-player-ctrl-next',
				'.bilibili-player-video-btn-next',
				'.skipControl__next',
				'amp-chrome-player .playback-controls__next',
				'button[aria-label*="Next track" i]',
				'button[aria-label*="Next video" i]',
				'button[aria-label="Next" i]'
			]);
			if (clicked) {
				return JSON.stringify({ ok: true, method: 'button' });
			}
			var media = [];
			collectMedia(document, media);
			var usable = media.filter(isUsableMedia);
			var pool = usable.length ? usable : media;
			var active = pickPrimaryMedia(pool);
			if (!active) {
				return JSON.stringify({ ok: false });
			}
			var idx = pool.indexOf(active);
			if (idx >= 0 && idx + 1 < pool.length) {
				try { active.pause(); } catch (e) {}
				var next = pool[idx + 1];
				try { next.currentTime = 0; } catch (e) {}
				try {
					var res = next.play();
					if (res && typeof res.catch === 'function') {
						res.catch(function() {});
					}
				} catch (e) {}
				return JSON.stringify({ ok: true, method: 'next-element' });
			}
			if (isFinite(active.duration) && active.duration > 0) {
				try {
					active.currentTime = Math.min(active.duration, active.currentTime + 10);
				} catch (e) {}
				return JSON.stringify({ ok: true, method: 'seek-forward' });
			}
			return JSON.stringify({ ok: false });
		} catch (e) {
			return JSON.stringify({ ok: false });
		}
	})()
	"""

	static let togglePictureInPictureScript: String = """
	(function() {
		try {
			if (document.pictureInPictureElement && typeof document.exitPictureInPicture === 'function') {
				Promise.resolve(document.exitPictureInPicture()).catch(function() {});
				return JSON.stringify({ ok: true, pip: false });
			}
			\(collectMediaElementsJS)
			var media = [];
			collectMedia(document, media);
			var videos = media.filter(function(el) { return el.tagName === 'VIDEO'; });
			var target = pickPrimaryMedia(videos);
			if (target && typeof target.requestPictureInPicture === 'function' && !target.disablePictureInPicture) {
				Promise.resolve(target.requestPictureInPicture()).catch(function() {});
				return JSON.stringify({ ok: true, pip: true });
			}
			return JSON.stringify({ ok: false });
		} catch (e) {
			return JSON.stringify({ ok: false });
		}
	})()
	"""

	static func parseReportedPlaybackState(from payload: String?) -> Bool? {
		guard let payload,
		      let data = payload.data(using: .utf8),
		      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		      let ok = object["ok"] as? Bool else {
			return nil
		}
		let state = object["state"] as? String
		if !ok {
			return state == "paused" ? false : nil
		}
		if state == "playing" {
			return true
		}
		if state == "paused" {
			return false
		}
		return nil
	}
}

struct SidebarMiniPlayerCandidate {
	let itemID: UUID
	let handle: EngineTabHandle
	let profileID: UUID
	let spaceID: UUID?
	let spaceName: String?
	let title: String
	let urlString: String
	let favicon: NSImage?
	let isAudible: Bool
	let isMuted: Bool
	let isPictureInPicture: Bool
	let lastActiveAt: Date?
}

final class SidebarMiniPlayerTracker {
	static let stateDidChangeNotification = Notification.Name("RiArcMiniPlayerStateDidChange")
	static let defaultAwaitingPlaybackTimeout: TimeInterval = 2.0

	private struct RetainedMedia {
		let itemID: UUID
		let handle: EngineTabHandle
		let profileID: UUID
		var capturedURL: String
		var isPausedByUser: Bool
		var isRetainedForMute: Bool
		var isAwaitingPlayback: Bool
		var awaitingPlaybackSince: Date?
		var sequence: UInt64
	}

	var awaitingPlaybackTimeout: TimeInterval = SidebarMiniPlayerTracker.defaultAwaitingPlaybackTimeout
	var nowProvider: () -> Date = Date.init
	var onPendingPlaybackTimedOut: (() -> Void)?

	private var sequenceCounter: UInt64 = 0
	private var becameAudibleSeqByItemID: [UUID: UInt64] = [:]
	private var lastControlledSeqByItemID: [UUID: UInt64] = [:]
	private var lastKnownHandleByItemID: [UUID: EngineTabHandle] = [:]
	private var previouslyAudibleItemIDs: Set<UUID> = []
	private var dismissedHandleByItemID: [UUID: EngineTabHandle] = [:]
	private var retained: RetainedMedia?
	private var pendingPlaybackTimeoutWorkItem: DispatchWorkItem?
	private(set) var currentItem: SidebarMiniPlayerItem?

	deinit {
		pendingPlaybackTimeoutWorkItem?.cancel()
	}

	private func cancelPendingPlaybackTimeout() {
		pendingPlaybackTimeoutWorkItem?.cancel()
		pendingPlaybackTimeoutWorkItem = nil
	}

	private func schedulePendingPlaybackTimeout(itemID: UUID, handle: EngineTabHandle, sequence: UInt64) {
		cancelPendingPlaybackTimeout()
		let timeout = max(0.05, awaitingPlaybackTimeout)
		let workItem = DispatchWorkItem { [weak self] in
			self?.handlePendingPlaybackTimeout(itemID: itemID, handle: handle, sequence: sequence)
		}
		pendingPlaybackTimeoutWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: workItem)
	}

	private func handlePendingPlaybackTimeout(itemID: UUID, handle: EngineTabHandle, sequence: UInt64) {
		pendingPlaybackTimeoutWorkItem = nil
		guard var currentRetained = retained,
		      currentRetained.itemID == itemID,
		      currentRetained.handle == handle,
		      currentRetained.sequence == sequence,
		      currentRetained.isAwaitingPlayback else {
			return
		}
		currentRetained.isAwaitingPlayback = false
		currentRetained.awaitingPlaybackSince = nil
		currentRetained.isPausedByUser = true
		retained = currentRetained
		if let existing = currentItem, existing.itemID == itemID, existing.isPlaying {
			currentItem = SidebarMiniPlayerItem(
				itemID: existing.itemID,
				profileID: existing.profileID,
				spaceID: existing.spaceID,
				spaceName: existing.spaceName,
				title: existing.title,
				urlString: existing.urlString,
				favicon: existing.favicon,
				isPlaying: false,
				isMuted: existing.isMuted,
				isPictureInPicture: existing.isPictureInPicture
			)
		}
		onPendingPlaybackTimedOut?()
		NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: self)
	}

	private func nextSequence() -> UInt64 {
		sequenceCounter &+= 1
		return sequenceCounter
	}

	func reconcile(
		activeProfileID: UUID?,
		activeItemID: UUID?,
		activeSplitItemIDs: Set<UUID> = [],
		candidates: [SidebarMiniPlayerCandidate]
	) {
		var excludedActiveIDs = activeSplitItemIDs
		if let activeItemID {
			excludedActiveIDs.insert(activeItemID)
		}
		let liveCandidatesByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.itemID, $0) })
		let liveIDs = Set(liveCandidatesByID.keys)

		// Prune closed/recreated handles.
		for (itemID, previousHandle) in lastKnownHandleByItemID {
			if liveCandidatesByID[itemID]?.handle != previousHandle {
				becameAudibleSeqByItemID.removeValue(forKey: itemID)
				lastControlledSeqByItemID.removeValue(forKey: itemID)
				previouslyAudibleItemIDs.remove(itemID)
				dismissedHandleByItemID.removeValue(forKey: itemID)
				if retained?.itemID == itemID {
					retained = nil
				}
			}
		}
		becameAudibleSeqByItemID = becameAudibleSeqByItemID.filter { liveIDs.contains($0.key) }
		lastControlledSeqByItemID = lastControlledSeqByItemID.filter { liveIDs.contains($0.key) }
		previouslyAudibleItemIDs = previouslyAudibleItemIDs.intersection(liveIDs)
		dismissedHandleByItemID = dismissedHandleByItemID.filter { itemID, handle in
			liveCandidatesByID[itemID]?.handle == handle
		}
		lastKnownHandleByItemID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.itemID, $0.handle) })

		// Track audible transitions across all live tabs.
		for candidate in candidates {
			let wasAudible = previouslyAudibleItemIDs.contains(candidate.itemID)
			if candidate.isAudible {
				previouslyAudibleItemIDs.insert(candidate.itemID)
				if !wasAudible || becameAudibleSeqByItemID[candidate.itemID] == nil {
					becameAudibleSeqByItemID[candidate.itemID] = nextSequence()
				}
				if !wasAudible {
					// A fresh playback start lifts a previous Mini Player dismissal.
					dismissedHandleByItemID.removeValue(forKey: candidate.itemID)
					if var currentRetained = retained,
					   currentRetained.itemID == candidate.itemID,
					   currentRetained.handle == candidate.handle {
						currentRetained.isPausedByUser = false
						currentRetained.isAwaitingPlayback = false
						currentRetained.awaitingPlaybackSince = nil
						currentRetained.capturedURL = candidate.urlString
						retained = currentRetained
						cancelPendingPlaybackTimeout()
					}
				}
			} else {
				previouslyAudibleItemIDs.remove(candidate.itemID)
			}
		}

		// Validate retained entry against live tab state.
		if var currentRetained = retained {
			guard let candidate = liveCandidatesByID[currentRetained.itemID],
			      candidate.handle == currentRetained.handle else {
				cancelPendingPlaybackTimeout()
				retained = nil
				reconcileResolvedItem(
					activeProfileID: activeProfileID,
					excludedActiveIDs: excludedActiveIDs,
					candidates: candidates,
					liveCandidatesByID: liveCandidatesByID
				)
				return
			}
			let urlChanged = !currentRetained.capturedURL.isEmpty
				&& !candidate.urlString.isEmpty
				&& candidate.urlString != currentRetained.capturedURL
			if urlChanged && !candidate.isAudible {
				cancelPendingPlaybackTimeout()
				retained = nil
			} else if !candidate.isAudible {
				if currentRetained.isAwaitingPlayback,
				   let since = currentRetained.awaitingPlaybackSince,
				   nowProvider().timeIntervalSince(since) >= awaitingPlaybackTimeout {
					currentRetained.isAwaitingPlayback = false
					currentRetained.awaitingPlaybackSince = nil
					currentRetained.isPausedByUser = true
					retained = currentRetained
					cancelPendingPlaybackTimeout()
				}
				let keepForPause = currentRetained.isPausedByUser
				let keepForPendingPlay = currentRetained.isAwaitingPlayback
				let keepForMute = currentRetained.isRetainedForMute && candidate.isMuted
				if !keepForPause && !keepForPendingPlay && !keepForMute {
					cancelPendingPlaybackTimeout()
					retained = nil
				}
			}
		}

		reconcileResolvedItem(
			activeProfileID: activeProfileID,
			excludedActiveIDs: excludedActiveIDs,
			candidates: candidates,
			liveCandidatesByID: liveCandidatesByID
		)
	}

	private func reconcileResolvedItem(
		activeProfileID: UUID?,
		excludedActiveIDs: Set<UUID>,
		candidates: [SidebarMiniPlayerCandidate],
		liveCandidatesByID: [UUID: SidebarMiniPlayerCandidate]
	) {
		guard let activeProfileID else {
			currentItem = nil
			return
		}

		let allAudibleInProfile = candidates.filter {
			$0.profileID == activeProfileID && $0.isAudible && !$0.isPictureInPicture
		}

		// Keep recency fresh for currently active audible tabs so switching away reveals them immediately.
		let highestOtherRank = allAudibleInProfile
			.filter { !excludedActiveIDs.contains($0.itemID) }
			.map { max(becameAudibleSeqByItemID[$0.itemID] ?? 0, lastControlledSeqByItemID[$0.itemID] ?? 0) }
			.max() ?? 0
		for activeAudible in allAudibleInProfile where excludedActiveIDs.contains(activeAudible.itemID) {
			let activeRank = max(
				becameAudibleSeqByItemID[activeAudible.itemID] ?? 0,
				lastControlledSeqByItemID[activeAudible.itemID] ?? 0
			)
			if activeRank <= highestOtherRank {
				becameAudibleSeqByItemID[activeAudible.itemID] = nextSequence()
			}
		}

		// Arc never shows the Mini Player for the currently visible active tab (or its split peers),
		// nor for a tab explicitly dismissed via "Close Mini Player" until playback restarts.
		let visibleAudibleInProfile = allAudibleInProfile.filter { candidate in
			!excludedActiveIDs.contains(candidate.itemID)
				&& dismissedHandleByItemID[candidate.itemID] != candidate.handle
		}

		if !visibleAudibleInProfile.isEmpty {
			let selected = visibleAudibleInProfile.max(by: { lhs, rhs in
				let lhsRank = max(becameAudibleSeqByItemID[lhs.itemID] ?? 0, lastControlledSeqByItemID[lhs.itemID] ?? 0)
				let rhsRank = max(becameAudibleSeqByItemID[rhs.itemID] ?? 0, lastControlledSeqByItemID[rhs.itemID] ?? 0)
				if lhsRank != rhsRank {
					return lhsRank < rhsRank
				}
				let lhsDate = lhs.lastActiveAt ?? .distantPast
				let rhsDate = rhs.lastActiveAt ?? .distantPast
				if lhsDate != rhsDate {
					return lhsDate < rhsDate
				}
				return lhs.itemID.uuidString < rhs.itemID.uuidString
			})!

			if let currentRetained = retained, currentRetained.itemID != selected.itemID {
				retained = nil
			}
			let effectivePlaying: Bool
			if let currentRetained = retained,
			   currentRetained.itemID == selected.itemID,
			   currentRetained.handle == selected.handle,
			   currentRetained.isPausedByUser {
				effectivePlaying = false
			} else {
				effectivePlaying = true
			}
			currentItem = makeItem(from: selected, isPlaying: effectivePlaying)
			return
		}

		// No visible background audible tab in this profile; fall back to recently controlled tab if valid and inactive.
		if let currentRetained = retained,
		   currentRetained.profileID == activeProfileID,
		   !excludedActiveIDs.contains(currentRetained.itemID),
		   dismissedHandleByItemID[currentRetained.itemID] != currentRetained.handle,
		   let candidate = liveCandidatesByID[currentRetained.itemID],
		   candidate.handle == currentRetained.handle,
		   !candidate.isPictureInPicture {
			let isPlaying = !currentRetained.isPausedByUser && (currentRetained.isAwaitingPlayback || currentRetained.isRetainedForMute)
			currentItem = makeItem(from: candidate, isPlaying: isPlaying)
			return
		}

		currentItem = nil
	}

	private func makeItem(from candidate: SidebarMiniPlayerCandidate, isPlaying: Bool) -> SidebarMiniPlayerItem {
		SidebarMiniPlayerItem(
			itemID: candidate.itemID,
			profileID: candidate.profileID,
			spaceID: candidate.spaceID,
			spaceName: candidate.spaceName,
			title: candidate.title,
			urlString: candidate.urlString,
			favicon: candidate.favicon,
			isPlaying: isPlaying,
			isMuted: candidate.isMuted,
			isPictureInPicture: candidate.isPictureInPicture
		)
	}

	func recordPlayPauseIntent(
		itemID: UUID,
		handle: EngineTabHandle,
		profileID: UUID,
		urlString: String,
		currentlyPlaying: Bool
	) {
		dismissedHandleByItemID.removeValue(forKey: itemID)
		let seq = nextSequence()
		lastControlledSeqByItemID[itemID] = seq
		let wasRetainedForMute = (retained?.itemID == itemID && retained?.handle == handle)
			? (retained?.isRetainedForMute ?? false)
			: false
		let awaitingPlay = !currentlyPlaying
		retained = RetainedMedia(
			itemID: itemID,
			handle: handle,
			profileID: profileID,
			capturedURL: urlString,
			isPausedByUser: currentlyPlaying,
			isRetainedForMute: wasRetainedForMute,
			isAwaitingPlayback: awaitingPlay,
			awaitingPlaybackSince: awaitingPlay ? nowProvider() : nil,
			sequence: seq
		)
		if awaitingPlay {
			schedulePendingPlaybackTimeout(itemID: itemID, handle: handle, sequence: seq)
		} else {
			cancelPendingPlaybackTimeout()
		}
	}

	func applyPlayPauseScriptResult(itemID: UUID, handle: EngineTabHandle, reportedPlaying: Bool) {
		guard var currentRetained = retained,
		      currentRetained.itemID == itemID,
		      currentRetained.handle == handle else {
			return
		}
		currentRetained.isPausedByUser = !reportedPlaying
		currentRetained.isAwaitingPlayback = reportedPlaying
		currentRetained.awaitingPlaybackSince = reportedPlaying ? nowProvider() : nil
		retained = currentRetained
		if reportedPlaying {
			schedulePendingPlaybackTimeout(itemID: itemID, handle: handle, sequence: currentRetained.sequence)
		} else {
			cancelPendingPlaybackTimeout()
		}
	}

	func recordTrackControl(
		itemID: UUID,
		handle: EngineTabHandle,
		profileID: UUID,
		urlString: String
	) {
		dismissedHandleByItemID.removeValue(forKey: itemID)
		let seq = nextSequence()
		lastControlledSeqByItemID[itemID] = seq
		if var currentRetained = retained,
		   currentRetained.itemID == itemID,
		   currentRetained.handle == handle {
			currentRetained.sequence = seq
			currentRetained.capturedURL = urlString
			retained = currentRetained
		} else {
			retained = RetainedMedia(
				itemID: itemID,
				handle: handle,
				profileID: profileID,
				capturedURL: urlString,
				isPausedByUser: false,
				isRetainedForMute: false,
				isAwaitingPlayback: true,
				awaitingPlaybackSince: nowProvider(),
				sequence: seq
			)
			schedulePendingPlaybackTimeout(itemID: itemID, handle: handle, sequence: seq)
		}
	}

	func recordMuteToggle(
		itemID: UUID,
		handle: EngineTabHandle,
		profileID: UUID,
		urlString: String,
		nextMuted: Bool,
		wasAudibleOrControlled: Bool
	) {
		dismissedHandleByItemID.removeValue(forKey: itemID)
		let seq = nextSequence()
		if nextMuted {
			guard wasAudibleOrControlled else { return }
			lastControlledSeqByItemID[itemID] = seq
			if var currentRetained = retained,
			   currentRetained.itemID == itemID,
			   currentRetained.handle == handle {
				currentRetained.isRetainedForMute = true
				currentRetained.sequence = seq
				retained = currentRetained
			} else {
				retained = RetainedMedia(
					itemID: itemID,
					handle: handle,
					profileID: profileID,
					capturedURL: urlString,
					isPausedByUser: false,
					isRetainedForMute: true,
					isAwaitingPlayback: false,
					awaitingPlaybackSince: nil,
					sequence: seq
				)
			}
		} else if var currentRetained = retained,
		          currentRetained.itemID == itemID,
		          currentRetained.handle == handle {
			currentRetained.isRetainedForMute = false
			if !currentRetained.isPausedByUser && !currentRetained.isAwaitingPlayback {
				cancelPendingPlaybackTimeout()
				retained = nil
			} else {
				retained = currentRetained
			}
		}
	}

	func recordDismissed(_ itemID: UUID, handle: EngineTabHandle? = nil) {
		if let resolvedHandle = handle ?? lastKnownHandleByItemID[itemID] {
			dismissedHandleByItemID[itemID] = resolvedHandle
		}
		if retained?.itemID == itemID {
			cancelPendingPlaybackTimeout()
			retained = nil
		}
		if currentItem?.itemID == itemID {
			currentItem = nil
		}
	}

	func recordTabClosed(_ itemID: UUID) {
		becameAudibleSeqByItemID.removeValue(forKey: itemID)
		lastControlledSeqByItemID.removeValue(forKey: itemID)
		lastKnownHandleByItemID.removeValue(forKey: itemID)
		previouslyAudibleItemIDs.remove(itemID)
		dismissedHandleByItemID.removeValue(forKey: itemID)
		if retained?.itemID == itemID {
			cancelPendingPlaybackTimeout()
			retained = nil
		}
		if currentItem?.itemID == itemID {
			currentItem = nil
		}
	}
}

extension SidebarViewModel {
	var miniPlayerItem: SidebarMiniPlayerItem? {
		if let miniDelegate = delegate as? SidebarMiniPlayerDelegate {
			return miniDelegate.sidebarMiniPlayerItem()
		}
		return fallbackMiniPlayerItemFromSnapshot()
	}

	private func fallbackMiniPlayerItemFromSnapshot() -> SidebarMiniPlayerItem? {
		let profileID = snapshot.activeProfile?.id ?? snapshot.activeSpace?.profileID ?? UUID()
		let spaceID = snapshot.activeSpaceID
		let spaceName = snapshot.activeSpace?.name
		let activeItemID = snapshot.activeItemID
		var excludedIDs: Set<UUID> = []
		if let activeItemID {
			excludedIDs.insert(activeItemID)
			if let activeGroupID = snapshot.workspaceItems.first(where: { $0.id == activeItemID })?.splitGroupID {
				for member in snapshot.workspaceItems where member.splitGroupID == activeGroupID {
					excludedIDs.insert(member.id)
				}
			}
		}
		if let fav = snapshot.favorites.first(where: { $0.isAudible && !excludedIDs.contains($0.id) }) {
			return SidebarMiniPlayerItem(
				itemID: fav.id,
				profileID: profileID,
				spaceID: nil,
				spaceName: spaceName,
				title: fav.title,
				urlString: fav.urlString,
				favicon: fav.favicon,
				isPlaying: true,
				isMuted: fav.isMuted,
				isPictureInPicture: false
			)
		}
		func findAudibleNode(in nodes: [SidebarTreeNode]) -> SidebarTreeNode? {
			for node in nodes {
				if node.kind == .tab && node.isAudible && !excludedIDs.contains(node.id) {
					return node
				}
				if !node.children.isEmpty, let nested = findAudibleNode(in: node.children) {
					return nested
				}
			}
			return nil
		}
		if let node = findAudibleNode(in: snapshot.pinnedNodes) ?? findAudibleNode(in: snapshot.todayNodes) {
			return SidebarMiniPlayerItem(
				itemID: node.id,
				profileID: profileID,
				spaceID: spaceID,
				spaceName: spaceName,
				title: node.title,
				urlString: node.urlString ?? "",
				favicon: node.favicon,
				isPlaying: true,
				isMuted: node.isMuted,
				isPictureInPicture: false
			)
		}
		return nil
	}

	func miniPlayerActivateTab(_ itemID: UUID) {
		if let miniDelegate = delegate as? SidebarMiniPlayerDelegate {
			miniDelegate.sidebarMiniPlayerActivateTab(itemID)
		} else {
			selectItem(id: itemID)
		}
	}

	func miniPlayerPerform(_ action: SidebarMiniPlayerAction, forItemID itemID: UUID) {
		(delegate as? SidebarMiniPlayerDelegate)?.sidebarMiniPlayerPerform(action, forItemID: itemID)
	}

	func miniPlayerToggleMute(_ itemID: UUID) {
		if let miniDelegate = delegate as? SidebarMiniPlayerDelegate {
			miniDelegate.sidebarMiniPlayerToggleMute(itemID)
		} else {
			toggleMute(itemID)
		}
	}

	func miniPlayerCloseTab(_ itemID: UUID) {
		if let miniDelegate = delegate as? SidebarMiniPlayerDelegate {
			let alreadyMuted: Bool = {
				if let activeMini = miniDelegate.sidebarMiniPlayerItem(), activeMini.itemID == itemID {
					return activeMini.isMuted
				}
				if let fav = snapshot.favorites.first(where: { $0.id == itemID }) {
					return fav.isMuted
				}
				if let record = snapshot.workspaceItems.first(where: { $0.id == itemID }) {
					return record.isMuted
				}
				return false
			}()
			if !alreadyMuted {
				miniDelegate.sidebarMiniPlayerToggleMute(itemID)
			}
			miniDelegate.sidebarMiniPlayerCloseTab(itemID)
		} else {
			closeItem(id: itemID)
		}
	}
}

struct SidebarMiniPlayerView: View {
	static let restingHeight: CGFloat = 36
	static let headerHeight: CGFloat = 30
	static let topSpacing: CGFloat = 6
	static let bottomSpacing: CGFloat = 5
	static let restingSlotHeight: CGFloat = restingHeight + topSpacing + bottomSpacing
	static let cornerRadius: CGFloat = 10
	static let horizontalPadding: CGFloat = SidebarAppearance.outerHorizontalPadding

	static func visibilityAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: 0.22, bounce: 0.0)
		}
		return .spring(response: 0.22, dampingFraction: 1.0)
	}

	static func expandAnimation() -> Animation {
		if #available(macOS 14.0, *) {
			return .spring(duration: 0.20, bounce: 0.0)
		}
		return .spring(response: 0.20, dampingFraction: 1.0)
	}

	@ObservedObject var model: SidebarViewModel
	let item: SidebarMiniPlayerItem
	var forceExpandedForPreview: Bool = false

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isCardHovered = false
	@State private var isTitleHovered = false

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var isExpanded: Bool {
		forceExpandedForPreview || isCardHovered
	}

	private var cardFill: Color {
		if colors.isDark {
			return isExpanded
				? Color(nsColor: NSColor(srgbRed: 0.04, green: 0.03, blue: 0.05, alpha: 1.0))
				: Color(nsColor: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0))
		}
		return Color(nsColor: NSColor(srgbRed: 252.0 / 255.0, green: 250.0 / 255.0, blue: 249.0 / 255.0, alpha: 1.0))
	}

	static func cardBorderColor(isDark: Bool) -> NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.12)
			: NSColor(white: 0.0, alpha: 0.06)
	}

	private var cardBorder: Color {
		Color(nsColor: Self.cardBorderColor(isDark: colors.isDark))
	}

	private var cardShadow: Color {
		colors.isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.11)
	}

	private var titleColor: Color {
		colors.isDark
			? Color(nsColor: NSColor(white: 0.92, alpha: 0.94))
			: Color(nsColor: NSColor(white: 0.12, alpha: 0.92))
	}

	private var iconRestingColor: NSColor {
		colors.isDark
			? NSColor(white: 0.68, alpha: 1.0)
			: NSColor(white: 0.38, alpha: 1.0)
	}

	private var iconHoverColor: NSColor {
		colors.isDark
			? NSColor(white: 0.96, alpha: 1.0)
			: NSColor(white: 0.14, alpha: 1.0)
	}

	private var controlHoverFill: NSColor {
		colors.isDark
			? NSColor(white: 1.0, alpha: 0.14)
			: NSColor(white: 0.0, alpha: 0.08)
	}

	var body: some View {
		let cardShape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)

		VStack(spacing: 0) {
			if isExpanded {
				HStack(spacing: 4) {
					Button {
						model.miniPlayerActivateTab(item.itemID)
					} label: {
						Text(item.displayTitle)
							.font(.system(size: 12.5, weight: .medium))
							.foregroundColor(titleColor)
							.lineLimit(1)
							.truncationMode(.tail)
							.frame(maxWidth: .infinity, alignment: .leading)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.focusable(false)
					.onHover { isTitleHovered = $0 }
					.arcPillTooltip(ArcTooltipContent(title: "Back to Tab"), isHovered: isTitleHovered, placement: .above)
					.accessibilityLabel(Text("Switch to \(item.displayTitle)"))

					HStack(spacing: 2) {
						MiniPlayerControlButton(
							symbol: "pip",
							label: item.isPictureInPicture ? "Exit Picture in Picture" : "Open Picture in Picture",
							tooltip: item.isPictureInPicture ? "Exit Picture in Picture" : "Open Picture in Picture",
							restingColor: iconRestingColor,
							hoverColor: iconHoverColor,
							hoverFill: controlHoverFill,
							symbolSize: 12.5,
							symbolWeight: .medium,
							buttonSize: 24,
							cornerRadius: 6
						) {
							model.miniPlayerPerform(.togglePictureInPicture, forItemID: item.itemID)
						}

						MiniPlayerControlButton(
							symbol: "xmark",
							label: "Close Mini Player",
							tooltip: "Close Mini Player",
							restingColor: iconRestingColor,
							hoverColor: iconHoverColor,
							hoverFill: controlHoverFill,
							symbolSize: 11.5,
							symbolWeight: .medium,
							buttonSize: 24,
							cornerRadius: 6
						) {
							model.miniPlayerCloseTab(item.itemID)
						}
					}
				}
				.padding(.leading, 12)
				.padding(.trailing, 6)
				.frame(height: Self.headerHeight)
				.transition(
					reduceMotion
						? .identity
						: .opacity.combined(with: .move(edge: .bottom))
				)
			}

			HStack(spacing: 0) {
				MiniPlayerFaviconButton(
					favicon: item.favicon,
					title: item.displayTitle,
					tint: iconRestingColor,
					hoverFill: controlHoverFill
				) {
					model.miniPlayerActivateTab(item.itemID)
				}

				Spacer(minLength: 4)

				HStack(spacing: 16) {
					MiniPlayerControlButton(
						symbol: "backward.end.fill",
						label: "Previous Track",
						tooltip: "Previous Track",
						restingColor: iconRestingColor,
						hoverColor: iconHoverColor,
						hoverFill: controlHoverFill,
						symbolSize: 12.5,
						symbolWeight: .semibold,
						buttonSize: 28,
						cornerRadius: 6
					) {
						model.miniPlayerPerform(.previousTrack, forItemID: item.itemID)
					}

					MiniPlayerControlButton(
						symbol: item.isPlaying ? "pause.fill" : "play.fill",
						label: item.isPlaying ? "Pause" : "Play",
						tooltip: item.isPlaying ? "Pause" : "Play",
						restingColor: iconRestingColor,
						hoverColor: iconHoverColor,
						hoverFill: controlHoverFill,
						symbolSize: 13.5,
						symbolWeight: .semibold,
						buttonSize: 28,
						cornerRadius: 6
					) {
						model.miniPlayerPerform(.togglePlayPause, forItemID: item.itemID)
					}

					MiniPlayerControlButton(
						symbol: "forward.end.fill",
						label: "Next Track",
						tooltip: "Next Track",
						restingColor: iconRestingColor,
						hoverColor: iconHoverColor,
						hoverFill: controlHoverFill,
						symbolSize: 12.5,
						symbolWeight: .semibold,
						buttonSize: 28,
						cornerRadius: 6
					) {
						model.miniPlayerPerform(.nextTrack, forItemID: item.itemID)
					}
				}

				Spacer(minLength: 4)

				MiniPlayerControlButton(
					symbol: item.isMuted ? "speaker.slash.fill" : "speaker.wave.3.fill",
					label: item.isMuted ? "Unmute" : "Mute",
					tooltip: item.isMuted ? "Unmute" : "Mute",
					restingColor: iconRestingColor,
					hoverColor: iconHoverColor,
					hoverFill: controlHoverFill,
					symbolSize: 13,
					symbolWeight: .medium,
					buttonSize: 28,
					cornerRadius: 6
				) {
					model.miniPlayerToggleMute(item.itemID)
				}
			}
			.padding(.horizontal, 8)
			.frame(height: Self.restingHeight)
		}
		.frame(maxWidth: .infinity)
		.clipShape(cardShape)
		.background(
			cardShape
				.fill(cardFill)
				.shadow(color: cardShadow, radius: colors.isDark ? 8 : 6, x: 0, y: 2)
		)
		.overlay(
			cardShape
				.strokeBorder(cardBorder, lineWidth: 0.75)
				.allowsHitTesting(false)
		)
		.contentShape(cardShape)
		.onReceive(NotificationCenter.default.publisher(for: SidebarMiniPlayerTracker.stateDidChangeNotification)) { _ in
			model.objectWillChange.send()
		}
		.onHover { hovering in
			if reduceMotion {
				isCardHovered = hovering
			} else {
				withAnimation(Self.expandAnimation()) {
					isCardHovered = hovering
				}
			}
		}
		.animation(reduceMotion ? nil : Self.expandAnimation(), value: isExpanded)
		.padding(.horizontal, Self.horizontalPadding)
	}
}

private struct MiniPlayerFaviconButton: View {
	let favicon: NSImage?
	let title: String
	let tint: NSColor
	let hoverFill: NSColor
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		let pillShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
		Button(action: action) {
			SidebarFavicon(image: favicon, fallback: SidebarFavicon.restingFallbackSymbol, tint: tint)
				.frame(width: 28, height: 28)
				.contentShape(pillShape)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.background(
			pillShape
				.fill(hovered ? Color(nsColor: hoverFill) : .clear)
		)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(ArcTooltipContent(title: "Back to Tab"), isHovered: hovered, placement: .above)
		.accessibilityLabel(Text("Switch to \(title)"))
	}
}

private struct MiniPlayerControlButton: View {
	let symbol: String
	let label: String
	var tooltip: String? = nil
	let restingColor: NSColor
	let hoverColor: NSColor
	let hoverFill: NSColor
	let symbolSize: CGFloat
	let symbolWeight: Font.Weight
	let buttonSize: CGFloat
	let cornerRadius: CGFloat
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		let pillShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: symbolWeight))
				.foregroundColor(Color(nsColor: hovered ? hoverColor : restingColor))
				.frame(width: buttonSize, height: buttonSize)
				.contentShape(pillShape)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.background(
			pillShape
				.fill(hovered ? Color(nsColor: hoverFill) : .clear)
		)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.arcPillTooltip(tooltip.map { ArcTooltipContent(title: $0) }, isHovered: hovered && tooltip != nil, placement: .above)
		.accessibilityLabel(Text(label))
	}
}
