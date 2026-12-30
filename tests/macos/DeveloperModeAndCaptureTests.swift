import AppKit
import Foundation

enum DeveloperModeAndCaptureTests {
	static func runAll() {
		testDeveloperModeScopeAndSidebarChrome()
		testDeveloperModeTopBarActionsAndFourWaySplits()
		testDeveloperModeTopBarSecurityLocalhostClickActionsAndDevToolsState()
		testNativeCapturePortionFullPageAndPortraitSuite()
		testCaptureBackgroundIOAndLazyPasteboardProvider()
		testPortraitCaptureComposerBackdrops()
		testPortraitCaptureCacheGenerationGuard()
		testDeveloperModeBarStaysDetachedAfterCreateSpaceBackdropDuringHTML5Fullscreen()
		testContextMenuAnchorsToInspectedViewportInUndockedDeviceMode()
	}

	private static let allCaptureCapabilities: UInt64 =
		UInt64(RI_CAP_DEVTOOLS_PANELS)
		| UInt64(RI_CAP_PAGE_CAPTURE)
		| UInt64(RI_CAP_SECURITY_INFO)
		| UInt64(RI_CAP_NAVIGATION_STACK)

	private static func makeSamplePNG(width: Int = 24, height: Int = 36, color: NSColor = .systemBlue) -> Data {
		let bitmap = NSBitmapImageRep(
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
		let resolved = BrowserAppearance.resolveDeviceRGB(color)
		for x in 0..<width {
			for y in 0..<height {
				bitmap.setColor(resolved, atX: x, y: y)
			}
		}
		return bitmap.representation(using: .png, properties: [:])!
	}

	private static func makeHost(defaultSecurityState: SDKSecurityState = .secure) -> TestSDKHost {
		let host = TestSDKHost(capabilities: allCaptureCapabilities, initialHandle: 500)
		host.onTabGetSecurityInfo = { _, callback, context in
			guard let callback else { return RI_INVALID_ARGUMENT }
			TestSDKHostMarshaling.withCSecurityInfo(SDKSecurityInfo(state: defaultSecurityState)) {
				callback(context, $0)
			}
			return RI_OK
		}
		return host
	}

	private static func drainMainQueue() {
		var drained = false
		DispatchQueue.main.async {
			drained = true
		}
		let deadline = Date(timeIntervalSinceNow: 2.0)
		while !drained && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
		}
		precondition(drained, "Main queue failed to drain within timeout")
	}

	private static func flushCaptureIO(_ controller: DeveloperModeAndCaptureController) {
		controller.waitForPendingIO()
		drainMainQueue()
	}

	private static func testDeveloperModeScopeAndSidebarChrome() {
		// 1. Sidebar active-tab domain subtitle & expanded row height helpers.
		precondition(SidebarTabRowView.developerModeDomainSubtitle(for: "https://www.google.com/search?q=arc") == "google.com")
		precondition(SidebarTabRowView.developerModeDomainSubtitle(for: "http://localhost:3000/app") == "localhost:3000")
		precondition(SidebarTabRowView.developerModeDomainSubtitle(for: "https://riarc.dev:443/docs") == "riarc.dev")
		precondition(SidebarTabRowView.developerModeDomainSubtitle(for: "about:blank") == nil)
		precondition(SidebarTabRowView.developerModeDomainSubtitle(for: "") == nil)

		precondition(
			SidebarTabRowView.resolvedRowHeight(
				showsDeveloperModeChrome: true,
				developerModeSubtitle: "google.com"
			) == 44,
			"Developer Mode active tab row with domain subtitle must expand to 44pt"
		)
		precondition(
			SidebarTabRowView.resolvedRowHeight(
				showsDeveloperModeChrome: false,
				developerModeSubtitle: nil
			) == SidebarAppearance.rowHeight,
			"Disabling Developer Mode must revert row height to standard SidebarAppearance.rowHeight"
		)

		// 2. Per-site origin scope + per-tab fallback for non-HTTP tabs.
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1100, height: 740)
			coordinator.layout.layoutSubtreeIfNeeded()
			host.emitProfileReady(coordinator.profileHandle(for: coordinator.activeProfile!.id)!)

