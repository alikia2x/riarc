import AppKit
import Combine
import SwiftUI

protocol SettingsActionDelegate: AnyObject {
	func settingsCurrentProfiles() -> [ProfileRecord]
	func settingsCurrentSpaces() -> [SpaceRecord]
	func settingsAutoArchiveSchedule() -> AutoArchiveSchedule
	func settingsTabSleepSchedule() -> TabSleepSchedule
	func settingsSetAutoArchiveSchedule(_ schedule: AutoArchiveSchedule)
	func settingsSetTabSleepSchedule(_ schedule: TabSleepSchedule)
	func settingsCreateProfile(name: String) -> ProfileRecord?
	func settingsRenameProfile(_ profileID: UUID, name: String)
	func settingsDeleteProfile(_ profileID: UUID)
	func settingsOpenInternalURL(_ urlString: String, inProfileID profileID: UUID?)
	func settingsShortcutsDidChange(_ preferences: BrowserPreferences)
	func settingsOpenImportWizard()
	func settingsVersionInfo() -> AppVersionInfo?
}

extension SettingsActionDelegate {
	func settingsCurrentProfiles() -> [ProfileRecord] { [] }
	func settingsCurrentSpaces() -> [SpaceRecord] { [] }
	func settingsAutoArchiveSchedule() -> AutoArchiveSchedule { .twelveHours }
	func settingsTabSleepSchedule() -> TabSleepSchedule { .thirtyMinutes }
	func settingsSetAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {}
	func settingsSetTabSleepSchedule(_ schedule: TabSleepSchedule) {}
	func settingsCreateProfile(name: String) -> ProfileRecord? { nil }
	func settingsRenameProfile(_ profileID: UUID, name: String) {}
	func settingsDeleteProfile(_ profileID: UUID) {}
	func settingsOpenInternalURL(_ urlString: String, inProfileID profileID: UUID?) {}
	func settingsShortcutsDidChange(_ preferences: BrowserPreferences) {}
	func settingsOpenImportWizard() {}
	func settingsVersionInfo() -> AppVersionInfo? { nil }
}

final class SettingsViewModel: ObservableObject {
	let preferences: BrowserPreferences
	let updater: AppUpdaterController
	weak var actionDelegate: SettingsActionDelegate?
	var onSelectTab: ((SettingsTab) -> Void)?
	var onRequestCreateProfileModal: (() -> Void)?
	var onRequestDeleteProfileModal: ((ProfileRecord, @escaping () -> Void) -> Void)?
	var downloadDirectoryPicker: (() -> String?)? = {
		guard NSApp?.activationPolicy() != .prohibited else { return nil }
		let panel = NSOpenPanel()
		panel.title = "Choose Download Location"
		panel.prompt = "Select"
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.canCreateDirectories = true
		panel.allowsMultipleSelection = false
		return panel.runModal() == .OK ? panel.url?.path : nil
	}

