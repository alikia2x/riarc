import AppKit
import Foundation
import SwiftUI

enum SidebarPerformanceAndFolderTests {
	static func runAll() {
		testAdjacentSpaceSwipeSnapshotCacheAndInvalidation()
		testDockingTransitionStepAndReversalInvariants()
		testFloatingSidebarHoverRevealPreservesSurfaceAndShadow()
		testCollapsedFolderPreservesStructuralIDsAndUpdatesVisibility()
		testClosingActiveTabPreservesSiblingRowIdentity()
		print("SidebarPerformanceAndFolderTests: all checks passed")
	}

	private static func testAdjacentSpaceSwipeSnapshotCacheAndInvalidation() {
		let profileID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let themeA = SpaceTheme(
			style: .gradient,
			colors: [
				ThemeColorRGBA(red: 0.62, green: 0.72, blue: 0.60, alpha: 1.0),
				ThemeColorRGBA(red: 0.50, green: 0.60, blue: 0.52, alpha: 1.0)
			],
			intensityFactor: 0.85,
			noiseFactor: 0.08,
			isVibrant: true,
			appearance: "light"
		)
		let themeB = SpaceTheme(
			style: .gradient,
			colors: [
				ThemeColorRGBA(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0),
				ThemeColorRGBA(red: 0.06, green: 0.08, blue: 0.11, alpha: 1.0)
			],
			intensityFactor: 0.90,
			noiseFactor: 0.08,
			isVibrant: true,
			appearance: "dark"
		)
		let spaceA = SidebarSpaceItem(id: UUID(), profileID: profileID, profileName: "Main", name: "Work", iconName: "arc.desk", theme: themeA, isActive: true)
		let spaceB = SidebarSpaceItem(id: UUID(), profileID: profileID, profileName: "Main", name: "Play", iconName: "arc.music", theme: themeB, isActive: false)
		let container = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 640))
		let baseSnapshot = SidebarSnapshot(
			activeSpace: SpaceRecord(id: spaceA.id, profileID: profileID, name: "Work", iconName: "arc.desk", theme: themeA, sortOrder: 0),
			activeProfile: profile,
			spaces: [spaceA, spaceB],
			profiles: [profile],
			activeSpaceID: spaceA.id,
			activeTheme: themeA,
			animated: false
		)
		container.update(baseSnapshot)

		let first = container.captureAdjacentSpaceBandImage(for: spaceB)
		let second = container.captureAdjacentSpaceBandImage(for: spaceB)
		precondition(first != nil && second != nil, "adjacent Space capture must produce valid images")
		precondition(first === second, "repeated adjacent Space capture without state change must reuse cached CGImage")

		// Snapshot update must invalidate the cache so stale Space content is never shown.
		var updatedSnapshot = baseSnapshot
		updatedSnapshot.todayNodes = [
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Updated Tab", urlString: "https://example.com", isLive: true, depth: 0, section: .today)
		]
		container.update(updatedSnapshot)
		let afterUpdate = container.captureAdjacentSpaceBandImage(for: spaceB)
		precondition(afterUpdate != nil && afterUpdate !== first, "snapshot update must invalidate adjacent Space swipe cache")

		// Theme change must invalidate the cache.
		container.applyTheme(themeB, animated: false)
		let afterTheme = container.captureAdjacentSpaceBandImage(for: spaceB)
		precondition(afterTheme != nil && afterTheme !== afterUpdate, "theme change must invalidate adjacent Space swipe cache")

		// Swipe reversal and cancel must leave incoming preview layer hidden.
		_ = container.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 1.0)
		_ = container.processScrollSwipe(deltaX: -24, deltaY: 0, phase: .changed, timestamp: 1.016)
		precondition(container.swipePreviewTargetSpaceID == spaceB.id, "left swipe from Work must target Play")
		container.cancelLiveSpaceSwipe(resetController: true)
		precondition(container.swipePreviewTargetSpaceID == nil && !container.isSwipeIncomingLayerVisible,
		             "cancel must clear swipe preview state and hide incoming layer")
	}

	private static func testDockingTransitionStepAndReversalInvariants() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
		var p = container.presentation
		p.hasActiveTab = true
		container.apply(p, animated: false)
		container.layoutSubtreeIfNeeded()

		let dockedFrame = container.stage.frame
		p.togglePinned()
		container.apply(p, animated: true)
		container.stepDockingTransition(progress: 0.0)
		precondition(container.stage.frame == dockedFrame, "docking transition at 0.0 must match starting frame")

		container.stepDockingTransition(progress: 0.5)
		let midFrame = container.stage.frame
		precondition(midFrame.minX < dockedFrame.minX && midFrame.width > dockedFrame.width,
		             "undocking at 0.5 must move stage smoothly toward floating geometry")
		precondition(midFrame.minY == dockedFrame.minY && midFrame.height == dockedFrame.height,
		             "docking transition must keep vertical stage bounds stable")

		// Non-animated apply must finish immediately at floating target.
		container.apply(p, animated: false)
		let floatingFrame = container.stage.frame
		precondition(floatingFrame.minX == ArcLayoutContainerView.stageInset,
		             "completed undock must align stage leading edge with stage inset")
		precondition(container.sidebar.layer?.shadowPath != nil,
		             "floating sidebar must have a precomputed shadowPath")

		// Re-docking back must return to the original docked frame.
		p.togglePinned()
		container.apply(p, animated: true)
		container.stepDockingTransition(progress: 1.0)
		precondition(container.stage.frame == dockedFrame,
		             "completed re-dock must return stage to exact original docked frame")
	}

	private static func testFloatingSidebarHoverRevealPreservesSurfaceAndShadow() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
		var p = container.presentation
		p.hasActiveTab = true
		p.togglePinned()
		container.apply(p, animated: false)
		container.layoutSubtreeIfNeeded()

		let initialPath = container.sidebar.layer?.shadowPath
		precondition(initialPath != nil, "floating sidebar must compute shadowPath on layout")

		for i in 0..<6 {
			p.setHovered(i % 2 == 0)
			container.apply(p, animated: true)
			precondition(!container.sidebar.surface.isHidden && !container.sidebar.shade.isHidden,
			             "floating sidebar hover cycle must keep glass surface and shade visible")
			precondition(container.sidebar.layer?.shadowPath === initialPath,
			             "floating hover reveal/dismiss at unchanged bounds must reuse shadowPath")
		}
	}

	private static func testCollapsedFolderPreservesStructuralIDsAndUpdatesVisibility() {
		let model = SidebarViewModel()
		let child = SidebarTreeNode(id: UUID(), kind: .tab, title: "Spec", isLive: false, depth: 1, section: .pinned)
		let folderID = UUID()
		let expanded = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: false, isLive: false, depth: 0, section: .pinned, children: [child])
		let collapsed = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: true, isLive: false, depth: 0, section: .pinned, children: [child])

		model.update(SidebarSnapshot(pinnedNodes: [expanded], isPinnedSectionCollapsed: false, animated: true))
		let structuralExpanded = model.cachedStructuralNodeIDs
		precondition(model.visiblePinnedNodes.map(\.id) == [folderID, child.id],
		             "expanded folder must expose both folder and child as visible pinned nodes")

		model.update(SidebarSnapshot(pinnedNodes: [collapsed], isPinnedSectionCollapsed: false, animated: true))
		precondition(model.cachedStructuralNodeIDs == structuralExpanded,
		             "collapsing folder must preserve structural node IDs for drawer animation")
		precondition(model.visiblePinnedNodes.map(\.id) == [folderID],
		             "collapsed folder must hide child from visible pinned nodes")
	}

	private static func findLiveTargetView(for itemID: UUID, in view: NSView) -> SidebarMiddleClickTargetView? {
		if let target = view as? SidebarMiddleClickTargetView,
		   target.isLiveSidebarItem,
		   target.itemID == itemID {
			return target
		}
		for subview in view.subviews {
			if let found = findLiveTargetView(for: itemID, in: subview) {
				return found
			}
		}
		return nil
	}

	private static func testClosingActiveTabPreservesSiblingRowIdentity() {
		let profileID = UUID()
		let spaceID = UUID()
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")
		let spaceRecord = SpaceRecord(id: spaceID, profileID: profileID, name: "Work", iconName: "", theme: .default, sortOrder: 0)
		let spaceItem = SidebarSpaceItem(id: spaceID, profileID: profileID, profileName: "Main", name: "Work", iconName: "", theme: .default, isActive: true)
		let tabA = SidebarTreeNode(id: UUID(), kind: .tab, title: "Tab A", urlString: "https://a.example", isLive: true, depth: 0, section: .today)
		let tabB = SidebarTreeNode(id: UUID(), kind: .tab, title: "Tab B", urlString: "https://b.example", isLive: true, depth: 0, section: .today)
		let tabC = SidebarTreeNode(id: UUID(), kind: .tab, title: "Tab C", urlString: "https://c.example", isLive: true, depth: 0, section: .today)

		let container = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 600))
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 260, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.contentView = container

		let initial = SidebarSnapshot(
			activeItemID: tabA.id,
			activeSpace: spaceRecord,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: spaceID,
			activeTheme: .default,
			todayNodes: [tabA, tabB, tabC],
			animated: true
		)
		container.update(initial)
		container.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

		let tabBViewBefore = findLiveTargetView(for: tabB.id, in: container)
		let tabCViewBefore = findLiveTargetView(for: tabC.id, in: container)
		precondition(tabBViewBefore != nil && tabCViewBefore != nil,
		             "initial render must mount live row targets for sibling Today tabs")

		// Close active tabA and promote tabB to active in one snapshot update.
		var afterClose = initial
		afterClose.activeItemID = tabB.id
		afterClose.todayNodes = [tabB, tabC]
		container.update(afterClose)
		container.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

		let tabBViewAfterClose = findLiveTargetView(for: tabB.id, in: container)
		let tabCViewAfterClose = findLiveTargetView(for: tabC.id, in: container)
		precondition(tabBViewAfterClose === tabBViewBefore,
		             "promoting sibling tab to active on close must preserve row identity without teardown/crossfade")
		precondition(tabCViewAfterClose === tabCViewBefore,
		             "closing a tab must preserve identity of unaffected sibling rows")

		// Starting and ending an in-app drag must also preserve row identity.
		_ = container.model.beginDrag(tabC.id)
		container.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
		precondition(findLiveTargetView(for: tabB.id, in: container) === tabBViewBefore,
		             "starting drag must preserve live row identity")

		container.model.finishDrag()
		container.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
		precondition(findLiveTargetView(for: tabB.id, in: container) === tabBViewBefore,
		             "finishing drag must preserve live row identity")

		window.orderOut(nil)
	}
}
