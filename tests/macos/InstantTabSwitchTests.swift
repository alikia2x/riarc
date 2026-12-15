import AppKit
import Foundation

enum InstantTabSwitchTests {
	static func runAll() {
		testWarmWebViewPoolReuseLRUAndNoEmptyBackdropFlash()
		testCoalescedActivationPersistenceFlushOnStructuralMutationAndTeardown()
		testLazyClosedSurfaceQueriesZeroTreeRebuildAndShortcutFastPath()
		testTabSwitcherQuickTapZeroCaptureHUDRevealResizeAndSwitchCancel()
		testWarmPoolWithDevToolsSplitAndPeekNoRegression()
		testWarmPoolHiddenViewResizeIsolationThumbnailAspectClampingAndFailedFlushRetention()
	}

	private final class TrackedWebView: NSView {
		var removeFromSuperviewCount = 0
		var setFrameSizeCount = 0

		override func setFrameSize(_ newSize: NSSize) {
			setFrameSizeCount += 1
			super.setFrameSize(newSize)
		}

		override func removeFromSuperview() {
			removeFromSuperviewCount += 1
			super.removeFromSuperview()
		}
	}

	private enum MockSDK {
		static var eventCallback: ri_event_callback?
		static var eventContext: UnsafeMutableRawPointer?
		static var nextHandle: ri_handle = 1000
		static var capabilities: UInt64 =
			UInt64(RI_CAP_NATIVE_VIEW)
			| UInt64(RI_CAP_PERSISTENT_PROFILES)
			| UInt64(RI_CAP_HISTORY)
			| UInt64(RI_CAP_PAGE_CAPTURE)
			| UInt64(RI_CAP_CAPTURE_RESIZE)
			| UInt64(RI_CAP_PERMISSIONS)
			| UInt64(RI_CAP_SECURITY_INFO)
			| UInt64(RI_CAP_DEVTOOLS_HOSTING)

		static var viewsByTab: [ri_handle: TrackedWebView] = [:]
		static var stageOps: [String] = []
		static var detachCalls: [ri_handle] = []
		static var attachCalls: [ri_handle] = []
		static var visibilityCalls: [(tab: ri_handle, visible: Bool)] = []
		static var focusedTabs: [ri_handle] = []
		static var closedTabs: [ri_handle] = []

		static var sitePermissionQueryCount = 0
		static var securityInfoQueryCount = 0
		static var devToolsStateQueryCount = 0
		static var devToolsOpenQueryCount = 0
		static var historyQueryCount = 0

		static var captureRequests: [(tab: ri_handle, requestID: UInt64, targetWidth: Int32, targetHeight: Int32)] = []
		static var cancelledCaptures: [(tab: ri_handle, requestID: UInt64)] = []

		static var devtoolsStates: [ri_handle: ri_devtools_state] = [:]
		static var attachedDevToolsTabs: [ri_handle] = []
		static var detachedDevToolsTabs: [ri_handle] = []
		static var devtoolsVisibilityCalls: [(tab: ri_handle, visible: Bool)] = []

		static func reset(capabilities: UInt64? = nil) {
			eventCallback = nil
			eventContext = nil
			nextHandle = 1000
			self.capabilities = capabilities ?? (
				UInt64(RI_CAP_NATIVE_VIEW)
				| UInt64(RI_CAP_PERSISTENT_PROFILES)
				| UInt64(RI_CAP_HISTORY)
				| UInt64(RI_CAP_PAGE_CAPTURE)
				| UInt64(RI_CAP_CAPTURE_RESIZE)
				| UInt64(RI_CAP_PERMISSIONS)
				| UInt64(RI_CAP_SECURITY_INFO)
				| UInt64(RI_CAP_DEVTOOLS_HOSTING)
			)
			viewsByTab.removeAll()
			stageOps.removeAll()
			detachCalls.removeAll()
			attachCalls.removeAll()
			visibilityCalls.removeAll()
			focusedTabs.removeAll()
			closedTabs.removeAll()
			sitePermissionQueryCount = 0
			securityInfoQueryCount = 0
			devToolsStateQueryCount = 0
			devToolsOpenQueryCount = 0
			historyQueryCount = 0
			captureRequests.removeAll()
			cancelledCaptures.removeAll()
			devtoolsStates.removeAll()
			attachedDevToolsTabs.removeAll()
			detachedDevToolsTabs.removeAll()
			devtoolsVisibilityCalls.removeAll()
		}

		static func resetMetrics() {
			stageOps.removeAll()
			detachCalls.removeAll()
			attachCalls.removeAll()
			visibilityCalls.removeAll()
			focusedTabs.removeAll()
			sitePermissionQueryCount = 0
			securityInfoQueryCount = 0
			devToolsStateQueryCount = 0
			devToolsOpenQueryCount = 0
			historyQueryCount = 0
			captureRequests.removeAll()
			cancelledCaptures.removeAll()
			attachedDevToolsTabs.removeAll()
			detachedDevToolsTabs.removeAll()
			devtoolsVisibilityCalls.removeAll()
		}

