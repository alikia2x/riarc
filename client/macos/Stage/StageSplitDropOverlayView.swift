import AppKit

enum StageSplitDropTarget: Equatable, Sendable {
	case createSplit(anchorItemID: UUID, slotIndex: Int)
	case insertIntoSplit(groupID: UUID, anchorItemID: UUID, slotIndex: Int)
	case reorderInSplit(groupID: UUID, draggedItemID: UUID, targetSlotIndex: Int)
}

struct StageSplitDropContext: Equatable {
	let draggedItemID: UUID
	let dragToken: UUID?
	let activeSplitGroupID: UUID?
	let activePaneIDs: [UUID]
	let activePaneFrames: [CGRect]
	let orientation: SplitOrientation
	let maxPaneCount: Int

	init(
		draggedItemID: UUID,
		dragToken: UUID? = nil,
		activeSplitGroupID: UUID? = nil,
		activePaneIDs: [UUID],
		activePaneFrames: [CGRect] = [],
		orientation: SplitOrientation = .horizontal,
		maxPaneCount: Int = SplitGroupRecord.maxPaneCount
	) {
		self.draggedItemID = draggedItemID
		self.dragToken = dragToken
		self.activeSplitGroupID = activeSplitGroupID
		self.activePaneIDs = activePaneIDs
		self.activePaneFrames = activePaneFrames
		self.orientation = orientation
		self.maxPaneCount = maxPaneCount
	}

	var canAcceptAnyDrop: Bool {
		guard !activePaneIDs.isEmpty else { return false }
		if activePaneIDs.count == 1 {
			return activePaneIDs[0] != draggedItemID
		}
		guard activeSplitGroupID != nil else { return false }
		if activePaneIDs.contains(draggedItemID) {
			return activePaneIDs.count >= 2
		}
		return activePaneIDs.count < maxPaneCount
	}
}

struct StageSplitDropResolution: Equatable {
	let target: StageSplitDropTarget
	let highlightRect: CGRect
	let orientation: SplitOrientation
	let isReorder: Bool
}

enum StageSplitDropGeometry {
	static let edgeInset: CGFloat = 10
	static let centerGap: CGFloat = 8

	static func resolve(
		point: CGPoint,
		stageBounds: CGRect,
		context: StageSplitDropContext
	) -> StageSplitDropResolution? {
		guard stageBounds.width > 1,
		      stageBounds.height > 1,
		      stageBounds.contains(point),
		      context.canAcceptAnyDrop else {
			return nil
		}

		// Single-pane mode: Left half (slot 0) or Right half (slot 1)
		if context.activePaneIDs.count == 1 {
			let anchorID = context.activePaneIDs[0]
			guard anchorID != context.draggedItemID else { return nil }
			let xFraction = (point.x - stageBounds.minX) / stageBounds.width
			let slotIndex = xFraction < 0.5 ? 0 : 1
			let inset = min(edgeInset, min(stageBounds.width, stageBounds.height) * 0.08)
			let usableWidth = max(1, stageBounds.width - inset * 2 - centerGap)
			let halfWidth = usableWidth / 2
			let x = slotIndex == 0
				? stageBounds.minX + inset
				: stageBounds.minX + inset + halfWidth + centerGap
			let rect = CGRect(
				x: x.rounded(),
				y: (stageBounds.minY + inset).rounded(),
				width: halfWidth.rounded(),
				height: max(1, stageBounds.height - inset * 2).rounded()
			)
			return StageSplitDropResolution(
				target: .createSplit(anchorItemID: anchorID, slotIndex: slotIndex),
				highlightRect: rect,
				orientation: .horizontal,
				isReorder: false
			)
		}

		// Multi-pane mode (2..maxPaneCount panes)
		guard let groupID = context.activeSplitGroupID,
		      let anchorID = context.activePaneIDs.first else {
			return nil
		}
		let paneCount = context.activePaneIDs.count
		let paneFrames = resolvedPaneFrames(for: context, stageBounds: stageBounds)
		guard paneFrames.count == paneCount else { return nil }

		// Case A: Dragged item is already a member of this split group -> Reorder panes
		if let currentIndex = context.activePaneIDs.firstIndex(of: context.draggedItemID) {
			let targetIndex = paneIndex(
				at: point,
				paneFrames: paneFrames,
				orientation: context.orientation
			)
			guard targetIndex != currentIndex else { return nil }
			let targetFrame = paneFrames[targetIndex]
			let inset = min(6, min(targetFrame.width, targetFrame.height) * 0.1)
			let highlightRect = targetFrame.insetBy(dx: inset, dy: inset).integral
			return StageSplitDropResolution(
				target: .reorderInSplit(
					groupID: groupID,
					draggedItemID: context.draggedItemID,
					targetSlotIndex: targetIndex
				),
				highlightRect: highlightRect,
				orientation: context.orientation,
				isReorder: true
			)
		}

		// Case B: External tab -> Insert into slot 0...paneCount (if under maxPaneCount)
		guard paneCount < context.maxPaneCount else { return nil }
		let slotIndex = insertionSlotIndex(
			at: point,
			paneFrames: paneFrames,
			orientation: context.orientation
		)
		let highlightRect = insertionHighlightRect(
			slotIndex: slotIndex,
			paneFrames: paneFrames,
			stageBounds: stageBounds,
			orientation: context.orientation
		)
		return StageSplitDropResolution(
			target: .insertIntoSplit(
				groupID: groupID,
				anchorItemID: anchorID,
				slotIndex: slotIndex
			),
			highlightRect: highlightRect,
			orientation: context.orientation,
			isReorder: false
		)
	}

