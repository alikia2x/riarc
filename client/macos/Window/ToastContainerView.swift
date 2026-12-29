import AppKit

enum ToastAnimationPhase: Equatable {
	case hidden
	case presenting
	case visible
	case dismissing
}

final class PassThroughToastContainerView: NSView {
	weak var interactiveButton: NSView?
	var extraInteractiveButtons: [NSView] = []
	var isInteractive = true
	var onHoverChanged: ((Bool) -> Void)?
	private var hoverTrackingArea: NSTrackingArea?
	private(set) var isPointerHovered = false

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverTrackingArea {
			removeTrackingArea(hoverTrackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		hoverTrackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		guard !isHidden, !isPointerHovered else { return }
		isPointerHovered = true
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		guard isPointerHovered else { return }
		isPointerHovered = false
		onHoverChanged?(false)
	}

	override var isHidden: Bool {
		didSet {
			if isHidden && isPointerHovered {
				isPointerHovered = false
				onHoverChanged?(false)
			}
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden, isInteractive else { return nil }
		let localPoint = convert(point, from: superview)
		let candidates: [NSView] = (interactiveButton.map { [$0] } ?? []) + extraInteractiveButtons
		for button in candidates where !button.isHidden && button.frame.contains(localPoint) {
			return button.hitTest(localPoint) ?? button
		}
		return nil
	}
}

final class ToastShareButton: NSButton {
	static let cornerRadius: CGFloat = 8.5

	private let bevelFillLayer = CAGradientLayer()
	private let topRimLayer = CALayer()
	private var trackingArea: NSTrackingArea?
	private(set) var usesDarkAppearance = true
	private var activePalette: BrowserAppearance.ToastPalette = BrowserAppearance.toastPalette(
		for: .default,
		effectiveAppearance: NSAppearance(named: .darkAqua)
	)
	private var isPressed = false
	private var isHovered = false {
		didSet { updateAppearanceLayers() }
	}

	init(
		frame frameRect: NSRect = .zero,
		symbolName: String = "square.and.arrow.up",
		accessibilityLabelText: String = "Share Current URL",
		tooltipText: String = "Share"
	) {
		super.init(frame: frameRect)
		wantsLayer = true
		clipsToBounds = false
		layer?.masksToBounds = false
		layer?.cornerRadius = Self.cornerRadius
		layer?.cornerCurve = .continuous
		layer?.shadowColor = NSColor.black.cgColor
		layer?.shadowOffset = CGSize(width: 0, height: -1.0)

		bevelFillLayer.cornerRadius = Self.cornerRadius
		bevelFillLayer.cornerCurve = .continuous
		bevelFillLayer.masksToBounds = true
		bevelFillLayer.borderWidth = 0.75
		bevelFillLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
		bevelFillLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
		layer?.insertSublayer(bevelFillLayer, at: 0)

		topRimLayer.cornerRadius = Self.cornerRadius - 0.75
		topRimLayer.cornerCurve = .continuous
		topRimLayer.borderWidth = 0.75
		topRimLayer.backgroundColor = NSColor.clear.cgColor
		bevelFillLayer.addSublayer(topRimLayer)

		isBordered = false
		title = ""
		focusRingType = .none
		imagePosition = .imageOnly
		imageScaling = .scaleNone
		if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabelText) {
			let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
			image = symbol.withSymbolConfiguration(config) ?? symbol
		}
		toolTip = tooltipText
		setAccessibilityLabel(accessibilityLabelText)
		updateAppearanceLayers()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyPalette(_ palette: BrowserAppearance.ToastPalette) {
		activePalette = palette
		usesDarkAppearance = palette.isDark
		updateAppearanceLayers()
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		bevelFillLayer.frame = bounds
		topRimLayer.frame = bounds.insetBy(dx: 0.75, dy: 0.75)
		layer?.shadowPath = CGPath(
			roundedRect: bounds,
			cornerWidth: Self.cornerRadius,
			cornerHeight: Self.cornerRadius,
			transform: nil
		)
		CATransaction.commit()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
	}

	override func highlight(_ flag: Bool) {
		super.highlight(flag)
		isPressed = flag
		updateAppearanceLayers()
	}

	private func updateAppearanceLayers() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		let palette = activePalette
		contentTintColor = palette.foregroundColor
		let topColor: NSColor
		let bottomColor: NSColor
		if isPressed {
			topColor = palette.buttonPressedTopColor
			bottomColor = palette.buttonPressedBottomColor
		} else if isHovered {
			topColor = palette.buttonHoverTopColor
			bottomColor = palette.buttonHoverBottomColor
		} else {
			topColor = palette.buttonTopColor
			bottomColor = palette.buttonBottomColor
		}
		bevelFillLayer.colors = [topColor.cgColor, bottomColor.cgColor]
		bevelFillLayer.locations = [0.0, 1.0]
		bevelFillLayer.borderColor = (isHovered ? palette.buttonHoverBorderColor : palette.buttonBorderColor).cgColor
		topRimLayer.borderColor = palette.buttonInnerRimColor
			.withAlphaComponent(isPressed ? 0.08 : palette.buttonInnerRimColor.alphaComponent).cgColor
		if palette.isDark {
			layer?.shadowOpacity = isPressed ? 0.14 : 0.30
			layer?.shadowRadius = isPressed ? 1.0 : 2.2
		} else {
			layer?.shadowOpacity = isPressed ? 0.05 : 0.12
			layer?.shadowRadius = isPressed ? 1.0 : 1.8
		}
		CATransaction.commit()
	}
}

struct ToastLayoutMetrics {
	let containerBounds: NSRect
	let stageFrame: NSRect
	let developerModeBarOccupiedHeight: CGFloat
}

final class WindowToastOverlayController: NSObject, NSSharingServicePickerDelegate {
	static let anchorEdgeInset: CGFloat = 14
	static let entranceScale: CGFloat = 0.55
	static let entranceVerticalOffset: CGFloat = -34
	static let exitScale: CGFloat = 0.55
	static let exitVerticalOffset: CGFloat = -34
	static let entranceFadeDuration: CFTimeInterval = 0.12
	static let exitTransformDuration: CFTimeInterval = 0.18
	static let exitFadeDuration: CFTimeInterval = 0.16

