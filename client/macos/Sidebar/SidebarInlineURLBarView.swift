import AppKit
import Combine
import SwiftUI

struct FocusSpaceSuggestionPayload: Equatable {
	let spaceName: String
	let iconName: String
	let swatchHex: String?
}

struct InlineURLBarSelectionStyle: Equatable {
	let rowFill: NSColor
	let rowText: NSColor
	let arrowChipTint: NSColor
	let hoverFill: NSColor
	let inputSelectionFill: NSColor
	let inputSelectionText: NSColor
	let surfaceFill: NSColor
	let borderColor: NSColor
}

final class InlineURLBarHoverState: ObservableObject {
	@Published var hoveredIndex: Int?
}

final class SidebarInlineURLBarView: NSView {
	weak var delegate: CommandBarDelegate?
	var onPresentationChanged: ((Bool) -> Void)?
	var onOutsideMouseDown: ((NSPoint) -> Void)?
	static let panelRadius: CGFloat = 14
	static let panelBorderWidth: CGFloat = 1
	static let compactEmptyWidth: CGFloat = 340
	static let preferredWidth: CGFloat = 700
	private var visibilityAnimationToken: UInt64 = 0
	static let inputRowHeight: CGFloat = 46
	static let inputTopPadding: CGFloat = 4
	static let suggestionRowHeight: CGFloat = 44
	static let suggestionRowOuterHeight: CGFloat = 46
	static let listHorizontalPadding: CGFloat = 10
	static let listTopPadding: CGFloat = 6
	static let listBottomPadding: CGFloat = 10
	static let rowHorizontalPadding: CGFloat = 10
	static let rowCornerRadius: CGFloat = 10
	static let faviconBadgeSize: CGFloat = 28
	static let faviconBadgeCornerRadius: CGFloat = 7
	static let faviconImageSize: CGFloat = 18
	static let inputLeadingPadding: CGFloat = 20
	static let inputTrailingPadding: CGFloat = 16
	static let inputIconSize: CGFloat = 17
	static let inputFontSize: CGFloat = 14
	static let suggestionFontSize: CGFloat = 14
	static let focusSpaceKeyPrefix = "focus-space:"

