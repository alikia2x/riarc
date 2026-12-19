import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

// MARK: - Wizard Steps & Summary Models

enum ImportWizardStep: Equatable, Sendable {
	case sourceSelection
	case configure
	case importing
	case summary
}

enum ImportCustomPickerKind: Equatable, Sendable {
	case customFolder
	case safariExportZip
	case bookmarksHTML
}

enum ImportWizardSummaryOutcome: Equatable, Sendable {
	case success
	case nothingImported
	case partialFailure
	case cancelled
	case failed
}

struct ImportWizardSummaryMetrics: Equatable, Sendable {
	let importedCount: Int
	let skippedDuplicatesCount: Int
	let otherSkippedCount: Int
	let failedItemsCount: Int
	let issueCategoriesCount: Int
	let outcome: ImportWizardSummaryOutcome
}

// MARK: - Injectable Dependencies

struct ImportWizardDependencies {
	let discoverBrowsers: @Sendable (ImportCancellationToken?) async -> [DiscoveredBrowser]
	let recheckSafariAccess: @Sendable () async -> ImportAccessStatus
	let rediscoverSafari: @Sendable () async -> DiscoveredBrowser?
	let discoverCustomSource: @Sendable (URL) async -> DiscoveredBrowser
	let preview: @Sendable (
		ImportRequest,
		[ProfileRecord],
		[SpaceRecord],
		[SidebarItemRecord],
		[ImportProvenanceRecord],
		ImportCancellationToken?
	) async throws -> ImportPreviewSummary
	let loadExtensionsPreview: @Sendable ([DiscoveredBrowserProfile]) async -> [ImportedExtensionEntry]
	let execute: @Sendable (
		ImportRequest,
		ImportCancellationToken,
		@escaping @Sendable (ImportProgress) -> Void
	) async -> ImportResult
	let loadExistingProvenance: (String) -> [ImportProvenanceRecord]
	let existingProfiles: () -> [ProfileRecord]
	let existingSpaces: () -> [SpaceRecord]
	let existingItems: () -> [SidebarItemRecord]
	let openSystemURL: (URL) -> Bool
	let chooseCustomSourceURL: (ImportCustomPickerKind) -> URL?
	let observeAppActivation: (@escaping () -> Void) -> Any?
	let removeAppActivationObserver: (Any) -> Void

