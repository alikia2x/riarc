import AppKit
import Combine
import QuartzCore
import SwiftUI

// MARK: - Unified AppKit Sidebar Drag Coordinator

/// Coordinates the two `NSDraggingDestination`s (`SidebarContainerView` and internal-only
/// `StageSplitDropOverlayView`), owns the pure `DropTargetEvaluator` + `RestingGeometrySnapshot`
/// evaluation loop, drives `NSView.displayLink` edge auto-scrolling, and manages the single
/// fixed-frame `DragPreviewOverlay`.
final class SidebarDragCoordinator: NSObject {
	static let sidebarItemPasteboardType = NSPasteboard.PasteboardType(SidebarViewModel.dragType.identifier)
	static let sidebarRegisteredTypes: [NSPasteboard.PasteboardType] = [
		sidebarItemPasteboardType, .URL, .string
	]
	static let autoScrollEdgeBandHeight: CGFloat = 28.0
	static let autoScrollMinSpeed: CGFloat = 40.0
	static let autoScrollMaxSpeed: CGFloat = 360.0

	enum SeamDestination: Equatable {
		case sidebar
		case stage
	}

	struct PendingNativeDrag {
		let itemID: UUID
		let mouseDownLocationInWindow: NSPoint
		let sourceFrameInWindow: NSRect
	}

	weak var sidebar: SidebarContainerView?
	let previewOverlay = DragPreviewOverlay()

	var dragEventMonitor: Any?
	var pendingDrag: PendingNativeDrag?
	var activeNativeDragItemID: UUID?
	var activeNativeDragToken: UUID?
	var isActiveNativeDraggingSession = false
	var dragStyleCancellable: AnyCancellable?

	var activePayload: DragPayload?
	var activeSnapshot: RestingGeometrySnapshot?
	var lastEvaluatedTarget: EvaluatedDropTarget?
	var hysteresisGate = SnapshotHysteresisGate()

	var pendingSpringLoadFolderID: UUID?
	var folderSpringLoadTimer: Timer?
	var deferredResnapshotWorkItem: DispatchWorkItem?

	var activeSeamDestination: SeamDestination?
	var pendingSeamExitWorkItem: DispatchWorkItem?
	var seamExitGeneration: UInt64 = 0
	var coalescedExitCount: Int = 0
	var committedExitCount: Int = 0

	var autoScrollDisplayLink: CADisplayLink?
	var lastAutoScrollTickTime: TimeInterval = 0
	var lastPointerInWindow: NSPoint?
	var isExternalURLDragActive = false

	var hasPendingNativeDrag: Bool { pendingDrag != nil }
	var isSeamExitPending: Bool { pendingSeamExitWorkItem != nil }

	init(sidebar: SidebarContainerView) {
		self.sidebar = sidebar
		super.init()
	}

	deinit { teardown() }

	func teardown() {
		removeDragEventMonitor()
		stopAutoScroll()
		cancelPendingSeamExit()
		cancelFolderSpringLoad()
		cancelDeferredResnapshot()
		dragStyleCancellable?.cancel(); dragStyleCancellable = nil
		pendingDrag = nil; activeNativeDragToken = nil; activePayload = nil; activeSnapshot = nil; lastEvaluatedTarget = nil
		hysteresisGate.clear()
		previewOverlay.hideImmediately()
	}

	func cancelDeferredResnapshot() {
		deferredResnapshotWorkItem?.cancel()
		deferredResnapshotWorkItem = nil
	}

	func configureDraggedTypes(for sidebar: SidebarContainerView) {
		sidebar.registerForDraggedTypes(Self.sidebarRegisteredTypes)
		unregisterChildDraggedTypes(in: sidebar)
	}

	func unregisterChildDraggedTypes(in root: NSView) {
		for subview in root.subviews { unregisterRecursive(subview) }
		if let editor = root.window?.fieldEditor(false, for: nil), editor.isDescendant(of: root) {
			editor.unregisterDraggedTypes()
		}
	}

