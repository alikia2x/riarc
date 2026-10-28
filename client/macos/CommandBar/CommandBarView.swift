import AppKit

protocol CommandBarDelegate: AnyObject {
	func commandBarSubmit(_ text: String, newTab: Bool)
	func commandBarDismiss()
}

final class CommandBarView: NSView, NSTextFieldDelegate {
	weak var delegate: CommandBarDelegate?

	private let backdrop = NSView()
	private let card = NSVisualEffectView()
	private let iconView = NSImageView()
	private let input = NSTextField()
	private let badge = NSTextField(labelWithString: "New Tab")
	private var isNewTab = true

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		isHidden = true

		backdrop.wantsLayer = true
		backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
		addSubview(backdrop)

		card.material = .hudWindow
		card.blendingMode = .withinWindow
		card.state = .active
		card.wantsLayer = true
		card.layer?.cornerRadius = 14
		card.layer?.masksToBounds = false
		card.layer?.borderWidth = 1.0
		card.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
		card.layer?.shadowColor = NSColor.black.cgColor
		card.layer?.shadowOpacity = 0.35
		card.layer?.shadowOffset = CGSize(width: 0, height: -6)
		card.layer?.shadowRadius = 18
		addSubview(card)

		iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		iconView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
		iconView.imageScaling = .scaleProportionallyDown
		card.addSubview(iconView)

		input.focusRingType = .none
		input.isBordered = false
		input.drawsBackground = false
		input.font = .systemFont(ofSize: 16, weight: .regular)
		input.textColor = .white
		input.placeholderAttributedString = NSAttributedString(
			string: "Search or enter URL...",
			attributes: [.foregroundColor: NSColor(white: 0.55, alpha: 1.0), .font: NSFont.systemFont(ofSize: 16, weight: .regular)]
		)
		input.delegate = self
		card.addSubview(input)

		badge.font = .systemFont(ofSize: 11, weight: .medium)
		badge.textColor = NSColor(white: 0.72, alpha: 1.0)
		badge.alignment = .center
		badge.wantsLayer = true
		badge.layer?.cornerRadius = 5
		badge.layer?.masksToBounds = true
		badge.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
		card.addSubview(badge)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		backdrop.frame = bounds

		let cardWidth = min(640, max(360, bounds.width - 64))
		let cardHeight: CGFloat = 54
		let cardX = (bounds.width - cardWidth) / 2
		let cardY = max(60, bounds.height - 180 - cardHeight)
		card.frame = NSRect(x: cardX, y: cardY, width: cardWidth, height: cardHeight)

		iconView.frame = NSRect(x: 18, y: (cardHeight - 20) / 2, width: 20, height: 20)

		let badgeWidth: CGFloat = 68
		let badgeHeight: CGFloat = 22
		badge.frame = NSRect(x: cardWidth - badgeWidth - 14, y: (cardHeight - badgeHeight) / 2, width: badgeWidth, height: badgeHeight)

		let inputX: CGFloat = 48
		let inputWidth = max(0, cardWidth - inputX - badgeWidth - 24)
		input.frame = NSRect(x: inputX, y: (cardHeight - 24) / 2, width: inputWidth, height: 24)
	}

	override func mouseDown(with event: NSEvent) {
		let pointInCard = card.convert(event.locationInWindow, from: nil)
		if !card.bounds.contains(pointInCard) {
			dismiss()
		}
	}

	func show(newTab: Bool, value: String) {
		isNewTab = newTab
		badge.stringValue = newTab ? "New Tab" : "Edit URL"
		iconView.image = NSImage(
			systemSymbolName: newTab ? "magnifyingglass" : "globe",
			accessibilityDescription: newTab ? "Search" : "URL"
		)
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
