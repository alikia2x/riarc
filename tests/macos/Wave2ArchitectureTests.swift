import AppKit
import Foundation
import SQLite3

enum Wave2ArchitectureTests {
	private static func makeHost(withWave1ACapabilities: Bool = true) -> TestSDKHost {
		var caps: UInt64 = UInt64(RI_CAP_FAVICON)
			| UInt64(RI_CAP_DEVTOOLS)
			| UInt64(RI_CAP_DEVTOOLS_HOSTING)
			| UInt64(RI_CAP_PAGE_CAPTURE)
			| UInt64(RI_CAP_SITE_DATA)
			| UInt64(RI_CAP_HISTORY)
			| UInt64(RI_CAP_DOCK_MENU)
			| UInt64(RI_CAP_WINDOW_HOST)
			| UInt64(RI_CAP_DOWNLOADS)
			| UInt64(RI_CAP_PERMISSIONS)
		if withWave1ACapabilities {
			caps |= SDKBridge.capabilityNavigationLifecycle
			caps |= SDKBridge.capabilityEditableState
		}
		return TestSDKHost(capabilities: caps)
	}

	private static func emitNavAborted(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		url: String,
		netErrorCode: Int32 = -3
	) {
		url.withCString { cURL in
			var nav = ri_navigation_data()
			nav.struct_size = UInt32(MemoryLayout<ri_navigation_data>.size)
			nav.net_error_code = netErrorCode
			withUnsafePointer(to: &nav) { navPtr in
				host.emitEvent { event in
					event.type = RI_NAVIGATION_ABORTED
					event.profile = profile
					event.tab = tab
					event.url = cURL
					event.code = netErrorCode
					event.navigation = navPtr
				}
			}
		}
	}

	private static func emitSiteDataCleared(
		on host: TestSDKHost,
		profile: ri_handle,
		origin: String,
		scope: ri_site_data_scope,
		ok: Bool = true
	) {
		origin.withCString { cOrigin in
			host.emitEvent { event in
				event.type = RI_SITE_DATA_CLEARED
				event.profile = profile
				event.url = cOrigin
				event.boolean_flag = Int32(scope.rawValue)
				event.code = Int32((ok ? RI_OK : RI_FAILED).rawValue)
			}
		}
	}

	private static func emitHistoryCleared(
		on host: TestSDKHost,
		profile: ri_handle,
		all: Bool,
		url: String = "",
		ok: Bool = true
	) {
		url.withCString { cURL in
			host.emitEvent { event in
				event.type = RI_HISTORY_CLEARED
				event.profile = profile
				event.boolean_flag = all ? 1 : 0
				event.url = all ? nil : cURL
				event.code = Int32((ok ? RI_OK : RI_FAILED).rawValue)
			}
		}
	}

	private static func emitPermissionRequested(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		origin: String
	) {
		host.emit(
			RI_PERMISSION_REQUESTED,
			profile: profile,
			tab: tab,
			code: Int32(RI_PERMISSION_GEOLOCATION.rawValue),
			requestID: requestID,
			url: origin
		)
	}

	private static func emitPermissionCancelled(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64
	) {
		host.emit(RI_PERMISSION_CANCELLED, profile: profile, tab: tab, requestID: requestID)
	}

	private static func emitNavState(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		canGoBack: Bool,
		canGoForward: Bool
	) {
		var flags: Int32 = 0
		if canGoBack { flags |= Int32(RI_NAV_CAN_GO_BACK) }
		if canGoForward { flags |= Int32(RI_NAV_CAN_GO_FORWARD) }
		host.emit(RI_NAV_STATE_CHANGED, profile: profile, tab: tab, code: flags)
	}

	private static func makePNG(color: NSColor = .systemBlue) -> Data {
		let bitmap = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: 16,
			pixelsHigh: 16,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		let resolved = BrowserAppearance.resolveDeviceRGB(color)
		for x in 0..<16 {
			for y in 0..<16 {
				bitmap.setColor(resolved, atX: x, y: y)
			}
		}
		return bitmap.representation(using: .png, properties: [:])!
	}

	static func runAll() {
		testUniversalUndoRoundTripsAcrossAllWorkspaceActions()
		testUniversalUndoProfileDeletionPruningAndCmdShiftTNoDuplicates()
		testFocusAwareCmdZAndEditMenuRouting()
		testCommittedAndAbortedNavigationAndFaviconPageURLIsolation()
		testAsyncSiteDataAndHistoryClearingPermissionAndScriptCancellation()
		testHandleLeakGuardsValidationAndAtomicNestedSavepoint()
		testDecoupledStreamsSplitPeekContextMenuTabSwitcherCaptureAndDockMenu()
	}

	// MARK: - 1. Universal Undo Round-Trips Across All Workspace Mutations