	static func resolvedPaneFrames(
		for context: StageSplitDropContext,
		stageBounds: CGRect
	) -> [CGRect] {
		let count = context.activePaneIDs.count
		guard count > 0 else { return [] }
		if context.activePaneFrames.count == count,
		   context.activePaneFrames.allSatisfy({ $0.width > 0 && $0.height > 0 }) {
			return context.activePaneFrames
		}
		if context.orientation == .vertical {
			// AppKit coordinates: index 0 is top pane (highest Y), last index is bottom pane (lowest Y).
			let sliceH = stageBounds.height / CGFloat(count)
			return (0..<count).map { index in
				let y = stageBounds.maxY - CGFloat(index + 1) * sliceH
				return CGRect(x: stageBounds.minX, y: y, width: stageBounds.width, height: sliceH)
			}
		}
		let sliceW = stageBounds.width / CGFloat(count)
		return (0..<count).map { index in
			CGRect(
				x: stageBounds.minX + CGFloat(index) * sliceW,
				y: stageBounds.minY,
				width: sliceW,
				height: stageBounds.height
			)
		}
	}

	private static func paneIndex(
		at point: CGPoint,
		paneFrames: [CGRect],
		orientation: SplitOrientation
	) -> Int {
		if orientation == .vertical {
			for (index, frame) in paneFrames.enumerated() {
				if point.y >= frame.minY && point.y <= frame.maxY {
					return index
				}
			}
			var bestIndex = 0
			var bestDist = CGFloat.greatestFiniteMagnitude
			for (index, frame) in paneFrames.enumerated() {
				let dist = abs(point.y - frame.midY)
				if dist < bestDist {
					bestDist = dist
					bestIndex = index
				}
			}
			return bestIndex
		}

		for (index, frame) in paneFrames.enumerated() {
			if point.x >= frame.minX && point.x <= frame.maxX {
				return index
			}
		}
		var bestIndex = 0
		var bestDist = CGFloat.greatestFiniteMagnitude
		for (index, frame) in paneFrames.enumerated() {
			let dist = abs(point.x - frame.midX)
			if dist < bestDist {
				bestDist = dist
				bestIndex = index
			}
		}
		return bestIndex
	}

	private static func insertionSlotIndex(
		at point: CGPoint,
		paneFrames: [CGRect],
		orientation: SplitOrientation
	) -> Int {
		let count = paneFrames.count
		if orientation == .vertical {
			// Vertical panes are ordered top-to-bottom (highest midY to lowest midY).
			for index in 0..<count {
				if point.y > paneFrames[index].midY {
					return index
				}
			}
			return count
		}
		for index in 0..<count {
			if point.x < paneFrames[index].midX {
				return index
			}
		}
		return count
	}