	static func live(
		engine: ImportEngine,
		host: ImportHostAdapter,
		homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
		panelWindowProvider: (() -> NSWindow?)? = nil
	) -> ImportWizardDependencies {
		ImportWizardDependencies(
			discoverBrowsers: { cancellation in
				await engine.discoverInstalledBrowsers(homeDirectory: homeDirectory, cancellation: cancellation)
			},
			recheckSafariAccess: {
				await engine.recheckSafariAccessAsync(homeDirectory: homeDirectory)
			},
			rediscoverSafari: {
				await engine.rediscoverSafari(homeDirectory: homeDirectory)
			},
			discoverCustomSource: { url in
				await engine.discoverCustomSource(at: url)
			},
			preview: { request, profiles, spaces, items, provenance, cancellation in
				try await engine.preview(
					request: request,
					existingProfiles: profiles,
					existingSpaces: spaces,
					existingItems: items,
					existingProvenance: provenance,
					cancellation: cancellation
				)
			},
			loadExtensionsPreview: { profiles in
				Self.readMergedExtensions(for: profiles)
			},
			execute: { request, cancellation, progress in
				await engine.execute(
					request: request,
					host: host,
					cancellation: cancellation,
					progress: progress
				)
			},
			loadExistingProvenance: { sourceBrowser in
				MainActor.assumeIsolated {
					(try? host.loadExistingProvenance(sourceBrowser: sourceBrowser)) ?? []
				}
			},
			existingProfiles: {
				MainActor.assumeIsolated { host.existingProfiles }
			},
			existingSpaces: {
				MainActor.assumeIsolated { host.existingSpaces }
			},
			existingItems: {
				MainActor.assumeIsolated { host.existingItems }
			},
			openSystemURL: { url in
				guard NSApp?.activationPolicy() != .prohibited else { return false }
				return NSWorkspace.shared.open(url)
			},
			chooseCustomSourceURL: { kind in
				guard NSApp?.activationPolicy() != .prohibited else { return nil }
				_ = panelWindowProvider?()
				let panel = NSOpenPanel()
				panel.allowsMultipleSelection = false
				switch kind {
				case .customFolder:
					panel.title = "Choose Browser Data Folder"
					panel.prompt = "Select"
					panel.canChooseFiles = false
					panel.canChooseDirectories = true
				case .safariExportZip:
					panel.title = "Choose Safari Export Archive"
					panel.prompt = "Select"
					panel.canChooseFiles = true
					panel.canChooseDirectories = false
					panel.allowedContentTypes = [.zip]
				case .bookmarksHTML:
					panel.title = "Choose Bookmarks HTML File"
					panel.prompt = "Select"
					panel.canChooseFiles = true
					panel.canChooseDirectories = false
					panel.allowedContentTypes = [.html]
				}
				return panel.runModal() == .OK ? panel.url : nil
			},
			observeAppActivation: { handler in
				NotificationCenter.default.addObserver(
					forName: NSApplication.didBecomeActiveNotification,
					object: nil,
					queue: .main
				) { _ in
					handler()
				}
			},
			removeAppActivationObserver: { token in
				NotificationCenter.default.removeObserver(token)
			}
		)
	}

	static func readMergedExtensions(for profiles: [DiscoveredBrowserProfile]) -> [ImportedExtensionEntry] {
		var merged: [ImportedExtensionEntry] = []
		var seenIDs = Set<String>()
		for profile in profiles where profile.sourceBrowser.usesChromiumCrypto {
			for ext in ChromiumDataImporter.readExtensions(in: profile.profileDirectoryURL) {
				if seenIDs.insert(ext.extensionID).inserted {
					merged.append(ext)
				}
			}
		}
		return merged.sorted { lhs, rhs in
			if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
			let lhsName = (lhs.name ?? lhs.extensionID).lowercased()
			let rhsName = (rhs.name ?? rhs.extensionID).lowercased()
			return lhsName < rhsName
		}
	}
}

// MARK: - Observer Lifetime Box

private final class ActivationObserverToken {
	private var token: Any?
	private let remove: (Any) -> Void

	init(token: Any?, remove: @escaping (Any) -> Void) {
		self.token = token
		self.remove = remove
	}

	func invalidate() {
		guard let current = token else { return }
		token = nil
		remove(current)
	}

	deinit {
		invalidate()
	}
}

// MARK: - Wizard View Model

final class ImportWizardViewModel: ObservableObject {
	static let safariFullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

	static let workspaceCategoryOrder: [ImportCategory] = [
		.spacesAndTabs,
		.favorites,
		.pinnedTabs,
		.folders,
		.todayTabs,
		.splitViews,
		.archivedTabs
	]

	static let browserDataCategoryOrder: [ImportCategory] = [
		.history,
		.favicons,
		.extensions,
		.searchEngines,
		.autofill,
		.passwords,
		.cookies
	]

	let dependencies: ImportWizardDependencies
	private let preselectedBrowserKind: ImportBrowserKind?

	@Published private(set) var step: ImportWizardStep = .sourceSelection
	@Published private(set) var isDiscovering = false
	@Published private(set) var discoveredBrowsers: [DiscoveredBrowser] = []
	@Published var selectedBrowserID: String?
	@Published var selectedProfileIDs: Set<String> = []
	@Published var selectedCategories: Set<ImportCategory> = []
	@Published var targetProfileID: UUID?
	@Published var repeatImportMode: ImportMode = .mergeSkipDuplicates
	@Published var newSpaceName: String = ""
	@Published var mapSafariBookmarksBarToPinned = true
	@Published var activateImportedSpace = true

