import AppKit
import QuartzCore

// MARK: - Individual Per-Half Split Slot View

final class SidebarSplitSlotView: NSView, NSTextFieldDelegate {
	let itemID: UUID
	private(set) var node: SidebarTreeNode?
	private var groupID: UUID?
	private var paneCount: Int = 2
	private var context: SidebarOutlineRenderContext?
	private(set) var isHovered = false
	private var isFaviconHovered = false
	private var isRightClickHighlighted = false
	private(set) var isRenaming = false
	private var didFinishRename = false
	private let faviconTooltipOwnerID = UUID()

	var onCloseItem: ((UUID) -> Void)?
	var onRemoveFromSplit: ((UUID) -> Void)?
	var onMiddleClick: ((UUID) -> Void)?
	var onCommitRename: ((UUID, String?) -> Void)?
	var onCancelRename: ((UUID) -> Void)?

	private let faviconView = TabRowGlyphView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	private let closeButton = SidebarTrailingIconButton(frame: .zero)
	private let closeNoDrag = SidebarNoDragRegionView(frame: .zero)
	private let cautionBorderView = SidebarCautionBorderView(frame: .zero)
	let middleClickTarget: SidebarMiddleClickTargetView

	override var isFlipped: Bool { true }

	init(itemID: UUID) {
		self.itemID = itemID
		self.middleClickTarget = SidebarMiddleClickTargetView(itemID: itemID, supportsMiddleClick: true, isDraggable: true, isLiveSidebarItem: true, onMiddleClick: {})
		super.init(frame: .zero)
		wantsLayer = true
		layer?.cornerRadius = max(6, SidebarAppearance.rowRadius - 2)
		layer?.cornerCurve = .continuous
		layer?.masksToBounds = false

		middleClickTarget.onMiddleClick = { [weak self] in
			guard let self, !self.isRenaming else { return }
			self.onMiddleClick?(self.itemID)
		}
		addSubview(middleClickTarget)

		cautionBorderView.cornerRadius = max(6, SidebarAppearance.rowRadius - 2)
		cautionBorderView.isHidden = true
		addSubview(cautionBorderView)
		addSubview(faviconView)

		titleLabel.font = .systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: .regular)
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.maximumNumberOfLines = 1
		titleLabel.isEditable = false
		titleLabel.isSelectable = false
		titleLabel.isBordered = false
		titleLabel.drawsBackground = false
		addSubview(titleLabel)

