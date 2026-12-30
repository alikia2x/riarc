import AppKit
import Foundation
import QuartzCore

enum ChromeAndURLBarInvariantTests {
	static func runAll() {
		testInlineURLBarDynamicTextHuggingWidth()
		testInlineURLBarVerticalResizeTopAnchoring()
		testSidebarCollapseSmoothSlideWithoutTeleportOrPrematureFloatingChrome()
		testCrossThemeMidSwipeIncomingBackdropPolarity()
		testNarrowSidebarDevModeFitsWithoutOverflow()
		testRestingURLBarReclaimsTrailingButtonWidthAndKeepsAnchor()
		testCommandBarIntegralCoordinatesAndWholeRowClipping()
		testDarkModeCommandBarAccessoryContrast()
		testRestingTrafficLightsUniformWithoutBullseyeHalo()
		testNativeFullScreenClearanceAndFailedTransitionReset()
		testSiteControlsUsesAnchoredPanelPresenterWithoutToggleBounce()
		print("ChromeAndURLBarInvariantTests: all 11 invariants passed")
	}

	private static func makeOffscreenWindow(size: NSSize) -> ArcWindow {
		NSApp.setActivationPolicy(.prohibited)
		let window = ArcWindow()
		window.setFrame(NSRect(x: -20000, y: -20000, width: size.width, height: size.height), display: false)
		return window
	}

	private static func drainMainRunLoop(_ seconds: TimeInterval = 0.03) {
		RunLoop.main.run(until: Date().addingTimeInterval(seconds))
	}

	// MARK: - P0-3: Inline URL Bar Dynamic Text-Hugging Width

	static func testInlineURLBarDynamicTextHuggingWidth() {
		let narrowAnchor = NSRect(x: 8, y: 580, width: 204, height: 36)
		let defaultAnchor = NSRect(x: 8, y: 580, width: 244, height: 36)
		let wideAnchor = NSRect(x: 8, y: 580, width: 384, height: 36)

		let emptyNarrow = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "",
			anchorRect: narrowAnchor,
			containerWidth: 1200
		)
		precondition(emptyNarrow == 350, "empty narrow sidebar inline URL bar must clamp to 350pt floor, got \(emptyNarrow)")

