import AppKit
import Foundation

enum StagePeekLittleArcParityTests {
	static func runAll() {
		testPeekSwipeGestureRubberbandAndDismissCallbacks()
		testPeekHTML5FullScreenHidesActionRail()
		testSplitPaneMinimumWidthFloorAndDividerDoubleClickEqualize()
		testSplitPaneFocusControlsVisibility()
		testSinglePaneVerticalAndHorizontalDropZones()
		testLittleArcSearchPromoteDestinationAndEscapeDismiss()
		testLittleArcInitialSizingAndBlankExpansion()
		testExtensionsViewStateTogglePinCallback()
	}

	private static func testPeekSwipeGestureRubberbandAndDismissCallbacks() {
		let peek = StagePeekContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		peek.model.isPresented = true
		peek.syncVisibilityAndLayout()

		var swipedDismissCount = 0
		var regularDismissCount = 0
		peek.model.onSwipedRightToDismiss = { swipedDismissCount += 1 }
		peek.model.onDismiss = { regularDismissCount += 1 }

		// Leftward swipe applies rubberband resistance rather than 1:1 translation.
		peek.handleSwipeGesture(deltaX: -100, phase: .began)
		precondition(peek.swipeOffsetX < 0 && peek.swipeOffsetX > -100, "leftward swipe must rubberband")
		peek.handleSwipeGesture(deltaX: 0, phase: .ended)
		precondition(peek.swipeOffsetX == 0 && swipedDismissCount == 0 && regularDismissCount == 0)

		// Short rightward swipe cancels cleanly without dismissing.
		peek.handleSwipeGesture(deltaX: 40, phase: .began)
		peek.handleSwipeGesture(deltaX: 20, phase: .changed)
		peek.handleSwipeGesture(deltaX: 0, phase: .ended)
		precondition(peek.swipeOffsetX == 0 && swipedDismissCount == 0 && regularDismissCount == 0)

		// Rightward swipe past threshold triggers onSwipedRightToDismiss.
		peek.handleSwipeGesture(deltaX: 240, phase: .began)
		peek.handleSwipeGesture(deltaX: 0, phase: .ended)
		precondition(swipedDismissCount == 1 && regularDismissCount == 0, "swipe-right past threshold must invoke swipe dismiss callback")

		// Fallback to onDismiss when onSwipedRightToDismiss is unset.
		peek.model.onSwipedRightToDismiss = nil
		peek.handleSwipeGesture(deltaX: 240, phase: .began)
		peek.handleSwipeGesture(deltaX: 0, phase: .ended)
		precondition(regularDismissCount == 1, "swipe-right dismiss must fall back to onDismiss when swipe handler is nil")
	}

	private static func testPeekHTML5FullScreenHidesActionRail() {
		let peek = StagePeekContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		peek.model.isPresented = true
		peek.syncVisibilityAndLayout()

		precondition(!peek.actionRailHostingView.isHidden)
		peek.setHTML5FullScreen(true)
		precondition(peek.actionRailHostingView.isHidden, "HTML5 fullscreen must hide floating Peek action rail")
		precondition(peek.cardView.frame == peek.bounds)

		peek.setHTML5FullScreen(false)
		precondition(!peek.actionRailHostingView.isHidden, "exiting HTML5 fullscreen must restore Peek action rail")
		precondition(peek.cardView.frame.height < peek.bounds.height)
	}

