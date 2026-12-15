import AppKit
import SwiftUI

struct TabSwitcherPlaceholderLayout: Equatable {
	let badgeSize: CGFloat
	let badgeCornerRadius: CGFloat
	let iconSize: CGFloat
	let globeFontSize: CGFloat
	let showsHostLabel: Bool
	let hostHorizontalPadding: CGFloat
	let verticalSpacing: CGFloat
}

struct TabSwitcherHUDMetrics: Equatable {
	let panelSize: NSSize
	let tileWidth: CGFloat
	let tileHeight: CGFloat
	let thumbnailWidth: CGFloat
	let thumbnailHeight: CGFloat
	let tilePadding: CGFloat
	let tileSpacing: CGFloat
	let horizontalPadding: CGFloat
	let verticalPadding: CGFloat

	func tileFrame(at index: Int, in panelFrame: NSRect) -> NSRect {
		let x = panelFrame.minX + horizontalPadding + CGFloat(index) * (tileWidth + tileSpacing)
		let y = panelFrame.minY + verticalPadding
		return NSRect(x: x, y: y, width: tileWidth, height: tileHeight)
	}

	func tileIndex(at point: NSPoint, itemCount: Int, in panelFrame: NSRect) -> Int? {
		guard itemCount > 0, panelFrame.contains(point) else { return nil }
		for index in 0..<itemCount {
			if tileFrame(at: index, in: panelFrame).contains(point) {
				return index
			}
		}
		return nil
	}

	static func placeholderLayout(for paneSize: CGSize) -> TabSwitcherPlaceholderLayout {
		let minDim = max(1, min(paneSize.width, paneSize.height))
		let maxSafeBadge = max(12, minDim - 8)
		let scaledBadge = min(34, max(16, (minDim * 0.48).rounded()))
		let badgeSize = min(scaledBadge, maxSafeBadge)
		let iconSize = min(20, max(8, (badgeSize * 0.60).rounded()))
		let globeFontSize = min(15, max(8, (badgeSize * 0.44).rounded()))
		let badgeCornerRadius = max(3, (badgeSize * 0.24).rounded())
		let showsHostLabel = paneSize.width >= 68 && paneSize.height >= 62
		let hostHorizontalPadding: CGFloat = paneSize.width >= 100 ? 10 : 4
		let verticalSpacing: CGFloat = paneSize.height >= 80 ? 6 : 3
		return TabSwitcherPlaceholderLayout(
			badgeSize: badgeSize,
			badgeCornerRadius: badgeCornerRadius,
			iconSize: iconSize,
			globeFontSize: globeFontSize,
			showsHostLabel: showsHostLabel,
			hostHorizontalPadding: hostHorizontalPadding,
			verticalSpacing: verticalSpacing
		)
	}

	static func compute(itemCount: Int, containerWidth: CGFloat) -> TabSwitcherHUDMetrics {
		let count = max(1, min(itemCount, TabSwitcherController.maxVisibleItems))
		let hPad: CGFloat = TabSwitcherHUDView.hudHorizontalPadding
		let vPad: CGFloat = TabSwitcherHUDView.hudVerticalPadding
		let spacing: CGFloat = TabSwitcherHUDView.tileSpacing
		let tilePad: CGFloat = TabSwitcherHUDView.tilePadding
		let footerGap: CGFloat = TabSwitcherHUDView.thumbnailFooterSpacing
		let footerHeight: CGFloat = TabSwitcherHUDView.footerHeight

		let idealTileWidth: CGFloat = TabSwitcherHUDView.tileWidth
		let availableWidth = max(220, containerWidth - 48)
		let idealPanelWidth = hPad * 2 + CGFloat(count) * idealTileWidth + CGFloat(max(0, count - 1)) * spacing

		let resolvedTileWidth: CGFloat
		if containerWidth > 0 && idealPanelWidth > availableWidth {
			let usableForTiles = max(80, availableWidth - hPad * 2 - CGFloat(max(0, count - 1)) * spacing)
			resolvedTileWidth = max(84, floor(usableForTiles / CGFloat(count)))
		} else {
			resolvedTileWidth = idealTileWidth
		}

		let thumbWidth = max(60, resolvedTileWidth - tilePad * 2)
		let thumbHeight = (thumbWidth / TabSwitcherHUDView.thumbnailAspectRatio).rounded()
		let resolvedTileHeight = tilePad + thumbHeight + footerGap + footerHeight + tilePad
		let panelWidth = hPad * 2 + CGFloat(count) * resolvedTileWidth + CGFloat(max(0, count - 1)) * spacing
		let panelHeight = vPad * 2 + resolvedTileHeight

		return TabSwitcherHUDMetrics(
			panelSize: NSSize(width: panelWidth, height: panelHeight),
			tileWidth: resolvedTileWidth,
			tileHeight: resolvedTileHeight,
			thumbnailWidth: thumbWidth,
			thumbnailHeight: thumbHeight,
			tilePadding: tilePad,
			tileSpacing: spacing,
			horizontalPadding: hPad,
			verticalPadding: vPad
		)
	}
}

