import AppKit
import Combine
import QuartzCore
import SwiftUI

typealias SidebarSpaceSwitcherView = SpaceBarView

// MARK: - Pure-AppKit 3-Tier Space Bar Coordinator View

final class SpaceBarView: NSView {
	weak var model: SidebarViewModel?
	private var cancellables: Set<AnyCancellable> = []

	let libraryButton = SpaceBarLibraryButton()
	let spacesTrackView = SpaceBarTrackView()
	let plusButton = SpaceBarPlusButton()
	let menuController = SpaceBarMenuAndPickerController()
	let plusPopoverController = SidebarPlusActionPopoverController()

	var slotViewsByID: [UUID: SpaceBarSlotView] = [:]
	var orderedSpaceIDs: [UUID] = []
	var currentSlotFrames: [SlotFrame] = []
	var currentBarLayout = BarLayout(
		spacing: spaceButtonSpacing,
		itemWidths: [],
		compactAsDot: [],
		dragStride: spaceButtonStride
	)

	private var currentTheme: SpaceTheme = .default
	var hoveredSpaceID: UUID?
	var activeDragDropHoveredSpaceID: UUID?

	// Space reorder drag state (stationary track coordinates — zero SwiftUI `.local` drift).
	var mouseDownSpaceID: UUID?
	var mouseDownTrackX: CGFloat = 0
	var draggedSpaceID: UUID?
	var dragStartSlotOriginX: CGFloat = 0
	var draggedOriginX: CGFloat = 0
	var spaceReorderEscapeMonitor: Any?

	var activeTheme: SpaceTheme {
		model?.previewedTheme ?? model?.snapshot.activeTheme ?? currentTheme
	}

	var resolvedColors: BrowserColors {
		let isDark = BrowserAppearance.usesLightBezelInk(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		return BrowserColors(isDark: isDark)
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false

		libraryButton.onClick = { [weak self] in
			self?.handleLibraryButtonClicked()
		}
		libraryButton.onHoverChanged = { [weak self] hovering in
			self?.handleLibraryHoverChanged(hovering)
		}

		plusButton.onClick = { [weak self] in
			self?.handlePlusButtonClicked()
		}
		plusButton.onHoverChanged = { [weak self] _ in
			self?.syncAccessoryButtonAppearance()
		}

		addSubview(libraryButton)
		addSubview(spacesTrackView)
		addSubview(plusButton)

		unregisterDraggedTypes()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		removeSpaceReorderEscapeMonitor()
		menuController.dismissAllPickers(commitTheme: false, in: nil)
		plusPopoverController.dismiss(notify: false)
		SidebarSpaceHoverPillController.shared.hideImmediately()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			menuController.dismissAllPickers(commitTheme: false, in: self)
			plusPopoverController.dismiss(notify: false)
			SidebarSpaceHoverPillController.shared.hideImmediately()
			ArcTooltipController.shared.cancelOrHide(ownerID: libraryButton.tooltipOwnerID)
			cancelSpaceReorderDrag(commit: false)
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			syncPlusPopoverPresentation()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncAllAppearance()
	}

	// MARK: - Model Binding

	func bind(model: SidebarViewModel) {
		cancellables.removeAll()
		self.model = model

		model.objectWillChange
			.receive(on: RunLoop.main)
			.sink { [weak self] _ in
				DispatchQueue.main.async {
					self?.syncFromModel()
				}
			}
			.store(in: &cancellables)

		model.$popoverDismissToken
			.dropFirst()
			.sink { [weak self] _ in
				guard let self else { return }
				self.menuController.dismissAllPickers(commitTheme: false, in: self)
				if self.model?.isPlusPopoverPresented == true {
					self.model?.isPlusPopoverPresented = false
				}
			}
			.store(in: &cancellables)

		model.$isLibraryPresented
			.sink { [weak self] presented in
				guard let self else { return }
				self.isHidden = presented
				if presented {
					self.menuController.dismissAllPickers(commitTheme: false, in: self)
					SidebarSpaceHoverPillController.shared.hideImmediately()
				}
			}
			.store(in: &cancellables)

		model.$isPlusPopoverPresented
			.sink { [weak self] isPresented in
				guard let self else { return }
				self.plusButton.setPresented(isPresented, animated: !DesignTokens.Motion.reduceMotion)
				self.syncAccessoryButtonAppearance(isPlusPresented: isPresented)
				self.syncPlusPopoverPresentation(isPresented: isPresented)
			}
			.store(in: &cancellables)

		syncFromModel()
	}

	func updateTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) {
		currentTheme = theme
		if let effectiveAppearance, appearance?.name != effectiveAppearance.name {
			appearance = effectiveAppearance
		}
		syncAllAppearance()
	}

