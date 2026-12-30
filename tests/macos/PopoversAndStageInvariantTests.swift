import AppKit
import QuartzCore
import SwiftUI

// MARK: - Test Spies

private final class PopoversStageSidebarSpy: SidebarActionDelegate {
	var updatedSpaceThemes: [(spaceID: UUID, theme: SpaceTheme, iconName: String?)] = []
	var previewedThemes: [SpaceTheme?] = []
	var onUpdateSpaceTheme: ((UUID, SpaceTheme, String?) -> Void)?

	func sidebarPerform(_ command: BrowserCommand) {}
	func sidebarSelectItem(_ itemID: UUID) {}
	func sidebarCloseItem(_ itemID: UUID) {}

	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?) {
		updatedSpaceThemes.append((spaceID: spaceID, theme: theme, iconName: iconName))
		onUpdateSpaceTheme?(spaceID, theme, iconName)
	}

	func sidebarPreviewTheme(_ theme: SpaceTheme?) {
		previewedThemes.append(theme)
	}
}

// MARK: - Popovers & Stage Invariant Tests (P0-1..P0-6, P1-1..P1-8)

enum PopoversAndStageInvariantTests {
	static func runAll() {
		testP0_1_SplitViewCompactAndVeryCompactHeaderLayout()
		testP0_2_ShortAndLongJsDialogModalHeight()
		testP0_3_IconPickerRespectsCardPolarityOverAppAppearance()
		testP0_4_ThemePickerFloatingPanelEscapeRevertAndZeroCommitFlicker()
		testP0_5_PermissionPopoverKeyboardWorksWhenMainWindowHoldsFocus()
		testP0_6_LittleArcMoveToSpaceRendersCustomIonicons()
		testP1_1_MenuLaunchedPickersDeferPastMenuTeardown()
		testP1_2_PeekExpandAnimationSurvivesEngineMetadataUpdates()
		testP1_3_ThemePickerPadHorizontalReachAndNearBlackCoupling()
		testP1_4_SplitDividerHoverPillContrastAndExplicitPolarity()
		testP1_5_TabSwitcherHUDShowsAllFourSplitPanes()
		testP1_6_TooltipCardFlipsSharpPointerForAbovePlacement()
		testP1_7_CredentialPopoverFocusLockReturnSubmitAndIMEGuard()
		testP1_8_MiniPlayerCardHasVisibleBorderOnPureBlackThemes()
	}

	private static func makeOffscreenWindow(
		size: NSSize = NSSize(width: 960, height: 640),
		appearance: NSAppearance? = NSAppearance(named: .aqua)
	) -> NSWindow {
		let window = NSWindow(
			contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
			styleMask: [.titled, .closable, .resizable],
			backing: .buffered,
			defer: false
		)
		window.appearance = appearance
		window.isReleasedWhenClosed = false
		return window
	}

	private static func pumpRunLoop(_ duration: TimeInterval = 0.03) {
		RunLoop.main.run(until: Date().addingTimeInterval(duration))
	}

