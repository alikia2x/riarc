import AppKit
import QuartzCore

typealias SidebarSectionDividerRow = SidebarSectionDividerCellView

// MARK: - Pure-AppKit Section Divider Row (`↓ Clear` + Hover-Gated Tidy `paintbrush`)

final class SidebarSectionDividerCellView: NSTableCellView {
	static let identifier = NSUserInterfaceItemIdentifier("SidebarSectionDividerCell")
	static let rowHeight: CGFloat = SidebarAppearance.dividerRowHeight

	static func resolvedRowHeight(showsClear: Bool, showsTidy: Bool) -> CGFloat {
		rowHeight
	}

	var onClearTodayTabs: (() -> Void)?
	var onTidyTodayTabs: (() -> Void)?

	private let leftLineView = NSView(frame: .zero)
	private let tidyButton = SidebarDividerHoverButton(showsHoverPill: true)
	private let clearButton = SidebarDividerHoverButton(showsHoverPill: false)
	private let insertionLineView = SidebarInsertionLineView(frame: .zero)
	private let tidyNoDrag = SidebarNoDragRegionView(frame: .zero)
	private let clearNoDrag = SidebarNoDragRegionView(frame: .zero)

	private var hoverTrackingArea: NSTrackingArea?
	private var isDividerHovered = false
	private var isTidyHovered = false
	private var isClearHovered = false
	private var isTidyShown = false
	private var isClearShown = false
	private var currentContext: SidebarOutlineRenderContext?

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false

		leftLineView.wantsLayer = true
		addSubview(leftLineView)

		tidyButton.onClick = { [weak self] in
			ArcTooltipController.shared.hideImmediately()
			self?.onTidyTodayTabs?()
		}
		tidyButton.onHoverChanged = { [weak self] inside in
			guard let self else { return }
			self.isTidyHovered = inside
			self.refreshVisuals(animated: true)
		}
		addSubview(tidyNoDrag)
		addSubview(tidyButton)

		clearButton.onClick = { [weak self] in
			ArcTooltipController.shared.hideImmediately()
			self?.onClearTodayTabs?()
		}
		clearButton.onHoverChanged = { [weak self] inside in
			guard let self else { return }
			self.isClearHovered = inside
			self.refreshVisuals(animated: true)
		}
		addSubview(clearNoDrag)
		addSubview(clearButton)

		insertionLineView.isHidden = true
		addSubview(insertionLineView)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func prepareForReuse() {
		super.prepareForReuse()
		isDividerHovered = false
		isTidyHovered = false
		isClearHovered = false
		tidyButton.resetHoverState()
		clearButton.resetHoverState()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		hoverTrackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		updatePointerHover(pointInCell: convert(event.locationInWindow, from: nil))
	}

	override func mouseMoved(with event: NSEvent) {
		updatePointerHover(pointInCell: convert(event.locationInWindow, from: nil))
	}

	override func mouseExited(with event: NSEvent) {
		clearHoverState()
	}

	func clearHoverState() {
		let hadHover = isDividerHovered || isTidyHovered || isClearHovered
		isDividerHovered = false
		isTidyHovered = false
		isClearHovered = false
		tidyButton.resetHoverState()
		clearButton.resetHoverState()
		if hadHover {
			refreshVisuals(animated: true)
		}
	}

	func updatePointerHover(pointInCell: NSPoint?) {
		guard let pointInCell else {
			clearHoverState()
			return
		}
		let insideCell = bounds.contains(pointInCell)
		isDividerHovered = insideCell
		let showsTidy = currentContext.map {
			SidebarViewModel.shouldShowTidyButton(todayCount: $0.todayCount) && $0.isSidebarHovered
		} ?? false
		let nextTidyHovered = insideCell && showsTidy && !tidyButton.isHidden && tidyButton.frame.contains(pointInCell)
		let nextClearHovered = insideCell && !clearButton.isHidden && clearButton.frame.contains(pointInCell)
		isTidyHovered = nextTidyHovered
		isClearHovered = nextClearHovered
		refreshVisuals(animated: true)
		tidyButton.setPointerHovered(nextTidyHovered)
		clearButton.setPointerHovered(nextClearHovered)
	}

	func isPointInActionControl(_ pointInCell: NSPoint) -> Bool {
		(!tidyButton.isHidden && isTidyShown && tidyButton.frame.contains(pointInCell))
			|| (!clearButton.isHidden && isClearShown && clearButton.frame.contains(pointInCell))
	}

	func configure(context: SidebarOutlineRenderContext) {
		currentContext = context
		if !context.isSidebarHovered {
			isDividerHovered = false
			isTidyHovered = false
			isClearHovered = false
		}
		refreshVisuals(animated: false)
		needsLayout = true
	}