	func syncFromModel() {
		guard let model else { return }
		isHidden = model.isLibraryPresented
		menuController.handleActiveSpaceChanged(to: model.snapshot.activeSpaceID, in: self)

		let snapshotSpaces = model.snapshot.spaces
		let snapshotIDs = snapshotSpaces.map(\.id)
		orderedSpaceIDs = draggedSpaceID == nil ? snapshotIDs : reconciledOrderedIDs(from: snapshotIDs)

		let showAccessories = !model.isCreatingSpace
		libraryButton.isHidden = !showAccessories
		plusButton.isHidden = !showAccessories
		plusButton.setPresented(model.isPlusPopoverPresented, animated: false)

		reconcileSlotViews(for: snapshotSpaces)
		layoutSubviewsAndSlots(animatedSiblings: false)
		syncAllAppearance()
		syncPlusPopoverPresentation()
	}

	private func reconciledOrderedIDs(from snapshotIDs: [UUID]) -> [UUID] {
		guard !orderedSpaceIDs.isEmpty else { return snapshotIDs }
		let valid = Set(snapshotIDs)
		var result: [UUID] = []
		result.reserveCapacity(snapshotIDs.count)
		var seen: Set<UUID> = []
		for id in orderedSpaceIDs where valid.contains(id) && seen.insert(id).inserted {
			result.append(id)
		}
		for id in snapshotIDs where seen.insert(id).inserted {
			result.append(id)
		}
		return result
	}

	// MARK: - Layout & Geometry Publishing

	override func layout() {
		super.layout()
		layoutSubviewsAndSlots(animatedSiblings: false)
	}

