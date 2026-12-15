import AppKit
import SwiftUI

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
		switch theme.appearance?.lowercased() {
		case "dark":
			return true
		case "light":
			return false
		default:
			return colors.isDark
		}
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
		addSubview(panel)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		addSubview(content)

		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func update(items: [TabSwitcherItem], selectedIndex: Int, theme: SpaceTheme, visible: Bool) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }

		model.theme = theme
		updateGlassAppearance()

		guard visible, !items.isEmpty else {
			if !isHidden {
				isHidden = true
			}
			if !model.items.isEmpty {
				model.items = []
			}
			model.selectedIndex = 0
			panelFrame = .zero
			return
		}

		let clampedIndex = min(max(0, selectedIndex), items.count - 1)
		let didChangeItemsOrSelection = (model.items != items || model.selectedIndex != clampedIndex || isHidden)
		model.items = items
		model.selectedIndex = clampedIndex
		if didChangeItemsOrSelection {
			model.recordKeyboardSelectionChange()
		}
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()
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
		let targetAppearance = BrowserAppearance.visualEffectAppearance(for: model.theme)
		if glass.appearance?.name != targetAppearance?.name {
			glass.appearance = targetAppearance
		}
		let isDark = model.isDarkSurface
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = isDark ? 0.50 : 0.22
		panel.layer?.shadowRadius = 28
		panel.layer?.shadowOffset = CGSize(width: 0, height: -10)
	}

	override func layout() {
		super.layout()
		guard !isHidden, !model.items.isEmpty else {
			panelFrame = .zero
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
		content.frame = panelFrame
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		let localPoint = convert(point, from: superview)
		if !panelFrame.contains(localPoint) {
			return self
		}
		return super.hitTest(point)
	}

	override func mouseDown(with event: NSEvent) {
		let localPoint = convert(event.locationInWindow, from: nil)
		if !panelFrame.contains(localPoint) {
			onOutsideClick?()
		}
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

	var body: some View {
		let metrics = model.metrics
		let outerShape = RoundedRectangle(cornerRadius: TabSwitcherHUDView.hudCornerRadius, style: .continuous)

		HStack(spacing: metrics.tileSpacing) {
			ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
				TabSwitcherTileView(
					item: item,
					isSelected: index == model.selectedIndex,
					model: model,
					metrics: metrics,
					onHover: { model.handlePointerHover(at: index) },
					onSelect: { model.onSelectTile?(index) }
				)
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
	let onHover: () -> Void
	let onSelect: () -> Void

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
		}
		.padding(metrics.tilePadding)
		.frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .topLeading)
		.background(
			tileShape.fill(isSelected ? model.selectionFillColor : Color.clear)
		)
		.contentShape(tileShape)
		.onHover { hovering in
			if hovering {
				onHover()
			}
		}
		.onTapGesture {
			onSelect()
		}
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
					isSleeping: item.isSleeping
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
		let dividerColor = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
		if item.splitOrientation == .vertical {
			VStack(spacing: 1) {
				ForEach(panes, id: \.itemID) { pane in
					singlePaneContent(
						thumbnail: pane.thumbnail,
						favicon: pane.favicon,
						urlString: pane.urlString,
						pageThemeColor: pane.pageThemeColor,
						isSleeping: false
					)
				}
			}
			.background(dividerColor)
		} else {
			HStack(spacing: 1) {
				ForEach(panes, id: \.itemID) { pane in
					singlePaneContent(
						thumbnail: pane.thumbnail,
						favicon: pane.favicon,
						urlString: pane.urlString,
						pageThemeColor: pane.pageThemeColor,
						isSleeping: false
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
		isSleeping: Bool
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
				isSleeping: isSleeping
			)
		}
	}

	private func placeholderCard(
		favicon: NSImage?,
		urlString: String,
		pageThemeColor: NSColor?,
		isSleeping: Bool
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

		return ZStack {
			cardFill
			VStack(spacing: 6) {
				ZStack {
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
						.frame(width: 34, height: 34)
					if let favicon {
						Image(nsImage: favicon)
							.resizable()
							.interpolation(.high)
							.aspectRatio(contentMode: .fit)
							.frame(width: 20, height: 20)
							.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
							.opacity(isSleeping ? 0.65 : 1.0)
					} else {
						Image(systemName: "globe")
							.font(.system(size: 15, weight: .regular))
							.foregroundColor(isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.35))
					}
				}
				if let hostText {
					Text(hostText)
						.font(.system(size: 10, weight: .medium))
						.foregroundColor(isDark ? Color.white.opacity(0.48) : Color.black.opacity(0.42))
						.lineLimit(1)
						.truncationMode(.middle)
						.padding(.horizontal, 10)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}