	private static func makeKeyEvent(
		keyCode: UInt16,
		window: NSWindow,
		characters: String = "",
		modifiers: NSEvent.ModifierFlags = []
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	private static func makeSnapshot(
		spaceID: UUID,
		profileID: UUID,
		theme: SpaceTheme = .default,
		iconName: String = "arc.planet"
	) -> SidebarSnapshot {
		let profile = ProfileRecord(id: profileID, engineKey: "default", name: "Default", sortOrder: 0)
		let spaceRecord = SpaceRecord(
			id: spaceID,
			profileID: profileID,
			name: "Work",
			iconName: iconName,
			theme: theme,
			sortOrder: 0
		)
		let spaceItem = SidebarSpaceItem(
			id: spaceID,
			profileID: profileID,
			profileName: profile.name,
			name: spaceRecord.name,
			iconName: iconName,
			theme: theme,
			isActive: true
		)
		return SidebarSnapshot(
			activeSpace: spaceRecord,
			activeProfile: profile,
			spaces: [spaceItem],
			profiles: [profile],
			activeSpaceID: spaceID,
			activeTheme: theme
		)
	}

	// MARK: - P0-1: Split View 3/4-Pane Header Layout & Drag Strip Non-Overlap

	static func testP0_1_SplitViewCompactAndVeryCompactHeaderLayout() {
		let window = makeOffscreenWindow(size: NSSize(width: 960, height: 600))
		defer { window.close() }

		let container = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
		window.contentView = container

		// 4-pane split at 220pt per pane: compact + very compact thresholds activate and
		// header hosting view must stay strictly bounded to 220pt without intrinsic overflow.
		let descriptor = StagePaneDescriptor(
			itemID: UUID(),
			title: "Linear",
			urlString: "https://linear.app/riarc",
			isFocused: false,
			canGoBack: true,
			canGoForward: false
		)
		let pane = StagePaneView(descriptor: descriptor)
		pane.headerModel.isLeadingPane = true
		pane.headerModel.isSidebarCollapsed = true
		pane.frame = NSRect(x: 0, y: 0, width: 220, height: 500)
		container.addSubview(pane)
		pane.layoutSubtreeIfNeeded()
		pumpRunLoop(0.02)

		precondition(
			StagePaneHeaderView.isVeryCompactHeader(for: 220),
			"220pt 4-pane split header must enter very compact mode"
		)
		precondition(
			StagePaneHeaderView.effectiveHorizontalPadding(for: 220) == 6,
			"Compact split header horizontal padding (and drag overlay strip width) must shrink to 6pt"
		)
		precondition(
			abs(pane.headerHostingView.frame.width - 220) < 0.5,
			"Pane header hosting view must stay constrained to 220pt pane width"
		)
		precondition(
			!pane.headerModel.showsReloadButton
				&& !pane.headerModel.showsSiteControlsButton
				&& !pane.headerModel.showsSplitOptionsButton,
			"Unfocused split pane must collapse hover-reveal controls out of layout"
		)

		// Focused pane reveals reload/site-controls/split-options while staying constrained to 220pt.
		pane.headerModel.isFocused = true
		pane.layoutSubtreeIfNeeded()
		pumpRunLoop(0.02)
		precondition(
			pane.headerModel.showsReloadButton
				&& pane.headerModel.showsSiteControlsButton
				&& pane.headerModel.showsSplitOptionsButton,
			"Focused split pane must reveal reload, site controls, and split options"
		)
		precondition(
			abs(pane.headerHostingView.frame.width - 220) < 0.5,
			"Focused 220pt split pane header must remain constrained to 220pt"
		)
	}

	// MARK: - P0-2: Short & Long JS Dialog Modal Sizing

	static func testP0_2_ShortAndLongJsDialogModalHeight() {
		let contentWidth = 400 - ArcModalPalette.cardHorizontalPadding * 2
		let shortHosting = NSHostingView(
			rootView: JsDialogMessageContent(messageText: "Saved!", isDark: false)
				.frame(width: contentWidth)
		)
		let shortHeight = shortHosting.fittingSize.height
		precondition(
			shortHeight >= 14 && shortHeight <= 30,
			"Short 1-line JS alert message must size snugly to text without a 260pt void (got height \(shortHeight))"
		)

		let longMessage = Array(repeating: "Line of alert text that should trigger vertical scrolling.", count: 30)
			.joined(separator: "\n")
		let longHosting = NSHostingView(
			rootView: JsDialogMessageContent(messageText: longMessage, isDark: false)
				.frame(width: contentWidth)
		)
		let longHeight = longHosting.fittingSize.height
		precondition(
			abs(longHeight - 260) <= 1.0,
			"Long JS alert message must cap cleanly at 260pt scrollable height (got height \(longHeight))"
		)
	}

	// MARK: - P0-3: Space Icon Picker Polarity Resolution

	static func testP0_3_IconPickerRespectsCardPolarityOverAppAppearance() {
		// resolvedSystemColorScheme must honor the SwiftUI/window fallback color scheme instead of
		// unconditionally overriding it with NSApp.effectiveAppearance.
		precondition(
			SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: .dark) == .dark,
			"Dark window colorScheme must not be overwritten by light NSApp.effectiveAppearance"
		)
		precondition(
			SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: .light) == .light,
			"Light window colorScheme must not be overwritten by dark NSApp.effectiveAppearance"
		)
		precondition(
			SidebarPopoverAppearance.isDark(for: .default, systemColorScheme: .dark),
			"Default theme inside a dark window must resolve to dark popover surface"
		)
		precondition(
			!SidebarPopoverAppearance.isDark(for: .default, systemColorScheme: .light),
			"Default theme inside a light window must resolve to light popover surface"
		)

