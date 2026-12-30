import AppKit
import QuartzCore

// MARK: - Dying Row Snapshot Overlay & CoreAnimation Row Animator (Arc Tab-Close/Open Parity)

private final class OutlineDyingRowOverlayView: NSView {
	private let contentLayer = CALayer()
	private var clipMaskLayer: CALayer?

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	init(frame: NSRect, image: CGImage, scale: CGFloat) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = true
		layer?.zPosition = -1
		layer?.actions = [
			"opacity": NSNull(),
			"transform": NSNull(),
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull(),
			"zPosition": NSNull()
		]

		contentLayer.isGeometryFlipped = false
		contentLayer.frame = CGRect(origin: .zero, size: frame.size)
		contentLayer.contents = image
		contentLayer.contentsScale = max(1.0, scale)
		contentLayer.contentsGravity = .resize
		contentLayer.actions = [
			"opacity": NSNull(),
			"transform": NSNull(),
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		layer?.addSublayer(contentLayer)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	/// Installs a top-anchored clip mask whose height shrinks in exact 1:1 lockstep with
	/// the incoming surviving row sliding upward below, preventing any pixel of the dying row
	/// from ever bleeding behind a translucent active pill.
	func attachTopAnchoredClipMask(initialHeight: CGFloat) -> CALayer {
		let mask = CALayer()
		mask.backgroundColor = NSColor.black.cgColor
		mask.anchorPoint = CGPoint(x: 0.5, y: 0.0)
		mask.position = CGPoint(x: bounds.width * 0.5, y: 0.0)
		mask.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: initialHeight)
		mask.actions = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		layer?.mask = mask
		clipMaskLayer = mask
		return mask
	}

	/// Installs a bottom-anchored clip mask whose height shrinks from the top edge downward in
	/// exact 1:1 lockstep with an incoming surviving row sliding downward across the dying row
	/// (e.g. closing the bottom-most active tab while scrolled to the bottom).
	func attachBottomAnchoredClipMask(initialHeight: CGFloat) -> CALayer {
		let mask = CALayer()
		mask.backgroundColor = NSColor.black.cgColor
		mask.anchorPoint = CGPoint(x: 0.5, y: 1.0)
		mask.position = CGPoint(x: bounds.width * 0.5, y: bounds.height)
		mask.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: initialHeight)
		mask.actions = [
			"bounds": NSNull(),
			"position": NSNull(),
			"frame": NSNull()
		]
		layer?.mask = mask
		clipMaskLayer = mask
		return mask
	}

	func stopAllAnimations() {
		clipMaskLayer?.removeAllAnimations()
		contentLayer.removeAllAnimations()
		layer?.removeAllAnimations()
	}
}

