import AppKit
import Foundation

private final class InlineSwipeTestCommandDelegate: CommandBarDelegate {
	var changedQueries: [String] = []
	var submitted: [(text: String, newTab: Bool)] = []
	var dismissCount = 0

	func commandBarChanged(_ text: String, cursorUTF8: Int) {
		changedQueries.append(text)
	}

	func commandBarSubmit(_ text: String, newTab: Bool) {
		submitted.append((text, newTab))
	}

	func commandBarDismiss() {
		dismissCount += 1
	}
}

private final class InlineSwipeTestSidebarDelegate: SidebarActionDelegate {
	var selectedSpaceIDs: [UUID] = []
	var performedCommands: [BrowserCommand] = []

	func sidebarPerform(_ command: BrowserCommand) {
		performedCommands.append(command)
	}

	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaceIDs.append(spaceID)
	}
}

private enum InlineURLMockSDK {
	static var eventCallback: ri_event_callback?
	static var eventContext: UnsafeMutableRawPointer?
	static var omnibarCallback: ri_omnibar_callback?
	static var omnibarContext: UnsafeMutableRawPointer?
	static var lastQueryRequestID: UInt64 = 0
	static var nextGeneration: UInt64 = 0
	static let profileHandle: ri_handle = 101
	static let omnibarHandle: ri_handle = 8801

	static func reset() {
		eventCallback = nil
		eventContext = nil
		omnibarCallback = nil
		omnibarContext = nil
		lastQueryRequestID = 0
		nextGeneration = 0
	}

	static func emitProfileReady(_ handle: ri_handle = profileHandle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = handle
		withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.get_info = { outInfo in
			guard let outInfo, Int(outInfo.pointee.struct_size) >= MemoryLayout<ri_sdk_info>.size else {
				return RI_INVALID_ARGUMENT
			}
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.capabilities = UInt64(RI_CAP_OMNIBAR_METADATA)
			return RI_OK
		}
		api.set_event_callback = { callback, context in
			InlineURLMockSDK.eventCallback = callback
			InlineURLMockSDK.eventContext = context
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			outHandle?.pointee = InlineURLMockSDK.profileHandle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, callback, context, outSession in
			InlineURLMockSDK.omnibarCallback = callback
			InlineURLMockSDK.omnibarContext = context
			outSession?.pointee = InlineURLMockSDK.omnibarHandle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_query = { _, requestID, _, _, _ in
			InlineURLMockSDK.lastQueryRequestID = requestID
			return RI_OK
		}
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_accept = { _, _, _, target, outHandle in
			outHandle?.pointee = target != 0 ? target : 501
			return RI_OK
		}
		api.tab_create = { _, _, outHandle in
			outHandle?.pointee = 502
			return RI_OK
		}
		api.tab_navigate = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		return api
	}

	struct MockCandidate {
		let id: UInt64
		let url: String
		let contents: String
		let description: String
		let fillIntoEdit: String
		let isDefault: Bool
		let isSearch: Bool
		let inlineAutocompletion: String?
		let category: ri_omnibar_match_category
	}

	static func deliver(_ candidates: [MockCandidate], done: Bool = true) {
		guard let callback = omnibarCallback else { return }
		nextGeneration += 1
		let generation = nextGeneration
		let requestID = lastQueryRequestID

		var cStrings: [UnsafeMutablePointer<CChar>] = []
		func dup(_ s: String) -> UnsafePointer<CChar> {
			let ptr = strdup(s)!
			cStrings.append(ptr)
			return UnsafePointer(ptr)
		}
		defer {
			for ptr in cStrings { free(ptr) }
		}

		var rawCandidates: [ri_omnibar_candidate] = candidates.map { item in
			var c = ri_omnibar_candidate()
			c.candidate_id = item.id
			c.url = dup(item.url)
			c.contents = dup(item.contents)
			c.description = dup(item.description)
			c.fill_into_edit = dup(item.fillIntoEdit)
			c.is_default = item.isDefault ? 1 : 0
			c.is_search = item.isSearch ? 1 : 0
			c.inline_autocompletion = item.inlineAutocompletion.map { dup($0) }
			c.category = item.category
			return c
		}

		rawCandidates.withUnsafeMutableBufferPointer { buf in
			var snap = ri_omnibar_snapshot()
			snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
			snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
			snap.session = omnibarHandle
			snap.request_id = requestID
			snap.generation = generation
			snap.candidates = UnsafePointer(buf.baseAddress)
			snap.count = buf.count
			snap.done = done ? 1 : 0
			withUnsafePointer(to: &snap) { snapPtr in
				callback(omnibarContext, snapPtr)
			}
		}
	}
}

enum InlineURLAndSwipeTests {
	static func runAll() {
		testInlineURLBarHoverDoesNotClobberKeyboardSelectionAndClickActivates()
		testInlineURLBarCompactVsLongURLExpansionAndInlineAutocomplete()
		testFocusOnSpaceMatchingRankingAndSwitchExecution()
		testTrackpadSpaceSwipeDisambiguationThresholdVelocityRubberBandAndMomentum()
		testTrackpadSpaceSwipeGuardsAndCriticallyDampedSpring()
	}

