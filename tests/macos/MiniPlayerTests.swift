import AppKit
import Foundation

enum MiniPlayerTests {
	private final class SessionHarness {
		let host: TestSDKHost
		var evaluatedScripts: [TestSDKHost.EvaluateJavaScriptCall] = []
		var autoScriptResponse: ((ri_handle, UInt64, String) -> String?)?

		init() {
			let capabilities = TestSDKHost.defaultCapabilities
				| EngineCapabilities.audioMonitor
				| EngineCapabilities.muting
				| EngineCapabilities.javaScript
				| EngineCapabilities.pictureInPicture
			self.host = TestSDKHost(capabilities: capabilities, initialHandle: 900)
			self.host.onTabEvaluateJavaScript = { [weak self] call in
				guard let self else { return RI_NOT_READY }
				self.evaluatedScripts.append(call)
				if let payload = self.autoScriptResponse?(call.tab, call.requestID, call.script) {
					self.host.emit(
						RI_SCRIPT_RESULT,
						profile: 0,
						tab: call.tab,
						code: Int32(RI_OK.rawValue),
						requestID: call.requestID,
						text: payload
					)
				}
				return RI_OK
			}
		}
	}

	static func runAll() {
		testCrossSpaceVisibilityAndJumpToTab()
		testProfileIsolation()
		testPlaybackControlPauseResumeAndTrackActions()
		testMuteToggleAndMutedRetention()
		testMultipleAudibleTabsPriorityAndFallback()
		testDisappearanceOnCloseNavigationSleepPiPAndCrash()
	}

	private static func makeIsolatedPreferences() -> (preferences: BrowserPreferences, suiteName: String) {
		let suiteName = "riarc.test.miniplayer.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		let preferences = BrowserPreferences(userDefaults: defaults)
		// Disable auto-PiP on tab switch so Mini Player control script assertions measure only Mini Player actions.
		preferences.autoPiPOnLeaveVideoTab = false
		return (preferences, suiteName)
	}

	private static func cleanupPreferences(suiteName: String) {
		UserDefaults.standard.removePersistentDomain(forName: suiteName)
	}

	private static func makeTabItem(
		profileID: UUID,
		spaceID: UUID?,
		section: SidebarSection,
		title: String,
		url: String,
		sortOrder: Int = 0
	) -> SidebarItemRecord {
		SidebarItemRecord(
			profileID: profileID,
			spaceID: spaceID,
			section: section,
			kind: .tab,
			title: title,
			anchorURL: section == .pinned || section == .favorite ? url : nil,
			currentURL: url,
			sortOrder: sortOrder
		)
	}