	func layoutSubviewsAndSlots(animatedSiblings: Bool) {
		let barY = Self.bottomPadding
		let showAccessories = !(model?.isCreatingSpace ?? false)

		let trackMinX: CGFloat
		let trackMaxX: CGFloat
		if showAccessories {
			libraryButton.frame = NSRect(
				x: Self.horizontalEdgePadding,
				y: barY,
				width: Self.spaceButtonSize,
				height: Self.spaceButtonSize
			)
			plusButton.frame = NSRect(
				x: max(Self.horizontalEdgePadding, bounds.width - Self.horizontalEdgePadding - Self.spaceButtonSize),
				y: barY,
				width: Self.spaceButtonSize,
				height: Self.spaceButtonSize
			)
			let baseTrackWidth = max(1, (plusButton.frame.minX - Self.accessoryGap) - (libraryButton.frame.maxX + Self.accessoryGap))
			let effectiveAccessoryGap: CGFloat = (orderedSpaceIDs.count > 0 && baseTrackWidth < CGFloat(orderedSpaceIDs.count) * 8.0)
				? 2
				: Self.accessoryGap
			trackMinX = libraryButton.frame.maxX + effectiveAccessoryGap
			trackMaxX = max(trackMinX, plusButton.frame.minX - effectiveAccessoryGap)
		} else {
			trackMinX = Self.horizontalEdgePadding
			trackMaxX = max(trackMinX, bounds.width - Self.horizontalEdgePadding)
		}

		let trackWidth = max(1, trackMaxX - trackMinX)
		let trackFrame = NSRect(x: trackMinX, y: barY, width: trackWidth, height: Self.spaceButtonSize)
		if spacesTrackView.frame != trackFrame {
			spacesTrackView.frame = trackFrame
		}

		let activeSpaceID = model?.snapshot.activeSpaceID
			?? model?.snapshot.spaces.first(where: \.isActive)?.id
		let (layout, slots) = Self.computeSlotFrames(
			orderedSpaceIDs: orderedSpaceIDs,
			activeSpaceID: activeSpaceID,
			availableWidth: trackWidth,
			barHeight: Self.spaceButtonSize,
			hoveredSpaceID: hoveredSpaceID,
			draggedSpaceID: draggedSpaceID
		)
		currentBarLayout = layout
		currentSlotFrames = slots

		let shouldAnimate = animatedSiblings
			&& !DesignTokens.Motion.reduceMotion
			&& window?.isVisible == true

		for slot in slots {
			guard let slotView = slotViewsByID[slot.spaceID] else { continue }
			let isDragged = (draggedSpaceID == slot.spaceID)
			let targetFrame: NSRect = isDragged
				? NSRect(x: draggedOriginX, y: 0, width: slot.frame.width, height: Self.spaceButtonSize)
				: slot.frame

			slotView.compactAsDot = isDragged ? false : slot.compactAsDot
			slotView.spaceIndex = slot.index

			if isDragged {
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				slotView.layer?.removeAnimation(forKey: "slotReorderPosition")
				slotView.layer?.transform = CATransform3DIdentity
				slotView.frame = targetFrame
				CATransaction.commit()
			} else if shouldAnimate && slotView.frame != targetFrame && !slotView.frame.isEmpty {
				let oldPos = slotView.layer?.presentation()?.position ?? slotView.frame.origin
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				slotView.frame = targetFrame
				CATransaction.commit()
				if let layer = slotView.layer {
					let newPos = layer.position
					if hypot(newPos.x - oldPos.x, newPos.y - oldPos.y) > 0.25 {
						layer.add(Self.siblingPositionSpring(from: oldPos, to: newPos), forKey: "slotReorderPosition")
					}
				}
			} else if slotView.frame != targetFrame {
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				slotView.layer?.removeAnimation(forKey: "slotReorderPosition")
				slotView.layer?.transform = CATransform3DIdentity
				slotView.frame = targetFrame
				CATransaction.commit()
			}
			slotView.needsDisplay = true
		}

		publishSpaceButtonFramesInSidebar()
		if let model, plusPopoverController.isVisible {
			plusPopoverController.updateLayoutIfVisible(
				model: model,
				anchorButton: plusButton,
				sidebarView: superview ?? self,
				theme: activeTheme,
				appearance: effectiveAppearance
			)
		}
	}

	private func topDownSlotRect(for slotView: SpaceBarSlotView, superviewHeight: CGFloat) -> CGRect {
		let rectInBar = convert(slotView.bounds, from: slotView)
		let rectInContainer = superview?.convert(rectInBar, from: self) ?? rectInBar
		return CGRect(
			x: rectInContainer.minX,
			y: max(0, superviewHeight - rectInContainer.maxY),
			width: rectInContainer.width,
			height: rectInContainer.height
		)
	}

	private func publishSpaceButtonFramesInSidebar() {
		guard let model else { return }
		let height = superview?.bounds.height ?? bounds.height
		var frames: [UUID: CGRect] = [:]
		frames.reserveCapacity(currentSlotFrames.count)
		for slot in currentSlotFrames {
			guard let slotView = slotViewsByID[slot.spaceID] else { continue }
			frames[slot.spaceID] = topDownSlotRect(for: slotView, superviewHeight: height)
		}
		if model.spaceSwitcherButtonFramesInSidebar != frames {
			model.updateSpaceSwitcherButtonFrames(frames)
		}
	}

