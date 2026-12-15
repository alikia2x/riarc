import AppKit
import SwiftUI

protocol CommandBarDelegate: AnyObject {
	func commandBarSubmit(_ text: String, newTab: Bool)
	func commandBarChanged(_ text: String, cursorUTF8: Int)
	func commandBarDismiss()
}

final class CommandBarView: NSView {
	weak var delegate: CommandBarDelegate?
	static let topInsetRatio: CGFloat = 1.0 / 3.0
	static let compactWidth: CGFloat = 640
	static let panelRadius: CGFloat = 12
	static let maxVisibleRows = 5
	static let rowOuterHeight: CGFloat = 50
	let model: CommandBarViewModel
	private let content: NSHostingView<CommandBarContent>
	private let panel = NSView()
	let glass = NSVisualEffectView()
	private weak var inputField: NSTextField?
	private var isPreparingShow = false
	private(set) var targetHorizontalBounds: NSRect?
	private(set) var panelFrame = NSRect.zero
	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: CommandBarContent(model: model))
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		isHidden = true
		panel.wantsLayer = true
		if #available(macOS 14.0, *) {
			panel.clipsToBounds = false
		}
		panel.layer?.masksToBounds = false
		glass.material = .popover
		glass.blendingMode = .withinWindow
		glass.state = .active
		glass.maskImage = Self.panelMask
		glass.autoresizingMask = [.width, .height]
		panel.addSubview(glass)
		addSubview(panel)
		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		content.wantsLayer = true
		addSubview(content)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.effectiveSubmissionText, newTab: self.model.newTab)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet { if isHidden { model.isPresented = false } }
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateSuggestions(
		_ values: [CommandBarSuggestion],
		selectedIndex: Int = 0,
		preserveExplicitSelection: Bool = true
	) {
		model.update(values, selected: selectedIndex, preserveExplicitSelection: preserveExplicitSelection)
		syncListHeight()
		if !isPreparingShow {
			needsLayout = true
			layoutSubtreeIfNeeded()
		}
	}

	func markSuggestionsPending() { model.markPending() }

	func setFavicon(_ image: NSImage?, for key: String) { model.setFavicon(image, for: key) }

	private func textChanged(_ value: String) {
		let text = value as NSString
		let editor = window?.firstResponder as? NSTextView
		let cursor = min(editor?.selectedRange().location ?? text.length, text.length)
		delegate?.commandBarChanged(value, cursorUTF8: text.substring(to: cursor).utf8.count)
	}

	func applyTheme(_ theme: SpaceTheme) {
		if model.activeTheme != theme {
			model.activeTheme = theme
		}
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: model.activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if glass.appearance?.name != targetAppearance?.name {
			glass.appearance = targetAppearance
		}
		if content.appearance?.name != targetAppearance?.name {
			content.appearance = targetAppearance
		}
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.commandShadowOpacity
		panel.layer?.shadowRadius = 24
		panel.layer?.shadowOffset = CGSize(width: 0, height: -10)
	}

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let top = size.height * Self.topInsetRatio
		let visibleRows = min(model.snapshot.suggestions.count, Self.maxVisibleRows)
		return min(CGFloat(visibleRows) * Self.rowOuterHeight, max(0, size.height - top - 94))
	}

	private func syncListHeight() {
		let listHeight = computedListHeight(for: bounds.size)
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		syncListHeight()
	}

	func setTargetHorizontalBounds(_ rect: NSRect?) {
		guard targetHorizontalBounds != rect else { return }
		targetHorizontalBounds = rect
		if !isPreparingShow && !isHidden {
			needsLayout = true
			layoutSubtreeIfNeeded()
		}
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		let top = bounds.height * Self.topInsetRatio
		let listHeight = computedListHeight(for: bounds.size)
		let height = 64 + (model.snapshot.suggestions.isEmpty ? 0 : listHeight + 15)
		let width: CGFloat
		let panelX: CGFloat
		if let targetBounds = targetHorizontalBounds, targetBounds.width > 0 {
			let maxWindowWidth = max(0, bounds.width - 32)
			let minReadableWidth = min(360, maxWindowWidth)
			let panePreferredWidth = max(minReadableWidth, targetBounds.width - 32)
			width = min(Self.compactWidth, min(maxWindowWidth, panePreferredWidth))
			let minX: CGFloat = 16
			let maxX = max(minX, bounds.width - width - 16)
			panelX = min(max(minX, (targetBounds.midX - width / 2).rounded()), maxX)
		} else {
			width = min(Self.compactWidth, max(0, bounds.width - 64))
			panelX = bounds.midX - width / 2
		}
		panelFrame = NSRect(x: panelX, y: bounds.maxY - top - height, width: width, height: height)
		panel.frame = panelFrame
		glass.frame = panel.bounds
		panel.layer?.shadowPath = CGPath(roundedRect: panel.bounds,
		                                 cornerWidth: Self.panelRadius,
		                                 cornerHeight: Self.panelRadius,
		                                 transform: nil)
		// The host includes transparent margins so the AppKit shadow is not
		// clipped to the glass panel's layout bounds.
		content.frame = panelFrame.insetBy(dx: -48, dy: -48)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		if !panelFrame.contains(convert(point, from: superview)) { return self }
		return super.hitTest(point)
	}

	override func mouseDown(with event: NSEvent) {
		if !panelFrame.contains(convert(event.locationInWindow, from: nil)) { dismiss() }
	}

	func show(
		newTab: Bool,
		value: String,
		favicon: NSImage? = nil,
		theme: SpaceTheme = .default,
		targetHorizontalBounds: NSRect? = nil
	) {
		let wasHidden = isHidden
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		isPreparingShow = true
		self.targetHorizontalBounds = targetHorizontalBounds
		isHidden = false
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		updateAppearance()
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
		isPreparingShow = false
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
		CATransaction.commit()
		if wasHidden {
			animateEntrance()
		}
		focusInput(initialValue: value)
	}

	private func animateEntrance() {
		guard let panelLayer = panel.layer, let contentLayer = content.layer else { return }
		guard ArcMotion.shouldAnimate(window: window) else {
			resetPresentationLayers()
			return
		}
		let panelTopCenter = CGPoint(
			x: panel.bounds.midX,
			y: panelLayer.isGeometryFlipped ? 0 : panel.bounds.maxY
		)
		let contentTopCenter = CGPoint(
			x: content.bounds.midX,
			y: contentLayer.isGeometryFlipped ? 48 : max(0, content.bounds.maxY - 48)
		)
		let panelStart = ArcMotion.anchoredTransform(
			bounds: panel.bounds,
			currentAnchor: panelLayer.anchorPoint,
			anchorPointInLayer: panelTopCenter,
			scale: 0.985,
			visualOffset: CGSize(width: 0, height: -6),
			isGeometryFlipped: panelLayer.isGeometryFlipped
		)
		let contentStart = ArcMotion.anchoredTransform(
			bounds: content.bounds,
			currentAnchor: contentLayer.anchorPoint,
			anchorPointInLayer: contentTopCenter,
			scale: 0.985,
			visualOffset: CGSize(width: 0, height: -6),
			isGeometryFlipped: contentLayer.isGeometryFlipped
		)
		CATransaction.begin()
		for (layer, startTransform) in [(panelLayer, panelStart), (contentLayer, contentStart)] {
			layer.removeAnimation(forKey: "commandBarTransform")
			layer.removeAnimation(forKey: "commandBarOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			layer.add(
				ArcMotion.springAnimation(
					keyPath: "transform",
					spec: ArcMotion.commandBarPopIn,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				),
				forKey: "commandBarTransform"
			)
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.10,
					fromValue: Float(0.0),
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "commandBarOpacity"
			)
		}
		CATransaction.commit()
	}

	private func resetPresentationLayers() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for layer in [panel.layer, content.layer] {
			layer?.removeAnimation(forKey: "commandBarTransform")
			layer?.removeAnimation(forKey: "commandBarOpacity")
			layer?.transform = CATransform3DIdentity
			layer?.opacity = 1.0
		}
		CATransaction.commit()
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			if CommandBarInputField.focus(
				field,
				textColor: model.colors.commandText,
				selectionFillColor: model.selectionFillColor,
				selectionTextColor: model.selectionTextColor,
				selectAll: shouldSelectAll
			) {
				return
			}
		}
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      !self.isHidden,
			      self.model.isPresented,
			      self.model.presentationID == expectedPresentationID,
			      let field = self.inputField else { return }
			let allowSelectAll = shouldSelectAll && field.stringValue == initialValue
			_ = CommandBarInputField.focus(
				field,
				textColor: self.model.colors.commandText,
				selectionFillColor: self.model.selectionFillColor,
				selectionTextColor: self.model.selectionTextColor,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		resetPresentationLayers()
		targetHorizontalBounds = nil
		isHidden = true
		delegate?.commandBarDismiss()
	}

	private static let panelMask: NSImage = {
		let size = NSSize(width: 28, height: 28)
		let image = NSImage(size: size, flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: CommandBarView.panelRadius,
			             yRadius: CommandBarView.panelRadius).fill()
			return true
		}
		image.capInsets = NSEdgeInsets(top: 13, left: 13, bottom: 13, right: 13)
		image.resizingMode = .stretch
		return image
	}()
}