	private static let actionMaskImage = makeToastMaskImage(cornerRadius: 14)
	private static let compactMaskImage = makeToastMaskImage(cornerRadius: 12)

	let toastContainer = PassThroughToastContainerView()
	let toastVisualEffectView = NSVisualEffectView()
	private let toastSurfaceOverlayView = NSView()
	let toastSurfaceGradientLayer = CAGradientLayer()
	private let toastInnerRimLayer = CALayer()
	let toastShareButton = ToastShareButton(frame: .zero)
	let toastSaveButton = ToastShareButton(
		frame: .zero,
		symbolName: "square.and.arrow.down",
		accessibilityLabelText: "Save PNG",
		tooltipText: "Save PNG"
	)
	private let toastLabel = NSTextField(labelWithString: "")
	let toastIcon = NSImageView()

	private(set) var activeToastIconSymbolName: String?
	private var toastTimer: Timer?
	private var toastTimerFireDate: Date?
	private var toastRemainingDuration: TimeInterval = 0
	private(set) var isPointerHoveringToast = false
	private var activeToastDuration: TimeInterval = 2.0
	private var activeSharePicker: NSSharingServicePicker?
	var onPresentToastSharePicker: ((URL, NSView) -> Bool)?
	private var activeToastSaveAction: (() -> Void)?
	private(set) var toastAnimationPhase: ToastAnimationPhase = .hidden
	private var toastAnimationToken: UInt64 = 0
	private var toastCurrentCornerRadius: CGFloat = 14
	private(set) var activeToastMessage: String?
	private(set) var activeToastKeycapToken: String?
	private(set) var activeToastShareURL: URL?
	private(set) var isSharingToastURL = false

	private var activeTheme: SpaceTheme = .default
	private weak var hostView: NSView?
	var layoutMetricsProvider: (() -> ToastLayoutMetrics)?

