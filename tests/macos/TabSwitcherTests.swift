import AppKit
import Foundation

enum TabSwitcherTests {
	static func runAll() {
		testMRUHistoryOrderingNavigationCloseCapAndSplitDeduplication()
		testPerSpaceMRUIsolationForSharedFavorites()
		testControllerQuickTapAlternationWithoutHUDFlash()
		testControllerHoldRevealCyclingWrapAroundEscapeAndMouseInteraction()
		testHUDGeometryAppKitClickHoverDarkAutoThemeAndSplitPlaceholders()
		testPreviewCacheLRUAndOffMainThreadCGImageSourceDecoding()
		testCoordinatorCtrlTabEndToEndSemantics()
		testMissedFlagsChangedUnwedgingAndCtrlGraveBackwardStepping()
		testThumbnailCapturePrioritySyncCompletionScaleAndZoomInvalidation()
		testFallbackActivationsRecordMRUInDeleteFolderMoveFavoriteAndUndo()
	}

	private final class FakeTimer: TabSwitcherTimer {
		let fireAt: TimeInterval
		var handler: (() -> Void)?
		var isInvalidated = false

		init(fireAt: TimeInterval, handler: @escaping () -> Void) {
			self.fireAt = fireAt
			self.handler = handler
		}

		func invalidate() {
			isInvalidated = true
			handler = nil
		}
	}

	private final class FakeClock {
		private(set) var now: TimeInterval = 0
		private var timers: [FakeTimer] = []

		func schedule(delay: TimeInterval, handler: @escaping () -> Void) -> TabSwitcherTimer {
			let timer = FakeTimer(fireAt: now + delay, handler: handler)
			timers.append(timer)
			return timer
		}

		func advance(by delta: TimeInterval) {
			now += max(0, delta)
			while true {
				let readyIndices = timers.indices.filter { !timers[$0].isInvalidated && timers[$0].fireAt <= now + 1e-9 }
				guard let nextIdx = readyIndices.min(by: { timers[$0].fireAt < timers[$1].fireAt }) else {
					break
				}
				let timer = timers.remove(at: nextIdx)
				let callback = timer.handler
				timer.invalidate()
				callback?()
			}
		}

		var activeTimerCount: Int {
			timers.filter { !$0.isInvalidated }.count
		}
	}

