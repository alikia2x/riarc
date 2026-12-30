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
		let w = bounds.width
		let h = bounds.height
		func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }

		let stroke = BrowserAppearance.resolveSRGB(
			tintColor ?? (colors.isDark ? NSColor(white: 1, alpha: 0.94) : NSColor(white: 0, alpha: 0.72))
		)
		let openFrontFill = BrowserAppearance.resolveSRGB(
			tintColor?.withAlphaComponent(colors.isDark ? 0.16 : 0.12)
				?? (colors.isDark ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.06))
		)

		let topY = h * 0.14
		let shoulderY = h * 0.30
		let bottomY = h * 0.87
		let leftX = w * 0.07
		let rightX = w * 0.93
		let tabRightX = w * 0.42
		let tabShoulderX = w * 0.54
		let r: CGFloat = 2.2

		// Outer folder outline matching Original macOS Arc: crisp hollow body with a
		// solid top tab bar when closed, and an angled open front flap when expanded.
		let backPath = CGMutablePath()
		backPath.move(to: CGPoint(x: leftX, y: bottomY - r))
		backPath.addLine(to: CGPoint(x: leftX, y: topY + r))
		backPath.addQuadCurve(to: CGPoint(x: leftX + r, y: topY), control: CGPoint(x: leftX, y: topY))
		backPath.addLine(to: CGPoint(x: tabRightX, y: topY))
		backPath.addQuadCurve(to: CGPoint(x: tabRightX + 1.4, y: topY + 1.1), control: CGPoint(x: tabRightX + 0.9, y: topY))
		backPath.addLine(to: CGPoint(x: tabShoulderX, y: shoulderY))
		backPath.addLine(to: CGPoint(x: rightX - r, y: shoulderY))
		backPath.addQuadCurve(to: CGPoint(x: rightX, y: shoulderY + r), control: CGPoint(x: rightX, y: shoulderY))
		backPath.addLine(to: CGPoint(x: rightX, y: bottomY - r))
		backPath.addQuadCurve(to: CGPoint(x: rightX - r, y: bottomY), control: CGPoint(x: rightX, y: bottomY))
		backPath.addLine(to: CGPoint(x: leftX + r, y: bottomY))
		backPath.addQuadCurve(to: CGPoint(x: leftX, y: bottomY - r), control: CGPoint(x: leftX, y: bottomY))
		backPath.closeSubpath()

		// Solid top tab + slim shoulder lip matching Original Arc's closed folder silhouette.
		let headerBottomY = shoulderY + 0.8
		let headerPath = CGMutablePath()
		headerPath.move(to: CGPoint(x: leftX, y: headerBottomY))
		headerPath.addLine(to: CGPoint(x: leftX, y: topY + r))
		headerPath.addQuadCurve(to: CGPoint(x: leftX + r, y: topY), control: CGPoint(x: leftX, y: topY))
		headerPath.addLine(to: CGPoint(x: tabRightX, y: topY))
		headerPath.addQuadCurve(to: CGPoint(x: tabRightX + 1.4, y: topY + 1.1), control: CGPoint(x: tabRightX + 0.9, y: topY))
		headerPath.addLine(to: CGPoint(x: tabShoulderX, y: shoulderY))
		headerPath.addLine(to: CGPoint(x: rightX - r, y: shoulderY))
		headerPath.addQuadCurve(to: CGPoint(x: rightX, y: shoulderY + r), control: CGPoint(x: rightX, y: shoulderY))
		headerPath.addLine(to: CGPoint(x: rightX, y: headerBottomY))
		headerPath.closeSubpath()

		ctx.saveGState()
		ctx.setStrokeColor(stroke.cgColor)
		ctx.setFillColor(stroke.cgColor)
		ctx.setLineWidth(1.55)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)

		if t < 0.01 {
			ctx.addPath(headerPath)
			ctx.fillPath()
			ctx.addPath(backPath)
			ctx.strokePath()
		} else {
			ctx.addPath(backPath)
			ctx.strokePath()

			let flapTopY = h * lerp(0.28, 0.44)
			let flapTopLeftX = w * lerp(0.09, 0.16)
			let flapTopRightX = w * lerp(0.91, 0.95)
			let flapBottomLeftX = w * lerp(0.09, 0.10)
			let flapBottomRightX = w * lerp(0.91, 0.86)

			let flapPath = CGMutablePath()
			flapPath.move(to: CGPoint(x: flapTopLeftX + r, y: flapTopY))
			flapPath.addLine(to: CGPoint(x: flapTopRightX - r, y: flapTopY))
			flapPath.addQuadCurve(to: CGPoint(x: flapTopRightX, y: flapTopY + r), control: CGPoint(x: flapTopRightX, y: flapTopY))
			flapPath.addLine(to: CGPoint(x: flapBottomRightX, y: bottomY - r))
			flapPath.addQuadCurve(to: CGPoint(x: flapBottomRightX - r, y: bottomY), control: CGPoint(x: flapBottomRightX, y: bottomY))
			flapPath.addLine(to: CGPoint(x: flapBottomLeftX + r, y: bottomY))
			flapPath.addQuadCurve(to: CGPoint(x: flapBottomLeftX, y: bottomY - r), control: CGPoint(x: flapBottomLeftX, y: bottomY))
			flapPath.addLine(to: CGPoint(x: flapTopLeftX, y: flapTopY + r))
			flapPath.addQuadCurve(to: CGPoint(x: flapTopLeftX + r, y: flapTopY), control: CGPoint(x: flapTopLeftX, y: flapTopY))
			flapPath.closeSubpath()

			ctx.setFillColor(openFrontFill.cgColor)
			ctx.addPath(flapPath)
			ctx.drawPath(using: .fillStroke)
		}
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
		let indent = depth * SidebarAppearance.folderIndentWidth
		let iconWidth: CGFloat = 19
		let iconHeight: CGFloat = 18
		// Keep folder icon optically centered on the exact same vertical axis as Space Header & Tab favicons (cx = 18pt inside pill).
		let iconX = SidebarAppearance.tabRowLeadingInset - 1.5 + indent
		folderIconView.frame = NSRect(x: iconX, y: (pillH - iconHeight) * 0.5, width: iconWidth, height: iconHeight)

		let trailingMaxX = pillW - 10
		let textX = SidebarAppearance.tabRowLeadingInset + 16 + 11 + indent
		let textW = max(0, trailingMaxX - textX)
		titleLabel.frame = NSRect(x: textX, y: (pillH - 17) * 0.5, width: textW, height: 17)
		inlineRenameField.frame = NSRect(x: textX, y: (pillH - 19) * 0.5, width: textW, height: 19)

		topInsertionLine.frame = NSRect(x: outerPad, y: 0, width: pillW, height: 6.5)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: max(0, bounds.height - 6.5), width: pillW, height: 6.5)
	}
}
