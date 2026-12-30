import AppKit
import QuartzCore

typealias SidebarTabRowView = SidebarTabRowCellView

// MARK: - Pure-AppKit Tab Row Cell View

final class SidebarTabRowCellView: NSTableCellView, NSTextFieldDelegate {
	static let identifier = NSUserInterfaceItemIdentifier("SidebarTabRowCell")
	static let developerModeRowHeight: CGFloat = 44

	enum FaviconClickAction: Equatable {
		case resetToAnchor
		case selectTab
		case beginInlineRename
		case none
	}

	static func developerModeDomainSubtitle(for rawURL: String?) -> String? {
		guard let rawURL else { return nil }
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.lowercased() != "about:blank", let components = URLComponents(string: trimmed) else { return nil }
		if let host = components.host?.lowercased(), !host.isEmpty {
			let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			if let port = components.port, port != 80, port != 443 { return "\(cleanHost):\(port)" }
			return cleanHost
		}
		if components.scheme?.lowercased() == "file" {
			let filename = (components.path as NSString).lastPathComponent
			return filename.isEmpty ? "Local File" : filename
		}
		return nil
	}

	static func resolvedRowHeight(showsDeveloperModeChrome: Bool, developerModeSubtitle: String?) -> CGFloat {
		(showsDeveloperModeChrome && developerModeSubtitle != nil) ? developerModeRowHeight : SidebarAppearance.rowHeight
	}

	static func shouldShowTrailingActionButton(isHovered: Bool, isRenaming: Bool, isSplitDropTarget: Bool, isDraggedSource: Bool = false) -> Bool {
		isHovered && !isRenaming && !isSplitDropTarget && !isDraggedSource
	}

	static func shouldBeginInlineRename(for section: SidebarSection, clickCount: Int, isRenaming: Bool) -> Bool {
		!isRenaming && (section == .pinned || section == .today) && clickCount >= 2
	}

	static func faviconClickAction(for section: SidebarSection, clickCount: Int, isRenaming: Bool, hasAnchorURL: Bool, isAwayFromAnchor: Bool = true) -> FaviconClickAction {
		guard !isRenaming else { return .none }
		if section == .pinned && hasAnchorURL && isAwayFromAnchor { return .resetToAnchor }
		if shouldBeginInlineRename(for: section, clickCount: clickCount, isRenaming: isRenaming) { return .beginInlineRename }
		return .selectTab
	}

	private(set) var node: SidebarTreeNode?
	private var context: SidebarOutlineRenderContext?
	private(set) var isRowHovered = false, isRenaming = false
	private var isFaviconHovered = false, isTrailingHovered = false, didFinishRename = false
	private let rowTooltipOwnerID = UUID(), faviconTooltipOwnerID = UUID(), trailingTooltipOwnerID = UUID()

	var onToggleMute: ((UUID) -> Void)?, onCloseItem: ((UUID) -> Void)?, onRemovePinned: ((UUID) -> Void)?
	var onMiddleClick: ((UUID) -> Void)?, onCommitRename: ((UUID, String?) -> Void)?, onCancelRename: ((UUID) -> Void)?
	var onRestoreWebFocus: (() -> Void)?