	private static func testUniversalUndoRoundTripsAcrossAllWorkspaceActions() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p1.id, name: "Projects", sortOrder: 1)
		let sWork = SpaceRecord(profileID: p2.id, name: "Work Space", sortOrder: 2)
		let pin1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/home",
			currentURL: "https://docs.example/away",
			sortOrder: 0
		)
		let today1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .today,
			kind: .tab,
			title: "Today 1",
			currentURL: "https://today1.example/",
			sortOrder: 0
		)
		let today2 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .today,
			kind: .tab,
			title: "Today 2",
			currentURL: "https://today2.example/",
			sortOrder: 1
		)
		try! store.applyImport(
			profiles: [p1, p2],
			spaces: [s1, s2, sWork],
			items: [pin1, today1, today2],
			setActiveSpaceID: s1.id
		)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)

			func assertUndoRedoRoundTrip(_ label: String, verifyAfter: () -> Void, verifyBefore: () -> Void) {
				verifyAfter()
				precondition(coordinator.undoWorkspaceAction(), "undo failed for \(label)")
				verifyBefore()
				precondition(coordinator.redoWorkspaceAction(), "redo failed for \(label)")
				verifyAfter()
			}

			// Folder create / rename / appearance / duplicate
			let createdFolder = try! coordinator.createFolder(title: "Alpha", spaceID: s1.id)
			assertUndoRedoRoundTrip(
				"createFolder",
				verifyAfter: { precondition(coordinator.snapshot.items.contains { $0.id == createdFolder.id }) },
				verifyBefore: { precondition(!coordinator.snapshot.items.contains { $0.id == createdFolder.id }) }
			)

			try! coordinator.renameFolder(createdFolder.id, title: "Beta")
			assertUndoRedoRoundTrip(
				"renameFolder",
				verifyAfter: { precondition(coordinator.state.item(for: createdFolder.id)?.title == "Beta") },
				verifyBefore: { precondition(coordinator.state.item(for: createdFolder.id)?.title == "Alpha") }
			)

			try! coordinator.updateFolderAppearance(createdFolder.id, iconName: "star", colorTintHex: "#FF5500")
			assertUndoRedoRoundTrip(
				"updateFolderAppearance",
				verifyAfter: {
					let f = coordinator.state.item(for: createdFolder.id)!
					precondition(f.iconName == "star" && f.colorTintHex == "#FF5500")
				},
				verifyBefore: {
					let f = coordinator.state.item(for: createdFolder.id)!
					precondition(f.iconName == "folder" && f.colorTintHex == nil)
				}
			)

			let dupFolder = coordinator.duplicateItem(createdFolder.id)!
			assertUndoRedoRoundTrip(
				"duplicateFolder",
				verifyAfter: { precondition(coordinator.state.item(for: dupFolder.id) != nil) },
				verifyBefore: { precondition(coordinator.state.item(for: dupFolder.id) == nil) }
			)

			// Edit item icon, anchor URL, replace anchor URL, reset to anchor
			coordinator.updateItemIcon(pin1.id, iconName: "book")
			assertUndoRedoRoundTrip(
				"updateItemIcon",
				verifyAfter: { precondition(coordinator.state.item(for: pin1.id)?.iconName == "book") },
				verifyBefore: { precondition(coordinator.state.item(for: pin1.id)?.iconName == nil) }
			)

			coordinator.setItemAnchorURL(pin1.id, anchorURL: "https://docs.example/v2")
			assertUndoRedoRoundTrip(
				"setItemAnchorURL",
				verifyAfter: { precondition(coordinator.state.item(for: pin1.id)?.anchorURL == "https://docs.example/v2") },
				verifyBefore: { precondition(coordinator.state.item(for: pin1.id)?.anchorURL == "https://docs.example/home") }
			)

			coordinator.activateItem(pin1.id)
			coordinator.resetItemToAnchor(pin1.id)
			assertUndoRedoRoundTrip(
				"resetItemToAnchor",
				verifyAfter: { precondition(coordinator.state.item(for: pin1.id)?.currentURL == "https://docs.example/v2") },
				verifyBefore: { precondition(coordinator.state.item(for: pin1.id)?.currentURL == "https://docs.example/away") }
			)

			// Manual sleep tab -> undo wakes & restores active selection
			coordinator.activateItem(today1.id)
			precondition(coordinator.sleepItem(today1.id))
			assertUndoRedoRoundTrip(
				"sleepItem",
				verifyAfter: {
					precondition(coordinator.state.item(for: today1.id)?.isSleeping == true)
					precondition(coordinator.liveHandle(for: today1.id) == nil)
				},
				verifyBefore: {
					precondition(coordinator.state.item(for: today1.id)?.isSleeping == false)
					precondition(coordinator.activeItem?.id == today1.id)
				}
			)
			precondition(coordinator.undoWorkspaceAction()) // wake today1 back up

			// Space create / theme / reorder / reassign profile
			let createdSpace = try! coordinator.createSpace(profileID: p1.id, name: "Lab")
			assertUndoRedoRoundTrip(
				"createSpace",
				verifyAfter: { precondition(coordinator.state.space(for: createdSpace.id) != nil) },
				verifyBefore: { precondition(coordinator.state.space(for: createdSpace.id) == nil) }
			)

			try! coordinator.updateSpaceTheme(createdSpace.id, theme: .ocean, iconName: "flame")
			assertUndoRedoRoundTrip(
				"updateSpaceTheme",
				verifyAfter: {
					let sp = coordinator.state.space(for: createdSpace.id)!
					precondition(sp.theme == .ocean && sp.iconName == "flame")
				},
				verifyBefore: {
					let sp = coordinator.state.space(for: createdSpace.id)!
					precondition(sp.theme == .default && sp.iconName == "sparkles")
				}
			)

			let originalSpaceOrder = coordinator.snapshot.spaces.map(\.id)
			let reversedSpaceOrder = Array(originalSpaceOrder.reversed())
			try! coordinator.reorderSpaces(orderedSpaceIDs: reversedSpaceOrder)
			assertUndoRedoRoundTrip(
				"reorderSpaces",
				verifyAfter: { precondition(coordinator.snapshot.spaces.map(\.id) == reversedSpaceOrder) },
				verifyBefore: { precondition(coordinator.snapshot.spaces.map(\.id) == originalSpaceOrder) }
			)

			try! coordinator.reassignSpaceProfile(createdSpace.id, to: p2.id)
			assertUndoRedoRoundTrip(
				"reassignSpaceProfile",
				verifyAfter: { precondition(coordinator.state.space(for: createdSpace.id)?.profileID == p2.id) },
				verifyBefore: { precondition(coordinator.state.space(for: createdSpace.id)?.profileID == p1.id) }
			)

			// Folder -> Space and Space -> Folder
			let turnedSpace = coordinator.turnFolderIntoSpace(createdFolder.id)!
			assertUndoRedoRoundTrip(
				"turnFolderIntoSpace",
				verifyAfter: {
					precondition(coordinator.state.space(for: turnedSpace.id) != nil)
					precondition(coordinator.state.item(for: createdFolder.id) == nil)
					precondition(coordinator.activeSpace?.id == turnedSpace.id)
				},
				verifyBefore: {
					precondition(coordinator.state.space(for: turnedSpace.id) == nil)
					precondition(coordinator.state.item(for: createdFolder.id) != nil)
					precondition(coordinator.activeSpace?.id == s1.id)
				}
			)
			precondition(coordinator.undoWorkspaceAction()) // back to s1 with createdFolder

			let exportedFolder = coordinator.exportSpaceIntoFolder(s1.id, targetSpaceID: s2.id)!
			assertUndoRedoRoundTrip(
				"exportSpaceIntoFolder",
				verifyAfter: { precondition(coordinator.state.item(for: exportedFolder.id) != nil) },
				verifyBefore: { precondition(coordinator.state.item(for: exportedFolder.id) == nil) }
			)

			// Split View: splitItems, updateSplitRatios, reorderSplitPane, removeItemFromSplit, unsplitGroup, cross-space addItemToSplit
			let splitGroup = coordinator.splitItems([today1.id, today2.id])!
			assertUndoRedoRoundTrip(
				"splitItems",
				verifyAfter: { precondition(coordinator.state.splitGroup(for: splitGroup.id) != nil) },
				verifyBefore: { precondition(coordinator.state.splitGroup(for: splitGroup.id) == nil) }
			)

			coordinator.updateSplitRatios(groupID: splitGroup.id, ratios: [0.7, 0.3])
			assertUndoRedoRoundTrip(
				"updateSplitRatios",
				verifyAfter: {
					let ratios = coordinator.state.splitGroup(for: splitGroup.id)!.ratios
					precondition(abs(ratios[0] - 0.7) < 0.01)
				},
				verifyBefore: {
					let ratios = coordinator.state.splitGroup(for: splitGroup.id)!.ratios
					precondition(abs(ratios[0] - 0.5) < 0.01)
				}
			)

			precondition(coordinator.reorderSplitPane(groupID: splitGroup.id, itemID: today2.id, toIndex: 0))
			assertUndoRedoRoundTrip(
				"reorderSplitPane",
				verifyAfter: { precondition(coordinator.state.splitMembers(for: splitGroup.id).map(\.id) == [today2.id, today1.id]) },
				verifyBefore: { precondition(coordinator.state.splitMembers(for: splitGroup.id).map(\.id) == [today1.id, today2.id]) }
			)

			// Cross-space move + addItemToSplit in ONE atomic undoable transaction!
			let s2Tab = SidebarItemRecord(profileID: p1.id, spaceID: s2.id, section: .today, kind: .tab, title: "S2", currentURL: "https://s2.example/", sortOrder: 0)
			try! store.insertItem(s2Tab)
			try! coordinator.reloadSnapshot()
			coordinator.addItemToSplit(s2Tab.id, with: today1.id)
			assertUndoRedoRoundTrip(
				"crossSpaceAddItemToSplit",
				verifyAfter: {
					precondition(coordinator.state.item(for: s2Tab.id)?.spaceID == s1.id)
					precondition(coordinator.state.splitMembers(for: splitGroup.id).count == 3)
				},
				verifyBefore: {
					precondition(coordinator.state.item(for: s2Tab.id)?.spaceID == s2.id)
					precondition(coordinator.state.splitMembers(for: splitGroup.id).count == 2)
				}
			)

			// Archive delete & clear undo
			coordinator.closeItem(today2.id)
			let archiveID = coordinator.state.streams.archives.first!.id
			coordinator.deleteArchive(archiveID)
			assertUndoRedoRoundTrip(
				"deleteArchive",
				verifyAfter: { precondition(!coordinator.state.streams.archives.contains { $0.id == archiveID }) },
				verifyBefore: { precondition(coordinator.state.streams.archives.contains { $0.id == archiveID }) }
			)
			precondition(coordinator.undoWorkspaceAction()) // archive is back
			coordinator.clearArchives()
			assertUndoRedoRoundTrip(
				"clearArchives",
				verifyAfter: { precondition(coordinator.state.streams.archives.isEmpty) },
				verifyBefore: { precondition(coordinator.state.streams.archives.contains { $0.id == archiveID }) }
			)

			// Cross-profile move undo
			coordinator.moveItemToSpace(pin1.id, spaceID: sWork.id, section: .pinned)
			assertUndoRedoRoundTrip(
				"crossProfileMoveItem",
				verifyAfter: { precondition(coordinator.state.item(for: pin1.id)?.profileID == p2.id) },
				verifyBefore: { precondition(coordinator.state.item(for: pin1.id)?.profileID == p1.id) }
			)

			// Remove pinned tab undo
			coordinator.removePinnedItem(pin1.id)
			assertUndoRedoRoundTrip(
				"removePinnedItem",
				verifyAfter: { precondition(coordinator.state.item(for: pin1.id) == nil) },
				verifyBefore: { precondition(coordinator.state.item(for: pin1.id) != nil) }
			)
		}
	}

	// MARK: - 2. Profile Deletion Pruning & Cmd+Shift+T Zero-Duplicate Undo

	private static func testUniversalUndoProfileDeletionPruningAndCmdShiftTNoDuplicates() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Work", sortOrder: 1)
		let t1 = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "One", currentURL: "https://one.example/", sortOrder: 0)
		let t2 = SidebarItemRecord(profileID: p2.id, spaceID: s2.id, section: .today, kind: .tab, title: "Work Tab", currentURL: "https://work.example/", sortOrder: 0)
		try! store.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [t1, t2], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			host.emitProfileReady(coordinator.profileHandle(for: p1.id)!)

			// 1. Close Today tab -> Cmd+Shift+T (reopenLastClosedTab) -> Cmd+Z must NOT create duplicates!
			coordinator.closeItem(t1.id)
			precondition(coordinator.snapshot.items.filter { $0.spaceID == s1.id && $0.section == .today }.isEmpty)
			let reopened = coordinator.reopenLastClosedTab()!
			precondition(coordinator.snapshot.items.filter { $0.spaceID == s1.id && $0.section == .today }.count == 1)
			precondition(coordinator.undoWorkspaceAction()) // Undoes Reopen Tab
			precondition(coordinator.state.item(for: reopened.id) == nil)
			precondition(coordinator.snapshot.items.filter { $0.spaceID == s1.id && $0.section == .today }.isEmpty)
			precondition(coordinator.undoWorkspaceAction()) // Undoes Close Tab
			let restoredToday = coordinator.snapshot.items.filter { $0.spaceID == s1.id && $0.section == .today }
			precondition(restoredToday.map(\.id) == [t1.id],
			             "Undoing Cmd+Shift+T followed by Close Tab must yield exactly one restored tab with zero duplicates")

			// 2. Profile deletion prunes undo entries referencing deleted profile and clears redo stack.
			try! coordinator.renameSpace(s1.id, name: "Personal Renamed")
			try! coordinator.renameSpace(s2.id, name: "Work Renamed")
			let redoAnchor = try! coordinator.createFolder(title: "Redo Candidate", spaceID: s1.id)
			precondition(coordinator.undoWorkspaceAction()) // pushes createFolder onto redo stack
			precondition(coordinator.undoStack.canRedo)
			precondition(coordinator.state.item(for: redoAnchor.id) == nil)

			try! coordinator.deleteProfile(p2.id)
			precondition(!coordinator.undoStack.canRedo, "Irreversible profile deletion must clear redo stack")
			precondition(coordinator.undoStack.undoActionName == "Rename Space")
			precondition(coordinator.undoWorkspaceAction()) // Must undo s1 rename, NOT pruned s2 rename!
			precondition(coordinator.state.space(for: s1.id)?.name == "Personal",
			             "Surviving undo entries for other profiles must remain intact after profile deletion")
		}
	}

	// MARK: - 3. Focus-Aware Cmd+Z / Shift+Cmd+Z & Edit Menu Routing

	private static func testFocusAwareCmdZAndEditMenuRouting() {
		let host = makeHost(withWave1ACapabilities: true)
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let tab = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "Docs", currentURL: "https://docs.example/", sortOrder: 0)
		s1.activeItemID = tab.id
		try! store.applyImport(profiles: [p1], spaces: [s1], items: [tab], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)
			let tabHandle = coordinator.liveHandle(for: tab.id)!

			let undoItem = NSMenuItem(title: "Undo", action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)), keyEquivalent: "z")
			undoItem.representedObject = BrowserCommand.undoWorkspace
			let redoItem = NSMenuItem(title: "Redo", action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)), keyEquivalent: "Z")
			redoItem.representedObject = BrowserCommand.redoWorkspace

			// 1. Empty undo stack defaults to standard "Undo" / "Redo" titles and disabled state.
			precondition(!coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo")
			precondition(!coordinator.validateMenuItem(redoItem) && redoItem.title == "Redo")

			// Create an undoable action (Create Folder).
			let folder = try! coordinator.createFolder(title: "Work", spaceID: s1.id)
			precondition(coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo New Folder")

			// 2. Web page focused + DOM input editable -> dispatches Chromium Undo/Redo without triggering workspace undo!
			let webView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
			coordinator.layout.stage.webHostView.pageHostView.addSubview(webView)
			coordinator.window.makeFirstResponder(webView)
			host.editableByTab[tabHandle] = true

			precondition(!coordinator.shouldRouteKeyEquivalentToWebView(.undoWorkspace),
			             "When RI_CAP_EDITABLE_STATE is available, perform() deterministically routes Cmd+Z")
			precondition(coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo")
			coordinator.perform(.undoWorkspace)
			precondition(host.editCommands.last?.tab == tabHandle && host.editCommands.last?.command == "Undo")
			precondition(coordinator.state.item(for: folder.id) != nil,
			             "Editable web input Cmd+Z must NOT trigger workspace undo")
			coordinator.perform(.redoWorkspace)
			precondition(host.editCommands.last?.command == "Redo")

			// 3. Web page focused + NON-editable DOM -> triggers workspace undo directly!
			host.editableByTab[tabHandle] = false
			precondition(coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo New Folder")
			coordinator.perform(.undoWorkspace)
			precondition(coordinator.state.item(for: folder.id) == nil,
			             "Non-editable web page Cmd+Z must trigger workspace undo")
			precondition(coordinator.validateMenuItem(redoItem) && redoItem.title == "Redo New Folder")
			coordinator.perform(.redoWorkspace)
			precondition(coordinator.state.item(for: folder.id) != nil)

			// 4. Auxiliary / Settings key window -> stays strictly in AppKit, never triggers workspace undo!
			let auxWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
			let auxText = NSTextView(frame: NSRect(x: 0, y: 0, width: 180, height: 60))
			auxText.isEditable = true
			auxText.allowsUndo = true
			auxWindow.contentView?.addSubview(auxText)
			auxWindow.makeFirstResponder(auxText)
			coordinator.keyWindowProvider = { auxWindow }
			precondition(!coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo",
			             "Auxiliary window with empty text UndoManager must not expose workspace undo")
			coordinator.performMenuCommand(undoItem)
			precondition(coordinator.state.item(for: folder.id) != nil,
			             "Auxiliary window Edit -> Undo must never trigger workspace undo")

			// 5. AppKit text field inside main window -> native text undo, never workspace undo!
			coordinator.keyWindowProvider = { coordinator.window }
			let sidebarText = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
			sidebarText.isEditable = true
			sidebarText.allowsUndo = true
			coordinator.layout.sidebar.addSubview(sidebarText)
			coordinator.window.makeFirstResponder(sidebarText)
			precondition(!coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo")
			coordinator.performMenuCommand(undoItem)
			precondition(coordinator.state.item(for: folder.id) != nil)
			sidebarText.removeFromSuperview()

			// 6. Docked DevTools first responder -> dispatches DevTools Undo/Redo!
			let dtView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
			coordinator.layout.stage.webHostView.devtoolsHostView.addSubview(dtView)
			coordinator.window.makeFirstResponder(dtView)
			precondition(coordinator.validateMenuItem(undoItem) && undoItem.title == "Undo")
			coordinator.performMenuCommand(undoItem)
			precondition(host.devtoolsEditCommands.last?.tab == tabHandle
				&& host.devtoolsEditCommands.last?.command == "Undo")
			precondition(coordinator.state.item(for: folder.id) != nil)
			dtView.removeFromSuperview()
			webView.removeFromSuperview()
		}
	}

	// MARK: - 4. Committed vs Aborted Navigation & Favicon page_url Isolation

	private static func testCommittedAndAbortedNavigationAndFaviconPageURLIsolation() {
		let host = makeHost(withWave1ACapabilities: true)
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let tab = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "Origin", currentURL: "https://origin.example/v1", sortOrder: 0)
		s1.activeItemID = tab.id
		try! store.applyImport(profiles: [p1], spaces: [s1], items: [tab], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)
			let tabHandle = coordinator.liveHandle(for: tab.id)!

			// 1. Provisional RI_NAVIGATION_STARTED stays in live runtime only (never persisted to SQLite).
			host.emit(RI_NAVIGATION_STARTED, profile: p1Handle, tab: tabHandle, url: "https://provisional.example/load")
			precondition(coordinator.state.tabRuntime.provisionalURL(forHandle: tabHandle) == "https://provisional.example/load")
			precondition(coordinator.state.item(for: tab.id)?.currentURL == "https://origin.example/v1",
			             "RI_NAVIGATION_STARTED must NEVER persist provisional URL into SQLite or item.currentURL")
			precondition(try! store.loadSnapshot().items.first { $0.id == tab.id }?.currentURL == "https://origin.example/v1")

			// 2. Overlapping navigation: second navigation starts, then first aborts -> must NOT clear second provisional URL!
			host.emit(RI_NAVIGATION_STARTED, profile: p1Handle, tab: tabHandle, url: "https://winner.example/page")
			emitNavAborted(on: host, profile: p1Handle, tab: tabHandle, url: "https://provisional.example/load")
			precondition(coordinator.state.tabRuntime.provisionalURL(forHandle: tabHandle) == "https://winner.example/page",
			             "Aborted earlier navigation must not clobber newer provisional URL")

			// Aborting winner clears provisionalURL without corrupting committed URL.
			emitNavAborted(on: host, profile: p1Handle, tab: tabHandle, url: "https://winner.example/page")
			precondition(coordinator.state.tabRuntime.provisionalURL(forHandle: tabHandle) == nil)
			precondition(coordinator.state.item(for: tab.id)?.currentURL == "https://origin.example/v1",
			             "RI_NAVIGATION_ABORTED must preserve committed URL")

			// 3. Cross-document RI_NAVIGATION_COMMITTED persists URL, clears pending permissions, updates documentEpoch.
			emitPermissionRequested(on: host, profile: p1Handle, tab: tabHandle, requestID: 42, origin: "https://origin.example")
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab.id)?.pendingPermissions.count == 1)
			host.emitNavigationCommitted(profile: p1Handle, tab: tabHandle, url: "https://spa.example/home", documentEpoch: 7, isSameDocument: false)
			precondition(coordinator.state.item(for: tab.id)?.currentURL == "https://spa.example/home")
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab.id)?.documentEpoch == 7)
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab.id)?.pendingPermissions.isEmpty == true,
			             "Cross-document commit must clear stale pending permissions")

			// 4. Same-document SPA commit updates URL & notifies history stream without dropping permissions.
			let histGenBeforeSPA = coordinator.historySyncGeneration
			host.emitNavigationCommitted(profile: p1Handle, tab: tabHandle, url: "https://spa.example/home#section-2", documentEpoch: 7, isSameDocument: true)
			precondition(coordinator.state.item(for: tab.id)?.currentURL == "https://spa.example/home#section-2")
			precondition(coordinator.historySyncGeneration == histGenBeforeSPA &+ 1,
			             "SPA same-document commit must notify history stream")

			// 5. RI_FAVICON_CHANGED routes using event.page_url (NOT mismatched item.currentURL).
			let png = makePNG(color: .systemGreen)
			host.emitFaviconChanged(
				profile: p1Handle,
				tab: tabHandle,
				pngData: png,
				iconURL: "https://committed-favicon.example/favicon.ico",
				pageURL: "https://committed-favicon.example/app"
			)
			let favStore = coordinator.state.profileRuntime.faviconStore(forProfileID: p1.id)!
			precondition(favStore.image(forPageURL: "https://committed-favicon.example/app") != nil,
			             "RI_FAVICON_CHANGED must store icon under event.page_url in per-profile FaviconStore")
			precondition(favStore.image(forPageURL: "https://spa.example/home#section-2") == nil,
			             "RI_FAVICON_CHANGED must not attribute icon to an unrelated currentURL when event.page_url is provided")
		}
	}

	// MARK: - 5. Async Site Data / History Clear, Permission & Script Cancellation

	private static func testAsyncSiteDataAndHistoryClearingPermissionAndScriptCancellation() {
		let host = makeHost(withWave1ACapabilities: true)
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		var s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let tab = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "App", currentURL: "https://app.example/dashboard", sortOrder: 0)
		s1.activeItemID = tab.id
		try! store.applyImport(profiles: [p1], spaces: [s1], items: [tab], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)
			let tabHandle = coordinator.liveHandle(for: tab.id)!

			// 1. emptyCacheAndHardReloadActiveTab waits for RI_SITE_DATA_CLEARED (CACHE) before reloading.
			host.resetRecordedCalls()
			coordinator.emptyCacheAndHardReloadActiveTab()
			precondition(host.clearedSiteCacheCalls.count == 1)
			precondition(host.reloadedCalls.isEmpty,
			             "emptyCacheAndHardReloadActiveTab must wait for async RI_SITE_DATA_CLEARED before reloading")
			emitSiteDataCleared(on: host, profile: p1Handle, origin: "https://app.example", scope: RI_SITE_DATA_SCOPE_CACHE)
			precondition(host.reloadedCalls.count == 1 && host.reloadedCalls[0].ignoreCache == true,
			             "RI_SITE_DATA_CLEARED (CACHE) must trigger hard reload")

			// 2. clearCookiesAndRefreshActiveTab waits for RI_SITE_DATA_CLEARED (COOKIES) before reloading.
			host.resetRecordedCalls()
			coordinator.clearCookiesAndRefreshActiveTab()
			precondition(host.clearedSiteCookiesCalls.count == 1)
			precondition(host.reloadedCalls.isEmpty,
			             "clearCookiesAndRefreshActiveTab must wait for async RI_SITE_DATA_CLEARED before reloading")
			emitSiteDataCleared(on: host, profile: p1Handle, origin: "https://app.example", scope: RI_SITE_DATA_SCOPE_COOKIES)
			precondition(host.reloadedCalls.count == 1 && host.reloadedCalls[0].ignoreCache == false)

			// 3. clearHistory waits for RI_HISTORY_CLEARED before clearing FaviconStore associations.
			let favStore = coordinator.state.profileRuntime.faviconStore(forProfileID: p1.id)!
			_ = favStore.ingest(makePNG(), pageURL: "https://app.example/dashboard", iconURL: nil)
			coordinator.clearHistory(for: p1.id)
			precondition(favStore.image(forPageURL: "https://app.example/dashboard") != nil,
			             "clearHistory must wait for async RI_HISTORY_CLEARED before clearing cached associations")
			emitHistoryCleared(on: host, profile: p1Handle, all: true)
			precondition(favStore.image(forPageURL: "https://app.example/dashboard") == nil,
			             "RI_HISTORY_CLEARED must finalize history clear and invalidate FaviconStore")

			// 4. RI_PERMISSION_CANCELLED cancels matching pending permission prompt on both regular & Peek tabs.
			emitPermissionRequested(on: host, profile: p1Handle, tab: tabHandle, requestID: 77, origin: "https://app.example")
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab.id)?.pendingPermissions.count == 1)
			emitPermissionCancelled(on: host, profile: p1Handle, tab: tabHandle, requestID: 77)
			precondition(coordinator.state.tabRuntime.runtime(forItemID: tab.id)?.pendingPermissions.isEmpty == true)

			precondition(coordinator.openURLInPeek(url: "https://peek.example/", profileID: p1.id, sourceItemID: tab.id))
			let peekHandle = coordinator.state.activePeekTabHandle!
			emitPermissionRequested(on: host, profile: p1Handle, tab: peekHandle, requestID: 88, origin: "https://peek.example")
			precondition(coordinator.state.activePeek?.pendingPermissions.count == 1)
			emitPermissionCancelled(on: host, profile: p1Handle, tab: peekHandle, requestID: 88)
			precondition(coordinator.state.activePeek?.pendingPermissions.isEmpty == true)
			coordinator.dismissPeek(restoreFocus: false)

			// 5. RI_SCRIPT_RESULT with RI_CANCELLED delivers .cancelled outcome.
			let tracker = JavaScriptRequestTracker()
			var receivedOutcome: ScriptEvaluationOutcome?
			let reqID = tracker.allocateRequestID()
			tracker.register(requestID: reqID, itemID: tab.id, tabHandle: tabHandle) { receivedOutcome = $0 }
			tracker.handleScriptResult(requestID: reqID, tabHandle: tabHandle, code: Int32(RI_CANCELLED.rawValue), text: nil)
			precondition(receivedOutcome == .cancelled, "RI_CANCELLED script result must map to .cancelled outcome")
		}
	}

	// MARK: - 6. Handle-Leak Guards, Validation & Atomic Nested SAVEPOINT

	private static func testHandleLeakGuardsValidationAndAtomicNestedSavepoint() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Work", sortOrder: 1)
		try! store.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [], setActiveSpaceID: s1.id)

		// 1. Atomic nested SAVEPOINT rolls back inner failure cleanly without corrupting outer transaction.
		do {
			try store.withTransaction {
				let outerFolder = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .folder, title: "Outer", sortOrder: 0)
				try store.insertItem(outerFolder)
				do {
					try store.withTransaction {
						let innerFolder = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .pinned, kind: .folder, title: "Inner", sortOrder: 1)
						try store.insertItem(innerFolder)
						throw WorkspaceStoreError.invalidInput("Simulated inner failure")
					}
				} catch {
					// Inner savepoint rolled back; outer continues.
				}
			}
			let items = try store.loadSnapshot().items
			precondition(items.map(\.title) == ["Outer"],
			             "Nested SAVEPOINT rollback must revert only inner work while preserving outer transaction")
		} catch {
			preconditionFailure("Nested SAVEPOINT test failed: \(error)")
		}

		// 2. Throwing onBeforeTransaction aborts mutation before touching SQLite.
		store.onBeforeTransaction = {
			throw WorkspaceStoreError.invalidInput("Pre-transaction flush failed")
		}
		var didThrow = false
		do {
			var updatedSpace = s1
			updatedSpace.name = "Should Not Commit"
			try store.updateSpace(updatedSpace)
		} catch {
			didThrow = true
		}
		store.onBeforeTransaction = nil
		precondition(didThrow)
		precondition(try! store.loadSnapshot().spaces.first { $0.id == s1.id }?.name == "Personal",
		             "Throwing onBeforeTransaction must prevent SQLite mutation")

		host.registerLiveTab(9999)
		host.registerLiveTab(8888)
		host.withAPI(customize: { api in
			api.tab_attach = { _, _ in RI_FAILED }
			api.profile_close = { _ in RI_FAILED }
		}) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)

			// 3. Uncommitted handle leak guard: insertTodayTab closes handle if profile has no space.
			host.resetRecordedCalls()
			let inserted = coordinator.insertTodayTab(
				handle: 9999,
				profileID: UUID(),
				sourceItem: nil,
				url: "https://orphan.example/",
				title: "Orphan",
				insertAtTopByDefault: true,
				inBackground: false
			)
			precondition(!inserted)
			precondition(host.closedTabs.contains(9999),
			             "insertTodayTab must close uncommitted Chromium handle on failure")

			// 4. Failed tab_attach must not record handle as attached (and presentPeek closes unattached handle).
			host.resetRecordedCalls()
			coordinator.presentPeek(handle: 8888, profileID: p1.id, sourceItemID: nil, url: "https://peek-fail.example/", title: "Fail")
			precondition(coordinator.state.activePeek == nil)
			precondition(host.closedTabs.contains(8888),
			             "presentPeek must close uncommitted handle when tab_attach fails")

			// 5. Failed profile_close aborts deleteProfile without mutating SQLite or calling profile_delete_data!
			coordinator.openProfileIfNeeded(p2.id)
			let p2Handle = coordinator.profileHandle(for: p2.id)!
			host.emitProfileReady(p2Handle)
			host.resetRecordedCalls()
			var deleteThrew = false
			do {
				try coordinator.deleteProfile(p2.id)
			} catch {
				deleteThrew = true
			}
			precondition(deleteThrew, "deleteProfile must throw when profile_close fails")
			precondition(try! store.loadSnapshot().profiles.contains { $0.id == p2.id },
			             "Failed profile_close must abort deleteProfile without deleting profile from SQLite")
			precondition(host.deletedProfileKeys.isEmpty,
			             "Failed profile_close must never invoke profile_delete_data")
		}
	}

	// MARK: - 7. Decoupled Streams, Split/Peek Context Menu, Capture Race, Window Host & Dock Menu

	private static func testDecoupledStreamsSplitPeekContextMenuTabSwitcherCaptureAndDockMenu() {
		let host = makeHost(withWave1ACapabilities: true)
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p1.id, name: "Design", sortOrder: 1)
		let tabA = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "A", currentURL: "https://a.example/", sortOrder: 0)
		let tabB = SidebarItemRecord(profileID: p1.id, spaceID: s1.id, section: .today, kind: .tab, title: "B", currentURL: "https://b.example/", sortOrder: 1)
		try! store.applyImport(profiles: [p1], spaces: [s1, s2], items: [tabA, tabB], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)

			// 1. Headless window host registration + active/tab sync.
			precondition(host.registeredWindows.contains { $0.profile == p1Handle },
			             "RI_PROFILE_READY must register native ArcWindow into headless SdkBrowserHost")
			let winHandle = host.registeredWindows.first { $0.profile == p1Handle }!.window
			precondition(host.windowActiveCalls.last(where: { $0.window == winHandle })?.active == true)

			// 2. Native Arc-style Dock menu callback (zero Chromium "Your Chromium / Person 1 / Person 2").
			precondition(host.dockMenuCallback != nil, "Coordinator must install native Dock menu callback")
			let rawMenuPtr = host.dockMenuCallback!(host.dockMenuContext)
			precondition(rawMenuPtr != nil)
			let dockMenu = Unmanaged<NSMenu>.fromOpaque(rawMenuPtr!).takeRetainedValue()
			let titles = dockMenu.items.map(\.title)
			precondition(titles.contains("New Tab") && titles.contains("New Window"),
			             "Arc Dock menu must include New Tab and New Window")
			precondition(titles.contains("Personal") && titles.contains("Design"),
			             "Arc Dock menu must list user Spaces")
			precondition(dockMenu.items.first { $0.title == "Personal" }?.state == .on,
			             "Active Space must be checked in Dock menu")
			for forbidden in ["Your Chromium", "Person 1", "Person 2"] {
				precondition(!titles.contains(forbidden), "Dock menu must never expose Chromium profile item '\(forbidden)'")
			}

			// 3. Split View & Peek context menu Back/Forward enablement reads the RIGHT-CLICKED tab, not activeItem.
			_ = coordinator.splitItems([tabA.id, tabB.id])
			coordinator.activateItem(tabA.id)
			let handleA = coordinator.liveHandle(for: tabA.id)!
			let handleB = coordinator.liveHandle(for: tabB.id)!
			let lastSync = host.windowSyncCalls.last(where: { $0.window == winHandle })
			precondition(lastSync?.tabs.contains(handleA) == true)
			precondition(lastSync?.tabs.contains(handleB) == true)
			precondition(lastSync?.activeTab == handleA)

			emitNavState(on: host, profile: p1Handle, tab: handleA, canGoBack: false, canGoForward: false)
			emitNavState(on: host, profile: p1Handle, tab: handleB, canGoBack: true, canGoForward: true)

			let emptyData = ri_context_menu_data()
			let menuForB = coordinator.buildContextMenu(data: emptyData, receiver: ContextMenuReceiver(), tabHandle: handleB)
			precondition(menuForB.items.first { $0.title == "Back" }?.isEnabled == true,
			             "Right-clicking unfocused Split View pane B must reflect pane B's Back enablement")
			precondition(menuForB.items.first { $0.title == "Forward" }?.isEnabled == true)

			precondition(coordinator.openURLInPeek(url: "https://peek-ctx.example/", profileID: p1.id, sourceItemID: tabA.id))
			let peekHandle = coordinator.state.activePeekTabHandle!
			emitNavState(on: host, profile: p1Handle, tab: peekHandle, canGoBack: true, canGoForward: false)
			let menuForPeek = coordinator.buildContextMenu(data: emptyData, receiver: ContextMenuReceiver(), tabHandle: peekHandle)
			precondition(menuForPeek.items.first { $0.title == "Back" }?.isEnabled == true,
			             "Right-clicking Peek tab must reflect Peek's Back enablement")
			precondition(menuForPeek.items.first { $0.title == "Forward" }?.isEnabled == false)
			coordinator.dismissPeek(restoreFocus: false)

			// 4. Decoupled downloads & history never invalidate structural workspace caches (`structureGeneration`).
			let structGenBefore = coordinator.state.structureGeneration
			let sidebarFullUpdatesBefore = coordinator.sidebarView.model.snapshotUpdateCount
			var dl = ri_download_data()
			dl.download_id = 303
			dl.received_bytes = 256
			dl.total_bytes = 1024
			dl.state = RI_DOWNLOAD_IN_PROGRESS
			"/tmp/test.bin".withCString { cPath in
				"test.bin".withCString { cName in
					dl.target_path = cPath
					dl.file_name = cName
					withUnsafePointer(to: &dl) { dlPtr in
						host.emitEvent { ev in
							ev.type = RI_DOWNLOAD_UPDATED
							ev.profile = p1Handle
							ev.tab = handleA
							ev.download = dlPtr
						}
					}
				}
			}
			precondition(coordinator.state.structureGeneration == structGenBefore,
			             "Download updates must NEVER invalidate structural workspace generation")
			precondition(coordinator.sidebarView.model.snapshotUpdateCount == sidebarFullUpdatesBefore,
			             "Download stream updates must update sidebar downloads without full structural rebuild")
			precondition(coordinator.sidebarView.model.snapshot.downloads.count == 1)

			// 5. Tab-switcher per-tab capture gating & navigation-race rejection.
			host.resetRecordedCalls()
			coordinator.captureActiveTabThumbnailIfNeeded(forceRefresh: true, requireVisibleWindow: false)
			precondition(host.pendingCaptureCallbacks.count == 1)
			let staleCapture = host.pendingCaptureCallbacks[0]
			// Navigate tabA BEFORE capture completes -> stale capture result must be rejected!
			host.emitNavigationCommitted(profile: p1Handle, tab: handleA, url: "https://a.example/new-route", documentEpoch: 9)
			let pngData = makePNG(color: .systemRed)
			host.completeCapture(staleCapture, status: RI_OK, pngData: pngData)
			// Drain main queue to ensure any rogue async decode would have run.
			var drained = false
			DispatchQueue.main.async { drained = true }
			let deadline = Date(timeIntervalSinceNow: 1.0)
			while !drained && Date() < deadline {
				RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
			}
			precondition(coordinator.tabPreviewCache.image(for: tabA.id) == nil,
			             "Stale thumbnail capture from before navigation must never be cached under new URL")
		}

		// Window unregister called on stop().
		precondition(!host.unregisteredWindows.isEmpty, "stop() must unregister headless window hosts")
	}
}