		let shortQuery = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "github",
			anchorRect: defaultAnchor,
			containerWidth: 1200
		)
		precondition(shortQuery == 350, "short query must stay at 350pt floor, got \(shortQuery)")

		let shortURL = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "https://x.com",
			anchorRect: defaultAnchor,
			containerWidth: 1200
		)
		precondition(shortURL == 350, "short :// URL must NOT jump to 720pt; expected 350pt, got \(shortURL)")

		let mediumURL = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "https://chatgpt.com/auth/login?next=%2F",
			anchorRect: defaultAnchor,
			containerWidth: 1200
		)
		precondition(mediumURL >= 350 && mediumURL <= 400,
		             "medium :// URL must hug text tightly near 350-380pt instead of jumping to 720pt, got \(mediumURL)")

		let wideSidebarShortURL = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: "https://x.com",
			anchorRect: wideAnchor,
			containerWidth: 1200
		)
		precondition(wideSidebarShortURL == wideAnchor.width,
		             "inline URL bar must never be narrower than anchorRect.width (\(wideAnchor.width)), got \(wideSidebarShortURL)")

		let longURL = "https://developer.apple.com/documentation/appkit/nsvisualeffectview/blendingmode/withinwindow?language=objc"
		let longWideWindow = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: longURL,
			anchorRect: defaultAnchor,
			containerWidth: 1200
		)
		precondition(longWideWindow == 720, "very long URL on wide window must cap at 720pt, got \(longWideWindow)")

		let longNarrowWindow = SidebarInlineURLBarView.resolvedPanelWidth(
			forQueryText: longURL,
			anchorRect: narrowAnchor,
			containerWidth: 620
		)
		precondition(longNarrowWindow == 532,
		             "narrow 620pt window must preserve 80pt trailing margin (620 - 8 - 80 = 532), got \(longNarrowWindow)")

		// Live typing/editing grows and shrinks width continuously, and long suggestions never widen the bar.
		let bar = SidebarInlineURLBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
		bar.show(value: "https://x.com", theme: .default, anchorRect: defaultAnchor)
		bar.layoutSubtreeIfNeeded()
		let initialWidth = bar.panelFrame.width
		precondition(initialWidth == 350, "initial short URL panel width must be 350pt, got \(initialWidth)")

		bar.updateSuggestions([
			CommandBarSuggestion(
				title: String(repeating: "Very Long Suggestion Title That Must Truncate ", count: 4),
				detail: "https://example.com/very/long/path/that/must/not/widen/the/inline/url/bar",
				kind: .web
			)
		])
		bar.layoutSubtreeIfNeeded()
		precondition(bar.panelFrame.width == initialWidth,
		             "long suggestion titles must NEVER widen the inline URL bar (\(bar.panelFrame.width) vs \(initialWidth))")

		bar.model.textChanged("https://developer.apple.com/documentation/appkit/nsvisualeffectview/blendingmode/withinwindow", isDeleting: false)
		bar.layoutSubtreeIfNeeded()
		let grownWidth = bar.panelFrame.width
		precondition(grownWidth > 600 && grownWidth <= 720,
		             "typing a long URL must grow panel width live, got \(grownWidth)")

		bar.model.textChanged("https://x.com", isDeleting: true)
		bar.layoutSubtreeIfNeeded()
		precondition(bar.panelFrame.width == 350,
		             "deleting back to a short URL must shrink panel width live back to 350pt, got \(bar.panelFrame.width)")
		bar.hideSilently()
	}

	// MARK: - P0-2: Inline URL Bar Vertical Resize Top Anchoring

	static func testInlineURLBarVerticalResizeTopAnchoring() {
		let window = makeOffscreenWindow(size: NSSize(width: 1000, height: 420))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 420))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let initialAnchor = container.sidebar.urlBarAnchorFrameInSuperview
		container.inlineURLBar.show(
			value: "https://example.com",
			theme: .default,
			anchorRect: initialAnchor
		)
		container.layoutSubtreeIfNeeded()
		precondition(abs(container.inlineURLBar.panelFrame.maxY - initialAnchor.maxY) <= 0.5,
		             "initial inline URL bar top must align with sidebar URL bar top")

		// Grow window vertically: 420 -> 580
		window.setContentSize(NSSize(width: 1000, height: 580))
		container.frame = NSRect(x: 0, y: 0, width: 1000, height: 580)
		container.layoutSubtreeIfNeeded()
		let grownAnchor = container.sidebar.urlBarAnchorFrameInSuperview
		precondition(abs(container.inlineURLBar.panelFrame.maxY - grownAnchor.maxY) <= 0.5,
		             "growing window height must keep inline URL bar top-anchored (panelMaxY=\(container.inlineURLBar.panelFrame.maxY), anchorMaxY=\(grownAnchor.maxY))")

		// Shrink window vertically: 580 -> 460
		window.setContentSize(NSSize(width: 1000, height: 460))
		container.frame = NSRect(x: 0, y: 0, width: 1000, height: 460)
		container.layoutSubtreeIfNeeded()
		let shrunkAnchor = container.sidebar.urlBarAnchorFrameInSuperview
		precondition(abs(container.inlineURLBar.panelFrame.maxY - shrunkAnchor.maxY) <= 0.5,
		             "shrinking window height must keep inline URL bar top-anchored without colliding over toolbar (panelMaxY=\(container.inlineURLBar.panelFrame.maxY), anchorMaxY=\(shrunkAnchor.maxY))")
		precondition(container.inlineURLBar.panelFrame.maxY <= container.bounds.height - SidebarHeaderView.urlBarTopOffset + 0.5,
		             "inline URL bar must never intrude into traffic lights/toolbar clearance")

		container.inlineURLBar.hideSilently()
	}

	// MARK: - P0-1: Cmd+S Collapse Mid-Transition Without Frame-1 Teleport or Floating Chrome Pop

	static func testSidebarCollapseSmoothSlideWithoutTeleportOrPrematureFloatingChrome() {
		guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
		let window = makeOffscreenWindow(size: NSSize(width: 1000, height: 600))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
		window.contentView = container
		var presentation = container.presentation
		presentation.width = 260
		presentation.hasActiveTab = true
		container.apply(presentation, animated: false)
		container.layoutSubtreeIfNeeded()

		// Trigger Cmd+S collapse (pinned -> unpinned hidden).
		presentation.togglePinned()
		container.apply(presentation, animated: true)

		// Verify frame 0 immediately after apply() + layout pass does NOT teleport offscreen.
		container.stepDockingTransition(progress: 0.0)
		container.layoutSubtreeIfNeeded()
		let tx0 = (container.sidebar.layer?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
		precondition(abs(tx0) <= 0.5, "frame 0 of Cmd+S collapse must NOT teleport sidebar offscreen (tx=\(tx0))")
		precondition(container.sidebar.frame.origin == .zero && container.sidebar.frame.height == 600,
		             "frame 0 of Cmd+S collapse must keep docked origin/height without 5pt inward jump (frame=\(container.sidebar.frame))")
		precondition(container.sidebar.surface.isHidden && container.sidebar.shade.isHidden,
		             "frame 0 of Cmd+S collapse must NOT pop floating card surface/border")
		precondition((container.sidebar.layer?.shadowOpacity ?? 0) == 0,
		             "frame 0 of Cmd+S collapse must NOT pop floating shadow")

		// Verify continuous monotonic mid-transition slides even when layout() runs on every frame.
		var previousTx = tx0
		for progress in [CGFloat(0.25), 0.50, 0.75, 0.95] {
			container.stepDockingTransition(progress: progress)
			container.layoutSubtreeIfNeeded()
			let tx = (container.sidebar.layer?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
			precondition(tx < previousTx && tx > -260,
			             "mid-collapse progress \(progress) must slide smoothly between 0 and -260 without teleporting (tx=\(tx), prev=\(previousTx))")
			precondition(container.sidebar.surface.isHidden && container.sidebar.shade.isHidden,
			             "mid-collapse progress \(progress) must keep docked chrome without premature floating border")
			precondition(container.sidebar.frame.origin.x == 0 && container.sidebar.frame.origin.y == 0,
			             "mid-collapse progress \(progress) must not jump inward by 5pt")
			previousTx = tx
		}

		// Completion cleanly settles offscreen and switches to floating-ready geometry.
		container.stepDockingTransition(progress: 1.0)
		container.layoutSubtreeIfNeeded()
		let finalTx = (container.sidebar.layer?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
		precondition(finalTx <= -260, "completed collapse must rest fully offscreen (tx=\(finalTx))")
		precondition(!container.sidebar.isExternallyDrivingDockingSlide,
		             "completed collapse must release external docking slide lock")
	}

	// MARK: - Domain 6 P0-3: Cross-Theme Mid-Swipe Incoming Backdrop Polarity

	static func testCrossThemeMidSwipeIncomingBackdropPolarity() {
		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 640))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let profileA = UUID()
		let profileB = UUID()
		let lightSage = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.78, green: 0.86, blue: 0.79, alpha: 1.0)],
			intensityFactor: 0.9,
			noiseFactor: 0,
			appearance: "light"
		)
		let darkPurple = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.24, green: 0.14, blue: 0.38, alpha: 1.0)],
			intensityFactor: 0.9,
			noiseFactor: 0,
			appearance: "dark"
		)

		let spaceLight = SidebarSpaceItem(
			id: UUID(),
			profileID: profileA,
			profileName: "Personal",
			name: "Sage",
			iconName: "leaf.fill",
			theme: lightSage,
			isActive: true
		)
		let spaceDark = SidebarSpaceItem(
			id: UUID(),
			profileID: profileB,
			profileName: "Work",
			name: "Purple",
			iconName: "sparkles",
			theme: darkPurple,
			isActive: false
		)
		let spaceLightSame = SidebarSpaceItem(
			id: UUID(),
			profileID: profileA,
			profileName: "Personal",
			name: "Sage 2",
			iconName: "sun.max.fill",
			theme: lightSage,
			isActive: false
		)

		var snapshot = SidebarSnapshot()
		snapshot.activeSpaceID = spaceLight.id
		snapshot.activeSpace = SpaceRecord(
			id: spaceLight.id,
			profileID: profileA,
			name: spaceLight.name,
			iconName: spaceLight.iconName,
			theme: lightSage,
			sortOrder: 0
		)
		snapshot.activeProfile = ProfileRecord(id: profileA, engineKey: "personal", name: "Personal", sortOrder: 0)
		snapshot.activeTheme = lightSage
		snapshot.spaces = [spaceLight, spaceDark, spaceLightSame]
		snapshot.profiles = [
			ProfileRecord(id: profileA, engineKey: "personal", name: "Personal", sortOrder: 0),
			ProfileRecord(id: profileB, engineKey: "work", name: "Work", sortOrder: 1)
		]
		container.applyTheme(lightSage, animated: false)
		container.sidebar.update(snapshot)
		container.layoutSubtreeIfNeeded()

		// Light Sage -> Dark Purple: incoming image must carry opaque dark backdrop (low luminance, opaque alpha).
		let darkIncoming = container.sidebar.captureAdjacentSpaceBandImage(for: spaceDark)
		precondition(darkIncoming != nil, "cross-theme dark incoming swipe image must render")
		let darkSample = sampleCornerPixel(of: darkIncoming!)
		precondition(darkSample.alpha > 0.95 && darkSample.luminance < 0.35,
		             "incoming Dark Purple swipe band must carry its own dark backdrop (alpha=\(darkSample.alpha), lum=\(darkSample.luminance))")

		// Same-theme Light Sage -> Light Sage 2: stays transparent to preserve live vibrancy.
		let sameIncoming = container.sidebar.captureAdjacentSpaceBandImage(for: spaceLightSame)
		precondition(sameIncoming != nil, "same-theme incoming swipe image must render")
		let sameSample = sampleCornerPixel(of: sameIncoming!)
		precondition(sameSample.alpha < 0.1,
		             "same-theme incoming swipe band should stay transparent over live vibrancy (alpha=\(sameSample.alpha))")

		// Reverse: Dark Purple -> Light Sage must carry opaque light backdrop.
		snapshot.activeSpaceID = spaceDark.id
		snapshot.activeSpace = SpaceRecord(
			id: spaceDark.id,
			profileID: profileB,
			name: spaceDark.name,
			iconName: spaceDark.iconName,
			theme: darkPurple,
			sortOrder: 1
		)
		snapshot.activeTheme = darkPurple
		container.applyTheme(darkPurple, animated: false)
		container.sidebar.update(snapshot)
		container.layoutSubtreeIfNeeded()

		let lightIncoming = container.sidebar.captureAdjacentSpaceBandImage(for: spaceLight)
		precondition(lightIncoming != nil, "cross-theme light incoming swipe image must render")
		let lightSample = sampleCornerPixel(of: lightIncoming!)
		precondition(lightSample.alpha > 0.95 && lightSample.luminance > 0.60,
		             "incoming Light Sage swipe band must carry its own light backdrop (alpha=\(lightSample.alpha), lum=\(lightSample.luminance))")
	}

	private static func sampleCornerPixel(of image: CGImage) -> (alpha: CGFloat, luminance: CGFloat) {
		let rep = NSBitmapImageRep(cgImage: image)
		let x = max(0, min(rep.pixelsWide - 1, rep.pixelsWide - 4))
		let y = max(0, min(rep.pixelsHigh - 1, rep.pixelsHigh - 4))
		guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
			return (0, 0)
		}
		let lum = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
		return (color.alphaComponent, lum)
	}

	// MARK: - P1-1: Narrow 220pt Sidebar + Developer Mode Toolbar Width

	static func testNarrowSidebarDevModeFitsWithoutOverflow() {
		let requiredWidth = SidebarHeaderView.toolbarHorizontalPadding * 2
			+ SidebarHeaderView.trafficLightClearanceWidth
			+ SidebarHeaderView.toolbarButtonSize
			+ 2
			+ SidebarHeaderView.toolbarButtonSize * 3
			+ SidebarHeaderView.navControlsSpacing * 2
			+ 13
		precondition(requiredWidth <= SidebarPresentation.minimumWidth,
		             "narrow 220pt sidebar + Dev Mode toolbar minimum width (\(requiredWidth)pt) must fit inside \(SidebarPresentation.minimumWidth)pt")

		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 600))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
		window.contentView = container
		var presentation = container.presentation
		presentation.resize(to: 220)
		container.apply(presentation, animated: false)
		var snapshot = SidebarSnapshot()
		snapshot.locationURL = "https://developer.apple.com/documentation"
		snapshot.hasActiveLiveTab = true
		snapshot.isDeveloperModeEnabled = true
		container.sidebar.update(snapshot)
		container.layoutSubtreeIfNeeded()
		drainMainRunLoop()

		let headerHosting = container.sidebar.subviews.first { String(describing: type(of: $0)).contains("NSHostingView") }
		precondition(headerHosting != nil && headerHosting!.frame.width <= 220.5,
		             "sidebar hosting view must stay within 220pt width with Dev Mode enabled")
	}

	// MARK: - P1-2: Resting URL Bar Width & Anchor Preservation

	static func testRestingURLBarReclaimsTrailingButtonWidthAndKeepsAnchor() {
		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 600))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
		window.contentView = container
		var snapshot = SidebarSnapshot()
		snapshot.locationURL = "https://developer.apple.com/documentation"
		snapshot.hasActiveLiveTab = true
		container.sidebar.update(snapshot)
		container.sidebar.model.setSidebarHovered(false)
		container.layoutSubtreeIfNeeded()
		drainMainRunLoop(0.05)

		precondition(!SidebarViewModel.shouldShowURLBarTrailingButtons(
			isEmptyLocation: false,
			isSidebarHovered: false,
			isSiteControlsPresented: false,
			isCommandBarOpen: false
		), "resting sidebar must hide trailing URL bar buttons")
		precondition(container.sidebar.model.siteControlsAnchorView != nil,
		             "SiteControlsAnchorBridge must remain mounted at rest so permission popovers stay anchored")
	}

	// MARK: - P1-3: Command Bar Integral Y & Whole-Row Clipping

	static func testCommandBarIntegralCoordinatesAndWholeRowClipping() {
		let suggestions = (0..<6).map { i in
			CommandBarSuggestion(title: "Result \(i)", detail: "https://example.com/\(i)", kind: .web)
		}

		// Compact 620x420 window: must floor to whole 50pt rows with >= 24pt bottom margin.
		let compactBar = CommandBarView(frame: NSRect(x: 0, y: 0, width: 620, height: 420))
		compactBar.show(newTab: false, value: "arc")
		compactBar.updateSuggestions(suggestions)
		compactBar.layoutSubtreeIfNeeded()
		precondition(compactBar.model.listHeight.truncatingRemainder(dividingBy: CommandBarView.rowOuterHeight) == 0,
		             "CommandBar listHeight (\(compactBar.model.listHeight)) must be an exact multiple of rowOuterHeight (\(CommandBarView.rowOuterHeight))")
		precondition(compactBar.model.listHeight == 150,
		             "on 620x420 compact window, exactly 3 whole rows (150pt) must display without slicing row 4, got \(compactBar.model.listHeight)")
		precondition(compactBar.panelFrame.minY >= CommandBarView.bottomWindowMargin,
		             "compact CommandBar must retain >= 24pt bottom breathing margin, got \(compactBar.panelFrame.minY)")

		// 1000x640 window (640 / 3 = 213.333...): rendered glassSurface.frame must sit on integral coordinates.
		let standardBar = CommandBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
		standardBar.show(newTab: false, value: "arc")
		standardBar.updateSuggestions(suggestions)
		standardBar.layoutSubtreeIfNeeded()
		let f = standardBar.glassSurface.frame
		precondition(f.origin.x == f.origin.x.rounded()
			&& f.origin.y == f.origin.y.rounded()
			&& f.width == f.width.rounded()
			&& f.height == f.height.rounded(),
			"CommandBar glassSurface.frame must sit on integral coordinates for crisp 1px glass rims, got \(f)")

		// Inline URL Bar on compact 620x420 window must also floor to whole 50pt rows.
		let inlineBar = SidebarInlineURLBarView(frame: NSRect(x: 0, y: 0, width: 620, height: 420))
		inlineBar.show(value: "arc", anchorRect: NSRect(x: 8, y: 420 - 44.5 - 36, width: 204, height: 36))
		inlineBar.updateSuggestions(suggestions)
		inlineBar.layoutSubtreeIfNeeded()
		precondition(inlineBar.model.listHeight.truncatingRemainder(dividingBy: SidebarInlineURLBarView.suggestionRowOuterHeight) == 0,
		             "Inline URL Bar listHeight (\(inlineBar.model.listHeight)) must be an exact multiple of 50pt")
		precondition(inlineBar.panelFrame.minY >= SidebarInlineURLBarView.bottomWindowMargin,
		             "Inline URL Bar must retain >= 24pt bottom breathing margin, got \(inlineBar.panelFrame.minY)")
	}

	// MARK: - P1-4: Dark Mode Accessory Contrast

	static func testDarkModeCommandBarAccessoryContrast() {
		let darkAccessory = ArcCommandBarStyle.accessoryForeground(isDark: true)
		let darkSecondary = ArcCommandBarStyle.secondaryText(isDark: true)
		precondition(darkAccessory.alphaComponent >= 0.65 && darkAccessory.alphaComponent > darkSecondary.alphaComponent * 1.8,
		             "Dark Mode accessory foreground must be clearly legible (~0.66 alpha), got \(darkAccessory.alphaComponent)")
	}

	// MARK: - P1-5: Resting Traffic Lights Uniform Without Bullseye Halo

	static func testRestingTrafficLightsUniformWithoutBullseyeHalo() {
		let darkAppearance = NSAppearance(named: .darkAqua)
		let lightAppearance = NSAppearance(named: .aqua)
		let darkStyle = BrowserAppearance.trafficLightRestingStyle(for: .default, effectiveAppearance: darkAppearance)
		let lightStyle = BrowserAppearance.trafficLightRestingStyle(for: .default, effectiveAppearance: lightAppearance)
		precondition(darkStyle.nativeButtonAlpha <= 0.01 && lightStyle.nativeButtonAlpha <= 0.01,
		             "resting traffic lights must suppress native colored rim bleed (dark=\(darkStyle.nativeButtonAlpha), light=\(lightStyle.nativeButtonAlpha))")

		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 600))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
		window.contentView = container
		window.placeTrafficLights(in: container.sidebar)
		container.layoutSubtreeIfNeeded()
		container.sidebar.trafficLightHost.layoutSubtreeIfNeeded()

		let host = container.sidebar.trafficLightHost
		precondition(host.isMutedAtRest, "resting sidebar traffic lights must enter muted state")
		precondition(host.managedButtons.allSatisfy { $0.alphaValue <= 0.01 },
		             "muted traffic light buttons must not bleed colored halos at rest")
		let veilSublayers = host.subviews.compactMap { $0.layer?.sublayers }.flatMap { $0 }
		let dotLayers = veilSublayers.filter { $0.cornerRadius >= 5.5 }
		precondition(dotLayers.count == 3 && dotLayers.allSatisfy { abs($0.frame.width - 12.0) <= 0.5 },
		             "resting veil dots must match full 12pt traffic light diameter without 10pt inner-disc shrinkage")

		host.setGroupHovered(true)
		precondition(!host.isMutedAtRest && host.managedButtons.allSatisfy { $0.alphaValue == 1.0 },
		             "hovering traffic light group must reveal full native colored buttons")
		host.setGroupHovered(false)
	}

	// MARK: - P1-6: Native Fullscreen Gap & Failed Transition Corner Override Reset

	static func testNativeFullScreenClearanceAndFailedTransitionReset() {
		let window = makeOffscreenWindow(size: NSSize(width: 1000, height: 640))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
		window.contentView = container
		window.placeTrafficLights(in: container.sidebar)
		container.layoutSubtreeIfNeeded()
		drainMainRunLoop()

		precondition(!container.windowBorderView.isHidden, "window border must be visible in windowed mode")

		// Simulate entering native fullscreen, then failing to enter.
		NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
		drainMainRunLoop(0.05)
		precondition(container.isNativeFullScreenActive,
		             "willEnterFullScreen must mark ArcLayoutContainerView.isNativeFullScreenActive = true")
		precondition(container.windowBorderView.isHidden,
		             "willEnterFullScreen must suppress rounded window border during transition")

		container.sidebar.trafficLightHost.endFullScreenTransition()
		container.resetNativeFullScreenTransitionOverride()
		drainMainRunLoop(0.05)
		precondition(!container.isNativeFullScreenActive,
		             "resetNativeFullScreenTransitionOverride must clear isNativeFullScreenActive")
		precondition(!container.windowBorderView.isHidden,
		             "resetNativeFullScreenTransitionOverride (failed fullscreen enter) must restore window border")
		precondition(!container.sidebar.trafficLightHost.isHidden,
		             "failed fullscreen enter must restore sidebar traffic lights")
	}

	// MARK: - P1-7: URL Bar Site Controls via AnchoredPanelPresenter

	static func testSiteControlsUsesAnchoredPanelPresenterWithoutToggleBounce() {
		let window = makeOffscreenWindow(size: NSSize(width: 1000, height: 640))
		defer { window.close() }
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
		window.contentView = container
		var snapshot = SidebarSnapshot()
		snapshot.locationURL = "https://example.com"
		snapshot.hasActiveLiveTab = true
		container.sidebar.update(snapshot)
		container.sidebar.model.setSidebarHovered(true)
		container.layoutSubtreeIfNeeded()
		drainMainRunLoop(0.05)

		let anchorView = container.sidebar.model.siteControlsAnchorView
		precondition(anchorView != nil, "Site Controls anchor view must exist in SidebarHeaderView")

		let controller = SidebarSiteControlsPanelController()
		defer { controller.dismiss(model: container.sidebar.model) }

		controller.toggle(anchorView: anchorView, model: container.sidebar.model, theme: .default)
		precondition(controller.isPresented && controller.presenter != nil,
		             "Site Controls must present via AnchoredPanelPresenter instead of SwiftUI .popover")
		let config = controller.presenter!.configuration
		precondition(config.suppressesToggleAnchorClick,
		             "Site Controls AnchoredPanelPresenter must suppress toggle-anchor click bounce")
		precondition(config.locksFloatingSidebarAutoHide,
		             "Site Controls AnchoredPanelPresenter must lock floating sidebar auto-hide")
		precondition(config.keyWithoutMain,
		             "Site Controls AnchoredPanelPresenter must use keyWithoutMain so main window vibrancy stays active")
		precondition(container.sidebar.model.isSiteControlsPresented,
		             "model.isSiteControlsPresented must sync true while panel is presented")

		// Toggling a second time must dismiss cleanly without bouncing back open.
		controller.toggle(anchorView: anchorView, model: container.sidebar.model, theme: .default)
		precondition(!controller.isPresented && controller.presenter == nil && !container.sidebar.model.isSiteControlsPresented,
		             "second toggle must dismiss Site Controls cleanly without bouncing open")
	}
}
