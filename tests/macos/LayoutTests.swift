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
	var lastCommand: BrowserCommand?
	var selectedItemID: UUID?
	var closedItemID: UUID?
	var reloadedItemID: UUID?
	var movedItemID: UUID?
	var moveBeforeItemID: UUID?
	var clearedTodayTabsCount = 0
	var tidiedTodayTabsCount = 0
	var restoredArchiveIDs: [UUID] = []
	var deletedArchiveIDs: [UUID] = []
	var clearedArchivesCount = 0
	var cancelledDownloadIDs: [UUID] = []
	var pausedDownloadIDs: [UUID] = []
	var resumedDownloadIDs: [UUID] = []
	var revealedDownloadIDs: [UUID] = []
	var openedDownloadIDs: [UUID] = []
	var removedDownloadIDs: [UUID] = []
	var dismissedStackDownloadIDs: [UUID] = []
	var clearedCompletedDownloadsCount = 0
	var copyCleanURLCount = 0
	var setPermissions: [(origin: String, type: Int32, decision: Int32)] = []
	var resetPermissions: [(origin: String, type: Int32)] = []
	var clearedSiteDataOrigins: [String] = []
	var openedHistoryURLs: [String] = []
	var deletedHistoryURLs: [String] = []
	var clearedHistoryCount = 0
	var zoomInCount = 0
	var zoomOutCount = 0
	var resetZoomCount = 0
	var findCount = 0
	var printCount = 0
	var toggleDevToolsCount = 0
	var toggledPinnedCollapseSpaceIDs: [UUID] = []
	var previewedThemes: [SpaceTheme?] = []

	func sidebarPerform(_ command: BrowserCommand) {
		lastCommand = command
	}

	func sidebarSelectItem(_ itemID: UUID) {
		selectedItemID = itemID
	}

	func sidebarCloseItem(_ itemID: UUID) {
		closedItemID = itemID
	}

	func sidebarReloadItem(_ itemID: UUID) {
		reloadedItemID = itemID
	}

	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {
		movedItemID = itemID
		moveBeforeItemID = nextItemID
	}

	func sidebarClearTodayTabs() {
		clearedTodayTabsCount += 1
	}

	func sidebarTidyTodayTabs() {
		tidiedTodayTabsCount += 1
	}

	func sidebarRestoreArchivedTab(_ archiveID: UUID) {
		restoredArchiveIDs.append(archiveID)
	}

	func sidebarDeleteArchive(_ archiveID: UUID) {
		deletedArchiveIDs.append(archiveID)
	}

	func sidebarClearArchives() {
		clearedArchivesCount += 1
	}

	func sidebarCancelDownload(_ id: UUID) {
		cancelledDownloadIDs.append(id)
	}

	func sidebarPauseDownload(_ id: UUID) {
		pausedDownloadIDs.append(id)
	}

	func sidebarResumeDownload(_ id: UUID) {
		resumedDownloadIDs.append(id)
	}

	func sidebarRevealDownload(_ id: UUID) {
		revealedDownloadIDs.append(id)
	}

	func sidebarOpenDownload(_ id: UUID) {
		openedDownloadIDs.append(id)
	}

	func sidebarRemoveDownload(_ id: UUID) {
		removedDownloadIDs.append(id)
	}

	func sidebarClearCompletedDownloads() {
		clearedCompletedDownloadsCount += 1
	}

	func sidebarDismissStackDownload(_ id: UUID) {
		dismissedStackDownloadIDs.append(id)
	}

	func sidebarCopyCleanURL() {
		copyCleanURLCount += 1
	}

	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		setPermissions.append((origin, permissionType, decision))
	}

	func sidebarResetSitePermission(origin: String, permissionType: Int32) {
		resetPermissions.append((origin, permissionType))
	}

	func sidebarClearSiteData(origin: String) {
		clearedSiteDataOrigins.append(origin)
	}

	func sidebarOpenHistoryURL(_ url: String) {
		openedHistoryURLs.append(url)
	}

	func sidebarDeleteHistoryURL(_ url: String) {
		deletedHistoryURLs.append(url)
	}

	func sidebarClearHistory() {
		clearedHistoryCount += 1
	}

	func sidebarZoomIn() {
		zoomInCount += 1
	}

	func sidebarZoomOut() {
		zoomOutCount += 1
	}

	func sidebarResetZoom() {
		resetZoomCount += 1
	}

	func sidebarFind() {
		findCount += 1
	}

	func sidebarPrint() {
		printCount += 1
	}

	func sidebarToggleDevTools() {
		toggleDevToolsCount += 1
	}

	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) {
		toggledPinnedCollapseSpaceIDs.append(spaceID)
	}

	func sidebarPreviewTheme(_ theme: SpaceTheme?) {
		previewedThemes.append(theme)
	}
}

class HeadlessTestWindow: NSWindow {
	private var headlessVisible = false
	private var headlessChildren: [NSWindow] = []

	override var isVisible: Bool { headlessVisible }
	override var childWindows: [NSWindow]? { headlessChildren }

	override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
		if !headlessChildren.contains(where: { $0 === childWin }) {
			headlessChildren.append(childWin)
		}
	}

	override func removeChildWindow(_ childWin: NSWindow) {
		headlessChildren.removeAll { $0 === childWin }
	}

	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
		headlessVisible = (place != .out)
	}

	override func orderFront(_ sender: Any?) {
		headlessVisible = true
	}

	override func orderBack(_ sender: Any?) {
		headlessVisible = true
	}

	override func orderFrontRegardless() {
		headlessVisible = true
	}

	override func makeKeyAndOrderFront(_ sender: Any?) {
		headlessVisible = true
	}

	override func makeKey() {}
	override func makeMain() {}

	override func orderOut(_ sender: Any?) {
		headlessVisible = false
	}
}

@main
struct LayoutTests {
	struct TestSuiteEntry {
		let name: String
		let aliases: [String]
		let run: () -> Void

		init(name: String, aliases: [String] = [], run: @escaping () -> Void) {
			self.name = name
			self.aliases = aliases
			self.run = run
		}

		func matchesSuiteName(_ requestedLowercased: Set<String>) -> Bool {
			if requestedLowercased.contains(name.lowercased()) {
				return true
			}
			return aliases.contains { requestedLowercased.contains($0.lowercased()) }
		}

		func matchesFilter(_ loweredFilters: [String]) -> Bool {
			let loweredName = name.lowercased()
			if loweredFilters.contains(where: { loweredName.contains($0) }) {
				return true
			}
			return aliases.contains { alias in
				let loweredAlias = alias.lowercased()
				return loweredFilters.contains(where: { loweredAlias.contains($0) })
			}
		}
	}

	private struct CLIOptions {
		var listOnly = false
		var showHelp = false
		var suites: [String] = []
		var filters: [String] = []
	}

	private static func parseCLIOptions(_ arguments: [String]) -> CLIOptions {
		var options = CLIOptions()
		var index = 1
		while index < arguments.count {
			let arg = arguments[index]
			switch arg {
			case "--list":
				options.listOnly = true
				index += 1
			case "--suite":
				guard index + 1 < arguments.count else {
					fputs("Error: --suite requires a suite name.\n", stderr)
					printUsage(to: stderr)
					exit(2)
				}
				options.suites.append(arguments[index + 1])
				index += 2
			case "--filter":
				guard index + 1 < arguments.count else {
					fputs("Error: --filter requires a substring.\n", stderr)
					printUsage(to: stderr)
					exit(2)
				}
				options.filters.append(arguments[index + 1])
				index += 2
			case "-h", "--help":
				options.showHelp = true
				index += 1
			default:
				if arg.hasPrefix("--suite=") {
					let value = String(arg.dropFirst("--suite=".count))
					guard !value.isEmpty else {
						fputs("Error: --suite requires a suite name.\n", stderr)
						printUsage(to: stderr)
						exit(2)
					}
					options.suites.append(value)
					index += 1
				} else if arg.hasPrefix("--filter=") {
					let value = String(arg.dropFirst("--filter=".count))
					guard !value.isEmpty else {
						fputs("Error: --filter requires a substring.\n", stderr)
						printUsage(to: stderr)
						exit(2)
					}
					options.filters.append(value)
					index += 1
				} else {
					fputs("Error: unknown argument '\(arg)'.\n", stderr)
					printUsage(to: stderr)
					exit(2)
				}
			}
		}
		return options
	}