final class SidebarOutlineRowAnimator {
	static let clippedRemovalFadeDuration: TimeInterval = 0.075
	static let standaloneRemovalFadeDuration: TimeInterval = 0.095
	static let insertionFadeDuration: TimeInterval = 0.12
	static let rowSlideDuration: TimeInterval = 0.15
	static let rowSlideTimingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0)
	static let fadeTimingFunction = CAMediaTimingFunction(name: .easeOut)

	private static let slideAnimationKey = "sidebarOutlineRowSlide"
	private static let fadeInAnimationKey = "sidebarOutlineRowFadeIn"
	private static let dyingFadeAnimationKey = "sidebarOutlineDyingFadeOut"
	private static let dyingClipMaskAnimationKey = "sidebarOutlineDyingClipHeight"

	struct CapturedDyingRow {
		let nodeID: OutlineRowNodeID
		let oldVisualFrame: NSRect
		let image: CGImage
		let scale: CGFloat
	}

	struct PreMutationState {
		let oldScrollY: CGFloat
		let oldVisualYByNodeID: [OutlineRowNodeID: CGFloat]
		let removedBands: [(minY: CGFloat, height: CGFloat)]
		let dyingRows: [CapturedDyingRow]
		let insertedNodeIDs: Set<OutlineRowNodeID>
	}

	private enum ClipCollapseDirection {
		case none
		case shrinkFromBottom
		case shrinkFromTop
	}

	private(set) var generation: UInt64 = 0
	private(set) var isAnimating: Bool = false
	private(set) var lastAnimatedRemovalCount: Int = 0
	private(set) var lastAnimatedClippedRemovalCount: Int = 0
	private(set) var lastAnimatedSlideCount: Int = 0
	private(set) var lastAnimatedInsertionCount: Int = 0

	private var slidingRows: [WeakBox<NSTableRowView>] = []
	private var fadingInRows: [WeakBox<NSTableRowView>] = []
	private var activeDyingOverlays: [OutlineDyingRowOverlayView] = []

	var activeDyingOverlayCount: Int { activeDyingOverlays.count }
	var activeDyingOverlayViews: [NSView] { activeDyingOverlays }

	func capturePreMutationState(
		in outlineView: NSOutlineView,
		removedNodeIDs: Set<OutlineRowNodeID>,
		insertedNodeIDs: Set<OutlineRowNodeID>
	) -> PreMutationState {
		let scrollY = outlineView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
		let visibleRect = outlineView.visibleRect
		let scale = outlineView.window?.backingScaleFactor ?? 2.0

		var oldVisualYByNodeID: [OutlineRowNodeID: CGFloat] = [:]
		var removedBands: [(minY: CGFloat, height: CGFloat)] = []
		var dyingRows: [CapturedDyingRow] = []

		// Detect in-place split-group dissolution (2-pane split -> 1 surviving tab at the same slot)
		// so we do not flash a 2-slot ghost behind the surviving single tab.
		var dissolvedSplitGroupIDs: Set<OutlineRowNodeID> = []
		for row in 0..<outlineView.numberOfRows {
			guard let rowItem = outlineView.item(atRow: row) as? OutlineRowItem else { continue }
			if removedNodeIDs.contains(rowItem.nodeID),
			   case .splitGroup(_, let members, _) = rowItem.node,
			   members.contains(where: { insertedNodeIDs.contains(.tab($0.id)) }) {
				dissolvedSplitGroupIDs.insert(rowItem.nodeID)
			}
		}

		for row in 0..<outlineView.numberOfRows {
			guard let rowItem = outlineView.item(atRow: row) as? OutlineRowItem else { continue }
			let rowRect = outlineView.rect(ofRow: row)
			let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false)
			let presentationDeltaY = rowView?.layer?.presentation()?.transform.m42 ?? 0
			let visualY = rowRect.minY + presentationDeltaY

			oldVisualYByNodeID[rowItem.nodeID] = visualY

			if case .splitGroup(_, let members, _) = rowItem.node {
				for member in members where insertedNodeIDs.contains(.tab(member.id)) {
					oldVisualYByNodeID[.tab(member.id)] = visualY
				}
			}

			guard removedNodeIDs.contains(rowItem.nodeID) else { continue }
			removedBands.append((minY: visualY, height: rowRect.height))

			guard !dissolvedSplitGroupIDs.contains(rowItem.nodeID),
			      let rowView,
			      rowRect.intersects(visibleRect) else {
				continue
			}
			// Strip active/hover pill, shadow, and trailing close button before snapshotting
			// so a closing active tab never collides with the newly active tab's pill.
			prepareRowForRemovalSnapshot(rowView)
			guard let image = snapshotRowView(rowView) else { continue }
			let visualFrame = NSRect(x: rowRect.minX, y: visualY, width: rowRect.width, height: rowRect.height)
			dyingRows.append(CapturedDyingRow(
				nodeID: rowItem.nodeID,
				oldVisualFrame: visualFrame,
				image: image,
				scale: scale
			))
		}

		return PreMutationState(
			oldScrollY: scrollY,
			oldVisualYByNodeID: oldVisualYByNodeID,
			removedBands: removedBands,
			dyingRows: dyingRows,
			insertedNodeIDs: insertedNodeIDs
		)
	}

	/// Clears any in-flight slide/fade-in transforms on live rows right before applying a new
	/// structural diff while letting previously spawned dying-row ghosts finish fading out cleanly.
	func prepareForMutation() {
		generation &+= 1
		isAnimating = false
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for box in slidingRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: Self.slideAnimationKey)
			row.layer?.transform = CATransform3DIdentity
		}
		for box in fadingInRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: Self.fadeInAnimationKey)
			row.layer?.opacity = 1.0
		}
		slidingRows.removeAll()
		fadingInRows.removeAll()
		CATransaction.commit()
	}

	func animatePostMutation(
		in outlineView: NSOutlineView,
		preState: PreMutationState,
		context: SidebarOutlineRenderContext,
		onComplete: (() -> Void)? = nil
	) {
		generation &+= 1
		let expectedGen = generation
		let newScrollY = outlineView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
		let scrollShift = preState.oldScrollY - newScrollY

		var nextSlidingRows: [(row: NSTableRowView, newMinY: CGFloat, newMaxY: CGFloat, deltaY: CGFloat)] = []
		var nextFadingInRows: [NSTableRowView] = []

		for row in 0..<outlineView.numberOfRows {
			guard let rowItem = outlineView.item(atRow: row) as? OutlineRowItem,
			      let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) else {
				continue
			}
			let rowRect = outlineView.rect(ofRow: row)
			let newY = rowRect.minY
			let newMaxY = rowRect.maxY
			if let oldVisualY = preState.oldVisualYByNodeID[rowItem.nodeID] {
				let oldScreenY = oldVisualY - preState.oldScrollY
				let newScreenY = newY - newScrollY
				let deltaY = oldScreenY - newScreenY
				if abs(deltaY) > 0.5 {
					nextSlidingRows.append((rowView, newY, newMaxY, deltaY))
				}
			} else if preState.insertedNodeIDs.contains(rowItem.nodeID) {
				let hiddenForLanding = rowItem.node.primaryItemID.map { context.isHiddenForLanding($0) } ?? false
				if !hiddenForLanding {
					nextFadingInRows.append(rowView)
				}
			} else if !preState.removedBands.isEmpty {
				// Newly materialized bottom row scrolled up into view after rows above were removed.
				let removedAbove = preState.removedBands.reduce(CGFloat(0)) { partial, band in
					band.minY <= newY + partial + 0.5 ? (partial + band.height) : partial
				}
				let deltaY = removedAbove - scrollShift
				if abs(deltaY) > 0.5 {
					nextSlidingRows.append((rowView, newY, newMaxY, deltaY))
				}
			}
		}

		var spawnedGhosts: [(overlay: OutlineDyingRowOverlayView, clipDirection: ClipCollapseDirection)] = []
		var clippedCount = 0
		for dying in preState.dyingRows {
			let adjustedFrame = NSRect(
				x: dying.oldVisualFrame.minX,
				y: dying.oldVisualFrame.minY - scrollShift,
				width: dying.oldVisualFrame.width,
				height: dying.oldVisualFrame.height
			)
			// Check whether any surviving row slides upward OR downward into/across this dying row's band.
			let hasUpwardIncomingRow = nextSlidingRows.contains { entry in
				entry.deltaY > 0.5
					&& entry.newMinY < adjustedFrame.maxY - 0.5
					&& (entry.newMinY + entry.deltaY) > adjustedFrame.minY + 0.5
			}
			let hasDownwardIncomingRow = nextSlidingRows.contains { entry in
				entry.deltaY < -0.5
					&& entry.newMaxY > adjustedFrame.minY + 0.5
					&& (entry.newMinY + entry.deltaY) < adjustedFrame.maxY - 0.5
			}
			let clipDirection: ClipCollapseDirection
			if hasUpwardIncomingRow {
				clipDirection = .shrinkFromBottom
			} else if hasDownwardIncomingRow {
				clipDirection = .shrinkFromTop
			} else {
				clipDirection = .none
			}
			let overlay = OutlineDyingRowOverlayView(frame: adjustedFrame, image: dying.image, scale: dying.scale)
			outlineView.addSubview(overlay, positioned: .below, relativeTo: nil)
			activeDyingOverlays.append(overlay)
			spawnedGhosts.append((overlay, clipDirection))
			if clipDirection != .none { clippedCount += 1 }
		}

		lastAnimatedRemovalCount = spawnedGhosts.count
		lastAnimatedClippedRemovalCount = clippedCount
		lastAnimatedSlideCount = nextSlidingRows.count
		lastAnimatedInsertionCount = nextFadingInRows.count

		guard !spawnedGhosts.isEmpty || !nextSlidingRows.isEmpty || !nextFadingInRows.isEmpty else {
			isAnimating = !activeDyingOverlays.isEmpty
			onComplete?()
			return
		}

		isAnimating = true
		slidingRows = nextSlidingRows.map { WeakBox($0.row) }
		fadingInRows = nextFadingInRows.map(WeakBox.init)

		// 1. Dying rows: pill-stripped atomic fade-out in place, plus lockstep bottom-edge clip
		// mask whenever a surviving row glides upward into the closing row's slot.
		if !spawnedGhosts.isEmpty {
			let overlays = spawnedGhosts.map(\.overlay)
			CATransaction.begin()
			CATransaction.setCompletionBlock { [weak self] in
				guard let self else { return }
				for ghost in overlays {
					ghost.stopAllAnimations()
					ghost.removeFromSuperview()
					self.activeDyingOverlays.removeAll { $0 === ghost }
				}
				if self.generation == expectedGen && self.slidingRows.isEmpty && self.fadingInRows.isEmpty {
					self.isAnimating = !self.activeDyingOverlays.isEmpty
				}
			}
			for entry in spawnedGhosts {
				let ghost = entry.overlay
				let fadeDuration = entry.clipDirection != .none ? Self.clippedRemovalFadeDuration : Self.standaloneRemovalFadeDuration

				CATransaction.begin()
				CATransaction.setDisableActions(true)
				ghost.layer?.opacity = 0.0
				let maskLayer: CALayer?
				switch entry.clipDirection {
				case .shrinkFromBottom:
					let mask = ghost.attachTopAnchoredClipMask(initialHeight: ghost.bounds.height)
					mask.bounds = CGRect(x: 0, y: 0, width: ghost.bounds.width, height: 0.0)
					maskLayer = mask
				case .shrinkFromTop:
					let mask = ghost.attachBottomAnchoredClipMask(initialHeight: ghost.bounds.height)
					mask.bounds = CGRect(x: 0, y: 0, width: ghost.bounds.width, height: 0.0)
					maskLayer = mask
				case .none:
					maskLayer = nil
				}
				CATransaction.commit()

				let fade = CABasicAnimation(keyPath: "opacity")
				fade.fromValue = 1.0
				fade.toValue = 0.0
				fade.duration = fadeDuration
				fade.timingFunction = Self.fadeTimingFunction
				fade.fillMode = .backwards
				ghost.layer?.add(fade, forKey: Self.dyingFadeAnimationKey)

				if let maskLayer {
					let clipCollapse = CABasicAnimation(keyPath: "bounds.size.height")
					clipCollapse.fromValue = ghost.bounds.height
					clipCollapse.toValue = 0.0
					clipCollapse.duration = Self.rowSlideDuration
					clipCollapse.timingFunction = Self.rowSlideTimingFunction
					clipCollapse.fillMode = .backwards
					maskLayer.add(clipCollapse, forKey: Self.dyingClipMaskAnimationKey)
				}
			}
			CATransaction.commit()
		}

		// 2. Surviving rows glide smoothly + newly inserted rows fade in cleanly.
		if !nextSlidingRows.isEmpty || !nextFadingInRows.isEmpty {
			CATransaction.begin()
			CATransaction.setCompletionBlock { [weak self] in
				guard let self, self.generation == expectedGen else { return }
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				for box in self.slidingRows {
					box.value?.layer?.removeAnimation(forKey: Self.slideAnimationKey)
					box.value?.layer?.transform = CATransform3DIdentity
				}
				for box in self.fadingInRows {
					box.value?.layer?.removeAnimation(forKey: Self.fadeInAnimationKey)
					box.value?.layer?.opacity = 1.0
				}
				self.slidingRows.removeAll()
				self.fadingInRows.removeAll()
				self.isAnimating = !self.activeDyingOverlays.isEmpty
				CATransaction.commit()
				onComplete?()
			}

			for entry in nextSlidingRows {
				entry.row.wantsLayer = true
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				entry.row.layer?.transform = CATransform3DIdentity
				CATransaction.commit()

				let slide = CABasicAnimation(keyPath: "transform.translation.y")
				slide.fromValue = entry.deltaY
				slide.toValue = 0.0
				slide.duration = Self.rowSlideDuration
				slide.timingFunction = Self.rowSlideTimingFunction
				slide.fillMode = .backwards
				entry.row.layer?.add(slide, forKey: Self.slideAnimationKey)
			}

			for row in nextFadingInRows {
				row.wantsLayer = true
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				row.layer?.opacity = 1.0
				CATransaction.commit()

				let fadeIn = CABasicAnimation(keyPath: "opacity")
				fadeIn.fromValue = 0.0
				fadeIn.toValue = 1.0
				fadeIn.duration = Self.insertionFadeDuration
				fadeIn.timingFunction = Self.fadeTimingFunction
				fadeIn.fillMode = .backwards
				row.layer?.add(fadeIn, forKey: Self.fadeInAnimationKey)
			}
			CATransaction.commit()
		} else {
			DispatchQueue.main.asyncAfter(deadline: .now() + Self.standaloneRemovalFadeDuration + 0.01) { [weak self] in
				guard let self, self.generation == expectedGen else { return }
				onComplete?()
			}
		}
	}

	func cancelAndSnapToFinalState() {
		generation &+= 1
		isAnimating = false
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for ghost in activeDyingOverlays {
			ghost.stopAllAnimations()
			ghost.removeFromSuperview()
		}
		activeDyingOverlays.removeAll()
		for box in slidingRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: Self.slideAnimationKey)
			row.layer?.transform = CATransform3DIdentity
		}
		for box in fadingInRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: Self.fadeInAnimationKey)
			row.layer?.opacity = 1.0
		}
		slidingRows.removeAll()
		fadingInRows.removeAll()
		CATransaction.commit()
	}

	private func prepareRowForRemovalSnapshot(_ rowView: NSTableRowView) {
		for subview in rowView.subviews {
			if let tabCell = subview as? SidebarTabRowCellView {
				tabCell.prepareForRemovalSnapshot()
			} else if let folderCell = subview as? SidebarFolderRowCellView {
				folderCell.prepareForRemovalSnapshot()
			} else if let splitCell = subview as? SidebarSplitRowCellView {
				splitCell.prepareForRemovalSnapshot()
			}
		}
		rowView.layoutSubtreeIfNeeded()
	}

	private func snapshotRowView(_ rowView: NSTableRowView) -> CGImage? {
		let bounds = rowView.bounds
		guard bounds.width > 1, bounds.height > 1 else { return nil }
		guard let rep = rowView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
		rowView.cacheDisplay(in: bounds, to: rep)
		return rep.cgImage
	}
}