	@Published private(set) var existingProfilesSnapshot: [ProfileRecord] = []
	@Published private(set) var isPreviewLoading = false
	@Published private(set) var previewSummary: ImportPreviewSummary?
	@Published private(set) var previewError: String?
	@Published private(set) var previewExtensions: [ImportedExtensionEntry] = []
	@Published var isExtensionsListExpanded = false
	@Published private(set) var manualSourceError: String?
	@Published private(set) var safariAccessCheckCount = 0

	@Published private(set) var progress: ImportProgress?
	@Published private(set) var isCancelling = false
	@Published private(set) var result: ImportResult?

	var onRequestDismiss: (() -> Void)?

	private var hasStarted = false
	private var discoveryToken: ImportCancellationToken?
	private var previewToken: ImportCancellationToken?
	private var importToken: ImportCancellationToken?
	private var previewGeneration: UInt64 = 0
	private var activationObserver: ActivationObserverToken?
	private var isCleanedUp = false

	init(
		dependencies: ImportWizardDependencies,
		preselectedBrowserKind: ImportBrowserKind? = nil
	) {
		self.dependencies = dependencies
		self.preselectedBrowserKind = preselectedBrowserKind
		self.existingProfilesSnapshot = dependencies.existingProfiles()
	}

	// MARK: - Derived State

	var selectedBrowser: DiscoveredBrowser? {
		guard let selectedBrowserID else { return nil }
		return discoveredBrowsers.first { $0.id == selectedBrowserID }
	}

	var selectedProfiles: [DiscoveredBrowserProfile] {
		guard let browser = selectedBrowser else { return [] }
		return browser.profiles.filter { selectedProfileIDs.contains($0.id) }
	}

	var isSelectedSafariBlocked: Bool {
		guard let browser = selectedBrowser else { return false }
		return browser.kind == .safari && browser.accessStatus.isBlocked
	}

	var isSelectedBrowserBlocked: Bool {
		guard let browser = selectedBrowser else { return false }
		return browser.accessStatus.isBlocked
	}

	var canProceedFromSource: Bool {
		guard let browser = selectedBrowser,
		      browser.accessStatus.isAccessible,
		      !selectedProfiles.isEmpty else {
			return false
		}
		return true
	}

	var canStartImport: Bool {
		guard canProceedFromSource,
		      !selectedCategories.isEmpty else {
			return false
		}
		if let targetProfileID {
			return existingProfilesSnapshot.contains { $0.id == targetProfileID }
		}
		return true
	}

	var canDismissOutside: Bool {
		step != .importing
	}

	var canConfirmWithReturn: Bool {
		switch step {
		case .sourceSelection:
			return canProceedFromSource
		case .configure:
			return canStartImport
		case .importing:
			return false
		case .summary:
			return true
		}
	}

	var availableCategoriesForSelection: Set<ImportCategory> {
		let profiles = selectedProfiles
		if !profiles.isEmpty {
			return profiles.reduce(into: Set<ImportCategory>()) { $0.formUnion($1.availableCategories) }
		}
		return selectedBrowser?.availableCategories ?? []
	}

	var availableWorkspaceCategories: [ImportCategory] {
		let available = availableCategoriesForSelection
		return Self.workspaceCategoryOrder.filter { category in
			if category == .archivedTabs {
				return available.contains(.archivedTabs) || (previewSummary?.counts.archivedTabs ?? 0) > 0
			}
			return available.contains(category)
		}
	}

	var availableBrowserDataCategories: [ImportCategory] {
		let available = availableCategoriesForSelection
		return Self.browserDataCategoryOrder.filter { available.contains($0) }
	}

