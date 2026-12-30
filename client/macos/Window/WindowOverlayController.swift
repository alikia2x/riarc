import AppKit

/// Typed owner identities for window-level web-focus locks.
/// Replaces fragile reference counters so duplicate acquire/release or tab deletion
/// mid-rename is strictly idempotent with zero underflow or stuck locks.
enum FocusLockOwner: Hashable, Sendable {
	case commandBar
	case inlineURLBar
	case modal(UUID)
	case tabSwitcher
	case anchoredPanel(UUID)
	case inlineRename(UUID)
	case findBar
	case folderPreviewSearch

	/// Spec alias for Find Bar first-responder lock (acquired only while Find text field is first responder).
	static let findBarInput: FocusLockOwner = .findBar
}

/// Typed owner identities locking a floating unpinned sidebar open against auto-hide.
enum SidebarAutoHideLockOwner: Hashable, Sendable {
	case inlineURLBar
	case folderPreview
	case spaceSwipe
	case anchoredPanel(UUID)
	case custom(String)
}

/// Canonical bottom-to-top z-order slots for in-window overlays hosted in `ArcLayoutContainerView`.
/// Folder Hover Preview is explicitly kept in-window so its shadow never overhangs `FolderRowCellView`.
enum WindowOverlaySlot: Int, CaseIterable, Comparable {
	case libraryStageDismiss = 0
	case stageSplitDrop = 1
	case folderPreview = 2
	case inlineURLBar = 3
	case toast = 4
	case commandBar = 5
	case tabSwitcherHUD = 6
	case modal = 7

	static func < (lhs: WindowOverlaySlot, rhs: WindowOverlaySlot) -> Bool {
		lhs.rawValue < rhs.rawValue
	}
}

/// Owns all in-window overlays, z-order, overlay layout/theme propagation, CJK IME guard,
/// floating-sidebar auto-hide locks, and unified focus-lock restoration for `ArcLayoutContainerView`.
final class WindowOverlayController {
	// MARK: - In-Window Overlay Views & Controllers

	let libraryStageDismissOverlay = LibraryStageDismissOverlayView()
	let stageSplitDropOverlay = StageSplitDropOverlayView()
	let folderPreviewOverlay = SidebarFolderPreviewOverlayView()
	let inlineURLBar = SidebarInlineURLBarView()
	let commandBar = CommandBarView()
	let tabSwitcherHUD = TabSwitcherHUDView()
	let permissionPopoverController = StagePermissionPopoverController()
	let toastController = WindowToastOverlayController()

	var commandBarTargetPaneItemID: UUID?
	var stageSplitDropContextProvider: ((UUID, UUID?) -> StageSplitDropContext?)?

	// MARK: - Focus Lock State (`0 -> 1` Capture, `1 -> 0` Editable-Field-Safe Restore)

	private(set) var focusLockOwners: Set<FocusLockOwner> = []
	private(set) weak var previouslyFocusedWebContent: NSResponder?
	private(set) var previouslyFocusedWebContentWasWeb = false

	/// Returns true when web content (e.g. active Chromium `WebContentsViewCocoa` or docked DevTools)
	/// currently owns focus. Falls back to inspecting `hostWindow.firstResponder` against `stage`.
	var onCaptureWebFocusState: (() -> Bool)?
	/// Invoked on a `1 -> 0` focus-lock release when web focus was captured on `0 -> 1`
	/// and dismissal did not move focus into another editable AppKit control.
	var onRestoreWebFocus: (() -> Void)?
	/// Fired on `0 -> 1` (`true`) and `1 -> 0` (`false`) transitions so `StageReconciler`
	/// can suppress `tab_focus(handle)` during lazy attaches/navigations while locked.
	var onFocusLockChanged: ((Bool) -> Void)?

	var hasActiveFocusLock: Bool { !focusLockOwners.isEmpty }

	// MARK: - Floating Sidebar Auto-Hide Locks

	private(set) var sidebarAutoHideLocks: Set<SidebarAutoHideLockOwner> = []
	var onSidebarAutoHideLockChanged: ((Bool) -> Void)?

	var isSidebarAutoHideLocked: Bool { !sidebarAutoHideLocks.isEmpty }

	/// Locks other than `.inlineURLBar` (which uses `SidebarPresentation.editingInlineURLBar`)
	/// that require `ArcLayoutContainerView` to keep the floating sidebar open.
	var hasExternalSidebarAutoHideLock: Bool {
		sidebarAutoHideLocks.contains { owner in
			if case .inlineURLBar = owner { return false }
			return true
		}
	}

	// MARK: - Host References & Observers

	private final class WeakViewBox {
		weak var view: NSView?
		init(_ view: NSView) { self.view = view }
	}