final class TabSwitcherHUDViewModel: ObservableObject {
	@Published var items: [TabSwitcherItem] = []
	@Published var selectedIndex: Int = 0
	@Published var selectionGlideEnabled: Bool = false
	@Published var theme: SpaceTheme = .default
	@Published var colors: BrowserColors = BrowserColors(isDark: false)
	@Published var metrics: TabSwitcherHUDMetrics = .compute(itemCount: 2, containerWidth: 1280)

	var onHoverTile: ((Int) -> Void)?
	var onSelectTile: ((Int) -> Void)?
	var currentMouseLocation: () -> NSPoint = { NSEvent.mouseLocation }
	private var keyboardGuardMouseLocation: NSPoint?

	func recordKeyboardSelectionChange() {
		keyboardGuardMouseLocation = currentMouseLocation()
	}

	func handlePointerHover(at index: Int) {
		let location = currentMouseLocation()
		if let guarded = keyboardGuardMouseLocation {
			let dx = location.x - guarded.x
			let dy = location.y - guarded.y
			if (dx * dx + dy * dy) < 2.25 {
				return
			}
		}
		keyboardGuardMouseLocation = nil
		onHoverTile?(index)
	}

	var isDarkSurface: Bool {
		let appearance = NSAppearance(named: colors.isDark ? .darkAqua : .aqua)
		return BrowserAppearance.usesLightBezelInk(for: theme, effectiveAppearance: appearance)
	}

	var surfaceTintColor: Color {
		let dark = isDarkSurface
		let base: (r: Double, g: Double, b: Double) = dark
			? (0.145, 0.145, 0.158)
			: (0.968, 0.961, 0.961)
		let alpha = dark ? 0.86 : 0.88
		guard theme.style != .default, let primary = theme.colors.first else {
			return Color(.sRGB, red: base.r, green: base.g, blue: base.b, opacity: alpha)
		}
		let weight = dark ? 0.08 : 0.04
		let r = base.r * (1 - weight) + min(1, max(0, primary.red)) * weight
		let g = base.g * (1 - weight) + min(1, max(0, primary.green)) * weight
		let b = base.b * (1 - weight) + min(1, max(0, primary.blue)) * weight
		return Color(.sRGB, red: r, green: g, blue: b, opacity: alpha)
	}

	var borderColor: Color {
		isDarkSurface ? Color.white.opacity(0.16) : Color.black.opacity(0.22)
	}

	var selectionFillColor: Color {
		let dark = isDarkSurface
		guard theme.style != .default, let primary = theme.colors.first else {
			return dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
		}
		let tr = min(1, max(0, primary.red))
		let tg = min(1, max(0, primary.green))
		let tb = min(1, max(0, primary.blue))
		if dark {
			let base = 0.28
			let weight = 0.34
			return Color(
				.sRGB,
				red: base * (1 - weight) + tr * weight,
				green: base * (1 - weight) + tg * weight,
				blue: base * (1 - weight) + tb * weight,
				opacity: 0.90
			)
		}
		// Match original Arc's subtle space-tinted light selection highlight (~rgb(200, 206, 201) on sage).
		let base = 0.79
		let weight = 0.24
		return Color(
			.sRGB,
			red: base * (1 - weight) + tr * weight,
			green: base * (1 - weight) + tg * weight,
			blue: base * (1 - weight) + tb * weight,
			opacity: 0.94
		)
	}

