import AppKit
import Combine
import Foundation
import SwiftUI

enum CommandBarTests {
	static func runAll() {
		testFixedVisibleRowCapSteadyTopAnchorAndSinglePassShow()
		testHoverGuardAndNoRedundantPublishedMutations()
		testSuggestionRowBadgesAndThemeArrowColors()
		testGlobalRecencyRankingTypedTabMatchesAndEditLocationSuppression()
		testFaviconPersistenceAcrossReopenUndoHistoryAndPinnedReactivation()
		testPerPaneCenteringSplitRowZeroInlineAutocompleteAndDynamicLeadingIcon()
		testOmnibarMetadataInlineAutocompletionAndCategoryIcons()
		testSpaceSelectionHighlightContrastAndInlineURLBarMetrics()
		testCommandBarAndProfileFaviconIsolationLifecycleAndAsyncHistoryArchives()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-cmdbar-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func makeTestPNG(color: NSColor = .systemBlue) -> Data {
		let bitmap = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: 16,
			pixelsHigh: 16,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		let resolved = BrowserAppearance.resolveDeviceRGB(color)
		for x in 0..<16 {
			for y in 0..<16 {
				bitmap.setColor(resolved, atX: x, y: y)
			}
		}
		return bitmap.representation(using: .png, properties: [:])!
	}

	static func testFixedVisibleRowCapSteadyTopAnchorAndSinglePassShow() {
		let commandBar = CommandBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))

		final class PopulatingDelegate: CommandBarDelegate {
			weak var commandBar: CommandBarView?
			func commandBarSubmit(_ text: String, newTab: Bool) {}
			func commandBarDismiss() {}
			func commandBarChanged(_ text: String, cursorUTF8: Int) {
				let rows = (0..<8).map {
					CommandBarSuggestion(title: "Row \($0)", detail: "example.com", kind: .web)
				}
				commandBar?.updateSuggestions(rows)
			}
		}

		let delegate = PopulatingDelegate()
		delegate.commandBar = commandBar
		commandBar.delegate = delegate

		// Single-pass show() populates suggestions before final layout.
		commandBar.show(newTab: true, value: "", theme: .forest)
		let expectedListHeight = CGFloat(CommandBarView.maxVisibleRows) * CommandBarView.rowOuterHeight
		precondition(commandBar.model.listHeight == expectedListHeight,
		             "listHeight must cap at maxVisibleRows * rowOuterHeight (\(expectedListHeight)), got \(commandBar.model.listHeight)")
		let expectedPanelHeight = 64 + expectedListHeight + 15
		precondition(abs(commandBar.panelFrame.height - expectedPanelHeight) < 0.001,
		             "single-pass show() must immediately lay out final panel height")

		// Varying suggestion counts >= maxVisibleRows must keep height and top-edge anchor rock-steady.
		let anchorMaxY = commandBar.panelFrame.maxY
		for count in [5, 6, 8, 12] {
			commandBar.updateSuggestions((0..<count).map {
				CommandBarSuggestion(title: "Item \($0)", detail: "example.com", kind: .web)
			})
			precondition(commandBar.model.listHeight == expectedListHeight,
			             "listHeight must remain capped at \(expectedListHeight) for \(count) rows")
			precondition(abs(commandBar.panelFrame.height - expectedPanelHeight) < 0.001,
			             "panel height must stay rock-steady for \(count) rows")
			precondition(abs(commandBar.panelFrame.maxY - anchorMaxY) < 0.001,
			             "panel top edge must never shift vertically when suggestion count changes")
		}