	private weak var hostView: NSView?
	private weak var stageView: ContentStageView?
	private weak var sidebarView: SidebarContainerView?
	private var modalDismissObserver: NSObjectProtocol?
	private var anchoredPanelAutoHideObserver: NSObjectProtocol?
	private var anchoredPanelKeyStateObserver: NSObjectProtocol?
	private var inlineRenameWillFocusObserver: NSObjectProtocol?
	private var inlineRenameDidEndEditingObserver: NSObjectProtocol?
	private var inlineRenameDidEndFocusObserver: NSObjectProtocol?
	private var tabSwitcherHiddenObservation: NSKeyValueObservation?
	private var anchoredPanelFocusLockID: UUID?
	private var activeInlineRenameLockIDByField: [ObjectIdentifier: UUID] = [:]
	private var activeInlineRenameFieldByLockID: [UUID: WeakViewBox] = [:]
	private var keyDownMonitors: [UUID: Any] = [:]

	private var hostWindow: NSWindow? { hostView?.window }

	init() {
		libraryStageDismissOverlay.isHidden = true
	}

	deinit {
		teardown()
	}

	// MARK: - CJK IME Guard (5-Seam Contract)

	/// Delegates to the shared `IMECompositionGuard` helper across both `ArcWindow` and child `NSPanel`s.
	static func hasActiveMarkedText(in window: NSWindow?) -> Bool {
		IMECompositionGuard.hasActiveMarkedText(in: window ?? NSApp?.keyWindow)
	}

	func hasActiveMarkedText(for event: NSEvent? = nil) -> Bool {
		Self.hasActiveMarkedText(in: event?.window ?? hostWindow ?? NSApp?.keyWindow)
	}