	private static func makeKeyEvent(
		_ chars: String,
		modifiers: NSEvent.ModifierFlags,
		keyCode: UInt16
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: chars,
			charactersIgnoringModifiers: chars,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	private static func makeFlagsChangedEvent(modifiers: NSEvent.ModifierFlags, keyCode: UInt16 = 59) -> NSEvent {
		NSEvent.keyEvent(
			with: .flagsChanged,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "",
			charactersIgnoringModifiers: "",
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	private static func makePNG(width: Int, height: Int, color: NSColor) -> Data {
		let bitmap = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: width,
			pixelsHigh: height,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		let resolved = BrowserAppearance.resolveDeviceRGB(color)
		for y in 0..<height {
			for x in 0..<width {
				bitmap.setColor(resolved, atX: x, y: y)
			}
		}
		return bitmap.representation(using: .png, properties: [:])!
	}

	private static func makeSwitcherItem(_ title: String, id: UUID = UUID()) -> TabSwitcherItem {
		TabSwitcherItem(
			id: id,
			title: title,
			urlString: "https://example.com/\(title.lowercased())",
			favicon: nil,
			thumbnail: nil,
			pageThemeColor: nil,
			isLive: true,
			isSleeping: false,
			splitGroupID: nil,
			splitOrientation: nil,
			splitPanes: []
		)
	}

	// MARK: - 1. MRU History

	private static func testMRUHistoryOrderingNavigationCloseCapAndSplitDeduplication() {
		let profileID = UUID()
		let spaceID = UUID()
		let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

		func makeTab(_ index: Int, splitGroupID: UUID? = nil, splitOrder: Int? = nil) -> SidebarItemRecord {
			SidebarItemRecord(
				profileID: profileID,
				spaceID: spaceID,
				parentFolderID: nil,
				section: .today,
				kind: .tab,
				title: "Tab \(index)",
				anchorURL: nil,
				currentURL: "https://example.com/\(index)",
				sortOrder: index,
				createdAt: baseDate.addingTimeInterval(TimeInterval(index)),
				lastActiveAt: baseDate.addingTimeInterval(TimeInterval(index)),
				splitGroupID: splitGroupID,
				splitOrder: splitOrder
			)
		}

		let tabs = (0..<6).map { makeTab($0) }
		let history = TabMRUHistory()

		for tab in tabs {
			history.recordActivation(tab.id, in: spaceID)
		}
		let resolved = history.resolveRecentTabs(
			in: spaceID,
			availableTabs: tabs,
			activeItemID: tabs[5].id,
			liveTabIDs: Set(tabs.map(\.id)),
			maxCount: 5
		)
		precondition(resolved.map(\.id) == [tabs[5].id, tabs[4].id, tabs[3].id, tabs[2].id, tabs[1].id],
		             "MRU list must keep newest-first order capped at 5 items")

		// Active navigation maintains head; background navigation must not steal index 0.
		history.recordNavigation(tabs[0].id, in: spaceID, isActive: false)
		history.recordNavigation(tabs[5].id, in: spaceID, isActive: true)
		let afterNav = history.resolveRecentTabs(
			in: spaceID,
			availableTabs: tabs,
			activeItemID: tabs[5].id,
			liveTabIDs: Set(tabs.map(\.id)),
			maxCount: 5
		)
		precondition(afterNav.first?.id == tabs[5].id, "background navigation must not displace the active tab")

		// Removing a closed tab removes it cleanly from MRU candidates.
		history.remove(tabs[4].id)
		let remainingTabs = tabs.filter { $0.id != tabs[4].id }
		let afterClose = history.resolveRecentTabs(
			in: spaceID,
			availableTabs: remainingTabs,
			activeItemID: tabs[5].id,
			liveTabIDs: Set(remainingTabs.map(\.id)),
			maxCount: 5
		)
		precondition(afterClose.map(\.id) == [tabs[5].id, tabs[3].id, tabs[2].id, tabs[1].id, tabs[0].id],
		             "closing a tab must remove it from MRU order cleanly")

		// Split-group deduplication keeps only the most recently active pane of a split group.
		let groupID = UUID()
		let splitA = makeTab(10, splitGroupID: groupID, splitOrder: 0)
		let splitB = makeTab(11, splitGroupID: groupID, splitOrder: 1)
		let regularC = makeTab(12)
		let splitHistory = TabMRUHistory()
		splitHistory.recordActivation(regularC.id, in: spaceID)
		splitHistory.recordActivation(splitA.id, in: spaceID)
		splitHistory.recordActivation(splitB.id, in: spaceID)
		let deduped = splitHistory.resolveRecentTabs(
			in: spaceID,
			availableTabs: [splitA, splitB, regularC],
			activeItemID: splitB.id,
			liveTabIDs: [splitA.id, splitB.id, regularC.id],
			maxCount: 5
		)
		precondition(deduped.map(\.id) == [splitB.id, regularC.id],
		             "split siblings must deduplicate into one tile represented by the most recently active pane")
	}

	private static func testPerSpaceMRUIsolationForSharedFavorites() {
		let profileID = UUID()
		let spaceA = UUID()
		let spaceB = UUID()
		let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

		let fav = SidebarItemRecord(
			profileID: profileID,
			spaceID: nil,
			parentFolderID: nil,
			section: .favorite,
			kind: .tab,
			title: "Mail",
			anchorURL: "https://mail.example/",
			currentURL: "https://mail.example/",
			sortOrder: 0,
			createdAt: baseDate,
			lastActiveAt: baseDate
		)
		func makeTab(_ title: String, spaceID: UUID, order: Int) -> SidebarItemRecord {
			SidebarItemRecord(
				profileID: profileID,
				spaceID: spaceID,
				parentFolderID: nil,
				section: .today,
				kind: .tab,
				title: title,
				anchorURL: nil,
				currentURL: "https://\(title.lowercased()).example/",
				sortOrder: order,
				createdAt: baseDate.addingTimeInterval(TimeInterval(order)),
				lastActiveAt: baseDate.addingTimeInterval(TimeInterval(order))
			)
		}

		let a1 = makeTab("A1", spaceID: spaceA, order: 0)
		let b1 = makeTab("B1", spaceID: spaceB, order: 0)
		let b2 = makeTab("B2", spaceID: spaceB, order: 1)
		let b3 = makeTab("B3", spaceID: spaceB, order: 2)

		let history = TabMRUHistory()
		history.recordActivation(fav.id, in: spaceB)
		history.recordActivation(b1.id, in: spaceB)
		history.recordActivation(b2.id, in: spaceB)
		history.recordActivation(b3.id, in: spaceB)

		// Visiting the shared Favorite in Space A must NOT reorder Space B's MRU list.
		history.recordActivation(a1.id, in: spaceA)
		history.recordActivation(fav.id, in: spaceA)

		let resolvedB = history.resolveRecentTabs(
			in: spaceB,
			availableTabs: [fav, b1, b2, b3],
			activeItemID: b3.id,
			liveTabIDs: [fav.id, b1.id, b2.id, b3.id],
			maxCount: 5
		)
		precondition(
			resolvedB.map(\.id) == [b3.id, b2.id, b1.id, fav.id],
			"visiting a Favorite in Space A must not displace Space B's MRU order"
		)

		let resolvedA = history.resolveRecentTabs(
			in: spaceA,
			availableTabs: [fav, a1],
			activeItemID: fav.id,
			liveTabIDs: [fav.id, a1.id],
			maxCount: 5
		)
		precondition(resolvedA.map(\.id) == [fav.id, a1.id],
		             "Space A must still record the Favorite at the head of its own MRU")
	}

	// MARK: - 2. Quick-Tap Alternation Without HUD Flash

	private static func testControllerQuickTapAlternationWithoutHUDFlash() {
		let clock = FakeClock()
		let controller = TabSwitcherController(
			revealDelay: 0.14,
			scheduleTimer: { delay, handler in clock.schedule(delay: delay, handler: handler) },
			isControlKeyPressed: { true }
		)

		let tabA = makeSwitcherItem("A")
		let tabB = makeSwitcherItem("B")
		let tabC = makeSwitcherItem("C")
		var mruOrder = [tabA, tabB, tabC]
		var hudVisibleTransitions = 0
		var committedIDs: [UUID] = []

		controller.onStateChanged = {
			if controller.isHUDVisible {
				hudVisibleTransitions += 1
			}
		}
		controller.onCommit = { targetID in
			committedIDs.append(targetID)
			if let idx = mruOrder.firstIndex(where: { $0.id == targetID }) {
				let item = mruOrder.remove(at: idx)
				mruOrder.insert(item, at: 0)
			}
		}

		// Quick tap 1: A -> B before reveal delay (50ms < 140ms).
		precondition(controller.handleTabPress(backward: false, makeItems: { mruOrder }))
		precondition(controller.isActive && !controller.isHUDVisible && controller.selectedIndex == 1)
		clock.advance(by: 0.05)
		precondition(!controller.isHUDVisible, "HUD must not reveal before revealDelay")
		let firstCommit = controller.commitSelection()
		precondition(firstCommit == tabB.id)
		precondition(!controller.isActive && !controller.isHUDVisible && !controller.didRevealHUDInLastSession)
		precondition(hudVisibleTransitions == 0, "quick tap must never flash the HUD")
		precondition(clock.activeTimerCount == 0, "commit must invalidate pending reveal timer")

		// Advance past original reveal delay to confirm cancelled timer never fires.
		clock.advance(by: 0.50)
		precondition(hudVisibleTransitions == 0 && !controller.isHUDVisible)

		// Quick tap 2: B -> A
		precondition(controller.handleTabPress(backward: false, makeItems: { mruOrder }))
		clock.advance(by: 0.04)
		precondition(controller.commitSelection() == tabA.id)

		// Quick tap 3: A -> B
		precondition(controller.handleTabPress(backward: false, makeItems: { mruOrder }))
		clock.advance(by: 0.04)
		precondition(controller.commitSelection() == tabB.id)

		precondition(committedIDs == [tabB.id, tabA.id, tabB.id],
		             "repeated quick taps must alternate cleanly between last two MRU tabs")
		precondition(hudVisibleTransitions == 0, "repeated quick taps must never flash the HUD")
	}

	// MARK: - 3. Hold Reveal, Cycling, Wrap-Around, Escape, Mouse

	private static func testControllerHoldRevealCyclingWrapAroundEscapeAndMouseInteraction() {
		let clock = FakeClock()
		let controller = TabSwitcherController(
			revealDelay: 0.14,
			scheduleTimer: { delay, handler in clock.schedule(delay: delay, handler: handler) },
			isControlKeyPressed: { true }
		)

		let items = (0..<5).map { makeSwitcherItem("Tab \($0)") }
		var committed: [UUID] = []
		var cancelCount = 0
		controller.onCommit = { committed.append($0) }
		controller.onCancel = { cancelCount += 1 }

		// Hold Ctrl+Tab until reveal delay expires.
		precondition(controller.handleTabPress(backward: false, makeItems: { items }))
		precondition(controller.isActive && !controller.isHUDVisible && controller.selectedIndex == 1)
		clock.advance(by: 0.10)
		precondition(!controller.isHUDVisible)
		clock.advance(by: 0.05)
		precondition(controller.isHUDVisible && controller.didRevealHUDInLastSession && controller.selectedIndex == 1)

		// Forward Tab cycling with wrap-around: 1 -> 2 -> 3 -> 4 -> 0 -> 1.
		for expected in [2, 3, 4, 0, 1] {
			precondition(controller.handleTabPress(backward: false, makeItems: { items }))
			precondition(controller.selectedIndex == expected)
		}

		// Shift+Tab backward cycling with wrap-around: 1 -> 0 -> 4.
		precondition(controller.handleTabPress(backward: true, makeItems: { items }))
		precondition(controller.selectedIndex == 0)
		precondition(controller.handleTabPress(backward: true, makeItems: { items }))
		precondition(controller.selectedIndex == 4)

		// Arrow keys cycle with wrap-around: Right -> 0, Left -> 4.
		precondition(controller.stepSelection(delta: 1) && controller.selectedIndex == 0)
		precondition(controller.stepSelection(delta: -1) && controller.selectedIndex == 4)

		// Mouse hover selects index 2, then Escape cancels without committing.
		controller.hoverTile(at: 2)
		precondition(controller.selectedIndex == 2)
		controller.cancel()
		precondition(!controller.isActive && !controller.isHUDVisible && committed.isEmpty && cancelCount == 1)
		precondition(controller.commitSelection() == nil, "commit after cancel must be a no-op")

		// Second Tab press BEFORE reveal delay immediately reveals HUD and advances to index 2.
		precondition(controller.handleTabPress(backward: false, makeItems: { items }))
		precondition(!controller.isHUDVisible && controller.selectedIndex == 1)
		precondition(controller.handleTabPress(backward: false, makeItems: { items }))
		precondition(controller.isHUDVisible && controller.selectedIndex == 2,
		             "a second Tab press while holding Ctrl must reveal the HUD immediately")
		precondition(controller.commitSelection() == items[2].id)
		precondition(committed == [items[2].id])

		// Initial Ctrl+Shift+Tab starts at last MRU item (index 4).
		precondition(controller.handleTabPress(backward: true, makeItems: { items }))
		precondition(controller.selectedIndex == 4)
		clock.advance(by: 0.14)
		precondition(controller.isHUDVisible)
		// Clicking tile 3 commits index 3 immediately.
		precondition(controller.commitSelection(at: 3) == items[3].id)
		precondition(committed == [items[2].id, items[3].id])
	}

	// MARK: - 4. HUD Geometry, AppKit Click/Hover, Dark Auto Theme & Split Placeholders

	private static func testHUDGeometryAppKitClickHoverDarkAutoThemeAndSplitPlaceholders() {
		let hud = TabSwitcherHUDView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
		let items5 = (0..<5).map { makeSwitcherItem("Page \($0)") }

		hud.update(items: items5, selectedIndex: 1, theme: .forest, visible: true)
		precondition(!hud.isHidden)
		// 16*2 + 5*180 + 4*2 = 940pt width; 16*2 + (12 + 104 + 12 + 18 + 12) = 190pt height.
		precondition(abs(hud.panelFrame.width - 940) < 0.5,
		             "5-tile HUD width must match Arc reference (940pt), got \(hud.panelFrame.width)")
		precondition(abs(hud.panelFrame.height - 190) < 0.5,
		             "5-tile HUD height must match Arc reference (190pt), got \(hud.panelFrame.height)")
		precondition(abs(hud.panelFrame.midX - 720) <= 1.0 && abs(hud.panelFrame.midY - 450) <= 1.0,
		             "HUD panel must be centered horizontally and vertically")
		precondition(abs(hud.model.metrics.thumbnailWidth - 156) < 0.5 && abs(hud.model.metrics.thumbnailHeight - 104) < 0.5,
		             "thumbnail card must preserve 156x104 (3:2) geometry")

		// Narrow window (620pt min width) scales 5 tiles cleanly inside bounds.
		hud.frame = NSRect(x: 0, y: 0, width: 620, height: 420)
		hud.layoutSubtreeIfNeeded()
		precondition(hud.panelFrame.width <= 620 - 48 + 0.5 && hud.panelFrame.minX >= 20,
		             "narrow window HUD must scale inside window bounds with horizontal margins")

		// Restore full width for AppKit click & hover hit-testing.
		hud.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
		hud.update(items: [], selectedIndex: 0, theme: .forest, visible: false)
		var pointer = NSPoint(x: 500, y: 400)
		hud.model.currentMouseLocation = { pointer }
		var hoveredIndices: [Int] = []
		var selectedClicks: [Int] = []
		var outsideClicks = 0
		hud.onHoverTile = { idx in
			hoveredIndices.append(idx)
			// Simulate coordinator syncTabSwitcherHUD calling update() on every hover change.
			hud.update(items: items5, selectedIndex: idx, theme: .forest, visible: true)
		}
		hud.onSelectTile = { selectedClicks.append($0) }
		hud.onOutsideClick = { outsideClicks += 1 }

		hud.update(items: items5, selectedIndex: 1, theme: .forest, visible: true)
		hud.recordKeyboardSelectionChange()

		// Stationary pointer under newly shown HUD must not hijack keyboard selection.
		let tile3Rect = hud.tileFrame(at: 3)!
		let tile3Center = NSPoint(x: tile3Rect.midX, y: tile3Rect.midY)
		let stationaryMove = NSEvent.mouseEvent(
			with: .mouseMoved,
			location: tile3Center,
			modifierFlags: .control,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			eventNumber: 1,
			clickCount: 0,
			pressure: 0
		)!
		hud.mouseMoved(with: stationaryMove)
		precondition(hoveredIndices.isEmpty, "stationary cursor under newly shown HUD must not hijack keyboard selection")

		// Moving smoothly across adjacent tiles 0 -> 1 -> 2 -> 3 -> 4 must NEVER drop hover selection
		// even though each hover calls hud.update(...).
		for idx in [0, 1, 2, 3, 4] {
			let rect = hud.tileFrame(at: idx)!
			let center = NSPoint(x: rect.midX, y: rect.midY)
			pointer = NSPoint(x: pointer.x + 1.0, y: pointer.y) // < 1.5pt step — proves update() did NOT re-arm guard!
			if idx == 0 {
				pointer = NSPoint(x: 510, y: 400) // initial movement breaks the keyboard guard
			}
			let moveEvent = NSEvent.mouseEvent(
				with: .mouseMoved,
				location: center,
				modifierFlags: .control,
				timestamp: 0,
				windowNumber: 0,
				context: nil,
				eventNumber: idx + 2,
				clickCount: 0,
				pressure: 0
			)!
			hud.mouseMoved(with: moveEvent)
		}
		precondition(hoveredIndices == [0, 1, 2, 3, 4],
		             "moving smoothly across adjacent tiles must never drop hover selection (got \(hoveredIndices))")

		// Explicit keyboard step re-arms stationary pointer guard.
		hud.recordKeyboardSelectionChange()
		hud.update(items: items5, selectedIndex: 2, theme: .forest, visible: true)
		hud.mouseMoved(with: stationaryMove)
		precondition(hoveredIndices == [0, 1, 2, 3, 4],
		             "stationary cursor after keyboard step must not hijack selection")

		// Control+LeftClick on tile 2 commits immediately in AppKit mouseDown.
		let tile2Rect = hud.tileFrame(at: 2)!
		let ctrlClickTile2 = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: tile2Rect.midX, y: tile2Rect.midY),
			modifierFlags: .control,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			eventNumber: 10,
			clickCount: 1,
			pressure: 1.0
		)!
		hud.mouseDown(with: ctrlClickTile2)
		precondition(selectedClicks == [2], "Control+LeftClick on a HUD tile must commit immediately")

		// Clicking inside HUD padding outside any tile does not dismiss or select.
		let paddingClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: hud.panelFrame.minX + 4, y: hud.panelFrame.midY),
			modifierFlags: .control,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			eventNumber: 11,
			clickCount: 1,
			pressure: 1.0
		)!
		hud.mouseDown(with: paddingClick)
		precondition(selectedClicks == [2] && outsideClicks == 0)