	private static func insertionHighlightRect(
		slotIndex: Int,
		paneFrames: [CGRect],
		stageBounds: CGRect,
		orientation: SplitOrientation
	) -> CGRect {
		let count = paneFrames.count
		let inset = min(edgeInset, min(stageBounds.width, stageBounds.height) * 0.08)

		if orientation == .vertical {
			let usableHeight = max(1, stageBounds.height - inset * 2)
			let previewHeight = max(
				min(88, usableHeight * 0.35),
				min(usableHeight / CGFloat(count + 1), usableHeight * 0.34)
			)
			let y: CGFloat
			if slotIndex == 0 {
				y = stageBounds.maxY - inset - previewHeight
			} else if slotIndex >= count {
				y = stageBounds.minY + inset
			} else {
				let dividerY = (paneFrames[slotIndex - 1].minY + paneFrames[slotIndex].maxY) / 2
				let minY = stageBounds.minY + inset
				let maxY = stageBounds.maxY - inset - previewHeight
				y = max(minY, min(maxY, dividerY - previewHeight / 2))
			}
			return CGRect(
				x: (stageBounds.minX + inset).rounded(),
				y: y.rounded(),
				width: max(1, stageBounds.width - inset * 2).rounded(),
				height: previewHeight.rounded()
			)
		}

		let usableWidth = max(1, stageBounds.width - inset * 2)
		let previewWidth = max(
			min(120, usableWidth * 0.35),
			min(usableWidth / CGFloat(count + 1), usableWidth * 0.34)
		)
		let x: CGFloat
		if slotIndex == 0 {
			x = stageBounds.minX + inset
		} else if slotIndex >= count {
			x = stageBounds.maxX - inset - previewWidth
		} else {
			let dividerX = (paneFrames[slotIndex - 1].maxX + paneFrames[slotIndex].minX) / 2
			let minX = stageBounds.minX + inset
			let maxX = stageBounds.maxX - inset - previewWidth
			x = max(minX, min(maxX, dividerX - previewWidth / 2))
		}
		return CGRect(
			x: x.rounded(),
			y: (stageBounds.minY + inset).rounded(),
			width: previewWidth.rounded(),
			height: max(1, stageBounds.height - inset * 2).rounded()
		)
	}
}

struct StageSplitDropStyle: Equatable {
	let scrimColor: NSColor
	let highlightFillColor: NSColor
	let highlightBorderColor: NSColor
	let highlightBorderWidth: CGFloat
	let badgeFillColor: NSColor
	let badgeBorderColor: NSColor
	let badgeIconTintColor: NSColor
}

final class StageSplitDropOverlayView: NSView {
	private static let pasteboardType = NSPasteboard.PasteboardType(SidebarViewModel.dragType.identifier)

	private let scrimLayer = CALayer()
	private let highlightLayer = CALayer()
	private let badgeContainer = NSView()
	private let badgeIconView = NSImageView()
	private var activeContext: StageSplitDropContext?
	private var activeTheme: SpaceTheme = .default
	private(set) var currentResolution: StageSplitDropResolution?
	private var isHighlightVisible = false

	var isActive: Bool { activeContext != nil }
	var currentHighlightScreenRect: NSRect? {
		guard let window,
		      let rect = currentResolution?.highlightRect,
		      rect.width > 0,
		      rect.height > 0 else {
			return nil
		}
		let inWindow = convert(rect, to: nil)
		return window.convertToScreen(inWindow)
	}
	var hapticFeedbackEnabled = true
	var performHapticFeedback: () -> Void = {
		NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
	}
	var onDragOverStageChanged: ((Bool) -> Void)?
	var onCommitDrop: ((UUID, StageSplitDropTarget) -> Bool)?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = true
		layer?.cornerRadius = ContentStageView.cornerRadius
		layer?.cornerCurve = .continuous
		isHidden = true

		scrimLayer.opacity = 0
		layer?.addSublayer(scrimLayer)

		highlightLayer.cornerRadius = max(8, ContentStageView.cornerRadius - 2)
		highlightLayer.cornerCurve = .continuous
		highlightLayer.borderWidth = 1.0
		highlightLayer.opacity = 0
		highlightLayer.shadowColor = NSColor.black.cgColor
		highlightLayer.shadowRadius = 14
		highlightLayer.shadowOffset = CGSize(width: 0, height: -2)
		highlightLayer.shadowOpacity = 0.12
		layer?.addSublayer(highlightLayer)