	/// Exposes current Space slot geometries in top-down coordinates for `RestingGeometrySnapshot`.
	func spaceBarSlotGeometries(
		inTopDownSuperviewHeight superviewHeight: CGFloat? = nil
	) -> [RestingGeometrySnapshot.SpaceBarSlotGeometry] {
		guard let model else { return [] }
		let spaceByID = Dictionary(uniqueKeysWithValues: model.snapshot.spaces.map { ($0.id, $0) })
		let height = superviewHeight ?? superview?.bounds.height ?? bounds.height
		return currentSlotFrames.compactMap { slot in
			guard let space = spaceByID[slot.spaceID],
			      let slotView = slotViewsByID[slot.spaceID] else {
				return nil
			}
			return RestingGeometrySnapshot.SpaceBarSlotGeometry(
				spaceID: space.id,
				profileID: space.profileID,
				isActive: space.isActive,
				rect: topDownSlotRect(for: slotView, superviewHeight: height)
			)
		}
	}

	// MARK: - Slot View Reconciliation & Appearance

	private func reconcileSlotViews(for spaces: [SidebarSpaceItem]) {
		let validIDs = Set(spaces.map(\.id))
		for (id, view) in slotViewsByID where !validIDs.contains(id) {
			SidebarSpaceHoverPillController.shared.cancelOrHide(ownerID: view.hoverPillOwnerID)
			view.removeFromSuperview()
			slotViewsByID.removeValue(forKey: id)
		}

		for space in spaces {
			let slotView: SpaceBarSlotView
			if let existing = slotViewsByID[space.id] {
				slotView = existing
			} else {
				let created = SpaceBarSlotView(spaceID: space.id)
				created.onHoverChanged = { [weak self, weak created] hovering in
					guard let self, let created else { return }
					self.handleSlotHoverChanged(spaceID: created.spaceID, isHovering: hovering, slotView: created)
				}
				created.onRequestContextMenu = { [weak self, weak created] _ in
					guard let self, let created else { return nil }
					return self.menuController.buildSpaceContextMenu(for: created.spaceID, anchorView: created, in: self)
				}
				spacesTrackView.addSubview(created)
				slotViewsByID[space.id] = created
				slotView = created
			}
			slotView.space = space
		}
	}

	func syncAllAppearance() {
		syncAccessoryButtonAppearance()
		syncSlotViewsAppearance()
		if let model, plusPopoverController.isVisible {
			plusPopoverController.updateLayoutIfVisible(
				model: model,
				anchorButton: plusButton,
				sidebarView: superview ?? self,
				theme: activeTheme,
				appearance: effectiveAppearance
			)
		}
	}

	func syncPlusPopoverPresentation(isPresented: Bool? = nil) {
		guard let model else {
			plusPopoverController.dismiss(notify: false)
			return
		}
		let shouldShow = (isPresented ?? model.isPlusPopoverPresented)
			&& !model.isCreatingSpace
			&& !model.isLibraryPresented
		guard shouldShow else {
			plusPopoverController.dismiss(notify: false)
			return
		}
		guard window != nil, !plusButton.isHiddenOrHasHiddenAncestor else { return }
		if plusPopoverController.isVisible {
			plusPopoverController.updateLayoutIfVisible(
				model: model,
				anchorButton: plusButton,
				sidebarView: superview ?? self,
				theme: activeTheme,
				appearance: effectiveAppearance
			)
		} else {
			plusPopoverController.present(
				model: model,
				anchorButton: plusButton,
				sidebarView: superview ?? self,
				theme: activeTheme,
				appearance: effectiveAppearance
			)
		}
	}

	private func syncAccessoryButtonAppearance(isPlusPresented: Bool? = nil) {
		let colors = resolvedColors
		libraryButton.updateAppearance(colors: colors)
		plusButton.updateAppearance(
			colors: colors,
			isPresented: isPlusPresented ?? model?.isPlusPopoverPresented ?? false
		)
	}

