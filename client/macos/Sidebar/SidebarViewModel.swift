import AppKit
import Combine
import UniformTypeIdentifiers

protocol SidebarActionDelegate: AnyObject {
	func sidebarPerform(_ command: BrowserCommand)
	func sidebarSelectItem(_ itemID: UUID)
	func sidebarCloseItem(_ itemID: UUID)
	func sidebarSleepItem(_ itemID: UUID)
	func sidebarReloadItem(_ itemID: UUID)
	func sidebarToggleMute(_ itemID: UUID)
	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?)
	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID)
	func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID)
	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?)
	func sidebarResetToAnchor(_ itemID: UUID)
	func sidebarReplaceAnchorURL(_ itemID: UUID)
	func sidebarRenameItem(_ itemID: UUID, customTitle: String?)
	func sidebarToggleFolderCollapsed(_ folderID: UUID)
	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID)
	func sidebarCreateFolder(title: String, parentFolderID: UUID?)
	func sidebarCreateFolder(title: String, spaceID: UUID?, parentFolderID: UUID?)
	func sidebarDeleteFolder(_ folderID: UUID)
	func sidebarUpdateFolderAppearance(_ folderID: UUID, title: String?, iconName: String?, colorTintHex: String?)
	func sidebarPinItem(_ itemID: UUID, parentFolderID: UUID?, index: Int?)
	func sidebarUnpinItem(_ itemID: UUID, index: Int?)
	func sidebarPromoteToFavorite(_ itemID: UUID, index: Int?)
	func sidebarDemoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?)
	func sidebarSelectSpace(_ spaceID: UUID)
	func sidebarCreateSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?)
	func sidebarRenameSpace(_ spaceID: UUID, name: String)
	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?)
	func sidebarPreviewTheme(_ theme: SpaceTheme?)
	func sidebarCreatingSpaceChanged(_ isCreating: Bool)
	func sidebarReassignSpaceProfile(_ spaceID: UUID, to profileID: UUID)
	func sidebarCreateProfileAndAssignSpace(_ spaceID: UUID, profileName: String)
	func sidebarRequestCreateProfile(assigningToSpaceID spaceID: UUID)
	func sidebarDeleteSpace(_ spaceID: UUID)
	func sidebarReorderSpaces(_ orderedSpaceIDs: [UUID])
	func sidebarClearTodayTabs()
	func sidebarClearTodayTabs(inSpace spaceID: UUID?)
	func sidebarTidyTodayTabs()
	func sidebarRestoreArchivedTab(_ archiveID: UUID)
	func sidebarDeleteArchive(_ archiveID: UUID)
	func sidebarClearArchives()
	func sidebarRequestClearHistory()
	func sidebarCancelDownload(_ id: UUID)
	func sidebarPauseDownload(_ id: UUID)
	func sidebarResumeDownload(_ id: UUID)
	func sidebarRevealDownload(_ id: UUID)
	func sidebarOpenDownload(_ id: UUID)
	func sidebarRemoveDownload(_ id: UUID)
	func sidebarClearCompletedDownloads()
	func sidebarDismissStackDownload(_ id: UUID)
	func sidebarCopyCleanURL()
	func sidebarRefreshSiteControls()
	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32)
	func sidebarResetSitePermission(origin: String, permissionType: Int32)
	func sidebarClearSiteData(origin: String)
	func sidebarClearSiteCache(origin: String)
	func sidebarClearSiteCookies(origin: String)
	func sidebarOpenSiteSettings(origin: String)
	func sidebarOpenHistoryURL(_ url: String)
	func sidebarDeleteHistoryURL(_ url: String)
	func sidebarClearHistory()
	func sidebarZoomIn()
	func sidebarZoomOut()
	func sidebarResetZoom()
	func sidebarFind()
	func sidebarPrint()
	func sidebarToggleDevTools()
	func sidebarToggleDeveloperMode()
	func sidebarPerformDevToolsAction(_ action: SDKDevToolsAction)
	func sidebarCapturePage(_ mode: SDKCaptureMode, clipRect: CGRect?)
	func sidebarStartCapturePortion()
	func sidebarShowCertificatePanel()
	func sidebarNavigationStack() -> SDKNavigationStack
	func sidebarGoToNavigationIndex(_ index: Int)
	func sidebarEmptyCacheAndHardReload()
	func sidebarCachedFavicon(forURL url: String) -> NSImage?
	func sidebarRequestFavicon(forURL url: String, completion: @escaping (NSImage?) -> Void)
	func sidebarOpenInlineURLBar()
	func sidebarRemovePinnedItem(_ itemID: UUID)
	func sidebarRemoveFavoriteItem(_ itemID: UUID)
	func sidebarCopyItemLink(_ itemID: UUID)
	func sidebarCopyItemLinkAsMarkdown(_ itemID: UUID)
	func sidebarCopyFolderLinks(_ folderID: UUID)
	func sidebarCopyFolderLinksAsMarkdown(_ folderID: UUID)
	func sidebarNewTabInFolder(_ folderID: UUID)
	func sidebarRefreshLibraryData()
	func sidebarUpdateItemIcon(_ itemID: UUID, iconName: String?)
	func sidebarSetAnchorURL(_ itemID: UUID, anchorURL: String)
	func sidebarRequestEditPinnedURL(_ itemID: UUID)
	func sidebarDuplicateItem(_ itemID: UUID)
	func sidebarOpenInSplitView(_ itemID: UUID)
	func sidebarOpenInPeek(_ itemID: UUID)
	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?)
	func sidebarMoveFavorite(_ itemID: UUID, toProfile profileID: UUID)
	func sidebarTurnFolderIntoSpace(_ folderID: UUID)
	func sidebarExportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID)
	func sidebarCreateFolderReturningID(title: String, spaceID: UUID?, parentFolderID: UUID?) -> UUID?
	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID)
	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?)
	func sidebarRemoveFromSplit(_ itemID: UUID)
	func sidebarUnsplitGroup(_ groupID: UUID)
	func sidebarToggleSplitOrientation(_ groupID: UUID)
	func sidebarArchiveTabsBelow(_ itemID: UUID)
	func sidebarArchiveTabsAbove(_ itemID: UUID)
	func sidebarArchiveOtherTabs(_ itemID: UUID)
	func sidebarToggleSpaceHeaderHidden(_ spaceID: UUID)
	func sidebarRestoreWebFocus()
}

extension SidebarActionDelegate {
	func sidebarSelectItem(_ itemID: UUID) {}
	func sidebarCloseItem(_ itemID: UUID) {}
	func sidebarSleepItem(_ itemID: UUID) {}
	func sidebarReloadItem(_ itemID: UUID) {}
	func sidebarToggleMute(_ itemID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {}
	func sidebarMoveItem(_ itemID: UUID, after siblingID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, intoFolder folderID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {}
	func sidebarResetToAnchor(_ itemID: UUID) {}
	func sidebarReplaceAnchorURL(_ itemID: UUID) {}
	func sidebarRenameItem(_ itemID: UUID, customTitle: String?) {}
	func sidebarToggleFolderCollapsed(_ folderID: UUID) {}
	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) {}
	func sidebarCreateFolder(title: String, parentFolderID: UUID?) {}
	func sidebarCreateFolder(title: String, spaceID: UUID?, parentFolderID: UUID?) {
		sidebarCreateFolder(title: title, parentFolderID: parentFolderID)
	}
	func sidebarDeleteFolder(_ folderID: UUID) {}
	func sidebarUpdateFolderAppearance(_ folderID: UUID, title: String?, iconName: String?, colorTintHex: String?) {}
	func sidebarPinItem(_ itemID: UUID, parentFolderID: UUID?, index: Int?) {}
	func sidebarUnpinItem(_ itemID: UUID, index: Int?) {}
	func sidebarPromoteToFavorite(_ itemID: UUID, index: Int?) {}
	func sidebarDemoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID?, index: Int?) {}
	func sidebarSelectSpace(_ spaceID: UUID) {}
	func sidebarCreateSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?) {}
	func sidebarRenameSpace(_ spaceID: UUID, name: String) {}
	func sidebarUpdateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String?) {}
	func sidebarPreviewTheme(_ theme: SpaceTheme?) {}
	func sidebarCreatingSpaceChanged(_ isCreating: Bool) {}
	func sidebarReassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) {}
	func sidebarCreateProfileAndAssignSpace(_ spaceID: UUID, profileName: String) {}
	func sidebarRequestCreateProfile(assigningToSpaceID spaceID: UUID) {}
	func sidebarDeleteSpace(_ spaceID: UUID) {}
	func sidebarReorderSpaces(_ orderedSpaceIDs: [UUID]) {}
	func sidebarClearTodayTabs() {}
	func sidebarClearTodayTabs(inSpace spaceID: UUID?) {
		sidebarClearTodayTabs()
	}
	func sidebarTidyTodayTabs() {}
	func sidebarRestoreArchivedTab(_ archiveID: UUID) {}
	func sidebarDeleteArchive(_ archiveID: UUID) {}
	func sidebarClearArchives() {}
	func sidebarRequestClearHistory() {
		sidebarClearHistory()
	}
	func sidebarCancelDownload(_ id: UUID) {}
	func sidebarPauseDownload(_ id: UUID) {}
	func sidebarResumeDownload(_ id: UUID) {}
	func sidebarRevealDownload(_ id: UUID) {}
	func sidebarOpenDownload(_ id: UUID) {}
	func sidebarRemoveDownload(_ id: UUID) {}
	func sidebarClearCompletedDownloads() {}
	func sidebarDismissStackDownload(_ id: UUID) {}
	func sidebarCopyCleanURL() {}
	func sidebarRefreshSiteControls() {}
	func sidebarSetSitePermission(origin: String, permissionType: Int32, decision: Int32) {}
	func sidebarResetSitePermission(origin: String, permissionType: Int32) {}
	func sidebarClearSiteData(origin: String) {}
	func sidebarClearSiteCache(origin: String) {}
	func sidebarClearSiteCookies(origin: String) {}
	func sidebarOpenSiteSettings(origin: String) {}
	func sidebarOpenHistoryURL(_ url: String) {}
	func sidebarDeleteHistoryURL(_ url: String) {}
	func sidebarClearHistory() {}
	func sidebarZoomIn() {}
	func sidebarZoomOut() {}
	func sidebarResetZoom() {}
	func sidebarFind() {}
	func sidebarPrint() {}
	func sidebarToggleDevTools() {}
	func sidebarToggleDeveloperMode() {}
	func sidebarPerformDevToolsAction(_ action: SDKDevToolsAction) {}
	func sidebarCapturePage(_ mode: SDKCaptureMode, clipRect: CGRect?) {}
	func sidebarStartCapturePortion() {}
	func sidebarShowCertificatePanel() {}
	func sidebarNavigationStack() -> SDKNavigationStack { .empty }
	func sidebarGoToNavigationIndex(_ index: Int) {}
	func sidebarEmptyCacheAndHardReload() {}
	func sidebarCachedFavicon(forURL url: String) -> NSImage? { nil }
	func sidebarRequestFavicon(forURL url: String, completion: @escaping (NSImage?) -> Void) {
		completion(sidebarCachedFavicon(forURL: url))
	}
	func sidebarOpenInlineURLBar() {}
	func sidebarRemovePinnedItem(_ itemID: UUID) {}
	func sidebarRemoveFavoriteItem(_ itemID: UUID) {}
	func sidebarCopyItemLink(_ itemID: UUID) {}
	func sidebarCopyItemLinkAsMarkdown(_ itemID: UUID) {}
	func sidebarCopyFolderLinks(_ folderID: UUID) {}
	func sidebarCopyFolderLinksAsMarkdown(_ folderID: UUID) {
		sidebarCopyFolderLinks(folderID)
	}
	func sidebarNewTabInFolder(_ folderID: UUID) {}
	func sidebarRefreshLibraryData() {}
	func sidebarUpdateItemIcon(_ itemID: UUID, iconName: String?) {}
	func sidebarSetAnchorURL(_ itemID: UUID, anchorURL: String) {}
	func sidebarRequestEditPinnedURL(_ itemID: UUID) {}
	func sidebarDuplicateItem(_ itemID: UUID) {}
	func sidebarOpenInSplitView(_ itemID: UUID) {}
	func sidebarOpenInPeek(_ itemID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID?) {}
	func sidebarMoveFavorite(_ itemID: UUID, toProfile profileID: UUID) {}
	func sidebarTurnFolderIntoSpace(_ folderID: UUID) {}
	func sidebarExportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID) {}
	func sidebarCreateFolderReturningID(title: String, spaceID: UUID?, parentFolderID: UUID?) -> UUID? {
		sidebarCreateFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
		return nil
	}
	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID) {}
	func sidebarAddToSplit(_ itemID: UUID, with targetItemID: UUID, atSlotIndex slotIndex: Int?) {
		sidebarAddToSplit(itemID, with: targetItemID)
	}
	func sidebarRemoveFromSplit(_ itemID: UUID) {}
	func sidebarUnsplitGroup(_ groupID: UUID) {}
	func sidebarToggleSplitOrientation(_ groupID: UUID) {}
	func sidebarArchiveTabsBelow(_ itemID: UUID) {}
	func sidebarArchiveTabsAbove(_ itemID: UUID) {}
	func sidebarArchiveOtherTabs(_ itemID: UUID) {}
	func sidebarToggleSpaceHeaderHidden(_ spaceID: UUID) {}
	func sidebarRestoreWebFocus() {}
}

struct SidebarSpaceItem: Identifiable, Equatable {
	let id: UUID
	let profileID: UUID
	let profileName: String
	var name: String
	var iconName: String
	var theme: SpaceTheme
	var isActive: Bool
}

struct SidebarFavoriteItem: Identifiable {
	let id: UUID
	var title: String
	var urlString: String
	var anchorURL: String?
	var favicon: NSImage?
	var iconName: String?
	var isLive: Bool
	var isAwayFromAnchor: Bool
	var isUnread: Bool
	var badgeText: String?
	var isSleeping: Bool
	var isAudible: Bool
	var isMuted: Bool
	var recoveryState: TabRecoveryState

	init(
		id: UUID,
		title: String,
		urlString: String,
		anchorURL: String? = nil,
		favicon: NSImage? = nil,
		iconName: String? = nil,
		isLive: Bool = false,
		isAwayFromAnchor: Bool = false,
		isUnread: Bool = false,
		badgeText: String? = nil,
		isSleeping: Bool = false,
		isAudible: Bool = false,
		isMuted: Bool = false,
		recoveryState: TabRecoveryState = .healthy
	) {
		self.id = id
		self.title = title
		self.urlString = urlString
		self.anchorURL = anchorURL
		self.favicon = favicon
		self.iconName = iconName
		self.isLive = isLive
		self.isAwayFromAnchor = isAwayFromAnchor
		self.isUnread = isUnread
		self.badgeText = badgeText
		self.isSleeping = isSleeping
		self.isAudible = isAudible
		self.isMuted = isMuted
		self.recoveryState = recoveryState
	}
}

struct SidebarTreeNode: Identifiable {
	let id: UUID
	let kind: SidebarItemKind
	var title: String
	var customTitle: String?
	var urlString: String?
	var anchorURL: String?
	var favicon: NSImage?
	var iconName: String?
	var colorTintHex: String?
	var isCollapsed: Bool
	var isLive: Bool
	var isAwayFromAnchor: Bool
	var isSleeping: Bool
	var isAudible: Bool
	var isMuted: Bool
	var recoveryState: TabRecoveryState
	var depth: Int
	var section: SidebarSection
	var splitGroupID: UUID?
	var splitOrder: Int?
	var createdAt: Date
	var lastActiveAt: Date?
	var children: [SidebarTreeNode]

