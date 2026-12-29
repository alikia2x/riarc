import AppKit
import Foundation
import SwiftUI

enum ArcPolishTests {
	static func runAll() {
		testTodayTabDoubleClickRenameContractAndPersistence()
		testDarkCopyURLToastShareActionHitTestingAndAutoDismissPause()
		testArcPillTooltipFormattingKeycapsLayoutAndDismissal()
		testArcPillTooltipPanelSizingNonClippingAndReuse()
		testArcPillTooltipDarkLightAndSpaceTintAdaptation()
		testArcPillTooltipAnchorPlacementAboveBelowAndEdgeFlipping()
		testFloatingSurfaceShadowNonClippingAndAlignment()
		testActiveFavoriteFaviconColorExtractionCachingAndFallbacks()
		testFavoriteIconSizingRetinaDecodingAndMonochromeAdaptation()
		testCursorAnchoredTabTooltipsInlineRenameSelectionAndClickOutsideUnfocus()
	}

	static func testTodayTabDoubleClickRenameContractAndPersistence() {
		precondition(
			SidebarTabRowView.shouldBeginInlineRename(for: .today, clickCount: 2, isRenaming: false),
			"double-clicking a Today tab must initiate inline rename"
		)
		precondition(
			SidebarTabRowView.shouldBeginInlineRename(for: .pinned, clickCount: 2, isRenaming: false),
			"double-clicking a Pinned tab must initiate inline rename"
		)
		precondition(
			!SidebarTabRowView.shouldBeginInlineRename(for: .today, clickCount: 1, isRenaming: false),
			"single-clicking a Today tab must not initiate inline rename"
		)
		precondition(
			!SidebarTabRowView.shouldBeginInlineRename(for: .today, clickCount: 2, isRenaming: true),
			"double-clicking while already renaming must not restart rename"
		)
		precondition(
			!SidebarTabRowView.shouldBeginInlineRename(for: .favorite, clickCount: 2, isRenaming: false),
			"Favorites must not initiate inline tab row rename"
		)

		// End-to-end Today tab rename persists custom title and supports undo/redo.
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", theme: .default, sortOrder: 0)
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.setActiveSpace(id: space.id)

		let todayTab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Extensions",
			currentURL: "https://example.com/extensions",
			sortOrder: 0
		)
		try! store.insertItem(todayTab)
		try! store.setActiveItem(spaceID: space.id, itemID: todayTab.id)

		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		let coordinator = withUnsafePointer(to: &api) { ptr in
			BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
		}

		coordinator.sidebarRenameItem(todayTab.id, customTitle: "My Addons")
		precondition(
			coordinator.state.item(for: todayTab.id)?.displayTitle == "My Addons",
			"renaming a Today tab must update its displayed title"
		)
		let reloaded = try! store.fetchItem(id: todayTab.id)
		precondition(reloaded?.customTitle == "My Addons", "Today tab custom title must persist in SQLite")

		precondition(coordinator.undoWorkspaceAction(), "Today tab rename must be undoable")
		precondition(coordinator.state.item(for: todayTab.id)?.displayTitle == "Extensions")

