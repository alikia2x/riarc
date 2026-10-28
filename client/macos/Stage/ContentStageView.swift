import AppKit

final class ContentStageView: NSView {
	private var frameObservers: [ObjectIdentifier: NSObjectProtocol] = [:]
	private var fittingContent = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = true
		layer?.cornerRadius = 10
		layer?.masksToBounds = true
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		layer?.backgroundColor = BrowserAppearance.colors(for: effectiveAppearance).stage.cgColor
	}

	override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		guard subview.autoresizingMask.contains([.width, .height]) else { return }
		subview.postsFrameChangedNotifications = true
		frameObservers[ObjectIdentifier(subview)] = NotificationCenter.default.addObserver(
			forName: NSView.frameDidChangeNotification, object: subview, queue: nil
		) { [weak self] _ in self?.fitContent() }
		fitContent()
	}

	override func willRemoveSubview(_ subview: NSView) {
		if let observer = frameObservers.removeValue(forKey: ObjectIdentifier(subview)) {
			NotificationCenter.default.removeObserver(observer)
		}
		super.willRemoveSubview(subview)
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		fitContent()
	}

	override func layout() {
		super.layout()
		fitContent()
	}

	private func fitContent() {
		guard !fittingContent else { return }
		fittingContent = true
		defer { fittingContent = false }
		let contentFrame = NSRect(origin: .zero, size: bounds.size)
		for subview in subviews {
			if subview.autoresizingMask.contains([.width, .height]) && subview.frame != contentFrame {
				subview.frame = contentFrame
			}
		}
	}

	deinit { frameObservers.values.forEach { NotificationCenter.default.removeObserver($0) } }
}