	/// Installs a local keyDown monitor that passes events through untouched whenever
	/// CJK IME composition (`hasMarkedText()`) is active in the target or key window.
	@discardableResult
	func installIMEGuardedKeyDownMonitor(handler: @escaping (NSEvent) -> NSEvent?) -> UUID {
		let token = UUID()
		if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
			if Self.hasActiveMarkedText(in: event.window ?? NSApp?.keyWindow) {
				return event
			}
			return handler(event)
		}) {
			keyDownMonitors[token] = monitor
		}
		return token
	}

	func removeKeyDownMonitor(_ token: UUID) {
		if let monitor = keyDownMonitors.removeValue(forKey: token) {
			NSEvent.removeMonitor(monitor)
		}
	}

	func removeAllKeyDownMonitors() {
		for monitor in keyDownMonitors.values {
			NSEvent.removeMonitor(monitor)
		}
		keyDownMonitors.removeAll()
	}

	// MARK: - Subview Installation & Canonical Z-Order

	func bindHost(_ host: NSView, stage: ContentStageView) {
		hostView = host
		stageView = stage
		toastController.attach(to: host)
		toastController.layoutMetricsProvider = { [weak host, weak stage] in
			ToastLayoutMetrics(
				containerBounds: host?.bounds ?? .zero,
				stageFrame: stage?.frame ?? .zero,
				developerModeBarOccupiedHeight: stage?.developerModeBarOccupiedHeight ?? 0
			)
		}
		installModalDismissObserver()
		installAnchoredPanelAutoHideObserver()
		installAnchoredPanelKeyStateObserver()
		installTabSwitcherFocusLockObservation()
	}

	func installStageOverlays(in host: NSView) {
		host.addSubview(libraryStageDismissOverlay)
		host.addSubview(stageSplitDropOverlay)
	}

	func installPreBezelOverlays(in host: NSView) {
		host.addSubview(folderPreviewOverlay)
	}

	func installTopOverlays(in host: NSView) {
		host.addSubview(inlineURLBar)
		host.addSubview(toastController.toastContainer)
		host.addSubview(commandBar)
		host.addSubview(tabSwitcherHUD)
	}

	func activeModalOverlays(in host: NSView? = nil) -> [ArcModalOverlayHostView] {
		guard let targetHost = host ?? hostView else { return [] }
		return targetHost.subviews.compactMap { subview in
			guard let modal = subview as? ArcModalOverlayHostView, !modal.isDismissing else { return nil }
			return modal
		}
	}

	func hasActiveModalOverlay(in host: NSView? = nil) -> Bool {
		!activeModalOverlays(in: host).isEmpty
	}

	/// Re-asserts canonical z-order for top in-window overlays relative to the bezel progress
	/// indicator and window border chrome, keeping active modal overlays strictly on top.
	func ensureZOrder(in host: NSView, aboveBezelAnchor: NSView?, belowWindowBorder: NSView?) {
		let topOrderedOverlays: [NSView] = [
			inlineURLBar,
			toastController.toastContainer,
			commandBar,
			tabSwitcherHUD
		]
		var anchor = aboveBezelAnchor
		for overlay in topOrderedOverlays {
			guard overlay.superview === host else { continue }
			if let currentAnchor = anchor, currentAnchor.superview === host {
				host.addSubview(overlay, positioned: .above, relativeTo: currentAnchor)
			} else if let border = belowWindowBorder, border.superview === host {
				host.addSubview(overlay, positioned: .below, relativeTo: border)
			}
			anchor = overlay
		}
		if let border = belowWindowBorder, border.superview === host, let topOverlay = anchor {
			host.addSubview(border, positioned: .above, relativeTo: topOverlay)
		}
		for modal in activeModalOverlays(in: host) {
			host.addSubview(modal, positioned: .above, relativeTo: nil)
		}
	}

	// MARK: - Unified Focus Lock State Machine

	/// Acquires a focus lock for `owner`.
	/// Captures `previouslyFocusedWebContent` ONLY on the `0 -> 1` transition so nested overlays
	/// (`1 -> 2`) never overwrite the original web responder.
	func acquireFocusLock(_ owner: FocusLockOwner) {
		guard !focusLockOwners.contains(owner) else { return }
		let wasEmpty = focusLockOwners.isEmpty
		focusLockOwners.insert(owner)
		guard wasEmpty else { return }
		capturePreviouslyFocusedWebContent()
		onFocusLockChanged?(true)
	}

	/// Releases a focus lock for `owner`.
	/// Restores web focus on the `1 -> 0` transition ONLY if web content was focused when the lock
	/// transitioned `0 -> 1` AND dismissal did not focus another editable AppKit field.
	func releaseFocusLock(_ owner: FocusLockOwner, restoreWebFocusIfAppropriate: Bool = true) {
		guard focusLockOwners.remove(owner) != nil else { return }
		guard focusLockOwners.isEmpty else { return }

		let shouldRestore = restoreWebFocusIfAppropriate && previouslyFocusedWebContentWasWeb
		let capturedResponder = previouslyFocusedWebContent
		previouslyFocusedWebContent = nil
		previouslyFocusedWebContentWasWeb = false
		onFocusLockChanged?(false)

		guard shouldRestore else { return }
		guard !isAnotherEditableAppKitFieldFocused(in: hostWindow, excluding: owner) else { return }

		if let onRestoreWebFocus {
			onRestoreWebFocus()
		} else if let window = hostWindow,
		          let responderView = capturedResponder as? NSView,
		          responderView.window === window,
		          !responderView.isHiddenOrHasHiddenAncestor {
			_ = window.makeFirstResponder(responderView)
		}
	}

	/// Find Bar acquires `.findBar` strictly while its text field is first responder and releases
	/// immediately when the user clicks back into the webpage while the Find Bar remains visible.
	func syncFindBarFirstResponderFocusLock(isFindFieldFirstResponder: Bool) {
		if isFindFieldFirstResponder {
			acquireFocusLock(.findBar)
		} else {
			releaseFocusLock(.findBar, restoreWebFocusIfAppropriate: false)
		}
	}

	/// Releases all active focus locks (for example on window teardown or HTML5 fullscreen entry).
	func releaseAllFocusLocks(restoreWebFocusIfAppropriate: Bool = false) {
		guard !focusLockOwners.isEmpty else { return }
		let shouldRestore = restoreWebFocusIfAppropriate && previouslyFocusedWebContentWasWeb
		let capturedResponder = previouslyFocusedWebContent
		focusLockOwners.removeAll()
		previouslyFocusedWebContent = nil
		previouslyFocusedWebContentWasWeb = false
		onFocusLockChanged?(false)

		guard shouldRestore else { return }
		guard !isAnotherEditableAppKitFieldFocused(in: hostWindow, excluding: nil) else { return }
		if let onRestoreWebFocus {
			onRestoreWebFocus()
		} else if let window = hostWindow,
		          let responderView = capturedResponder as? NSView,
		          responderView.window === window,
		          !responderView.isHiddenOrHasHiddenAncestor {
			_ = window.makeFirstResponder(responderView)
		}
	}

	/// Returns true if `window` currently has an active, visible editable AppKit text control as
	/// first responder that does NOT belong to `dismissedOwner`.
	func isAnotherEditableAppKitFieldFocused(
		in window: NSWindow?,
		excluding dismissedOwner: FocusLockOwner? = nil
	) -> Bool {
		guard let window else { return false }
		if let textView = window.firstResponder as? NSTextView, textView.isEditable {
			let owningView: NSView = (textView.delegate as? NSView) ?? textView
			guard owningView.window === window, !owningView.isHiddenOrHasHiddenAncestor else {
				return false
			}
			if let dismissedOwner, isView(owningView, insideOverlayFor: dismissedOwner) {
				return false
			}
			return true
		}
		if let textField = window.firstResponder as? NSTextField, textField.isEditable {
			guard textField.window === window, !textField.isHiddenOrHasHiddenAncestor else {
				return false
			}
			if let dismissedOwner, isView(textField, insideOverlayFor: dismissedOwner) {
				return false
			}
			return true
		}
		return false
	}

	/// Convenience focus-lock pair for `AnchoredPanelPresenter` popovers that take keyboard focus.
	@discardableResult
	func acquireAnchoredPanelFocusLock(id: UUID = UUID()) -> UUID {
		acquireFocusLock(.anchoredPanel(id))
		return id
	}

	func releaseAnchoredPanelFocusLock(id: UUID, restoreWebFocusIfAppropriate: Bool = true) {
		releaseFocusLock(.anchoredPanel(id), restoreWebFocusIfAppropriate: restoreWebFocusIfAppropriate)
	}

	private func capturePreviouslyFocusedWebContent() {
		let responder = hostWindow?.firstResponder
		let responderIsWeb = isWebContentResponder(responder)
		let providerReportsWeb = onCaptureWebFocusState?() ?? false
		if responderIsWeb || providerReportsWeb {
			previouslyFocusedWebContent = responderIsWeb ? responder : nil
			previouslyFocusedWebContentWasWeb = true
		} else {
			previouslyFocusedWebContent = nil
			previouslyFocusedWebContentWasWeb = false
		}
	}

	private func isWebContentResponder(_ responder: NSResponder?) -> Bool {
		guard let stage = stageView else { return false }
		if stage.activeWebHostView.isPageFirstResponder || stage.activeWebHostView.isDevToolsFirstResponder {
			return true
		}
		for pane in stage.paneViews {
			if pane.webHostView.isPageFirstResponder || pane.webHostView.isDevToolsFirstResponder {
				return true
			}
		}
		guard let view = responder as? NSView else { return false }
		if view.isDescendant(of: stage.webHostView) {
			return true
		}
		for pane in stage.paneViews where view.isDescendant(of: pane.webHostView) {
			return true
		}
		return false
	}

	private func isView(_ view: NSView, insideOverlayFor owner: FocusLockOwner) -> Bool {
		switch owner {
		case .commandBar:
			return view === commandBar || view.isDescendant(of: commandBar)
		case .inlineURLBar:
			return view === inlineURLBar || view.isDescendant(of: inlineURLBar)
		case .folderPreviewSearch:
			return view === folderPreviewOverlay || view.isDescendant(of: folderPreviewOverlay)
		case .tabSwitcher:
			return view === tabSwitcherHUD || view.isDescendant(of: tabSwitcherHUD)
		case .findBar:
			return stageView?.isFindBarDescendant(view) ?? false
		case .modal:
			var cursor: NSView? = view
			while let current = cursor {
				if current is ArcModalOverlayHostView { return true }
				cursor = current.superview
			}
			return false
		case .anchoredPanel:
			return false
		case .inlineRename(let lockID):
			guard let renameField = activeInlineRenameFieldByLockID[lockID]?.view else { return false }
			return view === renameField || view.isDescendant(of: renameField)
		}
	}

	// MARK: - Floating Sidebar Auto-Hide Lock API (AnchoredPanelPresenter / Swipe Integration)

	func acquireSidebarAutoHideLock(_ owner: SidebarAutoHideLockOwner) {
		guard !sidebarAutoHideLocks.contains(owner) else { return }
		let wasExternallyLocked = hasExternalSidebarAutoHideLock
		sidebarAutoHideLocks.insert(owner)
		let isExternallyLocked = hasExternalSidebarAutoHideLock
		if wasExternallyLocked != isExternallyLocked {
			onSidebarAutoHideLockChanged?(isExternallyLocked)
		}
	}

	func releaseSidebarAutoHideLock(_ owner: SidebarAutoHideLockOwner) {
		let wasExternallyLocked = hasExternalSidebarAutoHideLock
		guard sidebarAutoHideLocks.remove(owner) != nil else { return }
		let isExternallyLocked = hasExternalSidebarAutoHideLock
		if wasExternallyLocked != isExternallyLocked {
			onSidebarAutoHideLockChanged?(isExternallyLocked)
		}
	}

	@discardableResult
	func acquireAnchoredPanelAutoHideLock(id: UUID = UUID()) -> UUID {
		acquireSidebarAutoHideLock(.anchoredPanel(id))
		return id
	}

	func releaseAnchoredPanelAutoHideLock(id: UUID) {
		releaseSidebarAutoHideLock(.anchoredPanel(id))
	}

	// MARK: - Overlay Hit-Testing & Event Exemption Helpers

	/// Used by `ArcLayoutContainerView.isPointInTitlebarDragRegion(_:)` to block window dragging
	/// whenever an interactive overlay covers or captures the window.
	func isPointBlockedForTitlebarDrag(_ localPoint: NSPoint, in host: NSView) -> Bool {
		guard commandBar.isHidden, inlineURLBar.isHidden else {
			return true
		}
		if folderPreviewOverlay.isEffectivelyVisible {
			let windowPoint = host.convert(localPoint, to: nil)
			if folderPreviewOverlay.containsWindowPoint(windowPoint) {
				return true
			}
		}
		return false
	}

	/// Used by editable-text focus coordination (`ArcWindow.sendEvent`) to exempt clicks inside
	/// active in-window overlays so clicking suggestions does not resign the overlay's text field first.
	func shouldExemptEditableTextResign(
		owningControl: NSView,
		windowPoint: NSPoint,
		stage: ContentStageView
	) -> Bool {
		if !commandBar.isHidden, owningControl.isDescendant(of: commandBar) {
			return true
		}
		if !inlineURLBar.isHidden, owningControl.isDescendant(of: inlineURLBar) {
			return true
		}
		if folderPreviewOverlay.isEffectivelyVisible,
		   owningControl.isDescendant(of: folderPreviewOverlay),
		   folderPreviewOverlay.containsWindowPoint(windowPoint) {
			return true
		}
		if stage.isFindBarDescendant(owningControl),
		   stage.isPointInsideFindBar(windowPoint) {
			return true
		}
		return false
	}

	// MARK: - Overlay Wiring & Orchestration

	func wireOverlayCallbacks(
		sidebar: SidebarContainerView,
		onInlineURLBarPresentationChanged: @escaping (Bool) -> Void,
		onLibraryDismiss: @escaping () -> Void
	) {
		sidebarView = sidebar
		installInlineRenameFocusLockObservers()
		stageSplitDropOverlay.onDragOverStageChanged = { [weak sidebar] overStage in
			guard let sidebar else { return }
			if overStage {
				sidebar.dragCoordinator.stageDraggingEntered()
			} else {
				sidebar.dragCoordinator.stageDraggingExited()
			}
		}
		sidebar.isPointInAuxiliaryOverlay = { [weak self] pointInWindow in
			guard let self else { return false }
			return self.folderPreviewOverlay.containsWindowPoint(pointInWindow)
		}
		folderPreviewOverlay.onHoverChanged = { [weak sidebar] hovered in
			sidebar?.model.folderPreviewCardHoverChanged(hovered)
		}
		folderPreviewOverlay.onSearchFocusChanged = { [weak self] focused in
			if focused {
				self?.acquireFocusLock(.folderPreviewSearch)
			} else {
				self?.releaseFocusLock(.folderPreviewSearch, restoreWebFocusIfAppropriate: false)
			}
		}
		folderPreviewOverlay.onSearchPinChanged = { [weak sidebar] pinned in
			sidebar?.model.folderPreviewSearchFocusChanged(pinned)
		}
		folderPreviewOverlay.onDidDismissWithFocus = { [weak self, weak sidebar] in
			guard let self else { return }
			guard !self.hasActiveFocusLock,
			      !self.isAnotherEditableAppKitFieldFocused(in: self.hostWindow, excluding: .folderPreviewSearch) else {
				return
			}
			if let onRestoreWebFocus = self.onRestoreWebFocus {
				onRestoreWebFocus()
			} else {
				sidebar?.model.restoreWebFocus()
			}
		}
		folderPreviewOverlay.onSelectTab = { [weak self, weak sidebar] tabID in
			guard let self, let sidebar else { return }
			self.folderPreviewOverlay.hide(restoreFocus: false, animated: false)
			self.releaseFocusLock(.folderPreviewSearch, restoreWebFocusIfAppropriate: false)
			sidebar.model.dismissFolderPreview()
			sidebar.model.selectItem(id: tabID)
		}
		folderPreviewOverlay.onRequestDismiss = { [weak self, weak sidebar] restoreFocus in
			guard let self, let sidebar else { return }
			self.folderPreviewOverlay.hide(restoreFocus: restoreFocus, animated: true)
			sidebar.model.dismissFolderPreview()
		}
		inlineURLBar.onOutsideMouseDown = { [weak sidebar] windowPoint in
			sidebar?.recordPointerLocation(inWindow: windowPoint)
		}
		inlineURLBar.onPresentationChanged = { [weak self] visible in
			if visible {
				self?.acquireFocusLock(.inlineURLBar)
				self?.acquireSidebarAutoHideLock(.inlineURLBar)
			} else {
				self?.releaseSidebarAutoHideLock(.inlineURLBar)
				self?.releaseFocusLock(.inlineURLBar, restoreWebFocusIfAppropriate: true)
			}
			onInlineURLBarPresentationChanged(visible)
		}
		commandBar.onPresentationChanged = { [weak self] visible in
			if visible {
				self?.acquireFocusLock(.commandBar)
			} else {
				self?.releaseFocusLock(.commandBar, restoreWebFocusIfAppropriate: true)
			}
		}
		libraryStageDismissOverlay.onClickDismiss = onLibraryDismiss
	}

	func syncFolderPreviewOverlay(
		_ anchor: FolderHoverPreviewAnchor?,
		sidebar: SidebarContainerView,
		presentation: SidebarPresentation,
		theme: SpaceTheme
	) {
		guard let anchor,
		      inlineURLBar.isHidden,
		      commandBar.isHidden,
		      presentation.visible,
		      !sidebar.model.isCreatingSpace,
		      !sidebar.model.isLibraryPresented,
		      let folder = sidebar.model.node(for: anchor.folderID),
		      folder.kind == .folder,
		      folder.isCollapsed else {
			let shouldRestoreFocus = inlineURLBar.isHidden
				&& commandBar.isHidden
				&& sidebar.model.lastFolderPreviewDismissShouldRestoreFocus
			folderPreviewOverlay.hide(restoreFocus: shouldRestoreFocus)
			return
		}
		folderPreviewOverlay.present(
			folder: folder,
			theme: theme,
			sidebarRightX: sidebar.frame.maxX,
			rowMidYFromTop: anchor.rowMidYFromTop
		)
	}

	func handleSidebarDragSessionChanged(
		draggedItemID: UUID?,
		dragToken: UUID?,
		sidebar: SidebarContainerView,
		theme: SpaceTheme
	) {
		guard let draggedItemID else {
			stageSplitDropOverlay.deactivate()
			return
		}
		stageSplitDropOverlay.hapticFeedbackEnabled = sidebar.model.snapshot.hapticFeedbackOnReorder
		let context = stageSplitDropContextProvider?(draggedItemID, dragToken)
		stageSplitDropOverlay.activate(context: context, theme: theme)
	}

	func syncLibraryStageDismissOverlay(presentation: SidebarPresentation, isHTML5FullScreen: Bool) {
		let shouldShow = presentation.libraryPresented
			&& presentation.libraryExpandsFullWindow
			&& !isHTML5FullScreen
		libraryStageDismissOverlay.isHidden = !shouldShow
	}

	func resolvePermissionPopoverAnchor(
		stage: ContentStageView,
		sidebar: SidebarContainerView,
		presentation: SidebarPresentation,
		requestingItemID: UUID? = nil
	) -> (view: NSView?, rect: NSRect?) {
		if stage.peekModel.isPresented {
			let peekCard = stage.peekContainerView.cardClipView
			if !peekCard.isHiddenOrHasHiddenAncestor,
			   peekCard.bounds.width > 0,
			   peekCard.bounds.height > 0 {
				let anchorHeight = min(28, peekCard.bounds.height)
				let peekRect = NSRect(
					x: 16,
					y: max(0, peekCard.bounds.maxY - anchorHeight),
					width: 24,
					height: max(1, anchorHeight)
				)
				return (peekCard, peekRect)
			}
			let fallbackRect = NSRect(
				x: 24,
				y: max(0, stage.bounds.maxY - 6),
				width: 24,
				height: 6
			)
			return (stage, fallbackRect)
		}
		let targetItemID = requestingItemID ?? stage.permissionPromptItemID
		if stage.isSplitMode {
			let pane = targetItemID.flatMap { stage.paneView(for: $0) }
				?? stage.paneViews.first(where: { $0.headerModel.isFocused })
				?? stage.paneViews.first
			if let pane {
				if let anchor = pane.headerModel.siteControlsAnchorView,
				   !anchor.isHiddenOrHasHiddenAncestor {
					return (anchor, nil)
				}
				let header = pane.headerHostingView
				if !header.isHiddenOrHasHiddenAncestor {
					let fallbackRect = NSRect(
						x: max(0, header.bounds.maxX - 72),
						y: 0,
						width: 24,
						height: max(1, header.bounds.height)
					)
					return (header, fallbackRect)
				}
			}
		}
		if presentation.visible,
		   let sidebarAnchor = sidebar.model.siteControlsAnchorView,
		   !sidebarAnchor.isHiddenOrHasHiddenAncestor {
			return (sidebarAnchor, nil)
		}
		let fallbackRect = NSRect(
			x: 24,
			y: max(0, stage.bounds.maxY - 6),
			width: 24,
			height: 6
		)
		return (stage, fallbackRect)
	}

	func syncPermissionPopover(
		stage: ContentStageView,
		sidebar: SidebarContainerView,
		presentation: SidebarPresentation,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		requestingItemID: UUID? = nil
	) {
		let prompt = stage.permissionModel.prompt
		guard prompt != nil else {
			permissionPopoverController.dismiss()
			return
		}
		let anchor = resolvePermissionPopoverAnchor(
			stage: stage,
			sidebar: sidebar,
			presentation: presentation,
			requestingItemID: requestingItemID
		)
		let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		permissionPopoverController.sync(
			prompt: prompt,
			model: stage.permissionModel,
			anchorView: anchor.view,
			anchorRect: anchor.rect,
			appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
		)
	}

	func syncCommandBarTargetHorizontalBounds(stage: ContentStageView, in host: NSView) {
		guard !commandBar.isHidden,
		      !commandBar.model.newTab,
		      stage.isSplitMode,
		      stage.splitOrientation == .horizontal,
		      let targetPaneID = commandBarTargetPaneItemID,
		      let targetPane = stage.paneView(for: targetPaneID),
		      let paneFrame = stage.paneFrame(for: targetPane.itemID, in: host) else {
			commandBar.setTargetHorizontalBounds(nil)
			return
		}
		commandBar.setTargetHorizontalBounds(paneFrame)
	}

	// MARK: - Layout, Theme, Fullscreen & Teardown

	func layoutStageOverlays(stageRect: NSRect) {
		if libraryStageDismissOverlay.frame != stageRect { libraryStageDismissOverlay.frame = stageRect }
		if stageSplitDropOverlay.frame != stageRect { stageSplitDropOverlay.frame = stageRect }
	}

	func layoutOverlays(
		in host: NSView,
		stage: ContentStageView,
		sidebar: SidebarContainerView,
		presentation: SidebarPresentation,
		theme: SpaceTheme
	) {
		let bounds = host.bounds
		if folderPreviewOverlay.frame != bounds { folderPreviewOverlay.frame = bounds }
		if let anchor = sidebar.model.hoveredFolderPreview {
			syncFolderPreviewOverlay(anchor, sidebar: sidebar, presentation: presentation, theme: theme)
		}
		if inlineURLBar.frame != bounds { inlineURLBar.frame = bounds }
		if !inlineURLBar.isHidden {
			let liveAnchor = sidebar.urlBarAnchorFrameInSuperview
			if liveAnchor.width > 0 && liveAnchor.height > 0 {
				inlineURLBar.updateAnchorRect(liveAnchor)
			}
		}
		if commandBar.frame != bounds { commandBar.frame = bounds }
		if tabSwitcherHUD.frame != bounds { tabSwitcherHUD.frame = bounds }
		if !commandBar.isHidden {
			syncCommandBarTargetHorizontalBounds(stage: stage, in: host)
		}
		if stage.permissionModel.isPresented {
			syncPermissionPopover(
				stage: stage,
				sidebar: sidebar,
				presentation: presentation,
				theme: theme,
				effectiveAppearance: host.effectiveAppearance
			)
		}
		toastController.layoutToast()
	}

	func applyTheme(
		_ theme: SpaceTheme,
		effectiveAppearance: NSAppearance,
		stage: ContentStageView,
		sidebar: SidebarContainerView,
		presentation: SidebarPresentation,
		in host: NSView
	) {
		stageSplitDropOverlay.applyTheme(theme)
		toastController.updateAppearance(theme: theme, effectiveAppearance: effectiveAppearance)
		if stage.permissionModel.isPresented {
			syncPermissionPopover(
				stage: stage,
				sidebar: sidebar,
				presentation: presentation,
				theme: theme,
				effectiveAppearance: effectiveAppearance
			)
		}
		if !folderPreviewOverlay.isHidden {
			folderPreviewOverlay.applyTheme(theme)
		}
		inlineURLBar.applyTheme(theme)
		commandBar.applyTheme(theme)
		tabSwitcherHUD.applyTheme(theme)
		for subview in host.subviews {
			if let modalOverlay = subview as? ArcModalOverlayHostView {
				modalOverlay.applyTheme(theme)
			}
		}
	}

	func setHTML5FullScreen(_ active: Bool, sidebar: SidebarContainerView) {
		guard active else { return }
		sidebar.model.dismissFolderPreview()
		sidebar.model.dismissLibraryHoverStack()
		libraryStageDismissOverlay.isHidden = true
	}

	func teardown() {
		if let modalDismissObserver {
			NotificationCenter.default.removeObserver(modalDismissObserver)
			self.modalDismissObserver = nil
		}
		if let anchoredPanelAutoHideObserver {
			NotificationCenter.default.removeObserver(anchoredPanelAutoHideObserver)
			self.anchoredPanelAutoHideObserver = nil
		}
		if let anchoredPanelKeyStateObserver {
			NotificationCenter.default.removeObserver(anchoredPanelKeyStateObserver)
			self.anchoredPanelKeyStateObserver = nil
		}
		if let inlineRenameWillFocusObserver {
			NotificationCenter.default.removeObserver(inlineRenameWillFocusObserver)
			self.inlineRenameWillFocusObserver = nil
		}
		if let inlineRenameDidEndEditingObserver {
			NotificationCenter.default.removeObserver(inlineRenameDidEndEditingObserver)
			self.inlineRenameDidEndEditingObserver = nil
		}
		if let inlineRenameDidEndFocusObserver {
			NotificationCenter.default.removeObserver(inlineRenameDidEndFocusObserver)
			self.inlineRenameDidEndFocusObserver = nil
		}
		tabSwitcherHiddenObservation?.invalidate()
		tabSwitcherHiddenObservation = nil
		anchoredPanelFocusLockID = nil
		activeInlineRenameLockIDByField.removeAll()
		activeInlineRenameFieldByLockID.removeAll()
		removeAllKeyDownMonitors()
		permissionPopoverController.dismiss()
		toastController.teardown()
		focusLockOwners.removeAll()
		sidebarAutoHideLocks.removeAll()
		previouslyFocusedWebContent = nil
		previouslyFocusedWebContentWasWeb = false
	}

	private func installTabSwitcherFocusLockObservation() {
		tabSwitcherHiddenObservation?.invalidate()
		tabSwitcherHiddenObservation = tabSwitcherHUD.observe(\.isHidden, options: [.old, .new]) { [weak self] _, change in
			guard let self, let oldHidden = change.oldValue, let newHidden = change.newValue, oldHidden != newHidden else {
				return
			}
			if !newHidden {
				self.acquireFocusLock(.tabSwitcher)
			} else {
				self.releaseFocusLock(.tabSwitcher, restoreWebFocusIfAppropriate: true)
			}
		}
	}

	private func installAnchoredPanelKeyStateObserver() {
		if let anchoredPanelKeyStateObserver {
			NotificationCenter.default.removeObserver(anchoredPanelKeyStateObserver)
		}
		anchoredPanelKeyStateObserver = NotificationCenter.default.addObserver(
			forName: AnchoredPanelPresenter.ownedPanelKeyStateDidChangeNotification,
			object: nil,
			queue: nil
		) { [weak self] notification in
			guard let self, let window = self.hostWindow else { return }
			if let notifiedWindow = notification.object as? NSWindow, notifiedWindow !== window {
				return
			}
			let hasKeyPanel = AnchoredPanelPresenter.hasKeyOwnedPanel(for: window)
			if hasKeyPanel {
				if self.anchoredPanelFocusLockID == nil {
					self.anchoredPanelFocusLockID = self.acquireAnchoredPanelFocusLock()
				}
			} else if let lockID = self.anchoredPanelFocusLockID {
				self.anchoredPanelFocusLockID = nil
				let restoreWebFocus = (notification.userInfo?["restoreWebFocus"] as? Bool) ?? true
				self.releaseAnchoredPanelFocusLock(id: lockID, restoreWebFocusIfAppropriate: restoreWebFocus)
			}
		}
	}

	private func installInlineRenameFocusLockObservers() {
		if let inlineRenameWillFocusObserver {
			NotificationCenter.default.removeObserver(inlineRenameWillFocusObserver)
		}
		if let inlineRenameDidEndEditingObserver {
			NotificationCenter.default.removeObserver(inlineRenameDidEndEditingObserver)
		}
		if let inlineRenameDidEndFocusObserver {
			NotificationCenter.default.removeObserver(inlineRenameDidEndFocusObserver)
		}
		let center = NotificationCenter.default
		inlineRenameWillFocusObserver = center.addObserver(
			forName: OmnibarNSTextField.willBecomeFirstResponderNotification,
			object: nil,
			queue: nil
		) { [weak self] notification in
			guard let self,
			      let field = notification.object as? NSView,
			      let window = self.hostWindow,
			      let sidebarView = self.sidebarView,
			      field.window === window,
			      field.isDescendant(of: sidebarView) else {
				return
			}
			let fieldKey = ObjectIdentifier(field)
			let lockID: UUID
			if let existing = self.activeInlineRenameLockIDByField[fieldKey] {
				lockID = existing
			} else {
				lockID = UUID()
				self.activeInlineRenameLockIDByField[fieldKey] = lockID
				self.activeInlineRenameFieldByLockID[lockID] = WeakViewBox(field)
			}
			self.acquireFocusLock(.inlineRename(lockID))
		}
		let releaseInlineRename: (Notification) -> Void = { [weak self] notification in
			guard let self, let field = notification.object as? NSView else { return }
			let fieldKey = ObjectIdentifier(field)
			guard let lockID = self.activeInlineRenameLockIDByField[fieldKey] else { return }
			self.releaseFocusLock(.inlineRename(lockID), restoreWebFocusIfAppropriate: true)
			self.activeInlineRenameLockIDByField.removeValue(forKey: fieldKey)
			self.activeInlineRenameFieldByLockID.removeValue(forKey: lockID)
		}
		inlineRenameDidEndEditingObserver = center.addObserver(
			forName: NSControl.textDidEndEditingNotification,
			object: nil,
			queue: nil,
			using: releaseInlineRename
		)
		inlineRenameDidEndFocusObserver = center.addObserver(
			forName: OmnibarNSTextField.didEndFocusNotification,
			object: nil,
			queue: nil,
			using: releaseInlineRename
		)
	}

	private func installAnchoredPanelAutoHideObserver() {
		if let anchoredPanelAutoHideObserver {
			NotificationCenter.default.removeObserver(anchoredPanelAutoHideObserver)
		}
		anchoredPanelAutoHideObserver = NotificationCenter.default.addObserver(
			forName: AnchoredPanelPresenter.floatingSidebarAutoHideLockDidChangeNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			guard let self, let window = self.hostWindow else { return }
			if let notifiedWindow = notification.object as? NSWindow, notifiedWindow !== window {
				return
			}
			let activeCount = AnchoredPanelPresenter.floatingSidebarAutoHideLockCount(for: window)
			let lockOwner = SidebarAutoHideLockOwner.custom("AnchoredPanelPresenter")
			if activeCount > 0 {
				self.acquireSidebarAutoHideLock(lockOwner)
			} else {
				self.releaseSidebarAutoHideLock(lockOwner)
			}
		}
	}

	private func installModalDismissObserver() {
		if let modalDismissObserver {
			NotificationCenter.default.removeObserver(modalDismissObserver)
		}
		modalDismissObserver = NotificationCenter.default.addObserver(
			forName: ArcModalPresenter.didDismissNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			guard let self, let window = self.hostWindow else { return }
			if let notifiedWindow = notification.object as? NSWindow, notifiedWindow !== window {
				return
			}
			guard !self.hasActiveModalOverlay() else { return }
			let modalOwners = self.focusLockOwners.filter { owner in
				if case .modal = owner { return true }
				return false
			}
			for owner in modalOwners {
				self.releaseFocusLock(owner, restoreWebFocusIfAppropriate: true)
			}
		}
	}
}