	private static func printUsage(to stream: UnsafeMutablePointer<FILE>) {
		let usage = """
		Usage: riarc-layout-tests [--list] [--suite <name>]... [--filter <substring>]... [--help]
		  --list                List all available test suites and exit.
		  --suite <name>        Run only suites matching <name> (case-insensitive, repeatable).
		  --filter <substring>  Run only suites whose name contains <substring> (case-insensitive, repeatable).
		  --help, -h            Show this help message and exit.
		"""
		fputs(usage + "\n", stream)
	}

	private static func runCoreLayoutTests() {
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
		testTopBezelLoadingIndicatorStateMachine()
		testStageTransition()
		testCommandBar()
		testTrafficLightFullscreenAndOwnership()
		testBrowserCommandsAndRouting()
		testContextMenuHandling()
		testSidebarResizeHandleCancelsDragOnFocusLossAndHide()
	}

	private static let registeredSuites: [TestSuiteEntry] = [
		TestSuiteEntry(name: "LayoutTests", run: runCoreLayoutTests),
		TestSuiteEntry(name: "TestSDKHostTests", run: TestSDKHostTests.runAll),
		TestSuiteEntry(name: "WorkspaceStoreTests", run: WorkspaceStoreTests.runAll),
		TestSuiteEntry(name: "WorkspaceSessionTests", run: WorkspaceSessionTests.runAll),
		TestSuiteEntry(name: "FaviconPreloadTests", run: FaviconPreloadTests.runAll),
		TestSuiteEntry(name: "WorkspaceUITests", run: WorkspaceUITests.runAll),
		TestSuiteEntry(name: "WorkspaceImporterTests", run: WorkspaceImporterTests.runAll),
		TestSuiteEntry(name: "MultiBrowserImportTests", run: MultiBrowserImportTests.runAll),
		TestSuiteEntry(name: "ImportWizardTests", run: ImportWizardTests.runAll),
		TestSuiteEntry(name: "WorkspaceArchiveTests", run: WorkspaceArchiveTests.runAll),
		TestSuiteEntry(name: "WorkspaceUndoTests", run: WorkspaceUndoTests.runAll),
		TestSuiteEntry(name: "WorkspaceRecoverySleepTests", run: WorkspaceRecoverySleepTests.runAll),
		TestSuiteEntry(name: "WorkspaceBrowserParityTests", run: WorkspaceBrowserParityTests.runAll),
		TestSuiteEntry(name: "WorkspaceDownloadsTests", run: WorkspaceDownloadsTests.runAll),
		TestSuiteEntry(name: "WorkspaceSiteControlsHistoryTests", run: WorkspaceSiteControlsHistoryTests.runAll),
		TestSuiteEntry(name: "WorkspaceSplitViewTests", run: WorkspaceSplitViewTests.runAll),
		TestSuiteEntry(name: "CommandBarTests", run: CommandBarTests.runAll),
		TestSuiteEntry(name: "SidebarDragAndMiddleClickTests", run: SidebarDragAndMiddleClickTests.runAll),
		TestSuiteEntry(name: "SettingsAndMenuTests", run: SettingsAndMenuTests.runAll),
		TestSuiteEntry(name: "SDKBridgeV2Tests", run: SDKBridgeV2Tests.runAll),
		TestSuiteEntry(name: "DeveloperModeAndCaptureTests", run: DeveloperModeAndCaptureTests.runAll),
		TestSuiteEntry(name: "SiteControlsAndNavPreviewTests", run: SiteControlsAndNavPreviewTests.runAll),
		TestSuiteEntry(name: "DevToolsHostingAndFullscreenTests", run: DevToolsHostingAndFullscreenTests.runAll),
		TestSuiteEntry(name: "ClientHardeningAndPerfTests", run: ClientHardeningAndPerfTests.runAll),
		TestSuiteEntry(name: "InstantTabSwitchTests", run: InstantTabSwitchTests.runAll),
		TestSuiteEntry(name: "TabSwitcherTests", run: TabSwitcherTests.runAll),
		TestSuiteEntry(name: "Wave2ArchitectureTests", run: Wave2ArchitectureTests.runAll),
		TestSuiteEntry(name: "ExtensionsUXTests", run: ExtensionsUXTests.runAll),
		TestSuiteEntry(name: "Wave2CPlatformUITests", run: Wave2CPlatformUITests.runAll),
		TestSuiteEntry(name: "StatePersistenceTests", run: StatePersistenceTests.runAll),
		TestSuiteEntry(name: "ClientStabilityStressTests", run: ClientStabilityStressTests.runAll),
		TestSuiteEntry(name: "WindowBehaviorTests", run: WindowBehaviorTests.runAll),
		TestSuiteEntry(name: "MiniPlayerTests", run: MiniPlayerTests.runAll),
		TestSuiteEntry(name: "HistoryLibraryTests", run: HistoryLibraryTests.runAll),
		TestSuiteEntry(name: "InlineURLAndSwipeTests", run: InlineURLAndSwipeTests.runAll),
		TestSuiteEntry(name: "QuitConfirmationTests", run: QuitConfirmationTests.runAll),
		TestSuiteEntry(name: "AppUpdaterTests", run: AppUpdaterTests.runAll),
		TestSuiteEntry(name: "LittleArcAndATCTests", run: LittleArcAndATCTests.runAll),
		TestSuiteEntry(name: "SpaceInlineRenameTests", run: SpaceInlineRenameTests.runAll),
		TestSuiteEntry(name: "StagePeekLittleArcParityTests", run: StagePeekLittleArcParityTests.runAll),
		TestSuiteEntry(name: "LibraryMiniPlayerParityTests", run: LibraryMiniPlayerParityTests.runAll),
		TestSuiteEntry(name: "CommandBarMenusSettingsParityTests", run: CommandBarMenusSettingsParityTests.runAll),
		TestSuiteEntry(name: "Phase1ArchitectureTests", run: Phase1ArchitectureTests.runAll),
		TestSuiteEntry(name: "Phase2ASpaceBarAndDropTests", run: Phase2ASpaceBarAndDropTests.runAll),
		TestSuiteEntry(name: "Phase2BFavoritesAndHeaderTests", run: Phase2BFavoritesAndHeaderTests.runAll),
		TestSuiteEntry(name: "Phase2COutlineAndDrawerTests", run: Phase2COutlineAndDrawerTests.runAll),
		TestSuiteEntry(name: "Phase2DDragCoordinatorTests", run: Phase2DDragCoordinatorTests.runAll),
		TestSuiteEntry(name: "Phase3AEngineAndPartitionerTests", run: Phase3AEngineAndPartitionerTests.runAll),
		TestSuiteEntry(name: "Phase3BControllersTests", run: Phase3BControllersTests.runAll),
		TestSuiteEntry(name: "Phase3BServicesTests", run: Phase3BServicesTests.runAll),
		TestSuiteEntry(name: "Phase3CMultiWindowTests", run: Phase3CMultiWindowTests.runAll),
		TestSuiteEntry(name: "Phase4APersistenceTests", run: Phase4APersistenceTests.runAll),
		TestSuiteEntry(
			name: "real-ui-invariants",
			aliases: ["RealWindowUIInvariantTests"],
			run: RealWindowUIInvariantTests.runAll
		)
	]

	static func main() {
		let options = parseCLIOptions(CommandLine.arguments)
		if options.showHelp {
			printUsage(to: stdout)
			return
		}
		if options.listOnly {
			for suite in registeredSuites {
				print(suite.name)
			}
			return
		}

		let isFiltered = !options.suites.isEmpty || !options.filters.isEmpty
		let selectedSuites: [TestSuiteEntry]
		if !isFiltered {
			selectedSuites = registeredSuites
		} else {
			let requestedSuites = Set(options.suites.map { $0.lowercased() })
			let loweredFilters = options.filters.map { $0.lowercased() }
			selectedSuites = registeredSuites.filter { suite in
				let matchesSuite = requestedSuites.isEmpty || suite.matchesSuiteName(requestedSuites)
				let matchesFilter = loweredFilters.isEmpty || suite.matchesFilter(loweredFilters)
				return matchesSuite && matchesFilter
			}
			if selectedSuites.isEmpty {
				fputs("Error: no test suites matched the given --suite/--filter criteria. Pass --list to view available suites.\n", stderr)
				exit(2)
			}
		}

		let app = NSApplication.shared
		app.setActivationPolicy(.prohibited)
		let initialPasteboardChangeCount = NSPasteboard.general.changeCount
		let initialAutosaveKeys = snapshotStandardWindowPersistenceKeys()
		WindowFrameAutosave.autosaveEnabledProvider = { false }
		TestClipboardEnvironment.install()

		for suite in selectedSuites {
			resetSharedSingletons()
			suite.run()
			resetSharedSingletons()
		}

		TestClipboardEnvironment.teardown()
		let finalAutosaveKeys = snapshotStandardWindowPersistenceKeys()
		precondition(
			finalAutosaveKeys == initialAutosaveKeys,
			"Automated tests must not modify UserDefaults.standard window autosave or riarc.pref.* keys (before: \(initialAutosaveKeys.keys.sorted()), after: \(finalAutosaveKeys.keys.sorted()))"
		)
		let finalPasteboardChangeCount = NSPasteboard.general.changeCount
		precondition(
			finalPasteboardChangeCount == initialPasteboardChangeCount,
			"Automated tests must not mutate NSPasteboard.general (changeCount \(initialPasteboardChangeCount) -> \(finalPasteboardChangeCount))"
		)

		if isFiltered {
			let names = selectedSuites.map(\.name).joined(separator: ", ")
			print("Passed \(selectedSuites.count) test suite(s): \(names).")
		} else {
			print("All native client layout, interaction, and component tests passed cleanly.")
		}
	}

