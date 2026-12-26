import AppKit
import Foundation

private final class StageSwipeTestSidebarDelegate: SidebarActionDelegate {
	var selectedSpaceIDs: [UUID] = []

	func sidebarPerform(_ command: BrowserCommand) {}

	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaceIDs.append(spaceID)
	}
}

enum StageResizeAndThemeTests {
	static func runAll() {
		testWarmLightEmptyStageBackdropRetainsChroma()
		testArcLayoutContainerResizeSubviewsUpdatesGeometrySynchronously()
		testStagePaneViewResizeSubviewsUpdatesSubtreeSynchronously()
		testBackdropScrollSwipeRoutesThroughInteractiveController()
	}

	static func testWarmLightEmptyStageBackdropRetainsChroma() {
		let lightAppearance = NSAppearance(named: .aqua)!
		let warmGold = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "DEBE70")],
			intensityFactor: 0.65,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)
		let zeroGold = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "DEBE70")],
			intensityFactor: 0.0,
			noiseFactor: 0.0,
			isVibrant: true,
			appearance: "light"
		)

		let warmColors = BrowserAppearance.emptyStageBackdropColors(
			for: warmGold,
			effectiveAppearance: lightAppearance
		)
		let zeroColors = BrowserAppearance.emptyStageBackdropColors(
			for: zeroGold,
			effectiveAppearance: lightAppearance
		)
		precondition(warmColors.count == 2 && zeroColors.count == 2)
		let warmNS = NSColor(cgColor: warmColors[0])!.usingColorSpace(.sRGB)!
		let zeroNS = NSColor(cgColor: zeroColors[0])!.usingColorSpace(.sRGB)!
		let chromaSpread = warmNS.redComponent - warmNS.blueComponent
		precondition(
			chromaSpread > 0.18,
			"light-mode warm empty stage must preserve rich warm chroma rather than washing out (R-B=\(chromaSpread))"
		)
		precondition(
			warmNS.alphaComponent >= 0.20 && warmNS.alphaComponent <= 0.45,
			"light-mode vibrant empty stage must remain luminous translucent glass (alpha=\(warmNS.alphaComponent))"
		)
		precondition(
			zeroNS.alphaComponent == 0.0,
			"light-mode empty stage must fade to 0% alpha at zero intensity (got \(zeroNS.alphaComponent))"
		)
	}

	static func testArcLayoutContainerResizeSubviewsUpdatesGeometrySynchronously() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		var presentation = SidebarPresentation()
		presentation.pinned = true
		presentation.resize(to: 240)
		container.apply(presentation, animated: false)
		container.applyTheme(.ocean, animated: false)
		container.layoutSubtreeIfNeeded()

		// Trigger resizeSubviews(withOldSize:) without calling layoutSubtreeIfNeeded() afterwards.
		container.setFrameSize(NSSize(width: 1440, height: 900))

		let expectedStage = NSRect(
			x: 240,
			y: ArcLayoutContainerView.stageInset,
			width: 1440 - 240 - ArcLayoutContainerView.stageInset,
			height: 900 - ArcLayoutContainerView.stageInset - ArcLayoutContainerView.topStageInset
		)
		let expectedSidebar = NSRect(x: 0, y: 0, width: 240, height: 900)
		precondition(
			container.stage.frame == expectedStage,
			"resizeSubviews must synchronously update stage.frame (got \(container.stage.frame), expected \(expectedStage))"
		)
		precondition(
			container.sidebar.frame == expectedSidebar,
			"resizeSubviews must synchronously update sidebar.frame (got \(container.sidebar.frame), expected \(expectedSidebar))"
		)
		precondition(
			container.stageShadowView.frame == expectedStage &&
				container.stageBorderView.frame == expectedStage &&
				container.windowBorderView.frame == container.bounds,
			"resizeSubviews must synchronously update stage shadow, stage border, and window border frames"
		)
		precondition(
			container.themeGradientLayer.frame == container.tint.bounds &&
				container.themeNoiseLayer.frame == container.tint.bounds,
			"resizeSubviews must synchronously update theme backdrop layer frames"
		)

		// Floating mode resize keeps stage anchored to outer insets.
		presentation.pinned = false
		presentation.hovered = false
		container.apply(presentation, animated: false)
		container.layoutSubtreeIfNeeded()
		container.setFrameSize(NSSize(width: 1200, height: 800))

		let expectedFloatingStage = NSRect(
			x: ArcLayoutContainerView.stageInset,
			y: ArcLayoutContainerView.stageInset,
			width: 1200 - ArcLayoutContainerView.stageInset * 2,
			height: 800 - ArcLayoutContainerView.stageInset - ArcLayoutContainerView.topStageInset
		)
		precondition(
			container.stage.frame == expectedFloatingStage,
			"floating resizeSubviews must synchronously update stage.frame (got \(container.stage.frame), expected \(expectedFloatingStage))"
		)
	}

	static func testStagePaneViewResizeSubviewsUpdatesSubtreeSynchronously() {
		let pane = StagePaneView(
			descriptor: StagePaneDescriptor(
				itemID: UUID(),
				title: "Example",
				urlString: "https://example.com",
				isFocused: true
			)
		)
		pane.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
		pane.layoutSubtreeIfNeeded()

		pane.setFrameSize(NSSize(width: 720, height: 860))
		let expectedHeader = NSRect(
			x: 0,
			y: 860 - StagePaneView.toolbarHeight,
			width: 720,
			height: StagePaneView.toolbarHeight
		)
		let expectedWeb = NSRect(x: 0, y: 0, width: 720, height: 860 - StagePaneView.toolbarHeight)
		precondition(
			pane.headerHostingView.frame == expectedHeader &&
				pane.webHostView.frame == expectedWeb &&
				pane.recoveryHostingView.frame == expectedWeb &&
				pane.emptyBackdropGradient.frame == pane.bounds,
			"StagePaneView.resizeSubviews must synchronously update header, web host, recovery overlay, and backdrop frames"
		)

		pane.setHTML5FullScreen(true, layoutNow: true)
		pane.setFrameSize(NSSize(width: 1280, height: 720))
		precondition(
			pane.headerHostingView.frame == .zero &&
				pane.webHostView.frame == pane.bounds &&
				pane.recoveryHostingView.frame == pane.bounds,
			"StagePaneView.resizeSubviews in HTML5 fullscreen must keep web host filling bounds"
		)
	}

	static func testBackdropScrollSwipeRoutesThroughInteractiveController() {
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		let profileID = UUID()
		let firstSpace = SpaceRecord(profileID: profileID, name: "First", iconName: "globe", sortOrder: 0)
		let secondSpace = SpaceRecord(profileID: profileID, name: "Second", iconName: "music.note", sortOrder: 1)
		let delegate = StageSwipeTestSidebarDelegate()
		container.sidebar.actionDelegate = delegate
		let items = [firstSpace, secondSpace].map { space in
			SidebarSpaceItem(
				id: space.id,
				profileID: space.profileID,
				profileName: "Default",
				name: space.name,
				iconName: space.iconName,
				theme: space.theme,
				isActive: space.id == firstSpace.id
			)
		}
		container.sidebar.update(
			SidebarSnapshot(
				activeSpace: firstSpace,
				spaces: items,
				activeSpaceID: firstSpace.id,
				animated: false
			)
		)
		var presentation = SidebarPresentation()
		presentation.pinned = true
		presentation.resize(to: 240)
		container.apply(presentation, animated: false)
		container.layoutSubtreeIfNeeded()

		// Swipes inside stage must be ignored to preserve webpage horizontal scrolling/navigation.
		let insideStage = NSPoint(x: container.stage.frame.midX, y: container.stage.frame.midY)
		let consumedInsideStage = container.processBackdropScrollSwipe(
			at: insideStage,
			deltaX: -40,
			deltaY: 0,
			phase: .changed,
			timestamp: 1.0
		)
		precondition(!consumedInsideStage && !container.sidebar.isHorizontalSpaceSwipeActive,
		             "backdrop swipe must not consume horizontal scroll events inside stage")

		// Swipes inside visible sidebar are already handled by SidebarContainerView's scroll monitor.
		let insideSidebar = NSPoint(x: container.sidebar.frame.midX, y: container.sidebar.frame.midY)
		let consumedInsideSidebar = container.processBackdropScrollSwipe(
			at: insideSidebar,
			deltaX: -40,
			deltaY: 0,
			phase: .changed,
			timestamp: 1.1
		)
		precondition(!consumedInsideSidebar && !container.sidebar.isHorizontalSpaceSwipeActive,
		             "backdrop swipe must not double-process events inside visible sidebar bounds")

		// Horizontal swipe on top chrome/backdrop outside stage and sidebar uses interactive swipe controller.
		let onBackdropBezel = NSPoint(x: container.stage.frame.midX, y: container.bounds.height - 2)
		let began = container.processBackdropScrollSwipe(
			at: onBackdropBezel,
			deltaX: -12,
			deltaY: 0,
			phase: .began,
			timestamp: 2.0
		)
		let tracked = container.processBackdropScrollSwipe(
			at: onBackdropBezel,
			deltaX: -110,
			deltaY: 0,
			phase: .changed,
			timestamp: 2.05
		)
		precondition(began || tracked, "backdrop swipe must consume horizontal gesture outside stage and sidebar")
		precondition(container.sidebar.isHorizontalSpaceSwipeActive,
		             "backdrop swipe must activate SidebarContainerView's interactive swipe controller")

		let ended = container.processBackdropScrollSwipe(
			at: onBackdropBezel,
			deltaX: 0,
			deltaY: 0,
			phase: .ended,
			timestamp: 2.1
		)
		precondition(ended && delegate.selectedSpaceIDs.last == secondSpace.id,
		             "releasing a committed backdrop swipe must switch to the adjacent Space")
	}
}
