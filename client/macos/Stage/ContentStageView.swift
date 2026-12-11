import AppKit
import SwiftUI

final class StageWebHostView: NSView {
	private var frameObservers: [ObjectIdentifier: NSObjectProtocol] = [:]
	private var fittingContent = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		autoresizesSubviews = true
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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

final class StageOverlayHostView: NSView {
	let model: StageRecoveryOverlayModel
	private let hostingView: NSHostingView<StageRecoveryOverlayView>

	init(model: StageRecoveryOverlayModel = StageRecoveryOverlayModel()) {
		self.model = model
		self.hostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: model))
		super.init(frame: .zero)
		autoresizesSubviews = true
		autoresizingMask = [.width, .height]
		if #available(macOS 13.0, *) { hostingView.sizingOptions = [] }
		if #available(macOS 13.3, *) { hostingView.safeAreaRegions = [] }
		hostingView.autoresizingMask = [.width, .height]
		addSubview(hostingView)
		isHidden = !model.isPresented
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard model.isPresented else { return nil }
		return super.hitTest(point)
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		hostingView.frame = bounds
	}

	override func layout() {
		super.layout()
		hostingView.frame = bounds
	}
}

final class ContentStageView: NSView {
	let webHostView: NSView
	let overlayHostView: StageOverlayHostView
	var recoveryModel: StageRecoveryOverlayModel { overlayHostView.model }

	override init(frame: NSRect) {
		let webHost = StageWebHostView(frame: NSRect(origin: .zero, size: frame.size))
		webHost.autoresizingMask = [.width, .height]
		let overlayHost = StageOverlayHostView()
		self.webHostView = webHost
		self.overlayHostView = overlayHost
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = true
		layer?.cornerRadius = 10
		layer?.masksToBounds = true
		addSubview(webHostView)
		addSubview(overlayHostView)
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func setRecoveryState(_ state: TabRecoveryState) {
		if overlayHostView.model.state != state {
			overlayHostView.model.state = state
		}
		overlayHostView.isHidden = !overlayHostView.model.isPresented
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		layer?.backgroundColor = colors.stage.cgColor
		overlayHostView.model.colors = colors
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		fitHosts()
	}

	override func layout() {
		super.layout()
		fitHosts()
	}

	private func fitHosts() {
		let contentFrame = NSRect(origin: .zero, size: bounds.size)
		if webHostView.frame != contentFrame {
			webHostView.frame = contentFrame
		}
		if overlayHostView.frame != contentFrame {
			overlayHostView.frame = contentFrame
		}
	}
}