	private func unregisterRecursive(_ view: NSView) {
		if view is FavoritesCollectionView || view is SidebarOutlineView
			|| view is SpaceHeaderView || view is SpaceBarView
			|| view is NSTextField || view is NSTextView {
			view.unregisterDraggedTypes()
		}
		for child in view.subviews { unregisterRecursive(child) }
	}

	// MARK: - Local Event Monitor & Drag Source

	func installDragEventMonitor() {
		guard dragEventMonitor == nil else { return }
		dragEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
			guard let self, let sidebar = self.sidebar, let win = sidebar.window, event.window === win else { return event }
			switch event.type {
			case .leftMouseDown: self.handleDragMouseDown(event); return event
			case .leftMouseDragged: return self.handleDragMouseDragged(event)
			case .leftMouseUp: self.pendingDrag = nil; return event
			default: return event
			}
		}
	}

	func removeDragEventMonitor() {
		if let dragEventMonitor { NSEvent.removeMonitor(dragEventMonitor); self.dragEventMonitor = nil }
	}

	func handleDragMouseDown(_ event: NSEvent) {
		pendingDrag = nil
		guard let sidebar, sidebar.isPresentedForInteraction,
		      !sidebar.model.isCreatingSpace, !sidebar.model.isLibraryPresented,
		      event.clickCount == 1, !event.modifierFlags.contains(.control),
		      activeNativeDragItemID == nil else { return }
		if sidebar.window?.firstResponder is NSTextView { return }
		let localPoint = sidebar.convert(event.locationInWindow, from: nil)
		guard sidebar.bounds.contains(localPoint),
		      sidebar.isPointInAuxiliaryOverlay?(event.locationInWindow) != true,
		      !isPointBlockedBySidebarOverlay(localPoint, in: sidebar),
		      !sidebar.trafficLightHost.frame.contains(localPoint),
		      let contentView = sidebar.window?.contentView else { return }
		let pointInRoot = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
		guard let hit = contentView.hitTest(pointInRoot), hit.isDescendant(of: sidebar), !(hit is NSScroller) else { return }
		if isHostingOverlayHitBlocked(hit, in: sidebar) { return }
		if sidebar.findNoDragRegionInHostedContent(at: event.locationInWindow) != nil { return }
		guard let target = sidebar.findDragSourceTargetInHostedContent(at: event.locationInWindow) else { return }
		pendingDrag = PendingNativeDrag(
			itemID: target.itemID,
			mouseDownLocationInWindow: event.locationInWindow,
			sourceFrameInWindow: target.convert(target.bounds, to: nil)
		)
	}

	private func isPointBlockedBySidebarOverlay(_ localPoint: NSPoint, in sidebar: SidebarContainerView) -> Bool {
		let model = sidebar.model
		if !model.isCreatingSpace && (model.isPlusPopoverPresented || sidebar.spaceBarView.plusPopoverController.isVisible) {
			return true
		}
		if localPoint.y <= SpaceBarView.height {
			return true
		}
		let hasDownloadsStack = !model.isCreatingSpace
			&& model.isLibraryHoverStackPresented
			&& !model.quickStackItems.isEmpty
		if hasDownloadsStack {
			let count = model.quickStackItems.count
			let rowHeight = SidebarDownloadsStackView.thumbnailSize.height + 16
			let stackHeight = SidebarDownloadsStackView.bottomBarOverlapHeight
				+ 8
				+ SidebarDownloadsStackView.topGradientPadding
				+ CGFloat(count) * rowHeight
				+ CGFloat(max(0, count - 1)) * SidebarDownloadsStackView.rowSpacing
			if localPoint.y <= stackHeight {
				return true
			}
		}
		let hasMiniPlayer = !model.isCreatingSpace && model.miniPlayerItem != nil
		if hasMiniPlayer {
			let restingTopY = SpaceBarView.height + SidebarMiniPlayerView.restingSlotHeight
			if localPoint.y <= restingTopY {
				return true
			}
		}
		return false
	}

	private func isHostingOverlayHitBlocked(_ hit: NSView, in sidebar: SidebarContainerView) -> Bool {
		let model = sidebar.model
		let hasHostedOverlay = !model.isCreatingSpace && (
			model.isPlusPopoverPresented
				|| (model.isLibraryHoverStackPresented && !model.quickStackItems.isEmpty)
				|| model.miniPlayerItem != nil
		)
		guard hasHostedOverlay else { return false }
		return hit is NSHostingView<SidebarView>
	}

	private func handleDragMouseDragged(_ event: NSEvent) -> NSEvent? {
		guard let pending = pendingDrag else { return event }
		let dist = hypot(event.locationInWindow.x - pending.mouseDownLocationInWindow.x, event.locationInWindow.y - pending.mouseDownLocationInWindow.y)
		guard dist >= SidebarContainerView.dragStartThreshold else { return event }
		pendingDrag = nil
		return startNativeDragSession(pending: pending, dragEvent: event) ? nil : event
	}

	private func startNativeDragSession(pending: PendingNativeDrag, dragEvent: NSEvent) -> Bool {
		guard let sidebar, sidebar.window != nil, sidebar.model.containsItem(pending.itemID),
		      let token = beginProgrammaticNativeDrag(
		      	itemID: pending.itemID, sourceFrameInWindow: pending.sourceFrameInWindow,
		      	grabPointInWindow: pending.mouseDownLocationInWindow, currentCursorInScreen: NSEvent.mouseLocation
		      ) else { return false }
		let pbItem = NSPasteboardItem()
		pbItem.setData(Data(token.uuidString.utf8), forType: Self.sidebarItemPasteboardType)
		let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
		let localCursor = sidebar.convert(dragEvent.locationInWindow, from: nil)
		draggingItem.setDraggingFrame(NSRect(origin: localCursor, size: NSSize(width: 1, height: 1)), contents: NSImage(size: NSSize(width: 1, height: 1)))
		isActiveNativeDraggingSession = true
		sidebar.layoutHostedContentIfNeeded()
		let session = sidebar.beginDraggingSession(with: [draggingItem], event: dragEvent, source: sidebar)
		session.animatesToStartingPositionsOnCancelOrFail = false
		session.draggingFormation = .none
		return true
	}

	@discardableResult
	func beginProgrammaticNativeDrag(
		itemID: UUID,
		sourceFrameInWindow: NSRect,
		grabPointInWindow: NSPoint,
		currentCursorInScreen: NSPoint? = nil
	) -> UUID? {
		guard let sidebar else { return nil }
		let model = sidebar.model
		guard let token = model.beginNativeDrag(itemID) else { return nil }
		ArcTooltipController.shared.hideImmediately()
		unregisterChildDraggedTypes(in: sidebar)

		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: sidebar.effectiveAppearance)
		guard let descriptor = model.dragPreviewDescriptor(for: itemID, isDark: isDark) else {
			model.finishDrag(); return nil
		}

		activeNativeDragItemID = itemID
		activeNativeDragToken = token
		activePayload = buildImmutablePayload(for: itemID, in: model)
		activeSnapshot = captureRestingSnapshot(in: sidebar, trigger: nil)
		lastEvaluatedTarget = nil
		hysteresisGate.clear()
		cancelPendingSeamExit()
		activeSeamDestination = nil

		sidebar.layoutDelegate?.sidebarDragInteractionChanged(true)
		sidebar.onDragSessionChanged?(itemID, token)

		if let window = sidebar.window, window.isVisible {
			let sourceInScreen = window.convertToScreen(sourceFrameInWindow)
			let grabInScreen = window.convertPoint(toScreen: grabPointInWindow)
			previewOverlay.beginPreview(
				in: window, descriptor: descriptor,
				initialStyle: model.activeDragPreviewStyle, initialScaleContext: model.activeDragPreviewScaleContext,
				sidebarWidth: sidebar.bounds.width, favoriteCount: model.favorites.count,
				sourceFrameInScreen: sourceInScreen, grabPointInScreen: grabInScreen,
				currentCursorInScreen: currentCursorInScreen ?? grabInScreen
			)
		}

		dragStyleCancellable?.cancel()
		dragStyleCancellable = Publishers.CombineLatest4(
			model.$dropTarget, model.$isFavoritesZoneRevealed, model.$isDraggingOverStage, model.$isDraggingOverSpaceSwitcher
		)
		.dropFirst()
		.sink { [weak self] dropTarget, isFavRevealed, overStage, overSpaceSwitcher in
			guard let self, let sidebar = self.sidebar, self.activeNativeDragItemID != nil else { return }
			let style = sidebar.model.dragPreviewStyle(
				dropTarget: dropTarget, isFavoritesZoneRevealed: isFavRevealed,
				isDraggingOverStage: overStage, isDraggingOverSpaceSwitcher: overSpaceSwitcher
			)
			let scaleCtx = sidebar.model.dragPreviewScaleContext(
				style: style, dropTarget: dropTarget, isFavoritesZoneRevealed: isFavRevealed,
				isDraggingOverStage: overStage, isDraggingOverSpaceSwitcher: overSpaceSwitcher
			)
			self.previewOverlay.updateStyle(style, scaleContext: scaleCtx, favoriteCount: sidebar.model.favorites.count)
		}
		return token
	}

	func prepareForCommittedDrop(itemID: UUID) {
		guard let sidebar, activeNativeDragItemID == itemID, previewOverlay.isVisible,
		      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
		sidebar.model.setLandingHiddenItemID(itemID)
	}

	func handleCommittedDrop(_ event: SidebarCommittedDropEvent) {
		guard let sidebar else { return }
		guard activeNativeDragItemID != nil || previewOverlay.isVisible else {
			sidebar.model.setLandingHiddenItemID(nil); return
		}
		let model = sidebar.model
		let theme = model.previewedTheme ?? model.snapshot.activeTheme
		let isDark = BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: sidebar.effectiveAppearance)
		let updatedDescriptor = model.dragPreviewDescriptor(for: event.itemID, isDark: isDark)

		let shouldSyncCursor = isActiveNativeDraggingSession
		resetActiveDragTrackingState(notifyDelegates: true)
		guard previewOverlay.isVisible else { model.setLandingHiddenItemID(nil); return }
		if shouldSyncCursor { previewOverlay.updateCursorPosition(NSEvent.mouseLocation) }

		sidebar.layoutHostedContentIfNeeded()
		sidebar.window?.layoutIfNeeded()

		guard let landingTarget = SidebarDragLandingResolver.resolveLandingTarget(
			for: event, in: sidebar, currentStyle: previewOverlay.currentStyle, presented: sidebar.isPresentedForInteraction
		) else {
			model.setLandingHiddenItemID(nil); previewOverlay.endPreview(committed: true); return
		}

		switch landingTarget.mode {
		case .landOnItem(let targetItemID, _, _, _):
			if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
				model.setLandingHiddenItemID(nil)
				previewOverlay.landPreview(to: landingTarget, updatedDescriptor: updatedDescriptor)
			} else {
				model.setLandingHiddenItemID(targetItemID)
				previewOverlay.landPreview(to: landingTarget, updatedDescriptor: updatedDescriptor) { [weak sidebar] in
					sidebar?.model.setLandingHiddenItemID(nil)
				}
			}
		case .absorbIntoAnchor:
			model.setLandingHiddenItemID(nil)
			previewOverlay.landPreview(to: landingTarget, updatedDescriptor: updatedDescriptor)
		}
	}

	func completeNativeDragSession(committed: Bool, hideImmediately: Bool = false) {
		guard let sidebar else { return }
		let model = sidebar.model
		if hideImmediately {
			resetActiveDragTrackingState(notifyDelegates: true)
			model.setLandingHiddenItemID(nil); previewOverlay.hideImmediately(); model.finishDrag(); return
		}
		guard let draggedItemID = activeNativeDragItemID else {
			if model.hasActiveDrag { model.finishDrag() }
			return
		}
		let sourceVisible = !committed && model.isDraggedSourceVisibleInActiveSpace
		resetActiveDragTrackingState(notifyDelegates: true)
		model.finishDrag()
		if committed { model.setLandingHiddenItemID(nil); previewOverlay.endPreview(committed: true); return }

		if sourceVisible,
		   let snapBack = SidebarDragLandingResolver.resolveVisibleItemLandingTarget(
		   	for: draggedItemID, in: sidebar, presented: sidebar.isPresentedForInteraction
		   ) {
			if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
				model.setLandingHiddenItemID(nil); previewOverlay.landPreview(to: snapBack)
			} else {
				model.setLandingHiddenItemID(draggedItemID)
				previewOverlay.landPreview(to: snapBack) { [weak sidebar] in sidebar?.model.setLandingHiddenItemID(nil) }
			}
			return
		}
		model.setLandingHiddenItemID(nil)
		previewOverlay.endPreview(committed: false, fadeInPlaceOnCancel: !sourceVisible)
	}

	func resetActiveDragTrackingState(notifyDelegates: Bool) {
		isActiveNativeDraggingSession = false
		stopAutoScroll(); cancelPendingSeamExit(); cancelFolderSpringLoad(); cancelDeferredResnapshot()
		dragStyleCancellable?.cancel(); dragStyleCancellable = nil
		pendingDrag = nil; activeNativeDragItemID = nil; activeNativeDragToken = nil; activePayload = nil
		activeSnapshot = nil; lastEvaluatedTarget = nil; hysteresisGate.clear()
		activeSeamDestination = nil; isExternalURLDragActive = false
		if notifyDelegates, let sidebar {
			sidebar.onDragSessionChanged?(nil, nil)
			sidebar.layoutDelegate?.sidebarDragInteractionChanged(false)
		}
	}

	// MARK: - 1-Tick Coalesced Sidebar <-> Stage Seam Transitions

	func sidebarDraggingEntered() { enterSeamDestination(.sidebar) }
	func sidebarDraggingExited() { scheduleCoalescedExit(from: .sidebar) }
	func stageDraggingExited() { scheduleCoalescedExit(from: .stage) }

	func stageDraggingEntered() {
		enterSeamDestination(.stage)
		sidebar?.model.setDraggingOverStage(true)
	}

	func flushPendingSeamExitForTesting() {
		guard let work = pendingSeamExitWorkItem else { return }
		pendingSeamExitWorkItem = nil
		work.perform()
	}

	private func enterSeamDestination(_ destination: SeamDestination) {
		if pendingSeamExitWorkItem != nil { coalescedExitCount += 1; cancelPendingSeamExit() }
		activeSeamDestination = destination
		if destination == .sidebar {
			sidebar?.model.setDraggingOverStage(false)
		} else {
			stopAutoScroll(); cancelFolderSpringLoad(); cancelDeferredResnapshot()
			lastEvaluatedTarget = nil
			sidebar?.spaceBarView.handleItemDragExited()
			sidebar?.model.favoritesGridDragExited()
			sidebar?.model.setDropTarget(nil)
		}
	}

	private func scheduleCoalescedExit(from destination: SeamDestination) {
		cancelPendingSeamExit()
		seamExitGeneration &+= 1
		let generation = seamExitGeneration
		let work = DispatchWorkItem { [weak self] in
			guard let self, self.seamExitGeneration == generation else { return }
			self.pendingSeamExitWorkItem = nil
			guard self.activeSeamDestination == destination else { return }
			self.activeSeamDestination = nil
			self.committedExitCount += 1
			self.applyCommittedExit(from: destination)
		}
		pendingSeamExitWorkItem = work
		DispatchQueue.main.async(execute: work)
	}

	func cancelPendingSeamExit() {
		seamExitGeneration &+= 1
		pendingSeamExitWorkItem?.cancel()
		pendingSeamExitWorkItem = nil
	}

	private func applyCommittedExit(from destination: SeamDestination) {
		guard let sidebar else { return }
		switch destination {
		case .sidebar:
			stopAutoScroll(); cancelFolderSpringLoad()
			lastEvaluatedTarget = nil; isExternalURLDragActive = false
			sidebar.spaceBarView.handleItemDragExited()
			sidebar.model.favoritesGridDragExited()
			sidebar.model.setDropTarget(nil)
		case .stage:
			sidebar.model.setDraggingOverStage(false)
		}
	}
}