	var showsKeychainNotice: Bool {
		guard let browser = selectedBrowser, browser.kind.usesChromiumCrypto else { return false }
		if selectedCategories.contains(.passwords) || selectedCategories.contains(.cookies) {
			return true
		}
		if selectedCategories.contains(.autofill), previewSummary?.requiresKeychainAuthorization == true {
			return true
		}
		return false
	}

	var effectiveMode: ImportMode {
		switch repeatImportMode {
		case .mergeSkipDuplicates:
			return .mergeSkipDuplicates
		case .intoNewSpace:
			let trimmed = newSpaceName.trimmingCharacters(in: .whitespacesAndNewlines)
			return .intoNewSpace(name: trimmed.isEmpty ? nil : trimmed)
		}
	}

	var orderedProgressCategories: [ImportCategory] {
		let combined = Self.workspaceCategoryOrder + Self.browserDataCategoryOrder
		return combined.filter { selectedCategories.contains($0) }
	}

	var summaryMetrics: ImportWizardSummaryMetrics? {
		guard let result else { return nil }
		let otherSkipped = max(0, result.totalSkipped - result.duplicateItemsSkipped)
		let issueCategories = result.categoryStatuses.values.filter { status in
			switch status {
			case .failed, .keychainDenied, .blocked, .skipped:
				return true
			case .completed(_, _, let failed):
				return failed > 0
			case .pending, .inProgress, .cancelled:
				return false
			}
		}.count

		let outcome: ImportWizardSummaryOutcome
		if result.cancelled {
			outcome = .cancelled
		} else if result.totalImported == 0 && (result.totalFailed > 0 || issueCategories > 0) {
			outcome = .failed
		} else if result.totalFailed > 0 || issueCategories > 0 || !result.warnings.isEmpty {
			outcome = .partialFailure
		} else if result.totalImported == 0 && result.duplicateItemsSkipped == 0 {
			outcome = .nothingImported
		} else {
			outcome = .success
		}

		return ImportWizardSummaryMetrics(
			importedCount: result.totalImported,
			skippedDuplicatesCount: result.duplicateItemsSkipped,
			otherSkippedCount: otherSkipped,
			failedItemsCount: result.totalFailed,
			issueCategoriesCount: issueCategories,
			outcome: outcome
		)
	}

	func previewCount(for category: ImportCategory) -> Int? {
		guard let counts = previewSummary?.counts else { return nil }
		switch category {
		case .spacesAndTabs: return counts.spaces
		case .favorites: return counts.favorites
		case .pinnedTabs: return counts.pinnedTabs
		case .folders: return counts.folders
		case .todayTabs: return counts.todayTabs
		case .splitViews: return counts.splitGroups
		case .archivedTabs: return counts.archivedTabs
		case .history: return counts.history
		case .favicons: return counts.favicons
		case .extensions: return counts.extensions
		case .searchEngines: return counts.searchEngines
		case .autofill: return counts.autofillAddresses + counts.autofillCards
		case .passwords: return counts.passwords
		case .cookies: return counts.cookies
		}
	}

	func buildCurrentRequest() -> ImportRequest? {
		guard let browser = selectedBrowser, !selectedProfiles.isEmpty else { return nil }
		return ImportRequest(
			browser: browser,
			selectedProfileIDs: selectedProfileIDs,
			selectedCategories: selectedCategories,
			mode: effectiveMode,
			targetProfileID: targetProfileID,
			mapSafariBookmarksBarToPinned: mapSafariBookmarksBarToPinned,
			activateImportedSpace: activateImportedSpace
		)
	}

	// MARK: - Lifecycle

	func start() {
		guard !hasStarted else { return }
		hasStarted = true
		existingProfilesSnapshot = dependencies.existingProfiles()
		isDiscovering = true
		installAppActivationObserverIfNeeded()
		Task { @MainActor in
			await runDiscovery()
		}
	}