	private static func testSplitPaneMinimumWidthFloorAndDividerDoubleClickEqualize() {
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let idA = UUID()
		let idB = UUID()
		var committedRatios: [Double]?
		stage.onCommitSplitRatios = { committedRatios = $0 }

		let descriptors = [
			StagePaneDescriptor(itemID: idA, title: "A", urlString: "https://a.example/", isFocused: true),
			StagePaneDescriptor(itemID: idB, title: "B", urlString: "https://b.example/", isFocused: false)
		]
		stage.setSplitPanes(descriptors, ratios: [0.5, 0.5], orientation: .horizontal, theme: .default)
		stage.layoutSubtreeIfNeeded()

		// Extreme drag left must still respect the 220pt minimum pane width floor.
		stage.applyDividerDragDelta(paneIndex: 0, delta: -480)
		stage.layoutSubtreeIfNeeded()
		let leftWidth = stage.paneView(for: idA)!.frame.width
		let rightWidth = stage.paneView(for: idB)!.frame.width
		precondition(leftWidth >= SplitGroupRecord.minPaneWidth - 1, "left pane must stay at or above 220pt minimum width")
		precondition(rightWidth >= SplitGroupRecord.minPaneWidth - 1, "right pane must stay at or above 220pt minimum width")

		// Double-clicking divider equalizes ratios and commits.
		let divider = stage.splitDividerViews[0]
		let doubleClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			eventNumber: 1,
			clickCount: 2,
			pressure: 1
		)!
		divider.mouseDown(with: doubleClick)
		precondition(abs(stage.splitRatios[0] - 0.5) < 0.001 && abs(stage.splitRatios[1] - 0.5) < 0.001)
		precondition(committedRatios != nil && abs(committedRatios![0] - 0.5) < 0.001)
	}

	private static func testSplitPaneFocusControlsVisibility() {
		let focusedModel = StagePaneHeaderModel(title: "A", urlString: "https://a.example/", isFocused: true)
		let unfocusedModel = StagePaneHeaderModel(title: "B", urlString: "https://b.example/", isFocused: false)

		precondition(focusedModel.showsReloadButton && focusedModel.showsSiteControlsButton && focusedModel.showsSplitOptionsButton,
		             "focused split pane must show controls without hover")
		precondition(!unfocusedModel.showsReloadButton && !unfocusedModel.showsSiteControlsButton && !unfocusedModel.showsSplitOptionsButton,
		             "unfocused split pane must hide controls until hovered")

		unfocusedModel.isHeaderHovered = true
		precondition(unfocusedModel.showsReloadButton && unfocusedModel.showsSiteControlsButton && unfocusedModel.showsSplitOptionsButton,
		             "hovering unfocused split pane must reveal controls")
	}

	private static func testSinglePaneVerticalAndHorizontalDropZones() {
		let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
		let anchor = UUID()
		let external = UUID()
		let context = StageSplitDropContext(draggedItemID: external, activePaneIDs: [anchor])

		let topRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 660), stageBounds: bounds, context: context)!
		precondition(topRes.target == .createSplit(anchorItemID: anchor, slotIndex: 0) && topRes.orientation == .vertical)

		let bottomRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 40), stageBounds: bounds, context: context)!
		precondition(bottomRes.target == .createSplit(anchorItemID: anchor, slotIndex: 1) && bottomRes.orientation == .vertical)

		let leftRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 200, y: 350), stageBounds: bounds, context: context)!
		precondition(leftRes.target == .createSplit(anchorItemID: anchor, slotIndex: 0) && leftRes.orientation == .horizontal)

		let rightRes = StageSplitDropGeometry.resolve(point: CGPoint(x: 800, y: 350), stageBounds: bounds, context: context)!
		precondition(rightRes.target == .createSplit(anchorItemID: anchor, slotIndex: 1) && rightRes.orientation == .horizontal)

		let selfContext = StageSplitDropContext(draggedItemID: anchor, activePaneIDs: [anchor])
		precondition(StageSplitDropGeometry.resolve(point: CGPoint(x: 500, y: 660), stageBounds: bounds, context: selfContext) == nil)
	}

	private final class SpyLittleArcDelegate: LittleArcWindowDelegate {
		var closeCount = 0
		var promoted: [(UUID?, LittleArcPromoteDestination)] = []

		func littleArcWindowDidRequestClose(_ controller: LittleArcWindowController) { closeCount += 1 }
		func littleArcWindowDidRequestPromote(_ controller: LittleArcWindowController, toSpaceID spaceID: UUID?) {
			promoted.append((spaceID, .today))
		}
		func littleArcWindowDidRequestPromote(_ controller: LittleArcWindowController, toSpaceID spaceID: UUID?, destination: LittleArcPromoteDestination) {
			promoted.append((spaceID, destination))
		}
		func littleArcWindowDidRequestNavigate(_ controller: LittleArcWindowController, input: String) {}
		func littleArcWindowDidRequestBack(_ controller: LittleArcWindowController) {}
		func littleArcWindowDidRequestForward(_ controller: LittleArcWindowController) {}
		func littleArcWindowDidRequestReload(_ controller: LittleArcWindowController, ignoreCache: Bool) {}
		func littleArcWindowDidRequestStop(_ controller: LittleArcWindowController) {}
		func littleArcWindowDidRequestCopyURL(_ controller: LittleArcWindowController) {}
		func littleArcWindowDidRequestNewLittleArc(_ controller: LittleArcWindowController) {}
		func littleArcWindow(_ controller: LittleArcWindowController, didRespondToPermission requestID: UInt64, decision: ri_permission_decision) {}
	}

	private static func testLittleArcSearchPromoteDestinationAndEscapeDismiss() {
		let profileA = UUID()
		let profileB = UUID()
		let s1 = LittleArcSpaceOption(id: UUID(), profileID: profileA, name: "Work", profileName: "Main", iconName: "briefcase.fill", theme: .ocean, showProfileName: true)
		let s2 = LittleArcSpaceOption(id: UUID(), profileID: profileB, name: "Personal", profileName: "Home", iconName: "house.fill", theme: .default, showProfileName: true)

		let controller = LittleArcWindowController(
			tabHandle: 1,
			profileID: profileA,
			urlString: "https://example.com",
			title: "Example",
			availableSpaces: [s1, s2],
			targetSpaceID: s1.id,
			showWindow: false
		)
		let spy = SpyLittleArcDelegate()
		controller.delegate = spy

		// Search matches Space name or Profile name.
		controller.model.moveSearchQuery = "home"
		precondition(controller.model.filteredSpaces == [s2])
		controller.model.moveSearchQuery = "WORK"
		precondition(controller.model.filteredSpaces == [s1])
		controller.model.moveSearchQuery = ""
		precondition(controller.model.filteredSpaces.count == 2)

		// Promote forwards explicit destination.
		controller.model.promote(to: s2.id, destination: .pinned)
		precondition(spy.promoted.count == 1 && spy.promoted[0].0 == s2.id && spy.promoted[0].1 == .pinned)

		// Escape dismisses open popover first, then cancels URL editing, then closes loaded window.
		let escEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "\u{1b}",
			charactersIgnoringModifiers: "\u{1b}",
			isARepeat: false,
			keyCode: 53
		)!

		controller.model.showingMovePopover = true
		precondition(controller.handleKeyEquivalent(escEvent))
		precondition(!controller.model.showingMovePopover && spy.closeCount == 0)

		controller.model.beginEditingURL()
		precondition(controller.handleKeyEquivalent(escEvent))
		precondition(!controller.model.isEditingURL && spy.closeCount == 0)

		precondition(controller.handleKeyEquivalent(escEvent))
		precondition(spy.closeCount == 1, "Esc on idle loaded Little Arc must request close")
	}

	private static func testLittleArcInitialSizingAndBlankExpansion() {
		let smallScreen = NSRect(x: 0, y: 0, width: 1000, height: 700)
		let clamped = LittleArcWindowController.clampedInitialSize(isBlank: false, visibleScreenFrame: smallScreen)
		precondition(clamped.width <= smallScreen.width - 24 && clamped.height <= smallScreen.height - 24)

		let blankSize = LittleArcWindowController.clampedInitialSize(isBlank: true, visibleScreenFrame: NSRect(x: 0, y: 0, width: 1440, height: 900))
		precondition(blankSize == LittleArcWindowController.blankContentSize)

		let blankController = LittleArcWindowController(
			tabHandle: 2,
			profileID: UUID(),
			urlString: "",
			availableSpaces: [],
			targetSpaceID: nil,
			showWindow: false
		)
		precondition(blankController.window?.minSize == LittleArcWindowController.blankContentSize)
		blankController.updateProvisionalURL("https://example.org")
		precondition(blankController.window?.minSize == LittleArcWindowController.minimumWindowSize)
	}

	private static func testExtensionsViewStateTogglePinCallback() {
		let state = ExtensionsViewState()
		var toggled: [(String, Bool)] = []
		state.onTogglePin = { id, pinned in toggled.append((id, pinned)) }
		state.onTogglePin?("ext_1", true)
		state.onTogglePin?("ext_1", false)
		precondition(toggled.count == 2 && toggled[0].0 == "ext_1" && toggled[0].1 == true && toggled[1].1 == false)
	}
}
