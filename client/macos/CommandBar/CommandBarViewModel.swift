import AppKit
import Combine

enum CommandBarSuggestionKind: Equatable, Sendable {
	case web
	case search
	case archive
	case switchToTab(spaceName: String?)
	case action(symbol: String)
}

struct CommandBarSuggestion {
	let title: String
	let detail: String
	let isSearch: Bool
	let kind: CommandBarSuggestionKind
	var faviconKey: String? = nil

	init(
		title: String,
		detail: String,
		isSearch: Bool,
		faviconKey: String? = nil
	) {
		self.title = title
		self.detail = detail
		self.isSearch = isSearch
		self.kind = isSearch ? .search : .web
		self.faviconKey = faviconKey
	}

	init(
		title: String,
		detail: String,
		kind: CommandBarSuggestionKind,
		faviconKey: String? = nil
	) {
		self.title = title
		self.detail = detail
		self.isSearch = (kind == .search)
		self.kind = kind
		self.faviconKey = faviconKey
	}
}

struct CommandBarSnapshot {
	var suggestions: [CommandBarSuggestion] = []
	var selected = 0
	var explicitSelection = false
	var pending = false
	var revision = 0
	var scrollToken = 0
}

final class CommandBarViewModel: ObservableObject {
	@Published var text = ""
	@Published private(set) var snapshot = CommandBarSnapshot()
	@Published private(set) var presentationID = 0
	@Published var isPresented = false
	@Published private(set) var favicon: NSImage?
	@Published private(set) var newTab = true
	@Published private var faviconImages: [String: NSImage] = [:]
	@Published var listHeight: CGFloat = 0
	@Published var colors = BrowserColors(isDark: false)
	@Published var activeTheme: SpaceTheme = .default
	var onChange: ((String) -> Void)?
	var onSubmit: (() -> Void)?
	var onDismiss: (() -> Void)?
	var onFocus: (() -> Void)?
	var onFieldReady: ((NSTextField) -> Void)?
	var hasMarkedText: (() -> Bool)?
	var currentMouseLocation: () -> NSPoint = { NSEvent.mouseLocation }
	private var reportedText = ""
	private var isKeyboardNavigating = false
	private var keyboardAnchorMouseLocation = NSPoint.zero

	var selectionFillColor: NSColor {
		colors.commandSelectionColor(for: activeTheme)
	}

	var selectionTextColor: NSColor {
		colors.commandSelectionTextColor(for: activeTheme)
	}

	var selectionArrowTintColor: NSColor {
		guard activeTheme.style != .default, let primary = activeTheme.colors.first else {
			return NSColor(white: colors.isDark ? 0.24 : 0.30, alpha: 1.0)
		}
		if colors.isDark {
			return selectionFillColor.withAlphaComponent(1.0)
		}
		let r = CGFloat(min(1, max(0, primary.red)))
		let g = CGFloat(min(1, max(0, primary.green)))
		let b = CGFloat(min(1, max(0, primary.blue)))
		let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
		let scale: CGFloat = luminance > 0.50 ? (0.42 / luminance) : 1.0
		return NSColor(
			srgbRed: min(1, max(0, r * scale)),
			green: min(1, max(0, g * scale)),
			blue: min(1, max(0, b * scale)),
			alpha: 1.0
		)
	}

	var unselectedArrowChipFillColor: NSColor {
		colors.isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.07)
	}

	func show(newTab: Bool, text: String, favicon: NSImage?, theme: SpaceTheme = .default) {
		self.newTab = newTab
		self.favicon = favicon
		self.activeTheme = theme
		reportedText = text
		self.text = text
		if !faviconImages.isEmpty {
			faviconImages.removeAll()
		}
		isKeyboardNavigating = true
		keyboardAnchorMouseLocation = currentMouseLocation()
		snapshot = CommandBarSnapshot()
		isPresented = true
		presentationID += 1
	}

	func textChanged(_ value: String) {
		guard value != reportedText, hasMarkedText?() != true else { return }
		reportedText = value
		if snapshot.explicitSelection {
			snapshot.explicitSelection = false
		}
		onChange?(value)
	}

	func update(
		_ suggestions: [CommandBarSuggestion],
		selected: Int,
		preserveExplicitSelection: Bool = true
	) {
		var next = snapshot
		next.suggestions = suggestions
		if suggestions.indices.contains(selected) {
			next.selected = selected
			if !preserveExplicitSelection {
				next.explicitSelection = false
			}
		} else {
			next.selected = 0
			next.explicitSelection = false
		}
		next.pending = false
		next.revision += 1
		next.scrollToken &+= 1
		isKeyboardNavigating = true
		keyboardAnchorMouseLocation = currentMouseLocation()
		snapshot = next
		let keys = Set(suggestions.compactMap(\.faviconKey))
		if faviconImages.keys.contains(where: { !keys.contains($0) }) {
			faviconImages = faviconImages.filter { keys.contains($0.key) }
		}
	}

	func reset() {
		reportedText = ""
		text = ""
		favicon = nil
		if !faviconImages.isEmpty {
			faviconImages.removeAll()
		}
		isKeyboardNavigating = false
		snapshot = CommandBarSnapshot()
		isPresented = false
	}

	func favicon(for key: String?) -> NSImage? {
		guard let key else { return nil }
		return faviconImages[key]
	}

	func setFavicon(_ image: NSImage?, for key: String) {
		guard snapshot.suggestions.contains(where: { $0.faviconKey == key }) else { return }
		if let image {
			guard faviconImages[key] !== image else { return }
			faviconImages[key] = image
		} else {
			guard faviconImages[key] != nil else { return }
			faviconImages.removeValue(forKey: key)
		}
	}

	func markPending() {
		guard !snapshot.pending else { return }
		snapshot.pending = true
	}

	func select(_ index: Int) {
		guard !snapshot.pending, snapshot.suggestions.indices.contains(index) else { return }
		if snapshot.selected == index && snapshot.explicitSelection {
			return
		}
		var next = snapshot
		next.selected = index
		next.explicitSelection = true
		snapshot = next
	}

	func hoverSelect(_ index: Int) {
		guard !snapshot.pending, snapshot.suggestions.indices.contains(index) else { return }
		if isKeyboardNavigating {
			let current = currentMouseLocation()
			let distance = hypot(current.x - keyboardAnchorMouseLocation.x, current.y - keyboardAnchorMouseLocation.y)
			guard distance >= 2.0 else { return }
			isKeyboardNavigating = false
		}
		if snapshot.selected == index && snapshot.explicitSelection {
			return
		}
		var next = snapshot
		next.selected = index
		next.explicitSelection = true
		snapshot = next
	}

	func moveSelection(by delta: Int) {
		guard hasMarkedText?() != true, !snapshot.suggestions.isEmpty else { return }
		let target = min(max(0, snapshot.selected + delta), snapshot.suggestions.count - 1)
		isKeyboardNavigating = true
		keyboardAnchorMouseLocation = currentMouseLocation()
		guard !snapshot.pending else { return }
		if snapshot.selected == target && snapshot.explicitSelection {
			return
		}
		var next = snapshot
		next.selected = target
		next.explicitSelection = true
		next.scrollToken &+= 1
		snapshot = next
	}

	func choose(_ index: Int) {
		guard !snapshot.pending else { return }
		select(index)
		submit()
	}

	func submit() {
		guard hasMarkedText?() != true else { return }
		onSubmit?()
	}
}