	init(
		id: UUID,
		kind: SidebarItemKind,
		title: String,
		customTitle: String? = nil,
		urlString: String? = nil,
		anchorURL: String? = nil,
		favicon: NSImage? = nil,
		iconName: String? = nil,
		colorTintHex: String? = nil,
		isCollapsed: Bool = false,
		isLive: Bool = false,
		isAwayFromAnchor: Bool = false,
		isSleeping: Bool = false,
		isAudible: Bool = false,
		isMuted: Bool = false,
		recoveryState: TabRecoveryState = .healthy,
		depth: Int = 0,
		section: SidebarSection = .pinned,
		splitGroupID: UUID? = nil,
		splitOrder: Int? = nil,
		createdAt: Date = Date(),
		lastActiveAt: Date? = nil,
		children: [SidebarTreeNode] = []
	) {
		self.id = id
		self.kind = kind
		self.title = title
		self.customTitle = customTitle
		self.urlString = urlString
		self.anchorURL = anchorURL
		self.favicon = favicon
		self.iconName = iconName
		self.colorTintHex = colorTintHex
		self.isCollapsed = isCollapsed
		self.isLive = isLive
		self.isAwayFromAnchor = isAwayFromAnchor
		self.isSleeping = isSleeping
		self.isAudible = isAudible
		self.isMuted = isMuted
		self.recoveryState = recoveryState
		self.depth = depth
		self.section = section
		self.splitGroupID = splitGroupID
		self.splitOrder = splitOrder
		self.createdAt = createdAt
		self.lastActiveAt = lastActiveAt
		self.children = children
	}
}

struct SidebarSnapshot {
	var activeItemID: UUID?
	var activeSelectedItemIDs: Set<UUID> = []
	var hasActiveLiveTab = false
	var isActiveTabDevToolsOpen = false
	var isActiveTabInSplitView = false
	var canCreateSplit = false
	var activeSpace: SpaceRecord?
	var activeProfile: ProfileRecord?
	var spaces: [SidebarSpaceItem] = []
	var profiles: [ProfileRecord] = []
	var activeSpaceID: UUID?
	var activeTheme: SpaceTheme = .default
	var favorites: [SidebarFavoriteItem] = []
	var pinnedNodes: [SidebarTreeNode] = []
	var todayNodes: [SidebarTreeNode] = []
	var splitOrientationsByGroupID: [UUID: SplitOrientation] = [:]
	var isPinnedSectionCollapsed = false
	var workspaceItems: [SidebarItemRecord] = []
	var recentArchives: [ArchiveRecord] = []
	var downloads: [DownloadRecord] = []
	var activeSiteOrigin: String? = nil
	var activeSitePermissions: [SitePermissionRecord] = []
	var dismissedStackDownloadIDs: Set<UUID> = []
	var canUndoWorkspace = false
	var undoActionName: String? = nil
	var locationURL = ""
	var locationFavicon: NSImage?
	var canGoBack = false
	var canGoForward = false
	var isLoading = false
	var loadProgress: Double = 0
	var zoomFactor: Double = 1.0
	var copiedCleanURLToken: Int = 0
	var historyPresentationToken: Int = 0
	var downloadsPresentationToken: Int = 0
	var libraryPresentationToken: Int = 0
	var commandBarFocusTarget: CommandBarFocusTarget = .none
	var showFullURLInToolbar: Bool = false
	var hapticFeedbackOnReorder: Bool = true
	var isDeveloperModeEnabled = false
	var isCapturingPage = false
	var activeSecurityInfo: SDKSecurityInfo? = nil
	var animated = true

	var stackDownloads: [DownloadRecord] {
		let visible = downloads.filter { record in
			record.state == .inProgress || !dismissedStackDownloadIDs.contains(record.id)
		}
		let active = visible.filter { $0.state == .inProgress }
		let finished = visible.filter { $0.state != .inProgress }
		return Array((active + finished).prefix(4))
	}

	var hasActiveDownloads: Bool {
		downloads.contains { $0.state == .inProgress }
	}
}

struct SidebarActiveSelectionUpdate {
	let activeItemID: UUID?
	var activeSelectedItemIDs: Set<UUID> = []
	let hasActiveLiveTab: Bool
	let isActiveTabDevToolsOpen: Bool
	let isActiveTabInSplitView: Bool
	let canCreateSplit: Bool
	let activeSpace: SpaceRecord?
	let activeSiteOrigin: String?
	let activeSitePermissions: [SitePermissionRecord]
	let locationURL: String
	let locationFavicon: NSImage?
	let canGoBack: Bool
	let canGoForward: Bool
	let isLoading: Bool
	let loadProgress: Double
	let zoomFactor: Double
	let commandBarFocusTarget: CommandBarFocusTarget
	let isDeveloperModeEnabled: Bool
	let isCapturingPage: Bool
	let activeSecurityInfo: SDKSecurityInfo?
	let animated: Bool
}

enum CommandBarFocusTarget: Equatable, Sendable {
	case none
	case newTab
	case activeTab
}

enum SidebarLibraryTab: String, CaseIterable, Identifiable, Equatable, Sendable {
	case media
	case downloads
	case spaces
	case archives
	case history

	static let railTabs: [SidebarLibraryTab] = [.media, .downloads, .spaces, .archives, .history]

	var id: String { rawValue }

	var title: String {
		switch self {
		case .media: return "Media"
		case .downloads: return "Downloads"
		case .spaces: return "Spaces"
		case .archives: return "Archived Tabs"
		case .history: return "History"
		}
	}

	var symbol: String {
		switch self {
		case .media: return "photo.on.rectangle.angled"
		case .downloads: return "arrow.down.circle"
		case .spaces: return "rectangle.portrait.on.rectangle.portrait.angled"
		case .archives: return "archivebox"
		case .history: return "clock.arrow.circlepath"
		}
	}

	var expandsFullWindow: Bool {
		self == .spaces
	}

	var isRailTab: Bool {
		self != .history
	}
}

struct SpaceCardPreviewData: Identifiable {
	let space: SidebarSpaceItem
	let activeItemID: UUID?
	let pinnedNodes: [SidebarTreeNode]
	let todayNodes: [SidebarTreeNode]

	var id: UUID { space.id }
}

protocol SidebarSpacesDataProvider: AnyObject {
	func allSpaceCardPreviews() -> [SpaceCardPreviewData]
}

enum SidebarDragPreviewStyle: Equatable {
	case tabPill
	case favoriteTile
	case splitHalf
	case folderPill
}

enum SidebarDragPreviewScaleContext: Equatable {
	case standard
	case compactDropZone
	case intoFolder
	case morphedTile
	case splitTarget
}

enum SidebarSpaceSlideDirection: Equatable {
	case none
	case forward
	case backward
}

struct SidebarSpaceSlideTransition {
	let token: UInt64
	let direction: SidebarSpaceSlideDirection
	let profileChanged: Bool
	let outgoingModel: SidebarViewModel
	let outgoingScrollOffsetY: CGFloat
}

enum SidebarDropTarget: Equatable {
	case before(UUID)
	case after(UUID)
	case splitWith(UUID)
	case splitAt(targetID: UUID, slotIndex: Int)
	case intoFolder(UUID)
	case spaceHeader
	case spaceSwitcher(UUID)
	case endOfSection(SidebarSection, parentFolderID: UUID? = nil)
	case end
}

enum SidebarCommittedDropKind: Equatable {
	case sidebar(SidebarDropTarget)
	case stageSplit(fallbackScreenRect: NSRect?)
}

struct SidebarCommittedDropEvent: Equatable {
	let itemID: UUID
	let kind: SidebarCommittedDropKind
}

struct FolderHoverPreviewAnchor: Equatable {
	let folderID: UUID
	let rowMidYFromTop: CGFloat
}

struct SidebarMoveFolderTarget: Identifiable, Equatable {
	let id: UUID
	let title: String
}

final class SidebarViewModel: ObservableObject {
	static let dragType = UTType(exportedAs: "org.riarc.sidebar-item", conformingTo: .data)

	weak var delegate: SidebarActionDelegate?
	weak var siteControlsAnchorView: NSView?
	weak var extensionsState: ExtensionsViewState?
	var onRegisterExtensionAnchor: ((String, NSView?) -> Void)?
	private(set) var snapshot = SidebarSnapshot()
	private(set) var snapshotUpdateCount: Int = 0
	private(set) var activeSelectionUpdateCount: Int = 0
	@Published private(set) var isSiteControlsPresented = false
	@Published private(set) var isSidebarHovered = false
	private(set) var cachedVisiblePinnedNodes: [SidebarTreeNode] = []
	private(set) var cachedVisibleTodayNodes: [SidebarTreeNode] = []
	private(set) var cachedVisibleNodeIDs: [UUID] = []
	private(set) var cachedStructuralNodeIDs: [UUID] = []
	private(set) var cachedPinnedListEntries: [SidebarListEntry] = []
	private(set) var cachedTodayListEntries: [SidebarListEntry] = []
	@Published var dropTarget: SidebarDropTarget?
	@Published var isSidebarPinned = true
	private var preferences: BrowserPreferences?
	private var isHydratingLibraryTab = false
	private var isRefreshingLibraryData = false
	@Published var selectedLibraryTab: SidebarLibraryTab = .downloads {
		didSet {
			if !isHydratingLibraryTab && selectedLibraryTab.isRailTab {
				preferences?.selectedLibraryTabRawValue = selectedLibraryTab.rawValue
			}
			if oldValue != selectedLibraryTab {
				onLibraryTabChanged?(selectedLibraryTab)
				if !isHydratingLibraryTab && isLibraryPresented {
					refreshLibraryDataIfNeeded()
				}
			}
		}
	}
	@Published var isLibraryPresented = false {
		didSet {
			if isLibraryPresented {
				dismissFolderPreview()
				dismissLibraryHoverStack()
			}
			if oldValue != isLibraryPresented {
				onLibraryPresentationChanged?(isLibraryPresented)
			}
		}
	}
	@Published private(set) var isLibraryHoverStackPresented = false
	@Published private(set) var recentDesktopMediaItems: [LocalMediaItem] = []
	@Published private(set) var libraryMediaItems: [LocalMediaItem] = []
	@Published private(set) var dismissedLocalMediaPaths: Set<String> = []
	@Published var isCreatingSpace = false
	@Published var isPlusPopoverPresented = false
	@Published var previewedTheme: SpaceTheme?
	private(set) var themePreviewGeneration: UInt64 = 0
	@Published var popoverDismissToken: Int = 0
	@Published private(set) var editThemeRequestToken: Int = 0
	@Published private(set) var renameSpaceRequestToken: Int = 0
	@Published var pendingRenameSpaceID: UUID?
	@Published private(set) var revealActiveTabRequestToken: Int = 0
	@Published var pendingRenameItemID: UUID?
	@Published private(set) var isFavoritesZoneRevealed = false
	@Published private(set) var hoveredFolderPreview: FolderHoverPreviewAnchor?
	private(set) var isContextMenuOpen: Bool = false
	private(set) var cachedPinnedFolders: [SidebarMoveFolderTarget] = []
	private(set) var cachedSameProfileSpaces: [SidebarSpaceItem] = []
	private(set) var cachedOtherSameProfileSpaces: [SidebarSpaceItem] = []
	private(set) var cachedParentFolderIDByItemID: [UUID: UUID] = [:]
	private(set) var cachedFolderIDsWithLinks: Set<UUID> = []
	private(set) var favoriteTileFramesInSidebar: [UUID: CGRect] = [:]
	private(set) var folderRowFramesInSidebar: [UUID: CGRect] = [:]
	private(set) var spaceHeaderFrameInSidebar: CGRect?
	private(set) var spaceSwitcherButtonFramesInSidebar: [UUID: CGRect] = [:]
	private(set) var tabListScrollOffsetY: CGFloat = 0
	var onFolderPreviewChanged: ((FolderHoverPreviewAnchor?) -> Void)?
	private(set) var lastFolderPreviewDismissShouldRestoreFocus = false
	var onSpaceHeaderFrameChanged: ((CGRect?) -> Void)?
	var onLibraryPresentationChanged: ((Bool) -> Void)?
	var onLibraryTabChanged: ((SidebarLibraryTab) -> Void)?
	var onWillCommitDrop: ((UUID) -> Void)?
	var onDragCommitted: ((SidebarCommittedDropEvent) -> Void)?
	var performHapticFeedback: () -> Void = {
		NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
	}
	@Published private(set) var draggedItemID: UUID?
	@Published private(set) var landingHiddenItemID: UUID?
	@Published private(set) var isDraggingOverStage = false
	@Published private(set) var isDraggingOverSpaceSwitcher = false
	@Published private(set) var springLoadHoveredSpaceID: UUID?
	@Published private(set) var spaceSlideDirection: SidebarSpaceSlideDirection = .none
	@Published private(set) var activeSpaceSlide: SidebarSpaceSlideTransition?
	let isFrozenSnapshot: Bool
	private(set) var draggedItemSourceSpaceID: UUID?
	private(set) var lastDragDidCommit = false
	static let defaultSpaceSlideDuration: TimeInterval = 0.30
	static let defaultFolderPreviewOpenDelay: TimeInterval = 0.38
	static let defaultFolderPreviewSwitchDelay: TimeInterval = 0.16
	static let defaultFolderPreviewDismissDelay: TimeInterval = 0.04
	var folderPreviewOpenDelay: TimeInterval = defaultFolderPreviewOpenDelay
	var folderPreviewSwitchDelay: TimeInterval = defaultFolderPreviewSwitchDelay
	var folderPreviewDismissDelay: TimeInterval = defaultFolderPreviewDismissDelay
	var favoritesZoneCollapseDelay: TimeInterval = 0.18
	var libraryHoverDismissDelay: TimeInterval = 0.16
	var spaceSpringLoadDelay: TimeInterval = 0.20
	var spaceSwitcherExitGraceDelay: TimeInterval = 0.04
	var spaceSlideDuration: TimeInterval = defaultSpaceSlideDuration
	private var dragToken: UUID?
	private var draggedItemKind: SidebarItemKind?
	private var draggedItemSection: SidebarSection?
	private var pendingDropToken: UUID?
	private var pendingPreviewFolderID: UUID?
	private var previewOpenTimer: Timer?
	private var previewDismissTimer: Timer?
	private var favoritesZoneCollapseTimer: Timer?
	private var libraryHoverDismissTimer: Timer?
	private var spaceSpringLoadTimer: Timer?
	private var spaceSwitcherExitTimer: Timer?
	private var spaceSlideClearTimer: Timer?
	private var spaceSlideGeneration: UInt64 = 0
	private var isDragInFavoritesHeader = false
	private var isDragInFavoritesGrid = false
	private var hasExitedFavoritesZoneDuringDrag = false
	private var isDragInSpaceSwitcherFooter = false
	private var isPointerInPreviewCard = false
	private var isPointerInFolderPreviewBridge = false
	private var isFolderPreviewSearchFocused = false
	private var hoveredFolderRowID: UUID?
	private var isPointerOverLibraryButton = false
	private var isPointerOverLibraryHoverStack = false

	init() {
		self.isFrozenSnapshot = false
	}

	init(frozenSnapshot: SidebarSnapshot, scrollOffsetY: CGFloat = 0, isSidebarHovered: Bool = false) {
		var frozen = frozenSnapshot
		frozen.animated = false
		self.snapshot = frozen
		self.isFrozenSnapshot = true
		self.isSidebarHovered = isSidebarHovered
		self.tabListScrollOffsetY = max(0, scrollOffsetY)
		rebuildTreeCaches(for: frozen)
		rebuildMenuCaches(for: frozen)
	}

