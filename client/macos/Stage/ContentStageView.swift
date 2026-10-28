import AppKit

final class ContentStageView: NSView {
	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.cornerRadius = 10
		layer?.masksToBounds = true
		layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.90).cgColor
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
