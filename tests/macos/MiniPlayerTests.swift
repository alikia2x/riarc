import AppKit
import Foundation

private enum MiniPlayerMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 900
	static var mutedHandles: Set<ri_handle> = []
	static var muteCalls: [(ri_handle, Bool)] = []
	static var evaluatedScripts: [(ri_handle, UInt64, String)] = []
	static var closedHandles: [ri_handle] = []
	static var exitedPiPHandles: [ri_handle] = []
	static var autoScriptResponse: ((ri_handle, UInt64, String) -> String?)?

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 900
		mutedHandles.removeAll()
		muteCalls.removeAll()
		evaluatedScripts.removeAll()
		closedHandles.removeAll()
		exitedPiPHandles.removeAll()
		autoScriptResponse = nil
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitAudioStateChanged(profile: ri_handle, tab: ri_handle, audible: Bool) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_AUDIO_STATE_CHANGED
		event.profile = profile
		event.tab = tab
		event.boolean_flag = audible ? 1 : 0
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitPiPStateChanged(profile: ri_handle, tab: ri_handle, isPiP: Bool) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PIP_STATE_CHANGED
		event.profile = profile
		event.tab = tab
		event.boolean_flag = isPiP ? 1 : 0
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitNavigationCommitted(profile: ri_handle, tab: ri_handle, url: String) {
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAVIGATION_COMMITTED
			event.profile = profile
			event.tab = tab
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitScriptResult(profile: ri_handle, tab: ri_handle, requestID: UInt64, payload: String) {
		payload.withCString { cPayload in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_SCRIPT_RESULT
			event.profile = profile
			event.tab = tab
			event.request_id = requestID
			event.code = Int32(RI_OK.rawValue)
			event.text = cPayload
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitRendererTerminated(profile: ri_handle, tab: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_RENDERER_TERMINATED
		event.profile = profile
		event.tab = tab
		event.code = Int32(RI_RENDERER_EXIT_CRASHED.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2

		api.set_event_callback = { cb, ctx in
			MiniPlayerMockSDK.callback = cb
			MiniPlayerMockSDK.context = ctx
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			let handle = MiniPlayerMockSDK.nextHandle
			MiniPlayerMockSDK.nextHandle += 1
			outProfile?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			let handle = MiniPlayerMockSDK.nextHandle
			MiniPlayerMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.favicon_open = { _, _, _, outSession in
			let handle = MiniPlayerMockSDK.nextHandle
			MiniPlayerMockSDK.nextHandle += 1
			outSession?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { _, _, _ in RI_OK }
		api.tab_create = { _, _, outTab in
			let handle = MiniPlayerMockSDK.nextHandle
			MiniPlayerMockSDK.nextHandle += 1
			outTab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			MiniPlayerMockSDK.closedHandles.append(handle)
			MiniPlayerMockSDK.mutedHandles.remove(handle)
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_is_muted = { handle, outMuted in
			outMuted?.pointee = MiniPlayerMockSDK.mutedHandles.contains(handle) ? 1 : 0
			return RI_OK
		}
		api.tab_set_muted = { handle, muted in
			let isMuted = (muted != 0)
			if isMuted {
				MiniPlayerMockSDK.mutedHandles.insert(handle)
			} else {
				MiniPlayerMockSDK.mutedHandles.remove(handle)
			}
			MiniPlayerMockSDK.muteCalls.append((handle, isMuted))
			return RI_OK
		}
		api.tab_evaluate_javascript = { handle, requestID, scriptPtr in
			let script = scriptPtr.map { String(cString: $0) } ?? ""
			MiniPlayerMockSDK.evaluatedScripts.append((handle, requestID, script))
			if let payload = MiniPlayerMockSDK.autoScriptResponse?(handle, requestID, script) {
				MiniPlayerMockSDK.emitScriptResult(profile: 0, tab: handle, requestID: requestID, payload: payload)
			}
			return RI_OK
		}
		api.tab_exit_picture_in_picture = { handle in
			MiniPlayerMockSDK.exitedPiPHandles.append(handle)
			return RI_OK
		}
		return api
	}
}

enum MiniPlayerTests {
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
		return (BrowserPreferences(userDefaults: defaults), suiteName)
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
		body: (BrowserSessionCoordinator) throws -> Void
	) {
		MiniPlayerMockSDK.reset()
		let (preferences, suiteName) = makeIsolatedPreferences()
		defer { cleanupPreferences(suiteName: suiteName) }
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		do {
			let store = try WorkspaceStore.inMemory()
			try store.bootstrapIfNeeded()
			try seed(store)
			var api = MiniPlayerMockSDK.makeAPI()
			try withUnsafePointer(to: &api) { ptr in
				let coordinator = BrowserSessionCoordinator(
					api: ptr,
					store: store,
					showWindow: false,
					preferences: preferences,
					clipboard: clipboard
				)
				defer { coordinator.stop() }
				try body(coordinator)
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
		}) { coordinator in
			let profileHandle = coordinator.profileHandle(for: profileA.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: profileHandle)
			let musicHandle = coordinator.liveHandle(for: musicTab.id)!

			precondition(coordinator.miniPlayerItem == nil, "Mini Player must stay hidden when no tab is audible")

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: musicHandle, audible: true)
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
		}) { coordinator in
			let handleA = coordinator.profileHandle(for: profileA.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: handleA)
			let tabAHandle = coordinator.liveHandle(for: tabA.id)!

			MiniPlayerMockSDK.emitAudioStateChanged(profile: handleA, tab: tabAHandle, audible: true)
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
		}) { coordinator in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: profileHandle)
			let mediaHandle = coordinator.liveHandle(for: mediaTab.id)!

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: true)
			coordinator.activateItem(readingTab.id)
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			// Pause via Mini Player: evaluates isolated-world JS and stays visible even after Chromium reports audible=false.
			MiniPlayerMockSDK.autoScriptResponse = { _, _, _ in #"{"ok":true,"state":"paused"}"# }
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: mediaTab.id)
			precondition(MiniPlayerMockSDK.evaluatedScripts.count == 1)
			precondition(MiniPlayerMockSDK.evaluatedScripts[0].0 == mediaHandle)
			precondition(MiniPlayerMockSDK.evaluatedScripts[0].2.contains("pause()"))
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id)
			precondition(coordinator.miniPlayerItem?.isPlaying == false, "Mini Player must switch to paused state after Pause click")

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: false)
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id, "Mini Player must remain visible when paused by the user so playback can be resumed")
			precondition(coordinator.miniPlayerItem?.isPlaying == false)

			// Previous and Next track controls evaluate against the live media handle without dropping the retained Mini Player.
			MiniPlayerMockSDK.autoScriptResponse = nil
			coordinator.layout.sidebar.model.miniPlayerPerform(.previousTrack, forItemID: mediaTab.id)
			coordinator.layout.sidebar.model.miniPlayerPerform(.nextTrack, forItemID: mediaTab.id)
			precondition(MiniPlayerMockSDK.evaluatedScripts.count == 3)
			precondition(MiniPlayerMockSDK.evaluatedScripts[1].0 == mediaHandle)
			precondition(MiniPlayerMockSDK.evaluatedScripts[1].2.contains("Previous"))
			precondition(MiniPlayerMockSDK.evaluatedScripts[2].0 == mediaHandle)
			precondition(MiniPlayerMockSDK.evaluatedScripts[2].2.contains("Next"))
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id)

			// Resume via Mini Player: evaluates play JS and flips back to playing.
			MiniPlayerMockSDK.autoScriptResponse = { _, _, _ in #"{"ok":true,"state":"playing"}"# }
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: mediaTab.id)
			precondition(MiniPlayerMockSDK.evaluatedScripts.count == 4)
			precondition(MiniPlayerMockSDK.evaluatedScripts[3].2.contains("play()"))
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: true)
			precondition(coordinator.miniPlayerItem?.isPlaying == true)

			// Natural audio stop (not paused by user) hides Mini Player cleanly.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: false)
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
		}) { coordinator in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: profileHandle)
			let mediaHandle = coordinator.liveHandle(for: mediaTab.id)!

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: true)
			coordinator.activateItem(readingTab.id)
			precondition(coordinator.miniPlayerItem?.isMuted == false)

			// Mute via Mini Player uses toggleMuteItem and keeps the card visible even if audible drops to false while muted.
			coordinator.layout.sidebar.model.miniPlayerToggleMute(mediaTab.id)
			precondition(MiniPlayerMockSDK.muteCalls.last?.0 == mediaHandle && MiniPlayerMockSDK.muteCalls.last?.1 == true)
			precondition(coordinator.miniPlayerItem?.isMuted == true)

			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: false)
			precondition(coordinator.miniPlayerItem?.itemID == mediaTab.id, "Mini Player must stay visible while muted so the user can unmute")
			precondition(coordinator.miniPlayerItem?.isMuted == true)

			// Unmute via Mini Player restores unmuted state via toggleMuteItem.
			coordinator.layout.sidebar.model.miniPlayerToggleMute(mediaTab.id)
			precondition(MiniPlayerMockSDK.muteCalls.last?.0 == mediaHandle && MiniPlayerMockSDK.muteCalls.last?.1 == false)
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: mediaHandle, audible: true)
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
		}) { coordinator in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: profileHandle)

			// Instantiate all three tabs.
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(silentTab.id)
			coordinator.activateItem(tabA.id)

			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!

			// Tab A becomes audible while active: excluded until switching away.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: handleA, audible: true)
			precondition(coordinator.miniPlayerItem == nil, "Active audible Tab A must stay hidden while focused")

			// Switch to silent tab: Mini Player reveals Tab A.
			coordinator.activateItem(silentTab.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)

			// Tab B starts playing in background: Mini Player tracks the most recently audible tab (Tab B).
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: handleB, audible: true)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Mini Player must prefer the most recently audible background tab")

			// Switching to active audible Tab A hides Tab A and shows background audible Tab B while bumping Tab A's recency.
			coordinator.activateItem(tabA.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Focusing audible Tab A must exclude Tab A and show background audible Tab B")

			// Switching back to silent tab reveals Tab A (most recently active audible tab).
			coordinator.activateItem(silentTab.id)
			precondition(coordinator.miniPlayerItem?.itemID == tabA.id)

			// Tab A stops playing: Mini Player falls back cleanly to still-audible Tab B.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: handleA, audible: false)
			precondition(coordinator.miniPlayerItem?.itemID == tabB.id, "Mini Player must fall back to remaining audible tab")

			// Tab B stops playing: Mini Player disappears cleanly.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: handleB, audible: false)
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
		}) { coordinator in
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MiniPlayerMockSDK.emitProfileReady(profile: profileHandle)
			coordinator.activateItem(pinnedMedia.id)
			coordinator.activateItem(todayMedia.id)
			coordinator.activateItem(readingTab.id)

			let todayHandle = coordinator.liveHandle(for: todayMedia.id)!
			let pinnedHandle = coordinator.liveHandle(for: pinnedMedia.id)!

			// 1. Entering Picture-in-Picture yields the Mini Player cleanly; exiting PiP restores it while audible.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: todayHandle, audible: true)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePictureInPicture, forItemID: todayMedia.id)
			precondition(MiniPlayerMockSDK.evaluatedScripts.last?.2.contains("requestPictureInPicture") == true)
			MiniPlayerMockSDK.emitPiPStateChanged(profile: profileHandle, tab: todayHandle, isPiP: true)
			precondition(coordinator.miniPlayerItem == nil, "Mini Player must hide while the playing tab is in Picture-in-Picture")
			MiniPlayerMockSDK.emitPiPStateChanged(profile: profileHandle, tab: todayHandle, isPiP: false)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)

			// 2. Navigating a paused tab to a new URL clears the stale retained Mini Player.
			coordinator.layout.sidebar.model.miniPlayerPerform(.togglePlayPause, forItemID: todayMedia.id)
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: todayHandle, audible: false)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			MiniPlayerMockSDK.emitNavigationCommitted(profile: profileHandle, tab: todayHandle, url: "https://news.example/home")
			precondition(coordinator.miniPlayerItem == nil, "Navigating a paused tab away from its media URL must dismiss the Mini Player")

			// 3. "Close Mini Player" on a Today media tab pauses/mutes and dismisses Mini Player without closing the tab.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: todayHandle, audible: true)
			precondition(coordinator.miniPlayerItem?.itemID == todayMedia.id)
			let scriptCountBeforeClose = MiniPlayerMockSDK.evaluatedScripts.count
			coordinator.layout.sidebar.model.miniPlayerCloseTab(todayMedia.id)
			precondition(coordinator.miniPlayerItem == nil, "Close Mini Player must immediately dismiss the Mini Player")
			precondition(!MiniPlayerMockSDK.closedHandles.contains(todayHandle), "Close Mini Player must not close the underlying tab")
			precondition(coordinator.state.item(for: todayMedia.id) != nil && coordinator.liveHandle(for: todayMedia.id) == todayHandle,
			             "Close Mini Player must preserve the Today tab and its live WebContents")
			precondition(MiniPlayerMockSDK.evaluatedScripts.count == scriptCountBeforeClose + 1 &&
			             MiniPlayerMockSDK.evaluatedScripts.last?.2.contains("pause()") == true,
			             "Close Mini Player must pause media playback")
			precondition(MiniPlayerMockSDK.muteCalls.last?.0 == todayHandle && MiniPlayerMockSDK.muteCalls.last?.1 == true,
			             "Close Mini Player must mute the tab")
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: todayHandle, audible: false)

			// 4. "Close Mini Player" on a Pinned media tab pauses/mutes and dismisses Mini Player while keeping it live.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: pinnedHandle, audible: true)
			precondition(coordinator.miniPlayerItem?.itemID == pinnedMedia.id)
			coordinator.layout.sidebar.model.miniPlayerCloseTab(pinnedMedia.id)
			precondition(coordinator.miniPlayerItem == nil)
			precondition(coordinator.state.item(for: pinnedMedia.id) != nil, "Close Mini Player must keep the pinned sidebar entry")
			precondition(coordinator.liveHandle(for: pinnedMedia.id) == pinnedHandle, "Close Mini Player must not unload the live WebContents")
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: pinnedHandle, audible: false)

			// 5. Renderer termination clears Mini Player cleanly.
			MiniPlayerMockSDK.emitAudioStateChanged(profile: profileHandle, tab: pinnedHandle, audible: true)
			precondition(coordinator.miniPlayerItem?.itemID == pinnedMedia.id)
			MiniPlayerMockSDK.emitRendererTerminated(profile: profileHandle, tab: pinnedHandle)
			precondition(coordinator.miniPlayerItem == nil, "Renderer crash must immediately clear the Mini Player")
		}
	}
}
