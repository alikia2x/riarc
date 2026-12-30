import AppKit
import QuartzCore

// MARK: - Individual Per-Half Split Slot View

final class SidebarSplitSlotView: NSView, NSTextFieldDelegate {
	let itemID: UUID
	private(set) var node: SidebarTreeNode?
	private var groupID: UUID?
	private var paneCount: Int = 2
	private var leadingIndent: CGFloat = 0
	private var wantsTitleVisible: Bool = true
	private var context: SidebarOutlineRenderContext?
	private(set) var isHovered = false
	private var isFaviconHovered = false
	private var isTrailingHovered = false
	private var isRightClickHighlighted = false
	private(set) var isRenaming = false
	private var didFinishRename = false
	private var optionModifierOverride: Bool?
	private let faviconTooltipOwnerID = UUID()
	private let trailingTooltipOwnerID = UUID()

	var onToggleMute: ((UUID) -> Void)?
	var onCloseItem: ((UUID) -> Void)?
	var onRemoveFromSplit: ((UUID) -> Void)?
	var onMiddleClick: ((UUID) -> Void)?
	var onCommitRename: ((UUID, String?) -> Void)?
	var onCancelRename: ((UUID) -> Void)?
	var onRestoreWebFocus: (() -> Void)?

	private let faviconView = TabRowGlyphView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	private let audioButton = SidebarTrailingIconButton(frame: .zero)
	private let audioNoDrag = SidebarNoDragRegionView(frame: .zero)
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
		inlineRenameField.onDidBecomeFirstResponder = { [weak self] field in
			field.currentEditor()?.unregisterDraggedTypes()
			self?.applyRenameSelectionStyle(to: field)
		}
		addSubview(inlineRenameField)

		audioButton.onClick = { [weak self] in
			guard let self else { return }
			self.onToggleMute?(self.itemID)
		}
		addSubview(audioNoDrag)
		addSubview(audioButton)