	let model: CommandBarViewModel
	let hoverState = InlineURLBarHoverState()
	private let content: NSHostingView<SidebarInlineURLBarContent>
	private let panel = NSView()
	let glass = NSVisualEffectView()
	private let tintView = NSView()
	let panelContent = NSView()
	private weak var inputField: NSTextField?
	private var anchorRect: NSRect?
	private(set) var panelFrame = NSRect.zero
	private var lastAnimatedWidth: CGFloat?
	private var isPerformingInitialShowLayout = false
	private var inlineSuffixCancellable: AnyCancellable?

	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }
	var hoveredSuggestionIndex: Int? { hoverState.hoveredIndex }

	func setHoveredSuggestionIndex(_ index: Int?) {
		if let index, model.snapshot.suggestions.indices.contains(index) {
			if hoverState.hoveredIndex != index {
				hoverState.hoveredIndex = index
			}
		} else if hoverState.hoveredIndex != nil {
			hoverState.hoveredIndex = nil
		}
	}

	static func encodeFocusSpacePayload(_ space: SpaceRecord) -> String {
		let safeIcon = space.iconName.replacingOccurrences(of: "|", with: "")
		let hex: String
		if space.theme.style != .default, let first = space.theme.colors.first {
			let r = Int(round(min(1, max(0, first.red)) * 255))
			let g = Int(round(min(1, max(0, first.green)) * 255))
			let b = Int(round(min(1, max(0, first.blue)) * 255))
			hex = String(format: "#%02X%02X%02X", r, g, b)
		} else {
			hex = ""
		}
		return "\(focusSpaceKeyPrefix)\(safeIcon)|\(hex)|\(space.name)"
	}

	static func decodeFocusSpacePayload(from faviconKey: String?) -> FocusSpaceSuggestionPayload? {
		guard let faviconKey, faviconKey.hasPrefix(focusSpaceKeyPrefix) else { return nil }
		let body = String(faviconKey.dropFirst(focusSpaceKeyPrefix.count))
		let parts = body.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
		guard parts.count == 3 else { return nil }
		let iconName = String(parts[0])
		let hex = parts[1].isEmpty ? nil : String(parts[1])
		let spaceName = String(parts[2])
		guard !spaceName.isEmpty else { return nil }
		return FocusSpaceSuggestionPayload(spaceName: spaceName, iconName: iconName, swatchHex: hex)
	}

	static func selectionStyle(for theme: SpaceTheme, isDark: Bool) -> InlineURLBarSelectionStyle {
		let colors = BrowserColors(isDark: isDark)
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		let hasTheme = theme.style != .default && clampedIntensity > 0.01
		let rep = hasTheme ? BrowserAppearance.representativeThemeRGB(for: theme) : nil

		let hoverFill = isDark
			? NSColor(white: 1.0, alpha: 0.065)
			: NSColor(white: 0.0, alpha: 0.055)
		let borderColor = isDark
			? NSColor(white: 1.0, alpha: 0.16)
			: NSColor(white: 0.0, alpha: 0.12)

		guard let rep else {
			if isDark {
				return InlineURLBarSelectionStyle(
					rowFill: NSColor(srgbRed: 0.43, green: 0.43, blue: 0.45, alpha: 0.88),
					rowText: NSColor(white: 0.98, alpha: 1.0),
					arrowChipTint: NSColor(white: 0.34, alpha: 1.0),
					hoverFill: hoverFill,
					inputSelectionFill: NSColor(srgbRed: 0.46, green: 0.46, blue: 0.49, alpha: 0.82),
					inputSelectionText: NSColor(white: 0.98, alpha: 1.0),
					surfaceFill: colors.inlineURLSurface,
					borderColor: borderColor
				)
			}
			return InlineURLBarSelectionStyle(
				rowFill: NSColor(srgbRed: 0.56, green: 0.57, blue: 0.60, alpha: 0.88),
				rowText: NSColor(white: 0.99, alpha: 1.0),
				arrowChipTint: NSColor(white: 0.34, alpha: 1.0),
				hoverFill: hoverFill,
				inputSelectionFill: NSColor(srgbRed: 0.78, green: 0.79, blue: 0.82, alpha: 0.80),
				inputSelectionText: NSColor(white: 0.10, alpha: 1.0),
				surfaceFill: colors.inlineURLSurface,
				borderColor: borderColor
			)
		}

		let hsl = BrowserAppearance.rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
		let isChromatic = hsl.saturation >= 0.04

		if isDark {
			// Subtle, low-saturation Space-tinted dark selection pill (matches Arc dark screenshots).
			let sat = isChromatic ? min(0.24, max(0.08, hsl.saturation * 0.36)) * clampedIntensity : 0.0
			let lightness = 0.40 + 0.04 * min(1.0, max(0.0, hsl.lightness))
			let rowFill = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: sat,
				lightness: lightness,
				alpha: 0.88
			)
			let arrowTint = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: min(0.32, sat * 1.25),
				lightness: 0.32,
				alpha: 1.0
			)
			let inputFill = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: sat,
				lightness: min(0.48, lightness + 0.05),
				alpha: 0.82
			)
			let surfaceTint = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: min(0.10, sat * 0.45),
				lightness: 0.145,
				alpha: 0.80
			)
			return InlineURLBarSelectionStyle(
				rowFill: rowFill,
				rowText: NSColor(white: 0.98, alpha: 1.0),
				arrowChipTint: arrowTint,
				hoverFill: hoverFill,
				inputSelectionFill: inputFill,
				inputSelectionText: NSColor(white: 0.98, alpha: 1.0),
				surfaceFill: surfaceTint,
				borderColor: borderColor
			)
		}

		// Soft, low-saturation Space-tinted light selection pill (matches Arc light sage video).
		let sat = isChromatic ? min(0.22, max(0.08, hsl.saturation * 0.42)) * clampedIntensity : 0.0
		let rowLightness = 0.54 + 0.04 * min(1.0, max(0.0, hsl.lightness))
		let rowFill = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: sat,
			lightness: rowLightness,
			alpha: 0.88
		)
		let arrowTint = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: min(0.36, sat * 1.35),
			lightness: 0.36,
			alpha: 1.0
		)
		let inputFill = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: min(0.24, sat * 1.05),
			lightness: 0.77,
			alpha: 0.78
		)
		let surfaceTint = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: min(0.12, sat * 0.55),
			lightness: 0.965,
			alpha: 0.84
		)
		return InlineURLBarSelectionStyle(
			rowFill: rowFill,
			rowText: NSColor(white: 0.99, alpha: 1.0),
			arrowChipTint: arrowTint,
			hoverFill: hoverFill,
			inputSelectionFill: inputFill,
			inputSelectionText: NSColor(white: 0.10, alpha: 1.0),
			surfaceFill: surfaceTint,
			borderColor: borderColor
		)
	}

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarInlineURLBarContent(model: model, hoverState: hoverState))
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		isHidden = true

		panel.wantsLayer = true
		if #available(macOS 14.0, *) {
			panel.clipsToBounds = false
		}
		panel.layer?.masksToBounds = false
		addSubview(panel)

		panelContent.wantsLayer = true
		panelContent.layer?.masksToBounds = true
		panelContent.layer?.cornerRadius = Self.panelRadius
		panelContent.layer?.cornerCurve = .continuous
		panelContent.layer?.borderWidth = Self.panelBorderWidth
		panel.addSubview(panelContent)

		glass.material = .hudWindow
		glass.blendingMode = .withinWindow
		glass.state = .active
		glass.autoresizingMask = [.width, .height]
		panelContent.addSubview(glass)

		tintView.wantsLayer = true
		tintView.autoresizingMask = [.width, .height]
		panelContent.addSubview(tintView)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		panelContent.addSubview(content)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.text, newTab: self.model.newTab)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		inlineSuffixCancellable = model.$inlineCompletionSuffix
			.dropFirst()
			.sink { [weak self] _ in
				guard let self, !self.isHidden else { return }
				self.needsLayout = true
				self.layoutSubtreeIfNeeded()
			}
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet {
			if isHidden {
				model.isPresented = false
				hoverState.hoveredIndex = nil
				lastAnimatedWidth = nil
			}
			if oldValue != isHidden {
				onPresentationChanged?(!isHidden)
			}
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateSuggestions(
		_ values: [CommandBarSuggestion],
		selectedIndex: Int = 0,
		preserveExplicitSelection: Bool = true
	) {
		model.update(values, selected: selectedIndex, preserveExplicitSelection: preserveExplicitSelection)
		if let hovered = hoverState.hoveredIndex, !values.indices.contains(hovered) {
			hoverState.hoveredIndex = nil
		}
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	func markSuggestionsPending() { model.markPending() }

	func setFavicon(_ image: NSImage?, for key: String) { model.setFavicon(image, for: key) }

	private func textChanged(_ value: String) {
		let text = value as NSString
		let editor = window?.firstResponder as? NSTextView
		let cursor = min(editor?.selectedRange().location ?? text.length, text.length)
		needsLayout = true
		layoutSubtreeIfNeeded()
		delegate?.commandBarChanged(value, cursorUTF8: text.substring(to: cursor).utf8.count)
	}

	func applyTheme(_ theme: SpaceTheme) {
		if model.activeTheme != theme {
			model.activeTheme = theme
		}
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: model.activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		let style = Self.selectionStyle(for: model.activeTheme, isDark: isDark)
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if panelContent.appearance?.name != targetAppearance?.name {
			panelContent.appearance = targetAppearance
		}
		if glass.appearance?.name != targetAppearance?.name {
			glass.appearance = targetAppearance
		}
		if tintView.appearance?.name != targetAppearance?.name {
			tintView.appearance = targetAppearance
		}
		if content.appearance?.name != targetAppearance?.name {
			content.appearance = targetAppearance
		}
		panelContent.layer?.backgroundColor = NSColor.clear.cgColor
		tintView.layer?.backgroundColor = style.surfaceFill.cgColor
		panelContent.layer?.borderColor = style.borderColor.cgColor
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.commandShadowOpacity
		panel.layer?.shadowRadius = 24
		panel.layer?.shadowOffset = CGSize(width: 0, height: -8)
	}

	static func resolvedPanelWidth(
		forQueryText queryText: String,
		inlineCompletionSuffix: String = "",
		anchorRect: NSRect?,
		containerWidth: CGFloat
	) -> CGFloat {
		let anchorX = max(8, anchorRect?.minX ?? 8)
		let maxAvailable = max(240, containerWidth - anchorX - 16)
		let sidebarContextWidth = (anchorRect?.width ?? 264) + 76
		let compactWidth = min(max(280, sidebarContextWidth), 360)

		let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return min(compactWidth, maxAvailable)
		}

		// Full URLs with an explicit scheme (such as editing the current tab URL) expand to preferred editing width.
		if trimmed.contains("://") {
			return min(preferredWidth, maxAvailable)
		}

		// Keep short typed queries and short domains compact (aligned to sidebar), expanding smoothly
		// only once the edited text (+ inline completion) approaches the compact input text budget.
		let displayed = trimmed + inlineCompletionSuffix
		let font = NSFont.systemFont(ofSize: inputFontSize, weight: .medium)
		let measuredTextWidth = ceil((displayed as NSString).size(withAttributes: [.font: font]).width)
		let chromeHorizontalOverhead = inputLeadingPadding + faviconBadgeSize + 8 + inputTrailingPadding + 24
		let compactTextBudget = max(120, compactWidth - chromeHorizontalOverhead)
		if measuredTextWidth <= compactTextBudget {
			return min(compactWidth, maxAvailable)
		}
		let expandedWidth = min(preferredWidth, max(compactWidth, ceil(measuredTextWidth + chromeHorizontalOverhead + 24)))
		return min(expandedWidth, maxAvailable)
	}

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let anchorTopY = min(size.height - 12, anchorRect?.maxY ?? max(48, size.height - 48))
		let availableListHeight = anchorTopY
			- Self.inputTopPadding
			- Self.inputRowHeight
			- Self.listTopPadding
			- Self.listBottomPadding
			- 12
		return min(
			CGFloat(model.snapshot.suggestions.count) * Self.suggestionRowOuterHeight,
			max(0, availableListHeight)
		)
	}

	private func syncListHeight() {
		let listHeight = computedListHeight(for: bounds.size)
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		syncListHeight()
	}

	override func layout() {
		super.layout()
		let anchorX = max(8, anchorRect?.minX ?? 8)
		let anchorTopY = min(bounds.height - 12, anchorRect?.maxY ?? max(48, bounds.height - 48))
		let width = Self.resolvedPanelWidth(
			forQueryText: model.text,
			inlineCompletionSuffix: model.inlineCompletionSuffix,
			anchorRect: anchorRect,
			containerWidth: bounds.width
		)
		let listHeight = computedListHeight(for: bounds.size)
		let height = model.snapshot.suggestions.isEmpty
			? (Self.inputTopPadding + Self.inputRowHeight + Self.inputTopPadding)
			: (Self.inputTopPadding + Self.inputRowHeight + Self.listTopPadding + listHeight + Self.listBottomPadding)
		let nextFrame = NSRect(x: anchorX, y: max(12, anchorTopY - height), width: width, height: height)
		let previousWidth = lastAnimatedWidth
		let shouldAnimateWidth = !isPerformingInitialShowLayout
			&& !isHidden
			&& previousWidth != nil
			&& abs((previousWidth ?? width) - width) > 1.0
			&& window?.isVisible == true
			&& NSApp?.activationPolicy() != .prohibited
			&& !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

		panelFrame = nextFrame
		lastAnimatedWidth = width

		if shouldAnimateWidth {
			NSAnimationContext.runAnimationGroup { context in
				context.duration = 0.16
				context.timingFunction = CAMediaTimingFunction(name: .easeOut)
				context.allowsImplicitAnimation = true
				panel.animator().frame = nextFrame
				panelContent.animator().frame = NSRect(origin: .zero, size: nextFrame.size)
				glass.animator().frame = NSRect(origin: .zero, size: nextFrame.size)
				tintView.animator().frame = NSRect(origin: .zero, size: nextFrame.size)
				content.animator().frame = NSRect(origin: .zero, size: nextFrame.size)
			}
			panel.layer?.shadowPath = CGPath(
				roundedRect: NSRect(origin: .zero, size: nextFrame.size),
				cornerWidth: Self.panelRadius,
				cornerHeight: Self.panelRadius,
				transform: nil
			)
		} else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			defer { CATransaction.commit() }
			panel.frame = nextFrame
			panelContent.frame = panel.bounds
			glass.frame = panelContent.bounds
			tintView.frame = panelContent.bounds
			content.frame = panelContent.bounds
			panel.layer?.shadowPath = CGPath(
				roundedRect: panel.bounds,
				cornerWidth: Self.panelRadius,
				cornerHeight: Self.panelRadius,
				transform: nil
			)
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		if !panelFrame.contains(convert(point, from: superview)) { return self }
		return super.hitTest(point)
	}

	override func mouseDown(with event: NSEvent) {
		if !panelFrame.contains(convert(event.locationInWindow, from: nil)) {
			onOutsideMouseDown?(event.locationInWindow)
			dismiss()
		}
	}

	func show(
		value: String,
		favicon: NSImage? = nil,
		theme: SpaceTheme = .default,
		anchorRect: NSRect? = nil,
		newTab: Bool = false
	) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		isPerformingInitialShowLayout = true
		self.anchorRect = anchorRect
		hoverState.hoveredIndex = nil
		lastAnimatedWidth = nil
		isHidden = false
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		updateAppearance()
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
		isPerformingInitialShowLayout = false
		CATransaction.commit()
		animatePanelPresentation(visible: true)
		focusInput(initialValue: value)
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
	}

	private func animatePanelPresentation(visible: Bool, completion: (() -> Void)? = nil) {
		visibilityAnimationToken &+= 1
		let expectedToken = visibilityAnimationToken
		guard let layer = panel.layer else {
			completion?()
			return
		}
		guard ArcMotion.shouldAnimate(window: window) else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "inlineURLBarOpacity")
			layer.removeAnimation(forKey: "inlineURLBarTransform")
			layer.opacity = visible ? 1.0 : 0.0
			layer.transform = CATransform3DIdentity
			CATransaction.commit()
			completion?()
			return
		}
		let startTransform = ArcMotion.anchoredTransform(
			bounds: panel.bounds,
			currentAnchor: layer.anchorPoint,
			visualAnchor: .topLeading,
			scale: 0.97,
			visualOffset: CGSize(width: 0, height: -4),
			isGeometryFlipped: layer.isGeometryFlipped
		)
		CATransaction.begin()
		if let completion {
			CATransaction.setCompletionBlock { [weak self] in
				guard let self, self.visibilityAnimationToken == expectedToken else { return }
				completion()
			}
		}
		layer.removeAnimation(forKey: "inlineURLBarOpacity")
		layer.removeAnimation(forKey: "inlineURLBarTransform")
		if visible {
			layer.opacity = 1.0
			layer.transform = CATransform3DIdentity
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.14,
					fromValue: Float(0.0),
					toValue: Float(1.0),
					timingFunction: ArcMotion.fadeInTimingFunction
				),
				forKey: "inlineURLBarOpacity"
			)
			layer.add(
				ArcMotion.springAnimation(
					keyPath: "transform",
					spec: ArcMotion.overlayPopIn,
					fromValue: NSValue(caTransform3D: startTransform),
					toValue: NSValue(caTransform3D: CATransform3DIdentity)
				),
				forKey: "inlineURLBarTransform"
			)
		} else {
			let endTransform = ArcMotion.anchoredTransform(
				bounds: panel.bounds,
				currentAnchor: layer.anchorPoint,
				visualAnchor: .topLeading,
				scale: 0.98,
				visualOffset: CGSize(width: 0, height: -3),
				isGeometryFlipped: layer.isGeometryFlipped
			)
			layer.opacity = 0.0
			layer.transform = endTransform
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: 0.11,
					fromValue: layer.presentation()?.opacity ?? Float(1.0),
					toValue: Float(0.0),
					timingFunction: ArcMotion.dismissTimingFunction
				),
				forKey: "inlineURLBarOpacity"
			)
			layer.add(
				ArcMotion.basicAnimation(
					keyPath: "transform",
					duration: 0.11,
					fromValue: NSValue(caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity),
					toValue: NSValue(caTransform3D: endTransform),
					timingFunction: ArcMotion.dismissTimingFunction
				),
				forKey: "inlineURLBarTransform"
			)
		}
		CATransaction.commit()
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		let style = Self.selectionStyle(for: model.activeTheme, isDark: model.colors.isDark)
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			_ = CommandBarInputField.focus(
				field,
				textColor: model.colors.commandText,
				selectionFillColor: style.inputSelectionFill,
				selectionTextColor: style.inputSelectionText,
				selectAll: shouldSelectAll
			)
		}
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      !self.isHidden,
			      self.model.isPresented,
			      self.model.presentationID == expectedPresentationID,
			      let field = self.inputField else { return }
			let allowSelectAll = shouldSelectAll && field.stringValue == initialValue
			let resolvedStyle = Self.selectionStyle(for: self.model.activeTheme, isDark: self.model.colors.isDark)
			_ = CommandBarInputField.focus(
				field,
				textColor: self.model.colors.commandText,
				selectionFillColor: resolvedStyle.inputSelectionFill,
				selectionTextColor: resolvedStyle.inputSelectionText,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		hoverState.hoveredIndex = nil
		delegate?.commandBarDismiss()
		guard ArcMotion.shouldAnimate(window: window), !isHidden else {
			animatePanelPresentation(visible: false)
			isHidden = true
			return
		}
		animatePanelPresentation(visible: false) { [weak self] in
			guard let self else { return }
			self.isHidden = true
			if let layer = self.panel.layer {
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				layer.opacity = 1.0
				layer.transform = CATransform3DIdentity
				CATransaction.commit()
			}
		}
	}

	func hideSilently() {
		visibilityAnimationToken &+= 1
		hoverState.hoveredIndex = nil
		if let layer = panel.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.removeAnimation(forKey: "inlineURLBarOpacity")
			layer.removeAnimation(forKey: "inlineURLBarTransform")
			layer.opacity = 1.0
			layer.transform = CATransform3DIdentity
			CATransaction.commit()
		}
		isHidden = true
		model.reset()
	}

	static func disambiguatedDetail(at index: Int, in suggestions: [CommandBarSuggestion]) -> String? {
		guard suggestions.indices.contains(index) else { return nil }
		let candidate = suggestions[index]
		switch candidate.kind {
		case .search:
			return nil
		case .extensionOmnibox(let extensionName):
			if !candidate.detail.isEmpty {
				return candidate.detail
			}
			return extensionName.isEmpty ? nil : extensionName
		case .archive:
			return candidate.detail.isEmpty ? nil : candidate.detail
		case .web, .switchToTab:
			let normalizedTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !normalizedTitle.isEmpty, !candidate.detail.isEmpty else { return nil }
			let hasDuplicateTitleWithDifferentDetail = suggestions.enumerated().contains { otherIndex, other in
				otherIndex != index
					&& other.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTitle
					&& other.detail != candidate.detail
			}
			return hasDuplicateTitleWithDifferentDetail ? candidate.detail : nil
		case .action:
			return nil
		}
	}
}