	func chooseDownloadDirectory(forProfileID profileID: UUID? = nil) {
		if let path = downloadDirectoryPicker?(), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			if let profileID {
				preferences.setDownloadDirectoryPath(path, forProfileID: profileID)
			} else {
				preferences.downloadDirectoryPath = path
			}
		}
	}

	func resetDownloadDirectory(forProfileID profileID: UUID? = nil) {
		if let profileID {
			preferences.setDownloadDirectoryPath("", forProfileID: profileID)
		} else {
			preferences.downloadDirectoryPath = ""
		}
	}

	@Published var selectedTab: SettingsTab = .general
	@Published var profiles: [ProfileRecord] = []
	@Published var spaces: [SpaceRecord] = []
	@Published var selectedProfileID: UUID?
	@Published var autoArchiveSchedule: AutoArchiveSchedule = .twelveHours
	@Published var tabSleepSchedule: TabSleepSchedule = .thirtyMinutes
	@Published var shortcutSearchQuery: String = ""
	@Published var selectedShortcutID: String?
	@Published var recordingShortcutID: String?
	@Published var shortcutConflictMessage: String?
	@Published private(set) var lastOpenedInternalURL: String?

	private var cancellables: Set<AnyCancellable> = []

	init(
		preferences: BrowserPreferences = .shared,
		updater: AppUpdaterController? = nil
	) {
		self.preferences = preferences
		if let updater {
			self.updater = updater
		} else if preferences === BrowserPreferences.shared {
			self.updater = .shared
		} else {
			self.updater = AppUpdaterController(preferences: preferences)
		}
		preferences.objectWillChange
			.sink { [weak self] _ in
				self?.objectWillChange.send()
			}
			.store(in: &cancellables)
		self.updater.objectWillChange
			.sink { [weak self] _ in
				self?.objectWillChange.send()
			}
			.store(in: &cancellables)
	}

	func checkForUpdates() {
		updater.checkForUpdates(userInitiated: true)
	}

	func downloadAvailableUpdate() {
		updater.downloadAvailableUpdate()
	}

	func cancelUpdateDownload() {
		updater.cancelDownload()
	}

	@discardableResult
	func installAndRelaunchUpdate() -> Bool {
		updater.installAndRelaunch()
	}

	var selectedProfile: ProfileRecord? {
		if let selectedProfileID, let match = profiles.first(where: { $0.id == selectedProfileID }) {
			return match
		}
		return profiles.first
	}

	var filteredShortcuts: [ShortcutCommandDescriptor] {
		preferences.filteredShortcuts(query: shortcutSearchQuery, spaces: spaces)
	}

	var selectedShortcutDescriptor: ShortcutCommandDescriptor? {
		guard let selectedShortcutID else { return nil }
		return preferences.shortcutDescriptors(spaces: spaces).first { $0.id == selectedShortcutID }
	}

	func reloadFromDelegate() {
		guard let delegate = actionDelegate else {
			if profiles.isEmpty {
				let fallback = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
				profiles = [fallback]
				selectedProfileID = fallback.id
			}
			return
		}
		profiles = delegate.settingsCurrentProfiles().sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		spaces = delegate.settingsCurrentSpaces().sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		autoArchiveSchedule = delegate.settingsAutoArchiveSchedule()
		tabSleepSchedule = delegate.settingsTabSleepSchedule()
		if let versionInfo = delegate.settingsVersionInfo() {
			updater.configure(versionInfo: versionInfo)
		}
		if let selectedProfileID, profiles.contains(where: { $0.id == selectedProfileID }) {
			// Keep current selection.
		} else {
			selectedProfileID = profiles.first?.id
		}
	}

	func selectTab(_ tab: SettingsTab) {
		recordingShortcutID = nil
		shortcutConflictMessage = nil
		selectedTab = tab
		onSelectTab?(tab)
	}

	func spaceCount(for profileID: UUID) -> Int {
		spaces.filter { $0.profileID == profileID }.count
	}

	func space(for spaceID: UUID) -> SpaceRecord? {
		spaces.first(where: { $0.id == spaceID })
	}

	func profileName(for profileID: UUID) -> String? {
		profiles.first(where: { $0.id == profileID })?.name
	}

	var defaultAirTrafficControlDestination: AirTrafficControlDestination {
		if let firstSpace = spaces.first {
			return .space(firstSpace.id)
		}
		return .littleArc(profileID: nil)
	}

	func displayTitle(for destination: AirTrafficControlDestination) -> String {
		switch destination {
		case .space(let spaceID):
			guard let target = space(for: spaceID) else {
				return "Deleted Space"
			}
			if profiles.count > 1,
			   let profile = profileName(for: target.profileID),
			   profile.caseInsensitiveCompare(target.name) != .orderedSame {
				return "\(target.name) (\(profile))"
			}
			return target.name
		case .littleArc(let profileID):
			if let profileID, profiles.count > 1, let profile = profileName(for: profileID) {
				return "Little Arc (\(profile))"
			}
			return "Little Arc"
		}
	}

	@discardableResult
	func addAirTrafficControlRule(
		pattern: String,
		destination: AirTrafficControlDestination
	) -> AirTrafficControlRule? {
		let normalized = AirTrafficControlMatcher.normalizedPattern(pattern)
		guard AirTrafficControlMatcher.isValidPattern(normalized) else { return nil }
		let rule = AirTrafficControlRule(
			pattern: normalized,
			destination: destination,
			isEnabled: true
		)
		preferences.addAirTrafficControlRule(rule)
		return rule
	}

	@discardableResult
	func updateAirTrafficControlRule(
		id: UUID,
		pattern: String,
		destination: AirTrafficControlDestination,
		isEnabled: Bool
	) -> Bool {
		let normalized = AirTrafficControlMatcher.normalizedPattern(pattern)
		guard AirTrafficControlMatcher.isValidPattern(normalized) else { return false }
		let updated = AirTrafficControlRule(
			id: id,
			pattern: normalized,
			destination: destination,
			isEnabled: isEnabled
		)
		preferences.updateAirTrafficControlRule(updated)
		return true
	}

	func removeAirTrafficControlRule(id: UUID) {
		preferences.removeAirTrafficControlRule(id: id)
	}

	func setAirTrafficControlRuleEnabled(_ enabled: Bool, id: UUID) {
		preferences.setAirTrafficControlRuleEnabled(enabled, id: id)
	}

	func moveAirTrafficControlRule(id: UUID, offset: Int) {
		preferences.moveAirTrafficControlRule(id: id, offset: offset)
	}

	func setAutoArchiveSchedule(_ schedule: AutoArchiveSchedule) {
		autoArchiveSchedule = schedule
		actionDelegate?.settingsSetAutoArchiveSchedule(schedule)
	}

	func setTabSleepSchedule(_ schedule: TabSleepSchedule) {
		tabSleepSchedule = schedule
		actionDelegate?.settingsSetTabSleepSchedule(schedule)
	}

	func createProfile(name: String) {
		let trimmed = CreateProfileModalView.normalizedName(name)
		guard !trimmed.isEmpty else { return }
		if let delegate = actionDelegate, let created = delegate.settingsCreateProfile(name: trimmed) {
			reloadFromDelegate()
			selectedProfileID = created.id
			return
		}
		let slug = trimmed.lowercased().replacingOccurrences(of: " ", with: "-")
		let record = ProfileRecord(
			engineKey: "\(slug)-\(UUID().uuidString.prefix(6))",
			name: trimmed,
			sortOrder: profiles.count
		)
		profiles.append(record)
		selectedProfileID = record.id
	}

	func renameProfile(_ profileID: UUID, name: String) {
		let trimmed = CreateProfileModalView.normalizedName(name)
		guard !trimmed.isEmpty else { return }
		actionDelegate?.settingsRenameProfile(profileID, name: trimmed)
		if let index = profiles.firstIndex(where: { $0.id == profileID }) {
			profiles[index].name = trimmed
		}
		if actionDelegate != nil {
			reloadFromDelegate()
		}
	}

	func canOpenInternalURL(for profileID: UUID) -> Bool {
		spaceCount(for: profileID) > 0
	}

	func isDefaultProfile(_ profileID: UUID) -> Bool {
		guard let profile = profiles.first(where: { $0.id == profileID }) else { return false }
		if profile.engineKey == "default" {
			return true
		}
		return profiles.first?.id == profileID
	}

	func canDeleteProfile(_ profileID: UUID) -> Bool {
		guard profiles.count > 1, !isDefaultProfile(profileID) else { return false }
		return spaceCount(for: profileID) == 0
	}

	func deleteProfileDisabledReason(_ profileID: UUID) -> String? {
		if isDefaultProfile(profileID) {
			return "The Default Profile cannot be deleted."
		}
		if spaceCount(for: profileID) > 0 {
			return "Only Profiles not assigned to any Spaces can be deleted."
		}
		if profiles.count <= 1 {
			return "At least one Profile must remain."
		}
		return nil
	}

	func requestDeleteSelectedProfile() {
		guard let target = selectedProfile, canDeleteProfile(target.id) else { return }
		if let onRequestDeleteProfileModal {
			onRequestDeleteProfileModal(target) { [weak self] in
				self?.deleteProfile(target.id)
			}
		} else {
			deleteProfile(target.id)
		}
	}

	func deleteSelectedProfile() {
		guard let target = selectedProfile, canDeleteProfile(target.id) else { return }
		deleteProfile(target.id)
	}

	private func deleteProfile(_ profileID: UUID) {
		guard canDeleteProfile(profileID) else { return }
		actionDelegate?.settingsDeleteProfile(profileID)
		profiles.removeAll { $0.id == profileID }
		if actionDelegate != nil {
			reloadFromDelegate()
		}
		selectedProfileID = profiles.first?.id
	}

	func openInternalURL(_ destination: ChromiumSettingsDestination, profileID: UUID? = nil) {
		let targetProfileID = profileID ?? selectedProfile?.id
		if let targetProfileID, !spaces.isEmpty, !canOpenInternalURL(for: targetProfileID) {
			return
		}
		lastOpenedInternalURL = destination.urlString
		actionDelegate?.settingsOpenInternalURL(destination.urlString, inProfileID: targetProfileID)
	}

	func openActiveProfileInternalURL(_ destination: ChromiumSettingsDestination) {
		lastOpenedInternalURL = destination.urlString
		actionDelegate?.settingsOpenInternalURL(destination.urlString, inProfileID: nil)
	}

	func openSearchSettings() {
		selectTab(.general)
	}

	func requestOpenImportWizard() {
		actionDelegate?.settingsOpenImportWizard()
	}

	func beginRecordingShortcut(for commandID: String) {
		guard let descriptor = preferences.shortcutDescriptors(spaces: spaces).first(where: { $0.id == commandID }),
		      descriptor.isCustomizable else {
			return
		}
		selectedShortcutID = commandID
		recordingShortcutID = commandID
		shortcutConflictMessage = nil
	}

	func cancelRecordingShortcut() {
		recordingShortcutID = nil
		shortcutConflictMessage = nil
	}

	func commitRecordedShortcut(_ binding: ShortcutBinding, for commandID: String) {
		if let conflict = preferences.conflictingDescriptor(for: binding, excluding: commandID, spaces: spaces) {
			shortcutConflictMessage = "Already assigned to \"\(conflict.title)\"."
			return
		}
		shortcutConflictMessage = nil
		preferences.setCustomShortcut(binding, for: commandID)
		recordingShortcutID = nil
		actionDelegate?.settingsShortcutsDidChange(preferences)
	}

	func clearShortcut(for commandID: String) {
		shortcutConflictMessage = nil
		preferences.setCustomShortcut(.unassigned, for: commandID)
		recordingShortcutID = nil
		actionDelegate?.settingsShortcutsDidChange(preferences)
	}

	func resetShortcut(for commandID: String) {
		shortcutConflictMessage = nil
		preferences.resetShortcut(for: commandID)
		recordingShortcutID = nil
		actionDelegate?.settingsShortcutsDidChange(preferences)
	}

	func resetAllShortcuts() {
		shortcutConflictMessage = nil
		preferences.resetAllShortcuts()
		recordingShortcutID = nil
		actionDelegate?.settingsShortcutsDidChange(preferences)
	}

	func setShortcutConflictPriority(_ priority: ShortcutConflictPriority, for commandID: String) {
		preferences.setConflictPriority(priority, for: commandID)
		actionDelegate?.settingsShortcutsDidChange(preferences)
	}

	var isDefaultBrowser: Bool {
		guard let bundleURL = Bundle.main.bundleURL.standardizedFileURL as URL?,
		      let httpURL = URL(string: "https://example.com"),
		      let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: httpURL)?.standardizedFileURL else {
			return false
		}
		return handlerURL == bundleURL
	}

	func requestSetAsDefaultBrowser() {
		guard let bundleID = Bundle.main.bundleIdentifier as CFString? else { return }
		LSSetDefaultHandlerForURLScheme("http" as CFString, bundleID)
		LSSetDefaultHandlerForURLScheme("https" as CFString, bundleID)
		objectWillChange.send()
	}
}