		// Even when shrinking below maxVisibleRows, the top edge stays anchored.
		for count in [0, 1, 3, 5] {
			commandBar.updateSuggestions((0..<count).map {
				CommandBarSuggestion(title: "Small \($0)", detail: "example.com", kind: .web)
			})
			precondition(abs(commandBar.panelFrame.maxY - anchorMaxY) < 0.001,
			             "panel top edge must remain locked for \(count) rows")
		}
	}

	static func testHoverGuardAndNoRedundantPublishedMutations() {
		let model = CommandBarViewModel()
		var simulatedMouse = NSPoint(x: 300, y: 300)
		model.currentMouseLocation = { simulatedMouse }

		let rows = (0..<8).map {
			CommandBarSuggestion(title: "Row \($0)", detail: "example.com", kind: .web)
		}
		model.show(newTab: true, text: "", favicon: nil, theme: .forest)
		model.update(rows, selected: 0)

		// Arrow-key navigation advances selection and scrollToken.
		let scrollBefore = model.snapshot.scrollToken
		model.moveSelection(by: 1)
		model.moveSelection(by: 1)
		model.moveSelection(by: 1)
		precondition(model.snapshot.selected == 3)
		precondition(model.snapshot.scrollToken == scrollBefore + 3,
		             "keyboard navigation must increment scrollToken for scrollTo")

		// Synthetic hover while mouse is stationary must NOT hijack keyboard selection.
		let scrollAfterArrows = model.snapshot.scrollToken
		model.hoverSelect(0)
		precondition(model.snapshot.selected == 3,
		             "stationary mouse hover must not hijack keyboard arrow-key selection")
		precondition(model.snapshot.scrollToken == scrollAfterArrows)

		// Tiny sub-threshold jitter (< 2pt) must also remain suppressed.
		simulatedMouse = NSPoint(x: 301, y: 300.5)
		model.hoverSelect(1)
		precondition(model.snapshot.selected == 3)

		// Genuine pointer movement (>= 2pt) unlocks hover selection without touching scrollToken.
		simulatedMouse = NSPoint(x: 320, y: 305)
		model.hoverSelect(1)
		precondition(model.snapshot.selected == 1,
		             "moving the pointer must resume hover selection")
		precondition(model.snapshot.scrollToken == scrollAfterArrows,
		             "hover selection must never trigger proxy.scrollTo")

		// Redundant mutations must not emit objectWillChange.
		var emissions = 0
		let token = model.objectWillChange.sink { _ in emissions += 1 }
		defer { token.cancel() }

		model.select(1)
		model.hoverSelect(1)
		precondition(emissions == 0, "selecting an already-selected row must not emit objectWillChange")

		model.markPending()
		precondition(emissions == 1)
		model.markPending()
		precondition(emissions == 1, "redundant markPending() must not emit objectWillChange")
	}

	static func testSuggestionRowBadgesAndThemeArrowColors() {
		let model = CommandBarViewModel()
		model.colors = BrowserColors(isDark: true)
		model.activeTheme = .forest

		let actionRow = CommandBarSuggestionRow(
			model: model,
			suggestion: CommandBarSuggestion(title: "New Folder", detail: "", kind: .action(symbol: "folder.badge.plus")),
			index: 0
		)
		precondition(actionRow.trailingBadgeText == nil,
		             "action rows must not display a bogus Action badge")
		precondition(!actionRow.showsArrowBadge,
		             "action rows must not display a trailing arrow chip")

		let crossSpaceRow = CommandBarSuggestionRow(
			model: model,
			suggestion: CommandBarSuggestion(title: "Video", detail: "bilibili.com", kind: .switchToTab(spaceName: "Fun")),
			index: 0
		)
		precondition(crossSpaceRow.trailingBadgeText == "Fun")
		precondition(crossSpaceRow.showsArrowBadge)

		let sameSpaceRow = CommandBarSuggestionRow(
			model: model,
			suggestion: CommandBarSuggestion(title: "Gemini", detail: "gemini.google.com", kind: .switchToTab(spaceName: nil)),
			index: 1
		)
		precondition(sameSpaceRow.trailingBadgeText == "Switch to Tab")
		precondition(sameSpaceRow.showsArrowBadge)

		let webRow = CommandBarSuggestionRow(
			model: model,
			suggestion: CommandBarSuggestion(title: "Active Page", detail: "", kind: .web),
			index: 0
		)
		precondition(webRow.trailingBadgeText == nil && !webRow.showsArrowBadge)

		// Theme-tinted selected arrow chip & subtle translucent unselected chip.
		let themedArrow = BrowserAppearance.resolveSRGB(model.selectionArrowTintColor)
		model.activeTheme = .default
		let defaultArrow = BrowserAppearance.resolveSRGB(model.selectionArrowTintColor)
		precondition(themedArrow != defaultArrow,
		             "selected arrow chip icon must be tinted by active Space theme")
		var alpha: CGFloat = 0
		BrowserAppearance.resolveSRGB(model.unselectedArrowChipFillColor).getRed(nil, green: nil, blue: nil, alpha: &alpha)
		precondition(alpha > 0.01 && alpha < 0.3,
		             "unselected arrow chip must have a subtle translucent backing")
	}

	static func testGlobalRecencyRankingTypedTabMatchesAndEditLocationSuppression() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let baseDate = Date(timeIntervalSince1970: 1_760_100_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		var workSpace = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .forest, sortOrder: 0, createdAt: baseDate)
		let funSpace = SpaceRecord(profileID: profile.id, name: "Fun", iconName: "music.note", theme: .sunset, sortOrder: 1, createdAt: baseDate)
		let devSpace = SpaceRecord(profileID: profile.id, name: "Dev", iconName: "terminal", theme: .ocean, sortOrder: 2, createdAt: baseDate)

		let activeWorkTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Current Work Doc",
			currentURL: "https://work.example/current",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(500)
		)
		let funRecentTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: funSpace.id,
			section: .today,
			kind: .tab,
			title: "Music Video Dashboard",
			currentURL: "https://video.fun.example/watch",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(300)
		)
		let devPinnedTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: devSpace.id,
			section: .pinned,
			kind: .tab,
			title: "VocalSynth Training Dashboard",
			anchorURL: "https://dev.example/vocalsynth",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(200)
		)
		let workFavTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Google Gemini Dashboard",
			anchorURL: "https://gemini.google.com/app",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(100)
		)
		let workOlderTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Older Work Dashboard",
			currentURL: "https://work.example/older",
			sortOrder: 1,
			createdAt: baseDate,
			lastActiveAt: baseDate.addingTimeInterval(50)
		)
		workSpace.activeItemID = activeWorkTab.id

		CommandBarMockSDK.reset()
		var api = CommandBarMockSDK.makeAPI()

		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [workSpace, funSpace, devSpace],
				items: [activeWorkTab, funRecentTab, devPinnedTab, workFavTab, workOlderTab],
				setActiveSpaceID: workSpace.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				CommandBarMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let commandBar = layout.commandBar
				let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

				// 1. Zero-query Cmd+T ranks by global lastActiveAt across all Spaces.
				coordinator.perform(.newTab)
				let zeroRows = commandBar.model.snapshot.suggestions
				precondition(zeroRows.count >= 5)
				precondition(zeroRows[0].title == "Music Video Dashboard" && zeroRows[0].kind == .switchToTab(spaceName: "Fun"),
				             "most-recent cross-space tab must rank first ahead of older active-space tabs")
				precondition(zeroRows[1].title == "VocalSynth Training Dashboard" && zeroRows[1].kind == .switchToTab(spaceName: "Dev"))
				precondition(zeroRows[2].title == "Google Gemini Dashboard" && zeroRows[2].kind == .switchToTab(spaceName: nil))
				precondition(zeroRows[3].title == "Older Work Dashboard" && zeroRows[3].kind == .switchToTab(spaceName: nil))
				if case .action = zeroRows[4].kind {
					// Expected built-in action row in slot 4.
				} else {
					preconditionFailure("expected clean action row after top 4 recent tabs")
				}

				// 2. Typed query preserves previous rows while pending, then keeps Chromium's primary
				// candidate at row 0 and ranks matched tabs after index 0 by matchTier before recency.
				commandBar.model.text = "dashboard"
				commandBar.model.textChanged("dashboard")
				precondition(commandBar.model.snapshot.pending)
				precondition(commandBar.model.snapshot.suggestions.count == zeroRows.count,
				             "keystroke must preserve previous suggestions until Chromium responds")

				let queryID = CommandBarMockSDK.omnibarQueries.last!.requestID
				CommandBarMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: queryID,
					generation: 1,
					candidates: [
						(id: 10, url: "https://www.google.com/search?q=dashboard", contents: "dashboard", description: "Google Search", fillIntoEdit: "dashboard", isDefault: true, isSearch: true),
						(id: 11, url: "https://dev.example/vocalsynth", contents: "dev.example/vocalsynth", description: "VocalSynth Web Dup", fillIntoEdit: "https://dev.example/vocalsynth", isDefault: false, isSearch: false)
					],
					done: true
				)

				let typedRows = commandBar.model.snapshot.suggestions
				precondition(typedRows.count >= 4)
				precondition(typedRows[0].kind == .search && typedRows[0].title == "dashboard",
				             "typed query must keep Chromium's primary candidate at index 0")
				precondition(typedRows[1].title == "Music Video Dashboard" && typedRows[1].kind == .switchToTab(spaceName: "Fun"),
				             "matched cross-space tabs must appear after index 0 ordered by matchTier then recency")
				precondition(typedRows[2].title == "VocalSynth Training Dashboard" && typedRows[2].kind == .switchToTab(spaceName: "Dev"))
				precondition(typedRows[3].title == "Google Gemini Dashboard" && typedRows[3].kind == .switchToTab(spaceName: nil))
				precondition(!typedRows.contains { $0.title == "VocalSynth Web Dup" },
				             "Chromium web candidate duplicating a matched tab URL must not appear twice")

				// 2b. Scheme and TLD tokens ("https", "com") must not spuriously match tabs.
				for noisyQuery in ["https", "com"] {
					commandBar.model.text = noisyQuery
					commandBar.model.textChanged(noisyQuery)
					let qid = CommandBarMockSDK.omnibarQueries.last!.requestID
					CommandBarMockSDK.emitOmnibarSnapshot(
						session: omnibarSession,
						requestID: qid,
						generation: 1,
						candidates: [
							(id: 20, url: "https://www.google.com/search?q=\(noisyQuery)", contents: noisyQuery, description: "Google Search", fillIntoEdit: noisyQuery, isDefault: true, isSearch: true)
						],
						done: true
					)
					let rows = commandBar.model.snapshot.suggestions
					precondition(rows.count == 1 && rows[0].kind == .search,
					             "query '\(noisyQuery)' must not spuriously match tabs by scheme or TLD")
				}

				// 2c. matchTier outranks recency: prefix match beats a more recent substring match.
				commandBar.model.text = "vocal"
				commandBar.model.textChanged("vocal")
				let vocalQueryID = CommandBarMockSDK.omnibarQueries.last!.requestID
				CommandBarMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: vocalQueryID,
					generation: 1,
					candidates: [
						(id: 30, url: "https://www.google.com/search?q=vocal", contents: "vocal", description: "Google Search", fillIntoEdit: "vocal", isDefault: true, isSearch: true)
					],
					done: true
				)
				let vocalRows = commandBar.model.snapshot.suggestions
				precondition(vocalRows.count == 2)
				precondition(vocalRows[0].kind == .search)
				precondition(vocalRows[1].title == "VocalSynth Training Dashboard")

				// Query "g": Google Gemini Dashboard (prefix -> tier 3, t=100) must beat VocalSynth Training Dashboard (substring -> tier 1, t=200).
				commandBar.model.text = "g"
				commandBar.model.textChanged("g")
				let gQueryID = CommandBarMockSDK.omnibarQueries.last!.requestID
				CommandBarMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: gQueryID,
					generation: 1,
					candidates: [
						(id: 31, url: "https://www.google.com/search?q=g", contents: "g", description: "Google Search", fillIntoEdit: "g", isDefault: true, isSearch: true)
					],
					done: true
				)
				let gRows = commandBar.model.snapshot.suggestions
				precondition(gRows.count >= 3)
				precondition(gRows[0].kind == .search)
				precondition(gRows[1].title == "Google Gemini Dashboard",
				             "higher matchTier (prefix) must rank ahead of a more recent substring match")

				// 2d. Exact typed-URL primary candidate must not suppress an already-open tab's Switch to Tab / Space badge.
				commandBar.model.text = "https://dev.example/vocalsynth"
				commandBar.model.textChanged("https://dev.example/vocalsynth")
				let exactURLQueryID = CommandBarMockSDK.omnibarQueries.last!.requestID
				CommandBarMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: exactURLQueryID,
					generation: 1,
					candidates: [
						(id: 40, url: "https://dev.example/vocalsynth", contents: "https://dev.example/vocalsynth", description: "", fillIntoEdit: "https://dev.example/vocalsynth", isDefault: true, isSearch: false),
						(id: 41, url: "https://dev.example/vocalsynth", contents: "dev.example/vocalsynth", description: "Duplicate Secondary Web", fillIntoEdit: "https://dev.example/vocalsynth", isDefault: false, isSearch: false)
					],
					done: true
				)
				let exactURLRows = commandBar.model.snapshot.suggestions
				precondition(exactURLRows.count == 2,
				             "exact typed URL should keep primary candidate and open tab match while deduplicating secondary web candidate")
				precondition(exactURLRows[0].kind == .web)
				precondition(exactURLRows[1].title == "VocalSynth Training Dashboard"
				             && exactURLRows[1].kind == .switchToTab(spaceName: "Dev"),
				             "Chromium exact typed-URL candidate must not suppress already-open tab Switch to Tab / Space match")

				commandBar.dismiss()

				// 3. Cmd+L suppresses Switch to Tab badge on Row 0 (the active tab itself) and ranks remaining tabs by global recency.
				coordinator.perform(.editLocation)
				let editRows = commandBar.model.snapshot.suggestions
				precondition(!editRows.isEmpty)
				precondition(editRows[0].title == "Current Work Doc" && editRows[0].kind == .web,
				             "Cmd+L Row 0 must be .web so Switch to Tab badge is suppressed on the active tab")
				precondition(editRows[1].title == "Music Video Dashboard" && editRows[1].kind == .switchToTab(spaceName: "Fun"))
				precondition(editRows[2].title == "VocalSynth Training Dashboard" && editRows[2].kind == .switchToTab(spaceName: "Dev"))
				commandBar.dismiss()

				// 4. Pressing Enter with default selection on a typed query accepts Chromium's primary row 0 (not a tab switch).
				coordinator.perform(.newTab)
				commandBar.model.text = "dashboard"
				commandBar.model.textChanged("dashboard")
				let submitQueryID = CommandBarMockSDK.omnibarQueries.last!.requestID
				CommandBarMockSDK.emitOmnibarSnapshot(
					session: omnibarSession,
					requestID: submitQueryID,
					generation: 1,
					candidates: [
						(id: 10, url: "https://www.google.com/search?q=dashboard", contents: "dashboard", description: "Google Search", fillIntoEdit: "dashboard", isDefault: true, isSearch: true)
					],
					done: true
				)
				CommandBarMockSDK.acceptedCandidateIDs = []
				commandBar.model.submit()
				precondition(CommandBarMockSDK.acceptedCandidateIDs == [10],
				             "Enter on typed query must accept primary omnibar row 0 instead of switching tabs")
				precondition(coordinator.activeSpace?.id == workSpace.id,
				             "Enter on typed query must not switch Spaces")
			}
		} catch {
			preconditionFailure("testGlobalRecencyRankingTypedTabMatchesAndEditLocationSuppression failed: \(error)")
		}
	}

	static func testFaviconPersistenceAcrossReopenUndoHistoryAndPinnedReactivation() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let baseDate = Date(timeIntervalSince1970: 1_760_200_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		var space = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", theme: .ocean, sortOrder: 0, createdAt: baseDate)

		let pinnedItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "App Anchor",
			anchorURL: "https://app.example/",
			currentURL: "https://app.example/dashboard",
			sortOrder: 0,
			createdAt: baseDate
		)
		let todayOne = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Docs Guide",
			currentURL: "https://docs.example/guide",
			sortOrder: 0,
			createdAt: baseDate.addingTimeInterval(10)
		)
		let todayTwo = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Background Tab",
			currentURL: "https://bg.example/page",
			sortOrder: 1,
			createdAt: baseDate.addingTimeInterval(20)
		)
		space.activeItemID = todayOne.id

		CommandBarMockSDK.reset()
		var api = CommandBarMockSDK.makeAPI()

		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [pinnedItem, todayOne, todayTwo],
				setActiveSpaceID: space.id
			)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				CommandBarMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				let layout = window.contentView as! ArcLayoutContainerView
				let sidebarModel = layout.sidebar.model
				let png = makeTestPNG()

				// 1. Deliver favicon for todayOne, then close and reopen via Cmd+Shift+T (reopenLastClosedTab).
				let todayOneHandle = coordinator.liveHandle(for: todayOne.id)!
				CommandBarMockSDK.emitFavicon(png, profile: pHandle, tab: todayOneHandle, iconURL: "https://docs.example/favicon.ico")
				precondition(sidebarModel.todayNodes.first(where: { $0.id == todayOne.id })?.favicon != nil)

				// Simulate Chromium DidStartNavigation empty RI_FAVICON_CHANGED: must NOT evict FaviconStore!
				CommandBarMockSDK.emitFavicon(Data(), profile: pHandle, tab: todayOneHandle, iconURL: "")
				precondition(coordinator.faviconStore(for: profile.id)?.image(forPageURL: "https://docs.example/guide") != nil,
				             "empty RI_FAVICON_CHANGED on DidStartNavigation must not evict FaviconStore")

				// Close todayOne and reopen via Cmd+Shift+T.
				coordinator.closeItem(todayOne.id)
				let reopened = coordinator.reopenLastClosedTab()!
				precondition(sidebarModel.todayNodes.first(where: { $0.id == reopened.id })?.favicon != nil,
				             "reopened Today tab must immediately display its cached favicon")
				precondition(sidebarModel.snapshot.locationFavicon != nil,
				             "location capsule must immediately display the reopened tab's cached favicon")

				// Even after Chromium emits empty RI_FAVICON_CHANGED + RI_NAVIGATION_STARTED, favicon persists.
				let reopenedHandle = coordinator.liveHandle(for: reopened.id)!
				CommandBarMockSDK.emitFavicon(Data(), profile: pHandle, tab: reopenedHandle, iconURL: "")
				CommandBarMockSDK.emitNavigationStarted(profile: pHandle, tab: reopenedHandle, url: "https://docs.example/guide")
				precondition(sidebarModel.todayNodes.first(where: { $0.id == reopened.id })?.favicon != nil,
				             "reopened tab must retain cached favicon across DidStartNavigation")

				// 2. Deliver favicon for background todayTwo, switch away, close todayTwo, and Undo (dormant restore).
				coordinator.activateItem(todayTwo.id)
				let todayTwoHandle = coordinator.liveHandle(for: todayTwo.id)!
				CommandBarMockSDK.emitFavicon(png, profile: pHandle, tab: todayTwoHandle, iconURL: "https://bg.example/favicon.ico")
				coordinator.activateItem(reopened.id)
				coordinator.closeItem(todayTwo.id)
				precondition(coordinator.undoWorkspaceAction())
				precondition(sidebarModel.todayNodes.first(where: { $0.id == todayTwo.id })?.favicon != nil,
				             "undone background Today tab must immediately display its cached favicon")

				// 3. Open previously-seen URL from History -> immediately displays cached favicon.
				coordinator.openHistoryURL("https://docs.example/guide")
				let historyTab = coordinator.activeItem!
				precondition(sidebarModel.todayNodes.first(where: { $0.id == historyTab.id })?.favicon != nil,
				             "tab opened from History must immediately display its cached favicon")

				// 4. Pinned tab with anchorURL != currentURL (same origin): receive favicon -> unload -> reactivate.
				coordinator.activateItem(pinnedItem.id)
				let pinnedHandle = coordinator.liveHandle(for: pinnedItem.id)!
				CommandBarMockSDK.emitFavicon(png, profile: pHandle, tab: pinnedHandle, iconURL: "https://app.example/favicon.ico")
				precondition(coordinator.faviconStore(for: profile.id)?.image(forPageURL: "https://app.example/") != nil,
				             "pinned tab favicon must also index same-origin anchorURL")
				precondition(coordinator.unloadPinnedOrFavoriteItem(pinnedItem.id))
				precondition(sidebarModel.pinnedNodes.first(where: { $0.id == pinnedItem.id })?.favicon != nil,
				             "unloaded pinned tab must retain cached favicon")

				coordinator.activateItem(pinnedItem.id)
				let reactivatedHandle = coordinator.liveHandle(for: pinnedItem.id)!
				CommandBarMockSDK.emitFavicon(Data(), profile: pHandle, tab: reactivatedHandle, iconURL: "")
				CommandBarMockSDK.emitNavigationStarted(profile: pHandle, tab: reactivatedHandle, url: "https://app.example/")
				precondition(sidebarModel.pinnedNodes.first(where: { $0.id == pinnedItem.id })?.favicon != nil,
				             "reactivated pinned tab must immediately display its cached favicon")
			}
		} catch {
			preconditionFailure("testFaviconPersistenceAcrossReopenUndoHistoryAndPinnedReactivation failed: \(error)")
		}
	}

	static func testPerPaneCenteringSplitRowZeroInlineAutocompleteAndDynamicLeadingIcon() {
		// 1. Per-pane CommandBar centering preserves fixed top anchor and 5-row cap.
		let commandBar = CommandBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		let leftPaneBounds = NSRect(x: 10, y: 10, width: 580, height: 780)
		let rightPaneBounds = NSRect(x: 600, y: 10, width: 590, height: 780)

		commandBar.show(newTab: false, value: "https://left.example/", theme: .default, targetHorizontalBounds: leftPaneBounds)
		let leftTopEdge = commandBar.panelFrame.maxY
		precondition(abs(commandBar.panelFrame.midX - leftPaneBounds.midX) <= 1.0,
		             "CommandBar must center over left split pane horizontal span")

		commandBar.show(newTab: false, value: "https://right.example/", theme: .default, targetHorizontalBounds: rightPaneBounds)
		precondition(abs(commandBar.panelFrame.midX - rightPaneBounds.midX) <= 1.0,
		             "CommandBar must center over right split pane horizontal span")
		precondition(abs(commandBar.panelFrame.maxY - leftTopEdge) < 0.001,
		             "per-pane CommandBar must preserve fixed top-edge anchor")

		// 2. Client-side inline autocompletion suffix extraction from fill_into_edit.
		precondition(CommandBarInlineAutocomplete.suffix(for: "wa", fillIntoEdit: "https://waka.a2x.im/") == "ka.a2x.im")
		precondition(CommandBarInlineAutocomplete.suffix(for: "123", fillIntoEdit: "http://123.123.123.123/") == ".123.123.123")
		precondition(CommandBarInlineAutocomplete.suffix(for: "wiki", fillIntoEdit: "https://www.wikipedia.org/") == "pedia.org")
		precondition(CommandBarInlineAutocomplete.suffix(for: "google.com/s", fillIntoEdit: "https://google.com/search") == "earch")
		precondition(CommandBarInlineAutocomplete.suffix(for: "xyz", fillIntoEdit: "https://example.com/") == nil)

		// 3. Inline autocomplete lifecycle + dynamic leading icon (magnifyingglass / clock / favicon).
		let model = CommandBarViewModel()
		model.show(newTab: true, text: "", favicon: nil, theme: .default)
		precondition(model.resolvedLeadingIcon == .symbol("magnifyingglass"),
		             "empty Cmd+T must show magnifyingglass leading icon")

		model.textChanged("wa", isDeleting: false)
		model.update([
			CommandBarSuggestion(
				title: "Wakapi",
				detail: "waka.a2x.im",
				kind: .web,
				faviconKey: "https://waka.a2x.im/",
				fillIntoEdit: "https://waka.a2x.im/",
				usesClockFallbackIcon: true
			),
			CommandBarSuggestion(
				title: "wa",
				detail: "",
				kind: .search,
				fillIntoEdit: "wa"
			),
		], selected: 0, preserveExplicitSelection: false)
		precondition(model.inlineCompletionSuffix == "ka.a2x.im",
		             "forward typing must populate selected inline autocompletion suffix from fill_into_edit")
		precondition(model.effectiveSubmissionText == "waka.a2x.im")
		precondition(model.resolvedLeadingIcon == .symbol("clock"),
		             "history/URL match without favicon must show clock leading icon")

		// Loading favicon dynamically upgrades leading icon from clock to favicon.
		let favImage = NSImage(data: makeTestPNG())!
		model.setFavicon(favImage, for: "https://waka.a2x.im/")
		if case .favicon(let resolvedImg) = model.resolvedLeadingIcon {
			precondition(resolvedImg === favImage, "loaded favicon must replace clock leading icon")
		} else {
			preconditionFailure("expected .favicon leading icon after favicon resolves")
		}

		// Moving selection down to search row clears inline suffix and switches leading icon to magnifyingglass.
		model.moveSelection(by: 1)
		precondition(model.inlineCompletionSuffix.isEmpty)
		precondition(model.resolvedLeadingIcon == .symbol("magnifyingglass"),
		             "selecting a search suggestion must switch leading icon to magnifyingglass")

		// Backspace suppresses inline autocompletion instead of re-inserting suffix.
		model.textChanged("wa", isDeleting: false)
		model.update([
			CommandBarSuggestion(
				title: "Wakapi",
				detail: "waka.a2x.im",
				kind: .web,
				faviconKey: "https://waka.a2x.im/",
				fillIntoEdit: "https://waka.a2x.im/",
				usesClockFallbackIcon: true
			),
		], selected: 0, preserveExplicitSelection: false)
		precondition(model.inlineCompletionSuffix == "ka.a2x.im")
		model.textChanged("wa", isDeleting: true)
		precondition(model.inlineCompletionSuffix.isEmpty && model.suppressInlineAutocomplete,
		             "deleting inline completion suffix must suppress immediate re-completion")
		model.update([
			CommandBarSuggestion(
				title: "Wakapi",
				detail: "waka.a2x.im",
				kind: .web,
				faviconKey: "https://waka.a2x.im/",
				fillIntoEdit: "https://waka.a2x.im/",
				usesClockFallbackIcon: true
			),
		], selected: 0, preserveExplicitSelection: false)
		precondition(model.inlineCompletionSuffix.isEmpty,
		             "subsequent omnibar update after deletion must respect suppressInlineAutocomplete")

		// 4. Dual-favicon Split View Row 0 in Cmd+L + per-pane centering via BrowserSessionCoordinator.
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("split-cmdbar.sqlite")
		let baseDate = Date(timeIntervalSince1970: 1_760_300_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		var space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0, createdAt: baseDate)
		let leftTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "Google Search", currentURL: "https://google.com/search?q=arc", sortOrder: 0,
			createdAt: baseDate, lastActiveAt: baseDate.addingTimeInterval(200)
		)
		let rightTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "David Walsh Blog", currentURL: "https://davidwalsh.name/", sortOrder: 1,
			createdAt: baseDate, lastActiveAt: baseDate.addingTimeInterval(150)
		)
		let otherTab = SidebarItemRecord(
			profileID: profile.id, spaceID: space.id, section: .today, kind: .tab,
			title: "ChatGPT", currentURL: "https://chatgpt.com/", sortOrder: 2,
			createdAt: baseDate, lastActiveAt: baseDate.addingTimeInterval(100)
		)
		space.activeItemID = rightTab.id

		CommandBarMockSDK.reset()
		var api = CommandBarMockSDK.makeAPI()
		do {
			let seed = try WorkspaceStore(databaseURL: dbURL)
			try seed.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [leftTab, rightTab, otherTab],
				setActiveSpaceID: space.id
			)
			_ = try seed.createSplitGroup(itemIDs: [leftTab.id, rightTab.id], createdAt: baseDate)
			seed.close()

			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
				defer { coordinator.stop() }
				let pHandle = coordinator.profileHandle(for: profile.id)!
				CommandBarMockSDK.emitProfileReady(profile: pHandle)

				let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
				window.setContentSize(NSSize(width: 1200, height: 800))
				let layout = window.contentView as! ArcLayoutContainerView
				layout.layoutSubtreeIfNeeded()

				coordinator.perform(.editLocation)
				let rows = layout.commandBar.model.snapshot.suggestions
				precondition(!rows.isEmpty)
				precondition(rows[0].title == "Google Search | David Walsh Blog",
				             "Split View Cmd+L Row 0 must combine pane titles with ' | '")
				precondition(rows[0].splitPanes?.count == 2,
				             "Split View Cmd+L Row 0 must carry dual-pane favicon summaries")
				precondition(!rows.dropFirst().contains { $0.title == "Google Search" || $0.title == "David Walsh Blog" },
				             "active split sibling panes must not duplicate below Row 0")
				precondition(rows.count >= 2 && rows[1].title == "ChatGPT")

				let rightPaneFrame = layout.stage.paneFrame(for: rightTab.id, in: layout)!
				precondition(abs(layout.commandBar.panelFrame.midX - rightPaneFrame.midX) <= 1.0,
				             "Cmd+L on right split pane must center CommandBar over right split pane")
				precondition(layout.stage.paneView(for: rightTab.id)!.headerModel.isEditingURL,
				             "target split pane URL pill must highlight while CommandBar is editing it")
				layout.commandBar.dismiss()
				precondition(!layout.stage.paneView(for: rightTab.id)!.headerModel.isEditingURL,
				             "dismissing CommandBar must clear target split pane URL pill highlight")
			}
		} catch {
			preconditionFailure("testPerPaneCenteringSplitRowZeroInlineAutocompleteAndDynamicLeadingIcon failed: \(error)")
		}
	}

	static func testOmnibarMetadataInlineAutocompletionAndCategoryIcons() {
		// 1. Direct CommandBarInlineAutocomplete precedence: exact SDK suffix overrides fill_into_edit heuristic,
		//    and explicit empty SDK suffix suppresses guessing.
		precondition(
			CommandBarInlineAutocomplete.suffix(
				for: "wa",
				fillIntoEdit: "https://waka.a2x.im/",
				sdkInlineAutocompletion: "ka.a2x.im"
			) == "ka.a2x.im"
		)
		precondition(
			CommandBarInlineAutocomplete.suffix(
				for: "wa",
				fillIntoEdit: "https://waka.a2x.im/",
				sdkInlineAutocompletion: ""
			) == nil,
			"explicit empty SDK inline_autocompletion must not fall back to fill_into_edit guessing"
		)
		precondition(
			CommandBarInlineAutocomplete.suffix(
				for: "wa",
				fillIntoEdit: "https://waka.a2x.im/",
				sdkInlineAutocompletion: nil
			) == "ka.a2x.im",
			"nil SDK inline_autocompletion must fall back to fill_into_edit heuristic"
		)

		// 2. End-to-end BrowserSessionCoordinator+Omnibar metadata gating (RI_CAP_OMNIBAR_METADATA + candidate_struct_size).
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("omnibar-meta.sqlite")
		let baseDate = Date(timeIntervalSince1970: 1_760_400_000)
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0, createdAt: baseDate)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0, createdAt: baseDate)

		let seed = try! WorkspaceStore(databaseURL: dbURL)
		try! seed.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)
		seed.close()

		// 2a. With RI_CAP_OMNIBAR_METADATA enabled and full candidate_struct_size.
		CommandBarMockSDK.reset()
		CommandBarMockSDK.reportedCapabilities = UInt64(RI_CAP_FAVICON | RI_CAP_OMNIBAR_METADATA)
		var api = CommandBarMockSDK.makeAPI()
		let store = try! WorkspaceStore(databaseURL: dbURL)
		withUnsafePointer(to: &api) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: store, showWindow: false)
			defer { coordinator.stop() }
			precondition(coordinator.hasOmnibarMetadataAPI)
			let pHandle = coordinator.profileHandle(for: profile.id)!
			CommandBarMockSDK.emitProfileReady(profile: pHandle)
			let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

			coordinator.perform(.newTab)
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView
			let model = layout.commandBar.model

			model.textChanged("wa", isDeleting: false)
			let reqID = CommandBarMockSDK.omnibarQueries.last!.requestID
			CommandBarMockSDK.emitOmnibarSnapshotWithMetadata(
				session: omnibarSession,
				requestID: reqID,
				generation: 1,
				candidates: [
					(
						id: 1,
						url: "https://waka.a2x.im/",
						contents: "waka.a2x.im",
						description: "Wakapi",
						fillIntoEdit: "https://waka.a2x.im/",
						isDefault: true,
						isSearch: false,
						inlineAutocompletion: "ka.a2x.im",
						category: RI_OMNIBAR_CATEGORY_HISTORY
					),
					(
						id: 2,
						url: "https://www.google.com/search?q=wa",
						contents: "wa",
						description: "Google Search",
						fillIntoEdit: "wa",
						isDefault: false,
						isSearch: true,
						inlineAutocompletion: "",
						category: RI_OMNIBAR_CATEGORY_SEARCH
					),
					(
						id: 3,
						url: "https://wakapi.dev/",
						contents: "wakapi.dev",
						description: "Wakapi Docs",
						fillIntoEdit: "https://wakapi.dev/",
						isDefault: false,
						isSearch: false,
						inlineAutocompletion: "",
						category: RI_OMNIBAR_CATEGORY_URL
					),
					(
						id: 4,
						url: "https://bookmark.example/",
						contents: "bookmark.example",
						description: "Saved Bookmark",
						fillIntoEdit: "https://bookmark.example/",
						isDefault: false,
						isSearch: false,
						inlineAutocompletion: "",
						category: RI_OMNIBAR_CATEGORY_BOOKMARK
					),
				],
				done: true
			)

			precondition(model.inlineCompletionSuffix == "ka.a2x.im",
			             "SDK inline_autocompletion must drive inlineCompletionSuffix")

			// History match falls back to clock when no site favicon is cached, and prefers cached site favicon once available.
			precondition(model.resolvedLeadingIcon == .symbol("clock"),
			             "RI_OMNIBAR_CATEGORY_HISTORY without cached favicon must fall back to clock leading icon")

			let favImg = NSImage(data: makeTestPNG())!
			model.setFavicon(favImg, for: "https://waka.a2x.im/")
			model.setFavicon(favImg, for: "https://wakapi.dev/")
			model.setFavicon(favImg, for: "https://bookmark.example/")

			if case .favicon(let histFav) = model.resolvedLeadingIcon {
				precondition(histFav === favImg, "RI_OMNIBAR_CATEGORY_HISTORY must prefer cached site favicon over clock")
			} else {
				preconditionFailure("expected .favicon for RI_OMNIBAR_CATEGORY_HISTORY when favicon is cached")
			}

			// Search match -> magnifyingglass leading icon.
			model.select(1)
			precondition(model.resolvedLeadingIcon == .symbol("magnifyingglass"),
			             "RI_OMNIBAR_CATEGORY_SEARCH must map to magnifyingglass leading icon")

			// URL match -> favicon leading icon.
			model.select(2)
			if case .favicon(let urlFav) = model.resolvedLeadingIcon {
				precondition(urlFav === favImg, "RI_OMNIBAR_CATEGORY_URL must resolve to favicon")
			} else {
				preconditionFailure("expected .favicon for RI_OMNIBAR_CATEGORY_URL")
			}

			// Bookmark match -> favicon leading icon.
			model.select(3)
			if case .favicon(let bmFav) = model.resolvedLeadingIcon {
				precondition(bmFav === favImg, "RI_OMNIBAR_CATEGORY_BOOKMARK must resolve to favicon")
			} else {
				preconditionFailure("expected .favicon for RI_OMNIBAR_CATEGORY_BOOKMARK")
			}

			// Backspace rejecting inline completion suffix must submit/search typed query instead of navigating to rejected URL.
			model.textChanged("wa", isDeleting: false)
			model.update(
				[
					CommandBarSuggestion(
						title: "Wakapi",
						detail: "waka.a2x.im",
						isSearch: false,
						faviconKey: "https://waka.a2x.im/",
						fillIntoEdit: "https://waka.a2x.im/",
						inlineAutocompletion: "ka.a2x.im",
						matchCategory: .history
					),
					CommandBarSuggestion(
						title: "wa",
						detail: "",
						isSearch: true,
						fillIntoEdit: "wa",
						inlineAutocompletion: "",
						matchCategory: .search
					),
				],
				selected: 0,
				preserveExplicitSelection: false
			)
			precondition(model.inlineCompletionSuffix == "ka.a2x.im")
			model.textChanged("wa", isDeleting: true)
			precondition(model.inlineCompletionSuffix.isEmpty && model.didRejectInlineCompletion,
			             "Backspace rejecting inline completion suffix must clear suffix and mark rejection")
			CommandBarMockSDK.acceptedCandidateIDs.removeAll()
			model.submit()
			precondition(CommandBarMockSDK.acceptedCandidateIDs.last == 2,
			             "pressing Enter after Backspace-rejecting inline completion must submit search candidate (id=2), not rejected URL (id=1); got \(CommandBarMockSDK.acceptedCandidateIDs)")

			// Backspace-reject without any omnibar search candidate falls back to searching typed query.
			coordinator.perform(.newTab)
			model.textChanged("git", isDeleting: false)
			let reqGit = CommandBarMockSDK.omnibarQueries.last!.requestID
			CommandBarMockSDK.emitOmnibarSnapshotWithMetadata(
				session: omnibarSession,
				requestID: reqGit,
				generation: 1,
				candidates: [
					(
						id: 50,
						url: "https://github.com/",
						contents: "github.com",
						description: "GitHub",
						fillIntoEdit: "https://github.com/",
						isDefault: true,
						isSearch: false,
						inlineAutocompletion: "hub.com",
						category: RI_OMNIBAR_CATEGORY_URL
					),
				],
				done: true
			)
			precondition(model.inlineCompletionSuffix == "hub.com")
			model.textChanged("git", isDeleting: true)
			CommandBarMockSDK.acceptedCandidateIDs.removeAll()
			CommandBarMockSDK.createdTabURLs.removeAll()
			model.submit()
			precondition(CommandBarMockSDK.acceptedCandidateIDs.isEmpty,
			             "rejected URL candidate must not be accepted via omnibar_accept")
			precondition(CommandBarMockSDK.createdTabURLs.last == "https://www.google.com/search?q=git",
			             "rejected inline completion without omnibar search candidate must fall back to search URL; got \(CommandBarMockSDK.createdTabURLs)")

			// Caret movement / mid-text click clearing inline completion.
			coordinator.perform(.newTab)
			model.textChanged("wa", isDeleting: false)
			let reqCaret = CommandBarMockSDK.omnibarQueries.last!.requestID
			CommandBarMockSDK.emitOmnibarSnapshotWithMetadata(
				session: omnibarSession,
				requestID: reqCaret,
				generation: 1,
				candidates: [
					(
						id: 60,
						url: "https://waka.a2x.im/",
						contents: "waka.a2x.im",
						description: "Wakapi",
						fillIntoEdit: "https://waka.a2x.im/",
						isDefault: true,
						isSearch: false,
						inlineAutocompletion: "ka.a2x.im",
						category: RI_OMNIBAR_CATEGORY_URL
					),
				],
				done: true
			)
			precondition(model.inlineCompletionSuffix == "ka.a2x.im")
			model.clearInlineCompletion()
			precondition(model.inlineCompletionSuffix.isEmpty && model.didRejectInlineCompletion,
			             "clearInlineCompletion must drop inline suffix and mark inline completion rejected")

			// Unicode case-folding slicing must never crash or mis-slice on Turkish dotted I or German eszett.
			let turkishSuffix = CommandBarInlineAutocomplete.suffix(
				for: "i\u{0307}st",
				fillIntoEdit: "https://\u{0130}stanbul.example/"
			)
			precondition(turkishSuffix == "anbul.example" || turkishSuffix == nil,
			             "Unicode case-folding prefix matching must slice safely via String.Index")
			let germanSuffix = CommandBarInlineAutocomplete.suffix(
				for: "stra\u{00DF}",
				fillIntoEdit: "https://STRASSE.example/"
			)
			precondition(germanSuffix == "E.example" || germanSuffix == nil,
			             "German eszett case-folding must never crash or slice out of bounds")
			let standardMixedCase = CommandBarInlineAutocomplete.suffix(
				for: "GiT",
				fillIntoEdit: "https://GitHub.com/"
			)
			precondition(standardMixedCase == "Hub.com",
			             "case-insensitive prefix matching must preserve original candidate casing; got \(String(describing: standardMixedCase))")

			// Explicit empty inline_autocompletion from Chromium prevents heuristic completion.
			model.textChanged("wak", isDeleting: false)
			let reqID2 = CommandBarMockSDK.omnibarQueries.last!.requestID
			CommandBarMockSDK.emitOmnibarSnapshotWithMetadata(
				session: omnibarSession,
				requestID: reqID2,
				generation: 1,
				candidates: [
					(
						id: 10,
						url: "https://waka.a2x.im/",
						contents: "waka.a2x.im",
						description: "Wakapi",
						fillIntoEdit: "https://waka.a2x.im/",
						isDefault: true,
						isSearch: false,
						inlineAutocompletion: "",
						category: RI_OMNIBAR_CATEGORY_URL
					),
				],
				done: true
			)
			precondition(model.inlineCompletionSuffix.isEmpty,
			             "empty SDK inline_autocompletion must keep inlineCompletionSuffix empty")
		}

		// 2b. Without RI_CAP_OMNIBAR_METADATA capability bit: metadata is ignored cleanly and heuristic fallback works.
		CommandBarMockSDK.reset()
		CommandBarMockSDK.reportedCapabilities = UInt64(RI_CAP_FAVICON)
		var legacyAPI = CommandBarMockSDK.makeAPI()
		let legacyStore = try! WorkspaceStore(databaseURL: dbURL)
		withUnsafePointer(to: &legacyAPI) { pointer in
			let coordinator = BrowserSessionCoordinator(api: pointer, store: legacyStore, showWindow: false)
			defer { coordinator.stop() }
			precondition(!coordinator.hasOmnibarMetadataAPI)
			let pHandle = coordinator.profileHandle(for: profile.id)!
			CommandBarMockSDK.emitProfileReady(profile: pHandle)
			let omnibarSession = coordinator.omnibarHandle(for: profile.id)!

			coordinator.perform(.newTab)
			let window = NSApp.windows.first { $0.delegate === coordinator } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView
			let model = layout.commandBar.model

			model.textChanged("wa", isDeleting: false)
			let reqID = CommandBarMockSDK.omnibarQueries.last!.requestID
			CommandBarMockSDK.emitOmnibarSnapshotWithMetadata(
				session: omnibarSession,
				requestID: reqID,
				generation: 1,
				candidates: [
					(
						id: 20,
						url: "https://waka.a2x.im/",
						contents: "waka.a2x.im",
						description: "Wakapi",
						fillIntoEdit: "https://waka.a2x.im/",
						isDefault: true,
						isSearch: false,
						inlineAutocompletion: "",
						category: RI_OMNIBAR_CATEGORY_HISTORY
					),
				],
				done: true
			)
			precondition(model.snapshot.suggestions.first?.matchCategory == nil,
			             "when RI_CAP_OMNIBAR_METADATA is absent, candidate metadata must not be read")
			precondition(model.inlineCompletionSuffix == "ka.a2x.im",
			             "without RI_CAP_OMNIBAR_METADATA, client must fall back to fill_into_edit suffix")

			// 2c. Exact pre-extension C ABI layout (truncated ri_omnibar_snapshot + 2 pre-extension 48-byte candidates)
			// must parse all candidates cleanly without overreading past struct bounds.
			model.textChanged("ex", isDeleting: false)
			let reqLegacy = CommandBarMockSDK.omnibarQueries.last!.requestID
			let preExtCandidateSize = MemoryLayout<ri_omnibar_candidate>.offset(of: \.inline_autocompletion)!
			let preExtSnapshotSize = MemoryLayout<ri_omnibar_snapshot>.offset(of: \.struct_size)!
			let candBuf = UnsafeMutableRawPointer.allocate(byteCount: preExtCandidateSize * 2, alignment: 8)
			defer { candBuf.deallocate() }
			candBuf.initializeMemory(as: UInt8.self, repeating: 0, count: preExtCandidateSize * 2)

			let snapBuf = UnsafeMutableRawPointer.allocate(byteCount: preExtSnapshotSize, alignment: 8)
			defer { snapBuf.deallocate() }
			snapBuf.initializeMemory(as: UInt8.self, repeating: 0, count: preExtSnapshotSize)

			"https://first.example/".withCString { cURL1 in
				"first.example".withCString { cCont1 in
					"First Legacy".withCString { cDesc1 in
						"https://second.example/".withCString { cURL2 in
							"second.example".withCString { cCont2 in
								"Second Legacy".withCString { cDesc2 in
									let idOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.candidate_id)!
									let urlOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.url)!
									let contOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.contents)!
									let descOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.description)!
									let fillOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.fill_into_edit)!
									let defOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_default)!
									let searchOff = MemoryLayout<ri_omnibar_candidate>.offset(of: \.is_search)!

									candBuf.storeBytes(of: UInt64(101), toByteOffset: idOff, as: UInt64.self)
									candBuf.storeBytes(of: cURL1, toByteOffset: urlOff, as: UnsafePointer<CChar>?.self)
									candBuf.storeBytes(of: cCont1, toByteOffset: contOff, as: UnsafePointer<CChar>?.self)
									candBuf.storeBytes(of: cDesc1, toByteOffset: descOff, as: UnsafePointer<CChar>?.self)
									candBuf.storeBytes(of: cURL1, toByteOffset: fillOff, as: UnsafePointer<CChar>?.self)
									candBuf.storeBytes(of: Int32(1), toByteOffset: defOff, as: Int32.self)
									candBuf.storeBytes(of: Int32(0), toByteOffset: searchOff, as: Int32.self)

									let cand2 = candBuf.advanced(by: preExtCandidateSize)
									cand2.storeBytes(of: UInt64(102), toByteOffset: idOff, as: UInt64.self)
									cand2.storeBytes(of: cURL2, toByteOffset: urlOff, as: UnsafePointer<CChar>?.self)
									cand2.storeBytes(of: cCont2, toByteOffset: contOff, as: UnsafePointer<CChar>?.self)
									cand2.storeBytes(of: cDesc2, toByteOffset: descOff, as: UnsafePointer<CChar>?.self)
									cand2.storeBytes(of: cURL2, toByteOffset: fillOff, as: UnsafePointer<CChar>?.self)
									cand2.storeBytes(of: Int32(0), toByteOffset: defOff, as: Int32.self)
									cand2.storeBytes(of: Int32(0), toByteOffset: searchOff, as: Int32.self)

									snapBuf.storeBytes(of: omnibarSession, toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.session)!, as: ri_handle.self)
									snapBuf.storeBytes(of: reqLegacy, toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.request_id)!, as: UInt64.self)
									snapBuf.storeBytes(of: UInt64(1), toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.generation)!, as: UInt64.self)
									snapBuf.storeBytes(
										of: candBuf.assumingMemoryBound(to: ri_omnibar_candidate.self),
										toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.candidates)!,
										as: UnsafePointer<ri_omnibar_candidate>?.self
									)
									snapBuf.storeBytes(of: 2, toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.count)!, as: Int.self)
									snapBuf.storeBytes(of: Int32(1), toByteOffset: MemoryLayout<ri_omnibar_snapshot>.offset(of: \.done)!, as: Int32.self)

									CommandBarMockSDK.omnibarCallback?(
										CommandBarMockSDK.omnibarContext,
										snapBuf.assumingMemoryBound(to: ri_omnibar_snapshot.self)
									)
								}
							}
						}
					}
				}
			}
			let nonActionLegacy = model.snapshot.suggestions.filter {
				if case .action = $0.kind { return false }
				return true
			}
			precondition(nonActionLegacy.count == 2,
			             "pre-extension 48-byte candidate stride must parse both candidates cleanly; got \(nonActionLegacy.count)")
			precondition(nonActionLegacy[0].title == "First Legacy"
				&& nonActionLegacy[1].title == "Second Legacy",
			             "pre-extension candidate stride must read second candidate at offsetof(inline_autocompletion) without corruption")

			// 2d. RI_FAVICON_CHANGED from an older engine whose struct_size ends at favicon_png_size (< sizeof(ri_event))
			// must still be accepted via field-offset check.
			var oldFavEvent = ri_event()
			oldFavEvent.struct_size = UInt32(MemoryLayout<ri_event>.offset(of: \.favicon_png_size)! + MemoryLayout<Int>.size)
			oldFavEvent.type = RI_FAVICON_CHANGED
			precondition(Int(oldFavEvent.struct_size) < MemoryLayout<ri_event>.size)
			precondition(SDKBridge.eventHasFaviconFields(oldFavEvent),
			             "older engine ri_event covering favicon_png_size must pass field-offset guard")
		}
	}

	static func testSpaceSelectionHighlightContrastAndInlineURLBarMetrics() {
		func contrastRatio(_ a: NSColor, _ b: NSColor) -> Double {
			let sa = a.usingColorSpace(.sRGB) ?? a
			let sb = b.usingColorSpace(.sRGB) ?? b
			let la = BrowserAppearance.relativeLuminance(
				r: Double(sa.redComponent),
				g: Double(sa.greenComponent),
				b: Double(sa.blueComponent)
			)
			let lb = BrowserAppearance.relativeLuminance(
				r: Double(sb.redComponent),
				g: Double(sb.greenComponent),
				b: Double(sb.blueComponent)
			)
			let hi = max(la, lb)
			let lo = min(la, lb)
			return (hi + 0.05) / (lo + 0.05)
		}

		let themes: [(String, SpaceTheme)] = [
			("Dark Purple", SpaceTheme(
				style: .solid,
				colors: [ThemePresetCatalog.rgba(hex: "483C55")],
				intensityFactor: 0.90,
				isVibrant: true,
				appearance: nil
			)),
			("Bright Yellow", SpaceTheme(
				style: .solid,
				colors: [ThemePresetCatalog.rgba(hex: "F5D547")],
				intensityFactor: 0.90,
				isVibrant: true,
				appearance: nil
			)),
			("Pastel Pink", SpaceTheme(
				style: .solid,
				colors: [ThemePresetCatalog.rgba(hex: "F2D8DF")],
				intensityFactor: 0.85,
				isVibrant: true,
				appearance: nil
			)),
			("Forest", .forest),
			("Ocean", .ocean),
			("Default", .default)
		]

		let darkColors = BrowserColors(isDark: true)
		let lightColors = BrowserColors(isDark: false)

		for (name, theme) in themes {
			let darkFill = darkColors.commandSelectionColor(for: theme).usingColorSpace(.sRGB)!
			let darkText = darkColors.commandSelectionTextColor(for: theme).usingColorSpace(.sRGB)!
			let darkHSL = BrowserAppearance.rgbToHSL(
				r: Double(darkFill.redComponent),
				g: Double(darkFill.greenComponent),
				b: Double(darkFill.blueComponent)
			)
			let darkContrast = contrastRatio(darkFill, darkText)
			precondition(darkContrast >= 4.5,
			             "dark selection text contrast for \(name) must be >= 4.5 (got \(darkContrast))")

			let lightFill = lightColors.commandSelectionColor(for: theme).usingColorSpace(.sRGB)!
			let lightText = lightColors.commandSelectionTextColor(for: theme).usingColorSpace(.sRGB)!
			let lightHSL = BrowserAppearance.rgbToHSL(
				r: Double(lightFill.redComponent),
				g: Double(lightFill.greenComponent),
				b: Double(lightFill.blueComponent)
			)
			let lightContrast = contrastRatio(lightFill, lightText)
			precondition(lightContrast >= 4.5,
			             "light selection text contrast for \(name) must be >= 4.5 (got \(lightContrast))")

			if theme.style != .default {
				let rep = BrowserAppearance.representativeThemeRGB(for: theme)!
				let srcHSL = BrowserAppearance.rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
				let darkHueDelta = min(abs(darkHSL.hue - srcHSL.hue), 1.0 - abs(darkHSL.hue - srcHSL.hue))
				let lightHueDelta = min(abs(lightHSL.hue - srcHSL.hue), 1.0 - abs(lightHSL.hue - srcHSL.hue))
				precondition(darkHueDelta <= 0.03 && lightHueDelta <= 0.03,
				             "selection highlight for \(name) must preserve Space hue")
				precondition(darkHSL.lightness >= 0.32 && darkHSL.lightness <= 0.46,
				             "dark selection for \(name) must lift lightness clearly above dark panel (got \(darkHSL.lightness))")
				precondition(darkHSL.saturation <= 0.40,
				             "dark selection saturation for \(name) must remain moderated (got \(darkHSL.saturation))")
				precondition(lightHSL.lightness >= 0.30 && lightHSL.lightness <= 0.52,
				             "light selection for \(name) must use a deeper crisp tone below light panel (got \(lightHSL.lightness))")
				precondition(lightHSL.saturation <= 0.52,
				             "light selection saturation for \(name) must remain moderated (got \(lightHSL.saturation))")
			}
		}

		let zeroIntensity = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "483C55")],
			intensityFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)
		precondition(darkColors.commandSelectionColor(for: zeroIntensity) == darkColors.commandSelection)
		precondition(lightColors.commandSelectionColor(for: zeroIntensity) == lightColors.commandSelection)

		precondition(SidebarInlineURLBarView.panelRadius == 14 &&
		             SidebarInlineURLBarView.panelBorderWidth == 1 &&
		             SidebarInlineURLBarView.compactEmptyWidth == 340 &&
		             SidebarInlineURLBarView.preferredWidth == 520 &&
		             SidebarInlineURLBarView.inputRowHeight == 46 &&
		             SidebarInlineURLBarView.inputTopPadding == 4 &&
		             SidebarInlineURLBarView.suggestionRowHeight == 44 &&
		             SidebarInlineURLBarView.suggestionRowOuterHeight == 46 &&
		             SidebarInlineURLBarView.listHorizontalPadding == 10 &&
		             SidebarInlineURLBarView.listTopPadding == 6 &&
		             SidebarInlineURLBarView.listBottomPadding == 10 &&
		             SidebarInlineURLBarView.faviconBadgeSize == 28 &&
		             SidebarInlineURLBarView.faviconBadgeCornerRadius == 7 &&
		             SidebarInlineURLBarView.inputFontSize == 14 &&
		             SidebarInlineURLBarView.suggestionFontSize == 14,
		             "inline URL bar constants must match original Arc popup proportions")
		let inputIconCenterX = SidebarInlineURLBarView.inputLeadingPadding + SidebarInlineURLBarView.faviconBadgeSize / 2
		let candidateBadgeCenterX = SidebarInlineURLBarView.listHorizontalPadding + SidebarInlineURLBarView.rowHorizontalPadding + SidebarInlineURLBarView.faviconBadgeSize / 2
		precondition(abs(inputIconCenterX - candidateBadgeCenterX) < 0.01,
		             "inline URL bar input favicon and candidate favicon badge must share exact horizontal centerline")
		let inputTextStartX = SidebarInlineURLBarView.inputLeadingPadding + SidebarInlineURLBarView.faviconBadgeSize + 8 + 2
		let candidateTextStartX = SidebarInlineURLBarView.listHorizontalPadding + SidebarInlineURLBarView.rowHorizontalPadding + SidebarInlineURLBarView.faviconBadgeSize + 10
		precondition(abs(inputTextStartX - candidateTextStartX) < 0.01,
		             "inline URL bar input text and candidate row text must align on the same leading vertical edge")

		let inlineBar = SidebarInlineURLBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let anchor = NSRect(x: 8, y: 700 - 41 - 36, width: 264, height: 36)
		inlineBar.show(value: "", theme: .default, anchorRect: anchor)
		let testFavicon = makeTestPNGImage(color: .systemBlue)
		let openTabSuggestion = CommandBarSuggestion(
			title: "Google",
			detail: "google.com",
			kind: .switchToTab(spaceName: nil),
			faviconKey: "https://google.com"
		)
		inlineBar.updateSuggestions([
			openTabSuggestion,
			CommandBarSuggestion(title: "YouTube", detail: "youtube.com", kind: .switchToTab(spaceName: nil))
		])
		inlineBar.setFavicon(testFavicon, for: "https://google.com")
		precondition(inlineBar.panelFrame.minX == 8 && inlineBar.panelFrame.maxY == anchor.maxY,
		             "inline URL bar popup must align flush with the URL pill left and top edges")
		precondition(abs(inlineBar.panelFrame.width - SidebarInlineURLBarView.compactEmptyWidth) < 0.01,
		             "empty inline URL bar popup must stay compact relative to the sidebar width")
		precondition(inlineBar.glass.blendingMode == .withinWindow && inlineBar.glass.state == .active,
		             "inline URL bar must use translucent within-window frosted glass")
		precondition(inlineBar.panelContent.layer?.borderWidth == 1.0 &&
		             inlineBar.panelContent.layer?.cornerRadius == 14.0,
		             "inline URL bar card must render 1pt hairline border and 14pt corner radius")
		let expectedHeight = SidebarInlineURLBarView.inputTopPadding
			+ SidebarInlineURLBarView.inputRowHeight
			+ SidebarInlineURLBarView.listTopPadding
			+ 2 * SidebarInlineURLBarView.suggestionRowOuterHeight
			+ SidebarInlineURLBarView.listBottomPadding
		precondition(abs(inlineBar.panelFrame.height - expectedHeight) < 0.01,
		             "inline URL bar panel height must match input row + spacing + suggestion rows + bottom padding")
		precondition(inlineBar.model.resolvedLeadingIcon == .symbol("magnifyingglass"),
		             "empty un-navigated inline URL bar must display magnifyingglass instead of row 0 favicon")
		inlineBar.model.moveSelection(by: 1)
		inlineBar.model.moveSelection(by: -1)
		if case .favicon(let leadingImage) = inlineBar.model.resolvedLeadingIcon {
			precondition(leadingImage === testFavicon,
			             "inline URL bar input leading icon must dynamically mirror highlighted suggestion favicon after explicit selection")
		} else {
			preconditionFailure("inline URL bar must keep dynamic leading favicon mirroring highlighted suggestion after explicit selection")
		}
		let inlineRow = CommandBarSuggestionRow(
			model: inlineBar.model,
			suggestion: openTabSuggestion,
			index: 0,
			showsSwitchToTabBadge: true
		)
		precondition(inlineRow.trailingBadgeText == "Switch to Tab" && inlineRow.showsArrowBadge,
		             "inline URL bar open tab rows must show Switch to Tab badge and arrow pill")

		inlineBar.show(value: "https://youtube.com", theme: .ocean, anchorRect: anchor)
		inlineBar.updateSuggestions([
			CommandBarSuggestion(title: "YouTube", detail: "youtube.com", kind: .web),
			CommandBarSuggestion(title: "Google", detail: "google.com", kind: .web)
		])
		precondition(abs(inlineBar.panelFrame.width - SidebarInlineURLBarView.preferredWidth) < 0.01,
		             "inline URL bar popup must expand to editing width when showing or typing a URL")
		inlineBar.dismiss()

		// Zero-query inline URL popup excludes sidebar action clutter while keeping commands searchable.
		precondition(BrowserSessionCoordinator.matchesBuiltInAction(query: "new fol", keywords: ["new", "folder", "create", "group"]),
		             "built-in actions must remain searchable when typing a query")
		precondition(BrowserSessionCoordinator.matchesBuiltInAction(query: "lib", keywords: ["open", "library", "media", "downloads", "archive"]),
		             "Open Library action must match query prefixes")
		precondition(!BrowserSessionCoordinator.matchesBuiltInAction(query: "a", keywords: ["archive"]),
		             "single-character queries must not flood suggestions with built-in actions")
		CommandBarMockSDK.reset()
		var zeroQueryAPI = CommandBarMockSDK.makeAPI()
		let zeroQueryStore = try! WorkspaceStore.inMemory()
		let zeroQueryProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let zeroQuerySpace = SpaceRecord(profileID: zeroQueryProfile.id, name: "Personal", sortOrder: 0)
		let tabA = SidebarItemRecord(
			profileID: zeroQueryProfile.id,
			spaceID: zeroQuerySpace.id,
			section: .today,
			kind: .tab,
			title: "Google",
			currentURL: "https://google.com",
			sortOrder: 0
		)
		let tabB = SidebarItemRecord(
			profileID: zeroQueryProfile.id,
			spaceID: zeroQuerySpace.id,
			section: .today,
			kind: .tab,
			title: "YouTube",
			currentURL: "https://youtube.com",
			sortOrder: 1
		)
		try! zeroQueryStore.applyImport(
			profiles: [zeroQueryProfile],
			spaces: [zeroQuerySpace],
			items: [tabA, tabB],
			setActiveSpaceID: zeroQuerySpace.id
		)
		withUnsafePointer(to: &zeroQueryAPI) { pointer in
			let zeroQueryCoord = BrowserSessionCoordinator(
				api: pointer,
				store: zeroQueryStore,
				showWindow: false
			)
			defer { zeroQueryCoord.stop() }
			zeroQueryCoord.sidebarOpenInlineURLBar()
			zeroQueryCoord.commandBarChanged("", cursorUTF8: 0)
			let inlineZeroQuery = zeroQueryCoord.layout.inlineURLBar.model.snapshot.suggestions
			precondition(inlineZeroQuery.count == 2 && inlineZeroQuery.allSatisfy {
				if case .switchToTab = $0.kind { return true }
				return false
			}, "empty inline URL bar popup must show open tabs without sidebar action clutter")
			zeroQueryCoord.commandBarChanged("new fol", cursorUTF8: 7)
			let inlineFiltered = zeroQueryCoord.layout.inlineURLBar.model.snapshot.suggestions
			precondition(inlineFiltered.contains { $0.title == "New Folder" },
			             "typing a command query in inline URL bar must still find built-in actions")
			zeroQueryCoord.commandBarDismiss()
		}
	}

	private static func makeTestPNGImage(color: NSColor) -> NSImage {
		NSImage(data: makeTestPNG(color: color))!
	}

	static func testCommandBarAndProfileFaviconIsolationLifecycleAndAsyncHistoryArchives() {
		CommandBarMockSDK.reset()
		let chatgptPNG = makeTestPNG(color: .systemGreen)
		let wavwonderPNG = makeTestPNG(color: .systemOrange)
		let workPNG = makeTestPNG(color: .systemPurple)
		let historyPNG = makeTestPNG(color: .systemRed)
		let archivePNG = makeTestPNG(color: .systemTeal)

		var api = CommandBarMockSDK.makeAPI()
		let store = try! WorkspaceStore.inMemory()

		let defaultProfile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let defaultSpace = SpaceRecord(profileID: defaultProfile.id, name: "Personal", sortOrder: 0)
		let workSpace = SpaceRecord(profileID: workProfile.id, name: "Work", sortOrder: 1)

		let chatgptTab = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: defaultSpace.id,
			section: .today,
			kind: .tab,
			title: "ChatGPT",
			currentURL: "https://chatgpt.com/",
			sortOrder: 0
		)
		let pinnedTab = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: defaultSpace.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/home",
			currentURL: "https://other.example/away",
			sortOrder: 0
		)
		let favTab = SidebarItemRecord(
			profileID: defaultProfile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			currentURL: nil,
			sortOrder: 0
		)
		let workSharedTab = SidebarItemRecord(
			profileID: workProfile.id,
			spaceID: workSpace.id,
			section: .today,
			kind: .tab,
			title: "Shared Work Portal",
			currentURL: "https://shared.example/app",
			sortOrder: 0
		)
		var seededDefaultSpace = defaultSpace
		seededDefaultSpace.activeItemID = chatgptTab.id
		try! store.applyImport(
			profiles: [defaultProfile, workProfile],
			spaces: [seededDefaultSpace, workSpace],
			items: [chatgptTab, pinnedTab, favTab, workSharedTab],
			setActiveSpaceID: seededDefaultSpace.id
		)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let defaultProfileHandle = coordinator.profileHandle(for: defaultProfile.id)!
			CommandBarMockSDK.emitProfileReady(profile: defaultProfileHandle)
			coordinator.openProfileIfNeeded(workProfile.id)
			let workProfileHandle = coordinator.profileHandle(for: workProfile.id)!
			CommandBarMockSDK.emitProfileReady(profile: workProfileHandle)

			// Seed ChatGPT's live favicon on the active tab.
			coordinator.activateItem(chatgptTab.id)
			let chatgptHandle = coordinator.liveHandle(for: chatgptTab.id)!
			CommandBarMockSDK.emitFavicon(
				chatgptPNG,
				profile: defaultProfileHandle,
				tab: chatgptHandle,
				iconURL: "https://chatgpt.com/favicon.ico"
			)
			let chatgptIcon = coordinator.faviconImage(for: chatgptTab.id)
			precondition(chatgptIcon != nil, "ChatGPT active tab must have a decoded favicon")

			// 1. Cmd+L initially shows ChatGPT favicon, but typing "wavwonder.com" MUST clear leading active favicon
			//    and row 0 non-switch candidate MUST NEVER inherit ChatGPT's favicon.
			coordinator.perform(.editLocation)
			let cmdModel = coordinator.layout.commandBar.model
			if case .favicon(let initialImg) = cmdModel.resolvedLeadingIcon {
				precondition(initialImg === chatgptIcon, "initial edit-location leading icon must show active tab favicon")
			} else {
				preconditionFailure("expected initial edit-location leading icon to be ChatGPT's favicon")
			}

			cmdModel.textChanged("wavwonder.com")
			precondition(cmdModel.favicon == nil, "typing a new query must clear the active tab's carried favicon")
			if case .favicon = cmdModel.resolvedLeadingIcon {
				preconditionFailure("leading icon must not keep active tab's favicon after user types a new query")
			}

			let wavQuery = CommandBarMockSDK.omnibarQueries.last!
			CommandBarMockSDK.emitOmnibarSnapshot(
				session: wavQuery.session,
				requestID: wavQuery.requestID,
				generation: 1,
				candidates: [
					(id: 1, url: "https://wavwonder.com/", contents: "wavwonder.com", description: "WavWonder", fillIntoEdit: "https://wavwonder.com/", isDefault: true, isSearch: false)
				],
				done: true
			)
			let wavKey = FaviconStore.canonicalURL("https://wavwonder.com/")!
			precondition(
				cmdModel.favicon(for: wavKey) == nil,
				"row 0 non-switch candidate wavwonder.com must never borrow active ChatGPT tab's favicon"
			)
			if case .favicon = cmdModel.resolvedLeadingIcon {
				preconditionFailure("leading icon for uncached wavwonder.com must fall back to globe, not ChatGPT's icon")
			}

			// 2. Async favicon lookup validation: stale query result is ignored; current query result is accepted.
			let wavFavQuery = CommandBarMockSDK.faviconQueries.last(where: { $0.pageURL == wavKey })
			precondition(wavFavQuery != nil, "Command Bar must issue async Chromium favicon lookup for wavwonder.com")

			// Advance query before stale wavwonder callback arrives.
			cmdModel.textChanged("shared.example")
			let sharedQuery = CommandBarMockSDK.omnibarQueries.last!
			CommandBarMockSDK.emitOmnibarSnapshot(
				session: sharedQuery.session,
				requestID: sharedQuery.requestID,
				generation: 1,
				candidates: [
					(id: 2, url: "https://shared.example/app", contents: "shared.example/app", description: "Shared Default", fillIntoEdit: "https://shared.example/app", isDefault: true, isSearch: false)
				],
				done: true
			)
			if let stale = wavFavQuery {
				CommandBarMockSDK.emitFaviconQueryResult(
					session: stale.session,
					requestID: stale.requestID,
					png: wavwonderPNG,
					iconURL: "https://wavwonder.com/favicon.ico"
				)
			}
			precondition(
				cmdModel.favicon(for: wavKey) == nil,
				"stale async favicon callback from an earlier query must be ignored"
			)

			// Verify cross-profile switchToTab candidate uses profile-scoped faviconKey and queries Work profile store only.
			let expectedWorkKey = BrowserSessionCoordinator.commandBarFaviconKey(
				for: "https://shared.example/app",
				itemProfileID: workProfile.id,
				activeProfileID: defaultProfile.id
			)!
			precondition(
				expectedWorkKey.hasPrefix("profile:\(workProfile.id.uuidString):"),
				"cross-profile switchToTab candidate must scope its faviconKey by profileID"
			)
			let workSession = CommandBarMockSDK.faviconSessionByProfile[workProfileHandle]!
			let defaultSession = CommandBarMockSDK.faviconSessionByProfile[defaultProfileHandle]!
			if let workFavReq = CommandBarMockSDK.faviconQueries.last(where: { $0.session == workSession && $0.pageURL == "https://shared.example/app" }) {
				CommandBarMockSDK.emitFaviconQueryResult(
					session: workFavReq.session,
					requestID: workFavReq.requestID,
					png: workPNG,
					iconURL: "https://shared.example/work.ico"
				)
			}
			precondition(
				cmdModel.favicon(for: expectedWorkKey) != nil,
				"Work profile async favicon must populate the cross-profile switchToTab row"
			)
			precondition(
				cmdModel.favicon(for: "https://shared.example/app") == nil,
				"Work profile favicon must never bleed into Default profile's candidate for the same URL"
			)
			coordinator.commandBarDismiss()

			// 3. Stale per-item favicon cleanup on unload, reset, re-anchor, cross-profile move, clearSiteData, clearHistory, stop.
			coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.ingest(
				wavwonderPNG,
				pageURL: "https://docs.example/home",
				iconURL: "https://docs.example/favicon.ico"
			)
			coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.ingest(
				chatgptPNG,
				pageURL: "https://other.example/away",
				iconURL: "https://other.example/favicon.ico"
			)
			coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.ingest(
				archivePNG,
				pageURL: "https://mail.example/",
				iconURL: "https://mail.example/favicon.ico"
			)
			let docsAnchorIcon = coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)!.image(forPageURL: "https://docs.example/home")!
			let awayIcon = coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)!.image(forPageURL: "https://other.example/away")!
			_ = coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)!.image(forPageURL: "https://mail.example/")!

			// Unload pinned tab navigated away -> clears awayIcon and resolves docsAnchorIcon from FaviconStore.
			coordinator.state.tabRuntime.mutateRuntime(forItemID: pinnedTab.id) { $0.liveFavicon = awayIcon }
			_ = coordinator.unloadPinnedOrFavoriteItem(pinnedTab.id)
			precondition(
				coordinator.faviconImage(for: pinnedTab.id) === docsAnchorIcon,
				"unloading a pinned tab must clear its navigated-away icon and re-hydrate its anchor icon"
			)

			// Re-anchor dormant pinned tab to uncached URL -> resolves nil for new URL.
			coordinator.setItemAnchorURL(pinnedTab.id, anchorURL: "https://brandnew.example/")
			precondition(
				coordinator.faviconImage(for: pinnedTab.id) == nil,
				"re-anchoring a dormant pinned tab to a new URL must clear its stale anchor favicon"
			)

			// Reset to anchor clears stale navigated-away icon.
			coordinator.state.updateItemInMemory(pinnedTab.id) { $0.currentURL = "https://other.example/away" }
			coordinator.resetItemToAnchor(pinnedTab.id)
			precondition(
				coordinator.faviconImage(for: pinnedTab.id) !== awayIcon,
				"resetItemToAnchor must clear the stale navigated-away favicon"
			)

			// Cross-profile favorite move isolates favicons by profile.
			coordinator.moveFavorite(favTab.id, toProfile: workProfile.id)
			precondition(
				coordinator.faviconImage(for: favTab.id) == nil,
				"moving a favorite cross-profile must clear the previous profile's per-item favicon"
			)

			// Cross-profile item move isolates favicons by profile.
			try! coordinator.moveItem(
				pinnedTab.id,
				toSection: .pinned,
				spaceID: workSpace.id,
				parentFolderID: nil,
				index: nil
			)
			precondition(
				coordinator.faviconImage(for: pinnedTab.id) == nil,
				"moving a tab cross-profile must clear the previous profile's per-item favicon"
			)

			// clearSiteData(origin:) clears origin from FaviconStore and matching per-item icons while preserving other origins.
			coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.ingest(
				wavwonderPNG,
				pageURL: "https://keep.example/page",
				iconURL: "https://keep.example/favicon.ico"
			)
			coordinator.clearSiteData(origin: "https://chatgpt.com/some/path")
			precondition(
				coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.image(forPageURL: "https://chatgpt.com/", allowOriginFallback: true) == nil,
				"clearSiteData must evict matching origin from FaviconStore"
			)
			precondition(
				coordinator.faviconImage(for: chatgptTab.id) == nil,
				"clearSiteData must clear per-item favicon for tabs on the cleared origin"
			)
			precondition(
				coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.image(forPageURL: "https://keep.example/page") != nil,
				"clearSiteData must not evict unrelated origins"
			)

			// 4. Async Chromium favicon lookup for History and Archives views.
			let historyModel = coordinator.historyViewModel
			historyModel.syncContext(profileID: defaultProfile.id, liveSupported: false)
			let histURL = "https://history-async.example/article"
			precondition(historyModel.cachedFavicon(for: histURL) == nil)
			historyModel.requestFaviconIfNeeded(for: histURL)
			let histReqCountBefore = CommandBarMockSDK.faviconQueries.filter { $0.session == defaultSession && $0.pageURL == histURL }.count
			precondition(histReqCountBefore == 1, "History view must trigger async Chromium favicon lookup on cache miss")
			historyModel.requestFaviconIfNeeded(for: histURL)
			precondition(
				CommandBarMockSDK.faviconQueries.filter { $0.session == defaultSession && $0.pageURL == histURL }.count == 1,
				"History view must deduplicate repeated async favicon requests"
			)
			let histReq = CommandBarMockSDK.faviconQueries.last(where: { $0.session == defaultSession && $0.pageURL == histURL })!
			CommandBarMockSDK.emitFaviconQueryResult(
				session: histReq.session,
				requestID: histReq.requestID,
				png: historyPNG,
				iconURL: "https://history-async.example/favicon.ico"
			)
			precondition(
				historyModel.cachedFavicon(for: histURL) != nil,
				"History view must display favicon once async Chromium lookup returns"
			)

			let sidebarModel = coordinator.sidebarView.model
			let archURL = "https://archive-async.example/page"
			precondition(sidebarModel.cachedFavicon(forURL: archURL) == nil)
			sidebarModel.requestFaviconIfNeeded(forURL: archURL)
			let archReq = CommandBarMockSDK.faviconQueries.last(where: { $0.session == defaultSession && $0.pageURL == archURL })
			precondition(archReq != nil, "Archives view must trigger async Chromium favicon lookup via SidebarViewModel")
			CommandBarMockSDK.emitFaviconQueryResult(
				session: archReq!.session,
				requestID: archReq!.requestID,
				png: archivePNG,
				iconURL: "https://archive-async.example/favicon.ico"
			)
			precondition(
				sidebarModel.cachedFavicon(forURL: archURL) != nil,
				"Archives view must resolve favicon once async Chromium lookup completes"
			)

			// clearHistory(for:) clears FaviconStore associations and invalidates History/Archives cached icons.
			coordinator.clearHistory(for: defaultProfile.id)
			precondition(
				coordinator.state.profileRuntime.faviconStore(forProfileID: defaultProfile.id)?.image(forPageURL: "https://keep.example/page") == nil,
				"clearHistory must clear FaviconStore cached associations for that profile"
			)
			precondition(
				historyModel.cachedFavicon(for: histURL) == nil && sidebarModel.cachedFavicon(forURL: archURL) == nil,
				"clearHistory must invalidate History and Archives view cached favicons"
			)

			// Teardown (stop) clears all live runtimes & favicon stores.
			coordinator.stop()
			precondition(
				coordinator.state.tabRuntime.allRuntimes.isEmpty
					&& coordinator.state.profileRuntime.allSessions.isEmpty,
				"stop() must clear all live tab runtimes and profile favicon stores on teardown"
			)
		}
	}
}

