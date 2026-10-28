import AppKit

protocol SidebarActionDelegate: AnyObject {
	func sidebarAction(_ action: String)
	func sidebarSelectTab(_ index: Int)
	func sidebarCloseTab(_ index: Int)
}

final class SidebarHeaderButton: NSControl {
	private let imageView = NSImageView()
	private var isHovered = false
	var actionName: String = ""
	var onAction: (() -> Void)?

	init(symbolName: String, actionName: String) {
		self.actionName = actionName
		super.init(frame: .zero)
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.masksToBounds = true

		imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: actionName)
		imageView.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
		imageView.imageScaling = .scaleProportionallyDown
		addSubview(imageView)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		imageView.frame = bounds.insetBy(dx: 4, dy: 4)
	}

	override func updateTrackingAreas() {
		trackingAreas.forEach { removeTrackingArea($0) }
		addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
		super.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.12).cgColor
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		layer?.backgroundColor = NSColor.clear.cgColor
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if bounds.contains(point) {
			onAction?()
		}
	}
}

final class SidebarLocationCapsule: NSControl {
	private let iconView = NSImageView()
	private let label = NSTextField(labelWithString: "Search or Enter URL...")
	private var isHovered = false
	var onClick: (() -> Void)?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = 8
		layer?.masksToBounds = true
		layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
		layer?.borderWidth = 0.5
		layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

		iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		iconView.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
		iconView.imageScaling = .scaleProportionallyDown
		addSubview(iconView)

		label.font = .systemFont(ofSize: 12.5, weight: .regular)
		label.textColor = NSColor(white: 0.82, alpha: 1.0)
		label.lineBreakMode = .byTruncatingTail
		addSubview(label)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()
		iconView.frame = NSRect(x: 10, y: (bounds.height - 14) / 2, width: 14, height: 14)
		let textX: CGFloat = 30
		label.frame = NSRect(x: textX, y: (bounds.height - 16) / 2, width: max(0, bounds.width - textX - 10), height: 16)
	}

	override func updateTrackingAreas() {
		trackingAreas.forEach { removeTrackingArea($0) }
		addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
		super.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.14).cgColor
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if bounds.contains(point) {
			onClick?()
		}
	}

	func update(url: String) {
		if url.isEmpty {
			label.stringValue = "Search or Enter URL..."
			label.textColor = NSColor(white: 0.65, alpha: 1.0)
			iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		} else {
			let display = URL(string: url)?.host ?? url
			label.stringValue = display
			label.textColor = NSColor(white: 0.92, alpha: 1.0)
			iconView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Secure")
		}
	}
}

final class SidebarHeaderView: NSView {
	weak var delegate: SidebarActionDelegate?

	private let toggleSidebarButton = SidebarHeaderButton(symbolName: "sidebar.left", actionName: "sidebar")
	private let backButton = SidebarHeaderButton(symbolName: "chevron.left", actionName: "back")
	private let forwardButton = SidebarHeaderButton(symbolName: "chevron.right", actionName: "forward")
	private let reloadButton = SidebarHeaderButton(symbolName: "arrow.clockwise", actionName: "reload")
	private let newTabButton = SidebarHeaderButton(symbolName: "plus", actionName: "new")
	private let locationCapsule = SidebarLocationCapsule()

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true

		let buttons = [toggleSidebarButton, backButton, forwardButton, reloadButton, newTabButton]
		for button in buttons {
			addSubview(button)
			button.onAction = { [weak self, weak button] in
				guard let action = button?.actionName else { return }
				self?.delegate?.sidebarAction(action)
			}
		}

		locationCapsule.onClick = { [weak self] in
			self?.delegate?.sidebarAction("location")
		}
		addSubview(locationCapsule)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func layout() {
		super.layout()

		// Top row buttons:
		// Left space reserved for window traffic lights: ~76pt
		let buttonSize: CGFloat = 24
		let topRowY = bounds.height - 34

		toggleSidebarButton.frame = NSRect(x: 80, y: topRowY, width: buttonSize, height: buttonSize)

		let rightControls = [newTabButton, reloadButton, forwardButton, backButton]
		for (index, button) in rightControls.enumerated() {
			let x = bounds.width - 12 - CGFloat(index + 1) * 28
			button.frame = NSRect(x: x, y: topRowY, width: buttonSize, height: buttonSize)
		}

		// Bottom row: location bar capsule
		locationCapsule.frame = NSRect(x: 10, y: bounds.height - 74, width: max(0, bounds.width - 20), height: 32)
	}

	func update(url: String) {
		locationCapsule.update(url: url)
	}
}
