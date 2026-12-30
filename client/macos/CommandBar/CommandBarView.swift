import AppKit
import SwiftUI

protocol CommandBarDelegate: AnyObject {
	func commandBarSubmit(_ text: String, newTab: Bool)
	func commandBarSubmit(_ text: String, newTab: Bool, disposition: CommandBarSubmitDisposition)
	func commandBarChanged(_ text: String, cursorUTF8: Int)
	func commandBarDismiss()
}

extension CommandBarDelegate {
	func commandBarSubmit(_ text: String, newTab: Bool, disposition: CommandBarSubmitDisposition) {
		commandBarSubmit(text, newTab: newTab || disposition == .newTab)
	}
}

final class CommandBarView: NSView {
	weak var delegate: CommandBarDelegate?
	var onPresentationChanged: ((Bool) -> Void)?
	static let topInsetRatio: CGFloat = 1.0 / 3.0
	static let compactWidth: CGFloat = ArcCommandBarStyle.maxWidth
	static let panelRadius: CGFloat = ArcCommandBarStyle.panelRadius
	static let maxVisibleRows = 5
	static let rowOuterHeight: CGFloat = ArcCommandBarStyle.suggestionRowOuterHeight
	let model: CommandBarViewModel
	private let content: NSHostingView<CommandBarContent>
	let glassSurface = ArcPopoverGlassSurfaceView(cornerRadius: CommandBarView.panelRadius)
	var glass: NSVisualEffectView { glassSurface.glassView }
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
		layer?.backgroundColor = NSColor.clear.cgColor
		isHidden = true

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		glassSurface.attachContentView(content)
		addSubview(glassSurface)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.effectiveSubmissionText, newTab: self.model.newTab, disposition: .defaultAction)
		}
		model.onSubmitWithDisposition = { [weak self] disposition in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.effectiveSubmissionText, newTab: self.model.newTab, disposition: disposition)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet {
			if isHidden { model.isPresented = false }
			if oldValue != isHidden {
				onPresentationChanged?(!isHidden)
			}
		}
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

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = ArcPopoverGlassSurfaceView.systemAppearanceIsDark(for: self)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		glassSurface.applySystemAppearance(isDark: isDark)
	}

	static let bottomWindowMargin: CGFloat = 24

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let top = size.height * Self.topInsetRatio
		let maxAvailable = max(0, size.height - top - (ArcCommandBarStyle.commandBarInputHeight + 15 + Self.bottomWindowMargin))
		let fittingRows = Int(floor(maxAvailable / Self.rowOuterHeight))
		let visibleRows = min(model.snapshot.suggestions.count, min(Self.maxVisibleRows, max(0, fittingRows)))
		return CGFloat(visibleRows) * Self.rowOuterHeight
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
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
		let showsList = !model.snapshot.suggestions.isEmpty && listHeight > 0
		let height = (ArcCommandBarStyle.commandBarInputHeight + (showsList ? listHeight + 15 : 0)).rounded()
		let width: CGFloat
		let panelX: CGFloat
		if let targetBounds = targetHorizontalBounds, targetBounds.width > 0 {
			let maxWindowWidth = max(0, bounds.width - 32)
			let minReadableWidth = min(360, maxWindowWidth)
			let panePreferredWidth = max(minReadableWidth, targetBounds.width - 32)
			width = min(Self.compactWidth, min(maxWindowWidth, panePreferredWidth)).rounded()
			let minX: CGFloat = 16
			let maxX = max(minX, bounds.width - width - 16)
			panelX = min(max(minX, (targetBounds.midX - width / 2).rounded()), maxX).rounded()
		} else {
			width = min(Self.compactWidth, max(0, bounds.width - 64)).rounded()
			panelX = (bounds.midX - width / 2).rounded()
		}
		panelFrame = NSRect(x: panelX, y: bounds.maxY - top - height, width: width, height: height)
		let alignedGlassFrame = NSRect(
			x: panelFrame.origin.x.rounded(),
			y: panelFrame.origin.y.rounded(),
			width: panelFrame.width.rounded(),
			height: panelFrame.height.rounded()
		)
		if glassSurface.frame != alignedGlassFrame {
			glassSurface.frame = alignedGlassFrame
		}
		glassSurface.layoutSubtreeIfNeeded()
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
		focusInput(initialValue: value)
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		let inputTextColor = ArcCommandBarStyle.primaryText(isDark: model.colors.isDark)
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			if CommandBarInputField.focus(
				field,
				textColor: inputTextColor,
				selectionFillColor: model.inputSelectionFillColor,
				selectionTextColor: model.inputSelectionTextColor,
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
			let resolvedTextColor = ArcCommandBarStyle.primaryText(isDark: self.model.colors.isDark)
			_ = CommandBarInputField.focus(
				field,
				textColor: resolvedTextColor,
				selectionFillColor: self.model.inputSelectionFillColor,
				selectionTextColor: self.model.inputSelectionTextColor,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		guard !isHidden else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		targetHorizontalBounds = nil
		isHidden = true
		CATransaction.commit()
		delegate?.commandBarDismiss()
	}
}