	var isToastVisible: Bool { !toastContainer.isHidden && activeToastMessage != nil }
	var hasToastSaveAction: Bool { activeToastSaveAction != nil }
	var isToastAutoDismissTimerActive: Bool { toastTimer?.isValid == true }

	override init() {
		super.init()
		configureViews()
		toastContainer.onHoverChanged = { [weak self] hovered in
			self?.handleToastHoverChanged(hovered)
		}
	}

	func attach(to host: NSView) {
		hostView = host
		updateAppearance(theme: activeTheme, effectiveAppearance: host.effectiveAppearance)
	}

	private static func makeToastMaskImage(cornerRadius: CGFloat) -> NSImage {
		let side = cornerRadius * 2 + 4
		let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
			return true
		}
		let cap = cornerRadius + 1
		image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
		image.resizingMode = .stretch
		return image
	}

	private func configureViews() {
		toastContainer.wantsLayer = true
		toastContainer.clipsToBounds = false
		toastContainer.isHidden = true
		toastContainer.isInteractive = false
		toastContainer.layer?.masksToBounds = false
		toastContainer.layer?.backgroundColor = NSColor.clear.cgColor
		toastContainer.layer?.shadowColor = NSColor.black.cgColor
		toastContainer.layer?.shadowRadius = 18
		toastContainer.layer?.shadowOffset = CGSize(width: 0, height: -5)

		toastVisualEffectView.material = .hudWindow
		toastVisualEffectView.blendingMode = .withinWindow
		toastVisualEffectView.state = .active
		toastVisualEffectView.wantsLayer = true
		toastVisualEffectView.layer?.cornerRadius = toastCurrentCornerRadius
		toastVisualEffectView.layer?.cornerCurve = .continuous
		toastVisualEffectView.layer?.masksToBounds = true
		toastVisualEffectView.maskImage = Self.actionMaskImage

		toastSurfaceOverlayView.wantsLayer = true
		toastSurfaceOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
		toastSurfaceOverlayView.layer?.cornerRadius = toastCurrentCornerRadius
		toastSurfaceOverlayView.layer?.cornerCurve = .continuous
		toastSurfaceOverlayView.layer?.masksToBounds = true
		toastSurfaceOverlayView.layer?.borderWidth = 0.75

		toastSurfaceGradientLayer.cornerRadius = toastCurrentCornerRadius
		toastSurfaceGradientLayer.cornerCurve = .continuous
		toastSurfaceGradientLayer.masksToBounds = true
		toastSurfaceGradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
		toastSurfaceGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
		toastSurfaceOverlayView.layer?.insertSublayer(toastSurfaceGradientLayer, at: 0)

		toastInnerRimLayer.cornerRadius = toastCurrentCornerRadius - 0.75
		toastInnerRimLayer.cornerCurve = .continuous
		toastInnerRimLayer.borderWidth = 0.75
		toastInnerRimLayer.backgroundColor = NSColor.clear.cgColor
		toastSurfaceOverlayView.layer?.addSublayer(toastInnerRimLayer)

		toastIcon.imageScaling = .scaleProportionallyDown
		toastIcon.isHidden = true
		activeToastIconSymbolName = nil
		toastLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
		toastLabel.lineBreakMode = .byTruncatingTail
		toastShareButton.isHidden = true
		toastShareButton.target = self
		toastShareButton.action = #selector(handleShareButtonClicked)
		toastSaveButton.isHidden = true
		toastSaveButton.target = self
		toastSaveButton.action = #selector(handleSaveButtonClicked)
		toastContainer.interactiveButton = toastShareButton
		toastContainer.extraInteractiveButtons = [toastSaveButton]
		toastContainer.addSubview(toastVisualEffectView)
		toastContainer.addSubview(toastSurfaceOverlayView)
		toastContainer.addSubview(toastIcon)
		toastContainer.addSubview(toastLabel)
		toastContainer.addSubview(toastSaveButton)
		toastContainer.addSubview(toastShareButton)
		updateAppearance(theme: activeTheme, effectiveAppearance: resolvedEffectiveAppearance)
	}