		badgeContainer.wantsLayer = true
		if #available(macOS 14.0, *) {
			badgeContainer.clipsToBounds = false
		}
		badgeContainer.layer?.masksToBounds = false
		badgeContainer.layer?.cornerRadius = 12
		badgeContainer.layer?.cornerCurve = .continuous
		badgeContainer.layer?.borderWidth = 0.75
		badgeContainer.layer?.shadowColor = NSColor.black.cgColor
		badgeContainer.layer?.shadowRadius = 10
		badgeContainer.layer?.shadowOffset = CGSize(width: 0, height: -2)
		badgeContainer.layer?.shadowOpacity = 0.16
		badgeContainer.alphaValue = 0
		badgeContainer.isHidden = true

		badgeIconView.imageScaling = .scaleProportionallyDown
		badgeContainer.addSubview(badgeIconView)
		addSubview(badgeContainer)

		registerForDraggedTypes([Self.pasteboardType])
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard isActive, !isHidden else { return nil }
		return super.hitTest(point)
	}

	func activate(context: StageSplitDropContext?, theme: SpaceTheme) {
		activeTheme = theme
		guard let context, context.canAcceptAnyDrop else {
			deactivate()
			return
		}
		activeContext = context
		currentResolution = nil
		isHighlightVisible = false
		updateAppearance()
		hideHighlight(animated: false)
		isHidden = false
	}

	func deactivate() {
		let hadHighlight = isHighlightVisible || currentResolution != nil
		activeContext = nil
		currentResolution = nil
		isHighlightVisible = false
		hideHighlight(animated: false)
		isHidden = true
		if hadHighlight {
			onDragOverStageChanged?(false)
		}
	}

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		scrimLayer.frame = bounds
		if let resolution = currentResolution {
			highlightLayer.frame = resolution.highlightRect
			layoutBadge(inside: resolution.highlightRect)
		}
		CATransaction.commit()
	}

	// MARK: - NSDraggingDestination

	override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
		guard validateInternalDrag(sender) else { return [] }
		onDragOverStageChanged?(true)
		return updateHover(at: convert(sender.draggingLocation, from: nil))
	}

	override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
		guard validateInternalDrag(sender) else { return [] }
		return updateHover(at: convert(sender.draggingLocation, from: nil))
	}

	override func draggingExited(_ sender: NSDraggingInfo?) {
		clearHover()
		onDragOverStageChanged?(false)
	}

	override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard validateInternalDrag(sender) else { return false }
		let localPoint = convert(sender.draggingLocation, from: nil)
		_ = updateHover(at: localPoint)
		return currentResolution != nil
	}

	override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard validateInternalDrag(sender), let context = activeContext else { return false }
		let localPoint = convert(sender.draggingLocation, from: nil)
		let resolution = StageSplitDropGeometry.resolve(
			point: localPoint,
			stageBounds: bounds,
			context: context
		) ?? currentResolution
		guard let resolution else { return false }
		currentResolution = resolution
		let committed = onCommitDrop?(context.draggedItemID, resolution.target) ?? false
		if committed && hapticFeedbackEnabled {
			performHapticFeedback()
		}
		clearHover()
		return committed
	}

	override func concludeDragOperation(_ sender: NSDraggingInfo?) {
		deactivate()
	}

	// MARK: - Hover & Visual Highlight

	@discardableResult
	func updateHover(at localPoint: CGPoint) -> NSDragOperation {
		guard let context = activeContext else {
			clearHover()
			return []
		}
		let next = StageSplitDropGeometry.resolve(
			point: localPoint,
			stageBounds: bounds,
			context: context
		)
		guard let next else {
			clearHover()
			return []
		}
		let targetChanged = currentResolution?.target != next.target
		currentResolution = next
		showHighlight(for: next, animated: isHighlightVisible)
		if targetChanged && hapticFeedbackEnabled {
			performHapticFeedback()
		}
		return .move
	}

	private func clearHover() {
		currentResolution = nil
		if isHighlightVisible {
			hideHighlight(animated: true)
		}
	}

	private func validateInternalDrag(_ sender: NSDraggingInfo) -> Bool {
		guard let context = activeContext, context.canAcceptAnyDrop else { return false }
		let pasteboard = sender.draggingPasteboard
		guard let data = pasteboard.data(forType: Self.pasteboardType) else { return false }
		if let expectedToken = context.dragToken {
			return data == Data(expectedToken.uuidString.utf8)
		}
		return !data.isEmpty
	}

	private func showHighlight(for resolution: StageSplitDropResolution, animated: Bool) {
		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let shouldAnimate = animated && !reduceMotion
		let symbolName: String
		if resolution.isReorder {
			symbolName = resolution.orientation == .vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right"
		} else {
			symbolName = resolution.orientation == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1"
		}
		if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
			badgeIconView.image = symbol
			badgeIconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
		}

		badgeContainer.isHidden = false
		if !isHighlightVisible {
			// Position frame immediately on first entry so the highlight appears in-place rather than flying from origin.
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			highlightLayer.frame = resolution.highlightRect
			layoutBadge(inside: resolution.highlightRect)
			CATransaction.commit()
		}

		isHighlightVisible = true
		CATransaction.begin()
		CATransaction.setAnimationDuration(shouldAnimate ? 0.16 : 0.12)
		CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0))
		if reduceMotion {
			CATransaction.setDisableActions(true)
		}
		scrimLayer.opacity = 1.0
		highlightLayer.frame = resolution.highlightRect
		highlightLayer.opacity = 1.0
		CATransaction.commit()

		if shouldAnimate {
			NSAnimationContext.runAnimationGroup { context in
				context.duration = 0.16
				context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
				badgeContainer.animator().frame = badgeFrame(inside: resolution.highlightRect)
				badgeContainer.animator().alphaValue = 1.0
			}
		} else {
			layoutBadge(inside: resolution.highlightRect)
			badgeContainer.alphaValue = 1.0
		}
	}

	private func hideHighlight(animated: Bool) {
		isHighlightVisible = false
		let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let shouldAnimate = animated && !reduceMotion
		CATransaction.begin()
		if !shouldAnimate {
			CATransaction.setDisableActions(true)
		} else {
			CATransaction.setAnimationDuration(0.12)
			CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
		}
		scrimLayer.opacity = 0
		highlightLayer.opacity = 0
		CATransaction.commit()

		if shouldAnimate {
			NSAnimationContext.runAnimationGroup({ context in
				context.duration = 0.12
				badgeContainer.animator().alphaValue = 0
			}, completionHandler: { [weak self] in
				if self?.isHighlightVisible == false {
					self?.badgeContainer.isHidden = true
				}
			})
		} else {
			badgeContainer.alphaValue = 0
			badgeContainer.isHidden = true
		}
	}

	private func badgeFrame(inside rect: CGRect) -> CGRect {
		let size: CGFloat = 44
		return CGRect(
			x: (rect.midX - size / 2).rounded(),
			y: (rect.midY - size / 2).rounded(),
			width: size,
			height: size
		)
	}

	private func layoutBadge(inside rect: CGRect) {
		let frame = badgeFrame(inside: rect)
		badgeContainer.frame = frame
		let iconSize: CGFloat = 22
		badgeIconView.frame = CGRect(
			x: (frame.width - iconSize) / 2,
			y: (frame.height - iconSize) / 2,
			width: iconSize,
			height: iconSize
		)
	}

	static func resolvedStyle(
		for theme: SpaceTheme,
		effectiveAppearance: NSAppearance?
	) -> StageSplitDropStyle {
		let isDark = BrowserAppearance.usesLightBezelInk(
			for: theme,
			effectiveAppearance: effectiveAppearance
		)
		let scrimColor = NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: isDark ? 0.16 : 0.06)

		let highlightFillColor: NSColor
		if theme.style != .default, let primary = theme.colors.first {
			let base: CGFloat = isDark ? 0.28 : 0.48
			let weight: CGFloat = isDark ? 0.28 : 0.22
			let r = min(1, max(0, base * (1 - weight) + CGFloat(primary.red) * weight))
			let g = min(1, max(0, base * (1 - weight) + CGFloat(primary.green) * weight))
			let b = min(1, max(0, base * (1 - weight) + CGFloat(primary.blue) * weight))
			highlightFillColor = NSColor(srgbRed: r, green: g, blue: b, alpha: isDark ? 0.30 : 0.20)
		} else {
			highlightFillColor = isDark
				? NSColor(srgbRed: 0.30, green: 0.30, blue: 0.30, alpha: 0.30)
				: NSColor(srgbRed: 0.42, green: 0.42, blue: 0.42, alpha: 0.16)
		}

		let highlightBorderColor = isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.16)
		let badgeFillColor = isDark
			? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.16, alpha: 0.88)
			: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92)
		let badgeBorderColor = isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.12)
		let badgeIconTintColor = isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.88)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.76)

		return StageSplitDropStyle(
			scrimColor: scrimColor,
			highlightFillColor: highlightFillColor,
			highlightBorderColor: highlightBorderColor,
			highlightBorderWidth: 1.0,
			badgeFillColor: badgeFillColor,
			badgeBorderColor: badgeBorderColor,
			badgeIconTintColor: badgeIconTintColor
		)
	}

	private func updateAppearance() {
		let style = Self.resolvedStyle(for: activeTheme, effectiveAppearance: effectiveAppearance)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		scrimLayer.backgroundColor = style.scrimColor.cgColor
		highlightLayer.backgroundColor = style.highlightFillColor.cgColor
		highlightLayer.borderColor = style.highlightBorderColor.cgColor
		highlightLayer.borderWidth = style.highlightBorderWidth
		badgeContainer.layer?.backgroundColor = style.badgeFillColor.cgColor
		badgeContainer.layer?.borderColor = style.badgeBorderColor.cgColor
		badgeIconView.contentTintColor = style.badgeIconTintColor
		CATransaction.commit()
	}
}