	static func testInlineURLBarHoverDoesNotClobberKeyboardSelectionAndClickActivates() {
		let bar = SidebarInlineURLBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let delegate = InlineSwipeTestCommandDelegate()
		bar.delegate = delegate
		let anchor = NSRect(x: 8, y: 620, width: 264, height: 36)
		bar.show(value: "", theme: .default, anchorRect: anchor)
		bar.updateSuggestions([
			CommandBarSuggestion(title: "Chrome Releases", detail: "chromium.org", kind: .switchToTab(spaceName: nil)),
			CommandBarSuggestion(title: "Google Gemini", detail: "gemini.google.com", kind: .switchToTab(spaceName: nil)),
			CommandBarSuggestion(title: "ChatGPT", detail: "chatgpt.com", kind: .switchToTab(spaceName: nil)),
			CommandBarSuggestion(title: "Contact the Team", detail: "", kind: .action(symbol: "ellipsis.bubble"))
		])

		precondition(bar.selectedSuggestion == 0, "initial primary selection must start on row 0")
		precondition(bar.hoveredSuggestionIndex == nil, "hover state must begin cleared")

		// Hovering across non-selected rows must never yank keyboard primary selection away from row 0.
		bar.setHoveredSuggestionIndex(2)
		precondition(bar.hoveredSuggestionIndex == 2)
		precondition(bar.selectedSuggestion == 0, "hovering row 2 must not clobber keyboard selection on row 0")
		precondition(!bar.hasExplicitSelection, "hover must not mark explicit keyboard selection")

		bar.setHoveredSuggestionIndex(3)
		precondition(bar.hoveredSuggestionIndex == 3)
		precondition(bar.selectedSuggestion == 0, "hovering row 3 must keep keyboard selection anchored on row 0")

		// Keyboard navigation moves selection independently; subsequent hover still preserves keyboard selection.
		bar.model.moveSelection(by: 1)
		precondition(bar.selectedSuggestion == 1, "keyboard down arrow must advance primary selection to row 1")
		bar.setHoveredSuggestionIndex(3)
		precondition(bar.selectedSuggestion == 1, "hovering row 3 must not override keyboard selection on row 1")

		// Clicking a hovered row directly selects and activates that row.
		bar.model.choose(2)
		precondition(bar.selectedSuggestion == 2, "clicking row 2 must select row 2 before submitting")
		precondition(delegate.submitted.count == 1, "clicking row 2 must submit immediately")

		bar.dismiss()
		precondition(bar.hoveredSuggestionIndex == nil, "dismissing inline URL bar must clear hover state")
	}

