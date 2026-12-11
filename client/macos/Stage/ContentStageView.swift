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
	let permissionModel: StagePermissionBannerModel
	let findModel: StageFindBarModel
	private let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	private let permissionHostingView: NSHostingView<StagePermissionBannerView>
	private let findHostingView: NSHostingView<StageFindBarView>

	init(
		model: StageRecoveryOverlayModel = StageRecoveryOverlayModel(),
		permissionModel: StagePermissionBannerModel = StagePermissionBannerModel(),
		findModel: StageFindBarModel = StageFindBarModel()
	) {
		self.model = model
		self.permissionModel = permissionModel
		self.findModel = findModel
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: model))
		self.permissionHostingView = NSHostingView(rootView: StagePermissionBannerView(model: permissionModel))
		self.findHostingView = NSHostingView(rootView: StageFindBarView(model: findModel))
		super.init(frame: .zero)
		autoresizesSubviews = false
		autoresizingMask = [.width, .height]

		for hostingView in [recoveryHostingView as NSView, permissionHostingView as NSView, findHostingView as NSView] {
			if #available(macOS 13.0, *) {
				if let hosting = hostingView as? NSHostingView<StageRecoveryOverlayView> {
					hosting.sizingOptions = []
				} else if let hosting = hostingView as? NSHostingView<StagePermissionBannerView> {
					hosting.sizingOptions = []
				} else if let hosting = hostingView as? NSHostingView<StageFindBarView> {
					hosting.sizingOptions = []
				}
			}
			if #available(macOS 13.3, *) {
				if let hosting = hostingView as? NSHostingView<StageRecoveryOverlayView> {
					hosting.safeAreaRegions = []
				} else if let hosting = hostingView as? NSHostingView<StagePermissionBannerView> {
					hosting.safeAreaRegions = []
				} else if let hosting = hostingView as? NSHostingView<StageFindBarView> {
					hosting.safeAreaRegions = []
				}
			}
			addSubview(hostingView)
		}

		syncVisibilityAndLayout()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	var hasAnyPresentedOverlay: Bool {
		model.isPresented || permissionModel.isPresented || findModel.isPresented
	}

	func syncVisibilityAndLayout() {
		recoveryHostingView.isHidden = !model.isPresented
		permissionHostingView.isHidden = !permissionModel.isPresented
		findHostingView.isHidden = !findModel.isPresented
		isHidden = !hasAnyPresentedOverlay
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	func focusFindBar() {
		if let field = firstTextField(in: findHostingView),
		   let window,
		   !field.isHiddenOrHasHiddenAncestor {
			findModel.pendingFocusRequest = false
			window.makeFirstResponder(field)
			field.currentEditor()?.selectAll(nil)
		} else {
			findModel.pendingFocusRequest = true
		}
	}

	private func firstTextField(in view: NSView) -> NSTextField? {
		if let field = view as? NSTextField {
			return field
		}
		for subview in view.subviews {
			if let match = firstTextField(in: subview) {
				return match
			}
		}
		return nil
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		if findModel.isPresented && !findHostingView.isHidden && findHostingView.frame.contains(localPoint) {
			return findHostingView.hitTest(localPoint) ?? findHostingView
		}
		if permissionModel.isPresented && !permissionHostingView.isHidden && permissionHostingView.frame.contains(localPoint) {
			return permissionHostingView.hitTest(localPoint) ?? permissionHostingView
		}
		if model.isPresented && !recoveryHostingView.isHidden && recoveryHostingView.frame.contains(localPoint) {
			return recoveryHostingView.hitTest(localPoint) ?? recoveryHostingView
		}
		return nil
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		super.resizeSubviews(withOldSize: oldSize)
		layoutCards()
	}

	override func layout() {
		super.layout()
		layoutCards()
	}

	private func layoutCards() {
		recoveryHostingView.frame = bounds

		if findModel.isPresented {
			let fitting = findHostingView.fittingSize
			let width = min(380, max(260, bounds.width - 28))
			let height = min(max(fitting.height, 40), 56)
			let x = max(14, bounds.width - width - 14)
			let y = max(14, bounds.height - height - 14)
			findHostingView.frame = NSRect(x: x, y: y, width: width, height: height)
		} else {
			findHostingView.frame = .zero
		}

		if permissionModel.isPresented {
			let fitting = permissionHostingView.fittingSize
			let width = min(460, max(280, bounds.width - 28))
			let height = min(max(fitting.height, 64), 140)
			let x = max(14, (bounds.width - width) / 2)
			var y = max(14, bounds.height - height - 14)
			let candidate = NSRect(x: x, y: y, width: width, height: height)
			if findModel.isPresented && candidate.intersects(findHostingView.frame) {
				y = max(14, findHostingView.frame.minY - height - 10)
			}
			permissionHostingView.frame = NSRect(x: x, y: y, width: width, height: height)
		} else {
			permissionHostingView.frame = .zero
		}
	}
}

final class ContentStageView: NSView {
	let webHostView: NSView
	let overlayHostView: StageOverlayHostView
	var recoveryModel: StageRecoveryOverlayModel { overlayHostView.model }
	var permissionModel: StagePermissionBannerModel { overlayHostView.permissionModel }
	var findModel: StageFindBarModel { overlayHostView.findModel }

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
		overlayHostView.syncVisibilityAndLayout()
	}

	func setPermissionPrompt(_ prompt: PendingPermissionPrompt?) {
		if overlayHostView.permissionModel.prompt != prompt {
			overlayHostView.permissionModel.prompt = prompt
		}
		overlayHostView.syncVisibilityAndLayout()
	}

	func setFindState(_ findState: TabFindState) {
		if !findState.isVisible {
			overlayHostView.findModel.pendingFocusRequest = false
		}
		if overlayHostView.findModel.findState != findState {
			overlayHostView.findModel.findState = findState
		}
		overlayHostView.syncVisibilityAndLayout()
	}

	func focusFindBar() {
		overlayHostView.focusFindBar()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		layer?.backgroundColor = colors.stage.cgColor
		overlayHostView.model.colors = colors
		overlayHostView.permissionModel.colors = colors
		overlayHostView.findModel.colors = colors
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