	func runDiscovery() async {
		discoveryToken?.cancel()
		let token = ImportCancellationToken()
		discoveryToken = token
		isDiscovering = true
		manualSourceError = nil

		let discovered = await dependencies.discoverBrowsers(token)
		guard !token.isCancelled, !isCleanedUp else { return }

		discoveredBrowsers = discovered
		isDiscovering = false

		if let preselectedBrowserKind,
		   let match = discovered.first(where: { $0.kind == preselectedBrowserKind }) {
			selectBrowser(match.id)
		} else if let current = selectedBrowserID,
		          discovered.contains(where: { $0.id == current }) {
			selectBrowser(current)
		} else if let firstAccessible = discovered.first(where: { $0.accessStatus.isAccessible && !$0.profiles.isEmpty }) {
			selectBrowser(firstAccessible.id)
		} else if let first = discovered.first {
			selectBrowser(first.id)
		}
	}

	private func installAppActivationObserverIfNeeded() {
		guard activationObserver == nil else { return }
		let raw = dependencies.observeAppActivation { [weak self] in
			Task { @MainActor in
				await self?.handleApplicationDidBecomeActive()
			}
		}
		activationObserver = ActivationObserverToken(token: raw, remove: dependencies.removeAppActivationObserver)
	}

	func cancelAndCleanup() {
		guard !isCleanedUp else { return }
		isCleanedUp = true
		discoveryToken?.cancel()
		previewToken?.cancel()
		importToken?.cancel()
		discoveryToken = nil
		previewToken = nil
		importToken = nil
		activationObserver?.invalidate()
		activationObserver = nil
	}

	// MARK: - Source Selection & Safari TCC Recovery

	func selectBrowser(_ browserID: String) {
		guard let browser = discoveredBrowsers.first(where: { $0.id == browserID }) else { return }
		selectedBrowserID = browser.id
		manualSourceError = nil
		previewSummary = nil
		previewError = nil
		previewExtensions = []
		isExtensionsListExpanded = false

		let accessibleProfiles = browser.profiles.filter { $0.accessStatus.isAccessible }
		if !accessibleProfiles.isEmpty {
			selectedProfileIDs = Set(accessibleProfiles.map(\.id))
		} else {
			selectedProfileIDs = []
		}
		resetSelectedCategoriesToDefaults(for: browser)
	}

	func toggleProfile(_ profileID: String) {
		guard let browser = selectedBrowser,
		      browser.profiles.contains(where: { $0.id == profileID }) else {
			return
		}
		if selectedProfileIDs.contains(profileID) {
			selectedProfileIDs.remove(profileID)
		} else {
			selectedProfileIDs.insert(profileID)
		}
		let available = availableCategoriesForSelection
		selectedCategories = selectedCategories.intersection(available)
		if selectedCategories.isEmpty {
			resetSelectedCategoriesToDefaults(for: browser)
		}
		if step == .configure {
			schedulePreview()
		}
	}

	private func resetSelectedCategoriesToDefaults(for browser: DiscoveredBrowser) {
		let available = availableCategoriesForSelection
		let workspaceDefaults = ImportCategory.defaultWorkspaceCategories.intersection(available)
		if !workspaceDefaults.isEmpty {
			selectedCategories = workspaceDefaults
		} else {
			selectedCategories = available.filter { !$0.requiresKeychain }
		}
		if browser.kind == .safariExport && available.contains(.history) {
			selectedCategories.insert(.history)
		}
	}

	func pickCustomSource(_ kind: ImportCustomPickerKind) {
		guard let url = dependencies.chooseCustomSourceURL(kind) else { return }
		Task { @MainActor in
			await loadCustomSource(url: url)
		}
	}

