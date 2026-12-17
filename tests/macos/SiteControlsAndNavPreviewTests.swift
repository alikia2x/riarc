import AppKit
import Foundation
import Security

enum SiteControlsAndNavPreviewTests {
	private static let validTestCertificateDERBase64 =
		"MIIBbzCCARSgAwIBAgIUbVBbVYjJvKgQYtnoqtfTHQ/KSRUwCgYIKoZIzj0EAwIw"
		+ "HTEbMBkGA1UEAwwSdGVzdC5yaWFyYy5pbnZhbGlkMB4XDTI2MTIxNDE3MDgwNV"
		+ "oXDTM2MTIxMTE3MDgwNVowHTEbMBkGA1UEAwwSdGVzdC5yaWFyYy5pbnZhbGlk"
		+ "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEebckPUrh5Dnz6ovE8uTy0I137n"
		+ "p/iYOzVdKGgqIuq/ysNIF523j0OrGHHFinbTPHT/qerMLAnwBrA2kPgIrI1aMy"
		+ "MDAwHQYDVR0OBBYEFIn+qpuZBSH+URCd5andfZJWR78sMA8GA1UdEwEB/wQFMA"
		+ "MBAf8wCgYIKoZIzj0EAwIDSQAwRgIhAMmblsD1k82MB6L6/cSa9Eg4KXJFh5/W"
		+ "I4A2DqbFDCLPAiEAx12guL71LxM3Txgp+n2VIzS0RA12HqHXY/PKuV3uNqo="

	private static var validTestCertificateDER: Data {
		Data(base64Encoded: validTestCertificateDERBase64)!
	}

	static func runAll() {
		testSiteControlsActionTilesTooltipsAndOverflowMenu()
		testSiteSecurityPresentationResolution()
		testCertificatePanelPresenterLifecycleAndNoCertHandling()
		testCoordinatorCertificatePresentationAndHooks()
		testNavigationHistoryPreviewLayoutAndPanelLifecycle()
		testNavigationHistoryMenuBuilderAndIndexJump()
		testDeveloperReloadMenuBuilderAndActions()
	}

	// MARK: - 1. Site Control Center Tiles, Tooltips & Clean Overflow Menu

	private static func testSiteControlsActionTilesTooltipsAndOverflowMenu() {
		precondition(
			SidebarSiteControlsView.allContentSettingsURL == "chrome://settings/content",
			"Settings More action must open chrome://settings/content"
		)

		let suiteName = "com.riarc.tests.sitecontrols.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let shareTip = SiteControlActionTileKind.share.tooltipContent(preferences: prefs)
		precondition(shareTip.title == "Share" && shareTip.shortcutKeycaps.isEmpty)

		let portionTip = SiteControlActionTileKind.capturePortion.tooltipContent(preferences: prefs)
		precondition(portionTip.title == "Capture a portion of this page")
		precondition(
			portionTip.shortcutKeycaps == ["\u{21E7}", "\u{2318}", "2"],
			"Capture portion tooltip must render ⇧⌘2 keycaps; got \(portionTip.shortcutKeycaps)"
		)

		let fullPageTip = SiteControlActionTileKind.captureFullPage.tooltipContent(preferences: prefs)
		precondition(fullPageTip.title == "Capture the full page" && fullPageTip.shortcutKeycaps.isEmpty)

		// isDarkSurface is driven directly by the popover's actual SwiftUI @Environment(\.colorScheme).
		precondition(!SidebarSiteControlsView.resolvedIsDarkSurface(environmentColorScheme: .light))
		precondition(SidebarSiteControlsView.resolvedIsDarkSurface(environmentColorScheme: .dark))

		// Non-default permission visibility & resetting back to Ask.
		let origin = "https://example.com"
		let profileID = UUID()
		let camRecord = SitePermissionRecord(
			profileID: profileID,
			origin: origin,
			permissionType: Int32(RI_PERMISSION_VIDEO_CAPTURE.rawValue),
			decision: Int32(RI_PERMISSION_ALLOW_PERSISTENT.rawValue)
		)
		let visibleBefore = SidebarSiteControlsView.visibleNonDefaultPermissions(in: [camRecord])
		precondition(visibleBefore.count == 1 && visibleBefore[0].choice == .allow)
		let visibleAfterReset = SidebarSiteControlsView.visibleNonDefaultPermissions(in: [])
		precondition(visibleAfterReset.isEmpty, "Resetting a permission to Ask must remove it from non-default list")
	}

	// MARK: - 2. Authoritative Security Info & URL Scheme Fallback