	var primaryTextColor: Color {
		isDarkSurface ? Color.white.opacity(0.95) : Color.black.opacity(0.90)
	}

	var unselectedTextColor: Color {
		isDarkSurface ? Color.white.opacity(0.82) : Color.black.opacity(0.84)
	}

	var secondaryIconColor: Color {
		isDarkSurface ? Color.white.opacity(0.62) : Color.black.opacity(0.48)
	}
}

final class TabSwitcherHUDView: NSView {
	static let hudCornerRadius: CGFloat = 24
	static let hudHorizontalPadding: CGFloat = 16
	static let hudVerticalPadding: CGFloat = 16
	static let tileWidth: CGFloat = 180
	static let tileSpacing: CGFloat = 2
	static let tileCornerRadius: CGFloat = 8
	static let tilePadding: CGFloat = 12
	static let thumbnailAspectRatio: CGFloat = 1.5
	static let thumbnailCornerRadius: CGFloat = 6
	static let thumbnailFooterSpacing: CGFloat = 12
	static let footerHeight: CGFloat = 18
	static let faviconSize: CGFloat = 16
	static let footerIconTextSpacing: CGFloat = 6

	let model: TabSwitcherHUDViewModel
	private let panel = NSView()
	private let glass = NSVisualEffectView()
	private let content: NSHostingView<TabSwitcherHUDContent>
	private var trackingArea: NSTrackingArea?
	private var animationToken: UInt64 = 0
	private(set) var isDismissing = false

	private(set) var panelFrame: NSRect = .zero

	var onHoverTile: ((Int) -> Void)? {
		didSet { model.onHoverTile = onHoverTile }
	}
	var onSelectTile: ((Int) -> Void)? {
		didSet { model.onSelectTile = onSelectTile }
	}
	var onOutsideClick: (() -> Void)?

