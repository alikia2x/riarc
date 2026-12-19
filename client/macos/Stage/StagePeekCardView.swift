import AppKit
import SwiftUI

final class StagePeekCardModel: ObservableObject {
	@Published var isPresented: Bool = false
	@Published var urlString: String = ""
	@Published var title: String = ""
	@Published var isLoading: Bool = false
	@Published var loadProgress: Double = 0.0
	@Published var canGoBack: Bool = false
	@Published var canGoForward: Bool = false
	@Published var favicon: NSImage? = nil
	@Published var canOpenInSplit: Bool = true
	@Published var colors: BrowserColors = BrowserAppearance.colors(
		for: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
	)

	var onBack: (() -> Void)?
	var onForward: (() -> Void)?
	var onReload: (() -> Void)?
	var onWait: (() -> Void)?
	var onExpandToTab: (() -> Void)?
	var onOpenInSplit: (() -> Void)?
	var onCopyURL: (() -> Void)?
	var onDismiss: (() -> Void)?

	var displayHost: String {
		if let host = URL(string: urlString)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? (urlString.isEmpty ? "Peek" : urlString) : trimmed
	}
}

struct StagePeekTopBarView: View {
	@ObservedObject var model: StagePeekCardModel

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			HStack(spacing: 8) {
				HStack(spacing: 2) {
					Button {
						model.onBack?()
					} label: {
						Image(systemName: "chevron.left")
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(Color(nsColor: model.colors.secondaryText))
							.frame(width: 24, height: 24)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.disabled(!model.canGoBack)
					.opacity(model.canGoBack ? 1.0 : 0.35)
					.help("Back")
					.accessibilityLabel(Text("Peek Back"))

					Button {
						model.onForward?()
					} label: {
						Image(systemName: "chevron.right")
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(Color(nsColor: model.colors.secondaryText))
							.frame(width: 24, height: 24)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.disabled(!model.canGoForward)
					.opacity(model.canGoForward ? 1.0 : 0.35)
					.help("Forward")
					.accessibilityLabel(Text("Peek Forward"))
				}

				HStack(spacing: 6) {
					if let favicon = model.favicon {
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.scaledToFit()
							.frame(width: 14, height: 14)
					} else {
						Image(systemName: "globe")
							.font(.system(size: 12))
							.foregroundColor(Color(nsColor: model.colors.secondaryText))
							.frame(width: 14, height: 14)
					}

					Text(model.displayHost)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(Color(nsColor: model.colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					if !model.title.isEmpty && model.title != model.displayHost {
						Text(model.title)
							.font(.system(size: 12))
							.foregroundColor(Color(nsColor: model.colors.secondaryText))
							.lineLimit(1)
							.truncationMode(.tail)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				HStack(spacing: 6) {
					PeekActionButton(
						title: "Expand to Tab",
						symbol: "arrow.up.left.and.arrow.down.right",
						colors: model.colors
					) {
						model.onExpandToTab?()
					}

					if model.canOpenInSplit {
						PeekActionButton(
							title: "Open in Split",
							symbol: "rectangle.split.2x1",
							colors: model.colors
						) {
							model.onOpenInSplit?()
						}
					}

					PeekIconButton(
						symbol: "link",
						symbolSize: 11.5,
						symbolWeight: .medium,
						help: "Copy URL",
						accessibilityLabel: "Copy Peek URL",
						colors: model.colors
					) {
						model.onCopyURL?()
					}

					PeekIconButton(
						symbol: "xmark",
						symbolSize: 11,
						symbolWeight: .semibold,
						help: "Close Peek",
						accessibilityLabel: "Close Peek",
						colors: model.colors
					) {
						model.onDismiss?()
					}
				}
			}
			.padding(.horizontal, 12)
			.frame(height: 38)
			.background(Color(nsColor: model.colors.popoverBackground))

			if model.isLoading && model.loadProgress < 1.0 {
				GeometryReader { proxy in
					Rectangle()
						.fill(Color.accentColor.opacity(0.75))
						.frame(width: max(24, proxy.size.width * CGFloat(max(0.05, model.loadProgress))), height: 2)
				}
				.frame(height: 2)
			} else {
				Rectangle()
					.fill(Color(nsColor: model.colors.border))
					.frame(height: 0.5)
			}
		}
	}
}

private struct PeekActionButton: View {
	let title: String
	let symbol: String
	let colors: BrowserColors
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 5) {
				Image(systemName: symbol)
					.font(.system(size: 11, weight: .medium))
				Text(title)
					.font(.system(size: 11.5, weight: .medium))
			}
			.foregroundColor(Color(nsColor: colors.text))
			.padding(.horizontal, 8)
			.frame(height: 24)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(Color(nsColor: hovered ? colors.hover : .clear))
			)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}
}

private struct PeekIconButton: View {
	let symbol: String
	let symbolSize: CGFloat
	let symbolWeight: Font.Weight
	let help: String
	let accessibilityLabel: String
	let colors: BrowserColors
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: symbolWeight))
				.foregroundColor(Color(nsColor: hovered ? colors.text : colors.secondaryText))
				.frame(width: 24, height: 24)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(Color(nsColor: hovered ? colors.hover : .clear))
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.help(help)
		.accessibilityLabel(Text(accessibilityLabel))
	}
}