	static func resetSharedSingletons() {
		NavigationHistoryPreviewController.shared.resetForTesting()
		ArcTooltipController.shared.resetForTesting()
		MainMenuController.resetShared()
		LocalFileMetadataCache.shared.removeAll()
		RunLoop.main.run(until: Date())
	}

	private static func snapshotStandardWindowPersistenceKeys() -> [String: String] {
		var snapshot: [String: String] = [:]
		for (key, value) in UserDefaults.standard.dictionaryRepresentation()
		where key.hasPrefix("NSWindow Frame ") || key.hasPrefix("riarc.pref.") {
			snapshot[key] = String(describing: value)
		}
		return snapshot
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

			var editing = SidebarPresentation()
			editing.pinned = false
			editing.hasActiveTab = true
			precondition(!editing.visible)
			editing.setEditingInlineURLBar(true)
			precondition(editing.visible, "editing inline URL bar must keep floating sidebar visible")
			editing.setEditingInlineURLBar(false)
			precondition(!editing.visible, "clearing inline URL bar lock without hover must hide floating sidebar")

			editing.setEditingInlineURLBar(true)
			editing.pinned = true
			editing.togglePinned()
			precondition(!editing.editingInlineURLBar && !editing.visible, "collapsing sidebar must clear inline URL bar editing state")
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

		let floatingExpected = NSRect(x: 8, y: 8, width: 1000 - 16, height: 700 - 17)

		// Floating mode layout (8pt left/right/bottom, 9pt top bezel)
		presentation.pinned = false
		presentation.hasActiveTab = true
		presentation.hovered = false
		container.apply(presentation, animated: false)
		container.layout()
		precondition(ArcLayoutContainerView.topStageInset == 9 && ArcLayoutContainerView.windowBorderWidth == 1,
		             "stage top bezel must match Arc's 9pt spec and window border must be 1pt")
		precondition(container.stage.frame == floatingExpected, "floating mode must preserve the 8pt side/bottom and 9pt top insets")
		precondition(container.windowBorderView.frame == container.bounds &&
		             container.windowBorderView.layer?.borderWidth == 1.0 &&
		             container.windowBorderView.layer?.cornerCurve == .continuous &&
		             !container.windowBorderView.isHidden,
		             "1pt continuous window border overlay must match container bounds when not fullscreen")
		precondition(ArcLayoutContainerView.resolvedWindowCornerRadius(hostCornerRadius: 18, osMajorVersion: 26) == 18 &&
		             ArcLayoutContainerView.resolvedWindowCornerRadius(hostCornerRadius: 0, osMajorVersion: 26) == ArcLayoutContainerView.modernWindowCornerRadius &&
		             ArcLayoutContainerView.resolvedWindowCornerRadius(hostCornerRadius: 0, osMajorVersion: 15) == ArcLayoutContainerView.windowCornerRadius,
		             "window border corner radius must match host radius or OS-appropriate continuous window radius")

		// Floating mode hovered does not alter stage geometry
		presentation.hovered = true
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame == floatingExpected, "floating sidebar hover must not resize the stage")

		// Pinned mode layout: sidebar owns [0, width], stage begins at width with 8pt right inset
		presentation.pinned = true
		presentation.resize(to: 300)
		container.apply(presentation, animated: false)
		container.layout()
		precondition(container.stage.frame.minX == 300 && container.stage.frame.width == 1000 - 300 - 8,
		             "pinned sidebar must offset and shrink stage cleanly with 8pt right inset")
		precondition(container.sidebar.frame == NSRect(x: 0, y: 0, width: 300, height: 700),
		             "docked sidebar frame must span [0, presentation.width] across the full window height so internal top and bottom padding match floating mode")

		// Docked sidebar resize handle aligns centered on stage.frame.minX (left edge of web content stage card)
		precondition(!container.sidebarResizeHandle.isHidden,
		             "docked sidebar resize handle must be visible")
		precondition(abs(container.sidebarResizeHandle.frame.midX - container.stage.frame.minX) < 0.5,
		             "docked sidebar resize handle must center on stage.frame.minX")
		precondition(container.sidebarResizeHandle.frame.minY == container.stage.frame.minY &&
		             container.sidebarResizeHandle.frame.height == container.stage.frame.height,
		             "docked sidebar resize handle must span the vertical extent of the content stage")
		let stageLeftEdgePoint = NSPoint(x: container.stage.frame.minX, y: container.stage.frame.midY)
		precondition(container.hitTest(stageLeftEdgePoint) === container.sidebarResizeHandle,
		             "hit-testing the left edge of the content stage card must target sidebarResizeHandle")

		// Dragging the resize handle updates sidebar width and moves stage.frame.minX together
		container.sidebarResizeHandle.onBegin?()
		container.sidebarResizeHandle.onResizeDelta?(40)
		container.layout()
		precondition(container.presentation.width == 340 && container.stage.frame.minX == 340,
		             "dragging sidebarResizeHandle must resize sidebar and shift stage.frame.minX")
		precondition(abs(container.sidebarResizeHandle.frame.midX - container.stage.frame.minX) < 0.5,
		             "sidebarResizeHandle must track the updated stage.frame.minX")
		container.sidebarResizeHandle.onEnd?()
		presentation.resize(to: 300)
		container.apply(presentation, animated: false)
		container.layout()

		// Floating mode: hidden sidebar hides resize handle; hovered floating sidebar places handle on floating card right edge
		var floatingPres = presentation
		floatingPres.pinned = false
		floatingPres.hasActiveTab = true
		floatingPres.hovered = false
		container.apply(floatingPres, animated: false)
		container.layout()
		precondition(container.sidebarResizeHandle.isHidden,
		             "collapsed floating sidebar must hide sidebarResizeHandle")
		floatingPres.hovered = true
		container.apply(floatingPres, animated: false)
		container.layout()
		precondition(!container.sidebarResizeHandle.isHidden &&
		             abs(container.sidebarResizeHandle.frame.midX - container.sidebar.frame.maxX) < 0.5,
		             "revealed floating sidebar must align sidebarResizeHandle to the floating sidebar right edge")

		// HTML5 fullscreen hides sidebarResizeHandle and 1pt windowBorderView
		container.apply(presentation, animated: false)
		container.setHTML5FullScreen(true)
		container.layout()
		precondition(container.sidebarResizeHandle.isHidden && container.windowBorderView.isHidden,
		             "HTML5 fullscreen must hide sidebarResizeHandle and outer window border")
		container.setHTML5FullScreen(false)
		container.apply(presentation, animated: false)
		container.layout()
		precondition(!container.windowBorderView.isHidden)

		precondition(container.stageShadowView.frame == container.stage.frame && container.stageShadowView.layer?.masksToBounds == false,
		             "outer stage shadow view must match stage frame without clipping")
		precondition(container.stageBorderView.frame == container.stage.frame && container.stageBorderView.layer?.borderWidth == 0.5,
		             "outer stage hairline border must match stage frame")
		let stageMid = NSPoint(x: container.stage.frame.midX, y: container.stage.frame.midY)
		precondition(container.stageShadowView.hitTest(stageMid) == nil &&
		             container.stageBorderView.hitTest(stageMid) == nil &&
		             container.windowBorderView.hitTest(stageMid) == nil,
		             "stage shadow, hairline border, and window border overlays must pass pointer events through")

