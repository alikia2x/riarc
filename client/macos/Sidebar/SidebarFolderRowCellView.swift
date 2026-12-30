import AppKit
import QuartzCore

typealias SidebarFolderRowView = SidebarFolderRowCellView

// MARK: - Screen-Space Triangular Hover Bridge for Folder Hover Preview

enum FolderHoverBridgeGeometry {
	static func isPointInBridgeTriangle(
		point: NSPoint,
		apex: NSPoint,
		cardTopLeft: NSPoint,
		cardBottomLeft: NSPoint,
		tolerance: CGFloat = 12
	) -> Bool {
		let expandedTop = NSPoint(x: cardTopLeft.x + tolerance, y: cardTopLeft.y + tolerance)
		let expandedBottom = NSPoint(x: cardBottomLeft.x + tolerance, y: cardBottomLeft.y - tolerance)
		let expandedApex = NSPoint(x: apex.x - tolerance, y: apex.y)
		return pointInTriangle(point, a: expandedApex, b: expandedTop, c: expandedBottom)
	}

	private static func sign(_ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint) -> CGFloat {
		(p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
	}

	private static func pointInTriangle(_ p: NSPoint, a: NSPoint, b: NSPoint, c: NSPoint) -> Bool {
		let d1 = sign(p, a, b)
		let d2 = sign(p, b, c)
		let d3 = sign(p, c, a)
		let hasNeg = (d1 < 0) || (d2 < 0) || (d3 < 0)
		let hasPos = (d1 > 0) || (d2 > 0) || (d3 > 0)
		return !(hasNeg && hasPos)
	}
}

// MARK: - Pure-AppKit CoreGraphics Folder Icon View

final class ArcFolderIconNSView: NSView {
	var isOpen: Bool = false { didSet { if oldValue != isOpen { needsDisplay = true } } }
	var colors: BrowserColors = BrowserColors(isDark: false) { didSet { needsDisplay = true } }
	var customIconName: String? { didSet { needsDisplay = true } }
	var tintColor: NSColor? { didSet { needsDisplay = true } }

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		if let custom = customIconName?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !custom.isEmpty, custom != "folder" {
			let resolvedTint = tintColor ?? colors.tabIcon
			SidebarRowGlyphDrawing.drawIcon(customIconName: custom, favicon: nil, tint: resolvedTint, in: bounds, ctx: ctx)
			return
		}

		let t: CGFloat = isOpen ? 1.0 : 0.0
		let metrics = ArcFolderIconView.geometryMetrics(for: t)
		let w = bounds.width
		let h = bounds.height
		func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }

