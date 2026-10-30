import AppKit
import SwiftUI

final class MockCommandBarDelegate: CommandBarDelegate {
	var submittedText: String?
	var submittedNewTab: Bool?
	var dismissed = false
	var changedText: String?
	var cursorUTF8: Int?
	func commandBarChanged(_ text: String, cursorUTF8: Int) {
		changedText = text
		self.cursorUTF8 = cursorUTF8
	}

	func commandBarSubmit(_ text: String, newTab: Bool) {
		submittedText = text
		submittedNewTab = newTab
	}

	func commandBarDismiss() {
		dismissed = true
	}
}

final class MockSidebarActionDelegate: SidebarActionDelegate {
	var lastAction: String?
	var selectedTab: Int?
	var closedTab: Int?
	var movedTab: ri_handle?
	var moveBefore: ri_handle?

	func sidebarAction(_ action: String) {
		lastAction = action
	}

	func sidebarSelectTab(_ index: Int) {
		selectedTab = index
	}

	func sidebarCloseTab(_ index: Int) {
		closedTab = index
	}

	func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?) {
		movedTab = handle
		moveBefore = next
	}
}

@main
struct LayoutTests {
	static func main() {
		_ = NSApplication.shared

		testSidebarPresentation()
		testExplicitSidebarCollapse()
		testPointerTracker()
		testTabSelection()
		testClosingTabs()
		testFailedTabClose()
		testTabReordering()
		testFaviconDelivery()
		testFaviconStore()
		testFaviconQuery()
		testNavigationState()
		testLayoutContainer()
		testStageTransition()
		testContentStageBounds()
		testCommandBar()
		testSidebarHeader()
		testTrafficLightAlignment()
		testSidebarTabList()
		testSidebarDrops()
		testAppearanceAdaptation()

		print("All native client layout, interaction, and component tests passed cleanly.")
	}

	static func testSidebarPresentation() {
		var presentation = SidebarPresentation()

		// Clamping minimum and maximum widths
		presentation.resize(to: 50)
		precondition(presentation.width == SidebarPresentation.minimumWidth, "width must clamp to minimum")
		presentation.resize(to: 1200)
		precondition(presentation.width == SidebarPresentation.maximumWidth, "width must clamp to maximum")

		// Empty window invariant: floating sidebar MUST remain visible when there is no active tab
		presentation.pinned = false
		presentation.hasActiveTab = false
		precondition(presentation.visible, "empty windows must keep the floating sidebar visible")

		// Active tab present: floating sidebar hides until hovered
		presentation.hasActiveTab = true
		presentation.hovered = false
		precondition(!presentation.visible, "floating sidebar with active tab must hide when not hovered")

		presentation.hovered = true
		precondition(presentation.visible, "floating sidebar must be visible when hovered")

		// Resizing interaction keeps sidebar visible
		presentation.hovered = false
		presentation.interacting = true
		precondition(presentation.visible, "resizing interaction must keep sidebar visible")
	}

	static func testPointerTracker() {
		var tracker = SidebarPointerTracker()

		// Direct collision at window edge (x <= 4)
		precondition(tracker.shouldReveal(x: 2, timestamp: 1.0), "hitting window left edge must trigger reveal")

		// Fast movement towards left edge (e.g. from x=30 to x=8 in 0.05s -> velocity = 440 pt/s)
		tracker.reset()
		_ = tracker.shouldReveal(x: 30, timestamp: 1.0)
		precondition(tracker.shouldReveal(x: 8, timestamp: 1.05), "fast swipe towards left edge must trigger reveal")

		// Slow movement (velocity < 250 pt/s) must not trigger reveal
		tracker.reset()
		_ = tracker.shouldReveal(x: 30, timestamp: 2.0)
		precondition(!tracker.shouldReveal(x: 25, timestamp: 2.10), "slow drift must not trigger reveal")

		// Moving away from edge must not trigger reveal
		tracker.reset()
		_ = tracker.shouldReveal(x: 10, timestamp: 3.0)
		precondition(!tracker.shouldReveal(x: 25, timestamp: 3.02), "moving rightwards must not trigger reveal")
	}

	static func testExplicitSidebarCollapse() {
		for hasActiveTab in [false, true] {
			var presentation = SidebarPresentation()
			presentation.hasActiveTab = hasActiveTab
			presentation.hovered = true
			presentation.togglePinned()
			precondition(!presentation.pinned && !presentation.visible, "explicit collapse must hide even an empty or hovered sidebar")
			precondition(!presentation.hovered && !presentation.interacting, "collapse must clear transient interaction state")
			presentation.setHovered(true)
			precondition(presentation.visible && !presentation.pinned, "edge hover must reveal the collapsed sidebar without docking")
			presentation.togglePinned()
			precondition(presentation.pinned && presentation.visible, "toggling a floating sidebar must dock it")
		}
	}