final class StagePeekContainerView: NSView {
	static let topBarHeight: CGFloat = 38
	static let cardCornerRadius: CGFloat = 12

	let model = StagePeekCardModel()
	let recoveryModel = StageRecoveryOverlayModel()
	let peekHostView = StageWebHostView()
	let cardView = NSView()
	let cardClipView = NSView()
	private let topBarHostingView: NSHostingView<StagePeekTopBarView>
	let recoveryHostingView: NSHostingView<StageRecoveryOverlayView>
	private(set) var isHTML5FullScreen = false
	private(set) var isDismissing = false
	private var animationToken: UInt64 = 0

	override init(frame: NSRect) {
		self.topBarHostingView = NSHostingView(rootView: StagePeekTopBarView(model: model))
		self.recoveryHostingView = NSHostingView(rootView: StageRecoveryOverlayView(model: recoveryModel))
		super.init(frame: frame)
		wantsLayer = true
		autoresizesSubviews = false
		isHidden = true

		cardView.wantsLayer = true
		if #available(macOS 14.0, *) {
			cardView.clipsToBounds = false
		}
		cardView.autoresizesSubviews = false
		cardView.layer?.cornerRadius = Self.cardCornerRadius
		cardView.layer?.masksToBounds = false
		cardView.layer?.shadowColor = NSColor.black.cgColor
		cardView.layer?.shadowRadius = 24
		cardView.layer?.shadowOffset = CGSize(width: 0, height: -6)

		cardClipView.wantsLayer = true
		cardClipView.autoresizesSubviews = false
		cardClipView.layer?.cornerRadius = Self.cardCornerRadius
		cardClipView.layer?.masksToBounds = true
		cardClipView.layer?.borderWidth = 0.5