	static func testInlineURLBarCompactVsLongURLExpansionAndInlineAutocomplete() {
		let bar = SidebarInlineURLBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let anchor = NSRect(x: 8, y: 620, width: 264, height: 36)

		let emptyWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "",
			anchorRect: anchor,
			containerWidth: 1000
		)
		let shortQueryWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "wavwonde",
			inlineCompletionSuffix: "r.com",
			anchorRect: anchor,
			containerWidth: 1000
		)
		let shortDomainWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "noomoagency.com",
			anchorRect: anchor,
			containerWidth: 1000
		)
		let longURLWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "https://www.google.com/search?q=arc+inline+url+bar+behavior&sourceid=chrome",
			anchorRect: anchor,
			containerWidth: 1000
		)
		let longPathWithoutSchemeWidth = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "github.com/organization/repository-name/pull/4821/files#diff-abcdef",
			anchorRect: anchor,
			containerWidth: 1000
		)

		precondition(shortQueryWidth == emptyWidth,
		             "short typed query with inline domain completion must stay at compact width")
		precondition(shortDomainWidth == emptyWidth,
		             "short domain query must stay at compact width without jumping wide")
		precondition(longURLWidth > emptyWidth,
		             "editing a full URL must expand popup width beyond compact width")
		precondition(longPathWithoutSchemeWidth > emptyWidth,
		             "long path exceeding compact text budget must expand smoothly beyond compact width")

		// Verify inline domain autocomplete flows through the inline URL bar model cleanly.
		bar.show(value: "", theme: .default, anchorRect: anchor)
		bar.model.textChanged("wavwonde", isDeleting: false)
		bar.updateSuggestions([
			CommandBarSuggestion(
				title: "WAVWONDER",
				detail: "wavwonder.com",
				kind: .web,
				fillIntoEdit: "https://wavwonder.com/",
				inlineAutocompletion: "r.com",
				matchCategory: .url
			),
			CommandBarSuggestion(title: "wavwonde", detail: "", kind: .search)
		])
		precondition(bar.model.inlineCompletionSuffix == "r.com",
		             "inline URL bar must expose inline domain autocomplete suffix for top URL candidate")
		precondition(bar.model.effectiveSubmissionText == "wavwonder.com")

		let committed = bar.model.commitInlineCompletionIfPresent()
		precondition(committed && bar.queryText == "wavwonder.com" && bar.model.inlineCompletionSuffix.isEmpty,
		             "committing inline completion must fold suffix into query text")

		bar.model.textChanged("", isDeleting: true)
		bar.model.textChanged("wa", isDeleting: false)
		bar.updateSuggestions([
			CommandBarSuggestion(
				title: "a2x.im",
				detail: "waka.a2x.im",
				kind: .web,
				fillIntoEdit: "https://waka.a2x.im/",
				inlineAutocompletion: "ka.a2x.im",
				matchCategory: .url
			)
		])
		precondition(bar.model.inlineCompletionSuffix == "ka.a2x.im")
		bar.model.textChanged("wa", isDeleting: true)
		precondition(bar.model.inlineCompletionSuffix.isEmpty && bar.model.didRejectInlineCompletion,
		             "deleting inline completion suffix must clear suffix and mark rejection")
		bar.dismiss()
	}

	static func testFocusOnSpaceMatchingRankingAndSwitchExecution() {
		InlineURLMockSDK.reset()
		var api = InlineURLMockSDK.makeAPI()
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let exploreSpace = SpaceRecord(
			profileID: profile.id,
			name: "Explore",
			iconName: "safari",
			theme: .default,
			sortOrder: 0
		)
		let wavWonderSpace = SpaceRecord(
			profileID: profile.id,
			name: "WavWonder",
			iconName: "waveform",
			theme: .ocean,
			sortOrder: 1
		)
		let workSpace = SpaceRecord(
			profileID: profile.id,
			name: "Work",
			iconName: "briefcase",
			theme: .slate,
			sortOrder: 2
		)
		let wavTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: exploreSpace.id,
			section: .today,
			kind: .tab,
			title: "WavWonder Research Portal",
			currentURL: "https://portal.wavwonder.com/",
			sortOrder: 0
		)
		try! store.applyImport(
			profiles: [profile],
			spaces: [exploreSpace, wavWonderSpace, workSpace],
			items: [wavTab],
			setActiveSpaceID: exploreSpace.id
		)

		// Unit check: single-char query never matches; active space is excluded; prefix beats substring.
		precondition(BrowserSessionCoordinator.rankedSpaceMatches(
			for: "w",
			spaces: [exploreSpace, wavWonderSpace, workSpace],
			activeSpaceID: exploreSpace.id
		).isEmpty, "single-character query must not emit Focus on Space")
		precondition(BrowserSessionCoordinator.rankedSpaceMatches(
			for: "exp",
			spaces: [exploreSpace, wavWonderSpace, workSpace],
			activeSpaceID: exploreSpace.id
		).isEmpty, "currently active Space must not appear as a Focus on Space target")
		let waMatches = BrowserSessionCoordinator.rankedSpaceMatches(
			for: "wa",
			spaces: [exploreSpace, wavWonderSpace, workSpace],
			activeSpaceID: exploreSpace.id
		)
		precondition(waMatches.count == 1 && waMatches[0].space.id == wavWonderSpace.id && !waMatches[0].isStrongPrefix)
		let strongMatches = BrowserSessionCoordinator.rankedSpaceMatches(
			for: "wavwon",
			spaces: [exploreSpace, wavWonderSpace, workSpace],
			activeSpaceID: exploreSpace.id
		)
		precondition(strongMatches.count == 1 && strongMatches[0].space.id == wavWonderSpace.id && strongMatches[0].isStrongPrefix)

		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(
				api: pointer,
				store: store,
				showWindow: false
			)
			defer { coordinator.stop() }
			coordinator.openProfileIfNeeded(profile.id)
			InlineURLMockSDK.emitProfileReady()
			coordinator.sidebarOpenInlineURLBar()

			// Weak 2-char prefix "wa" includes Focus on WavWonder after primary results.
			coordinator.commandBarChanged("wa", cursorUTF8: 2)
			InlineURLMockSDK.deliver([
				.init(
					id: 1,
					url: "https://waka.a2x.im/",
					contents: "waka.a2x.im",
					description: "a2x.im",
					fillIntoEdit: "https://waka.a2x.im/",
					isDefault: true,
					isSearch: false,
					inlineAutocompletion: "ka.a2x.im",
					category: RI_OMNIBAR_CATEGORY_URL
				),
				.init(
					id: 2,
					url: "https://google.com/search?q=wa",
					contents: "wa",
					description: "",
					fillIntoEdit: "wa",
					isDefault: false,
					isSearch: true,
					inlineAutocompletion: nil,
					category: RI_OMNIBAR_CATEGORY_SEARCH
				),
				.init(
					id: 3,
					url: "https://wavwonder.com/",
					contents: "wavwonder.com",
					description: "WAVWONDER",
					fillIntoEdit: "https://wavwonder.com/",
					isDefault: false,
					isSearch: false,
					inlineAutocompletion: nil,
					category: RI_OMNIBAR_CATEGORY_HISTORY
				)
			])
			let waSuggestions = coordinator.layout.inlineURLBar.model.snapshot.suggestions
			let waFocusIdx = waSuggestions.firstIndex {
				SidebarInlineURLBarView.decodeFocusSpacePayload(from: $0.faviconKey)?.spaceName == "WavWonder"
			}
			precondition(waFocusIdx != nil, "typing 'wa' must include Focus on WavWonder suggestion")

			// Strong prefix "wavwon" promotes Focus on WavWonder right after primary URL & search.
			coordinator.commandBarChanged("wavwon", cursorUTF8: 6)
			InlineURLMockSDK.deliver([
				.init(
					id: 10,
					url: "https://wavwonder.com/",
					contents: "wavwonder.com",
					description: "WAVWONDER",
					fillIntoEdit: "https://wavwonder.com/",
					isDefault: true,
					isSearch: false,
					inlineAutocompletion: "der.com",
					category: RI_OMNIBAR_CATEGORY_URL
				),
				.init(
					id: 11,
					url: "https://google.com/search?q=wavwon",
					contents: "wavwon",
					description: "",
					fillIntoEdit: "wavwon",
					isDefault: false,
					isSearch: true,
					inlineAutocompletion: nil,
					category: RI_OMNIBAR_CATEGORY_SEARCH
				),
				.init(
					id: 12,
					url: "https://docs.wavwonder.com/",
					contents: "docs.wavwonder.com",
					description: "WavWonder Docs",
					fillIntoEdit: "https://docs.wavwonder.com/",
					isDefault: false,
					isSearch: false,
					inlineAutocompletion: nil,
					category: RI_OMNIBAR_CATEGORY_HISTORY
				)
			])
			let strongSuggestions = coordinator.layout.inlineURLBar.model.snapshot.suggestions
			guard let strongFocusIdx = strongSuggestions.firstIndex(where: {
				SidebarInlineURLBarView.decodeFocusSpacePayload(from: $0.faviconKey)?.spaceName == "WavWonder"
			}) else {
				preconditionFailure("strong Space query 'wavwon' must surface Focus on WavWonder")
			}
			precondition(strongFocusIdx == 2,
			             "strong Space match must rank directly after primary URL and search rows, got \(strongFocusIdx)")
			let decoded = SidebarInlineURLBarView.decodeFocusSpacePayload(from: strongSuggestions[strongFocusIdx].faviconKey)
			precondition(decoded?.iconName == "waveform" && decoded?.swatchHex != nil,
			             "Focus on Space payload must carry Space icon and theme swatch color")

			// Activating Focus on WavWonder switches the active Space and dismisses the popup.
			coordinator.layout.inlineURLBar.model.choose(strongFocusIdx)
			precondition(coordinator.activeSpace?.id == wavWonderSpace.id,
			             "submitting Focus on WavWonder must switch active Space to WavWonder")
			precondition(coordinator.layout.inlineURLBar.isHidden,
			             "submitting Focus on WavWonder must dismiss inline URL bar")
		}
	}

	private static func makeSpaceSnapshot(
		spaces: [SpaceRecord],
		activeIndex: Int
	) -> SidebarSnapshot {
		let active = spaces[activeIndex]
		let sidebarSpaces = spaces.map { space in
			SidebarSpaceItem(
				id: space.id,
				profileID: space.profileID,
				profileName: "Default",
				name: space.name,
				iconName: space.iconName,
				theme: space.theme,
				isActive: space.id == active.id
			)
		}
		return SidebarSnapshot(
			activeSpace: active,
			spaces: sidebarSpaces,
			activeSpaceID: active.id,
			animated: false
		)
	}

	static func testTrackpadSpaceSwipeDisambiguationThresholdVelocityRubberBandAndMomentum() {
		let profileID = UUID()
		let space1 = SpaceRecord(profileID: profileID, name: "Explore", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profileID, name: "WavWonder", sortOrder: 1)
		let space3 = SpaceRecord(profileID: profileID, name: "Work", sortOrder: 2)
		let spaces = [space1, space2, space3]

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		let delegate = InlineSwipeTestSidebarDelegate()
		sidebar.actionDelegate = delegate
		sidebar.update(makeSpaceSnapshot(spaces: spaces, activeIndex: 1))

		// 1. Vertical scroll and vertical-leaning diagonal scroll must NEVER be hijacked.
		precondition(!sidebar.processScrollSwipe(deltaX: 0, deltaY: -12, phase: .began, timestamp: 1.0))
		precondition(!sidebar.processScrollSwipe(deltaX: -4, deltaY: -36, phase: .changed, timestamp: 1.02))
		precondition(!sidebar.processScrollSwipe(deltaX: -60, deltaY: -10, phase: .changed, timestamp: 1.04),
		             "once locked to vertical tab scrolling, subsequent horizontal jitter in the same gesture must not hijack")
		precondition(!sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 1.06))
		precondition(sidebar.liveSwipeTranslationX == 0 && delegate.selectedSpaceIDs.isEmpty)

		// 2. Non-precise mouse wheel events must be ignored.
		precondition(!sidebar.processScrollSwipe(
			deltaX: -120,
			deltaY: 0,
			phase: .changed,
			timestamp: 1.5,
			hasPreciseScrollingDeltas: false
		))
		precondition(delegate.selectedSpaceIDs.isEmpty)

		// 3. Continuous horizontal swipe below distance & velocity threshold translates live then snaps back cleanly.
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 2.0)
		precondition(sidebar.processScrollSwipe(deltaX: -18, deltaY: 1, phase: .changed, timestamp: 2.05))
		precondition(abs(sidebar.liveSwipeTranslationX - (-18)) < 0.01,
		             "horizontal swipe toward valid adjacent Space must track 1:1")
		precondition(sidebar.processScrollSwipe(deltaX: -12, deltaY: 0, phase: .changed, timestamp: 2.20))
		precondition(abs(sidebar.liveSwipeTranslationX - (-30)) < 0.01)
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 2.30))
		precondition(sidebar.liveSwipeTranslationX == 0, "snap-back must reset live translation")
		precondition(delegate.selectedSpaceIDs.isEmpty, "sub-threshold slow drag must not switch Space")

		// 4. Distance-threshold swipe commits .next (space2 -> space3) via SidebarActionDelegate.
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 3.0)
		precondition(sidebar.processScrollSwipe(deltaX: -40, deltaY: 2, phase: .changed, timestamp: 3.08))
		precondition(sidebar.processScrollSwipe(deltaX: -50, deltaY: 1, phase: .changed, timestamp: 3.16))
		precondition(abs(sidebar.liveSwipeTranslationX - (-90)) < 0.01)
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 3.20))
		precondition(delegate.selectedSpaceIDs == [space3.id],
		             "distance-threshold left swipe must switch from space2 to space3")
		// Trailing momentum events must be consumed and never double-switch.
		precondition(sidebar.processScrollSwipe(deltaX: -80, deltaY: 0, phase: [], momentumPhase: .changed, timestamp: 3.22))
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: [], momentumPhase: .ended, timestamp: 3.26))
		precondition(delegate.selectedSpaceIDs == [space3.id],
		             "momentum phase after commit must never trigger a second Space switch")

		// 5. Rubber-band resistance at last Space (space3): swiping further left damps and never wraps around!
		sidebar.update(makeSpaceSnapshot(spaces: spaces, activeIndex: 2))
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 4.0)
		precondition(sidebar.processScrollSwipe(deltaX: -60, deltaY: 0, phase: .changed, timestamp: 4.04))
		let damped60 = sidebar.liveSwipeTranslationX
		precondition(damped60 < 0 && abs(damped60) < 60,
		             "swiping past last Space must apply rubber-band resistance")
		precondition(sidebar.processScrollSwipe(deltaX: -140, deltaY: 0, phase: .changed, timestamp: 4.08))
		let damped200 = sidebar.liveSwipeTranslationX
		precondition(abs(damped200) > abs(damped60) && abs(damped200) < 260 * SidebarSpaceSlideViewport.rubberBandMaxFraction,
		             "rubber-band displacement must grow monotonically while staying strictly bounded")
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 4.10))
		precondition(delegate.selectedSpaceIDs == [space3.id],
		             "releasing at last Space boundary must snap back without wrapping around")
		precondition(sidebar.liveSwipeTranslationX == 0)

		// 6. Fast flick velocity commits .previous (space3 -> space2) even below distance threshold.
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 5.0)
		precondition(sidebar.processScrollSwipe(deltaX: 16, deltaY: 0, phase: .changed, timestamp: 5.02))
		precondition(sidebar.processScrollSwipe(deltaX: 16, deltaY: 0, phase: .changed, timestamp: 5.04))
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 5.05))
		precondition(delegate.selectedSpaceIDs == [space3.id, space2.id],
		             "fast rightward flick must commit switch to previous Space")

		// 7. Cancelled gesture never switches Space even past distance threshold.
		sidebar.update(makeSpaceSnapshot(spaces: spaces, activeIndex: 1))
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 6.0)
		precondition(sidebar.processScrollSwipe(deltaX: 110, deltaY: 0, phase: .changed, timestamp: 6.05))
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .cancelled, timestamp: 6.08))
		precondition(delegate.selectedSpaceIDs == [space3.id, space2.id],
		             "cancelled trackpad gesture must snap back without switching Space")
		precondition(sidebar.liveSwipeTranslationX == 0)

		// 8. Rubber-band resistance at first Space (space1): swiping right damps and never wraps around.
		sidebar.update(makeSpaceSnapshot(spaces: spaces, activeIndex: 0))
		_ = sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 7.0)
		precondition(sidebar.processScrollSwipe(deltaX: 120, deltaY: 0, phase: .changed, timestamp: 7.04))
		precondition(sidebar.liveSwipeTranslationX > 0 && sidebar.liveSwipeTranslationX < 120,
		             "swiping right at first Space must apply positive rubber-band resistance")
		precondition(sidebar.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 7.08))
		precondition(delegate.selectedSpaceIDs == [space3.id, space2.id],
		             "releasing at first Space boundary must not wrap to last Space")
	}

	static func testTrackpadSpaceSwipeGuardsAndCriticallyDampedSpring() {
		let profileID = UUID()
		let space1 = SpaceRecord(profileID: profileID, name: "Personal", sortOrder: 0)
		let space2 = SpaceRecord(profileID: profileID, name: "Work", sortOrder: 1)

		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		let delegate = InlineSwipeTestSidebarDelegate()
		sidebar.actionDelegate = delegate
		sidebar.update(makeSpaceSnapshot(spaces: [space1, space2], activeIndex: 0))

		// Swipe must be ignored when Library is presented.
		sidebar.model.isLibraryPresented = true
		precondition(!sidebar.processScrollSwipe(deltaX: -90, deltaY: 0, phase: .changed, timestamp: 1.0))
		precondition(delegate.selectedSpaceIDs.isEmpty)
		sidebar.model.isLibraryPresented = false

		// Swipe must be ignored when creating a Space.
		sidebar.model.beginCreateSpace()
		precondition(!sidebar.processScrollSwipe(deltaX: -90, deltaY: 0, phase: .changed, timestamp: 2.0))
		precondition(delegate.selectedSpaceIDs.isEmpty)
		sidebar.model.cancelCreateSpace()

		// Verify critically damped (zero-bounce) spring invariant: damping == 2 * sqrt(mass * stiffness).
		let spring = SidebarSpaceSlideViewport.snapSpringAnimation(
			from: -90,
			to: -260,
			initialVelocityPointsPerSecond: -640
		)
		let expectedCriticalDamping = 2.0 * sqrt(spring.mass * spring.stiffness)
		precondition(abs(spring.damping - expectedCriticalDamping) < 0.001,
		             "Space swipe snap spring must be critically damped for smooth non-bouncing motion")
		precondition(spring.initialVelocity >= -12.0 && spring.initialVelocity <= 12.0,
		             "normalized initial velocity must stay clamped within safe bounds")
	}
}
