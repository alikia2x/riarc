import AppKit
import Foundation
import SQLite3

enum ImportWizardTests {
	private final class SendableBox<T>: @unchecked Sendable {
		var value: T
		init(_ value: T) { self.value = value }
	}

	static func runAll() {
		testMenuSettingsAndCommandBarEntryPoints()
		testWizardFlowKeyboardAndBackdropGuards()
		testSafariTCCBlockedDualPathAndFocusRecovery()
		testAsyncPreviewNoKeychainAndStaleGenerationDiscard()
		testExtensionsPreviewAndArchivedTabsVisibility()
		testTargetProfileMappingAndRepeatImportModes()
		testActiveImportCancellationAndCleanup()
		testPartialFailureSummaryMetrics()
		testDefaultActivateImportedSpaceAndNothingImportedOutcome()
		testBrowserBrandSilhouetteIconsAndHeadlessRendering()
		print("ImportWizardTests passed all checks.")
	}

	// MARK: - Helpers

	private static func pumpRunLoop(until predicate: () -> Bool, timeout: TimeInterval = 5.0) {
		let deadline = Date().addingTimeInterval(timeout)
		while !predicate() && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
	}

	private static func makeTempDir(_ prefix: String) throws -> URL {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	private static func makeBrowser(
		kind: ImportBrowserKind,
		rootPath: String,
		accessStatus: ImportAccessStatus = .accessible,
		profiles: [DiscoveredBrowserProfile]
	) -> DiscoveredBrowser {
		DiscoveredBrowser(
			kind: kind,
			rootURL: URL(fileURLWithPath: rootPath),
			accessStatus: accessStatus,
			profiles: profiles
		)
	}

	private static func makeProfile(
		kind: ImportBrowserKind,
		key: String,
		name: String,
		categories: Set<ImportCategory>,
		dirPath: String? = nil,
		isDefault: Bool = true
	) -> DiscoveredBrowserProfile {
		let dir = URL(fileURLWithPath: dirPath ?? "/tmp/riarc-test-\(kind.rawValue)-\(key)")
		return DiscoveredBrowserProfile(
			sourceBrowser: kind,
			sourceKey: key,
			directoryBasename: key,
			displayName: name,
			profileDirectoryURL: dir,
			userDataRootURL: dir.deletingLastPathComponent(),
			availableCategories: categories,
			accessStatus: .accessible,
			isDefault: isDefault
		)
	}

	private static func makeTestAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.set_event_callback = { _, _ in RI_OK }
		api.profile_open = { _, out in out?.pointee = 1; return RI_OK }
		api.profile_close = { _ in RI_OK }
		api.tab_close = { _ in RI_OK }
		api.tab_detach = { _ in RI_OK }
		api.tab_resign_focus = { _ in RI_OK }
		return api
	}

