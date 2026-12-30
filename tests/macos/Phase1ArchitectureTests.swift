import AppKit
import CoreGraphics
import Foundation
import SwiftUI

enum Phase1ArchitectureTests {
	static func runAll() {
		testWorkspaceIconCodecLosslessRoundTripAndCatalogParity()
		testCustomSpaceIconsAndLibraryAvoidAlphaDoubleBlending()
		testSpaceRecordIconAndThemeColorRGBA()
		testAnchoredPanelShadowMarginConstrainFrameAndIMEGuard()
		testExtensionPopupFloatingLevelAndAutoHideLockRefCounting()
		testArcWindowOwnedPanelVibrancyPinning()
		testWindowOverlayControllerFocusLocksAndSidebarAutoHideIntegration()
		testArcModalExitInterruptionRePresentAndKeyboardActions()
	}

	private final class AnimatedTestWindow: HeadlessTestWindow {
		override var isVisible: Bool { true }
	}

	// MARK: - WorkspaceIconCodec, SpaceRecord.icon & ThemeColorRGBA

	static func testWorkspaceIconCodecLosslessRoundTripAndCatalogParity() {
		// 56-icon catalog parity between UI catalog and pure-Foundation codec.
		precondition(
			ArcSpaceIconCatalog.all.count == 56,
			"ArcSpaceIconCatalog must contain exactly 56 canonical icons (got \(ArcSpaceIconCatalog.all.count))"
		)
		precondition(
			WorkspaceIconCodec.canonicalCatalogTokens.count == 56,
			"WorkspaceIconCodec.canonicalCatalogTokens must contain exactly 56 tokens"
		)
		let catalogTokens = Set(ArcSpaceIconCatalog.all.map(\.token))
		precondition(
			catalogTokens == WorkspaceIconCodec.canonicalCatalogTokens,
			"ArcSpaceIconCatalog tokens must match WorkspaceIconCodec.canonicalCatalogTokens exactly"
		)

		// Lossless encode(decode(s)) == s across all token categories.
		var samples: [String] = [
			"",
			"   ",
			"  star.fill  ",
			"globe",
			"music.note",
			"star",
			"colorPallete",
			"fileTrayFull",
			"arc.unknown",
			"Custom_Token/42",
			"Hello World",
			"\u{1F680}",
			"\u{1F469}\u{200D}\u{1F4BB}",
			"1\u{FE0F}\u{20E3}",
			"star..fill",
			".leadingdot",
		]
		samples.append(contentsOf: ArcCustomSpaceIcon.allCases.map(\.rawValue))
		samples.append(contentsOf: ArcSpaceIconCatalog.all.map(\.token))

		let encoder = JSONEncoder()
		let decoder = JSONDecoder()
		for raw in samples {
			let decoded = WorkspaceIconCodec.decode(raw)
			let reencoded = WorkspaceIconCodec.encode(decoded)
			precondition(
				reencoded == raw,
				"WorkspaceIconCodec round-trip must be lossless for '\(raw)' (got '\(reencoded)')"
			)
			precondition(decoded.storageToken == raw)

			if let jsonData = try? encoder.encode(decoded),
			   let roundTripped = try? decoder.decode(WorkspaceIcon.self, from: jsonData) {
				precondition(
					roundTripped == decoded && roundTripped.storageToken == raw,
					"WorkspaceIcon Codable round-trip must preserve '\(raw)'"
				)
			} else {
				fatalError("WorkspaceIcon Codable round-trip failed for '\(raw)'")
			}
		}

		// Classification & canonical alias resolution without breaking lossless storage.
		precondition(WorkspaceIconCodec.decode("") == .none)
		precondition(WorkspaceIconCodec.decode("arc.planet") == .custom(.planet))
		precondition(WorkspaceIconCodec.decode("star.fill") == .symbol("star.fill"))
		precondition(WorkspaceIconCodec.decode("\u{1F680}") == .emoji("\u{1F680}"))
		precondition(WorkspaceIconCodec.decode("  star.fill  ") == .raw("  star.fill  "))
		precondition(WorkspaceIconCodec.decode("arc.unknown") == .raw("arc.unknown"))

		let legacyGlobe = WorkspaceIconCodec.decode("globe")
		precondition(legacyGlobe.storageToken == "globe")
		precondition(legacyGlobe.canonical == .custom(.planet))
		precondition(legacyGlobe.canonicalToken == "arc.planet")

		let legacyPalette = WorkspaceIconCodec.decode("colorPallete")
		precondition(legacyPalette.storageToken == "colorPallete")
		precondition(legacyPalette.canonical == .symbol("paintpalette.fill"))
	}

