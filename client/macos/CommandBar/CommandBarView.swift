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
	let model: CommandBarViewModel
	private let content: NSHostingView<CommandBarContent>
	private let panel = NSView()
	private let glass = NSVisualEffectView()
	private var keyMonitor: Any?
	private(set) var panelFrame = NSRect.zero
	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: CommandBarContent(model: model))
		super.init(frame: frame)
		isHidden = true
		panel.wantsLayer = true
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
		addSubview(content)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.text, newTab: self.model.newTab)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFocus = { [weak self] in
			DispatchQueue.main.async { [weak self] in
				guard let self, self.model.isPresented,
				      let editor = self.window?.firstResponder as? NSTextView else { return }
				let selectionFill = self.model.colors.commandSelectionColor(for: self.model.activeTheme)
				let selectionText = self.model.colors.commandSelectionTextColor(for: self.model.activeTheme)
				editor.selectedTextAttributes = [
					.backgroundColor: selectionFill,
					.foregroundColor: selectionText
				]
				if !self.model.text.isEmpty {
					editor.selectAll(nil)
				}
			}
		}
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		// The native field editor consumes vertical arrows before SwiftUI's
		// movement commands. Route only unmodified arrows while this input owns
		// focus, leaving marked-text navigation to the input method.
		keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self, !isHidden, event.window === window,
				let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
				!editor.hasMarkedText(),
				event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
				event.keyCode == 125 || event.keyCode == 126 else { return event }
			model.moveSelection(by: event.keyCode == 125 ? 1 : -1)
			return nil
		}
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet { if isHidden { model.isPresented = false } }
	}

	deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateSuggestions(
		_ values: [CommandBarSuggestion],
		selectedIndex: Int = 0,
		preserveExplicitSelection: Bool = true
	) {
		model.update(values, selected: selectedIndex, preserveExplicitSelection: preserveExplicitSelection)
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	func markSuggestionsPending() { model.markPending() }

	func setFavicon(_ image: NSImage?, for key: String) { model.setFavicon(image, for: key) }

	private func textChanged(_ value: String) {
		let text = value as NSString
		let editor = window?.firstResponder as? NSTextView
		let cursor = min(editor?.selectedRange().location ?? text.length, text.length)
		delegate?.commandBarChanged(value, cursorUTF8: text.substring(to: cursor).utf8.count)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		model.colors = colors
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.commandShadowOpacity
		panel.layer?.shadowRadius = 24
		panel.layer?.shadowOffset = CGSize(width: 0, height: -10)
	}

	override func layout() {
		super.layout()
		let width = min(Self.compactWidth, max(0, bounds.width - 64))
		let top = bounds.height * Self.topInsetRatio
		let listHeight = min(CGFloat(model.snapshot.suggestions.count) * 50, max(0, bounds.height - top - 94))
		let height = 64 + (model.snapshot.suggestions.isEmpty ? 0 : listHeight + 15)
		panelFrame = NSRect(x: bounds.midX - width / 2, y: bounds.maxY - top - height, width: width, height: height)
		if model.listHeight != listHeight { model.listHeight = listHeight }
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

	func show(newTab: Bool, value: String, favicon: NSImage? = nil, theme: SpaceTheme = .default) {
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
	}

	func dismiss() {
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
