import AppKit
import Combine
import QuartzCore

typealias SidebarFavoritesGridView = FavoritesCollectionView

// MARK: - Pure-AppKit Sticky Favorites Collection View

final class FavoritesCollectionView: NSView {
	private static let placeholderViewKey = UUID(uuidString: "00000000-0000-0000-0000-00000000FADE")!

	struct PendingLeftClick {
		let itemID: UUID
		let downPoint: NSPoint
		let clickCount: Int
		let modifierFlags: NSEvent.ModifierFlags
		var exceededDragThreshold: Bool = false
	}

	var refusesFirstResponder: Bool = true
	weak var model: SidebarViewModel?
	var explicitAvailableWidth: CGFloat?

	private var cancellables: Set<AnyCancellable> = []
	private var observingModelChanges = false
	private var pendingCombineSyncGeneration: UInt64 = 0
	private var lastSyncedGeneration: UInt64 = 0
	private var menuDidEndTrackingObserver: NSObjectProtocol?
	private var currentTheme: SpaceTheme = .default
	var tileViewsByID: [UUID: FavoriteTileCellView] = [:]
	var currentSlots: [FavoriteGridSlot] = []
	var currentSlotRects: [CGRect] = []
	private let emptyDropZoneView = FavoritesEmptyDropZoneView(frame: .zero)
	let menuController = FavoritesMenuAndPopoverController()

	var hoveredTileID: UUID?
	var hoverTrackingArea: NSTrackingArea?
	var pendingLeftClick: PendingLeftClick?
	var pendingMiddleClickItemID: UUID?
	private var lastAnimationKey: String = ""

	override var isFlipped: Bool { true }
	override var acceptsFirstResponder: Bool { !refusesFirstResponder }
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

	var containerWidth: CGFloat {
		let total = explicitAvailableWidth ?? bounds.width
		return max(1, total - Self.horizontalPadding * 2)
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false
		emptyDropZoneView.isHidden = true
		addSubview(emptyDropZoneView)
		unregisterDraggedTypes()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		if let menuDidEndTrackingObserver {
			NotificationCenter.default.removeObserver(menuDidEndTrackingObserver)
		}
		menuController.dismissAllPopovers()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			if let menuDidEndTrackingObserver {
				NotificationCenter.default.removeObserver(menuDidEndTrackingObserver)
				self.menuDidEndTrackingObserver = nil
			}
			menuController.dismissAllPopovers()
			pendingLeftClick = nil
			pendingMiddleClickItemID = nil
			setHoveredTileID(nil)
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			if menuDidEndTrackingObserver == nil {
				menuDidEndTrackingObserver = NotificationCenter.default.addObserver(
					forName: NSMenu.didEndTrackingNotification,
					object: nil,
					queue: .main
				) { [weak self] _ in
					self?.syncHoverToCurrentMouseLocation()
				}
			}
		} else if let menuDidEndTrackingObserver {
			NotificationCenter.default.removeObserver(menuDidEndTrackingObserver)
			self.menuDidEndTrackingObserver = nil
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncFromModel(animated: false)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverTrackingArea {
			removeTrackingArea(hoverTrackingArea)
		}
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		hoverTrackingArea = area
	}

	// MARK: - Model Binding & Synchronization

	func bind(model: SidebarViewModel, availableWidth: CGFloat? = nil, observeModelChanges: Bool = true) {
		let sameModel = (self.model === model)
		let observationChanged = (self.observingModelChanges != observeModelChanges)
		self.explicitAvailableWidth = availableWidth
		self.observingModelChanges = observeModelChanges
		if !sameModel || observationChanged {
			cancellables.removeAll()
			self.model = model
			if observeModelChanges {
				model.objectWillChange
					.sink { [weak self] _ in
						guard let self else { return }
						self.pendingCombineSyncGeneration &+= 1
						let gen = self.pendingCombineSyncGeneration
						DispatchQueue.main.async { [weak self] in
							guard let self, self.lastSyncedGeneration < gen else { return }
							self.syncFromModel(animated: true)
						}
					}
					.store(in: &cancellables)
			}
			model.$popoverDismissToken
				.dropFirst()
				.sink { [weak self] _ in self?.menuController.dismissAllPopovers() }
				.store(in: &cancellables)
			if !sameModel {
				syncFromModel(animated: false)
			}
		}
	}