		let stroke = BrowserAppearance.resolveSRGB(
			tintColor ?? (colors.isDark ? NSColor(white: 1, alpha: 0.76) : NSColor(white: 0, alpha: 0.56))
		)
		let paperFill = BrowserAppearance.resolveSRGB(
			tintColor?.withAlphaComponent(colors.isDark ? 0.34 : 0.22)
				?? (colors.isDark ? NSColor(white: 1, alpha: 0.22) : NSColor(white: 1, alpha: 0.92))
		)
		let backFill = BrowserAppearance.resolveSRGB(
			tintColor?.withAlphaComponent(colors.isDark ? 0.45 : 0.35)
				?? (colors.isDark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.12))
		)

		let topY = h * 0.14
		let shoulderY = h * lerp(0.29, 0.27)
		let bottomY = h * 0.86
		let backLeftX = w * 0.08
		let backRightX = w * metrics.backRightXFraction
		let tabRightX = w * lerp(0.41, 0.42)
		let tabShoulderX = w * lerp(0.54, 0.50)

		let backPath = CGMutablePath()
		backPath.move(to: CGPoint(x: backLeftX, y: bottomY - 1.6))
		backPath.addLine(to: CGPoint(x: backLeftX, y: topY + 1.6))
		backPath.addQuadCurve(to: CGPoint(x: backLeftX + 1.6, y: topY), control: CGPoint(x: backLeftX, y: topY))
		backPath.addLine(to: CGPoint(x: tabRightX, y: topY))
		backPath.addQuadCurve(to: CGPoint(x: tabRightX + 0.8, y: topY + 1.1), control: CGPoint(x: tabRightX + 0.5, y: topY))
		backPath.addLine(to: CGPoint(x: tabShoulderX, y: shoulderY))
		backPath.addLine(to: CGPoint(x: backRightX - 1.6, y: shoulderY))
		backPath.addQuadCurve(to: CGPoint(x: backRightX, y: shoulderY + 1.6), control: CGPoint(x: backRightX, y: shoulderY))
		backPath.addLine(to: CGPoint(x: backRightX, y: bottomY - 1.6))
		backPath.addQuadCurve(to: CGPoint(x: backRightX - 1.6, y: bottomY), control: CGPoint(x: backRightX, y: bottomY))
		backPath.addLine(to: CGPoint(x: backLeftX + 1.6, y: bottomY))
		backPath.addQuadCurve(to: CGPoint(x: backLeftX, y: bottomY - 1.6), control: CGPoint(x: backLeftX, y: bottomY))
		backPath.closeSubpath()

		ctx.saveGState()
		ctx.setFillColor(backFill.cgColor)
		ctx.setStrokeColor(stroke.cgColor)
		ctx.setLineWidth(1.25)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)
		ctx.addPath(backPath)
		ctx.drawPath(using: .fillStroke)

		let flapTopY = h * metrics.flapTopYFraction
		let flapTopLeftX = w * metrics.flapTopLeftXFraction
		let flapTopRightX = w * metrics.flapTopRightXFraction
		let flapBottomLeftX = w * lerp(0.08, 0.11)
		let flapBottomRightX = w * lerp(0.92, 0.85)

		let flapPath = CGMutablePath()
		flapPath.move(to: CGPoint(x: flapTopLeftX + 1.6, y: flapTopY))
		flapPath.addLine(to: CGPoint(x: flapTopRightX - 1.6, y: flapTopY))
		flapPath.addQuadCurve(to: CGPoint(x: flapTopRightX, y: flapTopY + 1.8), control: CGPoint(x: flapTopRightX + 0.2 * t, y: flapTopY))
		flapPath.addLine(to: CGPoint(x: flapBottomRightX, y: bottomY - 1.6))
		flapPath.addQuadCurve(to: CGPoint(x: flapBottomRightX - 1.6, y: bottomY), control: CGPoint(x: flapBottomRightX, y: bottomY))
		flapPath.addLine(to: CGPoint(x: flapBottomLeftX + 1.6, y: bottomY))
		flapPath.addQuadCurve(to: CGPoint(x: flapBottomLeftX, y: bottomY - 1.6), control: CGPoint(x: flapBottomLeftX, y: bottomY))
		flapPath.addLine(to: CGPoint(x: flapTopLeftX, y: flapTopY + 1.8))
		flapPath.addQuadCurve(to: CGPoint(x: flapTopLeftX + 1.6, y: flapTopY), control: CGPoint(x: flapTopLeftX, y: flapTopY))
		flapPath.closeSubpath()

		ctx.setFillColor(paperFill.cgColor)
		ctx.addPath(flapPath)
		ctx.drawPath(using: .fillStroke)
		ctx.restoreGState()
	}
}

// MARK: - Pure-AppKit Bold Folder Row Cell View

final class SidebarFolderRowCellView: NSTableCellView, NSTextFieldDelegate {
	static let identifier = NSUserInterfaceItemIdentifier("SidebarFolderRowCell")

	private(set) var node: SidebarTreeNode?
	private var context: SidebarOutlineRenderContext?
	private(set) var isRowHovered = false
	private(set) var isRenaming = false
	private var didFinishRename = false

	var onCommitRename: ((UUID, String) -> Void)?
	var onCancelRename: ((UUID) -> Void)?
	var onRestoreWebFocus: (() -> Void)?