	private func refreshVisuals(animated: Bool) {
		guard let ctx = currentContext else { return }
		let colors = ctx.colors
		leftLineView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(colors.border).cgColor

		let showsTidy = SidebarViewModel.shouldShowTidyButton(todayCount: ctx.todayCount)
		let isTidyVisible = showsTidy && (isDividerHovered || isTidyHovered) && ctx.isSidebarHovered
		let clearPres = ctx.clearPresentation
		let showsClear = SidebarViewModel.shouldShowDividerClearButton(
			presentation: clearPres,
			isSidebarHovered: ctx.isSidebarHovered,
			isInteractionActive: isClearHovered && ctx.isSidebarHovered
		)

		tidyButton.configure(
			title: nil,
			symbol: "paintbrush",
			tooltip: ArcTooltipContent(title: "Tidy Today tabs"),
			accessibilityLabel: "Tidy Today Tabs",
			colors: colors,
			theme: ctx.theme,
			isEnabled: isTidyVisible
		)
		clearButton.configure(
			title: clearPres.buttonTitle,
			symbol: clearPres.symbolName,
			tooltip: clearPres.tooltipContent(),
			accessibilityLabel: clearPres.tooltipTitle,
			colors: colors,
			theme: ctx.theme,
			isEnabled: showsClear
		)

		tidyButton.isHidden = !showsTidy
		isTidyShown = isTidyVisible
		tidyNoDrag.isHidden = !isTidyVisible
		clearButton.isHidden = !clearPres.showsButton
		isClearShown = showsClear
		clearNoDrag.isHidden = !showsClear

		let allowAnim = animated && !DesignTokens.Motion.reduceMotion && !ctx.isFrozenSnapshot && !ctx.isSpaceSlideActive && window?.isVisible == true
		let tidyAlpha: CGFloat = isTidyVisible ? 1.0 : 0.0
		let clearAlpha: CGFloat = showsClear ? 1.0 : 0.0
		if allowAnim {
			NSAnimationContext.runAnimationGroup { anim in
				anim.duration = SidebarAppearance.hoverRevealDuration
				anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
				tidyButton.animator().alphaValue = tidyAlpha
				clearButton.animator().alphaValue = clearAlpha
			}
		} else {
			tidyButton.alphaValue = tidyAlpha
			clearButton.alphaValue = clearAlpha
		}

		let showInsertion = ctx.dropTarget == .endOfSection(.pinned, parentFolderID: nil)
		insertionLineView.isHidden = !showInsertion
		insertionLineView.strokeColor = ctx.insertionStrokeColor
		needsLayout = true
	}

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let rowTop = SidebarAppearance.rowSpacing * 0.5
		let rowH = Self.rowHeight
		let leadingX = outerPad + 10
		let trailingEdge = max(leadingX, bounds.width - outerPad - 4)
		let restingLineMaxX = max(leadingX, bounds.width - outerPad - 10)
		var rightCursor = restingLineMaxX

		if !clearButton.isHidden {
			let clearSize = clearButton.preferredSize
			let clearFrame = NSRect(
				x: max(leadingX, trailingEdge - clearSize.width),
				y: rowTop + (rowH - clearSize.height) * 0.5,
				width: clearSize.width,
				height: clearSize.height
			)
			clearButton.frame = clearFrame
			clearNoDrag.frame = clearFrame
			if isClearShown {
				rightCursor = min(rightCursor, clearFrame.minX - 4)
			}
		}

		if !tidyButton.isHidden {
			let tidySize = tidyButton.preferredSize
			let gap: CGFloat = (clearButton.isHidden || !isClearShown) ? 0 : 4
			let anchorRight = clearButton.isHidden ? trailingEdge : (clearButton.frame.minX - gap)
			let tidyFrame = NSRect(
				x: max(leadingX, anchorRight - tidySize.width),
				y: rowTop + (rowH - tidySize.height) * 0.5,
				width: tidySize.width,
				height: tidySize.height
			)
			tidyButton.frame = tidyFrame
			tidyNoDrag.frame = tidyFrame
			if isTidyShown {
				rightCursor = min(rightCursor, tidyFrame.minX - 6)
			}
		}

		let lineWidth = max(0, rightCursor - leadingX)
		let hairline: CGFloat = 1.0 / max(1.0, window?.backingScaleFactor ?? 2.0)
		leftLineView.frame = NSRect(x: leadingX, y: rowTop + (rowH - hairline) * 0.5, width: lineWidth, height: hairline)
		let insertH = SidebarInsertionLineView.preferredHeight
		insertionLineView.frame = NSRect(x: outerPad, y: rowTop + (rowH - insertH) * 0.5, width: max(0, bounds.width - outerPad * 2), height: insertH)
	}
}

