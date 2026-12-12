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
	private var reportedText = ""

	var selectionFillColor: NSColor {
		colors.commandSelectionColor(for: activeTheme)
	}

	var selectionTextColor: NSColor {
		colors.commandSelectionTextColor(for: activeTheme)
	}

	func show(newTab: Bool, text: String, favicon: NSImage?, theme: SpaceTheme = .default) {
		self.newTab = newTab
		self.favicon = favicon
		self.activeTheme = theme
		reportedText = text
		self.text = text
		faviconImages.removeAll()
		snapshot = CommandBarSnapshot()
		isPresented = true
		presentationID += 1
	}

	func textChanged(_ value: String) {
		guard value != reportedText, hasMarkedText?() != true else { return }
		reportedText = value
		snapshot.explicitSelection = false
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
		snapshot = next
		let keys = Set(suggestions.compactMap(\.faviconKey))
		faviconImages = faviconImages.filter { keys.contains($0.key) }
	}

	func reset() {
		reportedText = ""
		text = ""
		favicon = nil
		faviconImages.removeAll()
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
			faviconImages[key] = image
		} else {
			faviconImages.removeValue(forKey: key)
		}
	}

	func markPending() { snapshot.pending = true }

	func select(_ index: Int) {
		guard !snapshot.pending, snapshot.suggestions.indices.contains(index) else { return }
		var next = snapshot
		next.selected = index
		next.explicitSelection = true
		snapshot = next
	}

	func moveSelection(by delta: Int) {
		guard hasMarkedText?() != true else { return }
		select(min(max(0, snapshot.selected + delta), max(0, snapshot.suggestions.count - 1)))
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
