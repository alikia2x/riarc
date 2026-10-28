import AppKit

final class SidebarTabRowView: NSControl {
	var onSelect: (() -> Void)?
	var onClose: (() -> Void)?

	private let titleLabel = NSTextField(labelWithString: "")
	private let iconView = NSImageView()
	private let closeButton = NSButton()
	private var isHovered = false
	private var isActive = false
	private var tracking: NSTrackingArea?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = 8
		layer?.masksToBounds = true

		iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: "Tab")
		iconView.imageScaling = .scaleProportionallyDown
		addSubview(iconView)

		titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
		titleLabel.lineBreakMode = .byTruncatingTail
		addSubview(titleLabel)

		closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
		closeButton.isBordered = false
		closeButton.target = self
		closeButton.action = #selector(closeClicked)
		closeButton.isHidden = true
		addSubview(closeButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func configure(title: String, active: Bool) {
		titleLabel.stringValue = title.isEmpty ? "New Tab" : title
		isActive = active
		updateVisualState()
	}

	override func updateTrackingAreas() {
		if let tracking { removeTrackingArea(tracking) }
		let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
		addTrackingArea(area)
		tracking = area
		super.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		closeButton.isHidden = false
		updateVisualState()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		closeButton.isHidden = !isActive
		updateVisualState()
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if !closeButton.frame.contains(point) {
			onSelect?()
		}
	}

	@objc private func closeClicked() {
		onClose?()
	}

	private func updateVisualState() {
		if isActive {
			// Arc active tab signature style: crisp bright pill with dark text
			layer?.backgroundColor = NSColor(white: 0.95, alpha: 0.95).cgColor
			titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
			titleLabel.textColor = NSColor(white: 0.12, alpha: 1.0)
			iconView.contentTintColor = NSColor(white: 0.22, alpha: 1.0)
			closeButton.contentTintColor = NSColor(white: 0.32, alpha: 1.0)
			closeButton.isHidden = !isHovered
		} else if isHovered {
			layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
			titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
			titleLabel.textColor = .white
			iconView.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
			closeButton.contentTintColor = NSColor(white: 0.70, alpha: 1.0)
			closeButton.isHidden = false
		} else {
			layer?.backgroundColor = NSColor.clear.cgColor
			titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
			titleLabel.textColor = NSColor(white: 0.84, alpha: 1.0)
			iconView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
			closeButton.contentTintColor = NSColor(white: 0.55, alpha: 1.0)
			closeButton.isHidden = true
		}
	}

	override func layout() {
		super.layout()
		iconView.frame = NSRect(x: 10, y: (bounds.height - 16) / 2, width: 16, height: 16)
		closeButton.frame = NSRect(x: bounds.width - 26, y: (bounds.height - 16) / 2, width: 16, height: 16)
		let textWidth = max(0, bounds.width - 32 - (closeButton.isHidden ? 10 : 28))
		titleLabel.frame = NSRect(x: 32, y: (bounds.height - 18) / 2, width: textWidth, height: 18)
	}
}

final class SidebarTabListView: NSView {
	weak var delegate: SidebarActionDelegate?
	private let stack = NSStackView()
	private let scroll = NSScrollView()

	override init(frame: NSRect) {
		super.init(frame: frame)
		stack.orientation = .vertical
		stack.alignment = .width
		stack.spacing = 3
		scroll.hasVerticalScroller = true
		scroll.autohidesScrollers = true
		scroll.drawsBackground = false
		scroll.documentView = stack
		addSubview(scroll)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		scroll.frame = bounds.insetBy(dx: 6, dy: 0)
		let height = max(scroll.contentSize.height, stack.fittingSize.height)
		stack.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: height)
		scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, height - scroll.contentSize.height)))
	}

	func update(titles: [String], active: Int?) {
		stack.arrangedSubviews.forEach {
			stack.removeArrangedSubview($0)
			$0.removeFromSuperview()
		}
		for (index, title) in titles.enumerated() {
			let row = SidebarTabRowView(frame: NSRect(x: 0, y: 0, width: bounds.width - 12, height: 34))
			row.configure(title: title, active: index == active)
			row.onSelect = { [weak self] in
				self?.delegate?.sidebarSelectTab(index)
			}
			row.onClose = { [weak self] in
				self?.delegate?.sidebarCloseTab(index)
			}
			stack.addArrangedSubview(row)
			row.heightAnchor.constraint(equalToConstant: 34).isActive = true
			row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
		}
		needsLayout = true
	}
}