		OmnibarFieldEditor.configureTextField(
			inlineRenameField,
			bordered: false,
			font: .systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: .regular),
			textColor: .labelColor,
			placeholder: "Tab Title"
		)
		inlineRenameField.delegate = self
		inlineRenameField.isHidden = true
		inlineRenameField.unregisterDraggedTypes()
		inlineRenameField.onDidBecomeFirstResponder = { field in
			field.currentEditor()?.unregisterDraggedTypes()
		}
		addSubview(inlineRenameField)

		closeButton.onClick = { [weak self] in
			guard let self, let node = self.node else { return }
			if NSEvent.modifierFlags.contains(.option) || (node.section == .pinned && !node.isLive) {
				self.onRemoveFromSplit?(node.id)
			} else {
				self.onCloseItem?(node.id)
			}
		}
		addSubview(closeNoDrag)
		addSubview(closeButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func configure(
		node: SidebarTreeNode,
		groupID: UUID,
		paneCount: Int,
		context: SidebarOutlineRenderContext,
		isHovered: Bool,
		isRightClickHighlighted: Bool
	) {
		self.node = node
		self.groupID = groupID
		self.paneCount = paneCount
		self.context = context
		self.isHovered = isHovered
		self.isRightClickHighlighted = isRightClickHighlighted
		middleClickTarget.isDraggable = !isRenaming
		middleClickTarget.isLiveSidebarItem = !context.isFrozenSnapshot
		applyVisualState()
		needsLayout = true
	}

	func setHovered(_ hovered: Bool, faviconHovered: Bool) {
		let changed = (self.isHovered != hovered) || (self.isFaviconHovered != faviconHovered)
		self.isHovered = hovered
		self.isFaviconHovered = hovered && faviconHovered
		if changed {
			applyVisualState()
			needsLayout = true
			updateFaviconTooltip()
		}
	}

	func isPointInSubcontrol(_ pointInSlot: NSPoint) -> Bool {
		!closeButton.isHidden && closeButton.frame.contains(pointInSlot)
	}

	func isPointInFavicon(_ pointInSlot: NSPoint) -> Bool {
		faviconView.frame.insetBy(dx: -2, dy: -2).contains(pointInSlot)
	}

	func beginInlineRename() {
		guard let node, !isRenaming else { return }
		ArcTooltipController.shared.hideImmediately()
		isRenaming = true
		didFinishRename = false
		middleClickTarget.isDraggable = false
		inlineRenameField.stringValue = node.title
		applyVisualState()
		needsLayout = true
		layoutSubtreeIfNeeded()
		if let ctx = context {
			let active = isHighlightedActive
			_ = OmnibarFieldEditor.focus(
				inlineRenameField,
				textColor: active ? ctx.colors.activeTabText : ctx.colors.tabTitleText,
				selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
				selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme),
				selectAll: true,
				onlySelectIfFocusing: false
			)
		}
	}

	func cancelRenameIfNeeded() {
		guard isRenaming else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		applyVisualState()
		needsLayout = true
	}

	func commitInlineRename() {
		guard isRenaming, !didFinishRename else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		let trimmed = inlineRenameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
		applyVisualState()
		needsLayout = true
		onCommitRename?(itemID, trimmed.isEmpty ? nil : trimmed)
	}

	func controlTextDidEndEditing(_ obj: Notification) { commitInlineRename() }

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		if textView.hasMarkedText() { return false }
		if commandSelector == #selector(NSResponder.insertNewline(_:)) { commitInlineRename(); return true }
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancelRenameIfNeeded(); onCancelRename?(itemID); return true }
		return false
	}

	private var isHighlightedActive: Bool {
		guard let ctx = context else { return false }
		return !ctx.isDragged(itemID) && ctx.activeItemID == itemID && ctx.commandBarFocusTarget != .newTab
	}

	private var isResettableFaviconHovered: Bool {
		guard let node, let ctx = context else { return false }
		let hasAnchor = !(node.anchorURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		return node.section == .pinned && hasAnchor && node.isAwayFromAnchor && isFaviconHovered && !isRenaming && !ctx.hasActiveDrag
	}

	private func applyVisualState() {
		guard let node, let ctx = context else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		let colors = ctx.colors
		let isDragged = ctx.isDragged(itemID)
		let active = isHighlightedActive
		let effectiveHover = (isHovered && !ctx.hasActiveDrag) || isRightClickHighlighted

		let fill: NSColor
		if isDragged { fill = colors.isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.04) }
		else if active { fill = colors.activeTabFill }
		else { fill = effectiveHover ? colors.hover : .clear }
		layer?.backgroundColor = BrowserAppearance.resolveSRGB(fill).cgColor
		layer?.shadowColor = NSColor.black.cgColor
		layer?.shadowOpacity = active ? (colors.isDark ? 0.24 : 0.08) : 0
		layer?.shadowRadius = 3
		layer?.shadowOffset = CGSize(width: 0, height: 1)

		alphaValue = ctx.isHiddenForLanding(itemID) ? 0 : (isDragged ? 0.30 : 1.0)
		cautionBorderView.isHidden = !(active && ctx.isDeveloperModeEnabled)

		let resetHovered = isResettableFaviconHovered
		faviconView.configure(
			customIconName: node.iconName, favicon: node.favicon, showsResetIcon: resetHovered,
			resetPillColor: resetHovered ? colors.closeHover : .clear,
			tint: resetHovered ? (active ? colors.activeTabText : colors.text) : (active ? colors.activeTabSecondaryText : colors.tabIcon)
		)

		let showTitle = !isRenaming && (paneCount <= 2 || active || isHovered)
		let font = NSFont.systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: active ? .medium : .regular)
		let fg = active ? colors.activeTabText : colors.tabTitleText
		titleLabel.isHidden = !showTitle
		titleLabel.font = font
		titleLabel.textColor = fg
		titleLabel.stringValue = node.title.isEmpty ? "New Tab" : node.title
		inlineRenameField.isHidden = !isRenaming
		inlineRenameField.font = font
		inlineRenameField.textColor = fg

		let showClose = isHovered && !isRenaming && !isDragged && !ctx.hasActiveDrag
		closeButton.isHidden = !showClose
		closeNoDrag.isHidden = !showClose
		if showClose {
			let isPinned = node.section == .pinned
			let optHeld = NSEvent.modifierFlags.contains(.option)
			closeButton.configure(
				symbol: (isPinned && node.isLive && !optHeld) ? "minus" : "xmark", pointSize: 10,
				foreground: active ? colors.activeTabSecondaryText : colors.closeIcon, hoverFill: colors.closeHover,
				accessibilityLabel: optHeld ? "Remove from Split" : (isPinned && node.isLive ? "Close and Keep Pinned" : "Close Tab")
			)
		}
	}

	private func updateFaviconTooltip() {
		guard let ctx = context, !ctx.isFrozenSnapshot else { return }
		if isResettableFaviconHovered {
			ArcTooltipController.shared.scheduleShow(ownerID: faviconTooltipOwnerID, content: ArcTooltipContent(title: "Back to Pinned URL"), anchorView: faviconView, placement: .below, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: faviconTooltipOwnerID)
		}
	}

	func prepareForRemovalSnapshot() {
		guard let ctx = context, let node else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		layer?.backgroundColor = NSColor.clear.cgColor
		layer?.shadowOpacity = 0
		cautionBorderView.isHidden = true
		closeButton.isHidden = true
		closeNoDrag.isHidden = true
		titleLabel.font = NSFont.systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: .regular)
		titleLabel.textColor = ctx.colors.tabTitleText
		faviconView.configure(
			customIconName: node.iconName,
			favicon: node.favicon,
			showsResetIcon: false,
			resetPillColor: .clear,
			tint: ctx.colors.tabIcon
		)
	}

	override func layout() {
		super.layout()
		middleClickTarget.frame = bounds
		cautionBorderView.frame = bounds
		layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: max(6, SidebarAppearance.rowRadius - 2), cornerHeight: max(6, SidebarAppearance.rowRadius - 2), transform: nil)

		let padX: CGFloat = 7
		faviconView.frame = NSRect(x: padX, y: (bounds.height - 16) * 0.5, width: 16, height: 16)
		var trailingX = bounds.width - padX
		if !closeButton.isHidden {
			let closeSize: CGFloat = 20
			let frame = NSRect(x: max(faviconView.frame.maxX + 2, bounds.width - closeSize - 4), y: (bounds.height - closeSize) * 0.5, width: closeSize, height: closeSize)
			closeButton.frame = frame; closeNoDrag.frame = frame; trailingX = frame.minX - 2
		}
		let textX = faviconView.frame.maxX + 5
		let textW = max(0, trailingX - textX)
		titleLabel.frame = NSRect(x: textX, y: (bounds.height - 16) * 0.5, width: textW, height: 16)
		inlineRenameField.frame = NSRect(x: textX, y: (bounds.height - 18) * 0.5, width: textW, height: 18)
	}
}