		static func makeAPI(capabilities: UInt64? = nil) -> ri_api_v2 {
			reset(capabilities: capabilities)
			var api = ri_api_v2()
			api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
			api.api_version = RI_API_VERSION_2
			api.get_info = { out in
				guard let out else { return RI_INVALID_ARGUMENT }
				out.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
				out.pointee.api_version = RI_API_VERSION_2
				out.pointee.capabilities = MockSDK.capabilities
				return RI_OK
			}
			api.set_event_callback = { cb, ctx in
				MockSDK.eventCallback = cb
				MockSDK.eventContext = ctx
				return RI_OK
			}
			api.profile_open = { _, out in
				MockSDK.nextHandle += 1
				out?.pointee = MockSDK.nextHandle
				return RI_OK
			}
			api.profile_close = { _ in RI_OK }
			api.tab_create = { _, _, out in
				MockSDK.nextHandle += 1
				let handle = MockSDK.nextHandle
				let view = TrackedWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
				view.autoresizingMask = [.width, .height]
				MockSDK.viewsByTab[handle] = view
				out?.pointee = handle
				return RI_OK
			}
			api.tab_close = { handle in
				MockSDK.closedTabs.append(handle)
				MockSDK.viewsByTab[handle]?.removeFromSuperview()
				MockSDK.viewsByTab.removeValue(forKey: handle)
				return RI_OK
			}
			// Mirror SDK warm in-place attach semantics: reuse superview when already attached.
			api.tab_attach = { handle, parentPtr in
				MockSDK.attachCalls.append(handle)
				MockSDK.stageOps.append("attach:\(handle)")
				guard let parentPtr, let view = MockSDK.viewsByTab[handle] else { return RI_OK }
				let container = Unmanaged<NSView>.fromOpaque(parentPtr).takeUnretainedValue()
				if view.superview !== container {
					view.removeFromSuperview()
					view.frame = container.bounds
					container.addSubview(view)
				} else {
					if view.frame != container.bounds {
						view.frame = container.bounds
					}
					container.addSubview(view, positioned: .above, relativeTo: nil)
				}
				view.isHidden = false
				return RI_OK
			}
			api.tab_detach = { handle in
				MockSDK.detachCalls.append(handle)
				MockSDK.stageOps.append("detach:\(handle)")
				MockSDK.viewsByTab[handle]?.removeFromSuperview()
				return RI_OK
			}
			// Mirror SDK warm hide semantics: keep view in superview with isHidden = true.
			api.tab_set_visible = { handle, visible in
				let isVisible = visible != 0
				MockSDK.visibilityCalls.append((handle, isVisible))
				MockSDK.stageOps.append("\(isVisible ? "show" : "hide"):\(handle)")
				if let view = MockSDK.viewsByTab[handle] {
					view.isHidden = !isVisible
				}
				return RI_OK
			}
			api.tab_focus = { handle in
				MockSDK.focusedTabs.append(handle)
				return RI_OK
			}
			api.tab_resign_focus = { _ in RI_OK }
			api.tab_navigate = { _, _ in RI_OK }
			api.profile_get_site_permission = { _, _, _, out in
				MockSDK.sitePermissionQueryCount += 1
				out?.pointee = RI_SITE_PERMISSION_ALLOW
				return RI_OK
			}
			api.profile_set_site_permission = { _, _, _, _ in RI_OK }
			api.tab_get_security_info = { _, cb, ctx in
				MockSDK.securityInfoQueryCount += 1
				guard let cb else { return RI_INVALID_ARGUMENT }
				var info = ri_security_info()
				info.struct_size = UInt32(MemoryLayout<ri_security_info>.size)
				info.state = RI_SECURITY_STATE_SECURE
				"alpha.example".withCString { subject in
					info.subject_name = subject
					cb(ctx, &info)
				}
				return RI_OK
			}
			api.tab_get_devtools_state = { tab, out in
				MockSDK.devToolsStateQueryCount += 1
				guard let out, Int(out.pointee.struct_size) >= MemoryLayout<ri_devtools_state>.size else {
					return RI_INVALID_ARGUMENT
				}
				if let state = MockSDK.devtoolsStates[tab] {
					out.pointee = state
				} else {
					var closed = ri_devtools_state()
					closed.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
					out.pointee = closed
				}
				return RI_OK
			}
			api.tab_is_devtools_open = { tab, out in
				MockSDK.devToolsOpenQueryCount += 1
				out?.pointee = (MockSDK.devtoolsStates[tab]?.is_open ?? 0) != 0 ? 1 : 0
				return RI_OK
			}
			api.tab_attach_devtools = { tab, parentPtr in
				if parentPtr == nil {
					MockSDK.detachedDevToolsTabs.append(tab)
				} else {
					MockSDK.attachedDevToolsTabs.append(tab)
				}
				return RI_OK
			}
			api.tab_set_devtools_visible = { tab, visible in
				MockSDK.devtoolsVisibilityCalls.append((tab, visible != 0))
				return RI_OK
			}
			api.tab_focus_devtools = { _ in RI_OK }
			api.tab_devtools_set_dock_side = { _, _ in RI_OK }
			api.tab_devtools_execute_edit_command = { _, _ in RI_OK }
			api.tab_show_devtools = { _, _ in RI_OK }
			api.tab_close_devtools = { tab in
				var closed = ri_devtools_state()
				closed.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
				MockSDK.devtoolsStates[tab] = closed
				return RI_OK
			}
			api.history_open = { _, _, _, out in
				MockSDK.nextHandle += 1
				out?.pointee = MockSDK.nextHandle
				return RI_OK
			}
			api.history_close = { _ in RI_OK }
			api.history_query = { _, _, _, _, _ in
				MockSDK.historyQueryCount += 1
				return RI_OK
			}
			api.tab_capture_page = { tab, reqID, optionsPtr, _, _ in
				let targetW = optionsPtr?.pointee.target_pixel_width ?? 0
				let targetH = optionsPtr?.pointee.target_pixel_height ?? 0
				MockSDK.captureRequests.append((tab, reqID, targetW, targetH))
				return RI_OK
			}
			api.tab_cancel_capture = { tab, reqID in
				MockSDK.cancelledCaptures.append((tab, reqID))
				return RI_OK
			}
			api.omnibar_open = { _, _, _, out in
				MockSDK.nextHandle += 1
				out?.pointee = MockSDK.nextHandle
				return RI_OK
			}
			api.omnibar_close = { _ in RI_OK }
			api.omnibar_query = { _, _, _, _, _ in RI_OK }
			api.omnibar_cancel = { _ in RI_OK }
			api.omnibar_accept = { _, _, _, _, _ in RI_OK }
			return api
		}

		static func emitProfileReady(profile: ri_handle) {
			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_PROFILE_READY
			event.profile = profile
			event.code = Int32(RI_OK.rawValue)
			withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
		}

		static func emitDevToolsStateChanged(
			profile: ri_handle,
			tab: ri_handle,
			isOpen: Bool,
			isDocked: Bool,
			dockSide: ri_devtools_dock_side
		) {
			var dt = ri_devtools_state()
			dt.struct_size = UInt32(MemoryLayout<ri_devtools_state>.size)
			dt.is_open = isOpen ? 1 : 0
			dt.is_docked = isDocked ? 1 : 0
			dt.dock_side = dockSide
			devtoolsStates[tab] = dt

			var event = ri_event()
			event.struct_size = UInt32(MemoryLayout<ri_event>.size)
			event.type = RI_DEVTOOLS_STATE_CHANGED
			event.profile = profile
			event.tab = tab
			event.boolean_flag = isOpen ? 1 : 0
			withUnsafePointer(to: &dt) { dtPtr in
				event.devtools = dtPtr
				withUnsafePointer(to: &event) { eventCallback?(eventContext, $0) }
			}
		}
	}

