import AppKit

protocol CommandBarDelegate: AnyObject {
	func commandBarSubmit(_ text: String, newTab: Bool)
	func commandBarDismiss()
}

final class CommandBarView: NSView, NSTextFieldDelegate {
	weak var delegate: CommandBarDelegate?

	private let shadowHost = NSView()
	private let card = NSVisualEffectView()
	private let surfaceTint = NSView()
	private let iconView = NSImageView()
	private let input = NSTextField()
	private var isNewTab = true
	private var hasFavicon = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		isHidden = true

		shadowHost.wantsLayer = true
		shadowHost.layer?.cornerRadius = 14
		shadowHost.layer?.shadowColor = NSColor.black.cgColor
		shadowHost.layer?.shadowOffset = CGSize(width: 0, height: -6)
		shadowHost.layer?.shadowRadius = 18
		addSubview(shadowHost)

		card.material = .hudWindow
		card.blendingMode = .withinWindow
		card.state = .active
		card.wantsLayer = true
		card.layer?.cornerRadius = 14
		card.layer?.masksToBounds = true
		card.layer?.borderWidth = 1.0
		shadowHost.addSubview(card)
		surfaceTint.wantsLayer = true
		card.addSubview(surfaceTint)

		iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		iconView.imageScaling = .scaleProportionallyDown
		card.addSubview(iconView)

		input.focusRingType = .none
		input.isBordered = false
		input.drawsBackground = false
		input.font = .systemFont(ofSize: 20, weight: .regular)
		input.delegate = self
		card.addSubview(input)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		card.layer?.borderColor = colors.border.cgColor
		surfaceTint.layer?.backgroundColor = colors.commandSurface.cgColor
		shadowHost.layer?.shadowOpacity = colors.commandShadowOpacity
		iconView.contentTintColor = hasFavicon ? nil : colors.secondaryText
		input.textColor = colors.commandText
		input.placeholderAttributedString = NSAttributedString(
			string: "Search or enter URL...",
			attributes: [.foregroundColor: colors.placeholder, .font: NSFont.systemFont(ofSize: 20, weight: .regular)]
		)
		if let editor = input.currentEditor() as? NSTextView {
			editor.textColor = colors.commandText
			editor.insertionPointColor = colors.commandText
		}
	}

	func controlTextDidBeginEditing(_ notification: Notification) {
		updateAppearance()
	}

	override func layout() {
		super.layout()
		let cardWidth = min(640, max(0, bounds.width - 64))
		let cardHeight: CGFloat = 54
		let cardX = (bounds.width - cardWidth) / 2
		let cardY = max(60, bounds.height * 0.65 - cardHeight / 2)
		shadowHost.frame = NSRect(x: cardX, y: cardY, width: cardWidth, height: cardHeight)
		card.frame = shadowHost.bounds
		surfaceTint.frame = card.bounds
		shadowHost.layer?.shadowPath = CGPath(roundedRect: shadowHost.bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)

		iconView.frame = NSRect(x: 18, y: (cardHeight - 20) / 2, width: 20, height: 20)

		let inputX: CGFloat = 48
		let inputWidth = max(0, cardWidth - inputX - 18)
		let inputHeight = input.fittingSize.height
		input.frame = NSRect(x: inputX, y: (cardHeight - inputHeight) / 2, width: inputWidth, height: inputHeight)
	}

	override func mouseDown(with event: NSEvent) {
		let pointInCard = card.convert(event.locationInWindow, from: nil)
		if !card.bounds.contains(pointInCard) {
			dismiss()
		}
	}

	func show(newTab: Bool, value: String, favicon: NSImage? = nil) {
		isNewTab = newTab
		hasFavicon = favicon != nil
		iconView.image = favicon ?? NSImage(
			systemSymbolName: newTab ? "magnifyingglass" : "globe",
			accessibilityDescription: newTab ? "Search" : "URL"
		)
		updateAppearance()
		input.stringValue = value
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()

		window?.makeFirstResponder(input)
		if !value.isEmpty {
			input.currentEditor()?.selectAll(nil)
		}
	}

	func dismiss() {
		isHidden = true
		delegate?.commandBarDismiss()
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
		if selector == #selector(NSResponder.insertNewline(_:)) {
			let text = input.stringValue
			dismiss()
			delegate?.commandBarSubmit(text, newTab: isNewTab)
			return true
		}
		if selector == #selector(NSResponder.cancelOperation(_:)) {
			dismiss()
			return true
		}
		return false
	}
}