	deinit {
		previewOpenTimer?.invalidate()
		previewDismissTimer?.invalidate()
		favoritesZoneCollapseTimer?.invalidate()
		libraryHoverDismissTimer?.invalidate()
		spaceSpringLoadTimer?.invalidate()
		spaceSwitcherExitTimer?.invalidate()
		spaceSlideClearTimer?.invalidate()
	}

	var favorites: [SidebarFavoriteItem] { snapshot.favorites }
	var pinnedNodes: [SidebarTreeNode] { snapshot.pinnedNodes }
	var todayNodes: [SidebarTreeNode] { snapshot.todayNodes }

	var visiblePinnedNodes: [SidebarTreeNode] {
		cachedVisiblePinnedNodes
	}

	var visibleTodayNodes: [SidebarTreeNode] {
		cachedVisibleTodayNodes
	}

	var isSpaceSlideActive: Bool {
		activeSpaceSlide != nil
	}

	var hasActiveDrag: Bool {
		guard let draggedItemID else { return false }
		return isTrackedDragItemPresent(draggedItemID)
	}

	var isDraggedSourceVisibleInActiveSpace: Bool {
		guard let draggedItemID, hasActiveDrag else { return false }
		if resolvedItemSection(for: draggedItemID) == .favorite {
			return favorite(for: draggedItemID) != nil
		}
		return draggedItemSourceSpaceID == snapshot.activeSpaceID && containsItem(draggedItemID)
	}

	func isItemDragged(_ itemID: UUID) -> Bool {
		hasActiveDrag && draggedItemID == itemID
	}

	func isItemHiddenForDragLanding(_ itemID: UUID) -> Bool {
		!isFrozenSnapshot && landingHiddenItemID == itemID
	}

	func setLandingHiddenItemID(_ itemID: UUID?) {
		if landingHiddenItemID != itemID {
			landingHiddenItemID = itemID
		}
	}

	func collapsedAncestorFolderID(for itemID: UUID) -> UUID? {
		func search(_ nodes: [SidebarTreeNode], collapsedAncestor: UUID?) -> (found: Bool, ancestor: UUID?) {
			for node in nodes {
				if node.id == itemID {
					return (true, collapsedAncestor)
				}
				if node.kind == .folder {
					let nextCollapsed = collapsedAncestor ?? (node.isCollapsed ? node.id : nil)
					let result = search(node.children, collapsedAncestor: nextCollapsed)
					if result.found {
						return result
					}
				}
			}
			return (false, nil)
		}
		let pinnedResult = search(snapshot.pinnedNodes, collapsedAncestor: nil)
		if pinnedResult.found {
			return pinnedResult.ancestor
		}
		let todayResult = search(snapshot.todayNodes, collapsedAncestor: nil)
		return todayResult.found ? todayResult.ancestor : nil
	}

	var isDraggedItemTab: Bool {
		guard let draggedItemID, hasActiveDrag else { return false }
		return resolvedItemKind(for: draggedItemID) == .tab
	}

	var isDraggedItemFolder: Bool {
		guard let draggedItemID, hasActiveDrag else { return false }
		return resolvedItemKind(for: draggedItemID) == .folder
	}

	var isTargetingFavorites: Bool {
		guard let dropTarget else { return false }
		return isFavoritesDropTarget(dropTarget)
	}

	var activeDragPreviewStyle: SidebarDragPreviewStyle {
		dragPreviewStyle(
			dropTarget: dropTarget,
			isFavoritesZoneRevealed: isFavoritesZoneRevealed,
			isDraggingOverStage: isDraggingOverStage,
			isDraggingOverSpaceSwitcher: isDraggingOverSpaceSwitcher
		)
	}

	var activeDragPreviewScaleContext: SidebarDragPreviewScaleContext {
		dragPreviewScaleContext(
			style: activeDragPreviewStyle,
			dropTarget: dropTarget,
			isFavoritesZoneRevealed: isFavoritesZoneRevealed,
			isDraggingOverStage: isDraggingOverStage,
			isDraggingOverSpaceSwitcher: isDraggingOverSpaceSwitcher
		)
	}

	func dragPreviewScaleContext(
		style: SidebarDragPreviewStyle,
		dropTarget: SidebarDropTarget?,
		isFavoritesZoneRevealed: Bool,
		isDraggingOverStage: Bool,
		isDraggingOverSpaceSwitcher: Bool = false
	) -> SidebarDragPreviewScaleContext {
		guard hasActiveDrag else { return .standard }
		if isDraggingOverStage {
			return .splitTarget
		}
		if isDraggingOverSpaceSwitcher {
			return .compactDropZone
		}
		if case .spaceSwitcher = dropTarget {
			return .compactDropZone
		}
		switch style {
		case .favoriteTile:
			return .morphedTile
		case .splitHalf:
			return .splitTarget
		case .tabPill, .folderPill:
			return .standard
		}
	}

	func dragPreviewStyle(
		dropTarget: SidebarDropTarget?,
		isFavoritesZoneRevealed: Bool,
		isDraggingOverStage: Bool,
		isDraggingOverSpaceSwitcher: Bool = false
	) -> SidebarDragPreviewStyle {
		guard hasActiveDrag else { return .tabPill }
		if isDraggedItemFolder {
			return .folderPill
		}
		if isDraggingOverStage {
			return .splitHalf
		}
		if isDraggingOverSpaceSwitcher {
			if let draggedItemID, resolvedItemSection(for: draggedItemID) == .favorite {
				return .favoriteTile
			}
			return .tabPill
		}
		if let dropTarget {
			if case .spaceSwitcher = dropTarget {
				if let draggedItemID, resolvedItemSection(for: draggedItemID) == .favorite {
					return .favoriteTile
				}
				return .tabPill
			}
			if isFavoritesDropTarget(dropTarget) {
				return .favoriteTile
			}
			switch dropTarget {
			case .splitWith, .splitAt:
				return .splitHalf
			default:
				return .tabPill
			}
		}
		if isFavoritesZoneRevealed {
			return .favoriteTile
		}
		if !hasExitedFavoritesZoneDuringDrag, let draggedItemID, favorite(for: draggedItemID) != nil {
			return .favoriteTile
		}
		return .tabPill
	}

	func setDraggingOverStage(_ overStage: Bool) {
		if overStage {
			hasExitedFavoritesZoneDuringDrag = true
		}
		if isDraggingOverStage != overStage {
			isDraggingOverStage = overStage
		}
		if overStage {
			clearSpaceSwitcherDragState()
			dropTarget = nil
			collapseFavoritesZoneImmediately()
		}
	}

	func dragPreviewDescriptor(for itemID: UUID, isDark: Bool) -> DragPreviewItemDescriptor? {
		let theme = previewedTheme ?? snapshot.activeTheme
		if let fav = favorite(for: itemID) {
			return DragPreviewItemDescriptor(
				favicon: fav.favicon,
				iconName: fav.iconName,
				title: fav.title.isEmpty ? fav.urlString : fav.title,
				isFolder: false,
				isFolderOpen: false,
				folderTintHex: nil,
				isFavorite: true,
				activeTheme: theme,
				isDark: isDark
			)
		}
		if let itemNode = node(for: itemID) {
			return DragPreviewItemDescriptor(
				favicon: itemNode.favicon,
				iconName: itemNode.iconName,
				title: itemNode.title.isEmpty
					? (itemNode.kind == .folder ? "Folder" : (itemNode.urlString ?? "New Tab"))
					: itemNode.title,
				isFolder: itemNode.kind == .folder,
				isFolderOpen: !itemNode.isCollapsed,
				folderTintHex: itemNode.colorTintHex,
				isFavorite: false,
				activeTheme: theme,
				isDark: isDark
			)
		}
		return nil
	}

	var shouldShowEmptyFavoritesDropZone: Bool {
		favorites.isEmpty
			&& isDraggedItemTab
			&& (isFavoritesZoneRevealed || dropTarget == .endOfSection(.favorite, parentFolderID: nil))
	}

	func isFavoritesDropTarget(_ target: SidebarDropTarget) -> Bool {
		switch target {
		case .endOfSection(.favorite, _):
			return true
		case .before(let id), .after(let id):
			return favorite(for: id) != nil
		default:
			return false
		}
	}

	func setSiteControlsPresented(_ presented: Bool) {
		if isSiteControlsPresented != presented {
			isSiteControlsPresented = presented
		}
	}

	func setSidebarHovered(_ hovered: Bool) {
		guard isSidebarHovered != hovered else { return }
		isSidebarHovered = hovered
		if !hovered {
			if !hasActiveDrag {
				dropTarget = nil
			}
			libraryButtonHoverChanged(false)
			libraryHoverStackHoverChanged(false)
		}
	}

	func prepareSiteControlsPresentation() {
		if !isSiteControlsPresented {
			isSiteControlsPresented = true
		}
		refreshSiteControls()
	}

	func updateLoadProgressOnly(_ progress: Double) {
		snapshot.loadProgress = progress
	}

	func updateActiveSelection(_ update: SidebarActiveSelectionUpdate) {
		objectWillChange.send()
		activeSelectionUpdateCount &+= 1
		snapshot.activeItemID = update.activeItemID
		snapshot.activeSelectedItemIDs = update.activeSelectedItemIDs
		snapshot.hasActiveLiveTab = update.hasActiveLiveTab
		snapshot.isActiveTabDevToolsOpen = update.isActiveTabDevToolsOpen
		snapshot.isActiveTabInSplitView = update.isActiveTabInSplitView
		snapshot.canCreateSplit = update.canCreateSplit
		snapshot.activeSpace = update.activeSpace
		snapshot.activeSiteOrigin = update.activeSiteOrigin
		snapshot.activeSitePermissions = update.activeSitePermissions
		snapshot.locationURL = update.locationURL
		snapshot.locationFavicon = update.locationFavicon
		snapshot.canGoBack = update.canGoBack
		snapshot.canGoForward = update.canGoForward
		snapshot.isLoading = update.isLoading
		snapshot.loadProgress = update.loadProgress
		snapshot.zoomFactor = update.zoomFactor
		snapshot.commandBarFocusTarget = update.commandBarFocusTarget
		snapshot.isDeveloperModeEnabled = update.isDeveloperModeEnabled
		snapshot.isCapturingPage = update.isCapturingPage
		snapshot.activeSecurityInfo = update.activeSecurityInfo
		snapshot.animated = update.animated
	}

	private static func flattenAllIDs(_ nodes: [SidebarTreeNode]) -> [UUID] {
		var result: [UUID] = []
		func collect(_ list: [SidebarTreeNode]) {
			for node in list {
				result.append(node.id)
				if !node.children.isEmpty {
					collect(node.children)
				}
			}
		}
		collect(nodes)
		return result
	}

	private func rebuildTreeCaches(for snapshot: SidebarSnapshot) {
		let visiblePinned = snapshot.isPinnedSectionCollapsed ? [] : Self.flattenVisible(snapshot.pinnedNodes)
		let visibleToday = Self.flattenVisible(snapshot.todayNodes)
		cachedVisiblePinnedNodes = visiblePinned
		cachedVisibleTodayNodes = visibleToday
		var ids: [UUID] = []
		ids.reserveCapacity(visiblePinned.count + visibleToday.count)
		for node in visiblePinned { ids.append(node.id) }
		for node in visibleToday { ids.append(node.id) }
		cachedVisibleNodeIDs = ids
		cachedStructuralNodeIDs = Self.flattenAllIDs(snapshot.pinnedNodes) + Self.flattenAllIDs(snapshot.todayNodes)
		cachedPinnedListEntries = SidebarListEntry.group(snapshot.pinnedNodes)
		cachedTodayListEntries = SidebarListEntry.group(snapshot.todayNodes)
	}

	func updateDownloads(_ downloads: [DownloadRecord], dismissedStackDownloadIDs: Set<UUID>) {
		objectWillChange.send()
		snapshot.downloads = downloads
		snapshot.dismissedStackDownloadIDs = dismissedStackDownloadIDs
		if quickStackItems.isEmpty && isLibraryHoverStackPresented {
			dismissLibraryHoverStack()
		}
	}

	func updateArchives(_ archives: [ArchiveRecord]) {
		objectWillChange.send()
		snapshot.recentArchives = archives
	}