private enum CommandBarMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var omnibarCallback: ri_omnibar_callback?
	static var omnibarContext: UnsafeMutableRawPointer?
	static var faviconCallbacksBySession: [ri_handle: (callback: ri_favicon_callback?, context: UnsafeMutableRawPointer?)] = [:]
	static var faviconSessionByProfile: [ri_handle: ri_handle] = [:]
	static var faviconQueries: [(session: ri_handle, requestID: UInt64, pageURL: String)] = []
	static var nextHandle: ri_handle = 500
	static var omnibarQueries: [(session: ri_handle, requestID: UInt64, text: String)] = []
	static var acceptedCandidateIDs: [UInt64] = []
	static var createdTabURLs: [String] = []
	static var reportedCapabilities: UInt64? = nil

	static func reset() {
		callback = nil
		context = nil
		omnibarCallback = nil
		omnibarContext = nil
		faviconCallbacksBySession = [:]
		faviconSessionByProfile = [:]
		faviconQueries = []
		nextHandle = 500
		omnibarQueries = []
		acceptedCandidateIDs = []
		createdTabURLs = []
		reportedCapabilities = nil
	}

	static func emitFaviconQueryResult(
		session: ri_handle,
		requestID: UInt64,
		png: Data?,
		iconURL: String = ""
	) {
		guard let entry = faviconCallbacksBySession[session],
		      let cb = entry.callback else { return }
		iconURL.withCString { cIconURL in
			if let png, !png.isEmpty {
				png.withUnsafeBytes { bytes in
					var result = ri_favicon_result()
					result.struct_size = UInt32(MemoryLayout<ri_favicon_result>.size)
					result.session = session
					result.request_id = requestID
					result.found = 1
					result.icon_url = iconURL.isEmpty ? nil : cIconURL
					result.png = bytes.bindMemory(to: UInt8.self).baseAddress
					result.png_size = bytes.count
					withUnsafePointer(to: &result) { cb(entry.context, $0) }
				}
			} else {
				var result = ri_favicon_result()
				result.struct_size = UInt32(MemoryLayout<ri_favicon_result>.size)
				result.session = session
				result.request_id = requestID
				result.found = 0
				withUnsafePointer(to: &result) { cb(entry.context, $0) }
			}
		}
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitFavicon(_ data: Data, profile: ri_handle, tab: ri_handle, iconURL: String) {
		iconURL.withCString { cURL in
			data.withUnsafeBytes { bytes in
				var event = ri_event()
				event.struct_size = UInt32(MemoryLayout<ri_event>.size)
				event.type = RI_FAVICON_CHANGED
				event.profile = profile
				event.tab = tab
				event.url = iconURL.isEmpty ? nil : cURL
				event.favicon_png = bytes.bindMemory(to: UInt8.self).baseAddress
				event.favicon_png_size = bytes.count
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}
	}

	static func emitNavigationStarted(profile: ri_handle, tab: ri_handle, url: String) {
		url.withCString { cURL in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_NAVIGATION_STARTED
			event.profile = profile
			event.tab = tab
			event.url = cURL
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func emitOmnibarSnapshot(
		session: ri_handle,
		requestID: UInt64,
		generation: UInt64,
		candidates: [(id: UInt64, url: String, contents: String, description: String, fillIntoEdit: String, isDefault: Bool, isSearch: Bool)],
		done: Bool
	) {
		let cURLs = candidates.map { strdup($0.url) }
		let cContents = candidates.map { strdup($0.contents) }
		let cDescriptions = candidates.map { strdup($0.description) }
		let cFills = candidates.map { strdup($0.fillIntoEdit) }
		defer {
			for ptr in cURLs { free(ptr) }
			for ptr in cContents { free(ptr) }
			for ptr in cDescriptions { free(ptr) }
			for ptr in cFills { free(ptr) }
		}

		var rawCandidates: [ri_omnibar_candidate] = []
		for i in candidates.indices {
			var item = ri_omnibar_candidate()
			item.candidate_id = candidates[i].id
			item.url = UnsafePointer(cURLs[i])
			item.contents = UnsafePointer(cContents[i])
			item.description = UnsafePointer(cDescriptions[i])
			item.fill_into_edit = UnsafePointer(cFills[i])
			item.is_default = candidates[i].isDefault ? 1 : 0
			item.is_search = candidates[i].isSearch ? 1 : 0
			rawCandidates.append(item)
		}

		rawCandidates.withUnsafeBufferPointer { buffer in
			var snap = ri_omnibar_snapshot()
			snap.session = session
			snap.request_id = requestID
			snap.generation = generation
			snap.done = done ? 1 : 0
			snap.candidates = buffer.baseAddress
			snap.count = buffer.count
			snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
			snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
			withUnsafePointer(to: &snap) { omnibarCallback?(omnibarContext, $0) }
		}
	}

	static func emitOmnibarSnapshotWithMetadata(
		session: ri_handle,
		requestID: UInt64,
		generation: UInt64,
		candidates: [(
			id: UInt64,
			url: String,
			contents: String,
			description: String,
			fillIntoEdit: String,
			isDefault: Bool,
			isSearch: Bool,
			inlineAutocompletion: String,
			category: ri_omnibar_match_category
		)],
		done: Bool
	) {
		let cURLs = candidates.map { strdup($0.url) }
		let cContents = candidates.map { strdup($0.contents) }
		let cDescriptions = candidates.map { strdup($0.description) }
		let cFills = candidates.map { strdup($0.fillIntoEdit) }
		let cInlines = candidates.map { strdup($0.inlineAutocompletion) }
		defer {
			for ptr in cURLs { free(ptr) }
			for ptr in cContents { free(ptr) }
			for ptr in cDescriptions { free(ptr) }
			for ptr in cFills { free(ptr) }
			for ptr in cInlines { free(ptr) }
		}

		var rawCandidates: [ri_omnibar_candidate] = []
		for i in candidates.indices {
			var item = ri_omnibar_candidate()
			item.candidate_id = candidates[i].id
			item.url = UnsafePointer(cURLs[i])
			item.contents = UnsafePointer(cContents[i])
			item.description = UnsafePointer(cDescriptions[i])
			item.fill_into_edit = UnsafePointer(cFills[i])
			item.is_default = candidates[i].isDefault ? 1 : 0
			item.is_search = candidates[i].isSearch ? 1 : 0
			item.inline_autocompletion = UnsafePointer(cInlines[i])
			item.category = candidates[i].category
			rawCandidates.append(item)
		}

		rawCandidates.withUnsafeBufferPointer { buffer in
			var snap = ri_omnibar_snapshot()
			snap.session = session
			snap.request_id = requestID
			snap.generation = generation
			snap.done = done ? 1 : 0
			snap.candidates = buffer.baseAddress
			snap.count = buffer.count
			snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
			snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
			withUnsafePointer(to: &snap) { omnibarCallback?(omnibarContext, $0) }
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		if CommandBarMockSDK.reportedCapabilities != nil {
			api.get_info = { outInfo in
				guard let outInfo, Int(outInfo.pointee.struct_size) >= MemoryLayout<ri_sdk_info>.size else {
					return RI_INVALID_ARGUMENT
				}
				outInfo.pointee.api_version = RI_API_VERSION_2
				outInfo.pointee.capabilities = CommandBarMockSDK.reportedCapabilities ?? 0
				return RI_OK
			}
		}
		api.set_event_callback = { callback, context in
			CommandBarMockSDK.callback = callback
			CommandBarMockSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, out in
			let handle = CommandBarMockSDK.nextHandle
			CommandBarMockSDK.nextHandle += 1
			out?.pointee = handle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, callback, context, out in
			CommandBarMockSDK.omnibarCallback = callback
			CommandBarMockSDK.omnibarContext = context
			let handle = CommandBarMockSDK.nextHandle
			CommandBarMockSDK.nextHandle += 1
			out?.pointee = handle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.omnibar_query = { session, requestID, text, _, _ in
			let queryText = text.map { String(cString: $0) } ?? ""
			CommandBarMockSDK.omnibarQueries.append((session, requestID, queryText))
			return RI_OK
		}
		api.omnibar_accept = { _, _, candidateID, targetTab, outTab in
			CommandBarMockSDK.acceptedCandidateIDs.append(candidateID)
			if targetTab == 0 {
				let handle = CommandBarMockSDK.nextHandle
				CommandBarMockSDK.nextHandle += 1
				outTab?.pointee = handle
			} else {
				outTab?.pointee = targetTab
			}
			return RI_OK
		}
		api.favicon_open = { profile, callback, context, out in
			let handle = CommandBarMockSDK.nextHandle
			CommandBarMockSDK.nextHandle += 1
			CommandBarMockSDK.faviconSessionByProfile[profile] = handle
			CommandBarMockSDK.faviconCallbacksBySession[handle] = (callback, context)
			out?.pointee = handle
			return RI_OK
		}
		api.favicon_close = { session in
			CommandBarMockSDK.faviconCallbacksBySession.removeValue(forKey: session)
			return RI_OK
		}
		api.favicon_query = { session, requestID, pageURL in
			let url = pageURL.map { String(cString: $0) } ?? ""
			CommandBarMockSDK.faviconQueries.append((session, requestID, url))
			return RI_OK
		}
		api.tab_create = { _, url, out in
			if let url {
				CommandBarMockSDK.createdTabURLs.append(String(cString: url))
			}
			let handle = CommandBarMockSDK.nextHandle
			CommandBarMockSDK.nextHandle += 1
			out?.pointee = handle
			return RI_OK
		}
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		api.tab_navigate = { _, _ in RI_OK }
		return api
	}
}