private final class SidebarDividerHoverButton: NSView {
	private let showsHoverPill: Bool
	private let tooltipOwnerID = UUID()
	private var titleText: String?
	private var symbolName: String?
	private var tooltipContent: ArcTooltipContent?
	private var colors = BrowserColors(isDark: false)
	private var theme: SpaceTheme = .default
	private var isEnabledState = false
	private var isHovered = false
	private var trackingArea: NSTrackingArea?

	var onClick: (() -> Void)?
	var onHoverChanged: ((Bool) -> Void)?

	override var isFlipped: Bool { true }

	init(showsHoverPill: Bool) {
		self.showsHoverPill = showsHoverPill
		super.init(frame: .zero)
		wantsLayer = true
		layer?.cornerRadius = 5
		layer?.cornerCurve = .continuous
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var preferredSize: NSSize {
		var w: CGFloat = titleText == nil ? 10 : 8
		if symbolName != nil { w += 12 }
		if let titleText, !titleText.isEmpty {
			if symbolName != nil { w += 3 }
			let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: SidebarAppearance.dividerActionFontSize, weight: .semibold)]
			w += ceil((titleText as NSString).size(withAttributes: attrs).width)
		}
		return NSSize(width: max(22, w), height: SidebarSectionDividerCellView.rowHeight)
	}

	func configure(
		title: String?,
		symbol: String?,
		tooltip: ArcTooltipContent?,
		accessibilityLabel: String,
		colors: BrowserColors,
		theme: SpaceTheme,
		isEnabled: Bool
	) {
		self.titleText = title
		self.symbolName = symbol
		self.tooltipContent = tooltip
		self.colors = colors
		self.theme = theme
		self.isEnabledState = isEnabled
		if !isEnabled && isHovered {
			isHovered = false
			cancelTooltip()
		}
		setAccessibilityElement(isEnabled)
		setAccessibilityRole(.button)
		setAccessibilityLabel(accessibilityLabel)
		layer?.backgroundColor = (showsHoverPill && isHovered && isEnabled)
			? BrowserAppearance.resolveSRGB(colors.hover).cgColor
			: NSColor.clear.cgColor
		needsDisplay = true
	}

	func cancelTooltip() {
		ArcTooltipController.shared.cancelOrHide(ownerID: tooltipOwnerID)
	}

	func resetHoverState() {
		isHovered = false
		layer?.backgroundColor = NSColor.clear.cgColor
		needsDisplay = true
		cancelTooltip()
	}

	func setPointerHovered(_ hovered: Bool) {
		let effectiveHovered = hovered && isEnabledState
		if isHovered == effectiveHovered {
			if effectiveHovered, let tooltipContent {
				ArcTooltipController.shared.scheduleShow(
					ownerID: tooltipOwnerID,
					content: tooltipContent,
					anchorView: self,
					placement: .below,
					theme: theme,
					effectiveAppearance: effectiveAppearance
				)
			}
			return
		}
		isHovered = effectiveHovered
		layer?.backgroundColor = (showsHoverPill && effectiveHovered)
			? BrowserAppearance.resolveSRGB(colors.hover).cgColor
			: NSColor.clear.cgColor
		needsDisplay = true
		if effectiveHovered {
			if let tooltipContent {
				ArcTooltipController.shared.scheduleShow(
					ownerID: tooltipOwnerID,
					content: tooltipContent,
					anchorView: self,
					placement: .below,
					theme: theme,
					effectiveAppearance: effectiveAppearance
				)
			}
		} else {
			cancelTooltip()
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard isEnabledState, alphaValue > 0.01 else { return nil }
		return super.hitTest(point)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea { removeTrackingArea(trackingArea) }
		let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		if !isEnabledState, let divider = superview as? SidebarSectionDividerCellView {
			divider.updatePointerHover(pointInCell: divider.convert(event.locationInWindow, from: nil))
			return
		}
		guard isEnabledState else { return }
		setPointerHovered(true)
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		setPointerHovered(false)
		onHoverChanged?(false)
	}

	override func mouseDown(with event: NSEvent) {
		guard isEnabledState else { return }
		cancelTooltip()
		onClick?()
	}

	override func draw(_ dirtyRect: NSRect) {
		let fg = BrowserAppearance.resolveSRGB(isHovered ? colors.text : colors.clearButtonText)
		let padX: CGFloat = titleText == nil ? 5 : 4
		var x = padX
		if let symbolName, let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
			let rect = NSRect(x: x, y: (bounds.height - 11) * 0.5, width: 11, height: 11)
			SidebarRowGlyphDrawing.drawTintedSymbol(img, pointSize: SidebarAppearance.dividerActionFontSize - 1, weight: .medium, color: fg, in: rect)
			x += 11 + (titleText != nil ? 3 : 0)
		}
		if let titleText, !titleText.isEmpty {
			let attrs: [NSAttributedString.Key: Any] = [
				.font: NSFont.systemFont(ofSize: SidebarAppearance.dividerActionFontSize, weight: .semibold),
				.foregroundColor: fg
			]
			let str = NSAttributedString(string: titleText, attributes: attrs)
			let size = str.size()
			str.draw(at: NSPoint(x: x, y: (bounds.height - size.height) * 0.5))
		}
	}
}

