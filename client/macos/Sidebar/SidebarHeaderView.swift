import AppKit

protocol SidebarActionDelegate: AnyObject {
	func sidebarAction(_ action: String)
	func sidebarSelectTab(_ index: Int)
	func sidebarCloseTab(_ index: Int)
	func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?)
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
		imageView.imageScaling = .scaleProportionallyUpOrDown
		addSubview(imageView)
		updateAppearance(animated: false)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance(animated: false)
	}

	private func updateAppearance(animated: Bool = true) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		imageView.contentTintColor = colors.toolbarIcon
		SidebarAppearance.setBackground(isHovered ? colors.hover : .clear, on: self, animated: animated)
	}

	override func layout() {
		super.layout()
		let iconSize: CGFloat = 16 * 1.2
		imageView.frame = NSRect(x: (bounds.width - iconSize) / 2, y: (bounds.height - iconSize) / 2,
		                         width: iconSize, height: iconSize)
	}

	override func updateTrackingAreas() {
		trackingAreas.forEach { removeTrackingArea($0) }
		addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
		super.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		updateAppearance()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateAppearance()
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
	private var hasLocation = false
	private var hasFavicon = false
	var onClick: (() -> Void)?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = 8
		layer?.masksToBounds = true

		iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		iconView.imageScaling = .scaleProportionallyDown
		addSubview(iconView)

		label.font = .systemFont(ofSize: 12.5, weight: .regular)
		label.lineBreakMode = .byTruncatingTail
		addSubview(label)
		updateAppearance(animated: false)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance(animated: false)
	}

	private func updateAppearance(animated: Bool = true) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		label.textColor = hasLocation ? colors.text : colors.placeholder
		iconView.contentTintColor = hasFavicon ? nil : colors.secondaryText
		SidebarAppearance.setBackground(isHovered ? colors.locationHover : colors.location, on: self, animated: animated)
	}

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
		updateAppearance()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateAppearance()
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if bounds.contains(point) {
			onClick?()
		}
	}

	func update(url: String, favicon: NSImage? = nil) {
		hasLocation = !url.isEmpty
		hasFavicon = hasLocation && favicon != nil
		if url.isEmpty {
			label.stringValue = "Search or Enter URL..."
			iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
		} else {
			let display = URL(string: url)?.host ?? url
			label.stringValue = display
			iconView.image = favicon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: "Page")
		}
		updateAppearance(animated: false)
	}
}

final class SidebarHeaderView: NSView {
	weak var delegate: SidebarActionDelegate?
	let trafficLightHost = TrafficLightHostView()

	private let toggleSidebarButton = SidebarHeaderButton(symbolName: "sidebar.left", actionName: "sidebar")
	private let backButton = SidebarHeaderButton(symbolName: "arrow.left", actionName: "back")
	private let forwardButton = SidebarHeaderButton(symbolName: "arrow.right", actionName: "forward")
	private let reloadButton = SidebarHeaderButton(symbolName: "arrow.clockwise", actionName: "reload")
	private let locationCapsule = SidebarLocationCapsule()

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		addSubview(trafficLightHost)

		let buttons = [toggleSidebarButton, backButton, forwardButton, reloadButton]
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

		let buttonSize: CGFloat = 24
		let topRowY = bounds.height - 34
		trafficLightHost.frame = NSRect(x: 14, y: topRowY, width: 60, height: buttonSize)

		toggleSidebarButton.frame = NSRect(x: 80, y: topRowY, width: buttonSize, height: buttonSize)

		let rightControls = [reloadButton, forwardButton, backButton]
		for (index, button) in rightControls.enumerated() {
			let x = bounds.width - 12 - CGFloat(index + 1) * 28
			button.frame = NSRect(x: x, y: topRowY, width: buttonSize, height: buttonSize)
		}

		// Bottom row: location bar capsule
		locationCapsule.frame = NSRect(x: 10, y: bounds.height - 74, width: max(0, bounds.width - 20), height: 32)
	}

	func update(url: String, favicon: NSImage? = nil) {
		locationCapsule.update(url: url, favicon: favicon)
	}
}

final class TrafficLightHostView: NSView {
	private var buttons: [NSButton] = []
	private var frameObservers: [NSObjectProtocol] = []
	private var positioning = false

	func install(_ buttons: [NSButton]) {
		frameObservers.forEach { NotificationCenter.default.removeObserver($0) }
		frameObservers.removeAll()
		self.buttons = buttons
		for button in buttons {
			addSubview(button)
			button.autoresizingMask = []
			button.postsFrameChangedNotifications = true
			// AppKit can reposition standard buttons during titlebar and window layout.
			frameObservers.append(NotificationCenter.default.addObserver(
				forName: NSView.frameDidChangeNotification, object: button, queue: nil
			) { [weak self] _ in self?.positionButtons() })
		}
		positionButtons()
	}

	override func layout() {
		super.layout()
		positionButtons()
	}

	private func positionButtons() {
		guard !positioning else { return }
		positioning = true
		defer { positioning = false }
		for (index, button) in buttons.enumerated() {
			button.setFrameOrigin(NSPoint(x: CGFloat(index) * 20, y: ((bounds.height - button.frame.height) / 2).rounded()))
		}
	}

	deinit { frameObservers.forEach { NotificationCenter.default.removeObserver($0) } }
}