			coordinator.openHistoryURL("https://www.google.com/search?q=1")
			let googleTab1 = coordinator.activeItem!
			coordinator.openHistoryURL("https://www.google.com/maps")
			let googleTab2 = coordinator.activeItem!
			coordinator.openHistoryURL("https://apple.com/mac")
			let appleTab = coordinator.activeItem!
			coordinator.openHistoryURL("about:blank")
			let blankTab1 = coordinator.activeItem!
			coordinator.openHistoryURL("about:blank")
			let blankTab2 = coordinator.activeItem!

			// Toggle Developer Mode ON for Google tab 1.
			coordinator.activateItem(googleTab1.id)
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			precondition(!coordinator.stageView.isDeveloperModeBarPresented)
			precondition(coordinator.stageView.developerModeBarOccupiedHeight == 0)

			coordinator.sidebarView.model.toggleDeveloperMode()
			coordinator.layout.layoutSubtreeIfNeeded()
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			precondition(coordinator.stageView.isDeveloperModeBarPresented)
			precondition(coordinator.stageView.developerModeBarOccupiedHeight == DeveloperModeTopBarView.barHeight)
			precondition(!coordinator.stageView.developerModeTopBarHostView.isHidden)
			precondition(
				abs(coordinator.stageView.webHostView.frame.height - (coordinator.stageView.bounds.height - DeveloperModeTopBarView.barHeight)) <= 0.5,
				"Web host view must resize cleanly beneath the Developer Mode top bar"
			)
			precondition(coordinator.stageView.developerModeTopBarModel.urlString == "https://www.google.com/search?q=1")
			precondition(coordinator.stageView.developerModeTopBarModel.securitySymbolName == "lock.fill")

			// Same origin on Google tab 2 inherits Developer Mode ON.
			coordinator.activateItem(googleTab2.id)
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			precondition(coordinator.stageView.developerModeTopBarModel.urlString == "https://www.google.com/maps")

			// Different site (apple.com) reverts cleanly to OFF.
			coordinator.activateItem(appleTab.id)
			coordinator.layout.layoutSubtreeIfNeeded()
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			precondition(!coordinator.stageView.isDeveloperModeBarPresented)
			precondition(coordinator.stageView.developerModeBarOccupiedHeight == 0)
			precondition(coordinator.stageView.developerModeTopBarHostView.isHidden)