	func updateTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) {
		currentTheme = theme
		if let effectiveAppearance, appearance?.name != effectiveAppearance.name {
			appearance = effectiveAppearance
		}
		syncFromModel(animated: false)
	}

	func syncFromModel(animated: Bool = true) {
		lastSyncedGeneration = pendingCombineSyncGeneration
		guard let model else { return }
		if model.hasActiveDrag { pendingLeftClick = nil }

		let colors = resolvedColors
		let showEmptyZone = model.favorites.isEmpty && model.shouldShowEmptyFavoritesDropZone
		if model.favorites.isEmpty && !showEmptyZone {
			emptyDropZoneView.isHidden = true
			removeAllTileViews()
			currentSlots = []
			currentSlotRects = []
			publishTileFrames()
			invalidateIntrinsicContentSize()
			return
		}

		if showEmptyZone {
			removeAllTileViews()
			currentSlots = []
			currentSlotRects = []
			emptyDropZoneView.isHidden = false
			emptyDropZoneView.update(
				colors: colors,
				isTargeted: model.dropTarget == .endOfSection(.favorite, parentFolderID: nil)
			)
			layoutTiles(animated: false)
			publishTileFrames()
			invalidateIntrinsicContentSize()
			return
		}

		emptyDropZoneView.isHidden = true
		let slots = Self.displaySlots(
			favorites: model.favorites,
			draggedItemID: model.hasActiveDrag ? model.draggedItemID : nil,
			dropTarget: model.dropTarget
		)
		currentSlots = slots

		let validKeys = Set(slots.map { slotViewKey(for: $0) })
		for (key, view) in tileViewsByID where !validKeys.contains(key) {
			view.removeFromSuperview()
			tileViewsByID.removeValue(forKey: key)
		}
		if let hovered = hoveredTileID, !validKeys.contains(hovered) { hoveredTileID = nil }

		let allowsRowAnim = animated && !DesignTokens.Motion.reduceMotion
			&& !model.isFrozenSnapshot && !model.isSpaceSlideActive && window?.isVisible == true

		for slot in slots {
			let key = slotViewKey(for: slot)
			let tileView = tileViewsByID[key] ?? {
				let created = FavoriteTileCellView(itemID: key)
				created.onToggleMute = { [weak self] id in self?.model?.toggleMute(id) }
				created.onMiddleClick = { [weak self] id in self?.model?.middleClickItem(id: id) }
				addSubview(created)
				tileViewsByID[key] = created
				return created
			}()

			switch slot {
			case .item(let favorite, let isDraggedPlaceholder):
				let isFavActive = model.snapshot.activeItemID == favorite.id
				let isFavDraggedElsewhere = !isDraggedPlaceholder && model.isItemDragged(favorite.id)
				let isFavHiddenForLanding = model.isItemHiddenForDragLanding(favorite.id)
				let isFavHighlighted = !isDraggedPlaceholder && !isFavDraggedElsewhere
					&& isFavActive && model.snapshot.commandBarFocusTarget != .newTab
				tileView.configure(
					item: favorite,
					isPlaceholderSlot: isDraggedPlaceholder,
					colors: colors,
					isActive: isFavActive,
					isHighlightedActive: isFavHighlighted,
					isDraggedElsewhere: isFavDraggedElsewhere,
					isHiddenForLanding: isFavHiddenForLanding,
					isHovered: hoveredTileID == favorite.id,
					isDraggable: !menuController.hasOpenPopover,
					isLiveSidebarItem: !model.isFrozenSnapshot,
					animated: allowsRowAnim
				)
			case .placeholder:
				tileView.configure(
					item: nil, isPlaceholderSlot: true, colors: colors,
					isActive: false, isHighlightedActive: false, isDraggedElsewhere: false,
					isHiddenForLanding: false, isHovered: false, isDraggable: false,
					isLiveSidebarItem: false, animated: false
				)
			}
		}

		let animKey = "\(Self.columnCount(for: slots.count, containerWidth: containerWidth))|"
			+ slots.map(\.id).joined(separator: ",")
		let shouldAnimateGrid = animated && animKey != lastAnimationKey
			&& !DesignTokens.Motion.reduceMotion && !model.isFrozenSnapshot
			&& !model.isSpaceSlideActive && (model.snapshot.animated || model.hasActiveDrag)
			&& window?.isVisible == true
		lastAnimationKey = animKey

		layoutTiles(animated: shouldAnimateGrid)
		publishTileFrames()
		invalidateIntrinsicContentSize()
	}

	private func removeAllTileViews() {
		for view in tileViewsByID.values { view.removeFromSuperview() }
		tileViewsByID.removeAll()
		hoveredTileID = nil
	}

	func slotViewKey(for slot: FavoriteGridSlot) -> UUID {
		switch slot {
		case .item(let fav, _): return fav.id
		case .placeholder: return Self.placeholderViewKey
		}
	}

	// MARK: - Layout & Top-Down Frame Publishing

	override var intrinsicContentSize: NSSize {
		guard let model else { return NSSize(width: NSView.noIntrinsicMetric, height: 0) }
		let height = Self.preferredHeight(for: model, totalWidth: explicitAvailableWidth ?? bounds.width)
		return NSSize(width: NSView.noIntrinsicMetric, height: height)
	}

	override func layout() {
		super.layout()
		layoutTiles(animated: false)
		publishTileFrames()
	}

	private func layoutTiles(animated: Bool) {
		let padX = Self.horizontalPadding
		if !emptyDropZoneView.isHidden {
			emptyDropZoneView.frame = NSRect(x: padX, y: 0, width: containerWidth, height: Self.emptyDropZoneHeight)
			return
		}
		let frames = Self.slotFrames(count: currentSlots.count, containerWidth: containerWidth)
		currentSlotRects = frames.map { CGRect(x: $0.minX + padX, y: $0.minY, width: $0.width, height: $0.height) }

		for (index, slot) in currentSlots.enumerated() {
			guard index < currentSlotRects.count,
			      let tileView = tileViewsByID[slotViewKey(for: slot)] else { continue }
			let targetFrame = currentSlotRects[index]
			if animated && !tileView.frame.isEmpty && tileView.frame != targetFrame {
				let oldPos = tileView.layer?.presentation()?.position ?? tileView.frame.origin
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				tileView.frame = targetFrame
				CATransaction.commit()
				if let layer = tileView.layer, hypot(layer.position.x - oldPos.x, layer.position.y - oldPos.y) > 0.25 {
					let spring = CASpringAnimation(keyPath: "position")
					spring.fromValue = NSValue(point: oldPos)
					spring.toValue = NSValue(point: layer.position)
					spring.mass = 1.0
					spring.stiffness = 320.0
					spring.damping = 36.0
					spring.duration = min(0.28, spring.settlingDuration)
					layer.add(spring, forKey: "favoriteSlotPosition")
				}
			} else {
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				tileView.layer?.removeAnimation(forKey: "favoriteSlotPosition")
				tileView.frame = targetFrame
				CATransaction.commit()
			}
		}
	}

	private func enclosingSidebarContainer() -> SidebarContainerView? {
		var cursor = superview
		while let view = cursor {
			if let container = view as? SidebarContainerView { return container }
			cursor = view.superview
		}
		return nil
	}

	private func publishTileFrames() {
		guard let model, !model.isFrozenSnapshot else { return }
		let sidebar = enclosingSidebarContainer()
		let containerHeight = sidebar?.bounds.height ?? bounds.height
		var frames: [UUID: CGRect] = [:]
		frames.reserveCapacity(currentSlots.count)
		for slot in currentSlots {
			guard case .item(let fav, let isPlaceholder) = slot, !isPlaceholder,
			      let tileView = tileViewsByID[fav.id] else { continue }
			if let sidebar {
				let r = sidebar.convert(tileView.bounds, from: tileView)
				frames[fav.id] = CGRect(x: r.minX, y: max(0, containerHeight - r.maxY), width: r.width, height: r.height)
			} else {
				frames[fav.id] = tileView.frame
			}
		}
		if model.favoriteTileFramesInSidebar != frames {
			model.updateFavoriteTileFrames(frames)
		}
	}

	func favoriteSlotGeometries(
		inTopDownSuperviewHeight superviewHeight: CGFloat? = nil
	) -> [RestingGeometrySnapshot.FavoriteSlotGeometry] {
		let sidebar = enclosingSidebarContainer()
		let height = superviewHeight ?? sidebar?.bounds.height ?? bounds.height
		return currentSlots.compactMap { slot in
			guard case .item(let fav, let isPlaceholder) = slot, !isPlaceholder,
			      let tileView = tileViewsByID[fav.id] else { return nil }
			let rect: CGRect
			if let sidebar {
				let r = sidebar.convert(tileView.bounds, from: tileView)
				rect = CGRect(x: r.minX, y: max(0, height - r.maxY), width: r.width, height: r.height)
			} else {
				rect = tileView.frame
			}
			return RestingGeometrySnapshot.FavoriteSlotGeometry(itemID: fav.id, rect: rect)
		}
	}

	// MARK: - Pointer Hover & Direct Mouse Tracking (No super.mouseDown Modal Loop)

	override func mouseMoved(with event: NSEvent) {
		updateHoveredTile(at: convert(event.locationInWindow, from: nil))
	}

	override func mouseEntered(with event: NSEvent) {
		updateHoveredTile(at: convert(event.locationInWindow, from: nil))
	}

	override func mouseExited(with event: NSEvent) {
		setHoveredTileID(nil)
	}

	func syncHoverToCurrentMouseLocation() {
		guard let window, window.isVisible, (window.isKeyWindow || NSApp.isActive) else {
			setHoveredTileID(nil)
			return
		}
		let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
		guard visibleRect.contains(localPoint) else {
			setHoveredTileID(nil)
			return
		}
		updateHoveredTile(at: localPoint)
	}

	private func updateHoveredTile(at point: NSPoint) {
		let hit = tileView(at: point)
		setHoveredTileID(hit?.isPlaceholderSlot == false ? hit?.itemID : nil)
	}

	private func setHoveredTileID(_ newID: UUID?) {
		guard hoveredTileID != newID else { return }
		let oldID = hoveredTileID
		hoveredTileID = newID
		let animated = !DesignTokens.Motion.reduceMotion && window?.isVisible == true
		if let oldID { tileViewsByID[oldID]?.setHovered(false, animated: animated) }
		if let newID { tileViewsByID[newID]?.setHovered(true, animated: animated) }
	}

	func tileView(at pointInView: NSPoint) -> FavoriteTileCellView? {
		for (index, slot) in currentSlots.enumerated() where index < currentSlotRects.count {
			if currentSlotRects[index].contains(pointInView),
			   let view = tileViewsByID[slotViewKey(for: slot)] {
				return view
			}
		}
		return nil
	}
}
