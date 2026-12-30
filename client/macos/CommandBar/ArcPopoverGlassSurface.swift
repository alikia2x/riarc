import AppKit
import QuartzCore

/// Space-themed selection tokens for Command Bar and Inline URL Bar.
/// In Original Arc, ONLY the selected suggestion row pill and the URL text selection highlight
/// adopt the active Space's hue; the frosted glass surface, wash, borders, and unselected chrome
/// remain strictly neutral and follow macOS System Appearance.
struct ArcCommandBarSelectionStyle: Equatable {
	let rowFill: NSColor
	let rowText: NSColor
	let rowSecondaryText: NSColor
	let arrowChipTint: NSColor
	let hoverFill: NSColor
	let inputSelectionFill: NSColor
	let inputSelectionText: NSColor
}

/// Ground-truth Original Arc Command Bar & Inline URL Bar design tokens extracted from
/// `ARCUI.PopoverBackgroundView`, `CommandBarConstants`, and `ARC_CommandBar.bundle/Assets.car`.
enum ArcCommandBarStyle {
	static let panelRadius: CGFloat = 12
	static let maxWidth: CGFloat = 720
	static let inlineInputHeight: CGFloat = 50
	static let inlineCollapsedInputHeight: CGFloat = 40
	static let commandBarInputHeight: CGFloat = 64
	static let suggestionRowOuterHeight: CGFloat = 50
	static let suggestionRowInnerHeight: CGFloat = 46
	static let suggestionPillCornerRadius: CGFloat = 6
	static let suggestionListHorizontalPadding: CGFloat = 10
	static let suggestionRowHorizontalPadding: CGFloat = 12
	static let suggestionFaviconSize: CGFloat = 24
	static let suggestionFaviconCornerRadius: CGFloat = 4
	static let inputLeadingIconSize: CGFloat = 16
	static let inputIconToTextSpacing: CGFloat = 14
	static let hairlineHorizontalInset: CGFloat = 12

	static let shadowOpacity: Float = 0.50
	static let shadowRadius: CGFloat = 48.0
	static let shadowOffset = CGSize(width: 0, height: -24)