// MARK: - Pure-AppKit "+ New Tab" Row Cell

final class SidebarNewTabRowCellView: NSTableCellView {
	static let identifier = NSUserInterfaceItemIdentifier("SidebarNewTabRowCell")

	private let pillView = NSView(frame: .zero)
	private let plusImageView = NSImageView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: "New Tab")
	private let bottomInsertionLine = SidebarInsertionLineView(frame: .zero)
	private var isHovered = false
	private var currentContext: SidebarOutlineRenderContext?

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		if #available(macOS 14.0, *) { clipsToBounds = false }
		wantsLayer = true
		layer?.masksToBounds = false

		pillView.wantsLayer = true
		pillView.layer?.cornerRadius = SidebarAppearance.rowRadius
		pillView.layer?.cornerCurve = .continuous
		pillView.layer?.masksToBounds = false
		addSubview(pillView)

		plusImageView.imageScaling = .scaleNone
		pillView.addSubview(plusImageView)

		titleLabel.font = .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .regular)
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.maximumNumberOfLines = 1
		titleLabel.isEditable = false
		titleLabel.isSelectable = false
		titleLabel.isBordered = false
		titleLabel.drawsBackground = false
		pillView.addSubview(titleLabel)

		bottomInsertionLine.isHidden = true
		addSubview(bottomInsertionLine)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func prepareForReuse() {
		super.prepareForReuse()
		isHovered = false
		bottomInsertionLine.isHidden = true
	}

	func configure(context: SidebarOutlineRenderContext, isHovered: Bool) {
		self.currentContext = context
		self.isHovered = isHovered
		let colors = context.colors
		let isFocused = context.commandBarFocusTarget == .newTab
		let effectiveHover = isHovered && !context.hasActiveDrag

		let fg = isFocused ? colors.activeTabText : colors.mutedText
		titleLabel.textColor = fg
		if let plus = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab") {
			let cfg = NSImage.SymbolConfiguration(pointSize: 14.0, weight: .regular)
			plusImageView.image = plus.withSymbolConfiguration(cfg)
			plusImageView.contentTintColor = fg
		}

		let fill: NSColor = isFocused ? colors.activeTabFill : (effectiveHover ? colors.hover : .clear)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		pillView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(fill).cgColor
		pillView.layer?.shadowColor = NSColor.black.cgColor
		pillView.layer?.shadowOpacity = isFocused ? (colors.isDark ? 0.24 : 0.08) : 0
		pillView.layer?.shadowRadius = 4
		pillView.layer?.shadowOffset = CGSize(width: 0, height: -1)
		CATransaction.commit()

		let showEmptyTodayDrop = context.dropTarget == .endOfSection(.today, parentFolderID: nil) && context.todayCount == 0
		bottomInsertionLine.isHidden = !showEmptyTodayDrop
		bottomInsertionLine.strokeColor = context.insertionStrokeColor

		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("New Tab")
		needsLayout = true
	}

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let halfSpace = SidebarAppearance.rowSpacing * 0.5
		let pillW = max(0, bounds.width - outerPad * 2)
		let pillRect = NSRect(x: outerPad, y: halfSpace, width: pillW, height: SidebarAppearance.rowHeight)
		pillView.frame = pillRect
		pillView.layer?.shadowPath = CGPath(roundedRect: pillView.bounds, cornerWidth: SidebarAppearance.rowRadius, cornerHeight: SidebarAppearance.rowRadius, transform: nil)

		let x = SidebarAppearance.tabRowLeadingInset
		plusImageView.frame = NSRect(x: x, y: (pillRect.height - 16) * 0.5, width: 16, height: 16)
		let titleX = x + 16 + 11
		titleLabel.frame = NSRect(x: titleX, y: (pillRect.height - 17) * 0.5, width: max(0, pillRect.width - titleX - 10), height: 17)

		let lineH = SidebarInsertionLineView.preferredHeight
		let bottomLineY: CGFloat = isLastRowInEnclosingOutlineView ? (bounds.height - 4.0) : (bounds.height - lineH * 0.5)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: bottomLineY, width: pillW, height: lineH)
	}
}