	private static func testSiteSecurityPresentationResolution() {
		let certDER = validTestCertificateDER

		// Authoritative secure info with valid certificate chain is clickable.
		let secureWithCert = SDKSecurityInfo(
			state: .secure,
			subjectName: "test.riarc.invalid",
			issuerName: "test.riarc.invalid",
			derCertificates: [certDER]
		)
		let securePres = SiteSecurityPresentation.resolve(
			securityInfo: secureWithCert,
			locationURL: "http://misleading-scheme.example"
		)
		precondition(securePres.label == "Secure")
		precondition(securePres.symbol == "lock.fill")
		precondition(!securePres.isWarning)
		precondition(securePres.canInspectCertificate, "secure page with DER chain must allow certificate inspection")

		// Authoritative secure info without certificate chain is not clickable.
		let secureWithoutCert = SDKSecurityInfo(state: .secure, derCertificates: [])
		let secureNoCertPres = SiteSecurityPresentation.resolve(
			securityInfo: secureWithoutCert,
			locationURL: "https://example.com"
		)
		precondition(secureNoCertPres.label == "Secure" && !secureNoCertPres.canInspectCertificate)

		// Certificate error overrides .secure state to Not Secure while preserving certificate inspection.
		let certErrorInfo = SDKSecurityInfo(
			state: .secure,
			hasCertError: true,
			derCertificates: [certDER]
		)
		let certErrorPres = SiteSecurityPresentation.resolve(
			securityInfo: certErrorInfo,
			locationURL: "https://expired.example"
		)
		precondition(certErrorPres.label == "Not Secure")
		precondition(certErrorPres.symbol == "exclamationmark.triangle.fill")
		precondition(certErrorPres.isWarning)
		precondition(certErrorPres.canInspectCertificate)

		// Mixed content and insecure states resolve to Not Secure.
		let mixedPres = SiteSecurityPresentation.resolve(
			securityInfo: SDKSecurityInfo(state: .mixed, hasMixedContent: true, derCertificates: [certDER]),
			locationURL: "https://mixed.example"
		)
		precondition(mixedPres.label == "Not Secure" && mixedPres.isWarning && mixedPres.canInspectCertificate)

		let insecurePres = SiteSecurityPresentation.resolve(
			securityInfo: SDKSecurityInfo(state: .insecure, derCertificates: []),
			locationURL: "http://plain.example"
		)
		precondition(insecurePres.label == "Not Secure" && insecurePres.isWarning && !insecurePres.canInspectCertificate)

		// Authoritative local state always resolves to Local and non-clickable.
		let localPres = SiteSecurityPresentation.resolve(
			securityInfo: SDKSecurityInfo(state: .local, derCertificates: []),
			locationURL: "chrome://settings/content"
		)
		precondition(localPres.label == "Local" && localPres.symbol == "doc.text" && !localPres.isWarning && !localPres.canInspectCertificate)

		// URL scheme fallback only when securityInfo is nil.
		let fallbackHTTPS = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "https://example.com")
		precondition(fallbackHTTPS.label == "Secure" && !fallbackHTTPS.isWarning && !fallbackHTTPS.canInspectCertificate)

