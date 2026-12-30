import AppKit
import QuartzCore

// MARK: - WeakBox Tracking & Dual-Regime Critically Damped Folder Drawer Animator

final class WeakBox<Value: AnyObject> {
	weak var value: Value?
	init(_ value: Value) { self.value = value }
}

final class FolderDrawerClipView: NSView {
	private let snapshotLayer = CALayer()
	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	init(frame: NSRect, image: CGImage, scale: CGFloat) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = true
		snapshotLayer.frame = CGRect(origin: .zero, size: frame.size)
		snapshotLayer.contents = image
		snapshotLayer.contentsScale = max(1.0, scale)
		snapshotLayer.contentsGravity = .topLeft
		snapshotLayer.actions = ["transform": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
		layer?.addSublayer(snapshotLayer)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var contentLayer: CALayer { snapshotLayer }
}

final class SidebarFolderDrawerAnimator {
	enum CollapseRegime: Equatable {
		case scrollable
		case nearScrollBottom
	}

	static let springDuration: TimeInterval = 0.22
	static let springStiffness: CGFloat = 520.0
	static let springDamping: CGFloat = 2.0 * sqrt(520.0)

	private(set) var generation: UInt64 = 0
	private(set) var isAnimating: Bool = false
	private(set) var lastCollapseRegime: CollapseRegime?
	var allowsOffscreenAnimationForTesting: Bool = false
	private var animatedRows: [WeakBox<NSTableRowView>] = []
	private var hiddenChildRows: [WeakBox<NSTableRowView>] = []
	private weak var activeOutlineView: NSOutlineView?
	private(set) weak var activeClipView: FolderDrawerClipView?
	private var pendingCollapseCommit: (() -> Void)?

	static func collapseRegime(remainingScrollBelow: CGFloat, drawerHeight: CGFloat) -> CollapseRegime {
		remainingScrollBelow >= drawerHeight ? .scrollable : .nearScrollBottom
	}

	static func visibleDrawerHeight(
		drawerHeight: CGFloat,
		visibleRectMaxY: CGFloat,
		folderRowMaxY: CGFloat
	) -> CGFloat {
		min(max(0, drawerHeight), max(0, visibleRectMaxY - folderRowMaxY))
	}

	static func drawerSpringAnimation(from: CGFloat, to: CGFloat) -> CASpringAnimation {
		let spring = CASpringAnimation(keyPath: "transform.translation.y")
		spring.mass = 1.0
		spring.stiffness = springStiffness
		spring.damping = springDamping
		spring.fromValue = from
		spring.toValue = to
		spring.duration = springDuration
		spring.fillMode = .backwards
		return spring
	}

	func animateToggle(
		item: OutlineRowItem,
		isCollapsed: Bool,
		in outlineView: NSOutlineView,
		animated: Bool,
		commitOutlineMutation: @escaping () -> Void
	) {
		cancelAndSnapToFinalState()

		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let outlineAllowsOffscreen = (outlineView as? SidebarOutlineView)?.allowsOffscreenAnimationForTesting == true
		let canAnimate = animated
			&& !reduceMotion
			&& (outlineView.window?.isVisible == true || allowsOffscreenAnimationForTesting || outlineAllowsOffscreen)
		guard canAnimate else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			commitOutlineMutation()
			outlineView.layoutSubtreeIfNeeded()
			CATransaction.commit()
			return
		}

		if isCollapsed {
			animateCollapse(item: item, in: outlineView, commitCollapse: commitOutlineMutation)
		} else {
			animateExpand(item: item, in: outlineView, commitExpand: commitOutlineMutation)
		}
	}

