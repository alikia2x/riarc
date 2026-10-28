import AppKit

struct SidebarPresentation: Equatable {
	static let minimumWidth: CGFloat = 220
	static let maximumWidth: CGFloat = 420
	var width: CGFloat = 280
	var pinned = true
	var hovered = false
	var hasActiveTab = false
	var interacting = false
	private(set) var explicitlyHidden = false

	var visible: Bool { pinned || (!explicitlyHidden && (hovered || !hasActiveTab || interacting)) }

	mutating func togglePinned() {
		pinned.toggle()
		hovered = false
		interacting = false
		explicitlyHidden = !pinned
	}

	mutating func setHovered(_ hovered: Bool) {
		self.hovered = hovered
		if hovered { explicitlyHidden = false }
	}

	mutating func resize(to requestedWidth: CGFloat) {
		width = min(Self.maximumWidth, max(Self.minimumWidth, requestedWidth))
	}
}

struct SidebarPointerTracker {
	private var previous: (x: CGFloat, timestamp: TimeInterval)?

	mutating func shouldReveal(x: CGFloat, timestamp: TimeInterval) -> Bool {
		defer { previous = (x, timestamp) }
		if x <= 4 { return true }
		guard x <= 36, let previous else { return false }
		let elapsed = timestamp - previous.timestamp
		guard elapsed > 0 && elapsed < 0.25 else { return false }
		let velocity = (previous.x - x) / elapsed
		return velocity >= 250
	}

	mutating func reset() {
		previous = nil
	}
}