	/// Neutral translucent wash composited over `.popover` `.withinWindow` glass.
	/// Strictly zero Space tint in both Dark and Light macOS System Appearance.
	static func washColor(isDark: Bool) -> NSColor {
		if isDark {
			return NSColor(srgbRed: 0.065, green: 0.065, blue: 0.065, alpha: 0.70)
		}
		return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.70)
	}

	static func outerBorderColor(isDark: Bool) -> NSColor {
		NSColor.black.withAlphaComponent(isDark ? 0.90 : 0.34)
	}

	static func innerBorderColor(isDark: Bool) -> NSColor {
		isDark ? NSColor.white.withAlphaComponent(0.23) : NSColor.clear
	}

	static func primaryText(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: 0.80)
	}

	static func secondaryText(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: 0.33)
	}

	static func rowHoverFill(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: 0.05)
	}

	static func hairlineDivider(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: 0.10)
	}

	static func accessoryBackground(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: 0.05)
	}

	static func accessoryForeground(isDark: Bool) -> NSColor {
		NSColor(white: isDark ? 1.0 : 0.0, alpha: isDark ? 0.66 : 0.50)
	}

	static func selectionStyle(for theme: SpaceTheme, isDark: Bool) -> ArcCommandBarSelectionStyle {
		let hoverFill = rowHoverFill(isDark: isDark)
		let clampedIntensity = min(1.0, max(0.0, theme.intensityFactor))
		let hasTheme = theme.style != .default && clampedIntensity > 0.01
		let rep = hasTheme ? BrowserAppearance.representativeThemeRGB(for: theme) : nil

		guard let rep else {
			if isDark {
				return ArcCommandBarSelectionStyle(
					rowFill: NSColor(srgbRed: 0.29, green: 0.30, blue: 0.32, alpha: 1.0),
					rowText: NSColor(white: 1.0, alpha: 1.0),
					rowSecondaryText: NSColor(white: 1.0, alpha: 0.75),
					arrowChipTint: NSColor(white: 0.26, alpha: 1.0),
					hoverFill: hoverFill,
					inputSelectionFill: NSColor(srgbRed: 0.44, green: 0.45, blue: 0.47, alpha: 0.86),
					inputSelectionText: NSColor(white: 1.0, alpha: 1.0)
				)
			}
			return ArcCommandBarSelectionStyle(
				rowFill: NSColor(srgbRed: 0.46, green: 0.48, blue: 0.52, alpha: 1.0),
				rowText: NSColor(white: 1.0, alpha: 1.0),
				rowSecondaryText: NSColor(white: 1.0, alpha: 0.78),
				arrowChipTint: NSColor(white: 0.32, alpha: 1.0),
				hoverFill: hoverFill,
				inputSelectionFill: NSColor(srgbRed: 0.77, green: 0.78, blue: 0.81, alpha: 0.78),
				inputSelectionText: NSColor(white: 0.10, alpha: 1.0)
			)
		}

		let hsl = BrowserAppearance.rgbToHSL(r: rep.r, g: rep.g, b: rep.b)
		let isChromatic = hsl.saturation >= 0.03

		if isDark {
			let sat = isChromatic ? min(0.42, max(0.065, hsl.saturation * 0.76)) * clampedIntensity : 0.0
			var lightness = 0.445 + 0.025 * min(1.0, max(0.0, hsl.lightness))
			var rowFill = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: sat,
				lightness: lightness,
				alpha: 1.0
			)
			for _ in 0..<4 {
				let srgb = rowFill.usingColorSpace(.sRGB) ?? rowFill
				let lum = BrowserAppearance.relativeLuminance(
					r: Double(srgb.redComponent),
					g: Double(srgb.greenComponent),
					b: Double(srgb.blueComponent)
				)
				guard lum > 0.205 else { break }
				lightness = max(0.32, lightness - (lum - 0.19) * 0.65)
				rowFill = BrowserAppearance.hslToNSColor(
					hue: hsl.hue,
					saturation: sat,
					lightness: lightness,
					alpha: 1.0
				)
			}
			let arrowTint = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: min(0.46, max(sat * 1.15, isChromatic ? 0.12 : 0.0)),
				lightness: 0.32,
				alpha: 1.0
			)
			let inputSat = isChromatic ? min(0.24, max(0.025, hsl.saturation * 0.32)) * clampedIntensity : 0.0
			let inputFill = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: inputSat,
				lightness: 0.585,
				alpha: 0.90
			)
			return ArcCommandBarSelectionStyle(
				rowFill: rowFill,
				rowText: NSColor(white: 1.0, alpha: 1.0),
				rowSecondaryText: NSColor(white: 1.0, alpha: 0.75),
				arrowChipTint: arrowTint,
				hoverFill: hoverFill,
				inputSelectionFill: inputFill,
				inputSelectionText: NSColor(white: 1.0, alpha: 1.0)
			)
		}

		let sat = isChromatic ? min(0.44, max(0.075, hsl.saturation * 0.72)) * clampedIntensity : 0.0
		var lightness = 0.475 + 0.03 * min(1.0, max(0.0, hsl.lightness))
		var rowFill = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: sat,
			lightness: lightness,
			alpha: 1.0
		)
		for _ in 0..<4 {
			let srgb = rowFill.usingColorSpace(.sRGB) ?? rowFill
			let lum = BrowserAppearance.relativeLuminance(
				r: Double(srgb.redComponent),
				g: Double(srgb.greenComponent),
				b: Double(srgb.blueComponent)
			)
			guard lum > 0.215 else { break }
			lightness = max(0.32, lightness - (lum - 0.20) * 0.65)
			rowFill = BrowserAppearance.hslToNSColor(
				hue: hsl.hue,
				saturation: sat,
				lightness: lightness,
				alpha: 1.0
			)
		}
		let arrowTint = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: min(0.48, max(sat * 1.15, isChromatic ? 0.14 : 0.0)),
			lightness: 0.34,
			alpha: 1.0
		)
		let inputSat = isChromatic ? min(0.28, max(0.05, hsl.saturation * 0.42)) * clampedIntensity : 0.0
		let inputFill = BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: inputSat,
			lightness: 0.78,
			alpha: 0.78
		)
		return ArcCommandBarSelectionStyle(
			rowFill: rowFill,
			rowText: NSColor(white: 1.0, alpha: 1.0),
			rowSecondaryText: NSColor(white: 1.0, alpha: 0.78),
			arrowChipTint: arrowTint,
			hoverFill: hoverFill,
			inputSelectionFill: inputFill,
			inputSelectionText: NSColor(white: 0.10, alpha: 1.0)
		)
	}
}

