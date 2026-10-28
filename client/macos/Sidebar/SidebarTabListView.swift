import AppKit

struct SidebarTabItem {
	let id: ri_handle
	var title: String
	var favicon: NSImage?
}

private final class SidebarTabDocumentView: NSView {
	override var isFlipped: Bool { true }
}

private final class SidebarTabCloseButton: NSButton {
	private var isHovered = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		title = ""
		image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
		imagePosition = .imageOnly
		isBordered = false
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.backgroundColor = NSColor.clear.cgColor
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateBackground(animated: false)
	}

	func configure(visible: Bool) {
		let hidden = !visible
		guard isHidden != hidden else { return }
		if !visible { isHovered = false }
		isHidden = hidden
		updateBackground(animated: false)
	}

	override func updateTrackingAreas() {
		trackingAreas.forEach { removeTrackingArea($0) }
		addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
		super.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		updateBackground()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateBackground()
	}

	private func updateBackground(animated: Bool = true) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		contentTintColor = colors.closeIcon
		SidebarAppearance.setBackground(isHovered ? colors.closeHover : .clear,
		                                on: self, animated: animated)
	}
}

final class SidebarTabRowView: NSControl {
	var onSelect: (() -> Void)?
	var onClose: (() -> Void)?
	var onDrag: ((NSEvent) -> Void)?
	private var mouseDownPoint: NSPoint?
	private var dragged = false
	private var hasFavicon = false

	private let titleLabel = NSTextField(labelWithString: "")
	private let iconView = NSImageView()
	private let closeButton = SidebarTabCloseButton()
	private var isHovered = false
	private var isActive = false
	private var tracking: NSTrackingArea?

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = SidebarAppearance.rowRadius
		layer?.masksToBounds = true

		iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: "Tab")
		iconView.imageScaling = .scaleProportionallyDown
		addSubview(iconView)

		titleLabel.font = .systemFont(ofSize: 14, weight: .regular)
		titleLabel.lineBreakMode = .byTruncatingTail
		addSubview(titleLabel)

		closeButton.target = self
		closeButton.action = #selector(closeClicked)
		closeButton.isHidden = true
		addSubview(closeButton)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func configure(title: String, active: Bool, favicon: NSImage?) {
		titleLabel.stringValue = title.isEmpty ? "New Tab" : title
		hasFavicon = favicon != nil
		iconView.image = favicon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: "Tab")
		let activeChanged = isActive != active
		isActive = active
		updateVisualState(animated: activeChanged)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateVisualState(animated: false)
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
		updateVisualState()
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		updateVisualState()
	}

	override func mouseDown(with event: NSEvent) {
		mouseDownPoint = event.locationInWindow
		dragged = false
	}

	override func mouseDragged(with event: NSEvent) {
		guard isEnabled, !dragged, let start = mouseDownPoint else { return }
		let point = event.locationInWindow
		guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
		dragged = true
		onDrag?(event)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		isEnabled ? super.hitTest(point) : nil
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		if isEnabled && !dragged && bounds.contains(point) && (closeButton.isHidden || !closeButton.frame.contains(point)) {
			onSelect?()
		}
	}

	@objc private func closeClicked() {
		onClose?()
	}

	private func updateVisualState(animated: Bool = true) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		if isActive {
			SidebarAppearance.setBackground(isHovered ? colors.selectedHover : colors.selected,
			                                on: self, animated: animated)
		} else if isHovered {
			SidebarAppearance.setBackground(colors.hover, on: self, animated: animated)
		} else {
			SidebarAppearance.setBackground(.clear, on: self, animated: animated)
		}
		titleLabel.textColor = colors.text
		iconView.contentTintColor = hasFavicon ? nil : colors.tabIcon
		closeButton.contentTintColor = colors.closeIcon
		closeButton.configure(visible: isHovered)
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	override func layout() {
		super.layout()
		iconView.frame = NSRect(x: 11, y: (bounds.height - 14) / 2, width: 14, height: 14)
		closeButton.frame = NSRect(x: bounds.width - 30, y: (bounds.height - 24) / 2, width: 24, height: 24)
		let textRight = closeButton.isHidden ? bounds.width - 12 : closeButton.frame.minX - 6
		let textWidth = max(0, textRight - SidebarAppearance.titleLeading)
		let textHeight = titleLabel.fittingSize.height
		titleLabel.frame = NSRect(x: SidebarAppearance.titleLeading, y: (bounds.height - textHeight) / 2,
		                         width: textWidth, height: textHeight)
	}
}