	private var resolvedEffectiveAppearance: NSAppearance {
		hostView?.effectiveAppearance ?? toastContainer.effectiveAppearance
	}

	func showToast(
		_ message: String,
		duration: TimeInterval = 2.0,
		shareURL: URL? = nil,
		onSave: (() -> Void)? = nil,
		iconSymbolName: String? = nil,
		showsDefaultIcon: Bool = true,
		keycapToken: String? = nil
	) {
		let wasVisible = isToastVisible && toastAnimationPhase != .dismissing
		toastTimer?.invalidate()
		toastTimer = nil
		activeSharePicker = nil
		isSharingToastURL = false
		toastAnimationToken &+= 1
		let expectedToken = toastAnimationToken

		activeToastMessage = message
		activeToastKeycapToken = keycapToken
		activeToastShareURL = shareURL
		activeToastSaveAction = onSave
		activeToastDuration = duration
		let showsShareButton = (shareURL != nil)
		let showsSaveButton = (onSave != nil)
		let showsActionButtons = showsShareButton || showsSaveButton
		let resolvedSymbol: String?
		if let explicitSymbol = iconSymbolName {
			resolvedSymbol = explicitSymbol
		} else if showsActionButtons || !showsDefaultIcon {
			resolvedSymbol = nil
		} else {
			resolvedSymbol = "checkmark.circle.fill"
		}
		if let resolvedSymbol,
		   let symbol = NSImage(systemSymbolName: resolvedSymbol, accessibilityDescription: nil) {
			toastIcon.image = symbol
			toastIcon.symbolConfiguration = NSImage.SymbolConfiguration(
				pointSize: showsActionButtons ? 15.0 : 13.5,
				weight: .semibold
			)
			toastIcon.isHidden = false
			activeToastIconSymbolName = resolvedSymbol
		} else {
			toastIcon.image = nil
			toastIcon.isHidden = true
			activeToastIconSymbolName = nil
		}
		toastShareButton.isHidden = !showsShareButton
		toastSaveButton.isHidden = !showsSaveButton
		toastContainer.isInteractive = true
		toastContainer.isHidden = false
		toastAnimationPhase = .visible
		updateAppearance(theme: activeTheme, effectiveAppearance: resolvedEffectiveAppearance)
		layoutToast()
		animateToastEntrance(isReplacement: wasVisible, token: expectedToken)
		if duration > 0 {
			scheduleToastAutoDismiss(duration: duration)
		}
	}

	func dismissToast(animated: Bool = true) {
		toastTimer?.invalidate()
		toastTimer = nil
		activeSharePicker = nil
		isSharingToastURL = false
		activeToastMessage = nil
		activeToastKeycapToken = nil
		activeToastShareURL = nil
		activeToastSaveAction = nil
		toastContainer.isInteractive = false
		toastAnimationToken &+= 1
		let expectedToken = toastAnimationToken

		guard animated,
		      !toastContainer.isHidden,
		      ArcMotion.shouldAnimate(window: toastContainer.window),
		      let layer = toastContainer.layer else {
			finishToastDismissImmediately()
			return
		}

		toastAnimationPhase = .dismissing
		let endTransform = ArcMotion.anchoredTransform(
			bounds: toastContainer.bounds,
			currentAnchor: layer.anchorPoint,
			visualAnchor: .topCenter,
			scale: Self.exitScale,
			visualOffset: CGSize(width: 0, height: Self.exitVerticalOffset),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let currentTransform = layer.presentation()?.transform ?? layer.transform
		let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.toastAnimationToken == expectedToken else { return }
			self.finishToastDismissImmediately()
		}
		let transformAnim = ArcMotion.basicAnimation(
			keyPath: "transform",
			duration: Self.exitTransformDuration,
			fromValue: NSValue(caTransform3D: currentTransform),
			toValue: NSValue(caTransform3D: endTransform),
			timingFunction: ArcMotion.dismissTimingFunction
		)
		let opacityAnim = ArcMotion.basicAnimation(
			keyPath: "opacity",
			duration: Self.exitFadeDuration,
			fromValue: currentOpacity,
			toValue: Float(0.0),
			timingFunction: ArcMotion.dismissTimingFunction
		)
		layer.removeAnimation(forKey: "toastTransform")
		layer.removeAnimation(forKey: "toastOpacity")
		layer.transform = endTransform
		layer.opacity = 0.0
		layer.add(transformAnim, forKey: "toastTransform")
		layer.add(opacityAnim, forKey: "toastOpacity")
		CATransaction.commit()
	}

