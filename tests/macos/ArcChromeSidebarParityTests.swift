import AppKit
import SwiftUI

enum ArcChromeSidebarParityTests {
	static func runAll() {
		testFavoritesGridColumnCapBehavior()
		testFloatingSidebarRevealZones()
		testSpaceHeaderHiddenStateIsolation()
		testEmptyStageHidesShadowLayer()
		print("ArcChromeSidebarParityTests: all checks passed")
	}

	private static func testFavoritesGridColumnCapBehavior() {
		for width in [CGFloat(260), 320, 420, 800] {
			precondition(
				SidebarFavoritesGridView.columnCount(for: width) <= 3,
				"Favorites grid must never exceed 3 columns (got \(SidebarFavoritesGridView.columnCount(for: width)) at width \(width))"
			)
			precondition(
				SidebarFavoritesGridView.columnCount(for: 12, containerWidth: width) <= 3,
				"Favorites grid item column count must never exceed 3 columns"
			)
		}
	}

	private static func testFloatingSidebarRevealZones() {
		var tracker = SidebarPointerTracker()
		precondition(tracker.shouldReveal(x: 9, y: 300, containerHeight: 800, timestamp: 1.0), "Left bezel x<=10 must reveal")
		tracker.reset()
		precondition(tracker.shouldReveal(x: 65, y: 780, containerHeight: 800, timestamp: 2.0), "Top-left traffic light zone must reveal")
		tracker.reset()
		precondition(!tracker.shouldReveal(x: 65, y: 300, containerHeight: 800, timestamp: 3.0), "Interior pointer must not reveal without velocity")
	}

	private static func testSpaceHeaderHiddenStateIsolation() {
		let spaceA = UUID()
		let spaceB = UUID()
		let model = SidebarViewModel()
		precondition(!model.isSpaceHeaderHidden(spaceA))
		precondition(!model.isSpaceHeaderHidden(spaceB))
		model.toggleSpaceHeaderHidden(spaceA)
		precondition(model.isSpaceHeaderHidden(spaceA))
		precondition(!model.isSpaceHeaderHidden(spaceB), "Hiding Space A header must not affect Space B")
		model.toggleSpaceHeaderHidden(spaceA)
		precondition(!model.isSpaceHeaderHidden(spaceA))
	}

	private static func testEmptyStageHidesShadowLayer() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		container.layoutSubtreeIfNeeded()
		precondition(
			container.stage.showsEmptyBackdrop,
			"Fresh ContentStageView must display empty backdrop"
		)
		precondition(
			container.stageShadowView.isHidden,
			"Empty stage must hide drop shadow to avoid muddy empty backdrop"
		)
	}
}
