import AppKit
import SwiftUI

enum ArcChromeSidebarParityTests {
	static func runAll() {
		testFavoritesGridColumnCapBehavior()
		testTrafficLightRestingMonochromeIsolation()
		testNoiseTextureCyclingAndNotification()
		testFloatingSidebarRevealZones()
		testNestedRowPillIndentationLayout()
		testSpaceSwitcherDotCompressionPreservesCustomIcons()
		testSpaceHeaderHiddenStateIsolation()
		testEmptyStageRetainsShadowLayer()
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

	private static func testTrafficLightRestingMonochromeIsolation() {
		for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
			let appearance = NSAppearance(named: appearanceName)
			let style = BrowserAppearance.trafficLightRestingStyle(for: .default, effectiveAppearance: appearance)
			precondition(
				style.nativeButtonAlpha == 0.0,
				"Native traffic lights must be fully transparent at rest to prevent colored halo bleed"
			)
			let srgb = style.coreFillColor.usingColorSpace(.sRGB)!
			precondition(
				abs(srgb.redComponent - srgb.greenComponent) < 0.001
					&& abs(srgb.greenComponent - srgb.blueComponent) < 0.001,
				"Resting traffic light circles must be pure monochrome"
			)
		}
	}

	private static func testNoiseTextureCyclingAndNotification() {
		let original = BrowserAppearance.activeNoiseTexture
		defer { BrowserAppearance.setNoiseTexture(original) }

		var notificationCount = 0
		let observer = NotificationCenter.default.addObserver(
			forName: BrowserAppearance.noiseTextureDidChangeNotification,
			object: nil,
			queue: .main
		) { _ in
			notificationCount += 1
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		BrowserAppearance.setNoiseTexture(.grain)
		let startCount = notificationCount
		var seen: [BrowserAppearance.NoiseTexture] = [.grain]
		for _ in 0..<BrowserAppearance.NoiseTexture.allCases.count {
			seen.append(BrowserAppearance.cycleNoiseTexture())
		}
		precondition(
			Set(seen.dropLast()).count == 4,
			"Noise texture cycle must visit all 4 distinct textures"
		)
		precondition(
			seen.last == .grain,
			"Noise texture cycle must wrap back to grain"
		)
		precondition(
			notificationCount == startCount + 4,
			"Each texture cycle must emit noiseTextureDidChangeNotification"
		)
	}

	private static func testFloatingSidebarRevealZones() {
		var tracker = SidebarPointerTracker()
		precondition(tracker.shouldReveal(x: 9, y: 300, containerHeight: 800, timestamp: 1.0), "Left bezel x<=10 must reveal")
		tracker.reset()
		precondition(tracker.shouldReveal(x: 65, y: 780, containerHeight: 800, timestamp: 2.0), "Top-left traffic light zone must reveal")
		tracker.reset()
		precondition(!tracker.shouldReveal(x: 65, y: 300, containerHeight: 800, timestamp: 3.0), "Interior pointer must not reveal without velocity")
	}

	private static func testNestedRowPillIndentationLayout() {
		let spaceID = UUID()
		let folderID = UUID()
		let childTabID = UUID()
		let splitA = UUID()
		let splitB = UUID()
		let splitGroupID = UUID()

		let childTab = SidebarTreeNode(id: childTabID, kind: .tab, title: "Child", depth: 1, section: .pinned)
		let nestedSplitA = SidebarTreeNode(
			id: splitA,
			kind: .tab,
			title: "Split A",
			depth: 1,
			section: .pinned,
			splitGroupID: splitGroupID,
			splitOrder: 0
		)
		let nestedSplitB = SidebarTreeNode(
			id: splitB,
			kind: .tab,
			title: "Split B",
			depth: 1,
			section: .pinned,
			splitGroupID: splitGroupID,
			splitOrder: 1
		)
		let folder = SidebarTreeNode(
			id: folderID,
			kind: .folder,
			title: "Folder",
			isCollapsed: false,
			depth: 0,
			section: .pinned,
			children: [childTab, nestedSplitA, nestedSplitB]
		)
		let snapshot = SidebarSnapshot(
			activeSpaceID: spaceID,
			pinnedNodes: [folder],
			animated: false
		)
		let model = SidebarViewModel(frozenSnapshot: snapshot)
		let sidebarWidth: CGFloat = 280
		let folderLayout = SidebarTabListView.resolvedItemLayout(for: folderID, in: model, sidebarWidth: sidebarWidth)!
		let childLayout = SidebarTabListView.resolvedItemLayout(for: childTabID, in: model, sidebarWidth: sidebarWidth)!
		let splitALayout = SidebarTabListView.resolvedItemLayout(for: splitA, in: model, sidebarWidth: sidebarWidth)!
		let splitBLayout = SidebarTabListView.resolvedItemLayout(for: splitB, in: model, sidebarWidth: sidebarWidth)!

		let expectedIndent = SidebarAppearance.folderIndentWidth
		precondition(
			abs((childLayout.rectInTabListContent.minX - folderLayout.rectInTabListContent.minX) - expectedIndent) < 0.01,
			"Nested tab pill must indent leading edge outside background"
		)
		precondition(
			abs(childLayout.rectInTabListContent.maxX - folderLayout.rectInTabListContent.maxX) < 0.01,
			"Nested tab pill trailing edge must remain aligned with parent row"
		)
		precondition(
			splitALayout.depth == 1 && splitALayout.rectInTabListContent.minX > folderLayout.rectInTabListContent.minX + expectedIndent,
			"Nested split group must indent outside container background"
		)
		precondition(
			splitBLayout.rectInTabListContent.maxX <= folderLayout.rectInTabListContent.maxX + 0.01,
			"Nested split group trailing edge must remain within sidebar row bounds"
		)
	}

	private static func testSpaceSwitcherDotCompressionPreservesCustomIcons() {
		let hasCustomIcons = [true, false, false, true, false, false, true, false]
		let layout = SidebarSpaceSwitcherView.resolvedBarLayout(
			availableWidth: 180,
			spaceCount: hasCustomIcons.count,
			activeIndex: 0,
			hoveredIndex: nil,
			hasCustomIcons: hasCustomIcons
		)
		precondition(layout.itemWidths.count == 8 && layout.compactAsDot.count == 8)
		precondition(!layout.compactAsDot[0] && !layout.compactAsDot[3] && !layout.compactAsDot[6], "Custom-icon spaces must remain visible")
		precondition(layout.compactAsDot[1] && layout.compactAsDot[2] && layout.compactAsDot[4], "Iconless inactive spaces must collapse to compact dots")
		let totalWidth = layout.itemWidths.reduce(0, +) + layout.spacing * CGFloat(max(0, layout.itemWidths.count - 1))
		precondition(totalWidth <= 180.5, "Space switcher bar layout must fit within available width without clipping")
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

	private static func testEmptyStageRetainsShadowLayer() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		container.layoutSubtreeIfNeeded()
		precondition(
			container.stage.showsEmptyBackdrop,
			"Fresh ContentStageView must display empty backdrop"
		)
		precondition(
			!container.stageShadowView.isHidden && (container.stageShadowView.layer?.shadowOpacity ?? 0) > 0,
			"Empty stage must keep subtle drop shadow visible"
		)
	}
}