		closeButton.onClick = { [weak self] in
			guard let self, let node = self.node else { return }
			ArcTooltipController.shared.hideImmediately()
			if self.isOptionHeld || (node.section == .pinned && !node.isLive) {
				self.onRemoveFromSplit?(node.id)
			} else {
				self.onCloseItem?(node.id)
			}
		}
		closeButton.onHoverChanged = { [weak self] inside in
			guard let self else { return }
			self.isTrailingHovered = inside
			self.updateTooltips()
		}
		addSubview(closeNoDrag)
		addSubview(closeButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func configure(
		node: SidebarTreeNode,
		groupID: UUID,
		paneCount: Int,
		leadingIndent: CGFloat = 0,
		context: SidebarOutlineRenderContext,
		isHovered: Bool,
		isRightClickHighlighted: Bool
	) {
		self.node = node
		self.groupID = groupID
		self.paneCount = paneCount
		self.leadingIndent = max(0, leadingIndent)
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
		if !hovered {
			self.isTrailingHovered = false
			self.optionModifierOverride = nil
			resetTrailingButtonHover(audioButton)
			resetTrailingButtonHover(closeButton)
		}
		if changed {
			applyVisualState()
			needsLayout = true
			updateTooltips()
		}
	}

	func refreshModifierVisuals(optionHeld: Bool? = nil) {
		optionModifierOverride = optionHeld
		guard isHovered && !isRenaming else { return }
		applyVisualState()
		updateTooltips()
	}

	func cancelAllTooltips() {
		ArcTooltipController.shared.cancelOrHide(ownerID: faviconTooltipOwnerID)
		ArcTooltipController.shared.cancelOrHide(ownerID: trailingTooltipOwnerID)
	}

	func resetButtonHoverStates() {
		isTrailingHovered = false
		resetTrailingButtonHover(audioButton)
		resetTrailingButtonHover(closeButton)
	}

	private func resetTrailingButtonHover(_ button: SidebarTrailingIconButton) {
		if let synthetic = NSEvent.otherEvent(
			with: .applicationDefined,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			subtype: 0,
			data1: 0,
			data2: 0
		) {
			button.mouseExited(with: synthetic)
		}
		button.layer?.backgroundColor = NSColor.clear.cgColor
	}

	private var isOptionHeld: Bool {
		optionModifierOverride ?? NSEvent.modifierFlags.contains(.option)
	}

	func isPointInSubcontrol(_ pointInSlot: NSPoint) -> Bool {
		(!audioButton.isHidden && audioButton.frame.contains(pointInSlot))
			|| (!closeButton.isHidden && closeButton.frame.contains(pointInSlot))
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

	private func resignInlineRenameFirstResponderIfNeeded() {
		guard let window = inlineRenameField.window else { return }
		if window.firstResponder === inlineRenameField || window.firstResponder === inlineRenameField.currentEditor() {
			window.makeFirstResponder(nil)
		}
	}

	private func applyRenameSelectionStyle(to field: NSTextField) {
		guard let ctx = context else { return }
		let active = isHighlightedActive
		OmnibarFieldEditor.applySelectionStyle(
			to: field,
			textColor: active ? ctx.colors.activeTabText : ctx.colors.tabTitleText,
			selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
			selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme)
		)
	}

	func cancelRenameIfNeeded(resignFirstResponder: Bool = true) {
		guard isRenaming else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		applyVisualState()
		needsLayout = true
		if resignFirstResponder { resignInlineRenameFirstResponderIfNeeded() }
	}

	func commitInlineRename(resignFirstResponder: Bool = true) {
		guard isRenaming, !didFinishRename else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		let trimmed = inlineRenameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
		applyVisualState()
		needsLayout = true
		if resignFirstResponder { resignInlineRenameFirstResponderIfNeeded() }
		onCommitRename?(itemID, trimmed.isEmpty ? nil : trimmed)
	}

	func controlTextDidChange(_ obj: Notification) {
		guard let field = obj.object as? NSTextField, !IMECompositionGuard.hasActiveMarkedText(in: field) else { return }
		applyRenameSelectionStyle(to: field)
	}

	func controlTextDidEndEditing(_ obj: Notification) { commitInlineRename(resignFirstResponder: false) }

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		if textView.hasMarkedText() { return false }
		if commandSelector == #selector(NSResponder.insertNewline(_:)) {
			commitInlineRename(resignFirstResponder: true)
			onRestoreWebFocus?()
			return true
		}
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
			cancelRenameIfNeeded(resignFirstResponder: true)
			onCancelRename?(itemID)
			onRestoreWebFocus?()
			return true
		}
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
		layer?.shadowOffset = CGSize(width: 0, height: -1)

		alphaValue = ctx.isHiddenForLanding(itemID) ? 0 : (isDragged ? 0.30 : 1.0)
		cautionBorderView.isHidden = !(active && ctx.isDeveloperModeEnabled)

		let resetHovered = isResettableFaviconHovered
		faviconView.configure(
			customIconName: node.iconName, favicon: node.favicon, showsResetIcon: resetHovered,
			resetPillColor: resetHovered ? colors.closeHover : .clear,
			tint: resetHovered ? (active ? colors.activeTabText : colors.text) : (active ? colors.activeTabSecondaryText : colors.tabIcon),
			isDarkSurface: colors.isDark,
			monochromeInk: active ? colors.activeTabText : colors.tabTitleText
		)

		let showTitle = !isRenaming && (paneCount <= 2 || active || isHovered)
		wantsTitleVisible = showTitle
		let font = NSFont.systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: active ? .medium : .regular)
		let fg = active ? colors.activeTabText : colors.tabTitleText
		titleLabel.isHidden = !showTitle
		titleLabel.font = font
		titleLabel.textColor = fg
		titleLabel.stringValue = node.title.isEmpty ? "New Tab" : node.title
		inlineRenameField.isHidden = !isRenaming
		inlineRenameField.font = font
		inlineRenameField.textColor = fg

		let showAudio = (node.isAudible || node.isMuted) && !isRenaming
		audioButton.isHidden = !showAudio
		audioNoDrag.isHidden = !showAudio
		if showAudio {
			audioButton.configure(
				symbol: node.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", pointSize: 9.5,
				foreground: active ? colors.activeTabSecondaryText : (node.isMuted ? colors.mutedText : colors.secondaryText),
				hoverFill: colors.closeHover, accessibilityLabel: node.isMuted ? "Unmute Tab" : "Mute Tab"
			)
		} else {
			resetTrailingButtonHover(audioButton)
		}

		let showClose = isHovered && !isRenaming && !isDragged && !ctx.hasActiveDrag
		closeButton.isHidden = !showClose
		closeNoDrag.isHidden = !showClose
		if showClose {
			let isPinned = node.section == .pinned
			let optHeld = isOptionHeld
			closeButton.configure(
				symbol: (isPinned && node.isLive && !optHeld) ? "minus" : "xmark", pointSize: 10,
				foreground: active ? colors.activeTabSecondaryText : colors.closeIcon, hoverFill: colors.closeHover,
				accessibilityLabel: optHeld ? "Remove from Split" : (isPinned && node.isLive ? "Close and Keep Pinned" : "Close Tab")
			)
		} else {
			isTrailingHovered = false
			resetTrailingButtonHover(closeButton)
		}
	}

	private func updateTooltips() {
		guard let node, let ctx = context, !ctx.isFrozenSnapshot else { return }
		if isResettableFaviconHovered {
			ArcTooltipController.shared.scheduleShow(ownerID: faviconTooltipOwnerID, content: ArcTooltipContent(title: "Back to Pinned URL"), anchorView: faviconView, placement: .below, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: faviconTooltipOwnerID)
		}
		if isTrailingHovered && !closeButton.isHidden {
			let optHeld = isOptionHeld
			let tip: ArcTooltipContent
			if optHeld || (node.section == .pinned && !node.isLive) {
				tip = ArcTooltipContent(title: "Remove from Split")
			} else if node.section == .pinned {
				tip = ArcTooltipContent.action("Close and Keep Pinned", commandID: "closeTab")
			} else {
				tip = ArcTooltipContent.action("Archive this tab", commandID: "closeTab")
			}
			ArcTooltipController.shared.scheduleShow(ownerID: trailingTooltipOwnerID, content: tip, anchorView: closeButton, placement: .below, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: trailingTooltipOwnerID)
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
		audioButton.isHidden = true
		audioNoDrag.isHidden = true
		closeButton.isHidden = true
		closeNoDrag.isHidden = true
		titleLabel.font = NSFont.systemFont(ofSize: SidebarAppearance.splitTabTitleFontSize, weight: .regular)
		titleLabel.textColor = ctx.colors.tabTitleText
		faviconView.configure(
			customIconName: node.iconName,
			favicon: node.favicon,
			showsResetIcon: false,
			resetPillColor: .clear,
			tint: ctx.colors.tabIcon,
			isDarkSurface: ctx.colors.isDark,
			monochromeInk: ctx.colors.tabTitleText
		)
	}

	private static let minReadableCompactTitleWidth: CGFloat = 26

	override func layout() {
		super.layout()
		middleClickTarget.frame = bounds
		cautionBorderView.frame = bounds
		layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: max(6, SidebarAppearance.rowRadius - 2), cornerHeight: max(6, SidebarAppearance.rowRadius - 2), transform: nil)

		let isCompactMultiPane = paneCount > 2
		let basePadX: CGFloat = isCompactMultiPane ? 6 : 7
		let iconGap: CGFloat = isCompactMultiPane ? 4 : 5
		let buttonSize: CGFloat = 20

		// Apply folder depth indent inside the first slot for 2-pane splits while reserving
		// enough space for readable title text on narrow sidebars.
		let effectiveIndent: CGFloat = (!isCompactMultiPane && leadingIndent > 0)
			? min(leadingIndent, max(0, bounds.width - basePadX - 16 - iconGap - basePadX - 46))
			: 0
		let padX = basePadX + effectiveIndent

		var rightCursor = bounds.width - 4
		var trailingX = bounds.width - basePadX
		let hasTrailingButtons = !closeButton.isHidden || !audioButton.isHidden
		if !closeButton.isHidden {
			let frame = NSRect(x: max(basePadX + 18, rightCursor - buttonSize), y: (bounds.height - buttonSize) * 0.5, width: buttonSize, height: buttonSize)
			closeButton.frame = frame; closeNoDrag.frame = frame
			rightCursor = frame.minX - 2
			trailingX = rightCursor
		}
		if !audioButton.isHidden {
			let frame = NSRect(x: max(basePadX + 18, rightCursor - buttonSize), y: (bounds.height - buttonSize) * 0.5, width: buttonSize, height: buttonSize)
			audioButton.frame = frame; audioNoDrag.frame = frame
			rightCursor = frame.minX - 2
			trailingX = rightCursor
		}

		let textX = padX + 16 + iconGap
		let textW = max(0, trailingX - textX)
		let minTitleW: CGFloat = isCompactMultiPane ? Self.minReadableCompactTitleWidth : 14
		let showTitleNow = wantsTitleVisible && textW >= minTitleW
		titleLabel.isHidden = !showTitleNow

		let iconY = (bounds.height - 16) * 0.5
		if showTitleNow || isRenaming {
			faviconView.frame = NSRect(x: padX, y: iconY, width: 16, height: 16)
		} else if hasTrailingButtons {
			// Balance favicon cleanly to the left of trailing close/audio controls without bare "...".
			let availableLeading = max(16, rightCursor - 4)
			let centeredX = max(4, (4 + (availableLeading - 16) * 0.5).rounded(.toNearestOrAwayFromZero))
			faviconView.frame = NSRect(x: centeredX, y: iconY, width: 16, height: 16)
		} else {
			let centeredX = ((bounds.width - 16) * 0.5).rounded(.toNearestOrAwayFromZero)
			faviconView.frame = NSRect(x: centeredX, y: iconY, width: 16, height: 16)
		}

		let titleY = ((bounds.height - 16) * 0.5).rounded(.toNearestOrAwayFromZero)
		titleLabel.frame = NSRect(x: textX, y: titleY, width: textW, height: 16)
		inlineRenameField.frame = NSRect(x: textX, y: titleY, width: textW, height: 16)
	}
}