	func loadCustomSource(url: URL) async {
		manualSourceError = nil
		let discovered = await dependencies.discoverCustomSource(url)
		guard !isCleanedUp else { return }

		switch discovered.accessStatus {
		case .accessible:
			if let existingIndex = discoveredBrowsers.firstIndex(where: { $0.id == discovered.id }) {
				discoveredBrowsers[existingIndex] = discovered
			} else {
				discoveredBrowsers.append(discovered)
			}
			selectBrowser(discovered.id)
		case .notFound:
			manualSourceError = "The selected path could not be found."
		case .fullDiskAccessRequired:
			if let existingIndex = discoveredBrowsers.firstIndex(where: { $0.id == discovered.id }) {
				discoveredBrowsers[existingIndex] = discovered
			} else {
				discoveredBrowsers.append(discovered)
			}
			selectBrowser(discovered.id)
		case .permissionDenied(let message):
			manualSourceError = message
		case .unsupported(let message):
			manualSourceError = message
		}
	}

	func openSafariFullDiskAccessSettings() {
		_ = dependencies.openSystemURL(Self.safariFullDiskAccessURL)
	}

	func handleApplicationDidBecomeActive() async {
		guard !isCleanedUp, step == .sourceSelection else { return }
		let hasBlockedSafari = discoveredBrowsers.contains { $0.kind == .safari && $0.accessStatus.isBlocked }
		let hasOtherBlockedBrowser = discoveredBrowsers.contains { $0.kind != .safari && $0.accessStatus.isBlocked }
		if isSelectedSafariBlocked || hasBlockedSafari {
			await recheckSafariAccess()
		} else if hasOtherBlockedBrowser {
			await runDiscovery()
		}
	}

	func recheckSelectedBrowserAccess() async {
		if selectedBrowser?.kind == .safari {
			await recheckSafariAccess()
		} else {
			await runDiscovery()
		}
	}

	func recheckSafariAccess() async {
		safariAccessCheckCount += 1
		let status = await dependencies.recheckSafariAccess()
		guard !isCleanedUp, status.isAccessible else { return }
		guard let updatedSafari = await dependencies.rediscoverSafari(), !isCleanedUp else { return }

		let wasSelected = selectedBrowser?.kind == .safari
		if let index = discoveredBrowsers.firstIndex(where: { $0.kind == .safari }) {
			discoveredBrowsers[index] = updatedSafari
		} else {
			discoveredBrowsers.append(updatedSafari)
		}
		if wasSelected {
			selectBrowser(updatedSafari.id)
		}
	}

	// MARK: - Step Navigation & Configuration

	func proceedToConfigure() {
		guard canProceedFromSource else { return }
		existingProfilesSnapshot = dependencies.existingProfiles()
		step = .configure
		schedulePreview()
	}

	func goBackToSourceSelection() {
		guard step == .configure else { return }
		previewToken?.cancel()
		previewToken = nil
		isPreviewLoading = false
		step = .sourceSelection
	}

	func toggleCategory(_ category: ImportCategory) {
		guard availableCategoriesForSelection.contains(category) else { return }
		if selectedCategories.contains(category) {
			selectedCategories.remove(category)
		} else {
			selectedCategories.insert(category)
		}
		if step == .configure {
			schedulePreview()
		}
	}

	func setTargetProfileID(_ profileID: UUID?) {
		guard targetProfileID != profileID else { return }
		targetProfileID = profileID
		if step == .configure {
			schedulePreview()
		}
	}

	func setRepeatImportMode(_ mode: ImportMode) {
		guard repeatImportMode != mode else { return }
		repeatImportMode = mode
		if step == .configure {
			schedulePreview()
		}
	}

	func setNewSpaceName(_ name: String) {
		guard newSpaceName != name else { return }
		newSpaceName = name
		if case .intoNewSpace = repeatImportMode {
			repeatImportMode = .intoNewSpace(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name.trimmingCharacters(in: .whitespacesAndNewlines))
			if step == .configure {
				schedulePreview()
			}
		}
	}

