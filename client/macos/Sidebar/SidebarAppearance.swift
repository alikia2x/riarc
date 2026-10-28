import AppKit

enum SidebarAppearance {
	static let rowHeight: CGFloat = 36
	static let rowSpacing: CGFloat = 5
	static let rowRadius: CGFloat = 12
	static let titleLeading: CGFloat = 36

	static func setBackground(_ color: NSColor, on view: NSView, animated: Bool = true) {
		guard let layer = view.layer else { return }
		if layer.backgroundColor == color.cgColor {
			if !animated { layer.removeAnimation(forKey: "hoverBackground") }
			return
		}
		let previous = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		layer.backgroundColor = color.cgColor
		CATransaction.commit()
		layer.removeAnimation(forKey: "hoverBackground")
		if animated && view.window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			let transition = CABasicAnimation(keyPath: "backgroundColor")
			transition.fromValue = previous
			transition.toValue = color.cgColor
			transition.duration = 0.12
			transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
			layer.add(transition, forKey: "hoverBackground")
		}
	}
}