		precondition(coordinator.redoWorkspaceAction(), "Today tab rename must be redoable")
		precondition(coordinator.state.item(for: todayTab.id)?.displayTitle == "My Addons")
	}

	static func testDarkCopyURLToastShareActionHitTestingAndAutoDismissPause() {
		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		layout.layoutSubtreeIfNeeded()

		let shareURL = URL(string: "https://example.com/docs")!
		layout.showToast("Copied Current URL", duration: 2.5, shareURL: shareURL)
		precondition(layout.isToastVisible)
		precondition(layout.activeToastMessage == "Copied Current URL")
		precondition(layout.activeToastShareURL == shareURL)
		precondition(!layout.toastShareButton.isHidden, "Copy URL toast must show its inline Share button")
		precondition(layout.isToastAutoDismissTimerActive, "toast must schedule auto-dismiss when duration > 0")

		// Pass-through outside the Share button (over the toast text).
		let labelPointInLayout = NSPoint(
			x: layout.toastContainer.frame.minX + 24,
			y: layout.toastContainer.frame.midY
		)
		precondition(
			layout.toastContainer.hitTest(labelPointInLayout) == nil,
			"clicking the Copy URL toast text outside the Share button must pass through"
		)
		precondition(
			layout.hitTest(labelPointInLayout) !== layout.toastContainer,
			"container hitTest over toast text must not capture events"
		)

		// Interactive hit-testing directly over the inline Share button.
		let shareCenterInContainer = NSPoint(
			x: layout.toastShareButton.frame.midX,
			y: layout.toastShareButton.frame.midY
		)
		let sharePointInLayout = layout.toastContainer.convert(shareCenterInContainer, to: layout)
		precondition(
			layout.toastContainer.hitTest(sharePointInLayout) === layout.toastShareButton,
			"clicking the inline Share button must hit toastShareButton"
		)
		precondition(
			layout.hitTest(sharePointInLayout) === layout.toastShareButton,
			"container hitTest over Share button must route directly to toastShareButton"
		)

		// Clicking Share pauses auto-dismiss while sharing; canceling resumes auto-dismiss; selecting dismisses.
		var presentedURLs: [URL] = []
		layout.onPresentToastSharePicker = { url, anchor in
			precondition(anchor === layout.toastShareButton)
			presentedURLs.append(url)
			return true
		}
		layout.handleToastShareButtonClicked()
		precondition(presentedURLs == [shareURL], "Share button must pass the copied URL to the share picker")
		precondition(layout.isSharingToastURL, "Share interaction must mark isSharingToastURL true")
		precondition(!layout.isToastAutoDismissTimerActive, "auto-dismiss timer must pause while sharing")

		layout.finishToastSharePresentation(didChooseService: false)
		precondition(layout.isToastVisible, "canceling the share picker must keep the toast visible")
		precondition(!layout.isSharingToastURL)
		precondition(layout.isToastAutoDismissTimerActive, "canceling the share picker must resume auto-dismiss")

		layout.handleToastShareButtonClicked()
		precondition(!layout.isToastAutoDismissTimerActive)
		layout.finishToastSharePresentation(didChooseService: true)
		precondition(!layout.isToastVisible, "completing a share service must dismiss the toast")

		// Non-share toast hides the Share button and passes through everywhere.
		layout.showToast("Cleared Site Cache", duration: 0)
		precondition(layout.isToastVisible && layout.toastShareButton.isHidden)
		let rightPoint = NSPoint(x: layout.toastContainer.frame.maxX - 10, y: layout.toastContainer.frame.midY)
		precondition(layout.toastContainer.hitTest(rightPoint) == nil,
		             "non-share toast must pass through across its entire frame")
		layout.dismissToast()

		// Coordinator copyCleanURLForActiveTab populates cleaned shareURL on the toast.
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", theme: .default, sortOrder: 0)
		try! store.createProfile(profile)
		try! store.createSpace(space)
		try! store.setActiveSpace(id: space.id)
		let tab = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Article",
			currentURL: "https://example.com/post?utm_source=test&id=7",
			sortOrder: 0
		)
		try! store.insertItem(tab)
		try! store.setActiveItem(spaceID: space.id, itemID: tab.id)

		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		let coordinator = withUnsafePointer(to: &api) { ptr in
			BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, clipboard: clipboard)
		}
		coordinator.copyCleanURLForActiveTab()
		precondition(
			clipboard.string == "https://example.com/post?id=7",
			"copyCleanURLForActiveTab must write the cleaned URL to the injected pasteboard"
		)
		precondition(coordinator.layout.isToastVisible)
		precondition(coordinator.layout.activeToastMessage == "Copied a clean link without trackers")
		precondition(
			coordinator.layout.activeToastShareURL == URL(string: "https://example.com/post?id=7"),
			"Copy Current URL toast must carry the cleaned shareable URL"
		)
		coordinator.layout.dismissToast()
	}

	static func testArcPillTooltipFormattingKeycapsLayoutAndDismissal() {
		let suiteName = "com.riarc.tests.tooltip.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		// 1. Default dynamic keycaps for Archive this tab (⌘W) and Reload this page (⌘R).
		let archiveDefault = ArcTooltipContent.action("Archive this tab", commandID: "closeTab", preferences: prefs)
		precondition(archiveDefault.title == "Archive this tab")
		precondition(archiveDefault.subtitle == nil)
		precondition(archiveDefault.shortcutKeycaps == ["\u{2318}", "W"],
		             "default closeTab tooltip must render ⌘ W keycaps, got \(archiveDefault.shortcutKeycaps)")

		let reloadDefault = ArcTooltipContent.action("Reload this page", commandID: "reload", preferences: prefs)
		precondition(reloadDefault.shortcutKeycaps == ["\u{2318}", "R"],
		             "default reload tooltip must render ⌘ R keycaps, got \(reloadDefault.shortcutKeycaps)")

		// Custom shortcut binding updates tooltip keycaps dynamically.
		prefs.setCustomShortcut(ShortcutBinding(keyEquivalent: "k", modifiers: [.command, .shift]), for: "closeTab")
		let archiveCustom = ArcTooltipContent.action("Archive this tab", commandID: "closeTab", preferences: prefs)
		precondition(archiveCustom.shortcutKeycaps == ["\u{21E7}", "\u{2318}", "K"],
		             "customized closeTab shortcut must reflect dynamically in tooltip keycaps")

		// Unassigned shortcut omits keycaps cleanly.
		prefs.setCustomShortcut(.unassigned, for: "reload")
		let reloadUnassigned = ArcTooltipContent.action("Reload this page", commandID: "reload", preferences: prefs)
		precondition(reloadUnassigned.shortcutKeycaps.isEmpty,
		             "unassigned shortcut must emit empty keycap tokens")

		// Fallback command shortcut (Stop loading ⌘.).
		let stopTooltip = ArcTooltipContent.action("Stop loading", fallbackCommand: .stop(), preferences: prefs)
		precondition(stopTooltip.shortcutKeycaps == ["\u{2318}", "."])

		// 2. Two-line tab row tooltip formatting.
		let tabTooltip = ArcTooltipContent.tabRow(title: "Extensions")
		precondition(tabTooltip.title == "Extensions" && tabTooltip.subtitle == "Double-click to rename" && tabTooltip.shortcutKeycaps.isEmpty)
		let emptyTitleTooltip = ArcTooltipContent.tabRow(title: "   ")
		precondition(emptyTitleTooltip.title == "New Tab" && emptyTitleTooltip.subtitle == "Double-click to rename")

		// 3. Layout placement and screen clamping.
		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let panelSize = NSSize(
			width: 172 + ArcTooltipLayout.shadowPadding * 2,
			height: 36 + ArcTooltipLayout.shadowPadding * 2
		)
		let normalOrigin = ArcTooltipLayout.panelOrigin(
			cursorInScreen: NSPoint(x: 300, y: 500),
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		let normalContentX = normalOrigin.x + ArcTooltipLayout.shadowPadding
		let normalContentMaxY = normalOrigin.y + panelSize.height - ArcTooltipLayout.shadowPadding
		precondition(abs(normalContentX - (300 + ArcTooltipLayout.cursorOffsetX)) <= 1.0 && normalContentMaxY <= 500 - ArcTooltipLayout.cursorOffsetY)

		let clampedRightOrigin = ArcTooltipLayout.panelOrigin(
			cursorInScreen: NSPoint(x: 1420, y: 20),
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		let contentMaxX = clampedRightOrigin.x + panelSize.width - ArcTooltipLayout.shadowPadding
		let contentMinY = clampedRightOrigin.y + ArcTooltipLayout.shadowPadding
		precondition(contentMaxX <= screen.maxX - 8, "tooltip must clamp inside right screen edge")
		precondition(contentMinY >= screen.minY + 8, "tooltip must clamp above bottom screen edge")

		// 4. Hosted NSWindow lifecycle: non-activating panel, owner isolation, and resign-key dismissal.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let anchor = NSView(frame: NSRect(x: 20, y: 200, width: 180, height: 32))
		window.contentView = anchor
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let controller = ArcTooltipController()
		let ownerA = UUID()
		let ownerB = UUID()
		controller.scheduleShow(
			ownerID: ownerA,
			content: archiveDefault,
			anchorView: anchor,
			cursorInScreen: NSPoint(x: -3800, y: -3700),
			delay: 0
		)
		precondition(controller.isVisible && controller.activeContent == archiveDefault)
		guard let panel = controller.activePanel else {
			preconditionFailure("visible tooltip must expose an active ArcPillTooltipPanel")
		}
		precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents,
		             "Arc pill tooltip panel must be non-activating and ignore mouse events")

		// Unrelated owner cancel must not dismiss ownerA's tooltip.
		controller.cancelOrHide(ownerID: ownerB)
		precondition(controller.isVisible, "unrelated owner cancel must not hide another owner's tooltip")

		// Window resign-key notification must automatically dismiss the tooltip.
		NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(!controller.isVisible && controller.activeContent == nil,
		             "window resign-key notification must automatically dismiss the tooltip")

		// App resign-active notification must also dismiss the tooltip.
		controller.scheduleShow(
			ownerID: ownerA,
			content: tabTooltip,
			anchorView: anchor,
			cursorInScreen: NSPoint(x: -3800, y: -3700),
			delay: 0
		)
		precondition(controller.isVisible)
		NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(!controller.isVisible, "application resign-active must dismiss the tooltip")

		// Starting a native drag in SidebarContainerView must dismiss any active shared tooltip.
		let sidebar = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 640))
		window.contentView = sidebar
		let space = SpaceRecord(id: UUID(), profileID: UUID(), name: "Work", iconName: "sparkles", theme: .default, sortOrder: 0, activeItemID: nil)
		let tab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, section: .today)
		sidebar.update(
			SidebarSnapshot(
				activeItemID: tab.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeSpaceID: space.id,
				favorites: [],
				pinnedNodes: [],
				todayNodes: [tab],
				animated: false
			)
		)
		ArcTooltipController.shared.scheduleShow(
			ownerID: ownerA,
			content: tabTooltip,
			anchorView: sidebar,
			cursorInScreen: NSPoint(x: -3850, y: -3700),
			delay: 0
		)
		precondition(ArcTooltipController.shared.isVisible)
		_ = sidebar.beginProgrammaticNativeDrag(
			itemID: tab.id,
			sourceFrameInWindow: NSRect(x: 10, y: 300, width: 220, height: 36),
			grabPointInWindow: NSPoint(x: 100, y: 318)
		)
		precondition(!ArcTooltipController.shared.isVisible,
		             "initiating a sidebar drag must immediately dismiss any visible Arc pill tooltip")
		sidebar.completeNativeDragSession(committed: false, hideImmediately: true)
	}

	static func testArcPillTooltipPanelSizingNonClippingAndReuse() {
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let anchor = NSView(frame: NSRect(x: 20, y: 200, width: 28, height: 28))
		window.contentView = anchor
		window.orderBack(nil)
		defer { window.orderOut(nil) }

		let controller = ArcTooltipController()
		defer { controller.hideImmediately() }
		let owner = UUID()
		let cursor = NSPoint(x: -3800, y: -3700)

		func showAndMeasure(_ content: ArcTooltipContent) -> (panel: ArcPillTooltipPanel, size: NSSize) {
			controller.scheduleShow(
				ownerID: owner,
				content: content,
				anchorView: anchor,
				cursorInScreen: cursor,
				delay: 0
			)
			guard let panel = controller.activePanel else {
				preconditionFailure("tooltip '\(content.title)' must expose an active panel")
			}
			precondition(!panel.isOpaque && panel.backgroundColor == .clear && !panel.hasShadow,
			             "Arc pill tooltip panel must remain transparent and use SwiftUI shadow padding")
			precondition(panel.contentView?.frame.size == panel.frame.size,
			             "hosting content view size \(String(describing: panel.contentView?.frame.size)) must match panel frame size \(panel.frame.size)")
			return (panel, panel.frame.size)
		}

		// 1. Hide Sidebar with ⌘S keycaps must never collapse to the 40x32 floor.
		let hideSidebarPlain = ArcTooltipContent(title: "Hide Sidebar")
		let hideSidebarKeycaps = ArcTooltipContent(title: "Hide Sidebar", shortcutKeycaps: ["\u{2318}", "S"])
		let (_, plainSize) = showAndMeasure(hideSidebarPlain)
		let (hidePanel, hideSize) = showAndMeasure(hideSidebarKeycaps)
		precondition(plainSize.width > 110 && plainSize.height > 48,
		             "plain single-line tooltip must fit full text plus shadow padding, got \(plainSize)")
		precondition(hideSize.width > plainSize.width + 30 && hideSize.width >= 165 && hideSize.height >= 56,
		             "Hide Sidebar with ⌘S keycaps must fit full text and keycaps without clipping, got \(hideSize)")

		// Visible card top must sit strictly below the pointer so the pill never overlaps the hovered icon.
		let screen = window.screen?.visibleFrame
			?? NSScreen.main?.visibleFrame
			?? NSRect(x: 0, y: 0, width: 1440, height: 900)
		let normalOrigin = ArcTooltipLayout.panelOrigin(
			cursorInScreen: NSPoint(x: 200, y: 500),
			panelSize: hideSize,
			visibleScreenFrame: screen
		)
		let visibleTopY = normalOrigin.y + hideSize.height - ArcTooltipLayout.shadowPadding
		precondition(visibleTopY <= 500 - ArcTooltipLayout.cursorOffsetY,
		             "visible pill top (\(visibleTopY)) must sit strictly below cursor Y (500) by at least cursorOffsetY")
		precondition(hidePanel.level.rawValue >= NSWindow.Level.popUpMenu.rawValue,
		             "tooltip panel must float at or above popUpMenu level")

		// 2. Single-line tooltips across callers scale accurately with text and keycap count.
		let (_, shareSize) = showAndMeasure(ArcTooltipContent(title: "Share"))
		let (_, siteControlsSize) = showAndMeasure(ArcTooltipContent(title: "Not Secure — Site Controls"))
		let (_, archiveTwoKeysSize) = showAndMeasure(ArcTooltipContent(title: "Archive this tab", shortcutKeycaps: ["\u{2318}", "W"]))
		let (_, archiveThreeKeysSize) = showAndMeasure(ArcTooltipContent(title: "Archive this tab", shortcutKeycaps: ["\u{21E7}", "\u{2318}", "K"]))
		precondition(shareSize.width > 70 && shareSize.width < siteControlsSize.width - 80,
		             "longer single-line tooltip must expand cleanly beyond short tooltip (\(shareSize) vs \(siteControlsSize))")
		precondition(archiveThreeKeysSize.width > archiveTwoKeysSize.width + 18,
		             "adding a third shortcut keycap must expand panel width (\(archiveTwoKeysSize) -> \(archiveThreeKeysSize))")

		// 3. Two-line tooltips shrink-wrap short titles and wrap tall titles cleanly within maxTwoLinePanelWidth.
		let (_, shortTabSize) = showAndMeasure(ArcTooltipContent.tabRow(title: "Extensions"))
		let longTitle = "Very Long Web Page Title That Wraps Onto Two Lines Inside The Arc Pill Tooltip Without Vertical Clipping"
		let (_, longTabSize) = showAndMeasure(ArcTooltipContent.tabRow(title: longTitle))
		precondition(shortTabSize.height > hideSize.height + 8,
		             "two-line tab tooltip (\(shortTabSize)) must be taller than single-line tooltip (\(hideSize))")
		precondition(shortTabSize.width < ArcTooltipLayout.maxTwoLinePanelWidth - 40,
		             "short two-line tab tooltip must shrink-wrap instead of expanding to max width, got \(shortTabSize)")
		precondition(longTabSize.width <= ArcTooltipLayout.maxTwoLinePanelWidth && longTabSize.width >= ArcTooltipLayout.maxTwoLinePanelWidth - 20,
		             "long two-line tab tooltip must cap at maxTwoLinePanelWidth, got \(longTabSize)")
		precondition(longTabSize.height > shortTabSize.height + 10,
		             "wrapped 2-line title tooltip (\(longTabSize)) must grow taller than single-line title tooltip (\(shortTabSize))")

		// 4. Panel reuse must shrink and re-grow without retaining stale size from prior tooltips.
		let (_, shrunkShareSize) = showAndMeasure(ArcTooltipContent(title: "Share"))
		precondition(shrunkShareSize == shareSize,
		             "reusing panel after wide two-line tooltip must shrink back to exact short tooltip size (\(shrunkShareSize) vs \(shareSize))")
		let (_, regrownHideSize) = showAndMeasure(hideSidebarKeycaps)
		precondition(regrownHideSize == hideSize,
		             "reusing panel after shrinking must grow back to exact Hide Sidebar keycap size (\(regrownHideSize) vs \(hideSize))")
	}

	static func testArcPillTooltipDarkLightAndSpaceTintAdaptation() {
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let lightAppearance = NSAppearance(named: .aqua)!

		let indigoAuto = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "5259C0")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: nil
		)
		let darkPurpleLight = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "4E3A5A")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: "light"
		)
		let warmCreamDark = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "F2E9E3")],
			intensityFactor: 0.80,
			isVibrant: true,
			appearance: "dark"
		)

		// 1. Dark mode + vibrant indigo Space -> deep dark indigo-tinted pill + white text + light lavender keycaps.
		let darkIndigoStyle = BrowserAppearance.tooltipStyle(for: indigoAuto, effectiveAppearance: darkAppearance)
		precondition(darkIndigoStyle.isDark, "Auto indigo Space in macOS Dark must produce dark pill tooltip")
		let darkIndigoBg = darkIndigoStyle.background.usingColorSpace(.sRGB)!
		let darkIndigoTitle = darkIndigoStyle.titleText.usingColorSpace(.sRGB)!
		let darkIndigoKeycap = darkIndigoStyle.keycapTop.usingColorSpace(.sRGB)!
		precondition(darkIndigoBg.blueComponent > darkIndigoBg.redComponent + 0.08 && darkIndigoBg.brightnessComponent < 0.35,
		             "dark indigo tooltip must have deep indigo-tinted dark background")
		precondition(darkIndigoTitle.brightnessComponent > 0.90,
		             "dark tooltip must render high-contrast white title ink")
		precondition(darkIndigoKeycap.brightnessComponent > 0.85 && darkIndigoKeycap.blueComponent >= darkIndigoKeycap.redComponent,
		             "dark indigo tooltip keycaps must be bright lavender-tinted pills")

		// 2. Explicit Light mode on dark purple Space -> light lavender-tinted pill + dark text (Axis 1).
		let lightPurpleStyle = BrowserAppearance.tooltipStyle(for: darkPurpleLight, effectiveAppearance: darkAppearance)
		precondition(!lightPurpleStyle.isDark, "explicit Light mode must produce light pill tooltip even on dark purple Space")
		let lightPurpleBg = lightPurpleStyle.background.usingColorSpace(.sRGB)!
		let lightPurpleTitle = lightPurpleStyle.titleText.usingColorSpace(.sRGB)!
		precondition(lightPurpleBg.brightnessComponent > 0.88 && lightPurpleTitle.brightnessComponent < 0.20,
		             "light tooltip must have bright Space-tinted surface with dark title ink")

		// 3. Explicit Dark mode on warm cream Space -> dark warm-tinted pill + white text (Axis 1).
		let darkCreamStyle = BrowserAppearance.tooltipStyle(for: warmCreamDark, effectiveAppearance: lightAppearance)
		precondition(darkCreamStyle.isDark, "explicit Dark mode must produce dark pill tooltip even on warm cream Space")
		let darkCreamBg = darkCreamStyle.background.usingColorSpace(.sRGB)!
		precondition(darkCreamBg.brightnessComponent < 0.30 && darkCreamBg.redComponent >= darkCreamBg.blueComponent,
		             "dark warm cream tooltip must have deep dark warm-tinted surface")

		// 4. ArcTooltipController auto-resolves active SpaceTheme and appearance from ArcLayoutContainerView.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
		window.contentView = container
		container.appearance = darkAppearance
		container.applyTheme(indigoAuto, animated: false)
		let anchorView = NSView(frame: NSRect(x: 40, y: 400, width: 32, height: 24))
		container.addSubview(anchorView)

		let controller = ArcTooltipController()
		let ownerID = UUID()
		controller.scheduleShow(
			ownerID: ownerID,
			content: ArcTooltipContent(title: "Copy URL", shortcutKeycaps: ["\u{21E7}", "\u{2318}", "C"]),
			anchorView: anchorView,
			cursorInScreen: NSPoint(x: 100, y: 400),
			delay: 0
		)
		defer { controller.hideImmediately() }
		precondition(controller.isVisible && controller.activeStyle?.isDark == true,
		             "ArcTooltipController must resolve dark indigo style from enclosing ArcLayoutContainerView")
		precondition(controller.activePanel?.appearance?.name == .darkAqua,
		             "dark tooltip panel must set .darkAqua appearance")

		container.applyTheme(darkPurpleLight, animated: false)
		controller.scheduleShow(
			ownerID: ownerID,
			content: ArcTooltipContent(title: "Dark Appearance"),
			anchorView: anchorView,
			cursorInScreen: NSPoint(x: 100, y: 400),
			delay: 0
		)
		precondition(controller.isVisible && controller.activeStyle?.isDark == false,
		             "switching Space to explicit Light mode must flip tooltip to light style")
		precondition(controller.activePanel?.appearance?.name == .aqua,
		             "light tooltip panel must set .aqua appearance")
	}

	private static func maxPerimeterAlpha(of view: NSView) -> CGFloat {
		view.layoutSubtreeIfNeeded()
		guard view.bounds.width >= 2,
		      view.bounds.height >= 2,
		      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
			return 1.0
		}
		view.cacheDisplay(in: view.bounds, to: rep)
		let width = rep.pixelsWide
		let height = rep.pixelsHigh
		guard width > 0, height > 0 else { return 1.0 }
		var maxAlpha: CGFloat = 0
		for x in 0..<width {
			maxAlpha = max(maxAlpha, rep.colorAt(x: x, y: 0)?.alphaComponent ?? 0)
			maxAlpha = max(maxAlpha, rep.colorAt(x: x, y: height - 1)?.alphaComponent ?? 0)
		}
		for y in 0..<height {
			maxAlpha = max(maxAlpha, rep.colorAt(x: 0, y: y)?.alphaComponent ?? 0)
			maxAlpha = max(maxAlpha, rep.colorAt(x: width - 1, y: y)?.alphaComponent ?? 0)
		}
		return maxAlpha
	}

	static func testFloatingSurfaceShadowNonClippingAndAlignment() {
		defer { ArcMotion.reduceMotionOverride = nil }
		ArcMotion.reduceMotionOverride = true

		// 1. ArcPillTooltip: dark 2-line tab tooltip and single-line shortcut tooltip must have zero
		//    alpha along all four panel edges (no clipped rectangular shadow box) while preserving cursor anchor.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 960, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
		container.appearance = NSAppearance(named: .darkAqua)
		window.contentView = container
		let anchorView = NSView(frame: NSRect(x: 40, y: 400, width: 180, height: 32))
		container.addSubview(anchorView)

		let tooltipController = ArcTooltipController()
		defer { tooltipController.hideImmediately() }
		let tooltipOwner = UUID()
		tooltipController.scheduleShow(
			ownerID: tooltipOwner,
			content: ArcTooltipContent.tabRow(title: "GitHub - wavwonder/skypilot: Compute Platform for frontier workloads"),
			anchorView: anchorView,
			cursorInScreen: NSPoint(x: -3800, y: -3700),
			delay: 0
		)
		guard let tooltipPanel = tooltipController.activePanel,
		      let tooltipContentView = tooltipPanel.contentView else {
			preconditionFailure("expected active ArcPillTooltipPanel with contentView")
		}
		let twoLinePerimeterAlpha = maxPerimeterAlpha(of: tooltipContentView)
		precondition(
			twoLinePerimeterAlpha == 0,
			"2-line dark ArcPillTooltip shadow must fade to 0 alpha before panel bounds (got edge alpha \(twoLinePerimeterAlpha))"
		)
		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let unconstrainedRect = NSRect(x: -12, y: 860, width: tooltipPanel.frame.width, height: tooltipPanel.frame.height)
		precondition(
			tooltipPanel.constrainFrameRect(unconstrainedRect, to: nil) == unconstrainedRect,
			"ArcPillTooltipPanel must not shift inward when transparent shadow padding overhangs screen edge"
		)

		tooltipController.scheduleShow(
			ownerID: tooltipOwner,
			content: ArcTooltipContent(title: "Hide Sidebar", shortcutKeycaps: ["\u{2318}", "S"]),
			anchorView: anchorView,
			cursorInScreen: NSPoint(x: -3800, y: -3700),
			delay: 0
		)
		let singleLinePerimeterAlpha = maxPerimeterAlpha(of: tooltipContentView)
		precondition(
			singleLinePerimeterAlpha == 0,
			"single-line dark ArcPillTooltip shadow must fade to 0 alpha before panel bounds (got edge alpha \(singleLinePerimeterAlpha))"
		)

		// 2. NavigationHistoryPreviewPanel: dark preview card must have zero alpha on all four edges.
		let navController = NavigationHistoryPreviewController()
		defer { navController.hideImmediately() }
		navController.scheduleShow(
			ownerID: UUID(),
			entry: NavigationHistoryPreviewEntry(
				index: 0,
				title: "GitHub - wavwonder/skypilot",
				url: "https://github.com/wavwonder/skypilot",
				favicon: nil
			),
			anchorView: anchorView,
			isDark: true,
			delay: 0
		)
		guard let navPanel = navController.activePanel,
		      let navContentView = navPanel.contentView else {
			preconditionFailure("expected active NavigationHistoryPreviewPanel with contentView")
		}
		let navPerimeterAlpha = maxPerimeterAlpha(of: navContentView)
		precondition(
			navPerimeterAlpha == 0,
			"NavigationHistoryPreviewPanel shadow must fade to 0 alpha before panel bounds (got edge alpha \(navPerimeterAlpha))"
		)
		precondition(
			navPanel.constrainFrameRect(unconstrainedRect, to: nil) == unconstrainedRect,
			"NavigationHistoryPreviewPanel must not shift inward when shadow padding overhangs screen edge"
		)

		// 3. ProfileInfoTooltipCard & ProfileInfoTooltipLayout: zero edge alpha and exact anchor alignment.
		let profileCardHost = NSHostingView(rootView: ProfileInfoTooltipCard())
		let profileCardSize = profileCardHost.fittingSize
		profileCardHost.frame = NSRect(origin: .zero, size: profileCardSize)
		let profilePerimeterAlpha = maxPerimeterAlpha(of: profileCardHost)
		precondition(
			profilePerimeterAlpha == 0,
			"ProfileInfoTooltipCard shadow must fade to 0 alpha before panel bounds (got edge alpha \(profilePerimeterAlpha))"
		)
		let infoAnchor = NSRect(x: 200, y: 500, width: 18, height: 18)
		let profileOriginRight = ProfileInfoTooltipLayout.panelOrigin(
			anchorOnScreen: infoAnchor,
			panelSize: profileCardSize,
			visibleScreenFrame: screen
		)
		let profileCardMinX = profileOriginRight.x + ProfileInfoTooltipLayout.shadowPadding
		let profileCardMaxY = profileOriginRight.y + profileCardSize.height - ProfileInfoTooltipLayout.shadowPadding
		precondition(
			abs(profileCardMinX - (infoAnchor.maxX + ProfileInfoTooltipLayout.leadingGapFromAnchor)) <= 1.0,
			"ProfileInfoTooltip visual card leading edge must stay anchored at anchor.maxX + 14"
		)
		precondition(
			abs(profileCardMaxY - (infoAnchor.maxY + ProfileInfoTooltipLayout.topOffsetFromAnchorMaxY)) <= 1.0,
			"ProfileInfoTooltip visual card top edge must stay anchored at anchor.maxY - 4"
		)
		let nearRightAnchor = NSRect(x: 1380, y: 500, width: 18, height: 18)
		let profileOriginLeft = ProfileInfoTooltipLayout.panelOrigin(
			anchorOnScreen: nearRightAnchor,
			panelSize: profileCardSize,
			visibleScreenFrame: screen
		)
		let flippedCardMaxX = profileOriginLeft.x + profileCardSize.width - ProfileInfoTooltipLayout.shadowPadding
		precondition(
			flippedCardMaxX <= nearRightAnchor.minX - ProfileInfoTooltipLayout.trailingGapWhenFlipped + 1.0,
			"ProfileInfoTooltip near right screen edge must flip to left of anchor without clipping"
		)

		// 4. DragPreviewPanelController: wide pills and favorite tiles preserve >= 40pt shadow margin on all sides.
		let maxWidePill = DragPreviewPanelController.metrics(
			for: .tabPill,
			sidebarWidth: 520,
			sourceWidth: 520,
			favoriteCount: 0,
			isDraggedFavorite: false
		)
		let maxWideFav = DragPreviewPanelController.metrics(
			for: .favoriteTile,
			sidebarWidth: 520,
			sourceWidth: 520,
			favoriteCount: 1,
			isDraggedFavorite: true
		)
		precondition(
			(DragPreviewPanelController.panelSize.width - maxWidePill.width) / 2 >= DragPreviewPanelController.shadowPadding,
			"DragPreviewPanelController must leave >= shadowPadding horizontal margin for wide pills"
		)
		precondition(
			(DragPreviewPanelController.panelSize.width - maxWideFav.width) / 2 >= DragPreviewPanelController.shadowPadding,
			"DragPreviewPanelController must leave >= shadowPadding horizontal margin for wide single favorites"
		)
		precondition(
			(DragPreviewPanelController.panelSize.height - maxWideFav.height) / 2 >= DragPreviewPanelController.shadowPadding,
			"DragPreviewPanelController must leave >= shadowPadding vertical margin for favorite tiles"
		)

		// 5. StageFindBarView & StageOverlayHostView: shadow padding keeps visual anchor at 14pt top-right
		//    and passes clicks through the transparent shadow band outside findBarFrame.
		container.layoutSubtreeIfNeeded()
		var findState = TabFindState()
		findState.isVisible = true
		findState.query = "skypilot"
		container.stage.setFindState(findState)
		container.stage.overlayHostView.layoutSubtreeIfNeeded()
		let overlay = container.stage.overlayHostView
		let barFrame = overlay.findBarFrame
		precondition(barFrame.width >= 260 && barFrame.height >= 40, "expected valid findBarFrame, got \(barFrame)")
		precondition(
			abs((overlay.bounds.width - barFrame.maxX) - 14) <= 1.0
				&& abs((overlay.bounds.height - barFrame.maxY) - 14) <= 1.0,
			"find bar visual frame must remain anchored 14pt from stage top-right corner"
		)
		let insideBarPoint = NSPoint(x: barFrame.midX, y: barFrame.midY)
		let inShadowMarginPoint = NSPoint(x: barFrame.minX - 12, y: barFrame.minY - 12)
		precondition(
			overlay.hitTest(insideBarPoint) != nil,
			"clicks inside findBarFrame must hit the find bar"
		)
		precondition(
			overlay.hitTest(inShadowMarginPoint) == nil,
			"clicks in the transparent shadow margin outside findBarFrame must pass through to the web stage"
		)
		findState.isVisible = false
		container.stage.setFindState(findState)

		// 6. AppKit overlay views and SidebarSpacesCardSwitcherView preserve non-clipping shadow bounds.
		precondition(container.toastContainer.layer?.masksToBounds == false)
		precondition(container.commandBar.layer?.masksToBounds == false)
		precondition(container.inlineURLBar.layer?.masksToBounds == false)
		precondition(container.folderPreviewOverlay.layer?.masksToBounds == false)
		precondition(container.tabSwitcherHUD.layer?.masksToBounds == false)
		precondition(container.stage.peekContainerView.cardView.layer?.masksToBounds == false)
		precondition(SidebarSpacesCardSwitcherView.horizontalShadowPadding >= 32)
		precondition(SidebarSpacesCardSwitcherView.topShadowPadding >= 28)
		precondition(SidebarSpacesCardSwitcherView.bottomShadowPadding >= 42)
	}

	static func testArcPillTooltipAnchorPlacementAboveBelowAndEdgeFlipping() {
		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let pad = ArcTooltipLayout.shadowPadding
		let panelSize = NSSize(width: 180 + pad * 2, height: 36 + pad * 2)
		let contentWidth = panelSize.width - pad * 2
		let contentHeight = panelSize.height - pad * 2

		// 1. Bottom-bar control (e.g. Library button) prefers .above and pops cleanly above-right without overlapping trigger.
		let libraryButtonRect = NSRect(x: 16, y: 120, width: 28, height: 28)
		let aboveResult = ArcTooltipLayout.panelPlacement(
			anchorRectInScreen: libraryButtonRect,
			panelSize: panelSize,
			visibleScreenFrame: screen,
			preferredPlacement: .above
		)
		let aboveContentRect = NSRect(
			x: aboveResult.origin.x + pad,
			y: aboveResult.origin.y + pad,
			width: contentWidth,
			height: contentHeight
		)
		precondition(aboveResult.placement == .above && !aboveResult.flippedHorizontal,
		             "bottom-bar control must place tooltip above and to the right")
		precondition(aboveContentRect.minY >= libraryButtonRect.maxY + ArcTooltipLayout.anchorGapY - 0.5,
		             "above tooltip must sit cleanly above the bottom-bar trigger without overlapping it")
		precondition(aboveContentRect.minX >= libraryButtonRect.maxX + ArcTooltipLayout.anchorGapX - 0.5,
		             "above-right tooltip must clear the trigger's right edge")

		// 2. Top/mid control (e.g. Clear button) prefers .below and pops cleanly below without overlapping trigger.
		let clearButtonRect = NSRect(x: 210, y: 680, width: 42, height: 20)
		let belowResult = ArcTooltipLayout.panelPlacement(
			anchorRectInScreen: clearButtonRect,
			panelSize: panelSize,
			visibleScreenFrame: screen,
			preferredPlacement: .below
		)
		let belowContentRect = NSRect(
			x: belowResult.origin.x + pad,
			y: belowResult.origin.y + pad,
			width: contentWidth,
			height: contentHeight
		)
		precondition(belowResult.placement == .below && !belowResult.flippedHorizontal,
		             "mid-sidebar Clear button must place tooltip cleanly below")
		precondition(belowContentRect.maxY <= clearButtonRect.minY - ArcTooltipLayout.anchorGapY + 0.5,
		             "below tooltip must not obscure the hovered Clear button")

		// 3. Control near the right screen edge flips horizontally to the left.
		let rightEdgeRect = NSRect(x: 1390, y: 500, width: 28, height: 28)
		let flippedH = ArcTooltipLayout.panelPlacement(
			anchorRectInScreen: rightEdgeRect,
			panelSize: panelSize,
			visibleScreenFrame: screen,
			preferredPlacement: .below
		)
		let flippedHContentMaxX = flippedH.origin.x + pad + contentWidth
		precondition(flippedH.flippedHorizontal && flippedHContentMaxX <= screen.maxX - 8 + 0.5,
		             "tooltip near right screen edge must flip horizontally and stay within visible screen bounds")

		// 4. Control near bottom screen edge with .below flips vertically to .above; near top edge with .above flips to .below.
		let bottomEdgeRect = NSRect(x: 100, y: 14, width: 40, height: 20)
		let flippedUp = ArcTooltipLayout.panelPlacement(
			anchorRectInScreen: bottomEdgeRect,
			panelSize: panelSize,
			visibleScreenFrame: screen,
			preferredPlacement: .below
		)
		precondition(flippedUp.placement == .above && (flippedUp.origin.y + pad) >= bottomEdgeRect.maxY,
		             "below tooltip near bottom screen edge must flip above")

		let topEdgeRect = NSRect(x: 100, y: 870, width: 28, height: 24)
		let flippedDown = ArcTooltipLayout.panelPlacement(
			anchorRectInScreen: topEdgeRect,
			panelSize: panelSize,
			visibleScreenFrame: screen,
			preferredPlacement: .above
		)
		precondition(flippedDown.placement == .below && (flippedDown.origin.y + pad + contentHeight) <= topEdgeRect.minY,
		             "above tooltip near top screen edge must flip below")
	}

	private static func makeSyntheticIcon(
		size: Int = 32,
		pixelColor: (_ x: Int, _ y: Int) -> NSColor
	) -> NSImage {
		var bytes = [UInt8](repeating: 0, count: size * size * 4)
		for y in 0..<size {
			for x in 0..<size {
				let srgb = BrowserAppearance.resolveSRGB(pixelColor(x, y))
				let a = min(1.0, max(0.0, Double(srgb.alphaComponent)))
				let r = min(1.0, max(0.0, Double(srgb.redComponent))) * a
				let g = min(1.0, max(0.0, Double(srgb.greenComponent))) * a
				let b = min(1.0, max(0.0, Double(srgb.blueComponent))) * a
				let idx = (y * size + x) * 4
				bytes[idx] = UInt8((r * 255.0).rounded())
				bytes[idx + 1] = UInt8((g * 255.0).rounded())
				bytes[idx + 2] = UInt8((b * 255.0).rounded())
				bytes[idx + 3] = UInt8((a * 255.0).rounded())
			}
		}
		let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
		let cgImage = bytes.withUnsafeMutableBytes { raw -> CGImage in
			let ctx = CGContext(
				data: raw.baseAddress,
				width: size,
				height: size,
				bitsPerComponent: 8,
				bytesPerRow: size * 4,
				space: colorSpace,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)!
			return ctx.makeImage()!
		}
		return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
	}

	static func testActiveFavoriteFaviconColorExtractionCachingAndFallbacks() {
		FavoriteFaviconColorAnalyzer.clearCache()

		// 1. Missing, blank transparent, and grayscale favicons fall back cleanly to .neutral.
		precondition(FavoriteFaviconColorAnalyzer.palette(for: nil) == .neutral)

		let transparentIcon = makeSyntheticIcon { _, _ in .clear }
		precondition(FavoriteFaviconColorAnalyzer.palette(for: transparentIcon) == .neutral,
		             "fully transparent favicon must fall back to neutral palette")

		let grayscaleIcon = makeSyntheticIcon { x, y in
			let v: CGFloat = ((x + y) % 2 == 0) ? 0.15 : 0.85
			return NSColor(srgbRed: v, green: v, blue: v, alpha: 1.0)
		}
		let grayPalette = FavoriteFaviconColorAnalyzer.palette(for: grayscaleIcon)
		precondition(grayPalette == .neutral &&
		             !grayPalette.isChromatic &&
		             grayPalette.resolvedInteriorCornerColors(isDarkSurface: true) == nil &&
		             grayPalette.resolvedBorderGradientColors(isDarkSurface: true).count >= 4,
		             "grayscale favicon must fall back to neutral border ring without chromatic interior tint")

		// 2. Solid red (YouTube-like) and predominantly orange (DuckDuckGo-like) favicons produce .singleHue.
		let youtubeLike = makeSyntheticIcon { x, y in
			let inTriangle = x >= 13 && x <= 19 && y >= 12 && y <= 20
			return inTriangle ? .white : NSColor(srgbRed: 0.96, green: 0.06, blue: 0.08, alpha: 1.0)
		}
		let ytPalette = FavoriteFaviconColorAnalyzer.palette(for: youtubeLike)
		precondition(ytPalette.kind == .singleHue && ytPalette.isChromatic,
		             "monochrome-hue YouTube favicon must classify as singleHue")
		precondition(ytPalette.dominantColor!.r > 0.75 && ytPalette.dominantColor!.g < 0.25 && ytPalette.dominantColor!.b < 0.25,
		             "YouTube dominant color must remain vivid red")
		precondition(ytPalette.resolvedBorderGradientColors(isDarkSurface: true).count == FavoriteTileAccentPalette.sectorCount + 1,
		             "chromatic border ring must emit closing wrap stop for seamless AngularGradient")
		precondition(ytPalette.resolvedInteriorCornerColors(isDarkSurface: true) != nil &&
		             ytPalette.resolvedInteriorCornerColors(isDarkSurface: false) != nil,
		             "chromatic active Favorite must provide diffused interior tint for dark and light modes")

		let ddgLike = makeSyntheticIcon { x, y in
			if x >= 15 && x <= 17 && y >= 24 && y <= 26 {
				return NSColor(srgbRed: 0.15, green: 0.78, blue: 0.25, alpha: 1.0)
			}
			return NSColor(srgbRed: 0.87, green: 0.35, blue: 0.20, alpha: 1.0)
		}
		let ddgPalette = FavoriteFaviconColorAnalyzer.palette(for: ddgLike)
		precondition(ddgPalette.kind == .singleHue && ddgPalette.dominantColor!.r > ddgPalette.dominantColor!.b,
		             "DuckDuckGo orange favicon with tiny green accent must remain singleHue orange")

		// 3. Multicolored 4-quadrant favicon (Google-like: top red, right blue, bottom green, left yellow)
		// preserves exact directional orientation in SwiftUI AngularGradient sector order.
		let googleLike = makeSyntheticIcon { x, y in
			let dx = Double(x) - 15.5
			let dy = Double(y) - 15.5
			if abs(dx) < 3 && abs(dy) < 3 {
				return .white
			}
			if abs(dy) >= abs(dx) {
				return dy < 0
					? NSColor(srgbRed: 0.92, green: 0.26, blue: 0.21, alpha: 1.0)
					: NSColor(srgbRed: 0.20, green: 0.66, blue: 0.33, alpha: 1.0)
			}
			return dx > 0
				? NSColor(srgbRed: 0.26, green: 0.52, blue: 0.96, alpha: 1.0)
				: NSColor(srgbRed: 0.98, green: 0.74, blue: 0.02, alpha: 1.0)
		}
		let googlePalette = FavoriteFaviconColorAnalyzer.palette(for: googleLike)
		precondition(googlePalette.kind == .multiHue && googlePalette.ringColors.count == 8,
		             "4-color Google favicon must classify as multiHue with 8 directional stops")
		let rightStop = googlePalette.ringColors[0]
		let bottomStop = googlePalette.ringColors[2]
		let leftStop = googlePalette.ringColors[4]
		let topStop = googlePalette.ringColors[6]
		precondition(topStop.r > topStop.g && topStop.r > topStop.b,
		             "top border stop (270deg) must preserve red from top of favicon")
		precondition(rightStop.b > rightStop.r && rightStop.b > rightStop.g,
		             "right border stop (0deg) must preserve blue from right of favicon")
		precondition(bottomStop.g > bottomStop.r && bottomStop.g > bottomStop.b,
		             "bottom border stop (90deg) must preserve green from bottom of favicon")
		precondition(leftStop.r > leftStop.b && leftStop.g > leftStop.b,
		             "left border stop (180deg) must preserve yellow from left of favicon")

		// 4. Caching avoids per-frame recomputation for repeated NSImage lookups.
		let extractionsBefore = FavoriteFaviconColorAnalyzer.extractionCount
		let cachedAgain = FavoriteFaviconColorAnalyzer.palette(for: googleLike)
		precondition(cachedAgain == googlePalette && FavoriteFaviconColorAnalyzer.extractionCount == extractionsBefore,
		             "repeated palette lookups for the same NSImage must hit cache without recomputing")
	}

	static func testFavoriteIconSizingRetinaDecodingAndMonochromeAdaptation() {
		// 1. Favorite icon logical size matches original macOS Arc (16x16 pt = 32x32 px at 2x Retina).
		precondition(SidebarAppearance.favoriteIconSize == 16,
		             "Favorite tile icon size must match original macOS Arc 16pt (32px at 2x Retina)")
		precondition(FaviconStore.logicalIconSize == 16,
		             "FaviconStore logical icon size must be 16pt for 1:1 Retina mapping")

		// 2. Decoding 32x32, 64x64, 16x16, and non-square 32x24 PNGs preserves full Retina pixel backing.
		func makePNG(width: Int, height: Int, color: NSColor) -> Data {
			let rep = NSBitmapImageRep(
				bitmapDataPlanes: nil,
				pixelsWide: width,
				pixelsHigh: height,
				bitsPerSample: 8,
				samplesPerPixel: 4,
				hasAlpha: true,
				isPlanar: false,
				colorSpaceName: .deviceRGB,
				bytesPerRow: 0,
				bitsPerPixel: 0
			)!
			for y in 0..<height {
				for x in 0..<width {
					rep.setColor(color, atX: x, y: y)
				}
			}
			return rep.representation(using: .png, properties: [:])!
		}

		let retina32 = FaviconStore.decode(makePNG(width: 32, height: 32, color: .systemBlue))!
		let rep32 = retina32.representations.first as! NSBitmapImageRep
		precondition(retina32.size == NSSize(width: 16, height: 16) && rep32.size == NSSize(width: 16, height: 16),
		             "32x32 PNG favicon must decode to 16x16 pt logical size for 2x Retina rendering")
		precondition(rep32.pixelsWide == 32 && rep32.pixelsHigh == 32,
		             "32x32 PNG favicon must retain 32x32 physical backing pixels")

		let hiRes64 = FaviconStore.decode(makePNG(width: 64, height: 64, color: .systemGreen))!
		let rep64 = hiRes64.representations.first as! NSBitmapImageRep
		precondition(hiRes64.size == NSSize(width: 16, height: 16) && rep64.pixelsWide == 64 && rep64.pixelsHigh == 64,
		             "64x64 PNG favicon must decode to 16x16 pt while preserving 64x64 backing pixels")

		let nonSquare32x24 = FaviconStore.decode(makePNG(width: 32, height: 24, color: .systemOrange))!
		let rep32x24 = nonSquare32x24.representations.first as! NSBitmapImageRep
		precondition(nonSquare32x24.size == NSSize(width: 16, height: 12) &&
		             rep32x24.pixelsWide == 32 && rep32x24.pixelsHigh == 24,
		             "non-square 32x24 Retina favicon must preserve aspect ratio at 2x scale")

		let lowRes16 = FaviconStore.decode(makePNG(width: 16, height: 16, color: .systemRed))!
		let rep16 = lowRes16.representations.first as! NSBitmapImageRep
		precondition(lowRes16.size == NSSize(width: 16, height: 16) && rep16.pixelsWide == 16 && rep16.pixelsHigh == 16,
		             "16x16 1x PNG favicon must stay 16x16 pt with 16x16 pixels")

		// 3. Monochrome dark/light silhouette detection adapts low-contrast glyphs without touching colored or bicolored icons.
		FavoriteFaviconColorAnalyzer.clearCache()

		let darkOutlineGlyph = makeSyntheticIcon { x, y in
			let dx = Double(x) - 15.5
			let dy = Double(y) - 15.5
			let dist = sqrt(dx * dx + dy * dy)
			return (dist >= 7.0 && dist <= 11.5) ? NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1.0) : .clear
		}
		let darkTone = FavoriteFaviconColorAnalyzer.monochromeTone(for: darkOutlineGlyph)
		precondition(darkTone == .dark &&
		             darkTone.needsTemplateAdaptation(isDarkSurface: true) &&
		             !darkTone.needsTemplateAdaptation(isDarkSurface: false),
		             "dark monochrome silhouette favicon must adapt on dark surfaces and stay original on light surfaces")

		let lightOutlineGlyph = makeSyntheticIcon { x, y in
			let dx = Double(x) - 15.5
			let dy = Double(y) - 15.5
			let dist = sqrt(dx * dx + dy * dy)
			return (dist >= 7.0 && dist <= 11.5) ? NSColor(srgbRed: 0.98, green: 0.98, blue: 0.98, alpha: 1.0) : .clear
		}
		let lightTone = FavoriteFaviconColorAnalyzer.monochromeTone(for: lightOutlineGlyph)
		precondition(lightTone == .light &&
		             !lightTone.needsTemplateAdaptation(isDarkSurface: true) &&
		             lightTone.needsTemplateAdaptation(isDarkSurface: false),
		             "light monochrome silhouette favicon must adapt on light surfaces and stay original on dark surfaces")

		let chromaticIcon = makeSyntheticIcon { x, y in
			let dx = Double(x) - 15.5
			let dy = Double(y) - 15.5
			let dist = sqrt(dx * dx + dy * dy)
			return (dist >= 7.0 && dist <= 11.5) ? NSColor(srgbRed: 0.0, green: 0.68, blue: 0.93, alpha: 1.0) : .clear
		}
		let chromaticTone = FavoriteFaviconColorAnalyzer.monochromeTone(for: chromaticIcon)
		precondition(chromaticTone == .none &&
		             !chromaticTone.needsTemplateAdaptation(isDarkSurface: true) &&
		             !chromaticTone.needsTemplateAdaptation(isDarkSurface: false),
		             "colored silhouette favicon (e.g. Bilibili cyan) must never be template-adapted")

		let bicoloredBadge = makeSyntheticIcon { x, y in
			let dx = Double(x) - 15.5
			let dy = Double(y) - 15.5
			let dist = sqrt(dx * dx + dy * dy)
			if dist <= 5.5 { return .white }
			if dist <= 12.5 { return NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1.0) }
			return .clear
		}
		precondition(FavoriteFaviconColorAnalyzer.monochromeTone(for: bicoloredBadge) == .none,
		             "bicolored black-and-white badge favicon must not be flattened into a single template color")

		let solidBlackSquare = makeSyntheticIcon { _, _ in
			NSColor(srgbRed: 0.02, green: 0.02, blue: 0.02, alpha: 1.0)
		}
		precondition(FavoriteFaviconColorAnalyzer.monochromeTone(for: solidBlackSquare) == .none,
		             "solid opaque black square must not be classified as a transparent monochrome silhouette")
	}

	static func testCursorAnchoredTabTooltipsInlineRenameSelectionAndClickOutsideUnfocus() {
		// 1. Cursor-anchored tab-row tooltip positioning vs control-anchored button tooltip.
		let visibleScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let panelSize = NSSize(width: 240, height: 112)
		let cursorMid = NSPoint(x: 210, y: 640)
		let placedMid = ArcTooltipLayout.panelPlacement(
			cursorInScreen: cursorMid,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		let contentMinX = placedMid.origin.x + ArcTooltipLayout.shadowPadding
		let contentMaxY = placedMid.origin.y + panelSize.height - ArcTooltipLayout.shadowPadding
		precondition(!placedMid.flippedHorizontal)
		precondition(placedMid.placement == .below)
		precondition(abs(contentMinX - (cursorMid.x + ArcTooltipLayout.cursorOffsetX)) <= 1.0,
		             "cursor-anchored tooltip must place its leading edge at cursorX + cursorOffsetX")
		precondition(abs(contentMaxY - (cursorMid.y - ArcTooltipLayout.cursorOffsetY)) <= 1.0,
		             "cursor-anchored tooltip must place its top edge below the cursor")

		let cursorNearRightEdge = NSPoint(x: 1390, y: 640)
		let placedFlipped = ArcTooltipLayout.panelPlacement(
			cursorInScreen: cursorNearRightEdge,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		precondition(placedFlipped.flippedHorizontal,
		             "cursor-anchored tooltip near screen right edge must flip horizontally")

		let cursorNearBottom = NSPoint(x: 210, y: 20)
		let placedAbove = ArcTooltipLayout.panelPlacement(
			cursorInScreen: cursorNearBottom,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		precondition(placedAbove.placement == .above,
		             "cursor-anchored tooltip near screen bottom must flip above cursor")

		// Verify controller uses cursor position when anchorToCursor is true and control rect when false.
		let hostWindow = HeadlessTestWindow(
			contentRect: NSRect(x: 100, y: 200, width: 600, height: 500),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
		let wideTabRowAnchor = NSView(frame: NSRect(x: 10, y: 300, width: 240, height: 36))
		container.addSubview(wideTabRowAnchor)
		hostWindow.contentView = container

		let controller = ArcTooltipController()
		let ownerID = UUID()
		let tabTip = ArcTooltipContent.tabRow(title: "Figma")
		let explicitCursor = NSPoint(x: 290, y: 520)
		controller.scheduleShow(
			ownerID: ownerID,
			content: tabTip,
			anchorView: wideTabRowAnchor,
			cursorInScreen: explicitCursor,
			anchorToCursor: true,
			delay: 0
		)
		let cursorPanelFrame = controller.activePanel!.frame
		let cursorTipContentX = cursorPanelFrame.minX + ArcTooltipLayout.shadowPadding
		precondition(
			abs(cursorTipContentX - (explicitCursor.x + ArcTooltipLayout.cursorOffsetX)) <= 2.0,
			"tab-row tooltip must anchor to mouse cursor rather than row left edge"
		)

		controller.scheduleShow(
			ownerID: ownerID,
			content: ArcTooltipContent.action("Reload"),
			anchorView: wideTabRowAnchor,
			anchorToCursor: false,
			delay: 0
		)
		let controlPanelFrame = controller.activePanel!.frame
		let anchorScreenRect = hostWindow.convertToScreen(wideTabRowAnchor.convert(wideTabRowAnchor.bounds, to: nil))
		let controlTipContentX = controlPanelFrame.minX + ArcTooltipLayout.shadowPadding
		precondition(
			abs(controlTipContentX - (anchorScreenRect.minX + 12)) <= 2.0,
			"control-anchored tooltip must remain anchored to control frame"
		)
		controller.hideImmediately()

		// 2. Inline rename field applies Space-background-derived selection highlight matching Command Bar.
		let arcWindow = ArcWindow()
		let layout = ArcLayoutContainerView()
		layout.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
		arcWindow.contentView = layout
		layout.layoutSubtreeIfNeeded()

		let darkColors = BrowserColors(isDark: true)
		let sunsetFill = darkColors.commandSelectionColor(for: .sunset)
		let sunsetText = darkColors.commandSelectionTextColor(for: .sunset)
		var draft = "Figma"
		var commitCount = 0
		var cancelCount = 0

		let binding = Binding<String>(get: { draft }, set: { draft = $0 })
		let representable = SidebarInlineRenameTextField(
			text: binding,
			placeholder: "Tab Title",
			font: .systemFont(ofSize: 15, weight: .medium),
			textColor: darkColors.tabTitleText,
			selectionFillColor: sunsetFill,
			selectionTextColor: sunsetText,
			onCommit: { commitCount += 1 },
			onCancel: { cancelCount += 1 }
		)
		let coordinator = representable.makeCoordinator()
		let renameField = SidebarInlineRenameTextField.InlineRenameNSTextField(
			frame: NSRect(x: 24, y: 420, width: 180, height: 22)
		)
		renameField.isEditable = true
		renameField.isSelectable = true
		renameField.stringValue = draft
		renameField.delegate = coordinator
		layout.sidebar.addSubview(renameField)

		precondition(
			SidebarInlineRenameTextField.focusAndStyle(
				renameField,
				textColor: darkColors.tabTitleText,
				selectionFillColor: sunsetFill,
				selectionTextColor: sunsetText,
				selectAll: true
			),
			"inline rename field must become first responder"
		)
		let editor = renameField.currentEditor() as! NSTextView
		let appliedBg = editor.selectedTextAttributes[.backgroundColor] as? NSColor
		let appliedFg = editor.selectedTextAttributes[.foregroundColor] as? NSColor
		precondition(
			appliedBg != nil && BrowserAppearance.resolveSRGB(appliedBg!) == BrowserAppearance.resolveSRGB(sunsetFill),
			"inline rename selection fill must match Command Bar's Space-derived selection tint"
		)
		precondition(
			appliedFg != nil && BrowserAppearance.resolveSRGB(appliedFg!) == BrowserAppearance.resolveSRGB(sunsetText),
			"inline rename selection foreground must match Command Bar's contrast-adjusted selection text color"
		)

		// 3. Click inside inline rename field keeps focus; clicking empty chrome or web stage resigns focus & commits.
		let fieldRectInWindow = renameField.convert(renameField.bounds, to: nil)
		let insideEvent = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: fieldRectInWindow.midX, y: fieldRectInWindow.midY),
			modifierFlags: [],
			timestamp: 0,
			windowNumber: arcWindow.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1
		)!
		arcWindow.sendEvent(insideEvent)
		precondition(
			arcWindow.firstResponder === renameField.currentEditor(),
			"clicking inside the active inline rename field must preserve focus"
		)
		precondition(commitCount == 0)

		// Click on the web stage outside the sidebar resigns focus and commits the inline rename.
		let stageRectInWindow = layout.stage.webHostView.convert(layout.stage.webHostView.bounds, to: nil)
		let outsideStageEvent = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: stageRectInWindow.midX, y: stageRectInWindow.midY),
			modifierFlags: [],
			timestamp: 0,
			windowNumber: arcWindow.windowNumber,
			context: nil,
			eventNumber: 2,
			clickCount: 1,
			pressure: 1
		)!
		arcWindow.sendEvent(outsideStageEvent)
		precondition(
			(arcWindow.firstResponder as? NSText)?.isEditable != true,
			"clicking the web stage must resign editable focus from inline rename field"
		)
		precondition(commitCount == 1 && cancelCount == 0,
		             "clicking outside inline rename field must commit once without cancelling")

		// Verify clicking empty chrome inside SettingsWindow also resigns focus from an editable text field.
		let suiteName = "org.riarc.tests.settingsfocus.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let settingsController = SettingsWindowController(preferences: BrowserPreferences(userDefaults: defaults))
		let settingsWindow = settingsController.window!
		let settingsField = NSTextField(frame: NSRect(x: 40, y: 400, width: 200, height: 24))
		settingsField.isEditable = true
		settingsWindow.contentView?.addSubview(settingsField)
		precondition(settingsWindow.makeFirstResponder(settingsField))
		precondition((settingsWindow.firstResponder as? NSText)?.isEditable == true)
		let outsideSettingsClick = NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: NSPoint(x: 600, y: 100),
			modifierFlags: [],
			timestamp: 0,
			windowNumber: settingsWindow.windowNumber,
			context: nil,
			eventNumber: 3,
			clickCount: 1,
			pressure: 1
		)!
		settingsWindow.sendEvent(outsideSettingsClick)
		precondition(
			(settingsWindow.firstResponder as? NSText)?.isEditable != true,
			"clicking outside a text field in SettingsWindow must resign focus"
		)
	}
}