	override init(frame: NSRect) {
		let model = TabSwitcherHUDViewModel()
		self.model = model
		self.content = NSHostingView(rootView: TabSwitcherHUDContent(model: model))
		super.init(frame: frame)
		wantsLayer = true
		isHidden = true

		panel.wantsLayer = true
		panel.layer?.masksToBounds = false

		glass.material = .popover
		glass.blendingMode = .withinWindow
		glass.state = .active
		glass.maskImage = Self.panelMask
		glass.autoresizingMask = [.width, .height]
		panel.addSubview(glass)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		panel.addSubview(content)
		addSubview(panel)

		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func recordKeyboardSelectionChange() {
		model.recordKeyboardSelectionChange()
	}

	func tileFrame(at index: Int) -> NSRect? {
		guard !isHidden, model.items.indices.contains(index), panelFrame != .zero else { return nil }
		return model.metrics.tileFrame(at: index, in: panelFrame)
	}

	func tileIndex(at localPoint: NSPoint) -> Int? {
		guard !isHidden, panelFrame != .zero else { return nil }
		return model.metrics.tileIndex(at: localPoint, itemCount: model.items.count, in: panelFrame)
	}

	func update(items: [TabSwitcherItem], selectedIndex: Int, theme: SpaceTheme, visible: Bool) {
		let wasHidden = isHidden
		let wasDismissing = isDismissing
		model.theme = theme
		updateGlassAppearance()

		guard visible, !items.isEmpty else {
			animationToken &+= 1
			let expectedToken = animationToken
			let shouldAnimateOut = !wasHidden && !wasDismissing && ArcMotion.shouldAnimate(window: window)
			panelFrame = .zero
			if shouldAnimateOut, let panelLayer = panel.layer {
				isDismissing = true
				updateTrackingAreas()
				let endTransform = ArcMotion.anchoredTransform(
					bounds: panel.bounds,
					currentAnchor: panelLayer.anchorPoint,
					visualAnchor: .center,
					scale: 0.97,
					isGeometryFlipped: panelLayer.isGeometryFlipped
				)
				let currentTransform = panelLayer.presentation()?.transform ?? panelLayer.transform
				let currentOpacity = panelLayer.presentation()?.opacity ?? panelLayer.opacity
				CATransaction.begin()
				CATransaction.setCompletionBlock { [weak self] in
					guard let self, self.animationToken == expectedToken else { return }
					self.finishDismissImmediately()
				}
				panelLayer.removeAnimation(forKey: "hudTransform")
				panelLayer.removeAnimation(forKey: "hudOpacity")
				panelLayer.transform = endTransform
				panelLayer.opacity = 0.0
				panelLayer.add(
					ArcMotion.basicAnimation(
						keyPath: "transform",
						duration: 0.12,
						fromValue: NSValue(caTransform3D: currentTransform),
						toValue: NSValue(caTransform3D: endTransform),
						timingFunction: ArcMotion.dismissTimingFunction
					),
					forKey: "hudTransform"
				)
				panelLayer.add(
					ArcMotion.basicAnimation(
						keyPath: "opacity",
						duration: 0.11,
						fromValue: currentOpacity,
						toValue: Float(0.0),
						timingFunction: ArcMotion.dismissTimingFunction
					),
					forKey: "hudOpacity"
				)
				CATransaction.commit()
			} else {
				finishDismissImmediately()
				if !wasHidden {
					updateTrackingAreas()
				}
			}
			return
		}

		let isFreshReveal = wasHidden || wasDismissing
		let clampedIndex = min(max(0, selectedIndex), items.count - 1)
		if isFreshReveal {
			animationToken &+= 1
			isDismissing = false
			model.selectionGlideEnabled = false
		}

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		model.items = items
		model.selectedIndex = clampedIndex
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()
		CATransaction.commit()

		if isFreshReveal {
			window?.acceptsMouseMovedEvents = true
			updateTrackingAreas()
			animateEntrance(token: animationToken)
			let expectedToken = animationToken
			DispatchQueue.main.async { [weak self] in
				guard let self, self.animationToken == expectedToken, !self.isHidden, !self.isDismissing else { return }
				self.model.selectionGlideEnabled = true
			}
		} else if !model.selectionGlideEnabled {
			model.selectionGlideEnabled = true
		}
	}

	private func animateEntrance(token expectedToken: UInt64) {
		guard let panelLayer = panel.layer else { return }
		guard ArcMotion.shouldAnimate(window: window) else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			panelLayer.removeAnimation(forKey: "hudTransform")
			panelLayer.removeAnimation(forKey: "hudOpacity")
			panelLayer.transform = CATransform3DIdentity
			panelLayer.opacity = 1.0
			CATransaction.commit()
			return
		}

		let startTransform = ArcMotion.anchoredTransform(
			bounds: panel.bounds,
			currentAnchor: panelLayer.anchorPoint,
			visualAnchor: .center,
			scale: 0.96,
			isGeometryFlipped: panelLayer.isGeometryFlipped
		)
		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			guard let self, self.animationToken == expectedToken else { return }
		}
		panelLayer.removeAnimation(forKey: "hudTransform")
		panelLayer.removeAnimation(forKey: "hudOpacity")
		panelLayer.transform = CATransform3DIdentity
		panelLayer.opacity = 1.0
		panelLayer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.hudPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "hudTransform"
		)
		panelLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.12,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "hudOpacity"
		)
		CATransaction.commit()
	}

	private func finishDismissImmediately() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		panel.layer?.removeAnimation(forKey: "hudTransform")
		panel.layer?.removeAnimation(forKey: "hudOpacity")
		panel.layer?.transform = CATransform3DIdentity
		panel.layer?.opacity = 1.0
		isDismissing = false
		if !isHidden {
			isHidden = true
		}
		if !model.items.isEmpty {
			model.items = []
		}
		model.selectedIndex = 0
		model.selectionGlideEnabled = false
		panelFrame = .zero
		CATransaction.commit()
	}

	func applyTheme(_ theme: SpaceTheme) {
		model.theme = theme
		updateGlassAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		updateGlassAppearance()
	}

	private func updateGlassAppearance() {
		let isDark = model.isDarkSurface
		let targetAppearance = BrowserAppearance.visualEffectAppearance(for: model.theme)
			?? NSAppearance(named: isDark ? .darkAqua : .aqua)
		if glass.appearance?.name != targetAppearance?.name {
			glass.appearance = targetAppearance
		}
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = isDark ? 0.50 : 0.22
		panel.layer?.shadowRadius = 28
		panel.layer?.shadowOffset = CGSize(width: 0, height: -10)
	}

	override func layout() {
		super.layout()
		guard !isHidden, !isDismissing, !model.items.isEmpty else {
			if !isDismissing {
				panelFrame = .zero
			}
			return
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }

		let metrics = TabSwitcherHUDMetrics.compute(
			itemCount: model.items.count,
			containerWidth: bounds.width
		)
		if model.metrics != metrics {
			model.metrics = metrics
		}

		let width = metrics.panelSize.width
		let height = metrics.panelSize.height
		let x = ((bounds.width - width) * 0.5).rounded()
		let y = ((bounds.height - height) * 0.5).rounded()
		panelFrame = NSRect(x: x, y: y, width: width, height: height)

		panel.frame = panelFrame
		glass.frame = panel.bounds
		panel.layer?.shadowPath = CGPath(
			roundedRect: panel.bounds,
			cornerWidth: Self.hudCornerRadius,
			cornerHeight: Self.hudCornerRadius,
			transform: nil
		)
		content.frame = panel.bounds
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		window?.acceptsMouseMovedEvents = true
		updateTrackingAreas()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea {
			removeTrackingArea(trackingArea)
			self.trackingArea = nil
		}
		guard !isHidden else { return }
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden, !isDismissing else { return nil }
		let localPoint = convert(point, from: superview)
		return bounds.contains(localPoint) ? self : nil
	}

	override func mouseDown(with event: NSEvent) {
		guard !isHidden, !isDismissing else { return }
		let localPoint = convert(event.locationInWindow, from: nil)
		if let index = tileIndex(at: localPoint) {
			onSelectTile?(index)
		} else if !panelFrame.contains(localPoint) {
			onOutsideClick?()
		}
	}

	override func mouseEntered(with event: NSEvent) {
		handlePointerMoved(locationInWindow: event.locationInWindow)
	}

	override func mouseMoved(with event: NSEvent) {
		handlePointerMoved(locationInWindow: event.locationInWindow)
	}

	func handlePointerMoved(locationInWindow: NSPoint) {
		guard !isHidden else { return }
		let localPoint = convert(locationInWindow, from: nil)
		guard let index = tileIndex(at: localPoint) else { return }
		model.handlePointerHover(at: index)
	}

	private static let panelMask: NSImage = {
		let r = TabSwitcherHUDView.hudCornerRadius
		let side = r * 2 + 4
		let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			NSColor.black.setFill()
			NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
			return true
		}
		let cap = r + 1
		image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
		image.resizingMode = .stretch
		return image
	}()
}