	static func testTabSelection() {
		// Closing active middle tab selects next
		precondition(TabSelection.afterClosing(1, active: 1, remaining: 2) == 1)
		// Closing active last tab selects previous
		precondition(TabSelection.afterClosing(2, active: 2, remaining: 2) == 1)
		// Closing tab before active shifts active index down
		precondition(TabSelection.afterClosing(0, active: 2, remaining: 2) == 1)
		// Closing sole tab leaves no active tab (empty window state)
		precondition(TabSelection.afterClosing(0, active: 0, remaining: 0) == nil)
	}

	static func testLayoutContainer() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		var presentation = SidebarPresentation()

		// Floating mode layout
		presentation.pinned = false
		presentation.hasActiveTab = true
		presentation.hovered = false
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame == container.bounds.insetBy(dx: 6, dy: 6), "floating mode must preserve the viewport edge insets")

		// Floating mode hovered does not alter stage geometry
		presentation.hovered = true
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame == container.bounds.insetBy(dx: 6, dy: 6), "floating sidebar hover must not resize the stage")

		// Pinned mode layout: stage is inset
		presentation.pinned = true
		presentation.resize(to: 300)
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame.width == 1000 - 300 - 12, "pinned sidebar must offset and shrink stage")
		precondition(container.sidebar.frame.width == 300 - 6, "sidebar frame width matches presentation")
	}

	static func testClosingTabs() {
		for count in 1...3 {
			for selected in 0..<count {
				for closed in 0..<count {
					for route in 0...2 {
						if route == 1 && selected != closed { continue }
						MockSessionSDK.reset()
						var api = MockSessionSDK.makeAPI()
						withUnsafePointer(to: &api) { pointer in
							let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
							defer { session.stop() }
							MockSessionSDK.emit(RI_PROFILE_READY)
							for _ in 0..<count { MockSessionSDK.openTab() }
							session.sidebarSelectTab(selected)
							let handles = (0..<count).map { ri_handle($0 + 2) }
							var remaining = handles
							let closedHandle = remaining.remove(at: closed)
							let next = TabSelection.afterClosing(closed, active: selected, remaining: remaining.count)
							let expected = next.map { remaining[$0] }
							MockSessionSDK.detached.removeAll()
							switch route {
							case 0: session.sidebarCloseTab(closed)
							case 1: session.perform(.closeTab)
							default: MockSessionSDK.emit(RI_CLOSE_REQUESTED, tab: closedHandle)
							}
							precondition(MockSessionSDK.live == Set(remaining), "each close path must remove exactly the requested handle")
							precondition(MockSessionSDK.attached == expected, "closing active and background tabs must retain the correct attachment")
							precondition(MockSessionSDK.detached.isEmpty, "closing must not detach a destroyed tab or an unrelated background tab")
							session.perform(.reload)
							precondition(MockSessionSDK.reloaded == expected, "commands must target the surviving active handle after index changes")
							MockSessionSDK.emit(RI_CLOSE_REQUESTED, tab: closedHandle)
							session.sidebarCloseTab(-1)
							session.sidebarCloseTab(remaining.count)
							session.sidebarSelectTab(-1)
							precondition(MockSessionSDK.attached == expected && MockSessionSDK.live == Set(remaining),
							             "stale close events and invalid sidebar indexes must leave the session unchanged")
						}
					}
				}
			}
		}
	}

	static func testFailedTabClose() {
		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)
			MockSessionSDK.openTab()
			MockSessionSDK.failNextClose = true
			session.sidebarCloseTab(0)
			session.perform(.reload)
			precondition(MockSessionSDK.live == [2] && MockSessionSDK.attached == 2 && MockSessionSDK.reloaded == 2,
			             "a failed SDK close must retain the active tab and its attachment")
			session.perform(.closeTab)
			precondition(MockSessionSDK.live.isEmpty && MockSessionSDK.attached == nil,
			             "retrying a failed close must still close the intended tab")
		}
	}

	static func testTabReordering() {
		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)
			for _ in 0..<3 { MockSessionSDK.openTab() }
			MockSessionSDK.detached.removeAll()
			session.sidebarMoveTab(2, before: nil)
			session.perform(.reload)
			precondition(MockSessionSDK.reloaded == 4 && MockSessionSDK.attached == 4 && MockSessionSDK.detached.isEmpty,
			             "reordering must preserve the active contents without detaching it")
			session.sidebarSelectTab(2)
			precondition(MockSessionSDK.attached == 2, "moving to the end must update sidebar selection order")
			session.sidebarMoveTab(2, before: 3)
			session.sidebarSelectTab(0)
			precondition(MockSessionSDK.attached == 2, "moving upward must place the handle before the requested target")
			session.sidebarMoveTab(2, before: 99)
			session.sidebarMoveTab(99, before: 2)
			session.sidebarMoveTab(2, before: 2)
			session.sidebarCloseTab(0)
			precondition(!MockSessionSDK.live.contains(2) && MockSessionSDK.attached == 3,
			             "closing after reorder must close the intended handle and select its neighbor")
		}
	}

	static func testCommandBar() {
		let commandBar = CommandBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let delegate = MockCommandBarDelegate()
		commandBar.delegate = delegate
		commandBar.layout()

		// Initially hidden
		precondition(commandBar.isHidden)

		// Show as New Tab
		commandBar.show(newTab: true, value: "")
		precondition(!commandBar.isHidden)

		commandBar.show(newTab: false, value: "https://example.com")
		precondition(delegate.changedText == "https://example.com" && delegate.cursorUTF8 == 19)
		commandBar.updateSuggestions([
			CommandBarSuggestion(title: "First", detail: "example.com", isSearch: false),
			CommandBarSuggestion(title: "Second", detail: "", isSearch: true)
		])
		commandBar.model.moveSelection(by: 1)
		precondition(commandBar.selectedSuggestion == 1)
		commandBar.model.submit()
		precondition(delegate.submittedText == "https://example.com" && delegate.submittedNewTab == false)
		precondition(!commandBar.isHidden, "submission must wait for SDK acceptance before hiding")

		// Result growth must preserve the panel's top-center anchor.
		for height: CGFloat in [420, 480, 700, 1000] {
			commandBar.frame.size = NSSize(width: 1000, height: height)
			for count in [0, 1, 6] {
				commandBar.updateSuggestions((0..<count).map { CommandBarSuggestion(title: "Result \($0)", detail: "example.com", isSearch: false) })
				commandBar.layout()
				let panel = commandBar.panelFrame
				precondition(abs((height - panel.maxY) / height - 1.0 / 3.0) < 0.0001, "the top inset must remain proportional regardless of result count")
				precondition(panel.midX == 500 && panel.minY >= 0, "the panel must remain centered and fit short windows")
			}
		}

		// Dismiss
		let icon = NSImage(size: NSSize(width: 16, height: 16))
		commandBar.updateSuggestions([
			CommandBarSuggestion(title: "Website", detail: "example.com", isSearch: false,
			                     faviconKey: "https://example.com/"),
			CommandBarSuggestion(title: "Search", detail: "", isSearch: true)
		])
		commandBar.setFavicon(icon, for: "https://example.com/")
		precondition(commandBar.model.favicon(for: "https://example.com/") === icon,
		             "an asynchronous icon must populate only the matching current row")
		commandBar.setFavicon(icon, for: "https://stale.example/")
		precondition(commandBar.model.favicon(for: "https://stale.example/") == nil,
		             "icons from a previous snapshot must not enter the current list")
		commandBar.setFavicon(nil, for: "https://example.com/")
		precondition(commandBar.model.favicon(for: "https://example.com/") == nil,
		             "clearing an icon must not rebuild or invalidate the row list")

		// Dismiss
		commandBar.dismiss()
		precondition(commandBar.isHidden)
		precondition(delegate.dismissed)
	}

	static func testFaviconDelivery() {
		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)
			for _ in 0..<2 { MockSessionSDK.openTab() }
			let window = NSApp.windows.first { $0.delegate === session }!
			let model = (window.contentView as! ArcLayoutContainerView).sidebar.model
			let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
			                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
			                              isPlanar: false, colorSpaceName: .deviceRGB,
			                              bytesPerRow: 0, bitsPerPixel: 0)!
			for x in 0..<2 { for y in 0..<2 { bitmap.setColor(NSColor.systemBlue.usingColorSpace(.deviceRGB)!, atX: x, y: y) } }
			var png = bitmap.representation(using: .png, properties: [:])!
			MockSessionSDK.emitFavicon(png, tab: 2)
			png.resetBytes(in: 0..<png.count)
			let image = model.items[0].favicon!
			precondition(image.size.width == 2 && model.snapshot.locationFavicon == nil,
			             "borrowed PNG bytes must be decoded and retained on the matching background tab")
			session.sidebarSelectTab(0)
			precondition(model.snapshot.locationFavicon === image,
			             "selecting a tab must show its SDK favicon in the address capsule")
			session.sidebarCloseTab(0)
			MockSessionSDK.emitFavicon(Data(), tab: 2)
			precondition(model.items.count == 1 && model.items[0].id == 3 && model.items[0].favicon == nil,
			             "late favicon events for closed handles must not change the next tab")
			MockSessionSDK.emitFavicon(bitmap.representation(using: .png, properties: [:])!, tab: 3)
			precondition(model.snapshot.locationFavicon != nil, "active-tab favicon updates must reach the address capsule")
			MockSessionSDK.emitFavicon(Data(), tab: 3)
			precondition(model.items[0].favicon == nil && model.snapshot.locationFavicon == nil,
			             "clearing a favicon must update both the tab and address capsule")
		}
	}

	static func testFaviconStore() {
		MockFaviconSDK.reset()
		var api = MockFaviconSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let store = FaviconStore(api: pointer, profile: 1)
			store.open()
			let png = MockFaviconSDK.png
			let first = store.ingest(png, pageURL: "https://a.example/page#section",
			                         iconURL: "https://a.example/icon.png")
			let second = store.ingest(png, pageURL: "https://b.example/",
			                          iconURL: "https://a.example/icon.png")
			precondition(first != nil && first === second,
			             "pages sharing an icon URL must share one decoded image")
			precondition(store.image(forPageURL: "https://a.example/page") === first,
			             "a fragment must not split the page association")
			precondition(store.image(forPageURL: "https://b.example/") === first,
			             "the second page must reuse the shared image")
			precondition(FaviconStore.canonicalURL("https://example.com") == "https://example.com/",
			             "an empty path must normalize to the repository URL form")
			precondition(FaviconStore.canonicalURL("https://example.com:443/a") == "https://example.com/a",
			             "a default HTTPS port must not split page identity")
			let updated = store.ingest(MockFaviconSDK.alternatePNG,
			                           pageURL: "https://a.example/page",
			                           iconURL: "https://a.example/icon.png")
			precondition(updated != nil && updated !== first && updated?.size.width == 3,
			             "an icon update at the same URL must replace the decoded image")
			precondition(store.image(forPageURL: "https://b.example/") === updated,
			             "pages sharing an icon URL must observe the replacement image")
			store.clear(pageURL: "https://a.example/page")
			precondition(store.image(forPageURL: "https://a.example/page") == nil,
			             "clearing a page must remove only its association")
			precondition(store.image(forPageURL: "https://b.example/") === updated,
			             "clearing a page must not evict a shared icon")
			store.close()
			precondition(store.image(forPageURL: "https://b.example/") == nil,
			             "closing the profile must release cached images")
		}
	}

	static func testFaviconQuery() {
		MockFaviconSDK.reset()
		var api = MockFaviconSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let store = FaviconStore(api: pointer, profile: 1)
			store.open()
			var images: [NSImage?] = []
			store.requestImage(forPageURL: "https://history.example/page") { images.append($0) }
			store.requestImage(forPageURL: "https://history.example/page") { images.append($0) }
			precondition(MockFaviconSDK.queries.count == 1,
			             "concurrent lookups for one page must share one SDK request")
			precondition(images.isEmpty, "a cache miss must not complete before the SDK response")
			let request = MockFaviconSDK.queries[0].0
			MockFaviconSDK.complete(request: request, pageURL: "https://history.example/page",
			                        png: MockFaviconSDK.png, iconURL: "https://history.example/icon.png")
			precondition(images.count == 2 && images[0] != nil && images[0] === images[1],
			             "all callers waiting on one page must receive the shared image")
			precondition(store.image(forPageURL: "https://history.example/page") === images[0],
			             "a query hit must populate the page association")
			var miss: NSImage?
			var missCompleted = false
			store.requestImage(forPageURL: "https://missing.example/") {
				miss = $0
				missCompleted = true
			}
			precondition(MockFaviconSDK.queries.count == 2 && !missCompleted,
			             "a new page must issue a lookup without an immediate result")
			MockFaviconSDK.complete(request: MockFaviconSDK.queries[1].0,
			                        pageURL: "https://missing.example/", png: nil, iconURL: nil)
			precondition(missCompleted && miss == nil, "an empty SDK result must be reported as a miss")
			var repeatCompleted = false
			store.requestImage(forPageURL: "https://missing.example/") {
				precondition($0 == nil, "the negative cache must keep returning a miss")
				repeatCompleted = true
			}
			precondition(repeatCompleted && MockFaviconSDK.queries.count == 2,
			             "a recent miss must not query Chromium again")
			store.close()
		}
	}

	static func testNavigationState() {
		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)
			let window = NSApp.windows.first { $0.delegate === session }!
			let model = (window.contentView as! ArcLayoutContainerView).sidebar.model
			precondition(model.snapshot.activeHandle == nil && !model.snapshot.canGoBack && !model.snapshot.canGoForward)
			for _ in 0..<2 { MockSessionSDK.openTab() }
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_BACK | RI_NAV_IS_LOADING))
			precondition(!model.snapshot.canGoBack && !model.snapshot.isLoading,
			             "background navigation must not change the active tab's controls")
			session.sidebarSelectTab(0)
			precondition(model.snapshot.canGoBack && !model.snapshot.canGoForward && model.snapshot.isLoading,
			             "switching tabs must restore that tab's history and loading state")
			session.sidebarAction("stop")
			precondition(MockSessionSDK.stopped == 2, "the loading control must stop the active tab")
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_FORWARD))
			precondition(!model.snapshot.canGoBack && model.snapshot.canGoForward && !model.snapshot.isLoading,
			             "returning to the first history entry must disable Back and enable Forward")
			MockSessionSDK.emit(RI_NAVIGATION_STARTED, tab: 2)
			precondition(model.snapshot.isLoading)
			MockSessionSDK.emit(RI_NAVIGATION_FINISHED, tab: 2)
			precondition(!model.snapshot.isLoading)
			session.sidebarCloseTab(0)
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_BACK))
			precondition(model.snapshot.activeHandle == 3 && !model.snapshot.canGoBack && !model.snapshot.canGoForward,
			             "late events for closed tabs must not enable the surviving tab's controls")
			session.sidebarCloseTab(0)
			precondition(model.snapshot.activeHandle == nil && !model.snapshot.isLoading)
		}
	}

	static func testStageTransition() {
		guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		container.layoutSubtreeIfNeeded()
		let content = NSView(frame: container.stage.bounds)
		content.autoresizingMask = [.width, .height]
		container.stage.addSubview(content)
		// Settle queued SwiftUI layout before timing the native animation.
		RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
		let dockedWidth = container.stage.frame.width
		let verticalOrigin = container.stage.frame.minY
		let viewportHeight = container.stage.frame.height
		var state = container.presentation
		state.hasActiveTab = true
		state.togglePinned()
		container.apply(state)
		RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.10))
		precondition(container.stage.frame.width > dockedWidth && container.stage.frame.width < container.bounds.width - 12,
		             "undocking must pass through intermediate native viewport sizes")
		precondition(container.stage.frame.minY == verticalOrigin && container.stage.frame.height == viewportHeight,
		             "sidebar animation must keep the vertical viewport fixed")
		precondition(content.frame == container.stage.bounds, "attached content must resize with every transition frame")
		let intermediate = container.stage.frame
		state.togglePinned()
		container.apply(state)
		precondition(container.stage.frame == intermediate, "reversing a transition must continue from the current viewport")
		RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.40))
		precondition(abs(container.stage.frame.width - dockedWidth) < 0.01, "reversed transition must reach docked geometry")
		state.togglePinned()
		container.apply(state)
		container.apply(state, animated: false)
		precondition(container.stage.frame == container.bounds.insetBy(dx: 6, dy: 6), "nonanimated updates must finish an active transition immediately")
	}

	static func testContentStageBounds() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		container.layoutSubtreeIfNeeded()
		let content = NSView(frame: container.stage.bounds)
		content.autoresizingMask = [.width, .height]
		container.stage.addSubview(content)
		let originalHeight = container.stage.frame.height
		var state = container.presentation
		state.hasActiveTab = true
		for _ in 0..<10 {
			state.togglePinned()
			container.apply(state, animated: false)
			precondition(container.stage.frame.minY == 6 && container.stage.frame.height == originalHeight,
			             "repeated sidebar toggles must not accumulate a vertical viewport offset")
			// A late native frame update must not leave a displaced or undersized attachment.
			content.frame = NSRect(x: 0, y: 180, width: 500, height: 400)
			precondition(content.frame == container.stage.bounds, "late content frame changes must be corrected immediately")
			let floatingFrame = container.stage.frame
			container.sidebarHoverChanged(true)
			precondition(container.stage.frame == floatingFrame, "hover reveal must preserve the viewport geometry")
		}
		content.removeFromSuperview()
		let detachedFrame = NSRect(x: 0, y: 120, width: 300, height: 200)
		content.frame = detachedFrame
		precondition(content.frame == detachedFrame, "detaching content must remove its bounds observer")
	}

	static func testSidebarHeader() {
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 600))
		let delegate = MockSidebarActionDelegate()
		sidebar.actionDelegate = delegate
		sidebar.update(items: [], activeHandle: nil, url: "https://example.com", favicon: nil, animated: false)
		precondition(sidebar.model.snapshot.locationURL == "https://example.com")
		sidebar.model.perform("location")
		precondition(delegate.lastAction == "location", "the hosted address capsule must route through the existing delegate")
		sidebar.model.perform("new")
		precondition(delegate.lastAction == "new", "the new-tab row must preserve the existing command path")
		let hosts = sidebar.subviews.compactMap { $0 as? NSHostingView<SidebarView> }
		precondition(hosts.count == 1 && hosts[0].rootView.model === sidebar.model,
		             "the complete sidebar must share one stable SwiftUI hosting view and model")
		if #available(macOS 13.3, *) {
			precondition(hosts[0].safeAreaRegions == [], "AppKit sidebar geometry must not receive another titlebar safe-area inset")
		}
	}

	static func testSidebarTabList() {
		let model = SidebarViewModel()
		let delegate = MockSidebarActionDelegate()
		model.delegate = delegate
		let items = ["Google", "GitHub", "Rust Documentation"].enumerated().map {
			SidebarTabItem(id: ri_handle($0.offset + 2), title: $0.element, favicon: nil)
		}
		model.update(SidebarSnapshot(items: items, activeHandle: 3, animated: false))
		let icon = NSImage(size: NSSize(width: 32, height: 32))
		var updated = items
		updated[0].favicon = icon
		model.update(SidebarSnapshot(items: updated, activeHandle: 3, animated: false))
		precondition(model.items[0].favicon === icon, "favicon updates must preserve the image for original-color SwiftUI rendering")
		model.update(SidebarSnapshot(items: [updated[2], updated[0]], activeHandle: 4))
		precondition(model.items.map(\.id) == [4, 2], "SwiftUI identity must follow handles across closure and reorder")
		model.selectTab(2)
		precondition(delegate.selectedTab == 1, "selection must resolve the current index from the handle")
		model.closeTab(4)
		precondition(delegate.closedTab == 0, "close actions must resolve the current index after reorder")
		model.closeTab(3)
		model.selectTab(3)
		precondition(delegate.closedTab == 0 && delegate.selectedTab == 1, "removed handles must not target a surviving tab")
	}

	static func testSidebarDrops() {
		let model = SidebarViewModel()
		let delegate = MockSidebarActionDelegate()
		model.delegate = delegate
		let items = (2...4).map { SidebarTabItem(id: ri_handle($0), title: "Tab", favicon: nil) }
		model.update(SidebarSnapshot(items: items, activeHandle: 3))
		let provider = model.beginDrag(2)
		precondition(model.target(relativeTo: 3, lowerHalf: false) == .before(3))
		precondition(model.target(relativeTo: 3, lowerHalf: true) == .before(4))
		precondition(model.target(relativeTo: 4, lowerHalf: true) == .end)
		precondition(model.target(relativeTo: 2, lowerHalf: false) == nil, "dragged rows must not become their own insertion target")
		precondition(model.acceptDrop(providers: [provider], target: .before(4)))
		model.endDragSession(cancelled: false)
		let deadline = Date(timeIntervalSinceNow: 1)
		while model.hasActiveDrag && Date() < deadline {
			RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(delegate.movedTab == 2 && delegate.moveBefore == 4 && !model.hasActiveDrag,
		             "an accepted asynchronous drop must survive drag-session completion and use handles")

		delegate.movedTab = nil
		let cancelled = model.beginDrag(3)
		precondition(model.acceptDrop(providers: [cancelled], target: .end))
		model.endDragSession(cancelled: true)
		RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
		precondition(delegate.movedTab == nil && model.dropTarget == nil, "cancellation must invalidate a queued drop")

		let stale = model.beginDrag(4)
		model.update(SidebarSnapshot(items: Array(items.prefix(2)), activeHandle: 3))
		precondition(!model.hasActiveDrag && !model.acceptDrop(providers: [stale], target: .end),
		             "closing a dragged tab must invalidate its provider")

		let invalid = NSItemProvider()
		invalid.registerDataRepresentation(forTypeIdentifier: SidebarViewModel.dragType.identifier, visibility: .ownProcess) { complete in
			complete(Data("wrong-session".utf8), nil)
			return nil
		}
		_ = model.beginDrag(2)
		precondition(model.acceptDrop(providers: [invalid], target: .end))
		let invalidDeadline = Date(timeIntervalSinceNow: 1)
		while model.hasActiveDrag && Date() < invalidDeadline {
			RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
		}
		precondition(delegate.movedTab == nil && !model.hasActiveDrag, "a provider from a different session must not reorder tabs")

		// Test synchronous in-process fallback when item providers are empty
		delegate.movedTab = nil
		_ = model.beginDrag(2)
		precondition(model.acceptDrop(providers: [], target: .before(3)))
		precondition(delegate.movedTab == 2 && delegate.moveBefore == 3 && !model.hasActiveDrag,
		             "in-process synchronous drop must reorder tabs immediately")
	}

	static func testTrafficLightAlignment() {
		let window = ArcWindow()
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		container.layoutSubtreeIfNeeded()
		window.placeTrafficLights(in: container.sidebar)
		let host = container.sidebar.trafficLightHost
		host.layoutSubtreeIfNeeded()
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		let buttons = host.subviews.compactMap { $0 as? NSButton }
		precondition(buttons.count == 3, "the sidebar must own a complete native window control group")
		for (index, kind) in kinds.enumerated() {
			let original = window.standardWindowButton(kind)!
			let button = buttons[index]
			precondition(original !== button && original.isHidden, "titlebar-owned controls must remain separate and hidden")
			// Titlebar layout must have no ownership of sidebar button geometry.
			original.setFrameOrigin(NSPoint(x: 200, y: -20))
			precondition(button.frame.minX == CGFloat(index) * 20, "standard buttons must retain their header spacing")
			precondition(abs(button.frame.midY - host.bounds.midY) <= 0.5, "traffic lights must share the header controls' centerline")
			precondition(button.frame.size == original.frame.size, "traffic lights must preserve their native size")
		}
		precondition(buttons[0].target === window && buttons[0].action == #selector(NSWindow.performClose(_:)))
		precondition(buttons[1].target === window && buttons[1].action == #selector(NSWindow.performMiniaturize(_:)))
		for width in [CGFloat(1200), 900, 1100] {
			container.setFrameSize(NSSize(width: width, height: 850))
			var state = container.presentation
			state.togglePinned()
			container.apply(state, animated: false)
			container.layoutSubtreeIfNeeded()
			host.layoutSubtreeIfNeeded()
			for (index, button) in buttons.enumerated() {
				precondition(button.superview === host && button.frame.minX == CGFloat(index) * 20,
				             "sidebar toggles and resizing must preserve button ownership and spacing")
				precondition(abs(button.frame.midY - host.bounds.midY) <= 0.5,
				             "resizing the window must retain traffic light alignment")
			}
			precondition(host.frame.maxY == container.sidebar.bounds.maxY - 10,
			             "traffic lights and SwiftUI toolbar must share the same top inset")
		}
	}

	static func testAppearanceAdaptation() {
		let window = ArcWindow()
		precondition(window.appearance == nil, "browser windows must inherit the system appearance")
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		container.layoutSubtreeIfNeeded()
		let favicon = NSImage(size: NSSize(width: 32, height: 32))
		container.sidebar.update(items: [SidebarTabItem(id: 2, title: "Example", favicon: favicon)], activeHandle: 2,
		                         url: "https://example.com", favicon: favicon, animated: false)
		container.commandBar.show(newTab: false, value: "https://example.com", favicon: favicon)
		let originalStageFrame = container.stage.frame
		let descendants: (NSView) -> [NSView] = { root in
			var views = root.subviews
			var index = 0
			while index < views.count {
				views.append(contentsOf: views[index].subviews)
				index += 1
			}
			return views
		}
		let commandHost = descendants(container.commandBar).compactMap { $0 as? NSHostingView<CommandBarContent> }.first!
		let host = container.sidebar.subviews.compactMap { $0 as? NSHostingView<SidebarView> }.first!
		let appearances: [NSAppearance.Name] = [.aqua, .darkAqua, .aqua]
		for name in appearances {
			window.appearance = NSAppearance(named: name)
			RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
			let colors = BrowserAppearance.colors(for: window.effectiveAppearance)
			precondition(colors.isDark == (name == .darkAqua), "the palette must follow the effective appearance")
			precondition(commandHost.rootView.model === container.commandBar.model && container.commandBar.model.colors.commandText == colors.commandText, "the persistent command host must follow the window appearance")
			precondition(BrowserAppearance.colors(for: host.effectiveAppearance).isDark == colors.isDark,
			             "the SwiftUI host must inherit the window appearance")
			precondition(container.stage.layer?.backgroundColor == colors.stage.cgColor,
			             "the empty content stage must follow the current appearance")
			precondition(host.rootView.model === container.sidebar.model && container.sidebar.model.snapshot.activeHandle == 2,
			             "theme changes must preserve the hosting view, shared model, and selected tab")
			precondition(container.sidebar.model.items.first?.favicon === favicon, "changing themes must preserve favicon images")
			precondition(container.commandBar.queryText == "https://example.com" && container.stage.frame == originalStageFrame,
			             "theme changes must preserve the command text and viewport geometry")
		}
		container.commandBar.dismiss()
	}
}

private enum MockSessionSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var live: Set<ri_handle> = []
	static var nextHandle: ri_handle = 2
	static var attached: ri_handle?
	static var reloaded: ri_handle?
	static var stopped: ri_handle?
	static var detached: [ri_handle] = []
	static var failNextClose = false

	static func reset() {
		callback = nil
		context = nil
		live.removeAll()
		nextHandle = 2
		attached = nil
		reloaded = nil
		stopped = nil
		detached.removeAll()
		failNextClose = false
	}

	static func emit(_ type: ri_event_type, tab: ri_handle = 0, code: Int32 = Int32(RI_OK.rawValue)) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = type
		event.profile = 1
		event.tab = tab
		event.code = code
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func emitFavicon(_ data: Data, tab: ri_handle) {
		data.withUnsafeBytes { bytes in
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_FAVICON_CHANGED
			event.profile = 1
			event.tab = tab
			event.favicon_png = bytes.bindMemory(to: UInt8.self).baseAddress
			event.favicon_png_size = bytes.count
			withUnsafePointer(to: &event) { callback?(context, $0) }
		}
	}

	static func openTab() {
		let handle = nextHandle
		nextHandle += 1
		live.insert(handle)
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_POPUP_CREATED
		event.profile = 1
		event.related_tab = handle
		withUnsafePointer(to: &event) { callback?(context, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.set_event_callback = { callback, context in
			MockSessionSDK.callback = callback
			MockSessionSDK.context = context
			return RI_OK
		}
		api.profile_open = { _, profile in profile?.pointee = 1; return RI_OK }
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, session in session?.pointee = 99; return RI_OK }
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.tab_create = { _, _, tab in
			let handle = MockSessionSDK.nextHandle
			MockSessionSDK.nextHandle += 1
			MockSessionSDK.live.insert(handle)
			tab?.pointee = handle
			return RI_OK
		}
		api.tab_close = { handle in
			precondition(MockSessionSDK.live.contains(handle), "the SDK must not close an already destroyed handle")
			if MockSessionSDK.failNextClose {
				MockSessionSDK.failNextClose = false
				return RI_FAILED
			}
			MockSessionSDK.live.remove(handle)
			if MockSessionSDK.attached == handle { MockSessionSDK.attached = nil }
			return RI_OK
		}
		api.tab_attach = { handle, _ in
			precondition(MockSessionSDK.live.contains(handle), "only live handles may be attached")
			MockSessionSDK.attached = handle
			return RI_OK
		}
		api.tab_detach = { handle in
			precondition(MockSessionSDK.live.contains(handle), "destroyed handles must not be detached")
			MockSessionSDK.detached.append(handle)
			if MockSessionSDK.attached == handle { MockSessionSDK.attached = nil }
			return RI_OK
		}
		api.tab_focus = { handle in
			precondition(MockSessionSDK.live.contains(handle), "only live handles may be focused")
			return RI_OK
		}
		api.tab_reload = { handle, _ in
			precondition(MockSessionSDK.live.contains(handle), "commands must not target destroyed handles")
			MockSessionSDK.reloaded = handle
			return RI_OK
		}
		api.tab_stop = { handle in
			precondition(MockSessionSDK.live.contains(handle), "stop must target a live handle")
			MockSessionSDK.stopped = handle
			return RI_OK
		}
		return api
	}
}

private enum MockFaviconSDK {
	static var callback: ri_favicon_callback?
	static var context: UnsafeMutableRawPointer?
	static var queries: [(UInt64, String)] = []
	static var closed = false
	static let session: ri_handle = 7

	static let png = makePNG(side: 2)
	static let alternatePNG = makePNG(side: 3)

	private static func makePNG(side: Int) -> Data {
		let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
		                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
		                              isPlanar: false, colorSpaceName: .deviceRGB,
		                              bytesPerRow: 0, bitsPerPixel: 0)!
		for x in 0..<side {
			for y in 0..<side {
				bitmap.setColor(NSColor.systemGreen.usingColorSpace(.deviceRGB)!, atX: x, y: y)
			}
		}
		return bitmap.representation(using: .png, properties: [:])!
	}

	static func reset() {
		callback = nil
		context = nil
		queries.removeAll()
		closed = false
	}

	static func complete(request: UInt64, pageURL: String, png: Data?, iconURL: String?) {
		let data = png ?? Data()
		let icon = iconURL ?? ""
		data.withUnsafeBytes { bytes in
			pageURL.withCString { page in
				icon.withCString { iconName in
					var result = ri_favicon_result()
					result.struct_size = UInt32(MemoryLayout<ri_favicon_result>.size)
					result.session = session
					result.request_id = request
					result.page_url = page
					result.icon_url = iconName
					result.png = data.isEmpty ? nil : bytes.bindMemory(to: UInt8.self).baseAddress
					result.png_size = data.count
					result.found = data.isEmpty ? 0 : 1
					withUnsafePointer(to: &result) { callback?(context, $0) }
				}
			}
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.favicon_open = { _, callback, context, session in
			MockFaviconSDK.callback = callback
			MockFaviconSDK.context = context
			session?.pointee = MockFaviconSDK.session
			return RI_OK
		}
		api.favicon_close = { handle in
			guard handle == MockFaviconSDK.session else { return RI_INVALID_HANDLE }
			MockFaviconSDK.closed = true
			MockFaviconSDK.callback = nil
			MockFaviconSDK.context = nil
			return RI_OK
		}
		api.favicon_query = { handle, request, pageURL in
			guard handle == MockFaviconSDK.session, let pageURL else { return RI_INVALID_HANDLE }
			MockFaviconSDK.queries.append((request, String(cString: pageURL)))
			return RI_OK
		}
		api.favicon_cancel = { handle in
			handle == MockFaviconSDK.session ? RI_OK : RI_INVALID_HANDLE
		}
		return api
	}
}