private struct SidebarInlineURLBarContent: View {
	@ObservedObject var model: CommandBarViewModel
	@ObservedObject var hoverState: InlineURLBarHoverState

	private var colors: BrowserColors { model.colors }

	private var selectionStyle: InlineURLBarSelectionStyle {
		SidebarInlineURLBarView.selectionStyle(for: model.activeTheme, isDark: colors.isDark)
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				Group {
					switch model.resolvedLeadingIcon {
					case .favicon(let favicon):
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: SidebarInlineURLBarView.inputIconSize, height: SidebarInlineURLBarView.inputIconSize)
							.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
					case .symbol(let symbolName):
						Image(systemName: symbolName)
							.font(.system(size: 13.5, weight: .regular))
							.foregroundColor(Color(nsColor: colors.secondaryText))
					}
				}
				.frame(width: SidebarInlineURLBarView.faviconBadgeSize, height: SidebarInlineURLBarView.faviconBadgeSize)
				.accessibilityHidden(true)

				CommandBarInputField(
					text: $model.text,
					inlineCompletionSuffix: model.inlineCompletionSuffix,
					placeholder: "Search or Enter URL...",
					font: .systemFont(ofSize: SidebarInlineURLBarView.inputFontSize, weight: .medium),
					textColor: colors.commandText,
					selectionFillColor: selectionStyle.inputSelectionFill,
					selectionTextColor: selectionStyle.inputSelectionText,
					presentationID: model.presentationID,
					isPresented: model.isPresented,
					onTextChanged: { value in model.textChanged(value) },
					onTextChangedWithDeletion: { value, isDeleting in model.textChanged(value, isDeleting: isDeleting) },
					onCommitInlineCompletion: { model.commitInlineCompletionIfPresent() },
					onClearInlineCompletion: { model.clearInlineCompletion() },
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submit() },
					onCancel: { model.onDismiss?() },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(minHeight: 19, maxHeight: 22)
			}
			.padding(.leading, SidebarInlineURLBarView.inputLeadingPadding)
			.padding(.trailing, SidebarInlineURLBarView.inputTrailingPadding)
			.frame(height: SidebarInlineURLBarView.inputRowHeight)
			.padding(.top, SidebarInlineURLBarView.inputTopPadding)

			if !model.snapshot.suggestions.isEmpty {
				ScrollViewReader { proxy in
					ScrollView(.vertical, showsIndicators: false) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								InlineURLBarSuggestionRow(
									model: model,
									hoverState: hoverState,
									selectionStyle: selectionStyle,
									suggestion: suggestion,
									index: index,
									detailOverride: SidebarInlineURLBarView.disambiguatedDetail(
										at: index,
										in: model.snapshot.suggestions
									)
								)
								.id(index)
							}
						}
					}
					.onValueChange(of: model.snapshot.selected) { index in proxy.scrollTo(index) }
					.onValueChange(of: model.snapshot.revision) { _ in proxy.scrollTo(model.snapshot.selected) }
				}
				.frame(height: model.listHeight)
				.padding(.horizontal, SidebarInlineURLBarView.listHorizontalPadding)
				.padding(.top, SidebarInlineURLBarView.listTopPadding)
				.padding(.bottom, SidebarInlineURLBarView.listBottomPadding)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.transaction { $0.animation = nil }
	}
}