private struct TabSwitcherHUDContent: View {
	@ObservedObject var model: TabSwitcherHUDViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let metrics = model.metrics
		let outerShape = RoundedRectangle(cornerRadius: TabSwitcherHUDView.hudCornerRadius, style: .continuous)
		let tileShape = RoundedRectangle(cornerRadius: TabSwitcherHUDView.tileCornerRadius, style: .continuous)
		let clampedSelection = model.items.isEmpty ? 0 : min(max(0, model.selectedIndex), model.items.count - 1)
		let selectionOffsetX = CGFloat(clampedSelection) * (metrics.tileWidth + metrics.tileSpacing)
		let glideAnimation = model.selectionGlideEnabled
			? ArcMotion.swiftUIGlideSpring(reduceMotion: reduceMotion)
			: nil

		ZStack(alignment: .leading) {
			if !model.items.isEmpty {
				tileShape
					.fill(model.selectionFillColor)
					.frame(width: metrics.tileWidth, height: metrics.tileHeight)
					.offset(x: selectionOffsetX)
					.animation(glideAnimation, value: clampedSelection)
					.allowsHitTesting(false)
			}

			HStack(spacing: metrics.tileSpacing) {
				ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
					TabSwitcherTileView(
						item: item,
						isSelected: index == clampedSelection,
						model: model,
						metrics: metrics,
						reduceMotion: reduceMotion
					)
				}
			}
		}
		.padding(.horizontal, metrics.horizontalPadding)
		.padding(.vertical, metrics.verticalPadding)
		.frame(width: metrics.panelSize.width, height: metrics.panelSize.height)
		.background(outerShape.fill(model.surfaceTintColor))
		.overlay(outerShape.strokeBorder(model.borderColor, lineWidth: 1))
		.clipShape(outerShape)
	}
}