private final class SidebarNewTabRowView: NSControl {
	var onSelect: (() -> Void)?
	private let iconView = NSImageView()
	private let titleLabel = NSTextField(labelWithString: "New Tab")
	private var isHovered = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = SidebarAppearance.rowRadius
		layer?.backgroundColor = NSColor.clear.cgColor
		iconView.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab")
		iconView.imageScaling = .scaleProportionallyDown
		addSubview(iconView)
		titleLabel.font = .systemFont(ofSize: 14, weight: .regular)
		addSubview(titleLabel)
		updateAppearance(animated: false)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance(animated: false)
	}

	private func updateAppearance(animated: Bool = true) {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		iconView.contentTintColor = colors.mutedText
		titleLabel.textColor = colors.mutedText
		SidebarAppearance.setBackground(isHovered ? colors.hover : .clear, on: self, animated: animated)
	}

	override func layout() {
		super.layout()
		iconView.frame = NSRect(x: 11, y: (bounds.height - 14) / 2, width: 14, height: 14)
		let textHeight = titleLabel.fittingSize.height
		titleLabel.frame = NSRect(x: SidebarAppearance.titleLeading, y: (bounds.height - textHeight) / 2,
		                         width: max(0, bounds.width - SidebarAppearance.titleLeading - 12), height: textHeight)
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
		if bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect?() }
	}
}

final class SidebarTabListView: NSView, NSDraggingSource {
	weak var delegate: SidebarActionDelegate?
	private static let dragType = NSPasteboard.PasteboardType("org.riarc.sidebar-tab")
	private let scroll = NSScrollView()
	private let document = SidebarTabDocumentView()
	private let newTabRow = SidebarNewTabRowView()
	private let insertionLine = NSView()
	private let insertionDot = NSView()
	private var items: [SidebarTabItem] = []
	private var rows: [ri_handle: SidebarTabRowView] = [:]
	private var draggedHandle: ri_handle?
	private var dropBefore: ri_handle?

	override init(frame: NSRect) {
		super.init(frame: frame)
		scroll.hasVerticalScroller = true
		scroll.autohidesScrollers = true
		scroll.drawsBackground = false
		scroll.documentView = document
		addSubview(scroll)
		document.addSubview(newTabRow)
		newTabRow.onSelect = { [weak self] in self?.delegate?.sidebarAction("new") }
		for indicator in [insertionLine, insertionDot] {
			indicator.wantsLayer = true
			indicator.isHidden = true
			document.addSubview(indicator)
		}
		insertionLine.layer?.cornerRadius = 0.75
		insertionDot.layer?.cornerRadius = 3
		registerForDraggedTypes([Self.dragType])
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		for indicator in [insertionLine, insertionDot] {
			indicator.layer?.backgroundColor = colors.insertionIndicator.cgColor
		}
	}

	override func layout() {
		super.layout()
		scroll.frame = bounds.insetBy(dx: 6, dy: 0)
		let stride = SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing
		let contentHeight = CGFloat(items.count + 1) * stride - SidebarAppearance.rowSpacing
		document.frame.size = NSSize(width: scroll.contentSize.width, height: max(scroll.contentSize.height, contentHeight))
		newTabRow.frame = NSRect(x: 0, y: 0, width: document.bounds.width, height: SidebarAppearance.rowHeight)
		for (index, item) in items.enumerated() {
			rows[item.id]?.frame = NSRect(x: 0, y: CGFloat(index + 1) * stride,
			                              width: document.bounds.width, height: SidebarAppearance.rowHeight)
		}
	}

	func update(items: [SidebarTabItem], activeHandle: ri_handle?, animated: Bool = true) {
		let animate = animated && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		let oldOrder = self.items.map(\.id)
		let positions = rows.mapValues { $0.layer?.presentation()?.position ?? $0.layer?.position ?? .zero }
		let live = Set(items.map(\.id))
		for id in Array(rows.keys) where !live.contains(id) {
			guard let row = rows.removeValue(forKey: id) else { continue }
			retire(row, animated: animate)
		}
		self.items = items
		for item in items {
			let row: SidebarTabRowView
			if let existing = rows[item.id] {
				row = existing
			} else {
				row = SidebarTabRowView()
				rows[item.id] = row
				document.addSubview(row, positioned: .below, relativeTo: insertionLine)
			}
			row.configure(title: item.title, active: item.id == activeHandle, favicon: item.favicon)
			row.onSelect = { [weak self] in
				guard let self, let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
				self.delegate?.sidebarSelectTab(index)
			}
			row.onClose = { [weak self] in
				guard let self, let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
				self.delegate?.sidebarCloseTab(index)
			}
			row.onDrag = { [weak self] event in self?.startDrag(item.id, event: event) }
		}
		needsLayout = true
		layoutSubtreeIfNeeded()
		if animate && oldOrder != items.map(\.id) {
			for item in items {
				guard let row = rows[item.id], let layer = row.layer, let from = positions[item.id] else { continue }
				let target = layer.position
				guard from != target else { continue }
				let pop = CASpringAnimation(keyPath: "position")
				pop.fromValue = NSValue(point: from)
				pop.toValue = NSValue(point: target)
				pop.mass = 1
				pop.stiffness = 850
				pop.damping = 44
				pop.duration = 0.30
				layer.add(pop, forKey: "listReflow")
			}
		}
	}

