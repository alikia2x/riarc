import AppKit
import Foundation

// MARK: - Wave 3 Extensions UX Test Suite

enum ExtensionsUXTests {
	private static let samplePNG: Data = makePNG(color: .systemIndigo)
	private static let altPNG: Data = makePNG(color: .systemOrange)

	private static func makePNG(color: NSColor) -> Data {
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

	private static func makeHost(withExtensionCapabilities: Bool = true) -> TestSDKHost {
		var caps: UInt64 = UInt64(RI_CAP_FAVICON)
			| UInt64(RI_CAP_DEVTOOLS)
			| UInt64(RI_CAP_DEVTOOLS_HOSTING)
			| UInt64(RI_CAP_SITE_DATA)
			| UInt64(RI_CAP_HISTORY)
			| UInt64(RI_CAP_WINDOW_HOST)
			| UInt64(RI_CAP_DOWNLOADS)
			| UInt64(RI_CAP_PERMISSIONS)
			| UInt64(RI_CAP_PERMISSION_DISMISS)
			| UInt64(RI_CAP_OMNIBAR_METADATA)
			| SDKBridge.capabilityNavigationLifecycle
			| SDKBridge.capabilityEditableState
		if withExtensionCapabilities {
			caps |= SDKBridge.capabilityExtensions
			caps |= SDKBridge.capabilityExtensionCommands
			caps |= SDKBridge.capabilityExtensionOmnibox
		}
		return TestSDKHost(capabilities: caps, initialHandle: 100)
	}

	private static func makeSampleActionMenu(requestID: UInt64, extensionID: String) -> SDKExtensionActionMenuSnapshot {
		SDKExtensionActionMenuSnapshot(
			requestID: requestID,
			extensionID: extensionID,
			items: [
				SDKDynamicMenuItem(commandID: 101, type: .command, label: "Options", enabled: true, iconPNGData: samplePNG),
				SDKDynamicMenuItem(commandID: 0, type: .separator),
				SDKDynamicMenuItem(
					commandID: 200,
					type: .submenu,
					label: "This Can Read and Change Site Data",
					enabled: true,
					children: [
						SDKDynamicMenuItem(commandID: 301, type: .radio, label: "When you click the extension", enabled: true, checked: true),
						SDKDynamicMenuItem(commandID: 302, type: .radio, label: "On all sites", enabled: true, checked: false)
					]
				),
				SDKDynamicMenuItem(commandID: 102, type: .check, label: "Pin to Toolbar", enabled: true, checked: true),
				SDKDynamicMenuItem(commandID: 103, type: .command, label: "Inspect Popup", enabled: true)
			]
		)
	}

	private static func emitExtensionsChanged(on host: TestSDKHost, profile: ri_handle, tab: ri_handle = 0) {
		host.emit(RI_EXTENSIONS_CHANGED, profile: profile, tab: tab)
	}

	private static func emitPopupEvent(
		on host: TestSDKHost,
		type: ri_event_type,
		profile: ri_handle,
		tab: ri_handle,
		popupHandle: ri_handle,
		extensionID: String,
		width: Int32,
		height: Int32
	) {
		extensionID.withCString { cExt in
			var data = ri_extension_popup_data()
			data.struct_size = UInt32(MemoryLayout<ri_extension_popup_data>.size)
			data.popup = popupHandle
			data.extension_id = cExt
			data.width = width
			data.height = height
			withUnsafePointer(to: &data) { dataPtr in
				host.emitEvent { event in
					event.type = type
					event.profile = profile
					event.tab = tab
					event.related_tab = popupHandle
					event.extension_popup = dataPtr
				}
			}
		}
	}

	private static func emitPromptRequested(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle = 0,
		requestID: UInt64,
		kind: ri_extension_prompt_kind,
		extensionID: String,
		extensionName: String,
		title: String = "",
		message: String = "",
		permissions: [String] = [],
		acceptLabel: String = "",
		cancelLabel: String = "",
		checkboxLabel: String = ""
	) {
		let arena = TestCStringArena()
		let permPtrs: [UnsafePointer<CChar>?] = permissions.map { arena.copy($0) }
		let (permBufPtr, permCount) = arena.copyArray(permPtrs)
		let (pngPtr, pngSize) = arena.copyBytes(samplePNG)
		var prompt = ri_extension_prompt_data()
		prompt.struct_size = UInt32(MemoryLayout<ri_extension_prompt_data>.size)
		prompt.kind = kind
		prompt.extension_id = arena.copy(extensionID)
		prompt.extension_name = arena.copy(extensionName)
		prompt.title = arena.copy(title)
		prompt.message = arena.copy(message)
		prompt.accept_label = arena.copy(acceptLabel)
		prompt.cancel_label = arena.copy(cancelLabel)
		prompt.show_checkbox = checkboxLabel.isEmpty ? 0 : 1
		prompt.checkbox_label = checkboxLabel.isEmpty ? nil : arena.copy(checkboxLabel)
		prompt.permission_warnings = permBufPtr
		prompt.permission_warning_count = permCount
		prompt.icon_png = pngPtr
		prompt.icon_png_size = pngSize
		withUnsafePointer(to: &prompt) { promptPtr in
			host.emitEvent { event in
				event.type = RI_EXTENSION_PROMPT_REQUESTED
				event.profile = profile
				event.tab = tab
				event.request_id = requestID
				event.extension_prompt = promptPtr
			}
		}
	}

	private static func emitPromptCancelled(on host: TestSDKHost, profile: ri_handle, requestID: UInt64) {
		host.emit(RI_EXTENSION_PROMPT_CANCELLED, profile: profile, requestID: requestID)
	}

	private static func emitInstallCompleted(on host: TestSDKHost, profile: ri_handle, extensionID: String, extensionName: String) {
		host.emit(RI_EXTENSION_INSTALL_COMPLETED, profile: profile, url: extensionName, text: extensionID)
	}

	private static func emitPopupCreated(
		on host: TestSDKHost,
		profile: ri_handle,
		sourceTab: ri_handle,
		newTab: ri_handle,
		url: String,
		dispositionCode: Int32
	) {
		host.registerLiveTab(newTab, profile: profile)
		host.emit(
			RI_POPUP_CREATED,
			profile: profile,
			tab: sourceTab,
			relatedTab: newTab,
			code: dispositionCode,
			url: url
		)
	}

	private static func emitPermissionRequested(
		on host: TestSDKHost,
		profile: ri_handle,
		tab: ri_handle,
		requestID: UInt64,
		permissionType: ri_permission_type,
		origin: String
	) {
		host.emit(
			RI_PERMISSION_REQUESTED,
			profile: profile,
			tab: tab,
			code: Int32(permissionType.rawValue),
			requestID: requestID,
			url: origin
		)
	}

	private static func emitPermissionCancelled(on host: TestSDKHost, profile: ri_handle, tab: ri_handle, requestID: UInt64) {
		host.emit(RI_PERMISSION_CANCELLED, profile: profile, tab: tab, requestID: requestID)
	}

	private static func emitOmnibarSnapshot(
		on host: TestSDKHost,
		session: ri_handle,
		requestID: UInt64,
		generation: UInt64,
		candidateID: UInt64,
		contents: String,
		description: String,
		destinationURL: String,
		isSearch: Bool
	) {
		guard let entry = host.omnibarCallbacks[session] else { return }
		contents.withCString { cContents in
			description.withCString { cDesc in
				destinationURL.withCString { cURL in
					var cand = ri_omnibar_candidate()
					cand.candidate_id = candidateID
					cand.url = cURL
					cand.contents = cContents
					cand.description = cDesc
					cand.fill_into_edit = cContents
					cand.is_default = 1
					cand.is_search = isSearch ? 1 : 0
					cand.category = RI_OMNIBAR_CATEGORY_SEARCH
					let candidates = [cand]
					candidates.withUnsafeBufferPointer { buf in
						var snap = ri_omnibar_snapshot()
						snap.session = session
						snap.request_id = requestID
						snap.generation = generation
						snap.candidates = buf.baseAddress
						snap.count = buf.count
						snap.done = 1
						snap.struct_size = UInt32(MemoryLayout<ri_omnibar_snapshot>.size)
						snap.candidate_struct_size = UInt32(MemoryLayout<ri_omnibar_candidate>.size)
						withUnsafePointer(to: &snap) { entry.0(entry.1, $0) }
					}
				}
			}
		}
	}

	private enum OmnibarAcceptHook {
		static var base: (@convention(c) (ri_handle, UInt64, UInt64, ri_handle, UnsafeMutablePointer<ri_handle>?) -> ri_status)?
		static var calls: [(session: ri_handle, generation: UInt64, candidateID: UInt64, targetTab: ri_handle)] = []
	}

	private enum ProfileCloseOrderHook {
		static var baseTabClose: (@convention(c) (ri_handle) -> ri_status)?
		static var baseProfileClose: (@convention(c) (ri_handle) -> ri_status)?
		static var order: [String] = []
		static var failNextProfileClose = false
	}
	static func runAll() {
		testSDKBridgeExtensionMarshalingCapabilitiesAndKeyMapper()
		testDecoupledReactiveStateMultiProfileSwitchingAndSingleSourceOfTruth()
		testURLBarFoldingVisibilityAndSplitViewPerTabState()
		testSiteControlsOverflowAndNativeActionContextMenu()
		testTopExtensionsMenuLiveEnumerationShortcutsAndLoadUnpacked()
		testFloatingExtensionPopupPanelLifecycleResizeAndDevToolsPersistence()
		testStandaloneFloatingPopupWindowsAndExtensionTabRouting()
		testNativeArcExtensionModalsAntiClickjackingQueueAndReloadPrompt()
		testAutoPinSettingAndCrxInstallation()
		testChromeCommandsRoutingRespectingCustomShortcutsAndOmniboxKeywords()
		testModalReplacementCancelsExtensionPromptAndResumesQueue()
		testProfileRemovalPurgesPromptsAndPreservesStateOnCloseFailure()
		testToolbarClickToToggleAndSplitViewPerTabScopingObservation()
		testStandalonePopupRendererTerminationAndPermissionLifecycle()
		testExtensionIsolationAcrossUndoEmptySpaceAndDeleteSpace()
		testABIStructSizeBoundsNonQWERTYShortcutsAndUninstallReturnKey()
		print("ExtensionsUXTests: all 16 test groups passed")
	}

	// MARK: - Helper Workspace Fixture

	private static func makeTwoProfileStore() -> (
		store: WorkspaceStore,
		p1: ProfileRecord,
		p2: ProfileRecord,
		s1: SpaceRecord,
		s2: SpaceRecord,
		tab1: SidebarItemRecord,
		tab2: SidebarItemRecord,
		workTab: SidebarItemRecord
	) {
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Office", sortOrder: 1)
		let tab1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .today,
			kind: .tab,
			title: "Example",
			currentURL: "https://example.com/page",
			sortOrder: 0
		)
		let tab2 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .today,
			kind: .tab,
			title: "Swift",
			currentURL: "https://swift.org/docs",
			sortOrder: 1
		)
		let workTab = SidebarItemRecord(
			profileID: p2.id,
			spaceID: s2.id,
			section: .today,
			kind: .tab,
			title: "Work Portal",
			currentURL: "https://work.example/app",
			sortOrder: 0
		)
		try! store.applyImport(
			profiles: [p1, p2],
			spaces: [s1, s2],
			items: [tab1, tab2, workTab],
			setActiveSpaceID: s1.id
		)
		return (store, p1, p2, s1, s2, tab1, tab2, workTab)
	}

	private static func makeKeyEvent(
		characters: String,
		modifiers: NSEvent.ModifierFlags,
		keyCode: UInt16
	) -> NSEvent {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: keyCode
		)!
	}

	// MARK: - 1. SDK Bridge Marshaling, Capability Guards, and KeyCode Mapper

	private static func testSDKBridgeExtensionMarshalingCapabilitiesAndKeyMapper() {
		// Verify graceful RI_UNSUPPORTED when extension capabilities are absent.
		let unsupportedHost = makeHost(withExtensionCapabilities: false)
		unsupportedHost.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(!bridge.hasExtensionsAPI)
			precondition(!bridge.hasExtensionCommandsAPI)
			precondition(!bridge.hasExtensionOmniboxAPI)
			precondition(bridge.listExtensions(profile: 101).status == RI_UNSUPPORTED)
			precondition(bridge.listExtensionCommands(profile: 101).status == RI_UNSUPPORTED)
			precondition(bridge.setExtensionPinned(profile: 101, extensionID: "ext1", pinned: true) == RI_UNSUPPORTED)
			precondition(bridge.invokeExtensionAction(tab: 1001, extensionID: "ext1").status == RI_UNSUPPORTED)
			precondition(bridge.queryExtensionActionMenu(tab: 1001, extensionID: "ext1").status == RI_UNSUPPORTED)
		}

		// Verify full C ABI v2 marshaling when capabilities are present.
		let host = makeHost(withExtensionCapabilities: true)
		host.registerLiveTab(1001)
		host.extensionsByProfile[101] = [
			SDKExtensionInfo(
				id: "abcdefghijklmnopabcdefghijklmnop",
				name: "1Password",
				shortName: "1P",
				version: "2.30.0",
				actionTitle: "Unlock 1Password",
				badgeText: "3",
				badgeTextColorARGB: 0xFFFFFFFF,
				badgeBackgroundColorARGB: 0xFF1A73E8,
				flags: [.enabled, .pinned, .canPin, .hasPopup, .actionEnabled, .canUninstall],
				pinnedIndex: 0,
				siteAccess: .onAllSites,
				iconPNGData: samplePNG
			)
		]
		host.extensionCommandsByProfile[101] = [
			SDKExtensionCommand(
				extensionID: "abcdefghijklmnopabcdefghijklmnop",
				commandName: "_execute_action",
				description: "Activate 1Password",
				shortcut: "Command+Shift+X",
				isActive: true,
				isGlobal: false,
				isActionCommand: true,
				keyCode: 0x58, // 'X'
				modifiers: UInt32(RI_KEY_MOD_COMMAND | RI_KEY_MOD_SHIFT)
			)
		]
		host.extensionActionMenus["abcdefghijklmnopabcdefghijklmnop"] = makeSampleActionMenu(
			requestID: 901,
			extensionID: "abcdefghijklmnopabcdefghijklmnop"
		)

		host.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(bridge.hasExtensionsAPI)
			precondition(bridge.hasExtensionCommandsAPI)
			precondition(bridge.hasExtensionOmniboxAPI)

			let list = bridge.listExtensions(profile: 101, tab: 0)
			precondition(list.status == RI_OK && list.extensions.count == 1)
			let ext = list.extensions[0]
			precondition(ext.id == "abcdefghijklmnopabcdefghijklmnop")
			precondition(ext.name == "1Password")
			precondition(ext.displayTitle == "Unlock 1Password")
			precondition(ext.badgeText == "3")
			precondition(ext.badgeBackgroundColor != nil)
			precondition(ext.isEnabled && ext.isPinned && ext.hasPopup && ext.isActionEnabled)
			precondition(ext.siteAccess == .onAllSites)
			precondition(ext.iconPNGData == samplePNG)

			let cmdList = bridge.listExtensionCommands(profile: 101)
			precondition(cmdList.status == RI_OK && cmdList.commands.count == 1)
			let cmd = cmdList.commands[0]
			precondition(cmd.isActionCommand && cmd.isActive)
			let eq = cmd.menuKeyEquivalent
			precondition(eq?.key == "x")
			precondition(eq?.modifiers == [.command, .shift])

			precondition(bridge.setExtensionPinned(profile: 101, extensionID: ext.id, pinned: false) == RI_OK)
			precondition(bridge.movePinnedExtension(profile: 101, extensionID: ext.id, targetIndex: 1) == RI_OK)
			precondition(bridge.setExtensionEnabled(profile: 101, extensionID: ext.id, enabled: false) == RI_OK)
			precondition(bridge.installUnpackedExtension(profile: 101, directoryPath: "/tmp/ext") == RI_OK)
			precondition(bridge.installCrxExtension(profile: 101, crxPath: "/tmp/ext.crx") == RI_OK)
			precondition(bridge.uninstallExtension(profile: 101, extensionID: ext.id, showPrompt: true) == RI_OK)
			precondition(host.movePinnedExtensionCalls.last?.targetIndex == 1)
			precondition(host.uninstallExtensionCalls.last?.showPrompt == true)

			let menuResult = bridge.queryExtensionActionMenu(tab: 1001, extensionID: ext.id)
			precondition(menuResult.status == RI_OK)
			precondition(menuResult.menu?.items.count == 5)
			precondition(menuResult.menu?.items[2].children.count == 2)

			// Verify ExtensionKeyCodeMapper across letters, digits, function keys, and special keys.
			precondition(ExtensionKeyCodeMapper.menuKeyEquivalent(forChromiumVKey: 0x41) == "a")
			precondition(ExtensionKeyCodeMapper.menuKeyEquivalent(forChromiumVKey: 0x39) == "9")
			precondition(ExtensionKeyCodeMapper.menuKeyEquivalent(forChromiumVKey: 0x70) != nil) // F1
			precondition(ExtensionKeyCodeMapper.menuKeyEquivalent(forChromiumVKey: 0x20) == " ") // Space
			let eventX = makeKeyEvent(characters: "x", modifiers: [.command, .shift], keyCode: 7)
			let accel = ExtensionKeyCodeMapper.chromiumAccelerator(from: eventX)
			precondition(accel?.keyCode == 0x58)
			precondition(accel?.modifiers == UInt32(RI_KEY_MOD_COMMAND | RI_KEY_MOD_SHIFT))
		}
	}

	// MARK: - 2. Decoupled Reactive State, Multi-Profile Switching & Single Source of Truth

	private static func testDecoupledReactiveStateMultiProfileSwitchingAndSingleSourceOfTruth() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()
		var pinCalls: [TestSDKHost.SetExtensionPinnedCall] = []
		host.onSetExtensionPinned = { call in
			pinCalls.append(call)
			if var list = host.extensionsByProfile[call.profile],
			   let idx = list.firstIndex(where: { $0.id == call.extensionID }) {
				let old = list[idx]
				var nextFlags = old.flags
				let nextPinnedIndex: Int
				if call.pinned {
					nextFlags.insert(.pinned)
					nextPinnedIndex = old.pinnedIndex < 0 ? 0 : old.pinnedIndex
				} else {
					nextFlags.remove(.pinned)
					nextPinnedIndex = -1
				}
				list[idx] = SDKExtensionInfo(
					id: old.id,
					name: old.name,
					shortName: old.shortName,
					version: old.version,
					description: old.description,
					homepageURL: old.homepageURL,
					actionTitle: old.actionTitle,
					badgeText: old.badgeText,
					badgeTextColorARGB: old.badgeTextColorARGB,
					badgeBackgroundColorARGB: old.badgeBackgroundColorARGB,
					flags: nextFlags,
					pinnedIndex: nextPinnedIndex,
					siteAccess: old.siteAccess,
					iconPNGData: old.iconPNGData
				)
				host.extensionsByProfile[call.profile] = list
			}
			return RI_OK
		}

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }

			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_personal_1",
					name: "Bitwarden",
					badgeText: "2",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0,
					iconPNGData: samplePNG
				),
				SDKExtensionInfo(
					id: "ext_personal_2",
					name: "React DevTools",
					flags: [.enabled, .canPin, .actionEnabled],
					pinnedIndex: -1,
					iconPNGData: altPNG
				)
			]
			host.emitProfileReady(p1Handle)

			precondition(coordinator.extensionsController.viewState.activeProfileID == fixture.p1.id)
			precondition(coordinator.extensionsController.viewState.extensions.count == 2)
			precondition(coordinator.extensionsController.viewState.pinnedExtensions.map(\.id) == ["ext_personal_1"])

			// Record structural & sidebar cache counters BEFORE live badge update.
			let structGenBefore = coordinator.state.structureGeneration
			let sidebarSnapBefore = coordinator.layout.sidebar.model.snapshotUpdateCount
			let selectionUpdateBefore = coordinator.layout.sidebar.model.activeSelectionUpdateCount
			let extRevBefore = coordinator.extensionsController.viewState.updateRevision

			// Tick badge count in Chromium Profile and fire RI_EXTENSIONS_CHANGED.
			host.extensionsByProfile[p1Handle]![0] = SDKExtensionInfo(
				id: "ext_personal_1",
				name: "Bitwarden",
				badgeText: "9",
				flags: [.enabled, .pinned, .canPin, .actionEnabled],
				pinnedIndex: 0,
				iconPNGData: samplePNG
			)
			emitExtensionsChanged(on: host, profile: p1Handle)

			precondition(coordinator.extensionsController.viewState.updateRevision == extRevBefore + 1)
			precondition(coordinator.extensionsController.viewState.pinnedExtensions.first?.badgeText == "9")
			// Sidebar structural state and caches MUST remain untouched.
			precondition(coordinator.state.structureGeneration == structGenBefore)
			precondition(coordinator.layout.sidebar.model.snapshotUpdateCount == sidebarSnapBefore)
			precondition(coordinator.layout.sidebar.model.activeSelectionUpdateCount == selectionUpdateBefore)

			// Verify icon decoding cache works cleanly.
			let decoded1 = coordinator.extensionsController.viewState.iconImage(forExtensionID: "ext_personal_1")
			let decoded2 = coordinator.extensionsController.viewState.iconImage(forExtensionID: "ext_personal_1")
			precondition(decoded1 != nil && decoded1 === decoded2)

			// Verify pin toggle mutates Chromium Profile directly as single source of truth.
			precondition(coordinator.extensionsController.setPinned(true, extensionID: "ext_personal_2") == RI_OK)
			precondition(pinCalls.last?.extensionID == "ext_personal_2")
			precondition(pinCalls.last?.pinned == true)
			precondition(coordinator.extensionsController.viewState.pinnedExtensions.map(\.id) == ["ext_personal_1", "ext_personal_2"])

			// Switch Space across Profiles -> immediately updates extension surfaces to Work profile.
			coordinator.switchToSpace(fixture.s2.id)
			let p2Handle = coordinator.profileHandle(for: fixture.p2.id)!
			host.extensionsByProfile[p2Handle] = [
				SDKExtensionInfo(
					id: "ext_work_okta",
					name: "Okta Verify",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0,
					iconPNGData: altPNG
				)
			]
			host.emitProfileReady(p2Handle)
			precondition(coordinator.extensionsController.viewState.activeProfileID == fixture.p2.id)
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_work_okta"])
			precondition(coordinator.extensionsController.viewState.pinnedExtensions.map(\.id) == ["ext_work_okta"])

			// Switch back to Personal Space -> instantly restores Personal extensions.
			coordinator.switchToSpace(fixture.s1.id)
			precondition(coordinator.extensionsController.viewState.activeProfileID == fixture.p1.id)
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_personal_1", "ext_personal_2"])
		}
	}

	// MARK: - 3. URL Bar Folding, Blank/CommandBar Hiding & Split View Per-Tab State

	private static func testURLBarFoldingVisibilityAndSplitViewPerTabState() {
		// Narrow vs wide sidebar folding math.
		let visibleWide = ExtensionURLBarLayout.visiblePinnedCount(
			availableURLBarWidth: 320,
			totalPinnedCount: 5,
			trailingControlsWidth: 52
		)
		precondition(visibleWide == 5)

		let visibleMedium = ExtensionURLBarLayout.visiblePinnedCount(
			availableURLBarWidth: 210,
			totalPinnedCount: 5,
			trailingControlsWidth: 52
		)
		precondition(visibleMedium > 0 && visibleMedium < 5)

		let visibleNarrow = ExtensionURLBarLayout.visiblePinnedCount(
			availableURLBarWidth: 140,
			totalPinnedCount: 5,
			trailingControlsWidth: 52
		)
		precondition(visibleNarrow == 0)

		// Blank URL and Command Bar open hide pinned URL bar icons.
		precondition(!ExtensionURLBarLayout.shouldShowPinnedExtensions(isBlankURL: true, isCommandBarOpen: false, pinnedCount: 3))
		precondition(!ExtensionURLBarLayout.shouldShowPinnedExtensions(isBlankURL: false, isCommandBarOpen: true, pinnedCount: 3))
		precondition(!ExtensionURLBarLayout.shouldShowPinnedExtensions(isBlankURL: false, isCommandBarOpen: false, pinnedCount: 0))
		precondition(ExtensionURLBarLayout.shouldShowPinnedExtensions(isBlankURL: false, isCommandBarOpen: false, pinnedCount: 2))

		// Split View per-tab extension badge/state isolation.
		let host = makeHost()
		var extensionsByTabOverride: [ri_handle: [SDKExtensionInfo]] = [:]
		host.onListExtensions = { call in
			if call.tab != 0, let tabOverride = extensionsByTabOverride[call.tab] {
				return (tabOverride, RI_OK)
			}
			return (host.extensionsByProfile[call.profile] ?? [], RI_OK)
		}
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)

			coordinator.activateItem(fixture.tab1.id)
			let group = coordinator.splitItems([fixture.tab1.id, fixture.tab2.id])
			precondition(group != nil)

			let tab1Handle = coordinator.state.tabRuntime.handle(forItemID: fixture.tab1.id)!
			let tab2Handle = coordinator.state.tabRuntime.handle(forItemID: fixture.tab2.id)!
			precondition(tab1Handle != 0 && tab2Handle != 0 && tab1Handle != tab2Handle)

			extensionsByTabOverride[tab1Handle] = [
				SDKExtensionInfo(
					id: "ext_ublock",
					name: "uBlock",
					badgeText: "12",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0
				)
			]
			extensionsByTabOverride[tab2Handle] = [
				SDKExtensionInfo(
					id: "ext_ublock",
					name: "uBlock",
					badgeText: "0",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0
				)
			]
			emitExtensionsChanged(on: host, profile: p1Handle, tab: tab1Handle)

			let leftExts = coordinator.extensionsController.viewState.pinnedExtensions(forTabHandle: EngineTabHandle(rawValue: tab1Handle))
			let rightExts = coordinator.extensionsController.viewState.pinnedExtensions(forTabHandle: EngineTabHandle(rawValue: tab2Handle))
			precondition(leftExts.first?.badgeText == "12")
			precondition(rightExts.first?.badgeText == "0")
		}
	}

	// MARK: - 4. Site Controls Overflow & Native Action Context Menu

	private static func testSiteControlsOverflowAndNativeActionContextMenu() {
		let host = makeHost()
		var nextActionMenuRequestID: UInt64 = 900
		host.onQueryExtensionActionMenu = { call in
			nextActionMenuRequestID += 1
			return (makeSampleActionMenu(requestID: nextActionMenuRequestID, extensionID: call.extensionID), RI_OK)
		}
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let activeTab = coordinator.state.activeAttachedHandle!

			// Verify Site Controls overflow callbacks navigate to Chrome Web Store and chrome://extensions.
			coordinator.extensionsController.viewState.onOpenManageExtensions?()
			precondition(coordinator.state.activeItem?.effectiveURL == "chrome://extensions")

			coordinator.extensionsController.viewState.onOpenAddExtension?()
			precondition(coordinator.state.activeItem?.effectiveURL == "https://chromewebstore.google.com/")

			// Verify recursive native NSMenu construction from SDKExtensionActionMenuSnapshot.
			let queryRes = coordinator.sdkBridge.queryExtensionActionMenu(tab: activeTab, extensionID: "ext_demo")
			precondition(queryRes.status == RI_OK)
			let snapshot = queryRes.menu!
			let receiver = ExtensionActionMenuReceiver()
			let builtMenu = ExtensionActionMenuBuilder.buildMenu(from: snapshot, receiver: receiver)
			precondition(builtMenu.items.count == 5)
			precondition(builtMenu.items[0].title == "Options" && builtMenu.items[0].image != nil)
			precondition(builtMenu.items[1].isSeparatorItem)
			precondition(builtMenu.items[2].submenu?.items.count == 2)
			precondition(builtMenu.items[2].submenu?.items[0].state == .on)
			precondition(builtMenu.items[3].state == .on)

			// Verify clicking an item via coordinator actionMenuPresenterOverride executes in SDK.
			let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
			coordinator.extensionsController.actionMenuPresenterOverride = { snap, _ in
				precondition(snap.items.count == 5)
				return 302 // "On all sites" radio submenu item
			}
			coordinator.extensionsController.presentActionContextMenu(
				extensionID: "ext_demo",
				tabHandle: EngineTabHandle(rawValue: activeTab),
				anchorView: anchorView,
				event: nil
			)
			precondition(host.extensionActionMenuExecuteCalls.count == 1)
			precondition(host.extensionActionMenuExecuteCalls[0].commandID == 302)
			precondition(host.extensionActionMenuDismissCalls.isEmpty)

			// Verify cancelling menu (nil selection) dismisses request in SDK without executing.
			coordinator.extensionsController.actionMenuPresenterOverride = { _, _ in nil }
			coordinator.extensionsController.presentActionContextMenu(
				extensionID: "ext_demo",
				tabHandle: EngineTabHandle(rawValue: activeTab),
				anchorView: anchorView,
				event: nil
			)
			precondition(host.extensionActionMenuExecuteCalls.count == 1)
			precondition(host.extensionActionMenuDismissCalls.count == 1)
		}
	}

	// MARK: - 5. Top Menu Bar Extensions Menu & Load Unpacked

	private static func testTopExtensionsMenuLiveEnumerationShortcutsAndLoadUnpacked() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()
		let prefs = BrowserPreferences(userDefaults: UserDefaults(suiteName: "com.riarc.tests.ext.menu.\(UUID().uuidString)")!)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false, preferences: prefs)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!

			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_alpha",
					name: "Alpha Clipper",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0,
					iconPNGData: samplePNG
				),
				SDKExtensionInfo(
					id: "ext_beta",
					name: "Beta Reader",
					flags: [.enabled, .canPin, .actionEnabled],
					pinnedIndex: -1,
					iconPNGData: altPNG
				),
				SDKExtensionInfo(
					id: "ext_disabled",
					name: "Disabled Ext",
					flags: [.canPin],
					pinnedIndex: -1
				)
			]
			host.extensionCommandsByProfile[p1Handle] = [
				// Non-colliding shortcut: Control+Option+K
				SDKExtensionCommand(
					extensionID: "ext_alpha",
					commandName: "_execute_action",
					description: "Open Alpha",
					shortcut: "Ctrl+Option+K",
					isActive: true,
					isGlobal: false,
					isActionCommand: true,
					keyCode: 0x4B, // 'K'
					modifiers: UInt32(RI_KEY_MOD_CONTROL | RI_KEY_MOD_ALT)
				),
				// Colliding shortcut with RiArc New Tab (Command+T) -> must be suppressed on menu item
				SDKExtensionCommand(
					extensionID: "ext_beta",
					commandName: "_execute_action",
					description: "Open Beta",
					shortcut: "Command+T",
					isActive: true,
					isGlobal: false,
					isActionCommand: true,
					keyCode: 0x54, // 'T'
					modifiers: UInt32(RI_KEY_MOD_COMMAND)
				)
			]
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let activeTab = coordinator.state.activeAttachedHandle!

			let menuController = MainMenuController(coordinator: coordinator, preferences: prefs)
			menuController.menuNeedsUpdate(menuController.extensionsMenu)

			let titles = menuController.extensionsMenu.items.map(\.title)
			precondition(titles.contains("Add Extension…"))
			precondition(titles.contains("Manage Extensions…"))
			precondition(titles.contains("Load Unpacked Extension…"))
			precondition(titles.contains("Alpha Clipper"))
			precondition(titles.contains("Beta Reader"))
			precondition(!titles.contains("Disabled Ext"))

			let alphaItem = menuController.extensionsMenu.items.first { $0.title == "Alpha Clipper" }!
			precondition(alphaItem.image != nil)
			precondition(alphaItem.keyEquivalent == "k")
			precondition(alphaItem.keyEquivalentModifierMask == [.control, .option])

			let betaItem = menuController.extensionsMenu.items.first { $0.title == "Beta Reader" }!
			precondition(betaItem.keyEquivalent == "", "Colliding Command+T must be suppressed on extension menu item")

			// Simulate menu click -> invokes SDK extension action on active tab.
			_ = alphaItem.target?.perform(alphaItem.action, with: alphaItem)
			precondition(host.invokeExtensionActionCalls.last?.tab == activeTab)
			precondition(host.invokeExtensionActionCalls.last?.extensionID == "ext_alpha")

			// Verify Load Unpacked menu item is wired to loadUnpackedExtension(_:).
			let unpackedItem = menuController.extensionsMenu.items.first { $0.title == "Load Unpacked Extension…" }!
			precondition(unpackedItem.action == #selector(MainMenuController.loadUnpackedExtension(_:)))
			precondition(unpackedItem.target === menuController)

			// Verify coordinator.installUnpackedExtension forwards directory to SDK.
			precondition(coordinator.installUnpackedExtension(at: "/tmp/my-unpacked-ext") == RI_OK)
			precondition(host.installUnpackedExtensionCalls.count == 1)
			precondition(host.installUnpackedExtensionCalls[0].path == "/tmp/my-unpacked-ext")
		}
	}

	// MARK: - 6. Floating Extension Popup Panel Lifecycle, Auto-Resize & DevTools Persistence

	private static func testFloatingExtensionPopupPanelLifecycleResizeAndDevToolsPersistence() {
		// Verify layout geometry math (clamping 25x25..800x600, screen clamp, flip above, top-edge-pinned resize).
		let tiny = ExtensionPopupLayout.clampedContentSize(NSSize(width: 5, height: 10))
		precondition(tiny == NSSize(width: 25, height: 25))
		let huge = ExtensionPopupLayout.clampedContentSize(NSSize(width: 1400, height: 900))
		precondition(huge == NSSize(width: 800, height: 600))

		let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
		let topAnchor = NSRect(x: 180, y: 820, width: 24, height: 24)
		let frameBelow = ExtensionPopupLayout.computeInitialFrame(
			contentSize: NSSize(width: 360, height: 420),
			anchorScreenRect: topAnchor,
			visibleScreenFrame: screen
		)
		precondition(frameBelow.width == 360)
		precondition(frameBelow.height == 420 + ExtensionPopupLayout.chromeBarHeight)
		precondition(frameBelow.maxY <= topAnchor.minY)
		precondition(screen.contains(frameBelow))

		// Anchor near bottom edge flips above.
		let bottomAnchor = NSRect(x: 180, y: 40, width: 24, height: 24)
		let frameAbove = ExtensionPopupLayout.computeInitialFrame(
			contentSize: NSSize(width: 320, height: 260),
			anchorScreenRect: bottomAnchor,
			visibleScreenFrame: screen
		)
		precondition(frameAbove.minY >= bottomAnchor.maxY)

		// Top-edge-pinned auto-resize preserves maxY.
		let resized = ExtensionPopupLayout.computeResizedFrame(
			from: frameBelow,
			newContentSize: NSSize(width: 480, height: 500),
			visibleScreenFrame: screen
		)
		precondition(resized.width == 480)
		precondition(resized.height == 500 + ExtensionPopupLayout.chromeBarHeight)
		precondition(abs(resized.maxY - frameBelow.maxY) <= 1.0)

		// End-to-end popup controller & coordinator lifecycle.
		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let tab1Handle = coordinator.state.activeAttachedHandle!

			// Open popup #1 via SDK event.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8801,
				extensionID: "ext_popup_a",
				width: 340,
				height: 300
			)
			precondition(coordinator.extensionPopupController.isPresented)
			precondition(coordinator.extensionPopupController.activePopupHandle == 8801)
			precondition(coordinator.extensionsController.viewState.activePopupExtensionID == "ext_popup_a")
			precondition(host.extensionPopupAttachCalls.map(\.popup) == [8801])
			precondition(host.extensionPopupFocusCalls == [8801])

			// Auto-resize via RI_EXTENSION_POPUP_RESIZED.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_RESIZED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8801,
				extensionID: "ext_popup_a",
				width: 500,
				height: 440
			)
			precondition(coordinator.extensionPopupController.currentContentSize == NSSize(width: 500, height: 440))

			// DevTools inspection keeps popup open across outside clicks and resign-key.
			emitPopupCreated(
				on: host,
				profile: p1Handle,
				sourceTab: tab1Handle,
				newTab: 9101,
				url: "devtools://devtools/bundled/inspector.html",
				dispositionCode: 2
			)
			precondition(coordinator.extensionPopupController.isInspectedByDevTools)
			precondition(!coordinator.extensionPopupController.shouldDismissOnOutsideClick(clickedWindow: coordinator.window))
			coordinator.extensionPopupController.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
			precondition(coordinator.extensionPopupController.isPresented, "Popup must stay open while inspected by DevTools")

			// Closing the DevTools inspector releases the lock.
			coordinator.closeStandalonePopupWindow(tabHandle: 9101, closeInSDK: true)
			precondition(!coordinator.extensionPopupController.isInspectedByDevTools)
			precondition(coordinator.extensionPopupController.shouldDismissOnOutsideClick(clickedWindow: coordinator.window))

			// Pressing Escape inside the panel dismisses the popup and closes in SDK.
			let escEvent = makeKeyEvent(characters: "\u{1B}", modifiers: [], keyCode: 53)
			precondition(coordinator.extensionPopupController.panel?.performKeyEquivalent(with: escEvent) == true)
			precondition(!coordinator.extensionPopupController.isPresented)
			precondition(host.extensionPopupDetachCalls.contains(8801))
			precondition(host.extensionPopupCloseCalls.contains(8801))

			// Re-open popup #2, then clicking the SAME extension icon toggles it closed without calling SDK invoke again.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8802,
				extensionID: "ext_popup_a",
				width: 300,
				height: 260
			)
			let invokeCountBefore = host.invokeExtensionActionCalls.count
			_ = coordinator.extensionsController.invokeAction(extensionID: "ext_popup_a", tabHandle: EngineTabHandle(rawValue: tab1Handle))
			precondition(!coordinator.extensionPopupController.isPresented)
			precondition(host.invokeExtensionActionCalls.count == invokeCountBefore)

			// Open popup #3, then open popup #4 -> one popup per window dismisses #3.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8803,
				extensionID: "ext_popup_a",
				width: 300,
				height: 260
			)
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8804,
				extensionID: "ext_popup_b",
				width: 320,
				height: 280
			)
			precondition(coordinator.extensionPopupController.activePopupHandle == 8804)
			precondition(host.extensionPopupCloseCalls.contains(8803))

			// SDK-initiated close (window.close()) dismisses without echoing extension_popup_close.
			let closeCallsBefore = host.extensionPopupCloseCalls.count
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_CLOSED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8804,
				extensionID: "ext_popup_b",
				width: 0,
				height: 0
			)
			precondition(!coordinator.extensionPopupController.isPresented)
			precondition(host.extensionPopupCloseCalls.count == closeCallsBefore)

			// Tab switch dismisses an open popup.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8805,
				extensionID: "ext_popup_a",
				width: 300,
				height: 260
			)
			coordinator.activateItem(fixture.tab2.id)
			precondition(!coordinator.extensionPopupController.isPresented)

			// Space switch dismisses an open popup.
			let tab2Handle = coordinator.state.activeAttachedHandle!
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab2Handle,
				popupHandle: 8806,
				extensionID: "ext_popup_a",
				width: 300,
				height: 260
			)
			coordinator.switchToSpace(fixture.s2.id)
			precondition(!coordinator.extensionPopupController.isPresented)
		}
	}

	// MARK: - 7. Standalone Native Floating Popup Windows & Extension Tab Routing

	private static func testStandaloneFloatingPopupWindowsAndExtensionTabRouting() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let tabCountBefore = coordinator.snapshot.items.count

			// chrome.windows.create({type: 'popup'}) arrives with code == 2 (NEW_POPUP).
			emitPopupCreated(
				on: host,
				profile: p1Handle,
				sourceTab: 0,
				newTab: 9201,
				url: "chrome-extension://extauth/oauth.html",
				dispositionCode: 2
			)
			precondition(coordinator.snapshot.items.count == tabCountBefore, "Standalone popup must not add a sidebar tab")
			let popupController = coordinator.standalonePopupWindows[9201]
			precondition(popupController != nil)
			precondition(!popupController!.isDevToolsInspector)

			host.emitTitleChanged(profile: p1Handle, tab: 9201, title: "Sign in with Extension")
			precondition(popupController!.window?.title == "Sign in with Extension")
			host.emitNavigationCommitted(profile: p1Handle, tab: 9201, url: "https://auth.example/callback")
			precondition(popupController!.currentURL == "https://auth.example/callback")

			// Closing via RI_CLOSE_REQUESTED cleans up standalone window and closes SDK tab.
			host.emit(RI_CLOSE_REQUESTED, profile: p1Handle, tab: 9201)
			precondition(coordinator.standalonePopupWindows[9201] == nil)
			precondition(host.closedTabs.contains(9201))

			// Extension-initiated options/onboarding tab (sourceTab == 0, code == 0 foreground)
			// opens as a normal RiArc Today tab (not Peek).
			emitPopupCreated(
				on: host,
				profile: p1Handle,
				sourceTab: 0,
				newTab: 9202,
				url: "chrome-extension://extdemo/options.html",
				dispositionCode: 0
			)
			precondition(coordinator.state.activePeek == nil)
			precondition(coordinator.state.activeItem?.effectiveURL == "chrome-extension://extdemo/options.html")

			// Background extension tab (code == 1) does not steal active selection.
			let activeBeforeBg = coordinator.state.activeItem?.id
			emitPopupCreated(
				on: host,
				profile: p1Handle,
				sourceTab: 0,
				newTab: 9203,
				url: "chrome-extension://extdemo/welcome.html",
				dispositionCode: 1
			)
			precondition(coordinator.state.activeItem?.id == activeBeforeBg)
			precondition(coordinator.snapshot.items.contains { $0.effectiveURL == "chrome-extension://extdemo/welcome.html" })
		}
	}

	// MARK: - 8. Native Arc Extension Modals, Anti-Clickjacking Delay, Queue & Reload Prompt

	private static func testNativeArcExtensionModalsAntiClickjackingQueueAndReloadPrompt() {
		// Verify ExtensionPromptDelayGuard behavior directly without real sleeps.
		let guardObj = ExtensionPromptDelayGuard(requiresDelay: true, delay: 0.5, autoStart: false)
		precondition(!guardObj.isAcceptEnabled)
		guardObj.unlock()
		precondition(guardObj.isAcceptEnabled)

		let noDelayGuard = ExtensionPromptDelayGuard(requiresDelay: false, delay: 0.5, autoStart: false)
		precondition(noDelayGuard.isAcceptEnabled)

		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let activeTab = coordinator.state.activeAttachedHandle!

			// Queue three prompts: #501 install (with 500ms anti-clickjacking delay), #502 uninstall, #503 blocked.
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 501,
				kind: RI_EXTENSION_PROMPT_INSTALL,
				extensionID: "ext_install_1",
				extensionName: "Grammarly",
				permissions: ["Read and change all your data on all websites"],
				acceptLabel: "Add Extension",
				cancelLabel: "Cancel"
			)
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 502,
				kind: RI_EXTENSION_PROMPT_UNINSTALL,
				extensionID: "ext_uninstall_2",
				extensionName: "Old Helper",
				checkboxLabel: "Report abuse"
			)
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 503,
				kind: RI_EXTENSION_PROMPT_BLOCKED,
				extensionID: "ext_blocked_3",
				extensionName: "Policy Blocked",
				message: "Blocked by administrator policy."
			)

			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 501)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(501))
			precondition(coordinator.activeExtensionPromptDelayGuard?.isAcceptEnabled == false)

			// Pressing Return while anti-clickjacking lock is active must NOT confirm.
			let returnEvent = makeKeyEvent(characters: "\r", modifiers: [], keyCode: 36)
			if let overlay = ArcModalPresenter.activeOverlay(in: coordinator.window) {
				overlay.keyDown(with: returnEvent)
			}
			precondition(host.extensionPromptResponses.isEmpty, "Return during 500ms lock must not accept")
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 501)

			// Unlock the anti-clickjacking guard, then Return confirms #501 and automatically advances to #502.
			coordinator.activeExtensionPromptDelayGuard?.unlock()
			if let overlay = ArcModalPresenter.activeOverlay(in: coordinator.window) {
				overlay.keyDown(with: returnEvent)
			}
			precondition(host.extensionPromptResponses.count == 1)
			precondition(host.extensionPromptResponses[0].requestID == 501)
			precondition(host.extensionPromptResponses[0].decision == RI_EXTENSION_PROMPT_ACCEPT)

			// #502 uninstall prompt is now presented; resolve with abuse report checked.
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 502)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(502))
			coordinator.extensionsController.resolvePrompt(requestID: 502, decision: .acceptWithOption)
			precondition(host.extensionPromptResponses.count == 2)
			precondition(host.extensionPromptResponses[1].decision == RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION)

			// #503 blocked notice is now presented; SDK cancellation dismisses it cleanly.
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 503)
			emitPromptCancelled(on: host, profile: p1Handle, requestID: 503)
			precondition(coordinator.extensionsController.presentedPrompt == nil)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))

			// Changing siteAccess across browsing / RI_EXTENSIONS_CHANGED must NOT trigger
			// any heuristic reload modal now that the SDK delivers authoritative reload prompts.
			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_site_perm",
					name: "Dark Reader",
					siteAccess: .onClick
				)
			]
			emitExtensionsChanged(on: host, profile: p1Handle, tab: activeTab)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))

			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_site_perm",
					name: "Dark Reader",
					siteAccess: .onSite
				)
			]
			emitExtensionsChanged(on: host, profile: p1Handle, tab: activeTab)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window),
			             "siteAccess changes alone must not trigger false-positive heuristic reload modals")

			// Authoritative SDK RI_EXTENSION_PROMPT_RELOAD_PAGE presents native reload-page modal
			// and resolves through extension_respond_prompt.
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				tab: activeTab,
				requestID: 504,
				kind: RI_EXTENSION_PROMPT_RELOAD_PAGE,
				extensionID: "ext_site_perm",
				extensionName: "Dark Reader"
			)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(504))
			precondition(coordinator.extensionsController.presentedPrompt?.kind == .reloadPage)

			if let overlay = ArcModalPresenter.activeOverlay(in: coordinator.window) {
				overlay.keyDown(with: returnEvent)
			}
			precondition(host.extensionPromptResponses.last?.requestID == 504)
			precondition(host.extensionPromptResponses.last?.decision == RI_EXTENSION_PROMPT_ACCEPT)
			precondition(!ArcModalPresenter.isPresented(in: coordinator.window))
		}
	}

	// MARK: - 9. Auto-Pin General Setting & .crx Installation

	private static func testAutoPinSettingAndCrxInstallation() {
		let suiteName = "com.riarc.tests.ext.autopin.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		let prefs = BrowserPreferences(userDefaults: defaults)
		precondition(prefs.pinNewExtensionsToToolbar == true, "Pin new extensions to Toolbar must default ON")

		prefs.pinNewExtensionsToToolbar = false
		let reloadedPrefs = BrowserPreferences(userDefaults: defaults)
		precondition(reloadedPrefs.pinNewExtensionsToToolbar == false)
		reloadedPrefs.resetAllPreferences()
		precondition(reloadedPrefs.pinNewExtensionsToToolbar == true)

		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false, preferences: reloadedPrefs)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)

			// Install #1 with pinNewExtensionsToToolbar == true -> auto-pins via SDK.
			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_new_1",
					name: "New Ext 1",
					flags: [.enabled, .canPin, .actionEnabled],
					pinnedIndex: -1
				)
			]
			emitInstallCompleted(on: host, profile: p1Handle, extensionID: "ext_new_1", extensionName: "New Ext 1")
			precondition(host.setExtensionPinnedCalls.contains { $0.extensionID == "ext_new_1" && $0.pinned == true })

			// Install #2 with pinNewExtensionsToToolbar == false -> does NOT auto-pin.
			reloadedPrefs.pinNewExtensionsToToolbar = false
			host.extensionsByProfile[p1Handle]?.append(
				SDKExtensionInfo(
					id: "ext_new_2",
					name: "New Ext 2",
					flags: [.enabled, .canPin, .actionEnabled],
					pinnedIndex: -1
				)
			)
			emitInstallCompleted(on: host, profile: p1Handle, extensionID: "ext_new_2", extensionName: "New Ext 2")
			precondition(!host.setExtensionPinnedCalls.contains { $0.extensionID == "ext_new_2" })

			// Direct .crx installation and file:// .crx URL routing.
			precondition(coordinator.installCrxExtension(at: "/tmp/direct.crx") == RI_OK)
			precondition(host.installCrxExtensionCalls.last?.path == "/tmp/direct.crx")

			host.emit(RI_OPEN_URL_REQUESTED, profile: p1Handle, url: "file:///tmp/downloaded-plugin.crx")
			precondition(host.installCrxExtensionCalls.last?.path == "/tmp/downloaded-plugin.crx")
			precondition(BrowserSessionCoordinator.localCrxFilePath(from: "https://example.com/plugin.crx") == nil)
		}
	}

	// MARK: - 10. chrome.commands Shortcut Routing & chrome.omnibox Keywords

	private static func testChromeCommandsRoutingRespectingCustomShortcutsAndOmniboxKeywords() {
		let suiteName = "com.riarc.tests.ext.shortcuts.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		let prefs = BrowserPreferences(userDefaults: defaults)
		// Configure custom search engine (DuckDuckGo) to prove chrome.omnibox bypasses custom search URL hijacking.
		prefs.searchEnginePreset = .duckDuckGo

		let host = makeHost()
		host.defaultAcceleratorHandled = true
		let fixture = makeTwoProfileStore()
		OmnibarAcceptHook.calls.removeAll()
		defer {
			OmnibarAcceptHook.base = nil
			OmnibarAcceptHook.calls.removeAll()
		}

		host.withAPI(customize: { api in
			OmnibarAcceptHook.base = api.omnibar_accept
			api.omnibar_accept = { session, generation, candidateID, targetTab, outTab in
				OmnibarAcceptHook.calls.append((session, generation, candidateID, targetTab))
				return OmnibarAcceptHook.base?(session, generation, candidateID, targetTab, outTab) ?? RI_OK
			}
		}) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false, preferences: prefs)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!

			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(
					id: "ext_cmd_1",
					name: "Quick Search",
					shortName: "QuickSearch",
					flags: [.enabled, .pinned, .canPin, .actionEnabled],
					pinnedIndex: 0
				)
			]
			host.extensionCommandsByProfile[p1Handle] = [
				SDKExtensionCommand(
					extensionID: "ext_cmd_1",
					commandName: "toggle-sidebar-note",
					description: "Toggle Note",
					shortcut: "Ctrl+Option+J",
					isActive: true,
					isGlobal: false,
					isActionCommand: false,
					keyCode: 0x4A, // 'J'
					modifiers: UInt32(RI_KEY_MOD_CONTROL | RI_KEY_MOD_ALT)
				)
			]
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)

			// 1. Non-colliding chrome.commands shortcut dispatches through SDK accelerator routing.
			let ctrlOptJ = makeKeyEvent(characters: "j", modifiers: [.control, .option], keyCode: 38)
			precondition(coordinator.handleExtensionShortcutEvent(ctrlOptJ) == true)
			precondition(host.dispatchExtensionAcceleratorCalls.count == 1)
			precondition(host.dispatchExtensionAcceleratorCalls[0].keyCode == 0x4A)

			// 2. User customizes a RiArc shortcut to Control+Option+J -> extension command MUST yield.
			prefs.setCustomShortcut(
				ShortcutBinding(keyEquivalent: "j", modifiers: [.control, .option]),
				for: "newTab"
			)
			precondition(coordinator.handleExtensionShortcutEvent(ctrlOptJ) == false)
			precondition(host.dispatchExtensionAcceleratorCalls.count == 1, "Extension command must not override user-customized RiArc shortcut")

			// 3. chrome.omnibox keyword suggestion displays extension name badge and accepts via omnibar_accept.
			coordinator.perform(.newTab)
			let omnibarSession = host.omnibarCallbacks.keys.sorted().last!
			coordinator.layout.commandBar.model.text = "qs hello"
			coordinator.layout.commandBar.model.textChanged("qs hello")
			emitOmnibarSnapshot(
				on: host,
				session: omnibarSession,
				requestID: host.omnibarQueries.last!.requestID,
				generation: 1,
				candidateID: 42,
				contents: "hello",
				description: "Search Quick Search for hello",
				destinationURL: "chrome-extension://ext_cmd_1/?q=hello",
				isSearch: true
			)
			let suggestions = coordinator.layout.commandBar.model.snapshot.suggestions
			let extSuggestion = suggestions.first { suggestion in
				if case .extensionOmnibox = suggestion.kind { return true }
				return false
			}
			precondition(extSuggestion != nil, "chrome.omnibox candidate must map to .extensionOmnibox")
			if case .extensionOmnibox(let extName) = extSuggestion!.kind {
				precondition(extName == "Quick Search")
			}

			// Accepting the chrome.omnibox candidate must invoke SDK omnibar_accept directly
			// rather than redirecting to DuckDuckGo.
			let createdBefore = host.createdTabs.count
			let navBefore = host.navigatedCalls.count
			coordinator.commandBarSubmit("qs hello", newTab: true)
			precondition(OmnibarAcceptHook.calls.count == 1)
			precondition(OmnibarAcceptHook.calls[0].candidateID == 42)
			precondition(host.createdTabs.count == createdBefore && host.navigatedCalls.count == navBefore)
		}
	}

	// MARK: - 11. Modal Replacement Cancels Active Extension Prompt & Resumes Queue

	private static func testModalReplacementCancelsExtensionPromptAndResumesQueue() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)

			// Queue two extension prompts (#601 active, #602 queued).
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 601,
				kind: RI_EXTENSION_PROMPT_INSTALL,
				extensionID: "ext_displaced_1",
				extensionName: "Displaced One"
			)
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 602,
				kind: RI_EXTENSION_PROMPT_INSTALL,
				extensionID: "ext_queued_2",
				extensionName: "Queued Two"
			)
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 601)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(601))

			// Replacing the active extension prompt with another modal (Quit Confirmation)
			// must cleanly cancel #601 in the SDK, keep Quit Confirmation active, and hold #602 queued.
			coordinator.presentQuitConfirmationModal()
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation,
			             "Replacing modal must remain active rather than being clobbered by queued prompts")
			precondition(host.extensionPromptResponses.count == 1)
			precondition(host.extensionPromptResponses[0].requestID == 601)
			precondition(host.extensionPromptResponses[0].decision == RI_EXTENSION_PROMPT_CANCEL)
			precondition(coordinator.extensionsController.presentedPrompt == nil)

			// A third prompt arriving while Quit Confirmation is open queues cleanly without stealing focus.
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 603,
				kind: RI_EXTENSION_PROMPT_BLOCKED,
				extensionID: "ext_queued_3",
				extensionName: "Queued Three"
			)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation)

			// Cancelling Quit Confirmation resumes the extension prompt queue cleanly with #602.
			precondition(ArcModalPresenter.cancelActiveModal(in: coordinator.window))
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 602)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(602))

			// Resolving #602 advances to #603.
			coordinator.extensionsController.resolvePrompt(requestID: 602, decision: .cancel)
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 603)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .extensionPrompt(603))
		}
	}

	// MARK: - 12. Profile Removal Purges Prompts, Closes Standalone Popups & Recovers on profile_close Failure

	private static func testProfileRemovalPurgesPromptsAndPreservesStateOnCloseFailure() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()
		ProfileCloseOrderHook.order.removeAll()
		ProfileCloseOrderHook.failNextProfileClose = false
		defer {
			ProfileCloseOrderHook.baseTabClose = nil
			ProfileCloseOrderHook.baseProfileClose = nil
			ProfileCloseOrderHook.order.removeAll()
			ProfileCloseOrderHook.failNextProfileClose = false
		}

		host.withAPI(customize: { api in
			ProfileCloseOrderHook.baseTabClose = api.tab_close
			ProfileCloseOrderHook.baseProfileClose = api.profile_close
			api.tab_close = { tab in
				ProfileCloseOrderHook.order.append("tab:\(tab)")
				return ProfileCloseOrderHook.baseTabClose?(tab) ?? RI_OK
			}
			api.profile_close = { profile in
				ProfileCloseOrderHook.order.append("profile:\(profile)")
				if ProfileCloseOrderHook.failNextProfileClose {
					ProfileCloseOrderHook.failNextProfileClose = false
					return RI_BUSY
				}
				return ProfileCloseOrderHook.baseProfileClose?(profile) ?? RI_OK
			}
		}) { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)

			coordinator.openProfileIfNeeded(fixture.p2.id)
			let p2Handle = coordinator.profileHandle(for: fixture.p2.id)!
			host.extensionsByProfile[p2Handle] = [
				SDKExtensionInfo(id: "ext_work_1", name: "Work Ext", pinnedIndex: 0)
			]
			host.emitProfileReady(p2Handle)

			// Open a standalone popup on p2 and queue prompts belonging to p2 (active + queued) and p1 (queued).
			emitPopupCreated(
				on: host,
				profile: p2Handle,
				sourceTab: 0,
				newTab: 9401,
				url: "chrome-extension://extwork/auth.html",
				dispositionCode: 2
			)
			precondition(coordinator.standalonePopupWindows[9401] != nil)

			emitPromptRequested(
				on: host,
				profile: p2Handle,
				requestID: 701,
				kind: RI_EXTENSION_PROMPT_INSTALL,
				extensionID: "ext_p2_active",
				extensionName: "P2 Active"
			)
			emitPromptRequested(
				on: host,
				profile: p2Handle,
				requestID: 702,
				kind: RI_EXTENSION_PROMPT_PERMISSIONS,
				extensionID: "ext_p2_queued",
				extensionName: "P2 Queued"
			)
			emitPromptRequested(
				on: host,
				profile: p1Handle,
				requestID: 703,
				kind: RI_EXTENSION_PROMPT_INSTALL,
				extensionID: "ext_p1_surviving",
				extensionName: "P1 Surviving"
			)
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 701)

			// First, simulate profile_close returning RI_BUSY -> deleteProfile must throw,
			// preserve SQLite profile, keep extension cache intact, and restore runtime subsystems.
			ProfileCloseOrderHook.failNextProfileClose = true
			ProfileCloseOrderHook.order.removeAll()
			var didThrow = false
			do {
				try coordinator.deleteProfile(fixture.p2.id)
			} catch {
				didThrow = true
			}
			precondition(didThrow, "deleteProfile must throw when profile_close returns RI_BUSY")
			precondition(coordinator.snapshot.profiles.contains { $0.id == fixture.p2.id })
			// Standalone popup was closed BEFORE profile_close attempt.
			let tabCloseIdx = ProfileCloseOrderHook.order.firstIndex(of: "tab:9401")
			let profileCloseIdx = ProfileCloseOrderHook.order.firstIndex(of: "profile:\(p2Handle)")
			precondition(tabCloseIdx != nil && profileCloseIdx != nil && tabCloseIdx! < profileCloseIdx!,
			             "Standalone popup must be closed before profile_close")
			precondition(coordinator.standalonePopupWindows[9401] == nil)
			// p2 prompts (#701 active and #702 queued) were purged/cancelled, and p1's #703 advanced cleanly.
			precondition(host.extensionPromptResponses.contains { $0.requestID == 701 && $0.decision == RI_EXTENSION_PROMPT_CANCEL })
			precondition(host.extensionPromptResponses.contains { $0.requestID == 702 && $0.decision == RI_EXTENSION_PROMPT_CANCEL })
			precondition(coordinator.extensionsController.presentedPrompt?.requestID == 703,
			             "Unrelated profile p1 prompt #703 must advance after p2 prompts are purged")
			// Profile p2 runtime subsystems must NOT be left half-destroyed after failed profile_close.
			precondition(coordinator.state.profileRuntime.windowHandle(forProfileID: fixture.p2.id) != nil,
			             "windowHandle must be restored after failed profile_close")
			precondition(coordinator.state.profileRuntime.omnibarHandle(forProfileID: fixture.p2.id) != nil,
			             "omnibarHandle must be restored after failed profile_close")
			precondition(coordinator.state.profileRuntime.historyHandle(forProfileID: fixture.p2.id) != nil,
			             "historyHandle must be restored after failed profile_close")
			precondition(coordinator.state.profileRuntime.faviconStore(forProfileID: fixture.p2.id) != nil,
			             "faviconStore must be restored after failed profile_close")
			precondition(coordinator.extensionsController.cachedExtensions(forProfileID: fixture.p2.id).map(\.id) == ["ext_work_1"],
			             "extension cache must not be wiped when profile_close fails")

			// Now succeed deleting p2 with another standalone popup open -> closes popup before profile_close and removes cache.
			emitPopupCreated(
				on: host,
				profile: p2Handle,
				sourceTab: 0,
				newTab: 9402,
				url: "chrome-extension://extwork/auth2.html",
				dispositionCode: 2
			)
			ProfileCloseOrderHook.order.removeAll()
			try! coordinator.deleteProfile(fixture.p2.id)
			let tab2Idx = ProfileCloseOrderHook.order.firstIndex(of: "tab:9402")
			let prof2Idx = ProfileCloseOrderHook.order.firstIndex(of: "profile:\(p2Handle)")
			precondition(tab2Idx != nil && prof2Idx != nil && tab2Idx! < prof2Idx!)
			precondition(!coordinator.snapshot.profiles.contains { $0.id == fixture.p2.id })
			precondition(coordinator.extensionsController.cachedExtensions(forProfileID: fixture.p2.id).isEmpty)
		}
	}

	// MARK: - 13. Toolbar mouseDown+mouseUp Click-to-Toggle & Split View Per-Tab Popup Scoping/Observation

	private static func testToolbarClickToToggleAndSplitViewPerTabScopingObservation() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)
			coordinator.activateItem(fixture.tab1.id)
			let group = coordinator.splitItems([fixture.tab1.id, fixture.tab2.id])
			precondition(group != nil)

			let tab1Handle = coordinator.state.tabRuntime.handle(forItemID: fixture.tab1.id)!
			let tab2Handle = coordinator.state.tabRuntime.handle(forItemID: fixture.tab2.id)!

			let tab1Opaque = EngineTabHandle(rawValue: tab1Handle)
			let tab2Opaque = EngineTabHandle(rawValue: tab2Handle)

			// Build two ExtensionActionTriggerNSViews (for extA on pane1/tab1 and extA on pane2/tab2)
			// hosted inside coordinator.window so hitTest works deterministically in headless mode.
			let hostContainer = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
			let triggerPane1 = ExtensionActionTriggerNSView(frame: NSRect(x: 10, y: 8, width: 24, height: 24))
			triggerPane1.extensionID = "ext_toggle"
			triggerPane1.tabHandle = tab1Opaque
			triggerPane1.onLeftClick = { view in
				coordinator.extensionsController.viewState.onInvokeAction?("ext_toggle", tab1Opaque, view, nil)
			}
			let triggerPane2 = ExtensionActionTriggerNSView(frame: NSRect(x: 50, y: 8, width: 24, height: 24))
			triggerPane2.extensionID = "ext_toggle"
			triggerPane2.tabHandle = tab2Opaque
			triggerPane2.onLeftClick = { view in
				coordinator.extensionsController.viewState.onInvokeAction?("ext_toggle", tab2Opaque, view, nil)
			}
			hostContainer.addSubview(triggerPane1)
			hostContainer.addSubview(triggerPane2)
			coordinator.window.contentView?.addSubview(hostContainer)
			defer { hostContainer.removeFromSuperview() }

			// Open popup for (ext_toggle, tab1Handle).
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8901,
				extensionID: "ext_toggle",
				width: 320,
				height: 240
			)
			precondition(coordinator.extensionPopupController.isPresented)

			// Verify Split View active-popup highlight is strictly scoped by (extensionID, tabHandle).
			let extState = coordinator.extensionsController.viewState
			precondition(extState.isPopupActive(forExtensionID: "ext_toggle", tabHandle: tab1Opaque))
			precondition(!extState.isPopupActive(forExtensionID: "ext_toggle", tabHandle: tab2Opaque),
			             "Pane 2 must NOT highlight when popup is open for Pane 1")
			precondition(!extState.isPopupActive(forExtensionID: "ext_other", tabHandle: tab1Opaque))

			// Verify Split View pane cluster visibility tracks popup state reactively after hover leaves.
			let headerTheme = StagePaneHeaderTheme.defaultTheme(colors: BrowserColors(isDark: false), isFocused: true)
			let clusterPane1Open = StagePaneExtensionsClusterView(
				extensionsState: extState,
				isHoverRevealActive: false,
				tabHandle: tab1Opaque,
				availableWidth: 420,
				headerTheme: headerTheme
			)
			let clusterPane2Open = StagePaneExtensionsClusterView(
				extensionsState: extState,
				isHoverRevealActive: false,
				tabHandle: tab2Opaque,
				availableWidth: 420,
				headerTheme: headerTheme
			)
			precondition(clusterPane1Open.isPopupActiveInPane && clusterPane1Open.showPaneExtensions)
			precondition(!clusterPane2Open.isPopupActiveInPane && !clusterPane2Open.showPaneExtensions)

			// Simulate exact real-world click sequence on triggerPane1:
			// 1. Local monitor receives leftMouseDown -> dismisses popup AND suppresses re-open on mouseUp.
			// 2. triggerPane1 receives mouseDown then mouseUp -> MUST NOT call tab_invoke_extension_action.
			let pane1CenterInWindow = triggerPane1.convert(NSPoint(x: 12, y: 12), to: nil)
			let mouseDownPane1 = NSEvent.mouseEvent(
				with: .leftMouseDown,
				location: pane1CenterInWindow,
				modifierFlags: [],
				timestamp: 1.0,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				eventNumber: 1,
				clickCount: 1,
				pressure: 1.0
			)!
			let mouseUpPane1 = NSEvent.mouseEvent(
				with: .leftMouseUp,
				location: pane1CenterInWindow,
				modifierFlags: [],
				timestamp: 1.05,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				eventNumber: 2,
				clickCount: 1,
				pressure: 0.0
			)!
			let invokeCountBeforeToggle = host.invokeExtensionActionCalls.count
			_ = coordinator.extensionPopupController.handleLocalMouseEvent(mouseDownPane1)
			triggerPane1.mouseDown(with: mouseDownPane1)
			triggerPane1.mouseUp(with: mouseUpPane1)

			precondition(!coordinator.extensionPopupController.isPresented,
			             "Clicking open extension toolbar icon must toggle popup closed")
			precondition(host.invokeExtensionActionCalls.count == invokeCountBeforeToggle,
			             "mouseUp after outside-click mouseDown dismiss must NOT re-open the same popup")

			// After popup closes with hover away, Pane 1's cluster immediately hides.
			precondition(!clusterPane1Open.isPopupActiveInPane && !clusterPane1Open.showPaneExtensions,
			             "Pane 1 extension cluster must update when popup closes after hover leaves")

			// A subsequent click on triggerPane1 now invokes the action normally.
			triggerPane1.mouseDown(with: mouseDownPane1)
			triggerPane1.mouseUp(with: mouseUpPane1)
			precondition(host.invokeExtensionActionCalls.count == invokeCountBeforeToggle + 1)
			precondition(host.invokeExtensionActionCalls.last?.tab == tab1Handle)

			// Re-open popup on Pane 1, then click the SAME extension on Pane 2 (different tabHandle):
			// MUST dismiss Pane 1's popup AND invoke ext_toggle on Pane 2!
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8902,
				extensionID: "ext_toggle",
				width: 320,
				height: 240
			)
			let pane2CenterInWindow = triggerPane2.convert(NSPoint(x: 12, y: 12), to: nil)
			let mouseDownPane2 = NSEvent.mouseEvent(
				with: .leftMouseDown,
				location: pane2CenterInWindow,
				modifierFlags: [],
				timestamp: 2.0,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				eventNumber: 3,
				clickCount: 1,
				pressure: 1.0
			)!
			let mouseUpPane2 = NSEvent.mouseEvent(
				with: .leftMouseUp,
				location: pane2CenterInWindow,
				modifierFlags: [],
				timestamp: 2.05,
				windowNumber: coordinator.window.windowNumber,
				context: nil,
				eventNumber: 4,
				clickCount: 1,
				pressure: 0.0
			)!
			let invokeBeforePane2 = host.invokeExtensionActionCalls.count
			_ = coordinator.extensionPopupController.handleLocalMouseEvent(mouseDownPane2)
			triggerPane2.mouseDown(with: mouseDownPane2)
			triggerPane2.mouseUp(with: mouseUpPane2)
			precondition(host.invokeExtensionActionCalls.count == invokeBeforePane2 + 1,
			             "Clicking same extension on a different Split View pane must invoke for that pane")
			precondition(host.invokeExtensionActionCalls.last?.tab == tab2Handle)

			// Direct invokeAction on Pane 2 while Pane 1's popup is still open (e.g. via DevTools inspect lock)
			// must also invoke Pane 2 rather than toggling closed.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8903,
				extensionID: "ext_toggle",
				width: 320,
				height: 240
			)
			let invokeBeforeDirect = host.invokeExtensionActionCalls.count
			_ = coordinator.extensionsController.invokeAction(extensionID: "ext_toggle", tabHandle: tab2Opaque)
			precondition(host.invokeExtensionActionCalls.count == invokeBeforeDirect + 1)
			precondition(host.invokeExtensionActionCalls.last?.tab == tab2Handle)
		}
	}

	// MARK: - 14. Standalone Popup Renderer Termination Cleanup & Permission Handling

	private static func testStandalonePopupRendererTerminationAndPermissionLifecycle() {
		let host = makeHost()
		let fixture = makeTwoProfileStore()

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			host.emitProfileReady(p1Handle)

			// 1. Open standalone popup #9501 and test permission request, user Allow, permission cancel, and close-time dismiss.
			emitPopupCreated(
				on: host,
				profile: p1Handle,
				sourceTab: 0,
				newTab: 9501,
				url: "https://oauth.example/login",
				dispositionCode: 2
			)
			let popup1 = coordinator.standalonePopupWindows[9501]!

			emitPermissionRequested(
				on: host,
				profile: p1Handle,
				tab: 9501,
				requestID: 4001,
				permissionType: RI_PERMISSION_NOTIFICATIONS,
				origin: "https://oauth.example"
			)
			emitPermissionRequested(
				on: host,
				profile: p1Handle,
				tab: 9501,
				requestID: 4002,
				permissionType: RI_PERMISSION_GEOLOCATION,
				origin: "https://oauth.example"
			)
			emitPermissionRequested(
				on: host,
				profile: p1Handle,
				tab: 9501,
				requestID: 4003,
				permissionType: RI_PERMISSION_AUDIO_CAPTURE,
				origin: "https://oauth.example"
			)
			precondition(popup1.permissionModel.prompt?.requestID == 4001)
			precondition(popup1.pendingPermissions.count == 3)

			// User clicks Allow on #4001 -> forwards to SDK and advances popover to #4002.
			popup1.permissionModel.respondAllow(for: 4001)
			precondition(host.permissionResponses.count == 1)
			precondition(host.permissionResponses[0].requestID == 4001)
			precondition(host.permissionResponses[0].decision == RI_PERMISSION_ALLOW_PERSISTENT)
			precondition(popup1.permissionModel.prompt?.requestID == 4002)

			// SDK cancels #4002 -> removes cleanly and advances to #4003.
			emitPermissionCancelled(on: host, profile: p1Handle, tab: 9501, requestID: 4002)
			precondition(popup1.permissionModel.prompt?.requestID == 4003)

			// Renderer terminates while #4003 is still pending -> dismisses pending permission,
			// detaches AND closes the SDK tab handle so it never leaks or wedges profile_close.
			host.emit(RI_RENDERER_TERMINATED, profile: p1Handle, tab: 9501, code: 1)
			precondition(coordinator.standalonePopupWindows[9501] == nil)
			precondition(host.permissionResponses.contains {
				$0.requestID == 4003 && $0.decision == RI_PERMISSION_DISMISS
			}, "Closing standalone popup on renderer termination must resolve pending permissions")
			precondition(host.detachCalls.contains(9501),
			             "Renderer termination on standalone popup must detach tab handle")
			precondition(host.closedTabs.contains(9501),
			             "Renderer termination on standalone popup must close SDK tab handle")
		}
	}

	// MARK: - 15. Extension Popup & State Isolation Across Undo/Redo, Empty Space, and Space Deletion

	private static func testExtensionIsolationAcrossUndoEmptySpaceAndDeleteSpace() {
		let host = makeHost()
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Home", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Office Empty", sortOrder: 1)
		let tab1 = SidebarItemRecord(
			profileID: p1.id,
			spaceID: s1.id,
			section: .today,
			kind: .tab,
			title: "Personal Tab",
			currentURL: "https://personal.example/",
			sortOrder: 0
		)
		try! store.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [tab1], setActiveSpaceID: s1.id)

		host.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.extensionsByProfile[p1Handle] = [
				SDKExtensionInfo(id: "ext_p1", name: "Personal Ext", pinnedIndex: 0)
			]
			host.emitProfileReady(p1Handle)

			coordinator.openProfileIfNeeded(p2.id)
			let p2Handle = coordinator.profileHandle(for: p2.id)!
			host.extensionsByProfile[p2Handle] = [
				SDKExtensionInfo(id: "ext_p2", name: "Work Ext", pinnedIndex: 0)
			]
			host.emitProfileReady(p2Handle)

			coordinator.activateItem(tab1.id)
			let tab1Handle = coordinator.state.activeAttachedHandle!
			precondition(coordinator.extensionsController.viewState.activeProfileID == p1.id)
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_p1"])

			// 1. Open extension popup in s1 (p1), then delete active space s1 -> switches to empty space s2 (p2):
			//    MUST dismiss open popup AND resync extension state to p2 even though s2 is empty!
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: tab1Handle,
				popupHandle: 8951,
				extensionID: "ext_p1",
				width: 300,
				height: 240
			)
			precondition(coordinator.extensionPopupController.isPresented)

			try! coordinator.deleteSpace(s1.id)
			precondition(coordinator.activeSpace?.id == s2.id)
			precondition(!coordinator.extensionPopupController.isPresented,
			             "deleteSpace must dismiss open extension popup")
			precondition(coordinator.extensionsController.viewState.activeProfileID == p2.id,
			             "Switching to empty space s2 after deleteSpace must resync activeProfileID to p2")
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_p2"],
			             "Empty-space reconciliation must show p2 extensions instead of stale p1 extensions")

			// 2. Open extension popup in s2 (p2), then Undo deleteSpace -> switches back to s1 (p1):
			//    MUST dismiss p2 popup AND resync extension state back to p1!
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p2Handle,
				tab: 0,
				popupHandle: 8952,
				extensionID: "ext_p2",
				width: 300,
				height: 240
			)
			precondition(coordinator.extensionPopupController.isPresented)
			precondition(coordinator.undoWorkspaceAction())
			precondition(coordinator.activeSpace?.id == s1.id)
			precondition(!coordinator.extensionPopupController.isPresented,
			             "Undo changing active space/profile must dismiss open extension popup")
			precondition(coordinator.extensionsController.viewState.activeProfileID == p1.id)
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_p1"])

			// 3. Redo deleteSpace -> switches back to empty s2 (p2) and resyncs extensions to p2.
			emitPopupEvent(
				on: host,
				type: RI_EXTENSION_POPUP_OPENED,
				profile: p1Handle,
				tab: coordinator.state.activeAttachedHandle ?? 0,
				popupHandle: 8953,
				extensionID: "ext_p1",
				width: 300,
				height: 240
			)
			precondition(coordinator.redoWorkspaceAction())
			precondition(coordinator.activeSpace?.id == s2.id)
			precondition(!coordinator.extensionPopupController.isPresented)
			precondition(coordinator.extensionsController.viewState.activeProfileID == p2.id)
			precondition(coordinator.extensionsController.viewState.extensions.map(\.id) == ["ext_p2"])
		}
	}

	// MARK: - 16. ABI Struct-Size Bounds Guard, Non-QWERTY Shortcuts & Uninstall Return-Key Checkbox

	private static func testABIStructSizeBoundsNonQWERTYShortcutsAndUninstallReturnKey() {
		// 1. ABI minimum item_struct_size guard rejects undersized structs safely.
		let host = makeHost()
		host.extensionsByProfile[101] = [
			SDKExtensionInfo(id: "ext_bounds", name: "Bounds Test")
		]
		host.extensionCommandsByProfile[101] = [
			SDKExtensionCommand(
				extensionID: "ext_bounds",
				commandName: "_execute_action",
				description: "Run",
				shortcut: "Command+Shift+K",
				isActive: true,
				isGlobal: false,
				isActionCommand: true,
				keyCode: 0x4B,
				modifiers: UInt32(RI_KEY_MOD_COMMAND | RI_KEY_MOD_SHIFT)
			)
		]
		host.withAPI(customize: { api in
			api.profile_list_extensions = { profile, _, callback, context in
				guard let callback, let activeHost = TestSDKHost.current else { return RI_INVALID_ARGUMENT }
				TestSDKHostMarshaling.withCExtensionList(activeHost.extensionsByProfile[profile] ?? []) { listPtr in
					var copy = listPtr.pointee
					copy.item_struct_size = 16
					withUnsafePointer(to: &copy) { callback(context, $0) }
				}
				return RI_OK
			}
			api.profile_list_extension_commands = { profile, callback, context in
				guard let callback, let activeHost = TestSDKHost.current else { return RI_INVALID_ARGUMENT }
				TestSDKHostMarshaling.withCExtensionCommandList(activeHost.extensionCommandsByProfile[profile] ?? []) { listPtr in
					var copy = listPtr.pointee
					copy.item_struct_size = 16
					withUnsafePointer(to: &copy) { callback(context, $0) }
				}
				return RI_OK
			}
		}) { ptr in
			let bridge = SDKBridge(api: ptr)
			let extRes = bridge.listExtensions(profile: 101)
			let cmdRes = bridge.listExtensionCommands(profile: 101)
			precondition(extRes.status == RI_OK && extRes.extensions.isEmpty,
			             "Undersized ri_extension_info item_struct_size must be ignored safely")
			precondition(cmdRes.status == RI_OK && cmdRes.commands.isEmpty,
			             "Undersized ri_extension_command item_struct_size must be ignored safely")
		}
		host.withAPI { ptr in
			let bridge = SDKBridge(api: ptr)
			precondition(bridge.listExtensions(profile: 101).extensions.count == 1)
			precondition(bridge.listExtensionCommands(profile: 101).commands.count == 1)
		}

		// 2. Non-QWERTY keyboard layout shortcut mapping respects charactersIgnoringModifiers.
		// AZERTY: physical keyCode 12 (US Q) -> 'a'; physical keyCode 0 (US A) -> 'q'; keyCode 13 (US W) -> 'z'
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 12, charactersIgnoringModifiers: "a") == 0x41)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 0, charactersIgnoringModifiers: "q") == 0x51)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 13, charactersIgnoringModifiers: "Z") == 0x5A)
		// QWERTZ: physical keyCode 16 (US Y) -> 'z'; physical keyCode 6 (US Z) -> 'y'
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 16, charactersIgnoringModifiers: "z") == 0x5A)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 6, charactersIgnoringModifiers: "y") == 0x59)
		// Dvorak: physical keyCode 8 (US C) -> 'j'; physical keyCode 38 (US J) -> 'h'
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 8, charactersIgnoringModifiers: "j") == 0x4A)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 38, charactersIgnoringModifiers: "h") == 0x48)
		// Colemak: physical keyCode 14 (US E) -> 'f'; physical keyCode 37 (US L) -> 'i'
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 14, charactersIgnoringModifiers: "f") == 0x46)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 37, charactersIgnoringModifiers: "i") == 0x49)
		// Fallback preserved for shifted US digits ("!" on keyCode 18 -> '1') and Cyrillic ("ф" on keyCode 0 -> 'A').
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 18, charactersIgnoringModifiers: "!") == 0x31)
		precondition(ExtensionKeyCodeMapper.chromiumVKey(forMacKeyCode: 0, charactersIgnoringModifiers: "ф") == 0x41)

		// 3. Uninstall confirmation modal Return-key respects "Report abuse" checkbox state.
		let uninstallHost = makeHost()
		let fixture = makeTwoProfileStore()
		uninstallHost.withAPI { ptr in
			let coordinator = BrowserSessionCoordinator(api: ptr, store: fixture.store, showWindow: false)
			defer { coordinator.stop() }
			let p1Handle = coordinator.profileHandle(for: fixture.p1.id)!
			uninstallHost.emitProfileReady(p1Handle)

			let returnEvent = makeKeyEvent(characters: "\r", modifiers: [], keyCode: 36)

			// Case A: Checkbox checked + Return -> RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION
			emitPromptRequested(
				on: uninstallHost,
				profile: p1Handle,
				requestID: 801,
				kind: RI_EXTENSION_PROMPT_UNINSTALL,
				extensionID: "ext_abuse_1",
				extensionName: "Abusive Ext",
				checkboxLabel: "Report abuse"
			)
			precondition(coordinator.activeExtensionUninstallPromptState != nil)
			coordinator.activeExtensionUninstallPromptState?.isCheckboxChecked = true
			ArcModalPresenter.activeOverlay(in: coordinator.window)?.keyDown(with: returnEvent)
			precondition(uninstallHost.extensionPromptResponses.last?.requestID == 801)
			precondition(uninstallHost.extensionPromptResponses.last?.decision == RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION,
			             "Return key on uninstall modal with checkbox checked must send ACCEPT_WITH_OPTION")

			// Case B: Checkbox unchecked + Return -> RI_EXTENSION_PROMPT_ACCEPT
			emitPromptRequested(
				on: uninstallHost,
				profile: p1Handle,
				requestID: 802,
				kind: RI_EXTENSION_PROMPT_UNINSTALL,
				extensionID: "ext_abuse_2",
				extensionName: "Normal Ext",
				checkboxLabel: "Report abuse"
			)
			precondition(coordinator.activeExtensionUninstallPromptState?.isCheckboxChecked == false)
			ArcModalPresenter.activeOverlay(in: coordinator.window)?.keyDown(with: returnEvent)
			precondition(uninstallHost.extensionPromptResponses.last?.requestID == 802)
			precondition(uninstallHost.extensionPromptResponses.last?.decision == RI_EXTENSION_PROMPT_ACCEPT)
		}
	}
}
