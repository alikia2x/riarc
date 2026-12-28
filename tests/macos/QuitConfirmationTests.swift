import AppKit
import Foundation

enum QuitConfirmationTests {
	static func runAll() {
		testAppMenuWarnBeforeQuittingToggleAndSync()
		testActiveDownloadDisablesDontAskAgainSecondaryAction()
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "org.riarc.tests.quitConfirm.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (defaults, suiteName)
	}

	private static func makeMinimalSDKAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.set_event_callback = { _, _ in RI_OK }
		api.profile_open = { _, outHandle in
			outHandle?.pointee = 1
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		api.tab_create = { _, _, outHandle in
			outHandle?.pointee = 10
			return RI_OK
		}
		return api
	}

	static func testAppMenuWarnBeforeQuittingToggleAndSync() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let previousMainMenu = NSApp.mainMenu
		defer { NSApp.mainMenu = previousMainMenu }

		var api = makeMinimalSDKAPI()
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)

		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			let controller = MainMenuController.install(with: coordinator, preferences: prefs)
			let appMenu = controller.mainMenu.items[0].submenu!
			guard let quitIndex = appMenu.items.firstIndex(where: { ($0.representedObject as? BrowserCommand) == .quit }),
			      quitIndex > 0 else {
				preconditionFailure("RiArc app menu must contain a Quit item preceded by Warn Before Quitting")
			}
			let warnItem = appMenu.items[quitIndex - 1]
			precondition(warnItem.action == #selector(MainMenuController.toggleWarnBeforeQuitting(_:)),
			             "Warn Before Quitting must appear immediately above Quit RiArc")

			// Initial state mirrors preference.
			precondition(warnItem.state == (prefs.warnBeforeQuitting ? .on : .off))
			precondition(controller.validateMenuItem(warnItem))

			// Toggling via menu updates and persists preference in isolated suite.
			controller.toggleWarnBeforeQuitting(warnItem)
			precondition(prefs.warnBeforeQuitting == true)
			precondition(warnItem.state == .on)
			let reloaded = BrowserPreferences(userDefaults: defaults)
			precondition(reloaded.warnBeforeQuitting == true)

			// External change (e.g. Settings > General or "Quit, and don't ask again") syncs checkmark immediately.
			prefs.warnBeforeQuitting = false
			precondition(warnItem.state == .off)

			// While a modal is active, validation disables the preference toggle.
			coordinator.presentQuitConfirmationModal()
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation)
			precondition(!controller.validateMenuItem(warnItem),
			             "Warn Before Quitting menu item must be disabled while a modal is presented")
			ArcModalPresenter.dismiss(in: coordinator.window, notify: false)
			precondition(controller.validateMenuItem(warnItem))
		}
	}

	static func testActiveDownloadDisablesDontAskAgainSecondaryAction() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)
		prefs.warnBeforeQuitting = true

		var api = makeMinimalSDKAPI()
		let store = try! WorkspaceStore.inMemory()
		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Personal", sortOrder: 0)
		try! store.applyImport(profiles: [profile], spaces: [space], items: [], setActiveSpaceID: space.id)

		let clipboard = IsolatedTestClipboard()
		defer { clipboard.release() }

		withUnsafePointer(to: &api) { ptr in
			let coordinator = BrowserSessionCoordinator(
				api: ptr,
				store: store,
				showWindow: false,
				preferences: prefs,
				clipboard: clipboard
			)
			defer { coordinator.stop() }

			coordinator.presentQuitConfirmationModal(activeDownloadCount: 2)
			precondition(ArcModalPresenter.activeModalID(in: coordinator.window) == .quitConfirmation)
			precondition(!ArcModalPresenter.triggerSecondaryActionOnActiveModal(in: coordinator.window),
			             "Active downloads must suppress the 'don't ask again' secondary quit action")
			precondition(prefs.warnBeforeQuitting == true,
			             "Active download quit modal must preserve warnBeforeQuitting preference")
			ArcModalPresenter.dismiss(in: coordinator.window, notify: false)
		}
	}
}