	func update(_ snapshot: SidebarSnapshot) {
		let previousSnapshot = self.snapshot
		let previousHistoryToken = self.snapshot.historyPresentationToken
		let previousDownloadsToken = self.snapshot.downloadsPresentationToken
		let previousLibraryToken = self.snapshot.libraryPresentationToken
		let previousSpaceID = self.snapshot.activeSpaceID
		let previousScrollOffsetY = self.tabListScrollOffsetY
		let previousProfileID = self.snapshot.activeProfile?.id ?? self.snapshot.activeSpace?.profileID
		let nextProfileID = snapshot.activeProfile?.id ?? snapshot.activeSpace?.profileID

		var resolvedSlideDirection: SidebarSpaceSlideDirection?
		if let previousSpaceID,
		   let nextSpaceID = snapshot.activeSpaceID,
		   previousSpaceID != nextSpaceID {
			let oldIndex = previousSnapshot.spaces.firstIndex(where: { $0.id == previousSpaceID })
				?? snapshot.spaces.firstIndex(where: { $0.id == previousSpaceID })
			let newIndex = snapshot.spaces.firstIndex(where: { $0.id == nextSpaceID })
			if let oldIndex, let newIndex, oldIndex != newIndex {
				resolvedSlideDirection = newIndex > oldIndex ? .forward : .backward
			} else {
				resolvedSlideDirection = SidebarSpaceSlideDirection.none
			}
		}

		objectWillChange.send()
		if previousProfileID != nextProfileID {
			invalidateAllAsyncFavicons()
		}
		snapshotUpdateCount &+= 1
		self.snapshot = snapshot
		rebuildTreeCaches(for: snapshot)
		rebuildMenuCaches(for: snapshot)
		if let resolvedSlideDirection {
			spaceSlideDirection = resolvedSlideDirection
			let profileChanged = previousProfileID != nextProfileID
			if resolvedSlideDirection != .none
				&& snapshot.animated
				&& !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
				beginSpaceSlideTransition(
					previousSnapshot: previousSnapshot,
					previousScrollOffsetY: previousScrollOffsetY,
					direction: resolvedSlideDirection,
					profileChanged: profileChanged
				)
			} else {
				clearActiveSpaceSlide()
			}
		}
		if snapshot.historyPresentationToken > previousHistoryToken {
			dismissFolderPreview()
			selectedLibraryTab = .history
			isLibraryPresented = true
		} else if snapshot.downloadsPresentationToken > previousDownloadsToken {
			dismissFolderPreview()
			selectedLibraryTab = .downloads
			isLibraryPresented = true
		} else if snapshot.libraryPresentationToken > previousLibraryToken {
			dismissFolderPreview()
			if !selectedLibraryTab.isRailTab {
				selectedLibraryTab = resolvedPersistedLibraryTab()
			}
			isLibraryPresented = true
		}
		if quickStackItems.isEmpty && isLibraryHoverStackPresented {
			dismissLibraryHoverStack()
		}
		if previousSpaceID != snapshot.activeSpaceID {
			dismissFolderPreview()
			folderRowFramesInSidebar.removeAll()
			tabListScrollOffsetY = 0
			if springLoadHoveredSpaceID == snapshot.activeSpaceID {
				spaceSpringLoadTimer?.invalidate()
				spaceSpringLoadTimer = nil
			}
		} else if let preview = hoveredFolderPreview {
			if let folder = node(for: preview.folderID), folder.kind == .folder, folder.isCollapsed {
				onFolderPreviewChanged?(preview)
			} else {
				dismissFolderPreview()
			}
		}
		if let draggedItemID, !isTrackedDragItemPresent(draggedItemID) {
			finishDrag()
		}
		if let target = dropTarget, !isTargetValidInSnapshot(target) {
			dropTarget = nil
		}
	}

	static func spaceSlideFallbackClearDelay(for duration: TimeInterval) -> TimeInterval {
		max(0.08, max(0.05, duration) * 2.4 + 0.06)
	}

	private func beginSpaceSlideTransition(
		previousSnapshot: SidebarSnapshot,
		previousScrollOffsetY: CGFloat,
		direction: SidebarSpaceSlideDirection,
		profileChanged: Bool
	) {
		spaceSlideClearTimer?.invalidate()
		spaceSlideClearTimer = nil
		spaceSlideGeneration &+= 1
		let token = spaceSlideGeneration
		let outgoingModel = SidebarViewModel(
			frozenSnapshot: previousSnapshot,
			scrollOffsetY: previousScrollOffsetY,
			isSidebarHovered: isSidebarHovered
		)
		activeSpaceSlide = SidebarSpaceSlideTransition(
			token: token,
			direction: direction,
			profileChanged: profileChanged,
			outgoingModel: outgoingModel,
			outgoingScrollOffsetY: max(0, previousScrollOffsetY)
		)
		let fallbackDelay = Self.spaceSlideFallbackClearDelay(for: spaceSlideDuration)
		let timer = Timer(timeInterval: fallbackDelay, repeats: false) { [weak self] _ in
			self?.completeSpaceSlide(token: token)
		}
		RunLoop.main.add(timer, forMode: .common)
		spaceSlideClearTimer = timer
	}

	func completeSpaceSlide(token: UInt64) {
		guard activeSpaceSlide?.token == token else { return }
		spaceSlideClearTimer?.invalidate()
		spaceSlideClearTimer = nil
		activeSpaceSlide = nil
	}

	func clearActiveSpaceSlide() {
		spaceSlideClearTimer?.invalidate()
		spaceSlideClearTimer = nil
		spaceSlideGeneration &+= 1
		if activeSpaceSlide != nil {
			activeSpaceSlide = nil
		}
	}

	func containsItem(_ id: UUID) -> Bool {
		if snapshot.favorites.contains(where: { $0.id == id }) { return true }
		return node(for: id) != nil
	}

	func isTrackedDragItemPresent(_ id: UUID) -> Bool {
		if containsItem(id) { return true }
		if snapshot.workspaceItems.contains(where: { $0.id == id }) { return true }
		if snapshot.workspaceItems.isEmpty
			&& draggedItemID == id
			&& draggedItemSourceSpaceID != nil
			&& draggedItemSourceSpaceID != snapshot.activeSpaceID {
			return true
		}
		return false
	}

	func resolvedItemKind(for id: UUID) -> SidebarItemKind? {
		if favorite(for: id) != nil { return .tab }
		if let itemNode = node(for: id) { return itemNode.kind }
		if let record = snapshot.workspaceItems.first(where: { $0.id == id }) { return record.kind }
		if id == draggedItemID { return draggedItemKind }
		return nil
	}

	func resolvedItemSection(for id: UUID) -> SidebarSection? {
		if favorite(for: id) != nil { return .favorite }
		if let itemNode = node(for: id) { return itemNode.section }
		if let record = snapshot.workspaceItems.first(where: { $0.id == id }) { return record.section }
		if id == draggedItemID { return draggedItemSection }
		return nil
	}

	func favorite(for id: UUID) -> SidebarFavoriteItem? {
		snapshot.favorites.first(where: { $0.id == id })
	}

	func node(for id: UUID) -> SidebarTreeNode? {
		Self.findNode(id: id, in: snapshot.pinnedNodes) ?? Self.findNode(id: id, in: snapshot.todayNodes)
	}

	func isDescendant(_ candidateID: UUID, of ancestorID: UUID) -> Bool {
		guard let ancestor = Self.findNode(id: ancestorID, in: snapshot.pinnedNodes) else { return false }
		return Self.subtreeContains(id: candidateID, in: ancestor.children)
	}

	// MARK: - Item, Folder & Space Actions

	func perform(_ command: BrowserCommand) {
		finishDrag()
		delegate?.sidebarPerform(command)
	}

	func selectItem(id: UUID) {
		finishDrag()
		delegate?.sidebarSelectItem(id)
	}

	func closeItem(id: UUID) {
		finishDrag()
		delegate?.sidebarCloseItem(id)
	}

	func sleepItem(_ id: UUID) {
		finishDrag()
		delegate?.sidebarSleepItem(id)
	}

	func middleClickItem(id: UUID) {
		if let fav = favorite(for: id) {
			guard fav.isLive else { return }
			closeItem(id: id)
			return
		}
		guard let itemNode = node(for: id), itemNode.kind == .tab else { return }
		if itemNode.section == .pinned && !itemNode.isLive && itemNode.splitGroupID == nil {
			return
		}
		closeItem(id: id)
	}

	func reloadItem(id: UUID) {
		finishDrag()
		delegate?.sidebarReloadItem(id)
	}

	func resetToAnchor(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarResetToAnchor(itemID)
	}

	func toggleMute(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarToggleMute(itemID)
	}

	func replaceAnchorURL(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarReplaceAnchorURL(itemID)
	}

	func renameItem(_ itemID: UUID, customTitle: String?) {
		finishDrag()
		delegate?.sidebarRenameItem(itemID, customTitle: customTitle)
	}

	func toggleFolderCollapsed(_ folderID: UUID) {
		if !hasActiveDrag {
			finishDrag()
		}
		delegate?.sidebarToggleFolderCollapsed(folderID)
	}

	func expandFolderForDragSpringLoad(_ folderID: UUID) {
		guard hasActiveDrag,
		      let folder = node(for: folderID),
		      folder.kind == .folder,
		      folder.isCollapsed else { return }
		delegate?.sidebarToggleFolderCollapsed(folderID)
	}

	func togglePinnedSectionCollapsed(_ spaceID: UUID) {
		finishDrag()
		delegate?.sidebarTogglePinnedSectionCollapsed(spaceID)
	}

	func createFolder(title: String, spaceID: UUID? = nil, parentFolderID: UUID? = nil) {
		finishDrag()
		if let spaceID {
			delegate?.sidebarCreateFolder(title: title, spaceID: spaceID, parentFolderID: parentFolderID)
		} else {
			delegate?.sidebarCreateFolder(title: title, parentFolderID: parentFolderID)
		}
	}

	func deleteFolder(_ folderID: UUID) {
		finishDrag()
		delegate?.sidebarDeleteFolder(folderID)
	}

	func updateFolderAppearance(_ folderID: UUID, title: String? = nil, iconName: String? = nil, colorTintHex: String? = nil) {
		finishDrag()
		delegate?.sidebarUpdateFolderAppearance(folderID, title: title, iconName: iconName, colorTintHex: colorTintHex)
	}

	func pinItem(_ itemID: UUID, parentFolderID: UUID? = nil, index: Int? = nil) {
		finishDrag()
		delegate?.sidebarPinItem(itemID, parentFolderID: parentFolderID, index: index)
	}

	func unpinItem(_ itemID: UUID, index: Int? = nil) {
		finishDrag()
		delegate?.sidebarUnpinItem(itemID, index: index)
	}

	func promoteToFavorite(_ itemID: UUID, index: Int? = nil) {
		finishDrag()
		delegate?.sidebarPromoteToFavorite(itemID, index: index)
	}

	func demoteFromFavorite(_ itemID: UUID, toSection section: SidebarSection, parentFolderID: UUID? = nil, index: Int? = nil) {
		finishDrag()
		delegate?.sidebarDemoteFromFavorite(itemID, toSection: section, parentFolderID: parentFolderID, index: index)
	}

	func selectSpace(_ spaceID: UUID) {
		if pendingRenameSpaceID != spaceID {
			pendingRenameSpaceID = nil
		}
		if !hasActiveDrag {
			finishDrag()
		} else {
			dropTarget = nil
			collapseFavoritesZoneImmediately()
		}
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isCreatingSpace {
			cancelCreateSpace()
		}
		delegate?.sidebarSelectSpace(spaceID)
	}

	func beginCreateSpace() {
		finishDrag()
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isLibraryPresented {
			isLibraryPresented = false
		}
		isCreatingSpace = true
		delegate?.sidebarCreatingSpaceChanged(true)
	}

	func cancelCreateSpace() {
		previewTheme(nil)
		isCreatingSpace = false
		delegate?.sidebarCreatingSpaceChanged(false)
	}

	func previewTheme(_ theme: SpaceTheme?) {
		themePreviewGeneration &+= 1
		previewedTheme = theme
		delegate?.sidebarPreviewTheme(theme)
	}

	func scheduleDeferredThemePreviewClear() {
		let generation = themePreviewGeneration
		DispatchQueue.main.async { [weak self] in
			self?.clearPreviewedThemeIfCurrent(generation: generation)
		}
	}

	func clearPreviewedThemeIfCurrent(generation: UInt64) {
		guard themePreviewGeneration == generation else { return }
		previewTheme(nil)
	}

	func createSpace(name: String, iconName: String, theme: SpaceTheme, profileID: UUID?, newProfileName: String?) {
		finishDrag()
		themePreviewGeneration &+= 1
		previewedTheme = nil
		isCreatingSpace = false
		delegate?.sidebarCreatingSpaceChanged(false)
		delegate?.sidebarCreateSpace(name: name, iconName: iconName, theme: theme, profileID: profileID, newProfileName: newProfileName)
		delegate?.sidebarPreviewTheme(nil)
	}

	func renameSpace(_ spaceID: UUID, name: String) {
		finishDrag()
		delegate?.sidebarRenameSpace(spaceID, name: name)
	}

	func updateSpaceTheme(_ spaceID: UUID, theme: SpaceTheme, iconName: String? = nil) {
		finishDrag()
		themePreviewGeneration &+= 1
		if snapshot.activeSpaceID == spaceID, previewedTheme != theme {
			previewedTheme = theme
		}
		delegate?.sidebarUpdateSpaceTheme(spaceID, theme: theme, iconName: iconName)
		previewedTheme = nil
		delegate?.sidebarPreviewTheme(nil)
	}

	func reassignSpaceProfile(_ spaceID: UUID, to profileID: UUID) {
		finishDrag()
		delegate?.sidebarReassignSpaceProfile(spaceID, to: profileID)
	}

	func createProfileAndAssignSpace(_ spaceID: UUID, profileName: String) {
		finishDrag()
		delegate?.sidebarCreateProfileAndAssignSpace(spaceID, profileName: profileName)
	}

	func requestCreateProfile(assigningToSpaceID spaceID: UUID) {
		finishDrag()
		delegate?.sidebarRequestCreateProfile(assigningToSpaceID: spaceID)
	}

	func deleteSpace(_ spaceID: UUID) {
		finishDrag()
		delegate?.sidebarDeleteSpace(spaceID)
	}

	func reorderSpaces(_ orderedSpaceIDs: [UUID]) {
		finishDrag()
		delegate?.sidebarReorderSpaces(orderedSpaceIDs)
	}

	func clearTodayTabs() {
		finishDrag()
		delegate?.sidebarClearTodayTabs()
	}

	func clearTodayTabs(inSpace spaceID: UUID) {
		finishDrag()
		delegate?.sidebarClearTodayTabs(inSpace: spaceID)
	}

	func tidyTodayTabs() {
		finishDrag()
		delegate?.sidebarTidyTodayTabs()
	}

	func restoreArchivedTab(_ archiveID: UUID) {
		finishDrag()
		delegate?.sidebarRestoreArchivedTab(archiveID)
	}

	func deleteArchive(_ archiveID: UUID) {
		finishDrag()
		delegate?.sidebarDeleteArchive(archiveID)
	}

	func clearArchives() {
		finishDrag()
		delegate?.sidebarClearArchives()
	}

	func cancelDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarCancelDownload(id)
	}

	func pauseDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarPauseDownload(id)
	}

	func resumeDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarResumeDownload(id)
	}

	func revealDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarRevealDownload(id)
	}

	func openDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarOpenDownload(id)
	}

	func removeDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarRemoveDownload(id)
	}

	func clearCompletedDownloads() {
		finishDrag()
		delegate?.sidebarClearCompletedDownloads()
	}

	func dismissStackDownload(_ id: UUID) {
		finishDrag()
		delegate?.sidebarDismissStackDownload(id)
	}

	func copyCleanURL() {
		delegate?.sidebarCopyCleanURL()
	}

	func refreshSiteControls() {
		delegate?.sidebarRefreshSiteControls()
	}

	func setSitePermission(origin: String, permissionType: Int32, decision: Int32) {
		delegate?.sidebarSetSitePermission(origin: origin, permissionType: permissionType, decision: decision)
	}

	func resetSitePermission(origin: String, permissionType: Int32) {
		delegate?.sidebarResetSitePermission(origin: origin, permissionType: permissionType)
	}

	func clearSiteData(origin: String) {
		delegate?.sidebarClearSiteData(origin: origin)
	}

	func clearSiteCache(origin: String) {
		delegate?.sidebarClearSiteCache(origin: origin)
	}

	func clearSiteCookies(origin: String) {
		delegate?.sidebarClearSiteCookies(origin: origin)
	}

	func openSiteSettings(origin: String) {
		delegate?.sidebarOpenSiteSettings(origin: origin)
	}

	func openHistoryURL(_ url: String) {
		finishDrag()
		delegate?.sidebarOpenHistoryURL(url)
	}

	func deleteHistoryURL(_ url: String) {
		finishDrag()
		delegate?.sidebarDeleteHistoryURL(url)
	}

	func clearHistory() {
		finishDrag()
		delegate?.sidebarClearHistory()
	}

	func requestClearHistory() {
		finishDrag()
		delegate?.sidebarRequestClearHistory()
	}

	func zoomIn() {
		delegate?.sidebarZoomIn()
	}

	func zoomOut() {
		delegate?.sidebarZoomOut()
	}

	func resetZoom() {
		delegate?.sidebarResetZoom()
	}

	func find() {
		delegate?.sidebarFind()
	}

	func print() {
		delegate?.sidebarPrint()
	}

	func toggleDevTools() {
		delegate?.sidebarToggleDevTools()
	}

	func toggleDeveloperMode() {
		delegate?.sidebarToggleDeveloperMode()
	}

	func performDevToolsAction(_ action: SDKDevToolsAction) {
		delegate?.sidebarPerformDevToolsAction(action)
	}

	func capturePage(_ mode: SDKCaptureMode, clipRect: CGRect? = nil) {
		delegate?.sidebarCapturePage(mode, clipRect: clipRect)
	}

	func startCapturePortion() {
		delegate?.sidebarStartCapturePortion()
	}

	func showCertificatePanel() {
		delegate?.sidebarShowCertificatePanel()
	}

	func navigationStack() -> SDKNavigationStack {
		delegate?.sidebarNavigationStack() ?? .empty
	}

	func goToNavigationIndex(_ index: Int) {
		delegate?.sidebarGoToNavigationIndex(index)
	}

	func emptyCacheAndHardReload() {
		delegate?.sidebarEmptyCacheAndHardReload()
	}

	@Published private(set) var asyncFaviconsByCanonicalURL: [String: NSImage] = [:]
	private var requestedAsyncFaviconKeys: Set<String> = []
	private var asyncFaviconGeneration: UInt64 = 0

	func cachedFavicon(forURL url: String) -> NSImage? {
		if let key = FaviconStore.canonicalURL(url), let loaded = asyncFaviconsByCanonicalURL[key] {
			return loaded
		}
		return delegate?.sidebarCachedFavicon(forURL: url)
	}

	func requestFavicon(forURL url: String, completion: @escaping (NSImage?) -> Void) {
		if let cached = cachedFavicon(forURL: url) {
			completion(cached)
			return
		}
		guard let delegate else {
			completion(nil)
			return
		}
		delegate.sidebarRequestFavicon(forURL: url, completion: completion)
	}

	func requestFaviconIfNeeded(forURL url: String) {
		guard let key = FaviconStore.canonicalURL(url) else { return }
		if asyncFaviconsByCanonicalURL[key] != nil || requestedAsyncFaviconKeys.contains(key) {
			return
		}
		if let cached = delegate?.sidebarCachedFavicon(forURL: url) {
			asyncFaviconsByCanonicalURL[key] = cached
			return
		}
		requestedAsyncFaviconKeys.insert(key)
		let expectedProfileID = snapshot.activeProfile?.id ?? snapshot.activeSpace?.profileID
		let expectedGeneration = asyncFaviconGeneration
		delegate?.sidebarRequestFavicon(forURL: url) { [weak self] image in
			guard let self,
			      let image,
			      self.asyncFaviconGeneration == expectedGeneration,
			      (self.snapshot.activeProfile?.id ?? self.snapshot.activeSpace?.profileID) == expectedProfileID else {
				return
			}
			guard self.asyncFaviconsByCanonicalURL[key] !== image else { return }
			self.asyncFaviconsByCanonicalURL[key] = image
		}
	}

	func invalidateAsyncFavicons(forOrigin origin: String) {
		guard let normalizedOrigin = FaviconStore.originKey(for: origin) else { return }
		asyncFaviconGeneration &+= 1
		asyncFaviconsByCanonicalURL = asyncFaviconsByCanonicalURL.filter {
			FaviconStore.originKey(for: $0.key) != normalizedOrigin
		}
		requestedAsyncFaviconKeys = requestedAsyncFaviconKeys.filter {
			FaviconStore.originKey(for: $0) != normalizedOrigin
		}
	}

	func invalidateAllAsyncFavicons() {
		asyncFaviconGeneration &+= 1
		if !asyncFaviconsByCanonicalURL.isEmpty {
			asyncFaviconsByCanonicalURL.removeAll()
		}
		requestedAsyncFaviconKeys.removeAll()
	}

	func openInlineURLBar() {
		finishDrag()
		delegate?.sidebarOpenInlineURLBar()
	}

	func removePinnedItem(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarRemovePinnedItem(itemID)
	}

	func removeFavoriteItem(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarRemoveFavoriteItem(itemID)
	}

	func copyItemLink(_ itemID: UUID) {
		delegate?.sidebarCopyItemLink(itemID)
	}

	func copyItemLinkAsMarkdown(_ itemID: UUID) {
		delegate?.sidebarCopyItemLinkAsMarkdown(itemID)
	}

	func copyFolderLinks(_ folderID: UUID) {
		delegate?.sidebarCopyFolderLinks(folderID)
	}

	func copyFolderLinksAsMarkdown(_ folderID: UUID) {
		delegate?.sidebarCopyFolderLinksAsMarkdown(folderID)
	}

	func newTabInFolder(_ folderID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarNewTabInFolder(folderID)
	}

	@Published var hiddenSpaceHeaderIDs: Set<UUID> = []

	func isSpaceHeaderHidden(_ spaceID: UUID) -> Bool {
		hiddenSpaceHeaderIDs.contains(spaceID)
	}

	func toggleSpaceHeaderHidden(_ spaceID: UUID) {
		if hiddenSpaceHeaderIDs.contains(spaceID) {
			hiddenSpaceHeaderIDs.remove(spaceID)
		} else {
			hiddenSpaceHeaderIDs.insert(spaceID)
		}
		delegate?.sidebarToggleSpaceHeaderHidden(spaceID)
	}

	func hasOtherTodayTabs(_ itemID: UUID) -> Bool {
		let todayTabs = snapshot.todayNodes.filter { $0.kind == .tab }
		let keepGroupID = todayTabs.first(where: { $0.id == itemID })?.splitGroupID
		return todayTabs.contains {
			$0.id != itemID && (keepGroupID == nil || $0.splitGroupID != keepGroupID)
		}
	}

	func hasTodayTabsAbove(_ itemID: UUID) -> Bool {
		let todayTabs = snapshot.todayNodes.filter { $0.kind == .tab }
		guard let clickedIndex = todayTabs.firstIndex(where: { $0.id == itemID }) else { return false }
		let groupID = todayTabs[clickedIndex].splitGroupID
		let anchorIndex = groupID.flatMap { gid in todayTabs.firstIndex(where: { $0.splitGroupID == gid }) } ?? clickedIndex
		return anchorIndex > 0
	}

	func archiveTabsAbove(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarArchiveTabsAbove(itemID)
	}

	func archiveOtherTabs(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarArchiveOtherTabs(itemID)
	}

	func updateItemIcon(_ itemID: UUID, iconName: String?) {
		finishDrag()
		delegate?.sidebarUpdateItemIcon(itemID, iconName: iconName)
	}

	func setAnchorURL(_ itemID: UUID, anchorURL: String) {
		finishDrag()
		delegate?.sidebarSetAnchorURL(itemID, anchorURL: anchorURL)
	}

	func requestEditPinnedURL(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarRequestEditPinnedURL(itemID)
	}

	func duplicateItem(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarDuplicateItem(itemID)
	}

	func openInSplitView(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarOpenInSplitView(itemID)
	}

	func openInPeek(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarOpenInPeek(itemID)
	}

	func moveItem(_ itemID: UUID, toSpace spaceID: UUID, section: SidebarSection, parentFolderID: UUID? = nil) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarMoveItem(itemID, toSpace: spaceID, section: section, parentFolderID: parentFolderID)
	}

	func moveFavorite(_ itemID: UUID, toProfile profileID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarMoveFavorite(itemID, toProfile: profileID)
	}

	func turnFolderIntoSpace(_ folderID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarTurnFolderIntoSpace(folderID)
	}

	func exportSpaceIntoFolder(_ sourceSpaceID: UUID, targetSpaceID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarExportSpaceIntoFolder(sourceSpaceID, targetSpaceID: targetSpaceID)
	}

	func createNestedFolderAndRename(parentFolderID: UUID) {
		finishDrag()
		dismissFolderPreview()
		if let createdID = delegate?.sidebarCreateFolderReturningID(
			title: "New Folder",
			spaceID: snapshot.activeSpaceID,
			parentFolderID: parentFolderID
		) {
			pendingRenameItemID = createdID
		}
	}

	func archiveTabsBelow(_ itemID: UUID) {
		finishDrag()
		dismissFolderPreview()
		delegate?.sidebarArchiveTabsBelow(itemID)
	}

	func restoreWebFocus() {
		delegate?.sidebarRestoreWebFocus()
	}

	func hasTodayTabsBelow(_ itemID: UUID) -> Bool {
		let orderedTodayTabs = visibleTodayNodes.filter { $0.kind == .tab }
		guard let clickedIndex = orderedTodayTabs.firstIndex(where: { $0.id == itemID }) else {
			return false
		}
		let clickedGroupID = orderedTodayTabs[clickedIndex].splitGroupID
		let anchorIndex: Int
		if let clickedGroupID {
			anchorIndex = orderedTodayTabs.lastIndex(where: { $0.splitGroupID == clickedGroupID }) ?? clickedIndex
		} else {
			anchorIndex = clickedIndex
		}
		return anchorIndex + 1 < orderedTodayTabs.count
	}

	func sameProfileSpaces(for spaceID: UUID? = nil) -> [SidebarSpaceItem] {
		if spaceID == nil || spaceID == snapshot.activeSpaceID {
			return cachedSameProfileSpaces
		}
		let targetProfileID = snapshot.spaces.first(where: { $0.id == spaceID })?.profileID
			?? snapshot.activeProfile?.id
		guard let targetProfileID else { return [] }
		return snapshot.spaces.filter { $0.profileID == targetProfileID }
	}

	func sameProfileOtherSpaces(for spaceID: UUID? = nil) -> [SidebarSpaceItem] {
		if spaceID == nil || spaceID == snapshot.activeSpaceID {
			return cachedOtherSameProfileSpaces
		}
		let referenceSpaceID = spaceID
		let targetProfileID = snapshot.spaces.first(where: { $0.id == referenceSpaceID })?.profileID
			?? snapshot.activeProfile?.id
		guard let targetProfileID else { return [] }
		return snapshot.spaces.filter { $0.profileID == targetProfileID && $0.id != referenceSpaceID }
	}

	func availableMoveTargetFolders(excluding itemID: UUID, isFolder: Bool = false) -> [SidebarMoveFolderTarget] {
		let currentParentID = cachedParentFolderIDByItemID[itemID]
		if !isFolder {
			return cachedPinnedFolders.filter { $0.id != itemID && $0.id != currentParentID }
		}
		return cachedPinnedFolders.filter { candidate in
			candidate.id != itemID
				&& candidate.id != currentParentID
				&& !isAncestor(itemID, of: candidate.id)
		}
	}

	private func isAncestor(_ ancestorID: UUID, of candidateID: UUID) -> Bool {
		var current = cachedParentFolderIDByItemID[candidateID]
		var steps = 0
		while let parentID = current, steps < 64 {
			if parentID == ancestorID { return true }
			current = cachedParentFolderIDByItemID[parentID]
			steps += 1
		}
		return false
	}

	func isItemNestedInFolder(_ itemID: UUID) -> Bool {
		cachedParentFolderIDByItemID[itemID] != nil
	}

	func canOpenInSplitView(_ itemID: UUID) -> Bool {
		guard let item = snapshot.workspaceItems.first(where: { $0.id == itemID }),
		      item.kind == .tab,
		      item.section != .favorite else {
			return false
		}
		if let activeID = snapshot.activeItemID, activeID == itemID {
			return snapshot.canCreateSplit
		}
		if let activeID = snapshot.activeItemID,
		   let activeItem = snapshot.workspaceItems.first(where: { $0.id == activeID }),
		   activeItem.section != .favorite {
			if let groupID = activeItem.splitGroupID {
				if item.splitGroupID == groupID { return false }
				let count = snapshot.workspaceItems.reduce(0) { $0 + ($1.splitGroupID == groupID ? 1 : 0) }
				return count < SplitGroupRecord.maxPaneCount
			}
			return true
		}
		return true
	}

	func folderHasLinks(_ folderID: UUID) -> Bool {
		cachedFolderIDsWithLinks.contains(folderID)
	}

	private func rebuildMenuCaches(for snapshot: SidebarSnapshot) {
		var folders: [SidebarMoveFolderTarget] = []
		var parentByID: [UUID: UUID] = [:]
		var foldersWithLinks: Set<UUID> = []

		for item in snapshot.workspaceItems {
			if let parentID = item.parentFolderID {
				parentByID[item.id] = parentID
			}
			if item.kind == .folder
				&& item.section == .pinned
				&& (snapshot.activeSpaceID == nil || item.spaceID == snapshot.activeSpaceID) {
				folders.append(SidebarMoveFolderTarget(id: item.id, title: item.displayTitle))
			}
		}

		for item in snapshot.workspaceItems where item.kind == .tab {
			let raw = (item.effectiveURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			guard !raw.isEmpty, raw.lowercased() != "about:blank" else { continue }
			var currentParent = item.parentFolderID
			var steps = 0
			while let folderID = currentParent, steps < 64 {
				foldersWithLinks.insert(folderID)
				currentParent = parentByID[folderID]
				steps += 1
			}
		}

		cachedPinnedFolders = folders
		cachedParentFolderIDByItemID = parentByID
		cachedFolderIDsWithLinks = foldersWithLinks
		if let activeSpaceID = snapshot.activeSpaceID,
		   let activeProfileID = snapshot.activeProfile?.id ?? snapshot.activeSpace?.profileID {
			cachedSameProfileSpaces = snapshot.spaces.filter {
				$0.profileID == activeProfileID
			}
			cachedOtherSameProfileSpaces = cachedSameProfileSpaces.filter {
				$0.id != activeSpaceID
			}
		} else {
			cachedSameProfileSpaces = []
			cachedOtherSameProfileSpaces = []
		}
	}

	// MARK: - Collapsed Folder Hover Preview

	func updateFolderRowFrames(_ frames: [UUID: CGRect]) {
		folderRowFramesInSidebar = frames
		if let preview = hoveredFolderPreview {
			if let frame = frames[preview.folderID] {
				let updatedY = frame.midY
				if abs(updatedY - preview.rowMidYFromTop) > 0.5 {
					let folderID = preview.folderID
					DispatchQueue.main.async { [weak self] in
						guard let self,
						      let current = self.hoveredFolderPreview,
						      current.folderID == folderID,
						      let latestFrame = self.folderRowFramesInSidebar[folderID] else {
							return
						}
						let latestY = latestFrame.midY
						guard abs(latestY - current.rowMidYFromTop) > 0.5 else { return }
						let updated = FolderHoverPreviewAnchor(folderID: folderID, rowMidYFromTop: latestY)
						self.hoveredFolderPreview = updated
						self.onFolderPreviewChanged?(updated)
					}
				}
			} else {
				let folderID = preview.folderID
				DispatchQueue.main.async { [weak self] in
					guard let self,
					      self.hoveredFolderPreview?.folderID == folderID,
					      self.folderRowFramesInSidebar[folderID] == nil else {
						return
					}
					self.dismissFolderPreview(restoreFocus: false)
				}
			}
		}
	}

	func updateFavoriteTileFrames(_ frames: [UUID: CGRect]) {
		favoriteTileFramesInSidebar = frames
	}

	func updateSpaceHeaderFrame(_ frame: CGRect?) {
		guard spaceHeaderFrameInSidebar != frame else { return }
		spaceHeaderFrameInSidebar = frame
		onSpaceHeaderFrameChanged?(frame)
	}

	func updateSpaceSwitcherButtonFrames(_ frames: [UUID: CGRect]) {
		spaceSwitcherButtonFramesInSidebar = frames
	}

	func updateTabListScrollOffset(_ minY: CGFloat?) {
		guard let minY else { return }
		tabListScrollOffsetY = max(0, -minY)
	}

	func folderRowMidY(for folderID: UUID) -> CGFloat? {
		folderRowFramesInSidebar[folderID]?.midY
	}

	func setContextMenuOpen(_ open: Bool) {
		isContextMenuOpen = open
		if open {
			dismissFolderPreview(restoreFocus: false)
		}
	}

	func folderRowHoverChanged(folderID: UUID, isCollapsed: Bool, hovered: Bool, rowMidYFromTop: CGFloat? = nil) {
		if hovered {
			guard isCollapsed,
			      !isContextMenuOpen,
			      !hasActiveDrag,
			      !isCreatingSpace,
			      !isLibraryPresented else {
				return
			}
			hoveredFolderRowID = folderID
			previewDismissTimer?.invalidate()
			previewDismissTimer = nil
			let resolvedY = folderRowMidY(for: folderID) ?? rowMidYFromTop ?? 220
			let anchor = FolderHoverPreviewAnchor(folderID: folderID, rowMidYFromTop: resolvedY)
			if hoveredFolderPreview?.folderID == folderID {
				pendingPreviewFolderID = nil
				previewOpenTimer?.invalidate()
				previewOpenTimer = nil
				hoveredFolderPreview = anchor
				onFolderPreviewChanged?(anchor)
				return
			}
			// Require a deliberate initial dwell (380ms) so sweeping across folders never flashes
			// popups, and a crisp shorter switch dwell (160ms) when another preview is already open.
			if pendingPreviewFolderID == folderID && previewOpenTimer != nil {
				return
			}
			let dwellDelay = hoveredFolderPreview == nil ? folderPreviewOpenDelay : folderPreviewSwitchDelay
			pendingPreviewFolderID = folderID
			previewOpenTimer?.invalidate()
			let timer = Timer(timeInterval: dwellDelay, repeats: false) { [weak self] _ in
				guard let self,
				      self.pendingPreviewFolderID == folderID,
				      self.hoveredFolderRowID == folderID,
				      !self.isContextMenuOpen,
				      !self.hasActiveDrag,
				      !self.isCreatingSpace,
				      !self.isLibraryPresented,
				      let folder = self.node(for: folderID),
				      folder.kind == .folder,
				      folder.isCollapsed else { return }
				self.pendingPreviewFolderID = nil
				self.previewOpenTimer = nil
				let latestY = self.folderRowMidY(for: folderID) ?? anchor.rowMidYFromTop
				let latestAnchor = FolderHoverPreviewAnchor(folderID: folderID, rowMidYFromTop: latestY)
				self.hoveredFolderPreview = latestAnchor
				self.onFolderPreviewChanged?(latestAnchor)
			}
			RunLoop.main.add(timer, forMode: .common)
			previewOpenTimer = timer
		} else {
			if hoveredFolderRowID == folderID {
				hoveredFolderRowID = nil
			}
			if pendingPreviewFolderID == folderID {
				pendingPreviewFolderID = nil
				previewOpenTimer?.invalidate()
				previewOpenTimer = nil
			}
			scheduleFolderPreviewDismissIfNeeded()
		}
	}

	func presentFolderPreviewImmediately(folderID: UUID, rowMidYFromTop: CGFloat? = nil) {
		guard !isContextMenuOpen,
		      let folder = node(for: folderID),
		      folder.kind == .folder,
		      folder.isCollapsed else { return }
		previewOpenTimer?.invalidate()
		previewOpenTimer = nil
		previewDismissTimer?.invalidate()
		previewDismissTimer = nil
		let resolvedY = folderRowMidY(for: folderID) ?? rowMidYFromTop ?? 220
		let anchor = FolderHoverPreviewAnchor(folderID: folderID, rowMidYFromTop: resolvedY)
		hoveredFolderPreview = anchor
		onFolderPreviewChanged?(anchor)
	}

	func folderPreviewCardHoverChanged(_ hovered: Bool) {
		isPointerInPreviewCard = hovered
		if hovered {
			isPointerInFolderPreviewBridge = false
			previewDismissTimer?.invalidate()
			previewDismissTimer = nil
		} else {
			scheduleFolderPreviewDismissIfNeeded()
		}
	}

	func folderPreviewBridgeHoverChanged(_ insideBridge: Bool) {
		isPointerInFolderPreviewBridge = insideBridge
		if insideBridge {
			previewDismissTimer?.invalidate()
			previewDismissTimer = nil
		} else {
			scheduleFolderPreviewDismissIfNeeded()
		}
	}

	func folderPreviewSearchFocusChanged(_ focused: Bool) {
		isFolderPreviewSearchFocused = focused
		if focused {
			previewDismissTimer?.invalidate()
			previewDismissTimer = nil
		} else {
			scheduleFolderPreviewDismissIfNeeded()
		}
	}

	func dismissFolderPreview(restoreFocus: Bool = false) {
		previewOpenTimer?.invalidate()
		previewOpenTimer = nil
		previewDismissTimer?.invalidate()
		previewDismissTimer = nil
		pendingPreviewFolderID = nil
		hoveredFolderRowID = nil
		isPointerInPreviewCard = false
		isPointerInFolderPreviewBridge = false
		isFolderPreviewSearchFocused = false
		lastFolderPreviewDismissShouldRestoreFocus = restoreFocus
		if hoveredFolderPreview != nil {
			hoveredFolderPreview = nil
			onFolderPreviewChanged?(nil)
		}
	}

	private func scheduleFolderPreviewDismissIfNeeded() {
		guard hoveredFolderPreview != nil else { return }
		guard hoveredFolderRowID == nil
			&& !isPointerInPreviewCard
			&& !isPointerInFolderPreviewBridge
			&& !isFolderPreviewSearchFocused else { return }
		previewDismissTimer?.invalidate()
		let timer = Timer(timeInterval: folderPreviewDismissDelay, repeats: false) { [weak self] _ in
			guard let self,
			      self.hoveredFolderRowID == nil,
			      !self.isPointerInPreviewCard,
			      !self.isPointerInFolderPreviewBridge,
			      !self.isFolderPreviewSearchFocused else { return }
			self.previewDismissTimer = nil
			self.dismissFolderPreview(restoreFocus: true)
		}
		RunLoop.main.add(timer, forMode: .common)
		previewDismissTimer = timer
	}

	func addToSplit(_ itemID: UUID, with targetItemID: UUID) {
		finishDrag()
		delegate?.sidebarAddToSplit(itemID, with: targetItemID)
	}

	func removeFromSplit(_ itemID: UUID) {
		finishDrag()
		delegate?.sidebarRemoveFromSplit(itemID)
	}

	func unsplitGroup(_ groupID: UUID) {
		finishDrag()
		delegate?.sidebarUnsplitGroup(groupID)
	}

	func splitOrientation(for groupID: UUID) -> SplitOrientation {
		snapshot.splitOrientationsByGroupID[groupID] ?? .horizontal
	}

	func toggleSplitOrientation(_ groupID: UUID) {
		finishDrag()
		delegate?.sidebarToggleSplitOrientation(groupID)
	}

	func splitMemberCount(for groupID: UUID) -> Int {
		var count = 0
		func countIn(_ nodes: [SidebarTreeNode]) {
			for node in nodes {
				if node.splitGroupID == groupID { count += 1 }
				if !node.children.isEmpty { countIn(node.children) }
			}
		}
		countIn(snapshot.pinnedNodes)
		countIn(snapshot.todayNodes)
		return count
	}

	func configurePreferences(_ preferences: BrowserPreferences) {
		self.preferences = preferences
		isHydratingLibraryTab = true
		selectedLibraryTab = resolvedPersistedLibraryTab()
		isHydratingLibraryTab = false
	}

	func resolvedPersistedLibraryTab() -> SidebarLibraryTab {
		if let raw = preferences?.selectedLibraryTabRawValue,
		   let parsed = SidebarLibraryTab(rawValue: raw),
		   parsed.isRailTab {
			return parsed
		}
		return .downloads
	}

	var quickStackItems: [LibraryQuickStackItem] {
		LibraryQuickStackItem.combineForQuickStack(
			downloads: snapshot.stackDownloads,
			desktopMedia: recentDesktopMediaItems,
			dismissedPaths: dismissedLocalMediaPaths,
			limit: 4
		)
	}

	func setRecentDesktopMediaForTesting(_ items: [LocalMediaItem]) {
		recentDesktopMediaItems = items
		libraryMediaItems = items.filter { item in
			let normalized = (item.filePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath
			return !dismissedLocalMediaPaths.contains(normalized)
		}
		if quickStackItems.isEmpty && isLibraryHoverStackPresented {
			dismissLibraryHoverStack()
		}
	}

	func hideLibraryMediaItem(filePath: String) {
		dismissLocalMediaFromStack(filePath: filePath)
	}

	func dismissLocalMediaFromStack(filePath: String) {
		let normalized = (filePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath
		guard !normalized.isEmpty else { return }
		dismissedLocalMediaPaths.insert(normalized)
		LibraryMediaHideStore.shared.hide(filePath: normalized)
		libraryMediaItems.removeAll { item in
			let itemPath = (item.filePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath
			return itemPath == normalized
		}
		if quickStackItems.isEmpty && isLibraryHoverStackPresented {
			dismissLibraryHoverStack()
		}
	}

	func refreshLocalMedia(includeDownloadsDirectory: Bool = false) {
		LocalMediaScanner.scanAsync(includeDownloadsDirectory: includeDownloadsDirectory) { [weak self] items in
			guard let self else { return }
			let visibleLibraryItems = items.filter { item in
				let normalized = (item.filePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath
				return !self.dismissedLocalMediaPaths.contains(normalized)
			}
			if includeDownloadsDirectory {
				self.libraryMediaItems = visibleLibraryItems
				let desktopPrefix = LocalMediaScanner.defaultDesktopDirectory().map {
					($0.path as NSString).standardizingPath
				}
				if let desktopPrefix {
					self.recentDesktopMediaItems = items.filter { $0.filePath.hasPrefix(desktopPrefix) }
				}
			} else {
				self.recentDesktopMediaItems = items
				if self.libraryMediaItems.isEmpty {
					self.libraryMediaItems = visibleLibraryItems
				}
			}
			if self.isPointerOverLibraryButton
				&& !self.isLibraryPresented
				&& !self.isCreatingSpace
				&& !self.hasActiveDrag
				&& !self.quickStackItems.isEmpty
				&& !self.isLibraryHoverStackPresented {
				self.isLibraryHoverStackPresented = true
			}
		}
	}

	func openLibrary(tab: SidebarLibraryTab? = nil) {
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if let tab {
			selectedLibraryTab = tab
		} else if !selectedLibraryTab.isRailTab {
			selectedLibraryTab = resolvedPersistedLibraryTab()
		}
		isLibraryPresented = true
		refreshLibraryDataIfNeeded()
	}

	func refreshLibraryDataIfNeeded() {
		guard !isRefreshingLibraryData else { return }
		isRefreshingLibraryData = true
		defer { isRefreshingLibraryData = false }
		delegate?.sidebarRefreshLibraryData()
	}

	func closeLibrary() {
		dismissLibraryHoverStack()
		if isLibraryPresented {
			isLibraryPresented = false
		}
	}

	func toggleLibrary(defaultTab: SidebarLibraryTab? = nil) {
		if isLibraryPresented {
			closeLibrary()
		} else {
			openLibrary(tab: defaultTab)
		}
	}

	func spaceCardPreviews() -> [SpaceCardPreviewData] {
		if let provider = delegate as? SidebarSpacesDataProvider {
			return provider.allSpaceCardPreviews()
		}
		return snapshot.spaces.map { space in
			let isActive = space.id == snapshot.activeSpaceID
			return SpaceCardPreviewData(
				space: space,
				activeItemID: isActive ? snapshot.activeItemID : nil,
				pinnedNodes: isActive ? snapshot.pinnedNodes : [],
				todayNodes: isActive ? snapshot.todayNodes : []
			)
		}
	}

	// MARK: - Library Button Hover Downloads Stack

	static func shouldShowLibraryButtonTooltip(
		isHovered: Bool,
		isHoverStackPresented: Bool,
		hasQuickStackItems: Bool,
		isCreatingSpace: Bool
	) -> Bool {
		guard isHovered, !isCreatingSpace else { return false }
		return !isHoverStackPresented && !hasQuickStackItems
	}

	func libraryButtonHoverChanged(_ hovered: Bool) {
		isPointerOverLibraryButton = hovered
		if hovered {
			libraryHoverDismissTimer?.invalidate()
			libraryHoverDismissTimer = nil
			guard !isLibraryPresented,
			      !isCreatingSpace,
			      !hasActiveDrag,
			      !quickStackItems.isEmpty else {
				return
			}
			if !isLibraryHoverStackPresented {
				isLibraryHoverStackPresented = true
			}
		} else {
			scheduleLibraryHoverDismissIfNeeded()
		}
	}

	func libraryHoverStackHoverChanged(_ hovered: Bool) {
		isPointerOverLibraryHoverStack = hovered
		if hovered {
			libraryHoverDismissTimer?.invalidate()
			libraryHoverDismissTimer = nil
		} else {
			scheduleLibraryHoverDismissIfNeeded()
		}
	}

	func dismissLibraryHoverStack() {
		libraryHoverDismissTimer?.invalidate()
		libraryHoverDismissTimer = nil
		isPointerOverLibraryButton = false
		isPointerOverLibraryHoverStack = false
		if isLibraryHoverStackPresented {
			isLibraryHoverStackPresented = false
		}
	}

	private func scheduleLibraryHoverDismissIfNeeded() {
		guard isLibraryHoverStackPresented else { return }
		guard !isPointerOverLibraryButton && !isPointerOverLibraryHoverStack else { return }
		libraryHoverDismissTimer?.invalidate()
		let delay = libraryHoverDismissDelay
		guard delay > 0 else {
			libraryHoverDismissTimer = nil
			isLibraryHoverStackPresented = false
			return
		}
		let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
			guard let self,
			      !self.isPointerOverLibraryButton,
			      !self.isPointerOverLibraryHoverStack else { return }
			self.libraryHoverDismissTimer = nil
			self.isLibraryHoverStackPresented = false
		}
		RunLoop.main.add(timer, forMode: .common)
		libraryHoverDismissTimer = timer
	}

	func dismissAllPopovers() {
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isLibraryPresented {
			isLibraryPresented = false
		}
		if isSiteControlsPresented {
			isSiteControlsPresented = false
		}
		popoverDismissToken &+= 1
	}

	func requestEditActiveSpaceTheme() {
		guard snapshot.activeSpace != nil else { return }
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isLibraryPresented {
			isLibraryPresented = false
		}
		editThemeRequestToken &+= 1
	}

	func requestRenameActiveSpace() {
		guard let activeSpace = snapshot.activeSpace else { return }
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isCreatingSpace {
			cancelCreateSpace()
		}
		if isLibraryPresented {
			isLibraryPresented = false
		}
		pendingRenameSpaceID = activeSpace.id
		renameSpaceRequestToken &+= 1
	}

	func requestRenameSpace(_ spaceID: UUID) {
		guard snapshot.spaces.contains(where: { $0.id == spaceID }) else { return }
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if isPlusPopoverPresented {
			isPlusPopoverPresented = false
		}
		if isCreatingSpace {
			cancelCreateSpace()
		}
		if isLibraryPresented {
			isLibraryPresented = false
		}
		pendingRenameSpaceID = spaceID
		if snapshot.activeSpaceID == spaceID {
			renameSpaceRequestToken &+= 1
		} else {
			selectSpace(spaceID)
		}
	}

	func requestRevealActiveTab() {
		guard snapshot.activeItemID != nil else { return }
		dismissFolderPreview()
		dismissLibraryHoverStack()
		if isLibraryPresented {
			isLibraryPresented = false
		}
		revealActiveTabRequestToken &+= 1
	}

	static func finderItemProvider(for record: DownloadRecord) -> NSItemProvider? {
		guard let url = record.finderDragURL else { return nil }
		return NSItemProvider(contentsOf: url)
	}

	static func filteredDownloads(_ downloads: [DownloadRecord], matching query: String) -> [DownloadRecord] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return downloads }
		return downloads.filter { record in
			record.fileName.localizedCaseInsensitiveContains(trimmed)
				|| record.mimeType.localizedCaseInsensitiveContains(trimmed)
				|| record.targetPath.localizedCaseInsensitiveContains(trimmed)
				|| record.sourceURL.localizedCaseInsensitiveContains(trimmed)
		}
	}

	static func filteredArchives(_ archives: [ArchiveRecord], matching query: String) -> [ArchiveRecord] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return archives }
		return archives.filter { record in
			record.title.localizedCaseInsensitiveContains(trimmed)
				|| record.url.localizedCaseInsensitiveContains(trimmed)
		}
	}

	static func shouldShowDivider(
		pinnedNodes: [SidebarTreeNode],
		todayNodes: [SidebarTreeNode],
		hasActiveDrag: Bool
	) -> Bool {
		!pinnedNodes.isEmpty || !todayNodes.isEmpty || hasActiveDrag
	}

	static func shouldShowTidyButton(todayCount: Int) -> Bool {
		todayCount >= 6
	}

	static func todayTabCount(in nodes: [SidebarTreeNode]) -> Int {
		nodes.reduce(0) { partial, node in
			if node.kind == .tab {
				return partial + 1
			}
			return partial + todayTabCount(in: node.children)
		}
	}

	enum TodayClearMode: Equatable {
		case hidden
		case clearAll
		case clearUnselected
	}

	struct TodayClearPresentation: Equatable {
		let mode: TodayClearMode

		var showsButton: Bool { mode != .hidden }
		var showsArrow: Bool { mode == .clearAll }
		var buttonTitle: String { "Clear" }
		var symbolName: String? { showsArrow ? "arrow.down" : nil }

		var tooltipTitle: String {
			switch mode {
			case .hidden:
				return ""
			case .clearAll:
				return "Clear Today tabs"
			case .clearUnselected:
				return "Clear unselected Today tabs"
			}
		}

		func tooltipContent(preferences: BrowserPreferences = .shared) -> ArcTooltipContent? {
			guard showsButton else { return nil }
			return ArcTooltipContent.action(
				tooltipTitle,
				commandID: "clearTodayTabs",
				fallbackCommand: .clearTodayTabs,
				preferences: preferences
			)
		}
	}

	private static func flattenTabNodes(in nodes: [SidebarTreeNode]) -> [SidebarTreeNode] {
		var result: [SidebarTreeNode] = []
		for node in nodes {
			if node.kind == .tab {
				result.append(node)
			}
			if !node.children.isEmpty {
				result.append(contentsOf: flattenTabNodes(in: node.children))
			}
		}
		return result
	}

	static func todayClearMode(
		pinnedNodes: [SidebarTreeNode] = [],
		todayNodes: [SidebarTreeNode],
		activeItemID: UUID?,
		activeSelectedItemIDs: Set<UUID> = []
	) -> TodayClearMode {
		let todayTabs = flattenTabNodes(in: todayNodes)
		guard !todayTabs.isEmpty else { return .hidden }

		var selectedIDs = activeSelectedItemIDs
		if let activeItemID {
			selectedIDs.insert(activeItemID)
		}
		if !selectedIDs.isEmpty {
			let allTabs = flattenTabNodes(in: pinnedNodes) + todayTabs
			let activeSplitGroupIDs = Set(
				allTabs.compactMap { node in
					selectedIDs.contains(node.id) ? node.splitGroupID : nil
				}
			)
			if !activeSplitGroupIDs.isEmpty {
				for node in allTabs {
					if let gid = node.splitGroupID, activeSplitGroupIDs.contains(gid) {
						selectedIDs.insert(node.id)
					}
				}
			}
		}

		let todayTabIDs = Set(todayTabs.map(\.id))
		let selectedTodayIDs = todayTabIDs.intersection(selectedIDs)
		if selectedTodayIDs.isEmpty {
			return .clearAll
		}
		let unselectedTodayIDs = todayTabIDs.subtracting(selectedTodayIDs)
		return unselectedTodayIDs.isEmpty ? .clearAll : .clearUnselected
	}

	static func shouldShowURLBarTrailingButtons(
		isEmptyLocation: Bool,
		isSidebarHovered: Bool,
		isSiteControlsPresented: Bool,
		isInteractionActive: Bool = false,
		isCommandBarOpen: Bool = false
	) -> Bool {
		!isEmptyLocation && !isCommandBarOpen && (isSidebarHovered || isSiteControlsPresented || isInteractionActive)
	}

	func openAddExtensionPage() {
		extensionsState?.onOpenAddExtension?()
	}

	func openManageExtensionsPage() {
		extensionsState?.onOpenManageExtensions?()
	}

	static func shouldShowDividerClearButton(
		presentation: TodayClearPresentation,
		isSidebarHovered: Bool,
		isInteractionActive: Bool = false
	) -> Bool {
		presentation.showsButton && (isSidebarHovered || isInteractionActive)
	}

	static func todayClearPresentation(for snapshot: SidebarSnapshot) -> TodayClearPresentation {
		TodayClearPresentation(
			mode: todayClearMode(
				pinnedNodes: snapshot.pinnedNodes,
				todayNodes: snapshot.todayNodes,
				activeItemID: snapshot.activeItemID,
				activeSelectedItemIDs: snapshot.activeSelectedItemIDs
			)
		)
	}

	var todayClearPresentation: TodayClearPresentation {
		Self.todayClearPresentation(for: snapshot)
	}

	// MARK: - Drag and Drop

	@discardableResult
	func beginNativeDrag(_ itemID: UUID) -> UUID? {
		dismissFolderPreview()
		dismissLibraryHoverStack()
		setLandingHiddenItemID(nil)
		guard containsItem(itemID) else { return nil }
		let token = UUID()
		draggedItemID = itemID
		draggedItemKind = resolvedItemKind(for: itemID)
		draggedItemSection = resolvedItemSection(for: itemID)
		draggedItemSourceSpaceID = snapshot.activeSpaceID
		dragToken = token
		pendingDropToken = nil
		dropTarget = nil
		isDragInFavoritesHeader = false
		isDragInFavoritesGrid = false
		hasExitedFavoritesZoneDuringDrag = false
		isFavoritesZoneRevealed = false
		isDraggingOverStage = false
		clearSpaceSwitcherDragState()
		lastDragDidCommit = false
		return token
	}

	func beginDrag(_ itemID: UUID) -> NSItemProvider {
		let provider = NSItemProvider()
		guard let token = beginNativeDrag(itemID) else { return provider }
		let data = Data(token.uuidString.utf8)
		provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { completion in
			completion(data, nil)
			return nil
		}
		return provider
	}

	func markDragCommittedInCurrentSession(
		itemID: UUID? = nil,
		stageFallbackScreenRect: NSRect? = nil
	) {
		let committedItemID = itemID ?? draggedItemID
		lastDragDidCommit = true
		finishDrag()
		if let committedItemID {
			onDragCommitted?(
				SidebarCommittedDropEvent(
					itemID: committedItemID,
					kind: .stageSplit(fallbackScreenRect: stageFallbackScreenRect)
				)
			)
		}
	}

	func setDropTarget(_ target: SidebarDropTarget?) {
		if let target {
			if case .spaceSwitcher = target {
				// Keep space switcher hover state active.
			} else {
				clearSpaceSwitcherDragState()
			}
		}
		if let target {
			if isFavoritesDropTarget(target) {
				hasExitedFavoritesZoneDuringDrag = false
			} else {
				hasExitedFavoritesZoneDuringDrag = true
				// Keep an already-revealed empty Favorites drop zone open while hovering
				// a sidebar drop target so Space header and rows below never jump 120pt upward.
				favoritesZoneCollapseTimer?.invalidate()
				favoritesZoneCollapseTimer = nil
				isDragInFavoritesHeader = false
				isDragInFavoritesGrid = false
				if !favorites.isEmpty {
					collapseFavoritesZoneImmediately()
				}
			}
		}
		if dropTarget != target {
			let previousTarget = dropTarget
			dropTarget = target
			if let target, hasActiveDrag, !areEquivalentGapTargets(previousTarget, target) {
				triggerReorderHapticIfEnabled()
			}
		}
	}

	private func areEquivalentGapTargets(_ lhs: SidebarDropTarget?, _ rhs: SidebarDropTarget?) -> Bool {
		guard let lhs, let rhs, lhs != rhs else { return false }
		switch (lhs, rhs) {
		case (.after(let a), .before(let b)), (.before(let b), .after(let a)):
			return isImmediateSiblingPair(firstID: a, secondID: b)
		default:
			return false
		}
	}

	private func isImmediateSiblingPair(firstID: UUID, secondID: UUID) -> Bool {
		func scan(_ siblings: [SidebarTreeNode]) -> Bool {
			for index in siblings.indices {
				let current = siblings[index]
				if current.id == firstID {
					if current.kind == .folder && !current.isCollapsed && !current.children.isEmpty {
						return false
					}
					return index + 1 < siblings.count && siblings[index + 1].id == secondID
				}
				if !current.children.isEmpty && scan(current.children) {
					return true
				}
			}
			return false
		}
		return scan(snapshot.pinnedNodes) || scan(snapshot.todayNodes)
	}

	func spaceSwitcherFooterDragChanged(active: Bool) {
		if active {
			guard hasActiveDrag else { return }
			spaceSwitcherExitTimer?.invalidate()
			spaceSwitcherExitTimer = nil
			isDragInSpaceSwitcherFooter = true
			if !isDraggingOverSpaceSwitcher {
				isDraggingOverSpaceSwitcher = true
			}
			collapseFavoritesZoneImmediately()
			if let current = dropTarget {
				if case .spaceSwitcher = current {
					// Preserve current space button target.
				} else {
					dropTarget = nil
				}
			}
		} else {
			isDragInSpaceSwitcherFooter = false
			if springLoadHoveredSpaceID == nil {
				scheduleSpaceSwitcherExitIfNeeded()
			}
		}
	}

	func spaceSwitcherButtonDragEntered(spaceID: UUID) {
		guard let draggedItemID, hasActiveDrag else { return }
		spaceSwitcherExitTimer?.invalidate()
		spaceSwitcherExitTimer = nil
		if !isDraggingOverSpaceSwitcher {
			isDraggingOverSpaceSwitcher = true
		}
		collapseFavoritesZoneImmediately()
		let candidate = SidebarDropTarget.spaceSwitcher(spaceID)
		if canDrop(draggedItemID, at: candidate) {
			if dropTarget != candidate {
				dropTarget = candidate
			}
		} else if let current = dropTarget {
			if case .spaceSwitcher = current {
				dropTarget = nil
			}
		}
		guard springLoadHoveredSpaceID != spaceID else { return }
		springLoadHoveredSpaceID = spaceID
		spaceSpringLoadTimer?.invalidate()
		spaceSpringLoadTimer = nil
		guard snapshot.activeSpaceID != spaceID else { return }

		let delay = spaceSpringLoadDelay
		if delay <= 0 {
			triggerSpringLoadSpaceSwitch(spaceID)
			return
		}
		let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
			self?.triggerSpringLoadSpaceSwitch(spaceID)
		}
		RunLoop.main.add(timer, forMode: .common)
		spaceSpringLoadTimer = timer
	}

	func spaceSwitcherButtonDragExited(spaceID: UUID) {
		if springLoadHoveredSpaceID == spaceID {
			springLoadHoveredSpaceID = nil
			spaceSpringLoadTimer?.invalidate()
			spaceSpringLoadTimer = nil
		}
		clearDropTargetIfMatches { $0 == .spaceSwitcher(spaceID) }
		if !isDragInSpaceSwitcherFooter && springLoadHoveredSpaceID == nil {
			scheduleSpaceSwitcherExitIfNeeded()
		}
	}

	private func triggerSpringLoadSpaceSwitch(_ spaceID: UUID) {
		spaceSpringLoadTimer?.invalidate()
		spaceSpringLoadTimer = nil
		guard hasActiveDrag,
		      springLoadHoveredSpaceID == spaceID,
		      snapshot.activeSpaceID != spaceID else { return }
		triggerReorderHapticIfEnabled()
		selectSpace(spaceID)
	}

	private func scheduleSpaceSwitcherExitIfNeeded() {
		guard !isDragInSpaceSwitcherFooter && springLoadHoveredSpaceID == nil else { return }
		spaceSwitcherExitTimer?.invalidate()
		let delay = spaceSwitcherExitGraceDelay
		guard delay > 0 else {
			spaceSwitcherExitTimer = nil
			if isDraggingOverSpaceSwitcher {
				isDraggingOverSpaceSwitcher = false
			}
			return
		}
		let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
			guard let self,
			      !self.isDragInSpaceSwitcherFooter,
			      self.springLoadHoveredSpaceID == nil else { return }
			self.spaceSwitcherExitTimer = nil
			if self.isDraggingOverSpaceSwitcher {
				self.isDraggingOverSpaceSwitcher = false
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		spaceSwitcherExitTimer = timer
	}

	private func clearSpaceSwitcherDragState() {
		spaceSpringLoadTimer?.invalidate()
		spaceSpringLoadTimer = nil
		spaceSwitcherExitTimer?.invalidate()
		spaceSwitcherExitTimer = nil
		isDragInSpaceSwitcherFooter = false
		if springLoadHoveredSpaceID != nil {
			springLoadHoveredSpaceID = nil
		}
		if isDraggingOverSpaceSwitcher {
			isDraggingOverSpaceSwitcher = false
		}
	}

	func clearDropTargetIfMatches(_ predicate: (SidebarDropTarget) -> Bool) {
		if let current = dropTarget, predicate(current) {
			dropTarget = nil
			if isFavoritesZoneRevealed {
				scheduleFavoritesZoneCollapseIfNeeded()
			}
		}
	}

	func targetForFavoritesHeaderDrop() -> SidebarDropTarget? {
		guard let draggedItemID, isDraggedItemTab else { return nil }
		let remaining = favorites.filter { $0.id != draggedItemID }
		if let first = remaining.first {
			let candidate = SidebarDropTarget.before(first.id)
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}
		return targetForSectionEnd(.favorite)
	}

	func favoritesHeaderDragChanged(active: Bool) {
		if active {
			guard isDraggedItemTab else { return }
			clearSpaceSwitcherDragState()
			hasExitedFavoritesZoneDuringDrag = false
			isDragInFavoritesHeader = true
			favoritesZoneCollapseTimer?.invalidate()
			favoritesZoneCollapseTimer = nil
			if !isFavoritesZoneRevealed {
				isFavoritesZoneRevealed = true
			}
			if !isTargetingFavorites {
				dropTarget = targetForFavoritesHeaderDrop()
			}
		} else {
			isDragInFavoritesHeader = false
			scheduleFavoritesZoneCollapseIfNeeded()
		}
	}

	func revealEmptyFavoritesFromTopEdge() {
		guard favorites.isEmpty, isDraggedItemTab else { return }
		clearSpaceSwitcherDragState()
		hasExitedFavoritesZoneDuringDrag = false
		favoritesZoneCollapseTimer?.invalidate()
		favoritesZoneCollapseTimer = nil
		if !isFavoritesZoneRevealed {
			isFavoritesZoneRevealed = true
		}
		if !isTargetingFavorites {
			dropTarget = targetForFavoritesHeaderDrop()
		}
	}

	func favoritesGridDragUpdated(target: SidebarDropTarget?) {
		guard isDraggedItemTab else { return }
		clearSpaceSwitcherDragState()
		hasExitedFavoritesZoneDuringDrag = false
		isDragInFavoritesGrid = true
		favoritesZoneCollapseTimer?.invalidate()
		favoritesZoneCollapseTimer = nil
		if !isFavoritesZoneRevealed {
			isFavoritesZoneRevealed = true
		}
		if dropTarget != target {
			dropTarget = target
			if target != nil && hasActiveDrag {
				triggerReorderHapticIfEnabled()
			}
		}
	}

	private func triggerReorderHapticIfEnabled() {
		guard snapshot.hapticFeedbackOnReorder else { return }
		performHapticFeedback()
	}

	func favoritesGridDragExited() {
		isDragInFavoritesGrid = false
		scheduleFavoritesZoneCollapseIfNeeded()
	}

	private func collapseFavoritesZoneImmediately() {
		favoritesZoneCollapseTimer?.invalidate()
		favoritesZoneCollapseTimer = nil
		isDragInFavoritesHeader = false
		isDragInFavoritesGrid = false
		if isFavoritesZoneRevealed {
			isFavoritesZoneRevealed = false
		}
	}

	private func scheduleFavoritesZoneCollapseIfNeeded() {
		guard !isDragInFavoritesHeader && !isDragInFavoritesGrid else { return }
		if let target = dropTarget, !isFavoritesDropTarget(target) {
			return
		}
		favoritesZoneCollapseTimer?.invalidate()
		let timer = Timer(timeInterval: max(0.01, favoritesZoneCollapseDelay), repeats: false) { [weak self] _ in
			guard let self,
			      !self.isDragInFavoritesHeader,
			      !self.isDragInFavoritesGrid else { return }
			if let target = self.dropTarget, !self.isFavoritesDropTarget(target) {
				self.favoritesZoneCollapseTimer = nil
				return
			}
			self.favoritesZoneCollapseTimer = nil
			if self.isFavoritesZoneRevealed {
				self.isFavoritesZoneRevealed = false
			}
			if self.isTargetingFavorites {
				self.dropTarget = nil
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		favoritesZoneCollapseTimer = timer
	}

	func canDrop(_ draggedID: UUID, at target: SidebarDropTarget) -> Bool {
		guard isTrackedDragItemPresent(draggedID) else { return false }
		let draggedNode = node(for: draggedID)
		let draggedKind = resolvedItemKind(for: draggedID) ?? .tab
		let draggedSection = resolvedItemSection(for: draggedID)

		switch target {
		case .before(let targetID), .after(let targetID):
			guard targetID != draggedID else { return false }
			if draggedKind == .folder {
				guard draggedSection == .pinned,
				      let targetNode = node(for: targetID),
				      targetNode.section == .pinned else { return false }
				return !isDescendant(targetID, of: draggedID)
			}
			return containsItem(targetID)
		case .splitWith(let targetID):
			return canSplit(
				draggedID,
				with: targetID,
				draggedKind: draggedKind,
				draggedSection: draggedSection,
				draggedNode: draggedNode
			)
		case .splitAt(let targetID, let slotIndex):
			guard slotIndex >= 0 else { return false }
			return canSplit(
				draggedID,
				with: targetID,
				draggedKind: draggedKind,
				draggedSection: draggedSection,
				draggedNode: draggedNode
			)
		case .intoFolder(let folderID):
			guard folderID != draggedID,
			      let folder = node(for: folderID),
			      folder.kind == .folder,
			      folder.section == .pinned else { return false }
			if draggedKind == .folder {
				guard draggedSection == .pinned else { return false }
				return !isDescendant(folderID, of: draggedID)
			}
			return true
		case .spaceHeader:
			guard snapshot.activeSpaceID != nil else { return false }
			if draggedKind == .folder {
				return draggedSection == .pinned
			}
			return true
		case .spaceSwitcher(let targetSpaceID):
			guard snapshot.spaces.contains(where: { $0.id == targetSpaceID }) else { return false }
			if draggedKind == .folder {
				return draggedSection == .pinned
			}
			return true
		case .endOfSection(let section, let parentFolderID):
			if draggedKind == .folder {
				guard draggedSection == .pinned, section == .pinned else { return false }
				if let parentFolderID {
					guard let folder = node(for: parentFolderID), folder.kind == .folder else { return false }
					return parentFolderID != draggedID && !isDescendant(parentFolderID, of: draggedID)
				}
			}
			if let parentFolderID {
				guard let folder = node(for: parentFolderID), folder.kind == .folder, folder.section == section else { return false }
			}
			return true
		case .end:
			return draggedKind == .tab || (draggedSection == .pinned && snapshot.pinnedNodes.isEmpty)
		}
	}

	func target(relativeTo itemID: UUID?, lowerHalf: Bool) -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag else { return nil }
		guard let itemID else {
			return canDrop(draggedItemID, at: .end) ? .end : nil
		}
		let sequenceIDs = (snapshot.favorites.map(\.id) + visiblePinnedNodes.map(\.id) + visibleTodayNodes.map(\.id))
			.filter { $0 != draggedItemID }
		guard let index = sequenceIDs.firstIndex(of: itemID) else { return nil }
		let candidate: SidebarDropTarget
		if !lowerHalf {
			candidate = .before(itemID)
		} else {
			candidate = index + 1 < sequenceIDs.count ? .before(sequenceIDs[index + 1]) : .end
		}
		return canDrop(draggedItemID, at: candidate) ? candidate : nil
	}

	func target(for itemID: UUID, verticalFraction: CGFloat) -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag else { return nil }
		guard itemID != draggedItemID else { return nil }

		if favorite(for: itemID) != nil {
			let candidate: SidebarDropTarget = verticalFraction < 0.5 ? .before(itemID) : .after(itemID)
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}

		if let targetNode = node(for: itemID) {
			let candidate: SidebarDropTarget
			if targetNode.kind == .folder {
				if verticalFraction < 0.25 {
					candidate = .before(itemID)
				} else if verticalFraction <= 0.75 {
					candidate = .intoFolder(itemID)
				} else if !targetNode.isCollapsed, let firstChild = targetNode.children.first {
					candidate = .before(firstChild.id)
				} else {
					candidate = .after(itemID)
				}
			} else {
				if verticalFraction < 0.38 {
					candidate = .before(itemID)
				} else if verticalFraction <= 0.62, canDrop(draggedItemID, at: .splitWith(itemID)) {
					candidate = .splitWith(itemID)
				} else if verticalFraction > 0.62 {
					candidate = .after(itemID)
				} else {
					candidate = verticalFraction < 0.5 ? .before(itemID) : .after(itemID)
				}
			}
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}

		let candidate: SidebarDropTarget = verticalFraction < 0.5 ? .before(itemID) : .after(itemID)
		return canDrop(draggedItemID, at: candidate) ? candidate : nil
	}

	func target(for itemID: UUID, verticalFraction: CGFloat, horizontalFraction: CGFloat) -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag else { return nil }
		guard itemID != draggedItemID else { return nil }

		if favorite(for: itemID) != nil {
			return target(for: itemID, verticalFraction: verticalFraction)
		}

		if let targetNode = node(for: itemID) {
			if targetNode.kind == .folder {
				return target(for: itemID, verticalFraction: verticalFraction)
			}
			let clampedX = min(1, max(0, horizontalFraction))
			let clampedY = min(1, max(0, verticalFraction))
			let candidate: SidebarDropTarget
			if clampedX >= 0.50 {
				if clampedY < 0.18 {
					candidate = .before(itemID)
				} else if clampedY > 0.82 {
					candidate = .after(itemID)
				} else if canDrop(draggedItemID, at: .splitWith(itemID)) {
					candidate = .splitWith(itemID)
				} else {
					candidate = clampedY < 0.5 ? .before(itemID) : .after(itemID)
				}
			} else {
				candidate = clampedY < 0.5 ? .before(itemID) : .after(itemID)
			}
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}

		let candidate: SidebarDropTarget = verticalFraction < 0.5 ? .before(itemID) : .after(itemID)
		return canDrop(draggedItemID, at: candidate) ? candidate : nil
	}

	func targetForSplitRow(
		nodes: [SidebarTreeNode],
		verticalFraction: CGFloat,
		horizontalFraction: CGFloat
	) -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag,
		      let first = nodes.first,
		      let last = nodes.last else { return nil }
		let clampedY = min(1, max(0, verticalFraction))
		let clampedX = min(1, max(0, horizontalFraction))
		if clampedY < 0.25 {
			let candidate = SidebarDropTarget.before(first.id)
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}
		if clampedY > 0.75 {
			let candidate = SidebarDropTarget.after(last.id)
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}
		let slotCount = nodes.count + 1
		let slotIndex = max(0, min(nodes.count, Int(floor(clampedX * CGFloat(slotCount)))))
		let splitCandidate = SidebarDropTarget.splitAt(targetID: first.id, slotIndex: slotIndex)
		if canDrop(draggedItemID, at: splitCandidate) {
			return splitCandidate
		}
		let fallback: SidebarDropTarget = clampedY < 0.5 ? .before(first.id) : .after(last.id)
		return canDrop(draggedItemID, at: fallback) ? fallback : nil
	}

	private func canSplit(
		_ draggedID: UUID,
		with targetID: UUID,
		draggedKind: SidebarItemKind,
		draggedSection: SidebarSection?,
		draggedNode: SidebarTreeNode?
	) -> Bool {
		guard draggedKind == .tab,
		      targetID != draggedID,
		      draggedSection != .favorite,
		      favorite(for: draggedID) == nil,
		      favorite(for: targetID) == nil,
		      let targetNode = node(for: targetID),
		      targetNode.kind == .tab,
		      targetNode.section != .favorite else { return false }
		if let groupID = targetNode.splitGroupID {
			if draggedNode?.splitGroupID == groupID {
				return false
			}
			return splitMemberCount(for: groupID) < SplitGroupRecord.maxPaneCount
		}
		return true
	}

	func targetForSectionEnd(_ section: SidebarSection, parentFolderID: UUID? = nil) -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag else { return nil }
		let candidate = SidebarDropTarget.endOfSection(section, parentFolderID: parentFolderID)
		return canDrop(draggedItemID, at: candidate) ? candidate : nil
	}

	func targetForTopOfToday() -> SidebarDropTarget? {
		guard let draggedItemID, hasActiveDrag else { return nil }
		if let firstToday = todayNodes.first {
			guard firstToday.id != draggedItemID else { return nil }
			let candidate = SidebarDropTarget.before(firstToday.id)
			return canDrop(draggedItemID, at: candidate) ? candidate : nil
		}
		return targetForSectionEnd(.today)
	}

	@discardableResult
	func performInProcessDrop(target: SidebarDropTarget?) -> Bool {
		guard hasActiveDrag else { return false }
		return acceptDrop(providers: [], target: target)
	}

	func acceptDrop(providers: [NSItemProvider] = [], target: SidebarDropTarget?) -> Bool {
		guard let itemID = draggedItemID, let token = dragToken, let target else { return false }
		guard canDrop(itemID, at: target) else { return false }
		let matchingProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.dragType.identifier) })
		if let provider = matchingProvider {
			pendingDropToken = token
			provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { [weak self] data, _ in
				let mainRunLoop = CFRunLoopGetMain()
				CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) {
					guard let self else { return }
					guard self.dragToken == token,
					      data == Data(token.uuidString.utf8),
					      self.canDrop(itemID, at: target) else {
						self.finishDrag()
						return
					}
					self.onWillCommitDrop?(itemID)
					self.applyMove(itemID: itemID, target: target)
					self.finishDrag()
					self.onDragCommitted?(
						SidebarCommittedDropEvent(itemID: itemID, kind: .sidebar(target))
					)
				}
				CFRunLoopWakeUp(mainRunLoop)
			}
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
				if self?.dragToken == token { self?.finishDrag() }
			}
		} else {
			onWillCommitDrop?(itemID)
			applyMove(itemID: itemID, target: target)
			finishDrag()
			onDragCommitted?(
				SidebarCommittedDropEvent(itemID: itemID, kind: .sidebar(target))
			)
		}
		return true
	}

	private func applyMove(itemID: UUID, target: SidebarDropTarget) {
		lastDragDidCommit = true
		triggerReorderHapticIfEnabled()
		switch target {
		case .before(let nextID):
			guard nextID != itemID, containsItem(nextID) else { return }
			delegate?.sidebarMoveItem(itemID, before: nextID)
		case .after(let prevID):
			guard prevID != itemID, containsItem(prevID) else { return }
			delegate?.sidebarMoveItem(itemID, after: prevID)
		case .splitWith(let targetID):
			guard targetID != itemID, containsItem(targetID) else { return }
			delegate?.sidebarAddToSplit(itemID, with: targetID, atSlotIndex: nil)
		case .splitAt(let targetID, let slotIndex):
			guard targetID != itemID, containsItem(targetID) else { return }
			delegate?.sidebarAddToSplit(itemID, with: targetID, atSlotIndex: slotIndex)
		case .intoFolder(let folderID):
			guard folderID != itemID, node(for: folderID)?.kind == .folder else { return }
			delegate?.sidebarMoveItem(itemID, intoFolder: folderID)
		case .spaceHeader:
			delegate?.sidebarMoveItem(itemID, toSection: .pinned, parentFolderID: nil, index: 0)
		case .spaceSwitcher(let targetSpaceID):
			let targetSection: SidebarSection = resolvedItemKind(for: itemID) == .folder
				? .pinned
				: (resolvedItemSection(for: itemID) == .today ? .today : .pinned)
			delegate?.sidebarMoveItem(itemID, toSpace: targetSpaceID, section: targetSection, parentFolderID: nil)
		case .endOfSection(let section, let parentFolderID):
			delegate?.sidebarMoveItem(itemID, toSection: section, parentFolderID: parentFolderID, index: nil)
		case .end:
			delegate?.sidebarMoveItem(itemID, before: nil)
		}
	}

	func endDragSession(cancelled: Bool) {
		if cancelled {
			finishDrag()
		} else if pendingDropToken == nil {
			dropTarget = nil
			collapseFavoritesZoneImmediately()
			DispatchQueue.main.async { [weak self] in
				if self?.pendingDropToken == nil {
					self?.finishDrag()
				}
			}
		} else {
			dropTarget = nil
			collapseFavoritesZoneImmediately()
		}
	}

	func finishDrag() {
		collapseFavoritesZoneImmediately()
		clearSpaceSwitcherDragState()
		hasExitedFavoritesZoneDuringDrag = false
		draggedItemID = nil
		draggedItemKind = nil
		draggedItemSection = nil
		draggedItemSourceSpaceID = nil
		isDraggingOverStage = false
		dragToken = nil
		pendingDropToken = nil
		dropTarget = nil
	}

	private func isTargetValidInSnapshot(_ target: SidebarDropTarget) -> Bool {
		switch target {
		case .before(let id), .after(let id), .splitWith(let id), .splitAt(let id, _):
			return containsItem(id)
		case .intoFolder(let folderID):
			return node(for: folderID)?.kind == .folder
		case .spaceHeader:
			return snapshot.activeSpaceID != nil
		case .spaceSwitcher(let spaceID):
			return snapshot.spaces.contains(where: { $0.id == spaceID })
		case .endOfSection(_, let parentFolderID):
			if let parentFolderID {
				return node(for: parentFolderID)?.kind == .folder
			}
			return true
		case .end:
			return true
		}
	}

	private static func flattenVisible(_ nodes: [SidebarTreeNode]) -> [SidebarTreeNode] {
		var result: [SidebarTreeNode] = []
		for node in nodes {
			result.append(node)
			if node.kind == .folder && !node.isCollapsed {
				result.append(contentsOf: flattenVisible(node.children))
			}
		}
		return result
	}

	private static func findNode(id: UUID, in nodes: [SidebarTreeNode]) -> SidebarTreeNode? {
		for node in nodes {
			if node.id == id { return node }
			if let found = findNode(id: id, in: node.children) { return found }
		}
		return nil
	}

	private static func subtreeContains(id: UUID, in nodes: [SidebarTreeNode]) -> Bool {
		for node in nodes {
			if node.id == id || subtreeContains(id: id, in: node.children) { return true }
		}
		return false
	}
}
