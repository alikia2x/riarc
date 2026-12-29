import AppKit
import SwiftUI

struct SidebarSpaceHeaderDisplay: Equatable {
	let id: UUID
	let title: String
	let iconName: String
	let theme: SpaceTheme
}

struct SidebarSpaceRenameState: Equatable {
	var isRenaming = false
	var editingSpaceID: UUID?
	var draftName = ""

	mutating func begin(space: SpaceRecord) {
		isRenaming = true
		editingSpaceID = space.id
		draftName = space.name
	}

	mutating func cancel() {
		isRenaming = false
		editingSpaceID = nil
		draftName = ""
	}

	mutating func sync(activeSpace: SpaceRecord?) {
		guard editingSpaceID != activeSpace?.id else { return }
		isRenaming = false
		editingSpaceID = activeSpace?.id
		draftName = activeSpace?.name ?? ""
	}

	mutating func commitName(for space: SpaceRecord) -> String? {
		let targetSpaceID = editingSpaceID
		let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
		cancel()
		guard targetSpaceID == nil || targetSpaceID == space.id else { return nil }
		guard !trimmed.isEmpty, trimmed != space.name else { return nil }
		return trimmed
	}
}

// MARK: - Pure-AppKit Leading Space Glyph / Chevron View

final class SpaceHeaderGlyphView: NSView {
	enum Mode {
		case chevronRight
		case chevronDown
		case workspaceIcon(WorkspaceIcon)
	}

	var mode: Mode = .chevronRight
	var tintColor: NSColor = .secondaryLabelColor

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }
		let fill = BrowserAppearance.resolveSRGB(tintColor)

		switch mode {
		case .chevronRight:
			drawSymbol("chevron.right", pointSize: 11.5, weight: .bold, color: fill)
		case .chevronDown:
			drawSymbol("chevron.down", pointSize: 11.5, weight: .bold, color: fill)
		case .workspaceIcon(let icon):
			let glyphRect = NSRect(x: 1.5, y: 1.5, width: 13, height: 13)
			switch icon {
			case .none:
				break
			case .custom(let custom):
				custom.draw(in: ctx, rect: glyphRect, fillColor: fill.cgColor)
			case .symbol(let symbolName):
				if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: .symbol(symbolName)) {
					ArcSpaceIconGlyphRenderer.draw(
						icon: .symbol(symbolName),
						in: ctx,
						rect: glyphRect,
						fillColor: fill.cgColor
					)
				} else if NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
					drawSymbol(symbolName, pointSize: 13, weight: .semibold, color: fill)
				} else {
					drawEmoji(symbolName, fontSize: 12)
				}
			case .emoji(let emojiText):
				drawEmoji(emojiText, fontSize: 12)
			case .raw(let rawText):
				if NSImage(systemSymbolName: rawText, accessibilityDescription: nil) != nil {
					drawSymbol(rawText, pointSize: 13, weight: .semibold, color: fill)
				} else {
					drawEmoji(rawText, fontSize: 12)
				}
			}
		}
	}

	private func drawSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor) {
		guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
		let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
		let configured = base.withSymbolConfiguration(cfg) ?? base
		let size = configured.size
		guard size.width > 0, size.height > 0 else { return }
		let scale = min(bounds.width / size.width, bounds.height / size.height, 1.0)
		let drawW = size.width * scale
		let drawH = size.height * scale
		let rect = NSRect(
			x: (bounds.width - drawW) * 0.5,
			y: (bounds.height - drawH) * 0.5,
			width: drawW,
			height: drawH
		)
		let tinted = NSImage(size: rect.size, flipped: true) { drawRect in
			configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
			color.set()
			drawRect.fill(using: .sourceAtop)
			return true
		}
		tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
	}

	private func drawEmoji(_ text: String, fontSize: CGFloat) {
		let str = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
		let size = str.size()
		let origin = NSPoint(x: (bounds.width - size.width) * 0.5, y: (bounds.height - size.height) * 0.5)
		str.draw(at: origin)
	}
}

// MARK: - Temporary SwiftUI Bridge Host (Removed in Phase 2C/2D)

struct SpaceHeaderViewHost: NSViewRepresentable {
	@ObservedObject var model: SidebarViewModel
	var isOutgoingTransition: Bool = false

	func makeNSView(context: Context) -> SpaceHeaderView {
		let view = SpaceHeaderView(frame: .zero)
		view.bind(model: model, isOutgoingTransition: isOutgoingTransition)
		return view
	}

	func updateNSView(_ nsView: SpaceHeaderView, context: Context) {
		nsView.bind(model: model, isOutgoingTransition: isOutgoingTransition)
		nsView.syncFromModel()
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpaceHeaderView, context: Context) -> CGSize? {
		let width = proposal.width ?? 240
		let height = SpaceHeaderView.preferredHeight(for: model)
		return CGSize(width: width, height: height)
	}
}
