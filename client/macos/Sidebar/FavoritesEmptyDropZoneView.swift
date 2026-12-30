import AppKit
import SwiftUI

// MARK: - Pure-AppKit Empty Favorites Dashed Drop Zone

final class FavoritesEmptyDropZoneView: NSView {
	private var colors = BrowserColors(isDark: false)
	private var isTargeted = false

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	func update(colors: BrowserColors, isTargeted: Bool) {
		self.colors = colors
		self.isTargeted = isTargeted
		needsDisplay = true
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		let radius = SidebarAppearance.favoriteTileRadius
		let fillColor = colors.isDark
			? NSColor(white: 0.0, alpha: isTargeted ? 0.32 : 0.24)
			: NSColor(white: 0.0, alpha: isTargeted ? 0.085 : 0.045)
		let strokeColor = colors.isDark
			? NSColor(white: 1.0, alpha: isTargeted ? 0.44 : 0.22)
			: NSColor(white: 0.0, alpha: isTargeted ? 0.34 : 0.18)

		let fillPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
		fillColor.setFill()
		fillPath.fill()

		let strokeRect = bounds.insetBy(dx: 0.6, dy: 0.6)
		let strokePath = NSBezierPath(roundedRect: strokeRect, xRadius: max(0, radius - 0.6), yRadius: max(0, radius - 0.6))
		strokePath.lineWidth = 1.2
		strokePath.lineCapStyle = .round
		strokePath.setLineDash([4.5, 4.0], count: 2, phase: 0)
		strokeColor.setStroke()
		strokePath.stroke()

		ctx.saveGState()
		let iconColor = BrowserAppearance.resolveSRGB(colors.text).withAlphaComponent(isTargeted ? 0.94 : 0.80)
		let titleColor = BrowserAppearance.resolveSRGB(colors.text).withAlphaComponent(isTargeted ? 0.96 : 0.88)
		let subtitleColor = BrowserAppearance.resolveSRGB(colors.secondaryText).withAlphaComponent(isTargeted ? 0.90 : 0.78)

		let paragraph = NSMutableParagraphStyle()
		paragraph.alignment = .center
		paragraph.lineSpacing = 1.5

		let titleStr = NSAttributedString(
			string: "Drag to add Favorites",
			attributes: [
				.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
				.foregroundColor: titleColor,
				.paragraphStyle: paragraph
			]
		)
		let subtitleStr = NSAttributedString(
			string: "Favorites keep your most\nused sites and apps close",
			attributes: [
				.font: NSFont.systemFont(ofSize: 11.0, weight: .regular),
				.foregroundColor: subtitleColor,
				.paragraphStyle: paragraph
			]
		)

		let textWidth = max(1, bounds.width - 24)
		let titleSize = titleStr.boundingRect(with: NSSize(width: textWidth, height: 40), options: [.usesLineFragmentOrigin]).size
		let subSize = subtitleStr.boundingRect(with: NSSize(width: textWidth, height: 40), options: [.usesLineFragmentOrigin]).size
		let iconHeight: CGFloat = 18
		let totalHeight = iconHeight + 5 + titleSize.height + 4 + subSize.height
		var y = max(6, (bounds.height - totalHeight) * 0.5)

		if let star = NSImage(systemSymbolName: "star.circle.fill", accessibilityDescription: nil) {
			let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
			let configured = star.withSymbolConfiguration(cfg) ?? star
			let iconRect = NSRect(x: (bounds.width - 18) * 0.5, y: y, width: 18, height: 18)
			let tinted = NSImage(size: iconRect.size, flipped: true) { drawRect in
				configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
				iconColor.set()
				drawRect.fill(using: .sourceAtop)
				return true
			}
			tinted.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
		}
		y += iconHeight + 5
		titleStr.draw(in: NSRect(x: 12, y: y, width: textWidth, height: ceil(titleSize.height) + 2))
		y += ceil(titleSize.height) + 4
		subtitleStr.draw(in: NSRect(x: 12, y: y, width: textWidth, height: ceil(subSize.height) + 2))
		ctx.restoreGState()
	}
}

// MARK: - Temporary SwiftUI Bridge Host (Removed in Phase 2C/2D)

struct FavoritesCollectionViewHost: NSViewRepresentable {
	@ObservedObject var model: SidebarViewModel
	var availableWidth: CGFloat? = nil

	func makeNSView(context: Context) -> FavoritesCollectionView {
		let view = FavoritesCollectionView(frame: .zero)
		view.bind(model: model, availableWidth: availableWidth, observeModelChanges: false)
		return view
	}

	func updateNSView(_ nsView: FavoritesCollectionView, context: Context) {
		nsView.bind(model: model, availableWidth: availableWidth, observeModelChanges: false)
		nsView.syncFromModel(animated: true)
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: FavoritesCollectionView, context: Context) -> CGSize? {
		let width = availableWidth ?? proposal.width ?? 240
		let height = FavoritesCollectionView.preferredHeight(for: model, totalWidth: width)
		return CGSize(width: width, height: height)
	}
}