	private func retire(_ row: SidebarTabRowView, animated: Bool) {
		row.isEnabled = false
		row.onSelect = nil
		row.onClose = nil
		row.onDrag = nil
		guard animated, let layer = row.layer else { row.removeFromSuperview(); return }
		let fade = CABasicAnimation(keyPath: "opacity")
		fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
		fade.toValue = 0
		let shrink = CABasicAnimation(keyPath: "transform.scale")
		shrink.fromValue = 1
		shrink.toValue = 0.96
		let group = CAAnimationGroup()
		group.animations = [fade, shrink]
		group.duration = 0.14
		group.timingFunction = CAMediaTimingFunction(name: .easeOut)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.opacity = 0
		CATransaction.commit()
		layer.add(group, forKey: "tabClose")
		DispatchQueue.main.asyncAfter(deadline: .now() + group.duration) { [weak row] in row?.removeFromSuperview() }
	}

	private func startDrag(_ handle: ri_handle, event: NSEvent) {
		guard let row = rows[handle], let bitmap = row.bitmapImageRepForCachingDisplay(in: row.bounds) else { return }
		row.cacheDisplay(in: row.bounds, to: bitmap)
		let image = NSImage(size: row.bounds.size)
		image.addRepresentation(bitmap)
		let pasteboard = NSPasteboardItem()
		pasteboard.setString(String(handle), forType: Self.dragType)
		let item = NSDraggingItem(pasteboardWriter: pasteboard)
		item.setDraggingFrame(row.convert(row.bounds, to: self), contents: image)
		draggedHandle = handle
		row.alphaValue = 0.35
		let session = beginDraggingSession(with: [item], event: event, source: self)
		session.animatesToStartingPositionsOnCancelOrFail = true
	}

	func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
		context == .withinApplication ? .move : []
	}

	func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
		if let draggedHandle { rows[draggedHandle]?.alphaValue = 1 }
		draggedHandle = nil
		hideInsertion()
	}

	private func draggedTab(_ sender: NSDraggingInfo) -> ri_handle? {
		guard let source = sender.draggingSource as? SidebarTabListView, source === self,
		      let value = sender.draggingPasteboard.string(forType: Self.dragType), let handle = ri_handle(value),
		      rows[handle] != nil else { return nil }
		return handle
	}

	override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

	override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
		guard let handle = draggedTab(sender) else { hideInsertion(); return [] }
		let point = document.convert(sender.draggingLocation, from: nil)
		let others = items.filter { $0.id != handle }
		dropBefore = others.first { item in point.y < (rows[item.id]?.frame.midY ?? 0) }?.id
		let y = dropBefore.flatMap { rows[$0]?.frame.minY }.map { $0 - SidebarAppearance.rowSpacing / 2 }
			?? (others.last.flatMap { rows[$0.id]?.frame.maxY }.map { $0 + SidebarAppearance.rowSpacing / 2 }
				?? (SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing / 2))
		insertionLine.frame = NSRect(x: 8, y: y - 0.75, width: max(0, document.bounds.width - 16), height: 1.5)
		insertionDot.frame = NSRect(x: 5, y: y - 3, width: 6, height: 6)
		insertionLine.isHidden = false
		insertionDot.isHidden = false
		if let event = NSApp.currentEvent { _ = scroll.contentView.autoscroll(with: event) }
		return .move
	}

	override func draggingExited(_ sender: NSDraggingInfo?) { hideInsertion() }

	override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggedTab(sender) != nil }

	override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
		guard let handle = draggedTab(sender) else { return false }
		delegate?.sidebarMoveTab(handle, before: dropBefore)
		hideInsertion()
		return true
	}

	private func hideInsertion() {
		insertionLine.isHidden = true
		insertionDot.isHidden = true
		dropBefore = nil
	}
}
