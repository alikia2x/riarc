import AppKit
import QuartzCore
import SwiftUI

// MARK: - Preserved Drawer Layout Math Contract & Shared AppKit Row Primitives

struct ArcCollapsibleDrawerLayout: Layout, Animatable {
	var progress: CGFloat

	var animatableData: CGFloat {
		get { progress }
		set { progress = newValue }
	}

	static let springDuration: TimeInterval = SidebarFolderDrawerAnimator.springDuration

	static func springAnimation() -> Animation {
		.spring(duration: springDuration, bounce: 0.0)
	}

	static func resolvedHeight(naturalHeight: CGFloat, progress: CGFloat) -> CGFloat {
		max(0, naturalHeight * min(1, max(0, progress)))
	}

	static func resolvedChildOriginY(boundsMaxY: CGFloat, naturalHeight: CGFloat) -> CGFloat {
		boundsMaxY - naturalHeight
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let clamped = min(1, max(0, progress))
		guard let subview = subviews.first else {
			return CGSize(width: proposal.width ?? 0, height: 0)
		}
		let measured = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
		return CGSize(
			width: proposal.width ?? measured.width,
			height: Self.resolvedHeight(naturalHeight: measured.height, progress: clamped)
		)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		guard let subview = subviews.first else { return }
		let measured = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
		let originY = Self.resolvedChildOriginY(boundsMaxY: bounds.maxY, naturalHeight: measured.height)
		subview.place(
			at: CGPoint(x: bounds.minX, y: originY),
			anchor: .topLeading,
			proposal: ProposedViewSize(width: bounds.width, height: measured.height)
		)
	}
}

final class SidebarTableRowView: NSTableRowView {
	override var isEmphasized: Bool {
		get { false }
		set {}
	}

	override func drawSelection(in dirtyRect: NSRect) {}
	override func drawBackground(in dirtyRect: NSRect) {}

	override func prepareForReuse() {
		super.prepareForReuse()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		alphaValue = 1.0
		layer?.opacity = 1.0
		layer?.removeAllAnimations()
		layer?.transform = CATransform3DIdentity
		CATransaction.commit()
	}
}

enum SidebarInsertionMarker {
	static func resolvedStrokeNSColor(
		colors: BrowserColors?,
		theme: SpaceTheme,
		effectiveAppearance: NSAppearance? = nil
	) -> NSColor? {
		let resolvedColors = colors ?? BrowserColors(
			isDark: BrowserAppearance.usesLightBezelInk(
				for: theme,
				effectiveAppearance: effectiveAppearance
			)
		)
		if let accent = resolvedColors.themeAccentColor(for: theme) {
			return accent
		}
		return resolvedColors.isDark
			? NSColor(white: 1.0, alpha: 0.86)
			: NSColor(white: 0.0, alpha: 0.62)
	}
}

final class SidebarInsertionLineView: NSView {
	var strokeColor: NSColor = .controlAccentColor {
		didSet { if oldValue != strokeColor { needsDisplay = true } }
	}

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func draw(_ dirtyRect: NSRect) {
		guard bounds.width > 12 else { return }
		let color = BrowserAppearance.resolveSRGB(strokeColor)
		let circleSize: CGFloat = 6.5
		let startX: CGFloat = 6.0
		let cy = bounds.midY
		let circleRect = NSRect(x: startX, y: cy - circleSize * 0.5, width: circleSize, height: circleSize)
		let circlePath = NSBezierPath(ovalIn: circleRect.insetBy(dx: 0.75, dy: 0.75))
		circlePath.lineWidth = 1.5
		color.setStroke()
		circlePath.stroke()

		let lineRect = NSRect(x: circleRect.maxX, y: cy - 0.75, width: max(0, bounds.width - circleRect.maxX - 6.0), height: 1.5)
		color.setFill()
		lineRect.fill()
	}
}

enum SidebarRowGlyphDrawing {
	static func drawIcon(
		customIconName: String?,
		favicon: NSImage?,
		tint: NSColor,
		in rect: NSRect,
		ctx: CGContext
	) {
		let resolvedTint = BrowserAppearance.resolveSRGB(tint)
		if let custom = customIconName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
			let icon = WorkspaceIconCodec.decode(custom).canonical
			switch icon {
			case .none: break
			case .custom(let customIcon):
				customIcon.draw(in: ctx, rect: rect, fillColor: resolvedTint.cgColor)
			case .symbol(let symbolName):
				if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: .symbol(symbolName)) {
					ArcSpaceIconGlyphRenderer.draw(icon: .symbol(symbolName), in: ctx, rect: rect, fillColor: resolvedTint.cgColor)
				} else if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
					drawTintedSymbol(img, pointSize: 13.5, weight: .medium, color: resolvedTint, in: rect)
				} else {
					drawEmoji(symbolName, fontSize: 13, in: rect)
				}
			case .emoji(let text):
				drawEmoji(text, fontSize: 13, in: rect)
			case .raw(let text):
				if let img = NSImage(systemSymbolName: text, accessibilityDescription: nil) {
					drawTintedSymbol(img, pointSize: 13.5, weight: .medium, color: resolvedTint, in: rect)
				} else {
					drawEmoji(text, fontSize: 13, in: rect)
				}
			}
			return
		}

		if let favicon {
			ctx.saveGState()
			let clipPath = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
			ctx.addPath(clipPath)
			ctx.clip()
			let target = aspectFitRect(for: favicon.size, inside: rect)
			favicon.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
			ctx.restoreGState()
			return
		}

		if let globe = NSImage(systemSymbolName: SidebarFavicon.restingFallbackSymbol, accessibilityDescription: nil) {
			drawTintedSymbol(
				globe,
				pointSize: SidebarFavicon.tabRestingSymbolSize,
				weight: .regular,
				color: resolvedTint.withAlphaComponent(SidebarFavicon.restingFallbackOpacity),
				in: rect
			)
		}
	}

	static func drawTintedSymbol(_ image: NSImage, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, in rect: NSRect) {
		let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
		let configured = image.withSymbolConfiguration(cfg) ?? image
		let target = aspectFitRect(for: configured.size, inside: rect)
		guard target.width > 0, target.height > 0 else { return }
		let tinted = NSImage(size: target.size, flipped: true) { drawRect in
			configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
			color.set()
			drawRect.fill(using: .sourceAtop)
			return true
		}
		tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
	}

	static func drawEmoji(_ text: String, fontSize: CGFloat, in rect: NSRect) {
		let str = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
		let size = str.size()
		str.draw(at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5))
	}

	static func aspectFitRect(for source: NSSize, inside bounds: NSRect) -> NSRect {
		guard source.width > 0, source.height > 0 else { return bounds }
		let scale = min(bounds.width / source.width, bounds.height / source.height)
		let w = source.width * scale
		let h = source.height * scale
		return NSRect(x: bounds.midX - w * 0.5, y: bounds.midY - h * 0.5, width: w, height: h)
	}
}