private struct InlineURLBarSuggestionRow: View {
	@ObservedObject var model: CommandBarViewModel
	@ObservedObject var hoverState: InlineURLBarHoverState
	let selectionStyle: InlineURLBarSelectionStyle
	let suggestion: CommandBarSuggestion
	let index: Int
	let detailOverride: String?

	private var colors: BrowserColors { model.colors }
	private var selected: Bool { index == model.snapshot.selected }
	private var isHovered: Bool { hoverState.hoveredIndex == index }

	private var focusSpacePayload: FocusSpaceSuggestionPayload? {
		guard case .action = suggestion.kind else { return nil }
		return SidebarInlineURLBarView.decodeFocusSpacePayload(from: suggestion.faviconKey)
	}

	private var rowBackgroundFill: Color {
		if selected {
			return Color(nsColor: selectionStyle.rowFill)
		}
		if isHovered {
			return Color(nsColor: selectionStyle.hoverFill)
		}
		return .clear
	}

	private var resolvedDetail: String {
		detailOverride ?? ""
	}

	private var trailingBadgeText: String? {
		switch suggestion.kind {
		case .archive:
			return "Archived"
		case .extensionOmnibox(let extensionName):
			return extensionName.isEmpty ? "Extension" : extensionName
		case .switchToTab(let spaceName):
			return spaceName ?? "Switch to Tab"
		case .action, .web, .search:
			return nil
		}
	}

