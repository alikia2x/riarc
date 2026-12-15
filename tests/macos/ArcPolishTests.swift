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
		testFloatingSurfaceShadowNonClippingAndAlignment()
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
		let coordinator = withUnsafePointer(to: &api) { ptr in
			BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
		}
		coordinator.copyCleanURLForActiveTab()
		precondition(coordinator.layout.isToastVisible)
		precondition(coordinator.layout.activeToastMessage == "Copied Current URL")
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
		let window = NSWindow(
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
		let window = NSWindow(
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
		let window = NSWindow(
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
		let window = NSWindow(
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
}