	func syncSlotViewsAppearance() {
		let colors = resolvedColors
		let theme = activeTheme
		let isCreatingSpace = model?.isCreatingSpace ?? false
		let isDraggingAnySpace = draggedSpaceID != nil
		let springLoadHoveredID = (model?.hasActiveDrag == true) ? model?.springLoadHoveredSpaceID : nil

		for (spaceID, slotView) in slotViewsByID {
			slotView.updateAppearance(
				colors: colors,
				theme: theme,
				isCreatingSpace: isCreatingSpace,
				isDraggingSpace: isDraggingAnySpace,
				isBeingDragged: draggedSpaceID == spaceID,
				isDragDropHovered: (springLoadHoveredID == spaceID) || (activeDragDropHoveredSpaceID == spaceID),
				isPopoverOpen: menuController.isHighlighted(spaceID: spaceID)
			)
		}
	}

	// MARK: - Library, Plus & Slot Hover Interactions

	private func handleLibraryButtonClicked() {
		ArcTooltipController.shared.cancelOrHide(ownerID: libraryButton.tooltipOwnerID)
		model?.toggleLibrary()
	}

	private func handleLibraryHoverChanged(_ hovering: Bool) {
		syncAccessoryButtonAppearance()
		guard let model else { return }
		model.libraryButtonHoverChanged(hovering)
		let shouldShowTooltip = SidebarViewModel.shouldShowLibraryButtonTooltip(
			isHovered: hovering,
			isHoverStackPresented: model.isLibraryHoverStackPresented,
			hasQuickStackItems: !model.quickStackItems.isEmpty,
			isCreatingSpace: model.isCreatingSpace
		)
		if shouldShowTooltip {
			ArcTooltipController.shared.scheduleShow(
				ownerID: libraryButton.tooltipOwnerID,
				content: ArcTooltipContent.action(
					"View Library",
					commandID: "openLibrary",
					fallbackCommand: .openLibrary
				),
				anchorView: libraryButton,
				placement: .above,
				theme: activeTheme,
				effectiveAppearance: effectiveAppearance
			)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: libraryButton.tooltipOwnerID)
		}
	}

	private func handlePlusButtonClicked() {
		guard let model else { return }
		if DesignTokens.Motion.reduceMotion {
			model.isPlusPopoverPresented.toggle()
		} else {
			withAnimation(SidebarPlusActionPopover.transitionAnimation()) {
				model.isPlusPopoverPresented.toggle()
			}
		}
	}

	private func handleSlotHoverChanged(spaceID: UUID, isHovering: Bool, slotView: SpaceBarSlotView) {
		let suppressed = (draggedSpaceID != nil)
			|| (model?.hasActiveDrag == true)
			|| menuController.hasActivePopoverOrMenu
		let effectiveHover = isHovering && !suppressed

		if effectiveHover {
			hoveredSpaceID = spaceID
		} else if hoveredSpaceID == spaceID {
			hoveredSpaceID = nil
		}
		slotView.setHovered(effectiveHover, animated: !DesignTokens.Motion.reduceMotion)

		if effectiveHover, let space = slotView.space {
			let pillModel = SidebarSpaceHoverPillModel(
				spaceName: space.name,
				profileName: space.profileName,
				shortcutKeycaps: SidebarSpaceHoverPillModel.shortcutKeycaps(forSpaceIndex: slotView.spaceIndex)
			)
			SidebarSpaceHoverPillController.shared.scheduleShow(
				ownerID: slotView.hoverPillOwnerID,
				model: pillModel,
				anchorView: slotView,
				explicitTheme: activeTheme,
				explicitAppearance: effectiveAppearance
			)
		} else {
			SidebarSpaceHoverPillController.shared.cancelOrHide(ownerID: slotView.hoverPillOwnerID)
		}
	}
}