		let fallbackHTTP = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "http://example.com")
		precondition(fallbackHTTP.label == "Not Secure" && fallbackHTTP.isWarning && !fallbackHTTP.canInspectCertificate)

		let fallbackLocalhost = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "http://localhost:3000/app")
		precondition(fallbackLocalhost.label == "Local" && fallbackLocalhost.symbol == "doc.text" && !fallbackLocalhost.isWarning)

		let fallbackLoopbackIP = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "http://127.0.0.1:8080/")
		precondition(fallbackLoopbackIP.label == "Local" && !fallbackLoopbackIP.isWarning)

		let fallbackFile = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "file:///tmp/index.html")
		precondition(fallbackFile.label == "Local" && !fallbackFile.isWarning && !fallbackFile.canInspectCertificate)

		let fallbackBlank = SiteSecurityPresentation.resolve(securityInfo: nil, locationURL: "about:blank")
		precondition(fallbackBlank.label == "Local" && !fallbackBlank.canInspectCertificate)
	}

	// MARK: - 3. CertificatePanelPresenter Lifecycle

	private static func testCertificatePanelPresenterLifecycleAndNoCertHandling() {
		let hostWindow = HeadlessTestWindow(
			contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)

		var presentedCertCounts: [Int] = []
		var pendingFinish: (() -> Void)?
		let presenter = CertificatePanelPresenter { window, certificates, finish in
			precondition(window === hostWindow)
			presentedCertCounts.append(certificates.count)
			pendingFinish = finish
		}

		// 1. Nil info, empty certs, and malformed DER return .unavailableNoCertificates without opening sheet.
		precondition(
			presenter.present(securityInfo: nil, in: hostWindow, allowHiddenWindow: true) == .unavailableNoCertificates
		)
		precondition(
			presenter.present(
				securityInfo: SDKSecurityInfo(state: .local, derCertificates: []),
				in: hostWindow,
				allowHiddenWindow: true
			) == .unavailableNoCertificates
		)
		precondition(
			presenter.present(
				securityInfo: SDKSecurityInfo(state: .secure, derCertificates: [Data([0x01, 0x02, 0x03])]),
				in: hostWindow,
				allowHiddenWindow: true
			) == .unavailableNoCertificates
		)
		precondition(presentedCertCounts.isEmpty)

		// 2. Hidden window without allowHiddenWindow returns .windowNotVisible.
		let validInfo = SDKSecurityInfo(
			state: .secure,
			subjectName: "test.riarc.invalid",
			issuerName: "test.riarc.invalid",
			derCertificates: [validTestCertificateDER]
		)
		precondition(validInfo.makeSecCertificates().count == 1, "valid test DER must decode into one SecCertificate")
		precondition(
			presenter.present(securityInfo: validInfo, in: hostWindow, allowHiddenWindow: false) == .windowNotVisible
		)
		precondition(presentedCertCounts.isEmpty)

		// 3. Valid presentation dismisses popovers first, schedules sheet asynchronously, blocks overlapping sheets, and cleans up on sheet end.
		var dismissedPopovers = 0
		var completed = 0
		var scheduledBlocks: [() -> Void] = []
		let result = presenter.present(
			securityInfo: validInfo,
			in: hostWindow,
			allowHiddenWindow: true,
			dismissPopovers: { dismissedPopovers += 1 },
			scheduleAfterPopoverDismiss: { scheduledBlocks.append($0) },
			onComplete: { completed += 1 }
		)
		precondition(result == .presented(certificateCount: 1))
		precondition(dismissedPopovers == 1, "presenter must dismiss popovers before beginning sheet")
		precondition(presentedCertCounts.isEmpty && scheduledBlocks.count == 1,
		             "presenter must defer sheet presentation asynchronously after dismissPopovers without private popover window walking")
		precondition(presenter.isPresentingSheet)

		// Second overlapping presentation is rejected cleanly even before async sheet starts.
		let overlap = presenter.present(
			securityInfo: validInfo,
			in: hostWindow,
			allowHiddenWindow: true
		)
		precondition(overlap == .alreadyPresenting)
		precondition(presentedCertCounts.isEmpty)

		// Running scheduled block presents sheet; ending sheet resets presenting state and triggers completion.
		scheduledBlocks.removeFirst()()
		precondition(presentedCertCounts == [1])
		pendingFinish?()
		precondition(!presenter.isPresentingSheet)
		precondition(completed == 1)
	}

	// MARK: - 4. Coordinator Security Panel, Developer Mode & History Preview Integration

	private static func testCoordinatorCertificatePresentationAndHooks() {
		let certDER = validTestCertificateDER
		SiteControlsNavMockSDK.reset(certDER: certDER)
		var api = SiteControlsNavMockSDK.makeAPI()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
			SiteControlsNavMockSDK.emitProfileReady(profile: profileHandle)

			coordinator.openHistoryURL("https://test.riarc.invalid/docs")
			let tabHandle = coordinator.liveHandle(for: coordinator.activeItem!.id)!
			precondition(coordinator.state.activeAttachedHandle == tabHandle)

			// Authoritative security info populates snapshot lazily when Site Controls opens.
			coordinator.sidebarRefreshSiteControls()
			precondition(coordinator.sidebarView.model.snapshot.activeSecurityInfo?.state == .secure)
			precondition(coordinator.sidebarView.model.snapshot.activeSecurityInfo?.hasCertificateChain == true)

			// Presenting via custom presenter dismisses popovers and passes decoded SecCertificate chain.
			let initialDismissToken = coordinator.sidebarView.model.popoverDismissToken
			var presentedCount = 0
			let testPresenter = CertificatePanelPresenter { _, certs, finish in
				presentedCount = certs.count
				finish()
			}
			let presentResult = coordinator.presentCertificatePanel(
				for: coordinator.activeTabSecurityInfo(),
				presenter: testPresenter
			)
			precondition(presentResult == .presented(certificateCount: 1))
			var drained = false
			DispatchQueue.main.async { drained = true }
			let drainDeadline = Date(timeIntervalSinceNow: 2.0)
			while !drained && Date() < drainDeadline {
				RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
			}
			precondition(drained, "Main queue failed to drain after presentCertificatePanel")
			precondition(
				presentedCount == 1,
				"expected presentedCount == 1, got \(presentedCount), isPresenting=\(testPresenter.isPresentingSheet)"
			)
			precondition(
				coordinator.sidebarView.model.popoverDismissToken == initialDismissToken + 1,
				"presenting certificate panel must dismiss active sidebar popovers"
			)

			// Local/HTTP page without certs handles cleanly with .unavailableNoCertificates.
			SiteControlsNavMockSDK.securityState = RI_SECURITY_STATE_LOCAL
			SiteControlsNavMockSDK.includeCertificate = false
			coordinator.refresh()
			let noCertResult = coordinator.presentCertificatePanel(
				for: coordinator.activeTabSecurityInfo(),
				presenter: testPresenter
			)
			precondition(noCertResult == .unavailableNoCertificates)

			// Developer Mode toggles cleanly through model.toggleDeveloperMode().
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)

			// Settings "More" URL opens chrome://settings/content cleanly.
			let countBefore = SiteControlsNavMockSDK.createdTabURLs.count
			coordinator.sidebarView.model.openHistoryURL(SidebarSiteControlsView.allContentSettingsURL)
			precondition(SiteControlsNavMockSDK.createdTabURLs.count == countBefore + 1)
			precondition(SiteControlsNavMockSDK.createdTabURLs.last == "chrome://settings/content")

			// Coordinator immediate navigation preview resolves back/forward entries.
			let immediateBack = coordinator.immediateNavigationHistoryPreview(for: .back)
			precondition(immediateBack?.index == 1 && immediateBack?.title == "Docs Home")
			let immediateForward = coordinator.immediateNavigationHistoryPreview(for: .forward)
			precondition(immediateForward?.index == 3 && immediateForward?.title == "Release Notes")
		}
	}

	// MARK: - 5. Back/Forward Floating Hover Preview Layout & Panel Lifecycle

	private static func testNavigationHistoryPreviewLayoutAndPanelLifecycle() {
		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let panelSize = NSSize(
			width: 220 + NavigationHistoryPreviewLayout.shadowPadding * 2,
			height: 46 + NavigationHistoryPreviewLayout.shadowPadding * 2
		)

		// Centered directly below Back button.
		let anchorMid = NSRect(x: 180, y: 820, width: 24, height: 24)
		let centered = NavigationHistoryPreviewLayout.panelGeometry(
			anchorRectInScreen: anchorMid,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		let contentWidth = panelSize.width - NavigationHistoryPreviewLayout.shadowPadding * 2
		let contentHeight = panelSize.height - NavigationHistoryPreviewLayout.shadowPadding * 2
		let contentOriginX = centered.origin.x + NavigationHistoryPreviewLayout.shadowPadding
		let contentOriginY = centered.origin.y + NavigationHistoryPreviewLayout.shadowPadding
		precondition(
			abs((contentOriginX + contentWidth / 2) - anchorMid.midX) <= 1.0,
			"preview card must center horizontally beneath the Back/Forward button"
		)
		precondition(
			abs((contentOriginY + contentHeight) - (anchorMid.minY - NavigationHistoryPreviewLayout.buttonGapY)) <= 1.0,
			"preview card must sit directly below the Back/Forward button"
		)
		precondition(abs(centered.arrowCenterX - contentWidth / 2) <= 1.0)
		precondition(centered.arrowEdge == .top, "Preview positioned below button must point arrow upward from top edge")

		// Near bottom screen edge: card flips above button and arrow flips to bottom edge.
		let anchorBottomEdge = NSRect(x: 180, y: 20, width: 24, height: 24)
		let flippedAbove = NavigationHistoryPreviewLayout.panelGeometry(
			anchorRectInScreen: anchorBottomEdge,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		let aboveContentY = flippedAbove.origin.y + NavigationHistoryPreviewLayout.shadowPadding
		precondition(aboveContentY >= anchorBottomEdge.maxY + NavigationHistoryPreviewLayout.buttonGapY - 1.0,
		             "Preview near bottom edge must flip above the button")
		precondition(flippedAbove.arrowEdge == .bottom,
		             "Preview positioned above the button must flip its bubble arrow to the bottom edge")

		let shapeRect = CGRect(x: 0, y: 0, width: 200, height: 50)
		let topArrowBounds = NavigationHistoryPreviewBubbleShape(
			cornerRadius: NavigationHistoryPreviewLayout.cardCornerRadius,
			arrowWidth: NavigationHistoryPreviewLayout.arrowWidth,
			arrowHeight: NavigationHistoryPreviewLayout.arrowHeight,
			arrowCenterX: 100,
			arrowEdge: .top
		).path(in: shapeRect).boundingRect
		let bottomArrowBounds = NavigationHistoryPreviewBubbleShape(
			cornerRadius: NavigationHistoryPreviewLayout.cardCornerRadius,
			arrowWidth: NavigationHistoryPreviewLayout.arrowWidth,
			arrowHeight: NavigationHistoryPreviewLayout.arrowHeight,
			arrowCenterX: 100,
			arrowEdge: .bottom
		).path(in: shapeRect).boundingRect
		precondition(abs(topArrowBounds.minY - 0) <= 0.5 && abs(topArrowBounds.maxY - 50) <= 0.5)
		precondition(abs(bottomArrowBounds.minY - 0) <= 0.5 && abs(bottomArrowBounds.maxY - 50) <= 0.5)

		// Near left screen edge: card clamps inside safe bounds while arrow tracks button center.
		let anchorLeftEdge = NSRect(x: 20, y: 820, width: 24, height: 24)
		let clampedLeft = NavigationHistoryPreviewLayout.panelGeometry(
			anchorRectInScreen: anchorLeftEdge,
			panelSize: panelSize,
			visibleScreenFrame: screen
		)
		let leftContentX = clampedLeft.origin.x + NavigationHistoryPreviewLayout.shadowPadding
		precondition(leftContentX >= screen.minX + 8, "preview card must clamp within left screen margin")
		precondition(
			abs((leftContentX + clampedLeft.arrowCenterX) - anchorLeftEdge.midX) <= 1.5,
			"upward pointer arrow must still point at the button center when card is clamped"
		)

		// Live non-activating NSPanel presentation and dismissal.
		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 100, y: 100, width: 600, height: 400),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let anchorView = NSView(frame: NSRect(x: 150, y: 340, width: 24, height: 24))
		window.contentView?.addSubview(anchorView)

		let controller = NavigationHistoryPreviewController()
		let ownerID = UUID()
		let entry = NavigationHistoryPreviewEntry(
			index: 1,
			title: "Chrome Web Store - Extensions",
			url: "https://chromewebstore.google.com/",
			favicon: nil
		)

		controller.scheduleShow(
			ownerID: ownerID,
			entry: entry,
			anchorView: anchorView,
			isDark: false,
			delay: 0
		)
		precondition(controller.isVisible)
		precondition(controller.activeEntry == entry)
		guard let panel = controller.activePanel else {
			preconditionFailure("expected active NavigationHistoryPreviewPanel")
		}
		precondition(!panel.canBecomeKey && !panel.canBecomeMain, "history preview panel must be non-activating")
		precondition(!panel.ignoresMouseEvents, "history list popover panel must accept pointer hover, scrolling, and row clicks")
		precondition(
			(window.childWindows ?? []).contains(where: { $0 === panel }),
			"history preview panel must attach above its parent window"
		)
		precondition(panel.styleMask.contains(.nonactivatingPanel))

		// Different ownerID cancel must not dismiss active preview.
		controller.cancelOrHide(ownerID: UUID())
		precondition(controller.isVisible)

		// Matching ownerID hover exit dismisses cleanly.
		controller.cancelOrHide(ownerID: ownerID)
		precondition(!controller.isVisible && controller.activePanel == nil && controller.activeEntry == nil)

		// Window resign key notification dismisses cleanly.
		controller.scheduleShow(
			ownerID: ownerID,
			entry: entry,
			anchorView: anchorView,
			isDark: true,
			delay: 0
		)
		precondition(controller.isVisible)
		NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
		precondition(!controller.isVisible, "window resign key must dismiss navigation history preview")

		// Multi-entry Arc history list popover: opaque card surface, async favicon resolution, pointer handoff, click-to-jump, and scroll cap.
		precondition(
			NavigationHistoryPreviewLayout.opaqueCardSurfaceColor(isDark: true).alphaComponent == 1.0
				&& NavigationHistoryPreviewLayout.opaqueCardSurfaceColor(isDark: false).alphaComponent == 1.0,
			"Back/Forward history popover card must be strictly opaque with zero see-through bleed"
		)

		let syncFavicon = NSImage(size: NSSize(width: 16, height: 16))
		let asyncFavicon = NSImage(size: NSSize(width: 16, height: 16))
		let multiEntries = [
			NavigationHistoryPreviewEntry(index: 3, title: "Docs Overview", url: "https://docs.example/overview", favicon: syncFavicon),
			NavigationHistoryPreviewEntry(index: 2, title: "API Reference", url: "https://api.example/reference", favicon: nil),
			NavigationHistoryPreviewEntry(index: 1, title: "API Changelog", url: "https://api.example/reference", favicon: nil),
			NavigationHistoryPreviewEntry(index: 0, title: "Fallback Globe Page", url: "https://nofav.example/", favicon: nil),
		]
		var asyncRequestedURLs: [String] = []
		var pendingAsyncCompletions: [String: (NSImage?) -> Void] = [:]
		var jumpedIndices: [Int] = []

		controller.scheduleShow(
			ownerID: ownerID,
			entries: multiEntries,
			anchorView: anchorView,
			isDark: true,
			delay: 0,
			pinnedUntilExplicitDismiss: false,
			faviconAsyncProvider: { url, completion in
				asyncRequestedURLs.append(url)
				pendingAsyncCompletions[url] = completion
			},
			onSelectIndex: { index in
				jumpedIndices.append(index)
			}
		)
		precondition(controller.isVisible && controller.activeEntries.count == 4,
		             "multi-entry popover must present all 4 back/forward entries")
		precondition(controller.resolvedFavicon(for: multiEntries[0]) === syncFavicon,
		             "sync cached favicon must be immediately available")
		precondition(controller.resolvedFavicon(for: multiEntries[1]) == nil,
		             "uncached entry must start with nil (globe fallback) before async lookup finishes")
		precondition(
			asyncRequestedURLs.filter { $0 == "https://api.example/reference" }.count == 1,
			"async favicon lookup must deduplicate duplicate canonical URLs across history entries"
		)
		pendingAsyncCompletions["https://api.example/reference"]?(asyncFavicon)
		precondition(
			controller.resolvedFavicon(for: multiEntries[1]) === asyncFavicon
				&& controller.resolvedFavicon(for: multiEntries[2]) === asyncFavicon,
			"async Chromium favicon resolution must populate matching history rows"
		)
		precondition(controller.resolvedFavicon(for: multiEntries[3]) == nil,
		             "entries with no favicon must retain globe fallback")

		// Scrollable cap when entries exceed maxVisibleRows.
		let singleMetrics = NavigationHistoryPreviewLayout.cardMetrics(for: [multiEntries[0]])
		let fourMetrics = NavigationHistoryPreviewLayout.cardMetrics(for: multiEntries)
		let fifteenEntries = (0..<15).map { idx in
			NavigationHistoryPreviewEntry(index: idx, title: "Page \(idx)", url: "https://p\(idx).example/", favicon: nil)
		}
		let fifteenMetrics = NavigationHistoryPreviewLayout.cardMetrics(for: fifteenEntries)
		precondition(fourMetrics.cardSize.height > singleMetrics.cardSize.height && !fourMetrics.isScrollable)
		precondition(fifteenMetrics.isScrollable && fifteenMetrics.listViewportHeight == NavigationHistoryPreviewLayout.maxListViewportHeight,
		             "long history stacks must cap viewport height and enable scrolling")

		// Pointer handoff: leaving the Back/Forward button starts grace period; entering the popover keeps it open.
		controller.anchorDidExit(ownerID: ownerID, graceDelay: 0.05)
		precondition(controller.isVisible && !controller.isAnchorHovered,
		             "exiting anchor must keep popover open during pointer handoff grace window")
		controller.popoverDidEnter()
		precondition(controller.isPopoverHovered)
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
		precondition(controller.isVisible,
		             "entering the popover during grace window must cancel dismissal and keep list open")

		// Leaving the popover dismisses cleanly after grace period.
		controller.popoverDidExit(graceDelay: 0)
		precondition(!controller.isVisible && controller.activeEntries.isEmpty,
		             "exiting popover while anchor is not hovered must dismiss cleanly")

		// Stale async favicon callback after dismissal is ignored safely.
		pendingAsyncCompletions["https://nofav.example/"]?(asyncFavicon)
		precondition(!controller.isVisible)

		// Click-to-jump navigation invokes onSelectIndex and dismisses popover immediately.
		controller.scheduleShow(
			ownerID: ownerID,
			entries: multiEntries,
			anchorView: anchorView,
			isDark: true,
			delay: 0,
			pinnedUntilExplicitDismiss: true,
			faviconAsyncProvider: nil,
			onSelectIndex: { index in
				jumpedIndices.append(index)
			}
		)
		controller.anchorDidExit(ownerID: ownerID, graceDelay: 0)
		precondition(controller.isVisible,
		             "right-click / long-press pinned popover must stay open even after anchor exit")
		controller.selectEntry(atHistoryIndex: 1)
		precondition(jumpedIndices == [1] && !controller.isVisible,
		             "clicking a history entry must jump to that history index and dismiss popover")

		// NavigationHistoryButtonNSView right-click / long-press opens shared multi-entry popover.
		let backButton = NavigationHistoryButtonNSView(direction: .back)
		backButton.frame = NSRect(x: 100, y: 340, width: 24, height: 24)
		window.contentView?.addSubview(backButton)
		backButton.isEnabled = true
		backButton.isDarkSurface = true
		backButton.navigationStackProvider = {
			SDKNavigationStack(
				currentIndex: 2,
				entries: [
					SDKNavigationEntry(index: 0, title: "First", url: "https://first.example/"),
					SDKNavigationEntry(index: 1, title: "Second", url: "https://second.example/"),
					SDKNavigationEntry(index: 2, title: "Current", url: "https://current.example/"),
				]
			)
		}
		var buttonJumped: [Int] = []
		backButton.onSelectHistoryIndex = { buttonJumped.append($0) }
		defer { NavigationHistoryPreviewController.shared.hideImmediately() }
		precondition(backButton.presentHistoryMenu(),
		             "presentHistoryMenu must open Arc multi-entry history list popover")
		precondition(
			NavigationHistoryPreviewController.shared.isVisible
				&& NavigationHistoryPreviewController.shared.activeEntries.map(\.index) == [1, 0],
			"Back button popover must list all back entries in reverse chronological order"
		)
		NavigationHistoryPreviewController.shared.selectEntry(atHistoryIndex: 0)
		precondition(buttonJumped == [0] && !NavigationHistoryPreviewController.shared.isVisible)
	}

	// MARK: - 6. Full Back/Forward History Stack Menu & Index Jump

	private static func testNavigationHistoryMenuBuilderAndIndexJump() {
		let stack = SDKNavigationStack(
			currentIndex: 2,
			entries: [
				SDKNavigationEntry(index: 0, title: "Google", url: "https://www.google.com/"),
				SDKNavigationEntry(index: 1, title: "", url: "https://www.swift.org/documentation"),
				SDKNavigationEntry(index: 2, title: "Current Page", url: "https://riarc.dev/"),
				SDKNavigationEntry(index: 3, title: "Forward One", url: "https://riarc.dev/next"),
				SDKNavigationEntry(index: 4, title: "Forward Two", url: "https://riarc.dev/final")
			]
		)

		// Empty stack produces nil menu and nil immediate entry.
		precondition(NavigationHistoryMenuBuilder.immediateEntry(for: .back, in: .empty) == nil)
		precondition(NavigationHistoryMenuBuilder.immediateEntry(for: .forward, in: .empty) == nil)
		precondition(
			NavigationHistoryMenuBuilder.buildMenu(
				direction: .back,
				stack: .empty,
				faviconProvider: { _ in nil },
				onSelectIndex: { _ in }
			) == nil
		)

		let sampleIcon = NSImage(size: NSSize(width: 16, height: 16))
		var jumpedIndices: [Int] = []

		// Back menu lists most-recent-first: index 1 ("swift.org") then index 0 ("Google").
		guard let backMenu = NavigationHistoryMenuBuilder.buildMenu(
			direction: .back,
			stack: stack,
			faviconProvider: { url in url.contains("google") ? sampleIcon : nil },
			onSelectIndex: { jumpedIndices.append($0) }
		) else {
			preconditionFailure("expected back history menu")
		}
		precondition(backMenu.items.count == 2)
		precondition(backMenu.items[0].title == "swift.org" && backMenu.items[0].tag == 1)
		precondition(backMenu.items[1].title == "Google" && backMenu.items[1].tag == 0)
		precondition(backMenu.items[0].image != nil && backMenu.items[1].image != nil)
		precondition(backMenu.items[1].image?.isTemplate == false, "favicon menu icon must preserve full color")
		precondition(backMenu.items[0].image?.isTemplate == true, "fallback globe icon must be template")

		// Triggering menu item invokes onSelectIndex with exact entry index.
		backMenu.performActionForItem(at: 1)
		precondition(jumpedIndices == [0], "selecting older back history item must jump directly to its index")

		// Forward menu lists nearest-first: index 3 then index 4.
		guard let forwardMenu = NavigationHistoryMenuBuilder.buildMenu(
			direction: .forward,
			stack: stack,
			faviconProvider: { _ in nil },
			onSelectIndex: { jumpedIndices.append($0) }
		) else {
			preconditionFailure("expected forward history menu")
		}
		precondition(forwardMenu.items.map(\.title) == ["Forward One", "Forward Two"])
		precondition(forwardMenu.items.map(\.tag) == [3, 4])
		forwardMenu.performActionForItem(at: 1)
		precondition(jumpedIndices == [0, 4])
	}

	// MARK: - 7. Developer Mode Reload Dropdown Menu

	private static func testDeveloperReloadMenuBuilderAndActions() {
		var reloadCount = 0
		var hardReloadCount = 0
		var clearCacheReloadCount = 0

		let menu = DeveloperReloadMenuBuilder.buildMenu(
			enabled: true,
			onReload: { reloadCount += 1 },
			onHardReload: { hardReloadCount += 1 },
			onEmptyCacheAndHardReload: { clearCacheReloadCount += 1 }
		)
		precondition(menu.items.count == 3)
		precondition(menu.items[0].title == "Reload")
		precondition(menu.items[0].keyEquivalent == "r" && menu.items[0].keyEquivalentModifierMask == [.command])
		precondition(menu.items[1].title == "Hard Reload")
		precondition(menu.items[1].keyEquivalent == "R" && menu.items[1].keyEquivalentModifierMask == [.command, .shift])
		precondition(menu.items[2].title == "Clear Cache & Reload")
		precondition(menu.items[2].keyEquivalent.isEmpty && menu.items[2].keyEquivalentModifierMask.isEmpty)

		menu.performActionForItem(at: 0)
		menu.performActionForItem(at: 1)
		menu.performActionForItem(at: 2)
		precondition(reloadCount == 1 && hardReloadCount == 1 && clearCacheReloadCount == 1)

		let disabledMenu = DeveloperReloadMenuBuilder.buildMenu(
			enabled: false,
			onReload: {},
			onHardReload: {},
			onEmptyCacheAndHardReload: {}
		)
		precondition(disabledMenu.items.allSatisfy { !$0.isEnabled })
	}
}