private struct TabSwitcherTileView: View {
	let item: TabSwitcherItem
	let isSelected: Bool
	@ObservedObject var model: TabSwitcherHUDViewModel
	let metrics: TabSwitcherHUDMetrics
	let reduceMotion: Bool

	var body: some View {
		let tileShape = RoundedRectangle(cornerRadius: TabSwitcherHUDView.tileCornerRadius, style: .continuous)

		VStack(alignment: .leading, spacing: TabSwitcherHUDView.thumbnailFooterSpacing) {
			TabSwitcherThumbnailView(
				item: item,
				isDark: model.isDarkSurface,
				size: CGSize(width: metrics.thumbnailWidth, height: metrics.thumbnailHeight)
			)

			HStack(spacing: TabSwitcherHUDView.footerIconTextSpacing) {
				footerFaviconView
				Text(displayTitle)
					.font(.system(size: 13, weight: isSelected ? .semibold : .medium))
					.foregroundColor(isSelected ? model.primaryTextColor : model.unselectedTextColor)
					.lineLimit(1)
					.truncationMode(.tail)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(width: metrics.thumbnailWidth, height: TabSwitcherHUDView.footerHeight, alignment: .leading)
			.animation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion), value: isSelected)
		}
		.padding(metrics.tilePadding)
		.frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .topLeading)
		.contentShape(tileShape)
	}

	private var displayTitle: String {
		let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty {
			return trimmed
		}
		if let host = URL(string: item.urlString)?.host, !host.isEmpty {
			return host
		}
		return "New Tab"
	}

	@ViewBuilder
	private var footerFaviconView: some View {
		if item.isSplit {
			let panes = Array(item.splitPanes.prefix(2))
			HStack(spacing: -4) {
				ForEach(Array(panes.enumerated()), id: \.element.itemID) { _, pane in
					miniFavicon(pane.favicon, size: 13)
						.background(
							Circle().fill(model.isDarkSurface ? Color(white: 0.18) : Color.white)
						)
				}
			}
			.frame(height: TabSwitcherHUDView.faviconSize)
		} else {
			miniFavicon(item.favicon, size: TabSwitcherHUDView.faviconSize)
		}
	}

	@ViewBuilder
	private func miniFavicon(_ image: NSImage?, size: CGFloat) -> some View {
		if let image {
			Image(nsImage: image)
				.resizable()
				.interpolation(.high)
				.aspectRatio(contentMode: .fit)
				.frame(width: size, height: size)
				.clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
		} else {
			Image(systemName: "globe")
				.font(.system(size: max(10, size - 3), weight: .medium))
				.foregroundColor(model.secondaryIconColor)
				.frame(width: size, height: size)
		}
	}
}