	private static func makeTempDBURL(prefix: String) -> (dir: URL, db: URL) {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-\(prefix)-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return (dir, dir.appendingPathComponent("workspace.sqlite"))
	}

	private static func makePNGData(width: Int, height: Int, color: NSColor) -> Data {
		let srgb = color.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1.0)
		let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
		let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
		let ctx = CGContext(
			data: nil,
			width: width,
			height: height,
			bitsPerComponent: 8,
			bytesPerRow: width * 4,
			space: colorSpace,
			bitmapInfo: bitmapInfo.rawValue
		)!
		ctx.setFillColor(srgb.cgColor)
		ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
		let cgImage = ctx.makeImage()!
		let rep = NSBitmapImageRep(cgImage: cgImage)
		return rep.representation(using: .png, properties: [:])!
	}

	// MARK: - 1. Warm Web-View Pool Reuse, LRU Eviction, Real NSView Subviews & Zero Empty-Backdrop Flash

	private static func testWarmWebViewPoolReuseLRUAndNoEmptyBackdropFlash() {
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		var tabs: [SidebarItemRecord] = []
		for idx in 0..<5 {
			let tab = SidebarItemRecord(
				profileID: profile.id,
				spaceID: space.id,
				section: .today,
				kind: .tab,
				title: "Tab \(idx + 1)",
				currentURL: "https://tab\(idx + 1).example/",
				sortOrder: idx
			)
			try! store.insertItem(tab)
			tabs.append(tab)
		}
		try! store.setActiveItem(spaceID: space.id, itemID: tabs[0].id)

		var api = MockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }

			precondition(
				coordinator.state.warmWebViewPoolCapacity == WorkspaceSessionState.defaultWarmWebViewPoolCapacity,
				"Default warm web-view pool capacity must be \(WorkspaceSessionState.defaultWarmWebViewPoolCapacity)"
			)
			coordinator.state.warmWebViewPoolCapacity = 2

			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: profileHandle)

			// Materialize tabs 0, 1, 2 so all three fit within capacity 3 (1 active + 2 hidden warm-pooled).
			coordinator.activateItem(tabs[1].id)
			coordinator.activateItem(tabs[2].id)
			let handleA = coordinator.liveHandle(for: tabs[0].id)!
			let handleB = coordinator.liveHandle(for: tabs[1].id)!
			let handleC = coordinator.liveHandle(for: tabs[2].id)!
			let viewA = MockSDK.viewsByTab[handleA]!
			let viewB = MockSDK.viewsByTab[handleB]!
			let viewC = MockSDK.viewsByTab[handleC]!
			let pageHost = coordinator.layout.stage.webHostView.pageHostView

			precondition(pageHost.subviews.count == 3, "All 3 live tab views must stay attached in pageHostView")
			precondition(viewA.isHidden && viewB.isHidden && !viewC.isHidden, "Only active tab C view must be visible")
			precondition(coordinator.state.warmPooledHandles == [handleB, handleA], "Hidden views B and A must be tracked in warm pool MRU-first order")
			precondition(!coordinator.layout.stage.showsEmptyBackdrop, "Empty backdrop must remain hidden")

			let removeCountBeforeA = viewA.removeFromSuperviewCount
			let removeCountBeforeB = viewB.removeFromSuperviewCount
			let removeCountBeforeC = viewC.removeFromSuperviewCount
			MockSDK.resetMetrics()

			// Switch C -> A -> B -> C via warm pool: zero tab_detach, zero removeFromSuperview, incoming shown before outgoing hidden.
			coordinator.activateItem(tabs[0].id)
			precondition(MockSDK.detachCalls.isEmpty, "Warm switch C -> A must not call tab_detach")
			precondition(!coordinator.layout.stage.showsEmptyBackdrop, "Empty backdrop must never flash during warm switch")
			if let attachIdx = MockSDK.stageOps.firstIndex(of: "attach:\(handleA)"),
			   let hideIdx = MockSDK.stageOps.firstIndex(of: "hide:\(handleC)") {
				precondition(attachIdx < hideIdx, "Incoming warm view must be attached/shown BEFORE outgoing view is hidden")
			} else {
				preconditionFailure("Expected attach:\(handleA) and hide:\(handleC) in stageOps, got \(MockSDK.stageOps)")
			}

			coordinator.activateItem(tabs[1].id)
			coordinator.activateItem(tabs[2].id)
			precondition(MockSDK.detachCalls.isEmpty, "Warm switches within pool capacity must perform 0 tab_detach calls")
			precondition(
				viewA.removeFromSuperviewCount == removeCountBeforeA
					&& viewB.removeFromSuperviewCount == removeCountBeforeB
					&& viewC.removeFromSuperviewCount == removeCountBeforeC,
				"Warm-pooled NSViews must never call removeFromSuperview during switches"
			)
			precondition(
				coordinator.layout.stage.webHostView.activePageViewportView === pageHost,
				"In normal mode, activePageViewportView must be pageHostView even with hidden warm-pooled subviews"
			)

			// Verify hidden warm-pooled views do not confuse DevTools Device Mode toolbox sibling detection.
			let deviceModeState = SDKDevToolsState(
				isOpen: true,
				isDocked: false,
				dockSide: .undocked,
				hasToolbox: true,
				hasInspectedBounds: true,
				inspectedBounds: NSRect(x: 40, y: 60, width: 390, height: 600)
			)
			coordinator.layout.stage.webHostView.applyDevToolsState(deviceModeState)
			// Only 1 visible view (viewC) + 2 hidden warm-pooled views -> visibleCount == 1, so must stay pageHostView.
			precondition(
				coordinator.layout.stage.webHostView.activePageViewportView === pageHost,
				"Hidden warm-pooled views must NOT be counted as a Device Mode toolbox sibling"
			)
			// Adding a visible toolbox underneath viewC -> visibleCount == 2, top visible view must resolve to viewC.
			let toolboxView = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
			pageHost.addSubview(toolboxView, positioned: .below, relativeTo: viewC)
			coordinator.layout.stage.webHostView.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
			coordinator.layout.stage.webHostView.layoutSubtreeIfNeeded()
			precondition(
				coordinator.layout.stage.webHostView.activePageViewportView === viewC,
				"With a visible Device Mode toolbox sibling, activePageViewportView must resolve to visible viewC"
			)
			toolboxView.removeFromSuperview()
			coordinator.layout.stage.webHostView.applyDevToolsState(.closed)

			// Activate 4th live tab D -> exceeds hidden pool capacity 2, must evict LRU tail handle (A).
			// Current warm pool MRU-first order after C -> A -> B -> C is [B, A] (B is MRU, A is LRU).
			MockSDK.resetMetrics()
			coordinator.activateItem(tabs[3].id)
			let handleD = coordinator.liveHandle(for: tabs[3].id)!
			precondition(MockSDK.detachCalls == [handleA], "Exceeding pool capacity must evict LRU handle A, got \(MockSDK.detachCalls)")
			precondition(viewA.superview == nil, "Evicted LRU view A must be removed from pageHostView")
			precondition(pageHost.subviews.count == 3, "Pool capacity 2 + 1 active must keep exactly 3 subviews attached (B, C hidden + D visible)")
			precondition(coordinator.state.warmPooledHandles == [handleC, handleB], "Remaining warm pool must contain [C, B] in MRU-first order")

			// Closing a warm-pooled tab (B) removes it cleanly from pool and detaches its view.
			MockSDK.resetMetrics()
			coordinator.closeItem(tabs[1].id)
			precondition(!coordinator.state.warmPooledHandles.contains(handleB), "Closed tab B must be removed from warm pool")
			precondition(MockSDK.closedTabs.contains(handleB), "Closed tab B must invoke tab_close")
			precondition(viewB.superview == nil, "Closed warm-pooled view B must be removed from superview")

			// Stopping coordinator detaches all active and warm-pooled views.
			coordinator.stop()
			precondition(coordinator.state.warmPooledHandles.isEmpty, "stop() must clear warmPooledHandles")
			precondition(pageHost.subviews.isEmpty, "stop() must detach all remaining active and warm-pooled views")
			precondition(MockSDK.closedTabs.contains(handleC) && MockSDK.closedTabs.contains(handleD), "stop() must close remaining tabs")
		}
	}

	// MARK: - 2. Coalesced Persistence Flush on Structural Mutations, Reload & Teardown

	private static func testCoalescedActivationPersistenceFlushOnStructuralMutationAndTeardown() {
		let (dir, dbURL) = makeTempDBURL(prefix: "coalesced-persistence")
		defer { try? FileManager.default.removeItem(at: dir) }

		var virtualNow = Date(timeIntervalSince1970: 1_750_000_000)
		var api = MockSDK.makeAPI()

		let store = try! WorkspaceStore(databaseURL: dbURL)
		try! store.bootstrapIfNeeded()
		let initialSnap = try! store.loadSnapshot()
		let profile = initialSnap.profiles[0]
		let space1 = initialSnap.spaces[0]
		let space2 = SpaceRecord(profileID: profile.id, name: "Work", iconName: "briefcase", sortOrder: 1)
		try! store.createSpace(space2)

		let tab1 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "One", currentURL: "https://one.example/", sortOrder: 0)
		let tab2 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Two", currentURL: "https://two.example/", sortOrder: 1)
		let tab3 = SidebarItemRecord(profileID: profile.id, spaceID: space1.id, section: .today, kind: .tab, title: "Three", currentURL: "https://three.example/", sortOrder: 2)
		let tabWork = SidebarItemRecord(profileID: profile.id, spaceID: space2.id, section: .today, kind: .tab, title: "Work Tab", currentURL: "https://work.example/", sortOrder: 0)
		for item in [tab1, tab2, tab3, tabWork] {
			try! store.insertItem(item)
		}
		try! store.setActiveItem(spaceID: space1.id, itemID: tab1.id)
		try! store.setActiveItem(spaceID: space2.id, itemID: tabWork.id)

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				now: { virtualNow }
			)
			let profileHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: profileHandle)

			// Materialize all tabs so subsequent switches are live switches.
			coordinator.activateItem(tab2.id)
			coordinator.activateItem(tab3.id)
			coordinator.switchToSpace(space2.id)
			coordinator.switchToSpace(space1.id)
			coordinator.activateItem(tab1.id)
			coordinator.flushPendingActivationPersistence()

			// Baseline persisted state on disk: space1, activeItem = tab1.
			do {
				let reader = try! WorkspaceStore(databaseURL: dbURL)
				defer { reader.close() }
				let diskSnap = try! reader.loadSnapshot()
				precondition(diskSnap.activeSpaceID == space1.id && diskSnap.spaces.first(where: { $0.id == space1.id })?.activeItemID == tab1.id)
			}

			// Perform rapid live switches across keyboard shortcuts and spaces -> 0 synchronous SQLite writes.
			virtualNow = virtualNow.addingTimeInterval(5)
			coordinator.perform(.selectNextTab) // tab1 -> tab2
			virtualNow = virtualNow.addingTimeInterval(5)
			coordinator.perform(.selectTab(3)) // tab2 -> tab3
			virtualNow = virtualNow.addingTimeInterval(5)
			coordinator.perform(.selectPreviousTab) // tab3 -> tab2
			virtualNow = virtualNow.addingTimeInterval(5)
			coordinator.switchToSpace(space2.id) // space1 -> space2

			precondition(coordinator.state.activeSpace?.id == space2.id, "In-memory activeSpace must update immediately")
			precondition(coordinator.state.activeItem?.id == tabWork.id, "In-memory activeItem must update immediately")
			precondition(!coordinator.pendingActivationPersistence.isEmpty, "Rapid live switches must batch activation persistence")

			// Disk MUST still reflect pre-switch baseline because no synchronous SQLite stall ran during switches.
			do {
				let reader = try! WorkspaceStore(databaseURL: dbURL)
				defer { reader.close() }
				let diskSnap = try! reader.loadSnapshot()
				precondition(diskSnap.activeSpaceID == space1.id, "Live space switch must not synchronously write SQLite")
				precondition(
					diskSnap.spaces.first(where: { $0.id == space1.id })?.activeItemID == tab1.id,
					"Live tab switches must not synchronously write SQLite"
				)
			}

			// A structural mutation (creating a folder) must automatically flush pending activation updates first.
			_ = try! coordinator.createFolder(title: "Docs", spaceID: space2.id)
			precondition(coordinator.pendingActivationPersistence.isEmpty, "Structural mutation must flush pending activation persistence")

			do {
				let reader = try! WorkspaceStore(databaseURL: dbURL)
				defer { reader.close() }
				let diskSnap = try! reader.loadSnapshot()
				precondition(diskSnap.activeSpaceID == space2.id, "Flushed activeSpaceID must be persisted before structural write")
				precondition(
					diskSnap.spaces.first(where: { $0.id == space1.id })?.activeItemID == tab2.id,
					"Flushed activeItemID for space1 must reflect latest optimistic switch"
				)
			}

			// reloadSnapshot() must also flush pending activation updates so reloading never clobbers optimistic switches.
			virtualNow = virtualNow.addingTimeInterval(5)
			coordinator.switchToSpace(space1.id)
			coordinator.activateItem(tab3.id)
			precondition(!coordinator.pendingActivationPersistence.isEmpty)
			try! coordinator.reloadSnapshot()
			precondition(coordinator.pendingActivationPersistence.isEmpty, "reloadSnapshot must flush pending activation persistence")
			precondition(coordinator.state.activeSpace?.id == space1.id && coordinator.state.activeItem?.id == tab3.id,
			             "reloadSnapshot must preserve optimistic active space and tab")

			coordinator.stop()
		}

		// Verify deinit (without calling stop()) also flushes pending activation persistence to SQLite.
		let (deinitDir, deinitDB) = makeTempDBURL(prefix: "deinit-activation-flush")
		defer { try? FileManager.default.removeItem(at: deinitDir) }

		var targetTabID = UUID()
		var targetSpaceID = UUID()
		withUnsafePointer(to: &api) { ptr in
			weak var weakCoordinator: BrowserSessionCoordinator?
			autoreleasepool {
				let deinitStore = try! WorkspaceStore(databaseURL: deinitDB)
				try! deinitStore.bootstrapIfNeeded()
				let snap = try! deinitStore.loadSnapshot()
				let profile = snap.profiles[0]
				let space = snap.spaces[0]
				targetSpaceID = space.id
				let a = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
				let b = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
				try! deinitStore.insertItem(a)
				try! deinitStore.insertItem(b)
				try! deinitStore.setActiveItem(spaceID: space.id, itemID: a.id)
				targetTabID = b.id

				let coordinator = BrowserSessionCoordinator(api: ptr, store: deinitStore, showWindow: false, now: { virtualNow })
				weakCoordinator = coordinator
				let pHandle = coordinator.profileHandle(for: profile.id)!
				MockSDK.emitProfileReady(profile: pHandle)
				coordinator.activateItem(b.id)
				coordinator.activateItem(a.id)
				coordinator.flushPendingActivationPersistence()

				// Now switch live A -> B without flushing and let deinit handle teardown.
				virtualNow = virtualNow.addingTimeInterval(10)
				coordinator.activateItem(b.id)
				precondition(!coordinator.pendingActivationPersistence.isEmpty)
			}
			precondition(weakCoordinator == nil, "Coordinator must deallocate cleanly")
			let reader = try! WorkspaceStore(databaseURL: deinitDB)
			defer { reader.close() }
			let diskSnap = try! reader.loadSnapshot()
			precondition(
				diskSnap.spaces.first(where: { $0.id == targetSpaceID })?.activeItemID == targetTabID,
				"deinit must flush pending activation persistence to SQLite before closing store"
			)
		}
	}

	// MARK: - 3. Lazy Closed-Surface Queries, Zero Tree Rebuild & Shortcut Fast Path

	private static func testLazyClosedSurfaceQueriesZeroTreeRebuildAndShortcutFastPath() {
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		let tabAlpha = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Alpha", currentURL: "https://alpha.example/", sortOrder: 0)
		let tabBeta = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Beta", currentURL: "https://beta.example/", sortOrder: 1)
		let tabGamma = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "Gamma", currentURL: "https://gamma.example/", sortOrder: 2)
		for tab in [tabAlpha, tabBeta, tabGamma] {
			try! store.insertItem(tab)
		}
		try! store.setActiveItem(spaceID: space.id, itemID: tabAlpha.id)

		var api = MockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let pHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: pHandle)

			// Materialize all three tabs so subsequent switches are live switches.
			coordinator.activateItem(tabBeta.id)
			coordinator.activateItem(tabGamma.id)
			coordinator.activateItem(tabAlpha.id)

			// Ensure closed surfaces are closed and reset all query/rebuild counters.
			precondition(!coordinator.layout.sidebar.model.isSiteControlsPresented)
			precondition(!coordinator.historyViewModel.isVisible)
			MockSDK.resetMetrics()
			let initialSnapshotUpdates = coordinator.layout.sidebar.model.snapshotUpdateCount
			let initialSelectionUpdates = coordinator.layout.sidebar.model.activeSelectionUpdateCount

			// Switch via keyboard shortcuts and direct clicks across distinct origins.
			coordinator.perform(.selectNextTab)     // Alpha -> Beta
			coordinator.perform(.selectTab(3))      // Beta -> Gamma
			coordinator.perform(.selectPreviousTab) // Gamma -> Beta
			coordinator.activateItem(tabAlpha.id)   // Beta -> Alpha

			precondition(MockSDK.sitePermissionQueryCount == 0, "Normal live tab switches must perform 0 site permission queries when Site Controls is closed")
			precondition(MockSDK.securityInfoQueryCount == 0, "Normal live tab switches must perform 0 security info queries when Site Controls and Developer Mode are closed")
			precondition(MockSDK.devToolsStateQueryCount == 0 && MockSDK.devToolsOpenQueryCount == 0, "Normal live tab switches must perform 0 synchronous DevTools queries when DevTools is closed")
			precondition(MockSDK.historyQueryCount == 0, "Normal live tab switches must perform 0 history queries when History is closed")
			precondition(
				coordinator.layout.sidebar.model.snapshotUpdateCount == initialSnapshotUpdates,
				"Pure live tab switches must NOT trigger full sidebar tree/menu rebuilds (expected \(initialSnapshotUpdates), got \(coordinator.layout.sidebar.model.snapshotUpdateCount))"
			)
			precondition(
				coordinator.layout.sidebar.model.activeSelectionUpdateCount == initialSelectionUpdates + 4,
				"Each live tab switch must update active selection state in O(1)"
			)
			precondition(coordinator.layout.sidebar.model.snapshot.activeItemID == tabAlpha.id)
			precondition(coordinator.layout.sidebar.model.snapshot.locationURL == "https://alpha.example/")

			// Opening Site Controls lazily fetches permissions and security info on demand.
			coordinator.layout.sidebar.model.setSiteControlsPresented(true)
			coordinator.sidebarRefreshSiteControls()
			precondition(MockSDK.sitePermissionQueryCount > 0, "Opening Site Controls must lazily query site permissions")
			precondition(MockSDK.securityInfoQueryCount > 0, "Opening Site Controls must lazily query security info")
			precondition(coordinator.layout.sidebar.model.snapshot.activeSecurityInfo?.state == .secure)
			coordinator.layout.sidebar.model.setSiteControlsPresented(false)

			// Inserting a new tab IS a structural change and must rebuild sidebar nodes so the new tab renders.
			let beforeInsertSnapshotUpdates = coordinator.layout.sidebar.model.snapshotUpdateCount
			var newTabHandle: ri_handle = 0
			precondition(ptr.pointee.tab_create?(pHandle, nil, &newTabHandle) == RI_OK && newTabHandle != 0)
			coordinator.insertTodayTab(
				handle: newTabHandle,
				profileID: profile.id,
				sourceItem: nil,
				url: "https://delta.example/",
				title: "Delta",
				insertAtTopByDefault: true,
				inBackground: false
			)
			precondition(
				coordinator.layout.sidebar.model.snapshotUpdateCount > beforeInsertSnapshotUpdates,
				"Structural tab insertion must trigger a full sidebar tree rebuild"
			)
			precondition(
				coordinator.layout.sidebar.model.todayNodes.contains(where: { $0.urlString == "https://delta.example/" }),
				"Newly inserted tab must appear in sidebar todayNodes immediately"
			)
		}
	}

	// MARK: - 4. Tab Switcher Quick Tap (Zero Capture), HUD Reveal, GPU Resize & Switch Cancellation

	private static func testTabSwitcherQuickTapZeroCaptureHUDRevealResizeAndSwitchCancel() {
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
		let tabC = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "C", currentURL: "https://c.example/", sortOrder: 2)
		for tab in [tabA, tabB, tabC] {
			try! store.insertItem(tab)
		}
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		var api = MockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let pHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: pHandle)
			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabC.id)
			coordinator.activateItem(tabA.id)
			coordinator.layout.stage.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
			coordinator.layout.stage.layoutSubtreeIfNeeded()

			MockSDK.resetMetrics()
			var hudRevealCount = 0
			let previousHUDReveal = coordinator.tabSwitcherController.onHUDRevealed
			coordinator.tabSwitcherController.onHUDRevealed = {
				hudRevealCount += 1
				previousHUDReveal?()
			}

			// Quick Ctrl+Tab tap (begin -> immediate commit before reveal delay): 0 captures, 0 HUD reveals.
			precondition(coordinator.beginTabSwitcher(backward: false))
			precondition(!coordinator.tabSwitcherController.isHUDVisible)
			coordinator.commitTabSwitcherSelection()
			precondition(coordinator.state.activeItem?.id == tabC.id, "Quick Ctrl+Tab tap must switch to previous MRU tab C")
			precondition(hudRevealCount == 0, "Quick Ctrl+Tab tap must not reveal HUD")
			precondition(MockSDK.captureRequests.isEmpty, "Quick Ctrl+Tab tap must trigger 0 thumbnail captures")
			precondition(MockSDK.detachCalls.isEmpty, "Quick Ctrl+Tab tap must reuse warm web-view pool with 0 tab_detach calls")

			// Holding/stepping Ctrl+Tab reveals HUD and fires onHUDRevealed exactly once.
			precondition(coordinator.beginTabSwitcher(backward: false))
			_ = coordinator.tabSwitcherController.stepSelection(delta: 1)
			precondition(coordinator.tabSwitcherController.isHUDVisible)
			precondition(hudRevealCount == 1, "HUD transition false -> true must fire onHUDRevealed once")
			_ = coordinator.tabSwitcherController.stepSelection(delta: 1)
			precondition(hudRevealCount == 1, "Subsequent steps while HUD is already visible must not re-fire onHUDRevealed")
			coordinator.cancelTabSwitcher()

			// GPU-downscaled thumbnail capture request passes targetPixelSize when RI_CAP_CAPTURE_RESIZE is set.
			let activeHandle = coordinator.liveHandle(for: tabC.id)!
			coordinator.captureActiveTabThumbnailIfNeeded(forceRefresh: true, requireVisibleWindow: false)
			precondition(MockSDK.captureRequests.count == 1, "Expected 1 thumbnail capture request")
			let req = MockSDK.captureRequests[0]
			let expectedTarget = TabPreviewCache.captureTargetPixelSize(
				forViewportSize: coordinator.layout.stage.activeWebHostView.activePageViewportView.bounds.size
			)
			precondition(req.tab == activeHandle)
			precondition(
				req.targetWidth == Int32(expectedTarget.width.rounded())
					&& req.targetHeight == Int32(expectedTarget.height.rounded()),
				"Capture request must pass GPU-downscaled target dimensions (\(expectedTarget)), got \(req.targetWidth)x\(req.targetHeight)"
			)

			// Switching tabs while background capture is in-flight cancels the outgoing capture so it never collides.
			coordinator.activateItem(tabA.id)
			precondition(
				MockSDK.cancelledCaptures.contains(where: { $0.tab == activeHandle && $0.requestID == req.requestID }),
				"Switching away during an in-flight background thumbnail capture must cancel it immediately"
			)
		}

		// Verify fallback to 0x0 target dimensions when RI_CAP_CAPTURE_RESIZE is NOT advertised.
		var apiNoResize = MockSDK.makeAPI(
			capabilities: UInt64(RI_CAP_NATIVE_VIEW) | UInt64(RI_CAP_PERSISTENT_PROFILES) | UInt64(RI_CAP_PAGE_CAPTURE)
		)
		let store2 = try! WorkspaceStore.inMemory()
		try! store2.bootstrapIfNeeded()
		let snap2 = try! store2.loadSnapshot()
		let tabOnly = SidebarItemRecord(profileID: snap2.profiles[0].id, spaceID: snap2.spaces[0].id, section: .today, kind: .tab, title: "Only", currentURL: "https://only.example/", sortOrder: 0)
		try! store2.insertItem(tabOnly)
		try! store2.setActiveItem(spaceID: snap2.spaces[0].id, itemID: tabOnly.id)
		withUnsafePointer(to: &apiNoResize) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store2, showWindow: false)
			defer { coordinator.stop() }
			MockSDK.emitProfileReady(profile: coordinator.profileHandle(for: snap2.profiles[0].id)!)
			coordinator.captureActiveTabThumbnailIfNeeded(forceRefresh: true, requireVisibleWindow: false)
			precondition(MockSDK.captureRequests.count == 1)
			precondition(
				MockSDK.captureRequests[0].targetWidth == 0 && MockSDK.captureRequests[0].targetHeight == 0,
				"Without RI_CAP_CAPTURE_RESIZE, target_pixel_width/height must stay 0"
			)
		}

		// Verify exact-sized 312x208 PNG takes the fast path without distorting dimensions.
		let exactPNG = makePNGData(width: 312, height: 208, color: .systemBlue)
		let cgThumb = TabPreviewCache.makeThumbnailCGImage(fromPNGData: exactPNG)
		precondition(cgThumb != nil && cgThumb!.width == 312 && cgThumb!.height == 208,
		             "Exact-size thumbnail PNG must return 312x208 CGImage cleanly")
	}

	// MARK: - 5. Zero Regression: DevTools, Split View & Peek with Warm Pool

	private static func testWarmPoolWithDevToolsSplitAndPeekNoRegression() {
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
		let tabC = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "C", currentURL: "https://c.example/", sortOrder: 2)
		for tab in [tabA, tabB, tabC] {
			try! store.insertItem(tab)
		}
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		var api = MockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let pHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: pHandle)

			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabC.id)
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!
			let handleC = coordinator.liveHandle(for: tabC.id)!

			// --- DevTools + warm pool ---
			MockSDK.emitDevToolsStateChanged(
				profile: pHandle,
				tab: handleA,
				isOpen: true,
				isDocked: true,
				dockSide: RI_DEVTOOLS_DOCK_RIGHT
			)
			precondition(
				coordinator.layout.stage.webHostView.devtoolsState.isOpen
					&& coordinator.layout.stage.webHostView.devtoolsState.dockSide == .right,
				"Tab A must host docked-right DevTools"
			)

			// Switch to live tab B: A stays warm-pooled, A's docked DevTools hides/detaches, stage resets to .closed.
			MockSDK.resetMetrics()
			coordinator.activateItem(tabB.id)
			precondition(coordinator.state.warmPooledHandles.contains(handleA), "Tab A web view must stay warm-pooled when switching to B")
			precondition(MockSDK.detachCalls.isEmpty, "Warm switch away from DevTools tab must not detach its page web view")
			precondition(!coordinator.layout.stage.webHostView.devtoolsState.isOpen, "Stage DevTools state must reset to closed on tab B")
			precondition(
				MockSDK.detachedDevToolsTabs.contains(handleA)
					|| MockSDK.devtoolsVisibilityCalls.contains(where: { $0.tab == handleA && !$0.visible }),
				"Tab A docked DevTools must be hidden or detached when switching to tab B"
			)

			// Switch back to tab A: warm-pooled page view reused AND docked DevTools restored.
			MockSDK.resetMetrics()
			coordinator.activateItem(tabA.id)
			precondition(MockSDK.detachCalls.isEmpty, "Warm switch back to tab A must reuse warm web view")
			precondition(
				coordinator.layout.stage.webHostView.devtoolsState.isOpen
					&& coordinator.layout.stage.webHostView.devtoolsState.dockSide == .right,
				"Switching back to warm-pooled tab A must restore docked-right DevTools"
			)

			// Close DevTools on tab A before testing Split & Peek.
			MockSDK.emitDevToolsStateChanged(
				profile: pHandle,
				tab: handleA,
				isOpen: false,
				isDocked: false,
				dockSide: RI_DEVTOOLS_DOCK_UNDOCKED
			)

			// --- Split View + warm pool ---
			coordinator.addItemToSplit(tabB.id, with: tabA.id)
			precondition(coordinator.layout.stage.isSplitMode, "Split View must be active for A + B")
			precondition(coordinator.state.attachedHandles.contains(handleA) && coordinator.state.attachedHandles.contains(handleB))

			// Switch from Split (A+B) to single tab C, then back to Split, then back to C.
			coordinator.activateItem(tabC.id)
			precondition(!coordinator.layout.stage.isSplitMode, "Switching to tab C must exit Split View")
			precondition(!coordinator.layout.stage.showsEmptyBackdrop, "Single tab C must not flash empty backdrop")
			precondition(coordinator.state.attachedHandles == [handleC])

			coordinator.activateItem(tabA.id)
			precondition(coordinator.layout.stage.isSplitMode, "Switching back to split member A must restore Split View")
			precondition(coordinator.state.attachedHandles.contains(handleA) && coordinator.state.attachedHandles.contains(handleB))

			coordinator.activateItem(tabC.id)
			precondition(!coordinator.layout.stage.isSplitMode)
			precondition(coordinator.state.attachedHandles == [handleC])

			// --- Peek + warm pool ---
			precondition(
				coordinator.openURLInPeek(url: "https://peek.example/", profileID: profile.id, sourceItemID: tabC.id),
				"Peek must present cleanly over warm-pooled single tab"
			)
			precondition(coordinator.state.activePeek != nil)
			precondition(coordinator.layout.stage.peekModel.isPresented)

			MockSDK.resetMetrics()
			coordinator.dismissPeek(restoreFocus: true)
			precondition(coordinator.state.activePeek == nil && !coordinator.layout.stage.peekModel.isPresented, "Peek must dismiss cleanly")
			precondition(MockSDK.focusedTabs.contains(handleC), "Dismissing Peek must restore focus to active tab C")
			precondition(!coordinator.layout.stage.showsEmptyBackdrop, "Active tab C must remain visible after Peek dismissal")
		}
	}

	// MARK: - 6. Warm-Pool Resize Isolation, Thumbnail Aspect Clamping & Failed Flush Retention

	private static func testWarmPoolHiddenViewResizeIsolationThumbnailAspectClampingAndFailedFlushRetention() {
		// 1. Extreme viewport aspect ratios clamp proportionally without squashing.
		let ultraWide = TabPreviewCache.captureTargetPixelSize(forViewportSize: NSSize(width: 2400, height: 200))
		precondition(max(ultraWide.width, ultraWide.height) <= 1024, "Ultra-wide capture target must respect max dimension 1024")
		let ultraWideRatio = ultraWide.width / max(1, ultraWide.height)
		precondition(abs(ultraWideRatio - 12.0) / 12.0 < 0.03,
		             "Ultra-wide viewport must clamp proportionally without squashing (got \(ultraWide), ratio=\(ultraWideRatio))")

		let ultraTall = TabPreviewCache.captureTargetPixelSize(forViewportSize: NSSize(width: 150, height: 1500))
		precondition(max(ultraTall.width, ultraTall.height) <= 1024, "Ultra-tall capture target must respect max dimension 1024")
		let ultraTallRatio = ultraTall.height / max(1, ultraTall.width)
		precondition(abs(ultraTallRatio - 10.0) / 10.0 < 0.03,
		             "Ultra-tall viewport must clamp proportionally without squashing (got \(ultraTall), ratio=\(ultraTallRatio))")

		let normal = TabPreviewCache.captureTargetPixelSize(forViewportSize: NSSize(width: 1200, height: 800))
		precondition(normal.width >= 312 && normal.height >= 208,
		             "Standard 3:2 viewport must cover minimum thumbnail dimensions (got \(normal))")
		precondition(abs((normal.width / normal.height) - 1.5) < 0.02,
		             "Standard 3:2 viewport must preserve exact aspect ratio (got \(normal))")

		// 2. PendingActivationPersistence.mergeOlder keeps newer updates while recovering untouched older ones.
		let spaceA = UUID()
		let spaceB = UUID()
		let item1 = UUID()
		let item2 = UUID()
		let item3 = UUID()
		var older = BrowserSessionCoordinator.PendingActivationPersistence()
		older.activeSpaceID = spaceA
		older.activeItemIDBySpaceID[spaceA] = item1
		older.activeItemIDBySpaceID[spaceB] = item2
		older.lastActiveAtByItemID[item1] = Date(timeIntervalSince1970: 100)
		older.lastActiveAtByItemID[item2] = Date(timeIntervalSince1970: 110)

		var newer = BrowserSessionCoordinator.PendingActivationPersistence()
		newer.activeItemIDBySpaceID[spaceA] = item3
		newer.lastActiveAtByItemID[item1] = Date(timeIntervalSince1970: 200)
		newer.mergeOlder(older)

		precondition(newer.activeSpaceID == spaceA, "mergeOlder must recover older activeSpaceID when newer has none")
		precondition(newer.activeItemIDBySpaceID[spaceA] == item3, "mergeOlder must keep newer activeItem for the same space")
		precondition(newer.activeItemIDBySpaceID[spaceB] == item2, "mergeOlder must preserve older activeItem for other spaces")
		precondition(newer.lastActiveAtByItemID[item1] == Date(timeIntervalSince1970: 200), "mergeOlder must keep newer timestamp")
		precondition(newer.lastActiveAtByItemID[item2] == Date(timeIntervalSince1970: 110), "mergeOlder must preserve older timestamp for other items")

		// 3. Window & sidebar resizes must NOT synchronously resize hidden warm-pooled web views;
		//    failed activation flushes must retain pending updates instead of dropping them.
		let store = try! WorkspaceStore.inMemory()
		try! store.bootstrapIfNeeded()
		let snap = try! store.loadSnapshot()
		let profile = snap.profiles[0]
		let space = snap.spaces[0]

		let tabA = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: profile.id, spaceID: space.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
		try! store.insertItem(tabA)
		try! store.insertItem(tabB)
		try! store.setActiveItem(spaceID: space.id, itemID: tabA.id)

		var api = MockSDK.makeAPI()
		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let pHandle = coordinator.profileHandle(for: profile.id)!
			MockSDK.emitProfileReady(profile: pHandle)

			coordinator.activateItem(tabB.id)
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!
			let viewA = MockSDK.viewsByTab[handleA]!
			let viewB = MockSDK.viewsByTab[handleB]!
			let pageHost = coordinator.layout.stage.webHostView.pageHostView

			precondition(!viewA.isHidden && viewB.isHidden && viewB.superview === pageHost,
			             "Tab A must be visible and Tab B must remain hidden in warm pool")

			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1080, height: 720)
			coordinator.layout.layoutSubtreeIfNeeded()

			let hiddenFrameBefore = viewB.frame
			let hiddenResizeCountBefore = viewB.setFrameSizeCount
			let visibleResizeCountBefore = viewA.setFrameSizeCount

			// Resize both the window container and the sidebar width.
			coordinator.layout.frame = NSRect(x: 0, y: 0, width: 1360, height: 840)
			coordinator.layout.layoutSubtreeIfNeeded()
			coordinator.layout.sidebarResize(to: 310)
			coordinator.layout.layoutSubtreeIfNeeded()

			precondition(viewA.setFrameSizeCount > visibleResizeCountBefore && viewA.frame == pageHost.bounds,
			             "Visible active web view must resize smoothly with stage bounds")
			precondition(viewB.setFrameSizeCount == hiddenResizeCountBefore && viewB.frame == hiddenFrameBefore,
			             "Hidden warm-pooled web views must not be synchronously resized during window or sidebar resizes")

			// Close store to force activation flush failure and ensure pending updates are retained.
			coordinator.flushPendingActivationPersistence()
			coordinator.activateItem(tabB.id)
			precondition(coordinator.pendingActivationPersistence.activeItemIDBySpaceID[space.id] == tabB.id)
			store.close()
			coordinator.flushPendingActivationPersistence()
			precondition(
				!coordinator.pendingActivationPersistence.isEmpty
					&& coordinator.pendingActivationPersistence.activeItemIDBySpaceID[space.id] == tabB.id,
				"Failed activation persistence flush must retain pending updates for retry"
			)
		}
	}
}
