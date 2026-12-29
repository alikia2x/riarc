import AppKit

struct SidebarPresentation: Equatable {
	static let minimumWidth: CGFloat = 220
	static let maximumWidth: CGFloat = 420
	static let defaultWidth: CGFloat = 280
	static let libraryCompactWidth: CGFloat = 417
	static let libraryStagePeekSliverWidth: CGFloat = 48
	static let librarySpacesFallbackWidth: CGFloat = 860
	var width: CGFloat = SidebarPresentation.defaultWidth
	var pinned = true
	var hovered = false
	var hasActiveTab = false
	var interacting = false
	var editingInlineURLBar = false
	var libraryPresented = false
	var libraryExpandsFullWindow = false
	private(set) var explicitlyHidden = false
	private var wasExplicitlyHiddenBeforeLibrary = false

	var visible: Bool {
		pinned || (!explicitlyHidden && (hovered || !hasActiveTab || interacting || editingInlineURLBar || libraryPresented))
	}

	var effectiveStageDocked: Bool {
		pinned || libraryPresented
	}

	func effectiveWidth(containerWidth: CGFloat? = nil) -> CGFloat {
		guard libraryPresented else { return width }
		if libraryExpandsFullWindow {
			guard let containerWidth, containerWidth > 0 else {
				return max(Self.libraryCompactWidth, Self.librarySpacesFallbackWidth)
			}
			let target = (containerWidth - Self.libraryStagePeekSliverWidth).rounded()
			let floorWidth = min(Self.libraryCompactWidth, max(Self.minimumWidth, containerWidth - 36))
			return max(floorWidth, target)
		}
		let desired = max(width, Self.libraryCompactWidth)
		guard let containerWidth, containerWidth > 0 else { return desired }
		let maxAllowed = max(width, (containerWidth - 180).rounded())
		return min(desired, maxAllowed)
	}

	mutating func togglePinned() {
		pinned.toggle()
		hovered = false
		interacting = false
		editingInlineURLBar = false
		if !pinned {
			libraryPresented = false
			libraryExpandsFullWindow = false
		}
		wasExplicitlyHiddenBeforeLibrary = false
		explicitlyHidden = !pinned
	}

	mutating func setHovered(_ hovered: Bool) {
		self.hovered = hovered
		if hovered {
			explicitlyHidden = false
		}
	}

	mutating func setEditingInlineURLBar(_ active: Bool) {
		editingInlineURLBar = active
		if active { explicitlyHidden = false }
	}

	mutating func setLibraryPresented(_ active: Bool, expandsFullWindow: Bool? = nil) {
		if active {
			if !libraryPresented {
				wasExplicitlyHiddenBeforeLibrary = explicitlyHidden
			}
			libraryPresented = true
			explicitlyHidden = false
		} else {
			libraryPresented = false
			if !pinned && wasExplicitlyHiddenBeforeLibrary {
				explicitlyHidden = true
			}
			wasExplicitlyHiddenBeforeLibrary = false
		}
		if let expandsFullWindow {
			libraryExpandsFullWindow = expandsFullWindow
		} else if !active {
			libraryExpandsFullWindow = false
		}
	}

	mutating func resize(to requestedWidth: CGFloat) {
		guard requestedWidth.isFinite else {
			width = Self.defaultWidth
			return
		}
		width = min(Self.maximumWidth, max(Self.minimumWidth, requestedWidth))
	}
}

struct SidebarPointerTracker {
	static let leftBezelRevealWidth: CGFloat = 10
	static let topLeftCornerRevealWidth: CGFloat = 80
	static let topLeftCornerRevealHeight: CGFloat = 42
	private var previous: (x: CGFloat, timestamp: TimeInterval)?

	mutating func shouldReveal(
		x: CGFloat,
		y: CGFloat? = nil,
		containerHeight: CGFloat? = nil,
		timestamp: TimeInterval
	) -> Bool {
		defer { previous = (x, timestamp) }
		if x <= Self.leftBezelRevealWidth { return true }
		if let y, let containerHeight,
		   x <= Self.topLeftCornerRevealWidth,
		   y >= containerHeight - Self.topLeftCornerRevealHeight {
			return true
		}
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

enum SpaceSwipeDirection: Equatable {
	case previous
	case next
}

struct SpaceSwipeRecognizer {
	let threshold: CGFloat
	let dominanceRatio: CGFloat
	let cooldown: TimeInterval

	private var accumulatedX: CGFloat = 0
	private var accumulatedY: CGFloat = 0
	private var triggeredInCurrentGesture = false
	private var lastTriggerTimestamp: TimeInterval?

	init(threshold: CGFloat = 48, dominanceRatio: CGFloat = 1.6, cooldown: TimeInterval = 0.35) {
		self.threshold = threshold
		self.dominanceRatio = dominanceRatio
		self.cooldown = cooldown
	}

	mutating func process(
		deltaX: CGFloat,
		deltaY: CGFloat,
		phase: NSEvent.Phase,
		momentumPhase: NSEvent.Phase = [],
		timestamp: TimeInterval
	) -> SpaceSwipeDirection? {
		if !momentumPhase.isEmpty {
			if momentumPhase == .ended || momentumPhase == .cancelled {
				resetGesture()
			}
			return nil
		}

		if phase == .began || phase == .mayBegin {
			resetGesture()
		}

		if phase == .ended || phase == .cancelled {
			resetGesture()
			return nil
		}

		guard !triggeredInCurrentGesture else { return nil }

		if let lastTriggerTimestamp, timestamp - lastTriggerTimestamp < cooldown {
			return nil
		}

		accumulatedX += deltaX
		accumulatedY += deltaY

		let absX = abs(accumulatedX)
		let absY = abs(accumulatedY)

		guard absX >= threshold, absX > absY * dominanceRatio else {
			return nil
		}

		triggeredInCurrentGesture = true
		lastTriggerTimestamp = timestamp
		return accumulatedX < 0 ? .next : .previous
	}

	mutating func reset() {
		resetGesture()
		lastTriggerTimestamp = nil
	}

	private mutating func resetGesture() {
		accumulatedX = 0
		accumulatedY = 0
		triggeredInCurrentGesture = false
	}
}