		// Visible toast must pass clicks through without intercepting stage or sidebar hits
		container.showToast("Copied Current URL", duration: 0)
		container.layoutSubtreeIfNeeded()
		precondition(container.isToastVisible)
		let toastMidPoint = NSPoint(x: container.toastContainer.frame.midX, y: container.toastContainer.frame.midY)
		precondition(container.toastContainer.hitTest(toastMidPoint) == nil,
		             "visible toastContainer must return nil from hitTest")
		precondition(container.hitTest(toastMidPoint) !== container.toastContainer,
		             "container hitTest over toast bounds must pass through to underlying views")
		container.dismissToast()
		precondition(!container.isToastVisible)

		// Bezel loading indicator sits centered over stage.frame.midX inside the 9pt top bezel (2.5pt top/bottom)
		precondition(container.bezelProgressView.isHidden)
		container.updateLoadingProgress(isLoading: true, progress: 0.45, animated: false)
		container.layoutSubtreeIfNeeded()
		precondition(!container.bezelProgressView.isHidden)
		precondition(container.bezelProgressView.frame.height == 4)
		let expectedInitialWidth: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 128 : 48
		precondition(abs(container.bezelProgressView.frame.width - expectedInitialWidth) <= 0.5)
		precondition(abs(container.bezelProgressView.frame.midX - container.stage.frame.midX) <= 0.5,
		             "bezel loading indicator must center over content stage midX, not full window bounds midX")
		precondition(abs(container.bezelProgressView.frame.minY - (container.stage.frame.maxY + 2.5)) <= 0.5,
		             "bezel loading indicator must sit 2.5pt above content stage inside the 9pt top bezel")
		precondition(abs((container.bounds.maxY - container.bezelProgressView.frame.maxY) - 2.5) <= 0.5,
		             "bezel loading indicator must leave 2.5pt margin below top window edge")
		let progressMid = NSPoint(x: container.bezelProgressView.frame.midX, y: container.bezelProgressView.frame.midY)
		precondition(container.bezelProgressView.hitTest(progressMid) == nil,
		             "bezel loading indicator must pass pointer events through")
		container.updateLoadingProgress(isLoading: false, progress: 1.0, animated: false)
		precondition(container.bezelProgressView.isHidden)
	}

	static func testTopBezelLoadingIndicatorStateMachine() {
		var state = BezelLoadingIndicatorState()
		precondition(!state.isActive && !state.evaluate(at: 0, reduceMotion: false).isVisible)

		// Phase 1: 48pt breathing pill for 2 cycles (3.10s total)
		state.setLoading(true, at: 10.0, reduceMotion: false)
		let p1Start = state.evaluate(at: 10.0, reduceMotion: false)
		precondition(p1Start.phase == .phase1Pulse && p1Start.isVisible && p1Start.trackWidth == 48.0)
		precondition(abs(p1Start.trackBackgroundAlpha - 0.0) < 0.001)

		let p1Peak = state.evaluate(at: 10.72, reduceMotion: false)
		precondition(p1Peak.phase == .phase1Pulse && p1Peak.trackWidth == 48.0)
		precondition(abs(p1Peak.trackBackgroundAlpha - 0.70) < 0.001)

		let p1Pause = state.evaluate(at: 11.48, reduceMotion: false)
		precondition(p1Pause.phase == .phase1Pulse && abs(p1Pause.trackBackgroundAlpha - 0.0) < 0.001)

		// Repeated setLoading(true) must not restart the active phase timer
		state.setLoading(true, at: 11.0, reduceMotion: false)
		let p1Cycle2Peak = state.evaluate(at: 10.0 + 1.55 + 0.72, reduceMotion: false)
		precondition(p1Cycle2Peak.phase == .phase1Pulse && abs(p1Cycle2Peak.trackBackgroundAlpha - 0.70) < 0.001)

		// Early completion during Phase 1 fades out cleanly at 48pt without expanding
		var earlyState = state
		earlyState.setLoading(false, at: 10.72, reduceMotion: false)
		let earlyMid = earlyState.evaluate(at: 10.82, reduceMotion: false)
		precondition(earlyMid.phase == .phase3ExitFromPhase1 && earlyMid.trackWidth == 48.0)
		precondition(abs(earlyMid.trackBackgroundAlpha - 0.35) < 0.02)
		let earlyDone = earlyState.advance(to: 10.95, reduceMotion: false)
		precondition(!earlyDone.isVisible && !earlyState.isActive)

		// Phase 2: Critically-damped expansion 48 -> 128pt + 375ms/375ms/375ms sweep cycles
		let p2StartTime = 13.10
		let p2ExpandMid = state.evaluate(at: p2StartTime + 0.1875, reduceMotion: false)
		precondition(p2ExpandMid.phase == .phase2Sweep)
		precondition(p2ExpandMid.trackWidth > 48.0 && p2ExpandMid.trackWidth < 128.0)
		precondition(abs(p2ExpandMid.trackBackgroundAlpha - 0.20) < 0.001)
		precondition(abs(p2ExpandMid.fillBackgroundAlpha - 0.72) < 0.001)
		precondition(abs(p2ExpandMid.fillStartFraction - 0.0) < 0.001 && abs(p2ExpandMid.fillEndFraction - 0.5) < 0.01)

		let p2WipeMid = state.evaluate(at: p2StartTime + 0.5625, reduceMotion: false)
		precondition(abs(p2WipeMid.fillStartFraction - 0.5) < 0.01 && abs(p2WipeMid.fillEndFraction - 1.0) < 0.001)

		let p2Rest = state.evaluate(at: p2StartTime + 0.90, reduceMotion: false)
		precondition(abs(p2Rest.fillEndFraction - p2Rest.fillStartFraction) < 0.001)
		precondition(p2Rest.trackWidth > 127.0 && p2Rest.containerAlpha > 0.99)

		let p2Cycle2 = state.evaluate(at: p2StartTime + 1.125 + 0.1875, reduceMotion: false)
		precondition(abs(p2Cycle2.fillStartFraction - 0.0) < 0.001 && abs(p2Cycle2.fillEndFraction - 0.5) < 0.01)

		// Phase 3 exit from Phase 2: 150ms flash (0.60 -> 0), 300ms shrink (-> 48pt) + fade (-> 0), live sweep
		let exitTime = p2StartTime + 1.125 + 0.15
		state.setLoading(false, at: exitTime, reduceMotion: false)
		let exitStart = state.evaluate(at: exitTime, reduceMotion: false)
		precondition(exitStart.phase == .phase3ExitFromPhase2)
		precondition(abs(exitStart.flashAlpha - 0.60) < 0.001)
		precondition(exitStart.trackWidth > 127.0)

		let exitAt75ms = state.evaluate(at: exitTime + 0.075, reduceMotion: false)
		precondition(abs(exitAt75ms.flashAlpha - 0.30) < 0.01)
		precondition(exitAt75ms.trackWidth < exitStart.trackWidth && exitAt75ms.trackWidth > 48.0)
		precondition(exitAt75ms.containerAlpha < exitStart.containerAlpha && exitAt75ms.containerAlpha > 0)
		precondition(exitAt75ms.fillEndFraction > exitStart.fillEndFraction,
		             "inner sweep must keep advancing smoothly during Phase 3 exit")

		let exitAt150ms = state.evaluate(at: exitTime + 0.150, reduceMotion: false)
		precondition(exitAt150ms.flashAlpha == 0.0 && exitAt150ms.isVisible)

		// Re-trigger during Phase 3 exit cleanly resets to Phase 1
		var retriggerState = state
		retriggerState.setLoading(true, at: exitTime + 0.10, reduceMotion: false)
		let restarted = retriggerState.evaluate(at: exitTime + 0.10, reduceMotion: false)
		precondition(restarted.phase == .phase1Pulse && restarted.trackWidth == 48.0 && restarted.flashAlpha == 0.0)

		let exitDone = state.advance(to: exitTime + 0.30, reduceMotion: false)
		precondition(!exitDone.isVisible && !state.isActive)

		// Reduce Motion: static 128pt width with gentle opacity fade and no sweep
		var rmState = BezelLoadingIndicatorState()
		rmState.setLoading(true, at: 20.0, reduceMotion: true)
		let rmMid = rmState.evaluate(at: 20.09, reduceMotion: true)
		precondition(rmMid.phase == .reduceMotionActive && rmMid.trackWidth == 128.0 && abs(rmMid.containerAlpha - 0.5) < 0.02)
		precondition(rmMid.fillStartFraction == 0.0 && rmMid.fillEndFraction == 1.0)
		rmState.setLoading(false, at: 21.0, reduceMotion: true)
		let rmExitMid = rmState.evaluate(at: 21.10, reduceMotion: true)
		precondition(rmExitMid.phase == .reduceMotionExit && rmExitMid.trackWidth == 128.0 && abs(rmExitMid.containerAlpha - 0.5) < 0.02)
		precondition(!rmState.advance(to: 21.25, reduceMotion: true).isVisible)

		// View-level geometry clamping, 90-degree inner fill corners, and monochrome bezel ink polarity
		let indicator = TopBezelLoadingIndicatorView()
		indicator.updateStageGeometry(stageFrame: NSRect(x: 200, y: 8, width: 100, height: 682), containerHeight: 700, topBezelHeight: 10)
		indicator.setLoading(true, animated: false, now: 100.0, reduceMotion: false)
		indicator.render(at: 104.2, reduceMotion: false)
		precondition(indicator.fillLayer.cornerRadius == 0, "inner fill layer must keep crisp 90-degree vertical edges")
		precondition(indicator.layer?.cornerRadius == 2.0 && indicator.layer?.masksToBounds == true)
		precondition(abs(indicator.frame.width - 68.0) <= 0.5, "narrow stage must clamp expanded width to max(24, stageWidth - 32)")
		precondition(abs(indicator.frame.midX - 250.0) <= 0.5, "clamped indicator must remain centered over stage midX")
		indicator.setLoading(false, animated: false, now: 104.3, reduceMotion: false)

		let lightAppearance = NSAppearance(named: .aqua)!
		let darkAppearance = NSAppearance(named: .darkAqua)!
		precondition(!BrowserAppearance.usesLightBezelInk(for: .default, effectiveAppearance: lightAppearance),
		             "light default bezel must use black monochrome ink")
		precondition(BrowserAppearance.usesLightBezelInk(for: .default, effectiveAppearance: darkAppearance),
		             "dark default bezel must use white monochrome ink")
		precondition(BrowserAppearance.usesLightBezelInk(for: .slate, effectiveAppearance: lightAppearance),
		             "dark slate Space bezel must use white monochrome ink even in light system mode")
		let lightSage = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.65, green: 0.69, blue: 0.64, alpha: 1.0)],
			intensityFactor: 0.8,
			noiseFactor: 0.0,
			isVibrant: false,
			appearance: nil
		)
		precondition(!BrowserAppearance.usesLightBezelInk(for: lightSage, effectiveAppearance: darkAppearance),
		             "bright light Space bezel must use black monochrome ink")
		let faintDarkOverLight = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.2, green: 0.2, blue: 0.2, alpha: 0.3)],
			intensityFactor: 0.0,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: nil
		)
		precondition(!BrowserAppearance.usesLightBezelInk(for: faintDarkOverLight, effectiveAppearance: lightAppearance),
		             "faint dark tint composited over light backdrop must resolve to black ink")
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
							let itemIDs = session.displayedItems.map(\.id)
							let handles = itemIDs.map { session.liveHandle(for: $0)! }
							session.sidebarSelectItem(itemIDs[selected])
							var remainingIDs = itemIDs
							var remainingHandles = handles
							let closedID = remainingIDs.remove(at: closed)
							let closedHandle = remainingHandles.remove(at: closed)
							let next = TabSelection.afterClosing(closed, active: selected, remaining: remainingHandles.count)
							let expected = next.map { remainingHandles[$0] }
							MockSessionSDK.detached.removeAll()
							switch route {
							case 0: session.sidebarCloseItem(closedID)
							case 1: session.perform(.closeTab())
							default: MockSessionSDK.emit(RI_CLOSE_REQUESTED, tab: closedHandle)
							}
							precondition(MockSessionSDK.live == Set(remainingHandles), "each close path must remove exactly the requested handle")
							precondition(MockSessionSDK.attached == expected, "closing active and background tabs must retain the correct attachment")
							precondition(MockSessionSDK.detached.isEmpty, "closing must not detach a destroyed tab or an unrelated background tab")
							session.perform(.reload())
							precondition(MockSessionSDK.reloaded == expected, "commands must target the surviving active handle after index changes")
							MockSessionSDK.emit(RI_CLOSE_REQUESTED, tab: closedHandle)
							let staleID = UUID()
							session.sidebarCloseItem(staleID)
							session.sidebarSelectItem(staleID)
							precondition(MockSessionSDK.attached == expected && MockSessionSDK.live == Set(remainingHandles),
							             "stale close events and unknown item IDs must leave the session unchanged")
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
			let tabID = session.displayedItems[0].id
			MockSessionSDK.failNextClose = true
			session.sidebarCloseItem(tabID)
			session.perform(.reload())
			precondition(MockSessionSDK.live == [2] && MockSessionSDK.attached == 2 && MockSessionSDK.reloaded == 2,
			             "a failed SDK close must retain the active tab and its attachment")
			session.perform(.closeTab())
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
			let itemIDs = session.displayedItems.map(\.id)
			let id0 = itemIDs[0]
			let id1 = itemIDs[1]
			let id2 = itemIDs[2]
			MockSessionSDK.detached.removeAll()
			session.sidebarMoveItem(id0, before: nil)
			session.perform(.reload())
			precondition(MockSessionSDK.reloaded == 4 && MockSessionSDK.attached == 4 && MockSessionSDK.detached.isEmpty,
			             "reordering must preserve the active contents without detaching it")
			precondition(session.displayedItems.map(\.id) == [id1, id2, id0], "moving to the end must update sidebar order")
			session.sidebarSelectItem(session.displayedItems[2].id)
			precondition(MockSessionSDK.attached == 2, "selecting moved item at end must attach its handle")
			session.sidebarMoveItem(id0, before: id1)
			precondition(session.displayedItems.map(\.id) == [id0, id1, id2], "moving upward must place the item before the requested target")
			session.sidebarSelectItem(session.displayedItems[0].id)
			precondition(MockSessionSDK.attached == 2, "selecting reordered first item must attach handle 2")
			session.sidebarMoveItem(id0, before: UUID())
			session.sidebarMoveItem(UUID(), before: id0)
			session.sidebarMoveItem(id0, before: id0)
			session.sidebarCloseItem(session.displayedItems[0].id)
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
		commandBar.layout()
		precondition(CommandBarView.compactWidth == 760, "command bar target width must match Arc (~760pt)")
		precondition(commandBar.panelFrame.width == CommandBarView.compactWidth, "command bar must use 760pt Arc width in wide windows")

		// Narrow windows must clamp Command Bar width with comfortable 32pt horizontal margins.
		commandBar.frame = NSRect(x: 0, y: 0, width: 680, height: 700)
		commandBar.layout()
		precondition(commandBar.panelFrame.width == 616 && commandBar.panelFrame.minX == 32,
		             "narrow window must clamp Command Bar width cleanly with 32pt side margins")
		commandBar.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
		commandBar.layout()

		commandBar.show(newTab: false, value: "https://example.com", theme: .ocean)
		precondition(commandBar.model.selectionFillColor != BrowserColors(isDark: false).commandSelection,
		             "themed space must tint Command Bar selection color")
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
			let id0 = session.displayedItems[0].id
			let id1 = session.displayedItems[1].id
			let window = NSApp.windows.first { $0.delegate === session }!
			let model = (window.contentView as! ArcLayoutContainerView).sidebar.model
			let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
			                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
			                              isPlanar: false, colorSpaceName: .deviceRGB,
			                              bytesPerRow: 0, bitsPerPixel: 0)!
			let blueColor = BrowserAppearance.resolveDeviceRGB(.systemBlue)
			for x in 0..<2 { for y in 0..<2 { bitmap.setColor(blueColor, atX: x, y: y) } }
			var png = bitmap.representation(using: .png, properties: [:])!
			MockSessionSDK.emitFavicon(png, tab: 2)
			png.resetBytes(in: 0..<png.count)
			let image = model.todayNodes[0].favicon!
			precondition(image.size.width == 2 && model.snapshot.locationFavicon == nil,
			             "borrowed PNG bytes must be decoded and retained on the matching background tab")
			session.sidebarSelectItem(id0)
			precondition(model.snapshot.locationFavicon === image,
			             "selecting a tab must show its SDK favicon in the address capsule")
			session.sidebarCloseItem(id0)
			MockSessionSDK.emitFavicon(Data(), tab: 2)
			precondition(model.todayNodes.count == 1 && model.todayNodes[0].id == id1 && model.todayNodes[0].favicon == nil,
			             "late favicon events for closed handles must not change the next tab")
			MockSessionSDK.emitFavicon(bitmap.representation(using: .png, properties: [:])!, tab: 3)
			precondition(model.snapshot.locationFavicon != nil, "active-tab favicon updates must reach the address capsule")
			MockSessionSDK.emitFavicon(Data(), tab: 3)
			precondition(model.todayNodes[0].favicon == nil && model.snapshot.locationFavicon == nil,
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
			precondition(!model.snapshot.hasActiveLiveTab && !model.snapshot.canGoBack && !model.snapshot.canGoForward)
			for _ in 0..<2 { MockSessionSDK.openTab() }
			let id0 = session.displayedItems[0].id
			let id1 = session.displayedItems[1].id
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_BACK | RI_NAV_IS_LOADING))
			precondition(!model.snapshot.canGoBack && !model.snapshot.isLoading,
			             "background navigation must not change the active tab's controls")
			session.sidebarSelectItem(id0)
			precondition(model.snapshot.canGoBack && !model.snapshot.canGoForward && model.snapshot.isLoading,
			             "switching tabs must restore that tab's history and loading state")
			model.perform(.stop())
			precondition(MockSessionSDK.stopped == 2, "the loading control must stop the active tab")
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_FORWARD))
			precondition(!model.snapshot.canGoBack && model.snapshot.canGoForward && !model.snapshot.isLoading,
			             "returning to the first history entry must disable Back and enable Forward")
			MockSessionSDK.emit(RI_NAVIGATION_STARTED, tab: 2)
			precondition(model.snapshot.isLoading)
			MockSessionSDK.emit(RI_NAVIGATION_FINISHED, tab: 2)
			precondition(!model.snapshot.isLoading)
			session.sidebarCloseItem(id0)
			MockSessionSDK.emit(RI_NAV_STATE_CHANGED, tab: 2, code: Int32(RI_NAV_CAN_GO_BACK))
			precondition(model.snapshot.activeItemID == id1 && model.snapshot.hasActiveLiveTab && !model.snapshot.canGoBack && !model.snapshot.canGoForward,
			             "late events for closed tabs must not enable the surviving tab's controls")
			session.sidebarCloseItem(id1)
			precondition(!model.snapshot.hasActiveLiveTab && !model.snapshot.isLoading)
		}
	}

	static func testStageTransition() {
		guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		container.layoutSubtreeIfNeeded()
		let content = NSView(frame: container.stage.webHostView.bounds)
		content.autoresizingMask = [.width, .height]
		container.stage.webHostView.addSubview(content)
		let dockedWidth = container.stage.frame.width
		let floatingFrame = NSRect(x: 8, y: 8, width: container.bounds.width - 16, height: container.bounds.height - 17)
		let floatingWidth = floatingFrame.width
		let verticalOrigin = container.stage.frame.minY
		let viewportHeight = container.stage.frame.height
		var state = container.presentation
		state.hasActiveTab = true
		state.togglePinned()
		container.apply(state)
		container.stepDockingTransition(progress: 0.0)
		precondition(abs(container.stage.frame.width - dockedWidth) < 0.01,
		             "undocking at progress 0.0 must start at docked geometry")
		container.stepDockingTransition(progress: 0.5)
		precondition(container.stage.frame.width > dockedWidth && container.stage.frame.width < floatingWidth,
		             "undocking must pass through intermediate native viewport sizes")
		precondition(container.stage.frame.minY == verticalOrigin && container.stage.frame.height == viewportHeight,
		             "sidebar animation must keep the vertical viewport fixed")
		precondition(container.stage.webHostView.frame == container.stage.bounds, "web host must resize with every transition frame")
		precondition(container.stage.overlayHostView.frame == container.stage.bounds, "overlay host must resize with every transition frame")
		precondition(content.frame == container.stage.webHostView.bounds, "attached content must resize with every transition frame")
		container.stepDockingTransition(progress: 1.0)
		precondition(container.stage.frame == floatingFrame, "completed undocking transition must reach floating geometry")

		state.togglePinned()
		container.apply(state)
		container.stepDockingTransition(progress: 0.0)
		precondition(container.stage.frame == floatingFrame, "docking at progress 0.0 must start at floating geometry")
		container.stepDockingTransition(progress: 0.5)
		precondition(container.stage.frame.width > dockedWidth && container.stage.frame.width < floatingWidth,
		             "docking must pass through intermediate native viewport sizes")
		let intermediate = container.stage.frame
		state.togglePinned()
		container.apply(state)
		precondition(container.stage.frame == intermediate, "reversing a transition must continue from the current viewport")
		container.stepDockingTransition(progress: 0.5)
		precondition(container.stage.frame.width > intermediate.width && container.stage.frame.width < floatingWidth,
		             "reversing must continue smoothly toward the new target width")
		container.stepDockingTransition(progress: 1.0)
		precondition(container.stage.frame == floatingFrame, "reversed transition must reach floating geometry")

		state.togglePinned()
		container.apply(state)
		container.stepDockingTransition(progress: 1.0)
		precondition(abs(container.stage.frame.width - dockedWidth) < 0.01, "completed docking transition must reach docked geometry")

		state.togglePinned()
		container.apply(state)
		container.apply(state, animated: false)
		precondition(container.stage.frame == floatingFrame, "nonanimated updates must finish an active transition immediately")
	}

	static func testTrafficLightFullscreenAndOwnership() {
		let window = ArcWindow()
		precondition(window.toolbar == nil, "ArcWindow must not attach an empty NSToolbar that expands NSTitlebarContainerView over webpages")
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		window.setContentSize(NSSize(width: 1000, height: 700))
		container.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		let titlebarButtons = kinds.compactMap { window.standardWindowButton($0) }
		precondition(titlebarButtons.count == 3, "window must expose all three standard traffic light buttons")

		window.placeTrafficLights(in: container.sidebar)
		let host = container.sidebar.trafficLightHost
		container.layoutSubtreeIfNeeded()
		host.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let buttons = host.managedButtons
		precondition(buttons.count == 3, "the sidebar must own a complete native window control group")
		precondition(titlebarButtons.allSatisfy(\.isHidden),
		             "titlebar-owned controls must remain hidden in windowed mode")
		precondition(buttons[0].target === window && buttons[0].action == #selector(NSWindow.performClose(_:)))
		precondition(buttons[1].target === window && buttons[1].action == #selector(NSWindow.performMiniaturize(_:)))

		// Collapsing an unpinned sidebar clears hover state and stops intercepting hits over webpages.
		host.setGroupHovered(true)
		var collapsed = container.presentation
		collapsed.hasActiveTab = true
		collapsed.togglePinned()
		container.apply(collapsed, animated: false)
		container.layoutSubtreeIfNeeded()
		host.layoutSubtreeIfNeeded()
		precondition(!host.isSidebarPresented && !host.isGroupHovered,
		             "collapsing the sidebar must mark host unpresented and clear stale group hover")
		precondition(titlebarButtons.allSatisfy(\.isHidden),
		             "collapsing the sidebar must keep titlebar-owned buttons hidden")
		let hostCenterInContainer = container.sidebar.convert(NSPoint(x: host.frame.midX, y: host.frame.midY), to: container)
		precondition(container.sidebar.hitTest(hostCenterInContainer) == nil,
		             "collapsed sidebar must not intercept pointer hits over the webpage")

		// Fullscreen enter -> fail (via NSWindowDelegate) must restore windowed visibility instead of leaving titlebar buttons exposed.
		NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
		precondition(titlebarButtons.allSatisfy { !$0.isHidden } && host.isHidden,
		             "entering fullscreen must expose native titlebar buttons and hide sidebar traffic lights")
		host.endFullScreenTransition()
		precondition(titlebarButtons.allSatisfy(\.isHidden) && !host.isHidden,
		             "failed fullscreen transition must re-hide titlebar buttons and restore sidebar traffic lights")

		// Fullscreen exit transition must also cleanly restore windowed traffic light ownership.
		NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
		precondition(titlebarButtons.allSatisfy { !$0.isHidden } && host.isHidden,
		             "willExitFullScreen must keep native titlebar buttons visible during transition")
		NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
		precondition(titlebarButtons.allSatisfy(\.isHidden) && !host.isHidden,
		             "didExitFullScreen must re-hide titlebar buttons and restore sidebar traffic lights")

		// Hovering to reveal the floating sidebar shows sidebar traffic lights while keeping titlebar buttons hidden.
		collapsed.setHovered(true)
		container.apply(collapsed, animated: false)
		container.layoutSubtreeIfNeeded()
		host.layoutSubtreeIfNeeded()
		precondition(host.isSidebarPresented && !host.isHidden && titlebarButtons.allSatisfy(\.isHidden),
		             "floating sidebar reveal must show sidebar-owned traffic lights while keeping titlebar buttons hidden")
	}

	static func testBrowserCommandsAndRouting() {
		let makeEvent: (String, NSEvent.ModifierFlags, UInt16) -> NSEvent = { chars, flags, keyCode in
			NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
			                 timestamp: 0, windowNumber: 0, context: nil,
			                 characters: chars, charactersIgnoringModifiers: chars,
			                 isARepeat: false, keyCode: keyCode)!
		}

		precondition(BrowserCommand(event: makeEvent("t", .command, 17)) == .newTab)
		precondition(BrowserCommand(event: makeEvent("l", .command, 37)) == .editLocation)
		precondition(BrowserCommand(event: makeEvent("w", .command, 13)) == .closeTab())
		precondition(BrowserCommand(event: makeEvent("r", .command, 15)) == .reload())
		precondition(BrowserCommand(event: makeEvent("R", [.command, .shift], 15)) == .reloadIgnoringCache())
		precondition(BrowserCommand(event: makeEvent(".", .command, 47)) == .stop())
		precondition(BrowserCommand(event: makeEvent("[", .command, 33)) == .back())
		precondition(BrowserCommand(event: makeEvent("]", .command, 30)) == .forward())
		precondition(BrowserCommand(event: makeEvent("s", .command, 1)) == .toggleSidebar)
		precondition(BrowserCommand(event: makeEvent("\t", .control, 48)) == .tabSwitcherForward)
		precondition(BrowserCommand(event: makeEvent("\t", [.control, .shift], 48)) == .tabSwitcherBackward)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 123)) == .selectPreviousSpace)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 124)) == .selectNextSpace)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 126)) == .selectPreviousTab)
		precondition(BrowserCommand(event: makeEvent("", [.command, .option, .numericPad], 125)) == .selectNextTab)
		precondition(BrowserCommand(event: makeEvent("q", .command, 12)) == .quit)
		precondition(BrowserCommand(event: makeEvent("x", .command, 7)) == nil)

		precondition(BrowserCommand.newTab.keyEquivalent == "t" && BrowserCommand.newTab.keyEquivalentModifierMask == .command)
		precondition(BrowserCommand.reloadIgnoringCache().keyEquivalent == "R" && BrowserCommand.reloadIgnoringCache().keyEquivalentModifierMask == [.command, .shift])
		precondition(BrowserCommand.selectNextTab.scope == .window)
		precondition(BrowserCommand.quit.scope == .application)
		precondition(BrowserCommand.reload().scope == .tab)

		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)

			precondition(NSApp.mainMenu != nil, "coordinator must install NSApp.mainMenu")
			let mainMenu = NSApp.mainMenu!
			let menuTitles = mainMenu.items.compactMap { $0.submenu?.title }
			precondition(
				menuTitles == ["RiArc", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Extensions", "Window", "Help"]
			)

			func findCommandItem(_ command: BrowserCommand, in menu: NSMenu) -> NSMenuItem? {
				for item in menu.items {
					if (item.representedObject as? BrowserCommand) == command, !item.isAlternate {
						return item
					}
					if let sub = item.submenu, let found = findCommandItem(command, in: sub) {
						return found
					}
				}
				return nil
			}
			let menuItem: (BrowserCommand) -> NSMenuItem = { command in
				if let found = findCommandItem(command, in: mainMenu) {
					return found
				}
				// Include alternate items (e.g., View -> Force Refresh the Page).
				func findIncludingAlternates(_ target: BrowserCommand, in menu: NSMenu) -> NSMenuItem? {
					for item in menu.items {
						if (item.representedObject as? BrowserCommand) == target {
							return item
						}
						if let sub = item.submenu, let found = findIncludingAlternates(target, in: sub) {
							return found
						}
					}
					return nil
				}
				return findIncludingAlternates(command, in: mainMenu)!
			}
			let validate: (BrowserCommand) -> Bool = { session.validateMenuItem(menuItem($0)) }

			precondition(validate(.newTab), "New Tab is available when the profile is ready")
			precondition(validate(.toggleSidebar))
			precondition(validate(.quit))
			precondition(validate(.closeTab()) && menuItem(.closeTab()).title == "Close Window",
			             "Close Tab must act as Close Window when no tab or overlay is open")
			precondition(!validate(.reload()), "Reload requires an open tab")
			precondition(!validate(.reloadIgnoringCache()), "Force Reload requires an open tab")
			precondition(!validate(.selectNextTab), "Switching tabs requires two open tabs")

			MockSessionSDK.openTab()
			session.sidebarSelectItem(session.displayedItems[0].id)
			precondition(validate(.closeTab()))
			precondition(validate(.reload()))
			precondition(validate(.editLocation))
			precondition(!validate(.selectNextTab))
			precondition(!validate(.selectPreviousTab))

			let window = NSApp.windows.first { $0.delegate === session } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView
			precondition(window.performKeyEquivalent(with: makeEvent("l", .command, 37)))
			precondition(!layout.commandBar.isHidden)
			precondition(window.performKeyEquivalent(with: makeEvent("w", .command, 13)))
			precondition(layout.commandBar.isHidden && MockSessionSDK.live == [2],
			             "Close Tab must dismiss the open command bar and keep the current tab")

			MockSessionSDK.openTab()
			precondition(validate(.selectNextTab))
			precondition(validate(.selectPreviousTab))
			layout.sidebar.model.perform(.reload(2))
			precondition(MockSessionSDK.reloaded == 2 && MockSessionSDK.attached == 3,
			             "Reloading a sidebar tab must target its row while preserving selection")
			layout.sidebar.model.perform(.closeTab(99))
			precondition(MockSessionSDK.live == [2, 3],
			             "A stale sidebar action must not close the selected tab")

			precondition(MockSessionSDK.attached == 3, "second tab selected on popup")
			session.perform(.selectNextTab)
			precondition(MockSessionSDK.attached == 2, "cycling next wrapped to first tab")
			session.perform(.selectNextTab)
			precondition(MockSessionSDK.attached == 3, "cycling next moved to second tab")
			session.perform(.selectPreviousTab)
			precondition(MockSessionSDK.attached == 2, "cycling prev wrapped back to first tab")

			let forceReload = menuItem(.reloadIgnoringCache())
			precondition(NSApp.sendAction(forceReload.action!, to: forceReload.target, from: forceReload))
			precondition(MockSessionSDK.reloaded == 2 && MockSessionSDK.reloadedFlags == 1, "force reload must pass mode 1")
		}
	}

	static func testContextMenuHandling() {
		MockSessionSDK.reset()
		var api = MockSessionSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let session = BrowserSessionCoordinator(api: pointer, showWindow: false)
			defer { session.stop() }
			MockSessionSDK.emit(RI_PROFILE_READY)

			MockSessionSDK.emitContextMenu(tab: 99, reqID: 1001, linkURL: "https://example.com")
			precondition(MockSessionSDK.contextMenuDismissed?.0 == 99 && MockSessionSDK.contextMenuDismissed?.1 == 1001,
			             "context menu on non-active tab must be dismissed immediately")

			MockSessionSDK.openTab()
			session.sidebarSelectItem(session.displayedItems[0].id)
			let window = NSApp.windows.first { $0.delegate === session } as! ArcWindow
			let layout = window.contentView as! ArcLayoutContainerView
			session.perform(.editLocation)
			precondition(!layout.commandBar.isHidden)
			MockSessionSDK.emitContextMenu(tab: 2, reqID: 1002, srcURL: "https://example.com/a.png")
			precondition(MockSessionSDK.contextMenuDismissed?.0 == 2 && MockSessionSDK.contextMenuDismissed?.1 == 1002,
			             "context menu requested while command bar is open must be dismissed immediately")
			session.perform(.closeTab())
			precondition(layout.commandBar.isHidden)

			MockSessionSDK.newTabOnExecute = 10
			var execOutTab: ri_handle = 0
			let execStatus = pointer.pointee.tab_context_menu_execute?(2, 1003, RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB, 0, &execOutTab) ?? RI_FAILED
			precondition(execStatus == RI_OK && execOutTab == 10 && MockSessionSDK.live.contains(10),
			             "executing OPEN_LINK_NEW_TAB must create and return new tab handle")

			MockSessionSDK.newTabOnExecute = 11
			var imageOutTab: ri_handle = 0
			let imageStatus = pointer.pointee.tab_context_menu_execute?(2, 1004, RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB, 0, &imageOutTab) ?? RI_FAILED
			precondition(imageStatus == RI_OK && imageOutTab == 11 && MockSessionSDK.live.contains(11),
			             "executing OPEN_IMAGE_NEW_TAB must create and return new tab handle")

			MockSessionSDK.newTabOnExecute = 12
			var searchOutTab: ri_handle = 0
			let searchStatus = pointer.pointee.tab_context_menu_execute?(2, 1005, RI_CONTEXT_ACTION_SEARCH_WEB, 0, &searchOutTab) ?? RI_FAILED
			precondition(searchStatus == RI_OK && searchOutTab == 12 && MockSessionSDK.live.contains(12),
			             "executing SEARCH_WEB must create and return search tab handle")

			var dynOutTab: ri_handle = 0
			let dynStatus = pointer.pointee.tab_context_menu_execute?(2, 1006, RI_CONTEXT_ACTION_DYNAMIC, 9001, &dynOutTab) ?? RI_FAILED
			precondition(dynStatus == RI_OK && MockSessionSDK.dynamicMenuExecuted?.2 == 9001,
			             "executing dynamic context menu action must forward command id")
		}
	}

	static func testSidebarResizeHandleCancelsDragOnFocusLossAndHide() {
		let window = ArcWindow()
		window.setFrame(NSRect(x: -4000, y: -4000, width: 1000, height: 700), display: false)
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let handle = container.subviews.compactMap { $0 as? SidebarResizeHandle }.first!
		let makeMouseEvent: (NSEvent.EventType, CGFloat) -> NSEvent = { type, x in
			NSEvent.mouseEvent(
				with: type,
				location: NSPoint(x: x, y: 200),
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: 1,
				clickCount: 1,
				pressure: 1
			)!
		}

		let startWidth = container.presentation.width
		// 1. Window resigning key mid-drag cancels drag cleanly without mouseUp.
		handle.mouseDown(with: makeMouseEvent(.leftMouseDown, startWidth))
		handle.mouseDragged(with: makeMouseEvent(.leftMouseDragged, startWidth + 24))
		precondition(handle.isDragging && container.presentation.interacting,
		             "active sidebar resize drag must set dragging and interacting states")
		let widthAfterFirstDrag = container.presentation.width
		precondition(widthAfterFirstDrag > startWidth)

		NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
		precondition(!handle.isDragging && !container.presentation.interacting,
		             "resigning key window mid-drag must clear sidebar resize drag state")

		handle.mouseDragged(with: makeMouseEvent(.leftMouseDragged, startWidth + 80))
		precondition(container.presentation.width == widthAfterFirstDrag,
		             "stale mouseDragged events after focus-loss cancellation must be ignored")

		// 2. App resigning active mid-drag cancels drag cleanly without mouseUp.
		handle.mouseDown(with: makeMouseEvent(.leftMouseDown, widthAfterFirstDrag))
		precondition(handle.isDragging && container.presentation.interacting)
		NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
		precondition(!handle.isDragging && !container.presentation.interacting,
		             "app resigning active mid-drag must clear sidebar resize drag state")

		// 3. Hiding resize handle mid-drag cancels drag cleanly without mouseUp.
		handle.mouseDown(with: makeMouseEvent(.leftMouseDown, widthAfterFirstDrag))
		precondition(handle.isDragging && container.presentation.interacting)
		handle.isHidden = true
		precondition(!handle.isDragging && !container.presentation.interacting,
		             "hiding sidebar resize handle mid-drag must clear drag state")
	}
}