		// Clicking outside panelFrame invokes onOutsideClick.
		let outsideClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: 10, y: 10),
			modifierFlags: .control,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			eventNumber: 12,
			clickCount: 1,
			pressure: 1.0
		)!
		hud.mouseDown(with: outsideClick)
		precondition(outsideClicks == 1, "clicking outside panelFrame must trigger outside-click cancellation")

		// Chrome overlay HUD must follow Axis 1 resolved chrome appearance (chromeUsesDarkAppearance),
		// keeping Light Mode chrome light for Auto dark-surface Space themes and honoring explicit Space appearance.
		let darkAutoTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.06, green: 0.09, blue: 0.16, alpha: 1.0)],
			intensityFactor: 0.9,
			isVibrant: false,
			appearance: nil
		)
		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!
		hud.model.colors = BrowserColors(isDark: false)
		hud.model.theme = darkAutoTheme
		precondition(
			hud.model.isDarkSurface == BrowserAppearance.chromeUsesDarkAppearance(for: darkAutoTheme, effectiveAppearance: lightAppearance)
				&& !hud.model.isDarkSurface,
			"dark Auto Space theme in Light Mode must derive isDarkSurface from chromeUsesDarkAppearance (light)"
		)

		let explicitDarkTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)],
			appearance: "dark"
		)
		hud.model.colors = BrowserColors(isDark: false)
		hud.model.theme = explicitDarkTheme
		precondition(
			hud.model.isDarkSurface == BrowserAppearance.chromeUsesDarkAppearance(for: explicitDarkTheme, effectiveAppearance: lightAppearance)
				&& hud.model.isDarkSurface,
			"explicit Dark Space theme in Light Mode must resolve dark HUD surface"
		)

		let explicitLightTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.06, green: 0.09, blue: 0.16, alpha: 1.0)],
			appearance: "light"
		)
		hud.model.colors = BrowserColors(isDark: true)
		hud.model.theme = explicitLightTheme
		precondition(
			hud.model.isDarkSurface == BrowserAppearance.chromeUsesDarkAppearance(for: explicitLightTheme, effectiveAppearance: darkAppearance)
				&& !hud.model.isDarkSurface,
			"explicit Light Space theme in Dark Mode must resolve light HUD surface"
		)

		// Narrow split-view placeholder cards must scale badge/icon cleanly without clipping.
		let splitPaneSizes: [CGSize] = [
			CGSize(width: 77.5, height: 104), // 2-pane horizontal split
			CGSize(width: 51.3, height: 104), // 3-pane horizontal split
			CGSize(width: 156, height: 34),   // 3-pane vertical split
			CGSize(width: 26, height: 53)     // narrow-window 3-pane split
		]
		for paneSize in splitPaneSizes {
			let layout = TabSwitcherHUDMetrics.placeholderLayout(for: paneSize)
			precondition(layout.badgeSize < paneSize.width && layout.badgeSize < paneSize.height,
			             "split placeholder badge (\(layout.badgeSize)) must fit inside \(paneSize) without clipping")
			precondition(layout.iconSize < layout.badgeSize,
			             "split placeholder icon must fit cleanly inside badge")
			if paneSize.width < 68 || paneSize.height < 62 {
				precondition(!layout.showsHostLabel,
				             "narrow or short split placeholder (\(paneSize)) must omit host label to avoid clipping")
			}
		}

		hud.update(items: [], selectedIndex: 0, theme: .forest, visible: false)
		precondition(hud.isHidden && hud.panelFrame == .zero)
	}

	// MARK: - 5. Preview Cache & Off-Main-Thread CGImageSource Decoding

	private static func testPreviewCacheLRUAndOffMainThreadCGImageSourceDecoding() {
		let cache = TabPreviewCache(capacity: 3)
		let ids = (0..<4).map { _ in UUID() }
		let samplePNG = makePNG(width: 640, height: 480, color: .systemTeal)

		// Decode off the main thread via ImageIO / CGImageSourceCreateWithData.
		let decodedSemaphore = DispatchSemaphore(value: 0)
		var decodedCGImage: CGImage?
		DispatchQueue.global(qos: .userInitiated).async {
			decodedCGImage = TabPreviewCache.makeThumbnailCGImage(fromPNGData: samplePNG)
			decodedSemaphore.signal()
		}
		precondition(decodedSemaphore.wait(timeout: .now() + 2.0) == .success)
		precondition(decodedCGImage != nil, "CGImageSource decoding must succeed off the main thread")
		if let cg = decodedCGImage {
			precondition(cg.width == 312 && cg.height == 208,
			             "CGImageSource thumbnail must produce exact 312x208 pixel dimensions (got \(cg.width)x\(cg.height))")
		}

		let thumb = TabPreviewCache.makeThumbnail(fromPNGData: samplePNG)
		precondition(thumb != nil, "valid PNG must decode into a 3:2 preview thumbnail")
		if let thumb {
			precondition(abs(thumb.size.width - 156) < 0.5 && abs(thumb.size.height - 104) < 0.5,
			             "downscaled thumbnail point size must match 156x104 (2x 312x208)")
			cache.store(thumb, for: ids[0], url: "https://a.test")
			cache.store(thumb, for: ids[1], url: "https://b.test")
			cache.store(thumb, for: ids[2], url: "https://c.test")
			// Touch ids[0] so ids[1] becomes least recently used.
			cache.store(thumb, for: ids[0], url: "https://a.test")
			cache.store(thumb, for: ids[3], url: "https://d.test")
			precondition(cache.count == 3)
			precondition(cache.image(for: ids[1]) == nil, "LRU cache must evict least recently used item")
			precondition(cache.image(for: ids[0]) != nil && cache.image(for: ids[2]) != nil && cache.image(for: ids[3]) != nil)
			cache.remove(ids[2])
			precondition(cache.image(for: ids[2]) == nil && cache.count == 2)
		}
	}

	// MARK: - 6. Full Coordinator + ArcWindow + ArcLayoutContainerView Integration

	private enum MockSwitcherSDK {
		static var callback: ri_event_callback?
		static var context: UnsafeMutableRawPointer?
		static var nextHandle: ri_handle = 100
		static var nextProfileHandle: ri_handle = 1
		static var attached: ri_handle = 0
		static var liveHandles: Set<ri_handle> = []
		static var inFlightCaptureByTab: [ri_handle: (requestID: UInt64, callback: ri_capture_callback?, context: UnsafeMutableRawPointer?)] = [:]
		static var captureEventLog: [String] = []
		static var capturedScaleFactors: [Double] = []
		static var completeCaptureSynchronously = false
		static var syncCapturePNG = Data([0x89, 0x50, 0x4E, 0x47])

		static func reset() {
			callback = nil
			context = nil
			nextHandle = 100
			nextProfileHandle = 1
			attached = 0
			liveHandles.removeAll()
			inFlightCaptureByTab.removeAll()
			captureEventLog.removeAll()
			capturedScaleFactors.removeAll()
			completeCaptureSynchronously = false
		}

		static func emit(_ type: ri_event_type, profile: ri_handle = 1, tab: ri_handle = 0, relatedTab: ri_handle = 0, url: String? = nil, code: Int32 = 0, progress: Double = 0) {
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = type
			event.profile = profile
			event.tab = tab
			event.related_tab = relatedTab
			event.code = code
			event.progress = progress
			if let url {
				url.withCString { cstr in
					event.url = cstr
					withUnsafePointer(to: &event) { callback?(context, $0) }
				}
			} else {
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
		}

		@discardableResult
		static func openPopupTab(url: String, background: Bool = false) -> ri_handle {
			let handle = nextHandle
			nextHandle += 1
			liveHandles.insert(handle)
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_POPUP_CREATED
			event.profile = 1
			event.related_tab = handle
			event.boolean_flag = background ? 1 : 0
			url.withCString { cstr in
				event.url = cstr
				withUnsafePointer(to: &event) { callback?(context, $0) }
			}
			return handle
		}

		static func makeAPI() -> ri_api_v2 {
			var api = ri_api_v2()
			api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
			api.api_version = RI_API_VERSION_2
			api.get_info = { out in
				guard let out else { return RI_INVALID_ARGUMENT }
				out.pointee.capabilities = UInt64(RI_CAP_PAGE_CAPTURE)
				return RI_OK
			}
			api.set_event_callback = { cb, ctx in
				MockSwitcherSDK.callback = cb
				MockSwitcherSDK.context = ctx
				return RI_OK
			}
			api.profile_open = { _, out in
				let h = MockSwitcherSDK.nextProfileHandle
				MockSwitcherSDK.nextProfileHandle += 1
				out?.pointee = h
				return RI_OK
			}
			api.profile_close = { _ in RI_OK }
			api.omnibar_open = { _, _, _, out in
				out?.pointee = 10
				return RI_OK
			}
			api.omnibar_query = { _, _, _, _, _ in RI_OK }
			api.omnibar_accept = { _, _, _, _, _ in RI_OK }
			api.omnibar_cancel = { _ in RI_OK }
			api.omnibar_close = { _ in RI_OK }
			api.tab_create = { _, _, out in
				let h = MockSwitcherSDK.nextHandle
				MockSwitcherSDK.nextHandle += 1
				MockSwitcherSDK.liveHandles.insert(h)
				out?.pointee = h
				return RI_OK
			}
			api.tab_attach = { h, _ in
				MockSwitcherSDK.attached = h
				return RI_OK
			}
			api.tab_detach = { h in
				if MockSwitcherSDK.attached == h { MockSwitcherSDK.attached = 0 }
				return RI_OK
			}
			api.tab_set_visible = { _, _ in RI_OK }
			api.tab_focus = { _ in RI_OK }
			api.tab_resign_focus = { _ in RI_OK }
			api.tab_navigate = { _, _ in RI_OK }
			api.tab_set_zoom = { _, _ in RI_OK }
			api.tab_capture_page = { tab, reqID, opts, cb, ctx in
				if MockSwitcherSDK.inFlightCaptureByTab[tab] != nil {
					MockSwitcherSDK.captureEventLog.append("busy:\(reqID)")
					return RI_BUSY
				}
				if let opts {
					MockSwitcherSDK.capturedScaleFactors.append(opts.pointee.device_scale_factor)
				}
				MockSwitcherSDK.captureEventLog.append("start:\(reqID)")
				if MockSwitcherSDK.completeCaptureSynchronously {
					var result = ri_capture_result()
					result.struct_size = UInt32(MemoryLayout<ri_capture_result>.size)
					result.tab = tab
					result.request_id = reqID
					result.status = RI_OK
					result.pixel_width = 16
					result.pixel_height = 16
					MockSwitcherSDK.syncCapturePNG.withUnsafeBytes { raw in
						result.png = raw.baseAddress?.assumingMemoryBound(to: UInt8.self)
						result.png_size = raw.count
						withUnsafePointer(to: &result) { cb?(ctx, $0) }
					}
					return RI_OK
				}
				MockSwitcherSDK.inFlightCaptureByTab[tab] = (reqID, cb, ctx)
				return RI_OK
			}
			api.tab_cancel_capture = { tab, reqID in
				MockSwitcherSDK.captureEventLog.append("cancel:\(reqID)")
				if let existing = MockSwitcherSDK.inFlightCaptureByTab[tab],
				   reqID == 0 || existing.requestID == reqID {
					MockSwitcherSDK.inFlightCaptureByTab.removeValue(forKey: tab)
				}
				return RI_OK
			}
			api.tab_close = { h in
				MockSwitcherSDK.liveHandles.remove(h)
				MockSwitcherSDK.inFlightCaptureByTab.removeValue(forKey: h)
				if MockSwitcherSDK.attached == h { MockSwitcherSDK.attached = 0 }
				return RI_OK
			}
			return api
		}
	}

	private static func testCoordinatorCtrlTabEndToEndSemantics() {
		MockSwitcherSDK.reset()
		let clock = FakeClock()
		let suiteName = "com.riarc.tests.tabswitcher.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		var api = MockSwitcherSDK.makeAPI()

		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				tabSwitcherRevealDelay: 0.14,
				tabSwitcherTimerScheduler: { delay, handler in clock.schedule(delay: delay, handler: handler) },
				tabSwitcherControlKeyPressed: { true }
			)
			defer { coordinator.stop() }
			coordinator.window.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 820), display: false)
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
			coordinator.layout.layoutSubtreeIfNeeded()

			MockSwitcherSDK.emit(RI_PROFILE_READY)

			// Open 6 tabs: T0, T1, T2, T3, T4, T5.
			var tabIDs: [UUID] = []
			var handlesByID: [UUID: ri_handle] = [:]
			for i in 0..<6 {
				let handle = MockSwitcherSDK.openPopupTab(url: "https://site\(i).example.com")
				let itemID = coordinator.state.tabRuntime.itemID(forHandle: handle)!
				tabIDs.append(itemID)
				handlesByID[itemID] = handle
			}
			// Explicit activation order: T0 -> T2 -> T4 -> T1 -> T5 (active = T5, MRU = [T5, T1, T4, T2, T0]).
			for idx in [0, 2, 4, 1, 5] {
				coordinator.activateItem(tabIDs[idx])
			}
			precondition(coordinator.activeItem?.id == tabIDs[5])

			let ctrlTab = makeKeyEvent("\t", modifiers: .control, keyCode: 48)
			let ctrlShiftTab = makeKeyEvent("\t", modifiers: [.control, .shift], keyCode: 48)
			let ctrlRight = makeKeyEvent("", modifiers: [.control, .numericPad], keyCode: 124)
			let ctrlLeft = makeKeyEvent("", modifiers: [.control, .numericPad], keyCode: 123)
			let escEvent = makeKeyEvent("\u{1B}", modifiers: [], keyCode: 53)
			let ctrlReleased = makeFlagsChangedEvent(modifiers: [])

			// 1. Quick tap Ctrl+Tab: switches T5 -> T1 immediately without showing HUD.
			coordinator.window.sendEvent(ctrlTab)
			precondition(coordinator.tabSwitcherController.isActive)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden, "HUD must remain hidden during quick tap")
			clock.advance(by: 0.05)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden)
			coordinator.window.sendEvent(ctrlReleased)
			precondition(!coordinator.tabSwitcherController.isActive)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden)
			precondition(!coordinator.tabSwitcherController.didRevealHUDInLastSession)
			precondition(coordinator.activeItem?.id == tabIDs[1],
			             "quick tap Ctrl+Tab must switch to previous MRU tab T1")

			// 2. Second quick tap Ctrl+Tab: alternates cleanly back T1 -> T5 without HUD flash.
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.04)
			coordinator.window.sendEvent(ctrlReleased)
			precondition(coordinator.activeItem?.id == tabIDs[5],
			             "repeated quick tap Ctrl+Tab must alternate back to T5")
			precondition(!coordinator.tabSwitcherController.didRevealHUDInLastSession)

			// 3. Hold Ctrl+Tab past reveal delay: HUD appears with 5 MRU tiles [T5, T1, T4, T2, T0].
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.14)
			precondition(!coordinator.layout.tabSwitcherHUD.isHidden, "HUD must appear after reveal delay")
			precondition(coordinator.tabSwitcherController.items.map(\.id) == [tabIDs[5], tabIDs[1], tabIDs[4], tabIDs[2], tabIDs[0]],
			             "HUD must show top 5 tabs in true MRU order")
			precondition(coordinator.tabSwitcherController.selectedIndex == 1)

			// Cycle forward with Tab -> index 2 (T4), Right -> index 3 (T2), Left -> index 2 (T4), Shift+Tab -> index 1 (T1), Tab -> index 2 (T4).
			coordinator.window.sendEvent(ctrlTab)
			precondition(coordinator.tabSwitcherController.selectedIndex == 2)
			coordinator.window.sendEvent(ctrlRight)
			precondition(coordinator.tabSwitcherController.selectedIndex == 3)
			coordinator.window.sendEvent(ctrlLeft)
			precondition(coordinator.tabSwitcherController.selectedIndex == 2)
			coordinator.window.sendEvent(ctrlShiftTab)
			precondition(coordinator.tabSwitcherController.selectedIndex == 1)
			coordinator.window.sendEvent(ctrlTab)
			precondition(coordinator.tabSwitcherController.selectedIndex == 2)

			// Release Ctrl -> commits T4 and hides HUD.
			coordinator.window.sendEvent(ctrlReleased)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden)
			precondition(!coordinator.tabSwitcherController.isActive)
			precondition(coordinator.activeItem?.id == tabIDs[4], "Ctrl release must commit highlighted tab T4")

			// 4. Hold Ctrl+Tab -> Escape cancels without switching; subsequent Ctrl release is a no-op.
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.14)
			precondition(!coordinator.layout.tabSwitcherHUD.isHidden)
			coordinator.window.sendEvent(escEvent)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden && !coordinator.tabSwitcherController.isActive)
			precondition(coordinator.activeItem?.id == tabIDs[4], "Escape must cancel without switching")
			coordinator.window.sendEvent(ctrlReleased)
			precondition(coordinator.activeItem?.id == tabIDs[4])

			// 5. Window resign key cancels HUD cleanly so it never gets stuck.
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.14)
			precondition(!coordinator.layout.tabSwitcherHUD.isHidden)
			coordinator.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: coordinator.window))
			precondition(coordinator.layout.tabSwitcherHUD.isHidden && !coordinator.tabSwitcherController.isActive,
			             "windowDidResignKey must dismiss the HUD cleanly")
			precondition(coordinator.activeItem?.id == tabIDs[4])

			// 6. App deactivation notification cancels HUD cleanly so it never gets stuck.
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.14)
			precondition(!coordinator.layout.tabSwitcherHUD.isHidden)
			NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
			precondition(coordinator.layout.tabSwitcherHUD.isHidden && !coordinator.tabSwitcherController.isActive,
			             "didResignActiveNotification must dismiss the HUD cleanly")

			// 7. Navigation on active tab invalidates cached preview and maintains MRU head; close removes tab from MRU.
			let thumb = TabPreviewCache.makeThumbnail(fromPNGData: makePNG(width: 320, height: 240, color: .systemOrange))!
			coordinator.tabPreviewCache.store(thumb, for: tabIDs[4], url: "https://site4.example.com")
			precondition(coordinator.tabPreviewCache.image(for: tabIDs[4]) != nil)
			MockSwitcherSDK.emit(RI_NAVIGATION_FINISHED, tab: handlesByID[tabIDs[4]]!, url: "https://site4.example.com/updated", code: 0)
			precondition(coordinator.tabPreviewCache.image(for: tabIDs[4]) == nil,
			             "navigating to a new URL must invalidate stale cached preview thumbnail")
			let activeSpaceID = coordinator.activeSpace!.id
			precondition(coordinator.tabMRUHistory.orderedIDs(for: activeSpaceID).first == tabIDs[4])

			// Close T5 (the second MRU item); next quick tap should jump to T1 instead of closed T5.
			coordinator.closeItem(tabIDs[5])
			precondition(!coordinator.tabMRUHistory.orderedIDs(for: activeSpaceID).contains(tabIDs[5]))
			coordinator.window.sendEvent(ctrlTab)
			coordinator.window.sendEvent(ctrlReleased)
			precondition(coordinator.activeItem?.id == tabIDs[1],
			             "after closing T5, quick tap from T4 must jump to next MRU tab T1")

			// 8. Split view tabs deduplicate into one split tile with 2 panes.
			coordinator.activateItem(tabIDs[1])
			let splitCreated = coordinator.createNewSplitPane()
			precondition(splitCreated != nil)
			let splitPartnerID = splitCreated!.id
			coordinator.activateItem(tabIDs[4])
			coordinator.window.sendEvent(ctrlTab)
			clock.advance(by: 0.14)
			let splitTile = coordinator.tabSwitcherController.items.first { $0.splitGroupID != nil }
			precondition(splitTile != nil && splitTile!.isSplit && splitTile!.splitPanes.count == 2,
			             "split view group must render as a single split switcher tile with 2 panes")
			let splitMatches = coordinator.tabSwitcherController.items.filter { $0.id == tabIDs[1] || $0.id == splitPartnerID }
			precondition(splitMatches.count == 1, "split siblings must not appear as duplicate switcher tiles")
			coordinator.cancelTabSwitcher()

			// 9. Respect custom shortcut unbinding of tabSwitcherForward.
			prefs.setCustomShortcut(.unassigned, for: "tabSwitcherForward")
			coordinator.window.sendEvent(ctrlTab)
			precondition(!coordinator.tabSwitcherController.isActive,
			             "unassigned tabSwitcherForward preference must stop Ctrl+Tab from activating switcher")
		}
	}

	// MARK: - 7. Missed flagsChanged Un-Wedging & Ctrl+` Backward Stepping

	private static func testMissedFlagsChangedUnwedgingAndCtrlGraveBackwardStepping() {
		MockSwitcherSDK.reset()
		let clock = FakeClock()
		var controlHeld = true
		let suiteName = "com.riarc.tests.tabswitcher.unwedge.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		var api = MockSwitcherSDK.makeAPI()

		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false,
				preferences: prefs,
				tabSwitcherRevealDelay: 0.14,
				tabSwitcherTimerScheduler: { delay, handler in clock.schedule(delay: delay, handler: handler) },
				tabSwitcherControlKeyPressed: { controlHeld }
			)
			defer { coordinator.stop() }
			MockSwitcherSDK.emit(RI_PROFILE_READY)

			var tabIDs: [UUID] = []
			for i in 0..<4 {
				let handle = MockSwitcherSDK.openPopupTab(url: "https://unwedge\(i).example.com")
				tabIDs.append(coordinator.state.tabRuntime.itemID(forHandle: handle)!)
			}
			// Activation order: T0 -> T1 -> T2 -> T3 (MRU = [T3, T2, T1, T0]).
			for id in tabIDs {
				coordinator.activateItem(id)
			}

			let ctrlTab = makeKeyEvent("\t", modifiers: .control, keyCode: 48)
			let ctrlGrave = makeKeyEvent("`", modifiers: .control, keyCode: 50)
			let plainA = makeKeyEvent("a", modifiers: [], keyCode: 0)

			// 1. Ctrl+` while inactive is NOT intercepted (preserves web app shortcuts like terminal toggle).
			precondition(!coordinator.handleTabSwitcherEvent(ctrlGrave),
			             "Ctrl+` must not intercept when switcher is inactive")

			// 2. Missed flagsChanged BEFORE reveal timer fires: Control released before 140ms -> timer commits instead of wedging HUD open.
			controlHeld = true
			coordinator.window.sendEvent(ctrlTab)
			precondition(coordinator.tabSwitcherController.isActive && !coordinator.tabSwitcherController.isHUDVisible)
			controlHeld = false
			clock.advance(by: 0.14)
			precondition(!coordinator.tabSwitcherController.isActive && coordinator.layout.tabSwitcherHUD.isHidden,
			             "revealHUDIfStillActive must commit instead of showing HUD if Control is no longer pressed")
			precondition(coordinator.activeItem?.id == tabIDs[2],
			             "missed flagsChanged commit must still switch to previous MRU tab T2")

			// 3. Ctrl+` while HUD is active steps backward with wrap-around matching macOS Cmd+Tab.
			// Current MRU = [T2, T3, T1, T0].
			controlHeld = true
			coordinator.window.sendEvent(ctrlTab) // selects index 1 (T3)
			clock.advance(by: 0.14)
			precondition(!coordinator.layout.tabSwitcherHUD.isHidden && coordinator.tabSwitcherController.selectedIndex == 1)
			precondition(coordinator.handleTabSwitcherEvent(ctrlGrave))
			precondition(coordinator.tabSwitcherController.selectedIndex == 0,
			             "Ctrl+` must step backward from index 1 to 0")
			precondition(coordinator.handleTabSwitcherEvent(ctrlGrave))
			precondition(coordinator.tabSwitcherController.selectedIndex == 3,
			             "Ctrl+` must wrap backward from index 0 to last tile (index 3, T0)")

			// 4. Missed flagsChanged WHILE HUD is open: any non-control keyDown commits and returns false (passes through).
			let handled = coordinator.handleTabSwitcherEvent(plainA)
			precondition(!handled, "non-control keyDown after missed flagsChanged must return false so key passes through")
			precondition(!coordinator.tabSwitcherController.isActive && coordinator.layout.tabSwitcherHUD.isHidden,
			             "non-control keyDown must immediately dismiss HUD instead of leaving it wedged")
			precondition(coordinator.activeItem?.id == tabIDs[0],
			             "un-wedging on non-control keyDown must commit highlighted tab T0")
		}
	}

	// MARK: - 8. Thumbnail Capture Priority, Sync Completion, Scale Factor & Zoom Invalidation

	private static func testThumbnailCapturePrioritySyncCompletionScaleAndZoomInvalidation() {
		MockSwitcherSDK.reset()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		var api = MockSwitcherSDK.makeAPI()

		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false
			)
			defer { coordinator.stop() }
			MockSwitcherSDK.emit(RI_PROFILE_READY)

			let handle = MockSwitcherSDK.openPopupTab(url: "https://capture.example.com")
			let itemID = coordinator.state.tabRuntime.itemID(forHandle: handle)!
			coordinator.activateItem(itemID)

			// 1. Background thumbnail capture uses window.backingScaleFactor and tracks requestID per tab.
			coordinator.captureActiveTabThumbnailIfNeeded(forceRefresh: true, requireVisibleWindow: false)
			let expectedScale = Double(coordinator.window.backingScaleFactor > 0 ? coordinator.window.backingScaleFactor : 1.0)
			precondition(MockSwitcherSDK.capturedScaleFactors.first == expectedScale,
			             "thumbnail capture must use window.backingScaleFactor (\(expectedScale)), got \(MockSwitcherSDK.capturedScaleFactors)")
			guard let bgRequestID = coordinator.state.tabRuntime.runtime(forHandle: handle)?.backgroundThumbnailCaptureRequestID else {
				preconditionFailure("in-flight background thumbnail requestID must be tracked per tab")
			}

			// 2. User-triggered Page Capture cancels the in-flight background thumbnail first, preventing RI_BUSY.
			let userCapture = coordinator.captureActiveTabPage(.viewport)
			precondition(userCapture.status == RI_OK,
			             "user-triggered Page Capture must cancel background thumbnail first to prevent RI_BUSY (got \(userCapture.status.rawValue))")
			precondition(coordinator.state.tabRuntime.runtime(forHandle: handle)?.backgroundThumbnailCaptureRequestID == nil)
			precondition(MockSwitcherSDK.captureEventLog == ["start:\(bgRequestID)", "cancel:\(bgRequestID)", "start:\(userCapture.requestID)"],
			             "expected cancel before user capture start, got \(MockSwitcherSDK.captureEventLog)")
			precondition(coordinator.state.isCapturingPage,
			             "async in-flight user capture must mark isCapturingPage true")

			// Complete the async user capture cleanly.
			if let pending = MockSwitcherSDK.inFlightCaptureByTab.removeValue(forKey: handle) {
				var cResult = ri_capture_result()
				cResult.struct_size = UInt32(MemoryLayout<ri_capture_result>.size)
				cResult.tab = handle
				cResult.request_id = pending.requestID
				cResult.status = RI_OK
				MockSwitcherSDK.syncCapturePNG.withUnsafeBytes { raw in
					cResult.png = raw.baseAddress?.assumingMemoryBound(to: UInt8.self)
					cResult.png_size = raw.count
					withUnsafePointer(to: &cResult) { pending.callback?(pending.context, $0) }
				}
			}
			precondition(!coordinator.state.isCapturingPage && coordinator.activeUserCaptureRequestIDs.isEmpty)

			// 3. Synchronous user capture completion must NEVER leave state.isCapturingPage stuck true.
			MockSwitcherSDK.completeCaptureSynchronously = true
			var syncCallbackCount = 0
			let syncResult = coordinator.captureActiveTabPage(.viewport) { result in
				syncCallbackCount += 1
				precondition(result.isSuccess)
			}
			precondition(syncResult.status == RI_OK && syncCallbackCount == 1)
			precondition(!coordinator.state.isCapturingPage && coordinator.activeUserCaptureRequestIDs.isEmpty,
			             "synchronous capture completion must not leave activeUserCaptureRequestIDs populated or isCapturingPage stuck true")
			MockSwitcherSDK.completeCaptureSynchronously = false

			// 4. Page zoom changes (both RI_ZOOM_CHANGED and setZoomActiveTab) invalidate cached thumbnails.
			let sampleThumb = TabPreviewCache.makeThumbnail(fromPNGData: makePNG(width: 320, height: 240, color: .systemBlue))!
			coordinator.tabPreviewCache.store(sampleThumb, for: itemID, url: "https://capture.example.com")
			precondition(coordinator.tabPreviewCache.image(for: itemID) != nil)
			MockSwitcherSDK.emit(RI_ZOOM_CHANGED, tab: handle, progress: 1.25)
			precondition(coordinator.tabPreviewCache.image(for: itemID) == nil,
			             "RI_ZOOM_CHANGED must invalidate cached tab preview thumbnail")

			coordinator.tabPreviewCache.store(sampleThumb, for: itemID, url: "https://capture.example.com")
			coordinator.setZoomActiveTab(1.5)
			precondition(coordinator.tabPreviewCache.image(for: itemID) == nil,
			             "setZoomActiveTab must invalidate cached tab preview thumbnail")
		}
	}

	// MARK: - 9. Fallback Activations Record MRU (deleteFolder, moveFavoriteToProfile, applyMoveUndoRedo)

	private static func testFallbackActivationsRecordMRUInDeleteFolderMoveFavoriteAndUndo() {
		MockSwitcherSDK.reset()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		var api = MockSwitcherSDK.makeAPI()

		withUnsafePointer(to: &api) { apiPtr in
			let coordinator = BrowserSessionCoordinator(
				api: apiPtr,
				store: store,
				showWindow: false
			)
			defer { coordinator.stop() }
			MockSwitcherSDK.emit(RI_PROFILE_READY)

			let spaceA = coordinator.activeSpace!

			// 1. deleteFolder fallback activation records nextLive in Space MRU and purges deleted descendants.
			let folder = try! coordinator.createFolder(title: "Docs", spaceID: spaceA.id)
			let hFallback = MockSwitcherSDK.openPopupTab(url: "https://fallback.example.com")
			let fallbackID = coordinator.state.tabRuntime.itemID(forHandle: hFallback)!
			let hInFolder = MockSwitcherSDK.openPopupTab(url: "https://infolder.example.com")
			let inFolderID = coordinator.state.tabRuntime.itemID(forHandle: hInFolder)!
			coordinator.pinItem(inFolderID, parentFolderID: folder.id, index: 0)
			coordinator.activateItem(inFolderID)
			precondition(coordinator.activeItem?.id == inFolderID)

			// Clear Space MRU to verify deleteFolder explicitly records the fallback activation.
			coordinator.tabMRUHistory.removeAll()
			coordinator.deleteFolder(folder.id)
			precondition(coordinator.activeItem?.id == fallbackID,
			             "deleting folder containing active tab must fall back to remaining live tab")
			precondition(coordinator.tabMRUHistory.orderedIDs(for: spaceA.id).first == fallbackID,
			             "deleteFolder fallback activation must record nextLive in Space MRU")
			precondition(!coordinator.tabMRUHistory.orderedIDs(for: spaceA.id).contains(inFolderID),
			             "deleteFolder must remove deleted folder descendants from MRU")

			// 2. moveFavoriteToProfile fallback activation records nextLive in Space MRU.
			let profileB = try! coordinator.createProfile(name: "Work")
			let hFav = MockSwitcherSDK.openPopupTab(url: "https://fav.example.com")
			let favID = coordinator.state.tabRuntime.itemID(forHandle: hFav)!
			coordinator.promoteToFavorite(favID, index: 0)
			coordinator.activateItem(favID)
			precondition(coordinator.activeItem?.id == favID)

			coordinator.tabMRUHistory.removeAll()
			coordinator.moveFavorite(favID, toProfile: profileB.id)
			precondition(coordinator.activeItem?.id == fallbackID,
			             "moving active Favorite to another profile must fall back to remaining live tab")
			precondition(coordinator.tabMRUHistory.orderedIDs(for: spaceA.id).first == fallbackID,
			             "moveFavoriteToProfile fallback activation must record nextLive in Space MRU")

			// 3. applyMoveUndoRedo records restored active item in Space MRU.
			coordinator.pinItem(fallbackID, parentFolderID: nil, index: 0)
			precondition(coordinator.undoStack.canUndo)
			coordinator.tabMRUHistory.removeAll()
			precondition(coordinator.undoWorkspaceAction())
			precondition(coordinator.activeItem?.id == fallbackID)
			precondition(coordinator.tabMRUHistory.orderedIDs(for: spaceA.id).first == fallbackID,
			             "applyMoveUndoRedo must record active item in Space MRU")
		}
	}
}