final class TabRowGlyphView: NSView {
	private var customIconName: String?
	private var favicon: NSImage?
	private var showsResetIcon = false
	private var resetPillColor: NSColor = .clear
	private var tint: NSColor = .secondaryLabelColor

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	func configure(customIconName: String?, favicon: NSImage?, showsResetIcon: Bool, resetPillColor: NSColor, tint: NSColor) {
		self.customIconName = customIconName
		self.favicon = favicon
		self.showsResetIcon = showsResetIcon
		self.resetPillColor = resetPillColor
		self.tint = tint
		needsDisplay = true
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		if showsResetIcon {
			let bgRect = bounds.insetBy(dx: -2, dy: -2)
			BrowserAppearance.resolveSRGB(resetPillColor).setFill()
			NSBezierPath(roundedRect: bgRect, xRadius: 5, yRadius: 5).fill()
			if let img = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Back to Pinned URL") {
				SidebarRowGlyphDrawing.drawTintedSymbol(img, pointSize: 12, weight: .semibold, color: BrowserAppearance.resolveSRGB(tint), in: bounds)
			}
			return
		}
		SidebarRowGlyphDrawing.drawIcon(customIconName: customIconName, favicon: favicon, tint: tint, in: bounds, ctx: ctx)
	}
}

final class SidebarTrailingIconButton: NSView {
	private var symbolName = "xmark"
	private var pointSize: CGFloat = 11
	private var foreground: NSColor = .secondaryLabelColor
	private var hoverFill: NSColor = .clear
	private var isHovered = false
	private var trackingArea: NSTrackingArea?

	var onClick: (() -> Void)?
	var onHoverChanged: ((Bool) -> Void)?

	override var isFlipped: Bool { true }

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.cornerRadius = 6
		layer?.cornerCurve = .continuous
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func configure(symbol: String, pointSize: CGFloat, foreground: NSColor, hoverFill: NSColor, accessibilityLabel: String) {
		self.symbolName = symbol
		self.pointSize = pointSize
		self.foreground = foreground
		self.hoverFill = hoverFill
		setAccessibilityElement(true)
		setAccessibilityRole(.button)
		setAccessibilityLabel(accessibilityLabel)
		layer?.backgroundColor = isHovered ? BrowserAppearance.resolveSRGB(hoverFill).cgColor : NSColor.clear.cgColor
		needsDisplay = true
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let trackingArea { removeTrackingArea(trackingArea) }
		let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
		addTrackingArea(area)
		trackingArea = area
	}

	override func mouseEntered(with event: NSEvent) {
		isHovered = true
		layer?.backgroundColor = BrowserAppearance.resolveSRGB(hoverFill).cgColor
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		isHovered = false
		layer?.backgroundColor = NSColor.clear.cgColor
		onHoverChanged?(false)
	}

	override func mouseDown(with event: NSEvent) {
		onClick?()
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return }
		let iconRect = bounds.insetBy(dx: 4, dy: 4)
		SidebarRowGlyphDrawing.drawTintedSymbol(img, pointSize: pointSize, weight: .medium, color: BrowserAppearance.resolveSRGB(foreground), in: iconRect)
	}
}

final class SidebarCautionBorderView: NSView {
	var cornerRadius: CGFloat = SidebarAppearance.rowRadius { didSet { needsDisplay = true } }
	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func draw(_ dirtyRect: NSRect) {
		let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
		let r = max(0, cornerRadius - 1.5)
		let base = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
		base.lineWidth = 2.0
		NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0).setStroke()
		base.stroke()

		let dashed = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
		dashed.lineWidth = 2.0
		dashed.lineCapStyle = .butt
		dashed.setLineDash([8, 8], count: 2, phase: 0)
		NSColor(srgbRed: 0.96, green: 0.82, blue: 0.18, alpha: 1.0).setStroke()
		dashed.stroke()
	}
}