		let explicitDarkTheme = SpaceTheme(
			style: .default,
			colors: [],
			appearance: "dark"
		)
		precondition(
			SidebarPopoverAppearance.isDark(for: explicitDarkTheme, systemColorScheme: .light),
			"Explicit dark Space theme in a light app must resolve to dark popover surface"
		)
	}

	// MARK: - P0-4: Theme Picker Floating Panel, Escape Revert, and Zero Commit Flicker

	static func testP0_4_ThemePickerFloatingPanelEscapeRevertAndZeroCommitFlicker() {
		let spaceID = UUID()
		let profileID = UUID()
		let spy = PopoversStageSidebarSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(makeSnapshot(spaceID: spaceID, profileID: profileID, theme: .default))

		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 640))
		defer { window.close() }
		let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
		window.contentView = root

		let headerView = SpaceHeaderView(frame: NSRect(x: 12, y: 560, width: 220, height: 34))
		headerView.model = model
		root.addSubview(headerView)
		headerView.layoutSubtreeIfNeeded()

		let headerMenu = SpaceHeaderMenuController()
		let space = model.snapshot.activeSpace!
		headerMenu.presentThemePicker(for: space, anchorView: headerView, in: headerView)

		precondition(
			headerMenu.themePickerController?.panel != nil,
			"SpaceHeaderMenuController must present Theme Picker via FloatingThemePickerPanel"
		)

		// Live preview a gradient theme, then press Escape -> must revert, NOT commit.
		let oceanTheme = SpaceTheme.ocean
		model.previewTheme(oceanTheme)
		precondition(model.previewedTheme == oceanTheme)

		headerMenu.themePickerController?.panel?.cancelOperation(nil)
		precondition(
			headerMenu.themePickerController?.isPresented == false,
			"Escape must dismiss FloatingThemePickerPanel"
		)
		precondition(
			spy.updatedSpaceThemes.isEmpty,
			"Pressing Escape in SpaceHeaderMenuController Theme Picker must revert instead of committing"
		)
		precondition(
			model.previewedTheme == nil,
			"Reverting via Escape must clear previewedTheme"
		)

		// Now verify outside-click commits and SidebarViewModel.updateSpaceTheme never flashes
		// the stale snapshot.activeTheme before delegate updates snapshot.
		var observedThemeDuringDelegateCall: SpaceTheme?
		spy.onUpdateSpaceTheme = { [weak model] updatedSpaceID, updatedTheme, iconName in
			guard let model else { return }
			observedThemeDuringDelegateCall = model.previewedTheme ?? model.snapshot.activeTheme
			model.update(
				makeSnapshot(
					spaceID: updatedSpaceID,
					profileID: profileID,
					theme: updatedTheme,
					iconName: iconName ?? "arc.planet"
				)
			)
		}

		headerMenu.presentThemePicker(for: space, anchorView: headerView, in: headerView)
		model.previewTheme(oceanTheme)
		model.updateSpaceTheme(spaceID, theme: oceanTheme, iconName: nil)
		precondition(
			observedThemeDuringDelegateCall == oceanTheme,
			"updateSpaceTheme must keep active theme equal to committed theme during delegate call (no 1-frame stale flash)"
		)
		precondition(
			model.previewedTheme == nil && model.snapshot.activeTheme == oceanTheme,
			"After commit, previewedTheme clears while snapshot holds committed theme"
		)
		headerMenu.dismissAllPickers(commitTheme: false, in: headerView)

		// Also verify SpaceBarMenuAndPickerController routes through FloatingThemePickerPanel
		// and reverts on Escape.
		let spaceBar = SpaceBarView(frame: NSRect(x: 12, y: 12, width: 220, height: 34))
		spaceBar.model = model
		root.addSubview(spaceBar)
		spaceBar.layoutSubtreeIfNeeded()
		let slotAnchor = SpaceBarSlotView(spaceID: spaceID)
		slotAnchor.frame = NSRect(x: 4, y: 4, width: 28, height: 28)
		spaceBar.addSubview(slotAnchor)

		let barController = SpaceBarMenuAndPickerController()
		spy.updatedSpaceThemes.removeAll()
		barController.presentThemePicker(for: spaceID, anchorView: slotAnchor, in: spaceBar)
		precondition(
			barController.themePickerController?.panel != nil,
			"SpaceBarMenuAndPickerController must present Theme Picker via FloatingThemePickerPanel"
		)
		barController.themePickerController?.panel?.cancelOperation(nil)
		precondition(
			spy.updatedSpaceThemes.isEmpty,
			"Pressing Escape in SpaceBar Theme Picker must revert instead of committing"
		)
	}

	// MARK: - P0-5: Permission Popover Keyboard Handling When Main Window Holds Focus

	static func testP0_5_PermissionPopoverKeyboardWorksWhenMainWindowHoldsFocus() {
		let window = makeOffscreenWindow(size: NSSize(width: 800, height: 500))
		defer { window.close() }
		let anchor = NSView(frame: NSRect(x: 40, y: 440, width: 32, height: 26))
		window.contentView?.addSubview(anchor)
		window.orderBack(nil)

		let model = StagePermissionBannerModel()
		var decisions: [(UInt64, ri_permission_decision)] = []
		model.onRespond = { reqID, decision in
			decisions.append((reqID, decision))
		}

		let prompt = PendingPermissionPrompt(
			requestID: 42,
			tabHandle: 1,
			permissionType: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue),
			origin: "https://meet.example.com"
		)
		model.prompt = prompt

		let controller = StagePermissionPopoverController()
		defer { controller.dismiss() }
		controller.sync(prompt: prompt, model: model, anchorView: anchor, anchorRect: anchor.bounds)
		precondition(controller.isPopoverShown, "Permission popover must be shown")
		precondition(model.focusedButton == .notNow, "Initial focused button must be .notNow")

		// Tab and Return on the main browser window must pass through untouched to Chromium web inputs.
		let tabEvent = makeKeyEvent(keyCode: 48, window: window)
		precondition(
			controller.handleKeyEvent(tabEvent) === tabEvent,
			"Tab key routed to main window must pass through untouched to Chromium"
		)
		precondition(model.focusedButton == .notNow, "Main-window Tab must not change permission popover focus")

		let returnEvent = makeKeyEvent(keyCode: 36, window: window, characters: "\r")
		precondition(
			controller.handleKeyEvent(returnEvent) === returnEvent,
			"Return key routed to main window must pass through untouched to Chromium"
		)
		precondition(decisions.isEmpty, "Main-window Return must not trigger a permission decision")

		// Escape on the main window dismisses/denies (.notNow) when no higher-priority overlay holds focus.
		let escapeEvent = makeKeyEvent(keyCode: 53, window: window)
		precondition(
			controller.handleKeyEvent(escapeEvent) == nil,
			"Escape key routed to main window must dismiss permission popover"
		)
		precondition(
			decisions.last?.0 == 42 && decisions.last?.1 == RI_PERMISSION_DISMISS,
			"Escape must send Not Now / deny-once decision"
		)

		// When a higher-priority overlay (Command Bar / Find Bar / focus lock) is active on ArcLayoutContainerView,
		// main-window Escape must pass through untouched to that overlay.
		let layoutWindow = makeOffscreenWindow(size: NSSize(width: 900, height: 600))
		defer { layoutWindow.close() }
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
		layoutWindow.contentView = layout
		layoutWindow.orderBack(nil)
		let layoutAnchor = NSView(frame: NSRect(x: 40, y: 540, width: 32, height: 26))
		layout.addSubview(layoutAnchor)

		decisions.removeAll()
		let layoutController = StagePermissionPopoverController()
		defer { layoutController.dismiss() }
		layoutController.sync(prompt: prompt, model: model, anchorView: layoutAnchor, anchorRect: layoutAnchor.bounds)
		layout.stage.findModel.findState.isVisible = true
		let blockedEscape = makeKeyEvent(keyCode: 53, window: layoutWindow)
		precondition(
			layoutController.handleKeyEvent(blockedEscape) === blockedEscape,
			"Escape must pass through to active Find Bar instead of dismissing permission popover"
		)
		precondition(decisions.isEmpty)
		layout.stage.findModel.findState.isVisible = false
		let allowedEscape = makeKeyEvent(keyCode: 53, window: layoutWindow)
		precondition(
			layoutController.handleKeyEvent(allowedEscape) == nil,
			"Escape must dismiss permission popover once Find Bar is closed"
		)
		precondition(decisions.last?.0 == 42 && decisions.last?.1 == RI_PERMISSION_DISMISS)
	}

	// MARK: - P0-6: Little Arc Move to Space Custom Ionicons Rendering

	static func testP0_6_LittleArcMoveToSpaceRendersCustomIonicons() {
		// Verify canonical decoding & rasterization of arc.* Ionicons used in Little Arc Move-to-Space.
		for iconToken in ["arc.planet", "arc.terminal", "arc.shapes"] {
			let decoded = WorkspaceIconCodec.decode(iconToken)
			if case .custom(let customIcon) = decoded.canonical {
				let image = customIcon.renderTemplateNSImage(pointSize: 13)
				precondition(
					image.size.width > 0 && image.size.height > 0,
					"Custom Space icon \(iconToken) must render non-empty Ionicons template image"
				)
			} else {
				preconditionFailure("Expected \(iconToken) to decode to .custom Ionicon")
			}
		}

		// Verify LittleArcMoveMenuPopover hosts cleanly with custom arc.* icons, emoji, and empty icon.
		let model = LittleArcWindowModel()
		let targetID = UUID()
		model.title = "Docs"
		model.urlString = "https://arc.net/docs"
		model.targetSpaceID = targetID
		model.availableSpaces = [
			LittleArcSpaceOption(
				id: targetID,
				profileID: UUID(),
				name: "Personal",
				profileName: "Default",
				iconName: "arc.planet",
				theme: .ocean,
				showProfileName: false
			),
			LittleArcSpaceOption(
				id: UUID(),
				profileID: UUID(),
				name: "Code",
				profileName: "Work",
				iconName: "arc.terminal",
				theme: .forest,
				showProfileName: true
			),
			LittleArcSpaceOption(
				id: UUID(),
				profileID: UUID(),
				name: "Reading",
				profileName: "Default",
				iconName: "📚",
				theme: .sunset,
				showProfileName: false
			)
		]
		let hosting = NSHostingView(rootView: LittleArcMoveMenuPopover(model: model, isDark: false))
		precondition(hosting.fittingSize.width >= 268 && hosting.fittingSize.height > 120)
	}

	// MARK: - P1-1: Runloop-Deferred Picker Presentation from Context Menus

	static func testP1_1_MenuLaunchedPickersDeferPastMenuTeardown() {
		let spaceID = UUID()
		let profileID = UUID()
		let model = SidebarViewModel()
		model.update(makeSnapshot(spaceID: spaceID, profileID: profileID, theme: .default))

		let window = makeOffscreenWindow(size: NSSize(width: 900, height: 640))
		defer { window.close() }
		let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
		window.contentView = root

		let headerView = SpaceHeaderView(frame: NSRect(x: 12, y: 560, width: 220, height: 34))
		headerView.model = model
		root.addSubview(headerView)

		let controller = SpaceHeaderMenuController()
		defer { controller.dismissAllPickers(commitTheme: false, in: headerView) }
		let menu = controller.buildSpaceMenu(for: model.snapshot.activeSpace!, anchorView: headerView, in: headerView)
		precondition(menu != nil)
		let editThemeItem = menu!.items.first(where: { $0.title == "Edit Theme Color…" })!

		// Triggering menu action synchronously must NOT open the panel before NSMenu teardown completes.
		_ = editThemeItem.target?.perform(editThemeItem.action, with: editThemeItem)
		precondition(
			!controller.isAnyPickerOpen,
			"Menu-launched theme picker must defer to the next runloop turn rather than opening mid-menu-teardown"
		)

		pumpRunLoop(0.03)
		precondition(
			controller.isAnyPickerOpen,
			"Deferred menu-launched theme picker must open on the next runloop turn"
		)
	}

	// MARK: - P1-2: Link Peek Expand-to-Tab Animation Guard

	static func testP1_2_PeekExpandAnimationSurvivesEngineMetadataUpdates() {
		let window = makeOffscreenWindow(size: NSSize(width: 1000, height: 700))
		defer { window.close() }
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = stage
		stage.layoutSubtreeIfNeeded()

		stage.setPeekPresented(
			true,
			url: "https://example.com",
			title: "Loading...",
			isLoading: true,
			loadProgress: 0.3
		)
		precondition(stage.peekContainerView.model.isPresented)

		// Begin expand animation; verify syncVisibilityAndLayout while isExpanding does not reset state.
		var expandCompleted = false
		stage.peekContainerView.performExpandedAnimation {
			expandCompleted = true
		}
		// In headless prohibited mode without active window animations, performExpandedAnimation finishes synchronously.
		// Verify explicit guard on syncVisibilityAndLayout when isExpanding is active.
		if !expandCompleted {
			precondition(stage.peekContainerView.isExpanding)
			let beforeFrame = stage.peekContainerView.cardView.frame
			stage.setPeekPresented(
				true,
				url: "https://example.com",
				title: "Updated Title",
				isLoading: true,
				loadProgress: 0.75
			)
			precondition(stage.peekContainerView.isExpanding, "Engine metadata update must not abort expand animation")
			precondition(stage.peekContainerView.cardView.frame == beforeFrame)
		} else {
			precondition(stage.peekContainerView.isHidden, "Completed expand animation hides peek container")
		}
	}

	// MARK: - P1-3: Theme Picker Pad Horizontal Reach & Near-Black Coupled Scaling

	static func testP1_3_ThemePickerPadHorizontalReachAndNearBlackCoupling() {
		let padSize = CGSize(width: 270, height: 264)
		let radii = ThemePolarPoint.padRadii(in: padSize)
		precondition(
			radii.rx >= 110,
			"270pt wide color pad must allow >= 110pt horizontal radius instead of 72pt dead-zone clamp (got \(radii.rx))"
		)
		precondition(
			radii.ry >= 70 && radii.ry <= 80,
			"264pt tall color pad vertical radius must clear top/bottom control bars (got \(radii.ry))"
		)

		// Dragging to left edge (5, 132) must reach well past x = 35 (no 63pt dead zone).
		var stop = ThemePolarPoint(hue: 0.5, saturation: 0.78, lightness: 0.5)
		stop.move(to: CGPoint(x: 5, y: 132), in: padSize)
		let clampedPos = stop.point(in: padSize)
		precondition(
			clampedPos.x < 30,
			"Dragging handle to left pad edge must reach near the left border (got x=\(clampedPos.x))"
		)

		// Near-black coupled drag: dragging primary from lightness 0.02 -> 0.12 must NOT blow out
		// a secondary stop at lightness 0.65 to 0.97.
		var rig = ThemePolarRig(
			stops: [
				ThemePolarPoint(hue: 0.0, saturation: 0.78, lightness: 0.02),
				ThemePolarPoint(hue: 0.5, saturation: 0.78, lightness: 0.65)
			],
			activeIndex: 0
		)
		let startCenter = rig.points(in: padSize)[0]
		rig.beginDrag(at: startCenter, in: padSize)
		let dragTarget = ThemePolarPoint(hue: 0.0, saturation: 0.78, lightness: 0.12).point(in: padSize)
		rig.updateDrag(to: dragTarget, in: padSize)
		let newSecondaryLightness = rig.stops[1].lightness
		precondition(
			newSecondaryLightness >= 0.70 && newSecondaryLightness <= 0.80,
			"Dragging primary out of near-black (+0.10 lightness) must move secondary smoothly (~0.75), not spike to 0.97 (got \(newSecondaryLightness))"
		)
	}

	// MARK: - P1-4: Split Divider Hover Pill Contrast & Explicit Polarity

	static func testP1_4_SplitDividerHoverPillContrastAndExplicitPolarity() {
		let lightApp = NSAppearance(named: .aqua)!
		let darkApp = NSAppearance(named: .darkAqua)!

		// Saturated dark colorful Space theme uses high-contrast white bezel ink, not same-hue accent.
		let deepBlue = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.12, green: 0.24, blue: 0.62, alpha: 1.0)],
			intensityFactor: 0.92
		)
		let bluePill = BrowserAppearance.resolveSRGB(
			StageSplitDividerView.pillColor(for: deepBlue, effectiveAppearance: lightApp, isDragging: false)
		)
		precondition(
			bluePill.redComponent > 0.9 && bluePill.greenComponent > 0.9 && bluePill.blueComponent > 0.9,
			"Divider hover pill on dark colorful bezel must use high-contrast light ink, not same-hue accent"
		)

		// Light/pastel colorful Space theme uses high-contrast dark ink (achromatic, never same-hue accent).
		let coralLight = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.94, green: 0.56, blue: 0.52, alpha: 1.0)],
			intensityFactor: 0.65
		)
		let coralPill = BrowserAppearance.resolveSRGB(
			StageSplitDividerView.pillColor(for: coralLight, effectiveAppearance: lightApp, isDragging: false)
		)
		precondition(
			coralPill.redComponent < 0.1 && coralPill.greenComponent < 0.1 && coralPill.blueComponent < 0.1,
			"Divider hover pill on light colorful bezel must use high-contrast dark ink, not same-hue accent"
		)

		// Explicit dark Space appearance on a light window must respect Space polarity.
		let explicitDark = SpaceTheme(style: .default, colors: [], appearance: "dark")
		let explicitDarkPill = BrowserAppearance.resolveSRGB(
			StageSplitDividerView.pillColor(for: explicitDark, effectiveAppearance: lightApp, isDragging: false)
		)
		precondition(
			explicitDarkPill.redComponent > 0.9,
			"Divider hover pill must respect explicit dark Space appearance even on a light window"
		)

		// Explicit light Space appearance on a dark window must use dark contrasting ink.
		let explicitLight = SpaceTheme(style: .default, colors: [], appearance: "light")
		let explicitLightPill = BrowserAppearance.resolveSRGB(
			StageSplitDividerView.pillColor(for: explicitLight, effectiveAppearance: darkApp, isDragging: false)
		)
		precondition(
			explicitLightPill.redComponent < 0.1,
			"Divider hover pill must respect explicit light Space appearance even on a dark window"
		)
	}

	// MARK: - P1-5: Tab Switcher HUD 4-Pane Split Preview

	static func testP1_5_TabSwitcherHUDShowsAllFourSplitPanes() {
		let groupID = UUID()
		let panes = ["arc.net", "github.com", "figma.com", "linear.app"].map { host in
			TabSwitcherSplitPane(
				itemID: UUID(),
				title: host,
				urlString: "https://\(host)",
				favicon: nil,
				thumbnail: nil,
				pageThemeColor: nil
			)
		}
		let item = TabSwitcherItem(
			id: panes[0].itemID,
			title: "4-Pane Split",
			urlString: "https://arc.net",
			favicon: nil,
			thumbnail: nil,
			pageThemeColor: nil,
			isLive: true,
			isSleeping: false,
			splitGroupID: groupID,
			splitOrientation: .horizontal,
			splitPanes: panes
		)
		precondition(item.splitPanes.count == SplitGroupRecord.maxPaneCount)

		let hud = TabSwitcherHUDView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
		hud.update(items: [item], selectedIndex: 0, theme: .default, visible: true)
		hud.layoutSubtreeIfNeeded()
		precondition(!hud.isHidden && hud.panelFrame.width > 180 && hud.panelFrame.height > 120)
	}

	// MARK: - P1-6: Tooltip Card Asymmetric Pointer Flip for `.above`

	static func testP1_6_TooltipCardFlipsSharpPointerForAbovePlacement() {
		let belowLeading = ArcPillTooltipCardView.cornerRadii(placement: .below, flippedHorizontal: false)
		precondition(
			belowLeading.topLeading == 5
				&& belowLeading.topTrailing == 16
				&& belowLeading.bottomLeading == 16
				&& belowLeading.bottomTrailing == 16,
			".below non-flipped tooltip must place 5pt sharp corner at topLeading"
		)

		let aboveLeading = ArcPillTooltipCardView.cornerRadii(placement: .above, flippedHorizontal: false)
		precondition(
			aboveLeading.bottomLeading == 5
				&& aboveLeading.topLeading == 16
				&& aboveLeading.topTrailing == 16
				&& aboveLeading.bottomTrailing == 16,
			".above non-flipped tooltip must flip 5pt sharp corner to bottomLeading"
		)

		let aboveTrailing = ArcPillTooltipCardView.cornerRadii(placement: .above, flippedHorizontal: true)
		precondition(
			aboveTrailing.bottomTrailing == 5
				&& aboveTrailing.bottomLeading == 16
				&& aboveTrailing.topLeading == 16
				&& aboveTrailing.topTrailing == 16,
			".above horizontally-flipped tooltip must flip 5pt sharp corner to bottomTrailing"
		)
	}

	// MARK: - P1-7: Credential Popover Focus Lock, Return-to-Save, and IME Guard

	static func testP1_7_CredentialPopoverFocusLockReturnSubmitAndIMEGuard() {
		let window = makeOffscreenWindow(size: NSSize(width: 960, height: 640))
		defer { window.close() }
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		window.contentView = layout
		layout.layoutSubtreeIfNeeded()
		window.orderBack(nil)

		let anchor = NSView(frame: NSRect(x: 40, y: 580, width: 32, height: 26))
		layout.addSubview(anchor)

		let model = StageCredentialPopoverModel()
		var decisions: [(UInt64, ri_password_prompt_decision, String?)] = []
		model.onRespondPassword = { reqID, decision, edited in
			decisions.append((reqID, decision, edited))
		}
		let prompt = StageCredentialPrompt.password(
			SDKPasswordPrompt(
				requestID: 77,
				tabHandle: 1,
				kind: .save,
				origin: "https://github.com",
				username: "octocat",
				passwordLength: 12,
				canNeverSave: true
			)
		)

		let controller = StageCredentialPopoverController()
		defer { controller.dismiss() }
		controller.sync(prompt: prompt, model: model, anchorView: anchor, anchorRect: anchor.bounds)
		precondition(controller.isPopoverShown, "Credential popover must be shown")
		precondition(
			layout.overlayController.hasActiveFocusLock,
			"Credential popover must acquire window focus lock while presented"
		)

		// Return key submits/saves credential with edited username.
		model.editedUsername = "octocat-pro"
		let returnEvent = makeKeyEvent(keyCode: 36, window: window, characters: "\r")
		precondition(
			controller.handleKeyEvent(returnEvent) == nil,
			"Return key must be handled by credential popover even when main window holds focus"
		)
		precondition(
			decisions.last?.0 == 77
				&& decisions.last?.1 == RI_PASSWORD_PROMPT_SAVE_OR_UPDATE
				&& decisions.last?.2 == "octocat-pro",
			"Return key must save credential with edited username"
		)

		// Escape key dismisses credential prompt.
		let escEvent = makeKeyEvent(keyCode: 53, window: window)
		precondition(controller.handleKeyEvent(escEvent) == nil, "Escape must dismiss credential popover")
		precondition(decisions.last?.1 == RI_PASSWORD_PROMPT_DISMISS)

		// Dismissing controller must release focus lock cleanly.
		controller.dismiss()
		precondition(
			!layout.overlayController.hasActiveFocusLock,
			"Dismissing credential popover must release window focus lock"
		)
	}

	// MARK: - P1-8: Mini Player Card Hairline Border on Pure Black Themes

	static func testP1_8_MiniPlayerCardHasVisibleBorderOnPureBlackThemes() {
		let darkBorder = BrowserAppearance.resolveSRGB(SidebarMiniPlayerView.cardBorderColor(isDark: true))
		precondition(
			darkBorder.redComponent > 0.9 && darkBorder.alphaComponent >= 0.10,
			"Dark/pure-black Mini Player card must render a subtle light hairline border stroke"
		)
		let lightBorder = BrowserAppearance.resolveSRGB(SidebarMiniPlayerView.cardBorderColor(isDark: false))
		precondition(
			lightBorder.redComponent < 0.1 && lightBorder.alphaComponent >= 0.05,
			"Light Mini Player card must render a subtle dark hairline border stroke"
		)
	}
}