	static func testSpaceRecordIconAndThemeColorRGBA() {
		var space = SpaceRecord(profileID: UUID(), name: "Work", iconName: "arc.code")
		precondition(space.icon == .custom(.code))
		space.icon = .emoji("\u{1F525}")
		precondition(space.iconName == "\u{1F525}" && space.icon == .emoji("\u{1F525}"))
		space.icon = .symbol("bookmark.fill")
		precondition(space.iconName == "bookmark.fill" && space.icon == .symbol("bookmark.fill"))
		space.icon = .none
		precondition(space.iconName.isEmpty && space.icon == .none)
		space.iconName = "  preserved  "
		precondition(space.icon == .raw("  preserved  ") && space.icon.storageToken == "  preserved  ")

		// ThemeColorRGBA hex parsing and round-trip.
		guard let hex6 = ThemeColorRGBA(hex: " #1a2B3c ") else {
			fatalError("6-digit hex color must parse")
		}
		precondition(hex6.hexString == "#1A2B3C")
		precondition(abs(hex6.alpha - 1.0) < 0.0001)

		guard let hex8 = ThemeColorRGBA(hex: "1A2B3C80") else {
			fatalError("8-digit hex color must parse")
		}
		precondition(hex8.hexString == "#1A2B3C")
		precondition(abs(hex8.alpha - (128.0 / 255.0)) < 0.001)

		precondition(ThemeColorRGBA(hex: "") == nil)
		precondition(ThemeColorRGBA(hex: "#12345") == nil)
		precondition(ThemeColorRGBA(hex: "#GGGGGG") == nil)
		precondition(ThemeColorRGBA(hex: "#123456789") == nil)

		// [0, 1] channel clamping including negative, > 1, NaN, and infinity.
		let clampedInit = ThemeColorRGBA(red: -0.5, green: 1.8, blue: .nan, alpha: .infinity)
		precondition(clampedInit.red == 0.0 && clampedInit.green == 1.0 && clampedInit.blue == 0.0 && clampedInit.alpha == 0.0)

		var mutated = ThemeColorRGBA(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.5)
		mutated.red = -2.0
		mutated.green = 3.5
		mutated.blue = -.infinity
		mutated.alpha = .nan
		let reClamped = mutated.clamped
		precondition(reClamped.red == 0.0 && reClamped.green == 1.0 && reClamped.blue == 0.0 && reClamped.alpha == 0.0)
		precondition(mutated.hexString == "#00FF00")
	}

	// MARK: - AnchoredPanelPresenter, ExtensionPopup & ArcWindow Vibrancy