private enum SiteControlsNavMockSDK {
	static var certDER = Data()
	static var securityState: ri_security_state = RI_SECURITY_STATE_SECURE
	static var includeCertificate = true
	static var eventCallback: ri_event_callback?
	static var eventContext: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 800
	static var createdTabURLs: [String] = []
	static var navJumps: [(tab: ri_handle, index: Int32)] = []

	static func reset(certDER: Data) {
		self.certDER = certDER
		self.securityState = RI_SECURITY_STATE_SECURE
		self.includeCertificate = true
		self.eventCallback = nil
		self.eventContext = nil
		self.nextHandle = 800
		self.createdTabURLs = []
		self.navJumps = []
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.get_info = { info in
			guard let info else { return RI_INVALID_ARGUMENT }
			info.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			info.pointee.api_version = RI_API_VERSION_2
			info.pointee.capabilities =
				UInt64(RI_CAP_DEVTOOLS_PANELS)
				| UInt64(RI_CAP_PAGE_CAPTURE)
				| UInt64(RI_CAP_SECURITY_INFO)
				| UInt64(RI_CAP_NAVIGATION_STACK)
			return RI_OK
		}
		api.set_event_callback = { cb, ctx in
			SiteControlsNavMockSDK.eventCallback = cb
			SiteControlsNavMockSDK.eventContext = ctx
			return RI_OK
		}
		api.profile_open = { _, outProfile in
			SiteControlsNavMockSDK.nextHandle += 1
			outProfile?.pointee = SiteControlsNavMockSDK.nextHandle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outSession in
			SiteControlsNavMockSDK.nextHandle += 1
			outSession?.pointee = SiteControlsNavMockSDK.nextHandle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.omnibar_cancel = { _ in RI_OK }
		api.tab_create = { _, urlPtr, outTab in
			SiteControlsNavMockSDK.nextHandle += 1
			if let urlPtr {
				SiteControlsNavMockSDK.createdTabURLs.append(String(cString: urlPtr))
			}
			outTab?.pointee = SiteControlsNavMockSDK.nextHandle
			return RI_OK
		}
		api.tab_close = { _ in RI_OK }
		api.tab_attach = { _, _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_set_visible = { _, _ in RI_OK }
		api.tab_focus = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		api.tab_reload = { _, _ in RI_OK }
		api.tab_get_security_info = { _, callback, context in
			guard let callback else { return RI_INVALID_ARGUMENT }
			var subject = Array("test.riarc.invalid\0".utf8)
			var issuer = Array("test.riarc.invalid\0".utf8)
			var derBytes = Array(SiteControlsNavMockSDK.certDER)
			subject.withUnsafeMutableBufferPointer { subjBuf in
				issuer.withUnsafeMutableBufferPointer { issBuf in
					derBytes.withUnsafeMutableBufferPointer { derBuf in
						let certs: [ri_der_certificate] = SiteControlsNavMockSDK.includeCertificate
							? [ri_der_certificate(der: derBuf.baseAddress, der_size: derBuf.count)]
							: []
						certs.withUnsafeBufferPointer { certsBuf in
							var info = ri_security_info()
							info.struct_size = UInt32(MemoryLayout<ri_security_info>.size)
							info.state = SiteControlsNavMockSDK.securityState
							info.subject_name = UnsafePointer<CChar>(OpaquePointer(subjBuf.baseAddress))
							info.issuer_name = UnsafePointer<CChar>(OpaquePointer(issBuf.baseAddress))
							info.certificates = certsBuf.isEmpty ? nil : certsBuf.baseAddress
							info.cert_count = certsBuf.count
							callback(context, &info)
						}
					}
				}
			}
			return RI_OK
		}
		api.tab_get_navigation_stack = { _, callback, context in
			guard let callback else { return RI_INVALID_ARGUMENT }
			var t0 = Array("Start\0".utf8)
			var u0 = Array("https://example.com/\0".utf8)
			var t1 = Array("Docs Home\0".utf8)
			var u1 = Array("https://test.riarc.invalid/\0".utf8)
			var t2 = Array("Current\0".utf8)
			var u2 = Array("https://test.riarc.invalid/docs\0".utf8)
			var t3 = Array("Release Notes\0".utf8)
			var u3 = Array("https://test.riarc.invalid/releases\0".utf8)
			t0.withUnsafeMutableBufferPointer { t0b in
				u0.withUnsafeMutableBufferPointer { u0b in
					t1.withUnsafeMutableBufferPointer { t1b in
						u1.withUnsafeMutableBufferPointer { u1b in
							t2.withUnsafeMutableBufferPointer { t2b in
								u2.withUnsafeMutableBufferPointer { u2b in
									t3.withUnsafeMutableBufferPointer { t3b in
										u3.withUnsafeMutableBufferPointer { u3b in
											let entries = [
												ri_navigation_entry(
													index: 0,
													title: UnsafePointer<CChar>(OpaquePointer(t0b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u0b.baseAddress))
												),
												ri_navigation_entry(
													index: 1,
													title: UnsafePointer<CChar>(OpaquePointer(t1b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u1b.baseAddress))
												),
												ri_navigation_entry(
													index: 2,
													title: UnsafePointer<CChar>(OpaquePointer(t2b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u2b.baseAddress))
												),
												ri_navigation_entry(
													index: 3,
													title: UnsafePointer<CChar>(OpaquePointer(t3b.baseAddress)),
													url: UnsafePointer<CChar>(OpaquePointer(u3b.baseAddress))
												)
											]
											entries.withUnsafeBufferPointer { buf in
												var stack = ri_navigation_stack()
												stack.struct_size = UInt32(MemoryLayout<ri_navigation_stack>.size)
												stack.current_index = 2
												stack.entries = buf.baseAddress
												stack.entry_count = buf.count
												callback(context, &stack)
											}
										}
									}
								}
							}
						}
					}
				}
			}
			return RI_OK
		}
		api.tab_go_to_navigation_index = { tab, index in
			SiteControlsNavMockSDK.navJumps.append((tab: tab, index: index))
			return RI_OK
		}
		return api
	}
}