	private let pillView = NSView(frame: .zero)
	private let folderIconView = ArcFolderIconNSView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: "")
	private let countBadgeLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	let middleClickTarget = SidebarMiddleClickTargetView(itemID: UUID(), supportsMiddleClick: false, isDraggable: true, isLiveSidebarItem: true, onMiddleClick: {})
	private let topInsertionLine = SidebarInsertionLineView(frame: .zero)
	private let bottomInsertionLine = SidebarInsertionLineView(frame: .zero)

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false

		pillView.wantsLayer = true
		pillView.layer?.cornerRadius = SidebarAppearance.rowRadius
		pillView.layer?.cornerCurve = .continuous
		pillView.layer?.masksToBounds = true
		addSubview(pillView)

		pillView.addSubview(middleClickTarget)
		pillView.addSubview(folderIconView)

		titleLabel.font = .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .bold)
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.maximumNumberOfLines = 1
		titleLabel.isEditable = false
		titleLabel.isSelectable = false
		titleLabel.isBordered = false
		titleLabel.drawsBackground = false
		pillView.addSubview(titleLabel)

		countBadgeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
		countBadgeLabel.alignment = .right
		countBadgeLabel.isEditable = false
		countBadgeLabel.isSelectable = false
		countBadgeLabel.isBordered = false
		countBadgeLabel.drawsBackground = false
		countBadgeLabel.isHidden = true
		pillView.addSubview(countBadgeLabel)

		OmnibarFieldEditor.configureTextField(
			inlineRenameField,
			bordered: false,
			font: .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .bold),
			textColor: .labelColor,
			placeholder: "Folder Name"
		)
		inlineRenameField.delegate = self
		inlineRenameField.isHidden = true
		inlineRenameField.unregisterDraggedTypes()
		inlineRenameField.onDidBecomeFirstResponder = { [weak self] field in
			field.currentEditor()?.unregisterDraggedTypes()
			self?.applyRenameSelectionStyle(to: field)
		}
		pillView.addSubview(inlineRenameField)

		topInsertionLine.isHidden = true
		bottomInsertionLine.isHidden = true
		addSubview(topInsertionLine)
		addSubview(bottomInsertionLine)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func prepareForReuse() {
		super.prepareForReuse()
		isRowHovered = false
		if isRenaming {
			didFinishRename = true
			isRenaming = false
			inlineRenameField.isHidden = true
			resignInlineRenameFirstResponderIfNeeded()
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		alphaValue = 1.0
		layer?.opacity = 1.0
		layer?.removeAllAnimations()
		layer?.transform = CATransform3DIdentity
		CATransaction.commit()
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
		if !sameNode && isRenaming {
			didFinishRename = true
			isRenaming = false
			inlineRenameField.isHidden = true
			resignInlineRenameFirstResponderIfNeeded()
		}

		middleClickTarget.itemID = node.id
		middleClickTarget.supportsMiddleClick = false
		middleClickTarget.isDraggable = !isRenaming
		middleClickTarget.isLiveSidebarItem = !context.isFrozenSnapshot

		applyVisualState()
		needsLayout = true
	}

	func setRowHovered(_ hovered: Bool) {
		guard isRowHovered != hovered else { return }
		isRowHovered = hovered
		applyVisualState()
	}

	// MARK: - Inline Rename (IME-Guarded)

	func beginInlineRename() {
		guard let node, !isRenaming else { return }
		isRenaming = true
		didFinishRename = false
		middleClickTarget.isDraggable = false
		inlineRenameField.stringValue = node.title
		applyVisualState()
		needsLayout = true
		layoutSubtreeIfNeeded()
		focusInlineRenameField()
	}

	func commitInlineRename(resignFirstResponder: Bool = true) {
		guard isRenaming, !didFinishRename, let node else { return }
		didFinishRename = true
		isRenaming = false
		middleClickTarget.isDraggable = true
		let trimmed = inlineRenameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
		applyVisualState()
		needsLayout = true
		if resignFirstResponder { resignInlineRenameFirstResponderIfNeeded() }
		if !trimmed.isEmpty && trimmed != node.title {
			onCommitRename?(node.id, trimmed)
		} else {
			onCancelRename?(node.id)
		}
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

	private func focusInlineRenameField() {
		guard let ctx = context else { return }
		_ = OmnibarFieldEditor.focus(
			inlineRenameField,
			textColor: ctx.colors.text,
			selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
			selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme),
			selectAll: true,
			onlySelectIfFocusing: false
		)
	}

	private func applyRenameSelectionStyle(to field: NSTextField) {
		guard let ctx = context else { return }
		OmnibarFieldEditor.applySelectionStyle(
			to: field,
			textColor: ctx.colors.text,
			selectionFillColor: ctx.colors.commandSelectionColor(for: ctx.theme),
			selectionTextColor: ctx.colors.commandSelectionTextColor(for: ctx.theme)
		)
	}

	func controlTextDidChange(_ obj: Notification) {
		guard let field = obj.object as? NSTextField else { return }
		if IMECompositionGuard.hasActiveMarkedText(in: field) { return }
		applyRenameSelectionStyle(to: field)
	}

	func controlTextDidEndEditing(_ obj: Notification) {
		commitInlineRename(resignFirstResponder: false)
	}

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

	private func applyVisualState() {
		guard let node, let ctx = context else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		let colors = ctx.colors
		let isDragged = ctx.isDragged(node.id)
		let isDropInto = ctx.dropTarget == .intoFolder(node.id)
		let isPreviewing = ctx.hoveredPreviewFolderID == node.id
		let rightClickHighlighted = ctx.highlightedTarget == .item(node.id)
		let effectiveHover = (!ctx.hasActiveDrag && (isRowHovered || isPreviewing)) || rightClickHighlighted

		let fill: NSColor
		if isDragged {
			fill = colors.isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.04)
		} else if isDropInto {
			fill = colors.isDark ? NSColor(white: 1, alpha: 0.26) : NSColor(white: 0, alpha: 0.14)
		} else {
			fill = effectiveHover ? colors.hover : .clear
		}
		pillView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(fill).cgColor

		let contentAlpha: CGFloat = isDragged ? 0.30 : 1.0
		folderIconView.alphaValue = contentAlpha
		titleLabel.alphaValue = contentAlpha
		countBadgeLabel.alphaValue = contentAlpha
		alphaValue = ctx.isHiddenForLanding(node.id) ? 0 : 1

		folderIconView.isOpen = !node.isCollapsed
		folderIconView.colors = colors
		folderIconView.customIconName = node.iconName
		folderIconView.tintColor = SidebarAppearance.color(fromHex: node.colorTintHex)

		let displayTitle = node.title.isEmpty ? "Folder" : node.title
		titleLabel.isHidden = isRenaming
		titleLabel.textColor = colors.text
		titleLabel.stringValue = displayTitle

		inlineRenameField.isHidden = !isRenaming
		inlineRenameField.textColor = colors.text

		let tabCount = SidebarFolderPreviewLogic.flattenedTabs(in: node).count
		let showBadge = !isRenaming && node.isCollapsed && tabCount > 0
		countBadgeLabel.isHidden = !showBadge
		countBadgeLabel.stringValue = showBadge ? "\(tabCount)" : ""
		countBadgeLabel.textColor = colors.mutedText

		topInsertionLine.isHidden = ctx.dropTarget != .before(node.id)
		topInsertionLine.strokeColor = ctx.insertionStrokeColor
		bottomInsertionLine.isHidden = ctx.dropTarget != .after(node.id)
		bottomInsertionLine.strokeColor = ctx.insertionStrokeColor

		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel("\(displayTitle), \(node.isCollapsed ? "collapsed" : "expanded")")
	}

	func prepareForRemovalSnapshot() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		pillView.layer?.backgroundColor = NSColor.clear.cgColor
		topInsertionLine.isHidden = true
		bottomInsertionLine.isHidden = true
	}

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let halfSpace = SidebarAppearance.rowSpacing * 0.5
		let pillH = SidebarAppearance.rowHeight
		let pillW = max(0, bounds.width - outerPad * 2)
		pillView.frame = NSRect(x: outerPad, y: halfSpace, width: pillW, height: pillH)
		middleClickTarget.frame = pillView.bounds

		let depth = CGFloat(node?.depth ?? 0)
		let iconX = 10 + depth * SidebarAppearance.folderIndentWidth
		folderIconView.frame = NSRect(x: iconX, y: (pillH - 15) * 0.5, width: 17, height: 15)

		var trailingMaxX = pillW - 10
		if !countBadgeLabel.isHidden {
			let badgeW: CGFloat = 24
			countBadgeLabel.frame = NSRect(x: max(iconX + 26, trailingMaxX - badgeW), y: (pillH - 14) * 0.5, width: badgeW, height: 14)
			trailingMaxX = countBadgeLabel.frame.minX - 6
		}

		let textX = folderIconView.frame.maxX + 9
		let textW = max(0, trailingMaxX - textX)
		titleLabel.frame = NSRect(x: textX, y: (pillH - 17) * 0.5, width: textW, height: 17)
		inlineRenameField.frame = NSRect(x: textX, y: (pillH - 19) * 0.5, width: textW, height: 19)

		topInsertionLine.frame = NSRect(x: outerPad, y: 0, width: pillW, height: 6.5)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: max(0, bounds.height - 6.5), width: pillW, height: 6.5)
	}
}