			// Returning to Google restores Developer Mode ON; toggling OFF disables for that origin.
			coordinator.activateItem(googleTab1.id)
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.activateItem(googleTab2.id)
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)

			// Non-HTTP tabs fall back to per-tab scoping so blankTab1 does not leak to blankTab2.
			coordinator.activateItem(blankTab1.id)
			coordinator.sidebarView.model.toggleDeveloperMode()
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.activateItem(blankTab2.id)
			precondition(!coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
			coordinator.activateItem(blankTab1.id)
			precondition(coordinator.sidebarView.model.snapshot.isDeveloperModeEnabled)
		}
	}

	private static func testDeveloperModeTopBarActionsAndFourWaySplits() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				clipboard: clipboard
			)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()
			host.emitProfileReady(coordinator.profileHandle(for: coordinator.activeProfile!.id)!)

			coordinator.openHistoryURL("https://www.google.com/?utm_source=test")
			let baseTab = coordinator.activeItem!
			let baseHandle = coordinator.liveHandle(for: baseTab.id)!
			coordinator.sidebarView.model.toggleDeveloperMode()

			let topBar = coordinator.stageView.developerModeTopBarModel
			precondition(topBar.isPresented && topBar.canCreateSplit)

			// Copy Link, Console, Network, Inspect Element callbacks route cleanly.
			topBar.onCopyLink?()
			precondition(clipboard.copiedStrings.last == "https://www.google.com/")
			precondition(clipboard.string == "https://www.google.com/")

			topBar.onToggleConsole?()
			topBar.onToggleNetwork?()
			topBar.onInspectElement?()
			precondition(host.devtoolsActionCalls.contains { $0.tab == baseHandle && $0.action == RI_DEVTOOLS_ACTION_SHOW_CONSOLE })
			precondition(host.devtoolsActionCalls.contains { $0.tab == baseHandle && $0.action == RI_DEVTOOLS_ACTION_SHOW_NETWORK })
			precondition(host.devtoolsActionCalls.contains { $0.tab == baseHandle && $0.action == RI_DEVTOOLS_ACTION_INSPECT })

			// 4-way split options: verify exact orientation and slot order for all 4 directions!
			// 1) Add Right Split -> .horizontal, [anchor, newPane]
			topBar.onAddSplit?(.right)
			let rightGroup = coordinator.state.activeSplitGroup!
			let rightMembers = coordinator.state.splitMembers(for: rightGroup.id)
			precondition(rightGroup.orientation == .horizontal)
			precondition(rightMembers.count == 2 && rightMembers[0].id == baseTab.id)
			coordinator.unsplitGroup(rightGroup.id)
			coordinator.activateItem(baseTab.id)

			// 2) Add Left Split -> .horizontal, [newPane, anchor]
			topBar.onAddSplit?(.left)
			let leftGroup = coordinator.state.activeSplitGroup!
			let leftMembers = coordinator.state.splitMembers(for: leftGroup.id)
			precondition(leftGroup.orientation == .horizontal)
			precondition(leftMembers.count == 2 && leftMembers[1].id == baseTab.id)
			coordinator.unsplitGroup(leftGroup.id)
			coordinator.activateItem(baseTab.id)

			// 3) Add Top Split -> .vertical, [newPane, anchor]
			topBar.onAddSplit?(.top)
			let topGroup = coordinator.state.activeSplitGroup!
			let topMembers = coordinator.state.splitMembers(for: topGroup.id)
			precondition(topGroup.orientation == .vertical)
			precondition(topMembers.count == 2 && topMembers[1].id == baseTab.id)
			coordinator.unsplitGroup(topGroup.id)
			coordinator.activateItem(baseTab.id)

			// 4) Add Bottom Split -> .vertical, [anchor, newPane]
			topBar.onAddSplit?(.bottom)
			let bottomGroup = coordinator.state.activeSplitGroup!
			let bottomMembers = coordinator.state.splitMembers(for: bottomGroup.id)
			precondition(bottomGroup.orientation == .vertical)
			precondition(bottomMembers.count == 2 && bottomMembers[0].id == baseTab.id)

			// Verify split container fits beneath the Developer Mode top bar when Developer Mode is ON.
			coordinator.sidebarView.model.toggleDeveloperMode()
			coordinator.layout.layoutSubtreeIfNeeded()
			precondition(coordinator.stageView.isSplitMode)
			precondition(
				abs(coordinator.stageView.splitContainerView.frame.height - (coordinator.stageView.bounds.height - DeveloperModeTopBarView.barHeight)) <= 0.5,
				"Split container must sit cleanly below the Developer Mode top bar"
			)
		}
	}

	private static func testDeveloperModeTopBarSecurityLocalhostClickActionsAndDevToolsState() {
		let host = makeHost(defaultSecurityState: .local)
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1100, height: 740)
			coordinator.layout.layoutSubtreeIfNeeded()
			host.emitProfileReady(coordinator.profileHandle(for: coordinator.activeProfile!.id)!)

			// 1. http://localhost shows Local (doc.text, not orange warning triangle) via shared SiteSecurityPresentation.resolve.
			coordinator.openHistoryURL("http://localhost:3000/app")
			coordinator.sidebarView.model.toggleDeveloperMode()
			let topBar = coordinator.stageView.developerModeTopBarModel
			precondition(topBar.isPresented)
			precondition(topBar.securityPresentation.label == "Local")
			precondition(topBar.securitySymbolName == "doc.text", "http://localhost must use Local doc.text icon, not warning triangle")
			precondition(!topBar.isSecurityWarning, "http://localhost must not display a security warning")

			// Nil securityInfo fallback also resolves http://localhost cleanly as Local.
			topBar.securityInfo = nil
			precondition(topBar.securityPresentation.label == "Local" && !topBar.isSecurityWarning)

			// Non-loopback plain HTTP still shows Not Secure warning.
			topBar.urlString = "http://plain.example/"
			precondition(topBar.securityPresentation.label == "Not Secure" && topBar.isSecurityWarning)
			coordinator.refresh()

			// 2. Clicking URL opens inline URL bar when sidebar is visible, or Command Bar when sidebar is hidden.
			precondition(coordinator.layout.inlineURLBar.isHidden)
			topBar.onEditURL?()
			precondition(!coordinator.layout.inlineURLBar.isHidden, "Clicking Developer Mode URL must open inline URL bar when sidebar is visible")
			coordinator.layout.inlineURLBar.dismiss()

			coordinator.perform(.toggleSidebar)
			precondition(!coordinator.layout.presentation.visible)
			topBar.onEditURL?()
			precondition(!coordinator.layout.commandBar.isHidden, "Clicking Developer Mode URL with hidden sidebar must open Command Bar edit location")
			coordinator.layout.commandBar.dismiss()
			coordinator.perform(.toggleSidebar)

			// 3. Clicking lock opens Site Control Center popover and Escape dismisses it.
			precondition(topBar.sidebarModel === coordinator.sidebarView.model)
			topBar.isSiteControlsPopoverPresented = true
			topBar.onOpenSiteControls?()
			precondition(topBar.isSiteControlsPopoverPresented)
			precondition(coordinator.handleEscapeKey(), "Escape must dismiss Developer Mode Site Controls popover")
			precondition(!topBar.isSiteControlsPopoverPresented)

			// 4. DevTools open/panel state tracks SDK updates cleanly without persistent button fills.
			let tabHandle = coordinator.state.activeAttachedHandle!
			let profileHandle = coordinator.profileHandle(for: coordinator.activeProfile!.id)!
			precondition(!topBar.isDevToolsOpen && topBar.activeDevToolsPanel == nil)

			host.devToolsOpenTabs.insert(tabHandle)
			var openState = ri_devtools_state()
			openState.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
			openState.is_open = 1
			openState.is_docked = 1
			openState.dock_side = RI_DEVTOOLS_DOCK_RIGHT
			withUnsafePointer(to: &openState) { dtPtr in
				host.emitEvent { event in
					event.type = RI_DEVTOOLS_STATE_CHANGED
					event.profile = profileHandle
					event.tab = tabHandle
					event.boolean_flag = 1
					event.devtools = dtPtr
				}
			}
			precondition(topBar.isDevToolsOpen)

			topBar.onToggleNetwork?()
			precondition(topBar.isDevToolsOpen && topBar.activeDevToolsPanel == .network)

			topBar.onInspectElement?()
			precondition(topBar.isDevToolsOpen && topBar.activeDevToolsPanel == .inspect)

			topBar.onToggleConsole?()
			precondition(topBar.isDevToolsOpen && topBar.activeDevToolsPanel == .console)

			// Closing DevTools clears open state and active panel.
			host.devToolsOpenTabs.remove(tabHandle)
			var closedState = ri_devtools_state()
			closedState.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
			closedState.is_open = 0
			withUnsafePointer(to: &closedState) { dtPtr in
				host.emitEvent { event in
					event.type = RI_DEVTOOLS_STATE_CHANGED
					event.profile = profileHandle
					event.tab = tabHandle
					event.boolean_flag = 0
					event.devtools = dtPtr
				}
			}
			precondition(!topBar.isDevToolsOpen && topBar.activeDevToolsPanel == nil)
		}
	}

	private static func testNativeCapturePortionFullPageAndPortraitSuite() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let tempRoot = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-capture-tests-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: tempRoot) }

		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		var savedCaptures: [(data: Data, name: String)] = []
		var nextCaptureIndex = 0
		func completeNextCapture(pngData: Data, status: ri_status = RI_OK, width: Int32 = 24, height: Int32 = 36) {
			let pending = host.pendingCaptureCallbacks[nextCaptureIndex]
			nextCaptureIndex += 1
			host.completeCapture(pending, status: status, pngData: pngData, pixelWidth: width, pixelHeight: height)
		}

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false, clipboard: clipboard)
			defer { coordinator.stop() }
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
			coordinator.layout.layoutSubtreeIfNeeded()
			host.emitProfileReady(coordinator.profileHandle(for: coordinator.activeProfile!.id)!)

			let controller = coordinator.developerModeCaptureController
			controller.captureStagingDirectory = tempRoot
			controller.savePNGToDisk = { data, suggestedName, _, completion in
				savedCaptures.append((data: data, name: suggestedName))
				let outURL = tempRoot.appendingPathComponent("saved-\(suggestedName)")
				try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
				try? data.write(to: outURL)
				completion(outURL)
			}

			coordinator.openHistoryURL("https://www.google.com/")
			coordinator.layout.layoutSubtreeIfNeeded()
			let samplePNG = makeSamplePNG(width: 40, height: 60, color: .systemTeal)

			// 1. Capture Portion (Shift+Cmd+2) -> Escape cancels cleanly without calling SDK.
			coordinator.perform(.capturePortion)
			precondition(coordinator.stageView.isCaptureOverlayActive)
			precondition(coordinator.handleEscapeKey(), "Escape must cancel active portion capture overlay")
			precondition(!coordinator.stageView.isCaptureOverlayActive)
			precondition(host.capturePageCalls.isEmpty)

			// 2. Capture Portion drag selection converts AppKit bottom-left -> Chromium top-left DIP clipRect.
			coordinator.perform(.capturePortion)
			let overlay = coordinator.stageView.captureOverlayView
			let overlayHeight = overlay.bounds.height
			precondition(overlayHeight > 200)
			overlay.updateSelection(from: NSPoint(x: 40, y: 100), to: NSPoint(x: 240, y: 220))
			_ = overlay.commitSelection(targetViewportView: coordinator.stageView.activeWebHostView)
			precondition(!coordinator.stageView.isCaptureOverlayActive)
			precondition(host.capturePageCalls.count == 1)
			let portionCall = host.capturePageCalls.last!
			precondition(portionCall.mode == RI_CAPTURE_VIEWPORT)
			precondition(portionCall.clipX == 40 && portionCall.clipWidth == 200 && portionCall.clipHeight == 120)
			precondition(abs(portionCall.clipY - Double((overlayHeight - 220).rounded())) <= 1.0)

			completeNextCapture(pngData: samplePNG, width: 200, height: 120)
			flushCaptureIO(controller)
			precondition(clipboard.copiedPNGs.count == 1 && clipboard.copiedPNGs.last == samplePNG)
			precondition(clipboard.pngData == samplePNG)
			precondition(coordinator.layout.isToastVisible && coordinator.layout.activeToastMessage == "Captured Portion")
			precondition(coordinator.layout.activeToastShareURL != nil && FileManager.default.fileExists(atPath: coordinator.layout.activeToastShareURL!.path))
			precondition(coordinator.layout.hasToastSaveAction)

			// Clicking the toast Save button writes PNG via savePNGToDisk and shows Saved Capture toast.
			coordinator.layout.handleToastSaveButtonClicked()
			precondition(savedCaptures.count == 1 && savedCaptures.last?.data == samplePNG)
			precondition(coordinator.layout.activeToastMessage == "Saved Capture")

			// 3. Capture Full Page via View menu item / sidebarCapturePage.
			coordinator.mainMenuController!.captureFullPage(nil)
			precondition(host.capturePageCalls.count == 2)
			precondition(host.capturePageCalls.last!.mode == RI_CAPTURE_FULL_PAGE)
			let fullPagePNG = makeSamplePNG(width: 64, height: 128, color: .systemIndigo)
			completeNextCapture(pngData: fullPagePNG, width: 64, height: 128)
			flushCaptureIO(controller)
			precondition(clipboard.copiedPNGs.count == 2 && clipboard.copiedPNGs.last == fullPagePNG)
			precondition(clipboard.pngData == fullPagePNG)
			precondition(coordinator.layout.activeToastMessage == "Captured Full Page")

			// 4. Portrait Mode preview + backdrop selection + Copy PNG & Save PNG.
			let topBar = coordinator.stageView.developerModeTopBarModel
			topBar.isPortraitPopoverPresented = true
			topBar.onRequestPortraitPreview?()
			precondition(topBar.isLoadingPortraitPreview)
			precondition(host.capturePageCalls.last!.mode == RI_CAPTURE_PORTRAIT)

			let portraitRawPNG = makeSamplePNG(width: 39, height: 84, color: .systemOrange)
			completeNextCapture(pngData: portraitRawPNG, width: 39, height: 84)
			precondition(!topBar.isLoadingPortraitPreview)
			precondition(topBar.portraitPreviewImage != nil)

			// Copy composed portrait PNG with rainbow-hue gradient backdrop (uses cached preview without extra SDK call).
			let requestCountBeforeCopy = host.capturePageCalls.count
			topBar.onCopyPortraitPNG?(.gradient(hue: 0.72))
			flushCaptureIO(controller)
			flushCaptureIO(controller)
			precondition(host.capturePageCalls.count == requestCountBeforeCopy)
			precondition(clipboard.copiedPNGs.count == 3)
			let copiedPortraitImage = NSImage(data: clipboard.pngData!)!
			precondition(copiedPortraitImage.size.width > 39 && copiedPortraitImage.size.height > 84,
			             "Composed portrait capture must frame the source image inside a padded backdrop card")
			precondition(coordinator.layout.activeToastMessage == "Captured Portrait")

			// Save composed portrait PNG with black backdrop.
			topBar.onSavePortraitPNG?(.black)
			flushCaptureIO(controller)
			precondition(savedCaptures.count == 2)
			precondition(savedCaptures.last!.name.hasPrefix("RiArc-Portrait-google.com-"))
			precondition(coordinator.layout.activeToastMessage == "Saved Capture")

			// Escape dismisses portrait popover if open.
			topBar.isPortraitPopoverPresented = true
			precondition(coordinator.handleEscapeKey())
			precondition(!topBar.isPortraitPopoverPresented)

			// Stop cleans up controller state and hides Developer Mode bar.
			coordinator.stop()
			precondition(!coordinator.stageView.isDeveloperModeBarPresented)
			precondition(!coordinator.stageView.isCaptureOverlayActive)
		}
	}

	private static func testCaptureBackgroundIOAndLazyPasteboardProvider() {
		let samplePNG = makeSamplePNG(width: 48, height: 48, color: .systemPurple)

		// 1. LazyCapturePasteboardDataProvider writes PNG immediately without eager TIFF conversion.
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let provider = LazyCapturePasteboardDataProvider.writePNG(samplePNG, to: pasteboard)
		precondition(pasteboard.data(forType: .png) == samplePNG, "PNG data must be written directly to pasteboard")
		precondition(!provider.didSynthesizeTIFF, "Copying PNG must not eagerly decode/allocate uncompressed TIFF on main thread")

		let lazyTIFF = pasteboard.data(forType: .tiff)
		precondition(provider.didSynthesizeTIFF, "Requesting TIFF must lazily synthesize TIFF via NSPasteboardItemDataProvider")
		precondition(lazyTIFF != nil && !lazyTIFF!.isEmpty)

		// 2. Capture disk I/O & Portrait composition execute off the main thread on the serial ioQueue.
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-bg-io-tests-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }
		try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

		let controller = DeveloperModeAndCaptureController()
		var ioQueueRanOffMain = false
		let ioSem = DispatchSemaphore(value: 0)
		controller.ioQueue.async {
			ioQueueRanOffMain = !Thread.isMainThread
			ioSem.signal()
		}
		ioSem.wait()
		precondition(ioQueueRanOffMain, "Capture ioQueue must run off the main thread")

		let destURL = tempDir.appendingPathComponent("saved.png")
		var savedResultURL: URL?
		var saveCompletedOnMain = false
		DeveloperModeAndCaptureController.writePNGToDiskAsync(samplePNG, to: destURL, on: controller.ioQueue) { url in
			savedResultURL = url
			saveCompletedOnMain = Thread.isMainThread
		}
		flushCaptureIO(controller)
		precondition(savedResultURL == destURL && saveCompletedOnMain)
		precondition((try? Data(contentsOf: destURL)) == samplePNG)

		var renderedPortrait: Data?
		var portraitCompletedOnMain = false
		controller.renderPortraitPNGAsync(fromPNGData: samplePNG, backdrop: .black) { data in
			renderedPortrait = data
			portraitCompletedOnMain = Thread.isMainThread
		}
		flushCaptureIO(controller)
		precondition(renderedPortrait != nil && !renderedPortrait!.isEmpty && portraitCompletedOnMain)
	}

	private static func testPortraitCaptureComposerBackdrops() {
		let sourcePNG = makeSamplePNG(width: 60, height: 100, color: .white)
		let sourceImage = NSImage(data: sourcePNG)!

		let blackPNG = PortraitCaptureComposer.renderPNG(from: sourceImage, backdrop: .black)!
		let grayPNG = PortraitCaptureComposer.renderPNG(from: sourceImage, backdrop: .lightGray)!
		let bluePNG = PortraitCaptureComposer.renderPNG(from: sourceImage, backdrop: .gradient(hue: 0.85))!
		let warmPNG = PortraitCaptureComposer.renderPNG(from: sourceImage, backdrop: .gradient(hue: 0.35))!

		precondition(blackPNG != grayPNG && bluePNG != warmPNG && blackPNG != bluePNG,
		             "Each selectable portrait backdrop style must render distinct composed PNG output")

		let blackRep = NSBitmapImageRep(data: blackPNG)!
		let grayRep = NSBitmapImageRep(data: grayPNG)!
		let blackCorner = blackRep.colorAt(x: 4, y: 4)!.usingColorSpace(.sRGB)!
		let grayCorner = grayRep.colorAt(x: 4, y: 4)!.usingColorSpace(.sRGB)!
		precondition(blackCorner.brightnessComponent < 0.22, "Black portrait backdrop must render dark corners")
		precondition(grayCorner.brightnessComponent > 0.75, "Light gray portrait backdrop must render bright neutral corners")

		// Mini chrome adapts to dark backdrop vs light backdrop.
		precondition(PortraitBackdropStyle.black.usesDarkMiniChrome)
		precondition(!PortraitBackdropStyle.lightGray.usesDarkMiniChrome)
		// Sample center of top mini chrome bar (x = mid, y = padding + chromeHeight/2 from top in bitmap coords).
		let chromeSampleX = blackRep.pixelsWide / 2
		let chromeSampleY = 72 + 14
		let blackChromePixel = blackRep.colorAt(x: chromeSampleX, y: chromeSampleY)!.usingColorSpace(.sRGB)!
		let grayChromePixel = grayRep.colorAt(x: chromeSampleX, y: chromeSampleY)!.usingColorSpace(.sRGB)!
		precondition(blackChromePixel.brightnessComponent < 0.28,
		             "Dark portrait backdrop must render dark mini window chrome (got brightness \(blackChromePixel.brightnessComponent))")
		precondition(grayChromePixel.brightnessComponent > 0.90,
		             "Light portrait backdrop must render light mini window chrome (got brightness \(grayChromePixel.brightnessComponent))")

		// Retina 2x scaling: 780x1688 (2x of 390x844) must scale padding & chrome proportionally to exact 2x canvas size.
		let png1x = makeSamplePNG(width: 390, height: 844, color: .white)
		let png2x = makeSamplePNG(width: 780, height: 1688, color: .white)
		let out1x = PortraitCaptureComposer.renderPNG(fromPNGData: png1x, backdrop: .lightGray)!
		let out2x = PortraitCaptureComposer.renderPNG(fromPNGData: png2x, backdrop: .lightGray)!
		let rep1x = NSBitmapImageRep(data: out1x)!
		let rep2x = NSBitmapImageRep(data: out2x)!
		precondition(
			rep2x.pixelsWide == rep1x.pixelsWide * 2 && rep2x.pixelsHigh == rep1x.pixelsHigh * 2,
			"Retina 2x portrait capture must scale padding and mini chrome proportionally (1x: \(rep1x.pixelsWide)x\(rep1x.pixelsHigh), 2x: \(rep2x.pixelsWide)x\(rep2x.pixelsHigh))"
		)
	}

	private static func testContextMenuAnchorsToInspectedViewportInUndockedDeviceMode() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			host.emitProfileReady(coordinator.profileHandle(for: coordinator.activeProfile!.id)!)
			coordinator.openHistoryURL("https://www.google.com/")

			let tabHandle = coordinator.state.activeAttachedHandle!
			precondition(tabHandle != 0)

			let webHost = coordinator.stageView.webHostView
			let pageHost = webHost.pageHostView
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
			coordinator.layout.layoutSubtreeIfNeeded()

			let toolboxView = NSView(frame: pageHost.bounds)
			toolboxView.autoresizingMask = [.width, .height]
			pageHost.addSubview(toolboxView)
			let inspectedPageView = NSView(frame: pageHost.bounds)
			inspectedPageView.autoresizingMask = [.width, .height]
			pageHost.addSubview(inspectedPageView)

			let deviceRect = CGRect(x: 180, y: 80, width: 390, height: 640)
			webHost.applyDevToolsState(
				SDKDevToolsState(
					isOpen: true,
					isDocked: false,
					dockSide: .undocked,
					hasToolbox: true,
					hasInspectedBounds: true,
					inspectedBounds: deviceRect
				)
			)

			let anchorView = coordinator.contextMenuAnchorViewportView(for: tabHandle)
			precondition(
				anchorView === inspectedPageView,
				"Context menu anchor viewport must resolve to the actual inspected page view rather than pageHostView or toolboxView"
			)

			let localX: CGFloat = 42
			let localY: CGFloat = 68
			let expectedPoint = inspectedPageView.convert(
				NSPoint(x: localX, y: inspectedPageView.bounds.height - localY),
				to: nil
			)
			let actualAnchor = coordinator.contextMenuAnchorWindowPoint(for: tabHandle, x: localX, y: localY)
			let actualPoint = actualAnchor.windowPoint
			precondition(actualAnchor.viewportView === inspectedPageView)
			let unoffsetHostPoint = pageHost.convert(
				NSPoint(x: localX, y: pageHost.bounds.height - localY),
				to: nil
			)
			precondition(
				abs(actualPoint.x - expectedPoint.x) < 0.01 && abs(actualPoint.y - expectedPoint.y) < 0.01,
				"Context menu anchor point must map inside the Device Mode inspected viewport (expected \(expectedPoint), got \(actualPoint))"
			)
			precondition(
				abs(actualPoint.x - unoffsetHostPoint.x) >= 179.0,
				"Context menu anchor point must account for undocked Device Mode horizontal offset"
			)
		}
	}

	static func testPortraitCaptureCacheGenerationGuard() {
		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }
		let controller = DeveloperModeAndCaptureController(clipboard: clipboard)
		let png1 = makeSamplePNG(width: 12, height: 12, color: .systemRed)
		let png2 = makeSamplePNG(width: 16, height: 16, color: .systemGreen)
		let img1 = NSImage(data: png1)!
		let img2 = NSImage(data: png2)!

		let gen1 = controller.storePortraitCache(tab: 1, url: "https://one.example", image: img1, pngData: png1)
		let gen2 = controller.storePortraitCache(tab: 2, url: "https://two.example", image: img2, pngData: png2)

		// Stale clear for capture #1 must not wipe capture #2's PNG or preview image.
		controller.clearPortraitCacheIfCurrent(generation: gen1)
		precondition(controller.cachedPortraitPNGData == png2,
		             "stale portrait cache clear must preserve newer capture PNG buffer")
		precondition(controller.cachedPortraitImage === img2,
		             "stale portrait cache clear must preserve newer capture preview image")

		// Matching clear wipes both PNG and paired preview image together.
		controller.clearPortraitCacheIfCurrent(generation: gen2)
		precondition(controller.cachedPortraitPNGData == nil && controller.cachedPortraitImage == nil,
		             "current portrait cache clear must clear both PNG buffer and paired cached image")
	}

	static func testDeveloperModeBarStaysDetachedAfterCreateSpaceBackdropDuringHTML5Fullscreen() {
		let stage = ContentStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
		stage.setDeveloperModeBar(visible: true, animated: false)
		precondition(stage.developerModeTopBarHostView.superview === stage
		             && !stage.developerModeTopBarHostView.isHidden
		             && abs(stage.developerModeTopBarHostView.alphaValue - 1.0) < 0.001,
		             "Developer Mode bar must be attached and visible when enabled outside fullscreen")

		stage.setHTML5FullScreen(true)
		precondition(stage.developerModeTopBarHostView.superview == nil
		             && stage.developerModeTopBarHostView.isHidden
		             && stage.developerModeTopBarHostView.alphaValue == 0.0,
		             "Developer Mode bar must detach during HTML5 fullscreen")

		stage.setCreateSpaceBackdrop(visible: true, theme: .default)
		stage.setCreateSpaceBackdrop(visible: false, theme: .default)
		precondition(stage.developerModeTopBarHostView.superview == nil
		             && stage.developerModeTopBarHostView.isHidden
		             && stage.developerModeTopBarHostView.alphaValue == 0.0,
		             "dismissing create-space backdrop during HTML5 fullscreen must keep Developer Mode bar detached")

		stage.setHTML5FullScreen(false)
		precondition(stage.developerModeTopBarHostView.superview === stage
		             && !stage.developerModeTopBarHostView.isHidden
		             && abs(stage.developerModeTopBarHostView.alphaValue - 1.0) < 0.001,
		             "exiting HTML5 fullscreen must re-attach Developer Mode bar cleanly")
	}
}