	private var showsArrowBadge: Bool {
		if case .switchToTab = suggestion.kind {
			return true
		}
		return false
	}

	var body: some View {
		Button { model.choose(index) } label: {
			HStack(spacing: 10) {
				leadingIconView
					.accessibilityHidden(true)

				if let focusSpace = focusSpacePayload {
					focusSpaceLabel(focusSpace)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
					splitTitleLabel(for: splitPanes)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					standardTitleLabel(detail: resolvedDetail)
						.font(.system(
							size: SidebarInlineURLBarView.suggestionFontSize,
							weight: selected ? .medium : .regular
						))
						.lineLimit(1)
						.truncationMode(.tail)
						.frame(maxWidth: .infinity, alignment: .leading)
				}

				if let badge = trailingBadgeText {
					HStack(spacing: 8) {
						Text(badge)
							.font(.system(size: 13, weight: selected ? .semibold : .medium))
							.foregroundColor(Color(nsColor: selected
								? selectionStyle.rowText.withAlphaComponent(0.96)
								: colors.secondaryText))
							.lineLimit(1)
						if showsArrowBadge {
							Image(systemName: "arrow.right")
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(Color(nsColor: selected
									? selectionStyle.arrowChipTint
									: colors.secondaryText))
								.frame(
									width: CommandBarSuggestionRow.arrowChipSize,
									height: CommandBarSuggestionRow.arrowChipSize
								)
								.background(
									RoundedRectangle(
										cornerRadius: CommandBarSuggestionRow.arrowChipCornerRadius,
										style: .continuous
									)
									.fill(selected ? Color.white : Color(nsColor: model.unselectedArrowChipFillColor))
								)
						}
					}
					.padding(.horizontal, showsArrowBadge ? 0 : 7)
					.padding(.vertical, showsArrowBadge ? 0 : 2)
					.background(
						Group {
							if !showsArrowBadge {
								Capsule().fill(Color(nsColor: colors.hover))
							}
						}
					)
				}
			}
			.padding(.horizontal, SidebarInlineURLBarView.rowHorizontalPadding)
			.frame(height: SidebarInlineURLBarView.suggestionRowHeight)
			.background(
				RoundedRectangle(cornerRadius: SidebarInlineURLBarView.rowCornerRadius, style: .continuous)
					.fill(rowBackgroundFill)
			)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.frame(height: SidebarInlineURLBarView.suggestionRowOuterHeight)
		.onHover { inside in
			// Original Arc parity: pointer hover renders subtle row feedback only
			// and never yanks keyboard primary selection away from the active row.
			if inside {
				hoverState.hoveredIndex = index
			} else if hoverState.hoveredIndex == index {
				hoverState.hoveredIndex = nil
			}
		}
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	@ViewBuilder
	private var leadingIconView: some View {
		if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
			splitFaviconBadge(for: splitPanes)
		} else if focusSpacePayload == nil, let image = model.favicon(for: suggestion.faviconKey) {
			Image(nsImage: image)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(
					width: SidebarInlineURLBarView.faviconImageSize,
					height: SidebarInlineURLBarView.faviconImageSize
				)
				.frame(
					width: SidebarInlineURLBarView.faviconBadgeSize,
					height: SidebarInlineURLBarView.faviconBadgeSize
				)
				.background(
					RoundedRectangle(
						cornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius,
						style: .continuous
					)
					.fill(selected ? Color.white : Color.clear)
				)
				.clipShape(
					RoundedRectangle(
						cornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius,
						style: .continuous
					)
				)
		} else {
			Image(systemName: fallbackSymbol(for: suggestion))
				.font(.system(size: 14, weight: .regular))
				.foregroundColor(Color(nsColor: selected
					? selectionStyle.rowText.withAlphaComponent(0.94)
					: colors.secondaryText))
				.frame(
					width: SidebarInlineURLBarView.faviconBadgeSize,
					height: SidebarInlineURLBarView.faviconBadgeSize
				)
		}
	}

	@ViewBuilder
	private func focusSpaceLabel(_ payload: FocusSpaceSuggestionPayload) -> some View {
		let spaceDotColor: Color = {
			if let nsColor = SidebarAppearance.color(fromHex: payload.swatchHex) {
				return Color(nsColor: nsColor)
			}
			return Color(nsColor: selected ? selectionStyle.rowText.withAlphaComponent(0.85) : colors.secondaryText)
		}()
		let pillFill: Color = {
			if selected {
				return Color.white.opacity(0.20)
			}
			return colors.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.055)
		}()
		HStack(spacing: 8) {
			Text("Focus on")
				.font(.system(
					size: SidebarInlineURLBarView.suggestionFontSize,
					weight: selected ? .medium : .regular
				))
				.foregroundColor(Color(nsColor: selected ? selectionStyle.rowText : colors.text))
				.lineLimit(1)

			HStack(spacing: 5) {
				let trimmedIcon = payload.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmedIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: trimmedIcon,
						size: 11,
						weight: .semibold,
						color: spaceDotColor
					)
					.frame(minWidth: 12, minHeight: 13)
				} else {
					Circle()
						.fill(spaceDotColor)
						.frame(width: 8, height: 8)
				}
				Text(payload.spaceName)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(Color(nsColor: selected
						? selectionStyle.rowText
						: colors.text.withAlphaComponent(0.86)))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(pillFill)
			)
		}
	}

	private func standardTitleLabel(detail: String) -> Text {
		var title = AttributedString(suggestion.title)
		title.foregroundColor = Color(nsColor: selected ? selectionStyle.rowText : colors.text)
		if !detail.isEmpty {
			var suffix = AttributedString(" — " + detail)
			suffix.foregroundColor = Color(nsColor: selected
				? selectionStyle.rowText.withAlphaComponent(0.76)
				: colors.mutedText)
			title.append(suffix)
		}
		return Text(title)
	}

	@ViewBuilder
	private func splitFaviconBadge(for splitPanes: [CommandBarSplitPaneSummary]) -> some View {
		let pair = Array(splitPanes.prefix(2))
		HStack(spacing: 0) {
			ForEach(Array(pair.enumerated()), id: \.offset) { offset, pane in
				if offset > 0 {
					Rectangle()
						.fill(Color.black.opacity(0.20))
						.frame(width: 0.75, height: 18)
				}
				Group {
					if let image = model.favicon(for: pane.faviconKey) {
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 11, height: 11)
					} else {
						Image(systemName: "globe")
							.font(.system(size: 9.5, weight: .regular))
							.foregroundColor(Color.black.opacity(0.55))
					}
				}
				.frame(width: 15, height: 22)
			}
		}
		.frame(width: 31, height: 22)
		.background(
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(Color.white.opacity(selected ? 0.98 : 0.92))
		)
		.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
	}

	@ViewBuilder
	private func splitTitleLabel(for splitPanes: [CommandBarSplitPaneSummary]) -> some View {
		let textColor = Color(nsColor: selected ? selectionStyle.rowText : colors.text)
		let dividerColor = Color(
			nsColor: selected
				? selectionStyle.rowText.withAlphaComponent(0.32)
				: colors.mutedText.withAlphaComponent(0.45)
		)
		HStack(spacing: 7) {
			ForEach(Array(splitPanes.enumerated()), id: \.offset) { offset, pane in
				if offset > 0 {
					Rectangle()
						.fill(dividerColor)
						.frame(width: 1, height: 13)
				}
				Text(pane.title)
					.font(.system(size: SidebarInlineURLBarView.suggestionFontSize, weight: .medium))
					.foregroundColor(textColor)
					.lineLimit(1)
					.truncationMode(.tail)
			}
		}
	}

	private var accessibilityText: String {
		var parts = [suggestion.title]
		if !resolvedDetail.isEmpty {
			parts.append(resolvedDetail)
		}
		if let badge = trailingBadgeText {
			parts.append(badge)
		}
		return parts.joined(separator: ", ")
	}

	private func fallbackSymbol(for suggestion: CommandBarSuggestion) -> String {
		switch suggestion.kind {
		case .web:
			if let category = suggestion.matchCategory {
				switch category {
				case .history:
					return "clock"
				case .search:
					return "magnifyingglass"
				case .url, .bookmark:
					return "globe"
				case .other:
					return suggestion.usesClockFallbackIcon ? "clock" : "globe"
				}
			}
			return suggestion.usesClockFallbackIcon ? "clock" : "globe"
		case .search:
			return "magnifyingglass"
		case .extensionOmnibox:
			return "puzzlepiece.extension"
		case .archive:
			return "archivebox"
		case .switchToTab:
			return "macwindow"
		case .action(let symbol):
			return symbol
		}
	}
}