private final class NonHitTestingGlassOverlayView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}
}

/// Shared AppKit frosted glass container implementing Original Arc's `ARCUI.PopoverBackgroundView`
/// bottom-to-top stack:
///   1. Unclipped outer shadow host (`shadowOpacity = 0.50`, `shadowRadius = 48`, `shadowOffset = (0, -24)`)
///   2. `glassView` (`NSVisualEffectView`, `.popover`, `.withinWindow`, `.active`, `isEmphasized = false`)
///   3. `washView` (neutral Dark `#111111 @ 70%` / Light `#FFFFFF @ 70%`, zero Space tint)
///   4. Mounted content view (transparent, clipped to continuous 12pt corners)
///   5. `outerBorderView` (non-hit-testing `1px` crisp rim: Dark `black @ 0.90`, Light `black @ 0.34`)
///   6. `innerBorderView` (non-hit-testing `1pt` specular inset rim: Dark `white @ 0.23`, Light hidden)
final class ArcPopoverGlassSurfaceView: NSView {
	let cornerRadius: CGFloat
	let glassView = NSVisualEffectView()
	let washView: NSView = NonHitTestingGlassOverlayView()
	let outerBorderView: NSView = NonHitTestingGlassOverlayView()
	let innerBorderView: NSView = NonHitTestingGlassOverlayView()
	private weak var mountedContentView: NSView?
	private var lastShadowPathSize: CGSize = .zero
	private(set) var resolvedIsDark: Bool = false

	static func systemAppearanceIsDark(for view: NSView) -> Bool {
		let resolved: NSAppearance
		if view.appearance != nil || view.window != nil {
			resolved = view.effectiveAppearance
		} else {
			resolved = NSApp?.effectiveAppearance ?? view.effectiveAppearance
		}
		return resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
	}

	init(cornerRadius: CGFloat = ArcCommandBarStyle.panelRadius) {
		self.cornerRadius = cornerRadius
		super.init(frame: .zero)
		wantsLayer = true
		autoresizesSubviews = false
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		layer?.backgroundColor = NSColor.clear.cgColor

		glassView.material = .popover
		glassView.blendingMode = .withinWindow
		glassView.state = .active
		glassView.isEmphasized = false
		glassView.wantsLayer = true
		glassView.autoresizingMask = []
		glassView.layer?.cornerRadius = cornerRadius
		glassView.layer?.cornerCurve = .continuous
		glassView.layer?.masksToBounds = true
		addSubview(glassView)

		washView.wantsLayer = true
		washView.autoresizingMask = []
		washView.layer?.cornerRadius = cornerRadius
		washView.layer?.cornerCurve = .continuous
		washView.layer?.masksToBounds = true
		addSubview(washView)

		outerBorderView.wantsLayer = true
		outerBorderView.autoresizingMask = []
		outerBorderView.layer?.backgroundColor = NSColor.clear.cgColor
		outerBorderView.layer?.cornerRadius = cornerRadius
		outerBorderView.layer?.cornerCurve = .continuous
		addSubview(outerBorderView)

		innerBorderView.wantsLayer = true
		innerBorderView.autoresizingMask = []
		innerBorderView.layer?.backgroundColor = NSColor.clear.cgColor
		innerBorderView.layer?.cornerRadius = cornerRadius
		innerBorderView.layer?.cornerCurve = .continuous
		innerBorderView.layer?.borderWidth = 1.0
		addSubview(innerBorderView)

		applySystemAppearance(isDark: Self.systemAppearanceIsDark(for: self))
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not supported")
	}

