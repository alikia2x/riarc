import AppKit

final class MockCommandBarDelegate: CommandBarDelegate {
	var submittedText: String?
	var submittedNewTab: Bool?
	var dismissed = false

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

	func sidebarAction(_ action: String) {
		lastAction = action
	}

	func sidebarSelectTab(_ index: Int) {
		selectedTab = index
	}

	func sidebarCloseTab(_ index: Int) {
		closedTab = index
	}
}

@main
struct LayoutTests {
	static func main() {
		_ = NSApplication.shared

		testSidebarPresentation()
		testPointerTracker()
		testTabSelection()
		testLayoutContainer()
		testCommandBar()
		testSidebarHeader()
		testSidebarTabList()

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
		precondition(container.stage.frame == container.bounds, "stage must occupy full bounds in floating mode")

		// Floating mode hovered does not alter stage geometry
		presentation.hovered = true
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame == container.bounds, "floating sidebar hover must not resize the stage")

		// Pinned mode layout: stage is inset
		presentation.pinned = true
		presentation.resize(to: 300)
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame.width == 1000 - 300 - 12, "pinned sidebar must offset and shrink stage")
		precondition(container.sidebar.frame.width == 300 - 6, "sidebar frame width matches presentation")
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

		// Dismiss
		commandBar.dismiss()
		precondition(commandBar.isHidden)
		precondition(delegate.dismissed)
	}

	static func testSidebarHeader() {
		let header = SidebarHeaderView(frame: NSRect(x: 0, y: 0, width: 280, height: 84))
		let delegate = MockSidebarActionDelegate()
		header.delegate = delegate
		header.layout()

		header.update(url: "https://github.com/thebrowsercompany")
		// Updating location works cleanly without crashing
	}

	static func testSidebarTabList() {
		let list = SidebarTabListView(frame: NSRect(x: 0, y: 0, width: 280, height: 500))
		let delegate = MockSidebarActionDelegate()
		list.delegate = delegate

		list.update(titles: ["Google", "GitHub", "Rust Documentation"], active: 1)
		list.layout()
		// Tab list updates and renders cleanly without errors
	}
}