	private static func makeStubDependencies(
		browsers: [DiscoveredBrowser],
		existingProfiles: [ProfileRecord] = [ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)]
	) -> ImportWizardDependencies {
		ImportWizardDependencies(
			discoverBrowsers: { _ in browsers },
			recheckSafariAccess: { .fullDiskAccessRequired },
			rediscoverSafari: { nil },
			discoverCustomSource: { url in
				makeBrowser(
					kind: .safariExport,
					rootPath: url.path,
					profiles: [makeProfile(kind: .safariExport, key: "export", name: "Safari Export", categories: [.pinnedTabs, .folders, .history])]
				)
			},
			preview: { req, _, _, _, _, _ in
				ImportPreviewSummary(
					browser: req.browser.kind,
					counts: ImportCategoryCounts(
						profiles: req.selectedProfiles.count,
						spaces: req.browser.kind == .arc ? 2 : 0,
						favorites: req.browser.kind == .arc ? 4 : 0,
						pinnedTabs: 12,
						folders: 3,
						todayTabs: 0,
						splitGroups: 0,
						archivedTabs: req.browser.kind == .arc ? 5 : 0,
						history: 120,
						favicons: 40,
						extensions: req.browser.kind.usesChromiumCrypto ? 2 : 0,
						searchEngines: 1,
						autofillAddresses: 2,
						autofillCards: 1,
						passwords: 8,
						cookies: 55
					),
					profileCounts: [:],
					duplicateItemsSkipped: 3,
					blockedCategories: [:],
					warnings: [],
					requiresKeychainAuthorization: req.browser.kind.usesChromiumCrypto
						&& (req.selectedCategories.contains(.passwords) || req.selectedCategories.contains(.cookies))
				)
			},
			loadExtensionsPreview: { profiles in
				guard profiles.contains(where: { $0.sourceBrowser.usesChromiumCrypto }) else { return [] }
				return [
					ImportedExtensionEntry(extensionID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", isPinned: true, pinnedIndex: 0, name: "uBlock Origin"),
					ImportedExtensionEntry(extensionID: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", isPinned: false, pinnedIndex: -1, name: "1Password")
				]
			},
			execute: { req, _, progress in
				progress(ImportProgress(
					phase: .completed,
					currentCategory: nil,
					currentProfileName: nil,
					overallFraction: 1.0,
					categoryStatuses: Dictionary(uniqueKeysWithValues: req.selectedCategories.map { ($0, .completed(imported: 1, skipped: 0, failed: 0)) }),
					message: "Import complete."
				))
				return ImportResult(
					summary: ImportSummary(profilesCount: 1, spacesCount: 1, favoritesCount: 0, pinnedTabsCount: 1, foldersCount: 0, todayTabsCount: 0),
					counts: ImportCategoryCounts(pinnedTabs: 1),
					categoryStatuses: Dictionary(uniqueKeysWithValues: req.selectedCategories.map { ($0, .completed(imported: 1, skipped: 0, failed: 0)) }),
					duplicateItemsSkipped: 0,
					totalImported: req.selectedCategories.count,
					totalSkipped: 0,
					totalFailed: 0,
					warnings: [],
					cancelled: false,
					durationSeconds: 0.05,
					importedActiveSpaceID: nil,
					createdProfileIDs: []
				)
			},
			loadExistingProvenance: { _ in [] },
			existingProfiles: { existingProfiles },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)
	}

	private final class MockSettingsDelegate: SettingsActionDelegate {
		var openImportWizardCount = 0
		func settingsOpenImportWizard() {
			openImportWizardCount += 1
		}
	}

	private final class NoKeychainSpyProvider: KeychainSecretProvider {
		var lookupCount = 0
		func fetchSecret(service: String, account: String) -> KeychainSecretResult {
			lookupCount += 1
			return .denied("Keychain must not be accessed during discovery/preview")
		}
	}

	// MARK: - 1. Entry Points

	private static func testMenuSettingsAndCommandBarEntryPoints() {
		do {
			let temp = try makeTempDir("riarc-import-wizard-entries")
			defer { try? FileManager.default.removeItem(at: temp) }

			let store = try WorkspaceStore(databaseURL: temp.appendingPathComponent("workspace.db"))
			let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
			try store.createProfile(profile)
			try store.createSpace(SpaceRecord(profileID: profile.id, name: "Main", iconName: "sparkles", theme: .default, sortOrder: 0))

			var api = makeTestAPI()
			withUnsafePointer(to: &api) { apiPtr in
				let coordinator = BrowserSessionCoordinator(api: apiPtr, store: store, showWindow: false)
				defer { coordinator.stop() }
				let menuController = MainMenuController(coordinator: coordinator)
				coordinator.mainMenuController = menuController

				// Top menu bar: RiArc > Import From…
				let appMenu = menuController.mainMenu.items.first!.submenu!
				let importMenuItem = appMenu.items.first(where: { $0.title == "Import From…" })
				precondition(importMenuItem != nil, "RiArc menu must contain Import From… item")
				precondition(importMenuItem?.submenu == nil, "Import From… must open the wizard modal directly")
				precondition(importMenuItem?.representedObject as? BrowserCommand == .openImportWizard)
				precondition(coordinator.validateMenuItem(importMenuItem!))

				// Settings > General import control delegate wiring
				let settingsVM = SettingsViewModel()
				let mockSettingsDelegate = MockSettingsDelegate()
				settingsVM.actionDelegate = mockSettingsDelegate
				settingsVM.requestOpenImportWizard()
				precondition(mockSettingsDelegate.openImportWizardCount == 1, "Settings General import action must invoke delegate")

				// Command Bar keyword matching & zero-query entry
				precondition(BrowserSessionCoordinator.matchesImportWizardAction(query: "import"))
				precondition(BrowserSessionCoordinator.matchesImportWizardAction(query: "im"))
				precondition(BrowserSessionCoordinator.matchesImportWizardAction(query: "browser"))
				precondition(BrowserSessionCoordinator.matchesImportWizardAction(query: "import browser"))
				precondition(!BrowserSessionCoordinator.matchesImportWizardAction(query: ""))
				precondition(!BrowserSessionCoordinator.matchesImportWizardAction(query: "x"))
				precondition(!BrowserSessionCoordinator.matchesImportWizardAction(query: "github"))

				coordinator.commandBarChanged("", cursorUTF8: 0)
				precondition(
					coordinator.layout.commandBar.model.snapshot.suggestions.contains { $0.title == "Import from Browser…" },
					"Command Bar zero-query actions must include Import from Browser…"
				)

				// Legacy command routes cleanly to Import Wizard modal preselected to Arc
				coordinator.presentImportWizard(
					preselectedBrowser: .arc,
					dependencies: makeStubDependencies(browsers: [])
				)
				precondition(ImportWizardModalPresenter.isPresented(in: coordinator.window))
				precondition(coordinator.lastRequestedImportBrowser == .arc)
				precondition(coordinator.activeImportWizardViewModel != nil)

				// Clean dismissal removes overlay and releases view model
				coordinator.activeImportWizardViewModel?.finishAndDismiss()
				precondition(!ImportWizardModalPresenter.isPresented(in: coordinator.window))
				precondition(coordinator.activeImportWizardViewModel == nil)
			}
		} catch {
			preconditionFailure("testMenuSettingsAndCommandBarEntryPoints failed: \(error)")
		}
	}

	// MARK: - 2. Wizard Flow, Escape/Return & Backdrop Guards

	private static func testWizardFlowKeyboardAndBackdropGuards() {
		let chromeProfile = makeProfile(kind: .chrome, key: "Default", name: "Work Chrome", categories: [.pinnedTabs, .folders, .history, .passwords])
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome", profiles: [chromeProfile])

		let executeContBox = SendableBox<CheckedContinuation<ImportResult, Never>?>(nil)
		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { req, _, _, _, _, _ in
				ImportPreviewSummary(
					browser: req.browser.kind,
					counts: ImportCategoryCounts(pinnedTabs: 4, folders: 1, history: 10, passwords: 2),
					profileCounts: [:],
					duplicateItemsSkipped: 0,
					blockedCategories: [:],
					warnings: [],
					requiresKeychainAuthorization: req.selectedCategories.contains(.passwords)
				)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in
				await withCheckedContinuation { cont in
					executeContBox.value = cont
				}
			},
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [ProfileRecord(engineKey: "default", name: "Personal", sortOrder: 0)] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let window = ArcWindow()
		window.setContentSize(NSSize(width: 900, height: 640))
		let viewModel = ImportWizardViewModel(dependencies: deps)
		var dismissedCount = 0
		let overlay = ImportWizardModalPresenter.present(in: window, viewModel: viewModel) {
			dismissedCount += 1
		}
		precondition(overlay != nil)
		viewModel.start()
		pumpRunLoop(until: { !viewModel.isDiscovering && viewModel.selectedBrowser != nil })

		precondition(viewModel.step == .sourceSelection)
		precondition(viewModel.canDismissOutside)
		precondition(overlay?.canConfirm?() == true)

		// Return advances sourceSelection -> configure (without dismissing!)
		overlay?.onConfirm?()
		precondition(viewModel.step == .configure)
		precondition(dismissedCount == 0)
		pumpRunLoop(until: { !viewModel.isPreviewLoading && viewModel.previewSummary != nil })

		// Return advances configure -> importing
		overlay?.onConfirm?()
		precondition(viewModel.step == .importing)
		precondition(!viewModel.canDismissOutside, "Active import must block outside-click dismissal")
		precondition(overlay?.canConfirm?() == false, "Return must be disabled during active import")

		// Backdrop click and Escape MUST NOT dismiss while importing
		viewModel.handleBackdropCancel()
		overlay?.onEscape?()
		precondition(viewModel.step == .importing)
		precondition(dismissedCount == 0)
		precondition(ImportWizardModalPresenter.isPresented(in: window))

		// Complete import cleanly -> summary
		pumpRunLoop(until: { executeContBox.value != nil })
		executeContBox.value?.resume(returning: ImportResult(
			summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 4, foldersCount: 1, todayTabsCount: 0),
			counts: ImportCategoryCounts(pinnedTabs: 4, folders: 1),
			categoryStatuses: [.pinnedTabs: .completed(imported: 4, skipped: 0, failed: 0)],
			duplicateItemsSkipped: 0,
			totalImported: 4,
			totalSkipped: 0,
			totalFailed: 0,
			warnings: [],
			cancelled: false,
			durationSeconds: 0.1,
			importedActiveSpaceID: nil,
			createdProfileIDs: []
		))
		pumpRunLoop(until: { viewModel.step == .summary })

		precondition(viewModel.canDismissOutside)
		precondition(overlay?.canConfirm?() == true)
		overlay?.onConfirm?()
		precondition(dismissedCount == 1)
		precondition(!ImportWizardModalPresenter.isPresented(in: window))
	}

	// MARK: - 3. Safari TCC Blocked Dual-Path & Focus Re-check Recovery

	private static func testSafariTCCBlockedDualPathAndFocusRecovery() {
		let blockedSafari = makeBrowser(kind: .safari, rootPath: "/tmp/safari", accessStatus: .fullDiskAccessRequired, profiles: [])
		let safariPersonal = makeProfile(kind: .safari, key: "default", name: "Personal", categories: [.pinnedTabs, .folders, .history])
		let unlockedSafari = makeBrowser(kind: .safari, rootPath: "/tmp/safari", accessStatus: .accessible, profiles: [safariPersonal])

		let accessGrantedBox = SendableBox(false)
		var openedURLs: [URL] = []
		var activationHandler: (() -> Void)?
		var observerRemoved = false
		let exportZipURL = URL(fileURLWithPath: "/tmp/SafariExport.zip")

		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [blockedSafari] },
			recheckSafariAccess: { accessGrantedBox.value ? .accessible : .fullDiskAccessRequired },
			rediscoverSafari: { accessGrantedBox.value ? unlockedSafari : nil },
			discoverCustomSource: { url in
				makeBrowser(
					kind: .safariExport,
					rootPath: url.path,
					profiles: [makeProfile(kind: .safariExport, key: "zip", name: "Safari Export", categories: [.pinnedTabs, .folders, .history])]
				)
			},
			preview: { req, _, _, _, _, _ in
				ImportPreviewSummary(
					browser: req.browser.kind,
					counts: ImportCategoryCounts(pinnedTabs: 2, history: 5),
					profileCounts: [:],
					duplicateItemsSkipped: 0,
					blockedCategories: [:],
					warnings: [],
					requiresKeychainAuthorization: false
				)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in fatalError("unused") },
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { url in
				openedURLs.append(url)
				return true
			},
			chooseCustomSourceURL: { kind in
				kind == .safariExportZip ? exportZipURL : nil
			},
			observeAppActivation: { handler in
				activationHandler = handler
				return NSObject()
			},
			removeAppActivationObserver: { _ in
				observerRemoved = true
			}
		)

		let vm = ImportWizardViewModel(dependencies: deps)
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })

		precondition(vm.isSelectedSafariBlocked)
		precondition(!vm.canProceedFromSource)

		// Deep link to macOS System Settings > Full Disk Access
		vm.openSafariFullDiskAccessSettings()
		precondition(openedURLs == [ImportWizardViewModel.safariFullDiskAccessURL])

		// Regaining focus while still blocked increments check count and stays blocked
		activationHandler?()
		pumpRunLoop(until: { vm.safariAccessCheckCount == 1 })
		precondition(vm.isSelectedSafariBlocked)
		precondition(!vm.canProceedFromSource)

		// Once Full Disk Access is granted, regaining focus recovers Safari cleanly
		accessGrantedBox.value = true
		activationHandler?()
		pumpRunLoop(until: { vm.safariAccessCheckCount == 2 && !vm.isSelectedSafariBlocked })
		precondition(vm.selectedBrowser?.kind == .safari)
		precondition(vm.selectedBrowser?.accessStatus.isAccessible == true)
		precondition(vm.selectedProfiles.map(\.displayName) == ["Personal"])
		precondition(vm.canProceedFromSource)

		// Alternative dual path: picking a Safari Export .zip archive
		vm.pickCustomSource(.safariExportZip)
		pumpRunLoop(until: { vm.selectedBrowser?.kind == .safariExport })
		precondition(vm.canProceedFromSource)

		vm.cancelAndCleanup()
		precondition(observerRemoved, "Cleanup must remove app activation observer")
	}

	// MARK: - 4. Async Preview Without Keychain Prompts & Stale Generation Discard

	private static func testAsyncPreviewNoKeychainAndStaleGenerationDiscard() {
		do {
			let temp = try makeTempDir("riarc-import-wizard-preview")
			defer { try? FileManager.default.removeItem(at: temp) }

			// Build a minimal real Chromium profile directory with encrypted Login Data + Bookmarks.
			let profileDir = temp.appendingPathComponent("Default", isDirectory: true)
			try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
			let bookmarksJSON = """
			{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[{"type":"url","name":"Example","url":"https://example.com/"}]}}}
			"""
			try bookmarksJSON.data(using: .utf8)!.write(to: profileDir.appendingPathComponent("Bookmarks"))
			let loginDB = profileDir.appendingPathComponent("Login Data")
			var db: OpaquePointer?
			precondition(sqlite3_open(loginDB.path, &db) == SQLITE_OK)
			sqlite3_exec(db, "CREATE TABLE logins (origin_url TEXT, username_value TEXT, password_value BLOB);", nil, nil, nil)
			sqlite3_exec(db, "INSERT INTO logins VALUES ('https://example.com/', 'alice', X'763130010203');", nil, nil, nil)
			sqlite3_close(db)

			let keychainSpy = NoKeychainSpyProvider()
			let engine = ImportEngine(keychainProvider: keychainSpy)
			let profile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs, .folders, .passwords], dirPath: profileDir.path)
			let chrome = makeBrowser(kind: .chrome, rootPath: temp.path, profiles: [profile])

			let deps = ImportWizardDependencies(
				discoverBrowsers: { _ in [chrome] },
				recheckSafariAccess: { .accessible },
				rediscoverSafari: { nil },
				discoverCustomSource: { _ in chrome },
				preview: { req, profiles, spaces, items, prov, cancel in
					try await engine.preview(
						request: req,
						existingProfiles: profiles,
						existingSpaces: spaces,
						existingItems: items,
						existingProvenance: prov,
						cancellation: cancel
					)
				},
				loadExtensionsPreview: { profiles in
					ImportWizardDependencies.readMergedExtensions(for: profiles)
				},
				execute: { _, _, _ in fatalError("unused") },
				loadExistingProvenance: { _ in [] },
				existingProfiles: { [] },
				existingSpaces: { [] },
				existingItems: { [] },
				openSystemURL: { _ in true },
				chooseCustomSourceURL: { _ in nil },
				observeAppActivation: { _ in nil },
				removeAppActivationObserver: { _ in }
			)

			let vm = ImportWizardViewModel(dependencies: deps)
			vm.start()
			pumpRunLoop(until: { !vm.isDiscovering })
			precondition(
				vm.selectedCategories == Set([.pinnedTabs, .folders, .passwords]),
				"All available categories including passwords must be selected by default"
			)
			vm.proceedToConfigure()
			pumpRunLoop(until: { !vm.isPreviewLoading && vm.previewSummary != nil })

			precondition(keychainSpy.lookupCount == 0, "Dry-run preview must never prompt macOS Keychain")
			precondition(vm.previewCount(for: .passwords) == 1)
			precondition(!vm.showsKeychainNotice, "Redundant Keychain notice banner must be removed")
			precondition(vm.previewSummary?.requiresKeychainAuthorization == true)
			vm.cancelAndCleanup()

			// Autofill-only with encrypted payment card also hides the redundant Keychain notice.
			let afProfileDir = temp.appendingPathComponent("AutofillOnly")
			try FileManager.default.createDirectory(at: afProfileDir, withIntermediateDirectories: true)
			let webDB = afProfileDir.appendingPathComponent("Web Data")
			var wdb: OpaquePointer?
			precondition(sqlite3_open(webDB.path, &wdb) == SQLITE_OK)
			sqlite3_exec(wdb, "CREATE TABLE credit_cards (name_on_card TEXT, expiration_month INTEGER, expiration_year INTEGER, card_number_encrypted BLOB, nickname TEXT);", nil, nil, nil)
			sqlite3_exec(wdb, "INSERT INTO credit_cards VALUES ('Grace', 5, 2030, X'7631300102030405060708090A0B0C0D0E0F10', 'Card');", nil, nil, nil)
			sqlite3_close(wdb)

			let afProfile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.autofill], dirPath: afProfileDir.path)
			let afChrome = makeBrowser(kind: .chrome, rootPath: afProfileDir.path, profiles: [afProfile])
			let afDeps = ImportWizardDependencies(
				discoverBrowsers: { _ in [afChrome] },
				recheckSafariAccess: { .accessible },
				rediscoverSafari: { nil },
				discoverCustomSource: { _ in afChrome },
				preview: { req, profiles, spaces, items, prov, cancel in
					try await engine.preview(
						request: req,
						existingProfiles: profiles,
						existingSpaces: spaces,
						existingItems: items,
						existingProvenance: prov,
						cancellation: cancel
					)
				},
				loadExtensionsPreview: { _ in [] },
				execute: { _, _, _ in fatalError("unused") },
				loadExistingProvenance: { _ in [] },
				existingProfiles: { [] },
				existingSpaces: { [] },
				existingItems: { [] },
				openSystemURL: { _ in true },
				chooseCustomSourceURL: { _ in nil },
				observeAppActivation: { _ in nil },
				removeAppActivationObserver: { _ in }
			)
			let afVM = ImportWizardViewModel(dependencies: afDeps)
			afVM.start()
			pumpRunLoop(until: { !afVM.isDiscovering })
			afVM.proceedToConfigure()
			pumpRunLoop(until: { !afVM.isPreviewLoading && afVM.previewSummary != nil })
			precondition(keychainSpy.lookupCount == 0, "Autofill-only preview must never touch Keychain")
			precondition(afVM.selectedCategories == [.autofill])
			precondition(afVM.previewSummary?.requiresKeychainAuthorization == true)
			precondition(!afVM.showsKeychainNotice, "Autofill-only must not display redundant Keychain notice")
			afVM.cancelAndCleanup()
		} catch {
			preconditionFailure("testAsyncPreviewNoKeychainAndStaleGenerationDiscard failed: \(error)")
		}

		// Out-of-order stale preview response must be ignored.
		let chromeProfile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs, .history])
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-stale", profiles: [chromeProfile])
		let firstContBox = SendableBox<CheckedContinuation<ImportPreviewSummary, Error>?>(nil)
		let secondContBox = SendableBox<CheckedContinuation<ImportPreviewSummary, Error>?>(nil)
		let callIndexBox = SendableBox(0)

		let staleDeps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { _, _, _, _, _, _ in
				callIndexBox.value += 1
				let idx = callIndexBox.value
				return try await withCheckedThrowingContinuation { cont in
					if idx == 1 { firstContBox.value = cont } else { secondContBox.value = cont }
				}
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in fatalError("unused") },
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let staleVM = ImportWizardViewModel(dependencies: staleDeps)
		staleVM.start()
		pumpRunLoop(until: { !staleVM.isDiscovering })
		staleVM.proceedToConfigure()
		pumpRunLoop(until: { firstContBox.value != nil })

		// Trigger a second preview while the first is still in flight
		staleVM.toggleCategory(.history)
		pumpRunLoop(until: { secondContBox.value != nil })

		secondContBox.value?.resume(returning: ImportPreviewSummary(
			browser: .chrome,
			counts: ImportCategoryCounts(pinnedTabs: 99, history: 42),
			profileCounts: [:],
			duplicateItemsSkipped: 0,
			blockedCategories: [:],
			warnings: [],
			requiresKeychainAuthorization: false
		))
		pumpRunLoop(until: { staleVM.previewCount(for: .history) == 42 })

		// Resolving the stale first request must NOT overwrite 99/42
		firstContBox.value?.resume(returning: ImportPreviewSummary(
			browser: .chrome,
			counts: ImportCategoryCounts(pinnedTabs: 1, history: 1),
			profileCounts: [:],
			duplicateItemsSkipped: 0,
			blockedCategories: [:],
			warnings: [],
			requiresKeychainAuthorization: false
		))
		pumpRunLoop(until: { false }, timeout: 0.05)
		precondition(staleVM.previewCount(for: .pinnedTabs) == 99)
		precondition(staleVM.previewCount(for: .history) == 42)
		staleVM.cancelAndCleanup()
	}

	// MARK: - 5. Extensions Preview List & Archived Tabs Visibility

	private static func testExtensionsPreviewAndArchivedTabsVisibility() {
		let arcProfile = makeProfile(
			kind: .arc,
			key: "default",
			name: "Default",
			categories: [.spacesAndTabs, .pinnedTabs, .folders, .archivedTabs, .extensions]
		)
		let arc = makeBrowser(kind: .arc, rootPath: "/tmp/arc", profiles: [arcProfile])
		let chromeProfile = makeProfile(
			kind: .chrome,
			key: "Default",
			name: "Default",
			categories: [.pinnedTabs, .folders, .extensions]
		)
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome", profiles: [chromeProfile])

		let vm = ImportWizardViewModel(dependencies: makeStubDependencies(browsers: [arc, chrome]))
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })

		// Arc includes Archived Tabs when present
		precondition(vm.availableWorkspaceCategories.contains(.archivedTabs))
		vm.proceedToConfigure()
		pumpRunLoop(until: { !vm.isPreviewLoading && !vm.previewExtensions.isEmpty })
		precondition(vm.previewExtensions.count == 2)
		precondition(vm.previewExtensions.first?.isPinned == true)
		precondition(vm.previewExtensions.first?.name == "uBlock Origin")

		// Switching to Chrome hides Archived Tabs
		vm.goBackToSourceSelection()
		vm.selectBrowser(chrome.id)
		precondition(!vm.availableWorkspaceCategories.contains(.archivedTabs))
		vm.cancelAndCleanup()
	}

	// MARK: - 6. Target Profile Mapping & Repeat-Import Mode Toggling

	private static func testTargetProfileMappingAndRepeatImportModes() {
		let workProfile = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let chromeProfile = makeProfile(kind: .chrome, key: "Default", name: "Chrome Work", categories: [.pinnedTabs, .folders])
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-map", profiles: [chromeProfile])

		let capturedRequestsBox = SendableBox<[ImportRequest]>([])
		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { req, _, _, _, _, _ in
				capturedRequestsBox.value.append(req)
				return ImportPreviewSummary(
					browser: .chrome,
					counts: ImportCategoryCounts(pinnedTabs: 3),
					profileCounts: [:],
					duplicateItemsSkipped: req.mode == .mergeSkipDuplicates ? 2 : 0,
					blockedCategories: [:],
					warnings: [],
					requiresKeychainAuthorization: false
				)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in fatalError("unused") },
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [workProfile] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let vm = ImportWizardViewModel(dependencies: deps)
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })
		precondition(vm.targetProfileID == nil, "Default target profile must create a new Profile per source profile")
		precondition(vm.repeatImportMode == .mergeSkipDuplicates, "Default repeat-import mode must merge & skip duplicates")

		vm.proceedToConfigure()
		pumpRunLoop(until: { capturedRequestsBox.value.count == 1 })
		precondition(capturedRequestsBox.value.last?.mode == .mergeSkipDuplicates)
		precondition(capturedRequestsBox.value.last?.targetProfileID == nil)

		vm.setTargetProfileID(workProfile.id)
		pumpRunLoop(until: { capturedRequestsBox.value.count == 2 })
		precondition(capturedRequestsBox.value.last?.targetProfileID == workProfile.id)

		vm.setRepeatImportMode(.intoNewSpace(name: nil))
		pumpRunLoop(until: { capturedRequestsBox.value.count == 3 })
		precondition(capturedRequestsBox.value.last?.mode == .intoNewSpace(name: nil))

		vm.setNewSpaceName("Imported Chrome")
		pumpRunLoop(until: { capturedRequestsBox.value.count == 4 })
		precondition(capturedRequestsBox.value.last?.mode == .intoNewSpace(name: "Imported Chrome"))
		vm.cancelAndCleanup()
	}

	// MARK: - 7. Active-Import Cancellation & Cleanup

	private static func testActiveImportCancellationAndCleanup() {
		let chromeProfile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs, .history])
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-cancel", profiles: [chromeProfile])

		let tokenSeenBox = SendableBox<ImportCancellationToken?>(nil)
		let executeContBox = SendableBox<CheckedContinuation<ImportResult, Never>?>(nil)

		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { _, _, _, _, _, _ in
				ImportPreviewSummary(browser: .chrome, counts: ImportCategoryCounts(pinnedTabs: 2, history: 100), profileCounts: [:], duplicateItemsSkipped: 0, blockedCategories: [:], warnings: [], requiresKeychainAuthorization: false)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, token, _ in
				tokenSeenBox.value = token
				return await withCheckedContinuation { cont in
					executeContBox.value = cont
				}
			},
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let vm = ImportWizardViewModel(dependencies: deps)
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })
		vm.proceedToConfigure()
		pumpRunLoop(until: { !vm.isPreviewLoading })

		vm.startImport()
		pumpRunLoop(until: { tokenSeenBox.value != nil && executeContBox.value != nil })
		precondition(vm.step == .importing)
		precondition(tokenSeenBox.value?.isCancelled == false)

		vm.cancelImport()
		precondition(vm.isCancelling)
		precondition(tokenSeenBox.value?.isCancelled == true, "Cancel button must cancel in-flight import token")

		executeContBox.value?.resume(returning: ImportResult(
			summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 0, foldersCount: 0, todayTabsCount: 0),
			counts: ImportCategoryCounts(),
			categoryStatuses: [.pinnedTabs: .cancelled, .history: .cancelled],
			duplicateItemsSkipped: 0,
			totalImported: 0,
			totalSkipped: 0,
			totalFailed: 0,
			warnings: [],
			cancelled: true,
			durationSeconds: 0.2,
			importedActiveSpaceID: nil,
			createdProfileIDs: []
		))
		pumpRunLoop(until: { vm.step == .summary })
		precondition(vm.summaryMetrics?.outcome == .cancelled)
		vm.cancelAndCleanup()
	}

	// MARK: - 8. Partial-Failure Summary Metrics

	private static func testPartialFailureSummaryMetrics() {
		let chromeProfile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs, .history, .passwords, .cookies])
		let chrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-partial", profiles: [chromeProfile])

		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [chrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in chrome },
			preview: { _, _, _, _, _, _ in
				ImportPreviewSummary(browser: .chrome, counts: ImportCategoryCounts(pinnedTabs: 10, history: 50, passwords: 8, cookies: 20), profileCounts: [:], duplicateItemsSkipped: 4, blockedCategories: [:], warnings: [], requiresKeychainAuthorization: true)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in
				ImportResult(
					summary: ImportSummary(profilesCount: 1, spacesCount: 1, favoritesCount: 0, pinnedTabsCount: 10, foldersCount: 0, todayTabsCount: 0),
					counts: ImportCategoryCounts(pinnedTabs: 10, history: 50),
					categoryStatuses: [
						.pinnedTabs: .completed(imported: 10, skipped: 4, failed: 0),
						.history: .completed(imported: 50, skipped: 2, failed: 0),
						.passwords: .keychainDenied("User cancelled Keychain authorization."),
						.cookies: .failed("Cookie database unreadable.")
					],
					duplicateItemsSkipped: 4,
					totalImported: 60,
					totalSkipped: 6,
					totalFailed: 1,
					warnings: ["Keychain authorization was denied for Passwords."],
					cancelled: false,
					durationSeconds: 1.2,
					importedActiveSpaceID: nil,
					createdProfileIDs: []
				)
			},
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let vm = ImportWizardViewModel(dependencies: deps)
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })
		vm.proceedToConfigure()
		vm.toggleCategory(.history)
		vm.toggleCategory(.passwords)
		vm.toggleCategory(.cookies)
		pumpRunLoop(until: { !vm.isPreviewLoading })

		vm.startImport()
		pumpRunLoop(until: { vm.step == .summary })

		let metrics = vm.summaryMetrics!
		precondition(metrics.outcome == .partialFailure)
		precondition(metrics.importedCount == 60)
		precondition(metrics.skippedDuplicatesCount == 4)
		precondition(metrics.otherSkippedCount == 2)
		precondition(metrics.failedItemsCount == 1)
		precondition(metrics.issueCategoriesCount == 2)
		vm.cancelAndCleanup()
	}

	// MARK: - 9. Default Activate Imported Space & Nothing-Imported Outcome

	private static func testDefaultActivateImportedSpaceAndNothingImportedOutcome() {
		let blockedChrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-blocked", accessStatus: .fullDiskAccessRequired, profiles: [])
		let deps = ImportWizardDependencies(
			discoverBrowsers: { _ in [blockedChrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in blockedChrome },
			preview: { _, _, _, _, _, _ in
				ImportPreviewSummary(browser: .chrome, counts: ImportCategoryCounts(), profileCounts: [:], duplicateItemsSkipped: 0, blockedCategories: [:], warnings: [], requiresKeychainAuthorization: false)
			},
			loadExtensionsPreview: { _ in [] },
			execute: { _, _, _ in
				ImportResult(
					summary: ImportSummary(profilesCount: 0, spacesCount: 0, favoritesCount: 0, pinnedTabsCount: 0, foldersCount: 0, todayTabsCount: 0),
					counts: ImportCategoryCounts(),
					categoryStatuses: [.pinnedTabs: .completed(imported: 0, skipped: 0, failed: 0)],
					duplicateItemsSkipped: 0,
					totalImported: 0,
					totalSkipped: 0,
					totalFailed: 0,
					warnings: [],
					cancelled: false,
					durationSeconds: 0.05,
					importedActiveSpaceID: nil,
					createdProfileIDs: []
				)
			},
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)

		let vm = ImportWizardViewModel(dependencies: deps)
		precondition(vm.activateImportedSpace, "Import wizard must activate an imported Space by default so results are immediately visible")
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering })
		precondition(vm.isSelectedBrowserBlocked, "Non-Safari blocked browsers must expose isSelectedBrowserBlocked")
		precondition(!vm.isSelectedSafariBlocked)
		precondition(!vm.canProceedFromSource)
		vm.cancelAndCleanup()

		// Zero imported & zero skipped must report .nothingImported instead of .success.
		let accessibleProfile = makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs])
		let accessibleChrome = makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-empty", profiles: [accessibleProfile])
		let emptyDeps = ImportWizardDependencies(
			discoverBrowsers: { _ in [accessibleChrome] },
			recheckSafariAccess: { .accessible },
			rediscoverSafari: { nil },
			discoverCustomSource: { _ in accessibleChrome },
			preview: deps.preview,
			loadExtensionsPreview: { _ in [] },
			execute: deps.execute,
			loadExistingProvenance: { _ in [] },
			existingProfiles: { [] },
			existingSpaces: { [] },
			existingItems: { [] },
			openSystemURL: { _ in true },
			chooseCustomSourceURL: { _ in nil },
			observeAppActivation: { _ in nil },
			removeAppActivationObserver: { _ in }
		)
		let emptyVM = ImportWizardViewModel(dependencies: emptyDeps)
		emptyVM.start()
		pumpRunLoop(until: { !emptyVM.isDiscovering })
		emptyVM.proceedToConfigure()
		pumpRunLoop(until: { !emptyVM.isPreviewLoading })
		emptyVM.startImport()
		pumpRunLoop(until: { emptyVM.step == .summary })
		precondition(emptyVM.summaryMetrics?.outcome == .nothingImported)
		emptyVM.cancelAndCleanup()
	}

	// MARK: - 10. Monochrome Browser Brand Silhouette Icons & Headless Rendering

	private static func testBrowserBrandSilhouetteIconsAndHeadlessRendering() {
		// Every ImportBrowserKind must map to its expected monochrome brand silhouette glyph.
		precondition(ImportBrowserBrandGlyphKind(browserKind: .arc) == .arc)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .chrome) == .chrome)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .chromeBeta) == .chrome)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .chromeCanary) == .chrome)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .chromium) == .chrome)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .safari) == .safari)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .safariExport) == .safari)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .firefox) == .firefox)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .brave) == .brave)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .edge) == .edge)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .vivaldi) == .vivaldi)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .htmlBookmarks) == .htmlBookmarks)
		precondition(ImportBrowserBrandGlyphKind(browserKind: .custom) == .customFolder)

		// Every vector silhouette must produce a non-empty, well-bounded path inside a 24x24 optical box.
		let box = CGRect(x: 0, y: 0, width: 24, height: 24)
		for kind in ImportBrowserKind.allCases {
			let shape = ImportBrowserBrandShape(kind: kind)
			let path = shape.path(in: box)
			precondition(!path.isEmpty, "Brand silhouette path for \(kind.rawValue) must not be empty")
			let bounds = path.boundingRect
			precondition(bounds.width >= 10 && bounds.height >= 10, "Brand silhouette for \(kind.rawValue) must fill optical box proportionally")
			precondition(
				bounds.minX >= -0.5 && bounds.minY >= -0.5 && bounds.maxX <= 24.5 && bounds.maxY <= 24.5,
				"Brand silhouette for \(kind.rawValue) must stay within optical bounds (got \(bounds))"
			)
		}

		// Zero-size rect must safely return an empty path without NaN.
		precondition(ImportBrowserBrandShape(kind: .arc).path(in: .zero).isEmpty)

		// Distinct major browser families must generate distinct vector geometries.
		let majorKinds: [ImportBrowserKind] = [.arc, .chrome, .safari, .firefox, .brave, .edge, .vivaldi, .htmlBookmarks, .custom]
		let renderedBounds = Set(majorKinds.map { kind -> String in
			let r = ImportBrowserBrandShape(kind: kind).path(in: box).boundingRect
			return "\(Int((r.minX * 10).rounded())),\(Int((r.minY * 10).rounded())),\(Int((r.width * 10).rounded())),\(Int((r.height * 10).rounded()))"
		})
		precondition(renderedBounds.count >= 6, "Major browser silhouettes must have distinct vector geometry")

		// Headless render across sourceSelection, configure, and summary with multiple browsers.
		let browsers: [DiscoveredBrowser] = [
			makeBrowser(kind: .arc, rootPath: "/tmp/arc-glyph", profiles: [makeProfile(kind: .arc, key: "default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .chrome, rootPath: "/tmp/chrome-glyph", profiles: [makeProfile(kind: .chrome, key: "Default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .safari, rootPath: "/tmp/safari-glyph", profiles: [makeProfile(kind: .safari, key: "default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .firefox, rootPath: "/tmp/firefox-glyph", profiles: [makeProfile(kind: .firefox, key: "default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .brave, rootPath: "/tmp/brave-glyph", profiles: [makeProfile(kind: .brave, key: "Default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .edge, rootPath: "/tmp/edge-glyph", profiles: [makeProfile(kind: .edge, key: "Default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .vivaldi, rootPath: "/tmp/vivaldi-glyph", profiles: [makeProfile(kind: .vivaldi, key: "Default", name: "Default", categories: [.pinnedTabs])]),
			makeBrowser(kind: .custom, rootPath: "/tmp/custom-glyph", profiles: [makeProfile(kind: .custom, key: "custom", name: "Custom", categories: [.pinnedTabs])])
		]

		let vm = ImportWizardViewModel(dependencies: makeStubDependencies(browsers: browsers))
		let window = ArcWindow()
		window.setContentSize(NSSize(width: 900, height: 640))
		let overlay = ImportWizardModalPresenter.present(in: window, viewModel: vm)
		precondition(overlay != nil)
		vm.start()
		pumpRunLoop(until: { !vm.isDiscovering && vm.selectedBrowser != nil })
		overlay?.layoutSubtreeIfNeeded()

		vm.proceedToConfigure()
		pumpRunLoop(until: { !vm.isPreviewLoading && vm.previewSummary != nil })
		overlay?.layoutSubtreeIfNeeded()

		vm.startImport()
		pumpRunLoop(until: { vm.step == .summary })
		overlay?.layoutSubtreeIfNeeded()

		vm.finishAndDismiss()
	}
}