	static func testAnchoredPanelShadowMarginConstrainFrameAndIMEGuard() {
		let parentWindow = HeadlessTestWindow(
			contentRect: NSRect(x: 100, y: 100, width: 1000, height: 700),
			styleMask: [.titled, .closable, .resizable],
			backing: .buffered,
			defer: false
		)
		let pad: CGFloat = 24
		var config = AnchoredPanelConfiguration()
		config.keyWithoutMain = true
		config.shadowStyle = .evenOddCutout(padding: pad, cornerRadius: 12)
		config.dismissMode = .outsideCardClickOnly

		let presenter = AnchoredPanelPresenter(configuration: config)
		defer { presenter.resetForTesting() }

		var dismissReasons: [AnchoredPanelPresenter.DismissReason] = []
		presenter.onDismiss = { reason in
			dismissReasons.append(reason)
		}

		let cardView = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 140))
		let cardScreenFrame = NSRect(x: 300, y: 260, width: 220, height: 140)
		presenter.present(
			cardContentView: cardView,
			cardFrameInScreen: cardScreenFrame,
			parentWindow: parentWindow,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)

		guard let panel = presenter.panel, let stageView = presenter.stageView else {
			fatalError("AnchoredPanelPresenter must create panel and stageView on present")
		}

		precondition(!panel.hasShadow, "AnchoredPanel must disable OS window shadow in favor of inner CALayer shadow")
		precondition(
			panel.frame == AnchoredPlacementSolver.paddedFrame(fromCardFrame: cardScreenFrame, padding: pad),
			"panel frame must expand by shadow padding around cardFrame"
		)
		precondition(
			stageView.cardFrame == NSRect(x: pad, y: pad, width: cardScreenFrame.width, height: cardScreenFrame.height),
			"stageView.cardFrame must match inset card bounds"
		)

		// Hit-test passthrough outside cardFrame vs inside cardFrame.
		let marginPoint = NSPoint(x: 6, y: 6)
		let insideCardPoint = NSPoint(x: pad + 20, y: pad + 20)
		precondition(stageView.hitTest(marginPoint) == nil, "shadow margin must pass hits through")
		precondition(stageView.hitTest(insideCardPoint) != nil, "points inside cardFrame must hit content")

		// Outside-click classification across card interior, 24pt shadow margin, and external window.
		precondition(
			!presenter.shouldDismissOnOutsideClick(clickedWindow: panel, locationInWindow: insideCardPoint),
			"click inside cardFrame must not dismiss"
		)
		precondition(
			presenter.shouldDismissOnOutsideClick(clickedWindow: panel, locationInWindow: marginPoint),
			"click inside 24pt transparent shadow margin must classify as outside click"
		)
		precondition(
			presenter.shouldDismissOnOutsideClick(clickedWindow: parentWindow, locationInWindow: NSPoint(x: 10, y: 10)),
			"click in parent window must classify as outside click"
		)

		// constrainFrameRect passthrough must never clamp shadow-padded off-anchor rects.
		let offscreenRect = NSRect(x: -18, y: -22, width: 268, height: 188)
		precondition(
			panel.constrainFrameRect(offscreenRect, to: NSScreen.main) == offscreenRect,
			"AnchoredPanel.constrainFrameRect must return frameRect unmodified"
		)

		// Synthetic mouse event inside card does not dismiss; click in shadow margin dismisses.
		if let insideClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: insideCardPoint,
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: panel.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1.0
		) {
			_ = presenter.handleLocalEvent(insideClick)
			precondition(presenter.isVisible && dismissReasons.isEmpty)
		}
		if let marginClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: marginPoint,
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: panel.windowNumber,
			context: nil,
			eventNumber: 2,
			clickCount: 1,
			pressure: 1.0
		) {
			_ = presenter.handleLocalEvent(marginClick)
			precondition(!presenter.isVisible && dismissReasons == [.outsideClick])
		}

		// CJK IME composition guard must block Escape dismissal while marked text is active.
		dismissReasons.removeAll()
		var escapeConfig = AnchoredPanelConfiguration()
		escapeConfig.keyWithoutMain = true
		escapeConfig.dismissMode = .outsideCardOrEscape
		let imePresenter = AnchoredPanelPresenter(configuration: escapeConfig)
		defer { imePresenter.resetForTesting() }
		imePresenter.onDismiss = { reason in dismissReasons.append(reason) }

		let imeTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 180, height: 40))
		imeTextView.isEditable = true
		imePresenter.present(
			cardContentView: imeTextView,
			cardFrameInScreen: NSRect(x: 320, y: 300, width: 180, height: 40),
			parentWindow: parentWindow,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)
		guard let imePanel = imePresenter.panel else {
			fatalError("IME test panel must be created")
		}
		_ = imePanel.makeFirstResponder(imeTextView)
		imeTextView.setMarkedText("\u{4E2D}\u{6587}", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
		precondition(
			IMECompositionGuard.hasActiveMarkedText(in: imePanel),
			"IMECompositionGuard must detect active marked text on panel first responder"
		)

		if let escEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: imePanel.windowNumber,
			context: nil,
			characters: "\u{1B}",
			charactersIgnoringModifiers: "\u{1B}",
			isARepeat: false,
			keyCode: 53
		) {
			imePanel.keyDown(with: escEvent)
			_ = imePresenter.handleLocalEvent(escEvent)
			precondition(imePresenter.isVisible && dismissReasons.isEmpty, "Escape must not dismiss panel during active IME composition")

			imeTextView.unmarkText()
			precondition(!IMECompositionGuard.hasActiveMarkedText(in: imePanel))
			imePanel.keyDown(with: escEvent)
			precondition(!imePresenter.isVisible && dismissReasons == [.escapeKey], "Escape must dismiss panel once IME composition ends")
		}
	}

	static func testExtensionPopupFloatingLevelAndAutoHideLockRefCounting() {
		let parentWindow = HeadlessTestWindow(
			contentRect: NSRect(x: 100, y: 100, width: 1000, height: 700),
			styleMask: [.titled, .closable, .resizable],
			backing: .buffered,
			defer: false
		)

		// Extension Popup must use .floating level (never .popUpMenu) so native Chromium select menus render above.
		let sdkHost = TestSDKHost()
		sdkHost.withAPI { api in
			let bridge = SDKBridge(api: api)
			let popupController = ExtensionPopupPanelController(sdkBridge: bridge, showWindow: false)
			defer { popupController.resetForTesting() }

			let event = SDKExtensionPopupEvent(
				popupHandle: 9101,
				profileHandle: 101,
				tabHandle: 201,
				extensionID: "ext-phase1-level",
				url: "chrome-extension://ext-phase1-level/popup.html",
				width: 320,
				height: 240
			)
			popupController.present(
				event: event,
				anchorScreenRect: NSRect(x: 240, y: 660, width: 28, height: 28),
				parentWindow: parentWindow,
				isDarkAppearance: false
			)
			guard let popupPanel = popupController.panel else {
				fatalError("ExtensionPopupPanelController must create its panel on present")
			}
			precondition(popupController.isPresented)
			precondition(
				popupPanel.level == .floating,
				"Extension Popup panel must use .floating level (got \(popupPanel.level.rawValue))"
			)
			precondition(
				popupPanel.level.rawValue < NSWindow.Level.popUpMenu.rawValue,
				"Extension Popup level must stay strictly below .popUpMenu for Chromium native <select> popups"
			)
			precondition(!popupPanel.hasShadow)

			// DevTools inspector pin prevents outside-click dismissal until inspector closes.
			popupController.markInspectedByDevTools(inspectorTabHandle: 777)
			precondition(!popupController.shouldDismissOnOutsideClick(clickedWindow: parentWindow))
			popupController.inspectorDidClose(inspectorTabHandle: 777)
			precondition(popupController.shouldDismissOnOutsideClick(clickedWindow: parentWindow))

			popupController.resetForTesting()
			precondition(!popupController.isPresented)
			precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 0)
		}

		// Ref-counted floating-sidebar auto-hide locks across two concurrent panels on the same parent window.
		var lockEvents: [Bool] = []
		let observer = NotificationCenter.default.addObserver(
			forName: AnchoredPanelPresenter.floatingSidebarAutoHideLockDidChangeNotification,
			object: parentWindow,
			queue: .main
		) { notification in
			if let locked = notification.userInfo?["locked"] as? Bool {
				lockEvents.append(locked)
			}
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		var lockConfig = AnchoredPanelConfiguration()
		lockConfig.locksFloatingSidebarAutoHide = true
		let panelA = AnchoredPanelPresenter(configuration: lockConfig)
		let panelB = AnchoredPanelPresenter(configuration: lockConfig)
		defer {
			panelA.resetForTesting()
			panelB.resetForTesting()
		}

		precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 0)

		panelA.present(
			cardContentView: NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80)),
			cardFrameInScreen: NSRect(x: 150, y: 200, width: 120, height: 80),
			parentWindow: parentWindow,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)
		precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 1)
		precondition(lockEvents == [true])

		panelB.present(
			cardContentView: NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80)),
			cardFrameInScreen: NSRect(x: 300, y: 200, width: 120, height: 80),
			parentWindow: parentWindow,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)
		precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 2)
		precondition(lockEvents == [true], "1 -> 2 lock count must not refire notification")

		panelA.hide()
		precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 1)
		precondition(lockEvents == [true], "2 -> 1 lock count must keep sidebar locked")

		panelB.hide()
		precondition(AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: parentWindow) == 0)
		precondition(lockEvents == [true, false], "1 -> 0 lock count must emit unlock notification")
	}

	static func testArcWindowOwnedPanelVibrancyPinning() {
		let window = ArcWindow()
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		precondition(!window.hasKeyOwnedPanel)
		precondition(container.background.state == .followsWindowActiveState)

		var config = AnchoredPanelConfiguration()
		config.keyWithoutMain = true
		let presenter = AnchoredPanelPresenter(configuration: config)
		defer {
			presenter.resetForTesting()
			precondition(!window.hasKeyOwnedPanel)
			precondition(container.background.state == .followsWindowActiveState)
		}

		presenter.present(
			cardContentView: NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 140)),
			cardFrameInScreen: NSRect(x: 200, y: 200, width: 200, height: 140),
			parentWindow: window,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)
		guard let panel = presenter.panel else {
			fatalError("owned panel must be instantiated")
		}

		panel.becomeKey()
		precondition(AnchoredPanelPresenter.hasKeyOwnedPanel(for: window))
		precondition(window.hasKeyOwnedPanel)
		precondition(
			container.background.state == .active,
			"ArcWindow must pin behind-window vibrancy .active while an owned keyWithoutMain panel is key"
		)

		panel.resignKey()
		precondition(!AnchoredPanelPresenter.hasKeyOwnedPanel(for: window))
		precondition(
			container.background.state == .followsWindowActiveState,
			"ArcWindow must restore .followsWindowActiveState once owned panel resigns key"
		)
	}

	// MARK: - WindowOverlayController Focus Locks & Auto-Hide Integration

	static func testWindowOverlayControllerFocusLocksAndSidebarAutoHideIntegration() {
		let window = ArcWindow()
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let overlay = container.overlayController
		var webHasFocus = true
		var lockTransitions: [Bool] = []
		var restoreCount = 0

		overlay.onCaptureWebFocusState = { webHasFocus }
		overlay.onFocusLockChanged = { locked in lockTransitions.append(locked) }
		overlay.onRestoreWebFocus = { restoreCount += 1 }

		// 0 -> 1 capture
		overlay.acquireFocusLock(.commandBar)
		precondition(overlay.hasActiveFocusLock)
		precondition(overlay.previouslyFocusedWebContentWasWeb)
		precondition(lockTransitions == [true])

		// Duplicate acquire is strictly idempotent
		overlay.acquireFocusLock(.commandBar)
		precondition(overlay.focusLockOwners.count == 1)
		precondition(lockTransitions == [true])

		// 1 -> 2 must NOT overwrite captured web focus state even though web no longer has focus
		webHasFocus = false
		let modalID = UUID()
		overlay.acquireFocusLock(.modal(modalID))
		precondition(overlay.focusLockOwners.count == 2)
		precondition(overlay.previouslyFocusedWebContentWasWeb, "1 -> 2 transition must not overwrite captured web focus")
		precondition(lockTransitions == [true])

		// 2 -> 1 must NOT restore web focus yet
		overlay.releaseFocusLock(.commandBar)
		precondition(overlay.hasActiveFocusLock)
		precondition(restoreCount == 0)
		precondition(lockTransitions == [true])

		// 1 -> 0 restores web focus when no other editable AppKit field is focused
		overlay.releaseFocusLock(.modal(modalID))
		precondition(!overlay.hasActiveFocusLock)
		precondition(restoreCount == 1, "1 -> 0 release must restore captured web focus")
		precondition(lockTransitions == [true, false])

		// 1 -> 0 skips web focus restoration if another visible editable AppKit field is focused
		let externalField = NSTextField(frame: NSRect(x: 20, y: 20, width: 200, height: 24))
		externalField.isEditable = true
		container.addSubview(externalField)
		defer { externalField.removeFromSuperview() }

		webHasFocus = true
		overlay.acquireFocusLock(.commandBar)
		precondition(overlay.previouslyFocusedWebContentWasWeb)
		_ = window.makeFirstResponder(externalField)
		precondition(
			overlay.isAnotherEditableAppKitFieldFocused(in: window, excluding: .commandBar),
			"external visible editable field must be detected"
		)
		overlay.releaseFocusLock(.commandBar)
		precondition(!overlay.hasActiveFocusLock)
		precondition(
			restoreCount == 1,
			"1 -> 0 release must skip web focus restore when another editable AppKit field is focused"
		)

		// WindowEditableTextFocusCoordinator delegates to WindowOverlayController.shouldExemptEditableTextResign
		if let outsideExternalClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: 600, y: 400),
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 10,
			clickCount: 1,
			pressure: 1.0
		) {
			let resigned = WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(
				for: outsideExternalClick,
				in: window
			)
			precondition(resigned, "clicking outside a non-exempt editable text field must resign focus")
		}

		let cmdBarField = NSTextField(frame: NSRect(x: 10, y: 10, width: 180, height: 24))
		cmdBarField.isEditable = true
		container.commandBar.isHidden = false
		container.commandBar.addSubview(cmdBarField)
		defer {
			cmdBarField.removeFromSuperview()
			container.commandBar.isHidden = true
		}
		precondition(
			overlay.shouldExemptEditableTextResign(
				owningControl: cmdBarField,
				windowPoint: NSPoint(x: 500, y: 500),
				stage: container.stage
			),
			"visible commandBar descendant must be exempt from editable-text focus resign"
		)
		_ = window.makeFirstResponder(cmdBarField)
		if let clickInsideWindow = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: 500, y: 500),
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 11,
			clickCount: 1,
			pressure: 1.0
		) {
			let resigned = WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(
				for: clickInsideWindow,
				in: window
			)
			precondition(!resigned, "WindowEditableTextFocusCoordinator must honor WindowOverlayController exemption")
		}
		_ = window.makeFirstResponder(nil)

		// SidebarAutoHideLockOwner integration on unpinned floating sidebar + AnchoredPanelPresenter notification bridge.
		var floating = SidebarPresentation()
		floating.pinned = false
		floating.hasActiveTab = true
		floating.setHovered(true)
		container.apply(floating, animated: false)
		precondition(!overlay.isSidebarAutoHideLocked)
		precondition(!container.presentation.interacting)

		let lockID = overlay.acquireAnchoredPanelAutoHideLock()
		precondition(overlay.isSidebarAutoHideLocked && overlay.hasExternalSidebarAutoHideLock)
		precondition(container.presentation.interacting, "external auto-hide lock must keep floating sidebar interacting")

		overlay.acquireSidebarAutoHideLock(.spaceSwipe)
		overlay.releaseAnchoredPanelAutoHideLock(id: lockID)
		precondition(overlay.isSidebarAutoHideLocked && container.presentation.interacting, "remaining owner must keep lock active")

		overlay.releaseSidebarAutoHideLock(.spaceSwipe)
		precondition(!overlay.isSidebarAutoHideLocked && !overlay.hasExternalSidebarAutoHideLock)
		precondition(!container.presentation.interacting)

		// Cross-track AnchoredPanelPresenter -> WindowOverlayController auto-hide lock integration.
		var panelConfig = AnchoredPanelConfiguration()
		panelConfig.locksFloatingSidebarAutoHide = true
		let autoHidePanel = AnchoredPanelPresenter(configuration: panelConfig)
		defer { autoHidePanel.resetForTesting() }

		autoHidePanel.present(
			cardContentView: NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80)),
			cardFrameInScreen: NSRect(x: 200, y: 200, width: 120, height: 80),
			parentWindow: window,
			isDark: false,
			showWindow: false,
			installEventMonitors: false
		)
		precondition(
			overlay.isSidebarAutoHideLocked && container.presentation.interacting,
			"AnchoredPanelPresenter with locksFloatingSidebarAutoHide must lock WindowOverlayController"
		)

		autoHidePanel.hide()
		precondition(
			!overlay.isSidebarAutoHideLocked && !container.presentation.interacting,
			"hiding AnchoredPanelPresenter must release WindowOverlayController auto-hide lock"
		)

		// Dark sidebar NSScrollView overlay scroller enforcement (thin dark-mode overlay scroller, never thick legacy bar).
		let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 500))
		scrollView.hasVerticalScroller = true
		scrollView.hasHorizontalScroller = true
		scrollView.scrollerStyle = .legacy
		scrollView.autohidesScrollers = false
		ArcOverlayScrollerEnforcerView.applyOverlayStyle(
			to: scrollView,
			isDark: true,
			subtleSidebarScroller: true
		)
		precondition(scrollView.scrollerStyle == .overlay, "Sidebar scrollView must enforce .overlay scroller style")
		precondition(scrollView.autohidesScrollers, "Sidebar scrollView must autohide scrollers")
		precondition(!scrollView.hasHorizontalScroller, "Sidebar scrollView must disable horizontal scroller")
		precondition(scrollView.scrollerKnobStyle == .light, "Dark sidebar scrollView must use .light overlay knob style")
		precondition(scrollView.appearance?.name == .darkAqua, "Dark sidebar scrollView must use .darkAqua appearance")
		if let vScroller = scrollView.verticalScroller {
			precondition(vScroller.scrollerStyle == .overlay)
			precondition(vScroller.controlSize == .small, "Sidebar vertical scroller must stay thin (.small)")
		}
	}

	// MARK: - Single-Pass Icon Transparency Layer & Modal Lifecycle

	private static func maxRenderedAlpha(
		pixelSize: Int = 28,
		callerAlpha: CGFloat,
		draw: (CGContext, CGRect, CGColor) -> Void
	) -> (maxAlpha: UInt8, visiblePixels: Int) {
		var pixels = [UInt8](repeating: 0, count: pixelSize * pixelSize * 4)
		let colorSpace = CGColorSpaceCreateDeviceRGB()
		let ctx = CGContext(
			data: &pixels,
			width: pixelSize,
			height: pixelSize,
			bitsPerComponent: 8,
			bytesPerRow: pixelSize * 4,
			space: colorSpace,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)!
		let fill = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: callerAlpha).cgColor
		draw(ctx, CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize), fill)

		var highest: UInt8 = 0
		var visible = 0
		for i in stride(from: 3, to: pixels.count, by: 4) {
			let a = pixels[i]
			if a > highest { highest = a }
			if a > 10 { visible += 1 }
		}
		return (highest, visible)
	}

	static func testCustomSpaceIconsAndLibraryAvoidAlphaDoubleBlending() {
		// Semi-transparent inactive icons must composite in a single transparency layer so overlapping
		// subpaths never darken past the requested caller alpha.
		let callerAlpha: CGFloat = 0.28
		let maxAllowed = UInt8((callerAlpha * 255.0).rounded()) + 3

		for icon in ArcCustomSpaceIcon.allCases {
			let result = maxRenderedAlpha(callerAlpha: callerAlpha) { ctx, rect, fill in
				icon.draw(in: ctx, rect: rect, fillColor: fill)
			}
			precondition(result.visiblePixels > 0, "\(icon.rawValue) must render visible pixels")
			precondition(
				result.maxAlpha <= maxAllowed,
				"\(icon.rawValue) must not double-blend semi-transparent subpaths (maxAlpha=\(result.maxAlpha), allowed<=\(maxAllowed))"
			)
		}

		// Verify all 56 official Ionicons Space icons render visible pixels with zero alpha double-blending.
		precondition(
			IoniconsSpaceGlyphs.allCanonicalTokens == WorkspaceIconCodec.canonicalCatalogTokens,
			"IoniconsSpaceGlyphs must cover all 56 canonical Space icons"
		)
		for entry in ArcSpaceIconCatalog.all {
			precondition(
				ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: entry.icon),
				"\(entry.token) must have a dedicated Ionicons vector glyph"
			)
			let result = maxRenderedAlpha(pixelSize: 32, callerAlpha: callerAlpha) { ctx, rect, fill in
				ArcSpaceIconGlyphRenderer.draw(icon: entry.icon, in: ctx, rect: rect, fillColor: fill)
			}
			precondition(result.visiblePixels > 0, "Ionicon \(entry.token) must render visible pixels")
			precondition(
				result.maxAlpha <= maxAllowed,
				"Ionicon \(entry.token) must not double-blend semi-transparent subpaths (maxAlpha=\(result.maxAlpha), allowed<=\(maxAllowed))"
			)
		}

		let library = maxRenderedAlpha(pixelSize: 33, callerAlpha: callerAlpha) { ctx, rect, fill in
			ArcLibraryIconView.draw(in: ctx, rect: rect, fillColor: fill)
		}
		precondition(library.visiblePixels > 0, "ArcLibraryIconView must render visible pixels")
		precondition(
			library.maxAlpha <= maxAllowed,
			"ArcLibraryIconView must not double-blend semi-transparent subpaths (maxAlpha=\(library.maxAlpha), allowed<=\(maxAllowed))"
		)
	}

	static func testArcModalExitInterruptionRePresentAndKeyboardActions() {
		defer {
			ArcMotion.reduceMotionOverride = nil
			ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = false
		}
		ArcMotion.reduceMotionOverride = false

		let window = AnimatedTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 1200, height: 800),
			styleMask: [.titled, .closable, .resizable],
			backing: .buffered,
			defer: false
		)
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		let completePresentation: (ArcModalOverlayHostView) -> Void = { overlay in
			overlay.flushPendingPresentationForTesting()
			precondition(
				overlay.transitionState.phase == .presented && overlay.transitionState.isPresented,
				"modal must reach presented phase"
			)
		}

		// 1. Default headless .prohibited mode tears down dismissing modals synchronously without timer wait.
		ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = false
		let spaceID1 = UUID()
		let headlessModalOpt = ArcModalPresenter.present(
			in: window,
			id: .deleteSpace(spaceID1),
			accessibilityIdentifier: "headlessInstantTeardownModal",
			onConfirm: {},
			onCancel: {}
		) { _ in
			EmptyView()
		}
		guard let headlessModal = headlessModalOpt else {
			preconditionFailure("expected modal overlay")
		}
		completePresentation(headlessModal)
		ArcModalPresenter.dismiss(in: window, animated: true)
		precondition(
			headlessModal.isDismissing && headlessModal.superview == nil && !ArcModalPresenter.isPresented(in: window),
			"headless .prohibited dismissal must detach immediately without waiting on animation timers"
		)

		// 2. Re-presenting during an in-flight exit animation cancels the old exit cleanly,
		//    leaves zero orphaned overlays, does not fire stale cancel, and never clobbers the new modal.
		ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = true
		var firstCancelCount = 0
		var capturedFirstDismiss: (() -> Void)?
		let firstModalOpt = ArcModalPresenter.present(
			in: window,
			id: .deleteSpace(spaceID1),
			accessibilityIdentifier: "firstModalOverlay",
			onConfirm: {},
			onCancel: { firstCancelCount += 1 }
		) { dismissOverlay in
			capturedFirstDismiss = dismissOverlay
			return EmptyView()
		}
		guard let firstModal = firstModalOpt else {
			preconditionFailure("expected first modal overlay")
		}
		completePresentation(firstModal)
		precondition(ArcModalPresenter.cancelActiveModal(in: window))
		precondition(firstCancelCount == 1, "initial cancel must fire onCancel once")
		precondition(
			firstModal.isDismissing && firstModal.transitionState.phase == .dismissing && firstModal.superview === container,
			"dismissing modal with exit animation enabled must remain attached while animating out"
		)
		precondition(firstModal.hasPendingTimersForTesting, "in-flight exit animation must hold a pending dismiss timer")

		let spaceID2 = UUID()
		var secondCancelCount = 0
		var secondConfirmCount = 0
		let secondModalOpt = ArcModalPresenter.present(
			in: window,
			id: .deleteSpace(spaceID2),
			accessibilityIdentifier: "secondModalOverlay",
			onConfirm: { secondConfirmCount += 1 },
			onCancel: { secondCancelCount += 1 }
		) { _ in
			EmptyView()
		}
		guard let secondModal = secondModalOpt else {
			preconditionFailure("expected second modal overlay")
		}
		precondition(firstModal.superview == nil && !firstModal.hasPendingTimersForTesting,
		             "re-presenting during exit animation must cancel and remove the exiting overlay and its timers immediately")
		precondition(firstCancelCount == 1,
		             "re-presenting during exit animation must not fire stale cancel callback again")
		let overlayCount = container.subviews.compactMap { $0 as? ArcModalOverlayHostView }.count
		precondition(overlayCount == 1, "window must contain exactly one modal overlay with zero orphans")
		precondition(ArcModalPresenter.activeModalID(in: window) == .deleteSpace(spaceID2))

		// Invoking stale dismiss closure from the replaced modal must not clobber the new modal.
		capturedFirstDismiss?()
		precondition(ArcModalPresenter.activeModalID(in: window) == .deleteSpace(spaceID2) && !secondModal.isDismissing,
		             "stale dismissOverlay closure must not dismiss a newer modal")

		completePresentation(secondModal)
		precondition(
			secondModal.superview === container &&
			secondModal.transitionState.phase == .presented &&
			ArcModalPresenter.activeModalID(in: window) == .deleteSpace(spaceID2),
			"new modal must remain presented cleanly after replacing an exiting modal"
		)

		// 3. Displacing an active modal fires its cancel once and leaves the replacement active.
		var thirdConfirmAllowed = false
		var thirdConfirmCount = 0
		var thirdCancelCount = 0
		let folderID = UUID()
		let thirdModalOpt = ArcModalPresenter.present(
			in: window,
			id: .deleteFolder(folderID),
			accessibilityIdentifier: "thirdModalOverlay",
			onConfirm: { thirdConfirmCount += 1 },
			canConfirm: { thirdConfirmAllowed },
			onCancel: { thirdCancelCount += 1 }
		) { _ in
			EmptyView()
		}
		guard let thirdModal = thirdModalOpt else {
			preconditionFailure("expected third modal overlay")
		}
		precondition(secondCancelCount == 1 && secondConfirmCount == 0,
		             "displacing an active modal must invoke its cancel callback once")
		precondition(secondModal.superview == nil && ArcModalPresenter.activeModalID(in: window) == .deleteFolder(folderID))
		completePresentation(thirdModal)

		// 4. Return respects canConfirm; Escape cancels cleanly.
		ArcModalOverlayHostView.allowHeadlessDismissTimerForTesting = false
		let returnEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			characters: "\r",
			charactersIgnoringModifiers: "\r",
			isARepeat: false,
			keyCode: 36
		)!
		let escapeEvent = NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			characters: "\u{1B}",
			charactersIgnoringModifiers: "\u{1B}",
			isARepeat: false,
			keyCode: 53
		)!

		precondition(thirdModal.performKeyEquivalent(with: returnEvent))
		precondition(thirdConfirmCount == 0 && ArcModalPresenter.activeModalID(in: window) == .deleteFolder(folderID),
		             "Return must not confirm or dismiss while canConfirm returns false")

		thirdConfirmAllowed = true
		precondition(thirdModal.performKeyEquivalent(with: returnEvent))
		precondition(thirdConfirmCount == 1 && thirdCancelCount == 0 && !ArcModalPresenter.isPresented(in: window),
		             "Return must confirm once and dismiss when canConfirm returns true")

		var fourthCancelCount = 0
		let fourthModalOpt = ArcModalPresenter.present(
			in: window,
			id: .quitConfirmation,
			accessibilityIdentifier: "fourthModalOverlay",
			onConfirm: {},
			onCancel: { fourthCancelCount += 1 }
		) { _ in
			EmptyView()
		}
		guard let fourthModal = fourthModalOpt else {
			preconditionFailure("expected fourth modal overlay")
		}
		completePresentation(fourthModal)
		precondition(fourthModal.performKeyEquivalent(with: escapeEvent))
		precondition(fourthCancelCount == 1 && !ArcModalPresenter.isPresented(in: window),
		             "Escape must cancel once and dismiss active modal")
		_ = fourthModal.performKeyEquivalent(with: escapeEvent)
		precondition(fourthCancelCount == 1, "repeated Escape on dismissed modal must not re-fire onCancel")
	}
}