private final class SettingsWindow: NSWindow {
	override func sendEvent(_ event: NSEvent) {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			WindowEditableTextFocusCoordinator.resignEditableTextFocusIfNeeded(for: event, in: self)
		default:
			break
		}
		super.sendEvent(event)
	}
}

final class SettingsWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
	static let shared = SettingsWindowController()
	static let fixedContentSize = NSSize(width: 720, height: 760)
	private static let toolbarIdentifier = NSToolbar.Identifier("org.riarc.settings.toolbar")

	static func shared(for preferences: BrowserPreferences) -> SettingsWindowController {
		if shared.preferences !== preferences {
			shared.rebindPreferences(preferences)
		}
		return shared
	}

	private(set) var preferences: BrowserPreferences
	private(set) var viewModel: SettingsViewModel
	private let hostingView: NSHostingView<SettingsRootView>
	private let toolbar: NSToolbar
	private var hasCenteredWindow = false

	weak var actionDelegate: SettingsActionDelegate? {
		didSet {
			viewModel.actionDelegate = actionDelegate
		}
	}

	private func rebindPreferences(_ newPreferences: BrowserPreferences) {
		preferences = newPreferences
		let nextViewModel = SettingsViewModel(preferences: newPreferences)
		nextViewModel.actionDelegate = actionDelegate
		nextViewModel.onSelectTab = { [weak self] tab in
			self?.applySelectedTab(tab, animated: true)
		}
		nextViewModel.onRequestCreateProfileModal = { [weak self] in
			self?.presentCreateProfileModal()
		}
		nextViewModel.onRequestDeleteProfileModal = { [weak self] profile, confirmDelete in
			self?.presentDeleteProfileModal(profile: profile, onConfirm: confirmDelete)
		}
		viewModel = nextViewModel
		hostingView.rootView = SettingsRootView(viewModel: nextViewModel)
	}

	init(
		preferences: BrowserPreferences = .shared,
		updater: AppUpdaterController? = nil
	) {
		self.preferences = preferences
		self.viewModel = SettingsViewModel(preferences: preferences, updater: updater)
		self.hostingView = NSHostingView(rootView: SettingsRootView(viewModel: viewModel))
		self.toolbar = NSToolbar(identifier: Self.toolbarIdentifier)

		let initialSize = Self.fixedContentSize
		let contentContainer = NSView(frame: NSRect(origin: .zero, size: initialSize))
		if #available(macOS 13.0, *) {
			hostingView.sizingOptions = []
		}
		hostingView.translatesAutoresizingMaskIntoConstraints = false
		contentContainer.addSubview(hostingView)
		NSLayoutConstraint.activate([
			hostingView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
			hostingView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
			hostingView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
			hostingView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
		])

		let window = SettingsWindow(
			contentRect: NSRect(origin: .zero, size: initialSize),
			styleMask: [.titled, .closable, .miniaturizable],
			backing: .buffered,
			defer: false
		)
		window.title = SettingsTab.general.title
		window.isReleasedWhenClosed = false
		window.toolbarStyle = .preference
		window.collectionBehavior = [.fullScreenNone]
		window.standardWindowButton(.zoomButton)?.isEnabled = false
		window.contentView = contentContainer
		WindowFrameAutosave.apply(to: window, name: WindowFrameAutosave.settingsWindowName)

		super.init(window: window)

		window.delegate = self
		toolbar.delegate = self
		toolbar.displayMode = .iconAndLabel
		toolbar.allowsUserCustomization = false
		toolbar.autosavesConfiguration = false
		toolbar.selectedItemIdentifier = SettingsTab.general.toolbarItemIdentifier
		window.toolbar = toolbar
		enforceFixedWindowSize(window)

		viewModel.onSelectTab = { [weak self] tab in
			self?.applySelectedTab(tab, animated: true)
		}
		viewModel.onRequestCreateProfileModal = { [weak self] in
			self?.presentCreateProfileModal()
		}
		viewModel.onRequestDeleteProfileModal = { [weak self] profile, confirmDelete in
			self?.presentDeleteProfileModal(profile: profile, onConfirm: confirmDelete)
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func show(tab: SettingsTab? = nil) {
		viewModel.reloadFromDelegate()
		if let tab {
			viewModel.selectedTab = tab
			applySelectedTab(tab, animated: false)
		} else {
			applySelectedTab(viewModel.selectedTab, animated: false)
		}
		if let window, !hasCenteredWindow {
			window.center()
			hasCenteredWindow = true
		}
		if NSApp.activationPolicy() != .prohibited {
			showWindow(nil)
			window?.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
		}
	}

	func detachAndClose() {
		viewModel.cancelRecordingShortcut()
		if let window {
			CreateProfileModalPresenter.dismiss(in: window)
		}
		actionDelegate = nil
		close()
	}

	func selectTab(_ tab: SettingsTab, animated: Bool = false) {
		viewModel.selectedTab = tab
		applySelectedTab(tab, animated: animated)
	}

	func presentCreateProfileModal() {
		guard let window else { return }
		let existingNames = viewModel.profiles.map(\.name)
		CreateProfileModalPresenter.present(
			in: window,
			existingProfileNames: existingNames,
			onCreate: { [weak self] name in
				self?.viewModel.createProfile(name: name)
			}
		)
	}

	func presentDeleteProfileModal(profile: ProfileRecord, onConfirm: @escaping () -> Void) {
		guard let window else { return }
		ArcModalPresenter.present(
			in: window,
			id: .deleteProfile(profile.id),
			accessibilityIdentifier: "deleteProfileModalOverlay",
			focusOverlayImmediately: true,
			onConfirm: onConfirm
		) { dismissOverlay in
			DeleteProfileModalView(
				profileName: profile.name,
				onDelete: {
					dismissOverlay()
					onConfirm()
				},
				onCancel: {
					dismissOverlay()
				}
			)
		}
	}

	private func enforceFixedWindowSize(_ window: NSWindow) {
		let contentSize = Self.fixedContentSize
		let frameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
		if window.frame.size != frameSize {
			let currentFrame = window.frame
			let fixedOrigin = NSPoint(
				x: currentFrame.origin.x,
				y: currentFrame.maxY - frameSize.height
			)
			window.setFrame(NSRect(origin: fixedOrigin, size: frameSize), display: true, animate: false)
		}
		window.contentMinSize = contentSize
		window.contentMaxSize = contentSize
	}

	private func applySelectedTab(_ tab: SettingsTab, animated: Bool) {
		toolbar.selectedItemIdentifier = tab.toolbarItemIdentifier
		guard let window else { return }
		window.title = tab.title
		enforceFixedWindowSize(window)
	}

	@objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
		guard let tab = SettingsTab.allCases.first(where: { $0.toolbarItemIdentifier == sender.itemIdentifier }) else {
			return
		}
		viewModel.selectTab(tab)
	}

	// MARK: - NSToolbarDelegate

	func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		SettingsTab.allCases.map(\.toolbarItemIdentifier)
	}

	func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		SettingsTab.allCases.map(\.toolbarItemIdentifier)
	}

	func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		SettingsTab.allCases.map(\.toolbarItemIdentifier)
	}

	func toolbar(
		_ toolbar: NSToolbar,
		itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
		willBeInsertedIntoToolbar flag: Bool
	) -> NSToolbarItem? {
		guard let tab = SettingsTab.allCases.first(where: { $0.toolbarItemIdentifier == itemIdentifier }) else {
			return nil
		}
		let item = NSToolbarItem(itemIdentifier: itemIdentifier)
		item.label = tab.title
		item.paletteLabel = tab.title
		item.toolTip = tab.title
		item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
		item.target = self
		item.action = #selector(toolbarItemClicked(_:))
		return item
	}

	// MARK: - NSWindowDelegate

	func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
		sender.frameRect(forContentRect: NSRect(origin: .zero, size: Self.fixedContentSize)).size
	}

	func windowWillClose(_ notification: Notification) {
		viewModel.cancelRecordingShortcut()
		if let window {
			CreateProfileModalPresenter.dismiss(in: window)
		}
	}
}