	func attachContentView(_ contentView: NSView) {
		mountedContentView?.removeFromSuperview()
		mountedContentView = contentView
		contentView.wantsLayer = true
		contentView.autoresizingMask = []
		contentView.layer?.backgroundColor = NSColor.clear.cgColor
		contentView.layer?.isOpaque = false
		contentView.layer?.cornerRadius = cornerRadius
		contentView.layer?.cornerCurve = .continuous
		contentView.layer?.masksToBounds = true
		addSubview(contentView, positioned: .below, relativeTo: outerBorderView)
		applyTargetAppearance(isDark: resolvedIsDark)
		needsLayout = true
	}

	private func resolvedBackingScaleFactor() -> CGFloat {
		let raw = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
		return max(1.0, raw)
	}

	private func applyTargetAppearance(isDark: Bool) {
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if glassView.appearance?.name != targetAppearance?.name {
			glassView.appearance = targetAppearance
		}
		if washView.appearance?.name != targetAppearance?.name {
			washView.appearance = targetAppearance
		}
		if let mountedContentView, mountedContentView.appearance?.name != targetAppearance?.name {
			mountedContentView.appearance = targetAppearance
		}
	}

	func applySystemAppearance(isDark: Bool) {
		resolvedIsDark = isDark
		applyTargetAppearance(isDark: isDark)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		washView.layer?.backgroundColor = ArcCommandBarStyle.washColor(isDark: isDark).cgColor
		outerBorderView.layer?.borderColor = ArcCommandBarStyle.outerBorderColor(isDark: isDark).cgColor
		innerBorderView.layer?.borderColor = ArcCommandBarStyle.innerBorderColor(isDark: isDark).cgColor
		innerBorderView.isHidden = !isDark
		layer?.shadowColor = NSColor.black.cgColor
		layer?.shadowOpacity = ArcCommandBarStyle.shadowOpacity
		layer?.shadowRadius = ArcCommandBarStyle.shadowRadius
		layer?.shadowOffset = ArcCommandBarStyle.shadowOffset
		CATransaction.commit()
		updateBorderGeometry()
	}

	private func updateBorderGeometry() {
		let scale = resolvedBackingScaleFactor()
		let outerBW = 1.0 / scale
		let innerBounds = NSRect(origin: .zero, size: bounds.size)
		let insetBounds = innerBounds.insetBy(dx: outerBW, dy: outerBW)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		outerBorderView.layer?.contentsScale = scale
		outerBorderView.layer?.borderWidth = outerBW
		outerBorderView.layer?.cornerRadius = cornerRadius
		if outerBorderView.frame != innerBounds {
			outerBorderView.frame = innerBounds
		}

		innerBorderView.layer?.contentsScale = scale
		innerBorderView.layer?.borderWidth = 1.0
		innerBorderView.layer?.cornerRadius = max(0, cornerRadius - outerBW)
		let safeInsetBounds = NSRect(
			x: insetBounds.origin.x,
			y: insetBounds.origin.y,
			width: max(0, insetBounds.width),
			height: max(0, insetBounds.height)
		)
		if innerBorderView.frame != safeInsetBounds {
			innerBorderView.frame = safeInsetBounds
		}
		CATransaction.commit()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		updateBorderGeometry()
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		updateBorderGeometry()
	}

	override func layout() {
		super.layout()
		let innerBounds = NSRect(origin: .zero, size: bounds.size)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if glassView.frame != innerBounds {
			glassView.frame = innerBounds
		}
		if washView.frame != innerBounds {
			washView.frame = innerBounds
		}
		if let mountedContentView, mountedContentView.frame != innerBounds {
			mountedContentView.frame = innerBounds
		}
		if lastShadowPathSize != innerBounds.size {
			lastShadowPathSize = innerBounds.size
			if innerBounds.width > 0 && innerBounds.height > 0 {
				layer?.shadowPath = CGPath(
					roundedRect: innerBounds,
					cornerWidth: cornerRadius,
					cornerHeight: cornerRadius,
					transform: nil
				)
			} else {
				layer?.shadowPath = nil
			}
		}
		CATransaction.commit()
		updateBorderGeometry()
		mountedContentView?.layoutSubtreeIfNeeded()
	}
}