	private static func withSession(
		seed: (WorkspaceStore) throws -> Void,
		body: (BrowserSessionCoordinator, SessionHarness) throws -> Void
	) {
		let harness = SessionHarness()
		let (preferences, suiteName) = makeIsolatedPreferences()
		defer { cleanupPreferences(suiteName: suiteName) }
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		do {
			let store = try WorkspaceStore.inMemory()
			try store.bootstrapIfNeeded()
			try seed(store)
			try harness.host.withAPI { ptr in
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: false,
					preferences: preferences,
					clipboard: clipboard
				)
				defer { coordinator.stop() }
				try body(coordinator, harness)
			}
		} catch {
			preconditionFailure("MiniPlayerTests harness failed: \(error)")
		}
	}

	// MARK: - 1. Cross-Space Visibility & Jump-to-Tab

	static func testCrossSpaceVisibilityAndJumpToTab() {
		var profileA: ProfileRecord!
		var space1: SpaceRecord!
		var space2: SpaceRecord!
		var musicTab: SidebarItemRecord!
		var docsTab: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profileA = initial.profiles[0]
			space1 = initial.spaces[0]
			space2 = SpaceRecord(profileID: profileA.id, name: "Work", iconName: "briefcase", sortOrder: 1)
			try store.createSpace(space2)
			musicTab = makeTabItem(
				profileID: profileA.id,
				spaceID: space1.id,
				section: .today,
				title: "Synthwave Radio",
				url: "https://music.example/live"
			)
			try store.insertItem(musicTab)
			docsTab = makeTabItem(
				profileID: profileA.id,
				spaceID: space2.id,
				section: .today,
				title: "Architecture Notes",
				url: "https://docs.example/spec"
			)
			try store.insertItem(docsTab)
			try store.setActiveItem(spaceID: space1.id, itemID: musicTab.id)
			try store.setActiveItem(spaceID: space2.id, itemID: docsTab.id)
			try store.setActiveSpace(id: space1.id)
		}) { coordinator, harness in
			let profileHandle = coordinator.profileHandle(for: profileA.id)!
			harness.host.emitProfileReady(profileHandle)
			let musicHandle = coordinator.liveHandle(for: musicTab.id)!

			precondition(coordinator.miniPlayerItem == nil, "Mini Player must stay hidden when no tab is audible")

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: musicHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem == nil, "Mini Player must stay hidden while the audible tab itself is focused")

			// Switch to Space 2 (same profile): Mini Player appears for Space 1's playing tab.
			coordinator.sidebarSelectSpace(space2.id)
			precondition(coordinator.activeSpace?.id == space2.id)
			precondition(coordinator.miniPlayerItem?.itemID == musicTab.id, "Mini Player must appear when leaving an audible tab across Spaces in the same profile")
			precondition(coordinator.miniPlayerItem?.isPlaying == true)
			precondition(coordinator.layout.sidebar.model.miniPlayerItem?.itemID == musicTab.id)
			precondition(coordinator.miniPlayerItem?.spaceID == space1.id)

			// Clicking the Mini Player favicon/bar jumps straight back to the playing tab in Space 1 and hides the Mini Player.
			coordinator.layout.sidebar.model.miniPlayerActivateTab(musicTab.id)
			precondition(coordinator.activeSpace?.id == space1.id, "Activating Mini Player tab must switch to the tab's Space")
			precondition(coordinator.activeItem?.id == musicTab.id, "Activating Mini Player tab must focus the playing tab")
			precondition(coordinator.miniPlayerItem == nil, "Focusing the playing tab must hide the Mini Player")
		}
	}

	// MARK: - 2. Profile Isolation

	static func testProfileIsolation() {
		var profileA: ProfileRecord!
		var profileB: ProfileRecord!
		var spaceA: SpaceRecord!
		var spaceB: SpaceRecord!
		var tabA: SidebarItemRecord!
		var silentTabA: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profileA = initial.profiles[0]
			spaceA = initial.spaces[0]
			profileB = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 1)
			try store.createProfile(profileB)
			spaceB = SpaceRecord(profileID: profileB.id, name: "Home", iconName: "house", sortOrder: 1)
			try store.createSpace(spaceB)
			tabA = makeTabItem(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .today,
				title: "Podcast Episode 42",
				url: "https://audio.example/ep42",
				sortOrder: 0
			)
			try store.insertItem(tabA)
			silentTabA = makeTabItem(
				profileID: profileA.id,
				spaceID: spaceA.id,
				section: .today,
				title: "Reading",
				url: "https://docs.example/read",
				sortOrder: 1
			)
			try store.insertItem(silentTabA)
			try store.setActiveItem(spaceID: spaceA.id, itemID: tabA.id)
			try store.setActiveSpace(id: spaceA.id)
		}) { coordinator, harness in
			let handleA = coordinator.profileHandle(for: profileA.id)!
			harness.host.emitProfileReady(handleA)
			let tabAHandle = coordinator.liveHandle(for: tabA.id)!

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: handleA, tab: tabAHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem == nil, "Active audible tab must stay hidden while focused")
			coordinator.activateItem(silentTabA.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)

			// Switching to a Space in Profile B must hide Profile A's Mini Player.
			coordinator.sidebarSelectSpace(spaceB.id)
			precondition(coordinator.activeProfile?.id == profileB.id)
			precondition(coordinator.miniPlayerItem == nil, "Mini Player must not leak audible tabs across different profiles")

			// Switching back to Profile A restores the Mini Player for the still-audible tab.
			coordinator.sidebarSelectSpace(spaceA.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)
		}
	}

	// MARK: - 3. Real Playback Control & Pause/Resume Retention

	static func testPlaybackControlPauseResumeAndTrackActions() {
		var profile: ProfileRecord!
		var space: SpaceRecord!
		var mediaTab: SidebarItemRecord!
		var readingTab: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profile = initial.profiles[0]
			space = initial.spaces[0]
			mediaTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				title: "Concert Stream",
				url: "https://video.example/watch/99"
			)
			try store.insertItem(mediaTab)
			readingTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Notes",
				url: "https://docs.example/notes"
			)
			try store.insertItem(readingTab)
			try store.setActiveItem(spaceID: space.id, itemID: mediaTab.id)
		}) { coordinator, harness in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			harness.host.emitProfileReady(profileHandle)
			let mediaHandle = coordinator.liveHandle(for: mediaTab.id)!

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: true)
			coordinator.activateItem(readingTab.id)
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			// Pause via Mini Player: evaluates isolated-world JS and stays visible even after Chromium reports audible=false.
			harness.autoScriptResponse = { _, _, _ in #"{"ok":true,"state":"paused"}"# }
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: mediaTab.id)
			precondition(harness.evaluatedScripts.count == 1)
			precondition(harness.evaluatedScripts[0].tab == mediaHandle)
			precondition(harness.evaluatedScripts[0].script.contains("pause()"))
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id)
			precondition(coordinator.miniPlayerItem?.isPlaying == false, "Mini Player must switch to paused state after Pause click")

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: false)
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id, "Mini Player must remain visible when paused by the user so playback can be resumed")
			precondition(coordinator.miniPlayerItem?.isPlaying == false)

			// Previous and Next track controls evaluate against the live media handle without dropping the retained Mini Player.
			harness.autoScriptResponse = nil
			coordinator.layout.sidebar.model.miniPlayerPerform(.previousTrack, forItemID: mediaTab.id)
			coordinator.layout.sidebar.model.miniPlayerPerform(.nextTrack, forItemID: mediaTab.id)
			precondition(harness.evaluatedScripts.count == 3)
			precondition(harness.evaluatedScripts[1].tab == mediaHandle)
			precondition(harness.evaluatedScripts[1].script.contains("Previous"))
			precondition(harness.evaluatedScripts[2].tab == mediaHandle)
			precondition(harness.evaluatedScripts[2].script.contains("Next"))
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id)

			// Resume via Mini Player: evaluates play JS and flips back to playing.
			harness.autoScriptResponse = { _, _, _ in #"{"ok":true,"state":"playing"}"# }
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: mediaTab.id)
			precondition(harness.evaluatedScripts.count == 4)
			precondition(harness.evaluatedScripts[3].script.contains("play()"))
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			// Natural audio stop (not paused by user) hides Mini Player cleanly.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: false)
			precondition(coordinator.miniPlayerItem == nil, "Mini Player must disappear when audio stops naturally")
		}
	}

	// MARK: - 4. Mute Toggle & Muted Retention

	static func testMuteToggleAndMutedRetention() {
		var profile: ProfileRecord!
		var space: SpaceRecord!
		var mediaTab: SidebarItemRecord!
		var readingTab: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profile = initial.profiles[0]
			space = initial.spaces[0]
			mediaTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Ambient Radio",
				url: "https://radio.example/stream",
				sortOrder: 0
			)
			try store.insertItem(mediaTab)
			readingTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Notes",
				url: "https://docs.example/notes",
				sortOrder: 1
			)
			try store.insertItem(readingTab)
			try store.setActiveItem(spaceID: space.id, itemID: mediaTab.id)
		}) { coordinator, harness in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			harness.host.emitProfileReady(profileHandle)
			let mediaHandle = coordinator.liveHandle(for: mediaTab.id)!

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: true)
			coordinator.activateItem(readingTab.id)
			precondition(coordinator.miniPlayerItem?.isMuted == false)

			// Mute via Mini Player uses toggleMuteItem and keeps the card visible even if audible drops to false while muted.
			coordinator.layout.sidebar.model.miniPlayerToggleMute(mediaTab.id)
			precondition(harness.host.mutedTabs.contains(mediaHandle))
			precondition(coordinator.miniPlayerItem?.isMuted == true)

			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: false)
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id, "Mini Player must stay visible while muted so the user can unmute")
			precondition(coordinator.miniPlayerItem?.isMuted == true)

			// Unmute via Mini Player restores unmuted state via toggleMuteItem.
			coordinator.layout.sidebar.model.miniPlayerToggleMute(mediaTab.id)
			precondition(!harness.host.mutedTabs.contains(mediaHandle))
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: mediaHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id)
			precondition(coordinator.miniPlayerItem?.isMuted == false)
		}
	}

	// MARK: - 5. Multiple Audible Tabs Priority & Fallback

	static func testMultipleAudibleTabsPriorityAndFallback() {
		var profile: ProfileRecord!
		var space: SpaceRecord!
		var tabA: SidebarItemRecord!
		var tabB: SidebarItemRecord!
		var silentTab: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profile = initial.profiles[0]
			space = initial.spaces[0]
			tabA = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Track A",
				url: "https://media.example/a",
				sortOrder: 0
			)
			try store.insertItem(tabA)
			tabB = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Track B",
				url: "https://media.example/b",
				sortOrder: 1
			)
			try store.insertItem(tabB)
			silentTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Reading",
				url: "https://docs.example/read",
				sortOrder: 2
			)
			try store.insertItem(silentTab)
			try store.setActiveItem(spaceID: space.id, itemID: tabA.id)
		}) { coordinator, harness in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			harness.host.emitProfileReady(profileHandle)

			// Instantiate all three tabs.
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(silentTab.id)
			coordinator.activateItem(tabA.id)

			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!

			// Tab A becomes audible while active: excluded until switching away.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleA, booleanFlag: true)
			precondition(coordinator.miniPlayerItem == nil, "Active audible Tab A must stay hidden while focused")

			// Switch to silent tab: Mini Player reveals Tab A.
			coordinator.activateItem(silentTab.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)

			// Tab B starts playing in background: Mini Player tracks the most recently audible tab (Tab B).
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleB, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Mini Player must prefer the most recently audible background tab")

			// Switching to active audible Tab A hides Tab A and shows background audible Tab B while bumping Tab A's recency.
			coordinator.activateItem(tabA.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Focusing audible Tab A must exclude Tab A and show background audible Tab B")

			// Switching back to silent tab reveals Tab A (most recently active audible tab).
			coordinator.activateItem(silentTab.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)

			// Tab A stops playing: Mini Player falls back cleanly to still-audible Tab B.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleA, booleanFlag: false)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Mini Player must fall back to remaining audible tab")

			// Tab B stops playing: Mini Player disappears cleanly.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: handleB, booleanFlag: false)
			precondition(coordinator.miniPlayerItem == nil)
		}
	}

	// MARK: - 6. Clean Disappearance on Close, Navigation, PiP, and Crash

	static func testDisappearanceOnCloseNavigationSleepPiPAndCrash() {
		var profile: ProfileRecord!
		var space: SpaceRecord!
		var todayMedia: SidebarItemRecord!
		var pinnedMedia: SidebarItemRecord!
		var readingTab: SidebarItemRecord!

		withSession(seed: { store in
			let initial = try store.loadSnapshot()
			profile = initial.profiles[0]
			space = initial.spaces[0]
			todayMedia = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Today Video",
				url: "https://video.example/1",
				sortOrder: 0
			)
			try store.insertItem(todayMedia)
			readingTab = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				title: "Notes",
				url: "https://docs.example/notes",
				sortOrder: 1
			)
			try store.insertItem(readingTab)
			pinnedMedia = makeTabItem(
				profileID: profile.id,
				spaceID: space.id,
				section: .pinned,
				title: "Pinned Music",
				url: "https://music.example/player",
				sortOrder: 0
			)
			try store.insertItem(pinnedMedia)
			try store.setActiveItem(spaceID: space.id, itemID: todayMedia.id)
		}) { coordinator, harness in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			harness.host.emitProfileReady(profileHandle)
			coordinator.activateItem(pinnedMedia.id)
			coordinator.activateItem(todayMedia.id)
			coordinator.activateItem(readingTab.id)

			let todayHandle = coordinator.liveHandle(for: todayMedia.id)!
			let pinnedHandle = coordinator.liveHandle(for: pinnedMedia.id)!

			// 1. Entering Picture-in-Picture yields the Mini Player cleanly; exiting PiP restores it while audible.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePictureInPicture, forItemID: todayMedia.id)
			precondition(harness.evaluatedScripts.last?.script.contains("requestPictureInPicture") == true)
			harness.host.emit(RI_PIP_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem == nil, "Mini Player must hide while the playing tab is in Picture-in-Picture")
			harness.host.emit(RI_PIP_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: false)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)

			// 2. Navigating a paused tab to a new URL clears the stale retained Mini Player.
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: todayMedia.id)
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: false)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			harness.host.emitNavigationCommitted(profile: profileHandle, tab: todayHandle, url: "https://news.example/home")
			precondition(coordinator.miniPlayerItem == nil, "Navigating a paused tab away from its media URL must dismiss the Mini Player")

			// 3. "Close Mini Player" on a Today media tab pauses/mutes and dismisses Mini Player without closing the tab.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			let scriptCountBeforeClose = harness.evaluatedScripts.count
			coordinator.layout.sidebar.model.miniPlayerCloseTab(todayMedia.id)
			precondition(coordinator.miniPlayerItem == nil, "Close Mini Player must immediately dismiss the Mini Player")
			precondition(!harness.host.closedTabs.contains(todayHandle), "Close Mini Player must not close the underlying tab")
			precondition(coordinator.state.item(for: todayMedia.id) != nil && coordinator.liveHandle(for: todayMedia.id) == todayHandle,
			             "Close Mini Player must preserve the Today tab and its live WebContents")
			precondition(harness.evaluatedScripts.count == scriptCountBeforeClose + 1 &&
			             harness.evaluatedScripts.last?.script.contains("pause()") == true,
			             "Close Mini Player must pause media playback")
			precondition(harness.host.mutedTabs.contains(todayHandle),
			             "Close Mini Player must mute the tab")
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: todayHandle, booleanFlag: false)

			// 4. "Close Mini Player" on a Pinned media tab pauses/mutes and dismisses Mini Player while keeping it live.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: pinnedHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == pinnedMedia.id)
			coordinator.layout.sidebar.model.miniPlayerCloseTab(pinnedMedia.id)
			precondition(coordinator.miniPlayerItem == nil)
			precondition(coordinator.state.item(for: pinnedMedia.id) != nil, "Close Mini Player must keep the pinned sidebar entry")
			precondition(coordinator.liveHandle(for: pinnedMedia.id) == pinnedHandle, "Close Mini Player must not unload the live WebContents")
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: pinnedHandle, booleanFlag: false)

			// 5. Renderer termination clears Mini Player cleanly.
			harness.host.emit(RI_AUDIO_STATE_CHANGED, profile: profileHandle, tab: pinnedHandle, booleanFlag: true)
			precondition(coordinator.miniPlayerItem?.itemID == pinnedMedia.id)
			harness.host.emit(
				RI_RENDERER_TERMINATED,
				profile: profileHandle,
				tab: pinnedHandle,
				code: Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
			)
			precondition(coordinator.miniPlayerItem == nil, "Renderer crash must immediately clear the Mini Player")
		}
	}
}
