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

	/// Original Arc's diagonal hover-aim corridor: moving rightward from the hovered folder row
	/// toward the preview card within |dy/dx| <= 3.0 (~71.5 deg cone) and within 250 pt past the
	/// sidebar edge locks hover so crossing adjacent sidebar rows never switches or dismisses.
	static func isMovingTowardPreviewCard(
		from previousPoint: NSPoint,
		to currentPoint: NSPoint,
		sidebarRightEdgeX: CGFloat,
		maxSlope: CGFloat = 3.0,
		maxReachPastSidebar: CGFloat = 250.0
	) -> Bool {
		let dx = currentPoint.x - previousPoint.x
		guard dx > 0.25 else { return false }
		guard currentPoint.x < sidebarRightEdgeX + maxReachPastSidebar else { return false }
		let dy = abs(currentPoint.y - previousPoint.y)
		return (dy / dx) <= maxSlope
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

// MARK: - Pure-AppKit 3D Two-Layer Folder Icon View (1:1 Original Arc FolderIconView)

final class ArcFolderIconNSView: NSView {
	var isOpen: Bool = false {
		didSet {
			if oldValue != isOpen {
				updateLayerTransforms(animated: window?.isVisible == true && !DesignTokens.Motion.reduceMotion)
			}
		}
	}
	var colors: BrowserColors = BrowserColors(isDark: false) { didSet { updateLayerAppearance() } }
	var theme: SpaceTheme = .default { didSet { updateLayerAppearance() } }
	var customIconName: String? { didSet { updateIconMode() } }
	var tintColor: NSColor? { didSet { updateLayerAppearance() } }

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	private let backLayer = CAShapeLayer()
	private let backShadingLayer = CAGradientLayer()
	private let backShadingMaskLayer = CAShapeLayer()
	private let frontContainerLayer = CALayer()
	private let frontPathLayer = CAShapeLayer()
	private let frontShadingLayer = CAGradientLayer()
	private let frontShadingMaskLayer = CAShapeLayer()

	private var hasCustomIcon: Bool {
		guard let custom = customIconName?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
		return !custom.isEmpty && custom != "folder"
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		if #available(macOS 14.0, *) { clipsToBounds = false }
		wantsLayer = true
		layer?.masksToBounds = false
		configureLayers()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	private func configureLayers() {
		guard let root = layer else { return }
		root.masksToBounds = false

		// Back folder plate with subtle vertical-diagonal shading gradient.
		backLayer.anchorPoint = CGPoint(x: 0, y: 1)
		backLayer.lineJoin = .round
		backLayer.lineCap = .round
		backLayer.masksToBounds = false

		backShadingLayer.colors = [
			NSColor(white: 0, alpha: 0.0).cgColor,
			NSColor(white: 0, alpha: 0.36).cgColor
		]
		backShadingLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
		backShadingLayer.endPoint = CGPoint(x: 0.6, y: 1.0)
		backShadingLayer.mask = backShadingMaskLayer
		backLayer.addSublayer(backShadingLayer)

		// Front pocket container hinged at bottom-left (anchorPoint = (0, 1)).
		frontContainerLayer.anchorPoint = CGPoint(x: 0, y: 1)
		frontContainerLayer.masksToBounds = false

		frontPathLayer.lineJoin = .round
		frontPathLayer.lineCap = .round
		frontPathLayer.masksToBounds = false

		frontShadingLayer.colors = [
			NSColor(white: 0, alpha: 0.0).cgColor,
			NSColor(white: 0, alpha: 0.15).cgColor
		]
		frontShadingLayer.startPoint = CGPoint(x: 0.1, y: 0.0)
		frontShadingLayer.endPoint = CGPoint(x: 0.9, y: 1.0)
		frontShadingLayer.mask = frontShadingMaskLayer
		frontPathLayer.addSublayer(frontShadingLayer)

		frontContainerLayer.addSublayer(frontPathLayer)
		root.addSublayer(backLayer)
		root.addSublayer(frontContainerLayer)
		updateLayerAppearance()
	}

	func snapOpenState(_ open: Bool) {
		isOpen = open
		updateLayerTransforms(animated: false)
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		updateLayerGeometry()
	}

	override func layout() {
		super.layout()
		updateLayerGeometry()
	}

	private func pixelAlign(_ value: CGFloat, scale: CGFloat) -> CGFloat {
		(value * scale).rounded() / scale
	}

	private func updateIconMode() {
		let custom = hasCustomIcon
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		backLayer.isHidden = custom
		frontContainerLayer.isHidden = custom
		CATransaction.commit()
		if !custom {
			updateLayerGeometry()
			updateLayerAppearance()
			updateLayerTransforms(animated: false)
		}
		needsDisplay = true
	}

	private func updateLayerGeometry() {
		guard bounds.width > 1, bounds.height > 1 else { return }
		let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
		let w = bounds.width
		let h = bounds.height
		let strokeWidth = pixelAlign(1.25, scale: scale)
		let inset = pixelAlign(strokeWidth * 0.5, scale: scale)
		let contentW = max(2, w - inset * 2)
		let contentH = max(2, h - inset * 2)
		let r = max(1.5, (contentW / 7.0).rounded())
		let frontTopInset = pixelAlign((contentH * 0.25).rounded(), scale: scale)
		let shoulderY = floor(frontTopInset / 1.5)
		let tabRightX = pixelAlign(contentW * 0.42, scale: scale)
		let tabShoulderX = pixelAlign(contentW * 0.58, scale: scale)

		// Back folder shell: smooth angled tab from (0.42W, 0) to (0.58W, shoulderY) with r = 2pt corners.
		let backPath = CGMutablePath()
		backPath.move(to: CGPoint(x: 0, y: contentH - r))
		backPath.addLine(to: CGPoint(x: 0, y: r))
		backPath.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: tabRightX, y: 0), radius: r)
		backPath.addLine(to: CGPoint(x: tabRightX - 0.8, y: 0))
		backPath.addQuadCurve(to: CGPoint(x: tabRightX + 0.6, y: 0.5), control: CGPoint(x: tabRightX, y: 0))
		backPath.addLine(to: CGPoint(x: tabShoulderX - 0.5, y: shoulderY - 0.25))
		backPath.addQuadCurve(to: CGPoint(x: tabShoulderX + 0.6, y: shoulderY), control: CGPoint(x: tabShoulderX, y: shoulderY))
		backPath.addLine(to: CGPoint(x: contentW - r, y: shoulderY))
		backPath.addArc(tangent1End: CGPoint(x: contentW, y: shoulderY), tangent2End: CGPoint(x: contentW, y: contentH), radius: r)
		backPath.addLine(to: CGPoint(x: contentW, y: contentH - r))
		backPath.addArc(tangent1End: CGPoint(x: contentW, y: contentH), tangent2End: CGPoint(x: 0, y: contentH), radius: r)
		backPath.addLine(to: CGPoint(x: r, y: contentH))
		backPath.addArc(tangent1End: CGPoint(x: 0, y: contentH), tangent2End: CGPoint(x: 0, y: 0), radius: r)
		backPath.closeSubpath()

		// Front pocket: pure rounded rect inset from top by frontTopInset (0.25H), height 0.75H.
		let frontH = max(2, contentH - frontTopInset)
		let frontRect = CGRect(x: 0, y: 0, width: contentW, height: frontH)
		let frontPath = CGPath(roundedRect: frontRect, cornerWidth: r, cornerHeight: r, transform: nil)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for sub in [backLayer, backShadingLayer, backShadingMaskLayer, frontContainerLayer, frontPathLayer, frontShadingLayer, frontShadingMaskLayer] {
			sub.contentsScale = scale
		}

		let bottomLeftPos = CGPoint(x: inset, y: inset + contentH)
		backLayer.bounds = CGRect(x: 0, y: 0, width: contentW, height: contentH)
		backLayer.position = bottomLeftPos
		backLayer.path = backPath
		backLayer.lineWidth = strokeWidth

		backShadingLayer.frame = backLayer.bounds
		backShadingMaskLayer.frame = backLayer.bounds
		backShadingMaskLayer.path = backPath

		frontContainerLayer.bounds = CGRect(x: 0, y: 0, width: contentW, height: frontH)
		frontContainerLayer.position = bottomLeftPos

		frontPathLayer.frame = frontContainerLayer.bounds
		frontPathLayer.path = frontPath
		frontPathLayer.lineWidth = strokeWidth

		frontShadingLayer.frame = frontPathLayer.bounds
		frontShadingMaskLayer.frame = frontPathLayer.bounds
		frontShadingMaskLayer.path = frontPath
		CATransaction.commit()

		updateLayerTransforms(animated: false)
	}

	private func darkSurfaceBaseColor() -> NSColor {
		if theme.style != .default, let first = theme.colors.first {
			let base = NSColor(srgbRed: first.red, green: first.green, blue: first.blue, alpha: 1.0)
			// Keep front pocket harmonized with colorful dark Space gradients while staying
			// deep enough to preserve clear separation against the lighter back plate.
			return base.blended(withFraction: 0.28, of: NSColor(white: 0.08, alpha: 1.0)) ?? base
		}
		return NSColor(srgbRed: 0.16, green: 0.16, blue: 0.175, alpha: 1.0)
	}

	private func updateLayerAppearance() {
		let stroke: NSColor
		let backFill: NSColor
		let frontFill: NSColor

		if let tintColor {
			stroke = BrowserAppearance.resolveSRGB(tintColor)
			if colors.isDark {
				let darkBase = darkSurfaceBaseColor()
				backFill = BrowserAppearance.resolveSRGB(tintColor.withAlphaComponent(0.50))
				frontFill = BrowserAppearance.resolveSRGB(
					(tintColor.blended(withFraction: 0.62, of: darkBase) ?? darkBase).withAlphaComponent(0.94)
				)
			} else {
				backFill = BrowserAppearance.resolveSRGB(tintColor.withAlphaComponent(0.22))
				frontFill = BrowserAppearance.resolveSRGB(
					(tintColor.blended(withFraction: 0.78, of: .white) ?? NSColor(white: 0.96, alpha: 1.0))
				)
			}
		} else if colors.isDark {
			let darkBase = darkSurfaceBaseColor()
			stroke = BrowserAppearance.resolveSRGB(NSColor(white: 0.92, alpha: 0.92))
			backFill = BrowserAppearance.resolveSRGB(
				(darkBase.blended(withFraction: 0.40, of: .white) ?? NSColor(white: 0.46, alpha: 1.0)).withAlphaComponent(0.92)
			)
			frontFill = BrowserAppearance.resolveSRGB(darkBase.withAlphaComponent(0.94))
		} else {
			stroke = BrowserAppearance.resolveSRGB(NSColor(white: 0.0, alpha: 0.56))
			backFill = BrowserAppearance.resolveSRGB(NSColor(white: 0.0, alpha: 0.13))
			frontFill = BrowserAppearance.resolveSRGB(NSColor(white: 1.0, alpha: 0.92))
		}

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		backLayer.strokeColor = stroke.cgColor
		backLayer.fillColor = backFill.cgColor
		frontPathLayer.strokeColor = stroke.cgColor
		frontPathLayer.fillColor = frontFill.cgColor
		CATransaction.commit()
		if hasCustomIcon {
			needsDisplay = true
		}
	}

	private func updateLayerTransforms(animated: Bool) {
		var perspective = CATransform3DIdentity
		perspective.m34 = -1.0 / 350.0

		let backTarget: CATransform3D
		let frontTarget: CATransform3D
		let backShadeOpacity: Float
		let frontShadeOpacity: Float

		if isOpen {
			// Original Arc open-folder 3D perspective: translate X +3pt, yaw +32°,
			// back plate pitches away (+28°), front pocket hinges open forward (-30°).
			let deg = CGFloat.pi / 180.0
			let base = CATransform3DRotate(
				CATransform3DTranslate(perspective, 3.0, 0, 0),
				32.0 * deg,
				0, 1, 0
			)
			backTarget = CATransform3DRotate(base, 28.0 * deg, 1, 0, 0)
			frontTarget = CATransform3DRotate(base, -30.0 * deg, 1, 0, 0)
			backShadeOpacity = 1.0
			frontShadeOpacity = 1.0
		} else {
			backTarget = CATransform3DIdentity
			frontTarget = CATransform3DIdentity
			backShadeOpacity = 0.2
			frontShadeOpacity = 0.0
		}

		CATransaction.begin()
		CATransaction.setDisableActions(!animated)
		if animated {
			CATransaction.setAnimationDuration(0.20)
			CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
		}
		backLayer.transform = backTarget
		frontContainerLayer.transform = frontTarget
		backShadingLayer.opacity = backShadeOpacity
		frontShadingLayer.opacity = frontShadeOpacity
		CATransaction.commit()
	}

	override func draw(_ dirtyRect: NSRect) {
		guard hasCustomIcon,
		      let ctx = NSGraphicsContext.current?.cgContext,
		      let custom = customIconName?.trimmingCharacters(in: .whitespacesAndNewlines) else {
			return
		}
		let resolvedTint = tintColor ?? colors.tabIcon
		SidebarRowGlyphDrawing.drawIcon(customIconName: custom, favicon: nil, tint: resolvedTint, in: bounds, ctx: ctx)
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

	private let pillView = FolderRowPillView(frame: .zero)
	private let folderIconView = ArcFolderIconNSView(frame: .zero)
	private let titleLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	let middleClickTarget = SidebarMiddleClickTargetView(itemID: UUID(), supportsMiddleClick: false, isDraggable: true, isLiveSidebarItem: true, onMiddleClick: {})
	private let topInsertionLine = SidebarInsertionLineView(frame: .zero)
	private let bottomInsertionLine = SidebarInsertionLineView(frame: .zero)

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		if #available(macOS 14.0, *) { clipsToBounds = false }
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

		applyVisualState(snapFolderIcon: !sameNode || context.isFrozenSnapshot || context.isSpaceSlideActive)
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

	private func applyVisualState(snapFolderIcon: Bool = false) {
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
			fill = colors.isDark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.09)
		} else {
			fill = effectiveHover ? colors.hover : .clear
		}
		pillView.layer?.backgroundColor = BrowserAppearance.resolveSRGB(fill).cgColor
		pillView.layer?.borderWidth = isDropInto ? 1.5 : 0
		if isDropInto {
			let ringColor = ctx.insertionStrokeColor.withAlphaComponent(colors.isDark ? 0.90 : 0.85)
			pillView.layer?.borderColor = BrowserAppearance.resolveSRGB(ringColor).cgColor
		} else {
			pillView.layer?.borderColor = nil
		}

		let contentAlpha: CGFloat = isDragged ? 0.30 : 1.0
		folderIconView.alphaValue = contentAlpha
		titleLabel.alphaValue = contentAlpha
		alphaValue = ctx.isHiddenForLanding(node.id) ? 0 : 1

		if snapFolderIcon {
			folderIconView.snapOpenState(!node.isCollapsed)
		} else {
			folderIconView.isOpen = !node.isCollapsed
		}
		folderIconView.colors = colors
		folderIconView.theme = ctx.theme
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
		pillView.layer?.borderWidth = 0
		pillView.layer?.borderColor = nil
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
		let iconWidth: CGFloat = 17
		let iconHeight: CGFloat = 17
		// Keep 17x17 folder icon optically centered on the exact same vertical axis as Space Header & Tab favicons (cx = 18pt inside pill).
		let iconX = SidebarAppearance.tabRowLeadingInset - 0.5 + indent
		folderIconView.frame = NSRect(x: iconX, y: (pillH - iconHeight) * 0.5, width: iconWidth, height: iconHeight)

		let trailingMaxX = pillW - 10
		let textX = SidebarAppearance.tabRowLeadingInset + 16 + 11 + indent
		let textW = max(0, trailingMaxX - textX)
		let titleY = ((pillH - 17) * 0.5).rounded(.toNearestOrAwayFromZero)
		titleLabel.frame = NSRect(x: textX, y: titleY, width: textW, height: 17)
		inlineRenameField.frame = NSRect(x: textX, y: titleY, width: textW, height: 17)

		let lineH = SidebarInsertionLineView.preferredHeight
		let topLineY: CGFloat = isFirstRowInEnclosingOutlineView ? 0 : -lineH * 0.5
		let bottomLineY: CGFloat = isLastRowInEnclosingOutlineView ? (bounds.height - 4.0) : (bounds.height - lineH * 0.5)
		topInsertionLine.frame = NSRect(x: outerPad, y: topLineY, width: pillW, height: lineH)
		bottomInsertionLine.frame = NSRect(x: outerPad, y: bottomLineY, width: pillW, height: lineH)
	}
}

private final class FolderRowPillView: NSView {
	override var isFlipped: Bool { true }
}