private enum MockSessionSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var live: Set<ri_handle> = []
	static var nextHandle: ri_handle = 2
	static var attached: ri_handle?
	static var reloaded: ri_handle?
	static var reloadedFlags: Int32 = 0
	static var stopped: ri_handle?
	static var detached: [ri_handle] = []
	static var failNextClose = false
	static var contextMenuExecuted: (ri_handle, UInt64, ri_context_menu_action)?
	static var dynamicMenuExecuted: (ri_handle, UInt64, Int32)?
	static var contextMenuDismissed: (ri_handle, UInt64)?
	static var newTabOnExecute: ri_handle?

	static func reset() {
		callback = nil
		context = nil
		live.removeAll()
		nextHandle = 2
		attached = nil
		reloaded = nil
		reloadedFlags = 0
		stopped = nil
		detached.removeAll()
		failNextClose = false
		contextMenuExecuted = nil
		dynamicMenuExecuted = nil
		contextMenuDismissed = nil
		newTabOnExecute = nil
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
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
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
		api.tab_reload = { handle, flags in
			precondition(MockSessionSDK.live.contains(handle), "commands must not target destroyed handles")
			MockSessionSDK.reloaded = handle
			MockSessionSDK.reloadedFlags = flags
			return RI_OK
		}
		api.tab_stop = { handle in
			precondition(MockSessionSDK.live.contains(handle), "stop must target a live handle")
			MockSessionSDK.stopped = handle
			return RI_OK
		}
		api.tab_context_menu_execute = { tab, reqID, action, dynamicID, outTab in
			MockSessionSDK.contextMenuExecuted = (tab, reqID, action)
			if action == RI_CONTEXT_ACTION_DYNAMIC {
				MockSessionSDK.dynamicMenuExecuted = (tab, reqID, dynamicID)
				outTab?.pointee = tab
				return RI_OK
			}
			if action == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB ||
			   action == RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB ||
			   action == RI_CONTEXT_ACTION_SEARCH_WEB {
				let handle = MockSessionSDK.newTabOnExecute ?? MockSessionSDK.nextHandle
				if MockSessionSDK.newTabOnExecute == nil {
					MockSessionSDK.nextHandle += 1
				}
				MockSessionSDK.live.insert(handle)
				outTab?.pointee = handle
			}
			return RI_OK
		}
		api.tab_context_menu_dismiss = { tab, reqID in
			MockSessionSDK.contextMenuDismissed = (tab, reqID)
			return RI_OK
		}
		api.tab_execute_edit_command = { tab, cmd in
			return RI_OK
		}
		return api
	}

	static func emitContextMenu(tab: ri_handle, reqID: UInt64, x: Int32 = 100, y: Int32 = 100,
	                            linkURL: String = "", srcURL: String = "",
	                            selectionText: String = "", isEditable: Bool = false) {
		linkURL.withCString { link in
			srcURL.withCString { src in
				selectionText.withCString { sel in
					var data = ri_context_menu_data()
					data.x = x
					data.y = y
					data.link_url = link.pointee == 0 ? nil : link
					data.src_url = src.pointee == 0 ? nil : src
					data.selection_text = sel.pointee == 0 ? nil : sel
					var flags: UInt64 = 0
					if isEditable {
						flags |= UInt64(RI_CONTEXT_FLAG_EDITABLE | RI_CONTEXT_FLAG_CAN_UNDO |
						                RI_CONTEXT_FLAG_CAN_REDO | RI_CONTEXT_FLAG_CAN_CUT |
						                RI_CONTEXT_FLAG_CAN_COPY | RI_CONTEXT_FLAG_CAN_PASTE)
					} else if !selectionText.isEmpty {
						flags |= UInt64(RI_CONTEXT_FLAG_CAN_COPY)
					}
					data.flags = flags

					var event = ri_event()
					event.struct_size = UInt32(MemoryLayout<ri_event>.size)
					event.type = RI_CONTEXT_MENU_REQUESTED
					event.profile = 1
					event.tab = tab
					event.request_id = reqID
					withUnsafePointer(to: &data) { dataPtr in
						event.context_menu = dataPtr
						withUnsafePointer(to: &event) { eventPtr in
							callback?(context, eventPtr)
						}
					}
				}
			}
		}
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
		let greenColor = BrowserAppearance.resolveDeviceRGB(.systemGreen)
		for x in 0..<side {
			for y in 0..<side {
				bitmap.setColor(greenColor, atX: x, y: y)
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
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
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