		if #available(macOS 13.0, *) {
			topBarHostingView.sizingOptions = []
			recoveryHostingView.sizingOptions = []
		}
		if #available(macOS 13.3, *) {
			topBarHostingView.safeAreaRegions = []
			recoveryHostingView.safeAreaRegions = []
		}
		recoveryHostingView.wantsLayer = true
		recoveryHostingView.isHidden = true

		recoveryModel.onReload = { [weak self] in
			self?.model.onReload?()
		}
		recoveryModel.onClose = { [weak self] in
			self?.model.onDismiss?()
		}
		recoveryModel.onWait = { [weak self] in
			self?.model.onWait?()
		}

		cardClipView.addSubview(peekHostView)
		cardClipView.addSubview(recoveryHostingView)
		cardClipView.addSubview(topBarHostingView)
		cardView.addSubview(cardClipView)
		addSubview(cardView)
		updateAppearance()
	}

	func setRecoveryState(_ state: TabRecoveryState) {
		if recoveryModel.state != state {
			recoveryModel.state = state
		}
		let shouldHide = !recoveryModel.isPresented
		if recoveryHostingView.isHidden != shouldHide {
			recoveryHostingView.isHidden = shouldHide
			needsLayout = true
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func syncVisibilityAndLayout() {
		if model.isPresented {
			cancelAnimationsAndResetLayers()
			isDismissing = false
			isHidden = false
		} else if !isDismissing {
			cancelAnimationsAndResetLayers()
			isHidden = true
		}
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	func presentAnimated() {
		animationToken &+= 1
		let expectedToken = animationToken
		isDismissing = false
		isHidden = false
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}

		guard !isHTML5FullScreen,
		      ArcMotion.shouldAnimate(window: window),
		      let backdropLayer = layer,
		      let cardLayer = cardView.layer else {
			cancelAnimationsAndResetLayers()
			return
		}

		let startTransform = ArcMotion.anchoredTransform(
			bounds: cardView.bounds,
			currentAnchor: cardLayer.anchorPoint,
			visualAnchor: .center,
			scale: 0.94,
			visualOffset: CGSize(width: 0, height: 10),
			isGeometryFlipped: cardLayer.isGeometryFlipped
		)

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
		}
		backdropLayer.removeAnimation(forKey: "peekBackdropOpacity")
		cardLayer.removeAnimation(forKey: "peekCardTransform")
		cardLayer.removeAnimation(forKey: "peekCardOpacity")

		backdropLayer.opacity = 1.0
		cardLayer.transform = CATransform3DIdentity
		cardLayer.opacity = 1.0

		backdropLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.18,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "peekBackdropOpacity"
		)
		cardLayer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.overlayPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "peekCardTransform"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.14,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "peekCardOpacity"
		)
		CATransaction.commit()
	}

	func dismissAnimated(completion: @escaping () -> Void) {
		animationToken &+= 1
		let expectedToken = animationToken
		guard !isHidden,
		      !isHTML5FullScreen,
		      ArcMotion.shouldAnimate(window: window),
		      let backdropLayer = layer,
		      let cardLayer = cardView.layer else {
			cancelAnimationsAndResetLayers()
			isDismissing = false
			isHidden = true
			completion()
			return
		}

		isDismissing = true
		let endTransform = ArcMotion.anchoredTransform(
			bounds: cardView.bounds,
			currentAnchor: cardLayer.anchorPoint,
			visualAnchor: .center,
			scale: 0.95,
			visualOffset: CGSize(width: 0, height: 6),
			isGeometryFlipped: cardLayer.isGeometryFlipped
		)
		let currentBackdropOpacity = backdropLayer.presentation()?.opacity ?? backdropLayer.opacity
		let currentCardTransform = cardLayer.presentation()?.transform ?? cardLayer.transform
		let currentCardOpacity = cardLayer.presentation()?.opacity ?? cardLayer.opacity

		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
			self.cancelAnimationsAndResetLayers()
			self.isDismissing = false
			self.isHidden = true
			completion()
		}
		backdropLayer.removeAnimation(forKey: "peekBackdropOpacity")
		cardLayer.removeAnimation(forKey: "peekCardTransform")
		cardLayer.removeAnimation(forKey: "peekCardOpacity")

		backdropLayer.opacity = 0.0
		cardLayer.transform = endTransform
		cardLayer.opacity = 0.0

		backdropLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.14,
				fromValue: currentBackdropOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekBackdropOpacity"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "transform",
				duration: 0.14,
				fromValue: NSValue(caTransform3D: currentCardTransform),
				toValue: NSValue(caTransform3D: endTransform),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekCardTransform"
		)
		cardLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.13,
				fromValue: currentCardOpacity,
				toValue: Float(0.0),
				timingFunction: ArcMotion.dismissTimingFunction
			),
			forKey: "peekCardOpacity"
		)
		CATransaction.commit()
	}

	func cancelAnimationsAndResetLayers() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer?.removeAnimation(forKey: "peekBackdropOpacity")
		layer?.opacity = 1.0
		cardView.layer?.removeAnimation(forKey: "peekCardTransform")
		cardView.layer?.removeAnimation(forKey: "peekCardOpacity")
		cardView.layer?.transform = CATransform3DIdentity
		cardView.layer?.opacity = 1.0
		CATransaction.commit()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		model.colors = colors
		recoveryModel.colors = colors
		recoveryHostingView.appearance = effectiveAppearance
		layer?.backgroundColor = NSColor.black.withAlphaComponent(colors.isDark ? 0.48 : 0.32).cgColor
		cardView.layer?.shadowOpacity = colors.commandShadowOpacity
		cardClipView.layer?.backgroundColor = colors.stage.cgColor
		cardClipView.layer?.borderColor = colors.popoverBorder.cgColor
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard model.isPresented, !isHidden, !isDismissing else { return nil }
		let localPoint = superview.map { convert(point, from: $0) } ?? point
		guard bounds.contains(localPoint) else { return nil }
		if cardView.frame.contains(localPoint) {
			let cardPoint = cardClipView.convert(localPoint, from: self)
			if topBarHostingView.frame.contains(cardPoint) {
				return topBarHostingView.hitTest(cardPoint) ?? topBarHostingView
			}
			if recoveryModel.isPresented && !recoveryHostingView.isHidden && recoveryHostingView.frame.contains(cardPoint) {
				return recoveryHostingView.hitTest(cardPoint) ?? recoveryHostingView
			}
			return peekHostView.hitTest(cardPoint) ?? peekHostView
		}
		return self
	}

	override func mouseDown(with event: NSEvent) {
		guard model.isPresented else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		if !cardView.frame.contains(localPoint) {
			model.onDismiss?()
		}
	}

	func setHTML5FullScreen(_ active: Bool) {
		guard isHTML5FullScreen != active else { return }
		isHTML5FullScreen = active
		cardView.layer?.cornerRadius = active ? 0 : Self.cardCornerRadius
		cardClipView.layer?.cornerRadius = active ? 0 : Self.cardCornerRadius
		cardClipView.layer?.borderWidth = active ? 0 : 0.5
		topBarHostingView.isHidden = active
		needsLayout = true
		if bounds.width > 0 && bounds.height > 0 {
			layoutSubtreeIfNeeded()
		}
	}

	override func layout() {
		super.layout()
		guard bounds.width > 0 && bounds.height > 0 else {
			cardView.frame = .zero
			cardClipView.frame = .zero
			cardView.layer?.shadowPath = nil
			return
		}
		if isHTML5FullScreen {
			cardView.frame = bounds
			cardClipView.frame = cardView.bounds
			cardView.layer?.shadowPath = nil
			topBarHostingView.frame = .zero
			peekHostView.frame = cardClipView.bounds
			recoveryHostingView.frame = cardClipView.bounds
			return
		}
		let cardWidth = min(max(320, bounds.width - 36), (bounds.width * 0.82).rounded())
		let cardHeight = min(max(240, bounds.height - 32), (bounds.height * 0.84).rounded())
		let x = ((bounds.width - cardWidth) / 2).rounded()
		let y = ((bounds.height - cardHeight) / 2).rounded()
		cardView.frame = NSRect(x: x, y: y, width: cardWidth, height: cardHeight)
		cardClipView.frame = cardView.bounds
		cardView.layer?.shadowPath = CGPath(
			roundedRect: cardView.bounds,
			cornerWidth: Self.cardCornerRadius,
			cornerHeight: Self.cardCornerRadius,
			transform: nil
		)

		let barHeight = min(Self.topBarHeight, cardHeight)
		topBarHostingView.frame = NSRect(
			x: 0,
			y: max(0, cardHeight - barHeight),
			width: cardWidth,
			height: barHeight
		)
		peekHostView.frame = NSRect(
			x: 0,
			y: 0,
			width: cardWidth,
			height: max(0, cardHeight - barHeight)
		)
		recoveryHostingView.frame = peekHostView.frame
	}
}