private struct TabSwitcherThumbnailView: View {
	let item: TabSwitcherItem
	let isDark: Bool
	let size: CGSize

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: TabSwitcherHUDView.thumbnailCornerRadius, style: .continuous)

		Group {
			if item.isSplit {
				splitPreviewContent
			} else {
				singlePaneContent(
					thumbnail: item.thumbnail,
					favicon: item.favicon,
					urlString: item.urlString,
					pageThemeColor: item.pageThemeColor,
					isSleeping: item.isSleeping,
					paneSize: size
				)
			}
		}
		.frame(width: size.width, height: size.height)
		.clipShape(shape)
		.overlay(
			shape.strokeBorder(
				isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
				lineWidth: 0.5
			)
		)
		.shadow(
			color: Color.black.opacity(isDark ? 0.36 : 0.14),
			radius: 4,
			x: 0,
			y: 2
		)
	}

	@ViewBuilder
	private var splitPreviewContent: some View {
		let panes = Array(item.splitPanes.prefix(3))
		let count = max(1, panes.count)
		let dividerColor = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
		if item.splitOrientation == .vertical {
			let paneHeight = max(1, (size.height - CGFloat(max(0, count - 1))) / CGFloat(count))
			let paneSize = CGSize(width: size.width, height: paneHeight)
			VStack(spacing: 1) {
				ForEach(panes, id: \.itemID) { pane in
					singlePaneContent(
						thumbnail: pane.thumbnail,
						favicon: pane.favicon,
						urlString: pane.urlString,
						pageThemeColor: pane.pageThemeColor,
						isSleeping: false,
						paneSize: paneSize
					)
				}
			}
			.background(dividerColor)
		} else {
			let paneWidth = max(1, (size.width - CGFloat(max(0, count - 1))) / CGFloat(count))
			let paneSize = CGSize(width: paneWidth, height: size.height)
			HStack(spacing: 1) {
				ForEach(panes, id: \.itemID) { pane in
					singlePaneContent(
						thumbnail: pane.thumbnail,
						favicon: pane.favicon,
						urlString: pane.urlString,
						pageThemeColor: pane.pageThemeColor,
						isSleeping: false,
						paneSize: paneSize
					)
				}
			}
			.background(dividerColor)
		}
	}

	@ViewBuilder
	private func singlePaneContent(
		thumbnail: NSImage?,
		favicon: NSImage?,
		urlString: String,
		pageThemeColor: NSColor?,
		isSleeping: Bool,
		paneSize: CGSize
	) -> some View {
		if let thumbnail {
			Image(nsImage: thumbnail)
				.resizable()
				.interpolation(.high)
				.aspectRatio(contentMode: .fill)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
				.clipped()
		} else {
			placeholderCard(
				favicon: favicon,
				urlString: urlString,
				pageThemeColor: pageThemeColor,
				isSleeping: isSleeping,
				paneSize: paneSize
			)
		}
	}

	private func placeholderCard(
		favicon: NSImage?,
		urlString: String,
		pageThemeColor: NSColor?,
		isSleeping: Bool,
		paneSize: CGSize
	) -> some View {
		let cardFill: Color = {
			if let pageThemeColor {
				let srgb = BrowserAppearance.resolveSRGB(pageThemeColor)
				var r: CGFloat = 0
				var g: CGFloat = 0
				var b: CGFloat = 0
				var a: CGFloat = 1
				srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
				let base: CGFloat = isDark ? 0.14 : 0.985
				let weight: CGFloat = isDark ? 0.25 : 0.14
				return Color(
					.sRGB,
					red: Double(base * (1 - weight) + r * weight),
					green: Double(base * (1 - weight) + g * weight),
					blue: Double(base * (1 - weight) + b * weight),
					opacity: 1.0
				)
			}
			return isDark
				? Color(.sRGB, red: 0.145, green: 0.148, blue: 0.165, opacity: 1.0)
				: Color(.sRGB, red: 0.992, green: 0.992, blue: 0.995, opacity: 1.0)
		}()

		let hostText: String? = {
			guard let host = URL(string: urlString)?.host, !host.isEmpty else { return nil }
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}()

		let layout = TabSwitcherHUDMetrics.placeholderLayout(for: paneSize)

		return ZStack {
			cardFill
			VStack(spacing: layout.verticalSpacing) {
				ZStack {
					RoundedRectangle(cornerRadius: layout.badgeCornerRadius, style: .continuous)
						.fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
						.frame(width: layout.badgeSize, height: layout.badgeSize)
					if let favicon {
						Image(nsImage: favicon)
							.resizable()
							.interpolation(.high)
							.aspectRatio(contentMode: .fit)
							.frame(width: layout.iconSize, height: layout.iconSize)
							.clipShape(RoundedRectangle(cornerRadius: max(2, layout.badgeCornerRadius * 0.5), style: .continuous))
							.opacity(isSleeping ? 0.65 : 1.0)
					} else {
						Image(systemName: "globe")
							.font(.system(size: layout.globeFontSize, weight: .regular))
							.foregroundColor(isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.35))
					}
				}
				if layout.showsHostLabel, let hostText {
					Text(hostText)
						.font(.system(size: 10, weight: .medium))
						.foregroundColor(isDark ? Color.white.opacity(0.48) : Color.black.opacity(0.42))
						.lineLimit(1)
						.truncationMode(.middle)
						.padding(.horizontal, layout.hostHorizontalPadding)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
	}
}