	func schedulePreview() {
		previewToken?.cancel()
		previewGeneration &+= 1
		let expectedGeneration = previewGeneration

		guard let request = buildCurrentRequest(), !selectedCategories.isEmpty else {
			previewSummary = nil
			previewError = nil
			previewExtensions = []
			isPreviewLoading = false
			return
		}

		let token = ImportCancellationToken()
		previewToken = token
		isPreviewLoading = true
		previewError = nil

		let profiles = dependencies.existingProfiles()
		let spaces = dependencies.existingSpaces()
		let items = dependencies.existingItems()
		let provenance = dependencies.loadExistingProvenance(request.browser.kind.rawValue)
		let selectedProfilesSnapshot = request.selectedProfiles
		let wantsExtensionsPreview = request.selectedCategories.contains(.extensions)
			|| selectedProfilesSnapshot.contains(where: { $0.availableCategories.contains(.extensions) })

		Task { @MainActor [weak self] in
			guard let self else { return }
			async let previewResult = self.dependencies.preview(request, profiles, spaces, items, provenance, token)
			async let extensionsList: [ImportedExtensionEntry] = wantsExtensionsPreview
				? self.dependencies.loadExtensionsPreview(selectedProfilesSnapshot)
				: []

			do {
				let summary = try await previewResult
				let extensions = await extensionsList
				guard !token.isCancelled, !self.isCleanedUp, self.previewGeneration == expectedGeneration else {
					return
				}
				self.previewSummary = summary
				self.previewExtensions = extensions
				self.isPreviewLoading = false
			} catch is CancellationError {
				return
			} catch {
				guard !token.isCancelled, !self.isCleanedUp, self.previewGeneration == expectedGeneration else {
					return
				}
				self.previewError = error.localizedDescription
				self.isPreviewLoading = false
			}
		}
	}

	// MARK: - Import Execution & Cancellation

	func startImport() {
		guard canStartImport, let request = buildCurrentRequest() else { return }
		previewToken?.cancel()
		previewToken = nil
		isPreviewLoading = false

		let token = ImportCancellationToken()
		importToken = token
		isCancelling = false
		result = nil
		progress = ImportProgress(
			phase: .readingSource,
			currentCategory: nil,
			currentProfileName: nil,
			overallFraction: 0.0,
			categoryStatuses: Dictionary(uniqueKeysWithValues: request.selectedCategories.map { ($0, .pending) }),
			message: "Preparing \(request.browser.displayName) import…"
		)
		step = .importing

		Task { @MainActor [weak self] in
			guard let self else { return }
			let importResult = await self.dependencies.execute(request, token) { [weak self] update in
				Task { @MainActor in
					guard let self, self.importToken === token, self.step == .importing else { return }
					self.progress = update
				}
			}
			guard self.importToken === token else { return }
			self.importToken = nil
			self.isCancelling = false
			self.result = importResult
			self.step = .summary
		}
	}

	func cancelImport() {
		guard step == .importing, !isCancelling else { return }
		isCancelling = true
		importToken?.cancel()
		if let current = progress {
			progress = ImportProgress(
				phase: current.phase,
				currentCategory: current.currentCategory,
				currentProfileName: current.currentProfileName,
				overallFraction: current.overallFraction,
				categoryStatuses: current.categoryStatuses,
				message: "Cancelling import…"
			)
		}
	}

	// MARK: - Modal Keyboard & Dismissal Actions

	func handlePrimaryAction() {
		switch step {
		case .sourceSelection:
			proceedToConfigure()
		case .configure:
			startImport()
		case .importing:
			break
		case .summary:
			finishAndDismiss()
		}
	}

	func handleBackdropCancel() {
		guard canDismissOutside else { return }
		cancelAndCleanup()
		onRequestDismiss?()
	}

	func handleEscape() {
		guard canDismissOutside else { return }
		cancelAndCleanup()
		onRequestDismiss?()
	}

	func finishAndDismiss() {
		cancelAndCleanup()
		onRequestDismiss?()
	}
}