	func cancelAndSnapToFinalState() {
		let hadActive = isAnimating || pendingCollapseCommit != nil || activeClipView != nil
		generation &+= 1
		isAnimating = false

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if let pending = pendingCollapseCommit {
			pendingCollapseCommit = nil
			pending()
			activeOutlineView?.layoutSubtreeIfNeeded()
		}
		activeClipView?.layer?.removeAllAnimations()
		activeClipView?.layer?.transform = CATransform3DIdentity
		activeClipView?.contentLayer.removeAllAnimations()
		activeClipView?.removeFromSuperview()
		activeClipView = nil

		for box in animatedRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: "folderDrawerSlide")
			row.layer?.transform = CATransform3DIdentity
			row.alphaValue = 1.0
		}
		for box in hiddenChildRows {
			guard let row = box.value else { continue }
			row.layer?.removeAllAnimations()
			row.layer?.transform = CATransform3DIdentity
			row.alphaValue = 1.0
		}
		animatedRows.removeAll()
		hiddenChildRows.removeAll()
		activeOutlineView = nil
		CATransaction.commit()

		_ = hadActive
	}

	// MARK: - Dual-Regime Collapse

	private func animateCollapse(
		item: OutlineRowItem,
		in outlineView: NSOutlineView,
		commitCollapse: @escaping () -> Void
	) {
		let folderRow = outlineView.row(forItem: item)
		guard folderRow >= 0 else {
			commitCollapse()
			return
		}
		let childRows = descendantRowRange(of: item, folderRow: folderRow, in: outlineView)
		guard !childRows.isEmpty else {
			commitCollapse()
			return
		}

		let folderRect = outlineView.rect(ofRow: folderRow)
		let lastChildRect = outlineView.rect(ofRow: childRows.upperBound - 1)
		let drawerHeight = max(0, lastChildRect.maxY - folderRect.maxY)
		let visibleRect = outlineView.visibleRect
		let visibleHeight = Self.visibleDrawerHeight(
			drawerHeight: drawerHeight,
			visibleRectMaxY: visibleRect.maxY,
			folderRowMaxY: folderRect.maxY
		)
		guard visibleHeight > 1 else {
			commitCollapse()
			return
		}

		let remainingScrollBelow = max(0, outlineView.bounds.maxY - visibleRect.maxY)
		let regime = Self.collapseRegime(remainingScrollBelow: remainingScrollBelow, drawerHeight: drawerHeight)
		lastCollapseRegime = regime

		let scale = outlineView.window?.backingScaleFactor ?? 2.0

		switch regime {
		case .scrollable:
			let snapshotRect = NSRect(x: 0, y: folderRect.maxY, width: outlineView.bounds.width, height: visibleHeight)
			guard let image = snapshotVisibleChildren(in: snapshotRect, of: outlineView) else {
				commitCollapse()
				return
			}

			// Regime A: commit collapse & materialize newly exposed bottom rows FIRST.
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			commitCollapse()
			outlineView.layoutSubtreeIfNeeded()
			CATransaction.commit()

			generation &+= 1
			let expectedGen = generation
			activeOutlineView = outlineView
			isAnimating = true

			let clipView = FolderDrawerClipView(frame: snapshotRect, image: image, scale: scale)
			outlineView.addSubview(clipView)
			activeClipView = clipView

			let lowerRows = materializedRowViews(afterRow: folderRow, in: outlineView)
			animatedRows = lowerRows.map(WeakBox.init)

			runDrawerSpring(
				generation: expectedGen,
				clipView: clipView,
				clipFromY: 0,
				clipToY: -visibleHeight,
				lowerRows: lowerRows,
				lowerFromY: visibleHeight,
				lowerToY: 0,
				completion: nil
			)

		case .nearScrollBottom:
			// Regime B: snapshot the FULL drawerHeight (including off-viewport child rows when
			// visibleHeight < drawerHeight) so the bottom of the collapsing children stays glued
			// 1:1 to the top of lowerRows with zero blank void at every intermediate frame.
			let fullDrawerHeight = drawerHeight
			let fullImage: CGImage?
			if fullDrawerHeight <= visibleHeight + 0.5 {
				let snapshotRect = NSRect(x: 0, y: folderRect.maxY, width: outlineView.bounds.width, height: fullDrawerHeight)
				fullImage = snapshotVisibleChildren(in: snapshotRect, of: outlineView)
			} else {
				fullImage = snapshotFullDrawerChildren(
					childRows: childRows,
					folderBottomY: folderRect.maxY,
					drawerHeight: fullDrawerHeight,
					in: outlineView
				)
			}
			guard let image = fullImage else {
				commitCollapse()
				return
			}

			// Commit collapse and clamp scroll origin FIRST so invisible child rows cannot absorb
			// clicks mid-animation, then animate upper rows (-scrollShift -> 0), clipView frame
			// (-scrollShift -> 0), clipView content (0 -> -drawerHeight), and lower rows
			// (drawerHeight - scrollShift -> 0) so every row starts at its exact pre-collapse
			// visual position and meets with 0.0pt gap at every progress p in [0, 1].
			let scrollView = outlineView.enclosingScrollView
			let oldScrollY = scrollView?.contentView.bounds.origin.y ?? 0

			CATransaction.begin()
			CATransaction.setDisableActions(true)
			commitCollapse()
			outlineView.layoutSubtreeIfNeeded()
			var newScrollY = oldScrollY
			if let scrollView {
				let docHeight = outlineView.bounds.height
				let maxOriginY = max(0, docHeight - scrollView.contentView.bounds.height)
				if oldScrollY > maxOriginY {
					newScrollY = maxOriginY
					scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxOriginY))
					scrollView.reflectScrolledClipView(scrollView.contentView)
					outlineView.layoutSubtreeIfNeeded()
				}
			}
			CATransaction.commit()

			let scrollShift = max(0, oldScrollY - newScrollY)
			let lowerFromY = fullDrawerHeight - scrollShift
			let upperFromY = -scrollShift

			let resolvedFolderRow = outlineView.row(forItem: item)
			guard resolvedFolderRow >= 0 else { return }

			generation &+= 1
			let expectedGen = generation
			activeOutlineView = outlineView
			isAnimating = true

			let postFolderRect = outlineView.rect(ofRow: resolvedFolderRow)
			let postClipRect = NSRect(x: 0, y: postFolderRect.maxY, width: outlineView.bounds.width, height: fullDrawerHeight)
			let clipView = FolderDrawerClipView(frame: postClipRect, image: image, scale: scale)
			outlineView.addSubview(clipView)
			activeClipView = clipView

			let upperRows = materializedRowViews(in: 0...resolvedFolderRow, of: outlineView)
			let lowerRows = materializedRowViews(afterRow: resolvedFolderRow, in: outlineView)
			animatedRows = (upperRows + lowerRows).map(WeakBox.init)

			CATransaction.begin()
			CATransaction.setCompletionBlock { [weak self] in
				guard let self, self.generation == expectedGen else { return }
				self.finishCleanly(expectedGeneration: expectedGen)
			}
			CATransaction.setDisableActions(true)
			clipView.layer?.transform = CATransform3DIdentity
			clipView.contentLayer.transform = CATransform3DMakeTranslation(0, -fullDrawerHeight, 0)
			for row in upperRows {
				row.wantsLayer = true
				row.layer?.transform = CATransform3DIdentity
			}
			for row in lowerRows {
				row.wantsLayer = true
				row.layer?.transform = CATransform3DIdentity
			}
			CATransaction.setDisableActions(false)

			if abs(upperFromY) > 0.25 {
				let clipFrameSpring = Self.drawerSpringAnimation(from: upperFromY, to: 0)
				clipView.layer?.add(clipFrameSpring, forKey: "folderDrawerClipFrame")
				let upperSpring = Self.drawerSpringAnimation(from: upperFromY, to: 0)
				for row in upperRows {
					row.layer?.add(upperSpring, forKey: "folderDrawerSlide")
				}
			}
			clipView.contentLayer.add(Self.drawerSpringAnimation(from: 0, to: -fullDrawerHeight), forKey: "folderDrawerClip")
			if abs(lowerFromY) > 0.25 {
				let lowerSpring = Self.drawerSpringAnimation(from: lowerFromY, to: 0)
				for row in lowerRows {
					row.layer?.add(lowerSpring, forKey: "folderDrawerSlide")
				}
			}
			CATransaction.commit()
		}
	}

	// MARK: - Expand

	private func animateExpand(
		item: OutlineRowItem,
		in outlineView: NSOutlineView,
		commitExpand: @escaping () -> Void
	) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		commitExpand()
		outlineView.layoutSubtreeIfNeeded()
		CATransaction.commit()

		let folderRow = outlineView.row(forItem: item)
		guard folderRow >= 0 else { return }
		let childRows = descendantRowRange(of: item, folderRow: folderRow, in: outlineView)
		guard !childRows.isEmpty else { return }

		let folderRect = outlineView.rect(ofRow: folderRow)
		let lastChildRect = outlineView.rect(ofRow: childRows.upperBound - 1)
		let drawerHeight = max(0, lastChildRect.maxY - folderRect.maxY)
		let visibleHeight = Self.visibleDrawerHeight(
			drawerHeight: drawerHeight,
			visibleRectMaxY: outlineView.visibleRect.maxY,
			folderRowMaxY: folderRect.maxY
		)
		guard visibleHeight > 1 else { return }

		// Snapshot BEFORE setting child rows to alphaValue = 0!
		let snapshotRect = NSRect(x: 0, y: folderRect.maxY, width: outlineView.bounds.width, height: visibleHeight)
		guard let image = snapshotVisibleChildren(in: snapshotRect, of: outlineView) else { return }
		let scale = outlineView.window?.backingScaleFactor ?? 2.0

		let childRowViews = childRows.compactMap { outlineView.rowView(atRow: $0, makeIfNecessary: false) }
		let lowerRows = materializedRowViews(afterRow: childRows.upperBound - 1, in: outlineView)

		generation &+= 1
		let expectedGen = generation
		activeOutlineView = outlineView
		isAnimating = true
		hiddenChildRows = childRowViews.map(WeakBox.init)
		animatedRows = lowerRows.map(WeakBox.init)

		for rowView in childRowViews {
			rowView.alphaValue = 0
		}
		let clipView = FolderDrawerClipView(frame: snapshotRect, image: image, scale: scale)
		outlineView.addSubview(clipView)
		activeClipView = clipView

		runDrawerSpring(
			generation: expectedGen,
			clipView: clipView,
			clipFromY: -visibleHeight,
			clipToY: 0,
			lowerRows: lowerRows,
			lowerFromY: -visibleHeight,
			lowerToY: 0,
			completion: nil
		)
	}

	// MARK: - Helpers

	private func runDrawerSpring(
		generation expectedGen: UInt64,
		clipView: FolderDrawerClipView,
		clipFromY: CGFloat,
		clipToY: CGFloat,
		lowerRows: [NSTableRowView],
		lowerFromY: CGFloat,
		lowerToY: CGFloat,
		completion: (() -> Void)?
	) {
		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.generation == expectedGen else { return }
			completion?()
			self.finishCleanly(expectedGeneration: expectedGen)
		}
		CATransaction.setDisableActions(true)
		clipView.contentLayer.transform = CATransform3DMakeTranslation(0, clipToY, 0)
		for row in lowerRows {
			row.wantsLayer = true
			row.layer?.transform = CATransform3DMakeTranslation(0, lowerToY, 0)
		}
		CATransaction.setDisableActions(false)

		clipView.contentLayer.add(Self.drawerSpringAnimation(from: clipFromY, to: clipToY), forKey: "folderDrawerClip")
		let rowSpring = Self.drawerSpringAnimation(from: lowerFromY, to: lowerToY)
		for row in lowerRows {
			row.layer?.add(rowSpring, forKey: "folderDrawerSlide")
		}
		CATransaction.commit()
	}

	private func finishCleanly(expectedGeneration: UInt64) {
		guard generation == expectedGeneration else { return }
		isAnimating = false
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		activeClipView?.layer?.removeAllAnimations()
		activeClipView?.layer?.transform = CATransform3DIdentity
		activeClipView?.contentLayer.removeAllAnimations()
		activeClipView?.removeFromSuperview()
		activeClipView = nil
		for box in animatedRows {
			guard let row = box.value else { continue }
			row.layer?.removeAnimation(forKey: "folderDrawerSlide")
			row.layer?.transform = CATransform3DIdentity
			row.alphaValue = 1.0
		}
		for box in hiddenChildRows {
			guard let row = box.value else { continue }
			row.layer?.removeAllAnimations()
			row.layer?.transform = CATransform3DIdentity
			row.alphaValue = 1.0
		}
		animatedRows.removeAll()
		hiddenChildRows.removeAll()
		activeOutlineView = nil
		CATransaction.commit()
	}

	private func descendantRowRange(
		of folderItem: OutlineRowItem,
		folderRow: Int,
		in outlineView: NSOutlineView
	) -> Range<Int> {
		let folderLevel = outlineView.level(forRow: folderRow)
		var endRow = folderRow + 1
		let total = outlineView.numberOfRows
		while endRow < total && outlineView.level(forRow: endRow) > folderLevel {
			endRow += 1
		}
		return (folderRow + 1)..<endRow
	}

	private func materializedRowViews(afterRow startRow: Int, in outlineView: NSOutlineView) -> [NSTableRowView] {
		let total = outlineView.numberOfRows
		guard startRow + 1 < total else { return [] }
		return materializedRowViews(in: (startRow + 1)...(total - 1), of: outlineView)
	}

	private func materializedRowViews(in range: ClosedRange<Int>, of outlineView: NSOutlineView) -> [NSTableRowView] {
		let total = outlineView.numberOfRows
		guard total > 0 else { return [] }
		let lower = max(0, range.lowerBound)
		let upper = min(total - 1, range.upperBound)
		guard lower <= upper else { return [] }
		var result: [NSTableRowView] = []
		for row in lower...upper {
			if let view = outlineView.rowView(atRow: row, makeIfNecessary: false) {
				result.append(view)
			}
		}
		return result
	}

	private func snapshotVisibleChildren(in rect: NSRect, of outlineView: NSOutlineView) -> CGImage? {
		guard rect.width > 1, rect.height > 1 else { return nil }
		guard let rep = outlineView.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
		outlineView.cacheDisplay(in: rect, to: rep)
		return rep.cgImage
	}

	private func snapshotFullDrawerChildren(
		childRows: Range<Int>,
		folderBottomY: CGFloat,
		drawerHeight: CGFloat,
		in outlineView: NSOutlineView
	) -> CGImage? {
		let width = outlineView.bounds.width
		guard width > 1, drawerHeight > 1, drawerHeight <= 4096 else {
			return snapshotVisibleChildren(
				in: NSRect(x: 0, y: folderBottomY, width: width, height: min(drawerHeight, max(1, outlineView.visibleRect.maxY - folderBottomY))),
				of: outlineView
			)
		}
		let scale = max(1.0, outlineView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
		let pixW = max(1, Int(ceil(width * scale)))
		let pixH = max(1, Int(ceil(drawerHeight * scale)))
		guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
		      let cgCtx = CGContext(
		      	data: nil,
		      	width: pixW,
		      	height: pixH,
		      	bitsPerComponent: 8,
		      	bytesPerRow: pixW * 4,
		      	space: colorSpace,
		      	bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		      ) else {
			return nil
		}
		cgCtx.scaleBy(x: scale, y: scale)

		for row in childRows {
			let rowRect = outlineView.rect(ofRow: row)
			guard rowRect.width > 1, rowRect.height > 1 else { continue }
			guard let rowView = outlineView.rowView(atRow: row, makeIfNecessary: true) else { continue }
			if outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) != nil {
				rowView.frame = rowRect
				rowView.layoutSubtreeIfNeeded()
			}
			guard let rowRep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) else { continue }
			rowView.cacheDisplay(in: rowView.bounds, to: rowRep)
			guard let rowCG = rowRep.cgImage else { continue }

			// Composite in point coordinates (cgCtx is already scaled by `scale`, y=0 at bottom):
			let offsetFromTop = rowRect.minY - folderBottomY
			let cgY = drawerHeight - offsetFromTop - rowRect.height
			let destRect = CGRect(
				x: rowRect.minX,
				y: cgY,
				width: rowRect.width,
				height: rowRect.height
			)
			cgCtx.draw(rowCG, in: destRect)
		}

		return cgCtx.makeImage()
	}
}