	private func animateToastEntrance(isReplacement: Bool, token expectedToken: UInt64) {
		guard let layer = toastContainer.layer else {
			toastAnimationPhase = .visible
			return
		}
		guard ArcMotion.shouldAnimate(window: toastContainer.window) else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "toastTransform")
			layer.removeAnimation(forKey: "toastOpacity")
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
			toastAnimationPhase = .visible
			return
		}

		toastAnimationPhase = .presenting
		let startTransform = ArcMotion.anchoredTransform(
			bounds: toastContainer.bounds,
			currentAnchor: layer.anchorPoint,
			visualAnchor: .topCenter,
			scale: isReplacement ? 0.92 : Self.entranceScale,
			visualOffset: CGSize(width: 0, height: isReplacement ? -6 : Self.entranceVerticalOffset),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		let spec = isReplacement ? ArcMotion.toastPulse : ArcMotion.toastPopIn

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.toastAnimationToken == expectedToken else { return }
			self.toastAnimationPhase = .visible
		}
		layer.removeAnimation(forKey: "toastTransform")
		layer.removeAnimation(forKey: "toastOpacity")
		layer.transform = CATransform3DIdentity
		layer.opacity = 1.0

		let spring = ArcMotion.springAnimation(
			keyPath: "transform",
			spec: spec,
			fromValue: NSValue(caTransform3D: startTransform),
			toValue: NSValue(caTransform3D: CATransform3DIdentity)
		)
		layer.add(spring, forKey: "toastTransform")

		if !isReplacement {
			let fade = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: Self.entranceFadeDuration,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			)
			layer.add(fade, forKey: "toastOpacity")
		}
		CATransaction.commit()
	}

	private func finishToastDismissImmediately() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		toastContainer.layer?.removeAnimation(forKey: "toastTransform")
		toastContainer.layer?.removeAnimation(forKey: "toastOpacity")
		toastContainer.layer?.transform = CATransform3DIdentity
		toastContainer.layer?.opacity = 1.0
		CATransaction.commit()
		toastShareButton.isHidden = true
		toastSaveButton.isHidden = true
		toastContainer.isInteractive = false
		toastContainer.isHidden = true
		toastAnimationPhase = .hidden
	}

	private func scheduleToastAutoDismiss(duration: TimeInterval) {
		toastTimer?.invalidate()
		toastTimer = nil
		toastTimerFireDate = nil
		toastRemainingDuration = duration
		guard duration > 0 else { return }
		guard !isPointerHoveringToast else { return }
		toastTimerFireDate = Date().addingTimeInterval(duration)
		toastTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
			guard let self, !self.isSharingToastURL, !self.isPointerHoveringToast else { return }
			self.toastTimerFireDate = nil
			self.toastRemainingDuration = 0
			self.dismissToast()
		}
	}

	private func handleToastHoverChanged(_ hovered: Bool) {
		guard isPointerHoveringToast != hovered else { return }
		isPointerHoveringToast = hovered
		guard isToastVisible, !isSharingToastURL else { return }
		if hovered {
			if let fireDate = toastTimerFireDate {
				toastRemainingDuration = max(0.35, fireDate.timeIntervalSinceNow)
			}
			toastTimer?.invalidate()
			toastTimer = nil
			toastTimerFireDate = nil
		} else if activeToastDuration > 0 {
			let resumeDelay = toastRemainingDuration > 0 ? toastRemainingDuration : activeToastDuration
			scheduleToastAutoDismiss(duration: resumeDelay)
		}
	}

	@objc func handleSaveButtonClicked() {
		guard let action = activeToastSaveAction, isToastVisible else { return }
		dismissToast()
		action()
	}

	@objc func handleShareButtonClicked() {
		guard let url = activeToastShareURL, isToastVisible else { return }
		toastTimer?.invalidate()
		toastTimer = nil
		isSharingToastURL = true
		if onPresentToastSharePicker?(url, toastShareButton) == true {
			return
		}
		let picker = NSSharingServicePicker(items: [url])
		picker.delegate = self
		activeSharePicker = picker
		picker.show(relativeTo: toastShareButton.bounds, of: toastShareButton, preferredEdge: .minY)
	}

	func finishSharePresentation(didChooseService: Bool) {
		isSharingToastURL = false
		activeSharePicker = nil
		if didChooseService {
			dismissToast()
		} else if activeToastMessage != nil && activeToastDuration > 0 {
			scheduleToastAutoDismiss(duration: activeToastDuration)
		}
	}

	func sharingServicePicker(
		_ sharingServicePicker: NSSharingServicePicker,
		didChoose service: NSSharingService?
	) {
		finishSharePresentation(didChooseService: service != nil)
	}

	func updateAppearance(theme: SpaceTheme, effectiveAppearance: NSAppearance) {
		activeTheme = theme
		let palette = BrowserAppearance.toastPalette(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let targetAppearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
		if toastVisualEffectView.appearance?.name != targetAppearance?.name {
			toastVisualEffectView.appearance = targetAppearance
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		toastSurfaceOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
		toastSurfaceGradientLayer.colors = [palette.topColor.cgColor, palette.bottomColor.cgColor]
		toastSurfaceGradientLayer.locations = [0.0, 1.0]
		toastSurfaceOverlayView.layer?.borderColor = palette.borderColor.cgColor
		toastInnerRimLayer.borderColor = palette.innerRimColor.cgColor
		toastContainer.layer?.shadowOpacity = palette.isDark ? 0.42 : 0.24
		toastContainer.layer?.shadowRadius = palette.isDark ? 18 : 16
		toastContainer.layer?.shadowOffset = CGSize(width: 0, height: palette.isDark ? -6 : -5)
		toastLabel.textColor = palette.foregroundColor
		toastIcon.contentTintColor = palette.foregroundColor
		CATransaction.commit()
		applyToastLabelContent(palette: palette)
		toastShareButton.applyPalette(palette)
		toastSaveButton.applyPalette(palette)
	}

	private func applyToastLabelContent(palette: BrowserAppearance.ToastPalette? = nil) {
		let resolvedPalette = palette ?? BrowserAppearance.toastPalette(
			for: activeTheme,
			effectiveAppearance: resolvedEffectiveAppearance
		)
		let showsActionButtons = !toastShareButton.isHidden || !toastSaveButton.isHidden
		let font = NSFont.systemFont(ofSize: showsActionButtons ? 14.5 : 13.5, weight: .semibold)
		let message = activeToastMessage ?? ""
		if let keycap = activeToastKeycapToken,
		   !keycap.isEmpty,
		   let range = message.range(of: keycap) {
			let attributed = NSMutableAttributedString()
			let textAttrs: [NSAttributedString.Key: Any] = [
				.font: font,
				.foregroundColor: resolvedPalette.foregroundColor
			]
			let prefix = String(message[..<range.lowerBound])
			let suffix = String(message[range.upperBound...])
			if !prefix.isEmpty {
				attributed.append(NSAttributedString(string: prefix, attributes: textAttrs))
			}
			let attachment = makeToastKeycapAttachment(token: keycap, baseFont: font, palette: resolvedPalette)
			attributed.append(NSAttributedString(attachment: attachment))
			if !suffix.isEmpty {
				attributed.append(NSAttributedString(string: suffix, attributes: textAttrs))
			}
			toastLabel.attributedStringValue = attributed
		} else {
			toastLabel.font = font
			toastLabel.textColor = resolvedPalette.foregroundColor
			toastLabel.stringValue = message
		}
	}

	private func makeToastKeycapAttachment(
		token: String,
		baseFont: NSFont,
		palette: BrowserAppearance.ToastPalette
	) -> NSTextAttachment {
		let keycapFont = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
		let textAttrs: [NSAttributedString.Key: Any] = [
			.font: keycapFont,
			.foregroundColor: palette.foregroundColor
		]
		let textSize = (token as NSString).size(withAttributes: textAttrs)
		let horizontalInset: CGFloat = 7
		let pillWidth = max(28, (textSize.width + horizontalInset * 2).rounded(.up))
		let pillHeight: CGFloat = 24
		let size = NSSize(width: pillWidth, height: pillHeight)
		let image = NSImage(size: size, flipped: false) { rect in
			let pillRect = rect.insetBy(dx: 0.5, dy: 0.5)
			let path = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)
			let fill = palette.isDark
				? NSColor.white.withAlphaComponent(0.14)
				: NSColor.black.withAlphaComponent(0.08)
			let stroke = palette.isDark
				? NSColor.white.withAlphaComponent(0.16)
				: NSColor.black.withAlphaComponent(0.08)
			fill.setFill()
			path.fill()
			stroke.setStroke()
			path.lineWidth = 0.75
			path.stroke()
			let drawRect = NSRect(
				x: ((rect.width - textSize.width) / 2).rounded(),
				y: ((rect.height - textSize.height) / 2).rounded(),
				width: textSize.width,
				height: textSize.height
			)
			(token as NSString).draw(in: drawRect, withAttributes: textAttrs)
			return true
		}
		let attachment = NSTextAttachment()
		attachment.image = image
		attachment.bounds = NSRect(
			x: 0,
			y: ((baseFont.capHeight - pillHeight) / 2).rounded(),
			width: pillWidth,
			height: pillHeight
		)
		return attachment
	}

	func layoutToast() {
		guard !toastContainer.isHidden, toastAnimationPhase != .dismissing else { return }
		let metrics = layoutMetricsProvider?() ?? ToastLayoutMetrics(
			containerBounds: hostView?.bounds ?? .zero,
			stageFrame: .zero,
			developerModeBarOccupiedHeight: 0
		)
		let bounds = metrics.containerBounds
		let stageFrame = metrics.stageFrame
		let showsShareButton = !toastShareButton.isHidden
		let showsSaveButton = !toastSaveButton.isHidden
		let showsActionButtons = showsShareButton || showsSaveButton
		applyToastLabelContent()
		toastLabel.sizeToFit()
		let rightEdge = stageFrame.width > 160 ? stageFrame.maxX : bounds.maxX
		let topEdge = stageFrame.height > 80
			? (stageFrame.maxY - metrics.developerModeBarOccupiedHeight)
			: bounds.maxY
		let maxAvailableWidth = max(140, bounds.width - 32)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		let cornerRadius: CGFloat = showsActionButtons ? 14 : 12
		toastCurrentCornerRadius = cornerRadius

		if showsActionButtons {
			let showsIcon = !toastIcon.isHidden
			let paddingLeft: CGFloat = showsIcon ? 14 : 16
			let paddingRight: CGFloat = 8
			let iconSize: CGFloat = 17
			let iconToLabelSpacing: CGFloat = 9
			let labelToButtonSpacing: CGFloat = 14
			let buttonSpacing: CGFloat = 6
			let buttonWidth: CGFloat = 34
			let buttonHeight: CGFloat = 30
			let height: CGFloat = 46
			let buttonCount = (showsShareButton ? 1 : 0) + (showsSaveButton ? 1 : 0)
			let buttonsTotalWidth = CGFloat(buttonCount) * buttonWidth + CGFloat(max(0, buttonCount - 1)) * buttonSpacing
			let leadingBlockWidth = showsIcon ? (paddingLeft + iconSize + iconToLabelSpacing) : paddingLeft
			let contentWidth = leadingBlockWidth + toastLabel.frame.width + labelToButtonSpacing + buttonsTotalWidth + paddingRight
			let minWidth: CGFloat = showsIcon ? 188 : 168
			let width = min(max(minWidth, contentWidth.rounded(.up)), maxAvailableWidth)
			let x = max(16, (rightEdge - width - Self.anchorEdgeInset).rounded())
			let y = max(16, (topEdge - height - Self.anchorEdgeInset).rounded())
			toastContainer.frame = NSRect(x: x, y: y, width: width, height: height)
			toastIcon.frame = showsIcon
				? NSRect(
					x: paddingLeft,
					y: ((height - iconSize) / 2).rounded(),
					width: iconSize,
					height: iconSize
				)
				: .zero
			let labelWidth = max(0, width - leadingBlockWidth - labelToButtonSpacing - buttonsTotalWidth - paddingRight)
			toastLabel.frame = NSRect(
				x: leadingBlockWidth,
				y: ((height - toastLabel.frame.height) / 2).rounded(),
				width: labelWidth,
				height: toastLabel.frame.height
			)
			var trailingX = width - paddingRight
			if showsShareButton {
				trailingX -= buttonWidth
				toastShareButton.frame = NSRect(
					x: trailingX,
					y: ((height - buttonHeight) / 2).rounded(),
					width: buttonWidth,
					height: buttonHeight
				)
				trailingX -= buttonSpacing
			}
			if showsSaveButton {
				trailingX -= buttonWidth
				toastSaveButton.frame = NSRect(
					x: trailingX,
					y: ((height - buttonHeight) / 2).rounded(),
					width: buttonWidth,
					height: buttonHeight
				)
			}
		} else {
			let showsIcon = !toastIcon.isHidden
			let iconSize: CGFloat = 15
			let spacing: CGFloat = 8
			let paddingX: CGFloat = showsIcon ? 14 : 16
			let height: CGFloat = showsIcon ? 38 : (activeToastKeycapToken != nil ? 44 : 38)
			let leadingBlockWidth = showsIcon ? (paddingX + iconSize + spacing) : paddingX
			let width = min(max(128, (leadingBlockWidth + toastLabel.frame.width + paddingX).rounded(.up)), maxAvailableWidth)
			let x = max(16, (rightEdge - width - Self.anchorEdgeInset).rounded())
			let y = max(16, (topEdge - height - Self.anchorEdgeInset).rounded())
			toastContainer.frame = NSRect(x: x, y: y, width: width, height: height)
			toastIcon.frame = showsIcon
				? NSRect(x: paddingX, y: ((height - iconSize) / 2).rounded(), width: iconSize, height: iconSize)
				: .zero
			toastLabel.frame = NSRect(
				x: leadingBlockWidth,
				y: ((height - toastLabel.frame.height) / 2).rounded(),
				width: max(0, width - leadingBlockWidth - paddingX),
				height: toastLabel.frame.height
			)
		}

		let pillBounds = toastContainer.bounds
		toastVisualEffectView.frame = pillBounds
		toastVisualEffectView.layer?.cornerRadius = cornerRadius
		toastVisualEffectView.maskImage = showsActionButtons ? Self.actionMaskImage : Self.compactMaskImage
		toastSurfaceOverlayView.frame = pillBounds
		toastSurfaceOverlayView.layer?.cornerRadius = cornerRadius
		toastSurfaceGradientLayer.frame = pillBounds
		toastSurfaceGradientLayer.cornerRadius = cornerRadius
		toastInnerRimLayer.frame = pillBounds.insetBy(dx: 0.75, dy: 0.75)
		toastInnerRimLayer.cornerRadius = max(0, cornerRadius - 0.75)
		toastContainer.layer?.shadowPath = CGPath(
			roundedRect: pillBounds,
			cornerWidth: cornerRadius,
			cornerHeight: cornerRadius,
			transform: nil
		)
		CATransaction.commit()
	}

	func teardown() {
		toastTimer?.invalidate()
		toastTimer = nil
		activeSharePicker = nil
	}

	deinit {
		teardown()
	}
}