	private let pillView = NSView(frame: .zero), splitPreviewDivider = NSView(frame: .zero), splitPreviewSlot = NSView(frame: .zero)
	private let cautionBorderView = SidebarCautionBorderView(frame: .zero), faviconView = TabRowGlyphView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: ""), subtitleLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	private let audioButton = SidebarTrailingIconButton(frame: .zero), closeButton = SidebarTrailingIconButton(frame: .zero)
	private let audioNoDrag = SidebarNoDragRegionView(frame: .zero), closeNoDrag = SidebarNoDragRegionView(frame: .zero)
	let middleClickTarget = SidebarMiddleClickTargetView(itemID: UUID(), supportsMiddleClick: true, isDraggable: true, isLiveSidebarItem: true, onMiddleClick: {})
	private let topInsertionLine = SidebarInsertionLineView(frame: .zero), bottomInsertionLine = SidebarInsertionLineView(frame: .zero)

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

		pillView.addSubview(middleClickTarget)
		middleClickTarget.onMiddleClick = { [weak self] in
			guard let self, let id = self.node?.id, !self.isRenaming else { return }
			self.onMiddleClick?(id)
		}

		cautionBorderView.isHidden = true
		pillView.addSubview(cautionBorderView)
		splitPreviewDivider.wantsLayer = true
		splitPreviewDivider.isHidden = true
		pillView.addSubview(splitPreviewDivider)
		splitPreviewSlot.wantsLayer = true
		splitPreviewSlot.layer?.cornerRadius = max(6, SidebarAppearance.rowRadius - 2)
		splitPreviewSlot.layer?.cornerCurve = .continuous
		splitPreviewSlot.layer?.borderWidth = 0.75
		splitPreviewSlot.isHidden = true
		pillView.addSubview(splitPreviewSlot)
		pillView.addSubview(faviconView)

		for label in [titleLabel, subtitleLabel] {
			label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1
			label.isEditable = false; label.isSelectable = false; label.isBordered = false; label.drawsBackground = false
			pillView.addSubview(label)
		}
		subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
		subtitleLabel.isHidden = true

		OmnibarFieldEditor.configureTextField(inlineRenameField, bordered: false, font: .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .regular), textColor: .labelColor, placeholder: "Tab Title")
		inlineRenameField.delegate = self
		inlineRenameField.isHidden = true
		inlineRenameField.unregisterDraggedTypes()
		inlineRenameField.onDidBecomeFirstResponder = { [weak self] field in
			field.currentEditor()?.unregisterDraggedTypes()
			self?.applyRenameSelectionStyle(to: field)
		}
		pillView.addSubview(inlineRenameField)

		audioButton.onClick = { [weak self] in if let id = self?.node?.id { self?.onToggleMute?(id) } }
		closeButton.onClick = { [weak self] in
			guard let self, let node = self.node else { return }
			ArcTooltipController.shared.hideImmediately()
			if node.section == .pinned && !node.isLive { self.onRemovePinned?(node.id) } else { self.onCloseItem?(node.id) }
		}
		closeButton.onHoverChanged = { [weak self] inside in
			guard let self else { return }
			self.isTrailingHovered = inside
			self.updateTooltips()
		}
		pillView.addSubview(audioNoDrag); pillView.addSubview(audioButton)
		pillView.addSubview(closeNoDrag); pillView.addSubview(closeButton)
		topInsertionLine.isHidden = true; bottomInsertionLine.isHidden = true
		addSubview(topInsertionLine); addSubview(bottomInsertionLine)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func prepareForReuse() {
		super.prepareForReuse()
		isRowHovered = false; isFaviconHovered = false; isTrailingHovered = false
		resetTrailingButtonHover(audioButton)
		resetTrailingButtonHover(closeButton)
		if isRenaming {
			didFinishRename = true
			isRenaming = false
			inlineRenameField.isHidden = true
			resignInlineRenameFirstResponderIfNeeded()
		}
		cancelAllTooltips()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		alphaValue = 1.0
		layer?.opacity = 1.0
		layer?.removeAllAnimations()
		layer?.transform = CATransform3DIdentity
		pillView.layer?.removeAllAnimations()
		CATransaction.commit()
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

	private func resignInlineRenameFirstResponderIfNeeded() {
		guard let window = inlineRenameField.window else { return }
		if window.firstResponder === inlineRenameField || window.firstResponder === inlineRenameField.currentEditor() {
			window.makeFirstResponder(nil)
		}
	}

	func configure(node: SidebarTreeNode, context: SidebarOutlineRenderContext, isHovered: Bool) {
		let sameNode = self.node?.id == node.id
		self.node = node
		self.context = context
		self.isRowHovered = isHovered
		if !isHovered { isFaviconHovered = false; isTrailingHovered = false }
		if !sameNode && isRenaming {
			didFinishRename = true
			isRenaming = false
			inlineRenameField.isHidden = true
			resignInlineRenameFirstResponderIfNeeded()
		}
		middleClickTarget.itemID = node.id
		middleClickTarget.supportsMiddleClick = true
		middleClickTarget.isDraggable = !isRenaming
		middleClickTarget.isLiveSidebarItem = !context.isFrozenSnapshot
		applyVisualState()
		needsLayout = true
	}

	func updatePointerHover(isRowHovered: Bool, pointInCell: NSPoint?) {
		let prevRow = self.isRowHovered
		let prevFav = self.isFaviconHovered
		self.isRowHovered = isRowHovered
		if isRowHovered, let pointInCell {
			let inPill = pillView.convert(pointInCell, from: self)
			self.isFaviconHovered = faviconView.frame.insetBy(dx: -3, dy: -3).contains(inPill)
		} else {
			self.isFaviconHovered = false
			self.isTrailingHovered = false
			resetTrailingButtonHover(audioButton)
			resetTrailingButtonHover(closeButton)
		}
		if prevRow != self.isRowHovered || prevFav != self.isFaviconHovered {
			applyVisualState()
			needsLayout = true
			updateTooltips()
		}
	}

	func isPointInSubcontrol(_ pointInCell: NSPoint) -> Bool {
		let inPill = pillView.convert(pointInCell, from: self)
		return (!audioButton.isHidden && audioButton.frame.contains(inPill))
			|| (!closeButton.isHidden && closeButton.frame.contains(inPill))
	}

	func isPointInFavicon(_ pointInCell: NSPoint) -> Bool {
		faviconView.frame.insetBy(dx: -3, dy: -3).contains(pillView.convert(pointInCell, from: self))
	}

	// MARK: - Inline Rename (IME-Guarded)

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
			_ = OmnibarFieldEditor.focus(
				inlineRenameField,
				textColor: isHighlightedActive ? ctx.colors.activeTabText : ctx.colors.tabTitleText,
				selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
				selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme),
				selectAll: true,
				onlySelectIfFocusing: false
			)
		}
	}

	func commitInlineRename(resignFirstResponder: Bool = true) {
		guard isRenaming, !didFinishRename, let id = node?.id else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		let trimmed = inlineRenameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
		applyVisualState()
		needsLayout = true
		if resignFirstResponder { resignInlineRenameFirstResponderIfNeeded() }
		onCommitRename?(id, trimmed.isEmpty ? nil : trimmed)
	}

	func cancelInlineRename(resignFirstResponder: Bool = true) {
		guard isRenaming, let id = node?.id else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		applyVisualState()
		needsLayout = true
		if resignFirstResponder { resignInlineRenameFirstResponderIfNeeded() }
		onCancelRename?(id)
	}

	private func applyRenameSelectionStyle(to field: NSTextField) {
		guard let ctx = context else { return }
		OmnibarFieldEditor.applySelectionStyle(
			to: field,
			textColor: isHighlightedActive ? ctx.colors.activeTabText : ctx.colors.tabTitleText,
			selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
			selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme)
		)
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
			cancelInlineRename(resignFirstResponder: true)
			onRestoreWebFocus?()
			return true
		}
		return false
	}

	// MARK: - Visual State & Layout

	private var isHighlightedActive: Bool {
		guard let node, let ctx = context else { return false }
		return !ctx.isDragged(node.id) && ctx.activeItemID == node.id && ctx.commandBarFocusTarget != .newTab
	}

	private var splitDropSlotIndex: Int? {
		guard let node, let ctx = context, ctx.hasActiveDrag, let dropTarget = ctx.dropTarget else { return nil }
		switch dropTarget {
		case .splitWith(let id) where id == node.id:
			return 1
		case .splitAt(let targetID, let slotIndex) where targetID == node.id:
			return slotIndex
		default:
			return nil
		}
	}

	private var isSplitDropTarget: Bool {
		splitDropSlotIndex != nil
	}

	private var isLeadingSplitDropPreview: Bool {
		splitDropSlotIndex == 0
	}

	private var showsBottomInsertionLine: Bool {
		guard let node, let ctx = context else { return false }
		if ctx.dropTarget == .after(node.id) { return true }
		if ctx.dropTarget == .endOfSection(.today, parentFolderID: nil),
		   node.section == .today,
		   ctx.todayCount > 0,
		   isLastRowInEnclosingOutlineView {
			return true
		}
		return false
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
		let isDragged = ctx.isDragged(node.id)
		let active = isHighlightedActive
		let splitDrop = isSplitDropTarget
		let effectiveHover = (isRowHovered && !ctx.hasActiveDrag) || ctx.highlightedTarget == .item(node.id)

		let fill: NSColor
		if splitDrop { fill = SidebarAppearance.splitDropContainerFillNSColor(isDark: colors.isDark) }
		else if isDragged { fill = colors.isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.04) }
		else if active { fill = effectiveHover ? colors.activeTabHoverFill : colors.activeTabFill }
		else { fill = effectiveHover ? colors.hover : .clear }

		pillView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(fill).cgColor
		pillView.layer?.borderWidth = splitDrop ? 0.75 : 0
		pillView.layer?.borderColor = splitDrop ? BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropContainerBorderNSColor(isDark: colors.isDark)).cgColor : nil
		pillView.layer?.shadowColor = NSColor.black.cgColor
		pillView.layer?.shadowOpacity = (active && !splitDrop) ? (colors.isDark ? 0.24 : 0.08) : 0
		pillView.layer?.shadowRadius = 4
		pillView.layer?.shadowOffset = CGSize(width: 0, height: -1)

		let contentAlpha: CGFloat = isDragged ? 0.30 : 1.0
		faviconView.alphaValue = contentAlpha
		titleLabel.alphaValue = contentAlpha
		subtitleLabel.alphaValue = contentAlpha
		alphaValue = ctx.isHiddenForLanding(node.id) ? 0 : 1

		let resetHovered = isResettableFaviconHovered
		faviconView.configure(
			customIconName: node.iconName, favicon: node.favicon, showsResetIcon: resetHovered,
			resetPillColor: resetHovered ? colors.closeHover : .clear,
			tint: resetHovered ? (active ? colors.activeTabText : colors.text) : (active ? colors.activeTabSecondaryText : colors.tabIcon),
			isDarkSurface: colors.isDark,
			monochromeInk: active ? colors.activeTabText : colors.tabTitleText
		)

		let titleFont = NSFont.systemFont(ofSize: splitDrop ? SidebarAppearance.splitTabTitleFontSize : SidebarAppearance.tabTitleFontSize, weight: active ? .medium : .regular)
		let titleColor = active ? colors.activeTabText : colors.tabTitleText
		titleLabel.isHidden = isRenaming
		titleLabel.font = titleFont
		titleLabel.textColor = titleColor
		titleLabel.stringValue = node.title.isEmpty ? "New Tab" : node.title
		inlineRenameField.isHidden = !isRenaming
		inlineRenameField.font = titleFont
		inlineRenameField.textColor = titleColor

		let showsDev = active && ctx.isDeveloperModeEnabled && !splitDrop && !isRenaming
		let devSubtitle = showsDev ? Self.developerModeDomainSubtitle(for: node.urlString ?? node.anchorURL) : nil
		subtitleLabel.isHidden = devSubtitle == nil
		subtitleLabel.stringValue = devSubtitle ?? ""
		subtitleLabel.textColor = colors.activeTabSecondaryText.withAlphaComponent(0.76)
		cautionBorderView.isHidden = !showsDev

		let showAudio = (node.isAudible || node.isMuted) && !isRenaming && !splitDrop
		audioButton.isHidden = !showAudio
		audioNoDrag.isHidden = !showAudio
		if showAudio {
			audioButton.configure(
				symbol: node.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", pointSize: 10.5,
				foreground: active ? colors.activeTabSecondaryText : (node.isMuted ? colors.mutedText : colors.secondaryText),
				hoverFill: colors.closeHover, accessibilityLabel: node.isMuted ? "Unmute Tab" : "Mute Tab"
			)
		} else {
			resetTrailingButtonHover(audioButton)
		}

		let showClose = Self.shouldShowTrailingActionButton(isHovered: isRowHovered && !ctx.hasActiveDrag, isRenaming: isRenaming, isSplitDropTarget: splitDrop, isDraggedSource: isDragged)
		closeButton.isHidden = !showClose
		closeNoDrag.isHidden = !showClose
		if showClose {
			let isPinned = node.section == .pinned
			closeButton.configure(
				symbol: (isPinned && node.isLive) ? "minus" : "xmark", pointSize: 11,
				foreground: active ? colors.activeTabSecondaryText : colors.closeIcon, hoverFill: colors.closeHover,
				accessibilityLabel: isPinned ? (node.isLive ? "Close and Keep Pinned" : "Remove Pin") : "Archive Tab"
			)
		} else {
			isTrailingHovered = false
			resetTrailingButtonHover(closeButton)
		}

		splitPreviewDivider.isHidden = !splitDrop
		splitPreviewSlot.isHidden = !splitDrop
		if splitDrop {
			splitPreviewDivider.layer?.backgroundColor = BrowserAppearance.resolveSRGB(colors.border).withAlphaComponent(0.50).cgColor
			splitPreviewSlot.layer?.backgroundColor = BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropSlotFillNSColor(isDark: colors.isDark)).cgColor
			splitPreviewSlot.layer?.borderColor = BrowserAppearance.resolveSRGB(SidebarAppearance.splitDropSlotBorderNSColor(isDark: colors.isDark)).cgColor
		}
		topInsertionLine.isHidden = ctx.dropTarget != .before(node.id)
		topInsertionLine.strokeColor = ctx.insertionStrokeColor
		bottomInsertionLine.isHidden = !showsBottomInsertionLine
		bottomInsertionLine.strokeColor = ctx.insertionStrokeColor
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel(titleLabel.stringValue)
		setAccessibilitySelected(active)
	}

	private func updateTooltips() {
		guard let node, let ctx = context, !ctx.isFrozenSnapshot else { return }
		if isResettableFaviconHovered {
			ArcTooltipController.shared.cancelOrHide(ownerID: rowTooltipOwnerID)
			ArcTooltipController.shared.scheduleShow(ownerID: faviconTooltipOwnerID, content: ArcTooltipContent(title: "Back to Pinned URL"), anchorView: faviconView, placement: .below, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: faviconTooltipOwnerID)
		}
		if isTrailingHovered && !closeButton.isHidden {
			let tip: ArcTooltipContent = node.section == .pinned
				? (node.isLive ? ArcTooltipContent.action("Close and Keep Pinned", commandID: "closeTab") : ArcTooltipContent.action("Remove pin"))
				: ArcTooltipContent.action("Archive this tab", commandID: "closeTab")
			ArcTooltipController.shared.cancelOrHide(ownerID: rowTooltipOwnerID)
			ArcTooltipController.shared.scheduleShow(ownerID: trailingTooltipOwnerID, content: tip, anchorView: closeButton, placement: .below, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: trailingTooltipOwnerID)
		}
		if isRowHovered && !isTrailingHovered && !isResettableFaviconHovered && !isRenaming && !ctx.hasActiveDrag && !isSplitDropTarget && !ctx.isDragged(node.id) {
			ArcTooltipController.shared.scheduleShow(ownerID: rowTooltipOwnerID, content: ArcTooltipContent.tabRow(title: node.title), anchorView: pillView, anchorToCursor: true, theme: ctx.theme, effectiveAppearance: effectiveAppearance)
		} else {
			ArcTooltipController.shared.cancelOrHide(ownerID: rowTooltipOwnerID)
		}
	}

	private func cancelAllTooltips() {
		ArcTooltipController.shared.cancelOrHide(ownerID: rowTooltipOwnerID)
		ArcTooltipController.shared.cancelOrHide(ownerID: faviconTooltipOwnerID)
		ArcTooltipController.shared.cancelOrHide(ownerID: trailingTooltipOwnerID)
	}

	func prepareForRemovalSnapshot() {
		guard let ctx = context, let node else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		pillView.layer?.backgroundColor = NSColor.clear.cgColor
		pillView.layer?.borderWidth = 0
		pillView.layer?.borderColor = nil
		pillView.layer?.shadowOpacity = 0
		cautionBorderView.isHidden = true
		closeButton.isHidden = true
		closeNoDrag.isHidden = true
		audioButton.isHidden = true
		audioNoDrag.isHidden = true
		topInsertionLine.isHidden = true
		bottomInsertionLine.isHidden = true
		titleLabel.font = NSFont.systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .regular)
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

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let halfSpace = SidebarAppearance.rowSpacing * 0.5
		let pillH = max(1, bounds.height - SidebarAppearance.rowSpacing)
		let pillW = max(0, bounds.width - outerPad * 2)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		pillView.frame = NSRect(x: outerPad, y: halfSpace, width: pillW, height: pillH)
		pillView.layer?.shadowPath = CGPath(roundedRect: pillView.bounds, cornerWidth: SidebarAppearance.rowRadius, cornerHeight: SidebarAppearance.rowRadius, transform: nil)
		CATransaction.commit()
		middleClickTarget.frame = pillView.bounds
		cautionBorderView.frame = pillView.bounds

		let depth = CGFloat(node?.depth ?? 0)
		let splitDrop = isSplitDropTarget
		let leadingSplitDrop = isLeadingSplitDropPreview
		let leadingX: CGFloat
		let contentMaxX: CGFloat
		if splitDrop {
			let halfW = max(1, (pillW - 7) * 0.5)
			let dividerX = 2 + halfW + 1
			splitPreviewDivider.frame = NSRect(x: dividerX, y: (pillH - 18) * 0.5, width: 1, height: 18)
			if leadingSplitDrop {
				splitPreviewSlot.frame = NSRect(x: 2, y: 2, width: halfW, height: max(1, pillH - 4))
				leadingX = dividerX + 3 + 7
				contentMaxX = pillW - 6
			} else {
				splitPreviewSlot.frame = NSRect(x: dividerX + 2, y: 2, width: max(0, pillW - (dividerX + 2) - 2), height: max(1, pillH - 4))
				leadingX = 9
				contentMaxX = 2 + halfW - 6
			}
		} else {
			leadingX = SidebarAppearance.tabRowLeadingInset + depth * SidebarAppearance.folderIndentWidth
			var rightCursor = pillW - 6
			if !closeButton.isHidden {
				let frame = NSRect(x: max(leadingX, rightCursor - 24), y: (pillH - 24) * 0.5, width: 24, height: 24)
				closeButton.frame = frame; closeNoDrag.frame = frame; rightCursor = frame.minX - 2
			}
			if !audioButton.isHidden {
				let frame = NSRect(x: max(leadingX, rightCursor - 24), y: (pillH - 24) * 0.5, width: 24, height: 24)
				audioButton.frame = frame; audioNoDrag.frame = frame; rightCursor = frame.minX - 2
			}
			contentMaxX = closeButton.isHidden && audioButton.isHidden ? (pillW - 12) : rightCursor
		}

		faviconView.frame = NSRect(x: leadingX, y: (pillH - 16) * 0.5, width: 16, height: 16)
		let textX = faviconView.frame.maxX + (splitDrop ? 5 : 11)
		let textW = max(0, contentMaxX - textX)
		let singleLineTitleY = ((pillH - 17) * 0.5).rounded(.toNearestOrAwayFromZero)
		if !subtitleLabel.isHidden {
			// pillView is unflipped (y=0 at bottom) so keep title above subtitle.
			titleLabel.frame = NSRect(x: textX, y: max(0, pillH - 6 - 17), width: textW, height: 17)
			subtitleLabel.frame = NSRect(x: textX, y: max(0, pillH - 23 - 14), width: textW, height: 14)
		} else {
			titleLabel.frame = NSRect(x: textX, y: singleLineTitleY, width: textW, height: 17)
		}
		inlineRenameField.frame = NSRect(x: textX, y: singleLineTitleY, width: textW, height: 17)

		let lineH = SidebarInsertionLineView.preferredHeight
		let topLineY: CGFloat = isFirstRowInEnclosingOutlineView ? 0 : -lineH * 0.5
		let bottomLineY: CGFloat = isLastRowInEnclosingOutlineView ? (bounds.height - 4.0) : (bounds.height - lineH * 0.5)
		topInsertionLine.frame = NSRect(x: outerPad, y: topLineY, width: pillW, height: lineH)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: bottomLineY, width: pillW, height: lineH)
		bottomInsertionLine.isHidden = !showsBottomInsertionLine
	}
}
